package hub

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// One run of a scheduled task (spec 187 v0.7 sections 4.1, 4.5, 4.6 and
// 6.1, contract 9.1.2, row S3). runTask is the one path a schedule run
// (the ticker) and an event run (row S4's hooks) take:
//
//  1. the run's refusals of 5.3 (instance off, the action off, the run
//     cap): the run is written `skipped` with the reason;
//  2. the run row, its id a UUIDv5 of (task_id, cause): a second claim of
//     one cause is a no-op;
//  3. the owner (4.5): a workspace task acts as its owner with the owner's
//     role at the time of the run; an owner who left skips the run and
//     pauses the task `owner_left`. An instance task acts as HUB-0 with a
//     workspace admin's rights;
//  4. the scope, read as the owner through the search stores (the reads
//     and RLS of GET /v1/view/search), at most max_objects;
//  5. the fixed action on each matched object, each checked again against
//     D17's own objects before it applies (a member's task never acts on
//     another member's object);
//  6. the result, one HUB-0 reply in the task's one topic in
//     #scheduled-runs (D12), naming an object a member may not read by its
//     id only (D14); a run that matched nothing posts nothing;
//  7. the run row closed; 5 failed runs in a row pause the task `failing`.
//
// An agent task (row S5, scheduled_task_agent.go) leaves step 5 to one
// prompt to one agent; its run stays running until the agent's answer or
// the timeout closes it, which posts the result and keeps the streak.
//
// The chain check of 4.2.2 (row S4, scheduled_task_events.go) is the
// first refusal: a run whose chain holds its own task or is already
// MaxChainDepth long is written `skipped` `chain_self` / `chain_depth`.
// The result post is stored with insertRow, never through a send path, so
// it fires no task and no loop (6.1).

// taskFailingAfter is how many failed runs in a row pause a task (4.4).
const taskFailingAfter = 5

// taskPostLines bounds the objects one result post lists.
const taskPostLines = 100

// taskQuoteMax cuts a message's quote in a result post, in characters.
const taskQuoteMax = 80

// taskChainKey carries a run's chain plus its own task id into the store
// paths its fixed action calls, so the event hooks read it (4.2.2).
type taskChainKey struct{}

// taskObject is one object a run matched (4.1).
type taskObject struct {
	Kind     string // topic, message, issue, channel
	ID       string // a task id, a msg id, an issue key, a channel id
	Channel  string // "" for an issue
	Title    string // a topic's or an issue's title, a message's body
	Owner    string // D17: a topic's starter, a message's sender, an issue's assignee
	Reporter string // an issue's created_by
	card     *store.EditableMessage
	issue    *store.Issue
	// An event run (row S4) hands the stored object as search sees it, and
	// runTask matches it in memory (4.1) with no store probe.
	Msg    *search.Msg
	Topic  *search.Topic
	Entity *search.Entity
}

// taskActor is who a run acts as (4.5).
type taskActor struct {
	id     string // the member, or HUB-0
	viewer string // the search reader: the member, "" for HUB-0
	admin  bool   // holds tenant.settings (an instance task always does)
}

// taskRunCtx is what a fixed action needs of its run.
type taskRunCtx struct {
	t      store.ScheduledTask
	tenant string
	actor  taskActor
	now    time.Time
}

