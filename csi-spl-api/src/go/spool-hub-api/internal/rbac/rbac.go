// Package rbac is the tenant authorizer of specs/025: roles, permissions and
// the role -> permission grant are rows (rdb 0021_tenant_rbac.sql); the hub
// asks for a PERMISSION at each entry point, never for a role name.
//
// Defaults is the phase-1 seed. The migration seeds the same rows and the
// Postgres suite asserts they match (store TestRBACSeedMatchesDefaults); the
// memory store runs on Defaults directly.
package rbac

import (
	"context"
	"errors"
	"sort"
	"sync"
	"time"
)

// Permission ids (025 §3.1).
const (
	TopicsRead     = "topics.read"
	NotesSend      = "notes.send"
	AgentsCommand  = "agents.command"
	ChannelsManage = "channels.manage"
	MembersInvite  = "members.invite"
	MembersRoles   = "members.roles"
	BillingManage  = "billing.manage"
	TenantSettings = "tenant.settings"
	KeysManage     = "keys.manage"
	AuditRead      = "audit.read"
	// MembersImpersonate is the permission to start an "act as a member"
	// session through a temporary clone (specs/054). biz_owner and admin.
	MembersImpersonate = "members.impersonate"
	// AgentsJoin is the permission to mint, list and revoke agent join tokens
	// and to revoke one seat from the WUI (specs/073 §4.7). admin only: the
	// one permission biz_owner does not hold (owner 2026-10-04, Q1).
	AgentsJoin = "agents.join"
	// DocsRead and DocsWrite gate the workspace docs (specs/075 Phase 2).
	// Every role holds both for now (owner, 9f0d751c: "all of the users to
	// be able to edit docs"); "who edits what" later is a grant change.
	DocsRead  = "docs.read"
	DocsWrite = "docs.write"
	// DocsNamespaces is the permission to create, edit, move and delete the
	// workspace's Qto doc namespaces (spec 137 namespaces.md Q1 = A, rdb
	// 0349, SPL-7207): biz_owner, product_owner and admin. A system grant
	// only, as hours.norm; reading a namespace stays docs.read.
	DocsNamespaces = "docs.namespaces"
	// FilesWrite, TopicsManage, SelfKeys and ChannelsEdit close the demo gaps
	// on data (specs/077 §3.2, rdb 0124): every role but demo_user holds all four.
	FilesWrite   = "files.write"   // upload and delete files, the WUI upload token
	TopicsManage = "topics.manage" // move / merge / promote topics; create and edit issues
	SelfKeys     = "self.keys"     // a human's own keys and event-log writes
	ChannelsEdit = "channels.edit" // channel members, agents, invite setting, archive, delete
	// HoursRead and HoursApprove gate the team side of hours tracking
	// (specs/107 §6.1, rdb 0151): biz_owner only (owner Q5 = A); a member's
	// own hours need neither.
	HoursRead    = "hours.read"    // every member's approved hours and period states; download
	HoursApprove = "hours.approve" // approve or return a member's frozen period
	// HoursRates gates rates and labour cost (specs/107 FR-20, rdb 0222):
	// time_accountant only, the biz owner included in "no other role"; a
	// CHECK on rbac_role_permissions pins it there. Nothing reads it until
	// the accounting view (FR-19).
	HoursRates = "hours.rates"
	// HoursPrices is the permission to set and read each person's hourly
	// price in the workspace (specs/107 21.5 rule 1, rdb 0294): biz_owner
	// only, pinned there by a CHECK on rbac_role_permissions and on
	// tenant_role_grants, so the role editor cannot hand it on. It computes
	// no money: that stays hours.rates.
	HoursPrices = "hours.prices"
	// HoursNorm is the permission to set the workspace's average hours per
	// day, the soft norm a member's registered day is shown against
	// (specs/107 FR-41, rdb 0279, SPL-5440; owner HUM-10 t1 59a7062f msg
	// df038453): biz_owner, product_owner and admin. Not a cell of the role x
	// action list (spec 152): a system grant only.
	HoursNorm = "hours.norm"
	// CostsRead gates the cost lines and their coverage (specs/123 §5.1, rdb
	// 0166), not billing.manage: every member role since rdb 0229 (specs/140
	// 3.10). A workspace's holder reads that workspace's rows and the token
	// costs of the lanes working for it; only the operator workspace's admin
	// reads the estate (the hub's cost route decides, not this id).
	CostsRead = "costs.read"
	// CostsWrite is the permission to enter and delete the hand-entered cost
	// entries, cloud and hr (specs/123 16, rdb 0276, SPL-5359): the two
	// accountant roles, biz_owner and admin. The entries are the estate's
	// (rdb 0245, no tenant_id), so only a holder in the OPERATOR workspace
	// writes them (hub/cost_entries.go); elsewhere it opens nothing yet.
	CostsWrite = "costs.write"
	// VendorKeysManage is the permission to set, replace and remove the
	// workspace's own agent vendor keys and to confirm an operator-made
	// manager (spec 127 4.3 and 5.1, rdb 0232). biz_owner and admin, by
	// spec 159 section 3 (owner HUM-10 msg 87578f3a), which replaces 127's
	// "admin only". The hub also refuses it under an act-as session and for
	// an operator-made member in a workspace that holds a key until a
	// confirmed manager confirms it (hub/vendor_keys.go).
	VendorKeysManage = "vendor_keys.manage"
	// VendorLoginsManage is the permission to sign the workspace's agent
	// CLIs in and out of their vendor subscriptions from the web UI (spec
	// 192 section 2, rdb 0325): the sign-in relay /v1/signin-relay*.
	// biz_owner and admin (spec 192 Q-1 A). The hub refuses it under an
	// act-as session and for an unconfirmed operator-made manager, the same
	// two rules as VendorKeysManage (hub/signin_relay.go).
	VendorLoginsManage = "vendor_logins.manage"
)

