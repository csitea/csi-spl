package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"sort"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The AI vendors section's hub side (spec 192 row L2; build plan v1.0
// section 3.3): one login, every box of the workspace, from Settings.
//
//	GET  /v1/vendor-logins                         -> 200 the state per kind and box, the label names, the audit
//	POST /v1/vendor-logins/{kind}                  {"op", "box"?} -> 202 the relays opened, the boxes left pending
//	PUT  /v1/vendor-logins/labels/{account_label}  {"name"} -> 204
//
// Who: the sign-in relay's caller (signin_relay.go): vendor_logins.manage,
// never under act-as, never an unconfirmed operator-made manager. Where:
// the enrolled pins of the workspace (a pin with a desk recipient, rdb
// 0235) and no other box (R3); a pin without one reads rejoin_needed.
//
// The ops ride B11's relay, one relay per box (spec 7.1, 7.3):
//   - login, switch, renew without a box: ONE relay on the source box (the
//     online enrolled pin whose peer path reaches the most other enrolled
//     pins, else the first online). When it reports signed_in, the hub asks
//     it to copy the login to the other enrolled pins (wire Peers, R5: hub
//     checked pins only); every online pin the copy did not reach gets its
//     own relay, every offline one a pending copy. With a box: that box only.
//   - logout: a relay on every online enrolled pin; a pending logout on the
//     offline ones. status: a relay on every online enrolled pin.
//
// A box that is back (its hello) runs its pending ops; a box the hub never
// had a sheet for is new, and takes each kind another box is signed in to.
// A copy needs an online box whose peer path reaches it; with none the hub
// posts ONE notice in #alerts that the box needs a sign-in there.
//
// The audit (rdb 0336) is one row per box per op, written by the instance
// that holds the box's socket when the box answers: the member's HUM id,
// the result word, the account label. No token, code, URL or email is
// stored (R1); the label name an admin gives is refused when it holds
// anything but letters, digits, spaces, - and _.

// The page's ops (POST {op}).
const (
	vlLogin  = "login"
	vlSwitch = "switch"
	vlRenew  = "renew"
	vlLogout = "logout"
	vlStatus = "status"
	vlCopy   = "copy"
)

var vlOps = []string{vlLogin, vlSwitch, vlRenew, vlLogout, vlStatus}

// vlFirstOp is the box op that starts a relay for a page op.
var vlFirstOp = map[string]string{vlLogin: wire.SigninOpStart, vlSwitch: wire.SigninOpStart,
	vlRenew: wire.SigninOpRenew, vlLogout: wire.SigninOpLogout, vlStatus: wire.SigninOpStatus, vlCopy: wire.SigninOpCopy}

// The box states of GET.
const (
	vlOnline       = "online"
	vlOffline      = "offline"
	vlRejoinNeeded = "rejoin_needed"
)

func (s *Server) routeVendorLogins(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/vendor-logins", s.handleVendorLogins)
	mux.HandleFunc("POST /v1/vendor-logins/{kind}", s.handleVendorLoginOp)
	mux.HandleFunc("PUT /v1/vendor-logins/labels/{account_label}", s.handleVendorLoginLabel)
	mux.HandleFunc("OPTIONS /v1/vendor-logins", s.vendorKeysPreflight)
	mux.HandleFunc("OPTIONS /v1/vendor-logins/{kind}", s.vendorKeysPreflight)
	mux.HandleFunc("OPTIONS /v1/vendor-logins/labels/{account_label}", s.vendorKeysPreflight)
}

// vlActor is the caller of a vendor-logins route, past every check.
type vlActor struct {
	tenant, hum string
	wk          store.SigninRelayWaker
	st          store.VendorLogins
}

// vendorLoginsActor: the relay's checks, then a store that keeps rdb 0336.
func (s *Server) vendorLoginsActor(w http.ResponseWriter, r *http.Request) (vlActor, bool) {
	tenant, hum, wk, ok := s.signinRelayActor(w, r)
	if !ok {
		return vlActor{}, false
	}
	st, ok := s.o.Store.(store.VendorLogins)
	if !ok {
		writeErr(w, http.StatusServiceUnavailable, "vendor_logins_unavailable", "this hub's store keeps no vendor-login audit")
		return vlActor{}, false
	}
	return vlActor{tenant: tenant, hum: hum, wk: wk, st: st}, true
}

// vlBox is one pin of the workspace.
type vlBox struct {
	box              string
	enrolled, online bool
}

