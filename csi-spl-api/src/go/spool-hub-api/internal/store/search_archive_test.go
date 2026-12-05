package store

import (
	"context"
	"fmt"
	"sort"
	"testing"
	"time"
)

// TestSearchInArchive is SPL-7280 (in:archive) on memory and, with
// SPOOL_TEST_PG_DSN, Postgres, on the index path and the ScanOnly path.
// A word that is only in an archived topic is found by no search without
// in:archive and by every section with it; a live topic's word is not found
// with it. CONTROL: a viewer outside the topic's channel finds it neither way.
// Red control: archivedScopeSQL / the Memory check without "!= q.Archived"
// and the in:archive rows come back empty.
func TestSearchInArchive(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			se := s.(Searcher)
			tid := newTenant(t, s)
			live, gone := uuid4(), uuid4()
			mk := func(task, body string, ago time.Duration) Message {
				m := msgFor(tid, task, "box-b", now.Add(-ago), now.Add(-ago), "env-"+uuid4())
				m.Body, m.Channel, m.FromID, m.ToID = body, "team-x", "HUM-1", "CLE-07"
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			mk(live, "zebrafish is live", 4*time.Minute)
			card := msgFor(tid, gone, "box-b", now.Add(-3*time.Minute), now.Add(-3*time.Minute), "env-"+uuid4())
			card.Body, card.Channel, card.FromID, card.ToID = "quokkaword plan", "team-x", "HUM-1", "CLE-07"
			card.Files = []byte(`[{"mode":"blob","kind":"file","file_id":"` + fmt.Sprintf("%064x", 7) + `","name":"quokkaword.pdf","bytes":10,"sha256":"x"}]`)
			if _, err := s.InsertMessage(ctx, card); err != nil {
				t.Fatal(err)
			}
			reply := mk(gone, "quokkaword reply", 2*time.Minute)
			if _, err := s.SetArchived(ctx, tid, card.MsgID, "HUM-1", now.Add(-time.Minute), true); err != nil {
				t.Fatal(err)
			}
			type got struct{ msgs, topics, files []string }
			run := func(q string, viewer string, chans []string, scan bool) got {
				t.Helper()
				x := sq(t, q, now)
				x.Viewer, x.ViewerChannels, x.Archived, x.ScanOnly, x.Limit = viewer, chans, x.Q.Archive, scan, 50
				var g got
				ms, err := se.SearchMessages(ctx, tid, x)
				if err != nil {
					t.Fatalf("%s messages: %v", q, err)
				}
				g.msgs = msgIDs(ms)
				sort.Strings(g.msgs)
				ts, err := se.SearchTopics(ctx, tid, x)
				if err != nil {
					t.Fatalf("%s topics: %v", q, err)
				}
				for _, r := range ts {
					g.topics = append(g.topics, r.TaskID)
				}
				fs, err := se.SearchFiles(ctx, tid, x)
				if err != nil {
					t.Fatalf("%s files: %v", q, err)
				}
				for _, r := range fs {
					g.files = append(g.files, r.Name)
				}
				return g
			}
			wantMsgs := []string{card.MsgID, reply.MsgID}
			sort.Strings(wantMsgs)
			for _, scan := range []bool{false, true} {
				// without in:archive: nothing, as before (specs/041 FR-TA-003)
				if g := run("quokkaword", "HUM-1", []string{"team-x"}, scan); len(g.msgs)+len(g.topics)+len(g.files) != 0 {
					t.Fatalf("scan=%v quokkaword without in:archive: %+v, want nothing", scan, g)
				}
				g := run("in:archive quokkaword", "HUM-1", []string{"team-x"}, scan)
				if fmt.Sprint(g.msgs) != fmt.Sprint(wantMsgs) || fmt.Sprint(g.topics) != fmt.Sprint([]string{gone}) ||
					fmt.Sprint(g.files) != fmt.Sprint([]string{"quokkaword.pdf"}) {
					t.Fatalf("scan=%v in:archive quokkaword: %+v, want msgs %v topic %s file quokkaword.pdf", scan, g, wantMsgs, gone)
				}
				// in:archive leaves the live topics out
				if g := run("in:archive zebrafish", "HUM-1", []string{"team-x"}, scan); len(g.msgs)+len(g.topics) != 0 {
					t.Fatalf("scan=%v in:archive zebrafish: %+v, want nothing (a live topic)", scan, g)
				}
				if g := run("zebrafish", "HUM-1", []string{"team-x"}, scan); len(g.msgs) != 1 || len(g.topics) != 1 {
					t.Fatalf("scan=%v zebrafish: %+v, want the live topic", scan, g)
				}
				// CONTROL: a viewer outside #team-x finds it neither way
				for _, q := range []string{"quokkaword", "in:archive quokkaword"} {
					if g := run(q, "HUM-2", nil, scan); len(g.msgs)+len(g.topics)+len(g.files) != 0 {
						t.Fatalf("scan=%v %s as HUM-2 (not in #team-x): %+v, want nothing", scan, q, g)
					}
				}
			}
		})
	}
}
