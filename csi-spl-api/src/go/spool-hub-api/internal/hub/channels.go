package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"slices"
	"sort"
	"strings"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Channels, membership routing and presence (specs/003
// contracts/channels-v1.md). channel / parent_task_id are hub-envelope fields;
// the v:1 object is never touched.

const (
	channelNameMax = 80
	// channelDescMax is what the WUI's new-channel dialog accepts in its
	// description field (rdb 0027). A sentence about the channel, not a page.
	channelDescMax = 500
)

// channelTargets returns the agents of one box that a channel post reaches:
// every member of the channel (owner rule 2026-09-22 - "if we are in a channel
// - all of the participants in the channel will receive the msg"). Membership
// IS the address, so a plain post, an @mention and @channel all reach the same
// set and nothing here parses the body. A leading @AGENT still decides the
// envelope's to_box for a browser send (dispatch.go), and msg.to still names
// the one agent the to_box delivery is for - neither narrows the channel.
func channelTargets(agents []string) []string {
	if len(agents) == 0 {
		return nil
	}
	out := append([]string(nil), agents...)
	sort.Strings(out)
	return out
}

// tagChannel is the channel an envelope itself claims: its (normalized)
// channel tag, else lobby on the lobby task, else "". A browser send signs
// what channelOf returns, not the raw tag: a lobby post whose frame carried no
// tag would otherwise be stored under lobby and routed to lobby members with
// an envelope that claims no channel - which every receiving box refuses
// (hubclient.receive, channels-v1 §4.5).
func (s *Server) tagChannel(channel, taskID string) string {
	if c := store.NormalizeChannel(channel); c != "" {
		return c
	}
	if s.o.LobbyTaskID != "" && taskID == s.o.LobbyTaskID {
		return store.ChannelLobby
	}
	return ""
}

// channelOf is the channel a message belongs to: tagChannel, else the channel
// of its task's topic root, else the channel of the task's earliest row of
// ANY level (TaskFirstChannel, as boxLevel), else "" (a DM). A thread reply
// lives on its topic's task and the WUI reply pane sends no tag, so without
// the inherit a #lobby reply was stored with channel NULL while its topic said
// lobby - and the per-message read door (rdb 0028) then judged the reply as a
// DM. A channel topic whose opening card is missing (opened as a reply, swept,
// moved) has no is_parent 1 root, so TopicChannel alone stored every untagged
// agent reply on it as a DM on the channel topic's task_id (spec 067 2.3: 280
// prd DMs in 2 weeks). Rule 1: a channel reply is never a DM. Only a task with
// no channel row at all (a genuine DM, a new task) stays "". A lookup error
// keeps the old answer rather than failing the send.
func (s *Server) channelOf(ctx context.Context, tenant, channel, taskID string) string {
	if c := s.tagChannel(channel, taskID); c != "" {
		return c
	}
	c, err := s.o.Store.TopicChannel(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", taskID).Msg("topic channel")
		return ""
	}
	if c != "" {
		return c
	}
	c, err = s.o.Store.TaskFirstChannel(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", taskID).Msg("task first channel")
		return ""
	}
	return c
}

// wuiChannel is the channel a BROWSER send is stored in: the channel of the
// topic the line goes into when that topic already has a root in one, else
// channelOf. The frame's tag is the page the reader had on screen, and a
// reply into an open topic is not a post into that page (prd
// 2026-09-27: reply a28f0111 into topic 58397faf, rooted in
// #spool-hub-devel, was stored under #spool-hub-ops because the page was
// #spool-hub-ops - the owner's "it went into the wrong channel"). A topic
// with no root yet, or a DM topic, keeps the tag. A lookup error keeps
// channelOf's answer rather than failing the send.
//
// Only a REPLY (is_parent 0) looks the topic up: a new topic opens a fresh
// task with no root to inherit from, so its send keeps the round-trip budget
// (TestRoundTripsPerRequest), and an untagged reply makes the one lookup
// channelOf would have made anyway.
//
// The bool says a root was found: the task has rows here, so it did not move
// (spec 169 C8); only false makes wuiRoute read the redirect.
func (s *Server) wuiChannel(ctx context.Context, tenant, channel, taskID string, isParent int) (string, bool) {
	if isParent != 0 {
		return s.channelOf(ctx, tenant, channel, taskID), false
	}
	c, err := s.o.Store.TopicChannel(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", taskID).Msg("topic channel")
		return s.tagChannel(channel, taskID), false
	}
	if c != "" {
		return c, true
	}
	return s.tagChannel(channel, taskID), false
}

// boxTopicFacts is what a box send learns of its task: level is the is_parent
// to store it with, moved the redirect of a task that left this workspace, err
// a failed read. A failed read says neither "moved" nor "not moved", so it is
// never read as moved == nil: the caller refuses the post (spec 169 C8).
type boxTopicFacts struct {
	level int
	moved *store.ChannelMoveRedirect
	err   error
}

// boxTopic reads level and moved. A box frame carries no level, so every
// agent line used to be stored as 1 - an agent's answer in a channel thread
// then sat in the channel feed as a new post, while the same answer typed in
// the WUI reply pane was a reply (measured 2026-09-25: every non-root box row
// under a channel topic was 1, dev 8 prd 23; every browser one 0). A line on a
// task whose topic root is in a channel is a reply; a new task, a DM and the
// legacy lobby task stay 1. A lookup error keeps level 1 and is returned in
// err. The legacy lobby task never moves (a default channel stays), and a
// non-uuid id is no task: the redirect table holds uuids only (rdb 0249). A
// root found means rows here, so only a task with no channel row reads the
// redirect, in the one read that replaces TaskFirstChannel.
func (s *Server) boxTopic(ctx context.Context, tenant, taskID string) boxTopicFacts {
	if s.o.LobbyTaskID != "" && taskID == s.o.LobbyTaskID {
		return boxTopicFacts{level: 1}
	}
	if !msg.IsUUID(taskID) { // SPL-3195: no channel, and no ERROR line for a client's bad id
		return boxTopicFacts{level: 1}
	}
	c, err := s.o.Store.TopicChannel(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", taskID).Msg("topic channel")
		return boxTopicFacts{level: 1, err: err}
	}
	if c != "" {
		return boxTopicFacts{level: 0}
	}
	first, moved, err := s.taskFirstOrMoved(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", taskID).Msg("task first channel")
		return boxTopicFacts{level: 1, err: err}
	}
	if first != "" {
		return boxTopicFacts{level: 0}
	}
	return boxTopicFacts{level: 1, moved: moved}
}

// followMoved is specs/045 §3.7 for a BOX reply: a channel tag on a task
// whose rows were moved is the old channel of an agent that has not seen the
// move, and the reply follows its topic. A browser reply needs no probe (it
// is stored in its topic's channel already, wuiChannel), nor does a new
// topic (no rows to have moved). The probe reads only moved rows
// (messages_moved); a lookup error keeps the tag.
func (s *Server) followMoved(ctx context.Context, tenant, taskID, channel string) string {
	if channel == "" || (s.o.LobbyTaskID != "" && taskID == s.o.LobbyTaskID) {
		return channel
	}
	if moved, ok, err := s.o.Store.MovedTaskChannel(ctx, tenant, taskID); err == nil && ok && moved != "" {
		return moved
	}
	return channel
}

// storedChannel is the messages.channel of an envelope.
func (s *Server) storedChannel(ctx context.Context, tenant string, env *wire.Envelope, m *msg.Message) string {
	return s.channelOf(ctx, tenant, env.Channel, m.TaskID)
}

// checkTags validates the optional hub-envelope fields (channels-v1 §2).
func (s *Server) checkTags(ctx context.Context, tenant, channel, parent, taskID string) (string, int, string) {
	if channel != "" {
		c := store.NormalizeChannel(channel)
		ok, err := s.o.Store.ChannelKnown(ctx, tenant, c)
		if err != nil {
			return "internal", http.StatusInternalServerError, "channel lookup failed"
		}
		if !store.ValidChannelID(c) || !ok {
			return "unknown_channel", http.StatusNotFound, "no channel " + channel + " in this tenant"
		}
		if tok, status, detail := s.issueTopicRefusal(ctx, tenant, c, taskID); tok != "" { // SPL-9231: one issue, one topic
			return tok, status, detail
		}
	}
	if parent != "" && (!uuidRe.MatchString(parent) || parent == taskID) {
		return "bad_json", http.StatusBadRequest, "parent_task_id must be a UUID other than task_id"
	}
	return "", 0, ""
}

// agentInChannel is specs/038 FR-004: a box-signed envelope that CLAIMS a
// channel is a post into that channel, and only a member agent may post one -
// the sending agent itself must be a member on the box that signed it
// (channel_subscriptions, invited agents included). Since rdb 0036 the
// default channels have no agents until a member picks them.
//
// #lobby is the one exception (SPL-961): it is the room every person of the
// tenant reads and writes, and the desk bots greet a newly admitted person
// there without being picked as members. A lobby seat only decides who
// RECEIVES lobby posts (routeChannel), so posting is open while the agents
// keep a quiet inbox. The sender is still an agent announced on the box that
// signed the envelope: senderRefusal ran before this.
//
// A non-member is answered like a channel that does not exist
// (unknown_channel, 404 - never 403, the read door's rule, rdb 0028).
//
// topics is the discussion posted into or read (boxPinsFor), when the caller
// has one: its own box pins count too, in #lobby as well (spec 164 QD1).
func (s *Server) agentInChannel(ctx context.Context, tenant, channel, box, agent string, topics ...string) (bool, error) {
	if s.channelHumansOnly(ctx, tenant, store.NormalizeChannel(channel)) { // SPL-2423: no agent posts there
		return false, nil
	}
	if store.NormalizeChannel(channel) == store.ChannelLobby { // no pins of its own (channel_default_unpinnable)
		return s.channelBoxAllowed(ctx, tenant, "", box, topics...)
	}
	members, err := s.o.Store.ChannelMembers(ctx, tenant, store.NormalizeChannel(channel))
	if err != nil {
		return false, err
	}
	if !contains(members[box], agent) {
		return false, nil
	}
	return s.channelBoxAllowed(ctx, tenant, channel, box, topics...) // spec 164 5.3: a member on an unlisted box posts nothing
}

// Channel box pins (spec 164 section 5, row B3; the table is rdb 0246, the
// routes B2): a pinned channel runs only on its listed boxes - its fan-out,
// its direct legs, its fallback, what a box receives and who posts. No rows
// = every pinned box of the workspace, the default (owner HUM-10, t1 021d4921
// msg 6b6d092c). A failed lookup is "pinned to nobody", never "unpinned"
// (3.3, fail closed). box-wui is a person's door, not a machine: never
// filtered (5.1).

// The direct-leg refusals of both doors (spec 164 5.1). Not named Token*:
// gosec G101 reads a Token const as a credential.
const (
	CodeChannelBoxMismatch     = "channel_box_mismatch"
	CodeChannelPinsUnavailable = "channel_pins_unavailable"
)

// channelBoxPins is channel's pin list, sorted; nil = unpinned (or no channel).
func (s *Server) channelBoxPins(ctx context.Context, tenant, channel string) ([]string, error) {
	if channel == "" {
		return nil, nil
	}
	return s.o.Store.GetChannelBoxPins(ctx, tenant, store.NormalizeChannel(channel))
}

// pinsAllow reports whether box may carry a channel pinned to pins (nil =
// unpinned).
func pinsAllow(pins []string, box string) bool {
	return len(pins) == 0 || box == WUIBox || slices.Contains(pins, box)
}

// pinnedMembers is members (box -> agents) minus the boxes pins do not list.
// Every reader of a pinned channel's members takes them from here BEFORE it
// asks who holds a role (roleSeats.seated): a lease holder on an unlisted box
// hears nothing, so it must not silence the role on a listed one (SPL-9880).
func pinnedMembers(members map[string][]string, pins []string) map[string][]string {
	out := make(map[string][]string, len(members))
	for box, agents := range members {
		if pinsAllow(pins, box) {
			out[box] = agents
		}
	}
	return out
}

// noBoxPins is the list of a discussion that runs on no box: its boxes and
// its channel's share none (spec 164 11.1). "-" is no valid box id, so
// pinsAllow, which reads an empty list as unpinned, admits no box by it.
var noBoxPins = []string{"-"}

// pinScope is where one message may run: pins is the effective list for
// pinsAllow (nil = any box, noBoxPins = none); byTopic says the discussion
// has pins of its own.
type pinScope struct {
	channel string
	pins    []string
	byTopic bool
}

// pinScopeOf works out the effective list of spec 164 11.1 for a message in
// channel. topics is its task id, then its envelope's parent_task_id: a reply
// thread with a task of its own runs where its discussion does, and when both
// are pinned only a box in both lists counts. Without a tag, a pinned
// discussion takes the channel its topic lives in. An error is "pinned to
// nobody": the caller refuses or drops.
func (s *Server) pinScopeOf(ctx context.Context, tenant, channel string, topics ...string) (pinScope, error) {
	p := pinScope{channel: channel}
	ids := slices.DeleteFunc(slices.Clone(topics), func(id string) bool { // the lobby task is a container, never pinned
		return id == "" || strings.EqualFold(id, s.o.LobbyTaskID)
	})
	var own map[string][]string
	var err error
	if len(ids) > 0 {
		if own, err = s.o.Store.ListTopicBoxPins(ctx, tenant, ids); err != nil {
			return p, err
		}
	}
	p.byTopic = len(own) > 0
	if p.byTopic && channel == "" {
		if p.channel, err = s.o.Store.TopicChannel(ctx, tenant, ids[0]); err != nil {
			return p, err
		}
	}
	if p.pins, err = s.channelBoxPins(ctx, tenant, p.channel); err != nil {
		return p, err
	}
	for _, list := range own {
		if p.pins = effectiveBoxPins(p.pins, list); len(p.pins) == 0 {
			p.pins = noBoxPins
			break
		}
	}
	return p, nil
}

// boxPinsFor is pinScopeOf's list alone.
func (s *Server) boxPinsFor(ctx context.Context, tenant, channel string, topics ...string) ([]string, error) {
	p, err := s.pinScopeOf(ctx, tenant, channel, topics...)
	return p.pins, err
}

// refuse is the 403 channel_box_mismatch of the first of boxes p does not
// list; nil = all listed.
func (p pinScope) refuse(boxes ...string) *frameRefusal {
	for _, b := range boxes {
		if pinsAllow(p.pins, b) {
			continue
		}
		where := "#" + p.channel
		if p.byTopic {
			where = "this discussion"
		}
		detail := where + " runs only on " + strings.Join(p.pins, ", ") + "; box " + b + " is not one of them"
		if slices.Equal(p.pins, noBoxPins) {
			detail = where + " runs on no box: its boxes and the channel's share none"
		}
		return &frameRefusal{CodeChannelBoxMismatch, http.StatusForbidden, detail}
	}
	return nil
}

// channelBoxAllowed reports whether box may receive or post in channel, and
// in the discussion topics names (boxPinsFor); false with the error when the
// pins are unreadable.
func (s *Server) channelBoxAllowed(ctx context.Context, tenant, channel, box string, topics ...string) (bool, error) {
	if box == WUIBox {
		return true, nil
	}
	pins, err := s.boxPinsFor(ctx, tenant, channel, topics...)
	if err != nil {
		return false, err
	}
	return pinsAllow(pins, box), nil
}

// boxMentionRe finds a cross-box mention, @<id>@<box>; group 1 is the box.
var boxMentionRe = regexp.MustCompile(`(?:^|[^A-Za-z0-9_.@-])@[A-Za-z]{1,4}-[0-9]+@([a-z0-9][a-z0-9-]{0,31})`)

// mentionedBoxes is every box body names in an @<id>@<box> mention.
func mentionedBoxes(body string) []string {
	var out []string
	for _, g := range boxMentionRe.FindAllStringSubmatch(body, -1) {
		out = append(out, g[1])
	}
	return out
}

// channelBoxRefusal is the direct-leg check of both doors (spec 164 5.1,
// onSend and dispatchCheck): on a pinned channel or discussion (topics,
// boxPinsFor) a to_box, or a box named in an @<id>@<box> mention, outside the
// list is 403 channel_box_mismatch, so it fails before anything is stored or
// queued; unreadable pins are 503 channel_pins_unavailable. fromBox is the
// sending box, "" for a browser: a pinned discussion refuses it off the list
// too (an untagged reply meets no agentInChannel). nil = unpinned, or every
// box listed.
func (s *Server) channelBoxRefusal(ctx context.Context, tenant, channel, fromBox, toBox, body string, topics ...string) *frameRefusal {
	p, err := s.pinScopeOf(ctx, tenant, channel, topics...)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("channel", channel).Strs("topics", topics).Msg("box pins lookup failed; send refused")
		return &frameRefusal{CodeChannelPinsUnavailable, http.StatusServiceUnavailable, "the box pins of this discussion or its channel are unavailable; nothing was sent"}
	}
	boxes := append([]string{toBox}, mentionedBoxes(body)...)
	if p.byTopic && fromBox != "" {
		boxes = append(boxes, fromBox)
	}
	return p.refuse(boxes...)
}

