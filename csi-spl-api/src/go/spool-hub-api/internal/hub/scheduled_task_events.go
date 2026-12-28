package hub

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The event triggers and the chains of scheduled tasks (spec 187 v0.7
// sections 4.2 and 4.2.2, row S4, SPL-7346). Each hot path the hooks of
// spec 182 sit on gets one call of its own here (D9):
//
//   - a stored post (wuiAfterStore, and onSend after the sent frame; both
//     only for an inserted row, so a replay fires nothing): message_new,
//     and topic_new when the post is the opening card of its task id;
//   - createIssueOn: issue_new; updateIssue: issue_changed.
//
// The same hook hands an agent's post in an agent task's topic to row S5's
// taskAgentReplyPost, which closes that run with the answer.
//
// Never a trigger: a HUB-0 note, a loop prompt (spec 182 5.2), a post in
// #scheduled-runs (6.1) and a post in no channel (4.1: a DM is no scope).
//
// The hook costs no store round trip in a workspace with no event task:
// the workspace's event tasks of each object type are kept in memory for
// taskEventTTL and dropped on every task write (afterTaskWrite), the
// "has event tasks" bit of 8.2 (TestRoundTripsPerRequest). When the cached
// list holds no task for the event, the hook returns at once. Otherwise the
// runs go off the request path (a goroutine with its own context), so a
// post or an issue write never waits on a task.
//
// The chain (4.2.2): a fixed action applies its change with the run's
// chain plus its own task id under taskChainKey (runTaskBody); the hook
// reads it and hands it to every run it fires, and runTask refuses a run
// whose chain holds its own task id (`chain_self`) or is already
// MaxChainDepth long (`chain_depth`), before anything else.

// taskEventTTL is how long a workspace's cached event tasks hold without a
// task write on this hub instance (another instance's write is seen after it).
const taskEventTTL = 30 * time.Second

// taskEventList is one cached EventTasks answer.
type taskEventList struct {
	tasks []store.ScheduledTask
	at    time.Time
}

// taskEventLists caches EventTasks per (server, tenant, object).
var taskEventLists sync.Map

// taskEventWaits holds one WaitGroup per server over its event runs in
// flight; tests wait on it (taskEventsWait).
var taskEventWaits sync.Map

// taskEventRun is runTask, bound in init: taskActions (scheduled_task_actions.go)
// reaches updateIssue and createIssueOn, whose hooks call back into runTask,
// and a direct call would be a package initialization cycle.
var taskEventRun func(s *Server, ctx context.Context, t store.ScheduledTask, tenant, cause string, obj *taskObject, chain []string) store.TaskRun

func init() {
	taskWriteHooks = append(taskWriteHooks, taskEventsWrote)
	taskEventRun = (*Server).runTask
}

// taskEventsWrote drops the cached event tasks after a task write: of
// tenant, or of every workspace for an instance task ("", D16).
func taskEventsWrote(_ context.Context, s *Server, tenant string) {
	taskEventLists.Range(func(k, _ any) bool {
		if kk := k.([3]any); kk[0] == s && (tenant == "" || kk[1] == tenant) {
			taskEventLists.Delete(k)
		}
		return true
	})
}

// taskEventsCached is the cached event tasks of object in tenant; ok false
// when there is no fresh answer.
func (s *Server) taskEventsCached(tenant, object string) ([]store.ScheduledTask, bool) {
	v, ok := taskEventLists.Load([3]any{s, tenant, object})
	if !ok {
		return nil, false
	}
	l := v.(taskEventList)
	if s.o.Now().Sub(l.at) >= taskEventTTL {
		return nil, false
	}
	return l.tasks, true
}

// taskEventTasks is the event tasks of object in tenant, from the cache or
// one store read.
func (s *Server) taskEventTasks(ctx context.Context, ts store.ScheduledTaskStore, tenant, object string) []store.ScheduledTask {
	if l, ok := s.taskEventsCached(tenant, object); ok {
		return l
	}
	l, err := ts.EventTasks(ctx, tenant, object)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("object", object).Msg("scheduled task: event tasks")
		return nil
	}
	taskEventLists.Store([3]any{s, tenant, object}, taskEventList{l, s.o.Now()})
	return l
}

