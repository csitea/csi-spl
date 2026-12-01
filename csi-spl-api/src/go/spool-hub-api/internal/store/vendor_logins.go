package store

import (
	"context"
	"errors"
	"regexp"
	"slices"
	"time"
)

// Vendor logins from Settings (spec 192 row L2, rdb 0336): the audit of
// every op per box, the names an admin gives account labels, and the ops
// that wait for an offline box. No row holds a token, a pasted code, a
// vendor URL or an email (red control R1): an account is its label
// acct-<8 hex>, a person is their HUM-<n> id, a result one machine word.

// VendorLoginAuditOps are the audited ops (spec 192 section 10).
var VendorLoginAuditOps = []string{"login", "logout", "renew", "switch", "copy"}

// VendorLoginPendingOps are the ops that wait for an offline box (spec 7.3).
var VendorLoginPendingOps = []string{"logout", "copy"}

// VendorLoginAuditMax caps one audit read.
const VendorLoginAuditMax = 200

var (
	accountLabelRe = regexp.MustCompile(`^acct-[0-9a-f]{8}$`)
	labelNameRe    = regexp.MustCompile(`^[A-Za-z0-9 _-]{1,40}$`)
	loginResultRe  = regexp.MustCompile(`^[a-z0-9_]{1,32}$`)
	loginActorRe   = regexp.MustCompile(`^HUM-[0-9]+$`)
	loginBoxRe     = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)
)

// ValidAccountLabel: acct-<8 lower hex> (spec 5.3).
func ValidAccountLabel(s string) bool { return accountLabelRe.MatchString(s) }

// ValidLabelName: 1 to 40 letters, digits, spaces, - or _; never an @.
func ValidLabelName(s string) bool { return labelNameRe.MatchString(s) }

// ValidLoginResult: one short lower-case machine word.
func ValidLoginResult(s string) bool { return loginResultRe.MatchString(s) }

// ErrVendorLoginRow is a row the rdb 0336 CHECKs would refuse.
var ErrVendorLoginRow = errors.New("vendor login row refused: a field is out of its bounds")

// VendorLoginAudit is one audit row.
type VendorLoginAudit struct {
	Kind, Box, Op, Actor, Result string
	AccountLabel                 string // "" = none
	At                           time.Time
}

func (a VendorLoginAudit) valid() bool {
	return slices.Contains(VendorKeyKinds, a.Kind) && loginBoxRe.MatchString(a.Box) &&
		slices.Contains(VendorLoginAuditOps, a.Op) && loginActorRe.MatchString(a.Actor) &&
		ValidLoginResult(a.Result) && (a.AccountLabel == "" || ValidAccountLabel(a.AccountLabel))
}

// VendorLoginPending is one op waiting for box's next hello.
type VendorLoginPending struct {
	Kind, Box, Op, Actor string
	At                   time.Time
}

func (p VendorLoginPending) valid() bool {
	return slices.Contains(VendorKeyKinds, p.Kind) && loginBoxRe.MatchString(p.Box) &&
		slices.Contains(VendorLoginPendingOps, p.Op) && loginActorRe.MatchString(p.Actor)
}

// VendorLogins is the store half of rdb 0336. Optional: a store without it
// serves no /v1/vendor-logins route (503).
type VendorLogins interface {
	// AddVendorLoginAudit appends one row.
	AddVendorLoginAudit(ctx context.Context, tenant string, a VendorLoginAudit) error
	// ListVendorLoginAudit is the newest rows first, at most limit.
	ListVendorLoginAudit(ctx context.Context, tenant string, limit int) ([]VendorLoginAudit, error)
	// PutVendorLoginLabel names (or renames) one account label.
	PutVendorLoginLabel(ctx context.Context, tenant, label, name, by string, at time.Time) error
	// ListVendorLoginLabels is label -> name.
	ListVendorLoginLabels(ctx context.Context, tenant string) (map[string]string, error)
	// PutVendorLoginPending sets (kind, box)'s waiting op; a newer op replaces it.
	PutVendorLoginPending(ctx context.Context, tenant string, p VendorLoginPending) error
	// ListVendorLoginPending is box's waiting ops ("" = every box), by kind.
	ListVendorLoginPending(ctx context.Context, tenant, box string) ([]VendorLoginPending, error)
	// DeleteVendorLoginPending drops (kind, box)'s waiting op if it is the
	// one put at at (to the microsecond): a newer op put since stays.
	DeleteVendorLoginPending(ctx context.Context, tenant, kind, box string, at time.Time) error
}
