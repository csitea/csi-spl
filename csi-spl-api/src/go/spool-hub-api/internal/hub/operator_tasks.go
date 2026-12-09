package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"mime"
	"net/http"
	"slices"
	"sort"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The instance level of scheduled tasks (spec 187 v0.7 section 5.1, D10,
// D16, row S6, SPL-7515):
//
//	GET    /v1/operator/task-settings   the 5.1 settings in force
//	PUT    /v1/operator/task-settings   set some ({"settings": {key: value | null}})
//	GET    /v1/operator/tasks           the instance tasks
//	POST   /v1/operator/tasks           a new instance task
//	PUT    /v1/operator/tasks/{id}      edit, pause, resume
//	DELETE /v1/operator/tasks/{id}      soft delete (4.4)
//	GET    /v1/operator/task-runs       instance runs, newest first (?task=&limit=)
//	GET    /v1/operator/task-usage      per workspace: tasks, runs today, tokens this month, caps (operator_task_usage.go)
//
// Two doors reach the same handlers (5.1): the env's service account, a
// Bearer Google id token checked as operatorAuth checks it (the
// operatorWorkspaceActor shape), and a person's session, instanceAdminAuth:
// a member of the instance-admin workspace (Options.InstanceAdminWorkspace,
// t1 by default) whose role holds tenant.settings, read at each request
// (D10: no flag, no new role). Anyone else gets 403 not_allowed. A live
// act-as clone reads but writes nothing (the operatorActor rule).
//
// An instance task acts as HUB-0 with a workspace admin's rights in each
// workspace it lists, or in every live one when it lists none (4.5, D4);
// its runs count against the instance's own caps, never a workspace's
// (D16, taskRunRefusal). Every save goes through S3's validateTaskSave and
// every write through afterTaskWrite (plan 2.4 N4 f).

// instanceAdminWorkspace is the workspace whose admins are the instance's.
func (s *Server) instanceAdminWorkspace() string {
	if s.o.InstanceAdminWorkspace == "" {
		return "t1"
	}
	return s.o.InstanceAdminWorkspace
}

// instanceAdmin reports whether member is an admin (a role holding
// tenant.settings) of the config's instance-admin workspace (D10); tenant
// is the workspace of the member's session.
func (s *Server) instanceAdmin(ctx context.Context, tenant, member string) (bool, error) {
	if member == "" || tenant != s.instanceAdminWorkspace() {
		return false, nil
	}
	a, err := s.access(ctx, member, tenant)
	switch {
	case errors.Is(err, rbac.ErrNotMember):
		return false, nil
	case err != nil:
		return false, err
	}
	return a.Can(rbac.TenantSettings), nil
}

// instanceAdminAuth is the person's door: false has answered (403
// not_allowed for a member who is not an instance admin).
func (s *Server) instanceAdminAuth(w http.ResponseWriter, r *http.Request) (string, bool) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return "", false
	}
	admin, err := s.instanceAdmin(r.Context(), t.ID, hum)
	switch {
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "the instance admin check failed", err)
		return "", false
	case !admin:
		writeErr(w, http.StatusForbidden, "not_allowed", "only an admin of the "+s.instanceAdminWorkspace()+
			" workspace sets the instance's scheduled tasks (spec 187 D10)")
		return "", false
	case r.Method != http.MethodGet && s.readerIsActAsClone(r.Context(), t.ID, hum):
		writeErr(w, http.StatusForbidden, "not_allowed", "an act-as clone reads the instance's scheduled tasks but changes none")
		return "", false
	}
	return hum, true
}

// instanceTaskCaller is either door: the allow-listed service account when
// the request carries a Bearer token and no member session, else the
// person's session. It answers who acts (an email or a HUM id) and the
// task store; false has answered.
func (s *Server) instanceTaskCaller(w http.ResponseWriter, r *http.Request) (string, store.ScheduledTaskStore, bool) {
	var who string
	var ok bool
	_, bearer := strings.CutPrefix(strings.TrimSpace(r.Header.Get("Authorization")), "Bearer ")
	if bearer && s.operatorEnabled() && !s.carriesSession(r) {
		who, ok = s.operatorAuth(w, r)
	} else {
		who, ok = s.instanceAdminAuth(w, r)
	}
	if !ok {
		return "", nil, false
	}
	ts := s.taskStore()
	if ts == nil {
		writeErr(w, http.StatusNotImplemented, "not_implemented", "this hub's store keeps no scheduled tasks")
		return "", nil, false
	}
	return who, ts, true
}

