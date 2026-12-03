package store

import (
	"context"
	"slices"
	"strings"

	"github.com/jackc/pgx/v5"
)

// Discard a discussion (spec 186 7.1.9 definition 4, SPL-7064; owner HUM-10,
// t1 9eef3919, poll 2aa904ee answer msg be784a9c): its planned work is
// dropped, so the hub declines every open, queued or paused ask of the
// discussion (paused: a queued ask its topic's pause or archive parked, rdb
// 0346, SPL-7075).
// The asks live in the operator workspace, one fleet each; this read names
// the fleets that hold one, and the hub then lists and declines them with
// the ask ops it already has (ListFleetAsks, UpdateFleetAsk).

// AskDiscussionFleets is the optional store half of that read; Memory and
// Postgres implement it.
type AskDiscussionFleets interface {
	// FleetsWithDiscussionAsks is the fleets of tenant holding an ask in
	// state open, queued or paused whose discussion is the topic, sorted; none for
	// a topic that is not a uuid.
	FleetsWithDiscussionAsks(ctx context.Context, tenant, discussion string) ([]string, error)
}

// discardableAsk reports whether a discard declines a: open, queued or paused, and
// not an OD pool job (those carry the holder's fence, spec 134).
func discardableAsk(a FleetAsk, discussion string) bool {
	return (a.State == "open" || a.State == askStateQueued || a.State == "paused") && a.Role != OdRole &&
		discussion != "" && strings.EqualFold(a.Discussion, discussion)
}

// askStateQueued is a queued spawn request (rdb 0180).
const askStateQueued = "queued"

// DiscardableAsks is as, filtered to the asks a discard of discussion
// declines.
func DiscardableAsks(as []FleetAsk, discussion string) []FleetAsk {
	return slices.DeleteFunc(slices.Clone(as), func(a FleetAsk) bool { return !discardableAsk(a, discussion) })
}

// FleetsWithDiscussionAsks is AskDiscussionFleets on the memory store.
func (s *Memory) FleetsWithDiscussionAsks(_ context.Context, tenant, discussion string) ([]string, error) {
	discussion = strings.ToLower(discussion)
	if !uuidRe.MatchString(discussion) {
		return []string{}, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	out := []string{}
	for k, a := range s.asks {
		if k[0] == tenant && discardableAsk(a, discussion) && !slices.Contains(out, k[1]) {
			out = append(out, k[1])
		}
	}
	slices.Sort(out)
	return out, nil
}

// FleetsWithDiscussionAsks is AskDiscussionFleets on Postgres: one DISTINCT
// read of fleet_asks in the tenant's transaction.
func (s *Postgres) FleetsWithDiscussionAsks(ctx context.Context, tenant, discussion string) ([]string, error) {
	discussion = strings.ToLower(discussion)
	out := []string{}
	if !uuidRe.MatchString(discussion) {
		return out, nil
	}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT DISTINCT fleet FROM fleet_asks
			WHERE tenant_id = $1 AND discussion = $2::uuid AND state IN ('open', 'queued', 'paused') AND role <> $3
			ORDER BY fleet`, tenant, discussion, OdRole)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var f string
			if err := rows.Scan(&f); err != nil {
				return err
			}
			out = append(out, f)
		}
		return rows.Err()
	})
	return out, err
}
