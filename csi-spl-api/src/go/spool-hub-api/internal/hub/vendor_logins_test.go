package hub_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 192 row L2 (build plan v1.0 section 3.3): /v1/vendor-logins, the
// fan-out over B11's relay, the audit, the label names, the offline and
// new-box catch-up. The row's red controls:
//   - R1: a relayed input, or an email, found in any hub table (the new ones
//     included) -> TestVendorLoginsNeverStoreInput; an email-shaped label
//     name -> 400 bad_label_name: TestVendorLoginsLabelName;
//   - R3: a fan-out for W that reaches a box of another workspace, or a
//     pin of W with no desk recipient -> TestVendorLoginsFanOut;
//   - R5: the copy's peer list holds the hub's enrolled pins of W only ->
//     TestVendorLoginsFanOut (the Peers of the copy frame).
// R2 (vendor_logins.manage) rides the relay's actor: TestVendorLoginsPermission.

// vlPin pins box id to tid with a desk recipient (an enrolled pin).
func vlPin(t *testing.T, e *env, tid, id string) *box {
	t.Helper()
	b := e.box(tid, id, "CLE-07")
	e.pin(tid, b)
	enrolDesk(t, e, tid, id)
	return b
}

// vlOnline dials b with the relay feature; its frame channel.
func vlOnline(t *testing.T, e *env, tid string, b *box) (*websocket.Conn, <-chan wire.Frame) {
	t.Helper()
	c := e.kindsHello(tid, b, "CLE-07", []string{wire.FeatureSigninRelay})
	t.Cleanup(func() { c.Close(websocket.StatusNormalClosure, "") }) //nolint:errcheck
	frames, _ := relayFrames(c)
	return c, frames
}

// noFrame fails when ch yields a frame within 300 ms.
func noFrame(t *testing.T, ch <-chan wire.Frame, why string) {
	t.Helper()
	select {
	case f := <-ch:
		t.Fatalf("%s, yet a frame came: %+v", why, f)
	case <-time.After(300 * time.Millisecond):
	}
}

func vlOp(t *testing.T, e *env, tid, as, kind string, body map[string]any) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPost, "/v1/vendor-logins/"+kind, as, body)
}

// TestVendorLoginsPermission is R2: only admin and biz_owner read and
// act; every other role reads 403 on each route.
func TestVendorLoginsPermission(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	vlPin(t, e, tid, "vm-a")
	for _, r := range rbac.Defaults {
		as := seat(t, e, tid, r.ID)
		want := http.StatusForbidden
		if r.ID == rbac.Admin || r.ID == rbac.BizOwner {
			want = http.StatusOK
		}
		if code, _ := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", as, nil); code != want {
			t.Errorf("%s GET = %d, want %d", r.ID, code, want)
		}
		if want == http.StatusForbidden {
			if code, _ := vlOp(t, e, tid, as, "claude", map[string]any{"op": "status"}); code != http.StatusForbidden {
				t.Errorf("%s POST = %d, want 403", r.ID, code)
			}
			if code, _ := call(t, e, tid, http.MethodPut, "/v1/vendor-logins/labels/acct-0123abcd", as, map[string]any{"name": "x"}); code != http.StatusForbidden {
				t.Errorf("%s PUT = %d, want 403", r.ID, code)
			}
		}
	}
}

// TestVendorLoginsRefusals: the op, the kind, the switch (R4 rides the
// relay's), the box.
func TestVendorLoginsRefusals(t *testing.T) {
	e := relayEnv(t, nil, "grok")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	e.pin(tid, e.box(tid, "bare-1"))
	for _, c := range []struct {
		kind string
		body map[string]any
		code int
		tok  string
	}{
		{"claude", map[string]any{"op": "dance"}, http.StatusBadRequest, "bad_op"},
		{"nope", map[string]any{"op": "status"}, http.StatusBadRequest, "bad_kind"},
		{"claude", map[string]any{"op": "login"}, http.StatusForbidden, "signin_relay_off"},
		{"grok", map[string]any{"op": "login"}, http.StatusConflict, "box_key_not_enrolled"},
		{"grok", map[string]any{"op": "login", "box": "elsewhere"}, http.StatusConflict, "no_private_vm"},
	} {
		if code, b := vlOp(t, e, tid, biz, c.kind, c.body); code != c.code || b["error"] != c.tok {
			t.Errorf("POST %s %v = %d %v, want %d %s", c.kind, c.body, code, b, c.code, c.tok)
		}
	}
	vlPin(t, e, tid, "vm-off")
	if code, b := vlOp(t, e, tid, biz, "grok", map[string]any{"op": "login"}); code != http.StatusConflict || b["error"] != "box_offline" {
		t.Errorf("login with every box offline = %d %v, want 409 box_offline", code, b)
	}
}

