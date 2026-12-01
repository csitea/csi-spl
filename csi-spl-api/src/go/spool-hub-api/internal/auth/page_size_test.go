package auth

import (
	"encoding/json"
	"testing"
)

// SPL-6933 (owner t1 07de163f msg 31c9bdc6): the page size is any whole
// number from 1 to 999, null = the default 30; everything else is refused.
func TestParsePageSize(t *testing.T) {
	for in, want := range map[string]int{`1`: 1, `5`: 5, `30`: 30, `999`: 999, ` 42 `: 42} {
		v, has, code, _ := parsePageSize(json.RawMessage(in))
		if v == nil || *v != want || !has || code != "" {
			t.Errorf("%s: %v %v %q, want %d", in, v, has, code, want)
		}
	}
	if v, has, code, _ := parsePageSize(json.RawMessage(`null`)); v != nil || !has || code != "" {
		t.Fatalf("null clears: %v %v %q", v, has, code)
	}
	if _, has, _, _ := parsePageSize(nil); has {
		t.Fatal("absent must not be has")
	}
	for _, bad := range []string{`0`, `1000`, `-1`, `2.5`, `30.0`, `1e2`, `007`, `"30"`, `true`, `[]`, `{}`} {
		if v, has, code, detail := parsePageSize(json.RawMessage(bad)); code != "unsupported_page_size" || !has || v != nil || detail != pageSizeHint {
			t.Errorf("%s: %v %v %q %q, want refused", bad, v, has, code, detail)
		}
	}
}

// The whole PUT body: a bad page_size is a 400 with its own code, a good one
// reaches the per-tenant patch, a null clears it, and page_size alone is a
// body (not the "nothing to store" bad_request).
func TestPreferencesPageSize(t *testing.T) {
	for _, bad := range []string{`{"page_size":0}`, `{"page_size":1000}`, `{"page_size":1.5}`} {
		var req preferencesReq
		if err := json.Unmarshal([]byte(bad), &req); err != nil {
			t.Fatal(err)
		}
		if _, code, _ := parsePreferences(req); code != "unsupported_page_size" {
			t.Errorf("%s: code %q", bad, code)
		}
	}
	if p := parseOK(t, `{"page_size":5}`).membershipPatch(); p["page_size"] != 5 {
		t.Fatalf("patch: %+v", p)
	}
	if p := parseOK(t, `{"page_size":null}`).membershipPatch(); p["page_size"] != nil {
		t.Fatalf("null must clear: %+v", p)
	} else if _, ok := p["page_size"]; !ok {
		t.Fatal("null must be in the patch (clears the key)")
	}
}

func TestOverlayPageSize(t *testing.T) {
	five := 5
	if got := (HumanSettings{}).Overlay(MembershipSettings{PageSize: &five}).PageSize; got == nil || *got != 5 {
		t.Fatalf("overlay: %v", got)
	}
	if got := (HumanSettings{}).Overlay(MembershipSettings{}).PageSize; got != nil {
		t.Fatalf("no override must stay unset (default %d): %v", DefaultPageSize, *got)
	}
	var ms MembershipSettings
	if err := json.Unmarshal([]byte(`{"page_size":7}`), &ms); err != nil || ms.PageSize == nil || *ms.PageSize != 7 {
		t.Fatalf("stored jsonb key decodes: %v %v", ms.PageSize, err)
	}
}