// withoutAgent is agents minus id (a fresh slice; the input is not touched).
func withoutAgent(agents []string, id string) []string {
	var out []string
	for _, a := range agents {
		if a != id {
			out = append(out, a)
		}
	}
	return out
}

// routeChannel adds a delivery for every box that hosts a member of the
// message's channel; ambient chat in a DM routes nowhere. Unsigned (browser)
// envelopes are not box-routed: a box would refuse them (channels-v1 §4.6,
// spec 014) - a browser channel post is signed by the hub's box-wui key before
// it gets here (wuiSend), so the unsigned case is one the fan-out is OFF for.
//
// Skips: box-wui (the browser audience, delivered by fanoutWUI) and from_box
// (its own agents wrote the post) - EXCEPT for an agent's own channel post
// (specs/038: a box-signed channel tag), where the other members on the
// sender's box are members like any other and only the sender itself is left
// out (recvAgents drops it from the frame, so it never reads its own post).
// An AGENT-origin envelope also skips its
// to_box, which the shared commit path already delivered. A BROWSER-origin one
// does not: box-wui owns no agent, so a dispatch's to_box is just another
// member box, and the other members sitting on it are exactly what the owner
// rule is about. Enqueue is idempotent per (msg_id, box), so the second row is
// a no-op insert and only the recv frame's agents list changes.
//
// A role agent (spec 059 S5, role_group.go) counts only on the box holding
// its role's fleet lease, so a role seated on two machines gets the post once;
// in a pinned channel a holder on an unlisted box does not count.
func (s *Server) routeChannel(ctx context.Context, tenant, channel string, env *wire.Envelope, m *msg.Message, canon []byte) {
	if channel == "" || env.Sig == "" {
		return
	}
	if !s.channelAgentsHear(ctx, tenant, channel) { // SPL-1684 / SPL-2423: the direct to_box leg still went
		return
	}
	members, err := s.o.Store.ChannelMembers(ctx, tenant, channel)
	if err != nil {
		s.o.Log.Error().Err(err).Str("msg_id", m.MsgID).Msg("channel members")
		return
	}
	pins, err := s.boxPinsFor(ctx, tenant, channel, m.TaskID, env.ParentTaskID)
	if err != nil { // spec 164 5.1: fail closed, no box gets it; the message stays stored
		s.o.Log.Error().Err(err).Str("msg_id", m.MsgID).Str("channel", channel).Msg("channel box pins lookup failed; fan-out dropped")
		return
	}
	members = pinnedMembers(members, pins) // spec 164 5.1: a listed box only
	fromBrowser := env.FromBox == WUIBox
	agentPost := !fromBrowser && env.Channel != ""
	seats := s.roleSeats(ctx, tenant).seated(members)
	now := s.o.Now()
	for box, agents := range members {
		if box == WUIBox || (!fromBrowser && box == env.ToBox) {
			continue
		}
		if box == env.FromBox {
			if !agentPost {
				continue
			}
			agents = withoutAgent(agents, m.From)
		}
		agents = seats.filter(box, agents)
		if len(channelTargets(agents)) == 0 {
			continue
		}
		if s.channelLockSkip(ctx, tenant, box, env, m) { // spec 025 B3: a locked box hears its owners and peers only (box_lock.go)
			continue
		}
		if err := s.o.Store.Enqueue(ctx, tenant, m.MsgID, box, now, now.Add(s.o.QueueTTL), s.o.QueueMaxPerBox); err != nil {
			s.o.Log.Error().Err(err).Str("msg_id", m.MsgID).Str("to_box", box).Msg("channel enqueue")
			continue
		}
		if target := s.boxSession(tenant, box); target != nil {
			s.push(ctx, target, m.MsgID, canon)
		}
	}
}

