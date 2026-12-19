package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// askBriefHeld reports whether a fleet ask of tenant names fileID as its
// brief (SPL-8520, rdb 0403). Such a blob is the fleet's, not one message's:
// a queued spawn request is placed by whichever box holds the placer, so
// any box of the tenant may read it (fileReadableBy), and retention keeps it
// while the ask is stored (fileKept). A store without asks briefs holds none.
func (s *Server) askBriefHeld(ctx context.Context, tenant, fileID string) (bool, error) {
	b, ok := s.o.Store.(store.AskBriefs)
	if !ok || fileID == "" {
		return false, nil
	}
	return b.AskBriefHeld(ctx, tenant, fileID)
}
