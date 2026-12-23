# Spec 214: Complete workspace copy (source to target)

Version **v0.1.0** (2026-12-23, SPL-9014): initial specification for copying all data from one workspace (`<SRC>`) into another workspace (`<DST>`) by a person who administers both. **Status: Planned** (docs only; nothing built yet).

Related specs:
- [Spec 114: Workspace documents are private; sharing is a deliberate grant](../114-workspace-doc-privacy-sharing/spec.md) (per-workspace 052 buckets, `workspace_doc_share`, and single-workspace restore gap)
- [Spec 169: Moving a channel between workspaces](../169-channel-workspace-move/spec.md) (`internal/channelmove/catalogue.go`, `tenant_id` table inventory, ID redirection, and message link rewriting)

---

## 1. Owner asks (verbatim, HUM-10, t1 topic `4c402f82-75c7-4eec-98c2-9000ebc4e7d7`)

| msg | text |
|---|---|
| `65a0eb28` (11:07Z) | "I want to be able to complete copy the data from one workspace to another , in case I do have access to both the src and the target repository" |
| `c0ab5844` (11:43Z), on poll `012f3428` ("What should the copy take? (pick any)") | "EVERYTHING" (= channels, topics and messages; issues, epics and comments; Qto documents and assets; workspace settings, tags and saved views; members and roles) |
| `842d448b` (11:4xZ), on poll `012f3428` ("Into what target?") | "into any workspace which does not have the same channel name" |
| `6e227e15` (11:4xZ) | "and by data I mean firstc complete the channels copying - aka topics and msgs , and than issues" |

What the owner asks for:
1. **Access**: Any person who is an admin of **both** `<SRC>` and `<DST>` can copy `<SRC>`'s data into `<DST>`.
2. **Scope ("EVERYTHING")**: Copy all workspace data in three ordered phases:
   - **Phase 1**: Channels, topics, messages, and message attachments.
   - **Phase 2**: Issues, epics, and issue comments (and issue labels/counters).
   - **Phase 3**: The rest of EVERYTHING — Qto documents and assets/media, workspace settings, tags, saved views, members and roles (plus calendar/scheduled tasks).
3. **Target rule**: `<DST>` may be any workspace (empty or already holding data) that the caller administers, **provided no channel name in `<SRC>` clashes with any channel in `<DST>`**. On any clash, refuse the entire copy before writing anything, and list the clashing names.
4. **Copy, not move**: `<SRC>` remains intact and unchanged.

---

## 2. Access rule

The caller must be an authenticated human session (`HUM-*`) with admin standing in **both** `<SRC>` and `<DST>`:

- **Check**: `s.access(ctx, hum, tenant)` (defined in `csi-spl-api/src/go/spool-hub-api/internal/hub/rbac.go`) must succeed for **both** `tenant = <SRC>` and `tenant = <DST>`, and in **both** workspaces the caller must satisfy:
  - `a.TenantOwner || a.Has(rbac.Admin)` (the same admin standing check used in `internal/hub/log_events.go` and `internal/hub/file_streams_view.go`).
  - Caller is **not** an act-as clone (`!s.readerIsActAsClone(ctx, tenant, hum)` in either workspace).
  - Caller is **not** a `demo_user` (`a.Role != rbac.DemoUser`).
- **Same workspace**: `<SRC> == <DST>` is refused with `400 Bad Request` (`same_workspace`).
- **Insufficient standing / unknown workspace**: If the caller is not an active admin of `<SRC>` or is not an active admin of `<DST>`, refuse with `403 Forbidden` (`forbidden`). Do not leak whether `<DST>` or `<SRC>` exists to a caller who lacks access to it.
- **No operator-only bypass required for authz**: Unlike channel-move (`POST /v1/operator/channel-moves`), workspace copy is authorized for any workspace admin of both workspaces. Inside the store transaction, the copy executes under `app.rls_scope = 'operator'` (and `app.view_owner` for `saved_views`, which has no `operator_scope` policy per `rdb 0407`) only after the hub layer has verified dual-admin standing.

---

## 3. Target rule: channel-name clash check (refuse whole)

`<DST>` may be a brand-new empty workspace or an existing workspace that already contains channels, issues, docs, and members.

