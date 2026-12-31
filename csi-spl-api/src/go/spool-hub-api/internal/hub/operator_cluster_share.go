package hub

import (
	"errors"
	"net/http"

	"github.com/jackc/pgx/v5/pgconn"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// GET, PUT and DELETE /v1/operator/workspaces/{id}/cluster-share: one
// workspace's share of the shared machines (spec 199 5.1, 5.2, row B4 piece 1,
// rdb 0450, SPL-7152). Thin: the store checks the schedule, sums the minimums
// and audits every write. An admin of the operator workspace and the operator
// service account read and write; an operator reader only reads.

// clusterShareBody is the answer; schedule null = the workspace has none.
type clusterShareBody struct {
	WorkspaceID string                      `json:"workspace_id"`
	Schedule    *store.ClusterShareSchedule `json:"schedule"`
	UpdatedAt   *string                     `json:"updated_at"`
	UpdatedBy   *string                     `json:"updated_by"`
	CanEdit     bool                        `json:"can_edit"`
}

func clusterShareJSON(c store.ClusterShare, canEdit bool) clusterShareBody {
	return clusterShareBody{c.WorkspaceID, &c.ClusterShareSchedule, rfcOrNil(c.UpdatedAt), &c.UpdatedBy, canEdit}
}

// clusterShareCall is an authorised call: the target workspace and who calls.
type clusterShareCall struct {
	store.ClusterShareStore
	id string
	by store.ClusterShareActor
	sa bool // the operator service account
}

// clusterShareTarget authorises with gate, then resolves {id}; false = answered.
func (s *Server) clusterShareTarget(w http.ResponseWriter, r *http.Request, gate opCallerGate) (c clusterShareCall, ok bool) {
	op, a, who, ok := gate(w, r)
	if !ok {
		return c, false
	}
	cs, okShares := s.o.Store.(store.ClusterShareStore)
	list, okList := s.o.Store.(store.OperatorWorkspaces)
	if !okShares || !okList {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no cluster shares")
		return c, false
	}
	ws, ok := s.workspaceTarget(w, r, opActor{ws: list})
	return clusterShareCall{cs, ws.ID, store.ClusterShareActor{Tenant: op, Hum: who}, a == nil}, ok
}

// writeClusterShareErr answers a store error of the share routes.
func writeClusterShareErr(w http.ResponseWriter, err error) {
	var over *store.ClusterShareOvercommitError
	var pe *pgconn.PgError
	switch {
	case errors.As(err, &over):
		writeJSON(w, http.StatusBadRequest, struct {
			Error  string `json:"error"`
			Detail string `json:"detail"`
			store.ClusterShareOvercommit
		}{"schedule_overcommit", over.Error(), over.ClusterShareOvercommit})
	case errors.Is(err, store.ErrBadShareSchedule):
		writeErr(w, http.StatusBadRequest, "bad_schedule", err.Error())
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such workspace, or it has no schedule")
	case errors.As(err, &pe) && pe.Code == "42P01": // undefined_table
		writeErrCause(w, http.StatusServiceUnavailable, "not_migrated", "cluster shares need rdb 0450", err)
	default:
		writeErrCause(w, http.StatusInternalServerError, "internal", "the cluster share was not read or stored", err)
	}
}

func (s *Server) handleOperatorClusterShare(w http.ResponseWriter, r *http.Request) {
	c, ok := s.clusterShareTarget(w, r, s.operatorReadCaller)
	if !ok {
		return
	}
	canEdit := c.sa
	if !c.sa {
		a, err := s.access(r.Context(), c.by.Hum, c.by.Tenant)
		canEdit = err == nil && a.Role == rbac.Admin
	}
	share, err := c.ClusterShare(r.Context(), c.id)
	switch {
	case errors.Is(err, store.ErrNotFound): // the workspace exists, so it has no schedule
		writeJSON(w, http.StatusOK, clusterShareBody{WorkspaceID: c.id, CanEdit: canEdit})
	case err != nil:
		writeClusterShareErr(w, err)
	default:
		writeJSON(w, http.StatusOK, clusterShareJSON(share, canEdit))
	}
}

func (s *Server) handleOperatorClusterSharePut(w http.ResponseWriter, r *http.Request) {
	c, ok := s.clusterShareTarget(w, r, s.fleetLoadCaller)
	if !ok {
		return
	}
	// An absent field is rdb 0450's default, not a max of 0 or a schedule that
	// is off; the store refuses an absent timezone.
	next := store.ClusterShareSchedule{WorkspaceID: c.id, DefaultMaxPct: 100, Enabled: true}
	if !decodeMembers(w, r, &next) {
		return
	}
	if next.WorkspaceID != c.id {
		writeErr(w, http.StatusBadRequest, "bad_schedule", "workspace_id is not the workspace of the path")
		return
	}
	share, err := c.SetClusterShare(r.Context(), next, c.by, s.o.Now())
	if err != nil {
		writeClusterShareErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, clusterShareJSON(share, true))
}

func (s *Server) handleOperatorClusterShareDelete(w http.ResponseWriter, r *http.Request) {
	c, ok := s.clusterShareTarget(w, r, s.fleetLoadCaller)
	if !ok {
		return
	}
	if err := c.DeleteClusterShare(r.Context(), c.id, c.by, s.o.Now()); err != nil {
		writeClusterShareErr(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) routeOperatorClusterShare(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/operator/workspaces/{id}/cluster-share", s.handleOperatorClusterShare)
	mux.HandleFunc("PUT /v1/operator/workspaces/{id}/cluster-share", s.handleOperatorClusterSharePut)
	mux.HandleFunc("DELETE /v1/operator/workspaces/{id}/cluster-share", s.handleOperatorClusterShareDelete)
	mux.HandleFunc("OPTIONS /v1/operator/workspaces/{id}/cluster-share", s.operatorAgentCapsPreflight) // the same three methods
}
