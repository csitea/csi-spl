package hub_test

import (
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-9811 (spec 143 2.2, the "Since day 0" range): since=day0 reads from
// the UTC midnight of the first commit of the project (or of its one repo)
// to `to`, past the 400-day limit of a from / to window. The hub finds day
// 0; the browser sends none. CONTROLS: since with from is 400, an unknown
// since is 400, from / to over 400 days stays 400
// (TestReportingReleasesRefusals), another workspace's project is 404.

// day0Env is b5Two plus one commit of the default project 450 days before
// d0, and the window end 50 days after d0: a 501-day history.
func day0Env(t *testing.T) (e *env, tid, hum, side string, d0, end time.Time) {
	t.Helper()
	e, tid, hum, side, _, _, d0 = b5Two(t)
	if code, out := ingest(t, e, tid, reportRow(reportSHA(t), "v7.0.0", "feat(wui): day 0", d0.AddDate(0, 0, -450).Add(9*time.Hour))); code != http.StatusOK {
		t.Fatalf("ingest day 0: %d %v", code, out)
	}
	return e, tid, hum, side, d0, d0.AddDate(0, 0, 50)
}

func TestReleasesReportSinceDayZero(t *testing.T) {
	e, tid, hum, side, d0, end := day0Env(t)
	to := "&to=" + end.Format(time.RFC3339)
	cases := []struct {
		q       string
		from    time.Time
		commits float64
	}{
		{"since=day0", d0.AddDate(0, 0, -450), 2},
		{"since=day0&project=side", d0, 1},
		{"since=day0&project=side&repo=" + side, d0, 1},
		{"since=day0&repo=" + repoOf(tid, "main") + "&kind=feat", d0.AddDate(0, 0, -450), 2},
		{"since=day0&search=day+0", d0.AddDate(0, 0, -450), 1},
	}
	for _, c := range cases {
		code, out := call(t, e, tid, http.MethodGet, "/v1/reporting/releases/daily?"+c.q+to, hum, nil)
		if code != http.StatusOK || out["total_commits"] != c.commits || out["from"] != c.from.Format(time.RFC3339) || out["to"] != end.Format(time.RFC3339) {
			t.Errorf("daily ?%s: %d total=%v from=%v to=%v, want %v commits from %s", c.q, code, out["total_commits"], out["from"], out["to"], c.commits, c.from.Format(time.RFC3339))
		}
		code, out = call(t, e, tid, http.MethodGet, "/v1/reporting/releases/commits?limit=1&"+c.q+to, hum, nil)
		if notes, _ := out["notes"].([]any); code != http.StatusOK || out["total"] != c.commits || len(notes) != 1 {
			t.Errorf("commits ?%s: %d %v, want %v in all, a page of 1", c.q, code, out, c.commits)
		}
	}
}

// A project whose repo holds no commit reads from today's UTC midnight with
// no rows; a workspace with no project answers as it does for every range.
func TestReleasesReportSinceDayZeroEmpty(t *testing.T) {
	e, tid, hum := releaseEnv(t)
	code, out := call(t, e, tid, http.MethodGet, "/v1/reporting/releases/daily?since=day0", hum, nil)
	today := time.Now().UTC().Truncate(24 * time.Hour) // after the call: a midnight between them reads yesterday
	from, _ := time.Parse(time.RFC3339, out["from"].(string))
	if code != http.StatusOK || out["total_commits"].(float64) != 0 || !from.Equal(today) && !from.Equal(today.AddDate(0, 0, -1)) {
		t.Fatalf("daily of an empty project: %d %v, want 0 commits from %s", code, out, today.Format(time.RFC3339))
	}
	bare, _ := e.tenant()
	code, out = call(t, e, bare, http.MethodGet, "/v1/reporting/releases/commits?since=day0", seat(t, e, bare, rbac.Developer), nil)
	if notes, ok := out["notes"].([]any); code != http.StatusOK || !ok || len(notes) != 0 {
		t.Fatalf("commits with no project: %d %v", code, out)
	}
}

func TestReleasesReportSinceDayZeroRefusals(t *testing.T) {
	e, tid, hum, _, _, _ := day0Env(t)
	for _, path := range []string{
		"/v1/reporting/releases/daily?since=day0&from=2026-01-01",
		"/v1/reporting/releases/daily?since=day1",
		"/v1/reporting/releases/commits?since=all",
	} {
		if code, out := call(t, e, tid, http.MethodGet, path, hum, nil); code != http.StatusBadRequest || out["error"] != "bad_query" {
			t.Errorf("%s: %d %v, want 400 bad_query", path, code, out)
		}
	}
	other, _ := e.tenant()
	for _, path := range []string{"/v1/reporting/releases/daily?since=day0&project=side", "/v1/reporting/releases/commits?since=day0&project=side"} {
		if code, out := call(t, e, other, http.MethodGet, path, seat(t, e, other, rbac.Developer), nil); code != http.StatusNotFound || out["error"] != "unknown_project" {
			t.Errorf("another workspace %s: %d %v, want 404 unknown_project", path, code, out)
		}
	}
}
