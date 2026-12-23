package store

import (
	"regexp"
	"time"
)

// A box's agent logins (SPL-9190, spec 192 row L9): per agent kind and OS
// user, the login token's expiry, the weekly limit's used % and its reset,
// whether the kind is limited now, and when the box read them. They ride
// the box's snapshot (box_snapshots, rdb 0317), the 5-minute box-stats tick
// of every box, so no new cron and no new table. Never a token, a key or an
// account email: the box sends times, a percent and its OS user name only.

// BoxVendorsMax is the most login rows one snapshot carries (5 kinds by a
// few OS users).
const BoxVendorsMax = 32

// BoxVendor is one (kind, OS user) login on a box. A nil time or percent is
// one the box could not read, never zero.
type BoxVendor struct {
	Kind        string     `json:"kind"`
	OSUser      string     `json:"os_user,omitempty"`
	ExpiresAt   *time.Time `json:"expires_at,omitempty"`
	WeeklyPct   *int       `json:"weekly_pct,omitempty"`
	WeeklyReset *time.Time `json:"weekly_reset,omitempty"`
	Limited     bool       `json:"limited,omitempty"`
	ReadAt      *time.Time `json:"read_at,omitempty"`
}

var (
	// boxVendorKindRe is an agent kind: claude, grok, agy, mistral, qwen, ...
	boxVendorKindRe = regexp.MustCompile(`^[a-z][a-z0-9-]{0,15}$`)
	// boxVendorUserRe is a POSIX login name, as useradd takes it.
	boxVendorUserRe = regexp.MustCompile(`^[a-z_][a-z0-9_-]{0,31}$`)
)

// CheckBoxVendors names the first field the login rows may not carry ("" =
// fine): at most BoxVendorsMax rows, each a kind slug, an OS user name or
// none, a percent 0..100, and no (kind, OS user) twice.
func CheckBoxVendors(vs []BoxVendor) string {
	if len(vs) > BoxVendorsMax {
		return "vendors lists at most 32 logins"
	}
	seen := map[[2]string]bool{}
	for _, v := range vs {
		switch {
		case !boxVendorKindRe.MatchString(v.Kind):
			return "each vendors kind must be a slug ([a-z][a-z0-9-], up to 16)"
		case v.OSUser != "" && !boxVendorUserRe.MatchString(v.OSUser):
			return "each vendors os_user must be a login name ([a-z_][a-z0-9_-], up to 32)"
		case v.WeeklyPct != nil && (*v.WeeklyPct < 0 || *v.WeeklyPct > 100):
			return "each vendors weekly_pct must be 0..100"
		case seen[[2]string{v.Kind, v.OSUser}]:
			return "vendors names one (kind, os_user) once"
		}
		seen[[2]string{v.Kind, v.OSUser}] = true
	}
	return ""
}

// storedBoxVendors is vs as both drivers keep it: a copy, every time UTC.
func storedBoxVendors(vs []BoxVendor) []BoxVendor {
	if vs == nil {
		return nil
	}
	utc := func(t *time.Time) *time.Time {
		if t == nil {
			return nil
		}
		u := t.UTC()
		return &u
	}
	out := make([]BoxVendor, len(vs))
	for i, v := range vs {
		v.ExpiresAt, v.WeeklyReset, v.ReadAt = utc(v.ExpiresAt), utc(v.WeeklyReset), utc(v.ReadAt)
		if v.WeeklyPct != nil {
			n := *v.WeeklyPct
			v.WeeklyPct = &n
		}
		out[i] = v
	}
	return out
}
