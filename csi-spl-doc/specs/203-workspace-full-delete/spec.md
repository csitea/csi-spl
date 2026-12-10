# Spec 203: Full Deletion of All Data of a Workspace

**Feature ID**: `203-workspace-full-delete` · **Status**: Draft (Spec Only) · **Version**: 0.1
**Created**: 2026-12-10 · **Epic**: `SPL-2403` · **Issue**: `SPL-7630` · **Lane**: `a-358`
**Class**: `feature` · **Kind**: `specs_and_docs`
**Discussion**: `topic:c9b7c495-3deb-40d6-9ce6-1b20e47d8baf` (`t1`; owned by the current dispatch lease holder)
**Measured on**: `origin/master` `412daa987c` (342 SQL migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/`, latest `0362_fleet_load_slots.sql`, applied in full to a clean local PostgreSQL 16 container as a non-superuser owner role, `n = 1` catalog pass).
**Next-free check**: `git ls-tree --name-only origin/master csi-spl-doc/specs/ | sort | tail -5` -> `199-workspace-cluster-share`, `200-prompt-docs`, `201-ergo-bedrock-vendor`, `202-qto-docs-multilang`, `README.md` (`203` is free).
**Authority**: this file for the full workspace deletion inventory, erase order, safety gates, verification re-count, drill procedure, build rows, and open owner questions. Status vocabulary follows [README.md](../README.md) §2.3. Docs only: this spec builds nothing ([README.md](../README.md) §2.4).

Placeholders used throughout: `<WS>` (the target workspace / `tenant_id` slug), `<target-workspace>` (the first production workspace named in issue `SPL-7630`, never committed to this public repository per `SPL-1874` and `developer-guide.md` §2.5.1), `<fqdn>` (`BASE_DOMAIN` from cnf), `<env>` (`dev` or `prd`), `<box>` (a fleet or dedicated box id), `<repo>` (`owner/name`), `<msg-id>` (an owner message UUID or 8-hex prefix). No credential path, customer name, personal name, or box tag appears here.

Builds on, and does not repeat:

- [024 spool-tenant-hosts](../024-spool-tenant-hosts/spec.md) and [105 wildcard-tenant-hosts](../105-wildcard-tenant-hosts/spec.md): per-tenant Firebase Hosting custom domains (`019`), Cloud DNS records (`025`), and `tenant_hosts` (`rdb 0015`).
- [041 spool-topic-archive-delete](../041-spool-topic-archive-delete/spec.md): topic hard-delete cascade and blob retention.
- [100 search-index](../100-search-index/spec.md): in-Postgres `tsvector` GIN search via `SECURITY DEFINER` `NOLOGIN` role (`spool_search_reader`, pattern S1r).
- [108 workspace-owned-boxes](../108-workspace-owned-boxes/spec.md) and spec 158: shared fleet desks vs. dedicated workspace boxes (`do_spl_box_workspace_setup`, `<SPL_WS_BASE>/claim`).
- [113 workspace-docs-qto](../113-workspace-docs-qto/spec.md), [114 workspace-doc-privacy-sharing](../114-workspace-doc-privacy-sharing/spec.md), and [190 qto-doc-media](../190-qto-doc-media/spec.md): Qto document tables, `workspace_doc_gone`, per-workspace GCS buckets (`052-gcs-workspace-docs`), and daily Qto backups.
- [127 workspace-vendor-keys](../127-workspace-vendor-keys/spec.md) and [159 byo-ai-keys](../159-byo-ai-keys/spec.md): KMS-envelope encrypted vendor keys in Postgres (`workspace_vendor_keys`, no `operator_scope` policy) and per-workspace CLI logins.
- [169 channel-workspace-move](../169-channel-workspace-move/spec.md): `internal/channelmove/catalogue.go` compile-and-DB catalogue gate pattern covering every `tenant_id` table.
- [171 workspace-own-repo](../171-workspace-own-repo/spec.md): `software_projects`, `workspace_repos`, `release_notes`, `estate_deploys`.
- [181 buy-private-workspace-vm](../181-buy-private-workspace-vm/spec.md): private workspace cancel (`rdb 0319`), 30-day purge tick (`PurgeDueWorkspaces`), paid invoices outliving purge (`rdb 0322`), and `062-gcp-workspace-vms` (`do_spl_private_ws_cancel`).
- [194 workspace-google-drive-upload](../194-workspace-google-drive-upload/spec.md) and [199 workspace-cluster-share](../199-workspace-cluster-share/spec.md): per-workspace Drive SA (`072`) and cluster-share pool metadata.

---

## 0. The Owner's Ask and Decisions (D1..D6)

### 0.1 Verbatim Ask (`HUM-10`, `t1` topic `c9b7c495-3deb-40d6-9ce6-1b20e47d8baf`, 2026-12-09 22:5xZ)

- *"workspace deletion drill ..."*
- *"we need to enable the full deletion of all of the data of a workspace, start with this one"* (pointing to `<target-workspace>`, recorded in `SPL-7630`, never committed to git).

### 0.2 Owner Decisions (Poll `17c5b42b`, msg `7992cc8b`, 2026-12-09 23:0xZ)

Owner answer verbatim (msg `7992cc8b`): **"all of them, no archive needed to keep"**.

| ID | Decision | Source | Operational effect in this spec |
|---|---|---|---|
| **D1** | **Erase all workspace files** | msg `7992cc8b` | Delete all workspace objects in `050-gcs-files` (`t/<WS>/files/*`, `tmp/<WS>/*`), all live and noncurrent object versions in `052-gcs-workspace-docs` (`<bucket_prefix><WS>`), and any `051-gcs-docs/.edits/` overlays owned by `<WS>`. |
| **D2** | **Erase all workspace docs (Qto)** | msg `7992cc8b` | Delete all 9 Qto tables (`workspace_doc*`, `workspace_doc_gone`, `spec_sync_map`), including `restricted_to_human` docs, plus the workspace's `052` GCS bucket (D1) and daily `backup/` objects inside it. |
| **D3** | **Erase web address and hosting** | msg `7992cc8b` | Remove `<WS>` from `env.dns.mapped_tenants` and `steps.052-gcs-workspace-docs.workspaces`, destroy its `052` bucket + IAM, its `019` Firebase Hosting custom domain, its `025` Cloud DNS `A` + `TXT` records, any `021` hosted site custom domain if present, and its `tenant_hosts` row. |
| **D4** | **Erase boxes and agent seats** | msg `7992cc8b` | Revoke every pin and open join token, close all live box and WUI WebSockets, erase all hub box/roster/seat/stream/console tables, stop and remove desk sidecars and local desk dirs on fleet boxes, tear down any dedicated box enrolment (`do_spl_box_workspace_setup`), and destroy any `062` private workspace VM. |
| **D5** | **Erase workspace's own git repository** | msg `7992cc8b` | Delete hub rows (`workspace_repos`, `software_projects`, `release_notes`, `estate_deploys`, `commit_human_time`), remove box-local clones/worktrees solely owned by `<WS>`, and erase `<WS>`'s own remote git repository if it has one (guarded against protected/shared repos such as `csitea/csi-spl`; exact remote mechanism confirmed in Q3). |
| **D6** | **Keep no export or archive** | msg `7992cc8b` | **No pre-erase export or archive is created or retained.** Dry-run inventory counts (`DRY_RUN=1`), the post-erase re-count proving `0`, and a counts-only deletion journal (no content) stay mandatory. |

Backups and PITR retention remain an open owner decision (**Q1**, §6).

---

## 1. Today, Measured (`origin/master` `412daa987c`)

No general full-workspace deletion action or spec exists today. What *does* exist is a **partial, private-VM-only cancellation and delayed cascade** (spec 181 row B9), plus three reusable teardown primitives:

| Existing artifact (`file:line` on `412daa987c`) | Status | What it does today | Why it is NOT full workspace deletion |
|---|---|---|---|
| `POST /v1/operator/workspaces/{id}/cancel` (`csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_cancel.go:44`), `store.CancelWorkspace` + `store.PurgeDueWorkspaces` (`internal/store/workspace_cancel.go:294,378`), `rdb 0319` & `0322` | Partial | Revokes pins/join tokens, closes box sockets, waits 30 days (`workspace_cancellations_30_days`), then runs `DELETE FROM tenants WHERE tenant_id = $1`. | (1) Refuses every non-`private_vm` workspace (`ErrNotPrivateWorkspace`, `:335`); (2) enforces a 30-day delay; (3) bare `DELETE FROM tenants` leaves **13 non-cascading `tenant_id` tables** and **3 indirect `public` tables** behind, leaves `personal.*` untouched, and fails with FK error if the workspace is in `public_export_workspace`; (4) erases no GCS objects (`050`/`051`/`052`), no DNS/Firebase host, no fleet box desks, and no git repo; (5) produces no dry-run counts and no re-count to 0. |
| `do_spl_private_ws_cancel` (`csi-spl-orc/src/bash/run/spl-private-ws-cancel.func.sh:29`) | Implemented (VM only) | Calls hub `/cancel`, removes `<WS>` from `$SPL_VAR_APP_DIR/062-gcp-workspace-vms/<env>.workspace-vms.json`, runs `make do-tf-plan`/`do-provision` for `062-gcp-workspace-vms` under a destroy-only plan gate (`_spl_pwc_plan_gate`, `:81`) requiring `OWNER_GO`. | Destroys only the `062` VM, its SA, and its IAM bindings; depends on `private_vm` plan. Its plan gate and `OWNER_GO` pattern are reused here. |
| `do_spl_tenant_host_deprovision` (`csi-spl-orc/src/bash/run/spl-tenant-host-deprovision.func.sh:26`) | Implemented (host + 052 bucket) | Removes `<WS>` from `env.dns.mapped_tenants` and `steps.052-gcs-workspace-docs.workspaces`, renders cnf, runs `make do-tf-plan`/`do-provision` with a strict destroy allow-list (`spl_th_destroy_allow`, `:65`) for `052` bucket + IAM, `019` custom domain, and `025` `A` + `TXT` records, then sets `tenant_hosts.status = 'removed'`. | Refuses while `tenants` still exists (`:52`); fails on `052` bucket destroy while any live or noncurrent object version remains (`force_destroy = false`, `052-gcs-workspace-docs/03-workspace-docs-buckets.tf:28`); leaves the `tenant_hosts` row (`status = 'removed'`); leaves the cnf edit uncommitted. |
| `do_spl_desk_down` (`csi-spl-orc/src/bash/run/spl-desk-down.func.sh:54`) | Implemented (sidecar stop) | Stops a tenant's `spool hub-run` sidecar (`DESK_ALL=1`). | Keeps pins, local desk state dirs (`<root>/desk/<WS>/<box>`), and retired agent dirs on disk. |
| `channelmove.Catalogue` (`csi-spl-api/src/go/spool-hub-api/internal/channelmove/catalogue.go:66`) | Implemented (reference gate) | Classifies every `tenant_id` table in code; its test fails CI whenever a new migration adds an unclassified `tenant_id` table. | Scoped to channel moves; spec 203 copies this exact catalogue-gate pattern for workspace deletion (row B2). |

---

## 2. Complete Inventory of Everything a Workspace Owns

Every table, column, FK, RLS policy, trigger, GCS bucket, Terraform step, cache, and retention setting below was measured on `origin/master` `412daa987c`.

### 2.1 PostgreSQL — All 175 `public` `tenant_id` Tables (Delete Order, FKs, RLS, Triggers)

Applying all 342 migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/` to PostgreSQL 16 yields **220 `public` tables**: **175** carry `tenant_id` (every one has `ENABLE` + `FORCE ROW LEVEL SECURITY`, verified against `pg_class` and enforced by `TestRLSCoversEveryTenantTable`, `internal/store/rls_test.go:117`) and **45** do not. Zero views or materialized views exist in `public`.

The foreign-key graph across the 175 `tenant_id` tables is a **5-tier acyclic DAG** (0 cross-table cycles):

- **Tier 0 (144 leaf tables)** -> referenced by no other `tenant_id` table.
- **Tier 1 (25 parent tables)** -> referenced only by Tier 0 tables.
- **Tier 2 (4 parent tables)** -> `boxes`, `channels`, `rbac_roles`, `workspace_doc`.
- **Tier 3 (1 parent table)** -> `workspace_doc_namespace`.
- **Tier 4 (1 root table)** -> `tenants`.

#### Critical Schema Findings (Why Naive SQL Fails or Lies)

1. **162 of 175 tables cascade from `tenants`; 13 do NOT.** A bare `DELETE FROM tenants` leaves 13 `tenant_id` tables behind: `demo_post_audit`, `file_stream_glob_audit`, `lane_console`, `operator_audit`, `payment_checkouts`, `pins_history`, `private_workspace_invoices`, `repo_doc_author_notices`, `repo_doc_authors`, `repo_doc_edits`, `tenant_hosts`, `workspace_cancellations`, and `workspace_doc_gone`.
2. **Pre-`tenants` FK blocker (`NO ACTION`).** `public_export_workspace (workspace_id)` references `tenants(tenant_id)` with `ON DELETE NO ACTION` (`0239_public_export_workspaces.sql`). If `<WS>` is listed there, `DELETE FROM tenants` aborts with `23503 foreign_key_violation` unless `public_export_workspace` is deleted first.
3. **9 `append_only` triggers block direct `DELETE` (8 cascading + 1 non-FK):**
   - **8 cascading tables** permit `DELETE` *only* during FK cascade (`pg_trigger_depth() > 1`) and **refuse** a top-level `DELETE FROM <table>`: `hours_changes` (`hours_changes_append_only`), `marketing_metric_definitions` & `marketing_metric_samples` (`marketing_metrics_append_only`), `marketing_post_events` (`marketing_post_events_append_only`), `sql_query_audit` (`sql_query_audit_append_only`), `usage_events` (`usage_events_append_only`), `workspace_vendor_key_audit` (`workspace_vendor_key_audit_append_only`), and `workspace_vendor_login_audit` (`workspace_vendor_login_audit_append_only`).
   - **1 non-FK table:** `demo_post_audit` (`demo_post_audit_append_only`) has **NO FK to `tenants`** and permits `DELETE` only when `app.demo_audit_purge = 'on'` (or `app.channel_move = 'on'`). Row B1 adds `app.workspace_delete = 'on'` (with `app.rls_scope = 'operator'`) to this trigger so workspace deletion does not overload the demo-audit purge flag.
4. **Default-namespace delete guard:** `workspace_doc_namespace_default_fixed` (`0349_workspace_doc_namespace.sql`) refuses a direct `DELETE` of the default namespace when `pg_trigger_depth() <= 1`; it succeeds cleanly when triggered by `DELETE FROM tenants` cascade (verified by `workspace_doc_namespace_mig_test.go:404`).
5. **Re-insertion trigger hazard (`workspace_doc_gone_mark`):** `BEFORE DELETE ON workspace_doc` inserts `(OLD.tenant_id, OLD.id)` into `workspace_doc_gone` (which has no FK to `tenants`). Therefore `DELETE FROM workspace_doc_gone WHERE tenant_id = $1` **MUST run AFTER `DELETE FROM tenants`** inside the same transaction; deleting it before `tenants` leaves newly inserted tombstones behind.
6. **Host-release trigger (`tenants_release_host`):** `AFTER DELETE ON tenants` updates `tenant_hosts SET status = 'removing'`. `do_spl_tenant_host_deprovision` later marks it `'removed'`, after which Phase 6 deletes the `tenant_hosts` row so the final re-count is `0`.
7. **Self-referential FKs (6 tables):** `calendar_events(recurring_event_id)` (`CASCADE`), `cost_lines(superseded_by)` (`NO ACTION DEFERRABLE`), `issues(parent_number)` (`NO ACTION`), `workspace_doc_namespace(parent_id)` (`NO ACTION`), `workspace_doc_node(parent_id)` (`NO ACTION`), and **`workspace_doc_item(parent_id)` (`ON DELETE RESTRICT`, `0157_workspace_docs.sql:66`)**. Single-statement cascade from `workspace_doc` deletes all items of a doc in one statement; row B3 MUST explicitly test a 3-level `workspace_doc_item` tree (root -> child -> grandchild) under `DELETE FROM tenants` and, if multi-row ordering triggers `RESTRICT`, pre-delete `workspace_doc_item` bottom-up or change `workspace_doc_item_parent_fk` to `NO ACTION` (same invariant checked at statement end).
8. **Deferred constraint triggers behave safely inside one transaction:** `tenant_change_bump_kind` (`0196:57`), `topic_head_apply_marks` (`0144:395`), `message_period_counts_sub` (`0023`), `issue_discussions_check` (`0194:77`), `workspace_doc_item_tree` (`0157`), and `workspace_doc_node_ns` (`0165`) all short-circuit as no-ops when `tenants` / `issues` / `workspace_doc` / `workspace_doc_node` no longer exist at `COMMIT`.
9. **11 tables are blind to `app.rls_scope = 'operator'` on `SELECT count(*)` (and direct `DELETE`):**
   - `workspace_vendor_keys`: has `tenant_scope` ONLY (`0174`), no `operator_scope` policy at all.
   - `netvisor_settings`, `netvisor_snapshots`, `netvisor_forecast_items`, `netvisor_card_cost_lines`: `AS RESTRICTIVE` policies (`0255`, `0260`) require `owner_human_id = app.human_id`, no `operator_scope`.
   - `tax_snapshots`, `tax_documents`: `AS RESTRICTIVE` policies (`0326`) require `app.rls_scope = 'tax_ingest'`, no `operator_scope`.
   - `workspace_doc`, `workspace_doc_item`, `workspace_doc_media`, `workspace_doc_rev_log`: `AS RESTRICTIVE` policy `human_lock` (`0256`, `0306`) hides rows where `restricted_to_human IS NOT NULL` even under `app.rls_scope = 'operator'`.
   - **Consequence**: PostgreSQL RI `ON DELETE CASCADE` from `DELETE FROM tenants` runs as table owner internally and **does** delete rows in all 11 tables — **but** a plain operator `SELECT count(*)` for DRY-RUN or RE-COUNT silently returns `0` on them even when rows exist! Section 2.3 solves this with `spool_workspace_counter`.

#### Complete 175-Table Inventory in Topological Delete Order (Leaves -> Root -> Post-`tenants`)

Legend — **Path**: `C` = deleted by `DELETE FROM tenants` (`ON DELETE CASCADE`, `pg_trigger_depth() > 1`); `P` = explicit `DELETE` **after** `DELETE FROM tenants` (no FK); `G` = non-FK governance/billing table (policy per Q2; deleted or retained explicitly); `R` = root `tenants`. **RLS**: `std` = standard `tenant_scope` + `operator_scope`; `R-scope` = `RESTRICTIVE` `channel_scope`/`member_scope`/`agent_no_delete` (passes when scope GUCs are unset); `BLIND` = hidden from `operator_scope` (requires `spool_workspace_counter` to count).

##### Phase B (162 tables: deleted atomically via `DELETE FROM tenants`, listed leaf-to-root)

**Tier 0 — 131 cascading leaf tables** (ordered alphabetically; delete before Tiers 1–4 if ever deleting table-by-table):

| # | Table | Path | RLS | Delete / Trigger Notes |
|---:|---|---|---|---|
| 1 | `agent_id_aliases` | C | std | FK `tenants` |
| 2 | `agent_join_tokens` | C | std | FK `tenants`; revoked in Phase 2 |
| 3 | `agent_lifecycle_config` | C | std | FK `tenants` |
| 4 | `agent_lifecycle_events` | C | std | FK `tenants` |
| 5 | `agent_model_reading` | C | std | FK `tenants` |
| 6 | `agent_seats` | C | std | FK `boxes` |
| 7 | `agent_sender_allow` | C | std | FKs `agent_sender_lists`, `tenant_memberships` |
| 8 | `box_beats` | C | std | FK `tenants` |
| 9 | `box_facts` | C | std | FK `tenants` |
| 10 | `box_lock_audit` | C | std | FK `tenants` |
| 11 | `box_locks` | C | std | FK `tenants` |
| 12 | `box_operators` | C | std | FK `tenant_memberships`; `change_stamp` deferred |
| 13 | `box_snapshots` | C | std | FK `tenants` |
| 14 | `box_stats` | C | std | FK `tenants` |
| 15 | `calendar_guests` | C | std | FK `calendar_events` |
| 16 | `calendar_tags` | C | std | FK `tenants` |
| 17 | `channel_box_pins` | C | std | FKs `channels`, `pins` |
| 18 | `channel_humans` | C | R-scope | FK `channels`; `channel_scope`; `change_stamp` |
| 19 | `channel_invites` | C | std | FKs `channels`, `tenant_invites` |
| 20 | `channel_loop_state` | C | std | FK `channel_loops`; `change_stamp` |
| 21 | `channel_move_steps` | C | std | FK `channel_move_journal` |
| 22 | `channel_subscriptions` | C | R-scope | FK `channels`; `channel_scope`; `change_stamp` |
| 23 | `commit_human_time` | C | std | FK `release_notes` |
| 24 | `contacts_sync` | C | std | FKs `gcal_connections`, `tenant_memberships`, `tenants` |
| 25 | `cost_lines` | C | std | FK `tenants`; self-FK `superseded_by` (`NO ACTION DEFERRABLE`) |
| 26 | `dedicated_agents` | C | R-scope | FK `tenants`; `agent_no_delete` (ok when `app.agent_id` unset) |
| 27 | `deliveries` | C | R-scope | FK `messages`; `agent_scope`; `change_stamp` |
| 28 | `delivery_live_acks` | C | std | FK `messages` |
| 29 | `demo_bans` | C | std | FK `tenants` |
| 30 | `dm_agents` | C | std | FK `tenants` |
| 31 | `embed_visitors` | C | R-scope | FKs `channels`, `embed_customers`; `channel_scope` |
| 32 | `estate_deploys` | C | std | FK `tenants` |
| 33 | `fallback_deliveries` | C | std | FK `messages` |
| 34 | `file_stream_folders` | C | std | FK `boxes` |
| 35 | `file_stream_globs` | C | std | FK `boxes` |
| 36 | `file_stream_lines` | C | std | FK `file_streams` |
| 37 | `fleet_asks` | C | std | FK `tenants`, `activity_categories` (`NO ACTION`, ref only) |
| 38 | `fleet_lanes` | C | std | FK `tenants` |
| 39 | `fleet_leases` | C | std | FK `tenants` |
| 40 | `flow_events` | C | std | FKs `messages`, `tenants` |
| 41 | `flow_watches` | C | std | FK `tenants` |
| 42 | `gcal_event_map` | C | std | FKs `calendar_events`, `gcal_connections` |
| 43 | `hours_adjustments` | C | std | FK `tenants` |
| 44 | `hours_changes` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 45 | `hours_crew_members` | C | std | FKs `hours_crews`, `tenants` |
| 46 | `hours_days` | C | std | FK `tenants` |
| 47 | `hours_entry_spans` | C | R-scope | FKs `hours_entries`, `tenants`; `member_scope` |
| 48 | `hours_holidays` | C | std | FK `tenants` |
| 49 | `hours_member_pins` | C | std | FK `tenants` |
| 50 | `hours_minutes` | C | R-scope | FK `tenants`; `member_scope` |
| 51 | `hours_ops` | C | std | FK `tenants` |
| 52 | `hours_periods` | C | std | FK `tenants` |
| 53 | `hours_plan` | C | std | FKs `hours_jobs`, `tenants` |
| 54 | `hours_standard_days` | C | std | FK `tenants` |
| 55 | `hours_terminals` | C | std | FK `tenants` |
| 56 | `human_status` | C | std | FK `tenant_memberships` |
| 57 | `income_invoices` | C | std | FK `tenants` |
| 58 | `issue_counters` | C | std | FK `tenants` |
| 59 | `issue_discussion_closes` | C | std | FKs `issues`, `tenants` |
| 60 | `issue_discussions` | C | std | FKs `issues`, `tenants`; deferred `keep_one` (ok with `issues`) |
| 61 | `issue_events` | C | std | FKs `issues`, `tenants` |
| 62 | `issue_opens` | C | std | FKs `issues`, `tenants` |
| 63 | `marketing_channel_tokens` | C | std | FKs `marketing_channels`, `tenants` (KMS-sealed OAuth) |
| 64 | `marketing_drafts` | C | std | FK `tenants` |
| 65 | `marketing_metric_definitions` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 66 | `marketing_metric_samples` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 67 | `marketing_post_events` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 68 | `marketing_posts` | C | std | FKs `marketing_channels`, `tenants` |
| 69 | `member_activity` | C | std | FK `tenants` |
| 70 | `member_clones` | C | std | FK `tenants`; `change_stamp` |
| 71 | `member_hourly_prices` | C | R-scope | FK `tenants`; `member_scope` |
| 72 | `message_answers` | C | R-scope | FK `messages`; `channel_scope` |
| 73 | `message_kind_changes` | C | R-scope | FK `messages`; `channel_scope`; `change_stamp` |
| 74 | `message_labels` | C | R-scope | FKs `issue_labels`, `messages`; `channel_scope`; `change_stamp` |
| 75 | `message_moderation` | C | R-scope | FK `messages`; `channel_scope`; `change_stamp` |
| 76 | `message_period_counts` | C | std | FK `tenants` |
| 77 | `message_reactions` | C | R-scope | FK `messages`; `channel_scope`; `change_stamp` |
| 78 | `message_revisions` | C | R-scope | FK `messages`; `channel_scope`; `change_stamp` |
| 79 | `netvisor_card_cost_lines` | C | **BLIND** | FK `netvisor_snapshots`; `RESTRICTIVE owner_delete` |
| 80 | `netvisor_forecast_items` | C | **BLIND** | FK `netvisor_snapshots`; `RESTRICTIVE owner_delete` |
| 81 | `netvisor_settings` | C | **BLIND** | FK `tenants`; `RESTRICTIVE owner_delete` |
| 82 | `od_pool` | C | std | FK `tenants` |
| 83 | `price_plan_lines` | C | std | FK `price_plans` |
| 84 | `quota_counts` | C | std | FK `tenants` |
| 85 | `read_marks` | C | std | FK `tenants`; `change_stamp` |
| 86 | `roster` | C | std | FK `boxes` |
| 87 | `scheduled_task_runs` | C | std | FK `tenants` |
| 88 | `scheduled_tasks` | C | std | FK `tenants` (`tenant_id` nullable; instance rows untouched) |
| 89 | `shared_memory_lessons` | C | std | FK `tenants` |
| 90 | `spec_sync_map` | C | std | FK `tenants`; `SET NULL` on `issues`, `workspace_doc` |
| 91 | `sql_query_audit` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 92 | `tax_documents` | C | **BLIND** | FK `tax_snapshots`; `RESTRICTIVE tax_delete` |
| 93 | `tenant_agent_caps` | C | std | FK `tenants` |
| 94 | `tenant_agent_model` | C | std | FK `tenants` |
| 95 | `tenant_agent_split_kind` | C | std | FK `tenants`; deferred `rules` trigger (`n=0` continues) |
| 96 | `tenant_change_stamps` | C | std | FK `tenants` |
| 97 | `tenant_invite_roles` | C | std | FKs `tenant_invites` (`CASCADE`), `rbac_roles` (`NO ACTION`) |
| 98 | `tenant_member_roles` | C | std | FKs `tenant_memberships` (`CASCADE`), `rbac_roles` (`NO ACTION`); `change_stamp` |
| 99 | `tenant_review_policy` | C | std | FK `tenants` |
| 100 | `tenant_role_grants` | C | std | FKs `rbac_roles`, `tenants` |
| 101 | `tenant_seat_periods` | C | std | FK `tenants` |
| 102 | `token_budgets` | C | std | FK `tenants` |
| 103 | `topic_free_requests` | C | std | FK `tenants` |
| 104 | `topic_head_parts` | C | R-scope | FK `topic_heads`; `channel_scope` |
| 105 | `topic_head_tenants` | C | std | FK `tenants` |
| 106 | `topic_labels` | C | std | FK `issue_labels`; `change_stamp` |
| 107 | `topic_loops` | C | std | FK `tenants`; `change_stamp` |
| 108 | `topic_pause_issues` | C | std | FKs `issues`, `tenants` |
| 109 | `topic_pauses` | C | std | FK `tenants`; `change_stamp` |
| 110 | `topic_priorities` | C | std | FK `tenants`; `change_stamp` |
| 111 | `topic_tag_links` | C | std | FKs `tenants`, `topic_tags`; `change_stamp` |
| 112 | `topic_tag_stamps` | C | std | FK `tenants` |
| 113 | `usage_events` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 114 | `workspace_doc_acl` | C | std | FKs `tenants`, `workspace_doc_node` |
| 115 | `workspace_doc_item` | C | **BLIND** | FK `workspace_doc`; **self-FK `ON DELETE RESTRICT`**; `RESTRICTIVE human_lock`; deferred `item_tree` |
| 116 | `workspace_doc_media` | C | **BLIND** | FK `workspace_doc`; `RESTRICTIVE human_lock` |
| 117 | `workspace_doc_namespace_alias` | C | std | FKs `tenants`, `workspace_doc_namespace` |
| 118 | `workspace_doc_rev_log` | C | **BLIND** | FK `workspace_doc`; `RESTRICTIVE human_lock` |
| 119 | `workspace_events` | C | std | FK `tenants` |
| 120 | `workspace_kind_pauses` | C | std | FK `tenants` |
| 121 | `workspace_orders` | C | std | FK `tenants` |
| 122 | `workspace_repos` | C | std | FKs `software_projects`, `tenants` |
| 123 | `workspace_use_minutes` | C | std | FK `tenants` |
| 124 | `workspace_vendor_key_audit` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 125 | `workspace_vendor_key_boxes` | C | std | FK `tenants` |
| 126 | `workspace_vendor_key_settings` | C | std | FK `tenants` |
| 127 | `workspace_vendor_keys` | C | **BLIND** | FK `tenants`; **`tenant_scope` ONLY (no `operator_scope`)** |
| 128 | `workspace_vendor_login_audit` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 129 | `workspace_vendor_login_labels` | C | std | FK `tenants` |
| 130 | `workspace_vendor_login_pending` | C | std | FK `tenants` |
| 131 | `wui_perf_samples` | C | std | FK `tenants` |

**Tier 1 — 25 cascading parent tables** (deleted after Tier 0):

| # | Table | Path | RLS | Delete / Trigger Notes |
|---:|---|---|---|---|
| 132 | `agent_sender_lists` | C | std | FK `tenants` |
| 133 | `calendar_events` | C | std | FK `tenants`; self-FK `CASCADE`; `search_tsv` GIN |
| 134 | `channel_loops` | C | std | FK `channels`; `change_stamp` |
| 135 | `channel_move_journal` | C | std | FK `tenants` |
| 136 | `embed_customers` | C | std | FK `tenants` |
| 137 | `file_streams` | C | std | FK `boxes` |
| 138 | `gcal_connections` | C | std | FK `tenants` (KMS-sealed OAuth) |
| 139 | `hours_crews` | C | std | FK `tenants` |
| 140 | `hours_entries` | C | R-scope | FK `tenants`; `member_scope` |
| 141 | `hours_jobs` | C | std | FK `tenants` |
| 142 | `issue_labels` | C | std | FK `tenants` |
| 143 | `issues` | C | std | FK `tenants`; self-FK `NO ACTION`; `change_stamp` |
| 144 | `marketing_channels` | C | std | FK `tenants` |
| 145 | `messages` | C | R-scope | FK `tenants`; `channel_scope`; `search_tsv` GIN; `topic_head_apply` + `message_period_counts_sub` + `issue_discussions_msg_del` |
| 146 | `netvisor_snapshots` | C | **BLIND** | FK `tenants`; `RESTRICTIVE owner_delete` |
| 147 | `pins` | C | std | FK `tenants`; revoked in Phase 2 |
| 148 | `price_plans` | C | std | FK `tenants` |
| 149 | `release_notes` | C | std | FK `tenants` |
| 150 | `software_projects` | C | std | FK `tenants` |
| 151 | `tax_snapshots` | C | **BLIND** | FK `tenants`; `RESTRICTIVE tax_delete` |
| 152 | `tenant_invites` | C | std | FKs `tenants` (`CASCADE`), `rbac_roles` (`NO ACTION`), `humans` (`SET NULL`) |
| 153 | `tenant_memberships` | C | std | FKs `tenants` (`CASCADE`), `rbac_roles` (`NO ACTION`); `change_stamp` |
| 154 | `topic_heads` | C | std | FK `tenants` |
| 155 | `topic_tags` | C | std | FK `tenants`; `change_stamp` |
| 156 | `workspace_doc_node` | C | std | FKs `tenants`, `workspace_doc`, `workspace_doc_namespace` (`NO ACTION`), self (`NO ACTION`); deferred `node_ns` |

**Tiers 2, 3, 4 — 6 parent/root tables** (deleted after Tier 1):

| # | Tier | Table | Path | RLS | Delete / Trigger Notes |
|---:|---:|---|---|---|---|
| 157 | 2 | `boxes` | C | std | FK `tenants` |
| 158 | 2 | `channels` | C | R-scope | FK `tenants`; `channel_scope`; `change_stamp` |
| 159 | 2 | `rbac_roles` | C | std | FK `tenants` (`tenant_id` nullable; system roles `NULL` untouched; cascades `rbac_role_permissions`); `change_stamp` |
| 160 | 2 | `workspace_doc` | C | **BLIND** | FKs `tenants`, `workspace_doc_namespace` (`NO ACTION`); `RESTRICTIVE human_lock`; **`BEFORE DELETE` inserts into `workspace_doc_gone`**; `search_tsv` GIN |
| 161 | 3 | `workspace_doc_namespace` | C | std | FK `tenants`; self-FK `NO ACTION`; **`default_fixed` refuses direct DELETE (`pg_trigger_depth() <= 1`)** |
| 162 | 4 | `tenants` | **R** | std | Root row; **`AFTER DELETE` sets `tenant_hosts.status = 'removing'`** |

##### Phase C (13 non-cascading `tenant_id` tables — explicit `DELETE` AFTER `DELETE FROM tenants`)

| # | Table | Path | RLS | Why no FK & exact handling |
|---:|---|---|---|---|
| 163 | `workspace_doc_gone` | P | std | **MUST run AFTER `DELETE FROM tenants`**: `workspace_doc_gone_mark` inserts one row per deleted doc during Phase B. |
| 164 | `demo_post_audit` | P | std | Append-only trigger; deleted under `SET LOCAL app.workspace_delete = 'on'` (row B1) + `app.rls_scope = 'operator'`. |
| 165 | `file_stream_glob_audit` | P | std | Explicit `DELETE FROM file_stream_glob_audit WHERE tenant_id = $1`. |
| 166 | `lane_console` | P | std | Explicit `DELETE FROM lane_console WHERE tenant_id = $1`. |
| 167 | `pins_history` | P | std | Explicit `DELETE FROM pins_history WHERE tenant_id = $1`. |
| 168 | `repo_doc_author_notices` | P | std | Explicit `DELETE FROM repo_doc_author_notices WHERE tenant_id = $1`. |
| 169 | `repo_doc_authors` | P | std | Explicit `DELETE FROM repo_doc_authors WHERE tenant_id = $1`. |
| 170 | `repo_doc_edits` | P | std | Read `overlay_key` values BEFORE delete (to purge `051-gcs-docs/.edits/*` in Phase 4), then explicit `DELETE`. |
| 171 | `tenant_hosts` | P | std | Phase B trigger marks `removing`; Phase 6 (`do_spl_tenant_host_deprovision`) marks `removed`; Phase 6 final step deletes the row so re-count = `0`. |
| 172 | `operator_audit` | G | std | Operator action audit ledger (no FK, `rdb 0115`). Delete historical rows for `<WS>` OR retain only the final `delete_workspace` counts-only entry (see §3.5 & Q2). |
| 173 | `payment_checkouts` | G | std | Stripe checkout ledger (no FK). Policy per **Q2** (keep paid/completed bookkeeping rows vs. delete unconditionally). |
| 174 | `private_workspace_invoices` | G | std | Detached in `rdb 0322` (owner msg `f872a556`) so paid invoices outlive purge for statutory bookkeeping. Policy per **Q2**. |
| 175 | `workspace_cancellations` | G | std | Cancellation tombstone (`rdb 0319`/`0322`) that retires `<WS>` against re-creation if invoices stay. Policy per **Q2**. |

*(Count check: `131 + 25 + 6 + 13 = 175` `tenant_id` tables — 100% of `public` tables carrying `tenant_id` on `412daa987c`.)*

### 2.2 PostgreSQL — Non-`tenant_id` Tables Holding Workspace References

Out of the 45 `public` tables without a `tenant_id` column, plus the 8 tables in the `personal` schema (`rdb 0168`, `0225`, `0226`, `0265`, `0288`, `0292`), **13 tables** carry workspace references and **2 cross-tenant operator tables** (`fleet_asks`, `fleet_lanes` under `t1`) require pre-flight checks:

| Schema.Table | Workspace column(s) | FK to `tenants` | RLS | Handling in `do_spl_workspace_delete` |
|---|---|---|---|---|
| `public.public_export_workspace` | `workspace_id` | **`NO ACTION` (BLOCKS `DELETE FROM tenants`!)** | `operator_scope` | **Phase A (before `tenants`)**: `DELETE FROM public_export_workspace WHERE workspace_id = $1`. |
| `public.channel_move_redirects` | `src_tenant_id`, `dst_tenant_id` | `CASCADE` (both) | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.cost_allocations` | `workspace_id` | `CASCADE` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.cost_splits` | `workspace_id` | `CASCADE` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.cost_view_rules` | `workspace_id` | `CASCADE` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.fleet_token_burn_events` | `work_tenant` | **None** | `operator_scope` | **Phase A**: `DELETE FROM fleet_token_burn_events WHERE work_tenant = $1`; verified `0`. |
| `public.fleet_token_burn_daily` | `work_tenant` | **None** | `operator_scope` | **Phase A**: `DELETE FROM fleet_token_burn_daily WHERE work_tenant = $1`; verified `0`. |
| `public.human_pending_emails` | `added_in` | **None** | None | **Phase A**: `DELETE FROM human_pending_emails WHERE added_in = $1`; verified `0`. |
| `public.fleet_asks` & `public.fleet_lanes` (under operator tenant `t1`) | `topic`, `discussion`, `summary` | None (owned by `t1`) | `operator_scope` | **Phase 2 pre-flight**: check for any live/queued ask or lane under `t1` targeting `<WS>` topics; refuse if an active lane is running for `<WS>` until drained/cancelled. |
| `personal.hours_receipts` | `workspace_id` | **None** | `person_scope` ONLY | Member's personal receipt copy (`rdb 0168`, invisible to operator). Policy per **Q4**. |
| `personal.receipt_due` | `workspace_id` | **None** | `person_scope` ONLY | Scheduled receipt deletion queue (`rdb 0168`). Policy per **Q4**. |
| `personal.note_links` | `workspace_id` | **None** | `person_scope` ONLY | Links from a person's private note to a workspace item (`rdb 0225`). Policy per **Q4**. |
| `personal.notes` | `ask_workspace_id` | **None** | `person_scope` ONLY | Provenance of an agent-created personal note (`rdb 0288`). Policy per **Q4**. |
| `personal.profile` | `primary_workspace_id` | **None** | `person_scope` ONLY | User's default landing workspace (`rdb 0292`). Policy per **Q4** (`SET NULL` if equal to `<WS>`). |

**Hub-wide person tables (`humans`, `human_identities`, `human_keys`, `human_links`, `human_events`, `password_credentials`, `email_verification_tokens`, `password_reset_tokens`, `session_revocations`, `hub_use_minutes`):** a person belongs to the hub and may belong to multiple workspaces. Deleting a workspace deletes `tenant_memberships` for `<WS>` (Phase B) and revokes active WUI sessions scoped to `<WS>`, while keeping `humans` intact by default — whether single-workspace orphan accounts are also removed is **Q4**.

### 2.3 Solving Operator-Blind RLS on Counts (`spool_workspace_counter`)

Because 11 `tenant_id` tables (`workspace_vendor_keys`, 4 `netvisor_*` tables, 2 `tax_*` tables, and `restricted_to_human` rows in 4 `workspace_doc*` tables) return `0` under `app.rls_scope = 'operator'`, neither DRY-RUN nor RE-COUNT can trust raw `SELECT count(*)` in operator scope.

Following the proven **S1r** pattern of `spool_search_reader` (spec 100) and `spool_doc_asset_reader` (`rdb 0307`):

- Row B1 creates a `NOLOGIN` role `spool_workspace_counter` with `SELECT` privilege on every `tenant_id` table (and the 8 indirect `public` tables) plus `CREATE POLICY workspace_counter_read ON <table> FOR SELECT TO spool_workspace_counter USING (true)` on the 11 operator-blind/human-locked tables.
- Row B1 defines one `SECURITY DEFINER` function owned by `spool_workspace_counter`:
  ```sql
  spool_workspace_table_counts(p_tenant text)
  RETURNS TABLE (schema_name text, table_name text, row_count bigint)
  ```
- **Security invariant:** The function executes ONLY `SELECT count(*)` per table filtered by `p_tenant` and returns `(schema_name, table_name, row_count)` — **zero row content, zero secrets, zero PII**. Executable only by the runtime/operator role; `REVOKE ALL FROM PUBLIC`. Dynamic catalog discovery (`pg_class` + `pg_attribute`) iterates every `public` table with `tenant_id` plus the registered indirect tables, so even a future migration table is automatically counted.

### 2.4 File Blobs and GCS Buckets (All 8 Terraform GCS Buckets Audited)

Every `google_storage_bucket` in `csi-spl-iac/src/terraform/` (`git grep -n 'google_storage_bucket\b' -- csi-spl-iac/src/terraform/`):

| Terraform Step | Bucket Purpose | Key Layout for `<WS>` | Versioning / Soft Delete | Handling in `do_spl_workspace_delete` |
|---|---|---|---|---|
| `050-gcs-files` | Shared hub attachments, uploads, tenant avatar copies (`internal/blob/blob.go:33,51`) | `t/<WS>/files/<sha256>` and `tmp/<WS>/<nonce>` | Versioning OFF; soft delete `7 d` (`604800s`) | **Phase 4**: list + count (DRY-RUN), delete every object under both prefixes, re-list = `0`. Hub-wide `avatars/<sha256>` is per-human and NOT touched. |
| `052-gcs-workspace-docs` | Dedicated per-workspace docs & Qto media bucket (`<bucket_prefix><WS>`) | Markdown docs, `tree.json`, `.history/`, `qto-assets/`, `qto-media/`, `.doctree/`, `backup/<yyyy-mm-dd>/` | **Versioning ON**; `force_destroy = false`; soft delete `7 d` | **Phase 4**: list + count live AND noncurrent generations (`gcloud storage ls -a`), delete ALL versions (`gcloud storage rm --recursive --all-versions`), re-count = `0`. **Phase 6**: Terraform destroys the empty bucket + IAM member (no soft-deleted objects survive bucket destruction). |
| `051-gcs-docs` | Shared repo docs + edit overlays (`04-hub-reader.tf:22`) | `.edits/<path>/<edit_id>.md` (only for `<WS>` rows in `repo_doc_edits`) | Versioning OFF; soft delete `7 d` | **Phase 4**: read `overlay_key` from `repo_doc_edits WHERE tenant_id = <WS>` before Phase 5, delete those exact keys, verify absent. Published repo docs untouched. |
| `053-gcs-public-dataset` | Public clean-dataset exports (spec 091) | None unless `<WS>` was in `public_export_workspace` | Versioning OFF; soft delete `7 d` | **Phase 1 check**: if `<WS>` is in `public_export_workspace`, warn/count any matching export prefix in `053` before removing the row in Phase A. |
| `054-gcs-blog-media` | Shared blog images (spec 111) | None (not tenant-keyed) | Versioning OFF; soft delete `7 d` | Untouched. |
| `045-gcs-db-backups` | Daily `gcloud sql export sql` dumps | Whole-DB SQL dumps | Versioning OFF; `backup_max_age_days = 30`; soft delete `7 d` | Backup retention — §2.12 and **Q1**. |
| `046-gcs-offsite-backups` | Off-project copy in `csi-spl-bkp` (`do_spl_backup_offsite`) | `<env>/db/<dump>.sql.gz` AND `<env>/files/t/<WS>/files/*` | **Versioning ON**; `retention_days = 30` (blocks early delete!); `max_age_days = 90`; `noncurrent_max_age_days = 30`; soft delete `30 d` | Env SA has `objectCreator` + `legacyBucketReader` ONLY (cannot delete). Backup retention — §2.12 and **Q1**. |
| `056-gcs-box-state` | Nightly fleet box `tar.zst` state backups | Whole-box archive (may include shared-box `$SPOOL_ROOT` files) | Versioning OFF; `retention_days = 30`; soft delete `7 d` | Backup retention — §2.12 and **Q1**. |

### 2.5 Docs / Qto (Specs 113, 114, 190)

- **Database (10 tables):** `workspace_doc`, `workspace_doc_item`, `workspace_doc_node`, `workspace_doc_acl`, `workspace_doc_rev_log`, `workspace_doc_media`, `workspace_doc_namespace`, `workspace_doc_namespace_alias`, `workspace_doc_gone` (re-populated by trigger during Phase B -> deleted in Phase C), and `spec_sync_map`.
- **Object storage:** the workspace's `052-gcs-workspace-docs` bucket (`qto-assets/`, `qto-media/`, `.doctree/`, `backup/`, markdown, `.history/`, all versions) plus any legacy `t/<WS>/files/` images in `050-gcs-files`.
- **Export map:** `csi-spl-doc/doc/md/qto-docs.tsv` holds `system` repo docs only (verified); non-`system` workspaces have no rows there.

### 2.6 Keys and Secrets (Specs 127, 159, 192, 194)

- **Workspace vendor API keys (`workspace_vendor_keys`, spec 127):** KMS-envelope ciphertext stored in Postgres (single shared env KMS key `057-gcp-kms-vendor-keys`, no per-workspace KMS key). Erased in Phase B cascade along with `workspace_vendor_key_boxes`, `workspace_vendor_key_settings`, and `workspace_vendor_key_audit`. Never logged or printed.
- **Vendor CLI logins (spec 159 / 192):** Hub tables `workspace_vendor_login_audit`, `workspace_vendor_login_labels`, `workspace_vendor_login_pending` erased in Phase B; per-workspace CLI login homes on dedicated boxes/VMs destroyed with the box/VM in Phases 2–3.
- **Third-party OAuth & API secrets in Postgres:** `marketing_channel_tokens` (KMS key `055-gcp-kms-marketing`), `gcal_connections` (Google Calendar/People OAuth), `netvisor_settings` (Netvisor credentials) — all KMS-sealed in Postgres and erased in Phase B.
- **GCP Secret Manager:** Audited `csi-spl-iac/src/terraform/` (`git grep -n 'google_secret_manager_secret\b'`) -> **zero per-workspace secrets exist**. Every Secret Manager slot is env-wide (hub DB DSNs, OAuth client secrets, GitHub App key, vendor-key pepper).
- **Dedicated Drive SA (spec 194, `072-gcp-drive-sa`, Planned):** If a workspace has a dedicated `072` Drive service account provisioned, destroy it via `tf-runner` (`make do-provision`) and remove the box-local SA key file (never name or log its path).
- **Operator tenant root key:** The one-time Ed25519 root private key minted at `do_spl_tenant_create` is not stored by the hub (only `tenants.root_pubkey` is in Postgres). Any operator-side copy in the local tenant root-key store is removed after Phase 8 confirms `0` (without logging any credential path).

### 2.7 Hosts, DNS, Firebase Hosting, and Load Balancer (Specs 024, 105)

Measured on `412daa987c`: spec 105's wildcard Application Load Balancer is **not built** (`031` is `031-cloud-run-pdf`). Every mapped workspace host `<WS>.<fqdn>` uses:

1. **`csi-spl-cnf/csi-spl/<env>.env.yaml`**: `<WS>` (or its hidden placeholder `ws-hidden-NN` resolved via the private overlay, `SPL-1874`) in `env.dns.mapped_tenants` AND `env.steps.052-gcs-workspace-docs.workspaces`.
2. **`019-firebase-static-site`**: `google_firebase_hosting_custom_domain.additional["<WS>.<fqdn>"]` (and its Firebase-managed TLS SAN entry).
3. **`025-gcp-dns-zone`**: `google_dns_record_set.cloud_run_mapping["<WS>/A"]` (`199.36.158.100`) and `["<WS>/TXT"]` (`hosting-site=<site>`).
4. **`021-firebase-hosted-sites`**: Separate static websites (if `<WS>` owns one). Note: `google_firebase_hosting_site.site` carries `lifecycle { prevent_destroy = true }` (`021-firebase-hosted-sites/03-firebase-sites.tf:22`) because Firebase permanently burns a deleted site ID; custom domain + DNS records are removed, while site removal requires an explicit override if ever needed.
5. **Database**: `tenant_hosts` row (`rdb 0015`).

**Teardown (Decision D3):** Phase 6 invokes `do_spl_tenant_host_deprovision` (strict `spl_th_destroy_allow` Terraform plan gate covering ONLY `052` bucket + IAM, `019` custom domain, and `025` `A`/`TXT` records), commits/pushes the rendered cnf removal, and deletes the final `tenant_hosts` row. Hidden workspace overlay handling is decided in **Q5**.

### 2.8 Boxes and Agent Seats (Specs 108, 158, 192)

- **Hub state:** `pins`, `pins_history`, `boxes`, `roster`, `agent_seats`, `agent_join_tokens`, `agent_id_aliases`, `agent_lifecycle_*`, `agent_model_reading`, `agent_sender_*`, `dedicated_agents`, `dm_agents`, `channel_box_pins`, `box_beats`, `box_facts`, `box_locks`, `box_lock_audit`, `box_operators`, `box_snapshots`, `box_stats`, `file_stream*`, `lane_console`, `workspace_kind_pauses`. Revoked and sockets closed in Phase 2; rows deleted in Phases 5B–5C.
- **Shared fleet boxes (spec 158):**
  - Stop the tenant's `spool hub-run` sidecar (`ENV=<env> TENANT_ID=<WS> DESK_ALL=1 DRY_RUN=0 ./run -a do_spl_desk_down`) on every fleet box (`fleet_desk_boxes` / `pins` box list).
  - Verify no live tmux lane on any fleet box is running for `<WS>` (`fleet_lanes` under `t1`); drain or stop it before proceeding.
  - Delete `<state_root>/desk/<WS>/` (spool dir, inbox/outbox/archive, cached `$SPOOL_ROOT/files/*`, retired agent dirs, box key) across every root returned by `spl_desk_roots` (`csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh:206`). Because `do_spl_desk_up_tenants` walks `spl_desk_glob "*/$box/spool"` (`spl-desk-up-tenants.func.sh:58`), removing the directory guarantees the reconcile cron never restarts a deleted workspace's sidecar.
- **Dedicated workspace boxes (spec 108, `do_spl_box_workspace_setup`):**
  - Stop all sidecars and agents running as `<prefix><WS>`.
  - Remove `<SPL_WS_BASE>/<WS>` (`spool/`, `state/`), remove `<SPL_WS_BASE>/claim`, and remove the dedicated OS user/group `<prefix><WS>` (new helper `do_spl_box_workspace_teardown`, row B6).

### 2.9 Workspace Own Git Repository (Spec 171, Decision D5)

- **Hub DB:** `workspace_repos`, `software_projects`, `release_notes`, `estate_deploys`, `commit_human_time` (all cascade in Phase B).
- **Box-local checkouts/worktrees:** Read `workspace_repos.repo_slug` before Phase 5; on fleet boxes, check `$SPL_ORG_DIR/<repo_name>` and `$SPL_WT_ROOT/*` for clones/worktrees bound exclusively to that repo and remove them.
- **Remote GitHub repository (Decision D5):**
  - **Hard safety guard (non-bypassable):** Refuse to delete `csitea/csi-spl`, any repository listed in `workspace_repos` of another workspace, or any repository not explicitly recorded in `<WS>`'s `workspace_repos` with `is_primary = true` (or explicit owner confirmation).
  - Exact remote action (hard `DELETE` via GitHub API vs. archive-and-private vs. manual link) is **Q3**.

### 2.10 Private Workspace VMs (Spec 181)

- **Terraform step `062-gcp-workspace-vms` (`03-vm.tf`, `04-sa.tf`):**
  - `google_compute_instance.workspace["<WS>"]` (and its attached boot disk, `workspace=<WS>` label).
  - `google_service_account.workspace["<WS>"]` and its `["<WS>/<role>"]` IAM bindings.
  - Runtime map entry in `$SPL_VAR_APP_DIR/062-gcp-workspace-vms/<env>.workspace-vms.json`.
- **Teardown:** Phase 3 checks the runtime map; if `<WS>` has a VM, it runs `make do-tf-plan` and `make do-provision` in `tf-runner` through the exact destroy-only plan gate `_spl_pwc_plan_gate` (`spl-private-ws-cancel.func.sh:81`) — refusing any create, update, replace, or destroy of another tenant's resources — and removes `<WS>` from the runtime map.

### 2.11 Caches and Search Index (Spec 100)

- **No Redis or Memcached exists** (`git grep -iE '\bredis\b|\bmemcache' -- csi-spl-api csi-spl-iac csi-spl-cnf` -> 0 hits; only Linux `/proc/meminfo` `MemCachedKB` metrics).
- **Hub in-memory caches and live state (`internal/store/hotcache.go:38`, `internal/store/box_locks.go:261`, `internal/hub/server.go:384-420`):**
  - `store.Postgres.hot` (`tenants`, `pins`, `doors`, `defPrios`; `hotCacheTTL = 5s`): cleared immediately by `s.hot.forget()`.
  - `store.Postgres.locks` (5 s TTL): cleared immediately by `s.locks.forget()`.
  - `hub.Server`: `boxes`, `wui`, `sessions`, `tokens` (upload tokens), `locks`, `fileUsage` (`defaultFileUsageTTL = 1m`), `online`, `left`, `hosts`, `statusSwept`, `refreshes`, `relays`, `repoHooks`, `backfilling`.
  - **Eviction:** Executing the DB delete through `POST /v1/operator/workspaces/{id}/delete` closes every box and WUI WebSocket for `<WS>`, drops all upload tokens for `<WS>`, clears every per-tenant map entry, and calls `s.hot.forget()` + `s.locks.forget()` immediately on the handling Cloud Run instance. Any second instance during a rollout drops `hot` within 5 s and `fileUsage` within 1 min.
- **Browser / CDN caches:** Hub answers `Cache-Control: private, no-cache` / `no-store` (`internal/hub/etag.go:127`); no shared CDN caches tenant data.
- **Search index (spec 100):** 100% inside PostgreSQL (`messages.search_tsv`, `workspace_doc.search_tsv`, `workspace_doc_item.search_tsv`, `calendar_events.search_tsv` stored generated columns + GIN indexes read via `spool_search_reader`). Zero external search engine; erased atomically in Phase 5 with 0 lag.

### 2.12 Audit / Usage Ledgers, External Links, and Backups / PITR Retention

- **Audit & usage ledgers:**
  - Erased with the workspace: `usage_events`, `cost_lines`, `cost_allocations`, `cost_splits`, `cost_view_rules`, `fleet_token_burn_events`, `fleet_token_burn_daily`, `workspace_events`, `workspace_use_minutes`, `demo_post_audit`, `sql_query_audit`, `workspace_vendor_key_audit`, `workspace_vendor_login_audit`, `box_lock_audit`, `file_stream_glob_audit`.
  - Retained (counts-only journal / statutory billing): `workspace_deletion_journal` (§3.5, new), plus `operator_audit` / `private_workspace_invoices` / `payment_checkouts` / `workspace_cancellations` per **Q2**.
  - Global `system_events` (`0240`): carries operational error/alert lines (no tenant column, no customer content); untouched.
- **External integrations (best-effort cleanup before DB erase):**
  - `gcal_connections`: stop active Google Calendar push channels (`watch_channel_id`) before deleting tokens.
  - External Google Shared Drive files (spec 194) and customer calendars/contacts: live in the customer's own Google account; boundary confirmed in **Q6**.
- **Backups and PITR retention (measured from `csi-spl-cnf/csi-spl/{all,dev,prd}.env.yaml` and Terraform):**

| Backup layer | What it contains | Retention / soft delete | Max survival after live erase | Can `do_spl_workspace_delete` purge it immediately? |
|---|---|---|---|---|
| Cloud SQL automated backups + PITR (`040`) | Full hub DB + WAL | `retainedBackups = 7`, PITR enabled (`040/03-cloud-sql.tf:58`, `045/03-backups-bucket.tf:13`) | **~7 days** | No (Cloud SQL backups are instance-wide and opaque). |
| Daily logical DB dumps (`045-gcs-db-backups`) | Full hub `sql.gz` | `backup_max_age_days = 30` + GCS soft delete `7 d` (`all.env.yaml:241-242`) | **37 days** | Not without rewriting historical dumps (risky; **Q1**). |
| Off-project backups (`046-gcs-offsite-backups` in `csi-spl-bkp`) | `045` DB dumps + `050` files (`t/<WS>/files/*`) | `retention_days = 30` (blocks deletion!), `max_age_days = 90`, `noncurrent_max_age_days = 30`, soft delete `30 d` (`dev/prd.env.yaml`) | **120–150 days** | **No** while the 30-day retention policy stands, and env SA has `objectCreator` only (**Q1**). |
| Shared files bucket soft delete (`050-gcs-files`) | Deleted `t/<WS>/files/*` | GCS soft delete `7 d` (`604800s`, `all.env.yaml:246`) | **7 days** | No (GCS soft-delete recovery window; inaccessible to hub/users). |
| Workspace docs bucket (`052-gcs-workspace-docs`) | Docs, media, daily `backup/` | Soft delete `7 d` while bucket exists | **0 days** once Terraform destroys the bucket | **Yes** — destroying the bucket drops soft-deleted objects immediately. |
| Box-state backups (`056-gcs-box-state`) | Nightly shared-box `tar.zst` | `retention_days = 30` + soft delete `7 d` (`all.env.yaml:318-319`) | **37 days** | No (whole-box archive; **Q1**). |
| Cloud Logging (`pgaudit`, hub logs) | Operational logs (IDs/counts only, never message bodies or keys) | 30 days default | **30 days** | No customer content stored. |

**Definition of "deleted":** A workspace is **live-deleted** the instant Phase 8 verifies `0` live rows across all 175 `tenant_id` tables (outside Q2 statutory/journal rows), `0` indirect DB rows, `0` GCS objects (`050`/`051`/`052`), `052` bucket absent, DNS/Firebase host gone, boxes/desks/VM/repo gone, and hub caches evicted. Existing immutable backups age out naturally per the table above; **restore-tombstone invariant:** any disaster-recovery restore run (`do_spl_db_restore` / `wf 49`) MUST read `workspace_deletion_journal` (and `$SPL_VAR_APP_DIR/workspace-delete/journal.jsonl`) and re-delete every workspace deleted after the backup timestamp before serving traffic (**Q1**).

---

## 3. Action Design: `do_spl_workspace_delete`

### 3.1 Placement and Naming (`developer-guide.md` §2.4.1)

- **Action:** `cd csi-spl-orc && ENV=<dev|prd> TENANT_ID=<WS> ./run -a do_spl_workspace_delete`
- **File:** `csi-spl-orc/src/bash/run/spl-workspace-delete.func.sh`
- **Test:** `csi-spl-orc/src/bash/tests/spl-workspace-delete.tst.sh`
- **Why `csi-spl-orc` (not `csi-spl-iac`):** Every existing tenant lifecycle and multi-store orchestration action lives in `csi-spl-orc` (`do_spl_tenant_create`, `do_spl_tenant_host_deprovision`, `do_spl_private_ws_cancel`, `do_spl_channel_workspace_move`, `do_spl_box_purge`, `do_spl_desk_down`, `do_spl_wsdoc_backup`) because it coordinates `spl_hub_operator_call`, `spl_via_proxy`, `do_spl_cloud_cnf`, `do_gcp_pin_account`, `make -C csi-spl-orc do-tf-plan/do-provision`, and box desk teardown.

### 3.2 Parameters and CLI Flags

```text
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - workspace slug to delete (^[a-z0-9][a-z0-9-]{0,31}$)
# @param DRY_RUN (optional) - 1 (default): inventory counts only, zero mutations; 0: erase
# @param CONFIRM_TENANT_ID (optional) - must equal TENANT_ID verbatim; needed with DRY_RUN=0
# @param OWNER_GO (optional) - owner's go message id (UUID or 8-hex); needed with ENV=prd DRY_RUN=0
# @param TH_ISSUE (optional) - issue key cited in cnf commit when removing host/052; needed with DRY_RUN=0 when mapped
# @param DELETE_REPO (optional) - 1 (default): erase workspace-owned repo per D5/Q3; 0: skip remote repo delete
# @param BOX_CLEANUP (optional) - 1 (default): stop desks and remove local desk dirs on fleet boxes; 0: skip box SSH
```

### 3.3 Safety Guards (Non-Bypassable, Enforced in BOTH Bash and Hub Go Code)

1. **Protected workspaces — ALWAYS refused (exit 2 in bash, `403 protected_workspace` in hub):**
   - Static hard-coded denylist: `t1`, `csitea`, `system`.
   - Dynamic DB/cnf checks: any tenant with `tenants.is_operator = true`, cnf `steps.019-firebase-static-site.wui_default_tenant`, and cnf `hub.instance_admin_workspace`.
   - No `FORCE` or override flag exists for this guard.
2. **`DRY_RUN=1` by default:** Runs Phase 0 + Phase 1 only, prints a complete per-table and per-store count report (never customer content), and exits `0`.
3. **Workspace ID typed twice (`CONFIRM_TENANT_ID`):** On `DRY_RUN=0` (both `dev` and `prd`), `CONFIRM_TENANT_ID` must match `TENANT_ID` byte-for-byte. The hub API `POST /v1/operator/workspaces/{id}/delete` independently requires `{"workspace_id": "<WS>", "confirm_workspace_id": "<WS>", "owner_go": "..."}` (`400 workspace_id_mismatch` otherwise).
4. **Owner message ID on `prd` (`OWNER_GO`):** On `ENV=prd` with `DRY_RUN=0`, `OWNER_GO` must match `^[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$` (same contract as `ENV_ORDER_OVERRIDE` in `check-dev-leads-prd.func.sh:22` and `OWNER_GO` in `spl-private-ws-cancel.func.sh:36`). Recorded in both `workspace_deletion_journal` and `$SPL_VAR_APP_DIR/workspace-delete/journal.jsonl`.
5. **No export / archive kept (Decision D6, msg `7992cc8b`):** Zero dump files or archives are created.
6. **Concurrency lock:** Box-side `flock -n` (`$SPL_VAR_APP_DIR/workspace-delete/<env>-<WS>.lock`) + Postgres `pg_advisory_xact_lock(hashtext('workspace_delete:' || $1))`.
7. **Service accounts only:** Every GCP/hub call uses `do_gcp_pin_account "$SPL_CNF"` (`$GCP_ACCOUNT` in throwaway `CLOUDSDK_CONFIG`, never the owner account); every Terraform change runs inside `tf-runner` (`make do-tf-plan` + strict destroy-only allow-list gate + `make do-provision`).

### 3.4 Eight-Phase Execution Flow (Idempotent and Resumable)

```text
Phase 0  Validate inputs, protected list, double-ID, OWNER_GO (prd), GCP SA pin, flock
   │
Phase 1  INVENTORY (read-only, counts only — DRY_RUN=1 stops here and exits 0)
   │     • Hub GET /v1/operator/workspaces/{id}/delete-inventory (all 175 + indirect DB tables via spool_workspace_counter)
   │     • GCS object counts: 050 (t/<WS>/files/*, tmp/<WS>/*), 051 (.edits/*), 052 (live + noncurrent versions)
   │     • Hosts/DNS/cnf: mapped_tenants, 052 workspaces, 019 custom domain, 025 A+TXT, 021 site
   │     • Boxes/desks/VM/repos: pins, fleet desk dirs, dedicated claims, 062 VM map, workspace_repos
   │
Phase 2  FREEZE & QUIESCE
   │     • Hub revokes all pins & open join tokens, sets box_join_enabled=false, closes box & WUI sockets, drops upload tokens
   │     • Check active fleet_lanes/fleet_asks targeting <WS> under t1 (refuse if live lane running)
   │     • Stop desk sidecars (do_spl_desk_down DESK_ALL=1) & remove <state_root>/desk/<WS>/ on fleet boxes; teardown dedicated box if any
   │     • Stop Google Calendar watch channels (best-effort)
   │
Phase 3  PRIVATE VM DESTROY (if <WS> is in 062 runtime map)
   │     • make do-tf-plan -> _spl_pwc_plan_gate (destroy-only for <WS>) -> make do-provision -> remove from map
   │
Phase 4  GCS OBJECT PURGE (D1, D2)
   │     • Delete 050: t/<WS>/files/* and tmp/<WS>/*
   │     • Delete 051: exact .edits/<path>/<edit_id>.md keys from repo_doc_edits
   │     • Delete 052: ALL live + noncurrent versions in gs://<bucket_prefix><WS> (--all-versions)
   │     • Re-list all three -> must be 0 objects before proceeding
   │
Phase 5  POSTGRES ATOMIC ERASE + CACHE EVICTION (D2, D4, D5)
   │     • Hub POST /v1/operator/workspaces/{id}/delete (one operator transaction):
   │         A. Pre-tenants: DELETE public_export_workspace, fleet_token_burn_events, fleet_token_burn_daily, human_pending_emails
   │         B. Root cascade: DELETE FROM tenants WHERE tenant_id = $1  (162 tenant_id + 4 indirect tables)
   │         C. Post-tenants: DELETE workspace_doc_gone, demo_post_audit (app.workspace_delete='on'),
   │            file_stream_glob_audit, lane_console, pins_history, repo_doc_author_notices,
   │            repo_doc_authors, repo_doc_edits, plus Q2 tables as decided
   │         D. Write workspace_deletion_journal row (counts only) + operator_audit ('delete_workspace')
   │     • Evict all hub in-memory caches (hot, locks, fileUsage, online, relays)
   │
Phase 6  HOST, DNS, FIREBASE & 052 BUCKET DESTROY (D3)
   │     • do_spl_tenant_host_deprovision (052 bucket + IAM, 019 custom domain, 025 A+TXT; cnf commit pushed)
   │     • Delete final tenant_hosts row (status='removed' -> 0 rows)
   │     • Handle private overlay entry per Q5
   │
Phase 7  OWN GIT REPO ERASE (D5, Q3 — only if workspace_repos named a non-protected repo)
   │     • Guard: refuse csitea/csi-spl or any repo referenced by another workspace
   │     • Remove box-local clones/worktrees; delete/archive remote GitHub repo per Q3
   │
Phase 8  MANDATORY RE-COUNT TO 0 (Verification Gate)
         • Hub GET /v1/operator/workspaces/{id}/delete-verify -> assert 0 across all 175 tenant_id tables
           (excluding explicitly retained Q2/journal tables, printed separately as RETAINED) + all indirect tables
         • Re-check 050 prefix = 0, 051 .edits = 0, 052 bucket = 404 NotFound, DNS = NXDOMAIN, 062 VM = absent, desk dirs = absent
         • Update workspace_deletion_journal.after_counts & status='verified_zero'
         • Any non-zero count -> exit 3 naming exact leftover store/table (idempotent re-run resumes cleanly)
```

### 3.5 Deletion Journal (Counts Only, Zero Customer Content)

New table `workspace_deletion_journal` (row B1, no FK to `tenants`, `ENABLE` + `FORCE RLS`, `operator_scope` ONLY — never readable by any regular workspace):

```sql
CREATE TABLE IF NOT EXISTS workspace_deletion_journal (
    deletion_id     uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       text        NOT NULL CHECK (length(tenant_id) BETWEEN 1 AND 64),
    env             text        NOT NULL CHECK (env IN ('lde', 'dev', 'prd')),
    started_at      timestamptz NOT NULL DEFAULT now(),
    finished_at     timestamptz NULL,
    actor           text        NOT NULL CHECK (length(actor) BETWEEN 1 AND 200),
    owner_go_msg_id text        NOT NULL DEFAULT '',
    status          text        NOT NULL CHECK (status IN ('in_progress', 'verified_zero', 'incomplete')),
    before_counts   jsonb       NOT NULL DEFAULT '{}'::jsonb,
    after_counts    jsonb       NOT NULL DEFAULT '{}'::jsonb,
    stores_erased   jsonb       NOT NULL DEFAULT '{}'::jsonb
);
```

- **Strict no-content rule:** `before_counts`, `after_counts`, and `stores_erased` hold ONLY `{table_or_store: integer_count}` and `{store: "erased" | "absent" | "retained"}` — never message bodies, doc titles, filenames, emails, repo URLs, or key material.
- A matching single JSONL line is appended locally to `$SPL_VAR_APP_DIR/workspace-delete/journal.jsonl` so even a full DB disaster-recovery restore knows which workspaces to replay-delete.

---

## 4. The Deletion Drill

### 4.1 Stage 1 — Throwaway Dev Drill (Mandatory Before Any `prd` Run)

1. **Create throwaway workspace on `dev`:** `ENV=dev TENANT_ID=e2e-del-<8hex> TH_ISSUE=SPL-7630 DRY_RUN=0 ./run -a do_spl_tenant_create` (uses the `e2e*` visible prefix so it never touches the private overlay).
2. **Seed one of everything (`do_spl_workspace_delete_drill_seed`, row B8):**
   - Member + custom `rbac_roles` row + channel + message + reaction + revision + poll + `050-gcs-files` attachment (`t/<id>/files/<sha256>`) + scratch `tmp/<id>/nonce`.
   - Issue + `issue_discussions` link + label.
   - Multi-level Qto doc (root -> child -> grandchild `workspace_doc_item` — tests `ON DELETE RESTRICT`) + a `restricted_to_human` doc (tests `RESTRICTIVE human_lock`) + `052` `qto-assets/`, `qto-media/`, `backup/` objects + an overwritten object producing a **noncurrent version** in `052`.
   - Fake vendor key in `workspace_vendor_keys` (`sk-test-0000` ciphertext) + `workspace_vendor_key_audit` (tests operator-blind RLS + append-only cascade).
   - One row each in `usage_events`, `hours_changes`, `sql_query_audit`, `demo_post_audit`, `marketing_post_events` (tests all `append_only` triggers).
   - One row in `fleet_token_burn_events` with `work_tenant = <id>` (tests indirect non-`tenant_id` table).
   - One row in `public_export_workspace` (tests the `NO ACTION` FK blocker).
   - One throwaway pinned box (`box-del-drill`) + local desk dir + live sidecar.
   - One `software_projects` + `workspace_repos` row pointing to a throwaway test repo (or stubbed remote check).
3. **Dry-run verification (`DRY_RUN=1`):** Assert EVERY seeded table and store appears with count `>= 1`, specifically proving `workspace_vendor_keys = 1`, `workspace_doc` includes the `restricted_to_human` doc, `052` counts noncurrent versions, and `050` counts both `t/` and `tmp/`.
4. **Live erase (`DRY_RUN=0 CONFIRM_TENANT_ID=e2e-del-<8hex>`):** Assert exit `0`, Phase 8 re-count = `0` across all 175 `tenant_id` tables + indirect tables + `050` + `051` + `052` (bucket `404`) + DNS (`NXDOMAIN`) + Firebase custom domain absent + local desk dir absent.
5. **Negative safety controls on `dev`:** Assert `t1`, `csitea`, and `system` are refused (exit 2); mismatched `CONFIRM_TENANT_ID` is refused; missing `OWNER_GO` with `ENV=prd DRY_RUN=0` is refused before any network call.
6. **Journal audit:** Assert `workspace_deletion_journal` shows `status = 'verified_zero'`, accurate before/after counts, and zero seeded text/keys.

### 4.2 Stage 2 — First Production Target (`<target-workspace>`, Owner-Gated)

Only after Stage 1 passes on `dev` AND every code row (B1–B8) is deployed on both `dev` and `prd` (`do_check_deploy_lag`):

1. Run `ENV=prd TENANT_ID=<target-workspace> DRY_RUN=1 ./run -a do_spl_workspace_delete` (read-only counts only).
2. Post the counts-only dry-run table (tables, GCS objects, host/DNS, boxes/desks, VM, repo) to the owner in topic `c9b7c495-3deb-40d6-9ce6-1b20e47d8baf` as a poll form requesting explicit `GO` for **that one `prd` deletion call**.
3. Only after receiving the owner's explicit `GO` message (`OWNER_GO=<owner msg uuid>`): execute `ENV=prd TENANT_ID=<target-workspace> CONFIRM_TENANT_ID=<target-workspace> OWNER_GO=<msg-id> TH_ISSUE=SPL-7630 DRY_RUN=0 ./run -a do_spl_workspace_delete`.
4. Verify Phase 8 exits `0` (`verified_zero`), confirm `https://<target-workspace>.<fqdn>` no longer resolves/serves, and report the counts-only journal summary to the owner.

---

## 5. Build Plan (Rows, Files, Tests, and Red Controls)

Every row is small enough for one focused lane, lands with its unit/integration tests and explicit red controls (`developer-guide.md` §2.12.1), and follows dev-before-prd deployment.

| Row | Goal | Files (Create / Modify) | Tests | Red Controls (must be seen RED then GREEN) | Status |
|---|---|---|---|---|---|
| **B1** | Schema & counter role: `spool_workspace_counter` `NOLOGIN` role, `SELECT` policies on 11 blind/locked tables, `spool_workspace_table_counts(text)` `SECURITY DEFINER`, `workspace_deletion_journal`, `demo_post_audit` `app.workspace_delete` gate, `operator_audit` `'delete_workspace'` action | New migration `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_delete.sql` (claim via `do_rdb_migration_next`), `csi-spl-rdb/src/sql/postgres/roles/runtime-grants.sql` | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_delete_schema_test.go` (real PG16) | (1) Seed `workspace_vendor_keys` + `netvisor_settings` + `tax_snapshots` + `restricted_to_human` doc: plain `operator_scope` `SELECT count(*)` reads `0` (RED), `spool_workspace_table_counts` reads `1` each (GREEN). (2) Direct `DELETE FROM demo_post_audit` without `app.workspace_delete='on'` fails (RED), with it succeeds (GREEN). | Planned |
| **B2** | Compile + Postgres catalogue gate covering every `tenant_id` table & indirect table | `csi-spl-api/src/go/spool-hub-api/internal/workspacedel/catalogue.go`, `catalogue_test.go` | `go test ./internal/workspacedel/...` under `hub-pg.tst.sh` | Plant an unclassified `CREATE TABLE scratch_unmapped (tenant_id text)` in test tx -> `TestCatalogueCoversEveryTenantTable` fails naming `scratch_unmapped` (RED); classifying it passes (GREEN). | Planned |
| **B3** | Store inventory, atomic 3-phase erase, protected-tenant guard, cache forget, and verify | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_delete.go`, `workspace_delete_test.go`, `operator_scope_test.go` (register new `asOperator` callers) | `TestWorkspaceDeleteInventory`, `TestWorkspaceDeleteAtomic`, `TestWorkspaceDeleteProtected` (Memory + PG16) | (1) Plant removal of `workspace_doc_gone` post-delete -> verify fails with `workspace_doc_gone=1` (RED). (2) Plant removal of `public_export_workspace` pre-delete -> `DELETE FROM tenants` fails FK `23503` (RED). (3) Plant bypass of `t1`/`csitea`/`system` guard -> test catches deletion attempt (RED). (4) Seed 3-level `workspace_doc_item` tree -> verify `ON DELETE RESTRICT` does not abort cascade. | Planned |
| **B4** | Hub operator HTTP endpoints + socket & cache eviction | `csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_delete.go`, `workspace_delete_test.go`, `server.go` (route registration + `closeTenantWUI` + `dropTenantTokens`), `openapi.json` | `TestHandleWorkspaceDeleteAuth`, `TestHandleWorkspaceDeleteMismatch`, `TestHandleWorkspaceDeleteEvictsSockets` | (1) Non-operator caller -> `401`/`403` (RED control: disable `operatorAuth` -> test catches `200`). (2) Mismatched `confirm_workspace_id` -> `400`. (3) Open box + WUI WebSockets for `<WS>` close immediately on delete (control: skip socket close -> test catches open socket). | Planned |
| **B5** | GCS inventory, purge (incl. `052` `--all-versions` & `051` `.edits/`), and 0-object re-count | `csi-spl-orc/lib/bash/funcs/spl-workspace-gcs-purge.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-gcs-purge.tst.sh` | Stubbed `gcloud storage` suite covering `050`, `051`, `052` live + noncurrent versions | (1) Plant a foreign-tenant key (`t/other/files/abc`) in delete list -> guard refuses (RED). (2) Plant a lingering noncurrent object version in `052` -> re-count exits non-zero (RED). | Planned |
| **B6** | Box/desk cleanup, dedicated box teardown, host deprovision wrap, `062` VM destroy reuse, guarded repo erase | `csi-spl-orc/src/bash/run/spl-box-workspace-teardown.func.sh`, `csi-spl-orc/lib/bash/funcs/spl-workspace-delete-stores.func.sh`, tests `spl-box-workspace-teardown.tst.sh`, `spl-workspace-delete-stores.tst.sh` | Stubbed `ssh`/`tf-runner`/`gh`/desk-dir tests | (1) Plant `csitea/csi-spl` in `workspace_repos` -> repo guard refuses (RED). (2) Plant another tenant's TF address in `062`/`052`/`019`/`025` plan -> plan gate refuses (RED). (3) Plant leftover `<state_root>/desk/<WS>` dir -> verify fails (RED). | Planned |
| **B7** | Main orchestrator action `do_spl_workspace_delete` | `csi-spl-orc/src/bash/run/spl-workspace-delete.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-delete.tst.sh`, `csi-spl-doc/doc/md/` runbook update | Full end-to-end bash test suite with stubbed hub/gcloud/tf/boxes | (1) Plant mutation under `DRY_RUN=1` -> test catches call (RED). (2) Plant `ENV=prd DRY_RUN=0` without `OWNER_GO` -> refused (RED). (3) Plant `TENANT_ID=t1` / `csitea` / `system` -> refused (RED). (4) Plant non-zero re-count in Phase 8 -> exits `3` (RED). | Planned |
| **B8** | Dev drill seeder & live `dev` drill execution (`e2e-del-*`) | `csi-spl-orc/src/bash/run/spl-workspace-delete-drill-seed.func.sh`, `spl-workspace-delete-drill-seed.tst.sh` | Live `dev` drill: seed -> `DRY_RUN=1` (>=1 everywhere) -> `DRY_RUN=0` -> re-count `0` everywhere + negative controls | Seeder refuses `ENV=prd` unconditionally (RED control: test calls with `ENV=prd` -> refused). | Planned |
| **B9** | Production first target (`<target-workspace>`) — owner-gated | No code changes (ops runbook execution only) | `DRY_RUN=1` on `prd` -> owner explicit `GO` -> `DRY_RUN=0` -> Phase 8 `verified_zero` | Any non-zero store count in Phase 8 halts with exit `3` before reporting done. | Planned |

---

## 6. Owner Questions (For Poll Form — Do Not Post From This Lane)

Decisions D1..D6 are settled (msg `7992cc8b`). The six questions below are the remaining policy choices needed before build rows B1–B7 lock them into code:

1. **Q1 — Backups and PITR retention (how long a deleted workspace may survive in existing backups):**
   Today Cloud SQL PITR keeps ~7 days, daily DB dumps (`045`) and box-state (`056`) keep up to 37 days, and off-project backups (`046`) keep up to 120 days with a 30-day retention policy that blocks early deletion.
   - **(A) (Recommended)** Let existing backups expire naturally on their current schedules (7 d PITR, 37 d `045`/`056`, up to 120 d `046`), and record every deletion in `workspace_deletion_journal` so any disaster-recovery restore automatically re-deletes those workspaces before serving traffic.
   - **(B)** Keep DB SQL dumps and PITR on natural expiry, and add a scheduled job (as the `csi-spl-bkp` SA) to scrub `<env>/files/t/<WS>/*` from `046` once its 30-day retention lock clears.
   - **(C)** Lower `046` retention/max-age (requires Terraform apply) and rewrite historical DB dumps immediately to remove the workspace (high risk and operational cost).

2. **Q2 — Statutory bookkeeping rows (`private_workspace_invoices`, `payment_checkouts`, `workspace_cancellations`) vs. full zero-count:**
   In `rdb 0322` (owner msg `f872a556`), paid invoices outlive a private-workspace purge for bookkeeping, and `workspace_cancellations` retires the workspace ID so a future workspace cannot claim those invoices. On an explicit full workspace deletion:
   - **(A) (Recommended)** If `<WS>` has paid invoices or completed payment checkouts, keep only those billing rows plus a minimal ID-retirement tombstone (zero chat/docs/files/PII); if `<WS>` has 0 paid invoices/checkouts (e.g. unbilled/internal workspaces), delete those tables to 0 as well. Keep one counts-only `delete_workspace` entry in `workspace_deletion_journal` / `operator_audit`.
   - **(B)** Delete ALL `private_workspace_invoices`, `payment_checkouts`, `workspace_cancellations`, and historical `operator_audit` rows unconditionally (0 rows in every table; accounting records live outside spool-hub).
   - **(C)** Refuse full deletion while any unpaid invoice exists, keep paid invoices forever, and permanently retire `<WS>`'s ID.

3. **Q3 — Remote GitHub repository deletion (Decision D5 operational form):**
   D5 decides to erase the workspace's own git repository if it has one (`workspace_repos`). For the remote GitHub repository (never `csitea/csi-spl` or a shared repo):
   - **(A) (Recommended)** Hard-delete the GitHub repository via API (`gh api -X DELETE repos/<owner>/<repo>`) after verifying it belongs solely to `<WS>` and is not protected, plus remove local clones/worktrees on fleet boxes.
   - **(B)** Archive and set the GitHub repository to private (reversible) while erasing all hub DB rows and box-local clones.
   - **(C)** Erase hub DB rows and box-local clones only, and print the exact GitHub Settings delete URL for the owner to delete by hand (keeps `delete_repo` GitHub scopes off fleet boxes).

4. **Q4 — Hub-wide `humans` accounts and `personal.*` realm references:**
   `humans` accounts and `personal.*` tables (`personal.notes`, `personal.note_links`, `personal.hours_receipts`, `personal.receipt_due`, `personal.profile`) belong to the person across the whole hub, not one workspace.
   - **(A) (Recommended)** Keep `humans` accounts and personal notes intact; delete `<WS>` memberships, clear `personal.profile.primary_workspace_id` where it points to `<WS>`, and delete dangling `personal.note_links` / `personal.hours_receipts` / `personal.receipt_due` rows for `<WS>` via a narrow `SECURITY DEFINER` helper.
   - **(B)** Also delete any `humans` account (and its entire `personal.*` realm) whose ONLY workspace membership was `<WS>`.
   - **(C)** Keep `humans` accounts and leave the `personal` schema completely untouched (no operator access into `personal.*`; UI ignores dangling workspace IDs).

5. **Q5 — Hidden workspace entry in the private overlay (`SPL-1874`):**
   If `<WS>` is a hidden workspace (`ws-hidden-NN` in `SPL_PRIVATE_CNF`), after `019`/`025`/`052` are deprovisioned and `ws-hidden-NN` is removed from `csi-spl-cnf`:
   - **(A) (Recommended)** Keep the deleted slug in the private overlay's `deny:` list (or retired mapping) so `do_check_dist_hygiene` continues to block the former customer's name from ever leaking into public git.
   - **(B)** Remove the slug from the private overlay completely and sync all boxes (`do_spl_private_overlay_sync`).

6. **Q6 — External Google Drive / Calendar / Contacts data (specs 149, 154, 194):**
   If `<WS>` uploaded files to a customer Shared Drive (spec 194) or synced events/contacts to members' Google accounts:
   - **(A) (Recommended)** Erase all hub links, OAuth tokens, sync tables, push watches, and any dedicated `072` Drive SA, leaving files/events already inside external Google Drive/Calendar accounts untouched.
   - **(B)** Also delete uploaded files from the Shared Drive before destroying the `072` Drive SA.

<!-- version: 0.1.0 · updated: 2026-12-10 · last-edit: 2026-12-10T02:20:00Z -->
