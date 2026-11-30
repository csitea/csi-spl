package hubclient

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The v2 answer to a box_sample frame (spec 071 8.4.1 step 2, SPL-6318 row
// T14). The box says FeatureBoxLiveV2 in its hello and, per frame:
//
//  1. collects the htop header and df FIRST (BoxSampler.Collect), so the du
//     walk's disk IO never skews the CPU window;
//  2. then runs a fresh du as a low-priority child process:
//     `nice -n 19 ionice -c 3 spool box-stats du-cache --force ...` (30 s
//     cap), the same du.lock / top-dirs.json / du-cursor.json path as the
//     cron; a held du.lock is waited on and a file the holder wrote during
//     the wait is reused (box_du_cache.go rule 3). ionice or nice missing
//     on the box: left out;
//  3. attaches top-dirs.json's top_dirs and top_dirs_at to the snapshot and
//     writes box_sample_put on the session that is current THEN, not the
//     one the frame came on: a 5-minute socket roll during the du must not
//     lose the answer (the hub holds the request on every instance).
//
// A missing or broken top-dirs.json still sends the htop header and df,
// with no top dirs. The collection runs under its own cap, not the
// session's ctx, for the same roll. The guards of row T3 stand (one in
// flight, SPOOL_BOX_SAMPLE_MIN_S); a frame for the request in flight, or
// for the one last answered (the hub's hello catch-up after a roll), is
// dropped as a duplicate.

// boxSampleAnswerCap bounds one answer: df's 3 s, the 250 ms CPU window,
// du's 30 s and the wait for a session, inside the hub's 45 s wait.
const boxSampleAnswerCap = 42 * time.Second

// boxSampleSessionWait is how long an answer waits for a live session when
// the one it would use is ending: the hub's rotateGrace.
const boxSampleSessionWait = 15 * time.Second

// BoxFreshDu runs the fresh du of a Refresh (spec 071 8.4.1 step 2).
type BoxFreshDu struct {
	Dir           string                                         // $SPL_VAR_APP_DIR/box-stats; "" = no du, no top dirs
	Spool         string                                         // the spool binary; default os.Executable()
	Timeout       time.Duration                                  // default BoxDuTimeout (30 s)
	BucketTimeout time.Duration                                  // default BoxDuBucketTimeout (5 s)
	LookPath      func(file string) (string, error)              // default exec.LookPath
	Run           func(ctx context.Context, argv []string) error // default: exec argv
}

// TopDirsPath is the du cache the answer reads.
func (d BoxFreshDu) TopDirsPath() string { return filepath.Join(d.Dir, "top-dirs.json") }

// Argv is the child's command line: nice and ionice first when the box has
// them, then `spool box-stats du-cache --force` on the shared files.
func (d BoxFreshDu) Argv() ([]string, error) {
	spool := d.Spool
	if spool == "" {
		exe, err := os.Executable()
		if err != nil {
			return nil, fmt.Errorf("box du: %w", err)
		}
		spool = exe
	}
	look := d.LookPath
	if look == nil {
		look = exec.LookPath
	}
	var argv []string
	if _, err := look("nice"); err == nil {
		argv = append(argv, "nice", "-n", "19")
	}
	if _, err := look("ionice"); err == nil {
		argv = append(argv, "ionice", "-c", "3")
	}
	return append(argv, spool, "box-stats", "du-cache", "--force",
		"--out", d.TopDirsPath(), "--cursor", filepath.Join(d.Dir, "du-cursor.json"), "--lock", filepath.Join(d.Dir, "du.lock"),
		"--timeout", orDur(d.Timeout, BoxDuTimeout).String(), "--bucket-timeout", orDur(d.BucketTimeout, BoxDuBucketTimeout).String()), nil
}

// Refresh runs the child and reads the top-dirs.json it left.
func (d BoxFreshDu) Refresh(ctx context.Context) (BoxTopDirs, error) {
	if d.Dir == "" {
		return BoxTopDirs{}, errors.New("box du: no box-stats dir ($SPL_VAR_APP_DIR is not set)")
	}
	argv, err := d.Argv()
	if err != nil {
		return BoxTopDirs{}, err
	}
	run := d.Run
	if run == nil {
		run = runBoxDu
	}
	// the child's own --timeout ends it; this cap only stops a hung one
	cctx, cancel := context.WithTimeout(ctx, orDur(d.Timeout, BoxDuTimeout)+5*time.Second)
	defer cancel()
	if err := run(cctx, argv); err != nil {
		return BoxTopDirs{}, fmt.Errorf("box du: %w", err)
	}
	return ReadBoxTopDirs(d.TopDirsPath())
}

// runBoxDu runs argv, its output discarded (du-cache prints its outcome).
func runBoxDu(ctx context.Context, argv []string) error {
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...) // #nosec G204 -- this binary and the box's own nice / ionice
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("%w: %.200s", err, out)
	}
	return nil
}

