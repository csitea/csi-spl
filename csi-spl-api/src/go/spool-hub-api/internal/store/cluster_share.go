package store

import (
	"context"
	"errors"
	"fmt"
	"time"
)

// The store of the workspace cluster shares (spec 199 row B1a, SPL-7152, rdb
// 0450): one schedule per workspace, written by the operator only, read by
// the workspace itself. A write runs the overcommit check of 4.4 inside its
// transaction, behind one advisory lock, so two writes that each fit alone
// never together promise more than 100% of minimums.

// ErrClusterShareOvercommit refuses a write whose minimums, with every other
// enabled schedule, add up to more than 100 at some instant (400
// schedule_overcommit). Nothing was written. errors.As with
// *ClusterShareOvercommitError gives the first such instant.
var ErrClusterShareOvercommit = errors.New("cluster share schedules overcommit the minimums")

// ClusterShareOvercommitError is ErrClusterShareOvercommit with its body.
type ClusterShareOvercommitError struct{ ClusterShareOvercommit }

// Error names the instant and the sum.
func (e *ClusterShareOvercommitError) Error() string {
	return fmt.Sprintf("refused: the minimums add up to %d%% at %s", e.SumMinPct, e.At.Format(time.RFC3339))
}

// Unwrap makes errors.Is(err, ErrClusterShareOvercommit) hold.
func (e *ClusterShareOvercommitError) Unwrap() error { return ErrClusterShareOvercommit }

// ClusterShare is a stored schedule with who wrote it last.
type ClusterShare struct {
	ClusterShareSchedule
	UpdatedAt time.Time
	UpdatedBy string
}

// ClusterShareActor is who writes a schedule: the operator admin.
type ClusterShareActor = AgentCapActor

// Operator audit actions of the share writes (rdb 0450 widens the CHECK).
const (
	AuditSetClusterShare    = "set_cluster_share"
	AuditDeleteClusterShare = "delete_cluster_share"
)

// ClusterShareStore is implemented by Memory and Postgres.
type ClusterShareStore interface {
	// ClusterShare reads the workspace's own schedule in its scope.
	// ErrNotFound: it has none.
	ClusterShare(ctx context.Context, tenant string) (ClusterShare, error)
	// ClusterShares is every stored schedule, by workspace id (operator).
	ClusterShares(ctx context.Context) ([]ClusterShare, error)
	// SetClusterShare writes s as the operator, with one audit row, after
	// the overcommit check. ErrBadShareSchedule, ErrNotFound (no such
	// workspace) or ErrClusterShareOvercommit write nothing.
	SetClusterShare(ctx context.Context, s ClusterShareSchedule, by ClusterShareActor, now time.Time) (ClusterShare, error)
	// DeleteClusterShare removes the workspace's schedule, with one audit
	// row. ErrNotFound: it has none.
	DeleteClusterShare(ctx context.Context, tenant string, by ClusterShareActor, now time.Time) error
}

var (
	_ ClusterShareStore = (*Memory)(nil)
	_ ClusterShareStore = (*Postgres)(nil)
)

// checkClusterShare validates a write before any lock or read.
func checkClusterShare(s *ClusterShareSchedule) error {
	if err := checkTenant(s.WorkspaceID); err != nil {
		return err
	}
	if s.Windows == nil {
		s.Windows = []ClusterShareWindow{}
	}
	return s.Validate()
}

// clusterShareRefusal is the overcommit check of 4.4 for next against the
// stored rows: nil, an evaluator error, or *ClusterShareOvercommitError. A
// disabled schedule, and one that raises no min of its enabled stored row,
// skip the sweep (4.4: lowering a min never overcommits).
func clusterShareRefusal(stored []ClusterShare, next ClusterShareSchedule, now time.Time) error {
	if !next.Enabled {
		return nil
	}
	set := []ClusterShareSchedule{next}
	for _, c := range stored {
		if c.WorkspaceID != next.WorkspaceID {
			set = append(set, c.ClusterShareSchedule)
		} else if c.Enabled && !raisesShareMin(c.ClusterShareSchedule, next, now) {
			return nil
		}
	}
	over, err := FindClusterOvercommit(set, now)
	if err != nil || over == nil {
		return err
	}
	return &ClusterShareOvercommitError{*over}
}

// raisesShareMin reports whether next has a higher min than prev at some
// instant of the sweep. Both change only at their own change instants, so
// those are enough. An unreadable prev counts as raised: the sweep decides.
func raisesShareMin(prev, next ClusterShareSchedule, now time.Time) bool {
	p, errP := prev.calendar()
	n, errN := next.calendar()
	if errP != nil || errN != nil {
		return true
	}
	end := now.Add(clusterShareSweepDays * 24 * time.Hour)
	for _, at := range append(p.changes(now, end), n.changes(now, end)...) {
		if n.at(at).MinPct > p.at(at).MinPct {
			return true
		}
	}
	return false
}

// clusterShareAudit is the audit row of a write; next nil = a delete.
func clusterShareAudit(tenant string, prev, next *ClusterShareSchedule, by ClusterShareActor, now time.Time) OperatorAudit {
	a := OperatorAudit{At: now, TenantID: tenant, ActorTenant: by.Tenant, ActorHum: by.Hum,
		Action: AuditSetClusterShare, Detail: map[string]any{"previous": prev, "next": next}}
	if next == nil {
		a.Action = AuditDeleteClusterShare
	}
	return a
}

// findClusterShare is the stored row of tenant, nil when it has none.
func findClusterShare(stored []ClusterShare, tenant string) *ClusterShareSchedule {
	for i := range stored {
		if stored[i].WorkspaceID == tenant {
			s := stored[i].ClusterShareSchedule
			return &s
		}
	}
	return nil
}
