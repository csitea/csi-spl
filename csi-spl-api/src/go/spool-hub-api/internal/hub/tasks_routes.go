package hub

import (
	"context"
	"encoding/json"
	"errors"
	"mime"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// The workspace task routes (spec 187 sections 4.5, 5 and 6.2, wire 9.1.5,
// row S7, SPL-7344), over S1's store and S3's runner and save seams:
//
//	GET    /v1/tasks[?channel=&topic=&issue=&epic=]  every member reads the list
//	POST   /v1/tasks                                 create (D3, D17, D24)
//	GET    /v1/tasks/preview?object=&where=&q=       the live count; writes nothing
//	PUT    /v1/tasks/{id}                            edit, pause, resume
//	DELETE /v1/tasks/{id}                            soft delete (4.4)
//	POST   /v1/tasks/{id}/run                        run now, as the task's owner
//	GET    /v1/tasks/{id}/runs                       its history, newest first
//
// Who (4.5): a workspace admin (a role holding tenant.settings) creates,
// edits, runs and deletes any task. A member does so only for their own
// tasks, only while tasks.members_may_create is on, never with object
// channel (D3), never with an unbound scope (D24: a topic or message task
// over every channel, an issue task with no positive key: or epic: leaf),
// and never on another member's objects (D17): the save narrows the scope
// by refusing every positive leaf that names someone else's object (from:
// or assignee: another member, topic: a topic another member started,
// key: an issue neither assigned to nor reported by the member). What the
// query does not name, the run narrows: S3's owns() checks each matched
// object again before a fixed action applies, and the preview counts only
// what passes it.
//
// Errors (9.1.5): 400 bad_query (the grammar's error, as GET
// /v1/view/search answers it), 400 bad_task (naming the field), 403
// not_allowed, 404 not_found, 409 cap_reached.

// taskMaxPerWorkspace is tasks.max_per_workspace (5.1); row S6 makes it a
// setting.
const taskMaxPerWorkspace = 100

// taskBodyMax bounds a POST or PUT body: a 4000-character prompt fits.
const taskBodyMax = 32 << 10

// taskRunsLimit is the default and the most runs one history read answers.
const taskRunsLimit = 100

func (s *Server) routeTasks(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/tasks", s.handleTasksList)
	mux.HandleFunc("POST /v1/tasks", s.handleTaskCreate)
	mux.HandleFunc("GET /v1/tasks/preview", s.handleTaskPreview)
	mux.HandleFunc("PUT /v1/tasks/{id}", s.handleTaskUpdate)
	mux.HandleFunc("DELETE /v1/tasks/{id}", s.handleTaskDelete)
	mux.HandleFunc("POST /v1/tasks/{id}/run", s.handleTaskRunNow)
	mux.HandleFunc("GET /v1/tasks/{id}/runs", s.handleTaskRuns)
	mux.HandleFunc("OPTIONS /v1/tasks", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/tasks/{id}", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/tasks/{id}/run", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/tasks/{id}/runs", s.tasksPreflight)
}

func (s *Server) tasksPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// taskReq is the caller of one task route.
type taskReq struct {
	t     store.Tenant
	hum   string
	admin bool // holds tenant.settings (4.5)
	ts    store.ScheduledTaskStore
}

// taskCaller resolves a signed-in member of the workspace; write adds the
// billing and demo refusals every mutating route has. false has answered.
func (s *Server) taskCaller(w http.ResponseWriter, r *http.Request, write bool) (taskReq, bool) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return taskReq{}, false
	}
	if hum == "" {
		writeErr(w, http.StatusForbidden, "not_allowed", "scheduled tasks need a signed-in member session")
		return taskReq{}, false
	}
	a, err := s.access(r.Context(), hum, t.ID)
	if err != nil {
		writeErr(w, http.StatusForbidden, "not_allowed", "not a member of this workspace")
		return taskReq{}, false
	}
	ts := s.taskStore()
	if ts == nil {
		writeErr(w, http.StatusNotImplemented, "not_implemented", "this hub's store keeps no scheduled tasks")
		return taskReq{}, false
	}
	if write && !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return taskReq{}, false
	}
	if write && s.isDemoVisitor(r.Context(), t.ID, hum) {
		writeErr(w, http.StatusForbidden, "demo_read_only", "a demo visit reads scheduled tasks but does not change them")
		return taskReq{}, false
	}
	if write && a.ReadOnly() {
		writeReadOnlySeat(w)
		return taskReq{}, false
	}
	return taskReq{t: t, hum: hum, admin: a.Can(rbac.TenantSettings), ts: ts}, true
}

