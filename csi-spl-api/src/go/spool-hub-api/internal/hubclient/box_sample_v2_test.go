package hubclient

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The 8.8.1 "box handler v2 + fresh du on Refresh (T14)" test (spec 071,
// SPL-6318): the hello says box_live_v2; a box_sample frame collects the
// htop header and df first, then runs `du-cache --force` under nice and
// ionice, and its put carries the fresh top_dirs and top_dirs_at; a held
// du.lock is waited on and the holder's file reused; a missing cache still
// sends the header and df; a socket roll during the du sends the put on the
// new socket, and the roll's resent frame is not answered twice.

// boxV2Order records the order of the collection's steps.
type boxV2Order struct {
	mu    sync.Mutex
	steps []string
}

func (o *boxV2Order) add(step string) { o.mu.Lock(); o.steps = append(o.steps, step); o.mu.Unlock() }
func (o *boxV2Order) get() []string {
	o.mu.Lock()
	defer o.mu.Unlock()
	return slices.Clone(o.steps)
}

// boxV2Sampler is boxFixtures' sampler with its htop window and df recorded.
func boxV2Sampler(t *testing.T, o *boxV2Order) BoxSampler {
	t.Helper()
	_, s := boxFixtures(t)
	s.CPUWait = func(context.Context, time.Duration) error { o.add("htop"); return nil }
	s.DF = func(context.Context) ([]byte, error) { o.add("df"); return []byte(boxFixDF), nil }
	return s
}

// boxV2TopDirs writes a top-dirs.json of one dir, stamped at.
func boxV2TopDirs(t *testing.T, path, dir string, at time.Time) BoxTopDirs {
	t.Helper()
	top := BoxTopDirs{TopDirs: []store.BoxDir{{Path: dir, Mount: "/", SizeKB: 4096}}, TopDirsAt: at.UTC()}
	if err := writeJSONAtomic(path, top); err != nil {
		t.Fatal(err)
	}
	return top
}

// boxV2FreshDu is a BoxFreshDu in a temp dir with nice and ionice found.
func boxV2FreshDu(t *testing.T, run func(ctx context.Context, argv []string) error) *BoxFreshDu {
	t.Helper()
	return &BoxFreshDu{Dir: t.TempDir(), Spool: "/opt/spool", LookPath: func(f string) (string, error) { return "/usr/bin/" + f, nil }, Run: run}
}

// RED CONTROLS: (1) serve the cached top-dirs.json without running du-cache
// --force (skip BoxDu.Refresh in collectV2): the put carries the stale
// /old dir and the test fails; (2) run the du before Collect: the order is
// du, htop, df and the test fails.
func TestBoxSampleV2FreshDuAfterHeader(t *testing.T) {
	h := newBoxSampleHub(t)
	o := &boxV2Order{}
	fresh := time.Date(2026, 11, 30, 9, 0, 0, 0, time.UTC)
	var argv []string
	du := boxV2FreshDu(t, nil)
	boxV2TopDirs(t, du.TopDirsPath(), "/old", fresh.Add(-time.Hour)) // the cron's cache, an hour old
	du.Run = func(_ context.Context, a []string) error {
		o.add("du")
		argv = a
		boxV2TopDirs(t, du.TopDirsPath(), "/fresh", fresh)
		return nil
	}
	c, _ := boxSampleSession(t, h, boxV2Sampler(t, o), &boxClock{t: time.Unix(1700000000, 0)}, du)
	if hl := <-h.hello; !slices.Contains(hl.Features, wire.FeatureBoxLiveV2) {
		t.Fatalf("role=box hello features %v lack %q", hl.Features, wire.FeatureBoxLiveV2)
	}
	h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}
	l := boxPutLane(t, h.nextPut(t))
	boxSampleIdle(t, c)
	if got := o.get(); !reflect.DeepEqual(got, []string{"htop", "df", "du"}) {
		t.Fatalf("collection order %v, want htop and df before du", got)
	}
	if l.Snapshot == nil || len(l.Snapshot.TopDirs) != 1 || l.Snapshot.TopDirs[0].Path != "/fresh" ||
		l.Snapshot.TopDirsAt == nil || !l.Snapshot.TopDirsAt.Equal(fresh) {
		t.Fatalf("put snapshot %+v, want the fresh du's /fresh at %s (not the cached /old)", l.Snapshot, fresh)
	}
	d := du.Dir
	want := []string{"nice", "-n", "19", "ionice", "-c", "3", "/opt/spool", "box-stats", "du-cache", "--force",
		"--out", d + "/top-dirs.json", "--cursor", d + "/du-cursor.json", "--lock", d + "/du.lock", "--timeout", "30s", "--bucket-timeout", "5s"}
	if !reflect.DeepEqual(argv, want) {
		t.Fatalf("du argv\n got %q\nwant %q", argv, want)
	}
}

