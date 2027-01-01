package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// An agent's issue requests over its own box socket (specs/039 FR-008,
// issues-v1 §6). The owner: agents formulate concrete, specced work as
// issues and post its progress there. The socket's hello proved the box;
// the acting agent must be one that box announced (the same rule as a send,
// senderRefusal). A reply is an `issue` frame with the request's msg_id.

// issueCommentMax is the longest comment an agent posts in one frame.
const issueCommentMax = 20000

func (s *Server) onIssue(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "an issue frame needs msg_id (a UUID) to pair the reply")
		return
	}
	if detail := senderRefusal(x, f.As); detail != "" {
		x.fail(ctx, id, TokenFromNotAnnounced, http.StatusForbidden, detail)
		return
	}
	out, ie := s.agentIssueOp(ctx, x, f)
	if ie != nil {
		x.fail(ctx, id, ie.token, ie.status, ie.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TIssue, MsgID: id, IssueOp: f.IssueOp, Issue: raw}) //nolint:errcheck
}

// agentIssueOp answers one issue op for the acting agent f.As. Every op but
// get, list and moved writes, and a write needs a paying tenant.
func (s *Server) agentIssueOp(ctx context.Context, x *session, f wire.Frame) (any, *issueErr) {
	if f.IssueOp != "get" && f.IssueOp != "list" && f.IssueOp != "moved" {
		if ie := s.issueWriteAllowed(ctx, x.tenant); ie != nil {
			return nil, ie
		}
	}
	switch f.IssueOp {
	case "list":
		return s.agentListIssues(ctx, x.tenant, f.As, f.Query)
	case "get":
		return s.agentGetIssue(ctx, x.tenant, f.IssueRef)
	case "moved": // spec 169 row T7g: the closer's old key map
		return s.agentIssueMoves(ctx, x.tenant)
	case "prio-sync": // spec 150 3.4 item 4: issues follow their discussions' priority
		return s.agentPrioSync(ctx, x.tenant, f.As, f.Query)
	case "inherit-priority": // SPL-5147: a follow-up takes its archived parent's priority
		return s.agentInheritPriority(ctx, x.tenant, f.As, f.Query)
	case "create":
		return s.agentCreateIssue(ctx, x.tenant, f.As, f.Issue)
	case "update":
		return s.agentUpdateIssue(ctx, x.tenant, f.As, f.IssueRef, f.Issue)
	case "label":
		return s.agentCreateLabel(ctx, x.tenant, f.As, f.Issue)
	case "comment":
		return s.agentComment(ctx, x, f.As, f.IssueRef, f.Body)
	case "delete":
		return s.agentDeleteIssue(ctx, x.tenant, f.As, f.IssueRef)
	case "archive", "unarchive":
		return s.agentArchiveIssue(ctx, x.tenant, f.As, f.IssueRef, f.IssueOp == "archive", f.Query)
	case "link", "unlink": // SPL-1593: body is the discussion (topic id or /t/<id> link)
		return s.agentLinkDiscussion(ctx, x.tenant, f.As, f.IssueRef, f.Body, f.IssueOp == "link")
	case "move-open": // SPL-8900: a re-incarnation takes the old topic's open issues
		return s.agentMoveOpenIssues(ctx, x.tenant, f.As, f.Query)
	}
	return nil, &issueErr{http.StatusBadRequest, "bad_frame", "issue_op must be create, update, get, list, moved, prio-sync, inherit-priority, label, comment, delete, archive, unarchive, link, unlink or move-open"}
}

// issueWriteAllowed refuses a write while the tenant's billing is unpaid.
func (s *Server) issueWriteAllowed(ctx context.Context, tenant string) *issueErr {
	t, err := s.o.Store.GetTenant(ctx, tenant)
	if err != nil {
		return &issueErr{http.StatusInternalServerError, "internal", "tenant unavailable"}
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		return &issueErr{billing.HTTPUnpaid, billing.TokenUnpaid, "tenant billing is unpaid"}
	}
	return nil
}

// agentListIssues is list: the filter comes as a URL query string.
func (s *Server) agentListIssues(ctx context.Context, tenant, as, query string) (any, *issueErr) {
	q, err := url.ParseQuery(query)
	if err != nil {
		return nil, badIssue("query must be URL query form, e.g. status=todo&assignee=me")
	}
	fl, ie := parseIssueFilter(q, as)
	if ie != nil {
		return nil, ie
	}
	out, ie := s.listIssues(ctx, tenant, fl)
	if ie != nil {
		return nil, ie
	}
	s.markPriorityByMember(ctx, tenant, out["issues"].([]issueJSON))
	return out, nil
}