// runTask runs one claimed or event-fired task in one workspace for one
// cause; obj is the event's object, nil for a schedule; chain is the
// event's chain (nil for a schedule), checked against 4.2.2 before
// anything else. It never panics the ticker and
// always returns the run row it wrote.
func (s *Server) runTask(ctx context.Context, t store.ScheduledTask, tenant, cause string, obj *taskObject, chain []string) (r store.TaskRun) {
	now := s.o.Now().UTC()
	r = store.TaskRun{TenantID: tenant, TaskID: t.TaskID, Level: t.Level, Cause: cause, Chain: chain, StartedAt: now}
	ts := s.taskStore()
	if ts == nil {
		return r
	}
	defer func() {
		if p := recover(); p != nil {
			s.o.Log.Error().Interface("panic", p).Str("task", t.TaskID).Msg("scheduled task: run")
			r.Outcome, r.Error = "failed", "internal"
			s.finishTaskRun(ctx, t, &r)
		}
	}()
	refusal, rerr := s.taskChainCheck(ctx, t, tenant, chain) // 4.2.2, row S4
	if refusal == "" && rerr == nil {
		refusal, rerr = s.taskRunRefusal(ctx, t, tenant, now)
	}
	started, err := ts.StartRun(ctx, r)
	if err != nil || !started {
		if err != nil {
			s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: start run")
		}
		return r
	}
	r.RunID, r.Outcome = store.TaskRunID(t.TaskID, cause), "running"
	switch {
	case rerr != nil:
		r.Outcome, r.Error = "failed", rerr.Error()
	case refusal != "":
		r.Outcome, r.Error = "skipped", refusal
	default:
		s.runTaskBody(ctx, t, tenant, obj, &r)
	}
	if r.Outcome != "running" { // an agent run waits for its answer or its timeout (row S5)
		s.finishTaskRun(ctx, t, &r)
	}
	return r
}

// runTaskBody is steps 3 to 6 of a started run.
func (s *Server) runTaskBody(ctx context.Context, t store.ScheduledTask, tenant string, obj *taskObject, r *store.TaskRun) {
	actor, ok := s.taskActor(ctx, t, tenant)
	if !ok {
		r.Outcome, r.Error = "skipped", "owner_left"
		s.pauseTask(ctx, t, "owner_left")
		return
	}
	rc := taskRunCtx{t: t, tenant: tenant, actor: actor, now: r.StartedAt}
	objs, more, err := s.taskMatched(ctx, rc, obj)
	if err != nil {
		r.Outcome, r.Error = "failed", "scope: "+err.Error()
		return
	}
	r.Matched = len(objs)
	if len(objs) == 0 {
		r.Outcome = "ok"
		return
	}
	if t.ActionKind == "agent" {
		s.taskAgentRun(ctx, rc, objs, more, r) // row S5: one prompt to one agent (scheduled_task_agent.go)
		return
	}
	actx := context.WithValue(ctx, taskChainKey{}, append(slices.Clone(r.Chain), t.TaskID))
	acted := s.taskAct(actx, rc, objs, r)
	r.Outcome = taskOutcome(r.Acted, len(r.Failures))
	id, err := s.postTaskResult(ctx, rc, *r, acted, more)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: result post")
	}
	r.ResultMsgID = id
}

// taskOutcome is a fixed run's outcome from what it did (4.6).
func taskOutcome(acted, failed int) string {
	switch {
	case failed == 0:
		return "ok"
	case acted == 0:
		return "failed"
	}
	return "partial"
}

// taskAct applies t's action to each object the actor owns (D17, checked
// at run, 4.5) and answers the objects it acted on.
func (s *Server) taskAct(ctx context.Context, rc taskRunCtx, objs []taskObject, r *store.TaskRun) []taskObject {
	a := taskActions[rc.t.ActionKind]
	var acted []taskObject
	for i := range objs {
		o := &objs[i]
		if !rc.actor.owns(*o) {
			r.Failures = append(r.Failures, store.TaskRunFailure{Object: o.ID, Reason: "not_own"})
			continue
		}
		if a.apply == nil || !slices.Contains(a.objects, o.Kind) {
			r.Failures = append(r.Failures, store.TaskRunFailure{Object: o.ID, Reason: "not_supported"})
			continue
		}
		if err := a.apply(ctx, s, rc, o); err != nil {
			r.Failures = append(r.Failures, store.TaskRunFailure{Object: o.ID, Reason: cutRunes(err.Error(), 120)})
			continue
		}
		r.Acted++
		acted = append(acted, *o)
	}
	return acted
}

