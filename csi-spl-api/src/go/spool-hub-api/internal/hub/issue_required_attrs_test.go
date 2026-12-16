package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8203, phase 1: the shared check at both create doors (browser and
// agent). A new issue whose description has no `Context / Why:` line with a
// value is refused 400 issue_attrs_required, the message naming the field;
// epics and subtasks pass; updates are not checked. The parser cases and the
// seam the other attribute lanes plug into: issue_required_attrs_internal_test.go.

// attrsDesc is a description with every required line of the hub, so an
// attribute lane that appends one to hub.IssueAttrLines keeps these green.
var attrsDesc = func() string {
	var b strings.Builder
	for _, n := range hub.IssueAttrLines {
		b.WriteString(n + ": the relay key is a year old.\n")
	}
	return b.String()
}()

func requireAttrs(o *hub.Options) { o.IssueAttrs = hub.IssueAttrsRequired }

func TestIssueAttrsRequiredBrowser(t *testing.T) {
	e := rbacEnv(t, requireAttrs)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)

	// An epic is the anchor itself: no attribute lines needed.
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Relay", "kind": "epic"})
	if code != http.StatusCreated || issueOf(t, out)["key"] != "SPL-1" {
		t.Fatalf("epic: %d %v", code, out)
	}
	// A bare issue: refused, the error names the field and how to write it.
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Rotate", "epic": "SPL-1"})
	msg, _ := out["detail"].(string)
	if code != http.StatusBadRequest || out["error"] != "issue_attrs_required" ||
		!strings.Contains(msg, "missing: Context / Why") || !strings.Contains(msg, "`Context / Why: <why this issue exists>`") {
		t.Fatalf("bare issue: %d %v, want 400 issue_attrs_required naming Context / Why", code, out)
	}
	// The line with no value: refused too.
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Rotate", "epic": "SPL-1", "description": "Context / Why: \n"})
	if code != http.StatusBadRequest || out["error"] != "issue_attrs_required" {
		t.Fatalf("empty value: %d %v", code, out)
	}
	// All present: created.
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Rotate", "epic": "SPL-1", "description": attrsDesc})
	if code != http.StatusCreated || issueOf(t, out)["key"] != "SPL-2" {
		t.Fatalf("complete issue: %d %v", code, out)
	}
	// A subtask (parent a level-2 issue) is exempt; parent naming an epic is not.
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "a step", "parent": "SPL-2"})
	if code != http.StatusCreated || issueOf(t, out)["level"] != float64(3) {
		t.Fatalf("subtask: %d %v", code, out)
	}
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "under the epic", "parent": "SPL-1"})
	if code != http.StatusBadRequest || out["error"] != "issue_attrs_required" {
		t.Fatalf("parent = epic, no lines: %d %v, want 400", code, out)
	}
	// An update of an existing issue is not checked.
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-2", dev, map[string]any{"description": "short"})
	if code != http.StatusOK {
		t.Fatalf("update: %d %v", code, out)
	}
}

// Control: with the rule optional the same bare issue is created.
func TestIssueAttrsOptionalBrowser(t *testing.T) {
	e := rbacEnv(t, func(o *hub.Options) { o.IssueAttrs = hub.IssueAttrsOptional })
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Rotate"}); code != http.StatusCreated {
		t.Fatalf("optional: %d %v", code, out)
	}
}

func TestIssueAttrsRequiredAgent(t *testing.T) {
	e := followEnv(t, requireAttrs)
	tid, _ := e.tenant()
	ctx := context.Background()
	a := e.box(tid, "box-a", "CLE-07")
	e.pin(tid, a)
	sa, err := a.c.Dial(ctx, wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(sa)
	do := func(issue string) (json.RawMessage, error) {
		return action.Issue(ctx, a.cfg, action.IssueArgs{Hub: a.c, Op: "create", As: "CLE-07",
			Issue: withDefaultDiscussion(tid, "create", json.RawMessage(issue))})
	}
	if _, err := do(`{"title":"Relay","kind":"epic"}`); err != nil {
		t.Fatal(err)
	}
	_, err = do(`{"title":"Rotate","epic":"SPL-1","description":"spec: ..."}`)
	var he *hubclient.HubError
	if !errors.As(err, &he) || he.Token != "issue_attrs_required" || !strings.Contains(err.Error(), "Context / Why") {
		t.Fatalf("agent bare issue: %v, want issue_attrs_required naming Context / Why", err)
	}
	raw, _ := json.Marshal(map[string]any{"title": "Rotate", "epic": "SPL-1", "description": attrsDesc})
	if out, err := do(string(raw)); err != nil || !strings.Contains(string(out), `"SPL-2"`) {
		t.Fatalf("agent complete issue: %v %s", err, out)
	}
}
