package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The Auth Replicator (SPL-7854; spec 058 "Auth Replicator"; owner HUM-10
// t1 4c62d073 msgs c5eeae69, dcd766ae, 63d8d654, 2ab64983): a box an owner
// or admin trusted fetches the workspace's Claude Code sign-in from the hub;
// the source box, the one that renews it, publishes each new one.
//
// Box side, lane ops on a one-shot role=cli session signed by the box's own
// key (wire/auth_replica.go): the box is the pinned key of the hello, the
// workspace the hello's, so another workspace's box finds no trust here.
//
// Owner side:
//
//	GET    /v1/auth-replica                 -> 200 the trusted boxes, the stored copies (no ciphertext), the audit
//	PUT    /v1/auth-replica/boxes/{box}     {"role": "source"|"replica"} -> 204
//	DELETE /v1/auth-replica/boxes/{box}     -> 204 (revoke: the next fetch is refused)
//
// Who: vendor_logins.manage (biz owner, admin), never under act-as, never
// an unconfirmed operator-made manager: the sign-in relay's rule.
//
// The hub never holds the sign-in in the clear: the source seals it with age
// to the trusted replicas' desk recipients (arDeskRecipient) before it
// sends it. No log line, error, header or audit row carries the ciphertext,
// a token or an email: the box, the kind, the result word and the account
// label (acct-<8 hex>) at most.
//
// Both ways (the return path, owner HUM-10 poll 884e6c2e Q1 = B, msg
// 57d3813f): every live trusted box fetches and publishes, and seals to
// every other live trusted box, the source included. A renewal keeps the
// account (the same account, a later expiry); the newest login wins
// (SPL-8158): a put with a sign-in claim from any trusted box may switch
// the account when it is newer than the stored sign-in;
// store.AuthReplicaGuard checks it under the stored row's lock. A box's
// fetch of the copy it published itself is own_copy: no ping-pong.

// authReplicaAuditKind is the kind a trust row is audited under (trust is
// per box, the audit table per kind; claude is the one kind today).
const authReplicaAuditKind = "claude"

// isAuthReplicaLaneOp routes a lane frame to onAuthReplicaLane.
func isAuthReplicaLaneOp(op string) bool { return strings.HasPrefix(op, "auth_replica_") }

// onAuthReplicaLane answers one Auth Replicator lane op.
func (s *Server) onAuthReplicaLane(ctx context.Context, x *session, f wire.Frame) {
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "a lane frame needs msg_id (a UUID) to pair the reply")
		return
	}
	st, ok := s.o.Store.(store.AuthReplica)
	if !ok {
		x.fail(ctx, id, "auth_replica_unavailable", http.StatusServiceUnavailable, "this hub's store keeps no auth replica")
		return
	}
	var out any
	var ae *issueErr
	switch f.LaneOp {
	case wire.AuthReplicaOpRecipients:
		out, ae = s.arRecipients(ctx, st, x, f.Lane)
	case wire.AuthReplicaOpEnroll:
		out, ae = s.arEnroll(ctx, st, x, f.Lane)
	case wire.AuthReplicaOpPut:
		out, ae = s.arPut(ctx, st, x, f.Lane)
	case wire.AuthReplicaOpGet:
		out, ae = s.arGet(ctx, st, x, f.Lane)
	default:
		ae = &issueErr{http.StatusBadRequest, "bad_frame", "unknown auth replica op"}
	}
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TLane, MsgID: id, LaneOp: f.LaneOp, Fleet: f.Fleet, Lane: raw}) //nolint:errcheck
}

// arKind decodes a {kind} lane and checks the kind.
func arKind(lane json.RawMessage) (string, *issueErr) {
	var in struct {
		Kind string `json:"kind"`
	}
	if err := json.Unmarshal(lane, &in); err != nil {
		return "", &issueErr{http.StatusBadRequest, "bad_frame", "lane must be {kind}"}
	}
	if !store.ValidAuthReplicaKind(in.Kind) {
		return "", &issueErr{http.StatusBadRequest, "bad_kind", "not an auth replica kind"}
	}
	return in.Kind, nil
}

