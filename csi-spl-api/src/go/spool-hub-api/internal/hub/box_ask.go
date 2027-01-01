package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Asks to the orchestrator (CLE-77929, owner bug t1 2f7996aa): a blocker,
// task or escalation sent to the fleet lease's orch holder is also recorded
// here, so it survives a busy inbox, a lost poke and the holder's death. Ask
// frames ride a one-shot role=cli session:
//
//	ask_op put      - record a new open ask (idempotent on ask_id, the msg_id
//	                  that carried it: a journal replay changes nothing);
//	                  discussion is the owner topic it works for (rdb 0241),
//	                  else resolved from a topic dispatch-<topic8>
//	ask_op list     - each ask carries its discussion's priority (1..5)
//	ask_op list     - {page} answers one page, {page, stream} every page of one
//	                  read as its own frame (box_ask_page.go)
//	ask_op list     - the fleet's open asks to a role, oldest first (all: + closed week)
//	                  a list of role orch (not all) also carries p1_open, the
//	                  unfinished issues of the priority-1 discussions
//	                  (SPL-9515, fleet_prio_one_open.go)
//	ask_op ack      - in progress, by <ID>@<box>
//	                  {only_queued: true} takes only a queued row: a
//	                  second claim, by the same id too, is 409 ask_held
//	                  (SPL-9991); without it an ack by the holder repeats
//	ask_op done     - closed, reason optional
//	ask_op decline  - closed, reason required
//	ask_op raise    - the lease tick re-raised it (raised_n + 1)
//	ask_op escalate - the lease tick told the owner (once)
//	ask_op release  - the lease tick: the holder's acquisition lock expired,
//	                  acked -> open (acked_by stays: the last holder)
//	ask_op dead     - the lease tick: the delivery limit was reached, closed
//	                  as dead (Kafka's archived), reason required
//	ask_op queue    - a spawn request waits for room (rdb 0180): queued, with
//	                  its position; never raised or escalated. placement
//	                  "<vendor>:<slug>" is optional; class (ci, refactor,
//	                  bug, feature; rdb 0195) is required unless stored,
//	                  flag urgent | bypass (+ flag_msg, the owner's msg id);
//	                  parked (paused, "parked" says why) on an archived
//	                  discussion; 409 ask_unlinked on one the hub holds
//	                  nowhere, or without a discussion and an
//	                  issue (fleet_row_links.go, spec 153 3.44)
//	ask_op position - {ask_id, by, before, after, owner_msg}: move a queued
//	                  row between two neighbours on the owner's word (spec
//	                  153 3.22.7, fleet_ask_order.go); rank_by records it
//	ask_op holds    - {by, role, holds: {ask_id: reason}}: the placer's whole
//	                  map of the rows it passed over this tick (spec 153
//	                  3.22.8, fleet_queue_view.go); writes hold_reason only
//	                  where it changed, a row left out is cleared
//
// The OD pool's jobs, role od (spec 134 3.3-3.4, rdb 0183; nothing calls them
// before P3/P4, the lease keeps doing all OD work):
//
//	ask_op enqueue   - insert a job {ask_id, kind, from, topic, summary,
//	                   issue_key, dedupe_key, vendor_allow, needs, lease_s,
//	                   needs_owner}; 409 ask_duplicate names the open one
//	ask_op lock-next - {seat, vendor, harness, caps}: the hub locks the oldest
//	                   lockable job of od_pool.kinds for the seat (asks: [] =
//	                   none; dead: the rows dead-lettered on the way). There
//	                   is no lock of a named job: no judgement in the lock path
//	ask_op renew | done | decline | release - {ask_id, by, gen}: the holder
//	                   at its gen, else 409 ask_held; release {by, no ask_id}
//	                   frees every job of the seat (the supervisor's kill);
//	                   release {refuse: <harness>} adds it to not_by
//	ask_op reopen    - needs_owner -> open (a human answered)
//	ask_op pool      - read the od_pool row; {set: true, ...} writes it
//	ask_op list      - {role: od, free: true}: the jobs a seat could lock now
//
// The record states follow Kafka's share groups (KIP-932, CLE-77942); the
// lock timeout and the delivery limit are the tick's knobs, not the hub's.
// Closing a closed ask is 409 with the current row, so the second closer
// learns who closed it. The hub stamps every time with its own clock and
// answers age_s / quiet_s from it. Who may: any box pinned in the tenant (the
// hello proved its key); the writing box is recorded from the session.

