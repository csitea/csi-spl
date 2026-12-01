package store

import (
	"context"
	"slices"
	"sort"
	"strings"
	"time"
)

// Channel loops (spec 182 v0.10 sections 9.5-9.8.1, row C1, rdb 0338). The
// owner (HUM-10, t1 cbb1897b, msgs 1d74013c, 3e75de18, 3fb74ba3): "add the
// loops feature on the channel level as well ... for each topic in the
// channel"; poll 13fb1941 msg facaaf33 (CL1 A, CL2 B, CL3 B, CL4 B).
//
//   - a channel loop is one channel_loops row: a topic loop's prompt, its
//     ONE trigger (t1 6e8c1cdb msg febf1db4) and that trigger's field, set
//     once on the channel and read at fire time for every open topic in it
//     (9.3: never copied into topic_loops);
//   - its runtime on one topic (the 12/h counter, the awaited agent, the
//     idle count) is a channel_loop_state row, made on first use;
//   - a fire counts three caps in one locked step (9.6): 12/h on the topic,
//     60/h on the loop, 120/h summed over the channel's loops; a refusal
//     counts nothing.
//
// The validation, the due times and the claim move are the topic loop's
// (topic_loop.go), applied to the loop as a TopicLoop (channelLoopAsTopic),
// so the two kinds of loop cannot drift.

// The bounds of 9.6 and the scan page of 9.6 point 4.
const (
	ChannelLoopsMax            = 20  // max loops per channel
	ChannelLoopCapDefault      = 60  // SPOOL_HUB_CHANNEL_LOOP_CAP: fires per channel loop per hour across all topics (CL4 B)
	ChannelLoopTotalCapDefault = 120 // SPOOL_HUB_CHANNEL_TOTAL_CAP: total fires per hour summed across all loops of one channel
	ChannelOpenTopicsPage      = 100 // keyset page size for newest-first open-topic scans
)

// Outcome strings returned by CountChannelLoopFire (9.6).
const (
	ChannelFireOK         = ""            // fire counted across all three caps
	ChannelFireTopicCap   = "topic_cap"   // per-(loop_id, task_id) 12/h cap reached; ticker skips topic
	ChannelFireLoopCap    = "loop_cap"    // per-channel-loop 60/h cap reached; ticker stops loop
	ChannelFireChannelCap = "channel_cap" // per-channel total 120/h cap reached; ticker stops loop
	ChannelFireInactive   = "inactive"    // loop paused, channel archived, or row gone
)

// channelLoopClaimDefault is the claims' limit when none is given.
const channelLoopClaimDefault = 100

// ChannelLoop is one channel_loops row.
type ChannelLoop struct {
	TenantID    string
	LoopID      string // uuid, lower case
	ChannelID   string // normalized channel slug
	Prompt      string
	Triggers    []string // exactly one key of TopicLoopTriggers
	SetBy       string   // author's member id (hum), as 7.1.1
	SetAt       time.Time
	State       string // TopicLoopOn | TopicLoopPaused
	HourStart   time.Time
	FiresInHour int
	FiresTotal  int
	LastFiredAt time.Time
	IntervalMin int
	NextDueAt   time.Time
	Keyword     string
	IdleMin     int
	DailyAt     string
	DailyTZ     string
	DailyDueAt  time.Time
	Due         []string  // set only by the claims
	DueAt       time.Time // pre-move earliest due time, as 7.1.1
}

// Has reports a checked trigger.
func (l ChannelLoop) Has(trigger string) bool { return slices.Contains(l.Triggers, trigger) }

// ChannelLoopTopicState is one channel_loop_state row: a channel loop's
// runtime on one topic. The zero value (no row yet) is a topic it never
// fired on, awaits nothing and has no idle count.
type ChannelLoopTopicState struct {
	TenantID    string
	LoopID      string
	TaskID      string
	HourStart   time.Time
	FiresInHour int
	FiresTotal  int
	LastFiredAt time.Time
	Awaiting    string
	AwaitUntil  time.Time
	IdleDueAt   time.Time
	IdlePost    string
}

// ChannelLoopIdleDue is one idle count ClaimDueChannelLoopIdles claimed.
type ChannelLoopIdleDue struct {
	Loop     ChannelLoop
	TaskID   string
	IdlePost string // pre-clear arming post msg_id
}

