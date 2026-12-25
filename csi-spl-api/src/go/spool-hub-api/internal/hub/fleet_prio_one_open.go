package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// What is left of the priority-1 discussions (spec 150 3.4.1, SPL-9515;
// owner HUM-10, t1 587aedf5, msgs 682cfe6f and d89c543a: nothing below
// priority 1 starts until every priority-1 discussion has all its issues
// finished). It rides on the list of the orch queue, so the placer and the
// claim read the queue and this in one answer, one store query.
//
// The fleet's queue lives in the operator workspace: its box reads every
// workspace's priority-1 discussions. As everywhere else (SPL-5933, msg
// 41010d28: "Only t1 owners order the agents' work"), a priority set in
// another workspace counts only when an owner of the operator workspace set
// it. A box of any other workspace reads its own discussions only.

// prioOneOpenJSON: Discussions and Issues count the distinct discussions with
// an unfinished issue and those issues; Topics are the discussions, Keys the
// issues of the asking workspace (another workspace's key may read the same).
type prioOneOpenJSON struct {
	Discussions int      `json:"discussions"`
	Issues      int      `json:"issues"`
	Topics      []string `json:"topics"`
	Keys        []string `json:"keys"`
}

// prioOneOpen is that answer for a box of tenant; nil when it could not be
// read, which the placer takes as "unknown" and holds on, never as "none".
func (s *Server) prioOneOpen(ctx context.Context, tenant string) *prioOneOpenJSON {
	st, ok := s.o.Store.(store.PrioOneOpen)
	if !ok {
		return nil
	}
	op, err := s.operatorTenant(ctx)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("priority-1 open issues: operator workspace")
		return nil
	}
	rows, err := st.PrioOneOpenIssues(ctx, tenant, op != "" && op == tenant)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("priority-1 open issues")
		return nil
	}
	out := &prioOneOpenJSON{Topics: []string{}, Keys: []string{}}
	topics, issues, owner := map[string]bool{}, map[string]bool{}, map[string]bool{}
	for _, r := range rows {
		if r.PrioTenant != tenant && !s.opOwnerCached(ctx, owner, tenant, r.SetBy) {
			continue
		}
		if !topics[r.TaskID] {
			topics[r.TaskID] = true
			out.Topics = append(out.Topics, r.TaskID)
		}
		if id := r.IssueTenant + " " + r.Key; !issues[id] {
			issues[id] = true
			if r.IssueTenant == tenant {
				out.Keys = append(out.Keys, r.Key)
			}
		}
	}
	out.Discussions, out.Issues = len(topics), len(issues)
	return out
}