// AskRow is one ask on the wire, in both directions.
type AskRow struct {
	AskID        string   `json:"ask_id"`
	Role         string   `json:"role"`
	Kind         string   `json:"kind"`
	From         string   `json:"from"`
	Topic        string   `json:"topic"`
	Discussion   string   `json:"discussion,omitempty"`     // rdb 0241: the owner topic uuid it works for
	SourceMsgIDs []string `json:"source_msg_ids,omitempty"` // spec 195 G8: source message uuids the ask acts on
	Summary      string   `json:"summary"`
	State        string   `json:"state,omitempty"`
	DeadlineAt   string   `json:"deadline_at,omitempty"`
	AckedBy      string   `json:"acked_by,omitempty"`
	ClosedBy     string   `json:"closed_by,omitempty"`
	Reason       string   `json:"reason,omitempty"`
	RaisedN      int      `json:"raised_n"`
	RaisedAt     string   `json:"raised_at,omitempty"`
	EscalatedAt  string   `json:"escalated_at,omitempty"`
	EnqueuedAt   string   `json:"enqueued_at,omitempty"`
	Placement    string   `json:"placement,omitempty"`
	Class        string   `json:"class,omitempty"`
	Flag         string   `json:"flag,omitempty"`
	FlagMsg      string   `json:"flag_msg,omitempty"`
	FlagBy       string   `json:"flag_by,omitempty"`
	FlagAt       string   `json:"flag_at,omitempty"`
	Priority     int      `json:"priority,omitempty"` // list: the effective priority 1..5 (spec 153 3.22.6)
	// spec 153 3.22.6-3.22.7 (rdb 0323): own | discussion | default; who set
	// the ask's own priority; its dragged rank (absent = none) and who dragged it
	PrioritySource string `json:"priority_source,omitempty"`
	PriorityBy     string `json:"priority_by,omitempty"`
	Blocks         int    `json:"blocks,omitempty"` // queued rows waiting on this land / rebase / takeover row or review seat (SPL-8996, SPL-9148)
	QueueRank      int64  `json:"queue_rank,omitempty"`
	RankBy         string `json:"rank_by,omitempty"`
	// spec 153 3.22.8 (rdb 0323): why the placer passed it over on its last
	// tick, written by ask_op holds; absent = waiting for room
	HoldReason string `json:"hold_reason,omitempty"`
	Position   int    `json:"position,omitempty"`
	QueueLen   int    `json:"queue_len,omitempty"`
	WriterBox  string `json:"writer_box,omitempty"`
	// role od (rdb 0183)
	LockUntil string `json:"lock_until,omitempty"`
	LeaseS    int    `json:"lease_s,omitempty"`
	Gen       int64  `json:"gen,omitempty"`
	DedupeKey string `json:"dedupe_key,omitempty"`
	IssueKey  string `json:"issue_key,omitempty"` // od enqueue; a queued spawn request's issue too (SPL-8520)
	BriefSHA  string `json:"brief_sha,omitempty"` // rdb 0406: a queued spawn request's brief blob, any box of the tenant reads it
	// rdb 0413 (SPL-8975): the brief's Priority: line the queue op carried, 1..5; absent = none
	BriefPriority int      `json:"brief_priority,omitempty"`
	VendorAllow   string   `json:"vendor_allow,omitempty"`
	Needs         string   `json:"needs,omitempty"`
	NotBy         []string `json:"not_by,omitempty"`
	CreatedAt     string   `json:"created_at,omitempty"`
	UpdatedAt     string   `json:"updated_at,omitempty"`
	AgeS          int64    `json:"age_s"`
	QuietS        int64    `json:"quiet_s"`
	// a queue op's answer only: why the row was parked (paused) in place of
	// queued, naming its archived discussion (spec 153 3.44)
	Parked string `json:"parked,omitempty"`
}

