// SPDX-License-Identifier: AGPL-3.0-only

// Package channelmove moves or copies a whole channel into another workspace
// (spec 169). This file is its inventory in code (row T1): every table that
// carries tenant_id, what a move does with it, and the predicate that finds
// the rows of the channel's set. catalogue_test.go is the gate C2: a tenant
// table with no entry here fails the build, so a table added later cannot be
// missed by the move.
package channelmove

import "github.com/csitea/csi-spl/spool-hub-api/internal/search"

// Class says what a move does with a table's rows (spec 169 sections 4, 5.1).
type Class string

const (
	// Moved: the rows Set finds are inserted under <DST> and, for a move,
	// deleted in <SRC> (insert in catalogue order, delete in reverse, F5).
	Moved Class = "moved"
	// Rewritten: no row is carried to <DST>; staying <SRC> rows that Refs
	// finds are updated (a column nulled, an id removed) or deleted there.
	Rewritten Class = "rewritten"
	// Recomputed: an aggregate, recomputed for both workspaces after P4.
	Recomputed Class = "recomputed"
	// Refuse: a row Set finds is a shared item the move cannot carry, so
	// plan refuses the move while one exists (spec 169 5.1b, Q6).
	Refuse Class = "refuse"
	// NotChannel: holds nothing about spool channels; the move leaves it.
	NotChannel Class = "not-channel"
)

// Entry is one tenant table. Set and Refs are SQL boolean expressions over
// the table's own columns and the binds below, with no tenant_id term: the
// caller adds `tenant_id = <SRC>` and runs it asOperator.
type Entry struct {
	Table  string
	Class  Class
	Set    string   // Moved: the rows of the set; Refuse: the rows that stop the move
	Refs   string   // rows outside the set that point into it (applied with NOT (Set))
	Needs  []string // Moved: tables the move does not carry whose matching <DST> row must exist first (an FK)
	Reason string   // the spec row it follows, or why the table is left
}

// Binds are the frozen id lists of the journal (section 8.3) a predicate may
// name as @<bind>, with their Postgres types. `plan` (T4) computes them in
// <SRC> in one read transaction.
var Binds = map[string]string{
	"channel":    "text",   // M1 the channel id
	"tasks":      "uuid[]", // M2 every task id of the set (topics, threads, sub-tasks)
	"msgs":       "uuid[]", // M2 every msg id of the set
	"mark_keys":  "text[]", // read_marks keys of the set: 'ch:<channel>', 't:<task>' per task, 'f:<msg>' per msg (flow marks, rdb 0104)
	"events":     "uuid[]", // calendar_events.event_id of rows whose topic_id is an M2 task
	"jobs":       "text[]", // hours_jobs.job_id of jobs whose task_id is an M2 task
	"targets":    "text[]", // M6c hours targets: 'ch:<channel>', 't:<task>', 'cal:<event>', 'job:<job>'
	"numbers":    "int[]",  // M7 the <SRC> issue numbers of the set
	"issue_keys": "text[]", // M7 their <SRC> keys (<prefix>-<number>)
	"docs":       "uuid[]", // M8 workspace_doc ids of the set
	"nodes":      "uuid[]", // workspace_doc_node ids of those docs
	"ids":        "text[]", // every id above as text: audit rows whose ref names one (5.2)
	"id_likes":   "text[]", // '%<id>%' for each of @ids: audit rows whose free text quotes one (5.2)
}

// Catalogue is every tenant_id table, Moved entries in insert order (a parent
// before the rows that reference it). The gate holds it to the migrations.
// Spec 169 v0.5 (79e135594) settled the calls the spec text left open.
var Catalogue = concat(movedTables, rewrittenTables, recomputedTables, refuseTables, notChannelTables)

