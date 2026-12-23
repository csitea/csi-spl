# Panel b (mistral) — our top 7 orchestration & availability problems vs LangGraph, CrewAI, Microsoft Agent Framework

**Lane**: m-348@<box-a> (evaluator b of the two-seat panel; evaluator a works apart, not contacted) · **Issue**: SPL-7644 (shared) · **Epic**: SPL-2398 · **Spec**: 157-dispatch-automation · **Topic**: 6c21bb90-d699-4714-a9b8-ef2ca53a01b2 (context only; no post made there) · **Date**: 2026-12-10 · **Tree**: `origin/master` @ 46a2da80f5 at read time, worktree branch `wip/m-348-spl7644-b`

Box tags are banned literals in this tree, so `<box-a>` = the primary work box and `<box-b>` = the satellite box (same convention as `rca-blocker-issues-from-agent.md` in this folder). Spool archive paths below are under `/var/spool-hub/`; message ids are the 8-hex prefixes of the archive file names / `msg_id` fields.

**Method**: evidence only. Every number carries the command that produced it. Framework claims cite the vendor's own docs (links inline). Nothing here was run against a live system; this is a study, no code changed.

## Summary table

| # | problem | cost measured (source command) | best approach of the three | effort |
|---|---------|-------------------------------|---------------------------|--------|
| 1 | Serial land queue: one land slot, ~18 lanes queued behind it | `grep -cE '^[0-9]+ *\|' /var/spool-hub/dispatch/land-order.txt` -> 18 rows at 2026-12-10T06:4xZ; GC note 2026-12-10T06:31:26Z: 7 silent lanes wait on the c-001@<box-a> land slot | LangGraph Platform run queue + run priority; MAF Durable Task Scheduler queue | M |
| 2 | Gates run 1-2 h+ under CPU over-subscription; placement held | load5 65.53/16 cpus = 409% on <box-b>, 250% on <box-a>, `pick=hold` (spool msg 2026-11-26T14:47:59Z); full gate 2h23m (msg 2026-12-09T23:31:50Z); CI p90 hub Postgres gate 993 s of 1800 s, hub go test 1005 s of 2100 s (`cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`) | LangGraph N_JOBS_PER_WORKER concurrency cap + linear worker scaling; MAF executors on several machines | M |
| 3 | Hourly rotation kills long gates (SPL-7618) | "rotation killed c-049's land gate" (msg 2026-12-09T20:36:06Z); gate 2h23m "past the 2 h rotation cut" (msg 2026-12-09T23:31:50Z); `grep -n 'killed by rotation' /var/spool-hub/dispatch/land-order.txt` -> row 11 "gate5+6 api part killed by rotation teardown" | All three: durable execution + checkpoints (LangGraph, CrewAI @persist, MAF DurableTask) — resume instead of re-run | M-L |
| 4 | Weekly vendor quota stops lanes (claude, agy, grok) | agy quota out until 12-13 (msg 2026-12-09T20:52:11Z); a-598 limit "Resets in 157h21m20s" (watchdog msg 2026-11-28T18:33:56Z); 16 claude limit marks reset 11-30T09:00Z (msg 2026-11-28T14:30:58Z) | None answers quota itself; all answer retry/backoff + model swap (LangGraph provider-agnostic nodes, CrewAI max_rpm+jitter, MAF model-agnostic) | S-M |
| 5 | Login expiry stops lanes until a human runs /login | watchdog S2 "Login expired · Please run /login" on c-187, c-927, c-065 (msgs 2026-11-26T12:46:39Z..12:47:14Z); "a human runs /login in that pane"; blocker escalates at latest 900 s | No framework answer (all take API keys client-side); closest is MAF durable "persist agent sessions" | S |
| 6 | False done-claim alerts from a registry race (SPL-7639) | cron 02:40:01Z run "turned all 16 pending results into alerts at once" (c-379 result msg 2026-12-10T03:32:37Z) | Exactly-once durable state transitions: LangGraph checkpoints, CrewAI @persist state history, MAF per-step checkpointing | S |
| 7 | Land order rebuilt from truncated messages, lanes dropped | "Twice tonight the order was rebuilt from a truncated message and lost lanes" (msg 2026-12-10T04:04:24Z); fixed ad hoc by one file `land-order.txt` | Durable single source of truth instead of message replay: LangGraph checkpointer (Postgres), MAF checkpoint storage, CrewAI persisted Flow state | M |

