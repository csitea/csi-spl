package store

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"
)

// Memory side of object_labels.go (rdb 0361, spec 187 row S11). The rows
// live beside the Memory value, as memTasks does, under s.mu; the rule of
// each write is the shared one of object_labels.go, so the stores agree.

// memObjLabels is one Memory store's label rows: (table, tenant, id) ->
// label_id -> set. table is objLabelKind.table.
var memObjLabels = map[*Memory]map[[3]string]map[string]bool{}

// memObjLabelMap guards the package map above (two stores reach it at once).
var memObjLabelMap sync.Mutex

// objLabelsLocked is s's rows, made on first use. The caller holds s.mu.
func (s *Memory) objLabelsLocked() map[[3]string]map[string]bool {
	memObjLabelMap.Lock()
	defer memObjLabelMap.Unlock()
	if memObjLabels[s] == nil {
		memObjLabels[s] = map[[3]string]map[string]bool{}
	}
	return memObjLabels[s]
}

// AddTopicLabel implements ObjectLabelStore.
func (s *Memory) AddTopicLabel(_ context.Context, tenant, taskID, labelID, _ string, _ time.Time) error {
	return s.addObjectLabel(topicLabelKind, tenant, taskID, labelID)
}

// RemoveTopicLabel implements ObjectLabelStore.
func (s *Memory) RemoveTopicLabel(_ context.Context, tenant, taskID, labelID string) error {
	return s.removeObjectLabel(topicLabelKind, tenant, taskID, labelID)
}

// TopicLabels implements ObjectLabelStore.
func (s *Memory) TopicLabels(_ context.Context, tenant string, taskIDs []string) (map[string][]string, error) {
	return s.objectLabels(topicLabelKind, tenant, taskIDs)
}

// AddMessageLabel implements ObjectLabelStore.
func (s *Memory) AddMessageLabel(_ context.Context, tenant, msgID, labelID, _ string, _ time.Time) error {
	return s.addObjectLabel(messageLabelKind, tenant, msgID, labelID)
}

// RemoveMessageLabel implements ObjectLabelStore.
func (s *Memory) RemoveMessageLabel(_ context.Context, tenant, msgID, labelID string) error {
	return s.removeObjectLabel(messageLabelKind, tenant, msgID, labelID)
}

// MessageLabels implements ObjectLabelStore.
func (s *Memory) MessageLabels(_ context.Context, tenant string, msgIDs []string) (map[string][]string, error) {
	return s.objectLabels(messageLabelKind, tenant, msgIDs)
}

// addObjectLabel: the message first (rdb 0361's foreign key), then the
// catalogue, then the cap; a label the object carries is nil.
func (s *Memory) addObjectLabel(k objLabelKind, tenant, id, labelID string) error {
	key, label, err := checkObjectLabel(tenant, id, labelID)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.messages[[2]string{tenant, key}]; k == messageLabelKind && !ok {
		return ErrNotFound
	}
	s.iss.init()
	if _, ok := s.iss.labels[tenant][label]; !ok {
		return ErrBadLabel
	}
	rows := s.objLabelsLocked()
	set := rows[[3]string{k.table, tenant, key}]
	switch {
	case set[label]:
		return nil
	case len(set) >= ObjectLabelsMax:
		return ErrBadLabel
	case set == nil:
		set = map[string]bool{}
		rows[[3]string{k.table, tenant, key}] = set
	}
	set[label] = true
	return nil
}

func (s *Memory) removeObjectLabel(k objLabelKind, tenant, id, labelID string) error {
	key, label, err := checkObjectLabel(tenant, id, labelID)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.objLabelsLocked()[[3]string{k.table, tenant, key}], label)
	return nil
}

// objectLabels reads the asked ids. A label no longer in the catalogue is
// not answered: Postgres removes it by ON DELETE CASCADE, and so does this
// read, as if the row were gone.
func (s *Memory) objectLabels(k objLabelKind, tenant string, ids []string) (map[string][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return foldObjectLabels(ids, s.objectLabelsLocked(k, tenant, objectLabelKeys(ids))), nil
}

// objectLabelsLocked is key -> labels for the keys with a row. The caller
// holds s.mu (the search reads it inside its own lock).
func (s *Memory) objectLabelsLocked(k objLabelKind, tenant string, keys []string) map[string][]string {
	s.iss.init()
	rows := s.objLabelsLocked()
	stored := map[string][]string{}
	for _, key := range keys {
		for l := range rows[[3]string{k.table, tenant, key}] {
			if _, ok := s.iss.labels[tenant][l]; ok {
				stored[key] = append(stored[key], l)
			}
		}
	}
	return stored
}

// objLabelsOfLocked is one object's labels, sorted, for the search's
// in-process match (label:, store/search.go). The caller holds s.mu.
func (s *Memory) objLabelsOfLocked(k objLabelKind, tenant, id string) []string {
	key := strings.ToLower(id)
	ls := s.objectLabelsLocked(k, tenant, []string{key})[key]
	sort.Strings(ls)
	return ls
}
