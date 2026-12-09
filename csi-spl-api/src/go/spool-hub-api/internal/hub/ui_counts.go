package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"math"
	"net/http"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/edge"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The WUI usage counter (SPL-7607, spec 027 lazy-load study row L0).
//
// POST /v1/perf/ui-counts: a tab's allow-listed open counts since its last
// flush, fire-and-forget like POST /v1/perf/samples (spec 066 section 4.0):
// the handler checks, enqueues into a bounded channel and answers BEFORE any
// database work; ONE writer goroutine adds each batch under its own timeout.
// A full queue, a member over the hourly cap or a store error drops the
// batch; the route never answers 5xx because of storage.
//
// Body (text/plain JSON, no preflight): {"counts": {"<key>": <n>, ...}}.
// Every key must be in store.UIFeatureKeys and every n 1..1000; any other
// key or field is refused (400), so no user id, text or URL can be sent.
// The tenant is the session's and the day is the hub's UTC date.
//
// Answers: 202 when queued, 204 when dropped or when the store keeps no
// counts, 400 on a refused body, 403 to a demo visitor (the open demo
// workspace's counts would be strangers' clicks, not the workspace's use),
// 429 rate_limited with Retry-After past uiCountsPerMin POSTs a minute per
// (tenant, member), counted before the body is read. The WUI sends one POST
// a minute per tab, so 20 is many tabs. Rows: the store adds a batch into
// one row per (tenant, day, key) (an UPSERT), never a row per POST.
//
// GET /v1/admin/perf/ui-counts?days=: tenant.settings, the caller's
// workspace only. days is 1..90 (empty = 14); rows are the window's counts
// summed per key, most opened first.

const (
	uiCountsQueueCap      = 128
	uiCountsInsertTimeout = 2 * time.Second
	uiCountsBodyMax       = 16 << 10 // 100 keys are ~3 KB
	uiCountsPerHumanPerHr = 5000     // opens one member may add per hour
	uiCountsHumansMax     = 50000    // tracked members; more resets the window
	uiCountsDaysDefault   = 14
	uiCountsDaysMax       = 90 // store.UIFeatureCountRetention
	uiCountsDropLogEvery  = time.Minute
	uiCountsPerMin        = 20 // POSTs per (tenant, member) per minute
)

type uiCountsJob struct {
	tenant string
	day    time.Time
	counts map[string]int
}

// uiCounts is a Server's queue, writer and counters.
type uiCounts struct {
	s     *Server
	st    store.UIFeatureCounts // nil = the store keeps none: every POST drops
	queue chan uiCountsJob
	start sync.Once
	rate  *edge.Window // POSTs per (tenant, member), uiCountsPerMin

	mu       sync.Mutex
	winStart time.Time
	perHuman map[string]int // tenant + "/" + human -> opens this window (memory only)
	logged   time.Time

	queued, stored, dropped atomic.Int64
}

// routeUICounts mounts both routes. One call from server.go.
func (s *Server) routeUICounts(mux *http.ServeMux) {
	uc := &uiCounts{s: s, queue: make(chan uiCountsJob, uiCountsQueueCap), perHuman: map[string]int{},
		rate: edge.NewWindow(time.Minute, s.o.Now)}
	uc.st, _ = s.o.Store.(store.UIFeatureCounts)
	mux.HandleFunc("POST /v1/perf/ui-counts", uc.handle)
	mux.HandleFunc("OPTIONS /v1/perf/ui-counts", s.perfPreflight)
	mux.HandleFunc("GET /v1/admin/perf/ui-counts", uc.handleRead)
	mux.HandleFunc("OPTIONS /v1/admin/perf/ui-counts", s.preflight)
}

type uiCountsBody struct {
	Counts map[string]int `json:"counts"`
}

func (uc *uiCounts) handle(w http.ResponseWriter, r *http.Request) {
	s := uc.s
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return
	}
	if hum == "" {
		writeForbidden(w, rbac.TopicsRead, "ui counts need a signed-in member session")
		return
	}
	if ok, retry := uc.rate.Allow(t.ID+"|"+hum, uiCountsPerMin); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(math.Ceil(retry.Seconds()))))
		w.Header().Set("Access-Control-Expose-Headers", "Retry-After")
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many ui count posts; retry later")
		return
	}
	if s.isDemoVisitor(r.Context(), t.ID, hum) {
		writeErr(w, http.StatusForbidden, "demo_read_only", "a demo visit is not counted")
		return
	}
	counts, why := decodeUICounts(w, r)
	if why != "" {
		writeErr(w, http.StatusBadRequest, "bad_json", why)
		return
	}
	if uc.st == nil || len(counts) == 0 || !uc.underCap(t.ID+"/"+hum, counts) {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	uc.start.Do(func() { go uc.write() })
	select {
	case uc.queue <- uiCountsJob{tenant: t.ID, day: s.o.Now().UTC(), counts: counts}:
		uc.queued.Add(1)
		w.WriteHeader(http.StatusAccepted)
	default:
		uc.drop("queue full")
		w.WriteHeader(http.StatusNoContent)
	}
}

