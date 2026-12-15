package hub

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestAuthReplicaEnrollOldSession (SPL-8077): a socket opened with a key that
// was replaced since cannot register a desk key under the new pin. CONTROL:
// the same session registers while its key is the pin.
func TestAuthReplicaEnrollOldSession(t *testing.T) {
	ctx, now := context.Background(), time.Now().UTC()
	st := store.NewMemory()
	s := &Server{o: Options{Store: st, Now: time.Now}}
	pub, priv, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(ctx, store.Tenant{ID: "t-enroll", RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	if err := st.PutPin(ctx, "t-enroll", "far-box", pub, false, now, now); err != nil {
		t.Fatal(err)
	}
	if err := st.TrustAuthReplicaBox(ctx, "t-enroll", "far-box", store.AuthReplicaReplica, "HUM-1", now); err != nil {
		t.Fatal(err)
	}
	x := &session{srv: s, tenant: "t-enroll", box: "far-box"}
	x.signed.nonce, x.signed.ts = "nonce", now.Format(time.RFC3339)
	p, err := wire.HelloPayload(x.box, x.signed.nonce, x.signed.ts)
	if err != nil {
		t.Fatal(err)
	}
	x.signed.sig = sign.Sign(priv, p)
	lane := func(c string) json.RawMessage {
		raw, _ := json.Marshal(wire.AuthReplicaEnroll{Recipient: "age1" + strings.Repeat(c, 58)})
		return raw
	}
	if _, ae := s.arEnroll(ctx, st, x, lane("q")); ae != nil {
		t.Fatalf("CONTROL: enroll under the live pin: %+v", ae)
	}
	next, _, _ := ed25519.GenerateKey(nil)
	if err := st.PutPin(ctx, "t-enroll", "far-box", next, true, now.Add(time.Minute), now); err != nil {
		t.Fatal(err)
	}
	if _, ae := s.arEnroll(ctx, st, x, lane("p")); ae == nil || ae.token != "repinned" {
		t.Fatalf("enroll over a session of the replaced key: %+v, want repinned", ae)
	}
	if b, _ := st.GetAuthReplicaBox(ctx, "t-enroll", "far-box"); b.DeskRecipient != "age1"+strings.Repeat("q", 58) {
		t.Errorf("the refused enroll was stored")
	}
	if _, ae := s.arEnroll(ctx, st, x, json.RawMessage(`{"recipient":"plain"}`)); ae == nil || ae.token != "bad_frame" {
		t.Errorf("a recipient that is no age key: %+v", ae)
	}
}
