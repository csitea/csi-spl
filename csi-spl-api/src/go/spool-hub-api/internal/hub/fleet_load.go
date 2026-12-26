package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The fleet load target (rdb 0118; owner HUM-10, t1 c13e8023 msg 5fa43972:
// "this setting should be configurable from the spool-hub instance only in
// every cloud instance"): the band a box's load should stay in (% of cores,
// load5 / cpus) and the order the boxes take new agent lanes. It is the
// instance's setting, kept on the operator workspace's row (rdb 0116), so
// the routes are the operator workspace routes' rule: a member SESSION
// whose active workspace is the operator workspace AND whose role there is
// admin (operatorActor); everyone else gets 403 operator.workspaces. The
// same two doors also take the instance's operator service account (a Bearer
// id token, operatorAuth, as POST /v1/operator/invites), so a named action
// (csi-spl-orc do_spl_hub_agent_kinds) sets it with no member session.
//
//	GET   /v1/operator/fleet-load   the target in force, what is stored, the defaults
//	PATCH /v1/operator/fleet-load   {low?, high?, box_order?, boxes?, agent_kinds_off?, agent_kinds_paused?,
//	                                 runner_cpu_pct?, ci_overflow?, runner_cpus?, slots?, ordered_by?, ordered_via?};
//	                                 null resets one to the default
//
// boxes (rdb 0134, owner HUM-10 t1 29b19f85: "target hw load per box") is
// {"<box>": {"low": n, "high": n}}: that box's own band, overriding low /
// high for it only. A PATCH replaces the whole map; null or {} resets it.
// A band may carry an aim (owner HUM-10, t1 f456ecd5 msg 61cd77e7), low <=
// aim <= high: the level the box pick aims to keep that box at.
//
// agent_kinds_off (rdb 0149, owner HUM-10 t1 41fa1f2d: "a setting to disable
// certain type of ai agents") is the kinds no box starts a new lane of
// (claude, grok, agy, qwen, mistral, codex); a PATCH replaces the set, never with every kind.
// agent_kinds_paused is {"<kind>": {until, reason, box}}: a timed pause a box
// reported (lane_op fleet_load_pause) when a lane of that kind hit its usage
// limit; a PATCH {"agent_kinds_paused": {"<kind>": null}} lifts one. Every
// answer carries only the pauses still running.
//
// runner_cpu_pct (rdb 0152, owner HUM-10 t1 338e5258 b3573121: "there will
// be always some 20% extra capacity") is the % of a box's cores CI runners
// plus agents may use, 1..100, default 80; a box's band may carry its own
// (boxes.<box>.runner_cpu_pct), read by csi-spl-orc
// do_apply_gh_runner_cpu_budget as .boxes[<box>].runner_cpu_pct // .runner_cpu_pct.
//
// ci_overflow and runner_cpus (rdb 0185, owner HUM-10 t1 f67e3656 d4ba4b17
// 70480eb3 61cd35bc: "configurable to be put on or off, and the number of
// cpus should also be configurable"): ci_overflow (default true) lets CI
// overflow to the box runners when the hosted runners are overwhelmed,
// fleet-wide only; runner_cpus is the cores those runners may take, 0..256,
// default 0 = no count (the box's cnf share), fleet-wide and per box
// (boxes.<box>.runner_cpus), read as .boxes[<box>].runner_cpus // .runner_cpus.
//
// slots (rdb 0362, spec 074 section 14; owner HUM-10, t1 39155c5f msg
// 400721ab: "at least 2 time slots from 08:00 till 20:00 and from 20:00 till
// 08:00") is [{name, from, to, low?, high?, runner_cpu_pct?, runner_cpus?,
// boxes?}], "HH:MM" UTC, tiling the day; a value a slot leaves out is the
// single band's. A PATCH replaces the list; null or [] resets it. The admin
// door answers the single band at the top and slot = the slot in force now;
// the box door (fleet_load_get) answers the band IN FORCE: the slot's values
// laid over the single band (store.FleetLoad.InSlot), so every box reader
// takes the band of the current slot with no change of its own.
//
// Box side, over the authenticated hello on a one-shot role=cli session (the
// `spool lane` path), any box of any workspace of the instance, read only:
//
//	lane_op fleet_load_get      the target in force (what `spool fleet-load get` prints)
//	lane_op fleet_load_pause    {kind, until, reason}: pause that kind on THIS box of
//	                            THIS workspace until then (at most store.MaxKindPause
//	                            ahead); answers the target
//	lane_op fleet_load_unpause  {kind, restarted?, skipped?}: lift that pause; a lift
//	                            that reports its seat restarts keeps them for the AI
//	                            vendors page (GET /v1/vendor-logins); answers the target
//
// agent_kind_box_pauses (rdb 0341, spec 192 row L5, section 6.2) is
// {"<kind>": {"<box>": {until, reason, box}}}: the caller's workspace's
// running pauses per kind and box. A box sets and lifts only its own entry,
// keyed by (the session's workspace, kind, the session's box): a switch on
// one box never lifts a pause another box still needs (R8), and one
// workspace never lifts or sets another's (R10). For the operator workspace
// the hub also keeps agent_kinds_paused, the rdb 0149 view, as each kind's
// latest live box pause, for the box readers not moved over yet (plan 2.4
// N3). The admin's lift of agent_kinds_paused.<kind> lifts that kind on
// every box; agent_kind_box_pauses {"<kind>": {"<box>": null}} lifts one box.
//
// The hub stores the target and enforces nothing; the box's spawn gate
// (csi-spl-orc do_spl_box_pick) reads it and places or holds a new lane.

func (s *Server) routeFleetLoad(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/operator/fleet-load", s.handleFleetLoad)
	mux.HandleFunc("PATCH /v1/operator/fleet-load", s.handlePatchFleetLoad)
	mux.HandleFunc("OPTIONS /v1/operator/fleet-load", s.operatorWorkspacesPreflight)
}

// fleetLoadBody is the answer of every door. Source is "hub" when the
// operator workspace's row was read, "default" when this hub names none.
type fleetLoadBody struct {
	store.FleetLoad
	Source   string                 `json:"source"`
	Stored   *store.FleetLoadStored `json:"stored,omitempty"`
	Defaults *store.FleetLoad       `json:"defaults,omitempty"`
}

func (s *Server) fleetLoadStore(w http.ResponseWriter) (store.FleetLoadTarget, bool) {
	fl, ok := s.o.Store.(store.FleetLoadTarget)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no fleet load target")
	}
	return fl, ok
}

