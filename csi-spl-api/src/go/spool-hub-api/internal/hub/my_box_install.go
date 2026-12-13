package hub

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"net/http"
	"regexp"
	"strings"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A member connects her OWN computer with her own session (SPL-7851, spec 058;
// owner HUM-10, csitea 3e76c2a4, msgs 875948ce "an authentication endpoint
// to the API" and 32111db8 "access the API with a token and get a one-liner,
// which will install everything on her computer"). No admin, no mesh: the
// member's signed-in session is her token, the hub mints her a one-use join
// token (spec 073) bound to a box id of her own, and the WUI's "Connect my
// computer" card turns it into the agent-install.sh line.
//
//	POST   /v1/me/box-install            {label?} -> 201 {id, token, box_id, expires_at, hub}; the token once
//	GET    /v1/me/box-install            -> 200 {enabled, tokens}: her own tokens, never a token
//	DELETE /v1/me/box-install/{box_id}   -> 200 {box_id, revoked}: one of her own boxes, its sessions closed
//
// Who: any member of the session's workspace with self.keys ("add and revoke
// one's own keys"; every member role holds it, demo_user, channel_guest and
// the accountants do not), never an act-as clone for a write (403
// person_only). Where: the workspace's spec 108 switch (box_join_enabled,
// the operator's) must be on, as for every join token (403
// box_join_disabled). Limits: the per-human join window (joinWrite, 30 an
// hour, 429) for a mint and a revoke; the redeem keeps its own per-address
// window. Her box ids are "<hum>-<label>-<4 hex>" (hum-10-pc-3f9a), so a
// revoke reaches her own boxes only; the token is for_human = her and
// created_by = her. Audit: the hub log line and the Workspace log event of
// the join routes ("join token ... minted for box ... for HUM-n"); the token
// itself is in the mint answer only, never a log or the database (its hash).

// myBoxLabelMax caps the label so the box id stays within 32 characters.
const myBoxLabelMax = 12

var myBoxLabelRe = regexp.MustCompile(`^[a-z0-9]+(-[a-z0-9]+)*$`)

func (s *Server) routeMyBoxInstall(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/me/box-install", s.handleMyBoxMint)
	mux.HandleFunc("GET /v1/me/box-install", s.handleMyBoxList)
	mux.HandleFunc("DELETE /v1/me/box-install/{box_id}", s.handleMyBoxRevoke)
	mux.HandleFunc("OPTIONS /v1/me/box-install", s.membersPreflight)
	mux.HandleFunc("OPTIONS /v1/me/box-install/{box_id}", s.membersPreflight)
}

// myBoxActor is the gate: a member session with self.keys, and for a write
// never an act-as clone; false = answered.
func (s *Server) myBoxActor(w http.ResponseWriter, r *http.Request) (store.Tenant, rbac.Access, bool) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.SelfKeys)
	if !ok {
		return t, a, false
	}
	if r.Method != http.MethodGet && s.readerIsActAsClone(r.Context(), t.ID, a.HumanID) {
		writeErr(w, http.StatusForbidden, "person_only", "connect your own computer from your own session, not an act-as session")
		return t, a, false
	}
	return t, a, true
}

// myBoxPrefix is the box id prefix of hum's own boxes: HUM-10 -> "hum-10-".
func myBoxPrefix(hum string) string { return strings.ToLower(hum) + "-" }

// myBoxID makes a fresh box id of hum's: <prefix><label>-<4 hex>.
func myBoxID(hum, label string) (string, error) {
	b := make([]byte, 2)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return myBoxPrefix(hum) + label + "-" + hex.EncodeToString(b), nil
}

// myBoxLabel validates the optional label ("" = pc); false = answered.
func myBoxLabel(w http.ResponseWriter, in string) (string, bool) {
	l := strings.ToLower(strings.TrimSpace(in))
	if l == "" {
		return "pc", true
	}
	if utf8.RuneCountInString(l) > myBoxLabelMax || !myBoxLabelRe.MatchString(l) {
		writeErr(w, http.StatusBadRequest, "bad_request", "label is up to 12 lowercase letters, digits and single dashes, e.g. laptop")
		return "", false
	}
	return l, true
}

