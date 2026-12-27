package store

import (
	"context"
	"maps"
	"slices"
	"time"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Memory's half of workspace_delete.go, the same contract on the rows the
// unit tests and the hub's tests keep in a Memory: the maps memWsRows lists.
// The one list serves the counts and the drop, so what is counted is what
// goes. Drivers that keep their rows beside the store (auth replica, vendor
// logins, password credentials, calendar connections, marketing, file streams)
// are not in it: no count names them. Postgres reads its tables from the catalogue.

// memDeletions is each Memory's workspace_deletion_journal, oldest first,
// guarded by the store's s.mu as memCancels is.
var memDeletions = map[*Memory][]WorkspaceDeletion{}

// memWsRow is one table: how many rows a workspace has in it, and their drop.
type memWsRow struct {
	name string
	n    func() int64
	drop func()
}

// memWsMap is a map whose keys belong to a workspace when own says so.
func memWsMap[K comparable, V any](name string, m map[K]V, own func(K, V) bool) memWsRow {
	return memWsRow{name, func() int64 {
		var n int64
		for k, v := range m {
			if own(k, v) {
				n++
			}
		}
		return n
	}, func() { maps.DeleteFunc(m, own) }}
}

func memWs1[V any](name string, m map[string]V, tenant string) memWsRow {
	return memWsMap(name, m, func(k string, _ V) bool { return k == tenant })
}

func memWs2[V any](name string, m map[[2]string]V, tenant string) memWsRow {
	return memWsMap(name, m, func(k [2]string, _ V) bool { return k[0] == tenant })
}

func memWs3[V any](name string, m map[[3]string]V, tenant string) memWsRow {
	return memWsMap(name, m, func(k [3]string, _ V) bool { return k[0] == tenant })
}

func memWsSlice[V any](name string, rows *[]V, own func(V) bool) memWsRow {
	return memWsRow{name, func() int64 {
		var n int64
		for _, r := range *rows {
			if own(r) {
				n++
			}
		}
		return n
	}, func() { *rows = slices.DeleteFunc(*rows, own) }}
}

// memWsRows is phase B and C on Memory. The caller holds s.mu.
func (s *Memory) memWsRows(tenant string) []memWsRow {
	s.hum.init()
	s.iss.init()
	rows := []memWsRow{
		memWs1("tenants", s.tenants, tenant), memWs2("pins", s.pins, tenant), memWs2("boxes", s.boxes, tenant),
		memWs2("roster", s.roster, tenant), memWs3("agent_seats", s.seats, tenant),
		memWsSlice("pins_history", &s.history, func(h memHist) bool { return h.tenant == tenant }),
		memWsMap("agent_join_tokens", s.joins, func(_ string, j *JoinToken) bool { return j.TenantID == tenant }),
		memWs2("messages", s.messages, tenant), memWs3("deliveries", s.deliveries, tenant),
		memWs2("message_revisions", s.revisions, tenant), memWs2("message_kind_changes", s.kindChanges, tenant),
		memWs2("message_reactions", s.reactions, tenant), memWs3("read_marks", s.readMarks, tenant),
		memWs3("flow_watches", s.flowWatches, tenant), memWs3("flow_events", s.flowEvents, tenant),
		memWs3("fleet_leases", s.leases, tenant), memWs3("fleet_lanes", s.lanes, tenant),
		memWs3("agent_id_aliases", s.aliases, tenant), memWs3("fleet_asks", s.asks, tenant),
		memWs2("channels", s.ch.rows, tenant), memWs2("channels.archived", s.ch.archived, tenant),
		memWs2("channel_subscriptions", s.ch.subs, tenant), memWs2("channel_humans", s.ch.humans, tenant),
		memWs2("tenant_memberships", s.hum.members, tenant), memWs2("tenant_invites", s.hum.invites, tenant),
		memWs1("issues", s.iss.rows, tenant), memWs1("issues.archived", s.iss.archived, tenant),
		memWs1("issues.deleted", s.iss.gone, tenant), memWs1("issue_labels", s.iss.labels, tenant),
		memWs1("issue_events", s.iss.history, tenant), memWs1("issue_discussions", s.iss.links, tenant),
		memWs1("calendar_events", s.cal.events, tenant), memWs1("price_plans", memPlans[s], tenant),
		memWs1("workspace_vendor_keys", s.vendorKeys, tenant),
		memWsSlice("workspace_vendor_key_audit", &s.vendorKeyAudit, func(a memVendorKeyAudit) bool { return a.tenant == tenant }),
		memWsMap("lane_console", s.laneConsole, func(k laneConsoleKey, _ *LaneConsole) bool { return k.tenant == tenant }),
		memWsMap("scheduled_tasks", s.tasksLocked(), func(_ string, t ScheduledTask) bool { return t.TenantID == tenant }),
		memWs2("scheduled_task_runs", s.taskRunsLocked(), tenant),
		memWs3("workspace_use_minutes", s.useLocked().ws, tenant),
	}
	return append(rows, s.memWsBilling(tenant)...)
}

// memWsBilling is the tables of which D8 keeps a part: the drop leaves the
// paid rows, and the host until it is removed.
func (s *Memory) memWsBilling(tenant string) []memWsRow {
	s.pay.init()
	inv := memWsMap("private_workspace_invoices", memInvoices[s], func(_ string, i Invoice) bool { return i.Tenant == tenant })
	inv.drop = func() {
		maps.DeleteFunc(memInvoices[s], func(_ string, i Invoice) bool { return i.Tenant == tenant && i.PaidAt == nil })
	}
	co := memWsMap("payment_checkouts", s.pay.checkouts, func(_ string, c *Checkout) bool { return c.TenantID == tenant })
	co.drop = func() {
		maps.DeleteFunc(s.pay.checkouts, func(_ string, c *Checkout) bool { return c.TenantID == tenant && c.Status != CheckoutPaid })
		for _, c := range s.pay.checkouts {
			if c.TenantID == tenant {
				c.ClaimHash, c.MailClaimHash, c.RootPubKey = nil, nil, nil
				c.Email, c.Locale, c.Org, c.App = "", "", "", ""
			}
		}
	}
	host := memWs1("tenant_hosts", s.hosts, tenant)
	host.drop = func() {
		if h, ok := s.hosts[tenant]; ok && h.Status == "removed" {
			delete(s.hosts, tenant)
		} else if ok {
			h.Status = "removing"
			s.hosts[tenant] = h
		}
	}
	can := memWs1("workspace_cancellations", memCancels[s], tenant)
	can.drop = func() {
		if len(s.memWsPaid(tenant)) == 0 {
			delete(memCancels[s], tenant)
		}
	}
	return []memWsRow{inv, co, host, can,
		memWsSlice("operator_audit", &s.opAudit, func(a OperatorAudit) bool { return a.TenantID == tenant })}
}

// memWsPaid is the paid billing rows of tenant by table; empty = it never paid.
func (s *Memory) memWsPaid(tenant string) map[string]int64 {
	out := map[string]int64{}
	for _, i := range memInvoices[s] {
		if i.Tenant == tenant && i.PaidAt != nil {
			out["private_workspace_invoices"]++
		}
	}
	for _, c := range s.pay.checkouts {
		if c.TenantID == tenant && c.Status == CheckoutPaid {
			out["payment_checkouts"]++
		}
	}
	return out
}

func (s *Memory) memWsRetained(tenant string) map[string]int64 {
	out := s.memWsPaid(tenant)
	if _, ok := memCancels[s][tenant]; ok && len(out) > 0 {
		out["workspace_cancellations"] = 1
	}
	for _, a := range s.opAudit {
		if a.TenantID == tenant && a.Action == AuditDeleteWorkspace {
			out["operator_audit"]++
		}
	}
	return out
}

// memWsRefs is phase A on Memory: the rows elsewhere that name tenant.
func (s *Memory) memWsRefs(tenant string) []memWsRow {
	tasks := s.tasksLocked()
	rows := []memWsRow{
		memWsMap("human_pending_emails.added_in", s.hum.pending, func(_ string, p memPending) bool { return p.addedIn == tenant }),
		{"scheduled_tasks.instance_tenants", func() (n int64) {
			for _, t := range tasks {
				if slices.Contains(t.InstanceTenants, tenant) {
					n++
				}
			}
			return n
		}, func() { memWsDropTaskTarget(tasks, tenant) }},
		{"issue_discussions.origin_tenant", func() (n int64) {
			s.iss.eachOrigin(tenant, func(_ string, _ int, ls []IssueDiscussion) { n += int64(len(ls)) })
			return n
		}, func() { s.iss.dropOrigin(tenant) }},
	}
	return slices.Concat(rows, s.memWsRealmRefs(tenant), memWsNoteRefs(s.notesLocked().byPerson, tenant))
}

// memWsRealmRefs is the receipts and profiles of phase A.
func (s *Memory) memWsRealmRefs(tenant string) []memWsRow {
	s.realm.init()
	return []memWsRow{
		{"personal.hours_receipts", func() (n int64) {
			for _, rs := range s.realm.receipts {
				for _, r := range rs {
					if r.WorkspaceID == tenant {
						n++
					}
				}
			}
			return n
		}, func() {
			for p, rs := range s.realm.receipts {
				s.realm.receipts[p] = slices.DeleteFunc(rs, func(r RealmReceipt) bool { return r.WorkspaceID == tenant })
			}
		}},
		{"personal.receipt_due", func() (n int64) {
			for _, due := range s.realm.due {
				if _, ok := due[tenant]; ok {
					n++
				}
			}
			return n
		}, func() {
			for _, due := range s.realm.due {
				delete(due, tenant)
			}
		}},
		{"personal.profile.primary_workspace_id", func() (n int64) {
			for _, p := range s.realm.profiles {
				if p.PrimaryWorkspaceID == tenant {
					n++
				}
			}
			return n
		}, func() {
			for who, p := range s.realm.profiles {
				if p.PrimaryWorkspaceID == tenant {
					p.PrimaryWorkspaceID = ""
					s.realm.profiles[who] = p
				}
			}
		}},
	}
}

// memWsNoteRefs is the notes of phase A; a note itself is its person's and stays.
func memWsNoteRefs(notes map[string]map[string]*Note, tenant string) []memWsRow {
	return []memWsRow{
		{"personal.note_links", func() (n int64) {
			memEachNote(notes, func(note *Note) {
				for _, l := range note.Links {
					if l.WorkspaceID == tenant {
						n++
					}
				}
			})
			return n
		}, func() {
			memEachNote(notes, func(note *Note) {
				note.Links = slices.DeleteFunc(note.Links, func(l NoteLink) bool { return l.WorkspaceID == tenant })
			})
		}},
		{"personal.notes.ask_workspace_id", func() (n int64) {
			memEachNote(notes, func(note *Note) {
				if note.AskWorkspaceID == tenant {
					n++
				}
			})
			return n
		}, func() {
			memEachNote(notes, func(note *Note) {
				if note.AskWorkspaceID == tenant {
					note.AskWorkspaceID, note.AskMsgID, note.AddedByAgent = "", "", ""
				}
			})
		}},
	}
}

func memEachNote(byPerson map[string]map[string]*Note, fn func(*Note)) {
	for _, notes := range byPerson {
		for _, n := range notes {
			fn(n)
		}
	}
}

// memWsDropTaskTarget: an instance task for tenant alone goes, since an
// empty list means every workspace; one for more loses the entry.
func memWsDropTaskTarget(tasks map[string]ScheduledTask, tenant string) {
	for id, t := range tasks {
		if !slices.Contains(t.InstanceTenants, tenant) {
			continue
		}
		t = taskCopy(t)
		t.InstanceTenants = slices.DeleteFunc(t.InstanceTenants, func(w string) bool { return w == tenant })
		if len(t.InstanceTenants) == 0 {
			delete(tasks, id)
		} else {
			tasks[id] = t
		}
	}
}

// eachOrigin calls fn with the links another workspace's issue has into origin.
func (m *memIssues) eachOrigin(origin string, fn func(tenant string, number int, into []IssueDiscussion)) {
	for tenant, byNum := range m.links {
		for number, ls := range byNum {
			into := slices.DeleteFunc(slices.Clone(ls), func(l IssueDiscussion) bool { return l.OriginTenant != origin })
			if tenant != origin && len(into) > 0 {
				fn(tenant, number, into)
			}
		}
	}
}

// dropOrigin removes those links; an issue left with none links to its own backlog.
func (m *memIssues) dropOrigin(origin string) {
	m.eachOrigin(origin, func(tenant string, number int, _ []IssueDiscussion) {
		keep := slices.DeleteFunc(slices.Clone(m.links[tenant][number]), func(l IssueDiscussion) bool { return l.OriginTenant == origin })
		if len(keep) == 0 {
			keep = []IssueDiscussion{{TaskID: IssueDiscussionDefault(tenant), LinkedBy: "workspace-delete", LinkedAt: time.Now().UTC()}}
		}
		m.links[tenant][number] = keep
	})
}

// memWsCounts is the door's counts on Memory. The caller holds s.mu.
func (s *Memory) memWsCounts(tenant string) map[string]int64 {
	out := map[string]int64{}
	for _, r := range slices.Concat(s.memWsRefs(tenant), s.memWsRows(tenant)) {
		out[r.name] = r.n()
	}
	return out
}

// memWsSolo is the members of tenant with no other workspace.
func (s *Memory) memWsSolo(tenant string) []string {
	var solo []string
	for k := range s.hum.members {
		if k[0] == tenant && !s.hum.realElsewhere(k[1], tenant) {
			solo = append(solo, k[1])
		}
	}
	return solo
}

// dropHuman is wsDelPeople on Memory: rdb's cascade from humans, and the use rows.
func (s *Memory) dropHuman(hum string) {
	delete(s.hum.humans, hum)
	maps.DeleteFunc(s.hum.identities, func(_ [2]string, i *memIdent) bool { return i.human == hum })
	maps.DeleteFunc(s.hum.pending, func(_ string, p memPending) bool { return p.human == hum })
	maps.DeleteFunc(s.hum.links, func(k [2]string, _ string) bool { return k[0] == hum || k[1] == hum })
	delete(s.revokedAt, hum)
	maps.DeleteFunc(s.useLocked().hub, func(k [2]string, _ *memUseRow) bool { return k[0] == hum })
	delete(s.realm.profiles, hum)
	delete(s.realm.limits, hum)
	delete(s.realm.receipts, hum)
	delete(s.realm.due, hum)
	delete(s.notesLocked().byPerson, hum)
	if s.contacts != nil {
		delete(s.contacts.byPerson, hum)
		delete(s.contacts.binds, hum)
	}
	s.keys.rows = slices.DeleteFunc(s.keys.rows, func(k *HumanKey) bool { return k.HumanID == hum })
	s.events.rows = slices.DeleteFunc(s.events.rows, func(e HumanEvent) bool { return e.HumanID == hum })
}

// wsDelLock is wsDelTx on Memory: the guard, then s.mu held until unlock.
func (s *Memory) wsDelLock(act WorkspaceDeleteAct) (unlock func(), err error) {
	s.mu.Lock()
	if err := act.check(s.operatorTenant); err != nil {
		s.mu.Unlock()
		return nil, err
	}
	return s.mu.Unlock, nil
}

// WorkspaceDeleteInventory is the Memory twin (WorkspaceDeletes). Memory
// keeps no custom roles, so RoleRefs is 0.
func (s *Memory) WorkspaceDeleteInventory(_ context.Context, act WorkspaceDeleteAct) (WorkspaceInventory, error) {
	unlock, err := s.wsDelLock(act)
	if err != nil {
		return WorkspaceInventory{}, err
	}
	defer unlock()
	t, ok := s.tenants[act.Tenant]
	inv := WorkspaceInventory{Tenant: act.Tenant, Exists: ok, SuspendedAt: t.SuspendedAt, Counts: s.memWsCounts(act.Tenant),
		Retained: s.memWsRetained(act.Tenant), Provenance: map[string]int64{}, SoloAccounts: int64(len(s.memWsSolo(act.Tenant)))}
	inv.SharedAccounts = inv.Counts["tenant_memberships"] - inv.SoloAccounts
	for _, a := range s.opAudit {
		if a.ActorTenant == act.Tenant && a.TenantID != act.Tenant {
			inv.Provenance["operator_audit.actor_tenant"]++
		}
	}
	return inv, nil
}

// FreezeWorkspace is the Memory twin (WorkspaceDeletes).
func (s *Memory) FreezeWorkspace(_ context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceFreeze, error) {
	unlock, err := s.wsDelLock(act)
	if err != nil {
		return WorkspaceFreeze{}, err
	}
	defer unlock()
	t, ok := s.tenants[act.Tenant]
	if !ok {
		return WorkspaceFreeze{}, ErrNotFound
	}
	at := now.UTC().Truncate(time.Microsecond)
	if t.SuspendedAt.IsZero() {
		t.SuspendedAt = at
		s.tenants[act.Tenant] = t
	}
	f := WorkspaceFreeze{SuspendedAt: t.SuspendedAt, RevokedBoxes: s.revokeTenantPins(act.Tenant, at)}
	for _, j := range s.joins {
		if j.TenantID == act.Tenant && j.State() == "open" {
			j.RevokedAt = &at
			f.RevokedTokens++
		}
	}
	delete(s.boxJoinOn, act.Tenant)
	s.opAudit = append(s.opAudit, act.freezeAudit(f, at))
	return f, nil
}

// EraseWorkspace is the Memory twin (WorkspaceDeletes).
func (s *Memory) EraseWorkspace(_ context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error) {
	unlock, err := s.wsDelLock(act)
	if err != nil {
		return WorkspaceDeletion{}, err
	}
	defer unlock()
	at := now.UTC().Truncate(time.Microsecond)
	t, exists := s.tenants[act.Tenant]
	if exists && !t.Suspended() {
		return WorkspaceDeletion{}, ErrWorkspaceNotFrozen
	}
	i := s.memDeletionLast(act.Tenant)
	if exists || i < 0 {
		before := s.memWsCounts(act.Tenant)
		if !exists && !anyAbove0(before) {
			return WorkspaceDeletion{}, ErrNotFound
		}
		memDeletions[s] = append(memDeletions[s], WorkspaceDeletion{ID: uuid.New(), Tenant: act.Tenant, StartedAt: at,
			OffsiteScrubDueAt: at.AddDate(0, 0, DeleteScrubDays), Before: before})
		i = len(memDeletions[s]) - 1
	}
	d := &memDeletions[s][i]
	solo := s.memWsSolo(act.Tenant)
	for _, r := range slices.Concat(s.memWsRefs(act.Tenant), s.memWsRows(act.Tenant)) {
		r.drop()
	}
	s.dropTenant(act.Tenant)
	for _, hum := range solo {
		s.dropHuman(hum)
	}
	s.memTombstone(act, at)
	s.opAudit = append(s.opAudit, act.deleteAudit(*d, at))
	d.Status, d.FinishedAt, d.After = DeletionInProgress, time.Time{}, s.memWsCounts(act.Tenant)
	d.split(s.memWsRetained(act.Tenant))
	return *d, nil
}

// memTombstone is wsDelTombstone on Memory.
func (s *Memory) memTombstone(act WorkspaceDeleteAct, at time.Time) {
	if len(s.memWsPaid(act.Tenant)) == 0 {
		return
	}
	c, ok := memCancels[s][act.Tenant]
	if !ok {
		c = newWorkspaceCancel(act.Tenant, act.ActorTenant, act.ActorHum, at)
	}
	if c.PurgedAt == nil {
		gone := c.PurgeAfter
		if at.After(gone) {
			gone = at
		}
		c.PurgedAt = &gone
	}
	if memCancels[s] == nil {
		memCancels[s] = map[string]WorkspaceCancel{}
	}
	memCancels[s][act.Tenant] = c
}

// memDeletionLast is the index of tenant's last journal row, -1 = none.
func (s *Memory) memDeletionLast(tenant string) int {
	for i := len(memDeletions[s]) - 1; i >= 0; i-- {
		if memDeletions[s][i].Tenant == tenant {
			return i
		}
	}
	return -1
}

// VerifyWorkspaceDelete is the Memory twin (WorkspaceDeletes).
func (s *Memory) VerifyWorkspaceDelete(_ context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error) {
	unlock, err := s.wsDelLock(act)
	if err != nil {
		return WorkspaceDeletion{}, err
	}
	defer unlock()
	i := s.memDeletionLast(act.Tenant)
	if i < 0 {
		return WorkspaceDeletion{}, ErrNotFound
	}
	d := &memDeletions[s][i]
	d.After = s.memWsCounts(act.Tenant)
	d.split(s.memWsRetained(act.Tenant))
	d.Status, d.FinishedAt = d.verdict(), now.UTC().Truncate(time.Microsecond)
	return *d, nil
}
