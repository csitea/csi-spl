# Spec 199: Workspace Share of the Cluster by Time Window

**Feature ID**: `199-workspace-cluster-share` · **Status**: Draft (Spec Only) · **Version**: 0.2
**Created**: 2026-12-03 · **Updated**: 2026-12-03 · **Epic**: SPL-2400 · **Issue**: SPL-7152 · **Lane**: a-315-c002-b2540b7c-spec-workspace-cluster-share
**Class**: `feature` · **Kind**: `specs_and_docs`
**Discussion**: `topic:b2540b7c-02ce-434f-9cef-648b9d83d09d` (t1 `#spool-hub-biz`; owned by the dispatch lease holder)
**Measured on**: `origin/master` `8c2fb66b27431099562796e92167eab28a77864c`
**Next-free check**: `git ls-tree --name-only origin/master csi-spl-doc/specs/ | sort | tail -3` -> `197-universal-search-results`, `198-slow-seat-cutoff`, `README.md` (`199` is free).
**History**: v0.1 (`25066d471`) was the first draft. v0.2 folds the Claude R7 spec review of `c-454` (`FAIL` on `25066d471`: W1–W3 and N1–N4, §9): specifies `asOperatorInTx` scope and `fleet_lanes.work_tenant` attribution for `clusterShareGate` (W1), replaces the inverse-filter citation with the explicit shared-pool dedup rule (W2), splits B1 into B1a and B1b (W3), notes `do_spl_box_pick`'s existing CI-busy `max_agents` check (N1), settles schedule storage in hub DB instead of asking Q2 and removes the invented `$200/day` default from Q2/cnf (N2), notes `csitea` vs. `op` neutrality (N3), and sharpens line citations (N4).
**Authority**: this file for the cluster-wide per-workspace resource share model, schedule semantics, enforcement layers, data model, API/WUI read-only contracts, and build rows. Status vocabulary: [README.md](../README.md) §2.3. Docs only: this spec builds nothing ([README.md](../README.md) §2.4).

Builds on, and does not repeat:
- [147 workspace-agent-caps](../147-workspace-agent-caps/spec.md): static per-workspace per-vendor live agent caps `(tenant_id, vendor, max_live)`, hub `SetRoster` `vendorCapGate`, `GET /v1/tenant/agent-caps`, operator CRUD (`rdb 0212`).
- [123 cost-tracking](../123-cost-tracking/spec.md) and spec 140 (`rdb 0199`, `rdb 0229`): live 1-minute fleet token burn collector (`do_spl_token_burn_collect`), `fleet_token_burn_events` priced at write time (`cost_micros`), and per-workspace attribution (`work_tenant` via `stampWorkTenants`).
- [108 workspace-owned-boxes](../108-workspace-owned-boxes/spec.md) and [181 buy-private-workspace-vm](../181-buy-private-workspace-vm/spec.md): workspace-owned dedicated boxes (`pins.box_mode = 'dedicated'`, root-owned `<SPL_WS_BASE>/claim`) — **excluded from the shared cluster pool**.
- Spec 158 (`rdb 0230`, `rdb 0243`): `fleet_desk_boxes` and `pins.box_mode = 'fleet'` — how shared fleet boxes enrol across workspaces.
- [166 orchestrator-daily-rhythm](../166-orchestrator-daily-rhythm/spec.md): `do_spl_rhythm_phase`, `do_spl_refactor_hold`, `env.rhythm.timezone` (`Europe/Berlin`), day/night work-class bands.
- Fleet load target (`rdb 0117`, `0118`, `0134`), `do_spl_box_pick`, `do_spl_lane_map` (`BOX-0` per-box load), and `do_box_proc_sample` (`csi-spl-utl`).

---

## 0. The Owner's Words, Scope, and Holder's Reading

### 0.1 Verbatim (HUM-10, t1 `#spool-hub-biz`, topic `b2540b7c-02ce-434f-9cef-648b9d83d09d`, 2026-12-03)

- `10:41:56Z` msg `878a2867`:
  > "we should have the capability for the cluster to allocate resoures ( overall , hw , agents , network etc. per workspace on per daily basis"
- msg `a358b9e1`:
  > "my need is that the csitea workspace should be able to use 75% of the cluster between 08:00 and 18:00 every owrking day , the rest of the time it should use around 30% of the cluster resources"
- msg `734598ed`:
  > "HUOM. I said - the cluster and not only the sat box"
- msg `a21926ab`, poll `0d1390e3` (first-version scope):
  > **"B — A + CPU/RAM share of the shared boxes"**, where A = *"Agents + AI tokens/cost (the meters exist; enforced at spawn and seat)"*.

### 0.2 The Holder's Reading (posted `b1881d86`) and Code-Audit Notes

The dispatch lease holder recorded four working assumptions in `b1881d86`:
1. Timezone: `Europe/Berlin` (matches `env.rhythm.timezone` at `csi-spl-cnf/csi-spl/all.env.yaml:2236`).
2. Working day: Monday–Friday (ISO days `1..5`, matches `env.rhythm.refactor_workday_hold.days` at `all.env.yaml:2252`).
3. A share is a **ceiling**, not a reservation (unused share goes to whoever waits).
4. Resources are **summed over all shared boxes of the fleet**, never enforced per box.

Empirical inspection of `origin/master` (`8c2fb66b27431099562796e92167eab28a77864c`) surfaced four points that refine that reading:
- **Public-repo rule on schedule storage (settled, §4.1)**: `csi-spl-cnf/csi-spl/all.env.yaml` is public (`developer-guide.md` §2.5.1, `all.env.yaml:309`: *"tenant ids are not committed"*). Therefore per-workspace schedules live in hub PostgreSQL (`workspace_cluster_shares`, matching spec 147 `rdb 0212`), while `all.env.yaml` holds only org-neutral engine defaults.
- **Idle-cluster burst vs. strict ceiling (§8 Q1)**: If `csitea` has a 30% ceiling at night and *no other workspace has queued or active work*, a strict ceiling leaves 70% of the cluster idle, whereas a work-conserving ceiling lets `csitea` use idle agents/CPU while still capping AI token/cost spend.
- **Token/cost denominator at cold start (§2.3.2, §8 Q2)**: Unlike agents (sum of box ceilings) and CPU/RAM (sum of box cores/RAM), raw relative token share breaks at `08:01` when the first lane is 100% of total burn. Either an owner-chosen daily cluster budget or a minimum burn floor is required.
- **Per-box agent ceiling blocks multi-box placement today (§3.4)**: `do_spl_box_pick` already skips CI-busy boxes at `agents_live >= $cc.max_agents` (`spl-box-pick.func.sh:254-255,295`), but for non-CI boxes `spl_spawn_place_no_room` (`spl-spawn-place.func.sh:851-855`) stops the entire placer when the *orch box alone* hits `SPOOL_AGENT_CEILING` (40), even when other shared boxes have room. Extending `do_spl_box_pick`'s per-box cap to all boxes enables true cluster-wide placement.

### 0.3 Core Principles and Non-Goals

**Principles**:
- **P1 (Whole-Cluster Sum)**: Every meter (`agents`, `tokens`, `cpu_ram`) is summed across all boxes in the shared cluster pool, never per box.
- **P2 (Ceiling, Not Reservation)**: An unused share is never held idle while another workspace waits below its own ceiling.
- **P3 (Queue, Never Kill)**: Crossing a ceiling or stepping down at `18:00` never kills, pauses, or unseats a running lane; new starts wait in line while running lanes drain naturally.
- **P4 (Dedicated Boxes Excluded)**: Workspace-owned dedicated boxes (spec 108 / spec 181, `pins.box_mode = 'dedicated'`) are excluded from both the cluster pool denominator and the workspace's shared-pool numerator.
- **P5 (Strictest Cap Wins)**: Cluster share composes with spec 147 (`tenant_agent_caps`), M4 `seats_bots`, and hardware load guards (`do_spl_box_pick`); none relaxes another.
- **P6 (Operator Writes, Workspace Reads Own)**: Only an operator workspace admin writes schedules; a regular workspace member sees only their own workspace's schedule and live `%` share, never another workspace's data or shared-box identities.

**Non-Goals (v0.1/v0.2)**:
- **N1**: Network bandwidth / egress throttling (explicitly deferred past v1 by poll `0d1390e3` answer B).
- **N2**: Hard capacity reservations that keep boxes idle for a quiet workspace.
- **N3**: Kernel cgroup CPU/RAM preemption or killing running agent sessions at window boundaries (fleet boxes currently run all fleet lanes under one OS agent user; see `do_box_cpu_ceiling`, `box-cpu-ceiling.func.sh:64`).
- **N4**: Billing or pricing changes (spec 181 / spec 123 stay authoritative).

---

## 1. Today, Measured (`origin/master` `8c2fb66b27431099562796e92167eab28a77864c`)

### 1.1 Every Path That Starts Work for a Workspace

