package store

import (
	"context"
	"encoding/json"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestHiddenUnreadReadsEachArchivedLineOnce pins the shape measured on prd t1
// (perf edition 20261004, E04). The archived set used to be joined back to
// messages on the primary key, one probe per hidden line. Planting that join
// fails this test.
func TestHiddenUnreadReadsEachArchivedLineOnce(t *testing.T) {
	sql := newChannelStats("t1").hiddenUnreadRead(nil, time.Now(), "HUM-1", "00000000-0000-4000-8000-000000000001").sql
	if strings.Contains(sql, "m.msg_id = h.msg_id") {
		t.Fatal("hidden unread joins messages a second time on msg_id")
	}
	if !strings.Contains(sql, "m.channel, m.from_id, m.expires_at") {
		t.Fatal("hidden unread dropped channel, from_id and expires_at off the archived pass")
	}
}

// TestChannelUnreadViewJSON is the byte-compare of the channel view on one
// seeded fixture (archived, marked, hidden, an own line, a lobby thread, a
// child of an archived task). Memory and Postgres must print the same JSON.
func TestChannelUnreadViewJSON(t *testing.T) {
	ds := drivers(t)
	pg, ok := ds["postgres"]
	if !ok {
		t.Skip("SPOOL_TEST_PG_DSN unset (run hub-pg.tst.sh)")
	}
	mem := ds["memory"]
	now := time.Now().UTC().Truncate(time.Microsecond)
	gotM := unreadViewJSON(t, mem, now)
	gotP := unreadViewJSON(t, pg, now)
	if gotM != gotP {
		t.Fatalf("view JSON differs\nmemory   %s\npostgres %s", gotM, gotP)
	}
}

// Fixed ids so the two stores seed the same rows and the JSON can be compared
// byte for byte. Not uuid4(): that would differ per store.
const (
	viewKept  = "10000000-0000-4000-8000-000000000001"
	viewGone  = "10000000-0000-4000-8000-000000000002"
	viewLobby = "10000000-0000-4000-8000-000000000003"
	viewLive  = "10000000-0000-4000-8000-000000000004"
	viewArch  = "10000000-0000-4000-8000-000000000005"
	viewOther = "10000000-0000-4000-8000-000000000006"
)

// unreadViewJSON seeds s at now and returns the canonical view JSON. The
// fixture's unread is devel (marked) 2, ops (no mark) 2, lobby 2.
func unreadViewJSON(t *testing.T, s Store, now time.Time) string {
	t.Helper()
	ctx := context.Background()
	tid := newTenant(t, s)
	lobby := viewLobby
	var n int
	line := func(ago time.Duration, task, ch, from, typed, parent string) Message {
		n++
		m := msgFor(tid, task, "box-wui", now, now.Add(-ago), "e")
		m.MsgID = "20000000-0000-4000-8000-" + leftPad(n)
		m.Channel, m.FromID, m.TypedBy, m.ParentTaskID = ch, from, typed, parent
		m.ReceivedAt = now.Add(-ago)
		return m
	}
	insert := func(ms ...Message) {
		t.Helper()
		for _, m := range ms {
			if _, err := s.InsertMessage(ctx, m); err != nil {
				t.Fatal(err)
			}
		}
	}
	kept, gone := viewKept, viewGone
	mark := line(10*time.Minute, kept, "devel", "CLE-07", "", "")
	goneCard := line(9*time.Minute, gone, "devel", "CLE-07", "", "")
	keptCard := line(8*time.Minute, kept, "devel", "CLE-07", "", "")
	insert(mark, goneCard, keptCard,
		line(7*time.Minute, gone, "devel", "CLE-07", "", ""),
		line(6*time.Minute, kept, "devel", "CLE-07", "", ""))
	if _, err := s.SetArchived(ctx, tid, goneCard.MsgID, "HUM-1", now.Add(-5*time.Minute), true); err != nil {
		t.Fatal(err)
	}
	insert(line(4*time.Minute, gone, "devel", "CLE-07", "", ""),
		line(3*time.Minute, kept, "devel", "HUM-1", "", ""),
		line(2*time.Minute, kept, "devel", "CLE-07", "HUM-1", ""))
	expired := line(time.Minute, kept, "devel", "CLE-07", "", "")
	expired.ExpiresAt = now.Add(-time.Second)
	insert(expired)

	liveOps, archOps := viewLive, viewArch
	archCard := line(9*time.Minute, archOps, "ops", "CLE-07", "", "")
	insert(line(10*time.Minute, liveOps, "ops", "CLE-07", "", ""), archCard,
		line(8*time.Minute, archOps, "ops", "CLE-07", "", ""))
	if _, err := s.SetArchived(ctx, tid, archCard.MsgID, "HUM-1", now.Add(-5*time.Minute), true); err != nil {
		t.Fatal(err)
	}
	insert(line(5*time.Minute, liveOps, "ops", "CLE-07", "", ""),
		line(4*time.Minute, liveOps, "ops", "HUM-1", "", ""),
		line(3*time.Minute, archOps, "ops", "HUM-1", "", ""),
		line(90*time.Second, viewOther, "ops", "CLE-07", "", archOps))

	lobbyCard := line(9*time.Minute, lobby, "lobby", "CLE-07", "", "")
	insert(line(10*time.Minute, lobby, "lobby", "CLE-07", "", ""), lobbyCard)
	if _, err := s.SetArchived(ctx, tid, lobbyCard.MsgID, "HUM-1", now.Add(-5*time.Minute), true); err != nil {
		t.Fatal(err)
	}
	insert(line(3*time.Minute, lobbyCard.MsgID, "lobby", "CLE-07", "", ""),
		line(2*time.Minute, lobby, "lobby", "CLE-07", "", ""))

	reads := map[string]ReadMark{"devel": {At: mark.ReceivedAt, MsgID: mark.MsgID}}
	stats, err := s.ViewChannelStats(ctx, tid, now, reads, "HUM-1", lobby)
	if err != nil {
		t.Fatal(err)
	}
	type row struct {
		ChannelID string `json:"channel_id"`
		Count     int    `json:"count"`
		Unread    int    `json:"unread"`
		Posters   int    `json:"posters"`
		LastMsgID string `json:"last_msg_id"`
		LastAt    string `json:"last_at"`
	}
	out := make([]row, 0, len(stats))
	unread := map[string]int{}
	for _, st := range stats {
		at := ""
		if !st.LastAt.IsZero() {
			at = strconv.FormatInt(st.LastAt.UTC().UnixMicro(), 10)
		}
		out = append(out, row{st.ChannelID, st.Count, st.Unread, st.Posters, st.LastMsgID, at})
		unread[st.ChannelID] = st.Unread
	}
	// The list is newest-activity first. Compare it sorted by id so the byte
	// check is the rows, not the sort.
	sort.Slice(out, func(i, j int) bool { return out[i].ChannelID < out[j].ChannelID })
	raw, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	if unread["devel"] != 2 || unread["ops"] != 2 || unread["lobby"] != 2 {
		t.Fatalf("unread devel/ops/lobby = %d/%d/%d, want 2/2/2", unread["devel"], unread["ops"], unread["lobby"])
	}
	return string(raw)
}

// leftPad is 12 lowercase hex digits, the tail of a uuid.
func leftPad(n int) string {
	s := strconv.FormatInt(int64(n), 16)
	return strings.Repeat("0", 12-len(s)) + s
}

// hiddenUnreadBufferBudget is the shared-buffer ceiling of one hidden-unread
// read over hiddenUnreadTopics archived topics (16 lines each), spread over
// hiddenUnreadChannels channels, next to another tenant hiddenUnreadOtherShare
// times its size, with the plan pinned to index probes (probePlan).
// The planner's statistics are table-wide, so an unpinned count depended on
// what else was in messages (SPL-8941, testkit postgres:16, idle and 3
// copies at once):
//   - one channel only: ndistinct 1 made the "not a marked channel" filter
//     estimate rows=1; a nested loop over 64 M join-filter rows ran 37 s and
//     hit the 20 s statement_timeout (57014), idle as well as loaded (n=15);
//   - this tenant alone in the table: three seq scans of the shared table, so
//     the count grew with every other tenant's and every dead row (4 446 ->
//     21 011 over 6 runs on one database, 30 959..42 274 with 3 copies, n=15):
//     the 6 023 / 6 542 > 6 000 reds on master;
//   - next to a larger tenant, unpinned: two plans of near-equal cost, 11 373..
//     11 483 or 27 218..27 366 buffers (n=27), and the planted rejoin chose a
//     hash join, 12 541 buffers, inside that band (n=2).
//
// Pinned: 31 207..31 222 idle, 31 305..35 267 with 3 copies, 2 000 pkey
// probes (n=12). The planted primary-key rejoin (perf E04, fc89bc720): 34 000
// probes, 155 216..159 214 buffers (n=2). The budget is ~1.7x the loaded
// maximum and under 0.4x the plant.
//
// The probe ceiling is one per archived card plus one per channel
// (hiddenUnreadProbeCeiling). The extra per channel is the um gate, not a
// line: its "has a hidden line" check reads the channel's first line off
// messages_channel_stats and, when that line is not itself archived, runs
// hiddenLineSQL's EXISTS, whose z.msg_id = u.task_id arm probes
// messages_pkey once (SPL-9406: 2 001 probes on CI run 51549358953, a
// messages_pkey node with 1 loop under InitPlan um). Which line comes first
// among equal (tenant_id, channel) keys follows heap order, so it depends
// on where the seed's rows landed next to other tests' freed pages: the
// card first, 0 loops; a reply first, 1. Every line of this fixture is
// hidden, so the gate stops at the first line of the first channel; its
// probes are bounded by channels, never by lines. A rejoin of the hidden
// lines costs one probe per line, 32 000 here: 4 000 times that margin.
const (
	hiddenUnreadTopics        = 2000
	hiddenUnreadLinesPerTopic = 16
	hiddenUnreadChannels      = 8
	hiddenUnreadOtherShare    = 2
	hiddenUnreadBufferBudget  = 60000
	hiddenUnreadProbeCeiling  = hiddenUnreadTopics + hiddenUnreadChannels
)

// TestHiddenUnreadBufferBudget (Postgres): building the archived set and
// counting it touch at most hiddenUnreadBufferBudget shared buffers, and the
// plan does not probe messages_pkey once per hidden line.
func TestHiddenUnreadBufferBudget(t *testing.T) {
	pg := perfStore(t, "")
	ctx := context.Background()
	tid, other := perfTenant(t, pg), perfTenant(t, pg)
	t.Cleanup(func() {
		_ = pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = ANY($1)`, []string{tid, other})
			return err
		})
	})
	now := time.Now().UTC().Truncate(time.Second)
	n := hiddenUnreadTopics * hiddenUnreadLinesPerTopic
	seedHiddenUnread(t, pg, other, now, hiddenUnreadOtherShare*n)
	seedHiddenUnread(t, pg, tid, now, n)
	if _, err := pg.pool.Exec(ctx, `ANALYZE messages`); err != nil {
		t.Fatal(err)
	}
	cs := newChannelStats(tid)
	r := cs.hiddenUnreadRead(nil, now, "HUM-1", "00000000-0000-4000-8000-0000000000aa")
	var sum int
	if err := pg.queryTenant(ctx, tid, r.sql, r.args, func(rows pgx.Rows) error {
		var ch string
		var n int
		if err := rows.Scan(&ch, &n); err != nil {
			return err
		}
		sum += n
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if sum != n {
		t.Fatalf("hidden lines = %d, want %d", sum, n)
	}
	indexes, buffers, ms := explainPlan(t, pg, tid, r.sql, r.args, probePlan...)
	probes := 0
	for _, ix := range indexes {
		if ix.name == "messages_pkey" {
			probes += ix.loops
		}
	}
	t.Logf("PERF hidden unread: topics=%d lines=%d shared buffers=%d pkey probes=%d exec=%.2f ms indexes=%v", hiddenUnreadTopics, n, buffers, probes, ms, indexes)
	// One probe per archived card is the card itself (the msg_id branch), at
	// most one per channel is the um gate; one per hidden line is the rejoin
	// E04 removed.
	if probes > hiddenUnreadProbeCeiling {
		t.Fatalf("plan probes messages_pkey %d times for %d archived cards in %d channels (ceiling %d); the archived pass must carry the line",
			probes, hiddenUnreadTopics, hiddenUnreadChannels, hiddenUnreadProbeCeiling)
	}
	if buffers > hiddenUnreadBufferBudget {
		t.Fatalf("hidden unread touched %d shared buffers, budget %d", buffers, hiddenUnreadBufferBudget)
	}
}

// probePlan pins a measured read to index probes: no seq scan of the shared
// table, no hash or merge join. The planner's statistics are table-wide, so
// without it the plan, and the buffer count, follow whatever other tenants and
// dead rows are in messages (SPL-8941). Every join then shows as probes: a
// rejoin of the hidden lines costs one messages_pkey probe per line.
var probePlan = []string{"SET LOCAL enable_seqscan = off", "SET LOCAL enable_hashjoin = off", "SET LOCAL enable_mergejoin = off"}

// seedHiddenUnread writes lines messages for tenant: topics of
// hiddenUnreadLinesPerTopic lines spread over hiddenUnreadChannels channels,
// each topic's first line archived.
func seedHiddenUnread(t *testing.T, pg *Postgres, tenant string, now time.Time, lines int) {
	t.Helper()
	ctx := context.Background()
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id,
			to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at, archived_at)
			SELECT $1,
				('10000000-0000-4000-8000-' || lpad(to_hex(g), 12, '0'))::uuid,
				('10000000-0000-4000-8000-' || lpad(to_hex(((g - 1) / $5) * $5 + 1), 12, '0'))::uuid,
				'hu-' || (((g - 1) / $5) % $6), $2::timestamptz, 'box-a', 'CLE-01', 'box-b', 'HUM-2', 'note', 'b', '{"v":1}', 'sig',
				convert_to('x', 'UTF8'), $2::timestamptz - (g || ' seconds')::interval, $3::timestamptz,
				CASE WHEN (g - 1) % $5 = 0 THEN $2::timestamptz ELSE NULL::timestamptz END
			FROM generate_series(1, $4) g`, tenant, now, now.Add(30*24*time.Hour), lines, hiddenUnreadLinesPerTopic, hiddenUnreadChannels)
		return err
	}); err != nil {
		t.Fatal(err)
	}
}