// The 23 action ids of spec 152 3.1 (rdb 0223, build row B1). Each one's
// system grant is exactly the roles that may do the action today (3.6), so
// with no tenant_role_grants row every workspace answers as before. No hub
// site asks them yet: the site rows (B5-B7) switch each check to its id.
const (
	// Start work. The five agents.* ids (agents.reply is a steer action) go
	// to every role holding agents.command, demo_user included, so the demo
	// is unchanged.
	IssuesCreate  = "issues.create"  // file an issue
	AgentsDM      = "agents.dm"      // DM an agent
	AgentsStart   = "agents.start"   // open a new channel topic that addresses an agent
	AgentsMention = "agents.mention" // address an agent in an existing topic, the mention poke
	AgentsPost    = "agents.post"    // a plain channel post reaches the channel's agents
	// Steer.
	AgentsReply      = "agents.reply"       // a reply in a channel-less topic goes on to its agent
	IssuesEdit       = "issues.edit"        // an issue's fields, labels, discussion links; one's own delete and archive
	IssuesAssign     = "issues.assign"      // set an issue's assignee
	IssuesPrioritise = "issues.prioritise"  // an issue's priority or level, a topic's priority
	ChannelsAIAgents = "channels.ai_agents" // switch the AI agents of a channel one did not create
	MessagesKind     = "messages.kind"      // set the kind of someone else's message
	// Review and accept.
	IssuesStatus       = "issues.status"        // start, done, return, reopen an issue
	IssuesBlocker      = "issues.blocker"       // make a blocker message an issue
	TopicsChangeOthers = "topics.change_others" // edit, delete, move, merge, promote someone else's message or topic
	IssuesRemoveOthers = "issues.remove_others" // delete or archive someone else's issue; restore any archived one
	ResultsAccept      = "results.accept"       // accept or return an agent's result
	// Ship.
	ShipApprove      = "ship.approve"      // give an agent the go to release or deploy
	RoadmapPublish   = "roadmap.publish"   // the roadmap public switch; approve a roadmap goal
	MarketingPublish = "marketing.publish" // publish a marketing post
	EmbedsManage     = "embeds.manage"     // put a channel on a website
	// Administer.
	PermsEdit      = "perms.edit"      // edit the workspace role x action list
	ReportingSQL   = "reporting.sql"   // run reporting SQL
	EmbedsVisitors = "embeds.visitors" // see and handle website visitors
)

