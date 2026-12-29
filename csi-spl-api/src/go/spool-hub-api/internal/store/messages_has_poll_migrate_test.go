package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0420 + 0421 (spec 209 row R3, SPL-8765): messages.has_poll, kept by a
// trigger, its backfill and the partial index messages_with_polls. Postgres
// only: the files are what is tested.
const (
	hasPollFile     = "0420_messages_has_poll.sql"
	hasPollBackfill = "0421_messages_has_poll_backfill.sql"
	pollBody        = "Pick one\n```poll\nq: A or B?\n```"
	plainBody       = "a ```poll fence inside a line is no form"
)

// hasPollApply runs one migration file alone through the real runner.
func hasPollApply(t *testing.T, pg *Postgres, file string) error {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), file))
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, file), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	_, err = Migrate(context.Background(), pg.Pool(), dir)
	return err
}

func hasPollInsert(t *testing.T, pg *Postgres, tenant, body string) string {
	t.Helper()
	now := time.Now().UTC()
	m := msgFor(tenant, uuid4(), "box-a", now, now, "env-"+uuid4())
	m.Body = body
	if _, err := pg.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m.MsgID
}

func wantHasPoll(t *testing.T, pg *Postgres, tenant, what, id string, want bool) {
	t.Helper()
	var got bool
	if err := pg.queryRowTenant(context.Background(), tenant,
		`SELECT has_poll FROM messages WHERE tenant_id = $1 AND msg_id = $2`, []any{tenant, id}, &got); err != nil {
		t.Fatalf("%s: %v", what, err)
	}
	if got != want {
		t.Errorf("%s: has_poll = %v, want %v", what, got, want)
	}
}

