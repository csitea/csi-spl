package auth_test

import (
	"cmp"
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// tenantOnlyKeys are the preferences kept only in the membership override, in
// the order parsePreferences checks them, each with a value the hub stores.
var tenantOnlyKeys = []struct{ key, val string }{
	{"issues_sort", `{"col":"priority","dir":"asc"}`},
	{"issues_epics_sort", `{"col":"updated","dir":"desc"}`},
	{"issues_col_order", `["status","title"]`},
	{"pane_sizes", `{"sidebar":0.22,"topic":0.34}`},
	{"time_zone", `"Europe/Helsinki"`},
	{"keyboard_shortcuts", `false`},
	{"hours_reading", `true`},
	{"await_anims", `["hourglass","robot"]`},
	{"second_currency", `"SEK"`},
	{"calendar_filter", `{"tags":["none"],"labels":[]}`},
	{"page_size", `25`},
}

// tenantOnlyBody is a PUT body with every key from the i-th on, set to
// val, or to its own valid value when val is "".
func tenantOnlyBody(i int, val string) string {
	var kv []string
	for _, k := range tenantOnlyKeys[i:] {
		kv = append(kv, `"`+k.key+`":`+cmp.Or(val, k.val))
	}
	return "{" + strings.Join(kv, ",") + "}"
}

// SPL-9803: every tenant-only key is echoed exactly as stored, set or null,
// alone or together; with no active tenant none is stored and none is echoed.
func TestPreferencesTenantOnlyEcho(t *testing.T) {
	st := store.NewMemory()
	r := newColOrderRig(t, st)
	bodies := []string{tenantOnlyBody(0, ""), tenantOnlyBody(0, "null")}
	for _, k := range tenantOnlyKeys {
		bodies = append(bodies, `{"`+k.key+`":`+k.val+`}`, `{"`+k.key+`":null}`)
	}
	for _, body := range bodies {
		code, got := r.put(r.ckA, body)
		var g, w map[string]any
		if code != http.StatusOK || json.Unmarshal([]byte(got), &g) != nil || json.Unmarshal([]byte(body), &w) != nil || !reflect.DeepEqual(g, w) {
			t.Errorf("put %s: %d %s, want the body back", body, code, got)
		}
	}
	who := auth.Identity{Provider: "google", Subject: "no-tenant", Email: "no-tenant@example.com"}
	hum, err := store.AuthHooks{H: st}.Register(context.Background(), who, "")
	if err != nil {
		t.Fatal(err)
	}
	ck := auth.MintSessionCookie(r.h, auth.Session{V: 1, Provider: who.Provider, Subject: who.Subject,
		Email: who.Email, HumanID: hum, Exp: time.Now().Add(time.Hour).Unix()})
	if code, got := r.put(ck, tenantOnlyBody(0, "")); code != http.StatusOK || strings.TrimSpace(got) != "{}" {
		t.Errorf("no active tenant: %d %s, want 200 {}", code, got)
	}
}

// SPL-9803: with several bad keys the first in the fixed order is the one refused.
func TestPreferencesTenantOnlyRefusalOrder(t *testing.T) {
	r := newColOrderRig(t, store.NewMemory())
	for i, k := range tenantOnlyKeys {
		code, got := r.put(r.ckA, tenantOnlyBody(i, `"?"`))
		if code != http.StatusBadRequest || !strings.Contains(got, `"unsupported_`+k.key+`"`) {
			t.Errorf("first bad key %s: %d %s", k.key, code, got)
		}
	}
	if code, got := r.put(r.ckA, `{}`); code != http.StatusBadRequest || !strings.Contains(got, "first_name + last_name or phone (") {
		t.Errorf("empty body: %d %s", code, got)
	}
}
