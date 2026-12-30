package hub

import (
	"context"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A new discussion takes the priority of the discussion or issue it was
// started from (spec 150 section 3.3.3, SPL-9415). Owner HUM-10, t1 d32137c3
// msg b002184d: "the newly created discussions do not inherit the priority of
// their spawning discussoind and issues and they MUST inherit it to be able to
// triage them more easily". The opening post's priority, in this order:
//  1. a prio:N token in the post (topic_create_prio.go) wins;
//  2. else the priority SET on its origin (a stored row, a set 3 too), or an
//     origin issue's own priority;
//  3. else the channel's default (channel_default_priority.go);
//  4. else unset, as before.
//
// The origin is what the send claims in its optional frame field `origin`
// (browser: wuiIn, box: wire.Frame, `spool send --origin`), outside the signed
// envelope like ref_task_id: a topic uuid or an issue key <PREFIX>-<n>. A
// topic in #issues needs no claim: it IS its issue's discussion, and its
// first message takes the issue's priority at reply level too (is_parent 0,
// how the issue pane and `spool issue comment` post). The hub never reads an
// origin from links in the body. A claim counts only for an origin of the
// poster's own workspace that the poster can read (a browser member:
// canReadTopic, box owner locks included; an agent: agentInChannel; an issue:
// any member or agent of the workspace; a guest reads none); any other claim
// is treated as no claim at all, so the post learns nothing about it. It is a copy at the start: a
// later change of the origin does not move the new topic.

// A box send may claim a priority itself, `prio:N` (SPL-10195: an alert starts
// at the priority of its kind, csi-spl-orc spl_alert_prio). A box's body is
// signed, so it has no prio:N token; the claim is its way to say one. A
// browser's prio:N claim is no origin: its token has its own check
// (mayCreatePrio).
var boxPrioRe = regexp.MustCompile(`^prio:[1-5]$`)

// topicOriginKey carries a send's topicOrigin from wuiSend / onSend to
// channelDefaultNewTopic.
type topicOriginKey struct{}

// topicOrigin is a send's origin claim and who makes it: a browser send's
// person (from) and member, or a box send's box and agent.
type topicOrigin struct {
	claim   string
	browser bool
	from    string // the poster: a HUM-* / GST-* for a browser send, the agent id for a box send
	member  string // browser: the member session ("" = a guest: no origin counts)
	box     string // box send: the signing box
}

func withTopicOrigin(ctx context.Context, o topicOrigin) context.Context {
	o.claim = strings.TrimSpace(o.claim)
	return context.WithValue(ctx, topicOriginKey{}, o)
}

func topicOriginOf(ctx context.Context) (topicOrigin, bool) {
	o, ok := ctx.Value(topicOriginKey{}).(topicOrigin)
	return o, ok
}

// newTopicPrio is a priority a new topic takes and where it comes from:
// fromTopic is the origin topic for a copy of its stored row
// (InheritTopicPriority, the inherit-priority op's write), else "" and prio
// is set as by. prio 0 = nothing to take.
type newTopicPrio struct {
	prio      int
	by        string
	fromTopic string
}

// originPriority is step 2 for task, a topic of channel: its issue's for an
// #issues topic, else the send's claimed origin; prio 0 = none.
func (s *Server) originPriority(ctx context.Context, tenant, channel, task string) newTopicPrio {
	o, _ := topicOriginOf(ctx)
	if o.browser && (!isHumanMember(o.from) || o.member == "") {
		// first: the read doors below filter nothing for a reader of ""
		if o.claim != "" {
			s.logDroppedOrigin(tenant, o.claim)
		}
		return newTopicPrio{}
	}
	if store.NormalizeChannel(channel) == store.ChannelIssues {
		return s.issueTaskPriority(ctx, tenant, task, o.from)
	}
	switch {
	case o.claim == "":
		return newTopicPrio{}
	case !o.browser && boxPrioRe.MatchString(o.claim):
		return newTopicPrio{prio: int(o.claim[len(o.claim)-1] - '0'), by: o.from}
	case uuidRe.MatchString(strings.ToLower(o.claim)):
		return s.originTopicPriority(ctx, tenant, o)
	}
	return s.originIssuePriority(ctx, tenant, o)
}

// isHumanMember: a HUM-* member, not a guest.
func isHumanMember(id string) bool { return strings.HasPrefix(id, "HUM-") }

// originTopicPriority is the row set on the claimed topic when it is a topic
// of tenant the poster can read; by is the member who set it, as the channel
// default's set_by.
func (s *Server) originTopicPriority(ctx context.Context, tenant string, o topicOrigin) newTopicPrio {
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	task, ch := s.refTopic(ctx, tenant, o.claim)
	if !ok || ch == "" || !s.originReadable(ctx, tenant, task, ch, o) {
		s.logDroppedOrigin(tenant, o.claim)
		return newTopicPrio{}
	}
	rows, err := ps.SetTopicPriorityRows(ctx, tenant, []string{task})
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("origin", task).Msg("origin priority read")
		return newTopicPrio{}
	}
	row, has := rows[task]
	if !has {
		return newTopicPrio{}
	}
	return newTopicPrio{prio: row.Priority, by: row.SetBy, fromTopic: task}
}