// owns is D17: an admin owns every object; a member the topics they
// started, the messages they sent and the issues assigned to or reported
// by them; a channel is an admin's only.
func (a taskActor) owns(o taskObject) bool {
	if a.admin {
		return true
	}
	switch o.Kind {
	case "topic", "message":
		return o.Owner != "" && o.Owner == a.id
	case "issue":
		return a.id != "" && (o.Owner == a.id || o.Reporter == a.id)
	}
	return false
}

// taskActor is who t acts as in tenant (4.5); false when the owner is no
// longer a member of it.
func (s *Server) taskActor(ctx context.Context, t store.ScheduledTask, tenant string) (taskActor, bool) {
	if t.Level == store.TaskLevelInstance {
		return taskActor{id: PublicNoticeFrom, admin: true}, true
	}
	a, err := s.access(ctx, t.OwnerID, tenant)
	if err != nil {
		return taskActor{}, false
	}
	return taskActor{id: t.OwnerID, viewer: t.OwnerID, admin: a.Can(rbac.TenantSettings)}, true
}

// finishTaskRun closes the run row and keeps the task's fail streak (4.4).
func (s *Server) finishTaskRun(ctx context.Context, t store.ScheduledTask, r *store.TaskRun) {
	ts := s.taskStore()
	r.EndedAt = s.o.Now().UTC()
	if err := ts.FinishRun(ctx, *r); err != nil {
		s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: finish run")
	}
	if r.Outcome == "skipped" || t.TenantID != r.TenantID {
		return // a skip is no failure; an instance task's streak is row S6's
	}
	cur, err := ts.GetTask(ctx, t.TenantID, t.TaskID)
	if err != nil || cur.State == store.TaskDeleted {
		return
	}
	streak := 0
	if r.Outcome == "failed" {
		streak = cur.FailStreak + 1
	}
	if streak == cur.FailStreak {
		return
	}
	cur.FailStreak, cur.UpdatedAt = streak, r.EndedAt
	if _, err := ts.UpdateTask(ctx, cur); err != nil {
		s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: fail streak")
		return
	}
	if streak >= taskFailingAfter && cur.State == store.TaskOn {
		s.pauseTask(ctx, cur, "failing")
	}
}

// ---- the scope (4.1) ---------------------------------------------------------

// taskQuery is t's scope as one search query: its object type, its
// channels (where) and its conditions. A type: in the conditions is the
// grammar's error (one type: only).
func taskQuery(t store.ScheduledTask, now time.Time) (*search.Query, error) {
	parts := []string{"type:" + t.ScopeObject}
	if len(t.ScopeWhere) > 0 && (t.ScopeObject == "topic" || t.ScopeObject == "message") {
		ins := make([]string, len(t.ScopeWhere))
		for i, ch := range t.ScopeWhere {
			ins[i] = "in:#" + ch
		}
		parts = append(parts, "("+strings.Join(ins, " OR ")+")")
	}
	if q := strings.TrimSpace(t.ScopeQuery); q != "" {
		parts = append(parts, "("+q+")")
	}
	return search.Parse(strings.Join(parts, " "), now)
}

// taskMatched is the objects of t's scope, read as the actor: the event's
// one object matched in memory, or the search stores' rows, at most
// max_objects; more reports that others wait for the next run.
func (s *Server) taskMatched(ctx context.Context, rc taskRunCtx, obj *taskObject) ([]taskObject, bool, error) {
	q, err := taskQuery(rc.t, rc.now)
	if err != nil {
		return nil, false, err
	}
	if obj != nil {
		if taskEventMatches(q, *obj) && taskInWhere(rc.t, obj.Channel, obj.Kind) {
			return []taskObject{*obj}, false, nil
		}
		return nil, false, nil
	}
	mine, err := s.readerChannels(ctx, rc.tenant, rc.actor.viewer)
	if err != nil {
		return nil, false, err
	}
	sq := store.SearchQuery{Q: q, Now: rc.now, Viewer: rc.actor.viewer, ViewerChannels: mine, Lobby: s.o.LobbyTaskID,
		Limit: rc.t.MaxObjects + 1, Budget: s.o.SearchBudget, ScanOnly: searchIndexOff(), HideRelay: !q.Relay}
	objs, err := s.taskRead(ctx, rc, q, sq)
	if err != nil {
		return nil, false, err
	}
	objs = slices.DeleteFunc(objs, func(o taskObject) bool { return !taskInWhere(rc.t, o.Channel, o.Kind) })
	if len(objs) > rc.t.MaxObjects {
		return objs[:rc.t.MaxObjects], true, nil
	}
	return objs, false, nil
}