// TestVendorLoginsFanOut is R3 and R5 end to end: W has vm-a (online, its
// peer path reaches vm-b), vm-b (online), vm-c (offline) and bare-1 (no
// desk key); another workspace's box is online too. A login opens ONE
// relay on vm-a; signed in, vm-a gets a copy for exactly vm-b and vm-c;
// the copy reaches vm-b only, so vm-c keeps a pending copy; nothing ever
// reaches bare-1 or the other workspace. CONTROL: the copy failing
// (no_copy, row L8 not built) opens vm-b's own relay.
func TestVendorLoginsFanOut(t *testing.T) {
	for _, copyOK := range []bool{true, false} {
		t.Run(map[bool]string{true: "copy reaches vm-b", false: "no copy: vm-b signs in itself"}[copyOK], func(t *testing.T) {
			e := relayEnv(t, nil, "claude")
			tid, _ := e.tenant()
			biz := seat(t, e, tid, rbac.BizOwner)
			ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
			cb, fb := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-b"))
			vlPin(t, e, tid, "vm-c")
			e.pin(tid, e.box(tid, "bare-1"))
			other, _ := e.tenant()
			_, fx := vlOnline(t, e, other, vlPin(t, e, other, "vm-x"))

			// status first: vm-a reports its peer path (and a box of another workspace, which the copy skips).
			code, ans := vlOp(t, e, tid, biz, "claude", map[string]any{"op": "status"})
			if code != http.StatusAccepted {
				t.Fatalf("status = %d %v", code, ans)
			}
			fr, _ := nextRelayFrame(t, fa, wire.SigninOpStatus)
			signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus,
				Status: &wire.VendorLogin{SignedIn: "no", Peers: []string{"vm-b", "vm-x"}}})
			fr, _ = nextRelayFrame(t, fb, wire.SigninOpStatus)
			signinReport(t, cb, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus, Status: &wire.VendorLogin{SignedIn: "no"}})
			eventually(t, "vm-a's peers kept", func() bool {
				_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
				return strings.Contains(vlJSON(v), `"peers":["vm-b","vm-x"]`)
			})

			code, ans = vlOp(t, e, tid, biz, "claude", map[string]any{"op": "login"})
			if code != http.StatusAccepted || ans["source"] != "vm-a" || !slices.Equal(anyStrings(ans["pending"]), []string{"vm-c"}) {
				t.Fatalf("login = %d %v, want 202, source vm-a, vm-c pending", code, ans)
			}
			start, _ := nextRelayFrame(t, fa, wire.SigninOpStart)
			noFrame(t, fb, "the login opened one relay, on the source")
			signinReport(t, ca, start.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedIn, Account: "acct-0123abcd"})
			cp, lane := nextRelayFrame(t, fa, wire.SigninOpCopy)
			if !slices.Equal(lane.Peers, []string{"vm-b", "vm-c"}) {
				t.Fatalf("R5: the copy's peers are %v, want the enrolled pins of W only [vm-b vm-c]", lane.Peers)
			}
			if copyOK {
				signinReport(t, ca, cp.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateCopied, Account: "acct-0123abcd", Peers: []string{"vm-b"}})
				noFrame(t, fb, "the copy reached vm-b")
			} else {
				signinReport(t, ca, cp.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateFailed, Reason: "no_copy"})
				nextRelayFrame(t, fb, wire.SigninOpStart)
			}
			noFrame(t, fx, "R3: a box of another workspace")
			vlAuditHas(t, e, tid, biz, "login vm-a signed_in", map[bool]string{true: "copy vm-b copied", false: "copy vm-a no_copy"}[copyOK])
			if p, _ := e.st.(store.VendorLogins).ListVendorLoginPending(context.Background(), tid, ""); len(p) != 1 || p[0].Box != "vm-c" || p[0].Op != "copy" {
				t.Errorf("pending = %+v, want vm-c's copy only", p)
			}
		})
	}
}