func adminFleetLoadBody(f store.FleetLoadStored) fleetLoadBody {
	d := store.DefaultFleetLoad()
	if f.BoxOrder == nil {
		f.BoxOrder = []string{}
	}
	if f.Boxes == nil {
		f.Boxes = map[string]store.BoxBand{}
	}
	return fleetLoadBody{FleetLoad: f.Effective(), Source: "hub", Stored: &f, Defaults: &d}
}

// live is b with only the pauses still running at now, in force and stored,
// and Slot naming the slot that holds now.

func (b fleetLoadBody) live(now time.Time) fleetLoadBody {
	b.FleetLoad = b.FleetLoad.LivePauses(now)
	if sl, ok := store.SlotAt(b.Slots, now); ok {
		b.Slot = sl.Name
	}
	if b.Stored != nil {
		st := *b.Stored
		st.Paused = b.FleetLoad.Paused
		b.Stored = &st
	}
	return b
}

// fleetLoadCaller is who may use the doors: the operator service account
// (a Bearer id token: operatorAuth) or the operator workspace's admin (a
// member session: operatorActor). It answers the operator workspace, the
// admin (nil for the service account) and who called; it writes the refusal.
func (s *Server) fleetLoadCaller(w http.ResponseWriter, r *http.Request) (string, *opActor, string, bool) {
	if !strings.HasPrefix(strings.TrimSpace(r.Header.Get("Authorization")), "Bearer ") {
		a, ok := s.operatorActor(w, r)
		return a.tenant, &a, a.hum, ok
	}
	email, ok := s.operatorAuth(w, r)
	if !ok {
		return "", nil, "", false
	}
	op, err := s.operatorTenant(r.Context())
	switch {
	case err != nil:
		writeErr(w, http.StatusServiceUnavailable, "unavailable", "the operator workspace was not read")
		return "", nil, "", false
	case op == "":
		writeErr(w, http.StatusNotFound, "not_found", "this hub names no operator workspace")
		return "", nil, "", false
	}
	return op, nil, email, true
}

