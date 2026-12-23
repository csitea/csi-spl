package store

import (
	"context"
	"sort"
	"time"
)

// Editing a sent message, and the append-only revision register behind it
// (specs/032 contracts/message-edit-v1.md, rdb 0026).
//
// An edit is NOT an overwrite. The message's current body is rewritten in
// place — same msg_id, same ts, same received_at, so it never moves in the
// topic — and every body it has ever had stays readable in the register. The
// owner asked for both halves in one breath: "both the old and the new msg
// should be stored ( for later feature to be able to compare those msgs )".
//
// Append-only means an edit INSERTs. Revision 1 is the body as first sent,
// captured at the FIRST edit; before that a message has no register rows at
// all, which is what makes "was this edited?" answerable from the message row
// alone.

// MessageRevision is one body a message has had (oldest first when listed).
type MessageRevision struct {
	// 1 = the body as first sent; 2..n = one per edit, in order.
	Revision int
	Body     string
	// The v:1 agent id that wrote this revision (revision 1 = the sender).
	EditedBy string
	EditedAt time.Time
}

// EditableMessage is one stored message read for the edit path: enough to
// authorise the edit (FromID, FromBox, EnvSig), to rebuild the envelope
// (Msg, Env, and the hub-envelope tags), and to answer with the view element
// the WUI already knows how to read.
type EditableMessage struct {
	MsgID        string
	TaskID       string
	Channel      string // "" = a DM
	ParentTaskID string // "" = a root topic
	FromBox      string
	FromID       string
	ToBox        string
	ToID         string
	Kind         string
	Body         string
	Msg          []byte // the inner v:1/v:2 object as stored
	Env          []byte // the canonical envelope as stored
	EnvSig       string // "" = browser-authored; anything else is box-signed
	// CopiedFrom is the source msg_id of a spec 169 copy (rdb 0250), "" = not a
	// copy. A copy is unsigned too, and no one wrote it in this workspace: a
	// reader that takes the row as someone's word checks this first.
	CopiedFrom string
	// FwdOf is messages.fwd_of (rdb 0335, spec 185 7.1.2): the root msg_id
	// this row forwards, "" = not a forward. A forward of it stores FwdOf
	// when set, else MsgID, so a chain never walks.
	FwdOf      string
	TS         time.Time
	ReceivedAt time.Time
	// EditedAt / EditedBy describe the LATEST edit; zero / "" = never edited.
	EditedAt time.Time
	EditedBy string
	// TypedBy is messages.typed_by (rdb 0040), as ViewMsg.TypedBy: the member
	// who typed the line at an agent's terminal, "" = the agent wrote it. The
	// topic export read (TopicExportRows) and the edit read (GetEditable) fill
	// it: a topic's tagging author is its typed_by (spec 196 #6A).
	TypedBy string
	// Revision is the highest revision in the register; 0 = never edited.
	Revision   int
	Deliveries []ViewDelivery
	// KindSetAt / KindSetBy describe the LATEST kind change (SPL-952); zero
	// / "" = the kind is the one the message was sent with.
	KindSetAt time.Time
	KindSetBy string
	// Move is the row's move mark (SPL-1024, rdb 0069); zero = at home.
	Move MoveMark
}

// Edit is one edit ready to apply: the new body and the bytes the hub derived
// from it. The store writes them; it never re-encodes a message itself.
type Edit struct {
	Body     string
	Msg      []byte // the re-encoded canonical inner object
	Env      []byte // the re-marshalled canonical envelope
	EditedBy string // the v:1 agent id making the edit
	EditedAt time.Time
	// EnvSig is the new envelope's sig when the edit re-signed it (a box
	// edit, or a box-wui re-sign); "" keeps the stored env_sig.
	EnvSig string
}

// MessageEdits is the edit half of the store contract (specs/032).
type MessageEdits interface {
	// GetEditable reads one message for the edit path. ErrNotFound when it is
	// absent, belongs to another tenant, or is already past retention at now —
	// the three cases the endpoint answers 404 for, kept indistinguishable on
	// purpose.
	GetEditable(ctx context.Context, tenantID, msgID string, now time.Time) (EditableMessage, error)

	// ApplyEdit rewrites the message's body and appends to the register, in
	// ONE transaction, and returns the new revision (2 on a first edit). The
	// original body becomes revision 1 in that same transaction when the
	// register is still empty, so no edit can lose the body it replaced.
	// ErrNotFound when the message is gone.
	ApplyEdit(ctx context.Context, tenantID, msgID string, e Edit) (int, error)

	// MessageRevisions lists every revision of a message, oldest first. Empty
	// for a message that was never edited.
	MessageRevisions(ctx context.Context, tenantID, msgID string) ([]MessageRevision, error)

	// DeleteMessage removes one message. Deliveries and the revision register
	// go with it. ErrNotFound when that tenant has no such row.
	DeleteMessage(ctx context.Context, tenantID, msgID string) error

	// MergeMessages applies e to keepID (as ApplyEdit) and deletes dropID (as
	// DeleteMessage) in ONE transaction, and returns keepID's new revision
	// (message_merge.go). ErrNotFound when either row is gone,
	// ErrMergeHasReplies when dropID has a thread of its own.
	MergeMessages(ctx context.Context, tenantID, keepID, dropID string, e Edit) (int, error)
}

