package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7385: the left panel list tab through the real HTTP door. PUT
// preferences keeps it per tenant, GET /session answers it, a tab that is not
// one of the three is refused with unsupported_list_tab and changes nothing,
// and a null clears it (the WUI's default, Channels, again).
func TestListTabPreferenceDoor(t *testing.T) {
	r := newDoorRig(t)
	a, _ := r.e.tenant()
	hs := r.e.st.(store.Humans)
	alice := store.Identity{Provider: "google", Subject: "alice-sub", Email: "alice@example.com"}
	if _, err := hs.Admit(context.Background(), alice, a, store.AdmitPolicy{BootstrapOwner: true}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if landed := r.signIn(t, a); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in: %s", landed)
	}
	put := func(body string) (int, string) {
		t.Helper()
		return r.req(t, http.MethodPut, loginHost, "/api/v1/auth/preferences",
			http.Header{"Content-Type": {"application/json"}}, strings.NewReader(body))
	}
	listTab := func() *string {
		t.Helper()
		resp, err := r.browser.Get("http://" + loginHost + "/api/v1/auth/session")
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		var s struct {
			ListTab *string `json:"list_tab"`
		}
		if err := json.NewDecoder(resp.Body).Decode(&s); err != nil {
			t.Fatal(err)
		}
		return s.ListTab
	}

	if got := listTab(); got != nil {
		t.Fatalf("never set: %v, want null", *got)
	}
	if code, body := put(`{"list_tab":"recent"}`); code != http.StatusOK || !strings.Contains(body, `"list_tab":"recent"`) {
		t.Fatalf("PUT recent: %d %s", code, body)
	}
	if got := listTab(); got == nil || *got != "recent" {
		t.Fatalf("after recent: %v", got)
	}
	for _, bad := range []string{`{"list_tab":"discussions"}`, `{"list_tab":"dm"}`, `{"list_tab":""}`, `{"list_tab":3}`} {
		if code, body := put(bad); code != http.StatusBadRequest || !strings.Contains(body, "unsupported_list_tab") {
			t.Fatalf("%s: %d %s", bad, code, body)
		}
	}
	if got := listTab(); got == nil || *got != "recent" {
		t.Fatalf("a refused PUT changed it: %v", got)
	}
	if code, body := put(`{"list_tab":"tags"}`); code != http.StatusOK {
		t.Fatalf("PUT tags: %d %s", code, body)
	}
	if code, body := put(`{"list_tab":null}`); code != http.StatusOK || !strings.Contains(body, `"list_tab":null`) {
		t.Fatalf("PUT null: %d %s", code, body)
	}
	if got := listTab(); got != nil {
		t.Fatalf("after null: %v, want null", *got)
	}
}