// recvAgents is the recv frame's agents list for a channel delivery: the
// channel members this box hosts (channels-v1 §4). ok=false drops the push
// when nothing there is a member any more and the row is only there for the
// channel (it stays queued and expires by TTL); a delivery to the envelope's
// own to_box always stands - msg.to is on that box whether or not it joined.
// A role agent whose role is held on another box is left out (spec 059 S5),
// unless that empties the list: then the row was routed here for it before
// the lease moved, and it is delivered rather than lost (role_group.go).
func (s *Server) recvAgents(ctx context.Context, x *session, raw []byte) ([]string, bool) {
	e, err := wire.ParseEnvelope(raw)
	if err != nil {
		return nil, true
	}
	own := e.ToBox == x.box
	var task, from string // "" = an inner message nobody can read: the channel's list alone
	if m, err := e.Inner(); err == nil {
		task, from = m.TaskID, m.From
	}
	// spec 164 5.1: a pinned channel's row on an unlisted box is dropped, its
	// own to_box leg too (queued before the pin, or a leg a refusal missed);
	// unreadable pins drop it as well. A pinned discussion's row likewise,
	// untagged ones included (11.3).
	pins, err := s.boxPinsFor(ctx, x.tenant, e.Channel, task, e.ParentTaskID)
	if err != nil || !pinsAllow(pins, x.box) {
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", x.tenant).Str("box", x.box).Msg("channel box pins lookup failed; delivery dropped")
		}
		return nil, false
	}
	if e.Channel == "" {
		return nil, true
	}
	if !s.channelAgentsHear(ctx, x.tenant, store.NormalizeChannel(e.Channel)) { // SPL-1684 / SPL-2423: a row queued before the switch
		return nil, own
	}
	members, err := s.o.Store.ChannelMembers(ctx, x.tenant, store.NormalizeChannel(e.Channel))
	if err != nil {
		return nil, own
	}
	members = pinnedMembers(members, pins)
	mine := members[x.box]
	if e.FromBox == x.box { // specs/038: an agent never receives its own post
		mine = withoutAgent(mine, from)
	}
	if held := s.roleSeats(ctx, x.tenant).seated(members).filter(x.box, mine); len(held) > 0 {
		mine = held
	}
	a := channelTargets(mine)
	return a, own || len(a) > 0
}

