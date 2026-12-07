package store

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"
)

// Labels on topics and messages (spec 187 section 4.3.1 and 9.1.4, decision
// D19, row S11, rdb 0361, SPL-7443). A topic or a message carries label_ids
// of the workspace's one label catalogue, issue_labels (rdb 0047): the label
// an issue carries means the same on a topic and a message. Who may set one
// is the hub's (issues.edit and the object's read door, hub/object_labels.go).

// ObjectLabelsMax is the most labels one topic or message carries, the
// issues' cap (rdb 0047's cardinality(labels) <= 20).
const ObjectLabelsMax = 20

// ErrBadLabel: a label_id not in the tenant's issue_labels, or the 21st on
// one object. The hub answers 400 bad_label (spec 187 9.1.5).
var ErrBadLabel = errors.New("store: bad label")

// ObjectLabelStore is implemented by Memory and Postgres. Both run in the
// workspace's own scope. Ids that are no uuid are ErrNotFound on a write and
// absent on a read; a message must exist (rdb 0361's foreign key), a topic
// is not checked (the hub's read door already found it).
type ObjectLabelStore interface {
	// AddTopicLabel adds labelID to the topic, set by by at at; a label it
	// carries already is left as it is (idempotent, nil).
	AddTopicLabel(ctx context.Context, tenant, taskID, labelID, by string, at time.Time) error
	// RemoveTopicLabel removes it; a label the topic does not carry is nil.
	RemoveTopicLabel(ctx context.Context, tenant, taskID, labelID string) error
	// TopicLabels answers the asked ids that carry a label, keyed by the
	// asked id, each list sorted.
	TopicLabels(ctx context.Context, tenant string, taskIDs []string) (map[string][]string, error)
	// AddMessageLabel is AddTopicLabel for a message; ErrNotFound when no
	// such message is stored.
	AddMessageLabel(ctx context.Context, tenant, msgID, labelID, by string, at time.Time) error
	// RemoveMessageLabel is RemoveTopicLabel for a message.
	RemoveMessageLabel(ctx context.Context, tenant, msgID, labelID string) error
	// MessageLabels is TopicLabels for messages.
	MessageLabels(ctx context.Context, tenant string, msgIDs []string) (map[string][]string, error)
}

var (
	_ ObjectLabelStore = (*Memory)(nil)
	_ ObjectLabelStore = (*Postgres)(nil)
)

// objLabelKind is one of the two label tables: its name and its id column.
// Both are constants, never user text.
type objLabelKind struct{ table, col string }

var (
	topicLabelKind   = objLabelKind{table: "topic_labels", col: "task_id"}
	messageLabelKind = objLabelKind{table: "message_labels", col: "msg_id"}
)

// checkObjectLabel validates a write before any store call: it answers the
// object id and the label id in the forms rdb 0361 stores (lower case).
func checkObjectLabel(tenant, id, labelID string) (string, string, error) {
	if err := checkTenant(tenant); err != nil {
		return "", "", err
	}
	if !isUUID(id) {
		return "", "", ErrNotFound
	}
	label := strings.ToLower(strings.TrimSpace(labelID))
	if label == "" {
		return "", "", ErrBadLabel
	}
	return strings.ToLower(id), label, nil
}

// objectLabelKeys is the distinct stored forms of the asked uuid ids.
func objectLabelKeys(ids []string) []string {
	seen := map[string]bool{}
	var keys []string
	for _, id := range ids {
		if k := strings.ToLower(id); isUUID(id) && !seen[k] {
			seen[k] = true
			keys = append(keys, k)
		}
	}
	return keys
}

// foldObjectLabels answers stored (key -> labels) under every asked id of
// that key, each list sorted and its own copy.
func foldObjectLabels(ids []string, stored map[string][]string) map[string][]string {
	out := map[string][]string{}
	for _, id := range ids {
		if ls := stored[strings.ToLower(id)]; len(ls) > 0 {
			c := append([]string(nil), ls...)
			sort.Strings(c)
			out[id] = c
		}
	}
	return out
}
