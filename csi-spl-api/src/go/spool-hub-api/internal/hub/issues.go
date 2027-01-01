package hub

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Issues, the way Linear keeps them (specs/039 contracts/issues-v1.md,
// rdb 0047). A browser reads under the view door (topics.read)
// and writes with notes.send; a box agent does the same over its socket
// (issue frames, ws.go). Every change reaches every browser of the tenant as
// an `issue` frame, so a list updates without a reload.
//
// The discussion of an issue is an ordinary topic on its task_id in the
// reserved channel id store.ChannelIssues (SPL-68: #tasks is gone), which
// every member reads and no channel list shows; comments are posted at reply
// level.

const (
	issueFrame      = "issue"
	issueLabelFrame = "issue_label"
	// IssueChannel is the channel an issue's discussion is posted in.
	IssueChannel = store.ChannelIssues
	issueMaxBody = 64 << 10
)

// issueJSON is one issue on the wire (issues-v1 §2). Unset times and the
// parent read as "".
type issueJSON struct {
	Key         string   `json:"key"`
	Number      int      `json:"number"`
	Title       string   `json:"title"`
	Description string   `json:"description"`
	Status      string   `json:"status"`
	Priority    int      `json:"priority"`
	Level       int      `json:"level"`
	Assignee    string   `json:"assignee"`
	Reviewer    string   `json:"reviewer"` // SPL-7177, rdb 0347: the R7 seat, or a member (SPL-9229); "" = none
	Labels      []string `json:"labels"`
	Deadline    string   `json:"deadline"`
	Parent      string   `json:"parent"`
	Kind        string   `json:"kind"` // epic | feature | issue | subtask (SPL-18, rdb 0053)
	Epic        string   `json:"epic"` // the level-1 row above it; "" on an epic / feature
	TaskID      string   `json:"task_id"`
	Channel     string   `json:"channel"`
	CreatedBy   string   `json:"created_by"`
	CreatedAt   string   `json:"created_at"`
	UpdatedBy   string   `json:"updated_by"`
	UpdatedAt   string   `json:"updated_at"`
	CompletedAt string   `json:"completed_at"`
	CanceledAt  string   `json:"canceled_at"`
	ArchivedAt  string   `json:"archived_at,omitempty"`
	// Unopened (SPL-1559, rdb 0184): the viewer has not opened this issue
	// yet. Set on a member's list and single-issue reads; a tenant-wide
	// issue frame leaves it out (it is per viewer).
	Unopened *bool `json:"unopened,omitempty"`
	// Discussions (SPL-1593, rdb 0194): the topics the issue links to, at
	// least one. A list read carries the links; a single-issue read adds each
	// one's state and title (issue_discussions.go).
	Discussions []issueDiscussionJSON `json:"discussions,omitempty"`
	// Archived and AutoClosed (SPL-2607): only the agent op get of an
	// archived issue sets them, both present; a live issue leaves them out.
	Archived   *bool `json:"archived,omitempty"`
	AutoClosed *bool `json:"auto_closed,omitempty"`
	// PriorityByMember (SPL-10195 part 6): a member changed this issue's
	// priority at least once. Only the agents' list sets it, true or false;
	// every other read leaves it out (the alert tick reads absent as set).
	PriorityByMember *bool `json:"priority_by_member,omitempty"`
	// The 11 fields and Attrs, the required attributes by their line names
	// (issue_required_attrs.go): IssueAttrDefault where there is no value, so
	// a read never shows one null. A list row has neither (SPL-9290), an epic
	// or a feature no Attrs.
	issueFieldsJSON
	Attrs map[string]string `json:"attrs,omitempty"`
}

type issueLabelJSON struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Color     string `json:"color"`
	CreatedBy string `json:"created_by"`
	CreatedAt string `json:"created_at"`
}

func optRFC(t *time.Time) string {
	if t == nil {
		return ""
	}
	return rfc(*t)
}

// issueGetter finds an issue of the tenant by number (the JSON needs the
// parent, and for a subtask the grandparent, to name its level and its epic).
type issueGetter func(n int) (store.Issue, bool)

// getterOf is an issueGetter over a listed tenant.
func getterOf(all []store.Issue) issueGetter {
	by := make(map[int]store.Issue, len(all))
	for _, i := range all {
		by[i.Number] = i
	}
	return func(n int) (store.Issue, bool) { i, ok := by[n]; return i, ok }
}

// storeGetter reads one issue at a time (a single-issue answer).
func (s *Server) storeGetter(ctx context.Context, tenant string) issueGetter {
	is, _ := s.o.Store.(store.Issues)
	return func(n int) (store.Issue, bool) {
		if is == nil || n == 0 {
			return store.Issue{}, false
		}
		i, err := is.GetIssue(ctx, tenant, n)
		return i, err == nil
	}
}

// treeKind is the JSON kind (epic | feature | issue | subtask) and the key of
// the level-1 row above i ("" on a level-1 row).
func treeKind(i store.Issue, get issueGetter) (string, string) {
	if i.IsEpic() {
		return i.Kind, ""
	}
	p, ok := get(i.Parent)
	switch {
	case !ok:
		return store.IssueKindIssue, ""
	case p.IsEpic():
		return store.IssueKindIssue, store.IssueKey(i.Prefix, p.Number)
	}
	return "subtask", store.IssueKey(i.Prefix, p.Parent)
}

// toIssueJSON is a single issue's answer or live frame: its row, the 11
// fields and attrs.
func toIssueJSON(i store.Issue, get issueGetter) issueJSON {
	j := issueRowJSON(i, get)
	i.IssueFields = issueFieldsOf(i)
	j.issueFieldsJSON, j.Attrs = issueFieldsJSON(i.IssueFields), issueAttrsOf(i, IssueAttrLines)
	return j
}

// issueRowJSON is a list row.
func issueRowJSON(i store.Issue, get issueGetter) issueJSON {
	parent := ""
	if i.Parent != 0 {
		parent = store.IssueKey(i.Prefix, i.Parent)
	}
	kind, epic := treeKind(i, get)
	labels := i.Labels
	if labels == nil {
		labels = []string{}
	}
	return issueJSON{Key: i.Key(), Number: i.Number, Title: i.Title, Description: i.Description, Status: i.Status,
		Priority: i.Priority, Level: i.Level, Assignee: i.Assignee, Reviewer: i.Reviewer, Labels: labels, Deadline: optRFC(i.Deadline),
		Parent: parent, Kind: kind, Epic: epic, TaskID: i.TaskID, Channel: IssueChannel, CreatedBy: i.CreatedBy, CreatedAt: rfc(i.CreatedAt),
		UpdatedBy: i.UpdatedBy, UpdatedAt: rfc(i.UpdatedAt), CompletedAt: optRFC(i.CompletedAt), CanceledAt: optRFC(i.CanceledAt), ArchivedAt: optRFC(i.ArchivedAt)}
}

