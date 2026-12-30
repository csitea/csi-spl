// SPDX-License-Identifier: AGPL-3.0-only

// Package workspacedel is the full deletion of one workspace (spec 203). This
// file is its inventory in code (row B2): every table that carries tenant_id
// and every other column that points at a workspace, with how the delete
// reaches its rows. It deletes nothing; the store erase (row B3) and the hub
// endpoints (row B4) read it. catalogue_test.go is the gate: a table or a
// workspace column with no entry here fails the build, so one added by a later
// migration cannot be left behind by a delete.
package workspacedel

// Path says how the rows are tied to the workspace (spec 203 section 2.1).
type Path string

const (
	// Root is tenants itself.
	Root Path = "root"
	// Cascade: a tenant_id table that DELETE FROM tenants empties through its
	// ON DELETE CASCADE foreign keys, direct or through a parent.
	Cascade Path = "cascade"
	// PostTenants: a tenant_id table no cascade reaches.
	PostTenants Path = "post-tenants"
	// Governance: a tenant_id table no cascade reaches that holds billing or
	// audit records, kept or deleted by decision D8.
	Governance Path = "governance"
	// Indirect: the rows are found by Column, not by their own tenant_id
	// (spec 203 section 2.2).
	Indirect Path = "indirect"
)

// Action says what the delete does with the rows, and when.
type Action string

const (
	// ByCascade: nothing to run; DELETE FROM tenants removes them (Phase 5B).
	ByCascade Action = "by-cascade"
	// DeleteBefore: the row goes before DELETE FROM tenants (Phase 5A).
	DeleteBefore Action = "delete-before"
	// ClearBefore: in Phase 5A too, but only the row's reference to the
	// workspace goes.
	ClearBefore Action = "clear-before"
	// DeleteTenants is the root statement itself (Phase 5B).
	DeleteTenants Action = "delete-tenants"
	// DeleteAfter runs after DELETE FROM tenants (Phase 5C).
	DeleteAfter Action = "delete-after"
	// DeleteLast runs once the host is deprovisioned (Phase 6).
	DeleteLast Action = "delete-last"
	// ByDecision: after DELETE FROM tenants, D8 says which rows stay (Reason).
	ByDecision Action = "by-decision"
	// Keep: the rows stay, by design (Reason).
	Keep Action = "keep"
)

// Entry is one tenant_id table, or one indirect column of a table.
type Entry struct {
	Schema string
	Table  string
	Column string // the column that names the workspace (its parent's key for a cascading child)
	Path   Path
	Action Action
	// Counted: spool_workspace_table_counts (rdb 0414) counts it, so the
	// dry run and the re-count read it, under CountName.
	Counted bool
	Reason  string
}

// CountName is the table_name spool_workspace_table_counts reports it under.
func (e Entry) CountName() string {
	if e.Column == "tenant_id" {
		return e.Table
	}
	return e.Table + "." + e.Column
}

// Catalogue is every tenant_id table once and every indirect column once.
// A table can be in both: other workspaces' rows of issue_discussions name
// this one in origin_tenant.
var Catalogue = concat(rootTables, cascadeTables, postTenantsTables, governanceTables, indirectColumns)

var rootTables = tenantTables(Root, DeleteTenants,
	"the workspace row; its AFTER DELETE trigger marks tenant_hosts 'removing'", "tenants")