// taskOf loads the task of the route's {id}; a missing or deleted one is
// 404. mine asks for the member right over it (an admin's, or the
// member's own task): another member's is 403. false has answered.
func (s *Server) taskOf(w http.ResponseWriter, r *http.Request, q taskReq, mine bool) (store.ScheduledTask, bool) {
	cur, err := q.ts.GetTask(r.Context(), q.t.ID, r.PathValue("id"))
	switch {
	case errors.Is(err, store.ErrNotFound), err == nil && cur.State == store.TaskDeleted:
		writeErr(w, http.StatusNotFound, "not_found", "no such scheduled task")
		return cur, false
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return cur, false
	case mine && !q.admin && cur.OwnerID != q.hum:
		writeErr(w, http.StatusForbidden, "not_allowed", "this task is another member's (D3)")
		return cur, false
	}
	return cur, true
}

// ---- reads -------------------------------------------------------------------

// GET /v1/tasks: the workspace's tasks (deleted ones left out), filtered by
// the D21 and D23 dialogs' objects; every filter given must hold.
func (s *Server) handleTasksList(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, false)
	if !ok {
		return
	}
	all, err := q.ts.ListTasks(r.Context(), q.t.ID)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return
	}
	f := taskFilterOf(r)
	out := make([]map[string]any, 0, len(all))
	for _, t := range all {
		if f.keeps(t, s.o.Now()) {
			out = append(out, taskJSON(t))
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": out})
}

// taskFilter is the list's query: a channel its where names, and the
// positive topic:, key: and epic: leaves its query holds.
type taskFilter struct{ channel, topic, issue, epic string }

func taskFilterOf(r *http.Request) taskFilter {
	v := r.URL.Query()
	return taskFilter{channel: strings.TrimPrefix(strings.TrimSpace(v.Get("channel")), "#"),
		topic: strings.ToLower(strings.TrimSpace(v.Get("topic"))),
		issue: strings.ToUpper(strings.TrimSpace(v.Get("issue"))), epic: strings.ToUpper(strings.TrimSpace(v.Get("epic")))}
}

// keeps reports whether t passes every filter given.
func (f taskFilter) keeps(t store.ScheduledTask, now time.Time) bool {
	if f.channel != "" && !slices.Contains(t.ScopeWhere, f.channel) {
		return false
	}
	if f.topic == "" && f.issue == "" && f.epic == "" {
		return true
	}
	if strings.TrimSpace(t.ScopeQuery) == "" {
		return false // no condition holds no leaf
	}
	pq, err := search.Parse(t.ScopeQuery, now)
	if err != nil {
		return false
	}
	leaves := taskLeaves(pq.Root, false, nil)
	has := func(op, v string) bool {
		return v == "" || slices.ContainsFunc(leaves, func(l *search.Term) bool { return l.Op == op && l.Value == v })
	}
	return has(search.OpTopic, f.topic) && has(search.OpKey, f.issue) && has(search.OpEpic, f.epic)
}

// taskLeaves are the leaves of n not under a Not (an even number of Nots
// counts as positive), in query order.
func taskLeaves(n *search.Node, neg bool, out []*search.Term) []*search.Term {
	if n == nil {
		return out
	}
	switch n.Kind {
	case search.Leaf:
		if !neg {
			out = append(out, n.Term)
		}
	case search.Not:
		return taskLeaves(n.Kids[0], !neg, out)
	default:
		for _, k := range n.Kids {
			out = taskLeaves(k, neg, out)
		}
	}
	return out
}

// GET /v1/tasks/{id}/runs[?limit=]: a task's runs, newest first.
func (s *Server) handleTaskRuns(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, false)
	if !ok {
		return
	}
	cur, ok := s.taskOf(w, r, q, false)
	if !ok {
		return
	}
	limit := taskRunsLimit
	if n, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && n > 0 && n < taskRunsLimit {
		limit = n
	}
	runs, err := q.ts.ListRuns(r.Context(), q.t.ID, cur.TaskID, limit)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled task runs unavailable", err)
		return
	}
	out := make([]map[string]any, len(runs))
	for i, run := range runs {
		out[i] = taskRunJSON(run)
	}
	writeJSON(w, http.StatusOK, map[string]any{"task_id": cur.TaskID, "runs": out})
}