Fleet scale for context: `awk -F'\t' 'NR>2{s+=$4} END{print s/3600}' /var/spool-hub/cost/agent-hours-2026-12-09.tsv` -> 397.8 agent-hours over 116 lanes on 2026-12-09; the 14 daily files 2026-11-26..2026-12-09 range 218.4..460.1 agent-h/day (same awk over `agent-hours-2026-11-2[6-9].tsv agent-hours-2026-11-30.tsv agent-hours-2026-12-0*.tsv`). A large share of those hours is waiting, not working — the GC notes below show lanes "silent ... waiting" on slots, peers and gates.

Ranking rationale: #1 and #2 dominate landing delay (every lane pays them, every day); #3 turns a slow gate into a wasted one (re-run cost); #4 stalls individual lanes for days but fewer lanes; #5 stops a lane outright but is human-fixable in minutes; #6 and #7 are coordination noise/lost work, cheap per event but repeated (twice in one night for #7).

---

## 1. Serial land queue — one land slot, ~18 lanes behind it

**Evidence**
- `grep -cE '^[0-9]+ *\|' /var/spool-hub/dispatch/land-order.txt` -> 18 numbered rows at 2026-12-10T06:4xZ (file header: "updated: 2026-12-10T06:4xZ by c-001@<box-a> ... master 00f8f325b5").
- GC note 2026-12-10T06:31:26Z (archive `20261210T063126Z--c-001--...`): "7 silent lanes c-055/c-116/c-125/c-151/c-161/c-911/c-273 wait on c-001@<box-a> land slot per land-order.txt".
- Rows carry states like "waiting, not gating (needs full gate: rdb 0365)" and "READY ... rebase" — lanes that are done wait for the slot, not for work (`sed -n '12,26p' /var/spool-hub/dispatch/land-order.txt`).
- Earlier GC notes show the same shape all fortnight, e.g. 2026-11-26T19:31:22Z: "10 silent lanes all waiting on a named peer: ... on R7 PASS + c-002@<box-a> GO".