func toLabelJSON(l store.IssueLabel) issueLabelJSON {
	return issueLabelJSON{ID: l.LabelID, Name: l.Name, Color: l.Color, CreatedBy: l.CreatedBy, CreatedAt: rfc(l.CreatedAt)}
}

// issueRequest is the body of a create and of a PATCH: an absent (or null)
// field is left alone; parent "" clears. deadline "" on a create takes the
// default (created + 7 days) and on an update is refused (SPL-8737).
type issueRequest struct {
	Title       *string   `json:"title"`
	Description *string   `json:"description"`
	Status      *string   `json:"status"`
	Priority    *int      `json:"priority"`
	Level       *int      `json:"level"`
	Assignee    *string   `json:"assignee"`
	Reviewer    *string   `json:"reviewer"` // SPL-7177: agent id or <ID>@<box> (no roster check), or a member of the tenant (SPL-9229); "" clears
	Labels      *[]string `json:"labels"`
	Deadline    *string   `json:"deadline"`
	Parent      *string   `json:"parent"`
	// SPL-18: epic is the parent epic (same field as parent); kind epic adds
	// the reserved label and drops the parent, kind issue removes the label.
	Epic *string `json:"epic"`
	Kind *string `json:"kind"`
	// Cascade confirms closing an epic that has open issues (SPL-1643): they
	// are closed and archived with it. Without it such a close is refused.
	Cascade *bool `json:"cascade"`
	// Discussions: a create's topic ids or /t/<id> links, at least one
	// (SPL-1593). An update ignores it: POST / DELETE
	// /v1/issues/{ref}/discussions change them.
	Discussions        *[]string `json:"discussions"`
	issueFieldsRequest           // the 11 fields, SPL-9355
	// trusted: the hub itself files it (the blocker sweep): its discussion
	// is the topic it read, not one the actor must be able to read.
	trusted bool
}

// issueErr is a refusal: HTTP status, error token, detail.
type issueErr struct {
	status        int
	token, detail string
}

func (e *issueErr) Error() string { return e.token + ": " + e.detail }

func badIssue(detail string) *issueErr {
	return &issueErr{http.StatusBadRequest, "bad_issue", detail}
}

// patch turns the request into a store patch (shape checks only; the store
// checks ranges, labels and parents).
func (q issueRequest) patch() (store.IssuePatch, *issueErr) {
	p := store.IssuePatch{Title: q.Title, Description: q.Description, Status: q.Status, Priority: q.Priority,
		Level: q.Level, Assignee: q.Assignee, Labels: q.Labels}
	if q.Assignee != nil {
		a := strings.TrimSpace(*q.Assignee)
		p.Assignee = &a
	}
	if q.Reviewer != nil {
		r := strings.TrimSpace(*q.Reviewer)
		if !store.ValidIssueReviewer(r) {
			return p, &issueErr{http.StatusBadRequest, "bad_reviewer", "reviewer must be a member id, e.g. HUM-1, or an agent id, e.g. a-123 or a-123@<box>"}
		}
		p.Reviewer = &r
	}
	if q.Deadline != nil {
		p.DeadlineSet = true
		if d := strings.TrimSpace(*q.Deadline); d != "" {
			t, err := time.Parse(time.RFC3339, d)
			if err != nil {
				return p, badIssue("deadline must be RFC 3339 with a zone, e.g. 2026-10-01T15:00:00Z")
			}
			t = t.UTC()
			p.Deadline = &t
		}
	}
	if q.Epic != nil {
		if q.Parent != nil && strings.TrimSpace(*q.Parent) != strings.TrimSpace(*q.Epic) {
			return p, badIssue("epic and parent name two different issues")
		}
		q.Parent = q.Epic
	}
	if q.Kind != nil {
		switch *q.Kind {
		case store.IssueKindEpic, store.IssueKindFeature:
			zero := 0 // level 1 has no parent
			p.Parent = &zero
		case store.IssueKindIssue:
		default:
			return p, badIssue("kind must be epic, feature or issue")
		}
		p.Kind = q.Kind
	}
	if q.Parent != nil {
		n := 0
		if ref := strings.TrimSpace(*q.Parent); ref != "" {
			var ok bool
			if n, ok = store.ParseIssueRef(ref); !ok {
				return p, badIssue("parent must be an issue key like SPL-12")
			}
		}
		p.Parent = &n
	}
	var ie *issueErr
	p.Fields, ie = q.fieldsPatch()
	p.Follow = func(was store.Issue, i *store.Issue) { issueFollowLines(p.Fields, was.Description, i) }
	return p, ie
}

func decodeIssueRequest(w http.ResponseWriter, r *http.Request) (issueRequest, bool) {
	var q issueRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, issueMaxBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&q); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be an issue object (issues-v1 §3)")
		return q, false
	}
	return q, true
}

// storeIssueErr maps a store refusal.
func storeIssueErr(err error) *issueErr {
	var ie *issueErr
	switch {
	case err == nil:
		return nil
	case errors.As(err, &ie): // the patch's gate, dodGate
		return ie
	case errors.Is(err, store.ErrInvalidIssue):
		return badIssue(strings.TrimPrefix(err.Error(), store.ErrInvalidIssue.Error()+": "))
	case errors.Is(err, store.ErrUnknownLabel):
		return &issueErr{http.StatusBadRequest, "unknown_label", "every label must be one of the tenant's labels"}
	case errors.Is(err, store.ErrUnknownParent):
		return &issueErr{http.StatusBadRequest, "unknown_parent", "the parent is not an issue here"}
	case errors.Is(err, store.ErrEpicRequired):
		return &issueErr{http.StatusBadRequest, "epic_required", "every issue needs a parent epic (epic: SPL-n)"}
	case errors.Is(err, store.ErrBadEpic):
		return &issueErr{http.StatusBadRequest, "bad_epic", "the parent must be an epic, and an epic has no parent"}
	case errors.Is(err, store.ErrEpicHasIssues):
		return &issueErr{http.StatusConflict, "epic_has_issues", "move this epic's issues to another epic first"}
	case errors.Is(err, store.ErrIssueHasChildren):
		return &issueErr{http.StatusConflict, "issue_has_children", "delete or move this issue's children first"}
	case errors.Is(err, store.ErrNotFound):
		return &issueErr{http.StatusNotFound, "not_found", "no such issue"}
	case errors.Is(err, store.ErrConflict):
		return &issueErr{http.StatusConflict, "conflict", "issue exists"}
	}
	return &issueErr{http.StatusInternalServerError, "internal", "issue not stored"}
}