// A box without ionice (or nice): the du runs without it.
func TestBoxFreshDuArgvWithoutIonice(t *testing.T) {
	d := BoxFreshDu{Dir: "/x", Spool: "/s", LookPath: func(f string) (string, error) {
		if f == "ionice" {
			return "", errors.New("not found")
		}
		return "/usr/bin/" + f, nil
	}}
	argv, err := d.Argv()
	if err != nil || strings.Join(argv[:4], " ") != "nice -n 19 /s" || slices.Contains(argv, "ionice") {
		t.Fatalf("argv %q, %v; want nice -n 19 /s ... and no ionice", argv, err)
	}
	d.LookPath = func(string) (string, error) { return "", errors.New("not found") }
	if argv, _ = d.Argv(); argv[0] != "/s" {
		t.Fatalf("argv %q, want the spool binary first", argv)
	}
}

// The cron's scan holds du.lock when the Refresh comes: the --force run
// waits and reuses the file the cron wrote during the wait (the in-process
// du-cache of row T12a stands in for the child).
func TestBoxSampleV2ReusesCronScan(t *testing.T) {
	h := newBoxSampleHub(t)
	o := &boxV2Order{}
	cronAt := time.Date(2026, 11, 30, 9, 30, 0, 0, time.UTC)
	du := boxV2FreshDu(t, nil)
	lock, err := os.OpenFile(filepath.Join(du.Dir, "du.lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil { // #nosec G115
		t.Fatal(err)
	}
	waiting := make(chan struct{})
	var outcome BoxDuOutcome
	du.Run = func(ctx context.Context, _ []string) error {
		c := BoxDuCache{Out: du.TopDirsPath(), Lock: filepath.Join(du.Dir, "du.lock"), Force: true, LockPoll: time.Millisecond,
			Walker: BoxDuWalker{Mounts: []string{t.TempDir()}}, OnLockWait: func() { close(waiting) }}
		var err error
		outcome, err = c.Run(ctx)
		return err
	}
	c, _ := boxSampleSession(t, h, boxV2Sampler(t, o), &boxClock{t: time.Unix(1700000000, 0)}, du)
	h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}
	<-waiting // the Refresh's du waits on the cron's lock
	boxV2TopDirs(t, du.TopDirsPath(), "/cron", cronAt)
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_UN); err != nil { // #nosec G115
		t.Fatal(err)
	}
	l := boxPutLane(t, h.nextPut(t))
	boxSampleIdle(t, c)
	if outcome != BoxDuReused || l.Snapshot == nil || len(l.Snapshot.TopDirs) != 1 || l.Snapshot.TopDirs[0].Path != "/cron" ||
		!l.Snapshot.TopDirsAt.Equal(cronAt) {
		t.Fatalf("outcome %q snapshot %+v, want reused and the cron's /cron at %s", outcome, l.Snapshot, cronAt)
	}
}

