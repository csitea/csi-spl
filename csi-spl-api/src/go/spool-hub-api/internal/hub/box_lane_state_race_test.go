package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7272 (N1 of SPL-7196's R7): a Pause or a Resume that lands between a
// lane put's pause read and its store write no longer leaves the row in the
// state the read saw. The hook runs the click in that gap, once; the put
// must still store what the topic's pause says after it. Both directions:
// a live put that read "not paused" and a put that read "paused".
// RED CONTROL: putLane returning after its first PutFleetLane (the read,
// then the write, as before) -> the pause case stores live, the resume case
// paused.
func TestLanePutRacesTopicPause(t *testing.T) {
	for _, tc := range []struct {
		name        string
		pausedFirst bool
		method      string
		want        string
	}{
		{"pause in the gap", false, http.MethodPut, store.LanePaused},
		{"resume in the gap", true, http.MethodDelete, store.LaneLive},
	} {
		t.Run(tc.name, func(t *testing.T) {
			now := fixtureAt()
			_, key, _ := ed25519.GenerateKey(nil)
			r := newWSLanesRig(t, func(o *hub.Options) {
				o.WUIKey = key
				o.Now = func() time.Time { return now }
			})
			ctx := context.Background()
			if tc.pausedFirst {
				if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
					t.Fatalf("pause before the put: %d %v", code, out)
				}
			}
			var once sync.Once
			clicked := false
			r.e.srv.SetLanePutRace(func() {
				once.Do(func() {
					code, out := call(t, r.e, r.w1, tc.method, pausePath(r.t1), r.w1Admin, nil)
					if code != http.StatusOK {
						t.Errorf("%s in the gap: %d %v", tc.method, code, out)
					}
					clicked = true
				})
			})
			laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Agent: "c-727", Box: r.opBox.id, Topic: r.t1, Issue: "SPL-727"})
			r.e.srv.SetLanePutRace(nil)
			if !clicked {
				t.Fatal("the hook never ran: the put read no pause gap")
			}
			ls, err := r.e.st.ListFleetLanes(ctx, r.op, "main", now)
			if err != nil {
				t.Fatal(err)
			}
			got := ""
			for _, l := range ls {
				if l.AgentID == "c-727" {
					got = l.State
				}
			}
			if got != tc.want {
				t.Fatalf("c-727 stored %q after a %s in the gap, want %q", got, tc.method, tc.want)
			}
		})
	}
}