// GET /v1/tasks/preview?object=&where=a,b&q=: how many objects the scope
// matches now, read as the caller, with a member's count narrowed to their
// own objects (D17). One read; it writes nothing (4.3, D6).
func (s *Server) handleTaskPreview(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, false)
	if !ok {
		return
	}
	v := r.URL.Query()
	tk := store.ScheduledTask{TenantID: q.t.ID, Level: store.TaskLevelWorkspace, ScopeObject: v.Get("object"),
		ScopeQuery: v.Get("q"), MaxObjects: store.TaskMaxObjects}
	if where := strings.TrimSpace(v.Get("where")); where != "" {
		tk.ScopeWhere = strings.Split(where, ",")
	}
	if !slices.Contains(store.TaskObjects, tk.ScopeObject) {
		writeBadTask(w, badTask("scope_object", "one of "+strings.Join(store.TaskObjects, ", ")))
		return
	}
	if _, ok := s.taskParsed(w, tk); !ok {
		return
	}
	actor := taskActor{id: q.hum, viewer: q.hum, admin: q.admin}
	rc := taskRunCtx{t: tk, tenant: q.t.ID, actor: actor, now: s.o.Now().UTC()}
	objs, more, err := s.taskMatched(r.Context(), rc, nil)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "the preview is unavailable", err)
		return
	}
	n := 0
	for _, o := range objs {
		if actor.owns(o) {
			n++
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"count": n, "more": more})
}

// ---- writes ------------------------------------------------------------------

// taskBody is a POST or PUT body (9.1.5: the 8.1 columns in snake_case).
// The read-only fields a GET answers (task_id, owner_id, next_due_at ...)
// may come back in it and are ignored.
type taskBody struct {
	Name        string                `json:"name"`
	Template    string                `json:"template"`
	ScopeObject string                `json:"scope_object"`
	ScopeWhere  []string              `json:"scope_where"`
	ScopeQuery  string                `json:"scope_query"`
	MaxObjects  int                   `json:"max_objects"`
	TriggerKind string                `json:"trigger_kind"`
	Trigger     store.TaskTriggerSpec `json:"trigger_spec"`
	TZ          string                `json:"tz"`
	ActionKind  string                `json:"action_kind"`
	Action      store.TaskActionSpec  `json:"action_spec"`
	State       string                `json:"state"` // on or paused; "" keeps it (PUT) or is on (POST)
}

// readTaskBody decodes an application/json body; false has answered.
func readTaskBody(w http.ResponseWriter, r *http.Request) (taskBody, bool) {
	var b taskBody
	if mt, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || mt != "application/json" {
		writeErr(w, http.StatusUnsupportedMediaType, "unsupported_media_type", "Content-Type must be application/json")
		return b, false
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, taskBodyMax)).Decode(&b); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body is not a scheduled task object")
		return b, false
	}
	return b, true
}

// fill sets t's editable fields from b.
func (b taskBody) fill(t *store.ScheduledTask) {
	t.Name, t.Template, t.ScopeObject, t.ScopeWhere, t.ScopeQuery = b.Name, b.Template, b.ScopeObject, b.ScopeWhere, b.ScopeQuery
	t.MaxObjects, t.TriggerKind, t.Trigger, t.TZ = b.MaxObjects, b.TriggerKind, b.Trigger, b.TZ
	t.ActionKind, t.Action = b.ActionKind, b.Action
	if t.MaxObjects == 0 {
		t.MaxObjects = 100
	}
}

