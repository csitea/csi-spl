package hub

import (
	"context"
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

// searchPlace waits for a place and returns the context the search runs under
// and the func that gives the place back. The wait is part of the search's
// budget: its statements get what is left. false has answered: 503
// search_budget when no place came in time; a cancelled request stops waiting
// at once.
func (s *Server) searchPlace(w http.ResponseWriter, r *http.Request) (context.Context, func(), bool) {
	start := time.Now()
	ctx, cancel := context.WithTimeout(r.Context(), s.o.SearchBudget+viewDeadlineGrace)
	if s.searchPlaces == nil {
		return ctx, cancel, true
	}
	late := time.NewTimer(s.o.SearchBudget)
	defer late.Stop()
	select {
	case s.searchPlaces <- struct{}{}:
		left := max(s.o.SearchBudget-time.Since(start), time.Millisecond)
		return store.WithStatementTimeout(ctx, left), func() { <-s.searchPlaces; cancel() }, true
	case <-late.C:
		writeErr(w, http.StatusServiceUnavailable, searchBudgetToken, searchBudgetDetail)
	case <-ctx.Done():
		writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
	}
	cancel()
	return nil, nil, false
}
