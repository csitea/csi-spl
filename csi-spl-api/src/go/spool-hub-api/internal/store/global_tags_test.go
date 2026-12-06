// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
)

// Spec 196 section 8 (rdb 0359, SPL-7387): one tag table for every object
// kind. An issue's labels are links on its task_id in topic_tag_links, kept
// equal to issues.labels on every write (Postgres: the issue_tags_sync
// trigger; Memory: syncIssueTagsLocked), and tag: finds the tagged topics
// through the same table. Memory always; Postgres with a DSN (hub-pg.tst.sh,
// PRE_PUSH_TIER=full).

// globalTagLabels makes the tenant's labels.
func globalTagLabels(t *testing.T, is Issues, tenant string, names ...string) {
	t.Helper()
	for _, n := range names {
		if _, err := is.CreateIssueLabel(context.Background(), IssueLabel{TenantID: tenant, Name: n, CreatedBy: "HUM-1"}, time.Now()); err != nil {
			t.Fatalf("label %q: %v", n, err)
		}
	}
}

// TestSearchTagHookIsStores: tag: normalises with the store's own rule.
func TestSearchTagHookIsStores(t *testing.T) {
	if search.TopicTagNormalize == nil {
		t.Fatal("search.TopicTagNormalize is not set")
	}
	for _, raw := range []string{"  #Billing ", "Release Notes", "a,b", "ÉCLAIR"} {
		g, ge := search.TopicTagNormalize(raw)
		w, we := NormalizeTopicTag(raw)
		if g != w || (ge == nil) != (we == nil) {
			t.Errorf("%q: search %q %v, store %q %v", raw, g, ge, w, we)
		}
	}
}

// TestIssueLabelsAreTagLinks: a created issue's labels are links on its
// task_id; an update unlinks the label it dropped (its tag pruned when
// nothing links it) and keeps a tag set on the issue's discussion as a
// topic tag.
// RED CONTROL: without rdb 0359's trigger (Postgres) or the
// syncIssueTagsLocked calls (Memory) the issue's links are empty.
func TestIssueLabelsAreTagLinks(t *testing.T) {
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			is, ts := s.(Issues), s.(TopicTagStore)
			tid := newTenant(t, s)
			globalTagLabels(t, is, tid, "bug", "ops")
			task := uuid4()
			it, err := is.CreateIssue(ctx, Issue{Discussions: []string{task}, TenantID: tid, Title: "tagged", TaskID: task,
				CreatedBy: "HUM-1", Labels: []string{"bug"}}, at)
			if err != nil {
				t.Fatal(err)
			}
			if got := topicTagSlugsOf(t, s, tid, task); !reflect.DeepEqual(got, []string{"bug"}) {
				t.Fatalf("after create: %v, want [bug]", got)
			}
			if _, err := ts.AddTopicTag(ctx, tid, task, "billing", "HUM-2", at); err != nil {
				t.Fatal(err)
			}
			ops := []string{"ops"}
			if _, err := is.UpdateIssue(ctx, tid, it.Number, IssuePatch{Labels: &ops}, "HUM-3", at.Add(time.Second)); err != nil {
				t.Fatal(err)
			}
			if got := topicTagSlugsOf(t, s, tid, task); !reflect.DeepEqual(got, []string{"billing", "ops"}) {
				t.Fatalf("after update: %v, want [billing ops]", got)
			}
			if topicTagExists(t, s, tid, "bug") {
				t.Error("the label the issue dropped is still a tag, and nothing links it")
			}
			links, err := ts.TopicTagLinks(ctx, tid, []string{task})
			if err != nil {
				t.Fatal(err)
			}
			for _, l := range links[task] {
				if l.Slug == "ops" && (l.AddedBy != "HUM-3" || !l.AddedAt.Equal(at.Add(time.Second))) {
					t.Errorf("ops link %+v, want by HUM-3 at the update", l)
				}
			}
		})
	}
}

