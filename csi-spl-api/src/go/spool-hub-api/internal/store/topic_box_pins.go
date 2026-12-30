package store

import (
	"context"
	"fmt"
	"slices"
	"strings"

	"github.com/jackc/pgx/v5"
)

// Discussion-level box pins (spec 164 section 11.2, rdb 0448, SPL-9335): the
// boxes a topic is pinned to. No row = the channel's pins. There is no
// topics table, so the store does not check that the topic exists; the hub's
// checks (unknown topic, revoked box, TenantSettings) are row D2's.

// TopicBoxPins is implemented by Memory and Postgres.
type TopicBoxPins interface {
	// GetTopicBoxPins returns the boxes taskID is pinned to, sorted; nil =
	// no topic pin. A caller reads an error as "pinned to nobody", never as
	// unpinned (spec 164 11.1, fail closed).
	GetTopicBoxPins(ctx context.Context, tenant, taskID string) ([]string, error)
	// SetTopicBoxPins replaces taskID's pins with boxes, written by by
	// (HUM-<n> or "operator"); an empty boxes clears them. ErrNotFound: a
	// box has no pins row; ErrBadTopicTask: taskID is no uuid. Nothing is
	// written then.
	SetTopicBoxPins(ctx context.Context, tenant, taskID string, boxes []string, by string) error
	// ListTopicBoxPins returns lower-case task id -> sorted boxes for the
	// pinned ones of taskIDs; an unpinned topic or a non-uuid id has no key.
	ListTopicBoxPins(ctx context.Context, tenant string, taskIDs []string) (map[string][]string, error)
}

var (
	_ TopicBoxPins = (*Memory)(nil)
	_ TopicBoxPins = (*Postgres)(nil)
)

// topicBoxPinsKey validates a call's tenant and topic; it answers the task
// id as rdb 0448 stores it (lower case).
func topicBoxPinsKey(tenant, taskID string) (string, error) {
	if err := checkTenant(tenant); err != nil {
		return "", err
	}
	if !isUUID(taskID) {
		return "", ErrBadTopicTask
	}
	return strings.ToLower(taskID), nil
}

// topicBoxPinsArgs is topicBoxPinsKey plus channelBoxPinsArgs' box rules.
func topicBoxPinsArgs(tenant, taskID string, boxes []string, by string) (string, []string, error) {
	key, err := topicBoxPinsKey(tenant, taskID)
	if err != nil {
		return "", nil, err
	}
	_, boxes, err = channelBoxPinsArgs("", boxes, by)
	return key, boxes, err
}

// GetTopicBoxPins reads one topic's pins (TopicBoxPins).
func (s *Memory) GetTopicBoxPins(_ context.Context, tenant, taskID string) ([]string, error) {
	key, err := topicBoxPinsKey(tenant, taskID)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.topicBoxPins[[2]string{tenant, key}]), nil
}

// SetTopicBoxPins replaces one topic's pins (TopicBoxPins).
func (s *Memory) SetTopicBoxPins(_ context.Context, tenant, taskID string, boxes []string, by string) error {
	key, boxes, err := topicBoxPinsArgs(tenant, taskID, boxes, by)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, b := range boxes {
		if _, ok := s.pins[[2]string{tenant, b}]; !ok { // a revoked pin keeps its row, as in pins
			return fmt.Errorf("%w: box %s", ErrNotFound, b)
		}
	}
	if len(boxes) == 0 {
		delete(s.topicBoxPins, [2]string{tenant, key})
		return nil
	}
	if s.topicBoxPins == nil {
		s.topicBoxPins = map[[2]string][]string{}
	}
	s.topicBoxPins[[2]string{tenant, key}] = boxes
	return nil
}

// ListTopicBoxPins reads the pins of taskIDs (TopicBoxPins).
func (s *Memory) ListTopicBoxPins(_ context.Context, tenant string, taskIDs []string) (map[string][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]string{}
	for _, id := range taskIDs {
		key := strings.ToLower(id)
		if boxes := s.topicBoxPins[[2]string{tenant, key}]; len(boxes) > 0 {
			out[key] = slices.Clone(boxes)
		}
	}
	return out, nil
}

