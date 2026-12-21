package hub_test

import (
	"context"
	"net/http"
	"testing"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8947: a box socket's frame loop refuses a frame type the hub does not
// know with bad_frame (status 400, the frame's msg_id echoed) and keeps the
// session: the next frame on the same socket is still served. CONTROL: a
// token frame is answered with an upload token and its expiry.
func TestWSUnknownFrameTypeKeepsSession(t *testing.T) {
	e := newEnv(t)
	tid, _ := e.tenant()
	a := e.box(tid, "box-a", "CLE-07")
	e.pin(tid, a)
	raw := e.rawBox(tid, a, []string{"CLE-07"}, nil)
	ctx := context.Background()

	wsjson.Write(ctx, raw.c, wire.Frame{Type: "no-such-frame", MsgID: "m-1"}) //nolint:errcheck
	f := raw.next(wire.TError)
	if f.Error != "bad_frame" || f.Status != http.StatusBadRequest || f.MsgID != "m-1" || f.Detail != "unknown frame type" {
		t.Fatalf("an unknown frame type answered %+v, want bad_frame 400 for msg m-1", f)
	}
	wsjson.Write(ctx, raw.c, wire.Frame{Type: wire.TToken}) //nolint:errcheck
	if tok := raw.next(wire.TToken); tok.UploadToken == "" || tok.UploadTokenExpiresAt == "" {
		t.Fatalf("CONTROL: after the refusal a token frame answered %+v, want a token and its expiry", tok)
	}
}