// vendorLoginBoxes is every pin of tenant, by box id.
func (s *Server) vendorLoginBoxes(ctx context.Context, tenant string) ([]vlBox, error) {
	pins, err := s.o.Store.ListPins(ctx, tenant)
	if err != nil {
		return nil, err
	}
	online := s.boxesOnline(ctx, tenant)
	out := make([]vlBox, 0, len(pins))
	for _, p := range pins {
		_, enrolled := s.deskRecipient(ctx, tenant, p.BoxID)
		out = append(out, vlBox{box: p.BoxID, enrolled: enrolled, online: online[p.BoxID] || s.boxSession(tenant, p.BoxID) != nil})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].box < out[j].box })
	return out, nil
}

// vendorLoginFacts is each box's vendor-login facts: the stored sheets (the
// one view every hub instance shares), else this instance's memory.
func (s *Server) vendorLoginFacts(ctx context.Context, tenant string, boxes []vlBox) map[string]map[string]*wire.VendorLogin {
	out := map[string]map[string]*wire.VendorLogin{}
	if fs, ok := s.o.Store.(store.BoxFacts); ok {
		rows, err := fs.ListBoxFacts(ctx, tenant)
		if err == nil {
			now := s.o.Now()
			for _, r := range rows {
				var host wire.BoxHost
				if json.Unmarshal(r.Sheet, &host) == nil {
					out[r.Box] = cleanVendorLogins(host.VendorLogins, now)
				}
			}
			return out
		}
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("vendor_login.facts_unread")
	}
	for _, b := range boxes {
		out[b.box] = s.hosts.get(tenant, b.box).vendorLogins
	}
	return out
}

// keepVendorLogin keeps kind's login on (tenant, box), in memory and in the
// stored sheet, merged into what the box said before.
func (s *Server) keepVendorLogin(ctx context.Context, tenant, box, kind string, vl *wire.VendorLogin) {
	if vl = cleanVendorLogin(vl, s.o.Now()); vl == nil {
		return
	}
	f, ok := s.hosts.setVendorLogin(tenant, box, kind, vl)
	if !ok { // a box this instance holds no sheet of: read the stored ones first
		s.loadHostFacts(ctx, tenant)
		f, ok = s.hosts.setVendorLogin(tenant, box, kind, vl)
	}
	if !ok {
		f = boxFacts{reportedAt: s.o.Now(), vendorLogins: map[string]*wire.VendorLogin{kind: vl}}
		s.hosts.set(tenant, box, f)
		s.hosts.takeFresh(tenant, box) // a status answer is not a new box's first sheet
	}
	s.storeHostFacts(ctx, tenant, box, f)
}

// vlKindView is one kind's switch for this workspace.
type vlKindView struct {
	Kind     string `json:"kind"`
	SwitchOn bool   `json:"switch_on"`
}

// vlRelayView is one live relay of the workspace; URL only for its starter.
type vlRelayView struct {
	Relay     string `json:"relay"`
	Kind      string `json:"kind"`
	Op        string `json:"op"`
	State     string `json:"state"`
	Reason    string `json:"reason,omitempty"`
	URL       string `json:"url,omitempty"`
	Account   string `json:"account,omitempty"`
	ExpiresAt string `json:"expires_at"`
}

// vlPendingView is one op waiting for the box's next hello.
type vlPendingView struct {
	Kind string `json:"kind"`
	Op   string `json:"op"`
	At   string `json:"at"`
}

// vlBoxView is one pin's row. Pauses (rdb 0341, spec 192 row L5) is the
// workspace's pause of each kind on this box: running (until ahead), or the
// last lift with the seats it restarted and those it could not (until = the
// lift).
type vlBoxView struct {
	Box     string                       `json:"box"`
	State   string                       `json:"state"`
	Logins  map[string]*wire.VendorLogin `json:"logins"`
	Relays  []vlRelayView                `json:"relays"`
	Pending []vlPendingView              `json:"pending"`
	Pauses  map[string]store.KindPause   `json:"pauses"`
}

// vlAuditView is one audit row; By is the member's display name, joined
// at read time, else their HUM id.
type vlAuditView struct {
	Kind    string `json:"kind"`
	Box     string `json:"box"`
	Op      string `json:"op"`
	By      string `json:"by"`
	At      string `json:"at"`
	Result  string `json:"result"`
	Account string `json:"account,omitempty"`
}