// GET /v1/operator/fleet-load
func (s *Server) handleFleetLoad(w http.ResponseWriter, r *http.Request) {
	tenant, a, _, ok := s.fleetLoadCaller(w, r)
	if !ok {
		return
	}
	fl, ok := s.fleetLoadStore(w)
	if !ok {
		return
	}
	f, err := fl.FleetLoadOf(r.Context(), tenant)
	if err == nil {
		f, err = s.lockKeepFleetLoad(r.Context(), tenant, opHum(a), f) // the box owner lock (path 10b, row B5)
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "fleet load target unavailable")
		return
	}
	writeJSON(w, http.StatusOK, adminFleetLoadBody(f).live(s.o.Now()))
}

// fleetLoadPatchReq is PATCH /v1/operator/fleet-load: an absent field is
// left, a JSON null resets it to the default.
type fleetLoadPatchReq struct {
	Low      json.RawMessage `json:"low"`
	High     json.RawMessage `json:"high"`
	BoxOrder json.RawMessage `json:"box_order"`
	Boxes    json.RawMessage `json:"boxes"`
	KindsOff json.RawMessage `json:"agent_kinds_off"`
	Paused   json.RawMessage `json:"agent_kinds_paused"`
	// BoxPaused (rdb 0341): lifts only, {"<kind>": {"<box>": null}}.
	BoxPaused json.RawMessage `json:"agent_kind_box_pauses"`
	CPUPct    json.RawMessage `json:"runner_cpu_pct"`
	Overflow  json.RawMessage `json:"ci_overflow"`
	CPUs      json.RawMessage `json:"runner_cpus"`
	Slots     json.RawMessage `json:"slots"` // rdb 0362
	// OrderedBy / OrderedVia: who ordered a change and who carried it, for
	// the record (a HUM-* id; an agent or channel, at most 64 characters).
	OrderedBy  string `json:"ordered_by"`
	OrderedVia string `json:"ordered_via"`
}

const badFleetLoad = "low is 1..99 and high 2..100 (% of cores) with low < high; box_order is distinct box ids ([a-z0-9-], up to 32 each), at most 32; boxes maps up to 32 box ids to {low, high, aim?} with the same ranges and low <= aim <= high; agent_kinds_off is distinct kinds of claude, grok, agy, qwen, mistral, codex, never all six; agent_kinds_paused maps a kind to null (lift its pause on every box); agent_kind_box_pauses maps a kind to {box: null} (lift one box's); runner_cpu_pct is 1..100 (% of cores), fleet-wide or per box in boxes; ci_overflow is true or false; runner_cpus is 0..256 (cores, 0 = the cnf share), fleet-wide or per box in boxes; slots is 2..6 distinct {name, from, to} (\"HH:MM\" UTC) that tile the day without overlap, each with optional low, high, runner_cpu_pct, runner_cpus and boxes in the same ranges, low < high in each slot"

// patch turns the request into a store patch; ok=false: a field is not
// its JSON type.
func (q fleetLoadPatchReq) patch() (store.FleetLoadPatch, bool) {
	var p store.FleetLoadPatch
	for _, f := range []struct {
		raw    json.RawMessage
		set    *bool
		decode func(json.RawMessage) bool
	}{
		{q.Low, &p.LowSet, decodeInto(&p.Low)},
		{q.High, &p.HighSet, decodeInto(&p.High)},
		{q.BoxOrder, &p.OrderSet, decodeInto(&p.BoxOrder)},
		{q.Boxes, &p.BoxesSet, func(raw json.RawMessage) bool { return decodeBoxBands(raw, &p.Boxes) }},
		{q.KindsOff, &p.KindsOffSet, decodeInto(&p.AgentKindsOff)},
		{q.CPUPct, &p.RunnerCPUSet, decodeInto(&p.RunnerCPUPct)},
		{q.Overflow, &p.CIOverflowSet, decodeInto(&p.CIOverflow)},
		{q.CPUs, &p.RunnerCPUsSet, decodeInto(&p.RunnerCPUs)},
		{q.Slots, &p.SlotsSet, func(raw json.RawMessage) bool { return decodeSlots(raw, &p.Slots) }},
	} {
		if f.raw == nil {
			continue
		}
		*f.set = true
		if !isJSONNull(f.raw) && !f.decode(f.raw) {
			return p, false
		}
	}
	ok := q.liftKindPauses(&p) && q.liftBoxPauses(&p)
	return p, ok
}

