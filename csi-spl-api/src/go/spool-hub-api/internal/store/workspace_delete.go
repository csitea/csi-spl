package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// The full delete of a workspace, store half (spec 203 row B3, SPL-9508).
// Owner HUM-10, t1 c9b7c495: "we need to enable the full deletion of all of
// the data of a workspace"; decisions D1..D11, spec 203 section 0. Unlike
// CancelWorkspace + PurgeDueWorkspaces (workspace_cancel.go) it takes any
// workspace that is not protected, waits no 30 days, and leaves no row of it
// behind but the ones D8 names. The steps, each its own transaction:
//
//	WorkspaceDeleteInventory  Phase 1: counts only, changes nothing.
//	FreezeWorkspace           Phase 2: suspended, every pin and open join
//	                          token revoked, box joins off.
//	EraseWorkspace            Phase 5: ONE operator transaction, A to D below.
//	VerifyWorkspaceDelete     Phase 8: the re-count, into the journal.
//
// An erase that stops half way leaves nothing changed; run again, it starts
// over. Run again after its commit, it clears what is left (the tenant_hosts
// row, once Phase 6 has marked it removed) and keeps the first journal row.

// DeleteScrubDays is when the off-site file copy is scrubbed (D7).
const DeleteScrubDays = 30

// AuditDeleteWorkspace is the one operator_audit action a delete keeps (rdb 0414).
const AuditDeleteWorkspace = "delete_workspace"

// The journal's states (rdb 0414 workspace_deletion_journal.status).
const (
	DeletionInProgress   = "in_progress"
	DeletionVerifiedZero = "verified_zero"
	DeletionIncomplete   = "incomplete"
)

var (
	// ErrProtectedWorkspace: the workspace is never deleted; no flag lifts it.
	ErrProtectedWorkspace = errors.New("store: protected workspace, never deleted")
	// ErrWorkspaceIDNotCanonical: the id has a space or a capital letter. It
	// is refused, never rewritten: the erase names the row exactly as stored.
	ErrWorkspaceIDNotCanonical = errors.New("store: workspace id not in canonical form (trimmed, lower case)")
	// ErrWorkspaceNotFrozen: FreezeWorkspace comes before EraseWorkspace.
	ErrWorkspaceNotFrozen = errors.New("store: workspace is not frozen (suspended) yet")
	// ErrWorkspaceRolesShared: another workspace uses a role this one owns
	// (spec 203 2.1 finding 8, N5); the delete would take its grants along.
	ErrWorkspaceRolesShared = errors.New("store: another workspace uses a custom role of this workspace")
)

// protectedWorkspaces is the static part of the guard (spec 203 3.3 item 1).
// The flagged operator workspace (tenants.is_operator) and the hub's own
// configured ones (WorkspaceDeleteAct.Protected) add to it, never take away.
var protectedWorkspaces = []string{"t1", "csitea", SystemTenant}

// WorkspaceDeleteAct says which workspace, by whom, and on whose go.
type WorkspaceDeleteAct struct {
	Tenant      string
	ActorTenant string
	ActorHum    string
	Env         string // lde, dev or prd
	OwnerGo     string // the owner's message id; "" off prd
	// Protected names the workspaces the hub's configuration protects (its
	// default workspace, its instance admin workspace).
	Protected []string
}

// WorkspaceInventory is what a delete would find, as counts: never a row's content.
type WorkspaceInventory struct {
	Tenant      string
	Exists      bool // the tenants row is there
	SuspendedAt time.Time
	// Counts is every counted table or column that names the workspace, as
	// spool_workspace_table_counts and personal.workspace_ref_counts name them.
	Counts map[string]int64
	// Retained is the part of Counts D8 keeps: paid billing and its tombstone.
	Retained map[string]int64
	// SoloAccounts have no other workspace and go (D10); SharedAccounts stay.
	SoloAccounts   int64
	SharedAccounts int64
	// RoleRefs is the rows of other workspaces on this one's roles; above 0
	// the erase refuses (ErrWorkspaceRolesShared).
	RoleRefs int64
	// Provenance is the rows other workspaces keep that name this one's id:
	// they stay, and no re-count reads them.
	Provenance map[string]int64
}