// TestSearchTopicsTag: tag: finds the topics carrying the tag, whatever its
// spelling (#Billing), and -tag: leaves them out.
// RED CONTROL: topicLeaf without its OpTag case answers false: tag:billing
// finds nothing.
func TestSearchTopicsTag(t *testing.T) {
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, s)
			tagged, plain := uuid4(), uuid4()
			putTagCard(t, s, tid, tagged, at)
			putTagCard(t, s, tid, plain, at.Add(time.Second))
			if _, err := s.(TopicTagStore).AddTopicTag(ctx, tid, tagged, "billing", "HUM-1", at); err != nil {
				t.Fatal(err)
			}
			for q, want := range map[string][]string{
				"tag:#Billing":           {tagged},
				"-tag:billing":           {plain},
				"tag:billing OR tag:ops": {tagged},
				"tag:ops":                nil,
			} {
				pq, err := search.Parse(q, at)
				if err != nil {
					t.Fatalf("%s: %v", q, err)
				}
				rows, err := s.(Searcher).SearchTopics(ctx, tid, SearchQuery{Q: pq, Now: at, Limit: 10})
				if err != nil {
					t.Fatalf("%s: %v", q, err)
				}
				var got []string
				for _, r := range rows {
					got = append(got, r.TaskID)
				}
				if !reflect.DeepEqual(got, want) {
					t.Errorf("%s: %v, want %v", q, got, want)
				}
			}
		})
	}
}

// TestGlobalTagsBackfill: rdb 0359 turns every label of every issue row
// into a link on the issue's task_id, losing none, and a second apply
// changes nothing. The issues are written with the trigger off, as rows
// written before the file ran; a label id with a run of '-' becomes the
// folded slug. Postgres only.
func TestGlobalTagsBackfill(t *testing.T) {
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("Postgres only: set SPOOL_TEST_PG_DSN")
	}
	ctx := context.Background()
	tid := newTenant(t, pg)
	globalTagLabels(t, pg, tid, "bug", "ops")
	a, b := uuid4(), uuid4()
	if _, err := pg.pool.Exec(ctx, `ALTER TABLE issues DISABLE TRIGGER issue_tags_sync`); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pg.pool.Exec(ctx, `ALTER TABLE issues ENABLE TRIGGER issue_tags_sync`) })
	for i, x := range []struct {
		task   string
		labels []string
	}{{a, []string{"bug", "ops"}}, {b, []string{"ops"}}} {
		if _, err := pg.CreateIssue(ctx, Issue{Discussions: []string{x.task}, TenantID: tid, Title: "old " + x.task,
			TaskID: x.task, CreatedBy: "HUM-1", Labels: x.labels}, time.Now()); err != nil {
			t.Fatalf("issue %d: %v", i, err)
		}
	}
	// a row whose label id the tag rule folds (no catalogue check here)
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `UPDATE issues SET labels = labels || '{wip--now}' WHERE tenant_id = $1 AND task_id = $2::uuid`, tid, b)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if got := topicTagSlugsOf(t, pg, tid, a); len(got) != 0 {
		t.Fatalf("with the trigger off a has links %v", got)
	}
	if _, err := pg.pool.Exec(ctx, `ALTER TABLE issues ENABLE TRIGGER issue_tags_sync`); err != nil {
		t.Fatal(err)
	}
	body, err := os.ReadFile(filepath.Join(sqlDir(t), "0359_global_tags.sql"))
	if err != nil {
		t.Fatal(err)
	}
	for run := 1; run <= 2; run++ {
		tx, err := pg.pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = tx.Exec(ctx, string(body)); err != nil {
			_ = tx.Rollback(ctx)
			t.Fatalf("apply %d: %v", run, err)
		}
		if err = tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
		got := map[string][]string{a: topicTagSlugsOf(t, pg, tid, a), b: topicTagSlugsOf(t, pg, tid, b)}
		want := map[string][]string{a: {"bug", "ops"}, b: {"ops", "wip-now"}}
		for k := range got {
			sort.Strings(got[k])
		}
		if !reflect.DeepEqual(got, want) {
			t.Fatalf("apply %d: links %v, want %v", run, got, want)
		}
		if n := mvCount(t, pg, `SELECT count(*) FROM topic_tags WHERE tenant_id = $1`, tid); n != 3 {
			t.Fatalf("apply %d: %d tags, want 3 (bug, ops, wip-now)", run, n)
		}
	}
}