// A du that leaves no or a broken top-dirs.json: the put still carries the
// htop header and df, with no top dirs.
func TestBoxSampleV2MissingTopDirs(t *testing.T) {
	for name, body := range map[string]string{"missing": "", "corrupt": "{not json"} {
		t.Run(name, func(t *testing.T) {
			h := newBoxSampleHub(t)
			du := boxV2FreshDu(t, nil)
			du.Run = func(context.Context, []string) error {
				if body == "" {
					return nil
				}
				return os.WriteFile(du.TopDirsPath(), []byte(body), 0o600)
			}
			c, _ := boxSampleSession(t, h, boxV2Sampler(t, &boxV2Order{}), &boxClock{t: time.Unix(1700000000, 0)}, du)
			h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}
			l := boxPutLane(t, h.nextPut(t))
			boxSampleIdle(t, c)
			if l.CPUPct == nil || len(l.Disks) != 2 || l.Snapshot == nil || len(l.Snapshot.TopDirs) != 0 || l.Snapshot.TopDirsAt != nil {
				t.Fatalf("put %+v snapshot %+v, want the header, 2 disks and no top dirs", l.BoxStat, l.Snapshot)
			}
		})
	}
}

// boxRollHub is a hub that serves several sockets, each with its own ask
// channel, and tags every box_sample_put with the socket it came on.
type boxRollHub struct {
	srv  *httptest.Server
	mu   sync.Mutex
	asks []chan wire.Frame
	up   chan int
	puts chan boxRollPut
}

type boxRollPut struct {
	conn int
	f    wire.Frame
}

func newBoxRollHub(t *testing.T) *boxRollHub {
	t.Helper()
	h := &boxRollHub{up: make(chan int, 4), puts: make(chan boxRollPut, 4)}
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/ws", h.serveWS)
	mux.HandleFunc("/v1/pins", func(w http.ResponseWriter, r *http.Request) {
		wire.WriteJSON(w, http.StatusOK, wire.PinList{Pins: []wire.PinEntry{}})
	})
	h.srv = httptest.NewServer(mux)
	t.Cleanup(h.srv.Close)
	return h
}

