package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// tailIDs is `spool hub-tail --task <task> --json` as box b: the msg_ids its
// tail returns, in order.
func tailIDs(t *testing.T, b *box, task string) string {
	t.Helper()
	s, err := b.c.Dial(context.Background(), wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(s)
	var ids []string
	if _, err := s.Tail(context.Background(), task, false, func(e *wire.Envelope) {
		if m, err := e.Inner(); err == nil {
			ids = append(ids, m.MsgID)
		}
	}); err != nil {
		t.Fatal(err)
	}
	return strings.Join(ids, ",")
}

// SPL-7368, the csitea #laskut case: the owner posts a go into a channel, an
// agent is invited a minute later and receives the go by back-fill, but the
// box's hub-tail of the topic read nothing (no delivery row for the box), so
// do_spl_issue_create refused the go as "not a message of the linked
// discussions". After the back-fill the box's tail returns the posts it was
// sent. Still refused: a topic of a channel the box's agent was not invited
// to, and the same topic read by a box that was never back-filled.
func TestChannelBackfillShowsInBoxTail(t *testing.T) {
	pub, key, _ := ed25519.GenerateKey(nil)
	e := backfillEnv(t, key, 200)
	tid, _ := e.tenant()
	ctx := context.Background()
	d := e.box(tid, "box-desk", "CLE-35")
	o := e.box(tid, "box-two", "CLE-36")
	e.pin(tid, d)
	e.pin(tid, o)
	e.pinKey(tid, hub.WUIBox, pub)
	human := "HUM-google-sub-1@" + tid
	now := time.Now()
	for _, ch := range []string{"laskut", "other"} {
		if err := e.st.CreateChannel(ctx, store.Channel{TenantID: tid, ChannelID: ch,
			Name: ch, CreatedBy: human, CreatedAt: now}); err != nil {
			t.Fatal(err)
		}
		if err := e.st.AddChannelHumans(ctx, tid, ch, []string{human}, human, now); err != nil {
			t.Fatal(err)
		}
	}
	s, err := d.c.Dial(ctx, wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(s)

	w := dialMember(t, e, tid, "Owner", human)
	task, other := "1a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d", "7d9e0f1a-2b3c-4d4e-9f5a-6b7c8d9e0f1a"
	open, goMsg := "3b7c8d9e-0f1a-4b2c-9d3e-4f5a6b7c8d9e", "4c8d9e0f-1a2b-4c3d-8e4f-5a6b7c8d9e0f"
	threadFrame(t, w, open, task, "laskut", 1, "the topic")
	threadFrame(t, w, goMsg, task, "", 0, "go: file the issues")
	threadFrame(t, w, "6d9e0f1a-2b3c-4d4e-9f5a-6b7c8d9e0f1a", other, "other", 1, "a channel CLE-35 is not in")
	if got := tailIDs(t, d, task); got != "" {
		t.Fatalf("before the invite box-desk's tail reads %q, want nothing", got)
	}

	if code, out := call(t, e, tid, http.MethodPost, "/v1/channels/laskut/agents", human,
		map[string]string{"id": "CLE-35", "box": "box-desk"}); code != http.StatusCreated {
		t.Fatalf("invite: %d %v", code, out)
	}
	want := open + "," + goMsg
	eventually(t, "CLE-35 back-fill", func() bool { return strings.Join(inboxIDs(t, d, "CLE-35"), ",") == want })
	bf := e.st.(store.Backfills)
	eventually(t, "seat stamped", func() bool {
		p, _ := bf.PendingBackfills(ctx, tid, "box-desk")
		return len(p) == 0
	})

	if got := tailIDs(t, d, task); got != want {
		t.Fatalf("box-desk's tail of the back-filled topic reads %q, want %q (the go it holds)", got, want)
	}
	if got := tailIDs(t, d, other); got != "" {
		t.Fatalf("box-desk reads %q of #other, a channel it was never invited to", got)
	}
	if got := tailIDs(t, o, task); got != "" {
		t.Fatalf("box-two, never back-filled, reads %q of #laskut's topic", got)
	}
}
