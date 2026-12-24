package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The default priority of a channel's new topics (spec 150 v1.8 section
// 3.3.2, row B18; the store is B17, rdb 0332). Owner HUM-10 (t1 b6c7b21c,
// poll ab1b0c08 answer A, msg 81cbf77e; poll 9e0614a6, msg 1aa52a37):
// every channel has one, set in its settings; an unset channel reads 3;
// only the workspace owner changes it.
//
// PUT /v1/channels/{channel}/default-priority {"default_priority": 1..5|null}:
//   - the workspace owner only (workspaceOwner, acc.TenantOwner): anyone
//     else, a workspace admin, the channel's creator, a demo visitor or a
//     session with no member, gets 403 tenant.owner before anything is read;
//   - write-enabled billing; then the channel (tenantChannel): unknown or
//     archived is 404 unknown_channel; then 400 bad_json outside 1..5;
//   - 200 {channel, default_priority, effective_priority, set_by, set_at},
//     and a workspace log row channel.default_priority_set.
//
// The value is read on GET /v1/channels/{channel}/members and on every row
// of GET /v1/tenant/channels (default_priority, effective_default_priority),
// the latter in the list's one SetReads batch.
//
// A change writes the channel row only: no topic, issue or ask is touched.
// A NEW topic snapshots it when its opening post is stored
// (channelDefaultNewTopic): the browser door in wuiAfterStore after the
// prio:N token (which wins), every other door in commitRowTyped.

// logKindChannelDefaultPrio is the workspace log row of a change.
const logKindChannelDefaultPrio = "channel.default_priority_set"

func (s *Server) routeChannelDefaultPriority(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/channels/{channel}/default-priority", s.handlePutChannelDefaultPriority)
	mux.HandleFunc("OPTIONS /v1/channels/{channel}/default-priority", s.channelAIAgentsPreflight)
}

func (s *Server) handlePutChannelDefaultPriority(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return
	}
	if !s.workspaceOwner(r.Context(), t.ID, hum) {
		writeForbidden(w, permTenantOwner, "only the workspace owner can change a channel's default priority")
		return
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return
	}
	dp, has := s.o.Store.(store.ChannelDefaultPriority)
	if !has {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no channel default priority")
		return
	}
	ch, ok := s.tenantChannel(w, r, t.ID)
	if !ok {
		return
	}
	prio, ok := defaultPriorityBody(w, r)
	if !ok {
		return
	}
	at := s.o.Now().UTC()
	switch err := dp.SetChannelDefaultPriority(r.Context(), t.ID, ch, prio, hum, at); {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "unknown_channel", "no channel "+r.PathValue("channel")+" in this tenant")
		return
	case errors.Is(err, store.ErrBadTopicPriority):
		writeErr(w, http.StatusBadRequest, "bad_json", "default_priority is 1..5 or null")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Str("channel", ch).Msg("channel default priority store")
		writeErr(w, http.StatusInternalServerError, "internal", "channel setting not stored")
		return
	}
	v := store.ChannelDefaultPrio{Priority: prio, SetBy: hum, SetAt: at}
	s.o.Log.Info().Str("tenant", t.ID).Str("channel", ch).Str("by", hum).Int("effective", v.Effective()).Msg("channel default priority")
	s.workspaceEvent(r.Context(), t.ID, store.LogEvent{Kind: logKindChannelDefaultPrio, Actor: hum,
		Message:    "#" + ch + " default priority " + defaultPrioWord(prio),
		OriginKind: store.LogOriginComponent, OriginRef: "channels/" + ch})
	writeJSON(w, http.StatusOK, map[string]any{"channel": ch, "default_priority": prio,
		"effective_priority": v.Effective(), "set_by": hum, "set_at": rfc(at)})
}

// defaultPrioWord is prio for the log line: its number, or "unset (3)".
func defaultPrioWord(prio *int) string {
	if prio == nil {
		return "unset (" + strconv.Itoa(store.TopicPriorityDefault) + ")"
	}
	return strconv.Itoa(*prio)
}

// defaultPriorityBody reads {"default_priority": 1..5|null}. ok=false: it
// answered 400.
func defaultPriorityBody(w http.ResponseWriter, r *http.Request) (*int, bool) {
	var body map[string]json.RawMessage
	err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxMemberJSONBody)).Decode(&body)
	raw, has := body["default_priority"]
	if err != nil || !has || len(body) != 1 {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {default_priority: 1..5|null}")
		return nil, false
	}
	if string(raw) == "null" {
		return nil, true
	}
	var v int
	if err := json.Unmarshal(raw, &v); err != nil || v < store.TopicPriorityMin || v > store.TopicPriorityMax {
		writeErr(w, http.StatusBadRequest, "bad_json", "default_priority is 1..5 or null")
		return nil, false
	}
	return &v, true
}

