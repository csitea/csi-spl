package hubclient

// SPL-7217: a post the hub refuses leaves no outbox copy, so `spool tail`
// shows only what was sent. prd t1 dbc6f7c7, 2026-12-03: four dm_not_blocker
// refusals sat in .hub/rejected/ while the tail listed them as posted.

import (
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// orRefuse makes every send of h answer status/token; anon drops the msg_id.
func orRefuse(h *fakeHub, status int, token string, anon bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.refuse = &wire.Frame{Type: wire.TError, Error: token, Status: status, Detail: "nothing was sent"}
	h.refuseAnon = anon
}

// orTail is how many messages the local tail shows on m's task.
func orTail(t *testing.T, c *Client, m *msg.Message) int {
	t.Helper()
	got, err := spool.New(c.Cfg).Tail(m.TaskID)
	if err != nil {
		t.Fatal(err)
	}
	return len(got)
}

// A refused post leaves nothing in the tail, on the dial and the sidecar path,
// and its envelope still goes to rejected/ with its reason.
func TestRefusedPostLeavesNoOutboxCopy(t *testing.T) {
	for _, sidecar := range []bool{false, true} {
		h := newFakeHub(t)
		orRefuse(h, http.StatusForbidden, "dm_not_blocker", false)
		c := hubClient(t, h)
		if sidecar {
			defer sidecarUp(t, c)()
		}
		m := compose(t, c, "taken by me")
		if _, err := c.SendMessage(context.Background(), m, "box-b"); err == nil {
			t.Fatalf("sidecar=%v: want the dm_not_blocker refusal", sidecar)
		}
		if n := orTail(t, c, m); n != 0 {
			t.Fatalf("sidecar=%v: the tail shows %d copies of a refused post, want 0", sidecar, n)
		}
		if n := srRejected(t, c); n != 1 {
			t.Fatalf("sidecar=%v: rejected/ holds %d, want 1", sidecar, n)
		}
	}
}

// A channel post refused by the hub leaves no outbox copy either.
func TestRefusedChannelPostLeavesNoOutboxCopy(t *testing.T) {
	h := newFakeHub(t)
	orRefuse(h, http.StatusNotFound, "unknown_channel", false)
	c := hubClient(t, h)
	m := compose(t, c, "into a channel")
	if _, err := c.SendChannelTyped(context.Background(), m, "ops", ""); err == nil {
		t.Fatal("want the unknown_channel refusal")
	}
	if n := orTail(t, c, m); n != 0 {
		t.Fatalf("the tail shows %d copies of a refused channel post, want 0", n)
	}
}

// Kept: a refusal that names no msg_id (it may answer another request while
// this post was stored, SPL-5644), and a 5xx (pending, the flush retries).
func TestUnprovenRefusalKeepsOutboxCopy(t *testing.T) {
	cases := []struct {
		name   string
		status int
		anon   bool
	}{{"anonymous 4xx", http.StatusForbidden, true}, {"5xx", http.StatusInternalServerError, false}}
	for _, tc := range cases {
		h := newFakeHub(t)
		orRefuse(h, tc.status, "x", tc.anon)
		c := hubClient(t, h)
		m := compose(t, c, "maybe stored")
		c.SendMessage(context.Background(), m, "box-b") //nolint:errcheck
		if n := orTail(t, c, m); n != 1 {
			t.Fatalf("%s: the tail shows %d copies, want the outbox copy kept (1)", tc.name, n)
		}
	}
}
