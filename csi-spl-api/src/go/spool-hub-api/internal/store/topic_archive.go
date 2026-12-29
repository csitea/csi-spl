package store

import (
	"context"
	"sort"
	"time"
)

// Archiving and deleting a topic card (SPL-983, specs/041, rdb 0065).
//
// A CARD is a level-1 message drawn in the middle pane. It is either the
// first message of a task that is not the lobby's (every channel and DM
// card: its topic is that task), or a level-1 row of the one shared lobby
// task (its topic is its message-rooted thread, task_id = its msg_id). The
// hub decides which, because only the hub knows the lobby task id; the store
// takes the answer as ownTask ("" = a lobby card).
//
// Archive stamps archived_at / archived_by on the card row: the soft-delete
// flag. Every list then leaves the topic out. Because the hub stamps only a
// card, "an archived row in task T" means "T is archived" for every T but
// the lobby's, where it hides that one row. Delete walks the topic and
// removes every row in one transaction; the four tables that reference a
// message go with it (ON DELETE CASCADE).

// CardState is what the archive / delete path needs to know about a row.
type CardState struct {
	MsgID    string
	TaskID   string
	IsParent int
	// FirstOfTask: no is_parent=1 row of the same task was received before
	// this one - i.e. this is the task's opening card, the row TopicChannel
	// and TaskCard treat as the opener (is_parent=1, earliest received). A
	// plain reply (is_parent=0) received earlier does NOT unseat the card:
	// a topic whose oldest row is a channel reply or a moved-in message
	// (is_parent=0) was otherwise stuck - neither archivable nor deletable,
	// prd t1 topic e802196b, 2026-09-29 (SPL bug).
	FirstOfTask bool
	// IssueTopic: the task is an issue's discussion (rdb 0047), which
	// keeps its own lifecycle (specs/041 §3.2).
	IssueTopic bool
	// Anchor: the task has no is_parent=1 row in retention, and this is its
	// earliest row in retention (no loop row): it stands for the topic whose
	// card is gone (SPL-7775, TaskAnchor). Only a read with a clock sets it.
	Anchor     bool
	ArchivedAt time.Time // zero = not archived
	ArchivedBy string
	// Followed is what SetArchived did to the open issues the topic links
	// (SPL-5284, issue_follow.go); empty on a read.
	Followed []IssueFollow
}

// TopicSet is every row of a card's topic: the card first, then the rest in
// the order they were found. TaskIDs are the tasks the walk covered.
type TopicSet struct {
	MsgIDs  []string
	TaskIDs []string
	// Followed is the open issues DeleteTopic deleted with the topic
	// (SPL-5284, issue_follow.go); empty on a read.
	Followed []IssueFollow
}

// Replies is the number of rows a delete removes besides the card.
func (t TopicSet) Replies() int {
	if len(t.MsgIDs) == 0 {
		return 0
	}
	return len(t.MsgIDs) - 1
}

// ArchivedQuery pages GET /v1/view/archived: newest archived_at first,
// strictly before (BeforeAt, BeforeID) when BeforeAt is set.
type ArchivedQuery struct {
	Reader         string // "" = no door (the door-off rig)
	ReaderChannels []string
	BeforeAt       time.Time
	BeforeID       string
	Limit          int
	Now            time.Time
}

// ArchivedCard is one archived card with its view element.
type ArchivedCard struct {
	ViewMsg
	TaskID     string
	Channel    string
	FromID     string
	ArchivedAt time.Time
	ArchivedBy string
}

// maxTopicWalk bounds the walk: a topic nested deeper than this is a bug,
// not a topic, and the delete refuses rather than loops.
const maxTopicWalk = 32