// POST /v1/tasks: a new workspace task, owned by the caller.
func (s *Server) handleTaskCreate(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, true)
	if !ok {
		return
	}
	b, ok := readTaskBody(w, r)
	if !ok {
		return
	}
	now := s.o.Now().UTC()
	tk := store.ScheduledTask{TenantID: q.t.ID, Level: store.TaskLevelWorkspace, OwnerID: q.hum, CreatedBy: q.hum,
		State: store.TaskOn, CreatedAt: now}
	b.fill(&tk)
	switch b.State {
	case "", store.TaskOn:
	case store.TaskPaused:
		tk.State, tk.PausedReason = store.TaskPaused, "by_person"
	default:
		writeBadTask(w, badTask("state", "on or paused"))
		return
	}
	if !s.taskSaveOK(w, r, q, tk) {
		return
	}
	all, err := q.ts.ListTasks(r.Context(), q.t.ID)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return
	}
	if len(all) >= taskMaxPerWorkspace {
		writeErr(w, http.StatusConflict, "cap_reached", "a workspace keeps at most "+strconv.Itoa(taskMaxPerWorkspace)+" tasks")
		return
	}
	tk.NextDueAt = taskDueOnSave(tk, now)
	out, err := q.ts.CreateTask(r.Context(), tk)
	if !s.taskWritten(w, r, q, err) {
		return
	}
	writeJSON(w, http.StatusCreated, taskJSON(out))
}

// PUT /v1/tasks/{id}: edit, pause (state paused) or resume (state on, next
// due from now, 4.4). An admin who edits a member's task takes it over
// (4.5): the editor becomes its owner.
func (s *Server) handleTaskUpdate(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, true)
	if !ok {
		return
	}
	cur, ok := s.taskOf(w, r, q, true)
	if !ok {
		return
	}
	b, ok := readTaskBody(w, r)
	if !ok {
		return
	}
	tk := cur
	b.fill(&tk)
	tk.OwnerID, tk.UpdatedAt = q.hum, s.o.Now().UTC()
	switch b.State {
	case "":
	case store.TaskOn:
		tk.State, tk.PausedReason = store.TaskOn, ""
	case store.TaskPaused:
		if cur.State != store.TaskPaused {
			tk.State, tk.PausedReason = store.TaskPaused, "by_person"
		}
	default:
		writeBadTask(w, badTask("state", "on or paused (DELETE deletes)"))
		return
	}
	if !s.taskSaveOK(w, r, q, tk) {
		return
	}
	tk.NextDueAt = taskDueOnSave(tk, tk.UpdatedAt)
	out, err := q.ts.UpdateTask(r.Context(), tk)
	if !s.taskWritten(w, r, q, err) {
		return
	}
	writeJSON(w, http.StatusOK, taskJSON(out))
}

