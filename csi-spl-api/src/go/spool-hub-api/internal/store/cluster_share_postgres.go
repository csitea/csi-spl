package store

import (
	"context"
	"encoding/json"
	"errors"
	"sync/atomic"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of cluster_share.go (spec 199 row B1a, rdb 0450). Reads of
// one workspace run in its scope (rdb 0450's tenant_scope is FOR SELECT);
// the list and the writes run as the operator, the one scope that sees every
// schedule the overcommit check must sum.

const (
	clusterShareSQL = `SELECT tenant_id, timezone, default_min_pct, default_max_pct, windows, enabled, updated_at, updated_by
		FROM workspace_cluster_shares`
	// clusterShareLockSQL serialises every share write (spec 199 4.4 step 1).
	clusterShareLockSQL = `SELECT pg_advisory_xact_lock(hashtext('cluster_share_schedule'))`
)

// clusterShareSwept, when set (tests only), runs inside a write's
// transaction after the check passed and before the write.
var clusterShareSwept atomic.Pointer[func(tenant string)]

func scanClusterShares(out *[]ClusterShare) func(pgx.Rows) error {
	return func(r pgx.Rows) error {
		var c ClusterShare
		if err := r.Scan(&c.WorkspaceID, &c.Timezone, &c.DefaultMinPct, &c.DefaultMaxPct,
			&c.Windows, &c.Enabled, &c.UpdatedAt, &c.UpdatedBy); err != nil {
			return err
		}
		c.UpdatedAt = c.UpdatedAt.UTC()
		*out = append(*out, c)
		return nil
	}
}

// ClusterShare implements ClusterShareStore.
func (s *Postgres) ClusterShare(ctx context.Context, tenant string) (ClusterShare, error) {
	var out []ClusterShare
	if err := s.queryTenant(ctx, tenant, clusterShareSQL+` WHERE tenant_id = $1`, []any{tenant}, scanClusterShares(&out)); err != nil {
		return ClusterShare{}, err
	}
	if len(out) == 0 {
		return ClusterShare{}, ErrNotFound
	}
	return out[0], nil
}

// ClusterShares implements ClusterShareStore.
func (s *Postgres) ClusterShares(ctx context.Context) ([]ClusterShare, error) {
	var out []ClusterShare
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		return eachRow(ctx, tx, clusterShareSQL+` ORDER BY tenant_id`, nil, scanClusterShares(&out))
	})
	return out, err
}

// lockedClusterShares takes the write lock, then reads every schedule.
func lockedClusterShares(ctx context.Context, tx pgx.Tx) ([]ClusterShare, error) {
	if _, err := tx.Exec(ctx, clusterShareLockSQL); err != nil {
		return nil, err
	}
	var out []ClusterShare
	return out, eachRow(ctx, tx, clusterShareSQL+` ORDER BY tenant_id`, nil, scanClusterShares(&out))
}

// SetClusterShare implements ClusterShareStore: the lock, the sweep with next
// in place, the write and its audit row are one transaction.
func (s *Postgres) SetClusterShare(ctx context.Context, next ClusterShareSchedule, by ClusterShareActor, now time.Time) (ClusterShare, error) {
	if err := checkClusterShare(&next); err != nil {
		return ClusterShare{}, err
	}
	now = now.UTC()
	windows, err := json.Marshal(next.Windows)
	if err != nil {
		return ClusterShare{}, err
	}
	out := ClusterShare{ClusterShareSchedule: next, UpdatedAt: now, UpdatedBy: by.Hum}
	err = s.asOperator(ctx, func(tx pgx.Tx) error {
		stored, err := lockedClusterShares(ctx, tx)
		if err != nil {
			return err
		}
		var ok bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM tenants WHERE tenant_id = $1)`, next.WorkspaceID).Scan(&ok); err != nil || !ok {
			return errors.Join(err, ErrNotFound)
		}
		if err := clusterShareRefusal(stored, next, now); err != nil {
			return err
		}
		if hook := clusterShareSwept.Load(); hook != nil {
			(*hook)(next.WorkspaceID)
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_cluster_shares
			(tenant_id, timezone, default_min_pct, default_max_pct, windows, enabled, created_at, updated_at, updated_by)
			VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7, $7, $8)
			ON CONFLICT (tenant_id) DO UPDATE SET timezone = EXCLUDED.timezone,
				default_min_pct = EXCLUDED.default_min_pct, default_max_pct = EXCLUDED.default_max_pct,
				windows = EXCLUDED.windows, enabled = EXCLUDED.enabled,
				updated_at = EXCLUDED.updated_at, updated_by = EXCLUDED.updated_by`,
			next.WorkspaceID, next.Timezone, next.DefaultMinPct, next.DefaultMaxPct, string(windows),
			next.Enabled, now, by.Hum); err != nil {
			return mapFK(err)
		}
		return insertOperatorAudit(ctx, tx, clusterShareAudit(next.WorkspaceID, findClusterShare(stored, next.WorkspaceID), &next, by, now))
	})
	if err != nil {
		return ClusterShare{}, err
	}
	return out, nil
}

// DeleteClusterShare implements ClusterShareStore.
func (s *Postgres) DeleteClusterShare(ctx context.Context, tenant string, by ClusterShareActor, now time.Time) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	return s.asOperator(ctx, func(tx pgx.Tx) error {
		stored, err := lockedClusterShares(ctx, tx)
		if err != nil {
			return err
		}
		prev := findClusterShare(stored, tenant)
		if prev == nil {
			return ErrNotFound
		}
		if _, err := tx.Exec(ctx, `DELETE FROM workspace_cluster_shares WHERE tenant_id = $1`, tenant); err != nil {
			return err
		}
		return insertOperatorAudit(ctx, tx, clusterShareAudit(tenant, prev, nil, by, now.UTC()))
	})
}

// insertOperatorAudit appends a on the operator transaction tx.
func insertOperatorAudit(ctx context.Context, tx pgx.Tx, a OperatorAudit) error {
	detail, err := json.Marshal(a.Detail)
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `INSERT INTO operator_audit (at, tenant_id, actor_tenant, actor_hum, action, detail)
		VALUES ($1, $2, $3, $4, $5, $6::jsonb)`, a.At, a.TenantID, a.ActorTenant, a.ActorHum, a.Action, string(detail))
	return err
}
