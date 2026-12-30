package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// A box agent archives, or unarchives, a topic by its task id (CLE-77869,
// owner 2026-10-01: "archive the discussion" of a closed ops topic, from an
// operator action, do_spl_topic_archive). It is the box twin of the browser's
// PUT/DELETE /v1/messages/{card}/archive: the same card (the task's opening
// card, store.TaskCard), the same store write (SetArchived), the same
// topic_archived frame to the open browsers, and the same workspace setting
// "Who can archive topics" (CLE-77819), read for a box as:
//   - everyone (the default): a box that can read the card - it sent it, it
//     is addressed to it, or the hub delivered it there (the tail rule,
//     BoxTaskEnvelopes) - or whose acting agent is a member of the card's
//     channel (boxMemberReadsCard), and nothing else;
//   - starter: only the box that sent the card;
//   - admins: never a box (a box is not a tenant admin).
// An issue's discussion and the lobby keep their own lifecycle, as in the
// browser route. archived_by is the acting agent, one this box announced.

// onArchive answers an archive frame.
func (s *Server) onArchive(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "an archive frame needs msg_id (a UUID) to pair the reply")
		return
	}
	out, ae := s.boxArchive(ctx, x, f)
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TArchive, MsgID: id, TaskID: f.TaskID, ArchiveOp: f.ArchiveOp, Archive: raw}) //nolint:errcheck
}

// boxArchive resolves and gates the topic, then writes the flag.
func (s *Server) boxArchive(ctx context.Context, x *session, f wire.Frame) (map[string]any, *issueErr) {
	task := f.TaskID
	if !uuidRe.MatchString(task) || task != strings.ToLower(task) {
		return nil, &issueErr{http.StatusBadRequest, "bad_frame", "an archive frame needs task_id, the topic's lowercase UUID"}
	}
	if f.ArchiveOp != "archive" && f.ArchiveOp != "unarchive" {
		return nil, &issueErr{http.StatusBadRequest, "bad_frame", "archive_op must be archive or unarchive"}
	}
	if detail := senderRefusal(x, f.As); detail != "" {
		return nil, &issueErr{http.StatusForbidden, TokenFromNotAnnounced, detail}
	}
	t, err := s.o.Store.GetTenant(ctx, x.tenant)
	if err != nil {
		return nil, &issueErr{http.StatusInternalServerError, "internal", "tenant unavailable"}
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		return nil, &issueErr{billing.HTTPUnpaid, billing.TokenUnpaid, "tenant billing is unpaid"}
	}
	if s.o.LobbyTaskID != "" && task == s.o.LobbyTaskID {
		return nil, &issueErr{http.StatusConflict, "not_a_card", "the lobby is one task of many cards: archive a lobby card from the WUI"}
	}
	now := s.o.Now()
	card, m, anchor, err := s.boxTopicCard(ctx, x.tenant, task, now)
	switch {
	case errors.Is(err, store.ErrNotFound):
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such topic"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg("box archive lookup")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "topic unavailable"}
	}
	// The read door: a topic this box cannot read answers as absent.
	if !s.boxReadsCard(ctx, x, m) && !s.boxMemberReadsCard(ctx, x, f.As, task, card) {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such topic"}
	}
	if card.IssueTopic {
		return nil, &issueErr{http.StatusConflict, "issue_topic", "an issue's discussion is archived with its issue, not here"}
	}
	if !boxMayArchive(t.TopicArchivePolicy, m, x.box) || (anchor && store.EffectiveArchivePolicy(t.TopicArchivePolicy) == store.ArchivePolicyStarter) {
		return nil, &issueErr{http.StatusForbidden, "not_allowed", "this workspace does not let " + x.box + " archive this topic"}
	}
	archive := f.ArchiveOp == "archive"
	if archive {
		s.pauseBeforeArchive(ctx, x.tenant, m, f.As) // spec 179 7.2, topic_pause.go
	}
	st, err := s.storeArchive(ctx, x.tenant, anchorTask(anchor, task), m.MsgID, f.As, now.UTC().Truncate(time.Second), archive)
	switch {
	case errors.Is(err, store.ErrNotFound):
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such topic"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", m.MsgID).Msg("box archive store")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "archive not stored"}
	}
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("msg_id", m.MsgID).Str("by", f.As).Bool("archived", archive).Msg("topic archive by box")
	if archive {
		s.pauseTopicLoops(ctx, x.tenant, f.As, task)
	}
	s.archiveTopicAsks(ctx, x.tenant, m, archive)
	out := archivedBody(m, st)
	s.fanoutTopic(ctx, x.tenant, m, withType(topicArchivedFrame, m, out))
	s.afterIssueFollow(ctx, x.tenant, f.As, st.Followed) // SPL-5284
	return out, nil
}

