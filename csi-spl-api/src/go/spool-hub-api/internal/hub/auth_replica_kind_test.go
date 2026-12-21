package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-8611 (spec 058 auth-replicator.md section 6, "Hub after that change"):
// the hub takes any kind token of ^[a-z][a-z0-9-]{0,15}$. A grok copy goes
// publish -> fetch beside the claude one, and GET lists the kinds the store
// holds, claude first. CONTROL: a malformed kind is refused (the box check).
func TestAuthReplicaKindGrok(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	rep, _ := arBox(t, e, tid, "far-box")
	for _, c := range []struct{ box, role string }{{"home-box", "source"}, {"far-box", "replica"}} {
		if code, b := arTrust(t, e, tid, biz, c.box, c.role); code != http.StatusNoContent {
			t.Fatalf("trust %s = %d %v", c.box, code, b)
		}
	}
	ctx := context.Background()
	for _, kind := range []string{"grok", "claude"} {
		a := arArgs(src, arSignin(t))
		a.Kind = kind
		if res, err := action.AuthReplicaPublish(ctx, src.cfg, a); err != nil || res.State != "published" {
			t.Fatalf("publish %s = %+v %v", kind, res, err)
		}
	}
	d := filepath.Join(t.TempDir(), "in")
	os.Mkdir(d, 0o700) //nolint:errcheck
	a := arArgs(rep, d)
	a.Kind = "grok"
	if _, err := action.AuthReplicaFetch(ctx, rep.cfg, a); err != nil {
		t.Fatalf("fetch grok: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(d, ".claude", ".credentials.json")); err != nil || !strings.Contains(string(got), arSecret) {
		t.Fatalf("the fetched grok copy is not the published one: %v", err)
	}
	code, view := call(t, e, tid, http.MethodGet, "/v1/auth-replica", biz, nil)
	raw, _ := json.Marshal(view)
	if code != http.StatusOK || !strings.Contains(string(raw), `"kinds":["claude","grok"]`) {
		t.Fatalf("GET = %d %s, want kinds claude then grok", code, raw)
	}
	a.Kind = "Other!"
	if _, err := action.AuthReplicaFetch(ctx, rep.cfg, a); err == nil {
		t.Error("a malformed kind was fetched")
	}
}
