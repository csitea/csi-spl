package store

import (
	"context"
	"errors"
	"sort"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Spec 209 row R2 (SPL-8626, rdb 0407 saved_views), section 9.1: RLS on the
// tenant AND the owner (RESTRICTIVE). Postgres only, run by hub-pg.tst.sh as
// the plain owner role. Row A2's store (inViewOwner) does not exist yet, so
// these tests set the scopes the way it will: app.tenant_id plus
// app.view_owner, transaction-locally. Every id here is invented.

const (
	svOwner = "HUM-9101"    // invented: owns one view in workspace A and one in B
	svPeer  = "HUM-9102"    // invented: another member of A with one view
	svNone  = "HUM-9103"    // invented: a member (or an admin) with no view
	svBox   = "box:box-sv1" // invented: an agent box with one view in A
)

const (
	svScopeOwner      = `SELECT set_config('app.tenant_id', $1, true), set_config('app.view_owner', $2, true)`
	svScopeMemberGone = `SELECT set_config('app.tenant_id', $1, true), set_config('app.rls_scope', 'saved_views_member_gone', true)`
	svScopeGoneOwner  = `SELECT set_config('app.tenant_id', $1, true), set_config('app.rls_scope', 'saved_views_member_gone', true), set_config('app.view_owner', $2, true)`
	svInsert          = `INSERT INTO saved_views (tenant_id, owner_id, view_id, name, name_key, q, position) VALUES ($1, $2, $3, $4, $4, 'tag:billing', 0)`
)

// svSeeded are the view ids the seed files, by "<tenant letter>/<owner>".
type svSeeded struct {
	a, b string
	ids  map[string]string
}

// svSeed files one view per owner: svOwner, svPeer and svBox in workspace A,
// svOwner again in workspace B, each in its owner's own scope (committed).
func svSeed(t *testing.T, pg *Postgres) svSeeded {
	t.Helper()
	ctx := context.Background()
	s := svSeeded{a: newTenant(t, pg), b: newTenant(t, pg), ids: map[string]string{}}
	for _, r := range []struct{ key, tenant, owner string }{
		{"A/" + svOwner, s.a, svOwner}, {"A/" + svPeer, s.a, svPeer}, {"A/" + svBox, s.a, svBox}, {"B/" + svOwner, s.b, svOwner},
	} {
		id := uuid4()
		err := pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, svScopeOwner, r.tenant, r.owner); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, svInsert, r.tenant, r.owner, id, "view of "+r.owner)
			return err
		})
		if err != nil {
			t.Fatalf("seed %s: %v", r.key, err)
		}
		s.ids[r.key] = id
	}
	return s
}

