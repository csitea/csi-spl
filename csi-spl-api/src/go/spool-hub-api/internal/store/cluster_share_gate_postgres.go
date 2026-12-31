package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// hasClusterShare is the catalogue probe for rdb 0450, as hasAgentCaps.
func (s *Postgres) hasClusterShare(ctx context.Context, q catalogQuerier) bool {
	return s.share.present(ctx, func(ctx context.Context) (ok bool, err error) {
		err = q.QueryRow(ctx, `SELECT to_regclass('cluster_share_waiting') IS NOT NULL`).Scan(&ok)
		return ok, err
	}, s.now())
}

// sharePoolSQL is the pool of spec 199 2.1: $1 the operator workspace, $2
// to $3 the age a sample may have.
const sharePoolSQL = `SELECT DISTINCT ON (b.box) b.box, b.cpus, b.cpu_pct, b.load1, b.mem_total_kb, b.mem_avail_kb, b.swap_used_kb
		FROM box_stats b WHERE b.tenant_id = $1 AND b.at BETWEEN $2 AND $3
			AND (EXISTS (SELECT 1 FROM fleet_desk_boxes f WHERE f.box_id = b.box)
				OR EXISTS (SELECT 1 FROM pins p WHERE p.tenant_id = $1 AND p.box_id = b.box AND p.revoked_at IS NULL))
			AND NOT EXISTS (SELECT 1 FROM pins p WHERE p.box_id = b.box AND p.revoked_at IS NULL AND p.box_mode = 'dedicated')
		ORDER BY b.box, b.at DESC, b.id DESC`

// clusterShareMeasure reads and measures inside the caller's transaction, each
// read in the operator scope and tx's own scope back after it (spec 199 3.2).
func (s *Postgres) clusterShareMeasure(ctx context.Context, tx pgx.Tx, op string, k ClusterShareKnobs, now time.Time) (ClusterShareMeasure, error) {
	if !s.hasClusterShare(ctx, tx) {
		return ClusterShareMeasure{}, nil
	}
	now = now.UTC().Truncate(time.Microsecond)
	since, r := now.Add(-k.SampleMaxAge), clusterShareReads{}
	if err := s.asOperatorInTx(ctx, tx, sharePoolSQL, []any{op, since, now}, func(w pgx.Rows) error {
		var b BoxStat
		err := w.Scan(&b.Box, &b.CPUs, &b.CPUPct, &b.Load1, &b.MemTotalKB, &b.MemAvailKB, &b.SwapUsedKB)
		r.addBox(b)
		return err
	}); err != nil {
		return ClusterShareMeasure{}, err
	}
	if err := s.asOperatorInTx(ctx, tx, latestLaneUsageSQL, []any{since, now}, scanLaneUsage(&r.usage)); err != nil {
		return ClusterShareMeasure{}, err
	}
	return r.measure(op, now)
}