var cascadeTables = concat(
	cascade("append-only: its trigger refuses a direct DELETE and passes the cascade (pg_trigger_depth() > 1)",
		"auth_replica_audit", "drive_upload_events", "hours_changes", "marketing_metric_definitions",
		"marketing_metric_samples", "marketing_post_events", "message_revocations", "sql_query_audit",
		"usage_events", "workspace_vendor_key_audit", "workspace_vendor_login_audit"),
	cascade("its BEFORE DELETE trigger writes one workspace_doc_gone row per doc", "workspace_doc"),
	cascade("its trigger refuses a direct DELETE of the default namespace and passes the cascade", "workspace_doc_namespace"),
	cascade("custom roles only: a system role has tenant_id NULL and stays; other tables name role_id with no tenant_id, so the pre-flight refuses while another workspace uses one of these (spec 203 2.1 item 8)",
		"rbac_roles"),
	cascade("the workspace's own tasks; an instance task has tenant_id NULL, see instance_tenants", "scheduled_tasks"),
	cascade("sign-ins and vendor keys (sealed), with their boxes and settings",
		"auth_replica_blobs", "auth_replica_boxes", "gcal_connections", "marketing_channel_tokens",
		"workspace_vendor_key_boxes", "workspace_vendor_key_settings", "workspace_vendor_keys",
		"workspace_vendor_login_labels", "workspace_vendor_login_pending"),
	cascade("members, invites, roles and their settings",
		"agent_sender_allow", "agent_sender_lists", "contacts_sync", "human_status", "member_activity",
		"member_clones", "member_hourly_prices", "read_marks", "saved_views", "tenant_invite_roles",
		"tenant_invites", "tenant_member_roles", "tenant_memberships", "tenant_role_grants"),
	cascade("boxes, agents and the fleet",
		"agent_id_aliases", "agent_join_tokens", "agent_lifecycle_config", "agent_lifecycle_events",
		"agent_model_reading", "agent_seats", "box_beats", "box_facts", "box_lock_audit", "box_locks",
		"box_operators", "box_revokes", "box_snapshots", "box_stats", "boxes", "dedicated_agents", "dm_agents",
		"file_stream_folders", "file_stream_globs", "file_stream_lines", "file_streams", "fleet_asks",
		"fleet_lanes", "fleet_leases", "od_pool", "pins", "roster", "shared_memory_lessons",
		"tenant_agent_caps", "tenant_agent_model", "tenant_agent_split_kind", "tenant_review_policy", "workspace_kind_pauses",
		"workspace_cluster_shares"),
	cascade("channels, messages and topics",
		"channel_box_pins", "channel_humans", "channel_invites", "channel_loop_state", "channel_loops",
		"channel_move_journal", "channel_move_steps", "channel_subscriptions", "channels", "deliveries",
		"delivery_live_acks", "demo_bans", "embed_customers", "embed_visitors", "fallback_deliveries",
		"flow_events", "flow_watches", "message_answers", "message_kind_changes", "message_labels",
		"message_moderation", "message_period_counts", "message_reactions", "message_revisions",
		"message_tag_stamps", "messages", "topic_box_pins", "topic_free_requests", "topic_head_parts", "topic_head_tenants",
		"topic_heads", "topic_labels", "topic_loop_runs", "topic_loops", "topic_pause_issues", "topic_pauses",
		"topic_priorities", "topic_tag_links", "topic_tag_stamps", "topic_tags"),
	cascade("issues, tasks, projects and the calendar",
		"calendar_events", "calendar_guests", "calendar_tags", "commit_human_time", "commit_token_burn", "estate_deploys",
		"gcal_event_map", "issue_counters", "issue_discussion_closes", "issue_discussions", "issue_events",
		"issue_labels", "issue_opens", "issues", "milestones", "release_notes", "scheduled_task_runs", "software_projects",
		"spec_sync_map", "workspace_repos"),
	cascade("documents and uploads",
		"drive_uploads", "workspace_doc_acl", "workspace_doc_item", "workspace_doc_item_snap",
		"workspace_doc_media", "workspace_doc_namespace_alias", "workspace_doc_node", "workspace_doc_rev_log",
		"workspace_doc_translation", "workspace_doc_version"),
	cascade("working hours",
		"hours_adjustments", "hours_crew_members", "hours_crews", "hours_days", "hours_entries",
		"hours_entry_spans", "hours_holidays", "hours_jobs", "hours_member_pins", "hours_minutes", "hours_ops",
		"hours_periods", "hours_plan", "hours_standard_days", "hours_terminals"),
	cascade("costs, income, tax, plans and marketing",
		"account_transactions", "cost_lines", "income_invoices", "marketing_channels", "marketing_drafts", "marketing_posts",
		"netvisor_card_cost_lines", "netvisor_forecast_items", "netvisor_settings", "netvisor_snapshots",
		"price_plan_lines", "price_plans", "tax_documents", "tax_snapshots", "tenant_seat_periods",
		"token_budgets", "workspace_orders"),
	cascade("counters, stamps, events and usage samples",
		"quota_counts", "tenant_change_stamps", "workspace_events", "workspace_use_minutes",
		"wui_perf_samples", "wui_ui_feature_counts"),
)

