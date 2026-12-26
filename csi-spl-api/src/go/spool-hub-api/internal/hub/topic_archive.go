package hub

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Archive, unarchive and delete a topic card (SPL-983, specs/041
// contracts/topic-archive-v1.md).
//
// The owner, 2026-09-26: "archive and delete a topic or msg in direct msgs
// (aka card with is_parent=1), which if archived will add a soft delete = 1
// and if delete will actually delete not only the parent msg or topic but
// also all of its children".
//
// Who may (CLE-77819, owner 2026-09-30, csitea #spool-hub topic 85597e91:
// "we must have a workspace specific setting for this behaviour .. set the
// default to EVERYONE"):
//   - ARCHIVE / unarchive follows the workspace setting "Who can archive
//     topics" (tenants.topic_archive_policy, rdb 0093): 'everyone' (the
//     default) any member who can read the topic; 'admins' the tenant owner
//     or an admin only; 'starter' the topic's starter plus owner / admin.
//   - DELETE (the card and every child): the author, the tenant owner or an
//     admin - unchanged by the setting (archiveByPolicy governs archive only).
//
// Every route here is a member-session browser route. A box agent archives
// over its own socket instead (box_archive.go, CLE-77869), through the same
// card, store write, frame and setting.

const (
	topicArchivedFrame = "topic_archived"
	topicDeletedFrame  = "topic_deleted"
)

// cardCap is what a resolveCard call must be allowed to do.
type cardCap int

const (
	capRead    cardCap = iota // GET the topic size / confirm dialog (no gate)
	capArchive                // PUT/DELETE archive: the widened rule
	capDelete                 // DELETE topic: author, tenant owner or admin
)

// topicCard is one resolved request on a card: who asks, what the card is,
// and whether the caller may change it. may is the §3.3 author / owner / admin
// rule (delete, move, merge, promote all use it); mayArchive applies the
// workspace "Who can archive topics" setting, for archive / unarchive only
// (CLE-77819).
type topicCard struct {
	t          store.Tenant
	from       string // the caller's v:1 id, as editorID resolves it
	m          store.EditableMessage
	st         store.CardState
	ownTask    string // the card's task, or "" for a lobby card (store.TopicArchive)
	anchor     bool   // m stands for a topic whose card is past retention (SPL-7775)
	may        bool   // author, tenant owner or admin (spec §3.3)
	mayArchive bool   // archive per tenants.topic_archive_policy (CLE-77819)
}

// resolveCard runs contract §1 in order. need != capRead adds billing,
// notes.send and the capability gate. ok=false means it answered.
func (s *Server) resolveCard(w http.ResponseWriter, r *http.Request, need cardCap) (topicCard, bool) {
	var c topicCard
	hum, ok := s.cardCaller(w, r, need, &c)
	ok = ok && s.cardLookup(w, r, &c) && s.messageDoor(w, r, c.t.ID, c.m) &&
		s.cardOpening(w, need, &c) && s.cardAllowed(w, r, need, hum, &c)
	return c, ok
}

// cardCaller is who may ask: the member session (c.t, c.from), billing on a
// mutation, then the rbac permit. It returns the caller's hum id.
func (s *Server) cardCaller(w http.ResponseWriter, r *http.Request, need cardCap, c *topicCard) (string, bool) {
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return "", false
	}
	c.t = t
	from, ok := s.editorID(r, t.ID)
	if !ok || hum == "" {
		writeForbidden(w, rbac.NotesSend, "archiving or deleting a topic needs a signed-in member session")
		return "", false
	}
	c.from = from
	perm := rbac.TopicsRead
	if need != capRead {
		if !billing.AllowsWrite(t.BillingStatus) {
			writeUnpaid(w)
			return "", false
		}
		perm = rbac.NotesSend
	}
	return hum, s.permit(w, r, t.ID, hum, perm)
}

// cardLookup is which message it is: the msg_id shape, then GetEditable and
// CardState (c.m, c.st).
func (s *Server) cardLookup(w http.ResponseWriter, r *http.Request, c *topicCard) bool {
	id := strings.ToLower(r.PathValue("msg_id"))
	if !uuidRe.MatchString(id) {
		writeErr(w, http.StatusBadRequest, "bad_json", "msg_id must be a UUID")
		return false
	}
	now := s.o.Now()
	m, err := s.o.Store.GetEditable(r.Context(), c.t.ID, id, now)
	if err == nil {
		c.st, err = s.o.Store.CardState(r.Context(), c.t.ID, id, now)
	}
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return false
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", id).Msg("topic card lookup")
		writeErr(w, http.StatusInternalServerError, "internal", "message unavailable")
		return false
	}
	c.m = m
	return true
}

