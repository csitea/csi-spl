package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"slices"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9668 (spec 150 3.2): sort=priority pages the WHOLE channel in
// priority order (1 first, or 5 first with dir=desc), ties by last update
// then task_id, with a cursor of its own. Memory and, with
// SPOOL_TEST_PG_DSN, Postgres (walk, or heads with SPOOL_TEST_TOPIC_HEADS=on).

type sortTopic struct {
	task string
	at   time.Time
	prio int
}

type sortPage struct {
	Topics []struct {
		TaskID   string `json:"task_id"`
		Priority int    `json:"priority"`
	} `json:"topics"`
	Next *string `json:"next"`
}

// sortPut stores one card line of task in channel at at (a store write, so
// 60 topics cost no socket round trips).
func sortPut(t *testing.T, st store.Store, tenant, task, channel string, at time.Time) {
	t.Helper()
	inner := `{"v":1,"msg_id":"` + task + `","task_id":"` + task + `","channel":"` + channel +
		`","from":"HUM-2","to":"ALL-0","kind":"note","body":"sort ` + task + `","files":[]}`
	m := store.Message{TenantID: tenant, MsgID: task, TaskID: task, Channel: channel, TS: at,
		FromBox: "box-wui", FromID: "HUM-2", ToBox: "box-wui", ToID: "ALL-0", Kind: "note", Body: "sort " + task,
		Files: []byte("[]"), Msg: []byte(inner), Env: []byte(`{"msg":` + inner + `,"sig":""}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
}

// sortWant is the order the hub must give: band, then last update newest
// first, then task_id descending.
func sortWant(ts []sortTopic, desc bool) []string {
	s := slices.Clone(ts)
	sort.Slice(s, func(i, j int) bool {
		a, b := s[i], s[j]
		if a.prio != b.prio {
			return (a.prio < b.prio) != desc
		}
		if !a.at.Equal(b.at) {
			return a.at.After(b.at)
		}
		return a.task > b.task
	})
	out := make([]string, len(s))
	for i, x := range s {
		out[i] = x.task
	}
	return out
}

// sortWalk follows next from the first page of q to the end.
func sortWalk(t *testing.T, r *doorRig, tenant, q string) (ids []string, pages int) {
	t.Helper()
	before := ""
	for pages = 1; pages <= 100; pages++ {
		path := "/v1/view/topics?" + q
		if before != "" {
			path += "&before=" + url.QueryEscape(before)
		}
		code, _, body := r.get(t, tenant, path)
		var p sortPage
		if code != http.StatusOK || json.Unmarshal([]byte(body), &p) != nil {
			t.Fatalf("%s: %d %s", path, code, body)
		}
		for _, x := range p.Topics {
			ids = append(ids, x.TaskID)
		}
		if p.Next == nil {
			return ids, pages
		}
		before = *p.Next
	}
	t.Fatalf("%s: no end after 100 pages", q)
	return nil, 0
}

func sortRig(t *testing.T) (*doorRig, string, []sortTopic) {
	r := newDoorRig(t)
	tenant, _ := r.e.tenant()
	if landed := r.signIn(t, tenant); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in landed on %s", landed)
	}
	ctx := context.Background()
	base := time.Now().UTC().Add(-2 * time.Hour).Truncate(time.Microsecond)
	// Index 15 is on the THIRD page by last update (newest first, 20 a page).
	prio := map[int]int{15: 1, 50: 2, 5: 2, 10: 3, 45: 4, 30: 5, 0: 5}
	var ts []sortTopic
	for i := 0; i < 60; i++ {
		at := base.Add(time.Duration(i) * time.Minute)
		if i == 25 || i == 26 { // a tie on the time: task_id decides
			at = base.Add(24 * time.Minute)
		}
		x := sortTopic{task: uuid4(), at: at, prio: store.TopicPriorityDefault}
		sortPut(t, r.e.st, tenant, x.task, "feedback", at)
		if p, ok := prio[i]; ok {
			x.prio = p
			if _, err := r.e.st.(store.TopicPriorityStore).SetTopicPriority(ctx, tenant, x.task, p, "HUM-2", base); err != nil {
				t.Fatal(err)
			}
		}
		ts = append(ts, x)
	}
	return r, tenant, ts
}

func TestViewTopicsSortPriorityWholeList(t *testing.T) {
	r, tenant, ts := sortRig(t)
	first := ts[15].task
	for _, c := range []struct {
		q    string
		desc bool
	}{
		{"channel=feedback&sort=priority", false},
		{"channel=feedback&sort=priority&dir=asc&limit=7", false},
		{"channel=feedback&sort=priority&dir=desc", true},
		{"channel=feedback&sort=priority&dir=desc&limit=1", true},
	} {
		got, pages := sortWalk(t, r, tenant, c.q)
		want := sortWant(ts, c.desc)
		if !slices.Equal(got, want) {
			t.Fatalf("%s: order\n got %v\nwant %v", c.q, got, want)
		}
		if !c.desc && got[0] != first {
			t.Fatalf("%s: first %s, want the priority 1 topic of page 3 %s", c.q, got[0], first)
		}
		if strings.Contains(c.q, "limit=1") && pages != 60 {
			t.Fatalf("%s: %d pages, want 60", c.q, pages)
		}
	}
	// CONTROL: without sort the walk is by last update, the priority 1
	// topic 45th.
	got, _ := sortWalk(t, r, tenant, "channel=feedback")
	if i := slices.Index(got, first); i != 44 || len(got) != 60 {
		t.Fatalf("no sort: priority 1 topic at %d of %d, want 44 of 60", i, len(got))
	}
}

func TestViewTopicsSortDefaultUnchanged(t *testing.T) {
	r, tenant, _ := sortRig(t)
	_, _, plain := r.get(t, tenant, "/v1/view/topics?channel=feedback")
	_, _, last := r.get(t, tenant, "/v1/view/topics?channel=feedback&sort=last&dir=desc")
	if plain != last {
		t.Fatalf("sort=last differs from no sort:\n%s\n%s", plain, last)
	}
	var p, q sortPage
	json.Unmarshal([]byte(plain), &p) //nolint:errcheck
	_, _, prio := r.get(t, tenant, "/v1/view/topics?channel=feedback&sort=priority")
	json.Unmarshal([]byte(prio), &q) //nolint:errcheck
	if p.Next == nil || q.Next == nil {
		t.Fatalf("want a next page on both: %s / %s", plain, prio)
	}
	// A cursor belongs to its sort; bad sort and dir are refused.
	for _, bad := range []string{
		"channel=feedback&sort=priority&before=" + url.QueryEscape(*p.Next),
		"channel=feedback&before=" + url.QueryEscape(*q.Next),
		"channel=feedback&sort=messages",
		"channel=feedback&dir=asc",
		"channel=feedback&sort=priority&dir=up",
		"channel=feedback&sort=priority&before=" + url.QueryEscape(strconv.Itoa(9)),
	} {
		if code, _, b := r.get(t, tenant, "/v1/view/topics?"+bad); code != http.StatusBadRequest {
			t.Fatalf("%s: %d %s, want 400", bad, code, b)
		}
	}
}

func TestViewTopicsSortPriorityReaderDoor(t *testing.T) {
	r, tenant, ts := sortRig(t)
	hidden := uuid4()
	sortPut(t, r.e.st, tenant, hidden, "sort-private", time.Now().UTC().Truncate(time.Microsecond))
	if _, err := r.e.st.(store.TopicPriorityStore).SetTopicPriority(context.Background(), tenant, hidden, 1, "HUM-2", time.Now()); err != nil {
		t.Fatal(err)
	}
	got, _ := sortWalk(t, r, tenant, "sort=priority&limit=9")
	if slices.Contains(got, hidden) {
		t.Fatalf("a priority 1 topic of a channel the reader is not in was listed")
	}
	if !slices.Contains(got, ts[15].task) {
		t.Fatalf("CONTROL: the readable priority 1 topic is missing from %v", got)
	}
	if got, _ = sortWalk(t, r, tenant, "channel=sort-private&sort=priority"); len(got) != 0 {
		t.Fatalf("channel=sort-private listed %v for a reader not in it", got)
	}
}