**How the three handle this class (queues, priorities, concurrency limits)**
- **LangGraph**: the Platform runs a real queue — FIFO by default, with per-thread **run priority** so a burst of background runs does not make an interactive run wait ([Prioritize runs](https://docs.langchain.com/langsmith/run-priority)); queue workers scale run throughput linearly, each worker executing `N_JOBS_PER_WORKER` concurrent runs, default 10 ([Scalability & resilience](https://docs.langchain.com/langgraph-platform/scalability-and-resilience)).
- **CrewAI**: no queue concept — a Crew/Flow `kickoff` runs in-process; concurrency is the caller's (`kickoff_async`), there is no scheduler or priority ([Flows](https://docs.crewai.com/en/concepts/flows)). No answer for a serialized land slot.
- **MAF**: the Durable Task Scheduler is a durable queue: orchestrations are queued tasks, executors distributed across machines, state checkpointed ([Durable Task for AI agents](https://learn.microsoft.com/en-us/azure/durable-task/sdks/durable-task-for-ai-agents); [Durable Task Extension for MAF](https://learn.microsoft.com/en-us/azure/durable-task/sdks/durable-agents-microsoft-agent-framework)).

**Adopting here**: move the land order out of a hand-edited file into a hub DB table (rdb migration) with a single writer (the dispatch lease holder) and priority classes — docs-only lanes may land in parallel with code lanes, code lanes keep one slot per box. Files/actions: `csi-spl-rdb` migration, `dispatch/land-order.txt` becomes a rendered view, `do_spl_push_master` slot logic, `do_spl_dispatch_lease`. **Effort M, risk low-medium** (the lease single-writer already exists; the risk is the migration and the writer change).

## 2. Gates run 1-2 h+ under CPU over-subscription; placement held

**Evidence**
- Spool msg 2026-11-26T14:47:59Z (c-001@<box-b>): "do_spl_box_pick says <box-b> load5 38.46 / 16 cpus = 240%; <box-a> 250%; both full, pick=hold"; same msg: run queue 33-57, idle 0-1%, CPU-bound.
- Spool msg 2026-11-26T11:02:42Z (c-002): "all WAIT on load: <box-a> 233%, <box-b> 404%"; msg 2026-11-26T11:33:16Z: "<box-b> load5 65.53 / 16 cpus = 409%, <box-a> 185%, pick=hold".
- Spool msg 2026-12-09T23:31:50Z (c-003): "<box-b> GC 23:30Z reads c-161@<box-b>'s FULL pre-push gate as running 2h23m (pid 994899), past the 2 h rotation cut".
- `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` (run 2026-12-10 ~06:50Z) -> last 100 runs of `10_ci-quality.yml` on master 2026-12-08T05:47:59Z..2026-12-10T06:46:34Z: 85 success / 8 failure / 5 cancelled / 2 running; p90 wall per job: hub Postgres gate 993 s of 1800 s timeout (55%, n=64), hub go test 1005 s of 2100 s (47%, n=64), orc feature tests 490 s of 900 s (54%, n=83). Red jobs concentrated in `orc: hermetic action tests 3/4` (3 red) and `wui: browser e2e` shards.

**How the three handle this class (concurrency limits, resource-aware scheduling)**
- **LangGraph**: explicit concurrency cap per worker (`N_JOBS_PER_WORKER`) and linear scaling by adding workers ([Scalability & resilience](https://docs.langchain.com/langgraph-platform/scalability-and-resilience)); node-level throttling for provider rate limits.
- **CrewAI**: `max_rpm` per LLM plus retry with jitter/backoff on 429s — provider-side limits, not CPU-aware scheduling; no box-load concept.
- **MAF**: executors run across different machines, so CPU load spreads over hosts ([Durable Workflows in MAF](https://devblogs.microsoft.com/dotnet/durable-workflows-in-microsoft-agent-framework/)); concurrent orchestration = fan-out/fan-in with superstep barriers ([Concurrent orchestration](https://learn.microsoft.com/en-us/agent-framework/workflows/orchestrations/concurrent)).

**Adopting here**: the box-pick already reads load (`do_spl_box_pick`); what is missing is a **concurrency cap on gates per box** (e.g. at most 2 full-tier gates per box, cheap tier unlimited) and per-part gate result caching keyed by tree hash. Files/actions: `do_spl_box_pick`, `do_check_pre_push` tiers in `csi-spl-iac/src/bash/run/check-pre-push*.func.sh`, cnf `env.box.*`. **Effort M, risk medium** (a wrong cache key re-runs or, worse, skips a needed part — needs a counting test per the measure-first rule).

## 3. Hourly rotation kills long gates (SPL-7618)

**Evidence**
- Spool msg 2026-12-09T20:36:06Z (c-003): "Filed SPL-7618 (rotation killed c-049's land gate; P2 bug). Until it is fixed: please hold the lane rotation of every lane that holds a land slot while its gate runs"; msg 2026-12-09T20:36:43Z (c-001): hold exists and is ON — `do_spl_wd_hold` writes `<spool>/<id>/.human-hold`, `spl_lane_rotate_consider` SKIPs a held seat (SPL-2431), set MIN=180 for the two slot holders.
- Spool msg 2026-12-09T23:31:50Z: gate running 2h23m "past the 2 h rotation cut (SPL-7618)".
- `grep -n 'killed by rotation' /var/spool-hub/dispatch/land-order.txt` -> row 11 (c-161@<box-b>, SPL-7604): "full gate7 running (setsid), ETA ~08:15Z; gate5+6 api part killed by rotation teardown".

**How the three handle this class (durable execution, resume after restart)**
- **LangGraph**: durable execution — every checkpoint is written before execution continues, so a run survives a crash/deploy and resumes from the checkpoint ([Durable execution / Persistence](https://docs.langchain.com/oss/python/langgraph/durable-execution); [Persistence](https://docs.langchain.com/oss/python/langgraph/persistence); checkpoint semantics in [langgraph.checkpoint](https://reference.langchain.com/python/langgraph/checkpoints)); time-travel can replay/fork from any checkpoint ([Use time-travel](https://docs.langchain.com/oss/python/langgraph/use-time-travel)).
- **CrewAI**: `@persist` on a Flow saves state to a DB and resumes after a crash or human delay via `kickoff(inputs={"id": ...})` / `restore_from_state_id` ([Mastering Flow state](https://docs.crewai.com/en/guides/flows/mastering-flow-state)).
- **MAF**: the DurableTask extension "automatically checkpoints each step in the graph and recovers from failures without changes to the workflow definition" ([Durable Task Extension for MAF](https://learn.microsoft.com/en-us/azure/durable-task/sdks/durable-agents-microsoft-agent-framework)); checkpoint storage e.g. Cosmos/Postgres ([Workflows — Checkpoints](https://learn.microsoft.com/en-us/agent-framework/workflows/checkpoints)).

**Adopting here**: make the pre-push gate **resumable**: cache each part's verdict keyed by (part, tree hash, tier), so a rotation teardown re-runs only the parts with no cached verdict — the 2h23m full gate becomes a minutes-long tail. Keep the manual hold as the belt. Files/actions: `check-pre-push.func.sh` / `check-pre-push-lint.func.sh` (part verdict cache), `spl-lane-rotate*` (skip slot holders automatically instead of by hand), watchdog hold. **Effort M-L, risk medium** (cache invalidation is the whole game; guard with a counting test).

## 4. Weekly vendor quota stops lanes (claude, agy, grok)

**Evidence**
- Spool msg 2026-12-09T20:52:11Z (c-003): "<box-a>'s agy quota has been out until 12-13 (a-045 stalled there)" — a placed reviewer seat hit the wall and had to be re-placed.
- Watchdog msg 2026-11-28T18:33:56Z: "a-598 is on its usage limit until 2026-12-05T07:55:13Z: pane: Individual quota reached, Resets in 157h21m20s ... The watchdog waits, wakes it once 120s past the reset".
- Spool msg 2026-11-28T14:30:58Z (c-001@<box-b>): "moved the 16 future claude limit marks (wd/c-*.limit, reset 11-30T09:00Z: c-001 c-002 c-003 c-068 ... c-971) aside" after the owner order "the weekly limit restriction is off".
- Queue notes repeatedly show asks "WAIT on load"/held on quota, e.g. msg 2026-11-27T20:33:12Z: "a-766 hit 'quota reached'".

**How the three handle this class (external rate limits, retries, model swap)**
- **LangGraph**: nodes are provider-agnostic (swap the model per node); node throttling for provider RPM limits; retries are the app's. Quota itself is provider-side — no framework owns it.
- **CrewAI**: `max_retries` per task, `max_rpm` per LLM, retry with randomized jitter against thundering-herd 429s. Again: quota is the provider's, the framework answers backoff, not the limit.
- **MAF**: model-agnostic agents; durable retries via checkpointing. Same: no quota answer.

**Say plainly**: no framework has an answer to a vendor's weekly quota — that is a billing property of the harness login, not of orchestration. What they do answer is graceful degradation: retry with backoff, swap the model, queue with ETA. **Adopting here**: the placer already reads `spl_box_quota_known` (msg 2026-11-28T14:32:27Z: "at 14:32Z on <box-b> that reads 'claude:93' (under 99), so <box-b>'s next master rotation gives claude again by itself"); automate the re-placement on quota (waiver seats already exist) and show the hold ETA in the queue row. Files/actions: `spl-spawn-place.func.sh`, `spl_box_quota_known`, watchdog limit marks (`wd/c-*.limit`). **Effort S-M, risk low**.

## 5. Login expiry stops lanes until a human runs /login

**Evidence**
- Watchdog S2 msgs 2026-11-26T12:46:39Z..12:47:14Z (c-001@<box-b>): "c-187 cannot act, a login or access screen: Login expired · Please run /login" (also c-927, c-065); "A restart does not fix a login: a human runs /login in that pane"; "No human needed unless a blocker follows (at the latest in 900s)".
- Spool msg 2026-11-26T18:53:43Z: "SPAWN QUEUE: ask c21f20c9 not placed ... stopped on a 'auth/login' dialog".

**How the three handle this class**: **none**. LangGraph, CrewAI and MAF all take an API key / OAuth token client-side; session renewal is a harness concern. The closest any of them gets is MAF's durable extension, which can "persist agent sessions" so a restarted process reattaches ([Durable Extension](https://learn.microsoft.com/en-us/agent-framework/hosting/durable-extension)) — that is session persistence, not credential refresh.

**Adopting here**: nothing to import from the frameworks; the answer is token refresh + the existing `login-check`, and a clear owner escalation when the box login itself is expired (today: a human types /login in the pane). Files/actions: `login-check`, watchdog S2 path. **Effort S, risk low**. Owner time is the real cost: each expiry is a 900 s blocker escalation.

## 6. False done-claim alerts from a registry race (SPL-7639)

**Evidence**
- c-379@<box-b> result msg 2026-12-10T03:32:37Z: "cron.log shows the 02:40:01Z run turned **all 16** pending results into alerts at once (c-845, c-763, c-156, c-161 and 12 more; c-134's went to `review`). Before that, the same results were `pending` on every run" — a registry lock race in the done-claim cron.
- The fix lane (c-379@<box-b>, SPL-7639, GO at 92b29a3e9c) was in the land order at 2026-12-10T03:58Z (`grep -n 'SPL-7639' /var/spool-hub/dispatch/land-order.txt`).

**How the three handle this class (exactly-once state transitions)**
- **LangGraph**: a checkpoint is a durable, monotonically-versioned snapshot of graph state ([langgraph.checkpoint](https://reference.langchain.com/python/langgraph/checkpoints)) — a step either committed its checkpoint or it did not; re-running a step is idempotent by construction.
- **CrewAI**: `@persist` writes state under a `state.id` / `flow_uuid` history; resuming extends the same history instead of forking a duplicate ([Mastering Flow state](https://docs.crewai.com/en/guides/flows/mastering-flow-state)).
- **MAF**: the Durable Task Scheduler keeps the orchestration history and checkpoints each step; a replayed step resumes from its checkpoint, not from scratch ([Durable Task for AI agents](https://learn.microsoft.com/en-us/azure/durable-task/sdks/durable-task-for-ai-agents)).

**Adopting here**: make the done-claim cron transactional — one registry lock per lane, alert written only inside the lock, idempotent on re-run (the SPL-7639 fix does exactly this). Files/actions: `spl-done-claim-check.func.sh`, `registry.tsv` locking, the cron entry. **Effort S, risk low**.

## 7. Land order rebuilt from truncated messages, lanes dropped

**Evidence**
- Spool msg 2026-12-10T04:04:24Z (c-003): "Twice tonight the order was rebuilt from a truncated message and lost lanes. Keep it as ONE file instead (e.g. /var/spool-hub/dispatch/land-order.txt, one line per lane ...), edit it in place, and send me only the changes; then a rotation or a handover reads the file, not an outbox line."
- The file now exists with that header (`head -6 /var/spool-hub/dispatch/land-order.txt`): "Fleet land order, ONE file (c-003 b73788f7, 2026-12-10). Edited in place by the orch holder ... Rotations/handovers read THIS file, never an outbox line."

**How the three handle this class (single durable source of truth instead of replaying messages)**
- **LangGraph**: state lives in the checkpointer (Postgres/Redis/etc.), not in a message log; readers query checkpoints, and time-travel replays from them ([Persistence](https://docs.langchain.com/oss/python/langgraph/persistence); [Use time-travel](https://docs.langchain.com/oss/python/langgraph/use-time-travel)).
- **CrewAI**: Flow state is persisted to a database and reloaded by id — never rebuilt from chat logs ([Mastering Flow state](https://docs.crewai.com/en/guides/flows/mastering-flow-state)).
- **MAF**: checkpoint storage (Cosmos, Postgres, ...) is the workflow's source of truth; the orchestration history is in the Durable Task Scheduler ([Workflows — Checkpoints](https://learn.microsoft.com/en-us/agent-framework/workflows/checkpoints)).

**Adopting here**: the one-file fix is the right shape but a file is still a last-writer-wins artifact; the durable version is a hub DB table (rdb migration) with one writer (the lease holder) and versioned rows, `land-order.txt` rendered from it for humans. Files/actions: `csi-spl-rdb` migration, `do_spl_dispatch_lease`, the land-order writer/reader. **Effort M, risk medium** (migration + writer change; the file fallback stays).

---

## What none of the three would fix for us

- Vendor weekly quota (#4) and login expiry (#5) are harness/billing properties; all three frameworks assume a working credential and answer only retry/backoff around it.
- The land-slot *policy* (who may land when, which classes may parallel) is our domain rule; LangGraph's queue gives the mechanism (priority, concurrency caps), not the policy.
- Observability is where all three are strong and we are weakest: LangSmith tracing ([LangGraph observability](https://docs.langchain.com/oss/python/langgraph/observability)), CrewAI built-in tracing/AMP ([CrewAI tracing](https://docs.crewai.com/en/observability/tracing)), MAF OpenTelemetry `WithTelemetry` ([Workflows — Observability](https://learn.microsoft.com/en-us/agent-framework/workflows/observability)). Our equivalent is the GC notes and `do_report_ci_gate`, assembled by hand each time — adopting any tracing spine would pay for itself on problems #2, #3 and #6 alone.
- Hierarchy/supervisor patterns (LangGraph supervisor/swarm — [langgraph-supervisor](https://reference.langchain.com/python/langgraph-supervisor), [langgraph-swarm](https://reference.langchain.com/python/langgraph-swarm); CrewAI hierarchical process with a manager agent — [Hierarchical Process](https://docs.crewai.com/en/learn/hierarchical-process); MAF orchestrations sequential/concurrent/handoff/group-chat/magentic — [Orchestrations](https://learn.microsoft.com/en-us/agent-framework/workflows/orchestrations/)) map to our role seats and panels, but our dispatch is already deterministic shell + lease, which spec 157 argues is the right call ("the less intelligence, the better"); the frameworks' supervisor patterns would add LLM judgment where we deliberately have none.
- Human-in-the-loop: LangGraph `interrupt()`/`Command(resume=...)` ([Interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts)), CrewAI `human_input=True` ([HITL](https://docs.crewai.com/en/learn/human-in-the-loop)), MAF approval-required tools emitting `RequestInfoEvent` ([HITL](https://learn.microsoft.com/en-us/agent-framework/workflows/human-in-the-loop)) — we already have poll forms as our HITL; the frameworks' versions are the same pattern with durable pause, which matters only for multi-hour waits (our owner polls), i.e. a nice-to-have, not a top-7 fix.

## Source commands (all run 2026-12-10 ~06:50Z on <box-a> unless noted)

- `grep -cE '^[0-9]+ *\|' /var/spool-hub/dispatch/land-order.txt` -> 18
- `head -6 /var/spool-hub/dispatch/land-order.txt`; `grep -n 'killed by rotation' /var/spool-hub/dispatch/land-order.txt` -> row 11
- `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` -> 85/8/5/2 of last 100 runs; p90 table as quoted in #2
- `awk -F'\t' 'NR>2{s+=$4} END{print s/3600}' /var/spool-hub/cost/agent-hours-2026-12-09.tsv` -> 397.8 (116 lanes); same over the 14 files 2026-11-26..12-09 -> 218.4..460.1 h/day
- Spool archive reads (read-only): `grep -rl '<pattern>' /var/spool-hub/*/archive` then reading the JSON `body` of the named files — msgs 2026-11-26T11:02:42Z, 2026-11-26T11:33:16Z, 2026-11-26T14:47:59Z (load), 2026-11-26T12:46:39Z..12:47:14Z (login), 2026-11-26T18:53:43Z (login spawn), 2026-11-27T20:33:12Z (quota), 2026-11-28T14:30:58Z + 14:32:27Z + 18:33:56Z (quota/limit marks), 2026-12-09T20:36:06Z + 20:36:43Z + 20:52:11Z + 23:31:50Z (SPL-7618, agy quota, 2h23m gate), 2026-12-10T03:32:37Z (SPL-7639 16 alerts), 2026-12-10T04:04:24Z (truncated land order), 2026-12-10T06:31:26Z (GC: 7 lanes on the land slot)
- Specs read: `csi-spl-doc/specs/157-dispatch-automation/spec.md`, `166-orchestrator-daily-rhythm/spec.md`, `068-peer-seats/spec.md`, `016-spool-testability/spec.md` + `ci-gate-reliability-2026-09-21.md`, `027-spool-performance/spec.md`, `csi-spl-doc/doc/md/fleet-rules-index.md`
- Framework docs (vendor sites, linked inline above): docs.langchain.com (LangGraph durable execution, persistence, interrupts, time-travel, scalability, run priority, observability; reference.langchain.com langgraph.checkpoint / -supervisor / -swarm), docs.crewai.com (Flows state, HITL, hierarchical process, tracing), learn.microsoft.com + devblogs.microsoft.com (MAF durable extension, checkpoints, HITL, observability, concurrent orchestration, Durable Task)
