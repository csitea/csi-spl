package hub_test

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// decode is a 200 of path as member hum, decoded.
func (r *viewRig) decode(t *testing.T, path, hum string, v any) {
	t.Helper()
	if code, body := r.get(t, path, hum); code != http.StatusOK || json.Unmarshal([]byte(body), v) != nil {
		t.Fatalf("%s as %s: %d %s", path, hum, code, body)
	}
}

type countRow struct {
	Channel, Subject string
	Task             string `json:"task_id"`
	Count, Unread    int
	Last             *string `json:"last_ts"`
	Participants     []string
	Kinds            map[string]int
	Cursor           string `json:"last_cursor"`
	Members          struct{ Posters int }
}

// stat is ch's row of the channel list as hum; query may carry read=.
func (r *viewRig) stat(t *testing.T, ch, query, hum string) countRow {
	t.Helper()
	var v struct{ Channels []countRow }
	r.decode(t, "/v1/view/channels?"+query, hum, &v)
	for _, c := range v.Channels {
		if c.Channel == ch {
			return c
		}
	}
	t.Fatalf("no channel %s for %s: %+v", ch, hum, v.Channels)
	return countRow{}
}

// topics is the topic list ?query as hum, by task, and the lines in all of
// the rows whose topic page opens for hum (the lobby's: those of its page).
func (r *viewRig) topics(t *testing.T, query, hum string) (map[string]countRow, int) {
	t.Helper()
	var v struct{ Topics []countRow }
	r.decode(t, "/v1/view/topics?"+query, hum, &v)
	out, n := map[string]countRow{}, 0
	for _, x := range v.Topics {
		out[x.Task] = x
		if x.Task == lobby {
			var page struct{ Messages []any }
			r.decode(t, "/v1/view/topics/"+lobby, hum, &page)
			n += len(page.Messages)
		} else if code, _ := r.get(t, "/v1/view/topics/"+x.Task, hum); code == http.StatusOK {
			n += x.Count
		}
	}
	return out, n
}

func (r *viewRig) channel(t *testing.T, id string) {
	t.Helper()
	ctx, now := context.Background(), time.Now()
	if err := r.e.st.CreateChannel(ctx, store.Channel{TenantID: r.tid, ChannelID: id, Name: id, CreatedBy: "hub", CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := r.e.st.AddChannelHumans(ctx, r.tid, id, []string{r.owner, r.admin}, "hub", now); err != nil {
		t.Fatal(err)
	}
}

// A channel's count and unread are those of its topic list for the same
// reader, with no read mark and with one older than the lines; a channel
// whose every topic is left out reads as empty.
// RED CONTROL: serve ViewChannelStatsIssues to every reader (viewChannelStats).
func TestChannelCountsFollowTopicList(t *testing.T) {
	r := newViewRig(t)
	r.channel(t, "side")
	old := base64.RawURLEncoding.EncodeToString([]byte(time.Now().Add(-time.Hour).UTC().Format(time.RFC3339Nano) + "|x"))
	a := uuidV4()
	r.line(t, a, "ops", "CLE-02@box-sh", "ALL-0@box-wui", "numbat opens", 1)
	r.line(t, a, "side", "CLE-01@box-own", "ALL-0@box-wui", "numbat side line", 2)
	r.line(t, r.shTask, "ops", "CLE-02@box-sh", "ALL-0@box-wui", "numbat again", 3)
	r.line(t, lobby, store.ChannelLobby, "CLE-01@box-own", "ALL-0@box-wui", "bilby one", 4)
	r.line(t, lobby, store.ChannelLobby, "CLE-02@box-sh", "ALL-0@box-wui", "bilby two", 5)
	want := map[string]map[string]int{r.admin: {"ops": 2, "side": 0, "lobby": 1}, r.owner: {"ops": 5, "side": 1, "lobby": 2}}
	for hum, chans := range want {
		for ch, n := range chans {
			if _, sum := r.topics(t, "channel="+ch, hum); sum != n {
				t.Errorf("%s as %s: the topic list has %d lines, want %d", ch, hum, sum, n)
			}
			for _, q := range []string{"", "read=" + ch + "~" + old} {
				c := r.stat(t, ch, q, hum)
				if c.Count != n || c.Unread != n || (c.Last == nil) != (n == 0) {
					t.Errorf("%s?%s as %s: count %d unread %d last %v, want %d as the topic list", ch, q, hum, c.Count, c.Unread, c.Last, n)
				}
			}
		}
	}
	// an archived topic is unread for nobody, and is not taken off twice
	if _, err := r.e.st.(store.TopicArchive).SetArchived(context.Background(), r.tid, r.ownMsg, r.owner, time.Now(), true); err != nil {
		t.Fatal(err)
	}
	if adm, own := r.stat(t, "ops", "", r.admin), r.stat(t, "ops", "", r.owner); adm.Unread != 2 || own.Unread != 4 {
		t.Errorf("with CLE-01's topic archived: unread %d and %d, want 2 and 4", adm.Unread, own.Unread)
	}
	// the channel read past its end, topic A's thread only up to an hour ago
	for hum, n := range map[string]int{r.admin: 0, r.owner: 1} {
		if err := r.e.st.(store.ReadMarks).SaveReadMarks(context.Background(), r.tid, hum, map[string]store.ReadMark{
			"ch:ops": {At: time.Now().Add(time.Hour), MsgID: "x"}, store.ThreadMarkKey(a): {At: time.Now().Add(-time.Hour), MsgID: "x"}}, time.Now()); err != nil {
			t.Fatal(err)
		}
		if c := r.stat(t, "ops", "", hum); c.Unread != n {
			t.Errorf("topic A's thread unread as %s: %d, want %d", hum, c.Unread, n)
		}
	}
}

// Round trips of the channel list (Postgres over TCP): one for a reader no
// lock applies to, one more under a lock, however many channels.
func TestChannelCountsRoundTrips(t *testing.T) {
	p := proxiedPG(t)
	r := newViewRig(t)
	for _, n := range []int{0, 12} {
		for i := range n {
			r.channel(t, "np"+strings.Repeat("x", i+1))
		}
		for hum, want := range map[string]int64{r.owner: 1, r.admin: 2} {
			r.stat(t, "ops", "", hum) // warm the statement cache
			if got := rtSample(p, 5, func() { r.stat(t, "ops", "", hum) })[0]; got != want {
				t.Errorf("%d more channels: %d round trips, want %d", n, got, want)
			}
		}
	}
}
