// SPDX-License-Identifier: AGPL-3.0-only

package workspacedel_test

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/channelmove"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	. "github.com/csitea/csi-spl/spool-hub-api/internal/workspacedel"
)

// An external test package: store reads this catalogue (spec 203 row B3), so
// an internal test that opens a store would be an import cycle.

// The gate of spec 203 row B2. TestCatalogueCoversEveryTenantTable holds
// Catalogue to the catalogue of a migrated Postgres ($SPOOL_TEST_PG_DSN,
// hub-pg.tst.sh). In a plain `go test`, with no database,
// TestCatalogueListsTheMigrationsTables holds its tenant_id tables to
// channelmove.Catalogue, which that package's own gate holds to the
// migrations.
//
// What the live gate cannot see: a column that holds a workspace id, has no
// foreign key and is not named after one (human_pending_emails.added_in is
// such a column). Those are listed by reading the migration.

// ---- the live schema --------------------------------------------------------

// fk is one foreign key; del is pg_constraint.confdeltype.
type fk struct{ child, col, parent, del string }

// live is what the gate reads of a migrated database. Tables are
// schema-qualified.
type live struct {
	tenant  map[string]bool // public tables with a tenant_id column
	cols    map[string]bool // every column, as schema.table.column
	named   []string        // text columns named after a tenant or a workspace, tenant_id aside
	people  []string        // public text columns that hold a person's id or sign-in address
	private []string        // the tables of the personal schema
	fks     []fk
}

func queryRows(ctx context.Context, tx pgx.Tx, sql string) ([][]string, error) {
	rows, err := tx.Query(ctx, sql)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) ([]string, error) {
		vals, err := r.Values()
		out := make([]string, len(vals))
		for i, v := range vals {
			out[i] = fmt.Sprint(v)
		}
		return out, err
	})
}

func readLive(ctx context.Context, tx pgx.Tx) (live, error) {
	l := live{tenant: map[string]bool{}, cols: map[string]bool{}}
	cols, err := queryRows(ctx, tx, `SELECT n.nspname::text, c.relname::text, a.attname::text,
			(a.atttypid IN ('text'::regtype, 'text[]'::regtype, 'varchar'::regtype, 'varchar[]'::regtype))::text
		FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace
		WHERE n.nspname IN ('public', 'personal') AND c.relkind IN ('r', 'p') AND NOT c.relispartition
		  AND a.attnum > 0 AND NOT a.attisdropped
		ORDER BY 1, 2, a.attnum`)
	if err != nil {
		return l, err
	}
	seen := map[string]bool{}
	for _, r := range cols {
		table, col := r[0]+"."+r[1], r[2]
		l.cols[table+"."+col] = true
		if r[0] == "personal" && !seen[table] {
			l.private = append(l.private, table)
		}
		seen[table] = true
		switch {
		case r[0] == "public" && col == "tenant_id":
			l.tenant[table] = true
		case r[3] == "true" && (strings.Contains(col, "tenant") || strings.Contains(col, "workspace")):
			l.named = append(l.named, table+"."+col)
		case r[0] == "public" && r[3] == "true" && (col == "human_id" || col == "subject"):
			l.people = append(l.people, table+"."+col)
		}
	}
	fks, err := queryRows(ctx, tx, `SELECT cn.nspname || '.' || c.relname,
			(SELECT string_agg(a.attname, ',' ORDER BY a.attnum) FROM pg_attribute a
			  WHERE a.attrelid = k.conrelid AND a.attnum = ANY (k.conkey)),
			pn.nspname || '.' || p.relname, k.confdeltype::text
		FROM pg_constraint k
		JOIN pg_class c ON c.oid = k.conrelid JOIN pg_namespace cn ON cn.oid = c.relnamespace
		JOIN pg_class p ON p.oid = k.confrelid JOIN pg_namespace pn ON pn.oid = p.relnamespace
		WHERE k.contype = 'f' ORDER BY k.oid`)
	for _, r := range fks {
		l.fks = append(l.fks, fk{child: r[0], col: r[1], parent: r[2], del: r[3]})
	}
	return l, err
}

