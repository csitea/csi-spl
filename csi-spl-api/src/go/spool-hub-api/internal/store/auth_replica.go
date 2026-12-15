package store

import (
	"context"
	"crypto/ed25519"
	"errors"
	"slices"
	"strings"
	"time"
)

// The Auth Replicator (SPL-7854, rdb 0386, spec 058 "Auth Replicator"): the
// boxes an owner or admin trusted with the workspace's Claude Code sign-in,
// the newest sealed copy of it, and the audit. The hub never holds the
// sign-in in the clear: Sealed is age ciphertext the source box sealed to
// the trusted boxes' desk recipients (pins.box_x25519) before it sent it.

// AuthReplicaKinds are the CLIs whose sign-in replicates.
var AuthReplicaKinds = []string{"claude"}

// The roles of a trusted box.
const (
	AuthReplicaSource  = "source"  // publishes the sign-in it renews
	AuthReplicaReplica = "replica" // fetches it
)

// AuthReplicaAuditOps are the audited ops.
var AuthReplicaAuditOps = []string{"publish", "fetch", "trust", "revoke", "enroll"}

// AuthReplicaAuditMax caps one audit read.
const AuthReplicaAuditMax = 200

// AuthReplicaSealedMax caps one sealed sign-in (rdb 0386's CHECK).
const AuthReplicaSealedMax = 256 << 10

// AuthReplicaRecipientsMax caps the boxes one sealed copy is sealed to.
const AuthReplicaRecipientsMax = 64

// AuthReplicaArmor opens every sealed copy (age's ASCII armor).
const AuthReplicaArmor = "-----BEGIN AGE ENCRYPTED FILE-----"

// ErrAuthReplicaRow is a row the rdb 0386 CHECKs would refuse.
var ErrAuthReplicaRow = errors.New("auth replica row refused: a field is out of its bounds")

// The refusals of AuthReplicaGuard (the return path, owner HUM-10 poll
// 884e6c2e Q1 = B, msg 57d3813f).
var (
	ErrAuthReplicaNoBlob       = errors.New("auth replica: no stored copy to renew")
	ErrAuthReplicaOtherAccount = errors.New("auth replica: the stored copy is of another account")
	ErrAuthReplicaNotNewer     = errors.New("auth replica: the stored copy expires later")
)

// AuthReplicaGuard is the rule a put passes against the stored copy, checked
// under the stored row's lock, so two boxes publishing at once leave the
// newer copy stored whichever lands first.
//   - a replica (Replica) only renews: a stored copy of the same account
//     that expires strictly earlier, or at the same expiry its own copy
//     (a re-seal: a box joined or left, and no other box holds that copy);
//   - the source may switch the account (the owner's own /login), and
//     re-seal at the same expiry (a box joined or left), never store an
//     older copy of the same account.
type AuthReplicaGuard struct{ Replica bool }

// Check is b's refusal against old (nil = none stored), nil = b may be stored.
func (g AuthReplicaGuard) Check(old *AuthReplicaBlob, b AuthReplicaBlob) error {
	switch {
	case old == nil && g.Replica:
		return ErrAuthReplicaNoBlob
	case old == nil:
		return nil
	case g.Replica && b.AccountLabel != old.AccountLabel:
		return ErrAuthReplicaOtherAccount
	case g.Replica && b.ExpiresAt.Equal(old.ExpiresAt) && b.PublishedBy == old.PublishedBy:
		return nil
	case g.Replica && !b.ExpiresAt.After(old.ExpiresAt):
		return ErrAuthReplicaNotNewer
	case b.AccountLabel == old.AccountLabel && b.ExpiresAt.Before(old.ExpiresAt):
		return ErrAuthReplicaNotNewer
	}
	return nil
}

// AuthReplicaBox is one trusted box.
type AuthReplicaBox struct {
	Box, Role, TrustedBy string
	TrustedAt            time.Time
	RevokedBy            string    // "" = live
	RevokedAt            time.Time // zero = live
	// DeskRecipient is the desk recipient the box registered itself (rdb
	// 0392; "" = none), DeskPubKey the pinned key that signed the session it
	// came over: it counts only while that key is the box's live pin.
	DeskRecipient string
	DeskPubKey    ed25519.PublicKey
}

// Live is a trust that is not revoked.
func (b AuthReplicaBox) Live() bool { return b.RevokedAt.IsZero() }

// AuthReplicaBlob is the newest sealed sign-in of one kind.
type AuthReplicaBlob struct {
	Kind, Sealed string
	Recipients   []string // the desk recipients it is sealed to, sorted
	AccountLabel string
	ExpiresAt    time.Time
	PublishedBy  string
	PublishedAt  time.Time
}

