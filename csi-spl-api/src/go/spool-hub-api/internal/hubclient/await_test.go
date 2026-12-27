package hubclient

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-9765: a frame the read loop queued before the socket closed, or before
// the request's time ran out, is still judged; only an empty queue gives the
// closed or the timeout error. Each case is asked 200 times: the old single
// select picked one of its ready channels at random.
func TestAwaitTakesQueuedRepliesBeforeTheEnd(t *testing.T) {
	const id = "m-1"
	mine := func(f wire.Frame) bool { return f.MsgID == id }
	answer := wire.Frame{Type: wire.TAsk, MsgID: id, Fleet: "f"}
	refusal := wire.Frame{Type: wire.TError, MsgID: id, Error: "nope", Status: 403}
	foreign := wire.Frame{Type: wire.TAsk, MsgID: "m-2"}
	otherType := wire.Frame{Type: wire.TLane, MsgID: id}
	for _, end := range []struct{ name, err string }{
		{"socket closed", "socket closed"},
		{"context ended", "no " + wire.TAsk + " reply"},
	} {
		for _, tc := range []struct {
			name   string
			queued []wire.Frame
			want   string // "answer", "refusal" or "" = the end's own error
		}{
			{"the answer", []wire.Frame{answer}, "answer"},
			{"the refusal", []wire.Frame{refusal}, "refusal"},
			{"the answer behind others", []wire.Frame{foreign, otherType, answer}, "answer"},
			{"only others", []wire.Frame{foreign, otherType}, ""},
			{"nothing", nil, ""},
		} {
			t.Run(end.name+"/"+tc.name, func(t *testing.T) {
				bad := 0
				var last error
				for range 200 {
					s := &Session{replies: make(chan wire.Frame, 64), done: make(chan struct{})}
					for _, f := range tc.queued {
						s.replies <- f
					}
					ctx, cancel := context.WithCancel(context.Background())
					if end.name == "socket closed" {
						close(s.done)
					} else {
						cancel()
					}
					f, err := s.await(ctx, wire.TAsk, mine)
					cancel()
					var he *HubError
					var ok bool
					switch tc.want {
					case "answer":
						ok = err == nil && f.MsgID == id && f.Fleet == "f"
					case "refusal":
						ok = errors.As(err, &he) && he.Token == "nope" && he.Status == 403
					default:
						ok = errors.Is(err, ErrUnreachable) && strings.Contains(err.Error(), end.err) && len(s.replies) == 0
					}
					if !ok {
						bad++
						last = err
					}
				}
				if bad > 0 {
					t.Errorf("%d of 200 wrong, last error: %v", bad, last)
				}
			})
		}
	}
}
