package hubclient

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The du walker of spec 071 8.3.2 (SPL-6318 row T12a). GNU du parity of the
// sizes is csi-spl-orc/src/bash/tests/box-du-parity.tst.sh, through
// TestBoxDuParityOut; these tests prove the rest of 8.8.1's row: the depth-2
// buckets and their top 10, hardlinks once, symlinks not followed, the -x
// boundary, the scan order and cursor, both caps, the unreadable count, the
// home redaction and the du-cache rules.

// duTempDir is a per-test dir outside /home: the walker rewrites the user
// segment of every kept path under /home to uid-<n> (spec 8.7.2), and CI's
// TMPDIR lies in the runner's home, so a t.TempDir there comes back redacted.
func duTempDir(t *testing.T) string {
	t.Helper()
	if !strings.HasPrefix(filepath.Clean(os.TempDir())+"/", duHome) {
		return t.TempDir()
	}
	d, err := os.MkdirTemp("/tmp", "box-du-test-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(d) })
	return d
}

// duClock is a test clock the entry hook moves.
type duClock struct{ t time.Time }

func (c *duClock) now() time.Time { return c.t }

// duTree writes files of n KiB of data under root: path -> KiB.
func duTree(t *testing.T, root string, files map[string]int) {
	t.Helper()
	for p, kb := range files {
		full := filepath.Join(root, p)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if kb < 0 { // a bare directory
			if err := os.MkdirAll(full, 0o755); err != nil {
				t.Fatal(err)
			}
			continue
		}
		if err := os.WriteFile(full, []byte(strings.Repeat("x", kb*1024)), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

// duSizes is the walk's bucket -> KiB, every bucket it reached.
func duSizes(res boxDuResult) map[string]int64 {
	out := map[string]int64{}
	for _, s := range res.sized {
		out[s.b.shown] = (s.blocks + 1) / 2
	}
	return out
}

func duShown(res boxDuResult) []string {
	out := []string{}
	for _, s := range res.sized {
		out = append(out, s.b.shown)
	}
	return out
}

func TestBoxDuBucketsHardlinksSymlinksAndBoundary(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"a/one/f": 64, "a/two/f": 64, "a/three/sub/g": 8, "leaf/f": 16,
		"top-file": 32, "other/dev/big": 512, "far/away/big": 256})
	if err := os.Link(filepath.Join(m, "a/two/f"), filepath.Join(m, "a/two/f-link")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(m, "far/away/big"), filepath.Join(m, "a/one/to-big")); err != nil {
		t.Fatal(err)
	}
	other := filepath.Join(m, "other", "dev")
	w := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent", Dev: func(fi os.FileInfo) uint64 {
		if st := fi.Sys().(*syscall.Stat_t); st.Ino == duIno(t, other) {
			return 99 // another filesystem: as du -x, never counted
		}
		return 1
	}}
	res := w.walkAll(context.Background())
	got := duSizes(res)
	// depth 2, or depth 1 with no subdirectory on the mount's device
	for _, want := range []string{"a/one", "a/two", "a/three", "leaf", "other", "far/away"} {
		if _, ok := got[filepath.Join(m, want)]; !ok {
			t.Errorf("bucket %s missing: %v", want, got)
		}
	}
	if len(got) != 6 || got[filepath.Join(m, "a/three")] < 8 {
		t.Errorf("want 6 buckets, a/three with its sub/g: %v", got)
	}
	if got[filepath.Join(m, "other")] >= 512 {
		t.Errorf("-x: %s lies on another device and was counted: %v", other, got)
	}
	one, two := got[filepath.Join(m, "a/one")], got[filepath.Join(m, "a/two")]
	// a symlink's own block counts, as in du (ext4 gives a long target 4 KiB,
	// tmpfs none): bound each bucket below its double count, not one == two
	if one < 64 || one >= 64+256 || two < 64 || two >= 2*64 {
		t.Errorf("hardlink counted twice or symlink followed: a/one %d KiB (a symlink), a/two %d KiB (a hardlink pair)", one, two)
	}
	if res.unvisited != 0 || res.unreadable != 0 {
		t.Errorf("unvisited %d unreadable %d, want 0", res.unvisited, res.unreadable)
	}
}

func duIno(t *testing.T, p string) uint64 {
	t.Helper()
	fi, err := os.Lstat(p)
	if err != nil {
		return 0
	}
	return fi.Sys().(*syscall.Stat_t).Ino
}

