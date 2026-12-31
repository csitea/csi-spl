package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"reflect"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// timersStore answers the store read of each hub timer with err.
type timersStore struct {
	*store.Memory
	err error
}

func (f timersStore) Sweep(context.Context, time.Time) (store.SweepResult, error) {
	return store.SweepResult{}, f.err
}
func (f timersStore) ClaimDueTopicLoops(context.Context, time.Time, int) ([]store.TopicLoop, error) {
	return nil, f.err
}
func (f timersStore) ClaimDueTasks(context.Context, time.Time, func(store.ScheduledTask) time.Time, int) ([]store.ScheduledTask, error) {
	return nil, f.err
}
func (f timersStore) RunningAgentRuns(context.Context, time.Time, int) ([]store.TaskRun, error) {
	return nil, f.err
}

// SPL-8721: a timer whose read fails because the hub's own context ended (a
// shutdown) logs one INFO line with stopped=true; on prd 2026-12-20 the
// retention sweep logged that stop at ERROR. The same error on a live hub,
// also context canceled or a statement's deadline, stays ERROR (sweep) or
// WARN (the three claims). A stopped hub whose read failed for another reason
// is INFO too: the tick is abandoned either way, the line keeps the error.
func TestTimersStoppedByShutdownLogInfo(t *testing.T) {
	ended, cancel := context.WithCancel(context.Background())
	cancel()
	live := context.Background()
	stop := "info stopped"
	all := func(sweep, claims string) map[string]string {
		return map[string]string{"retention sweep": sweep, "topic loop: timer claim": claims,
			"scheduled task: claim": claims, "scheduled task: agent timeouts": claims}
	}
	for _, c := range []struct {
		name string
		ctx  context.Context
		err  error
		want map[string]string
	}{
		{"shutdown", ended, context.Canceled, all(stop, stop)},
		{"shutdown, other failure", ended, errors.New("db down"), all(stop, stop)},
		{"CONTROL live canceled", live, context.Canceled, all("error", "warn")},
		{"CONTROL live deadline", live, context.DeadlineExceeded, all("error", "warn")},
		{"sweep worked", live, nil, map[string]string{}},
	} {
		var b bytes.Buffer
		s := &Server{o: Options{Store: timersStore{store.NewMemory(), c.err}, Log: zerolog.New(&b), Now: time.Now}}
		if ok := s.sweepRetention(c.ctx); ok != (c.err == nil) {
			t.Errorf("%s: sweepRetention = %v", c.name, ok)
		}
		s.TopicLoopTickOnce(c.ctx)
		s.ScheduledTaskTickOnce(c.ctx)
		if got := timerLevels(t, &b); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
}

// timerLevels maps each logged message to its level, "info stopped" for an
// INFO line with stopped=true; a message logged twice fails the test.
func timerLevels(t *testing.T, b *bytes.Buffer) map[string]string {
	got := map[string]string{}
	for dec := json.NewDecoder(b); dec.More(); {
		var l struct {
			Level, Message string
			Stopped        bool
		}
		if err := dec.Decode(&l); err != nil {
			t.Fatal(err)
		}
		if _, dup := got[l.Message]; dup {
			t.Fatalf("%s logged twice", l.Message)
		}
		got[l.Message] = l.Level + map[bool]string{true: " stopped"}[l.Stopped]
	}
	return got
}
