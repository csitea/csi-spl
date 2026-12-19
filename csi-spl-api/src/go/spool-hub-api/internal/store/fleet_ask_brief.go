package store

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// A queued spawn request's brief (SPL-8520, rdb 0403): the enqueuing box
// puts the brief as a hub blob and names its sha256 on the ask (ask_op queue
// brief_sha). The placer moves between the fleet's boxes, so the blob is
// readable by ANY box of the tenant while an ask names it, not only by the
// ends of a message that carries it; and retention keeps it as long.

// AskBriefs is the optional store side of that door; both drivers have it.
type AskBriefs interface {
	// AskBriefHeld reports whether an ask of tenant (any fleet, any state
	// still stored: a closed ask is pruned AskClosedTTL after it closed)
	// names fileID as its brief.
	AskBriefHeld(ctx context.Context, tenant, fileID string) (bool, error)
}

var (
	_ AskBriefs = (*Memory)(nil)
	_ AskBriefs = (*Postgres)(nil)
)

// AskBriefHeld is the Memory driver's AskBriefs: any stored ask of tenant.
func (s *Memory) AskBriefHeld(_ context.Context, tenant, fileID string) (bool, error) {
	if fileID == "" {
		return false, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for k, a := range s.asks {
		if k[0] == tenant && a.BriefSHA == fileID {
			return true, nil
		}
	}
	return false, nil
}

// AskBriefHeld is the Postgres driver's AskBriefs: one EXISTS in the tenant
// scope over fleet_asks.brief_sha (rdb 0403, its partial index).
func (s *Postgres) AskBriefHeld(ctx context.Context, tenant, fileID string) (bool, error) {
	if fileID == "" {
		return false, nil
	}
	held := false
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM fleet_asks
			WHERE tenant_id = $1 AND brief_sha = $2)`, tenant, fileID).Scan(&held)
	})
	return held, err
}