// taskEventMatches is 4.1's in-memory match of an event's object.
func taskEventMatches(q *search.Query, o taskObject) bool {
	switch {
	case o.Msg != nil:
		return search.MatchMsg(q.Root, *o.Msg)
	case o.Topic != nil:
		return search.MatchTopic(q.Root, *o.Topic)
	case o.Entity != nil:
		return search.MatchEntity(q.Root, *o.Entity)
	}
	return false
}

// taskInWhere: a topic or message in one of t's channels (any channel when
// where is all; never a DM); a channel among them; an issue always.
func taskInWhere(t store.ScheduledTask, channel, kind string) bool {
	switch kind {
	case "issue":
		return true
	case "topic", "message":
		if channel == "" {
			return false
		}
	}
	return len(t.ScopeWhere) == 0 || slices.Contains(t.ScopeWhere, channel)
}

// taskRead runs the one search section of t's object.
func (s *Server) taskRead(ctx context.Context, rc taskRunCtx, q *search.Query, sq store.SearchQuery) ([]taskObject, error) {
	se, ok := s.o.Store.(store.Searcher)
	switch rc.t.ScopeObject {
	case "topic":
		if !ok {
			return nil, errors.New("store cannot search")
		}
		return s.taskTopics(ctx, rc.tenant, se, sq)
	case "message":
		if !ok {
			return nil, errors.New("store cannot search")
		}
		return taskMessages(ctx, rc.tenant, se, sq)
	case "issue":
		return s.taskIssues(ctx, rc.tenant, q, sq)
	case "channel":
		return s.taskChannels(ctx, rc.tenant, q, sq)
	}
	return nil, fmt.Errorf("no object %q", rc.t.ScopeObject)
}

// taskTopics are the matching topics, each with its opening card (its
// starter, D17, and the row an archive stamps).
func (s *Server) taskTopics(ctx context.Context, tenant string, se store.Searcher, sq store.SearchQuery) ([]taskObject, error) {
	rows, err := se.SearchTopics(ctx, tenant, sq)
	if err != nil {
		return nil, err
	}
	out := make([]taskObject, 0, len(rows))
	for _, th := range rows {
		card, found, err := s.openingCard(ctx, tenant, th.TaskID)
		if err != nil {
			return nil, err
		}
		o := taskObject{Kind: "topic", ID: th.TaskID, Channel: th.Channel, Title: th.Title}
		if found {
			o.Owner, o.card = card.FromID, &card
		}
		out = append(out, o)
	}
	return out, nil
}

// taskMessages are the matching messages.
func taskMessages(ctx context.Context, tenant string, se store.Searcher, sq store.SearchQuery) ([]taskObject, error) {
	rows, err := se.SearchMessages(ctx, tenant, sq)
	if err != nil {
		return nil, err
	}
	out := make([]taskObject, 0, len(rows))
	for _, m := range rows {
		out = append(out, taskObject{Kind: "message", ID: m.MsgID, Channel: m.Channel, Title: m.Body, Owner: m.FromID})
	}
	return out, nil
}

