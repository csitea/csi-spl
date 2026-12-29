# Spec 214: Copy a whole workspace into another workspace

**Status**: Planned, nothing built. **Issue**: SPL-9014 (epic SPL-2151). Rewritten 2026-12-30 after three review FAILs.
**Builds on**: [spec 114](../114-workspace-doc-privacy-sharing/spec.md) (private documents) and [spec 169](../169-channel-workspace-move/spec.md) section 7. The working example is the channel copy, `store/channel_copy_apply_postgres.go` ("the channel copy" below; `store/`, `hub/` and `channelmove/` are under `csi-spl-api/src/go/spool-hub-api/internal/`). `<SRC>` is copied into `<DST>`.

## 1. The owner's words (HUM-10, t1 topic `4c402f82-75c7-4eec-98c2-9000ebc4e7d7`)

| msg | text |
|---|---|
| `65a0eb28` | "I want to be able to complete copy the data from one workspace to another , in case I do have access to both the src and the target repository" |
| `c0ab5844`, on "What should the copy take? (pick any)" | "EVERYTHING" (offered: channels, topics and messages; issues, epics and comments; Qto documents and assets; workspace settings, tags and saved views; members and roles) |
| `842d448b`, on "Into what target?" | "into any workspace which does not have the same channel name" |
| `6e227e15` | "and by data I mean firstc complete the channels copying - aka topics and msgs , and than issues" |

It is a copy: `<SRC>` keeps every row and file. The only thing written there is one audit event (section 8).

## 2. Who may copy

- A signed-in human who is an admin of **both** workspaces: `s.access` (`hub/rbac.go`) succeeds for each, with `a.TenantOwner || a.Has(rbac.Admin)`. An act-as clone (`readerIsActAsClone`) and a `demo_user` are refused.
- Missing standing in either one, or an unknown workspace: `403 forbidden`, the same answer in each case, so it does not tell whether the workspace exists. `<SRC>` = `<DST>`: `400 same_workspace`.
- Only after that check does the store run in operator scope (`saved_views` needs `app.view_owner` instead, rdb `0407`).

## 3. Target rule: one channel-name clash refuses the whole copy

1. Take the channels of `<SRC>` without the defaults (`DefaultChannels` in `store/channels.go`: every workspace has them; their topics go into the same default channel of `<DST>`).
2. Compare them with **all** channels of `<DST>`, archived ones included: an archived channel keeps its name (rdb `0092`).
3. A clash is an equal `lower(channel_id)` or an equal `lower(trim(name))`.
4. Any clash: `409 channel_name_clash`, with every clashing channel (`channel_id`, `name`, `dst_archived`), sorted. Nothing is written to `<DST>`'s data and no file is copied.

The check runs again inside the first write transaction, so a channel made after the dry run is caught too.

## 4. What is copied: rules, not a list by hand

The groups come from the schema: all 387 files of `csi-spl-rdb/src/sql/postgres/spool-hub/` at `cd97bc4329` applied to an empty PostgreSQL 16, then the queries of section 11. Result: 237 tables, **191 with a `tenant_id`**, 46 without. Each of the 191 stands once in 4.1, 4.2 or 4.3 (72 + 106 + 13). The build keeps this as a list in code with a gate like `channelmove/catalogue_test.go`: a new tenant table with no entry fails the build.

### 4.1 Copied (72 tables)

