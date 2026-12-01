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

// SPL-6933: the page size through the real HTTP door. PUT preferences keeps
// it per tenant, GET /session answers it, 0 / 1000 / 2.5 are refused with
// unsupported_page_size and change nothing, and a null clears it (the WUI's
// default 30 again).
func TestPageSizePreferenceDoor(t *testing.T) {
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
	pageSize := func() *int {
		t.Helper()
		resp, err := r.browser.Get("http://" + loginHost + "/api/v1/auth/session")
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		var s struct {
			PageSize *int `json:"page_size"`
		}
		if err := json.NewDecoder(resp.Body).Decode(&s); err != nil {
			t.Fatal(err)
		}
		return s.PageSize
	}

	if got := pageSize(); got != nil {
		t.Fatalf("never set: %v, want null", *got)
	}
	if code, body := put(`{"page_size":5}`); code != http.StatusOK || !strings.Contains(body, `"page_size":5`) {
		t.Fatalf("PUT 5: %d %s", code, body)
	}
	if got := pageSize(); got == nil || *got != 5 {
		t.Fatalf("after 5: %v", got)
	}
	for _, bad := range []string{`{"page_size":0}`, `{"page_size":1000}`, `{"page_size":2.5}`} {
		if code, body := put(bad); code != http.StatusBadRequest || !strings.Contains(body, "unsupported_page_size") {
			t.Fatalf("%s: %d %s", bad, code, body)
		}
	}
	if got := pageSize(); got == nil || *got != 5 {
		t.Fatalf("a refused PUT changed it: %v", got)
	}
	if code, body := put(`{"page_size":999}`); code != http.StatusOK {
		t.Fatalf("PUT 999: %d %s", code, body)
	}
	if code, body := put(`{"page_size":null}`); code != http.StatusOK || !strings.Contains(body, `"page_size":null`) {
		t.Fatalf("PUT null: %d %s", code, body)
	}
	if got := pageSize(); got != nil {
		t.Fatalf("after null: %v, want null", *got)
	}
}