// vendorLoginsView is GET's answer.
type vendorLoginsView struct {
	Kinds  []vlKindView      `json:"kinds"`
	Boxes  []vlBoxView       `json:"boxes"`
	Labels map[string]string `json:"labels"`
	Audit  []vlAuditView     `json:"audit"`
}

func (s *Server) handleVendorLogins(w http.ResponseWriter, r *http.Request) {
	act, ok := s.vendorLoginsActor(w, r)
	if !ok {
		return
	}
	ctx := r.Context()
	boxes, err := s.vendorLoginBoxes(ctx, act.tenant)
	labels, err2 := act.st.ListVendorLoginLabels(ctx, act.tenant)
	pend, err3 := act.st.ListVendorLoginPending(ctx, act.tenant, "")
	audit, err4 := act.st.ListVendorLoginAudit(ctx, act.tenant, store.VendorLoginAuditMax)
	if err != nil || err2 != nil || err3 != nil || err4 != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "the vendor logins were not read")
		return
	}
	v := vendorLoginsView{Kinds: []vlKindView{}, Labels: labels, Audit: s.vendorLoginAuditView(ctx, act.tenant, audit)}
	on := s.signinRelayKinds(ctx, act.tenant)
	for _, k := range store.VendorKeyKinds {
		v.Kinds = append(v.Kinds, vlKindView{Kind: k, SwitchOn: slices.Contains(on, k)})
	}
	v.Boxes = s.vendorLoginBoxViews(ctx, act, boxes, pend)
	writeJSON(w, http.StatusOK, v)
}

// vendorLoginBoxViews is GET's boxes: state, facts, live relays, pending.
func (s *Server) vendorLoginBoxViews(ctx context.Context, act vlActor, boxes []vlBox, pend []store.VendorLoginPending) []vlBoxView {
	facts := s.vendorLoginFacts(ctx, act.tenant, boxes)
	relays := s.relays.ofTenant(act.tenant, s.o.Now())
	pauses := s.vendorLoginPauses(ctx, act.tenant)
	out := make([]vlBoxView, 0, len(boxes))
	for _, b := range boxes {
		bv := vlBoxView{Box: b.box, State: vlOffline, Logins: facts[b.box], Relays: []vlRelayView{}, Pending: []vlPendingView{},
			Pauses: map[string]store.KindPause{}}
		for k, byBox := range pauses {
			if p, ok := byBox[b.box]; ok {
				bv.Pauses[k] = p
			}
		}
		switch {
		case !b.enrolled:
			bv.State = vlRejoinNeeded
		case b.online:
			bv.State = vlOnline
		}
		if bv.Logins == nil {
			bv.Logins = map[string]*wire.VendorLogin{}
		}
		for _, ri := range relays {
			if ri.box == b.box {
				bv.Relays = append(bv.Relays, ri.view(act.hum))
			}
		}
		for _, p := range pend {
			if p.Box == b.box {
				bv.Pending = append(bv.Pending, vlPendingView{Kind: p.Kind, Op: p.Op, At: p.At.UTC().Format(time.RFC3339)})
			}
		}
		out = append(out, bv)
	}
	return out
}

// vendorLoginPauses is the workspace's pauses per kind and box as stored,
// lift records included; none when its store keeps no fleet load target.
func (s *Server) vendorLoginPauses(ctx context.Context, tenant string) store.KindBoxPauses {
	fl, ok := s.o.Store.(store.FleetLoadTarget)
	if !ok {
		return nil
	}
	f, err := fl.FleetLoadOf(ctx, tenant)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("vendor logins: the box pauses were not read")
		return nil
	}
	return f.BoxPauses
}

// vendorLoginAuditView joins each row's actor to a display name.
func (s *Server) vendorLoginAuditView(ctx context.Context, tenant string, rows []store.VendorLoginAudit) []vlAuditView {
	names := map[string]string{}
	if md, ok := s.o.Store.(store.MemberDirectory); ok {
		if members, err := md.ListMembers(ctx, tenant); err == nil {
			for _, m := range members {
				names[m.HumanID] = m.DisplayName
			}
		}
	}
	out := make([]vlAuditView, 0, len(rows))
	for _, a := range rows {
		by := names[a.Actor]
		if by == "" {
			by = a.Actor
		}
		out = append(out, vlAuditView{Kind: a.Kind, Box: a.Box, Op: a.Op, By: by, At: a.At.UTC().Format(time.RFC3339),
			Result: a.Result, Account: a.AccountLabel})
	}
	return out
}