// vlAuditHas waits until GET's audit holds each "op box result" line.
func vlAuditHas(t *testing.T, e *env, tid, as string, want ...string) {
	t.Helper()
	var got []string
	eventually(t, "audit rows "+strings.Join(want, ", "), func() bool {
		_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", as, nil)
		got = nil
		rows, _ := v["audit"].([]any)
		for _, r := range rows {
			m, _ := r.(map[string]any)
			got = append(got, strings.Join([]string{str(m["op"]), str(m["box"]), str(m["result"])}, " "))
			if strings.Contains(str(m["by"]), "@") {
				t.Fatalf("R1: the audit's by is email-shaped: %v", m)
			}
		}
		for _, w := range want {
			if !slices.Contains(got, w) {
				return false
			}
		}
		return true
	})
}

func vlJSON(v map[string]any) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}

// vlHelloHost dials b as role=box with a fact sheet (a real box sends one),
// so the hub keeps its first sheet: a new box.
func vlHelloHost(t *testing.T, e *env, tid string, b *box) {
	t.Helper()
	c, nonce := e.raw(tid)
	defer c.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
	h := helloFrame(b, nonce, time.Now().UTC().Format(time.RFC3339), wire.RoleBox)
	h.Agents, h.MsgVersions, h.Features = []string{"CLE-07"}, msg.Supported, []string{wire.FeatureSigninRelay}
	h.Host = &wire.BoxHost{OS: &wire.HostOS{Name: "debian"}}
	if err := wsjson.Write(context.Background(), c, h); err != nil {
		t.Fatal(err)
	}
	rctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for {
		var f wire.Frame
		if err := wsjson.Read(rctx, c, &f); err != nil {
			t.Fatalf("no welcome after hello: %v", err)
		}
		if f.Type == wire.TWelcome {
			return
		}
	}
}

// TestVendorLoginsOfflineCatchUp (spec 7.3): a log out reaches the online
// box at once and waits for the offline one; its hello runs it. A copy
// waits too, and runs from a signed-in peer whose path reaches the box;
// with no such peer, one notice goes to #alerts.
func TestVendorLoginsOfflineCatchUp(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	bc := vlPin(t, e, tid, "vm-c")
	code, ans := vlOp(t, e, tid, biz, "claude", map[string]any{"op": "logout"})
	if code != http.StatusAccepted || !slices.Equal(anyStrings(ans["pending"]), []string{"vm-c"}) {
		t.Fatalf("logout = %d %v", code, ans)
	}
	out, _ := nextRelayFrame(t, fa, wire.SigninOpLogout)
	signinReport(t, ca, out.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedOut})
	cc, fc := vlOnline(t, e, tid, bc)
	lo, _ := nextRelayFrame(t, fc, wire.SigninOpLogout)
	signinReport(t, cc, lo.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedOut}) // the row goes on the answer (R7 N4)
	vlAuditHas(t, e, tid, biz, "logout vm-a signed_out")
	eventually(t, "vm-c's pending logout cleared", func() bool {
		p, _ := e.st.(store.VendorLogins).ListVendorLoginPending(context.Background(), tid, "vm-c")
		return len(p) == 0
	})

	// a pending copy for vm-d: vm-a is signed in and reaches it -> vm-a copies.
	bd := vlPin(t, e, tid, "vm-d")
	st := e.st.(store.VendorLogins)
	if err := st.PutVendorLoginPending(context.Background(), tid, store.VendorLoginPending{Kind: "claude", Box: "vm-d", Op: "copy", Actor: biz, At: time.Now()}); err != nil {
		t.Fatal(err)
	}
	vlOp(t, e, tid, biz, "claude", map[string]any{"op": "status", "box": "vm-a"})
	fr, _ := nextRelayFrame(t, fa, wire.SigninOpStatus)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus,
		Status: &wire.VendorLogin{SignedIn: "yes", Account: "acct-0123abcd", Peers: []string{"vm-d"}}})
	eventually(t, "vm-a's login kept", func() bool {
		_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
		return strings.Contains(vlJSON(v), `"signed_in":"yes"`)
	})
	vlOnline(t, e, tid, bd)
	if _, lane := nextRelayFrame(t, fa, wire.SigninOpCopy); !slices.Equal(lane.Peers, []string{"vm-d"}) {
		t.Fatalf("catch-up copy peers %v, want [vm-d]", lane.Peers)
	}
}