// System role ids (025 §3.2). BizOwner is the tenant owner (owner decision
// 2026-09-19: "tenant owner = biz-owner"). BizCustomer and RegularUser: owner
// 2026-09-25, "for now will have the same permissions as the Developer role".
const (
	BizOwner     = "biz_owner"
	ProductOwner = "product_owner"
	Admin        = "admin"
	Developer    = "developer"
	Tester       = "tester"
	PureAgent    = "pure_agent"
	BizCustomer  = "biz_customer"
	RegularUser  = "regular_user"
	// Architect is developer plus docs.namespaces, issues.prioritise and
	// results.accept (025 §14, rdb 0439; owner HUM-10 msg a87d03c6, poll
	// 856df542 = A). The last two are developer's too today; naming them keeps
	// them the architect's under every preset (lifecycle.go architectKeeps).
	Architect = "architect"
	// Visitor is a member who only reads (025 §14, rdb 0439): topics.read and
	// docs.read. An admin grants it like any role, unlike DemoUser and
	// ChannelGuest. rdb 0439's read_only_member policies refuse its writes in
	// the database too.
	Visitor = "visitor"
	// DemoUser is a visitor from the Internet (specs/077): read, post, talk to
	// the demo agents. Not in RoleIDs: no member route grants it, and the hub
	// grants it nothing outside the open demo workspace (hub/demo.go).
	DemoUser = "demo_user"
	// ChannelGuest is a website visitor in its one channel (specs/121 4.2,
	// rdb 0169). It holds NO permission, so no member route admits it; the
	// visitor path authorizes by its bearer token under the channel scope.
	// Not in RoleIDs.
	ChannelGuest = "channel_guest"
	// CommunityVisitor is anybody from the Internet in the public community
	// (specs/215 4.1, rdb 0441): exactly topics.read, notes.send and docs.read.
	// Not in RoleIDs, and no member route grants it (hub memberRoles).
	CommunityVisitor = "community_visitor"
	// TimeAccountant is 107's separation-of-duties role (FR-20, rdb 0222):
	// hours.read and hours.rates only, without the four permissions every
	// member role holds and without topics.read (FR-21's external seat). It
	// combines with any other role (025 §10.2). Not in RoleIDs: its invite,
	// which requires access_until, is T047's.
	TimeAccountant = "time_accountant"
	// InternalAccountant and ExternalAccountant enter the human-resource and
	// other hand-entered costs and read the cost report (specs/123 16,
	// rdb 0276, SPL-5359). internal_accountant: topics.read (every browser
	// door asks it, hub/resolve.go humanTenant), costs.read and costs.write;
	// it works alone or on top of a member role. external_accountant: costs.read
	// and costs.write, no topics.read, an outside seat ended by access_until
	// (like time_accountant); until a costs-only browser door exists it is
	// refused at that door. Both combine with any other role (025 §10.2).
	// Not in RoleIDs.
	InternalAccountant = "internal_accountant"
	ExternalAccountant = "external_accountant"
)

// Exclusive reports a role that holds a set alone (025 §10.2 rule 3, rdb
// 0201 trigger, rdb 0441): the visitor roles demo_user, channel_guest and
// community_visitor. Every check on those reads the primary role and stays
// correct with several roles per member.
func Exclusive(role string) bool {
	return role == DemoUser || role == ChannelGuest || role == CommunityVisitor
}

// RoleIDs is every system role id, in the spec's order.
var RoleIDs = []string{BizOwner, ProductOwner, Admin, Developer, Tester, PureAgent, BizCustomer, RegularUser, Architect, Visitor}

// ErrNotMember: the human holds no role in the tenant (or is disabled).
var ErrNotMember = errors.New("rbac: not a member of the tenant")

// Role is one role visible to a tenant and what it grants.
type Role struct {
	ID          string
	TenantOwner bool
	Perms       []string // sorted
}

// PermissionDoc is one catalogue row (rbac_permissions).
type PermissionDoc struct{ ID, Description string }