func (s *Server) handleVendorLoginLabel(w http.ResponseWriter, r *http.Request) {
	act, ok := s.vendorLoginsActor(w, r)
	if !ok {
		return
	}
	label := r.PathValue("account_label")
	var in struct {
		Name string `json:"name"`
	}
	switch {
	case !store.ValidAccountLabel(label):
		writeErr(w, http.StatusBadRequest, "bad_label", "an account label is acct-<8 hex>")
	case decodeSmall(r, &in) != nil || !store.ValidLabelName(in.Name):
		writeErr(w, http.StatusBadRequest, "bad_label_name", "a label name is 1 to 40 letters, digits, spaces, - or _")
	default:
		if err := act.st.PutVendorLoginLabel(r.Context(), act.tenant, label, in.Name, act.hum, s.o.Now()); err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "the label name was not stored")
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}
}

// relayInfo is one live relay as the fan-out reads it.
type relayInfo struct {
	id, box, kind, by, act, first string
	state, reason, url, account   string
	asked                         []string // a copy frame's hub-checked peers
	fan                           bool
	deadline                      time.Time
	pendAt                        int64 // the pending row a catch-up runs
}

// snapshot is r as a relayInfo; the caller holds p.mu.
func (r *signinRelay) snapshot(id string) relayInfo {
	first, asked := wire.SigninOpStart, []string(nil)
	if len(r.frames) > 0 {
		first, asked = r.frames[0].lane.Op, slices.Clone(r.frames[0].lane.Peers)
	}
	return relayInfo{id: id, box: r.box, kind: r.kind, by: r.by, act: r.act, first: first, asked: asked, state: r.state,
		reason: r.reason, url: r.url, account: r.account, fan: r.fan, deadline: r.deadline, pendAt: r.pendAt}
}

// info is relay id while it lives.
func (p *signinRelays) info(id string, now time.Time) (relayInfo, bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	r := p.m[id]
	if r == nil || now.After(r.deadline) {
		return relayInfo{}, false
	}
	return r.snapshot(id), true
}

// takeFinal is true the first time it is asked for relay id while it
// lives, so a box that repeats its final answer is audited and fanned out
// once (one row per box per final answer).
func (p *signinRelays) takeFinal(id string, now time.Time) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	r := p.m[id]
	if r == nil || now.After(r.deadline) || r.acted {
		return false
	}
	r.acted = true
	return true
}

// ofTenant is every live relay of tenant, oldest deadline first.
func (p *signinRelays) ofTenant(tenant string, now time.Time) []relayInfo {
	p.mu.Lock()
	defer p.mu.Unlock()
	var out []relayInfo
	for id, r := range p.m {
		if r.tenant == tenant && !now.After(r.deadline) {
			out = append(out, r.snapshot(id))
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].deadline.Before(out[j].deadline) })
	return out
}

// view is ri for the page; the vendor URL only for the person who started it.
func (ri relayInfo) view(hum string) vlRelayView {
	v := vlRelayView{Relay: ri.id, Kind: ri.kind, Op: ri.pageOp(), State: ri.state, Reason: ri.reason, Account: ri.account,
		ExpiresAt: ri.deadline.UTC().Format(time.RFC3339)}
	if ri.by == hum {
		v.URL = ri.url
	}
	return v
}

// pageOp is the page's op the relay serves: copy for a copy, login for a
// B11 sign-in.
func (ri relayInfo) pageOp() string {
	switch {
	case ri.first == wire.SigninOpCopy:
		return vlCopy
	case ri.act == "":
		return vlLogin
	}
	return ri.act
}

// vlStart is one relay to open.
type vlStart struct {
	box, kind, act, first, by string
	fan                       bool
	peers                     []string
	pendAt                    time.Time // a catch-up's pending row
}

// startVendorRelay announces s's relay to every instance; its id.
func (s *Server) startVendorRelay(ctx context.Context, tenant string, st vlStart) (string, error) {
	wk, ok := s.o.Store.(store.SigninRelayWaker)
	if !ok {
		return "", errNoRelay
	}
	ev := relayEvent{Op: wire.SigninOpStart, Relay: uid.New(), Tenant: tenant, Box: st.box, Kind: st.kind, By: st.by,
		Deadline: s.o.Now().Add(signinRelayTTL).UnixMilli(), Frame: uid.New(), First: st.first, Act: st.act,
		Fan: st.fan, Peers: st.peers}
	if !st.pendAt.IsZero() {
		ev.PendAt = st.pendAt.UnixMicro()
	}
	if err := s.announceRelay(ctx, wk, ev); err != nil {
		return "", err
	}
	s.o.Log.Info().Str("tenant", tenant).Str("box", st.box).Str("kind", st.kind).Str("op", st.first).Str("act", st.act).
		Str("relay", ev.Relay).Str("by", st.by).Msg("vendor_login.relay")
	return ev.Relay, nil
}

