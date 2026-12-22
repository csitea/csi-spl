package action

import (
	"bufio"
	"context"
	"fmt"
	"os"
	"regexp"
	"strconv"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/files"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// askBriefUpload handles a queue op's --brief (SPL-8520, rdb 0406): the file
// goes into the local blob store, up to the hub (POST /v1/files), and its
// sha256 becomes BriefSHA. The hub then lets any box of the tenant read the
// blob while an ask names it, so the placer on another box finds the brief.
// The brief's first `Priority: N` line (1..5) becomes BriefPriority
// (SPL-8975, rdb 0413): the queue ranks by it when the ask's discussion has
// none. No BriefFile: in comes back unchanged.
func askBriefUpload(ctx context.Context, cfg *config.Config, hc *hubclient.Client, in AskArgs) (AskArgs, error) {
	if in.BriefFile == "" {
		return in, nil
	}
	if in.Op != store.AskQueue {
		return in, fmt.Errorf("ask: --brief goes with queue only")
	}
	a, err := files.PutFile(cfg.FilesDir(), in.BriefFile)
	if err != nil {
		return in, fmt.Errorf("ask: --brief: %w", err)
	}
	if in.BriefSHA != "" && in.BriefSHA != a.FileID {
		return in, fmt.Errorf("ask: --brief-sha %s is not the sha256 of --brief (%s)", in.BriefSHA, a.FileID)
	}
	sess, err := hc.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return in, err
	}
	defer sess.Close()
	if err := sess.UploadFile(ctx, a.FileID); err != nil {
		return in, fmt.Errorf("ask: --brief upload: %w", err)
	}
	in.BriefSHA = a.FileID
	if in.BriefPriority, err = briefPriority(in.BriefFile); err != nil {
		return in, fmt.Errorf("ask: --brief: %w", err)
	}
	return in, nil
}

// briefPrioRe is a brief's priority line, the form spl_lane_issue_enqueue
// reads (csi-spl-orc spl-lane-issue-enqueue.func.sh): `Priority: N`, N 1..5
// and no digit after it.
var briefPrioRe = regexp.MustCompile(`^Priority:[ \t]*([1-5])([^0-9]|$)`)

// briefPriority is the first priority line of the brief at path, 1..5; 0
// when it has none.
func briefPriority(path string) (int, error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	for sc.Scan() {
		if m := briefPrioRe.FindStringSubmatch(sc.Text()); m != nil {
			p, _ := strconv.Atoi(m[1])
			return p, nil
		}
	}
	return 0, sc.Err()
}