// askUpdate is an update request's Ask object; List is a list request's.
type askUpdate struct {
	AskID     string `json:"ask_id"`
	By        string `json:"by"`
	Reason    string `json:"reason"`
	Placement string `json:"placement"`
	Class     string `json:"class"`     // queue (rdb 0195)
	Flag      string `json:"flag"`      // queue: urgent | bypass
	FlagMsg   string `json:"flag_msg"`  // queue, bypass: the owner message id
	IssueKey  string `json:"issue_key"` // queue: the lane's issue, SPL-n (SPL-8520)
	BriefSHA  string `json:"brief_sha"` // queue: the brief's sha256 hub blob (rdb 0406)
	// queue: the brief's Priority: line, 1..5; 0 keeps the stored one (rdb 0413, SPL-8975)
	BriefPriority int    `json:"brief_priority"`
	Role          string `json:"role"`
	All           bool   `json:"all"`
	Free          bool   `json:"free"`   // list, role od: only the jobs a seat could lock now
	Gen           int64  `json:"gen"`    // role od: the holder's fence
	Refuse        string `json:"refuse"` // role od release: the harness joins not_by
	Page          bool   `json:"page"`   // list: answer one page, Next names the rest (SPL-4018)
	After         string `json:"after"`  // list, page: the Next of the page before
	Stream        bool   `json:"stream"` // list, page: send every page of this one read, unasked (SPL-9765)
	// ack: take the row only while it is queued; a second claim, by the same id
	// too, is 409 ask_held (SPL-9991, spec 157 4.19.6 J6). Absent = as before
	OnlyQueued bool `json:"only_queued"`
}

// odEnqueue is an enqueue request's Ask object.
type odEnqueue struct {
	AskRow
	NeedsOwner bool `json:"needs_owner"`
}

// odLockReq is a lock-next request's Ask object.
type odLockReq struct {
	Seat    string   `json:"seat"`
	Vendor  string   `json:"vendor"`
	Harness string   `json:"harness"`
	Caps    []string `json:"caps"`
}

// PoolRow is the od_pool row on the wire; a pool request with Set writes it.
type PoolRow struct {
	Set       bool     `json:"set,omitempty"`
	By        string   `json:"by,omitempty"`
	ClaudeN   *int     `json:"claude_n,omitempty"`
	GrokN     *int     `json:"grok_n,omitempty"`
	MinBoxes  *int     `json:"min_boxes,omitempty"`
	VendorOut *string  `json:"vendor_out,omitempty"`
	OutUntil  *string  `json:"out_until,omitempty"`
	Kinds     []string `json:"kinds"`
	UpdatedBy string   `json:"updated_by,omitempty"`
	WriterBox string   `json:"writer_box,omitempty"`
	UpdatedAt string   `json:"updated_at,omitempty"`
}

// askAnswer is the reply object.
type askAnswer struct {
	Fleet   string   `json:"fleet"`
	Created bool     `json:"created"`
	Asks    []AskRow `json:"asks"`
	Dead    []AskRow `json:"dead,omitempty"` // lock-next: the jobs it dead-lettered
	Pool    *PoolRow `json:"pool,omitempty"`
	// category: what the op recorded (spec 143 4.4, categories.go)
	Category *AskCategoryRow `json:"category,omitempty"`
	// list with page: the cursor of the next page; "" = this was the last
	Next string `json:"next,omitempty"`
	// list with stream: the page Next names follows on this socket, unasked
	More bool `json:"more,omitempty"`
	// list of the open orch asks, first page: what is left of the priority-1
	// discussions (SPL-9515, fleet_prio_one_open.go); absent = not read
	P1Open *prioOneOpenJSON `json:"p1_open,omitempty"`
	// the answer sent after this one (More), from the same read
	follow *askAnswer
}

func askTime(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.UTC().Format(time.RFC3339)
}

