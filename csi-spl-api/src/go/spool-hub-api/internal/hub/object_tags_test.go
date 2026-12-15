package hub_test

import (
	"context"
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 196 section 9 (rdb 0383, SPL-7830): Qto documents and calendar
// entries in the one tag table. The owner (HUM-10, t1 da6aac64): "Issues,
// discussions, QTO docs, everything, calendar entries". tag:<name> finds
// them beside the topics and issues; each through its own door.
//
//	go test ./internal/hub -run 'DocTags|SearchTagFindsDocsAndEntries' -v   (SPOOL_TEST_PG_DSN for the docs)

// docTagHits is the docs group's doc ids of a global search as hum.
func docTagHits(t *testing.T, r *docLockRig, hum, q string) []string {
	t.Helper()
	code, _, s, raw := searchGet(t, r.e, r.tid, q, "", memberHeader, hum)
	if code != http.StatusOK {
		t.Fatalf("%q: %d %v", q, code, raw)
	}
	var out []string
	for _, row := range s.Groups["docs"].Results {
		out = append(out, row["doc_id"].(string))
	}
	slices.Sort(out)
	return out
}

// TestDocTagsDoor: a member with docs.write tags a document, anyone who may
// read it reads its tags, and tag: finds it in the global search; a document
// locked to its owner is 404 to everyone else on every tag route and never a
// tag: hit for them; another workspace reads none; a repo doc takes none.
// RED CONTROL: on origin/master the tag routes do not exist (404 on GET, 405
// or 404 on the writes) and tag: never reaches the docs section.
func TestDocTagsDoor(t *testing.T) {
	r := newDocLockRig(t)
	owner, admin, clone, agent := r.viewers[0], r.viewers[1], r.viewers[2], r.viewers[3]
	tags := func(v docLockViewer, doc string, want int) []string {
		t.Helper()
		code, out := v.do(t, r.e, r.tid, http.MethodGet, docTreeAPI+"/"+doc+"/tags", nil)
		if code != want {
			t.Fatalf("%s GET tags of %s: %d %v, want %d", v.name, doc, code, out, want)
		}
		var got []string
		for _, x := range dtListAny(out, "tags") {
			got = append(got, x.(string))
		}
		return got
	}
	add := func(v docLockViewer, doc, tag string, want int) map[string]any {
		t.Helper()
		code, out := v.do(t, r.e, r.tid, http.MethodPost, docTreeAPI+"/"+doc+"/tags", map[string]any{"tag": tag})
		if code != want {
			t.Fatalf("%s tags %s with %q: %d %v, want %d", v.name, doc, tag, code, out, want)
		}
		return out
	}
	out := add(owner, r.open, " #Q4 Plan ", 200)
	if out["added"] != "q4-plan" || out["set_by"] != owner.hum || !slices.Equal(anyStrings(out["tags"]), []string{"q4-plan"}) {
		t.Fatalf("add answer: %v", out)
	}
	add(admin, r.open, "billing", 200)
	add(agent, r.open, "agent-made", 200)
	add(owner, r.locked, "q4-plan", 200)
	for _, v := range []docLockViewer{owner, admin, clone, agent} {
		if got := tags(v, r.open, 200); !slices.Equal(got, []string{"agent-made", "billing", "q4-plan"}) {
			t.Fatalf("%s reads the open doc's tags: %v", v.name, got)
		}
	}
	if got := tags(owner, r.locked, 200); !slices.Equal(got, []string{"q4-plan"}) {
		t.Fatalf("the owner reads the locked doc's tags: %v", got)
	}
	for _, v := range []docLockViewer{admin, clone, agent} {
		tags(v, r.locked, 404)
		add(v, r.locked, "peek", 404)
		if code, out := v.do(t, r.e, r.tid, http.MethodDelete, docTreeAPI+"/"+r.locked+"/tags/q4-plan", nil); code != 404 {
			t.Fatalf("%s removes a locked doc's tag: %d %v", v.name, code, out)
		}
	}
	// tag: in the global search, each reader through the docs' own door
	want := []string{r.open}
	if got := docTagHits(t, r, admin.hum, "tag:q4-plan"); !slices.Equal(got, want) {
		t.Fatalf("admin tag:q4-plan: %v, want the open doc only", got)
	}
	both := []string{r.locked, r.open}
	slices.Sort(both)
	if got := docTagHits(t, r, owner.hum, "tag:#Q4-plan"); !slices.Equal(got, both) {
		t.Fatalf("owner tag:q4-plan: %v, want both", got)
	}
	if got := docTagHits(t, r, owner.hum, "tag:billing -tag:q4-plan"); len(got) != 0 {
		t.Fatalf("-tag: keeps a tagged doc: %v", got)
	}
	if got := docTagHits(t, r, owner.hum, "tag:none-such"); len(got) != 0 {
		t.Fatalf("tag:none-such: %v", got)
	}
	// refusals
	add(owner, r.open, "a,b", 400)
	add(owner, "not-a-doc", "x", 404)
	// a repo doc: a write is the doc tree's 403 repo_docs_read_only, a read
	// the tag route's own refusal
	if code, out := owner.do(t, r.e, r.tid, http.MethodGet, docTreeAPI+"/"+r.open+"/tags?fs=repo", nil); code != 403 || out["error"] != "repo_docs_untaggable" {
		t.Fatalf("repo doc read: %d %v", code, out)
	}
	if code, out := owner.do(t, r.e, r.tid, http.MethodPost, docTreeAPI+"/"+r.open+"/tags?fs=repo", map[string]any{"tag": "x"}); code != 403 {
		t.Fatalf("repo doc write: %d %v", code, out)
	}
	// another workspace: no read, no write
	tb, _ := r.e.tenant()
	other := seat(t, r.e, tb, rbac.Admin)
	if code, _ := call(t, r.e, tb, http.MethodGet, docTreeAPI+"/"+r.open+"/tags", other, nil); code != 404 {
		t.Fatalf("another workspace reads the tags: %d", code)
	}
	if code, _ := call(t, r.e, tb, http.MethodPost, docTreeAPI+"/"+r.open+"/tags", other, map[string]any{"tag": "x"}); code != 404 {
		t.Fatalf("another workspace tags it: %d", code)
	}
	// remove
	code, out := owner.do(t, r.e, r.tid, http.MethodDelete, docTreeAPI+"/"+r.open+"/tags/Q4-Plan", nil)
	if code != 200 || out["removed"] != "q4-plan" || !slices.Equal(anyStrings(out["tags"]), []string{"agent-made", "billing"}) {
		t.Fatalf("remove: %d %v", code, out)
	}
	if got := docTagHits(t, r, admin.hum, "tag:q4-plan"); len(got) != 0 {
		t.Fatalf("after the remove: %v", got)
	}
}

// TestSearchTagFindsDocsAndEntries: a calendar entry's calendar tags are its
// tags in the one table: tag:billing (no type:) finds the entry beside the
// topic, a private entry only for its people, another workspace's never.
// RED CONTROL: on origin/master tag: applies to topics and issues only: the
// answer has no calendars section.
func TestSearchTagFindsDocsAndEntries(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	tb, _ := e.tenant()
	dev, mate := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Developer)
	ct := e.st.(store.CalendarTags)
	ctx, now := context.Background(), time.Now().UTC()
	mk := func(tn, name string) string {
		t.Helper()
		g, err := ct.CreateCalendarTag(ctx, tn, store.CalendarTag{Name: name, Color: "sage", CreatedBy: "HUM-1"}, now)
		if err != nil {
			t.Fatal(err)
		}
		return g.ID
	}
	// the hub has no tag write on an entry yet (spec 097 rows T4..T5): the
	// store sets them, as the calendar's own routes will
	cal := e.st.(store.Calendar)
	tagged := func(tn, as string, body map[string]any, ids ...string) string {
		t.Helper()
		id := calCreate(t, e, tn, as, body)["id"].(string)
		if len(ids) > 0 {
			if _, err := cal.UpdateCalendarEvent(ctx, tn, as, id, store.CalendarPatch{TagIDs: &ids}, now); err != nil {
				t.Fatal(err)
			}
		}
		return id
	}
	billing, travel := mk(tid, "Billing"), mk(tid, "Travel")
	invoices := tagged(tid, dev, calSearchBody("Invoice run", 9, nil), billing, travel)
	secret := tagged(tid, mate, calSearchBody("Bonus talk", 10, map[string]any{"audience": "private"}), billing)
	tagged(tid, dev, calSearchBody("Standup", 11, nil), travel)
	calCreate(t, e, tid, dev, calSearchBody("Untagged", 12, nil))
	otherTag := mk(tb, "billing")
	other := seat(t, e, tb, rbac.Developer)
	tagged(tb, other, calSearchBody("Their invoices", 9, nil), otherTag)
	for _, c := range []struct {
		what, as, q string
		want        []string
	}{
		{"tag: with no type: reaches the calendar", dev, "tag:billing", []string{invoices}},
		{"the private entry's creator", mate, "tag:billing", []string{invoices, secret}},
		{"#, case folded", dev, "tag:#BILLING", []string{invoices}},
		{"two tags, AND", dev, "tag:billing tag:travel", []string{invoices}},
		{"OR", dev, "tag:billing OR tag:travel", nil}, // filled below: the standup too
		{"NOT", dev, "type:cal tag:travel -tag:billing", nil},
		{"text and tag", dev, "invoice tag:billing", []string{invoices}},
		{"no such tag", dev, "tag:nowhere", nil},
	} {
		code, types, ids, _ := searchCalendars(t, e, tid, c.as, c.q, "")
		if c.what == "OR" || c.what == "NOT" {
			if code != http.StatusOK || !slices.Contains(types, "calendar") || (c.what == "OR" && (len(ids) != 2 || ids[0] != invoices)) ||
				(c.what == "NOT" && (len(ids) != 1 || ids[0] == invoices)) {
				t.Fatalf("%s: %q = %d types %v ids %v", c.what, c.q, code, types, ids)
			}
			continue
		}
		if code != http.StatusOK || !slices.Contains(types, "calendar") || !slices.Equal(ids, c.want) {
			t.Fatalf("%s: %q = %d types %v ids %v, want %v", c.what, c.q, code, types, ids, c.want)
		}
	}
	// a renamed calendar tag is found by its new name at once
	newName := "Invoicing"
	if _, err := ct.UpdateCalendarTag(ctx, tid, billing, store.CalendarTagPatch{Name: &newName}, now); err != nil {
		t.Fatal(err)
	}
	if _, _, ids, _ := searchCalendars(t, e, tid, dev, "tag:invoicing", ""); !slices.Equal(ids, []string{invoices}) {
		t.Fatalf("after the rename: %v", ids)
	}
	if _, _, ids, _ := searchCalendars(t, e, tid, dev, "tag:billing", ""); len(ids) != 0 {
		t.Fatalf("the old name still finds: %v", ids)
	}
}

// dtListAny is out[k] as a JSON array.
func dtListAny(out map[string]any, k string) []any {
	xs, _ := out[k].([]any)
	return xs
}
