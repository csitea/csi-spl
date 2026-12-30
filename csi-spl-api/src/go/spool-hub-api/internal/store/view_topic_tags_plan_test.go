package store

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestViewTopicTagsReadsEachTopicOnce (SPL-8193): the tag list reads each
// tagged topic's lines once, however many tags the topic has, and no line of
// a topic without a tag. Counted from the plan, no clock.
// RED CONTROL: count per link (the LATERAL on ttl) -> each line is read 3 times.
func TestViewTopicTagsReadsEachTopicOnce(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn := newTenant(t, pg)
	seedTopics(t, pg, tn, 6000, 300, now, 0.37)
	var lines, all float64
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by)
			SELECT $1, gen_random_uuid(), 'tag' || g, 'HUM-1' FROM generate_series(1, 3) g`, tn); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by)
			SELECT $1, d.task_id, tt.tag_id, 'HUM-1' FROM (SELECT DISTINCT task_id FROM messages
				WHERE tenant_id = $1 AND channel IN ('c1', 'c2')) d JOIN topic_tags tt ON tt.tenant_id = $1`, tn); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE channel IN ('c1', 'c2')), count(*)
			FROM messages WHERE tenant_id = $1`, tn).Scan(&lines, &all)
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `VACUUM ANALYZE messages, topic_tags, topic_tag_links`); err != nil {
		t.Fatal(err)
	}
	q := TopicTagListQuery{Reader: "HUM-1", ReaderChannels: []string{"c1", "c2"}, Now: now}
	sql, args := viewTopicTagsSQL(tn, q)
	var read float64
	readPlan(t, pg, pgScopeTenant, tn, sql, args, func(p readPlanNode) {
		if p.Alias == "d" {
			read += (p.Rows + p.Removed) * p.Loops
		}
	})
	t.Logf("%.0f lines read, %.0f in the tagged topics, %.0f in the workspace", read, lines, all)
	// Actual Rows is a rounded mean per loop: allow one line a topic
	if topics := 300.0; lines == 0 || read < lines/2 || read > lines+topics {
		t.Errorf("read %.0f lines, want each of the %.0f once", read, lines)
	}
}
