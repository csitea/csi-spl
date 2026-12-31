package store

import (
	"context"
	"errors"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0347 (SPL-7177, spec 039 section Reviewer) on memory and, with SPOOL_TEST_PG_DSN,
// Postgres: an issue carries its current reviewer, an agent id or
// <ID>@<box>; create, update, clear, every read (get, list, sheet) and the
// history of each round. A guest, a legacy id and a bad box are refused; an
// agent no roster announces is stored as given (a queued R7 seat).
func TestIssueReviewer(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			t0 := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
			at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
			is, hs := s.(Issues), s.(IssueHistories)
			a := uid("irv-")
			if err := s.CreateTenant(ctx, Tenant{ID: a, RootPubKey: pubkey()}); err != nil {
				t.Fatal(err)
			}
			for _, bad := range []string{"HUM-", "HUM-1@box-a", "hum-1", "GST-2", "CLE-01", "bob", "a-000", "a-123@", "a-123@Box", "a-123@box-a@b"} {
				in := Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "x", TaskID: uuid4(), CreatedBy: "HUM-1", Reviewer: bad}
				if _, err := is.CreateIssue(ctx, in, at(0)); !errors.Is(err, ErrInvalidIssue) || !strings.Contains(err.Error(), "reviewer") {
					t.Fatalf("reviewer %q: %v", bad, err)
				}
			}
			one, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "first", TaskID: uuid4(),
				CreatedBy: "HUM-1", Reviewer: "a-336@box-a"}, at(0))
			if err != nil || one.Reviewer != "a-336@box-a" {
				t.Fatalf("create: %+v %v", one, err)
			}
			none, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "none", TaskID: uuid4(), CreatedBy: "HUM-1"}, at(0))
			if err != nil || none.Reviewer != "" {
				t.Fatalf("create without: %+v %v", none, err)
			}
			second, cleared := "c-512", ""
			if got, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Reviewer: &second}, "c-001", at(1)); err != nil || got.Reviewer != second {
				t.Fatalf("update: %+v %v", got, err)
			}
			bad := "GST-1"
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Reviewer: &bad}, "c-001", at(2)); !errors.Is(err, ErrInvalidIssue) {
				t.Fatalf("update to a guest: %v", err)
			}
			if got, err := is.GetIssue(ctx, a, one.Number); err != nil || got.Reviewer != second {
				t.Fatalf("get after a refused update: %+v %v", got, err)
			}
			title := "renamed" // a patch without the reviewer keeps it
			if got, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Title: &title}, "HUM-2", at(2)); err != nil || got.Reviewer != second {
				t.Fatalf("keep: %+v %v", got, err)
			}
			list, err := is.ListIssues(ctx, a)
			if err != nil {
				t.Fatal(err)
			}
			for _, i := range list {
				if want := map[int]string{one.Number: second, none.Number: ""}[i.Number]; i.Reviewer != want {
					t.Fatalf("list %d: %q, want %q", i.Number, i.Reviewer, want)
				}
			}
			if sh, ok := s.(interface {
				ListIssueSheet(context.Context, string) ([]Issue, error)
			}); ok {
				rows, err := sh.ListIssueSheet(ctx, a)
				if err != nil || len(rows) != 2 {
					t.Fatalf("sheet: %+v %v", rows, err)
				}
				for _, i := range rows {
					if i.Number == one.Number && i.Reviewer != second {
						t.Fatalf("sheet reviewer: %+v", i)
					}
				}
			}
			if got, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Reviewer: &cleared}, "c-001", at(3)); err != nil || got.Reviewer != "" {
				t.Fatalf("clear: %+v %v", got, err)
			}
			got, err := hs.IssueHistory(ctx, a, one.Number, IssueHistoryReader{})
			if err != nil {
				t.Fatal(err)
			}
			var lines []string
			for _, e := range got {
				if e.Field == "reviewer" {
					lines = append(lines, e.At.Sub(t0).String()+" "+e.Actor+" "+deref(e.Old)+"->"+deref(e.New))
				}
			}
			want := []string{"1m0s c-001 a-336@box-a->c-512", "3m0s c-001 c-512->"}
			if strings.Join(lines, "\n") != strings.Join(want, "\n") {
				t.Fatalf("reviewer history:\n%s\nwant:\n%s", strings.Join(lines, "\n"), strings.Join(want, "\n"))
			}
		})
	}
}

