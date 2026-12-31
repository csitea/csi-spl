package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

// rdb 0181 on memory and, with SPOOL_TEST_PG_DSN, Postgres: an issue's
// history is created, each field change with old -> new and its actor, each
// comment of its topic, each edit of a comment (SPL-6480: who and when),
// archive / unarchive and the level cascade, oldest first; another tenant
// never reads it, a deleted issue has none.
func TestIssueHistory(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			t0 := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
			at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
			is, hs := s.(Issues), s.(IssueHistories)
			a, b := uid("iha-"), uid("ihb-")
			for _, tn := range []string{a, b} {
				if err := s.CreateTenant(ctx, Tenant{ID: tn, RootPubKey: pubkey()}); err != nil {
					t.Fatal(err)
				}
			}
			task := uuid4()
			one, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "first", TaskID: task, CreatedBy: "HUM-1"}, at(0))
			if err != nil {
				t.Fatal(err)
			}
			kid, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "kid", TaskID: uuid4(), CreatedBy: "HUM-1", Parent: one.Number}, at(0))
			if err != nil || kid.Level != 3 {
				t.Fatalf("subtask: %+v %v", kid, err)
			}
			st, prio, who, desc := IssueBlocked, 2, "CLE-01", "## new"
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Status: &st, Priority: &prio, Assignee: &who, Description: &desc}, "HUM-2", at(1)); err != nil {
				t.Fatal(err)
			}
			c := msgFor(a, task, "box-wui", at(2), at(2), "c1")
			c.FromID, c.Body = "HUM-3", strings.Repeat("x", 300)
			if _, err := s.InsertMessage(ctx, c); err != nil {
				t.Fatal(err)
			}
			// SPL-6480: the author edits the comment twice; each save is a row
			for i, sec := range []time.Duration{20 * time.Second, 40 * time.Second} {
				if _, err := s.(MessageEdits).ApplyEdit(ctx, a, c.MsgID, Edit{Body: strings.Repeat(string(rune('a'+i)), 300),
					Msg: c.Msg, Env: c.Env, EditedBy: "HUM-3", EditedAt: at(2).Add(sec)}); err != nil {
					t.Fatal(err)
				}
			}
			kind := IssueKindFeature // an epic-kind row: its subtask becomes an issue (level 2)
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Kind: &kind}, "HUM-2", at(3)); err != nil {
				t.Fatal(err)
			}
			if _, _, err := is.ArchiveIssue(ctx, a, one.Number, "HUM-4", at(4), true); err != nil {
				t.Fatal(err)
			}
			if _, _, err := is.UnarchiveIssue(ctx, a, one.Number, "HUM-5", at(5), true); err != nil {
				t.Fatal(err)
			}

			got, err := hs.IssueHistory(ctx, a, one.Number, IssueHistoryReader{})
			if err != nil {
				t.Fatal(err)
			}
			var lines []string
			for _, e := range got {
				l := e.At.Sub(t0).String() + " " + e.Actor + " " + e.Event
				if e.Field != "" {
					l += " " + e.Field + " " + deref(e.Old) + "->" + deref(e.New)
				}
				if e.Event == IssueEventCommented || e.Event == IssueEventCommentEdited {
					excerpt := e.Event == IssueEventCommented && deref(e.New) != strings.Repeat("b", issueCommentExcerpt)
					if e.MsgID != c.MsgID || excerpt || (e.Event == IssueEventCommentEdited && e.New != nil) {
						t.Fatalf("comment: %+v", e)
					}
				}
				lines = append(lines, l)
			}
			want := []string{
				"0s HUM-1 created",
				"1m0s HUM-2 changed description ->",
				"1m0s HUM-2 changed status " + IssueBacklog + "->" + IssueBlocked,
				"1m0s HUM-2 changed priority 5->2",
				"1m0s HUM-2 changed assignee HUM-1->CLE-01", // rdb 0395 (SPL-7967): filed with none, the reporter held it
				"2m0s HUM-3 commented",
				"2m20s HUM-3 comment_edited",
				"2m40s HUM-3 comment_edited",
				"3m0s HUM-2 changed level 2->1",
				"3m0s HUM-2 changed kind issue->feature",
				"4m0s HUM-4 archived",
				"5m0s HUM-5 unarchived",
			}
			if strings.Join(lines, "\n") != strings.Join(want, "\n") {
				t.Fatalf("history:\n%s\nwant:\n%s", strings.Join(lines, "\n"), strings.Join(want, "\n"))
			}
			// The cascade names who moved the subtask.
			kh, err := hs.IssueHistory(ctx, a, kid.Number, IssueHistoryReader{})
			if err != nil || len(kh) < 2 || kh[1].Actor != "HUM-2" || kh[1].Field != "level" || deref(kh[1].New) != "2" {
				t.Fatalf("subtask history: %+v %v", kh, err)
			}
			if _, err := hs.IssueHistory(ctx, b, one.Number, IssueHistoryReader{}); !errors.Is(err, ErrNotFound) {
				t.Fatalf("other tenant: %v", err)
			}
			if _, _, err := is.DeleteIssueCascade(ctx, a, one.Number, "HUM-6", at(6)); err != nil {
				t.Fatal(err)
			}
			if _, err := hs.IssueHistory(ctx, a, one.Number, IssueHistoryReader{}); !errors.Is(err, ErrNotFound) {
				t.Fatalf("deleted: %v", err)
			}
		})
	}
}

