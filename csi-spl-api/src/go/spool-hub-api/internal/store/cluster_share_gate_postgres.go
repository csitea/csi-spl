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

const (
	// sharePoolSQL is the pool of spec 199 2.1: $1 the operator workspace, $2
	// to $3 the age a sample may have.
	sharePoolSQL = `SELECT DISTINCT ON (b.box) b.box, b.cpus, b.cpu_pct, b.load1, b.mem_total_kb, b.mem_avail_kb, b.swap_used_kb
		FROM box_stats b WHERE b.tenant_id = $1 AND b.at BETWEEN $2 AND $3
			AND (EXISTS (SELECT 1 FROM fleet_desk_boxes f WHERE f.box_id = b.box)
				OR EXISTS (SELECT 1 FROM pins p WHERE p.tenant_id = $1 AND p.box_id = b.box AND p.revoked_at IS NULL))
			AND NOT EXISTS (SELECT 1 FROM pins p WHERE p.box_id = b.box AND p.revoked_at IS NULL AND p.box_mode = 'dedicated')
		ORDER BY b.box, b.at DESC, b.id DESC`
	shareLanesSQL = `SELECT agent_box, agent_id, COALESCE(work_tenant, ''), scope, state, updated_at
		FROM fleet_lanes WHERE tenant_id = $1 AND fleet = $2 AND state <> 'done'`
	// shareSeatsSQL: the operator's own seat last, so an agent another
	// workspace seats too is that workspace's.
	shareSeatsSQL = `SELECT r.box_id, r.agent_id, r.tenant_id, COALESCE(a.seated_at, 'epoch')
		FROM roster r JOIN boxes b USING (tenant_id, box_id) JOIN pins p USING (tenant_id, box_id) JOIN tenants t USING (tenant_id)
			LEFT JOIN agent_seats a USING (tenant_id, box_id, agent_id)
		WHERE r.box_id = ANY($1) AND b.last_hello_at >= $2 AND p.revoked_at IS NULL AND t.archived_at IS NULL
		ORDER BY r.tenant_id = $3, r.tenant_id COLLATE "C"`
)

// clusterShareMeasure reads and measures inside the caller's transaction, each
// read in the operator scope and tx's own scope back after it (spec 199 3.2).
func (s *Postgres) clusterShareMeasure(ctx context.Context, tx pgx.Tx, op string, k ClusterShareKnobs, now time.Time) (ClusterShareMeasure, error) {
	if !s.hasClusterShare(ctx, tx) {
		return ClusterShareMeasure{}, nil
	}
	now = now.UTC().Truncate(time.Microsecond)
	since, r := now.Add(-k.SampleMaxAge), k.reads()
	boxes := []string{}
	if err := s.asOperatorInTx(ctx, tx, sharePoolSQL, []any{op, since, now}, func(w pgx.Rows) error {
		var b BoxStat
		err := w.Scan(&b.Box, &b.CPUs, &b.CPUPct, &b.Load1, &b.MemTotalKB, &b.MemAvailKB, &b.SwapUsedKB)
		r.addBox(b)
		boxes = append(boxes, b.Box)
		return err
	}); err != nil {
		return ClusterShareMeasure{}, err
	}
	for _, q := range []struct {
		sql  string
		args []any
		each func(pgx.Rows) error
	}{
		{latestLaneUsageSQL, []any{since, now}, scanLaneUsage(&r.usage)},
		{shareLanesSQL, []any{op, shareFleet}, func(w pgx.Rows) error {
			var l FleetLane
			err := w.Scan(&l.AgentBox, &l.AgentID, &l.WorkTenant, &l.Scope, &l.State, &l.UpdatedAt)
			r.addLane(l)
			return err
		}},
		{shareSeatsSQL, []any{boxes, now.Add(-CapPresenceTTL), op}, func(w pgx.Rows) error {
			var l shareLane
			err := w.Scan(&l.Box, &l.AgentID, &l.Tenant, &l.Since)
			r.lanes = append(r.lanes, l)
			return err
		}},
	} {
		if err := s.asOperatorInTx(ctx, tx, q.sql, q.args, q.each); err != nil {
			return ClusterShareMeasure{}, err
		}
	}
	return r.measure(op, now)
}