// TestVendorLoginsNewBoxNotice: a new box no signed-in peer reaches gets
// ONE notice in #alerts, its topic id fixed per (box, kind, day), so a
// second post that day is the same row.
func TestVendorLoginsNewBoxNotice(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	vlOp(t, e, tid, biz, "claude", map[string]any{"op": "status"})
	fr, _ := nextRelayFrame(t, fa, wire.SigninOpStatus)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus, Status: &wire.VendorLogin{SignedIn: "yes"}})
	eventually(t, "vm-a's login kept", func() bool {
		_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
		return strings.Contains(vlJSON(v), `"signed_in":"yes"`)
	})
	vlHelloHost(t, e, tid, vlPin(t, e, tid, "vm-new"))
	id := uid.FromSeed("vendor-login-notice/" + tid + "/vm-new/claude/" + time.Now().UTC().Format("2006-01-02"))
	eventually(t, "the notice in #alerts", func() bool {
		ch, err := e.st.TopicChannel(context.Background(), tid, id)
		return err == nil && ch == store.ChannelAlerts
	})
}

// TestVendorLoginsLabelName is R1 for the label names: an email-shaped
// name is refused 400 bad_label_name and never stored; a plain one is.
func TestVendorLoginsLabelName(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	put := func(label, name string) (int, map[string]any) {
		return call(t, e, tid, http.MethodPut, "/v1/vendor-logins/labels/"+label, biz, map[string]any{"name": name})
	}
	for _, c := range []struct{ label, name, tok string }{
		{"acct-0123abcd", "x@example.com", "bad_label_name"},
		{"acct-0123abcd", "", "bad_label_name"},
		{"acct-0123abcd", strings.Repeat("a", 41), "bad_label_name"},
		{"x@example.com", "work", "bad_label"},
	} {
		if code, b := put(c.label, c.name); code != http.StatusBadRequest || b["error"] != c.tok {
			t.Errorf("PUT %s %q = %d %v, want 400 %s", c.label, c.name, code, b, c.tok)
		}
	}
	if code, _ := put("acct-0123abcd", "Work account_1"); code != http.StatusNoContent {
		t.Fatalf("CONTROL a plain name = %d", code)
	}
	_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
	if labels, _ := v["labels"].(map[string]any); labels["acct-0123abcd"] != "Work account_1" || strings.Contains(vlJSON(v), "@") {
		t.Errorf("labels %v, want the plain name and no @ anywhere", v["labels"])
	}
}

// TestVendorLoginsReportBounds: a report with an email for its account, a
// peer that is no box id, or a status out of place is refused whole.
func TestVendorLoginsReportBounds(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	vlOp(t, e, tid, biz, "claude", map[string]any{"op": "login"})
	fr, _ := nextRelayFrame(t, fa, wire.SigninOpStart)
	for _, bad := range []wire.SigninRelayOutLane{
		{State: wire.SigninStateSignedIn, Account: "x@example.com"},
		{State: wire.SigninStateCopied, Peers: []string{"vm-b", "x@example.com"}},
		{State: wire.SigninStateSignedIn, Status: &wire.VendorLogin{SignedIn: "yes"}},
	} {
		signinReport(t, ca, fr.MsgID, bad)
	}
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateURL, URL: "https://example.com/a"})
	relayState(t, e, tid, biz, fr.MsgID, wire.SigninStateURL)
	if code, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil); code != http.StatusOK || strings.Contains(vlJSON(v), "@") {
		t.Errorf("GET = %d, an @ in %v", code, v)
	}
	au, _ := e.st.(store.VendorLogins).ListVendorLoginAudit(context.Background(), tid, 0)
	if len(au) != 0 {
		t.Errorf("refused reports wrote audit rows %+v", au)
	}
}