// ChannelOpenTopic is one topic ChannelOpenTopics answers.
type ChannelOpenTopic struct {
	TaskID string
	LastAt time.Time
}

// ChannelLoopCaps are CountChannelLoopFire's three hourly ceilings (9.6);
// a value <= 0 takes its default (TopicLoopCapDefault, ChannelLoopCapDefault,
// ChannelLoopTotalCapDefault). Spec 182 9.8.1 passes them as three
// arguments; one struct keeps the method within the clean-code gate's
// seven parameters.
type ChannelLoopCaps struct {
	Topic   int // per (loop_id, task_id)
	Loop    int // per channel loop, across its topics
	Channel int // summed over every loop of the channel
}

// ChannelLoopStore is spec 182 9.8.1, implemented by Memory and Postgres, in
// the workspace's own scope (the two claims: every workspace). The hub reads
// it as an optional interface.
type ChannelLoopStore interface {
	// ChannelLoops: every loop of channel, SetAt then LoopID order.
	ChannelLoops(ctx context.Context, tenant, channel string) ([]ChannelLoop, error)
	// ChannelLoopsOn: only State == on, none while the channel is archived.
	ChannelLoopsOn(ctx context.Context, tenant, channel string) ([]ChannelLoop, error)
	// AddChannelLoop stores l (LoopID minted when ""), State on.
	// ErrBadTopicLoop (also: not exactly one trigger, or the channel already
	// holds ChannelLoopsMax); ErrNotFound: no such workspace or channel.
	AddChannelLoop(ctx context.Context, tenant string, l ChannelLoop) (ChannelLoop, error)
	// EditChannelLoop: ErrNotFound when loopID is not a loop of channel;
	// ErrBadTopicLoop for triggers that are not exactly one, or a work window.
	EditChannelLoop(ctx context.Context, tenant, channel, loopID string, e TopicLoopEdit) (ChannelLoop, error)
	// DeleteChannelLoop: false when there was no such loop (never an error).
	DeleteChannelLoop(ctx context.Context, tenant, channel, loopID string) (bool, error)
	// DeleteChannelLoops: every loop of channel; the count.
	DeleteChannelLoops(ctx context.Context, tenant, channel string) (int, error)
	// ChannelLoopStates: taskID's state rows of loopIDs (every loop when
	// loopIDs is empty), loop id order; a loop with no row is absent.
	ChannelLoopStates(ctx context.Context, tenant, taskID string, loopIDs []string) ([]ChannelLoopTopicState, error)
	// CountChannelLoopFire atomically locks the channel's loops (ORDER BY
	// loop_id FOR UPDATE) and checks & increments all three hourly caps in
	// one transaction. Returns outcome = ChannelFireOK ("") when counted, or
	// ChannelFireTopicCap / ChannelFireLoopCap / ChannelFireChannelCap /
	// ChannelFireInactive with no counter incremented.
	CountChannelLoopFire(ctx context.Context, tenant, loopID, taskID string, at time.Time, caps ChannelLoopCaps) (ChannelLoop, ChannelLoopTopicState, string, error)
	// ClaimDueChannelLoops claims state='on' non-archived channel loops whose
	// next_due_at or daily_due_at <= at (ORDER BY tenant, channel_id,
	// loop_id FOR UPDATE SKIP LOCKED), moving due columns on and returning
	// Due + pre-move DueAt.
	ClaimDueChannelLoops(ctx context.Context, at time.Time, limit int) ([]ChannelLoop, error)
	// ChannelOpenTopics returns unarchived topics whose canonical channel
	// (matching hub channelOf: TopicChannel, else TaskFirstChannel) is
	// channel (excluding lobbyTaskID), ordered by last_at DESC, task_id
	// DESC, strictly after the keyset cursor (beforeAt, beforeTaskID) when
	// beforeAt is non-zero, up to limit (<= 0 defaults to
	// ChannelOpenTopicsPage), using topic_head_parts_channel.
	ChannelOpenTopics(ctx context.Context, tenant, channel, lobbyTaskID string, beforeAt time.Time, beforeTaskID string, limit int) ([]ChannelOpenTopic, error)
	// ArmChannelLoopIdle: on every state-on no_reply_after_human loop of
	// channel (none while it is archived), taskID's IdleDueAt = at +
	// IdleMin and IdlePost = postID. The count armed.
	ArmChannelLoopIdle(ctx context.Context, tenant, channel, taskID, postID string, at time.Time) (int, error)
	// ClearChannelLoopIdle: IdleDueAt and IdlePost cleared on every state
	// row of taskID; the count that was armed.
	ClearChannelLoopIdle(ctx context.Context, tenant, taskID string) (int, error)
	// ClaimDueChannelLoopIdles claims the idle counts due at at of state-on
	// no_reply_after_human loops of non-archived channels, clearing them;
	// Loop.Due is [no_reply_after_human].
	ClaimDueChannelLoopIdles(ctx context.Context, at time.Time, limit int) ([]ChannelLoopIdleDue, error)
	// SetChannelLoopAwaiting writes Awaiting / AwaitUntil on (loopID,
	// taskID) (Q10 A); "" clears. ErrNotFound when the loop is gone.
	SetChannelLoopAwaiting(ctx context.Context, tenant, loopID, taskID, agent string, until time.Time) error
	// DeleteChannelLoopTopicState: every state row of taskID (topic archive,
	// delete, move, merge); the count.
	DeleteChannelLoopTopicState(ctx context.Context, tenant, taskID string) (int, error)
	// TenantHasChannelLoops refreshes the hub's in-memory bit.
	TenantHasChannelLoops(ctx context.Context, tenant string) (bool, error)
}

