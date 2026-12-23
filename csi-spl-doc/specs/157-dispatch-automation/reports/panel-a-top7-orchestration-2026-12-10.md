# Panel A (agy) Evaluation: Top 7 Orchestration & Availability Problems vs. LangGraph, CrewAI, and Microsoft Agent Framework

**Issue**: `SPL-7644` · **Epic**: `SPL-2398` · **Spec**: `csi-spl-doc/specs/157-dispatch-automation`  
**Evaluator**: Panel A (`a-450`, agy — independent evaluation; no contact with Panel B)  
**Date**: `2026-12-10` · **Measured tree**: `origin/master` @ `46a2da80f5` · **Telemetry window**: 14 days (`2026-11-26` .. `2026-12-10T06:45Z`)  
**Scope**: Read-only study on the 16-core worker/standby box (`<this-box>`); `<orch-box>` denotes the peer box holding `lease.orch` and `lease.dispatch` at measurement time (`do_spl_dispatch_lease` -> `c-003@<orch-box> 35`). No code, queues, gates, or boxes were mutated. Box tags, OS user names, and credential paths are omitted per public distribution hygiene.

> **Owner's ask** (HUM-10, topic `6c21bb90`, msg `e6e20761`, following the top-3 verdict `621303f2`):  
> *"Now the panel should list our top 7 problems related to the orchestration and availability and try to implement the approaches from the big boys, but first list and analyse them for me to compare."*

---

## Executive Summary: Top 7 Problems Ranked by Measured Cost

Ranking weights four empirical costs observed over the last 14 days: **lane-hours lost**, **landing delay**, **dispatcher/owner attention burned**, and **availability/capacity outages**.

| Rank | Problem | Measured Cost (14d window, `<this-box>` + CI) | Best Approach of the Three | Effort |
|---|---|---|---|---|
| **1** | **Serial trunk landing queue (~20–22 lanes deep) & rebase-and-re-gate cascade** | Up to **22 lanes** queued (`#10`–`#22` on `<this-box>` alone); **6–24.6 h** idle wait per finished lane (`c-845`/`c-763` 24.6 h+, `c-161` 9.5 h+ across 6 full-gate attempts); **95.2%** probability a 90-min gate loses the race against trunk (`100` pushes / `49.3 h` = `2.03/h`). | **LangGraph** (`PostgresSaver` + `multitask_strategy="enqueue"` + `Send` speculative validation) **paired with** a real git merge queue (none of the 3 ships git merge-queue semantics natively). | **L** |
| **2** | **CPU & swap over-subscription inflating local pre-push gates to 1–2.5 h** | On 16 cores: `load1` **median 31.46 (1.97×)**, **p90 68.11 (4.26×)**, **max 148.92 (9.31×)**; `>=3×` cores **25.0%** of the fortnight (**83.9 h**); swap **median 15.1 GB / max 33.9 GB**. Local `orc` gate **5,196 s (86.6 min)** vs CI p90 **490 s (8.2 min)** (**10.6× slower**); `gate_slots=2` queue up to **11 deep**. | **None solves OS CPU/cgroup scheduling natively**; closest pattern is **LangGraph** `max_concurrency` / **MAF** `ConcurrentBuilder` worker-pool caps, **paired with** OS cgroups + remote/CI gate offloading. | **M** |
| **3** | **Weekly vendor quota exhaustion & 10 h stale-hold lapses (Grok & Claude)** | **81.5 vendor-hours** at `>=99%` on `<this-box>` (**69.1 h** Grok = 20.6% of fortnight; **12.4 h** Claude); **5** `WEEKLY HOLD LAPSED` alerts clearing 100% holds after 10 h; **199** `WATCHDOG (093 S2 kind=limit)` alerts; DOA lanes spawned into exhausted vendors (`g-131`). | **CrewAI** (`RPMController` / `max_rpm` pacing) for proactive throttling + **LangGraph** (`RetryPolicy` + state-graph vendor failover router); **none** tracks multi-day consumer-CLI weekly quotas natively. | **M** |
| **4** | **Hourly lane rotation killing long pre-push gates & in-flight work (`SPL-7618`)** | **4,733** rotations in 14d; **3,345 (70.7%)** cut at deadline while in-flight; **30** explicit `ROTATE_LANE_GATE_MAX_AGE` (120 min) gate kills (**~60+ gate-hours annihilated**, single worst kill **373 min** on `g-806`; `c-161` cut **3×** in 7 h despite 4 manual `wd_hold` extensions); **231** `ALERT age` notices. | **LangGraph** (super-step `PostgresSaver` checkpointing + durable resume) or **MAF** (`WorkflowCheckpoint` + Durable Task extensions) — decouple long-running gate activities from interactive LLM session lifetimes. | **M** |
| **5** | **Shared OAuth login expiry & cross-box renewal stopping active lanes** | **28** expiry/stuck episodes in 14d; **994 min (16.6 h)** with `probe!=ok`; up to **19 panes frozen simultaneously** (`2026-12-04T15:05Z`); **77** panes forcibly stopped, **75** restored, **1** failed restore, **129** `WATCHDOG (093 S2)` alerts, **302** `login-check@` notes, plus failed `dispatch-rotate` failover. | **None solves interactive CLI OAuth session sharing**; **MAF** (`RequestPort` pause/resume + managed identity patterns) + **LangGraph** (`interrupt()` + `RetryPolicy`) provide the cleanest *pause-without-kill* workflow model; real fix is API-key / service-principal auth + decoupled token broker. | **M–L** |
| **6** | **Ephemeral box-local landing state rebuilt from truncated messages, dropping lanes** | `$SPOOL_ROOT/dispatch/land-order.txt` **absent** on `<this-box>`; **400** `orch-rotate` starts (`47` errors) + **1,746** `dispatch-rotate` starts (`105` errors); `spl-rotate-lib.func.sh` truncates handoff channels to **120–200 chars** and pokes to **<=600 chars**; **4** explicit truncation incidents, dropped tail lanes (`c-379`, `c-252`), and **38** `ASKS FALLBACK` (60+ min unacked) alerts. | **LangGraph** (`PostgresSaver` typed state graph — zero prose handoffs, zero truncation) closely followed by **MAF** (`CheckpointStorage` typed `WorkflowCheckpoint`). | **S–M** |
| **7** | **False `done-claim` alert storms from unlocked flat-file `registry.tsv` races (`SPL-7639`)** | **183** alert runs totaling **284** alerts (**307** in role-seat spool archive), **17** multi-alert bursts (`>=3`/tick), peaking at **16 false alerts in 1 tick** (`2026-12-10T02:45:02Z`); **58 of 60** non-test scripts referencing `registry.tsv` still read/write it **without** `registry.tsv.lock`. | **LangGraph** (`PostgresSaver` ACID transactions + typed lane lifecycle enum) — replaces flat-file TSV state with transactional Postgres rows and explicit `review_pending` / `land_queued` states. | **S** |

> **Key cross-cutting finding**: Problems **1, 2, 4, 6, and 7** are a **single reinforcing failure loop**. CPU over-subscription (P2) stretches a 15-minute gate to 90–144 minutes -> a 90-minute gate hits the 120-minute `ROTATE_LANE_GATE_MAX_AGE` cut (P4) and loses the race against a 2-push/hour trunk (P1) -> 20+ finished lanes stack up in an un-replicated text file (`land-order.txt`), which gets truncated across hourly orchestrator rotations (P6) -> while those 20+ lanes sit idle holding `origin/review/*` heads, an unlocked flat-file read of `registry.tsv` fires a 16-alert false `done-claim` storm (P7) AND those idle lanes keep consuming memory/swap and 40-agent ceiling slots, feeding straight back into P2.

---

## Methodology & Reproducible Baseline

All measurements were gathered read-only on `2026-12-10` between `06:40Z` and `06:45Z` on tree `46a2da80f5` (`git rev-parse --short HEAD`).

- **CI Gate Baseline** (`cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`):
  - Window: `2026-12-08T04:57:30Z .. 2026-12-10T06:16:25Z` (`49.3 h`, `100` runs on `master` = **2.03 pushes/h**, ~49 pushes/day).
  - Verdicts: `85 success`, `9 failure`, `5 cancelled`, `1 running`.
  - Clean GitHub Actions runner p90 wall times: `hub: go test` **1,005 s** (`n=66`), `hub: Postgres gate` **993 s** (`n=66`), `orc: feature tests` **490 s** (`n=86`), `iac: tfvars parity` **431 s** (`n=86`), `wui: nuxt generate` **168 s** (`n=65`), `wui: unit + typecheck` **159 s** (`n=65`).
  - Failed-job breakdown (9 failed runs, 2 schedule repeats): `3` `orc: hermetic action tests 3/4`, `2` `wui: browser e2e 1/8`, `1` each on `wui: browser e2e` `4/8`, `5/8`, `6/8`, and `mapped 1/2`.
