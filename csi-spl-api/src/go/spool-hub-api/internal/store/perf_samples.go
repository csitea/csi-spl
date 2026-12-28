package store

import (
	"cmp"
	"context"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
)

// The perceived-performance samples of the WUI (spec 066 section 4.1, rdb
// 0106, 0437): one row per timing a tab measured, in a table nothing else reads or
// writes. No personal data (spec 4.2): the tenant and at come from the hub,
// the session id is a random per-tab uuid, every other field is an enum, a
// number or a version-shaped build token.

// The allowed values; each is the CHECK of rdb 0106 (PerfVisits: 0437) on the
// column of the same name (TestPerfSamplesPinRdbChecks).
var (
	PerfMetrics  = []string{"load_rail", "load_messages", "send_ack", "deliver_visible", "switch_view", "type_next_paint", "inp", "scroll_jank", "reconnect_live"}
	PerfDevices  = []string{"phone", "desktop"}
	PerfViews    = []string{"topic", "channel", "dm", "flow", "search"} // or "" = NULL
	PerfCaches   = []string{"cold", "warm"}                             // or "" = NULL
	PerfOutcomes = []string{"ok", "fail", "timeout"}
	PerfNets     = []string{"slow-2g", "2g", "3g", "4g"}        // or "" = NULL
	PerfHiddenS  = []string{"30-300", "300-3600", "3600+"}      // or "" = NULL
	PerfVisits   = []string{"first", "repeat"}                  // or "" = NULL
	perfBuildRe  = regexp.MustCompile(`^[0-9A-Za-z.+-]{0,40}$`) // rdb 0106 build CHECK
	perfUUIDRe   = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
)

// Perf sample limits.
const (
	// PerfSampleRetention is how long raw samples live; the hub's retention
	// sweep prunes older ones. The ONE place the number lives (owner Q6:
	// 30 days, 90 is this line).
	PerfSampleRetention = 30 * 24 * time.Hour
	PerfValueMaxMs      = 600000 // 10 min: a longer "timing" is a stuck tab
	PerfBatchMax        = 500    // rows one insert takes at most
	PerfPartsErrMs      = 5      // five rounded parts against one rounded whole
)

// PerfParts is where a load_messages sample's time went (spec 066 section 13):
// until the page's first byte, downloading files, starting the app, waiting
// for the hub, showing. All five or none, and they add up to ValueMs.
type PerfParts struct {
	NetMs   *int `json:"net_ms,omitempty"`
	FilesMs *int `json:"files_ms,omitempty"`
	StartMs *int `json:"start_ms,omitempty"`
	WaitMs  *int `json:"wait_ms,omitempty"`
	ShowMs  *int `json:"show_ms,omitempty"`
}

func (p PerfParts) list() []*int { return []*int{p.NetMs, p.FilesMs, p.StartMs, p.WaitMs, p.ShowMs} }

// check is why these parts cannot stand beside a metric of valueMs ("" = fine).
func (p PerfParts) check(metric string, valueMs int) string {
	n, sum := 0, 0
	for _, v := range p.list() {
		if v == nil {
			continue
		}
		if *v < 0 || *v > PerfValueMaxMs {
			return "a part is out of range"
		}
		n++
		sum += *v
	}
	switch {
	case n == 0:
		return ""
	case n != len(p.list()) || metric != "load_messages":
		return "the parts are all five, on load_messages only"
	case max(sum-valueMs, valueMs-sum) > PerfPartsErrMs:
		return "the parts do not add up to value_ms"
	}
	return ""
}

// PerfSample is one row of wui_perf_samples. "" is NULL for View, Cache, Net,
// HiddenS and Visit; a nil pointer is NULL. Auto: a browser under automation,
// kept but left out of the summaries.
type PerfSample struct {
	At         time.Time `json:"at"`
	SessionID  string    `json:"session_id"`
	Metric     string    `json:"metric"`
	ValueMs    int       `json:"value_ms"`
	Ratio      *float64  `json:"ratio,omitempty"`
	Device     string    `json:"device"`
	View       string    `json:"view,omitempty"`
	Cache      string    `json:"cache,omitempty"`
	Outcome    string    `json:"outcome"`
	Build      string    `json:"build"`
	Net        string    `json:"net,omitempty"`
	ClockErrMs *int      `json:"clock_err_ms,omitempty"`
	HiddenS    string    `json:"hidden_s,omitempty"`
	Visit      string    `json:"visit,omitempty"`
	Auto       bool      `json:"auto,omitempty"`
	PerfParts
}

