// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 196 section 9 (rdb 0383, SPL-7830): Qto documents and calendar
// entries in the one tag table. A doc is tagged through AddObjectTag (kind
// doc); an entry's links are its calendar tags' slugs (kind event), kept by
// calendar_event_tags_sync (Postgres) or read from the entry (Memory).
// Memory always; Postgres with a DSN (hub-pg.tst.sh, PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run 'ObjectTag|DocTags|EventTags|GlobalTagsDocsEvents' -v

// objectSlugs is the object's slugs of kind, in order.
func objectSlugs(t *testing.T, ot ObjectTagStore, ctx context.Context, tenant, kind, id string) []string {
	t.Helper()
	links, err := ot.ObjectTagLinks(ctx, tenant, kind, []string{id})
	if err != nil {
		t.Fatalf("links %s %s: %v", kind, id, err)
	}
	out := []string{}
	for _, l := range links[id] {
		out = append(out, l.Slug)
	}
	return out
}

// tagDoc makes a document of tenant: a real one on Postgres, a uuid on
// Memory (which keeps no Qto documents).
func tagDoc(t *testing.T, st Store, tenant string) string {
	t.Helper()
	pg, ok := st.(*Postgres)
	if !ok {
		return uuid.New()
	}
	doc, _, err := pg.DocCreateIn(context.Background(), tenant, "", "tagged doc", "", "HUM-1")
	if err != nil {
		t.Fatal(err)
	}
	return doc
}

// TestDocTagsAddRemove: a doc takes tags as a topic does (the slug rule, the
// cap of 10, the prune); its links are kind doc, so a topic read never sees
// them; another workspace neither reads nor writes them.
// RED CONTROL: on origin/master (no AddObjectTag, no rdb 0383 kind column)
// this file does not build; with objectTagLinkTx writing no kind, the doc
// read answers nothing on Postgres.
func TestDocTagsAddRemove(t *testing.T) {
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			ot := st.(ObjectTagStore)
			a, b := newTenant(t, st), newTenant(t, st)
			doc := tagDoc(t, st, a)
			w := ObjectTagWrite{Tenant: a, Kind: TagKindDoc, ID: doc, Raw: " #Q4 Plan ", By: "HUM-1", At: at}
			ch, err := ot.AddObjectTag(ctx, w)
			if err != nil || !ch.Changed || ch.Slug != "q4-plan" || !reflect.DeepEqual(ch.Tags, []string{"q4-plan"}) {
				t.Fatalf("add: %+v %v", ch, err)
			}
			if ch, err = ot.AddObjectTag(ctx, w); err != nil || ch.Changed {
				t.Fatalf("add again changes nothing: %+v %v", ch, err)
			}
			w.Raw = "billing"
			if _, err = ot.AddObjectTag(ctx, w); err != nil {
				t.Fatal(err)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindDoc, doc); !reflect.DeepEqual(got, []string{"billing", "q4-plan"}) {
				t.Fatalf("doc links: %v", got)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindEvent, doc); len(got) != 0 {
				t.Fatalf("a doc's links read as an entry's: %v", got)
			}
			// another workspace: no read, no write
			if got := objectSlugs(t, ot, ctx, b, TagKindDoc, doc); len(got) != 0 {
				t.Fatalf("B reads A's doc tags: %v", got)
			}
			if st, ok := st.(*Postgres); ok {
				wb := w
				wb.Tenant = b
				if _, err := st.AddObjectTag(ctx, wb); !errors.Is(err, ErrNotFound) {
					t.Fatalf("B tags A's doc: %v", err)
				}
			}
			// refusals before any write
			for what, bad := range map[string]ObjectTagWrite{
				"kind event": {Tenant: a, Kind: TagKindEvent, ID: doc, Raw: "x", By: "HUM-1", At: at},
				"kind topic": {Tenant: a, Kind: TagKindTopic, ID: doc, Raw: "x", By: "HUM-1", At: at},
				"bad id":     {Tenant: a, Kind: TagKindDoc, ID: "nope", Raw: "x", By: "HUM-1", At: at},
				"bad tag":    {Tenant: a, Kind: TagKindDoc, ID: doc, Raw: "a,b", By: "HUM-1", At: at},
			} {
				if _, err := ot.AddObjectTag(ctx, bad); err == nil {
					t.Fatalf("%s: accepted", what)
				}
			}
			if _, err := ot.ObjectTagLinks(ctx, a, TagKindTopic, []string{doc}); !errors.Is(err, ErrBadTagKind) {
				t.Fatalf("topic read through ObjectTagLinks: %v", err)
			}
			// the cap of 10
			for i := range 8 {
				w.Raw = "t" + string(rune('a'+i))
				if _, err := ot.AddObjectTag(ctx, w); err != nil {
					t.Fatalf("tag %d: %v", i, err)
				}
			}
			w.Raw = "eleventh"
			if _, err := ot.AddObjectTag(ctx, w); !errors.Is(err, ErrTooManyTopicTags) {
				t.Fatalf("11th tag: %v", err)
			}
			// remove unlinks it
			w.Raw = "Q4 plan"
			if ch, err = ot.RemoveObjectTag(ctx, w); err != nil || !ch.Changed || len(ch.Tags) != 9 {
				t.Fatalf("remove: %+v %v", ch, err)
			}
			if ch, err = ot.RemoveObjectTag(ctx, w); err != nil || ch.Changed {
				t.Fatalf("remove again: %+v %v", ch, err)
			}
		})
	}
}

