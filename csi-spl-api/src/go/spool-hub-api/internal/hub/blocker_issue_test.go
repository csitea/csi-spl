package hub_test

import (
	"bytes"
	"context"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// An unanswered blocker becomes an issue assigned to whoever it tags (owner
// HUM-10, csitea e48433ef msg 2512ff1f; corrected in t1 de3c2cf5 msg
// 26c89f60). Memory, and Postgres under SPOOL_TEST_PG_DSN
// (PRE_PUSH_TIER=full).

// blockerClock is the hub clock the sweep reads; tests move it.
type blockerClock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *blockerClock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *blockerClock) set(t time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = t
}

type blockerRig struct {
	e        *env
	clock    *blockerClock
	base     time.Time
	tid      string
	admin    string // the blocker's author, an admin
	target   string // the person it tags
	bystand  string // another member
	agent    string // a roster agent
	otherTID string
}

func newBlockerRig(t *testing.T, mut ...func(*hub.Options)) *blockerRig {
	t.Helper()
	base := time.Now().UTC().Truncate(time.Second).Add(-30 * time.Minute)
	c := &blockerClock{t: base}
	e := rbacEnv(t, append([]func(*hub.Options){func(o *hub.Options) { o.Now = c.now }}, mut...)...)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	r := &blockerRig{e: e, clock: c, base: base, tid: tid, otherTID: other, agent: "c-123",
		admin: seat(t, e, tid, rbac.Admin), target: seat(t, e, tid, rbac.Developer), bystand: seat(t, e, tid, rbac.Developer)}
	if err := e.st.SetRoster(context.Background(), tid, "box-a", []string{r.agent}, time.Now()); err != nil {
		t.Fatal(err)
	}
	return r
}