func askRow(a store.FleetAsk) AskRow {
	return AskRow{AskID: a.AskID, Role: a.Role, Kind: a.Kind, From: a.From, Topic: a.Topic, Discussion: a.Discussion, SourceMsgIDs: a.SourceMsgIDs, Summary: a.Summary, State: a.State,
		DeadlineAt: askTime(a.DeadlineAt), AckedBy: a.AckedBy, ClosedBy: a.ClosedBy, Reason: a.Reason,
		RaisedN: a.RaisedN, RaisedAt: askTime(a.RaisedAt), EscalatedAt: askTime(a.EscalatedAt),
		EnqueuedAt: askTime(a.EnqueuedAt), Placement: a.Placement,
		Class: a.Class, Flag: a.Flag, FlagMsg: a.FlagMsg, FlagBy: a.FlagBy, FlagAt: askTime(a.FlagAt), Priority: a.Priority,
		PrioritySource: a.PrioritySource, PriorityBy: a.PriorityBy, Blocks: a.Blocks, QueueRank: a.QueueRank, RankBy: a.RankBy, HoldReason: a.HoldReason, Position: a.Position, QueueLen: a.QueueLen, WriterBox: a.WriterBox,
		LockUntil: askTime(a.LockUntil), LeaseS: a.LeaseS, Gen: a.Gen, DedupeKey: a.DedupeKey, IssueKey: a.IssueKey, BriefSHA: a.BriefSHA, BriefPriority: a.BriefPriority,
		VendorAllow: a.VendorAllow, Needs: a.Needs, NotBy: a.NotBy,
		CreatedAt: askTime(a.CreatedAt), UpdatedAt: askTime(a.UpdatedAt),
		AgeS: int64(a.Age.Seconds()), QuietS: int64(a.Quiet.Seconds())}
}

func askRows(as []store.FleetAsk) []AskRow {
	out := []AskRow{}
	for _, a := range as {
		out = append(out, askRow(a))
	}
	return out
}

func poolRow(p store.OdPool) *PoolRow {
	until := askTime(p.OutUntil)
	return &PoolRow{ClaudeN: &p.ClaudeN, GrokN: &p.GrokN, MinBoxes: &p.MinBoxes, VendorOut: &p.VendorOut, OutUntil: &until,
		Kinds: append([]string{}, p.Kinds...), UpdatedBy: p.UpdatedBy, WriterBox: p.WriterBox, UpdatedAt: askTime(p.UpdatedAt)}
}

// onAsk answers an ask frame.
func (s *Server) onAsk(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "an ask frame needs msg_id (a UUID) to pair the reply")
		return
	}
	out, ae := s.boxAsk(ctx, x, f)
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	for p := &out; p != nil; p = p.follow {
		raw, err := json.Marshal(p)
		if err != nil {
			x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
			return
		}
		if x.write(ctx, wire.Frame{Type: wire.TAsk, MsgID: id, AskOp: f.AskOp, Fleet: f.Fleet, Ask: raw}) != nil {
			return
		}
	}
}

// boxAsk checks the frame and records, updates or lists the asks.
func (s *Server) boxAsk(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	if !store.FleetNameRe.MatchString(f.Fleet) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "fleet must be a lowercase slug ([a-z0-9-], up to 32)"}
	}
	if f.AskOp != store.AskAck && askOnlyQueued(f.Ask) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "only_queued goes with an ack only"}
	}
	switch f.AskOp {
	case "put":
		return s.askPut(ctx, x, f)
	case "list":
		return s.askList(ctx, x, f)
	case "enqueue":
		return s.askEnqueue(ctx, x, f)
	case "lock-next":
		return s.askLockNext(ctx, x, f)
	case "pool":
		return s.askPool(ctx, x, f)
	case "category":
		return s.askCategory(ctx, x, f)
	case "position":
		return s.askPosition(ctx, x, f) // spec 153 3.22.7, fleet_ask_order.go
	case "holds", "holds_merge":
		return s.askHolds(ctx, x, f) // spec 153 3.22.8, spec 206 held-markers 5.5; fleet_queue_view.go
	default:
		return s.askUpdate(ctx, x, f)
	}
}