// markPriorityByMember sets PriorityByMember on each row of one page, with
// one read (SPL-10195 part 6). A failed read leaves it out: the list still
// answers, and the alert tick raises nothing.
func (s *Server) markPriorityByMember(ctx context.Context, tenant string, page []issueJSON) {
	pm, ok := s.o.Store.(store.IssuePriorityMembers)
	if !ok || len(page) == 0 {
		return
	}
	ns := make([]int, len(page))
	for k, i := range page {
		ns[k] = i.Number
	}
	by, err := pm.IssuePriorityByMember(ctx, tenant, ns)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue priority by member")
		return
	}
	for k := range page {
		v := by[page[k].Number]
		page[k].PriorityByMember = &v
	}
}

// agentCreateIssue is create: the issue object of issues-v1 §3.
func (s *Server) agentCreateIssue(ctx context.Context, tenant, as string, raw json.RawMessage) (any, *issueErr) {
	q, ie := decodeIssueFrame(raw)
	if ie != nil {
		return nil, ie
	}
	if ie := s.checkIssueAttrs(ctx, tenant, q); ie != nil {
		return nil, ie
	}
	i, ie := s.createIssue(ctx, tenant, as, q)
	if ie != nil {
		return nil, ie
	}
	return map[string]any{"issue": toIssueJSON(i, s.storeGetter(ctx, tenant))}, nil
}

// agentUpdateIssue is update: ref names the issue, raw carries the fields
// that change.
func (s *Server) agentUpdateIssue(ctx context.Context, tenant, as, ref string, raw json.RawMessage) (any, *issueErr) {
	n, ok := store.ParseIssueRef(ref)
	if !ok {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	}
	q, ie := decodeIssueFrame(raw)
	if ie != nil {
		return nil, ie
	}
	i, ie := s.updateIssue(ctx, tenant, as, n, q)
	if ie != nil {
		return nil, ie
	}
	return epicAutoCloseAnswer(epicCloseAnswer(map[string]any{"issue": toIssueJSON(i, s.storeGetter(ctx, tenant))}, i), i), nil
}

// agentCreateLabel is label: {name, color?}.
func (s *Server) agentCreateLabel(ctx context.Context, tenant, as string, raw json.RawMessage) (any, *issueErr) {
	var body struct {
		Name  string `json:"name"`
		Color string `json:"color"`
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		return nil, &issueErr{http.StatusBadRequest, "bad_json", "issue must be {name, color?}"}
	}
	l, ie := s.createIssueLabel(ctx, tenant, as, body.Name, body.Color)
	if ie != nil {
		return nil, ie
	}
	return map[string]any{"label": toLabelJSON(l)}, nil
}

// agentDeleteIssue is delete (SPL-1131): the soft delete of rdb 0071, as
// DELETE /v1/issues/{ref} does it. An agent holds no tenant role, so only the
// agent that created the issue may delete it (mayDeleteIssue's creator rule).
func (s *Server) agentDeleteIssue(ctx context.Context, tenant, as, ref string) (any, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return nil, ie
	}
	n, ok := store.ParseIssueRef(ref)
	if !ok {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	}
	cur, err := is.GetIssue(ctx, tenant, n)
	if ie := storeIssueErr(err); ie != nil {
		return nil, ie
	}
	if cur.CreatedBy != as {
		return nil, &issueErr{http.StatusForbidden, "forbidden", "only the agent or member who created " + cur.Key() + " (or an admin, in the WUI) may delete it"}
	}
	out, err := is.DeleteIssue(ctx, tenant, n, as, s.o.Now())
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Int("number", n).Msg("agent issue delete")
		}
		return nil, ie
	}
	body := toIssueJSON(out, s.storeGetter(ctx, tenant))
	s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": "delete", "issue": body})
	return map[string]any{"issue": body}, nil
}

// agentArchiveIssue is archive / unarchive (HUM-10, do_spl_issue_archive):
// the soft archive of rdb 0084, the same store call, answer {issue,
// descendants} and fanout as POST /v1/issues/{ref}/archive and /unarchive.
// query carries cascade=1 (or true, yes); without it a live issue with
// children is refused, as in the browser route. The browser's authority (the
// creator or an admin; admin only to restore) has no agent form, since an
// agent holds no tenant role and would never be let restore: an agent that
// its box announced may archive and restore, like update. It is reversible.
func (s *Server) agentArchiveIssue(ctx context.Context, tenant, as, ref string, archive bool, query string) (any, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return nil, ie
	}
	n, ok := store.ParseIssueRef(ref)
	if !ok {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	}
	q, err := url.ParseQuery(query)
	if err != nil {
		return nil, badIssue("query must be URL query form, e.g. cascade=1")
	}
	cascade := cascadeValue(q.Get("cascade"))
	op, frameOp := "issue archive", "archive"
	var out store.Issue
	var kids []int
	if archive {
		out, kids, err = is.ArchiveIssue(ctx, tenant, n, as, s.o.Now(), cascade)
	} else {
		op, frameOp = "issue unarchive", "create" // as the browser route: the tabs re-add it
		out, kids, err = is.UnarchiveIssue(ctx, tenant, n, as, s.o.Now(), cascade)
	}
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Int("number", n).Msg("agent " + op)
		}
		return nil, ie
	}
	body := toIssueJSON(out, s.storeGetter(ctx, tenant))
	keys := descendantKeys(out.Prefix, kids)
	s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": frameOp, "issue": body, "descendants": keys})
	if !archive {
		s.afterEpicUnarchive(ctx, tenant, as, out, kids)
	}
	return map[string]any{"issue": body, "descendants": keys}, nil
}