// isJSONNull: raw is the JSON null, which resets a field to its default.
func isJSONNull(raw json.RawMessage) bool { return string(bytes.TrimSpace(raw)) == "null" }

// decodeInto is a decoder of one plain JSON value into dst; false: raw is
// not dst's JSON type.
func decodeInto[T any](dst *T) func(json.RawMessage) bool {
	return func(raw json.RawMessage) bool { return json.Unmarshal(raw, dst) == nil }
}

// liftKindPauses reads agent_kinds_paused {"<kind>": null} into p: the admin
// only lifts a pause here, on every box (rdb 0341); a box sets one
// (fleet_load_pause). false: not that shape.
func (q fleetLoadPatchReq) liftKindPauses(p *store.FleetLoadPatch) bool {
	if q.Paused == nil || isJSONNull(q.Paused) {
		return true
	}
	var m map[string]json.RawMessage
	if json.Unmarshal(q.Paused, &m) != nil {
		return false
	}
	p.Pauses = make(map[string]*store.KindPause, len(m))
	for k, v := range m {
		if !isJSONNull(v) || !slices.Contains(store.AgentKinds, k) {
			return false
		}
		p.Pauses[k] = nil
		p.BoxPauses = liftBox(p.BoxPauses, k, store.AllBoxes)
	}
	return true
}

// liftBoxPauses reads agent_kind_box_pauses {"<kind>": {"<box>": null}}
// into p: the admin lifts one box's pause; false: not that shape.
func (q fleetLoadPatchReq) liftBoxPauses(p *store.FleetLoadPatch) bool {
	if q.BoxPaused == nil || isJSONNull(q.BoxPaused) {
		return true
	}
	var m map[string]map[string]json.RawMessage
	if json.Unmarshal(q.BoxPaused, &m) != nil {
		return false
	}
	for k, boxes := range m {
		if !slices.Contains(store.AgentKinds, k) {
			return false
		}
		for b, v := range boxes {
			if !isJSONNull(v) || !store.FleetNameRe.MatchString(b) {
				return false
			}
			p.BoxPauses = liftBox(p.BoxPauses, k, b)
		}
	}
	return true
}

// liftBox is m with (kind, box) lifted.
func liftBox(m map[string]map[string]*store.KindPause, kind, box string) map[string]map[string]*store.KindPause {
	if m == nil {
		m = map[string]map[string]*store.KindPause{}
	}
	if m[kind] == nil {
		m[kind] = map[string]*store.KindPause{}
	}
	m[kind][box] = nil
	return m
}

// decodeBoxBands is a strict read of the boxes map: each band carries both
// marks as integers, an optional aim (at least 1; the store checks low..high),
// an optional runner_cpu_pct 1..100 (rdb 0152), an
// optional runner_cpus (rdb 0185; the store checks 0..256) and nothing else,
// so a typo is a 400, not a 0.
func decodeBoxBands(raw json.RawMessage, out *map[string]store.BoxBand) bool {
	var m map[string]map[string]json.RawMessage
	if json.Unmarshal(raw, &m) != nil {
		return false
	}
	*out = make(map[string]store.BoxBand, len(m))
	for box, f := range m {
		var b store.BoxBand
		n := 2
		if aim, ok := f["aim"]; ok {
			n++
			if json.Unmarshal(aim, &b.Aim) != nil || b.Aim < 1 {
				return false
			}
		}
		if cpu, ok := f["runner_cpu_pct"]; ok {
			n++
			if json.Unmarshal(cpu, &b.RunnerCPUPct) != nil || b.RunnerCPUPct < 1 {
				return false
			}
		}
		if cpus, ok := f["runner_cpus"]; ok {
			n++
			if json.Unmarshal(cpus, &b.RunnerCPUs) != nil {
				return false
			}
		}
		if len(f) != n || json.Unmarshal(f["low"], &b.Low) != nil || json.Unmarshal(f["high"], &b.High) != nil {
			return false
		}
		(*out)[box] = b
	}
	return true
}

