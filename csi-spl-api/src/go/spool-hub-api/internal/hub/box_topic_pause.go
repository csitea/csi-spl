package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// A box relays a person's pause or resume of a discussion's agents (spec 179
// 3.2 Door B layer B2, row B2): the dispatch lease holder reads a request it
// cannot match to the exact directive (owner_pause_word.go) and runs
// do_spl_topic_pause, which sends this frame (`spool topic-pause`). An agent
// never pauses on its own word: the frame names cause_msg_id, a person's
// message in that topic, and the hub acts for that person or not at all:
//   - the message is in task_id, from box-wui and a HUM-<n> (a box cannot
//     send as one, senderRefusal), and no spec 169 copy;
//   - that person can read the topic, is no demo visitor, and passes "Who
//     can archive topics" with the opening card's author as the starter
//     (mayPauseTopic, spec 179 3.1); 403 not_allowed otherwise;
//   - not the lobby (409 lobby_task) and not an archived topic (409
//     topic_archived), as on the browser route.
// paused_by is that HUM-<n>; the acting agent (as) is checked as announced
// by this box and logged.

// humanMemberRe is a member's v:1 id (rdb 0006 humans.human_id).
var humanMemberRe = regexp.MustCompile(`^HUM-[0-9]+$`)

// onTopicState is a box's archive or topic_pause frame, by its type.
func (s *Server) onTopicState(ctx context.Context, x *session, f wire.Frame) {
	if f.Type == wire.TTopicPause {
		s.onTopicPause(ctx, x, f)
		return
	}
	s.onArchive(ctx, x, f)
}

// onTopicPause answers a topic_pause frame.
func (s *Server) onTopicPause(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "a topic_pause frame needs msg_id (a UUID) to pair the reply")
		return
	}
	out, ae := s.boxTopicPause(ctx, x, f)
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TTopicPause, MsgID: id, TaskID: f.TaskID, PauseOp: f.PauseOp, TopicPause: raw}) //nolint:errcheck
}

// boxTopicPause checks the frame and the person it acts for, then runs the
// pause.
func (s *Server) boxTopicPause(ctx context.Context, x *session, f wire.Frame) (map[string]any, *issueErr) {
	task := f.TaskID
	if !uuidRe.MatchString(task) || task != strings.ToLower(task) || !uuidRe.MatchString(f.CauseMsgID) {
		return nil, &issueErr{http.StatusBadRequest, "bad_frame", "a topic_pause frame needs task_id, the topic's lowercase UUID, and cause_msg_id"}
	}
	if f.PauseOp != "pause" && f.PauseOp != "resume" {
		return nil, &issueErr{http.StatusBadRequest, "bad_frame", "pause_op must be pause or resume"}
	}
	if detail := senderRefusal(x, f.As); detail != "" {
		return nil, &issueErr{http.StatusForbidden, TokenFromNotAnnounced, detail}
	}
	if s.o.LobbyTaskID != "" && task == s.o.LobbyTaskID {
		return nil, &issueErr{http.StatusConflict, topicPauseLobby, "pause an individual topic, not the lobby container"}
	}
	t, err := s.o.Store.GetTenant(ctx, x.tenant)
	if err != nil {
		return nil, &issueErr{http.StatusInternalServerError, "internal", "tenant unavailable"}
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		return nil, &issueErr{billing.HTTPUnpaid, billing.TokenUnpaid, "tenant billing is unpaid"}
	}
	d, ae := s.pauseCause(ctx, t, task, strings.ToLower(f.CauseMsgID))
	if ae != nil {
		return nil, ae
	}
	d.paused = f.PauseOp == "pause"
	out, err := s.pauseTopic(ctx, d)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", task).Msg("box topic pause store")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "pause not stored"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("as", f.As).Str("task_id", task).
		Str("cause", f.CauseMsgID).Str("by", d.by).Str("op", f.PauseOp).Msg("topic pause by box")
	return out, nil
}

// pauseCause is the person behind cause in task, and whether they may pause
// it: the pause to run, its paused flag unset. The post is in task, or, for
// the workspace owner or an admin (SPL-7681 gap 1: "I MAY PAUSE AND DO
// ANYTHING HERE", "ALSO OTHER ADMINS"), in any topic of the workspace: they
// pause a discussion from any discussion or the terminal, with no post in
// the paused one. The checks on task below run for them too.
func (s *Server) pauseCause(ctx context.Context, t store.Tenant, task, cause string) (topicPauseDo, *issueErr) {
	cm, err := s.o.Store.GetEditable(ctx, t.ID, cause, s.o.Now())
	switch {
	case errors.Is(err, store.ErrNotFound):
		return topicPauseDo{}, &issueErr{http.StatusNotFound, "not_found", "no such cause message"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", cause).Msg("box topic pause cause")
		return topicPauseDo{}, &issueErr{http.StatusInternalServerError, "internal", "message unavailable"}
	}
	hum := cm.FromID
	if cm.FromBox != WUIBox || cm.CopiedFrom != "" || !humanMemberRe.MatchString(hum) {
		return topicPauseDo{}, &issueErr{http.StatusForbidden, "not_allowed", "cause_msg_id must be a person's post (HUM-<n>) in the topic"}
	}
	if !strings.EqualFold(cm.TaskID, task) && !s.isOwnerOrAdmin(ctx, t.ID, hum) {
		return topicPauseDo{}, &issueErr{http.StatusBadRequest, "bad_frame", "cause_msg_id is not a message of task_id (only the workspace owner or an admin may pause from another topic)"}
	}
	may, found, err := s.canReadTopic(ctx, t.ID, task, hum)
	var card store.EditableMessage
	if err == nil && found && may {
		card, found, err = s.openingCard(ctx, t.ID, task)
	}
	switch {
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg("box topic pause door")
		return topicPauseDo{}, &issueErr{http.StatusInternalServerError, "internal", "topic unavailable"}
	case !found:
		return topicPauseDo{}, &issueErr{http.StatusNotFound, "not_found", "no such topic"}
	case !may || s.isDemoVisitor(ctx, t.ID, hum) || !s.mayPauseTopic(ctx, t, hum, hum, card):
		return topicPauseDo{}, &issueErr{http.StatusForbidden, "not_allowed", "this workspace does not let " + hum + " pause or resume this topic's agents"}
	}
	if closed, err := s.topicClosed(ctx, t.ID, task, card.MsgID); err != nil || closed {
		if err != nil {
			return topicPauseDo{}, &issueErr{http.StatusInternalServerError, "internal", "topic unavailable"}
		}
		return topicPauseDo{}, &issueErr{http.StatusConflict, topicArchivedToken, topicArchivedDetail}
	}
	return topicPauseDo{tenant: t.ID, task: task, card: card, by: hum}, nil
}

// isOwnerOrAdmin is whether hum is the workspace's owner or an admin of it.
func (s *Server) isOwnerOrAdmin(ctx context.Context, tenant, hum string) bool {
	a, err := s.access(ctx, hum, tenant)
	return err == nil && (a.TenantOwner || a.Has(rbac.Admin))
}
