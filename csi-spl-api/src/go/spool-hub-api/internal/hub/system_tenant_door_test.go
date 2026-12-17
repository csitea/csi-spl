package hub_test

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8295 (owner HUM-10 2026-12-17: "Open the system workspace for
// sign-ins, but ONLY people with the admin role, I MUST BE ABLE TO DIRECTLY
// MODIFY THE PROMPTS THERE"), on testkit Postgres (rdb 0398 clears the
// suspension of 0191): on the system host an operator-seated admin reads,
// creates and edits a repo doc in place; a developer seated there, and a
// member of another workspace, are 403. Another workspace still reads that
// doc through fs=repo and still cannot write it.
//
//	go test ./internal/hub -run SystemTenantAdminDoor -v

// sysMember seats a fresh human on the system tenant with role, as
// do_spl_tenant_member_add does (the only way in: no invite admits there).
func sysMember(t *testing.T, e *env, role string) string {
	t.Helper()
	b := make([]byte, 5)
	rand.Read(b) //nolint:errcheck
	hum, _, err := e.st.(store.MemberProvisioner).ProvisionMember(context.Background(), store.ProvisionInput{
		Tenant: store.SystemTenant, Email: hex.EncodeToString(b) + "@example.com",
		DisplayName: "FirstName LastName", Role: role}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return hum
}

func TestSystemTenantAdminDoor(t *testing.T) {
	e, tid, dev := docTreeEnv(t)
	sys := store.SystemTenant
	admin, sysDev := sysMember(t, e, rbac.Admin), sysMember(t, e, rbac.Developer)

	// The admin is in: the door, then a doc made and edited in place.
	mustCall(t, e, sys, http.MethodGet, "/v1/view/me", admin, nil, 200)
	d := mustCall(t, e, sys, http.MethodPost, docTreeAPI, admin, map[string]any{"title": "prompt " + tid}, 200)
	doc, rev := dtStr(d, "id"), dtNum(d, "rev")
	out := mustCall(t, e, sys, http.MethodPost, docTreeAPI+"/"+doc+"/items", admin,
		map[string]any{"rev": rev, "anchor": "", "where": "child", "title": "Steps", "body": "v1"}, 200)
	item := dtStr(out, "item")
	mustCall(t, e, sys, http.MethodPatch, docTreeAPI+"/"+doc+"/items/"+item, admin,
		map[string]any{"field": "body", "value": "v2 edited in the hub", "rev": 1}, 200)
	sub := mustCall(t, e, sys, http.MethodGet, docTreeAPI+"/"+doc+"/subtree", admin, nil, 200)
	if items := dtList(sub, "items"); len(items) != 1 || dtStr(items[0], "body") != "v2 edited in the hub" {
		t.Errorf("the edit did not persist: %v", sub["items"])
	}
	h, err := e.st.(*store.Postgres).DocHeadOf(context.Background(), sys, doc)
	if err != nil || h.Rev < 2 {
		t.Errorf("the system doc's head: %+v %v, want rev 2+ in tenant system", h, err)
	}

	// Everyone else is refused at the system door.
	for name, who := range map[string]string{"developer of system": sysDev, "developer of another workspace": dev} {
		if code, body := call(t, e, sys, http.MethodGet, "/v1/view/me", who, nil); code != http.StatusForbidden {
			t.Errorf("%s at the system door: %d %v, want 403", name, code, body)
		}
		if code, body := call(t, e, sys, http.MethodPost, docTreeAPI, who, map[string]any{"title": "planted"}); code != http.StatusForbidden {
			t.Errorf("%s creates in system: %d %v, want 403", name, code, body)
		}
	}

	// Another workspace still reads the doc (fs=repo) and still cannot write it.
	list := mustCall(t, e, tid, http.MethodGet, docTreeAPI+"?fs=repo", dev, nil, 200)
	if !strings.Contains(mapIDs(list), doc) {
		t.Errorf("fs=repo list of %s misses the admin's doc %s", tid, doc)
	}
	if code, body := call(t, e, tid, http.MethodPatch, docTreeAPI+"/"+doc+"/items/"+item+"?fs=repo", dev,
		map[string]any{"field": "body", "value": "planted", "rev": 2}); code != http.StatusForbidden || errOf(body) != "repo_docs_read_only" {
		t.Errorf("another workspace writes the system doc: %d %v, want 403 repo_docs_read_only", code, body)
	}
	// CONTROL: the workspace's own tree still takes its member's writes.
	mustCall(t, e, tid, http.MethodPost, docTreeAPI, dev, map[string]any{"title": "own"}, 200)
}
