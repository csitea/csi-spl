# Spec 199: Workspace Share of the Cluster by Time Window

**Feature ID**: `199-workspace-cluster-share` · **Status**: Draft (Spec Only) · **Version**: 0.5
**Created**: 2026-12-03 · **Updated**: 2026-12-06 · **Epic**: SPL-2400 · **Issue**: SPL-7152 · **Lane**: c-306-c002-spl7152-spec199-v05-csitea-reading-a (v0.5); c-056-c002-spl7152-spec199-v03-min-max (v0.3, v0.4); a-315-c002-b2540b7c-spec-workspace-cluster-share (v0.1, v0.2)
**Class**: `feature` · **Kind**: `specs_and_docs`
**Discussion**: `topic:b2540b7c-02ce-434f-9cef-648b9d83d09d` (t1 `#spool-hub-biz`; owned by the dispatch lease holder)
**Measured on**: `origin/master` `09872709a` (v0.4) for every line the R7 review of `c-062` re-checked or named as moved (§9.1 N1), and for the placer, box-pick, enqueue, desk-up, spawn-window, store, hub and cnf lines of §0–§4. Not re-measured since v0.2 (`8c2fb66b2`), so a build row re-reads them before it relies on one: the `spl-lane-map.func.sh` ranges, `fleet_tokens.go`, `box_stats.go:186-203` (the `case` is at `:186`), `box-proc-sample.func.sh:67-123`, `spl-token-burn-collect` / `spl-cost-tokens-read`, the `desk-up-*` callers, `desk-reconcile-cron.sh:475`, `spool-mcp.sh:142`, `MonitoringAllocation.vue:15-43`, and ranges inside migrations.
**Next-free check**: `git ls-tree --name-only origin/master csi-spl-doc/specs/ | sort | tail -3` -> `197-universal-search-results`, `198-slow-seat-cutoff`, `README.md` (`199` is free).
**History**: v0.1 (`25066d471`) was the first draft. v0.2 (`746169294`) folded the Claude R7 spec review of `c-454` (W1–W3, N1–N6, §9.2). **v0.3 folds the owner's answers** (§8, all seven questions decided, msgs `b181ebf7`, `306bfe5d`, `0da03d71`, `6adb80ec`, `efff122b`, `b7b2cac1`): every workspace gets a **min and a max** share per time window (not a `csitea` rule); the share is measured as **CPU/RAM actually used**, summed over all shared boxes; AI tokens/cost and the live agent count leave the share and are shown only; the bypass list shrinks to role seats and `Class: ci`; a schedule write whose sum of **minimums** exceeds 100% at any instant is refused. Detail: §9.1. **v0.4 folds the Claude R7 spec review of `c-062`** (`FAIL` on `6ac102565`, msg `e235b010`, send-back `cbd982b2`): the placer anchor moves to the work-window hold of SPL-7147 and a lane closed by its work window is defined (W1); one waiting set $S$ for both gates plus a stall bound (W2); Max($G$) = 100 and the reading of `csitea`'s 75/30 as minimums are marked as this spec's readings, not owner decisions (W3); line numbers re-measured (N1), paused lanes (N2), group-level comparison (N3), red controls for B6/B7 and smaller rows (N4). Detail: §9.1. **v0.5**: the owner chose reading A, `csitea`'s 75/30 are minimums (msg `8e6fe1d6`, poll `840d26aa`); §2.2, §8 and §9.1b W3 now cite it as an owner decision. Max($G$) = 100 stays this spec's reading.
**Authority**: this file for the cluster-wide per-workspace resource share model, schedule semantics, enforcement layers, data model, API/WUI read-only contracts, and build rows. Status vocabulary: [README.md](../README.md) §2.3. Docs only: this spec builds nothing ([README.md](../README.md) §2.4).

Builds on, and does not repeat:
- [147 workspace-agent-caps](../147-workspace-agent-caps/spec.md): static per-workspace per-vendor live agent caps `(tenant_id, vendor, max_live)`, hub `SetRoster` `vendorCapGate`, `GET /v1/tenant/agent-caps`, operator CRUD (`rdb 0212`).
- [123 cost-tracking](../123-cost-tracking/spec.md) and spec 140 (`rdb 0199`, `rdb 0229`): live 1-minute fleet token burn collector (`do_spl_token_burn_collect`), `fleet_token_burn_events` priced at write time (`cost_micros`), and per-workspace attribution (`work_tenant` via `stampWorkTenants`). Spec 199 **reads** this meter for display only.
- [108 workspace-owned-boxes](../108-workspace-owned-boxes/spec.md) and [181 buy-private-workspace-vm](../181-buy-private-workspace-vm/spec.md): workspace-owned dedicated boxes (`pins.box_mode = 'dedicated'`, root-owned `<SPL_WS_BASE>/claim`) — **excluded from the shared cluster pool**.
- Spec 158 (`rdb 0230`, `rdb 0243`): `fleet_desk_boxes` and `pins.box_mode = 'fleet'` — how shared fleet boxes enrol across workspaces.
- [166 orchestrator-daily-rhythm](../166-orchestrator-daily-rhythm/spec.md): `do_spl_rhythm_phase`, `do_spl_refactor_hold`, the work windows of row B10 (SPL-7147: `do_spl_work_windows`, `env.rhythm.work_windows`), `env.rhythm.timezone` (`Europe/Berlin`), day/night work-class bands.
- Fleet load target (`rdb 0117`, `0118`, `0134`), `do_spl_box_pick`, `do_spl_lane_map` (`BOX-0` per-box load), and `do_box_proc_sample` (`csi-spl-utl`).

---

## 0. The Owner's Words, Scope, and Decisions

### 0.1 Verbatim (HUM-10, t1 `#spool-hub-biz`, topic `b2540b7c-02ce-434f-9cef-648b9d83d09d`, 2026-12-03)

The request:
- `10:41:56Z` msg `878a2867`:
  > "we should have the capability for the cluster to allocate resoures ( overall , hw , agents , network etc. per workspace on per daily basis"
- msg `a358b9e1`:
  > "my need is that the csitea workspace should be able to use 75% of the cluster between 08:00 and 18:00 every owrking day , the rest of the time it should use around 30% of the cluster resources"
- msg `734598ed`:
  > "HUOM. I said - the cluster and not only the sat box"
- msg `a21926ab`, poll `0d1390e3` (first-version scope):
  > **"B — A + CPU/RAM share of the shared boxes"**, where A = *"Agents + AI tokens/cost (the meters exist; enforced at spawn and seat)"*. (Narrowed by `0da03d71` and `efff122b` below: tokens/cost and the agent count left the share.)

The decisions on the v0.2 questions (the record: `/var/spool-hub/dispatch/spl7152-spec199-owner-decisions.md` on the dispatch box):
- `15:09:15Z` msg `b181ebf7` (chat on Q1 of form `a9eaca1c`):
  > "the csitea workspace is just the first workspace , it should be any workspaces min and max capacity settings"
- `15:09:34Z` msg `6adb80ec` (chat on Q2): > "A share on the hardware resources"
- msg `306bfe5d` (form `6968d54f`): Q1 = **A** (the min is guaranteed when the workspace has work waiting; an idle min is lent to others and returned at their next new lane); Q1b = **A** (above the min, up to the max, a workspace may use free capacity nobody else needs).
- msg `0da03d71` (form `f16d31f8`): Q2 = **A** (AI tokens/cost are NOT in the share: measured and shown per workspace only).
- msg `efff122b` (form `b1881d86`, the newest answer on the measure): **B** = the share is counted as **CPU/RAM actually used, summed over all boxes**. It narrows `0da03d71`'s "agents and CPU/RAM": the live agent count is not the share measure.
- msg `b7b2cac1` (form `a9eaca1c`): Q3 = **A**, Q4 = **B**, Q5 = **B**, Q6 = **A**, Q7 = **A** (§8).

### 0.2 What the Decisions Change Against v0.2

| v0.2 (holder's reading `b1881d86`) | v0.3 (owner's decisions) |
|---|---|
| A share is one **ceiling** `share_pct` per window (`csitea`: 75% / 30%). | Every workspace has a **min** and a **max** per window (`min_pct`, `max_pct`); `csitea`'s 75% / 30% is just the first schedule written (`b181ebf7`). |
| Three resources: live agents, AI tokens/cost, CPU/RAM. | **One measure**: CPU and RAM actually used, summed over every shared box (`efff122b`). Agents and tokens/cost are shown, never enforced as a share (`0da03d71`). |
| Idle burst asked as Q1. | Min guaranteed while work waits; idle min lent, returned at the borrowers' next new lane; above min up to max on free capacity (`306bfe5d`). |
| Bypass: `ci`, R7 review seats, `SPAWN_URGENT`, `SPAWN_BYPASS`. | Bypass: role seats and `Class: ci` only (`b7b2cac1` Q4 B). |
| Overcommit of shares allowed with a warning. | Sum of **minimums** > 100% at any instant refused (`400 schedule_overcommit`); maxima may overlap (`b7b2cac1` Q5 B). |

Holder assumptions kept: timezone `Europe/Berlin` (`env.rhythm.timezone`, `csi-spl-cnf/csi-spl/all.env.yaml:2267`); working day Monday–Friday, ISO `1..5`, holidays later (`b7b2cac1` Q6 A); resources summed over all shared boxes, never enforced per box (`734598ed`, `efff122b`).

Code-audit notes of v0.2 that still hold:
- **Schedule storage (settled, §4.1)**: `csi-spl-cnf/csi-spl/all.env.yaml` is public (`developer-guide.md` §2.5.1, `all.env.yaml:316`: *"tenant ids are not committed"*). Per-workspace schedules live in hub PostgreSQL (`workspace_cluster_shares`, matching spec 147 `rdb 0212`); `all.env.yaml` holds only org-neutral engine defaults.
- **Per-box agent ceiling blocks multi-box placement today (§3.4)**: `do_spl_box_pick` already skips CI-busy boxes at `agents_live >= $cc.max_agents` (`spl-box-pick.func.sh:258-259,300`), but for non-CI boxes `spl_spawn_place_no_room` (`spl-spawn-place.func.sh:943`, ceiling read at `:944`) stops the entire placer when the *orch box alone* hits `SPOOL_AGENT_CEILING` (40), even when other shared boxes have room. Row B5h extends the per-box cap to all boxes. This is a hardware guard, not the share.

### 0.3 Core Principles and Non-Goals

**Principles**:
- **P1 (Whole-Cluster Sum)**: The share measure (CPU and RAM actually used) is summed across all boxes of the shared cluster pool, never per box.
- **P2 (Min Guaranteed, Lent While Idle)**: A workspace below its min with work waiting goes first. While it is idle, others may use its min; they give it back by not starting their next new lane, never by losing a running one.
- **P3 (Max Is a Hard Ceiling)**: A workspace at or over its max starts no new lane, even on an idle cluster.
- **P4 (Queue, Never Kill)**: Crossing a min or a max, or a window switch, never kills, pauses, renices or unseats a running lane; new starts wait in line while running lanes drain naturally.
- **P5 (Dedicated Boxes Excluded)**: Workspace-owned dedicated boxes (spec 108 / spec 181, `pins.box_mode = 'dedicated'`) are excluded from both the pool denominator and every workspace's numerator.
- **P6 (Strictest Cap Wins)**: The share composes with spec 147 (`tenant_agent_caps`), M4 `seats_bots`, and the hardware load guards (`do_spl_box_pick`); none relaxes another.
- **P7 (Operator Writes, Workspace Reads Own)**: Only an operator workspace admin writes schedules (API/CLI); a regular workspace member sees only their own workspace's schedule and live share, never another workspace's data or shared-box identities.

**Non-Goals (v0.3)**:
- **N1**: Network bandwidth / egress throttling (deferred past v1 by poll `0d1390e3` answer B).
- **N2**: Hard capacity reservations that keep boxes idle for a quiet workspace (an idle min is lent, P2).
- **N3**: Kernel cgroup CPU/RAM preemption or killing running agent sessions at window boundaries (fleet boxes run all fleet lanes under one OS agent user; see `do_box_cpu_ceiling`, `box-cpu-ceiling.func.sh:64`).
- **N4**: Billing or pricing changes (spec 181 / spec 123 stay authoritative).
- **N5**: Any limit on AI tokens/cost (`0da03d71`): measured and shown per workspace only.
- **N6**: Public holidays (`b7b2cac1` Q6 A: Mon–Fri now, holidays later).
- **N7**: A WUI schedule editor (`b7b2cac1` Q7 A: read-only WUI now, editor a later row, §7 B9).

---

## 1. Today, Measured (`origin/master` `8c2fb66b27431099562796e92167eab28a77864c`, v0.2; not re-measured in v0.3)

### 1.1 Every Path That Starts Work for a Workspace