- **Spool Role-Seat Archives** (`$SPOOL_ROOT/{c-001,c-002,c-003}/{archive,outbox,inbox}`, 14-day mtime filter, deduplicated by message id, excluding `spawn-request v1` envelopes): `23,292` unique operational messages (`550` GC reports, `471` `WATCHDOG` alerts, `307` `done-claim check:` alerts, `302` `login-check@` notes, `501` quota mentions, `41` land-order/slot mentions, `38` `ASKS FALLBACK` alerts).
- **Box Cron Telemetry** (`$SPL_VAR_APP_DIR/{box-stats,lane-rotate,agent-login-check,weekly-limit-alert,done-claim-check,orch-rotate,dispatch-rotate}/`, filtered to `>=2026-11-26`).
- **Specs & Rules Audited**: `csi-spl-doc/specs/157-dispatch-automation/spec.md`, `166-orchestrator-daily-rhythm/spec.md`, `068-peer-seats/spec.md`, `016-spool-testability/spec.md`, `027-spool-performance/spec.md`, and `csi-spl-doc/doc/md/fleet-rules-index.md`.

---

## Detailed Analysis of the Top 7 Problems

---

### Problem 1: Serial Trunk Landing Queue (~20–22 Lanes Deep) & Rebase-and-Re-Gate Cascade

#### 1.1 Measured Evidence & Cost
- **Queue depth (`#10`–`#22`)**:
  - Source command: `python3 -c 'import glob,json,os,time,re; ...'` scanning `$SPOOL_ROOT/c-001/outbox/*.json` for `GC ... 2026-12-10` reports ->
  - `2026-12-10T04:01:41Z`: *"5 lanes queued behind the `c-001@<orch-box>` land order (`#10`–`#22`)"* (`c-134`, `c-156`, `c-252`, `c-845`, `c-889` all idle on `<this-box>` waiting for a land slot).
  - `2026-12-10T06:01:34Z`: *"land queue backlog - `c-763 #7`, `c-134 #10`, `c-156 #11`, `c-889 #15`, `c-379`, `c-252` all idle on a land slot from `c-001@<orch-box>`"*.
- **Wait durations per finished lane**:
  - Source command: scanning `$SPOOL_ROOT/{c-001,c-002,c-003}/{archive,outbox}` for earliest ready/gate timestamps of queued lanes vs `2026-12-10T06:40Z` ->
  - `c-845` (first ready/gate note `2026-12-09T06:01:41Z`): **24.6 h** waiting to land.
  - `c-763` (first gate-slot note `2026-12-09T06:01:12Z`, `place 7 of 11`): **24.6 h** waiting to land.
  - `c-161` (`SPL-7604`, `#2` in land order): **9.5 h+** total (`2026-12-09T21:06Z` -> `2026-12-10T06:40Z`), forced through **6 consecutive full-tier pre-push gates** (`prepush-full6.log`) as `origin/master` advanced past `e3f5ff71e2` -> `e74b440b54` -> `SPL-7609` -> `f9fdcc4b52`.
- **Structural race math**:
  - Source command: `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` -> `100` runs over `49.3 h` = **2.03 pushes/h**.
  - Under a Poisson arrival model at `lambda = 2.03/h`, a lane whose local gate takes `90 min` (`1.5 h`) faces probability `1 - exp(-2.03 * 1.5) = 95.2%` that `master` moves before the gate finishes, invalidating the push and forcing a rebase + re-gate. Even though `SPL-7579` (`9f29495df3`, `61531e3bf2`, `ac6e97280b`) added a fast re-gate for disjoint paths, any touching of shared `orc`/`iac` gate inputs or a rotation reset wipes the in-memory run id and forces another 87–144 min full gate.
- **Cost**: Roughly **120–250+ lane-hours/week** of completed, R7-reviewed work sitting idle, occupying **25–55%** of the 40-agent fleet ceiling (`fleet-rules-index.md` § 2), and burning human/orchestrator turns manually issuing one-by-one land slots.

#### 1.2 Root Cause in `csi-spl`
- `csi-spl-orc/src/bash/run/spl-push-master.func.sh` runs each lane's rebase-gate-push loop independently on its own worktree (`PUSH_RETRIES=4`), with no centralized merge queue or batching.
- Because concurrent pushes race on `origin/master` and re-trigger expensive local pre-push hooks, `c-001@<orch-box>` manually serializes landings one-at-a-time in prose (`land-order.txt`), reducing fleet landing throughput to `1 / (gate_time)` (~0.5–1.5 full-tier landings/hour).