// boxBandsAudit is the boxes map as one sorted "box=low..high[~aim][/cpu][:cpus]"
// string (cpu = runner_cpu_pct, cpus = runner_cpus).
func boxBandsAudit(m map[string]store.BoxBand) string {
	parts := make([]string, 0, len(m))
	for box, b := range m {
		part := box + "=" + strconv.Itoa(b.Low) + ".." + strconv.Itoa(b.High)
		if b.Aim != 0 {
			part += "~" + strconv.Itoa(b.Aim)
		}
		if b.RunnerCPUPct != 0 {
			part += "/" + strconv.Itoa(b.RunnerCPUPct)
		}
		if b.RunnerCPUs != 0 {
			part += ":" + strconv.Itoa(b.RunnerCPUs)
		}
		parts = append(parts, part)
	}
	slices.Sort(parts)
	return strings.Join(parts, ",")
}

// PATCH /v1/operator/fleet-load
func (s *Server) handlePatchFleetLoad(w http.ResponseWriter, r *http.Request) {
	tenant, a, by, ok := s.fleetLoadCaller(w, r)
	if !ok {
		return
	}
	fl, ok := s.fleetLoadStore(w)
	if !ok {
		return
	}
	var q fleetLoadPatchReq
	if !decodeMembers(w, r, &q) {
		return
	}
	p, ok := q.patch()
	if !ok {
		writeErr(w, http.StatusBadRequest, "bad_setting", badFleetLoad)
		return
	}
	if (q.OrderedBy != "" && !humanIDRe.MatchString(q.OrderedBy)) || len(q.OrderedVia) > 64 {
		writeErr(w, http.StatusBadRequest, "bad_setting", "ordered_by is a HUM-* id; ordered_via at most 64 characters")
		return
	}
	if rf := s.fleetLoadLockRefusal(r.Context(), fl, tenant, opHum(a), p); rf != nil {
		writeLockRefusal(w, rf) // the box owner lock (path 10b, row B5)
		return
	}
	p.Now, p.LegacyFromBoxes = s.o.Now(), true
	f, err := fl.SetFleetLoad(r.Context(), tenant, p)
	switch {
	case errors.Is(err, store.ErrBadFleetLoad):
		writeErr(w, http.StatusBadRequest, "bad_setting", badFleetLoad)
		return
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "fleet load target not saved")
		return
	}
	out := adminFleetLoadBody(f).live(p.Now)
	e := out.FleetLoad
	detail := map[string]any{"setting": "fleet_load",
		"low": e.Low, "high": e.High, "box_order": strings.Join(e.BoxOrder, ","), "boxes": boxBandsAudit(e.Boxes),
		"agent_kinds_off": strings.Join(e.AgentKindsOff, ","), "agent_kinds_paused": pausesAudit(e.Paused), "runner_cpu_pct": e.RunnerCPUPct,
		"ci_overflow": e.CIOverflow, "runner_cpus": e.RunnerCPUs, "slots": slotsAudit(e.Slots), "ordered_by": q.OrderedBy, "ordered_via": q.OrderedVia}
	if a != nil {
		s.opAudit(r, *a, tenant, store.AuditUpdate, detail)
	} else {
		s.o.Log.Info().Str("tenant", tenant).Str("operator", by).Interface("detail", detail).Msg("operator.fleet_load")
	}
	writeJSON(w, http.StatusOK, out)
}