func decodeIssueFrame(raw json.RawMessage) (issueRequest, *issueErr) {
	var q issueRequest
	if len(raw) == 0 {
		return q, &issueErr{http.StatusBadRequest, "bad_json", "issue is required"}
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&q); err != nil {
		return q, &issueErr{http.StatusBadRequest, "bad_json", "issue must be an issue object (issues-v1 §3)"}
	}
	return q, nil
}

func (s *Server) agentGetIssue(ctx context.Context, tenant, ref string) (any, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return nil, ie
	}
	n, ok := store.ParseIssueRef(ref)
	if !ok {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	}
	// SPL-2607: an archived issue answers too, flagged, so an agent can
	// tell an auto-closed epic (SPL-1729) from one a person closed.
	i, err := is.GetIssueAnyState(ctx, tenant, n)
	if ie := storeIssueErr(err); ie != nil {
		return nil, ie
	}
	get := s.storeGetter(ctx, tenant)
	if i.Archived { // its parent is archived with it
		get = func(p int) (store.Issue, bool) {
			pi, err := is.GetIssueAnyState(ctx, tenant, p)
			return pi, p != 0 && err == nil
		}
	}
	out := toIssueJSON(i, get)
	if i.Archived {
		archived, auto := true, i.AutoClosed
		out.Archived, out.AutoClosed = &archived, &auto
	}
	s.withFullDiscussions(ctx, tenant, "", nil, &out)
	return map[string]any{"issue": out}, nil
}

// agentLinkDiscussion is link / unlink: add or remove one discussion.
func (s *Server) agentLinkDiscussion(ctx context.Context, tenant, as, ref, discussion string, add bool) (any, *issueErr) {
	out, ie := s.changeDiscussion(ctx, tenant, as, ref, discussion, add, nil)
	if ie != nil {
		return nil, ie
	}
	return map[string]any{"issue": out}, nil
}

// agentComment posts the agent's progress line into the issue's discussion
// topic: reply level (033 level 2) in the issue channel, so it shows in the
// issue's right pane and never as a card in any feed. The hub builds the
// message, like a browser post; it is shown in browsers and delivered to no
// box.
func (s *Server) agentComment(ctx context.Context, x *session, agent, ref, body string) (any, *issueErr) {
	body = strings.TrimSpace(body)
	if body == "" || !utf8.ValidString(body) || utf8.RuneCountInString(body) > issueCommentMax {
		return nil, badIssue("body must be 1..20000 characters of UTF-8")
	}
	is, ie := s.issueStore()
	if ie != nil {
		return nil, ie
	}
	n, ok := store.ParseIssueRef(ref)
	if !ok {
		return nil, &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	}
	i, err := is.GetIssue(ctx, x.tenant, n)
	if ie := storeIssueErr(err); ie != nil {
		return nil, ie
	}
	m := &msg.Message{V: s.writeVersion(), MsgID: uid.New(), TaskID: i.TaskID, TS: s.o.Now().UTC().Format(time.RFC3339),
		From: agent, To: BroadcastID, Kind: "note", Body: body, Files: []msg.Attachment{}}
	if err := m.Validate(); err != nil {
		return nil, badIssue(err.Error())
	}
	if tok, status, detail := s.admit(ctx, x.tenant, "", m); tok != "" {
		return nil, &issueErr{status, tok, detail}
	}
	inner, err := msg.Canonical(m)
	if err != nil {
		return nil, badIssue("comment does not encode")
	}
	env := &wire.Envelope{FromBox: x.box, ToBox: WUIBox, Channel: IssueChannel, Msg: inner, Sig: ""}
	ctx = withTopicOrigin(ctx, topicOrigin{from: agent, box: x.box}) // spec 150 3.3.3: the first comment takes the issue's priority
	if _, err := s.commitRow(ctx, x.tenant, env, m, 0); err != nil {
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Str("issue", i.Key()).Msg("issue comment")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "comment not stored"}
	}
	return map[string]any{"issue": i.Key(), "msg_id": m.MsgID, "task_id": i.TaskID, "channel": IssueChannel}, nil
}