func TestBoxDuTopTenOrdering(t *testing.T) {
	m := duTempDir(t)
	files := map[string]int{}
	for i := 1; i <= 12; i++ {
		files[filepath.Join("d", "b"+strconv.Itoa(100+i), "f")] = i * 8
	}
	files["d/tie-a/f"], files["d/tie-b/f"] = 200, 200
	duTree(t, m, files)
	top, cur := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent"}.Walk(context.Background())
	if len(top.TopDirs) != store.BoxTopDirsMax || top.TopDirsPartial || len(cur.Mounts) != 0 {
		t.Fatalf("want 10 dirs, complete, no cursor: %+v %+v", top, cur)
	}
	want := []string{"tie-a", "tie-b", "b112", "b111", "b110", "b109", "b108", "b107", "b106", "b105"}
	for i, d := range top.TopDirs {
		if d.Path != filepath.Join(m, "d", want[i]) || d.Mount != m || d.Partial {
			t.Errorf("top %d: %+v, want %s", i, d, want[i])
		}
		if i > 0 && d.SizeKB > top.TopDirs[i-1].SizeKB {
			t.Errorf("top %d is bigger than top %d", i, i-1)
		}
	}
	if top.TopDirsAt.IsZero() {
		t.Error("top_dirs_at not set")
	}
}

// duTwoMounts is two mounts of three buckets each: m1/x/{a,b,c}, m2/y/{a,b,c}.
func duTwoMounts(t *testing.T) (m1, m2 string) {
	m1, m2 = duTempDir(t), duTempDir(t)
	for _, m := range []string{m1, m2} {
		duTree(t, m, map[string]int{"x/a/f": 4, "x/b/f": 4, "x/c/f": 4})
	}
	return m1, m2
}

func TestBoxDuOrderPriorThenRoundRobinFromCursor(t *testing.T) {
	m1, m2 := duTwoMounts(t)
	p := func(m, b string) string { return filepath.Join(m, "x", b) }
	w := BoxDuWalker{Mounts: []string{m1, m2}, Passwd: "/nonexistent",
		Prior:  []store.BoxDir{{Path: p(m2, "c"), SizeKB: 5}, {Path: p(m1, "b"), SizeKB: 900}, {Path: "/gone", SizeKB: 999}},
		Cursor: BoxDuCursor{Mounts: map[string]string{m1: p(m1, "b")}}}
	got := duShown(w.walkAll(context.Background()))
	want := []string{p(m1, "b"), p(m2, "c"), // the prior largest first, by prior size; a gone one is skipped
		p(m1, "c"), p(m2, "a"), p(m1, "a"), p(m2, "b")} // round-robin; m1 starts after its cursor and wraps
	if strings.Join(got, " ") != strings.Join(want, " ") {
		t.Errorf("order:\n got %v\nwant %v", got, want)
	}
}

func TestBoxDuBucketCapKeepsPartialSize(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/slow/f1": 8, "x/slow/f2": 8, "x/slow/f3": 8, "x/fast/f": 8})
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	w := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent", Now: clk.now, OnEntry: func(p string) {
		if strings.Contains(p, "/slow/") {
			clk.t = clk.t.Add(BoxDuBucketTimeout) // the first slow entry spends the bucket's 5 s
		}
	}}
	top, _ := w.Walk(context.Background())
	byPath := map[string]store.BoxDir{}
	for _, d := range top.TopDirs {
		byPath[filepath.Base(d.Path)] = d
	}
	slow, fast := byPath["slow"], byPath["fast"]
	if !slow.Partial || slow.SizeKB < 8 || slow.SizeKB >= 24 {
		t.Errorf("capped bucket: %+v, want partial with one file counted", slow)
	}
	if fast.Partial || fast.SizeKB < 8 {
		t.Errorf("next bucket: %+v, want complete", fast)
	}
	if !top.TopDirsPartial || top.TopDirsUnvisited != 0 {
		t.Errorf("top_dirs_partial %v unvisited %d, want true 0", top.TopDirsPartial, top.TopDirsUnvisited)
	}
}

