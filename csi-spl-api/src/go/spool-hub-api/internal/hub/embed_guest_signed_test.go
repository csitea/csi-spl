package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8949 (prd csitea 2026-12-21, dev t1 2026-12-20/21): a website
// visitor's post and its #sales triage line were stored unsigned (box-wui,
// env_sig empty), so routeChannel built no box delivery and no desk received a
// visitor's "Hello"; do_spl_check_box_wui_pins counted each one a GAP. The
// hub now signs both with its box-wui key while the workspace pins it, as a
// member's channel post (wuiEnvelope fan-out), and routes them to the agents
// seated in the channel (spec 121 4.3: the sales agent).
//
// CONTROL: before the pin, a visitor's post is stored unsigned and nothing
// is queued (the browser-only post of an unpinned workspace is unchanged).
func TestEmbedGuestPostSignedAndDelivered(t *testing.T) {
	pub, key, _ := ed25519.GenerateKey(nil)
	e := rbacEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorToken
		o.WorkspaceDocs = wsDocs(t, t.TempDir())
		o.EmbedEnabled, o.EmbedTokenLife, o.EmbedMessageMaxBytes = true, embedLife, 4096
		o.WUIKey = key
	})
	pg := pgOnly(t, e)
	tid, _ := e.tenant()
	ctx := context.Background()
	a := e.box(tid, "box-a", "CLE-07", "CLE-08")
	e.pin(tid, a)
	embed := seedEmbed(t, pg, tid, true)
	post := func(tok, body string) string {
		t.Helper()
		code, raw := embedCall(t, e, tid, http.MethodPost, "/v1/embed/"+embed+"/messages", tok, solvedPost(t, e, tid, embed, tok, body))
		if code != http.StatusCreated {
			t.Fatalf("post: %d %s", code, raw)
		}
		return string(raw)
	}
	queued := func() map[string]bool {
		t.Helper()
		q, err := e.st.QueuedFor(ctx, tid, "box-a", time.Now())
		if err != nil {
			t.Fatal(err)
		}
		out := map[string]bool{}
		for _, d := range q {
			out[d.MsgID] = true
		}
		return out
	}
	seatIn := func(ch, agent string) {
		t.Helper()
		if err := e.st.InviteChannelAgent(ctx, tid, ch, "box-a", agent, time.Now()); err != nil {
			t.Fatal(err)
		}
	}

	// CONTROL: no box-wui pin yet: stored unsigned, nothing queued.
	tok0, ch0 := mint(t, e, tid, embed)
	seatIn(ch0, "CLE-07")
	post(tok0, "before the pin")
	if q := queued(); len(q) != 0 {
		t.Fatalf("CONTROL: an unpinned workspace queued %v", q)
	}
	if n := unsignedGuestRows(t, pg, tid); n != 2 { // the triage line + the post
		t.Fatalf("CONTROL: %d unsigned guest rows before the pin, want 2", n)
	}

	e.pinKey(tid, hub.WUIBox, pub)
	seatIn(store.EmbedSalesChannel, "CLE-08")
	tok, ch := mint(t, e, tid, embed) // its #sales triage line goes to CLE-08
	seatIn(ch, "CLE-07")
	raw := post(tok, "Hello, is anyone there?")

	if n := unsignedGuestRows(t, pg, tid); n != 2 {
		t.Errorf("after the pin %d unsigned guest rows, want the 2 from before it", n)
	}
	q := queued()
	if len(q) != 2 {
		t.Fatalf("queued for box-a: %v, want the post and the #sales line", q)
	}
	for id := range q {
		envl := storedEnvelope(t, e, tid, id)
		if envl.Sig == "" || envl.FromBox != hub.WUIBox {
			t.Fatalf("stored envelope %+v", envl)
		}
		if err := envl.Verify(pub); err != nil {
			t.Fatalf("a guest line does not verify against the pin: %v", err)
		}
	}

	// End to end: the box comes online; the seated agent of the visitor
	// channel reads the post, the one of #sales reads the link line only.
	a.cfg.Channels = ch + "," + store.EmbedSalesChannel
	sa, err := a.c.Dial(ctx, wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(sa)
	eventually(t, "CLE-07 inbox", func() bool { return len(inbox(t, a, "CLE-07")) == 1 })
	if got := inbox(t, a, "CLE-07")[0]; got.Body != "Hello, is anyone there?" || !strings.Contains(raw, got.MsgID) {
		t.Fatalf("CLE-07 inbox %+v (post answer %s)", got, raw)
	}
	eventually(t, "CLE-08 inbox", func() bool { return len(inbox(t, a, "CLE-08")) == 1 })
	if got := inbox(t, a, "CLE-08")[0]; !strings.Contains(got.Body, "(/channel/"+ch+")") || strings.Contains(got.Body, "Hello") {
		t.Fatalf("CLE-08 inbox %+v, want the #sales link to %s only", got, ch)
	}
	if errs := sa.RecvErrors(); len(errs) != 0 {
		t.Fatalf("box-a recv errors: %v", errs)
	}
}

// unsignedGuestRows counts tid's box-wui rows with no signature, as
// do_spl_check_box_wui_pins counts them (from_box box-wui, env_sig empty).
func unsignedGuestRows(t *testing.T, pg *store.Postgres, tid string) int {
	t.Helper()
	var n int
	inTenantTx(t, pg, tid, func(tx pgx.Tx) error {
		return tx.QueryRow(context.Background(), `SELECT count(*) FROM messages WHERE tenant_id = $1 AND from_box = 'box-wui'
			AND env_sig = '' AND from_id LIKE 'HUM-%' AND channel IS NOT NULL`, tid).Scan(&n)
	})
	return n
}

// inTenantTx runs fn in a rolled-back transaction under tid's scope.
func inTenantTx(t *testing.T, pg *store.Postgres, tid string, fn func(pgx.Tx) error) {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true)`, tid); err != nil {
		t.Fatal(err)
	}
	if err := fn(tx); err != nil {
		t.Fatal(err)
	}
}