### 3.1 Pre-flight name check
Before Phase 1 writes a single row or object:
1. List all non-default channels in `<SRC>` (`channels` where `tenant_id = <SRC>` and `NOT IsDefaultChannel(channel_id)`).
   - Default channels (`DefaultChannels` in `internal/store/channels.go`: `lobby`/`general`, `alerts`, `feedback`, `public-id`, `scheduled-runs`) exist in every workspace by `rdb 0008` and are **excluded** from the clash check; their topics and messages are copied into `<DST>`'s corresponding default channel of the same `channel_id`.
2. List **all** channels in `<DST>` (`channels` where `tenant_id = <DST>`), **including archived channels** (`archived_at IS NOT NULL` or legacy `deleted_at IS NOT NULL`), because archived channels reserve their slug and name (`rdb 0092`, `0092_channel_archive.sql`).
3. A clash occurs if any non-default channel in `<SRC>` matches any channel in `<DST>` on:
   - **Slug**: `lower(src.channel_id) = lower(dst.channel_id)`, OR
   - **Display name**: `lower(trim(src.name)) = lower(trim(dst.name))`.
   - Case-insensitive comparison (`lower(trim(...))`) prevents visually identical duplicates such as `Ops` vs `ops`.

### 3.2 Refusal behaviour
- If one or more clashes exist:
  - **Refuse the entire copy** with `409 Conflict` (`error: "channel_name_clash"`).
  - The response body lists **every** clashing channel (sorted deterministically), including `channel_id`, `name`, and `archived: true|false` in `<DST>`:
    ```json
    {
      "error": "channel_name_clash",
      "detail": "target workspace already has channels with the same name or slug",
      "clashes": [
        {"channel_id": "ops", "name": "Ops", "dst_archived": false},
        {"channel_id": "old-proj", "name": "Old Project", "dst_archived": true}
      ]
    }
    ```
  - **Atomicity**: Nothing is copied to `<DST>` (0 DB rows written, 0 storage objects copied). An audit event `workspace.copy.refused` is recorded.

---

## 4. Scope: table-by-table inventory

Every table carrying `tenant_id` in `csi-spl-rdb/src/sql/postgres/spool-hub/` (tracked by `internal/channelmove/catalogue.go` and `rls_test.go`) falls into one of two groups: **Copied** (by phase) or **Not Copied** (with reason).

### 4.1 Phase 1 — Channels, topics, messages, and attachments

| Table | Action | Remapping / notes |
|---|---|---|
| `channels` | **Copy** | Non-default channels (active and archived) inserted into `<DST>` with same `channel_id`, `name`, `description`, `is_private`, `members_open_invite`, `archived_at`, `archived_by`, `created_by`, `created_at`. Default channels (`DefaultChannels`) already exist in `<DST>` and are skipped on insert. |
| `channel_humans` | **Copy (pending Q2)** | Copied for carried members if source members are added to `<DST>` (see Open question Q2). |
| `channel_invites` | **Copy (pending Q2)** | Copied for non-default channels if pending invites are carried into `<DST>` (see Open question Q2). |
| `channel_subscriptions` | **Pending Q5** | Whether box/agent subscriptions are copied or skipped is an open question for the owner (see Open question Q5). |
| `channel_loops`, `channel_loop_state` | **Copy (state pending Q6)** | `channel_loop_state.task_id` remapped via `id_map`; whether copied loops start paused or keep their active state is an open question for the owner (see Open question Q6). |
| `channel_box_pins` | **Not copied** | Box pins are bound to `<SRC>`'s `boxes` (`pins` are not copied). |
| `messages` | **Copy** | Copied for all channel topics (and DMs if workspace-scoped, or channel + issue topics in their respective phases). `msg_id`, `task_id`, `parent_task_id` remapped to fresh UUIDs in `id_map`. Whether `env` / `env_sig` are preserved or cleared is an open question for the owner (see Open question Q3). `body` links rewritten (Section 5.3). |
| `message_revisions` | **Copy** | `msg_id` remapped via `id_map`. |
| `message_reactions` | **Copy** | `msg_id` remapped via `id_map`. |
| `message_kind_changes` | **Copy** | `msg_id` remapped via `id_map`. |
| `message_moderation` | **Copy** | `msg_id` remapped via `id_map`. |
| `message_answers` | **Copy** | `answers` and `answer_msg_id` remapped via `id_map`. |
| `message_labels` | **Copy** | `msg_id` remapped via `id_map`; `label_id` ensured in `<DST>` `issue_labels`. |
| `topic_heads`, `topic_head_parts`, `topic_head_tenants` | **Recompute / Copy** | Recomputed in `<DST>` from copied `messages` (`last_msg_id` remapped). |
| `topic_priorities` | **Copy** | `task_id` remapped via `id_map`. |
| `topic_labels` | **Copy** | `task_id` remapped via `id_map`; `label_id` ensured in `<DST>` `issue_labels`. |
| `topic_free_requests` | **Copy** | `task_id` remapped via `id_map`. |
| `topic_loops`, `topic_loop_runs` | **Copy (state pending Q6)** | `task_id` remapped via `id_map`; whether `topic_loops` start paused or keep their state is an open question for the owner (see Open question Q6). |
| `topic_pauses`, `topic_pause_issues` | **Copy** | `task_id` remapped in Phase 1; `number` remapped in Phase 2 once issues are copied. |
| `topic_tag_stamps` | **Copy** | `task_id` remapped via `id_map`. |
| `read_marks` | **Copy** | `mark_key` (`ch:<channel>`, `t:<new_task>`, `f:<new_msg>`) and `msg_id` remapped via `id_map`. |
| `flow_watches`, `flow_events` | **Copy** | `task_id` and `msg_id` remapped via `id_map`. |
| `deliveries`, `delivery_live_acks`, `fallback_deliveries` | **Pending Q4** | Whether historical delivery rows are skipped or copied (with `msg_id` remapped) is an open question for the owner (see Open question Q4). Active `queued` deliveries are never re-enqueued to `<DST>` boxes. |
| **Storage (050 bucket)** `t/<src>/files/<sha256>` | **Copy** | Every `blob` attachment referenced in copied `messages.files` is copied to `t/<dst>/files/<sha256>`. |

