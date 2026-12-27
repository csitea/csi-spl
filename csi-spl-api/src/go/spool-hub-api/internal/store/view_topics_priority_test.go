package store

import (
	"context"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9668: the priority band filter (TopicQuery.PriorityBand) on Postgres.
// TestTopicPriorityBandWalkMatchesHeads: on a seeded tenant each band's
// pages are the whole list's rows of that band in its order (a set band on
// banded(), the default one on the walk and, the same rows, the head read),
// and the bands together are the channel's whole list. SPOOL_TEST_PERF=1 also times
// each band's first page and logs the walk's EXPLAIN ANALYZE (the brief's
// measurement, a channel with thousands of discussions).
func TestTopicPriorityBandWalkMatchesHeads(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	perf := os.Getenv("SPOOL_TEST_PERF") == "1"
	msgs, tasks, banded := 6000, 800, 64 // a quarter of the topics carry a band
	if perf {
		msgs, tasks, banded = 200000, 25000, 10 // 4%
	}
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn := newTenant(t, pg)
	seedTopics(t, pg, tn, msgs, tasks, now, 0.31)
	// Some of channel c0's topics get a band: 1, 2, 4, 5 and an explicit 3.
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
			SELECT $1, d.task_id, (ARRAY[1,2,3,4,5])[1 + (row_number() OVER (ORDER BY d.task_id))::int % 5], 'HUM-1', $2
			FROM (SELECT DISTINCT task_id FROM messages WHERE tenant_id = $1 AND channel = 'c0') d
			WHERE get_byte(uuid_send(d.task_id), 15) < $3`, tn, now, banded)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `ANALYZE topic_priorities`); err != nil {
		t.Fatal(err)
	}
	base := TopicQuery{Channel: "c0", Roots: true, NoIssues: true, Reader: "HUM-1", ReaderChannels: []string{"c0"}, Limit: 21, Now: now}
	all, err := pg.walkTopicRows(ctx, tn, TopicQuery{Channel: "c0", Roots: true, NoIssues: true, Reader: "HUM-1", ReaderChannels: []string{"c0"}, Limit: 1 << 20, Now: now})
	if err != nil {
		t.Fatal(err)
	}
	var seen []string
	for band := TopicPriorityMin; band <= TopicPriorityMax; band++ {
		q := base
		q.PriorityBand = band
		walk := bandAll(t, func(q TopicQuery) ([]TopicRow, error) { return pg.walkTopicRows(ctx, tn, q) }, q)
		var want []string // the oracle: the whole list's rows of this band, in its order
		for _, r := range all {
			if r.Priority == band {
				want = append(want, r.TaskID)
			}
		}
		if !slices.Equal(walk, want) {
			t.Fatalf("band %d: walk %d rows, want the %d of the whole list in its order", band, len(walk), len(want))
		}
		if !priorityDrives(q) { // the head read serves the default band only
			head := bandAll(t, func(q TopicQuery) ([]TopicRow, error) {
				r, _, err := pg.headTopics(ctx, tn, q, true)
				return r, err
			}, q)
			if !slices.Equal(walk, head) {
				t.Fatalf("band %d: walk %d rows, heads %d rows, differ", band, len(walk), len(head))
			}
		}
		seen = append(seen, walk...)
		t.Logf("band %d: %d topics", band, len(walk))
		if perf {
			heads := "not served"
			if !priorityDrives(q) {
				heads = timeN(20, func() error { _, _, err := pg.headTopics(ctx, tn, q, true); return err })
			}
			t.Logf("PERF band %d walk %s heads %s", band,
				timeN(20, func() error { _, err := pg.walkTopicRows(ctx, tn, q); return err }), heads)
			bandExplain(t, pg, tn, q)
		}
	}
	slices.Sort(seen)
	ids := make([]string, len(all))
	for i, r := range all {
		ids[i] = r.TaskID
	}
	slices.Sort(ids)
	if len(ids) < 100 || !slices.Equal(seen, ids) {
		t.Fatalf("the bands hold %d topics, the channel %d: want the same set", len(seen), len(ids))
	}
}

// bandAll pages q to its end with read, the task ids in order.
func bandAll(t *testing.T, read func(TopicQuery) ([]TopicRow, error), q TopicQuery) []string {
	t.Helper()
	var out []string
	for {
		rows, err := read(q)
		if err != nil {
			t.Fatal(err)
		}
		for i, r := range rows {
			if r.Priority != q.PriorityBand {
				t.Fatalf("band %d listed %s of priority %d", q.PriorityBand, r.TaskID, r.Priority)
			}
			if i < q.Limit-1 {
				out = append(out, r.TaskID)
			}
		}
		if len(rows) < q.Limit {
			return out
		}
		last := rows[q.Limit-2]
		q.BeforeAt, q.BeforeTask = last.LastAt, last.TaskID
	}
}

// bandExplain logs the walk's plan summary for q's first page.
func bandExplain(t *testing.T, pg *Postgres, tn string, q TopicQuery) {
	t.Helper()
	sql, args := viewTopicsSQL(tn, q)
	var lines []string
	err := pg.queryTenantNoJIT(context.Background(), tn, "EXPLAIN (ANALYZE, BUFFERS) "+sql, args, func(rows pgx.Rows) error {
		var l string
		if err := rows.Scan(&l); err != nil {
			return err
		}
		lines = append(lines, l)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	keep := []string{lines[0]}
	for _, l := range lines {
		if strings.Contains(l, "Execution Time") || strings.Contains(l, "Planning Time") || strings.Contains(l, "topic_priorities") {
			keep = append(keep, strings.TrimSpace(l))
		}
	}
	t.Logf("EXPLAIN band %d:\n  %s", q.PriorityBand, strings.Join(keep, "\n  "))
}
