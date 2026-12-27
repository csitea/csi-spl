package store

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9751: the archived priority-1 discussions are read once per discussion
// and workspace, not once per issue link. The counts before and after are in
// csi-spl-doc/specs/175-alert-root-causes-99-9/hub-prio-one-read-2026-12-27.md.
//
// RED CONTROL: put NOT EXISTS (... tenants a JOIN topic_heads h ...) back into
// the last WHERE of prioOneOpenSQL -> both counts grow with the issue links.
func TestPrioOneOpenReadsHeadsOncePerTopic(t *testing.T) {
	pg := perfStore(t, "")
	ctx := context.Background()
	tid := perfTenant(t, pg)
	t.Cleanup(func() {
		_ = pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1 OR tenant_id LIKE $1 || '-%'`, tid)
			return err
		})
	})
	now := time.Now().UTC().Truncate(time.Second)
	const topics, issues, heads, others = 200, 4000, 20000, 22 // 20 issues a topic, prd's shape
	key := `md5($1 || ':' || g::text)::uuid`
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		for _, q := range []struct {
			sql  string
			args []any
		}{
			{`INSERT INTO tenants (tenant_id, root_pubkey) SELECT $1 || '-' || g, $2 FROM generate_series(1, $3::int) g`, []any{tid, []byte(pubkey()), others}},
			{`INSERT INTO topic_heads (tenant_id, task_id, last_at, last_msg_id, valid_until, card_archived, archived_rows, rev, changed_at)
				SELECT $1, ` + key + `, $2, gen_random_uuid(), $3, g % 5 = 0, 0, 1, $2 FROM generate_series(1, $4::int) g`,
				[]any{tid, now, now.Add(24 * time.Hour), heads}},
			{`INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
				SELECT $1, ` + key + `, 1, 'HUM-10', $2 FROM generate_series(1, $3::int) g`, []any{tid, now, topics}},
			{`INSERT INTO issue_counters (tenant_id, last_number) VALUES ($1, $2)`, []any{tid, issues}},
			{`INSERT INTO issues (tenant_id, number, title, task_id, created_by, updated_by)
				SELECT $1, g, 'i', gen_random_uuid(), 'HUM-1', 'HUM-1' FROM generate_series(1, $2::int) g`, []any{tid, issues}},
			{`INSERT INTO issue_discussions (tenant_id, number, task_id, linked_by, linked_at)
				SELECT $1, n, md5($1 || ':' || (1 + n % $3::int)::text)::uuid, 'HUM-1', $4 FROM generate_series(1, $2::int) n`,
				[]any{tid, issues, topics, now}},
		} {
			if _, err := tx.Exec(ctx, q.sql, q.args...); err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `ANALYZE topic_heads; ANALYZE topic_priorities; ANALYZE issue_discussions; ANALYZE issues; ANALYZE tenants`); err != nil {
		t.Fatal(err)
	}
	rows, err := pg.PrioOneOpenIssues(ctx, tid, true)
	if err != nil {
		t.Fatal(err)
	}
	own := 0
	for _, r := range rows {
		if r.IssueTenant == tid {
			own++
		}
	}
	if want := issues / topics * (topics - topics/5); own != want {
		t.Fatalf("CONTROL: %d unfinished issues of the live discussions, want %d", own, want)
	}
	var tenants, prioOne int
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT (SELECT count(*) FROM tenants), (SELECT count(*) FROM topic_priorities WHERE priority = 1)`).Scan(&tenants, &prioOne)
	}); err != nil {
		t.Fatal(err)
	}
	loops := planLoops(t, pg, prioOneOpenSQL)
	t.Logf("PERF tenants=%d priority-1=%d links=%d: scans of tenants=%d, of topic_heads=%d", tenants, prioOne, issues, loops["tenants"], loops["topic_heads"])
	// each discussion may cost one scan of tenants for gone and one for the
	// links, each pair of discussion and workspace one probe of topic_heads
	if loops["tenants"] == 0 || loops["tenants"] > 2*prioOne+2 {
		t.Errorf("tenants scanned %d times for %d priority-1 discussions: it is read per issue link", loops["tenants"], prioOne)
	}
	if loops["topic_heads"] == 0 || loops["topic_heads"] > prioOne*tenants {
		t.Errorf("topic_heads probed %d times for %d discussions x %d workspaces: it is read per issue link", loops["topic_heads"], prioOne, tenants)
	}
}