// taskEventMaybe: a task of tenant may fire on one of ons (object -> on);
// a cold cache may.
func (s *Server) taskEventMaybe(tenant string, ons map[string]string) bool {
	for object, on := range ons {
		l, ok := s.taskEventsCached(tenant, object)
		if !ok || slices.ContainsFunc(l, func(t store.ScheduledTask) bool { return t.Trigger.On == on }) {
			return true
		}
	}
	return false
}

// taskChainOf is the chain a fixed action's change carries (nil: a person
// or an agent made it).
func taskChainOf(ctx context.Context) []string {
	c, _ := ctx.Value(taskChainKey{}).([]string)
	return slices.Clone(c)
}

// taskChainRefusal is 4.2.2's answer for a run of task with chain:
// "chain_self" when the chain holds the task, "chain_depth" when it holds
// depth task ids already, else "".
func taskChainRefusal(task string, chain []string, depth int) string {
	switch {
	case slices.Contains(chain, task):
		return "chain_self"
	case len(chain) >= depth:
		return "chain_depth"
	}
	return ""
}

// taskChainCheck is taskChainRefusal with the effective depth of t's level
// (tasks.max_chain_depth may only lower TaskChainMax). An empty chain (a
// schedule, or a change a person or an agent made) costs nothing.
func (s *Server) taskChainCheck(ctx context.Context, t store.ScheduledTask, tenant string, chain []string) (string, error) {
	if len(chain) == 0 {
		return "", nil
	}
	scope := tenant
	if t.Level == store.TaskLevelInstance {
		scope = ""
	}
	lim, err := s.taskEffective(ctx, scope)
	if err != nil {
		return "", err
	}
	depth := store.TaskChainMax
	if lim.MaxChainDepth > 0 && lim.MaxChainDepth < depth {
		depth = lim.MaxChainDepth
	}
	return taskChainRefusal(t.TaskID, chain, depth), nil
}

// taskEventGo runs f off the request path, counted for taskEventsWait.
func (s *Server) taskEventGo(f func(ctx context.Context)) {
	v, _ := taskEventWaits.LoadOrStore(s, &sync.WaitGroup{})
	wg := v.(*sync.WaitGroup)
	wg.Add(1)
	go func() {
		defer wg.Done()
		defer func() {
			if p := recover(); p != nil {
				s.o.Log.Error().Interface("panic", p).Msg("scheduled task: event")
			}
		}()
		f(context.Background())
	}()
}

// taskEventsWait returns when every event run s started has ended.
func (s *Server) taskEventsWait() {
	if v, ok := taskEventWaits.Load(s); ok {
		v.(*sync.WaitGroup).Wait()
	}
}

// taskEventFire runs every task of tasks whose trigger is on and whose
// scope matches obj in memory (4.1), one run per task for cause. An object
// the scope does not match starts no run: no history row, nothing counted
// against the run cap. An issue's assignee:me reads each task's owner.
func (s *Server) taskEventFire(ctx context.Context, tasks []store.ScheduledTask, tenant, on, cause string, obj taskObject, chain []string) {
	for _, t := range tasks {
		if t.Trigger.On != on {
			continue
		}
		o := obj
		if o.Entity != nil {
			e := *o.Entity
			if t.Level != store.TaskLevelInstance {
				e.Me = t.OwnerID
			}
			o.Entity = &e
		}
		q, err := taskQuery(t, s.o.Now())
		if err != nil || !taskEventMatches(q, o) || !taskInWhere(t, o.Channel, o.Kind) {
			continue
		}
		taskEventRun(s, ctx, t, tenant, cause, &o, chain)
	}
}

// ---- the hooks -------------------------------------------------------------