// post stores one message in tenant tid, topic task, received at: a DM when
// it is to a person, else a #devel post.
func (r *blockerRig) post(t *testing.T, tid, task, from, to, kind, body string, at time.Time) string {
	t.Helper()
	id, channel := uid.New(), "devel"
	if strings.HasPrefix(to, "HUM-") {
		channel = ""
	}
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, Channel: channel, TS: at,
		FromBox: "box-wui", FromID: from, ToBox: "box-wui", ToID: to, Kind: kind, Body: body,
		Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "sig", Env: []byte(`{"env":1}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := r.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

// sweep runs one sweep at base + d.
func (r *blockerRig) sweep(d time.Duration) hub.BlockerSweepResult {
	r.clock.set(r.base.Add(d))
	return r.e.srv.SweepBlockerIssues(context.Background(), time.Hour)
}

// blockerIssues is the tenant's issues labelled blocker, archived ones too:
// a blocker epic closes and archives itself with its issues when its last
// open one closes (SPL-1729), so the hub's epics are unarchived first.
func (r *blockerRig) blockerIssues(t *testing.T, tid string) []store.Issue {
	t.Helper()
	r.unarchiveBlockerEpics(t, tid)
	all, err := r.e.st.(store.Issues).ListIssues(context.Background(), tid)
	if err != nil {
		t.Fatal(err)
	}
	var out []store.Issue
	for _, i := range all {
		for _, l := range i.Labels {
			if l == store.BlockerIssueLabel {
				out = append(out, i)
			}
		}
	}
	return out
}

// unarchiveBlockerEpics restores every blocker epic the hub made in tid,
// with its issues; their statuses stay.
func (r *blockerRig) unarchiveBlockerEpics(t *testing.T, tid string) {
	t.Helper()
	ctx := context.Background()
	for prev := 0; ; {
		ref, err := r.e.st.(store.BlockerIssues).IssueByTask(ctx, tid, hub.BlockerEpicTask(tid, prev))
		if err != nil {
			return
		}
		if ref.Status == "" {
			r.e.st.(store.Issues).UnarchiveIssue(ctx, tid, ref.Number, "test", time.Now(), true) //nolint:errcheck
		}
		prev = ref.Number
	}
}

// resolvedBy is who set issue number done, from its history: the row's
// updated_by is the unarchive's once blockerIssues restored it.
func (r *blockerRig) resolvedBy(t *testing.T, number int) string {
	t.Helper()
	evs, err := r.e.st.(store.IssueHistories).IssueHistory(context.Background(), r.tid, number)
	if err != nil {
		t.Fatal(err)
	}
	by := ""
	for _, e := range evs {
		if e.Event == store.IssueEventChanged && e.Field == "status" && e.New != nil && *e.New == store.IssueDone {
			by = e.Actor
		}
	}
	return by
}

func (r *blockerRig) kindOf(t *testing.T, msgID string) string {
	t.Helper()
	m, err := r.e.st.GetEditable(context.Background(), r.tid, msgID, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return m.Kind
}

func TestBlockerUnansweredBecomesIssue(t *testing.T) {
	r := newBlockerRig(t)
	task := uid.New()
	id := r.post(t, r.tid, task, r.admin, r.target, "blocker", "Need the prd key rotated\nsecond line", r.base)

	if got := r.sweep(2 * time.Minute); got.Created != 0 {
		t.Fatalf("before N (3 min) the sweep made %d issues", got.Created)
	}
	if got := r.sweep(4 * time.Minute); got.Created != 1 {
		t.Fatalf("after N: created %d, want 1", got.Created)
	}
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 {
		t.Fatalf("want exactly 1 blocker issue, got %d", len(is))
	}
	i := is[0]
	if i.Assignee != r.target || i.CreatedBy != r.admin || i.Status != store.IssueTodo ||
		i.Title != "Need the prd key rotated" || !strings.Contains(i.Description, "(/m/"+id+")") {
		t.Fatalf("issue %+v", i)
	}
	if i.TaskID != store.BlockerIssueTask(r.tid, id, r.target) {
		t.Fatalf("issue topic %s is not the derived one", i.TaskID)
	}
	// A second tick, and a second hub process's tick, make no duplicate.
	if got := r.sweep(5 * time.Minute); got.Created != 0 {
		t.Fatalf("second tick created %d", got.Created)
	}
	if n := len(r.blockerIssues(t, r.tid)); n != 1 {
		t.Fatalf("after a second tick: %d issues, want 1", n)
	}
	// Another workspace sees nothing.
	if n := len(r.blockerIssues(t, r.otherTID)); n != 0 {
		t.Fatalf("the other workspace got %d issues", n)
	}
}

func TestBlockerAnsweredInTimeMakesNoIssue(t *testing.T) {
	r := newBlockerRig(t)
	task := uid.New()
	r.post(t, r.tid, task, r.admin, "ALL-0", "blocker", "@"+r.target+" which bucket?", r.base)
	r.post(t, r.tid, task, r.target, "ALL-0", "note", "the dev one", r.base.Add(time.Minute))
	if got := r.sweep(4 * time.Minute); got.Created != 0 {
		t.Fatalf("an answer by the tagged person before N: created %d, want 0", got.Created)
	}
}

func TestBlockerAnswerBySomeoneElseStillConverts(t *testing.T) {
	r := newBlockerRig(t)
	task := uid.New()
	r.post(t, r.tid, task, r.admin, "ALL-0", "blocker", "@"+r.target+" which bucket?", r.base)
	r.post(t, r.tid, task, r.bystand, "ALL-0", "note", "not me", r.base.Add(time.Minute))
	r.sweep(4 * time.Minute)
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 || is[0].Assignee != r.target {
		t.Fatalf("a reply by someone else: want 1 issue for %s, got %+v", r.target, is)
	}
}

func TestBlockerSettingOffMakesNoIssue(t *testing.T) {
	r := newBlockerRig(t)
	code, out := call(t, r.e, r.tid, http.MethodPatch, "/v1/tenant/settings", r.admin,
		map[string]any{"settings": map[string]any{store.BlockerKeyIssueMinutes: 0}})
	if code != http.StatusOK {
		t.Fatalf("setting N=0: %d %v", code, out)
	}
	r.post(t, r.tid, uid.New(), r.admin, r.target, "blocker", "stuck", r.base)
	if got := r.sweep(30 * time.Minute); got.Created != 0 {
		t.Fatalf("N=0 (off): created %d", got.Created)
	}
	// The setting reads back in force; a value above a day is refused.
	if code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/tenant/settings", r.admin, nil); code != http.StatusOK ||
		out["settings"].(map[string]any)[store.BlockerKeyIssueMinutes] != float64(0) {
		t.Fatalf("read back: %d %v", code, out)
	}
	if code, _ := call(t, r.e, r.tid, http.MethodPatch, "/v1/tenant/settings", r.admin,
		map[string]any{"settings": map[string]any{store.BlockerKeyIssueMinutes: 1441}}); code != http.StatusBadRequest {
		t.Fatalf("N=1441: %d, want 400", code)
	}
}

func TestBlockerToAgentConverts(t *testing.T) {
	r := newBlockerRig(t)
	task := uid.New()
	r.post(t, r.tid, task, r.admin, "ALL-0", "blocker", "@"+r.agent+" the build is red", r.base)
	r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@c-999 nobody here", r.base) // not a roster agent
	r.sweep(4 * time.Minute)
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 || is[0].Assignee != r.agent {
		t.Fatalf("a blocker to an agent: want 1 issue for %s, got %+v", r.agent, is)
	}
	// The agent answers (from its box, as <id>@<box>): the issue resolves.
	r.post(t, r.tid, task, r.agent+"@box-a", "ALL-0", "result", "fixed in abc123", r.base.Add(6*time.Minute))
	if got := r.sweep(7 * time.Minute); got.Resolved != 1 {
		t.Fatalf("agent answer: resolved %d, want 1", got.Resolved)
	}
}

func TestBlockerLateAnswerResolvesIssueAndClearsMark(t *testing.T) {
	r := newBlockerRig(t)
	task := uid.New()
	id := r.post(t, r.tid, task, r.admin, r.target, "blocker", "which bucket?", r.base)
	r.sweep(4 * time.Minute)
	reply := r.post(t, r.tid, task, r.target, r.admin, "note", "the dev bucket, sorry", r.base.Add(10*time.Minute))
	if got := r.sweep(11 * time.Minute); got.Resolved != 1 {
		t.Fatalf("late answer: resolved %d, want 1", got.Resolved)
	}
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 || is[0].Status != store.IssueDone || r.resolvedBy(t, is[0].Number) != r.target {
		t.Fatalf("issue after the late answer: %+v", is)
	}
	// The answer is the resolving comment, on the issue's topic.
	note, ok, err := r.e.st.(store.BlockerIssues).FirstPostAfter(context.Background(), r.tid, is[0].TaskID, hub.PublicNoticeFrom, r.base)
	if err != nil || !ok || !strings.Contains(note.Body, "the dev bucket, sorry") || !strings.Contains(note.Body, "(/m/"+reply+")") {
		t.Fatalf("resolving comment: ok=%v err=%v %q", ok, err, note.Body)
	}
	if k := r.kindOf(t, id); k == "blocker" {
		t.Fatalf("the blocker mark stayed after the issue resolved")
	}
	if got := r.sweep(12 * time.Minute); got.Created+got.Resolved != 0 {
		t.Fatalf("a tick after resolution did %+v", got)
	}
}

func TestBlockerClearingMarkResolvesIssue(t *testing.T) {
	r := newBlockerRig(t)
	id := r.post(t, r.tid, uid.New(), r.admin, r.target, "blocker", "which bucket?", r.base)
	r.sweep(4 * time.Minute)
	code, out := call(t, r.e, r.tid, http.MethodPatch, "/v1/messages/"+id+"/kind", r.admin, map[string]string{"kind": "note"})
	if code != http.StatusOK {
		t.Fatalf("clear mark: %d %v", code, out)
	}
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 || is[0].Status != store.IssueDone {
		t.Fatalf("clearing the mark: issue %+v, want done", is)
	}
}

func TestBlockerResolvingIssueClearsMark(t *testing.T) {
	r := newBlockerRig(t)
	id := r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@"+r.target+" and @"+r.bystand+" which bucket?", r.base)
	r.sweep(4 * time.Minute)
	is := r.blockerIssues(t, r.tid)
	if len(is) != 2 {
		t.Fatalf("two tagged people: %d issues, want 2", len(is))
	}
	code, out := call(t, r.e, r.tid, http.MethodPatch, "/v1/issues/"+is[0].Key(), r.target, map[string]any{"status": store.IssueDone})
	if code != http.StatusOK {
		t.Fatalf("resolve issue: %d %v", code, out)
	}
	if k := r.kindOf(t, id); k != "note" {
		t.Fatalf("message kind %q after its issue resolved, want note", k)
	}
	// The mark is gone, so the other issue made from it resolves too.
	for _, i := range r.blockerIssues(t, r.tid) {
		if i.Status != store.IssueDone {
			t.Fatalf("issue %s still %s after the mark cleared", i.Key(), i.Status)
		}
	}
}

// ---- relayed blockers (RCA 8c64225e C1.1, C1.2) -----------------------------
//
// A line one box relays to another opens with "from_agent: <id>@<box>" and
// is sent under a seated proxy id of that box (spool-fleet-relay.sh); the hub
// stores it verbatim. box-a and box-b are two boxes; c-003 and c-087 are
// proxies there.

// fromAgentRig is newBlockerRig with c-001 and proxy c-003 seated on box-a,
// and c-123 and proxy c-087 on box-b (a bare id on two boxes is ambiguous).
func fromAgentRig(t *testing.T) *blockerRig {
	t.Helper()
	r := newBlockerRig(t)
	for box, ids := range map[string][]string{"box-a": {"c-001", "c-003"}, "box-b": {"c-087", r.agent}} {
		if err := r.e.st.SetRoster(context.Background(), r.tid, box, ids, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	return r
}

// relay stores one DM row as the hub keeps it: from_box/from_id, to_box/to_id.
func (r *blockerRig) relay(t *testing.T, task, from, to, kind, body string, at time.Time) string {
	t.Helper()
	fid, fbox, _ := strings.Cut(from, "@")
	tid, tbox, _ := strings.Cut(to, "@")
	id := uid.New()
	m := store.Message{TenantID: r.tid, MsgID: id, TaskID: task, TS: at,
		FromBox: fbox, FromID: fid, ToBox: tbox, ToID: tid, Kind: kind, Body: body,
		Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "sig", Env: []byte(`{"env":1}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := r.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

// relayedBlocker: c-001 on box-a, proxied by c-003, blocks c-123 on box-b;
// the sweep at 4 min makes its issue.
func (r *blockerRig) relayedBlocker(t *testing.T, task string) (string, store.Issue) {
	t.Helper()
	id := r.relay(t, task, "c-003@box-a", r.agent+"@box-b", "blocker",
		"from_agent: c-001@box-a\nReal blocker subject\nDetails", r.base)
	if got := r.sweep(4 * time.Minute); got.Created != 1 {
		t.Fatalf("relayed blocker: created %d, want 1", got.Created)
	}
	for _, i := range r.blockerIssues(t, r.tid) {
		if strings.Contains(i.Description, "(/m/"+id+")") {
			return id, i
		}
	}
	t.Fatalf("no issue links blocker %s", id)
	return "", store.Issue{}
}

func (r *blockerRig) issueStatus(t *testing.T, number int) string {
	t.Helper()
	for _, i := range r.blockerIssues(t, r.tid) {
		if i.Number == number {
			return i.Status
		}
	}
	t.Fatalf("issue %d not found", number)
	return ""
}

func TestBlockerRelayedTitleAndAuthor(t *testing.T) {
	r := fromAgentRig(t)
	_, i := r.relayedBlocker(t, uid.New())
	if i.Title != "Real blocker subject" || i.CreatedBy != "c-001" || i.Assignee != r.agent {
		t.Fatalf("relayed blocker issue: title %q created_by %q assignee %q", i.Title, i.CreatedBy, i.Assignee)
	}
	// SPL-7794: every new issue opens with its Why: paragraph
	if strings.Contains(i.Description, "from_agent:") || !strings.Contains(i.Description, "Unanswered blocker from c-001 ") ||
		!strings.HasPrefix(i.Description, "Why: an agent asked a question it cannot go on without") {
		t.Fatalf("relayed blocker description: %q", i.Description)
	}
}

func TestBlockerRelayedSelfSendMakesNoIssue(t *testing.T) {
	r := fromAgentRig(t)
	r.relay(t, uid.New(), "c-003@box-a", "c-001@box-b", "blocker", "from_agent: c-001@box-a\nWATCHDOG: x", r.base)
	if got := r.sweep(4 * time.Minute); got.Created != 0 {
		t.Fatalf("c-001 to c-001 through proxy c-003: created %d, want 0", got.Created)
	}
}

func TestBlockerRelayedAnswerFromAssigneeBoxResolves(t *testing.T) {
	r := fromAgentRig(t)
	task := uid.New()
	_, i := r.relayedBlocker(t, task)
	r.relay(t, task, "c-087@box-b", "c-001@box-a", "result", "from_agent: "+r.agent+"@box-b\ndone", r.base.Add(6*time.Minute))
	if got := r.sweep(7 * time.Minute); got.Resolved != 1 || r.issueStatus(t, i.Number) != store.IssueDone {
		t.Fatalf("relayed answer by %s@box-b: resolved %d", r.agent, got.Resolved)
	}
}

// The three false matches of RCA section 2.3 mechanism C: none resolves.
func TestBlockerFalseMatchesDoNotResolve(t *testing.T) {
	cases := map[string]func(r *blockerRig, task, blocker string){
		"another agent relayed under a proxy id equal to the assignee": func(r *blockerRig, task, _ string) {
			r.relay(t, task, r.agent+"@box-b", "c-001@box-a", "note", "from_agent: c-087@box-b\nnot an answer", r.base.Add(6*time.Minute))
		},
		"the same bare id on the other box": func(r *blockerRig, task, _ string) {
			r.relay(t, task, r.agent+"@box-a", "c-001@box-a", "note", "status card", r.base.Add(6*time.Minute))
		},
		"an unrelated post by the assignee in a shared topic": func(r *blockerRig, task, _ string) {
			newer := r.relay(t, task, "c-003@box-a", r.agent+"@box-b", "blocker", "from_agent: c-001@box-a\nthe next alarm", r.base.Add(5*time.Minute))
			r.relay(t, task, r.agent+"@box-b", "c-001@box-a", "note", "re "+newer[:8]+": handled", r.base.Add(6*time.Minute))
		},
	}
	for name, answer := range cases {
		t.Run(name, func(t *testing.T) {
			r := fromAgentRig(t)
			task := uid.New()
			id, i := r.relayedBlocker(t, task)
			answer(r, task, id)
			r.sweep(7 * time.Minute)
			if s := r.issueStatus(t, i.Number); s != store.IssueTodo {
				t.Fatalf("issue %s after a non-answer, want todo", s)
			}
		})
	}
}

// A shared topic: the answer that references the blocker resolves it.
func TestBlockerSharedTopicReferenceResolves(t *testing.T) {
	r := fromAgentRig(t)
	task := uid.New()
	id, i := r.relayedBlocker(t, task)
	r.relay(t, task, "c-003@box-a", r.agent+"@box-b", "blocker", "from_agent: c-001@box-a\nthe next alarm", r.base.Add(5*time.Minute))
	r.relay(t, task, r.agent+"@box-b", "c-001@box-a", "note", "re BLOCKER "+id[:8]+": done", r.base.Add(6*time.Minute))
	if r.sweep(7 * time.Minute); r.issueStatus(t, i.Number) != store.IssueDone {
		t.Fatalf("an answer naming %s in a shared topic did not resolve its issue", id[:8])
	}
}

// Role rotation: the role id answers from its new box with a reference.
func TestBlockerRotatedRoleAnswerWithReferenceResolves(t *testing.T) {
	r := fromAgentRig(t)
	task := uid.New()
	id, i := r.relayedBlocker(t, task)
	r.relay(t, task, r.agent+"@box-a", "c-001@box-a", "note", "re "+id[:8]+": go", r.base.Add(6*time.Minute))
	if got := r.sweep(7 * time.Minute); got.Resolved != 1 || r.issueStatus(t, i.Number) != store.IssueDone {
		t.Fatalf("rotated role answering %s from box-a: resolved %d", id[:8], got.Resolved)
	}
}

// C1.2: an answer after the 24 h window still resolves, on a long tick.
func TestBlockerAnswerAfterADayResolvesOnLongTick(t *testing.T) {
	r := fromAgentRig(t)
	task := uid.New()
	_, i := r.relayedBlocker(t, task)
	r.relay(t, task, r.agent+"@box-b", "c-001@box-a", "result", "late, but here", r.base.Add(30*time.Hour))
	r.clock.set(r.base.Add(31 * time.Hour))
	if got := r.e.srv.SweepBlockerIssues(context.Background(), time.Hour); got.Resolved != 0 {
		t.Fatalf("a short tick resolved %d: it reads one hour only", got.Resolved)
	}
	if got := r.e.srv.SweepBlockerIssues(context.Background(), 24*time.Hour); got.Resolved != 1 || r.issueStatus(t, i.Number) != store.IssueDone {
		t.Fatalf("long tick 31 h on: resolved %d, want 1", got.Resolved)
	}
	if got := r.e.srv.SweepBlockerIssues(context.Background(), 24*time.Hour); got.Resolved != 0 {
		t.Fatalf("a second long tick resolved %d again", got.Resolved)
	}
}

// ---- a role id seated on two boxes (SPL-4924) -------------------------------
//
// c-001 is announced by box-a and box-b, so its bare id names nobody
// (locateAgent: ambiguous_agent). to_box says which one a blocker asked.

// logBuf is the hub's log in a test: the hub's goroutines write while it reads.
type logBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (l *logBuf) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.b.Write(p)
}

func (l *logBuf) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.b.String()
}

