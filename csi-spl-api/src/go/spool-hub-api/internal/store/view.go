package store

import (
	"context"
	"crypto/ed25519"
	"slices"
	"sort"
	"strings"
	"time"
)

// Read-only viewer queries (specs/003 contracts/view-v1.md, FR-018/FR-019).
// Nothing here writes: no delivery claim, no roster, pin or last_hello_at
// change. Every query is tenant-scoped and sees only messages in retention
// (expires_at > Now).

// ViewBox is one pinned box (revoked pins included) for GET /v1/view/roster.
type ViewBox struct {
	BoxID       string
	PubKey      ed25519.PublicKey
	Revoked     bool
	LastHelloAt time.Time // zero: never said hello
	Agents      []string  // last announcement, sorted
	// SeatedAt is when each announced agent's current holder was seated
	// (rdb 0107, spec 061 3.6): the id entered this box's roster then. An
	// agent with no entry was seated before the hub recorded seats.
	SeatedAt map[string]time.Time
	// Running is what the box last reported of each announced agent (rdb
	// 0153, t1 bc1a43e1): true = it runs, false = it does not. An agent with
	// no entry was not reported and reads its box's presence.
	Running map[string]bool
}

// TopicQuery pages GET /v1/view/topics: newest activity first, strictly
// before (BeforeAt, BeforeTask) when BeforeAt is set.
type TopicQuery struct {
	Channel  string // "" = any
	Agent    string // "" = any; else from_id or to_id of some message
	AgentBox string // with Agent: that message's from_box / to_box must match too
	DM       bool   // only messages with no channel (channels-v1 §0)
	Roots    bool   // only topics whose first message has no parent_task_id
	Parent   string // "" = any; else only topics whose parent_task_id is this
	Viewer   string // "" = any; else only topics with a message from or to this id
	// NoIssues drops the discussion topic of every issue (rdb 0047, specs/039):
	// an issue's comments live in its right pane, never as a topic of a list.
	NoIssues bool
	// Lobby is the shared lobby task (SPL-983): an archived card there hides
	// its own row and thread, never the lobby. Archived topics are left out
	// of every list (specs/041 §3.1).
	Lobby string
	// Reader is the member the list is FOR (rdb 0028, the read door): it
	// keeps only topics in a channel that member may read, plus DMs it is
	// an end of. "" = no door (the door-off rig). Unlike Viewer, which is
	// the caller's explicit dm=true filter, this one is not optional.
	Reader string
	// ReaderChannels are the CREATED channels Reader belongs to. The default
	// channels are public and always readable, so they are not listed here.
	ReaderChannels []string
	BeforeAt       time.Time
	BeforeTask     string
	// TaskIDs, when set, lists only these topics (the since= delta, R2-2):
	// each passes every other filter or is left out, and no page cursor
	// applies. Postgres reads each one by its own index range instead of
	// walking the tenant newest first.
	TaskIDs []string
	// Tags, when set, lists only CHANNEL topics carrying every one of these
	// slugs (spec 196 2.4, form 115fd5b2 #4B multi-tag AND, #1A channel
	// topics only): their DM lines are left out as DM=true leaves out the
	// channel lines. The hub normalises them (NormalizeTopicTag), dedups and
	// caps them at TopicTagsMax; the store dedups again.
	Tags []string
	// PriorityBand, when 1..5, lists only the topics of that priority, a
	// topic nobody set counting as TopicPriorityDefault (SPL-9668: the hub
	// reads a priority-sorted list band by band, spec 150 3.2). 0 = any.
	PriorityBand int
	// SkipBoxes: a line from or to one of these boxes is no line of any topic
	// (LineSkip; the lobby row of a reader a box owner lock applies to).
	SkipBoxes []string
	Limit     int
	Now       time.Time
}

