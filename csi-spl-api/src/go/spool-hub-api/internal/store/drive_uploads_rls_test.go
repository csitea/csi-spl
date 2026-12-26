package store

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Spec 194 row B3 (SPL-9141, rdb 0428), section 7: drive_uploads and
// drive_upload_events under row level security (tenant_scope +
// operator_scope), the idempotence key UNIQUE NULLS NOT DISTINCT
// (tenant_id, file_id, folder_id) and the append-only audit. Postgres only
// (SPOOL_TEST_PG_DSN, run by hub-pg.tst.sh as the plain owner role). Each
// guard has its CONTROL: the planted defect, in a transaction that is
// always rolled back, turns the same assertion red. rls_failclosed_test.go
// covers the policies' fail-closed form and TestCrossTenantEveryTable the
// unscoped writes (crosstenant_test.go seeds both tables). Ids invented.

var driveTables = []string{"drive_uploads", "drive_upload_events"}

// driveCatalogueGaps is one line per break of section 7's RLS shape: ENABLE
// + FORCE on both tables, policies exactly operator_scope + tenant_scope.
func driveCatalogueGaps(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}) []string {
	var gaps []string
	for _, tb := range driveTables {
		var on, force bool
		var pols string
		err := q.QueryRow(ctx, `SELECT c.relrowsecurity, c.relforcerowsecurity,
				COALESCE((SELECT string_agg(policyname, ',' ORDER BY policyname) FROM pg_policies
				          WHERE schemaname = current_schema() AND tablename = c.relname), '')
			FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
			WHERE n.nspname = current_schema() AND c.relname = $1`, tb).Scan(&on, &force, &pols)
		if err != nil {
			gaps = append(gaps, fmt.Sprintf("%s: %v", tb, err))
			continue
		}
		if !on || !force {
			gaps = append(gaps, fmt.Sprintf("%s: ENABLE + FORCE row level security: enable=%v force=%v", tb, on, force))
		}
		if pols != "operator_scope,tenant_scope" {
			gaps = append(gaps, fmt.Sprintf("%s: policies are exactly \"operator_scope,tenant_scope\", found %q", tb, pols))
		}
	}
	return gaps
}

// driveTx runs fn in one transaction that is always rolled back, after the
// plant (DDL of a control, or "") and, when tenant is set, the tenant scope.
func driveTx(t *testing.T, pg *Postgres, plant, tenant string, fn func(pgx.Tx) error) error {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if plant != "" {
		if _, err := tx.Exec(ctx, plant); err != nil {
			t.Fatalf("plant %q: %v", plant, err)
		}
	}
	if tenant != "" {
		if _, err := tx.Exec(ctx, pgScopeTenant, tenant); err != nil {
			t.Fatal(err)
		}
	}
	return fn(tx)
}

// TestRLSDriveUploadsCatalogue: the migrated schema matches section 7.
// CONTROL: each plant turns its own check red and no other.
func TestRLSDriveUploadsCatalogue(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	for _, g := range driveCatalogueGaps(ctx, pg.pool) {
		t.Error(g)
	}
	for _, p := range []struct{ plant, want string }{
		{`ALTER TABLE drive_uploads NO FORCE ROW LEVEL SECURITY`, "drive_uploads: ENABLE + FORCE"},
		{`CREATE POLICY wide ON drive_uploads FOR SELECT USING (true)`, "drive_uploads: policies are exactly"},
		{`DROP POLICY operator_scope ON drive_upload_events`, "drive_upload_events: policies are exactly"},
	} {
		err := driveTx(t, pg, p.plant, "", func(tx pgx.Tx) error {
			if gaps := driveCatalogueGaps(ctx, tx); len(gaps) != 1 || !strings.HasPrefix(gaps[0], p.want) {
				t.Errorf("CONTROL %q: gaps %q, want exactly one starting %q", p.plant, gaps, p.want)
			}
			return nil
		})
		if err != nil {
			t.Fatal(err)
		}
	}
}

