package hub

import (
	"context"
	"errors"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The fixed actions of spec 187 4.3 (row S3), an action table keyed by
// action_kind. Each applies its change through the store path its route
// calls (plan 1.3's route row), under the run owner's rights (4.5): the
// checks the route makes of its caller are made of the owner, and the
// frames the route fans out are fanned out too. A failure is the reason
// the run lists for that object (4.6 "Partial failure").
//
// Rows add to the table from their own files: S5 the `agent` action, S11
// `label` on topics and messages (plan 2.4 N4 c, d).

// taskAction is one action_kind: the objects it applies to and its change.
type taskAction struct {
	objects []string
	apply   func(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error
}

// taskActions is the action table.
var taskActions = map[string]taskAction{
	"move":         {objects: []string{"message"}, apply: taskMove},
	"archive":      {objects: []string{"message", "topic", "issue", "channel"}, apply: taskArchive},
	"label":        {objects: []string{"issue", "topic", "message"}, apply: taskLabel},
	"set_priority": {objects: []string{"topic", "issue"}, apply: taskSetPriority},
	"notify":       {objects: []string{"message", "topic", "issue", "channel"}, apply: taskNotify},
}

// The reasons a fixed action gives for one object.
var (
	errTaskNotACard    = errors.New("not_a_card")
	errTaskNotAllowed  = errors.New("not_allowed")
	errTaskLobby       = errors.New("lobby")
	errTaskIssueTopic  = errors.New("issue_topic")
	errTaskNoChannel   = errors.New("unknown_channel")
	errTaskChannelOpen = errors.New("channel_public")
	errTaskNoIssues    = errors.New("no_issues")
)

// taskMessageCard is the message o as the opening card of its topic, the
// only message the move and archive routes act on (message_move.go
// resolveMove's refusals).
func (s *Server) taskMessageCard(ctx context.Context, rc taskRunCtx, o *taskObject) (store.EditableMessage, error) {
	m, err := s.o.Store.GetEditable(ctx, rc.tenant, o.ID, rc.now)
	if err != nil {
		return m, err
	}
	st, err := s.o.Store.CardState(ctx, rc.tenant, o.ID, rc.now)
	switch {
	case err != nil:
		return m, err
	case s.o.LobbyTaskID != "" && m.TaskID == s.o.LobbyTaskID:
		return m, errTaskLobby
	case st.IssueTopic:
		return m, errTaskIssueTopic
	case st.IsParent != 1 || !st.FirstOfTask:
		return m, errTaskNotACard
	}
	return m, nil
}

// taskMove moves the message's topic to the action's channel (POST
// /v1/messages/{msg_id}/move {to_channel}: storeTopicMove). A message
// already there is left as it is.
func taskMove(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error {
	m, err := s.taskMessageCard(ctx, rc, o)
	if err != nil {
		return err
	}
	ch := store.NormalizeChannel(rc.t.Action.Channel)
	switch {
	case ch == m.Channel:
		return nil
	case ch == store.ChannelLobby:
		return errTaskLobby
	case !s.mayChangeTopic(ctx, rc.tenant, rc.actor.viewer, rc.actor.id, m.FromID) && !rc.actor.admin:
		return errTaskNotAllowed
	}
	if _, err := s.o.Store.Channel(ctx, rc.tenant, ch); err != nil {
		return errTaskNoChannel
	}
	if ok, err := s.canReadChannel(ctx, rc.tenant, ch, rc.actor.viewer); err != nil || !ok {
		return errTaskNotAllowed
	}
	if _, ie := s.storeTopicMove(ctx, rc.tenant, m, ch, rc.actor.id, ""); ie != nil {
		return errors.New(ie.token)
	}
	return nil
}

// taskArchive archives the object through its route's store path.
func taskArchive(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error {
	switch o.Kind {
	case "message":
		m, err := s.taskMessageCard(ctx, rc, o)
		if err != nil {
			return err
		}
		return s.taskArchiveCard(ctx, rc, m)
	case "topic":
		if o.card == nil {
			return errTaskNotACard
		}
		return s.taskArchiveCard(ctx, rc, *o.card)
	case "issue":
		return s.taskArchiveIssue(ctx, rc, o)
	}
	return s.taskArchiveChannel(ctx, rc, o.ID)
}

// taskMayChangeTopic is the workspace's archive policy for the actor and
// the card (topic_archive.go mayArchiveByPolicy; the priority route reads
// the same policy, topic_priority.go priorityAllowed).
func (s *Server) taskMayChangeTopic(ctx context.Context, rc taskRunCtx, card store.EditableMessage) bool {
	if rc.actor.viewer == "" {
		return rc.actor.admin // HUB-0 for an instance task
	}
	t, err := s.o.Store.GetTenant(ctx, rc.tenant)
	if err != nil {
		return false
	}
	policy := s.archivePolicy(t)
	change := s.mayChangeTopic(ctx, rc.tenant, rc.actor.viewer, rc.actor.id, card.FromID)
	return s.mayArchiveByPolicy(ctx, rc.tenant, rc.actor.viewer, policy, change)
}

// taskArchiveCard is handleArchiveTopic's write for the card's topic.
func (s *Server) taskArchiveCard(ctx context.Context, rc taskRunCtx, card store.EditableMessage) error {
	if !s.taskMayChangeTopic(ctx, rc, card) {
		return errTaskNotAllowed
	}
	st, err := s.o.Store.SetArchived(ctx, rc.tenant, card.MsgID, rc.actor.id, rc.now.Truncate(1e9), true)
	if err != nil {
		return err
	}
	s.pauseTopicLoops(ctx, rc.tenant, rc.actor.id, card.TaskID)
	s.archiveTopicAsks(ctx, rc.tenant, card, rc.actor.id, true)
	s.fanoutTopic(ctx, rc.tenant, card, withType(topicArchivedFrame, card, archivedBody(card, st)))
	s.pushFlowCountsAll(ctx, rc.tenant)
	s.afterIssueFollow(ctx, rc.tenant, rc.actor.id, st.Followed)
	return nil
}

// taskArchiveIssue is handleArchiveIssue's write: the issue's creator or an
// admin (mayDeleteIssue), no cascade.
func (s *Server) taskArchiveIssue(ctx context.Context, rc taskRunCtx, o *taskObject) error {
	is, ok := s.o.Store.(store.Issues)
	if !ok || o.issue == nil {
		return errTaskNoIssues
	}
	if !rc.actor.admin && !s.mayDeleteIssue(ctx, rc.tenant, rc.actor.viewer, *o.issue) {
		return errTaskNotAllowed
	}
	out, kids, err := is.ArchiveIssue(ctx, rc.tenant, o.issue.Number, rc.actor.id, rc.now, false)
	if ie := storeIssueErr(err); ie != nil {
		return errors.New(ie.token)
	}
	s.fanoutIssue(ctx, rc.tenant, map[string]any{"type": issueFrame, "op": "archive",
		"issue": toIssueJSON(out, s.storeGetter(ctx, rc.tenant)), "descendants": descendantKeys(out.Prefix, kids)})
	return nil
}

// taskArchiveChannel is retireChannel's archive: never a default channel,
// only by the member who created it (or HUB-0 for an instance task).
func (s *Server) taskArchiveChannel(ctx context.Context, rc taskRunCtx, ch string) error {
	if store.ChannelPublic(ch) {
		return errTaskChannelOpen
	}
	row, err := s.o.Store.Channel(ctx, rc.tenant, ch)
	if err != nil {
		return errTaskNoChannel
	}
	if rc.actor.viewer != "" && !channelOwner(row.CreatedBy, rc.actor.id) {
		return errTaskNotAllowed
	}
	members := s.channelMemberSet(ctx, rc.tenant, ch)
	followed, err := s.o.Store.ArchiveChannel(ctx, rc.tenant, ch, rc.actor.id, rc.now)
	if err != nil {
		return err
	}
	s.fanoutChannelFrame(ctx, rc.tenant, members, map[string]any{"type": "channel_deleted", "channel": ch})
	s.afterIssueFollow(ctx, rc.tenant, rc.actor.id, followed)
	return nil
}

// taskMayEditIssue is the issue routes' issues.edit for the actor.
func (s *Server) taskMayEditIssue(ctx context.Context, rc taskRunCtx) bool {
	return rc.actor.viewer == "" || s.allowed(ctx, rc.actor.viewer, rc.tenant, rbac.IssuesEdit)
}

// taskLabel adds the action's label to an issue (updateIssue), a topic or
// a message (row S11's label store, taskObjectLabel in object_labels.go).
// An object that has it already is left as it is.
func taskLabel(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error {
	if o.Kind == "topic" || o.Kind == "message" {
		return taskObjectLabel(ctx, s, rc, o)
	}
	if o.issue == nil {
		return errTaskNoIssues
	}
	if slices.Contains(o.issue.Labels, rc.t.Action.Label) {
		return nil
	}
	if !s.taskMayEditIssue(ctx, rc) {
		return errTaskNotAllowed
	}
	labels := append(slices.Clone(o.issue.Labels), rc.t.Action.Label)
	if _, ie := s.updateIssue(ctx, rc.tenant, rc.actor.id, o.issue.Number, issueRequest{Labels: &labels}); ie != nil {
		return errors.New(ie.token)
	}
	return nil
}

// taskSetPriority sets a topic's priority (handleTopicPriority's write) or
// an issue's (updateIssue).
func taskSetPriority(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error {
	prio := rc.t.Action.Priority
	if o.Kind == "issue" {
		if o.issue == nil {
			return errTaskNoIssues
		}
		if !s.taskMayEditIssue(ctx, rc) {
			return errTaskNotAllowed
		}
		if _, ie := s.updateIssue(ctx, rc.tenant, rc.actor.id, o.issue.Number, issueRequest{Priority: &prio}); ie != nil {
			return errors.New(ie.token)
		}
		return nil
	}
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	if !ok || o.card == nil {
		return errTaskNotACard
	}
	if !s.taskMayChangeTopic(ctx, rc, *o.card) {
		return errTaskNotAllowed
	}
	row, err := ps.SetTopicPriority(ctx, rc.tenant, o.ID, prio, rc.actor.id, rc.now)
	if err != nil {
		return err
	}
	s.followTopicPriority(ctx, rc.tenant, o.ID, rc.actor.id)
	out := map[string]any{"task_id": o.ID, "priority": row.Priority, "set_by": row.SetBy, "set_at": rfc(row.SetAt)}
	s.fanoutTopic(ctx, rc.tenant, *o.card, withType(topicPriorityFrame, *o.card, out))
	return nil
}

// taskNotify changes nothing: the result post names the objects and
// mentions the members (4.3, D22; postTaskResult).
func taskNotify(context.Context, *Server, taskRunCtx, *taskObject) error { return nil }
