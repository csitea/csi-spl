package hub

import (
	"context"
	"encoding/json"
	"slices"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// seatedStore answers the seat times a case names; nothing else is read.
type seatedStore struct {
	store.Store
	boxes []store.ViewBox
}

func (s seatedStore) ViewBoxes(context.Context, string) ([]store.ViewBox, error) { return s.boxes, nil }

// SPL-10045: which (id, box) splitReused judges a new holder's (spec 187
// section 14.1 step 2). Every seat below was taken at t0.
func TestSplitReused(t *testing.T) {
	t0 := time.Date(2026, 12, 29, 21, 0, 0, 0, time.UTC)
	env := func(from, fromBox, to, toBox string, ago time.Duration) []byte {
		m, err := json.Marshal(msg.Message{V: 1, MsgID: uid.New(), TaskID: uid.New(), TS: t0.Add(-ago).Format(time.RFC3339),
			From: from, To: to, Kind: "note", Body: "x", Files: []msg.Attachment{}})
		if err != nil {
			t.Fatal(err)
		}
		raw, err := json.Marshal(wire.Envelope{FromBox: fromBox, ToBox: toBox, Msg: m, Sig: "x"})
		if err != nil {
			t.Fatal(err)
		}
		return raw
	}
	post := func(id, box string, ago time.Duration) []byte { return env(id, box, "HUM-1", WUIBox, ago) }
	seats := func(ids ...string) map[string]time.Time {
		out := map[string]time.Time{}
		for _, id := range ids {
			out[id] = t0
		}
		return out
	}
	s := &Server{o: Options{Log: zerolog.Nop(), Store: seatedStore{boxes: []store.ViewBox{
		{BoxID: "box-a", SeatedAt: seats("c-901", "c-001")}, {BoxID: "box-b"}}}}}
	for _, c := range []struct {
		name   string
		envs   [][]byte
		reused bool // c.envs' newest agent
	}{
		{"last own post 24 h before the seat", [][]byte{post("c-901", "box-a", 24*time.Hour)}, true},
		{"last own post a second under 24 h", [][]byte{post("c-901", "box-a", 24*time.Hour-time.Second)}, false},
		{"posted before and after the seat", [][]byte{post("c-901", "box-a", 71*time.Hour), post("c-901", "box-a", -time.Hour)}, false},
		{"a message to the new holder is not its post", [][]byte{post("c-901", "box-a", 71*time.Hour),
			env("HUM-1", WUIBox, "c-901", "box-a", -time.Hour)}, true},
		{"only addressed, no own post", [][]byte{env("HUM-1", WUIBox, "c-901", "box-a", 71*time.Hour)}, false},
		{"the same id on a box with no seat time", [][]byte{post("c-901", "box-b", 71*time.Hour)}, false},
		{"a role id is a seat, not a holder", [][]byte{post("c-001", "box-a", 71*time.Hour)}, false},
	} {
		agents := topicAgents(c.envs)
		if len(agents) != 1 {
			t.Fatalf("%s: agents %v, want one", c.name, agents)
		}
		same, reused := s.splitReused(context.Background(), store.TopicLoop{}, agents, c.envs)
		if got := slices.Contains(reused, agents[0]); got != c.reused || len(same)+len(reused) != 1 {
			t.Errorf("%s: same %v, reused %v, want reused %t", c.name, same, reused, c.reused)
		}
	}
}