### 4.2 Phase 2 — Issues, epics, and comments

| Table | Action | Remapping / notes |
|---|---|---|
| `issue_labels` | **Merge** | Upsert (`ON CONFLICT (tenant_id, label_id) DO NOTHING`) `<SRC>`'s label catalogue into `<DST>` so all copied issues and topic/message labels resolve. |
| `issue_counters` | **Advance** | Lock `<DST>`'s `issue_counters` row `FOR UPDATE`; allocate `N` contiguous numbers starting at `dst.last_number + 1`; update `last_number`. Record `old_number -> new_number` in `issue_map`. |
| `issues` | **Copy** | Epics (`'epic' = ANY(labels)`) and child issues copied with `number = issue_map[old_number]`, `parent_number = issue_map[old_parent_number]`, `task_id = id_map[old_task_id]`. `title` and `description` rewrite `<SRC_PREFIX>-<old>` -> `<DST_PREFIX>-<new>`. |
| `messages` (issue comments) | **Copy** | Every message whose `task_id` belongs to a copied `issues.task_id` or `issue_discussions.task_id` (and its `message_revisions`, `message_reactions`, `message_answers`, `message_labels`, `read_marks`, attachments) is copied with `task_id` and `msg_id` remapped via `id_map`. |
| `issue_events`, `issue_opens`, `issue_discussions`, `issue_discussion_closes` | **Copy** | `number` remapped via `issue_map`; `task_id` remapped via `id_map`. |
| `spec_sync_map` | **Copy** | `issue_number` remapped via `issue_map`; `qto_doc_id` linked after Phase 3 (or inserted in Phase 3). |

### 4.3 Phase 3 — Qto docs, settings, tags, saved views, members and roles