// errNoRelay: the store carries no relay events.
var errNoRelay = errors.New("this hub's store carries no sign-in relay")

// vlOpAnswer is POST's 202.
type vlOpAnswer struct {
	Op      string            `json:"op"`
	Kind    string            `json:"kind"`
	Source  string            `json:"source,omitempty"`
	Relays  map[string]string `json:"relays"`  // box -> relay
	Pending []string          `json:"pending"` // boxes
}

func (s *Server) handleVendorLoginOp(w http.ResponseWriter, r *http.Request) {
	act, ok := s.vendorLoginsActor(w, r)
	if !ok {
		return
	}
	kind := r.PathValue("kind")
	var in struct {
		Op  string `json:"op"`
		Box string `json:"box,omitempty"`
	}
	if decodeSmall(r, &in) != nil || !slices.Contains(vlOps, in.Op) {
		writeErr(w, http.StatusBadRequest, "bad_op", `want {"op": login, switch, renew, logout or status, "box"?}`)
		return
	}
	if !slices.Contains(store.VendorKeyKinds, kind) {
		writeErr(w, http.StatusBadRequest, "bad_kind", "not a vendor kind")
		return
	}
	if (in.Op == vlLogin || in.Op == vlSwitch || in.Op == vlRenew) && !s.signinRelayKindOn(w, r.Context(), act.tenant, kind) {
		return
	}
	targets, ok := s.vendorLoginTargets(w, r.Context(), act.tenant, in.Box)
	if !ok {
		return
	}
	ans, status, tok := s.runVendorLoginOp(r.Context(), act, kind, in.Op, in.Box != "", targets)
	if tok != "" {
		writeErr(w, status, tok, "the op was not started: "+tok)
		return
	}
	writeJSON(w, http.StatusAccepted, ans)
}

// vendorLoginTargets is the enrolled pins the op may reach: the one named
// (409 no_private_vm, box_key_not_enrolled), else all of them.
func (s *Server) vendorLoginTargets(w http.ResponseWriter, ctx context.Context, tenant, want string) ([]vlBox, bool) {
	boxes, err := s.vendorLoginBoxes(ctx, tenant)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "the workspace's boxes were not read")
		return nil, false
	}
	var out []vlBox
	for _, b := range boxes {
		if b.enrolled && (want == "" || b.box == want) {
			out = append(out, b)
		}
	}
	switch {
	case want != "" && !slices.ContainsFunc(boxes, func(b vlBox) bool { return b.box == want }):
		writeErr(w, http.StatusConflict, "no_private_vm", "this workspace has no such box")
	case len(out) == 0 && want != "":
		writeErr(w, http.StatusConflict, "box_key_not_enrolled", "this box registered no X25519 key at join, so nothing can be sealed to it")
	case len(out) == 0:
		writeErr(w, http.StatusConflict, "box_key_not_enrolled", "no box of this workspace registered an X25519 key at join")
	default:
		return out, true
	}
	return nil, false
}