func (b AuthReplicaBlob) valid() bool {
	if !slices.Contains(AuthReplicaKinds, b.Kind) || len(b.Sealed) == 0 || len(b.Sealed) > AuthReplicaSealedMax ||
		!strings.HasPrefix(b.Sealed, AuthReplicaArmor) || !ValidAccountLabel(b.AccountLabel) ||
		!loginBoxRe.MatchString(b.PublishedBy) || b.ExpiresAt.IsZero() ||
		len(b.Recipients) == 0 || len(b.Recipients) > AuthReplicaRecipientsMax {
		return false
	}
	for _, r := range b.Recipients {
		if !BoxX25519Re.MatchString(r) {
			return false
		}
	}
	return true
}

// AuthReplicaAudit is one audit row: no token, code, URL or email.
type AuthReplicaAudit struct {
	Kind, Box, Op, Actor, Result string
	AccountLabel                 string // "" = none
	At                           time.Time
}

func (a AuthReplicaAudit) valid() bool {
	return slices.Contains(AuthReplicaKinds, a.Kind) && loginBoxRe.MatchString(a.Box) &&
		slices.Contains(AuthReplicaAuditOps, a.Op) && (loginActorRe.MatchString(a.Actor) || loginBoxRe.MatchString(a.Actor)) &&
		ValidLoginResult(a.Result) && (a.AccountLabel == "" || ValidAccountLabel(a.AccountLabel))
}

// AuthReplica is the store half of rdb 0386, implemented by Memory and
// Postgres. Optional: a store without it serves no Auth Replicator (503).
type AuthReplica interface {
	// TrustAuthReplicaBox trusts box in role (a revoked trust is renewed).
	// ErrConflict: role source while another box is the live source.
	TrustAuthReplicaBox(ctx context.Context, tenant, box, role, by string, at time.Time) error
	// RevokeAuthReplicaBox revokes box's live trust. ErrNotFound: none.
	RevokeAuthReplicaBox(ctx context.Context, tenant, box, by string, at time.Time) error
	// EnrollAuthReplicaBox records the desk recipient box registered over a
	// session signed by pub. ErrNotFound: no live trust.
	EnrollAuthReplicaBox(ctx context.Context, tenant, box, recipient string, pub ed25519.PublicKey) error
	// GetAuthReplicaBox is box's trust, live or revoked. ErrNotFound: never trusted.
	GetAuthReplicaBox(ctx context.Context, tenant, box string) (AuthReplicaBox, error)
	// ListAuthReplicaBoxes is every trust of tenant, live and revoked, by box.
	ListAuthReplicaBoxes(ctx context.Context, tenant string) ([]AuthReplicaBox, error)
	// PutAuthReplicaBlob replaces kind's sealed copy when g passes against
	// the stored one, atomically: ErrAuthReplicaNoBlob,
	// ErrAuthReplicaOtherAccount, ErrAuthReplicaNotNewer otherwise.
	PutAuthReplicaBlob(ctx context.Context, tenant string, b AuthReplicaBlob, g AuthReplicaGuard) error
	// GetAuthReplicaBlob is kind's sealed copy. ErrNotFound: none published.
	GetAuthReplicaBlob(ctx context.Context, tenant, kind string) (AuthReplicaBlob, error)
	// AddAuthReplicaAudit appends one audit row.
	AddAuthReplicaAudit(ctx context.Context, tenant string, a AuthReplicaAudit) error
	// ListAuthReplicaAudit is the newest rows first, at most limit.
	ListAuthReplicaAudit(ctx context.Context, tenant string, limit int) ([]AuthReplicaAudit, error)
}

var (
	_ AuthReplica = (*Memory)(nil)
	_ AuthReplica = (*Postgres)(nil)
)

// validAuthReplicaTrust checks a trust's fields.
func validAuthReplicaTrust(box, role, by string) bool {
	return loginBoxRe.MatchString(box) && (role == AuthReplicaSource || role == AuthReplicaReplica) && loginActorRe.MatchString(by)
}

// validAuthReplicaEnroll checks an enrollment's fields (rdb 0392's CHECKs).
func validAuthReplicaEnroll(box, recipient string, pub ed25519.PublicKey) bool {
	return loginBoxRe.MatchString(box) && BoxX25519Re.MatchString(recipient) && len(pub) == ed25519.PublicKeySize
}

// authReplicaLimit clamps an audit read.
func authReplicaLimit(limit int) int {
	if limit <= 0 || limit > AuthReplicaAuditMax {
		return AuthReplicaAuditMax
	}
	return limit
}