// WorkspaceFreeze is what a freeze revoked (nothing on a replay).
type WorkspaceFreeze struct {
	SuspendedAt   time.Time
	RevokedBoxes  []string
	RevokedTokens int
}

// WorkspaceDeletion is one workspace_deletion_journal row.
type WorkspaceDeletion struct {
	ID                string
	Tenant            string
	Status            string
	StartedAt         time.Time
	FinishedAt        time.Time // zero until verified
	OffsiteScrubDueAt time.Time
	Before            map[string]int64
	After             map[string]int64
	// Retained and Leftover split After (not stored): what D8 keeps, and what
	// should be gone. An empty Leftover is what verified_zero means.
	Retained map[string]int64
	Leftover map[string]int64
}

// WorkspaceDeletes is implemented by Memory and Postgres. Every call refuses
// a protected workspace with ErrProtectedWorkspace, before any read of its rows.
type WorkspaceDeletes interface {
	// WorkspaceDeleteInventory counts what the delete would find.
	WorkspaceDeleteInventory(ctx context.Context, act WorkspaceDeleteAct) (WorkspaceInventory, error)
	// FreezeWorkspace suspends the workspace and revokes its pins and open
	// join tokens; ErrNotFound without the workspace.
	FreezeWorkspace(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceFreeze, error)
	// EraseWorkspace deletes every row of the workspace; see the file
	// comment. ErrNotFound when there is no workspace and nothing left of one.
	EraseWorkspace(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error)
	// VerifyWorkspaceDelete counts again and journals the verdict;
	// ErrNotFound when no erase of the workspace was journaled.
	VerifyWorkspaceDelete(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error)
}

var (
	_ WorkspaceDeletes = (*Memory)(nil)
	_ WorkspaceDeletes = (*Postgres)(nil)
)

// check refuses a bad act and a protected workspace. operator is the flagged
// operator workspace, "" = none.
func (a WorkspaceDeleteAct) check(operator string) error {
	if err := checkCancelActor(a.Tenant, a.ActorTenant, a.ActorHum); err != nil {
		return err
	}
	id := canonWorkspace(a.Tenant)
	if wsProtected(id, protectedWorkspaces) || wsProtected(id, a.Protected) || (operator != "" && id == canonWorkspace(operator)) {
		return fmt.Errorf("%w: %q", ErrProtectedWorkspace, a.Tenant)
	}
	if id != a.Tenant {
		return fmt.Errorf("%w: %q", ErrWorkspaceIDNotCanonical, a.Tenant)
	}
	return nil
}

// canonWorkspace is the form a workspace id is compared in: trimmed, lower case.
func canonWorkspace(id string) string { return strings.ToLower(strings.TrimSpace(id)) }

// wsProtected: id (canonical) is one of list, in any spelling of the list's.
func wsProtected(id string, list []string) bool {
	return slices.ContainsFunc(list, func(p string) bool { return canonWorkspace(p) == id })
}

func (a WorkspaceDeleteAct) actor() string { return a.ActorTenant + "/" + a.ActorHum }

// deleteAudit is the one operator_audit row that outlives the workspace: counts only.
func (a WorkspaceDeleteAct) deleteAudit(d WorkspaceDeletion, now time.Time) OperatorAudit {
	var rows int64
	for _, n := range d.Before {
		rows += n
	}
	return OperatorAudit{At: now, TenantID: a.Tenant, ActorTenant: a.ActorTenant, ActorHum: a.ActorHum,
		Action: AuditDeleteWorkspace, Detail: map[string]any{"deletion_id": d.ID, "rows_before": rows, "owner_go": a.OwnerGo}}
}

// split fills Retained and Leftover from After: every count above 0 less
// what retained names.
func (d *WorkspaceDeletion) split(retained map[string]int64) {
	d.Retained, d.Leftover = map[string]int64{}, map[string]int64{}
	for table, n := range d.After {
		keep := min(retained[table], n)
		if keep > 0 {
			d.Retained[table] = keep
		}
		if n > keep {
			d.Leftover[table] = n - keep
		}
	}
}

