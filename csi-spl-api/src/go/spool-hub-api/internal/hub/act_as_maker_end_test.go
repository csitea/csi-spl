package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9978: a biz_owner acts as an admin. That session may not act as anyone
// (no chain, no fresh hour). Once the owner's access has ended, the session
// reads nothing, opens no socket, and its socket opened before the end sends
// nothing. CONTROL: the same reads, socket and send while the owner is live.
func TestActAsEndsWithMaker(t *testing.T) {
	r := newDoorRig(t)
	if hub.NewActAs(r.e.st, 0, nil) == nil {
		t.Skip("act-as needs Postgres (SPOOL_TEST_PG_DSN)")
	}
	ctx, now := context.Background(), time.Now()
	tid, _ := r.e.tenant()
	seat(t, r.e, tid, rbac.BizOwner) // the last-owner guard holds the end otherwise
	admin, dev := seat(t, r.e, tid, rbac.Admin), seat(t, r.e, tid, rbac.Developer)
	if err := r.e.st.(store.Humans).PutInvite(ctx, store.Invite{TenantID: tid, Email: "alice@example.com",
		Role: rbac.BizOwner, InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	if landed := r.signIn(t, tid); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in: %s", landed)
	}
	maker := r.session(t).HumanID
	actAs := func(target string) (int, string) {
		return r.req(t, http.MethodPost, "login", "/api/v1/auth/act-as", http.Header{"Content-Type": {"application/json"}},
			strings.NewReader(`{"human_id":"`+target+`"}`))
	}
	if code, body := actAs(admin); code != http.StatusOK {
		t.Fatalf("act-as the admin: %d %s", code, body)
	}
	if code, body := actAs(dev); code != http.StatusForbidden || !strings.Contains(body, "members.impersonate") {
		t.Fatalf("the act-as session acted as the developer: %d %s", code, body)
	}
	dial := func() (*websocket.Conn, error) {
		c, _, err := websocket.Dial(ctx, "ws://"+tid+domain+"/v1/wui/ws", &websocket.DialOptions{HTTPClient: r.browser})
		return c, err
	}
	c, err := dial()
	if err != nil {
		t.Fatalf("clone socket: %v", err)
	}
	defer c.CloseNow()                                       //nolint:errcheck
	wsjson.Write(ctx, c, map[string]string{"type": "hello"}) //nolint:errcheck
	(&wuiClient{t: t, c: c}).read("welcome")
	works := func(want bool) {
		t.Helper()
		for _, p := range []string{"/v1/view/me", "/v1/view/topics", "/v1/view/channels", "/v1/view/roster"} {
			if code, _, body := r.get(t, tid, p); (code == http.StatusOK) != want {
				t.Errorf("clone GET %s: %d %.80s, want readable=%v", p, code, body, want)
			}
		}
		if c2, err := dial(); (err == nil) != want {
			t.Errorf("clone socket: %v, want open=%v", err, want)
		} else if c2 != nil {
			c2.CloseNow() //nolint:errcheck
		}
		wsjson.Write(ctx, c, map[string]any{"type": "send", "task_id": "lobby", "body": "x"}) //nolint:errcheck
		for f := (wuiFrame{}); f.Type != "ack" && f.Type != "error"; {
			rctx, cancel := context.WithTimeout(ctx, 5*time.Second)
			if err := wsjson.Read(rctx, c, &f); err != nil {
				t.Fatalf("open socket send: %v", err)
			}
			cancel()
			if f.Type == "error" && want || f.Type == "ack" && !want {
				t.Errorf("open socket send: %s %s, want sent=%v", f.Type, f.Error, want)
			}
		}
	}
	works(true)
	past := time.Now().Add(-time.Minute)
	if err := r.e.st.(store.MemberAccess).SetMemberAccessUntil(ctx, tid, maker, &past); err != nil {
		t.Fatal(err)
	}
	works(false)
}