| Phase | Tables |
|---|---|
| 1 (22) | `channels` `channel_loops` `channel_loop_state` `messages` `message_revisions` `message_reactions` `message_kind_changes` `message_moderation` `message_answers` `message_labels` `message_tag_stamps` `issue_labels` `topic_labels` `topic_priorities` `topic_loops` `topic_pauses` `topic_tags` `topic_tag_links` `topic_tag_stamps` `read_marks` `flow_watches` `flow_events` |
| 2 (6) | `issues` `issue_events` `issue_opens` `issue_discussions` `issue_discussion_closes` `topic_pause_issues`; and the messages of issue discussions, with their child rows |
| 3 (44) | Qto: `workspace_doc` `workspace_doc_item` `workspace_doc_node` `workspace_doc_acl` `workspace_doc_rev_log` `workspace_doc_version` `workspace_doc_item_snap` `workspace_doc_media` `workspace_doc_translation` `workspace_doc_namespace` `workspace_doc_namespace_alias` `spec_sync_map`<br>Calendar, views, schedules: `calendar_events` `calendar_guests` `calendar_tags` `saved_views` `scheduled_tasks`<br>Hours: `hours_adjustments` `hours_changes` `hours_crews` `hours_crew_members` `hours_days` `hours_entries` `hours_entry_spans` `hours_holidays` `hours_jobs` `hours_minutes` `hours_ops` `hours_periods` `hours_plan` `hours_standard_days` `member_hourly_prices`<br>Marketing: `marketing_channels` `marketing_drafts` `marketing_posts` `marketing_post_events` `marketing_metric_definitions` `marketing_metric_samples`<br>Projects and rest: `software_projects` `repo_doc_authors` `repo_doc_author_notices` `repo_doc_edits` `shared_memory_lessons` `tenant_review_policy` |

Files: every `blob` in a copied message's `files` goes from `t/<src>/files/<sha256>` to `t/<dst>/files/<sha256>` (050 bucket); `qto-assets/<sha256>` and `qto-media/<old doc>/<file>` go to `<DST>`'s 052 bucket, the second under the new doc id.

### 4.2 Not copied (106 tables), by rule

A table is listed under the first rule that hits it.

| Rule | Why | Tables |
|---|---|---|
| **A. No `tenant_id`** (46, outside the 191) | The row is not a workspace's; `<DST>` already sees it. | for example `humans`, `rbac_permissions`, `activity_categories`, `cost_allocations`, `cost_splits`, `cost_view_rules` |
| **B. A unique key over the whole database with a natural value** (12) | `<SRC>` keeps its row, so a second one cannot exist. For `workspace_repos` it is `workspace_repos_slug_once` on `repo_slug` (rdb `0266`: each repo in exactly one workspace). **A repo attached to `<SRC>` stays there**; the result lists it. | `workspace_repos` `agent_join_tokens` `contacts_sync` `embed_customers` `embed_visitors` `estate_deploys` `hours_terminals` `member_clones` `payment_checkouts` `pins` `sql_query_audit` `workspace_orders` |
| **Box.** The row names a box or its desk (32) | A box belongs to `<SRC>`'s fleet and is trusted there only. | `agent_id_aliases` `agent_lifecycle_events` `agent_model_reading` `agent_seats` `auth_replica_audit` `auth_replica_boxes` `box_beats` `box_facts` `box_lock_audit` `box_locks` `box_operators` `box_revokes` `box_snapshots` `box_stats` `boxes` `channel_box_pins` `dedicated_agents` `dm_agents` `file_stream_folders` `file_stream_glob_audit` `file_stream_globs` `file_streams` `fleet_lanes` `fleet_leases` `lane_console` `pins_history` `roster` `workspace_kind_pauses` `workspace_vendor_key_audit` `workspace_vendor_key_boxes` `workspace_vendor_login_audit` `workspace_vendor_login_pending` |
| **Secret.** A sealed value, token or hash column (5) | A credential is given to one workspace. | `auth_replica_blobs` `gcal_connections` `hours_member_pins` `marketing_channel_tokens` `workspace_vendor_keys` |
| **C. A parent that is not copied** (4) | The foreign key (first two), or `repo_slug` of a repo that stays in `<SRC>` (last two). | `file_stream_lines` `gcal_event_map` `commit_human_time` `release_notes` |
| **E. Only a work order** (3) | A copy would start `<SRC>`'s work a second time (section 6). | `drive_uploads` `fleet_asks` `topic_free_requests` |
| **Recomputed** (6) | The insert triggers and the issue counter write `<DST>`'s own. | `issue_counters` `message_period_counts` `tenant_change_stamps` `topic_head_parts` `topic_head_tenants` `topic_heads` |
| **By judgment: fleet set-up** (9) | It steers `<SRC>`'s boxes and vendors. | `agent_lifecycle_config` `agent_sender_allow` `agent_sender_lists` `od_pool` `tenant_agent_caps` `tenant_agent_model` `tenant_agent_split_kind` `workspace_vendor_key_settings` `workspace_vendor_login_labels` |
| **By judgment: plan, bill and use** (11) | A contract or a quota of `<SRC>`. | `cost_lines` `demo_bans` `price_plan_lines` `price_plans` `private_workspace_invoices` `quota_counts` `tenant_hosts` `tenant_seat_periods` `token_budgets` `usage_events` `workspace_cancellations` |
| **By judgment: private finance** (8) | Bank, tax and income data of a person or a firm. | `account_transactions` `income_invoices` `netvisor_card_cost_lines` `netvisor_forecast_items` `netvisor_settings` `netvisor_snapshots` `tax_documents` `tax_snapshots` |
| **By judgment: audit, history, presence** (16) | It says what happened in `<SRC>`; in `<DST>` it would be false. | `channel_move_journal` `channel_move_steps` `demo_post_audit` `drive_upload_events` `human_status` `member_activity` `message_revocations` `operator_audit` `scheduled_task_runs` `topic_loop_runs` `workspace_deletion_journal` `workspace_doc_gone` `workspace_events` `workspace_use_minutes` `wui_perf_samples` `wui_ui_feature_counts` |
| **A planned table** | `workspace_doc_share` (spec 114) is a consent between two workspaces. | not in the schema yet |