// reached is every table a DELETE of a row of root cascades into, with the
// foreign key columns that pull it.
func (l live) reached(root string) map[string][]string {
	out := map[string][]string{}
	queue, done := []string{root}, map[string]bool{root: true}
	for len(queue) > 0 {
		parent := queue[0]
		queue = queue[1:]
		for _, k := range l.fks {
			if k.parent != parent || k.del != "c" {
				continue
			}
			out[k.child] = append(out[k.child], k.col)
			if !done[k.child] {
				done[k.child] = true
				queue = append(queue, k.child)
			}
		}
	}
	return out
}

// ---- the checks -------------------------------------------------------------

// notAReference are columns named after a workspace that do not find its rows.
var notAReference = map[string]string{
	"personal.hours_receipts.workspace_name": "a display name; the row is found by workspace_id",
}

func tableOf(e Entry) string { return e.Schema + "." + e.Table }
func refOf(e Entry) string   { return tableOf(e) + "." + e.Column }

func byRef(cat []Entry) map[string]Entry {
	out := map[string]Entry{}
	for _, e := range cat {
		out[refOf(e)] = e
	}
	return out
}

const classify = " has no entry in workspacedel.Catalogue (classify it, with its reason: spec 203 2.1, 2.2)"

// liveIssues is the gate: what cat misses or gets wrong about the schema.
func liveIssues(l live, cat []Entry) []string {
	var out []string
	refs, reached := byRef(cat), l.reached("public.tenants")
	for _, e := range cat {
		out = append(out, entryIssues(l, e, reached)...)
	}
	for t := range l.tenant {
		if _, ok := refs[t+".tenant_id"]; !ok {
			out = append(out, t+": carries tenant_id but"+classify)
		}
	}
	for _, c := range l.named {
		if _, ok := refs[c]; !ok && notAReference[c] == "" {
			out = append(out, c+": is named after a workspace but"+classify)
		}
	}
	out = append(out, fkIssues(l, refs, reached)...)
	people := l.reached("public.humans")
	for _, t := range l.private {
		if people[t] == nil {
			out = append(out, t+": does not cascade from humans, so deleting a person leaves its rows (D10)")
		}
	}
	out = append(out, peopleIssues(l, refs, people)...)
	sort.Strings(out)
	return out
}

// peopleIssues: a hub-wide table with a person's rows is listed, unless they
// cascade from humans or from a listed table (the mail tokens of a credential).
func peopleIssues(l live, refs map[string]Entry, people map[string][]string) []string {
	var out []string
	listed := map[string]bool{"public.humans": true}
	for _, e := range refs {
		listed[tableOf(e)] = true
	}
	for _, c := range l.people {
		t := c[:strings.LastIndex(c, ".")]
		held := listed[t] || l.tenant[t] || people[t] != nil
		for _, k := range l.fks {
			held = held || (k.child == t && k.del == "c" && listed[k.parent])
		}
		if !held {
			out = append(out, c+": names a person and does not cascade from humans, but"+classify)
		}
	}
	return out
}

// entryIssues: the entry's column is there, and a cascade reaches its rows
// exactly when the entry says so.
func entryIssues(l live, e Entry, reached map[string][]string) []string {
	if !l.cols[refOf(e)] {
		return []string{refOf(e) + ": in the catalogue but not in the schema (drop the entry)"}
	}
	cols, hit := reached[tableOf(e)]
	if e.Path == Indirect {
		hit = false
		for _, c := range cols {
			hit = hit || c == e.Column
		}
	}
	switch {
	case e.Path == Root:
	case e.Action == ByCascade && !hit:
		return []string{refOf(e) + ": classified by-cascade but no ON DELETE CASCADE path from tenants reaches it"}
	case e.Action != ByCascade && hit:
		return []string{fmt.Sprintf("%s: classified %s but DELETE FROM tenants cascades into it", refOf(e), e.Action)}
	}
	return nil
}