// checkAssignee: "" or a member HUM-* of the tenant or an agent the tenant's
// roster announces. Anyone else would be a name nobody can act on.
func (s *Server) checkAssignee(ctx context.Context, tenant, a string) *issueErr {
	if a == "" {
		return nil
	}
	if humanIDRe.MatchString(a) {
		if s.issueMember(ctx, tenant, a) {
			return nil
		}
		return &issueErr{http.StatusBadRequest, "bad_assignee", "assignee is not a member of this tenant"}
	}
	id, _, _ := strings.Cut(a, "@")
	if !msg.ValidID(id) {
		return &issueErr{http.StatusBadRequest, "bad_assignee", "assignee must be a member or an agent id"}
	}
	roster, err := s.o.Store.Roster(ctx, tenant)
	if err != nil {
		return &issueErr{http.StatusInternalServerError, "internal", "roster unavailable"}
	}
	// spec 061 3.3.1: <ID>@<box> names one agent; a bare id must be announced
	// by exactly one box.
	switch _, re := locateAgent(roster, a); {
	case re == nil:
		return nil
	case re.token == "ambiguous_agent":
		return &issueErr{http.StatusBadRequest, "bad_assignee", re.detail}
	}
	return &issueErr{http.StatusBadRequest, "bad_assignee", "assignee is not an agent of this tenant"}
}

// issueMember reports whether the member id hum is a member of the tenant:
// the one check of an issue's assignee and of its reviewer.
func (s *Server) issueMember(ctx context.Context, tenant, hum string) bool {
	if s.o.Authorizer == nil {
		return true // the door-off rig has no member table to ask
	}
	_, err := s.access(ctx, hum, tenant)
	return err == nil
}

// checkReviewer (SPL-9229): a member reviewer HUM-* is a member of the tenant.
// An agent is taken as given, never asked of the roster (SPL-7177); patch()
// checked the shape.
func (s *Server) checkReviewer(ctx context.Context, tenant string, r *string) *issueErr {
	if r == nil || !humanIDRe.MatchString(*r) || s.issueMember(ctx, tenant, *r) {
		return nil
	}
	return &issueErr{http.StatusBadRequest, "bad_reviewer", "reviewer is not a member of this tenant"}
}

// checkAssigneeBy is checkAssignee for an assignment actor makes on the
// create and update paths: an agent on a locked box is assigned only by an
// owner of the lock or by an agent of that box (path 11, row B5).
func (s *Server) checkAssigneeBy(ctx context.Context, tenant, actor, a string) *issueErr {
	if ie := s.checkAssignee(ctx, tenant, a); ie != nil || a == "" || humanIDRe.MatchString(a) {
		return ie
	}
	switch all, err := s.tenantLocks(ctx, tenant); {
	case err != nil:
		return &issueErr{http.StatusServiceUnavailable, codeBoxLockStore, boxLockStoreDetail}
	case len(all) == 0:
		return nil
	}
	roster, err := s.o.Store.Roster(ctx, tenant)
	if err != nil {
		return &issueErr{http.StatusInternalServerError, "internal", "roster unavailable"}
	}
	ref, re := locateAgent(roster, a)
	if re != nil {
		return nil // checkAssignee passed it
	}
	if rf := s.assigneeLockRefusal(ctx, tenant, actor, ref.Box, roster); rf != nil {
		return &issueErr{rf.status, rf.token, rf.detail}
	}
	return nil
}

func (s *Server) issueStore() (store.Issues, *issueErr) {
	is, ok := s.o.Store.(store.Issues)
	if !ok {
		return nil, &issueErr{http.StatusServiceUnavailable, "unavailable", "this hub keeps no issues"}
	}
	return is, nil
}

// createIssue is the one create path (browser and agent). actor is the HUM-*
// or agent id recorded as created_by.
func (s *Server) createIssue(ctx context.Context, tenant, actor string, q issueRequest) (store.Issue, *issueErr) {
	return s.createIssueOn(ctx, tenant, actor, uid.New(), q)
}

// createIssueOn is createIssue with the discussion topic id given: the
// blocker sweep derives it, so a second create of one blocker's issue is a
// conflict (blocker_issue.go).
func (s *Server) createIssueOn(ctx context.Context, tenant, actor, task string, q issueRequest) (store.Issue, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return store.Issue{}, ie
	}
	if q.Title == nil {
		return store.Issue{}, badIssue("title is required")
	}
	p, ie := q.patch()
	if ie != nil {
		return store.Issue{}, ie
	}
	in := store.Issue{TenantID: tenant, TaskID: task, CreatedBy: actor, Status: store.IssueBacklog}
	if q.Status != nil {
		in.Status = *q.Status
	}
	p.Status = nil // the create sets it, with its clock, in the store
	store.ApplyIssuePatch(&in, p)
	if ie := s.checkAssigneeBy(ctx, tenant, actor, in.Assignee); ie != nil {
		return store.Issue{}, ie
	}
	if ie := s.checkReviewer(ctx, tenant, p.Reviewer); ie != nil {
		return store.Issue{}, ie
	}
	if ie := s.checkEpicField(ctx, tenant, q); ie != nil {
		return store.Issue{}, ie
	}
	if ie := s.ensureEpicLabel(ctx, tenant, actor, in.Labels); ie != nil {
		return store.Issue{}, ie
	}
	ds, ie := s.discussionsFor(ctx, tenant, actor, q)
	if ie != nil {
		return store.Issue{}, ie
	}
	in.Discussions = ds
	if q.Priority == nil {
		p, err := s.defaultIssuePriority(ctx, tenant, ds, in.Labels)
		if ie := storeIssueErr(err); ie != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue create: default priority")
			return store.Issue{}, ie
		}
		if p > 0 {
			in.Priority = p
		}
	}
	out, err := is.CreateIssue(ctx, in, s.o.Now())
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue create")
		}
		return store.Issue{}, ie
	}
	j := toIssueJSON(out, s.storeGetter(ctx, tenant))
	j.Discussions = make([]issueDiscussionJSON, len(ds))
	for k, d := range ds {
		j.Discussions[k] = issueDiscussionJSON{TaskID: d, LinkedBy: actor, LinkedAt: rfc(out.CreatedAt)}
	}
	s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": "create", "issue": j})
	s.taskEventIssue(ctx, tenant, "issue_new", out) // spec 187 4.2, scheduled_task_events.go
	return out, nil
}