// cardOpening holds the message to a topic's opening card (not_a_card) that
// is no issue's discussion (issue_topic), and sets c.ownTask. A topic whose
// card is past retention is archived, unarchived and sized on its anchor
// (SPL-7775, store.CardState.Anchor); a delete still needs the card.
func (s *Server) cardOpening(w http.ResponseWriter, need cardCap, c *topicCard) bool {
	lobby := s.o.LobbyTaskID != "" && c.m.TaskID == s.o.LobbyTaskID
	c.anchor = c.st.Anchor && !lobby && need != capDelete
	if !c.anchor && (c.st.IsParent != 1 || (!lobby && !c.st.FirstOfTask)) {
		writeErr(w, http.StatusConflict, "not_a_card", "only a topic's opening card can be archived or deleted")
		return false
	}
	if !lobby {
		c.ownTask = c.m.TaskID
	}
	if c.st.IssueTopic {
		writeErr(w, http.StatusConflict, "issue_topic", "an issue's discussion is archived with its issue, not here")
		return false
	}
	return true
}

// cardAllowed is the capability gate: c.may and c.mayArchive, then the 403
// the need asks for.
func (s *Server) cardAllowed(w http.ResponseWriter, r *http.Request, need cardCap, hum string, c *topicCard) bool {
	author := c.m.FromID
	if c.anchor { // the starter's card is gone: the tenant owner or an admin only
		author = ""
	}
	c.may = s.mayChangeTopic(r.Context(), c.t.ID, hum, c.from, author)
	// Archive follows the workspace "Who can archive topics" setting
	// (CLE-77819); delete keeps the narrower c.may rule.
	c.mayArchive = s.mayArchiveByPolicy(r.Context(), c.t.ID, hum, s.archivePolicy(c.t), c.may)
	switch need {
	case capArchive:
		if !c.mayArchive {
			writeErr(w, http.StatusForbidden, "not_allowed", "this workspace does not let you archive this topic")
			return false
		}
	case capDelete:
		if !c.may {
			writeErr(w, http.StatusForbidden, "not_allowed", "only the author, the tenant owner or an admin may do this")
			return false
		}
	}
	return true
}

// mayArchiveByPolicy applies "Who can archive topics" (CLE-77819). stored is
// the tenant's tenants.topic_archive_policy ("" = everyone). change is the
// author/owner/admin result (c.may): the starter policy is exactly it; admins
// drops the author; everyone lets any reader-member through (resolveCard has
// already gated the read door and notes.send).
func (s *Server) mayArchiveByPolicy(ctx context.Context, tenant, hum, stored string, change bool) bool {
	switch store.EffectiveArchivePolicy(stored) {
	case store.ArchivePolicyAdmins:
		a, err := s.access(ctx, hum, tenant)
		return err == nil && (a.TenantOwner || a.Has(rbac.Admin))
	case store.ArchivePolicyStarter:
		return change
	default: // everyone
		return true
	}
}

// mayChangeTopic is spec §3.3: the card's author, the tenant owner or an
// admin. The author test is the edit path's (from_id = the caller's v:1 id).
// It gates DELETE (and move / merge / promote); ARCHIVE runs it through the
// workspace policy instead (mayArchiveByPolicy).
func (s *Server) mayChangeTopic(ctx context.Context, tenant, hum, from, author string) bool {
	if from != "" && from == author {
		return true
	}
	a, err := s.access(ctx, hum, tenant)
	return err == nil && (a.TenantOwner || a.Has(rbac.Admin))
}

// PUT (archive) and DELETE (unarchive) /v1/messages/{msg_id}/archive.
func (s *Server) handleArchiveTopic(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	c, ok := s.resolveCard(w, r, capArchive)
	if !ok {
		return
	}
	archive := r.Method == http.MethodPut
	st, err := s.archiveCard(r.Context(), c.t.ID, c.m, c.from, c.ownTask, archive, c.anchor)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", c.m.MsgID).Msg("archive store")
		writeErr(w, http.StatusInternalServerError, "internal", "archive not stored")
		return
	}
	writeJSON(w, http.StatusOK, archivedBody(c.m, st))
}