// TopicArchive is the archive half of the store contract (specs/041).
type TopicArchive interface {
	// CardState reads one row in retention. ErrNotFound as GetEditable.
	CardState(ctx context.Context, tenantID, msgID string, now time.Time) (CardState, error)
	// SetArchived stamps (archived=true) or clears the flag on msgID and
	// answers the row's state after the write. Archiving an archived row
	// keeps its first stamp. The open issues the topic links close with it,
	// and reopen on the unarchive (SPL-5284, CardState.Followed). ErrNotFound
	// when the row is gone.
	SetArchived(ctx context.Context, tenantID, msgID, by string, at time.Time, archived bool) (CardState, error)
	// TaskAnchor answers the row that stands for taskID when its opening
	// card is past retention (SPL-7775): its earliest row in retention, no
	// loop row, while no is_parent=1 row of the task is in retention.
	// ErrNotFound when the task has a card in retention or no row at all.
	TaskAnchor(ctx context.Context, tenantID, taskID string, now time.Time) (TaskCard, error)
	// SetTopicArchived archives taskID by its anchor (SetArchived on it), or
	// unarchives it: every archived row of the task, the row whose msg_id is
	// the task (an expired card) and their mirrors are cleared, so a card
	// archived before it expired no longer hides the topic (SPL-7775). It
	// answers the anchor's state; ErrNotFound when the anchor is gone.
	SetTopicArchived(ctx context.Context, tenantID, taskID, anchor, by string, at time.Time, archived bool) (CardState, error)
	// TopicOf walks the card's topic (see the package note) and answers it.
	TopicOf(ctx context.Context, tenantID, msgID, ownTask string) (TopicSet, error)
	// DeleteTopic walks the topic and deletes every row of it in ONE
	// transaction, and answers what it deleted. The open issues the topic
	// links are soft-deleted in the same transaction, stamped by and at
	// (SPL-5284). ErrNotFound when the card is already gone.
	DeleteTopic(ctx context.Context, tenantID, msgID, ownTask, by string, at time.Time) (TopicSet, error)
	// ArchivedCards lists the archived cards the reader may read.
	ArchivedCards(ctx context.Context, tenantID string, q ArchivedQuery) ([]ArchivedCard, error)
	// TopicReplies counts every row of each card's topic but the card, in
	// retention (the Archive view's reply count). ownTasks[i] is msgIDs[i]'s.
	TopicReplies(ctx context.Context, tenantID string, msgIDs, ownTasks []string) (map[string]int, error)
	// TopicArchived answers the archive stamp that hides taskID from every
	// list (the lists' own rule: an archived row of the task, the lobby's
	// excepted, or the archived lobby card whose thread it is). A zero time
	// = live. A topic read by its id answers while archived, so the WUI
	// needs this to MARK it (t1 8fb802cd).
	TopicArchived(ctx context.Context, tenantID, taskID, lobby string) (time.Time, string, error)
	// AnyTopicArchived answers, in one read, whether any of ids is an
	// archived topic by TopicArchived's rule, or sits anywhere under one: it
	// climbs walkTopic's edges, a message to its task and a task to the parent
	// task of its opening row, up to the lobby (SPL-4954, a person's input
	// stops at the archive). The opening row alone: one stray row naming a
	// parent does not close a live topic, and the climb stays one index probe
	// per step (SPL-4992). A row moved in from another task is never the
	// opening row (SPL-4993).
	AnyTopicArchived(ctx context.Context, tenantID, lobby string, ids []string) (bool, error)
}

// walkTopic is the walk both drivers share. next answers, for a set of task
// ids, the (msg_id, task_id) of every row whose task_id or parent_task_id is
// one of them. A row's msg_id is a task too: a message-rooted thread opened
// on it lives under task_id = that msg_id.
func walkTopic(card, ownTask string, next func(tasks []string) ([][2]string, error)) (TopicSet, error) {
	seenMsg := map[string]bool{card: true}
	seenTask := map[string]bool{card: true}
	set := TopicSet{MsgIDs: []string{card}, TaskIDs: []string{card}}
	if ownTask != "" && ownTask != card {
		seenTask[ownTask] = true
		set.TaskIDs = append(set.TaskIDs, ownTask)
	}
	frontier := append([]string{}, set.TaskIDs...)
	for round := 0; len(frontier) > 0; round++ {
		if round >= maxTopicWalk {
			return TopicSet{}, ErrConflict
		}
		rows, err := next(frontier)
		if err != nil {
			return TopicSet{}, err
		}
		frontier = nil
		for _, r := range rows {
			msgID, task := r[0], r[1]
			if !seenMsg[msgID] {
				seenMsg[msgID] = true
				set.MsgIDs = append(set.MsgIDs, msgID)
			}
			for _, t := range []string{msgID, task} {
				if !seenTask[t] {
					seenTask[t] = true
					set.TaskIDs = append(set.TaskIDs, t)
					frontier = append(frontier, t)
				}
			}
		}
	}
	return set, nil
}

// ---- Memory driver -----------------------------------------------------------

func (s *Memory) CardState(_ context.Context, tenant, msgID string, now time.Time) (CardState, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, ok := s.messages[[2]string{tenant, msgID}]
	if !ok || !m.ExpiresAt.After(now) {
		return CardState{}, ErrNotFound
	}
	c := s.cardStateLocked(tenant, m)
	c.Anchor = s.anchorLocked(tenant, m.TaskID, now) == m
	return c, nil
}