// verdict is the journal status After stands for.
func (d *WorkspaceDeletion) verdict() string {
	if len(d.Leftover) > 0 {
		return DeletionIncomplete
	}
	return DeletionVerifiedZero
}

// Postgres side.

// wsDelStatementTimeout replaces the runtime login's 30 s for the statements
// of a delete: one DELETE FROM tenants cascades through every table.
const wsDelStatementTimeout = "15min"

// wsDelStep is one statement of the erase; every one takes the workspace id as $1.
type wsDelStep struct{ name, sql string }

// wsDelBefore is phase A: what blocks the root delete, or names the
// workspace from a row no foreign key ties to it (spec 203 2.2).
var wsDelBefore = []wsDelStep{
	// its FK to tenants is NO ACTION: left in place, the root delete fails (23503)
	{"public_export_workspace", `DELETE FROM public_export_workspace WHERE workspace_id = $1`},
	{"fleet_token_burn_events", `DELETE FROM fleet_token_burn_events WHERE work_tenant = $1`},
	{"fleet_token_burn_daily", `DELETE FROM fleet_token_burn_daily WHERE work_tenant = $1`},
	{"box_lane_usage", `DELETE FROM box_lane_usage WHERE work_tenant = $1`},
	{"human_pending_emails", `DELETE FROM human_pending_emails WHERE added_in = $1`},
	// An instance task with an empty list runs in EVERY workspace, so a task
	// for this one alone is deleted, never emptied.
	{"scheduled_tasks", `DELETE FROM scheduled_tasks WHERE tenant_id IS NULL AND $1 = ANY (instance_tenants)
		AND cardinality(array_remove(instance_tenants, $1)) = 0`},
	{"scheduled_tasks", `UPDATE scheduled_tasks SET instance_tenants = array_remove(instance_tenants, $1)
		WHERE tenant_id IS NULL AND $1 = ANY (instance_tenants)`},
	// Another workspace's issue that would keep no discussion links to its
	// own backlog topic first (issue_discussions_keep_one, checked at commit).
	{"issue_discussions", `INSERT INTO issue_discussions (tenant_id, number, task_id, linked_by, linked_at)
		SELECT DISTINCT d.tenant_id, d.number, issue_discussion_default(d.tenant_id), 'workspace-delete', now()
		FROM issue_discussions d WHERE d.origin_tenant = $1 AND d.tenant_id <> $1
		  AND NOT EXISTS (SELECT 1 FROM issue_discussions o WHERE o.tenant_id = d.tenant_id AND o.number = d.number
		                   AND o.origin_tenant IS DISTINCT FROM $1)
		ON CONFLICT (tenant_id, number, task_id) DO NOTHING`},
	{"issue_discussions", `DELETE FROM issue_discussions WHERE origin_tenant = $1 AND tenant_id <> $1`},
	{"release_notes", `UPDATE release_notes SET issue_tenant = NULL, issue_keys = '{}' WHERE issue_tenant = $1 AND tenant_id <> $1`},
	{"personal", `SELECT count(*) FROM personal.erase_workspace_refs($1)`},
}

// wsDelRoot is phase B: every table with ON DELETE CASCADE to tenants.
const wsDelRoot = `DELETE FROM tenants WHERE tenant_id = $1`

// wsPaid is D8's test: the workspace paid for something.
const wsPaid = `(EXISTS (SELECT 1 FROM private_workspace_invoices WHERE tenant_id = $1 AND paid_at IS NOT NULL)
	OR EXISTS (SELECT 1 FROM payment_checkouts WHERE tenant_id = $1 AND status = 'paid'))`