var movedTables = []Entry{
	{Table: "channels", Class: Moved, Set: `channel_id = @channel`, Reason: "M1"},
	{Table: "messages", Class: Moved,
		Set:    `channel = @channel OR task_id = ANY(@tasks) OR parent_task_id = ANY(@tasks) OR msg_id = ANY(@msgs)`,
		Refs:   `moved_from_channel = @channel OR moved_from_task = ANY(@tasks) OR moved_from_parent = ANY(@tasks) OR ref_task_id = ANY(@tasks)`,
		Reason: "M2 incl. mirror_of copies; Refs: M6b moved_from_* and M9 DM ref_task_id set to NULL in <SRC>"},
	{Table: "message_revisions", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3"},
	{Table: "message_reactions", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3"},
	{Table: "message_kind_changes", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3"},
	{Table: "message_moderation", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3"},
	{Table: "message_answers", Class: Moved, Set: `answers = ANY(@msgs) OR answer_msg_id = ANY(@msgs)`, Reason: "M3 polls and their answers"},
	{Table: "deliveries", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3"},
	{Table: "delivery_live_acks", Class: Moved, Set: `msg_id = ANY(@msgs)`, Reason: "M3 (rdb 0186)"},
	{Table: "fallback_deliveries", Class: Moved, Set: `msg_id = ANY(@msgs) OR channel_id = @channel`, Reason: "M3"},
	{Table: "read_marks", Class: Moved, Set: `mark_key = ANY(@mark_keys) OR msg_id = ANY(@msgs::text[])`,
		Reason: "M3; carried for kept members, deleted for the rest (Q5)"},
	{Table: "channel_humans", Class: Moved, Set: `channel_id = @channel`, Reason: "M5; kept members only, the rest deleted (Q5)"},
	{Table: "channel_invites", Class: Moved, Set: `channel_id = @channel`, Needs: []string{"tenant_invites"},
		Reason: "M5 (5.1b): kept emails only, after their <DST> tenant invite is written (Q5); deleted otherwise"},
	{Table: "channel_subscriptions", Class: Moved, Set: `channel_id = @channel`, Reason: "M5"},
	{Table: "dedicated_agents", Class: Moved, Set: `scope_type = 'channel' AND scope_id = @channel`, Reason: "M5 channel seats, moved in P4 (W2)"},
	{Table: "topic_heads", Class: Moved, Set: `task_id = ANY(@tasks)`,
		Refs:   `last_msg_id = ANY(@msgs) OR dm_last_msg_id = ANY(@msgs)`,
		Reason: "M6; Refs: heads of staying topics, recomputed from the remaining rows"},
	{Table: "topic_head_parts", Class: Moved, Set: `task_id = ANY(@tasks) OR channel = @channel`,
		Refs: `last_msg_id = ANY(@msgs)`, Reason: "M6; Refs: recomputed like topic_heads"},
	{Table: "topic_priorities", Class: Moved, Set: `task_id = ANY(@tasks)`, Reason: "M6"},
	{Table: "topic_labels", Class: Moved, Set: `task_id = ANY(@tasks)`, Needs: []string{"issue_labels"},
		Reason: "spec 187 4.3.1 (rdb 0361): a topic's labels go with it; each missing label is created in <DST>'s catalogue first"},
	{Table: "message_labels", Class: Moved, Set: `msg_id = ANY(@msgs)`, Needs: []string{"issue_labels"},
		Reason: "spec 187 4.3.1 (rdb 0361): a message's labels go with it, after messages (FK); missing labels as topic_labels"},
	{Table: "topic_free_requests", Class: Moved, Set: `task_id = ANY(@tasks)`, Reason: "spec 186 7.1.9 (rdb 0356): a topic's last free-up request moves with it (inert after the hub's window)"},
	{Table: "topic_loops", Class: Moved, Set: `task_id = ANY(@tasks)`, Reason: "M6; spec 182 5.1 (rdb 0301): a topic's loops go with it"},
	{Table: "topic_loop_runs", Class: Moved, Set: `task_id = ANY(@tasks)`,
		Reason: "spec 182 v0.18 (rdb 0368): child of topic_loops (FK, cascade), after it: silent run history goes with its topics"},
	{Table: "channel_loops", Class: Moved, Set: `channel_id = @channel`, Reason: "spec 182 9.5 (rdb 0338): a channel's loops go with it"},
	{Table: "channel_loop_state", Class: Moved, Set: `task_id = ANY(@tasks)`,
		Reason: "spec 182 9.5: child of channel_loops (FK, cascade), after it: a loop's per-topic runtime goes with its topics"},
	{Table: "topic_tag_stamps", Class: Moved, Set: `task_id = ANY(@tasks)`,
		Reason: "spec 196 2.2 (rdb 0328): a topic's tag stamp goes with it; its store part also writes the topic_tag_links by slug in <DST>, the messages' too (spec 212 3.3)"},
	{Table: "message_tag_stamps", Class: Moved, Set: `msg_id = ANY(@msgs)`,
		Reason: "spec 212 3.3 (rdb 0423): a message's tag lock row goes with it (FK, cascade); its links are relinked by the topic_tag_stamps part"},
	{Table: "flow_watches", Class: Moved, Set: `task_id = ANY(@tasks)`, Reason: "M6"},
	{Table: "flow_events", Class: Moved, Set: `task_id = ANY(@tasks) OR msg_id = ANY(@msgs)`, Reason: "M6"},
	{Table: "calendar_events", Class: Moved, Set: `event_id = ANY(@events)`, Reason: "M6 events whose topic_id is an M2 task"},
	{Table: "calendar_guests", Class: Moved, Set: `event_id = ANY(@events)`, Reason: "child of calendar_events (FK, cascade)"},
	{Table: "hours_jobs", Class: Moved, Set: `job_id = ANY(@jobs)`, Reason: "M6 (rdb 0216) jobs that name an M2 topic"},
	{Table: "hours_plan", Class: Moved, Set: `job_id = ANY(@jobs)`, Reason: "child of hours_jobs (FK, cascade): plan slots follow their job"},
	{Table: "hours_minutes", Class: Moved, Set: `target = ANY(@targets)`,
		Reason: "M6c (5.1a), only its t: and ch: targets exist (rdb 0218); kept members only; a row in a frozen or approved <SRC> period makes plan refuse (Q8, T4)"},
	{Table: "hours_entries", Class: Moved, Set: `target = ANY(@targets)`, Reason: "M6c (5.1a), as hours_minutes"},
	{Table: "hours_entry_spans", Class: Moved, Set: `target = ANY(@targets)`, Reason: "M6c (5.1a), child of hours_entries (FK)"},
	{Table: "hours_adjustments", Class: Moved, Set: `target = ANY(@targets)`, Reason: "M6c (5.1a), as hours_minutes"},
	{Table: "issues", Class: Moved, Set: `number = ANY(@numbers)`, Needs: []string{"milestones"}, Reason: "M7, renumbered under <DST>'s prefix (F6)"},
	{Table: "issue_events", Class: Moved, Set: `number = ANY(@numbers)`, Reason: "M7"},
	{Table: "issue_opens", Class: Moved, Set: `number = ANY(@numbers)`, Reason: "M7"},
	{Table: "issue_discussions", Class: Moved, Set: `number = ANY(@numbers)`, Reason: "M7"},
	{Table: "issue_discussion_closes", Class: Moved, Set: `number = ANY(@numbers)`,
		Reason: "M7 (rdb 0275): the close a discussion made follows its issue, so the unarchive in <DST> reverts it"},
	{Table: "workspace_doc", Class: Moved, Set: `id = ANY(@docs)`, Needs: []string{"workspace_doc_namespace"},
		Reason: "M8, into <DST>'s default namespace (rdb 0349)"},
	{Table: "workspace_doc_item", Class: Moved, Set: `doc_id = ANY(@docs)`, Reason: "M8"},
	{Table: "workspace_doc_node", Class: Moved, Set: `doc_id = ANY(@docs)`, Needs: []string{"workspace_doc_namespace"},
		Reason: "M8, re-placed under a folder named for the channel"},
	{Table: "workspace_doc_acl", Class: Moved, Set: `node_id = ANY(@nodes)`, Reason: "M8"},
	{Table: "workspace_doc_rev_log", Class: Moved, Set: `doc_id = ANY(@docs)`, Reason: "M8"},
	{Table: "workspace_doc_media", Class: Moved, Set: `doc_id = ANY(@docs)`,
		Reason: "M8, the media index (rdb 0306, spec 190 D1); the rows follow their doc, the bytes stay in <SRC>'s own bucket (qto-media/<doc>/) until a copy step exists"},
	{Table: "workspace_doc_version", Class: Moved, Set: `doc_id = ANY(@docs)`,
		Reason: "M8, the doc's version history (rdb 0391, spec 205 2.6): a move keeps the doc and item ids, so the history follows whole"},
	{Table: "workspace_doc_item_snap", Class: Moved, Set: `doc_id = ANY(@docs)`,
		Reason: "M8, the section snapshots the versions point at (rdb 0391, spec 205 2.6)"},
	{Table: "spec_sync_map", Class: Moved, Set: `issue_number = ANY(@numbers) OR qto_doc_id = ANY(@docs)`,
		Reason: "M7 (rdb 0208); a row a staying issue or doc also needs is a shared item: plan refuses (5.5, Q6)"},
	{Table: "usage_events", Class: Moved, Set: `channel_id = @channel`, Reason: "M10"},
	{Table: "token_budgets", Class: Moved, Set: `channel_id = @channel`, Reason: "M10"},
	{Table: "workspace_events", Class: Moved, Set: `origin_ref = ANY(@ids) OR message LIKE ANY(@id_likes)`, Reason: "5.2 events about the set"},
	{Table: "operator_audit", Class: Moved, Set: `detail::text LIKE ANY(@id_likes)`, Reason: "5.2 audit rows about the set"},
	{Table: "demo_post_audit", Class: Moved,
		Set:    `msg_id = ANY(@msgs) OR task_id = ANY(@tasks::text[]) OR channel = @channel`,
		Reason: "5.2 audit rows about the set"},
	{Table: "sql_query_audit", Class: Moved, Set: `query_text LIKE ANY(@id_likes) OR error_message LIKE ANY(@id_likes)`,
		Reason: "5.2 audit rows about the set"},
	{Table: "channel_move_journal", Class: Moved, Set: `channel_id = @channel`,
		Reason: "8.3 (rdb 0249, T2): the journals of earlier moves of this channel into <SRC> are its history and follow it"},
	{Table: "channel_move_steps", Class: Moved, Set: `channel_id = @channel`,
		Reason: "8.3 (rdb 0249, T2): the steps of those journals (FK to channel_move_journal)"},
}

var rewrittenTables = []Entry{
	{Table: "tenant_memberships", Class: Rewritten, Refs: `@channel = ANY(channel_order)`,
		Reason: "M5: the channel id is removed from every <SRC> channel_order"},
	{Table: "fleet_lanes", Class: Rewritten, Refs: `issue_key = ANY(@issue_keys)`, Reason: "M11: old issue keys rewritten to the new ones"},
	{Table: "fleet_asks", Class: Rewritten, Refs: `issue_key = ANY(@issue_keys)`, Reason: "M11: old issue keys rewritten to the new ones"},
	{Table: "gcal_event_map", Class: Rewritten, Refs: `event_id = ANY(@events)`,
		Reason: "5.1a: not carried (its connection is a <SRC> member's); before P4, T5 claims the connection and deletes the Google event, then P4's cascade drops the row"},
	{Table: "topic_tag_links", Class: Rewritten, Refs: `task_id = ANY(@tasks) OR task_id = ANY(@msgs) OR task_id = ANY(@docs) OR task_id = ANY(@events)`,
		Reason: "spec 196 2.2 (rdb 0328): not carried as it is, its tag_id is a <SRC> tag; the topic_tag_stamps part relinks each slug of the topics and their messages (spec 212 3.3, rdb 0423) to <DST>'s tag (made when missing), keeping each link's kind and source, and deletes the <SRC> links, pruning unused tags; a doc's links (section 9, rdb 0383) are relinked by the workspace_doc part, and the <SRC> doc's and entry's delete triggers drop theirs"},
	{Table: "channel_box_pins", Class: Rewritten, Refs: `channel_id = @channel`,
		Reason: "spec 164 B1 (rdb 0246): not carried, its boxes are <SRC> pins; the <DST> channel starts unpinned (any box, 164 3.3) and the <SRC> rows go with the channel's delete (FK cascade)"},
	{Table: "topic_box_pins", Class: Rewritten, Refs: `task_id = ANY(@tasks)`,
		Reason: "spec 164 D1 (rdb 0448): not carried, its boxes are <SRC> pins; the moved topics start with no pin of their own and the <SRC> rows are deleted by the move (store/topic_box_pins.go; no FK to a topic)"},
	{Table: "scheduled_tasks", Class: Rewritten, Refs: `@channel = ANY(scope_where) OR (action_kind = 'move' AND action_spec->>'channel' = @channel) OR ` +
		search.ChannelTermSQL("scope_query", "@channel"),
		Reason: "spec 187 8.1 (rdb 0331, 0333): not carried; the moved channel's id is removed from a staying task's scope_where and from a move action's target, its in: terms from scope_query (SPL-6692), and a task left with no channel, or limited to it by its query, is paused (channel_moved)"},
}

var recomputedTables = []Entry{
	{Table: "message_period_counts", Class: Recomputed, Reason: "5.1 aggregate counter (C9)"},
	{Table: "quota_counts", Class: Recomputed, Reason: "5.1 left in <SRC>: per-person rate windows (rdb 0127), names no channel; the class is kept so the proof skips the table"},
	{Table: "topic_head_tenants", Class: Recomputed, Reason: "5.1 aggregate counter (C9)"},
	{Table: "tenant_change_stamps", Class: Recomputed, Reason: "5.1 change stamps bumped so cached views refetch"},
	{Table: "issue_counters", Class: Recomputed, Reason: "F6: <DST>'s counter advances by the renumbered issues"},
}

var refuseTables = []Entry{
	{Table: "embed_visitors", Class: Refuse, Set: `channel_id = @channel`,
		Reason: "5.1b: embed_customers.embed_id is hub-wide and in the iframe URL, so <DST> cannot hold the parent; plan refuses (Q6), a copy does not carry it"},
	// spec 179 row B1 (rdb 0297): a paused topic holds its issues onhold
	// until Resume restores them, so the move waits for the resume. Neither
	// table has a channel column: @tasks is the moved channel's task set.
	// Moving the pause with the channel (Moved) is a spec 169 follow-up.
	{Table: "topic_pauses", Class: Refuse, Set: `task_id = ANY(@tasks)`,
		Reason: "spec 179 B1: plan refuses while a topic in the channel is paused; resume it first"},
	{Table: "topic_pause_issues", Class: Refuse, Set: `task_id = ANY(@tasks) OR number = ANY(@numbers)`,
		Reason: "spec 179 B1: plan refuses while a pause holds an issue of the channel onhold; resume it first (Resume restores it by number, F6 renumbers it)"},
	// spec 202 row L1 (rdb 0410): a translation is its own document with no
	// tree node, so @docs never holds it, and deleting the moved source in
	// <SRC> would delete it (trigger _drop_doc). Moving translations with
	// their source (Moved) is a spec 169 follow-up.
	{Table: "workspace_doc_translation", Class: Refuse, Set: `source_doc_id = ANY(@docs) OR doc_id = ANY(@docs)`,
		Reason: "spec 202 L1: plan refuses while a document of the channel has a translation; delete the translation first"},
}

var notChannelTables = concat(
	notChannel("the workspace itself, its hosts, billing and settings",
		"tenants", "tenant_hosts", "tenant_seat_periods", "payment_checkouts", "tenant_agent_caps",
		"tenant_agent_split_kind", "agent_lifecycle_config", "embed_customers",
		"demo_bans", "workspace_vendor_keys", "workspace_vendor_key_boxes", "workspace_vendor_key_settings",
		"workspace_vendor_key_audit", "member_activity", "member_clones", "workspace_use_minutes",
		"member_hourly_prices", "tenant_agent_model", "tenant_review_policy"),
	notChannel("spec 192 L2: a workspace's vendor logins per box, their audit and label names; names no spool channel",
		"workspace_vendor_login_audit", "workspace_vendor_login_labels", "workspace_vendor_login_pending"),
	notChannel("SPL-7854: the Auth Replicator's trusted boxes, sealed sign-in copies and audit; names no spool channel",
		"auth_replica_audit", "auth_replica_blobs", "auth_replica_boxes"),
	notChannel("spec 192 L5: a workspace's agent kind pauses per box; names no spool channel",
		"workspace_kind_pauses"),
	notChannel("spec 199: a workspace's share of the cluster and its place in the waiting set; names no spool channel",
		"workspace_cluster_shares", "cluster_share_waiting"),
	notChannel("a workspace's repo, its commits and deploys; names no spool channel",
		"software_projects", "workspace_repos", "release_notes", "estate_deploys", "commit_human_time",
		"commit_token_burn"),
	notChannel("workspace membership and roles; channel membership is channel_humans",
		"tenant_invites", "tenant_invite_roles", "tenant_member_roles", "tenant_role_grants", "rbac_roles",
		"human_status", "agent_sender_lists", "agent_sender_allow"),
	notChannel("boxes, keys and desks; a seat's <DST> desk is proved in P2b (W2), not moved",
		"boxes", "pins", "pins_history", "roster", "agent_seats", "agent_join_tokens", "agent_id_aliases",
		"box_beats", "box_facts", "box_lock_audit", "box_locks", "box_operators", "box_stats",
		"box_snapshots", "agent_model_reading"),
	notChannel("DM agents: a DM is two parties', not a channel's (M9)", "dm_agents"),
	notChannel("box file streams, keyed by box and path", "file_stream_folders", "file_stream_glob_audit",
		"file_stream_globs", "file_stream_lines", "file_streams"),
	notChannel("a lane's live console, keyed by box and agent (spec 153 3.20)", "lane_console"),
	notChannel("fleet state keyed by fleet, agent and box; lanes and asks are rewritten above",
		"fleet_leases", "od_pool", "agent_lifecycle_events", "shared_memory_lessons"),
	notChannel("costs keyed by agent, model and day", "cost_lines"),
	notChannel("hours of members, keyed by member and day; rows that name the set move (M6c, hours_jobs)",
		"hours_changes", "hours_crew_members", "hours_crews", "hours_days", "hours_holidays", "hours_member_pins",
		"hours_ops", "hours_periods", "hours_standard_days", "hours_terminals"),
	notChannel("a member's Google link; watch_channel_id is a calendar push channel, not a spool channel",
		"gcal_connections", "contacts_sync"),
	notChannel("the workspace's Qto doc namespaces and their old-slug redirects (rdb 0349, spec 137 namespaces.md); a moved doc lands in <DST>'s default namespace",
		"workspace_doc_namespace", "workspace_doc_namespace_alias"),
	notChannel("the workspace's label catalogue; T5b creates each missing label_id of a moved issue in <DST>", "issue_labels"),
	notChannel("the workspace's milestones (rdb 0451, spec 112 13.3), name no channel; STORE-2 clears a moved epic's milestone_id", "milestones"),
	notChannel("the workspace's event tag catalogue; T8 (spec 097 11.9) maps a moved event's tags by name in <DST>", "calendar_tags"),
	notChannel("the workspace's topic tag list (rdb 0328, spec 196 2.2); a moved topic's slugs are made in <DST> by the topic_tag_stamps part", "topic_tags"),
	notChannel("the workspace's monthly invoices and their reminder (rdb 0315, spec 181 B12), keyed by month, name no channel",
		"private_workspace_invoices"),
	notChannel("marketing_*.channel_id is a social-media channel (rdb 0187), not a spool channel",
		"marketing_channel_tokens", "marketing_channels", "marketing_metric_definitions",
		"marketing_metric_samples", "marketing_post_events", "marketing_posts"),
	notChannel("a workspace's own marketing post text, keyed by workspace and author (rdb 0274), names no channel",
		"marketing_drafts"),
	notChannel("repo-doc edits name a git path and ref; T8's free-text scan (5.2) reads target_ref",
		"repo_doc_author_notices", "repo_doc_authors", "repo_doc_edits"),
	notChannel("browser timing samples keyed by session", "wui_perf_samples"),
	notChannel("daily web UI open counts per allow-listed feature key (SPL-7607), names no channel", "wui_ui_feature_counts"),
	notChannel("Netvisor finance data of the workspace's owner human (spec 125 B4), names no channel",
		"netvisor_card_cost_lines", "netvisor_forecast_items", "netvisor_settings", "netvisor_snapshots"),
	notChannel("bank account transactions of the human named on each row (rdb 0443, spec 125 section 12), names no channel",
		"account_transactions"),
	notChannel("the tax index of the workspace's main box (rdb 0326, spec 143 taxes-tab.md), names no channel",
		"tax_documents", "tax_snapshots"),
	notChannel("the workspace's invoiced income, keyed by invoice number (rdb 0259)", "income_invoices"),
	notChannel("a scheduled task's run history (rdb 0331, spec 187 4.6), keyed by task and cause; the task stays in <SRC>",
		"scheduled_task_runs"),
	notChannel("the workspace's price plan and its lines (rdb 0302, spec 181 B1), names no channel",
		"price_plan_lines", "price_plans"),
	notChannel("the workspace's private-workspace order, its provisioning order (rdb 0314, spec 181 B2), names no channel",
		"workspace_orders"),
	notChannel("the workspace's cancel and its 30-day purge (rdb 0319, spec 181 B9), names no channel",
		"workspace_cancellations"),
	notChannel("tombstones of deleted Qto docs for the media sweep (rdb 0306, spec 190); the Qto part of a move drops the ones its <SRC> doc delete writes",
		"workspace_doc_gone"),
	notChannel("spec 195 T1 (rdb 0388): append-only message/topic revoke audit log and per-box revoke frame queue; names no channel",
		"message_revocations", "box_revokes"),
	notChannel("a person's or a box's saved searches (rdb 0407, spec 209 4.6), keyed by owner, name no channel; a view stays with its owner in <SRC>",
		"saved_views"),
	notChannel("the workspace delete's journal (rdb 0414, spec 203 3.5), counts only, operator scope only, outlives its workspace; names no channel",
		"workspace_deletion_journal"),
	notChannel("spec 194 B3 (rdb 0428): a workspace's uploads of posted files to its Google Drive and their append-only audit; channel_id, task_id and msg_id record where the file was posted, Drive is the archive, and the record stays in <SRC> (carrying it is a spec 169 follow-up)",
		"drive_uploads", "drive_upload_events"),
)

// notChannel returns NotChannel entries that share one reason.
func notChannel(reason string, tables ...string) []Entry {
	out := make([]Entry, len(tables))
	for i, t := range tables {
		out[i] = Entry{Table: t, Class: NotChannel, Reason: reason}
	}
	return out
}

func concat(groups ...[]Entry) []Entry {
	var out []Entry
	for _, g := range groups {
		out = append(out, g...)
	}
	return out
}

// Lookup returns the entry of a table.
func Lookup(table string) (Entry, bool) {
	for _, e := range Catalogue {
		if e.Table == table {
			return e, true
		}
	}
	return Entry{}, false
}
