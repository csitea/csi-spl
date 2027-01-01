package hub

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"slices"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// archFlaky holds one topic, archived in w1 and known in op, w1 and w2. Its
// read named broken fails with fail from its call number at, fails times.
type archFlaky struct {
	*store.Memory
	topic, broken string
	fail          error
	at, fails     int
	calls         map[string]int
}

func (a *archFlaky) hit(read string) error {
	a.calls[read]++
	if n := a.calls[read]; read == a.broken && n >= a.at && n < a.at+a.fails {
		return a.fail
	}
	return nil
}

func (a *archFlaky) OperatorTenant(context.Context) (string, error) { return "op", a.hit("operator") }

func (a *archFlaky) ListWorkspaces(context.Context) ([]store.Workspace, error) {
	return []store.Workspace{{ID: "op"}, {ID: "w1"}, {ID: "w2"}}, a.hit("workspaces")
}

func (a *archFlaky) TopicArchived(_ context.Context, tenant, _, _ string) (at time.Time, by string, err error) {
	if tenant == "w1" {
		at = time.Unix(1, 0)
	}
	return at, "HUM-1", a.hit("stamp")
}

func (a *archFlaky) TopicChannel(context.Context, string, string) (string, error) {
	return store.ChannelLobby, a.hit("channel")
}

func (a *archFlaky) DiscussionStates(context.Context, string, []string) (map[string]store.DiscussionState, error) {
	return map[string]store.DiscussionState{a.topic: {State: store.DiscussionLive}}, a.hit("states")
}

func (a *archFlaky) ListFleetLanes(context.Context, string, string, time.Time) ([]store.FleetLane, error) {
	return []store.FleetLane{{AgentID: "c-004", State: store.LaneLive, Topic: a.topic}}, nil
}

// SPL-10386: prd 2027-01-01 20:48:12Z, `fleet topic workspaces read` failed
// with `unexpected EOF` while the database dropped connections. Every read of
// the archived answer is read once more then, the workspace list included,
// which the scope keeps for the frame. RED before the fix: the broken cases 500.
func TestLaneArchivedRetriesBrokenConn(t *testing.T) {
	broke := fmt.Errorf("fleet read: %w", io.ErrUnexpectedEOF)
	sqlErr := &pgconn.PgError{Code: "42P01", Message: "relation does not exist"}
	live := context.Background()
	ended, cancel := context.WithCancel(live)
	cancel()
	for _, c := range []struct {
		name, read string
		ctx        context.Context
		fail       error
		at, fails  int
		rows, ok   bool
		wantCalls  int // of the broken read
	}{
		{"workspaces: the first read breaks", "channel", live, broke, 1, 1, false, true, 2},
		{"workspaces: breaks after w1 was read", "states", live, broke, 2, 1, false, true, 4},
		{"stamp: breaks at w1", "stamp", live, broke, 2, 1, false, true, 4},
		{"stamp: the kept workspace list breaks", "workspaces", live, broke, 1, 1, false, true, 2},
		{"rows: the stamp breaks", "stamp", live, broke, 1, 1, true, true, 3},
		{"workspaces: both tries fail", "channel", live, broke, 1, 2, false, false, 2},
		{"CONTROL: a SQL error", "channel", live, sqlErr, 1, 1, false, false, 1},
		{"CONTROL: the context ended", "channel", ended, broke, 1, 1, false, false, 1},
	} {
		st := &archFlaky{Memory: store.NewMemory(), topic: uid.New(), broken: c.read, fail: c.fail, at: c.at, fails: c.fails, calls: map[string]int{}}
		s := &Server{o: Options{Store: st, Log: zerolog.Nop()}}
		f := wire.Frame{Fleet: "main"}
		if !c.rows {
			f.Lane = json.RawMessage(`{"topic":"` + st.topic + `"}`)
		}
		got, ae := s.laneArchived(c.ctx, &session{tenant: "op"}, f, time.Now())
		good := got.TopicArchivedAt != "" && slices.Equal(got.TopicWorkspaces, []string{"op", "w1", "w2"})
		if c.rows {
			good = len(got.Lanes) == 1 && got.Lanes[0].TopicArchivedAt != ""
		}
		failed := ae != nil && ae.status == 500
		if good != c.ok || failed == c.ok || st.calls[c.read] != c.wantCalls {
			t.Errorf("%s: answer %+v err %v after %d reads, want ok=%v after %d", c.name, got, ae, st.calls[c.read], c.ok, c.wantCalls)
		}
	}
}