// wsDelAfter is phase C: the tables with tenant_id and no path from tenants.
var wsDelAfter = []wsDelStep{
	// the root delete writes one row here per document, so it cannot go first
	{"workspace_doc_gone", `DELETE FROM workspace_doc_gone WHERE tenant_id = $1`},
	{"cluster_share_waiting", `DELETE FROM cluster_share_waiting WHERE tenant_id = $1`},
	{"demo_post_audit", `DELETE FROM demo_post_audit WHERE tenant_id = $1`},
	{"file_stream_glob_audit", `DELETE FROM file_stream_glob_audit WHERE tenant_id = $1`},
	{"lane_console", `DELETE FROM lane_console WHERE tenant_id = $1`},
	{"pins_history", `DELETE FROM pins_history WHERE tenant_id = $1`},
	{"repo_doc_author_notices", `DELETE FROM repo_doc_author_notices WHERE tenant_id = $1`},
	{"repo_doc_authors", `DELETE FROM repo_doc_authors WHERE tenant_id = $1`},
	{"repo_doc_edits", `DELETE FROM repo_doc_edits WHERE tenant_id = $1`},
	// The root delete marked it removing; it stays until the deprovision
	// (Phase 6) has released the host and says removed.
	{"tenant_hosts", `DELETE FROM tenant_hosts WHERE tenant_id = $1 AND status = 'removed'`},
	// D8: paid billing stays, and one tombstone beside it that retires the id
	// (CreateTenant and the paid webhook refuse an id with purged_at). The
	// table's own CHECKs bind the dates: purge_after is cancelled_at + 30
	// days and purged_at is never before it.
	{"private_workspace_invoices", `DELETE FROM private_workspace_invoices WHERE tenant_id = $1 AND paid_at IS NULL`},
	{"payment_checkouts", `DELETE FROM payment_checkouts WHERE tenant_id = $1 AND status <> 'paid'`},
	// D8 keeps the paid row, not the buyer (owner msg d4aa55c3): the email,
	// language, org and app codes and root key go with the claim.
	{"payment_checkouts", `UPDATE payment_checkouts SET sealed_root_key = NULL, claim_hash = NULL, mail_claim_hash = NULL,
		email = NULL, buyer_locale = NULL, org = NULL, app = NULL, root_pubkey = NULL WHERE tenant_id = $1`},
	{"workspace_cancellations", `DELETE FROM workspace_cancellations WHERE tenant_id = $1 AND NOT ` + wsPaid},
	{"operator_audit", `DELETE FROM operator_audit WHERE tenant_id = $1`},
}

// wsDelPeople is D10; $1 = the solo accounts. The first two have no foreign key
// to humans, and the credential is found through human_identities, so they go
// before it. A credential is the account's by its password identity, or by a
// verified address of it that no account that stays has: a sign-in with it
// would have landed there (findHuman). The mail tokens cascade from it.
var wsDelPeople = []wsDelStep{
	{"password_credentials", `DELETE FROM password_credentials WHERE provider = 'password' AND subject IN (
		SELECT i.subject FROM human_identities i WHERE i.human_id = ANY ($1) AND i.provider = 'password'
		UNION ALL SELECT i.email FROM human_identities i WHERE i.human_id = ANY ($1) AND i.email_verified
			AND NOT EXISTS (SELECT 1 FROM human_identities o WHERE o.human_id <> ALL ($1)
				AND ((o.provider = 'password' AND o.subject = i.email) OR (o.email_verified AND o.email = i.email))))`},
	{"hub_use_minutes", `DELETE FROM hub_use_minutes WHERE human_id = ANY ($1)`},
	// and by cascade the personal realm and the sign-in rows
	{"humans", `DELETE FROM humans WHERE human_id = ANY ($1)`},
}

// wsDelTombstone is D8's tombstone; $2 = now, $3, $4 = the actor.
const wsDelTombstone = `INSERT INTO workspace_cancellations (tenant_id, cancelled_at, purge_after, purged_at, actor_tenant, actor_hum)
	SELECT $1, $2::timestamptz, $2::timestamptz + interval '30 days', $2::timestamptz + interval '30 days', $3, $4 WHERE ` + wsPaid + `
	ON CONFLICT (tenant_id) DO UPDATE SET purged_at = COALESCE(workspace_cancellations.purged_at,
		GREATEST($2::timestamptz, workspace_cancellations.purge_after))`

