package hub_test

import (
	"context"
	"net/http"
	"reflect"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 187 row S11 (SPL-7443): PUT / DELETE /v1/{topics,messages}/{id}/labels/{label_id}
// (4.3.1, 9.1.5). archiveEnv: HUM-8 owns the workspace, HUM-9 is an admin,
// HUM-7 here an internal accountant (topics.read, no issues.edit), everyone
// else a developer.

func labelEnv(t *testing.T) (*env, string) {
	t.Helper()
	e := archiveEnv(t, func(o *hub.Options) {
		o.Authorizer = roleOf{"HUM-8": rbac.BizOwner, "HUM-9": rbac.Admin, "HUM-7": rbac.InternalAccountant}
	})
	tid, _ := e.tenant()
	for _, id := range []string{"urgent", "bug"} {
		if _, err := e.st.(store.Issues).CreateIssueLabel(context.Background(), store.IssueLabel{TenantID: tid, LabelID: id, Name: id}, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	return e, tid
}

func labelPath(kind, id, label string) string {
	return "/v1/" + kind + "/" + id + "/labels/" + label
}

func storedObjectLabels(t *testing.T, e *env, tid, kind, id string) []string {
	t.Helper()
	ls := e.st.(store.ObjectLabelStore)
	read := ls.TopicLabels
	if kind == "messages" {
		read = ls.MessageLabels
	}
	got, err := read(context.Background(), tid, []string{id})
	if err != nil {
		t.Fatal(err)
	}
	return got[id]
}

// TestObjectLabelRoutes: a member adds and removes a label on a topic and on
// a message (204, idempotent both ways); a label not in the catalogue is
// 400 bad_label; the store holds what the routes said.
// RED CONTROL: answer 200 in storeObjectLabel and every 204 check fails.
func TestObjectLabelRoutes(t *testing.T) {
	e, tid := labelEnv(t)
	task := uuidV4()
	msg := putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	for _, c := range []struct{ kind, id string }{{"topics", task}, {"messages", msg}} {
		for _, l := range []string{"urgent", "bug", "urgent"} {
			if code, out := call(t, e, tid, http.MethodPut, labelPath(c.kind, c.id, l), "HUM-1", nil); code != http.StatusNoContent {
				t.Fatalf("PUT %s %s: %d %v", c.kind, l, code, out)
			}
		}
		if got := storedObjectLabels(t, e, tid, c.kind, c.id); !reflect.DeepEqual(got, []string{"bug", "urgent"}) {
			t.Fatalf("%s stored %v", c.kind, got)
		}
		if code, out := call(t, e, tid, http.MethodPut, labelPath(c.kind, c.id, "nope"), "HUM-1", nil); code != http.StatusBadRequest || out["error"] != "bad_label" {
			t.Fatalf("PUT %s an unknown label: %d %v, want 400 bad_label", c.kind, code, out)
		}
		for range 2 {
			if code, out := call(t, e, tid, http.MethodDelete, labelPath(c.kind, c.id, "bug"), "HUM-1", nil); code != http.StatusNoContent {
				t.Fatalf("DELETE %s: %d %v", c.kind, code, out)
			}
		}
		if got := storedObjectLabels(t, e, tid, c.kind, c.id); !reflect.DeepEqual(got, []string{"urgent"}) {
			t.Fatalf("%s after the DELETE %v", c.kind, got)
		}
	}
}

// TestObjectLabelRoutesRefused: no member session and a role without
// issues.edit are 403; a topic or message the caller cannot read, an
// unknown id and an id that is no uuid are 404; nothing is stored.
// RED CONTROL: drop the issues.edit permit in labelCaller and HUM-7 gets 204.
func TestObjectLabelRoutesRefused(t *testing.T) {
	e, tid := labelEnv(t)
	now := time.Now().UTC()
	task := uuidV4()
	msg := putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, now)
	dm, dmMsg := uuidV4(), uuidV4()
	m := store.Message{TenantID: tid, MsgID: dmMsg, TaskID: dm, IsParent: 1, TS: now, FromBox: hub.WUIBox, FromID: "HUM-1",
		ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "a DM " + dmMsg, Files: []byte(`[]`), Msg: []byte(`{"v":1}`),
		Env: []byte(`{"id":"` + dmMsg + `"}`), ReceivedAt: now, ExpiresAt: now.Add(30 * 24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		kind, id, as string
		want         int
	}{
		{"topics", task, "", http.StatusForbidden},
		{"topics", task, "HUM-7", http.StatusForbidden},
		{"messages", msg, "HUM-7", http.StatusForbidden},
		{"topics", dm, "HUM-2", http.StatusNotFound},
		{"messages", dmMsg, "HUM-9", http.StatusNotFound},
		{"topics", uuidV4(), "HUM-1", http.StatusNotFound},
		{"messages", uuidV4(), "HUM-1", http.StatusNotFound},
		{"topics", "not-a-uuid", "HUM-1", http.StatusNotFound},
		{"messages", "not-a-uuid", "HUM-1", http.StatusNotFound},
	} {
		if code, out := call(t, e, tid, http.MethodPut, labelPath(c.kind, c.id, "urgent"), c.as, nil); code != c.want {
			t.Errorf("PUT %s %s as %q: %d %v, want %d", c.kind, c.id, c.as, code, out, c.want)
		}
	}
	for _, c := range []struct{ kind, id string }{{"topics", task}, {"messages", msg}, {"topics", dm}, {"messages", dmMsg}} {
		if got := storedObjectLabels(t, e, tid, c.kind, c.id); len(got) != 0 {
			t.Errorf("a refused PUT stored %v on %s %s", got, c.kind, c.id)
		}
	}
	// CONTROL: the DM's end may.
	if code, out := call(t, e, tid, http.MethodPut, labelPath("topics", dm, "urgent"), "HUM-1", nil); code != http.StatusNoContent {
		t.Fatalf("CONTROL: the DM's end: %d %v", code, out)
	}
}

// TestObjectLabelRead (SPL-7560): GET /v1/{topics,messages}/{id}/labels
// answers the labels a topic or a message carries, sorted, [] for none,
// to anyone who may read the object (HUM-7 holds no issues.edit and still
// reads); a topic or message the caller cannot read, an unknown id, an id
// that is no uuid and no member session are 404.
// RED CONTROL: answer an empty list in writeObjectLabels and the first
// DeepEqual fails.
func TestObjectLabelRead(t *testing.T) {
	e, tid := labelEnv(t)
	now := time.Now().UTC()
	task, bare := uuidV4(), uuidV4()
	msg := putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, now)
	bareMsg := putCard(t, e, tid, bare, "", "HUM-1", hub.WUIBox, 1, now)
	for _, c := range []struct{ kind, id string }{{"topics", task}, {"messages", msg}} {
		for _, l := range []string{"urgent", "bug"} {
			if code, out := call(t, e, tid, http.MethodPut, labelPath(c.kind, c.id, l), "HUM-1", nil); code != http.StatusNoContent {
				t.Fatalf("PUT %s %s: %d %v", c.kind, l, code, out)
			}
		}
	}
	for _, c := range []struct {
		kind, id, as string
		want         []any
	}{
		{"topics", task, "HUM-1", []any{"bug", "urgent"}},
		{"messages", msg, "HUM-1", []any{"bug", "urgent"}},
		{"topics", task, "HUM-7", []any{"bug", "urgent"}},
		{"messages", msg, "HUM-7", []any{"bug", "urgent"}},
		{"topics", bare, "HUM-1", []any{}},
		{"messages", bareMsg, "HUM-1", []any{}},
	} {
		code, out := call(t, e, tid, http.MethodGet, "/v1/"+c.kind+"/"+c.id+"/labels", c.as, nil)
		if code != http.StatusOK || !reflect.DeepEqual(out["labels"], c.want) {
			t.Errorf("GET %s %s as %s: %d %v, want 200 labels %v", c.kind, c.id, c.as, code, out, c.want)
		}
	}
	dm, dmMsg := uuidV4(), uuidV4()
	m := store.Message{TenantID: tid, MsgID: dmMsg, TaskID: dm, IsParent: 1, TS: now, FromBox: hub.WUIBox, FromID: "HUM-1",
		ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "a DM " + dmMsg, Files: []byte(`[]`), Msg: []byte(`{"v":1}`),
		Env: []byte(`{"id":"` + dmMsg + `"}`), ReceivedAt: now, ExpiresAt: now.Add(30 * 24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct{ kind, id, as string }{
		{"topics", dm, "HUM-2"}, {"messages", dmMsg, "HUM-9"}, {"topics", task, ""}, {"messages", msg, ""},
		{"topics", uuidV4(), "HUM-1"}, {"messages", uuidV4(), "HUM-1"}, {"topics", "not-a-uuid", "HUM-1"}, {"messages", "not-a-uuid", "HUM-1"},
	} {
		if code, out := call(t, e, tid, http.MethodGet, "/v1/"+c.kind+"/"+c.id+"/labels", c.as, nil); code != http.StatusNotFound {
			t.Errorf("GET %s %s as %q: %d %v, want 404", c.kind, c.id, c.as, code, out)
		}
	}
	// CONTROL: the DM's end reads it.
	if code, out := call(t, e, tid, http.MethodGet, "/v1/topics/"+dm+"/labels", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("CONTROL: the DM's end: %d %v", code, out)
	}
}