// channelDefaultFields sets the two read fields of channel ch on out:
// default_priority (1..5, nil = unset) and effective_default_priority. A
// store without the setting, or a failed read, reads unset.
func (s *Server) channelDefaultFields(ctx context.Context, tenant, ch string, out map[string]any) {
	var v store.ChannelDefaultPrio
	if dp, ok := s.o.Store.(store.ChannelDefaultPriority); ok {
		got, err := dp.ChannelDefaultPriority(ctx, tenant, ch)
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Str("channel", ch).Msg("channel default priority read")
		} else {
			v = got
		}
	}
	out["default_priority"], out["effective_default_priority"] = v.Priority, v.Effective()
}

// browserSendKey marks a browser send (wuiSend): its new topic takes the
// channel default in wuiAfterStore, after the prio:N token, not in
// commitRowTyped.
type browserSendKey struct{}

func withBrowserSend(ctx context.Context) context.Context {
	return context.WithValue(ctx, browserSendKey{}, true)
}

func browserSendOf(ctx context.Context) bool {
	on, _ := ctx.Value(browserSendKey{}).(bool)
	return on
}

// channelDefaultNewTopic gives task, a topic of channel whose post msgID was
// just stored, its starting priority when that post opens the topic and the
// topic has no priority yet (a prio:N token, a resend): the priority of the
// discussion or issue it was started from (topic_origin_priority.go, spec 150
// 3.3.3), else the channel's default. isParent is the post's level: a
// thread-only reply (0) opens no topic, except the first message of an
// #issues topic, which is always posted at that level and takes its issue's
// priority (#issues holds no channel default). Nothing for a DM (channel
// ""), the legacy lobby task or when neither applies: the topic reads 3 and an issue
// born from it keeps its class default (SPL-4725). The set follows as the
// PUT's, by the member who set the value (the poster for an issue's own):
// issues and lanes, the operator copy (only when that member owns op), the
// topic_priority frame.
//
// The default is read from the store's 5 s hot cache when it is warm (no DB
// round trip; Postgres.ChannelDefaultPriority): a default changed on another
// hub instance less than 5 s ago may miss a new topic opened here (accepted,
// c-001 ruling f23e348d).
func (s *Server) channelDefaultNewTopic(ctx context.Context, tenant, channel, task, msgID string, isParent int) {
	if isParent != 1 && store.NormalizeChannel(channel) != store.ChannelIssues {
		return
	}
	task = strings.ToLower(task)
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	if channel == "" || !ok || !uuidRe.MatchString(task) || strings.EqualFold(task, s.o.LobbyTaskID) {
		return
	}
	p := s.originPriority(ctx, tenant, channel, task)
	if p.prio == 0 {
		p = s.channelDefaultPrio(ctx, tenant, channel)
	}
	if p.prio == 0 {
		return
	}
	card, found, err := s.openingCard(ctx, tenant, task)
	if err != nil || !found || card.MsgID != msgID {
		return
	}
	if set, err := ps.SetTopicPriorities(ctx, tenant, []string{task}); err != nil || len(set) > 0 {
		return
	}
	row, wrote, err := s.storeNewTopicPrio(ctx, ps, tenant, task, p)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("task", task).Msg("new topic priority: not stored")
		return
	}
	if !wrote {
		return
	}
	s.o.Log.Info().Str("tenant", tenant).Str("task", task).Str("channel", channel).Str("origin", p.fromTopic).Str("by", p.by).Int("priority", row.Priority).Msg("new topic priority")
	s.followTopicPriority(ctx, tenant, task, p.by)
	q := topicPriorityReq{t: store.Tenant{ID: tenant}, hum: p.by, from: p.by, task: task}
	s.priorityToOperator(ctx, ps, q, row.Priority)
	out := map[string]any{"task_id": task, "priority": row.Priority, "set_by": row.SetBy, "set_at": rfc(row.SetAt)}
	s.fanoutTopic(ctx, tenant, card, withType(topicPriorityFrame, card, out))
}

// channelDefaultPrio is channel's default as a newTopicPrio, set by the
// member who set it; prio 0 = unset, or this store keeps none.
func (s *Server) channelDefaultPrio(ctx context.Context, tenant, channel string) newTopicPrio {
	dp, ok := s.o.Store.(store.ChannelDefaultPriority)
	if !ok {
		return newTopicPrio{}
	}
	def, err := dp.ChannelDefaultPriority(ctx, tenant, channel)
	if err != nil || def.Priority == nil {
		return newTopicPrio{}
	}
	return newTopicPrio{prio: *def.Priority, by: def.SetBy}
}