| # | Path | Code (`file:line` on `origin/master`) | What it checks today | Gap for cluster share |
|---|---|---|---|---|
| 1 | **Queue enqueue** (`do_spl_spawn_enqueue`) | `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh:79-98`, `spl_spawn_q_enqueue` `:228-280` | Class (`ci\|refactor\|bug\|feature`), epic/spec, archived/paused topic, `After:` dependency, mistral UI/coding/review bans, `Parent-Lane:` helper cap. | Writes `fleet_asks` (`rdb 0180`/`0195`/`0241`) under operator tenant without a stored `work_tenant` column; workspace is resolved lazily from `discussion`/`topic` only in WUI views (`lanes_queued.go:156`). |
| 2 | **Idle filler** (`do_spl_spawn_fill`) | `csi-spl-orc/src/bash/run/spl-spawn-fill.func.sh:66-80` | Checks `do_spl_box_pick` below LOW mark, empty queue (or human-set prio 1–2), phase (`day`/`night`), and class bands; enqueues via `do_spl_spawn_enqueue`. | Does not check whether the issue's workspace is already at its cluster share ceiling. |
| 3 | **Placer tick** (`do_spl_spawn_place`) | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh:304-357` (`spl_spawn_place_tick` `:320-357`) | Runs every 1 min on the orch lease holder's box. Filters rows through: `paused_hold` (`:338`), `refactor_hold` (`:339`), `agy_hold` (`:340`), `away_hold` (`:341`), `pin_hold` (`:342`), `agy_box_hold` (`:343`), `dark_hold` (`:344`), `after_hold` (`:345`). Then global room check `spl_spawn_place_no_room` (`:350`, `:851-861`: local box `SPOOL_AGENT_CEILING=40`, gap `3..10 min`, `do_spl_box_pick`), review-seat overflow pass (`:351`, `:705-718`), class-band pick `spl_spawn_place_band` (`:355`, `:513-550`), and launch (`:1015-1043`, `:1944-2017`). | Zero workspace awareness: cannot hold one workspace's rows while letting another workspace's rows pass. Also, while `do_spl_box_pick` caps CI-busy boxes per box (`spl-box-pick.func.sh:254-255,295`), the general `SPOOL_AGENT_CEILING=40` check (`spl_spawn_place_windows`, `:947-956`) runs on the orch box *only*, blocking remote launches when the orch box is at 40. |
| 4 | **Window launcher** (`spawn-window.sh` + `spawn-remote.sh`) | `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh:170-405` | Calls `do_spl_box_pick` (`:363`), checks box cordon (`:218-230`), vendor CLI, hub DNS, and `SPAWN_MEM_FLOOR_MB=4096` (`:297`), then starts locally or via `spawn-remote.sh --box <target>` (`:405`). Returns exit `10` (`HOLD`) on `pick=hold` or cordon. | Box-level checks only; no workspace share check. |
| 5 | **Host desk seating** (`do_spl_desk_up` and callers) | `csi-spl-orc/src/bash/run/spl-desk-up.func.sh:76-150`; callers: `do_spl_desk_up_all` (`spl-desk-up-all.func.sh:90`), `do_spl_desk_up_tenants` (`spl-desk-up-tenants.func.sh:27`), `do_spl_desk_up_boxes` (`spl-desk-up-boxes.func.sh:32`), `do_spl_desk_fleet_seat` (`spl-desk-fleet-seat.func.sh:43`), `desk-reconcile-cron.sh:475`, `spool-mcp.sh:142` | Checks `spl_box_ws_guard` (`:78`), courtesy spec-147 pre-check `spl_desk_cap_check` (`:113`, `spl-agent-caps.func.sh:40-56`), pins box (`:122`), starts `spool hub-run` sidecar (`:128`), waits for roster (`:131`). | Only checks spec 147 per-vendor static cap (`spool caps check`), not cluster share. |
| 6 | **Hub roster authority** (`SetRoster`) | `csi-spl-api/src/go/spool-hub-api/internal/hub/ws.go:169` (`onAnnounce` `:523-568`), `ws.go:381` (`seatRoster` `:576-593`), `admitUnderCaps` (`:618-640`); store: `internal/store/postgres.go:372-412`, `internal/store/memory.go:339-350`, `internal/store/rls.go:44` (`inTenant`), `rls.go:393` (`asOperatorInTx`) | Runs inside `s.inTenant(ctx, tenant, ...)` (tenant RLS). Under `botSeatGate` (`internal/store/seats_postgres.go:27`, `SELECT seats_bots FROM tenants WHERE tenant_id = $1 FOR NO KEY UPDATE`), executes `vendorCapGate` (`internal/store/agent_caps_postgres.go:66-79`). On `ErrVendorCapExceeded`, keeps already-seated agents and admits additions one by one (`admitUnderCaps`). | Tenant RLS cannot see operator-scoped pool tables (`fleet_desk_boxes`, `box_stats`, `fleet_lanes` of `op`) without `asOperatorInTx`. Also, `fleet_lanes` rows live under `op` without a stored `work_tenant` column, so `SetRoster` cannot distinguish fleet lanes working for workspace `W` from `op`'s own lanes. |

### 1.2 Where Agents, Tokens, and CPU/RAM Are Counted Today

| Resource | Per-box meter today (`file:line`) | Per-workspace meter today (`file:line`) | Measured gap for Spec 199 |
|---|---|---|---|
| **Live agents** | Local tmux panes: `spl_lane_live_here` (`spl-lane-map.func.sh:571-585`) & `spl_spawn_place_windows` (`spl-spawn-place.func.sh:947-956`). Cross-box: `BOX-0` row `live=<ids>` published by `spl_lane_box_report` (`spl-lane-map.func.sh:685-728`) and aggregated in `spl_lane_load` (`:623-671`, `{box, busy, busy_ids, seats, seat_ids}`). Also `box_stats.agents_live` (`0117_box_stats.sql:37`). | Hub roster pairs: `LiveAgents` / `capRosterSQL` (`internal/store/agent_caps_postgres.go:48-50`, `:92-96`) counts live `(box_id, agent_id)` per vendor in one workspace. Fleet lanes: `fleetLanesView` (`internal/hub/fleet_lanes_view.go:183-203`) maps `fleet_lanes.topic` -> workspace via `laneWorkspaces` (`internal/hub/lanes_queued.go:156-186`). (Note: `otherWorkspacesOwnLanes` in `internal/hub/workspace_own_lanes.go:73-76,97` tracks *non-fleet* boxes only — the inverse of the shared pool.) | `fleet_lanes` (`0096_fleet_lanes.sql`) does not store `work_tenant`; `do_spl_lane_map` does not expose workspace attribution; `LiveAgents` does not separate shared-pool boxes from dedicated boxes. |
| **AI tokens / cost** | Live 1-min box collector: `do_spl_token_burn_collect` (`spl-token-burn-collect.func.sh:57-99`) tails Claude/Mistral/Grok/AGY transcripts per `(agent_id, UTC minute)` and pushes `lane_op fleet_tokens_push` (`internal/hub/fleet_tokens.go:133-187`) into `fleet_token_burn_events` (`0199_fleet_token_burn.sql:30-49`, priced at write time to `cost_micros`). Per-box vendor weekly quota `wk=` in `BOX-0` (`spl-box-pick.func.sh:193-208`). | Hub write-time attribution: `stampWorkTenants` (`internal/hub/workspace_tokens.go:49-72`) resolves each pushing lane's `fleet_lanes.topic` via `findTopicWorkspace` (`:104-131`) and stamps `fleet_token_burn_events.work_tenant` (`0229_fleet_token_work_tenant.sql:30-33`; `NULL` = operator workspace's own work). Daily rollup (spec 123): `do_spl_cost_tokens_read` (`spl-cost-tokens-read.func.sh:39-56`) writes `cost_lines` nightly. | Live per-workspace meter **already exists** in `fleet_token_burn_events` (1-min lag, `work_tenant`, `cost_micros`, `tokens_*`)! Missing: window-scoped SQL query filtered to shared-pool `box_tag`s, and a cluster window budget / floor denominator. |
| **CPU / RAM** | 5-min box stats: `do_post_box_stats` (`post-box-stats.func.sh:35-52`) calls `BoxSampler.Collect` (`internal/hubclient/box_sample.go:95-119`, bash fallback `spl_lane_box_sample`, `spl-lane-map.func.sh:754-769`) -> `lane_op box_stats_put` (`internal/hub/box_stats.go:186-203`) -> `box_stats` (`0117_box_stats.sql:24-38`): `load1/5/15`, `cpus`, `mem_total_kb`, `mem_avail_kb`, `swap_used_kb`, plus htop scalars `cpu_pct` (`internal/store/box_stats.go:51-57`). Load pick: `do_spl_box_pick` (`spl-box-pick.func.sh:267-338`) checks `load5 * 100 / cpus` against `low..high` + `overflow`. Box-wide systemd ceiling: `do_box_cpu_ceiling` (`box-cpu-ceiling.func.sh:83-114`, `env.box.agent_load.cap_pct: 85` at `all.env.yaml:1858-1859`). | **None on the hub today.** Locally on each box, `do_box_proc_sample` (`csi-spl-utl/src/bash/run/box-proc-sample.func.sh:67-123`) already walks `/proc/[0-9]*/{stat,status}` every 5 min and maps every process's ancestor PID to its tmux pane's `lane` (`<agent_id>`), computing `own_pct`, `child_pct`, `rss_mb`, `swap_mb` — but writes only top-N rows to local `proc-<YYYYMMDD>.tsv` and never pushes to the hub. | Must extend `BoxSampler` / `box_stats_put` to send per-lane `{agent_id, cpu_cores, rss_kb, swap_kb}` on the existing 5-min tick, and stamp `work_tenant` on the hub so CPU and RAM can be summed per workspace across every shared box. |

### 1.3 Shared Pool vs. Dedicated Boxes Today

- **Shared fleet boxes (spec 158)**: listed in `fleet_desk_boxes` (`csi-spl-rdb/src/sql/postgres/spool-hub/0230_fleet_seating.sql:39-43`, managed via `do_spl_fleet_desk_box`, `spl-fleet-desk-box.func.sh:25-48`, `PUT|DELETE /v1/operator/fleet-desks/{box}`). Pinned in the operator workspace and self-enrolled into workspaces with `pins.box_mode = 'fleet'` (`0243_pins_box_mode_fleet.sql:25-26`) or legacy `'shared'` / `NULL` (`0170_box_join_switch.sql:19-20,35-36`).
- **Dedicated workspace boxes (spec 108 / spec 181)**: enrolled into one workspace via `do_spl_box_workspace_setup` (`spl-box-workspace-setup.func.sh:28-80`), which writes the root-owned `<SPL_WS_BASE>/claim` (`:79`). `do_spl_desk_up_tenants` (`spl-desk-up-tenants.func.sh:29-30`) and `do_spl_desk_fleet_seat` (`spl-desk-fleet-seat.func.sh:44-45`) refuse to run multi-workspace seating on claimed boxes. On the hub, their pin records `pins.box_mode = 'dedicated'` (`0170_box_join_switch.sql:36`), and `sharedBoxes` (`internal/hub/box_snapshot.go:101-145`) + `pinnedBoxes(ctx, op)` (`internal/hub/workspace_own_lanes.go:54`) already separate fleet boxes from workspace-owned boxes.

---

## 2. The Model: Cluster Pool, Schedule, and Three Resources

### 2.1 The Shared Cluster Pool

A box $b$ belongs to the **shared cluster pool** $\mathcal{P}$ at time $t$ if and only if ALL of the following hold:
1. **Enrolled as shared/fleet**: $b$ is listed in `fleet_desk_boxes` (`rdb 0230`), OR holds a live (non-revoked) pin in the operator workspace whose `pins.box_mode` is `'fleet'`, `'shared'`, or `NULL` (`rdb 0170`/`0243`).
2. **Not dedicated**: $b$ does **not** hold a live pin with `pins.box_mode = 'dedicated'` in any workspace (spec 108 / 181).
3. **Live hardware sample**: $b$ has reported a `box_stats` row within `sample_max_age_s` (default `900s`, matching `BOX_PICK_SINCE=15m` at `spl-box-pick.func.sh:102`).

**How a box joins and leaves the pool**:
- **Join**: An operator pins the new box in the operator workspace, registers it with `FLEET_DESK_CMD=add BOX_ID=<box> DRY_RUN=0 ./run -a do_spl_fleet_desk_box` (spec 158), and starts its `box-stats` cron (`do_post_box_stats`). On its first `box_stats_put`, the box's `cpus`, `mem_total_kb`, and agent ceiling automatically enter $\mathcal{P}$'s denominator on the next tick — zero code or schedule edits.
- **Leave / Drain / Offline**: Removing the box via `FLEET_DESK_CMD=remove`, revoking its operator pin, or stopping its `box-stats` ticks for `> sample_max_age_s` removes it from $\mathcal{P}$'s denominator automatically.
- **Cordoned / Degraded boxes**: A box that is temporarily cordoned (`do_spl_box_cordon`) or degraded (`spl-box-health.func.sh`) still has live lanes running on it and still reports stats; its running lanes remain counted in their workspaces' numerators, while `do_spl_box_pick` withholds *new* placements from it. Its capacity stays in $\mathcal{P}$ until it leaves or goes silent past `sample_max_age_s` (preventing a brief 5-min uplink blip from halving cluster capacity and needlessly holding every workspace).
- **Dedicated boxes (108 / 181)**: Excluded from **both** $\mathcal{P}$'s denominator and every workspace's numerator. A workspace with a private VM runs freely on its private VM regardless of its shared-cluster schedule.

### 2.2 Per-Workspace Share Schedule

Each workspace $W$ may have a **cluster share schedule** evaluated at the current instant $t$ in an IANA timezone `tz` (default `env.rhythm.timezone` = `Europe/Berlin`, validated against the tz database exactly as `spl_rhythm_conf` at `spl-rhythm-phase.func.sh:64` and Go `time.LoadLocation`):

- **Window entry**: `{days: [1..7], start: "HH:MM", end: "HH:MM", share_pct: 0..100, overrides?: {agents_pct?, tokens_pct?, cpu_ram_pct?}}`
  - `days`: ISO weekdays (`1` = Mon .. `7` = Sun), non-empty.
  - `start` / `end`: wall-clock times `00:00`..`24:00` in `tz`, half-open interval `[start, end)`. Wrap-around across midnight (`start > end`, e.g., `22:00`–`06:00`) is supported by splitting at `00:00` on the next day. Non-overlapping windows are validated on write (`400 bad_schedule`).
  - `share_pct`: integer `0..100` (`0` = no new shared-cluster work allowed in that window; running lanes drain).
  - `overrides` (optional): per-resource percentage override when one resource needs a different ceiling than the headline `share_pct`.
- **Fallback**: `default_share_pct` (`0..100`) applies whenever $t$ falls outside all explicit windows.
- **Owner's target schedule for `csitea`**:
  - Window 1: `days: [1, 2, 3, 4, 5]`, `start: "08:00"`, `end: "18:00"`, `share_pct: 75` (`Europe/Berlin`).
  - Default (all other times: Mon–Fri `18:00–08:00` and Sat–Sun all day): `default_share_pct: 30`.
- **Operator workspace (`op`) vs. `csitea` neutrality**: This model does not hardcode whether `csitea` is a regular workspace separate from the operator workspace `op` (e.g., `t1`) or is `op` itself. Every attribution rule maps `COALESCE(work_tenant, op)` to the owning workspace slug: if `csitea != op`, `op`'s own fleet upkeep/rounds are metered under `op` and `csitea`'s topic-bound work under `csitea`; if `csitea == op`, `work_tenant IS NULL` counts directly under `csitea`.
- **Workspaces without an explicit schedule**:
  - Share the **unallocated remainder** $R(t) = \max\left(0,\ 100 - \sum_{W \in \text{Scheduled}} \text{Share}(W, t)\right)$ (e.g., `25%` during `csitea`'s `08:00–18:00` workday window, `70%` outside it).
  - An unlisted workspace $U$ has effective ceiling $R(t)$ (shared pool among unlisted workspaces, or an individual schedule when an admin assigns one; see §8 Q3).
- **Ceiling semantics (contention vs. idle cluster)**:
  - A share is a **ceiling, never a reservation**: if `csitea` uses only 20% at `10:00`, other workspaces may use the free capacity up to their own ceilings.
  - Whether a workspace at its ceiling (e.g., `csitea` at `30%` at `22:00`) may burst above `30%` when *no other workspace has queued or active work* is controlled by `burst_when_idle` (see §8 Q1; recommended: `true` for `agents` and `cpu_ram`, `false` for `tokens`).

### 2.3 The Three Resources (Summed Across Every Box $b \in \mathcal{P}$)

All three resources are evaluated at instant $t$ across the whole shared pool $\mathcal{P}$:

#### 2.3.1 Resource 1: Live Agents (`agents`)

- **Cluster capacity (100%)**:
  $$\text{ClusterAgentCap} = \sum_{b \in \mathcal{P}} \text{AgentCap}(b)$$
  where $\text{AgentCap}(b)$ is the box's agent window ceiling: `fleet_load.boxes[b].max_agents` if set on the hub, else cnf `env.cluster_share.default_box_agent_ceiling` (`40`, matching `SPOOL_AGENT_CEILING`).
- **Workspace usage (exact shared-pool dedup rule)**:
  Let `op` be the operator workspace id. For any workspace $W$, define two sets of unique `(box_id, agent_id)` pairs restricted strictly to boxes $b \in \mathcal{P}$ and non-role-seat agents (`!agentid.IsRoleSeat(agent_id)`, `agentid.go:123`):
  1. **Active shared-pool fleet lanes $L(W)$**: rows in `fleet_lanes` (`tenant_id = op`, `fleet = 'main'`, `state = 'live'`, fresh by `fleet_lanes_view.go:34-36`) where `agent_box` $\in \mathcal{P}$ and `COALESCE(work_tenant, op) = W`. (`fleet_lanes.work_tenant` will be stamped by row B1b at `PutFleetLane` in `internal/hub/box_lane.go:179` from `topic` via `topicWorkspace`, matching `fleet_token_burn_events.work_tenant` `rdb 0229`.)
  2. **Roster-only shared-pool seats $R(W)$**: rows in `roster` (`tenant_id = W`, `box_id` $\in \mathcal{P}$, box `last_hello_at >= now - CapPresenceTTL`) whose `(box_id, agent_id)` pair is **not** already in $\bigcup_{w} L(w)$. (Checking against the union across all workspaces ensures that a fleet worker lane whose desk is announced in `op` while its `fleet_lanes.work_tenant` is `csitea` is counted once under `csitea` in $L(\text{csitea})$ and never double-counted under `op` in $R(\text{op})$.)
  3. **Sum**:
     $$\text{UsedAgents}(W) = \left|\; L(W) \;\cup\; R(W) \;\right|$$
  - **Role seats exempt**: `agentid.IsRoleSeat(id)` (`c-001..c-003`) run fleet infrastructure across all workspaces and are excluded from both $\text{UsedAgents}(W)$ and gating so dispatch and orchestration never lock out.
- **Workspace ceiling**:
  $$\text{MaxAgents}(W, t) = \begin{cases} 0 & \text{if } \text{Share}_{\text{agents}}(W, t) = 0 \\ \max\left(1,\; \left\lfloor \dfrac{\text{ClusterAgentCap} \times \text{Share}_{\text{agents}}(W, t)}{100} \right\rfloor\right) & \text{otherwise} \end{cases}$$
- **Check**: Admitting one new agent for $W$ is allowed iff $\text{UsedAgents}(W) + 1 \le \text{MaxAgents}(W, t)$ (and spec 147 `tenant_agent_caps` and M4 `seats_bots` also pass).

*Example*: Two shared boxes of ceiling 40 each -> $\text{ClusterAgentCap} = 80$. At `10:00` Mon–Fri (`75%`), `csitea` may run up to $\lfloor 80 \times 0.75 \rfloor = 60$ live agents summed across both boxes (e.g., 35 on `box-a` + 25 on `box-b`). At `20:00` (`30%`), `csitea`'s ceiling drops to $\lfloor 80 \times 0.30 \rfloor = 24$ live agents across both boxes.

#### 2.3.2 Resource 2: AI Tokens / Cost per Window (`tokens`)

- **Source meter**: `fleet_token_burn_events` (`rdb 0199` + `0229`), which already stores 1-minute buckets per `(box_tag, agent_id, minute_bucket)` with `work_tenant`, `tokens_in`, `tokens_out`, `cache_read`, `cache_write`, `cost_micros`, `priced`, and `is_metered`.
- **Pool filter**: Only rows where `box_tag` $\in \mathcal{P}$ (dedicated boxes excluded). Rows with `work_tenant IS NULL` count toward `op` (`COALESCE(work_tenant, op) = W`).
- **Measurement window $\mathcal{W}(W, t)$**: The **current active schedule window** of workspace $W$ containing $t$ — e.g., `[08:00, 18:00)` `Europe/Berlin` during the workday, and `[18:00, 08:00 next day)` outside it. Starting fresh at each window boundary ensures daytime `75%` spend never locks out the `18:00` evening window and overnight spend never eats the `08:00` workday budget. (Rolling-window alternative surfaced in §8 Q2.)
- **Metric**: Sum of `cost_micros` (list-value USD micros priced at write time from `model_prices`, normalizing across models/vendors and cache vs. fresh tokens). For unpriced/unmetered rows (`priced = false`), count is surfaced as `unpriced_tokens` in the status payload and never silently treated as `$0` (spec 123 honest-empty rule).
- **Denominator (two modes, solving the cold-start 1-of-1 = 100% trap)**:
  1. **Window Budget mode (when `daily_cost_budget_usd` is set by the owner/operator)**:
     $$\text{WindowBudget}(\mathcal{W}) = \text{DailyBudgetMicros} \times \frac{\text{DurationHours}(\mathcal{W})}{24}$$
     $$\text{MaxCost}(W, \mathcal{W}) = \text{WindowBudget}(\mathcal{W}) \times \frac{\text{Share}_{\text{tokens}}(W, t)}{100}$$
     Allowed iff $\text{UsedCost}(W, \mathcal{W}) < \text{MaxCost}(W, \mathcal{W})$.
  2. **Relative Share fallback (when `daily_cost_budget_usd` is `null`)**:
     $$\text{Denom}(\mathcal{W}) = \max\left(\sum_{w} \text{UsedCost}(w, \mathcal{W}),\; \text{MinFloorMicros}\right)$$
     Allowed iff $100 \times \text{UsedCost}(W, \mathcal{W}) / \text{Denom}(\mathcal{W}) < \text{Share}_{\text{tokens}}(W, t)$. `MinFloorMicros` (configurable in cnf, default `$5` = `5_000_000` micros) prevents the very first lane starting at `08:01` from hitting `100%` of total spend.

#### 2.3.3 Resource 3: CPU & RAM of the Shared Boxes (`cpu_ram`)

- **Cluster capacity (100%)**:
  $$\text{ClusterCPUs} = \sum_{b \in \mathcal{P}} \text{cpus}(b), \qquad \text{ClusterMemKB} = \sum_{b \in \mathcal{P}} \text{mem\_total\_kb}(b)$$
  from each shared box's latest `box_stats` row within `sample_max_age_s` (900 s).
- **Per-lane measurement on each shared box**:
  - Extended `BoxSampler` (`internal/hubclient/box_lane_usage.go`, called by `do_post_box_stats` every 5 min) walks `/proc/[0-9]*/{stat,status}` once per tick and attributes every process to its ancestor tmux pane's `<agent_id>` (the proven algorithm of `do_box_proc_sample`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh:67-123`, implemented in Go with a delta cache under `$SPL_VAR_APP_DIR/box-stats/proc-prev.json` so it runs in `<50 ms` without bash forks).
  - Sums all processes belonging to each live `<agent_id>` into one compact record `{agent_id, cpu_cores, rss_kb, swap_kb}`, where `cpu_cores = (own_ticks + child_ticks) / (CLK_TCK * interval_s)` and `ram_kb = rss_kb + swap_kb`.
  - Unattributed system/CI processes (`lane = "-"`, e.g., `postgres`, `sshd`, `Runner.Worker`) are excluded from workspace numerators so no workspace is penalised for host or CI overhead.
  - Sent inside `lane_op box_stats_put` as optional `lane_usage: [...]` (stripped on older hubs via the existing fallback in `spl_box_stats_put`, `post-box-stats.func.sh:78-98`).