var (
	_ ChannelLoopStore = (*Memory)(nil)
	_ ChannelLoopStore = (*Postgres)(nil)
)

// channelLoopAsTopic is l as a TopicLoop, so topic_loop.go's rules
// (normTopicLoop, applyTopicLoopEdit, topicLoopDue, topicLoopNextDaily,
// topicLoopClaim) run on it unchanged.
func channelLoopAsTopic(l ChannelLoop) TopicLoop {
	return TopicLoop{TenantID: l.TenantID, LoopID: l.LoopID, Prompt: l.Prompt, Triggers: l.Triggers,
		SetBy: l.SetBy, SetAt: l.SetAt, State: l.State, HourStart: l.HourStart, FiresInHour: l.FiresInHour,
		FiresTotal: l.FiresTotal, LastFiredAt: l.LastFiredAt, IntervalMin: l.IntervalMin, NextDueAt: l.NextDueAt,
		Keyword: l.Keyword, IdleMin: l.IdleMin, DailyAt: l.DailyAt, DailyTZ: l.DailyTZ, DailyDueAt: l.DailyDueAt,
		Due: l.Due, DueAt: l.DueAt}
}

// channelLoopFromTopic is t back on channel.
func channelLoopFromTopic(t TopicLoop, channel string) ChannelLoop {
	return ChannelLoop{TenantID: t.TenantID, LoopID: t.LoopID, ChannelID: channel, Prompt: t.Prompt,
		Triggers: t.Triggers, SetBy: t.SetBy, SetAt: t.SetAt, State: t.State, HourStart: t.HourStart,
		FiresInHour: t.FiresInHour, FiresTotal: t.FiresTotal, LastFiredAt: t.LastFiredAt, IntervalMin: t.IntervalMin,
		NextDueAt: t.NextDueAt, Keyword: t.Keyword, IdleMin: t.IdleMin, DailyAt: t.DailyAt, DailyTZ: t.DailyTZ,
		DailyDueAt: t.DailyDueAt, Due: t.Due, DueAt: t.DueAt}
}

// checkChannelLoopChannel validates the tenant and answers channel as
// channel_loops stores it (NormalizeChannel); ErrNotFound for an id no
// channels row can hold.
func checkChannelLoopChannel(tenant, channel string) (string, error) {
	if err := checkTenant(tenant); err != nil {
		return "", err
	}
	channel = NormalizeChannel(channel)
	if !ValidChannelID(channel) {
		return "", ErrNotFound
	}
	return channel, nil
}

