package hub

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 187 row S6 (SPL-7515): the two levels, over S3's rig. The rig's
// workspace is the instance-admin workspace (Options.InstanceAdminWorkspace,
// t1 in production); a second workspace, other, has the same members.
// HUM-1 is an admin, HUM-4 a biz_owner, HUM-2 a developer (fakeAuthz gives
// one role per member in every workspace).
//
// Instance settings are hub_settings rows with no tenant: on the shared
// Postgres of PRE_PUSH_TIER=full every test puts back what it changed
// (instanceSet), and every task it makes is deleted at its end.
//
// RED CONTROL (D16, 5.3 item 6): in scheduled_task_limits.go
// taskRunRefusal, delete the `if t.Level == store.TaskLevelInstance` block
// (an instance run counted against the workspace's cap), and
// TestInstanceTaskRunsOutsideWorkspaceCap fails: with the workspace at its
// cap of 1, the instance run there is skipped "cap".

const (
	opTaskToken = "sa-token"
	opTaskEmail = "ops-sa@example.test"
)

// s6Rig is S3's rig with the operator door, a session seam and a second
// workspace.
type s6Rig struct {
	*taskRig
	other string
}

func newS6Rig(t *testing.T) *s6Rig {
	t.Helper()
	r := newTaskRig(t)
	_, key, _ := ed25519.GenerateKey(nil)
	s, err := New(Options{Store: r.st, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test",
		Log: zerolog.Nop(), WUIKey: key, RetentionChannels: 30 * 24 * time.Hour, Now: func() time.Time { return *r.now.Load() },
		ViewDoor: ViewDoorOff, InstanceAdminWorkspace: r.tid,
		OperatorEmails: []string{opTaskEmail},
		OperatorVerify: func(_ context.Context, tok, _ string) (string, error) {
			switch tok {
			case opTaskToken:
				return opTaskEmail, nil
			case "stranger":
				return "someone@example.test", nil
			}
			return "", errors.New("bad token")
		},
		SessionID: func(req *http.Request, _ string) (string, error) {
			if v := req.Header.Get(taskMemberHeader); v != "" {
				return v, nil
			}
			return "", errors.New("no session")
		},
		Authorizer: fakeAuthz{"HUM-1": rbac.Admin, "HUM-2": rbac.Developer, "HUM-3": rbac.Developer, "HUM-4": rbac.BizOwner}})
	if err != nil {
		t.Fatal(err)
	}
	r.s = s
	other := "s6" + uid.Hex(5)
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := r.st.CreateTenant(context.Background(), store.Tenant{ID: other, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	if err := r.st.CreateChannel(context.Background(), store.Channel{TenantID: other, ChannelID: "ops", Name: "ops",
		CreatedBy: "HUM-1", CreatedAt: r.clock()}); err != nil {
		t.Fatal(err)
	}
	return &s6Rig{taskRig: r, other: other}
}

// in sends one request to workspace tenant's host: as member when set,
// with the operator's Bearer token when tok is set.
func (r *s6Rig) in(t *testing.T, tenant, member, tok, method, path string, body any) (int, map[string]any) {
	t.Helper()
	saved := r.tid
	r.tid = tenant
	defer func() { r.tid = saved }()
	if tok == "" {
		return r.call(t, member, method, path, body)
	}
	return r.callBearer(t, tok, method, path, body)
}

// callBearer is call with Authorization: Bearer tok and no member session.
func (r *taskRig) callBearer(t *testing.T, tok, method, path string, body any) (int, map[string]any) {
	t.Helper()
	var rd *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	} else {
		rd = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, rd)
	req.Host = r.tid + ".example.test"
	req.Header.Set("Authorization", "Bearer "+tok)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	r.s.Handler().ServeHTTP(rec, req)
	out := map[string]any{}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

// instanceSet writes one instance key and puts the old value (or the
// key's default) back at the test's end.
func (r *taskRig) instanceSet(t *testing.T, key, value string) {
	t.Helper()
	ctx := context.Background()
	old, had, err := r.ts.HubSetting(ctx, key)
	if err != nil {
		t.Fatal(err)
	}
	if !had {
		d, _ := taskSettingDefOf(key)
		old, _ = json.Marshal(d.def)
	}
	t.Cleanup(func() { _ = r.ts.SetHubSetting(ctx, key, old, "test", time.Now()) })
	if err := r.ts.SetHubSetting(ctx, key, json.RawMessage(value), "test", time.Now()); err != nil {
		t.Fatal(err)
	}
}

// dropTask deletes tk at the test's end, so no later tick claims it.
func (r *taskRig) dropTask(t *testing.T, tk store.ScheduledTask) {
	t.Cleanup(func() {
		_ = r.ts.SetTaskState(context.Background(), tk.TenantID, tk.TaskID, store.TaskDeleted, "", time.Now())
	})
}

// D10: a member of the instance-admin workspace whose role holds
// tenant.settings (admin, biz_owner) reaches the instance routes, so does
// the allow-listed service account; a developer of that workspace, an
// admin of another, a stranger's token and no caller at all do not.
func TestInstanceRoutesD10Door(t *testing.T) {
	r := newS6Rig(t)
	cases := []struct {
		name, tenant, member, tok string
		want                      int
	}{
		{"t1 admin", r.tid, "HUM-1", "", 200},
		{"t1 biz_owner", r.tid, "HUM-4", "", 200},
		{"t1 developer", r.tid, "HUM-2", "", 403},
		{"admin of another workspace", r.other, "HUM-1", "", 403},
		{"the service account", r.tid, "", opTaskToken, 200},
		{"a token not allow-listed", r.tid, "", "stranger", 403},
		{"nobody", r.tid, "", "", 403},
	}
	for _, c := range cases {
		for _, path := range []string{"/v1/operator/task-settings", "/v1/operator/tasks", "/v1/operator/task-runs", "/v1/operator/task-usage"} {
			if code, body := r.in(t, c.tenant, c.member, c.tok, "GET", path, nil); code != c.want {
				t.Errorf("%s GET %s: %d %v, want %d", c.name, path, code, body, c.want)
			}
		}
	}
	if code, body := r.in(t, r.tid, "HUM-2", "", "PUT", "/v1/operator/task-settings",
		map[string]any{"settings": map[string]any{taskKeyEnabled: false}}); code != 403 || body["error"] != "not_allowed" {
		t.Fatalf("a t1 developer PUT: %d %v, want 403 not_allowed", code, body)
	}
}

// D18: a fresh workspace's caps read 50 runs a day and 500 000 AI tokens a
// month; the instance's own caps read the same.
func TestTaskEffectiveD18Defaults(t *testing.T) {
	r := newS6Rig(t)
	for _, tenant := range []string{r.other, ""} {
		lim, err := r.s.taskEffective(context.Background(), tenant)
		if err != nil {
			t.Fatal(err)
		}
		if !lim.Enabled || lim.RunsPerDay != 50 || lim.TokensPerMonth != 500000 || len(lim.Actions) != len(store.TaskActions) {
			t.Fatalf("%q: %+v, want on, 50 runs, 500000 tokens, every action", tenant, lim)
		}
	}
	code, body := r.call(t, "HUM-1", "GET", "/v1/operator/task-settings", nil)
	set, _ := body["settings"].(map[string]any)
	if code != 200 || set[taskKeyRunsDefault] != float64(50) || set[taskKeyQuotaDefault] != float64(500000) {
		t.Fatalf("GET task-settings: %d %v", code, body)
	}
}

// 5.3 item 1: instance off stops a workspace that is on.
func TestTaskInstanceOffStopsWorkspace(t *testing.T) {
	r := newS6Rig(t)
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.dropTask(t, tk)
	code, body := r.call(t, "HUM-1", "PUT", "/v1/operator/task-settings", map[string]any{"settings": map[string]any{taskKeyEnabled: false}})
	t.Cleanup(func() {
		_ = r.ts.SetHubSetting(context.Background(), taskKeyEnabled, json.RawMessage("true"), "test", time.Now())
	})
	if code != 200 {
		t.Fatalf("PUT enabled false: %d %v", code, body)
	}
	if run := r.run(tk); run.Outcome != "skipped" || run.Error != "disabled" {
		t.Fatalf("run with the instance off: %+v, want skipped disabled", run)
	}
	r.instanceSet(t, taskKeyEnabled, "true")
	if run := r.run(tk); run.Outcome != "ok" {
		t.Fatalf("run with the instance on: %+v, want ok", run)
	}
}

// 5.2 / 5.3 item 2: a workspace cap above the instance's is refused, one
// below is used; an instance override moves the ceiling.
func TestTaskWorkspaceCapOnlyLowers(t *testing.T) {
	r := newS6Rig(t)
	patch := func(v any) (int, map[string]any) {
		return r.call(t, "HUM-1", "PATCH", "/v1/tenant/settings", map[string]any{"settings": map[string]any{taskWSKeyRuns: v}})
	}
	if code, body := patch(60); code != 400 || body["error"] != "bad_setting" {
		t.Fatalf("runs_per_day 60 over the instance's 50: %d %v, want 400 bad_setting", code, body)
	}
	if code, body := patch(10); code != 200 {
		t.Fatalf("runs_per_day 10: %d %v", code, body)
	}
	if lim, _ := r.s.taskEffective(context.Background(), r.tid); lim.RunsPerDay != 10 {
		t.Fatalf("effective runs %d, want 10", lim.RunsPerDay)
	}
	r.instanceSet(t, taskKeyOverrides, `{"`+r.tid+`": {"runs_per_day": 5, "tokens_per_month": 1000}}`)
	if lim, _ := r.s.taskEffective(context.Background(), r.tid); lim.RunsPerDay != 5 || lim.TokensPerMonth != 1000 {
		t.Fatalf("effective under a lower override: %+v, want 5 runs, 1000 tokens", lim)
	}
	r.instanceSet(t, taskKeyOverrides, `{"`+r.tid+`": {"runs_per_day": 200}}`)
	if code, body := patch(60); code != 200 {
		t.Fatalf("runs_per_day 60 under an override of 200: %d %v", code, body)
	}
	if lim, _ := r.s.taskEffective(context.Background(), r.tid); lim.RunsPerDay != 60 || lim.TokensPerMonth != 500000 {
		t.Fatalf("effective: %+v, want 60 runs (the workspace's lower), 500000 tokens", lim)
	}
	if lim, _ := r.s.taskEffective(context.Background(), r.other); lim.RunsPerDay != 50 {
		t.Fatalf("another workspace: %d runs, want the default 50", lim.RunsPerDay)
	}
}

// 5.3 item 3: an action off at either level is refused at save and
// skipped at run.
func TestTaskActionOffAtEitherLevel(t *testing.T) {
	r := newS6Rig(t)
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "archive", store.TaskActionSpec{})
	r.dropTask(t, tk)
	check := func(level string) {
		t.Helper()
		var se *taskSaveError
		if err := r.s.validateTaskSave(context.Background(), tk); !errors.As(err, &se) || se.Field != "action_kind" {
			t.Fatalf("%s: save %v, want bad_task action_kind", level, err)
		}
		if run := r.run(tk); run.Outcome != "skipped" || run.Error != "action_off" {
			t.Fatalf("%s: run %+v, want skipped action_off", level, run)
		}
	}
	r.instanceSet(t, taskKeyActions, `["move","label","set_priority","notify","agent"]`)
	check("instance")
	r.instanceSet(t, taskKeyActions, `["move","archive","label","set_priority","notify","agent"]`)
	if code, body := r.call(t, "HUM-1", "PATCH", "/v1/tenant/settings",
		map[string]any{"settings": map[string]any{taskWSKeyActions: "notify,label"}}); code != 200 {
		t.Fatalf("workspace allowed_actions: %d %v", code, body)
	}
	check("workspace")
	r.instanceSet(t, taskKeyActions, `["notify"]`)
	if code, body := r.call(t, "HUM-1", "PATCH", "/v1/tenant/settings",
		map[string]any{"settings": map[string]any{taskWSKeyActions: "notify,label"}}); code != 400 {
		t.Fatalf("a workspace allowing an action the instance switched off: %d %v, want 400", code, body)
	}
}

// D16: an instance task runs in each listed workspace, writes one run row
// in each with level instance, and leaves the workspace's run count
// unchanged while the instance's rises; at its own cap the workspace still
// gets the instance run.
func TestInstanceTaskRunsOutsideWorkspaceCap(t *testing.T) {
	r := newS6Rig(t)
	ctx := context.Background()
	if _, err := r.st.(store.TenantKV).SetTenantSettings(ctx, r.tid, store.TenantSettingsPatch{Set: map[string]any{taskWSKeyRuns: 1}}); err != nil {
		t.Fatal(err)
	}
	ws := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.dropTask(t, ws)
	if run := r.run(ws); run.Outcome != "ok" {
		t.Fatalf("the workspace's one run: %+v", run)
	}
	if run := r.run(ws); run.Error != "cap" {
		t.Fatalf("the workspace's second run: %+v, want skipped cap", run)
	}
	if err := r.ts.SetTaskState(ctx, r.tid, ws.TaskID, store.TaskPaused, "by_person", r.clock()); err != nil {
		t.Fatal(err) // the tick below claims only the instance task
	}
	day := r.clock().UTC().Truncate(24 * time.Hour)
	wsBefore, _ := r.ts.RunsSince(ctx, r.tid, store.TaskLevelWorkspace, day)
	instBefore, _ := r.ts.RunsSince(ctx, "", store.TaskLevelInstance, day)
	code, body := r.call(t, "HUM-1", "POST", "/v1/operator/tasks", map[string]any{"name": "every workspace", "scope_object": "topic",
		"scope_where": []string{"ops"}, "trigger_kind": "every_n_minutes", "trigger_spec": map[string]any{"interval_min": 15},
		"action_kind": "notify", "action_spec": map[string]any{"mention": []string{"HUM-1"}}, "tenants": []string{r.tid, r.other}})
	if code != 201 {
		t.Fatalf("POST instance task: %d %v", code, body)
	}
	tk, err := r.ts.GetTask(ctx, "", body["task_id"].(string))
	if err != nil {
		t.Fatal(err)
	}
	r.dropTask(t, tk)
	r.post(t, "ops", "", "HUM-2", "a topic")
	r.advance(16 * time.Minute)
	r.s.ScheduledTaskTickOnce(ctx)
	for _, tenant := range []string{r.tid, r.other} {
		runs, err := r.ts.ListRuns(ctx, tenant, tk.TaskID, 10)
		if err != nil || len(runs) != 1 || runs[0].Level != store.TaskLevelInstance || runs[0].Outcome == "skipped" {
			t.Fatalf("%s: runs %+v %v, want one instance run, not skipped", tenant, runs, err)
		}
	}
	wsAfter, _ := r.ts.RunsSince(ctx, r.tid, store.TaskLevelWorkspace, day)
	instAfter, _ := r.ts.RunsSince(ctx, "", store.TaskLevelInstance, day)
	if wsAfter != wsBefore || instAfter < instBefore+2 {
		t.Fatalf("workspace runs %d -> %d (want unchanged), instance runs %d -> %d (want +2)", wsBefore, wsAfter, instBefore, instAfter)
	}
	code, body = r.call(t, "HUM-1", "GET", "/v1/operator/task-runs?task="+tk.TaskID, nil)
	if runs, _ := body["runs"].([]any); code != 200 || len(runs) != 2 {
		t.Fatalf("GET task-runs: %d %v, want 2 runs", code, body)
	}
}

// The instance task routes: create, list, pause, the save seam's refusal,
// delete; a task that lists no workspace covers every live one.
func TestInstanceTaskRoutes(t *testing.T) {
	r := newS6Rig(t)
	ctx := context.Background()
	b := map[string]any{"name": "nightly", "scope_object": "topic", "trigger_kind": "daily",
		"trigger_spec": map[string]any{"at_time": "03:00"}, "action_kind": "archive", "action_spec": map[string]any{}}
	code, body := r.callBearer(t, opTaskToken, "POST", "/v1/operator/tasks", b)
	if code != 201 || body["level"] != store.TaskLevelInstance || body["owner_id"] != PublicNoticeFrom {
		t.Fatalf("POST: %d %v", code, body)
	}
	id := body["task_id"].(string)
	tk, _ := r.ts.GetTask(ctx, "", id)
	r.dropTask(t, tk)
	if tk.CreatedBy != opTaskEmail {
		t.Fatalf("created_by %q, want the service account", tk.CreatedBy)
	}
	tenants := r.s.taskTenants(ctx, tk)
	if !slices.Contains(tenants, r.tid) || !slices.Contains(tenants, r.other) {
		t.Fatalf("an instance task with no list runs in %v, want both rig workspaces", tenants)
	}
	if code, body := r.call(t, "HUM-1", "GET", "/v1/operator/tasks", nil); code != 200 || !instanceListHas(body, id) {
		t.Fatalf("GET: %d %v", code, body)
	}
	b["state"] = store.TaskPaused
	if code, body := r.call(t, "HUM-1", "PUT", "/v1/operator/tasks/"+id, b); code != 200 || body["paused_reason"] != "by_person" {
		t.Fatalf("PUT paused: %d %v", code, body)
	}
	b["trigger_kind"], b["trigger_spec"] = "every_n_minutes", map[string]any{"interval_min": 5}
	if code, body := r.call(t, "HUM-1", "PUT", "/v1/operator/tasks/"+id, b); code != 400 || body["field"] != "interval_min" {
		t.Fatalf("PUT under the floor: %d %v, want 400 interval_min", code, body)
	}
	b["tenants"] = []string{"Not A Workspace"}
	if code, body := r.call(t, "HUM-1", "PUT", "/v1/operator/tasks/"+id, b); code != 400 || body["field"] != "tenants" {
		t.Fatalf("PUT a bad tenant: %d %v, want 400 tenants", code, body)
	}
	if code, _ := r.call(t, "HUM-1", "DELETE", "/v1/operator/tasks/"+id, nil); code != 204 {
		t.Fatalf("DELETE: %d", code)
	}
	if code, body := r.call(t, "HUM-1", "GET", "/v1/operator/tasks", nil); code != 200 || instanceListHas(body, id) {
		t.Fatalf("GET after delete: %d %v", code, body)
	}
	if code, _ := r.call(t, "HUM-1", "PUT", "/v1/operator/tasks/"+id, b); code != 404 {
		t.Fatalf("PUT a deleted task: %d, want 404", code)
	}
}

func instanceListHas(body map[string]any, id string) bool {
	list, _ := body["tasks"].([]any)
	return slices.ContainsFunc(list, func(x any) bool { m, _ := x.(map[string]any); return m["task_id"] == id })
}

// PUT /v1/operator/task-settings checks every value before writing any:
// a cap out of range, an unknown key, a chain deeper than 3 and an
// override of a non-workspace are 400, and nothing was written.
func TestInstanceSettingsPutChecks(t *testing.T) {
	r := newS6Rig(t)
	for name, set := range map[string]map[string]any{
		"unknown key":    {"tasks.nope": 1},
		"chain of 4":     {taskKeyMaxChain: 4},
		"negative cap":   {taskKeyEnabled: false, taskKeyRunsDefault: -1},
		"bad override":   {taskKeyOverrides: map[string]any{"Not A Workspace": map[string]any{"runs_per_day": 1}}},
		"unknown action": {taskKeyActions: []string{"notify", "explode"}},
	} {
		if code, body := r.call(t, "HUM-1", "PUT", "/v1/operator/task-settings", map[string]any{"settings": set}); code != 400 {
			t.Fatalf("%s: %d %v, want 400", name, code, body)
		}
	}
	if lim, _ := r.s.taskEffective(context.Background(), ""); !lim.Enabled {
		t.Fatal("a refused PUT switched the instance off")
	}
}

// usageRow is the task-usage row of tenant ("" = the instance's), or nil.
func usageRow(body map[string]any, tenant string) map[string]any {
	if tenant == "" {
		m, _ := body["instance"].(map[string]any)
		return m
	}
	rows, _ := body["workspaces"].([]any)
	for _, x := range rows {
		if m, _ := x.(map[string]any); m["tenant"] == tenant {
			return m
		}
	}
	return nil
}

// SPL-7560 (spec 187 6.2 Instance): GET /v1/operator/task-usage answers,
// per live workspace, its task count, runs today and AI tokens this month
// next to its effective caps, and the instance's own (D16). The rig's
// workspace has one task that ran once, under its own lowered cap of 7;
// other has none, under an instance override of 3 runs and 900 tokens.
// RED CONTROL: in taskUsageOf, count runs from month instead of day and
// the "a day later" check reads 1 run today; read taskEffective(ctx, "")
// instead of tenant and both rows read the instance's 50 runs.
func TestInstanceTaskUsage(t *testing.T) {
	r := newS6Rig(t)
	ctx := context.Background()
	if _, err := r.st.(store.TenantKV).SetTenantSettings(ctx, r.tid, store.TenantSettingsPatch{Set: map[string]any{taskWSKeyRuns: 7}}); err != nil {
		t.Fatal(err)
	}
	r.instanceSet(t, taskKeyOverrides, `{"`+r.other+`": {"runs_per_day": 3, "tokens_per_month": 900}}`)
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.dropTask(t, tk)
	if run := r.run(tk); run.Outcome != "ok" {
		t.Fatalf("the workspace's one run: %+v", run)
	}
	code, body := r.call(t, "HUM-1", "GET", "/v1/operator/task-usage", nil)
	if code != 200 {
		t.Fatalf("GET task-usage: %d %v", code, body)
	}
	for _, c := range []struct {
		tenant                      string
		tasks, runs, cap, tokensCap float64
	}{
		{r.tid, 1, 1, 7, 500000},
		{r.other, 0, 0, 3, 900},
	} {
		row := usageRow(body, c.tenant)
		if row == nil || row["tasks"] != c.tasks || row["runs_today"] != c.runs || row["runs_per_day"] != c.cap ||
			row["tokens_month"] != float64(0) || row["tokens_per_month"] != c.tokensCap || row["max_tasks"] != float64(100) || row["enabled"] != true {
			t.Errorf("%s: %v, want %v tasks, %v runs of %v, 0 tokens of %v", c.tenant, row, c.tasks, c.runs, c.cap, c.tokensCap)
		}
	}
	inst := usageRow(body, "")
	if inst == nil || inst["runs_per_day"] != float64(50) || inst["tokens_per_month"] != float64(500000) {
		t.Errorf("instance: %v, want the D16 caps 50 and 500000", inst)
	}
	if body["day_start"] == nil || body["month_start"] == nil {
		t.Errorf("no window starts: %v", body)
	}
	// The run of yesterday is not today's.
	r.advance(24 * time.Hour)
	if _, body = r.call(t, "HUM-1", "GET", "/v1/operator/task-usage", nil); usageRow(body, r.tid)["runs_today"] != float64(0) {
		t.Errorf("a day later: %v, want 0 runs today", usageRow(body, r.tid))
	}
}
