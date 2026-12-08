package store

import (
	"context"
	"encoding/json"
	"errors"
	"maps"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

// The fleet load target (rdb 0118, owner HUM-10 t1 c13e8023): the band a
// box's load should stay in (% of cores, load5 / cpus) and the order the
// boxes take new agent lanes. It is the INSTANCE's setting: the hub reads and
// writes it on the operator workspace's row only (rdb 0116), and only that
// workspace's admin changes it. NULL = the default below, as in rdb 0105.
//
// rdb 0134 (owner HUM-10, t1 29b19f85: "target hw load per box"): a box may
// carry its own band (Boxes), which overrides the fleet band for that box
// only; a box not named takes Low / High.
//
// rdb 0149 (owner HUM-10, t1 41fa1f2d: "a setting to disable certain type of
// ai agents"): AgentKindsOff names the agent kinds no box starts a new lane
// of, never all of them. Paused is a timed off a box reports when a lane of
// that kind hit its usage limit, so every box skips the kind until then.
//
// rdb 0152 (owner HUM-10, t1 338e5258 b3573121: "there will be always some
// 20% extra capacity"): RunnerCPUPct is the % of a box's cores CI runners
// plus agents may use (csi-spl-orc do_apply_gh_runner_cpu_budget); a box's
// band may carry its own, which overrides it for that box only.
//
// rdb 0185 (owner HUM-10, t1 f67e3656 d4ba4b17 70480eb3 61cd35bc: "If the
// GitHub runners are overwhelmed, then we should spawn local runners ...
// configurable to be put on or off, and the number of cpus should also be
// configurable"): CIOverflow switches the CI overflow to the box runners on
// or off, fleet-wide; RunnerCPUs is the cores those runners may take, 0 = no
// count (the box uses its cnf share), fleet-wide and per box in a band.

// AgentKinds are the agent kinds a box can start a lane of (the launchers
// /claude-spawn, /grok-spawn, /agy-spawn, /qwen-spawn, /mistral-spawn; spec 110).
var AgentKinds = []string{"claude", "grok", "agy", "qwen", "mistral", "codex"}

// BoxBand is one box's band, % of cores, its own runner CPU cap
// (rdb 0152; 0 = the fleet's RunnerCPUPct), its own CI runner core count
// (rdb 0185; 0 = the fleet's RunnerCPUs) and its aim (owner HUM-10, t1
// f456ecd5 msg 61cd77e7: the level the box pick aims to keep the box at,
// low <= aim <= high; 0 = no aim, the pick reads it as high). The aim
// rides the rdb 0134 jsonb: no DDL.
type BoxBand struct {
	Low          int `json:"low"`
	High         int `json:"high"`
	Aim          int `json:"aim,omitempty"`
	RunnerCPUPct int `json:"runner_cpu_pct,omitempty"`
	RunnerCPUs   int `json:"runner_cpus,omitempty"`
}

// KindPause is one kind's timed pause (rdb 0149). In KindBoxPauses
// (rdb 0341) a lift that reports its seat restarts stays as a run-out pause
// (Until = the lift) carrying Restarted and Skipped.
type KindPause struct {
	Until     time.Time `json:"until"`
	Reason    string    `json:"reason"`
	Box       string    `json:"box"`                 // the box that reported it; empty = the admin
	Restarted *int      `json:"restarted,omitempty"` // a lift: the seats restarted
	Skipped   []string  `json:"skipped,omitempty"`   // a lift: the seats not restorable
}

// KindBoxPauses (rdb 0341, spec 192 row L5, section 6.2): one workspace's
// pauses per kind and box, kind -> box -> pause. A box sets and lifts only
// its own entry, of its own workspace (R8, R10).
type KindBoxPauses map[string]map[string]KindPause

// AllBoxes in a FleetLoadPatch.BoxPauses kind lifts that kind on every box
// (the admin's lift of the kind).
const AllBoxes = "*"

// MaxRestarted and MaxSkipped bound a lift's Restarted and len(Skipped).
const (
	MaxRestarted = 999
	MaxSkipped   = 64
)

// MaxKindPause bounds a pause: a weekly usage limit, plus a day.
const MaxKindPause = 8 * 24 * time.Hour

// MaxPauseReason bounds KindPause.Reason, in characters.
const MaxPauseReason = 200

// FleetLoad is the target in force.
type FleetLoad struct {
	Low      int      `json:"low"`
	High     int      `json:"high"`
	BoxOrder []string `json:"box_order"` // empty = the box's cnf seed order
	// Boxes is the per-box override (rdb 0134); empty = every box on Low / High.
	Boxes map[string]BoxBand `json:"boxes"`
	// AgentKindsOff (rdb 0149): the kinds switched off; empty = every kind on.
	AgentKindsOff []string `json:"agent_kinds_off"`
	// Paused (rdb 0149): the timed pauses as stored, run-out ones included;
	// LivePauses keeps the running ones.
	Paused map[string]KindPause `json:"agent_kinds_paused"`
	// BoxPauses (rdb 0341): the workspace's pauses per kind and box; never
	// null, so a box reader tells this hub from one without it.
	BoxPauses KindBoxPauses `json:"agent_kind_box_pauses"`
	// RunnerCPUPct (rdb 0152): the % of a box's cores CI plus agents may use.
	RunnerCPUPct int `json:"runner_cpu_pct"`
	// CIOverflow (rdb 0185): CI overflows to the box runners when the hosted
	// runners are overwhelmed.
	CIOverflow bool `json:"ci_overflow"`
	// RunnerCPUs (rdb 0185): the cores the CI box runners may take; 0 = the
	// box's cnf share.
	RunnerCPUs int `json:"runner_cpus"`
	// Slots (rdb 0362): the bands per time slot of the day; never null.
	Slots []FleetLoadSlot `json:"slots"`
	// Slot is the name of the slot that holds the time of the answer; ""
	// when none does. On the box door (fleet_load_get) the fields above are
	// that slot's band (InSlot); on the admin door they are the single band.
	Slot string `json:"slot"`
}

// FleetLoadStored is what the row holds; nil = unset (the default).
type FleetLoadStored struct {
	Low      *int               `json:"low"`
	High     *int               `json:"high"`
	BoxOrder []string           `json:"box_order"` // nil = unset
	Boxes    map[string]BoxBand `json:"boxes"`     // nil = unset (rdb 0134)
	// AgentKindsOff, Paused: rdb 0149; nil = unset.
	AgentKindsOff []string             `json:"agent_kinds_off"`
	Paused        map[string]KindPause `json:"agent_kinds_paused"`
	BoxPauses     KindBoxPauses        `json:"agent_kind_box_pauses"` // nil = none (rdb 0341)
	RunnerCPUPct  *int                 `json:"runner_cpu_pct"`        // nil = unset (rdb 0152)
	CIOverflow    *bool                `json:"ci_overflow"`           // nil = unset (rdb 0185)
	RunnerCPUs    *int                 `json:"runner_cpus"`           // nil = unset (rdb 0185)
	Slots         []FleetLoadSlot      `json:"slots"`                 // nil = no slots (rdb 0362)
}

// FleetLoadPatch changes the fields whose Set flag is true; a nil value
// with its flag set resets that field to the default. Boxes replaces the
// whole per-box map; an empty one resets it. AgentKindsOff replaces the
// whole set. Pauses merges per kind: a nil pause lifts that kind's pause.
// Every write that touches the pauses drops the ones run out by Now.
// BoxPauses merges per kind and box the same way (a nil lifts, box AllBoxes
// lifts the kind everywhere); it keeps a run-out entry MaxKindPause long, the
// record of a lift. LegacyFromBoxes then sets each touched kind's Paused to
// its latest live box pause, or lifts it: the operator workspace's rdb 0149
// view for the box readers not moved over yet.
type FleetLoadPatch struct {
	LowSet, HighSet, OrderSet, BoxesSet, KindsOffSet, RunnerCPUSet bool
	CIOverflowSet, RunnerCPUsSet                                   bool // rdb 0185
	SlotsSet                                                       bool // rdb 0362: Slots replaces them all
	Slots                                                          []FleetLoadSlot
	Low, High, RunnerCPUPct, RunnerCPUs                            *int
	CIOverflow                                                     *bool
	BoxOrder                                                       []string
	Boxes                                                          map[string]BoxBand
	AgentKindsOff                                                  []string
	Pauses                                                         map[string]*KindPause
	BoxPauses                                                      map[string]map[string]*KindPause
	LegacyFromBoxes                                                bool
	Now                                                            time.Time // zero = time.Now()
}

// MaxFleetBoxes is the rdb 0118 CHECK on cardinality(fleet_box_order).
const MaxFleetBoxes = 32

// DefaultRunnerCPUPct is the owner's runner CPU cap: 20 % of every box kept free.
const DefaultRunnerCPUPct = 80

// MaxRunnerCPUs bounds RunnerCPUs, fleet-wide and per box (rdb 0185 CHECK).
const MaxRunnerCPUs = 256

// DefaultFleetLoad is the owner's band (50..75 %) with no order of its own,
// every agent kind on, the runner CPU cap at DefaultRunnerCPUPct, the CI
// overflow on and no runner core count (the cnf share).
func DefaultFleetLoad() FleetLoad {
	return FleetLoad{Low: 50, High: 75, BoxOrder: []string{}, Boxes: map[string]BoxBand{},
		AgentKindsOff: []string{}, Paused: map[string]KindPause{}, BoxPauses: KindBoxPauses{}, RunnerCPUPct: DefaultRunnerCPUPct, CIOverflow: true,
		Slots: []FleetLoadSlot{}}
}

// ErrBadFleetLoad: a mark outside the rdb checks, low >= high, a box order
// that is not distinct box ids, a per-box band that is not a box id with a
// valid band (an aim, when set, low..high), kinds off that are not distinct kinds or name every kind, or a
// pause that is not a kind with an until, a short reason and a box id, or a
// runner CPU cap outside 1..100, or a runner core count outside
// 0..MaxRunnerCPUs.
var ErrBadFleetLoad = errors.New("store: bad fleet load target")

// Effective is the target in force for a stored row.
func (f FleetLoadStored) Effective() FleetLoad {
	out := DefaultFleetLoad()
	if f.Low != nil {
		out.Low = *f.Low
	}
	if f.High != nil {
		out.High = *f.High
	}
	if f.BoxOrder != nil {
		out.BoxOrder = slices.Clone(f.BoxOrder)
	}
	if f.Boxes != nil {
		out.Boxes = maps.Clone(f.Boxes)
	}
	if f.AgentKindsOff != nil {
		out.AgentKindsOff = slices.Clone(f.AgentKindsOff)
	}
	if f.Paused != nil {
		out.Paused = maps.Clone(f.Paused)
	}
	if f.BoxPauses != nil {
		out.BoxPauses = f.BoxPauses.clone()
	}
	if f.RunnerCPUPct != nil {
		out.RunnerCPUPct = *f.RunnerCPUPct
	}
	if f.CIOverflow != nil {
		out.CIOverflow = *f.CIOverflow
	}
	if f.RunnerCPUs != nil {
		out.RunnerCPUs = *f.RunnerCPUs
	}
	if f.Slots != nil {
		out.Slots = cloneSlots(f.Slots)
	}
	return out
}

// LivePauses is f with only the pauses still running at now.
func (f FleetLoad) LivePauses(now time.Time) FleetLoad {
	live := map[string]KindPause{}
	for k, p := range f.Paused {
		if p.Until.After(now) {
			live[k] = p
		}
	}
	f.Paused = live
	f.BoxPauses = f.BoxPauses.Live(now)
	return f
}

// Live is m with only the pauses still running at now; never nil.
func (m KindBoxPauses) Live(now time.Time) KindBoxPauses {
	out := KindBoxPauses{}
	for k, boxes := range m {
		for b, p := range boxes {
			if p.Until.After(now) {
				if out[k] == nil {
					out[k] = map[string]KindPause{}
				}
				out[k][b] = p
			}
		}
	}
	return out
}

func (m KindBoxPauses) clone() KindBoxPauses {
	out := make(KindBoxPauses, len(m))
	for k, boxes := range m {
		out[k] = maps.Clone(boxes)
	}
	return out
}

// apply is f with p applied.
func (f FleetLoadStored) apply(p FleetLoadPatch) FleetLoadStored {
	if p.LowSet {
		f.Low = p.Low
	}
	if p.HighSet {
		f.High = p.High
	}
	if p.OrderSet {
		f.BoxOrder = slices.Clone(p.BoxOrder)
		if len(f.BoxOrder) == 0 {
			f.BoxOrder = nil
		}
	}
	if p.BoxesSet {
		f.Boxes = maps.Clone(p.Boxes)
		if len(f.Boxes) == 0 {
			f.Boxes = nil
		}
	}
	if p.KindsOffSet {
		f.AgentKindsOff = slices.Clone(p.AgentKindsOff)
		if len(f.AgentKindsOff) == 0 {
			f.AgentKindsOff = nil
		}
	}
	if p.RunnerCPUSet {
		f.RunnerCPUPct = p.RunnerCPUPct
	}
	if p.CIOverflowSet {
		f.CIOverflow = p.CIOverflow
	}
	if p.RunnerCPUsSet {
		f.RunnerCPUs = p.RunnerCPUs
	}
	if p.SlotsSet {
		f.Slots = cloneSlots(p.Slots)
		if len(f.Slots) == 0 {
			f.Slots = nil
		}
	}
	if len(p.Pauses) > 0 {
		f.Paused = mergePauses(f.Paused, p.Pauses, p.Now)
	}
	if len(p.BoxPauses) > 0 {
		f.BoxPauses = mergeBoxPauses(f.BoxPauses, p.BoxPauses, p.Now)
		if p.LegacyFromBoxes {
			f.Paused = legacyFromBoxes(f.Paused, f.BoxPauses, slices.Collect(maps.Keys(p.BoxPauses)), p.Now)
		}
	}
	return f
}

// mergeBoxPauses is cur without the entries run out more than MaxKindPause
// before now, with each of add set, or lifted when nil (box AllBoxes: the
// kind on every box); nil when none is left.
func mergeBoxPauses(cur KindBoxPauses, add map[string]map[string]*KindPause, now time.Time) KindBoxPauses {
	if now.IsZero() {
		now = time.Now()
	}
	keep := now.Add(-MaxKindPause)
	next := KindBoxPauses{}
	for k, boxes := range cur {
		for b, v := range boxes {
			if v.Until.After(keep) {
				if next[k] == nil {
					next[k] = map[string]KindPause{}
				}
				next[k][b] = v
			}
		}
	}
	for k, boxes := range add {
		for b, v := range boxes {
			switch {
			case b == AllBoxes && v == nil:
				delete(next, k)
			case v == nil:
				delete(next[k], b)
			default:
				if next[k] == nil {
					next[k] = map[string]KindPause{}
				}
				next[k][b] = *v
			}
		}
		if len(next[k]) == 0 {
			delete(next, k)
		}
	}
	if len(next) == 0 {
		return nil
	}
	return next
}

// legacyFromBoxes is cur with each of kinds set to its latest live box
// pause, or lifted when no box has one; nil when none is left.
func legacyFromBoxes(cur map[string]KindPause, boxes KindBoxPauses, kinds []string, now time.Time) map[string]KindPause {
	next := map[string]KindPause{}
	for k, v := range cur {
		if v.Until.After(now) {
			next[k] = v
		}
	}
	for _, k := range kinds {
		delete(next, k)
		for _, p := range boxes[k] {
			if p.Until.After(now) && p.Until.After(next[k].Until) {
				next[k] = KindPause{Until: p.Until, Reason: p.Reason, Box: p.Box}
			}
		}
	}
	if len(next) == 0 {
		return nil
	}
	return next
}

// mergePauses is cur without the pauses run out by now, with each of add
// set, or lifted when nil; nil when none is left.
func mergePauses(cur map[string]KindPause, add map[string]*KindPause, now time.Time) map[string]KindPause {
	if now.IsZero() {
		now = time.Now()
	}
	next := map[string]KindPause{}
	for k, v := range cur {
		if v.Until.After(now) {
			next[k] = v
		}
	}
	for k, v := range add {
		if v == nil {
			delete(next, k)
		} else {
			next[k] = *v
		}
	}
	if len(next) == 0 {
		return nil
	}
	return next
}

// CheckFleetLoad is nil when the stored row is valid: each set mark within
// the rdb 0118 range, low < high on the values in force, and the order
// distinct box ids, at most MaxFleetBoxes; each per-box band a box id with
// both marks in range and low < high, an aim 0 (none) or low..high, at
// most MaxFleetBoxes of them; each
// runner CPU cap 1..100 (a box's 0 = the fleet's); each runner core count
// 0..MaxRunnerCPUs; the agent kinds as checkAgentKinds.
func CheckFleetLoad(f FleetLoadStored) error {
	if f.Low != nil && (*f.Low < 1 || *f.Low > 99) {
		return ErrBadFleetLoad
	}
	if f.High != nil && (*f.High < 2 || *f.High > 100) {
		return ErrBadFleetLoad
	}
	if f.RunnerCPUPct != nil && (*f.RunnerCPUPct < 1 || *f.RunnerCPUPct > 100) {
		return ErrBadFleetLoad
	}
	if f.RunnerCPUs != nil && (*f.RunnerCPUs < 0 || *f.RunnerCPUs > MaxRunnerCPUs) {
		return ErrBadFleetLoad
	}
	if e := f.Effective(); e.Low >= e.High {
		return ErrBadFleetLoad
	}
	if len(f.BoxOrder) > MaxFleetBoxes {
		return ErrBadFleetLoad
	}
	seen := map[string]bool{}
	for _, b := range f.BoxOrder {
		if !FleetNameRe.MatchString(b) || seen[b] {
			return ErrBadFleetLoad
		}
		seen[b] = true
	}
	if err := checkBoxBands(f.Boxes); err != nil {
		return err
	}
	if err := checkSlots(f); err != nil {
		return err
	}
	return checkAgentKinds(f)
}

// checkBoxBands: at most MaxFleetBoxes per-box bands, each a box id with
// both marks in range and low < high, an aim 0 (none) or low..high, a runner
// CPU cap 0 (the fleet's) or 1..100 and a runner core count 0..MaxRunnerCPUs.
func checkBoxBands(m map[string]BoxBand) error {
	if len(m) > MaxFleetBoxes {
		return ErrBadFleetLoad
	}
	for b, band := range m {
		if !FleetNameRe.MatchString(b) || band.Low < 1 || band.Low > 99 || band.High < 2 || band.High > 100 || band.Low >= band.High ||
			(band.Aim != 0 && (band.Aim < band.Low || band.Aim > band.High)) || band.RunnerCPUPct < 0 || band.RunnerCPUPct > 100 || band.RunnerCPUs < 0 || band.RunnerCPUs > MaxRunnerCPUs {
			return ErrBadFleetLoad
		}
	}
	return nil
}

// checkAgentKinds: the kinds off are distinct known kinds and not every one
// of them; each pause is a known kind with an until, a reason of at most
// MaxPauseReason characters and a box id or no box.
func checkAgentKinds(f FleetLoadStored) error {
	seen := map[string]bool{}
	for _, k := range f.AgentKindsOff {
		if !slices.Contains(AgentKinds, k) || seen[k] {
			return ErrBadFleetLoad
		}
		seen[k] = true
	}
	if len(seen) == len(AgentKinds) {
		return ErrBadFleetLoad
	}
	for k, p := range f.Paused {
		if !slices.Contains(AgentKinds, k) || p.Until.IsZero() || utf8.RuneCountInString(p.Reason) > MaxPauseReason ||
			(p.Box != "" && !FleetNameRe.MatchString(p.Box)) {
			return ErrBadFleetLoad
		}
	}
	return checkBoxPauses(f.BoxPauses)
}

// checkBoxPauses: each entry is a known kind and a box id, at most
// MaxFleetBoxes boxes a kind, with an until, a short reason, a restart count
// 0..MaxRestarted and at most MaxSkipped skipped seats, each an agent id.
func checkBoxPauses(m KindBoxPauses) error {
	for k, boxes := range m {
		if !slices.Contains(AgentKinds, k) || len(boxes) > MaxFleetBoxes {
			return ErrBadFleetLoad
		}
		for b, p := range boxes {
			if !FleetNameRe.MatchString(b) || p.Until.IsZero() || utf8.RuneCountInString(p.Reason) > MaxPauseReason ||
				(p.Restarted != nil && (*p.Restarted < 0 || *p.Restarted > MaxRestarted)) || len(p.Skipped) > MaxSkipped {
				return ErrBadFleetLoad
			}
			for _, id := range p.Skipped {
				if !FleetNameRe.MatchString(strings.ToLower(id)) {
					return ErrBadFleetLoad
				}
			}
		}
	}
	return nil
}

// FleetLoadTarget is implemented by Memory and Postgres.
type FleetLoadTarget interface {
	// FleetLoadOf reads the tenant's stored target; ErrNotFound: no tenant.
	FleetLoadOf(ctx context.Context, tenant string) (FleetLoadStored, error)
	// SetFleetLoad applies p and answers the stored row after it;
	// ErrBadFleetLoad leaves the row as it was.
	SetFleetLoad(ctx context.Context, tenant string, p FleetLoadPatch) (FleetLoadStored, error)
}

var (
	_ FleetLoadTarget = (*Memory)(nil)
	_ FleetLoadTarget = (*Postgres)(nil)
)

// ---- Memory -----------------------------------------------------------------

func (s *Memory) FleetLoadOf(_ context.Context, tenant string) (FleetLoadStored, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return FleetLoadStored{}, ErrNotFound
	}
	return s.fleetLoad[tenant], nil
}

