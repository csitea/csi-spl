package hubclient

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// revokeHub is a fake hub that captures each hello frame, pushes frames from
// push, and forwards every TRevokeAck to acks.
func revokeHub(t *testing.T) (url string, hellos, push, acks chan wire.Frame) {
	t.Helper()
	hellos, push, acks = make(chan wire.Frame, 4), make(chan wire.Frame, 128), make(chan wire.Frame, 128)
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/pins", func(w http.ResponseWriter, _ *http.Request) {
		wire.WriteJSON(w, http.StatusOK, wire.PinList{Pins: []wire.PinEntry{}})
	})
	mux.HandleFunc("/v1/ws", func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
		if err != nil {
			return
		}
		defer conn.CloseNow() //nolint:errcheck
		ctx := r.Context()
		var h wire.Frame
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-revoke-test"}) != nil || wsjson.Read(ctx, conn, &h) != nil {
			return
		}
		hellos <- h
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TWelcome, BoxID: h.BoxID, UploadToken: "tok",
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
			return
		}
		readDone := make(chan struct{})
		go func() {
			defer close(readDone)
			for {
				var f wire.Frame
				if wsjson.Read(ctx, conn, &f) != nil {
					return
				}
				if f.Type == wire.TRevokeAck {
					acks <- f
				}
			}
		}()
		if h.Role != wire.RoleBox {
			<-readDone
			return
		}
		for {
			select {
			case f := <-push:
				if wsjson.Write(ctx, conn, f) != nil {
					return
				}
			case <-readDone:
				return
			case <-ctx.Done():
				return
			}
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv.URL, hellos, push, acks
}

func waitAck(t *testing.T, acks <-chan wire.Frame) wire.Frame {
	t.Helper()
	select {
	case f := <-acks:
		return f
	case <-time.After(10 * time.Second):
		t.Fatal("timed out waiting for revoke_ack")
		return wire.Frame{}
	}
}

