package store

import (
	"context"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// unansweredFixture is one tenant's messages for has:poll and is:unanswered
// (spec 209 section 4.10): each case is a topic of its own, by name.
type unansweredFixture struct {
	t      *testing.T
	s      Store
	tenant string
	now    time.Time
	ids    map[string]string // msg_id -> case name
}

// post inserts a message ago before now in task; edit changes it first.
func (f *unansweredFixture) post(task, body string, ago time.Duration, edit func(*Message)) Message {
	f.t.Helper()
	m := msgFor(f.tenant, task, "box-b", f.now.Add(-ago), f.now.Add(-ago), "env-"+uuid4())
	m.Body, m.FromID, m.ToID, m.Channel = body, "CLE-07", "ALL-0", "team-x"
	if edit != nil {
		edit(&m)
	}
	if _, err := f.s.InsertMessage(context.Background(), m); err != nil {
		f.t.Fatal(err)
	}
	return m
}

// open posts the case's message an hour ago in a new topic.
func (f *unansweredFixture) open(name, body string, edit func(*Message)) Message {
	f.t.Helper()
	m := f.post(uuid4(), body, time.Hour, edit)
	f.ids[m.MsgID] = name
	return m
}

// find is the sorted case names q finds as viewer, a member of #team-x.
func (f *unansweredFixture) find(q, viewer string, scan bool) string {
	f.t.Helper()
	x := sq(f.t, q, f.now)
	x.Viewer, x.ViewerChannels, x.Archived, x.ScanOnly, x.Limit = viewer, []string{"team-x"}, x.Q.Archive, scan, 100
	rows, err := f.s.(Searcher).SearchMessages(context.Background(), f.tenant, x)
	if err != nil {
		f.t.Fatalf("%s: %v", q, err)
	}
	var out []string
	for _, r := range rows {
		if n := f.ids[r.MsgID]; n != "" {
			out = append(out, n)
		}
	}
	sort.Strings(out)
	return strings.Join(out, " ")
}

func dmTo(from, to string) func(*Message) {
	return func(m *Message) { m.Channel, m.FromID, m.ToID = "", from, to }
}

func newUnansweredFixture(t *testing.T, s Store) *unansweredFixture {
	f := &unansweredFixture{t: t, s: s, tenant: newTenant(t, s), now: time.Now().UTC().Truncate(time.Microsecond), ids: map[string]string{}}
	mine := func(m *Message) { m.FromID, m.ToID = "HUM-1", "CLE-07" }
	toAgent := func(m *Message) { m.ToID = "GRK-03" }
	// to HUM-1, and open
	f.open("dm", pollBody, dmTo("CLE-07", "HUM-1"))
	f.open("channel", pollBody, nil)
	f.open("direct", pollBody, func(m *Message) { m.ToID = "HUM-1" })
	f.open("mention", "@HUM-1 "+pollBody, toAgent)
	f.open("mentionbox", "ask @HUM-1@box-wui, "+pollBody, toAgent)
	f.post(f.open("otherreply", pollBody, nil).TaskID, "I say A", time.Minute, func(m *Message) { m.FromID = "HUM-2" })
	f.post(f.open("earlier", pollBody, nil).TaskID, "before the poll", 2*time.Hour, mine)
	f.post(f.open("goneReply", pollBody, nil).TaskID, "expired reply", time.Minute, func(m *Message) {
		mine(m)
		m.ExpiresAt = f.now.Add(-time.Second)
	})
	ends := func(at time.Time, layout string) string {
		return strings.Replace(pollBody, "q: A or B?", "q: A or B?\n(A) a\nEnds: "+at.UTC().Format(layout), 1)
	}
	f.open("endslater", ends(f.now.Add(time.Hour), "2006-01-02T15:04Z"), nil)
	f.open("endsodd", strings.Replace(pollBody, "q: A or B?", "ends: 9999-99-99 99:99Z", 1), nil)
	f.open("plain", "no form, "+plainBody, dmTo("CLE-07", "HUM-1"))
	// ended (SPL-9830)
	f.open("ended", ends(f.now.Add(-time.Minute), "2006-01-02T15:04Z"), nil)
	f.open("endednow", ends(f.now, "2006-01-02 15:04:05Z"), nil)
	// answered, or not to HUM-1
	a := f.open("answered", pollBody, nil)
	f.post(a.TaskID, "Poll: "+a.MsgID+"\nAnswer: A", time.Minute, mine)
	f.post(f.open("replied", pollBody, dmTo("CLE-07", "HUM-1")).TaskID, "later", time.Minute, dmTo("HUM-1", "CLE-07"))
	f.open("own", pollBody, mine)
	f.open("toagent", pollBody, toAgent)
	f.open("mention10", "@HUM-10 "+pollBody, toAgent)
	f.open("mentionword", "@HUM-1st "+pollBody, toAgent)
	f.open("expired", pollBody, func(m *Message) { m.ExpiresAt = f.now.Add(-time.Second) })
	// behind the read door
	f.open("foreigndm", "@HUM-1 "+pollBody, dmTo("CLE-07", "HUM-2"))
	f.open("foreignchannel", "@HUM-1 "+pollBody, func(m *Message) { m.Channel = "team-y" })
	arch := f.open("archived", pollBody, nil)
	if _, err := s.SetArchived(context.Background(), f.tenant, arch.MsgID, "HUM-2", f.now.Add(-time.Minute), true); err != nil {
		t.Fatal(err)
	}
	return f
}

// TestSearchUnansweredPolls is spec 209 row A4 (SPL-8762) on memory and, with
// SPOOL_TEST_PG_DSN, Postgres, on the index path and the ScanOnly path:
// has:poll is:unanswered is the polls to the reader (a DM, an @mention, a
// channel poll) with no later post of theirs in the topic. RED CONTROLS: the
// end-time check removed, and "ended", "endednow" come back (SPL-9830); the
// later-post check removed, and "answered", "replied" come back; the door
// removed (no viewer in it), and "foreigndm", "foreignchannel" leak.
func TestSearchUnansweredPolls(t *testing.T) {
	const open = "channel direct dm earlier endslater endsodd goneReply mention mentionbox otherreply"
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newUnansweredFixture(t, s)
			other := newUnansweredFixture(t, s) // CONTROL: another workspace, the same people
			for id, n := range other.ids {
				f.ids[id] = "LEAK-" + n
			}
			for _, scan := range []bool{false, true} {
				for _, c := range []struct{ q, viewer, want string }{
					{"has:poll is:unanswered", "HUM-1", open},
					{"is:unanswered", "HUM-1", "channel direct dm earlier endslater endsodd goneReply mention mentionbox otherreply plain"},
					{"has:poll is:unanswered pick", "HUM-1", open},
					{"has:poll is:unanswered nosuchword", "HUM-1", ""},
					{"in:dm has:poll is:unanswered", "HUM-1", "dm"},
					{"has:poll -is:unanswered", "HUM-1", "answered ended endednow mention10 mentionword own replied toagent"},
					{"has:poll", "HUM-1", "answered channel direct dm earlier ended endednow endslater endsodd goneReply mention mention10 mentionbox mentionword otherreply own replied toagent"},
					{"has:poll is:unanswered OR is:reject", "HUM-1", open},
					{"in:archive has:poll is:unanswered", "HUM-1", "archived"},
					{"has:poll is:unanswered", "HUM-2", "answered channel earlier endslater endsodd foreigndm goneReply"},
					{"has:poll is:unanswered", "HUM-10", "answered channel earlier endslater endsodd goneReply mention10 otherreply"},
					// no reader (the door off): nobody the poll waits for
					{"is:unanswered", "", ""},
					{"has:poll is:unanswered", "", ""},
				} {
					if got := f.find(c.q, c.viewer, scan); got != c.want {
						t.Errorf("scan=%v %s as %q:\n got %s\nwant %s", scan, c.q, c.viewer, got, c.want)
					}
				}
			}
			// a post of the reader takes the poll off the list
			for id, n := range f.ids {
				if n == "dm" {
					f.reply(id)
				}
			}
			if got, want := f.find("has:poll is:unanswered", "HUM-1", false), strings.Replace(open, " dm", "", 1); got != want {
				t.Errorf("after a reply:\n got %s\nwant %s", got, want)
			}
		})
	}
}

