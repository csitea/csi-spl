package hub_test

import (
	"context"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 149 B7 (SPL-9962): Google's push channel, cases C22, C23 and C23b,
// against fakegcal; no test reaches Google.

// gcalPushEnv is a member synced once, their connection on a stored channel.
func gcalPushEnv(t *testing.T) (*gcalSyncEnv, string, store.GcalConnection) {
	t.Helper()
	se := gcalSyncEnvOf(t)
	hum := se.member(t)
	se.cycle(t)
	gs, ctx, now := se.st.(store.Gcal), context.Background(), se.clock.now()
	c, l, err := gs.ClaimGcalMember(ctx, se.tid, hum, now, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	exp := now.Add(7 * 24 * time.Hour)
	if err := gs.SetGcalWatch(ctx, l, store.GcalWatch{ChannelID: uid.New(), ResourceID: "res", Expiry: &exp}, now); err != nil {
		t.Fatal(err)
	}
	if err := gs.FinishGcalSync(ctx, l, store.GcalSyncDone{NextDue: c.DueAt}, now); err != nil {
		t.Fatal(err)
	}
	return se, hum, se.conn(t, hum)
}

func gcalPush(t *testing.T, se *gcalSyncEnv, id, token, state string) int {
	t.Helper()
	req, _ := http.NewRequest(http.MethodPost, se.url(se.tid)+hub.GcalPushPath, nil)
	req.Header.Set("X-Goog-Channel-ID", id)
	req.Header.Set("X-Goog-Channel-Token", token)
	req.Header.Set("X-Goog-Resource-State", state)
	resp, err := se.client.Do(req)
	if err != nil {
		t.Error(err)
		return 0
	}
	resp.Body.Close()
	return resp.StatusCode
}

// C22: a wrong token, an unknown or an expired channel is 403 and marks
// nothing due; "sync" is 200 and marks nothing. Twin: the right token marks
// the connection due, two pushes at once are one sync.
func TestGcalPushMarksDue(t *testing.T) {
	se, hum, c := gcalPushEnv(t)
	token := se.gc.Google.WatchToken(c.ID).Reveal()
	for _, tc := range []struct {
		name, id, token, state string
		want                   int
	}{
		{"wrong token", c.WatchChannelID, token + "x", "exists", 403},
		{"no token", c.WatchChannelID, "", "exists", 403},
		{"unknown channel", "3f1c2f0e-0000-4000-8000-000000000000", token, "exists", 403},
		{"no channel", "", token, "exists", 403},
		{"opened", c.WatchChannelID, token, "sync", 200},
	} {
		if got := gcalPush(t, se, tc.id, tc.token, tc.state); got != tc.want {
			t.Errorf("%s: %d, want %d", tc.name, got, tc.want)
		}
		if due := se.conn(t, hum).DueAt; !due.Equal(c.DueAt) || se.cycle(t) {
			t.Fatalf("%s: marked the connection due (%v, was %v)", tc.name, due, c.DueAt)
		}
	}
	var wg sync.WaitGroup
	for range 2 {
		wg.Go(func() {
			if got := gcalPush(t, se, c.WatchChannelID, token, "exists"); got != 200 {
				t.Errorf("right token: %d, want 200", got)
			}
		})
	}
	wg.Wait()
	if !se.cycle(t) || se.cycle(t) {
		t.Fatal("two pushes at once: want exactly one sync")
	}
	se.clock.add(8 * 24 * time.Hour)
	due := se.conn(t, hum).DueAt
	if got := gcalPush(t, se, c.WatchChannelID, token, "exists"); got != 403 || !se.conn(t, hum).DueAt.Equal(due) {
		t.Fatalf("expired channel: %d, want 403 and not due", got)
	}
}

// gcalWatchEnv is a member whose first cycle opened a push channel.
func gcalWatchEnv(t *testing.T) (*gcalSyncEnv, string, store.GcalConnection) {
	t.Helper()
	se := gcalSyncEnvOf(t)
	se.gc.PushURL = "https://api.example.com" + hub.GcalPushPath
	hum := se.member(t)
	se.cycle(t)
	c := se.conn(t, hum)
	if cal, token, _, _ := se.fake.Channel(c.WatchChannelID); cal != c.CalendarID || token != se.gc.Google.WatchToken(c.ID).Reveal() {
		t.Fatalf("channel %q watches %q, want %q with the connection's token", c.WatchChannelID, cal, c.CalendarID)
	}
	return se, hum, c
}

// C23: a channel ending in 12 h is replaced and the old one stopped; one
// with 25 h left stays. A refused channel leaves the sync alone and is
// tried again after an hour, not on every cycle.
func TestGcalWatchRenew(t *testing.T) {
	se, hum, c := gcalWatchEnv(t)
	se.clock.add(c.WatchExpiry.Sub(se.clock.now()) - 25*time.Hour)
	se.cycle(t)
	if got := se.conn(t, hum).WatchChannelID; got != c.WatchChannelID {
		t.Fatal("a channel with 25 h left was replaced")
	}
	se.clock.add(13 * time.Hour)
	se.cycle(t)
	n := se.conn(t, hum)
	_, _, _, old := se.fake.Channel(c.WatchChannelID)
	if _, _, _, ok := se.fake.Channel(n.WatchChannelID); !ok || old || n.WatchChannelID == c.WatchChannelID {
		t.Fatalf("channel %q -> %q (old one live: %v)", c.WatchChannelID, n.WatchChannelID, old)
	}
	se.clock.add(8 * 24 * time.Hour)
	push := se.gc.PushURL
	se.gc.PushURL = "http://api.example.com" // Google takes https only
	se.fake.ResetCalls()
	for range 3 {
		se.cycle(t)
		se.next()
	}
	if got := se.conn(t, hum); se.fake.Calls("events.watch") != 1 || got.WatchChannelID != "" || got.Status != store.GcalConnected {
		t.Fatalf("refused: %d watch calls, row %+v", se.fake.Calls("events.watch"), got)
	}
	se.gc.PushURL = push
	se.clock.add(time.Hour)
	se.cycle(t)
	if se.conn(t, hum).WatchChannelID == "" {
		t.Fatal("not tried again after an hour")
	}
}

// C23b: a disconnect stops the channel, with an expired access token too.
func TestGcalDisconnectStopsChannel(t *testing.T) {
	se, hum, c := gcalWatchEnv(t)
	se.clock.add(2 * time.Hour)
	if resp := gcalDo(t, se.gcalTestEnv, se.tid, http.MethodDelete, "/v1/me/google-calendar", hum); resp.StatusCode != 204 {
		t.Fatalf("disconnect: %d", resp.StatusCode)
	}
	if _, _, _, ok := se.fake.Channel(c.WatchChannelID); ok || c.WatchChannelID == "" || se.fake.Calls("channels.stop") != 1 {
		t.Fatalf("channel %q still live after the disconnect", c.WatchChannelID)
	}
}
