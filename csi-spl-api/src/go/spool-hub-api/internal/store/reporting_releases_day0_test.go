package store

import (
	"context"
	"errors"
	"testing"
	"time"
)

// SPL-9811 (spec 143 2.2, the "Since day 0" range): ReleaseFirstCommit is
// day 0 of the repos a report reads, the earliest commit the store holds,
// on both drivers. A commit dated before ReleaseDayZeroFloor (a 1970 clock)
// or at / after the window's end (a future date) is not day 0.
func TestReleaseFirstCommit(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			rr := st.(ReleaseReports)
			a, b := newTenant(t, st), newTenant(t, st)
			d0 := reportWindow(t)
			now := d0.AddDate(0, 0, 500)
			api, wui, empty, theirs := b4Repo(), b4Repo(), b4Repo(), b4Repo()
			b4Put(t, st, a, api, reportNote("v1.0.0", "feat", "api", "feat(api): first", d0.Add(5*time.Hour)),
				reportNote("v1.0.1", "fix", "api", "fix(api): later", d0.AddDate(0, 0, 30)),
				reportNote("", "fix", "api", "fix(api): a 1970 clock", time.Unix(0, 0).UTC()),
				reportNote("", "fix", "api", "fix(api): a future clock", now.AddDate(0, 0, 3)))
			b4Put(t, st, a, wui, reportNote("v1.0.0", "feat", "wui", "feat(wui): linked late", d0.AddDate(0, 0, 200)))
			b4Put(t, st, b, theirs, reportNote("v9.0.0", "feat", "x", "feat(x): another workspace", d0.AddDate(0, 0, -50)))
			cases := []struct {
				name   string
				tenant string
				repos  []string
				want   time.Time
				found  bool
			}{
				{"one repo", a, []string{api}, d0.Add(5 * time.Hour), true},
				{"the repo linked later", a, []string{wui}, d0.AddDate(0, 0, 200), true},
				{"two repos: the earlier first day", a, []string{wui, api}, d0.Add(5 * time.Hour), true},
				{"a repo with no commit", a, []string{empty}, time.Time{}, false},
				{"another workspace's repo", a, []string{theirs}, time.Time{}, false},
				{"its own workspace", b, []string{theirs}, d0.AddDate(0, 0, -50), true},
			}
			for _, c := range cases {
				got, found, err := rr.ReleaseFirstCommit(ctx, c.tenant, c.repos, now)
				if err != nil || found != c.found || !got.Equal(c.want) {
					t.Errorf("%s: got %v found=%v err=%v, want %v found=%v", c.name, got, found, err, c.want, c.found)
				}
			}
			if _, _, err := rr.ReleaseFirstCommit(ctx, a, nil, now); !errors.Is(err, ErrNoRepos) {
				t.Errorf("no repos: %v, want ErrNoRepos", err)
			}
			if _, _, err := rr.ReleaseFirstCommit(ctx, "", []string{api}, now); !errors.Is(err, ErrNoTenant) {
				t.Errorf("no tenant: %v, want ErrNoTenant", err)
			}
		})
	}
}