// decodeUICounts is the request's counts, or why the body is refused.
func decodeUICounts(w http.ResponseWriter, r *http.Request) (map[string]int, string) {
	var buf bytes.Buffer
	if _, err := buf.ReadFrom(http.MaxBytesReader(w, r.Body, uiCountsBodyMax)); err != nil {
		return nil, "body too large"
	}
	var body uiCountsBody
	dec := json.NewDecoder(&buf)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		return nil, "body must be {counts: {key: n}}: " + err.Error()
	}
	if dec.Decode(&struct{}{}) != io.EOF {
		return nil, "body must be one JSON object"
	}
	if why := store.CheckUIFeatureCounts(body.Counts); why != "" {
		return nil, why
	}
	return body.Counts, ""
}

// underCap reports whether the member may still add these opens this hour,
// and if so books them. The member id lives in memory only, never stored.
func (uc *uiCounts) underCap(who string, counts map[string]int) bool {
	n := 0
	for _, c := range counts {
		n += c
	}
	now := uc.s.o.Now()
	uc.mu.Lock()
	defer uc.mu.Unlock()
	if now.Sub(uc.winStart) >= time.Hour || len(uc.perHuman) > uiCountsHumansMax {
		uc.winStart, uc.perHuman = now, map[string]int{}
	}
	if uc.perHuman[who]+n > uiCountsPerHumanPerHr {
		uc.dropped.Add(1)
		return false
	}
	uc.perHuman[who] += n
	return true
}

// write is the one writer, each batch under its own timeout.
func (uc *uiCounts) write() {
	for job := range uc.queue {
		ctx, cancel := context.WithTimeout(context.Background(), uiCountsInsertTimeout)
		err := uc.add(ctx, job)
		cancel()
		if err != nil {
			uc.drop("store: " + err.Error())
			continue
		}
		uc.stored.Add(1)
	}
}

// add recovers a store panic too: a broken insert never takes the hub down.
func (uc *uiCounts) add(ctx context.Context, job uiCountsJob) (err error) {
	defer func() {
		if recover() != nil {
			err = errPerfPanic
		}
	}()
	return uc.st.AddUIFeatureCounts(ctx, job.tenant, job.day, job.counts)
}

// drop counts a dropped batch and logs it at most once per minute.
func (uc *uiCounts) drop(why string) {
	uc.dropped.Add(1)
	now := uc.s.o.Now()
	uc.mu.Lock()
	logIt := uc.logged.IsZero() || now.Sub(uc.logged) >= uiCountsDropLogEvery
	if logIt {
		uc.logged = now
	}
	uc.mu.Unlock()
	if logIt {
		uc.s.o.Log.Warn().Str("why", why).Int64("queued", uc.queued.Load()).
			Int64("stored", uc.stored.Load()).Int64("dropped", uc.dropped.Load()).
			Msg("wui ui counts dropped")
	}
}

// uiCountsReadBody is the admin read. off is set when this hub's store
// keeps no counts.
type uiCountsReadBody struct {
	Off  bool                   `json:"off,omitempty"`
	Days int                    `json:"days"`
	Rows []store.UIFeatureCount `json:"rows"`
}

func (uc *uiCounts) handleRead(w http.ResponseWriter, r *http.Request) {
	s := uc.s
	t, _, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	days := uiCountsDaysDefault
	if v := r.URL.Query().Get("days"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > uiCountsDaysMax {
			writeErr(w, http.StatusBadRequest, "bad_query", "days is 1..90")
			return
		}
		days = n
	}
	if uc.st == nil {
		writeJSON(w, http.StatusOK, uiCountsReadBody{Off: true, Days: days, Rows: []store.UIFeatureCount{}})
		return
	}
	// days counts today: days=1 is today's row only.
	since := s.o.Now().UTC().Add(-time.Duration(days-1) * 24 * time.Hour)
	rows, err := uc.st.ListUIFeatureCounts(r.Context(), t.ID, since)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("ui counts read")
		writeErr(w, http.StatusInternalServerError, "internal", "ui counts unavailable")
		return
	}
	writeJSON(w, http.StatusOK, uiCountsReadBody{Days: days, Rows: rows})
}

// sweepUICounts is the retention of the usage counter
// (store.UIFeatureCountRetention), on the hub's retention sweep.
func (s *Server) sweepUICounts(ctx context.Context) {
	st, ok := s.o.Store.(store.UIFeatureCounts)
	if !ok {
		return
	}
	n, err := st.PruneUIFeatureCounts(ctx, s.o.Now().Add(-store.UIFeatureCountRetention))
	if err != nil {
		s.o.Log.Error().Err(err).Msg("wui_ui_feature_counts retention sweep")
		return
	}
	if n > 0 {
		s.o.Log.Info().Int("pruned", n).Msg("wui_ui_feature_counts retention sweep")
	}
}
