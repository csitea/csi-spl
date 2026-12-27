package store

import (
	"cmp"
	"context"
	"fmt"
	"maps"
	"slices"
	"strings"
	"testing"
	"time"
)

// TestSearchBoxMessages (spec 209 row C2, SPL-9573): a box finds the messages
// its tail opens and nothing else, and the topics of those messages, each
// aggregated from them alone (part 1b). box-a seats c-002 and c-005; box-b
// another c-002. The channel vault and the topic flag are private scopes.
func TestSearchBoxMessages(t *testing.T) {
	rows := []struct{ what, topic, ch, from, fromBox, to, toBox, find string }{
		{"own-dm", "1", "", "c-002", "box-a", "HUM-2", "box-wui", "held"},
		{"sibling-dm", "2", "", "HUM-2", "box-wui", "c-005", "box-a", "held"},
		{"same-id-other-box-dm", "3", "", "c-002", "box-b", "HUM-2", "box-wui", ""},
		{"people-dm", "4", "", "HUM-1", "box-wui", "HUM-2", "box-wui", ""},
		{"lobby-delivered", "5", "lobby", "HUM-1", "box-wui", "ALL-0", "box-wui", "held"},
		{"lobby-never-sent", "6", "lobby", "HUM-1", "box-wui", "ALL-0", "box-wui", "lobby"},
		{"general-never-sent", "7", "general", "HUM-1", "box-wui", "ALL-0", "box-wui", "lobby"},
		{"crew", "8", "crew", "HUM-1", "box-wui", "ALL-0", "box-wui", "crew"},
		{"issues", "10", "issues", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
		{"vault-delivered", "11", "vault", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
		{"flag-delivered", "flag", "crew", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
		{"mixed-crew", "12", "crew", "HUM-1", "box-wui", "ALL-0", "box-wui", ""}, // its topic holds a private row
		{"mixed-vault", "12", "vault", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
		{"mixed-delivered", "12", "crew", "HUM-1", "box-wui", "ALL-0", "box-wui", "held"},
		{"stray-yard", "13", "yard", "HUM-1", "box-wui", "ALL-0", "box-wui", ""},
		{"stray-crew", "13", "crew", "HUM-1", "box-wui", "ALL-0", "box-wui", ""}, // its topic is yard's
	}
	seats := []string{"crew", "lobby", "vault", "issues"}
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, now, tid := context.Background(), time.Now().UTC().Truncate(time.Microsecond), newTenant(t, s)
			ds, tasks, what := s.(DedicatedStore), map[string]string{}, map[string]string{}
			taskOf, order := map[string]string{}, map[string]int{}
			equivDo(t, s.CreateChannel(ctx, Channel{TenantID: tid, ChannelID: "vault", Name: "vault", CreatedBy: "HUM-1", CreatedAt: now}))
			equivDo(t, ds.SetPrivateScope(ctx, tid, ScopeChannel, "vault", true, now))
			want := map[string][]string{}
			for i, r := range rows {
				tasks[r.topic] = cmp.Or(tasks[r.topic], uuid4())
				at := now.Add(time.Duration(i-100) * time.Second)
				m := msgFor(tid, tasks[r.topic], r.toBox, at, at, r.what)
				m.Channel, m.FromID, m.FromBox, m.ToID, m.Body = r.ch, r.from, r.fromBox, r.to, "zebra "+r.what
				m.Files = []byte(`[{"mode":"path","kind":"file","path":"/zebra.pdf","name":"zebra.pdf"}]`)
				_, err := s.InsertMessage(ctx, m)
				equivDo(t, err)
				if strings.HasSuffix(r.what, "delivered") {
					equivDo(t, s.Enqueue(ctx, tid, m.MsgID, "box-a", now, now.Add(time.Hour), 1000))
				}
				what[m.MsgID], want[r.find] = r.what, append(want[r.find], r.what)
				taskOf[r.what], order[r.what] = m.TaskID, i
			}
			equivDo(t, ds.SetPrivateScope(ctx, tid, ScopeTopic, tasks["flag"], true, now))
			for _, c := range []struct {
				who, viewer string
				box         SearchBox
				want        []string
			}{
				{"no seat", "", SearchBox{ID: "box-a"}, want["held"]},
				{"seated", "", SearchBox{ID: "box-a", Channels: seats}, slices.Concat(want["held"], want["crew"], want["lobby"])},
				{"the other box", "", SearchBox{ID: "box-b"}, []string{"same-id-other-box-dm"}},
				{"no box", "", SearchBox{Channels: seats}, nil},
				{"the browsers' box", "", SearchBox{ID: "box-wui", Channels: seats}, nil},
				{"a box and a person", "HUM-1", SearchBox{ID: "box-a", Channels: seats}, nil},
			} {
				w := slices.Sorted(slices.Values(c.want))
				wantTopics := boxTopicsOf(c.want, taskOf, order)
				for _, rel := range []bool{false, true} {
					q, got := sq(t, "zebra", now), []string{}
					q.Box, q.Viewer, q.Relevance, q.ScanOnly = &c.box, c.viewer, rel, rel
					ms, err := s.(Searcher).SearchMessages(ctx, tid, q)
					equivDo(t, err)
					for _, m := range ms {
						got = append(got, what[m.MsgID])
					}
					slices.Sort(got)
					if !slices.Equal(got, w) || !q.Hides("yard") {
						t.Errorf("%s, hides yard=%v:\n got %v\nwant %v", c.who, q.Hides("yard"), got, w)
					}
					ts, err := s.(Searcher).SearchTopics(ctx, tid, q)
					equivDo(t, err)
					if gotTopics := boxTopicsFound(ts); !maps.Equal(gotTopics, wantTopics) {
						t.Errorf("%s, relevance=%v: topics (title, rows):\n got %v\nwant %v", c.who, rel, gotTopics, wantTopics)
					}
					if fs, err := s.(Searcher).SearchFiles(ctx, tid, q); err != nil || len(fs) != 0 {
						t.Errorf("%s finds %d files, not open to a box yet: %v", c.who, len(fs), err)
					}
				}
			}
		})
	}
}

// boxTopicsOf is the topics a box must find, from the rows it must find
// (whats): one per task, titled by its first such row, counting only those. A
// topic whose first row the box may not read is titled by the first it may.
func boxTopicsOf(whats []string, taskOf map[string]string, order map[string]int) map[string]string {
	first, n := map[string]string{}, map[string]int{}
	for _, w := range whats {
		task := taskOf[w]
		if f, ok := first[task]; !ok || order[w] < order[f] {
			first[task] = w
		}
		n[task]++
	}
	out := map[string]string{}
	for task, w := range first {
		out[task] = fmt.Sprintf("zebra %s/%d", w, n[task])
	}
	return out
}

// boxTopicsFound is each found topic's title and row count.
func boxTopicsFound(ts []SearchTopicRow) map[string]string {
	out := map[string]string{}
	for _, r := range ts {
		out[r.TaskID] = fmt.Sprintf("%s/%d", r.Title, r.Count)
	}
	return out
}