var postTenantsTables = concat(
	tenantTables(PostTenants, DeleteAfter,
		"must follow DELETE FROM tenants: the cascade's workspace_doc_gone_mark trigger refills it", "workspace_doc_gone"),
	tenantTables(PostTenants, DeleteAfter,
		"append-only: a DELETE passes only with app.workspace_delete = 'on' in the operator scope (rdb 0414)", "demo_post_audit"),
	tenantTables(PostTenants, DeleteAfter,
		"no foreign key; the overlay keys are read before the delete, to purge their objects in Phase 4", "repo_doc_edits"),
	tenantTables(PostTenants, DeleteAfter, "no foreign key to tenants",
		"file_stream_glob_audit", "lane_console", "pins_history", "repo_doc_author_notices", "repo_doc_authors"),
	tenantTables(PostTenants, DeleteAfter,
		"no foreign key: the placer replaces the whole set on its next tick (spec 199 2.6)", "cluster_share_waiting"),
	tenantTables(PostTenants, DeleteLast,
		"the host deprovision needs the row; it goes once its status is 'removed'", "tenant_hosts"),
)

var governanceTables = concat(
	tenantTables(Governance, ByDecision,
		"D8: the workspace's rows go, but for the counts-only 'delete_workspace' entry", "operator_audit"),
	tenantTables(Governance, ByDecision,
		"D8: completed checkouts stay when the workspace has paid billing, with no buyer value (email, language, org, app, keys), else all go", "payment_checkouts"),
	tenantTables(Governance, ByDecision,
		"D8: paid invoices stay for bookkeeping (rdb 0322), the others go", "private_workspace_invoices"),
	tenantTables(Governance, ByDecision,
		"D8: one tombstone stays while paid billing does, so the id is not claimed again, else all go", "workspace_cancellations"),
	[]Entry{{Schema: "public", Table: "workspace_deletion_journal", Column: "tenant_id", Path: Governance, Action: Keep,
		Reason: "the delete's own journal (rdb 0414, spec 203 3.5): counts only, outlives the workspace, so it is not counted"}},
)

