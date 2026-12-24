package hub

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestSearchPlace (SPL-9387): the cap follows the pool; a search that gets no
// place inside its budget answers 503 search_budget; one that waited runs on
// what is left; a cancelled one stops waiting at once and holds no place.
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

	s := server(50 * time.Millisecond)
	_, done, _ := s.searchPlace(httptest.NewRecorder(), req)
	rec := httptest.NewRecorder()
	if _, _, ok := s.searchPlace(rec, req); ok || rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), searchBudgetToken) {
		t.Errorf("no place in time: ok %v, %d %s", ok, rec.Code, rec.Body)
	}
	done()

	s = server(time.Hour)
	_, done, _ = s.searchPlace(httptest.NewRecorder(), req)
	ctx, cancel := context.WithCancel(req.Context())
	cancel()
	if _, _, ok := s.searchPlace(httptest.NewRecorder(), req.WithContext(ctx)); ok { // an hour's wait but for the cancel
		t.Error("a cancelled search got a place that is taken")
	}
	time.AfterFunc(20*time.Millisecond, done)
	ctx, done, ok := s.searchPlace(httptest.NewRecorder(), req)
	if left := store.StatementTimeout(ctx); !ok || left > time.Hour-10*time.Millisecond {
		t.Errorf("after a wait: ok %v, budget %s; want less than the whole hour", ok, left)
	}
	done()
	if len(s.searchPlaces) != 0 {
		t.Errorf("%d places still held", len(s.searchPlaces))
	}
}
