package hubclient

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The time-capped du walker of spec 071 8.3.2 (SPL-6318 row T12a): the 10
// biggest directories of a box, as `du -kx` sizes them, inside a wall-clock
// cap so a multi-million-inode data disk never holds the answer.
//
//   - The roots are the sample's mounts (8.3.1) of at least 256 MiB
//     (BoxDuMounts).
//   - A bucket is a directory 2 below a root, or 1 below when that one has
//     no subdirectory; the root itself is never one (df has its total).
//   - Sizes are du's: allocated blocks (st_blocks * 512, KiB rounded up),
//     one filesystem (the root's st_dev, as -x), symlinks never followed
//     (lstat), a hardlinked file counted once per mount by (st_dev, st_ino).
//   - Order: the previous scan's biggest buckets first, by their prior
//     size; then the rest round-robin across the mounts, lexicographic
//     within one, each mount starting after the cursor a capped run left.
//     The prior part stops at half the total cap, so it never starves the
//     round-robin (the buckets it skips are unvisited).
//   - Caps: BoxDuBucketTimeout per bucket (it keeps the KiB summed so far,
//     Partial), BoxDuTimeout for the whole run (the buckets left are
//     top_dirs_unvisited). Either sets top_dirs_partial.
//   - A directory that cannot be listed counts its own blocks and adds one
//     to top_dirs_unreadable; the walk goes on.
//   - Every path is home-redacted (boxDuRedactor) before it is kept, so the
//     cursor, top-dirs.json and the sample carry no login name.
//
// The order and the cursor use the redacted path, the only form written to
// disk. The walk runs unprivileged and is niced by its caller (8.4.1); the
// lock, the cache age and the files are box_du_cache.go.

// Spec 071 8.7.1's du caps.
const (
	BoxDuTimeout       = 30 * time.Second // BOX_DU_TIMEOUT_S
	BoxDuBucketTimeout = 5 * time.Second  // BOX_DU_BUCKET_TIMEOUT_S
)

// boxDuRootMinKB is the smallest mount du scans (256 MiB, spec 8.3.2).
const boxDuRootMinKB = 262144

// BoxTopDirs is the du part of a snapshot, the body of top-dirs.json.
type BoxTopDirs struct {
	TopDirs           []store.BoxDir `json:"top_dirs"`
	TopDirsAt         time.Time      `json:"top_dirs_at"`
	TopDirsPartial    bool           `json:"top_dirs_partial,omitempty"`
	TopDirsUnvisited  int            `json:"top_dirs_unvisited,omitempty"`
	TopDirsUnreadable int            `json:"top_dirs_unreadable,omitempty"`
}

// BoxDuCursor is du-cursor.json: per (redacted) mount, the (redacted) path
// of the last bucket a capped run walked in its round-robin, and the mount
// the next round-robin starts with (the one after the last walked), so a
// cap shorter than one bucket per mount still reaches every mount. Empty
// after a run that visited every bucket.
type BoxDuCursor struct {
	Mounts map[string]string `json:"mounts,omitempty"`
	Next   string            `json:"next,omitempty"`
}

// BoxDuWalker walks the mounts once. The zero value of each knob is the
// live box's; the tests set a clock, a device map and an entry hook.
type BoxDuWalker struct {
	Mounts        []string                 // the roots, in order
	Timeout       time.Duration            // default BoxDuTimeout
	BucketTimeout time.Duration            // default BoxDuBucketTimeout
	Prior         []store.BoxDir           // the previous scan's top dirs
	Cursor        BoxDuCursor              // where the previous capped run stopped
	Passwd        string                   // default /etc/passwd
	Now           func() time.Time         // default time.Now
	Dev           func(os.FileInfo) uint64 // default st_dev
	OnEntry       func(path string)        // test hook, after each entry is counted
}

// boxDuBucket is one bucket: its root, its real and its redacted path.
type boxDuBucket struct {
	mount, path, shown string
}