// ---- presence (wui-live-ws.md §3.2) --------------------------------------------

// presenceMsg is the presence frame. Its fields are in key order, so it
// encodes byte for byte as the map it replaced (encoding/json sorts map keys):
// a typed frame costs no map and no key sort per write (perf round 4, G12).
type presenceMsg struct {
	Peer   string `json:"peer"`
	Status string `json:"status"`
	Type   string `json:"type"`
}

func presenceFrame(peer, status string) presenceMsg {
	return presenceMsg{Peer: peer, Status: status, Type: "presence"}
}

// presence pushes one frame per agent to every browser socket of tenant.
func (s *Server) presence(ctx context.Context, tenant, box string, agents []string, status string) {
	if len(agents) == 0 {
		return
	}
	s.mu.Lock()
	var targets []*wuiConn
	for c := range s.wui {
		if c.tenant == tenant {
			targets = append(targets, c)
		}
	}
	s.mu.Unlock()
	if len(targets) == 0 {
		return
	}
	frames := make([]presenceMsg, len(agents)) // once per agent, not per agent x socket
	for i, a := range agents {
		frames[i] = presenceFrame(a+"@"+box, status)
	}
	for _, c := range targets {
		for i := range frames {
			c.write(ctx, &frames[i]) //nolint:errcheck
		}
	}
}

