package hub_test

import (
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// spec 115 section 13 (SPL-7253): Workspace settings -> Vendor split -> Code
// reviews on GET / PATCH /v1/agent-split.
//   - a fresh workspace reads today's rule: code_review agy 100 / claude,
//     review_policy {same_vendor_fallback false, exception_hours 24}, unset;
//   - saving the section unchanged (the defaults sent back) answers the same
//     values: nothing changes but set / updated_by;
//   - the owner's numbers (msg 01c4012c: agy 70, grok 30, backup claude,
//     fallback on) store in one PATCH with the policy;
//   - review_policy alone (no kinds) is a valid PATCH; null resets it;
//   - CONTROL: mistral in code_review (a share or the backup) is 400
//     bad_split naming the rule, and a bad review_policy (hours 0 or 169, a
//     field missing or unknown) is 400 with neither the kinds nor the policy
//     beside it written.
func TestAgentSplitCodeReviews(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	policy := func(body map[string]any) map[string]any {
		t.Helper()
		p, ok := body["review_policy"].(map[string]any)
		if !ok {
			t.Fatalf("no review_policy: %v", body)
		}
		return p
	}
	wantPolicy := func(p map[string]any, fallback bool, hours float64, set bool) {
		t.Helper()
		if p["same_vendor_fallback"] != fallback || p["exception_hours"] != hours || p["set"] != set {
			t.Fatalf("review_policy %v, want fallback %v hours %v set %v", p, fallback, hours, set)
		}
	}
	today := map[string]float64{"agy": 100}

	code, body := call(t, e, tid, http.MethodGet, "/v1/agent-split", admin, nil)
	if code != 200 {
		t.Fatalf("fresh: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", false, today)
	wantPolicy(policy(body), false, 24, false)

	// Save unchanged: the defaults sent back read the same values.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds":         map[string]any{"code_review": map[string]any{"weights": map[string]int{"agy": 100}, "backup": "claude"}},
		"review_policy": map[string]any{"same_vendor_fallback": false, "exception_hours": 24},
	})
	if code != 200 {
		t.Fatalf("save unchanged: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", true, today)
	wantPolicy(policy(body), false, 24, true)

	// The owner's numbers and the fallback, one PATCH.
	owner := map[string]float64{"agy": 70, "grok": 30}
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds":         map[string]any{"code_review": map[string]any{"weights": map[string]int{"agy": 70, "grok": 30}, "backup": "claude"}},
		"review_policy": map[string]any{"same_vendor_fallback": true, "exception_hours": 24},
	})
	if code != 200 {
		t.Fatalf("owner's numbers: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", true, owner)
	wantPolicy(policy(body), true, 24, true)
	if p := policy(body); p["updated_by"] == "" || p["updated_at"] == nil {
		t.Fatalf("no writer: %v", p)
	}

	// review_policy alone.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"review_policy": map[string]any{"same_vendor_fallback": true, "exception_hours": 48},
	})
	if code != 200 {
		t.Fatalf("policy alone: %d %v", code, body)
	}
	wantPolicy(policy(body), true, 48, true)
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", true, owner)

	// CONTROL: refused, nothing written.
	for name, c := range map[string]struct {
		patch map[string]any
		want  string
	}{
		"mistral share":  {map[string]any{"kinds": map[string]any{"code_review": map[string]any{"weights": map[string]int{"agy": 90, "mistral": 10}, "backup": "claude"}}}, "mistral sits on no review"},
		"mistral backup": {map[string]any{"kinds": map[string]any{"code_review": map[string]any{"weights": map[string]int{"agy": 100}, "backup": "mistral"}}}, "mistral sits on no review"},
		"hours 0 beside a good kind": {map[string]any{
			"kinds":         map[string]any{"code_review": map[string]any{"weights": map[string]int{"agy": 100}, "backup": "claude"}},
			"review_policy": map[string]any{"same_vendor_fallback": false, "exception_hours": 0}}, "1..168"},
		"hours 169":     {map[string]any{"review_policy": map[string]any{"same_vendor_fallback": false, "exception_hours": 169}}, "1..168"},
		"field missing": {map[string]any{"review_policy": map[string]any{"exception_hours": 24}}, "review_policy is"},
		"unknown field": {map[string]any{"review_policy": map[string]any{"same_vendor_fallback": false, "exception_hours": 24, "barred": []string{"mistral"}}}, "review_policy is"},
		"neither":       {map[string]any{}, "at least one"},
	} {
		code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, c.patch)
		msg, _ := body["detail"].(string)
		if code != http.StatusBadRequest || body["error"] != "bad_split" || !strings.Contains(msg, c.want) {
			t.Errorf("CONTROL %s: %d %v, want 400 bad_split %q", name, code, body, c.want)
		}
	}
	code, body = call(t, e, tid, http.MethodGet, "/v1/agent-split", admin, nil)
	if code != 200 {
		t.Fatalf("reread: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", true, owner)
	wantPolicy(policy(body), true, 48, true)

	// null resets both to today's rule.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{"code_review": nil}, "review_policy": nil,
	})
	if code != 200 {
		t.Fatalf("reset: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["code_review"], "agy", "claude", false, today)
	wantPolicy(policy(body), false, 24, false)
}