func (h *boxRollHub) serveWS(w http.ResponseWriter, r *http.Request) {
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer conn.CloseNow() //nolint:errcheck
	ctx := r.Context()
	var hello wire.Frame
	if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-nonce-nonce"}) != nil || wsjson.Read(ctx, conn, &hello) != nil ||
		wsjson.Write(ctx, conn, wire.Frame{Type: wire.TWelcome, BoxID: hello.BoxID, UploadToken: "tok",
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
		return
	}
	h.mu.Lock()
	n, ask := len(h.asks), make(chan wire.Frame, 4)
	h.asks = append(h.asks, ask)
	h.mu.Unlock()
	h.up <- n
	go func() {
		for f := range ask {
			if wsjson.Write(ctx, conn, f) != nil {
				return
			}
		}
	}()
	for {
		var f wire.Frame
		if wsjson.Read(ctx, conn, &f) != nil {
			return
		}
		if f.Type == wire.TBoxSamplePut {
			h.puts <- boxRollPut{conn: n, f: f}
		}
	}
}

func (h *boxRollHub) ask(n int, f wire.Frame) {
	h.mu.Lock()
	a := h.asks[n]
	h.mu.Unlock()
	a <- f
}

// RED CONTROL: write the put on the session the frame came on (s, not
// boxLive's current one) in boxSampleAnswer: socket 0 is closed by then,
// no put arrives on socket 1 and the test fails.
func TestBoxSampleV2SocketRoll(t *testing.T) {
	h := newBoxRollHub(t)
	release, started := make(chan struct{}), make(chan struct{})
	runs := 0
	du := boxV2FreshDu(t, func(context.Context, []string) error {
		runs++
		close(started)
		<-release
		return nil
	})
	c := testClient(t)
	c.Cfg.HubURL, c.Cfg.Tenant = h.srv.URL, "t1"
	c.ReadyTimeout, c.KeepAlive, c.BoxDu = 10*time.Second, -1, du
	s := boxV2Sampler(t, &boxV2Order{})
	c.BoxSampler = &s
	old, err := c.Dial(context.Background(), wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	c.boxLive.set(old)
	h.ask(<-h.up, wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"})
	<-started // the du runs; the box rotates its socket under it
	next, err := c.Dial(context.Background(), wire.RoleBox)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(next.Close)
	c.boxLive.set(next)
	old.closeRotated()
	<-old.Done()
	h.ask(<-h.up, wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}) // the hub's hello catch-up resends it
	close(release)
	select {
	case p := <-h.puts:
		if p.conn != 1 || p.f.MsgID != "req-1" {
			t.Fatalf("put on socket %d msg_id %q, want req-1 on the new socket 1", p.conn, p.f.MsgID)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("no box_sample_put on the new socket within 10 s")
	}
	boxSampleIdle(t, c)
	boxSampleBarrierOn(t, c, func(f wire.Frame) { h.ask(1, f) }, "box-roll")
	if runs != 1 || len(h.puts) != 0 {
		t.Fatalf("du ran %d times, %d more puts; want the resent req-1 not answered again", runs, len(h.puts))
	}
}

// RED CONTROL: drop the `req == g.req` case in boxSampleAccept: the resent
// req-1 past the guard is collected again and a second put comes back.
func TestBoxSampleV2DuplicateReq(t *testing.T) {
	h := newBoxSampleHub(t)
	k := &boxClock{t: time.Unix(1700000000, 0)}
	c, _ := boxSampleSession(t, h, boxV2Sampler(t, &boxV2Order{}), k, nil)
	h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}
	h.nextPut(t)
	boxSampleIdle(t, c)
	k.add(2 * time.Minute) // past the 60 s guard: only the duplicate check stands
	h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-1"}
	boxSampleBarrier(t, h, c, "box-dup")
	h.ask <- wire.Frame{Type: wire.TBoxSample, MsgID: "req-2"}
	if f := h.nextPut(t); f.MsgID != "req-2" {
		t.Fatalf("put %q, want req-2 (the resent req-1 was answered again)", f.MsgID)
	}
}

// boxSampleBarrierOn is boxSampleBarrier for any hub: send writes a frame.
func boxSampleBarrierOn(t *testing.T, c *Client, send func(wire.Frame), tag string) {
	t.Helper()
	send(wire.Frame{Type: wire.TRoster, Roster: map[string][]string{tag: {"c-123"}}})
	for end := time.Now().Add(10 * time.Second); c.loadRoster()[tag] == nil; time.Sleep(time.Millisecond) {
		if time.Now().After(end) {
			t.Fatalf("roster frame %s not handled within 10 s", tag)
		}
	}
}

// The live defaults: the child runs and its failure carries its output; no
// box-stats dir runs nothing; no Spool is this binary.
func TestBoxFreshDuDefaults(t *testing.T) {
	if err := runBoxDu(context.Background(), []string{"true"}); err != nil {
		t.Fatalf("runBoxDu(true) = %v", err)
	}
	if err := runBoxDu(context.Background(), []string{"sh", "-c", "echo lock-held; exit 3"}); err == nil || !strings.Contains(err.Error(), "lock-held") {
		t.Fatalf("runBoxDu(exit 3) = %v, want its output in the error", err)
	}
	if _, err := (BoxFreshDu{}).Refresh(context.Background()); err == nil {
		t.Fatal("Refresh with no dir ran")
	}
	exe, _ := os.Executable()
	if argv, err := (BoxFreshDu{Dir: "/x"}).Argv(); err != nil || !slices.Contains(argv, exe) {
		t.Fatalf("argv %q, %v; want this binary %s", argv, err, exe)
	}
	d := BoxFreshDu{Dir: t.TempDir(), Run: func(context.Context, []string) error { return errors.New("killed") }}
	if _, err := d.Refresh(context.Background()); err == nil || !strings.Contains(err.Error(), "killed") {
		t.Fatalf("Refresh of a failed child = %v", err)
	}
}