// TestDocTagsFollowTheDoc (Postgres): a doc locked to one person is not
// tagged by another (rdb 0256's policies), and a deleted doc's links, lock
// row and the tags nothing else links go with it (rdb 0383 doc_tags_drop).
// RED CONTROL: without the doc_tags_drop trigger the deleted doc's links and
// its only tag stay.
func TestDocTagsFollowTheDoc(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Microsecond)
	tid := newTenant(t, pg)
	mine := WithHuman(ctx, "HUM-71")
	locked, _, err := pg.DocCreateRestricted(mine, tid, "", "locked", "", "HUM-71")
	if err != nil {
		t.Fatal(err)
	}
	w := ObjectTagWrite{Tenant: tid, Kind: TagKindDoc, ID: locked, Raw: "secret-plan", By: "HUM-72", At: at}
	if _, err := pg.AddObjectTag(WithHuman(ctx, "HUM-72"), w); !errors.Is(err, ErrNotFound) {
		t.Fatalf("another person tags a locked doc: %v", err)
	}
	w.By = "HUM-71"
	if _, err := pg.AddObjectTag(mine, w); err != nil {
		t.Fatalf("its person tags it: %v", err)
	}
	doc := tagDoc(t, pg, tid)
	for _, raw := range []string{"only-here", "shared"} {
		if _, err := pg.AddObjectTag(ctx, ObjectTagWrite{Tenant: tid, Kind: TagKindDoc, ID: doc, Raw: raw, By: "HUM-1", At: at}); err != nil {
			t.Fatal(err)
		}
	}
	other := tagDoc(t, pg, tid)
	if _, err := pg.AddObjectTag(ctx, ObjectTagWrite{Tenant: tid, Kind: TagKindDoc, ID: other, Raw: "shared", By: "HUM-1", At: at}); err != nil {
		t.Fatal(err)
	}
	h, err := pg.DocHeadOf(ctx, tid, doc)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocDelete(ctx, tid, doc, h.Rev); err != nil {
		t.Fatal(err)
	}
	var links, stamps int
	var slugs []string
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, `SELECT (SELECT count(*) FROM topic_tag_links WHERE task_id = $1::uuid),
			(SELECT count(*) FROM topic_tag_stamps WHERE task_id = $1::uuid)`, doc).Scan(&links, &stamps); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT slug FROM topic_tags WHERE tenant_id = $1 ORDER BY slug`, tid)
		if err != nil {
			return err
		}
		slugs, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if links != 0 || stamps != 0 || !reflect.DeepEqual(slugs, []string{"secret-plan", "shared"}) {
		t.Fatalf("after the delete: %d links, %d stamps, tags %v; want 0, 0, [secret-plan shared]", links, stamps, slugs)
	}
}

// TestEventTagsJoin: an entry's links are its calendar tags' slugs, kind
// event, in step with every change: a tag added or dropped on the entry, a
// calendar tag renamed or deleted. A name that is no slug links nothing;
// another workspace reads none.
// RED CONTROL: without rdb 0383's calendar triggers (Postgres) or
// calendarEventLinksLocked (Memory) the entry has no links.
func TestEventTagsJoin(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			cal, ct, ot := st.(Calendar), st.(CalendarTags), st.(ObjectTagStore)
			a, b := newTenant(t, st), newTenant(t, st)
			billing := mustCalTag(t, ct, a, "Billing", "sage")
			travel := mustCalTag(t, ct, a, "Team travel", "peacock")
			odd := mustCalTag(t, ct, a, "a&b", "grape")
			in := calEvent("tagged")
			in.TagIDs = []string{travel.ID, billing.ID, odd.ID}
			e, err := cal.CreateCalendarEvent(ctx, a, in, calT0)
			if err != nil {
				t.Fatal(err)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindEvent, e.ID); !reflect.DeepEqual(got, []string{"billing", "team-travel"}) {
				t.Fatalf("created: %v", got)
			}
			if got := objectSlugs(t, ot, ctx, b, TagKindEvent, e.ID); len(got) != 0 {
				t.Fatalf("B reads A's entry tags: %v", got)
			}
			if _, err = cal.UpdateCalendarEvent(ctx, a, calOwner, e.ID, CalendarPatch{TagIDs: &[]string{billing.ID}}, calT0); err != nil {
				t.Fatal(err)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindEvent, e.ID); !reflect.DeepEqual(got, []string{"billing"}) {
				t.Fatalf("after the patch: %v", got)
			}
			if _, err = ct.UpdateCalendarTag(ctx, a, billing.ID, CalendarTagPatch{Name: calPtr("Invoices")}, calT0); err != nil {
				t.Fatal(err)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindEvent, e.ID); !reflect.DeepEqual(got, []string{"invoices"}) {
				t.Fatalf("after the rename: %v", got)
			}
			if _, _, err = ct.DeleteCalendarTag(ctx, a, billing.ID); err != nil {
				t.Fatal(err)
			}
			if got := objectSlugs(t, ot, ctx, a, TagKindEvent, e.ID); len(got) != 0 {
				t.Fatalf("after the tag delete: %v", got)
			}
		})
	}
}

// TestTopicReadsNameKindTopic (Postgres): a topic read names kind topic, so
// a doc or event link that ever shared a topic's id is no tag of the topic:
// not in its links, its slugs after an add, or a tag: walk (R7 of SPL-7830,
// spec 196 9.2).
// RED CONTROL: with the kind = 'topic' predicates taken out of
// topic_tags_postgres.go, view_postgres.go and search_postgres.go the planted
// doc link reads as the topic's tag "planted".
func TestTopicReadsNameKindTopic(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Microsecond)
	tid := newTenant(t, pg)
	task := uuid.New()
	if _, err := pg.AddTopicTag(ctx, tid, task, "mine", "HUM-1", at); err != nil {
		t.Fatal(err)
	}
	doc := tagDoc(t, pg, tid)
	if _, err := pg.AddObjectTag(ctx, ObjectTagWrite{Tenant: tid, Kind: TagKindDoc, ID: doc, Raw: "planted", By: "HUM-1", At: at}); err != nil {
		t.Fatal(err)
	}
	// the doc link under the topic's id, which no writer makes
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
			SELECT tenant_id, $2::uuid, tag_id, 'HUM-1', $3, 'doc' FROM topic_tags WHERE tenant_id = $1 AND slug = 'planted'`, tid, task, at)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	links, err := pg.TopicTagLinks(ctx, tid, []string{task})
	if err != nil {
		t.Fatal(err)
	}
	got := []string{}
	for _, l := range links[task] {
		got = append(got, l.Slug)
	}
	if !reflect.DeepEqual(got, []string{"mine"}) {
		t.Fatalf("topic links: %v, want [mine]", got)
	}
	ch, err := pg.AddTopicTag(ctx, tid, task, "second", "HUM-1", at)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(ch.Tags, []string{"mine", "second"}) {
		t.Fatalf("topic slugs after an add: %v, want [mine second]", ch.Tags)
	}
	var walked int
	c := &sqlc{tn: "$1"}
	c.args = []any{tid}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT count(*) FROM (`+c.taggedObjects("planted", TagKindTopic)+`) x`, c.args...).Scan(&walked)
	}); err != nil {
		t.Fatal(err)
	}
	if walked != 0 {
		t.Fatalf("tag:planted walks %d topic ids, want 0", walked)
	}
}

// TestTopicMergeNamesKindTopic (Postgres): a merge moves, caps and deletes
// only kind topic links, so a doc link that ever shared the source's or the
// target's id neither fills the target's free places, nor moves to it, nor
// goes with the source (R7 of SPL-7830, g-582 W1/W2, spec 196 9.2).
// RED CONTROL: with the kind = 'topic' predicates taken out of
// queueMergeTopicTags, "B after the merge" lacks a1 (the two planted doc
// links fill its last free place) and the planted doc links are gone.
func TestTopicMergeNamesKindTopic(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Microsecond)
	tid, A, B := newTenant(t, pg), uuid4(), uuid4()
	cardA := putTagCard(t, pg, tid, A, at)
	putTagCard(t, pg, tid, B, at.Add(time.Second))
	want := []string{"a1"}
	for i := 1; i <= TopicTagsMax-1; i++ {
		slug := fmt.Sprintf("b%d", i)
		want = append(want, slug)
		if _, err := pg.AddTopicTag(ctx, tid, B, slug, "HUM-1", at); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pg.AddTopicTag(ctx, tid, A, "a1", "HUM-1", at); err != nil {
		t.Fatal(err)
	}
	doc := tagDoc(t, pg, tid)
	planted := map[string][]string{A: {"planted-a"}, B: {"planted-b1", "planted-b2"}}
	for _, slugs := range planted {
		for _, slug := range slugs {
			if _, err := pg.AddObjectTag(ctx, ObjectTagWrite{Tenant: tid, Kind: TagKindDoc, ID: doc, Raw: slug, By: "HUM-1", At: at}); err != nil {
				t.Fatal(err)
			}
		}
	}
	// the doc links under the topics' ids, which no writer makes
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		for task, slugs := range planted {
			if _, err := tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
				SELECT tenant_id, $2::uuid, tag_id, 'HUM-1', $3, 'doc' FROM topic_tags WHERE tenant_id = $1 AND slug = ANY($4)`,
				tid, task, at, slugs); err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.MergeTopic(ctx, tid, MergeTopicReq{SrcMsgID: cardA, SrcTask: A, TargetTask: B, ToChannel: "ops", By: "HUM-1", At: at.Add(2 * time.Second)}); err != nil {
		t.Fatal(err)
	}
	sort.Strings(want)
	if got := topicTagSlugsOf(t, pg, tid, B); !reflect.DeepEqual(got, want) {
		t.Errorf("B after the merge: %v, want %v", got, want)
	}
	links, err := pg.ObjectTagLinks(ctx, tid, TagKindDoc, []string{A, B})
	if err != nil {
		t.Fatal(err)
	}
	for task, slugs := range planted {
		got := []string{}
		for _, l := range links[task] {
			got = append(got, l.Slug)
		}
		if !reflect.DeepEqual(got, slugs) {
			t.Errorf("planted doc links under %s after the merge: %v, want %v", task, got, slugs)
		}
	}
}

