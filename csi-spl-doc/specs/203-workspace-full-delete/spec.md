# Spec 203: Full Deletion of All Data of a Workspace

**Feature ID**: `203-workspace-full-delete` · **Status**: Draft (Spec Only) · **Version**: 0.3
**Created**: 2026-12-10 · **Updated**: 2026-12-22 · **Epic**: `SPL-2403` · **Issue**: `SPL-7630` · **Lane**: `a-358` (v0.1–v0.2), `a-896` (v0.3)
**Class**: `feature` · **Kind**: `specs_and_docs`
**Discussion**: `topic:c9b7c495-3deb-40d6-9ce6-1b20e47d8baf` (`t1`; owned by the current dispatch lease holder)
**Measured on**: `origin/master` `412daa987c` (342 SQL migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/`, latest `0362_fleet_load_slots.sql`, applied in full to a clean local PostgreSQL 16 container as a non-superuser owner role, `n = 1` catalog pass; delete order and `ON DELETE RESTRICT` cascade independently verified in a live 2-workspace PG16 drill by `c-289@sat`, `n = 1`); v0.3 schema/grep checks verified on `origin/master` `043f651ebf`.
**Next-free check**: `git ls-tree --name-only origin/master csi-spl-doc/specs/ | grep 203` -> `none` (`203` is free).
**History**: v0.1 (`e6f8865008`) was the first draft. **v0.2** (`de73355b61`) folded the Claude R7 spec review of `c-289@sat` (`FAIL` on `e6f8865008`, msg `de3d7cde`, send-back `76734be4`): fixed counter RLS (`0307` `ALTER POLICY` on all restrictive SELECT policies, W1), completed indirect/cross-workspace table inventory (W2), covered all 10 Terraform GCS buckets + `021` disable + `blob.Cached` eviction (W3), added `tenants.suspended_at` freeze + `do_spl_wsdoc_backup` skip-suspended guard (W4), added cross-workspace preservation red control (W5), folded N1–N5, and narrowed open owner questions to 5 (`Q1`–`Q5`). **v0.3** (`a-896`, `2026-12-22`; R7 round-1 takeover `a-646`) records the owner's 5 answers (`HUM-10`, `t1` `c9b7c495`, `2026-12-21T16:33Z`, form `4718b747-ef32-492a-a489-ecdd9c75d4f0`, answer msg `9d107262-c713-4feb-bff3-385c59494913`) as decisions **D7..D11**, replacing `Q1`–`Q5`, updates every affected section, adds the 30-day off-site scrub step (`--all-versions`) + test as row **B10**, and updates build rows **B1**, **B3**, and **B6**.
**Authority**: this file for the full workspace deletion inventory, erase order, safety gates, verification re-count, drill procedure, build rows, and recorded owner decisions (`D1`–`D11`). Status vocabulary follows [README.md](../README.md) §2.3. Docs only: this spec builds nothing ([README.md](../README.md) §2.4).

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

## 0. The Owner's Ask and Decisions (D1..D11)

### 0.1 Verbatim Ask (`HUM-10`, `t1` topic `c9b7c495-3deb-40d6-9ce6-1b20e47d8baf`, 2026-12-09 22:5xZ)

- *"workspace deletion drill ..."*
- *"we need to enable the full deletion of all of the data of a workspace, start with this one"* (pointing to `<target-workspace>`, recorded in `SPL-7630`, never committed to git).

### 0.2 Owner Decisions (Poll `17c5b42b`, msg `7992cc8b`, 2026-12-09 23:0xZ)

Owner answer verbatim (msg `7992cc8b`): **"all of them, no archive needed to keep"**.

| ID | Decision | Source | Operational effect in this spec |
|---|---|---|---|
| **D1** | **Erase all workspace files** | msg `7992cc8b` | Delete all workspace objects in `050-gcs-files` (`t/<WS>/files/*`, `tmp/<WS>/*`), all live and noncurrent object versions in `052-gcs-workspace-docs` (`<bucket_prefix><WS>`), any `051-gcs-docs/.edits/` overlays owned by `<WS>`, and any `<WS>` dataset export objects in `053-gcs-public-dataset` (public and staging buckets). |
| **D2** | **Erase all workspace docs (Qto)** | msg `7992cc8b` | Delete all 9 Qto tables (`workspace_doc*`, `workspace_doc_gone`, `spec_sync_map`), including `restricted_to_human` docs, plus the workspace's `052` GCS bucket (D1) and daily `backup/` objects inside it. |
| **D3** | **Erase web address and hosting** | msg `7992cc8b` | Remove `<WS>` from `env.dns.mapped_tenants` and `steps.052-gcs-workspace-docs.workspaces`, destroy its `052` bucket + IAM, its `019` Firebase Hosting custom domain, its `025` Cloud DNS `A` + `TXT` records, disable/empty the release and remove the custom domain + DNS of any matching `021` hosted site, and delete its `tenant_hosts` row. |
| **D4** | **Erase boxes and agent seats** | msg `7992cc8b` | Suspend the workspace (`tenants.suspended_at`), revoke every pin and open join token, close all live box and WUI WebSockets, erase all hub box/roster/seat/stream/console tables, stop and remove desk sidecars and local desk dirs on fleet boxes, tear down any dedicated box enrolment (`do_spl_box_workspace_setup`), and destroy any `062` private workspace VM. |
| **D5** | **Erase workspace's own git repository** | msg `7992cc8b` | Delete hub rows (`workspace_repos`, `software_projects`, `release_notes`, `estate_deploys`, `commit_human_time`), remove box-local clones/worktrees solely owned by `<WS>`, and hard-delete `<WS>`'s own remote git repository if it has one (guarded against protected/shared repos such as `csitea/csi-spl`; executed by `do_spl_workspace_delete` per **D9**). |
| **D6** | **Keep no export or archive** | msg `7992cc8b` | **No pre-erase export or archive is created or retained.** Dry-run inventory counts (`DRY_RUN=1`), the post-erase re-count proving `0`, and a counts-only deletion journal (no content) stay mandatory. |

**Standing hygiene constraint (not an open question, `SPL-1874` / `developer-guide.md` §2.5.1):** If `<WS>` is a hidden workspace (`ws-hidden-NN` in `SPL_PRIVATE_CNF`), removing `ws-hidden-NN` from `env.dns.mapped_tenants` and `steps.052-gcs-workspace-docs.workspaces` MUST keep the deleted slug in the private overlay's `deny:` list (or retired mapping) so `do_check_dist_hygiene` continues blocking the former customer name from ever entering public git.

### 0.3 Owner Decisions (Form `4718b747-ef32-492a-a489-ecdd9c75d4f0`, Answer msg `9d107262-c713-4feb-bff3-385c59494913`, `HUM-10`, `t1` `c9b7c495`, `2026-12-21T16:33Z`)

Status seat `c-407` posted the 5-question poll form (`4718b747-ef32-492a-a489-ecdd9c75d4f0`); the owner answered all 5 at `2026-12-21T16:33Z` (msg `9d107262-c713-4feb-bff3-385c59494913`):

| ID | Question | Owner Answer Verbatim (`2026-12-21T16:33Z`, form `4718b747-ef32-492a-a489-ecdd9c75d4f0`) | Operational effect in this spec |
|---|---|---|---|
| **D7** | Backups still hold a deleted workspace until they expire (7 days for the database restore point, up to 120 days for the off-site copy). OK? | **B — Also scrub its files from the off-site copy after 30 days** | Keep DB SQL dumps (`045`) and Cloud SQL PITR (`040`) on natural expiry (with replay-delete from `workspace_deletion_journal` on any DR restore). Add a scheduled 30-day off-site file scrub (`do_spl_workspace_offsite_scrub`, row **B10**) running as the `csi-spl-bkp` SA to delete `<env>/files/t/<WS>/*` and `<env>/files/tmp/<WS>/*` from `046-gcs-offsite-backups` once its 30-day retention lock clears. |
| **D8** | Paid invoices (bookkeeping), on a full deletion: | **A — Keep only paid invoices plus a tombstone; no chat, docs or files** | Uphold standing rule `f872a556` (`0322_invoices_outlive_purge.sql`): if `<WS>` has paid `private_workspace_invoices` or completed `payment_checkouts`, keep only those billing rows plus a minimal `workspace_cancellations` tombstone (zero chat, docs, files, or PII); if `<WS>` has 0 paid invoices/checkouts, delete those tables to `0` too. Keep counts-only `workspace_deletion_journal` / `operator_audit` (`delete_workspace` entry). |
| **D9** | Its own GitHub repository: | **A — The delete action removes it (after checks it is not shared)** | `do_spl_workspace_delete` removes box-local clones/worktrees and hard-deletes `<WS>`'s own remote GitHub repository via `gh api -X DELETE repos/<owner>/<repo>` after passing the 4-part protection and "not shared" checks (§2.9). |
| **D10** | People's accounts and personal notes: | **B — Also delete accounts whose only workspace was this one** | Delete any `humans` account whose only `tenant_memberships` row was `<WS>`, cascading to delete its entire `personal.*` realm (including `personal.notes` and `personal.note_items`) and auth/identity rows (§2.2). For multi-workspace `humans`, keep the account and its personal notes, and clean only `<WS>`-specific `personal.*` references. |
| **D11** | Files already copied to Google Drive or Calendar: | **A — Cut the links and tokens; leave what is in Google** | Erase all hub links (`gcal_event_map`, `contacts_sync`), OAuth tokens (`gcal_connections`), push watches, and any dedicated `072` Drive SA; leave files/events already in external Google Drive or Calendar accounts untouched. |

---

## 1. Today, Measured (`origin/master` `412daa987c`)

No general full-workspace deletion action or spec exists today. What *does* exist is a **partial, private-VM-only cancellation and delayed cascade** (spec 181 row B9), plus four reusable primitives:

| Existing artifact (`file:line` on `412daa987c`) | Status | What it does today | Why it is NOT full workspace deletion |
|---|---|---|---|
| `POST /v1/operator/workspaces/{id}/cancel` (`csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_cancel.go:44`), `store.CancelWorkspace` + `store.PurgeDueWorkspaces` (`internal/store/workspace_cancel.go:294,378`), `rdb 0319` & `0322` | Partial | Revokes pins/join tokens, closes box sockets, waits 30 days (`workspace_cancellations_30_days`), then runs `DELETE FROM tenants WHERE tenant_id = $1`. | (1) Refuses every non-`private_vm` workspace (`ErrNotPrivateWorkspace`, `:335`); (2) enforces a 30-day delay; (3) bare `DELETE FROM tenants` leaves **13 non-cascading `tenant_id` tables** and indirect `public` rows behind, leaves `personal.*` untouched, and fails with FK error if the workspace is in `public_export_workspace`; (4) erases no GCS objects (`050`/`051`/`052`/`053`), no DNS/Firebase host, no fleet box desks, and no git repo; (5) produces no dry-run counts and no re-count to 0. |
| `do_spl_private_ws_cancel` (`csi-spl-orc/src/bash/run/spl-private-ws-cancel.func.sh:29`) | Implemented (VM only) | Calls hub `/cancel`, removes `<WS>` from `$SPL_VAR_APP_DIR/062-gcp-workspace-vms/<env>.workspace-vms.json`, runs `make do-tf-plan`/`do-provision` for `062-gcp-workspace-vms` under a destroy-only plan gate (`_spl_pwc_plan_gate`, `:81`) requiring `OWNER_GO`. | Destroys only the `062` VM, its SA, and its IAM bindings; depends on `private_vm` plan. Its plan gate and `OWNER_GO` pattern are reused here. |
| `do_spl_tenant_host_deprovision` (`csi-spl-orc/src/bash/run/spl-tenant-host-deprovision.func.sh:26`) | Implemented (host + 052 bucket) | Removes `<WS>` from `env.dns.mapped_tenants` and `steps.052-gcs-workspace-docs.workspaces`, renders cnf, runs `make do-tf-plan`/`do-provision` with a strict destroy allow-list (`spl_th_destroy_allow`, `:65`) for `052` bucket + IAM, `019` custom domain, and `025` `A` + `TXT` records, then sets `tenant_hosts.status = 'removed'`. | Refuses while `tenants` still exists (`:52`); fails on `052` bucket destroy while any live or noncurrent object version remains (`force_destroy = false`, `052-gcs-workspace-docs/03-workspace-docs-buckets.tf:28`); leaves the `tenant_hosts` row (`status = 'removed'`); leaves the cnf edit uncommitted. |
| `do_spl_desk_down` (`csi-spl-orc/src/bash/run/spl-desk-down.func.sh:54`) | Implemented (sidecar stop) | Stops a tenant's `spool hub-run` sidecar (`DESK_ALL=1`). | Keeps pins, local desk state dirs (`<root>/desk/<WS>/<box>`), and retired agent dirs on disk. |
| `channelmove.Catalogue` (`csi-spl-api/src/go/spool-hub-api/internal/channelmove/catalogue.go:66`) | Implemented (reference gate) | Classifies every `tenant_id` table in code; its test fails CI whenever a new migration adds an unclassified `tenant_id` table. | Scoped to channel moves; spec 203 copies this exact catalogue-gate pattern for workspace deletion (row B2). |

---

## 2. Complete Inventory of Everything a Workspace Owns

Every table, column, FK, RLS policy, trigger, GCS bucket, Terraform step, cache, and retention setting below was measured on `origin/master` `412daa987c`.

### 2.1 PostgreSQL — All 175 `public` `tenant_id` Tables (Delete Order, FKs, RLS, Triggers)

Running `spool migrate` over all 342 migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/` on PostgreSQL 16 yields **221 `public` tables**: **175** carry `tenant_id` (every one has `ENABLE` + `FORCE ROW LEVEL SECURITY`, verified against `pg_class` and enforced by `TestRLSCoversEveryTenantTable`, `internal/store/rls_test.go:117`), **45** application tables do not carry `tenant_id`, and **1** migration ledger (`spool_schema_migrations`, created by `internal/store/migrate.go:116`). Zero views or materialized views exist in `public`.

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
4. **Default-namespace delete guard:** `workspace_doc_namespace_default_fixed` (`0349_workspace_doc_namespace.sql`) refuses a direct `DELETE` of the default namespace when `pg_trigger_depth() <= 1`; it succeeds cleanly when triggered by `DELETE FROM tenants` cascade (verified by `workspace_doc_namespace_mig_test.go:404` and `c-289`'s live PG16 drill).
5. **Re-insertion trigger hazard (`workspace_doc_gone_mark`):** `BEFORE DELETE ON workspace_doc` inserts `(OLD.tenant_id, OLD.id)` into `workspace_doc_gone` (which has no FK to `tenants`). Therefore `DELETE FROM workspace_doc_gone WHERE tenant_id = $1` **MUST run AFTER `DELETE FROM tenants`** inside the same transaction; deleting it before `tenants` leaves newly inserted tombstones behind (confirmed in `c-289`'s live drill: deleting 2 docs, including a restricted one, refilled `workspace_doc_gone` with 2 rows).
6. **Host-release trigger (`tenants_release_host`):** `AFTER DELETE ON tenants` updates `tenant_hosts SET status = 'removing'`. `do_spl_tenant_host_deprovision` later marks it `'removed'`, after which Phase 6 deletes the `tenant_hosts` row so the final re-count is `0`.
7. **Self-referential FKs (6 tables):** `calendar_events(recurring_event_id)` (`CASCADE`), `cost_lines(superseded_by)` (`NO ACTION DEFERRABLE`), `issues(parent_number)` (`NO ACTION`), `workspace_doc_namespace(parent_id)` (`NO ACTION`), `workspace_doc_node(parent_id)` (`NO ACTION`), and `workspace_doc_item(parent_id)` (`ON DELETE RESTRICT`, `0157_workspace_docs.sql:66`). Single-statement cascade from `tenants -> workspace_doc -> workspace_doc_item` was verified cleanly on a 3-level item tree in `c-289`'s live PG16 drill (`n = 1`); Row B3 includes this 3-level tree as an invariant assertion test.
8. **Cross-tenant `rbac_roles` FK check (N5):** `tenant_role_grants.role_id -> rbac_roles(role_id)` (`ON DELETE CASCADE`) and `tenant_memberships.role` / `tenant_member_roles.role_id` / `tenant_invites.role` / `tenant_invite_roles.role_id -> rbac_roles(role_id)` (`ON DELETE NO ACTION`) reference `rbac_roles` by `role_id` alone without `tenant_id`. If another workspace ever referenced a custom role owned by `<WS>`, `DELETE FROM tenants` would either cascade into that workspace's `tenant_role_grants` or abort on `NO ACTION`. Phase 1 pre-flight counts any cross-tenant references to `<WS>`'s custom `rbac_roles` and **refuses** deletion if count > 0.
9. **Deferred constraint triggers behave safely inside one transaction:** `tenant_change_bump_kind` (`0196:57`), `topic_head_apply_marks` (`0144:395`), `message_period_counts_sub` (`0023`), `issue_discussions_check` (`0194:77`), `workspace_doc_item_tree` (`0157`), and `workspace_doc_node_ns` (`0165`) all short-circuit as no-ops when `tenants` / `issues` / `workspace_doc` / `workspace_doc_node` no longer exist at `COMMIT`.
10. **11 tables are blind to `app.rls_scope = 'operator'` on `SELECT count(*)` (and direct `DELETE`):**
    - `workspace_vendor_keys`: has `tenant_scope` ONLY (`0174`), no `operator_scope` policy at all.
    - `netvisor_settings`, `netvisor_snapshots`, `netvisor_forecast_items`, `netvisor_card_cost_lines`: `AS RESTRICTIVE` policies (`0255`, `0260`) require `owner_human_id = app.human_id`, no `operator_scope`.
    - `tax_snapshots`, `tax_documents`: `AS RESTRICTIVE` policies (`0326`) require `app.rls_scope = 'tax_ingest'`, no `operator_scope`.
    - `workspace_doc`, `workspace_doc_item`, `workspace_doc_media`, `workspace_doc_rev_log`: `AS RESTRICTIVE` policy `human_lock` (`0256`, `0306`) hides rows where `restricted_to_human IS NOT NULL` even under `app.rls_scope = 'operator'`.
    - **Consequence**: PostgreSQL RI `ON DELETE CASCADE` from `DELETE FROM tenants` runs as table owner internally and **does** delete rows in all 11 tables — **but** a plain operator `SELECT count(*)` for DRY-RUN or RE-COUNT silently returns `0` on them even when rows exist! Section 2.3 solves this with `spool_workspace_counter` and `ALTER POLICY` on every restrictive SELECT policy.

#### Complete 175-Table Inventory in Topological Delete Order (Leaves -> Root -> Post-`tenants`)

Legend — **Path**: `C` = deleted by `DELETE FROM tenants` (`ON DELETE CASCADE`, `pg_trigger_depth() > 1`); `P` = explicit `DELETE` **after** `DELETE FROM tenants` (no FK); `G` = non-FK governance/billing table (policy per **D8**; deleted or retained explicitly); `R` = root `tenants`. **RLS**: `std` = standard `tenant_scope` + `operator_scope`; `R-scope` = `RESTRICTIVE` `channel_scope`/`member_scope`/`agent_no_delete` (passes when scope GUCs are unset); `BLIND` = hidden from `operator_scope` (requires `spool_workspace_counter` + `ALTER POLICY` in §2.3 to count).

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
| 60 | `issue_discussions` | C | std | FKs `issues`, `tenants`; deferred `keep_one` (ok with `issues`); see §2.2 for `origin_tenant` |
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
| 79 | `netvisor_card_cost_lines` | C | **BLIND** | FK `netvisor_snapshots`; `RESTRICTIVE owner_delete` / `member_read` |
| 80 | `netvisor_forecast_items` | C | **BLIND** | FK `netvisor_snapshots`; `RESTRICTIVE owner_delete` / `member_read` |
| 81 | `netvisor_settings` | C | **BLIND** | FK `tenants`; `RESTRICTIVE owner_delete` / `member_read` |
| 82 | `od_pool` | C | std | FK `tenants` |
| 83 | `price_plan_lines` | C | std | FK `price_plans` |
| 84 | `quota_counts` | C | std | FK `tenants` |
| 85 | `read_marks` | C | std | FK `tenants`; `change_stamp` |
| 86 | `roster` | C | std | FK `boxes` |
| 87 | `scheduled_task_runs` | C | std | FK `tenants` |
| 88 | `scheduled_tasks` | C | std | FK `tenants` (`tenant_id` nullable; see §2.2 for `instance_tenants`) |
| 89 | `shared_memory_lessons` | C | std | FK `tenants` |
| 90 | `spec_sync_map` | C | std | FK `tenants`; `SET NULL` on `issues`, `workspace_doc` |
| 91 | `sql_query_audit` | C | std | FK `tenants`; **`append_only` (`pg_trigger_depth() > 1`)** |
| 92 | `tax_documents` | C | **BLIND** | FK `tax_snapshots`; `RESTRICTIVE tax_delete` / `tax_read` |
| 93 | `tenant_agent_caps` | C | std | FK `tenants` |
| 94 | `tenant_agent_model` | C | std | FK `tenants` |
| 95 | `tenant_agent_split_kind` | C | std | FK `tenants`; deferred `rules` trigger (`n=0` continues) |
| 96 | `tenant_change_stamps` | C | std | FK `tenants` |
| 97 | `tenant_invite_roles` | C | std | FKs `tenant_invites` (`CASCADE`), `rbac_roles` (`NO ACTION`) |
| 98 | `tenant_member_roles` | C | std | FKs `tenant_memberships` (`CASCADE`), `rbac_roles` (`NO ACTION`); `change_stamp` |
| 99 | `tenant_review_policy` | C | std | FK `tenants` |
| 100 | `tenant_role_grants` | C | std | FKs `rbac_roles` (no `tenant_id`, see item 8), `tenants` |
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
| 115 | `workspace_doc_item` | C | **BLIND** | FK `workspace_doc`; self-FK `ON DELETE RESTRICT` (verified green on 3-level tree); `RESTRICTIVE human_lock`; deferred `item_tree` |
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
| 135 | `channel_move_journal` | C | std | FK `tenants`; see §2.2 for `src_tenant_id` in other workspaces |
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
| 146 | `netvisor_snapshots` | C | **BLIND** | FK `tenants`; `RESTRICTIVE owner_delete` / `member_read` |
| 147 | `pins` | C | std | FK `tenants`; revoked in Phase 2 |
| 148 | `price_plans` | C | std | FK `tenants` |
| 149 | `release_notes` | C | std | FK `tenants`; see §2.2 for `issue_tenant` in other workspaces |
| 150 | `software_projects` | C | std | FK `tenants` |
| 151 | `tax_snapshots` | C | **BLIND** | FK `tenants`; `RESTRICTIVE tax_delete` / `tax_read` |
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
| 159 | 2 | `rbac_roles` | C | std | FK `tenants` (`tenant_id` nullable; system roles `NULL` untouched; cascades `rbac_role_permissions`; pre-flight N5 checks cross-tenant refs); `change_stamp` |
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
| 172 | `operator_audit` | G | std | Operator action audit ledger (no FK, `rdb 0115`). Per **D8**, delete historical rows for `tenant_id = <WS>` and retain only the final counts-only `delete_workspace` entry. |
| 173 | `payment_checkouts` | G | std | Stripe checkout ledger (no FK). Per **D8**, retain completed checkouts when `<WS>` has paid billing; delete to `0` if `<WS>` has 0 paid invoices/checkouts. A kept row carries no buyer value (owner msg `d4aa55c3`: "Keep the order number, who did it and the workspace's name; blank the rest"): `email`, `buyer_locale`, `org`, `app`, `root_pubkey` (nullable since `rdb 0431`), `claim_hash`, `mail_claim_hash` and `sealed_root_key` are set `NULL`; `intent_id`, `tenant_id`, `plan_id`, `provider`, `provider_ref`, `amount_cents`, `currency`, `status`, `seats_users`, `seats_bots`, `created_at`, `paid_at`, `claimed_at` and `claim_expires_at` stay. Who deleted the workspace is on the `workspace_cancellations` tombstone. |
| 174 | `private_workspace_invoices` | G | std | Detached in `rdb 0322` (standing owner rule `f872a556`) so paid invoices outlive purge for statutory bookkeeping. Per **D8**, retain paid invoices unchanged (delete to `0` if none): the workspace id, month, currency, head count, seat, VM and total amounts, and the issue, due, paid, reminder and creation dates; no person, address or key. |
| 175 | `workspace_cancellations` | G | std | Cancellation tombstone (`rdb 0319`/`0322`). Per **D8**, keep one minimal tombstone when paid invoices/checkouts are retained so `<WS>` cannot be re-claimed; delete to `0` otherwise. |

*(Count check: `131 + 25 + 6 + 13 = 175` `tenant_id` tables — 100% of `public` tables carrying `tenant_id` on `412daa987c`.)*

### 2.2 PostgreSQL — Non-`tenant_id` Tables, Cross-Workspace References, and `personal` Schema

Beyond the 175 `tenant_id` tables, `public` holds 45 non-`tenant_id` application tables (plus `spool_schema_migrations`, 221 total) and `personal` holds **9** tables (5 workspace-referencing below; 4 non-workspace-keyed: `personal.contact_photos`, `personal.contacts`, `personal.note_items`, `personal.settings`). Every indirect and cross-workspace reference is classified here:

| Schema.Table | Column(s) | FK / Relationship | RLS | Handling in `do_spl_workspace_delete` |
|---|---|---|---|---|
| `public.public_export_workspace` | `workspace_id` | **`NO ACTION` FK to `tenants` (BLOCKS `DELETE FROM tenants`!)** | `operator_scope` | **Phase A (before `tenants`)**: after Phase 4 purges `053` public/staging exports, `DELETE FROM public_export_workspace WHERE workspace_id = $1`. |
| `public.channel_move_redirects` | `src_tenant_id`, `dst_tenant_id` | **`CASCADE` FK to `tenants` on BOTH columns** (`0249:89`) | `operator_scope` | Auto-cascaded in Phase B. **Cross-workspace impact (stated explicitly):** if `<WS>` previously moved a channel *out* to another workspace `X`, deleting `<WS>` cascades and removes those old-URL redirect rows (`src_tenant_id = <WS>` -> `dst_tenant_id = X`). Because `<WS>.<fqdn>` is deprovisioned in Phase 6 (D3), old `<WS>` URLs are unreachable anyway, so cascading them is accepted and Phase 1 prints their count before `DRY_RUN=0`. |
| `public.cost_allocations` | `workspace_id` | `CASCADE` FK to `tenants` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.cost_splits` | `workspace_id` | `CASCADE` FK to `tenants` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.cost_view_rules` | `workspace_id` | `CASCADE` FK to `tenants` | `operator_scope` | Auto-cascaded in Phase B; verified `0` in re-count. |
| `public.fleet_token_burn_events` | `work_tenant` | None | `operator_scope` | **Phase A**: `DELETE FROM fleet_token_burn_events WHERE work_tenant = $1`; verified `0`. |
| `public.fleet_token_burn_daily` | `work_tenant` | None | `operator_scope` | **Phase A**: `DELETE FROM fleet_token_burn_daily WHERE work_tenant = $1`; verified `0`. |
| `public.human_pending_emails` | `added_in` | None | None | **Phase A**: `DELETE FROM human_pending_emails WHERE added_in = $1`; verified `0`. |
| `public.scheduled_tasks` (instance tasks, `tenant_id IS NULL`) | `instance_tenants text[]` (`0331:66`) | None (`{}` means **every workspace**) | `operator_scope` | **CRITICAL GUARD (Phase A):** Never run a bare `array_remove(instance_tenants, $1)` on a 1-element list `ARRAY[$1]`, because `{}` widens the task to **every workspace on the instance**! For instance tasks where `instance_tenants = ARRAY[$1]` (sole target), **delete** the task (`DELETE FROM scheduled_tasks WHERE tenant_id IS NULL AND instance_tenants = ARRAY[$1]`); for tasks with `cardinality(instance_tenants) > 1` containing `$1`, remove `$1` via `array_remove`. Verified `0` references to `$1` in `instance_tenants` in Phase 8. |
| `public.issue_discussions` (other workspaces' rows) | `origin_tenant` (`0271:14`) | None (another workspace's issue linked to a `<WS>` topic) | `operator_scope` | **Phase A**: delete cross-workspace rows where `origin_tenant = $1 AND tenant_id <> $1`; for any issue in another workspace left with 0 links, relink it to that workspace's default backlog topic (`issue_discussion_default(tenant_id)`) in the same tx so `issue_discussions_keep_one` stays satisfied. Verified `0` rows with `origin_tenant = $1`. |
| `public.release_notes` (other workspaces' rows) | `issue_tenant` (`0261:26`) | None (another workspace's commit row pointing at `<WS>` issue keys) | `operator_scope` | **Phase A**: `UPDATE release_notes SET issue_tenant = NULL, issue_keys = '{}' WHERE issue_tenant = $1 AND tenant_id <> $1` (clears dangling link without deleting the other workspace's release note). Verified `0`. |
| `public.channel_move_journal` (other workspaces' rows) | `src_tenant_id` (`0249:54`) | None (provenance on destination workspace) | `operator_scope` | Kept intact on the destination workspace (holds move ID and slug metadata only, no `<WS>` content; `ck_channel_move_journal_src` requires non-null valid slug). Reported in Phase 1 as `CROSS-WS-PROVENANCE` (excluded from 0-count). |
| `public.operator_audit` & `public.workspace_cancellations` (other workspaces' rows) | `actor_tenant` (`0115:41`, `0319:36`) | None (the operator workspace that acted on another tenant) | `operator_scope` | Kept intact (always the operator workspace `t1` in practice; Phase 1 pre-flight verifies `0` rows on other tenants with `actor_tenant = <WS>`). |
| `public.fleet_asks` & `public.fleet_lanes` (under operator tenant `t1`) | `topic`, `discussion`, `summary` | None (owned by `t1`) | `operator_scope` | **Phase 2 pre-flight**: check for any live/queued ask or lane under `t1` targeting `<WS>` topics; refuse if an active lane is running for `<WS>` until drained/cancelled. |
| `public.human_events` & `public.system_events` | `path`/`route`, `message`/`origin_ref` | None (operational/diagnostic logs) | None | May contain `<WS>` slug in request paths or operational event text; `system_events` is kept intact (no customer content, ages out per operational retention), while `human_events` rows for solo-workspace `humans` accounts cascade on `DELETE FROM humans` per **D10** (`0045_human_events.sql:22`) and other rows are kept intact. |
| `personal.hours_receipts` | `workspace_id` | None (`person_id` FK `public.humans` `CASCADE`) | `person_scope` ONLY | Member's personal receipt copy (`rdb 0168`). **D10**: cascaded if solo-workspace account; deleted for `workspace_id = <WS>` if multi-workspace account. |
| `personal.receipt_due` | `workspace_id` | None (`person_id` FK `public.humans` `CASCADE`) | `person_scope` ONLY | Scheduled receipt deletion queue (`rdb 0168`). **D10**: cascaded if solo-workspace account; deleted for `workspace_id = <WS>` if multi-workspace account. |
| `personal.note_links` | `workspace_id` | None (`person_id` FK `public.humans` `CASCADE`) | `person_scope` ONLY | Links from a person's private note to a workspace item (`rdb 0225`). **D10**: cascaded if solo-workspace account; deleted for `workspace_id = <WS>` if multi-workspace account. |
| `personal.notes` | `ask_workspace_id` | None (`person_id` FK `public.humans` `CASCADE`) | `person_scope` ONLY | Provenance of an agent-created personal note (`rdb 0288`). **D10**: cascaded (with `personal.note_items` and `personal.note_links`) if solo-workspace account; `ask_workspace_id` cleared to `NULL` if multi-workspace account. |
| `personal.profile` | `primary_workspace_id` | None (`person_id` FK `public.humans` `CASCADE`) | `person_scope` ONLY | User's default landing workspace (`rdb 0292`). **D10**: cascaded if solo-workspace account; `SET NULL` where equal to `<WS>` if multi-workspace account. |

**Hub-wide person tables (`humans`, `human_identities`, `human_keys`, `human_links`, `human_events`, `password_credentials`, `email_verification_tokens`, `password_reset_tokens`, `session_revocations`, `hub_use_minutes`) and `personal.*` (Decision D10):**

- **Which accounts count as "only this workspace":** A `human_id` in `tenant_memberships` for `<WS>` (`0006_users_and_memberships.sql:45`) counts as solo-workspace iff it has **zero** `tenant_memberships` rows for any `tenant_id <> <WS>` (including `t1` / `system`).
- **How a solo-workspace account and its personal notes are handled:** In Phase 5A (before `DELETE FROM tenants` cascades `tenant_memberships`), collect `solo_human_ids` for `<WS>`. In Phase 5C (after `DELETE FROM tenants`), execute `DELETE FROM humans WHERE human_id = ANY($1)`. Because every `personal.*` table declares `person_id text NOT NULL REFERENCES public.humans (human_id) ON DELETE CASCADE` (`0168_personal_realm.sql:81,92,102,122`, `0225_personal_notes.sql:28,42,54`, `0226_contacts.sql:63`, `0265_contacts_import.sql:40`), deleting the `humans` row atomically deletes all `personal.notes`, `personal.note_items`, `personal.note_links`, `personal.hours_receipts`, `personal.receipt_due`, `personal.profile`, `personal.settings`, `personal.contacts`, and `personal.contact_photos` for that account, along with all `humans`-referencing auth/identity rows (`0006_users_and_memberships.sql:33`, `0018_human_keys.sql:19`, `0045_human_events.sql:22`, `0088_member_clones.sql:35`, `0148_session_revocations.sql:24`, `0167_human_pending_emails.sql:29`, `0169_embed_channel_scope.sql:89`, `0217_google_calendar.sql:20`, `0278_note_to_self.sql:39-40` including `linked_human_id` rows of other people) and nulls `tenant_invites.accepted_by` (`0006_users_and_memberships.sql:65`) and `invite_provenance` (`0084_invite_provenance.sql:29`).
- **What has no key to `humans`:** `password_credentials` (`0009`, keyed by the sign-in address) and `hub_use_minutes` (`0289`) are deleted for `solo_human_ids` just before the `humans` row. The credential is found through `human_identities`: by the account's own `password` identity, or by a **verified** address of the account that no account that stays holds; an address alone, unverified, takes nobody's login. `email_verification_tokens` and `password_reset_tokens` cascade from the credential. `native_login_failures` (`0311`) is left to its own pruning: every new failure deletes the rows past the lockout window. The catalogue gate (`workspacedel`) fails on a hub-wide table with a `human_id` or `subject` column that neither cascades nor is listed.
- **Multi-workspace accounts:** Any `human_id` with membership in at least one other workspace keeps its `humans` row and `personal.notes`; a narrow `SECURITY DEFINER` helper clears `personal.profile.primary_workspace_id = NULL` and `personal.notes.ask_workspace_id = NULL` where equal to `<WS>`, and deletes dangling `personal.note_links`, `personal.hours_receipts`, and `personal.receipt_due` rows where `workspace_id = <WS>`.

### 2.3 Solving Operator-Blind RLS on Counts (`spool_workspace_counter` via `0307` `ALTER POLICY`)

Because 11 `tenant_id` tables (`workspace_vendor_keys`, 4 `netvisor_*` tables, 2 `tax_*` tables, and `restricted_to_human` rows in 4 `workspace_doc*` tables) return `0` under `app.rls_scope = 'operator'`, neither DRY-RUN nor RE-COUNT can trust raw `SELECT count(*)` in operator scope.

**Why a permissive `USING (true)` policy alone FAILS (proven by `c-289` probe, W1):** PostgreSQL evaluates `PERMISSIVE` policies with `OR` and then **`AND`s every `AS RESTRICTIVE` policy** (`TO public`). On `workspace_doc*` (`human_lock`), `netvisor_*` (`member_read`), and `tax_*` (`tax_read`), those policies are `AS RESTRICTIVE TO public`, so adding a permissive `CREATE POLICY workspace_counter_read ... TO spool_workspace_counter USING (true)` alone still filters out restricted, netvisor, and tax rows (`c-289` probe counted 1 of 2 docs).

Therefore Row B1 uses the **exact `0307_workspace_doc_asset_held.sql:73` mechanism**:

1. Create `NOLOGIN NOBYPASSRLS` role `spool_workspace_counter` (granted to the migrator role `WITH INHERIT FALSE, SET TRUE`) and `GRANT SELECT` on all `tenant_id` tables and indirect `public` tables.
2. Add a permissive `FOR SELECT TO spool_workspace_counter USING (true)` policy on `workspace_vendor_keys` (which has `tenant_scope` only and no restrictive policy) and on every RLS-enabled table that lacks one for `spool_workspace_counter` (so the permissive half passes for `spool_workspace_counter` without setting `app.rls_scope` or `app.tenant_id`).
3. **`ALTER POLICY` on ALL 10 restrictive SELECT/ALL policies** that block operator/counter reads, adding `OR current_user = 'spool_workspace_counter'`:
   - `workspace_doc`: `ALTER POLICY human_lock ON workspace_doc USING (current_user = 'spool_workspace_counter' OR restricted_to_human IS NULL OR restricted_to_human = NULLIF(current_setting('app.doc_human_id', true), ''))`
   - `workspace_doc_item`: `ALTER POLICY human_lock ON workspace_doc_item USING (current_user IN ('spool_doc_asset_reader', 'spool_workspace_counter') OR doc_id IN (SELECT d.id FROM workspace_doc d))`
   - `workspace_doc_media`: `ALTER POLICY human_lock ON workspace_doc_media USING (current_user = 'spool_workspace_counter' OR doc_id IN (SELECT d.id FROM workspace_doc d))`
   - `workspace_doc_rev_log`: `ALTER POLICY human_lock ON workspace_doc_rev_log USING (current_user = 'spool_workspace_counter' OR doc_id IN (SELECT d.id FROM workspace_doc d))`
   - `netvisor_settings`, `netvisor_snapshots`, `netvisor_forecast_items`, `netvisor_card_cost_lines`: `ALTER POLICY member_read ON <table> USING (current_user = 'spool_workspace_counter' OR <existing predicate>)`
   - `tax_snapshots`, `tax_documents`: `ALTER POLICY tax_read ON <table> USING (current_user = 'spool_workspace_counter' OR <existing predicate>)`
4. Define one `SECURITY DEFINER` function owned by `spool_workspace_counter` (`SET search_path = pg_catalog, public, pg_temp`), which clears scope GUCs (`SET LOCAL app.channel_scope = ''`, `app.member_id = ''`, `app.agent_id = ''`) so `channel_scope`/`member_scope`/`agent_scope` restrictive policies pass unconditionally, and executes ONLY `SELECT count(*)` per table:
   ```sql
   spool_workspace_table_counts(p_tenant text)
   RETURNS TABLE (schema_name text, table_name text, row_count bigint)
   ```
- **Security invariant:** Returns ONLY `(schema_name, table_name, row_count)` — **zero row content, zero secrets, zero PII**. Executable only by the runtime/operator role; `REVOKE ALL FROM PUBLIC`. Dynamic catalog discovery (`pg_class` + `pg_attribute`) iterates every `public` table with `tenant_id` plus the registered indirect tables (`public_export_workspace`, `channel_move_redirects`, `cost_allocations`, `cost_splits`, `cost_view_rules`, `fleet_token_burn_events`, `fleet_token_burn_daily`, `human_pending_emails`, `scheduled_tasks.instance_tenants`, `issue_discussions.origin_tenant`, `release_notes.issue_tenant`), so future migration tables are automatically counted.

### 2.4 File Blobs and GCS Buckets (All 10 Terraform GCS Bucket Resources Audited)

Every `google_storage_bucket` resource in `csi-spl-iac/src/terraform/` (`git grep -n 'resource "google_storage_bucket"' -- csi-spl-iac/src/terraform/` -> **10 resources**):

| # | Terraform Step / Resource | Bucket Purpose | Key Layout for `<WS>` | Versioning / Soft Delete | Handling in `do_spl_workspace_delete` |
|---:|---|---|---|---|---|
| 1 | `000-gcp-remote-bucket` (`tfstate`) | Terraform remote state for all steps | No customer data; state entries for `<WS>` in `019`/`025`/`052`/`062` | Versioning ON | State entries removed automatically by Terraform destroy in Phases 3 & 6; old state generations hold infra metadata only (out of scope for object purge). |
| 2 | `050-gcs-files` (`files`) | Shared hub attachments, uploads, tenant avatar copies (`internal/blob/blob.go:33,51`) | `t/<WS>/files/<sha256>` and `tmp/<WS>/<nonce>` | Versioning OFF; soft delete `7 d` (`604800s`) | **Phase 4**: list + count (DRY-RUN), delete every object under both prefixes, re-list = `0`. Hub-wide `avatars/<sha256>` is per-human and NOT touched. |
| 3 | `052-gcs-workspace-docs` (`workspace_docs`) | Dedicated per-workspace docs & Qto media bucket (`<bucket_prefix><WS>`) | Markdown docs, `tree.json`, `.history/`, `qto-assets/`, `qto-media/`, `.doctree/`, `backup/<yyyy-mm-dd>/` | **Versioning ON**; `force_destroy = false`; soft delete `7 d` | **Phase 4**: list + count live AND noncurrent generations (`gcloud storage ls -a`), delete ALL versions (`gcloud storage rm --recursive --all-versions`), re-count = `0`. **Phase 6**: Terraform destroys the empty bucket + IAM member (no soft-deleted objects survive bucket destruction). |
| 4 | `051-gcs-docs` (`docs`) | Shared repo docs + edit overlays (`04-hub-reader.tf:22`) | `.edits/<path>/<edit_id>.md` (only for `<WS>` rows in `repo_doc_edits`) | Versioning OFF; soft delete `7 d` | **Phase 4**: read `overlay_key` from `repo_doc_edits WHERE tenant_id = <WS>` before Phase 5, delete those exact keys, verify absent. Published repo docs untouched. |
| 5 | `053-gcs-public-dataset` (`public`) | Public clean-dataset exports (spec 091) | Published exports if `<WS>` is in `public_export_workspace` | Versioning OFF; `daily` 30 d / `stable` 365 d; soft delete `7 d` | **Phase 1 & Phase 4 (D1):** if `<WS>` is in `public_export_workspace` or has matching objects in `053` public bucket, count them in Phase 1, **delete every `<WS>` object in Phase 4** (and refresh `latest.json` if it pointed to a removed `<WS>` export), and re-count `0` in Phase 8 before removing `public_export_workspace` in Phase 5A. |
| 6 | `053-gcs-public-dataset` (`staging`, `04-staging-bucket.tf:11`) | Private daily export candidates & verifier verdicts (spec 091) | Staged candidate exports for `<WS>` | Versioning OFF; `ceil(candidate_ttl_hours/24)+1` d; soft delete `7 d` | **Phase 1 & Phase 4 (D1):** list, count, and **delete** any staged candidate objects for `<WS>` in `053` staging; verify `0` in Phase 8. |
| 7 | `054-gcs-blog-media` (`media`) | Shared blog images (spec 111) | None (not tenant-keyed) | Versioning OFF; soft delete `7 d` | Untouched. |
| 8 | `045-gcs-db-backups` (`db_backups`) | Daily `gcloud sql export sql` dumps | Whole-DB SQL dumps | Versioning OFF; `backup_max_age_days = 30`; soft delete `7 d` | Backup retention — §2.12 and **D7**. |
| 9 | `046-gcs-offsite-backups` (`offsite`) | Off-project copy in `csi-spl-bkp` (`do_spl_backup_offsite`) | `<env>/db/<dump>.sql.gz` AND `<env>/files/t/<WS>/files/*` | **Versioning ON**; `retention_days = 30` (blocks early delete!); `max_age_days = 90`; `noncurrent_max_age_days = 30`; soft delete `30 d` | Env SA has `objectCreator` + `legacyBucketReader` ONLY (cannot delete). Backup retention — §2.12 and **D7** (scheduled 30-day scrub via `do_spl_workspace_offsite_scrub`, row **B10**, using `gcloud storage rm --recursive --all-versions` and `ls -a` re-list). |
| 10 | `056-gcs-box-state` (`state`) | Nightly fleet box `tar.zst` state backups | Whole-box archive (may include shared-box `$SPOOL_ROOT` files) | Versioning OFF; `retention_days = 30`; soft delete `7 d` | Backup retention — §2.12 and **D7**. |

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
4. **`021-firebase-hosted-sites`**: Separate static websites (*"a site that is no spool workspace"*, `021-firebase-hosted-sites/03-firebase-sites.tf:2`), declared in cnf `steps.021-firebase-hosted-sites.sites` (`02-variables.tf:42-45`, using `ws-hidden-NN` placeholder for hidden sites).
   - **Discovery rule:** Phase 1 resolves cnf `steps.021-firebase-hosted-sites.sites` (through the private overlay) and matches any site entry whose `name` equals `<WS>` or whose `host` equals `<WS>.<fqdn>` (or `<sublabel>.<WS>.<fqdn>`).
   - **Teardown (D3):** Because `google_firebase_hosting_site.site` carries `lifecycle { prevent_destroy = true }` (`03-firebase-sites.tf:22`, Firebase permanently burns deleted site IDs), simply removing the custom domain leaves the site's content live on `<site_id>.web.app` / `<site_id>.firebaseapp.com`. Therefore, when a matching `021` site exists, Phase 6 MUST: (a) **disable/empty the live Firebase Hosting release** (e.g. `firebase hosting:disable --site <site_id>` via the env SA / Hosting REST API `sites.releases.create` with `type = SITE_DISABLE`) so `<site_id>.web.app` returns `404` immediately, and (b) destroy the `021` custom domain and DNS records in Terraform (removing the entry from `021` cnf; site ID resource stays retired or is removed from TF state without burning if desired).
5. **Database**: `tenant_hosts` row (`rdb 0015`).

**Teardown (Decision D3):** Phase 6 invokes `do_spl_tenant_host_deprovision` (strict `spl_th_destroy_allow` Terraform plan gate covering ONLY `052` bucket + IAM, `019` custom domain, and `025` `A`/`TXT` records), handles any matching `021` site as above, commits/pushes the rendered cnf removal, and deletes the final `tenant_hosts` row. Per §0.2 (`SPL-1874`), a hidden workspace's slug stays in the private overlay's `deny:` list / retired mapping so `do_check_dist_hygiene` continues guarding public git.

### 2.8 Boxes and Agent Seats (Specs 108, 158, 192)

- **Hub state:** `pins`, `pins_history`, `boxes`, `roster`, `agent_seats`, `agent_join_tokens`, `agent_id_aliases`, `agent_lifecycle_*`, `agent_model_reading`, `agent_sender_*`, `dedicated_agents`, `dm_agents`, `channel_box_pins`, `box_beats`, `box_facts`, `box_locks`, `box_lock_audit`, `box_operators`, `box_snapshots`, `box_stats`, `file_stream*`, `lane_console`, `workspace_kind_pauses`. Revoked and sockets closed in Phase 2; rows deleted in Phases 5B–5C.
- **Shared fleet boxes (spec 158):**
  - Stop the tenant's `spool hub-run` sidecar (`ENV=<env> TENANT_ID=<WS> DESK_ALL=1 DRY_RUN=0 ./run -a do_spl_desk_down`) on every fleet box (`fleet_desk_boxes` / `pins` box list).
  - Verify no live tmux lane on any fleet box is running for `<WS>` (`fleet_lanes` under `t1`); drain or stop it before proceeding.
  - Delete `<state_root>/desk/<WS>/` (spool dir, inbox/outbox/archive, cached `$SPOOL_ROOT/files/*`, retired agent dirs, box key) across every root returned by `spl_desk_roots` (`csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh:206`). Because `do_spl_desk_up_tenants` walks `spl_desk_glob "*/$box/spool"` (`spl-desk-up-tenants.func.sh:58`), removing the directory guarantees the reconcile cron never restarts a deleted workspace's sidecar.
- **Dedicated workspace boxes (spec 108, `do_spl_box_workspace_setup`):**
  - Stop all sidecars and agents running as `<prefix><WS>`.
  - Remove `<SPL_WS_BASE>/<WS>` (`spool/`, `state/`), remove `<SPL_WS_BASE>/claim`, and remove the dedicated OS user/group `<prefix><WS>` (new helper `do_spl_box_workspace_teardown`, row B6).

### 2.9 Workspace Own Git Repository (Spec 171, Decisions D5 & D9)

- **Hub DB:** `workspace_repos`, `software_projects`, `release_notes`, `estate_deploys`, `commit_human_time` (all cascade in Phase B; read `workspace_repos` before Phase 5).
- **Box-local checkouts/worktrees:** Read `workspace_repos.repo_slug` before Phase 5; on fleet boxes, check `$SPL_ORG_DIR/<repo_name>` and `$SPL_WT_ROOT/*` for clones/worktrees bound exclusively to that repo and remove them.
- **Remote GitHub repository (Decisions D5, D6, D9):**
  - **Hard "not shared" and protection checks (all 4 mandatory before `gh api -X DELETE repos/<owner>/<repo>`):**
    1. Refuse `csitea/csi-spl` or any protected/infrastructure repository.
    2. Refuse if `repo_slug` appears in `workspace_repos` for **any other `tenant_id <> <WS>`**.
    3. Refuse if `repo_slug` is referenced by `software_projects`, `release_notes`, or `estate_deploys` of **any other `tenant_id <> <WS>`**.
    4. Require `is_primary = true` (`0266_software_projects_workspace_repos.sql:58`) on `<WS>`'s `workspace_repos` row.
  - When all 4 checks pass (and `DELETE_REPO=1`), Phase 7 hard-deletes the remote GitHub repository (`gh api -X DELETE repos/<owner>/<repo>`) and verifies `gh api repos/<owner>/<repo>` returns `404`.

### 2.10 Private Workspace VMs (Spec 181)

- **Terraform step `062-gcp-workspace-vms` (`03-vm.tf`, `04-sa.tf`):**
  - `google_compute_instance.workspace["<WS>"]` (and its attached boot disk, `workspace=<WS>` label).
  - `google_service_account.workspace["<WS>"]` and its `["<WS>/<role>"]` IAM bindings.
  - Runtime map entry in `$SPL_VAR_APP_DIR/062-gcp-workspace-vms/<env>.workspace-vms.json`.
- **Teardown:** Phase 3 checks the runtime map; if `<WS>` has a VM, it runs `make do-tf-plan` and `make do-provision` in `tf-runner` through the exact destroy-only plan gate `_spl_pwc_plan_gate` (`spl-private-ws-cancel.func.sh:81`) — refusing any create, update, replace, or destroy of another tenant's resources — and removes `<WS>` from the runtime map.

### 2.11 Caches and Search Index (Spec 100)

- **No Redis or Memcached exists** (`git grep -iE '\bredis\b|\bmemcached\b' -- csi-spl-api csi-spl-iac csi-spl-cnf` -> `0 hits`).
- **Hub in-memory caches and live state (`internal/store/hotcache.go:38`, `internal/store/box_locks.go:261`, `internal/hub/server.go:384-420`, `cmd/spool/hub.go:423`):**
  - `store.Postgres.hot` (`tenants`, `pins`, `doors`, `defPrios`; `hotCacheTTL = 5s`): cleared immediately by `s.hot.forget()`.
  - `store.Postgres.locks` (5 s TTL): cleared immediately by `s.locks.forget()`.
  - **`blob.Cached` (`cmd/spool/hub.go:423`, `BlobCacheTTL = 10m`, `cmd/spool/timeouts.go:7`):** wraps the hub's shared `blob.Store`. Because Phase 4 purges GCS directly through `gcloud` rather than through the hub's `blob.Store`, cached bytes for `t/<WS>/files/*` stay in memory for up to `10m` unless explicitly evicted! Row B4 adds `ForgetPrefix(prefix string)` on `blob.Cached` and invokes it for `t/<WS>/` and `tmp/<WS>/` during `POST /v1/operator/workspaces/{id}/delete` (and drops `<WS>`'s handle from `s.o.WorkspaceDocs`).
  - `hub.Server`: `boxes`, `wui`, `sessions`, `tokens` (upload tokens), `locks`, `fileUsage` (`defaultFileUsageTTL = 1m`), `online`, `left`, `hosts`, `statusSwept`, `refreshes`, `relays`, `repoHooks`, `backfilling`.
  - **Eviction and multi-instance bound (N3):** Executing Phase 2 (`/freeze`) and Phase 5 (`/delete`) through the hub closes every box and WUI WebSocket for `<WS>`, drops upload tokens, clears every per-tenant map entry, evicts `blob.Cached` prefixes, and calls `s.hot.forget()` + `s.locks.forget()` immediately on the handling Cloud Run instance. On any second Cloud Run instance (e.g. during a revision roll), `hotCache` expires within `5 s` (`fileUsage` `1 m`, `blob.Cached` `10 m`), and open box WebSockets on that second instance stay connected until their next authenticated DB check or `hotCacheTTL` (`5 s`) expiry, after which every frame is rejected (`tenants.suspended_at` set / tenant gone).
- **Browser / CDN caches:** Hub answers `Cache-Control: private, no-cache` / `no-store` (`internal/hub/etag.go:127`); no shared CDN caches tenant data.
- **Search index (spec 100):** 100% inside PostgreSQL (`messages.search_tsv`, `workspace_doc.search_tsv`, `workspace_doc_item.search_tsv`, `calendar_events.search_tsv` stored generated columns + GIN indexes read via `spool_search_reader`). Zero external search engine; erased atomically in Phase 5 with 0 lag.

### 2.12 Audit / Usage Ledgers, External Links, and Backups / PITR Retention

- **Audit & usage ledgers:**
  - Erased with the workspace: `usage_events`, `cost_lines`, `cost_allocations`, `cost_splits`, `cost_view_rules`, `fleet_token_burn_events`, `fleet_token_burn_daily`, `workspace_events`, `workspace_use_minutes`, `demo_post_audit`, `sql_query_audit`, `workspace_vendor_key_audit`, `workspace_vendor_login_audit`, `box_lock_audit`, `file_stream_glob_audit`.
  - Retained (counts-only journal / statutory billing per **D8**): `workspace_deletion_journal` (§3.5, new), `operator_audit` (final counts-only `delete_workspace` entry), plus `private_workspace_invoices` / `payment_checkouts` / `workspace_cancellations` (only when `<WS>` has paid invoices or completed checkouts; deleted to `0` otherwise).
  - Global `system_events` (`0240`) and `human_events`: operational/diagnostic logs (may contain `<WS>` slug in free text or route path, no customer content); untouched.
- **External integrations (Decision D11 — cut links and tokens; leave what is in Google):**
  - `gcal_connections`: stop active Google Calendar push channels (`watch_channel_id`) before deleting tokens in Phase 5, and destroy any dedicated `072` Drive SA.
  - External Google Shared Drive files (spec 194) and customer calendars/contacts already copied to Google Drive or Calendar are **left untouched**.
- **Backups and PITR retention (measured from `csi-spl-cnf/csi-spl/{all,dev,prd}.env.yaml`, Terraform, and `csi-spl-orc`):**

| Backup layer | What it contains | Retention / soft delete | Max survival after live erase | Can `do_spl_workspace_delete` purge it immediately? |
|---|---|---|---|---|
| Cloud SQL automated backups + PITR (`040`) | Full hub DB + WAL | `retainedBackups = 7`, PITR enabled (`040/03-cloud-sql.tf:58`, `045/03-backups-bucket.tf:13`) | **~7 days** | No (Cloud SQL backups are instance-wide and opaque). |
| Daily logical DB dumps (`045-gcs-db-backups`) | Full hub `sql.gz` | `backup_max_age_days = 30` + GCS soft delete `7 d` (`all.env.yaml:241-242`) | **37 days** | Not without rewriting historical dumps; expires naturally per **D7** (replay-deleted on DR restore). |
| Off-project backups (`046-gcs-offsite-backups` in `csi-spl-bkp`) | `045` DB dumps + `050` files (`t/<WS>/files/*`) | **Versioning ON** (`03-offsite-bucket.tf:27`); `retention_days = 30` (`03-offsite-bucket.tf:31-32`), `max_age_days = 90`, `noncurrent_max_age_days = 30` (`03-offsite-bucket.tf:51`, `dev/prd.env.yaml`), soft delete `30 d` (`03-offsite-bucket.tf:36`, `2592000` s in `dev/prd.env.yaml`); env SA has `roles/storage.objectCreator` only (`03-offsite-bucket.tf:75`) | **~60 days** for `<WS>` files (30 d retention lock before scrub + 30 d GCS soft-delete recovery window, inaccessible to env SAs); 120–150 d for `045` DB dumps | **Per D7:** DB dumps expire naturally; a scheduled scrub action `do_spl_workspace_offsite_scrub` (row **B10**) runs as `csi-spl-bkp` SA once `offsite_scrub_due_at` (30 days post-delete) passes to delete `<env>/files/t/<WS>/*` and `<env>/files/tmp/<WS>/*` with `gcloud storage rm --recursive --all-versions` (so objects do not linger as noncurrent versions for another 30 d) and verify 0 via `gcloud storage ls -a`. |
| Shared files bucket soft delete (`050-gcs-files`) | Deleted `t/<WS>/files/*` | GCS soft delete `7 d` (`604800s`, `all.env.yaml:246`) | **7 days** | No (GCS soft-delete recovery window; inaccessible to hub/users). |
| Workspace docs bucket (`052-gcs-workspace-docs`) | Docs, media, daily `backup/` | Soft delete `7 d` while bucket exists | **0 days** once Terraform destroys the bucket | **Yes** — destroying the bucket drops soft-deleted objects immediately. |
| Box-state backups (`056-gcs-box-state`) | Nightly shared-box `tar.zst` | `retention_days = 30` + soft delete `7 d` (`all.env.yaml:318-319`) | **37 days** | No (whole-box archive; expires naturally per **D7**). |
| Local-hub backups (`do_spl_local_hub_backup`, N4) | Age-encrypted `pg_dump -Fc` on `lde`/self-hosted local hubs (`spl-local-hub-backup.func.sh:17`) | `LOCAL_HUB_BACKUP_KEEP = 14` daily dumps | **14 days** (local hub only) | Out of scope for cloud `dev`/`prd` deletions; age out on local hub schedule. |
| Cloud Logging (`pgaudit`, hub logs) | Operational logs (IDs/counts only, never message bodies or keys) | 30 days default | **30 days** | No customer content stored. |

**Definition of "deleted":** A workspace is **live-deleted** the instant Phase 8 verifies `0` live rows across all 175 `tenant_id` tables (outside **D8** paid-invoice/tombstone/journal rows), `0` indirect DB rows, `0` solo-workspace `humans`/`personal.*` rows (**D10**), `0` GCS objects (`050`/`051`/`052`/`053`), `052` bucket absent, DNS/Firebase host gone (`019`/`025` and any `021` site disabled), boxes/desks/VM/repo gone, and hub caches evicted. Existing DB/box backups expire naturally; **D7 off-site file scrub** deletes `<WS>` files from `046` after 30 days (`do_spl_workspace_offsite_scrub`); and **restore-tombstone invariant:** any disaster-recovery restore run (`do_spl_db_restore` / `wf 49`) MUST read `workspace_deletion_journal` (and `$SPL_VAR_APP_DIR/workspace-delete/journal.jsonl`) and re-delete every workspace deleted after the backup timestamp before serving traffic.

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
# @param DELETE_REPO (optional) - 1 (default): erase workspace-owned repo per D5/D9; 0: skip remote repo delete
# @param BOX_CLEANUP (optional) - 1 (default): stop desks and remove local desk dirs on fleet boxes; 0: skip box SSH
```

### 3.3 Safety Guards (Non-Bypassable, Enforced in BOTH Bash and Hub Go Code)

1. **Protected workspaces — ALWAYS refused (exit 2 in bash, `403 protected_workspace` in hub):**
   - Static hard-coded denylist: `t1`, `csitea`, `system`.
   - Dynamic DB/cnf/env checks: any tenant with `tenants.is_operator = true` (`rdb 0116`), cnf `steps.019-firebase-static-site.wui_default_tenant`, and the hub's `SPOOL_HUB_INSTANCE_ADMIN_WORKSPACE` (`internal/config/config.go:580`, default `t1`).
   - No `FORCE` or override flag exists for this guard.
   - Any spelling is the same id: the guard compares the trimmed, lower-case id on both sides, so `T1`, ` t1 `, `CSITEA` and ` system ` are refused as protected. An id that is not trimmed and lower case is then refused (store `ErrWorkspaceIDNotCanonical`) before any query, never rewritten and erased (SPL-9508 W2).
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
Phase 1  INVENTORY & PRE-FLIGHT (read-only, counts only — DRY_RUN=1 stops here and exits 0)
   │     • Hub GET /v1/operator/workspaces/{id}/delete-inventory
   │         - All 175 tenant_id tables + 11 indirect/cross-ws checks via spool_workspace_table_counts
   │         - Pre-flight refuses if another tenant references a custom rbac_roles row of <WS> (N5)
   │         - Reports channel_move_redirects count (src & dst) and cross-ws provenance counts
   │     • GCS object counts: 050 (t/<WS>/files/*, tmp/<WS>/*), 051 (.edits/*), 052 (live + noncurrent versions),
   │       053 public & staging (if <WS> exported)
   │     • Hosts/DNS/cnf: mapped_tenants, 052 workspaces, 019 custom domain, 025 A+TXT, matching 021 site
   │     • Boxes/desks/VM/repos: pins, fleet desk dirs, dedicated claims, 062 VM map, workspace_repos
   │
Phase 2  FREEZE & QUIESCE (eliminates Phase 4 -> Phase 6 write race, W4)
   │     • Hub POST /v1/operator/workspaces/{id}/freeze:
   │         - Sets tenants.suspended_at = now() (blocks all member HTTP/WS writes immediately)
   │         - Revokes all pins & open join tokens, sets box_join_enabled = false
   │         - Closes all box & WUI WebSockets, drops upload tokens, calls s.hot.forget()
   │     • Wait/note: wf 45 do_spl_wsdoc_backup skips tenants with suspended_at IS NOT NULL (row B6/B7),
   │       preventing backup/ re-population in 052 between Phase 4 and Phase 6
   │     • Check active fleet_lanes/fleet_asks targeting <WS> under t1 (refuse if live lane running)
   │     • Stop desk sidecars (do_spl_desk_down DESK_ALL=1) & remove <state_root>/desk/<WS>/ on fleet boxes;
   │       teardown dedicated box if any
   │     • Stop Google Calendar watch channels (best-effort)
   │
Phase 3  PRIVATE VM DESTROY (if <WS> is in 062 runtime map)
   │     • make do-tf-plan -> _spl_pwc_plan_gate (destroy-only for <WS>) -> make do-provision -> remove from map
   │
Phase 4  GCS OBJECT PURGE (D1, D2)
   │     • Delete 050: t/<WS>/files/* and tmp/<WS>/*
   │     • Delete 051: exact .edits/<path>/<edit_id>.md keys from repo_doc_edits
   │     • Delete 052: ALL live + noncurrent versions in gs://<bucket_prefix><WS> (--all-versions)
   │     • Delete 053: any <WS> export objects in public & staging buckets (refresh latest.json if affected)
   │     • Re-list all four -> must be 0 objects before proceeding
   │
Phase 5  POSTGRES ATOMIC ERASE + CACHE EVICTION (D2, D4, D5, D8, D10, D11)
   │     • Hub POST /v1/operator/workspaces/{id}/delete (one operator transaction):
   │         A. Pre-tenants:
   │            - Collect solo_human_ids (tenant_memberships for $1 with zero memberships in any tenant_id <> $1)
   │            - DELETE public_export_workspace, fleet_token_burn_events, fleet_token_burn_daily, human_pending_emails
   │            - scheduled_tasks (instance): DELETE where instance_tenants = ARRAY[$1]; array_remove where >1 entry
   │            - issue_discussions: DELETE cross-ws origin_tenant = $1 (relink sole-link issues to backlog)
   │            - release_notes: UPDATE issue_tenant = NULL, issue_keys = '{}' where issue_tenant = $1 AND tenant_id <> $1
   │            - Multi-ws personal.* cleanup (D10): clear primary_workspace_id/ask_workspace_id, delete dangling
   │              personal.note_links / personal.hours_receipts / personal.receipt_due for $1
   │         B. Root cascade: DELETE FROM tenants WHERE tenant_id = $1  (162 tenant_id + 4 indirect tables)
   │         C. Post-tenants: DELETE workspace_doc_gone, demo_post_audit (app.workspace_delete='on'),
   │            file_stream_glob_audit, lane_console, pins_history, repo_doc_author_notices,
   │            repo_doc_authors, repo_doc_edits;
   │            - Solo-ws accounts (D10): DELETE their password_credentials (mail tokens cascade) and
   │              hub_use_minutes, then DELETE FROM humans WHERE human_id = ANY($solo_human_ids)
   │              (cascades all personal.* notes/items/links/receipts/contacts/profile + auth/identity rows)
   │            - Billing/audit (D8): keep paid private_workspace_invoices / completed payment_checkouts +
   │              minimal workspace_cancellations tombstone if paid billing exists (else delete to 0);
   │              a kept payment_checkouts row loses the buyer's email, language, org and app codes, the
   │              claim hashes, the sealed key and the root public key
   │              delete historical operator_audit rows for $1
   │         D. Write workspace_deletion_journal row (counts only, offsite_scrub_due_at = now() + 30 days)
   │            + operator_audit ('delete_workspace')
   │     • Evict all hub in-memory caches (hot, locks, blob.Cached t/<WS>/ + tmp/<WS>/, WorkspaceDocs handle,
   │       fileUsage, online, relays)
   │
Phase 6  HOST, DNS, FIREBASE & 052 BUCKET DESTROY (D3)
   │     • do_spl_tenant_host_deprovision (052 bucket + IAM, 019 custom domain, 025 A+TXT; cnf commit pushed)
   │     • If a matching 021 site exists: disable/empty its Firebase Hosting release & destroy its custom domain + DNS
   │     • Delete final tenant_hosts row (status='removed' -> 0 rows)
   │     • Private overlay (SPL-1874): keep deleted slug in deny:/retired list so dist-hygiene keeps guarding public git
   │
Phase 7  OWN GIT REPO ERASE (D5, D9 — only if workspace_repos named a non-protected, unshared repo)
   │     • 4-part guard: refuse csitea/csi-spl, refuse any repo in another workspace's workspace_repos or
   │       software_projects/release_notes/estate_deploys, require is_primary = true
   │     • Remove box-local clones/worktrees; hard-delete remote via gh api -X DELETE repos/<owner>/<repo> & verify 404
   │
Phase 8  MANDATORY RE-COUNT TO 0 (Verification Gate)
         • Hub GET /v1/operator/workspaces/{id}/delete-verify -> assert 0 across all 175 tenant_id tables
           (excluding explicitly retained D8 paid-invoice/tombstone/journal rows, printed separately as RETAINED)
           + all indirect tables + 0 solo-workspace humans/personal.* remnants
         • Re-check 050 = 0, 051 .edits = 0, 052 bucket = 404 NotFound, 053 = 0, DNS = NXDOMAIN, 021 = disabled/404,
           062 VM = absent, desk dirs = absent, remote repo = 404 (if D9 deleted)
         • Update workspace_deletion_journal.after_counts & status='verified_zero'
         • Any non-zero count -> exit 3 naming exact leftover store/table (idempotent re-run resumes cleanly)
         • (Post-30d scheduled step, D7): do_spl_workspace_offsite_scrub (row B10) runs as csi-spl-bkp SA after
           offsite_scrub_due_at to delete gs://csi-spl-bkp-<env>/<env>/files/{t,tmp}/<WS>/** with --all-versions,
           re-lists all versions (gcloud storage ls -a) to 0, and sets offsite_scrubbed_at
```

*(Out-of-scope note for the owner of `do_spl_wsdoc_backup`: today `do_spl_wsdoc_backup` reads `workspace_doc` in operator scope and therefore skips `restricted_to_human` docs. That is unchanged by this spec and noted separately.)*

### 3.5 Deletion Journal (Counts Only, Zero Customer Content)

New table `workspace_deletion_journal` (row B1, no FK to `tenants`, `ENABLE` + `FORCE RLS`, `operator_scope` ONLY — never readable by any regular workspace):

```sql
CREATE TABLE IF NOT EXISTS workspace_deletion_journal (
    deletion_id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id            text        NOT NULL CHECK (length(tenant_id) BETWEEN 1 AND 64),
    env                  text        NOT NULL CHECK (env IN ('lde', 'dev', 'prd')),
    started_at           timestamptz NOT NULL DEFAULT now(),
    finished_at          timestamptz NULL,
    offsite_scrub_due_at timestamptz NULL,
    offsite_scrubbed_at  timestamptz NULL,
    actor                text        NOT NULL CHECK (length(actor) BETWEEN 1 AND 200),
    owner_go_msg_id      text        NOT NULL DEFAULT '',
    status               text        NOT NULL CHECK (status IN ('in_progress', 'verified_zero', 'incomplete')),
    before_counts        jsonb       NOT NULL DEFAULT '{}'::jsonb,
    after_counts         jsonb       NOT NULL DEFAULT '{}'::jsonb,
    stores_erased        jsonb       NOT NULL DEFAULT '{}'::jsonb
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
   - Multi-level Qto doc (root -> child -> grandchild `workspace_doc_item`) + a `restricted_to_human` doc (tests `RESTRICTIVE human_lock` + `spool_workspace_counter`) + `052` `qto-assets/`, `qto-media/`, `backup/` objects + an overwritten object producing a **noncurrent version** in `052`.
   - Fake vendor key in `workspace_vendor_keys` (`sk-test-0000` ciphertext) + `workspace_vendor_key_audit` (tests operator-blind RLS + append-only cascade).
   - One row each in `usage_events`, `hours_changes`, `sql_query_audit`, `demo_post_audit`, `marketing_post_events` (tests all `append_only` triggers).
   - One row in `fleet_token_burn_events` with `work_tenant = <id>` + one single-workspace instance `scheduled_tasks` row with `instance_tenants = ARRAY[<id>]`.
   - One row in `public_export_workspace` (tests the `NO ACTION` FK blocker).
   - One throwaway pinned box (`box-del-drill`) + local desk dir + live sidecar.
   - One `software_projects` + `workspace_repos` row pointing to a throwaway test repo (or stubbed remote check).
3. **Dry-run verification (`DRY_RUN=1`):** Assert EVERY seeded table and store appears with count `>= 1`, specifically proving `workspace_vendor_keys = 1`, `workspace_doc` counts BOTH normal and `restricted_to_human` docs, `052` counts noncurrent versions, and `050` counts both `t/` and `tmp/`.
4. **Live erase (`DRY_RUN=0 CONFIRM_TENANT_ID=e2e-del-<8hex>`):** Assert exit `0`, Phase 8 re-count = `0` across all 175 `tenant_id` tables + indirect tables + `050` + `051` + `052` (bucket `404`) + `053` + DNS (`NXDOMAIN`) + Firebase custom domain absent + local desk dir absent, AND verify a sibling dev workspace's counts are unchanged.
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

Every code row is small enough for one focused lane, lands with its unit/integration tests and explicit red controls (`developer-guide.md` §2.12.1), and follows dev-before-prd deployment.

| Row | Goal | Files (Create / Modify) | Tests | Red Controls (must be seen RED then GREEN) | Status |
|---|---|---|---|---|---|
| **B1** | Schema & counter role: `spool_workspace_counter` `NOLOGIN` role, permissive SELECT policies + **`ALTER POLICY` on all 10 restrictive SELECT/ALL policies** (`human_lock` x4, `member_read` x4, `tax_read` x2, `0307` pattern), `spool_workspace_table_counts(text)` `SECURITY DEFINER`, `workspace_deletion_journal` (with `offsite_scrub_due_at`/`offsite_scrubbed_at`), `demo_post_audit` `app.workspace_delete` gate, `operator_audit` `'delete_workspace'` action | New migration `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_delete.sql` (claim via `do_rdb_migration_next`), `csi-spl-rdb/src/sql/postgres/roles/runtime-grants.sql` | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_delete_schema_test.go` (real PG16) | (1) Seed 2 docs (1 normal, 1 `restricted_to_human`), 1 `workspace_vendor_keys`, 1 `netvisor_settings`, 1 `tax_snapshots`: (a) plain `operator_scope` `SELECT count(*)` reads `1/0/0/0` (RED); (b) a counter role with permissive `USING(true)` ONLY (without `ALTER POLICY` on restrictive policies) STILL reads `1/1/0/0` (RED); (c) with the `ALTER POLICY` terms, `spool_workspace_table_counts` reads `2/1/1/1` (GREEN). (2) Direct `DELETE FROM demo_post_audit` without `app.workspace_delete='on'` fails (RED), with it succeeds (GREEN). | Built, in review (SPL-8979, rdb `0414_workspace_delete.sql`; 14 restrictive policies on the tree, not 10: rdb 0391, 0407 and 0410 added `human_lock` x3 and `owner_scope` on `saved_views`) |
| **B2** | Compile + Postgres catalogue gate covering every `tenant_id` table & indirect table | `csi-spl-api/src/go/spool-hub-api/internal/workspacedel/catalogue.go`, `catalogue_test.go` | `go test ./internal/workspacedel/...` under `hub-pg.tst.sh` | Plant an unclassified `CREATE TABLE scratch_unmapped (tenant_id text)` in test tx -> `TestCatalogueCoversEveryTenantTable` fails naming `scratch_unmapped` (RED); classifying it passes (GREEN). | Built, in review (SPL-9507; 190 `tenant_id` tables on the tree, not 175) |
| **B3** | Store inventory, freeze (`suspended_at`), atomic 3-phase erase (incl. `scheduled_tasks.instance_tenants` guard, cross-ws `issue_discussions`/`release_notes`, N5 `rbac_roles` pre-flight, **D8** paid-invoice/tombstone rule, **D10** solo-`humans` + `personal.*` cascade & multi-ws cleanup), protected-tenant guard, cache forget, and verify | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_delete.go`, `workspace_delete_test.go`, `operator_scope_test.go` (register new `asOperator` callers) | `TestWorkspaceDeleteInventory`, `TestWorkspaceDeleteAtomic`, `TestWorkspaceDeleteProtected`, `TestWorkspaceDeletePreservesSibling` (Memory + PG16; includes 3-level `workspace_doc_item` invariant assertion) | (1) **Cross-workspace preservation (W5):** seed `wsA` and `wsB` across tables plus a solo `wsA` human (with `personal.notes`/`note_items`) and a shared `wsA`+`wsB` human (with `personal.notes` + `note_links`), delete `wsA`, assert `wsB` counts and shared human's `personal.notes` unchanged while solo human + its `personal.notes` are deleted (RED control: omit `WHERE tenant_id = $1` or delete shared human -> test catches `wsB` loss). (2) Plant removal of `workspace_doc_gone` post-delete -> verify fails with `workspace_doc_gone=1` (RED). (3) Plant removal of `public_export_workspace` pre-delete -> `DELETE FROM tenants` fails FK `23503` (RED). (4) Plant naive `array_remove` on 1-entry `scheduled_tasks.instance_tenants` -> test catches widening to `{}` (RED). (5) Plant bypass of `t1`/`csitea`/`system` guard -> test catches deletion attempt (RED). | Built, in review (SPL-9508; also rdb `0430_workspace_delete_personal.sql`, the two doors into `personal.*` for the D10 counts and cleanup, and a delete-only policy on `public_export_workspace`) |
| **B4** | Hub operator HTTP endpoints (`/delete-inventory`, `/freeze`, `/delete`, `/delete-verify`), socket eviction, and `blob.Cached.ForgetPrefix` | `csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_delete.go`, `workspace_delete_test.go`, `internal/blob/cached.go` (`ForgetPrefix`), `server.go` (`closeTenantWUI`, `dropTenantTokens`), `openapi.json` | `TestHandleWorkspaceDeleteAuth`, `TestHandleWorkspaceDeleteMismatch`, `TestHandleWorkspaceDeleteEvictsSocketsAndBlobCache` | (1) Non-operator caller -> `401`/`403` (RED control: disable `operatorAuth` -> test catches `200`). (2) Mismatched `confirm_workspace_id` -> `400`. (3) Open box + WUI WebSockets close on `/freeze` and `/delete` (RED control: skip close -> test catches open socket). (4) Warm `blob.Cached` entry for `t/<WS>/files/<sha>` evicted on `/delete` (RED control: skip `ForgetPrefix` -> stale bytes still served from cache). | Built, in review (SPL-9509; `/freeze` takes the same body as `/delete`, and the hub itself asks for `owner_go` on every env but `lde` and `dev`) |
| **B5** | GCS inventory, purge (`050`, `051` `.edits/`, `052` `--all-versions`, `053` public + staging), and 0-object re-count | `csi-spl-orc/lib/bash/funcs/spl-workspace-gcs-purge.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-gcs-purge.tst.sh` | Stubbed `gcloud storage` suite covering `050`, `051`, `052` live + noncurrent versions, `053` public + staging | (1) Plant a foreign-tenant key (`t/other/files/abc`) in delete list -> guard refuses (RED). (2) Plant a lingering noncurrent object version in `052` -> re-count exits non-zero (RED). (3) Plant an unpurged `<WS>` object in `053` public/staging -> re-count exits non-zero (RED). | Built, in review (SPL-9510) |
| **B6** | Box/desk cleanup, dedicated box teardown, `do_spl_wsdoc_backup` skip-suspended guard (W4), host deprovision wrap + `021` release disable/empty, `062` VM destroy reuse, guarded remote GitHub repo erase (**D9** 4-part "not shared" check + `gh api -X DELETE`) | `csi-spl-orc/src/bash/run/spl-box-workspace-teardown.func.sh`, `csi-spl-orc/lib/bash/funcs/spl-workspace-delete-stores.func.sh`, `csi-spl-orc/src/bash/run/spl-wsdoc-backup.func.sh` (`suspended_at IS NULL` filter), tests `spl-box-workspace-teardown.tst.sh`, `spl-workspace-delete-stores.tst.sh`, `spl-wsdoc-backup.tst.sh` | Stubbed `ssh`/`tf-runner`/`gh`/`firebase`/desk-dir tests | (1) Plant `csitea/csi-spl` or a repo shared with another workspace in `workspace_repos` -> "not shared" guard refuses before `gh api -X DELETE` (RED). (2) Plant another tenant's TF address in `062`/`052`/`019`/`025` plan -> plan gate refuses (RED). (3) Plant a suspended workspace into `do_spl_wsdoc_backup` -> backup skips it (RED control: drop `suspended_at IS NULL` -> backup writes into `052`). (4) Plant leftover `<state_root>/desk/<WS>` dir -> verify fails (RED). | Built, in review |
| **B7** | Main orchestrator action `do_spl_workspace_delete` | `csi-spl-orc/src/bash/run/spl-workspace-delete.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-delete.tst.sh`, `csi-spl-doc/doc/md/` runbook update | Full end-to-end bash test suite with stubbed hub/gcloud/tf/boxes | (1) Plant mutation under `DRY_RUN=1` -> test catches call (RED). (2) Plant `ENV=prd DRY_RUN=0` without `OWNER_GO` -> refused (RED). (3) Plant `TENANT_ID=t1` / `csitea` / `system` -> refused (RED). (4) Plant non-zero re-count in Phase 8 -> exits `3` (RED). | Built, in review (SPL-9512; runbook `csi-spl-doc/doc/md/runbook-workspace-delete.md`) |
| **B8** | Dev drill seeder & live `dev` drill execution (`e2e-del-*`) | `csi-spl-orc/src/bash/run/spl-workspace-delete-drill-seed.func.sh`, `spl-workspace-delete-drill-seed.tst.sh` | Live `dev` drill: seed -> `DRY_RUN=1` (>=1 everywhere) -> `DRY_RUN=0` -> re-count `0` everywhere + sibling intact + negative controls | Seeder refuses `ENV=prd` unconditionally (RED control: test calls with `ENV=prd` -> refused). | Seeder built, in review; the live `dev` drill has not run (SPL-9513) |
| **B9** | Production first target (`<target-workspace>`) — owner-gated ops execution | No code changes (ops runbook execution only) | `DRY_RUN=1` on `prd` -> owner explicit `GO` -> `DRY_RUN=0` -> Phase 8 `verified_zero` | No code red control (ops execution row); Phase 8 verification gate halts with exit `3` on any non-zero store count. | Planned |
| **B10** | 30-day off-site `046` file scrub (**D7**): scheduled action running as `csi-spl-bkp` SA when `now() >= offsite_scrub_due_at`, deleting `gs://csi-spl-bkp-<env>/<env>/files/{t,tmp}/<WS>/**` with `--all-versions`, re-listing with `ls -a` (all versions) to `0`, and marking `offsite_scrubbed_at` | `csi-spl-orc/src/bash/run/spl-workspace-offsite-scrub.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-offsite-scrub.tst.sh`, daily schedule in `csi-spl-orc` / workflow | Stubbed `gcloud storage` + journal fixture covering due (<30 d skipped, >=30 d scrubbed with `--all-versions`), `DRY_RUN=1`, and re-list (`ls -a`) to 0 | (1) Plant a workspace deleted <30 days ago (`offsite_scrub_due_at` in future) -> scrub skips it without `storage rm` (RED control: drop due-date check -> premature delete attempted). (2) Plant a lingering live or noncurrent object version in `046` after `storage rm` (e.g., plain `rm` without `--all-versions` leaving a noncurrent version) -> re-list (`ls -a`) fails non-zero and does NOT set `offsite_scrubbed_at` (RED). | Built, in review (SPL-9846). The daily schedule is the row `workspace-offsite-scrub` of `csi-spl-orc/cnf/box-crons/box-crons.manifest`, for a box with the role `offsite-scrub`. It runs for `dev` only since the owner's go (`HUM-10`, 2026-12-29, msg `0ca3eea3`): the fixed list `SCRUB_ENVS` in `workspace-offsite-scrub-cron.sh`, which only a commit changes. `prd` waits for a new go after the first real erase, due on `dev` on or after 2027-01-27. Versions are deleted one by one as `<url>#<generation>`, which is what `--all-versions` lists. A workspace id that is in use again is refused, never erased |

---

## 6. Resolved Owner Questions (Now Decisions D7..D11 in §0.3)

All five open questions from v0.2 (`Q1`–`Q5`) were answered by the owner in poll form `4718b747-ef32-492a-a489-ecdd9c75d4f0` (answer msg `9d107262-c713-4feb-bff3-385c59494913`, `HUM-10`, `t1` `c9b7c495`, `2026-12-21T16:33Z`) and are recorded verbatim as **D7..D11** in §0.3. Zero open owner questions remain.

<!-- version: 0.3.0 · updated: 2026-12-22 · last-edit: 2026-12-22T01:05:00Z -->
