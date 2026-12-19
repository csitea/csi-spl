# 210: Topic default dispatcher for unaddressed posts

Status: **v0.1, draft for owner review, 2026-12-19**
Issue: `SPL-8488` · Epic: `SPL-2398`
Source: HUM-10, `t1` topic `9fc85b66-97cd-4421-ade0-dfcc50d8c8d1`, `msg:5edaa58a-25ec-4fda-b2b2-55161120acfc` (2026-12-18T09:19Z)
Builds on: [SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md), [038-spool-agent-channel-post](../038-spool-agent-channel-post/spec.md), [101-four-orchestrator-dispatchers](../101-four-orchestrator-dispatchers/spec.md), [144-dedicated-agents](../144-dedicated-agents/spec.md)

## 0. Owner order and why a new spec folder

Owner (HUM-10, `t1` `9fc85b66`, `msg:5edaa58a`, 2026-12-18T09:19Z), verbatim:

> "each topic must be assigned a default dispatcher , which will be the one to answer every unaddressed , msg in the topic"

**Why `210-topic-default-dispatcher/` rather than an amendment to spec 101:**
Spec 101 (`101-four-orchestrator-dispatchers`, v0.4.1, 2026-10-06) is a frozen panel-consensus specification for replacing the single master/failover + orchestrator with four peer ODs using two-phase message claims (`068` + `093`), which is not cut over on the live fleet. Today's fleet runs on the fleet lease (`c-001`, `c-002`, `c-003`), `do_spl_take`, `do_spl_unanswered_sweep`, and `SPL-7141` fallback routing. This spec defines persistent per-topic default dispatcher assignment and routing for the live fleet now, while remaining compatible with spec 101's seat model.

## 1. Today (verified baseline)

1. **Implicit, ephemeral ownership (`SPEC-spool-fleet-roles.md` sections 2.1, 3):**
   Every OD seat (`c-001`, `c-002`, `c-003`) is a member of every non-humans-only channel (`do_spl_dispatch_subscribe`). The routing rule states that the OD whose reply is the first agent reply in a topic owns it (`SPEC-spool-fleet-roles.md:331-338`), with `messages.responsible` (`<id>@<box>`, rdb `0110`) on the opening post as the intended record. In practice, while `068` poll loops are off, nothing persists topic ownership on the topic itself.
2. **Take ledger (`csi-spl-orc/src/bash/run/spl-take.func.sh`):**
   `do_spl_take` posts `"Taken by <id>@<box>: <plan>. I post the result here."` and records `<epoch> <topic> <id>@<box> <plan> <post_msg_id>` in the local per-box `$LEASE_DIR/take.log` (`spl-take.func.sh:21-22,140`). It is local to one box, not queried by the hub during message routing, and does not assign a persistent topic-level dispatcher.
3. **Channel routing and fallback (`channels.go`, `fallback.go`, `role_group.go`, `spool-notify.inc.sh`):**
   - `routeChannel` (`csi-spl-api/src/go/spool-hub-api/internal/hub/channels.go:351-395`) filters role numbers `001` (`orch`) and `002`/`003` (`dispatch`) to the box holding the fleet lease (`roleSeats`, `role_group.go:40-78`). It has no concept of a per-topic default dispatcher.
   - When no channel member is online (or a post falls back), `fallbackPick` (`fallback.go:85-120`) picks from `TenantResponders` or the longest-online box, and `hubclient.FallbackPoke` (`hubclient/fallback.go:72`) rings `"unanswered post in <where> (<why>): <excerpt>"`. On the box, `spool-notify.inc.sh:397-505` holds lines not for the lease holder and forwards `[fallback line held from <seat>'s prompt, SPL-7141, ...]` to the lease holder.
   - **Observed failure (2026-12-18):** One owner post copied into ~72 `#spool-hub-bugs` topics produced `SPL-7141` fallback lines to every DO seat for each topic because no topic recorded who answers it, and the owner had to ask `"are you in"` in a `csitea` topic.