// arTrusted is box's live trust, else the refusal: untrusted (never
// trusted, or another workspace's box), revoked.
func (s *Server) arTrusted(ctx context.Context, st store.AuthReplica, tenant, box string) (store.AuthReplicaBox, *issueErr) {
	b, err := st.GetAuthReplicaBox(ctx, tenant, box)
	switch {
	case errors.Is(err, store.ErrNotFound):
		return b, &issueErr{http.StatusForbidden, "untrusted", "this box is not trusted with the sign-in: an owner or admin trusts it"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("box", box).Msg("auth_replica.trust_read")
		return b, &issueErr{http.StatusInternalServerError, "internal", "trust lookup failed"}
	case !b.Live():
		return b, &issueErr{http.StatusForbidden, "revoked", "this box's trust was revoked"}
	}
	return b, nil
}

// arEnroll records the desk recipient a live trusted box registers for
// itself (SPL-8077): a shared box's join sends none. The session's hello must
// verify under the box's pin of this moment, so a socket opened with a key
// that was replaced since registers nothing (repinned).
func (s *Server) arEnroll(ctx context.Context, st store.AuthReplica, x *session, lane json.RawMessage) (any, *issueErr) {
	var in wire.AuthReplicaEnroll
	if json.Unmarshal(lane, &in) != nil || !store.BoxX25519Re.MatchString(in.Recipient) {
		return nil, &issueErr{http.StatusBadRequest, "bad_frame", "lane must be {recipient}, an age X25519 recipient"}
	}
	b, ae := s.arTrusted(ctx, st, x.tenant, x.box)
	if ae != nil {
		return nil, ae
	}
	pub, err := s.o.Store.GetPin(ctx, x.tenant, x.box)
	if err != nil && !errors.Is(err, store.ErrNotFound) {
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Str("box", x.box).Msg("auth_replica.pin_read")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "pin lookup failed"}
	}
	payload, perr := wire.HelloPayload(x.box, x.signed.nonce, x.signed.ts)
	if err != nil || perr != nil || verify(pub, payload, x.signed.sig) != nil {
		return nil, &issueErr{http.StatusForbidden, "repinned", "this session was not signed by the box's current pinned key"}
	}
	if b.DeskRecipient == in.Recipient && pub.Equal(b.DeskPubKey) {
		return map[string]string{"state": "unchanged"}, nil
	}
	switch err := st.EnrollAuthReplicaBox(ctx, x.tenant, x.box, in.Recipient, pub); {
	case errors.Is(err, store.ErrNotFound):
		return nil, &issueErr{http.StatusForbidden, "revoked", "this box's trust was revoked"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Str("box", x.box).Msg("auth_replica.enroll")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "the desk key was not recorded"}
	}
	s.arAudit(ctx, st, x.tenant, store.AuthReplicaAudit{Kind: authReplicaAuditKind, Box: x.box, Op: "enroll", Actor: x.box, Result: "ok"})
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Msg("auth_replica.enrolled")
	return map[string]string{"state": "enrolled"}, nil
}

// arDeskRecipient is trusted box b's desk recipient: the one it enrolled,
// while the key that signed the enrollment is still its live pin, else its
// pin's (a dedicated join). "" = none; an error is a store error, never "none".
func (s *Server) arDeskRecipient(ctx context.Context, tenant string, b store.AuthReplicaBox) (string, error) {
	box := b.Box
	if b.DeskRecipient != "" {
		pub, err := s.o.Store.GetPin(ctx, tenant, box)
		if err != nil && !errors.Is(err, store.ErrNotFound) {
			return "", err
		}
		if err == nil && pub.Equal(b.DeskPubKey) {
			return b.DeskRecipient, nil
		}
	}
	px, ok := s.o.Store.(store.PinX25519)
	if !ok {
		return "", nil
	}
	r, err := px.PinBoxX25519(ctx, tenant, box)
	if errors.Is(err, store.ErrNotFound) {
		return "", nil
	}
	return r, err
}

// arPeers is tenant's live trusted boxes but self, the source included:
// their desk recipients by box, and the boxes with none (no live pin, or a
// pin with no recipient).
func (s *Server) arPeers(ctx context.Context, st store.AuthReplica, tenant, self string) ([]wire.AuthReplicaRecipient, []string, error) {
	boxes, err := st.ListAuthReplicaBoxes(ctx, tenant)
	if err != nil {
		return nil, nil, err
	}
	rc, un := []wire.AuthReplicaRecipient{}, []string{}
	for _, b := range boxes {
		if !b.Live() || b.Box == self {
			continue
		}
		r, err := s.arDeskRecipient(ctx, tenant, b)
		switch {
		case err != nil:
			return nil, nil, err
		case r == "":
			un = append(un, b.Box)
		default:
			rc = append(rc, wire.AuthReplicaRecipient{Box: b.Box, Recipient: r})
		}
	}
	return rc, un, nil
}

