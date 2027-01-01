package hub

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// lane_op archived_issues (SPL-9613, spec 041 archive-releases-work.md). The
// box closes real agents on this answer: a doubt answers no row, a failed read
// refuses the frame. A key is a workspace's when it has the workspace's prefix
// (the default one is shared) and a number that workspace handed out.

// laneIssueSpace is a workspace's issue keys: <prefix>-1 .. <prefix>-<last>.
type laneIssueSpace struct {
	tenant, prefix string
	last           int
}

func (s *Server) laneArchivedIssues(ctx context.Context, x *session, f wire.Frame, now time.Time) (laneAnswer, *issueErr) {
	want, ae := laneWant(f)
	if ae == nil && (want.AgentBox == "" || want.Topic != "" || want.Topics != nil) {
		ae = &issueErr{http.StatusBadRequest, "bad_frame", "lane: archived_issues needs agent_box, and takes no topic"}
	}
	if ae != nil {
		return laneAnswer{}, ae
	}
	out, seen := laneAnswer{Fleet: f.Fleet, Lanes: []LaneRow{}}, map[string]store.Issue{}
	spaces, err := retryPureReadOnBrokenConn(ctx, func() ([]laneIssueSpace, error) { // a scope per try: it keeps its error
		return s.laneIssueSpaces(ctx, &laneScope{s: s, tenant: x.tenant, fleet: f.Fleet})
	})
	ls, lerr := s.fleetLanesRead(ctx, x.tenant, f.Fleet, now)
	err = errors.Join(err, lerr)
	for _, l := range ls {
		if err != nil || !store.LaneOpen(l.State) || l.AgentBox != want.AgentBox {
			continue
		}
		i, ok := seen[l.IssueKey]
		if !ok {
			i, err = retryPureReadOnBrokenConn(ctx, func() (store.Issue, error) { return s.laneKeyIssue(ctx, spaces, l.IssueKey) })
			seen[l.IssueKey] = i
		}
		if i.Archived && i.ArchivedAt != nil {
			r := laneRow(l)
			r.IssueStatus, r.IssueArchivedAt = i.Status, i.ArchivedAt.UTC().Format(time.RFC3339)
			out.Lanes = append(out.Lanes, r)
		}
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane archived issues")
		return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	return out, nil
}

// laneIssueSpaces is the issue keys of every workspace the scope reads, an
// archived one's too: it may have handed out the key.
func (s *Server) laneIssueSpaces(ctx context.Context, sc *laneScope) (out []laneIssueSpace, err error) {
	is, ok := s.o.Store.(store.Issues)
	cs, counts := s.o.Store.(issueCounterStore)
	if !ok || !counts {
		return nil, errors.New("this hub keeps no issues")
	}
	_, err = sc.elsewhere(ctx)
	for _, w := range append([]string{sc.tenant}, sc.all...) {
		last, rerr := cs.IssueLastNumber(ctx, w)
		if rerr == nil && last > 0 {
			var prefix string
			if prefix, rerr = is.IssuePrefix(ctx, w); rerr == nil {
				out = append(out, laneIssueSpace{w, prefix, last})
			}
		}
		err = errors.Join(err, rerr)
	}
	return out, err
}

// laneKeyIssue is the issue, live or archived, of a key exactly one workspace
// has; else, and for a deleted issue, the zero Issue.
func (s *Server) laneKeyIssue(ctx context.Context, spaces []laneIssueSpace, key string) (i store.Issue, err error) {
	own, num := []laneIssueSpace{}, 0
	for _, sp := range spaces {
		if n, ok := issueNumberOfKey(sp.prefix, key); ok && n <= sp.last {
			own, num = append(own, sp), n
		}
	}
	if len(own) == 1 {
		i, err = s.o.Store.(store.Issues).GetIssueAnyState(ctx, own[0].tenant, num)
	}
	if errors.Is(err, store.ErrNotFound) {
		err = nil
	}
	return i, err
}
