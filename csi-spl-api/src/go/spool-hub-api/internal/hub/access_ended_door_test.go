package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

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