// ---- Memory driver -----------------------------------------------------------

func (s *Memory) GetEditable(_ context.Context, tenant, msgID string, now time.Time) (EditableMessage, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, ok := s.messages[[2]string{tenant, msgID}]
	if !ok || !m.ExpiresAt.After(now) {
		return EditableMessage{}, ErrNotFound
	}
	out := EditableMessage{
		MsgID: m.MsgID, TaskID: m.TaskID, Channel: m.Channel, ParentTaskID: m.ParentTaskID,
		FromBox: m.FromBox, FromID: m.FromID, ToBox: m.ToBox, ToID: m.ToID, Kind: m.Kind,
		Body: m.Body, Msg: m.Msg, Env: m.Env, EnvSig: m.EnvSig, TS: m.TS, ReceivedAt: m.ReceivedAt,
		EditedAt: m.EditedAt, EditedBy: m.EditedBy, Deliveries: []ViewDelivery{},
		KindSetAt: m.KindSetAt, KindSetBy: m.KindSetBy, Move: viewMove(m), CopiedFrom: m.CopiedFrom,
		TypedBy: m.TypedBy, FwdOf: m.FwdOf,
	}
	if revs := s.revisions[[2]string{tenant, msgID}]; len(revs) > 0 {
		out.Revision = revs[len(revs)-1].Revision
	}
	for k, d := range s.deliveries {
		if k[0] == tenant && k[1] == msgID {
			out.Deliveries = append(out.Deliveries, ViewDelivery{ToBox: k[2], State: d.state})
		}
	}
	sort.Slice(out.Deliveries, func(i, j int) bool { return out.Deliveries[i].ToBox < out.Deliveries[j].ToBox })
	return out, nil
}

func (s *Memory) ApplyEdit(_ context.Context, tenant, msgID string, e Edit) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.messages[[2]string{tenant, msgID}]; !ok {
		return 0, ErrNotFound
	}
	rev := s.applyEditLocked(tenant, msgID, e)
	if hoursPostMember(e.EditedBy) { // spec 107 T005
		s.hoursPostLocked(tenant, e.EditedBy, s.messages[[2]string{tenant, msgID}].TaskID, e.EditedAt)
	}
	return rev, nil
}

// applyEditLocked is ApplyEdit on a row the caller holds s.mu for and has
// seen exist (MergeMessages shares it).
func (s *Memory) applyEditLocked(tenant, msgID string, e Edit) int {
	k := [2]string{tenant, msgID}
	m := s.messages[k]
	if s.revisions == nil {
		s.revisions = map[[2]string][]MessageRevision{}
	}
	revs := s.revisions[k]
	if len(revs) == 0 { // the body as first sent, captured before it is replaced
		revs = append(revs, MessageRevision{Revision: 1, Body: m.Body, EditedBy: m.FromID, EditedAt: m.ReceivedAt})
	}
	rev := revs[len(revs)-1].Revision + 1
	revs = append(revs, MessageRevision{Revision: rev, Body: e.Body, EditedBy: e.EditedBy, EditedAt: e.EditedAt})
	s.revisions[k] = revs
	m.Body, m.Msg, m.Env = e.Body, e.Msg, e.Env
	if e.EnvSig != "" {
		m.EnvSig = e.EnvSig
	}
	m.EditedAt, m.EditedBy = e.EditedAt, e.EditedBy
	// spec 212 M2: the body's issue tags follow the edit
	s.syncMessageIssueTagsLocked(tenant, msgID, e.Body, e.EditedAt)
	s.editMirrorsLocked(tenant, msgID, e) // spec 067 edge 3: the channel copy follows
	return rev
}

func (s *Memory) MessageRevisions(_ context.Context, tenant, msgID string) ([]MessageRevision, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]MessageRevision{}, s.revisions[[2]string{tenant, msgID}]...), nil
}

func (s *Memory) DeleteMessage(_ context.Context, tenant, msgID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.messages[[2]string{tenant, msgID}]; !ok {
		return ErrNotFound
	}
	s.deleteMessageLocked(tenant, msgID)
	return nil
}

// deleteMessageLocked is DeleteMessage on a row the caller holds s.mu for.
func (s *Memory) deleteMessageLocked(tenant, msgID string) {
	k := [2]string{tenant, msgID}
	delete(s.messages, k)
	s.dropMessageTagsLocked(tenant, []string{msgID}) // rdb 0419's message_tags_drop
	delete(s.revisions, k)
	delete(s.kindChanges, k)
	delete(s.reactions, k)
	for dk := range s.deliveries {
		if dk[0] == tenant && dk[1] == msgID {
			delete(s.deliveries, dk)
		}
	}
}