func (s *Memory) SetFleetLoad(_ context.Context, tenant string, p FleetLoadPatch) (FleetLoadStored, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return FleetLoadStored{}, ErrNotFound
	}
	next := s.fleetLoad[tenant].apply(p)
	if err := CheckFleetLoad(next); err != nil {
		return FleetLoadStored{}, err
	}
	if s.fleetLoad == nil {
		s.fleetLoad = map[string]FleetLoadStored{}
	}
	s.fleetLoad[tenant] = next
	return next, nil
}

// ---- Postgres ---------------------------------------------------------------

const fleetLoadCols = `fleet_load_low, fleet_load_high, fleet_box_order, fleet_box_bands,
	fleet_agent_kinds_off, fleet_agent_kinds_paused, fleet_runner_cpu_pct, fleet_ci_overflow, fleet_runner_cpus, fleet_load_slots`

func scanFleetLoad(row pgx.Row) (FleetLoadStored, error) {
	var f FleetLoadStored
	var low, high, cpu, cpus *int16
	var bands, paused, slots []byte
	if err := row.Scan(&low, &high, &f.BoxOrder, &bands, &f.AgentKindsOff, &paused, &cpu, &f.CIOverflow, &cpus, &slots); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return FleetLoadStored{}, ErrNotFound
		}
		return FleetLoadStored{}, err
	}
	if low != nil {
		v := int(*low)
		f.Low = &v
	}
	if high != nil {
		v := int(*high)
		f.High = &v
	}
	if cpu != nil {
		v := int(*cpu)
		f.RunnerCPUPct = &v
	}
	if cpus != nil {
		v := int(*cpus)
		f.RunnerCPUs = &v
	}
	if bands != nil {
		if err := json.Unmarshal(bands, &f.Boxes); err != nil {
			return FleetLoadStored{}, err
		}
	}
	if paused != nil {
		if err := json.Unmarshal(paused, &f.Paused); err != nil {
			return FleetLoadStored{}, err
		}
	}
	if slots != nil {
		if err := json.Unmarshal(slots, &f.Slots); err != nil {
			return FleetLoadStored{}, err
		}
	}
	return f, nil
}