// SPL-10291: a history holds the comments, and their edits, the reader may
// read (rdb 0028), on both drivers.
func TestIssueHistoryReadDoor(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, tn, task := context.Background(), newTenant(t, s), uuid4()
			t0 := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
			is, err := s.(Issues).CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tn, Title: "door", TaskID: task, CreatedBy: "HUM-1"}, t0)
			if err != nil {
				t.Fatal(err)
			}
			for i, m := range [][4]string{{"mail", "", "c-901", "c-902"}, {"dm", "", "c-901", "HUM-1"},
				{"issues", ChannelIssues, "HUM-2", "ALL-0"}, {"private", "made-up", "HUM-2", "ALL-0"}} {
				at := t0.Add(time.Duration(i+1) * time.Minute)
				c := msgFor(tn, task, "box-wui", at, at, m[0])
				c.Body, c.Channel, c.FromID, c.ToID = m[0], m[1], m[2], m[3]
				if _, err := s.InsertMessage(ctx, c); err != nil {
					t.Fatal(err)
				}
				if _, err := s.(MessageEdits).ApplyEdit(ctx, tn, c.MsgID, Edit{Body: m[0], Msg: c.Msg, Env: c.Env,
					EditedBy: m[0] + "+", EditedAt: at.Add(time.Second)}); err != nil {
					t.Fatal(err)
				}
			}
			for want, by := range map[string]IssueHistoryReader{
				"mail mail+ dm dm+ issues issues+ private private+": {}, // no door
				"dm dm+ issues issues+":                             {Reader: "HUM-1"},
				"issues issues+":                                    {Reader: "HUM-3"},
				"issues issues+ private private+":                   {Reader: "HUM-3", ReaderChannels: []string{"made-up"}},
			} {
				evs, err := s.(IssueHistories).IssueHistory(ctx, tn, is.Number, by)
				if err != nil || len(evs) == 0 {
					t.Fatalf("%+v: %v %v", by, evs, err)
				}
				var got []string
				for _, e := range evs[1:] { // after created
					if got = append(got, e.Actor); e.New != nil {
						got[len(got)-1] = *e.New
					}
				}
				if strings.Join(got, " ") != want {
					t.Errorf("%+v reads %v, want %s", by, got, want)
				}
			}
		})
	}
}

// SPL-10291 part 2: a history follows the comments' other two read rules, on
// both drivers: a topic that touches a box locked to someone else is absent
// (in the lobby only its message), and so is a message a moderator hid; each
// with its edits. The issue's own events stay.
// RED CONTROLS: issueHistorySQL / Memory.IssueHistory without HideBoxes ->
// "lock"; without HideMsgs -> "hidden"; the edits branch without the door ->
// "hidden" reads hid+.
func TestIssueHistoryHides(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, tn, task := context.Background(), newTenant(t, s), uuid4()
			t0 := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
			is, err := s.(Issues).CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tn, Title: "hides", TaskID: task, CreatedBy: "HUM-1"}, t0)
			if err != nil {
				t.Fatal(err)
			}
			ids := map[string]string{}
			// "gone" has expired and is not swept yet: no reader reads it or its edit.
			for i, m := range [][2]string{{"lock", "box-lock"}, {"shown", "box-a"}, {"hid", "box-a"}, {"gone", "box-a"}} {
				at := t0.Add(time.Duration(i+1) * time.Minute)
				c := msgFor(tn, task, "box-b", at, at, m[0])
				c.Body, c.FromBox, c.Channel, c.FromID, c.ToID = m[0], m[1], ChannelIssues, "HUM-2", "ALL-0"
				if m[0] == "gone" {
					c.ExpiresAt = time.Now().Add(-time.Minute)
				}
				if _, err := s.InsertMessage(ctx, c); err != nil {
					t.Fatal(err)
				}
				if _, err := s.(MessageEdits).ApplyEdit(ctx, tn, c.MsgID, Edit{Body: m[0], Msg: c.Msg, Env: c.Env,
					EditedBy: m[0] + "+", EditedAt: at.Add(time.Second)}); err != nil {
					t.Fatal(err)
				}
				ids[m[0]] = c.MsgID
			}
			all := "lock lock+ shown shown+ hid hid+"
			for _, c := range []struct {
				what, want string
				by         IssueHistoryReader
			}{
				{"none", all, IssueHistoryReader{}},
				{"none, a reader", all, IssueHistoryReader{Reader: "HUM-3"}},
				{"another box", all, IssueHistoryReader{HideBoxes: []string{"box-z"}}},
				{"lock", "", IssueHistoryReader{Reader: "HUM-3", HideBoxes: []string{"box-lock"}}},
				{"lock, to box", "", IssueHistoryReader{HideBoxes: []string{"box-b"}}},
				{"lock in the lobby", "shown shown+ hid hid+", IssueHistoryReader{HideBoxes: []string{"box-lock"}, Lobby: task}},
				{"hidden", "lock lock+ shown shown+", IssueHistoryReader{Reader: "HUM-3", HideMsgs: []string{ids["hid"]}}},
			} {
				evs, err := s.(IssueHistories).IssueHistory(ctx, tn, is.Number, c.by)
				if err != nil || len(evs) == 0 || evs[0].Event != IssueEventCreated {
					t.Fatalf("%s: %v %v", c.what, evs, err)
				}
				var got []string
				for _, e := range evs[1:] {
					if got = append(got, e.Actor); e.New != nil {
						got[len(got)-1] = *e.New
					}
				}
				if strings.Join(got, " ") != c.want {
					t.Errorf("%s reads %v, want %q", c.what, got, c.want)
				}
			}
		})
	}
}