// reply posts as HUM-1 in the topic of the case message id, now.
func (f *unansweredFixture) reply(id string) {
	f.t.Helper()
	x := sq(f.t, "has:poll", f.now)
	rows, err := f.s.(Searcher).SearchMessages(context.Background(), f.tenant, x)
	if err != nil {
		f.t.Fatal(err)
	}
	i := slices.IndexFunc(rows, func(r SearchMsgRow) bool { return r.MsgID == id })
	if i < 0 {
		f.t.Fatalf("no message %s", id)
	}
	f.post(rows[i].TaskID, "A", 0, dmTo("HUM-1", "CLE-07"))
}

// TestSearchUnansweredPollsPlan: the search's own statement reads the polls
// from the partial index messages_with_polls (rdb 0420), and the later post
// from an index on the topic. RED CONTROL: without pollScope the planner
// cannot take the partial index, as the second half shows.
func TestSearchUnansweredPollsPlan(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	for i := 0; i < 60; i++ {
		hasPollInsert(t, pg, tenant, map[bool]string{true: pollBody, false: plainBody}[i%30 == 0])
	}
	plan := func(strip string) (out string) {
		q := sq(t, "has:poll is:unanswered", time.Now().UTC())
		q.Viewer, q.Limit = "HUM-1", 30
		sql, args := searchMessagesSQL(tenant, q, false, nil)
		if strip != "" && strings.Count(sql, strip) != 1 {
			t.Fatalf("the statement has no single %q:\n%s", strip, sql)
		}
		sql = strings.Replace(sql, strip, "", 1)
		if err := trControl(t, pg, tenant, `ANALYZE messages`, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `SELECT set_config(s, 'off', true) FROM unnest(ARRAY['enable_seqscan', 'enable_bitmapscan']) s`); err != nil { // a small test table
				return err
			}
			rows, err := tx.Query(ctx, "EXPLAIN (COSTS OFF) "+sql, args...)
			if err != nil {
				return err
			}
			lines, err := pgx.CollectRows(rows, pgx.RowTo[string])
			out = strings.Join(lines, "\n")
			return err
		}); err != nil {
			t.Fatal(err)
		}
		return out
	}
	const scan = "using messages_with_polls on messages m"
	got := plan("")
	if !strings.Contains(got, scan) || strings.Contains(got, "Seq Scan") || !strings.Contains(got, "on messages r") {
		t.Errorf("want %q and an index probe of r:\n%s", scan, got)
	}
	if got := plan(" AND m.has_poll"); strings.Contains(got, scan) {
		t.Errorf("control: the partial index without the bare has_poll:\n%s", got)
	}
}