- **Hub workspace attribution & cluster sum**:
  - On `box_stats_put`, the hub stamps `work_tenant` on each `lane_usage` row using the same `fleet_lanes` -> `topicWorkspace` lookup as `stampWorkTenants` (`workspace_tokens.go:49-72`) and writes it to `box_lane_usage`.
  - Across all boxes $b \in \mathcal{P}$ (using each box's latest fresh tick within `sample_max_age_s`):
    $$\text{CPUShare}(W) = 100 \times \frac{\sum_{b \in \mathcal{P}} \text{cpu\_cores}(W, b)}{\text{ClusterCPUs}}, \qquad \text{RAMShare}(W) = 100 \times \frac{\sum_{b \in \mathcal{P}} (\text{rss\_kb}(W, b) + \text{swap\_kb}(W, b))}{\text{ClusterMemKB}}$$
- **Check**: New work for $W$ holds on `cpu_ram` when **either**:
  $$\text{CPUShare}(W) \ge \text{Share}_{\text{cpu\_ram}}(W, t) \quad \text{OR} \quad \text{RAMShare}(W) \ge \text{Share}_{\text{cpu\_ram}}(W, t)$$
  (Optional configurable headroom `cpu_ram_lane_headroom` in cnf — default `0` in v0.2 — can be added to the numerator when checking a prospective launch.)
  If a shared box has not yet sent `lane_usage` (older binary during rollout), its lanes fall back to a proportional estimate (`agents_of_W_on_b / total_agents_on_b` of box busy CPU/RAM) marked `estimated: true` in the status payload, never silently `0`.

---

## 3. Enforcement Mechanics and Interaction With Existing Controls

### 3.1 Layered Enforcement Flow

```text
  Queued ask (do_spl_spawn_enqueue)          Desk seat attempt (do_spl_desk_up)
                │                                           │
                ▼                                           ▼
  1. PLACER (do_spl_spawn_place, 1 min)      2a. HOST COURTESY PRE-CHECK
     Read hub: `spool cluster-share status`      `spool cluster-share check`
     (1 call/tick, all workspaces)               (shared box only; dedicated -> skip)
                │                                           │
     For each queued ask (work_tenant = W):                 ▼
     Check agents, tokens, cpu_ram           2b. HUB AUTHORITY (SetRoster, ws.go)
                │                                inTenant(tx) -> botSeatGate -> vendorCapGate
       At/over share of W?                       -> clusterShareGate:
      ┌─────────┴─────────┐                        pg_advisory_xact_lock + asOperatorInTx
      ▼                   ▼                        read pool + L(W) + R(W) (restores RLS)
     YES                  NO                                │
   HOLD in place      Eligible for               Over W's agent share (shared box only)?
   (write .place.wait  band pick +               ┌──────────┴──────────┐
    skip row this      do_spl_box_pick           ▼                     ▼
    tick; other        across all pool          YES                    NO
    workspaces pass!)  boxes (low/aim/high)   admitUnderCaps:        Commit roster
                                              keep already-seated,   & broadcast
                                              leave new addition out
```

### 3.2 Where Each Resource Is Enforced (and RLS / Attribution Boundary)

1. **Placer before launch (`do_spl_spawn_place`, `spl-spawn-place.func.sh`) — Primary authority for fleet worker lanes across all 3 resources**:
   - New filter `spl_spawn_place_ws_share_hold` called inside `spl_spawn_place_tick` (`:339`, right after `spl_spawn_place_refactor_hold` and before `spl_spawn_place_line`).
   - Makes **one** hub call per tick: `spool cluster-share status` (`lane_op cluster_share_status`). Returns the per-workspace snapshot `{pool: {...}, workspaces: {W: {share_pct, window, agents: {used, max, pct}, tokens: {used_micros, max_micros, pct}, cpu: {used_cores, total_cores, pct}, ram: {used_kb, total_kb, pct}, hold_reasons: [...]}}}`.
   - Each queued ask carries `work_tenant` (stamped on `fleet_asks` at enqueue from `ASK_DISCUSSION`/topic, or resolved by the hub).
   - If `hold_reasons` is non-empty for the ask's `work_tenant` (and no bypass applies — §3.4), the ask is removed from *this tick's* candidate list and its `.place.wait` line is written (published to the WUI Queue tab via `spl_spawn_place_holds_send`, call `:315`, def `:2137`):
     `workspace csitea at cluster share ceiling (30%, off-hours Europe/Berlin): agents 24/24` (or `tokens ...`, `cpu ...`, `ram ...`).
   - **Other workspaces are never blocked**: because held asks are filtered before `spl_spawn_place_line`, a queued row for another workspace immediately moves to the front of the tick and launches.
   - **Idle filler (`do_spl_spawn_fill`)**: checks `cluster-share status` for the target workspace before writing a brief or calling `do_spl_spawn_enqueue`; skips workspaces at or over their share.
   - **Hub unreachable (fail-open)**: logs one `WARN` and skips the cluster-share hold for that tick (matching `spl_refactor_hold_state` at `spl-refactor-hold.func.sh:96` and `spl_spawn_paused_why` at `spl-spawn-place.func.sh:1143-1167`, WARN at `:1155`).

2. **Hub at desk seat (`SetRoster` + `do_spl_desk_up`) — Authoritative gate for direct workspace roster additions on shared boxes**:
   - **Why `asOperatorInTx` is required**: `SetRoster` (`internal/store/postgres.go:372-412`) executes inside `s.inTenant(ctx, tenant, ...)` (`internal/store/rls.go:44`), where tenant RLS hides `fleet_desk_boxes` (`0230_fleet_seating.sql:45-52`), `box_stats` of other tenants (`0117_box_stats.sql:45-52`), and `fleet_lanes` of `op` (`0096_fleet_lanes.sql:33-40`). `clusterShareGate` therefore performs its read-only pool and count queries via **`s.asOperatorInTx(ctx, tx, ...)`** (`internal/store/rls.go:393-406`, explicitly added to `TestOperatorScopeCallers` in `internal/store/operator_scope_test.go:214` — never `asOperatorQuery`, which takes a second pool connection and deadlocks under concurrency per `rls.go:391-392`). `asOperatorInTx` restores `app.rls_scope` to its prior value immediately after the read, before `SetRoster`'s tenant-scoped `DELETE`/`INSERT` batch runs.
   - **Workspace attribution at `SetRoster`**:
     - A direct workspace desk (`TENANT_ID=W`, `do_spl_desk_up`) announces with `tenant = W`. `clusterShareGate` checks `W` using the exact shared-pool union $|L(W) \cup R(W)|$ (§2.3.1), so live fleet lanes already working for `W` (`fleet_lanes.work_tenant = W` on any shared box) count against `W`'s ceiling when `W` tries to seat another agent directly on a shared box.
     - When `tenant == op`, `SetRoster` on a shared fleet box checks `op`'s own share only against agents belonging to `op` (`COALESCE(fleet_lanes.work_tenant, op) = op` plus `op`-only roster seats not in any other workspace's `L(w)`). Fleet lanes whose `fleet_lanes.work_tenant` is another workspace `W` are **never** counted against `op` at `SetRoster` (they were already gated for `W` by the placer before launch, and counted under `L(W)`).
   - **Gate execution order inside `SetRoster`**:
     - Runs right after `botSeatGate` and `vendorCapGate` (`postgres.go:378`, `memory.go:346`).
     - Fast exit 1: if `agents` contains no *new* non-role-seat additions beyond `had` (already-seated agents on `box`), return `nil` immediately (never unseats an existing agent!).
     - Fast exit 2: via `asOperatorInTx`, check whether `box` is in $\mathcal{P}$ (and not `pins.box_mode = 'dedicated'`). If not in $\mathcal{P}$, return `nil` immediately (dedicated boxes under spec 108/181 are never gated).
     - Serialisation: acquires `pg_advisory_xact_lock(hashtext('cluster_share_gate'))` on `tx` so two shared boxes announcing concurrently for workspace `W` cannot race past `W`'s last shared-pool agent slot.
     - Evaluates prospective $|L(W) \cup R'(W)|$ against $\text{MaxAgents}(W, \text{now})$. If exceeded, returns `store.ErrClusterShareExceeded{Workspace, Resource, SharePct, Used, Limit, Window}`.
     - `ws.go` (`onAnnounce:535` and `seatRoster:578`) handles `ErrClusterShareExceeded` identically to `ErrVendorCapExceeded`: calls `admitUnderCaps` (`ws.go:618`), preserving all already-seated agents (`had ∩ agents`) and leaving out only the excess additions with a structured log line.
   - **Host courtesy pre-check in `do_spl_desk_up`** (`spl-desk-up.func.sh:113`, right after `spl_desk_cap_check`): runs `spool cluster-share check --tenant "$tenant"` on shared boxes (skipped if `<SPL_WS_BASE>/claim` exists or the agent dir already exists); exits `1` with an informative `FATAL` message if the workspace is already at its agent ceiling.

