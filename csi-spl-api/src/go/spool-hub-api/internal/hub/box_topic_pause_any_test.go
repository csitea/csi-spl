package hub_test

import (
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7681 gap 1: the workspace owner (HUM-8) and an admin (HUM-9) pause a
// discussion from ANY discussion or the terminal: the relay takes their post
// in another topic as its cause, with no post in the paused one. A developer
// (HUM-1, HUM-2) still needs the post in that topic (bad_frame), under every
// archive policy. RED CONTROL: drop the isOwnerOrAdmin clause in pauseCause
// -> HUM-8 and HUM-9 get bad_frame and the topic is not paused.
func TestTopicPauseRelayOwnerAdminFromAnyTopic(t *testing.T) {
	for _, policy := range []string{store.ArchivePolicyEveryone, store.ArchivePolicyAdmins, store.ArchivePolicyStarter} {
		t.Run(policy, func(t *testing.T) {
			e := pauseEnv(t)
			tid, _ := e.tenant()
			setArchivePolicy(t, e, tid, policy)
			r := newPauseRig(t, e, tid)
			other := r
			other.task = uuidV4()
			putCard(t, e, tid, other.task, "", "HUM-2", hub.WUIBox, 1, time.Now().UTC().Add(-time.Minute))
			for member, want := range map[string]bool{"HUM-8": true, "HUM-9": true, "HUM-1": false, "HUM-2": false} {
				cause := other.post(t, member, "pause the agents of the other discussion")
				err := r.relay(cause, true)
				p := storedPause(t, e, tid, r.task)
				if want {
					if err != nil || !p.Paused() || p.PausedBy != member {
						t.Fatalf("%s from another topic: %v %+v, want paused by %s", member, err, p, member)
					}
					if err := r.relay(cause, false); err != nil || storedPause(t, e, tid, r.task).Paused() {
						t.Fatalf("%s resume from another topic: %v", member, err)
					}
					continue
				}
				if err == nil || !strings.Contains(err.Error(), "bad_frame") || p.Paused() {
					t.Fatalf("%s from another topic: %v paused=%v, want bad_frame and not paused", member, err, p.Paused())
				}
			}
		})
	}
}
