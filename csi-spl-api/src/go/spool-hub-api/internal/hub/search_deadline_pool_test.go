package hub_test

import (
	"context"
	"io"
	"net/http"
	"net/http/cookiejar"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

const slowSearch = "/v1/view/search?q=in%3Amessages+example"

// timedAnswer is one GET: its status, body, how long it took and the
// Access-Control-Allow-Origin it carried (the WUI reads no answer without it).
type timedAnswer struct {
	code  int
	body  string
	took  time.Duration
	allow string
}

func (r *doorRig) timedGet(tenant, path string) timedAnswer {
	start := time.Now()
	req, _ := http.NewRequest(http.MethodGet, r.e.url(tenant)+path, nil)
	req.Header.Set("Origin", wuiOrigin)
	resp, err := r.browser.Do(req)
	if err != nil {
		return timedAnswer{body: err.Error(), took: time.Since(start)}
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return timedAnswer{resp.StatusCode, string(b), time.Since(start), resp.Header.Get("Access-Control-Allow-Origin")}
}

// together runs n GETs of path at once and returns a wait for their answers.
func (r *doorRig) together(tenant, path string, n int) func() []timedAnswer {
	out := make([]timedAnswer, n)
	var wg sync.WaitGroup
	for i := range out {
		wg.Add(1)
		go func() {
			defer wg.Done()
			out[i] = r.timedGet(tenant, path)
		}()
	}
	return func() []timedAnswer { wg.Wait(); return out }
}

// lockMessages makes every statement that reads messages wait, the slow
// statement of these tests, until the returned release (idempotent).
func lockMessages(t *testing.T, dsn string) (pgx.Tx, func()) {
	t.Helper()
	ctx := context.Background()
	conn, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	tx, err := conn.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, `LOCK TABLE messages IN ACCESS EXCLUSIVE MODE`); err != nil {
		t.Fatal(err)
	}
	release := sync.OnceFunc(func() { tx.Rollback(ctx); conn.Close(ctx) }) //nolint:errcheck
	t.Cleanup(release)
	return tx, release
}

// TestSearchHasItsOwnLimit (Postgres, SPL-9387): a search whose statement
// takes longer than ViewTimeout but not SearchBudget answers 200 (it answered
// 503 at ViewTimeout, so the owner's 7 s was never reached), and one past
// SearchBudget answers 503 search_budget. CONTROL: another view behind the
// same lock is still cut at ViewTimeout with 503 view_timeout; its answer is
// also the event that says the search has outlived that limit.
//
//	SPOOL_TEST_PG_DSN=... go test ./internal/hub -run TestSearchHasItsOwnLimit -v
func TestSearchHasItsOwnLimit(t *testing.T) {
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN unset (run hub-pg.tst.sh)")
	}
	const view, budget = time.Second, 5 * time.Second
	t.Setenv("SPOOL_TEST_PG_DSN", dsn+"&pool_max_conns=2")
	r := newDoorRig(t, func(o *hub.Options) { o.ViewTimeout, o.SearchBudget = view, budget })
	tenant, _ := r.e.tenant()
	r.signIn(t, tenant)
	// Warm both connections with both statements (see viewsHoldPool).
	r.together(tenant, "/v1/view/channels", 2)()
	for _, a := range r.together(tenant, slowSearch, 2)() {
		if a.code != http.StatusOK {
			t.Fatalf("warm-up search: %d %s", a.code, a.body)
		}
	}

	tx, release := lockMessages(t, dsn)
	search := r.together(tenant, slowSearch, 1)
	channels := r.together(tenant, "/v1/view/channels", 1)
	waitLockWaiters(t, tx, 2)
	if a := channels()[0]; a.code != http.StatusServiceUnavailable || errToken([]byte(a.body)) != "view_timeout" {
		t.Errorf("CONTROL channels: %d after %s %s; want 503 view_timeout", a.code, a.took, a.body)
	}
	release()
	if a := search()[0]; a.code != http.StatusOK || a.took < view {
		t.Errorf("a search past the view limit, inside its budget: %d after %s %s; want 200", a.code, a.took, a.body)
	}

	_, release = lockMessages(t, dsn)
	defer release()
	a := r.together(tenant, slowSearch, 1)()[0]
	if a.code != http.StatusServiceUnavailable || errToken([]byte(a.body)) != "search_budget" || a.took < budget || a.allow != wuiOrigin {
		t.Errorf("a search past its budget: %d after %s %s, allow-origin %q; want 503 search_budget at %s for %s", a.code, a.took, a.body, a.allow, budget, wuiOrigin)
	}
}

// TestSearchesLeaveSignInAConnection (Postgres, SPL-9387): on a pool of 3
// with twice as many stuck searches, a fresh sign-in lands while every search
// is still running or waiting, so it waited for none of them. Without the cap
// it lands only once the first searches are cut at their budget. The waiting
// searches answer 503 search_budget like the running ones, and both carry the
// CORS header the WUI needs to read it.
func TestSearchesLeaveSignInAConnection(t *testing.T) {
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN unset (run hub-pg.tst.sh)")
	}
	t.Setenv("SPOOL_TEST_PG_DSN", dsn+"&pool_max_conns=3")
	r := newDoorRig(t, func(o *hub.Options) { o.ViewTimeout, o.SearchBudget = time.Second, 5*time.Second })
	tenant, _ := r.e.tenant()
	r.signIn(t, tenant)
	r.together(tenant, slowSearch, 6)() // warm (see viewsHoldPool)
	tx, release := lockMessages(t, dsn)
	defer release()
	var answered atomic.Int32
	var wg sync.WaitGroup
	for range 6 {
		wg.Go(func() {
			a := r.timedGet(tenant, slowSearch)
			answered.Add(1)
			if a.code != http.StatusServiceUnavailable || errToken([]byte(a.body)) != "search_budget" || a.allow != wuiOrigin {
				t.Errorf("a stuck search: %d after %s %s, allow-origin %q; want 503 search_budget for %s", a.code, a.took, a.body, a.allow, wuiOrigin)
			}
		})
	}
	waitLockWaiters(t, tx, 2)
	jar, _ := cookiejar.New(nil)
	fresh := &http.Client{Jar: jar, Transport: r.browser.Transport}
	start := time.Now()
	resp, err := fresh.Get("http://" + loginHost + "/api/v1/auth/google/start?redirect=/t&tenant=" + tenant)
	n, took := answered.Load(), time.Since(start)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	t.Logf("sign-in took %s, %d searches answered before it", took.Round(time.Millisecond), n)
	if n != 0 || strings.Contains(resp.Request.URL.String(), "auth_error") {
		t.Errorf("the sign-in waited for a search: %d answered first, %s, landed on %s", n, took, resp.Request.URL)
	}
	wg.Wait()
}