// TestVendorLoginsNeverStoreInput is R1 end to end: a fan-out login whose
// person pastes the code through the relay's input route; the code is in
// no hub table (the new ones included), no answer, no log. CONTROL: the
// relay id is in the log, the box id in the store.
func TestVendorLoginsNeverStoreInput(t *testing.T) {
	logs := &syncBuf{}
	e := relayEnv(t, logs, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	vlPin(t, e, tid, "vm-c")
	code, ans := vlOp(t, e, tid, biz, "claude", map[string]any{"op": "login"})
	relay := str(ans["relays"].(map[string]any)["vm-a"])
	if code != http.StatusAccepted || relay == "" {
		t.Fatalf("login = %d %v", code, ans)
	}
	fr, _ := nextRelayFrame(t, fa, wire.SigninOpStart)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateURL, URL: "https://example.com/oauth"})
	relayState(t, e, tid, biz, relay, wire.SigninStateURL)
	if code, b := call(t, e, tid, http.MethodPost, "/v1/signin-relay/"+relay+"/input", biz, map[string]any{"input": relayInput}); code != http.StatusAccepted {
		t.Fatalf("input = %d %v", code, b)
	}
	nextRelayFrame(t, fa, wire.SigninOpInput)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedIn, Account: "acct-0123abcd"})
	cp, _ := nextRelayFrame(t, fa, wire.SigninOpCopy)
	signinReport(t, ca, cp.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateCopied, Account: "acct-0123abcd", Peers: []string{"vm-c"}})
	vlAuditHas(t, e, tid, biz, "login vm-a signed_in", "copy vm-c copied")
	_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
	if strings.Contains(vlJSON(v), relayInput) || strings.Contains(logs.String(), relayInput) {
		t.Fatal("the input is in GET's answer or the hub log")
	}
	if !strings.Contains(logs.String(), relay) {
		t.Fatal("CONTROL: the hub log holds no relay id: the search reads nothing")
	}
	storeHolds(t, e, tid, "vm-a", relayInput)
}

// vlAuditCount is how many audit rows of tid read "op box result".
func vlAuditCount(t *testing.T, e *env, tid, line string) int {
	t.Helper()
	rows, err := e.st.(store.VendorLogins).ListVendorLoginAudit(context.Background(), tid, store.VendorLoginAuditMax)
	if err != nil {
		t.Fatal(err)
	}
	n := 0
	for _, r := range rows {
		if r.Op+" "+r.Box+" "+r.Result == line {
			n++
		}
	}
	return n
}

// TestVendorLoginsFinalOnce (R7 W1): a box that repeats its final answer
// on one relay gets ONE copy and writes ONE audit row; a copy relay that
// answers signed_in starts no copy; a copied report keeps only the peers
// the hub asked that copy for (R7 N3). RED CONTROL (fd3520e0b): 2 copy
// frames for the 2 signed_in reports.
func TestVendorLoginsFinalOnce(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	vlPin(t, e, tid, "vm-b")
	vlPin(t, e, tid, "vm-c")
	if code, ans := vlOp(t, e, tid, biz, "claude", map[string]any{"op": "login"}); code != http.StatusAccepted || ans["source"] != "vm-a" {
		t.Fatalf("login = %d %v, want 202, source vm-a", code, ans)
	}
	start, _ := nextRelayFrame(t, fa, wire.SigninOpStart)
	in := wire.SigninRelayOutLane{State: wire.SigninStateSignedIn, Account: "acct-0123abcd"}
	signinReport(t, ca, start.MsgID, in)
	cp, _ := nextRelayFrame(t, fa, wire.SigninOpCopy)
	signinReport(t, ca, start.MsgID, in)
	noFrame(t, fa, "W1: a repeated signed_in on the source relay")
	signinReport(t, ca, cp.MsgID, in)
	noFrame(t, fa, "W1: a signed_in on the copy relay")
	copied := wire.SigninRelayOutLane{State: wire.SigninStateCopied, Account: "acct-0123abcd", Peers: []string{"vm-b", "vm-x"}}
	signinReport(t, ca, cp.MsgID, copied)
	vlAuditHas(t, e, tid, biz, "login vm-a signed_in", "copy vm-b copied")
	signinReport(t, ca, cp.MsgID, copied)
	noFrame(t, fa, "W1: a repeated copied report")
	for line, want := range map[string]int{"login vm-a signed_in": 1, "copy vm-b copied": 1, "copy vm-x copied": 0} {
		if n := vlAuditCount(t, e, tid, line); n != want {
			t.Errorf("audit %q: %d rows, want %d", line, n, want)
		}
	}
	_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
	if strings.Contains(vlJSON(v), "vm-x") {
		t.Errorf("N3: a peer the copy was not asked for is kept: %s", vlJSON(v))
	}
}