// runVendorLoginOp opens the op's relays and records its pending rows; on
// a refusal, its status and token.
func (s *Server) runVendorLoginOp(ctx context.Context, act vlActor, kind, op string, named bool, targets []vlBox) (vlOpAnswer, int, string) {
	ans := vlOpAnswer{Op: op, Kind: kind, Relays: map[string]string{}, Pending: []string{}}
	var starts []vlStart
	var pend []store.VendorLoginPending
	now := s.o.Now()
	if op == vlLogin || op == vlSwitch || op == vlRenew {
		src, ok := s.vendorLoginSource(ctx, act.tenant, kind, targets)
		if !ok {
			return ans, http.StatusConflict, "box_offline"
		}
		ans.Source = src
		starts = append(starts, vlStart{box: src, kind: kind, act: op, first: vlFirstOp[op], by: act.hum, fan: !named && len(targets) > 1})
	}
	for _, b := range targets {
		switch {
		case op == vlLogout && b.online, op == vlStatus && b.online:
			starts = append(starts, vlStart{box: b.box, kind: kind, act: op, first: vlFirstOp[op], by: act.hum})
		case op == vlLogout:
			pend = append(pend, store.VendorLoginPending{Kind: kind, Box: b.box, Op: vlLogout, Actor: act.hum, At: now})
		case op != vlStatus && !named && !b.online:
			pend = append(pend, store.VendorLoginPending{Kind: kind, Box: b.box, Op: vlCopy, Actor: act.hum, At: now})
		}
	}
	if len(starts) == 0 && len(pend) == 0 {
		return ans, http.StatusConflict, "box_offline"
	}
	for _, p := range pend {
		if err := act.st.PutVendorLoginPending(ctx, act.tenant, p); err != nil {
			return ans, http.StatusInternalServerError, "internal"
		}
		ans.Pending = append(ans.Pending, p.Box)
	}
	for _, st := range starts {
		id, err := s.startVendorRelay(ctx, act.tenant, st)
		if err != nil {
			return ans, http.StatusServiceUnavailable, "signin_relay_unavailable"
		}
		ans.Relays[st.box] = id
	}
	return ans, 0, ""
}

// vendorLoginSource is the box to sign in on (spec 7.1): the online target
// whose peer path reaches the most other targets, else the first online.
func (s *Server) vendorLoginSource(ctx context.Context, tenant, kind string, targets []vlBox) (string, bool) {
	facts := s.vendorLoginFacts(ctx, tenant, targets)
	best, reach := "", -1
	for _, b := range targets {
		if !b.online {
			continue
		}
		n := 0
		if vl := facts[b.box][kind]; vl != nil {
			for _, o := range targets {
				if o.box != b.box && slices.Contains(vl.Peers, o.box) {
					n++
				}
			}
		}
		if n > reach {
			best, reach = b.box, n
		}
	}
	return best, best != ""
}

// afterSigninOut runs on the instance that holds the box's socket, once a
// report passed checkSigninOut: it keeps the box's facts, writes the audit
// row of the relay's first final answer, and moves a fan-out on (copy,
// per-box relays). A copy relay's final answer is copied or failed; a
// repeated final answer starts nothing.
func (s *Server) afterSigninOut(ctx context.Context, tenant, box, relay string, out wire.SigninRelayOutLane) {
	ri, ok := s.relays.info(relay, s.o.Now())
	if !ok {
		return
	}
	if out.State == wire.SigninStateCopied { // only the peers the hub asked this copy for (R5)
		out.Peers = slices.DeleteFunc(slices.Clone(out.Peers), func(p string) bool { return !slices.Contains(ri.asked, p) })
	}
	s.keepReportedLogin(ctx, tenant, box, ri.kind, out)
	final := []string{wire.SigninStateSignedIn, wire.SigninStateSignedOut, wire.SigninStateFailed}
	if ri.first == wire.SigninOpCopy {
		final = []string{wire.SigninStateCopied, wire.SigninStateFailed}
	}
	if !slices.Contains(final, out.State) || !s.relays.takeFinal(relay, s.o.Now()) {
		return
	}
	s.clearAnsweredPending(ctx, tenant, ri, out)
	if ri.first == wire.SigninOpCopy && ri.fan {
		s.afterFanCopy(ctx, tenant, ri, out)
	}
	s.auditVendorLogin(ctx, tenant, ri, box, out)
	if out.State == wire.SigninStateSignedIn && ri.fan {
		s.fanOutCopy(ctx, tenant, ri)
	}
}

// keepReportedLogin folds a report into the box's facts: a status answer
// whole, a sign-in or a log out as its yes / no and label.
func (s *Server) keepReportedLogin(ctx context.Context, tenant, box, kind string, out wire.SigninRelayOutLane) {
	var vl wire.VendorLogin
	if cur := s.hosts.get(tenant, box).vendorLogins[kind]; cur != nil {
		vl = *cur
	}
	switch out.State {
	case wire.SigninStateStatus:
		vl = *out.Status
	case wire.SigninStateSignedIn:
		vl.SignedIn, vl.Account = "yes", out.Account
	case wire.SigninStateSignedOut:
		vl.SignedIn, vl.Account, vl.ExpiresAt, vl.Plan = "no", "", "", ""
	case wire.SigninStateCopied:
		for _, p := range out.Peers {
			s.keepVendorLogin(ctx, tenant, p, kind, &wire.VendorLogin{SignedIn: "yes", Account: out.Account})
		}
		return
	default:
		return
	}
	s.keepVendorLogin(ctx, tenant, box, kind, &vl)
}