// updateIssue is the one update path (browser and agent).
func (s *Server) updateIssue(ctx context.Context, tenant, actor string, number int, q issueRequest) (store.Issue, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return store.Issue{}, ie
	}
	p, ie := q.patch()
	if ie != nil {
		return store.Issue{}, ie
	}
	if ie := keepAssignee(ctx, is, tenant, number, &p); ie != nil { // SPL-7967
		return store.Issue{}, ie
	}
	if p.Empty() {
		return store.Issue{}, badIssue("nothing to change")
	}
	p.PriorityOwn = p.Priority != nil // spec 150 3.4 item 4: the issue's own change (SPL-5223)
	if ie := s.checkEpicField(ctx, tenant, q); ie != nil {
		return store.Issue{}, ie
	}
	if p.Assignee != nil {
		if ie := s.checkAssigneeBy(ctx, tenant, actor, *p.Assignee); ie != nil {
			return store.Issue{}, ie
		}
	}
	if ie := s.checkReviewer(ctx, tenant, p.Reviewer); ie != nil {
		return store.Issue{}, ie
	}
	if p.Labels != nil {
		if ie := s.ensureEpicLabel(ctx, tenant, actor, *p.Labels); ie != nil {
			return store.Issue{}, ie
		}
	}
	tree, ie := s.epicCloseGate(ctx, is, tenant, number, p, q.Cascade != nil && *q.Cascade)
	if ie != nil {
		return store.Issue{}, ie
	}
	p.Gate = dodGate(p.Fields)
	loopBefore := s.topicLoopIssueBefore(ctx, tenant, number, p.Status != nil) // spec 182 4.2 step 12
	out, err := is.UpdateIssue(ctx, tenant, number, p, actor, s.o.Now())
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Int("number", number).Msg("issue update")
		}
		return store.Issue{}, ie
	}
	if out.ClosedArchived { // SPL-1643: the tabs drop (or mark archived per epic, SPL-7077) the epic and its issues
		if out.ArchivedAt == nil {
			at := out.UpdatedAt.UTC()
			out.ArchivedAt = &at
		}
		s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": "archive", "issue": toIssueJSON(out, s.storeGetter(ctx, tenant)),
			"descendants": descendantKeys(out.Prefix, out.ArchivedWith)})
	} else {
		s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": "update", "issue": toIssueJSON(out, s.storeGetter(ctx, tenant))})
	}
	s.afterEpicClose(ctx, tenant, actor, out, tree)
	s.afterEpicAutoClose(ctx, tenant, actor, out) // SPL-1729
	if p.Status != nil && issueResolved(out.Status) {
		s.clearBlockerMark(ctx, tenant, actor, out) // blocker_issue.go: resolving the issue clears the mark
	}
	s.topicLoopIssue(ctx, tenant, actor, out, loopBefore) // spec 182 4.2 step 12, topic_loop_fire.go
	s.taskEventIssue(ctx, tenant, "issue_changed", out)   // spec 187 4.2, scheduled_task_events.go
	return out, nil
}

// checkEpicField: the `epic` field names a level-1 row (an epic or a feature);
// `parent` is the general form, which also takes a level-2 issue (a subtask).
func (s *Server) checkEpicField(ctx context.Context, tenant string, q issueRequest) *issueErr {
	if q.Epic == nil || strings.TrimSpace(*q.Epic) == "" {
		return nil
	}
	n, ok := store.ParseIssueRef(*q.Epic)
	if !ok {
		return badIssue("epic must be an issue key like SPL-17")
	}
	if e, ok := s.storeGetter(ctx, tenant)(n); ok && !e.IsEpic() {
		return &issueErr{http.StatusBadRequest, "bad_epic", "epic must name an epic or a feature; a subtask's issue goes in parent"}
	}
	return nil
}

// ensureEpicLabel puts the reserved epic label into the tenant's catalogue
// the first time an issue carries it (rdb 0049 seeded every tenant that had
// issues; a new tenant gets it here).
func (s *Server) ensureEpicLabel(ctx context.Context, tenant, actor string, labels []string) *issueErr {
	if !contains(labels, store.IssueEpicLabel) {
		return nil
	}
	// createIssueLabel fans the new label out, so open tabs learn it too.
	if _, ie := s.createIssueLabel(ctx, tenant, actor, store.IssueEpicLabel, "#8b5cf6"); ie != nil && ie.token != "label_exists" {
		return ie
	}
	return nil
}

// fanoutIssue sends a frame to every browser socket of the tenant: an issue
// is as readable as the tenant (topics.read, which every open socket held).
func (s *Server) fanoutIssue(ctx context.Context, tenant string, frame map[string]any) {
	s.mu.Lock()
	var targets []*wuiConn
	for c := range s.wui {
		if c.tenant == tenant {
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

// ---- filters and sort (issues-v1 §4) --------------------------------------------

// issueFilter is the list query. Empty sets match everything.
type issueFilter struct {
	status, assignee, label map[string]bool
	reviewer                map[string]bool // SPL-7177; "none" reads as ""
	mine                    string          // SPL-9229: ?mine=1, the caller is the assignee or the reviewer; "" = off
	labelAll                bool            // spec 097 T17: ?label_match=all needs every label; default any
	priority, level         map[int]bool
	before, after           *time.Time
	sort, dir               string          // issues_page.go: the order and its direction
	limit                   int             // ?limit=; 0 = the whole list
	cursor                  *store.Issue    // ?cursor=: the last row of the page before
	epic                    map[int]bool    // SPL-18: rows under these level-1 rows
	parent                  map[int]bool    // rows whose direct parent is one of these
	kind                    map[string]bool // epic | feature | issue | subtask
	viewer                  string          // SPL-1559: the member whose unopened marks the list carries; "" = none
	sheet                   bool            // P5-06: the browser's sheet, read without descriptions
	discussion              string          // spec 153 3.5: only issues linking this topic; "" = any
	includeArchived         bool            // SPL-7077: include archived rows (never deleted ones)
}

// issueSheetStore reads the list without descriptions (P5-06): the sheet
// paints none, and the open issue is the by-number read.
type issueSheetStore interface {
	ListIssueSheet(ctx context.Context, tenant string) ([]store.Issue, error)
}

// issueArchivedStore lists live + archived rows (never deleted ones, SPL-7077).
type issueArchivedStore interface {
	ListIssuesWithArchived(ctx context.Context, tenant string) ([]store.Issue, error)
	ListIssueSheetWithArchived(ctx context.Context, tenant string) ([]store.Issue, error)
}

// issueCounterStore reads the highest number the tenant handed out
// (issue_counters.last_number). SPL-4788: the WUI links a key only up to it,
// so another workspace's key of the same prefix is not a dead link.
type issueCounterStore interface {
	IssueLastNumber(ctx context.Context, tenant string) (int, error)
}

// withLastNumber adds last_number to a list answer when the store has it; a
// failed read leaves it out (the WUI then links every key, as before).
func (s *Server) withLastNumber(ctx context.Context, is store.Issues, tenant string, out map[string]any) map[string]any {
	cs, ok := is.(issueCounterStore)
	if !ok {
		return out
	}
	n, err := cs.IssueLastNumber(ctx, tenant)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("issue last number")
		return out
	}
	out["last_number"] = n
	return out
}

func csvSet(v string) map[string]bool {
	out := map[string]bool{}
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out[p] = true
		}
	}
	return out
}