// boxTopicCard is the row that stands for the topic: its opening card, else,
// when the card is past retention, its anchor (SPL-7775, store.TaskAnchor;
// anchor = true). The read door and the setting then ask about that row,
// except that under "starter" an anchor is refused: the starter's card is
// gone, and a replier is no starter.
func (s *Server) boxTopicCard(ctx context.Context, tenant, task string, now time.Time) (store.TaskCard, store.EditableMessage, bool, error) {
	anchor := false
	card, err := s.o.Store.TaskCard(ctx, tenant, task, now)
	if errors.Is(err, store.ErrNotFound) {
		card, err = s.o.Store.TaskAnchor(ctx, tenant, task, now)
		anchor = true
	}
	var m store.EditableMessage
	if err == nil {
		m, err = s.o.Store.GetEditable(ctx, tenant, card.MsgID, now)
	}
	return card, m, anchor, err
}

// anchorTask is storeArchive's anchorTask: task when the row is its anchor.
func anchorTask(anchor bool, task string) string {
	if anchor {
		return task
	}
	return ""
}

// storeArchive writes the flag: on the card (anchorTask "", SetArchived),
// or on the anchor of anchorTask, whose unarchive clears every archived row
// of that task (SetTopicArchived, SPL-7775).
func (s *Server) storeArchive(ctx context.Context, tenant, anchorTask, msgID, by string, at time.Time, archive bool) (store.CardState, error) {
	if anchorTask != "" {
		return s.o.Store.SetTopicArchived(ctx, tenant, anchorTask, msgID, by, at, archive)
	}
	return s.o.Store.SetArchived(ctx, tenant, msgID, by, at, archive)
}

// boxReadsCard is the tail rule on the card: this box sent it, it is
// addressed to it, or the hub delivered it there.
func (s *Server) boxReadsCard(ctx context.Context, x *session, m store.EditableMessage) bool {
	if m.FromBox == x.box || m.ToBox == x.box {
		return true
	}
	st, err := s.o.Store.DeliveryState(ctx, x.tenant, m.MsgID, x.box)
	return err == nil && st != ""
}

// boxMemberReadsCard is the channel half of the read door (SPL-3965): agent
// as, seated on this box, is a member of the channel the card is stored in,
// so every post in it is delivered to it and it may post in the topic. The
// tail rule alone missed a card opened before the box was seated: a prd
// topic whose card reached only a retired desk box answered not_found to
// the member desks that had posted in it. A DM card (no channel), the issue
// discussions, a topic in a private scope (spec 144) and an agent dedicated
// to another scope never read this way; a store that cannot say so fails
// closed. The tenant is the session's, so no other tenant is read.
func (s *Server) boxMemberReadsCard(ctx context.Context, x *session, as, task string, card store.TaskCard) bool {
	ch := store.NormalizeChannel(card.Channel)
	if ch == "" || store.ChannelHidden(ch) {
		return false
	}
	members, err := s.o.Store.ChannelMembers(ctx, x.tenant, ch)
	if err != nil || !slices.Contains(members[x.box], as) {
		return false
	}
	return s.seatReadsTopic(ctx, x.tenant, x.box, as, task, ch)
}