// archiveCard archives (or unarchives) a topic's opening card m by from and
// runs what follows an archive: the pause lifted first (spec 179 7.2), the
// topic's loops paused, the frame, the flow counts and the linked issues
// (SPL-5284). The archive route and Close / Discard (topic_close.go) share
// it. A store error has changed nothing after the pause. anchor: m is the
// anchor of ownTask, whose card is past retention (SPL-7775, storeArchive).
func (s *Server) archiveCard(ctx context.Context, tenant string, m store.EditableMessage, from, ownTask string, archive, anchor bool) (store.CardState, error) {
	if archive && ownTask != "" {
		s.pauseBeforeArchive(ctx, tenant, m, from) // spec 179 7.2, topic_pause.go
	}
	now := s.o.Now().UTC().Truncate(time.Second)
	st, err := s.storeArchive(ctx, tenant, anchorTask(anchor, ownTask), m.MsgID, from, now, archive)
	if err != nil {
		return st, err
	}
	s.o.Log.Info().Str("tenant", tenant).Str("msg_id", m.MsgID).Str("by", from).Bool("archived", archive).Msg("topic archive")
	if archive {
		s.pauseTopicLoops(ctx, tenant, from, ownTask)
	}
	s.archiveTopicAsks(ctx, tenant, m, from, archive) // SPL-7075
	s.fanoutTopic(ctx, tenant, m, withType(topicArchivedFrame, m, archivedBody(m, st)))
	s.pushFlowCountsAll(ctx, tenant)
	s.afterIssueFollow(ctx, tenant, from, st.Followed) // SPL-5284
	return st, nil
}

func archivedBody(m store.EditableMessage, st store.CardState) map[string]any {
	out := map[string]any{"msg_id": m.MsgID, "task_id": m.TaskID, "archived": !st.ArchivedAt.IsZero()}
	if !st.ArchivedAt.IsZero() {
		out["archived_at"], out["archived_by"] = rfc(st.ArchivedAt), st.ArchivedBy
	}
	return out
}

// withType is body as a frame: the type and the card's channel added.
func withType(typ string, m store.EditableMessage, body map[string]any) map[string]any {
	f := map[string]any{"type": typ}
	for k, v := range body {
		f[k] = v
	}
	if m.Channel != "" {
		f["channel"] = m.Channel
	}
	return f
}

// DELETE /v1/messages/{msg_id}/topic: the card and every child, one
// transaction (store.DeleteTopic).
func (s *Server) handleDeleteTopic(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	c, ok := s.resolveCard(w, r, capDelete)
	if !ok || !s.topicTreeOpenDoor(w, r, c.t.ID, c.m, c.ownTask) { // SPL-4993
		return
	}
	set, err := s.o.Store.DeleteTopic(r.Context(), c.t.ID, c.m.MsgID, c.ownTask, c.from, s.o.Now())
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "too_deep", "this topic nests deeper than a delete will walk")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", c.m.MsgID).Msg("topic delete store")
		writeErr(w, http.StatusInternalServerError, "internal", "delete not stored")
		return
	}
	s.o.Log.Info().Str("tenant", c.t.ID).Str("msg_id", c.m.MsgID).Str("by", c.from).Int("rows", len(set.MsgIDs)).Msg("topic deleted")
	s.dropTopicLoops(r.Context(), c.t.ID, append([]string{c.ownTask}, set.TaskIDs...)...)
	out := map[string]any{"msg_id": c.m.MsgID, "task_id": c.m.TaskID, "deleted": len(set.MsgIDs),
		"msg_ids": set.MsgIDs, "task_ids": set.TaskIDs}
	s.fanoutTopic(r.Context(), c.t.ID, c.m, withType(topicDeletedFrame, c.m, out))
	s.afterIssueFollow(r.Context(), c.t.ID, c.from, set.Followed) // SPL-5284
	writeJSON(w, http.StatusOK, out)
}

// GET /v1/view/messages/{msg_id}/topic: the confirm dialog's reply count and
// what the caller may do (contract §3).
func (s *Server) handleViewTopicSize(w http.ResponseWriter, r *http.Request) {
	r = r.WithContext(store.WithMemo(r.Context()))
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	c, ok := s.resolveCard(w, r, capRead)
	if !ok {
		return
	}
	set, err := s.o.Store.TopicOf(r.Context(), c.t.ID, c.m.MsgID, c.ownTask)
	if err != nil {
		s.o.Log.Error().Err(err).Str("msg_id", c.m.MsgID).Msg("topic size")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return
	}
	closed, err := s.topicClosed(r.Context(), c.t.ID, append([]string{c.m.MsgID, c.m.TaskID}, set.TaskIDs...)...)
	if err != nil {
		s.o.Log.Error().Err(err).Str("msg_id", c.m.MsgID).Msg("topic size archive check")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return
	}
	out := archivedBody(c.m, c.st)
	out["replies"], out["task_ids"], out["can_delete"], out["can_archive"] = set.Replies(), set.TaskIDs, c.may && !closed, c.mayArchive
	writeJSON(w, http.StatusOK, out)
}