// taskIssues are the matching issues that are not archived, read in full
// (their reporter, D17, and the fields a label or priority change keeps).
func (s *Server) taskIssues(ctx context.Context, tenant string, q *search.Query, sq store.SearchQuery) ([]taskObject, error) {
	is, ok := s.o.Store.(store.Issues)
	if !ok {
		return nil, nil
	}
	rows, err := s.searchEntities(ctx, tenant, q, search.TypeIssue, sq)
	if err != nil {
		return nil, err
	}
	var out []taskObject
	for _, row := range rows {
		n, _ := row.(map[string]any)["number"].(int)
		i, err := is.GetIssue(ctx, tenant, n)
		if err != nil || i.Archived {
			continue
		}
		out = append(out, taskObject{Kind: "issue", ID: i.Key(), Title: i.Title, Owner: i.Assignee, Reporter: i.CreatedBy, issue: &i})
	}
	return out, nil
}

// taskChannels are the matching channels the actor reads.
func (s *Server) taskChannels(ctx context.Context, tenant string, q *search.Query, sq store.SearchQuery) ([]taskObject, error) {
	rows, err := s.searchEntities(ctx, tenant, q, search.TypeChannel, sq)
	if err != nil {
		return nil, err
	}
	out := make([]taskObject, 0, len(rows))
	for _, row := range rows {
		ch, _ := row.(map[string]any)["channel"].(string)
		out = append(out, taskObject{Kind: "channel", ID: ch, Channel: ch})
	}
	return out, nil
}

// ---- the result (6.1) --------------------------------------------------------

// taskRunsTopic is t's one topic in #scheduled-runs: a UUIDv5 of (task_id,
// "scheduled-runs") (D12).
func taskRunsTopic(taskID string) string {
	return store.TaskRunID(taskID, store.ChannelScheduledRuns)
}

// postTaskResult posts r's result as a HUB-0 reply in the task's topic,
// opening the topic with a card titled with the task's name the first time;
// it answers the reply's msg id ("" when the hub has no box-wui key).
func (s *Server) postTaskResult(ctx context.Context, rc taskRunCtx, r store.TaskRun, acted []taskObject, more bool) (string, error) {
	if len(s.o.WUIKey) == 0 {
		return "", nil
	}
	topic := taskRunsTopic(rc.t.TaskID)
	card := rc.t.Name + "\n\nThe runs of the scheduled task \"" + rc.t.Name + "\": one reply per run."
	if err := s.postTaskNote(ctx, rc.tenant, topic, topic, card, true); err != nil {
		return "", err
	}
	id := uid.FromSeed("scheduled-run:" + rc.tenant + ":" + r.RunID)
	if err := s.postTaskNote(ctx, rc.tenant, topic, id, taskResultBody(rc, r, acted, more), false); err != nil {
		return "", err
	}
	return id, nil
}

// taskResultBody is the reply: the trigger, the counts, the outcome, each
// object it acted on or failed on (D14 naming), and notify's mentions.
func taskResultBody(rc taskRunCtx, r store.TaskRun, acted []taskObject, more bool) string {
	var b strings.Builder
	fmt.Fprintf(&b, "Run of %s (%s %s): %s, matched %d, acted %d.\n", rc.t.Name, rc.t.TriggerKind, r.Cause, r.Outcome, r.Matched, r.Acted)
	lines := 0
	for _, o := range acted {
		if lines++; lines <= taskPostLines {
			b.WriteString("\n- " + taskObjectName(o) + taskNotifyNote(rc, o))
		}
	}
	for _, f := range r.Failures {
		if lines++; lines <= taskPostLines {
			fmt.Fprintf(&b, "\n- `%s`: not done (%s)", f.Object, f.Reason)
		}
	}
	if lines > taskPostLines {
		fmt.Fprintf(&b, "\n- and %d more", lines-taskPostLines)
	}
	if more {
		fmt.Fprintf(&b, "\n\nMore than %d objects matched; the rest wait for the next run.", rc.t.MaxObjects)
	}
	if m := taskMentions(rc, acted); len(m) > 0 {
		b.WriteString("\n\n" + strings.Join(m, " "))
	}
	return b.String()
}