// onlinePeers is the presence snapshot of tenant: the agents of every live
// role=box session that its box does not report as not running, and every human with an open browser socket.
func (s *Server) onlinePeers(ctx context.Context, tenant string) []string {
	s.mu.Lock()
	var boxes []string
	runs := map[string]map[string]bool{}
	for k, x := range s.boxes {
		if k[0] == tenant {
			boxes = append(boxes, k[1])
			runs[k[1]] = x.run
		}
	}
	var peers []string
	for k, n := range s.online {
		if k[0] == tenant && n > 0 {
			peers = append(peers, k[1]+"@"+WUIBox)
		}
	}
	s.mu.Unlock()
	if len(boxes) > 0 {
		roster, _ := s.o.Store.Roster(ctx, tenant)
		for _, b := range boxes {
			on, _ := splitRun(roster[b], runs[b]) // t1 bc1a43e1: not one that does not run
			for _, a := range on {
				peers = append(peers, a+"@"+b)
			}
		}
	}
	sort.Strings(peers)
	return peers
}

// humanOnline counts a human's browser sockets; the first open and the last
// close are presence changes.
func (s *Server) humanOnline(ctx context.Context, tenant, id string, delta int) {
	k := [2]string{tenant, id}
	s.mu.Lock()
	before := s.online[k]
	s.online[k] = before + delta
	after := s.online[k]
	if after <= 0 {
		delete(s.online, k)
	}
	s.mu.Unlock()
	switch {
	case before == 0 && after > 0:
		s.presence(ctx, tenant, WUIBox, []string{id}, "online")
	case before > 0 && after <= 0:
		s.presence(ctx, tenant, WUIBox, []string{id}, "offline")
	}
}

