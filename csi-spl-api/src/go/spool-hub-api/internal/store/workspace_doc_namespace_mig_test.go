package store

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0349 (spec 137 namespaces.md 5.1 and 7.1, build row NS-1a, SPL-7207):
// Qto namespaces, migration 1 of 2. Postgres only; the database is migrated
// through 0349. Each case runs the SQL today's hub sends (no namespace_id,
// the root created ON CONFLICT (tenant_id) WHERE kind = 'root') against the
// new schema, and each has its red control in a rolled-back transaction:
//   - existing workspace (n=1): 0 errors, the rows land in its default
//     namespace. CONTROL: with workspace_doc_node_one_root dropped (what
//     NS-1b does) the same root insert fails 42P10.
//   - new workspace, signed up after 0349 (n=1): the compat fill makes its
//     default namespace. CONTROL: without that lazy insert, 23502.
//   - channel move (n=1): a doc copied into <DST> with <SRC>'s namespace_id
//     lands in <DST>'s default. CONTROL: a fill that only fills NULL, 23503.
//   - composite FK target (n=1): (tenant_id, namespace_id, id) of
//     workspace_doc_node takes NO-01's unfiled_folder_id FK. CONTROL: a
//     column set with no unique key, 42830.
//   - two trees (n=2 folders): two roots at lft 1 pass the per-namespace
//     check, and a deny on tree A does not reach tree B. CONTROL: 0192's
//     ACL walk (no namespace) leaks the deny.
//   - namespace tree (n=8 levels, 101 rows): depth 8, a cycle, the 101st,
//     a reserved top slug and the default's delete / slug change are
//     refused; a tenant delete takes everything.
//   - readers (n=6 calls): an allowlist narrows down the chain (Q2 = A).

// ns1aLegacyTree is today's hub creating a root, a doc and its node in a new
// workspace: no namespace_id anywhere.
func ns1aLegacyTree(ctx context.Context, tx pgx.Tx, tenant string) (doc string, err error) {
	if _, err = tx.Exec(ctx, `INSERT INTO workspace_doc_node (tenant_id, lft, rgt, kind) VALUES ($1, 1, 2, 'root')
		ON CONFLICT (tenant_id) WHERE kind = 'root' DO NOTHING`, tenant); err != nil {
		return "", err
	}
	if err = tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, title) VALUES ($1, 'legacy') RETURNING id::text`, tenant).Scan(&doc); err != nil {
		return "", err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) VALUES ($1, $2::uuid, NULL, 1)`, tenant, doc); err != nil {
		return "", err
	}
	var root string
	if err = tx.QueryRow(ctx, `UPDATE workspace_doc_node SET rgt = rgt + 2 WHERE tenant_id = $1 AND kind = 'root'
		RETURNING id::text`, tenant).Scan(&root); err != nil {
		return "", err
	}
	_, err = tx.Exec(ctx, `INSERT INTO workspace_doc_node (tenant_id, lft, rgt, parent_id, parent_kind, kind, doc_id)
		VALUES ($1, 2, 3, $2::uuid, 'root', 'doc', $3::uuid)`, tenant, root, doc)
	return doc, err
}

// ns1aErr is the SQLSTATE and constraint of err ("", "" for nil).
func ns1aErr(t *testing.T, err error) (string, string) {
	t.Helper()
	if err == nil {
		return "", ""
	}
	var pe *pgconn.PgError
	if !errors.As(err, &pe) {
		t.Fatalf("not a postgres error: %v", err)
	}
	return pe.Code, pe.ConstraintName
}

// ns1aRolledBack runs fn in a transaction it always rolls back, scoped to
// tenant ("" = operator), and returns fn's error.
func ns1aRolledBack(ctx context.Context, t *testing.T, pg *Postgres, tenant string, fn func(pgx.Tx) error) error {
	t.Helper()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if tenant == "" {
		_, err = tx.Exec(ctx, pgScopeOperator)
	} else {
		_, err = tx.Exec(ctx, pgScopeTenant, tenant)
	}
	if err != nil {
		t.Fatal(err)
	}
	return fn(tx)
}

