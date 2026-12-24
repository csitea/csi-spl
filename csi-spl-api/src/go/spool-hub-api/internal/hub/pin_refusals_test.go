package hub_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestPinRefusalOrder characterizes handlePin (SPL-9476): each refusal's
// status, token and detail, the order the checks run in (body, reserved
// box-wui, key shape, signature), and that no refused request stores a pin.
func TestPinRefusalOrder(t *testing.T) {
	e := newEnv(t) // no WUIKey: this hub cannot pin box-wui
	tid, root := e.tenant()
	a := e.box(tid, "box-a", "GRK-03")
	_, stranger, _ := ed25519.GenerateKey(nil)
	now, old := time.Now().UTC(), time.Now().UTC().Add(-2*time.Hour)
	short := base64.StdEncoding.EncodeToString([]byte("short"))
	for _, c := range []struct {
		name, box, pub     string
		ts                 time.Time
		signer             ed25519.PrivateKey
		code               int
		token, detail, raw string
	}{
		{name: "body does not parse", raw: "{", code: 400, token: "bad_json", detail: "does not parse"},
		{name: "box-wui, no hub key", box: hub.WUIBox, pub: "!!", ts: now, signer: root, code: 400, token: "bad_json", detail: "reserved browser box"},
		{name: "pubkey not base64", box: "box-a", pub: "!!", ts: now, signer: stranger, code: 400, token: "bad_json", detail: "malformed"},
		{name: "pubkey not 32 bytes", box: "box-a", pub: short, ts: now, signer: root, code: 400, token: "bad_json", detail: "malformed"},
		{name: "box id malformed", box: "Box A!", pub: a.pub, ts: now, signer: root, code: 400, token: "bad_json", detail: "malformed"},
		{name: "stranger signed", box: "box-a", pub: a.pub, ts: now, signer: stranger, code: 400, token: "bad_sig"},
		{name: "ts out of window", box: "box-a", pub: a.pub, ts: old, signer: root, code: 400, token: "bad_sig"},
		{name: "root signed (control)", box: "box-a", pub: a.pub, ts: now, signer: root, code: 200},
	} {
		body := []byte(c.raw)
		if c.raw == "" {
			ts := c.ts.Format(time.RFC3339)
			payload, _ := wire.PinPayload(c.box, c.pub, ts, false)
			body, _ = json.Marshal(wire.PinRequest{BoxID: c.box, PubKey: c.pub, TS: ts, Sig: sign.Sign(c.signer, payload)})
		}
		resp, err := e.client.Post(e.url(tid)+"/v1/pins", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		var eb wire.ErrorBody
		json.NewDecoder(resp.Body).Decode(&eb) //nolint:errcheck // a 200 is a PinEntry; its fields are not read
		resp.Body.Close()
		if resp.StatusCode != c.code || (c.code != 200 && eb.Error != c.token) || !strings.Contains(eb.Detail, c.detail) {
			t.Errorf("%s: %d %+v, want %d %s %q", c.name, resp.StatusCode, eb, c.code, c.token, c.detail)
		}
		if _, err := e.st.GetPin(context.Background(), tid, "box-a"); c.code != 200 && !errors.Is(err, store.ErrNotFound) {
			t.Fatalf("%s: a refused request stored a pin: %v", c.name, err)
		}
	}
}