// DELETE /v1/tasks/{id}: soft delete; the row and its runs stay 30 days.
func (s *Server) handleTaskDelete(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, true)
	if !ok {
		return
	}
	cur, ok := s.taskOf(w, r, q, true)
	if !ok {
		return
	}
	err := q.ts.SetTaskState(r.Context(), q.t.ID, cur.TaskID, store.TaskDeleted, "", s.o.Now().UTC())
	if !s.taskWritten(w, r, q, err) {
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// POST /v1/tasks/{id}/run: run the task once now, as its owner (S3's
// runTask: the caps, D17 at run, the result post); answers the run row.
func (s *Server) handleTaskRunNow(w http.ResponseWriter, r *http.Request) {
	q, ok := s.taskCaller(w, r, true)
	if !ok {
		return
	}
	cur, ok := s.taskOf(w, r, q, true)
	if !ok {
		return
	}
	run := s.runTask(r.Context(), cur, q.t.ID, "run_now:"+uid.New(), nil, nil)
	if run.RunID == "" {
		writeErr(w, http.StatusInternalServerError, "internal", "the run did not start")
		return
	}
	writeJSON(w, http.StatusOK, taskRunJSON(run))
}

// taskDueOnSave is a saved task's next due time: from now for a schedule
// task that is on, zero for an event task or a paused one.
func taskDueOnSave(t store.ScheduledTask, now time.Time) time.Time {
	if t.State != store.TaskOn {
		return time.Time{}
	}
	return taskNextDue(t, now)
}

// taskWritten answers a store write's error and runs the write hooks on
// success; false has answered.
func (s *Server) taskWritten(w http.ResponseWriter, r *http.Request, q taskReq, err error) bool {
	switch {
	case errors.Is(err, store.ErrBadTask):
		writeBadTask(w, badTask("task", "a value is outside its range (spec 187 8.1)"))
		return false
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such scheduled task")
		return false
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return false
	}
	s.afterTaskWrite(r.Context(), q.t.ID)
	return true
}

// ---- the save check (4.1, 4.5) -----------------------------------------------

// taskSaveOK is every check before a save, in order: the query parses for
// the object (400 bad_query), the caller's right over its scope (403
// not_allowed), then S3's validators (400 bad_task). false has answered.
func (s *Server) taskSaveOK(w http.ResponseWriter, r *http.Request, q taskReq, tk store.ScheduledTask) bool {
	if !slices.Contains(store.TaskObjects, tk.ScopeObject) {
		writeBadTask(w, badTask("scope_object", "one of "+strings.Join(store.TaskObjects, ", ")))
		return false
	}
	pq, ok := s.taskParsed(w, tk)
	if !ok {
		return false
	}
	why, err := s.taskRefusal(r.Context(), q, tk, pq)
	switch {
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return false
	case why != "":
		writeErr(w, http.StatusForbidden, "not_allowed", why)
		return false
	}
	if err := s.validateTaskSave(r.Context(), tk); err != nil {
		var se *taskSaveError
		if errors.As(err, &se) {
			writeBadTask(w, se)
		} else {
			writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		}
		return false
	}
	return true
}

// taskParsed parses tk's scope as one search (S3's taskQuery); a query the
// grammar refuses is answered as the search route answers it: 400
// bad_query with the grammar's detail, position and token, the position
// in the task's own query text. false has answered.
func (s *Server) taskParsed(w http.ResponseWriter, tk store.ScheduledTask) (*search.Query, bool) {
	if strings.TrimSpace(tk.ScopeQuery) != "" { // "" is no condition: every object of the scope
		if _, err := search.Parse(tk.ScopeQuery, s.o.Now()); err != nil {
			writeTaskQueryErr(w, err, true)
			return nil, false
		}
	}
	pq, err := taskQuery(tk, s.o.Now())
	if err != nil {
		writeTaskQueryErr(w, err, false)
		return nil, false
	}
	return pq, true
}

// writeTaskQueryErr answers err as 400 bad_query; own says the position is
// in the task's own text (else 0: an error of the whole scope, e.g. a
// type: in the conditions or an operator that does not apply to it).
func writeTaskQueryErr(w http.ResponseWriter, err error, own bool) {
	var pe *search.Error
	if !errors.As(err, &pe) {
		writeErr(w, http.StatusBadRequest, "bad_query", err.Error())
		return
	}
	pos := 0
	if own {
		pos = pe.Pos
	}
	writeJSON(w, http.StatusBadRequest, badQuery{"bad_query", pe.Detail, pos, pe.Token})
}

// taskBadBody is 400 bad_task: the detail and the field it names.
type taskBadBody struct {
	Error  string `json:"error"`
	Detail string `json:"detail"`
	Field  string `json:"field"`
}

func writeBadTask(w http.ResponseWriter, err error) {
	var se *taskSaveError
	if errors.As(err, &se) {
		writeJSON(w, http.StatusBadRequest, taskBadBody{"bad_task", se.Field + ": " + se.Reason, se.Field})
		return
	}
	writeErr(w, http.StatusBadRequest, "bad_task", err.Error())
}

// taskRefusal is why the caller may not save tk ("" when they may): D3,
// D24 and D17 for a member; an admin may save any task.
func (s *Server) taskRefusal(ctx context.Context, q taskReq, tk store.ScheduledTask, pq *search.Query) (string, error) {
	if q.admin {
		return "", nil
	}
	lim, err := s.taskEffective(ctx, q.t.ID)
	if err != nil {
		return "", err
	}
	switch {
	case !lim.MembersMayCreate:
		return "this workspace lets only its admins make scheduled tasks (D3)", nil
	case tk.ScopeObject == "channel":
		return "a task over channels is an admin's (D3)", nil
	case (tk.ScopeObject == "topic" || tk.ScopeObject == "message") && len(tk.ScopeWhere) == 0:
		return "name the task's channels: a task over every channel is an admin's (D24)", nil
	case tk.ScopeObject == "issue" && !taskIssueBound(pq):
		return "bind the task to an issue (key:) or an epic (epic:): an unbound issue task is an admin's (D24)", nil
	}
	return s.taskForeignLeaf(ctx, q, pq)
}

// taskIssueBound is D24 for an issue task: a positive key: or epic: leaf.
func taskIssueBound(pq *search.Query) bool {
	return slices.ContainsFunc(taskLeaves(pq.Root, false, nil), func(l *search.Term) bool {
		return l.Op == search.OpKey || l.Op == search.OpEpic
	})
}

// taskForeignLeaf is D17 at save, the member's scope narrowed: the first
// positive leaf that names another member's object, as the refusal (""
// when none).
func (s *Server) taskForeignLeaf(ctx context.Context, q taskReq, pq *search.Query) (string, error) {
	for _, l := range taskLeaves(pq.Root, false, nil) {
		mine, err := s.taskLeafMine(ctx, q, l)
		if err != nil {
			return "", err
		}
		if !mine {
			return l.Raw + " names another member's object: a member's task touches only their own (D17)", nil
		}
	}
	return "", nil
}

// taskLeafMine reports whether one positive leaf stays within the
// caller's own objects; a leaf that names no person's object does.
func (s *Server) taskLeafMine(ctx context.Context, q taskReq, l *search.Term) (bool, error) {
	switch l.Op {
	case search.OpFrom:
		return l.ID == q.hum, nil
	case search.OpAssignee:
		return l.ID == "" || l.ID == q.hum, nil
	case search.OpTopic:
		card, found, err := s.openingCard(ctx, q.t.ID, l.Value)
		return found && card.FromID == q.hum, err
	case search.OpKey:
		return s.taskIssueMine(ctx, q, l.Value)
	}
	return true, nil
}

// taskIssueMine: the issue key names is assigned to or reported by the
// caller (D17); a key with no issue is not theirs.
func (s *Server) taskIssueMine(ctx context.Context, q taskReq, key string) (bool, error) {
	is, ok := s.o.Store.(store.Issues)
	n, okRef := store.ParseIssueRef(key)
	if !ok || !okRef {
		return false, nil
	}
	i, err := is.GetIssue(ctx, q.t.ID, n)
	if errors.Is(err, store.ErrNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return strings.EqualFold(i.Key(), key) && (i.Assignee == q.hum || i.CreatedBy == q.hum), nil
}

// ---- wire (9.1.5) ------------------------------------------------------------

// taskJSON is a task as /v1/tasks answers it.
func taskJSON(t store.ScheduledTask) map[string]any {
	where := t.ScopeWhere
	if where == nil {
		where = []string{}
	}
	return map[string]any{"task_id": t.TaskID, "level": t.Level, "name": t.Name, "owner_id": t.OwnerID,
		"template": t.Template, "scope_object": t.ScopeObject, "scope_where": where, "scope_query": t.ScopeQuery,
		"max_objects": t.MaxObjects, "trigger_kind": t.TriggerKind, "trigger_spec": t.Trigger, "tz": taskZone(t.TZ),
		"action_kind": t.ActionKind, "action_spec": t.Action, "state": t.State, "paused_reason": t.PausedReason,
		"next_due_at": taskTimeJSON(t.NextDueAt), "fail_streak": t.FailStreak, "created_by": t.CreatedBy,
		"created_at": taskTimeJSON(t.CreatedAt), "updated_at": taskTimeJSON(t.UpdatedAt)}
}

// taskRunJSON is a run as /v1/tasks answers it (9.1.5: chain, agent_id).
func taskRunJSON(r store.TaskRun) map[string]any {
	chain, fails := r.Chain, r.Failures
	if chain == nil {
		chain = []string{}
	}
	if fails == nil {
		fails = []store.TaskRunFailure{}
	}
	return map[string]any{"run_id": r.RunID, "task_id": r.TaskID, "level": r.Level, "cause": r.Cause, "chain": chain,
		"started_at": taskTimeJSON(r.StartedAt), "ended_at": taskTimeJSON(r.EndedAt), "outcome": r.Outcome,
		"matched": r.Matched, "acted": r.Acted, "failures": fails, "error": r.Error, "tokens": r.Tokens,
		"agent_id": r.AgentID, "result_msg_id": r.ResultMsgID}
}

// taskTimeJSON is t in RFC 3339 UTC, or null when zero.
func taskTimeJSON(t time.Time) any {
	if t.IsZero() {
		return nil
	}
	return t.UTC().Format(time.RFC3339)
}
