# Tasks: 210 Topic default dispatcher

Each task is sized as **one implementation lane** with its own tests.
Spec: [spec.md](spec.md) · Issue: `SPL-8488` · Epic: `SPL-2398`

## 1. `csi-spl-rdb` (Database schema & RLS)

- **T1.1 — Migration `NNNN_topic_default_dispatcher.sql`, backfill & RLS test**
  - **After:** none
  - Claim migration number with `DRY_RUN=0 ./run -a do_rdb_migration_next`.
  - Create `topic_default_dispatchers (tenant_id, task_id, seat_id, assigned_by, assigned_at, updated_at)` with `PRIMARY KEY (tenant_id, task_id)`, `FK` to `tenants`, `CHECK` on `assigned_by` (`'take', 'backfill', 'backstop', 'failover', 'manual'`), `tenant_scope` RLS (`tenant_id = NULLIF(current_setting('app.tenant_id', true), '')`) and `operator_scope` RLS (`current_setting('app.rls_scope', true) = 'operator'`, matching `0219_dedicated_agents.sql:106-113`); backfill active topics (non-archived topic card, non-archived/non-deleted channel, activity within `SWEEP_DAYS` per `spl-unanswered-sweep.func.sh:356`, at least one agent reply, no `dedicated_agents` row) from their first agent reply (`assigned_by = 'backfill'`).
  - **Tests:** `csi-spl-rdb/src/bash/tests/topic-default-dispatcher-rls.tst.sh` (verify PK, FK, RLS enforcement under runtime role), plus existing `TestRLSCoversEveryTenantTable` and `TestRLSControl` (`csi-spl-api/src/go/spool-hub-api/internal/store/rls_test.go`).

## 2. `csi-spl-api` (Store, API, Routing, Fallback, CLI)

- **T2.1 — Store methods & HTTP/box endpoints for `topic_default_dispatchers`**
  - **After:** T1.1
  - Add `TopicDefaultDispatcher` store interface + Postgres & memory store implementations (`GetTopicDefaultDispatcher`, `SetTopicDefaultDispatcher` with `if_unset` support).
  - Add `GET /v1/topics/{task_id}/default-dispatcher` and `PUT /v1/topics/{task_id}/default-dispatcher`, plus box frame & CLI `spool topic-dispatcher get|set`.
  - **Tests:** `csi-spl-api/src/go/spool-hub-api/internal/store/topic_default_dispatcher_test.go` (Postgres + memory store, `if_unset` race), `internal/hub/topic_default_dispatcher_test.go` (HTTP authz + frame).
- **T2.2 — Unaddressed classifier & channel delivery routing**
  - **After:** T2.1
  - Implement `IsUnaddressedPost(msg *msg.Message) bool` (no `to` agent/human, no `@agent` or bare `c-NNN` mention outside code blocks).
  - Update `routeChannel` / `recvAgents` (`internal/hub/channels.go`) to target only `default_dispatcher` when the post is unaddressed and `D` is online, or the dispatch lease holder when `D` is unset or down.
  - **Tests:** `internal/msg/unaddressed_test.go` (table-driven boundary cases: `@c-001`, bare `c-002`, code blocks, `@HUM-1`, plain text), `internal/hub/topic_dispatcher_routing_test.go` (addressed vs unaddressed, `D` online vs down vs unset).
- **T2.3 — Fallback targeting (`fallback.go`)**
  - **After:** T2.1
  - Resolve `taskID := esc.taskID; if taskID == "" { taskID = m.TaskID }` (matching `fallbackCanon` at `fallback.go:309-311`, since `escalation.taskID` at `fallback.go:227-234`, field `230-233`, is empty on immediate post-time fallback at `fallback()` `157-159`) and pass `taskID` from `fallbackPost` (`fallback.go:236`) into `fallbackPick` (`fallback.go:78-85`) so an unaddressed post checks `topic_default_dispatchers` first (delivering only to `D` if online), else the current dispatch lease holder, eliminating ~72-topic `SPL-7141` fallback storms. `fallbackInfo` (`fallback.go:406`), which is per-channel with no topic, passes `""` and keeps today's behaviour.
  - **Tests:** `internal/hub/fallback_topic_dispatcher_test.go` (unaddressed post with `D` online, `D` offline -> lease holder, addressed post unchanged).

## 3. `csi-spl-orc` (Take, Sweep, Failover re-assign)

- **T3.1 — `do_spl_take` sets default dispatcher on first take**
  - **After:** T1.1, T2.1
  - Update `do_spl_take` (`csi-spl-orc/src/bash/run/spl-take.func.sh`) to call `spool topic-dispatcher set --if-unset` when taking a topic, and to record `assigned_by=failover` when the lease holder takes over for a down `D`.
  - **Tests:** `csi-spl-orc/src/bash/tests/take-default-dispatcher.tst.sh` (first take sets `D`, second take does not overwrite, failover re-assigns).
- **T3.2 — `do_spl_unanswered_sweep` per-dispatcher routing (cache `v=6`)**
  - **After:** T1.1, T2.1
  - Bump `spl_sweep_rows_cached` (`csi-spl-orc/src/bash/run/spl-unanswered-sweep.func.sh`) to `v=6`, selecting column 18 `default_dispatcher`.
  - Route unaddressed open items to `D` (reusing `spl_sweep_send_seats`) when `D` is online, and to the lease holder / `c-001` when `D` is down or past escalation threshold.
  - **Tests:** `csi-spl-orc/src/bash/tests/unanswered-sweep-default-dispatcher.tst.sh` (cache `v=6` upgrade, routing to `D`, fallback to lease holder when `D` is down).

## 4. `csi-spl-wui` (Topic header badge & live updates)

- **T4.1 — Topic default dispatcher badge in topic header & live WS**
  - **After:** T2.1
  - Surface `default_dispatcher` in `view-api-core.mjs` and `live-ws.mjs`, and render a compact badge in the topic header (`csi-spl-wui/src/components/LiveTopicPane.vue` and `csi-spl-wui/src/components/TopicPane.vue`, matching `MessageCard.vue`'s `.msg-responsible` style).
  - Add i18n key `topic.defaultDispatcher` across `en.json` and all 18 other locale files.
  - **Tests:** `csi-spl-wui/tests/unit/topic-default-dispatcher.test.mjs`, `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/e2e/topic-default-dispatcher.test.mjs`, plus existing `csi-spl-wui/tests/e2e/phone-topic-header-width.test.mjs` and `csi-spl-wui/tests/e2e/topic-header-archive-pause.test.mjs` (Chrome desktop + 360px mobile).
