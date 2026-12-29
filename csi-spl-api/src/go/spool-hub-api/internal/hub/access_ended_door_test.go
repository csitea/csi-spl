package hub_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9978: once the access of a workspace admin has ended, a sign-in naming
// the workspace is refused, and the session of a sign-in naming none reads
// nothing of it. CONTROL: the same account reads all of it before the end.
func TestEndedAdminSessionReadsNothing(t *testing.T) {
	r := newDoorRig(t)
	tid, _ := r.e.tenant()
	seat(t, r.e, tid, rbac.Admin) // another admin: the last-admin guard holds the end otherwise
	now := time.Now()
	if err := r.e.st.(store.Humans).PutInvite(context.Background(), store.Invite{TenantID: tid, Email: "alice@example.com",
		Role: rbac.Admin, InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	paths := []string{"/v1/members", "/v1/view/topics", "/v1/view/channels", "/v1/view/roster", "/v1/tenant/agents/join-tokens"}
	read := func(want bool) {
		t.Helper()
		for _, p := range paths {
			if code, _, body := r.get(t, tid, p); (code == http.StatusOK) != want || !want && code != http.StatusUnauthorized {
				t.Errorf("%s: %d %.80s, want readable=%v", p, code, body, want)
			}
		}
	}
	if landed := r.signIn(t, tid); strings.Contains(landed, "auth_error") {
		t.Fatalf("CONTROL sign-in: %s", landed)
	}
	read(true)
	past := now.Add(-time.Minute)
	if err := r.e.st.(store.MemberAccess).SetMemberAccessUntil(context.Background(), tid, r.session(t).HumanID, &past); err != nil {
		t.Fatal(err)
	}
	read(false) // the session opened before the end
	if landed := r.signIn(t, tid); !strings.Contains(landed, "auth_error=not_allowed") {
		t.Fatalf("sign-in after the end landed on %s", landed)
	}
	if landed := r.signIn(t, ""); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in naming no workspace: %s", landed)
	}
	read(false)
}

// SPL-9978 W1: an act-as session reads and sends nothing once the access of
// the admin who opened it has ended, written in the past or reached by the
// clock. CONTROL: the clone of a maker whose end is still ahead reads and
// opens its socket. The memory store has no act-as.
func TestEndedAdminActAsSessionRefused(t *testing.T) {
	r := newDoorRig(t)
	if hub.NewActAs(r.e.st, 0, nil) == nil {
		t.Skip("act-as needs Postgres (SPOOL_TEST_PG_DSN)")
	}
	ctx := context.Background()
	tid, _ := r.e.tenant()
	seat(t, r.e, tid, rbac.Admin) // another admin: the last-admin guard holds the end otherwise
	target := seat(t, r.e, tid, rbac.Developer)
	now := time.Now()
	if err := r.e.st.(store.Humans).PutInvite(ctx, store.Invite{TenantID: tid, Email: "alice@example.com",
		Role: rbac.Admin, InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	if landed := r.signIn(t, tid); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in: %s", landed)
	}
	maker := r.session(t).HumanID
	end := func(until time.Time) {
		t.Helper()
		if err := r.e.st.(store.MemberAccess).SetMemberAccessUntil(ctx, tid, maker, &until); err != nil {
			t.Fatal(err)
		}
	}
	end(now.Add(time.Hour))
	raw, _ := json.Marshal(map[string]string{"human_id": target})
	req, _ := http.NewRequest(http.MethodPost, "http://"+loginHost+"/api/v1/auth/act-as", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Origin", wuiOrigin)
	if resp, err := r.browser.Do(req); err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("act-as: %v %v", err, resp)
	} else {
		resp.Body.Close()
	}
	works := func(want bool) {
		t.Helper()
		for _, p := range []string{"/v1/view/me", "/v1/view/topics", "/v1/view/channels", "/v1/view/roster"} {
			if code, _, body := r.get(t, tid, p); (code == http.StatusOK) != want {
				t.Errorf("clone GET %s: %d %.80s, want readable=%v", p, code, body, want)
			}
		}
		c, _, err := websocket.Dial(ctx, "ws://"+tid+domain+"/v1/wui/ws", &websocket.DialOptions{HTTPClient: r.browser})
		if (err == nil) != want {
			t.Errorf("clone socket: %v, want open=%v", err, want)
		}
		if c != nil {
			c.CloseNow() //nolint:errcheck
		}
	}
	works(true)                                  // CONTROL: the maker's end is an hour ahead
	end(time.Now().Add(1500 * time.Millisecond)) // the write clears the door cache, the clock then ends it
	time.Sleep(2 * time.Second)
	works(false)
	end(now.Add(-time.Minute)) // an end written in the past
	works(false)
}
