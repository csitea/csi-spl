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

// rdb 0429 (SPL-9351, spec 153 3.44): the old rows without a link are filled
// or ended, then a queue row or an open lane without one is refused. Postgres
// only, in one rolled-back transaction. "Before" drops the two CHECKs: every
// bad write below is stored then (the red control, n=5).
const rowsLinksFile = "0429_fleet_rows_links_required.sql"

// linksTx is the rolled-back transaction of the 0429 test.
type linksTx struct {
	t      *testing.T
	tx     pgx.Tx
	tenant string
}

func (l linksTx) exec(what, q string, args ...any) {
	l.t.Helper()
	if _, err := l.tx.Exec(context.Background(), q, args...); err != nil {
		l.t.Fatalf("%s: %v", what, err)
	}
}

// try runs q under a savepoint: "" stored, else the name of the constraint.
func (l linksTx) try(q string) string {
	l.t.Helper()
	ctx := context.Background()
	sp, err := l.tx.Begin(ctx)
	if err != nil {
		l.t.Fatal(err)
	}
	if _, err = sp.Exec(ctx, q, l.tenant); err == nil {
		if err := sp.Commit(ctx); err != nil {
			l.t.Fatal(err)
		}
		return ""
	}
	sp.Rollback(ctx) //nolint:errcheck
	var pe *pgconn.PgError
	if !errors.As(err, &pe) {
		l.t.Fatalf("%s: %v", q, err)
	}
	return pe.ConstraintName
}

func linkAskSQL(id, state, disc, issue string) string {
	d := "NULL"
	if disc != "" {
		d = "'" + disc + "'"
	}
	return `INSERT INTO fleet_asks (tenant_id, fleet, ask_id, role, kind, from_agent, writer_box, topic, state, discussion, issue_key)
		VALUES ($1, 'f429', '` + id + `', 'orch', 'task', 'c-002', 'box-a', 'lane-x', '` + state + `', ` + d + `, '` + issue + `')`
}

func linkLaneSQL(agent, scope, topic, issue, state string) string {
	return `INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, scope, state, writer_box, topic, issue_key)
		VALUES ($1, 'f429', '` + agent + `', 'box-a', '` + scope + `', '` + state + `', 'box-a', '` + topic + `', '` + issue + `')`
}

