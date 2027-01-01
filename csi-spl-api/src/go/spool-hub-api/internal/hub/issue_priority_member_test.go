package hub_test

import (
	"net/http"
	"strings"
	"testing"
)

// SPL-10195 part 6: the agents' issue list tells, per issue, whether a member
// changed its priority (priority_by_member, true or false); the browser list
// leaves it out. RED CONTROL: drop markPriorityByMember from agentListIssues
// and the agent rows carry no field.
func TestIssueListPriorityByMember(t *testing.T) {
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		for _, title := range []string{"person", "agent"} {
			if _, tok := do("create", "", obj{"title": title}); tok != "" {
				t.Fatalf("create %s: %s", title, tok)
			}
		}
		if st, out := call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-1", "HUM-1", obj{"priority": 4}); st != http.StatusOK {
			t.Fatalf("a member's priority: %d %v", st, out)
		}
		if _, tok := do("update", "SPL-2", obj{"priority": 4}); tok != "" {
			t.Fatalf("the door's priority: %s", tok)
		}
		out, _ := do("list", "", nil)
		rows, _ := out["issues"].([]any)
		got := map[string]any{}
		for _, r := range rows {
			got[r.(obj)["key"].(string)] = r.(obj)["priority_by_member"]
		}
		want := map[string]any{"SPL-1": true, "SPL-2": false}
		if !strings.HasSuffix(t.Name(), "/agent") {
			want = map[string]any{"SPL-1": nil, "SPL-2": nil}
		}
		for k, v := range want {
			if got[k] != v {
				t.Errorf("%s priority_by_member = %v, want %v (rows %v)", k, got[k], v, got)
			}
		}
	})
}