// boxDuEntry is one lstat-ed path.
type boxDuEntry struct {
	path string
	fi   os.FileInfo
}

// boxDuSized is one walked bucket.
type boxDuSized struct {
	b       boxDuBucket
	blocks  int64 // 512-byte blocks
	partial bool
}

// boxDuRun is one walk's state.
type boxDuRun struct {
	w          BoxDuWalker
	red        boxDuRedactor
	deadline   time.Time
	seen       map[[2]uint64]bool // the hardlinks of the current mount
	unreadable int
}

// boxDuResult is what one walk reached.
type boxDuResult struct {
	sized      []boxDuSized // in scan order
	unvisited  int
	cursor     BoxDuCursor
	unreadable int
}

// Walk scans the buckets inside the caps and returns the top 10 and the
// cursor to resume from. A cancelled ctx ends it as the total cap does.
func (w BoxDuWalker) Walk(ctx context.Context) (BoxTopDirs, BoxDuCursor) {
	res := w.walkAll(ctx)
	sized := append([]boxDuSized(nil), res.sized...)
	sort.SliceStable(sized, func(i, j int) bool {
		if sized[i].blocks != sized[j].blocks {
			return sized[i].blocks > sized[j].blocks
		}
		return sized[i].b.shown < sized[j].b.shown
	})
	out := BoxTopDirs{TopDirs: []store.BoxDir{}, TopDirsUnvisited: res.unvisited, TopDirsUnreadable: res.unreadable}
	for _, s := range sized {
		out.TopDirsPartial = out.TopDirsPartial || s.partial
		d := store.BoxDir{Path: s.b.shown, Mount: s.b.mount, SizeKB: (s.blocks + 1) / 2, Partial: s.partial}
		if len(out.TopDirs) < store.BoxTopDirsMax && store.CheckBoxSnapshot(store.BoxSnapshot{TopDirs: []store.BoxDir{d}}) == "" {
			out.TopDirs = append(out.TopDirs, d)
		}
	}
	if res.unvisited > 0 {
		out.TopDirsPartial = true
	}
	out.TopDirsAt = w.now().UTC()
	return out, res.cursor
}

// walkAll walks every bucket it reaches before the cap, in scan order.
// Each kept bucket's mount is already redacted.
func (w BoxDuWalker) walkAll(ctx context.Context) boxDuResult {
	r := &boxDuRun{w: w, red: newBoxDuRedactor(orDefault(w.Passwd, "/etc/passwd")),
		deadline: w.now().Add(orDur(w.Timeout, BoxDuTimeout))}
	byMount := map[string][]boxDuBucket{}
	devs := map[string]uint64{}
	for _, m := range w.Mounts {
		if bs, dev, ok := r.discover(m); ok {
			byMount[m], devs[m] = bs, dev
		}
	}
	order, rrFrom := r.order(byMount)
	priorUntil := r.deadline.Add(-orDur(w.Timeout, BoxDuTimeout) / 2)
	res, rrTo := boxDuResult{}, rrFrom // order[rrFrom:rrTo] is the round-robin walked
	seen := map[string]map[[2]uint64]bool{}
	for i := 0; i < len(order); i++ {
		if i < rrFrom && !w.now().Before(priorUntil) {
			res.unvisited += rrFrom - i // the prior part's half of the cap is spent
			i = rrFrom - 1
			continue
		}
		if ctx.Err() != nil || !w.now().Before(r.deadline) {
			res.unvisited += len(order) - i
			break
		}
		b := order[i]
		rrTo = max(rrTo, i+1)
		if seen[b.mount] == nil {
			seen[b.mount] = map[[2]uint64]bool{}
		}
		r.seen = seen[b.mount]
		blocks, partial := r.bucket(ctx, b.path, devs[b.mount])
		b.mount = r.red.redact(b.mount, "")
		res.sized = append(res.sized, boxDuSized{b: b, blocks: blocks, partial: partial})
	}
	if res.unvisited > 0 {
		res.cursor = r.cursorAt(order[rrFrom:rrTo])
	}
	res.unreadable = r.unreadable
	return res
}