// TopicRow is one task_id's aggregate. Times are hub receive times.
type TopicRow struct {
	TaskID   string
	Channel  string // of the first message; "" = none
	Parent   string // parent_task_id of the first message; "" = none (a root)
	FirstAt  time.Time
	LastAt   time.Time
	Count    int
	Kinds    []string // one per message, oldest first
	Parties  []string // "<agent>@<box>" for every from and to, unsorted, may repeat (Postgres: distinct)
	FirstMsg []byte   // inner v:1 JSON of the first message (Postgres: only its subject's source as {"body"})
	Priority int      // 1..5 from topic_priorities, TopicPriorityDefault when unset (spec 150 3.3)
	// Pause is the topic's topic_pauses row (spec 179 6.1, rdb 0297), read
	// in the list's own statement; zero (Paused() false) when not paused.
	Pause TopicPause
	// Tags are the topic's tag slugs, sorted (spec 196 2.4, rdb 0328), read
	// in the list's own statement; empty when untagged.
	Tags []string
	// BoxPins are the topic's own box pins, sorted (spec 164 11.2, rdb 0448),
	// read in the list's own statement; empty when unpinned.
	BoxPins []string
}

// TopicTagCount is one tag of GET /v1/view/topic-tags: its slug and how many
// topics the reader can see carry it (spec 196 2.4). Topics are those topics,
// by task id, each with its line count as the tag's topic list row counts it
// (TopicRow.Count with Tags set: live channel lines the reader may read), so
// the WUI sums a tag row's new / total from them (SPL-8193).
type TopicTagCount struct {
	Slug   string
	Count  int
	Topics []TopicTagTopic
}

// TopicTagTopic is one topic of a tag: its task id and its line count.
type TopicTagTopic struct {
	TaskID string
	Count  int
}

// topicTagCountsOf groups (slug, topic) pairs into the tag list: each
// slug's topics by task id, then the list order (sortTopicTagCounts).
func topicTagCountsOf(pairs map[string][]TopicTagTopic) []TopicTagCount {
	out := []TopicTagCount{}
	for slug, topics := range pairs {
		sort.Slice(topics, func(i, j int) bool { return topics[i].TaskID < topics[j].TaskID })
		out = append(out, TopicTagCount{Slug: slug, Count: len(topics), Topics: topics})
	}
	sortTopicTagCounts(out)
	return out
}

// TopicTagListQuery asks for the workspace's tags as Reader sees them: only
// live, unarchived channel topics that are no issue discussion and hold a
// line in a channel Reader may read count (spec 196 D2, #1A). "" = no door.
type TopicTagListQuery struct {
	Reader         string
	ReaderChannels []string
	Lobby          string // the shared lobby task, as TopicQuery.Lobby
	Now            time.Time
}

// TopicTagViewer lists the tags a reader can see, most used first, then by
// slug; a tag no visible topic carries is not listed.
type TopicTagViewer interface {
	ViewTopicTags(ctx context.Context, tenant string, q TopicTagListQuery) ([]TopicTagCount, error)
}

var (
	_ TopicTagViewer = (*Memory)(nil)
	_ TopicTagViewer = (*Postgres)(nil)
)

// topicTagSet is tags deduplicated and sorted: the AND filter's slugs.
func topicTagSet(tags []string) []string {
	out := append([]string{}, tags...)
	sort.Strings(out)
	return slices.Compact(out)
}

// sortTopicTagCounts is the list order: most used first, then by slug.
func sortTopicTagCounts(out []TopicTagCount) {
	sort.Slice(out, func(i, j int) bool {
		if out[i].Count != out[j].Count {
			return out[i].Count > out[j].Count
		}
		return out[i].Slug < out[j].Slug
	})
}

// TopicMsgQuery pages GET /v1/view/topics/{task_id}: oldest first, strictly
// after (AfterAt, AfterID) when AfterAt is set; or, with Desc, newest first,
// strictly before (BeforeAt, BeforeID) when BeforeAt is set (chat-reverse
// windows, SPEC-spool-chat-reverse.md §3).
type TopicMsgQuery struct {
	// Reader is the member reading (rdb 0028). Messages it may not read are
	// not returned AT ALL - not redacted, not counted - so a page of a
	// topic that mixes a DM with a channel reply hands back only the half
	// this reader is entitled to. "" = no door (the door-off rig).
	Reader         string
	ReaderChannels []string
	TaskID         string
	// HideArchived leaves archived rows out (specs/041): the lobby feed,
	// whose archived cards are rows of this one task.
	HideArchived bool
	AfterAt      time.Time
	AfterID      string
	Desc         bool
	BeforeAt     time.Time
	BeforeID     string
	Limit        int
	Now          time.Time
}