// fkIssues: a table the cascade reaches is listed, and so is every other
// column that references tenants; one that would stop the cascade (no ON
// DELETE action) is emptied before it.
func fkIssues(l live, refs map[string]Entry, reached map[string][]string) []string {
	var out []string
	listed := map[string]bool{}
	for _, e := range refs {
		listed[tableOf(e)] = true
	}
	for t, cols := range reached {
		if !listed[t] {
			out = append(out, fmt.Sprintf("%s: DELETE FROM tenants cascades into it (by %s) but it%s", t, strings.Join(cols, " and "), classify))
		}
	}
	for _, k := range l.fks {
		_, in := reached[k.child]
		_, parentIn := reached[k.parent]
		e, ok := refs[k.child+"."+k.col]
		switch {
		case k.parent == "public.tenants" && !ok:
			out = append(out, k.child+"."+k.col+": references tenants but"+classify)
		case (k.parent == "public.tenants" || parentIn) && !in && (k.del == "a" || k.del == "r") && e.Action != DeleteBefore:
			out = append(out, fmt.Sprintf("%s.%s: its foreign key to %s has no ON DELETE action, so a row stops DELETE FROM tenants; class it %s", k.child, k.col, k.parent, DeleteBefore))
		}
	}
	return out
}

// actionsOf are the actions each path allows.
var actionsOf = map[Path][]Action{
	Root:        {DeleteTenants},
	Cascade:     {ByCascade},
	PostTenants: {DeleteAfter, DeleteLast},
	Governance:  {ByDecision, Keep},
	Indirect:    {ByCascade, DeleteBefore, ClearBefore, DeleteAfter, Keep},
}

// shapeIssues needs no database.
func shapeIssues(cat []Entry) []string {
	var out []string
	seen := map[string]bool{}
	for _, e := range cat {
		if seen[refOf(e)] {
			out = append(out, refOf(e)+": listed twice")
		}
		seen[refOf(e)] = true
		ok := false
		for _, a := range actionsOf[e.Path] {
			ok = ok || a == e.Action
		}
		if !ok {
			out = append(out, fmt.Sprintf("%s: path %q does not take action %q", refOf(e), e.Path, e.Action))
		}
		if (e.Path == Indirect) == (e.Column == "tenant_id") {
			out = append(out, fmt.Sprintf("%s: path %q with column %q", refOf(e), e.Path, e.Column))
		}
		if strings.TrimSpace(e.Reason) == "" {
			out = append(out, refOf(e)+": no reason")
		}
	}
	return out
}

// ---- without a database -----------------------------------------------------

func TestCatalogueShape(t *testing.T) {
	for _, s := range shapeIssues(Catalogue) {
		t.Error(s)
	}
	// CONTROLS: each planted defect is named.
	good := Entry{Schema: "public", Table: "x", Column: "tenant_id", Path: Cascade, Action: ByCascade, Reason: "r"}
	for want, edit := range map[string]func(*Entry){
		"does not take action":  func(e *Entry) { e.Action = DeleteAfter },
		`path "" does not take`: func(e *Entry) { e.Path = "" },
		"with column":           func(e *Entry) { e.Path = Indirect },
		"no reason":             func(e *Entry) { e.Reason = " " },
	} {
		e := good
		edit(&e)
		if got := strings.Join(shapeIssues([]Entry{e}), "\n"); !strings.Contains(got, want) {
			t.Errorf("CONTROL: want %q, got %q", want, got)
		}
	}
	if got := shapeIssues([]Entry{good, good}); len(got) != 1 || !strings.Contains(got[0], "listed twice") {
		t.Errorf("CONTROL: a double entry gave %q", got)
	}
}

// tenantSetIssues compares the tenant_id tables of cat with tables.
func tenantSetIssues(cat []Entry, tables []string) []string {
	var out []string
	mine, want := map[string]bool{}, map[string]bool{}
	for _, e := range cat {
		if e.Path != Indirect {
			mine[e.Table] = true
		}
	}
	for _, t := range tables {
		want[t] = true
		if !mine[t] {
			out = append(out, t+": carries tenant_id but"+classify)
		}
	}
	for t := range mine {
		if !want[t] {
			out = append(out, t+": in workspacedel.Catalogue but not a tenant_id table")
		}
	}
	return out
}

func TestCatalogueListsTheMigrationsTables(t *testing.T) {
	var tables []string
	for _, e := range channelmove.Catalogue {
		tables = append(tables, e.Table)
	}
	for _, s := range tenantSetIssues(Catalogue, tables) {
		t.Error(s)
	}
	got := strings.Join(tenantSetIssues(Catalogue, append(tables[1:len(tables):len(tables)], "scratch_unmapped")), "\n")
	for _, want := range []string{"scratch_unmapped: carries tenant_id", tables[0] + ": in workspacedel.Catalogue but not"} {
		if !strings.Contains(got, want) {
			t.Errorf("CONTROL: want %q, got %q", want, got)
		}
	}
}

