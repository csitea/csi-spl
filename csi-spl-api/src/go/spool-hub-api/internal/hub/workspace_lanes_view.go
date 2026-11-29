package hub

import (
	"cmp"
	"context"
	"net/http"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A workspace's own lanes (spec 153 v1.1 section 3.6, build row B6, SPL-3229;
// owner HUM-10, prd t1 5e7b15c9, O1 = B): the operator workspace's active
// lanes that work on a topic of the caller's workspace W, for the Lanes tab of
// W's owners and admins.
//
//	GET /v1/view/lanes?fleet=<fleet, default main>
//
// Who may: a member session of W whose role set makes it W's owner or an
// admin (TenantOwner || Has(rbac.Admin)), else 403; the operator service
// account keeps GET /v1/operator/fleet-lanes (3.3) and gets none here.
//
// The rows: 3.3's active rule (activeFleetLanes) and the queued asks (3.8,
// queuedLanes), then only those whose topic is a topic of W the caller may open (DiscussionStates + canReadTopic
// in W). A lane failing either is absent, never shown with a blank cell. The
// answer has 3.3's shape with agent_box "" (a fleet box name is the
// operator's) and issues = W's issues that issue_discussions links to the
// topic, with their status; the lane's own key is an operator workspace issue
// and is left out.
//
// W's own lanes follow (spec 153 3.17, SPL-4778, workspace_own_lanes.go):
// with their box (W's own), W's topic title when the caller may open it,
// and their own issue key (a W issue). Never another workspace's rows.

const permWorkspaceLanes = "workspace.lanes"

func (s *Server) routeLanesView(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/view/lanes", s.viewHandler(s.handleWorkspaceLanesView))
	s.routeLaneConsole(mux) // spec 153 3.20: a lane's live console, lane_console.go
}

// GET /v1/view/lanes?fleet=
func (s *Server) handleWorkspaceLanesView(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	w.Header().Set("Cache-Control", "no-store")
	hum, _ := s.memberID(r, t.ID)
	if hum == "" {
		writeForbidden(w, permWorkspaceLanes, "the lanes view needs a member session")
		return
	}
	if a, err := s.access(r.Context(), hum, t.ID); err != nil || !(a.TenantOwner || a.Has(rbac.Admin)) {
		writeForbidden(w, permWorkspaceLanes, "only the workspace owner or an admin sees its lanes")
		return
	}
	fleet := r.URL.Query().Get("fleet")
	if fleet == "" {
		fleet = fleetLanesFleet
	}
	if !store.FleetNameRe.MatchString(fleet) {
		writeErr(w, http.StatusBadRequest, "bad_query", "fleet must be a lowercase slug ([a-z0-9-], up to 32)")
		return
	}
	out, err := s.workspaceLanesView(r.Context(), t.ID, fleet, hum)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Str("fleet", fleet).Msg("workspace lanes view")
		writeErr(w, http.StatusInternalServerError, "internal", "lane map unavailable")
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// workspaceLanesView is the operator workspace's active lanes and queued
// asks (3.8) on topics of tenant that reader may open, then tenant's own
// active lanes (3.17: the lanes its own boxes publish, such as a joined
// dedicated box), each naming tenant as its workspace. No operator
// workspace: the own lanes only.
func (s *Server) workspaceLanesView(ctx context.Context, tenant, fleet, reader string) (fleetLanesViewJSON, error) {
	op, err := s.operatorTenant(ctx)
	if err != nil {
		return fleetLanesViewJSON{}, err
	}
	out := fleetLanesViewJSON{AsOf: s.o.Now().UTC().Format(time.RFC3339), Fleet: fleet, Lanes: []fleetLaneViewJSON{}}
	onTopic, queued, burn := []store.FleetLane{}, []queuedLane{}, map[[2]string]store.FleetTokenBucket{}
	onTopicKeys := []string{} // the own keys left out, for the instance prio only
	if op != "" {
		var active []store.FleetLane
		if out, active, burn, err = s.activeFleetLanes(ctx, op, fleet); err != nil {
			return out, err
		}
		if queued, err = s.queuedLanes(ctx, op, fleet); err != nil {
			return out, err
		}
		// The links are read in tenant: the own keys stay out (they number
		// operator issues, and the same number in tenant is another issue).
		for _, l := range active {
			if l.Topic != "" {
				onTopicKeys = append(onTopicKeys, l.IssueKey)
				l.IssueKey, l.OriginIssue = "", ""
				onTopic = append(onTopic, l)
			}
		}
	}
	own, err := s.ownWorkspaceLanes(ctx, tenant, op, fleet)
	if err != nil {
		return out, err
	}
	titles, byTopic, status, prefix, err := s.fleetLaneLinks(ctx, tenant, reader, laneLinkRows(append(slices.Clone(onTopic), own.lanes...), queued))
	if err != nil {
		return out, err
	}
	names, _, err := s.laneWorkspaces(ctx, op, nil)
	if err != nil {
		return out, err
	}
	wsName := cmp.Or(names[tenant], tenant)
	keep := func(v fleetLaneViewJSON) {
		topic, mine := titles[v.TopicID]
		if !mine {
			return
		}
		v.TopicChannel = topic.Channel
		v.TopicTitle, v.Workspace, v.WorkspaceName = topic.Title, tenant, wsName
		v.Issues = laneIssues("", prefix, true, byTopic[v.TopicID], status)
		out.Lanes = append(out.Lanes, v)
	}
	for i, l := range onTopic { // ListFleetLanes order: newest write first
		v := fleetLaneRow(l, burn)
		v.prioKey, v.prioHome = onTopicKeys[i], op
		v.AgentBox, v.TopicID = "", l.Topic
		keep(v)
	}
	for _, l := range own.lanes { // 3.17: shown with or without a topic of tenant
		v := fleetLaneRow(l, own.burn)
		topic, mine := titles[l.Topic]
		if mine {
			v.TopicTitle, v.TopicChannel = topic.Title, topic.Channel
		}
		v.Issues = laneIssues(l.IssueKey, prefix, mine, byTopic[l.Topic], status)
		v.OriginIssue = laneOriginIssue(l.OriginIssue, prefix, status)
		v.Workspace, v.WorkspaceName, v.prioHome = tenant, wsName, tenant
		out.Lanes = append(out.Lanes, v)
	}
	for _, v := range own.roster { // 3.17: an announced agent with no lane row
		v.Workspace, v.WorkspaceName = tenant, wsName
		out.Lanes = append(out.Lanes, v)
	}
	for _, q := range queued { // the queue's order, after the lanes
		keep(q.row)
	}
	return out, s.lanesInstancePrio(ctx, out.Lanes)
}
