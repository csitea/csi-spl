package store

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 row B1b part 2a-ii (SPL-7152): the lane estimate, the same answer
// from Memory and Postgres, and how many rows Postgres reads for it.

// readEstimate is the lane estimate of the pool {box}, in cores and KB.
func readEstimate(t *testing.T, st Store, box string, now time.Time) [2]float64 {
	t.Helper()
	ctx, r := context.Background(), shareKnobs.reads()
	switch s := st.(type) {
	case *Memory:
		s.shareEstimate(&r, map[string]BoxStat{box: {}}, now)
	case *Postgres:
		if err := s.inTenant(ctx, "op", func(tx pgx.Tx) error {
			return s.shareEstimate(ctx, tx, shareEstimateSQL, []string{box}, now, func(w pgx.Rows) error { return w.Scan(&r.estCores, &r.estKB) })
		}); err != nil {
			t.Fatal(err)
		}
	}
	return [2]float64{r.estCores, r.estKB}
}

func TestClusterShareEstimate(t *testing.T) {
	type tick struct {
		ago   time.Duration
		lanes []BoxLaneUsage
	}
	use := func(agent string, cores float32) BoxLaneUsage {
		return BoxLaneUsage{AgentID: agent, CPUCores: cores, RSSKB: int64(cores) * 100, SwapKB: int64(cores)}
	}
	at := func(ago time.Duration, lanes ...BoxLaneUsage) tick { return tick{ago, lanes} }
	cnf, us := [2]float64{1.6, 1024}, time.Microsecond
	for _, c := range []struct {
		name  string
		ticks []tick
		want  [2]float64
	}{
		{"no rows: the cnf value", nil, cnf},
		{"one row", []tick{at(time.Hour, use("c-101", 4))}, [2]float64{4, 404}},
		{"an even count", []tick{at(time.Hour, use("c-101", 4), use("c-102", 8))}, [2]float64{6, 606}},
		{"an odd count", []tick{at(time.Hour, use("c-101", 4), use("c-102", 8), use("c-103", 9))}, [2]float64{8, 808}},
		{"both ends of the 24 h", []tick{at(24*time.Hour, use("c-101", 2)), at(0, use("c-101", 6))}, [2]float64{4, 404}},
		{"just outside them", []tick{at(24*time.Hour+us, use("c-101", 2)), at(-us, use("c-101", 6))}, cnf},
		{"a part starts at the even hour", []tick{at(time.Hour, use("c-101", 2)), at(time.Hour+us, use("c-101", 6))}, [2]float64{4, 404}},
		{"the newest tick of a part", []tick{at(10*time.Minute, use("c-101", 2)), at(20*time.Minute, use("c-101", 8), use("c-102", 8))}, [2]float64{2, 202}},
		{"only role seats", []tick{at(time.Hour, use("c-001", 9), use("CLE-003", 9))}, cnf},
		{"a tick of role seats only is passed over", []tick{at(10*time.Minute, use("c-001", 9)), at(20*time.Minute, use("c-101", 3))}, [2]float64{3, 303}},
		{"a role seat with its box", []tick{at(time.Hour, use("c-001@box-a", 9), use("CLE-002@box-a", 9), use("c-101@box-a", 3))}, [2]float64{3, 303}},
		{"001 of no agent", []tick{at(time.Hour, use("HUM-001", 7), use("c-101", 3))}, [2]float64{5, 505}},
	} {
		for name, st := range shareStores(t) {
			t.Run(c.name+"/"+name, func(t *testing.T) {
				box := uid("e-")
				for _, k := range c.ticks {
					putLanes(t, st.(BoxLaneUsageStore), box, gateNow.Add(-k.ago), k.lanes...)
				}
				putLanes(t, st.(BoxLaneUsageStore), uid("x-"), gateNow, use("c-101", 50)) // outside the pool
				if got := readEstimate(t, st, box, gateNow); got != c.want {
					t.Errorf("estimate %v, want %v", got, c.want)
				}
			})
		}
	}
}

// planRows is how many rows of box_lane_usage a plan read, kept or not.
func planRows(p map[string]any) (n float64) {
	num := func(k string) float64 { f, _ := p[k].(float64); return f }
	if p["Relation Name"] == "box_lane_usage" {
		n = (num("Actual Rows") + num("Rows Removed by Filter") + num("Rows Removed by Index Recheck")) * num("Actual Loops")
	}
	kids, _ := p["Plans"].([]any)
	for _, k := range kids {
		n += planRows(k.(map[string]any))
	}
	return n
}

// TestClusterShareEstimateReads guards the cost by a count, not a clock: the
// estimate reads about one tick per box and part, not the day, also with a box
// in the pool that sent nothing. Before the transaction ends sorting is on again.
func TestClusterShareEstimateReads(t *testing.T) {
	const lanes, ticks = 10, 288
	pg, ctx := rlsStore(t), context.Background()
	boxes := []string{uid("silent-")}
	for range 10 {
		boxes = append(boxes, uid("p-"))
	}
	if _, err := pg.asOperator2(ctx, `INSERT INTO box_lane_usage (box, writer_box, at, agent_id, cpu_cores, rss_kb, swap_kb)
		SELECT b, b, $2::timestamptz - t * interval '5 min', 'c-' || 100 + l, l, l, 0
		FROM unnest($1::text[]) b, generate_series(0, $3::int - 1) t, generate_series(1, $4::int) l
		ORDER BY t DESC, b`, boxes[1:], gateNow, ticks, lanes); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.Pool().Exec(ctx, `ANALYZE box_lane_usage`); err != nil {
		t.Fatal(err)
	}
	var plan, sort string
	if err := pg.inTenant(ctx, "op", func(tx pgx.Tx) error {
		if err := pg.shareEstimate(ctx, tx, "EXPLAIN (ANALYZE, FORMAT JSON) "+shareEstimateSQL, boxes, gateNow, func(w pgx.Rows) error { return w.Scan(&plan) }); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `SHOW enable_sort`).Scan(&sort)
	}); err != nil {
		t.Fatal(err)
	}
	var out []struct{ Plan map[string]any }
	if err := json.Unmarshal([]byte(plan), &out); err != nil || len(out) != 1 {
		t.Fatalf("plan: %v\n%s", err, plan)
	}
	// One probe row and one tick per box and part. The boxes tick at the same
	// instants here, so a planner that reads a tick by time alone reads them all.
	parts, _ := shareEstimateParts(gateNow)
	n := len(boxes) - 1
	least, most := float64(len(parts)*n*lanes), float64(len(parts)*n*(1+n*lanes))
	if got := planRows(out[0].Plan); got < least || got > most {
		t.Errorf("read %v rows of %d, want %v to %v:\n%s", got, n*ticks*lanes, least, most, plan)
	}
	if !strings.Contains(plan, "box_lane_usage_box_at") || sort != "on" {
		t.Errorf("index (box, at) not used, or enable_sort left %q:\n%s", sort, plan)
	}
}