3. **CPU/RAM cross-box gauge**:
   - Measured every 5 minutes on every shared box (`do_post_box_stats` -> `box_stats_put` -> `box_lane_usage`), stamped with `work_tenant` on the hub, summed across all boxes $b \in \mathcal{P}$, and enforced by `spl_spawn_place_ws_share_hold` in the placer.
   - Never kills or renices running processes; holds new launches for the over-share workspace until its summed CPU and RAM drop below its active ceiling.

### 3.3 Window Switch Behaviour (`18:00` and `08:00`, `Europe/Berlin`)

| Transition | Active ceiling change (example `csitea`) | Running lanes | Queued asks | Token window counter |
|---|---|---|---|---|
| **Mon–Fri `18:00` (step-down)** | `75%` -> `30%` | **No mass stop.** Every running `csitea` lane keeps running until its task finishes naturally. No lane is killed, paused, or unseated. | New `csitea` asks hold in place while `csitea` sits above `30%` on any resource; other workspaces' queued asks immediately take freed slots up to their own ceilings. | Resets to `$0` for the new `18:00–08:00` window (`30%` of the 14 h window budget), so daytime burn never locks out evening work at `18:01`. |
| **Mon–Fri `08:00` (step-up)** | `30%` -> `75%` | Running lanes of other workspaces are **not** stopped or preempted; they drain naturally. | On the next 1-min placer tick, `csitea`'s `.place.wait` holds clear; queued `csitea` asks launch smoothly at the placer's normal `3..10 min` gap pace (`spl_spawn_place_gap_hold`). | Resets to `$0` for the new `08:00–18:00` window (`75%` of the 10 h window budget). |
| **Fri `18:00` -> Mon `08:00` (weekend)** | Stays `30%` | No stop. | Same `30%` ceiling all weekend. | Split into daily 24 h windows (`18:00–18:00` or midnight-aligned; exact sub-windowing confirmed in §8 Q2). |
| **DST change (CET <-> CEST)** | Always `08:00` and `18:00` local `Europe/Berlin` | Unaffected. | Evaluated via Go `time.LoadLocation("Europe/Berlin")` and `TZ=Europe/Berlin date`; never a fixed UTC offset. | Window duration uses exact elapsed UTC hours (23 h / 25 h on DST transition days). |

