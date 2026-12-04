package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// The review policy (spec 115 section 13, rdb 0352, SPL-7253): the part of
// Workspace settings -> Vendor split -> Code reviews that is not a share row
// (the shares and the backup are the code_review row of
// tenant_agent_split_kind, SplitReviewKind).
//
//   - SameVendorFallback: the code_review backup may review an author of its
//     own vendor when no other vendor of the row can take the review (owner
//     HUM-10 msg 01c4012c). Off by default: today's rule, cross-vendor only
//     (owner msg 10ce89de, poll 0ad69890 answer T).
//   - ExceptionHours: how long an owner's per-row same-vendor exception (a
//     `Same-vendor: <owner msg id>` brief line, spec 115 section 13.4) holds
//     after that message, 1..168, default 24.
//
// An unset workspace reads DefaultReviewPolicy with Set false. The checks
// that act on it (placer, enqueue, review GO, review line check) are rows
// R2 and R3 of the spec 115 section 13 plan; this store only keeps it.
type ReviewPolicy struct {
	SameVendorFallback bool
	ExceptionHours     int
	Set                bool
	UpdatedBy          string
	UpdatedAt          time.Time
}

// ReviewPolicyMaxHours caps an owner's same-vendor exception at a week.
const ReviewPolicyMaxHours = 168

// DefaultReviewPolicy is today's rule: no same-vendor fallback, 24 h.
func DefaultReviewPolicy() ReviewPolicy { return ReviewPolicy{ExceptionHours: 24} }

// ErrBadReviewPolicy: a policy outside the rules; the wrapped text names it.
var ErrBadReviewPolicy = errors.New("store: bad review policy")

// CheckReviewPolicy applies rdb 0352's CHECK.
func CheckReviewPolicy(p ReviewPolicy) error {
	if p.ExceptionHours < 1 || p.ExceptionHours > ReviewPolicyMaxHours {
		return fmt.Errorf("%w: exception_hours is %d, want 1..%d", ErrBadReviewPolicy, p.ExceptionHours, ReviewPolicyMaxHours)
	}
	return nil
}

// ReviewPolicies is implemented by Memory and Postgres.
type ReviewPolicies interface {
	// ReviewPolicy is the workspace's policy, or DefaultReviewPolicy (Set
	// false). ErrNotFound: no tenant (Memory; Postgres reads an unknown
	// tenant as the default).
	ReviewPolicy(ctx context.Context, tenant string) (ReviewPolicy, error)
	// SetReviewPolicy writes p whole (UpdatedBy is the writer);
	// ErrBadReviewPolicy names a broken rule and nothing is written.
	SetReviewPolicy(ctx context.Context, tenant string, p ReviewPolicy, now time.Time) error
	// ResetReviewPolicy drops the workspace's policy: it reads the default.
	ResetReviewPolicy(ctx context.Context, tenant string) error
}

var (
	_ ReviewPolicies = (*Memory)(nil)
	_ ReviewPolicies = (*Postgres)(nil)
)

// ---- Memory -----------------------------------------------------------------

// ReviewPolicy reads the workspace's review policy from the in-memory store; unset reads DefaultReviewPolicy.
func (s *Memory) ReviewPolicy(_ context.Context, tenant string) (ReviewPolicy, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return ReviewPolicy{}, ErrNotFound
	}
	if p, ok := s.reviewPolicy[tenant]; ok {
		return p, nil
	}
	return DefaultReviewPolicy(), nil
}

// SetReviewPolicy checks and stores the workspace's review policy in the in-memory store.
func (s *Memory) SetReviewPolicy(_ context.Context, tenant string, p ReviewPolicy, now time.Time) error {
	if err := CheckReviewPolicy(p); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return ErrNotFound
	}
	if s.reviewPolicy == nil {
		s.reviewPolicy = map[string]ReviewPolicy{}
	}
	p.Set, p.UpdatedAt = true, now.UTC()
	s.reviewPolicy[tenant] = p
	return nil
}

// ResetReviewPolicy drops the workspace's review policy from the in-memory store: it reads the default again.
func (s *Memory) ResetReviewPolicy(_ context.Context, tenant string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return ErrNotFound
	}
	delete(s.reviewPolicy, tenant)
	return nil
}

// ---- Postgres ---------------------------------------------------------------

// ReviewPolicy reads the workspace's review policy from Postgres, inside the workspace scope; unset reads DefaultReviewPolicy.
func (s *Postgres) ReviewPolicy(ctx context.Context, tenant string) (ReviewPolicy, error) {
	p := DefaultReviewPolicy()
	err := s.queryTenant(ctx, tenant, `SELECT same_vendor_fallback, exception_hours, updated_by, updated_at
		FROM tenant_review_policy WHERE tenant_id = $1`, []any{tenant}, func(rows pgx.Rows) error {
		var h int16
		if err := rows.Scan(&p.SameVendorFallback, &h, &p.UpdatedBy, &p.UpdatedAt); err != nil {
			return err
		}
		p.ExceptionHours, p.Set, p.UpdatedAt = int(h), true, p.UpdatedAt.UTC()
		return nil
	})
	if err != nil {
		return ReviewPolicy{}, err
	}
	return p, nil
}

// SetReviewPolicy checks and stores the workspace's review policy in Postgres, inside the workspace scope.
func (s *Postgres) SetReviewPolicy(ctx context.Context, tenant string, p ReviewPolicy, now time.Time) error {
	if err := CheckReviewPolicy(p); err != nil {
		return err
	}
	_, err := s.execTenant(ctx, tenant, `INSERT INTO tenant_review_policy
		(tenant_id, same_vendor_fallback, exception_hours, updated_by, updated_at)
		VALUES ($1, $2, $3, $4, $5)
		ON CONFLICT (tenant_id) DO UPDATE SET same_vendor_fallback = EXCLUDED.same_vendor_fallback,
			exception_hours = EXCLUDED.exception_hours, updated_by = EXCLUDED.updated_by, updated_at = EXCLUDED.updated_at`,
		tenant, p.SameVendorFallback, p.ExceptionHours, p.UpdatedBy, now.UTC())
	var pe *pgconn.PgError
	switch {
	case errors.As(err, &pe) && pe.Code == "23503": // tenant_id REFERENCES tenants
		return ErrNotFound
	case errors.As(err, &pe) && pe.Code == "23514":
		return fmt.Errorf("%w: %s", ErrBadReviewPolicy, pe.Message)
	}
	return err
}

// ResetReviewPolicy drops the workspace's review policy from Postgres, inside the workspace scope: it reads the default again.
func (s *Postgres) ResetReviewPolicy(ctx context.Context, tenant string) error {
	_, err := s.execTenant(ctx, tenant, `DELETE FROM tenant_review_policy WHERE tenant_id = $1`, tenant)
	return err
}