const (
	wsDelCountsSQL = `SELECT table_name, row_count FROM spool_workspace_table_counts($1)
		UNION ALL SELECT table_name, row_count FROM personal.workspace_ref_counts($1)`
	wsDelRetainedSQL = `SELECT 'private_workspace_invoices', count(*) FROM private_workspace_invoices WHERE tenant_id = $1 AND paid_at IS NOT NULL
		UNION ALL SELECT 'payment_checkouts', count(*) FROM payment_checkouts WHERE tenant_id = $1 AND status = 'paid'
		UNION ALL SELECT 'workspace_cancellations', count(*) FROM workspace_cancellations WHERE tenant_id = $1 AND ` + wsPaid + `
		UNION ALL SELECT 'operator_audit', count(*) FROM operator_audit WHERE tenant_id = $1 AND action = '` + AuditDeleteWorkspace + `'`
	wsDelProvenanceSQL = `SELECT 'channel_move_journal.src_tenant_id', count(*) FROM channel_move_journal WHERE src_tenant_id = $1 AND tenant_id <> $1
		UNION ALL SELECT 'operator_audit.actor_tenant', count(*) FROM operator_audit WHERE actor_tenant = $1 AND tenant_id <> $1
		UNION ALL SELECT 'workspace_cancellations.actor_tenant', count(*) FROM workspace_cancellations WHERE actor_tenant = $1 AND tenant_id <> $1`
	wsDelRoleRefsSQL = `WITH own AS (SELECT role_id FROM rbac_roles WHERE tenant_id = $1)
		SELECT (SELECT count(*) FROM tenant_role_grants WHERE tenant_id <> $1 AND role_id IN (SELECT role_id FROM own))
		     + (SELECT count(*) FROM tenant_memberships WHERE tenant_id <> $1 AND role IN (SELECT role_id FROM own))
		     + (SELECT count(*) FROM tenant_member_roles WHERE tenant_id <> $1 AND role_id IN (SELECT role_id FROM own))
		     + (SELECT count(*) FROM tenant_invites WHERE tenant_id <> $1 AND role IN (SELECT role_id FROM own))
		     + (SELECT count(*) FROM tenant_invite_roles WHERE tenant_id <> $1 AND role_id IN (SELECT role_id FROM own))`
	// D10: a member of $1 with no membership anywhere else.
	wsDelSoloSQL = `SELECT m.human_id FROM tenant_memberships m WHERE m.tenant_id = $1
		AND NOT EXISTS (SELECT 1 FROM tenant_memberships o WHERE o.human_id = m.human_id AND o.tenant_id <> $1) ORDER BY m.human_id`
	// A membership insert takes a key share on its humans row, so with these
	// held nobody can join another workspace between the solo read and the delete.
	wsDelLockHumansSQL = `SELECT count(*) FROM (SELECT h.human_id FROM humans h WHERE h.human_id IN
		(SELECT human_id FROM tenant_memberships WHERE tenant_id = $1) ORDER BY h.human_id FOR UPDATE) l`
	wsDelJournalCols = `deletion_id::text, tenant_id, status, started_at, finished_at, offsite_scrub_due_at, before_counts::text, after_counts::text`
	wsDelJournalLast = `SELECT ` + wsDelJournalCols + ` FROM workspace_deletion_journal WHERE tenant_id = $1
		ORDER BY started_at DESC, deletion_id LIMIT 1 FOR UPDATE`
	wsDelJournalNew = `INSERT INTO workspace_deletion_journal
		(tenant_id, env, started_at, offsite_scrub_due_at, actor, owner_go_msg_id, status, before_counts)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb) RETURNING deletion_id::text`
	wsDelJournalErased = `UPDATE workspace_deletion_journal SET after_counts = $2::jsonb, status = $3, finished_at = NULL,
		stores_erased = stores_erased || '{"postgres": "erased"}'
		WHERE deletion_id = $1::uuid`
	wsDelJournalVerified = `UPDATE workspace_deletion_journal SET after_counts = $2::jsonb, status = $3, finished_at = $4
		WHERE deletion_id = $1::uuid`
)

