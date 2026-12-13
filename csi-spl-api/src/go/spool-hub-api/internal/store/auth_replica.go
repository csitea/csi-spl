package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"
)

// The Auth Replicator (SPL-7854, rdb 0379, spec 058 "Auth Replicator"): the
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
var AuthReplicaAuditOps = []string{"publish", "fetch", "trust", "revoke"}

// AuthReplicaAuditMax caps one audit read.
const AuthReplicaAuditMax = 200

// AuthReplicaSealedMax caps one sealed sign-in (rdb 0379's CHECK).
const AuthReplicaSealedMax = 256 << 10

// AuthReplicaRecipientsMax caps the boxes one sealed copy is sealed to.
const AuthReplicaRecipientsMax = 64

// AuthReplicaArmor opens every sealed copy (age's ASCII armor).
const AuthReplicaArmor = "-----BEGIN AGE ENCRYPTED FILE-----"

// ErrAuthReplicaRow is a row the rdb 0379 CHECKs would refuse.
var ErrAuthReplicaRow = errors.New("auth replica row refused: a field is out of its bounds")

// AuthReplicaBox is one trusted box.
type AuthReplicaBox struct {
	Box, Role, TrustedBy string
	TrustedAt            time.Time
	RevokedBy            string    // "" = live
	RevokedAt            time.Time // zero = live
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

// AuthReplica is the store half of rdb 0379, implemented by Memory and
// Postgres. Optional: a store without it serves no Auth Replicator (503).
type AuthReplica interface {
	// TrustAuthReplicaBox trusts box in role (a revoked trust is renewed).
	// ErrConflict: role source while another box is the live source.
	TrustAuthReplicaBox(ctx context.Context, tenant, box, role, by string, at time.Time) error
	// RevokeAuthReplicaBox revokes box's live trust. ErrNotFound: none.
	RevokeAuthReplicaBox(ctx context.Context, tenant, box, by string, at time.Time) error
	// GetAuthReplicaBox is box's trust, live or revoked. ErrNotFound: never trusted.
	GetAuthReplicaBox(ctx context.Context, tenant, box string) (AuthReplicaBox, error)
	// ListAuthReplicaBoxes is every trust of tenant, live and revoked, by box.
	ListAuthReplicaBoxes(ctx context.Context, tenant string) ([]AuthReplicaBox, error)
	// PutAuthReplicaBlob replaces kind's sealed copy.
	PutAuthReplicaBlob(ctx context.Context, tenant string, b AuthReplicaBlob) error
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

// authReplicaLimit clamps an audit read.
func authReplicaLimit(limit int) int {
	if limit <= 0 || limit > AuthReplicaAuditMax {
		return AuthReplicaAuditMax
	}
	return limit
}
