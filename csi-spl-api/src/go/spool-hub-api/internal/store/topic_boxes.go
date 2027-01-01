package store

import (
	"context"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// TopicBoxes are the boxes of one topic for the box owner lock on a list of
// topics (spec 025 box-owner-lock.md row B5): All of every live message, as
// TopicAccess.Boxes; First of the live lines received at the first line's
// time the list gave. Both sorted, distinct, no "".
type TopicBoxes struct{ All, First []string }

// TopicBoxesReader reads TopicBoxes for one page of a list in one read:
// firsts is task -> its first line's received_at. Keys are lower case; a
// task that is not a UUID, or has no live message, has no key.
type TopicBoxesReader interface {
	TopicsBoxes(ctx context.Context, tenant string, firsts map[string]time.Time, now time.Time) (map[string]TopicBoxes, error)
}

var (
	_ TopicBoxesReader = (*Memory)(nil)
	_ TopicBoxesReader = (*Postgres)(nil)
)

// lowerFirsts is firsts keyed by lower-case UUIDs only.
func lowerFirsts(firsts map[string]time.Time) map[string]time.Time {
	out := make(map[string]time.Time, len(firsts))
	for t, at := range firsts {
		if t = strings.ToLower(t); canonUUIDRe.MatchString(t) {
			out[t] = at
		}
	}
	return out
}

// addBox is bs with b, sorted and distinct; "" is left out.
func addBox(bs []string, b string) []string {
	if i, found := slices.BinarySearch(bs, b); b != "" && !found {
		return slices.Insert(bs, i, b)
	}
	return bs
}

// TopicsBoxes implements TopicBoxesReader on the Memory store.
func (s *Memory) TopicsBoxes(_ context.Context, tenant string, firsts map[string]time.Time, now time.Time) (map[string]TopicBoxes, error) {
	want, out := lowerFirsts(firsts), map[string]TopicBoxes{}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, m := range s.liveLocked(tenant, now) {
		task := strings.ToLower(m.TaskID)
		first, ok := want[task]
		if !ok {
			continue
		}
		tb := out[task]
		for _, b := range []string{m.FromBox, m.ToBox} {
			tb.All = addBox(tb.All, b)
			if m.ReceivedAt.Equal(first) {
				tb.First = addBox(tb.First, b)
			}
		}
		out[task] = tb
	}
	return out, nil
}

// TopicsBoxes implements TopicBoxesReader on the Postgres store.
func (s *Postgres) TopicsBoxes(ctx context.Context, tenant string, firsts map[string]time.Time, now time.Time) (map[string]TopicBoxes, error) {
	want, out := lowerFirsts(firsts), map[string]TopicBoxes{}
	if len(want) == 0 {
		return out, nil
	}
	tasks, ats := make([]string, 0, len(want)), make([]time.Time, 0, len(want))
	for t, at := range want {
		tasks, ats = append(tasks, t), append(ats, at)
	}
	err := s.queryTenant(ctx, tenant, `SELECT m.task_id::text,
			COALESCE(array_agg(DISTINCT b.box) FILTER (WHERE b.box <> ''), '{}'),
			COALESCE(array_agg(DISTINCT b.box) FILTER (WHERE b.box <> '' AND m.received_at = t.first_at), '{}')
		FROM unnest($2::uuid[], $3::timestamptz[]) AS t (id, first_at)
		JOIN messages m ON m.tenant_id = $1 AND m.task_id = t.id AND m.expires_at > $4
		CROSS JOIN LATERAL unnest(ARRAY[COALESCE(m.from_box, ''), COALESCE(m.to_box, '')]) AS b (box)
		GROUP BY m.task_id`, []any{tenant, tasks, ats, now}, func(rows pgx.Rows) error {
		var task string
		var tb TopicBoxes
		if err := rows.Scan(&task, &tb.All, &tb.First); err != nil {
			return err
		}
		slices.Sort(tb.All)
		slices.Sort(tb.First)
		out[task] = tb
		return nil
	})
	return out, err
}