// explainUnread runs EXPLAIN (ANALYZE, BUFFERS) of sql in the tenant scope and
// returns every index the plan uses plus the root shared-buffer total.
func explainUnread(t *testing.T, pg *Postgres, tenant, sql string, args []any) ([]string, int, float64) {
	t.Helper()
	used, buffers, ms := explainPlan(t, pg, tenant, sql, args)
	names := make([]string, 0, len(used))
	for _, ix := range used {
		names = append(names, ix.name)
	}
	return names, buffers, ms
}

// planIndex is one plan node's index and how many times it ran.
type planIndex struct {
	name  string
	loops int
}

// explainPlan is explainUnread with each index node's actual loops, after
// the SET LOCAL settings given.
func explainPlan(t *testing.T, pg *Postgres, tenant, sql string, args []any, settings ...string) ([]planIndex, int, float64) {
	t.Helper()
	ctx := context.Background()
	var raw []byte
	if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		for _, set := range append([]string{`SET LOCAL statement_timeout = '20s'`}, settings...) {
			if _, err := tx.Exec(ctx, set); err != nil {
				return err
			}
		}
		return tx.QueryRow(ctx, `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) `+sql, args...).Scan(&raw)
	}); err != nil {
		t.Fatal(err)
	}
	var doc []struct {
		Plan struct {
			SharedHit  int               `json:"Shared Hit Blocks"`
			SharedRead int               `json:"Shared Read Blocks"`
			Plans      []json.RawMessage `json:"Plans"`
			IndexName  string            `json:"Index Name"`
			Loops      int               `json:"Actual Loops"`
		} `json:"Plan"`
		ExecutionTime float64 `json:"Execution Time"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	var indexes []planIndex
	var walk func(node json.RawMessage)
	walk = func(node json.RawMessage) {
		var n struct {
			IndexName string            `json:"Index Name"`
			Loops     int               `json:"Actual Loops"`
			Plans     []json.RawMessage `json:"Plans"`
		}
		if err := json.Unmarshal(node, &n); err != nil {
			t.Fatal(err)
		}
		if n.IndexName != "" {
			indexes = append(indexes, planIndex{n.IndexName, n.Loops})
		}
		for _, c := range n.Plans {
			walk(c)
		}
	}
	root, err := json.Marshal(doc[0].Plan)
	if err != nil {
		t.Fatal(err)
	}
	walk(root)
	return indexes, doc[0].Plan.SharedHit + doc[0].Plan.SharedRead, doc[0].ExecutionTime
}