// TestBoxDuTotalCapMarksUnvisited is 8.8.1 red control (3): the 30 s cap
// ends the run between buckets, no bucket is capped, and the run still says
// top_dirs_partial because buckets were left unvisited.
func TestBoxDuTotalCapMarksUnvisited(t *testing.T) {
	m1, m2 := duTwoMounts(t)
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	w := BoxDuWalker{Mounts: []string{m1, m2}, Passwd: "/nonexistent", Now: clk.now,
		BucketTimeout: time.Hour, OnEntry: func(string) { clk.t = clk.t.Add(BoxDuTimeout) }}
	top, cur := w.Walk(context.Background())
	if len(top.TopDirs) != 1 || top.TopDirs[0].Partial {
		t.Fatalf("want one complete bucket before the cap: %+v", top.TopDirs)
	}
	if top.TopDirsUnvisited != 5 || !top.TopDirsPartial {
		t.Errorf("top_dirs_unvisited %d top_dirs_partial %v, want 5 true", top.TopDirsUnvisited, top.TopDirsPartial)
	}
	if cur.Mounts[m1] != filepath.Join(m1, "x", "a") || len(cur.Mounts) != 1 {
		t.Errorf("cursor %v, want m1 at x/a", cur.Mounts)
	}
}

// TestBoxDuCursorCoversEveryBucket runs one bucket per capped run: the
// cursor carries the round-robin on, so six runs visit all six buckets.
func TestBoxDuCursorCoversEveryBucket(t *testing.T) {
	m1, m2 := duTwoMounts(t)
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	seen := map[string]int{}
	cur := BoxDuCursor{}
	for run := 0; run < 6; run++ {
		w := BoxDuWalker{Mounts: []string{m1, m2}, Passwd: "/nonexistent", Now: clk.now, Cursor: cur,
			BucketTimeout: time.Hour, OnEntry: func(string) { clk.t = clk.t.Add(BoxDuTimeout) }}
		var top BoxTopDirs
		top, cur = w.Walk(context.Background())
		for _, d := range top.TopDirs {
			seen[d.Path]++
		}
	}
	if len(seen) != 6 {
		t.Errorf("six capped runs visited %d buckets, want all 6: %v", len(seen), seen)
	}
	for p, n := range seen {
		if n != 1 {
			t.Errorf("%s visited %d times", p, n)
		}
	}
}

// TestBoxDuPriorPrefixCannotStarveRoundRobin is g-394's W1 (R7 of
// 5bfad14db): six equal prior buckets at the 5 s bucket cap fill the 30 s
// cap, and each run's top dirs are the next run's prior. The prior part
// stops at half the total cap, so the round-robin still runs and every
// bucket is reached within a few runs.
func TestBoxDuPriorPrefixCannotStarveRoundRobin(t *testing.T) {
	m := duTempDir(t)
	files := map[string]int{}
	for i := 0; i < 7; i++ {
		files["x/b"+strconv.Itoa(i)+"/f"] = 4
	}
	duTree(t, m, files)
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	prior := []store.BoxDir{}
	for i := 0; i < 6; i++ {
		prior = append(prior, store.BoxDir{Path: filepath.Join(m, "x", "b"+strconv.Itoa(i)), SizeKB: 4})
	}
	seen := map[string]int{}
	cur := BoxDuCursor{}
	for run := 0; run < 3; run++ {
		w := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent", Now: clk.now, Prior: prior, Cursor: cur,
			OnEntry: func(string) { clk.t = clk.t.Add(BoxDuBucketTimeout) }}
		var top BoxTopDirs
		top, cur = w.Walk(context.Background())
		prior = top.TopDirs
		for _, d := range top.TopDirs {
			seen[filepath.Base(d.Path)]++
		}
		if !top.TopDirsPartial || top.TopDirsUnvisited == 0 {
			t.Errorf("run %d: partial %v unvisited %d, want a capped run", run, top.TopDirsPartial, top.TopDirsUnvisited)
		}
	}
	if len(seen) != 7 {
		t.Errorf("three capped runs with a prior reached %d of 7 buckets: %v", len(seen), seen)
	}
}

func TestBoxDuUnreadableCountedNotFatal(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root reads every directory")
	}
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/a/f": 4, "x/a/locked/f": 4, "x/b/f": 4})
	locked := filepath.Join(m, "x/a/locked")
	if err := os.Chmod(locked, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(locked, 0o755) }) // #nosec G302 -- the test's own dir
	top, _ := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent"}.Walk(context.Background())
	if top.TopDirsUnreadable != 1 || len(top.TopDirs) != 2 {
		t.Errorf("unreadable %d dirs %d, want 1 and both buckets: %+v", top.TopDirsUnreadable, len(top.TopDirs), top)
	}
}

