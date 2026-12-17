package hub

import (
	"context"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The per-member Flow (spec 062, contract
// specs/062-flow-per-user-counts/contracts/flow-v1.md). The owner, t1
// 25826b7b: "facebook like numbering on top of the flow pane, and that flow
// page to show ONLY the flow events relevant to that user". The store
// decides relevance when a line is stored (store/flow_postgres.go); the hub
// serves the page and the counts (GET /v1/view/flow) and pushes a `flow`
// frame to the member's sockets on every hub process: when a line gives
// them an event (fanoutFlow), and when their marks move (pushFlowCounts).

const (
	flowLimitDefault = 30
	flowTextMax      = 90 // characters of the body an entry carries
)

// wireFlowEvent is the thin entry (contract 2.1): never the envelope.
type wireFlowEvent struct {
	MsgID        string  `json:"msg_id"`
	Cursor       string  `json:"cursor"`
	ReceivedAt   string  `json:"received_at"`
	Kind         string  `json:"kind"`
	Unread       bool    `json:"unread"`
	From         string  `json:"from"`
	FromBox      string  `json:"from_box"`
	To           string  `json:"to"`
	ToBox        string  `json:"to_box"`
	TypedBy      string  `json:"typed_by,omitempty"`
	Channel      *string `json:"channel"`
	TaskID       string  `json:"task_id"`
	ParentTaskID string  `json:"parent_task_id,omitempty"`
	Text         string  `json:"text"`
	Files        int     `json:"files"`
	Hidden       bool    `json:"hidden,omitempty"` // specs/077 T016: a moderator's read of a hidden message
}

func wireFlow(e store.FlowEvent) wireFlowEvent {
	w := wireFlowEvent{MsgID: e.MsgID, Cursor: encCursor(e.At, e.MsgID), ReceivedAt: rfc(e.At), Kind: e.Kind,
		Unread: e.Unread, From: e.FromID, FromBox: e.FromBox, To: e.ToID, ToBox: e.ToBox, TypedBy: e.TypedBy,
		TaskID: e.TaskID, ParentTaskID: e.ParentTaskID, Text: flowText(e.Body), Files: e.Files}
	if e.Channel != "" {
		ch := e.Channel
		w.Channel = &ch
	}
	return w
}

// flowText is the body on one line, at most flowTextMax characters; a cut
// ends in an ellipsis.
func flowText(body string) string {
	line := strings.Join(strings.Fields(body), " ")
	if utf8.RuneCountInString(line) <= flowTextMax {
		return line
	}
	r := []rune(line)
	return strings.TrimRight(string(r[:flowTextMax-1]), " ") + "…"
}

func (s *Server) flowStore() (store.FlowEvents, bool) {
	fe, ok := s.o.Store.(store.FlowEvents)
	return fe, ok
}

// flowQuery parses GET /v1/view/flow's query (contract section 2).
func flowQuery(r *http.Request) (store.FlowQuery, bool) { return flowQueryOf(r.URL.Query()) }

// flowQueryOf parses a flow query: the route's, or a flow_read frame's.
func flowQueryOf(v url.Values) (store.FlowQuery, bool) {
	q := store.FlowQuery{Limit: flowLimitDefault, Kind: v.Get("kind")}
	switch q.Kind {
	case "", store.FlowMention, store.FlowReply, store.FlowDM, store.FlowBlocked, store.FlowReady:
	case store.FlowRelease:
		if v.Get("fold") != "day" {
			return q, false
		}
	default:
		return q, false
	}
	if l := v.Get("limit"); l != "" {
		n, err := strconv.Atoi(l)
		if err != nil || n < 1 || n > store.FlowMaxPage {
			return q, false
		}
		q.Limit = n
	}
	if b := v.Get("before"); b != "" {
		at, id, err := decCursor(b)
		if err != nil || !uuidRe.MatchString(id) {
			return q, false
		}
		q.BeforeAt, q.BeforeID = at, id
	}
	if v.Get("counts_only") == "true" {
		q.Limit = 0
	}
	return q, true
}

// handleViewFlow is GET /v1/view/flow: the member's page and counts in one
// store round trip; ?member= reads another member's (flow_member.go). The
// moderation and the box lock stay the viewer's (hum): the store leaves a
// line of a box locked to someone else out of the events, the folded lines,
// the counts, unread and keys (q.Hidden; spec 130 section 3.1).
func (s *Server) handleViewFlow(w http.ResponseWriter, r *http.Request) {
	r = r.WithContext(store.WithMemo(r.Context()))
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return
	}
	if hum == "" {
		writeForbidden(w, rbac.TopicsRead, "the flow needs a signed-in member session")
		return
	}
	target, ok := s.flowTarget(w, r, t.ID, hum) // spec 130 section 3.1: ?member=
	if !ok {
		return
	}
	fe, ok := s.flowStore()
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "flow unavailable")
		return
	}
	q, valid := flowQuery(r)
	if !valid {
		writeErr(w, http.StatusBadRequest, "bad_query", "limit 1..50; kind mention|reply|dm|blocked|ready (release with fold=day); before a cursor")
		return
	}
	lv, err := s.lockViewFor(r.Context(), t.ID, hum)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "flow unavailable")
		return
	}
	q.Tenant, q.Member, q.Now, q.Lobby, q.Hidden = t.ID, target, s.o.Now(), s.o.LobbyTaskID, flowHiddenBoxes(lv.locks, hum)
	if r.URL.Query().Get("fold") == "day" && q.Limit > 0 {
		s.writeFlowFold(w, r, q, hum)
		return
	}
	p, err := fe.FlowRead(r.Context(), q)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("flow read")
		writeErr(w, http.StatusInternalServerError, "internal", "flow unavailable")
		return
	}
	mod, err := s.moderation(r.Context(), t.ID, hum)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "flow unavailable")
		return
	}
	body := map[string]any{"counts": p.Counts, "unread": p.Unread, "keys": wireFlowKeys(p.Keys)}
	if r.URL.Query().Get("counts_only") != "true" {
		events := make([]wireFlowEvent, 0, len(p.Events))
		for _, e := range p.Events {
			if !mod.drops(e.MsgID) && !lv.hiddenByLock(e.FromBox, e.ToBox) { // specs/077 T016; the box owner lock (row B5)
				ev := wireFlow(e)
				ev.Hidden = mod.marks(e.MsgID)
				events = append(events, ev)
			}
		}
		next := ""
		if p.More && len(p.Events) > 0 {
			last := p.Events[len(p.Events)-1]
			next = encCursor(last.At, last.MsgID)
		}
		body["events"], body["next"] = events, next
	}
	// No Cache-Control of its own: etagViews tags it `private, no-cache`, so
	// a repeat read of an unchanged flow is a 304 with no body (perf r4 G11).
	writeJSON(w, http.StatusOK, body)
}