func TestFleetRowsLinksRequired0429(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), rowsLinksFile))
	if err != nil {
		t.Fatal(err)
	}
	tenant := newTenant(t, pg)
	live, gone := uuid4(), uuid4() // one discussion of issue 1, one archived of issue 2
	seedLinkedIssue(t, pg, tenant, live, 1, false)
	seedLinkedIssue(t, pg, tenant, gone, 2, true)
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	l := linksTx{t, tx, tenant}
	l.exec("operator", `SELECT set_config('app.rls_scope', 'operator', true)`)
	l.exec("before", `ALTER TABLE fleet_asks DROP CONSTRAINT IF EXISTS fleet_asks_links_check;
		ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_links_check`)
	const d2 = "9351d15c-0000-4000-8000-000000000002"
	asks := []struct{ id, state, disc, issue, wantState, wantDisc string }{
		{uuid4(), "queued", "", "SPL-1", "queued", live},  // its issue's one discussion
		{uuid4(), "queued", "", "SPL-2", "paused", gone},  // the same, archived: parked
		{uuid4(), "queued", "", "SPL-77", "declined", ""}, // no discussion to find
		{uuid4(), "paused", d2, "", "declined", d2},       // no issue
		{uuid4(), "queued", d2, "SPL-1", "queued", d2},    // CONTROL: linked, untouched
		{uuid4(), "acked", "", "", "acked", ""},           // CONTROL: no queue row
		{uuid4(), "open", "", "SPL-1", "open", ""},        // CONTROL: the same
	}
	for _, a := range asks {
		if got := l.try(linkAskSQL(a.id, a.state, a.disc, a.issue)); got != "" {
			t.Errorf("before: ask %s %q %q refused by %s, want stored", a.state, a.disc, a.issue, got)
		}
	}
	lanes := []struct{ agent, scope, topic, issue, state, want string }{
		{"c-801", "", "unknown", "SPL-1", "live", "done"},
		{"c-802", "", d2, "unknown", "paused", "done"},
		{"c-803", "", d2, "SPL-1", "live", "live"},
		{"BOX-0", "", "unknown", "unknown", "live", "live"},
		{"c-001", "", "unknown", "unknown", "live", "live"},
		{"CLE-003", "", "unknown", "unknown", "live", "live"},
		{"c-462", "role c-462 (rotation x)", "unknown", "unknown", "live", "live"},
	}
	for _, a := range lanes {
		if got := l.try(linkLaneSQL(a.agent, a.scope, a.topic, a.issue, a.state)); got != "" {
			t.Errorf("before: lane %s refused by %s, want stored", a.agent, got)
		}
	}
	for _, round := range []string{"after", "applied again"} {
		l.exec(round, string(raw))
		for _, a := range asks {
			var state, disc, reason string
			if err := tx.QueryRow(ctx, `SELECT state, coalesce(discussion::text, ''), reason FROM fleet_asks WHERE tenant_id = $1 AND ask_id = $2`,
				tenant, a.id).Scan(&state, &disc, &reason); err != nil {
				t.Fatal(err)
			}
			if state != a.wantState || disc != a.wantDisc || (state == "declined") != strings.Contains(reason, "SPL-9351") {
				t.Errorf("%s: ask %s %q %q reads %s %q (%s), want %s %q", round, a.state, a.disc, a.issue, state, disc, reason, a.wantState, a.wantDisc)
			}
		}
		for _, a := range lanes {
			var state string
			if err := tx.QueryRow(ctx, `SELECT state FROM fleet_lanes WHERE tenant_id = $1 AND fleet = 'f429' AND agent_id = $2`, tenant, a.agent).Scan(&state); err != nil {
				t.Fatal(err)
			}
			if state != a.want {
				t.Errorf("%s: lane %s is %s, want %s", round, a.agent, state, a.want)
			}
		}
	}
	for q, want := range map[string]string{
		linkAskSQL(uuid4(), "queued", "", "SPL-1"):             "fleet_asks_links_check",
		linkAskSQL(uuid4(), "paused", d2, ""):                  "fleet_asks_links_check",
		linkAskSQL(uuid4(), "queued", d2, "SPL-1"):             "",
		linkAskSQL(uuid4(), "open", "", ""):                    "",
		linkLaneSQL("c-811", "", "unknown", "SPL-1", "live"):   "fleet_lanes_links_check",
		linkLaneSQL("c-812", "", d2, "unknown", "live"):        "fleet_lanes_links_check",
		linkLaneSQL("c-813", "", "unknown", "SPL-1", "paused"): "fleet_lanes_links_check",
		linkLaneSQL("c-814", "", "unknown", "unknown", "done"): "",
		linkLaneSQL("g-002", "", "unknown", "unknown", "live"): "",
	} {
		if got := l.try(q); got != want {
			t.Errorf("after: %q, want %q: %s", got, want, q)
		}
	}
}

// seedLinkedIssue creates issue n of tenant (its next number) on discussion
// task, whose opener is archived when archived is set.
func seedLinkedIssue(t *testing.T, pg *Postgres, tenant, task string, n int, archived bool) {
	t.Helper()
	ctx, now := context.Background(), time.Now().UTC()
	if _, err := pg.InsertMessage(ctx, Message{TenantID: tenant, MsgID: task, TaskID: task, Channel: ChannelLobby, TS: now,
		FromBox: "box-wui", FromID: "HUM-1", ToBox: "box-wui", ToID: "ALL-0", Kind: "note", Body: "topic", Files: []byte(`[]`),
		Msg: []byte(`{"v":1}`), EnvSig: "sig", Env: []byte(`{"env":1}`), ReceivedAt: now, ExpiresAt: now.Add(24 * time.Hour), IsParent: 1}); err != nil {
		t.Fatal(err)
	}
	is, err := pg.CreateIssue(ctx, Issue{TenantID: tenant, Title: "linked", TaskID: task, Discussions: []string{task}, CreatedBy: "c-1"}, now)
	if err != nil || is.Number != n {
		t.Fatalf("issue %d: %+v %v", n, is, err)
	}
	if !archived {
		return
	}
	if _, err := pg.SetArchived(ctx, tenant, task, "HUM-1", now, true); err != nil {
		t.Fatal(err)
	}
}
