package store

import (
	"context"
	"fmt"
	"reflect"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Spec 212 row M3 (SPL-9440): the tags on the message reads and the reads by
// tag. Memory always; Postgres with a DSN (hub-pg.tst.sh, PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run 'TaggedMessages|MessageTagSlugs|MessageTagReads' -v

// tagReadRig is one workspace with messages at base + n seconds.
type tagReadRig struct {
	t    *testing.T
	s    Store
	tid  string
	base time.Time
	n    int
}

func newTagReadRig(t *testing.T, s Store) *tagReadRig {
	return &tagReadRig{t: t, s: s, tid: newTenant(t, s), base: time.Now().UTC().Truncate(time.Microsecond).Add(-time.Hour)}
}

// put stores the next message of task in channel ch ("" = a DM GRK-03 ->
// CLE-07), body its text, change (may be nil) applied first, with tags.
func (r *tagReadRig) put(task, ch, body string, change func(*Message), tags ...string) string {
	r.t.Helper()
	r.n++
	at := r.base.Add(time.Duration(r.n) * time.Second)
	m := msgFor(r.tid, task, "box-b", at, at, `{"n":"`+uuid4()+`"}`)
	m.Channel, m.Body, m.Msg = ch, body, []byte(`{"v":1,"body":"`+body+`"}`)
	if change != nil {
		change(&m)
	}
	if _, err := r.s.InsertMessage(context.Background(), m); err != nil {
		r.t.Fatal(err)
	}
	for _, tag := range tags {
		if _, err := r.s.(MessageTagStore).AddMessageTag(context.Background(), MessageTagWrite{Tenant: r.tid, MsgID: m.MsgID, Raw: tag, By: "HUM-1", At: at}); err != nil {
			r.t.Fatal(err)
		}
	}
	return m.MsgID
}

func (r *tagReadRig) read(q TaggedMsgQuery) []TaggedMsg {
	r.t.Helper()
	if q.Now.IsZero() {
		q.Now = r.base.Add(time.Hour)
	}
	got, err := r.s.(TaggedMessageReader).ViewTaggedMessages(context.Background(), r.tid, q)
	if err != nil {
		r.t.Fatal(err)
	}
	return got
}

func taggedIDs(ms []TaggedMsg) []string {
	out := []string{}
	for _, m := range ms {
		out = append(out, m.MsgID)
	}
	return out
}

// The filter: any of the tags (OR), across topics or in one, oldest first,
// paged by the cursor without a gap or a repeat; each message once, with all
// its own tags, its channel, its topic and the topic's title; a topic tag of
// the same slug and another workspace's message give nothing.
// RED CONTROL: scope() asking for every tag (AND: GROUP BY .. HAVING count(*)
// = n; slices.ContainsFunc over q.Tags in Memory) -> the messages carrying one
// of the two are missing.
func TestTaggedMessagesFilter(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			r, a, b := newTagReadRig(t, s), uuid4(), uuid4()
			a1 := r.put(a, ChannelLobby, "topic a", nil, "spl-12")
			b1 := r.put(b, ChannelAlerts, "topic b", nil, "spl-123")
			r.put(a, ChannelLobby, "no tag", nil)
			both := r.put(a, ChannelLobby, "both", nil, "spl-123", "spl-12", "extra")
			b2 := r.put(b, ChannelAlerts, "b again", nil, "spl-12")
			r.put(b, ChannelAlerts, "other tag", nil, "extra")
			if _, err := s.(TopicTagStore).AddTopicTag(context.Background(), r.tid, a, "topic-only", "HUM-1", r.base); err != nil {
				t.Fatal(err)
			}
			other := newTagReadRig(t, s)
			other.put(uuid4(), ChannelLobby, "elsewhere", nil, "spl-12")
			two := []string{"spl-12", "spl-123"}
			for _, c := range []struct {
				name string
				q    TaggedMsgQuery
				want []string
			}{
				{"any of two", TaggedMsgQuery{Tags: two}, []string{a1, b1, both, b2}},
				{"one", TaggedMsgQuery{Tags: two[1:]}, []string{b1, both}},
				{"one topic", TaggedMsgQuery{Tags: two, TaskID: b}, []string{b1, b2}},
				{"a topic's tag", TaggedMsgQuery{Tags: []string{"topic-only"}}, []string{}},
				{"no such tag", TaggedMsgQuery{Tags: []string{"spl-1"}}, []string{}},
				{"no such topic", TaggedMsgQuery{Tags: two, TaskID: "nope"}, []string{}},
			} {
				if got := taggedIDs(r.read(c.q)); !reflect.DeepEqual(got, c.want) {
					t.Errorf("%s: %v, want %v", c.name, got, c.want)
				}
			}
			p1 := r.read(TaggedMsgQuery{Tags: two, Limit: 2})
			if len(p1) != 2 {
				t.Fatalf("a page of 2: %v", taggedIDs(p1))
			}
			p2 := r.read(TaggedMsgQuery{Tags: two, Limit: 9, AfterAt: p1[1].ReceivedAt, AfterID: p1[1].MsgID})
			if got := append(taggedIDs(p1), taggedIDs(p2)...); !reflect.DeepEqual(got, []string{a1, b1, both, b2}) {
				t.Errorf("two pages: %v", got)
			}
			if m := p2[0]; !reflect.DeepEqual(m.Tags, []string{"extra", "spl-12", "spl-123"}) || m.TaskID != a || m.RowChannel != ChannelLobby || m.TopicTitle != "topic a" {
				t.Errorf("a message's place: tags %v task %s channel %q title %q", m.Tags, m.TaskID, m.RowChannel, m.TopicTitle)
			}
		})
	}
}