// TestVendorLoginsCatchUpEnrolledOnly (R7 N1): a pinned box with no desk
// recipient that says hello runs none of its pending ops, and they stay;
// CONTROL: an enrolled box's pending logout runs at its hello.
func TestVendorLoginsCatchUpEnrolledOnly(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	st := e.st.(store.VendorLogins)
	bare := e.box(tid, "bare-1", "CLE-07")
	e.pin(tid, bare)
	vc := vlPin(t, e, tid, "vm-c")
	for _, b := range []string{"bare-1", "vm-c"} {
		if err := st.PutVendorLoginPending(context.Background(), tid, store.VendorLoginPending{Kind: "claude", Box: b, Op: vlLogoutOp, Actor: biz, At: time.Now()}); err != nil {
			t.Fatal(err)
		}
	}
	_, fb := vlOnline(t, e, tid, bare)
	noFrame(t, fb, "a box with no desk recipient is no enrolled pin")
	cc, fc := vlOnline(t, e, tid, vc)
	lo, _ := nextRelayFrame(t, fc, wire.SigninOpLogout)
	signinReport(t, cc, lo.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedOut}) // the row goes on the answer (R7 N4)
	eventually(t, "vm-c's pending logout cleared", func() bool {
		p, _ := st.ListVendorLoginPending(context.Background(), tid, "vm-c")
		return len(p) == 0
	})
	if p, _ := st.ListVendorLoginPending(context.Background(), tid, "bare-1"); len(p) != 1 {
		t.Errorf("bare-1's pending = %+v, want its logout kept", p)
	}
}

// vlLogoutOp is the page's logout op as a pending row holds it.
const vlLogoutOp = "logout"

// TestVendorLoginsActAsAndUnconfirmed (R7 N5): the three routes refuse an
// act-as session (act_as_refused) and an operator-made admin who is not
// confirmed (admin_unconfirmed), as /v1/signin-relay does.
func TestVendorLoginsActAsAndUnconfirmed(t *testing.T) {
	mem := store.NewMemory()
	cm := &cloneMemory{Memory: mem}
	e := rbacEnv(t, func(o *hub.Options) { o.Store, o.SigninRelayKinds = cm, []string{"claude"} })
	e.st = cm
	tid, _ := e.tenant()
	vlPin(t, e, tid, "vm-a")
	first := seat(t, e, tid, rbac.BizOwner)
	routes := func(as, want string) {
		t.Helper()
		for _, r := range []struct{ method, path string }{
			{http.MethodGet, "/v1/vendor-logins"},
			{http.MethodPost, "/v1/vendor-logins/claude"},
			{http.MethodPut, "/v1/vendor-logins/labels/acct-0123abcd"},
		} {
			code, b := call(t, e, tid, r.method, r.path, as, map[string]any{"op": "status", "name": "work"})
			if tok, _ := b["error"].(string); code != http.StatusForbidden || tok != want {
				t.Errorf("%s %s = %d %q, want 403 %s", r.method, r.path, code, tok, want)
			}
		}
	}
	if code, _ := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", first, nil); code != http.StatusOK {
		t.Fatalf("CONTROL operator-made, no key held: GET = %d, want 200", code)
	}
	cm.clone = first
	routes(first, "act_as_refused")
	cm.clone = ""
	if _, err := mem.PutVendorKey(context.Background(), tid, store.VendorKeyPut{Kind: "claude", KeyID: "k-1",
		Ciphertext: []byte{1}, WrappedDEK: []byte{1}, KMSKeyVersion: "1", Last4: "abcd", Fingerprint: "fp", Actor: first}, time.Now()); err != nil {
		t.Fatal(err)
	}
	routes(seat(t, e, tid, rbac.Admin), "admin_unconfirmed")
}

