package hub_test

import (
	"context"
	"crypto/ed25519"
	"errors"
	"fmt"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-6832 (spec 162 3.2): GET /v1/operator/events takes the operator
// service account's door (a Bearer id token on the hub's allow-list,
// operatorAuth) besides the operator admin's member session, so wf 20's
// evlog-new-groups job and do_spl_evlog_groups read it from CI or a box.
// The SA on the list reads 200; another SA 403, a bad token 401; the admin
// still 200, a non-admin member still 403; both POSTs still refuse the SA
// and leave the rows. RED CONTROL (master 286d832e0, rc 1): the SA's GET
// was refused (403 operator.workspaces here, 401 view_door on dev): the
// route had the member door only.
func TestSystemEventsOperatorSA(t *testing.T) {
	op := newTenantID("op")
	e := rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		o.OperatorEmails = []string{operatorSA}
		o.OperatorAudience = "https://api.dev.example"
		o.OperatorVerify = func(_ context.Context, token, _ string) (string, error) {
			switch token {
			case "good":
				return operatorSA, nil
			case "other-sa":
				return "intruder@example-dev.iam.gserviceaccount.com", nil
			}
			return "", errors.New("token rejected")
		}
	})
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	admin, dev := seat(t, e, op, rbac.Admin), seat(t, e, op, rbac.Developer)
	ev, err := e.st.(store.LogEvents).AddSystemEvent(context.Background(),
		store.LogEvent{Kind: store.LogKindHubStarted, Actor: "hub", Message: "sa " + op}, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	x := newT4Run()
	addGroup(t, e, x.prefix+"_http", x.fpA, 2, "")
	page := fmt.Sprintf("%s?before=%d&limit=1", sysEventsPath, ev.ID+1)
	saRead := func(want int) {
		t.Helper()
		code, body := opCall(t, e, op, http.MethodGet, page, "good", nil)
		evs, _ := body["events"].([]any)
		if code != want || (want == http.StatusOK && (len(evs) != 1 || evs[0].(map[string]any)["id"] != float64(ev.ID))) {
			t.Fatalf("SA GET %s = %d %v, want %d with row %d", page, code, body, want, ev.ID)
		}
	}
	saRead(http.StatusOK)
	if code, body := opCall(t, e, op, http.MethodGet, sysEventsPath+"?kind=error.", "good", nil); code != http.StatusOK {
		t.Errorf("SA GET ?kind=error. = %d %v, want 200", code, body)
	}
	for tok, want := range map[string]int{"other-sa": http.StatusForbidden, "junk": http.StatusUnauthorized} {
		if code, body := opCall(t, e, op, http.MethodGet, sysEventsPath, tok, nil); code != want {
			t.Errorf("GET with token %s = %d %v, want %d", tok, code, body, want)
		}
	}
	readLog(t, e, op, page, admin, http.StatusOK)
	if code, body := call(t, e, op, http.MethodGet, sysEventsPath, dev, nil); code != http.StatusForbidden || body["permission"] != "operator.workspaces" {
		t.Errorf("developer GET = %d %v, want 403 operator.workspaces", code, body)
	}
	for _, x := range []struct {
		path string
		body any
	}{
		{sysEventsPath + "/delete", map[string]any{"ids": []int64{ev.ID}}},
		{sysEventsPath + "/link", map[string]any{"fingerprint": x.fpA, "issue_key": "SPL-1"}},
	} {
		if code, body := opCall(t, e, op, http.MethodPost, x.path, "good", x.body); code != http.StatusUnauthorized && code != http.StatusForbidden {
			t.Errorf("SA POST %s = %d %v, want 401/403", x.path, code, body)
		}
	}
	saRead(http.StatusOK) // CONTROL: the refused delete left the row
	p, _ := readLog(t, e, op, sysEventsPath+"?kind="+x.prefix+"_http", admin, http.StatusOK)
	if len(p.Events) != 1 || p.Events[0].IssueKey == nil || *p.Events[0].IssueKey != "" {
		t.Fatalf("CONTROL: the refused link changed the group: %+v", p.Events)
	}
}
