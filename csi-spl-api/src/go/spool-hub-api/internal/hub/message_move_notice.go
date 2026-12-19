package hub

import (
	"bytes"
	"context"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// A message moved to another topic, or made a topic of its own, keeps
// answers going to the OLD topic (prd t1 645f9e3e: posted in 5901e226, made
// topic 65f75266 six seconds later; the dispatcher already had it and
// answered in 5901e226, and 65f75266 looked unanswered for ~7 min). The move
// re-homes messages.task_id; the signed envelope keeps the task it was sent
// in, and three agent-facing paths hand out that envelope:
//
//	hub-tail (onTail)          retaskEnv: the topic the row lives in now
//	a queued delivery (push)   retaskEnv: same, for a box that was offline
//	a delivery already made    moveNotice: one short note, in the new topic,
//	                           to every agent that holds the message
//
// The re-tasked copy is fallbackCanon's (a merged post's escalation): the hub
// re-signs it as box-wui, so only a box-wui envelope - a person's post, the
// case above - is re-tasked; an agent's envelope is another box's signature
// and is handed out as stored. The stored row stays the historical record.
// The unanswered sweeps already read the row (UnansweredPosts,
// ReescalatablePosts and the orc sweep all key on messages.task_id), so an
// answer in the old topic does not close the new one.

// moveNoticeExcerpt is how much of the moved message the notice quotes.
const moveNoticeExcerpt = 300

// retaskEnv is raw as a delivery-only copy on task, the topic its row lives
// in now: raw itself when it already names task (the fast path: the
// canonical inner object carries `"task_id":"<task>"` verbatim), when task is
// "", when it is not a box-wui envelope, or when it cannot be re-signed
// (logged; the stored bytes are still better than nothing).
func (s *Server) retaskEnv(ctx context.Context, tenant string, raw []byte, task string) []byte {
	if task == "" || bytes.Contains(raw, []byte(`"task_id":"`+task+`"`)) {
		return raw
	}
	env, err := wire.ParseEnvelope(raw)
	if err != nil || env.FromBox != WUIBox {
		return raw
	}
	m, err := env.Inner()
	if err != nil || m.TaskID == task {
		return raw
	}
	out, err := s.fallbackCanon(ctx, tenant, env, m, task)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("msg_id", m.MsgID).Str("task_id", task).
			Msg("moved post handed out on its old topic")
		return raw
	}
	return out
}

// moveNotice tells every agent that already holds m where it lives now:
// task (in channel; "" = a DM). The note is new (its own msg_id, so a box
// that has m in its inbox or archive still writes it), from the hub
// (PublicNoticeFrom, not the mover: SPL-8621, 180 moves read as 180 new
// requests from the human who moved them), kind note, in task - so an agent that answers the note answers in the new
// topic, and the desk reply's picker finds task in the inbox. Holders are the
// fallback record's agent and the agents each sent box got m for; only the
// box sockets this process holds are reached (as for the fallback). Nothing
// is stored: the note is a pointer, not a post in the topic.
func (s *Server) moveNotice(ctx context.Context, tenant string, m store.EditableMessage, task, channel, by string) {
	if m.TaskID == task {
		return
	}
	pin := s.wuiPin(ctx, tenant)
	if pin == nil {
		return // no box-wui key: nothing can sign the note
	}
	log := s.o.Log.With().Str("tenant", tenant).Str("msg_id", m.MsgID).Str("from_task", m.TaskID).
		Str("task_id", task).Logger()
	for _, h := range s.moveHolders(ctx, tenant, m) {
		x := s.boxSession(tenant, h[0])
		if x == nil {
			log.Info().Str("box", h[0]).Str("agent", h[1]).Msg("move notice: box not on this process")
			continue
		}
		n := &msg.Message{V: msg.V1, MsgID: uid.New(), TaskID: task, TS: msg.Now(s.o.Now()), From: PublicNoticeFrom, To: h[1],
			Kind: "note", Body: moveNoticeBody(m, task, by), Files: []msg.Attachment{}}
		env, err := s.dispatchEnvelope(h[0], channel, "", pin, n)
		if err != nil {
			log.Error().Err(err).Str("box", h[0]).Msg("move notice envelope")
			continue
		}
		raw, err := env.Marshal()
		if err != nil || !x.acceptsEnv(raw) {
			continue
		}
		if err := x.write(ctx, wire.Frame{Type: wire.TRecv, Env: raw, Agents: []string{h[1]}}); err != nil {
			log.Warn().Err(err).Str("box", h[0]).Str("agent", h[1]).Msg("move notice write failed")
			continue
		}
		log.Info().Str("box", h[0]).Str("agent", h[1]).Str("notice", n.MsgID).Msg("move notice sent")
	}
}

// moveHolders is every (box, agent) that holds m: the fallback record's
// agent, then, per box m was sent to, the agents that box got it for (a DM's
// to, or the channel's members there, recvAgents' rule). Each pair once, and
// only an agent its box announces now (SPL-6700): a channel's invite row
// outlives a retired id, and a notice to_box=<box> to=<id> made that box mint
// a desk seat for it (22 csitea seats on one box at one move, 2026-11-27). A
// roster that cannot be read sends none.
func (s *Server) moveHolders(ctx context.Context, tenant string, m store.EditableMessage) [][2]string {
	roster, err := s.o.Store.Roster(ctx, tenant)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("msg_id", m.MsgID).Msg("move notice: roster not read; none sent")
		return nil
	}
	var out [][2]string
	seen := map[[2]string]bool{}
	add := func(box, agent string) {
		k := [2]string{box, agent}
		if box != "" && box != WUIBox && agentid.IsAgent(agent) && !seen[k] && slices.Contains(roster[box], agent) {
			seen[k] = true
			out = append(out, k)
		}
	}
	if fb, ok := s.o.Store.(store.Fallbacks); ok {
		if d, err := fb.FallbackOf(ctx, tenant, m.MsgID); err == nil {
			add(d.Box, d.Agent)
		}
	}
	for _, d := range m.Deliveries {
		if d.State != store.StateSent || d.ToBox == WUIBox {
			continue
		}
		if m.Channel == "" {
			add(d.ToBox, m.ToID)
			continue
		}
		x := s.boxSession(tenant, d.ToBox)
		if x == nil {
			continue
		}
		agents, _ := s.recvAgents(ctx, x, m.Env)
		for _, a := range agents {
			add(d.ToBox, a)
		}
	}
	return out
}

// moveNoticeBody is the note: where the message lives now, when it was
// posted and who moved it, that no reply is owed for the move itself, and
// its head so the agent can tell an old post from a new one without another
// read (SPL-8621: the notice bore only the move time and said "Answer it", so
// seats answered old "what is the status" posts again). The first words stay
// the mark the desk notifier keys on (spool_notify_is_move_notice).
func moveNoticeBody(m store.EditableMessage, task, by string) string {
	posted := "at an unknown time"
	if !m.TS.IsZero() {
		posted = m.TS.UTC().Format(time.RFC3339)
	}
	return fmt.Sprintf("Moved: message %s from %s now lives in topic %s (it was in %s). "+
		"It was posted %s and moved by %s: an old post re-filed, not a new request. "+
		"No reply is owed for the move; if it still needs one, reply in %s, not in the old topic.\n\n> %s",
		m.MsgID, m.FromID, task, m.TaskID, posted, by, task,
		clip(strings.Join(strings.Fields(m.Body), " "), moveNoticeExcerpt))
}
