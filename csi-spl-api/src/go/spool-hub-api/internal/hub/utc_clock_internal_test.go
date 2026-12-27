package hub

import (
	"context"
	"crypto/ed25519"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 207 T06 (SPL-7983): the hub's times are UTC in any box zone.

func utcServer(t *testing.T) (*Server, *store.Memory) {
	t.Helper()
	st := store.NewMemory()
	s, err := New(Options{Store: st, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test"})
	if err != nil {
		t.Fatal(err)
	}
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(context.Background(), store.Tenant{ID: "t1", RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	return s, st
}

// The zone is compared by pointer: time.Local is not time.UTC even under
// TZ=UTC, so a local default clock is red on every box.
func TestDefaultClockIsUTC(t *testing.T) {
	s, _ := utcServer(t)
	if now := s.o.Now(); now.Location() != time.UTC || !strings.HasSuffix(now.Format(time.RFC3339), "Z") {
		t.Fatalf("the default clock returned %s in %v, want UTC", now.Format(time.RFC3339), now.Location())
	}
}

// A pause or free-up notice has one id per instant, whatever zone the
// instant is held in: the second post is a retry of the first, stored once.
func TestTopicNoticeIDIsZoneFree(t *testing.T) {
	hel, err := time.LoadLocation("Europe/Helsinki")
	if err != nil {
		t.Fatal(err)
	}
	const task = "11111111-2222-4333-8444-555555555555"
	at := time.Date(2026, 7, 1, 21, 30, 0, 123456000, time.UTC)
	const stamp = "2026-07-01T21:30:00.123456Z"
	card := store.EditableMessage{Channel: "lobby"}
	for _, c := range []struct {
		name, seed string
		post       func(*Server, time.Time) error
	}{
		{"pause", "spool-topic-pause:t1:" + task + ":pause:" + stamp, func(s *Server, at time.Time) error {
			return s.postPauseNotice(context.Background(), topicPauseDo{tenant: "t1", task: task, card: card, by: "HUM-1", paused: true}, at)
		}},
		{"free", "spool-topic-free:t1:" + task + ":" + store.TopicFreeLanes + ":" + stamp, func(s *Server, at time.Time) error {
			q := topicPriorityReq{t: store.Tenant{ID: "t1"}, from: "HUM-1", task: task, card: card}
			return s.postFreeNotice(context.Background(), q, store.TopicFree{Scope: store.TopicFreeLanes, RequestedBy: "HUM-1", RequestedAt: at}, "")
		}},
	} {
		t.Run(c.name, func(t *testing.T) {
			s, st := utcServer(t)
			for _, in := range []time.Time{at.In(hel), at} {
				if err := c.post(s, in); err != nil {
					t.Fatal(err)
				}
			}
			rows, err := st.TopicExportRows(context.Background(), "t1", task, at.Add(time.Hour))
			if err != nil || len(rows) != 1 {
				t.Fatalf("%d notices stored for one instant, want 1 (%v)", len(rows), err)
			}
			if want := uid.FromSeed(c.seed); rows[0].MsgID != want {
				t.Fatalf("notice id %s, want the UTC seed's %s", rows[0].MsgID, want)
			}
			if !strings.Contains(string(rows[0].Env), `"ts":"2026-07-01T21:30:00Z"`) {
				t.Fatalf("the notice's ts is not UTC: %s", rows[0].Env)
			}
		})
	}
}
