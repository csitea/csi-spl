package hub

import (
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/mail"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The operator workspace routes (/v1/operator/workspaces, /{id} and
// /{id}/readiness) also admit the env's service account (spec 074 T007, hub
// half; c-001 ruling 3c5b7dda, superseding 4979bb24): a Bearer Google id
// token, checked by the SAME verifier, audience and allow-list as the invite
// routes (operator.go: OperatorVerify, OperatorAudience, OperatorEmails). No
// second trust path. A request without a Bearer header, one that carries a
// member session (the WUI also sends its view token as Bearer, spool-client
// liveOnce), or any request while the allow-list is empty, takes
// operatorActor exactly as before. The audit row and the log name the service
// account's email, never a human.

// operatorWorkspaceActor authorises an operator workspace route: the
// allow-listed service account, else operatorActor (the operator admin's
// session). false = answered.
func (s *Server) operatorWorkspaceActor(w http.ResponseWriter, r *http.Request) (opActor, bool) {
	tok, bearer := strings.CutPrefix(strings.TrimSpace(r.Header.Get("Authorization")), "Bearer ")
	if !bearer || !s.operatorEnabled() || s.carriesSession(r) {
		return s.operatorActor(w, r)
	}
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	email, err := s.o.OperatorVerify(r.Context(), strings.TrimSpace(tok), s.o.OperatorAudience)
	if err != nil {
		s.o.Log.Warn().Err(err).Msg("operator.workspace_token_rejected")
		writeErr(w, http.StatusUnauthorized, "bad_token", "operator token rejected")
		return opActor{}, false
	}
	email = strings.ToLower(strings.TrimSpace(email))
	if !s.operatorAllowed(email) {
		s.o.Log.Warn().Str("email_digest", mail.Digest(email)).Msg("operator.workspace_not_allowlisted")
		writeErr(w, http.StatusUnauthorized, "not_operator", "this identity is not an operator of this hub")
		return opActor{}, false
	}
	op, err := s.operatorTenant(r.Context())
	switch {
	case err != nil:
		writeErr(w, http.StatusServiceUnavailable, "unavailable", "the operator workspace was not read")
		return opActor{}, false
	case op == "":
		writeErr(w, http.StatusNotFound, "not_found", "this hub names no operator workspace")
		return opActor{}, false
	}
	ws, ok := s.o.Store.(store.OperatorWorkspaces)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no workspace list")
		return opActor{}, false
	}
	return opActor{tenant: op, hum: email, ws: ws, sa: true}, true
}

// carriesSession reports a member session on r (the cookie, or the test seam
// SessionID), whatever its tenant: such a request is a human's.
func (s *Server) carriesSession(r *http.Request) bool {
	if s.o.SessionID != nil {
		hum, _ := s.o.SessionID(r, "")
		return hum != ""
	}
	if s.o.Auth == nil {
		return false
	}
	_, ok := s.o.Auth.SessionFromRequest(r)
	return ok
}

// invitedBy is who an invite this actor stores names: the admin's HUM id, or
// the store's operator marker for the service account (an email is no HUM).
func (a opActor) invitedBy() string {
	if a.sa {
		return store.AdmittedOperator
	}
	return a.hum
}
