package store

import (
	"context"
	"testing"
	"time"
)

// SPL-7385 (rdb 0358): Recent is a member's topics opened in the last 24
// hours, most opens first, then the latest open; an open older than 24 hours
// does not count and is dropped by the next write; another member's opens are
// not theirs. Memory and, with SPOOL_TEST_PG_DSN, Postgres.
func TestRecentTopicsLast24Hours(t *testing.T) {
	const (
		tA = "aaaaaaaa-0000-4000-8000-000000000001"
		tB = "bbbbbbbb-0000-4000-8000-000000000002"
		tC = "cccccccc-0000-4000-8000-000000000003"
		tD = "dddddddd-0000-4000-8000-000000000004"
	)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tv, ok := s.(TopicVisits)
			if !ok {
				t.Fatalf("%s store has no TopicVisits", name)
			}
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, s)
			visit := func(hum, task string, at time.Time) {
				t.Helper()
				if err := tv.RecordTopicVisit(ctx, tid, hum, task, at); err != nil {
					t.Fatal(err)
				}
			}
			// tD: opened 5 times, but 25 hours ago - outside the window.
			for i := 0; i < 5; i++ {
				visit("HUM-1", tD, now.Add(-25*time.Hour))
			}
			visit("HUM-1", tA, now.Add(-3*time.Hour))
			visit("HUM-1", tB, now.Add(-2*time.Hour))
			visit("HUM-1", tB, now.Add(-90*time.Minute))
			visit("HUM-1", tC, now.Add(-time.Hour))
			visit("HUM-1", tA, now.Add(-10*time.Minute))
			visit("HUM-1", tB, now.Add(-5*time.Minute))
			visit("HUM-2", tC, now)
			visit("HUM-2", tC, now)
			got, err := tv.RecentTopics(ctx, tid, "HUM-1", now, 20)
			if err != nil {
				t.Fatal(err)
			}
			want := []TopicVisitCount{{tB, 3, now.Add(-5 * time.Minute)}, {tA, 2, now.Add(-10 * time.Minute)}, {tC, 1, now.Add(-time.Hour)}}
			if len(got) != len(want) {
				t.Fatalf("HUM-1 recent = %+v, want %+v", got, want)
			}
			for i := range want {
				if got[i].TaskID != want[i].TaskID || got[i].Visits != want[i].Visits || !got[i].LastAt.Equal(want[i].LastAt) {
					t.Fatalf("row %d = %+v, want %+v (all %+v)", i, got[i], want[i], got)
				}
			}
			if top, _ := tv.RecentTopics(ctx, tid, "HUM-1", now, 1); len(top) != 1 || top[0].TaskID != tB {
				t.Fatalf("limit 1 = %+v, want only %s", top, tB)
			}
			// a day later only the newest open is left, and it counts once
			later := now.Add(23*time.Hour + 52*time.Minute) // tB (now-5m) in, tA (now-10m) out
			visit("HUM-1", tC, later)
			if got, _ = tv.RecentTopics(ctx, tid, "HUM-1", later, 20); len(got) != 2 || got[0].TaskID != tC || got[0].Visits != 1 || got[1].TaskID != tB || got[1].Visits != 1 {
				t.Fatalf("a day later = %+v, want %s then %s, one open each", got, tC, tB)
			}
			if other, _ := tv.RecentTopics(ctx, tid, "HUM-2", now, 20); len(other) != 1 || other[0].TaskID != tC || other[0].Visits != 2 {
				t.Fatalf("HUM-2 recent = %+v, want only its own %s x2", other, tC)
			}
		})
	}
}
