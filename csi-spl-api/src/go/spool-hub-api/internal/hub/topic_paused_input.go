package hub

import (
	"context"
	"fmt"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// An agent's post stops at the pause (spec 179 5.2 row 1, row B2): a box
// send that a person would read in the paused discussion - to ALL-0 (a post
// in the topic), to a HUM-* or GST-* (a reply to a person), or a DM whose
// --ref is the topic - is refused with 409 topic_paused before anything is
// claimed, stored or queued. The rest passes:
//   - an agent-to-agent send on the paused task id (a note, result, blocker
//     or reject to an agent id): the PAUSED note of 3.3.2, a finishing
//     lane's report and an R7 verdict use it;
//   - a person's words typed through a box (typed_by), and every browser
//     send (wui.go never comes here): people keep talking while paused;
//   - the resend of a msg_id already stored: it adds nothing, and its sent
//     frame may be all the box is missing.
// One AnyTopicPaused probe (one primary key read) covers the topic and the
// DM's ref, and only for a send a person would read.

// sendTopicRefusal is onSend's topic step: the channel's box rule (spec 164
// 5.1), a poll into an archived topic (SPL-8651), then the pause.
func (s *Server) sendTopicRefusal(ctx context.Context, x *session, env *wire.Envelope, m *msg.Message, f wire.Frame) *frameRefusal {
	if rf := s.sendChannelBoxRefusal(ctx, x, env, m); rf != nil {
		return rf
	}
	if rf := s.archivedPollRefusal(ctx, x.tenant, m, env.ParentTaskID, f.RefTaskID); rf != nil {
		return rf
	}
	return s.topicPausedRefusal(ctx, x, env, m, f)
}

// topicPausedRefusal refuses a box send a person would read in a paused
// topic; nil lets it through.
func (s *Server) topicPausedRefusal(ctx context.Context, x *session, env *wire.Envelope, m *msg.Message, f wire.Frame) *frameRefusal {
	if env.FromBox == WUIBox || f.TypedBy != "" || !readByPeople(m.To) {
		return nil
	}
	ps, ok := s.o.Store.(store.TopicPauseStore)
	if !ok {
		return nil
	}
	p, paused, err := ps.AnyTopicPaused(ctx, x.tenant, m.TaskID, f.RefTaskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task_id", m.TaskID).Msg("box send pause check")
		return &frameRefusal{"internal", http.StatusInternalServerError, "topic unavailable"}
	}
	if !paused {
		return nil
	}
	if _, _, err := s.o.Store.MessageTimes(ctx, x.tenant, m.MsgID); err == nil {
		return nil
	}
	return &frameRefusal{topicPausedToken, http.StatusConflict, fmt.Sprintf(
		"topic %s is paused by %s since %s: agents do not post in it until it is resumed; nothing was sent",
		p.TaskID, p.PausedBy, rfc(p.PausedAt))}
}

// readByPeople: a send to to is read in the topic by people - a post to
// everyone, or a reply to a member or a guest.
func readByPeople(to string) bool {
	return to == BroadcastID || strings.HasPrefix(to, "HUM-") || strings.HasPrefix(to, GuestPrefix)
}