// noneAsEmpty reads the filter value "none" as the empty field.
func noneAsEmpty(set map[string]bool) map[string]bool {
	if set["none"] {
		delete(set, "none")
		set[""] = true
	}
	return set
}

func intSet(v string, max int) (map[int]bool, bool) {
	out := map[int]bool{}
	for p := range csvSet(v) {
		n, err := strconv.Atoi(p)
		if err != nil || n < 0 || n > max {
			return nil, false
		}
		out[n] = true
	}
	return out, true
}

// normalizeStatus maps a first-set name (in_progress, ...) and 10-archived
// to the status the store keeps, then checks each one; archived and
// non-archived are the SPL-7077 pseudo statuses, and archived turns
// include_archived on.
func (f *issueFilter) normalizeStatus() *issueErr {
	for st := range f.status {
		if st == "10-archived" {
			delete(f.status, st)
			f.status["archived"] = true
			continue
		}
		if n := store.NormalizeIssueStatus(st); n != st {
			delete(f.status, st)
			f.status[n] = true
		}
	}
	for s := range f.status {
		if s == "archived" || s == "non-archived" {
			continue
		}
		if !store.ValidIssueStatus(s) {
			return badIssue("status must be one of " + strings.Join(store.IssueStatuses, ", ") + ", archived, non-archived")
		}
	}
	if f.status["archived"] {
		f.includeArchived = true
	}
	return nil
}

// parseIssueFilter reads ?status=&priority=&level=&assignee=&reviewer=&label=&label_match=
// &deadline_before=&deadline_after=&sort=&dir=&limit=&cursor=. assignee "me" is the caller,
// "none" is unassigned; reviewer "none" is no reviewer; ?mine=1 keeps the
// caller's issues, as assignee or as reviewer (SPL-9229).
func parseIssueFilter(v map[string][]string, me string) (issueFilter, *issueErr) {
	get := func(k string) string {
		if len(v[k]) == 0 {
			return ""
		}
		return v[k][0]
	}
	f := issueFilter{status: csvSet(get("status")), label: csvSet(get("label")), assignee: map[string]bool{},
		reviewer: noneAsEmpty(csvSet(get("reviewer"))), labelAll: get("label_match") == "all",
		includeArchived: cascadeValue(get("include_archived"))}
	if lm := get("label_match"); lm != "" && lm != "any" && lm != "all" {
		return f, badIssue("label_match must be any or all")
	}
	if cascadeValue(get("mine")) {
		if f.mine = me; me == "" {
			return f, badIssue("mine needs a signed-in member or agent")
		}
	}
	if ie := f.normalizeStatus(); ie != nil {
		return f, ie
	}
	for a := range csvSet(get("assignee")) {
		switch a {
		case "me":
			f.assignee[me] = true
		case "none":
			f.assignee[""] = true
		default:
			f.assignee[a] = true
		}
	}
	var ok bool
	if f.priority, ok = intSet(get("priority"), store.IssuePriorityMax); !ok || f.priority[0] {
		return f, badIssue(fmt.Sprintf("prio must be %d..%d", store.IssuePriorityMin, store.IssuePriorityMax))
	}
	if f.level, ok = intSet(get("level"), store.IssueLevelMax); !ok || f.level[0] {
		return f, badIssue(fmt.Sprintf("level must be %d..%d", store.IssueLevelMin, store.IssueLevelMax))
	}
	for k, dst := range map[string]**time.Time{"deadline_before": &f.before, "deadline_after": &f.after} {
		if s := get(k); s != "" {
			t, err := time.Parse(time.RFC3339, s)
			if err != nil {
				return f, badIssue(k + " must be RFC 3339")
			}
			*dst = &t
		}
	}
	for name, dst := range map[string]*map[int]bool{"epic": &f.epic, "parent": &f.parent} {
		*dst = map[int]bool{}
		for e := range csvSet(get(name)) {
			n, ok := store.ParseIssueRef(e)
			if !ok {
				return f, badIssue(name + " must be issue keys like SPL-17")
			}
			(*dst)[n] = true
		}
	}
	if d := get("discussion"); d != "" { // checked here: the column is uuid, Postgres would throw 22P02
		if f.discussion = strings.ToLower(strings.TrimSpace(d)); !uuidRe.MatchString(f.discussion) {
			return f, &issueErr{http.StatusBadRequest, "bad_request", "discussion must be a topic id (a uuid)"}
		}
	}
	f.kind = csvSet(get("kind"))
	for k := range f.kind {
		switch k {
		case store.IssueKindEpic, store.IssueKindFeature, store.IssueKindIssue, "subtask":
		default:
			return f, badIssue("kind must be epic, feature, issue or subtask")
		}
	}
	return f, parseIssuePage(get, &f)
}

func (f issueFilter) match(i store.Issue, get issueGetter) bool {
	kind, epic := treeKind(i, get)
	if !allows(f.kind, kind) {
		return false
	}
	if len(f.epic) > 0 {
		n, ok := store.ParseIssueRef(epic)
		if !ok || !f.epic[n] {
			return false
		}
	}
	if !allows(f.parent, i.Parent) || !f.matchStatus(i) || !allows(f.priority, i.Priority) ||
		!allows(f.level, i.Level) || !allows(f.assignee, i.Assignee) || !allows(f.reviewer, i.Reviewer) ||
		!f.labelsMatch(i.Labels) || (f.mine != "" && i.Assignee != f.mine && i.Reviewer != f.mine) {
		return false
	}
	if f.before != nil && (i.Deadline == nil || !i.Deadline.Before(*f.before)) {
		return false
	}
	if f.after != nil && (i.Deadline == nil || i.Deadline.Before(*f.after)) {
		return false
	}
	return true
}

// matchStatus matches live and archived rows against f.status (SPL-7077):
// an archived row's filter status is "archived" (10-archived); it never matches
// a workflow status or "non-archived", and matches an empty filter only when
// includeArchived is set.
func (f issueFilter) matchStatus(i store.Issue) bool {
	if i.ArchivedAt != nil {
		if len(f.status) > 0 {
			return f.status["archived"]
		}
		return f.includeArchived
	}
	if len(f.status) == 0 {
		return true
	}
	return f.status["non-archived"] || f.status[i.Status]
}

