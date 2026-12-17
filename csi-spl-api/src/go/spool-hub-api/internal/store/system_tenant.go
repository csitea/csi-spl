package store

import (
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SystemTenant is the reserved tenant of the repository docs (spec 137
// T020, rdb 0191): one tree of folders and documents every workspace reads
// (a permissive FOR SELECT policy on the doctree tables). It has no channels,
// and the operator workspace list and the all-tenant sweeps leave it out. The
// tenant id regexp admits it, so 0191 inserts the row and a later create of a
// workspace named "system" fails on the primary key.
//
// Since rdb 0398 (SPL-8295, owner HUM-10 2026-12-17: "Open the system
// workspace for sign-ins, but ONLY people with the admin role") it is no
// longer suspended: an admin of it signs in at its host and edits the repo
// docs there directly. SystemFenced keeps every other seat out.
const SystemTenant = "system"

// SystemFenced reports whether a seat holding roles in tenant is fenced off:
// a seat of SystemTenant that does not hold the admin role. Such a seat is
// no membership to the door (memberRead, the memberships list, admission),
// so a non-admin member of "system" is refused like a stranger (403
// not_member) wherever they come from. Every other tenant's seat passes.
func SystemFenced(tenant string, roles []string) bool {
	return tenant == SystemTenant && !slices.Contains(roles, rbac.Admin)
}