// askOnlyQueued reports whether an ask object sets only_queued (SPL-9991,
// spec 157 4.19.6). The condition goes with an ack only, so boxAsk refuses it
// on every other op before the op is dispatched. A missing body, one that is
// no object, or a field that is no bool reads false: the op's own check then
// answers as it always did.
func askOnlyQueued(raw json.RawMessage) bool {
	if len(raw) == 0 {
		return false
	}
	var in struct {
		OnlyQueued bool `json:"only_queued"`
	}
	return json.Unmarshal(raw, &in) == nil && in.OnlyQueued
}

func (s *Server) askPut(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in AskRow
	if err := json.Unmarshal(f.Ask, &in); err != nil {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be an ask object"}
	}
	if in.Role == "" {
		in.Role = "orch"
	}
	var ae *issueErr
	if in.From, ae = s.resolveAgent(ctx, x.tenant, in.From, ""); ae != nil {
		return askAnswer{}, ae
	}
	a := store.FleetAsk{Fleet: f.Fleet, AskID: in.AskID, Role: in.Role, Kind: in.Kind, From: in.From, Topic: in.Topic, Summary: in.Summary,
		Discussion: strings.ToLower(strings.TrimSpace(in.Discussion)), SourceMsgIDs: normSourceMsgIDs(in.SourceMsgIDs)}
	if a.Discussion == "" {
		a.Discussion = s.askDiscussion(ctx, x.tenant, in.Topic)
	}
	if in.DeadlineAt != "" {
		t, err := time.Parse(time.RFC3339, in.DeadlineAt)
		if err != nil {
			return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "deadline_at must be RFC 3339"}
		}
		a.DeadlineAt = t.UTC()
	}
	if why := store.CheckFleetAsk(a); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	got, created, err := s.o.Store.PutFleetAsk(ctx, x.tenant, a, x.box, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("ask", a.AskID).Msg("fleet ask put")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("ask", got.AskID).
		Str("kind", got.Kind).Str("from", got.From).Bool("created", created).Msg("fleet ask put")
	return askAnswer{Fleet: f.Fleet, Created: created, Asks: []AskRow{askRow(got)}}, nil
}

// normSourceMsgIDs normalises wire input (trim + lowercase, mirroring
// Discussion above) before store.CheckFleetAsk; store API callers and the
// shell validate lowercase UUIDs directly.
func normSourceMsgIDs(ids []string) []string {
	if len(ids) == 0 {
		return nil
	}
	out := make([]string, len(ids))
	for i, id := range ids {
		out[i] = strings.ToLower(strings.TrimSpace(id))
	}
	return out
}

// askDispatchTopicRe is a dispatcher's task id for an owner topic,
// dispatch-<topic8>; the group is the topic's short id.
var askDispatchTopicRe = regexp.MustCompile(`^dispatch-([0-9a-f]{8})$`)

// askDiscussion resolves the owner topic an ask works for from its topic
// dispatch-<topic8> (spec 150 row B9, panel F3): the one topic of the
// workspace that starts with topic8; "" for none or two (never guessed), for
// any other topic, and when the lookup fails (the ask is recorded anyway).
// With no topic of the workspace, the one topic of another workspace whose
// priority the workspace holds (the operator copy, SPL-5905) starting with
// topic8 (SPL-8085: an op ask for an owner topic of csitea had none, so it
// ranked at the default whatever the owner set); the rdb 0390 trigger links
// an ask enqueued before the set.
func (s *Server) askDiscussion(ctx context.Context, tenant, topic string) string {
	m := askDispatchTopicRe.FindStringSubmatch(topic)
	d, ok := s.issueDiscussionStore()
	if m == nil || !ok {
		return ""
	}
	ids, err := d.TopicsByPrefix(ctx, tenant, m[1], 2)
	if pp, set := s.o.Store.(store.TopicPriorityPrefixes); err == nil && len(ids) == 0 && set {
		ids, err = pp.SetTopicsByPrefix(ctx, tenant, m[1], 2)
	}
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("topic", topic).Msg("fleet ask discussion")
		return ""
	}
	if len(ids) != 1 {
		return ""
	}
	return ids[0]
}