var indirectColumns = concat(
	counted(
		indirect("public_export_workspace", "workspace_id", DeleteBefore, "its foreign key has no cascade: a row here stops DELETE FROM tenants"),
		indirect("fleet_token_burn_events", "work_tenant", DeleteBefore, "no foreign key"),
		indirect("fleet_token_burn_daily", "work_tenant", DeleteBefore, "no foreign key"),
		indirect("human_pending_emails", "added_in", DeleteBefore, "no foreign key"),
		indirect("issue_discussions", "origin_tenant", DeleteBefore,
			"another workspace's issue linked to a topic here; an issue left with no link is relinked to its own backlog in the same transaction"),
		indirect("release_notes", "issue_tenant", ClearBefore,
			"another workspace's commit naming issues here: issue_tenant to NULL, issue_keys to '{}'"),
		indirect("scheduled_tasks", "instance_tenants", ClearBefore,
			"instance tasks: delete the task when this workspace is its only entry, since '{}' means every workspace; else remove the entry"),
		indirect("channel_move_redirects", "src_tenant_id", ByCascade, "old addresses of channels moved out of the workspace"),
		indirect("channel_move_redirects", "dst_tenant_id", ByCascade, "old addresses of channels moved into the workspace"),
		indirect("cost_allocations", "workspace_id", ByCascade, "the workspace's cost share"),
		indirect("cost_splits", "workspace_id", ByCascade, "the workspace's cost share"),
		indirect("cost_view_rules", "workspace_id", ByCascade, "the workspace's cost view"),
	),
	[]Entry{
		indirect("rbac_role_permissions", "role_id", ByCascade, "goes with the workspace's custom rbac_roles"),
		indirect("channel_move_journal", "src_tenant_id", Keep, "another workspace's journal of a channel it took from here: ids only, reported by the inventory"),
		indirect("operator_audit", "actor_tenant", Keep, "the operator workspace's id on another workspace's row; the pre-flight checks it is not this one"),
		indirect("workspace_cancellations", "actor_tenant", Keep, "the operator workspace's id on another workspace's row; the pre-flight checks it is not this one"),
		indirect("fleet_asks", "topic", Keep, "the operator workspace's queue, free text; the pre-flight refuses while a live row is for this workspace (spec 203 Phase 2)"),
		indirect("fleet_lanes", "topic", Keep, "the operator workspace's lanes, free text; the pre-flight refuses while a live row is for this workspace (spec 203 Phase 2)"),
		indirect("fleet_asks", "work_tenant", Keep, "the operator workspace's queue, as its topic (spec 199 4.3)"),
		indirect("fleet_lanes", "work_tenant", Keep, "the operator workspace's lanes, as their topic (spec 199 4.3)"),
		indirect("box_lane_usage", "work_tenant", DeleteBefore, "no foreign key; CPU and RAM samples of this workspace's lanes (spec 199 4.3)"),
		indirect("human_events", "path", Keep, "a request path can carry the id; the rows of the people deleted by D10 cascade from humans, the others stay"),
		indirect("system_events", "message", Keep, "operational text that can carry the id, no customer content; it ages out by its own retention"),
		personal("hours_receipts", "workspace_id", DeleteBefore, "D10: a member's receipt copies of this workspace"),
		personal("receipt_due", "workspace_id", DeleteBefore, "D10: a member's queued receipt deletions of this workspace"),
		personal("note_links", "workspace_id", DeleteBefore, "D10: links from a member's notes into this workspace"),
		personal("notes", "ask_workspace_id", ClearBefore, "D10: the note is its person's; only the reference goes"),
		personal("profile", "primary_workspace_id", ClearBefore, "D10: the profile is its person's; only the reference goes"),
		indirect("humans", "human_id", DeleteAfter,
			"D10: the people whose only membership was this workspace, listed before the cascade; their personal.* rows cascade from here"),
		indirect("password_credentials", "subject", DeleteAfter,
			"D10: no foreign key; the logins of those people, found through human_identities before the humans row goes; the mail tokens cascade from here"),
		indirect("hub_use_minutes", "human_id", DeleteAfter, "D10: no foreign key; the hub-wide use minutes of those people"),
		indirect("native_login_failures", "subject", Keep,
			"wrong password sign-ins by address, known or not; every new failure prunes the rows past the lockout window (rdb 0311)"),
	},
)

// tenantTables returns counted entries of tenant_id tables that share a reason.
func tenantTables(p Path, a Action, reason string, tables ...string) []Entry {
	out := make([]Entry, len(tables))
	for i, t := range tables {
		out[i] = Entry{Schema: "public", Table: t, Column: "tenant_id", Path: p, Action: a, Counted: true, Reason: reason}
	}
	return out
}

func cascade(reason string, tables ...string) []Entry {
	return tenantTables(Cascade, ByCascade, reason, tables...)
}

func indirect(table, column string, a Action, reason string) Entry {
	return Entry{Schema: "public", Table: table, Column: column, Path: Indirect, Action: a, Reason: reason}
}

func personal(table, column string, a Action, reason string) Entry {
	return Entry{Schema: "personal", Table: table, Column: column, Path: Indirect, Action: a, Reason: reason}
}

func counted(entries ...Entry) []Entry {
	for i := range entries {
		entries[i].Counted = true
	}
	return entries
}

func concat(groups ...[]Entry) []Entry {
	var out []Entry
	for _, g := range groups {
		out = append(out, g...)
	}
	return out
}

// Lookup returns the entry of a public tenant_id table.
func Lookup(table string) (Entry, bool) {
	for _, e := range Catalogue {
		if e.Path != Indirect && e.Table == table {
			return e, true
		}
	}
	return Entry{}, false
}

// With returns the entries the delete handles with one action, in catalogue
// order.
func With(a Action) []Entry {
	var out []Entry
	for _, e := range Catalogue {
		if e.Action == a {
			out = append(out, e)
		}
	}
	return out
}