// cursorAt is the cursor of a run capped after walking rr, its round-robin
// part: per mount the last bucket it walked; a mount it did not reach
// keeps the previous cursor.
func (r *boxDuRun) cursorAt(rr []boxDuBucket) BoxDuCursor {
	cur := BoxDuCursor{Mounts: map[string]string{}, Next: r.w.Cursor.Next}
	for m, p := range r.w.Cursor.Mounts {
		cur.Mounts[m] = p
	}
	for _, b := range rr {
		cur.Mounts[r.red.redact(b.mount, "")] = b.shown
	}
	if len(rr) > 0 {
		last := rr[len(rr)-1].mount
		for i, m := range r.w.Mounts {
			if m == last {
				cur.Next = r.red.redact(r.w.Mounts[(i+1)%len(r.w.Mounts)], "")
			}
		}
	}
	return cur
}

// order is the scan order: the prior top dirs by their prior size, then
// round-robin across the mounts from the cursor's next mount, each mount
// from its own cursor. rrFrom is where
// the round-robin part starts.
func (r *boxDuRun) order(byMount map[string][]boxDuBucket) (order []boxDuBucket, rrFrom int) {
	byShown := map[string]boxDuBucket{}
	for _, bs := range byMount {
		for _, b := range bs {
			byShown[b.shown] = b
		}
	}
	prior := append([]store.BoxDir(nil), r.w.Prior...)
	sort.SliceStable(prior, func(i, j int) bool { return prior[i].SizeKB > prior[j].SizeKB })
	done := map[string]bool{}
	for _, p := range prior {
		if b, ok := byShown[p.Path]; ok && !done[b.shown] {
			order, done[b.shown] = append(order, b), true
		}
	}
	rrFrom = len(order)
	queues := [][]boxDuBucket{}
	first := 0
	for i, m := range r.w.Mounts {
		if r.red.redact(m, "") == r.w.Cursor.Next {
			first = i
		}
	}
	for i := range r.w.Mounts {
		m := r.w.Mounts[(first+i)%len(r.w.Mounts)]
		queues = append(queues, rotateAfter(byMount[m], r.w.Cursor.Mounts[r.red.redact(m, "")], done))
	}
	for more := true; more; {
		more = false
		for i, q := range queues {
			if len(q) > 0 {
				order, queues[i], more = append(order, q[0]), q[1:], true
			}
		}
	}
	return order, rrFrom
}

// rotateAfter is bs (sorted by shown path) without the done ones, starting
// after the cursor and wrapping round.
func rotateAfter(bs []boxDuBucket, cursor string, done map[string]bool) []boxDuBucket {
	start := 0
	if cursor != "" {
		start = sort.Search(len(bs), func(i int) bool { return bs[i].shown > cursor })
	}
	out := []boxDuBucket{}
	for i := range bs {
		if b := bs[(start+i)%len(bs)]; !done[b.shown] {
			out = append(out, b)
		}
	}
	return out
}

// discover lists one mount's buckets, sorted by their redacted path, and
// the mount's st_dev; false when the mount cannot be read at all.
func (r *boxDuRun) discover(mount string) ([]boxDuBucket, uint64, bool) {
	fi, err := os.Lstat(mount)
	if err != nil || !fi.IsDir() {
		return nil, 0, false
	}
	dev := r.w.dev(fi)
	tops, ok := r.subdirs(mount, dev)
	if !ok {
		r.unreadable++
		return nil, dev, false
	}
	bs := []boxDuBucket{}
	for _, d1 := range tops {
		kids, _ := r.subdirs(d1, dev) // unreadable: walked as a leaf, counted there
		if len(kids) == 0 {
			kids = []string{d1}
		}
		for _, p := range kids {
			bs = append(bs, boxDuBucket{mount: mount, path: p, shown: r.red.redact(p, mount)})
		}
	}
	sort.Slice(bs, func(i, j int) bool { return bs[i].shown < bs[j].shown })
	return bs, dev, true
}