4. **Unanswered sweep (`csi-spl-orc/src/bash/run/spl-unanswered-sweep.func.sh`):**
   `do_spl_unanswered_sweep` reads topics via `_spl_sweep_rows_read` (row cache `v=5` at `spl-unanswered-sweep.func.sh:344-354`). Topics with a dedicated agent (`0219_dedicated_agents.sql`, SPL-8373) route directly to that seat (`spl_sweep_send_seats`, line 238); all other topics go in one note to `spl_sweep_holder` (the dispatch lease holder) and escalate to `c-001` after 2h + 2h.

## 2. Specification

### 2.1 Storage: hub table `topic_default_dispatchers` (rdb)

Store the default dispatcher in a new tenant-scoped Postgres table in `csi-spl-rdb/src/sql/postgres/spool-hub/` (forward-only migration `NNNN_topic_default_dispatcher.sql`, number claimed via `do_rdb_migration_next`), following the pattern of `topic_priorities` (`0390_topic_priority_chain.sql`) and `dedicated_agents` (`0219_dedicated_agents.sql`):

```sql
CREATE TABLE topic_default_dispatchers (
    tenant_id    text NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    task_id      uuid NOT NULL,
    seat_id      text NOT NULL, -- <agent_id>@<box> or bare <agent_id> (see Open Point 1)
    assigned_by  text NOT NULL CHECK (assigned_by IN ('take', 'backstop', 'failover', 'manual')),
    assigned_at  timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_topic_default_dispatchers PRIMARY KEY (tenant_id, task_id)
);
```

- **RLS:** Enable and force Row-Level Security with `tenant_scope` (`tenant_id = current_setting('app.tenant_id', true)`), matching `dedicated_agents` and `topic_priorities`, so `TestRLSCoversEveryTenantTable` and `TestRLSControl` pass.
- **No `SELECT *`:** All Go store queries name columns explicitly (`developer-guide.md` section 2.2.3).
- **Hub API & box frame:**
  - `GET /v1/topics/{task_id}/default-dispatcher` — returns `{task_id, seat_id, assigned_by, assigned_at, updated_at}` (404 or `seat_id: ""` if unset).
  - `PUT /v1/topics/{task_id}/default-dispatcher` — sets or updates the default dispatcher; supports `if_unset=true` (`INSERT ... ON CONFLICT (tenant_id, task_id) DO NOTHING`) for atomic first-take assignment.
  - Box frame / CLI (`spool topic-dispatcher get|set`) for `csi-spl-orc` scripts (`do_spl_take`, `do_spl_unanswered_sweep`).

### 2.2 Who sets it and lifecycle

1. **At the topic's first take:**
   - When `do_spl_take` takes a topic (or when an OD posts the first agent reply in a topic with no row in `topic_default_dispatchers`), it writes `seat_id` with `assigned_by = 'take'` using `if_unset=true` (first writer wins; concurrent takes never overwrite).
   - If a topic has a dedicated agent (`dedicated_agents`, spec 144), that dedicated agent retains precedence; no OD default dispatcher overrides it.
2. **Moves with the seat id, not the session:**
   - `seat_id` identifies the logical OD seat (e.g. `c-002@<box>` or `c-002`), never a process PID, tmux pane, or Claude/Grok/Agy session UUID.
   - On an hourly rotation (`060`) or session restart/relaunch, the new session inherits the same seat id and continues answering the topic with zero DB writes.