// boxSampleLane is the JSON of a v2 box_sample_put: the box_stats row and
// its snapshot, as `spool box-stats sample` prints it (spec 8.6.1).
type boxSampleLane struct {
	store.BoxStat
	Snapshot *store.BoxSnapshot `json:"snapshot,omitempty"`
}

// collectV2 is steps 1 and 2: the sample first, then the fresh du.
func (s *Session) collectV2(ctx context.Context, req string) (boxSampleLane, error) {
	got, err := s.boxSampler().Collect(ctx)
	if err != nil {
		return boxSampleLane{}, err
	}
	out := boxSampleLane{BoxStat: got.Stat, Snapshot: got.Snapshot}
	if got.Snapshot == nil || s.c.BoxDu == nil {
		return out, nil
	}
	top, err := s.c.BoxDu.Refresh(ctx)
	if err != nil {
		s.c.Log.Warn().Err(err).Str("req", req).Msg("box_sample: no fresh du; the sample goes without top dirs")
		return out, nil
	}
	top.Attach(got.Snapshot)
	return out, nil
}

// boxSampleAnswer collects one v2 sample and writes its box_sample_put on
// the session current when it is ready; one more session when that write
// fails.
func (s *Session) boxSampleAnswer(req string) {
	log := s.c.Log.With().Str("req", req).Logger()
	ctx, cancel := context.WithTimeout(context.Background(), boxSampleAnswerCap)
	defer cancel()
	got, err := s.collectV2(ctx, req)
	if err != nil {
		log.Warn().Err(err).Msg("box_sample: no sample sent")
		return
	}
	lane, err := json.Marshal(got)
	if err != nil {
		log.Warn().Err(err).Msg("box_sample: sample not encoded")
		return
	}
	f := wire.Frame{Type: wire.TBoxSamplePut, MsgID: req, Lane: lane}
	err = errors.New("no live hub session")
	var tried *Session
	for attempt := 0; attempt < 2; attempt++ {
		sess := s.c.boxLive.session(ctx, s, tried)
		if sess == nil {
			break
		}
		wctx, wcancel := context.WithTimeout(sess.ctx, boxSampleWriteTimeout)
		err = wsjson.Write(wctx, sess.conn, f)
		wcancel()
		if err == nil {
			return
		}
		tried = sess
	}
	log.Warn().Err(err).Msg("box_sample_put not sent; the hub reads this box as stale")
}

// boxLiveSess is the Client's current role=box session (holdLink and
// rotate set it), so an answer started on one socket goes out on the next.
type boxLiveSess struct {
	mu      sync.Mutex
	cur     *Session
	changed chan struct{}
}

// set makes sess the current session.
func (l *boxLiveSess) set(sess *Session) {
	l.mu.Lock()
	l.cur = sess
	if l.changed != nil {
		close(l.changed)
	}
	l.changed = make(chan struct{})
	l.mu.Unlock()
}

// session is a live session other than not: the current one, else from
// (a session holdLink never held, e.g. a test's Dial), else the next one
// set within boxSampleSessionWait; nil when none comes.
func (l *boxLiveSess) session(ctx context.Context, from, not *Session) *Session {
	t := time.NewTimer(boxSampleSessionWait)
	defer t.Stop()
	for {
		l.mu.Lock()
		if l.changed == nil {
			l.changed = make(chan struct{})
		}
		cur, changed := l.cur, l.changed
		l.mu.Unlock()
		for _, c := range []*Session{cur, from} {
			if c != nil && c != not && c.ctx.Err() == nil {
				return c
			}
		}
		select {
		case <-changed:
		case <-ctx.Done():
			return nil
		case <-t.C:
			return nil
		}
	}
}