// subdirs is dir's subdirectories on dev (a symlink is not a directory).
func (r *boxDuRun) subdirs(dir string, dev uint64) ([]string, bool) {
	es, err := readDirUnsorted(dir)
	if err != nil {
		return nil, false
	}
	out := []string{}
	for _, e := range es {
		if !e.IsDir() {
			continue
		}
		if fi, err := e.Info(); err == nil && r.w.dev(fi) == dev {
			out = append(out, filepath.Join(dir, e.Name()))
		}
	}
	return out, true
}

// bucket sums one bucket's blocks, stopping at its cap: (blocks, partial).
func (r *boxDuRun) bucket(ctx context.Context, path string, dev uint64) (int64, bool) {
	fi, err := os.Lstat(path)
	if err != nil {
		return 0, false
	}
	until := r.w.now().Add(orDur(r.w.BucketTimeout, BoxDuBucketTimeout))
	if r.deadline.Before(until) {
		until = r.deadline
	}
	var blocks int64
	partial := !r.tree(ctx, boxDuEntry{path, fi}, dev, until, &blocks)
	return blocks, partial
}

// tree adds path's blocks and, for a directory, its entries'; false when
// the cap ended it.
func (r *boxDuRun) tree(ctx context.Context, e boxDuEntry, dev uint64, until time.Time, blocks *int64) bool {
	path, fi := e.path, e.fi
	if st, ok := fi.Sys().(*syscall.Stat_t); ok {
		if !fi.IsDir() && st.Nlink > 1 {
			k := [2]uint64{uint64(st.Dev), st.Ino} //nolint:unconvert // Dev is int32 on darwin
			if r.seen[k] {
				return true
			}
			r.seen[k] = true
		}
		*blocks += st.Blocks
	}
	if !fi.IsDir() {
		return true
	}
	stop := func() bool { return ctx.Err() != nil || !r.w.now().Before(until) }
	es, err := readDirUntil(path, stop)
	if err != nil {
		r.unreadable++
		return true
	}
	if stop() {
		return false // the cap fired inside a long listing
	}
	for _, de := range es {
		if ctx.Err() != nil || !r.w.now().Before(until) {
			return false
		}
		p := filepath.Join(path, de.Name())
		efi, err := de.Info()
		if err != nil || r.w.dev(efi) != dev {
			continue // gone since the listing, or another filesystem (-x)
		}
		ok := r.tree(ctx, boxDuEntry{p, efi}, dev, until, blocks)
		if r.w.OnEntry != nil {
			r.w.OnEntry(p)
		}
		if !ok {
			return false
		}
	}
	return true
}

// readDirUnsorted lists a directory in its own order (os.ReadDir sorts).
func readDirUnsorted(dir string) ([]os.DirEntry, error) {
	return readDirUntil(dir, func() bool { return false })
}

// boxDuReadBatch is how many entries one listing call reads before the
// walk checks its cap again, so a huge directory cannot outrun the cap.
const boxDuReadBatch = 1024

// readDirUntil lists a directory in batches and stops early once stop
// says so; the entries read until then are returned.
func readDirUntil(dir string, stop func() bool) ([]os.DirEntry, error) {
	f, err := os.Open(dir) // #nosec G304 -- a directory of the box's own mounts
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []os.DirEntry
	for !stop() {
		es, err := f.ReadDir(boxDuReadBatch)
		out = append(out, es...)
		if errors.Is(err, io.EOF) || (err == nil && len(es) == 0) {
			break
		}
		if err != nil {
			return out, err
		}
	}
	return out, nil
}

func (w BoxDuWalker) now() time.Time {
	if w.Now != nil {
		return w.Now()
	}
	return time.Now()
}