// CheckPerfSample names the first field a sample may not carry ("" = fine):
// the Go side of rdb 0106's CHECKs, so the ingest refuses before the insert.
func CheckPerfSample(p PerfSample) string {
	optIn := func(v string, set []string) bool { return v == "" || slices.Contains(set, v) }
	switch {
	case p.At.IsZero():
		return "at is required"
	case !perfUUIDRe.MatchString(p.SessionID):
		return "session_id must be a lowercase uuid"
	case !slices.Contains(PerfMetrics, p.Metric):
		return "metric must be one of " + strings.Join(PerfMetrics, ", ")
	case p.ValueMs < 0 || p.ValueMs > PerfValueMaxMs:
		return "value_ms out of range"
	case p.Ratio != nil && (*p.Ratio < 0 || *p.Ratio > 1):
		return "ratio must be 0..1"
	case !slices.Contains(PerfDevices, p.Device):
		return "device must be one of " + strings.Join(PerfDevices, ", ")
	case !optIn(p.View, PerfViews):
		return "view must be one of " + strings.Join(PerfViews, ", ")
	case !optIn(p.Cache, PerfCaches):
		return "cache must be one of " + strings.Join(PerfCaches, ", ")
	case !slices.Contains(PerfOutcomes, p.Outcome):
		return "outcome must be one of " + strings.Join(PerfOutcomes, ", ")
	case !perfBuildRe.MatchString(p.Build):
		return "build must be a version token"
	case !optIn(p.Net, PerfNets):
		return "net must be one of " + strings.Join(PerfNets, ", ")
	case p.ClockErrMs != nil && (*p.ClockErrMs < 0 || *p.ClockErrMs > PerfValueMaxMs):
		return "clock_err_ms out of range"
	case !optIn(p.HiddenS, PerfHiddenS):
		return "hidden_s must be one of " + strings.Join(PerfHiddenS, ", ")
	case !optIn(p.Visit, PerfVisits):
		return "visit must be one of " + strings.Join(PerfVisits, ", ")
	}
	return p.PerfParts.check(p.Metric, p.ValueMs)
}

// PerfSummaryRow is one (metric, device, view) group of a window: n and the
// p50 / p75 / p95 of value_ms over the ok samples, and the samples that did
// not complete (spec 3: a failed send is counted apart, not as a time).
type PerfSummaryRow struct {
	Metric string   `json:"metric"`
	Device string   `json:"device"`
	View   string   `json:"view"`
	N      int      `json:"n"`
	P50    *float64 `json:"p50"`
	P75    *float64 `json:"p75"`
	P95    *float64 `json:"p95"`
	Failed int      `json:"failed"`
}

// PerfPartsMs is one percentile of the whole opening time and of each part.
// Each is that column's own percentile, so the parts of a row need not add up.
type PerfPartsMs struct {
	All   float64 `json:"all"`
	Net   float64 `json:"net"`
	Files float64 `json:"files"`
	Start float64 `json:"start"`
	Wait  float64 `json:"wait"`
	Show  float64 `json:"show"`
}

func (m *PerfPartsMs) list() []*float64 {
	return []*float64{&m.All, &m.Net, &m.Files, &m.Start, &m.Wait, &m.Show}
}

// PerfPartsRow is one (device, visit) group of the load_messages samples that
// carry their parts.
type PerfPartsRow struct {
	Device string      `json:"device"`
	Visit  string      `json:"visit"`
	N      int         `json:"n"`
	P50    PerfPartsMs `json:"p50"`
	P75    PerfPartsMs `json:"p75"`
}

// PerfSamples is the store half of spec 066 section 4.1. Optional: the hub
// skips the sweep, and its routes answer as off, on a store without it.
type PerfSamples interface {
	// InsertPerfSamples appends the batch (at most PerfBatchMax rows, each
	// already checked by CheckPerfSample) in one statement.
	InsertPerfSamples(ctx context.Context, tenantID string, batch []PerfSample) error
	// ListPerfSamples is the tenant's samples at or after since, oldest
	// first, at most limit (capped at PerfBatchMax).
	ListPerfSamples(ctx context.Context, tenantID string, since time.Time, limit int) ([]PerfSample, error)
	// PerfSummary groups the tenant's samples at or after since (build ""
	// = every build) per (metric, device, view), ordered by them; samples of
	// automated browsers are left out, here and in PerfLoadParts.
	PerfSummary(ctx context.Context, tenantID string, since time.Time, build string) ([]PerfSummaryRow, error)
	// PerfLoadParts is the opening time in parts per (device, visit), over the
	// same window and builds, ordered by them.
	PerfLoadParts(ctx context.Context, tenantID string, since time.Time, build string) ([]PerfPartsRow, error)
	// PrunePerfSamples deletes every tenant's samples older than before (the
	// hub's retention sweep) and counts them.
	PrunePerfSamples(ctx context.Context, before time.Time) (int, error)
}

// ClampPerfLimit is a list limit within 1..PerfBatchMax (0 = the max).
func ClampPerfLimit(limit int) int {
	if limit <= 0 || limit > PerfBatchMax {
		return PerfBatchMax
	}
	return limit
}

// percentileCont is Postgres's percentile_cont over sorted values.
func percentileCont(sorted []int, p float64) *float64 {
	if len(sorted) == 0 {
		return nil
	}
	pos := p * float64(len(sorted)-1)
	lo := int(pos)
	v := float64(sorted[lo])
	if lo+1 < len(sorted) {
		v += (pos - float64(lo)) * float64(sorted[lo+1]-sorted[lo])
	}
	return &v
}

