package store

import (
	"context"
	"errors"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// hasClusterShare is the catalogue probe for rdb 0450, as hasAgentCaps.
func (s *Postgres) hasClusterShare(ctx context.Context, q catalogQuerier) bool {
	return s.share.present(ctx, func(ctx context.Context) (ok bool, err error) {
		err = q.QueryRow(ctx, `SELECT to_regclass('cluster_share_waiting') IS NOT NULL`).Scan(&ok)
		return ok, err
	}, s.now())
}

// shareGateLockWait bounds the wait for the gate's lock (and for any other lock
// its reads meet). Measured on Postgres 16, 10 boxes of 40 lanes and 3 days of
// ticks: a seat takes 33 ms with the gate, 5 ms without, and the slowest of 20
// callers at once waited 0.6 s.
const shareGateLockWait = 2 * time.Second

// clusterShareGate runs inside SetRoster's transaction after vendorCapGate and
// before the replace (spec 199 3.2), in a savepoint: when it cannot read, the
// rollback undoes its settings and its lock, one line is logged and the agents
// are admitted. The savepoint is named here and not pgx's own, which cannot be
// rolled back after its release failed.
func (s *Postgres) clusterShareGate(ctx context.Context, tx pgx.Tx, tenant, box string, agents []string, now time.Time) error {
	if s.shareGate == nil || len(agents) == 0 {
		return nil
	}
	if _, err := tx.Exec(ctx, `SAVEPOINT cluster_share_gate`); err != nil {
		return err
	}
	err := s.clusterShareAsk(ctx, tx, tenant, box, agents, now)
	if err == nil {
		_, err = tx.Exec(ctx, `RELEASE SAVEPOINT cluster_share_gate`)
	}
	if !shareGateFailed(ctx, err) {
		return err
	}
	if _, rerr := tx.Exec(ctx, `ROLLBACK TO SAVEPOINT cluster_share_gate`); rerr != nil {
		return errors.Join(err, rerr)
	}
	logShareGateFailed(tenant, box, err)
	return nil
}

// clusterShareAsk is the gate's work. Its lock comes BEFORE the measure is read
// and lasts to the commit, so the next caller sees this one's seats. The
// tenants row lock of botSeatGate is not enough: the workspaces of group G share
// one limit, and each has its own row.
func (s *Postgres) clusterShareAsk(ctx context.Context, tx pgx.Tx, tenant, box string, agents []string, now time.Time) error {
	if !s.hasClusterShare(ctx, tx) {
		return nil
	}
	var had []string
	var dedicated bool
	var wait string
	if err := tx.QueryRow(ctx, shareAskerSQL, tenant, box).Scan(&had, &dedicated, &wait); err != nil {
		return err
	}
	if len(newShareAgents(had, agents)) == 0 {
		return nil
	}
	const setWait = `SELECT set_config('lock_timeout', $1, true)`
	if _, err := tx.Exec(ctx, setWait, strconv.FormatInt(shareGateLockWait.Milliseconds(), 10)); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('cluster_share_gate'))`); err != nil {
		return err
	}
	m, err := s.clusterShareMeasure(ctx, tx, s.shareGate.op, s.shareGate.knobs, now)
	if err != nil {
		return err
	}
	note, err := m.judge(tenant, box, dedicated, had, agents)
	logShareNote(note)
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, setWait, wait)
	return err
}

const (
	// shareAskerSQL: the box's roster before the replace, whether the asker's
	// OWN pin of it is dedicated, and the lock_timeout to put back. Read in the
	// asker's scope.
	shareAskerSQL = `SELECT ARRAY(SELECT agent_id FROM roster WHERE tenant_id = $1 AND box_id = $2),
		EXISTS (SELECT 1 FROM pins WHERE tenant_id = $1 AND box_id = $2 AND revoked_at IS NULL AND box_mode = 'dedicated'),
		current_setting('lock_timeout')`
	// sharePoolSQL is the pool of spec 199 2.1: $1 the operator workspace, $2
	// to $3 the age a sample may have. A box id is a workspace's own, so another
	// workspace's dedicated pin does not take out a box the operator lists.
	sharePoolSQL = `SELECT DISTINCT ON (b.box) b.box, b.cpus, b.cpu_pct, b.load1, b.mem_total_kb, b.mem_avail_kb, b.swap_used_kb
		FROM box_stats b WHERE b.tenant_id = $1 AND b.at BETWEEN $2 AND $3
			AND (EXISTS (SELECT 1 FROM fleet_desk_boxes f WHERE f.box_id = b.box)
				OR EXISTS (SELECT 1 FROM pins p WHERE p.tenant_id = $1 AND p.box_id = b.box AND p.revoked_at IS NULL))
			AND NOT EXISTS (SELECT 1 FROM pins p WHERE p.box_id = b.box AND p.revoked_at IS NULL AND p.box_mode = 'dedicated'
				AND (p.tenant_id = $1 OR NOT EXISTS (SELECT 1 FROM fleet_desk_boxes f WHERE f.box_id = b.box)))
		ORDER BY b.box, b.at DESC, b.id DESC`
	shareLanesSQL = `SELECT agent_box, agent_id, COALESCE(work_tenant, ''), scope, state, updated_at
		FROM fleet_lanes WHERE tenant_id = $1 AND fleet = $2 AND state <> 'done'`
	// shareSeatsSQL: the operator's own seat last, so an agent another
	// workspace seats too is that workspace's. A dedicated pin's seat is on
	// another machine that carries the name (as in SeatsOfBox).
	shareSeatsSQL = `SELECT r.box_id, r.agent_id, r.tenant_id, COALESCE(a.seated_at, 'epoch')
		FROM roster r JOIN boxes b USING (tenant_id, box_id) JOIN pins p USING (tenant_id, box_id) JOIN tenants t USING (tenant_id)
			LEFT JOIN agent_seats a USING (tenant_id, box_id, agent_id)
		WHERE r.box_id = ANY($1) AND b.last_hello_at >= $2 AND p.revoked_at IS NULL AND p.box_mode IS DISTINCT FROM 'dedicated' AND t.archived_at IS NULL
		ORDER BY r.tenant_id = $3, r.tenant_id COLLATE "C"`
	// shareEstimateSQL: $1 the pool, $2 and $3 shareEstimateParts, $4 the role
	// seats. ANY(ARRAY[..]) and not =, so that only the index on (box, at)
	// gives the order asked for; see shareEstimate.
	shareEstimateSQL = `SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY u.cpu_cores),
			percentile_cont(0.5) WITHIN GROUP (ORDER BY u.rss_kb + u.swap_kb)
		FROM unnest($1::text[]) b(box) CROSS JOIN unnest($2::timestamptz[], $3::timestamptz[]) h(lo, hi)
			CROSS JOIN LATERAL (SELECT l.at FROM box_lane_usage l WHERE l.box = ANY(ARRAY[b.box]) AND l.at >= h.lo AND l.at < h.hi
				AND split_part(l.agent_id, '@', 1) <> ALL($4::text[]) ORDER BY l.box, l.at DESC LIMIT 1) n
			JOIN box_lane_usage u ON u.box = b.box AND u.at = n.at AND split_part(u.agent_id, '@', 1) <> ALL($4::text[])
		HAVING count(*) > 0`
	shareWaitingSQL = `SELECT tenant_id, stalled_until FROM cluster_share_waiting
		WHERE published_at >= $1 ORDER BY tenant_id COLLATE "C"`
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
	var shares []ClusterShare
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
		{clusterShareSQL, nil, scanClusterShares(&shares)},
		{shareWaitingSQL, []any{now.Add(-k.WaitingMaxAge)}, func(w pgx.Rows) error {
			var v ClusterShareWaiting
			var stalled *time.Time
			err := w.Scan(&v.WorkspaceID, &stalled)
			if stalled != nil {
				v.StalledUntil = stalled.UTC()
			}
			r.waiting = append(r.waiting, v)
			return err
		}},
	} {
		if err := s.asOperatorInTx(ctx, tx, q.sql, q.args, q.each); err != nil {
			return ClusterShareMeasure{}, err
		}
	}
	if err := s.shareEstimate(ctx, tx, shareEstimateSQL, boxes, now, func(w pgx.Rows) error { return w.Scan(&r.estCores, &r.estKB) }); err != nil {
		return ClusterShareMeasure{}, err
	}
	r.addSchedules(shares)
	return r.measure(op, now)
}

// shareEstimate runs shareEstimateSQL with sorting off: the planner cannot
// estimate the row security test, expects one row, and else sorts every tick of
// a part to find its newest. The savepoint's rollback puts the setting back.
func (s *Postgres) shareEstimate(ctx context.Context, tx pgx.Tx, sql string, boxes []string, now time.Time, each func(pgx.Rows) error) error {
	sub, err := tx.Begin(ctx)
	if err != nil {
		return err
	}
	defer sub.Rollback(ctx) //nolint:errcheck
	if _, err := sub.Exec(ctx, `SET LOCAL enable_sort = off`); err != nil {
		return err
	}
	lo, hi := shareEstimateParts(now)
	if err := s.asOperatorInTx(ctx, sub, sql, []any{boxes, lo, hi, agentid.RoleSeatIDs()}, each); err != nil {
		return err
	}
	return sub.Rollback(ctx)
}