func (w BoxDuWalker) dev(fi os.FileInfo) uint64 {
	if w.Dev != nil {
		return w.Dev(fi)
	}
	if st, ok := fi.Sys().(*syscall.Stat_t); ok {
		return uint64(st.Dev) //nolint:unconvert // Dev is int32 on darwin
	}
	return 0
}

func orDur(v, def time.Duration) time.Duration {
	if v <= 0 {
		return def
	}
	return v
}

// BoxDuLiveMounts are the live box's du roots: its sample mounts (df under
// its 3 s cap and the mount rule) of 256 MiB or more.
func BoxDuLiveMounts(ctx context.Context) []string {
	return BoxDuMounts(BoxSampler{}.disks(ctx))
}

// BoxDuMounts are the du roots among a sample's disks: 256 MiB or more.
func BoxDuMounts(disks []store.BoxDisk) []string {
	out := []string{}
	for _, d := range disks {
		if d.TotalKB >= boxDuRootMinKB {
			out = append(out, d.Mount)
		}
	}
	return out
}

// boxDuRedactor rewrites the login name of a home directory in a path to
// uid-<st_uid> (spec 8.7.2 layer 1): a home of /etc/passwd (a login
// account: uid 1000 or more, not nobody), /home/<name> and
// <mount>/home/<name>. The st_uid is the home directory's; when it cannot
// be read, the passwd uid, else uid-unknown.
type boxDuRedactor struct {
	homes map[string]uint32 // passwd home -> uid
	uid   func(path string) (uint32, bool)
}

// boxDuLoginUIDMin is login.defs' UID_MIN; boxDuNobody is nobody's uid.
const (
	boxDuLoginUIDMin = 1000
	boxDuNobody      = 65534
)

func newBoxDuRedactor(passwd string) boxDuRedactor {
	r := boxDuRedactor{homes: map[string]uint32{}, uid: lstatUID}
	raw, err := os.ReadFile(passwd) // #nosec G304 -- /etc/passwd or a test fixture
	if err != nil {
		return r
	}
	for _, line := range strings.Split(string(raw), "\n") {
		f := strings.Split(line, ":")
		if len(f) < 7 || len(f[5]) < 2 || !strings.HasPrefix(f[5], "/") {
			continue
		}
		uid, err := strconv.ParseUint(f[2], 10, 32)
		if err != nil || uid < boxDuLoginUIDMin || uid == boxDuNobody {
			continue
		}
		r.homes[filepath.Clean(f[5])] = uint32(uid)
	}
	return r
}

// redact is p with its home's last segment replaced; mount is the root p
// lies under ("" = the passwd homes and /home/<name> only).
func (r boxDuRedactor) redact(p, mount string) string {
	home := r.home(p, mount)
	if home == "" {
		return p
	}
	id := "uid-unknown"
	if u, ok := r.uid(home); ok {
		id = "uid-" + strconv.FormatUint(uint64(u), 10)
	} else if u, ok := r.homes[home]; ok {
		id = "uid-" + strconv.FormatUint(uint64(u), 10)
	}
	return filepath.Dir(home) + "/" + id + p[len(home):]
}

// home is the home directory p lies in, or is; "" = none.
func (r boxDuRedactor) home(p, mount string) string {
	best := ""
	for h := range r.homes {
		if (p == h || strings.HasPrefix(p, h+"/")) && len(h) > len(best) {
			best = h
		}
	}
	if best != "" {
		return best
	}
	bases := []string{"/home"}
	if m := strings.TrimSuffix(mount, "/"); m != "" {
		bases = append(bases, m+"/home")
	}
	for _, base := range bases {
		if rest, ok := strings.CutPrefix(p, base+"/"); ok && rest != "" {
			return base + "/" + strings.SplitN(rest, "/", 2)[0]
		}
	}
	return ""
}

// lstatUID is lstat(path).st_uid.
func lstatUID(path string) (uint32, bool) {
	fi, err := os.Lstat(path)
	if err != nil {
		return 0, false
	}
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return 0, false
	}
	return st.Uid, true
}
