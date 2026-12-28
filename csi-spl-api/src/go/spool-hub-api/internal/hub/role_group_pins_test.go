package hub_test

import (
	"context"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 164 5.1 with spec 059 S5 (SPL-9880): a role's lease holder counts in a
// pinned channel only when the pin lists its box. Before, a channel pinned to
// box-b while box-a held the dispatch lease reached nobody: the pin dropped
// box-a, and the lease dropped c-002 on box-b. Memory store and, with
// SPOOL_TEST_PG_DSN, PostgreSQL.

// leasePinRig is pinRig plus #role, whose only agents are the dispatcher c-002 on
// box-a and on box-b; lease moves the dispatch lease.
type leasePinRig struct {
	*pinRig
	gen int64
}

func newLeasePinRig(t *testing.T) *leasePinRig {
	t.Helper()
	r := &leasePinRig{pinRig: newPinRig(t, false)}
	ctx, now := context.Background(), time.Now()
	if err := r.e.st.CreateChannel(ctx, store.Channel{TenantID: r.tid, ChannelID: "role", Name: "role", CreatedBy: r.human, CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := r.e.st.AddChannelHumans(ctx, r.tid, "role", []string{r.human}, r.human, now); err != nil {
		t.Fatal(err)
	}
	r.e.pin(r.tid, r.e.box(r.tid, "box-c", "CLE-09")) // a box with no c-002
	for _, b := range []string{"box-a", "box-b"} {
		r.seat(t, "role", b, "c-002")
	}
	return r
}

func (r *leasePinRig) seat(t *testing.T, channel, box, agent string) {
	t.Helper()
	if err := r.e.st.InviteChannelAgent(context.Background(), r.tid, channel, box, agent, time.Now()); err != nil {
		t.Fatal(err)
	}
}

func (r *leasePinRig) pins(t *testing.T, boxes ...string) {
	t.Helper()
	if err := r.e.st.SetChannelBoxPins(context.Background(), r.tid, "role", boxes, r.human); err != nil {
		t.Fatal(err)
	}
}

func (r *leasePinRig) lease(t *testing.T, box string) {
	t.Helper()
	l, err := r.e.st.CASFleetLease(context.Background(), r.tid, store.FleetLeaseCASReq{
		Fleet: "fleet-a", Role: "dispatch", Holder: "c-002@" + box, Box: box, IfGen: r.gen, Now: time.Now()})
	if err != nil {
		t.Fatal(err)
	}
	r.gen = l.Gen
}

// recvAgentsOf drains b and returns the agents of msgID's frame; ok = it came.
func (r *leasePinRig) recvAgentsOf(t *testing.T, b *box, msgID string) (agents []string, ok bool) {
	t.Helper()
	for _, f := range drained(t, r.pinRig, b, "c-002") {
		if id, _ := recvMsgID(t, f); id == msgID {
			if ok {
				t.Fatalf("%s got %s twice", b.id, msgID)
			}
			agents, ok = f.Agents, true
		}
	}
	return agents, ok
}

func TestRoleLeaseInPinnedChannel(t *testing.T) {
	cases := []struct {
		name       string
		pins       []string
		wantA      bool // box-a holds the lease in every case
		wantB      bool
		pinsBroken bool
	}{
		{name: "no pin: the holder only", wantA: true},
		{name: "pinned to the holder's box", pins: []string{"box-a"}, wantA: true},
		{name: "pinned to both: the holder only", pins: []string{"box-a", "box-b"}, wantA: true},
		{name: "pinned to the other box", pins: []string{"box-b"}, wantB: true}, // CONTROL: nobody before SPL-9880
		{name: "pinned to a box with no role agent", pins: []string{"box-c"}},
		{name: "pins unreadable: nobody", pins: []string{"box-b"}, pinsBroken: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := newLeasePinRig(t)
			r.pins(t, tc.pins...)
			r.lease(t, "box-a")
			w := dialMember(t, r.e, r.tid, "Owner", r.human)
			r.flaky.fail.Store(tc.pinsBroken)
			id := uuidV4()
			if f := browserSend(t, w, map[string]any{"msg_id": id, "task_id": uuidV4(), "channel": "role", "is_parent": 1, "body": "who hears this"}); f["type"] != "ack" {
				t.Fatalf("browser post: %v", f)
			}
			r.flaky.fail.Store(false)
			for _, b := range []struct {
				b    *box
				want bool
			}{{r.a, tc.wantA}, {r.b, tc.wantB}} {
				if got := r.queuedFor(t, id, b.b.id); got != b.want {
					t.Errorf("queued for %s: %v, want %v", b.b.id, got, b.want)
				}
				agents, got := r.recvAgentsOf(t, b.b, id)
				if got != b.want || (got && !slices.Equal(agents, []string{"c-002"})) {
					t.Errorf("%s received %v for %v, want %v for [c-002]", b.b.id, got, agents, b.want)
				}
			}
		})
	}
}

// The push re-reads the lease (recvAgents): the same rule holds there. Beside
// a lane member a role agent dropped from the frame is lost without a trace.
func TestRoleLeaseMovesBeforePinnedPush(t *testing.T) {
	r := newLeasePinRig(t)
	r.seat(t, "role", "box-b", "CLE-08")
	r.pins(t, "box-b")
	r.lease(t, "box-b")
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	id := uuidV4()
	if f := browserSend(t, w, map[string]any{"msg_id": id, "task_id": uuidV4(), "channel": "role", "is_parent": 1, "body": "queued, then the lease moves"}); f["type"] != "ack" {
		t.Fatalf("browser post: %v", f)
	}
	r.lease(t, "box-a")
	agents, ok := r.recvAgentsOf(t, r.b, id)
	slices.Sort(agents)
	if !ok || !slices.Equal(agents, []string{"CLE-08", "c-002"}) { // CONTROL: [CLE-08] before SPL-9880
		t.Fatalf("box-b received %v for %v, want both CLE-08 and c-002", ok, agents)
	}
}

// A bare role tag (dispatchCheckIn): the holder's box counts only when the
// channel's pin lists it.
func TestBareRoleTagInPinnedChannel(t *testing.T) {
	r := newLeasePinRig(t)
	for _, b := range []string{"box-a", "box-b"} {
		if err := r.e.st.SetRoster(context.Background(), r.tid, b, []string{"c-002"}, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	r.lease(t, "box-a")
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	tag := func(what string, want string, pins ...string) {
		t.Helper()
		r.pins(t, pins...)
		task := uuidV4()
		for _, parent := range []int{1, 0} { // a new topic, then a reply in it
			f := browserSend(t, w, map[string]any{"msg_id": uuidV4(), "task_id": task, "channel": "role", "is_parent": parent, "body": "@c-002 take this"})
			if f["to_box"] != want && f["error"] != want {
				t.Errorf("%s, is_parent %d: %v, want %s", what, parent, f, want)
			}
		}
	}
	tag("no pin", "box-a")
	tag("pinned to both", "box-a", "box-a", "box-b")
	tag("pinned to the other box", "box-b", "box-b") // CONTROL: channel_box_mismatch before SPL-9880
	tag("pinned to a box without c-002", hub.CodeChannelBoxMismatch, "box-c")
}
