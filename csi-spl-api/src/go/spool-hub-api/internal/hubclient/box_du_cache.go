package hubclient

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// `spool box-stats du-cache` (spec 071 8.4.1, SPL-6318 row T12a): one du
// walk (box_du.go) behind a lock and a cache age, shared by the 5-minute
// cron (Step B: --lock-nonblock --max-age 15m) and the Refresh handler of
// row T14 (--force). Its files, all in $SPL_VAR_APP_DIR/box-stats/:
//
//	top-dirs.json  the newest BoxTopDirs, replaced atomically, mode 0644
//	du-cursor.json where a capped run stopped (BoxDuCursor), gone after a full one
//	du.lock        flock(2), one walk per box at a time
//
// The rules, in order:
//  1. without --force, a top-dirs.json younger than --max-age is fresh:
//     nothing runs;
//  2. --lock-nonblock and a held lock: nothing runs;
//  3. otherwise the lock is waited on, inside --timeout; a top-dirs.json
//     written at or after the wait began (the walk that held the lock) is
//     reused, not walked twice;
//  4. the walk starts from that file's dirs (the prior largest first) and
//     the cursor, and its total cap is what is left of --timeout.

// BoxDuCache is one du-cache run.
type BoxDuCache struct {
	Out        string        // top-dirs.json (required)
	Cursor     string        // du-cursor.json; "" = no cursor
	Lock       string        // du.lock; "" = no lock
	MaxAge     time.Duration // 0 = never fresh
	Force      bool          // skip the age check (a Refresh click)
	NonBlock   bool          // a held lock: return at once
	Walker     BoxDuWalker   // Mounts, Timeout, BucketTimeout and the test knobs; Prior and Cursor are read here
	LockPoll   time.Duration // the wait's poll; default 100 ms
	Mounts     func(ctx context.Context) []string
	OnLockWait func() // test hook: called once when the lock is found held
}

// BoxDuOutcome says what a run did.
type BoxDuOutcome string

// The outcomes of a du-cache run.
const (
	BoxDuWalked BoxDuOutcome = "walked" // a walk wrote top-dirs.json
	BoxDuFresh  BoxDuOutcome = "fresh"  // rule 1
	BoxDuLocked BoxDuOutcome = "locked" // rule 2
	BoxDuReused BoxDuOutcome = "reused" // rule 3
)

// errBoxDuLockWait is a lock still held when --timeout ran out.
var errBoxDuLockWait = errors.New("du-cache: du.lock still held at the timeout")

// Run applies the rules and, when they say so, walks and writes the files.
func (c BoxDuCache) Run(ctx context.Context) (BoxDuOutcome, error) {
	if c.Out == "" {
		return "", errors.New("du-cache: no out file")
	}
	if err := os.MkdirAll(filepath.Dir(c.Out), 0o755); err != nil { // #nosec G301 -- the box-stats dir, read by the cron
		return "", fmt.Errorf("du-cache: %w", err)
	}
	w := c.Walker
	start, total := w.now(), orDur(w.Timeout, BoxDuTimeout)
	if !c.Force && c.fresh(start) {
		return BoxDuFresh, nil
	}
	ctx, cancel := context.WithTimeout(ctx, total)
	defer cancel()
	before, _ := os.Stat(c.Out)
	unlock, waited, err := c.lock(ctx)
	if err != nil || unlock == nil {
		if err == nil {
			return BoxDuLocked, nil
		}
		return "", err
	}
	defer unlock()
	if waited && c.writtenSince(before) {
		return BoxDuReused, nil
	}
	if prior, err := ReadBoxTopDirs(c.Out); err == nil {
		w.Prior = prior.TopDirs
	}
	w.Cursor = readBoxDuCursor(c.Cursor)
	if c.Mounts != nil && w.Mounts == nil {
		w.Mounts = c.Mounts(ctx)
	}
	w.Timeout = max(start.Add(total).Sub(w.now()), time.Nanosecond) // the lock wait spent the rest
	top, cur := w.Walk(ctx)
	if err := writeJSONAtomic(c.Out, top); err != nil {
		return "", err
	}
	return BoxDuWalked, c.writeCursor(cur)
}

// fresh is rule 1: top-dirs.json is younger than MaxAge.
func (c BoxDuCache) fresh(now time.Time) bool {
	if c.MaxAge <= 0 {
		return false
	}
	fi, err := os.Stat(c.Out)
	return err == nil && now.Sub(fi.ModTime()) < c.MaxAge
}