func (s *Postgres) FleetLoadOf(ctx context.Context, tenant string) (FleetLoadStored, error) {
	var f FleetLoadStored
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		if f, err = scanFleetLoad(tx.QueryRow(ctx, `SELECT `+fleetLoadCols+` FROM tenants WHERE tenant_id = $1`, tenant)); err != nil {
			return err
		}
		f.BoxPauses, err = readBoxPauses(ctx, tx, tenant)
		return err
	})
	return f, err
}

// readBoxPauses is the tenant's rdb 0341 rows; nil when there is none.
func readBoxPauses(ctx context.Context, tx pgx.Tx, tenant string) (KindBoxPauses, error) {
	rows, err := tx.Query(ctx, `SELECT kind, box_id, until, reason, restarted, skipped
		FROM workspace_kind_pauses WHERE tenant_id = $1`, tenant)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out KindBoxPauses
	for rows.Next() {
		var kind, box string
		var p KindPause
		var restarted *int16
		if err := rows.Scan(&kind, &box, &p.Until, &p.Reason, &restarted, &p.Skipped); err != nil {
			return nil, err
		}
		if restarted != nil {
			v := int(*restarted)
			p.Restarted = &v
		}
		if len(p.Skipped) == 0 {
			p.Skipped = nil
		}
		p.Box, p.Until = box, p.Until.UTC()
		if out == nil {
			out = KindBoxPauses{}
		}
		if out[kind] == nil {
			out[kind] = map[string]KindPause{}
		}
		out[kind][box] = p
	}
	return out, rows.Err()
}