// taskEventPost is the stored-post hook (wuiAfterStore and onSend, both
// only for an inserted row): message_new for the post, topic_new when it
// opened its topic (a channel-level post that is the opening card of its
// task id).
func (s *Server) taskEventPost(ctx context.Context, tenant string, m *msg.Message, isParent int) {
	s.taskAgentReplyPost(tenant, m) // row S5: an agent's answer closes its run (scheduled_task_agent.go)
	ts := s.taskStore()
	if ts == nil || !isLoopTrigger(m) || loopIDOf(ctx) != "" {
		return
	}
	ons := map[string]string{"message": "message_new"}
	if isParent == 1 {
		ons["topic"] = "topic_new"
	}
	if !s.taskEventMaybe(tenant, ons) {
		return
	}
	chain, files := taskChainOf(ctx), len(m.Files)
	s.taskEventGo(func(ctx context.Context) {
		row, err := s.o.Store.GetEditable(ctx, tenant, m.MsgID, s.o.Now())
		if err != nil || row.Channel == "" || row.Channel == store.ChannelScheduledRuns {
			return
		}
		sm := search.Msg{MsgID: row.MsgID, TaskID: row.TaskID, Parent: row.ParentTaskID, Channel: row.Channel,
			Kind: row.Kind, Body: row.Body, FromID: row.FromID, FromBox: row.FromBox, ToID: row.ToID, ToBox: row.ToBox,
			ReceivedAt: row.ReceivedAt, Files: files}
		s.taskEventMessage(ctx, s.taskEventTasks(ctx, ts, tenant, "message"), tenant,
			taskObject{Kind: "message", ID: row.MsgID, Channel: row.Channel, Title: row.Body, Owner: row.FromID, Msg: &sm}, chain)
		if isParent == 1 {
			s.taskEventTopic(ctx, ts, tenant, row, sm, chain)
		}
	})
}

// taskEventMessage fires message_new for obj. The message's tags are read
// once, and only when a message_new task asks for one (tag: or issue:, spec
// 212 5.1); the workspace's issue prefix only when one asks for issue:. The
// tasks a failed read concerns do not fire (-tag: would match the wrong
// message); every other task does.
func (s *Server) taskEventMessage(ctx context.Context, tasks []store.ScheduledTask, tenant string, obj taskObject, chain []string) {
	issue := func(q *search.Query) bool { return q.HasIssue() }
	tagged := func(q *search.Query) bool { return q.HasTag() || q.HasIssue() }
	asks := func(has func(*search.Query) bool) func(store.ScheduledTask) bool {
		return func(t store.ScheduledTask) bool {
			if t.Trigger.On != "message_new" {
				return false
			}
			q, err := taskQuery(t, s.o.Now())
			return err == nil && has(q)
		}
	}
	for _, read := range []struct {
		has  func(*search.Query) bool
		fill func(context.Context, string, *search.Msg) error
	}{{tagged, s.taskEventMsgTags}, {issue, s.taskEventMsgIssues}} {
		if !slices.ContainsFunc(tasks, asks(read.has)) {
			break // no tag: or issue: task (left): no issue: task either
		}
		if err := read.fill(ctx, tenant, obj.Msg); err != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Str("msg_id", obj.ID).Msg("scheduled task: message tags")
			tasks = slices.DeleteFunc(slices.Clone(tasks), asks(read.has)) // a clone: the cache holds tasks
		}
	}
	s.taskEventFire(ctx, tasks, tenant, "message_new", obj.ID, obj, chain)
}

// taskEventMsgTags fills m's tags: the write that stored the message has
// tagged it.
func (s *Server) taskEventMsgTags(ctx context.Context, tenant string, m *search.Msg) error {
	mt, ok := s.o.Store.(store.MessageTagStore)
	if !ok {
		return nil
	}
	id := strings.ToLower(m.MsgID)
	tags, err := mt.MessageTags(ctx, tenant, []string{id})
	for _, t := range tags[id] {
		m.Tags = append(m.Tags, t.Slug)
	}
	return err
}

