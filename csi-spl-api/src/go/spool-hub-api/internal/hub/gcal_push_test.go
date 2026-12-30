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

// Spec 149 B7 (SPL-9962): Google's push channel, case C22, against
// fakegcal; no test reaches Google.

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