// pausesAudit is the live pauses as one sorted "kind<until" string.
func pausesAudit(m map[string]store.KindPause) string {
	parts := make([]string, 0, len(m))
	for k, p := range m {
		parts = append(parts, k+"<"+p.Until.UTC().Format(time.RFC3339))
	}
	slices.Sort(parts)
	return strings.Join(parts, ",")
}

// isFleetLoadLaneOp routes a lane frame to onFleetLoadLane.
func isFleetLoadLaneOp(op string) bool { return strings.HasPrefix(op, "fleet_load_") }

// onFleetLoadLane answers a fleet_load lane frame; the reply rides the lane
// field of a lane frame, as the lane map's does.
func (s *Server) onFleetLoadLane(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "a lane frame needs msg_id (a UUID) to pair the reply")
		return
	}
	var out fleetLoadBody
	var ae *issueErr
	switch f.LaneOp {
	case "fleet_load_get":
		out, ae = s.fleetLoadInForce(ctx, x)
	case "fleet_load_pause":
		out, ae = s.fleetLoadPause(ctx, x, f.Lane)
	case "fleet_load_unpause":
		out, ae = s.fleetLoadUnpause(ctx, x, f.Lane)
	default:
		x.fail(ctx, id, "bad_frame", http.StatusBadRequest, "lane_op must be fleet_load_get, fleet_load_pause or fleet_load_unpause")
		return
	}
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TLane, MsgID: id, LaneOp: f.LaneOp, Fleet: f.Fleet, Lane: raw}) //nolint:errcheck
}

// fleetLoadInForce is the instance's target, the operator workspace's row,
// or the defaults (source "default") when this hub names no operator
// workspace or its store keeps no target; with the box x's own workspace's
// running pauses per kind and box (rdb 0341).
func (s *Server) fleetLoadInForce(ctx context.Context, x *session) (fleetLoadBody, *issueErr) {
	def := fleetLoadBody{FleetLoad: store.DefaultFleetLoad(), Source: "default"}
	fl, ok := s.o.Store.(store.FleetLoadTarget)
	if !ok {
		return def, nil
	}
	op, err := s.operatorTenant(ctx)
	if err != nil {
		return fleetLoadBody{}, &issueErr{http.StatusServiceUnavailable, "unavailable", "the operator workspace was not read"}
	}
	out := def
	if op != "" {
		f, err := fl.FleetLoadOf(ctx, op)
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", op).Msg("fleet load target (box)")
			return fleetLoadBody{}, &issueErr{http.StatusInternalServerError, "internal", "fleet load target unavailable"}
		}
		out = fleetLoadBody{FleetLoad: f.Effective().InSlot(s.o.Now()), Source: "hub"}
	}
	if x.tenant != op {
		own, err := fl.FleetLoadOf(ctx, x.tenant)
		if err != nil && !errors.Is(err, store.ErrNotFound) {
			s.o.Log.Error().Err(err).Str("tenant", x.tenant).Msg("fleet load box pauses (box)")
			return fleetLoadBody{}, &issueErr{http.StatusInternalServerError, "internal", "fleet load target unavailable"}
		}
		out.BoxPauses = own.Effective().BoxPauses
	}
	out.FleetLoad = out.FleetLoad.LivePauses(s.o.Now())
	return out, nil
}

// boxPauseReq is the lane of fleet_load_pause and fleet_load_unpause.
type boxPauseReq struct {
	Kind      string    `json:"kind"`
	Until     time.Time `json:"until"`
	Reason    string    `json:"reason"`
	Restarted *int      `json:"restarted"`
	Skipped   []string  `json:"skipped"`
}