// wsDelTx runs fn on act's workspace in one operator transaction, alone (the
// advisory lock of spec 203 3.3 item 6), once the guard let it through.
func (s *Postgres) wsDelTx(ctx context.Context, act WorkspaceDeleteAct, fn func(pgx.Tx) error) error {
	if err := act.check(""); err != nil {
		return err
	}
	return s.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('statement_timeout', $1, true)`, wsDelStatementTimeout); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('workspace_delete:' || $1))`, act.Tenant); err != nil {
			return err
		}
		var operator string
		if err := tx.QueryRow(ctx, `SELECT COALESCE((SELECT tenant_id FROM tenants WHERE tenant_id = $1 AND is_operator), '')`,
			act.Tenant).Scan(&operator); err != nil {
			return err
		}
		if err := act.check(operator); err != nil {
			return err
		}
		return fn(tx)
	})
}

// wsDelNumbers reads (name, count) rows; a zero count is kept.
func wsDelNumbers(ctx context.Context, tx pgx.Tx, sql, tenant string) (map[string]int64, error) {
	out := map[string]int64{}
	err := eachRow(ctx, tx, sql, []any{tenant}, func(r pgx.Rows) error {
		var name string
		var n int64
		err := r.Scan(&name, &n)
		out[name] = n
		return err
	})
	return out, err
}

func wsDelSolo(ctx context.Context, tx pgx.Tx, tenant string) ([]string, error) {
	rows, err := tx.Query(ctx, wsDelSoloSQL, tenant)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[string])
}

// WorkspaceDeleteInventory reads in the operator scope: the counts span
// every table that names the workspace (WorkspaceDeletes).
func (s *Postgres) WorkspaceDeleteInventory(ctx context.Context, act WorkspaceDeleteAct) (WorkspaceInventory, error) {
	inv := WorkspaceInventory{Tenant: act.Tenant}
	err := s.wsDelTx(ctx, act, func(tx pgx.Tx) error {
		var suspended *time.Time
		err := tx.QueryRow(ctx, `SELECT suspended_at FROM tenants WHERE tenant_id = $1`, act.Tenant).Scan(&suspended)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		inv.Exists, inv.SuspendedAt = err == nil, timeOf(suspended)
		for _, r := range []struct {
			sql string
			to  *map[string]int64
		}{{wsDelCountsSQL, &inv.Counts}, {wsDelRetainedSQL, &inv.Retained}, {wsDelProvenanceSQL, &inv.Provenance}} {
			if *r.to, err = wsDelNumbers(ctx, tx, r.sql, act.Tenant); err != nil {
				return err
			}
		}
		if err := tx.QueryRow(ctx, wsDelRoleRefsSQL, act.Tenant).Scan(&inv.RoleRefs); err != nil {
			return err
		}
		solo, err := wsDelSolo(ctx, tx, act.Tenant)
		inv.SoloAccounts = int64(len(solo))
		inv.SharedAccounts = inv.Counts["tenant_memberships"] - inv.SoloAccounts
		return err
	})
	if err != nil {
		return WorkspaceInventory{}, err
	}
	return inv, nil
}

// FreezeWorkspace runs in the operator scope, as CancelWorkspace: it writes
// operator_audit beside the workspace's own rows (WorkspaceDeletes).
func (s *Postgres) FreezeWorkspace(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceFreeze, error) {
	defer s.forgetWorkspace()
	at := now.UTC().Truncate(time.Microsecond)
	var f WorkspaceFreeze
	err := s.wsDelTx(ctx, act, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `UPDATE tenants SET suspended_at = COALESCE(suspended_at, $2), box_join_enabled = false
			WHERE tenant_id = $1 RETURNING suspended_at`, act.Tenant, at).Scan(&f.SuspendedAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		}
		if err != nil {
			return err
		}
		f.SuspendedAt = f.SuspendedAt.UTC()
		rows, err := tx.Query(ctx, cancelPinsSQL, act.Tenant, at)
		if err != nil {
			return err
		}
		if f.RevokedBoxes, err = pgx.CollectRows(rows, pgx.RowTo[string]); err != nil {
			return err
		}
		tag, err := tx.Exec(ctx, cancelTokensSQL, act.Tenant, at)
		if err != nil {
			return err
		}
		f.RevokedTokens = int(tag.RowsAffected())
		return writeOperatorAudit(ctx, tx, act.freezeAudit(f, at))
	})
	if err != nil {
		return WorkspaceFreeze{}, err
	}
	return f, nil
}

