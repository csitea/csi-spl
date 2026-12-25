package store

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"
)

// SPL-9515 (spec 150 3.4.1): the unfinished issues of the priority-1
// discussions, on Memory and, with SPOOL_TEST_PG_DSN, on Postgres.
//
// RED CONTROL: drop IssueClosed (Memory) or the status filter (Postgres)
// -> done and diss are listed; drop the archived-card test -> topic C is.
func TestPrioOneOpenIssues(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 25, 5, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid, far := newTenant(t, st), newTenant(t, st)
			is, ps, po := st.(Issues), st.(TopicPriorityStore), st.(PrioOneOpen)
			topicA, topicB, topicC, topicD := uuid4(), uuid4(), uuid4(), uuid4() // 1; 2; 1 but archived; 1, no open issue
			set := func(tn, topic string, prio int) {
				t.Helper()
				if _, err := ps.SetTopicPriority(ctx, tn, topic, prio, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			status := func(i Issue, s string) {
				t.Helper()
				if _, err := is.UpdateIssue(ctx, i.TenantID, i.Number, IssuePatch{Status: &s}, "c-1", t0); err != nil {
					t.Fatal(err)
				}
			}
			want := []string{}
			for _, s := range IssueStatuses {
				i := chainIssue(t, is, tid, topicA, t0)
				status(i, s)
				if s != IssueDone && s != IssueDiss {
					want = append(want, IssueKey(i.Prefix, i.Number))
				}
			}
			if len(want) != 6 {
				t.Fatalf("CONTROL: %d unfinished statuses, want 6 of %v", len(want), IssueStatuses)
			}
			chainIssue(t, is, tid, topicB, t0)
			status(chainIssue(t, is, tid, topicC, t0), IssueQAS) // an archive leaves qas as it is
			status(chainIssue(t, is, tid, topicD, t0), IssueDone)
			card := Message{TenantID: tid, MsgID: topicC, TaskID: topicC, Channel: ChannelLobby, TS: t0, FromBox: "box-wui", FromID: "HUM-1",
				ToBox: "box-wui", ToID: "ALL-0", Kind: "note", Body: "C", Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "sig",
				Env: []byte(`{"env":1}`), ReceivedAt: t0, ExpiresAt: t0.AddDate(1, 0, 0), IsParent: 1}
			if _, err := st.InsertMessage(ctx, card); err != nil {
				t.Fatal(err)
			}
			keys := func(all bool) (string, string) {
				t.Helper()
				rows, err := po.PrioOneOpenIssues(ctx, tid, all)
				if err != nil {
					t.Fatal(err)
				}
				own, foreign := []string{}, []string{}
				for _, r := range rows {
					switch {
					case r.PrioTenant != tid || r.SetBy != "HUM-10": // another test's workspace
					case r.IssueTenant == tid:
						own = append(own, r.Key)
					default:
						foreign = append(foreign, r.IssueTenant+" "+r.Key)
					}
				}
				return strings.Join(own, " "), strings.Join(foreign, " ")
			}
			if got, _ := keys(false); got != "" {
				t.Errorf("no discussion at 1: %q, want none", got)
			}
			set(tid, topicA, 1)
			set(tid, topicB, 2)
			set(tid, topicD, 1)
			set(tid, IssueDiscussionDefault(tid), 1)
			chainIssue(t, is, tid, IssueDiscussionDefault(tid), t0)
			if got, _ := keys(false); got != strings.Join(want, " ") {
				t.Errorf("discussion A at 1: %q, want %q", got, strings.Join(want, " "))
			}
			// an issue of another workspace on the same discussion: only with all
			fi := chainIssue(t, is, far, topicA, t0)
			if _, f := keys(false); f != "" {
				t.Errorf("own scope shows another workspace: %q", f)
			}
			if own, f := keys(true); own != strings.Join(want, " ") || f != fmt.Sprintf("%s %s", far, IssueKey(fi.Prefix, fi.Number)) {
				t.Errorf("all: own %q far %q", own, f)
			}
			set(tid, topicC, 1)
			if got, _ := keys(false); len(strings.Fields(got)) != len(want)+1 {
				t.Fatalf("CONTROL: live discussion C at 1 adds its issue: %q", got)
			}
			if _, err := st.SetArchived(ctx, tid, topicC, "HUM-1", t0, true); err != nil {
				t.Fatal(err)
			}
			if got, _ := keys(false); got != strings.Join(want, " ") {
				t.Errorf("archived discussion C: %q, want %q", got, strings.Join(want, " "))
			}
		})
	}
}