// newChannelLoop is l checked for an add: exactly one trigger (N6), then
// newTopicLoop's rules; on, counters zero, due times from SetAt.
func newChannelLoop(tenant string, l ChannelLoop) (ChannelLoop, error) {
	channel, err := checkChannelLoopChannel(tenant, l.ChannelID)
	if err != nil {
		return ChannelLoop{}, err
	}
	if len(l.Triggers) != 1 || (l.LoopID != "" && !isUUID(l.LoopID)) {
		return ChannelLoop{}, ErrBadTopicLoop
	}
	t := channelLoopAsTopic(l)
	t.TaskID = uuidZero // newTopicLoop wants a topic; a channel loop has none
	row, err := newTopicLoop(tenant, t)
	if err != nil {
		return ChannelLoop{}, err
	}
	return channelLoopFromTopic(row, channel), nil
}

// uuidZero is the nil uuid, the topic newTopicLoop is handed for a channel loop.
const uuidZero = "00000000-0000-0000-0000-000000000000"

// channelLoopEditBad reports an edit a channel loop refuses before any
// read: triggers that are not exactly one (N6), or a work window (spec 182
// v0.12 is a topic loop's; channel_loops has no window column).
func channelLoopEditBad(e TopicLoopEdit) bool {
	if e.Triggers != nil && len(e.Triggers) != 1 {
		return true
	}
	return (e.WindowFrom != nil && *e.WindowFrom != "") || (e.WindowTo != nil && *e.WindowTo != "") ||
		(e.WorkdaysOnly != nil && *e.WorkdaysOnly)
}

// applyChannelLoopEdit is old after e (applyTopicLoopEdit's rules), checked;
// both stores write exactly this row. resetCounts: the state rows' hour
// counters reset too (a new prompt or trigger, 9.7); clearIdle: their idle
// counts are disarmed (a state, trigger or time change, as a topic loop's).
func applyChannelLoopEdit(old ChannelLoop, e TopicLoopEdit) (l ChannelLoop, resetCounts, clearIdle bool, err error) {
	if channelLoopEditBad(e) {
		return ChannelLoop{}, false, false, ErrBadTopicLoop
	}
	t := channelLoopAsTopic(old)
	t.TaskID = uuidZero
	t, err = applyTopicLoopEdit(t, e)
	if err != nil {
		return ChannelLoop{}, false, false, err
	}
	resetCounts = e.Prompt != nil || e.Triggers != nil
	clearIdle = e.State != nil || e.Triggers != nil || e.Interval != nil || e.IdleMin != nil ||
		e.DailyAt != nil || e.DailyTZ != nil
	return channelLoopFromTopic(t, old.ChannelID), resetCounts, clearIdle, nil
}

// channelLoopRevive is l's due times counted afresh from now: what
// UnarchiveChannel writes on an on loop, so no tick missed while the
// channel was archived fires late (9.5).
func channelLoopRevive(l ChannelLoop, now time.Time) ChannelLoop {
	t := channelLoopAsTopic(l)
	l.NextDueAt, l.DailyDueAt = topicLoopDue(t, now), topicLoopNextDaily(t, now)
	return l
}

// channelLoopClaim is a claim's move of l at at (topicLoopClaim on the two
// time due times; the idle count is the state rows'), and whether it was due.
func channelLoopClaim(l ChannelLoop, at time.Time) (ChannelLoop, bool) {
	t, ok := topicLoopClaim(channelLoopAsTopic(l), at)
	if !ok {
		return l, false
	}
	return channelLoopFromTopic(t, l.ChannelID), true
}

// channelLoopRolled reports an hour counter whose hour is over at at (or
// that never started): its fires no longer count.
func channelLoopRolled(hourStart, at time.Time) bool {
	return hourStart.IsZero() || !hourStart.After(at.Add(-time.Hour))
}

// channelLoopActive is fires when its hour is still running at at, else 0.
func channelLoopActive(hourStart time.Time, fires int, at time.Time) int {
	if channelLoopRolled(hourStart, at) {
		return 0
	}
	return fires
}

// orDefault is n, or def when n is not positive.
func orDefault(n, def int) int {
	if n <= 0 {
		return def
	}
	return n
}

