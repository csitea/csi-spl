package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 003 OQ-13 (contracts/limits.md): a message gets its expiry when the hub
// receives it, from the channel's retention: 90 days in a channel, 7 in
// #alerts. The channel list shows the same two numbers.
func TestRetentionStampedPerChannel(t *testing.T) {
	const day = 24 * time.Hour
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor, o.LobbyTaskID = hub.ViewDoorOff, lobby
		o.RetentionChannels = 90 * day
	})
	tid, _ := e.tenant()
	w := dialWUI(t, e, tid, "HUM-1")
	want := map[string]time.Duration{"feedback": 90 * day, "alerts": 7 * day}
	for ch, keep := range want {
		w.send(map[string]any{"type": "send", "task_id": newTask(), "channel": ch, "body": "kept for a while"})
		id := w.read("ack").MsgID
		ctx := context.Background()
		m, err := e.st.GetEditable(ctx, tid, id, time.Now())
		if err != nil || m.Channel != ch {
			t.Fatalf("%s: stored in %q, %v", ch, m.Channel, err)
		}
		end := m.ReceivedAt.Add(keep)
		if _, err := e.st.GetEditable(ctx, tid, id, end.Add(-time.Second)); err != nil {
			t.Errorf("#%s: gone before %v: %v", ch, keep, err)
		}
		if _, err := e.st.GetEditable(ctx, tid, id, end); !errors.Is(err, store.ErrNotFound) {
			t.Errorf("#%s: still there after %v: %v", ch, keep, err)
		}
	}

	resp, err := e.client.Get(e.url(tid) + "/v1/view/channels")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var v struct {
		Channels []struct {
			Channel       string `json:"channel"`
			RetentionDays int    `json:"retention_days"`
		} `json:"channels"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&v); err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("channels: %d %v", resp.StatusCode, err)
	}
	seen := 0
	for _, c := range v.Channels {
		if keep, ok := want[c.Channel]; ok {
			seen++
			if c.RetentionDays != int(keep/day) {
				t.Errorf("#%s retention_days = %d, want %d", c.Channel, c.RetentionDays, int(keep/day))
			}
		}
	}
	if seen != len(want) {
		t.Errorf("channel list: saw %d of %d channels", seen, len(want))
	}
}
