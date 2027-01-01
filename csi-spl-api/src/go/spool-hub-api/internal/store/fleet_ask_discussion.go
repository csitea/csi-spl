package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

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

// askBindRank is cur with its empty discussion filled; d is the discussion's
// priority (zero: none set), under askFollowRank (spec 153 3.22.7, SPL-9217).
func askBindRank(cur FleetAsk, discussion string, d TopicPriority) FleetAsk {
	return askFollowRank(cur, discussion, TopicPriority{}, d)
}

// askFollowRank is cur linked to discussion; old is the priority of cur's own
// discussion, d the new one's (zero: none set). The one rule of both stores for
// a bind and a relink (spec 153 3.22.7 and 3.45, SPL-9217, SPL-10313): a link
// that leaves the row's effective priority as it was keeps its rank, one that
// changes it clears the rank. Where the new decision is newer than a kept rank,
// the rank takes the time of that decision, not of the link: a list does not
// hide it, and a later change of the priority still does, one in the same
// instant as the link too. A row with no rank gets only the discussion; a rank
// a list already hides stays hidden, cleared where the new discussion would
// show it again.
func askFollowRank(cur FleetAsk, discussion string, old, d TopicPriority) FleetAsk {
	moved := cur
	moved.Discussion = discussion
	was, is := []FleetAsk{cur}, []FleetAsk{moved}
	askFillPriorities(was, map[string]TopicPriority{cur.Discussion: old})
	askFillPriorities(is, map[string]TopicPriority{discussion: d})
	switch {
	case cur.QueueRank == 0 || (was[0].QueueRank == 0 && is[0].QueueRank == 0):
	case was[0].QueueRank == 0 || is[0].Priority != was[0].Priority:
		moved.QueueRank, moved.RankBy, moved.RankAt = 0, "", time.Time{}
	case is[0].QueueRank == 0: // only the new decision can hide it here
		moved.RankAt = d.SetAt
	}
	return moved
}

// pgTopicPrio is the stored priority of discussion (zero: none set).
func pgTopicPrio(ctx context.Context, tx pgx.Tx, tenant, discussion string) (TopicPriority, error) {
	var d TopicPriority
	if discussion == "" {
		return d, nil
	}
	err := tx.QueryRow(ctx, `SELECT priority, set_at FROM topic_priorities WHERE tenant_id = $1 AND task_id = $2::uuid`,
		tenant, discussion).Scan(&d.Priority, &d.SetAt)
	if errors.Is(err, pgx.ErrNoRows) {
		err = nil
	}
	return d, err
}

// pgAskBind fills the NULL discussion of the stored ask a names, with the rank
// askBindRank gives it; a discussion already set is never changed (spec 150
// B10b).
func pgAskBind(ctx context.Context, tx pgx.Tx, tenant string, a FleetAsk, now time.Time) error {
	cur, err := scanAsk(tx.QueryRow(ctx, `SELECT `+askCols+` FROM fleet_asks
		WHERE tenant_id = $1 AND fleet = $2 AND ask_id = $3 FOR UPDATE`, tenant, a.Fleet, a.AskID), a.Fleet, now)
	if err != nil || cur.Discussion != "" {
		return err
	}
	d, err := pgTopicPrio(ctx, tx, tenant, a.Discussion)
	if err != nil {
		return err
	}
	return pgAskSetRank(ctx, tx, tenant, askBindRank(cur, a.Discussion, d))
}

// pgAskSetRank writes the discussion and the rank of a.
func pgAskSetRank(ctx context.Context, tx pgx.Tx, tenant string, a FleetAsk) error {
	_, err := tx.Exec(ctx, `UPDATE fleet_asks SET discussion = $4::uuid, queue_rank = NULLIF($5, 0)::bigint,
		rank_by = NULLIF($6, ''), rank_at = $7 WHERE tenant_id = $1 AND fleet = $2 AND ask_id = $3`,
		tenant, a.Fleet, a.AskID, a.Discussion, a.QueueRank, a.RankBy, nullTime(a.RankAt))
	return err
}