| # | Path | Code (`file:line` on `origin/master`) | What it checks today | Gap for cluster share |
|---|---|---|---|---|
| 1 | **Queue enqueue** (`do_spl_spawn_enqueue`) | `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh:86`, `spl_spawn_q_enqueue` `:235` | Class (`ci\|refactor\|bug\|feature`), epic/spec, archived/paused topic, `After:` dependency, mistral UI/coding/review bans, `Parent-Lane:` helper cap. | Writes `fleet_asks` (`rdb 0180`/`0195`/`0241`) under operator tenant without a stored `work_tenant` column; workspace is resolved lazily from `discussion`/`topic` only in WUI views (`lanes_queued.go:156`). |
| 2 | **Idle filler** (`do_spl_spawn_fill`) | `csi-spl-orc/src/bash/run/spl-spawn-fill.func.sh:66-80` | Checks `do_spl_box_pick` below LOW mark, empty queue (or human-set prio 1–2), phase (`day`/`night`), and class bands; enqueues via `do_spl_spawn_enqueue`. | Does not check whether the issue's workspace is already at its cluster share ceiling. |
| 3 | **Placer tick** (`do_spl_spawn_place`) | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`: `spl_spawn_place_tick` `:378` | Runs every 1 min on the orch lease holder's box. Filters rows through, in order (`:397-404`): `spl_spawn_place_paused_hold`, `spl_spawn_place_work_window_hold` (SPL-7147, spec 166 row B10: holds each class per cnf `env.rhythm.work_windows`, `all.env.yaml:2286`; defined at `spl-work-windows.func.sh:218`; default refactor and perf held Mon–Fri `08–20`, bug never), `_agy_hold`, `_away_hold`, `_pin_hold`, `_agy_box_hold`, `_dark_hold`, `_after_hold`; then `spl_spawn_place_line` (`:405`), the room check `spl_spawn_place_no_room` (call `:409`, def `:943`: local box `SPOOL_AGENT_CEILING=40` at `:944`, gap hold `spl_spawn_place_gap_hold` `:961`, `do_spl_box_pick`), the review-seat overflow pass, the class-band pick `spl_spawn_place_band` (`:572`) and the launch through `spawn-window.sh`. | Zero workspace awareness: cannot hold one workspace's rows while letting another workspace's rows pass. Also, while `do_spl_box_pick` caps CI-busy boxes per box (`spl-box-pick.func.sh:258-259,300`), the general `SPOOL_AGENT_CEILING=40` check (`spl_spawn_place_windows`, `:1039`, local tmux only) runs on the orch box *only*, blocking remote launches when the orch box is at 40. |
| 4 | **Window launcher** (`spawn-window.sh` + `spawn-remote.sh`) | `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh` | Calls `do_spl_box_pick`, checks box cordon, vendor CLI, hub DNS, and `SPAWN_MEM_FLOOR_MB=4096` (`:378`), then starts locally or via `spawn-remote.sh --box <target>`. Returns exit `10` (`HOLD`) on `pick=hold` or cordon. | Box-level checks only; no workspace share check. |
| 5 | **Host desk seating** (`do_spl_desk_up` and callers) | `csi-spl-orc/src/bash/run/spl-desk-up.func.sh:76-150`; callers: `do_spl_desk_up_all` (`spl-desk-up-all.func.sh:90`), `do_spl_desk_up_tenants` (`spl-desk-up-tenants.func.sh:27`), `do_spl_desk_up_boxes` (`spl-desk-up-boxes.func.sh:32`), `do_spl_desk_fleet_seat` (`spl-desk-fleet-seat.func.sh:43`), `desk-reconcile-cron.sh:475`, `spool-mcp.sh:142` | Checks `spl_box_ws_guard` (`:78`), courtesy spec-147 pre-check `spl_desk_cap_check` (`:113`, `spl-agent-caps.func.sh:40-56`), pins box (`:122`), starts `spool hub-run` sidecar (`:128`), waits for roster (`:131`). | Only checks spec 147 per-vendor static cap (`spool caps check`), not cluster share. |
| 6 | **Hub roster authority** (`SetRoster`) | `csi-spl-api/src/go/spool-hub-api/internal/hub/ws.go:169` (`onAnnounce` `:523-568`), `ws.go:381` (`seatRoster` `:576-593`), `admitUnderCaps` (`:618-640`); store: `internal/store/postgres.go:374` (`SetRoster`; roster `DELETE`/`INSERT` batch `:397-405`), `internal/store/memory.go:341`, `internal/store/rls.go:44` (`inTenant`), `rls.go:393` (`asOperatorInTx`) | Runs inside `s.inTenant(ctx, tenant, ...)` (tenant RLS). Under `botSeatGate` (`internal/store/seats_postgres.go:29`, `SELECT seats_bots FROM tenants WHERE tenant_id = $1 FOR NO KEY UPDATE`), executes `vendorCapGate` (`internal/store/agent_caps_postgres.go:66-79`). On `ErrVendorCapExceeded`, keeps already-seated agents and admits additions one by one (`admitUnderCaps`). | Tenant RLS cannot see operator-scoped pool tables (`fleet_desk_boxes`, `box_stats`, `fleet_lanes` of `op`) without `asOperatorInTx`. Also, `fleet_lanes` rows live under `op` without a stored `work_tenant` column, so `SetRoster` cannot distinguish fleet lanes working for workspace `W` from `op`'s own lanes. |

### 1.2 Where Agents, Tokens, and CPU/RAM Are Counted Today

| Resource | Per-box meter today (`file:line`) | Per-workspace meter today (`file:line`) | Measured gap for Spec 199 |
|---|---|---|---|
| **Live agents** | Local tmux panes: `spl_lane_live_here` (`spl-lane-map.func.sh:571-585`) & `spl_spawn_place_windows` (`spl-spawn-place.func.sh:1039`). Cross-box: `BOX-0` row `live=<ids>` published by `spl_lane_box_report` (`spl-lane-map.func.sh:685-728`) and aggregated in `spl_lane_load` (`:623-671`, `{box, busy, busy_ids, seats, seat_ids}`). Also `box_stats.agents_live` (`0117_box_stats.sql:37`). | Hub roster pairs: `LiveAgents` / `capRosterSQL` (`internal/store/agent_caps_postgres.go:48-50`, `:92-96`) counts live `(box_id, agent_id)` per vendor in one workspace. Fleet lanes: `fleetLanesView` (`internal/hub/fleet_lanes_view.go:158`) maps `fleet_lanes.topic` -> workspace via `laneWorkspaces` (`internal/hub/lanes_queued.go:156-186`). (Note: `otherWorkspacesOwnLanes` in `internal/hub/workspace_own_lanes.go:73-76,97` tracks *non-fleet* boxes only — the inverse of the shared pool.) | Not the share measure (`efff122b`): shown only (§2.4). Still needed for attribution: `fleet_lanes` (`0096_fleet_lanes.sql`) does not store `work_tenant`; `do_spl_lane_map` does not expose workspace attribution; `LiveAgents` does not separate shared-pool boxes from dedicated boxes. |
| **AI tokens / cost** | Live 1-min box collector: `do_spl_token_burn_collect` (`spl-token-burn-collect.func.sh:57-99`) tails Claude/Mistral/Grok/AGY transcripts per `(agent_id, UTC minute)` and pushes `lane_op fleet_tokens_push` (`internal/hub/fleet_tokens.go:133-187`) into `fleet_token_burn_events` (`0199_fleet_token_burn.sql:30-49`, priced at write time to `cost_micros`). Per-box vendor weekly quota `wk=` in `BOX-0` (`spl-box-pick.func.sh:193-208`). | Hub write-time attribution: `stampWorkTenants` (`internal/hub/workspace_tokens.go:49-72`) resolves each pushing lane's `fleet_lanes.topic` via `findTopicWorkspace` (`:104-131`) and stamps `fleet_token_burn_events.work_tenant` (`0229_fleet_token_work_tenant.sql:30-33`; `NULL` = operator workspace's own work). Daily rollup (spec 123): `do_spl_cost_tokens_read` (`spl-cost-tokens-read.func.sh:39-56`) writes `cost_lines` nightly. | Not in the share (`0da03d71`): shown only (§2.4). The live per-workspace meter **already exists** in `fleet_token_burn_events` (1-min lag, `work_tenant`, `cost_micros`, `tokens_*`); missing only a window- and day-scoped read filtered to shared-pool `box_tag`s. |
| **CPU / RAM** | 5-min box stats: `do_post_box_stats` (`post-box-stats.func.sh:35-52`) calls `BoxSampler.Collect` (`internal/hubclient/box_sample.go:95-119`, bash fallback `spl_lane_box_sample`, `spl-lane-map.func.sh:754-769`) -> `lane_op box_stats_put` (`internal/hub/box_stats.go:186-203`) -> `box_stats` (`0117_box_stats.sql:24-38`): `load1/5/15`, `cpus`, `mem_total_kb`, `mem_avail_kb`, `swap_used_kb`, plus htop scalars `cpu_pct` (`internal/store/box_stats.go:51-57`). Load pick: `do_spl_box_pick` (`spl-box-pick.func.sh:138`) checks `load5 * 100 / cpus` against `low..high` + `overflow`. Box-wide systemd ceiling: `do_box_cpu_ceiling` (`box-cpu-ceiling.func.sh:83-114`, `env.box.agent_load.cap_pct: 85` at `all.env.yaml:1891`). | **None on the hub today.** Locally on each box, `do_box_proc_sample` (`csi-spl-utl/src/bash/run/box-proc-sample.func.sh:67-123`) already walks `/proc/[0-9]*/{stat,status}` every 5 min and maps every process's ancestor PID to its tmux pane's `lane` (`<agent_id>`), computing `own_pct`, `child_pct`, `rss_mb`, `swap_mb` — but writes only top-N rows to local `proc-<YYYYMMDD>.tsv` and never pushes to the hub. | Must extend `BoxSampler` / `box_stats_put` to send per-lane `{agent_id, cpu_cores, rss_kb, swap_kb}` on the existing 5-min tick, and stamp `work_tenant` on the hub so CPU and RAM can be summed per workspace across every shared box. |

### 1.3 Shared Pool vs. Dedicated Boxes Today

- **Shared fleet boxes (spec 158)**: listed in `fleet_desk_boxes` (`csi-spl-rdb/src/sql/postgres/spool-hub/0230_fleet_seating.sql:39-43`, managed via `do_spl_fleet_desk_box`, `spl-fleet-desk-box.func.sh:25-48`, `PUT|DELETE /v1/operator/fleet-desks/{box}`). Pinned in the operator workspace and self-enrolled into workspaces with `pins.box_mode = 'fleet'` (`0243_pins_box_mode_fleet.sql:25-26`) or legacy `'shared'` / `NULL` (`0170_box_join_switch.sql:19-20,35-36`).
- **Dedicated workspace boxes (spec 108 / spec 181)**: enrolled into one workspace via `do_spl_box_workspace_setup` (`spl-box-workspace-setup.func.sh:28-80`), which writes the root-owned `<SPL_WS_BASE>/claim` (`:79`). `do_spl_desk_up_tenants` (`spl-desk-up-tenants.func.sh:29-30`) and `do_spl_desk_fleet_seat` (`spl-desk-fleet-seat.func.sh:44-45`) refuse to run multi-workspace seating on claimed boxes. On the hub, their pin records `pins.box_mode = 'dedicated'` (`0170_box_join_switch.sql:36`), and `sharedBoxes` (`internal/hub/box_snapshot.go:101-145`) + `pinnedBoxes(ctx, op)` (`internal/hub/workspace_own_lanes.go:54`) already separate fleet boxes from workspace-owned boxes.

---

## 2. The Model: Cluster Pool, Min/Max Schedule, One Measure

### 2.1 The Shared Cluster Pool

A box $b$ belongs to the **shared cluster pool** $\mathcal{P}$ at time $t$ if and only if ALL of the following hold:
1. **Enrolled as shared/fleet**: $b$ is listed in `fleet_desk_boxes` (`rdb 0230`), OR holds a live (non-revoked) pin in the operator workspace whose `pins.box_mode` is `'fleet'`, `'shared'`, or `NULL` (`rdb 0170`/`0243`).
2. **Not dedicated**: $b$ holds no live pin with `pins.box_mode = 'dedicated'` (spec 108 / 181) in the operator workspace and, when it is not listed in `fleet_desk_boxes`, none in any other workspace either. A box id is unique per workspace only, so a `'dedicated'` pin of another workspace under a listed box's id is another machine with the same name: it does not take the listed box out, and the seats of that pin count in no workspace.
3. **Live hardware sample**: $b$ has reported a `box_stats` row within `sample_max_age_s` (default `900s`, matching `BOX_PICK_SINCE=15m` at `spl-box-pick.func.sh:105`).

**How a box joins and leaves the pool**:
- **Join**: An operator pins the new box in the operator workspace, registers it with `FLEET_DESK_CMD=add BOX_ID=<box> DRY_RUN=0 ./run -a do_spl_fleet_desk_box` (spec 158), and starts its `box-stats` cron (`do_post_box_stats`). On its first `box_stats_put`, the box's `cpus` and `mem_total_kb` enter $\mathcal{P}$'s denominator on the next tick — zero code or schedule edits.
- **Leave / Drain / Offline**: Removing the box via `FLEET_DESK_CMD=remove`, revoking its operator pin, or stopping its `box-stats` ticks for `> sample_max_age_s` removes it from $\mathcal{P}$'s denominator automatically.
- **Cordoned / Degraded boxes**: A box that is cordoned (`do_spl_box_cordon`) or degraded (`spl-box-health.func.sh`) still has live lanes and still reports stats; its lanes' CPU/RAM stays in their workspaces' numerators, while `do_spl_box_pick` withholds *new* placements from it. Its capacity stays in $\mathcal{P}$ until it leaves or goes silent past `sample_max_age_s` (a 5-min uplink blip never halves the cluster).
- **Dedicated boxes (108 / 181)**: Excluded from **both** $\mathcal{P}$'s denominator and every workspace's numerator. A workspace with a private VM runs freely there regardless of its shared-cluster schedule, also when the VM carries a listed box's name: `SetRoster` looks at the workspace's own pin first (§3.2).

### 2.2 Per-Workspace Min/Max Schedule

Every workspace $W$ may have a **cluster share schedule** (`b181ebf7`: any workspace, not a `csitea` rule), evaluated at instant $t$ in an IANA timezone `tz` (default `env.cluster_share.timezone` = `Europe/Berlin`, validated against the tz database exactly as `spl_rhythm_conf` (`spl-rhythm-phase.func.sh:45`) and Go `time.LoadLocation`):

- **Window entry**: `{days: [1..7], start: "HH:MM", end: "HH:MM", min_pct: 0..100, max_pct: 0..100}`
  - `days`: ISO weekdays (`1` = Mon .. `7` = Sun), non-empty. Working day = Mon–Fri `1..5`; holidays are a later row (N6).
  - `start` / `end`: wall-clock times `00:00`..`24:00` in `tz`, half-open `[start, end)`. Wrap-around across midnight (`start > end`, e.g. `22:00`–`06:00`) is split at `00:00` on the next day. Windows of one workspace never overlap (`400 bad_schedule`).
  - `min_pct` $\le$ `max_pct` (`400 bad_schedule` otherwise). `max_pct = 0` = no new shared-cluster work in that window (running lanes drain).
- **Fallback**: `default_min_pct` / `default_max_pct` apply whenever $t$ falls outside all of $W$'s windows.
- Notation: $\text{Min}(W,t)$, $\text{Max}(W,t)$.
- **Overcommit rule (`b7b2cac1` Q5 B)**: a schedule write is refused (`400 schedule_overcommit`) when, at any instant, $\sum_{W \in \text{Scheduled}} \text{Min}(W,t) > 100$. Maxima may overlap (a sum of maxima above 100% is valid). The check: §4.4.
- **The first schedule (`csitea`): an owner decision, reading A** (msg `8e6fe1d6`, poll `840d26aa`: *"Minimums: guaranteed, may use more while the cluster is free"*). The owner's words *"able to use 75% of the cluster between 08:00 and 18:00 every owrking day , the rest of the time it should use around 30%"* (`a358b9e1`) are minimums: Mon–Fri `08:00–18:00` `Europe/Berlin` `min_pct: 75`, all other times `default_min_pct: 30`, `max_pct: 100`. Then the night 30% limits `csitea` nothing while nobody else waits.
  - Not chosen: reading B (maximums, `max_pct: 75` / `30`).
  - The numbers are operator data in the hub DB, written with `PUT` (§4.2), never git; no build row waits on them.
- **Operator workspace (`op`) vs. `csitea` neutrality**: The model does not hardcode whether `csitea` is the operator workspace `op` (e.g. `t1`) or a separate one. Every attribution maps `COALESCE(work_tenant, op)` to the owning workspace: if `csitea != op`, `op`'s own fleet upkeep is metered under `op` and `csitea`'s topic-bound work under `csitea`; if `csitea == op`, `work_tenant IS NULL` counts under `csitea`.
- **Workspaces without a schedule (`b7b2cac1` Q3 A, "share what is left")**: all unscheduled workspaces together form one group $G$ with
  $$\text{Min}(G,t) = \max\left(0,\ 100 - \sum_{W \in \text{Scheduled}} \text{Min}(W,t)\right), \qquad \text{Max}(G,t) = 100$$
  measured as the group's summed usage (e.g. `25%` during `csitea`'s workday window when `csitea` is the only scheduled workspace with reading A, `70%` outside it). Inside the group, rows place in the placer's normal order, and members never hold one another (§2.5 row 4 compares at group level). **Min($G$) is the owner's decision** ("share what is left"); **Max($G$) = 100 is this spec's reading**: the owner's words set no max for the group, and 100 lets it use free capacity nobody else needs, as any workspace above its min may (`306bfe5d`). The operator may give the internal workspace (`op`) its own schedule, which takes it out of $G$.

### 2.3 The Share Measure: CPU and RAM Actually Used (`efff122b`)

- **Cluster capacity (100%)**:
  $$\text{ClusterCPUs} = \sum_{b \in \mathcal{P}} \text{cpus}(b), \qquad \text{ClusterMemKB} = \sum_{b \in \mathcal{P}} \text{mem\_total\_kb}(b)$$
  from each shared box's latest `box_stats` row within `sample_max_age_s` (900 s).
- **Per-lane measurement on each shared box**:
  - Extended `BoxSampler` (`internal/hubclient/box_lane_usage.go`, called by `do_post_box_stats` every 5 min) walks `/proc/[0-9]*/{stat,status}` once per tick and attributes every process to its ancestor tmux pane's `<agent_id>` (the proven algorithm of `do_box_proc_sample`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh:67-123`, in Go with a delta cache under `$SPL_VAR_APP_DIR/box-stats/cpu-state.lanes.json`, beside the CPU state and named after it, so the dev cron line has its own; no bash forks).
  - Sums all processes of each live `<agent_id>` into one record `{agent_id, cpu_cores, rss_kb, swap_kb}`, where `cpu_cores = (own_ticks + child_ticks) / (CLK_TCK * interval_s)` and `ram_kb = rss_kb + swap_kb`.
  - Unattributed system/CI processes (`lane = "-"`, e.g. `postgres`, `sshd`, `Runner.Worker`) and role seats (`agentid.IsRoleSeat`, `agentid.go:123`, `c-001..c-003`, which serve every workspace) count in no workspace's numerator.
  - Sent inside `lane_op box_stats_put` as optional `lane_usage: [...]` (stripped first, before any other field, on older hubs and binaries by `spl_box_stats_put`, `post-box-stats.func.sh`). An empty list means no lane runs. The field is **left out**, never sent as 0 or as a part, when there is no previous sample of at most 900 s (`BoxSampler.LaneTicks`, `box_sample.go`), when tmux or `/proc` cannot be read, or when `/proc` hides other users' processes (`hidepid`: pid 1 is not readable); the hub then estimates the box (rollout fallback below).