func (s *Server) askList(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in askUpdate
	if len(f.Ask) > 0 {
		if err := json.Unmarshal(f.Ask, &in); err != nil {
			return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be {role, all} for a list"}
		}
	}
	if in.Role != "" && !store.FleetNameRe.MatchString(in.Role) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "role must be a lowercase slug"}
	}
	if in.Free && in.Role != store.OdRole {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "free lists role od only"}
	}
	as, err := s.o.Store.ListFleetAsks(ctx, x.tenant, f.Fleet, in.Role, in.All, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet ask list")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	out := askAnswer{Fleet: f.Fleet, Asks: []AskRow{}}
	if in.Role == "orch" && !in.All && in.After == "" {
		out.P1Open = s.prioOneOpen(ctx, x.tenant)
	}
	now := s.o.Now()
	kept := []store.FleetAsk{}
	for _, a := range as {
		if !in.Free || store.OdFree(a, now) {
			kept = append(kept, a)
		}
	}
	if !in.Page {
		out.Asks = askRows(kept)
		return out, nil
	}
	var ae *issueErr
	if out.Asks, out.Next, ae = askPage(kept, in.After); ae == nil && in.Stream {
		ae = askFollow(&out, kept)
	}
	return out, ae
}

func (s *Server) askUpdate(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in askUpdate
	if err := json.Unmarshal(f.Ask, &in); err != nil {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be {ask_id, by, reason}"}
	}
	var ae *issueErr
	if in.By, ae = s.resolveAgent(ctx, x.tenant, in.By, ""); ae != nil {
		return askAnswer{}, ae
	}
	if f.AskOp == store.AskRelease && in.AskID == "" {
		return s.askReleaseSeat(ctx, x, f, in.By)
	}
	if in.Refuse != "" && (f.AskOp != store.AskRelease || !store.OdVendorRe.MatchString(in.Refuse)) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "refuse is a release's harness name (claude, grok, vibe)"}
	}
	if why := store.CheckFleetAskOp(f.AskOp, in.By, in.Reason); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	if !store.AskIDRe.MatchString(in.AskID) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask_id must be a lowercase UUID"}
	}
	if !store.AskPlacementRe.MatchString(in.Placement) {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "placement must be <vendor>:<slug> (lowercase)"}
	}
	if why := store.CheckAskClass(in.Class, in.Flag, in.FlagMsg); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	if (in.Class != "" || in.Flag != "") && f.AskOp != store.AskQueue {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "class and flag go with a queue op only"}
	}
	if why := store.CheckAskBrief(f.AskOp, in.IssueKey, in.BriefSHA); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	if why := store.CheckAskBriefPriority(f.AskOp, in.BriefPriority); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	if ae := s.askTopicGate(ctx, x, f, in.AskID); ae != nil {
		return askAnswer{}, ae
	}
	u := store.AskUpdate{Fleet: f.Fleet, AskID: in.AskID, Op: f.AskOp, By: in.By, Reason: in.Reason, Placement: in.Placement,
		Class: in.Class, Flag: in.Flag, FlagMsg: in.FlagMsg, IssueKey: in.IssueKey, BriefSHA: in.BriefSHA, BriefPriority: in.BriefPriority, Gen: in.Gen, Refuse: in.Refuse, OnlyQueued: in.OnlyQueued}
	got, err := s.o.Store.UpdateFleetAsk(ctx, x.tenant, u, x.box, s.o.Now())
	switch {
	case errors.Is(err, store.ErrNotFound):
		return askAnswer{}, &issueErr{http.StatusNotFound, "unknown_ask", "no such ask in this fleet"}
	case errors.Is(err, store.ErrConflict):
		return askAnswer{}, &issueErr{http.StatusConflict, "ask_closed",
			"already " + got.State + " by " + got.ClosedBy + ": " + got.Reason}
	case errors.Is(err, store.ErrAskHeld):
		return askAnswer{}, &issueErr{http.StatusConflict, "ask_held", askHeldDetail(got)}
	case errors.Is(err, store.ErrAskClass):
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame",
			"a queued ask needs class ci, refactor, bug or feature (stored: '" + got.Class + "'); flag urgent goes with bug, bypass with feature"}
	case errors.Is(err, store.ErrAskUnlinked):
		return askAnswer{}, askUnlinked(got, in.IssueKey)
	case errors.Is(err, store.ErrAskRole):
		return askAnswer{}, &issueErr{http.StatusConflict, "ask_op_refused",
			f.AskOp + " does not apply to a role " + got.Role + " ask in state " + got.State}
	case err != nil:
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("ask", in.AskID).Msg("fleet ask update")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("ask", got.AskID).
		Str("op", f.AskOp).Str("by", in.By).Str("state", got.State).Msg("fleet ask update")
	if got.State == "queued" {
		return askAnswer{Fleet: f.Fleet, Asks: []AskRow{s.askQueuedAnswer(ctx, x, f.Fleet, got)}}, nil
	}
	return askAnswer{Fleet: f.Fleet, Asks: []AskRow{askRow(got)}}, nil
}