// GET /v1/view/archived (contract §5): the archived cards the caller may
// read, newest archived first.
func (s *Server) handleViewArchived(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	w.Header().Set("Cache-Control", "no-store")
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "archive unavailable")
		return
	}
	if !s.permit(w, r, t.ID, hum, rbac.TopicsRead) {
		return
	}
	q := store.ArchivedQuery{Limit: viewLimit(r) + 1, Now: s.o.Now()}
	if hum != "" {
		mine, err := s.readerChannels(r.Context(), t.ID, hum)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "archive unavailable")
			return
		}
		q.Reader, q.ReaderChannels = hum, mine
	}
	if c := r.URL.Query().Get("before"); c != "" {
		at, id, err := decCursor(c)
		if err != nil {
			writeErr(w, http.StatusBadRequest, "bad_cursor", "before is not a cursor from this API")
			return
		}
		q.BeforeAt, q.BeforeID = at, id
	}
	cards, err := s.o.Store.ArchivedCards(r.Context(), t.ID, q)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("archived cards")
		writeErr(w, http.StatusInternalServerError, "internal", "archive unavailable")
		return
	}
	var next *string
	if len(cards) == q.Limit {
		cards = cards[:q.Limit-1]
		c := encCursor(cards[len(cards)-1].ArchivedAt, cards[len(cards)-1].MsgID)
		next = &c
	}
	ids, own, rows := make([]string, len(cards)), make([]string, len(cards)), make([]store.ViewMsg, len(cards))
	for i, c := range cards {
		ids[i], rows[i] = c.MsgID, c.ViewMsg
		if s.o.LobbyTaskID == "" || c.TaskID != s.o.LobbyTaskID {
			own[i] = c.TaskID
		}
	}
	replies, err := s.o.Store.TopicReplies(r.Context(), t.ID, ids, own)
	if err == nil && len(ids) > 0 {
		var react map[string][]store.StoredReaction
		if react, err = s.o.Store.ReactionsFor(r.Context(), t.ID, ids); err == nil {
			views := viewMsgs(rows, react)
			out := make([]map[string]any, len(cards))
			for i, c := range cards {
				out[i] = map[string]any{"message": views[i], "msg_id": c.MsgID, "task_id": c.TaskID,
					"archived_at": rfc(c.ArchivedAt), "archived_by": c.ArchivedBy, "replies": replies[c.MsgID],
					"can_delete": false} // SPL-4993: unarchive first
				if c.Channel != "" {
					out[i]["channel"] = c.Channel
				}
			}
			writeJSON(w, http.StatusOK, map[string]any{"cards": out, "next": next})
			return
		}
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("archived replies")
		writeErr(w, http.StatusInternalServerError, "internal", "archive unavailable")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"cards": []any{}, "next": next})
}

// fanoutTopic sends frame to every browser socket that was shown the card
// (the audience of 032's fanoutDeleted).
func (s *Server) fanoutTopic(ctx context.Context, tenant string, m store.EditableMessage, frame map[string]any) {
	p := parties{m.FromID, m.FromBox, m.ToID, m.ToBox}
	members := s.channelMemberSet(ctx, tenant, m.Channel)
	s.mu.Lock()
	var targets []*wuiConn
	for c := range s.wui {
		if c.tenant == tenant && (c.wants(m.TaskID, m.Channel, p, members) || c.wants(m.MsgID, m.Channel, p, members)) {
			targets = append(targets, c)
		}
	}
	s.mu.Unlock()
	if len(targets) == 0 {
		return
	}
	b, err := encodeFrame(frame)
	if err != nil {
		return
	}
	for _, c := range targets {
		c.writeRaw(ctx, b) //nolint:errcheck
	}
}

// topicPreflight answers CORS preflight for the archive and topic routes.
// No new request header (a new header is a new preflight; see 032).
func (s *Server) topicPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "PUT, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}
