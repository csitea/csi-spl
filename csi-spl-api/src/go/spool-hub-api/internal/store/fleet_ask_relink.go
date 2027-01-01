package store

import (
	"context"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// The queue rows of a discussion follow their issues to another one (spec 153
// 3.45, SPL-9351; owner HUM-10: "If their discussions have moved , the new
// discussions MUST be re-linked to the issues and re-added to the queue").

// AskRelink moves the queue rows of topic From in AskTenant, whose issue is
// one of IssueKeys, to topic To. Paused: To is paused, so they are too. A row
// paused by hand (AskHandPaused) stays paused either way.
type AskRelink struct {
	AskTenant, From, To string
	IssueKeys           []string
	Paused              bool
	At                  time.Time
}

// FleetAskRelinker is implemented by Memory and Postgres.
type FleetAskRelinker interface {
	// RelinkTopicAsks links the rows to To and answers their ask ids, sorted.
	// A queued or paused row is queued after it (paused when Paused) and keeps
	// its place: when it entered the queue, its rank and its priority. A row
	// paused by hand (AskHandPaused) moves too, but stays paused with its mark
	// until a queue op, also when To is live (SPL-9351). A claimed row (acked)
	// that came from the queue keeps its state, so that its release puts it back
	// under To. An ask that never was in the queue is a message: not touched.
	RelinkTopicAsks(ctx context.Context, r AskRelink) ([]string, error)
}

var (
	_ FleetAskRelinker = (*Memory)(nil)
	_ FleetAskRelinker = (*Postgres)(nil)
)

// checked is r with its ids in lower case, and the state its rows take.
func (r AskRelink) checked() (AskRelink, string, error) {
	if err := checkTenant(r.AskTenant); err != nil {
		return r, "", err
	}
	if !isUUID(r.From) || !isUUID(r.To) || strings.EqualFold(r.From, r.To) {
		return r, "", ErrBadTopicTask
	}
	r.From, r.To, r.At = strings.ToLower(r.From), strings.ToLower(r.To), followAt(r.At)
	if r.Paused {
		return r, "paused", nil
	}
	return r, "queued", nil
}

// askPausedByHand: a is out of the queue because a person paused it.
func askPausedByHand(a FleetAsk) bool {
	return a.State == "paused" && a.HoldReason == AskHandPaused
}

// RelinkTopicAsks implements FleetAskRelinker.
func (s *Memory) RelinkTopicAsks(_ context.Context, r AskRelink) ([]string, error) {
	r, state, err := r.checked()
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	ids, to := []string{}, s.topicPrio[[2]string{r.AskTenant, r.To}]
	for k, a := range s.asks {
		if k[0] != r.AskTenant || !askMatchesTopic(a, r.From) || !slices.Contains(r.IssueKeys, a.IssueKey) {
			continue
		}
		switch {
		case askPausedByHand(a): // moves as it is
		case a.State == "queued" || a.State == "paused":
			a.State, a.HoldReason = state, ""
		case a.State != "acked" || a.EnqueuedAt.IsZero():
			continue
		}
		a = askFollowRank(a, r.To, s.topicPrio[[2]string{r.AskTenant, a.Discussion}], to)
		a.UpdatedAt = r.At
		s.asks[k] = a
		ids = append(ids, a.AskID)
	}
	slices.Sort(ids)
	return ids, nil
}

// RelinkTopicAsks implements FleetAskRelinker.
func (s *Postgres) RelinkTopicAsks(ctx context.Context, r AskRelink) ([]string, error) {
	r, state, err := r.checked()
	if err != nil {
		return nil, err
	}
	var ids []string
	err = s.inTenant(ctx, r.AskTenant, func(tx pgx.Tx) error {
		ids, err = pgRelinkAsks(ctx, tx, r, state)
		return err
	})
	slices.Sort(ids)
	return ids, mapFK(err)
}

// pgRelinkAsks moves the rows of r in one transaction, each with the rank
// askFollowRank gives it (SPL-10313), and answers their ask ids.
func pgRelinkAsks(ctx context.Context, tx pgx.Tx, r AskRelink, state string) ([]string, error) {
	rows, err := tx.Query(ctx, `SELECT fleet, ask_id::text FROM fleet_asks
		WHERE tenant_id = $1 AND role <> $3 AND issue_key = ANY($4::text[])
			AND (state IN ('queued', 'paused') OR (state = 'acked' AND enqueued_at IS NOT NULL))
			AND (discussion = $2::uuid OR (discussion IS NULL AND lower(topic) IN ($2::text, 'dispatch-' || left($2::text, 8))))
		ORDER BY fleet, ask_id FOR UPDATE`, r.AskTenant, r.From, OdRole, r.IssueKeys)
	if err != nil {
		return nil, err
	}
	keys, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) ([2]string, error) {
		var k [2]string
		return k, row.Scan(&k[0], &k[1])
	})
	if err != nil {
		return nil, err
	}
	prio := map[string]TopicPriority{}
	for _, d := range []string{r.From, r.To} {
		if prio[d], err = pgTopicPrio(ctx, tx, r.AskTenant, d); err != nil {
			return nil, err
		}
	}
	ids := []string{}
	for _, k := range keys {
		cur, err := scanAsk(tx.QueryRow(ctx, `SELECT `+askCols+` FROM fleet_asks WHERE tenant_id = $1 AND fleet = $2 AND ask_id = $3`,
			r.AskTenant, k[0], k[1]), k[0], r.At)
		if err == nil {
			err = pgAskSetRank(ctx, tx, r.AskTenant, askFollowRank(cur, r.To, prio[cur.Discussion], prio[r.To]))
		}
		if err == nil {
			_, err = tx.Exec(ctx, `UPDATE fleet_asks SET updated_at = $4,
					state = CASE WHEN $6 THEN state ELSE $5 END,
					hold_reason = CASE WHEN $6 THEN hold_reason END
				WHERE tenant_id = $1 AND fleet = $2 AND ask_id = $3`, r.AskTenant, k[0], k[1], r.At, state,
				cur.State == "acked" || askPausedByHand(cur))
		}
		if err != nil {
			return nil, err
		}
		ids = append(ids, k[1])
	}
	return ids, nil
}
