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
// one of IssueKeys, to topic To. Paused: To is paused, so they are too.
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
	// its place: when it entered the queue, its rank and its priority. A
	// claimed row (acked) that came from the queue keeps its state, so that its
	// release puts it back under To. An ask that never was in the queue is a
	// message: not touched.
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

// RelinkTopicAsks implements FleetAskRelinker.
func (s *Memory) RelinkTopicAsks(_ context.Context, r AskRelink) ([]string, error) {
	r, state, err := r.checked()
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	ids := []string{}
	for k, a := range s.asks {
		if k[0] != r.AskTenant || !askMatchesTopic(a, r.From) || !slices.Contains(r.IssueKeys, a.IssueKey) {
			continue
		}
		switch {
		case a.State == "queued" || a.State == "paused":
			a.State, a.HoldReason = state, ""
		case a.State != "acked" || a.EnqueuedAt.IsZero():
			continue
		}
		a.Discussion, a.UpdatedAt = r.To, r.At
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
		rows, err := tx.Query(ctx, `UPDATE fleet_asks SET discussion = $3::uuid, updated_at = $4,
				state = CASE state WHEN 'acked' THEN state ELSE $5 END,
				hold_reason = CASE state WHEN 'acked' THEN hold_reason END
			WHERE tenant_id = $1 AND role <> $6 AND issue_key = ANY($7::text[])
				AND (state IN ('queued', 'paused') OR (state = 'acked' AND enqueued_at IS NOT NULL))
				AND (discussion = $2::uuid OR (discussion IS NULL AND lower(topic) IN ($2::text, 'dispatch-' || left($2::text, 8))))
			RETURNING ask_id::text`, r.AskTenant, r.From, r.To, r.At, state, OdRole, r.IssueKeys)
		if err != nil {
			return err
		}
		ids, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	})
	slices.Sort(ids)
	return ids, mapFK(err)
}