// auditVendorLogin writes one row per box of a final answer: a copy's per
// reached peer, every other op's for the box itself. A relay with no
// member behind it (a catch-up with no sign-in on record) is logged only.
func (s *Server) auditVendorLogin(ctx context.Context, tenant string, ri relayInfo, box string, out wire.SigninRelayOutLane) {
	st, ok := s.o.Store.(store.VendorLogins)
	op := ri.pageOp()
	if !ok || op == vlStatus {
		return
	}
	result := out.State
	if out.State == wire.SigninStateFailed && store.ValidLoginResult(out.Reason) {
		result = out.Reason
	}
	boxes := []string{box}
	if out.State == wire.SigninStateCopied {
		boxes = out.Peers
	}
	for _, b := range boxes {
		a := store.VendorLoginAudit{Kind: ri.kind, Box: b, Op: op, Actor: ri.by, Result: result, AccountLabel: out.Account, At: s.o.Now()}
		if err := st.AddVendorLoginAudit(ctx, tenant, a); err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", b).Str("kind", ri.kind).Str("op", op).Msg("vendor_login.audit_not_written")
		}
	}
}

// fanOutCopy asks the source box to copy its new login to every other
// enrolled pin of the workspace (R5: the hub's pin list, no other box).
func (s *Server) fanOutCopy(ctx context.Context, tenant string, ri relayInfo) {
	boxes, err := s.vendorLoginBoxes(ctx, tenant)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("vendor_login.copy_boxes_unread")
		return
	}
	var peers []string
	for _, b := range boxes {
		if b.enrolled && b.box != ri.box {
			peers = append(peers, b.box)
		}
	}
	if len(peers) == 0 {
		return
	}
	_, err = s.startVendorRelay(ctx, tenant, vlStart{box: ri.box, kind: ri.kind, act: ri.act, first: wire.SigninOpCopy,
		by: ri.by, fan: true, peers: peers})
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", ri.box).Msg("vendor_login.copy_not_started")
	}
}

// clearAnsweredPending drops the pending row a catch-up relay ran, once
// the box answered it done (R7 N4): a logout's signed_out, a copy that
// reached the box. Only the row put at that time: a newer op stays, and a
// failed answer keeps the row for the box's next hello.
func (s *Server) clearAnsweredPending(ctx context.Context, tenant string, ri relayInfo, out wire.SigninRelayOutLane) {
	st, ok := s.o.Store.(store.VendorLogins)
	if !ok || ri.pendAt == 0 {
		return
	}
	box := ri.box
	switch {
	case ri.first == wire.SigninOpLogout && out.State == wire.SigninStateSignedOut:
	case ri.first == wire.SigninOpCopy && out.State == wire.SigninStateCopied && len(ri.asked) == 1 && slices.Contains(out.Peers, ri.asked[0]):
		box = ri.asked[0]
	default:
		return
	}
	if err := st.DeleteVendorLoginPending(ctx, tenant, ri.kind, box, time.UnixMicro(ri.pendAt)); err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Str("kind", ri.kind).Msg("vendor_login.pending_not_cleared")
	}
}

// afterFanCopy opens a per-box relay on every online enrolled pin the copy
// did not reach, and a pending copy for every offline one (spec 7.1 step 3).
func (s *Server) afterFanCopy(ctx context.Context, tenant string, ri relayInfo, out wire.SigninRelayOutLane) {
	if out.State != wire.SigninStateCopied && out.State != wire.SigninStateFailed {
		return
	}
	boxes, err := s.vendorLoginBoxes(ctx, tenant)
	st, ok := s.o.Store.(store.VendorLogins)
	if err != nil || !ok {
		return
	}
	for _, b := range boxes {
		if !b.enrolled || b.box == ri.box || slices.Contains(out.Peers, b.box) {
			continue
		}
		if !b.online {
			p := store.VendorLoginPending{Kind: ri.kind, Box: b.box, Op: vlCopy, Actor: ri.by, At: s.o.Now()}
			if err := st.PutVendorLoginPending(ctx, tenant, p); err != nil {
				s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", b.box).Msg("vendor_login.pending_not_stored")
			}
			continue
		}
		first := vlFirstOp[ri.act]
		if ri.act == "" {
			first = wire.SigninOpStart
		}
		if _, err := s.startVendorRelay(ctx, tenant, vlStart{box: b.box, kind: ri.kind, act: ri.act, first: first, by: ri.by}); err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", b.box).Msg("vendor_login.relay_not_started")
		}
	}
}

