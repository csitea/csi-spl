package store

import (
	"cmp"
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// BoxSeat is an agent a workspace's desk seats on a box.
type BoxSeat struct{ Tenant, AgentID string }

// BoxSeats reads who seats agents on one box, across the workspaces (spec 199
// 2.3, SPL-7152: whose work an agent with no fleet lane is).
type BoxSeats interface {
	// SeatsOfBox answers box's roster in every workspace that is not archived,
	// by workspace and agent. A desk counts while its pin is live and not
	// dedicated (another machine that carries the name, spec 199 2.1) and it
	// said hello at or after helloSince.
	SeatsOfBox(ctx context.Context, box string, helloSince time.Time) ([]BoxSeat, error)
}

var (
	_ BoxSeats = (*Memory)(nil)
	_ BoxSeats = (*Postgres)(nil)
)

// SeatsOfBox is BoxSeats on Memory.
func (s *Memory) SeatsOfBox(_ context.Context, box string, helloSince time.Time) ([]BoxSeat, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []BoxSeat
	for k, p := range s.pins {
		t, ok := s.tenants[k[0]]
		hello := s.boxes[k]
		if k[1] != box || p.revoked || p.mode == BoxModeDedicated || !ok || !t.ArchivedAt.IsZero() ||
			hello.IsZero() || hello.Before(helloSince) {
			continue
		}
		for _, a := range s.roster[k] {
			out = append(out, BoxSeat{Tenant: k[0], AgentID: a})
		}
	}
	slices.SortFunc(out, func(a, b BoxSeat) int {
		return cmp.Or(cmp.Compare(a.Tenant, b.Tenant), cmp.Compare(a.AgentID, b.AgentID))
	})
	return out, nil
}

// SeatsOfBox is BoxSeats on Postgres: one read in the operator scope.
func (s *Postgres) SeatsOfBox(ctx context.Context, box string, helloSince time.Time) ([]BoxSeat, error) {
	var out []BoxSeat
	err := s.asOperatorQuery(ctx, `SELECT r.tenant_id, r.agent_id
		FROM roster r
		JOIN pins p ON p.tenant_id = r.tenant_id AND p.box_id = r.box_id
		JOIN boxes b ON b.tenant_id = r.tenant_id AND b.box_id = r.box_id
		JOIN tenants t ON t.tenant_id = r.tenant_id
		WHERE r.box_id = $1 AND b.last_hello_at >= $2 AND t.archived_at IS NULL
			AND p.revoked_at IS NULL AND p.box_mode IS DISTINCT FROM $3
		ORDER BY r.tenant_id COLLATE "C", r.agent_id COLLATE "C"`,
		[]any{box, helloSince, BoxModeDedicated}, func(rows pgx.Rows) error {
			var x BoxSeat
			err := rows.Scan(&x.Tenant, &x.AgentID)
			out = append(out, x)
			return err
		})
	return out, err
}
