package hub_test

import (
	"context"
	"crypto/ed25519"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestRosterNetworkFactsGate (spec 071 row T13b, SPL-6990; owner t1 78f0138c,
// form 5ef46a79 "N - No, hide them like the directory paths"): a box's
// network facts (IP addresses, gateway, DNS servers) on GET /v1/view/roster
// pass T13's directory gate. The operator workspace's admin sees them on a
// shared box; a workspace admin elsewhere sees them on a dedicated box and
// on a shared box locked to them, never on another shared box; a reader
// without tenant.settings, and the operator workspace's non-admin, see none.
// A hidden box reads network_redacted, and its addresses are not in the body.
// The other facts (os) are served to every reader.
// RED CONTROL: networkGate.shows always true (or setFacts copying f.network
// unconditionally): the customer admin reads t13n-sh's addresses and the
// test fails.
func TestRosterNetworkFactsGate(t *testing.T) {
	op, cust, other := newTenantID("op"), newTenantID("cu"), newTenantID("ot")
	e := rbacEnv(t, func(o *hub.Options) { o.OperatorTenant = op })
	ctx := context.Background()
	for _, id := range []string{op, cust, other} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(ctx, store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	pinned := func(tid, id string) *box {
		b := e.box(tid, id)
		e.pin(tid, b)
		return b
	}
	ded, sh, mine, opb := pinned(cust, "t13n-ded"), pinned(cust, "t13n-sh"), pinned(cust, "t13n-mine"), pinned(op, "t13n-op")
	pinned(other, "t13n-sh")
	pinned(other, "t13n-mine")
	pinned(cust, "t13n-op")
	admin, po := seat(t, e, cust, rbac.Admin), seat(t, e, cust, rbac.ProductOwner)
	opAdmin, opBiz := seat(t, e, op, rbac.Admin), seat(t, e, op, rbac.BizOwner)

	ip := map[string]string{"t13n-ded": "10.13.0.2", "t13n-sh": "10.13.0.3", "t13n-mine": "10.13.0.4", "t13n-op": "10.13.0.5"}
	host := func(id string) *wire.BoxHost {
		return &wire.BoxHost{ReportedAt: "2026-12-01T09:00:00Z", OS: &wire.HostOS{Name: "Debian GNU/Linux"},
			Network: &wire.HostNetwork{IPs: []string{ip[id]}, Gateway: "10.13.0.1", DNS: []string{"10.13.0.53"}}}
	}
	for _, b := range []*box{ded, sh, mine} {
		helloHost(t, e, cust, b, host(b.id))
	}
	helloHost(t, e, op, opb, host(opb.id))
	lockTo(t, e, cust, mine, admin) // after its hello: a locked box's hello needs an unlock proof

	roster := func(tid, hum string) map[string]map[string]any {
		t.Helper()
		code, body := call(t, e, tid, http.MethodGet, "/v1/view/roster", hum, nil)
		if code != http.StatusOK {
			t.Fatalf("roster as %s: %d %v", hum, code, body)
		}
		out := map[string]map[string]any{}
		list, _ := body["boxes"].([]any)
		for _, x := range list {
			if b, ok := x.(map[string]any); ok {
				out[b["box_id"].(string)] = b
			}
		}
		return out
	}
	sees := func(rs map[string]map[string]any, id string) bool {
		n, _ := rs[id]["network"].(map[string]any)
		ips, _ := n["ips"].([]any)
		return len(ips) == 1 && ips[0] == ip[id] && rs[id]["network_redacted"] == nil
	}
	hidden := func(rs map[string]map[string]any, id string) bool {
		b := rs[id]
		return b != nil && b["network"] == nil && b["network_redacted"] == true && b["os"] != nil
	}

	a := roster(cust, admin)
	if !sees(a, "t13n-ded") || !sees(a, "t13n-mine") || !hidden(a, "t13n-sh") {
		t.Errorf("customer admin: %v, want t13n-ded (dedicated) and t13n-mine (locked to them) with network, t13n-sh (shared) network_redacted", a)
	}
	if p := roster(cust, po); !hidden(p, "t13n-ded") {
		t.Errorf("product_owner (no tenant.settings): %v, want t13n-ded network_redacted", p["t13n-ded"])
	}
	if o := roster(op, opAdmin); !sees(o, "t13n-op") {
		t.Errorf("operator admin: %v, want t13n-op (shared) with network", o["t13n-op"])
	}
	if o := roster(op, opBiz); !hidden(o, "t13n-op") {
		t.Errorf("operator workspace biz_owner: %v, want t13n-op network_redacted", o["t13n-op"])
	}

	// Never sent: the hidden box's address is nowhere in the raw body.
	req, _ := http.NewRequest(http.MethodGet, e.url(cust)+"/v1/view/roster", nil)
	req.Header.Set(memberHeader, admin)
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	if strings.Contains(string(raw), ip["t13n-sh"]) || !strings.Contains(string(raw), ip["t13n-ded"]) {
		t.Errorf("customer admin's roster body carries t13n-sh's address %s, or lacks t13n-ded's: %s", ip["t13n-sh"], raw)
	}
}