func (s *Server) routeOperatorTasks(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/operator/task-settings", s.handleInstanceTaskSettings)
	mux.HandleFunc("PUT /v1/operator/task-settings", s.handleInstanceTaskSettingsPut)
	mux.HandleFunc("GET /v1/operator/tasks", s.handleInstanceTasks)
	mux.HandleFunc("POST /v1/operator/tasks", s.handleInstanceTaskCreate)
	mux.HandleFunc("PUT /v1/operator/tasks/{id}", s.handleInstanceTaskUpdate)
	mux.HandleFunc("DELETE /v1/operator/tasks/{id}", s.handleInstanceTaskDelete)
	mux.HandleFunc("GET /v1/operator/task-runs", s.handleInstanceTaskRuns)
	mux.HandleFunc("GET /v1/operator/task-usage", s.handleInstanceTaskUsage)
	mux.HandleFunc("OPTIONS /v1/operator/task-settings", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/operator/tasks", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/operator/tasks/{id}", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/operator/task-runs", s.tasksPreflight)
	mux.HandleFunc("OPTIONS /v1/operator/task-usage", s.tasksPreflight)
}

// ---- settings (5.1) ----------------------------------------------------------

// GET /v1/operator/task-settings: every 5.1 key with the value in force.
func (s *Server) handleInstanceTaskSettings(w http.ResponseWriter, r *http.Request) {
	if _, _, ok := s.instanceTaskCaller(w, r); !ok {
		return
	}
	s.writeInstanceTaskSettings(w, r)
}

func (s *Server) writeInstanceTaskSettings(w http.ResponseWriter, r *http.Request) {
	iv, err := s.taskInstance(r.Context())
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "the instance's task settings were not read", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"settings": iv})
}