func (a WorkspaceDeleteAct) freezeAudit(f WorkspaceFreeze, at time.Time) OperatorAudit {
	return OperatorAudit{At: at, TenantID: a.Tenant, ActorTenant: a.ActorTenant, ActorHum: a.ActorHum, Action: AuditSuspend,
		Detail: map[string]any{"for": AuditDeleteWorkspace, "revoked_boxes": len(f.RevokedBoxes), "revoked_join_tokens": f.RevokedTokens}}
}

// forgetWorkspace drops what this instance caches of any workspace; another
// instance's entries end within their 5 s (hotCacheTTL, boxLockCacheTTL).
func (s *Postgres) forgetWorkspace() {
	s.hot.forget()
	s.locks.forget()
}

// EraseWorkspace is phases A to D of spec 203 3.4 Phase 5, one operator
// transaction (WorkspaceDeletes).
func (s *Postgres) EraseWorkspace(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error) {
	defer s.forgetWorkspace()
	at := now.UTC().Truncate(time.Microsecond)
	var d WorkspaceDeletion
	err := s.wsDelTx(ctx, act, func(tx pgx.Tx) error {
		exists, err := wsDelReady(ctx, tx, act.Tenant)
		if err != nil {
			return err
		}
		if d, err = wsDelJournalOpen(ctx, tx, act, exists, at); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `SELECT set_config('app.workspace_delete', 'on', true)`); err != nil {
			return err
		}
		if err := wsDelRows(ctx, tx, act.Tenant, wsDelSteps()); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, wsDelTombstone, act.Tenant, at, act.ActorTenant, act.ActorHum); err != nil {
			return fmt.Errorf("store: workspace delete, tombstone: %w", err)
		}
		if err := writeOperatorAudit(ctx, tx, act.deleteAudit(d, at)); err != nil {
			return err
		}
		return wsDelRecount(ctx, tx, &d, func(after string) error {
			_, err := tx.Exec(ctx, wsDelJournalErased, d.ID, after, DeletionInProgress)
			d.Status, d.FinishedAt = DeletionInProgress, time.Time{}
			return err
		})
	})
	if err != nil {
		return WorkspaceDeletion{}, err
	}
	return d, nil
}

// wsDelReady locks the workspace's row and refuses a live one, and one whose
// roles another workspace uses. exists is false once the row is gone.
func wsDelReady(ctx context.Context, tx pgx.Tx, tenant string) (exists bool, err error) {
	var frozen bool
	err = tx.QueryRow(ctx, `SELECT suspended_at IS NOT NULL FROM tenants WHERE tenant_id = $1 FOR UPDATE`, tenant).Scan(&frozen)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if !frozen {
		return true, ErrWorkspaceNotFrozen
	}
	var refs int64
	if err := tx.QueryRow(ctx, wsDelRoleRefsSQL, tenant).Scan(&refs); err != nil {
		return true, err
	}
	if refs > 0 {
		return true, fmt.Errorf("%w: %d row(s)", ErrWorkspaceRolesShared, refs)
	}
	return true, nil
}

// wsDelSteps is phases A, B and C in their order.
func wsDelSteps() []wsDelStep {
	return slices.Concat(wsDelBefore, []wsDelStep{{"tenants", wsDelRoot}}, wsDelAfter)
}

// wsDelRows runs steps, and D10 around them.
func wsDelRows(ctx context.Context, tx pgx.Tx, tenant string, steps []wsDelStep) error {
	var locked int64
	if err := tx.QueryRow(ctx, wsDelLockHumansSQL, tenant).Scan(&locked); err != nil {
		return err
	}
	solo, err := wsDelSolo(ctx, tx, tenant)
	if err != nil {
		return err
	}
	for _, step := range steps {
		if _, err := tx.Exec(ctx, step.sql, tenant); err != nil {
			return fmt.Errorf("store: workspace delete, %s: %w", step.name, err)
		}
	}
	for _, step := range wsDelPeople {
		tag, err := tx.Exec(ctx, step.sql, solo)
		if err == nil && step.name == "humans" && tag.RowsAffected() != int64(len(solo)) {
			err = fmt.Errorf("%d of %d deleted", tag.RowsAffected(), len(solo))
		}
		if err != nil {
			return fmt.Errorf("store: workspace delete, %s: %w", step.name, err)
		}
	}
	return nil
}

