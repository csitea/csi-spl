package hub

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// laneFlaky is an operator workspace op and one other, w1, which holds topic.
// Its read named broken fails with fail from its call number at, fails times;
// a list that fails hands back half its rows, as the Postgres store may.
type laneFlaky struct {
	*store.Memory
	topic, broken string
	fail          error
	at, fails     int
	calls         map[string]int
}

func (l *laneFlaky) hit(read string) error {
	l.calls[read]++
	if n := l.calls[read]; read == l.broken && n >= l.at && n < l.at+l.fails {
		return l.fail
	}
	return nil
}

func (l *laneFlaky) OperatorTenant(context.Context) (string, error) { return "op", nil }

func (l *laneFlaky) ListWorkspaces(context.Context) ([]store.Workspace, error) {
	if err := l.hit("workspaces"); err != nil {
		return []store.Workspace{{ID: "op"}}, err
	}
	return []store.Workspace{{ID: "op"}, {ID: "w1"}}, nil
}

func (l *laneFlaky) TopicsByPrefix(_ context.Context, tenant, _ string, _ int) ([]string, error) {
	if err := l.hit("prefix"); err != nil || tenant != "w1" {
		return nil, err
	}
	return []string{l.topic}, nil
}

func (l *laneFlaky) ListFleetLanes(context.Context, string, string, time.Time) ([]store.FleetLane, error) {
	ls := []store.FleetLane{}
	for _, id := range []string{"c-004", "c-005"} {
		ls = append(ls, store.FleetLane{AgentID: id, AgentBox: "b1", State: store.LaneLive, Topic: l.topic, IssueKey: "SPL-7"})
	}
	if err := l.hit("lanes"); err != nil {
		return ls[:1], err
	}
	return ls, nil
}

func (l *laneFlaky) ListFleetAsks(context.Context, string, string, string, bool, time.Time) ([]store.FleetAsk, error) {
	return []store.FleetAsk{{AskID: "a1", State: "declined", Discussion: l.topic}}, l.hit("asks")
}

func (l *laneFlaky) AnyTopicPaused(_ context.Context, tenant string, _ ...string) (store.TopicPause, bool, error) {
	err := l.hit("pause")
	return store.TopicPause{PausedBy: "HUM-1", PausedAt: time.Unix(1, 0)}, err == nil && tenant == "w1", err
}

func (l *laneFlaky) IssueLastNumber(_ context.Context, tenant string) (int, error) {
	return map[string]int{"w1": 9}[tenant], l.hit("numbers")
}

func (l *laneFlaky) GetIssueAnyState(context.Context, string, int) (store.Issue, error) {
	at := time.Unix(1, 0)
	return store.Issue{Status: "done", Archived: true, ArchivedAt: &at}, l.hit("issue")
}

// SPL-10388: the lane reads the box asks for answered 500 when one database
// connection broke under them. Each is read once more then, whole, so a list
// has every row once. RED before the fix: every "breaks" case answers 500.
func TestBoxLaneReadsRetryBrokenConn(t *testing.T) {
	broke := fmt.Errorf("fleet read: %w", io.ErrUnexpectedEOF)
	sqlErr := &pgconn.PgError{Code: "42P01", Message: "relation does not exist"}
	live := context.Background()
	ended, cancel := context.WithCancel(live)
	cancel()
	topic, now := uid.New(), time.Now()
	topic = topic[:14] + "5" + topic[15:] // version 5: a full id is looked up too (laneTopic)
	type ask func(*Server, context.Context) (bool, *issueErr)
	rows := func(op, lane string) ask {
		return func(s *Server, ctx context.Context) (bool, *issueErr) {
			out, ae := s.boxLane(ctx, &session{tenant: "op"}, wire.Frame{Fleet: "main", LaneOp: op, Lane: json.RawMessage(lane)})
			return len(out.Lanes) == 2 && out.Lanes[0].AgentID == "c-004" && out.Lanes[1].AgentID == "c-005", ae
		}
	}
	put := func(tenant, sent string) ask {
		return func(s *Server, ctx context.Context) (bool, *issueErr) {
			got, ae := s.laneTopicPut(ctx, tenant, store.FleetLane{Fleet: "main", AgentID: "c-005", AgentBox: "b1", Topic: sent})
			return got == topic, ae
		}
	}
	list, paused, issues := rows("list", `{}`), rows("paused", `{}`), rows("archived_issues", `{"agent_box":"b1"}`)
	short, full, kept := put("op", topic[:8]), put("op", topic), put("w2", topic)
	gate := func(s *Server, ctx context.Context) (bool, *issueErr) {
		ae := s.askPauseTopicGate(ctx, &session{tenant: "op"}, "main", "a1")
		return ae == nil, ae
	}
	for _, c := range []struct {
		name, read string
		ask        ask
		ctx        context.Context
		fail       error
		at, fails  int
		ok         bool
		wantCalls  int // of the broken read
	}{
		{"list: the first read breaks", "lanes", list, live, broke, 1, 1, true, 2},
		{"paused: the lane list breaks", "lanes", paused, live, broke, 1, 1, true, 2},
		{"archived_issues: the lane list breaks", "lanes", issues, live, broke, 1, 1, true, 2},
		{"archived_issues: the workspace list breaks", "workspaces", issues, live, broke, 1, 1, true, 2},
		{"archived_issues: breaks after op was read", "numbers", issues, live, broke, 2, 1, true, 4},
		{"archived_issues: the issue breaks", "issue", issues, live, broke, 1, 1, true, 2},
		{"short id: the own prefix breaks", "prefix", short, live, broke, 1, 1, true, 3},
		{"short id: breaks at w1", "prefix", short, live, broke, 2, 1, true, 4},
		{"short id: the workspace list breaks", "workspaces", short, live, broke, 1, 1, true, 2},
		{"full id elsewhere: the workspace list breaks", "workspaces", full, live, broke, 1, 1, true, 2},
		{"full id elsewhere: breaks at w1", "prefix", full, live, broke, 1, 1, true, 2},
		{"put: the kept topic's lane list breaks", "lanes", kept, live, broke, 1, 1, true, 2},
		{"ask pause: the ask list breaks", "asks", gate, live, broke, 1, 1, true, 2},
		{"ask pause: the pause breaks at w1", "pause", gate, live, broke, 2, 1, true, 4},
		{"ask pause: the workspace list breaks", "workspaces", gate, live, broke, 1, 1, true, 2},
		{"list: both tries fail", "lanes", list, live, broke, 1, 2, false, 2},
		{"short id: both tries fail, never four", "prefix", short, live, broke, 1, 9, false, 2},
		{"CONTROL: a SQL error", "lanes", list, live, sqlErr, 1, 1, false, 1},
		{"CONTROL: the context ended", "lanes", list, ended, broke, 1, 1, false, 1},
	} {
		st := &laneFlaky{Memory: store.NewMemory(), topic: topic, broken: c.read, fail: c.fail, at: c.at, fails: c.fails, calls: map[string]int{}}
		s := &Server{o: Options{Store: st, Log: zerolog.Nop(), Now: func() time.Time { return now }}}
		good, ae := c.ask(s, c.ctx)
		failed := ae != nil && ae.status == 500
		if (good && ae == nil) != c.ok || failed == c.ok || st.calls[c.read] != c.wantCalls {
			t.Errorf("%s: good=%v err %v after %d reads, want ok=%v after %d", c.name, good, ae, st.calls[c.read], c.ok, c.wantCalls)
		}
	}
}
