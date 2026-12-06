package auth

import (
	"encoding/json"
	"testing"
)

// SPL-7385 (owner t1 4aebdaf5, poll 325d9800 answer A): the left panel list
// tab is one of channels, tags, recent; null clears it; anything else is refused.
func TestParseListTab(t *testing.T) {
	for _, tab := range ListTabs {
		v, has, code, _ := parseListTab(json.RawMessage(`"` + tab + `"`))
		if v == nil || *v != tab || !has || code != "" {
			t.Errorf("%s: %v %v %q", tab, v, has, code)
		}
	}
	if v, has, code, _ := parseListTab(json.RawMessage(`null`)); v != nil || !has || code != "" {
		t.Fatalf("null clears: %v %v %q", v, has, code)
	}
	if _, has, _, _ := parseListTab(nil); has {
		t.Fatal("absent must not be has")
	}
	for _, bad := range []string{`"discussions"`, `"dm"`, `"Recent"`, `""`, `"flow"`, `1`, `true`, `[]`, `{}`} {
		if v, has, code, detail := parseListTab(json.RawMessage(bad)); code != "unsupported_list_tab" || !has || v != nil || detail != listTabHint {
			t.Errorf("%s: %v %v %q %q, want refused", bad, v, has, code, detail)
		}
	}
}

// The whole PUT body: list_tab alone is a body, it reaches the per-tenant
// patch, and a null clears it there.
func TestPreferencesListTab(t *testing.T) {
	var req preferencesReq
	if err := json.Unmarshal([]byte(`{"list_tab":"recent"}`), &req); err != nil {
		t.Fatal(err)
	}
	p, code, detail := parsePreferences(req)
	if code != "" {
		t.Fatalf("recent: %q %q", code, detail)
	}
	if got := p.membershipPatch()["list_tab"]; got != "recent" {
		t.Fatalf("patch: %#v", got)
	}
	req = preferencesReq{}
	if err := json.Unmarshal([]byte(`{"list_tab":null}`), &req); err != nil {
		t.Fatal(err)
	}
	if p, code, _ = parsePreferences(req); code != "" {
		t.Fatalf("null: %q", code)
	}
	if got, ok := p.membershipPatch()["list_tab"]; !ok || got != nil {
		t.Fatalf("null patch: %#v %v", got, ok)
	}
	if got := (HumanSettings{}).Overlay(MembershipSettings{ListTab: p.listTab}).ListTab; got != nil {
		t.Fatalf("overlay of null: %v", *got)
	}
	tags := "tags"
	if got := (HumanSettings{}).Overlay(MembershipSettings{ListTab: &tags}).ListTab; got == nil || *got != "tags" {
		t.Fatalf("overlay tags: %v", got)
	}
}