// The door: a private channel's message, a DM and a loop prompt reach only
// who may read them; a hidden message and a topic that touches a locked box
// are absent (in the lobby only the message itself); archived messages and
// topics leave the read across topics, and one topic still reads. A title
// never comes from a line the reader may not read.
// RED CONTROL: door() without its reader part -> the outsider reads "priv"
// and the DM; lock() returning "" -> the locked topic's open line comes back.
func TestTaggedMessagesDoor(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, r, lobby := context.Background(), newTagReadRig(t, s), uuid4()
			tag := []string{"x"}
			mixed, locked := uuid4(), uuid4()
			dm := r.put(mixed, "", "dm secret", func(m *Message) { m.FromID, m.ToID = "HUM-2", "CLE-07" }, "x")
			open := r.put(mixed, ChannelLobby, "open line", nil, "x")
			priv := r.put(uuid4(), "priv", "private", nil, "x")
			r.put(uuid4(), ChannelLobby, "loop prompt", func(m *Message) { m.LoopID = uuid4() }, "x")
			hidden := r.put(uuid4(), ChannelLobby, "hidden", nil, "x")
			lockOpen := r.put(locked, ChannelLobby, "beside a locked box", nil, "x")
			r.put(locked, ChannelLobby, "from it", func(m *Message) { m.FromBox = "box-own" })
			feed := r.put(lobby, ChannelLobby, "feed", nil, "x")
			feedLocked := r.put(lobby, ChannelLobby, "feed locked", func(m *Message) { m.FromBox = "box-own" }, "x")
			arch := uuid4()
			card := r.put(arch, ChannelLobby, "archived", nil, "x")
			reply := r.put(arch, ChannelLobby, "its reply", func(m *Message) { m.IsParent = 0 }, "x")
			if _, err := s.SetArchived(ctx, r.tid, card, "HUM-1", r.base.Add(time.Minute), true); err != nil {
				t.Fatal(err)
			}
			full := TaggedMsgQuery{Tags: tag, Lobby: lobby, HideMsgs: []string{hidden}, HideBoxes: []string{"box-own"}}
			as := func(q TaggedMsgQuery, hum string, chans ...string) TaggedMsgQuery {
				q.Reader, q.ReaderChannels = hum, chans
				return q
			}
			one := as(full, "HUM-1")
			one.TaskID = arch
			for _, c := range []struct {
				name string
				q    TaggedMsgQuery
				want []string
			}{
				{"an outsider", as(full, "HUM-1"), []string{open, feed}},
				{"the DM's end", as(full, "HUM-2"), []string{dm, open, feed}},
				{"a channel member", as(full, "HUM-1", "priv"), []string{open, priv, feed}},
				{"the lock's owner, a moderator", TaggedMsgQuery{Tags: tag, Lobby: lobby, Reader: "HUM-1"}, []string{open, hidden, lockOpen, feed, feedLocked}},
				{"one archived topic", one, []string{card, reply}},
			} {
				if got := taggedIDs(r.read(c.q)); !reflect.DeepEqual(got, c.want) {
					t.Errorf("%s: %v, want %v", c.name, got, c.want)
				}
			}
			if got := r.read(as(full, "HUM-1")); got[0].TopicTitle != "open line" || got[1].TopicTitle != "" {
				t.Errorf("titles: %q %q, want the readable line and none in the lobby", got[0].TopicTitle, got[1].TopicTitle)
			}
			if got := r.read(as(full, "HUM-2")); got[0].TopicTitle != "dm secret" {
				t.Errorf("CONTROL: the DM's end reads its title %q", got[0].TopicTitle)
			}
		})
	}
}