### 3.4 Interaction With Existing Guards and Bands

| Existing control | Precedence & interaction with Spec 199 |
|---|---|
| **Fleet load guard** (`do_spl_box_pick`: `low`/`aim`/`high`/`overflow`, disk `>= 85%`, cordon, degraded/recovering, CI busy, vendor weekly quota) | **Hardware safety always wins.** Cluster share runs *before* `do_spl_box_pick` as a per-workspace row filter. An eligible workspace's ask is still placed across all shared boxes by `do_spl_box_pick` (`low -> aim -> high -> least-over`), and still holds if every box is over overflow/disk/cordon/quota. |
| **Per-box agent ceiling** (`SPOOL_AGENT_CEILING=40`) | Today `do_spl_box_pick` already skips CI-busy boxes at `agents_live >= $cc.max_agents` (`spl-box-pick.func.sh:254-255,295`), while the non-CI `SPOOL_AGENT_CEILING=40` check runs only on the orch box (`spl-spawn-place.func.sh:852-855,947-956`). Build row B5 extends `do_spl_box_pick`'s existing per-box `capped` check to enforce each box's agent ceiling (default 40) on every shared box, keeping each box safe while allowing the placer to keep placing onto other shared boxes up to $\text{ClusterAgentCap} = \sum \text{AgentCap}(b)$. |
| **Work-class bands** (`do_spl_spawn_share`: `SPL_SPAWN_BANDS_DAY` / `_NIGHT`, `spl_spawn_place_band`) | **Nested inside eligible asks.** `spl_spawn_place_ws_share_hold` runs *first* to remove asks of workspaces at their cluster share; `spl_spawn_place_band` then selects among the remaining eligible asks by priority and work-class band. Class bands never override a workspace's cluster share ceiling. |
| **Refactor workday hold** (`do_spl_refactor_hold`, Mon–Fri `08:00–20:00` `Europe/Berlin`) | **Independent AND filter.** Both holds run before `spl_spawn_place_line`. Between `08:00–18:00` Mon–Fri, `csitea` uses up to `75%` for features/bugs/reviews while refactor rows stay held until `20:00`. Between `18:00–20:00`, `csitea`'s ceiling drops to `30%` while refactor stays held until `20:00`. |
| **Spec 147 (`tenant_agent_caps`) & M4 (`seats_bots`)** | **Independent AND gates in `SetRoster`.** Strictest cap wins (`botSeatGate` -> `vendorCapGate` -> `clusterShareGate`). |
| **Bypasses (`Class: ci`, logged R7 review seats, `SPAWN_URGENT`, `SPAWN_BYPASS`)** | Proposed default (see §8 Q4): `Class: ci` (trunk-red fix) and logged R7 review seats (which close already-running lanes and free cluster capacity) pass `spl_spawn_place_ws_share_hold`; `SPAWN_URGENT=1` and owner `SPAWN_BYPASS` pass with a `bypass.tsv` entry; regular work holds. |

---

## 4. Data Model and Configuration (`cnf`) Sketch

### 4.1 Design Decision: Schedules in Hub DB, Org-Neutral Defaults in `cnf`

Per `developer-guide.md` §2.5.1 and `csi-spl-cnf/csi-spl/all.env.yaml:309-310` (*"tenant ids are not committed"*), this repository is public and customer workspace slugs never live in git cnf; moreover, a box-local YAML file cannot serve cluster-wide reads across boxes or the hub `SetRoster` gate. Following Spec 147 (`tenant_agent_caps`, `rdb 0212`) and Fleet Load (`rdb 0118`):
- **Hub PostgreSQL (`workspace_cluster_shares`)** is the single source of truth for per-workspace share schedules (including `csitea` and any customer workspace), managed by operator admins via API/CLI and audited in `operator_audit`.
- **`csi-spl-cnf/csi-spl/all.env.yaml`** holds only **org-neutral cluster-share defaults and engine knobs** under `env.cluster_share` (validated by `EnvModels/all.py`).

### 4.2 `cnf` Sketch (`csi-spl-cnf/csi-spl/all.env.yaml`)

```yaml
env:
  cluster_share:
    # Master switch for cluster-wide workspace share enforcement (spec 199).
    enabled: false
    # Default IANA timezone when a workspace schedule omits one (matches env.rhythm.timezone).
    timezone: Europe/Berlin
    # Default per-box agent ceiling used in ClusterAgentCap when fleet_load.boxes[b] names none.
    default_box_agent_ceiling: 40
    # Whether a workspace at its ceiling may burst when no other workspace waits (Q1).
    burst_when_idle:
      agents: true
      cpu_ram: true
      tokens: false
    # Token/cost denominator mode: "budget" (daily_cost_budget_usd pro-rated per window)
    # or "relative" (share of actual window burn with relative_min_floor_usd).
    token_window_mode: relative
    # Set to a positive USD number once the owner chooses a daily cluster budget (Q2);
    # null uses relative mode with relative_min_floor_usd.
    daily_cost_budget_usd: null
    relative_min_floor_usd: 5
    # Optional prospective headroom added when checking cpu_ram before a launch.
    cpu_ram_lane_headroom:
      cpu_cores: 0.0
      ram_mb: 0
    # Max age of box_stats / box_lane_usage samples for pool membership (seconds).
    sample_max_age_s: 900
    # Behaviour if the hub is unreachable during a placer tick: true = fail-open with WARN.
    fail_open: true
```