// POST /v1/me/box-install {label?}
func (s *Server) handleMyBoxMint(w http.ResponseWriter, r *http.Request) {
	t, a, ok := s.myBoxActor(w, r)
	if !ok {
		return
	}
	js, ok := s.joinStore(w)
	if !ok || !s.boxJoinAllowed(w, r, t.ID) {
		return
	}
	if s.o.JoinTokenTTL <= 0 {
		writeErr(w, http.StatusServiceUnavailable, "join_tokens_off", "this hub has no join token lifetime (SPOOL_HUB_JOIN_TOKEN_TTL)")
		return
	}
	var in struct {
		Label string `json:"label"`
	}
	if !readJSONStrict(w, r, &in, keysMaxBody, "invalid JSON body (only label)") {
		return
	}
	label, ok := myBoxLabel(w, in.Label)
	if !ok || !s.joinWrite(w, a.HumanID) {
		return
	}
	box, err := myBoxID(a.HumanID, label)
	if err != nil || !msg.ValidBoxID(box) {
		writeErrCause(w, http.StatusInternalServerError, "internal", "no box id made", err)
		return
	}
	token, hash, err := newJoinToken(t.ID)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "no join token minted", err)
		return
	}
	now := s.o.Now().UTC()
	jt := store.JoinToken{Hash: hash, TenantID: t.ID, CreatedBy: a.HumanID, ForHuman: a.HumanID,
		Label: "my computer: " + label, BoxID: box, CreatedAt: now, ExpiresAt: now.Add(s.o.JoinTokenTTL)}
	if err := js.CreateJoinToken(r.Context(), jt); err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "join token not stored", err)
		return
	}
	s.o.Log.Info().Str("tenant", t.ID).Str("join_token", jt.ID()).Str("by", a.HumanID).
		Str("box_id", box).Str("for_human", a.HumanID).Msg("join token minted (member box install)")
	s.workspaceEvent(r.Context(), t.ID, boxEvent(store.LogKindJoinMinted, a.HumanID, joinMintedMessage(jt)))
	writeJSON(w, http.StatusCreated, map[string]any{
		"id": jt.ID(), "token": token, "box_id": box, "expires_at": jt.ExpiresAt, "hub": hubURL(r),
	})
}

// GET /v1/me/box-install: her own unexpired tokens (spec 073's list, filtered).
func (s *Server) handleMyBoxList(w http.ResponseWriter, r *http.Request) {
	t, a, ok := s.myBoxActor(w, r)
	if !ok {
		return
	}
	js, ok := s.joinStore(w)
	if !ok {
		return
	}
	toks, err := js.ListJoinTokens(r.Context(), t.ID, s.o.Now())
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "join tokens unavailable", err)
		return
	}
	enabled, err := s.boxJoinOn(r.Context(), t.ID)
	if err != nil {
		writeErrCause(w, http.StatusServiceUnavailable, "unavailable", "the workspace's join switch was not read", err)
		return
	}
	out := make([]joinTokenJSON, 0, len(toks))
	for _, jt := range toks {
		if jt.CreatedBy != a.HumanID || jt.ForHuman != a.HumanID || !strings.HasPrefix(jt.BoxID, myBoxPrefix(a.HumanID)) {
			continue
		}
		out = append(out, joinTokenJSON{ID: jt.ID(), Label: jt.Label, BoxID: jt.BoxID, ForHuman: jt.ForHuman,
			CreatedBy: jt.CreatedBy, CreatedAt: jt.CreatedAt.UTC(), ExpiresAt: jt.ExpiresAt.UTC(), State: jt.State(),
			ConsumedBox: jt.ConsumedBox})
	}
	writeJSON(w, http.StatusOK, map[string]any{"tokens": out, "enabled": enabled})
}

// DELETE /v1/me/box-install/{box_id}: one of her own boxes (her prefix).
func (s *Server) handleMyBoxRevoke(w http.ResponseWriter, r *http.Request) {
	t, a, ok := s.myBoxActor(w, r)
	if !ok {
		return
	}
	js, ok := s.joinStore(w)
	if !ok {
		return
	}
	box := r.PathValue("box_id")
	if !msg.ValidBoxID(box) || !strings.HasPrefix(box, myBoxPrefix(a.HumanID)) {
		writeErr(w, http.StatusForbidden, "not_your_box", "you can disconnect only your own computers (box ids "+myBoxPrefix(a.HumanID)+"...)")
		return
	}
	if rf := s.adminLockRefusal(r.Context(), t.ID, box, a.HumanID, boxLockPathSeatRevoke); rf != nil {
		writeLockRefusal(w, rf)
		return
	}
	if !s.joinWrite(w, a.HumanID) {
		return
	}
	if err := js.RevokeSeat(r.Context(), t.ID, box, s.o.Now()); errors.Is(err, store.ErrNotFound) {
		writeErr(w, http.StatusNotFound, "not_found", "no such box")
		return
	} else if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "revoke not stored", err)
		return
	}
	s.closeBoxSessions(t.ID, box)
	s.o.Log.Info().Str("tenant", t.ID).Str("box_id", box).Str("by", a.HumanID).Msg("seat revoked (member box install)")
	s.workspaceEvent(r.Context(), t.ID, boxEvent(store.LogKindPinRevoked, a.HumanID, "pin of box "+box+" revoked by its member"))
	writeJSON(w, http.StatusOK, map[string]string{"box_id": box, "revoked": "true"})
}
