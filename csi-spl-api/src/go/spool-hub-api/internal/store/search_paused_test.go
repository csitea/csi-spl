package store

import (
	"context"
	"fmt"
	"testing"
	"time"
)

// TestSearchIsPaused is SPL-7627 (is:paused) on memory and, with
// SPOOL_TEST_PG_DSN, Postgres, on the index path and the ScanOnly path: a
// paused topic is found by is:paused (alone and with its word), each row
// carrying its pause; a live topic with the same word is not. CONTROL: the
// word alone finds both, and a resume takes the topic out of is:paused.
// Red control: the topic leaf's "paused" case removed, and is:paused finds
// every root topic or none.
func TestSearchIsPaused(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			se := s.(Searcher)
			ps, ok := s.(TopicPauseStore)
			if !ok {
				t.Skip("no topic pause store")
			}
			tid := newTenant(t, s)
			live, held := uuid4(), uuid4()
			for i, task := range []string{live, held} {
				m := msgFor(tid, task, "box-b", now.Add(-time.Duration(4-i)*time.Minute), now.Add(-time.Duration(4-i)*time.Minute), "env-"+uuid4())
				m.Body, m.Channel, m.FromID, m.ToID = "numbatword plan "+task[:4], "team-x", "HUM-1", "CLE-07"
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := ps.SetTopicPaused(ctx, tid, held, "HUM-1", "waits", now.Add(-time.Minute), true); err != nil {
				t.Fatal(err)
			}
			run := func(q string, scan bool) ([]string, []bool) {
				t.Helper()
				x := sq(t, q, now)
				x.Viewer, x.ViewerChannels, x.ScanOnly, x.Limit = "HUM-1", []string{"team-x"}, scan, 50
				rows, err := se.SearchTopics(ctx, tid, x)
				if err != nil {
					t.Fatalf("%s: %v", q, err)
				}
				var ids []string
				var marks []bool
				for _, r := range rows {
					ids, marks = append(ids, r.TaskID), append(marks, r.Pause.Paused())
				}
				return ids, marks
			}
			for _, scan := range []bool{false, true} {
				for _, q := range []string{"is:paused", "is:paused numbatword", "type:topic is:paused"} {
					if ids, marks := run(q, scan); fmt.Sprint(ids) != fmt.Sprint([]string{held}) || fmt.Sprint(marks) != "[true]" {
						t.Fatalf("scan=%v %s: %v %v, want only the paused topic %s, marked", scan, q, ids, marks, held)
					}
				}
				if ids, marks := run("numbatword", scan); fmt.Sprint(ids) != fmt.Sprint([]string{held, live}) || fmt.Sprint(marks) != "[true false]" {
					t.Fatalf("scan=%v CONTROL numbatword: %v %v, want both, only the paused one marked", scan, ids, marks)
				}
				if ids, _ := run("-is:paused numbatword", scan); fmt.Sprint(ids) != fmt.Sprint([]string{live}) {
					t.Fatalf("scan=%v -is:paused numbatword: %v, want only %s", scan, ids, live)
				}
			}
			if _, err := ps.SetTopicPaused(ctx, tid, held, "HUM-1", "", now, false); err != nil {
				t.Fatal(err)
			}
			if ids, _ := run("is:paused", false); len(ids) != 0 {
				t.Fatalf("is:paused after the resume: %v, want none", ids)
			}
		})
	}
}
