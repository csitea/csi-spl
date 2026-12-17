package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// sysSockets is two admins of system on testkit Postgres, each with a
// browser socket: watcher (subscribed to the lobby when sub) is the one
// demoted, poster the one who keeps talking.
type sysSockets struct {
	e               *env
	admin, poster   string
	watcher, sender *websocket.Conn
}

func newSysSockets(t *testing.T, sub bool) *sysSockets {
	t.Helper()
	e, _, _ := docTreeEnv(t)
	sys := store.SystemTenant
	k := &sysSockets{e: e, admin: sysMember(t, e, rbac.Admin), poster: sysMember(t, e, rbac.Admin)}
	k.watcher = dialMember(t, e, sys, k.admin, k.admin)
	k.sender = dialMember(t, e, sys, k.poster, k.poster)
	conns := []*websocket.Conn{k.sender}
	if sub {
		conns = append(conns, k.watcher)
	}
	for _, c := range conns {
		wsjson.Write(context.Background(), c, map[string]string{"type": "subscribe", "task_id": "lobby"}) //nolint:errcheck
		readType(t, c, "subscribed")
	}
	return k
}

// post sends body to the lobby from the poster's socket and returns its msg_id.
func (k *sysSockets) post(t *testing.T, body string) string {
	t.Helper()
	id := newUUID(t)
	wsjson.Write(context.Background(), k.sender, map[string]any{"type": "send", //nolint:errcheck
		"msg_id": id, "task_id": "lobby", "kind": "chat", "body": body})
	if f := readType(t, k.sender, "ack"); f["type"] != "ack" {
		t.Fatalf("the post %q was refused: %v", body, f)
	}
	return id
}

// demoteByStore demotes the watcher through the hub's own store object.
func (k *sysSockets) demoteByStore(t *testing.T) {
	t.Helper()
	if err := k.e.st.(*store.Postgres).SetMemberRole(context.Background(), store.SystemTenant, k.admin, rbac.Developer, rbac.Admin); err != nil {
		t.Fatal(err)
	}
}

// demoteBySQL demotes the watcher the way do_spl_tenant_member_role does: a
// plain UPDATE on a connection of its own, which clears no hub cache.
func (k *sysSockets) demoteBySQL(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	conn, err := pgx.ConnectConfig(ctx, k.e.st.(*store.Postgres).Pool().Config().ConnConfig.Copy())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close(ctx) //nolint:errcheck
	tx, err := conn.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true)`, store.SystemTenant); err != nil {
		t.Fatal(err)
	}
	tag, err := tx.Exec(ctx, `UPDATE tenant_memberships SET role = $3 WHERE tenant_id = $1 AND human_id = $2`,
		store.SystemTenant, k.admin, rbac.Developer)
	if err != nil || tag.RowsAffected() != 1 {
		t.Fatalf("UPDATE: %v, %d rows", err, tag.RowsAffected())
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
}

// wantFenced reads the watcher until it closes: 1008 is the pass; a frame
// carrying secret, or of type banned, is the fail. 5 s is under the 15 s
// watch, so only the fan-out's own check can close it in time.
func (k *sysSockets) wantFenced(t *testing.T, banned, secret string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for {
		_, b, err := k.watcher.Read(ctx)
		if err != nil {
			if websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
				t.Fatalf("the demoted socket ended with %v, want a 1008 not_allowed close", err)
			}
			return
		}
		if strings.Contains(string(b), secret) || strings.Contains(string(b), `"type":"`+banned+`"`) {
			t.Fatalf("the demoted admin's socket received %s", b)
		}
	}
}

// SPL-8295 R7 W1, on testkit Postgres: an admin of system with a browser
// socket open is demoted to developer by the store. The next lobby message
// another admin posts never reaches that socket: the hub closes it 1008
// not_allowed. CONTROL: before the demotion the same socket receives the
// first message.
//
//	go test ./internal/hub -run SystemSocketDemoted -v
func TestSystemSocketDemoted(t *testing.T) {
	k := newSysSockets(t, true)
	k.post(t, "before the demotion")
	if f := readType(t, k.watcher, "message"); f["type"] != "message" {
		t.Fatalf("CONTROL: the admin's socket got %v, want the first message", f)
	}
	k.demoteByStore(t)
	k.post(t, "after the demotion")
	k.wantFenced(t, "message", "after the demotion")
}

// SPL-8295 R7 W1 (2nd review): the same, demoted by the operator's SQL on a
// connection of its own right after a warm post, so the hub's 5 s door cache
// still holds the admin seat. The seat check must read past it.
func TestSystemSocketDemotedBySQL(t *testing.T) {
	k := newSysSockets(t, true)
	k.post(t, "warm the door cache")
	if f := readType(t, k.watcher, "message"); f["type"] != "message" {
		t.Fatalf("CONTROL: the admin's socket got %v, want the first message", f)
	}
	k.demoteBySQL(t)
	k.post(t, "after the SQL demotion")
	k.wantFenced(t, "message", "after the SQL demotion")
}

// SPL-8295 R7 W2: a flow event carries the line's text. A demoted admin's
// socket that is not subscribed to the lobby is mentioned there: it gets no
// flow frame and is closed 1008.
func TestSystemFlowDemoted(t *testing.T) {
	k := newSysSockets(t, false)
	k.demoteByStore(t)
	k.post(t, "flow secret @"+k.admin)
	k.wantFenced(t, "flow", "flow secret")
}

// SPL-8295 R7 W2: a message_edited frame carries the new body. An edit after
// the demotion never reaches the demoted socket; it is closed 1008.
func TestSystemEditDemoted(t *testing.T) {
	k := newSysSockets(t, true)
	id := k.post(t, "before the edit")
	if f := readType(t, k.watcher, "message"); f["type"] != "message" {
		t.Fatalf("CONTROL: the admin's socket got %v, want the message", f)
	}
	k.demoteByStore(t)
	if code, out := call(t, k.e, store.SystemTenant, http.MethodPatch, "/v1/messages/"+id, k.poster,
		map[string]any{"body": "edit secret"}); code != http.StatusOK {
		t.Fatalf("edit: %d %v", code, out)
	}
	k.wantFenced(t, "message_edited", "edit secret")
}