// arRecipients answers auth_replica_recipients to a live trusted box.
func (s *Server) arRecipients(ctx context.Context, st store.AuthReplica, x *session, lane json.RawMessage) (any, *issueErr) {
	kind, ae := arKind(lane)
	if ae != nil {
		return nil, ae
	}
	if _, ae := s.arTrusted(ctx, st, x.tenant, x.box); ae != nil {
		return nil, ae
	}
	rc, un, err := s.arPeers(ctx, st, x.tenant, x.box)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Msg("auth_replica.list")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "trusted boxes unavailable"}
	}
	out := wire.AuthReplicaRecipients{Kind: kind, Recipients: rc, Unenrolled: un}
	switch b, err := st.GetAuthReplicaBlob(ctx, x.tenant, kind); {
	case err == nil:
		out.SealedTo, out.ExpiresAt = b.Recipients, b.ExpiresAt.UTC().Format(time.RFC3339)
		out.AccountLabel, out.PublishedBy = b.AccountLabel, b.PublishedBy
		out.SigninGen, out.SignedInAt = b.SigninGen, b.SignedInAt.UTC().Format(time.RFC3339)
	case !errors.Is(err, store.ErrNotFound):
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Msg("auth_replica.blob_read")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "stored copy unavailable"}
	}
	return out, nil
}

// arPutIn decodes and checks an auth_replica_put lane; the blob to store.
func arPutIn(lane json.RawMessage, box string, now time.Time) (store.AuthReplicaBlob, *issueErr) {
	var in wire.AuthReplicaPut
	bad := func(d string) (store.AuthReplicaBlob, *issueErr) {
		return store.AuthReplicaBlob{}, &issueErr{http.StatusBadRequest, "bad_frame", d}
	}
	if err := json.Unmarshal(lane, &in); err != nil {
		return bad("lane must be {kind, sealed, recipients, account_label, expires_at[, signed_in_at, base_gen]}")
	}
	exp, err := time.Parse(time.RFC3339, in.ExpiresAt)
	b := store.AuthReplicaBlob{Kind: in.Kind, Sealed: in.Sealed, Recipients: in.Recipients, AccountLabel: in.AccountLabel,
		ExpiresAt: exp, PublishedBy: box, PublishedAt: now}
	if in.SignedInAt != "" {
		at, aerr := time.Parse(time.RFC3339, in.SignedInAt)
		if aerr != nil || in.BaseGen < 0 {
			return bad("signed_in_at must be an RFC 3339 time and base_gen a generation")
		}
		b.SignIn = &store.AuthReplicaSignIn{At: at, BaseGen: in.BaseGen}
	} else if in.BaseGen != 0 {
		return bad("base_gen comes with signed_in_at")
	}
	switch {
	case !store.ValidAuthReplicaKind(in.Kind):
		return store.AuthReplicaBlob{}, &issueErr{http.StatusBadRequest, "bad_kind", "not an auth replica kind"}
	case err != nil:
		return bad("expires_at must be an RFC 3339 time")
	case len(in.Sealed) > store.AuthReplicaSealedMax || !strings.HasPrefix(in.Sealed, store.AuthReplicaArmor):
		return bad("sealed must be one armored age file of at most 256 KiB")
	case !store.ValidAccountLabel(in.AccountLabel):
		return bad("account_label must be acct-<8 hex>")
	case len(in.Recipients) == 0 || len(in.Recipients) > store.AuthReplicaRecipientsMax:
		return bad("recipients must name 1 to 64 desk recipients")
	}
	for _, r := range in.Recipients {
		if !store.BoxX25519Re.MatchString(r) {
			return bad("a recipient is not an age X25519 recipient")
		}
	}
	return b, nil
}