// TestVendorLoginsSecondInstanceNotNew (SPL-6950 R7 N2): the hub runs two
// instances on one store. Instance B reads the workspace's sheets before
// vm-x is first seen; vm-x is then seen on A and logged out of claude
// there, while vm-a stays signed in and its peer path reaches vm-x. vm-x's
// next hello lands on B: B must read the store, find vm-x's sheet and treat
// it as a known box, so no copy brings the sign-in back. CONTROL: a box the
// store has never seen (vm-z), saying hello on B, gets the copy.
func TestVendorLoginsSecondInstanceNotNew(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go e.srv.RunWake(ctx)
	tid, _ := e.tenant()
	b := signinPeer(t, e, io.Discard, "claude")
	listensFor(t, b.srv, e.srv, tid)
	listensFor(t, e.srv, b.srv, tid)
	biz := seat(t, e, tid, rbac.BizOwner)
	vlHelloHost(t, b, tid, vlPin(t, e, tid, "vm-y")) // B reads the workspace's (empty) sheets now
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	xb := vlPin(t, e, tid, "vm-x")
	zb := vlPin(t, e, tid, "vm-z")
	cx, fx := vlOnline(t, e, tid, xb)
	vlOp(t, e, tid, biz, "claude", map[string]any{"op": "status"})
	fr, _ := nextRelayFrame(t, fa, wire.SigninOpStatus)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus,
		Status: &wire.VendorLogin{SignedIn: "yes", Account: "acct-0123abcd", Peers: []string{"vm-x", "vm-z"}}})
	fr, _ = nextRelayFrame(t, fx, wire.SigninOpStatus)
	signinReport(t, cx, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus, Status: &wire.VendorLogin{SignedIn: "yes"}})
	eventually(t, "both sheets stored", func() bool {
		_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
		return strings.Count(vlJSON(v), `"signed_in":"yes"`) == 2
	})
	if code, ans := vlOp(t, e, tid, biz, "claude", map[string]any{"op": "logout", "box": "vm-x"}); code != http.StatusAccepted {
		t.Fatalf("logout vm-x = %d %v", code, ans)
	}
	fr, _ = nextRelayFrame(t, fx, wire.SigninOpLogout)
	signinReport(t, cx, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedOut})
	vlAuditHas(t, e, tid, biz, "logout vm-x signed_out")
	cx.Close(websocket.StatusNormalClosure, "") //nolint:errcheck

	vlHelloHost(t, b, tid, xb)
	noFrame(t, fa, "N2: vm-x is a known box (its sheet is stored), yet B copied the sign-in back to it")
	vlHelloHost(t, b, tid, zb)
	if _, lane := nextRelayFrame(t, fa, wire.SigninOpCopy); !slices.Equal(lane.Peers, []string{"vm-z"}) {
		t.Fatalf("CONTROL: the new box's copy peers %v, want [vm-z]", lane.Peers)
	}
}

// TestVendorLoginsPendingUntilAnswer (SPL-6950 R7 N4): a pending op stays
// until the box answers it. A failed logout keeps the row, and the next
// hello runs it again; a newer row put while the relay runs survives that
// relay's signed_out; a copy's copied answer clears the copy row.
func TestVendorLoginsPendingUntilAnswer(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	st := e.st.(store.VendorLogins)
	pending := func() []store.VendorLoginPending {
		p, err := st.ListVendorLoginPending(context.Background(), tid, "vm-c")
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	put := func(op string, at time.Time) {
		t.Helper()
		if err := st.PutVendorLoginPending(context.Background(), tid, store.VendorLoginPending{Kind: "claude", Box: "vm-c", Op: op, Actor: biz, At: at}); err != nil {
			t.Fatal(err)
		}
	}
	ca, fa := vlOnline(t, e, tid, vlPin(t, e, tid, "vm-a"))
	bc := vlPin(t, e, tid, "vm-c")
	put(vlLogoutOp, time.Now().Add(-time.Minute))
	cc, fc := vlOnline(t, e, tid, bc)
	fr, _ := nextRelayFrame(t, fc, wire.SigninOpLogout)
	signinReport(t, cc, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateFailed, Reason: "timeout"})
	vlAuditHas(t, e, tid, biz, "logout vm-c timeout")
	if p := pending(); len(p) != 1 || p[0].Op != vlLogoutOp {
		t.Fatalf("N4: after a failed logout the pending row is %+v, want the logout kept for a retry", p)
	}
	cc.Close(websocket.StatusNormalClosure, "") //nolint:errcheck

	cc, fc = vlOnline(t, e, tid, bc)
	fr, _ = nextRelayFrame(t, fc, wire.SigninOpLogout) // the retry
	put("copy", time.Now())                            // a newer op while the logout runs
	signinReport(t, cc, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateSignedOut})
	vlAuditHas(t, e, tid, biz, "logout vm-c signed_out")
	if p := pending(); len(p) != 1 || p[0].Op != "copy" {
		t.Fatalf("N4: the logout's signed_out left %+v, want the newer copy kept", p)
	}
	cc.Close(websocket.StatusNormalClosure, "") //nolint:errcheck

	vlOp(t, e, tid, biz, "claude", map[string]any{"op": "status", "box": "vm-a"})
	fr, _ = nextRelayFrame(t, fa, wire.SigninOpStatus)
	signinReport(t, ca, fr.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateStatus,
		Status: &wire.VendorLogin{SignedIn: "yes", Account: "acct-0123abcd", Peers: []string{"vm-c"}}})
	eventually(t, "vm-a's login kept", func() bool {
		_, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
		return strings.Contains(vlJSON(v), `"signed_in":"yes"`)
	})
	vlOnline(t, e, tid, bc)
	cp, _ := nextRelayFrame(t, fa, wire.SigninOpCopy)
	if p := pending(); len(p) != 1 {
		t.Fatalf("the copy row went before the copy answered: %+v", p)
	}
	signinReport(t, ca, cp.MsgID, wire.SigninRelayOutLane{State: wire.SigninStateCopied, Account: "acct-0123abcd", Peers: []string{"vm-c"}})
	eventually(t, "the copied answer clears vm-c's copy row", func() bool { return len(pending()) == 0 })
}