// allows: an empty filter set allows every value, a non-empty one only its own.
func allows[K comparable](set map[K]bool, v K) bool { return len(set) == 0 || set[v] }

// allowsAny: an empty set allows everything, a non-empty one needs one of vs in it.
func allowsAny[K comparable](set map[K]bool, vs []K) bool {
	if len(set) == 0 {
		return true
	}
	for _, v := range vs {
		if set[v] {
			return true
		}
	}
	return false
}

// labelsMatch: ?label= matches any of the labels, or every one with ?label_match=all.
func (f issueFilter) labelsMatch(vs []string) bool {
	if f.labelAll {
		return allowsAll(f.label, vs)
	}
	return allowsAny(f.label, vs)
}

// allowsAll: an empty set allows everything, a non-empty one needs each of its keys in vs.
func allowsAll[K comparable](set map[K]bool, vs []K) bool {
	has := make(map[K]bool, len(vs))
	for _, v := range vs {
		has[v] = true
	}
	for k := range set {
		if !has[k] {
			return false
		}
	}
	return true
}

// issueLister picks the store read for f: live rows, or live + archived
// ones (SPL-7077), each as full rows or as the sheet without descriptions.
func issueLister(is store.Issues, f issueFilter) func(context.Context, string) ([]store.Issue, error) {
	if f.includeArchived {
		if as, ok := is.(issueArchivedStore); ok {
			if f.sheet {
				return as.ListIssueSheetWithArchived
			}
			return as.ListIssuesWithArchived
		}
		return is.ListIssues
	}
	if ss, ok := is.(issueSheetStore); ok && f.sheet {
		return ss.ListIssueSheet
	}
	return is.ListIssues
}

// keepAndCount keeps the rows f matches (and, with ?discussion=, that link
// the topic) and counts them per status; an archived row counts as
// "archived" (SPL-7077), a key present only when f includes archived rows.
func (f issueFilter) keepAndCount(all []store.Issue, get issueGetter, linked map[int]bool) ([]store.Issue, map[string]int) {
	kept := make([]store.Issue, 0, len(all))
	counts := map[string]int{}
	for _, st := range store.IssueStatuses {
		counts[st] = 0
	}
	if f.includeArchived {
		counts["archived"] = 0
	}
	for _, i := range all {
		if (linked == nil || linked[i.Number]) && f.match(i, get) {
			kept = append(kept, i)
			if i.ArchivedAt != nil {
				counts["archived"]++
			} else {
				counts[i.Status]++
			}
		}
	}
	return kept, counts
}

// listIssues is the one list path (browser and agent). A page is f.limit
// rows (0 = the whole list), in the order of issues_page.go.
func (s *Server) listIssues(ctx context.Context, tenant string, f issueFilter) (map[string]any, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return nil, ie
	}
	all, err := issueLister(is, f)(ctx, tenant)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue list")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "issues unavailable"}
	}
	labels, err := is.ListIssueLabels(ctx, tenant)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue labels")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "issues unavailable"}
	}
	prefix, err := is.IssuePrefix(ctx, tenant)
	if err != nil {
		return nil, &issueErr{http.StatusInternalServerError, "internal", "issues unavailable"}
	}
	var linked map[int]bool // spec 153 3.5: ?discussion= keeps the issues linking that topic
	if f.discussion != "" {
		ns, err := is.IssueNumbersByDiscussion(ctx, tenant, f.discussion)
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issues by discussion")
			return nil, &issueErr{http.StatusInternalServerError, "internal", "issues unavailable"}
		}
		linked = make(map[int]bool, len(ns))
		for _, n := range ns {
			linked[n] = true
		}
	}
	get := getterOf(all)
	kept, counts := f.keepAndCount(all, get, linked)
	page, next := pageIssues(kept, f, f.limit)
	opened, ie := s.issuesOpenedBy(ctx, tenant, f.viewer)
	if ie != nil {
		return nil, ie
	}
	links := s.tenantDiscussionLinks(ctx, tenant)
	out := make([]issueJSON, len(page))
	for k, i := range page {
		out[k] = issueRowJSON(i, get)
		if links != nil {
			out[k].Discussions = linksJSON(links[i.Number])
		}
		if f.viewer != "" {
			u := issueUnopened(i, f.viewer, opened)
			out[k].Unopened = &u
		}
	}
	lj := make([]issueLabelJSON, len(labels))
	for k, l := range labels {
		lj[k] = toLabelJSON(l)
	}
	return s.withLastNumber(ctx, is, tenant, map[string]any{"prefix": prefix, "statuses": store.IssueStatuses, "counts": counts, "epics": epicSummaries(all),
		"issues": out, "labels": lj, "channel": IssueChannel,
		"total": len(kept), "next_cursor": next,
		// SPL-1593: the workspace's default discussion; a new issue starts linked to it
		"default_discussion": store.IssueDiscussionDefault(tenant)}), nil
}

func writeIssueErr(w http.ResponseWriter, ie *issueErr) {
	writeErr(w, ie.status, ie.token, ie.detail)
}

// epicSummary is one row of the Issues tab's left-most panel (SPL-18): an
// epic and its issues, the way Linear shows a project's progress. It is over
// every issue of the tenant, never the filtered list.
type epicSummary struct {
	Key      string         `json:"key"`
	Kind     string         `json:"kind"` // epic | feature
	Number   int            `json:"number"`
	Title    string         `json:"title"`
	Status   string         `json:"status"`
	Total    int            `json:"total"`
	Done     int            `json:"done"`
	Canceled int            `json:"canceled"`
	Counts   map[string]int `json:"counts"`
}

// epicSummaries lists the epics, open ones first then by number, with the
// count of their issues per status.
func epicSummaries(all []store.Issue) []epicSummary {
	by := map[int]*epicSummary{}
	out := []*epicSummary{}
	for _, i := range all {
		if !i.IsEpic() || i.ArchivedAt != nil {
			continue
		}
		e := &epicSummary{Key: i.Key(), Kind: i.Kind, Number: i.Number, Title: i.Title, Status: i.Status, Counts: map[string]int{}}
		for _, st := range store.IssueStatuses {
			e.Counts[st] = 0
		}
		by[i.Number] = e
		out = append(out, e)
	}
	for _, i := range all {
		e := by[i.Parent]
		if i.IsEpic() || i.ArchivedAt != nil || e == nil {
			continue
		}
		e.Total++
		e.Counts[i.Status]++
		switch i.Status {
		case store.IssueDone:
			e.Done++
		case store.IssueCanceled:
			e.Canceled++
		}
	}
	closed := func(st string) bool { return st == store.IssueDone || st == store.IssueCanceled }
	sort.SliceStable(out, func(a, b int) bool {
		if ca, cb := closed(out[a].Status), closed(out[b].Status); ca != cb {
			return !ca
		}
		return out[a].Number < out[b].Number
	})
	res := make([]epicSummary, len(out))
	for k, e := range out {
		res[k] = *e
	}
	return res
}

