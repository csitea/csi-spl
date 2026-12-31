package hub

import (
	"context"
	"fmt"
	"io"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// pauseFlaky is a store whose pause read fails with fail for its first
// fails calls, then answers pause; calls counts them.
type pauseFlaky struct {
	*store.Memory
	pause        store.TopicPause
	fail         error
	fails, calls int
}

func (p *pauseFlaky) AnyTopicPaused(context.Context, string, ...string) (store.TopicPause, bool, error) {
	p.calls++
	if p.calls <= p.fails {
		return store.TopicPause{}, false, p.fail
	}
	return p.pause, true, nil
}

// SPL-9388: prd 2026-12-24 01:33:32Z, `fleet topic pause read` failed with
// `unexpected EOF` while the database dropped connections, and the box got
// 500 `lane map unavailable`. A connection that broke during this pure read
// is read once more; a SQL error, an ended context and a second break are
// not. RED on the code before the fix: the hiccup answers 500 after 1 read.
func TestLaneTopicPauseReadRetriesBrokenConn(t *testing.T) {
	topic, now := uid.New(), time.Now().UTC()
	broke := fmt.Errorf("fleet read: %w", io.ErrUnexpectedEOF)
	sqlErr := &pgconn.PgError{Code: "42P01", Message: "relation does not exist"}
	ended, cancel := context.WithCancel(context.Background())
	cancel()
	for _, c := range []struct {
		name       string
		ctx        context.Context
		fail       error
		fails      int
		wantPaused bool
		wantCalls  int
	}{
		{"one hiccup", context.Background(), broke, 1, true, 2},
		{"both tries fail", context.Background(), broke, 2, false, 2},
		{"CONTROL: a SQL error", context.Background(), sqlErr, 1, false, 1},
		{"CONTROL: the context ended", ended, broke, 1, false, 1},
	} {
		pause := store.TopicPause{TenantID: "t1", TaskID: topic, PausedBy: "HUM-1", PausedAt: now, Reason: "hold"}
		st := &pauseFlaky{Memory: store.NewMemory(), pause: pause, fail: c.fail, fails: c.fails}
		s := &Server{o: Options{Store: st, Log: zerolog.Nop()}}
		got, ae := s.laneTopicPausedState(c.ctx, &laneScope{s: s, tenant: "t1", fleet: "main"}, topic)
		paused := ae == nil && got.TopicPausedBy == "HUM-1"
		failed := ae != nil && ae.status == 500
		if paused != c.wantPaused || failed == c.wantPaused || st.calls != c.wantCalls {
			t.Errorf("%s: state %+v err %v after %d reads, want paused=%v after %d", c.name, got, ae, st.calls, c.wantPaused, c.wantCalls)
		}
	}
}
