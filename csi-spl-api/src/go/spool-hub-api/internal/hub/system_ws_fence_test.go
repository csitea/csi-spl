package hub_test

import (
	"context"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8295 R7 W1, on testkit Postgres: an admin of system with a browser
// socket open is demoted to developer by the store (as an operator's shell
// action does, no hub route involved). The next lobby message another admin
// posts never reaches that socket: the hub closes it 1008 not_allowed.
// CONTROL: before the demotion the same socket receives the first message.
//
//	go test ./internal/hub -run SystemSocketDemoted -v
func TestSystemSocketDemoted(t *testing.T) {
	e, _, _ := docTreeEnv(t)
	sys := store.SystemTenant
	admin, poster := sysMember(t, e, rbac.Admin), sysMember(t, e, rbac.Admin)

	watcher := dialMember(t, e, sys, admin, admin)
	sender := dialMember(t, e, sys, poster, poster)
	for _, c := range []*websocket.Conn{watcher, sender} {
		wsjson.Write(context.Background(), c, map[string]string{"type": "subscribe", "task_id": "lobby"}) //nolint:errcheck
		readType(t, c, "subscribed")
	}
	post := func(body string) {
		wsjson.Write(context.Background(), sender, map[string]any{"type": "send", //nolint:errcheck
			"msg_id": newUUID(t), "task_id": "lobby", "kind": "chat", "body": body})
		if f := readType(t, sender, "ack"); f["type"] != "ack" {
			t.Fatalf("the post %q was refused: %v", body, f)
		}
	}

	post("before the demotion")
	if f := readType(t, watcher, "message"); f["type"] != "message" {
		t.Fatalf("CONTROL: the admin's socket got %v, want the first message", f)
	}

	if err := e.st.(*store.Postgres).SetMemberRole(context.Background(), sys, admin, rbac.Developer, rbac.Admin); err != nil {
		t.Fatal(err)
	}
	post("after the demotion")

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for {
		var f map[string]any
		err := wsjson.Read(ctx, watcher, &f)
		if err != nil {
			if websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
				t.Fatalf("the demoted socket ended with %v, want a 1008 not_allowed close", err)
			}
			return
		}
		if f["type"] == "message" {
			t.Fatalf("the demoted admin's socket received a system message: %v", f)
		}
	}
}