// Permissions is the phase-1 catalogue, in the order the spec lists it.
var Permissions = []PermissionDoc{
	{TopicsRead, "read roster, channels and topics; open the WUI socket"},
	{NotesSend, "post a note from the WUI"},
	{AgentsCommand, "command an agent through box-wui dispatch"},
	{ChannelsManage, "create channels"},
	{MembersInvite, "invite and remove members"},
	{MembersRoles, "change a member's role"},
	{BillingManage, "billing, checkout and seats of the tenant"},
	{TenantSettings, "tenant settings"},
	{KeysManage, "tenant-level keys (box pins, the box-wui pin)"},
	{AuditRead, "see the tenant audit trail"},
	{MembersImpersonate, "act as a member through a temporary clone"},
	{AgentsJoin, "mint, list and revoke agent join tokens, and revoke one seat from the WUI"},
	{DocsRead, "read the workspace docs"},
	{DocsWrite, "create, edit and delete the workspace docs"},
	{DocsNamespaces, "create, edit, move and delete the workspace's doc namespaces"},
	{FilesWrite, "upload and delete files"},
	{TopicsManage, "move, merge and promote topics; create and edit issues"},
	{SelfKeys, "add and revoke one's own keys; write one's own event log"},
	{ChannelsEdit, "add or remove channel members and agents; archive or delete a channel"},
	{HoursRead, "see every member's approved hours and period states; download them"},
	{HoursApprove, "approve or return a member's frozen hours period"},
	{HoursRates, "see rates and labour cost; compute approved hours x rate"},
	{HoursPrices, "set and read each person's hourly price"},
	{HoursNorm, "set the workspace's average hours per day"},
	{CostsRead, "see the cost lines and coverage of the workspace (the estate in the operator workspace)"},
	{CostsWrite, "enter and delete the hand-entered cost entries (cloud, hr); the operator workspace's only today"},
	{IssuesCreate, "file an issue"},
	{AgentsDM, "DM an agent"},
	{AgentsStart, "open a new channel topic that addresses an agent"},
	{AgentsMention, "address an agent in an existing topic; the mention poke"},
	{AgentsPost, "a plain channel post reaches the channel's agents"},
	{AgentsReply, "a reply in a channel-less topic goes on to its agent"},
	{IssuesEdit, "edit an issue, its labels and discussion links; delete or archive one's own issue"},
	{IssuesAssign, "set an issue's assignee"},
	{IssuesPrioritise, "set an issue's priority or level, and a topic's priority"},
	{ChannelsAIAgents, "switch the AI agents of a channel one did not create"},
	{MessagesKind, "set the kind of someone else's message"},
	{IssuesStatus, "change an issue's status: start, done, return, reopen"},
	{IssuesBlocker, "make a blocker message an issue"},
	{TopicsChangeOthers, "edit, delete, move, merge or promote someone else's message or topic"},
	{IssuesRemoveOthers, "delete or archive someone else's issue; restore any archived issue"},
	{ResultsAccept, "accept or return an agent's result"},
	{ShipApprove, "give an agent the go to release or deploy"},
	{RoadmapPublish, "make the workspace roadmap public or private; approve a roadmap goal"},
	{MarketingPublish, "publish a marketing post"},
	{EmbedsManage, "put a channel on a website: embeds and their keys"},
	{PermsEdit, "edit the workspace role x action list"},
	{ReportingSQL, "run reporting SQL"},
	{EmbedsVisitors, "see and handle website visitors: lead, block"},
	{VendorKeysManage, "set, replace and remove the workspace's agent vendor keys; confirm an operator-made manager"},
	{VendorLoginsManage, "sign the workspace's agent CLIs in and out of their vendor subscriptions"},
}

