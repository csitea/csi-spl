package hub

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The view deadline (SPL-2866, the prd incident of 2026-10-22): /v1/view/*
// requests took 100..164 s and then answered 500, while each held one of the
// instance's few pool connections (cnf SPOOL_HUB_DB_MAX_CONNS) or queued for
// one; sign-in, queued behind them, gave up at its own 10 s with a 503 while
// Postgres had free connections. A view request now has a hard limit,
// Options.ViewTimeout (cnf SPOOL_HUB_VIEW_TIMEOUT):
//
//   - each statement it runs carries statement_timeout = the limit
//     (store.WithStatementTimeout): Postgres cancels it and the connection
//     goes back to the pool whole;
//   - its context ends viewDeadlineGrace later: that bounds the pool wait and
//     a request of many statements, and frees its connection either way;
//   - a 5xx the handler answers once the limit has passed becomes
//     503 view_timeout, which says what happened, in place of a bare 500.
//
// GET /v1/view/search alone has its own limit, Options.SearchBudget (the
// owner's 7 s), and past it answers its own token, 503 search_budget
// (SPL-9387: under the 5 s of the other views the 7 s was never reached).
//
// It holds with ViewTimeout 0 too, when the other views have no limit.
//
// OPTIONS and an upgrade are not views and pass untouched.

// viewDeadlineGrace is how much longer the request's context lives than its
// statement budget, so a single slow statement is cancelled by Postgres
// (connection kept) before the context closes the connection under it; the
// same +1 s as search's own budget (search.go).
const viewDeadlineGrace = time.Second

// viewTimeoutToken is the error token of a view cut at its limit.
const viewTimeoutToken = "view_timeout"

// viewLimitFor is the limit of a view path, and the error a view cut at it
// answers.
func (s *Server) viewLimitFor(path string) (limit time.Duration, token, detail string) {
	if path == searchPath && s.o.SearchBudget > 0 {
		return s.o.SearchBudget, searchBudgetToken, searchBudgetDetail
	}
	return s.o.ViewTimeout, viewTimeoutToken, fmt.Sprintf("the view ran past its %s limit; try again", s.o.ViewTimeout)
}

func (s *Server) viewDeadline(next http.Handler) http.Handler {
	if s.o.ViewTimeout <= 0 && s.o.SearchBudget <= 0 {
		return next
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		limit, token, detail := s.viewLimitFor(r.URL.Path)
		// ViewTimeout 0 leaves the other views unwrapped; the search keeps its
		// budget either way (SPL-9387).
		if limit <= 0 || r.Method == http.MethodOptions || !strings.HasPrefix(r.URL.Path, etagPrefix) || r.Header.Get("Upgrade") != "" {
			next.ServeHTTP(w, r)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), limit+viewDeadlineGrace)
		defer cancel()
		ctx = store.WithStatementTimeout(ctx, limit)
		vw := &viewDeadlineWriter{ResponseWriter: w, ctx: ctx, start: time.Now(), limit: limit, token: token, detail: detail}
		next.ServeHTTP(vw, r.WithContext(ctx))
	})
}

// viewDeadlineWriter turns a 5xx answered past the limit into a 503 with the
// path's token (viewLimitFor). The handler's own cause is still the one the
// ERROR line logs: writeErr notes it (noteCause, through Unwrap) before its
// header.
type viewDeadlineWriter struct {
	http.ResponseWriter
	ctx      context.Context
	start    time.Time
	limit    time.Duration
	token    string
	detail   string
	wrote    bool
	timedOut bool
}

func (v *viewDeadlineWriter) WriteHeader(code int) {
	if v.wrote {
		return
	}
	v.wrote = true
	if code >= 500 && v.pastLimit() {
		v.timedOut = true
		v.Header().Del("Content-Length")
		wire.WriteError(v.ResponseWriter, http.StatusServiceUnavailable, v.token, v.detail)
		return
	}
	v.ResponseWriter.WriteHeader(code)
}

// pastLimit: the context's deadline fired, or the request has run its limit
// (a statement Postgres cancelled at statement_timeout ends before it).
func (v *viewDeadlineWriter) pastLimit() bool {
	return errors.Is(v.ctx.Err(), context.DeadlineExceeded) || time.Since(v.start) >= v.limit
}

func (v *viewDeadlineWriter) Write(b []byte) (int, error) {
	if !v.wrote {
		v.WriteHeader(http.StatusOK)
	}
	if v.timedOut {
		return len(b), nil // the handler's error body; the 503 is sent
	}
	return v.ResponseWriter.Write(b)
}

func (v *viewDeadlineWriter) Flush() {
	if f, ok := v.ResponseWriter.(http.Flusher); ok && !v.timedOut {
		f.Flush()
	}
}

func (v *viewDeadlineWriter) Unwrap() http.ResponseWriter { return v.ResponseWriter }