// writeBoxPauses replaces the tenant's rdb 0341 rows with m.
func writeBoxPauses(ctx context.Context, tx pgx.Tx, tenant string, m KindBoxPauses) error {
	if _, err := tx.Exec(ctx, `DELETE FROM workspace_kind_pauses WHERE tenant_id = $1`, tenant); err != nil {
		return err
	}
	for kind, boxes := range m {
		for box, p := range boxes {
			skipped := p.Skipped
			if skipped == nil {
				skipped = []string{}
			}
			if _, err := tx.Exec(ctx, `INSERT INTO workspace_kind_pauses (tenant_id, kind, box_id, until, reason, restarted, skipped)
				VALUES ($1, $2, $3, $4, $5, $6, $7)`, tenant, kind, box, p.Until, p.Reason, p.Restarted, skipped); err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *Postgres) SetFleetLoad(ctx context.Context, tenant string, p FleetLoadPatch) (FleetLoadStored, error) {
	var next FleetLoadStored
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		cur, err := scanFleetLoad(tx.QueryRow(ctx, `SELECT `+fleetLoadCols+` FROM tenants WHERE tenant_id = $1 FOR UPDATE`, tenant))
		if err != nil {
			return err
		}
		if cur.BoxPauses, err = readBoxPauses(ctx, tx, tenant); err != nil {
			return err
		}
		next = cur.apply(p)
		if err := CheckFleetLoad(next); err != nil {
			return err
		}
		var bands, paused, slots []byte
		if next.Slots != nil {
			if slots, err = json.Marshal(next.Slots); err != nil {
				return err
			}
		}
		if next.Boxes != nil {
			if bands, err = json.Marshal(next.Boxes); err != nil {
				return err
			}
		}
		if next.Paused != nil {
			if paused, err = json.Marshal(next.Paused); err != nil {
				return err
			}
		}
		if len(p.BoxPauses) > 0 {
			if err := writeBoxPauses(ctx, tx, tenant, next.BoxPauses); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `UPDATE tenants SET fleet_load_low = $2, fleet_load_high = $3, fleet_box_order = $4,
			fleet_box_bands = $5::jsonb, fleet_agent_kinds_off = $6, fleet_agent_kinds_paused = $7::jsonb,
			fleet_runner_cpu_pct = $8, fleet_ci_overflow = $9, fleet_runner_cpus = $10, fleet_load_slots = $11::jsonb
			WHERE tenant_id = $1`, tenant, next.Low, next.High, next.BoxOrder, bands, next.AgentKindsOff, paused,
			next.RunnerCPUPct, next.CIOverflow, next.RunnerCPUs, slots)
		return err
	})
	if err != nil {
		return FleetLoadStored{}, err
	}
	return next, nil
}
