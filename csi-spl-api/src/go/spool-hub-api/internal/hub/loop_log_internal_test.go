package hub

import (
	"bytes"
	"context"
	"errors"
	"testing"

	"github.com/rs/zerolog"
)

// SPL-8155: a "moved check" whose own context ended (the browser went away,
// the hub shuts down) is INFO with stopped=true, not ERROR: on prd
// 2026-12-17T08:57Z 74 such `context canceled` lines in one minute were ERROR. A
// failure on a live context stays ERROR, even when it says context canceled.
func TestErrOrStoppedFollowsTheCallersContext(t *testing.T) {
	var b bytes.Buffer
	log := zerolog.New(&b)
	ended, cancel := context.WithCancel(context.Background())
	cancel()
	for _, c := range []struct {
		ctx  context.Context
		want string
	}{
		{ended, `{"level":"info","stopped":true,"error":"context canceled","message":"moved check"}`},
		{context.Background(), `{"level":"error","error":"context canceled","message":"moved check"}`},
	} {
		b.Reset()
		errOrStopped(c.ctx, &log).Err(errors.New("context canceled")).Msg("moved check")
		if got := string(bytes.TrimSpace(b.Bytes())); got != c.want {
			t.Errorf("got %s, want %s", got, c.want)
		}
	}
}