// arPut stores a live trusted box's newly sealed copy. Every recipient must
// be another live trusted box's current desk recipient (recipients_changed
// otherwise: the box reads them again and re-seals); the store's guard
// refuses what this box may not store (no_blob, other_account, not_newer;
// a sign-in claim: stale_signin, signin_future). A refusal is one audit row
// too; a stored sign-in claim is audited as result signin.
func (s *Server) arPut(ctx context.Context, st store.AuthReplica, x *session, lane json.RawMessage) (any, *issueErr) {
	b, ae := arPutIn(lane, x.box, s.o.Now())
	if ae != nil {
		return nil, ae
	}
	tb, ae := s.arTrusted(ctx, st, x.tenant, x.box)
	if ae != nil {
		return nil, ae
	}
	rc, _, err := s.arPeers(ctx, st, x.tenant, x.box)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", x.tenant).Msg("auth_replica.list")
		return nil, &issueErr{http.StatusInternalServerError, "internal", "trusted boxes unavailable"}
	}
	live := make([]string, 0, len(rc))
	for _, r := range rc {
		live = append(live, r.Recipient)
	}
	for _, r := range b.Recipients {
		if !slices.Contains(live, r) {
			return nil, &issueErr{http.StatusConflict, "recipients_changed", "a recipient is no other live trusted box's desk key: read the recipients again"}
		}
	}
	gen, perr := st.PutAuthReplicaBlob(ctx, x.tenant, b, store.AuthReplicaGuard{Replica: tb.Role == store.AuthReplicaReplica, Now: s.o.Now()})
	if ae := arGuardErr(perr); ae != nil {
		if ae.token == "internal" {
			s.o.Log.Error().Err(perr).Str("tenant", x.tenant).Str("box", x.box).Str("kind", b.Kind).Msg("auth_replica.put")
		}
		s.arAudit(ctx, st, x.tenant, store.AuthReplicaAudit{Kind: b.Kind, Box: x.box, Op: "publish", Actor: x.box, Result: ae.token, AccountLabel: b.AccountLabel})
		return nil, ae
	}
	result := "ok"
	if b.SignIn != nil {
		result = "signin"
	}
	s.arAudit(ctx, st, x.tenant, store.AuthReplicaAudit{Kind: b.Kind, Box: x.box, Op: "publish", Actor: x.box, Result: result, AccountLabel: b.AccountLabel})
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("kind", b.Kind).Str("account", b.AccountLabel).
		Int("recipients", len(b.Recipients)).Int64("signin_gen", gen).Bool("signin", b.SignIn != nil).Msg("auth_replica.published")
	return map[string]any{"kind": b.Kind, "published_at": b.PublishedAt.UTC().Format(time.RFC3339), "signin_gen": gen}, nil
}

// arGuardErr is the refusal of a guarded put's error, nil = stored.
func arGuardErr(err error) *issueErr {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, store.ErrAuthReplicaNoBlob):
		return &issueErr{http.StatusConflict, "no_blob", "no stored sign-in to renew: the source publishes first"}
	case errors.Is(err, store.ErrAuthReplicaOtherAccount):
		return &issueErr{http.StatusConflict, "other_account", "the stored sign-in is of another account: only a sign-in switches it"}
	case errors.Is(err, store.ErrAuthReplicaNotNewer):
		return &issueErr{http.StatusConflict, "not_newer", "the stored sign-in of this account expires later"}
	case errors.Is(err, store.ErrAuthReplicaStaleSignIn):
		return &issueErr{http.StatusConflict, "stale_signin", "the stored copy is of a newer sign-in: this box takes it"}
	case errors.Is(err, store.ErrAuthReplicaSignInFuture):
		return &issueErr{http.StatusConflict, "signin_future", "the sign-in time is ahead of the hub's clock: check this box's clock"}
	}
	return &issueErr{http.StatusInternalServerError, "internal", "the sealed copy was not stored"}
}

// arGet answers a trusted box its sealed copy; every answer, a refusal
// too, is one audit row.
func (s *Server) arGet(ctx context.Context, st store.AuthReplica, x *session, lane json.RawMessage) (any, *issueErr) {
	kind, ae := arKind(lane)
	if ae != nil {
		return nil, ae
	}
	out, label, ae := s.arGetCopy(ctx, st, x.tenant, x.box, kind)
	result := "ok"
	if ae != nil {
		result = ae.token
	}
	s.arAudit(ctx, st, x.tenant, store.AuthReplicaAudit{Kind: kind, Box: x.box, Op: "fetch", Actor: x.box, Result: result, AccountLabel: label})
	s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("kind", kind).Str("result", result).Msg("auth_replica.fetch")
	if ae != nil {
		return nil, ae
	}
	return out, nil
}

