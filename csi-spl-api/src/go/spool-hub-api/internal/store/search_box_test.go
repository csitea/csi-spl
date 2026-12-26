package store

import (
	"context"
	"fmt"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"
)

// boxSearch is one fixture of the box read door (spec 209 row C2, SPL-9573):
// box-a seats c-002 and c-005, box-b another c-002. Every row says zebra and
// carries one file, both named by what the row is.
type boxSearch struct {
	t       *testing.T
	s       Store
	tid     string
	now     time.Time
	what    map[string]string // msg id -> what
	taskOf  map[string]string // what -> task
	bodySeq int
}

func (b *boxSearch) put(what, task, ch, from, fromBox, to, toBox string, edit ...func(*Message)) Message {
	b.t.Helper()
	b.bodySeq++
	at := b.now.Add(time.Duration(b.bodySeq-100) * time.Second)
	m := msgFor(b.tid, task, toBox, at, at, "e-"+what)
	m.Channel, m.FromID, m.FromBox, m.ToID, m.ToBox, m.Body = ch, from, fromBox, to, toBox, "zebra "+what
	m.ExpiresAt = b.now.Add(time.Hour)
	m.Files = []byte(fmt.Sprintf(`[{"mode":"blob","kind":"file","file_id":"%064x","name":"zebra-%s.pdf","bytes":1}]`, b.bodySeq, what))
	for _, f := range edit {
		f(&m)
	}
	if _, err := b.s.InsertMessage(context.Background(), m); err != nil {
		b.t.Fatalf("%s: %v", what, err)
	}
	b.what[m.MsgID], b.taskOf[what] = what, task
	return m
}

func (b *boxSearch) must(err error) {
	b.t.Helper()
	if err != nil {
		b.t.Fatal(err)
	}
}

func newBoxSearch(t *testing.T, s Store) *boxSearch {
	t.Helper()
	ctx := context.Background()
	b := &boxSearch{t: t, s: s, tid: newTenant(t, s), now: time.Now().UTC().Truncate(time.Microsecond),
		what: map[string]string{}, taskOf: map[string]string{}}
	for _, ch := range []string{"crew", "den", "yard", "vault"} {
		b.must(s.CreateChannel(ctx, Channel{TenantID: b.tid, ChannelID: ch, Name: ch, CreatedBy: "HUM-1", CreatedAt: b.now}))
	}
	ds := s.(DedicatedStore)
	b.must(ds.SetPrivateScope(ctx, b.tid, ScopeChannel, "vault", true, b.now))
	person := func(what, task, ch string) Message {
		return b.put(what, task, ch, "HUM-1", "box-wui", "ALL-0", "box-wui")
	}
	deliver := func(m Message) { b.must(s.Enqueue(ctx, b.tid, m.MsgID, "box-a", b.now, b.now.Add(time.Hour), 1000)) }

	b.put("own-dm", uuid4(), "", "c-002", "box-a", "HUM-2", "box-wui")
	b.put("sibling-dm", uuid4(), "", "HUM-2", "box-wui", "c-005", "box-a")
	b.put("same-id-other-box-dm", uuid4(), "", "c-002", "box-b", "HUM-2", "box-wui")
	b.put("people-dm", uuid4(), "", "HUM-1", "box-wui", "HUM-2", "box-wui")
	deliver(person("lobby-delivered", uuid4(), ChannelLobby))
	person("lobby-never-sent", uuid4(), ChannelLobby)
	person("general-never-sent", uuid4(), ChannelGeneralAlias)
	person("crew-seated", uuid4(), "crew")
	person("den-seated", uuid4(), "den") // its files need a second door
	person("yard-unseated", uuid4(), "yard")
	person("issues-hidden", uuid4(), ChannelIssues)
	deliver(person("vault-delivered", uuid4(), "vault"))
	flagged := uuid4()
	deliver(person("private-topic-delivered", flagged, "crew"))
	b.must(ds.SetPrivateScope(ctx, b.tid, ScopeTopic, flagged, true, b.now))
	// a crew topic with a private row in it: only what the box holds
	mixed := uuid4()
	person("mixed-crew-never-sent", mixed, "crew")
	person("mixed-vault", mixed, "vault")
	deliver(person("mixed-crew-delivered", mixed, "crew"))
	// a yard topic with a crew row: the topic is not one of crew
	strayTask := uuid4()
	person("stray-yard", strayTask, "yard")
	person("stray-crew", strayTask, "crew")
	// one topic, a hidden first row and a held one
	half := uuid4()
	person("half-hidden", half, "yard")
	b.put("half-held", half, "yard", "HUM-1", "box-wui", "c-002", "box-a")
	b.put("expired", uuid4(), "", "c-002", "box-a", "HUM-2", "box-wui", func(m *Message) { m.ExpiresAt = b.now.Add(-time.Second) })
	return b
}