| Table | Action | Remapping / notes |
|---|---|---|
| `workspace_doc_namespace`, `workspace_doc_namespace_alias` | **Merge** | Non-default namespaces copied if absent (`ON CONFLICT DO NOTHING`); default namespace maps `<SRC>` default -> `<DST>` default. |
| `workspace_doc` | **Copy** | Fresh `id` in `id_map[old_doc_id] -> new_doc_id`, `tenant_id = <DST>`, preserving `title`, `rev`, `created_by`, `created_at`, `updated_at`, `description`, `restricted_to_human`. |
| `workspace_doc_item` | **Copy** | Fresh `id` in `id_map`, `doc_id = id_map[old_doc_id]`, `parent_id = id_map[old_parent_id]`, `ord` preserved. `body` rewrites internal doc/topic/issue links and `/media/<sha256>.<ext>` (Section 5.3). |
| `workspace_doc_node` | **Copy** | Fresh `id` in `id_map`, `doc_id = id_map[old_doc_id]`, `parent_id = id_map[old_parent_id]`, `namespace_id` mapped. |
| `workspace_doc_acl` | **Copy** | `node_id = id_map[old_node_id]`. |
| `workspace_doc_rev_log`, `workspace_doc_version`, `workspace_doc_item_snap` | **Copy** | `doc_id` and `item_id` remapped via `id_map`. |
| `workspace_doc_media` | **Copy** | `doc_id = id_map[old_doc_id]`, `sha256`, `ext`, `kind`, `bytes`, `name` preserved. |
| `workspace_doc_translation` | **Copy** | `source_doc_id` and `doc_id` remapped via `id_map`. |
| **Storage (052 buckets)** `qto-assets/<sha256>`, `qto-media/<doc_id>/<sha256>.<ext>` | **Copy** | `qto-assets/<sha256>` copied from `<SRC>`'s 052 bucket to `<DST>`'s 052 bucket. `qto-media/<old_doc_id>/<sha256>.<ext>` copied to `qto-media/<new_doc_id>/<sha256>.<ext>`. |
| `tenants.settings` | **Merge (conflict policy pending Q1)** | `<SRC>` `tenants.settings` JSONB keys merged into `<DST>` `tenants.settings` (excluding `tenants.root_pubkey`, `billing_status`, `plan_id`, `display_name`). Conflict policy (preserve `<DST>` keys or overwrite) is an open question for the owner (see Open question Q1). |
| `topic_tags`, `topic_tag_links` | **Merge + Copy** | Tags merged by `slug` (`ON CONFLICT (tenant_id, slug) DO NOTHING`); `topic_tag_links` copied with `tag_id` mapped to `<DST>`'s `tag_id` and `task_id` remapped via `id_map` (topics, issues, docs, calendar events). |
| `saved_views` | **Copy** | Copied for each carried member (`owner_id = HUM-*`), fresh `view_id` in `id_map`, respecting `owner_scope` RLS (`SET LOCAL app.view_owner = owner_id`). Box-owned views (`box:*`) are **not** copied. |
| `tenant_memberships`, `tenant_member_roles`, `tenant_role_grants`, `rbac_roles` | **Pending Q2** | Whether active `<SRC>` human memberships and roles are added to `<DST>` is an open question for the owner (see Open question Q2). If added, `ON CONFLICT DO NOTHING` for existing `<DST>` members and `channel_order` appended with copied `<SRC>` channels. |
| `tenant_invites`, `tenant_invite_roles` | **Pending Q2** | Whether pending `<SRC>` invites are added to `<DST>` is an open question for the owner (see Open question Q2). |
| `calendar_tags`, `calendar_events`, `calendar_guests` | **Copy** | `event_id` remapped via `id_map`; `topic_id` remapped via `id_map`. |
| `scheduled_tasks` | **Copy (state pending Q6)** | Copied with `channel` / `scope_where` / `scope_query` preserved (since channel slugs did not clash). Whether copied schedules start paused (`state = 'paused'`) or keep their state is an open question for the owner (see Open question Q6). |
| `activity_categories` | **Merge** | Upserted by category key (`ON CONFLICT DO NOTHING`). |
| `software_projects`, `workspace_repos` | **Copy** | Copied with fresh IDs and `tenant_id = <DST>`; `workspace_repos` resets `auth_mode = 'ingest_only'` and clears `github_installation_id` so `RepoSyncTargets` does not re-sync `<SRC>`'s repository. |
| `tenant_review_policy` | **Merge** | Copied if absent in `<DST>` (`ON CONFLICT DO NOTHING`); `<DST>`'s existing policy takes precedence if already set. |
| `contacts_sync` | **Not copied** | Moved to Section 4.4 (`PRIMARY KEY (human_id)` across the whole DB; FK to `gcal_connections`, which is not copied). |
| `shared_memory_lessons` | **Copy** | Copied with fresh IDs and `tenant_id = <DST>`. |
| `cost_allocations`, `cost_splits`, `cost_view_rules` | **Copy** | Workspace cost configuration copied into `<DST>`. |
| `marketing_channels`, `marketing_drafts`, `marketing_posts`, `marketing_post_events`, `marketing_metric_definitions`, `marketing_metric_samples` | **Copy** | Workspace marketing channels, drafts, historical posts (`status NOT IN ('scheduled', 'dispatching')` so `ClaimMarketingPosts` / `metaClaimTx` do not dispatch them), events, and metric definitions/samples copied into `<DST>` (tokens excluded in Section 4.4). |
| `hours_entries`, `hours_minutes`, `hours_periods`, `hours_entry_spans`, `hours_adjustments`, `hours_changes`, `hours_days`, `hours_ops`, `hours_crews`, `hours_crew_members`, `hours_holidays`, `hours_jobs`, `hours_plan`, `hours_standard_days`, `member_hourly_prices` | **Copy** | Workspace time-tracking records, plans, crews, jobs, holidays, and member hourly rates copied into `<DST>` (`commit_human_time` excluded in Section 4.4). |
| `repo_doc_authors`, `repo_doc_edits`, `repo_doc_author_notices` | **Copy** | Repo documentation authorship and settled edit records copied into `<DST>`; unfinished edits (`status IN ('queued', 'pushing')`) are **not** copied so `ClaimRepoDocEdits` does not push them to git a second time. |