// vendorLoginCatchUp runs on a role=box hello (spec 7.3): the box's
// pending ops, and for a new box every kind another box is signed in to.
// Nothing for a box that is not an enrolled pin. A pending row stays until
// the box answers its relay done (clearAnsweredPending); only a copy that
// found no source (the notice) drops it here.
func (s *Server) vendorLoginCatchUp(ctx context.Context, tenant, box string) {
	fresh := s.hosts.takeFresh(tenant, box)
	st, ok := s.o.Store.(store.VendorLogins)
	if _, enrolled := s.deskRecipient(ctx, tenant, box); !ok || !enrolled {
		return
	}
	pend, err := st.ListVendorLoginPending(ctx, tenant, box)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Msg("vendor_login.pending_unread")
		return
	}
	for _, p := range pend {
		relayed := true
		if p.Op == vlLogout {
			_, err = s.startVendorRelay(ctx, tenant, vlStart{box: box, kind: p.Kind, act: vlLogout, first: wire.SigninOpLogout,
				by: p.Actor, pendAt: p.At})
		} else {
			relayed, err = s.catchUpCopy(ctx, tenant, box, p.Kind, p.Actor, p.At)
		}
		if err == nil && !relayed {
			err = st.DeleteVendorLoginPending(ctx, tenant, p.Kind, box, p.At)
		}
		if err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Str("kind", p.Kind).Msg("vendor_login.catch_up_failed")
		}
	}
	if fresh && len(pend) == 0 {
		s.newBoxCatchUp(ctx, tenant, box, st)
	}
}

// newBoxCatchUp: every kind another box of the workspace is signed in to
// reaches the new box by a copy, else by the one notice. The copy runs for
// the member whose sign-in is on record last.
func (s *Server) newBoxCatchUp(ctx context.Context, tenant, box string, st store.VendorLogins) {
	boxes, err := s.vendorLoginBoxes(ctx, tenant)
	if err != nil {
		return
	}
	audit, _ := st.ListVendorLoginAudit(ctx, tenant, store.VendorLoginAuditMax)
	facts := s.vendorLoginFacts(ctx, tenant, boxes)
	for _, kind := range store.VendorKeyKinds {
		if !slices.ContainsFunc(boxes, func(b vlBox) bool { return b.box != box && signedIn(facts[b.box][kind]) }) {
			continue
		}
		by := ""
		for _, a := range audit {
			if a.Kind == kind && a.Result == wire.SigninStateSignedIn {
				by = a.Actor
				break
			}
		}
		if _, err := s.catchUpCopy(ctx, tenant, box, kind, by, time.Time{}); err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Str("kind", kind).Msg("vendor_login.catch_up_failed")
		}
	}
}

func signedIn(vl *wire.VendorLogin) bool { return vl != nil && vl.SignedIn == "yes" }

// catchUpCopy copies kind's login to box from an online enrolled pin that
// is signed in and whose peer path reaches box (true: a relay runs, for the
// pending row put at pendAt, if any); with none it posts the one notice
// for (box, kind) of the day.
func (s *Server) catchUpCopy(ctx context.Context, tenant, box, kind, by string, pendAt time.Time) (bool, error) {
	boxes, err := s.vendorLoginBoxes(ctx, tenant)
	if err != nil {
		return false, err
	}
	facts := s.vendorLoginFacts(ctx, tenant, boxes)
	for _, b := range boxes {
		vl := facts[b.box][kind]
		if b.box == box || !b.enrolled || !b.online || !signedIn(vl) || !slices.Contains(vl.Peers, box) {
			continue
		}
		_, err := s.startVendorRelay(ctx, tenant, vlStart{box: b.box, kind: kind, act: vlCopy, first: wire.SigninOpCopy,
			by: by, peers: []string{box}, pendAt: pendAt})
		return err == nil, err
	}
	day := s.o.Now().UTC().Format("2006-01-02")
	body := "`" + box + "` is back: `" + kind + "` needs a sign-in there. Settings, AI vendors: /tenant-settings/ai-vendors"
	return false, s.postFleetAlert(ctx, tenant, uid.FromSeed("vendor-login-notice/"+tenant+"/"+box+"/"+kind+"/"+day), body)
}