// taskEventMsgIssues fills the tags of m that are the workspace's own issue
// keys; a message with no tag costs no read.
func (s *Server) taskEventMsgIssues(ctx context.Context, tenant string, m *search.Msg) error {
	is, ok := s.o.Store.(store.Issues)
	if !ok || len(m.Tags) == 0 {
		return nil
	}
	prefix, err := is.IssuePrefix(ctx, tenant)
	if err != nil {
		return err
	}
	m.IssueTags = search.OwnIssueTags(m.Tags, prefix)
	return nil
}

// taskEventTopic fires topic_new when row is the opening card of its task.
func (s *Server) taskEventTopic(ctx context.Context, ts store.ScheduledTaskStore, tenant string, row store.EditableMessage, sm search.Msg, chain []string) {
	tasks := s.taskEventTasks(ctx, ts, tenant, "topic")
	if !slices.ContainsFunc(tasks, func(t store.ScheduledTask) bool { return t.Trigger.On == "topic_new" }) {
		return
	}
	card, found, err := s.openingCard(ctx, tenant, row.TaskID)
	if err != nil || !found || card.MsgID != row.MsgID {
		return
	}
	title, _, _ := strings.Cut(strings.TrimSpace(card.Body), "\n")
	st := search.Topic{TaskID: card.TaskID, Parent: card.ParentTaskID, Channel: card.Channel, Title: title,
		LastAt: card.ReceivedAt, Msgs: []search.Msg{sm}}
	s.taskEventFire(ctx, tasks, tenant, "topic_new", card.TaskID,
		taskObject{Kind: "topic", ID: card.TaskID, Channel: card.Channel, Title: title, Owner: card.FromID, card: &card, Topic: &st}, chain)
}

// taskEventIssue is the issue hook: on is issue_new (createIssueOn) or
// issue_changed (updateIssue). A new issue's cause is its key; a change's
// is the key, its change time and a digest of the fields a scope reads, so
// each change runs a task once (two changes in one clock tick included).
func (s *Server) taskEventIssue(ctx context.Context, tenant, on string, out store.Issue) {
	ts := s.taskStore()
	if ts == nil || !s.taskEventMaybe(tenant, map[string]string{"issue": on}) {
		return
	}
	chain := taskChainOf(ctx)
	s.taskEventGo(func(ctx context.Context) {
		key, cause := out.Key(), out.Key()
		if on == "issue_changed" {
			cause += "@" + out.UpdatedAt.UTC().Format(time.RFC3339Nano) + "#" + issueStateDigest(out)
		}
		_, epic := treeKind(out, s.issueGetterOne(ctx, tenant))
		ent := search.Entity{Type: search.TypeIssue, Name: key + " " + out.Title, Text: append([]string{key, out.Title}, issueText(out)...),
			Status: out.Status, Priority: out.Priority, Assignee: out.Assignee, Labels: slices.Clone(out.Labels),
			Key: key, Epic: epic, Changed: out.UpdatedAt}
		i := out
		s.taskEventFire(ctx, s.taskEventTasks(ctx, ts, tenant, "issue"), tenant, on, cause,
			taskObject{Kind: "issue", ID: key, Title: out.Title, Owner: out.Assignee, Reporter: out.CreatedBy, issue: &i, Entity: &ent}, chain)
	})
}

// issueStateDigest is 12 hex of the issue fields a task scope reads.
func issueStateDigest(i store.Issue) string {
	h := sha256.Sum256([]byte(strings.Join([]string{i.Title, strings.Join(issueText(i), "\x00"), i.Status, strconv.Itoa(i.Priority),
		i.Assignee, strconv.Itoa(i.Parent), strings.Join(i.Labels, "\x00")}, "\x01")))
	return hex.EncodeToString(h[:6])
}

// issueGetterOne reads one issue at a time (an event's parent and epic).
func (s *Server) issueGetterOne(ctx context.Context, tenant string) issueGetter {
	is, ok := s.o.Store.(store.Issues)
	return func(n int) (store.Issue, bool) {
		if !ok || n == 0 {
			return store.Issue{}, false
		}
		i, err := is.GetIssue(ctx, tenant, n)
		return i, err == nil
	}
}