// Defaults is the system role seed (025 §3.2, OQ-1..8 defaults; rdb 0021,
// 0029, 0039, 0074, 0119, 0123, 0124, 0151, 0166, 0222). biz_owner holds every permission but agents.join and hours.rates:
// rdb 0039 had made members.invite the admin's only, and 0074 returns it
// (owner 2026-09-28, specs/046: "the admins and the biz_owners of the tenant
// can CRUD users"); agents.join is admin only (specs/073 §4.7, Q1). rdb 0124
// gives every role files.write, topics.manage, self.keys and channels.edit, and adds
// demo_user without them (specs/077). rdb 0151 gives hours.read and
// hours.approve to biz_owner alone (specs/107 §6.1, owner Q5 = A). rdb 0166
// gives costs.read to biz_owner and admin (specs/123 §5.1, owner Q-1 = A),
// rdb 0229 to every member role (specs/140 3.10, owner t1 f3ed0eed msg
// 1bb1f74b: "all of the roles should be able to check those costs"); never
// demo_user, channel_guest or time_accountant (an add-on role pinned to the
// two hours ids, FR-20).
// rdb 0169 adds channel_guest with no permission (specs/121). rdb 0222 adds
// time_accountant with hours.read and hours.rates, built without withMember
// (specs/107 FR-20, FR-21). rdb 0223 adds the 23 action ids of spec 152 3.1,
// each granted to the roles that may do it today (3.6): the five agents.*
// ids ride with agents.command (withAgents, demo_user included), the five
// open issue ids with topics.manage (withMember, never demo_user), the rest
// go to the roles their site names today. rdb 0232 adds vendor_keys.manage
// to biz_owner and admin (spec 159 section 3, spec 127 4.3). rdb 0276 adds
// costs.write to biz_owner and admin, internal_accountant with topics.read,
// costs.read and costs.write, external_accountant with the two costs ids
// only (specs/123 16, SPL-5359). rdb 0279 adds hours.norm to biz_owner,
// product_owner and admin (specs/107 FR-41, SPL-5440). rdb 0294 adds
// hours.prices to biz_owner alone, pinned there by a CHECK (specs/107 21.5
// rule 1, SPL-5871). rdb 0325 adds vendor_logins.manage to biz_owner and
// admin (spec 192 section 2, Q-1 A). rdb 0349 adds docs.namespaces to
// biz_owner, product_owner and admin (spec 137 namespaces.md Q1 = A). rdb
// 0439 adds architect and visitor (025 §14, SPL-9220).
var Defaults = []Role{
	{ID: BizOwner, TenantOwner: true, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage,
		MembersInvite, MembersRoles, BillingManage, TenantSettings, KeysManage, AuditRead, MembersImpersonate, DocsRead, DocsWrite,
		HoursRead, HoursApprove,
		ChannelsAIAgents, MessagesKind, IssuesBlocker, TopicsChangeOthers, IssuesRemoveOthers, ResultsAccept, ShipApprove,
		RoadmapPublish, MarketingPublish, EmbedsManage, PermsEdit, EmbedsVisitors, VendorKeysManage, VendorLoginsManage, CostsWrite, HoursNorm, HoursPrices, DocsNamespaces)...)},
	{ID: ProductOwner, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage, AuditRead, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove, HoursNorm, DocsNamespaces)...)},
	{ID: Admin, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage,
		MembersInvite, MembersRoles, TenantSettings, KeysManage, AuditRead, MembersImpersonate, AgentsJoin, DocsRead, DocsWrite,
		ChannelsAIAgents, MessagesKind, TopicsChangeOthers, IssuesRemoveOthers, ResultsAccept, ShipApprove,
		RoadmapPublish, PermsEdit, ReportingSQL, EmbedsVisitors, VendorKeysManage, VendorLoginsManage, CostsWrite, HoursNorm, DocsNamespaces)...)},
	{ID: Developer, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove)...)},
	{ID: Tester, Perms: withMember(TopicsRead, NotesSend, DocsRead, DocsWrite)},
	{ID: PureAgent, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove)...)},
	{ID: BizCustomer, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove)...)},
	{ID: RegularUser, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove)...)},
	{ID: Architect, Perms: withMember(withAgents(TopicsRead, NotesSend, AgentsCommand, ChannelsManage, DocsRead, DocsWrite,
		ResultsAccept, ShipApprove, DocsNamespaces)...)},
	{ID: Visitor, Perms: sorted(TopicsRead, DocsRead)},
	{ID: DemoUser, Perms: sorted(withAgents(TopicsRead, NotesSend, AgentsCommand, DocsRead)...)},
	{ID: ChannelGuest, Perms: []string{}},                                  // empty, not nil: the store reads '{}'
	{ID: CommunityVisitor, Perms: sorted(TopicsRead, NotesSend, DocsRead)}, // rdb 0441
	{ID: TimeAccountant, Perms: sorted(HoursRead, HoursRates)},
	{ID: InternalAccountant, Perms: sorted(CostsRead, CostsWrite, TopicsRead)},
	{ID: ExternalAccountant, Perms: sorted(CostsRead, CostsWrite)},
}

// withMember is p plus the four permissions every member role but visitor
// holds and demo_user does not (rdb 0124), the five issue ids that ride with
// topics.manage (rdb 0223) and costs.read (rdb 0229), sorted.
func withMember(p ...string) []string {
	return sorted(append(p, FilesWrite, TopicsManage, SelfKeys, ChannelsEdit,
		IssuesCreate, IssuesEdit, IssuesAssign, IssuesPrioritise, IssuesStatus, CostsRead)...)
}