// GetTopicBoxPins reads one topic's pins (TopicBoxPins).
func (s *Postgres) GetTopicBoxPins(ctx context.Context, tenant, taskID string) ([]string, error) {
	key, err := topicBoxPinsKey(tenant, taskID)
	if err != nil {
		return nil, err
	}
	pins, err := s.ListTopicBoxPins(ctx, tenant, []string{key})
	return pins[key], err
}

// SetTopicBoxPins replaces one topic's pins in one transaction
// (TopicBoxPins). The lock makes two sets of one topic queue: without it
// both delete nothing and insert, and the topic keeps the union of the two.
func (s *Postgres) SetTopicBoxPins(ctx context.Context, tenant, taskID string, boxes []string, by string) error {
	key, boxes, err := topicBoxPinsArgs(tenant, taskID, boxes, by)
	if err != nil {
		return err
	}
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('topic_box_pins/' || $1 || '/' || $2, 0))`, tenant, key); err != nil {
			return err
		}
		if err := dropTopicBoxPinsTx(ctx, tx, tenant, []string{key}); err != nil || len(boxes) == 0 {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO topic_box_pins (tenant_id, task_id, box_id, pinned_by)
			SELECT $1, $2::uuid, b, $4 FROM unnest($3::text[]) AS b`, tenant, key, boxes, by)
		return err
	})
	if sqlState(err) == "23503" {
		return fmt.Errorf("%w: %v", ErrNotFound, err)
	}
	return err
}

// ListTopicBoxPins reads the pins of taskIDs, one primary key probe per
// topic (TopicBoxPins); no query when no id is a uuid.
func (s *Postgres) ListTopicBoxPins(ctx context.Context, tenant string, taskIDs []string) (map[string][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	_, keys := defaultTopicPriorities(taskIDs) // the distinct lower-case uuids
	out := map[string][]string{}
	if len(keys) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text, box_id FROM topic_box_pins
		WHERE tenant_id = $1 AND task_id = ANY($2::uuid[]) ORDER BY task_id, box_id`, []any{tenant, keys},
		func(r pgx.Rows) error {
			var k, b string
			err := r.Scan(&k, &b)
			out[k] = append(out[k], b)
			return err
		})
	if err != nil {
		return nil, err
	}
	return out, nil
}

// topicBoxPinsColSQL is the sorted box pins of the topic task (a uuid
// expression) as one array column: a primary key probe in the list's own
// statement, no round trip of its own (spec 164 11.3).
func topicBoxPinsColSQL(tn, task string) string {
	return `ARRAY(SELECT tbp.box_id FROM topic_box_pins tbp WHERE tbp.tenant_id = ` + tn + ` AND tbp.task_id = ` + task + ` ORDER BY tbp.box_id COLLATE "C")`
}

// dropTopicBoxPinsTx deletes the pins of tasks: DeleteTopic's part, and the
// clear of a set.
func dropTopicBoxPinsTx(ctx context.Context, tx pgx.Tx, tenant string, tasks []string) error {
	_, err := tx.Exec(ctx, `DELETE FROM topic_box_pins WHERE tenant_id = $1 AND task_id = ANY($2::uuid[])`, tenant, tasks)
	return err
}

// The channel move (spec 169): topic_box_pins is Rewritten, its boxes are
// <SRC> pins, so no row is carried and the moved topics' rows go here (no FK
// cascades them, and the P7 proof wants none left).
func init() {
	mvPrepare = append(mvPrepare, func(m *pgMove) error {
		if err := dropTopicBoxPinsTx(m.ctx, m.tx, m.req.Src, mpNonNil(m.b.Tasks)); err != nil {
			return fmt.Errorf("topic_box_pins: %w", err)
		}
		return nil
	})
}
