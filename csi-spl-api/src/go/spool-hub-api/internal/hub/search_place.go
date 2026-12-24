package hub

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// newSearchPlaces: how many searches run at once (SPL-9387), one fewer than
// the pool's connections, so searches that run up to their budget always
// leave one for sign-in. nil (a store without a pool) is no cap.
func newSearchPlaces(st store.Store) chan struct{} {
	p, ok := st.(interface{ Pool() *pgxpool.Pool })
	if !ok {
		return nil
	}
	return make(chan struct{}, searchPlacesOf(int(p.Pool().Config().MaxConns)))
}

func searchPlacesOf(conns int) int { return max(conns-1, 1) }

// statusClientClosed is what a search whose caller went away while it waited
// for a place answers (nginx's 499): not a 5xx, so no ERROR line and no
// sighting for a request nobody reads (SPL-9387).
const statusClientClosed = 499

// searchPlace waits for a place and returns the context the search runs under
// and the func that gives the place back. The wait is part of the search's
// budget: every statement of the search, the contact check included, gets
// what is left. false has answered: 503 search_budget when no place came in
// time; 499 when the caller went away while it waited.
func (s *Server) searchPlace(w http.ResponseWriter, r *http.Request) (context.Context, func(), bool) {
	start := time.Now()
	ctx, cancel := context.WithTimeout(r.Context(), s.o.SearchBudget+viewDeadlineGrace)
	left := func() context.Context {
		return store.WithStatementTimeout(ctx, max(s.o.SearchBudget-time.Since(start), time.Millisecond))
	}
	if s.searchPlaces == nil {
		return left(), cancel, true
	}
	late := time.NewTimer(s.o.SearchBudget)
	defer late.Stop()
	select {
	case s.searchPlaces <- struct{}{}:
		return left(), func() { <-s.searchPlaces; cancel() }, true
	case <-late.C:
		writeErr(w, http.StatusServiceUnavailable, searchBudgetToken, searchBudgetDetail)
	case <-ctx.Done():
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			writeErr(w, http.StatusServiceUnavailable, searchBudgetToken, searchBudgetDetail)
		} else {
			writeErr(w, statusClientClosed, "client_closed", "the request was cancelled")
		}
	}
	cancel()
	return nil, nil, false
}