func scanDeletion(r pgx.Row) (WorkspaceDeletion, error) {
	var d WorkspaceDeletion
	var finished, scrub *time.Time
	var before, after string
	if err := r.Scan(&d.ID, &d.Tenant, &d.Status, &d.StartedAt, &finished, &scrub, &before, &after); err != nil {
		return d, err
	}
	d.StartedAt, d.FinishedAt, d.OffsiteScrubDueAt = d.StartedAt.UTC(), timeOf(finished), timeOf(scrub)
	return d, errors.Join(json.Unmarshal([]byte(before), &d.Before), json.Unmarshal([]byte(after), &d.After))
}

// wsDelJournalOpen is the journal row of this erase: a new one while the
// workspace exists, else the last one, so a re-run keeps the first counts.
// With neither, rows left by an older purge still get one; ErrNotFound when
// there are none.
func wsDelJournalOpen(ctx context.Context, tx pgx.Tx, act WorkspaceDeleteAct, exists bool, at time.Time) (WorkspaceDeletion, error) {
	if !exists {
		d, err := scanDeletion(tx.QueryRow(ctx, wsDelJournalLast, act.Tenant))
		if !errors.Is(err, pgx.ErrNoRows) {
			return d, err
		}
	}
	d := WorkspaceDeletion{Tenant: act.Tenant, Status: DeletionInProgress, StartedAt: at, OffsiteScrubDueAt: at.AddDate(0, 0, DeleteScrubDays)}
	var err error
	if d.Before, err = wsDelNumbers(ctx, tx, wsDelCountsSQL, act.Tenant); err != nil {
		return d, err
	}
	if !exists && !anyAbove0(d.Before) {
		return d, ErrNotFound
	}
	before, err := json.Marshal(d.Before)
	if err != nil {
		return d, err
	}
	err = tx.QueryRow(ctx, wsDelJournalNew, act.Tenant, act.Env, at, d.OffsiteScrubDueAt, act.actor(), strings.TrimSpace(act.OwnerGo),
		d.Status, string(before)).Scan(&d.ID)
	return d, err
}

func anyAbove0(m map[string]int64) bool {
	for _, n := range m {
		if n > 0 {
			return true
		}
	}
	return false
}

// wsDelRecount fills d.After and its split, and hands After to put as JSON.
func wsDelRecount(ctx context.Context, tx pgx.Tx, d *WorkspaceDeletion, put func(after string) error) error {
	var err error
	if d.After, err = wsDelNumbers(ctx, tx, wsDelCountsSQL, d.Tenant); err != nil {
		return err
	}
	retained, err := wsDelNumbers(ctx, tx, wsDelRetainedSQL, d.Tenant)
	if err != nil {
		return err
	}
	d.split(retained)
	after, err := json.Marshal(d.After)
	if err != nil {
		return err
	}
	return put(string(after))
}

// VerifyWorkspaceDelete reads and journals in the operator scope (WorkspaceDeletes).
func (s *Postgres) VerifyWorkspaceDelete(ctx context.Context, act WorkspaceDeleteAct, now time.Time) (WorkspaceDeletion, error) {
	at := now.UTC().Truncate(time.Microsecond)
	var d WorkspaceDeletion
	err := s.wsDelTx(ctx, act, func(tx pgx.Tx) (err error) {
		if d, err = scanDeletion(tx.QueryRow(ctx, wsDelJournalLast, act.Tenant)); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return ErrNotFound
			}
			return err
		}
		return wsDelRecount(ctx, tx, &d, func(after string) error {
			d.Status, d.FinishedAt = d.verdict(), at
			_, err := tx.Exec(ctx, wsDelJournalVerified, d.ID, after, d.Status, at)
			return err
		})
	})
	if err != nil {
		return WorkspaceDeletion{}, err
	}
	return d, nil
}
