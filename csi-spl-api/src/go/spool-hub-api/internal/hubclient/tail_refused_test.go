package hubclient

// SPL-7230: the refusals SPL-7217's outbox drop does not reach still leave an
// outbox copy; the tail must read them as refused. Two paths: a post queued
// while the hub was down and refused on the later flush, and a 4xx naming no
// msg_id.

import (
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// trShownAs is what the local tail makes of m: "absent", "stored" (listed,
// not marked refused) or its refusal token.
func trShownAs(t *testing.T, c *Client, m *msg.Message) string {
	t.Helper()
	st := spool.New(c.Cfg)
	got, err := st.Tail(m.TaskID)
	if err != nil {
		t.Fatal(err)
	}
	for _, g := range got {
		if g.MsgID != m.MsgID {
			continue
		}
		if why, ok := st.Refused()[m.MsgID]; ok {
			return why
		}
		return "stored"
	}
	return "absent"
}

func TestQueuedPostRefusedOnFlushShowsRefused(t *testing.T) {
	h := newFakeHub(t)
	c := hubClient(t, h)
	live := c.Cfg.HubURL
	c.Cfg.HubURL = deadURL(t)
	m := compose(t, c, "queued while the hub was down")
	if d, err := c.SendMessage(context.Background(), m, "box-b"); err != nil || d != wire.DeliveryPending {
		t.Fatalf("send with the hub down: %q %v, want pending", d, err)
	}
	c.Cfg.HubURL = live
	orRefuse(h, http.StatusConflict, "duplicate_to_human", false)
	sess, err := c.Dial(context.Background(), wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer sess.Close()
	if _, err := sess.Flush(context.Background()); err == nil {
		t.Fatal("flush: want the duplicate_to_human refusal")
	}
	if got := trShownAs(t, c, m); got != "duplicate_to_human" {
		t.Fatalf("a post refused on flush shows as %q in the tail, want duplicate_to_human", got)
	}
}

func TestAnonymousRefusalShowsRefused(t *testing.T) {
	h := newFakeHub(t)
	orRefuse(h, http.StatusForbidden, "dm_not_blocker", true)
	c := hubClient(t, h)
	m := compose(t, c, "refused, msg_id not named")
	if _, err := c.SendMessage(context.Background(), m, "box-b"); err == nil {
		t.Fatal("want the dm_not_blocker refusal")
	}
	if got := trShownAs(t, c, m); got != "dm_not_blocker" {
		t.Fatalf("an anonymous 4xx shows as %q in the tail, want dm_not_blocker", got)
	}
}
