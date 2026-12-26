package store

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// C241, rdb 0429 (SPL-9351, spec 153 3.44): the old rows without a link are
// filled or ended, then a queue row or an open lane without one is refused.
// Postgres only, in one rolled-back transaction. "Before" drops the two
// CHECKs: every bad row below is stored then (the red control).
const d429 = "9351d15c-0000-4000-8000-000000000002"

// linksTx is the rolled-back transaction of the 0429 test.
type linksTx struct {
	*testing.T
	tx     pgx.Tx
	tenant string
}

// try runs q under a savepoint: "" stored, else the name of the constraint.
func (l linksTx) try(q string, args ...any) string {
	l.Helper()
	err := pgx.BeginFunc(context.Background(), l.tx, func(sp pgx.Tx) error {
		_, err := sp.Exec(context.Background(), q, args...)
		return err
	})
	var pe *pgconn.PgError
	if errors.As(err, &pe) && pe.ConstraintName != "" {
		return pe.ConstraintName
	}
	if err != nil {
		l.Fatalf("%s: %v", q, err)
	}
	return ""
}

func (l linksTx) ask(id, state, disc, issue string) string {
	return l.try(`INSERT INTO fleet_asks (tenant_id, fleet, ask_id, role, kind, from_agent, writer_box, topic, state, discussion, issue_key)
		VALUES ($1, 'f429', $2, 'orch', 'task', 'c-002', 'box-a', 'lane-x', $3, nullif($4, '')::uuid, $5)`, l.tenant, id, state, disc, issue)
}

func (l linksTx) lane(agent, scope, topic, issue, state string) string {
	return l.try(`INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, scope, state, writer_box, topic, issue_key)
		VALUES ($1, 'f429', $2, 'box-a', $3, $4, 'box-a', $5, $6)`, l.tenant, agent, scope, state, topic, issue)
}

// want compares one text the row id reads after 0429.
func (l linksTx) want(what, q, id, want string) {
	l.Helper()
	var got string
	if err := l.tx.QueryRow(context.Background(), q, l.tenant, id).Scan(&got); err != nil || got != want {
		l.Errorf("%s %s reads %q (%v), want %q", what, id, got, err, want)
	}
}

func TestFleetRowsLinksRequired0429(t *testing.T) {
	pg, ctx, now := rlsStore(t), context.Background(), time.Now().UTC()
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), "0429_fleet_rows_links_required.sql"))
	if err != nil {
		t.Fatal(err)
	}
	tenant, topics := newTenant(t, pg), [2]string{uuid4(), uuid4()}
	var opener string
	for i, task := range topics { // issue 1 on a live discussion, issue 2 on one archived below
		opener = topicMsg(t, pg, tenant, task, "topic")
		if is, err := pg.CreateIssue(ctx, Issue{TenantID: tenant, Title: "linked", TaskID: task, Discussions: []string{task}, CreatedBy: "c-1"}, now); err != nil || is.Number != i+1 {
			t.Fatalf("issue %d: %+v %v", i+1, is, err)
		}
	}
	if _, err := pg.SetArchived(ctx, tenant, opener, "HUM-1", now, true); err != nil {
		t.Fatal(err)
	}
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	l := linksTx{t, tx, tenant}
	l.try(`SELECT set_config('app.rls_scope', 'operator', true)`)
	l.try(`ALTER TABLE fleet_asks DROP CONSTRAINT IF EXISTS fleet_asks_links_check`)
	l.try(`ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_links_check`)
	asks := [][5]string{ // state, discussion, issue; then "state discussion ended?" and the CHECK's answer
		{"queued", "", "SPL-1", "queued " + topics[0] + " false", "fleet_asks_links_check"},
		{"queued", "", "SPL-2", "paused " + topics[1] + " false", "fleet_asks_links_check"}, // archived: parked
		{"queued", "", "SPL-77", "declined  true", "fleet_asks_links_check"},                // no discussion to find
		{"paused", d429, "", "declined " + d429 + " true", "fleet_asks_links_check"},
		{"queued", d429, "SPL-1", "queued " + d429 + " false", ""}, // CONTROL: linked; the next two are no queue rows
		{"acked", "", "", "acked  false", ""},
		{"open", "", "SPL-1", "open  false", ""},
	}
	lanes := [][6]string{ // agent, scope, topic, issue, state; then the state after
		{"c-801", "", "unknown", "SPL-1", "live", "done"},
		{"c-802", "", d429, "unknown", "paused", "done"},
		{"c-803", "", d429, "SPL-1", "live", "live"}, // CONTROL, as every row below
		{"c-804", "", "unknown", "unknown", "done", "done"},
		{"BOX-0", "", "unknown", "unknown", "live", "live"},
		{"c-001", "", "unknown", "unknown", "live", "live"},
		{"CLE-003", "", "unknown", "unknown", "live", "live"},
		{"c-462", "role c-462 (rotation x)", "unknown", "unknown", "live", "live"},
	}
	var ids []string
	put := func(when string) {
		for i, a := range asks {
			ids = append(ids, uuid4())
			if got := l.ask(ids[len(ids)-1], a[0], a[1], a[2]); (when == "after" && got != a[4]) || (when == "before" && got != "") {
				t.Errorf("%s: ask %d %v: %q", when, i, a, got)
			}
		}
		for _, a := range lanes {
			want := map[bool]string{true: "fleet_lanes_links_check"}[when == "after" && a[4] != a[5]]
			if got := l.lane(a[0], a[1], a[2], a[3], a[4]); got != want {
				t.Errorf("%s: lane %v: %q, want %q", when, a, got, want)
			}
		}
	}
	put("before")
	for _, round := range []string{"after", "applied again"} {
		if got := l.try(string(raw)); got != "" {
			t.Fatalf("%s: 0429 refused by %s", round, got)
		}
		for i, a := range asks {
			l.want(fmt.Sprintf("%s: ask %v", round, a[:3]), `SELECT concat_ws(' ', state, coalesce(discussion::text, ''), (reason LIKE '%SPL-9351%')::text)
				FROM fleet_asks WHERE tenant_id = $1 AND ask_id = $2`, ids[i], a[3])
		}
		for _, a := range lanes {
			l.want(round+": lane", `SELECT state FROM fleet_lanes WHERE tenant_id = $1 AND fleet = 'f429' AND agent_id = $2`, a[0], a[5])
		}
	}
	l.try(`DELETE FROM fleet_lanes WHERE tenant_id = $1`, tenant)
	put("after")
}