// planLoops runs EXPLAIN ANALYZE of sql under the operator scope in a
// rolled-back transaction: how often each table was scanned, all its plan
// nodes together.
func planLoops(t *testing.T, pg *Postgres, sql string) map[string]int {
	t.Helper()
	ctx, errRollback := context.Background(), errors.New("rollback")
	type node struct {
		Relation string  `json:"Relation Name"`
		Loops    float64 `json:"Actual Loops"`
		Plans    []json.RawMessage
	}
	var plan []struct{ Plan json.RawMessage }
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		var raw []byte
		if err := tx.QueryRow(ctx, `EXPLAIN (ANALYZE, FORMAT JSON) `+sql).Scan(&raw); err != nil {
			return err
		}
		if err := json.Unmarshal(raw, &plan); err != nil {
			return err
		}
		return errRollback
	}); !errors.Is(err, errRollback) {
		t.Fatal(err)
	}
	out := map[string]int{}
	todo := []json.RawMessage{plan[0].Plan}
	for len(todo) > 0 {
		var n node
		if err := json.Unmarshal(todo[0], &n); err != nil {
			t.Fatal(err)
		}
		if n.Relation != "" {
			out[n.Relation] += int(n.Loops)
		}
		todo = append(todo[1:], n.Plans...)
	}
	return out
}

// The rows across workspaces (SPL-9751), the same on Memory and Postgres and
// before and after the rewrite: a discussion archived in another workspace is
// over for the operator's read and live in the own one, a discussion set to 1
// in two workspaces answers a row for each, an origin link is no link.
func TestPrioOneOpenIssuesAcrossWorkspaces(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 27, 5, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid, far := newTenant(t, st), newTenant(t, st)
			is, ps := st.(Issues), st.(TopicPriorityStore)
			both, farArchived, origin := uuid4(), uuid4(), uuid4()
			for _, s := range [][2]string{{tid, both}, {far, both}, {tid, farArchived}, {tid, origin}} {
				if _, err := ps.SetTopicPriority(ctx, s[0], s[1], 1, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			row := func(prio, topic string, i Issue) string {
				return strings.Join([]string{prio, topic, i.TenantID, IssueKey(i.Prefix, i.Number)}, " ")
			}
			own, away := chainIssue(t, is, tid, both, t0), chainIssue(t, is, far, both, t0)
			gone := chainIssue(t, is, tid, farArchived, t0)
			linked := chainIssue(t, is, tid, uuid4(), t0)
			if ok, err := st.(IssueDiscussions).LinkIssueOriginDiscussion(ctx, tid, linked.Number, far, origin, "operator", t0); err != nil || !ok {
				t.Fatalf("origin link: %v %v", ok, err)
			}
			card := Message{TenantID: far, MsgID: farArchived, TaskID: farArchived, Channel: ChannelLobby, TS: t0, FromBox: "box-wui", FromID: "HUM-1",
				ToBox: "box-wui", ToID: "ALL-0", Kind: "note", Body: "x", Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "sig",
				Env: []byte(`{"env":1}`), ReceivedAt: t0, ExpiresAt: t0.AddDate(1, 0, 0), IsParent: 1}
			if _, err := st.InsertMessage(ctx, card); err != nil {
				t.Fatal(err)
			}
			check := func(when, tenant string, all bool, want ...string) {
				t.Helper()
				rows, err := st.(PrioOneOpen).PrioOneOpenIssues(ctx, tenant, all)
				if err != nil {
					t.Fatal(err)
				}
				got := []string{}
				for _, r := range rows {
					if r.PrioTenant == tid || r.PrioTenant == far { // not another test's workspace
						got = append(got, strings.Join([]string{r.PrioTenant, r.TaskID, r.IssueTenant, r.Key}, " "))
					}
				}
				slices.Sort(got)
				slices.Sort(want)
				if !slices.Equal(got, want) {
					t.Errorf("%s, all=%v:\n got %q\nwant %q", when, all, got, want)
				}
			}
			four := []string{row(tid, both, own), row(tid, both, away), row(far, both, own), row(far, both, away)}
			check("CONTROL before the archive", tid, true, append(slices.Clone(four), row(tid, farArchived, gone))...)
			if _, err := st.SetArchived(ctx, far, farArchived, "HUM-1", t0, true); err != nil {
				t.Fatal(err)
			}
			check("archived elsewhere", tid, true, four...)
			check("archived elsewhere", tid, false, row(tid, both, own), row(tid, farArchived, gone))
			check("the other workspace", far, false, row(far, both, away))
		})
	}
}