*(Example schedule JSON written into `workspace_cluster_shares` for `csitea` via `PUT /v1/operator/workspaces/csitea/cluster-share`:)*

```json
{
  "workspace_id": "csitea",
  "timezone": "Europe/Berlin",
  "default_share_pct": 30,
  "windows": [
    {
      "days": [1, 2, 3, 4, 5],
      "start": "08:00",
      "end": "18:00",
      "share_pct": 75
    }
  ],
  "enabled": true
}
```

### 4.3 Database Migration Sketch (`<next>_workspace_cluster_share.sql`)

Latest migration on `origin/master` (`8c2fb66b27431099562796e92167eab28a77864c`) is `0344_agent_split_kind_reporting.sql`. Build row B1a claims the next sequence number with `DRY_RUN=0 ./run -a do_rdb_migration_next` before creating the file.

```sql
-- <next>_workspace_cluster_share.sql — Per-workspace cluster share schedules,
-- per-lane CPU/RAM usage samples, and stored work_tenant on fleet_asks / fleet_lanes
-- (Spec 199, SPL-7152). Forward-only, additive, idempotent.
-- DEPLOY ORDER: apply before rolling the hub image that reads these tables/columns.

SET LOCAL lock_timeout = '5s';

-- 1. Per-workspace share schedules (operator writes, workspace reads own).
CREATE TABLE IF NOT EXISTS workspace_cluster_shares (
    tenant_id          text         PRIMARY KEY
        REFERENCES tenants(tenant_id) ON DELETE CASCADE,
    timezone           text         NOT NULL DEFAULT 'Europe/Berlin'
        CHECK (length(timezone) BETWEEN 1 AND 64),
    default_share_pct  integer      NOT NULL DEFAULT 100
        CHECK (default_share_pct BETWEEN 0 AND 100),
    windows            jsonb        NOT NULL DEFAULT '[]'::jsonb
        CHECK (jsonb_typeof(windows) = 'array'),
    enabled            boolean      NOT NULL DEFAULT true,
    created_at         timestamptz  NOT NULL DEFAULT now(),
    updated_at         timestamptz  NOT NULL DEFAULT now(),
    updated_by         text         NOT NULL CHECK (length(updated_by) BETWEEN 1 AND 64)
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

-- 3. Stored target workspace on fleet_asks and fleet_lanes (NULL = operator's own work)
-- so both clusterShareGate (SetRoster via asOperatorInTx) and cluster_share_status
-- aggregate by workspace in one SQL query without per-row topic scans.
ALTER TABLE fleet_asks
    ADD COLUMN IF NOT EXISTS work_tenant text NULL
        CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');

ALTER TABLE fleet_lanes
    ADD COLUMN IF NOT EXISTS work_tenant text NULL
        CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');

CREATE INDEX IF NOT EXISTS fleet_lanes_work_tenant_live
    ON fleet_lanes (work_tenant) WHERE state = 'live' AND work_tenant IS NOT NULL;
```

**Audit trail**: every `PUT` / `DELETE` on `workspace_cluster_shares` appends a row to `operator_audit` (`rdb 0115`) with `action` in `{"set_cluster_share", "delete_cluster_share"}` and `detail` carrying `{previous, next}`.

---

## 5. API Routes, Wire Frames, and WUI Read-Only View

### 5.1 Access Matrix (Who Sees Which Share)

| Caller | Routes accessible | What they see | May edit? |
|---|---|---|---|
| **Operator workspace admin** (`operatorActor` / `operatorAuth`, spec 074) | `GET /v1/operator/cluster-share`, `GET\|PUT\|DELETE /v1/operator/workspaces/{id}/cluster-share` | Full cluster pool (shared boxes, total agent cap / cores / RAM), every workspace's schedule, live usage across all 3 resources, active holds, and dedicated-box exclusion count. | **Yes** (audited) |
| **Operator workspace read-only** (`operatorReader`, e.g., `product_owner`) | `GET /v1/operator/cluster-share`, `GET /v1/operator/workspaces/{id}/cluster-share` | Full cluster-wide read-only snapshot (`can_edit: false`). | No (`403`) |
| **Regular workspace member / admin** (`membersActor`, `rbac.TopicsRead`, matching `GET /v1/tenant/agent-caps`) | `GET /v1/tenant/cluster-share` | **Own workspace only**: schedule, active window, own `%` used vs. allowed `%` for agents, AI tokens/cost, CPU/RAM, and current hold status (`can_edit: false`). **Never** other workspaces' names/shares/usage and **never** shared-box names. | No (`403` on operator routes; `405` on non-GET tenant route) |
| **Shared operator box** (`role=cli`) | `lane_op cluster_share_status` | Full cluster snapshot for `do_spl_spawn_place` and `do_spl_spawn_fill`. | Read-only |
| **Regular workspace box** (`role=cli`) | `lane_op cluster_share_status` | Own workspace's verdict only (for `do_spl_desk_up` courtesy pre-check). | Read-only |

### 5.2 HTTP Route Contracts

- **`GET /v1/operator/cluster-share`**: returns cluster-wide snapshot:
  ```json
  {
    "as_of": "2026-12-03T10:15:00Z",
    "pool": {
      "boxes": ["box-a", "box-b"],
      "dedicated_excluded": 1,
      "agent_cap": 80,
      "cpus": 32,
      "mem_total_kb": 134217728,
      "token_window_mode": "relative",
      "daily_cost_budget_micros": null
    },
    "workspaces": [
      {
        "workspace_id": "csitea",
        "scheduled": true,
        "timezone": "Europe/Berlin",
        "active_window": {"label": "Mon-Fri 08:00-18:00", "start": "2026-12-03T07:00:00Z", "end": "2026-12-03T17:00:00Z"},
        "share_pct": 75,
        "agents": {"used": 18, "max": 60, "pct_of_cluster": 22.5, "pct_of_share": 30.0},
        "tokens": {"used_micros": 18500000, "denom_micros": 31000000, "pct_of_cluster": 59.7, "unpriced_tokens": 0},
        "cpu": {"used_cores": 6.4, "total_cores": 32, "pct_of_cluster": 20.0},
        "ram": {"used_kb": 20971520, "total_kb": 134217728, "pct_of_cluster": 15.6},
        "status": "ok",
        "hold_reasons": []
      }
    ],
    "can_edit": true
  }
  ```
- **`GET /v1/operator/workspaces/{id}/cluster-share`**, **`PUT /v1/operator/workspaces/{id}/cluster-share`**, **`DELETE /v1/operator/workspaces/{id}/cluster-share`** (+ `OPTIONS`): CRUD on one workspace's schedule. Validates IANA timezone, ISO weekdays `1..7`, `HH:MM` format, non-overlapping windows, and `0..100` percentages (`400 bad_schedule` on invalid input; `403 operator.workspaces` for non-operator; `404 not_found` for unknown workspace).
- **`GET /v1/tenant/cluster-share`** (+ `OPTIONS`): returns the caller's own workspace's schedule, active window, own `%` usage vs. allowed `%` for agents, tokens/cost, CPU, and RAM, and `status` (`ok` | `at_ceiling` | `dedicated_only`), plus `can_edit: false`. Omits `pool.boxes` and every other workspace's data.

### 5.3 WUI Read-Only View (v0.2)

1. **Operator view (`MonitoringAllocation.vue` on `/monitoring/boxes`)**:
   - Adds a lazy-loaded **Cluster Share** block (`ClusterShareCard.vue`) beside the existing fleet-load allocation cards (`MonitoringAllocation.vue:15-43`), visible only to operator readers/admins (`GET /v1/operator/cluster-share`).
   - Displays shared pool totals (shared box count, total agent slots, total cores, total RAM, excluded dedicated count) and a read-only table of workspaces with columns: Workspace, Active Window & Ceiling %, Live Agents, Window Tokens/Cost, CPU %, RAM %, Status (`OK` / `At ceiling`).
2. **Workspace view (`csi-spl-wui/src/pages/tenant-settings/agents.vue`)**:
   - Adds a read-only **Cluster Share** section directly beneath the existing spec 147 "Workspace Agent Capacity" table (`agents.vue:49-69`), reading `GET /v1/tenant/cluster-share`.
   - Displays the workspace's configured schedule (e.g., `Mon–Fri 08:00–18:00 Europe/Berlin: 75% · Other times: 30%`), current active window, and three read-only resource rows (Agents, AI Tokens/Cost, CPU/RAM) with `% used / % ceiling` and status badge (`Within share` / `At ceiling` / `Dedicated box`). Hidden gracefully if the hub does not yet serve the route.
3. **i18n & perf budget**:
   - Every visible string lives under `cluster_share.*` keys across all 19 locale files in `csi-spl-wui/i18n/locales/*.json`, verified by `do_spl_lang_review_gct` and `i18n-parity` / `i18n-no-raw-text` unit tests.
   - `ClusterShareCard.vue` and `utils/cluster-share.mjs` are lazy-loaded only by `/monitoring/boxes` and `/tenant-settings/agents`, keeping `ci_initial_gzip_kb` within the 155 KB ceiling.

---

## 6. Tests, Acceptance Criteria, and Red Controls

### 6.1 Acceptance Criteria