// ViewMsg is one stored envelope with its hub-side delivery rows.
type ViewMsg struct {
	MsgID      string
	ReceivedAt time.Time
	Env        []byte
	Deliveries []ViewDelivery
	// The edit marker (specs/032 contracts/message-edit-v1.md §2.1). Zero /
	// "" / 0 = never edited, and the view then emits no key at all. An edit
	// changes neither ReceivedAt nor the cursor built from it: the message
	// must not move in the topic because someone fixed a typo.
	EditedAt time.Time
	EditedBy string
	Revision int
	// IsParent is messages.is_parent (rdb 0034). 0 when the column is 0.
	IsParent int
	// TypedBy is messages.typed_by (rdb 0040); "" = the agent wrote it.
	TypedBy string
	// Responsible is messages.responsible (spec 068, rdb 0110): the seat
	// <id>@<box> that must deal with it; "" = nobody yet.
	Responsible string
	// Spec 067 (rdb 0112): messages.ref_task_id and messages.mirror_of;
	// "" = NULL.
	RefTaskID string
	MirrorOf  string
	// NoteToSelf is messages.note_to_self (rdb 0278): the WUI marks the line.
	NoteToSelf bool
	// SPL-952 (rdb 0060): the kind as set after sending. All three are zero
	// while nobody changed it, and the view then emits no override at all.
	Kind      string
	KindSetAt time.Time
	KindSetBy string
	// SPL-1024 (rdb 0069): a moved row's mark and its place now; zero while
	// the row is at home, and the view then carries no override.
	Move MoveMark
	// RowChannel is messages.channel, where the row is stored ("" = a DM).
	// A box reply inherits its topic's channel (hub channelOf) while its
	// signed envelope names none, so the view emits it beside the envelope
	// (CLE-77845: the WUI read such a channel reply as a DM).
	RowChannel string
	// Tags are the message's own tag slugs, sorted (spec 212 5.1, rdb 0423);
	// nil when untagged. Never its topic's.
	Tags []string
}

// ViewDelivery is a deliveries row as the viewer sees it (never changed).
type ViewDelivery struct {
	ToBox string
	State string
}

// ChannelRow is one channel seen in stored messages.
type ChannelRow struct {
	Channel string
	Count   int
	LastAt  time.Time
}

// newer orders (at, id) descending: true when a sorts before b.
func newer(aAt time.Time, aID string, bAt time.Time, bID string) bool {
	if !aAt.Equal(bAt) {
		return aAt.After(bAt)
	}
	return aID > bID
}

func (s *Memory) ViewBoxes(_ context.Context, tenant string) ([]ViewBox, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ViewBox
	for k, p := range s.pins {
		if k[0] != tenant {
			continue
		}
		out = append(out, ViewBox{
			BoxID: k[1], PubKey: p.pub, Revoked: p.revoked,
			LastHelloAt: s.boxes[k], Agents: append([]string{}, s.roster[k]...),
			SeatedAt: s.seatsLocked(k), Running: s.agentRun(k[0], k[1]),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].BoxID < out[j].BoxID })
	return out, nil
}

// liveLocked returns the tenant's messages still in retention.
func (s *Memory) liveLocked(tenant string, now time.Time) []*Message {
	var ms []*Message
	for k, m := range s.messages {
		if k[0] == tenant && m.ExpiresAt.After(now) {
			ms = append(ms, m)
		}
	}
	sort.Slice(ms, func(i, j int) bool { return newer(ms[j].ReceivedAt, ms[j].MsgID, ms[i].ReceivedAt, ms[i].MsgID) })
	return ms
}