// askEnqueue inserts an od job (spec 134 3.5: code inserts rows).
func (s *Server) askEnqueue(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in odEnqueue
	if err := json.Unmarshal(f.Ask, &in); err != nil {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be an od job object"}
	}
	var ae *issueErr
	if in.From, ae = s.resolveAgent(ctx, x.tenant, in.From, ""); ae != nil {
		return askAnswer{}, ae
	}
	a := store.FleetAsk{Fleet: f.Fleet, AskID: in.AskID, Kind: in.Kind, From: in.From, Topic: in.Topic, Summary: in.Summary,
		IssueKey: in.IssueKey, DedupeKey: in.DedupeKey, VendorAllow: in.VendorAllow, Needs: in.Needs, LeaseS: in.LeaseS}
	if in.DeadlineAt != "" {
		t, err := time.Parse(time.RFC3339, in.DeadlineAt)
		if err != nil {
			return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "deadline_at must be RFC 3339"}
		}
		a.DeadlineAt = t.UTC()
	}
	if why := store.CheckOdJob(a); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	got, created, err := s.o.Store.EnqueueOdJob(ctx, x.tenant, a, in.NeedsOwner, x.box, s.o.Now())
	switch {
	case errors.Is(err, store.ErrAskDuplicate):
		return askAnswer{}, &issueErr{http.StatusConflict, "ask_duplicate",
			"an open " + got.Kind + " job holds dedupe_key " + got.DedupeKey + ": " + got.AskID + " (" + got.State + ")"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("ask", a.AskID).Msg("od job enqueue")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("ask", got.AskID).
		Str("kind", got.Kind).Str("state", got.State).Bool("created", created).Msg("od job enqueue")
	return askAnswer{Fleet: f.Fleet, Created: created, Asks: []AskRow{askRow(got)}}, nil
}

// askLockNext locks the next job for a seat. The box cap is the session's
// box, never the caller's word.
func (s *Server) askLockNext(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in odLockReq
	if err := json.Unmarshal(f.Ask, &in); err != nil {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be {seat, vendor, harness, caps}"}
	}
	var ae *issueErr
	if in.Seat, ae = s.resolveAgent(ctx, x.tenant, in.Seat, ""); ae != nil {
		return askAnswer{}, ae
	}
	q := store.OdLock{Fleet: f.Fleet, Seat: in.Seat, Vendor: in.Vendor, Harness: in.Harness, Caps: in.Caps}
	if why := store.CheckOdLock(q); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	got, ok, dead, err := s.o.Store.LockNextOdJob(ctx, x.tenant, q, x.box, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("seat", q.Seat).Msg("od lock-next")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	out := askAnswer{Fleet: f.Fleet, Asks: []AskRow{}}
	if len(dead) > 0 {
		out.Dead = askRows(dead)
	}
	if ok {
		out.Asks = append(out.Asks, askRow(got))
		s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("ask", got.AskID).
			Str("seat", got.AckedBy).Int64("gen", got.Gen).Int("lost", got.RaisedN).Msg("od lock-next")
	}
	return out, nil
}

// askReleaseSeat frees every job a seat holds (spec 134 3.3, release on kill).
func (s *Server) askReleaseSeat(ctx context.Context, x *session, f wire.Frame, seat string) (askAnswer, *issueErr) {
	if !store.ValidAskAgent(seat) || seat == "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "by must be the seat, <ID>@<box>"}
	}
	as, err := s.o.Store.ReleaseOdSeat(ctx, x.tenant, f.Fleet, seat, x.box, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("seat", seat).Msg("od release seat")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("seat", seat).
		Int("released", len(as)).Msg("od release seat")
	return askAnswer{Fleet: f.Fleet, Asks: askRows(as)}, nil
}

// askPool reads the od_pool row, or with set merges the given fields into it.
func (s *Server) askPool(ctx context.Context, x *session, f wire.Frame) (askAnswer, *issueErr) {
	var in PoolRow
	if len(f.Ask) > 0 {
		if err := json.Unmarshal(f.Ask, &in); err != nil {
			return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "ask must be a pool object"}
		}
	}
	p, err := s.o.Store.GetOdPool(ctx, x.tenant, f.Fleet)
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("od pool get")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	if !in.Set {
		return askAnswer{Fleet: f.Fleet, Asks: []AskRow{}, Pool: poolRow(p)}, nil
	}
	var ae *issueErr
	if in.By, ae = s.resolveAgent(ctx, x.tenant, in.By, ""); ae != nil {
		return askAnswer{}, ae
	}
	if !store.ValidAskAgent(in.By) || in.By == "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "by must be the writer, <ID>@<box>"}
	}
	if ae := mergePool(&p, in); ae != nil {
		return askAnswer{}, ae
	}
	if why := store.CheckOdPool(p); why != "" {
		return askAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
	}
	if p, err = s.o.Store.PutOdPool(ctx, x.tenant, p, in.By, x.box, s.o.Now()); err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("od pool put")
		return askAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("by", in.By).
		Strs("kinds", p.Kinds).Int("claude_n", p.ClaudeN).Int("grok_n", p.GrokN).Msg("od pool put")
	return askAnswer{Fleet: f.Fleet, Asks: []AskRow{}, Pool: poolRow(p)}, nil
}

