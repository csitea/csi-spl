package store

import (
	"context"
	"testing"
)

// rdb 0335 (spec 185 F1, section 7.1.2): messages.fwd_of, the msg_id a
// forward copies, and its partial index. Postgres only: the column is the
// migration under test.
//
// The file applies a second time through Migrate and changes nothing; the
// catalogue then pins the shape: a nullable uuid with no default, no FK on
// it, the partial index on (tenant_id, fwd_of), and messages still FORCE RLS.
// Without the file the ledger row is missing and every pin is red.
const messagesFwdOfFile = "0335_messages_fwd_of.sql"

func TestMessagesFwdOfMigrate0335(t *testing.T) {
	pg := rlsStore(t) // migrated once, as the plain owner
	ctx := context.Background()

	// Apply #2 through Migrate: forget the ledger row, the runner re-runs it.
	tag, err := pg.pool.Exec(ctx, `DELETE FROM spool_schema_migrations WHERE filename = $1`, messagesFwdOfFile)
	if err != nil {
		t.Fatal(err)
	}
	if tag.RowsAffected() != 1 {
		t.Errorf("%s is not in the ledger after the first apply (rows=%d)", messagesFwdOfFile, tag.RowsAffected())
	}
	applied, err := Migrate(ctx, pg.Pool(), sqlDir(t))
	if err != nil {
		t.Fatalf("second apply of %s: %v", messagesFwdOfFile, err)
	}
	var again bool
	for _, a := range applied {
		again = again || (a.File == messagesFwdOfFile && !a.Skipped)
	}
	if !again {
		t.Errorf("%s was not re-applied", messagesFwdOfFile)
	}

	one := func(q string) string {
		t.Helper()
		var s string
		if err := pg.pool.QueryRow(ctx, q).Scan(&s); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
		return s
	}
	pins := []struct{ what, q, want string }{
		{"column", `SELECT COALESCE((SELECT format('%s nullable=%s default=%s', data_type, is_nullable, COALESCE(column_default, '-'))
			FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'messages' AND column_name = 'fwd_of'), '')`,
			"uuid nullable=YES default=-"},
		{"index", `SELECT COALESCE((SELECT indexdef FROM pg_indexes WHERE schemaname = current_schema() AND indexname = 'messages_fwd_of'), '')`,
			"CREATE INDEX messages_fwd_of ON public.messages USING btree (tenant_id, fwd_of) WHERE (fwd_of IS NOT NULL)"},
		{"no FK on fwd_of", `SELECT count(*)::text FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
			WHERE c.conrelid = 'public.messages'::regclass AND c.contype = 'f' AND a.attname = 'fwd_of'`, "0"},
		{"messages still FORCE RLS", `SELECT (relrowsecurity AND relforcerowsecurity)::text FROM pg_class WHERE oid = 'public.messages'::regclass`, "true"},
	}
	for _, p := range pins {
		if got := one(p.q); got != p.want {
			t.Errorf("%s: got %q, want %q", p.what, got, p.want)
		}
	}
}