func (s *Memory) ViewTopics(_ context.Context, tenant string, q TopicQuery) ([]TopicRow, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	byTask := map[string]*TopicRow{}
	match := map[string]bool{}
	seen := map[string]bool{}
	for _, m := range s.liveLocked(tenant, q.Now) { // oldest first
		if m.LoopID != "" || (q.Channel != "" && m.Channel != q.Channel) { // spec 182 5.2: no line of any topic
			continue
		}
		if (q.DM && m.Channel != "") || (len(q.Tags) > 0 && m.Channel == "") || (LineSkip{Boxes: q.SkipBoxes}).skips(m) { // spec 196 #1A
			continue
		}
		if q.Agent == "" || (m.FromID == q.Agent && (q.AgentBox == "" || m.FromBox == q.AgentBox)) ||
			(m.ToID == q.Agent && (q.AgentBox == "" || m.ToBox == q.AgentBox)) {
			match[m.TaskID] = true
		}
		if q.Reader != "" && !s.readableLocked(tenant, m, q.Reader, q.ReaderChannels) {
			continue
		}
		if q.Viewer == "" || m.FromID == q.Viewer || m.ToID == q.Viewer {
			seen[m.TaskID] = true
		}
		r := byTask[m.TaskID]
		if r == nil {
			r = &TopicRow{TaskID: m.TaskID, Channel: m.Channel, Parent: m.ParentTaskID, FirstAt: m.ReceivedAt, FirstMsg: m.Msg}
			byTask[m.TaskID] = r
		}
		r.LastAt = m.ReceivedAt
		r.Count++
		r.Kinds = append(r.Kinds, m.Kind)
		r.Parties = append(r.Parties, m.FromID+"@"+m.FromBox, m.ToID+"@"+m.ToBox)
	}
	var only map[string]bool
	if len(q.TaskIDs) > 0 {
		only = map[string]bool{}
		for _, id := range q.TaskIDs {
			only[id] = true
		}
	}
	var out []TopicRow
	for id, r := range byTask {
		if !match[id] || !seen[id] || (only != nil && !only[id]) {
			continue
		}
		if (q.Roots && r.Parent != "") || (q.Parent != "" && r.Parent != q.Parent) {
			continue
		}
		if q.NoIssues && s.iss.isTask(tenant, id) {
			continue
		}
		if s.topicArchivedLocked(tenant, id, q.Lobby) || !s.topicTaggedLocked(tenant, id, q.Tags) {
			continue
		}
		if !q.BeforeAt.IsZero() && !newer(q.BeforeAt, q.BeforeTask, r.LastAt, r.TaskID) {
			continue
		}
		r.Priority = s.topicPriorityLocked(tenant, id)
		if q.PriorityBand > 0 && r.Priority != q.PriorityBand {
			continue
		}
		r.Pause = s.topicPauseLocked(tenant, id)
		r.Tags = s.topicTagsLocked().slugs(tenant, strings.ToLower(id))
		r.BoxPins = slices.Clone(s.topicBoxPins[[2]string{tenant, strings.ToLower(id)}])
		out = append(out, *r)
	}
	sort.Slice(out, func(i, j int) bool { return newer(out[i].LastAt, out[i].TaskID, out[j].LastAt, out[j].TaskID) })
	if q.Limit > 0 && len(out) > q.Limit {
		out = out[:q.Limit]
	}
	return out, nil
}

// topicTaggedLocked: task carries every one of tags (none: any topic). s.mu
// is held.
func (s *Memory) topicTaggedLocked(tenant, task string, tags []string) bool {
	have := s.topicTagsLocked().links[[2]string{tenant, strings.ToLower(task)}]
	for _, slug := range tags {
		if _, ok := have[slug]; !ok {
			return false
		}
	}
	return true
}

// ViewTopicTags implements TopicTagViewer: each tagged topic counts once per
// tag when it passes the list's rules (a live channel line through the
// door, not archived, no issue discussion), with its count of such lines.
func (s *Memory) ViewTopicTags(_ context.Context, tenant string, q TopicTagListQuery) ([]TopicTagCount, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	lines := map[string]int{}
	for _, m := range s.liveLocked(tenant, q.Now) {
		if m.LoopID == "" && m.Channel != "" && (q.Reader == "" || readableBy(m.Channel, m.FromID, m.ToID, q.Reader, q.ReaderChannels)) {
			lines[strings.ToLower(m.TaskID)]++
		}
	}
	pairs := map[string][]TopicTagTopic{}
	for k, links := range s.topicTagsLocked().links {
		if k[0] != tenant || lines[k[1]] == 0 || s.iss.isTask(tenant, k[1]) || s.topicArchivedLocked(tenant, k[1], q.Lobby) {
			continue
		}
		for slug := range links {
			pairs[slug] = append(pairs[slug], TopicTagTopic{TaskID: k[1], Count: lines[k[1]]})
		}
	}
	return topicTagCountsOf(pairs), nil
}

// topicPriorityLocked is task's topic_priorities value, the default when
// nobody set one (Postgres: summary()'s priority column). s.mu is held.
func (s *Memory) topicPriorityLocked(tenant, task string) int {
	if p, ok := s.topicPrio[[2]string{tenant, strings.ToLower(task)}]; ok {
		return p.Priority
	}
	return TopicPriorityDefault
}