// reads runs the three searches and returns what each found, sorted; topics
// as what of their tasks' rows is counted.
func (b *boxSearch) reads(q SearchQuery) (msgs, files []string, topics map[string]SearchTopicRow) {
	b.t.Helper()
	ctx, se := context.Background(), b.s.(Searcher)
	ms, err := se.SearchMessages(ctx, b.tid, q)
	b.must(err)
	for _, m := range ms {
		msgs = append(msgs, b.what[m.MsgID])
	}
	fs, err := se.SearchFiles(ctx, b.tid, q)
	b.must(err)
	for _, f := range fs {
		files = append(files, b.what[f.Msg.MsgID])
	}
	ts, err := se.SearchTopics(ctx, b.tid, q)
	b.must(err)
	topics = map[string]SearchTopicRow{}
	for _, r := range ts {
		topics[r.TaskID] = r
	}
	sort.Strings(msgs)
	sort.Strings(files)
	return msgs, files, topics
}

// tailed is what the box opens today, topic by topic: BoxTaskEnvelopes with
// the hub's tailChannelDoor.
func (b *boxSearch) tailed(box *SearchBox) []string {
	b.t.Helper()
	ctx := context.Background()
	var out []string
	seen := map[string]bool{}
	for _, task := range b.taskOf {
		if seen[task] {
			continue
		}
		seen[task] = true
		tctx := ctx
		ch, err := b.s.TopicChannel(ctx, b.tid, task)
		b.must(err)
		private, err := b.s.(DedicatedStore).IsPrivateScope(ctx, b.tid, ScopeTopic, task)
		b.must(err)
		if ch = NormalizeChannel(ch); !private && !ChannelHidden(ch) && slices.Contains(box.Channels, ch) {
			tctx = WithTailChannel(ctx, ch)
		}
		envs, err := b.s.BoxTaskEnvelopes(tctx, b.tid, task, box.ID, b.now)
		b.must(err)
		for _, e := range envs {
			out = append(out, strings.TrimPrefix(string(e), "e-"))
		}
	}
	sort.Strings(out)
	return out
}

func (b *boxSearch) same(name string, got, want []string) {
	b.t.Helper()
	sort.Strings(want)
	if fmt.Sprint(got) != fmt.Sprint(want) {
		b.t.Errorf("%s:\n got %v\nwant %v", name, got, want)
	}
}