The four "by judgment" rows (44 tables) follow no query. They are this spec's reading of "EVERYTHING" as the person's data; the dry run prints their row counts, so the owner sees what stays behind.

### 4.3 Waits for the owner (13 tables)

| Question | Tables |
|---|---|
| Q1 | `tenants` (the settings columns; `<DST>`'s row exists, none is inserted) |
| Q2 | `tenant_memberships` `tenant_member_roles` `tenant_role_grants` `rbac_roles` `tenant_invites` `tenant_invite_roles` `channel_humans` `channel_invites` |
| Q4 | `deliveries` `delivery_live_acks` `fallback_deliveries` |
| Q5 | `channel_subscriptions` |

Q3 and Q6 are about columns of tables in 4.1. No phase is built while a question it needs is open.

## 5. Keys

### 5.1 New ids
- Every id that names one record gets a new value in one map, old to new, made for **all** phases before the first write: topic, message, doc, item, node, namespace, event, view, tag, loop, task, draft, post, marketing channel, edit. Sequence ids are drawn anew. `hours_jobs.job_id` and `hours_crews.crew_id` are text ids and get new ones too, as in the channel copy.
- Issues: lock `<DST>`'s `issue_counters` row, reserve N numbers after `last_number`, give them in `<SRC>`'s number order; `parent_number` follows the map. A number reserved by a failed copy stays unused.
- Composite text values are mapped by their parts: `read_marks.mark_key` and the hours targets (`ch:`, `t:`, `cal:`, `job:`).
- Text: old uuids, `/t/<uuid>` links on `<SRC>`'s host and `<SRC_PREFIX>-<n>` keys (whole word, copied issues only) are rewritten in message bodies and revisions, issue fields, calendar descriptions, and Qto titles, bodies and `attrs`. A link to something not copied stays as it is. `messages.copied_from` keeps the old message id.

### 5.2 D: a natural key `<DST>` may already hold
**The one rule: `<DST>`'s row stays as it is, `<SRC>`'s row is not written, and copied rows that point at it point at `<DST>`'s row. The dry run and the result list every skipped key.** So one clash never rolls a phase back.

It covers each copied table whose unique key has no new id in it: `calendar_tags` (by name) `hours_crew_members` (one open crew per worker) `hours_days` `hours_entries` `hours_entry_spans` `hours_holidays` `hours_minutes` `hours_ops` `hours_periods` `hours_plan` `hours_standard_days` `issue_labels` `marketing_channels` (platform and account) `marketing_posts` (source, once its channel is `<DST>`'s) `marketing_metric_definitions` `member_hourly_prices` `read_marks` (a default channel's mark) `repo_doc_authors` `repo_doc_author_notices` `saved_views` (owner and name) `shared_memory_lessons` `software_projects` (slug) `spec_sync_map` `tenant_review_policy` `topic_tags` (slug) `workspace_doc_namespace` (slug) `workspace_doc_namespace_alias`. The other copied tables of query D cannot clash: their key holds a new id or number, or a new `source_key` (section 6). `channels` is the exception: there a clash refuses the copy (section 3).

**One per workspace.** Where a partial unique index allows one marked row, `<DST>` keeps its mark:
- `software_projects`: a copied project gets `is_default = false` when `<DST>` has a default. It has no id to renew: its key is `(tenant_id, project_slug)`.
- Qto: `<SRC>`'s default namespace, and one whose slug `<DST>` has, maps to `<DST>`'s. Its tree goes under one new folder there named for `<SRC>`, placed with the same helpers as the channel copy (`placeDocNodes`), so no sibling title clashes and `lft` / `rgt` are `<DST>`'s own.

## 6. E: a copied row never starts work

Found with the two greps at the end of section 11: every `SKIP LOCKED` claim and every due-time read in `store/`. `contacts_sync` and `gcal_connections` are claimed too, and are already out in 4.2.

| Rows | Who would pick them up | Rule |
|---|---|---|
| `messages` | `PollMessageClaims`: `needs_peer`, not handled, free claim. The insert trigger `messages_claim_defaults` sets `needs_peer` **again**, so closing the values in the insert is not enough. | After the insert, in the same transaction, the channel copy's update: `needs_peer = false`, `claim_state = 'done'`, `handled_at` and `handled_how` filled (`no-reply:copied`), `responsible`, lock, offer, park and wait columns cleared. **An unanswered message to `peers` arrives as text, not as a question to `<DST>`'s agents.** |
| `marketing_posts` | `ClaimMarketingPosts`, `ClaimMetaMarketingPosts` | Rows in `scheduled` or `dispatching` are left out. |
| `marketing_channels` | auto-publish, expiry | Copied with `status = 'expired'`, `auto_publish = false`: its token is not copied, a person connects it again. |
| `repo_doc_edits` | `ClaimRepoDocEdits` | Rows in `queued` or `pushing` are left out. |
| `calendar_events` | `CalendarReminders`; Google sync of a `<DST>` member | As the channel copy: no `remind_at`, no stored reminders, `source_key = 'gcal:copied:<new id>'`. |
| `channel_loops`, `channel_loop_state`, `topic_loops`, `scheduled_tasks` | `ClaimDueChannelLoops`, `ClaimDueChannelLoopIdles`, `ClaimDueTopicLoops`, `ClaimDueTasks` | On or paused is Q6. In both cases no due time of `<SRC>` is carried, so nothing fires for a time that has passed. |

## 7. Run, dry run, repeat

- **Dry run is the default.** It does the checks of sections 2 and 3 and counts, read only: rows per table and phase, files and bytes, skipped keys (5.2), rows left out by rule (4.2, 6), attached repos. It writes nothing to either workspace's data.
- **Live run**: one job row (`workspace_copy_jobs`, a new table) holds the caller, both workspaces, the id maps and the phase reached. Each phase is one transaction in the owner's order: channels with topics and messages, then issues, then the rest.
- **Files first**: a phase copies its files before its rows, so no row names a missing file. A file already there with the same size and hash is skipped.
- **Failure**: the phase rolls back whole, earlier phases stay, and the same job goes on from there with the saved maps.
- **Repeat**: the same `idempotency_key` returns the stored result. A second job for the same pair while one runs is `409 copy_in_progress`. A new copy after a finished one meets section 3: `<DST>` now has the channel names.

## 8. Audit

`workspace_events` gets `workspace.copy.started`, `.phase_completed`, `.completed` or `.failed` in `<DST>`, and one `workspace.copy.completed` in `<SRC>`: caller, workspaces, job id, counts, never a body or a secret. A clash refusal is written in `<DST>` with the names. A `403` goes to the hub's log only: a stranger writes nothing into a workspace.

## 9. Test plan

On real PostgreSQL with row-level security on and a temporary file store. Each control below must turn its test red.

| # | Case | Expected | Red control |
|---|---|---|---|
| T1 | admin of both; of one only; member of both; clone; demo user; same workspace | 200; 403; 403; 403; 403; 400 | skip the `<DST>` check |
| T2 | clash by slug, by name in other case, by an archived channel; default channels in both | 409 with all names and 0 rows; no clash | filter archived channels out |
| T3 | the list in code against all tenant tables | each table once | remove one entry |
| T4 | a repo attached to `<SRC>` | the copy succeeds, the repo stays, the result names it | copy `workspace_repos`: duplicate key |
| T5 | `<DST>` has its own default software project, and one slug of `<SRC>` | one default, `<DST>`'s; its row unchanged; the slug listed as skipped | carry `is_default` |
| T6 | an unanswered message to `peers` | `PollMessageClaims` in `<DST>` returns nothing | drop the update after the insert |
| T7 | each other row of section 6 | its claim function returns nothing from the copy | carry the row as it is |
| T8 | each key of 5.2 already in `<DST>` | `<DST>`'s row unchanged, children point at it, key listed | plain insert |
| T9 | `<DST>` holds issues 1 to 3; a body with a topic link, an issue key and a doc link | issues from 4 on; every link opens in `<DST>`; no old id left in a rewritten column | skip the rewrite |
| T10 | rows in every table of 4.2 | 0 of them in `<DST>` | copy one of them |
| T11 | dry run; the same key twice; a failure in phase 2 | 0 writes; same result; phase 1 stays and the job goes on | new maps on resume |
| T12 | `<SRC>` before and after | equal, but for one event | none: a plain comparison |

## 10. Build rows

| Row | Scope | Done when |
|---|---|---|
| P0 | access, clash check, table list with its gate, job table, dry run, audit | T1, T2, T3 and the dry run of T11 green |
| P1 | channels, topics, messages, their files; needs Q2 to Q6 | T6, T8, T9 and T12 green for phase 1 |
| P2 | issues, epics, comments; needs Q2 to Q4 | T9 green for issues; parents and discussions kept |
| P3 | Qto, calendar, views, hours, marketing, projects, settings, members; needs Q1, Q2, Q6 | all of T1 to T12 green |

## 11. The queries

Run against the migrated scratch database; the result is the number after each arrow.

```sql
CREATE TEMP VIEW tt AS SELECT c.oid, c.relname::text AS r FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid
  WHERE c.relkind IN ('r','p') AND c.relnamespace = 'public'::regnamespace AND a.attname = 'tenant_id' AND NOT a.attisdropped;
CREATE TEMP VIEW ux AS SELECT tt.r, i.indexrelid::regclass::text AS ix, bool_or(a.attname = 'tenant_id') AS has_tenant,
    bool_or(a.atttypid IN ('uuid'::regtype, 'bigint'::regtype)) AS has_id
  FROM tt JOIN pg_index i ON i.indrelid = tt.oid AND i.indisunique
  JOIN pg_attribute a ON a.attrelid = tt.oid AND a.attnum = ANY (i.indkey::int2[]) GROUP BY 1, 2;
-- all: tables with a tenant_id -> 191
SELECT count(*) FROM tt;
-- A: tables without one -> 46
SELECT count(*) FROM pg_class WHERE relkind IN ('r','p') AND relnamespace = 'public'::regnamespace AND oid NOT IN (SELECT oid FROM tt);
-- B: natural keys over the whole database -> 15 indexes, 14 tables: the 12 of rule B, tenants (Q1), rbac_roles (Q2)
SELECT r, ix FROM ux WHERE NOT has_tenant AND NOT has_id;
-- Box: -> 39 tables, messages, pins (rule B) and the 4 of Q4 and Q5 among them
SELECT DISTINCT r FROM tt JOIN pg_attribute a ON a.attrelid = tt.oid AND a.attname IN ('box_id','box','agent_box','to_box');
-- Secret: -> 15 tables; those also hit by B or Box stand there, and tenants is Q1
SELECT DISTINCT r FROM tt JOIN pg_attribute a ON a.attrelid = tt.oid
  AND a.attname ~ '(sealed|ciphertext|token_hash|pin_hash|pubkey|sync_token)';
-- C: foreign keys between tenant tables, tenants itself left out -> 86; the 20 whose parent is in 4.2 have their child in 4.2 too
SELECT x.r AS child, y.r AS parent FROM pg_constraint k JOIN tt x ON x.oid = k.conrelid JOIN tt y ON y.oid = k.confrelid WHERE k.contype = 'f' AND y.r <> 'tenants';
-- C, repo_slug -> 4 tables: workspace_repos and estate_deploys (rule B), release_notes, commit_human_time
SELECT r FROM tt JOIN pg_attribute a ON a.attrelid = tt.oid AND a.attname = 'repo_slug';
-- D: natural keys inside a workspace -> 117 indexes, 109 tables, 35 of them copied (5.2)
SELECT r, ix FROM ux WHERE has_tenant AND NOT has_id;
```

E, from `csi-spl-api/src/go/spool-hub-api/internal/store`, tests left out: `git grep -lE 'SKIP LOCKED' -- . ':!*_test.go'` -> 14 files; `git grep -nE '(due_at|remind_at|next_attempt_at|next_try_at) *(<=|>=)' -- . ':!*_test.go'` -> 23 lines.

## 12. Open questions for the owner

Nothing in this spec answers them.

1. **Q1**: when `<DST>` already has a workspace setting, does it keep its own value or take `<SRC>`'s?
2. **Q2**: are `<SRC>`'s members, roles and open invites added to `<DST>`, or does `<DST>` keep only its own members?
3. **Q3**: do copied messages keep the signed envelope (`env`, `env_sig`), or is it cleared? (The channel copy clears the signature.)
4. **Q4**: are old delivery rows skipped, or copied? (Under either answer no `queued` row goes to a box again.)
5. **Q5**: are the agents' channel subscriptions copied, or skipped?
6. **Q6**: do copied loops and scheduled tasks start paused, or keep the state they had?

What the reviews and this rewrite found beside them, also open:

- **With Q2, custom roles**: `rbac_roles` has `role_id` alone as its key, so a custom role of `<SRC>` cannot exist in `<DST>` under the same id. If roles are carried, it needs a new id or a new key.
- **With Q2, rows of one person** (hours, read marks, saved views, drafts and the like): what happens to them when that person is not a member of `<DST>`?
- **With Q2, who reads a copied channel**: a created channel is shown only to the people in `channel_humans` (`visibleChannels`, `hub/view.go`). With no members carried, nobody sees it until someone is added.
- **Channels the caller is not in**: an admin does not see such a channel in `<SRC>` today. Does the copy take it?
- **Direct messages**: they are in `messages` but in no channel. Does "EVERYTHING" include two other people's?
