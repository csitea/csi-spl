package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of box_lane_usage.go. Every statement runs as the operator,
// the one scope the policy of rdb 0450 lets in.

// PutBoxLaneUsage implements BoxLaneUsageStore. The lock is per box: two
// sends of one tick at once would each delete nothing and both insert.
func (s *Postgres) PutBoxLaneUsage(ctx context.Context, box, writerBox string, at time.Time, lanes []BoxLaneUsage) error {
	rows, err := boxLaneTick(box, writerBox, at, lanes)
	if err != nil {
		return err
	}
	at = at.Truncate(time.Microsecond) // the at of rows
	return s.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('box_lane_usage:' || $1::text))`, box); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM box_lane_usage WHERE box = $1 AND at = $2`, box, at); err != nil {
			return err
		}
		b := &pgx.Batch{}
		for _, l := range rows {
			b.Queue(`INSERT INTO box_lane_usage (box, writer_box, at, agent_id, work_tenant, cpu_cores, rss_kb, swap_kb)
				VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
				box, writerBox, l.At, l.AgentID, nullStr(l.WorkTenant), l.CPUCores, l.RSSKB, l.SwapKB)
		}
		return tx.SendBatch(ctx, b).Close()
	})
}

// latestLaneUsageSQL is each box's newest tick from $1 to $2.
const latestLaneUsageSQL = `SELECT u.box, u.at, u.agent_id, coalesce(u.work_tenant, ''), u.cpu_cores, u.rss_kb, u.swap_kb
	FROM (SELECT box, max(at) AS at FROM box_lane_usage WHERE at BETWEEN $1 AND $2 GROUP BY box) n
	JOIN box_lane_usage u ON u.box = n.box AND u.at = n.at
	ORDER BY u.box COLLATE "C", u.agent_id COLLATE "C"`

func scanLaneUsage(out *[]BoxLaneUsage) func(pgx.Rows) error {
	return func(r pgx.Rows) error {
		var l BoxLaneUsage
		err := r.Scan(&l.Box, &l.At, &l.AgentID, &l.WorkTenant, &l.CPUCores, &l.RSSKB, &l.SwapKB)
		l.At = l.At.UTC()
		*out = append(*out, l)
		return err
	}
}

// LatestBoxLaneUsage implements BoxLaneUsageStore.
func (s *Postgres) LatestBoxLaneUsage(ctx context.Context, since, now time.Time) ([]BoxLaneUsage, error) {
	var out []BoxLaneUsage
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		return eachRow(ctx, tx, latestLaneUsageSQL, []any{since, now}, scanLaneUsage(&out))
	})
	return out, err
}

// PruneBoxLaneUsage implements BoxLaneUsageStore.
func (s *Postgres) PruneBoxLaneUsage(ctx context.Context, before time.Time) (int, error) {
	n := 0
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM box_lane_usage WHERE at < $1`, before)
		n = int(tag.RowsAffected())
		return err
	})
	return n, err
}
