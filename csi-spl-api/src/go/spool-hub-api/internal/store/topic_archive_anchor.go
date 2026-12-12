package store

import (
	"context"
	"time"
)

// A topic whose opening card is past retention (SPL-7775, specs/041 section
// 3.1). The flag lives on a row, and the card row is gone from every read, so
// the topic is archived on its ANCHOR: its earliest row in retention, while
// no is_parent=1 row of the task is. The lists already hide a task with any
// archived row (archivedTopicHideSQL, the head's archived_rows), so the
// stamp on the anchor hides it exactly as a stamp on the card does. The
// unarchive clears every archived row of the task: a card archived before it
// expired stays in the table until the sweep, and would otherwise keep
// hiding the topic its unarchive meant to bring back.

// TaskAnchor answers the anchor of task: its earliest row in retention while
// no is_parent=1 row of it is, else ErrNotFound.
func (s *Memory) TaskAnchor(_ context.Context, tenant, task string, now time.Time) (TaskCard, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.anchorLocked(tenant, task, now)
	if m == nil {
		return TaskCard{}, ErrNotFound
	}
	return TaskCard{MsgID: m.MsgID, Channel: m.Channel, ReceivedAt: m.ReceivedAt, IssueTopic: s.iss.isTask(tenant, task)}, nil
}

// SetTopicArchived archives task on its anchor row, or unarchives it by
// clearing every archived row of the task.
func (s *Memory) SetTopicArchived(ctx context.Context, tenant, task, anchor, by string, at time.Time, archived bool) (CardState, error) {
	if archived {
		return s.SetArchived(ctx, tenant, anchor, by, at, true)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	a, ok := s.messages[[2]string{tenant, anchor}]
	if !ok || a.TaskID != task {
		return CardState{}, ErrNotFound
	}
	for k, m := range s.messages {
		if k[0] != tenant || m.ArchivedAt.IsZero() || (m.TaskID != task && m.MsgID != task) {
			continue
		}
		archiveLocked(m, by, at, false)
		for _, c := range s.mirrorsLocked(tenant, m.MsgID) {
			archiveLocked(c, by, at, false)
		}
	}
	c := s.cardStateLocked(tenant, a)
	c.Followed = s.unfollowLocked(tenant, []string{task}, by, at)
	return c, nil
}