// arGetCopy is box's sealed copy of kind, its account label, or the refusal.
func (s *Server) arGetCopy(ctx context.Context, st store.AuthReplica, tenant, box, kind string) (any, string, *issueErr) {
	tb, ae := s.arTrusted(ctx, st, tenant, box)
	if ae != nil {
		return nil, "", ae
	}
	rcpt, err := s.arDeskRecipient(ctx, tenant, tb)
	switch {
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("box", box).Msg("auth_replica.pin_read")
		return nil, "", &issueErr{http.StatusInternalServerError, "internal", "pin lookup failed"}
	case rcpt == "":
		return nil, "", &issueErr{http.StatusConflict, "stale_key", "this box registered no desk key: it enrolls at its next fetch"}
	}
	b, err := st.GetAuthReplicaBlob(ctx, tenant, kind)
	switch {
	case errors.Is(err, store.ErrNotFound):
		return nil, "", &issueErr{http.StatusNotFound, "no_blob", "the source has published no sign-in yet"}
	case err != nil:
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("auth_replica.blob_read")
		return nil, "", &issueErr{http.StatusInternalServerError, "internal", "stored copy unavailable"}
	case b.PublishedBy == box:
		return nil, b.AccountLabel, &issueErr{http.StatusConflict, "own_copy", "the stored copy is the one this box published"}
	case !slices.Contains(b.Recipients, rcpt):
		return nil, b.AccountLabel, &issueErr{http.StatusConflict, "stale_key", "the stored copy is not sealed to this box's desk key yet: its publisher re-seals it"}
	}
	return wire.AuthReplicaSealedCopy{Kind: kind, Sealed: b.Sealed, AccountLabel: b.AccountLabel,
		ExpiresAt: b.ExpiresAt.UTC().Format(time.RFC3339), PublishedAt: b.PublishedAt.UTC().Format(time.RFC3339),
		SigninGen: b.SigninGen, SignedInAt: b.SignedInAt.UTC().Format(time.RFC3339)}, b.AccountLabel, nil
}

// arAudit appends one audit row; a failure is logged, never the answer's.
func (s *Server) arAudit(ctx context.Context, st store.AuthReplica, tenant string, a store.AuthReplicaAudit) {
	a.At = s.o.Now()
	if err := st.AddAuthReplicaAudit(ctx, tenant, a); err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("box", a.Box).Str("op", a.Op).Msg("auth_replica.audit")
	}
}

func (s *Server) routeAuthReplica(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/auth-replica", s.handleAuthReplica)
	mux.HandleFunc("PUT /v1/auth-replica/boxes/{box}", s.handleAuthReplicaTrust)
	mux.HandleFunc("DELETE /v1/auth-replica/boxes/{box}", s.handleAuthReplicaRevoke)
	mux.HandleFunc("OPTIONS /v1/auth-replica", s.vendorKeysPreflight)
	mux.HandleFunc("OPTIONS /v1/auth-replica/boxes/{box}", s.vendorKeysPreflight)
}

// authReplicaActor is the owner-side caller: vendor_logins.manage, not
// under act-as, not an unconfirmed operator-made manager; and the store.
func (s *Server) authReplicaActor(w http.ResponseWriter, r *http.Request) (tenant, hum string, st store.AuthReplica, ok bool) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.VendorLoginsManage)
	if !ok {
		return "", "", nil, false
	}
	if s.vendorKeyActAs(r.Context(), t.ID, a.HumanID) {
		writeErr(w, http.StatusForbidden, "act_as_refused", "a sign-in is never trusted to a box under an act-as session")
		return "", "", nil, false
	}
	if !s.signinRelayConfirmed(w, r.Context(), t.ID, a.HumanID) {
		return "", "", nil, false
	}
	st, ok = s.o.Store.(store.AuthReplica)
	if !ok {
		writeErr(w, http.StatusServiceUnavailable, "auth_replica_unavailable", "this hub's store keeps no auth replica")
		return "", "", nil, false
	}
	return t.ID, a.HumanID, st, true
}

// authReplicaBoxView is one trusted box on GET.
type authReplicaBoxView struct {
	Box       string `json:"box"`
	Role      string `json:"role"`
	TrustedBy string `json:"trusted_by"`
	TrustedAt string `json:"trusted_at"`
	RevokedAt string `json:"revoked_at,omitempty"`
	Enrolled  bool   `json:"enrolled"`
}

// authReplicaBlobView is one stored copy on GET: never its ciphertext.
type authReplicaBlobView struct {
	Kind         string `json:"kind"`
	AccountLabel string `json:"account_label"`
	ExpiresAt    string `json:"expires_at"`
	PublishedBy  string `json:"published_by"`
	PublishedAt  string `json:"published_at"`
	SealedTo     int    `json:"sealed_to"`
	SigninGen    int64  `json:"signin_gen"`
	SignedInAt   string `json:"signed_in_at"`
}