// TestRevokeCapMovesAndAcks (spec 195 T5): RoleBox hello announces CapRevoke
// (RoleCLI does not); a TRevoke frame moves inbox, archive, outbox and
// FleetRoot copies into revoked/<subdir>/ and sends TRevokeAck; TRevoke never
// enters s.replies (verified past the 64-slot buffer).
func TestRevokeCapMovesAndAcks(t *testing.T) {
	url, hellos, push, acks := revokeHub(t)
	c := testClient(t)
	fleet := t.TempDir()
	c.Cfg.HubURL, c.Cfg.Tenant, c.Cfg.FleetRoot = url, "t1", fleet
	c.ReadyTimeout, c.KeepAlive = 10*time.Second, -1

	// RoleCLI must not announce box-pushed caps.
	cliSess, err := c.Dial(context.Background(), wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	if h := <-hellos; len(h.Caps) != 0 {
		t.Fatalf("RoleCLI hello announced caps %v, want none", h.Caps)
	}
	cliSess.Close()

	// Seed SpoolRoot + FleetRoot copies for inbox, archive, outbox and a keeper.
	const taskID = "33333333-3333-4333-8333-333333333333"
	st := spool.New(c.Cfg)
	if err := os.MkdirAll(filepath.Join(fleet, "c-002", "inbox"), 0o775); err != nil {
		t.Fatal(err)
	}
	mInbox, err := st.Compose("c-001", "c-002", taskID, "note", "revoke inbox body", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mInbox); err != nil {
		t.Fatal(err)
	}
	if err := st.WriteOutbox(mInbox); err != nil {
		t.Fatal(err)
	}
	mArchive, err := st.Compose("c-001", "c-002", taskID, "note", "revoke archive body", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mArchive); err != nil {
		t.Fatal(err)
	}
	if err := st.WriteOutbox(mArchive); err != nil {
		t.Fatal(err)
	}
	for _, root := range []string{c.Cfg.SpoolRoot, fleet} {
		name := msg.Filename(mArchive)
		if err := os.MkdirAll(filepath.Join(root, "c-002", "archive"), 0o775); err != nil {
			t.Fatal(err)
		}
		if err := os.Rename(filepath.Join(root, "c-002", "inbox", name), filepath.Join(root, "c-002", "archive", name)); err != nil {
			t.Fatal(err)
		}
	}
	mKeep, err := st.Compose("c-001", "c-002", taskID, "note", "unrevoked body", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mKeep); err != nil {
		t.Fatal(err)
	}

	sess, err := c.Dial(context.Background(), wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	defer sess.Close()
	if h := <-hellos; !slices.Contains(h.Caps, wire.CapRevoke) {
		t.Fatalf("RoleBox hello Caps = %v, want %q", h.Caps, wire.CapRevoke)
	}

	// Send TRevoke and wait for TRevokeAck.
	push <- wire.RevokeFrame("rev-1", []string{mInbox.MsgID, mArchive.MsgID}, []string{taskID})
	ack := waitAck(t, acks)
	if ack.RevokeID != "rev-1" {
		t.Fatalf("ack revoke_id = %q, want rev-1", ack.RevokeID)
	}

	// Verify copies moved into their own revoked/<subdir>/ dirs.
	for _, p := range []string{
		filepath.Join(c.Cfg.SpoolRoot, "c-002", "revoked", "inbox", msg.Filename(mInbox)),
		filepath.Join(c.Cfg.SpoolRoot, "c-001", "revoked", "outbox", msg.Filename(mInbox)),
		filepath.Join(fleet, "c-002", "revoked", "inbox", msg.Filename(mInbox)),
		filepath.Join(c.Cfg.SpoolRoot, "c-002", "revoked", "archive", msg.Filename(mArchive)),
		filepath.Join(c.Cfg.SpoolRoot, "c-001", "revoked", "outbox", msg.Filename(mArchive)),
		filepath.Join(fleet, "c-002", "revoked", "archive", msg.Filename(mArchive)),
	} {
		if _, err := os.Stat(p); err != nil {
			t.Fatalf("missing revoked copy %s: %v", p, err)
		}
	}
	got, err := st.Recv("c-002", false)
	if err != nil || len(got.Messages) != 1 || got.Messages[0].MsgID != mKeep.MsgID {
		t.Fatalf("Recv after revoke = (%+v, %v), want only mKeep", got, err)
	}
	tail, err := st.Tail(taskID)
	if err != nil || len(tail) != 1 || tail[0].MsgID != mKeep.MsgID {
		t.Fatalf("Tail after revoke = (%+v, %v), want only mKeep", tail, err)
	}

	// Burst >64 TRevoke frames (past s.replies cap 64) to prove TRevoke never
	// enters s.replies and never stalls readLoop (spec 195 D4).
	for i := range 70 {
		push <- wire.RevokeFrame(fmt.Sprintf("burst-%d", i), nil, nil)
	}
	for i := range 70 {
		if a := waitAck(t, acks); a.RevokeID != fmt.Sprintf("burst-%d", i) {
			t.Fatalf("burst ack %d = %q, want burst-%d", i, a.RevokeID, i)
		}
	}
	if n := len(sess.replies); n != 0 {
		t.Fatalf("TRevoke leaked %d frame(s) into s.replies", n)
	}

	// Empty revoke_id is dropped without acking.
	push <- wire.RevokeFrame("", []string{mKeep.MsgID}, nil)
	// Move failure does not send revoke_ack so the hub retries.
	mBlocked, err := st.Compose("c-001", "c-003", taskID, "note", "blocked", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mBlocked); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(c.Cfg.SpoolRoot, "c-003", "revoked"), []byte("blocker"), 0o644); err != nil {
		t.Fatal(err)
	}
	push <- wire.RevokeFrame("rev-fail", []string{mBlocked.MsgID}, nil)
	// Sentinel after both ignored frames: when its ack arrives, neither of the two above acked.
	push <- wire.RevokeFrame("rev-sentinel", nil, nil)
	if a := waitAck(t, acks); a.RevokeID != "rev-sentinel" {
		t.Fatalf("unexpected ack %q before sentinel (empty or failed revoke acked)", a.RevokeID)
	}

	// Closed socket: revokeAck logs and returns without panic.
	sess.Close()
	<-sess.Done()
	sess.revokeAck("rev-after-close")
}

// TestRevokeDoesNotBlockReadLoopOrKeepalive (spec 195 T5, R7 W1): a slow local
// revoke scan runs off readLoop, so keepalive pings continue receiving pongs
// and subsequent hub frames (e.g. TQueueEnd) are processed immediately while
// the scan is still in progress.
func TestRevokeDoesNotBlockReadLoopOrKeepalive(t *testing.T) {
	url, hellos, push, acks := revokeHub(t)
	c := testClient(t)
	c.Cfg.HubURL, c.Cfg.Tenant = url, "t1"
	c.ReadyTimeout = 10 * time.Second
	c.KeepAlive = 40 * time.Millisecond
	c.KeepAliveTimeout = 120 * time.Millisecond

	st := spool.New(c.Cfg)
	m, err := st.Compose("c-001", "c-002", "55555555-5555-4555-8555-555555555555", "note", "slow scan secret", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(m); err != nil {
		t.Fatal(err)
	}

	started := make(chan struct{})
	release := make(chan struct{})
	c.revokeRun = func(ctx context.Context, msgIDs []string) (int, error) {
		close(started)
		select {
		case <-release:
		case <-ctx.Done():
			return 0, ctx.Err()
		}
		return spool.New(c.Cfg).RevokeContext(ctx, msgIDs)
	}

	sess, err := c.Dial(context.Background(), wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	defer sess.Close()
	<-hellos

	push <- wire.RevokeFrame("rev-slow", []string{m.MsgID}, nil)
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for revoke worker to start")
	}

	// While revoke is blocked, readLoop must still deliver other frames immediately.
	push <- wire.Frame{Type: wire.TQueueEnd, Count: 7}
	qctx, qcancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer qcancel()
	if n, err := sess.WaitQueueEnd(qctx); err != nil || n != 7 {
		t.Fatalf("WaitQueueEnd while revoke blocked = (%d, %v), want (7, nil)", n, err)
	}

	// Wait longer than 2x KeepAliveTimeout: keepalive must stay alive because
	// readLoop is reading pongs concurrently.
	select {
	case <-sess.Done():
		t.Fatalf("session closed during slow revoke (keepalive starved): closeCode=%v", sess.CloseCode())
	case <-time.After(260 * time.Millisecond):
	}

	close(release)
	if a := waitAck(t, acks); a.RevokeID != "rev-slow" {
		t.Fatalf("ack revoke_id = %q, want rev-slow", a.RevokeID)
	}
	dst := filepath.Join(c.Cfg.SpoolRoot, "c-002", "revoked", "inbox", msg.Filename(m))
	if _, err := os.Stat(dst); err != nil {
		t.Fatalf("missing revoked copy %s: %v", dst, err)
	}
}