// svTx runs fn in one transaction that is always rolled back, after setup
// (DDL of a control, or "") and the scope statement ran in it.
func svTx(t *testing.T, pg *Postgres, setup, scope string, args []any, fn func(pgx.Tx) error) error {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if setup != "" {
		if _, err := tx.Exec(ctx, setup); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := tx.Exec(ctx, scope, args...); err != nil {
		t.Fatal(err)
	}
	return fn(tx)
}

// svList is the sorted "<view_id>" list the scope reads (all workspaces).
func svList(t *testing.T, pg *Postgres, setup, scope string, args ...any) []string {
	t.Helper()
	var out []string
	err := svTx(t, pg, setup, scope, args, func(tx pgx.Tx) error {
		rows, err := tx.Query(context.Background(), `SELECT view_id::text FROM saved_views`)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(out)
	return out
}

// svRLSDenied: err is Postgres refusing a row under row level security.
func svRLSDenied(err error) bool {
	var pe *pgconn.PgError
	return errors.As(err, &pe) && pe.Code == "42501"
}

// svCaller is one row of the caller x action matrix.
type svCaller struct {
	name  string
	scope string
	args  []any
	sees  []string // seed keys the caller lists, reads by id and counts
	ins   string   // insert of a row for svOwner in A: ok | denied
	upd   string   // update of svOwner's A view: ok | none | denied
	del   string   // delete of svOwner's A view: ok | none
}

func svMatrix(s svSeeded) []svCaller {
	allA := []string{"A/" + svOwner, "A/" + svPeer, "A/" + svBox}
	return []svCaller{
		{"the owner", svScopeOwner, []any{s.a, svOwner}, []string{"A/" + svOwner}, "ok", "ok", "ok"},
		{"another member", svScopeOwner, []any{s.a, svPeer}, []string{"A/" + svPeer}, "denied", "none", "none"},
		{"a member or admin with no view", svScopeOwner, []any{s.a, svNone}, nil, "denied", "none", "none"},
		{"a box, for a person's view", svScopeOwner, []any{s.a, svBox}, []string{"A/" + svBox}, "denied", "none", "none"},
		{"the owner, another workspace", svScopeOwner, []any{s.b, svOwner}, []string{"B/" + svOwner}, "denied", "none", "none"},
		{"a fresh workspace", svScopeOwner, []any{"t-sv-none", svOwner}, nil, "denied", "none", "none"},
		{"tenant alone", pgScopeTenant, []any{s.a}, nil, "denied", "none", "none"},
		{"view owner empty", svScopeOwner, []any{s.a, ""}, nil, "denied", "none", "none"},
		{"operator", pgScopeOperator, nil, nil, "denied", "none", "none"},
		{"operator + view owner", `SELECT set_config('app.rls_scope', 'operator', true), set_config('app.view_owner', $1, true)`, []any{svOwner}, nil, "denied", "none", "none"},
		{"no scope", `SELECT 1`, nil, nil, "denied", "none", "none"},
		{"member_gone, no tenant", `SELECT set_config('app.rls_scope', 'saved_views_member_gone', true)`, nil, nil, "denied", "none", "none"},
		{"member_gone", svScopeMemberGone, []any{s.a}, allA, "denied", "denied", "ok"},
		{"member_gone + another human", svScopeGoneOwner, []any{s.a, svPeer}, allA, "denied", "denied", "ok"},
	}
}

// TestSavedViewsRLSMatrix: every caller x action (list, read, count,
// insert, update, delete) of rdb 0407. A person never reads a box's views,
// a box never a person's, nobody another person's or another workspace's;
// the tenant alone and the operator read and write 0 rows; the
// saved_views_member_gone scope reads and deletes but never writes a row.
func TestSavedViewsRLSMatrix(t *testing.T) {
	pg := rlsStore(t)
	s := svSeed(t, pg)
	victim := s.ids["A/"+svOwner]
	for _, c := range svMatrix(s) {
		t.Run(c.name, func(t *testing.T) {
			svCheckReads(t, pg, s, c, victim)
			svCheckWrites(t, pg, s, c, victim)
		})
	}
}

func svCheckReads(t *testing.T, pg *Postgres, s svSeeded, c svCaller, victim string) {
	t.Helper()
	ctx := context.Background()
	want := make([]string, 0, len(c.sees))
	for _, k := range c.sees {
		want = append(want, s.ids[k])
	}
	sort.Strings(want)
	if got := svList(t, pg, "", c.scope, c.args...); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Errorf("list = %v, want %v (seed %v)", got, want, s.ids)
	}
	var n, byID int
	err := svTx(t, pg, "", c.scope, c.args, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM saved_views`).Scan(&n); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `SELECT count(*) FROM saved_views WHERE view_id = $1`, victim).Scan(&byID)
	})
	if err != nil {
		t.Fatal(err)
	}
	if n != len(want) {
		t.Errorf("count = %d, want %d", n, len(want))
	}
	wantByID := 0
	for _, k := range c.sees {
		if k == "A/"+svOwner {
			wantByID = 1
		}
	}
	if byID != wantByID {
		t.Errorf("read of %s's view by id = %d row(s), want %d", svOwner, byID, wantByID)
	}
}

// svOutcome names a write's result: ok (rows changed), none (0 rows) or
// denied (Postgres refused the row, 42501).
func svOutcome(t *testing.T, tag pgconn.CommandTag, err error) string {
	t.Helper()
	switch {
	case svRLSDenied(err):
		return "denied"
	case err != nil:
		t.Fatalf("unexpected error: %v", err)
	case tag.RowsAffected() > 0:
		return "ok"
	}
	return "none"
}

func svCheckWrites(t *testing.T, pg *Postgres, s svSeeded, c svCaller, victim string) {
	t.Helper()
	ctx := context.Background()
	writes := []struct {
		action, want, sql string
		args              []any
	}{
		{"insert", c.ins, svInsert, []any{s.a, svOwner, uuid4(), "planted"}},
		{"update", c.upd, `UPDATE saved_views SET name = 'renamed', name_key = 'renamed' WHERE view_id = $1`, []any{victim}},
		{"delete", c.del, `DELETE FROM saved_views WHERE view_id = $1`, []any{victim}},
	}
	for _, w := range writes {
		var got string
		_ = svTx(t, pg, "", c.scope, c.args, func(tx pgx.Tx) error {
			tag, err := tx.Exec(ctx, w.sql, w.args...)
			got = svOutcome(t, tag, err)
			return nil
		})
		if got != w.want {
			t.Errorf("%s = %s, want %s", w.action, got, w.want)
		}
	}
}

// TestSavedViewsMemberGoneCleanup: removeMemberTx's statement (row A2) under
// the saved_views_member_gone scope deletes exactly the removed member's
// views of that workspace; it cannot file a view for another human, nor
// move one to another owner.
func TestSavedViewsMemberGoneCleanup(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	s := svSeed(t, pg)
	err := svTx(t, pg, "", svScopeMemberGone, []any{s.a}, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM saved_views WHERE tenant_id = $1 AND owner_id = $2`, s.a, svPeer)
		if err != nil {
			return err
		}
		if tag.RowsAffected() != 1 {
			t.Errorf("member_gone delete = %d row(s), want the member's 1", tag.RowsAffected())
		}
		var left []string
		rows, err := tx.Query(ctx, `SELECT owner_id FROM saved_views`)
		if err != nil {
			return err
		}
		if left, err = pgx.CollectRows(rows, pgx.RowTo[string]); err != nil {
			return err
		}
		sort.Strings(left) // in Go: the box's collation must not decide the order
		if strings.Join(left, ",") != svOwner+","+svBox {
			t.Errorf("after the delete A holds %v, want [%s %s]", left, svOwner, svBox)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := svList(t, pg, "", svScopeOwner, s.b, svOwner); len(got) != 1 || got[0] != s.ids["B/"+svOwner] {
		t.Errorf("workspace B after A's cleanup = %v, want its 1 view", got)
	}
	for name, sql := range map[string]string{
		"insert for another human": svInsert,
		"move a view to another":   `UPDATE saved_views SET owner_id = $2 WHERE tenant_id = $1 AND view_id = $3`,
	} {
		args := []any{s.a, svPeer, uuid4(), "planted"}
		if name == "move a view to another" {
			args = []any{s.a, svPeer, s.ids["A/"+svOwner]}
		}
		err := svTx(t, pg, "", svScopeMemberGone, []any{s.a}, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, sql, args...)
			return err
		})
		if !svRLSDenied(err) {
			t.Errorf("member_gone %s: err = %v, want 42501", name, err)
		}
	}
}

// TestSavedViewsRLSShape: owner_scope is RESTRICTIVE, there is no operator
// policy, and the table forces row security.
func TestSavedViewsRLSShape(t *testing.T) {
	pg := rlsStore(t)
	rows, err := pg.pool.Query(context.Background(),
		`SELECT policyname, permissive FROM pg_policies WHERE tablename = 'saved_views' ORDER BY policyname`)
	if err != nil {
		t.Fatal(err)
	}
	got, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (string, error) {
		var name, kind string
		err := r.Scan(&name, &kind)
		return name + ":" + kind, err
	})
	if err != nil {
		t.Fatal(err)
	}
	// rdb 0414 (spec 203 2.3, SPL-8979): workspace_counter_read is TO
	// spool_workspace_counter only, the role of the workspace delete's
	// count-only door; owner_scope names that role too.
	if want := "owner_scope:RESTRICTIVE,tenant_scope:PERMISSIVE,workspace_counter_read:PERMISSIVE"; strings.Join(got, ",") != want {
		t.Errorf("saved_views policies = %v, want %s", got, want)
	}
}