// flowHiddenBoxes is the boxes of locks (tenantLocks, or a lockView's) that
// member does not own: FlowQuery.Hidden. nil when none.
func flowHiddenBoxes(locks map[string]*store.BoxLock, member string) []string {
	var out []string
	for b, l := range locks {
		if !l.IsOwner(member) {
			out = append(out, b)
		}
	}
	slices.Sort(out)
	return out
}

// wireFlowKeys is store.FlowKeys on the wire, {} when none: the WUI renders
// every row's unread and each section's total from it (owner, t1 77540e6f).
func wireFlowKeys(keys map[string]int) map[string]int {
	if keys == nil {
		return map[string]int{}
	}
	return keys
}

// flowFrame is the `flow` WS frame (contract section 4).
func flowFrame(counts, unread store.FlowCounts, keys map[string]int, ev *store.FlowEvent) map[string]any {
	f := map[string]any{"type": "flow", "counts": counts, "unread": unread, "keys": wireFlowKeys(keys), "event": nil}
	if ev != nil {
		f["event"] = wireFlow(*ev)
	}
	return f
}

// flowSockets is the browser sockets this process holds per member of
// tenant, for the members who can get a flow event (human seats), minus skip.
func (s *Server) flowSockets(tenant string, skip ...string) map[string][]*wuiConn {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]*wuiConn{}
	for c := range s.wui {
		if c.tenant != tenant || c.member == "" || !store.IsFlowMember(c.member) || containsID(skip, c.member) {
			continue
		}
		out[c.member] = append(out[c.member], c)
	}
	return out
}

func containsID(xs []string, x string) bool {
	for _, v := range xs {
		if v != "" && v == x {
			return true
		}
	}
	return false
}