// ---- browser routes --------------------------------------------------------------

func (s *Server) routeIssues(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/view/issues", s.viewHandler(s.handleViewIssues))
	mux.HandleFunc("GET /v1/view/issues/{ref}", s.viewHandler(s.handleViewIssue))
	mux.HandleFunc("GET /v1/view/issues/{ref}/history", s.viewHandler(s.handleViewIssueHistory))
	mux.HandleFunc("GET /v1/issues/{ref}/comments", s.viewHandler(s.handleIssueComments)) // spec 212 M4, issue_comments.go
	mux.HandleFunc("POST /v1/issues", s.handleCreateIssue)
	mux.HandleFunc("PATCH /v1/issues/{ref}", s.handlePatchIssue)
	mux.HandleFunc("DELETE /v1/issues/{ref}", s.handleDeleteIssue)
	mux.HandleFunc("POST /v1/issues/{ref}/archive", s.handleArchiveIssue)
	mux.HandleFunc("POST /v1/issues/{ref}/unarchive", s.handleUnarchiveIssue)
	mux.HandleFunc("POST /v1/issues/{ref}/opened", s.handleIssueOpened)
	mux.HandleFunc("POST /v1/issues/{ref}/discussions", s.handleIssueDiscussionAdd)
	mux.HandleFunc("DELETE /v1/issues/{ref}/discussions/{task}", s.handleIssueDiscussionRemove)
	mux.HandleFunc("POST /v1/topics/{task_id}/issues/move", s.handleTopicIssueMove) // SPL-8900, spec 034 re-incarnate
	mux.HandleFunc("POST /v1/issue-labels", s.handleCreateIssueLabel)
	mux.HandleFunc("OPTIONS /v1/issues", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/comments", s.preflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/archive", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/unarchive", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/opened", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/discussions", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issues/{ref}/discussions/{task}", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/issues/move", s.issuesPreflight)
	mux.HandleFunc("OPTIONS /v1/issue-labels", s.issuesPreflight)
}

func (s *Server) handleViewIssues(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	hum, _ := s.memberID(r, t.ID)
	f, ie := parseIssueFilter(r.URL.Query(), hum)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	f.viewer, f.sheet = hum, true
	out, ie := s.listIssues(r.Context(), t.ID, f)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) handleViewIssue(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	is, ie := s.issueStore()
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	incArch := cascadeValue(r.URL.Query().Get("include_archived"))
	var (
		i   store.Issue
		err error
	)
	if incArch {
		i, err = is.GetIssueAnyState(r.Context(), t.ID, n)
	} else {
		i, err = is.GetIssue(r.Context(), t.ID, n)
	}
	if ie := storeIssueErr(err); ie != nil {
		writeIssueErr(w, ie)
		return
	}
	get := s.storeGetter(r.Context(), t.ID)
	if incArch && (i.ArchivedAt != nil || i.Archived) {
		get = func(p int) (store.Issue, bool) {
			pi, perr := is.GetIssueAnyState(r.Context(), t.ID, p)
			return pi, p != 0 && perr == nil
		}
	}
	out := toIssueJSON(i, get)
	hum, _ := s.memberID(r, t.ID)
	s.withFullDiscussions(r.Context(), t.ID, hum, s.originMemberOf(r), &out)
	if hum != "" {
		opened, ie := s.issuesOpenedBy(r.Context(), t.ID, hum)
		if ie != nil {
			writeIssueErr(w, ie)
			return
		}
		u := issueUnopened(i, hum, opened)
		out.Unopened = &u
	}
	writeJSON(w, http.StatusOK, map[string]any{"issue": out})
}

// issueWriter resolves a browser write: tenant, actor, notes.send, billing.
func (s *Server) issueWriter(w http.ResponseWriter, r *http.Request) (store.Tenant, string, bool) {
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return t, "", false
	}
	if !s.permit(w, r, t.ID, hum, rbac.NotesSend) { // specs/025, per request
		return t, "", false
	}
	if !s.permit(w, r, t.ID, hum, rbac.TopicsManage) { // specs/077 G3
		return t, "", false
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return t, "", false
	}
	actor := hum
	if actor == "" {
		actor = "wui" // the door-off rig
	}
	return t, actor, true
}

func (s *Server) handleCreateIssue(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	q, ok := decodeIssueRequest(w, r)
	if !ok {
		return
	}
	if ie := s.checkIssueAttrs(r.Context(), t.ID, q); ie != nil {
		writeIssueErr(w, ie)
		return
	}
	i, ie := s.createIssue(r.Context(), t.ID, actor, q)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	out := toIssueJSON(i, s.storeGetter(r.Context(), t.ID))
	reader := actor
	if !humanIDRe.MatchString(reader) {
		reader = ""
	}
	s.withFullDiscussions(r.Context(), t.ID, reader, s.originMemberOf(r), &out)
	writeJSON(w, http.StatusCreated, map[string]any{"issue": out})
}

func (s *Server) handlePatchIssue(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	q, ok := decodeIssueRequest(w, r)
	if !ok {
		return
	}
	i, ie := s.updateIssue(r.Context(), t.ID, actor, n, q)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	writeJSON(w, http.StatusOK, epicAutoCloseAnswer(epicCloseAnswer(map[string]any{"issue": toIssueJSON(i, s.storeGetter(r.Context(), t.ID))}, i), i))
}

// mayDeleteIssue (SPL-1027, spec 039 FR-009): the member who created the
// issue, or a role that holds tenant.settings (admin, owner). An issue an
// agent or the hub created is deleted by such a role. The door-off rig (hum
// "") is allowed, as every write there.
func (s *Server) mayDeleteIssue(ctx context.Context, tenant, hum string, i store.Issue) bool {
	if hum == "" || i.CreatedBy == hum {
		return true
	}
	return s.allowed(ctx, hum, tenant, rbac.TenantSettings)
}

// cascadeParam reads ?cascade=1 (or true): the caller asked to take the whole
// epic or feature down with its descendants (SPL-1226). Anything else is false.
func cascadeParam(r *http.Request) bool {
	return cascadeValue(r.URL.Query().Get("cascade"))
}

// cascadeValue is the one reading of a cascade value, for the browser query
// and the agent issue op's Query alike.
func cascadeValue(v string) bool {
	switch v {
	case "1", "true", "yes":
		return true
	}
	return false
}