// fleetLoadPause is lane_op fleet_load_pause: the box x reports that a lane
// of {kind} hit its usage limit, or that its login is gone; x skips that
// kind until {until} (RFC 3339, in the future, at most store.MaxKindPause
// ahead). It writes (x's workspace, kind, x's box) only (rdb 0341) and
// answers the target in force after it.
func (s *Server) fleetLoadPause(ctx context.Context, x *session, raw json.RawMessage) (fleetLoadBody, *issueErr) {
	var q boxPauseReq
	now := s.o.Now()
	if !decodeBoxPause(raw, &q) || !q.Until.After(now) || q.Until.After(now.Add(store.MaxKindPause)) ||
		q.Restarted != nil || q.Skipped != nil {
		return fleetLoadBody{}, &issueErr{http.StatusBadRequest, "bad_frame",
			"lane must be {kind: claude|grok|agy|qwen|mistral|codex, until: RFC 3339 within 8 days, reason}"}
	}
	pause := &store.KindPause{Until: q.Until.UTC(), Reason: q.Reason, Box: x.box}
	out, ae := s.setBoxPause(ctx, x, q.Kind, pause, now)
	if ae == nil {
		s.o.Log.Info().Str("tenant", x.tenant).Str("kind", q.Kind).Str("box", x.box).Time("until", pause.Until).Msg("agent kind paused on the box")
	}
	return out, ae
}

// fleetLoadUnpause is lane_op fleet_load_unpause: the box x lifts its own
// pause of {kind} (spec 192 6.2 item 3: its new login probes ok). With
// {restarted, skipped} the lift stays as a record of the seats it restarted
// and those it could not; without, the entry goes.
func (s *Server) fleetLoadUnpause(ctx context.Context, x *session, raw json.RawMessage) (fleetLoadBody, *issueErr) {
	var q boxPauseReq
	now := s.o.Now()
	if !decodeBoxPause(raw, &q) || !q.Until.IsZero() || q.Reason != "" {
		return fleetLoadBody{}, &issueErr{http.StatusBadRequest, "bad_frame",
			"lane must be {kind: claude|grok|agy|qwen|mistral|codex, restarted?: 0..999, skipped?: [agent ids]}"}
	}
	var lift *store.KindPause
	if q.Restarted != nil || q.Skipped != nil {
		lift = &store.KindPause{Until: now.UTC(), Reason: "switched", Box: x.box, Restarted: q.Restarted, Skipped: q.Skipped}
	}
	out, ae := s.setBoxPause(ctx, x, q.Kind, lift, now)
	if ae == nil {
		s.o.Log.Info().Str("tenant", x.tenant).Str("kind", q.Kind).Str("box", x.box).Msg("agent kind pause lifted on the box")
	}
	return out, ae
}

// decodeBoxPause is a strict read of a box pause lane with a known kind.
func decodeBoxPause(raw json.RawMessage, q *boxPauseReq) bool {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	return dec.Decode(q) == nil && slices.Contains(store.AgentKinds, q.Kind)
}

// setBoxPause writes (x.tenant, kind, x.box), nil = lifted; the operator
// workspace's rdb 0149 view follows it (LegacyFromBoxes).
func (s *Server) setBoxPause(ctx context.Context, x *session, kind string, p *store.KindPause, now time.Time) (fleetLoadBody, *issueErr) {
	fl, ok := s.o.Store.(store.FleetLoadTarget)
	if !ok {
		return fleetLoadBody{}, &issueErr{http.StatusNotImplemented, "unsupported", "this hub's store keeps no fleet load target"}
	}
	if !store.FleetNameRe.MatchString(x.box) {
		return fleetLoadBody{}, &issueErr{http.StatusConflict, "conflict", "this session names no box: no box pause to set"}
	}
	op, err := s.operatorTenant(ctx)
	if err != nil {
		return fleetLoadBody{}, &issueErr{http.StatusServiceUnavailable, "unavailable", "the operator workspace was not read"}
	}
	_, err = fl.SetFleetLoad(ctx, x.tenant, store.FleetLoadPatch{Now: now, LegacyFromBoxes: x.tenant == op,
		BoxPauses: map[string]map[string]*store.KindPause{kind: {x.box: p}}})
	switch {
	case errors.Is(err, store.ErrBadFleetLoad):
		return fleetLoadBody{}, &issueErr{http.StatusBadRequest, "bad_frame", "the reason is at most 200 characters, at most 64 skipped agent ids, restarted 0..999"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Str("box", x.box).Msg("fleet load box pause (box)")
		return fleetLoadBody{}, &issueErr{http.StatusInternalServerError, "internal", "the pause was not stored"}
	}
	return s.fleetLoadInForce(ctx, x)
}