// An issue's topic is titled by the issue.
func TestTaggedMessagesIssueTitle(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			r, task := newTagReadRig(t, s), uuid4()
			i, err := s.(Issues).CreateIssue(context.Background(), Issue{TenantID: r.tid, Title: "Tag filter", TaskID: task, Discussions: []string{uuid4()}, CreatedBy: "HUM-1"}, r.base)
			if err != nil {
				t.Fatal(err)
			}
			r.put(task, ChannelIssues, "a comment", nil, "x")
			if got := r.read(TaggedMsgQuery{Tags: []string{"x"}, Reader: "HUM-1"}); len(got) != 1 || got[0].TopicTitle != IssueKey(i.Prefix, i.Number)+" Tag filter" {
				t.Fatalf("issue topic: %+v", got)
			}
		})
	}
}

// Every message read carries the message's own tags, sorted, nil when it has
// none: a topic, the card batch, the archive. The topic's own tag is not one.
func TestMessageTagSlugsOnReads(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, r, task := context.Background(), newTagReadRig(t, s), uuid4()
			now := r.base.Add(time.Hour)
			card := r.put(task, ChannelLobby, "card", func(m *Message) { m.MsgID = task }, "b", "a")
			r.put(task, ChannelLobby, "plain", func(m *Message) { m.IsParent = 0 })
			if _, err := s.(TopicTagStore).AddTopicTag(ctx, r.tid, task, "topic", "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			check := func(what string, ms []ViewMsg, err error) {
				t.Helper()
				if err != nil || len(ms) != 2 || !reflect.DeepEqual(ms[0].Tags, []string{"a", "b"}) || ms[1].Tags != nil {
					t.Errorf("%s: %v %+v", what, err, ms)
				}
			}
			ms, err := s.ViewTopic(ctx, r.tid, TopicMsgQuery{TaskID: task, Now: now})
			check("ViewTopic", ms, err)
			ms, err = s.ViewTopic(WithMemo(ctx), r.tid, TopicMsgQuery{TaskID: task, Now: now})
			check("ViewTopic in a view request", ms, err)
			if b, ok := s.(TopicsMessager); ok {
				got, _, err := b.ViewTopicsMessages(ctx, r.tid, TopicsMsgQuery{TaskIDs: []string{task}, PerTopic: 5, Now: now})
				ms = got[task]
				if len(ms) == 2 { // newest first
					ms[0], ms[1] = ms[1], ms[0]
				}
				check("ViewTopicsMessages", ms, err)
			}
			if _, err := s.SetArchived(ctx, r.tid, card, "HUM-1", now, true); err != nil {
				t.Fatal(err)
			}
			cards, err := s.ArchivedCards(ctx, r.tid, ArchivedQuery{Now: now, Limit: 5})
			if err != nil || len(cards) != 1 || !reflect.DeepEqual(cards[0].Tags, []string{"a", "b"}) {
				t.Errorf("ArchivedCards: %v %+v", err, cards)
			}
		})
	}
}

