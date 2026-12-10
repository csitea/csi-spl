package hub_test

import (
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// spec 115 HUB-1: GET / PATCH /v1/agent-split, the vendor split per task kind.
//   - a fresh workspace reads the spec 115 section 2 table, every kind unset;
//   - a fixture PATCH updates the row (weights, backup, main, set, by) and a
//     re-read shows it; null resets the kind to the default;
//   - agy codes: a PATCH with agy in a coding kind (agy 20, agy the backup)
//     is stored;
//   - agy takes secret-class work (owner HUM-10, t1 bc110159, msgs
//     6bc5e849, b846aec4, SPL-7604): agy the backup of secret and of
//     orchestration, and agy 10 in each, is stored (red while
//     store.splitSecretVendors lacks agy; rdb 0366 widens the Postgres CHECK);
//   - CONTROL: a PATCH with qwen > 0 (or qwen the backup) in secret or
//     orchestration is refused 400 bad_split naming the data rule, and
//     nothing is written, not even a good kind beside it (add qwen to
//     store.splitSecretVendors and this goes red; rdb 0366's
//     tenant_agent_split_kind_secret_vendors refuses it on Postgres);
//   - the other section 2 rules are refused the same way;
//   - a member without tenant.settings is 403;
//   - reporting (spec 177 B1, rdb 0344): reporting reads agy 100 /
//     claude unset and a PATCH with mistral and codex in it is stored.
//   - code_review (spec 115 section 13, rdb 0352): nine kinds; code_review
//     reads agy 100 / claude unset (today's rule); the rest of Code reviews
//     is agent_split_review_test.go.

func splitKinds(t *testing.T, body map[string]any) map[string]map[string]any {
	t.Helper()
	list, ok := body["kinds"].([]any)
	if !ok || len(list) != 9 {
		t.Fatalf("kinds: %v", body["kinds"])
	}
	out := map[string]map[string]any{}
	for _, k := range list {
		m := k.(map[string]any)
		out[m["kind"].(string)] = m
	}
	return out
}

func assertKind(t *testing.T, k map[string]any, main, backup string, set bool, w map[string]float64) {
	t.Helper()
	if k["main"] != main || k["backup"] != backup || k["set"] != set {
		t.Fatalf("kind %v: main %v backup %v set %v, want %s %s %v", k["kind"], k["main"], k["backup"], k["set"], main, backup, set)
	}
	got := k["weights"].(map[string]any)
	if len(got) != 6 {
		t.Fatalf("kind %v: %d vendors, want 6 (codex: SPL-5454): %v", k["kind"], len(got), got)
	}
	for v, n := range got {
		if n != w[v] {
			t.Fatalf("kind %v: %s=%v, want %v (%v)", k["kind"], v, n, w[v], got)
		}
	}
}

func TestAgentSplitKinds(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)

	code, body := call(t, e, tid, http.MethodGet, "/v1/agent-split", admin, nil)
	if code != 200 {
		t.Fatalf("fresh: %d %v", code, body)
	}
	ks := splitKinds(t, body)
	assertKind(t, ks["specs_and_docs"], "agy", "claude", false, map[string]float64{"agy": 80, "mistral": 15, "claude": 5})
	assertKind(t, ks["tests"], "claude", "agy", false, map[string]float64{"claude": 70, "agy": 15, "codex": 15})
	assertKind(t, ks["simple_coding"], "claude", "agy", false, map[string]float64{"claude": 44, "agy": 41, "codex": 15})
	assertKind(t, ks["complex_coding"], "claude", "agy", false, map[string]float64{"claude": 90, "agy": 10})
	assertKind(t, ks["i18n"], "agy", "claude", false, map[string]float64{"agy": 100})
	assertKind(t, ks["secret"], "claude", "grok", false, map[string]float64{"claude": 100})
	assertKind(t, ks["orchestration"], "claude", "grok", false, map[string]float64{"claude": 100})
	assertKind(t, ks["reporting"], "agy", "claude", false, map[string]float64{"agy": 100})
	assertKind(t, ks["code_review"], "agy", "claude", false, map[string]float64{"agy": 100})
	if v, _ := body["vendors"].([]any); len(v) != 6 {
		t.Fatalf("vendors: %v", body["vendors"])
	}

	// The fixture PATCH: simple_coding to mistral 60 / claude 30 / grok 10.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{"simple_coding": map[string]any{
			"weights": map[string]int{"mistral": 60, "claude": 30, "grok": 10}, "backup": "claude"}},
	})
	if code != 200 {
		t.Fatalf("patch: %d %v", code, body)
	}
	ks = splitKinds(t, body)
	assertKind(t, ks["simple_coding"], "mistral", "claude", true, map[string]float64{"mistral": 60, "claude": 30, "grok": 10})
	if ks["simple_coding"]["updated_by"] == "" || ks["simple_coding"]["updated_at"] == nil {
		t.Fatalf("patch: no updated_by / updated_at: %v", ks["simple_coding"])
	}
	assertKind(t, ks["tests"], "claude", "agy", false, map[string]float64{"claude": 70, "agy": 15, "codex": 15})

	// reporting is no secret-class kind: mistral and codex take a share.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{"reporting": map[string]any{
			"weights": map[string]int{"agy": 60, "mistral": 25, "codex": 15}, "backup": "claude"}},
	})
	if code != 200 {
		t.Fatalf("patch reporting: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["reporting"], "agy", "claude", true, map[string]float64{"agy": 60, "mistral": 25, "codex": 15})

	// grok takes secret-class work: secret and orchestration (the data rule).
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{
			"secret":        map[string]any{"weights": map[string]int{"grok": 60, "claude": 40}, "backup": "mistral"},
			"orchestration": map[string]any{"weights": map[string]int{"claude": 50, "grok": 30, "mistral": 20}, "backup": "grok"},
		},
	})
	if code != 200 {
		t.Fatalf("patch grok secret: %d %v", code, body)
	}
	ks = splitKinds(t, body)
	assertKind(t, ks["secret"], "grok", "mistral", true, map[string]float64{"grok": 60, "claude": 40})
	assertKind(t, ks["orchestration"], "claude", "grok", true, map[string]float64{"claude": 50, "grok": 30, "mistral": 20})
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": map[string]any{"secret": nil, "orchestration": nil}})
	if code != 200 {
		t.Fatalf("reset secret: %d %v", code, body)
	}
	code, body = call(t, e, tid, http.MethodGet, "/v1/agent-split", admin, nil)
	if code != 200 {
		t.Fatalf("reread: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["simple_coding"], "mistral", "claude", true, map[string]float64{"mistral": 60, "claude": 30, "grok": 10})

	// agy codes: agy in a coding kind, as weight and as backup, is stored.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{"complex_coding": map[string]any{
			"weights": map[string]int{"claude": 80, "agy": 20}, "backup": "agy"}},
	})
	if code != 200 {
		t.Fatalf("patch agy complex_coding: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["complex_coding"], "claude", "agy", true, map[string]float64{"claude": 80, "agy": 20})
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": map[string]any{"complex_coding": nil}})
	if code != 200 {
		t.Fatalf("reset complex_coding: %d %v", code, body)
	}

	// agy takes secret-class work, as a weight and as the backup (owner msgs
	// 6bc5e849, b846aec4).
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": map[string]any{
		"secret":        map[string]any{"weights": map[string]int{"claude": 90, "agy": 10}, "backup": "agy"},
		"orchestration": map[string]any{"weights": map[string]int{"claude": 100}, "backup": "agy"},
	}})
	if code != 200 {
		t.Fatalf("patch agy secret: %d %v", code, body)
	}
	ks = splitKinds(t, body)
	assertKind(t, ks["secret"], "claude", "agy", true, map[string]float64{"claude": 90, "agy": 10})
	assertKind(t, ks["orchestration"], "claude", "agy", true, map[string]float64{"claude": 100})
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": map[string]any{"secret": nil, "orchestration": nil}})
	if code != 200 {
		t.Fatalf("reset agy secret: %d %v", code, body)
	}

	// CONTROL: qwen in a secret-class kind is refused and nothing is written,
	// not even the good kind beside it.
	for name, kinds := range map[string]map[string]any{
		"secret qwen 10":        {"secret": map[string]any{"weights": map[string]int{"claude": 90, "qwen": 10}, "backup": "grok"}},
		"orchestration qwen 10": {"orchestration": map[string]any{"weights": map[string]int{"claude": 90, "qwen": 10}, "backup": "agy"}},
		"mixed": {
			"i18n":          map[string]any{"weights": map[string]int{"agy": 90, "claude": 10}, "backup": "claude"},
			"orchestration": map[string]any{"weights": map[string]int{"claude": 60, "qwen": 40}, "backup": "grok"},
		},
	} {
		code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": kinds})
		msg, _ := body["detail"].(string)
		if code != http.StatusBadRequest || body["error"] != "bad_split" || !strings.Contains(msg, "only claude, grok, mistral and agy") {
			t.Errorf("CONTROL %s: %d %v, want 400 bad_split naming the data rule", name, code, body)
		}
	}
	code, body = call(t, e, tid, http.MethodGet, "/v1/agent-split", admin, nil)
	if code != 200 {
		t.Fatalf("reread: %d %v", code, body)
	}
	ks = splitKinds(t, body)
	assertKind(t, ks["simple_coding"], "mistral", "claude", true, map[string]float64{"mistral": 60, "claude": 30, "grok": 10})
	assertKind(t, ks["i18n"], "agy", "claude", false, map[string]float64{"agy": 100})

	// The other section 2 rules.
	for name, c := range map[string]struct {
		kinds any
		want  string
	}{
		"sum 99":         {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 70, "mistral": 29}, "backup": "mistral"}}, "sum to 99"},
		"tie":            {map[string]any{"complex_coding": map[string]any{"weights": map[string]int{"claude": 50, "mistral": 50}, "backup": "mistral"}}, "tie"},
		"backup is main": {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 70, "mistral": 30}, "backup": "claude"}}, "the backup is the main"},
		"no backup":      {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 70, "mistral": 30}}}, "backup"},
		"secret codex":   {map[string]any{"secret": map[string]any{"weights": map[string]int{"claude": 90, "codex": 10}, "backup": "mistral"}}, "only claude, grok, mistral and agy"},
		"secret qwen":    {map[string]any{"secret": map[string]any{"weights": map[string]int{"claude": 90, "qwen": 10}, "backup": "mistral"}}, "only claude, grok, mistral and agy"},
		"secret backup":  {map[string]any{"secret": map[string]any{"weights": map[string]int{"claude": 100}, "backup": "qwen"}}, "claude, grok, mistral or agy"},
		"orch codex":     {map[string]any{"orchestration": map[string]any{"weights": map[string]int{"claude": 90, "codex": 10}, "backup": "grok"}}, "orchestration: only claude, grok, mistral and agy"},
		"orch backup":    {map[string]any{"orchestration": map[string]any{"weights": map[string]int{"claude": 100}, "backup": "qwen"}}, "claude, grok, mistral or agy"},
		"alias kind":     {map[string]any{"hard": map[string]any{"weights": map[string]int{"claude": 100}, "backup": "mistral"}}, "not one of"},
		"bad vendor":     {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 70, "opus": 30}, "backup": "mistral"}}, "not one of"},
		"range":          {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 101, "mistral": -1}, "backup": "mistral"}}, "0..100"},
		"float":          {map[string]any{"tests": map[string]any{"weights": map[string]any{"claude": 70.5, "mistral": 29.5}, "backup": "mistral"}}, "whole number"},
		"extra field":    {map[string]any{"tests": map[string]any{"weights": map[string]int{"claude": 70, "mistral": 30}, "backup": "mistral", "main": "claude"}}, "whole number"},
		"empty":          {map[string]any{}, "at least one"},
	} {
		code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": c.kinds})
		msg, _ := body["detail"].(string)
		if code != http.StatusBadRequest || body["error"] != "bad_split" || !strings.Contains(msg, c.want) {
			t.Errorf("%s: %d %v, want 400 bad_split %q", name, code, body, c.want)
		}
	}

	// null resets the kind to the default.
	code, body = call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{"kinds": map[string]any{"simple_coding": nil}})
	if code != 200 {
		t.Fatalf("reset: %d %v", code, body)
	}
	assertKind(t, splitKinds(t, body)["simple_coding"], "claude", "agy", false, map[string]float64{"claude": 44, "agy": 41, "codex": 15})

	// tenant.settings only.
	dev := seat(t, e, tid, rbac.Developer)
	for _, m := range []string{http.MethodGet, http.MethodPatch} {
		code, body = call(t, e, tid, m, "/v1/agent-split", dev, map[string]any{"kinds": map[string]any{"tests": nil}})
		if code != http.StatusForbidden || body["permission"] != rbac.TenantSettings {
			t.Fatalf("CONTROL: developer %s = %d %v, want 403", m, code, body)
		}
	}
}