### 4.4 Explicitly NOT copied (and why)

| Category | Tables | Why not copied |
|---|---|---|
| **Keys, tokens & secrets** | `tenants.root_pubkey`, `pins`, `pins_history`, `hours_member_pins`, `hours_terminals`, `agent_join_tokens`, `workspace_vendor_keys`, `workspace_vendor_key_boxes`, `workspace_vendor_key_settings`, `workspace_vendor_login_labels`, `workspace_vendor_login_pending`, `marketing_channel_tokens`, `gcal_connections`, `gcal_event_map`, `contacts_sync`, `auth_replica_boxes`, `auth_replica_blobs`, `netvisor_settings`, `netvisor_snapshots`, `netvisor_forecast_items`, `netvisor_card_cost_lines` | Cryptographic keys, OAuth/API tokens, terminal hardware bindings, and external credentials are bound to `<SRC>`'s identity and boxes; copying them would leak secrets or break `<DST>`'s trust boundary. `contacts_sync` holds one person's Google Contacts binding (`PRIMARY KEY (human_id)` across the whole database, with a `sync_token` and FK `(tenant_id, human_id)` to `gcal_connections`), not workspace contacts. |
| **Boxes, desks & fleet state** | `boxes`, `roster`, `agent_seats`, `agent_id_aliases`, `agent_sender_allow`, `agent_sender_lists`, `dedicated_agents`, `box_beats`, `box_facts`, `box_locks`, `box_operators`, `box_stats`, `box_snapshots`, `tenant_agent_caps`, `tenant_agent_split_kind`, `tenant_agent_model`, `agent_lifecycle_config`, `agent_lifecycle_events`, `agent_model_reading`, `workspace_kind_pauses`, `fleet_leases`, `fleet_lanes`, `fleet_asks`, `od_pool`, `lane_console`, `dm_agents`, `file_streams`, `file_stream_lines`, `file_stream_globs`, `file_stream_folders` | Physical machines, agent desks, sender allowlists, and live fleet queues belong to `<SRC>`'s box topology, not workspace data. |
| **Billing, hosts, embeds & legal** | `tenant_hosts`, `tenant_seat_periods`, `payment_checkouts`, `workspace_orders`, `workspace_cancellations`, `price_plans`, `price_plan_lines`, `private_workspace_invoices`, `income_invoices`, `tax_documents`, `tax_snapshots`, `embed_customers`, `embed_visitors`, `demo_bans`, `member_clones` | Billing plans, invoices, custom domains, embed iframe keys, and act-as clone bindings are per-workspace commercial/security bindings. |
| **Cross-tenant shares & tombstones** | `workspace_doc_share` (planned by spec 114), `workspace_doc_gone`, `public_export_workspace` | A `workspace_doc_share` (planned by spec 114) or `public_export_workspace` is a deliberate cross-tenant/public grant to `<SRC>`; copying it silently to `<DST>` would bypass receiver consent. `workspace_doc_gone` holds deletion tombstones for `<SRC>`'s media sweep. |
| **Audit, telemetry & runtime logs** | `operator_audit`, `sql_query_audit`, `workspace_events`, `demo_post_audit`, `box_lock_audit`, `workspace_vendor_key_audit`, `workspace_vendor_login_audit`, `auth_replica_audit`, `file_stream_glob_audit`, `channel_move_journal`, `channel_move_steps`, `channel_move_redirects`, `workspace_deletion_journal`, `message_revocations`, `box_revokes`, `quota_counts`, `wui_perf_samples`, `wui_ui_feature_counts`, `usage_events`, `token_budgets`, `cost_lines`, `scheduled_task_runs`, `estate_deploys`, `release_notes`, `commit_human_time`, `member_activity`, `human_status`, `message_period_counts`, `workspace_use_minutes`, `tenant_change_stamps` | Audit logs, deploy/release telemetry, usage counters, deletion journals (`workspace_deletion_journal`), and ephemeral presence/cache stamps record historical actions or runtime state on `<SRC>` and must not be forged or replayed in `<DST>`. `commit_human_time` references `release_notes` via `commit_human_time_note_fk`. The copy operation writes its own audit events (Section 8). |

