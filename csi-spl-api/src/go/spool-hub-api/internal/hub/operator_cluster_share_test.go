package hub_test

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// shareRouteEnv is operatorEnv on Thursday 2026-12-03 with no schedule left by
// another test: the sweep sums every row of the database.
func shareRouteEnv(t *testing.T) (e *env, op, other string, who, whoOther map[string]string) {
	t.Helper()
	e, op, other, who, whoOther = operatorEnv(t, func(op, _ string) string { return op },
		func(o *hub.Options) {
			o.Now = func() time.Time { return time.Date(2026, 12, 3, 0, 0, 0, 0, time.UTC) }
			o.OperatorVerify, o.OperatorAudience, o.OperatorEmails = opWSVerify(new(atomic.Int32)), opWSAud, []string{operatorSA}
		})
	cs, ctx := e.st.(store.ClusterShareStore), context.Background()
	left, err := cs.ClusterShares(ctx)
	for _, c := range left {
		err = errors.Join(err, cs.DeleteClusterShare(ctx, c.WorkspaceID, store.ClusterShareActor{Tenant: op, Hum: "HUM-1"}, time.Now()))
	}
	if err != nil {
		t.Fatal(err)
	}
	return
}

func sharePath(ws string) string { return opPath + "/" + ws + "/cluster-share" }

// shareBody is a Europe/Berlin schedule with one window.
func shareBody(min, max int, start, end string, days ...int) map[string]any {
	return map[string]any{"timezone": "Europe/Berlin", "windows": []any{
		map[string]any{"days": days, "start": start, "end": end, "min_pct": min, "max_pct": max}}}
}

// TestOperatorClusterShareRBAC: AC-12's operator half (control C4) and the
// reader's line of spec 199 5.1.
func TestOperatorClusterShareRBAC(t *testing.T) {
	e, op, other, who, whoOther := shareRouteEnv(t)
	path, body := sharePath(other), shareBody(75, 100, "08:00", "18:00", 1, 2, 3, 4, 5)
	try := func(tenant, hum, method string, want int) map[string]any {
		t.Helper()
		code, got := call(t, e, tenant, method, path, hum, body)
		if code != want || (want == http.StatusForbidden && got["permission"] != "operator.workspaces") {
			t.Errorf("%s by %q of %s = %d %v, want %d", method, hum, tenant, code, got, want)
		}
		return got
	}
	for _, r := range append([]string{""}, rbac.RoleIDs...) {
		for _, m := range []string{http.MethodGet, http.MethodPut, http.MethodDelete} {
			try(other, whoOther[r], m, http.StatusForbidden) // the workspace's own admin included
			if r != rbac.Admin && (r != rbac.ProductOwner || m != http.MethodGet) {
				try(op, who[r], m, http.StatusForbidden)
			}
		}
	}
	if got := try(op, who[rbac.Admin], http.MethodGet, 200); got["schedule"] != nil || got["can_edit"] != true || got["workspace_id"] != other {
		t.Errorf("no schedule (a refused PUT stored one?): %v", got)
	}
	if got := try(op, who[rbac.Admin], http.MethodPut, 200); got["updated_by"] != who[rbac.Admin] {
		t.Errorf("PUT: %v", got)
	}
	got := try(op, who[rbac.ProductOwner], http.MethodGet, 200)
	if sc, _ := got["schedule"].(map[string]any); got["can_edit"] != false || sc["enabled"] != true || sc["default_max_pct"] != 100.0 {
		t.Errorf("a reader's GET: %v, want can_edit false and the defaults of absent fields", got)
	}
	try(op, who[rbac.Admin], http.MethodDelete, 204)
	try(op, who[rbac.Admin], http.MethodDelete, 404) // it has none any more
	for _, x := range []struct {
		method, token string
		want          int
	}{{"PUT", "unlisted", 403}, {"PUT", "listed", 200}, {"GET", "listed", 200}, {"DELETE", "listed", 204}, {"OPTIONS", "", 204}} {
		if code, got := opWSCall(t, e, op, x.method, path, x.token, "", body); code != x.want || (code == 200 && got["can_edit"] != true) {
			t.Errorf("%s by service account %q = %d %v, want %d", x.method, x.token, code, got, x.want)
		}
	}
}

// TestOperatorClusterShareAnswers: AC-08 at the route and every refusal of 5.2.
func TestOperatorClusterShareAnswers(t *testing.T) {
	e, op, other, who, _ := shareRouteEnv(t)
	put := func(ws string, body map[string]any, want int, token any) map[string]any {
		t.Helper()
		code, got := call(t, e, op, http.MethodPut, sharePath(ws), who[rbac.Admin], body)
		if code != want || got["error"] != token {
			t.Errorf("PUT %v = %d %v, want %d %v", body, code, got, want, token)
		}
		return got
	}
	put(op, shareBody(75, 100, "08:00", "18:00", 1, 2, 3, 4, 5), 200, nil)
	got := put(other, shareBody(30, 100, "17:00", "19:00", 1), 400, "schedule_overcommit")
	if ws, _ := got["workspaces"].([]any); got["at"] != "2026-12-07T16:00:00Z" || got["sum_min_pct"] != 105.0 || len(ws) != 2 {
		t.Errorf("overcommit: %v, want 105 at Monday 16:00Z of 2 workspaces", got)
	}
	put(other, shareBody(25, 100, "17:00", "19:00", 1), 200, nil) // exactly 100, and two maxima of 100

	with := func(k string, v any) map[string]any {
		b := shareBody(1, 100, "17:00", "19:00", 1)
		b[k] = v
		return b
	}
	win := shareBody(1, 100, "18:00", "20:00", 1)["windows"].([]any)[0]
	put(other, with("colour", "red"), 400, "bad_json")
	put(other, with("workspace_id", op), 400, "bad_schedule")
	put(other, with("timezone", "Mars/Base"), 400, "bad_schedule")
	put(other, with("windows", []any{win, win}), 400, "bad_schedule")
	put(other, shareBody(50, 40, "17:00", "19:00", 1), 400, "bad_schedule")
	put(newTenantID("no"), shareBody(1, 100, "17:00", "19:00", 1), 404, "not_found")
}

// TestOperatorClusterShareNotMigrated: a hub ahead of rdb 0450 says so.
func TestOperatorClusterShareNotMigrated(t *testing.T) {
	w := httptest.NewRecorder()
	hub.WriteClusterShareErr(w, fmt.Errorf("read: %w", &pgconn.PgError{Code: "42P01"}))
	if w.Code != http.StatusServiceUnavailable || !strings.Contains(w.Body.String(), `"not_migrated"`) {
		t.Errorf("no table = %d %s, want 503 not_migrated", w.Code, w.Body)
	}
}