// channelLoopFireIn is CountChannelLoopFire's rule (9.6), the one both
// stores run: loops are every loop of the fired loop's channel (as locked),
// st the topic's state row (zero when none). The outcome, and on
// ChannelFireOK the loop and state after the count; otherwise both as they
// were. Checked in order: inactive, topic 12/h, loop 60/h, channel 120/h.
func channelLoopFireIn(loops []ChannelLoop, loopID string, st ChannelLoopTopicState, at time.Time, caps ChannelLoopCaps) (ChannelLoop, ChannelLoopTopicState, string) {
	l, ok := channelLoopByID(loops, loopID)
	if !ok || l.State != TopicLoopOn {
		return l, st, ChannelFireInactive
	}
	if channelLoopActive(st.HourStart, st.FiresInHour, at) >= orDefault(caps.Topic, TopicLoopCapDefault) {
		return l, st, ChannelFireTopicCap
	}
	if channelLoopActive(l.HourStart, l.FiresInHour, at) >= orDefault(caps.Loop, ChannelLoopCapDefault) {
		return l, st, ChannelFireLoopCap
	}
	sum := 0
	for _, o := range loops {
		sum += channelLoopActive(o.HourStart, o.FiresInHour, at)
	}
	if sum >= orDefault(caps.Channel, ChannelLoopTotalCapDefault) {
		return l, st, ChannelFireChannelCap
	}
	l.HourStart, l.FiresInHour = channelLoopCount(l.HourStart, l.FiresInHour, at)
	l.FiresTotal, l.LastFiredAt = l.FiresTotal+1, at
	st.HourStart, st.FiresInHour = channelLoopCount(st.HourStart, st.FiresInHour, at)
	st.FiresTotal, st.LastFiredAt = st.FiresTotal+1, at
	return l, st, ChannelFireOK
}

// channelLoopByID is the loop of loops with loopID, and whether there is one.
func channelLoopByID(loops []ChannelLoop, loopID string) (ChannelLoop, bool) {
	i := slices.IndexFunc(loops, func(l ChannelLoop) bool { return l.LoopID == loopID })
	if i < 0 {
		return ChannelLoop{}, false
	}
	return loops[i], true
}

// channelLoopCount is an hour counter after one fire at at: a new hour
// from at when the old one is over, else one more.
func channelLoopCount(hourStart time.Time, fires int, at time.Time) (time.Time, int) {
	if channelLoopRolled(hourStart, at) {
		return at, 1
	}
	return hourStart, fires + 1
}

// sortChannelLoops orders ls as ChannelLoops does: SetAt, then LoopID.
func sortChannelLoops(ls []ChannelLoop) {
	sort.Slice(ls, func(i, j int) bool {
		if !ls[i].SetAt.Equal(ls[j].SetAt) {
			return ls[i].SetAt.Before(ls[j].SetAt)
		}
		return ls[i].LoopID < ls[j].LoopID
	})
}

// sortChannelLoopsClaim orders claimed loops as the claim locks them:
// tenant, channel, then loop id.
func sortChannelLoopsClaim(ls []ChannelLoop) {
	sort.Slice(ls, func(i, j int) bool {
		a, b := ls[i], ls[j]
		if a.TenantID != b.TenantID {
			return a.TenantID < b.TenantID
		}
		if a.ChannelID != b.ChannelID {
			return a.ChannelID < b.ChannelID
		}
		return a.LoopID < b.LoopID
	})
}

// sortChannelLoopIdles orders claimed idle counts by tenant, channel, loop
// and topic.
func sortChannelLoopIdles(ds []ChannelLoopIdleDue) {
	sort.Slice(ds, func(i, j int) bool {
		a, b := ds[i], ds[j]
		if a.Loop.TenantID != b.Loop.TenantID {
			return a.Loop.TenantID < b.Loop.TenantID
		}
		if a.Loop.ChannelID != b.Loop.ChannelID {
			return a.Loop.ChannelID < b.Loop.ChannelID
		}
		if a.Loop.LoopID != b.Loop.LoopID {
			return a.Loop.LoopID < b.Loop.LoopID
		}
		return a.TaskID < b.TaskID
	})
}

// channelLoopIDs is loopIDs lower cased, the uuids only.
func channelLoopIDs(loopIDs []string) []string {
	out := make([]string, 0, len(loopIDs))
	for _, id := range loopIDs {
		if isUUID(id) {
			out = append(out, strings.ToLower(id))
		}
	}
	return out
}