func (s *Memory) ViewTopic(_ context.Context, tenant string, q TopicMsgQuery) ([]ViewMsg, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ViewMsg
	ms := s.liveLocked(tenant, q.Now) // oldest first
	if q.Desc {
		for i, j := 0, len(ms)-1; i < j; i, j = i+1, j-1 {
			ms[i], ms[j] = ms[j], ms[i]
		}
	}
	for _, m := range ms {
		if m.TaskID != q.TaskID || m.LoopID != "" || (q.HideArchived && !m.ArchivedAt.IsZero()) {
			continue
		}
		if !q.AfterAt.IsZero() && !newer(m.ReceivedAt, m.MsgID, q.AfterAt, q.AfterID) {
			continue
		}
		if !q.BeforeAt.IsZero() && !newer(q.BeforeAt, q.BeforeID, m.ReceivedAt, m.MsgID) {
			continue
		}
		if q.Reader != "" && !s.readableLocked(tenant, m, q.Reader, q.ReaderChannels) {
			continue
		}
		out = append(out, s.viewMsgLocked(tenant, m))
		if q.Limit > 0 && len(out) == q.Limit {
			break
		}
	}
	return out, nil
}

// viewMsgLocked is m as a view row, with its revision and deliveries.
func (s *Memory) viewMsgLocked(tenant string, m *Message) ViewMsg {
	v := ViewMsg{MsgID: m.MsgID, ReceivedAt: m.ReceivedAt, Env: m.Env, Deliveries: []ViewDelivery{},
		EditedAt: m.EditedAt, EditedBy: m.EditedBy, IsParent: parentBit(m.IsParent), TypedBy: m.TypedBy, Responsible: m.Responsible,
		RefTaskID: m.RefTaskID, MirrorOf: m.MirrorOf, Move: viewMove(m), RowChannel: m.Channel, NoteToSelf: m.NoteToSelf,
		Tags: s.topicTagsLocked().msg.slugs(tenant, m.MsgID)}
	if !m.KindSetAt.IsZero() {
		v.Kind, v.KindSetAt, v.KindSetBy = m.Kind, m.KindSetAt, m.KindSetBy
	}
	if revs := s.revisions[[2]string{tenant, m.MsgID}]; len(revs) > 0 {
		v.Revision = revs[len(revs)-1].Revision
	}
	for k, d := range s.deliveries {
		if k[0] == tenant && k[1] == m.MsgID {
			v.Deliveries = append(v.Deliveries, ViewDelivery{ToBox: k[2], State: d.state})
		}
	}
	sort.Slice(v.Deliveries, func(i, j int) bool { return v.Deliveries[i].ToBox < v.Deliveries[j].ToBox })
	return v
}

func (s *Memory) ViewChannels(_ context.Context, tenant string, now time.Time) ([]ChannelRow, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	byCh := map[string]*ChannelRow{}
	for _, m := range s.liveLocked(tenant, now) {
		if m.Channel == "" || m.LoopID != "" { // spec 182 5.2
			continue
		}
		r := byCh[m.Channel]
		if r == nil {
			r = &ChannelRow{Channel: m.Channel}
			byCh[m.Channel] = r
		}
		r.Count++
		r.LastAt = m.ReceivedAt
	}
	out := []ChannelRow{}
	for _, r := range byCh {
		out = append(out, *r)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Channel < out[j].Channel })
	return out, nil
}

// readableLocked is readableBy plus the DM agent case (rdb 0228, spec 151
// 4.1): an agent added to a DM writes to one end, and the other end reads
// it too. s.mu is held.
func (s *Memory) readableLocked(tenant string, m *Message, reader string, chans []string) bool {
	return readableBy(m.Channel, m.FromID, m.ToID, reader, chans) || s.readableByDMAgentLocked(tenant, m, reader)
}

// readableBy is the rdb 0028 read door on one message: a public channel, a
// channel the reader is in, or a DM the reader is an end of.
func readableBy(channel, from, to, reader string, chans []string) bool {
	if channel == "" {
		return from == reader || to == reader
	}
	if ChannelPublic(channel) {
		return true
	}
	for _, c := range chans {
		if c == channel {
			return true
		}
	}
	return false
}