// taskObjectName is o as a link (D14): a topic's title or a message's
// quote only in a channel every member reads, its id otherwise; an issue's
// key and title (every member reads the issue list); a channel's id.
func taskObjectName(o taskObject) string {
	open := store.ChannelPublic(o.Channel)
	switch o.Kind {
	case "topic":
		if open {
			return fmt.Sprintf("[%s](/t/%s) in #%s", cutRunes(o.Title, taskQuoteMax), o.ID, o.Channel)
		}
		return fmt.Sprintf("[topic %s](/t/%s)", o.ID, o.ID)
	case "message":
		if open {
			return fmt.Sprintf("[message](/m/%s) in #%s: %s", o.ID, o.Channel, cutRunes(strings.Join(strings.Fields(o.Title), " "), taskQuoteMax))
		}
		return fmt.Sprintf("[message %s](/m/%s)", o.ID, o.ID)
	case "issue":
		return fmt.Sprintf("[%s](/issues?issue=%s) %s", o.ID, o.ID, cutRunes(o.Title, taskQuoteMax))
	}
	return "#" + o.ID
}

// taskNotifyNote is notify's "unassigned" for an issue with no assignee
// when mention_assignee is on (D22).
func taskNotifyNote(rc taskRunCtx, o taskObject) string {
	if rc.t.ActionKind == "notify" && rc.t.Action.MentionAssignee && o.Kind == "issue" && o.Owner == "" {
		return " (unassigned)"
	}
	return ""
}

// taskMentions are notify's mentions: the listed members, then each acted
// object's assignee with mention_assignee on (an issue's assignee, a
// topic's starter, a message's sender; D22), each member once.
func taskMentions(rc taskRunCtx, acted []taskObject) []string {
	if rc.t.ActionKind != "notify" {
		return nil
	}
	ids := slices.Clone(rc.t.Action.Mention)
	if rc.t.Action.MentionAssignee {
		for _, o := range acted {
			if o.Kind != "channel" && o.Owner != "" {
				ids = append(ids, o.Owner)
			}
		}
	}
	var out []string
	for _, id := range ids {
		if m := "@" + id; !slices.Contains(out, m) {
			out = append(out, m)
		}
	}
	return out
}

// postTaskNote stores one HUB-0 note in #scheduled-runs, signed as box-wui
// (the public_notice.go path); parent marks the topic's opening card. id
// makes a second post of the same note a no-op insert.
func (s *Server) postTaskNote(ctx context.Context, tenant, task, id, body string, parent bool) error {
	now := s.o.Now().UTC().Truncate(time.Second)
	m := &msg.Message{V: 1, MsgID: id, TaskID: task, TS: now.UTC().Format(time.RFC3339), From: PublicNoticeFrom,
		To: BroadcastID, Kind: "note", Body: body, Files: []msg.Attachment{}}
	env, err := wire.NewEnvelopeIn(s.o.WUIKey, WUIBox, WUIBox, store.ChannelScheduledRuns, "", m)
	if err != nil {
		return err
	}
	canon, err := env.Marshal()
	if err != nil {
		return err
	}
	files, _ := json.Marshal(m.Files)
	at := s.o.Now().Truncate(time.Microsecond)
	row := store.Message{TenantID: tenant, MsgID: id, TaskID: task, TS: now,
		FromBox: WUIBox, FromID: m.From, ToBox: WUIBox, ToID: m.To, Kind: m.Kind, Body: m.Body,
		Files: files, Msg: env.Msg, EnvSig: env.Sig, Env: canon, Channel: store.ChannelScheduledRuns,
		ReceivedAt: at, ExpiresAt: at.Add(s.retention(store.ChannelScheduledRuns))}
	if parent {
		row.IsParent = 1
	}
	inserted, sentInOne, err := s.insertRow(ctx, row)
	if err != nil || !inserted {
		return err
	}
	if !sentInOne {
		if err := s.o.Store.Enqueue(ctx, tenant, id, WUIBox, row.ReceivedAt, row.ReceivedAt.Add(s.o.QueueTTL), s.o.QueueMaxPerBox); err != nil {
			return err
		}
	}
	s.fanoutWUI(ctx, row)
	return nil
}