// originReadable: the poster may read topic task of channel ch, by its own
// door: a member's is the topic read's (box owner locks, then the channel).
func (s *Server) originReadable(ctx context.Context, tenant, task, ch string, o topicOrigin) bool {
	var ok bool
	var err error
	if o.browser {
		ok, _, err = s.canReadTopic(ctx, tenant, task, o.member)
	} else {
		ok, err = s.agentInChannel(ctx, tenant, ch, o.box, o.from, task)
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("channel", ch).Msg("origin read door")
	}
	return err == nil && ok
}

// originIssuePriority is the own priority of the claimed issue key of tenant.
func (s *Server) originIssuePriority(ctx context.Context, tenant string, o topicOrigin) newTopicPrio {
	is, ie := s.issueStore()
	if ie != nil {
		return newTopicPrio{}
	}
	prefix, err := is.IssuePrefix(ctx, tenant)
	n, ok := issueNumberOfKey(prefix, o.claim)
	if err != nil || !ok {
		s.logDroppedOrigin(tenant, o.claim)
		return newTopicPrio{}
	}
	return s.issueNumberPriority(ctx, tenant, n, o.claim, o.from)
}

// issueTaskPriority is the priority of the live issue whose discussion task
// is (a topic of #issues).
func (s *Server) issueTaskPriority(ctx context.Context, tenant, task, by string) newTopicPrio {
	bi, ok := s.o.Store.(store.BlockerIssues)
	if !ok || by == "" { // by "": a line the hub wrote itself
		return newTopicPrio{}
	}
	ref, err := bi.IssueByTask(ctx, tenant, task)
	if err != nil || ref.Status == "" {
		return newTopicPrio{}
	}
	return s.issueNumberPriority(ctx, tenant, ref.Number, task, by)
}

// issueNumberPriority is live issue n's own priority, set as by (the poster).
func (s *Server) issueNumberPriority(ctx context.Context, tenant string, n int, ref, by string) newTopicPrio {
	is, ie := s.issueStore()
	if ie != nil || by == "" {
		return newTopicPrio{}
	}
	i, err := is.GetIssue(ctx, tenant, n)
	if err != nil || i.Priority < store.TopicPriorityMin || i.Priority > store.TopicPriorityMax {
		s.logDroppedOrigin(tenant, ref)
		return newTopicPrio{}
	}
	return newTopicPrio{prio: i.Priority, by: by}
}

// logDroppedOrigin leaves one line per claim that gave nothing: the poster
// sees no refusal, so the log is where it shows.
func (s *Server) logDroppedOrigin(tenant, claim string) {
	s.o.Log.Info().Str("tenant", tenant).Str("origin", claim).Msg("topic origin dropped: no origin the poster may read")
}

// storeNewTopicPrio writes p on task: a copy of the origin topic's row, else
// a set. wrote false: the topic already had one (a write raced it).
func (s *Server) storeNewTopicPrio(ctx context.Context, ps store.TopicPriorityStore, tenant, task string, p newTopicPrio) (store.TopicPriority, bool, error) {
	now := s.o.Now().UTC()
	if p.fromTopic != "" {
		return ps.InheritTopicPriority(ctx, tenant, p.fromTopic, task, p.by, now)
	}
	row, err := ps.SetTopicPriority(ctx, tenant, task, p.prio, p.by, now)
	return row, err == nil, err
}