// TestVendorLoginsBoxPauses (spec 192 row L5): GET shows each box's own
// pause of each kind, and a lift's seat restarts, from the workspace's
// rdb 0341 rows; another workspace's pause on a box of the same name never
// shows (R10). CONTROL: a box with no pause reads an empty map.
func TestVendorLoginsBoxPauses(t *testing.T) {
	e := relayEnv(t, nil, "claude")
	tid, _ := e.tenant()
	other, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	vlPin(t, e, tid, "vm-a")
	vlPin(t, e, tid, "vm-b")
	vlPin(t, e, tid, "vm-c")
	fl := e.st.(store.FleetLoadTarget)
	now := time.Now().UTC()
	three := 3
	set := func(ws string, m map[string]map[string]*store.KindPause) {
		if _, err := fl.SetFleetLoad(context.Background(), ws, store.FleetLoadPatch{Now: now, BoxPauses: m}); err != nil {
			t.Fatal(err)
		}
	}
	set(tid, map[string]map[string]*store.KindPause{"claude": {
		"vm-a": {Until: now.Add(time.Hour), Reason: "logged out", Box: "vm-a"},
		"vm-b": {Until: now, Reason: "switched", Box: "vm-b", Restarted: &three, Skipped: []string{"c-104"}}}})
	set(other, map[string]map[string]*store.KindPause{"grok": {"vm-c": {Until: now.Add(time.Hour), Reason: "usage limit", Box: "vm-c"}}})
	code, v := call(t, e, tid, http.MethodGet, "/v1/vendor-logins", biz, nil)
	if code != http.StatusOK {
		t.Fatalf("GET = %d %v", code, v)
	}
	pauses := map[string]map[string]any{}
	for _, b := range v["boxes"].([]any) {
		row := b.(map[string]any)
		p, _ := row["pauses"].(map[string]any)
		if p == nil {
			t.Fatalf("box %v carries no pauses map", row["box"])
		}
		pauses[row["box"].(string)] = p
	}
	if a, _ := pauses["vm-a"]["claude"].(map[string]any); a == nil || a["reason"] != "logged out" {
		t.Fatalf("vm-a's pause = %v", pauses["vm-a"])
	}
	if b, _ := pauses["vm-b"]["claude"].(map[string]any); b == nil || b["restarted"] != 3.0 || !slices.Equal(anyStrings(b["skipped"]), []string{"c-104"}) {
		t.Fatalf("vm-b's lift record = %v", pauses["vm-b"])
	}
	if len(pauses["vm-c"]) != 0 {
		t.Fatalf("R10 / CONTROL: vm-c reads a pause of another workspace: %v", pauses["vm-c"])
	}
}