func (s *Server) handleAuthReplica(w http.ResponseWriter, r *http.Request) {
	tenant, _, st, ok := s.authReplicaActor(w, r)
	if !ok {
		return
	}
	ctx := r.Context()
	boxes, err := st.ListAuthReplicaBoxes(ctx, tenant)
	audit, aerr := st.ListAuthReplicaAudit(ctx, tenant, 50)
	kinds, kerr := st.ListAuthReplicaKinds(ctx, tenant)
	if err != nil || aerr != nil || kerr != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "auth replica unavailable")
		return
	}
	bv := make([]authReplicaBoxView, 0, len(boxes))
	for _, b := range boxes {
		v := authReplicaBoxView{Box: b.Box, Role: b.Role, TrustedBy: b.TrustedBy, TrustedAt: b.TrustedAt.UTC().Format(time.RFC3339)}
		if !b.Live() {
			v.RevokedAt = b.RevokedAt.UTC().Format(time.RFC3339)
		}
		rcpt, _ := s.arDeskRecipient(ctx, tenant, b)
		v.Enrolled = rcpt != ""
		bv = append(bv, v)
	}
	blobs := []authReplicaBlobView{}
	for _, k := range kinds {
		if b, err := st.GetAuthReplicaBlob(ctx, tenant, k); err == nil {
			blobs = append(blobs, authReplicaBlobView{Kind: k, AccountLabel: b.AccountLabel, ExpiresAt: b.ExpiresAt.UTC().Format(time.RFC3339),
				PublishedBy: b.PublishedBy, PublishedAt: b.PublishedAt.UTC().Format(time.RFC3339), SealedTo: len(b.Recipients),
				SigninGen: b.SigninGen, SignedInAt: b.SignedInAt.UTC().Format(time.RFC3339)})
		}
	}
	sort.Slice(bv, func(i, j int) bool { return bv[i].Box < bv[j].Box })
	av := make([]map[string]string, 0, len(audit))
	for _, a := range audit {
		av = append(av, map[string]string{"kind": a.Kind, "box": a.Box, "op": a.Op, "actor": a.Actor,
			"result": a.Result, "account_label": a.AccountLabel, "at": a.At.UTC().Format(time.RFC3339)})
	}
	writeJSON(w, http.StatusOK, map[string]any{"kinds": kinds, "boxes": bv, "copies": blobs, "audit": av})
}

// arPinnedBox checks the {box} of a route: a live pin of tenant.
func (s *Server) arPinnedBox(w http.ResponseWriter, ctx context.Context, tenant, box string) bool {
	if _, err := s.o.Store.GetPin(ctx, tenant, box); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeErr(w, http.StatusNotFound, "unknown_box", "no live pin of that box in this workspace")
		} else {
			writeErr(w, http.StatusInternalServerError, "internal", "pin lookup failed")
		}
		return false
	}
	return true
}

func (s *Server) handleAuthReplicaTrust(w http.ResponseWriter, r *http.Request) {
	tenant, hum, st, ok := s.authReplicaActor(w, r)
	if !ok {
		return
	}
	box := r.PathValue("box")
	var in struct {
		Role string `json:"role"`
	}
	if decodeSmall(r, &in) != nil || (in.Role != store.AuthReplicaSource && in.Role != store.AuthReplicaReplica) {
		writeErr(w, http.StatusBadRequest, "bad_role", "role must be source or replica")
		return
	}
	if !s.arPinnedBox(w, r.Context(), tenant, box) {
		return
	}
	switch err := st.TrustAuthReplicaBox(r.Context(), tenant, box, in.Role, hum, s.o.Now()); {
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "source_taken", "another box is this workspace's source: revoke it first")
		return
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "the trust was not stored")
		return
	}
	s.arAudit(r.Context(), st, tenant, store.AuthReplicaAudit{Kind: authReplicaAuditKind, Box: box, Op: "trust", Actor: hum, Result: in.Role})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleAuthReplicaRevoke(w http.ResponseWriter, r *http.Request) {
	tenant, hum, st, ok := s.authReplicaActor(w, r)
	if !ok {
		return
	}
	box := r.PathValue("box")
	switch err := st.RevokeAuthReplicaBox(r.Context(), tenant, box, hum, s.o.Now()); {
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrAuthReplicaRow):
		writeErr(w, http.StatusNotFound, "not_trusted", "that box holds no live trust")
		return
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "the revoke was not stored")
		return
	}
	s.arAudit(r.Context(), st, tenant, store.AuthReplicaAudit{Kind: authReplicaAuditKind, Box: box, Op: "revoke", Actor: hum, Result: "ok"})
	w.WriteHeader(http.StatusNoContent)
}
