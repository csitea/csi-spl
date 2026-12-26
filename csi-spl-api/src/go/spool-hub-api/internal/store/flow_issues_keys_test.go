package store

import (
	"context"
	"testing"
	"time"
)

// SPL-9453 (owner HUM-10, t1 9ae1bc6e: "the issues discussions must not
// present every new msg as unread, but only those which are tagging directly
// the person"): the row keys count a line in #issues only when its text tags
// the member. The Flow's own counts and every other channel keep all lines.
func TestFlowKeysIssuesCountOnlyDirectTags(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fe, rm := s.(FlowEvents), s.(ReadMarks)
			ctx := context.Background()
			base := time.Now().UTC().Truncate(time.Microsecond)
			now := base.Add(time.Hour)
			tid := newTenant(t, s)
			n := 0
			post := func(from, to, channel, task, body, kind string) Message {
				t.Helper()
				n++
				at := base.Add(time.Duration(n) * time.Second)
				m := msgFor(tid, task, "box-a", at, at, "env-"+uuid4())
				m.FromID, m.FromBox, m.ToID, m.Channel, m.Body, m.Kind = from, "box-a", to, channel, body, kind
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			want := func(when, member string, unreadTotal int, keys map[string]int) {
				t.Helper()
				p, err := fe.FlowRead(ctx, FlowQuery{Tenant: tid, Member: member, Now: now})
				if err != nil {
					t.Fatal(err)
				}
				if p.Unread.Total != unreadTotal || len(p.Keys) != len(keys) {
					t.Fatalf("%s, %s: unread %d keys %v, want %d %v", when, member, p.Unread.Total, p.Keys, unreadTotal, keys)
				}
				for k, v := range keys {
					if p.Keys[k] != v {
						t.Fatalf("%s, %s: keys %v, want %v", when, member, p.Keys, keys)
					}
				}
			}

			// HUM-1 takes part in both topics, so every later line is a reply to them.
			issue, plain := uuid4(), uuid4()
			lines := []struct{ to, body, kind string }{
				{"ALL-0", "status: tests are green", "note"},
				{"HUM-1", "only addressed to you", "note"},
				{"ALL-0", "@HUM-2 yours", "note"},
				{"ALL-0", "@HUM-10 @HUM-1x @channel @all: not HUM-1", "note"},
				{"ALL-0", "I am blocked", "blocker"},
			}
			for ch, task := range map[string]string{ChannelIssues: issue, "lobby": plain} {
				post("HUM-1", "ALL-0", ch, task, "mine", "note")
				for _, l := range lines {
					post("c-034", l.to, ch, task, l.body, l.kind)
				}
			}
			want("five untagged lines each", "HUM-1", 10, map[string]int{"ch:lobby": 5, ThreadMarkKey(plain): 5})

			// The tag, in a blocker too: its flow kind is "blocked", the text decides.
			tag := post("c-034", "ALL-0", ChannelIssues, issue, "I need @HUM-1, please answer", "blocker")
			want("one tag", "HUM-1", 11, map[string]int{"ch:lobby": 5, ThreadMarkKey(plain): 5, "ch:issues": 1, ThreadMarkKey(issue): 1})

			pushes, err := fe.FlowFanout(ctx, tid, tag.MsgID, []string{"HUM-1"}, now, "")
			if err != nil {
				t.Fatal(err)
			}
			if got := pushes["HUM-1"].Keys; got["ch:issues"] != 1 || got[ThreadMarkKey(issue)] != 1 {
				t.Fatalf("fan-out keys %v, want 1 on ch:issues and its topic", got)
			}

			// Opening the discussion writes its t: mark: both numbers go.
			if err := rm.SaveReadMarks(ctx, tid, "HUM-1", map[string]ReadMark{ThreadMarkKey(issue): {At: tag.ReceivedAt, MsgID: tag.MsgID}}, now); err != nil {
				t.Fatal(err)
			}
			want("discussion opened", "HUM-1", 5, map[string]int{"ch:lobby": 5, ThreadMarkKey(plain): 5})
		})
	}
}
