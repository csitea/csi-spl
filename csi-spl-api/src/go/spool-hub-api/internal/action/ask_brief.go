package action

import (
	"context"
	"fmt"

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
// No BriefFile: in comes back unchanged.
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
	return in, nil
}