// twoBoxRoleRig seats c-001 on box-a and box-b, c-123 on box-b only, and
// keeps the hub's log.
func twoBoxRoleRig(t *testing.T) (*blockerRig, *logBuf) {
	t.Helper()
	l := &logBuf{}
	r := newBlockerRig(t, func(o *hub.Options) { o.Log = zerolog.New(l) })
	for box, ids := range map[string][]string{"box-a": {"c-001"}, "box-b": {"c-001", r.agent}} {
		if err := r.e.st.SetRoster(context.Background(), r.tid, box, ids, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	return r, l
}

func TestBlockerToTwoBoxRoleIDNamesTheAskedSeat(t *testing.T) {
	for _, box := range []string{"box-a", "box-b"} {
		t.Run(box, func(t *testing.T) {
			r, _ := twoBoxRoleRig(t)
			task := uid.New()
			id := r.relay(t, task, r.agent+"@box-b", "c-001@"+box, "blocker", "Role seat, answer me", r.base)
			if got := r.sweep(4 * time.Minute); got.Created != 1 {
				t.Fatalf("a blocker to c-001 on %s: created %d, want 1", box, got.Created)
			}
			is := r.blockerIssues(t, r.tid)
			if len(is) != 1 || is[0].Assignee != "c-001@"+box || is[0].TaskID != store.BlockerIssueTask(r.tid, id, "c-001") {
				t.Fatalf("want 1 issue for c-001@%s on the bare id's topic, got %+v", box, is)
			}
			if got := r.sweep(5 * time.Minute); got.Created != 0 {
				t.Fatalf("second tick created %d", got.Created)
			}
			r.relay(t, task, "c-001@"+box, r.agent+"@box-b", "result", "answered", r.base.Add(6*time.Minute))
			if got := r.sweep(7 * time.Minute); got.Resolved != 1 || r.issueStatus(t, is[0].Number) != store.IssueDone {
				t.Fatalf("the asked seat's answer: resolved %d", got.Resolved)
			}
		})
	}
}

// The other seat of the role id is another agent: its post does not answer.
func TestBlockerToTwoBoxRoleIDOtherSeatDoesNotAnswer(t *testing.T) {
	r, _ := twoBoxRoleRig(t)
	task := uid.New()
	r.relay(t, task, r.agent+"@box-b", "c-001@box-a", "blocker", "Role seat, answer me", r.base)
	r.sweep(4 * time.Minute)
	is := r.blockerIssues(t, r.tid)
	if len(is) != 1 {
		t.Fatalf("want 1 issue, got %+v", is)
	}
	r.relay(t, task, "c-001@box-b", r.agent+"@box-b", "note", "status card", r.base.Add(6*time.Minute))
	if r.sweep(7 * time.Minute); r.issueStatus(t, is[0].Number) != store.IssueTodo {
		t.Fatalf("a post by c-001@box-b resolved the blocker to c-001@box-a")
	}
}

// A bare @mention says no box: no issue, and the log says why. So does a
// tagged one today: MentionedIDs drops the @box. An id on one box converts.
func TestBlockerAmbiguousMentionIsLogged(t *testing.T) {
	r, l := twoBoxRoleRig(t)
	bare := r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@c-001 which seat?", r.base)
	if got := r.sweep(4 * time.Minute); got.Created != 0 {
		t.Fatalf("a bare @c-001 on two boxes: created %d, want 0", got.Created)
	}
	line := ambiguousLine(l.String(), bare)
	if !strings.Contains(line, `"level":"warn"`) || !strings.Contains(line, `"assignee":"c-001"`) {
		t.Fatalf("no warn with msg_id %s and the id: %q in\n%s", bare, line, l.String())
	}
	tagged := r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@c-001@box-b which seat?", r.base)
	r.sweep(5 * time.Minute)
	if ambiguousLine(l.String(), tagged) == "" {
		t.Fatalf("no warn for the tagged mention %s in\n%s", tagged, l.String())
	}
	// CONTROL: the same sweep converts the id one box announces.
	r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@"+r.agent+" the build is red", r.base)
	r.sweep(6 * time.Minute)
	if is := r.blockerIssues(t, r.tid); len(is) != 1 || is[0].Assignee != r.agent {
		t.Fatalf("CONTROL: want 1 issue for %s, got %+v", r.agent, is)
	}
}

// A recipient whose to_box does not seat it (a browser DM carries box-wui)
// stays ambiguous: no issue, logged.
func TestBlockerRecipientToBoxNotSeatedIsLogged(t *testing.T) {
	r, l := twoBoxRoleRig(t)
	id := r.post(t, r.tid, uid.New(), r.admin, "c-001", "blocker", "which seat?", r.base)
	if got := r.sweep(4 * time.Minute); got.Created != 0 {
		t.Fatalf("to_box box-wui: created %d, want 0", got.Created)
	}
	if ambiguousLine(l.String(), id) == "" {
		t.Fatalf("no warn for msg_id %s in\n%s", id, l.String())
	}
}

// An id nobody announces stays quiet: a retired agent tagged is no alarm.
func TestBlockerUnknownMentionIsNotLogged(t *testing.T) {
	r, l := twoBoxRoleRig(t)
	id := r.post(t, r.tid, uid.New(), r.admin, "ALL-0", "blocker", "@c-999 nobody here", r.base)
	if got := r.sweep(4 * time.Minute); got.Created != 0 {
		t.Fatalf("an unknown id: created %d, want 0", got.Created)
	}
	if line := ambiguousLine(l.String(), id); line != "" {
		t.Fatalf("an unknown id was logged as ambiguous: %q", line)
	}
}

// The owner's "Make an issue" takes the same path as the sweep.
func TestOwnerMakesIssueOfBlockerToTwoBoxRoleID(t *testing.T) {
	r, _ := twoBoxRoleRig(t)
	owner := seat(t, r.e, r.tid, rbac.BizOwner)
	id := r.relay(t, uid.New(), owner+"@box-wui", "c-001@box-a", "blocker", "Role seat, answer me", r.base)
	code, out := call(t, r.e, r.tid, http.MethodPost, "/v1/messages/"+id+"/issue", owner, map[string]any{})
	if code != http.StatusCreated {
		t.Fatalf("make an issue: %d %v", code, out)
	}
	if is := r.blockerIssues(t, r.tid); len(is) != 1 || is[0].Assignee != "c-001@box-a" {
		t.Fatalf("want 1 issue for c-001@box-a, got %+v", is)
	}
}

// ambiguousLine is the log line that says msgID's assignee stayed ambiguous.
func ambiguousLine(log, msgID string) string {
	for _, line := range strings.Split(log, "\n") {
		if strings.Contains(line, msgID) && strings.Contains(line, "ambiguous") {
			return line
		}
	}
	return ""
}
