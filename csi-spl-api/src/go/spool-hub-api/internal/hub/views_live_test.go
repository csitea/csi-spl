package hub_test

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// newViewsPeer is newWUIWakePeer with the views rig's options (the session
// seam, so its sockets carry their member): a second hub process on e's
// store, its WUI wake worker on.
func newViewsPeer(t *testing.T, e *env) *env {
	t.Helper()
	o := hub.Options{
		Store: e.st, Blob: blob.Dir{Root: e.blobs}, Log: zerolog.Nop(),
		TenantHostPattern: "{tenant}" + domain, HelloSkew: 300 * time.Second, HelloTimeout: 2 * time.Second,
		UploadTokenTTL: 5 * time.Minute, QueueTTL: 7 * 24 * time.Hour, QueueMaxPerBox: 1000,
		RetentionAlerts: 7 * 24 * time.Hour, RetentionChannels: 30 * 24 * time.Hour, Version: "test-peer", WakeWUI: true,
	}
	viewsOpts(&o)
	srv, err := hub.New(o)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	ctx, cancel := context.WithCancel(context.Background())
	go srv.RunWake(ctx)
	t.Cleanup(func() { cancel(); srv.Shutdown(); ts.Close() })
	addr := ts.Listener.Addr().String()
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.DialContext = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, addr)
	}
	time.Sleep(300 * time.Millisecond) // the listener is up before the first write (newWUIWakePeer's wait)
	return &env{t: t, st: e.st, srv: srv, ts: ts, client: &http.Client{Transport: tr}, blobs: e.blobs}
}

// dialViewsMember is dialWUI with a member session (the rig's session seam), so
// the socket's member is hum: the member the views frame is addressed to.
func dialViewsMember(t *testing.T, e *env, tenant, hum string) *wuiClient {
	t.Helper()
	ctx := context.Background()
	c, _, err := websocket.Dial(ctx, "ws://"+tenant+domain+"/v1/wui/ws", &websocket.DialOptions{HTTPClient: e.client,
		HTTPHeader: http.Header{viewsMember: []string{hum}}})
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	t.Cleanup(func() { c.CloseNow() })                                  //nolint:errcheck
	wsjson.Write(ctx, c, map[string]string{"type": "hello", "as": hum}) //nolint:errcheck
	w := &wuiClient{t: t, c: c}
	w.w = w.read("welcome")
	return w
}

// Spec 209 4.7 (row A2, SPL-8761): a person's views write sends
// views_changed to that person's other sessions, on any hub process, and to
// nobody else; an agent's write sends none.

// One process, no wake worker: the handler pushes on its own process.
func TestViewsChangedSameProcess(t *testing.T) {
	r := newViewsRig(t)
	tab1, tab2 := dialViewsMember(t, r.e, r.tid, "HUM-2"), dialViewsMember(t, r.e, r.tid, "HUM-2")
	other := dialViewsMember(t, r.e, r.tid, "HUM-3")
	id := r.save(t, "HUM-2", "Live", "deploy")
	tab1.read("views_changed")
	tab2.read("views_changed")
	if other.viewsChangedWithin(500 * time.Millisecond) {
		t.Fatal("HUM-3's socket got HUM-2's views_changed")
	}
	if code, _ := r.call(t, "HUM-2", "DELETE", "/v1/views/"+id, nil); code != 204 {
		t.Fatalf("delete: %d", code)
	}
	tab2.read("views_changed")
}

// Two hub servers on one store, each with its wake worker: a save through
// server 1 reaches the same human's socket on server 2 (through the store's
// announcement), and no other human's socket on either.
func TestViewsChangedAcrossProcesses(t *testing.T) {
	r := newViewsRig(t, func(o *hub.Options) { o.WakeWUI = true })
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go r.e.srv.RunWake(ctx)
	peer := newViewsPeer(t, r.e)
	onPeer := dialViewsMember(t, peer, r.tid, "HUM-2")
	otherHere, otherPeer := dialViewsMember(t, r.e, r.tid, "HUM-3"), dialViewsMember(t, peer, r.tid, "HUM-3")
	r.save(t, "HUM-2", "Across", "deploy")
	onPeer.read("views_changed")
	for name, w := range map[string]*wuiClient{"server 1": otherHere, "server 2": otherPeer} {
		if w.viewsChangedWithin(500 * time.Millisecond) {
			t.Fatalf("HUM-3's socket on %s got HUM-2's views_changed", name)
		}
	}
}

// An agent's write announces nothing: a box holds no browser socket, and a
// person's sockets never hear a box's views.
func TestViewsChangedNotForABox(t *testing.T) {
	r := newViewsRig(t)
	tab := dialViewsMember(t, r.e, r.tid, "HUM-2")
	b := r.e.box(r.tid, "box-live", "c-102")
	r.e.pin(r.tid, b)
	r.save(t, "Bearer "+r.e.uploadToken(r.tid, b), "Box", "x")
	if tab.viewsChangedWithin(500 * time.Millisecond) {
		t.Fatal("a person's socket got a box's views_changed")
	}
}