func (s *Memory) cardStateLocked(tenant string, m *Message) CardState {
	first := true
	for k, o := range s.messages {
		if k[0] == tenant && o.TaskID == m.TaskID && parentBit(o.IsParent) == 1 &&
			newer(m.ReceivedAt, m.MsgID, o.ReceivedAt, o.MsgID) {
			first = false
			break
		}
	}
	return CardState{MsgID: m.MsgID, TaskID: m.TaskID, IsParent: parentBit(m.IsParent), FirstOfTask: first, IssueTopic: s.iss.isTask(tenant, m.TaskID),
		ArchivedAt: m.ArchivedAt, ArchivedBy: m.ArchivedBy}
}

// anchorLocked is TaskAnchor's row on the map rows, nil when there is none.
func (s *Memory) anchorLocked(tenant, task string, now time.Time) *Message {
	var first *Message
	for k, m := range s.messages {
		if k[0] != tenant || m.TaskID != task || !m.ExpiresAt.After(now) {
			continue
		}
		if parentBit(m.IsParent) == 1 {
			return nil
		}
		if m.LoopID == "" && (first == nil || newer(first.ReceivedAt, first.MsgID, m.ReceivedAt, m.MsgID)) {
			first = m
		}
	}
	return first
}

func (s *Memory) SetArchived(_ context.Context, tenant, msgID, by string, at time.Time, archived bool) (CardState, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, ok := s.messages[[2]string{tenant, msgID}]
	if !ok {
		return CardState{}, ErrNotFound
	}
	archiveLocked(m, by, at, archived)
	for _, c := range s.mirrorsLocked(tenant, msgID) { // spec 067 edge 3: the channel copy follows
		archiveLocked(c, by, at, archived)
	}
	c := s.cardStateLocked(tenant, m)
	if archived {
		c.Followed = s.followLocked(tenant, []string{c.TaskID}, IssueFollowArchive, by, at)
	} else {
		c.Followed = s.unfollowLocked(tenant, []string{c.TaskID}, by, at)
	}
	return c, nil
}

func (s *Memory) topicLocked(tenant, msgID, ownTask string) (TopicSet, error) {
	if _, ok := s.messages[[2]string{tenant, msgID}]; !ok {
		return TopicSet{}, ErrNotFound
	}
	return walkTopic(msgID, ownTask, func(tasks []string) ([][2]string, error) {
		want := map[string]bool{}
		for _, t := range tasks {
			want[t] = true
		}
		var out [][2]string
		for k, m := range s.messages {
			if k[0] == tenant && (want[m.TaskID] || (m.ParentTaskID != "" && want[m.ParentTaskID])) {
				out = append(out, [2]string{m.MsgID, m.TaskID})
			}
		}
		sort.Slice(out, func(i, j int) bool { return out[i][0] < out[j][0] })
		return out, nil
	})
}

func (s *Memory) TopicOf(_ context.Context, tenant, msgID, ownTask string) (TopicSet, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.topicLocked(tenant, msgID, ownTask)
}

func (s *Memory) DeleteTopic(_ context.Context, tenant, msgID, ownTask, by string, at time.Time) (TopicSet, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	set, err := s.topicLocked(tenant, msgID, ownTask)
	if err != nil {
		return TopicSet{}, err
	}
	set.Followed = s.followLocked(tenant, set.TaskIDs, IssueFollowDelete, by, at)
	s.dropTopicTagsLocked(tenant, set.TaskIDs)
	for _, task := range set.TaskIDs {
		delete(s.topicBoxPins, [2]string{tenant, task})
	}
	for _, id := range set.MsgIDs {
		k := [2]string{tenant, id}
		delete(s.messages, k)
		s.dropMessageTagsLocked(tenant, []string{id}) // rdb 0423's message_tags_drop
		delete(s.revisions, k)
		delete(s.kindChanges, k)
		delete(s.reactions, k)
		for dk := range s.deliveries {
			if dk[0] == tenant && dk[1] == id {
				delete(s.deliveries, dk)
			}
		}
	}
	return set, nil
}