// withAgents is p plus the five agents.* ids every agents.command holder
// holds (rdb 0223, spec 152 3.6).
func withAgents(p ...string) []string {
	return append(p, AgentsDM, AgentsStart, AgentsMention, AgentsPost, AgentsReply)
}

// DefaultRoles is Defaults keyed by id (a fresh map each call).
func DefaultRoles() map[string]Role {
	out := make(map[string]Role, len(Defaults))
	for _, r := range Defaults {
		out[r.ID] = r
	}
	return out
}

// Legacy maps the 010 role names still accepted as INPUT (old scripts,
// `spool hub-invite --role owner`) to their 025 ids; anything else is itself.
func Legacy(role string) string {
	switch role {
	case "owner":
		return BizOwner
	case "member":
		return Developer
	}
	return role
}

func sorted(p ...string) []string {
	sort.Strings(p)
	return p
}

// Access is one human's standing in one tenant. A member holds a SET of
// roles (025 §10.2, rdb 0201): Role is the primary one, Roles the whole set
// (the primary first), Perms the union of their grants, and TenantOwner
// holds when any role of the set is a tenant owner.
type Access struct {
	HumanID     string
	Role        string
	Roles       []string
	TenantOwner bool
	Perms       map[string]bool
}

// Has reports whether role is in the member's set.
func (a Access) Has(role string) bool {
	for _, r := range a.Roles {
		if r == role {
			return true
		}
	}
	return false
}

// ReadOnly reports a member whose only role is visitor (025 §14): the routes
// that ask no permission of a member's own small writes refuse it. Next to
// any other role the member keeps what that role may do.
func (a Access) ReadOnly() bool { return len(a.Roles) == 1 && a.Roles[0] == Visitor }

// HasAny reports whether any of roles is in the member's set.
func (a Access) HasAny(roles ...string) bool {
	for _, r := range roles {
		if a.Has(r) {
			return true
		}
	}
	return false
}

// accessOf is the standing the set grants: the union of its roles' grants. A
// role the tenant cannot see grants nothing.
func accessOf(humanID string, set []string, roles map[string]Role) Access {
	a := Access{HumanID: humanID, Roles: append([]string(nil), set...), Perms: map[string]bool{}}
	if len(set) > 0 {
		a.Role = set[0]
	}
	for _, id := range set {
		r, ok := roles[id]
		if !ok {
			continue
		}
		a.TenantOwner = a.TenantOwner || r.TenantOwner
		for _, p := range r.Perms {
			a.Perms[p] = true
		}
	}
	return a
}

// Can reports one permission.
func (a Access) Can(perm string) bool { return a.Perms[perm] }

// List is the granted permissions, sorted.
func (a Access) List() []string {
	out := make([]string, 0, len(a.Perms))
	for p, ok := range a.Perms {
		if ok {
			out = append(out, p)
		}
	}
	sort.Strings(out)
	return out
}

// Covers reports perms(role) ⊆ perms(a): the no-escalation rule (025 §3.4).
// The tenant owner covers every role: it held every permission until
// agents.join (specs/073 §4.7), which is admin only for the session that
// mints, not a bar on the owner appointing or managing an admin.
func (a Access) Covers(r Role) bool {
	if a.TenantOwner {
		return true
	}
	for _, p := range r.Perms {
		if !a.Perms[p] {
			return false
		}
	}
	return true
}

// CoversAccess reports perms(b) ⊆ perms(a). With the strict form (a covers b
// AND b does not cover a) it is the act-as role ceiling (specs/054): an admin
// may clone a strictly-lower member, never a peer admin or the owner. The
// tenant owner covers everyone, as in Covers.
func (a Access) CoversAccess(b Access) bool {
	if a.TenantOwner {
		return true
	}
	for p, ok := range b.Perms {
		if ok && !a.Perms[p] {
			return false
		}
	}
	return true
}

// Source is the store side: the human's role (ErrNotMember when none) and the
// roles visible to a tenant.
type Source interface {
	MemberRole(ctx context.Context, humanID, tenant string) (string, error)
	TenantRoles(ctx context.Context, tenant string) (map[string]Role, error)
}

