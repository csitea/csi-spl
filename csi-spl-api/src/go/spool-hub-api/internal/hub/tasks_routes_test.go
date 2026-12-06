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
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 187 row S7 (SPL-7344): the workspace task routes, over S3's rig
// (scheduled_tasks_test.go: HUM-1 admin, HUM-2 and HUM-3 developers, the
// channels #ops, #dev and #old), with a member session per request.
//
// RED CONTROL (D17 at save, 4.5): in tasks_routes.go taskRefusal, replace
// `return s.taskForeignLeaf(ctx, q, pq)` with `return "", nil` (the
// member's scope saved without narrowing), and TestTasksRoutesD3Table
// fails: each "member on another's objects" row answers 201, not 403.

const taskMemberHeader = "X-Test-Member"

// newTaskRouteRig is S3's rig with its server swapped for one that reads
// the member from taskMemberHeader (the door off, as lde).
func newTaskRouteRig(t *testing.T) *taskRig {
	t.Helper()
	r := newTaskRig(t)
	_, key, _ := ed25519.GenerateKey(nil)
	s, err := New(Options{Store: r.st, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test",
		Log: zerolog.Nop(), WUIKey: key, RetentionChannels: 30 * 24 * time.Hour, Now: func() time.Time { return *r.now.Load() },
		ViewDoor: ViewDoorOff,
		SessionID: func(req *http.Request, _ string) (string, error) {
			if v := req.Header.Get(taskMemberHeader); v != "" {
				return v, nil
			}
			return "", errors.New("no session")
		},
		Authorizer: fakeAuthz{"HUM-1": rbac.Admin, "HUM-2": rbac.Developer, "HUM-3": rbac.Developer}})
	if err != nil {
		t.Fatal(err)
	}
	r.s = s
	return r
}

