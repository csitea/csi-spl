package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 185 row F2 (7.1.1-7.1.3): a send frame with forward_of posts a plain
// copy of a card the forwarder may read into an existing topic the
// forwarder may read. The hub fills body and files from the source, kind
// note; the frame carries neither, nor to / to_box / mc_id, and is a reply
// (is_parent 0). One 404 for a source that is missing, unreadable, hidden
// or box-locked (forward_not_found), one for a target task_id that holds no
// topic the forwarder may read (forward_no_topic: Q3, a forward never opens
// a topic). Then the whole wuiSend chain runs on the target unchanged,
// except the steps that read the body as the forwarder's own words: the
// @agent dispatch (wuiRecipient), the note to self (wuiRoute), the priority
// token and the after-store notes (wuiAfterStore). The row stores fwd_of =
// the ROOT msg_id (the source's fwd_of, else its msg_id), which no view row
// or frame shows (Q1).

const (
	tokenForwardNotFound = "forward_not_found"
	tokenForwardNoTopic  = "forward_no_topic"
	forwardNotFoundText  = "no such message"
)

// wuiSendFwd is wuiSendIDs for every send; a forward first passes its frame
// checks, then its source and target doors, and comes back with the
// source's body and files in f and its root on ctx (withFwdOf).
func (s *Server) wuiSendFwd(ctx context.Context, c *wuiConn, f wuiIn) (context.Context, wuiIn, string, string, int, *frameRefusal) {
	if f.ForwardOf == "" {
		task, id, isParent, rf := s.wuiSendIDs(ctx, c, f)
		return ctx, f, task, id, isParent, rf
	}
	if rf := forwardFrameRefusal(f); rf != nil {
		return ctx, f, "", "", 0, rf
	}
	task, id, isParent, rf := s.wuiSendIDs(ctx, c, f)
	if rf == nil && isParent != 0 {
		rf = badJSON("a forward is a reply: is_parent must be 0")
	}
	if rf != nil {
		return ctx, f, "", "", 0, rf
	}
	src, rf := s.forwardSource(ctx, c, strings.ToLower(f.ForwardOf))
	if rf == nil {
		rf = s.forwardTarget(ctx, c, task)
	}
	if rf == nil {
		f, rf = forwardFill(f, src)
	}
	if rf != nil {
		return ctx, f, "", "", 0, rf
	}
	return withFwdOf(ctx, forwardRoot(src)), f, task, id, isParent, nil
}

// forwardFrameRefusal is bad_json for a forward frame that carries what the
// hub fills itself (body, files), an address (to, to_box: wuiRecipient would
// dispatch to it), an mc_id (a multicast copy is not a forward, plan H2) or
// a forward_of that is not a UUID.
func forwardFrameRefusal(f wuiIn) *frameRefusal {
	switch {
	case !uuidRe.MatchString(strings.ToLower(f.ForwardOf)):
		return badJSON("forward_of must be a UUID")
	case f.Body != "" || len(f.Files) > 0:
		return badJSON("a forward carries no body or files: the hub copies the source's")
	case f.To != "" || f.ToBox != "":
		return badJSON("a forward carries no to or to_box: the target topic routes it")
	case f.McID != "":
		return badJSON("a forward carries no mc_id")
	}
	return nil
}

// forwardSource reads the card forwarded and applies the read door on it:
// the per-message rule, the topic door (the box owner lock counts) and the
// demo moderation. Every miss is the one forward_not_found 404.
func (s *Server) forwardSource(ctx context.Context, c *wuiConn, id string) (store.EditableMessage, *frameRefusal) {
	notFound := &frameRefusal{tokenForwardNotFound, http.StatusNotFound, forwardNotFoundText}
	internal := &frameRefusal{"internal", http.StatusInternalServerError, "forward source lookup failed"}
	src, err := s.o.Store.GetEditable(ctx, c.tenant, id, s.o.Now())
	switch {
	case errors.Is(err, store.ErrNotFound):
		return src, notFound
	case err != nil:
		return src, internal
	}
	if may, err := s.canReadMessage(ctx, c.tenant, src, c.member); err != nil || !may {
		return src, refusalOr(err, internal, notFound)
	}
	if ok, found, err := s.canReadTopic(ctx, c.tenant, src.TaskID, c.member); err != nil || !found || !ok {
		return src, refusalOr(err, internal, notFound)
	}
	v, err := s.moderation(ctx, c.tenant, c.member)
	if err != nil || v.drops(src.MsgID) {
		return src, refusalOr(err, internal, notFound)
	}
	return src, nil
}

// forwardTarget: the target task_id holds a topic the forwarder may read
// (canReadTopic: the channel or DM rule and the box owner lock), else the
// one forward_no_topic 404. Without it an unknown task_id would open a new
// topic, which Q3 rules out. Unlike multicastTopic a DM topic is a target
// (Q5 ALL).
func (s *Server) forwardTarget(ctx context.Context, c *wuiConn, task string) *frameRefusal {
	ok, found, err := s.canReadTopic(ctx, c.tenant, task, c.member)
	if err != nil {
		return &frameRefusal{"internal", http.StatusInternalServerError, "topic lookup failed"}
	}
	if !found || !ok {
		return &frameRefusal{tokenForwardNoTopic, http.StatusNotFound, noTopicDetail}
	}
	return nil
}

// refusalOr is internal when err is set, else miss.
func refusalOr(err error, internal, miss *frameRefusal) *frameRefusal {
	if err != nil {
		return internal
	}
	return miss
}

// forwardFill is f with the source's body and files, kind note (7.1.3).
// The files are the source's v:1 attachments as stored, so a path
// attachment keeps its path.
func forwardFill(f wuiIn, src store.EditableMessage) (wuiIn, *frameRefusal) {
	var inner msg.Message
	if err := json.Unmarshal(src.Msg, &inner); err != nil {
		return f, &frameRefusal{"internal", http.StatusInternalServerError, "forward source unreadable"}
	}
	f.Body, f.Kind = src.Body, "note"
	f.fwdFiles = inner.Files
	if f.fwdFiles == nil {
		f.fwdFiles = []msg.Attachment{}
	}
	return f, nil
}

// forwardRoot is the fwd_of a forward of src stores (7.1.2): src's own
// fwd_of when src is a forward, else src's msg_id.
func forwardRoot(src store.EditableMessage) string {
	if src.FwdOf != "" {
		return src.FwdOf
	}
	return src.MsgID
}

// attachments is the v:1 file list of a browser send: a forward's copied
// files, else the browser's list.
func (f wuiIn) attachments() []msg.Attachment {
	if f.fwdFiles != nil {
		return f.fwdFiles
	}
	return wuiAttachments(f.Files)
}

// wuiPrioCut is createPrioCut, none for a forward: its trailing prio:N is
// the source author's text, not the forwarder's (7.1.3).
func (s *Server) wuiPrioCut(ctx context.Context, c *wuiConn, m *msg.Message, rt wuiRouted) int {
	if rt.forward {
		return 0
	}
	return s.createPrioCut(ctx, c, m)
}

// fwdOfKey carries a forward's root msg_id from wuiSend to messageRow.
type fwdOfKey struct{}

// withFwdOf is ctx, its send a forward of root when root is not "".
func withFwdOf(ctx context.Context, root string) context.Context {
	if root == "" {
		return ctx
	}
	return context.WithValue(ctx, fwdOfKey{}, strings.ToLower(root))
}

// fwdOfOf is the root withFwdOf set, "" for every other row.
func fwdOfOf(ctx context.Context) string {
	root, _ := ctx.Value(fwdOfKey{}).(string)
	return root
}
