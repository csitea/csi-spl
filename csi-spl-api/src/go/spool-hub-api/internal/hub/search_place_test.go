package hub

import (
	"bytes"
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestSearchPlace (SPL-9387): the cap follows the pool; a store without a pool
// has no cap; a search that gets no place inside its budget answers 503
// search_budget; one that waited runs on what is left and ends inside its
// budget + grace; a cancelled one stops waiting at once, answers 499 (never a
// 5xx) and holds no place; a caller deadline that ends the wait is 503
// search_budget.
func TestSearchPlace(t *testing.T) {
	for conns, want := range map[int]int{1: 1, 2: 1, 4: 3, 8: 7} {
		if got := searchPlacesOf(conns); got != want {
			t.Errorf("pool %d: %d places, want %d", conns, got, want)
		}
	}
	server := func(budget time.Duration) *Server {
		return &Server{o: Options{SearchBudget: budget}, searchPlaces: make(chan struct{}, 1)}
	}
	req := httptest.NewRequest(http.MethodGet, searchPath, nil)

	// A deadline is checked against the moment searchPlace returned: it began
	// no later, so its budget + grace ends no later than that + budget + grace.
	nocap := &Server{o: Options{SearchBudget: time.Hour}}
	ctx, done, ok := nocap.searchPlace(httptest.NewRecorder(), req)
	end := time.Now()
	if dl, has := ctx.Deadline(); !ok || !has || dl.Sub(end) > time.Hour+viewDeadlineGrace {
		t.Errorf("no cap: ok %v, deadline %v in %s; want a place at once and %s + %s", ok, has, dl.Sub(end), time.Hour, viewDeadlineGrace)
	}
	if left := store.StatementTimeout(ctx); left <= 0 || left > time.Hour {
		t.Errorf("no cap: statement budget %s, want what is left of the hour", left)
	}
	done()

	s := server(50 * time.Millisecond)
	_, done, _ = s.searchPlace(httptest.NewRecorder(), req)
	rec := httptest.NewRecorder()
	if _, _, ok := s.searchPlace(rec, req); ok || rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), searchBudgetToken) {
		t.Errorf("no place in time: ok %v, %d %s", ok, rec.Code, rec.Body)
	}
	done()

	s = server(time.Hour)
	_, done, _ = s.searchPlace(httptest.NewRecorder(), req)
	cctx, cancel := context.WithCancel(req.Context())
	cancel()
	rec = httptest.NewRecorder()
	if _, _, ok := s.searchPlace(rec, req.WithContext(cctx)); ok || rec.Code != statusClientClosed { // an hour's wait but for the cancel
		t.Errorf("a cancelled wait: ok %v, %d %s; want %d, never a 5xx", ok, rec.Code, rec.Body, statusClientClosed)
	}
	dctx, dcancel := context.WithDeadline(req.Context(), time.Now())
	defer dcancel()
	rec = httptest.NewRecorder()
	if _, _, ok := s.searchPlace(rec, req.WithContext(dctx)); ok || rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), searchBudgetToken) {
		t.Errorf("a caller deadline ends the wait: ok %v, %d %s; want 503 %s", ok, rec.Code, rec.Body, searchBudgetToken)
	}
	if len(s.searchPlaces) != 1 {
		t.Errorf("%d places held after the ended waits, want only the first search's", len(s.searchPlaces))
	}
	time.AfterFunc(20*time.Millisecond, done) // the first search, ending later: a fixture
	start := time.Now()
	ctx, done, ok = s.searchPlace(httptest.NewRecorder(), req)
	end = time.Now()
	waited, left := end.Sub(start), store.StatementTimeout(ctx)
	dl, _ := ctx.Deadline()
	if !ok || left > time.Hour-10*time.Millisecond || waited+left > time.Hour+viewDeadlineGrace || dl.Sub(start) > waited+time.Hour+viewDeadlineGrace {
		t.Errorf("after a wait of %s: ok %v, budget %s, deadline in %s; want what is left, inside %s + %s", waited, ok, left, dl.Sub(start), time.Hour, viewDeadlineGrace)
	}
	done()
	if len(s.searchPlaces) != 0 {
		t.Errorf("%d places still held", len(s.searchPlaces))
	}
}