#### 1.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph**:
  - **Queueing & concurrency serialization**: LangGraph Server / Platform natively provides per-thread `multitask_strategy` (`enqueue`, `rollback`, `interrupt`, `reject`) backed by PostgreSQL ([LangGraph Double-Texting / Multitask Docs](https://docs.langchain.com/oss/python/langgraph/double-texting), [`libs/checkpoint-postgres`](https://github.com/langchain-ai/langgraph/tree/main/libs/checkpoint-postgres)).
  - **Speculative parallel validation + ordered commit**: Using the Pregel engine's [`Send` API](https://docs.langchain.com/oss/python/langgraph/graph-api#send) ([`libs/langgraph/langgraph/pregel`](https://github.com/langchain-ai/langgraph/tree/main/libs/langgraph/langgraph/pregel)), a "Land Supervisor" graph can fan out speculative rebase+test jobs in parallel for queue positions `#1..#K` (speculative merge train), checkpoint each verdict in `PostgresSaver`, and commit sequentially to `master` only for the contiguous green prefix.
  - **Where LangGraph has NO answer**: LangGraph has **no native Git merge-queue or git rebase/conflict-resolution primitive** — git worktree management, patch-id equivalence, and GitHub push protection remain custom tool/executor code.
- **CrewAI**:
  - **Flows & sequential/hierarchical processes**: CrewAI Flows (`@start`, `@listen`, `@router` in [`src/crewai/flow/flow.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/flow/flow.py), [CrewAI Flows Docs](https://docs.crewai.com/en/concepts/flows)) can model a deterministic state machine that calls crews or shell tools in order, with `Process.hierarchical` ([CrewAI Processes Docs](https://docs.crewai.com/en/concepts/processes)) delegating to a manager agent.
  - **Where CrewAI has NO answer**: Built-in persistence (`SQLiteFlowPersistence` in [`src/crewai/flow/persistence/sqlite.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/flow/persistence/sqlite.py)) is a **local SQLite file** with no distributed multi-box queue locking, no native speculative merge-train fan-out/rollback, and no git-aware conflict serialization. Using `Process.hierarchical` with an LLM manager to manage a landing queue would actually *re-introduce* the exact LLM overhead `spec 157` forbids.
- **Microsoft Agent Framework (MAF)**:
  - **Workflows & Fan-Out/Fan-In**: MAF models deterministic pipelines as typed Executor graphs (`SequentialBuilder`, `ConcurrentBuilder`, `MagenticBuilder`) in [`python/packages/core/agent_framework/_workflows/`](https://github.com/microsoft/agent-framework/tree/main/python/packages/core/agent_framework/_workflows) ([MAF Workflows Docs](https://learn.microsoft.com/en-us/agent-framework/user-guide/workflows/overview)) with `WorkflowCheckpoint` persistence and Durable Task orchestration (`DurableAIAgent`, [MAF Durable Agents](https://learn.microsoft.com/en-us/agent-framework/user-guide/agents/agent-types/azure-functions-durable-agent)).
  - **Where MAF has NO answer**: Like LangGraph, MAF has **no native git merge-queue**, and its strongest distributed queue/durability runtime relies on **Azure Durable Functions / Durable Task Scheduler**, whereas `csi-spl` runs on GCP + Postgres + self-hosted Linux boxes.

#### 1.4 Adoption in `csi-spl`
- **Best approach**: **LangGraph's `PostgresSaver` + `enqueue` + speculative `Send` pattern**, implemented directly in our existing Postgres/Go/Bash stack (or a lightweight Postgres-backed Land Queue state machine following LangGraph's super-step model) — **not** by running a Python LLM framework as the merger, because merging is 100% deterministic (`spec 157` § 1.3). Pair with **GitHub Merge Queue** or a **speculative batching land-worker** that batches `N=2..4` disjoint R7-passed branches onto a staging ref, runs **one** combined gate (ideally on CI or a dedicated quiet gate worker), and fast-forwards `master` atomically.
- **Effort**: **L** · **Risk**: **Medium–High** (batching can blame a clean commit if a batch fails, requiring automatic bisection fallback; must preserve linear rebased history per `developer-guide.md` § 1.1 and `master-no-force` ruleset).
- **Files / actions that change**:
  - New Postgres migration in `csi-spl-rdb/src/sql/postgres/spool-hub/` (e.g. `fleet_land_queue` table: `id, lane_id, issue_key, branch, sha, touched_paths, state, position, batch_id, claimed_by, lease_until`).
  - Hub API + CLI endpoints in `csi-spl-api/src/go/spool-hub-api/internal/{store,hub}/` (`spool land enqueue|claim|status|drop`).
  - Replace ad-hoc prose land-order + single-lane push retry loop in `csi-spl-orc/src/bash/run/spl-push-master.func.sh`, `csi-spl-orc/src/bash/run/spl-review-go.func.sh`, and `csi-spl-doc/specs/157-dispatch-automation/spec.md` (Rules 1–2).

---

### Problem 2: CPU & Swap Over-Subscription Inflating Local Pre-Push Gates to 1–2.5 Hours

#### 2.1 Measured Evidence & Cost
- **14-day CPU & swap telemetry (`<this-box>`, 16 vCPUs)**:
  - Source command: `python3 -c 'import json,statistics; rows=[json.loads(l[l.find("{\"box\":"):]) for l in open("$SPL_VAR_APP_DIR/box-stats/cron.out") if "{\"box\":" in l][-4032:]; ...'` (`n=4,032` 5-min ticks = `336.0 h`):
    - `load1`: **median 31.46 (1.97× cores)**, **p90 68.11 (4.26×)**, **p95 80.54 (5.03×)**, **max 148.92 (9.31×)**.
    - Time over-subscribed: `load1 >= 16 (1×)` = **3,341 ticks (82.9%, 278.4 h)**; `>= 32 (2×)` = **1,972 ticks (48.9%, 164.3 h)**; `>= 48 (3×)` = **1,007 ticks (25.0%, 83.9 h)**.
    - Sustained `load5`: `>= 32 (2×)` = **48.1%** (`1,939` ticks); `>= 48 (3×)` = **20.5%** (`826` ticks).
    - Swap thrashing: `swap_used_gb` **median 15.1 GB**, **max 33.9 GB** (on 62 GB RAM host).
  - Live snapshot (`nproc; uptime` at `2026-12-10T06:40Z`): `16` cores, `load average: 61.84, 41.25, 29.87` (**3.87×** cores).
- **Direct gate slowdown (local box vs. clean CI runner)**:
  - Source command: `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` vs `$SPOOL_ROOT/c-001/archive/` notes for `c-161` (`2026-12-09T23:43Z`, `2026-12-10T01:48Z`) and `c-763` (`2026-12-09T06:01Z`):
    - `orc` test suite: CI p90 **490 s (8.2 min)** vs `c-161` local **5,196 s (86.6 min)** -> **10.6× slower**.
    - `api` test suite: CI p90 **1,005 s (16.8 min)** vs `c-161` local **2,272 s (37.9 min, INTERRUPTED)** -> **>2.3× slower**.
    - Full gate wall time on `<this-box>`: **2h23m+** (`c-161`, `2026-12-09T23:31Z`).
    - Gate-slot queuing: `c-763` sat at **place 7 of 11** waiting for `env.prepush.gate_slots: 2` (`csi-spl-cnf/csi-spl/all.env.yaml:2406`).
    - Timeout-cap cascades: `SPL-7637` (`245abc27b6`, `faff4f10c4`) had to parallelize `utl-suite.tst.sh` and downgrade trunk-slow timeouts to `WARN-trunk-slow` because loaded boxes exceeded the 300 s per-file cap.
- **Cost**: **5–10× inflation** on every local pre-push gate, chronic 15–34 GB swap thrashing, gate-slot queues up to 11 deep, and direct root-cause amplification of P1 (rebase races) and P4 (120-min rotation kills).

#### 2.2 Root Cause in `csi-spl`
- `do_spl_box_pick` (`csi-spl-orc/src/bash/run/spl-box-pick.func.sh`) gates **new lane spawns** on `load5 / cpus`, yet **already-running** lanes (24–26 live agents on `<this-box>`, plus 16 every-minute crons, plus Go/Nuxt/Playwright/Postgres test workloads, plus occasional CI runners) have **no OS-level CPU/memory cgroup isolation**.
- `gate_slot_acquire` (`csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`, `gate_slots=2`) caps concurrent pre-push gates to 2, but only limits *heavy test suites*, not concurrent `pnpm generate`, `go build`, `nuxt`, `claude`/`agy` Node runtimes, or `spl-review-line-check` / cron bursts — and until `SPL-7635` (`337e30c9b2`, `2026-12-10T02:48Z`), unit tests themselves were even taking real gate slots!
- Heavy local pre-push gates run on the **same overloaded interactive agent boxes** instead of isolated/ephemeral build workers (or GitHub Actions PR/merge-queue checks).

#### 2.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph**:
  - Provides **`max_concurrency`** in `RunnableConfig` ([LangGraph Runtime / Config Docs](https://docs.langchain.com/oss/python/langgraph/graph-api)) to bound concurrent super-step node executions, and LangGraph Server separates **API/control-plane pods** from **background worker pools** (`BG_JOB_MAX_CONCURRENCY`).
  - **Where LangGraph has NO answer**: `max_concurrency` counts *logical graph tasks*, not Linux CPU load average, memory pressure, swap usage, or child subprocess fan-out (`go test -p 16`, Chromium e2e shards). It has **no cgroup/OS resource admission controller**.
- **CrewAI**:
  - Provides `max_rpm` (API pacing) and `async_execution=True` on tasks ([CrewAI Tasks Docs](https://docs.crewai.com/en/concepts/tasks)), plus CrewAI AMP container isolation per execution.
  - **Where CrewAI has NO answer**: Zero local host CPU/RAM/swap awareness, zero subprocess concurrency budgeting, and no compute-tier separation between lightweight LLM agents and heavy compilation/test runners.
- **Microsoft Agent Framework (MAF)**:
  - `ConcurrentBuilder` ([MAF Concurrent Orchestration](https://learn.microsoft.com/en-us/agent-framework/user-guide/workflows/orchestrations/concurrent)) + .NET/Python `asyncio` semaphores bound concurrent executor fan-out; when deployed on **Durable Agents** or container workers, heavy tool executions can be routed to separate worker queues/containers with dedicated CPU/RAM quotas.
  - **Where MAF has NO answer**: The core SDK (`microsoft/agent-framework`) contains **no host load/swap admission controller** or local cgroup scheduler; compute isolation depends entirely on the hosting platform (e.g. Cloud Run Jobs / Kubernetes / dedicated CI workers).

#### 2.4 Adoption in `csi-spl`
- **Best approach**: Adopt **LangGraph/MAF's architectural split between control-plane agents and dedicated execution workers**, paired with **Linux systemd cgroups + workload-class concurrency caps**:
  1. **Move heavy pre-push gates off interactive agent boxes** (short-term: run full-tier `PRE_PUSH_TIER=full` via a dedicated ephemeral Cloud Run Job / GitHub Actions workflow on `wip/*` branch before fast-forwarding `master`; medium-term: GitHub Merge Queue / dedicated gate box).
  2. **Enforce systemd cgroup slices** (`CPUQuota=`, `MemoryHigh=`, `MemoryMax=`) separating `spl-gate.slice` (guaranteed CPU/RAM for the 2 gate slots) from `spl-agents.slice` (interactive CLI agents) and `spl-crons.slice` (sheddable background crons).
  3. **Swap-aware admission in `do_spl_box_pick`**: hold new spawns when `swap_used_kb > threshold` or `load5 / cpus > 1.5` (currently `box-stats` logs `swap_used_kb` at 15–34 GB, yet `spl-box-pick.func.sh` ignores swap completely!).
- **Effort**: **M** (cgroup slices + swap guard in `spl-box-pick` = **S**; offloading full gates to CI/remote runner = **M**) · **Risk**: **Low–Medium** (cgroup `MemoryMax` can OOM-kill a runaway test instead of thrashing the whole box — desirable if handled cleanly; remote gate changes push latency profile).
- **Files / actions that change**:
  - `csi-spl-orc/src/bash/run/spl-box-pick.func.sh` (add swap & load-slope admission check; read `swap_used_kb` from `box_stats`).
  - `csi-spl-cnf/csi-spl/all.env.yaml` (`env.prepush.gate_slots`, `env.box.fleet_load`, new `env.box.cgroup` / `max_swap_gb`).
  - `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh` & `csi-spl-iac/src/bash/run/check-pre-push.func.sh` (run inside `systemd-run --slice=spl-gate.slice` with bounded `GOMAXPROCS` / Playwright worker count, or dispatch to CI workflow `.github/workflows/10_ci-quality.yml` on `wip/*`).
  - `csi-spl-orc/src/bash/features/spool-install/` (install systemd slice units).

---

### Problem 3: Weekly Vendor Quota Exhaustion & 10-Hour Stale-Hold Lapses (Grok & Claude)

#### 3.1 Measured Evidence & Cost
- **14-day quota exhaustion telemetry (`$SPL_VAR_APP_DIR/weekly-limit-alert/cron.log`, `n=3,678` 5-min ticks)**:
  - Source command: `python3 -c 'import re; ...'` parsing `INFO weekly limit on` and `ALERT posted` lines since `2026-11-26`:
    - **Grok `>=99%`**: **829 ticks (69.1 hours = 20.6% of the entire 14-day window)**; `>=90%`: **945 ticks (78.8 h)**.
    - **Claude `>=99%`**: **149 ticks (12.4 hours)**; `>=90%`: **329 ticks (27.4 h)** — hit `99%` on `12-02T13:55Z` and `12-06T06:25Z`, and already back to `91%` on `12-10T06:35Z` (4 days before its `2026-12-14T09:00Z` reset!).
    - **Combined `>=99%` vendor outages**: **81.5 vendor-hours** in 14 days on `<this-box>` alone.
- **Stale-hold lapse bug (`WEEKLY HOLD LAPSED`)**:
  - **5** lapse alerts in 14 days (`2026-12-01T11:35Z`, `12-02T20:25Z`, `12-03T17:55Z`, `12-04T12:40Z`, `12-10T00:10Z`): because `LANE_QUOTA_LAPSE_S=36000` (`10 h`, `csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh:683`) expires a 100% hold if nothing re-reads it for 10 hours (which happens *precisely because* the hold stopped spawning grok lanes!), the box re-opens grok while grok's weekly reset is still days away (`2026-12-12T06:30Z`), admitting DOA lanes (e.g. `g-131`, `2026-12-09T14:07Z`: `You hit your weekly limit`, requiring manual close by `c-001` at `14:09Z`).
- **Active-lane limit stalls**:
  - Source command: scanning `$SPOOL_ROOT/{c-001,c-002,c-003}/{archive,outbox}` for `WATCHDOG` lines (14d) -> **199 `WATCHDOG (093 S2 kind=limit)`** alerts across `grok`, `agy` (`Individual quota reached, Resets in 2h38m`), and `claude`, plus `lane-rotate` SPAWN failures on `'usage limit'` (`c-434`, `2026-12-08T11:52Z`).
- **Cost**: **81.5 vendor-hours** at `>=99%` exhaustion, cross-vendor R7 review starvation (with mistral banned from reviews per `fleet-rules-index.md`, losing grok leaves only agy for claude reviews), **199** stalled-lane limit alerts, and repeated DOA spawns after 10 h hold lapses.

#### 3.2 Root Cause in `csi-spl`
- Fleet lanes run on **consumer subscription weekly buckets** (fixed weekly caps that reset days later) with **reactive post-hoc detection** (scraping pane banners / transcripts / rate-limited usage endpoints) rather than **proactive token/burn-rate pacing** across the week.
- `spl-box-quota.func.sh` relies on passive reads from running lanes; when a 100% hold stops new lanes, readings stop refreshing, triggering the 10 h `LANE_QUOTA_LAPSE_S=36000` expiry even though the recorded `reset_at` timestamp (`2026-12-12T06:30Z`) is still in the future!
- `do_spl_lane_mix` (`csi-spl-orc/src/bash/run/spl-lane-mix.func.sh`) and `do_spl_box_pick` do not smoothly **throttle burn rate** (e.g., day-of-week budget envelope) or automatically fall back across vendors with circuit-breaker state tied to `reset_at`.

#### 3.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph**:
  - **`RetryPolicy` + Conditional Router / Fallback Model**: LangGraph attaches `RetryPolicy(initial_interval, backoff_factor, max_attempts, retry_on=...)` to nodes ([LangGraph Durable Execution](https://docs.langchain.com/oss/python/langgraph/durable-execution)) and pairs with LangChain's `model.with_fallbacks([backup_model])` / conditional graph edges to route around HTTP 429 / quota errors cleanly at the model-call layer.
  - **Where LangGraph has NO answer**: `RetryPolicy` handles *short transient 429s (seconds/minutes)*, **not** multi-day consumer-CLI weekly quota exhaustion or weekly burn-rate budgeting across a 7-day reset window.
- **CrewAI**:
  - **`RPMController` & `max_rpm`**: CrewAI ships an explicit rate-pacing controller (`crewai.utilities.RPMController` in [`src/crewai/utilities/rpm_controller.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/utilities/rpm_controller.py), [CrewAI Rate Limiting / Crew Docs](https://docs.crewai.com/en/concepts/crews)) at both Crew and Agent levels to smooth request rates and prevent hitting bursts.
  - **Where CrewAI has NO answer**: `RPMController` is an **in-memory per-process 60-second sliding counter**; it has no fleet-wide distributed quota ledger, no 7-day budget pacing, no `reset_at` circuit breaker, and no automatic cross-vendor failover when a provider hits a weekly cap.
- **Microsoft Agent Framework (MAF)**:
  - **Middleware + Resilient Clients + OpenTelemetry token metrics**: MAF supports pluggable chat-client middleware (`ChatMiddleware`) and standard .NET Polly / Python retry policies plus OpenTelemetry GenAI token-usage counters ([MAF Observability Docs](https://learn.microsoft.com/en-us/agent-framework/user-guide/observability)), delegating multi-provider quota routing to an AI Gateway (e.g., API Management token-rate-limiting / circuit-breaking policies).
  - **Where MAF has NO answer**: No built-in multi-day weekly subscription quota tracker or CLI banner parser; assumes API-key / gateway-metered LLM endpoints.

#### 3.4 Adoption in `csi-spl`
- **Best approach**: Combine **CrewAI's proactive pacing concept** (stretched from 1-min RPM to a **7-day linear burn-rate budget** using our existing `$SPL_VAR_APP_DIR/token-burn` telemetry) with **LangGraph's circuit-breaker + vendor-fallback routing**:
  1. **Fix the 10 h lapse bug immediately (Quick Win)**: in `spl-box-quota.func.sh`, a `>=99%` hold with a valid future `reset_at` timestamp **never lapses on read-staleness** (`now < reset_at` keeps the circuit open until `reset_at`, eliminating all 5 `WEEKLY HOLD LAPSED` DOA waves).
  2. **Weekly burn-rate pacing (budget envelope)**: if `(weekly_pct_used > expected_pct_for_elapsed_week + 15%)`, `do_spl_lane_mix` automatically scales down that vendor's spawn share (e.g. reserves the last 15% of Claude weekly quota strictly for `ci` / `bug` / `secret` / role-seats and routes non-secret `feature` / `refactor` to `agy` / API-billed Bedrock `ergo` from `SPL-7629`).
  3. **Pay-as-you-go API fallback tier**: for P1/R7 bursts when subscription quotas hit 95%, route overflow to metered API keys (just as `SPL-7629` added Bedrock/Ergo).
- **Effort**: **M** (`reset_at` circuit-breaker fix = **S**; burn-rate pacer + priority reservation in `lane-mix` = **M**) · **Risk**: **Low** (strictly tightens quota protection; guarded by `spl-lane-mix.tst.sh` and `weekly-limit-alert.tst.sh`).
- **Files / actions that change**:
  - `csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh` (honor `now < reset_at` before `LANE_QUOTA_LAPSE_S` expiry; publish circuit-breaker state to hub DB).
  - `csi-spl-orc/src/bash/run/spl-weekly-limit-alert.func.sh` & `csi-spl-orc/src/bash/run/spl-lane-mix.func.sh` (burn-rate pacing + priority-class quota reservation).
  - `csi-spl-cnf/csi-spl/all.env.yaml` (`env.box.quota.*`: reserve bands for `ci`/`bug`/`role`).

---

### Problem 4: Hourly Lane Rotation Killing Long Pre-Push Gates & In-Flight Work (`SPL-7618`)

#### 4.1 Measured Evidence & Cost
- **14-day rotation & kill telemetry (`$SPL_VAR_APP_DIR/lane-rotate/cron.log`, `>=2026-11-26`)**:
  - Source command: `python3 -c 'import re; ...'` parsing `START rotate`, `ROTATE_LANE_GATE_MAX_AGE`, `DEFER gate:`, `ALERT age`, and `SKIP human hold` lines:
    - Total `START rotate` events: **4,733** (~338/day on `<this-box>`).
    - Rotated **at deadline while work was in-flight**: **3,345 (70.7%)** — `2,205` mid-WUI build/test, `794` with unpushed commits, `234` mid-Claude bash snapshot, `100` other in-flight commands, `10` test suites, `2` explicit `do_check_pre_push` commands.
    - Explicit **`gate past ROTATE_LANE_GATE_MAX_AGE`** cuts (`120 min` / `7200 s` hard cap): **30 gate kills in 14 days** (~2.1/day on `<this-box>` alone!).
    - `DEFER gate:` ticks: **333** across **160 unique agents**; `ALERT age` notices: **231**; manual `SKIP human hold` overrides: **7**.
- **Concrete multi-hour losses verified in logs & spool**:
  - `g-806` (`2026-12-07T08:35:18Z`): rotated mid-`do_check_pre_push` at **373 min** (`6.2 h` lost).
  - `a-144` (`2026-12-03T11:42:14Z`): rotated mid-`do_check_pre_push` at **120 min**.
  - `c-161` (`SPL-7604`, `2026-12-09/10`): cut past `ROTATE_LANE_GATE_MAX_AGE` **3 times in 7 hours** (`23:08:15Z`, `03:49:16Z`, `05:59:18Z`), losing a **2h24m+** gate (`pre-push: INTERRUPTED (signal TERM) in part api` after `INTR 2272s csi-spl-api` + `PASS 701s csi-spl-wui`), even though `c-001@<orch-box>` and `c-001@<this-box>` exchanged **4 manual cross-box `do_spl_wd_hold` extension requests** (`23:31Z`, `23:43Z`, `00:15Z`, `01:48Z`, `03:58Z`)!
- **Cost**: **>=60 gate-hours directly annihilated** (`30` cuts × `>=2 h` each) in 14 days on `<this-box>` alone, plus hundreds of disrupted in-flight test/build turns, manual cross-box `wd_hold` firefighting, and re-run load feeding straight back into P1 & P2.

#### 4.2 Root Cause in `csi-spl`
- **Coupled execution lifetimes**: The pre-push gate subprocess is spawned *as a child of the interactive LLM CLI session* (except when detached via `do_spl_push_master`, and even then lanes often run `PRE_PUSH_TIER=full ./run -a do_check_pre_push` inside their shell tool call before pushing).
- `csi-spl-orc/src/bash/run/spl-lane-rotate.func.sh:101,573-575` enforces a wall-clock `ROTATE_LANE_GATE_MAX_AGE=7200` (120 min) kill-switch regardless of whether the gate is actively making forward progress (e.g., passing parts and logging new lines). Rotating the LLM session tears down its tmux pane / process tree, sending `SIGTERM` to the in-flight gate!
- Even when a lane *is* rotated cleanly, its **in-progress gate state** is not durably attached to a workflow checkpoint that the new LLM session can simply re-attach to and poll.

#### 4.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph**:
  - **Super-step durable execution & decoupled long-running tasks**: LangGraph persists state at every super-step boundary in `PostgresSaver` ([LangGraph Durable Execution](https://docs.langchain.com/oss/python/langgraph/durable-execution)). Long-running external side effects are wrapped as `@task` (or background jobs) and resumed cleanly via `thread_id` without killing in-flight work when the LLM context rotates or a worker restarts.
  - **Context window compaction without killing tools**: Because LLM messages are just a state channel (`messages: Annotated[list, add_messages]`), summarizing/trimming conversation history happens *inside a graph node* between super-steps, **never by `SIGTERM`-ing a running tool subprocess**.
  - **Where LangGraph has NO answer**: Does not manage tmux panes or third-party interactive CLI processes (`claude`, `grok`, `agy`) that own their own opaque context windows and subprocess trees.
- **CrewAI**:
  - **Flow `@persist` + `respect_context_window=True`**: CrewAI handles context limits via built-in summarization (`respect_context_window`, [CrewAI Agents Docs](https://docs.crewai.com/en/concepts/agents)) and persists Flow state across steps via `@persist` ([`src/crewai/flow/persistence/sqlite.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/flow/persistence/sqlite.py)).
  - **Where CrewAI has NO answer**: No process-detachment / re-attach primitive for multi-hour external build/test jobs; a long-running Python tool call inside a Task blocks the agent thread and is lost if the process is recycled.
- **Microsoft Agent Framework (MAF)**:
  - **Durable Task Activity decoupling (`WorkflowCheckpoint` + Durable Functions)**: In MAF + Durable Task ([MAF Checkpointing](https://learn.microsoft.com/en-us/agent-framework/user-guide/workflows/checkpoints), [`python/packages/core/agent_framework/_workflows/`](https://github.com/microsoft/agent-framework/tree/main/python/packages/core/agent_framework/_workflows)), an **orchestrator** (lightweight, restartable, replayable) dispatches long-running work as **detached Activity functions**. Restarting or rotating the orchestrator/LLM session *never kills* an in-flight Activity; when the Activity finishes, it posts its result back to the durable history and wakes the workflow.
  - **Where MAF has NO answer**: Core SDK requires an external durable execution host (Durable Task Scheduler / Azure Functions) for detached activities; no tmux/CLI wrapper.

#### 4.4 Adoption in `csi-spl`
- **Best approach**: **MAF's detached-Activity pattern + LangGraph's durable checkpoint re-attach** — implemented directly in `csi-spl-orc` & `csi-spl-iac`:
  1. **Always detach gates (like `do_spl_push_master`)**: make `do_check_pre_push` run in its own `setsid` / systemd transient unit (`--scope` or `setsid -f`) writing status/part verdicts to `$SPOOL_ROOT/<id>/lifetime/gate-run/<run_id>/`, with a short-poll `GATE_CMD=status` (just like `do_spl_push_master` solved the 15-min call cap in `SPL-1578`). Rotating the LLM pane **never signals the detached gate**; the rotated successor session simply polls `GATE_CMD=status` and picks up the verdict!
  2. **Progress-based liveness, not wall-clock kill (`SPL-7618`)**: in `spl-lane-rotate.func.sh`, replace the blind `ROTATE_LANE_GATE_MAX_AGE=7200` cut with a **progress heartbeat check** (only cut if the gate's log mtime / part verdict has made zero progress for `>20 min`, or detach the gate and rotate the pane around it cleanly).
- **Effort**: **M** (progress-based liveness guard = **S**; detached `do_check_pre_push` worker + handoff auto-reattach = **M**) · **Risk**: **Low** (mirrors the already battle-tested `do_spl_push_master` `setsid` pattern).
- **Files / actions that change**:
  - `csi-spl-orc/src/bash/run/spl-lane-rotate.func.sh` (lines 101, 557–575: detach-aware rotation + progress-mtime check instead of hard 7200 s wall-clock kill).
  - `csi-spl-iac/src/bash/run/check-pre-push.func.sh` (add `GATE_CMD=start|status` detached worker mode + per-part checkpoint log).
  - `csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh` (include active `gate-run` status path in `handoff.md` so the successor session polls it without re-running).

---

### Problem 5: Shared OAuth Login Expiry & Cross-Box Renewal Stopping Active Lanes

#### 5.1 Measured Evidence & Cost
- **14-day auth outage & disruption telemetry (`$SPL_VAR_APP_DIR/agent-login-check/cron.log`, `>=2026-11-26`)**:
  - Source command: `python3 -c 'import re; ...'` parsing `login-check@<box>: probe=... stuck_login=... stopped=... restored=... failed=...`:
    - **28 distinct expiry/stuck episodes** in 14 days (~2/day).
    - **994 1-minute ticks** with `probe!=ok` (**16.6 hours** of expired/degraded auth state on `<this-box>`).
    - **94 ticks** with `stuck_login>0`, freezing up to **19 active lanes simultaneously** (`2026-12-04T15:05Z`), **12 simultaneously** (`2026-12-08T11:23Z`), **11 simultaneously** (`2026-12-03T07:26Z`), and **9 simultaneously** (`2026-12-09T11:39Z`).
    - Total disruptive pane kills/restarts on `<this-box>`: **77 panes stopped**, **75 restored**, **46 peer credential sync copies**, **1 failed restore**.
- **Cascading failures verified in spool & rotation logs**:
  - **129 `WATCHDOG (093 S2)`** login-screen alerts and **302 `login-check@`** spool notes in 14 days (`$SPOOL_ROOT/{c-001,c-002,c-003}/`).
  - `dispatch-rotate/cron.out` (`2026-12-08T11:47:08Z`): `20261208T1145Z-failover FAIL SPAWN: the new session in %182 is stopped on a 'auth/login' dialog` — blocking dispatcher failover itself!
  - Cross-box refresh race (`2026-12-09T11:39Z`..`11:44Z`): `<orch-box>` renewed the shared OAuth refresh token at `11:38:14Z`, immediately invalidating `<this-box>`'s cached token (`Failed to authenticate: OAuth session expired and could not be refreshed`); `<this-box>`'s `login-check` saw peer probe `unknown`, refused to pull for 5 minutes while 9 lanes froze, and required cross-box triage by `c-003@<orch-box>`.
- **Cost**: **77 abrupt mid-turn lane stops + 16.6 h of expired auth** in 14 days, lost turn state, blocked role rotations/failovers, and recurring cross-box operator interventions.

#### 5.2 Root Cause in `csi-spl`
- Multiple hosts (`<this-box>`, `<orch-box>`) and 20+ concurrent CLI processes **share one mutable OAuth refresh-token file** (single-use rotating refresh tokens). Whichever host refreshes first invalidates every other host's token until `spl-agent-login-check.func.sh` (a 1-min SSH-pull cron) notices and copies the file.
- Because the Claude CLI holds its OAuth access token in process memory and does not cleanly reload refreshed credentials from disk mid-session, `do_spl_agent_login_check` (`csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh`) must **kill (`SIGTERM`/`SIGKILL`) and restore** every stuck pane one by one.

#### 5.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph**:
  - **Stateless API-key / provider-token auth + `interrupt()` pause**: LangGraph nodes invoke stateless HTTP/SDK LLM clients whose credentials can be rotated per-request via a token provider without killing the graph process; if auth fails hard, `RetryPolicy` backs off or `interrupt()` suspends the thread durably in `PostgresSaver` until auth recovers ([LangGraph Interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts)).
  - **Where LangGraph has NO answer**: Zero support for managing interactive CLI OAuth `/login` screens or syncing rotating OAuth refresh tokens across SSH-linked Linux boxes.
- **CrewAI**:
  - Uses standard stateless LLM SDKs (LiteLLM / provider API keys via env vars) — no interactive OAuth session state inside agent processes.
  - **Where CrewAI has NO answer**: No token-broker, no multi-box credential sync, and no pause-on-auth-expiry + auto-resume mechanism for interactive CLI harnesses.
- **Microsoft Agent Framework (MAF)**:
  - **Managed Identity / `TokenCredential` + `RequestPort` pause**: MAF integrates natively with `DefaultAzureCredential` / pluggable `TokenCredential` providers that refresh short-lived tokens centrally per HTTP call without restarting agents, and pauses workflows cleanly via `RequestPort` when human re-authentication or intervention is needed ([MAF Human-in-the-Loop](https://learn.microsoft.com/en-us/agent-framework/user-guide/workflows/human-in-the-loop)).
  - **Where MAF has NO answer**: Like LangGraph and CrewAI, MAF assumes **API/service-principal token auth**, not consumer interactive CLI OAuth files shared across boxes.

#### 5.4 Adoption in `csi-spl`
- **Best approach**: **None of the 3 frameworks fixes shared interactive CLI OAuth** — the structural fix is **architectural** (matching how all 3 frameworks work in production):
  1. **Eliminate shared rotating refresh tokens (High-impact fix)**: move autonomous headless lanes to **stateless API keys / cloud-hosted endpoints** (e.g., Anthropic API / Vertex AI / AWS Bedrock as pioneered in `SPL-7629` for Ergo) OR **one distinct OAuth account per box** so box A never revokes box B's refresh token.
  2. **Proactive push-on-renew + pause-not-kill (Short-term bridge while CLI OAuth stays)**: replace the reactive 1-min SSH-pull in `spl-agent-login-check.func.sh` with a **single designated token refresher** that renews proactively at `T-30 min` before `expiresAt` and pushes atomically to all peers *before* any active session hits expiry; pair with MAF's `RequestPort` / LangGraph's `interrupt` concept so `lane-rotate` and `spawn-place` pause gracefully while `probe!=ok` rather than crashing `dispatch-rotate` failovers.
- **Effort**: **M–L** (proactive `T-30m` refresher push = **S–M**; migrating headless lanes to stateless API/Bedrock/Vertex auth = **M–L**, requires owner billing decision) · **Risk**: **Medium** (billing model shift from fixed subscription to token-metered API requires budget caps).
- **Files / actions that change**:
  - `csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh` & `csi-spl-orc/src/bash/run/spl-agent-login2-sync.func.sh` (proactive pre-expiry refresh + atomic fan-out push; fix peer-probe `unknown` deadlock).
  - `csi-spl-orc/src/bash/run/spl-dispatch-rotate.func.sh` (check `probe=ok` before failover spawn so failover never spawns into a dead auth dialog).
  - `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-*.sh` (optional stateless API-key / cloud-endpoint provider env injection).

---

### Problem 6: Ephemeral Box-Local Landing State Rebuilt from Truncated Messages, Dropping Lanes

#### 6.1 Measured Evidence & Cost
- **Un-replicated box-local state**:
  - Source command: `ls -la "$SPOOL_ROOT/dispatch/land-order.txt"` on `<this-box>` -> `No such file or directory`.
  - Confirmed in GC `2026-12-10T06:01:34Z`: `land queue backlog - c-763 #7, c-134 #10, c-156 #11, c-889 #15, c-379, c-252 all idle on a land slot from c-001@<orch-box> (land-order.txt absent on <this-box>)`. Notice `c-379` and `c-252` carry **no slot number** because they dropped out of or were missing from the hand-maintained order!
- **High role-rotation churn amplifying state loss**:
  - Source command: scanning `$SPL_VAR_APP_DIR/{orch-rotate,dispatch-rotate}/cron.out` (`>=2026-11-26`):
    - `orch-rotate`: **400** rotation starts, **47** error/fail lines (including `FAIL ACK: no ack within 900s`).
    - `dispatch-rotate`: **1,746** rotation starts, **105** error/fail lines.
- **Hard-coded truncation in handoff & poke paths (verified in source code)**:
  - Source command: `grep -n "cut -c\|head -c\|\[0:120\]\|:0:160\|SPOOL_NOTIFY_BODY_MAX" csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh csi-spl-orc/src/bash/features/spawn-agents/lib/{spool-notify.inc.sh,spool-asks.inc.sh}`:
    - `spl-rotate-lib.func.sh:1124`: captured pane screen truncated to **60 lines × 200 chars**.
    - `spl-rotate-lib.func.sh:1132`: outbox history truncated to **40 msgs × 160 chars**.
    - `spl-rotate-lib.func.sh:1135`: inbox history truncated to **20 msgs × 120 chars**.
    - `spl-rotate-lib.func.sh:1386`: taken plan truncated to **160 chars**.
    - `spl-rotate-lib.func.sh:1434`: open ask summary truncated to **120 chars**.
    - `spool-asks.inc.sh:82`: ask file summary truncated to **200 chars**.
    - `spool-notify.inc.sh:627-636`: tmux poke preview truncated to **`<=600 chars`**.
- **Measured truncation & dropped-work incidents in 14d spool archives**:
  - **4** explicit truncation incidents documented by role seats (`2026-12-07T03:23Z` daily box check missed items 3–6 because only the first 200 chars were read; `2026-12-06T22:27Z` ask files truncated brief paths; `2026-11-29T17:07Z` R7 review line truncated at `%2Fopt%`; `2026-11-27T15:28Z` owner question truncated by poke).
  - **38 `ASKS FALLBACK`** alerts in 14d (peaking at **10 asks unacked for 60+ min** on `2026-12-08T06:37:26Z` during orchestrator churn).
- **Cost**: Tail lanes silently dropped from landing queues until GC discovers them hours later, repeated orchestrator re-discovery burn across 400+ rotations, partial/missed replies when agents act on truncated poke/handoff previews, and degraded multi-box failover (`<this-box>` cannot take over the land queue if `<orch-box>` goes down because `land-order.txt` does not exist on `<this-box>`).

#### 6.2 Root Cause in `csi-spl`
- Orchestration working state (`land-order.txt`, active holds, pending R7-to-GO transitions) lives in **unstructured box-local text files and LLM prompt memory**, serialized across hourly/3-hourly rotations via **lossy, truncated Markdown summaries** (`handoff.md`).
- Even though the spool hub already runs PostgreSQL (`csi-spl-rdb`) with `fleet_asks` and `lane_map`, the landing queue and orchestrator state machine were never promoted to a typed hub DB table.

#### 6.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph** (**Clear Winner here**):
  - **Typed Durable State Schema (`StateGraph` + `PostgresSaver`)**: Every piece of orchestration state (e.g., `land_queue: list[LandEntry]`, `active_holds: dict[str, Hold]`) is a **first-class typed field** stored losslessly as JSONB/binary checkpoints in PostgreSQL ([LangGraph Persistence Docs](https://docs.langchain.com/oss/python/langgraph/persistence), [`libs/checkpoint-postgres`](https://github.com/langchain-ai/langgraph/tree/main/libs/checkpoint-postgres)).
  - **Zero prose handoffs**: A rotated or newly promoted worker on *any* box loads the exact typed checkpoint from Postgres by `thread_id` — **nothing is ever reconstructed by grepping truncated chat logs or 120-char inbox snippets**.
  - **Observability**: Time-travel checkpoint history (`get_state_history`) records every state mutation with parent checkpoint id, making dropped entries impossible to hide.
- **CrewAI**:
  - **Pydantic `Flow[State]` + `@persist`**: CrewAI Flows enforce a strict Pydantic state model ([CrewAI Flows Docs](https://docs.crewai.com/en/concepts/flows)) persisted automatically across steps via `FlowPersistence` ([`src/crewai/flow/persistence/sqlite.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/flow/persistence/sqlite.py)), eliminating prose truncation on a single machine.
  - **Where CrewAI falls short**: Default `SQLiteFlowPersistence` is **single-host local disk** (reproducing our exact `<orch-box>`-only `land-order.txt` failover gap unless a custom Postgres `FlowPersistence` backend is written from scratch).
- **Microsoft Agent Framework (MAF)**:
  - **Typed `WorkflowCheckpoint` + `CheckpointStorage`**: MAF serializes full typed workflow state and pending messages at super-step boundaries ([MAF Checkpoints Docs](https://learn.microsoft.com/en-us/agent-framework/user-guide/workflows/checkpoints), [`python/packages/core/agent_framework/_workflows/`](https://github.com/microsoft/agent-framework/tree/main/python/packages/core/agent_framework/_workflows)), with pluggable storage backends (`FileCheckpointStorage` locally, or durable DB/Azure backends in production) and OpenTelemetry spans on every state transition.
  - **Where MAF falls short**: Out-of-the-box core storage is in-memory or local file; shared multi-box PostgreSQL storage requires implementing a custom `CheckpointStorage` adapter or adopting Azure Durable Task.

#### 6.4 Adoption in `csi-spl`
- **Best approach**: **LangGraph's Postgres-backed typed checkpoint model** — promote `land-order.txt` (and orchestrator operational state) into a **PostgreSQL table in `csi-spl-rdb`** exposed via hub API + `spool land` CLI, and make `spl_rotate_handoff` query the DB table verbatim (zero character truncation on structured state!).
  - Additionally, enforce a strict invariant in `spl-rotate-lib.func.sh`: structured state tables (land queue, active holds, pending R7s) are **never truncated**, and `spool-notify.inc.sh` adds an explicit `[TRUNCATED — run spool recv]` marker whenever `body` exceeds `SPOOL_NOTIFY_BODY_MAX` so no agent ever mistakes a 200/600-char poke snippet for the full message.
- **Effort**: **S–M** (Postgres `fleet_land_queue` table + hub CRUD + CLI + handoff renderer) · **Risk**: **Low** (additive DB table + read-back parity test; immediately makes `<orch-box>` -> `<this-box>` failover lossless).
- **Files / actions that change**:
  - `csi-spl-rdb/src/sql/postgres/spool-hub/` (new migration: `fleet_land_queue` + `fleet_orch_state` JSONB checkpoint table, modelled on `PostgresSaver` checkpoint rows).
  - `csi-spl-api/src/go/spool-hub-api/internal/{store,hub}/` (transactional enqueue/reorder/claim/complete endpoints with `SELECT ... FOR UPDATE`).
  - `csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh` (render full structured land queue from hub DB in `spl_rotate_handoff` without `cut -c1-120/160`).
  - `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-notify.inc.sh` (explicit truncation marker when cut).

---

### Problem 7: False `done-claim` Alert Storms from Unlocked Flat-File `registry.tsv` Races (`SPL-7639`)

#### 7.1 Measured Evidence & Cost
- **14-day alert volume & burst telemetry (`$SPL_VAR_APP_DIR/done-claim-check/cron.log`, `>=2026-11-26`)**:
  - Source command: `python3 -c 'import re; ...'` parsing `(\d+) alerted to` lines:
    - **183** cron runs fired alerts totaling **284 alerts** (~20.3 alerts/day; **307** `done-claim check:` messages recorded across role-seat spool archives).
    - **17 multi-alert bursts (`>=3` alerts in a single 5-min tick)** — including **10 alerts** at `2026-12-07T17:35:01Z`, **6 alerts** at `12-06T19:35Z` / `12-07T16:50Z` / `12-07T17:25Z`, and **16 false alerts in 1 tick** at `2026-12-10T02:45:02Z` (`SPL-7639`).
- **Root cause verified in `SPL-7639` (`ae755675b0`, `827ede3c5e`)**:
  - At `2026-12-10T02:40:20Z` and `02:40:37Z`, `agent-id-retire.sh` truncated and rewrote `$SPOOL_ROOT/registry.tsv` **in-place** under `registry.tsv.lock`.
  - `spl-done-claim-check.func.sh` read `registry.tsv` **without acquiring `flock -s`**, observed a 0-byte file, judged all 16 live lanes "retired", and blasted 16 false done-claim alerts to `c-003@<orch-box>` — even though `c-845`, `c-763`, `c-156`, `c-161`, `c-252`, `c-295`, `c-323`, and `a-358` were legitimately waiting with R7-reviewed heads on `origin/review/*` and `origin/wip/*`!
- **Systemic latent exposure still unpatched on `origin/master` (`46a2da80f5`)**:
  - Source command:
    - `git grep -l "registry\.tsv" csi-spl-orc/src/bash/ | grep -v '/tests/' | wc -l` -> **`60`** non-test bash scripts reference `registry.tsv`.
    - `git grep -l "registry\.tsv\.lock" csi-spl-orc/src/bash/ | grep -v '/tests/' | wc -l` -> **`2`** scripts (`agent-id-retire.sh`, `role-seat-switch.sh`) use `registry.tsv.lock` (`3` once `SPL-7639` lands).
    - **58 out of 60 scripts (96.7%)** still read or write `registry.tsv` unlocked against an in-place truncating writer!
- **Cost**: **284 alerts in 14 days** polluting dispatcher (`c-003`) context windows (accelerating rotation churn per `spec 157` § 1.3), plus a dedicated bug lane (`c-379`) + cross-vendor R7 reviewer (`a-391`) spent fixing a single reader while 57 other unlocked readers remain exposed.

#### 7.2 Root Cause in `csi-spl`
- **Two classic distributed-systems bugs combined**:
  1. **Non-atomic flat-file mutation**: `agent-id-retire.sh` and `role-seat-switch.sh` rewrite `registry.tsv` in-place (`> "$REG"`, which truncates to 0 bytes before writing) instead of atomic `mktemp` + `mv -f` (or a transactional DB table), exposing every unlocked reader to torn/empty reads.
  2. **Missing typed lane lifecycle states**: `done-claim-check` only distinguishes `live` vs `retired` and `on master` vs `not on master`, lacking first-class states (`in_review`, `review_passed_awaiting_land`, `landed`, `retired`) that prevent legitimate queued review/wip heads from firing alerts.

#### 7.3 How the Three Frameworks Handle This Class of Problem
- **LangGraph** (**Clear Winner here**):
  - **ACID transactional state + explicit finite-state nodes**: `PostgresSaver` ([`libs/checkpoint-postgres`](https://github.com/langchain-ai/langgraph/tree/main/libs/checkpoint-postgres)) stores every workflow/agent status transition inside PostgreSQL ACID transactions (MVCC snapshot isolation — readers *never* see a truncated half-written table). Explicit graph states (`coding` -> `review_pending` -> `land_queued` -> `landed` -> `retired`) make "pending review head misclassified as false done claim" structurally impossible.
- **CrewAI**:
  - **SQLite WAL + Pydantic state enum**: `SQLiteFlowPersistence` ([`src/crewai/flow/persistence/sqlite.py`](https://github.com/crewAIInc/crewAI/blob/main/src/crewai/flow/persistence/sqlite.py)) uses SQLite ACID writes (no torn reads) and typed Pydantic status enums, though limited to single-box local SQLite.
- **Microsoft Agent Framework (MAF)**:
  - **Typed workflow state + OpenTelemetry state-transition events**: MAF's `WorkflowCheckpoint` ([`python/packages/core/agent_framework/_workflows/`](https://github.com/microsoft/agent-framework/tree/main/python/packages/core/agent_framework/_workflows)) uses immutable versioned checkpoints (append-only / atomic swap, never in-place truncate) and emits structured OpenTelemetry events (`activity` / `workflow.status`) rather than scraping flat files to infer whether an agent is done.

#### 7.4 Adoption in `csi-spl`
- **Best approach**: **LangGraph's MVCC/transactional state + atomic-replace discipline**:
  1. **Immediate 1-day atomic-write fix (eliminates torn reads across ALL 60 scripts at once)**: change every writer of `registry.tsv` (`agent-id-retire.sh`, `role-seat-switch.sh`, `spawn-core.inc.sh`) to **atomic write-temp-and-rename** (`tmp=$(mktemp "$R/.registry.tsv.XXXXXX") && ... && mv -f "$tmp" "$R/registry.tsv"`) inside `registry.tsv.lock`. POSIX `rename(2)` guarantees every reader sees either the complete old inode or the complete new inode — zero 0-byte windows even for unlocked readers!
  2. **Promote lane lifecycle to hub Postgres (`lane_map` state enum)**: extend `lane_map` with an explicit typed `phase` enum (`coding | in_review | land_queued | pushing | landed | retired`) updated atomically by `do_spl_review_go`, `do_spl_push_master`, and `agent-id-retire.sh`, so `done-claim-check` checks structured DB state instead of heuristically guessing from `registry.tsv` + git branch names.
- **Effort**: **S** (atomic `mktemp + mv` across all `registry.tsv` writers + red-control race test = **S**; `lane_map.phase` enum = **S–M**) · **Risk**: **Low** (zero schema risk for atomic `mv`; immediately closes the race across all 58 remaining unlocked readers).
- **Files / actions that change**:
  - `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-id-retire.sh` & `role-seat-switch.sh` (replace `> "$R/registry.tsv"` with `mktemp` + `chmod` + `mv -f`).
  - `csi-spl-orc/src/bash/run/spl-done-claim-check.func.sh` (skip `land_queued` / `in_review` lanes whose head matches the recorded review/wip sha).
  - `csi-spl-rdb/src/sql/postgres/spool-hub/` & `csi-spl-api/src/go/spool-hub-api/internal/store/` (add `phase` enum column to `lane_map`).

---

## Cross-Framework Capability Matrix (Honest Assessment)

Legend: **Strong** = native production primitive directly fits · **Partial** = pattern fits but needs custom adapter/external host · **None** = framework does not solve this layer.

| # | Problem Class | LangGraph | CrewAI | Microsoft Agent Framework (MAF) | Where ALL 3 Have No Native Answer |
|---|---|---|---|---|---|
| **1** | Serial land queue & rebase cascade | **Partial** (`PostgresSaver` + `enqueue` + `Send` fan-out) | **Partial** (Flows `@router` + SQLite, single-node only) | **Partial** (`ConcurrentBuilder` + Durable Task orchestrations) | Native **git trunk merge-queue**, rebase conflict handling, patch-id equivalence |
| **2** | Host CPU / swap over-subscription | **Partial** (`max_concurrency` logical cap + worker split) | **None** (no host resource awareness) | **Partial** (executor concurrency + cloud worker offloading) | Linux **CPU load/swap admission**, cgroup slices, subprocess fan-out limits |
| **3** | Weekly vendor quota exhaustion & stale holds | **Partial** (`RetryPolicy` + model fallbacks for short 429s) | **Partial** (`RPMController` 1-min pacing, local memory only) | **Partial** (middleware + OTel token metrics; delegates to API Gateway) | Multi-day **consumer-CLI weekly quota** budgets, `reset_at` circuit breakers |
| **4** | Hourly rotation killing long gates (`SPL-7618`) | **Strong** (super-step checkpoints; compact context without killing tools) | **Partial** (`@persist` + `respect_context_window`, blocking tasks) | **Strong** (detached Durable Activities + `WorkflowCheckpoint`) | Tmux pane / third-party interactive CLI process tree lifecycle |
| **5** | Shared OAuth login expiry stopping lanes | **Partial** (`interrupt()` pause + stateless API auth) | **None** (assumes stateless API keys) | **Partial** (`RequestPort` pause + Managed Identity / `TokenCredential`) | Sharing/syncing rotating **interactive CLI OAuth refresh tokens** across boxes |
| **6** | Truncated handoffs & ephemeral `land-order.txt` | **Strong** (`PostgresSaver` typed state, zero prose handoffs) | **Partial** (Pydantic `Flow[State]`, but local SQLite only) | **Strong** (typed `WorkflowCheckpoint`, needs DB `CheckpointStorage`) | Spool tmux poke line-length limits (`spool-notify.inc.sh`) |
| **7** | Unlocked flat-file `registry.tsv` races (`SPL-7639`) | **Strong** (Postgres ACID MVCC + typed finite-state enum) | **Partial** (local SQLite WAL + Pydantic enum) | **Strong** (versioned immutable checkpoints + OTel state events) | Legacy Bash flat-file `> file` writers across 60 shell scripts |

---

## Recommended Implementation Order for `csi-spl`

Rather than importing a heavy Python/.NET framework wholesale into our Bash/Go/Postgres fleet (which would add a new runtime, violate `spec 157`'s *"deterministic scripts, minimal intelligence"* principle, and still leave the OS/Git/OAuth gaps unsolved), we should **steal the winning primitives** from LangGraph, MAF, and CrewAI and implement them natively in our existing PostgreSQL + Go (`csi-spl-api`) + `./run` (`csi-spl-orc`/`csi-spl-iac`) stack in four waves:

1. **Wave 1 — Stop the Bleeding (Effort: S, 1–2 days)**:
   - **P7**: Atomic `mktemp + mv` on all `registry.tsv` writers (closes the race for all 58 unlocked readers immediately).
   - **P3**: Fix `spl-box-quota.func.sh` so `now < reset_at` never lapses a 100% hold after 10 h (eliminates `WEEKLY HOLD LAPSED` DOA waves).
   - **P4**: Replace `ROTATE_LANE_GATE_MAX_AGE=7200` wall-clock kill in `spl-lane-rotate.func.sh` with a 20-min log-progress liveness check (`SPL-7618`).
   - **P2**: Add swap-used ceiling (`swap_used_gb`) to `do_spl_box_pick` and enforce systemd cgroup slices for `gate-slot` vs interactive agents.
2. **Wave 2 — Durable Structured State (Effort: S–M, 3–5 days, LangGraph `PostgresSaver` pattern)**:
   - **P6 + P7**: Create `fleet_land_queue` and `lane_map.phase` in PostgreSQL (`csi-spl-rdb`), expose via `spool land` CLI, render full un-truncated state in `spl_rotate_handoff`, and mark truncated pokes explicitly.
3. **Wave 3 — Decouple Gates from Sessions & Offload Compute (Effort: M, 1 week, MAF Detached-Activity pattern)**:
   - **P4 + P2**: Make `do_check_pre_push` a detached worker (`GATE_CMD=start|status`) surviving pane rotation, and offload `PRE_PUSH_TIER=full` to dedicated CI / remote runner execution so interactive boxes drop below `1×` load and gates return to ~8–17 min.
4. **Wave 4 — Speculative Batched Landing + Auth/Quota Modernization (Effort: M–L, 1–2 weeks)**:
   - **P1**: Build a Postgres-backed speculative batching land-worker (or GitHub Merge Queue) that tests `N=2..4` disjoint R7-passed branches together and fast-forwards `master` linearly.
   - **P3 + P5**: Add weekly burn-rate pacing + priority-class quota reservation in `do_spl_lane_mix`; move headless lanes off shared rotating OAuth files onto stateless API/cloud-provider credentials (or dedicated per-box accounts with proactive `T-30m` refresher push).

---

## Appendix: Exact Verification Commands Cited

All numbers above were verified directly on `2026-12-10` on tree `46a2da80f5` via:

1. **CI gate 100-run report & clean runner p90s**:
   `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`
2. **14-day CPU load & swap distribution (`box-stats`)**:
   `python3 -c 'import json,statistics,os; p=os.environ["SPL_VAR_APP_DIR"]+"/box-stats/cron.out"; rows=[json.loads(l[l.find("{\"box\":"):]) for l in open(p,errors="replace") if "{\"box\":" in l][-4032:]; l1=[r["load1"] for r in rows]; sw=[r.get("swap_used_kb",0)/1048576 for r in rows]; print(len(l1), statistics.median(l1), sorted(l1)[int(.9*len(l1))], max(l1), sum(x>=48 for x in l1), statistics.median(sw), max(sw))'`
3. **Live CPU load snapshot**:
   `nproc; uptime`
4. **14-day lane-rotate deadline & `ROTATE_LANE_GATE_MAX_AGE` cuts**:
   `grep -c "ROTATE_LANE_GATE_MAX_AGE" <(awk '$1 >= "2026-11-26"' "$SPL_VAR_APP_DIR/lane-rotate/cron.log")` and `grep -c "START rotate" <(awk '$1 >= "2026-11-26"' "$SPL_VAR_APP_DIR/lane-rotate/cron.log")`
5. **14-day login-check expiry episodes & disrupted panes**:
   `python3 -c 'import re; ...'` over `$SPL_VAR_APP_DIR/agent-login-check/cron.log` (`ts >= "2026-11-26"`)
6. **14-day weekly quota exhaustion & `WEEKLY HOLD LAPSED` counts**:
   `python3 -c 'import re; ...'` over `$SPL_VAR_APP_DIR/weekly-limit-alert/cron.log` (`ts >= "2026-11-26"`)
7. **14-day `done-claim` alert counts & bursts**:
   `python3 -c 'import re; ...'` over `$SPL_VAR_APP_DIR/done-claim-check/cron.log` (`ts >= "2026-11-26"`)
8. **Unlocked `registry.tsv` reader exposure**:
   `git grep -l "registry\.tsv" csi-spl-orc/src/bash/ | grep -v '/tests/' | wc -l` (`60`) vs `git grep -l "registry\.tsv\.lock" csi-spl-orc/src/bash/ | grep -v '/tests/' | wc -l` (`2`)
9. **Handoff & poke truncation lines**:
   `grep -n "cut -c\|head -c\|\[0:120\]\|:0:160\|SPOOL_NOTIFY_BODY_MAX" csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh csi-spl-orc/src/bash/features/spawn-agents/lib/spool-notify.inc.sh csi-spl-orc/src/bash/features/spawn-agents/lib/spool-asks.inc.sh`
10. **Role-seat archive 14-day incident & GC scans**:
    `python3 -c 'import glob,json,os,time,re; ...'` over `$SPOOL_ROOT/{c-001,c-002,c-003}/{archive,outbox,inbox}/*.json` (excluding `spawn-request v1`, `mtime >= now - 14*86400`)