- **Hub attribution**: On `box_stats_put`, the hub stamps `work_tenant` on each `lane_usage` row with the same `fleet_lanes` -> `topicWorkspace` lookup as `stampWorkTenants` (`workspace_tokens.go:49-72`) and writes it to `box_lane_usage`. A direct workspace desk's agent (roster `tenant = W`, no fleet lane) is stamped `W`.
  - **Built (SPL-7152, row B3 part 2)**: the intake, the lane stamp and the 30-day prune (`internal/hub/box_stats_lane_usage.go`). Part 4: an agent whose lane names no topic gets the one workspace, other than the operator's, whose desk seats it on the sending box (`SeatsOfBox`, `internal/store/box_seats.go`; id and box, presence within `CapPresenceTTL`, a live pin that is not `dedicated`, a workspace that is not archived). A lane's topic wins over the seat; a seat in the operator's workspace too changes nothing; two such workspaces, or an unreadable roster, leave it with no `work_tenant`, and the hub logs it. Known limit: a box id is unique per workspace only, so a customer's machine pinned under a shared machine's name that seats the same agent id takes that agent's usage out of its workspace's count. The token stamp does not look at the seats.
  - **Who may write**: a session of the operator workspace whose pin there is not `dedicated`, for its own box only (`box` = the session's box). A customer's machine, also one that carries a shared machine's name, a dedicated one, and box X written by box Y are refused.
  - **The box's own sample never depends on `lane_usage`**: a refused one (a writer above, an agent listed twice, a negative number, a malformed list) is left out and logged, the `box_stats` row is written, and the answer says `lane_usage: {stored: 0, refused: "<why>"}`; a stored one says `{stored: <n>}`. An absent or `null` field writes nothing. A role seat gets no `work_tenant`; an unreadable lane map stores the tick unstamped.
  - The Refresh answer (`box_sample_put`) does not take the field, so its `box_stats` row has no lane tick: a reader must not take a `box_stats` row newer than the newest tick as "nothing ran".
- **Workspace usage**, over each box's latest usage tick at most `sample_max_age_s` old, also when a newer `box_stats` row has none ($G$ sums its members). Reason: a Refresh writes such a row, and taking it as "nothing ran" would read a busy box as 0. The price: when the last lane of a box ends, its use can count for up to 15 min more:
  $$\text{CPU}(W) = 100 \times \frac{\sum_{b \in \mathcal{P}} \text{cpu\_cores}(W, b)}{\text{ClusterCPUs}}, \qquad \text{RAM}(W) = 100 \times \frac{\sum_{b \in \mathcal{P}} (\text{rss\_kb}(W, b) + \text{swap\_kb}(W, b))}{\text{ClusterMemKB}}$$
  $$\text{Used}(W) = \max\big(\text{CPU}(W),\ \text{RAM}(W)\big) + \text{Pending}(W)$$
  One number per workspace: the larger of its CPU and RAM share (the resource it presses hardest), compared with $\text{Min}$ and $\text{Max}$.
- **Lag compensation, $\text{Pending}(W)$**: a sample is up to 5 min old, so a lane started after its box's latest sample is not in it yet. For each such lane of $W$ (a `fleet_lanes` row in state `live`, or a roster seat, of $W$ on $b \in \mathcal{P}$, newer than $b$'s latest `box_lane_usage` tick and with no sample in it; `fleet_lanes` holds no start, so a lane's last write stands for it, a seat has its `seated_at`), $\text{Pending}(W)$ adds the **lane estimate**: the median per-lane `{cpu_cores, rss_kb + swap_kb}` over the pool's `box_lane_usage` rows of the last 24 h, role seats left out, read as one tick per box and two hours (the newest one with a lane in it, parts cut at the even hours UTC, so the read stays short under the lock of `SetRoster`), expressed as % of the cluster (the larger of the two); before any data exists, cnf `env.cluster_share.lane_estimate` (§4.2). The placer's `3..10 min` gap (`spl_spawn_place_gap_hold`) bounds the burst between samples.
- **Lanes with no process (W1, N2)**: the measure is what processes use, so a lane whose CLI is not running uses nothing and leaves $\text{Used}(W)$ at the next sample.
  - **Closed by its work window** (`do_spl_work_window_lanes`, `spl-work-window-lanes.func.sh`, SPL-7147: at the hold start the CLI ends, worktree, branch, issue and seat record stay): it counts nothing while closed. If $W$ has nothing else running or waiting, its min is idle and lent (P2). At the open edge `do_spl_agent_restart CAUSE=work-window` brings the **same admitted lane** back; it is not a new lane, so the placer never sees it and the share never holds it (P4: the share neither closes a lane nor keeps a lane its own window closed from coming back). Its usage counts from its first sample and it is in $\text{Pending}(W)$ until then. The overshoot this allows is bounded by the lanes the window closed.
  - **Paused** (`fleet_lanes.state = 'paused'`, `rdb 0354`, SPL-7196: the topic's Pause; *"a paused lane is an open lane"*): it keeps its seat and is attributed like a live lane, its CPU/RAM counts at whatever it uses, it is never in $\text{Pending}$, and the shown agent count lists it apart (`agents_paused`).
- **Rollout fallback**: a shared box that has not sent `lane_usage` yet (older binary) contributes a proportional estimate (`lanes_of_W_on_b / lanes_on_b` × the box's busy CPU and used RAM from `box_stats`), marked `estimated: true` in the status payload, never silently `0`.

### 2.4 Shown, Never Enforced (`0da03d71`, `efff122b`)

The status payload and the WUI show two more meters per workspace. Neither holds a lane.
- **Live agents**: unique `(box_id, agent_id)` pairs of $W$ on $b \in \mathcal{P}$, non-role-seat, counted with the shared-pool dedup rule: $L(W)$ = open `fleet_lanes` rows (`tenant_id = op`, `fleet = 'main'`, `state IN ('live', 'paused')`, fresh by `fleet_lanes_view.go:35`, `agent_box` $\in \mathcal{P}$, `COALESCE(work_tenant, op) = W`; `work_tenant` stamped by row B1b on the lane put, `putLane` in `internal/hub/box_lane_state.go`, with the `topicWorkspace` lookup; `NULL` = `op`'s own, and a put whose lookup finds nothing keeps the stored stamp while the topic is the same); $R(W)$ = roster rows (`tenant_id = W`, `box_id` $\in \mathcal{P}$, `last_hello_at >= now - CapPresenceTTL`) whose pair is in no $L(w)$; $\text{Agents}(W) = |L(W) \cup R(W)|$, shown as `agents_live` and `agents_paused`. The same attribution decides which workspace a lane's CPU/RAM and $\text{Pending}$ belong to, so `op` is never charged for a fleet lane working for $W$.
- **AI tokens / cost**: from `fleet_token_burn_events` (`rdb 0199` + `0229`), `box_tag` $\in \mathcal{P}$, `COALESCE(work_tenant, op) = W`: the sum of `cost_micros` and tokens in $W$'s current window and in its local day; unpriced rows surface as `unpriced_tokens`, never as `$0` (spec 123 honest-empty rule).

### 2.5 The Admission Rule

A new lane (a placement, or a desk seat on a shared box) for workspace $W$ at instant $t$ gets one verdict. $S$ is the set of workspaces with **work waiting**, defined once in §2.6 for both gates. For a member of $G$ every comparison in this table is at group level: $\text{Used}$, $\text{Min}$, $\text{Max}$ and membership of $S$ are $G$'s.

| # | Condition (first match wins) | Verdict | Meaning |
|---|---|---|---|
| 1 | role seat (`agentid.IsRoleSeat`) or `Class: ci` (trunk-red fix) | `admit` (`bypass`) | `b7b2cac1` Q4 B. Its CPU/RAM still counts (a `ci` lane under its workspace; a role seat under none, §2.3). |
| 2 | $\text{Used}(W) \ge \text{Max}(W,t)$ | `hold` (`at_max`) | P3: no new lane, even on an idle cluster. |
| 3 | $\text{Used}(W) < \text{Min}(W,t)$ | `admit` (`below_min`) | The min is guaranteed while work waits (`306bfe5d` Q1 A). |
| 4 | $\text{Min}(W,t) \le \text{Used}(W) < \text{Max}(W,t)$ and some $V \in S$ (§2.6, not stalled), $V \ne W$ at group level (two members of $G$ never hold each other), has $\text{Used}(V) < \text{Min}(V,t)$ | `hold` (`min_owed:<V>`) | The lent min goes back: $W$ does not start its next new lane while $V$ waits below its min. $W$'s running lanes are untouched (P4). |
| 5 | otherwise | `admit` (`above_min`) | Free capacity nobody else needs (`306bfe5d` Q1b A). |

- **Order**: the placer offers `below_min` rows first (lowest $\text{Used}/\text{Min}$ first), then `above_min` rows and the rows of a stalled workspace (§2.6); within each tier the work-class band pick (`spl_spawn_place_band`) chooses as today.
- **Only bypasses are rows 1**: R7 review seats, `SPAWN_URGENT=1` and owner `SPAWN_BYPASS` get the verdict of rows 2–5 like any lane (`b7b2cac1` Q4 B).
- **Hardware first**: an `admit` still goes through `do_spl_box_pick`; a full cluster holds every workspace, guaranteed or not.

*Example* (pool 32 cores, 128 GiB; `csitea` Mon–Fri `08:00–18:00` min 75 / max 100, else min 30 / max 100; `ws-other` unscheduled, so in $G$: min 25 workday, 70 otherwise). Tuesday `10:00`, `ws-other` idle, `csitea` at 90% (`above_min`, nobody waiting below min). `ws-other` queues an ask at 0% < 25%: on the next tick `csitea`'s new asks get `min_owed:ws-other`, `ws-other`'s ask places first; `csitea`'s running lanes keep running and the 90% falls as they finish. At `18:00` `csitea`'s min drops to 30 and $G$'s rises to 70.

### 2.6 The Waiting Set $S$ and the Stall Bound (W2)

**One definition, both gates.** $S$ = the workspaces (members of $G$ as $G$) with at least one queued row that, on the placer's latest tick, **passed every other placer hold** (`paused`, `work_window`, `agy`, `away`, `pin`, `agy_box`, `dark`, `after`; §1.1 row 3) **and carries a stored `work_tenant`**. Not in $S$: a row held by any of those holds (e.g. a refactor row in its work window), a `Class: ci` row (it passes anyway, §2.5 row 1), and a row with `work_tenant IS NULL` (queued before row B5 stamps every new row; B5 stamps `op` when the topic names no other workspace).

- **The placer computes $S$** each tick right after `spl_spawn_place_after_hold` and publishes it with its one status call (`--waiting`, §3.2). The hub stores the published set in `cluster_share_waiting` (§4.3), replaced whole on each tick.
- **The hub reads the same $S$**: `clusterShareGate` uses the stored set when it is at most `waiting_max_age_s` old (cnf, default `180`); older or empty (placer down, no orch holder), $S$ is only the workspace being seated. The hub never derives $S$ from `fleet_asks` itself.
- **Stall bound.** A workspace $V$ in $S$ below its min is offered first (§2.5 order), but its row may not start: `spawn-window.sh` returns `10` (HOLD) on cordon or `pick=hold`, `do_spl_box_pick` finds no box with the vendor's CLI (`nokind`), or the memory floor `SPAWN_MEM_FLOOR_MB` (`spawn-window.sh:378`) refuses. The placer counts, per workspace, consecutive launch tries of its `below_min` rows that did not start a lane. At `min_owed_stall_tries` (cnf, default `3`) it publishes $V$ as **stalled** for `min_owed_stall_min` (cnf, default `30`) minutes: while stalled, $V$ gives no other workspace `min_owed` (§2.5 row 4) and its rows move behind the `above_min` rows. A lane of $V$ that starts, or $V$ leaving $S$, resets the count; when the stall time ends $V$ gets new tries.
- **Why**: "guaranteed when the workspace has work waiting" (`306bfe5d`) means work that can start. Without the bound, one row that can never start would hold every other workspace above its min indefinitely (c-062 W2). The bound and its defaults are this spec's mechanism, not owner text.

---

## 3. Enforcement Mechanics and Interaction With Existing Controls

### 3.1 Layered Enforcement Flow

```text
  Queued ask (do_spl_spawn_enqueue)            Desk seat attempt (do_spl_desk_up)
                │                                             │
                ▼                                             ▼
  1. PLACER (do_spl_spawn_place, 1 min)        2a. HOST COURTESY PRE-CHECK
     after its other holds, one hub call:          `spool cluster-share check`
     `spool cluster-share status               (shared box only; dedicated -> skip)
        --waiting <ws,...>`                                   │
                │                                             ▼
     verdict per workspace (§2.5)              2b. HUB AUTHORITY (SetRoster, ws.go)
                │                                  inTenant(tx) -> botSeatGate
      ┌─────────┼──────────────┐                   -> vendorCapGate -> clusterShareGate:
      ▼         ▼              ▼                   pg_advisory_xact_lock + asOperatorInTx
   at_max /  below_min     above_min               read pool + Used + Min/Max + S
   min_owed  (tier 1)      (tier 2)                (restores RLS)
   HOLD row  band pick ->  band pick ->                       │
   (.place.wait; do_spl_box_pick                   verdict hold (shared box only)?
   other ws  across all pool boxes                 ┌──────────┴──────────┐
   pass)                                           ▼                     ▼
                                                  YES                    NO
                                              admitUnderCaps:        Commit roster
                                              keep already-seated,   & broadcast
                                              leave new addition out
```

### 3.2 Where the Rule Is Enforced (and the RLS / Attribution Boundary)

1. **Placer before launch (`do_spl_spawn_place`, `spl-spawn-place.func.sh`) — the primary authority for fleet worker lanes**:
   - New filter `spl_spawn_place_ws_share_hold`, called inside `spl_spawn_place_tick` after the last existing hold, `spl_spawn_place_after_hold` (`:404` on `09872709a`), so the rows it sees already passed `spl_spawn_place_work_window_hold` (`:398`, SPL-7147) and the other holds; it runs before `spl_spawn_place_line` (`:405`). (v0.3 named `spl_spawn_place_refactor_hold`, which SPL-7147 replaced in the tick.)
   - Makes **one** hub call per tick: `spool cluster-share status --waiting <ws,...>` (`lane_op cluster_share_status`), where `--waiting` lists $S$ (§2.6) with each member's stall state; the hub stores it for `clusterShareGate`. Returns `{pool: {...}, workspaces: {W: {min_pct, max_pct, window, used: {cpu_pct, ram_pct, pending_pct, share_pct, estimated}, verdict, reason, agents_live, tokens: {...}}}}` (§5.2).
   - Each queued ask carries `work_tenant` (stamped on `fleet_asks` by `do_spl_spawn_enqueue` from `ASK_DISCUSSION`/topic, `op` when none). `Class: ci` rows skip the filter (§2.5 row 1).
   - **Launch outcome**: after a try of a `below_min` row the filter records whether a lane started (the launcher's exit, `10` = HOLD) for the stall count of §2.6.
   - A row whose workspace's verdict is `hold` is removed from *this tick's* candidates and its `.place.wait` line is written (published to the WUI Queue tab via `spl_spawn_place_holds_send`, call `:329`, def `:2364`), e.g. `workspace csitea at its max (100%, Mon-Fri 08:00-18:00 Europe/Berlin): cpu 61% ram 100%` or `workspace csitea above its min (75%): ws-other waits below its min`.
   - **Other workspaces are never blocked**: held rows are filtered out before `spl_spawn_place_line`, so another workspace's row moves to the front of the same tick.
   - **Idle filler (`do_spl_spawn_fill`)**: asks `cluster-share status` for the target workspace before writing a brief or calling `do_spl_spawn_enqueue`; it fills only for a workspace whose verdict is `admit`.
   - **Hub unreachable (fail-open)**: logs one `WARN` and skips the share hold for that tick (as `spl_spawn_paused_why` does, `spl-spawn-place.func.sh:1326`, WARN at `:1341`); the published $S$ then ages out at the hub (§2.6).

2. **Hub at desk seat (`SetRoster` + `do_spl_desk_up`) — authoritative gate for direct workspace roster additions on shared boxes**:
   - **Why `asOperatorInTx`**: `SetRoster` (`internal/store/postgres.go:374`) runs inside `s.inTenant(ctx, tenant, ...)` (`internal/store/rls.go:44`), where tenant RLS hides `fleet_desk_boxes` (`0230_fleet_seating.sql:45-52`), other tenants' `box_stats` (`0117_box_stats.sql:45-52`), `op`'s `fleet_lanes` (`0096_fleet_lanes.sql:33-40`), `box_lane_usage`, `cluster_share_waiting` and `workspace_cluster_shares` of other workspaces. `clusterShareGate` reads them via **`s.asOperatorInTx(ctx, tx, ...)`** (`internal/store/rls.go:393-406`, through `clusterShareMeasure`, which `TestOperatorScopeCallers` already lists, so the gate needs no entry of its own — never `asOperatorQuery`, which takes a second pool connection and deadlocks under concurrency, `rls.go:391-392`). `asOperatorInTx` restores `app.rls_scope` before `SetRoster`'s tenant-scoped `DELETE`/`INSERT` batch.
   - **Attribution**: a direct workspace desk (`TENANT_ID=W`) announces with `tenant = W` and is judged as $W$. When `tenant == op`, only `op`'s own usage counts (`COALESCE(work_tenant, op) = op`); fleet lanes working for another $W$ were gated by the placer and are charged to $W$, never to `op`.
   - **$S$ at the hub**: the placer's published set of §2.6 (fresh within `waiting_max_age_s`), plus the workspace being seated; never every `queued` `fleet_asks` row.
   - **Gate order inside `SetRoster`**:
     - Runs after `botSeatGate` and `vendorCapGate` (`postgres.go:380`, `memory.go:348`).
     - Fast exit 1: no *new* non-role-seat additions beyond `had` -> `nil` (never unseats an existing agent).
     - Fast exit 2: `box` not in $\mathcal{P}$ (or `pins.box_mode = 'dedicated'`) -> `nil`.
     - Serialisation: `pg_advisory_xact_lock(hashtext('cluster_share_gate'))` on `tx`, so of two workspaces of $G$ announcing concurrently from two shared boxes the second sees the first's committed seat in $\text{Pending}(G)$. Two calls of one workspace already wait for its `tenants` row (`botSeatGate`).
     - **A failed read never refuses anybody and never fails `SetRoster`**: the gate's work in Postgres runs in a savepoint. On an error (a read, a bad stored schedule, a lock wait over 2 s) it rolls back to the savepoint, which also gives the lock and the operator scope back, logs one line (`cluster.share.gate` with the error) and admits. `Memory` admits and logs the same way. Only a real `*ErrClusterShareExceeded` holds, and a cancelled context still ends the call. The 2 s are a `lock_timeout` of the gate alone, put back after it.
     - **The switch**: cnf `env.cluster_share.enabled` (off) with its numbers reaches the hub as `SPOOL_HUB_CLUSTER_SHARE_*` by an apply of step `030-cloud-run-hub`. The hub reads it once at its start, before it serves, and logs on or off. On with a missing or bad number, or with no operator workspace, it logs one error line that names the key, stays off and still starts.
     - Evaluates §2.5 for each new agent in turn, with the new agents before it in $\text{Pending}(W)$ and never the agent itself: row 2 asks about $\text{Used}(W)$ before the new lane, so $W$ gets its last seat. One held agent holds the whole call; the hub then seats them one by one.
     - Missing data never refuses anybody: a `hold` that rests on an estimated use (§2.3, rollout fallback) is let go, and the hub logs the workspace and its silent boxes. On $W$'s own estimated use the agent is admitted. A min owed to a workspace of estimated use is left out and the rule asked again, so a measured debt behind it still holds. The agents after it in the same call are judged too.
     - On any other `hold` returns `store.ErrClusterShareExceeded{Workspace, Reason, MinPct, MaxPct, UsedPct, Window}`.
     - `ws.go` (`onAnnounce:535`, `seatRoster:578`) handles it like `ErrVendorCapExceeded`: `admitUnderCaps` (`ws.go:618`) keeps all already-seated agents and leaves out the excess additions with a structured log line. On this error the hub never refuses the box's whole roster, on a hello or on an announce: one log line names the workspace, the reason and the agents left out.
   - **Host courtesy pre-check in `do_spl_desk_up`** (`spl-desk-up.func.sh:113`, after `spl_desk_cap_check`): `spool cluster-share check --tenant "$tenant"` on shared boxes (skipped when `<SPL_WS_BASE>/claim` exists or the agent dir already exists); exits `1` with a `FATAL` naming the verdict when it is `hold`.

3. **The CPU/RAM gauge**: measured every 5 minutes on every shared box (`do_post_box_stats` -> `box_stats_put` -> `box_lane_usage`), stamped with `work_tenant` on the hub, summed over $\mathcal{P}$, read by both gates above. It never kills or renices a process (N3).

### 3.3 Window Switch Behaviour (example `csitea`: Mon–Fri `08:00–18:00` min 75 / max 100, else min 30 / max 100, `Europe/Berlin`)

| Transition | Min / Max change | Running lanes | Queued asks |
|---|---|---|---|
| **Mon–Fri `18:00`** | `csitea` min 75 -> 30; $G$'s min 25 -> 70 | **No mass stop.** Nothing is killed, paused or unseated. | `csitea` above 30% gets `min_owed` as soon as a workspace of $G$ waits below 70%; while nobody else waits it stays `above_min` up to its max. |
| **Mon–Fri `08:00`** | `csitea` min 30 -> 75; $G$'s min 70 -> 25 | Other workspaces' lanes drain naturally; none preempted. | On the next 1-min tick `csitea` below 75% with work waiting is `below_min`: its rows go first, others above their min get `min_owed:csitea`; launches keep the placer's `3..10 min` gap. |
| **Fri `18:00` -> Mon `08:00`** | Defaults (min 30 / max 100) all weekend | No stop. | Same rule all weekend. |
| **DST change (CET <-> CEST)** | Always `08:00` / `18:00` local | Unaffected. | Evaluated via Go `time.LoadLocation("Europe/Berlin")` / `TZ=Europe/Berlin date`; never a fixed UTC offset. |

No counter resets at a window switch: the measure is the live CPU/RAM sample, not a window total.

### 3.4 Interaction With Existing Guards and Bands

| Existing control | Precedence & interaction with Spec 199 |
|---|---|
| **Fleet load guard** (`do_spl_box_pick`: `low`/`aim`/`high`/`overflow`, disk `>= 85%`, cordon, degraded/recovering, CI busy, vendor weekly quota) | **Hardware safety always wins.** The share filter runs *before* `do_spl_box_pick` as a per-workspace row filter; an `admit` row is still placed by `do_spl_box_pick` (`low -> aim -> high -> least-over`) and still holds if every box is over overflow/disk/cordon/quota. |
| **Per-box agent ceiling** (`SPOOL_AGENT_CEILING=40`) | A hardware guard, not the share. Today `do_spl_box_pick` skips CI-busy boxes at `agents_live >= $cc.max_agents` (`spl-box-pick.func.sh:258-259,300`), while the non-CI `SPOOL_AGENT_CEILING=40` check runs only on the orch box (`spl-spawn-place.func.sh:944`, `:1039`). Row B5h extends the per-box `capped` check to every shared box, so the placer keeps placing onto other shared boxes when the orch box is full. |
| **Work-class bands** (`do_spl_spawn_share`: `SPL_SPAWN_BANDS_DAY` / `_NIGHT`, `spl_spawn_place_band`) | **Nested inside the share tiers.** `spl_spawn_place_ws_share_hold` removes held rows and orders `below_min` before `above_min`; `spl_spawn_place_band` picks within a tier. Bands never override a share verdict. |
| **Work windows** (SPL-7147, spec 166 row B10: `spl_spawn_place_work_window_hold`, `spl-spawn-place.func.sh:398`, def `spl-work-windows.func.sh:218`; `do_spl_work_window_lanes`; cnf `env.rhythm.work_windows`, default refactor and perf held Mon–Fri `08–20` `Europe/Berlin`, bug never) | **Independent AND filter, applied first.** A row held by its work window stays queued and is not in $S$ (§2.6). A running lane its window closes leaves its workspace's usage; its restore at the open edge is the same admitted lane and is not held by the share (§2.3). The share never closes or restores a lane itself. |
| **Spec 147 (`tenant_agent_caps`) & M4 (`seats_bots`)** | **Independent AND gates in `SetRoster`**: `botSeatGate` -> `vendorCapGate` -> `clusterShareGate`; strictest wins. |
| **Bypasses** (`b7b2cac1` Q4 B) | Only role seats and `Class: ci` pass the share (§2.5 row 1). Logged R7 review seats, `SPAWN_URGENT=1` and owner `SPAWN_BYPASS` get the normal verdict; `SPAWN_BYPASS` keeps its other effects outside spec 199. |

---

## 4. Data Model and Configuration (`cnf`) Sketch

### 4.1 Design Decision: Schedules in Hub DB, Org-Neutral Defaults in `cnf`

Per `developer-guide.md` §2.5.1 and `csi-spl-cnf/csi-spl/all.env.yaml:316` (*"tenant ids are not committed"*), this repository is public and workspace slugs never live in git cnf; a box-local YAML file also cannot serve cluster-wide reads or the hub `SetRoster` gate. Following Spec 147 (`tenant_agent_caps`, `rdb 0212`) and Fleet Load (`rdb 0118`):
- **Hub PostgreSQL (`workspace_cluster_shares`)** is the single source of truth for per-workspace min/max schedules, written by operator admins via API/CLI (`b7b2cac1` Q7 A) and audited in `operator_audit`.
- **`csi-spl-cnf/csi-spl/all.env.yaml`** holds only **org-neutral engine knobs** under `env.cluster_share` (validated by `EnvModels/all.py`).

### 4.2 `cnf` Sketch (`csi-spl-cnf/csi-spl/all.env.yaml`)

```yaml
env:
  cluster_share:
    # Master switch for cluster-wide workspace share enforcement (spec 199).
    enabled: false
    # Default IANA timezone when a workspace schedule omits one (matches env.rhythm.timezone).
    timezone: Europe/Berlin
    # Per-lane estimate added to Used(W) for a lane started after its box's latest sample,
    # used only until box_lane_usage holds 24 h of data (then the pool median is used).
    lane_estimate:
      cpu_cores: 1.0
      ram_mb: 2048
    # Max age of box_stats / box_lane_usage samples for pool membership (seconds).
    sample_max_age_s: 900
    # Max age of the placer's published waiting set S at the hub (seconds, §2.6).
    waiting_max_age_s: 180
    # Stall bound (§2.6): failed launch tries of a below-min workspace's rows
    # before it is stalled, and how long it stays stalled (minutes).
    min_owed_stall_tries: 3
    min_owed_stall_min: 30
    # Behaviour if the hub is unreachable during a placer tick: true = fail-open with WARN.
    fail_open: true
```

The two `lane_estimate` numbers and the stall and waiting defaults are starting values for row B2 to replace with a measurement (the median per-lane `own_pct + child_pct` and `rss_mb + swap_mb` of a week of `do_box_proc_sample` `proc-<YYYYMMDD>.tsv` on a fleet box, cited in the B2 commit). No token, cost, budget or agent-share key exists (§2.4).

*Example schedule written into `workspace_cluster_shares` for `csitea` via `PUT /v1/operator/workspaces/csitea/cluster-share` (operator data, not git; reading A of §2.2):*

```json
{
  "workspace_id": "csitea",
  "timezone": "Europe/Berlin",
  "default_min_pct": 30,
  "default_max_pct": 100,
  "windows": [
    {
      "days": [1, 2, 3, 4, 5],
      "start": "08:00",
      "end": "18:00",
      "min_pct": 75,
      "max_pct": 100
    }
  ],
  "enabled": true
}
```

### 4.3 Database Migration Sketch (`<next>_workspace_cluster_share.sql`)

Latest migration measured for v0.2 was `0344_agent_split_kind_reporting.sql`; on `09872709a` it is `0354_fleet_lanes_paused.sql`. Row B1a claims the next number with `DRY_RUN=0 ./run -a do_rdb_migration_next` before creating the file.

```sql
-- <next>_workspace_cluster_share.sql — Per-workspace cluster share min/max schedules,
-- per-lane CPU/RAM usage samples, and stored work_tenant on fleet_asks / fleet_lanes
-- (Spec 199, SPL-7152). Forward-only, additive, idempotent.
-- DEPLOY ORDER: apply before rolling the hub image that reads these tables/columns.

SET LOCAL lock_timeout = '5s';

-- 1. Per-workspace min/max schedules (operator writes, workspace reads own).
--    windows: [{days, start, end, min_pct, max_pct}], validated by the API (§5.2);
--    the cross-workspace sum-of-min rule is checked on write (§4.4), not by a CHECK.
CREATE TABLE IF NOT EXISTS workspace_cluster_shares (
    tenant_id          text         PRIMARY KEY
        REFERENCES tenants(tenant_id) ON DELETE CASCADE,
    timezone           text         NOT NULL DEFAULT 'Europe/Berlin'
        CHECK (length(timezone) BETWEEN 1 AND 64),
    default_min_pct    integer      NOT NULL DEFAULT 0
        CHECK (default_min_pct BETWEEN 0 AND 100),
    default_max_pct    integer      NOT NULL DEFAULT 100
        CHECK (default_max_pct BETWEEN 0 AND 100),
    windows            jsonb        NOT NULL DEFAULT '[]'::jsonb
        CHECK (jsonb_typeof(windows) = 'array'),
    enabled            boolean      NOT NULL DEFAULT true,
    created_at         timestamptz  NOT NULL DEFAULT now(),
    updated_at         timestamptz  NOT NULL DEFAULT now(),
    updated_by         text         NOT NULL CHECK (length(updated_by) BETWEEN 1 AND 64),
    CHECK (default_min_pct <= default_max_pct)
);

ALTER TABLE workspace_cluster_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_cluster_shares FORCE ROW LEVEL SECURITY;

-- Workspace members may READ their own workspace's schedule only.
CREATE POLICY tenant_scope ON workspace_cluster_shares
    FOR SELECT
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));

-- Only operator scope may write or read across all workspaces.
CREATE POLICY operator_scope ON workspace_cluster_shares
    FOR ALL
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- 2. Per-lane CPU/RAM samples pushed on each box's 5-min box_stats tick.
-- Operator-scope only (same shape as fleet_token_burn_events, rdb 0199/0229);
-- pruned alongside box_stats (30-day retention).
CREATE TABLE IF NOT EXISTS box_lane_usage (
    id          bigserial    PRIMARY KEY,
    box         text         NOT NULL CHECK (box ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    writer_box  text         NOT NULL CHECK (writer_box ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    at          timestamptz  NOT NULL,
    agent_id    text         NOT NULL CHECK (length(agent_id) BETWEEN 1 AND 100),
    work_tenant text         NULL CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    cpu_cores   real         NOT NULL CHECK (cpu_cores >= 0 AND cpu_cores <= 100000),
    rss_kb      bigint       NOT NULL CHECK (rss_kb >= 0),
    swap_kb     bigint       NOT NULL CHECK (swap_kb >= 0)
);

CREATE INDEX IF NOT EXISTS box_lane_usage_box_at
    ON box_lane_usage (box, at DESC);
CREATE INDEX IF NOT EXISTS box_lane_usage_work_tenant_at
    ON box_lane_usage (work_tenant, at DESC) WHERE work_tenant IS NOT NULL;
CREATE INDEX IF NOT EXISTS box_lane_usage_at
    ON box_lane_usage (at);

ALTER TABLE box_lane_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE box_lane_usage FORCE ROW LEVEL SECURITY;

CREATE POLICY operator_scope ON box_lane_usage
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- 3. The placer's published waiting set S (spec 199 §2.6), replaced whole each tick;
-- read by clusterShareGate when published_at is fresh. Operator scope only.
CREATE TABLE IF NOT EXISTS cluster_share_waiting (
    tenant_id      text         PRIMARY KEY CHECK (tenant_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    published_at   timestamptz  NOT NULL,
    stalled_until  timestamptz  NULL
);

ALTER TABLE cluster_share_waiting ENABLE ROW LEVEL SECURITY;
ALTER TABLE cluster_share_waiting FORCE ROW LEVEL SECURITY;

CREATE POLICY operator_scope ON cluster_share_waiting
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- 4. Stored target workspace on fleet_asks and fleet_lanes (NULL = operator's own work;
-- on fleet_asks NULL = queued before row B5, never in S)
-- so clusterShareGate (SetRoster via asOperatorInTx) and cluster_share_status
-- attribute usage, Pending and the waiting set S in one SQL query each.
ALTER TABLE fleet_asks
    ADD COLUMN IF NOT EXISTS work_tenant text NULL
        CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');

ALTER TABLE fleet_lanes
    ADD COLUMN IF NOT EXISTS work_tenant text NULL
        CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');

CREATE INDEX IF NOT EXISTS fleet_lanes_work_tenant_live
    ON fleet_lanes (work_tenant) WHERE state = 'live' AND work_tenant IS NOT NULL;
```

**Audit trail**: every `PUT` / `DELETE` on `workspace_cluster_shares` appends a row to `operator_audit` (`rdb 0115`) with `action` in `{"set_cluster_share", "delete_cluster_share"}` and `detail` carrying `{previous, next}`. A refused overcommit writes nothing.

### 4.4 The Overcommit Check (`b7b2cac1` Q5 B)

On every `PUT` (and on `enabled` turning `true`), in the writing transaction:
1. `pg_advisory_xact_lock(hashtext('cluster_share_schedule'))`, so two concurrent writes cannot each pass alone and overcommit together.
2. Load every enabled schedule (the candidate replaces the stored row of its workspace).
3. $\sum_W \text{Min}(W,t)$ is piecewise constant and changes only at a window start or end of some workspace. Evaluate it at every such boundary instant, converted to UTC from each schedule's own `tz`, over the next 371 days from now (53 weeks: covers both DST changes of every timezone and every weekday).
4. If any instant has a sum above 100, return `400 schedule_overcommit` with `{at: <first instant, RFC 3339>, sum_min_pct, workspaces: [{workspace_id, min_pct}]}`. Maxima are not summed.

`DELETE` and lowering a min never overcommit and skip step 3. A sum of exactly 100 is valid and leaves $G$ a min of 0.

---

## 5. API Routes, Wire Frames, and WUI Read-Only View

### 5.1 Access Matrix (Who Sees Which Share)

| Caller | Routes accessible | What they see | May edit? |
|---|---|---|---|
| **Operator workspace admin** (`operatorActor` / `operatorAuth`, spec 074) | `GET /v1/operator/cluster-share`, `GET\|PUT\|DELETE /v1/operator/workspaces/{id}/cluster-share`; CLI `spool cluster-share set\|delete` | Full cluster pool (shared boxes, total cores / RAM), every workspace's min/max schedule, live CPU/RAM share, verdict, shown-only agents and tokens/cost, and the dedicated-box exclusion count. | **Yes** (audited) |
| **Operator workspace read-only** (`operatorReader`, e.g. `product_owner`) | `GET /v1/operator/cluster-share`, `GET /v1/operator/workspaces/{id}/cluster-share` | Full cluster-wide read-only snapshot (`can_edit: false`). | No (`403`) |
| **Regular workspace member / admin** (`membersActor`, `rbac.TopicsRead`, matching `GET /v1/tenant/agent-caps`) | `GET /v1/tenant/cluster-share` | **Own workspace only**: schedule, active window, own min / max / used %, verdict, own agents and tokens/cost (`can_edit: false`). **Never** other workspaces' names/shares/usage and **never** shared-box names. | No (`403` on operator routes; `405` on non-GET tenant route) |
| **Shared operator box** (`role=cli`) | `lane_op cluster_share_status` | Full cluster snapshot for `do_spl_spawn_place` and `do_spl_spawn_fill`. | Read-only |
| **Regular workspace box** (`role=cli`) | `lane_op cluster_share_status` | Own workspace's verdict only (for the `do_spl_desk_up` courtesy pre-check). | Read-only |

### 5.2 HTTP Route Contracts

- **`GET /v1/operator/cluster-share`**: the cluster-wide snapshot:
  ```json
  {
    "as_of": "2026-12-03T10:15:00Z",
    "pool": {
      "boxes": ["box-a", "box-b"],
      "dedicated_excluded": 1,
      "cpus": 32,
      "mem_total_kb": 134217728,
      "sum_min_pct": 75,
      "waiting_published_at": "2026-12-03T10:14:00Z"
    },
    "workspaces": [
      {
        "workspace_id": "csitea",
        "scheduled": true,
        "timezone": "Europe/Berlin",
        "active_window": {"label": "Mon-Fri 08:00-18:00", "start": "2026-12-03T07:00:00Z", "end": "2026-12-03T17:00:00Z"},
        "min_pct": 75,
        "max_pct": 100,
        "used": {"cpu_pct": 41.2, "ram_pct": 52.0, "pending_pct": 3.1, "share_pct": 55.1, "estimated": false},
        "waiting": true,
        "stalled_until": null,
        "verdict": "admit",
        "reason": "below_min",
        "shown": {
          "agents_live": 18,
          "agents_paused": 1,
          "tokens": {"window_cost_micros": 18500000, "day_cost_micros": 22100000, "unpriced_tokens": 0}
        }
      },
      {
        "workspace_id": "(unscheduled)",
        "scheduled": false,
        "members": 3,
        "min_pct": 25,
        "max_pct": 100,
        "used": {"cpu_pct": 9.0, "ram_pct": 12.5, "pending_pct": 0, "share_pct": 12.5, "estimated": false},
        "waiting": false,
        "verdict": "admit",
        "reason": "below_min"
      }
    ],
    "can_edit": true
  }
  ```
  `verdict` is `admit | hold`; `reason` is `bypass | below_min | above_min | at_max | min_owed:<workspace_id>`. In the operator view the group $G$ is one row and its members are listed with their own usage; the tenant view never names another workspace (a tenant sees `min_owed` without the id).
- **`GET|PUT|DELETE /v1/operator/workspaces/{id}/cluster-share`** (+ `OPTIONS`): CRUD on one workspace's schedule. Validates IANA timezone, ISO weekdays `1..7`, `HH:MM`, non-overlapping windows of the workspace, `0..100` percentages and `min_pct <= max_pct` (`400 bad_schedule`); the sum of minimums across workspaces (`400 schedule_overcommit`, §4.4); `403 operator.workspaces` for a non-operator; `404 not_found` for an unknown workspace. `GET` and `PUT` answer `{workspace_id, schedule, updated_at, updated_by, can_edit}`; a workspace with no schedule answers `200` with `schedule: null`, and its `DELETE` `404`. The `PUT` body is the schedule of §4.2: an absent field is the table's default (max 100, enabled), an absent `timezone` is refused. `503 not_migrated` before rdb 0450.
- **`GET /v1/tenant/cluster-share`** (+ `OPTIONS`): the caller's own workspace's schedule, active window, `min_pct`, `max_pct`, `used`, `verdict`, `reason` (without other ids), shown-only agents and tokens/cost, `status` (`ok` | `at_max` | `min_owed` | `dedicated_only`) and `can_edit: false`. Omits `pool.boxes` and every other workspace's data.
- **CLI** (`cmd/spool/cluster_share.go`): `spool cluster-share status [--waiting ws,...]`, `check --tenant <ws>` (exit `0` admit, `3` hold), `set --tenant <ws> --file <schedule.json>`, `delete --tenant <ws>` (operator only; the same validation and error codes as the routes). `get --tenant <ws>` prints the stored schedule as the `GET` route answers it. `get`, `set` and `delete` call the hub as the env's service account (its key file in `$GOOGLE_APPLICATION_CREDENTIALS`, audience `$SPOOL_HUB_OPERATOR_AUDIENCE`) and exit `0` done, `1` refused by the hub or no answer, `2` wrong use; `status` and `check` are not built yet. A window sent without `max_pct` is stored with `0` (no new shared work in it), not `100`, and is refused when its `min_pct` is above 0.

### 5.3 WUI Read-Only View (`b7b2cac1` Q7 A)

1. **Operator view (`MonitoringAllocation.vue` on `/monitoring/boxes`)**:
   - A lazy-loaded **Cluster Share** block (`ClusterShareCard.vue`) beside the fleet-load allocation cards (`MonitoringAllocation.vue:15-43`), visible only to operator readers/admins (`GET /v1/operator/cluster-share`).
   - Pool totals (shared boxes, cores, RAM, excluded dedicated count, sum of active minimums) and a read-only table: Workspace, Active window, Min %, Max %, CPU %, RAM %, Used %, Verdict (`Below min` / `Above min` / `At max` / `Gives back min`), and, marked as shown only, Live agents and Tokens/cost (window, day).
2. **Workspace view (`csi-spl-wui/src/pages/tenant-settings/agents.vue`)**:
   - A read-only **Cluster Share** section beneath the spec 147 "Workspace Agent Capacity" table (`agents.vue:49-69`), reading `GET /v1/tenant/cluster-share`: the schedule (e.g. `Mon–Fri 08:00–18:00 Europe/Berlin: min 75% · max 100% · other times: min 30% · max 100%`), the current window, own CPU %, RAM %, Used % against min and max, a status badge (`Within min` / `Above min` / `At max` / `Gives back min` / `Dedicated box`), and the shown-only agents and tokens/cost. Hidden gracefully if the hub does not serve the route.
3. **No edit controls** in this wave; the operator schedule editor is row B9, later (N7).
4. **i18n & perf budget**: every visible string under `cluster_share.*` keys in all 19 locale files of `csi-spl-wui/i18n/locales/*.json`, checked by `do_spl_lang_review_gct` and the `i18n-parity` / `i18n-no-raw-text` unit tests. `ClusterShareCard.vue` and `utils/cluster-share.mjs` load lazily only on `/monitoring/boxes` and `/tenant-settings/agents`, keeping `ci_initial_gzip_kb` within the 155 KB ceiling.

---

## 6. Tests, Acceptance Criteria, and Red Controls

### 6.1 Acceptance Criteria

Fixture pool unless stated: shared boxes `box-a`, `box-b`, 16 cores and 64 GiB each (pool 32 cores, 128 GiB); `csitea` scheduled Mon–Fri `08:00–18:00` min 75 / max 100, else min 30 / max 100; `ws-other`, `ws-third` unscheduled (group $G$).

- **AC-01 (Cluster-Wide Sum Across Boxes)**: `csitea` lanes using 14 cores on `box-a` and 10 on `box-b` give `cpu_pct = 75` (24/32), not two per-box figures; with RAM lower, `share_pct = 75`.
- **AC-02 (Schedule Windows & DST)**: `csitea`'s `(min, max)` is `(75, 100)` at `2026-12-03T07:00:00Z` (08:00 CET) and `2026-07-02T06:00:00Z` (08:00 CEST), and `(30, 100)` at `2026-12-03T17:00:00Z` (18:00 CET), `2026-07-02T16:00:00Z` (18:00 CEST) and Saturday `2026-12-05T10:00:00Z`.
- **AC-03 (No Mass Stop at `18:00`)**: `csitea` at 60% with 40 live lanes at `17:59`; at `18:00` (min 30) with a `ws-other` ask waiting at 0%: zero running lanes killed or unseated; `csitea`'s new ask holds with `min_owed:ws-other`; `ws-other`'s ask launches on the same tick.
- **AC-04 (Dedicated Box Exclusion)**: a box pinned `pins.box_mode = 'dedicated'` is excluded from `pool.boxes`, `pool.cpus`, `pool.mem_total_kb` and every `used`; `SetRoster` on it succeeds even when the workspace's `max_pct` is 0.
- **AC-05 (Tokens and Agents Shown, Never Enforced)**: with `csitea`'s window cost at 10× every other workspace's and 50 live agents, and `share_pct` below its min, the verdict is `admit`; the payload carries `shown.tokens` and `shown.agents_live`.
- **AC-06 (Min Guaranteed, Lent Min Returned)**: Tuesday `10:00`, `ws-other` idle, `csitea` at 90% gets `above_min` and places. `ws-other` queues at 0% (< $G$'s min 25): the next tick holds `csitea`'s new ask (`min_owed:ws-other`) and places `ws-other`'s first; no `csitea` lane stops.
- **AC-07 (Above Min Up to Max, Then Hard Ceiling)**: `csitea` with max 90 at 85% and nobody waiting: `above_min`, places. At 90%: `at_max`, holds although 10% of the cluster is idle.
- **AC-08 (Overcommit Refused, Maxima Overlap)**: with `csitea` min 75 Mon–Fri `08:00–18:00`, a `PUT` for `ws-other` with min 30 Mon `17:00–19:00` returns `400 schedule_overcommit` naming the first instant (Mon `16:00:00Z` in winter) and sum 105; the same `PUT` with min 25 succeeds; two workspaces with `max_pct` 100 each are accepted. Two concurrent `PUT`s for two unscheduled workspaces, both Mon–Fri `08:00–18:00`, min 20 and min 10 (each fits alone against `csitea`'s 75, together 105), never both succeed.
- **AC-09 (Bypass List)**: `csitea` at its max: a `Class: ci` ask places and a role seat (`c-002`) seats; an R7 review-seat ask, a `SPAWN_URGENT=1` ask and a `SPAWN_BYPASS` ask hold with `at_max`.
- **AC-10 (Unscheduled Workspaces Share What Is Left)**: `ws-other` and `ws-third` with no schedule form $G$ with min 25 during `csitea`'s workday window and 70 outside it; their summed usage is compared with $G$'s min; an operator schedule for `ws-third` takes it out of $G$ and $G$'s min drops by `ws-third`'s min.
- **AC-11 (Spec 147 AND Spec 199)**: a workspace `below_min` with spec 147 `claude: 1` is still refused a 2nd `claude` seat by `vendorCapGate`.
- **AC-12 (Tenant Isolation & RBAC)**: a `csitea` workspace admin's `PUT /v1/operator/workspaces/csitea/cluster-share` gets `403`; `GET /v1/tenant/cluster-share` returns only `csitea`'s data, no other workspace id (also not inside `min_owed`) and no box name; `POST`/`PUT` on `/v1/tenant/cluster-share` returns `405`.
- **AC-13 (Per-Box Agent Ceiling Does Not Block Other Boxes)**: orch box at 40 windows, `box-b` at 10 and low load: `do_spl_spawn_place` places onto `box-b` instead of holding the queue.
- **AC-14 (Fail-Open on Hub Unreachable)**: `spool cluster-share status` times out: `do_spl_spawn_place` logs one `WARN` and places without the share hold.
- **AC-15 (Fleet-Lane Attribution)**: a live fleet lane on `box-a` with `fleet_lanes.work_tenant = 'csitea'` and its CPU/RAM count under `csitea`, never under `op`, at the placer and at `SetRoster`.
- **AC-16 (Lag Compensation)**: `csitea` at 73% in the latest sample with min 75; a lane placed after that sample adds the lane estimate (`pending_pct > 0`), so a second launch before the next sample is judged on the higher figure; after the next sample `pending_pct` returns to 0 for that lane.
- **AC-17 (System, CI and Role-Seat Processes Excluded)**: `postgres`, `Runner.Worker` (`lane = "-"`) and `c-001`'s processes on `box-a` add nothing to any workspace's `cpu_pct` / `ram_pct`.
- **AC-18 (Stall Bound)**: `ws-other` in $S$ at 0% below its min, `csitea` at 80% (`above_min`); every launch try of `ws-other`'s row returns HOLD (exit 10). `csitea`'s new asks get `min_owed:ws-other` for the first 3 tries; after the 3rd, `ws-other` is stalled for 30 min and `csitea`'s next ask places; a `ws-other` lane that starts clears the stall.
- **AC-19 (One Waiting Set)**: `ws-other`'s only queued row is a refactor row held by its work window (Tue `10:00`), and a legacy row with `work_tenant IS NULL` is queued: neither puts a workspace in $S$, so `csitea` at 80% places at the placer and is seated at `SetRoster`. The hub's $S$ equals the placer's last published set; a set older than 180 s leaves only the workspace being seated in $S$.
- **AC-20 (Work-Window Lanes)**: a `csitea` refactor lane closed at `08:00` by its work window drops out of `csitea`'s CPU/RAM at the next sample; at `20:00` its restore (`do_spl_agent_restart CAUSE=work-window`) starts although `csitea` is at its max, and counts in `pending_pct` until its first sample.
- **AC-21 (Group Level and Paused Lanes)**: `ws-other` and `ws-third` (both in $G$) never get `min_owed` from each other; a paused `csitea` lane keeps its attribution, is counted in `agents_paused`, never in `pending_pct`.

### 6.2 Red Controls (Mandatory per `developer-guide.md` §2.12.1)

| Control | Planted defect (must turn test RED) | Green assertion |
|---|---|---|
| **C1 (Cluster vs. Per-Box)** | Compute `cpu_pct` per box (or take the busiest box) instead of summing over $\mathcal{P}$. | AC-01 reports 87.5% (14/16) or two figures (RED); with the pool sum, 75% (GREEN). |
| **C2 (Dedicated Exclusion)** | Drop the `box_mode != 'dedicated'` filter in the pool query. | AC-04: the dedicated box inflates `pool.cpus` or blocks seating (RED); filter restored (GREEN). |
| **C3 (Concurrent `SetRoster` Race + `asOperatorInTx` Scope, Postgres)** | Remove `pg_advisory_xact_lock` in `clusterShareGate`, run the reads without `asOperatorInTx` (tenant RLS returns an empty pool), or drop the `app.rls_scope` restore before the roster `DELETE`/`INSERT` batch (`postgres.go:385-411`). | Two concurrent `SetRoster` calls from `box-a` and `box-b` for two workspaces of $G$, which share one limit, with $G$ one lane estimate below its max, both admit (RED). One workspace cannot go red: its two calls already wait for its `tenants` row (`botSeatGate`); with lock + `asOperatorInTx`, one admits and one trims (GREEN, `PRE_PUSH_TIER=full`). Also asserts that `app.rls_scope` is empty after the gate, before the batch (the tenant scope sets only `app.tenant_id`), and AC-15. |
| **C4 (RLS & Privilege Escalation)** | Drop the `tenant_scope` SELECT-only policy or the operator check. | Non-operator `PUT` returns `200` or a tenant query sees another tenant's row (RED); `403` / 0 rows (GREEN). |
| **C5 (No Head-of-Line Block)** | Return early on the first held row instead of filtering it out. | `ws-other`'s ask behind a held `csitea` ask does not launch (RED); with the per-row filter it launches on the same tick (GREEN). |
| **C6 (DST Wall Clock)** | Hardcode `UTC+1` instead of `Europe/Berlin`. | `2026-07-02T06:00:00Z` evaluates `(30, 100)` (RED); with `LoadLocation`, `(75, 100)` (GREEN). |
| **C7 (Lent Min Returned)** | Ignore $S$ in §2.5 row 4 (treat every `min <= used < max` as `above_min`). | AC-06: `csitea`'s ask places while `ws-other` waits below its min (RED); with row 4, `min_owed:ws-other` (GREEN). |
| **C8 (Overcommit on Minimums)** | Check the sum at one instant only (e.g. now), sum `max_pct` instead of `min_pct`, or drop the advisory lock. | AC-08: the Mon `17:00–19:00` min 30 write succeeds, the two-max-100 write is refused, or both concurrent writes succeed (RED); the boundary sweep over minimums with the lock (GREEN). |
| **C9 (Bypass List)** | Keep v0.2's bypass list (R7 review seat or `SPAWN_URGENT` passes). | AC-09: the review-seat or urgent ask places at max (RED); only `ci` and role seats pass (GREEN). |
| **C10 (Tokens Out of the Share)** | Add the window token cost to `share_pct` (or hold on it). | AC-05 holds `csitea` (RED); token cost shown only (GREEN). |
| **C11 (Stall Bound)** | Plant "V's row always HOLDs" and remove the stall count. | AC-18: `csitea` never places while `ws-other` waits (RED); with the bound, `csitea` places after the 3rd failed try (GREEN). |
| **C12 (One Waiting Set)** | Let the hub derive $S$ from every `queued` `fleet_asks` row (or let the placer publish $S$ before the work-window hold). | AC-19: `csitea` gets `min_owed:ws-other` for a row its work window holds (RED); with the published post-hold set, `csitea` places (GREEN). |
| **C13 (Desk Pre-Check)** | Skip `spl_desk_cluster_share_check` on a shared box (treat every box as dedicated). | B6: a new seat on a shared box at `at_max` exits 0 (RED); with the check, exit 1 (GREEN). |
| **C14 (WUI Tenant Leak)** | Render the `min_owed` workspace id, or the edit controls, in the tenant view. | B7 e2e: a regular member sees another workspace's id or an edit button (RED); only own data, read-only (GREEN). |
| **C15 (Per-Box Ceiling)** | Keep `capped` only for CI-busy boxes (`jobs > 0`). | AC-13: a shared box at 40 agents and no CI jobs is still picked (RED); capped on every shared box (GREEN). |

---

## 7. Build Rows (Disjoint File Sets, Sequenced, With Red Controls)

Every build row owns a strictly disjoint set of files. **B1c**, **B2** and **B5h** may run in parallel; **B1a** runs after B1c; **B1b** and **B3** run in parallel after B1a; **B4** runs after B1b and B3; **B5**, **B6** and **B7** run in parallel after B4 (B5 also after B2); **B8** lands last. **B9** is a later row, not in this wave.

| Row | Depends On | Scope | Disjoint Files Owned | Test & Red Control | Kind |
|---|---|---|---|---|---|
| **B1c** | — | Pure Go, no DB: the min/max schedule evaluator (tz, DST, wrap-around), $G$'s remainder min, the §2.5 verdict function with group-level comparison and the stall flag of §2.6, and the sum-of-minimums boundary sweep of §4.4 | `csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_eval.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_eval_test.go` | Go unit tests: AC-02, AC-10, AC-21 (group), the §2.5 table as cases, the sweep's numbers of AC-08; **C6**, **C7**, **C9**, **C8** (sweep half: one instant or `max_pct` summed). | `complex_coding` |
| **B1a** | B1c | Migration (`workspace_cluster_shares` with min/max, `box_lane_usage`, `cluster_share_waiting`, `fleet_asks.work_tenant`, `fleet_lanes.work_tenant`), CRUD store (Postgres + Memory), the overcommit check in the write transaction (advisory lock + B1c's sweep) | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_cluster_share.sql`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage_memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_test.go` | Go store + Postgres tests (`PRE_PUSH_TIER=full`): AC-08 (store, the two concurrent writes); **C4**, **C8** (lock half), `TestRLSCoversEveryTenantTable`. | `complex_coding` |
| **B1b** | B1a | `clusterShareGate` in `SetRoster` (`asOperatorInTx` + `pg_advisory_xact_lock`, CPU/RAM `Used` + `Pending`, $S$ read from `cluster_share_waiting` with its age limit), `TestOperatorScopeCallers` (the reads are listed under `clusterShareMeasure`; the gate needs no entry), `fleet_lanes.work_tenant` stamping on `PutFleetLane`, `ws.go` `ErrClusterShareExceeded` -> `admitUnderCaps` | `csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_gate.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lane.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lane_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/operator_scope_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/ws.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_lane_state.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_gate_test.go` | Go store + Postgres tests (`PRE_PUSH_TIER=full`): **C1**, **C2**, **C3**, **C12** (gate half: $S$ only from the published set), AC-04 (gate), AC-11, AC-15, AC-16 (gate), AC-19 (gate), `TestOperatorScopeCallers`. | `complex_coding` |
| **B2** | — | Cluster-share engine knobs in cnf (no token/budget/agent keys), `lane_estimate` from a measured week of `proc-<YYYYMMDD>.tsv`, conf-validator model | `csi-spl-cnf/csi-spl/all.env.yaml`<br>`csi-spl-cnf/src/python/conf-validator/EnvModels/all.py`<br>`csi-spl-cnf/src/python/conf-validator/tests/test_cluster_share.py` | `pytest test_cluster_share.py` + `do_tpl_gen` + `git diff --exit-code` (control: invalid `timezone`, negative `lane_estimate` or an unknown key such as `daily_cost_budget_usd` fails validation). | `simple_coding` |
| **B3** | B1a | Per-lane CPU/RAM collector in `BoxSampler` (role seats and `-` excluded), `box_stats_put` ingestion with `work_tenant` stamp, backward-compat strip in `do_post_box_stats` | `csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_lane_usage.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_sample.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_lane_usage_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_stats.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_stats_lane_usage_test.go`<br>`csi-spl-orc/src/bash/run/post-box-stats.func.sh`<br>`csi-spl-orc/src/bash/tests/post-box-stats-lane-usage.tst.sh` | Go fixture `/proc` + tmux-pane test: AC-17 (control: an unattributed pid or a role seat's pid counted under a workspace turns it RED); bash strip-retry test against a legacy hub error. | `complex_coding` |
| **B4** | B1b, B3 | Hub HTTP routes (`/v1/operator/cluster-share`, `/v1/operator/workspaces/{id}/cluster-share`, `/v1/tenant/cluster-share`), `lane_op cluster_share_status` with `--waiting` (writes `cluster_share_waiting`), `Pending` and the shown-only agents/tokens meters, `fleet_asks.work_tenant` wire/store plumbing, `spool cluster-share` CLI (`status`, `check`, `set`, `delete`) | `csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/operator_cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/tenant_cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/server.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/operator.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/cluster_share_test.go`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/cluster_share_test.go` | Hub HTTP + WS tests: AC-01, AC-04, AC-05, AC-08 (route), AC-12, AC-16, AC-19 (the published set is stored and aged), AC-21 (paused), **C1**, **C2**, **C4**, **C10**; CLI `status`/`check` exit codes (`0` admit, `3` hold), `set` returns `schedule_overcommit`. | `complex_coding` |
| **B5** | B2, B4 | Placer filter `spl_spawn_place_ws_share_hold` after `spl_spawn_place_after_hold` (so after `spl_spawn_place_work_window_hold`): computes and publishes $S$, the stall count from launch outcomes, holds, tier order, `ci` skip; `work_tenant` stamp (`op` when none) in `do_spl_spawn_enqueue`; idle filler gate in `do_spl_spawn_fill` | `csi-spl-orc/src/bash/run/spl-cluster-share.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-fill.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-cluster-share.tst.sh` | `spl-cluster-share.tst.sh`: AC-03, AC-06, AC-07, AC-09, AC-14, AC-18, AC-19 (placer), AC-20, **C5**, **C7** (placer), **C9** (placer: review seat, `SPAWN_URGENT`, `SPAWN_BYPASS` hold; `ci` passes), **C11**, **C12** (placer half: $S$ taken after the work-window hold). | `complex_coding` |
| **B5h** | — | Hardware guard, not the share: the per-box agent ceiling, extending `do_spl_box_pick`'s CI-busy `capped` check to every shared box | `csi-spl-orc/src/bash/run/spl-box-pick.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-box-pick-agent-ceiling.tst.sh` | `spl-box-pick-agent-ceiling.tst.sh`: AC-13, **C15**. | `simple_coding` |
| **B6** | B4 | Host desk seating courtesy pre-check (`spl_desk_cluster_share_check`) | `csi-spl-orc/src/bash/run/spl-desk-up.func.sh`<br>`csi-spl-orc/src/bash/tests/desk-cluster-share.tst.sh` | `desk-cluster-share.tst.sh`: refuses a new seat on a shared box when the verdict is `hold` (exit 1, reason printed); skips on a dedicated box (`claim` present) and on an existing desk dir re-seat; **C13**. | `simple_coding` |
| **B7** | B4 | WUI read-only Cluster Share views (Monitoring + Workspace Settings), min/max/used and verdict columns, shown-only agents and tokens, 19-locale i18n | `csi-spl-wui/src/utils/cluster-share.mjs`<br>`csi-spl-wui/src/components/ClusterShareCard.vue`<br>`csi-spl-wui/src/components/MonitoringAllocation.vue`<br>`csi-spl-wui/src/pages/tenant-settings/agents.vue`<br>`csi-spl-wui/i18n/locales/*.json`<br>`csi-spl-wui/tests/unit/cluster-share.test.mjs`<br>`csi-spl-wui/tests/e2e/cluster-share.test.mjs` | Unit tests + Chrome e2e (operator sees all workspaces and $G$; a regular member sees own only, no edit controls, no other workspace id); **C14**; `Lang-review: gct`; initial chunk `<= 155 KB`. | `simple_coding` |
| **B8** | B5, B5h, B6, B7 | Fleet rules index, user settings help (min/max meaning, what is shown only, the operator CLI), spec status update | `csi-spl-doc/doc/md/fleet-rules-index.md`<br>`csi-spl-doc/doc/help/user-settings.md`<br>`csi-spl-doc/specs/199-workspace-cluster-share/spec.md` | `./run -a do_check_fleet_rules_drift` green (control: a broken path reference turns the drift check red). | `specs_and_docs` |
| **B9** *(later, `b7b2cac1` Q7 A)* | B8 and the owner's go after live behaviour | Operator schedule editor in the WUI (`OperatorPane.vue`), using the B4 `PUT`/`DELETE` routes | Named when placed. | Placed as its own lane with its own brief; not part of this wave. | `simple_coding` |

---

## 8. Decided (Owner, t1 `b2540b7c`, 2026-12-03)

All seven v0.2 questions are answered, and no reading stays open: `csitea`'s 75/30 are minimums (reading A, `8e6fe1d6`, §2.2). The source of each line: §0.1.

1. **Min and max, any workspace; idle capacity** (v0.2 Q1): every workspace has a min and a max share per window; `csitea`'s 75% / 30% is the first one configured (`b181ebf7`); those two numbers are `csitea`'s minimums (reading A, `8e6fe1d6`, poll `840d26aa`), §2.2. The min is guaranteed when the workspace has work waiting; while it is idle others may use it and give it back at their next new lane (`306bfe5d`, Q1 A). Above its min, up to its max, a workspace may use free capacity nobody else needs (`306bfe5d`, Q1b A). Built as §2.5.
2. **The measure** (v0.2 Q2): AI tokens/cost are NOT in the share, measured and shown per workspace only (`0da03d71`, Q2 A; "A share on the hardware resources", `6adb80ec`). The share is CPU/RAM **actually used, summed over all boxes** (`efff122b`, B; the newest answer, narrowing `0da03d71`'s "agents and CPU/RAM": the live agent count is shown, not enforced). Built as §2.3, §2.4. The v0.2 token budget, relative floor, window token counter and `burst_when_idle` are removed.
3. **Workspaces without settings** (Q3 **A**, `b7b2cac1`): they share what is left, $100 - \sum \text{Min}$ of the scheduled ones; the operator may give the internal workspace its own schedule. Built as group $G$, §2.2. Max($G$) = 100 is this spec's reading, not part of the decision.
4. **Bypass** (Q4 **B**, `b7b2cac1`): only role seats and trunk-red fixes (`Class: ci`) pass the share; R7 review seats, `SPAWN_URGENT` and owner `SPAWN_BYPASS` do not. §2.5 row 1, §3.4.
5. **Overcommit** (Q5 **B**, `b7b2cac1`): a schedule write that makes the sum of minimums exceed 100% at any instant is refused (`400 schedule_overcommit`); maxima may overlap. §4.4.
6. **Working days** (Q6 **A**, `b7b2cac1`): Monday–Friday (`1..5`); holidays later (N6).
7. **WUI** (Q7 **A**, `b7b2cac1`): read-only WUI views; the operator API/CLI sets schedules; the editor UI is a later row (B9, N7).

---

## 9. Review and Decision Disposition

### 9.1 v0.2 -> v0.3 (the owner's answers, lane `c-056`, SPL-7152)

| Area | v0.2 | v0.3 | Sections |
|---|---|---|---|
| Data model | `share_pct` + `overrides` per window, `default_share_pct` | `min_pct` + `max_pct` per window, `default_min_pct` / `default_max_pct`, `CHECK (default_min_pct <= default_max_pct)` | §2.2, §4.2, §4.3 |
| Measure | three resources (agents, tokens/cost, CPU/RAM) | CPU/RAM actually used, $\max(\text{CPU}, \text{RAM}) + \text{Pending}$, summed over $\mathcal{P}$ | §2.3 |
| Tokens/cost, agents | enforced (window budget, relative floor; agent ceiling) | shown only; token cnf keys, `burst_when_idle`, AC-05 hold, token reset column removed | §2.4, §3.3, §4.2, AC-05, C10 |
| Enforcement | one ceiling, idle burst open | five-row verdict: bypass, `at_max`, `below_min`, `min_owed`, `above_min`; placer passes $S$; tiers before bands | §2.5, §3.1, §3.2 |
| Unscheduled workspaces | ceiling = remainder of shares | group $G$, min = remainder of minimums, max 100 | §2.2 |
| Bypass | `ci`, R7 review seats, `SPAWN_URGENT`, `SPAWN_BYPASS` | role seats and `ci` only | §2.5, §3.4, AC-09, C9 |
| Overcommit | allowed with a warning | sum of minimums > 100% refused, boundary sweep under an advisory lock | §4.4, AC-08, C8 |
| Tests / rows | AC-01..AC-11, C1..C6, B1a..B8 | AC-01..AC-17, C1..C10, B1a..B8 re-cut, B9 later (v0.4: AC-01..AC-21, C1..C15, B1c and B5h added) | §6, §7 |
| Open questions | §8, 7 questions | §8 Decided, each with its msg id | §8 |

### 9.1b v0.3 -> v0.4 (Claude R7 spec review of `c-062`, `FAIL` on `6ac102565`, msg `e235b010`; send-back `cbd982b2`)

| Item | Reviewer finding | Resolution in v0.4 | Status |
|---|---|---|---|
| **W1** | The filter was anchored after `spl_spawn_place_refactor_hold`, which SPL-7147 replaced in the tick with `spl_spawn_place_work_window_hold`; a work-window-closed lane was undefined. | §1.1 row 3, §3.2 item 1, §3.4 and B5 re-anchored after `spl_spawn_place_after_hold` (so after the work-window hold, `:398` on `09872709a`); §2.3 defines a closed lane (counts nothing, its min idle and lent) and its restore (same admitted lane, not held); AC-20. | **Folded** |
| **W2** | $S$ differed between hub (all queued `fleet_asks`, NULL -> op) and placer; a row that never starts could hold everyone above min forever. | §2.6: one $S$ (rows past every other hold, stored `work_tenant`), published by the placer, stored in `cluster_share_waiting`, aged at the hub; stall bound (`min_owed_stall_tries` 3, `min_owed_stall_min` 30); AC-18, AC-19, C11, C12. | **Folded** |
| **W3** | Max($G$) = 100 and `csitea`'s 75/30 as minimums were written as owner decisions. | §2.2 and §8 mark both as this spec's readings; §2.2 gives readings A and B of 75/30 for the holder to confirm with the owner. The owner since decided A, minimums (`8e6fe1d6`, v0.5). | **Folded** |
| **N1** | Line numbers moved. | Re-measured on `09872709a` (header lists the ones not re-measured). | **Folded** |
| **N2** | `fleet_lanes.state = 'paused'` (`rdb 0354`). | §2.3, §2.4: attributed like live, counted at actual use, never in Pending, shown as `agents_paused`; AC-21. | **Folded** |
| **N3** | Row 4 for members of $G$. | §2.5: group-level comparison; members never hold each other; AC-21. | **Folded** |
| **N4** | B6/B7 had no red control; B1a and B5 large; per-box ceiling unrelated to the share. | C13 (B6), C14 (B7); B1a split into B1c (pure evaluator, verdict, sweep) + B1a (store, migration); per-box ceiling moved to its own row B5h with C15. | **Folded** |
| **N5–N8** | Overcommit decidable; owner trace; epic; hygiene. | No change needed (epic SPL-2400 confirmed by the holder, msg `9bc4988d`). | **Noted** |

### 9.2 v0.1 -> v0.2 (Claude R7 spec review)

Independent Claude R7 spec review by `c-454` (`FAIL` on `25066d4711b46e4d6614dbd90b230f922797ddc5`, msg `384ed5ff`). Where v0.3 replaced the subject of a fix (the agent share), the fix's attribution rule survives in §2.4 and §3.2.

| Item | Reviewer finding | Resolution in v0.2 | Status |
|---|---|---|---|
| **W1** | `SetRoster` runs under tenant RLS (`inTenant`, `rls.go:44`), which cannot read `fleet_desk_boxes`, other-tenant `box_stats`, or `op`'s `fleet_lanes`; fleet-box seats also arrive with `tenant = op` rather than work workspace `W`. | §3.2 item 2 specifies `s.asOperatorInTx(ctx, tx, ...)` (`rls.go:393`, registered in `TestOperatorScopeCallers`), adds `fleet_lanes.work_tenant` stamped at `PutFleetLane` (`box_lane.go:179`), defines exact attribution (`op` is never charged for fleet lanes working for another workspace `W`), and rescopes C3 + adds AC-11 (AC-15 in v0.3). | **Folded** |
| **W2** | §2.3.1 cited `workspace_own_lanes.go:85,95`, whose `ownLanesOf` / `rosterLanes` filter keeps *non-fleet* boxes only (the inverse of the shared pool). | Removed the misleading citation; the exact shared-pool dedup rule $|L(W) \cup R(W)|$ restricted to $b \in \mathcal{P}$ (§2.4 in v0.3), and §1.2 notes `workspace_own_lanes.go` is the inverse filter. | **Folded** |
| **W3** | Build row B1 was too large (12 files, 5 controls). | Split into B1a and B1b; B3 depends on B1a; `fleet_ask.go` moved to B4. All rows strictly disjoint. | **Folded** |
| **N1** | `do_spl_box_pick` already caps CI-busy boxes per box (`spl-box-pick.func.sh:254-255,295`). | §0.2, §1.1 row 3, §3.4 and row B5 extend the existing per-box `capped` check to all shared boxes. | **Folded** |
| **N2** | Q2 (DB vs. cnf) is settled by `all.env.yaml:309` + spec 147 (`rdb 0212`); Q3 recommended an unapproved `$200/day` number. | Settled DB + org-neutral cnf defaults in §4.1; the budget question itself left with the owner's `0da03d71` in v0.3. | **Folded** |
| **N3** | Spec assumed `csitea != t1` without verifying. | §2.2 neutral to whether `csitea` equals `op` (`COALESCE(work_tenant, op)`). | **Folded** |
| **N4** | `spl_spawn_place_holds_send` `:315` is call site (def `:2137`); `:1155` WARN sits inside `spl_spawn_paused_why` (`:1143`). | Clarified both citations in §3.2 item 1. | **Folded** |
| **N5** | Delta R7 (`PASS` on `f8cb29786`): `fleet_lanes.work_tenant` stamping phrased in present tense. | "will be stamped by row B1b at `PutFleetLane`" (§2.4 in v0.3). | **Folded** |
| **N6** | Delta R7 (`PASS` on `f8cb29786`): C3 should also assert `app.rls_scope` is restored to `tenant` before the roster `DELETE`/`INSERT` batch (`postgres.go:385-411`). | Added to C3 in §6.2. | **Folded** |

<!-- version: 0.4.0 · updated: 2026-12-05 · last-edit: 2026-12-05T14:28:37Z -->