// PUT /v1/operator/task-settings {"settings": {key: value | null}}: every
// value is checked before any is written; null writes the key's default.
// tasks.overrides is replaced whole. Answers the settings in force.
func (s *Server) handleInstanceTaskSettingsPut(w http.ResponseWriter, r *http.Request) {
	who, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	var body struct {
		Settings map[string]json.RawMessage `json:"settings"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, taskBodyMax)).Decode(&body); err != nil || len(body.Settings) == 0 {
		writeErr(w, http.StatusBadRequest, "bad_json", `body is {"settings": {key: value}}`)
		return
	}
	vals, why := instanceSettingsPatch(body.Settings)
	if why != "" {
		writeErr(w, http.StatusBadRequest, "bad_setting", why)
		return
	}
	now := s.o.Now().UTC()
	for key, raw := range vals {
		if err := ts.SetHubSetting(r.Context(), key, raw, who, now); err != nil {
			writeErrCause(w, http.StatusInternalServerError, "internal", "the instance's task settings were not saved", err)
			return
		}
	}
	s.o.Log.Info().Str("by", who).Int("keys", len(vals)).Msg("scheduled task: instance settings changed")
	s.writeInstanceTaskSettings(w, r)
}

// instanceSettingsPatch checks every key and value of in and answers the
// JSON each key stores, or why it refuses.
func instanceSettingsPatch(in map[string]json.RawMessage) (map[string]json.RawMessage, string) {
	out := make(map[string]json.RawMessage, len(in))
	for key, raw := range in {
		d, ok := taskSettingDefOf(key)
		if !ok {
			return nil, key + " is not an instance task setting (spec 187 5.1)"
		}
		v := d.def
		if !bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
			var err error
			if v, err = d.parse(raw); err != nil {
				return nil, err.Error()
			}
		}
		b, err := json.Marshal(v)
		if err != nil {
			return nil, key + " is not a JSON value"
		}
		out[key] = b
	}
	return out, ""
}

// ---- tasks -------------------------------------------------------------------

// instanceTaskBody is a POST or PUT body: a workspace task's (S7) plus the
// workspaces it runs in; on PUT a missing tenants keeps them.
type instanceTaskBody struct {
	taskBody
	Tenants *[]string `json:"tenants"`
}

// instanceTaskJSON is an instance task as the routes answer it.
func instanceTaskJSON(t store.ScheduledTask) map[string]any {
	out := taskJSON(t)
	tenants := t.InstanceTenants
	if tenants == nil {
		tenants = []string{}
	}
	out["tenants"] = tenants
	return out
}

// GET /v1/operator/tasks: the instance tasks, deleted ones left out.
func (s *Server) handleInstanceTasks(w http.ResponseWriter, r *http.Request) {
	_, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	all, err := ts.ListTasks(r.Context(), "")
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return
	}
	out := make([]map[string]any, 0, len(all))
	for _, t := range all {
		if t.State != store.TaskDeleted {
			out = append(out, instanceTaskJSON(t))
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": out})
}

// readInstanceTaskBody decodes a body and checks its tenants (each a
// workspace id, at most TaskWhereMax, no repeat); false has answered.
func readInstanceTaskBody(w http.ResponseWriter, r *http.Request) (instanceTaskBody, bool) {
	var b instanceTaskBody
	if mt, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || mt != "application/json" {
		writeErr(w, http.StatusUnsupportedMediaType, "unsupported_media_type", "Content-Type must be application/json")
		return b, false
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, taskBodyMax)).Decode(&b); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body is not a scheduled task object")
		return b, false
	}
	if b.Tenants == nil {
		return b, true
	}
	seen := map[string]bool{}
	for _, id := range *b.Tenants {
		if !msg.ValidTenantID(id) || seen[id] || len(seen) >= store.TaskWhereMax {
			writeBadTask(w, badTask("tenants", "at most "+strconv.Itoa(store.TaskWhereMax)+" workspace ids, each once"))
			return b, false
		}
		seen[id] = true
	}
	return b, true
}

// instanceTaskSaveOK is S7's save check as an admin (the scope parses, S3's
// validators with the instance's limits); false has answered.
func (s *Server) instanceTaskSaveOK(w http.ResponseWriter, r *http.Request, ts store.ScheduledTaskStore, tk store.ScheduledTask) bool {
	return s.taskSaveOK(w, r, taskReq{admin: true, ts: ts}, tk)
}

// POST /v1/operator/tasks: a new instance task, acting as HUB-0.
func (s *Server) handleInstanceTaskCreate(w http.ResponseWriter, r *http.Request) {
	who, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	b, ok := readInstanceTaskBody(w, r)
	if !ok {
		return
	}
	now := s.o.Now().UTC()
	tk := store.ScheduledTask{Level: store.TaskLevelInstance, OwnerID: PublicNoticeFrom, CreatedBy: who,
		State: store.TaskOn, CreatedAt: now}
	b.fill(&tk)
	if b.Tenants != nil {
		tk.InstanceTenants = *b.Tenants
	}
	switch b.State {
	case "", store.TaskOn:
	case store.TaskPaused:
		tk.State, tk.PausedReason = store.TaskPaused, "by_person"
	default:
		writeBadTask(w, badTask("state", "on or paused"))
		return
	}
	if !s.instanceTaskSaveOK(w, r, ts, tk) || !s.instanceTaskRoom(w, r, ts) {
		return
	}
	tk.NextDueAt = taskDueOnSave(tk, now)
	out, err := ts.CreateTask(r.Context(), tk)
	if !s.instanceTaskWritten(w, r, err) {
		return
	}
	writeJSON(w, http.StatusCreated, instanceTaskJSON(out))
}

// instanceTaskRoom is tasks.max_per_workspace for the instance's own list
// (409 cap_reached); false has answered.
func (s *Server) instanceTaskRoom(w http.ResponseWriter, r *http.Request, ts store.ScheduledTaskStore) bool {
	iv, err := s.taskInstance(r.Context())
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "the instance's task settings were not read", err)
		return false
	}
	all, err := ts.ListTasks(r.Context(), "")
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return false
	}
	n := 0
	for _, t := range all {
		if t.State != store.TaskDeleted {
			n++
		}
	}
	if limit := iv.num(taskKeyMaxPerWS); int64(n) >= limit {
		writeErr(w, http.StatusConflict, "cap_reached", "the instance keeps at most "+strconv.FormatInt(limit, 10)+" tasks")
		return false
	}
	return true
}

// instanceTaskOf loads {id} as an instance task; deleted is 404.
func (s *Server) instanceTaskOf(w http.ResponseWriter, r *http.Request, ts store.ScheduledTaskStore) (store.ScheduledTask, bool) {
	cur, err := ts.GetTask(r.Context(), "", r.PathValue("id"))
	switch {
	case errors.Is(err, store.ErrNotFound), err == nil && cur.State == store.TaskDeleted:
		writeErr(w, http.StatusNotFound, "not_found", "no such instance task")
		return cur, false
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return cur, false
	}
	return cur, true
}

// PUT /v1/operator/tasks/{id}: edit, pause (state paused) or resume (state
// on, next due from now, 4.4). It stays HUB-0's.
func (s *Server) handleInstanceTaskUpdate(w http.ResponseWriter, r *http.Request) {
	_, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	cur, ok := s.instanceTaskOf(w, r, ts)
	if !ok {
		return
	}
	b, ok := readInstanceTaskBody(w, r)
	if !ok {
		return
	}
	tk := cur
	b.fill(&tk)
	if b.Tenants != nil {
		tk.InstanceTenants = *b.Tenants
	}
	tk.UpdatedAt = s.o.Now().UTC()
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
	if !s.instanceTaskSaveOK(w, r, ts, tk) {
		return
	}
	tk.NextDueAt = taskDueOnSave(tk, tk.UpdatedAt)
	out, err := ts.UpdateTask(r.Context(), tk)
	if !s.instanceTaskWritten(w, r, err) {
		return
	}
	writeJSON(w, http.StatusOK, instanceTaskJSON(out))
}

// DELETE /v1/operator/tasks/{id}: soft delete; the row and its runs stay 30 days.
func (s *Server) handleInstanceTaskDelete(w http.ResponseWriter, r *http.Request) {
	_, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	cur, ok := s.instanceTaskOf(w, r, ts)
	if !ok {
		return
	}
	err := ts.SetTaskState(r.Context(), "", cur.TaskID, store.TaskDeleted, "", s.o.Now().UTC())
	if !s.instanceTaskWritten(w, r, err) {
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// instanceTaskWritten answers a store write's error and runs the write
// hooks for the instance on success; false has answered.
func (s *Server) instanceTaskWritten(w http.ResponseWriter, r *http.Request, err error) bool {
	return s.taskWritten(w, r, taskReq{}, err)
}

// GET /v1/operator/task-runs[?task=&limit=]: the runs of one instance task,
// or of every instance task, in every workspace each runs in, newest first.
func (s *Server) handleInstanceTaskRuns(w http.ResponseWriter, r *http.Request) {
	_, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	limit := taskRunsLimit
	if n, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && n > 0 && n < taskRunsLimit {
		limit = n
	}
	tasks, err := ts.ListTasks(r.Context(), "")
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled tasks unavailable", err)
		return
	}
	if id := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("task"))); id != "" {
		tasks = slices.DeleteFunc(tasks, func(t store.ScheduledTask) bool { return t.TaskID != id })
	}
	runs, err := s.instanceRuns(r.Context(), ts, tasks, limit)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "scheduled task runs unavailable", err)
		return
	}
	out := make([]map[string]any, len(runs))
	for i, run := range runs {
		out[i] = taskRunJSON(run)
		out[i]["tenant"] = run.TenantID
	}
	writeJSON(w, http.StatusOK, map[string]any{"runs": out})
}

// instanceRuns reads each task's runs in each of its workspaces and
// answers the newest limit of them.
func (s *Server) instanceRuns(ctx context.Context, ts store.ScheduledTaskStore, tasks []store.ScheduledTask, limit int) ([]store.TaskRun, error) {
	var all []store.TaskRun
	for _, t := range tasks {
		for _, tenant := range s.taskTenants(ctx, t) {
			runs, err := ts.ListRuns(ctx, tenant, t.TaskID, limit)
			if err != nil {
				return nil, err
			}
			all = append(all, runs...)
		}
	}
	sort.Slice(all, func(i, j int) bool {
		if !all[i].StartedAt.Equal(all[j].StartedAt) {
			return all[i].StartedAt.After(all[j].StartedAt)
		}
		return all[i].RunID < all[j].RunID
	})
	if len(all) > limit {
		all = all[:limit]
	}
	return all, nil
}
