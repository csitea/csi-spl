package store

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"sync"
	"testing"
	"time"
)

// moveFixture is one tenant with five issues on topic old: wip, todo (also
// linking other), done, diss and an archived wip; plus one on another topic.
type moveFixture struct {
	tn, old, nu, other                       string
	wip, todo, done, diss, archived, outside int
}

func newMoveFixture(t *testing.T, s Store) moveFixture {
	t.Helper()
	ctx := context.Background()
	is := s.(Issues)
	now := time.Now().UTC().Truncate(time.Microsecond)
	f := moveFixture{tn: newTenant(t, s), old: uuid4(), nu: uuid4(), other: uuid4()}
	mk := func(title, status string, ds ...string) int {
		i, err := is.CreateIssue(ctx, Issue{TenantID: f.tn, Title: title, Status: status, TaskID: uuid4(), CreatedBy: "HUM-1", Discussions: ds}, now)
		if err != nil {
			t.Fatalf("create %s: %v", title, err)
		}
		return i.Number
	}
	f.wip = mk("wip", IssueWIP, f.old)
	f.todo = mk("todo", IssueTodo, f.old, f.other)
	f.done = mk("done", IssueDone, f.old)
	f.diss = mk("diss", IssueDiss, f.old)
	f.archived = mk("archived", IssueWIP, f.old)
	f.outside = mk("outside", IssueWIP, f.other)
	if _, _, err := is.ArchiveIssue(ctx, f.tn, f.archived, "HUM-1", now, false); err != nil {
		t.Fatalf("archive: %v", err)
	}
	return f
}

// SPL-8900 (spec 034, re-incarnate): the open issues of the old topic move to
// the new one; closed, archived and other topics' issues keep their links;
// another tenant's issues are never touched. Memory and, with
// SPOOL_TEST_PG_DSN, Postgres.
func TestMoveOpenIssueDiscussions(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			d, mv := s.(IssueDiscussions), s.(IssueDiscussionMover)
			f := newMoveFixture(t, s)
			g := newMoveFixture(t, s) // another tenant, same shape
			now := time.Now().UTC().Truncate(time.Microsecond)
			if _, err := mv.MoveOpenIssueDiscussions(ctx, f.tn, f.old, f.old, "c-1", now); !errors.Is(err, ErrInvalidIssue) {
				t.Fatalf("same topic: %v, want ErrInvalidIssue", err)
			}
			got, err := mv.MoveOpenIssueDiscussions(ctx, f.tn, f.old, f.nu, "c-1", now)
			if err != nil {
				t.Fatal(err)
			}
			want := []int{f.wip, f.todo}
			sort.Ints(want)
			if fmt.Sprint(got) != fmt.Sprint(want) {
				t.Fatalf("moved %v, want %v (wip and todo only)", got, want)
			}
			for n, w := range map[int][]string{f.wip: {f.nu}, f.todo: {f.nu, f.other}, f.done: {f.old}, f.diss: {f.old}, f.outside: {f.other}} {
				if l := linkedTasks(t, d, f.tn, n); !sameTasks(l, w...) {
					t.Fatalf("issue %d links %v, want %v", n, l, w)
				}
			}
			if l := linkedTasks(t, d, g.tn, g.wip); !sameTasks(l, g.old) {
				t.Fatalf("other tenant's issue moved: %v", l)
			}
			again, err := mv.MoveOpenIssueDiscussions(ctx, f.tn, f.old, f.nu, "c-1", now)
			if err != nil || len(again) != 0 {
				t.Fatalf("second move: %v %v, want none", again, err)
			}
		})
	}
}

// SPL-8900: an issue that already links the new topic loses only the old link.
func TestMoveOpenIssueDiscussionsAlreadyLinked(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			d, mv := s.(IssueDiscussions), s.(IssueDiscussionMover)
			f := newMoveFixture(t, s)
			now := time.Now().UTC().Truncate(time.Microsecond)
			if _, err := d.LinkIssueDiscussion(ctx, f.tn, f.wip, f.nu, "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			if _, err := mv.MoveOpenIssueDiscussions(ctx, f.tn, f.old, f.nu, "c-1", now); err != nil {
				t.Fatal(err)
			}
			if l := linkedTasks(t, d, f.tn, f.wip); !sameTasks(l, f.nu) {
				t.Fatalf("links %v, want [%s]", l, f.nu)
			}
		})
	}
}

// SPL-8900, two writers (Postgres only): two moves of the same topic at once
// move each issue once - the union of their answers has no number twice - and
// every open issue ends on the new topic alone. Red without FOR UPDATE OF d
// and the RowsAffected check: both answers list the same issues.
func TestMoveOpenIssueDiscussionsTwoWriters(t *testing.T) {
	ss := drivers(t)
	s, ok := ss["postgres"]
	if !ok {
		t.Skip("SPOOL_TEST_PG_DSN unset")
	}
	ctx := context.Background()
	d, mv := s.(IssueDiscussions), s.(IssueDiscussionMover)
	f := newMoveFixture(t, s)
	now := time.Now().UTC().Truncate(time.Microsecond)
	var wg sync.WaitGroup
	outs := make([][]int, 2)
	errs := make([]error, 2)
	start := make(chan struct{})
	for k := range outs {
		wg.Add(1)
		go func(k int) {
			defer wg.Done()
			<-start
			outs[k], errs[k] = mv.MoveOpenIssueDiscussions(ctx, f.tn, f.old, f.nu, fmt.Sprintf("c-%d", k), now)
		}(k)
	}
	close(start)
	wg.Wait()
	seen := map[int]int{}
	for k := range outs {
		if errs[k] != nil {
			t.Fatalf("writer %d: %v", k, errs[k])
		}
		for _, n := range outs[k] {
			seen[n]++
		}
	}
	if len(seen) != 2 || seen[f.wip] != 1 || seen[f.todo] != 1 {
		t.Fatalf("moves %v / %v, want wip and todo once each", outs[0], outs[1])
	}
	if l := linkedTasks(t, d, f.tn, f.wip); !sameTasks(l, f.nu) {
		t.Fatalf("wip links %v", l)
	}
}