// TestSavedViewsRLSControl is the red control of spec 209 9.1 row R2: with
// owner_scope made PERMISSIVE (in a rolled-back transaction) it is ORed with
// tenant_scope and another member reads the owner's view; as shipped, not.
func TestSavedViewsRLSControl(t *testing.T) {
	pg := rlsStore(t)
	s := svSeed(t, pg)
	const permissive = `DROP POLICY owner_scope ON saved_views;
		CREATE POLICY owner_scope ON saved_views AS PERMISSIVE
		USING (owner_id = NULLIF(current_setting('app.view_owner', true), '')
		       OR current_setting('app.rls_scope', true) = 'saved_views_member_gone')
		WITH CHECK (owner_id = NULLIF(current_setting('app.view_owner', true), ''))`
	victim := s.ids["A/"+svOwner]
	has := func(ids []string) bool {
		for _, id := range ids {
			if id == victim {
				return true
			}
		}
		return false
	}
	if !has(svList(t, pg, permissive, svScopeOwner, s.a, svPeer)) {
		t.Error("control is void: with owner_scope PERMISSIVE another member should read the owner's view")
	}
	if has(svList(t, pg, "", svScopeOwner, s.a, svPeer)) {
		t.Error("another member reads the owner's view with owner_scope RESTRICTIVE")
	}
}