func TestLookupAndWith(t *testing.T) {
	if e, ok := Lookup("issue_discussions"); !ok || e.Path != Cascade || e.CountName() != "issue_discussions" {
		t.Errorf("issue_discussions: %+v %v, want its tenant_id entry", e, ok)
	}
	for _, name := range []string{"no_such_table", "public_export_workspace"} {
		if e, ok := Lookup(name); ok {
			t.Errorf("Lookup(%s) = %+v, want none: it has no tenant_id", name, e)
		}
	}
	n := 0
	for _, a := range []Action{ByCascade, DeleteBefore, ClearBefore, DeleteTenants, DeleteAfter, DeleteLast, ByDecision, Keep} {
		got := With(a)
		if len(got) == 0 {
			t.Errorf("With(%s) is empty", a)
		}
		n += len(got)
	}
	if n != len(Catalogue) {
		t.Errorf("the actions cover %d of %d entries", n, len(Catalogue))
	}
	if got := With(DeleteLast); got[0].CountName() != "tenant_hosts" {
		t.Errorf("With(%s) = %+v, want tenant_hosts", DeleteLast, got)
	}
	if got := With(ClearBefore)[0].CountName(); got != "release_notes.issue_tenant" {
		t.Errorf("CountName of an indirect column = %q", got)
	}
}

// with is Catalogue and more.
func with(more []Entry) []Entry { return append(append([]Entry(nil), Catalogue...), more...) }

// ---- on a migrated Postgres -------------------------------------------------

func sqlDir() string {
	if d := os.Getenv("SPOOL_TEST_SQL_DIR"); d != "" {
		return d
	}
	return filepath.Join("..", "..", "..", "..", "..", "..", "csi-spl-rdb", "src", "sql", "postgres", "spool-hub")
}

// inTx runs f in the operator scope of a transaction that is rolled back.
func inTx(t *testing.T, f func(context.Context, pgx.Tx)) {
	t.Helper()
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN unset")
	}
	ctx := context.Background()
	pg, err := store.OpenPostgres(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pg.Close()
	if _, err := store.Migrate(ctx, pg.Pool(), sqlDir()); err != nil {
		t.Fatal(err)
	}
	tx, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', 'operator', true)`); err != nil {
		t.Fatal(err)
	}
	f(ctx, tx)
}

func mustLive(ctx context.Context, t *testing.T, tx pgx.Tx) live {
	t.Helper()
	l, err := readLive(ctx, tx)
	if err != nil {
		t.Fatal(err)
	}
	return l
}

// TestCatalogueCoversEveryTenantTable is the gate of row B2.
func TestCatalogueCoversEveryTenantTable(t *testing.T) {
	inTx(t, func(ctx context.Context, tx pgx.Tx) {
		l := mustLive(ctx, t, tx)
		if len(l.tenant) < 100 || len(l.named) == 0 || len(l.private) == 0 || len(l.fks) == 0 {
			t.Fatalf("read %d tenant tables, %d named columns, %d personal tables, %d foreign keys: is the database migrated?",
				len(l.tenant), len(l.named), len(l.private), len(l.fks))
		}
		for _, s := range liveIssues(l, Catalogue) {
			t.Error(s)
		}
		t.Logf("%d tenant_id tables, %d entries", len(l.tenant), len(Catalogue))
	})
}

