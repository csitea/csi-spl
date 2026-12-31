package mail

import (
	"bufio"
	"context"
	"errors"
	"net"
	"testing"
	"time"
)

// scriptedRelay answers like a relay up to step, says reply there ("" =
// nothing, "hold" = nothing until the client gives up) and hangs up.
func scriptedRelay(c net.Conn, step int, reply string) {
	defer c.Close()
	r := bufio.NewReader(c)
	for i, ok := range []string{"220 hi", "250 hi", "250 ok", "250 ok", "354 go", "250 queued", "221 bye"} {
		if i == step && reply == "hold" {
			_, _ = r.ReadByte()
		} else if i == step {
			_, _ = c.Write([]byte(reply))
		}
		if i == step {
			return
		}
		_, _ = c.Write([]byte(ok + "\r\n"))
		for line := ""; line == "" || i == stepData && line != ".\r\n"; {
			var err error
			if line, err = r.ReadString('\n'); err != nil {
				return
			}
		}
	}
}

const stepRcpt, stepData, stepEnd, stepQuit = 3, 4, 5, 6

// SPL-9389: a Send ends sent (nil), failed, or unknown (ErrOutcomeUnknown). On
// a net.Pipe a write to a relay that hung up always fails.
func TestSMTPSendOutcome(t *testing.T) {
	const limit, long = 500 * time.Millisecond, time.Minute
	for _, c := range []struct {
		name            string
		step            int
		reply, want     string
		timeout, caller time.Duration // SMTP.Timeout, the caller's own limit
	}{
		{"accepted", stepQuit, "221 bye\r\n", "sent", long, long},
		{"no answer to the text", stepEnd, "hold", "unknown", limit, long},
		{"no answer, the caller's context ends", stepEnd, "hold", "unknown", long, limit},
		{"hangs up instead of the answer", stepEnd, "", "unknown", long, long},
		{"text refused for now", stepEnd, "451 later\r\n", "failed", long, long},
		{"text refused", stepEnd, "554 no\r\n", "failed", long, long},
		{"hangs up while the text is written", stepData, "354 go\r\n", "failed", long, long},
		{"recipient refused", stepRcpt, "550 no\r\n", "failed", long, long},
		{"accepted, no answer to QUIT", stepQuit, "hold", "sent", limit, long},
	} {
		t.Run(c.name, func(t *testing.T) {
			client, relay := net.Pipe()
			go scriptedRelay(relay, c.step, c.reply)
			prev := dialSMTP
			t.Cleanup(func() { dialSMTP = prev })
			dialSMTP = func(context.Context, string, string) (net.Conn, error) { return client, nil }
			ctx, cancel := context.WithTimeout(context.Background(), c.caller)
			defer cancel()
			err := (&SMTP{Host: "127.0.0.1", From: "no-reply@example.com", TLSMode: TLSNone, Timeout: c.timeout}).Send(ctx, msg)
			got := map[bool]string{true: "sent", false: "failed"}[err == nil]
			if errors.Is(err, ErrOutcomeUnknown) {
				got = "unknown"
			}
			if got != c.want {
				t.Fatalf("got %s (%v), want %s", got, err, c.want)
			}
		})
	}
}