// summarizePerf is the memory PerfSummary: the same groups, order and
// interpolation as the Postgres statement.
func summarizePerf(samples []PerfSample) []PerfSummaryRow {
	type key struct{ m, d, v string }
	vals := map[key][]int{}
	fails := map[key]int{}
	for _, p := range samples {
		k := key{p.Metric, p.Device, p.View}
		if _, ok := vals[k]; !ok {
			vals[k] = nil // a group of failures only still has a row
		}
		if p.Outcome == "ok" {
			vals[k] = append(vals[k], p.ValueMs)
		} else {
			fails[k]++
		}
	}
	out := make([]PerfSummaryRow, 0, len(vals))
	for k, v := range vals {
		slices.Sort(v) // in place: percentileCont reads v as ascending
		out = append(out, PerfSummaryRow{Metric: k.m, Device: k.d, View: k.v, N: len(v),
			P50: percentileCont(v, 0.5), P75: percentileCont(v, 0.75), P95: percentileCont(v, 0.95), Failed: fails[k]})
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if a.Metric != b.Metric {
			return a.Metric < b.Metric
		}
		if a.Device != b.Device {
			return a.Device < b.Device
		}
		return a.View < b.View
	})
	return out
}

// Memory side: a per-store map beside the Memory struct, as the lifecycle
// log keeps its own.
var (
	memPerfMu sync.Mutex
	memPerfs  = map[*Memory]map[string][]PerfSample{}
)

func (s *Memory) perf() map[string][]PerfSample {
	p := memPerfs[s]
	if p == nil {
		p = map[string][]PerfSample{}
		memPerfs[s] = p
	}
	return p
}

func (s *Memory) InsertPerfSamples(_ context.Context, tenant string, batch []PerfSample) error {
	memPerfMu.Lock()
	defer memPerfMu.Unlock()
	p := s.perf()
	for _, e := range batch {
		e.At = e.At.UTC()
		p[tenant] = append(p[tenant], e)
	}
	return nil
}

// memPerfSince is the tenant's samples at or after since (and of build, ""
// = any), oldest first.
func (s *Memory) memPerfSince(tenant string, since time.Time, build string) []PerfSample {
	memPerfMu.Lock()
	defer memPerfMu.Unlock()
	out := []PerfSample{}
	for _, e := range s.perf()[tenant] {
		if !e.At.Before(since) && (build == "" || e.Build == build) {
			out = append(out, e)
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].At.Before(out[j].At) })
	return out
}

func (s *Memory) ListPerfSamples(_ context.Context, tenant string, since time.Time, limit int) ([]PerfSample, error) {
	out := s.memPerfSince(tenant, since, "")
	if n := ClampPerfLimit(limit); len(out) > n {
		out = out[:n]
	}
	return out, nil
}

func (s *Memory) PerfSummary(_ context.Context, tenant string, since time.Time, build string) ([]PerfSummaryRow, error) {
	return summarizePerf(s.memPerfPeople(tenant, since, build)), nil
}

// memPerfPeople is memPerfSince without the automated browsers.
func (s *Memory) memPerfPeople(tenant string, since time.Time, build string) []PerfSample {
	return slices.DeleteFunc(s.memPerfSince(tenant, since, build), func(p PerfSample) bool { return p.Auto })
}

// PerfLoadParts is the Postgres statement in memory: same groups, same percentiles.
func (s *Memory) PerfLoadParts(_ context.Context, tenant string, since time.Time, build string) ([]PerfPartsRow, error) {
	groups := map[[2]string][][]int{} // the whole, then each part
	for _, p := range s.memPerfPeople(tenant, since, build) {
		if p.NetMs == nil || p.Outcome != "ok" {
			continue
		}
		k := [2]string{p.Device, p.Visit}
		if groups[k] == nil {
			groups[k] = make([][]int, 1+len(p.list()))
		}
		for i, v := range append([]*int{&p.ValueMs}, p.list()...) {
			groups[k][i] = append(groups[k][i], *v)
		}
	}
	out := make([]PerfPartsRow, 0, len(groups))
	for k, cols := range groups {
		r := PerfPartsRow{Device: k[0], Visit: k[1], N: len(cols[0])}
		for i, vals := range cols {
			slices.Sort(vals)
			*r.P50.list()[i], *r.P75.list()[i] = *percentileCont(vals, 0.5), *percentileCont(vals, 0.75)
		}
		out = append(out, r)
	}
	slices.SortFunc(out, func(a, b PerfPartsRow) int {
		return cmp.Or(strings.Compare(a.Device, b.Device), strings.Compare(a.Visit, b.Visit))
	})
	return out, nil
}

func (s *Memory) PrunePerfSamples(_ context.Context, before time.Time) (int, error) {
	memPerfMu.Lock()
	defer memPerfMu.Unlock()
	n := 0
	p := s.perf()
	for t, rows := range p {
		kept := rows[:0]
		for _, e := range rows {
			if e.At.Before(before) {
				n++
				continue
			}
			kept = append(kept, e)
		}
		p[t] = kept
	}
	return n, nil
}