// batchCounter counts the round trips (batches) and the statements in them.
type batchCounter struct {
	mu             sync.Mutex
	batches, stmts int
}

func (c *batchCounter) TraceQueryStart(ctx context.Context, _ *pgx.Conn, _ pgx.TraceQueryStartData) context.Context {
	return ctx
}
func (c *batchCounter) TraceQueryEnd(context.Context, *pgx.Conn, pgx.TraceQueryEndData) {}
func (c *batchCounter) TraceBatchStart(ctx context.Context, _ *pgx.Conn, d pgx.TraceBatchStartData) context.Context {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.batches, c.stmts = c.batches+1, c.stmts+d.Batch.Len()
	return ctx
}
func (c *batchCounter) TraceBatchQuery(context.Context, *pgx.Conn, pgx.TraceBatchQueryData) {}
func (c *batchCounter) TraceBatchEnd(context.Context, *pgx.Conn, pgx.TraceBatchEndData)     {}

// The tags cost no query per message: a read of 3 and of 60 tagged messages
// over 3 topics sends the same round trips and statements. The counts include
// each batch's scope statement.
// RED CONTROL: ViewTopic reading MessageTags per row -> 60 more batches.
func TestMessageTagReadsQueryCount(t *testing.T) {
	pgOnly(t)
	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(perfDSN(t))
	if err != nil {
		t.Fatal(err)
	}
	tr := &batchCounter{}
	cfg.ConnConfig.Tracer = tr
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	s := &Postgres{pool: pool}
	for _, n := range []int{3, 60} {
		r := newTagReadRig(t, s)
		tasks := []string{uuid4(), uuid4(), uuid4()}
		for i := 0; i < n; i++ {
			r.put(tasks[i%3], ChannelLobby, fmt.Sprint("m", i), nil, "x", fmt.Sprint("t", i%5))
		}
		now := r.base.Add(time.Hour)
		for _, c := range []struct {
			name           string
			batches, stmts int
			read           func(context.Context) (int, error)
		}{
			// scope + page; scope + deliveries, tags, reactions
			{"ViewTopic", 2, 6, func(ctx context.Context) (int, error) {
				ms, err := s.ViewTopic(ctx, r.tid, TopicMsgQuery{TaskID: tasks[0], Now: now})
				return len(ms) * 3, err
			}},
			{"ViewTopicsMessages", 2, 6, func(ctx context.Context) (int, error) {
				ms, _, err := s.ViewTopicsMessages(ctx, r.tid, TopicsMsgQuery{TaskIDs: tasks, PerTopic: 50, Now: now})
				return len(ms[tasks[0]]) * 3, err
			}},
			// and the topic titles
			{"ViewTaggedMessages", 2, 7, func(ctx context.Context) (int, error) {
				ms, err := s.ViewTaggedMessages(ctx, r.tid, TaggedMsgQuery{Tags: []string{"x"}, Now: now})
				return len(ms), err
			}},
		} {
			*tr = batchCounter{}
			got, err := c.read(WithMemo(ctx))
			if err != nil || got != n {
				t.Fatalf("%s: %d messages, want %d: %v", c.name, got, n, err)
			}
			t.Logf("%s of %d messages: %d round trips, %d statements", c.name, n, tr.batches, tr.stmts)
			if tr.batches != c.batches || tr.stmts != c.stmts {
				t.Errorf("%s of %d messages: %d round trips, %d statements, want %d and %d", c.name, n, tr.batches, tr.stmts, c.batches, c.stmts)
			}
		}
	}
}