// writtenSince is rule 3: top-dirs.json was written since before (its
// stat when the wait began, nil = none then). A new file or a new inode
// (writeJSONAtomic renames) or mtime says so; a wall-clock compare would
// not, as the kernel stamps mtime from a coarse clock that lags time.Now.
func (c BoxDuCache) writtenSince(before os.FileInfo) bool {
	fi, err := os.Stat(c.Out)
	if err != nil {
		return false
	}
	return before == nil || !os.SameFile(before, fi) || !fi.ModTime().Equal(before.ModTime())
}

// lock takes du.lock. A nil unlock with no error is rule 2; waited says
// the lock was held when first tried.
func (c BoxDuCache) lock(ctx context.Context) (unlock func(), waited bool, err error) {
	if c.Lock == "" {
		return func() {}, false, nil
	}
	f, err := os.OpenFile(c.Lock, os.O_CREATE|os.O_RDWR, 0o644) // #nosec G302 G304 -- the box's own du.lock, read by its cron and handler
	if err != nil {
		return nil, false, fmt.Errorf("du-cache: %w", err)
	}
	poll := orDur(c.LockPoll, 100*time.Millisecond)
	for {
		err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) // #nosec G115 -- a small fd
		if err == nil {
			return func() { _ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN); _ = f.Close() }, waited, nil // #nosec G115
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) {
			_ = f.Close()
			return nil, false, fmt.Errorf("du-cache: flock: %w", err)
		}
		if c.NonBlock {
			_ = f.Close()
			return nil, true, nil
		}
		if !waited && c.OnLockWait != nil {
			c.OnLockWait()
		}
		waited = true
		select {
		case <-ctx.Done():
			_ = f.Close()
			return nil, true, errBoxDuLockWait
		case <-time.After(poll):
		}
	}
}

// writeCursor keeps the cursor of a capped run and removes a spent one.
func (c BoxDuCache) writeCursor(cur BoxDuCursor) error {
	if c.Cursor == "" {
		return nil
	}
	if len(cur.Mounts) == 0 {
		if err := os.Remove(c.Cursor); err != nil && !errors.Is(err, os.ErrNotExist) {
			return fmt.Errorf("du-cache: %w", err)
		}
		return nil
	}
	return writeJSONAtomic(c.Cursor, cur)
}

// Attach puts the du part on a snapshot (spec 8.6.1).
func (t BoxTopDirs) Attach(s *store.BoxSnapshot) {
	at := t.TopDirsAt.UTC()
	s.TopDirs, s.TopDirsAt = t.TopDirs, &at
	s.TopDirsPartial, s.TopDirsUnvisited, s.TopDirsUnreadable = t.TopDirsPartial, t.TopDirsUnvisited, t.TopDirsUnreadable
}

// ReadBoxTopDirs reads a top-dirs.json.
func ReadBoxTopDirs(path string) (BoxTopDirs, error) {
	var t BoxTopDirs
	raw, err := os.ReadFile(path) // #nosec G304 -- the box's own top-dirs.json
	if err != nil {
		return t, err
	}
	if err := json.Unmarshal(raw, &t); err != nil {
		return BoxTopDirs{}, fmt.Errorf("top-dirs: %w", err)
	}
	return t, nil
}

// readBoxDuCursor reads a du-cursor.json; a missing or broken one is empty.
func readBoxDuCursor(path string) BoxDuCursor {
	var cur BoxDuCursor
	if path == "" {
		return cur
	}
	if raw, err := os.ReadFile(path); err == nil { // #nosec G304 -- the box's own du-cursor.json
		if json.Unmarshal(raw, &cur) != nil {
			return BoxDuCursor{}
		}
	}
	return cur
}

// writeJSONAtomic replaces path with v's JSON, mode 0644, by a rename.
func writeJSONAtomic(path string, v any) error {
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+".*")
	if err != nil {
		return fmt.Errorf("du-cache: %w", err)
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(append(raw, '\n')); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("du-cache: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("du-cache: %w", err)
	}
	if err := os.Chmod(tmp.Name(), 0o644); err != nil { // #nosec G302 -- read by the box's cron and handler
		return fmt.Errorf("du-cache: %w", err)
	}
	return os.Rename(tmp.Name(), path)
}
