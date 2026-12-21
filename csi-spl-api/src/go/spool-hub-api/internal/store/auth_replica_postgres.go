package store

import (
	"context"
	"crypto/ed25519"
	"errors"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Postgres side of rdb 0386, in the tenant scope.

// TrustAuthReplicaBox trusts a box (AuthReplica); the one-source index
// refuses a second live source (23505 -> ErrConflict).
func (s *Postgres) TrustAuthReplicaBox(ctx context.Context, tenant, box, role, by string, at time.Time) error {
	if !validAuthReplicaTrust(box, role, by) {
		return ErrAuthReplicaRow
	}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO auth_replica_boxes (tenant_id, box_id, role, trusted_by, trusted_at)
			VALUES ($1, $2, $3, $4, $5)
			ON CONFLICT (tenant_id, box_id) DO UPDATE SET role = EXCLUDED.role, trusted_by = EXCLUDED.trusted_by,
				trusted_at = EXCLUDED.trusted_at, revoked_by = NULL, revoked_at = NULL`,
			tenant, box, role, by, at.UTC())
		return err
	})
	var pe *pgconn.PgError
	if errors.As(err, &pe) && pe.Code == "23505" {
		return ErrConflict
	}
	return err
}

// RevokeAuthReplicaBox revokes a live trust (AuthReplica).
func (s *Postgres) RevokeAuthReplicaBox(ctx context.Context, tenant, box, by string, at time.Time) error {
	if !loginBoxRe.MatchString(box) || !loginActorRe.MatchString(by) {
		return ErrAuthReplicaRow
	}
	tag, err := s.execTenant(ctx, tenant, `UPDATE auth_replica_boxes SET revoked_by = $3, revoked_at = $4
		WHERE tenant_id = $1 AND box_id = $2 AND revoked_at IS NULL`, tenant, box, by, at.UTC())
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

// EnrollAuthReplicaBox records a trusted box's desk recipient (AuthReplica, rdb 0392).
func (s *Postgres) EnrollAuthReplicaBox(ctx context.Context, tenant, box, recipient string, pub ed25519.PublicKey) error {
	if !validAuthReplicaEnroll(box, recipient, pub) {
		return ErrAuthReplicaRow
	}
	tag, err := s.execTenant(ctx, tenant, `UPDATE auth_replica_boxes SET desk_recipient = $3, desk_pubkey = $4
		WHERE tenant_id = $1 AND box_id = $2 AND revoked_at IS NULL`, tenant, box, recipient, []byte(pub))
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

// authReplicaBoxCols are the columns of one AuthReplicaBox.
const authReplicaBoxCols = `box_id, role, trusted_by, trusted_at, coalesce(revoked_by, ''), revoked_at,
	coalesce(desk_recipient, ''), desk_pubkey`

// scanAuthReplicaBox reads authReplicaBoxCols.
func scanAuthReplicaBox(row pgx.Row) (AuthReplicaBox, error) {
	var b AuthReplicaBox
	var revoked *time.Time
	if err := row.Scan(&b.Box, &b.Role, &b.TrustedBy, &b.TrustedAt, &b.RevokedBy, &revoked,
		&b.DeskRecipient, (*[]byte)(&b.DeskPubKey)); err != nil {
		return b, err
	}
	b.TrustedAt = b.TrustedAt.UTC()
	if revoked != nil {
		b.RevokedAt = revoked.UTC()
	}
	return b, nil
}

// GetAuthReplicaBox is one trust (AuthReplica).
func (s *Postgres) GetAuthReplicaBox(ctx context.Context, tenant, box string) (AuthReplicaBox, error) {
	var out AuthReplicaBox
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		b, err := scanAuthReplicaBox(tx.QueryRow(ctx, `SELECT `+authReplicaBoxCols+`
			FROM auth_replica_boxes WHERE tenant_id = $1 AND box_id = $2`, tenant, box))
		out = b
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return AuthReplicaBox{}, ErrNotFound
	}
	return out, err
}

// ListAuthReplicaBoxes is every trust, by box (AuthReplica).
func (s *Postgres) ListAuthReplicaBoxes(ctx context.Context, tenant string) ([]AuthReplicaBox, error) {
	out := []AuthReplicaBox{}
	err := s.queryTenant(ctx, tenant, `SELECT `+authReplicaBoxCols+`
		FROM auth_replica_boxes WHERE tenant_id = $1 ORDER BY box_id`, []any{tenant}, func(rows pgx.Rows) error {
		b, err := scanAuthReplicaBox(rows)
		if err == nil {
			out = append(out, b)
		}
		return err
	})
	return out, err
}

// PutAuthReplicaBlob replaces a sealed copy when g passes (AuthReplica):
// the stored row is read FOR UPDATE, so a concurrent put waits and then
// checks against the copy this one stored. With no row yet any box with a
// sign-in may insert (SPL-8158), so the insert is ON CONFLICT DO NOTHING:
// a put that lost that race checks again against the row that won.
func (s *Postgres) PutAuthReplicaBlob(ctx context.Context, tenant string, b AuthReplicaBlob, g AuthReplicaGuard) (int64, error) {
	if !b.valid() {
		return 0, ErrAuthReplicaRow
	}
	b.Recipients = append([]string(nil), b.Recipients...)
	sort.Strings(b.Recipients)
	var gen int64
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		for try := 0; try < 2; try++ {
			c := b
			stored, err := pgPutAuthReplicaBlob(ctx, tx, tenant, &c, g)
			if err != nil || stored {
				gen = c.SigninGen
				return err
			}
		}
		return errors.New("auth replica: the copy row changed twice under the put")
	})
	return gen, err
}

// pgPutAuthReplicaBlob is one guarded write of b under tx; stored false =
// another put inserted the first row meanwhile (check again).
func pgPutAuthReplicaBlob(ctx context.Context, tx pgx.Tx, tenant string, b *AuthReplicaBlob, g AuthReplicaGuard) (bool, error) {
	var o AuthReplicaBlob
	var old *AuthReplicaBlob
	err := tx.QueryRow(ctx, `SELECT account_label, expires_at, published_by, signin_gen, signed_in_at FROM auth_replica_blobs
		WHERE tenant_id = $1 AND kind = $2 FOR UPDATE`, tenant, b.Kind).Scan(&o.AccountLabel, &o.ExpiresAt, &o.PublishedBy, &o.SigninGen, &o.SignedInAt)
	switch {
	case err == nil:
		old = &o
	case !errors.Is(err, pgx.ErrNoRows):
		return false, err
	}
	if err := g.Check(old, b); err != nil {
		return false, err
	}
	args := []any{tenant, b.Kind, b.Sealed, b.Recipients, b.AccountLabel, b.ExpiresAt.UTC(), b.PublishedBy, b.PublishedAt.UTC(),
		b.SigninGen, b.SignedInAt.UTC()}
	const cols = `(tenant_id, kind, sealed, recipients, account_label, expires_at, published_by, published_at, signin_gen, signed_in_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`
	if old == nil {
		tag, err := tx.Exec(ctx, `INSERT INTO auth_replica_blobs `+cols+` ON CONFLICT (tenant_id, kind) DO NOTHING`, args...)
		return err == nil && tag.RowsAffected() == 1, err
	}
	_, err = tx.Exec(ctx, `UPDATE auth_replica_blobs SET sealed = $3, recipients = $4, account_label = $5, expires_at = $6,
		published_by = $7, published_at = $8, signin_gen = $9, signed_in_at = $10 WHERE tenant_id = $1 AND kind = $2`, args...)
	return err == nil, err
}

// GetAuthReplicaBlob is a sealed copy (AuthReplica).
func (s *Postgres) GetAuthReplicaBlob(ctx context.Context, tenant, kind string) (AuthReplicaBlob, error) {
	b := AuthReplicaBlob{Kind: kind}
	err := s.queryRowTenant(ctx, tenant, `SELECT sealed, recipients, account_label, expires_at, published_by, published_at,
		signin_gen, signed_in_at FROM auth_replica_blobs WHERE tenant_id = $1 AND kind = $2`, []any{tenant, kind},
		&b.Sealed, &b.Recipients, &b.AccountLabel, &b.ExpiresAt, &b.PublishedBy, &b.PublishedAt, &b.SigninGen, &b.SignedInAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return AuthReplicaBlob{}, ErrNotFound
	}
	b.ExpiresAt, b.PublishedAt, b.SignedInAt = b.ExpiresAt.UTC(), b.PublishedAt.UTC(), b.SignedInAt.UTC()
	return b, err
}

// ListAuthReplicaKinds is the kinds of the stored copies (AuthReplica).
func (s *Postgres) ListAuthReplicaKinds(ctx context.Context, tenant string) ([]string, error) {
	out := []string{}
	err := s.queryTenant(ctx, tenant, `SELECT kind FROM auth_replica_blobs WHERE tenant_id = $1`,
		[]any{tenant}, func(rows pgx.Rows) error {
			var k string
			if err := rows.Scan(&k); err != nil {
				return err
			}
			out = append(out, k)
			return nil
		})
	SortAuthReplicaKinds(out)
	return out, err
}

// AddAuthReplicaAudit appends one audit row (AuthReplica).
func (s *Postgres) AddAuthReplicaAudit(ctx context.Context, tenant string, a AuthReplicaAudit) error {
	if !a.valid() {
		return ErrAuthReplicaRow
	}
	_, err := s.execTenant(ctx, tenant, `INSERT INTO auth_replica_audit
		(tenant_id, kind, box_id, op, actor, at, result, account_label)
		VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8, ''))`,
		tenant, a.Kind, a.Box, a.Op, a.Actor, a.At.UTC(), a.Result, a.AccountLabel)
	return err
}

// ListAuthReplicaAudit is the newest audit rows first (AuthReplica).
func (s *Postgres) ListAuthReplicaAudit(ctx context.Context, tenant string, limit int) ([]AuthReplicaAudit, error) {
	out := []AuthReplicaAudit{}
	err := s.queryTenant(ctx, tenant, `SELECT kind, box_id, op, actor, at, result, coalesce(account_label, '')
		FROM auth_replica_audit WHERE tenant_id = $1 ORDER BY at DESC, id DESC LIMIT $2`,
		[]any{tenant, authReplicaLimit(limit)}, func(rows pgx.Rows) error {
			var a AuthReplicaAudit
			if err := rows.Scan(&a.Kind, &a.Box, &a.Op, &a.Actor, &a.At, &a.Result, &a.AccountLabel); err != nil {
				return err
			}
			a.At = a.At.UTC()
			out = append(out, a)
			return nil
		})
	return out, err
}
