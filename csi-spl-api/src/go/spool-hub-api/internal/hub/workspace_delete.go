package hub

import (
	"errors"
	"net/http"
	"regexp"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The full delete of a workspace, the hub's half (spec 203 row B4, SPL-9509;
// the store's half is store/workspace_delete.go).
//
//	GET  /v1/operator/workspaces/{id}/delete-inventory  Phase 1, changes nothing
//	POST /v1/operator/workspaces/{id}/freeze            Phase 2
//	POST /v1/operator/workspaces/{id}/delete            Phase 5
//	GET  /v1/operator/workspaces/{id}/delete-verify     Phase 8, journals the verdict
//
// operatorAuth only (a Google id token of the env's service account): the
// orc action do_spl_workspace_delete calls them. Whatever that caller
// checked, the hub checks again: both POSTs name the workspace twice in the
// body, byte for byte the URL's (400 workspace_id_mismatch), and carry the
// owner's go message id off lde and dev (400 owner_go_required); the store
// refuses a protected workspace on all four (403 protected_workspace) and an
// erase of one that is not frozen (409 workspace_not_frozen).
//
// Freeze and delete also end what this process holds of the workspace: its
// sockets and upload tokens, and on delete every cache (evictWorkspace). A
// second instance's copies end by their own TTL (spec 203 2.11).
//
// Answers and logs carry counts only: no box id, no person, no content.

// ownerGoRe is an owner's message id, whole or its first 8 characters (spec 203 3.3 item 4).
var ownerGoRe = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$`)

type workspaceDeleteBody struct {
	WorkspaceID        string `json:"workspace_id"`
	ConfirmWorkspaceID string `json:"confirm_workspace_id"`
	OwnerGo            string `json:"owner_go"`
}

type workspaceInventoryAnswer struct {
	WorkspaceID    string           `json:"workspace_id"`
	Exists         bool             `json:"exists"`
	SuspendedAt    *time.Time       `json:"suspended_at"`
	Counts         map[string]int64 `json:"counts"`
	Retained       map[string]int64 `json:"retained"`
	Provenance     map[string]int64 `json:"provenance"`
	SoloAccounts   int64            `json:"solo_accounts"`
	SharedAccounts int64            `json:"shared_accounts"`
	RoleRefs       int64            `json:"role_refs"`
}

// workspaceEvicted is what this process let go of, as counts.
type workspaceEvicted struct {
	BoxSockets   int `json:"closed_box_sockets"`
	WUISockets   int `json:"closed_wui_sockets"`
	UploadTokens int `json:"dropped_upload_tokens"`
	CachedFiles  int `json:"evicted_cached_files"`
}

type workspaceFreezeAnswer struct {
	WorkspaceID       string    `json:"workspace_id"`
	SuspendedAt       time.Time `json:"suspended_at"`
	RevokedBoxes      int       `json:"revoked_boxes"`
	RevokedJoinTokens int       `json:"revoked_join_tokens"`
	workspaceEvicted
}

type workspaceDeletionAnswer struct {
	WorkspaceID       string            `json:"workspace_id"`
	DeletionID        string            `json:"deletion_id"`
	Status            string            `json:"status"`
	StartedAt         time.Time         `json:"started_at"`
	FinishedAt        *time.Time        `json:"finished_at"`
	OffsiteScrubDueAt *time.Time        `json:"offsite_scrub_due_at"`
	Before            map[string]int64  `json:"before"`
	After             map[string]int64  `json:"after"`
	Retained          map[string]int64  `json:"retained"`
	Leftover          map[string]int64  `json:"leftover"`
	Evicted           *workspaceEvicted `json:"evicted,omitempty"`
}

func deletionAnswer(d store.WorkspaceDeletion, ev *workspaceEvicted) workspaceDeletionAnswer {
	return workspaceDeletionAnswer{WorkspaceID: d.Tenant, DeletionID: d.ID, Status: d.Status, StartedAt: d.StartedAt,
		FinishedAt: timeOrNil(d.FinishedAt), OffsiteScrubDueAt: timeOrNil(d.OffsiteScrubDueAt),
		Before: d.Before, After: d.After, Retained: d.Retained, Leftover: d.Leftover, Evicted: ev}
}

func timeOrNil(t time.Time) *time.Time {
	if t.IsZero() {
		return nil
	}
	return &t
}

// workspaceDeleteCall is the door of the four routes: the operator, then a
// store that deletes. false = answered.
func (s *Server) workspaceDeleteCall(w http.ResponseWriter, r *http.Request) (store.WorkspaceDeletes, store.WorkspaceDeleteAct, bool) {
	actor, ok := s.operatorAuth(w, r)
	if !ok {
		return nil, store.WorkspaceDeleteAct{}, false
	}
	wd, ok := s.o.Store.(store.WorkspaceDeletes)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store deletes no workspace")
		return nil, store.WorkspaceDeleteAct{}, false
	}
	actorTenant := s.o.OperatorTenant
	if actorTenant == "" {
		actorTenant = "operator"
	}
	return wd, store.WorkspaceDeleteAct{Tenant: r.PathValue("id"), ActorTenant: actorTenant, ActorHum: actor, Env: s.o.Env,
		Protected: []string{s.o.OperatorTenant, s.o.WUIApexTenant, s.o.InstanceAdminWorkspace}}, true
}

// workspaceDeleteConfirmed reads the body of a freeze or delete into act:
// the workspace named twice, and the owner's go. false = answered.
func (s *Server) workspaceDeleteConfirmed(w http.ResponseWriter, r *http.Request, act *store.WorkspaceDeleteAct) bool {
	var in workspaceDeleteBody
	if !readJSONStrict(w, r, &in, keysMaxBody, "invalid JSON body (only workspace_id, confirm_workspace_id, owner_go)") {
		return false
	}
	if in.WorkspaceID != act.Tenant || in.ConfirmWorkspaceID != act.Tenant {
		writeErr(w, http.StatusBadRequest, "workspace_id_mismatch", "workspace_id and confirm_workspace_id must both name the workspace of the URL")
		return false
	}
	// Any env but the two test ones asks for it, so an unset env does too.
	optional := in.OwnerGo == "" && (s.o.Env == "lde" || s.o.Env == "dev")
	if !optional && !ownerGoRe.MatchString(in.OwnerGo) {
		writeErr(w, http.StatusBadRequest, "owner_go_required", "owner_go must be the id of the owner's go message (a UUID or its first 8 characters)")
		return false
	}
	act.OwnerGo = in.OwnerGo
	return true
}

// writeWorkspaceDeleteErr answers a refusal of the store.
func writeWorkspaceDeleteErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrProtectedWorkspace):
		writeErr(w, http.StatusForbidden, "protected_workspace", "this workspace is protected: it is never deleted")
	case errors.Is(err, store.ErrWorkspaceIDNotCanonical):
		writeErr(w, http.StatusBadRequest, "workspace_id_not_canonical", "a workspace id is trimmed and lower case")
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such workspace, or nothing of it was deleted")
	case errors.Is(err, store.ErrWorkspaceNotFrozen):
		writeErr(w, http.StatusConflict, "workspace_not_frozen", "freeze the workspace before its delete")
	case errors.Is(err, store.ErrWorkspaceRolesShared):
		writeErr(w, http.StatusConflict, "workspace_roles_shared", "another workspace uses a custom role of this one")
	default:
		writeErrCause(w, http.StatusInternalServerError, "internal", "the workspace delete step failed; nothing of it was stored", err)
	}
}

// GET /v1/operator/workspaces/{id}/delete-inventory
func (s *Server) handleWorkspaceDeleteInventory(w http.ResponseWriter, r *http.Request) {
	wd, act, ok := s.workspaceDeleteCall(w, r)
	if !ok {
		return
	}
	inv, err := wd.WorkspaceDeleteInventory(r.Context(), act)
	if err != nil {
		writeWorkspaceDeleteErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, workspaceInventoryAnswer{WorkspaceID: inv.Tenant, Exists: inv.Exists, SuspendedAt: timeOrNil(inv.SuspendedAt),
		Counts: inv.Counts, Retained: inv.Retained, Provenance: inv.Provenance,
		SoloAccounts: inv.SoloAccounts, SharedAccounts: inv.SharedAccounts, RoleRefs: inv.RoleRefs})
}

// POST /v1/operator/workspaces/{id}/freeze
func (s *Server) handleWorkspaceFreeze(w http.ResponseWriter, r *http.Request) {
	wd, act, ok := s.workspaceDeleteCall(w, r)
	if !ok || !s.workspaceDeleteConfirmed(w, r, &act) {
		return
	}
	f, err := wd.FreezeWorkspace(r.Context(), act, s.o.Now())
	if err != nil {
		writeWorkspaceDeleteErr(w, err)
		return
	}
	ev := s.disconnectWorkspace(act.Tenant)
	s.o.Log.Info().Str("tenant", act.Tenant).Int("revoked_boxes", len(f.RevokedBoxes)).Int("revoked_join_tokens", f.RevokedTokens).
		Int("box_sockets", ev.BoxSockets).Int("wui_sockets", ev.WUISockets).Int("upload_tokens", ev.UploadTokens).Msg("workspace.frozen")
	writeJSON(w, http.StatusOK, workspaceFreezeAnswer{WorkspaceID: act.Tenant, SuspendedAt: f.SuspendedAt,
		RevokedBoxes: len(f.RevokedBoxes), RevokedJoinTokens: f.RevokedTokens, workspaceEvicted: ev})
}

// POST /v1/operator/workspaces/{id}/delete
func (s *Server) handleWorkspaceErase(w http.ResponseWriter, r *http.Request) {
	wd, act, ok := s.workspaceDeleteCall(w, r)
	if !ok || !s.workspaceDeleteConfirmed(w, r, &act) {
		return
	}
	d, err := wd.EraseWorkspace(r.Context(), act, s.o.Now())
	if err != nil {
		writeWorkspaceDeleteErr(w, err)
		return
	}
	ev := s.evictWorkspace(act.Tenant)
	s.o.Log.Info().Str("tenant", act.Tenant).Str("deletion_id", d.ID).Int("leftover_tables", len(d.Leftover)).
		Int("box_sockets", ev.BoxSockets).Int("wui_sockets", ev.WUISockets).Int("cached_files", ev.CachedFiles).Msg("workspace.erased")
	writeJSON(w, http.StatusOK, deletionAnswer(d, &ev))
}

// GET /v1/operator/workspaces/{id}/delete-verify: 200 with status
// verified_zero or incomplete; leftover names the tables that are not empty.
func (s *Server) handleWorkspaceDeleteVerify(w http.ResponseWriter, r *http.Request) {
	wd, act, ok := s.workspaceDeleteCall(w, r)
	if !ok {
		return
	}
	d, err := wd.VerifyWorkspaceDelete(r.Context(), act, s.o.Now())
	if err != nil {
		writeWorkspaceDeleteErr(w, err)
		return
	}
	s.o.Log.Info().Str("tenant", act.Tenant).Str("deletion_id", d.ID).Str("status", d.Status).
		Int("leftover_tables", len(d.Leftover)).Msg("workspace.delete_verified")
	writeJSON(w, http.StatusOK, deletionAnswer(d, nil))
}

// disconnectWorkspace closes tenant's sockets and forgets its upload tokens:
// sockets first, for an open one mints tokens.
func (s *Server) disconnectWorkspace(tenant string) workspaceEvicted {
	ev := workspaceEvicted{BoxSockets: s.closeTenantBoxes(tenant), WUISockets: s.closeTenantWUI(tenant, tokenWorkspaceSuspended)}
	ev.UploadTokens = s.dropTenantTokens(tenant)
	return ev
}

// prefixForgetter is a blob store that caches (blob.Cached).
type prefixForgetter interface{ ForgetPrefix(prefix string) int }

var _ prefixForgetter = (*blob.Cached)(nil)

// evictWorkspace is disconnectWorkspace plus every per-tenant cache of this
// process (spec 203 2.11). Syncs and backfills in flight end by themselves.
func (s *Server) evictWorkspace(tenant string) workspaceEvicted {
	ev := s.disconnectWorkspace(tenant)
	if c, ok := s.o.Blob.(prefixForgetter); ok {
		ev.CachedFiles = c.ForgetPrefix("t/"+tenant+"/") + c.ForgetPrefix("tmp/"+tenant+"/")
	}
	if s.o.WorkspaceDocs != nil {
		if err := s.o.WorkspaceDocs.Forget(tenant); err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("workspace docs store close")
		}
	}
	s.mu.Lock()
	for k := range s.left {
		if k[0] == tenant {
			delete(s.left, k)
		}
	}
	s.mu.Unlock()
	s.fileUsage.forget(tenant)
	s.locks.forget(tenant)
	s.hosts.forget(tenant)
	s.statusSwept.forget(tenant)
	s.refreshes.forget(tenant)
	s.relays.forget(tenant)
	s.humans.forget(tenant)
	return ev
}

func (h *boxHosts) forget(tenant string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for k := range h.m {
		if k[0] == tenant {
			delete(h.m, k)
		}
	}
	for k := range h.fresh {
		if k[0] == tenant {
			delete(h.fresh, k)
		}
	}
	delete(h.loaded, tenant)
}

func (p *statusSweeps) forget(tenant string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	delete(p.last, tenant)
}

// forget drops tenant's hourly starts; a run in flight ends by itself.
func (g *boxRefreshes) forget(tenant string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	delete(g.starts, tenant)
}

func (p *signinRelays) forget(tenant string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	for id, r := range p.m {
		if r.tenant == tenant {
			delete(p.m, id)
		}
	}
}

func (h *humanIDs) forget(tenant string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for k := range h.ids {
		if k[1] == tenant {
			delete(h.ids, k)
		}
	}
}

func (s *Server) routeWorkspaceDelete(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/operator/workspaces/{id}/delete-inventory", s.handleWorkspaceDeleteInventory)
	mux.HandleFunc("POST /v1/operator/workspaces/{id}/freeze", s.handleWorkspaceFreeze)
	mux.HandleFunc("POST /v1/operator/workspaces/{id}/delete", s.handleWorkspaceErase)
	mux.HandleFunc("GET /v1/operator/workspaces/{id}/delete-verify", s.handleWorkspaceDeleteVerify)
}