// TestSearchBoxDoor: a box finds what its tail opens and nothing else, in
// messages, topics (title, parties, count) and files, by the index path, the
// scan path and by relevance.
func TestSearchBoxDoor(t *testing.T) {
	held := []string{"own-dm", "sibling-dm", "lobby-delivered", "mixed-crew-delivered", "half-held"}
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			b := newBoxSearch(t, s)
			for _, c := range []struct {
				name        string
				box         *SearchBox
				msgs, files []string // beyond held
			}{
				{"no seat", &SearchBox{ID: "box-a"}, nil, nil},
				{"seated in crew and den, den's files closed",
					&SearchBox{ID: "box-a", Channels: []string{"crew", "den"}, FileChannels: []string{"crew", "yard"}},
					[]string{"crew-seated", "den-seated"}, []string{"crew-seated"}},
				{"seated in lobby, a private and a hidden channel",
					&SearchBox{ID: "box-a", Channels: []string{ChannelLobby, "vault", ChannelIssues}, FileChannels: []string{ChannelLobby, "vault"}},
					[]string{"lobby-never-sent", "general-never-sent"}, []string{"lobby-never-sent", "general-never-sent"}},
			} {
				for _, mode := range []string{"index", "scan", "relevance"} {
					q := sq(t, "zebra", b.now)
					q.Box, q.ScanOnly, q.Relevance = c.box, mode == "scan", mode == "relevance"
					msgs, files, topics := b.reads(q)
					at := c.name + ", " + mode
					b.same(at+": messages", msgs, append(slices.Clone(held), c.msgs...))
					b.same(at+": files", files, append(slices.Clone(held), c.files...))
					b.same(at+": messages against the tail", msgs, b.tailed(c.box))
					// the topics' own count and parties come from those rows alone
					n := 0
					for _, r := range topics {
						n += r.Count
					}
					if n != len(msgs) {
						t.Errorf("%s: topics count %d rows, want %d", at, n, len(msgs))
					}
					if half := topics[b.taskOf["half-held"]]; half.Title != "zebra half-held" || half.Count != 1 {
						t.Errorf("%s: a topic with a hidden first row shows %q, %d rows", at, half.Title, half.Count)
					}
				}
			}
		})
	}
}

// TestSearchBoxDoorShut: an unknown reader reads nothing, never everything;
// box-b does not read box-a's; another workspace reads none of it; a page
// continued from a person's cursor stays behind the door.
func TestSearchBoxDoorShut(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			b := newBoxSearch(t, s)
			all := []string{"crew", ChannelLobby}
			for what, edit := range map[string]func(*SearchQuery){
				"an empty box":               func(q *SearchQuery) { q.Box = &SearchBox{Channels: all, FileChannels: all} },
				"box-wui":                    func(q *SearchQuery) { q.Box = &SearchBox{ID: "box-wui", Channels: all, FileChannels: all} },
				"a box and a person at once": func(q *SearchQuery) { q.Box, q.Viewer = &SearchBox{ID: "box-a", Channels: all}, "HUM-1" },
				"an unknown box":             func(q *SearchQuery) { q.Box = &SearchBox{ID: "box-none"} },
			} {
				q := sq(t, "zebra", b.now)
				edit(&q)
				if msgs, files, topics := b.reads(q); len(msgs)+len(files)+len(topics) != 0 {
					t.Errorf("%s reads %v %v and %d topics", what, msgs, files, len(topics))
				}
				if !q.Hides("yard") {
					t.Errorf("%s sees the name of a channel it is not in", what)
				}
			}
			q := sq(t, "zebra", b.now)
			q.Box = &SearchBox{ID: "box-b"}
			msgs, _, _ := b.reads(q)
			b.same("box-b", msgs, []string{"same-id-other-box-dm"})

			q.Box, q.Limit = &SearchBox{ID: "box-a"}, 1
			q.AfterAt, q.AfterID = b.now, uuid4() // as after a person's newest hit
			var walk []string
			for range 20 {
				rs, err := s.(Searcher).SearchMessages(context.Background(), b.tid, q)
				b.must(err)
				if len(rs) == 0 {
					break
				}
				walk = append(walk, b.what[rs[0].MsgID])
				q.AfterAt, q.AfterID = rs[0].ReceivedAt, rs[0].MsgID
			}
			sort.Strings(walk)
			b.same("page by page", walk, []string{"own-dm", "sibling-dm", "lobby-delivered", "mixed-crew-delivered", "half-held"})

			b.tid = newTenant(t, s)
			q = sq(t, "zebra", b.now)
			q.Box = &SearchBox{ID: "box-a", Channels: all, FileChannels: all}
			if msgs, files, topics := b.reads(q); len(msgs)+len(files)+len(topics) != 0 {
				t.Errorf("another workspace reads %v %v and %d topics", msgs, files, len(topics))
			}
		})
	}
}