// seatReadsTopic is the rest of the channel half for agent as, already a
// member of channel ch on box: the topic is in no private scope and the agent
// is dedicated to no other scope. A store that cannot say so fails closed.
func (s *Server) seatReadsTopic(ctx context.Context, tenant, box, as, task, ch string) bool {
	ds, ok := s.o.Store.(store.DedicatedStore)
	if !ok {
		return false
	}
	if private, err := ds.IsPrivateScope(ctx, tenant, store.ScopeTopic, task); err != nil || private {
		return false
	}
	return s.seatServesChannel(ctx, tenant, box, as, ch)
}

// seatServesChannel: agent as on box is dedicated to no scope but channel ch.
// The agent search asks it for a channel's files (searchBoxOf).
func (s *Server) seatServesChannel(ctx context.Context, tenant, box, as, ch string) bool {
	ds, ok := s.o.Store.(store.DedicatedStore)
	if !ok {
		return false
	}
	b, err := ds.GetDedicatedBinding(ctx, tenant, as, box)
	if errors.Is(err, store.ErrNotFound) {
		return true
	}
	return err == nil && b.ScopeType == store.ScopeChannel && b.ScopeID == ch
}

// boxMemberReadsFile is the channel half of the FILE door (SPL-5521), the
// card's rule above applied to a file: a box that seats an agent of the
// channel a carrier was posted in reads its file. The back-fill (SPL-987)
// hands a newly seated box the channel's earlier posts, files[] and all,
// with no delivery row, so the delivery rule alone answered not_found to the
// very box holding the post: a prd picture posted into a new channel a
// second before its agents were invited could not be fetched by them. It
// admits only what the back-fill would have handed the box: the channel's
// agents hear (SPL-1684 / SPL-2423), its box pins and the topic's admit the
// box (spec 164 5.3, 11.3) and the box's lock admits the carrier's sender (spec 025 B3). A lock
// or pin that cannot be read refuses (fail closed).
func (s *Server) boxMemberReadsFile(ctx context.Context, tenant, fileID, box string, now time.Time) (bool, error) {
	carriers, err := s.o.Store.FileChannelCarriers(ctx, tenant, fileID, now)
	if err != nil || len(carriers) == 0 {
		return false, err
	}
	lock, err := s.boxLock(ctx, tenant, box)
	if err != nil {
		return false, nil
	}
	members := map[string]map[string][]string{} // nil value = the box may not read the channel
	for _, c := range carriers {
		ch := store.NormalizeChannel(c.Channel)
		if ch == "" || store.ChannelHidden(ch) {
			continue
		}
		if ok, _, _, _ := lockAdmits(lock, c.FromBox, c.FromID); !ok {
			continue
		}
		if _, read := members[ch]; !read {
			if members[ch], err = s.fileChannelSeats(ctx, tenant, ch); err != nil {
				return false, err
			}
		}
		for _, as := range members[ch][box] {
			if !s.seatReadsTopic(ctx, tenant, box, as, c.TaskID, ch) {
				continue
			}
			if allowed, err := s.channelBoxAllowed(ctx, tenant, ch, box, c.TaskID); err == nil && allowed { // unreadable = refused
				return true, nil
			}
			break // the carrier's pins say no for every seat of the box
		}
	}
	return false, nil
}

// fileChannelSeats is channel ch's members when box may receive its posts
// (the agents switch is on, not humans-only); nil otherwise. The box pins are
// the carrier's discussion's, so boxMemberReadsFile asks them per carrier.
func (s *Server) fileChannelSeats(ctx context.Context, tenant, ch string) (map[string][]string, error) {
	if !s.channelAgentsHear(ctx, tenant, ch) {
		return nil, nil
	}
	return s.o.Store.ChannelMembers(ctx, tenant, ch)
}

// boxMayArchive is "Who can archive topics" for a box that reads the card.
func boxMayArchive(stored string, m store.EditableMessage, box string) bool {
	switch store.EffectiveArchivePolicy(stored) {
	case store.ArchivePolicyAdmins:
		return false
	case store.ArchivePolicyStarter:
		return m.FromBox == box
	default: // everyone
		return true
	}
}
