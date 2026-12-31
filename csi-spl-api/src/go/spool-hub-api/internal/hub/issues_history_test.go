package hub_test

import (
	"context"
	"errors"
	"net/http"
	"reflect"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// rdb 0181 (owner HUM-10 t1 62e48cef): GET /v1/view/issues/{ref}/history is
// the issue's History tab, oldest first, the epic as a key; an unknown issue
// is 404.
func TestIssueHistoryView(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	for _, title := range []string{"Auth", "Billing"} {
		if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": title, "kind": "epic"}); code != http.StatusCreated {
			t.Fatalf("epic: %d %v", code, out)
		}
	}
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"epic": "SPL-1", "title": "Login breaks"}); code != http.StatusCreated {
		t.Fatalf("create: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-3", dev, map[string]any{"status": "blocked", "epic": "SPL-2"}); code != http.StatusOK {
		t.Fatalf("patch: %d %v", code, out)
	}
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/SPL-3/history", dev, nil)
	if code != http.StatusOK || out["key"] != "SPL-3" {
		t.Fatalf("history: %d %v", code, out)
	}
	evs, _ := out["events"].([]any)
	var got []string
	for _, x := range evs {
		ev := x.(map[string]any)
		l := ev["event"].(string)
		if f, _ := ev["field"].(string); f != "" {
			o, _ := ev["old"].(string)
			n, _ := ev["new"].(string)
			l += " " + f + " " + o + "->" + n
		}
		if ev["actor"] == "" || ev["at"] == "" {
			t.Fatalf("event without actor or time: %v", ev)
		}
		got = append(got, l)
	}
	if !sameKeys(got, "created", "changed status eval->blocked", "changed parent SPL-1->SPL-2") {
		t.Fatalf("events: %v", got)
	}
	if code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/SPL-99/history", dev, nil); code != http.StatusNotFound {
		t.Fatalf("unknown: %d %v", code, out)
	}
}

// historyComments is the msg ids of the comments, and of the comment edits
// (an id with "+"), in the history of issue key read by as; it fails the
// test unless the issue's own created event is still there.
func historyComments(t *testing.T, e *env, tid, key, as string) []string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/"+key+"/history", as, nil)
	if code != http.StatusOK {
		t.Fatalf("history as %s: %d %v", as, code, out)
	}
	evs, _ := out["events"].([]any)
	if len(evs) == 0 || evs[0].(map[string]any)["event"] != "created" {
		t.Fatalf("history as %s without its created event: %v", as, evs)
	}
	var got []string
	for _, x := range evs[1:] {
		ev := x.(map[string]any)
		switch id, _ := ev["msg_id"].(string); ev["event"] {
		case "commented":
			got = append(got, id)
		case "comment_edited":
			got = append(got, id+"+")
		}
	}
	return got
}

// putIn stores a comment from box from in channel ch of topic task, then an
// edit of it.
func putIn(t *testing.T, e *env, tid, task, ch, from string) string {
	t.Helper()
	id, at := uuidV4(), time.Now().UTC().Truncate(time.Microsecond).Add(time.Second)
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, Channel: ch, TS: at, FromBox: from, FromID: "CLE-01",
		ToBox: hub.WUIBox, ToID: "ALL-0", Kind: "note", Body: "made-up", Files: []byte(`[]`), Msg: []byte(`{"v":1,"body":"made-up"}`),
		Env: []byte(`{"id":"` + id + `"}`), ReceivedAt: at, ExpiresAt: at.Add(24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	if _, err := e.st.(store.MessageEdits).ApplyEdit(context.Background(), tid, id, store.Edit{Body: "made-up", Msg: m.Msg, Env: m.Env,
		EditedBy: "CLE-01", EditedAt: at.Add(time.Second)}); err != nil {
		t.Fatal(err)
	}
	return id
}

// SPL-10291 part 2: a comment in an issue's topic that touches a box locked
// to another member is absent from that issue's history for an admin of its
// channel, as from its comments; the lock's owner reads it.
// RED CONTROL: handleViewIssueHistory without HideBoxes -> the admin reads it.
func TestIssueHistoryLock(t *testing.T) {
	r := newViewRig(t)
	code, out := call(t, r.e, r.tid, http.MethodPost, "/v1/issues", r.owner, map[string]any{"title": "x"})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	i := issueOf(t, out)
	key, task := i["key"].(string), i["task_id"].(string)
	id := putIn(t, r.e, r.tid, task, "ops", "box-own")
	for as, want := range map[string][]string{r.owner: {id, id + "+"}, r.admin: nil} {
		if got := historyComments(t, r.e, r.tid, key, as); !reflect.DeepEqual(got, want) {
			t.Errorf("%s reads %v, want %v", as, got, want)
		}
	}
}

// SPL-10291 part 2 (specs/077): a comment a moderator hid, and its edit, are
// absent from the history for a visitor, present for the moderator.
// RED CONTROL: handleViewIssueHistory without HideMsgs -> the visitor reads it.
func TestIssueHistoryHidden(t *testing.T) {
	m := newModRig(t)
	code, out := call(t, m.e, m.demo, http.MethodPost, "/v1/issues", m.admin, map[string]any{"title": "x"})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	i := issueOf(t, out)
	key, task := i["key"].(string), i["task_id"].(string)
	id := putIn(t, m.e, m.demo, task, store.ChannelLobby, hub.WUIBox)
	if got := historyComments(t, m.e, m.demo, key, m.v[3]); !reflect.DeepEqual(got, []string{id, id + "+"}) {
		t.Fatalf("CONTROL: the visitor reads the shown comment: %v", got)
	}
	if code, _ := call(t, m.e, m.demo, http.MethodPut, "/v1/messages/"+id+"/hidden", m.admin, nil); code != http.StatusOK {
		t.Fatalf("hide: %d", code)
	}
	if got := historyComments(t, m.e, m.demo, key, m.v[3]); len(got) != 0 {
		t.Errorf("the visitor reads the hidden comment: %v", got)
	}
	if got := historyComments(t, m.e, m.demo, key, m.admin); !reflect.DeepEqual(got, []string{id, id + "+"}) {
		t.Errorf("the moderator's read: %v", got)
	}
}

// locksDown is a store whose box locks cannot be read.
type locksDown struct {
	store.Store
	store.Humans
	store.Issues
	store.IssueHistories
}

func (locksDown) LockedBoxes(context.Context, string) ([]string, error) {
	return nil, errors.New("down (test)")
}

// SPL-10291 part 2: a failed lookup of the box locks answers 500, never a
// history without the lock rule.
func TestIssueHistoryLocksDown(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "x"}); code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	down := rbacEnv(t, func(o *hub.Options) {
		o.Store = locksDown{e.st, e.st.(store.Humans), e.st.(store.Issues), e.st.(store.IssueHistories)}
	})
	if code, out := call(t, down, tid, http.MethodGet, "/v1/view/issues/SPL-1/history", dev, nil); code != http.StatusInternalServerError {
		t.Fatalf("history with the lock lookup down: %d %v", code, out)
	}
}