func (s *Memory) ArchivedCards(_ context.Context, tenant string, q ArchivedQuery) ([]ArchivedCard, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ArchivedCard
	for _, m := range s.liveLocked(tenant, q.Now) {
		if m.ArchivedAt.IsZero() || m.LoopID != "" { // spec 182 5.2: never a loop row
			continue
		}
		if q.Reader != "" && !readableBy(m.Channel, m.FromID, m.ToID, q.Reader, q.ReaderChannels) {
			continue
		}
		if !q.BeforeAt.IsZero() && !newer(q.BeforeAt, q.BeforeID, m.ArchivedAt, m.MsgID) {
			continue
		}
		out = append(out, ArchivedCard{
			ViewMsg: ViewMsg{MsgID: m.MsgID, ReceivedAt: m.ReceivedAt, Env: m.Env, Deliveries: []ViewDelivery{},
				EditedAt: m.EditedAt, EditedBy: m.EditedBy, IsParent: parentBit(m.IsParent), TypedBy: m.TypedBy, RowChannel: m.Channel,
				Tags: s.topicTagsLocked().msg.slugs(tenant, m.MsgID)},
			TaskID: m.TaskID, Channel: m.Channel, FromID: m.FromID, ArchivedAt: m.ArchivedAt, ArchivedBy: m.ArchivedBy,
		})
	}
	sort.Slice(out, func(i, j int) bool { return newer(out[i].ArchivedAt, out[i].MsgID, out[j].ArchivedAt, out[j].MsgID) })
	if q.Limit > 0 && len(out) > q.Limit {
		out = out[:q.Limit]
	}
	return out, nil
}

func (s *Memory) TopicReplies(_ context.Context, tenant string, msgIDs, ownTasks []string) (map[string]int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string]int{}
	for i, id := range msgIDs {
		own := ""
		if i < len(ownTasks) {
			own = ownTasks[i]
		}
		set, err := s.topicLocked(tenant, id, own)
		if err != nil {
			continue
		}
		out[id] = set.Replies()
	}
	return out, nil
}

// archivedHiddenLocked is the list filter on one row: its own card, its
// task's card (the lobby's excepted) or the lobby card whose thread it is
// in is archived.
func (s *Memory) archivedHiddenLocked(tenant string, m *Message, lobby string) bool {
	for k, z := range s.messages {
		if k[0] != tenant || z.ArchivedAt.IsZero() {
			continue
		}
		if z.MsgID == m.MsgID || z.MsgID == m.TaskID || (z.TaskID == m.TaskID && m.TaskID != lobby) ||
			(m.ParentTaskID != "" && z.TaskID == m.ParentTaskID && m.ParentTaskID != lobby) {
			return true
		}
	}
	return false
}

// AnyTopicArchived implements the store method of that name on the map rows.
func (s *Memory) AnyTopicArchived(_ context.Context, tenant, lobby string, ids []string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	seen := map[string]bool{}
	for frontier := ids; len(frontier) > 0; {
		var above []string
		for _, id := range frontier {
			if seen[id] {
				continue
			}
			seen[id] = true
			if s.topicArchivedLocked(tenant, id, lobby) {
				return true, nil
			}
			if id != lobby {
				above = append(above, s.tasksAboveLocked(tenant, id)...)
			}
		}
		frontier = above
	}
	return false, nil
}

// tasksAboveLocked is one step up walkTopic's edges: the task of the message
// id names, and the parent task of the opening row of the task id names. A
// row merged in from another task keeps its older received_at and has no
// parent, so it is not the task's opening row.
func (s *Memory) tasksAboveLocked(tenant, id string) []string {
	var above []string
	if m, ok := s.messages[[2]string{tenant, id}]; ok {
		above = append(above, m.TaskID)
	}
	var first *Message
	for k, m := range s.messages {
		if k[0] == tenant && m.TaskID == id && (m.Move.FromTask == "" || m.Move.FromTask == m.TaskID) && (first == nil || m.ReceivedAt.Before(first.ReceivedAt) ||
			(m.ReceivedAt.Equal(first.ReceivedAt) && m.MsgID < first.MsgID)) {
			first = m
		}
	}
	if first != nil && first.ParentTaskID != "" {
		above = append(above, first.ParentTaskID)
	}
	return above
}

// topicArchivedLocked: task is archived (its card is), or it is the thread
// of an archived lobby card.
func (s *Memory) topicArchivedLocked(tenant, task, lobby string) bool {
	return !s.topicStampLocked(tenant, task, lobby).ArchivedAt.IsZero()
}

// topicStampLocked is topicArchivedLocked's archived row (the earliest
// stamp), or a zero Message when the topic is live.
func (s *Memory) topicStampLocked(tenant, task, lobby string) Message {
	var hit Message
	for k, z := range s.messages {
		if k[0] == tenant && !z.ArchivedAt.IsZero() && (z.MsgID == task || (z.TaskID == task && task != lobby)) &&
			(hit.ArchivedAt.IsZero() || z.ArchivedAt.Before(hit.ArchivedAt)) {
			hit = *z
		}
	}
	return hit
}

func (s *Memory) TopicArchived(_ context.Context, tenant, task, lobby string) (time.Time, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	z := s.topicStampLocked(tenant, task, lobby)
	return z.ArchivedAt, z.ArchivedBy, nil
}
