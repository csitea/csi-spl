package store

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-7865: the prd "hub views slow" alert from 2026-12-13 was the Flow badge
// count (GET /v1/view/flow?counts_only=true, flowCountsSQL) running past the
// 5 s view limit (SPL-8183 F1). Its per-line read_marks probes built the key
// in the qual ('f:' || msg_id, 'ch:' || channel, 't:' || task_id, 'dm:' ||
// from_id). textcat is not leakproof, so under row-level security Postgres
// kept that qual behind the policy (the SPL-2705 trap) and read_marks_pkey
// sought on (tenant_id, member_id) only: every probe read all the member's
// marks. 2026-12-17, prd t1 HUM-10 (2 506 marks): 227 probes x 2 506 rows for
// the f: arm alone, flow_counts p50 1 843 ms, p95 3 187 ms (n=5,
// do_spl_db_hot_measure). A key taken from a column (mk.k of a one-row
// OFFSET 0 subquery) is a leakproof texteq, so it is an index key.

// markProbeScans walks the EXPLAIN of sql under the tenant scope and returns
// every read_marks scan that runs more than once (a per-line or per-place
// probe) as "<node> x<loops> cond=<index cond>": one that is a Seq Scan or
// whose index cond has no mark_key reads all the member's marks per loop.
func markProbeScans(t *testing.T, pg *Postgres, tenant, sql string, args []any) (probes, bad []string) {
	t.Helper()
	ctx := context.Background()
	var raw []byte
	if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `EXPLAIN (ANALYZE, FORMAT JSON) `+sql, args...).Scan(&raw)
	}); err != nil {
		t.Fatal(err)
	}
	type node struct {
		Type     string `json:"Node Type"`
		Relation string `json:"Relation Name"`
		Index    string `json:"Index Name"`
		Cond     string `json:"Index Cond"`
		Loops    int    `json:"Actual Loops"`
		Plans    []node `json:"Plans"`
	}
	var doc []struct {
		Plan node `json:"Plan"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil || len(doc) == 0 {
		t.Fatalf("plan: %v", err)
	}
	var walk func(n node)
	walk = func(n node) {
		marks := strings.HasPrefix(n.Index, "read_marks") || (n.Relation == "read_marks" && n.Type == "Seq Scan")
		if marks && n.Loops > 1 {
			s := fmt.Sprintf("%s %s x%d cond=%s", n.Type, n.Index, n.Loops, n.Cond)
			probes = append(probes, s)
			if n.Type == "Seq Scan" || !strings.Contains(n.Cond, "mark_key") {
				bad = append(bad, s)
			}
		}
		for _, c := range n.Plans {
			walk(c)
		}
	}
	walk(doc[0].Plan)
	return probes, bad
}

// TestFlowCountsMarkProbesKeyOnMarkKey: for a member with prd's mark count,
// every read_marks probe of the Flow counts seeks on the whole primary key,
// and the counts stay right: CONTROL, the f:, t:, ch: and dm: marks the
// probes look up still cover their lines.
func TestFlowCountsMarkProbesKeyOnMarkKey(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	lobby := uuid4()
	base := time.Now().UTC().Truncate(time.Microsecond).Add(-time.Hour)
	now := base.Add(time.Hour)
	n := 0
	post := func(from, fromBox, to, channel, task, body string) Message {
		t.Helper()
		n++
		at := base.Add(time.Duration(n) * time.Second)
		m := msgFor(tid, task, "box-a", at, at, "env-"+uuid4())
		m.FromID, m.FromBox, m.ToID, m.Channel, m.Body = from, fromBox, to, channel, body
		if _, err := pg.InsertMessage(ctx, m); err != nil {
			t.Fatal(err)
		}
		return m
	}
	var first []Message // each topic's first line, the f: mark target
	topics := make([]string, 30)
	for i := range topics {
		topics[i] = uuid4()
		ch := "lobby"
		if i%2 == 1 {
			ch = "feedback"
		}
		first = append(first, post("c-034", "box-a", "", ch, topics[i], "@HUM-1 card"))
		post("c-034", "box-a", "", ch, topics[i], "@HUM-1 reply")
	}
	dm := post("c-034", "box-a", "HUM-1", "", uuid4(), "dm")
	if _, err := pg.pool.Exec(ctx, `VACUUM ANALYZE read_marks, messages, flow_events`); err != nil {
		t.Fatal(err)
	}
	// prd's shape: a heavy reader holds thousands of f: marks of old lines,
	// planted after the ANALYZE: the planner believes the member has almost
	// none, the state in which a plain JOIN of the key and read_marks scanned
	// the member's marks first.
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO read_marks (tenant_id, member_id, mark_key, at, msg_id)
			SELECT $1, 'HUM-1', 'f:' || gen_random_uuid(), $2::timestamptz - interval '30 days', '' FROM generate_series(1, 3000)`, tid, base)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	args := []any{tid, "HUM-1", now, PublicChannels, lobby}
	sql := flowCountsSQL("$1", "$2", "$3", "$4::text[]", "$5::text")
	unread := func() int {
		t.Helper()
		var u int
		if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT q.um + q.ur + q.ud FROM (`+sql+`) q(cm, cr, cd, cc, cdm, um, ur, ud, uc, udm, rel, keys)`, args...).Scan(&u)
		}); err != nil {
			t.Fatal(err)
		}
		return u
	}
	if u := unread(); u != 61 {
		t.Fatalf("unread %d with no mark on the lines, want 61 (60 channel lines + 1 dm)", u)
	}
	// CONTROL: one mark of each arm covers its lines.
	marks := map[string]ReadMark{
		FlowMarkKey(first[0].MsgID): {At: now, MsgID: first[0].MsgID},                 // f: topic 0's card
		ThreadMarkKey(topics[2]):    {At: now, MsgID: ""},                             // t: both lines of topic 2
		"ch:feedback":               {At: first[3].ReceivedAt, MsgID: first[3].MsgID}, // ch: topics 1 and 3's cards, topic 1's reply
		"dm:c-034":                  {At: dm.ReceivedAt, MsgID: dm.MsgID},             // dm: by peer
	}
	if err := pg.SaveReadMarks(ctx, tid, "HUM-1", marks, now); err != nil {
		t.Fatal(err)
	}
	if u, want := unread(), 61-1-2-3-1; u != want {
		t.Fatalf("CONTROL: unread %d after one f:, t:, ch: and dm: mark, want %d", u, want)
	}
	probes, bad := markProbeScans(t, pg, tid, sql, args)
	t.Logf("read_marks probes:\n%s", strings.Join(probes, "\n"))
	if len(probes) == 0 {
		t.Fatalf("no per-line read_marks probe in the plan")
	}
	if len(bad) > 0 {
		t.Fatalf("%d of %d read_marks probes do not seek on mark_key (each reads every mark of the member):\n%s",
			len(bad), len(probes), strings.Join(bad, "\n"))
	}

	// The channel stats' per-line t: probe (threadReadSQL, ViewChannelStats).
	thread := `SELECT count(*) FROM messages a WHERE a.tenant_id = $1 AND a.channel IS NOT NULL` + threadReadSQL("a", "$1", "$2::text")
	var left int
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, thread, tid, "HUM-1").Scan(&left)
	}); err != nil {
		t.Fatal(err)
	}
	if left != 60-2 {
		t.Fatalf("CONTROL: threadReadSQL leaves %d channel lines unread, want 58 (topic 2's t: mark covers 2)", left)
	}
	probes, bad = markProbeScans(t, pg, tid, thread, []any{tid, "HUM-1"})
	if len(probes) == 0 || len(bad) > 0 {
		t.Fatalf("threadReadSQL's read_marks probes %v, %d do not seek on mark_key", probes, len(bad))
	}
}