// The files on a table that has rows: a lock timeout fails 0420 whole, a
// re-run works, and rows from before, between and after the files are right.
func TestMessagesHasPollMigrate(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	oldPoll, oldPlain := hasPollInsert(t, pg, tenant, pollBody), hasPollInsert(t, pg, tenant, plainBody)

	// Back to the schema before 0420; the cleanup restores it on any failure.
	t.Cleanup(func() {
		if _, err := Migrate(ctx, pg.Pool(), sqlDir(t)); err != nil {
			t.Error(err)
		}
	})
	for _, q := range []string{
		`DROP TRIGGER messages_has_poll ON messages`, `DROP FUNCTION messages_has_poll_set()`,
		`ALTER TABLE messages DROP COLUMN has_poll`,
		`DELETE FROM spool_schema_migrations WHERE filename IN ('` + hasPollFile + `', '` + hasPollBackfill + `')`,
	} {
		if _, err := pg.pool.Exec(ctx, q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}

	writer, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer writer.Rollback(ctx) //nolint:errcheck
	if _, err := writer.Exec(ctx, `LOCK TABLE messages IN ROW EXCLUSIVE MODE`); err != nil {
		t.Fatal(err)
	}
	var pe *pgconn.PgError
	if err := hasPollApply(t, pg, hasPollFile); !errors.As(err, &pe) || pe.Code != "55P03" {
		t.Fatalf("0420 under a writer's lock: err = %v, want lock_timeout 55P03", err)
	}
	if err := writer.Rollback(ctx); err != nil {
		t.Fatal(err)
	}
	var left int
	if err := pg.pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM spool_schema_migrations WHERE filename = $1)
		+ (SELECT count(*) FROM pg_attribute WHERE attrelid = 'messages'::regclass AND attname = 'has_poll')
		+ (SELECT count(*) FROM pg_proc WHERE proname = 'messages_has_poll_set')`, hasPollFile).Scan(&left); err != nil || left != 0 {
		t.Fatalf("the failed 0420 left %d objects (err %v), want 0", left, err)
	}

	if err := hasPollApply(t, pg, hasPollFile); err != nil {
		t.Fatalf("re-run of 0420: %v", err)
	}
	wantHasPoll(t, pg, tenant, "old poll before 0421", oldPoll, false)
	between, betweenPlain := hasPollInsert(t, pg, tenant, pollBody), hasPollInsert(t, pg, tenant, plainBody)
	wantHasPoll(t, pg, tenant, "poll between the files", between, true)
	if err := hasPollApply(t, pg, hasPollBackfill); err != nil {
		t.Fatal(err)
	}
	wantHasPoll(t, pg, tenant, "old poll after 0421", oldPoll, true)
	wantHasPoll(t, pg, tenant, "old plain after 0421", oldPlain, false)
	wantHasPoll(t, pg, tenant, "poll between the files, after 0421", between, true)
	wantHasPoll(t, pg, tenant, "plain between the files", betweenPlain, false)
}

// The trigger keeps the column equal to the body on every kind of write.
func TestMessagesHasPollTrigger(t *testing.T) {
	pg := rlsStore(t)
	tenant := newTenant(t, pg)
	for _, c := range []struct {
		what, body, set string // set: an UPDATE after the insert
		want            bool
	}{
		{"insert, fence after a line", pollBody, "", true},
		{"insert, fence first", "```poll\nq: ok?\n```", "", true},
		{"insert, no fence", "hi", "", false},
		{"insert, fence inside a line", plainBody, "", false},
		{"insert, other fence", "x\n```sh\npoll\n```", "", false},
		{"body update adds a poll", "hi", "body = E'hi\\n```poll\\nq: ok?\\n```'", true},
		{"body update removes the poll", pollBody, "body = 'hi'", false},
		{"direct write of a wrong true", "hi", "has_poll = true", false},
		{"direct write of a wrong false", pollBody, "has_poll = false", true},
	} {
		id := hasPollInsert(t, pg, tenant, c.body)
		if c.set != "" {
			if _, err := pg.execTenant(context.Background(), tenant,
				`UPDATE messages SET `+c.set+` WHERE tenant_id = $1 AND msg_id = $2`, tenant, id); err != nil {
				t.Fatalf("%s: %v", c.what, err)
			}
		}
		wantHasPoll(t, pg, tenant, c.what, id, c.want)
	}
}

// hasPollRivals drops, in trControl's rolled-back transaction, every index of
// messages but messages_with_polls and the unique ones. Which of them the
// planner takes for a small tenant hangs on the statistics of the whole table,
// so on the rows other tests left (SPL-9943: messages_expires won in CI).
const hasPollRivals = `DO $$ DECLARE i text; BEGIN
	FOR i IN SELECT indexrelid::regclass::text FROM pg_index WHERE indrelid = 'messages'::regclass AND NOT indisunique LOOP
		IF i <> 'messages_with_polls' THEN EXECUTE 'DROP INDEX ' || i; END IF;
	END LOOP; END $$;`

// The partial index serves a tenant's poll read under RLS, its filter and its
// order (no other index left gives the order, and a sort is off), and not
// without it.
func TestMessagesHasPollIndex(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	for i := 0; i < 60; i++ {
		body := plainBody
		if i%30 == 0 {
			body = pollBody
		}
		hasPollInsert(t, pg, tenant, body)
	}
	plan := func(ddl string) (out string) {
		if err := trControl(t, pg, tenant, ddl, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `SELECT set_config(s, 'off', true) FROM unnest(ARRAY['enable_seqscan', 'enable_bitmapscan', 'enable_sort']) s`); err != nil { // never by cost
				return err
			}
			rows, err := tx.Query(ctx, `EXPLAIN (COSTS OFF) SELECT msg_id FROM messages
				WHERE tenant_id = '`+tenant+`' AND has_poll ORDER BY received_at DESC LIMIT 50`)
			if err != nil {
				return err
			}
			lines, err := pgx.CollectRows(rows, pgx.RowTo[string])
			out = strings.Join(lines, "\n")
			return err
		}); err != nil {
			t.Fatal(err)
		}
		return out
	}
	const scan = "Index Scan using messages_with_polls on messages"
	if got := plan(hasPollRivals); !strings.Contains(got, scan) {
		t.Errorf("plan has no %q:\n%s", scan, got)
	}
	if got := plan(hasPollRivals + ` DROP INDEX IF EXISTS messages_with_polls`); strings.Contains(got, "messages_with_polls") {
		t.Errorf("control: the plan names a dropped index:\n%s", got)
	}
}