// descendantKeys renders the descendant numbers a cascade touched as keys, so
// the fanout frame can name every row the tabs must drop (or restore) besides
// the target. prefix is the target's, and every issue of a tenant shares it.
func descendantKeys(prefix string, nums []int) []string {
	keys := make([]string, 0, len(nums))
	for _, n := range nums {
		keys = append(keys, store.IssueKey(prefix, n))
	}
	return keys
}

// handleDeleteIssue is the soft delete of rdb 0071: 200 {issue, descendants} as
// it was, then an `issue` frame with op delete to every tab of the tenant. With
// ?cascade=1 (SPL-1226) it deletes a whole epic or feature and all of its
// descendants in one transaction; without it, a live issue with children is
// still refused (issue_has_children), the behaviour before cascade.
func (s *Server) handleDeleteIssue(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	is, ie := s.issueStore()
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	cur, err := is.GetIssue(r.Context(), t.ID, n)
	if ie := storeIssueErr(err); ie != nil {
		writeIssueErr(w, ie)
		return
	}
	hum := actor
	if hum == "wui" { // issueWriter's door-off rig actor
		hum = ""
	}
	if !s.mayDeleteIssue(r.Context(), t.ID, hum, cur) {
		writeForbidden(w, rbac.TenantSettings, "only the member who created "+cur.Key()+" or an admin may delete it")
		return
	}
	var out store.Issue
	var kids []int
	if cascadeParam(r) {
		out, kids, err = is.DeleteIssueCascade(r.Context(), t.ID, n, actor, s.o.Now())
	} else {
		out, err = is.DeleteIssue(r.Context(), t.ID, n, actor, s.o.Now())
	}
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", t.ID).Int("number", n).Msg("issue delete")
		}
		writeIssueErr(w, ie)
		return
	}
	body := toIssueJSON(out, s.storeGetter(r.Context(), t.ID))
	keys := descendantKeys(out.Prefix, kids)
	s.fanoutIssue(r.Context(), t.ID, map[string]any{"type": issueFrame, "op": "delete", "issue": body, "descendants": keys})
	writeJSON(w, http.StatusOK, map[string]any{"issue": body, "descendants": keys})
}

// handleArchiveIssue is the soft archive of rdb 0084 (SPL-1226): 200
// {issue, descendants}, then an `issue` frame with op archive to every tab.
// ?cascade=1 archives a whole epic or feature and its descendants in one
// transaction; without it a live issue with children is refused. Authority is
// the delete rule (mayDeleteIssue): the creator or an admin.
func (s *Server) handleArchiveIssue(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	is, ie := s.issueStore()
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	cur, err := is.GetIssue(r.Context(), t.ID, n)
	if ie := storeIssueErr(err); ie != nil {
		writeIssueErr(w, ie)
		return
	}
	hum := actor
	if hum == "wui" {
		hum = ""
	}
	if !s.mayDeleteIssue(r.Context(), t.ID, hum, cur) {
		writeForbidden(w, rbac.TenantSettings, "only the member who created "+cur.Key()+" or an admin may archive it")
		return
	}
	now := s.o.Now().UTC()
	out, kids, err := is.ArchiveIssue(r.Context(), t.ID, n, actor, now, cascadeParam(r))
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", t.ID).Int("number", n).Msg("issue archive")
		}
		writeIssueErr(w, ie)
		return
	}
	out.ArchivedAt = &now
	body := toIssueJSON(out, s.storeGetter(r.Context(), t.ID))
	keys := descendantKeys(out.Prefix, kids)
	s.fanoutIssue(r.Context(), t.ID, map[string]any{"type": issueFrame, "op": "archive", "issue": body, "descendants": keys})
	writeJSON(w, http.StatusOK, map[string]any{"issue": body, "descendants": keys})
}

// handleUnarchiveIssue restores an archived issue (rdb 0084). Because an
// archived issue is hidden from every read, its row cannot be fetched to run
// the creator rule, so the authority here is tenant.settings (admin / owner).
// ?cascade=1 restores its archived descendants too. It fans out op create so
// the tabs re-add the target; a client with descendants refetches the list.
func (s *Server) handleUnarchiveIssue(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	hum := actor
	if hum == "wui" {
		hum = ""
	}
	if hum != "" && !s.allowed(r.Context(), hum, t.ID, rbac.TenantSettings) {
		writeForbidden(w, rbac.TenantSettings, "only an admin may restore an archived issue")
		return
	}
	is, ie := s.issueStore()
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	out, kids, err := is.UnarchiveIssue(r.Context(), t.ID, n, actor, s.o.Now(), cascadeParam(r))
	if ie := storeIssueErr(err); ie != nil {
		if ie.status == http.StatusInternalServerError {
			s.o.Log.Error().Err(err).Str("tenant", t.ID).Int("number", n).Msg("issue unarchive")
		}
		writeIssueErr(w, ie)
		return
	}
	out.ArchivedAt = nil
	body := toIssueJSON(out, s.storeGetter(r.Context(), t.ID))
	keys := descendantKeys(out.Prefix, kids)
	s.fanoutIssue(r.Context(), t.ID, map[string]any{"type": issueFrame, "op": "create", "issue": body, "descendants": keys})
	s.afterEpicUnarchive(r.Context(), t.ID, actor, out, kids)
	writeJSON(w, http.StatusOK, map[string]any{"issue": body, "descendants": keys})
}

// createIssueLabel is the one label path (browser and agent).
func (s *Server) createIssueLabel(ctx context.Context, tenant, actor, name, color string) (store.IssueLabel, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return store.IssueLabel{}, ie
	}
	l, err := is.CreateIssueLabel(ctx, store.IssueLabel{TenantID: tenant, Name: name, Color: color, CreatedBy: actor}, s.o.Now())
	if errors.Is(err, store.ErrConflict) {
		return l, &issueErr{http.StatusConflict, "label_exists", "a label with that name exists"}
	}
	if ie := storeIssueErr(err); ie != nil {
		return l, ie
	}
	s.fanoutIssue(ctx, tenant, map[string]any{"type": issueLabelFrame, "label": toLabelJSON(l)})
	return l, nil
}

func (s *Server) handleCreateIssueLabel(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	var body struct {
		Name  string `json:"name"`
		Color string `json:"color"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {name, color?}")
		return
	}
	l, ie := s.createIssueLabel(r.Context(), t.ID, actor, body.Name, body.Color)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"label": toLabelJSON(l)})
}

// issuesPreflight is CORS for POST /v1/issues, PATCH and DELETE
// /v1/issues/{ref} and POST /v1/issue-labels. No new request header.
func (s *Server) issuesPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "POST, PATCH, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}