// mergePool sets the fields a pool write names; the rest keep their value.
func mergePool(p *store.OdPool, in PoolRow) *issueErr {
	for _, kv := range []struct {
		src *int
		dst *int
	}{{in.ClaudeN, &p.ClaudeN}, {in.GrokN, &p.GrokN}, {in.MinBoxes, &p.MinBoxes}} {
		if kv.src != nil {
			*kv.dst = *kv.src
		}
	}
	if in.VendorOut != nil {
		p.VendorOut = *in.VendorOut
	}
	if in.OutUntil != nil {
		p.OutUntil = time.Time{}
		if *in.OutUntil != "" {
			t, err := time.Parse(time.RFC3339, *in.OutUntil)
			if err != nil {
				return &issueErr{http.StatusBadRequest, "bad_frame", "out_until must be RFC 3339 or empty"}
			}
			p.OutUntil = t.UTC()
		}
	}
	if in.Kinds != nil {
		p.Kinds = in.Kinds
	}
	return nil
}

// askHeldDetail names who holds the lock (spec 134 3.3: a second ack, or an
// od op off the holder's gen, is 409 naming the holder).
func askHeldDetail(a store.FleetAsk) string {
	if a.State != "acked" {
		return "not locked (" + a.State + "): the lock was lost"
	}
	d := "held by " + a.AckedBy
	if a.Role == store.OdRole {
		d += " at gen " + strconv.FormatInt(a.Gen, 10)
	}
	return d
}

// askQueuePosition fills a queued ask's position from its role's list, so
// the enqueue answer can say "position N of M" (best effort: 0 when the
// list fails, the row itself is already stored).
func (s *Server) askQueuePosition(ctx context.Context, tenant, fleet string, a store.FleetAsk) store.FleetAsk {
	as, err := s.o.Store.ListFleetAsks(ctx, tenant, fleet, a.Role, false, s.o.Now())
	if err != nil {
		return a
	}
	for _, q := range as {
		if q.AskID == a.AskID {
			a.Position, a.QueueLen = q.Position, q.QueueLen
		}
	}
	return a
}