// TestGlobalTagsDocsEventsBackfill (Postgres): rdb 0383 links an entry that
// was tagged before it, and a second apply changes nothing.
// RED CONTROL: with the backfill INSERTs removed the file's own check
// raises "calendar tag(s) have no tag link".
func TestGlobalTagsDocsEventsBackfill(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	g := mustCalTag(t, pg, tid, "Roadmap", "sage")
	in := calEvent("old entry")
	in.TagIDs = []string{g.ID}
	e, err := pg.CreateCalendarEvent(ctx, tid, in, calT0)
	if err != nil {
		t.Fatal(err)
	}
	sql, err := os.ReadFile(filepath.Join(sqlDir(t), "0383_global_tags_docs_events.sql"))
	if err != nil {
		t.Fatal(err)
	}
	count := func() (n int) {
		t.Helper()
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT count(*) FROM topic_tag_links WHERE tenant_id = $1 AND kind = 'event'`, tid).Scan(&n)
		}); err != nil {
			t.Fatal(err)
		}
		return n
	}
	// the entry as it was before 0383: tagged, with no link
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `DELETE FROM topic_tag_links WHERE tenant_id = $1`, tid)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if n := count(); n != 0 {
		t.Fatalf("seed: %d links", n)
	}
	for i := range 2 {
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, string(sql))
			return err
		}); err != nil {
			t.Fatalf("apply %d: %v", i+1, err)
		}
		if n := count(); n != 1 {
			t.Fatalf("apply %d: %d event links, want 1", i+1, n)
		}
	}
	if got := objectSlugs(t, pg, ctx, tid, TagKindEvent, e.ID); !reflect.DeepEqual(got, []string{"roadmap"}) {
		t.Fatalf("backfilled: %v", got)
	}
}

// TestCalendarTagSlugTwins: the memory rule is rdb 0383's calendar_tag_slug
// (Postgres) on the names a calendar tag can hold.
func TestCalendarTagSlugTwins(t *testing.T) {
	names := []string{"Billing", " Team  travel ", "#Q4", "a&b", "ÉCLAIR", "x--y-", "café", "é", "-", "R&D 2026"}
	want := map[string]string{"Billing": "billing", " Team  travel ": "team-travel", "#Q4": "q4", "a&b": "",
		"ÉCLAIR": "éclair", "x--y-": "x-y", "café": "café", "é": "é", "-": "", "R&D 2026": ""}
	for _, n := range names {
		if got := CalendarTagSlug(n); got != want[n] {
			t.Errorf("memory %q: %q, want %q", n, got, want[n])
		}
	}
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		return
	}
	pg := pgOnly(t)
	for _, n := range names {
		var got *string
		if err := pg.pool.QueryRow(context.Background(), `SELECT calendar_tag_slug($1)`, n).Scan(&got); err != nil {
			t.Fatal(err)
		}
		g := ""
		if got != nil {
			g = *got
		}
		if g != CalendarTagSlug(n) {
			t.Errorf("postgres %q: %q, memory %q", n, g, CalendarTagSlug(n))
		}
	}
}