// TestBoxDuHomeRedaction is 8.8.1 red control (2): no login name in a
// bucket path, a mount, the cursor or the encoded JSON.
func TestBoxDuHomeRedaction(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"home/alice/.cache/f": 8, "home/bob/f": 4, "srv/x/f": 4})
	uid := strconv.Itoa(os.Getuid())
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	w := BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent", Now: clk.now, BucketTimeout: time.Hour,
		OnEntry: func(string) { clk.t = clk.t.Add(time.Second) }, Timeout: 2 * time.Second}
	top, cur := w.Walk(context.Background())
	raw, _ := json.Marshal(struct {
		T BoxTopDirs
		C BoxDuCursor
	}{top, cur})
	if strings.Contains(string(raw), "alice") || strings.Contains(string(raw), "bob") {
		t.Errorf("a login name left the walk: %s", raw)
	}
	if !strings.Contains(string(raw), filepath.Join(m, "home", "uid-"+uid)) {
		t.Errorf("want %s/home/uid-%s: %s", m, uid, raw)
	}
}

// duHome is /home/, apart from its user, so the hygiene sweep reads no
// personal home path in this file.
const duHome = "/home/"

func TestBoxDuRedactorRules(t *testing.T) {
	dir := duTempDir(t)
	passwd := filepath.Join(dir, "passwd")
	body := "root:x:0:0:root:/root:/bin/bash\nwww-data:x:33:33:www:/var/www:/usr/sbin/nologin\n" +
		"carol:x:1500:1500::/srv/people/carol:/bin/bash\nnobody:x:65534:65534::/nonexistent:/usr/sbin/nologin\nbroken\n"
	if err := os.WriteFile(passwd, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	r := newBoxDuRedactor(passwd)
	r.uid = func(p string) (uint32, bool) { return 2001, p == "/home/dave" || p == "/data/home/erin" }
	for _, c := range []struct{ in, mount, want string }{
		{duHome + "dave/.cache", "/", duHome + "uid-2001/.cache"},
		{"/home/dave", "", "/home/uid-2001"},
		{"/data/home/erin", "/data", "/data/home/uid-2001"},
		{"/srv/people/carol/src", "/srv", "/srv/people/uid-1500/src"},
		{"/home/frank", "/", "/home/uid-unknown"},
		{"/var/www/html", "/", "/var/www/html"},
		{"/root/x", "/", "/root/x"},
		{"/home", "/", "/home"},
		{"/opt/home/x", "", "/opt/home/x"},
	} {
		if got := r.redact(c.in, c.mount); got != c.want {
			t.Errorf("redact(%q, %q) = %q, want %q", c.in, c.mount, got, c.want)
		}
	}
}

func TestBoxDuMountsAndAttach(t *testing.T) {
	got := BoxDuMounts([]store.BoxDisk{{Mount: "/", TotalKB: 300000}, {Mount: "/boot/efi", TotalKB: 126976}, {Mount: "/data", TotalKB: boxDuRootMinKB}})
	if strings.Join(got, " ") != "/ /data" {
		t.Errorf("du roots %v, want / /data (256 MiB or more)", got)
	}
	at := time.Date(2026, 11, 28, 10, 0, 0, 0, time.FixedZone("x", 3600))
	s := store.BoxSnapshot{}
	BoxTopDirs{TopDirs: []store.BoxDir{{Path: "/var", Mount: "/", SizeKB: 4}}, TopDirsAt: at, TopDirsPartial: true,
		TopDirsUnvisited: 2, TopDirsUnreadable: 3}.Attach(&s)
	if len(s.TopDirs) != 1 || !s.TopDirsAt.Equal(at) || s.TopDirsAt.Location() != time.UTC || !s.TopDirsPartial ||
		s.TopDirsUnvisited != 2 || s.TopDirsUnreadable != 3 || store.CheckBoxSnapshot(s) != "" {
		t.Errorf("attach: %+v", s)
	}
}

func TestBoxDuSkipsBadPathsAndDeadMounts(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/café/f": 4, "x/ok/f": 4, "plain-file": 1})
	top, _ := BoxDuWalker{Mounts: []string{m, filepath.Join(m, "plain-file"), filepath.Join(m, "nope")}, Passwd: "/nonexistent"}.Walk(context.Background())
	if len(top.TopDirs) != 1 || filepath.Base(top.TopDirs[0].Path) != "ok" {
		t.Errorf("want only the printable-ASCII bucket of the one real mount: %+v", top.TopDirs)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	top, _ = BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent"}.Walk(ctx)
	if len(top.TopDirs) != 0 || top.TopDirsUnvisited != 2 || !top.TopDirsPartial {
		t.Errorf("a cancelled walk visits nothing and says so: %+v", top)
	}
}

// duCacheFiles is a du-cache on m with its files in a temp box-stats dir.
func duCacheFiles(t *testing.T, m string) BoxDuCache {
	d := filepath.Join(duTempDir(t), "box-stats")
	return BoxDuCache{Out: filepath.Join(d, "top-dirs.json"), Cursor: filepath.Join(d, "du-cursor.json"),
		Lock: filepath.Join(d, "du.lock"), LockPoll: time.Millisecond, Walker: BoxDuWalker{Mounts: []string{m}, Passwd: "/nonexistent"}}
}

func TestBoxDuCacheWalkFreshForce(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/a/f": 4})
	c := duCacheFiles(t, m)
	if err := os.MkdirAll(filepath.Dir(c.Out), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(c.Cursor, []byte(`{"mounts":{"/old":"/old/x"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if got, err := c.Run(context.Background()); err != nil || got != BoxDuWalked {
		t.Fatalf("first run: %v %v", got, err)
	}
	fi, err := os.Stat(c.Out)
	if err != nil || fi.Mode().Perm() != 0o644 {
		t.Fatalf("top-dirs.json: %v %v, want mode 0644", fi, err)
	}
	if _, err := os.Stat(c.Cursor); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("a full walk removes the cursor: %v", err)
	}
	top, err := ReadBoxTopDirs(c.Out)
	if err != nil || len(top.TopDirs) != 1 {
		t.Fatalf("top-dirs.json: %+v %v", top, err)
	}
	c.MaxAge = time.Hour
	if got, _ := c.Run(context.Background()); got != BoxDuFresh {
		t.Errorf("--max-age 1h on a new file: %v, want fresh", got)
	}
	c.Force = true
	if got, _ := c.Run(context.Background()); got != BoxDuWalked {
		t.Errorf("--force: %v, want walked", got)
	}
}

func TestBoxDuCacheCappedWritesCursorAndReadsPrior(t *testing.T) {
	m1, m2 := duTwoMounts(t)
	c := duCacheFiles(t, m1)
	clk := &duClock{t: time.Unix(1_800_000_000, 0)}
	c.Walker = BoxDuWalker{Passwd: "/nonexistent", Now: clk.now, BucketTimeout: time.Hour,
		OnEntry: func(string) { clk.t = clk.t.Add(BoxDuTimeout) }}
	c.Mounts = func(context.Context) []string { return []string{m1, m2} }
	if got, err := c.Run(context.Background()); err != nil || got != BoxDuWalked {
		t.Fatalf("run: %v %v", got, err)
	}
	cur := readBoxDuCursor(c.Cursor)
	if cur.Mounts[m1] != filepath.Join(m1, "x", "a") {
		t.Fatalf("cursor: %+v", cur)
	}
	if _, err := c.Run(context.Background()); err != nil { // prior m1/x/a first, then m2/x/a
		t.Fatal(err)
	}
	top, _ := ReadBoxTopDirs(c.Out)
	if len(top.TopDirs) != 1 || top.TopDirs[0].Path != filepath.Join(m1, "x", "a") {
		t.Errorf("second run starts with the prior largest: %+v", top.TopDirs)
	}
}

// duHold takes path's flock on its own open file, as another run would.
func duHold(t *testing.T, path string) *os.File {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = f.Close() })
	return f
}

func TestBoxDuCacheLockRules(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/a/f": 4})
	c := duCacheFiles(t, m)
	held := duHold(t, c.Lock)
	c.NonBlock = true
	if got, err := c.Run(context.Background()); err != nil || got != BoxDuLocked {
		t.Errorf("--lock-nonblock on a held lock: %v %v, want locked", got, err)
	}
	if _, err := os.Stat(c.Out); !errors.Is(err, os.ErrNotExist) {
		t.Error("a locked run wrote top-dirs.json")
	}
	c.NonBlock, c.Force = false, true
	c.Walker.Timeout = 20 * time.Millisecond
	if _, err := c.Run(context.Background()); !errors.Is(err, errBoxDuLockWait) {
		t.Errorf("a lock held past --timeout: %v, want errBoxDuLockWait", err)
	}
	// --force waits; the holder writes top-dirs.json and lets go: reused.
	c.Walker.Timeout = time.Minute
	c.OnLockWait = func() {
		if err := writeJSONAtomic(c.Out, BoxTopDirs{TopDirs: []store.BoxDir{{Path: "/by-holder", Mount: "/", SizeKB: 1}}}); err != nil {
			t.Error(err)
		}
		_ = held.Close()
	}
	if got, err := c.Run(context.Background()); err != nil || got != BoxDuReused {
		t.Errorf("--force behind a walk that wrote: %v %v, want reused", got, err)
	}
	if top, _ := ReadBoxTopDirs(c.Out); len(top.TopDirs) != 1 || top.TopDirs[0].Path != "/by-holder" {
		t.Errorf("the holder's file was walked over: %+v", top)
	}
}

func TestBoxDuCacheBadFiles(t *testing.T) {
	m := duTempDir(t)
	duTree(t, m, map[string]int{"x/a/f": 4})
	c := duCacheFiles(t, m)
	if err := os.MkdirAll(filepath.Dir(c.Out), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{c.Out, c.Cursor} {
		if err := os.WriteFile(p, []byte("{not json"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := ReadBoxTopDirs(c.Out); err == nil {
		t.Error("a broken top-dirs.json read as fine")
	}
	if got, err := c.Run(context.Background()); err != nil || got != BoxDuWalked {
		t.Errorf("broken files are ignored, not fatal: %v %v", got, err)
	}
	if _, err := (BoxDuCache{}).Run(context.Background()); err == nil {
		t.Error("no --out ran")
	}
	c.Lock = filepath.Join(m, "x", "a", "f", "lock") // a file is no directory
	if _, err := c.Run(context.Background()); err == nil {
		t.Error("an unopenable du.lock ran")
	}
}

func TestBoxDuFileErrorsAndLiveMounts(t *testing.T) {
	d := duTempDir(t)
	if err := writeJSONAtomic(filepath.Join(d, "no-dir", "x.json"), 1); err == nil {
		t.Error("a write into a missing dir succeeded")
	}
	if err := writeJSONAtomic(filepath.Join(d, "x.json"), func() {}); err == nil {
		t.Error("an unencodable value was written")
	}
	full := filepath.Join(d, "cursor-dir")
	if err := os.MkdirAll(filepath.Join(full, "kid"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := (BoxDuCache{Cursor: full}).writeCursor(BoxDuCursor{}); err == nil {
		t.Error("a cursor that cannot be removed was taken as removed")
	}
	if got := readBoxDuCursor(""); len(got.Mounts) != 0 {
		t.Errorf("no cursor file: %+v", got)
	}
	if (BoxDuCache{Out: filepath.Join(d, "none.json")}).writtenSince(nil) {
		t.Error("a missing top-dirs.json read as written")
	}
	if _, ok := lstatUID(filepath.Join(d, "none")); ok {
		t.Error("lstat of a missing path gave a uid")
	}
	for _, m := range BoxDuLiveMounts(context.Background()) { // the live box's df, as du-cache runs it
		if !strings.HasPrefix(m, "/") {
			t.Errorf("live du root %q is not absolute", m)
		}
	}
}

// TestBoxDuParityOut is the Go half of box-du-parity.tst.sh: with
// BOX_DU_PARITY_OUT set it walks BOX_DU_PARITY_ROOT with no caps and writes
// every bucket's KiB there as {path: kb}. Without it: skipped.
func TestBoxDuParityOut(t *testing.T) {
	out := os.Getenv("BOX_DU_PARITY_OUT")
	if out == "" {
		t.Skip("run by csi-spl-orc/src/bash/tests/box-du-parity.tst.sh")
	}
	res := BoxDuWalker{Mounts: []string{os.Getenv("BOX_DU_PARITY_ROOT")}, Passwd: "/nonexistent",
		Timeout: time.Hour, BucketTimeout: time.Hour}.walkAll(context.Background())
	raw, err := json.Marshal(duSizes(res))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(out, raw, 0o600); err != nil {
		t.Fatal(err)
	}
}