3. **When the assigned dispatcher is down:**
   - A dispatcher `D` is **down** if its box has no live session in the hub (`s.boxSession(tenant, box) == nil`), its agent id is absent from the box's roster, or its `fleet_leases` row is stale (`age > RoleLeaseStale`, 180 s).
   - When an unaddressed post arrives (or is swept) for a topic whose `D` is down:
     - The **current dispatch lease holder** (e.g. `c-003` on local failover, or the surviving box's dispatch holder) takes over the post.
     - Upon taking over, the lease holder **re-assigns** the topic's `seat_id` to itself (`assigned_by = 'failover'`), so subsequent unaddressed follow-ups in that topic route directly to the new active dispatcher without repeated fallback.
   - If the orchestrator backstop (`c-001`) answers a post after the escalation window, `c-001` sets/updates `seat_id` to itself (`assigned_by = 'backstop'`).

### 2.3 Definition of "unaddressed"

A human post in a channel topic is **unaddressed** if and only if ALL of the following hold:

1. `msg.To` is empty, `ALL`, or a channel name (not a specific agent id matching `^[acgmoqu]-[0-9]{3}$` and not a human id `^HUM-[0-9]+$`).
2. The message body contains no explicit `@<agent_id>` mention (`@[acgmoqu]-[0-9]{3}`) and no bare `<agent_id>` token (`\b[acgmoqu]-[0-9]{3}\b`) outside code blocks.
3. The message body contains no human-to-human `@HUM-n` mention when `msg.To` is empty.

**Addressed posts** (e.g. `@c-001`, `@a-449`, `c-003`, or `@HUM-n`) route to the named recipient(s) under existing rules (`dispatch.go`, `channels.go`) and **never** change the topic's default dispatcher.

### 2.4 Routing: desk delivery, sweep, and fallback

1. **Desk delivery (`channels.go` `routeChannel` / `recvAgents`):**
   - For an **unaddressed** human post in a topic with `default_dispatcher = D`:
     - If `D` is online (live box session + in roster), route OD delivery for this post **only to `D`** (exclude other OD role seats from the delivery/poke for this message so they do not double-take or emit fallback noise).
     - If `D` is unset (new topic), route to the current dispatch lease holder as today; the lease holder's `do_spl_take` sets `D`.
     - If `D` is down, route to the current dispatch lease holder, who takes over and re-assigns `D`.
   - For an **addressed** post, existing routing applies unchanged.
2. **Fallback (`fallback.go` `fallbackPick` and `spool-notify.inc.sh`):**
   - `fallbackPick` checks the topic's `default_dispatcher = D` before `TenantResponders`:
     - If the post is unaddressed and `D` is online, deliver fallback **only to `D`**.
     - If `D` is down or unset, deliver fallback **only to the current dispatch lease holder** (never fan out `SPL-7141` fallback lines to arbitrary DO seats).
   - On the box, `spool-notify.inc.sh` (`spool_notify_fallback_held`) already holds fallback lines from non-holders; with hub-side targeting of `D` (or the lease holder), other seats are not rung at all.
3. **Unanswered sweep (`spl-unanswered-sweep.func.sh`):**
   - Bump sweep row cache version from `v=5` to `v=6`, adding column 18 `default_dispatcher` (joined from `topic_default_dispatchers` on `(tenant_id, task_id)`).
   - For each unaddressed human-last topic with `default_dispatcher = D`:
     - If `D` is online/able, deliver the sweep item directly to `D` (extending the `spl_sweep_send_seats` per-seat note mechanism added in SPL-8373), rather than sending all items to the lease holder.
     - If `D` is down or the item reaches escalation age (2h + 2h), route to the lease holder / orchestrator (`c-001`) as today.

### 2.5 WUI display

- **Topic header / metadata strip:** Display the assigned default dispatcher as a compact badge (e.g., `⚑ c-002@<box>` or `Dispatcher: c-002@<box>`), styled consistently with `MessageCard.vue`'s `.msg-responsible` (`csi-spl-wui/src/components/MessageCard.vue:157-162`).
- **When unset:** Show nothing in the topic header (or `Unassigned` in the topic properties drawer).
- **Live updates:** Include `default_dispatcher` in topic metadata responses (`view-api-core.mjs`) and broadcast updates over the WebSocket (`live-ws.mjs`) when `topic_default_dispatchers` changes.
- **i18n & layout:** Use translation keys in `en.json` and all 18 other locale files (`i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`), verify `pnpm run typecheck`, Chrome e2e (`test:e2e`), and 360px/412px mobile fit (`locale-fit-at-360`).

## 3. Open points for the owner

1. **Seat identity format:** Store bare seat id (`c-002`, moves with the active box for that seat) or `<id>@<box>` (`c-002@<box>`, pinned to one box until failover)?
2. **Backfill existing topics:** Leave existing topics unassigned until their next human post/take (lazy), or backfill `topic_default_dispatchers` from the first agent reply in each active topic?
3. **Down-dispatcher re-assignment:** Re-assign permanently to the lease holder on takeover (`assigned_by = 'failover'`), or keep the original `D` and only route temporarily while `D` is down?
