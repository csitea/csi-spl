package hub_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-8557: a rollout stops a hub mid-sweep. On prd 2026-12-02..25 all 59
// `blocker issues: posts` ERROR lines were `context canceled`, each in the
// second its own instance logged `hub draining`. Memory, and Postgres under
// SPOOL_TEST_PG_DSN, where the cancelled read is the real one.

// sweepCut ends the sweep's context (cancel set) or fails the read (cancel
// nil) at the first read of site; "" is off.
type sweepCut struct {
	site   string
	cancel context.CancelFunc
}

func (c *sweepCut) at(ctx context.Context, site string) error {
	if c.site != site {
		return nil
	}
	if c.cancel == nil {
		return errors.New("read failed")
	}
	c.cancel()
	return ctx.Err()
}

// live is the error of a read that fails on a live context only: on a
// cancelled one the Postgres store below makes the real read.
func (c *sweepCut) live(ctx context.Context, site string) error {
	if err := c.at(ctx, site); ctx.Err() == nil {
		return err
	}
	return nil
}

const (
	cutPosts  = "blocker issues: posts"
	cutIssue  = "blocker issues: issue lookup"
	cutAnswer = "blocker issues: answer lookup"
	cutOpen   = "blocker issues: open issues"
)

type cutMemory struct {
	*store.Memory
	cut *sweepCut
}

func (s cutMemory) BlockerPosts(ctx context.Context, tenant string, since, until time.Time, limit int) ([]store.BlockerPost, error) {
	if err := s.cut.at(ctx, cutPosts); err != nil {
		return nil, err
	}
	return s.Memory.BlockerPosts(ctx, tenant, since, until, limit)
}

func (s cutMemory) IssueByTask(ctx context.Context, tenant, task string) (store.BlockerIssueRef, error) {
	if err := s.cut.at(ctx, cutIssue); err != nil {
		return store.BlockerIssueRef{}, err
	}
	return s.Memory.IssueByTask(ctx, tenant, task)
}

func (s cutMemory) BlockerAnswer(ctx context.Context, tenant string, q store.AnswerQuery) (store.TopicPost, bool, error) {
	if err := s.cut.at(ctx, cutAnswer); err != nil {
		return store.TopicPost{}, false, err
	}
	return s.Memory.BlockerAnswer(ctx, tenant, q)
}

func (s cutMemory) ListIssues(ctx context.Context, tenant string) ([]store.Issue, error) {
	if err := s.cut.at(ctx, cutOpen); err != nil {
		return nil, err
	}
	return s.Memory.ListIssues(ctx, tenant)
}

type cutPostgres struct {
	*store.Postgres
	cut *sweepCut
}

func (s cutPostgres) BlockerPosts(ctx context.Context, tenant string, since, until time.Time, limit int) ([]store.BlockerPost, error) {
	if err := s.cut.live(ctx, cutPosts); err != nil {
		return nil, err
	}
	return s.Postgres.BlockerPosts(ctx, tenant, since, until, limit)
}

func (s cutPostgres) IssueByTask(ctx context.Context, tenant, task string) (store.BlockerIssueRef, error) {
	if err := s.cut.live(ctx, cutIssue); err != nil {
		return store.BlockerIssueRef{}, err
	}
	return s.Postgres.IssueByTask(ctx, tenant, task)
}

func (s cutPostgres) BlockerAnswer(ctx context.Context, tenant string, q store.AnswerQuery) (store.TopicPost, bool, error) {
	if err := s.cut.live(ctx, cutAnswer); err != nil {
		return store.TopicPost{}, false, err
	}
	return s.Postgres.BlockerAnswer(ctx, tenant, q)
}

func (s cutPostgres) ListIssues(ctx context.Context, tenant string) ([]store.Issue, error) {
	if err := s.cut.live(ctx, cutOpen); err != nil {
		return nil, err
	}
	return s.Postgres.ListIssues(ctx, tenant)
}

func cutRig(t *testing.T) (*blockerRig, *sweepCut, *logBuf) {
	t.Helper()
	cut, l := &sweepCut{}, &logBuf{}
	r := newBlockerRig(t, func(o *hub.Options) {
		o.Log = zerolog.New(l)
		switch st := o.Store.(type) {
		case *store.Memory:
			o.Store = cutMemory{st, cut}
		case *store.Postgres:
			o.Store = cutPostgres{st, cut}
		default:
			t.Fatalf("no cut store for %T", st)
		}
	})
	return r, cut, l
}

// siteLines are the log lines of one sweep site at one level.
func siteLines(l *logBuf, level, site string) (out []string) {
	for _, line := range strings.Split(l.String(), "\n") {
		if strings.Contains(line, `"level":"`+level+`"`) && strings.Contains(line, `"message":"`+site) {
			out = append(out, line)
		}
	}
	return out
}

func TestBlockerSweepStoppedByShutdownLogsNoError(t *testing.T) {
	for _, site := range []string{cutPosts, cutIssue, cutAnswer, cutOpen} {
		t.Run(site, func(t *testing.T) {
			r, cut, l := cutRig(t)
			post := func() {
				for range 2 {
					r.post(t, r.tid, uid.New(), r.admin, r.target, "blocker", "Need the bucket name", r.base)
				}
			}
			if site != cutOpen { // making an issue lists the issues too
				post()
			}
			r.clock.set(r.base.Add(4 * time.Minute))
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			cut.site, cut.cancel = site, cancel
			if got := r.e.srv.SweepBlockerIssues(ctx, 24*time.Hour); got.Created != 0 {
				t.Fatalf("the stopped sweep created %d", got.Created)
			}
			if ctx.Err() == nil {
				t.Fatal("the sweep never made the read under test")
			}
			if got := siteLines(l, "error", "blocker issues"); len(got) != 0 {
				t.Errorf("%d ERROR lines of a stopped sweep, want 0: %s", len(got), got[0])
			}
			got := siteLines(l, "info", "blocker issues")
			if len(got) != 1 || !strings.Contains(got[0], `"stopped":true`) || !strings.Contains(got[0], site) {
				t.Errorf("want 1 INFO line stopped=true of %q, got %q", site, got)
			}
			// The next hub process's first tick makes up for the cut sweep.
			cut.site = ""
			if site == cutOpen {
				post()
			}
			r.e.srv.SweepBlockerIssues(context.Background(), 24*time.Hour)
			if n := len(r.blockerIssues(t, r.tid)); n != 2 {
				t.Errorf("after the next sweep: %d issues, want 2", n)
			}
		})
	}
}

// A read that fails on a live hub stays an ERROR.
func TestBlockerSweepFailedReadStaysError(t *testing.T) {
	for _, site := range []string{cutPosts, cutIssue, cutAnswer, cutOpen} {
		t.Run(site, func(t *testing.T) {
			r, cut, l := cutRig(t)
			if site != cutOpen {
				r.post(t, r.tid, uid.New(), r.admin, r.target, "blocker", "Need the bucket name", r.base)
			}
			r.clock.set(r.base.Add(4 * time.Minute))
			cut.site = site
			r.e.srv.SweepBlockerIssues(context.Background(), 24*time.Hour)
			if len(siteLines(l, "error", site)) == 0 {
				t.Errorf("no ERROR line of %q for a read that failed on a live hub", site)
			}
			if strings.Contains(l.String(), `"stopped":true`) {
				t.Error("a live failure logged stopped=true")
			}
			// Make the issue now: a blocker left open here is one more for the
			// next test's sweep of a shared Postgres.
			cut.site = ""
			r.e.srv.SweepBlockerIssues(context.Background(), 24*time.Hour)
		})
	}
}