// call sends one request as member and answers the status and JSON body.
func (r *taskRig) call(t *testing.T, member, method, path string, body any) (int, map[string]any) {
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
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if member != "" {
		req.Header.Set(taskMemberHeader, member)
	}
	rec := httptest.NewRecorder()
	r.s.Handler().ServeHTTP(rec, req)
	out := map[string]any{}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

// taskReqBody is a POST body: every 15 minutes, notify HUM-1.
func taskReqBody(object string, where []string, query string) map[string]any {
	if where == nil {
		where = []string{}
	}
	return map[string]any{"name": "t " + object, "scope_object": object, "scope_where": where, "scope_query": query,
		"trigger_kind": "every_n_minutes", "trigger_spec": map[string]any{"interval_min": 15},
		"action_kind": "notify", "action_spec": map[string]any{"mention": []string{"HUM-1"}}}
}

// The D3 table (spec 187 9 row S7): admin any task; a member their own
// objects (D17); a member on another's objects, with object channel, or
// with an unbound scope (D24) is 403 not_allowed.
func TestTasksRoutesD3Table(t *testing.T) {
	r := newTaskRouteRig(t)
	own := r.post(t, "ops", "", "HUM-2", "my topic")
	other := r.post(t, "ops", "", "HUM-3", "their topic")
	mine := r.issue(t, "HUM-2", "", "mine")
	theirs := r.issue(t, "HUM-3", "HUM-3", "theirs")
	ops := []string{"ops"}
	cases := []struct {
		name, who string
		body      map[string]any
		want      int
	}{
		{"admin: channel task", "HUM-1", taskReqBody("channel", nil, ""), 201},
		{"admin: topic over every channel", "HUM-1", taskReqBody("topic", nil, ""), 201},
		{"admin: issue unbound", "HUM-1", taskReqBody("issue", nil, "status:todo"), 201},
		{"admin: another's topic", "HUM-1", taskReqBody("topic", ops, "topic:"+other), 201},
		{"member: own topic", "HUM-2", taskReqBody("topic", ops, "topic:"+own), 201},
		{"member: own messages", "HUM-2", taskReqBody("message", ops, "from:HUM-2 has:file"), 201},
		{"member: own issue", "HUM-2", taskReqBody("issue", nil, "key:"+mine.Key()), 201},
		{"member: an epic (narrowed at run)", "HUM-2", taskReqBody("issue", nil, "epic:SPL-900"), 201},
		{"member: another's topic", "HUM-2", taskReqBody("topic", ops, "topic:"+other), 403},
		{"member: another's issue", "HUM-2", taskReqBody("issue", nil, "key:"+theirs.Key()), 403},
		{"member: another's messages", "HUM-2", taskReqBody("message", ops, "from:HUM-3"), 403},
		{"member: another's in an OR", "HUM-2", taskReqBody("message", ops, "from:HUM-2 OR from:HUM-3"), 403},
		{"member: another's assignee", "HUM-2", taskReqBody("issue", nil, "key:"+mine.Key()+" assignee:HUM-3"), 403},
		{"member: object channel", "HUM-2", taskReqBody("channel", nil, ""), 403},
		{"member: topic over every channel", "HUM-2", taskReqBody("topic", nil, "topic:"+own), 403},
		{"member: issue unbound", "HUM-2", taskReqBody("issue", nil, "status:todo"), 403},
		{"member: issue, key only negated", "HUM-2", taskReqBody("issue", nil, "-key:"+mine.Key()), 403},
		{"no session", "", taskReqBody("topic", ops, ""), 403},
	}
	for _, c := range cases {
		code, body := r.call(t, c.who, "POST", "/v1/tasks", c.body)
		if code != c.want {
			t.Errorf("%s: %d %v, want %d", c.name, code, body, c.want)
			continue
		}
		if c.want == 403 && body["error"] != "not_allowed" {
			t.Errorf("%s: error %v, want not_allowed", c.name, body["error"])
		}
		if c.want == 201 && body["owner_id"] != c.who {
			t.Errorf("%s: owner %v, want %s", c.name, body["owner_id"], c.who)
		}
	}
}

// A member edits, runs and deletes only their own task; an admin edits a
// member's task and takes it over (4.5).
func TestTasksRoutesWriteRights(t *testing.T) {
	r := newTaskRouteRig(t)
	own := r.post(t, "ops", "", "HUM-2", "my topic")
	_, t2 := r.call(t, "HUM-2", "POST", "/v1/tasks", taskReqBody("topic", []string{"ops"}, "topic:"+own))
	_, t3 := r.call(t, "HUM-3", "POST", "/v1/tasks", taskReqBody("message", []string{"ops"}, ""))
	id2, id3 := t2["task_id"].(string), t3["task_id"].(string)
	if id2 == "" || id3 == "" {
		t.Fatalf("setup: %v %v", t2, t3)
	}
	edit := taskReqBody("message", []string{"ops"}, "")
	for _, c := range []struct {
		name, who, method, path string
		body                    any
		want                    int
	}{
		{"member edits another's", "HUM-2", "PUT", "/v1/tasks/" + id3, edit, 403},
		{"member runs another's", "HUM-2", "POST", "/v1/tasks/" + id3 + "/run", nil, 403},
		{"member deletes another's", "HUM-2", "DELETE", "/v1/tasks/" + id3, nil, 403},
		{"member pauses own", "HUM-2", "PUT", "/v1/tasks/" + id2, withState(taskReqBody("topic", []string{"ops"}, "topic:"+own), "paused"), 200},
		{"member runs own", "HUM-2", "POST", "/v1/tasks/" + id2 + "/run", nil, 200},
		{"member reads another's runs", "HUM-2", "GET", "/v1/tasks/" + id3 + "/runs", nil, 200},
		{"admin edits a member's", "HUM-1", "PUT", "/v1/tasks/" + id3, edit, 200},
		{"member deletes own", "HUM-2", "DELETE", "/v1/tasks/" + id2, nil, 204},
		{"deleted is gone", "HUM-2", "PUT", "/v1/tasks/" + id2, edit, 404},
		{"no such task", "HUM-1", "DELETE", "/v1/tasks/00000000-0000-4000-8000-000000000000", nil, 404},
	} {
		if code, body := r.call(t, c.who, c.method, c.path, c.body); code != c.want {
			t.Errorf("%s: %d %v, want %d", c.name, code, body, c.want)
		}
	}
	got, err := r.ts.GetTask(context.Background(), r.tid, id3)
	if err != nil || got.OwnerID != "HUM-1" {
		t.Errorf("the admin's edit did not take the task over: %+v %v", got.OwnerID, err)
	}
	if got, _ := r.ts.GetTask(context.Background(), r.tid, id2); got.State != store.TaskDeleted {
		t.Errorf("the deleted task is %s", got.State)
	}
	_, list := r.call(t, "HUM-2", "GET", "/v1/tasks", nil)
	if n := len(list["tasks"].([]any)); n != 1 {
		t.Errorf("the list has %d tasks, want 1 (the deleted one left out)", n)
	}
}

// Every task path the WUI calls cross-origin answers a preflight (204), the
// run history included.
func TestTasksRoutesPreflight(t *testing.T) {
	r := newTaskRouteRig(t)
	for _, p := range []string{"/v1/tasks", "/v1/tasks/preview", "/v1/tasks/x", "/v1/tasks/x/run", "/v1/tasks/x/runs"} {
		if code, _ := r.call(t, "", "OPTIONS", p, nil); code != 204 {
			t.Errorf("OPTIONS %s: %d, want 204", p, code)
		}
	}
}

func withState(b map[string]any, state string) map[string]any {
	b["state"] = state
	return b
}

// A run now answers its run row; the history lists it; the paused task
// resumes with a next due time from now.
func TestTasksRoutesRunNowAndHistory(t *testing.T) {
	r := newTaskRouteRig(t)
	r.post(t, "ops", "", "HUM-1", "a topic")
	_, tk := r.call(t, "HUM-1", "POST", "/v1/tasks", withState(taskReqBody("topic", []string{"ops"}, ""), "paused"))
	id := tk["task_id"].(string)
	if tk["state"] != "paused" || tk["paused_reason"] != "by_person" || tk["next_due_at"] != nil {
		t.Fatalf("a paused create: %v", tk)
	}
	code, run := r.call(t, "HUM-1", "POST", "/v1/tasks/"+id+"/run", nil)
	if code != 200 || run["outcome"] != "ok" || run["matched"] != float64(1) || run["task_id"] != id {
		t.Fatalf("run now: %d %v", code, run)
	}
	_, hist := r.call(t, "HUM-2", "GET", "/v1/tasks/"+id+"/runs", nil)
	runs, _ := hist["runs"].([]any)
	if len(runs) != 1 || runs[0].(map[string]any)["run_id"] != run["run_id"] {
		t.Fatalf("history: %v", hist)
	}
	_, on := r.call(t, "HUM-1", "PUT", "/v1/tasks/"+id, withState(taskReqBody("topic", []string{"ops"}, ""), "on"))
	want := r.clock().Add(15 * time.Minute).UTC().Format(time.RFC3339)
	if on["state"] != "on" || on["paused_reason"] != "" || on["next_due_at"] != want {
		t.Errorf("resume: %v, want next_due_at %s", on, want)
	}
}

// A refused query answers the grammar's error, as the search route does.
func TestTasksRoutesBadQuery(t *testing.T) {
	r := newTaskRouteRig(t)
	for _, c := range []struct{ name, object, q, detail string }{
		{"unbalanced", "topic", "(deploy", ""},
		{"a type: in the conditions", "topic", "type:message", ""},
		{"an operator of another type", "issue", "key:SPL-1 ext:pdf", ""},
		{"a bad key", "issue", "key:nope", "key: must be an issue key like SPL-7"},
	} {
		code, body := r.call(t, "HUM-1", "POST", "/v1/tasks", taskReqBody(c.object, []string{}, c.q))
		if code != 400 || body["error"] != "bad_query" || body["detail"] == "" {
			t.Errorf("%s: %d %v, want 400 bad_query", c.name, code, body)
			continue
		}
		if c.detail != "" && body["detail"] != c.detail {
			t.Errorf("%s: detail %q, want %q", c.name, body["detail"], c.detail)
		}
		if code, prev := r.call(t, "HUM-1", "GET", "/v1/tasks/preview?object="+c.object+"&q="+urlQ(c.q), nil); code != 400 || prev["error"] != "bad_query" {
			t.Errorf("%s preview: %d %v", c.name, code, prev)
		}
	}
	code, body := r.call(t, "HUM-1", "POST", "/v1/tasks", map[string]any{"name": "x", "scope_object": "topic", "scope_query": "",
		"trigger_kind": "every_n_minutes", "trigger_spec": map[string]any{"interval_min": 5},
		"action_kind": "notify", "action_spec": map[string]any{"mention": []string{"HUM-1"}}})
	if code != 400 || body["error"] != "bad_task" || body["field"] != "interval_min" {
		t.Errorf("the 15-minute floor: %d %v, want 400 bad_task interval_min", code, body)
	}
}

func urlQ(q string) string {
	return strings.NewReplacer(" ", "%20", "(", "%28", ":", "%3A").Replace(q)
}

// The preview counts what the scope matches now, a member's own objects
// only, and writes nothing: no task, no run, no post.
func TestTasksRoutesPreviewWritesNothing(t *testing.T) {
	r := newTaskRouteRig(t)
	r.post(t, "ops", "", "HUM-2", "mine one")
	r.post(t, "ops", "", "HUM-2", "mine two")
	r.post(t, "ops", "", "HUM-3", "theirs")
	r.post(t, "dev", "", "HUM-2", "in dev")
	ctx := context.Background()
	before, _ := r.st.ViewTopics(ctx, r.tid, store.TopicQuery{Channel: store.ChannelScheduledRuns, Limit: 50, Now: r.clock()})
	for _, c := range []struct {
		who, path string
		want      float64
	}{
		{"HUM-1", "/v1/tasks/preview?object=topic&where=ops", 3},
		{"HUM-2", "/v1/tasks/preview?object=topic&where=ops", 2},
		{"HUM-2", "/v1/tasks/preview?object=topic&where=ops,dev", 3},
		{"HUM-1", "/v1/tasks/preview?object=topic&where=ops&q=theirs", 1},
		{"HUM-2", "/v1/tasks/preview?object=channel", 0},
	} {
		code, body := r.call(t, c.who, "GET", c.path, nil)
		if code != 200 || body["count"] != c.want {
			t.Errorf("%s %s: %d %v, want count %v", c.who, c.path, code, body, c.want)
		}
	}
	tasks, _ := r.ts.ListTasks(ctx, r.tid)
	runs, _ := r.ts.RunsSince(ctx, r.tid, store.TaskLevelWorkspace, time.Time{})
	after, _ := r.st.ViewTopics(ctx, r.tid, store.TopicQuery{Channel: store.ChannelScheduledRuns, Limit: 50, Now: r.clock()})
	if len(tasks) != 0 || runs != 0 || len(after) != len(before) {
		t.Errorf("the preview wrote: %d tasks, %d runs, %d -> %d topics in #scheduled-runs", len(tasks), runs, len(before), len(after))
	}
}

// The dialogs' filters (D21, D23): a channel its where names, a positive
// topic:, key: or epic: leaf; a negated leaf does not list.
func TestTasksRoutesListFilters(t *testing.T) {
	r := newTaskRouteRig(t)
	topic := r.post(t, "ops", "", "HUM-1", "a topic")
	mk := func(object string, where []string, q string) string {
		code, body := r.call(t, "HUM-1", "POST", "/v1/tasks", taskReqBody(object, where, q))
		if code != 201 {
			t.Fatalf("create %q: %d %v", q, code, body)
		}
		return body["task_id"].(string)
	}
	inOps := mk("message", []string{"ops"}, "")
	inTopic := mk("message", []string{"ops"}, "topic:"+topic)
	notTopic := mk("message", []string{"dev"}, "-topic:"+topic)
	byKey := mk("issue", nil, "key:SPL-7 OR status:wip")
	byEpic := mk("issue", nil, "epic:SPL-17")
	_ = notTopic
	for _, c := range []struct {
		query string
		want  []string
	}{
		{"", []string{inOps, inTopic, notTopic, byKey, byEpic}},
		{"?channel=ops", []string{inOps, inTopic}},
		{"?topic=" + topic, []string{inTopic}},
		{"?issue=spl-7", []string{byKey}},
		{"?issue=SPL-70", nil},
		{"?epic=SPL-17", []string{byEpic}},
		{"?channel=dev&topic=" + topic, nil},
	} {
		_, body := r.call(t, "HUM-2", "GET", "/v1/tasks"+c.query, nil)
		var got []string
		for _, x := range body["tasks"].([]any) {
			got = append(got, x.(map[string]any)["task_id"].(string))
		}
		slices.Sort(got)
		slices.Sort(c.want)
		if strings.Join(got, ",") != strings.Join(c.want, ",") {
			t.Errorf("GET /v1/tasks%s = %v, want %v", c.query, got, c.want)
		}
	}
}