---

## 5. ID remapping and link rewriting

Because `<DST>` may already contain data (and `<SRC>` continues to operate independently after the copy), `<DST>` must never share primary-key UUIDs or collide on issue numbers with `<SRC>`.

### 5.1 UUID remapping (`id_map`)
- Mint a fresh UUIDv4 (`internal/uid`) for every copied entity:
  - `msg_id` (`messages`)
  - `task_id` and `parent_task_id` (`messages`, `topic_*`, `issues`, `issue_discussions`, `calendar_events`)
  - `doc_id` (`workspace_doc`), `item_id` (`workspace_doc_item`), `node_id` (`workspace_doc_node`)
  - `event_id` (`calendar_events`), `view_id` (`saved_views`), `tag_id` (`topic_tags` mapped to `<DST>`'s tag UUID for the same slug)
- Store the mapping `(kind, old_id -> new_id)` in memory for the transaction and persist it in the copy job record (Section 7) for idempotency and phase resumption.

### 5.2 Issue numbers and keys (`issue_map`)
- `<DST>` keeps its own `issue_counters.prefix` (e.g. `DST`) and `last_number`.
- Lock `<DST>`'s `issue_counters` row `FOR UPDATE` at the start of Phase 2.
- Sort `<SRC>` issues by `number ASC` and assign `new_number = dst.last_number + rank` (`1..N`), updating `dst.last_number += N`.
- Remap `issues.parent_number` using `issue_map[old_parent_number]`.
- Rewrite `<SRC_PREFIX>-<old_number>` -> `<DST_PREFIX>-<new_number>` (word-boundary matched) in:
  - `issues.title`, `issues.description`
  - `messages.body` (both channel topics and issue comments)
  - `workspace_doc_item.title`, `workspace_doc_item.body`

### 5.3 Body links and attachment paths
- **Topic & message links**: Replace `/t/<old_task_id>` with `/t/<new_task_id>` and any `<old_msg_id>` UUID references in `messages.body` and `workspace_doc_item.body` using `id_map`.
- **Qto doc links**: Replace `<old_doc_id>` UUID references in `messages.body` and `workspace_doc_item.body` using `id_map`.
- **Message attachments (050 bucket)**: `messages.files` entries with `mode = 'blob'` reference `file_id` (`sha256`). Copy object `t/<src>/files/<sha256>` -> `t/<dst>/files/<sha256>` in the 050 bucket. Because `file_id` is content-addressed, `messages.files` JSONB keeps the same `file_id`.
- **Qto doc assets & media (052 buckets)**:
  - `attrs.assets` (`qto-assets/<sha256>`): copy from `<SRC>`'s 052 bucket to `<DST>`'s 052 bucket at `qto-assets/<sha256>`.
  - `workspace_doc_media` (`qto-media/<old_doc_id>/<sha256>.<ext>`): copy from `<SRC>`'s 052 bucket to `<DST>`'s 052 bucket at `qto-media/<new_doc_id>/<sha256>.<ext>`.

---

## 6. Dry run and counts

A dry-run mode (`dry_run: true`, the default on CLI/`./run` actions; selectable via `?dry_run=true` or `"dry_run": true` on the API) performs:
1. Full dual-admin access verification (Section 2).
2. Full channel-name clash check (Section 3).
3. Read-only count scan (`SET TRANSACTION READ ONLY`) across `<SRC>` and `<DST>` for all three phases and storage objects.
4. **Zero writes** to `<DST>` database tables and `<DST>` storage buckets.

Dry-run response payload:
```json
{
  "copy_id": "00000000-0000-0000-0000-000000000000",
  "dry_run": true,
  "src": "src-ws",
  "dst": "dst-ws",
  "clashes": [],
  "counts": {
    "phase_1_channels": {"channels": 4, "topics": 28, "messages": 312, "attachments": 19},
    "phase_2_issues": {"issues": 45, "epics": 5, "comments": 120, "labels_added": 3},
    "phase_3_rest": {"docs": 12, "doc_items": 140, "doc_assets": 8, "doc_media": 4, "tags": 15, "saved_views": 6, "members_added": 3}
  },
  "storage_bytes": {"attachments_050": 4194304, "qto_052": 1048576},
  "excluded_counts": {"keys_and_secrets": 7, "audit_rows": 890}
}
```

---

## 7. Idempotency

- **Job journal (`workspace_copy_jobs`)**: Each copy request may supply an `idempotency_key` (UUID or client token, unique per `(src_tenant, dst_tenant, idempotency_key)`).
  - If a completed job exists for that `idempotency_key`, return the stored result (`200 OK`) without copying again.
  - If a job is currently `running` for `<SRC> -> <DST>`, return `409 Conflict` (`copy_in_progress`).
- **Phase-level atomicity & resumption**:
  - Each phase (Phase 1, Phase 2, Phase 3) executes in a single database transaction (or a single overall transaction when size permits, with phase checkpoints recorded in `workspace_copy_jobs` if split).
  - On any error (e.g., DB constraint, storage read failure), the active phase transaction rolls back cleanly.
- **Storage idempotency**:
  - Before copying `t/<src>/files/<sha256>` or `qto-assets/<sha256>` / `qto-media/<new_doc_id>/<sha256>.<ext>`, check if the target object already exists with the same size/sha256; if so, skip the copy.

---

## 8. Audit trail

Every copy attempt (refused, dry-run, or applied) writes structured audit events into `workspace_events` (for `<DST>` and `<SRC>`, or `operator_audit`) **without** logging secrets, credentials, or message/doc bodies:

| Event kind | When | Fields recorded |
|---|---|---|
| `workspace.copy.refused` | Access denied or channel-name clash | `actor` (`HUM-*`), `src`, `dst`, `reason` (`channel_name_clash` / `forbidden`), `clashes` (names only) |
| `workspace.copy.dry_run` | Dry run completed | `actor`, `src`, `dst`, `counts` |
| `workspace.copy.started` | Live copy begins | `copy_id`, `actor`, `src`, `dst` |
| `workspace.copy.phase_completed` | After each phase (1, 2, 3) | `copy_id`, `phase` (`1|2|3`), `counts` |
| `workspace.copy.completed` | All 3 phases + storage done | `copy_id`, `actor`, `src`, `dst`, `counts`, `duration_ms` |

---

## 9. Test plan (red / green)

Every test must run against real PostgreSQL (`SPOOL_TEST_PG_DSN`, non-superuser role with `FORCE RLS`) and a mock/temp blob store, with a red control verifying each guard fails when disabled:

1. **Dual-admin access matrix**:
   - Table-driven: `(admin of both -> 200)`, `(admin of src only -> 403)`, `(admin of dst only -> 403)`, `(developer/member of both -> 403)`, `(act-as clone of admin -> 403)`, `(demo_user -> 403)`, `(src == dst -> 400)`.
   - *Red control*: Skip `<DST>` admin check -> admin of `<SRC>` only succeeds (must fail).
2. **Channel-name clash refusal**:
   - Clash on exact slug (`ops` == `ops`), case-insensitive name (`Ops` == `ops`), and archived channel in `<DST>` (`archived_at IS NOT NULL`) -> `409 channel_name_clash` listing all clashes, **0 rows** written in `<DST>`.
   - Default channels (`lobby`, `alerts`, `feedback`, `public-id`, `scheduled-runs`) present in both -> allowed, no clash.
   - *Red control*: Filter `WHERE archived_at IS NULL` on `<DST>` channels -> archived clash is not caught (must fail).
3. **Phased copy & completeness**:
   - Phase 1 copies channels, topics, messages, reactions, revisions, read marks, and 050 attachments; `<SRC>` row counts remain unchanged.
   - Phase 2 copies issues, epics (`parent_number`), issue comments, labels, and advances `<DST>` `issue_counters`.
   - Phase 3 copies Qto docs, items, nodes, ACLs, 052 assets/media, settings, tags, saved views (respecting `owner_scope`), and memberships/roles (per Q2).
4. **ID remapping & link rewriting**:
   - `<DST>` pre-seeded with existing channels, issues (`DST-1..DST-3`), and docs -> copied issues become `DST-4..`, all UUIDs are distinct from `<SRC>`, and `/t/<old_task>` + `<SRC>-1` in message bodies and doc bodies resolve to `/t/<new_task>` + `DST-4`.
5. **Secret & audit exclusion**:
   - Seed `<SRC>` with `pins`, `workspace_vendor_keys`, `operator_audit`, `workspace_doc_share`, and `workspace_events` -> assert **0** of those rows are copied to `<DST>`.
6. **Dry run & idempotency**:
   - `dry_run: true` returns exact counts and leaves `<DST>` DB and buckets untouched.
   - Repeating the live request with the same `idempotency_key` returns `200 OK` with identical `<DST>` counts (no duplicate rows).

---

## 10. Phased implementation plan

Implementation follows the owner's explicit phase order (`msg 6e227e15`):

| Phase | Scope | Done when |
|---|---|---|
| **P0: Pre-flight, authz & journal** | Dual-admin check, channel-name clash check (active + archived, default channels excluded), `workspace_copy_jobs` migration, dry-run counter, audit events | Access matrix + clash tests (with red controls) green on Postgres; dry-run returns accurate counts with 0 writes |
| **P1: Channels, topics, messages & attachments** | Copy `channels`, `channel_humans` (per Q2), `channel_invites` (per Q2), `channel_*` (per Q5 / Q6), `messages` (channel topics), `message_*`, `topic_*`, `read_marks`, `flow_*`, and 050 attachments `t/<src>/files/<sha256>` -> `t/<dst>/files/<sha256>` with UUID remapping and link rewriting | Phase 1 tests green on Postgres + blob store; `<SRC>` unchanged; `<DST>` topics, messages, and attachments readable in WUI/API |
| **P2: Issues, epics & comments** | Merge `issue_labels`, advance `issue_counters`, copy `issues` (remapping `number` and `parent_number`), issue comment `messages`, `issue_events`, `issue_opens`, `issue_discussions`, `issue_discussion_closes`, `spec_sync_map`, and rewrite `<SRC>-N` -> `<DST>-M` in bodies | Phase 2 tests green; epics and child issues preserve hierarchy; issue comments and key links resolve in `<DST>` |
| **P3: Qto docs, settings, tags, views, members & roles** | Copy `workspace_doc*`, 052 `qto-assets/` and `qto-media/<new_doc_id>/`, merge `tenants.settings` (per Q1), `topic_tags` + `topic_tag_links`, `saved_views` (under `app.view_owner`), `tenant_memberships` + roles/invites (per Q2), `calendar_*`, `scheduled_tasks` (state per Q6), remaining workspace tables; secret/audit exclusion tests | Phase 3 tests green; full end-to-end copy + idempotency + secret-exclusion tests green on Postgres (`PRE_PUSH_TIER=full`) |

---

## Open questions for the owner

1. **Q1 (`tenants.settings` conflict policy)**: When `<DST>` already has a key in `tenants.settings`, should the copy preserve `<DST>`'s existing key or overwrite it with `<SRC>`'s value?
2. **Q2 (Memberships and invites privacy)**: Should active `<SRC>` members (`tenant_memberships`, `tenant_member_roles`, `tenant_role_grants`, `rbac_roles`, `channel_humans`) and pending `<SRC>` invites (`tenant_invites`, `tenant_invite_roles`, `channel_invites`) be added to `<DST>`, or should `<DST>` keep only its existing membership list?
3. **Q3 (`messages.env` / `env_sig`)**: When copying `messages`, should `env` and `env_sig` be preserved as historical payload or cleared (unsigned copy)?
4. **Q4 (`deliveries`, `delivery_live_acks`, `fallback_deliveries`)**: Should historical delivery rows be skipped or copied (with `msg_id` remapped)?
5. **Q5 (`channel_subscriptions`)**: Should `channel_subscriptions` be copied into `<DST>` or skipped?
6. **Q6 (Loops and scheduled tasks state)**: Should copied `channel_loops`, `topic_loops`, and `scheduled_tasks` start paused in `<DST>` or preserve their active state from `<SRC>`?

<!-- version: 0.1.0 · updated: 2026-12-23 · last-edit: 2026-12-23T00:55:00Z -->
