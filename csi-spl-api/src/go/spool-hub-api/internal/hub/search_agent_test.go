package hub_test

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 209 row C2 (SPL-9573): an agent token on GET /v1/view/search. box-a
// seats c-101 in #ops, #away (pinned to box-b), #mute (its agents do not
// hear) and #vault (private), and c-102, dedicated to #ops, in #shut: #shut's
// posts are its to tail, not its files. box-l is locked to a person.
type agentSearchRig struct {
	e       *env
	tid     string
	a, b, l *box
	owner   string
	what    map[string]string // msg id, and file id, to the row's name
	task    map[string]string // the row's name to its topic
	opened  map[string]bool   // the topics that have a card
	now     time.Time
}

// agentRows is the fixture: every body is "zebra <what>", every row carries
// the file zebra-<what>.txt. find: m the box finds the message and its topic,
// f its file too.
var agentRows = []struct{ what, topic, ch, from, fromBox, to, toBox, find string }{
	{"ops", "1", "ops", "HUM-1", "box-wui", "ALL-0", "box-wui", "mf"},
	{"ops-reply", "1", "ops", "HUM-2", "box-wui", "ALL-0", "box-wui", "mf"},
	{"own-dm", "2", "", "c-101", "box-a", "HUM-2", "box-wui", "mf"},
	{"shut", "3", "shut", "HUM-1", "box-wui", "ALL-0", "box-wui", "m"},
	{"people-dm", "4", "", "HUM-1", "box-wui", "HUM-2", "box-wui", ""},
	{"yard", "5", "yard", "HUM-1", "box-wui", "ALL-0", "box-wui", ""}, // no seat
	{"away", "6", "away", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
	{"mute", "7", "mute", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
	{"vault", "8", "vault", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
	{"flag", "9", "ops", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
	{"locked", "10", "ops", "c-103", "box-l", "ALL-0", "box-wui", ""},
	{"locked-topic", "10", "ops", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
	{"locked-dm", "11", "", "c-103", "box-l", "c-101", "box-a", ""},
}

func agentSearchHub(t *testing.T, mut ...func(*hub.Options)) *agentSearchRig {
	t.Helper()
	e := rbacEnv(t, append([]func(*hub.Options){func(o *hub.Options) { o.SearchRatePerMin = 1000 }}, mut...)...)
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	tid, _ := e.tenant()
	r := &agentSearchRig{e: e, tid: tid, now: now, what: map[string]string{}, task: map[string]string{}, opened: map[string]bool{}}
	r.a, r.b, r.l = e.box(tid, "box-a", "c-101", "c-102"), e.box(tid, "box-b", "c-104"), e.box(tid, "box-l", "c-103")
	for _, b := range []*box{r.a, r.b, r.l} {
		e.pin(tid, b)
		b.c.Sync(ctx) //nolint:errcheck
	}
	r.owner = seat(t, e, tid, rbac.Developer)
	do := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	for _, ch := range []string{"ops", "shut", "yard", "away", "mute", "vault"} {
		do(e.st.CreateChannel(ctx, store.Channel{TenantID: tid, ChannelID: ch, Name: ch, CreatedBy: "hub", CreatedAt: now}))
	}
	for _, s := range [][3]string{{"ops", "box-a", "c-101"}, {"away", "box-a", "c-101"}, {"mute", "box-a", "c-101"},
		{"vault", "box-a", "c-101"}, {"shut", "box-a", "c-102"}, {"ops", "box-l", "c-103"}} {
		do(e.st.InviteChannelAgent(ctx, tid, s[0], s[1], s[2], now))
	}
	ds := e.st.(store.DedicatedStore)
	_, err := ds.SetDedicatedBinding(ctx, store.DedicatedBinding{TenantID: tid, AgentID: "c-102", BoxID: "box-a", ScopeType: store.ScopeChannel, ScopeID: "ops", BoundBy: "HUM-1"})
	do(err)
	do(ds.SetPrivateScope(ctx, tid, store.ScopeChannel, "vault", true, now))
	do(e.st.SetChannelBoxPins(ctx, tid, "away", []string{"box-b"}, "HUM-1"))
	do(e.st.(store.ChannelHumansOnly).SetChannelHumansOnly(ctx, tid, "mute", true, now))
	tasks := map[string]string{}
	for i, m := range agentRows {
		if tasks[m.topic] == "" {
			tasks[m.topic] = uuidV4()
		}
		r.task[m.what] = tasks[m.topic]
		r.put(t, m.what, tasks[m.topic], m.ch, [4]string{m.from, m.fromBox, m.to, m.toBox}, now.Add(time.Duration(i-100)*time.Second))
	}
	do(ds.SetPrivateScope(ctx, tid, store.ScopeTopic, tasks["9"], true, now))
	lockTo(t, e, tid, r.l, r.owner)
	return r
}

// put stores one row with a real envelope and an uploaded file.
func (r *agentSearchRig) put(t *testing.T, what, task, ch string, ends [4]string, at time.Time) string {
	t.Helper()
	blob := "zebra file " + what + " of " + r.tid
	sum := sha256.Sum256([]byte(blob))
	id, file := uuidV4(), hex.EncodeToString(sum[:])
	req, _ := http.NewRequest(http.MethodPost, r.e.url(r.tid)+"/v1/files", strings.NewReader(blob))
	req.Header.Set("Authorization", "Bearer "+r.e.uploadToken(r.tid, r.b))
	resp, err := r.e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		t.Fatalf("upload %s: %d", what, resp.StatusCode)
	}
	files := `[{"mode":"blob","kind":"file","file_id":"` + file + `","name":"zebra-` + what + `.txt","bytes":` + fmt.Sprint(len(blob)) + `}]`
	inner := `{"v":1,"msg_id":"` + id + `","task_id":"` + task + `","from":"` + ends[0] + `","to":"` + ends[2] + `","kind":"note","body":"zebra ` + what +
		`","ts":"` + at.Format(time.RFC3339Nano) + `","files":` + files + `}`
	parent := 0
	if !r.opened[task] { // the topic's first row is its card: the tail's door reads the channel there
		parent, r.opened[task] = 1, true
	}
	m := store.Message{IsParent: parent, TenantID: r.tid, MsgID: id, TaskID: task, Channel: ch, TS: at, FromID: ends[0], FromBox: ends[1], ToID: ends[2], ToBox: ends[3],
		Kind: "note", Body: "zebra " + what, Files: []byte(files), Msg: []byte(inner), EnvSig: "sig",
		Env:        []byte(`{"from_box":"` + ends[1] + `","to_box":"` + ends[3] + `","msg":` + inner + `,"sig":""}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if ok, err := r.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(ok, err)
	}
	r.what[id], r.what[file] = what, what
	return id
}

func bearer(tok string) []string { return []string{"Authorization", "Bearer " + tok} }

// found is what one answer shows: the rows' names per section, sorted; a topic
// as "title/count".
func (r *agentSearchRig) found(t *testing.T, ans searchResp) (msgs, topics, files []string) {
	t.Helper()
	for _, m := range ans.Groups["messages"].Results {
		msgs = append(msgs, r.what[m["msg_id"].(string)])
	}
	for _, m := range ans.Groups["topics"].Results {
		topics = append(topics, fmt.Sprintf("%s/%v", m["title"].(map[string]any)["text"], m["count"]))
	}
	for _, m := range ans.Groups["files"].Results {
		files = append(files, r.what[m["file_id"].(string)])
	}
	slices.Sort(msgs)
	slices.Sort(topics)
	slices.Sort(files)
	return msgs, topics, files
}

func (r *agentSearchRig) search(t *testing.T, b *box, q, extra string) searchResp {
	t.Helper()
	code, _, ans, raw := searchGet(t, r.e, r.tid, q, extra, bearer(r.e.uploadToken(r.tid, b))...)
	if code != http.StatusOK {
		t.Fatalf("%s searches %q%s: %d %v", b.id, q, extra, code, raw)
	}
	return ans
}

// An agent finds the message, the topic and the file its box may read, through
// the route and through a saved view, and nothing of any other row. What it is
// shown is a subset of what its tail and the file route give it.
func TestAgentSearchReadsWhatItsBoxMay(t *testing.T) {
	r := agentSearchHub(t)
	other, _ := r.e.tenant()
	rb := *r
	rb.tid, rb.b = other, r.e.box(other, "box-b", "c-104")
	r.e.pin(other, rb.b)
	rb.put(t, "other-workspace", uuidV4(), "ops", [4]string{"HUM-1", "box-wui", "ALL-0", "box-wui"}, r.now)
	var wantM, wantF []string
	for _, m := range agentRows {
		if strings.Contains(m.find, "m") {
			wantM = append(wantM, m.what)
		}
		if strings.Contains(m.find, "f") {
			wantF = append(wantF, m.what)
		}
	}
	slices.Sort(wantM)
	slices.Sort(wantF)
	wantT := []string{"zebra ops/2", "zebra own-dm/1", "zebra shut/1"}
	check := func(how string, ans searchResp) {
		t.Helper()
		m, tp, f := r.found(t, ans)
		if !slices.Equal(m, wantM) || !slices.Equal(tp, wantT) || !slices.Equal(f, wantF) {
			t.Errorf("%s:\n messages %v\n     want %v\n topics %v\n   want %v\n files %v\n  want %v", how, m, wantM, tp, wantT, f, wantF)
		}
	}
	check("the route", r.search(t, r.a, "zebra OR from:nobody", "&limit=20"))
	check("by relevance", r.search(t, r.a, "zebra OR from:nobody", "&limit=20&sort=relevance"))
	ctx := context.Background()
	if _, err := action.View(ctx, r.a.cfg, action.ViewArgs{Op: "save", Name: "Z", Q: "zebra OR from:nobody", Types: "message,topic,file", Hub: r.a.c}); err != nil {
		t.Fatal(err)
	}
	out, err := action.View(ctx, r.a.cfg, action.ViewArgs{Op: "run", View: "z", Hub: r.a.c})
	if err != nil {
		t.Fatalf("run a saved view: %v", err)
	}
	var ans searchResp
	if err := json.Unmarshal(out, &ans); err != nil {
		t.Fatal(err)
	}
	check("a saved view", ans)

	sess, err := r.a.c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(sess)
	var tailed []string
	for _, task := range slices.Compact(slices.Sorted(func(yield func(string) bool) {
		for _, v := range r.task {
			if !yield(v) {
				return
			}
		}
	})) {
		if _, err := sess.Tail(ctx, task, false, func(env *wire.Envelope) {
			m, _ := env.Inner()
			tailed = append(tailed, strings.TrimPrefix(m.Body, "zebra "))
		}); err != nil {
			t.Fatal(err)
		}
	}
	for _, m := range wantM {
		if !slices.Contains(tailed, m) {
			t.Errorf("the search shows %s, its tail does not (%v)", m, tailed)
		}
	}
	tok := r.e.uploadToken(r.tid, r.a)
	for id, what := range r.what {
		if len(id) != 64 || !slices.Contains(wantF, what) && what != "shut" {
			continue
		}
		if code, _, _ := viewGet(t, r.e, r.tid, "/v1/files/"+id, bearer(tok)...); (code == http.StatusOK) != slices.Contains(wantF, what) {
			t.Errorf("file %s: the file route answers %d, the search shows it: %v", what, code, slices.Contains(wantF, what))
		}
	}
}

// The other sections are empty, each named, with one notice; the box's rows do
// not leak through them.
func TestAgentSearchClosedSections(t *testing.T) {
	r := agentSearchHub(t)
	ctx := context.Background()
	if err := r.e.st.SetRoster(ctx, r.tid, "box-a", []string{"c-101"}, r.now); err != nil {
		t.Fatal(err)
	}
	for _, ty := range []string{"issue", "doc", "contact", "robot", "user", "channel", "box", "tenant", "event", "calendar", "file_line"} {
		_, _, ans, raw := searchGet(t, r.e, r.tid, "type:"+ty+" a", "", bearer(r.e.uploadToken(r.tid, r.a))...)
		if len(ans.Groups) != 1 || fmt.Sprint(raw["notices"]) != "[agent_section_closed]" {
			t.Errorf("type:%s: %v", ty, raw)
		}
		for g, s := range ans.Groups {
			if len(s.Results) != 0 || s.Next != nil {
				t.Errorf("type:%s shows %s to an agent: %v", ty, g, s.Results)
			}
		}
	}
	code, _, _, raw := searchGet(t, r.e, r.tid, "a", "", bearer(r.e.uploadToken(r.tid, r.a))...)
	if code != http.StatusOK || fmt.Sprint(raw["notices"]) != "[agent_section_closed]" {
		t.Errorf("a plain word: %d %v, want the notice once", code, raw["notices"])
	}
	// the box in the room of a person still sees the person's own answer
	if _, _, p, _ := searchGet(t, r.e, r.tid, "type:box box", "", memberHeader, r.owner); len(p.Groups["boxes"].Results) == 0 {
		t.Error("CONTROL: a person's box section is empty")
	}
}

// A locked topic leaves no trace: no short page, no cursor, and a lock set
// between two pages holds on the second. The locked box itself still reads.
func TestAgentSearchLock(t *testing.T) {
	r := agentSearchHub(t)
	for _, q := range []string{"type:message locked", "type:topic locked", "type:file filename:locked", "type:message topic:" + r.task["locked"]} {
		ans := r.search(t, r.a, q, "&limit=1")
		for g, s := range ans.Groups {
			if len(s.Results) != 0 || s.Next != nil {
				t.Errorf("%q: %s shows %v, next %v", q, g, s.Results, s.Next)
			}
		}
	}
	if m, _, _ := r.found(t, r.search(t, r.l, "type:message zebra from:c-103", "")); !slices.Equal(m, []string{"locked", "locked-dm"}) {
		t.Errorf("box-l finds %v of its own posts", m)
	}
	// newest first: two pages of one, walked past the hidden rows between them
	for _, sort := range []string{"", "&sort=relevance"} {
		var walked []string
		extra := "&limit=1" + sort
		for range 20 {
			s := r.search(t, r.a, "type:message zebra", extra).Groups["messages"]
			for _, m := range s.Results {
				walked = append(walked, r.what[m["msg_id"].(string)])
			}
			if s.Next == nil {
				break
			}
			raw, _ := base64.RawURLEncoding.DecodeString(*s.Next)
			for id, what := range r.what {
				if strings.HasPrefix(what, "locked") && strings.Contains(string(raw), id) {
					t.Errorf("a cursor names the hidden row %s: %s", what, raw)
				}
			}
			extra = "&limit=1" + sort + "&cursor=" + url.QueryEscape(*s.Next)
		}
		slices.Sort(walked)
		if want := []string{"ops", "ops-reply", "own-dm", "shut"}; !slices.Equal(walked, want) {
			t.Errorf("sort %q: walked %v, want %v", sort, walked, want)
		}
	}
	// box-b posts in #ops; page 1 is before its lock, page 2 after
	task := uuidV4()
	for i, w := range []string{"late-1", "late-2"} {
		r.put(t, w, task, "ops", [4]string{"c-104", "box-b", "ALL-0", "box-wui"}, r.now.Add(time.Duration(i)*time.Second))
	}
	p1 := r.search(t, r.a, "type:message zebra", "&limit=1").Groups["messages"]
	if len(p1.Results) != 1 || r.what[p1.Results[0]["msg_id"].(string)] != "late-2" || p1.Next == nil {
		t.Fatalf("page 1: %+v", p1)
	}
	lockTo(t, r.e, r.tid, r.b, r.owner)
	p2 := r.search(t, r.a, "type:message zebra", "&limit=1&cursor="+url.QueryEscape(*p1.Next))
	if m, _, _ := r.found(t, p2); !slices.Equal(m, []string{"shut"}) {
		t.Errorf("page 2 after the lock: %v, want [shut]", m)
	}
}

// Who is let in, and as whom.
func TestAgentSearchDoor(t *testing.T) {
	r := agentSearchHub(t)
	tok := r.e.uploadToken(r.tid, r.a)
	const q = "type:message zebra"
	path := "/v1/view/search?q=" + url.QueryEscape(q)
	other, _ := r.e.tenant()
	wui := uploadToken(t, r.e, r.tid, r.owner)
	person := []string{memberHeader, r.owner}
	pcode, _, pwant := viewGet(t, r.e, r.tid, path, person...)
	if pcode != http.StatusOK {
		t.Fatalf("a person: %d", pcode)
	}
	for _, c := range []struct {
		who, tenant string
		hdr         []string
		code        int
		token       string
	}{
		{"a token of another workspace", other, bearer(tok), http.StatusForbidden, "tenant_mismatch"},
		{"a dead token, door off", r.tid, bearer("dead"), http.StatusUnauthorized, "door"},
	} {
		if code, _, b := viewGet(t, r.e, c.tenant, path, c.hdr...); code != c.code || errToken(b) != c.token {
			t.Errorf("%s: %d %s, want %d %s", c.who, code, b, c.code, c.token)
		}
	}
	if code, _, b := viewGet(t, r.e, r.tid, path, append(person, bearer(wui)...)...); code != http.StatusOK || string(b) != string(pwant) {
		t.Errorf("a person with a browser token: %d, the answer changed:\n%s\n%s", code, b, pwant)
	}
	for _, y := range []string{"is:unanswered", "-is:unanswered", "zebra OR is:unanswered", "assignee:me", "-assignee:me"} {
		if code, _, b := viewGet(t, r.e, r.tid, "/v1/view/search?q="+url.QueryEscape(y), bearer(tok)...); code != http.StatusBadRequest || errToken(b) != "bad_query" {
			t.Errorf("%q: %d %s, want 400 bad_query", y, code, b)
		}
	}
	// a cursor is its reader's: a person's, an agent's and another box's
	next := func(hdr []string) string {
		_, _, ans, raw := searchGet(t, r.e, r.tid, q, "&limit=1", hdr...)
		if ans.Groups["messages"].Next == nil {
			t.Fatalf("no second page: %v", raw)
		}
		return "&limit=1&cursor=" + url.QueryEscape(*ans.Groups["messages"].Next)
	}
	if err := r.e.st.AddChannelHumans(context.Background(), r.tid, "ops", []string{r.owner}, "hub", r.now); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		who       string
		from, use []string
	}{{"a person's, by an agent", person, bearer(tok)}, {"an agent's, by a person", bearer(tok), person},
		{"another box's", bearer(tok), bearer(r.e.uploadToken(r.tid, r.l))}} {
		if code, _, b := viewGet(t, r.e, r.tid, path+next(c.from), c.use...); code != http.StatusBadRequest || errToken(b) != "bad_cursor" {
			t.Errorf("%s cursor: %d %s, want 400 bad_cursor", c.who, code, b)
		}
	}
	if err := r.e.st.RevokePin(context.Background(), r.tid, "box-a", time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	if code, _, b := viewGet(t, r.e, r.tid, path, bearer(tok)...); code != http.StatusUnauthorized || errToken(b) != "door" {
		t.Errorf("a revoked box's token: %d %s, want 401 door", code, b)
	}
}

// Behind the session door an agent token is let in; a browser token, a dead
// token and none are not. Each box has its own rate.
func TestAgentSearchSessionDoorAndRate(t *testing.T) {
	r := agentSearchHub(t, func(o *hub.Options) { o.ViewDoor, o.SearchRatePerMin = hub.ViewDoorToken, 2 })
	tok := r.e.uploadToken(r.tid, r.a)
	const path = "/v1/view/search?q=zebra"
	for _, hdr := range [][]string{nil, bearer("dead")} {
		if code, _, b := viewGet(t, r.e, r.tid, path, hdr...); code != http.StatusUnauthorized || errToken(b) != "view_door" {
			t.Errorf("%v: %d %s, want 401 view_door", hdr, code, b)
		}
	}
	for i, want := range []int{http.StatusOK, http.StatusOK, http.StatusTooManyRequests} {
		if code, _, b := viewGet(t, r.e, r.tid, path, bearer(tok)...); code != want {
			t.Errorf("search %d of box-a: %d %s, want %d", i+1, code, b, want)
		}
	}
	if code, _, b := viewGet(t, r.e, r.tid, path, bearer(r.e.uploadToken(r.tid, r.l))...); code != http.StatusOK {
		t.Errorf("box-l, same address: %d %s, want 200", code, b)
	}
}