- **AC-01 (Cluster-Wide Sum Across Multiple Boxes)**: With two shared boxes (`box-a`, `box-b`, 40 agent slots and 16 cores each -> pool = 80 agents, 32 cores) and `csitea` at `75%`, `csitea` may run 35 agents on `box-a` + 25 on `box-b` (= 60 = 75% of cluster); a 61st `csitea` ask holds in place, even though `box-b` still has 15 free slots.
- **AC-02 (Schedule Window Transitions & DST)**: Evaluating `csitea`'s schedule (`Mon–Fri 08:00–18:00 Europe/Berlin: 75%`, else `30%`) returns `75%` at `2026-12-03T07:00:00Z` (08:00 CET) and `2026-07-02T06:00:00Z` (08:00 CEST), and `30%` at `2026-12-03T17:00:00Z` (18:00 CET), `2026-07-02T16:00:00Z` (18:00 CEST), and Saturday `2026-12-05T10:00:00Z`.
- **AC-03 (No Mass Stop at `18:00`)**: When `csitea` has 40 live lanes at `17:59` (`50%`) and the clock crosses `18:00` (`30%` = 24 slots), zero running lanes are killed or unseated; a new `csitea` ask holds in `.place.wait` while a queued ask for another workspace (`ws-other`) launches on the same tick.
- **AC-04 (Dedicated Box Exclusion)**: A box pinned with `pins.box_mode = 'dedicated'` (spec 108 / 181) is excluded from `pool.boxes`, `pool.agent_cap`, `pool.cpus`, `pool.mem_total_kb`, and `UsedAgents`; `SetRoster` on that box always succeeds even when the workspace's shared-cluster ceiling is `0%`.
- **AC-05 (AI Token/Cost Window Ceiling)**: When `csitea`'s `fleet_token_burn_events` (`box_tag IN Pool`) reach its window ceiling, the placer holds new `csitea` asks with a `tokens` hold reason; at the next window boundary (`18:00` / `08:00`), window burn resets to 0 and queued asks resume.
- **AC-06 (CPU/RAM Cross-Box Gauge)**: When `csitea`'s summed `box_lane_usage` across `box-a` + `box-b` reaches `>= 30%` of `ClusterCPUs` or `ClusterMemKB` during off-hours, the placer holds new `csitea` asks even if `UsedAgents < MaxAgents`; system/CI processes (`lane = "-"`) do not count against `csitea`.
- **AC-07 (Spec 147 + Spec 199 AND Semantics)**: A workspace with `share_pct = 75%` (60 slots) and spec 147 `claude: 1` is still refused a 2nd `claude` seat by `vendorCapGate`.
- **AC-08 (Strict Tenant Isolation & RBAC)**: A `csitea` workspace admin calling `PUT /v1/operator/workspaces/csitea/cluster-share` gets `403`; calling `GET /v1/tenant/cluster-share` returns only `csitea`'s schedule and percentages with zero other-workspace or box-name leakage; `POST`/`PUT` on `/v1/tenant/cluster-share` returns `405`.
- **AC-09 (Per-Box Window Ceiling Does Not Block Other Boxes)**: When the orch box is at 40 windows while `box-b` has 10 windows and low load, `do_spl_spawn_place` places onto `box-b` instead of holding the whole queue.
- **AC-10 (Fail-Open on Hub Unreachable)**: If `spool cluster-share status` times out or fails, `do_spl_spawn_place` logs one `WARN` and continues placing without crashing or stalling the queue.
- **AC-11 (Fleet-Lane Attribution Does Not Mischarge `op` at `SetRoster`)**: A live fleet lane in `fleet_lanes` on `box-a` with `work_tenant = 'csitea'` counts in `L(csitea)` (reducing `csitea`'s remaining shared-pool slots on `box-b`) and does **not** count against `op` when `op` announces a new seat in `SetRoster`.

### 6.2 Red Controls (Mandatory per `developer-guide.md` §2.12.1)

| Control | Planted defect (must turn test RED) | Green assertion |
|---|---|---|
| **C1 (Cluster vs. Per-Box)** | Evaluate agent share per box instead of summed across `box-a` + `box-b`. | AC-01 fails when per-box logic allows 30+30 or blocks 35+5 on `box-a`; passes with cluster sum. |
| **C2 (Dedicated Exclusion)** | Drop `box_mode != 'dedicated'` filter in pool query. | AC-04 fails when dedicated box inflates `pool.agent_cap` or blocks seating; passes with filter restored. |
| **C3 (Concurrent `SetRoster` Race + `asOperatorInTx` Scope, Postgres)** | Remove `pg_advisory_xact_lock` in `clusterShareGate`, run the pool read without `asOperatorInTx` (so tenant RLS returns 0 pool boxes), or drop `asOperatorInTx`'s `app.rls_scope` restore before the roster `DELETE`/`INSERT` batch (`postgres.go:385-411`). | Two concurrent `SetRoster` calls from `box-a` and `box-b` seating new non-role-seat agents into workspace `W` for `W`'s last shared-pool slot both succeed (RED); with lock + `asOperatorInTx`, exactly one admits and one trims (GREEN, `PRE_PUSH_TIER=full`). Also asserts `current_setting('app.rls_scope') = 'tenant'` before the roster `DELETE`/`INSERT` batch (dropping restore lets RLS `WITH CHECK` pass under operator scope -> RED), and verifies AC-11 (`fleet_lanes.work_tenant = W` counted under `W`, not `op`). |
| **C4 (RLS & Privilege Escalation)** | Drop `tenant_scope` SELECT-only policy or operator check. | Non-operator `PUT` returns `200` or tenant query sees another tenant's row (RED); with policy + guard, `403` / 0 rows (GREEN). |
| **C5 (Placer Bypass / No Head-of-Line Block)** | Return early on first held workspace ask instead of filtering it out of `rows`. | `ws-other` ask behind held `csitea` ask fails to launch (RED); with per-row filter, `ws-other` launches on the same tick (GREEN). |
| **C6 (DST Wall Clock)** | Hardcode `UTC+1` instead of `Europe/Berlin` in schedule evaluator. | Summer `2026-07-02T06:00:00Z` (08:00 CEST) evaluates as `30%` instead of `75%` (RED); with `LoadLocation("Europe/Berlin")`, evaluates as `75%` (GREEN). |

---

## 7. Build Rows (Disjoint File Sets, Sequenced, With Red Controls)

Every build row owns a strictly disjoint set of files. **B1a** and **B2** may run in parallel; **B1b** and **B3** run in parallel after B1a; **B4** runs after B1b and B3; **B5**, **B6**, and **B7** run in parallel after B4 (B5 also after B2); **B8** lands last.

| Row | Depends On | Scope | Disjoint Files Owned | Test & Red Control | Kind |
|---|---|---|---|---|---|
| **B1a** | — | Migration (`workspace_cluster_shares`, `box_lane_usage`, `fleet_asks.work_tenant`, `fleet_lanes.work_tenant`), schedule evaluator, and CRUD store (Postgres + Memory) | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_cluster_share.sql`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/box_lane_usage_memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_test.go` | Go store + Postgres tests (`PRE_PUSH_TIER=full`): **C4** (RLS fail-closed), **C6** (DST CET/CEST), `TestRLSCoversEveryTenantTable`. | `complex_coding` |
| **B1b** | B1a | `clusterShareGate` in `SetRoster` (`asOperatorInTx` + `pg_advisory_xact_lock`), `TestOperatorScopeCallers` registration, `fleet_lanes.work_tenant` stamping on `PutFleetLane`, `ws.go` `ErrClusterShareExceeded` -> `admitUnderCaps` | `csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_gate.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/memory.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lane.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_lane_postgres.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/operator_scope_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/ws.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_lane.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/cluster_share_gate_test.go` | Go store + Postgres tests (`PRE_PUSH_TIER=full`): **C1**, **C2**, **C3**, AC-07, AC-11, `TestOperatorScopeCallers`. | `complex_coding` |
| **B2** | — | Cluster-share defaults in cnf and conf-validator model | `csi-spl-cnf/csi-spl/all.env.yaml`<br>`csi-spl-cnf/src/python/conf-validator/EnvModels/all.py`<br>`csi-spl-cnf/src/python/conf-validator/tests/test_cluster_share.py` | `pytest test_cluster_share.py` + `do_tpl_gen` + `git diff --exit-code` (control: invalid `timezone` or negative budget fails validation). | `simple_coding` |
| **B3** | B1a | Per-lane CPU/RAM collector in `BoxSampler`, `box_stats_put` ingestion with `work_tenant` stamp, backward-compat strip in `do_post_box_stats` | `csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_lane_usage.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_sample.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hubclient/box_lane_usage_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_stats.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/box_stats_lane_usage_test.go`<br>`csi-spl-orc/src/bash/run/post-box-stats.func.sh`<br>`csi-spl-orc/src/bash/tests/post-box-stats-lane-usage.tst.sh` | Go fixture `/proc` + tmux-pane test (control: unattributed pid lands on `-` and is excluded from workspace sum); bash strip-retry test against legacy hub error. | `complex_coding` |
| **B4** | B1b, B3 | Hub HTTP routes (`/v1/operator/cluster-share`, `/v1/operator/workspaces/{id}/cluster-share`, `/v1/tenant/cluster-share`), `lane_op cluster_share_status`, `fleet_asks.work_tenant` wire/store plumbing, `spool cluster-share` CLI | `csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/operator_cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/tenant_cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/server.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/operator.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/cluster_share_test.go`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/cluster_share.go`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/cluster_share_test.go` | Hub HTTP + WS tests: AC-01, AC-04, AC-05, AC-06, AC-08, C2, C4; CLI `status` and `check` exit codes (`0` ok, `3` at ceiling). | `complex_coding` |
| **B5** | B2, B4 | Placer hold filter `spl_spawn_place_ws_share_hold`, per-box ceiling extending `do_spl_box_pick`'s existing CI-busy cap to all shared boxes, `work_tenant` stamp in `do_spl_spawn_enqueue`, idle filler gate in `do_spl_spawn_fill` | `csi-spl-orc/src/bash/run/spl-cluster-share.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`<br>`csi-spl-orc/src/bash/run/spl-box-pick.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`<br>`csi-spl-orc/src/bash/run/spl-spawn-fill.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-cluster-share.tst.sh` | `spl-cluster-share.tst.sh`: AC-03, AC-09, AC-10, **C5** (held `csitea` row lets `ws-other` pass on the same tick; `ci` and review seat bypass; hub-down fail-open WARN). | `complex_coding` |
| **B6** | B4 | Host desk seating courtesy pre-check (`spl_desk_cluster_share_check`) | `csi-spl-orc/src/bash/run/spl-desk-up.func.sh`<br>`csi-spl-orc/src/bash/tests/desk-cluster-share.tst.sh` | `desk-cluster-share.tst.sh`: refuses new seat on shared box at ceiling (exit 1); skips check on dedicated box (`claim` present) and on existing desk dir re-seat. | `simple_coding` |
| **B7** | B4 | WUI read-only Cluster Share views (Monitoring + Workspace Settings) and 19-locale i18n | `csi-spl-wui/src/utils/cluster-share.mjs`<br>`csi-spl-wui/src/components/ClusterShareCard.vue`<br>`csi-spl-wui/src/components/MonitoringAllocation.vue`<br>`csi-spl-wui/src/pages/tenant-settings/agents.vue`<br>`csi-spl-wui/i18n/locales/*.json`<br>`csi-spl-wui/tests/unit/cluster-share.test.mjs`<br>`csi-spl-wui/tests/e2e/cluster-share.test.mjs` | Unit tests + Chrome e2e (operator sees all workspaces; regular workspace member sees own only, no edit controls, no other workspace names); `Lang-review: gct`; initial chunk `<= 155 KB`. | `simple_coding` |
| **B8** | B5, B6, B7 | Fleet rules index, user settings help, and spec status update | `csi-spl-doc/doc/md/fleet-rules-index.md`<br>`csi-spl-doc/doc/help/user-settings.md`<br>`csi-spl-doc/specs/199-workspace-cluster-share/spec.md` | `./run -a do_check_fleet_rules_drift` green (control: broken path reference turns drift check red). | `specs_and_docs` |

---

## 8. Open Questions for the Owner

The dispatch lease holder turns these numbered questions into a UI form (`poll` block, `csi-spl-doc/doc/help/how-to-post.md` §7) before build rows B1a–B8 start.

1. **Idle-cluster burst vs. strict ceiling**: Outside working hours (`csitea` = `30%`), if **no other workspace** has queued or active work on the shared cluster, what should happen?
   - **(A) Recommended**: Work-conserving for agents and CPU/RAM (allow `csitea` to burst above `30%` while no other workspace waits, pulling back as soon as another workspace queues work), but **strict** `30%` ceiling on AI tokens/cost so off-hours spend never eats the daily/weekly budget.
   - **(B)**: Strict `30%` ceiling on all three resources at all times (leaving up to `70%` of the cluster idle when no other workspace waits).
   - **(C)**: Work-conserving on all three resources (ceiling applies only when another workspace has queued or active work).

2. **AI tokens/cost 100% denominator and window reset**: How should a workspace's AI token/cost share percentage be computed in each schedule window? *(If you pick A, please also state the initial daily cluster USD list-value budget to configure.)*
   - **(A) Recommended**: Against an owner-configured daily cluster USD list-value budget, pro-rated to each active schedule window (`08:00–18:00` = 10/24 of the daily budget, `18:00–08:00` = 14/24) and resetting at each window boundary so daytime `75%` spend never blocks the `18:00` window; falls back to relative share with a `$5` minimum floor while no budget is set.
   - **(B)**: Relative share of actual fleet token spend in the current window (with a configurable minimum floor so the first lane at `08:01` is not blocked as `100%`), no explicit dollar budget.
   - **(C)**: Rolling 24-hour relative share of actual fleet token spend instead of resetting at `08:00`/`18:00`.

3. **Unlisted workspaces and internal fleet work (`op` / `t1`)**: How should the remaining capacity (`25%` workday / `70%` off-hours when `csitea` is `75%` / `30%`) be allocated to other workspaces without explicit schedules (and to internal fleet refactor/bug/perf work if `op` is a separate workspace from `csitea`)?
   - **(A) Recommended**: Any workspace with no explicit schedule shares the unallocated remainder (`100% - sum(active explicit shares)`), and the operator may also assign `op` (e.g., `t1`) its own explicit schedule if separate from `csitea`.
   - **(B)**: Split the remainder equally across active unlisted workspaces (`remainder / N`).
   - **(C)**: Require every shared-pool workspace to have an explicit schedule; unlisted workspaces get a fixed small default (e.g., `10%`).

4. **Bypass rules for urgent and infrastructure work**: Which work may bypass a workspace's cluster share ceiling?
   - **(A) Recommended**: Role seats (`c-001..c-003`) are exempt from counting; `Class: ci` (trunk-red fixes), logged R7 review seats (which finish and free already-running lanes), `SPAWN_URGENT=1`, and owner `SPAWN_BYPASS` pass the share ceiling (recorded in `bypass.tsv`).
   - **(B)**: Only role seats and `Class: ci` bypass; review seats and `SPAWN_URGENT` still wait for share.
   - **(C)**: Only role seats are exempt; even `Class: ci` obeys the workspace share ceiling.

5. **Overlapping explicit schedules across multiple workspaces**: If the operator configures explicit schedules for two or more workspaces whose active shares overlap at the same hour, may their sum exceed `100%`?
   - **(A) Recommended**: Allow overcommit (`sum > 100%`, logged as a warning in the API/UI), because shares are ceilings rather than hard reservations and cluster hardware limits still cap total usage.
   - **(B)**: Refuse any schedule write that makes `sum(share_pct) > 100%` at any hour of the week (`400 schedule_overcommit`).

6. **Working days vs. public holidays**: Should "every working day" be plain Monday–Friday (ISO days `1..5`, matching `do_spl_refactor_hold`), or also exclude public holidays?
   - **(A) Recommended**: Plain Monday–Friday (`1..5`) in v0.2, matching `do_spl_refactor_hold`; optional holiday dates can be added later if needed.
   - **(B)**: Include a configurable holiday date list in `workspace_cluster_shares` / cnf from the start so holidays use the `default_share_pct` (`30%`).

7. **Operator WUI edit form in the first wave**: Should the first build wave ship read-only WUI views + operator API/CLI schedule management, or also include an operator schedule editor UI?
   - **(A) Recommended**: Read-only WUI views (Monitoring + Workspace Settings) and operator API/CLI in rows B1a–B8; add an operator schedule editor UI in `OperatorPane.vue` as a follow-up row B9 once the owner confirms the live behaviour.
   - **(B)**: Include the operator schedule editor form in the first wave (adds one extra WUI build row).

---

## 9. Review Disposition (v0.1 -> v0.2)

Independent Claude R7 spec review by `c-454` (`FAIL` on `25066d4711b46e4d6614dbd90b230f922797ddc5`, msg `384ed5ff`):

| Item | Reviewer finding | Resolution in v0.2 | Status |
|---|---|---|---|
| **W1** | `SetRoster` runs under tenant RLS (`inTenant`, `rls.go:44`), which cannot read `fleet_desk_boxes`, other-tenant `box_stats`, or `op`'s `fleet_lanes`; fleet-box seats also arrive with `tenant = op` rather than work workspace `W`. | §3.2 item 2 specifies `s.asOperatorInTx(ctx, tx, ...)` (`rls.go:393`, registered in `TestOperatorScopeCallers`), adds `fleet_lanes.work_tenant` stamped at `PutFleetLane` (`box_lane.go:179`), defines exact attribution (`op` is never charged for fleet lanes working for another workspace `W`), and rescopes C3 + adds AC-11. | **Folded** |
| **W2** | §2.3.1 cited `workspace_own_lanes.go:85,95`, whose `ownLanesOf` / `rosterLanes` filter keeps *non-fleet* boxes only (the inverse of the shared pool). | Removed the misleading citation; §2.3.1 now states the exact shared-pool dedup rule $|L(W) \cup R(W)|$ restricted to $b \in \mathcal{P}$, and §1.2 notes `workspace_own_lanes.go` is the inverse filter. | **Folded** |
| **W3** | Build row B1 was too large (12 files, 5 controls). | Split into B1a (8 files: migration, schedule evaluator, store CRUD, C4/C6) and B1b (9 files: `clusterShareGate` in `SetRoster`, `asOperatorInTx`, `fleet_lanes.work_tenant` stamping, `ws.go`, C1/C2/C3). B3 now depends on B1a; `fleet_ask.go` moved to B4. All 9 rows strictly disjoint. | **Folded** |
| **N1** | `do_spl_box_pick` already caps CI-busy boxes per box (`spl-box-pick.func.sh:254-255,295`). | Updated §0.2, §1.1 row 3, §3.4, and row B5 to extend `do_spl_box_pick`'s existing per-box `capped` check to all shared boxes. | **Folded** |
| **N2** | Q2 (DB vs. cnf) is settled by `all.env.yaml:309` + spec 147 (`rdb 0212`); Q3 recommended an unapproved `$200/day` number. | Settled DB + org-neutral cnf defaults in §4.1 and dropped Q2; set `daily_cost_budget_usd: null` in §4.2 cnf sketch and updated Q2 (old Q3) to ask the owner for the initial budget number. | **Folded** |
| **N3** | Spec assumed `csitea != t1` without verifying. | Made §2.2 and §8 Q3 neutral to whether `csitea` equals `op` or is a distinct tenant (`COALESCE(work_tenant, op)` handles both). | **Folded** |
| **N4** | `spl_spawn_place_holds_send` `:315` is call site (def `:2137`); `:1155` WARN sits inside `spl_spawn_paused_why` (`:1143`). | Clarified both citations in §3.2 item 1. | **Folded** |
| **N5** | Delta R7 (`PASS` on `f8cb29786`): §2.3.1 item 1 phrased `fleet_lanes.work_tenant` stamping in present tense. | Clarified to `will be stamped by row B1b at PutFleetLane` in §2.3.1 item 1. | **Folded** |
| **N6** | Delta R7 (`PASS` on `f8cb29786`): B1b C3 should also assert `app.rls_scope` is restored to `tenant` before the roster `DELETE`/`INSERT` batch (`postgres.go:385-411`). | Added the `app.rls_scope` restore planted defect and assertion to C3 in §6.2. | **Folded** |

<!-- version: 0.2.0 · updated: 2026-12-03 · last-edit: 2026-12-03T14:32:00Z -->