// SPL-9229 (rdb 0422): a member is a reviewer, and gets the Flow watch an
// assignee gets, on create and on update, once each; an agent gets none.
func TestIssueReviewerMemberWatched(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			is := s.(Issues)
			a := uid("irw-")
			if err := s.CreateTenant(ctx, Tenant{ID: a, RootPubKey: pubkey()}); err != nil {
				t.Fatal(err)
			}
			watchers := func(task string) string {
				t.Helper()
				var out []string
				switch d := s.(type) {
				case *Memory:
					for k := range d.flowWatches {
						if k[0] == a && k[1] == task {
							out = append(out, k[2])
						}
					}
				case *Postgres:
					if err := d.inTenant(ctx, a, func(tx pgx.Tx) error {
						return tx.QueryRow(ctx, `SELECT coalesce(array_agg(member_id), '{}') FROM flow_watches
							WHERE tenant_id = $1 AND task_id = $2::uuid`, a, task).Scan(&out)
					}); err != nil {
						t.Fatal(err)
					}
				}
				sort.Strings(out)
				return strings.Join(out, " ")
			}
			mk := func(reviewer string) Issue {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "x", TaskID: uuid4(),
					CreatedBy: "HUM-1", Reviewer: reviewer}, now)
				if err != nil || i.Reviewer != reviewer {
					t.Fatalf("create with reviewer %q: %+v %v", reviewer, i, err)
				}
				return i
			}
			if got := watchers(mk("HUM-2").TaskID); got != "HUM-1 HUM-2" {
				t.Fatalf("created with a member reviewer: watched by %q", got)
			}
			if got := watchers(mk("HUM-1").TaskID); got != "HUM-1" {
				t.Fatalf("the assignee is the reviewer: watched by %q", got)
			}
			i := mk("a-336@box-a")
			if got := watchers(i.TaskID); got != "HUM-1" {
				t.Fatalf("CONTROL: an agent reviewer: watched by %q", got)
			}
			for _, who := range []string{"HUM-3", "HUM-3", "HUM-1"} {
				if got, err := is.UpdateIssue(ctx, a, i.Number, IssuePatch{Reviewer: &who}, "c-001", now); err != nil || got.Reviewer != who {
					t.Fatalf("update to %s: %+v %v", who, got, err)
				}
				if got := watchers(i.TaskID); got != "HUM-1 HUM-3" {
					t.Fatalf("updated to %s: watched by %q", who, got)
				}
			}
		})
	}
}

// The column's own CHECK (rdb 0347, 0422) refuses what the store refuses, for a
// writer that skips the store: a guest, a legacy id, a bad box, a member at a
// box. NULL, a member and a new-grammar id with or without a box are stored.
func TestIssueReviewerCheck(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', 'operator', true)`); err != nil {
		t.Fatal(err)
	}
	tenant := uid("irc-")
	if _, err := tx.Exec(ctx, `INSERT INTO tenants (tenant_id, root_pubkey) VALUES ($1, $2)`, tenant, pubkey()); err != nil {
		t.Fatal(err)
	}
	for n, c := range []struct {
		reviewer any
		ok       bool
	}{{nil, true}, {"a-336", true}, {"u-004@box-a", true}, {"HUM-1", true}, {"HUM-10", true}, {"HUM-", false},
		{"HUM-1@box-a", false}, {"HUM-1x", false}, {"xHUM-1", false}, {"HUM-1\n", false}, {"GST-1", false}, {"CLE-01", false}, {"a-336@Box", false}, {"", false}} {
		sp, err := tx.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		_, err = sp.Exec(ctx, `INSERT INTO issues (tenant_id, number, title, task_id, created_by, updated_by, reviewer)
			VALUES ($1, $2, 'reviewer check', gen_random_uuid(), 'HUM-1', 'HUM-1', $3)`, tenant, 9347+n, c.reviewer)
		var pe *pgconn.PgError
		switch {
		case c.ok && err != nil:
			t.Fatalf("%v refused: %v", c.reviewer, err)
		case !c.ok && !(errors.As(err, &pe) && pe.Code == "23514" && pe.ConstraintName == "issues_reviewer_check"):
			t.Fatalf("%v: want 23514 issues_reviewer_check, got %v", c.reviewer, err)
		}
		_ = sp.Rollback(ctx)
	}
}
