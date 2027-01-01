package hub_test

import (
	"net/http"
	"reflect"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The lobby row's count, kinds and participants are those of the lines its
// page gives the same reader. RED CONTROL: take out lobbyRow.
func TestLobbyRowFollowsTopicPage(t *testing.T) {
	r := newViewRig(t)
	r.line(t, lobby, store.ChannelLobby, "CLE-02@box-sh", "ALL-0@box-wui", "bilby one", 1)
	r.line(t, lobby, store.ChannelLobby, "CLE-01@box-own", "ALL-0@box-wui", "bilby two", 2)
	for hum, seats := range map[string][]string{r.admin: {"ALL-0@box-wui", "CLE-02@box-sh"}, r.owner: {"ALL-0@box-wui", "CLE-01@box-own", "CLE-02@box-sh"}} {
		var page struct{ Messages []any }
		r.decode(t, "/v1/view/topics/"+lobby, hum, &page)
		for _, q := range []string{"", "channel=lobby", "channel=lobby&sort=priority"} {
			rows, _ := r.topics(t, q, hum)
			row := rows[lobby]
			if n := len(page.Messages); n != len(seats)-1 || row.Count != n || row.Kinds["note"] != n || !reflect.DeepEqual(row.Participants, seats) {
				t.Errorf("topics?%s as %s: the lobby row %+v, its page has %d lines, want seats %v", q, hum, row, n, seats)
			}
		}
	}
	// no line left: the row stays, empty
	r2 := newViewRig(t)
	r2.line(t, lobby, store.ChannelLobby, "CLE-01@box-own", "ALL-0@box-wui", "bilby", 1)
	rows, _ := r2.topics(t, "channel=lobby", r2.admin)
	if row, ok := rows[lobby]; !ok || row.Count != 0 || len(row.Participants) != 0 {
		t.Errorf("a lobby with no line for the reader: %+v (%v), want an empty row", row, ok)
	}
}

// A pointer of the direct message view leads to a topic page that opens for
// the same reader. RED CONTROL: take out pointersThatOpen.
func TestDMPointersLeadToOpenTopics(t *testing.T) {
	r := newViewRig(t)
	r.channel(t, "side")
	a := uuidV4()
	for _, hum := range []string{r.admin, r.owner} {
		for i, task := range []string{a, r.shTask, lobby} {
			ch := "ops"
			if task == lobby {
				ch = store.ChannelLobby
			}
			r.line(t, task, ch, hum+"@box-wui", "CLE-02@box-sh", "numbat please look", i+1)
		}
	}
	r.line(t, a, "side", "CLE-01@box-own", "ALL-0@box-wui", "numbat side line", 9)
	r.line(t, lobby, store.ChannelLobby, "CLE-01@box-own", "ALL-0@box-wui", "bilby", 10)
	for hum, want := range map[string]map[string]bool{r.admin: {r.shTask: true, lobby: true}, r.owner: {a: true, r.shTask: true, lobby: true}} {
		var v struct {
			Pointers []struct {
				Env struct {
					Msg struct {
						Task string `json:"task_id"`
					}
				}
			}
		}
		r.decode(t, "/v1/view/topics?dm=true&peer=CLE-02", hum, &v)
		got := map[string]bool{}
		for _, p := range v.Pointers {
			task := p.Env.Msg.Task
			got[task] = true
			if code, _ := r.get(t, "/v1/view/topics/"+task, hum); code != http.StatusOK {
				t.Errorf("a pointer of %s leads to %s: %d", hum, task, code)
			}
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("pointers of %s: %v, want %v", hum, got, want)
		}
	}
}

// Round trips (Postgres over TCP): a reader no lock applies to pays what he
// paid; one under a lock at most two more (the page's boxes, and this row's
// or these pointers' own).
func TestLobbyRowAndPointersRoundTrips(t *testing.T) {
	p := proxiedPG(t)
	r := newViewRig(t)
	r.line(t, lobby, store.ChannelLobby, "CLE-02@box-sh", "ALL-0@box-wui", "bilby", 1)
	for _, hum := range []string{r.admin, r.owner} {
		r.line(t, r.shTask, "ops", hum+"@box-wui", "CLE-02@box-sh", "numbat", 2)
	}
	for q, want := range map[string]int64{"channel=lobby": 1, "dm=true&peer=CLE-02": 3} {
		cost := func(hum string) int64 {
			r.topics(t, q, hum) // warm the statement cache
			return rtSample(p, 5, func() { r.get(t, "/v1/view/topics?"+q, hum) })[0]
		}
		if own, adm := cost(r.owner), cost(r.admin); own != want || adm > want+2 {
			t.Errorf("topics?%s: %d and %d round trips, want %d and at most 2 more", q, own, adm, want)
		}
	}
}