// ns1aDefault is tenant's default namespace id ("" when it has none).
func ns1aDefault(ctx context.Context, t *testing.T, pg *Postgres, tenant string) string {
	t.Helper()
	var id string
	err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT coalesce(max(id::text), '') FROM workspace_doc_namespace WHERE tenant_id = $1 AND is_default`, tenant).Scan(&id)
	})
	if err != nil {
		t.Fatal(err)
	}
	return id
}

// ns1aSeedDefault is the migration's step 3 for a workspace made after it ran.
func ns1aSeedDefault(ctx context.Context, t *testing.T, pg *Postgres, tenant string) string {
	t.Helper()
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title, is_default) VALUES ($1, 'default', 'Default', true)`, tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	return ns1aDefault(ctx, t, pg, tenant)
}

// ns1aNullOnlyFill is the compat fill without its lazy insert and without the
// other-workspace correction: the red controls' fill.
const ns1aNullOnlyFill = `CREATE OR REPLACE FUNCTION workspace_doc_ns_compat_fill() RETURNS trigger
	LANGUAGE plpgsql AS $$
BEGIN
	IF NEW.namespace_id IS NULL THEN
		SELECT id INTO NEW.namespace_id FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND is_default;
	END IF;
	RETURN NEW;
END $$`

func TestWorkspaceDocNamespaceRollingDeployCompat(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()

	t.Run("existing workspace", func(t *testing.T) {
		tenant := newTenant(t, pg)
		def := ns1aSeedDefault(ctx, t, pg, tenant)
		var doc string
		if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
			doc, err = ns1aLegacyTree(ctx, tx, tenant)
			return err
		}); err != nil {
			t.Fatalf("today's hub on the 0349 schema: %v", err)
		}
		var dns, nns string
		var count int
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT d.namespace_id::text, x.namespace_id::text, r.doc_count
				FROM workspace_doc d JOIN workspace_doc_node x ON x.doc_id = d.id
				JOIN workspace_doc_node r ON r.tenant_id = x.tenant_id AND r.kind = 'root'
				WHERE d.id = $1::uuid`, doc).Scan(&dns, &nns, &count)
		}); err != nil {
			t.Fatal(err)
		}
		if dns != def || nns != def || count != 1 {
			t.Errorf("doc ns %s, node ns %s, root doc_count %d; want %s, %s, 1", dns, nns, count, def, def)
		}
		// CONTROL: the index NS-1b drops is what today's ON CONFLICT needs.
		code, _ := ns1aErr(t, ns1aRolledBack(ctx, t, pg, tenant, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `DROP INDEX workspace_doc_node_one_root`); err != nil {
				return err
			}
			_, err := ns1aLegacyTree(ctx, tx, newTenantInTx(t))
			return err
		}))
		if code != "42P10" {
			t.Errorf("CONTROL: root insert with workspace_doc_node_one_root dropped: %q, want 42P10", code)
		}
	})

	t.Run("new workspace after 0349", func(t *testing.T) {
		tenant := newTenant(t, pg)
		if ns1aDefault(ctx, t, pg, tenant) != "" {
			t.Fatal("a new workspace already has a default namespace: the lazy fill is not under test")
		}
		if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
			_, err := ns1aLegacyTree(ctx, tx, tenant)
			return err
		}); err != nil {
			t.Fatalf("today's hub, a workspace signed up after 0349: %v", err)
		}
		if ns1aDefault(ctx, t, pg, tenant) == "" {
			t.Error("the compat fill made no default namespace")
		}
		other := newTenant(t, pg)
		code, _ := ns1aErr(t, ns1aRolledBack(ctx, t, pg, other, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, ns1aNullOnlyFill); err != nil {
				return err
			}
			_, err := ns1aLegacyTree(ctx, tx, other)
			return err
		}))
		if code != "23502" {
			t.Errorf("CONTROL: fill without the lazy insert: %q, want 23502", code)
		}
	})

	t.Run("channel move carries another namespace", func(t *testing.T) {
		src, dst := newTenant(t, pg), newTenant(t, pg)
		srcNS, dstNS := ns1aSeedDefault(ctx, t, pg, src), ns1aSeedDefault(ctx, t, pg, dst)
		copyDoc := func(tx pgx.Tx) (string, error) {
			var ns string
			err := tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, namespace_id, title) VALUES ($1, $2::uuid, 'moved')
				RETURNING namespace_id::text`, dst, srcNS).Scan(&ns)
			if err != nil {
				return "", err
			}
			_, err = tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord)
				SELECT $1, id, NULL, 1 FROM workspace_doc WHERE tenant_id = $1`, dst)
			return ns, err
		}
		var got string
		if err := ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) (err error) {
			got, err = copyDoc(tx)
			return err
		}); err != nil {
			t.Fatalf("a doc copied into <DST> with <SRC>'s namespace: %v", err)
		}
		if got != dstNS {
			t.Errorf("copied doc in namespace %s, want <DST>'s default %s", got, dstNS)
		}
		code, _ := ns1aErr(t, ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, ns1aNullOnlyFill); err != nil {
				return err
			}
			_, err := copyDoc(tx)
			return err
		}))
		if code != "23503" {
			t.Errorf("CONTROL: a fill that only fills NULL: %q, want 23503", code)
		}
	})

	t.Run("composite FK target", func(t *testing.T) {
		probe := func(cols string) error {
			return ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) error {
				_, err := tx.Exec(ctx, `CREATE TABLE ns1a_fk_probe (tenant_id text, namespace_id uuid, unfiled_folder_id uuid,
					FOREIGN KEY (tenant_id, namespace_id, unfiled_folder_id) REFERENCES workspace_doc_node (`+cols+`))`)
				return err
			})
		}
		if err := probe("tenant_id, namespace_id, id"); err != nil {
			t.Errorf("NO-01's unfiled_folder_id FK on (tenant_id, namespace_id, id): %v", err)
		}
		if code, _ := ns1aErr(t, probe("tenant_id, namespace_id, parent_id")); code != "42830" {
			t.Errorf("CONTROL: FK on a column set with no unique key: %q, want 42830", code)
		}
	})

	t.Run("two trees", func(t *testing.T) {
		tenant := newTenant(t, pg)
		nsA := ns1aSeedDefault(ctx, t, pg, tenant)
		effects := func(replace string) (a, b *string) {
			err := ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) error {
				var nsB, rootA, rootB, fa, fb string
				steps := []func() error{
					func() error { _, err := tx.Exec(ctx, `DROP INDEX workspace_doc_node_one_root`); return err },
					func() error {
						return tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title) VALUES ($1, 'tree-b', 'B')
							RETURNING id::text`, tenant).Scan(&nsB)
					},
					func() error {
						return tx.QueryRow(ctx, `INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, kind)
							VALUES ($1, $2::uuid, 1, 4, 'root') RETURNING id::text`, tenant, nsA).Scan(&rootA)
					},
					func() error {
						return tx.QueryRow(ctx, `INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, kind)
							VALUES ($1, $2::uuid, 1, 4, 'root') RETURNING id::text`, tenant, nsB).Scan(&rootB)
					},
					func() error {
						return tx.QueryRow(ctx, `INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, parent_id, parent_kind, kind, name)
							VALUES ($1, $2::uuid, 2, 3, $3::uuid, 'root', 'folder', 'f') RETURNING id::text`, tenant, nsA, rootA).Scan(&fa)
					},
					func() error {
						return tx.QueryRow(ctx, `INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, parent_id, parent_kind, kind, name)
							VALUES ($1, $2::uuid, 2, 3, $3::uuid, 'root', 'folder', 'f') RETURNING id::text`, tenant, nsB, rootB).Scan(&fb)
					},
					// both trees pass the per-namespace nested-set check now
					func() error { _, err := tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`); return err },
					func() error {
						_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_acl (tenant_id, node_id, subject, action, effect)
							VALUES ($1, $2::uuid, 'workspace:*', 'read', 'deny')`, tenant, rootA)
						return err
					},
					func() error {
						if replace == "" {
							return nil
						}
						_, err := tx.Exec(ctx, replace)
						return err
					},
					func() error {
						return tx.QueryRow(ctx, `SELECT workspace_doc_acl_effect($1, $2::uuid, '{workspace:*}', 'read'),
							workspace_doc_acl_effect($1, $3::uuid, '{workspace:*}', 'read')`, tenant, fa, fb).Scan(&a, &b)
					},
				}
				for i, s := range steps {
					if err := s(); err != nil {
						return fmt.Errorf("step %d: %w", i, err)
					}
				}
				return nil
			})
			if err != nil {
				t.Fatal(err)
			}
			return a, b
		}
		a, b := effects("")
		if a == nil || *a != "deny" || b != nil {
			t.Errorf("deny on tree A's root: A folder %v, B folder %v; want deny, NULL", ns1aNull(a), ns1aNull(b))
		}
		_, b = effects(`CREATE OR REPLACE FUNCTION workspace_doc_acl_effect(p_tenant text, p_node uuid, p_subjects text[], p_action text)
			RETURNS text LANGUAGE sql STABLE AS $$
			SELECT CASE WHEN bool_or(a.effect = 'deny') THEN 'deny' WHEN bool_or(a.effect = 'allow') THEN 'allow' END
			  FROM workspace_doc_node n
			  JOIN workspace_doc_node up ON up.tenant_id = n.tenant_id AND up.lft <= n.lft AND up.rgt >= n.rgt
			  JOIN workspace_doc_acl a ON a.tenant_id = up.tenant_id AND a.node_id = up.id
			 WHERE n.tenant_id = p_tenant AND n.id = p_node AND a.action = p_action AND a.subject = ANY (p_subjects) $$`)
		if b == nil || *b != "deny" {
			t.Errorf("CONTROL: 0192's walk without the namespace: B folder %v, want the leaked deny", ns1aNull(b))
		}
	})

	t.Run("namespace tree", func(t *testing.T) {
		tenant := newTenant(t, pg)
		def := ns1aSeedDefault(ctx, t, pg, tenant)
		// write runs stmts in one committed transaction under tenant's scope
		// and returns the constraint that refused it.
		write := func(stmts ...string) string {
			t.Helper()
			err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
				for _, s := range stmts {
					if _, err := tx.Exec(ctx, s); err != nil {
						return err
					}
				}
				return nil
			})
			_, c := ns1aErr(t, err)
			if err != nil && c == "" {
				t.Fatalf("%v", err)
			}
			return c
		}
		ins := func(slug, parent string) string {
			p := "NULL"
			if parent != "" {
				p = fmt.Sprintf("(SELECT id FROM workspace_doc_namespace WHERE tenant_id = '%s' AND slug = '%s')", tenant, parent)
			}
			return fmt.Sprintf(`INSERT INTO workspace_doc_namespace (tenant_id, parent_id, slug, title) VALUES ('%s', %s, '%s', '%s')`,
				tenant, p, slug, slug)
		}
		var chain []string
		for i := 1; i <= 7; i++ {
			parent := ""
			if i > 1 {
				parent = fmt.Sprintf("l%d", i-1)
			}
			chain = append(chain, ins(fmt.Sprintf("l%d", i), parent))
		}
		if c := write(chain...); c != "" {
			t.Fatalf("7 levels refused by %s", c)
		}
		if c := write(ins("l8", "l7")); c != "workspace_doc_namespace_depth" {
			t.Errorf("level 8: %q, want workspace_doc_namespace_depth", c)
		}
		if c := write(fmt.Sprintf(`UPDATE workspace_doc_namespace SET parent_id = (SELECT id FROM workspace_doc_namespace
			WHERE tenant_id = '%s' AND slug = 'l7') WHERE tenant_id = '%s' AND slug = 'l1'`, tenant, tenant)); c != "workspace_doc_namespace_cycle" {
			t.Errorf("l1 under l7: %q, want workspace_doc_namespace_cycle", c)
		}
		if c := write(fmt.Sprintf(`UPDATE workspace_doc_namespace SET parent_id = (SELECT id FROM workspace_doc_namespace
			WHERE tenant_id = '%s' AND slug = 'l2') WHERE tenant_id = '%s' AND slug = 'l7'`, tenant, tenant)); c != "" {
			t.Errorf("l7 up to level 3: refused by %s", c)
		}
		if c := write(ins("repo", "")); c != "workspace_doc_namespace_top_reserved" {
			t.Errorf("top-level slug repo: %q, want workspace_doc_namespace_top_reserved", c)
		}
		if c := write(fmt.Sprintf(`DELETE FROM workspace_doc_namespace WHERE id = '%s'`, def)); c != "workspace_doc_namespace_default" {
			t.Errorf("default delete: %q, want workspace_doc_namespace_default", c)
		}
		if c := write(fmt.Sprintf(`UPDATE workspace_doc_namespace SET slug = 'other' WHERE id = '%s'`, def)); c != "workspace_doc_namespace_default" {
			t.Errorf("default slug change: %q, want workspace_doc_namespace_default", c)
		}
		if c := write(fmt.Sprintf(`UPDATE workspace_doc_namespace SET title = 'Main docs', description = 'd' WHERE id = '%s'`, def)); c != "" {
			t.Errorf("default title change refused by %s", c)
		}
		// 1 default + 7 = 8; 92 more reach 100, the next one is refused.
		var fill []string
		for i := 0; i < 92; i++ {
			fill = append(fill, ins(fmt.Sprintf("c%d", i), ""))
		}
		if c := write(fill...); c != "" {
			t.Fatalf("namespaces 9..100 refused by %s", c)
		}
		if c := write(ins("c-over", "")); c != "workspace_doc_namespace_cap" {
			t.Errorf("namespace 101: %q, want workspace_doc_namespace_cap", c)
		}
		// A tenant delete cascades through namespaces, docs and nodes.
		if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
			_, err := ns1aLegacyTree(ctx, tx, tenant)
			return err
		}); err != nil {
			t.Fatal(err)
		}
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1`, tenant)
			return err
		}); err != nil {
			t.Errorf("tenant delete with namespaces: %v", err)
		}
	})

	t.Run("readers", func(t *testing.T) {
		tenant := newTenant(t, pg)
		def := ns1aSeedDefault(ctx, t, pg, tenant)
		var parent, child string
		if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
			if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title, rules) VALUES ($1, 'cust', 'C',
				'{"readers": {"mode": "allowlist", "subjects": ["role:admin", "role:developer"]}}') RETURNING id::text`, tenant).Scan(&parent); err != nil {
				return err
			}
			return tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, parent_id, slug, title, rules) VALUES ($1, $2::uuid, 'team-int', 'I',
				'{"readers": {"mode": "allowlist", "subjects": ["role:admin", "role:tester"]}}') RETURNING id::text`, tenant, parent).Scan(&child)
		}); err != nil {
			t.Fatal(err)
		}
		for _, c := range []struct {
			ns, subject string
			want        bool
		}{
			{def, "role:tester", true},
			{parent, "role:developer", true},
			{child, "role:admin", true},
			{child, "role:tester", false},    // the child admits it, the parent does not (Q2 = A)
			{child, "role:developer", false}, // the parent admits it, the child does not
			{"00000000-0000-0000-0000-000000000000", "role:admin", false},
		} {
			var got bool
			if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
				return tx.QueryRow(ctx, `SELECT workspace_doc_namespace_readable($1, $2::uuid, ARRAY[$3])`, tenant, c.ns, c.subject).Scan(&got)
			}); err != nil {
				t.Fatal(err)
			}
			if got != c.want {
				t.Errorf("readable(%s, %s) = %v, want %v", c.ns, c.subject, got, c.want)
			}
		}
	})
}

// newTenantInTx names a workspace that exists nowhere: the 42P10 control
// fails at plan time, before any row is written.
func newTenantInTx(t *testing.T) string {
	t.Helper()
	return uid("ns1a-")
}

// ns1aNull prints a nullable text result.
func ns1aNull(s *string) string {
	if s == nil {
		return "NULL"
	}
	return *s
}