// driveSeedTwo queues one row of the same bytes in workspaces A and B
// through the store, and returns A, B and the file id.
func driveSeedTwo(t *testing.T, pg *Postgres) (string, string, string) {
	t.Helper()
	a, b := newTenant(t, pg), newTenant(t, pg)
	file := driveFile("b3-rls-" + a)
	for _, tn := range []string{a, b} {
		if _, _, err := pg.QueueDriveUpload(context.Background(), tn, driveQueueReq(file, ""), time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	return a, b, file
}

// driveForeignRows counts, in A's scope, the rows of both tables a query
// with NO tenant filter reads that are not A's.
func driveForeignRows(t *testing.T, pg *Postgres, plant, a string) int {
	t.Helper()
	n := 0
	err := driveTx(t, pg, plant, a, func(tx pgx.Tx) error {
		for _, tb := range driveTables {
			var c int
			if err := tx.QueryRow(context.Background(), `SELECT count(*) FROM `+tb+` WHERE tenant_id <> $1`, a).Scan(&c); err != nil {
				return err
			}
			n += c
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return n
}

// TestRLSDriveUploadsCrossTenant: A's scope reads none of B's rows in either
// table. CONTROL (red): without FORCE the owner role is exempt from RLS and
// the same query reads B's queued row and its queue event.
func TestRLSDriveUploadsCrossTenant(t *testing.T) {
	pg := rlsStore(t)
	a, _, _ := driveSeedTwo(t, pg)
	if n := driveForeignRows(t, pg, "", a); n != 0 {
		t.Errorf("A's scope reads %d row(s) of other workspaces, want 0", n)
	}
	plant := `ALTER TABLE drive_uploads NO FORCE ROW LEVEL SECURITY; ALTER TABLE drive_upload_events NO FORCE ROW LEVEL SECURITY`
	if n := driveForeignRows(t, pg, plant, a); n < 2 {
		t.Errorf("CONTROL: without FORCE A's scope reads %d foreign row(s), want >= 2 (B's row and event)", n)
	}
	// A B-stamped row from A's scope: refused by WITH CHECK.
	err := driveTx(t, pg, "", a, func(tx pgx.Tx) error {
		_, err := tx.Exec(context.Background(), `INSERT INTO drive_uploads (tenant_id, upload_id, file_id, sha256, name, bytes, trigger, requested_by)
			VALUES ('t-drive-other', gen_random_uuid(), repeat('a', 64), repeat('a', 64), 'x.pdf', 1, 'auto', 'HUM-1')`)
		return err
	})
	var pe *pgconn.PgError
	if !errors.As(err, &pe) || pe.Code != "42501" {
		t.Errorf("A inserts a row of another workspace: %v, want 42501 (row level security)", err)
	}
}

// driveRawQueue is a second raw INSERT of file on folder (NULL when "") in
// A's scope, outside the store's ON CONFLICT: the key alone must refuse it.
func driveRawQueue(t *testing.T, pg *Postgres, plant, a, file, folder string) error {
	t.Helper()
	return driveTx(t, pg, plant, a, func(tx pgx.Tx) error {
		_, err := tx.Exec(context.Background(), `INSERT INTO drive_uploads (tenant_id, upload_id, file_id, sha256, name, bytes, trigger, requested_by, folder_id)
			VALUES ($1, gen_random_uuid(), $2, $2, 'contract.pdf', 1, 'action', 'HUM-9201', NULLIF($3, ''))`, a, file, folder)
		return err
	})
}

// TestDriveUploadsDuplicateKey: a second row of the same (workspace, file,
// folder) is refused, a NULL folder included (NULLS NOT DISTINCT).
// CONTROL (red): with the key dropped the duplicate is accepted.
func TestDriveUploadsDuplicateKey(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, _, file := driveSeedTwo(t, pg)
	if _, _, err := pg.QueueDriveUpload(ctx, a, driveQueueReq(file, "folderF"), time.Now()); err != nil {
		t.Fatal(err)
	}
	for _, folder := range []string{"", "folderF"} {
		err := driveRawQueue(t, pg, "", a, file, folder)
		var pe *pgconn.PgError
		if !errors.As(err, &pe) || pe.Code != "23505" || pe.ConstraintName != driveFileFolderKey {
			t.Errorf("duplicate of (A, file, %q): %v, want 23505 on %s", folder, err, driveFileFolderKey)
		}
		if err := driveRawQueue(t, pg, `ALTER TABLE drive_uploads DROP CONSTRAINT `+driveFileFolderKey, a, file, folder); err != nil {
			t.Errorf("CONTROL: with the key dropped the duplicate of (A, file, %q) is refused: %v", folder, err)
		}
	}
	if err := driveRawQueue(t, pg, "", a, file, "folderG"); err != nil {
		t.Errorf("CONTROL: the same file on another folder is refused: %v", err)
	}
}

// TestDriveUploadEventsAppendOnly: an event is neither updated nor deleted,
// not even in its own workspace's scope; a tenant delete still removes it.
func TestDriveUploadEventsAppendOnly(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, _, _ := driveSeedTwo(t, pg)
	for _, w := range []string{`UPDATE drive_upload_events SET actor = 'HUM-0'`, `DELETE FROM drive_upload_events`} {
		err := driveTx(t, pg, "", a, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, w)
			return err
		})
		if err == nil || !strings.Contains(err.Error(), "append-only") {
			t.Errorf("%s in A's scope: %v, want the append-only refusal", w, err)
		}
	}
	var left int
	err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1`, a); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `SELECT (SELECT count(*) FROM drive_uploads WHERE tenant_id = $1)
			+ (SELECT count(*) FROM drive_upload_events WHERE tenant_id = $1)`, a).Scan(&left)
	})
	if err != nil || left != 0 {
		t.Errorf("tenant delete: %v, %d drive row(s) left, want the cascade to remove all", err, left)
	}
}
