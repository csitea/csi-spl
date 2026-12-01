package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of rdb 0336, in the tenant scope.

// AddVendorLoginAudit appends one audit row (VendorLogins).
func (s *Postgres) AddVendorLoginAudit(ctx context.Context, tenant string, a VendorLoginAudit) error {
	if !a.valid() {
		return ErrVendorLoginRow
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_vendor_login_audit
			(tenant_id, kind, box_id, op, actor, at, result, account_label)
			VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8, ''))`,
			tenant, a.Kind, a.Box, a.Op, a.Actor, a.At.UTC(), a.Result, a.AccountLabel)
		return err
	})
}

// ListVendorLoginAudit is the newest audit rows first (VendorLogins).
func (s *Postgres) ListVendorLoginAudit(ctx context.Context, tenant string, limit int) ([]VendorLoginAudit, error) {
	if limit <= 0 || limit > VendorLoginAuditMax {
		limit = VendorLoginAuditMax
	}
	out := []VendorLoginAudit{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT kind, box_id, op, actor, at, result, coalesce(account_label, '')
			FROM workspace_vendor_login_audit WHERE tenant_id = $1 ORDER BY at DESC, id DESC LIMIT $2`, tenant, limit)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var a VendorLoginAudit
			if err := rows.Scan(&a.Kind, &a.Box, &a.Op, &a.Actor, &a.At, &a.Result, &a.AccountLabel); err != nil {
				return err
			}
			a.At = a.At.UTC()
			out = append(out, a)
		}
		return rows.Err()
	})
	return out, err
}

// PutVendorLoginLabel names one account label (VendorLogins).
func (s *Postgres) PutVendorLoginLabel(ctx context.Context, tenant, label, name, by string, at time.Time) error {
	if !ValidAccountLabel(label) || !ValidLabelName(name) || !loginActorRe.MatchString(by) {
		return ErrVendorLoginRow
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_vendor_login_labels (tenant_id, account_label, name, set_by, set_at)
			VALUES ($1, $2, $3, $4, $5)
			ON CONFLICT (tenant_id, account_label) DO UPDATE SET name = EXCLUDED.name, set_by = EXCLUDED.set_by, set_at = EXCLUDED.set_at`,
			tenant, label, name, by, at.UTC())
		return err
	})
}

// ListVendorLoginLabels is label -> name (VendorLogins).
func (s *Postgres) ListVendorLoginLabels(ctx context.Context, tenant string) (map[string]string, error) {
	out := map[string]string{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT account_label, name FROM workspace_vendor_login_labels WHERE tenant_id = $1`, tenant)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var l, n string
			if err := rows.Scan(&l, &n); err != nil {
				return err
			}
			out[l] = n
		}
		return rows.Err()
	})
	return out, err
}

// PutVendorLoginPending sets (kind, box)'s waiting op (VendorLogins).
func (s *Postgres) PutVendorLoginPending(ctx context.Context, tenant string, p VendorLoginPending) error {
	if !p.valid() {
		return ErrVendorLoginRow
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_vendor_login_pending (tenant_id, kind, box_id, op, actor, at)
			VALUES ($1, $2, $3, $4, $5, $6)
			ON CONFLICT (tenant_id, kind, box_id) DO UPDATE SET op = EXCLUDED.op, actor = EXCLUDED.actor, at = EXCLUDED.at`,
			tenant, p.Kind, p.Box, p.Op, p.Actor, p.At.UTC())
		return err
	})
}

// ListVendorLoginPending is a box's waiting ops (VendorLogins).
func (s *Postgres) ListVendorLoginPending(ctx context.Context, tenant, box string) ([]VendorLoginPending, error) {
	out := []VendorLoginPending{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT kind, box_id, op, actor, at FROM workspace_vendor_login_pending
			WHERE tenant_id = $1 AND ($2 = '' OR box_id = $2) ORDER BY box_id, kind`, tenant, box)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var p VendorLoginPending
			if err := rows.Scan(&p.Kind, &p.Box, &p.Op, &p.Actor, &p.At); err != nil {
				return err
			}
			p.At = p.At.UTC()
			out = append(out, p)
		}
		return rows.Err()
	})
	return out, err
}

// DeleteVendorLoginPending drops (kind, box)'s waiting op put at at (VendorLogins).
func (s *Postgres) DeleteVendorLoginPending(ctx context.Context, tenant, kind, box string, at time.Time) error {
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `DELETE FROM workspace_vendor_login_pending WHERE tenant_id = $1 AND kind = $2 AND box_id = $3 AND at = $4`,
			tenant, kind, box, time.UnixMicro(at.UnixMicro()).UTC())
		return err
	})
}