// TestSearchPlaceCancelledIsNo5xx (SPL-9387 W1): a request cancelled while it
// waits for a place, through the middleware and the view deadline the hub
// mounts, answers 499 and writes no "http 5xx" line and no sighting. CONTROL:
// a 500 through the same chain does both.
func TestSearchPlaceCancelledIsNo5xx(t *testing.T) {
	var logs bytes.Buffer
	s, err := New(Options{Store: store.NewMemory(), Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test", Log: zerolog.New(&logs)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Shutdown)
	s.searchPlaces = make(chan struct{}, 1)
	s.searchPlaces <- struct{}{} // every place taken
	chain := s.middleware(s.viewDeadline(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("control") != "" {
			writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
			return
		}
		if _, done, ok := s.searchPlace(w, r); ok {
			done()
		}
	})))
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	rec := httptest.NewRecorder()
	chain.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, searchPath+"?q=x", nil).WithContext(ctx))
	if rec.Code != statusClientClosed {
		t.Errorf("a cancelled wait answered %d %s, want %d", rec.Code, rec.Body, statusClientClosed)
	}
	if strings.Contains(logs.String(), "http 5xx") || len(s.Evlog().take(time.Now()).groups) != 0 {
		t.Errorf("a cancelled wait logged a 5xx or a sighting: %s", logs.String())
	}
	chain.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodGet, searchPath+"?q=x&control=1", nil))
	if !strings.Contains(logs.String(), "http 5xx") || len(s.Evlog().take(time.Now()).groups) == 0 {
		t.Errorf("CONTROL: a 500 logged no 5xx line or no sighting: %s", logs.String())
	}
}

// placeStore is the memory store whose message search runs the test's func.
type placeStore struct {
	*store.Memory
	search func(ctx context.Context) error
}

func (p *placeStore) SearchMessages(ctx context.Context, _ string, _ store.SearchQuery) ([]store.SearchMsgRow, error) {
	return nil, p.search(ctx)
}

// TestHandleSearchGivesThePlaceBack (SPL-9387): handleSearch gives its place
// back however the search ends: a store error (500), a panic, and a caller
// that goes away mid-statement. CONTROL: a search that works answers 200.
func TestHandleSearchGivesThePlaceBack(t *testing.T) {
	ps := &placeStore{Memory: store.NewMemory()}
	s, err := New(Options{Store: ps, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test", ViewDoor: ViewDoorOff, SearchRatePerMin: 1000})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Shutdown)
	s.searchPlaces = make(chan struct{}, 1)
	run := func(ctx context.Context) int {
		rec := httptest.NewRecorder()
		func() {
			defer func() { recover() }() //nolint:errcheck // the panic case
			s.handleSearch(rec, httptest.NewRequest(http.MethodGet, searchPath+"?q=in%3Amessages+example", nil).WithContext(ctx), store.Tenant{ID: "t1"})
		}()
		return rec.Code
	}
	for _, c := range []struct {
		name   string
		want   int
		search func(ctx context.Context, entered chan<- struct{}) error
	}{
		{"a store error", http.StatusInternalServerError, func(context.Context, chan<- struct{}) error { return errors.New("planted") }},
		{"a panic", http.StatusOK, func(context.Context, chan<- struct{}) error { panic("planted") }}, // the recorder's default: nothing written
		// Its status is not this test's (a cancel mid-statement answers 500
		// as before SPL-9387); only the place is.
		{"a caller gone", 0, func(ctx context.Context, entered chan<- struct{}) error {
			close(entered)
			<-ctx.Done()
			return ctx.Err()
		}},
	} {
		entered := make(chan struct{})
		ps.search = func(ctx context.Context) error { return c.search(ctx, entered) }
		ctx, cancel := context.WithCancel(context.Background())
		go func() { <-entered; cancel() }() // the caller goes once the statement runs
		code := run(ctx)
		cancel()
		if (c.want != 0 && code != c.want) || len(s.searchPlaces) != 0 {
			t.Errorf("%s: %d, %d places still held; want %d and none", c.name, code, len(s.searchPlaces), c.want)
		}
	}
	ps.search = func(context.Context) error { return nil }
	if code := run(context.Background()); code != http.StatusOK || len(s.searchPlaces) != 0 {
		t.Errorf("CONTROL: a search that works = %d, %d places held", code, len(s.searchPlaces))
	}
}