// SetSource is a Source that also answers the member's whole role set (rdb
// 0201): the primary first, the rest sorted; ErrNotMember when none. The
// Authorizer grants the union of the set when its Source is one, and the
// primary role alone otherwise.
type SetSource interface {
	Source
	MemberRoles(ctx context.Context, humanID, tenant string) ([]string, error)
}

// DefaultTTL is how long a tenant's role table is cached (025 FR-004).
const DefaultTTL = time.Minute

// Authorizer answers Access with the role table cached per tenant for TTL.
// The membership lookup is never cached: a removed or demoted member loses
// access on the next request.
type Authorizer struct {
	Src Source
	TTL time.Duration    // 0 = DefaultTTL
	Now func() time.Time // nil = time.Now

	mu    sync.Mutex
	roles map[string]cached
}

type cached struct {
	at    time.Time
	roles map[string]Role
}

// Roles returns the roles visible to tenant (cached).
func (z *Authorizer) Roles(ctx context.Context, tenant string) (map[string]Role, error) {
	now := time.Now
	if z.Now != nil {
		now = z.Now
	}
	ttl := z.TTL
	if ttl <= 0 {
		ttl = DefaultTTL
	}
	z.mu.Lock()
	c, ok := z.roles[tenant]
	z.mu.Unlock()
	if ok && now().Sub(c.at) < ttl {
		return c.roles, nil
	}
	roles, err := z.Src.TenantRoles(ctx, tenant)
	if err != nil {
		return nil, err
	}
	z.mu.Lock()
	if z.roles == nil {
		z.roles = map[string]cached{}
	}
	z.roles[tenant] = cached{at: now(), roles: roles}
	z.mu.Unlock()
	return roles, nil
}

// Invalidate drops tenant's cached role table.
func (z *Authorizer) Invalidate(tenant string) {
	z.mu.Lock()
	delete(z.roles, tenant)
	z.mu.Unlock()
}

// Access is the human's roles and permissions in tenant: the union over the
// member's role set (025 §10.2). ErrNotMember when the human holds no role; a
// role the tenant cannot see grants nothing (an Access with no permissions,
// never an error the caller could mistake for "allow"). Any other error: deny.
func (z *Authorizer) Access(ctx context.Context, humanID, tenant string) (Access, error) {
	var set []string
	if ss, ok := z.Src.(SetSource); ok {
		s, err := ss.MemberRoles(ctx, humanID, tenant)
		if err != nil {
			return Access{}, err
		}
		set = s
	} else {
		role, err := z.Src.MemberRole(ctx, humanID, tenant)
		if err != nil {
			return Access{}, err
		}
		set = []string{role}
	}
	if len(set) == 0 {
		return Access{}, ErrNotMember
	}
	roles, err := z.Roles(ctx, tenant)
	if err != nil {
		return Access{}, err
	}
	return accessOf(humanID, set, roles), nil
}

// Can reports one permission; every error is a deny.
func (z *Authorizer) Can(ctx context.Context, humanID, tenant, perm string) bool {
	a, err := z.Access(ctx, humanID, tenant)
	return err == nil && a.Can(perm)
}

// Fixed grants every caller the Defaults role it names. It is a seam for
// tests and lde rigs whose humans come from a session stub, never a store.
type Fixed string

// Access answers the fixed role's Defaults grants.
func (f Fixed) Access(ctx context.Context, humanID, tenant string) (Access, error) {
	return FixedSet{string(f)}.Access(ctx, humanID, tenant)
}

// Roles answers Defaults.
func (Fixed) Roles(context.Context, string) (map[string]Role, error) { return DefaultRoles(), nil }

// FixedSet is Fixed for a member holding several roles (025 §10.2): every
// caller holds the set, the first role primary, with the union of their
// Defaults grants. A role Defaults does not name is ErrNotMember.
type FixedSet []string

// Access answers the union of the set's Defaults grants.
func (f FixedSet) Access(_ context.Context, humanID, _ string) (Access, error) {
	roles := DefaultRoles()
	if len(f) == 0 {
		return Access{}, ErrNotMember
	}
	for _, id := range f {
		if _, ok := roles[id]; !ok {
			return Access{}, ErrNotMember
		}
	}
	return accessOf(humanID, f, roles), nil
}

// Roles answers Defaults.
func (FixedSet) Roles(context.Context, string) (map[string]Role, error) { return DefaultRoles(), nil }