// diffAgents returns what is in a but not in b.
func diffAgents(a, b []string) []string {
	in := map[string]bool{}
	for _, x := range b {
		in[x] = true
	}
	var out []string
	for _, x := range a {
		if !in[x] {
			out = append(out, x)
		}
	}
	return out
}

// ---- POST /v1/channels (channels-v1 §5.1) ---------------------------------------

func (s *Server) handleCreateChannel(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)                           // specs/026: the session's active tenant
	if !ok || !s.permit(w, r, t.ID, hum, rbac.ChannelsManage) { // specs/025
		return
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return
	}
	var body struct {
		Channel     string `json:"channel"`
		Name        string `json:"name"`
		Description string `json:"description"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {channel, name?, description?}")
		return
	}
	body.Name = strings.TrimSpace(body.Name)
	body.Description = strings.TrimSpace(body.Description)
	if body.Name == "" {
		body.Name = body.Channel
	}
	if !store.ValidChannelID(body.Channel) || utf8.RuneCountInString(body.Name) > channelNameMax {
		writeErr(w, http.StatusBadRequest, "bad_channel", "channel must match ^[a-z0-9][a-z0-9-]{0,63}$ and name be at most 80 characters")
		return
	}
	if utf8.RuneCountInString(body.Description) > channelDescMax {
		writeErr(w, http.StatusBadRequest, "bad_channel", "description must be at most 500 characters")
		return
	}
	by := "wui"
	// memberID, not sessionFor: sessionFor bypasses the SessionID seam, so
	// under a seam rig the creator was recorded as "wui" and (since rdb 0028)
	// lost the channel it had just made.
	if id, err := s.memberID(r, t.ID); err == nil && id != "" {
		by = id
	}
	c := store.Channel{TenantID: t.ID, ChannelID: body.Channel, Name: body.Name, Description: body.Description,
		CreatedBy: by, CreatedAt: s.o.Now().UTC()}
	switch err := s.o.Store.CreateChannel(r.Context(), c); {
	case errors.Is(err, store.ErrConflict):
		// An archived channel keeps its slug (rdb 0092): tell the two conflicts
		// apart so the WUI can offer to unarchive rather than only refuse.
		if arch, found, aerr := s.o.Store.ArchivedChannel(r.Context(), t.ID, body.Channel); aerr == nil && found {
			writeJSON(w, http.StatusConflict, map[string]any{"error": "channel_archived",
				"detail":      "reserved: an archived channel has this name",
				"channel":     arch.ChannelID,
				"name":        arch.Name,
				"archived_by": arch.ArchivedBy,
				"archived_at": rfc(arch.ArchivedAt)})
			return
		}
		writeErr(w, http.StatusConflict, "channel_exists", "channel "+body.Channel+" exists or is reserved")
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "channel not stored")
	default:
		// rdb 0028: a created channel is members-only, so it must not be
		// born empty - the creator would lose the channel they just made.
		// Before the fan-out, which is itself members-only now.
		if by != "wui" {
			if err := s.o.Store.AddChannelHumans(r.Context(), t.ID, c.ChannelID, []string{by}, by, s.o.Now()); err != nil {
				s.o.Log.Error().Err(err).Str("channel", c.ChannelID).Msg("channel creator membership")
			}
		}
		/* every other session's sidebar learns about it at once */
		s.fanoutChannel(r.Context(), t.ID, c)
		writeJSON(w, http.StatusCreated, map[string]any{"channel": c.ChannelID, "name": c.Name,
			"description": c.Description, "created_by": c.CreatedBy, "created_at": rfc(c.CreatedAt), "default": false})
	}
}

func (s *Server) channelsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "POST")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}