// TestCatalogueGateRedControls plants each defect in a transaction: the gate
// names it, and is green again once it is classified (fix), where it can be.
func TestCatalogueGateRedControls(t *testing.T) {
	scratch := func(col string, p Path, a Action) []Entry {
		return []Entry{{Schema: "public", Table: "scratch_unmapped", Column: col, Path: p, Action: a, Reason: "x"}}
	}
	cases := []struct {
		name, ddl, want string
		fix             []Entry
	}{
		{"tenant_id table", `CREATE TABLE scratch_unmapped (tenant_id text)`,
			"public.scratch_unmapped: carries tenant_id but has no entry", scratch("tenant_id", PostTenants, DeleteAfter)},
		{"cascading tenant_id table", `CREATE TABLE scratch_unmapped (tenant_id text REFERENCES tenants ON DELETE CASCADE)`,
			"public.scratch_unmapped: carries tenant_id but has no entry", scratch("tenant_id", Cascade, ByCascade)},
		{"workspace column", `CREATE TABLE scratch_unmapped (for_workspace text)`,
			"public.scratch_unmapped.for_workspace: is named after a workspace", scratch("for_workspace", Indirect, DeleteBefore)},
		{"child of a cascading table", `CREATE TABLE scratch_unmapped (rid text REFERENCES rbac_roles (role_id) ON DELETE CASCADE)`,
			"public.scratch_unmapped: DELETE FROM tenants cascades into it (by rid)", scratch("rid", Indirect, ByCascade)},
		{"blocking reference", `CREATE TABLE scratch_unmapped (tid text REFERENCES tenants)`,
			"public.scratch_unmapped.tid: references tenants but has no entry", scratch("tid", Indirect, DeleteBefore)},
		{"cascade removed", `ALTER TABLE issue_counters DROP CONSTRAINT issue_counters_tenant_id_fkey`,
			"public.issue_counters.tenant_id: classified by-cascade but no ON DELETE CASCADE path", nil},
		{"cascade added", `ALTER TABLE lane_console ADD FOREIGN KEY (tenant_id) REFERENCES tenants ON DELETE CASCADE`,
			"public.lane_console.tenant_id: classified delete-after but DELETE FROM tenants cascades into it", nil},
		{"table dropped", `DROP TABLE lane_console`, "public.lane_console.tenant_id: in the catalogue but not in the schema", nil},
		{"person's hub-wide table", `CREATE TABLE scratch_unmapped (human_id text)`,
			"public.scratch_unmapped.human_id: names a person and does not cascade", scratch("human_id", Indirect, DeleteAfter)},
		{"personal table", `CREATE TABLE personal.scratch (person_id text)`, "personal.scratch: does not cascade from humans", nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			inTx(t, func(ctx context.Context, tx pgx.Tx) {
				if _, err := tx.Exec(ctx, c.ddl); err != nil {
					t.Fatal(err)
				}
				l := mustLive(ctx, t, tx)
				if got := strings.Join(liveIssues(l, Catalogue), "\n"); !strings.Contains(got, c.want) {
					t.Fatalf("planted defect not named: want %q, got %q", c.want, got)
				}
				if c.fix == nil {
					return
				}
				if got := liveIssues(l, with(c.fix)); len(got) != 0 {
					t.Errorf("classified, still red: %q", got)
				}
			})
		})
	}
	t.Run("blocking reference classed keep", func(t *testing.T) {
		inTx(t, func(ctx context.Context, tx pgx.Tx) {
			if _, err := tx.Exec(ctx, `CREATE TABLE scratch_unmapped (tid text REFERENCES tenants)`); err != nil {
				t.Fatal(err)
			}
			got := strings.Join(liveIssues(mustLive(ctx, t, tx), with(scratch("tid", Indirect, Keep))), "\n")
			if !strings.Contains(got, "a row stops DELETE FROM tenants; class it delete-before") {
				t.Errorf("got %q", got)
			}
		})
	})
}

// TestCatalogueMatchesTheCounter: the entries marked Counted are what
// spool_workspace_table_counts reports, so a re-count of 0 covers them all.
func TestCatalogueMatchesTheCounter(t *testing.T) {
	inTx(t, func(ctx context.Context, tx pgx.Tx) {
		rows, err := queryRows(ctx, tx, `SELECT schema_name || '.' || table_name FROM spool_workspace_table_counts('no-such-workspace')`)
		if err != nil {
			t.Fatal(err)
		}
		door := map[string]bool{}
		for _, r := range rows {
			door[r[0]] = true
		}
		for _, e := range Catalogue {
			name := e.Schema + "." + e.CountName()
			if e.Counted != door[name] {
				t.Errorf("%s: Counted is %v, the counter reports it: %v", name, e.Counted, door[name])
			}
			delete(door, name)
		}
		for name := range door {
			t.Errorf("%s: the counter reports it but it%s", name, classify)
		}
	})
}