// fanoutFlow pushes the event a stored line gave each member with a socket
// here, with their fresh counts: one store round trip, and none when no
// other member of the tenant has a socket on this process (the author never
// gets an event). A member a box owner lock hides a box from gets their
// counts re-read cut by it (flowCutCounts). Called from fanoutWUI on every
// process.
func (s *Server) fanoutFlow(ctx context.Context, row store.Message) {
	fe, ok := s.flowStore()
	if !ok {
		return
	}
	socks := s.flowSockets(row.TenantID, row.FromID, row.TypedBy)
	s.dropSystemFencedFlow(ctx, row.TenantID, socks) // SPL-8295 R7 W2: the event carries the line's text
	if len(socks) == 0 {
		return
	}
	members := make([]string, 0, len(socks))
	p := parties{row.FromID, row.FromBox, row.ToID, row.ToBox}
	for m := range socks {
		if !s.locks.hides(row.TenantID, m, p) { // the box owner lock (path 4, row B5)
			members = append(members, m)
		}
	}
	if len(members) == 0 {
		return
	}
	go func() {
		ctx := context.WithoutCancel(ctx)
		pushes, err := fe.FlowFanout(ctx, row.TenantID, row.MsgID, members, s.o.Now(), s.o.LobbyTaskID)
		if err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", row.TenantID).Str("msg_id", row.MsgID).Msg("flow fan-out")
			return
		}
		locks, err := s.tenantLocks(ctx, row.TenantID)
		if err != nil {
			return // fail closed: no counts that may hold a locked box's lines
		}
		for member, p := range pushes {
			if !s.flowCutCounts(ctx, fe, row.TenantID, member, locks, &p) {
				continue
			}
			writeFlowFrame(ctx, socks[member], flowFrame(p.Counts, p.Unread, p.Keys, &p.Event))
		}
	}()
}

// flowCutCounts replaces p's counts with member's counts cut by the boxes
// locks hide from them: FlowFanout's counts are not cut per box. false when
// that read fails (send nothing).
func (s *Server) flowCutCounts(ctx context.Context, fe store.FlowEvents, tenant, member string, locks map[string]*store.BoxLock, p *store.FlowPush) bool {
	hidden := flowHiddenBoxes(locks, member)
	if len(hidden) == 0 {
		return true
	}
	c, err := fe.FlowRead(ctx, store.FlowQuery{Tenant: tenant, Member: member, Now: s.o.Now(), Lobby: s.o.LobbyTaskID, Hidden: hidden})
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("flow fan-out counts")
		return false
	}
	p.Counts, p.Unread, p.Keys = c.Counts, c.Unread, c.Keys
	return true
}

// flowMarkWake reads the WUI-wake key of "member's marks moved" (store
// SaveReadMarks announces it): "f:<member>", never a msg id.
func flowMarkWake(key string) (string, bool) { return strings.CutPrefix(key, "f:") }

// pushFlowCountsAll sends every member with a socket here a counts-only
// flow frame, off the request: an archived topic's lines leave the unread
// counts (owner, t1 56b8cc17) on the open screens, not only the next read.
func (s *Server) pushFlowCountsAll(ctx context.Context, tenant string) {
	socks := s.flowSockets(tenant)
	if len(socks) == 0 {
		return
	}
	ctx = context.WithoutCancel(ctx)
	go func() {
		for member := range socks {
			s.pushFlowCounts(ctx, tenant, member)
		}
	}()
}

// pushFlowCounts sends member's sockets here a counts-only flow frame, cut
// by the boxes a box owner lock hides from member.
func (s *Server) pushFlowCounts(ctx context.Context, tenant, member string) {
	fe, ok := s.flowStore()
	if !ok {
		return
	}
	socks := s.flowSockets(tenant)[member]
	if len(socks) == 0 {
		return
	}
	lv, err := s.lockViewFor(ctx, tenant, member)
	if err != nil {
		return // fail closed, as the read
	}
	p, err := fe.FlowRead(ctx, store.FlowQuery{Tenant: tenant, Member: member, Now: s.o.Now(), Lobby: s.o.LobbyTaskID, Hidden: flowHiddenBoxes(lv.locks, member)})
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("flow counts push")
		return
	}
	writeFlowFrame(ctx, socks, flowFrame(p.Counts, p.Unread, p.Keys, nil))
}

// writeFlowFrame writes one member's flow frame to each of its sockets,
// encoded once, not once per socket (perf round 7, p7-01).
func writeFlowFrame(ctx context.Context, socks []*wuiConn, frame map[string]any) {
	if len(socks) == 0 {
		return
	}
	b, err := encodeFrame(frame)
	if err != nil {
		return
	}
	for _, c := range socks {
		c.writeRaw(ctx, b) //nolint:errcheck
	}
}
