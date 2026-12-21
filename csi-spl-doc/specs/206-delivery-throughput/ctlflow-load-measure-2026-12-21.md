# Fleet control-flow CPU and fork cost, measured 2026-12-21 (SPL-8785)

Issue SPL-8785 (PRIO-01, discussion `db3b180a-1584-4145-973a-a7c416fc9900`): measure what the fleet control flow costs in CPU-seconds and fork/exec count per calling script after the `agent-top.sh --status-line` cache cut (`churn-cut-2026-12-18.md`) and the 2026-12-20 `23:53Z` winch probe-loop cleanup, to answer whether to port control-flow paths to Go or Rust.

This report keeps the initial `11.5 min` (`690.2 s`, `n = 1`) measurement alongside the full `1 h` (`3,600.02 s`, `n = 1`) follow-up measurement on `deb`.

**Bottom line (full 1 h measurement, confirmed across both windows):**

- **#1 path to port into Go `spool`:** `do_spl_watchdog` (`3,066.57` CPU-s = `59.2%` of control-flow CPU, `952,288` forks = `63.4%` of control-flow forks in `3,600.02 s`, i.e. `0.85` avg CPUs and `264.5 forks/s`; in the earlier `690.2 s` window: `795.08` CPU-s = `51.8%` CPU, `245,114` forks = `54.0%` forks).
- **Port to Go/Rust:** Go (no Rust) — the repo already ships the Go `spool` binary (`csi-spl-api/src/go/spool-hub-api`) and the bottleneck is process-fork churn (`417.1 forks/s` over 1 h, `657.4 forks/s` over 11.5 min from bash/jq/subshells), not Go GC or compute. Porting `do_spl_watchdog` alone targets `59.2%` of control-flow CPU and `63.4%` of control-flow forks as an **upper bound** (a Go watchdog still consumes CPU for polling/state checks, though without the bash/jq/ps/tmux fork churn) without adding a second compiled toolchain.

## 1. Scope, windows, and method

- **Box:** main build host (`deb`, 32 CPUs). Other fleet boxes were unreachable from `a-716` (`ssh`: `Could not resolve hostname`), so both measurements cover `deb` only.
- **How short forks are counted:** A `/proc` poller misses short-lived processes. We used a `nice -n 19` read-only Python listener on two kernel netlink feeds:
  1. `NETLINK_CONNECTOR` (`PROC_EVENT_FORK`, `PROC_EVENT_EXEC`) to capture every fork and exec and maintain the parent-to-child ancestry tree in memory.
  2. `NETLINK_GENERIC` `TASKSTATS` (registered on CPUs `0-31`) to record exact kernel `ac_utime + ac_stime` (microseconds) on every task exit, combined with `/proc` boundary snapshots at `t=0` and `t=end` for tasks alive across the window boundaries.
- **What share a `/proc` poll misses (1 h window):** `/proc/stat` `processes` delta was `7,242,523` forks (`2,011.8 forks/s`). A `1 s` `/proc` PID scan run in parallel saw `172,359` new PIDs (`2.38%` of total forks), missing **`97.62%`** (`7,070,164` short-lived forks).

### Measured windows

| Window | Tree (`sha`) | Start UTC | End UTC | Duration | `n` | `load5` start -> end | Conditions & what ran |
|---|---|---|---|---|---|---|---|
| **11.5 min** (initial, stopped by `load5 >= 16.0` guard) | `e688977a` | `2026-12-21T00:22:31Z` | `2026-12-21T00:34:01Z` | `690.2 s` | `1` | `10.33` -> `16.34` (`load1` `9.01` -> `21.29`) | Unusual burst: 4 seats started in 12 min; concurrent `run-all-tests.sh` / `do_check_pre_push` / `spl-spawn-queue.tst.sh` / `spl-review-go.tst.sh`. |
| **1 h** (full approved hour, continuous) | `c6df14fd` | `2026-12-21T00:49:09Z` | `2026-12-21T01:49:09Z` | `3,600.02 s` | `1` | `13.26` -> `5.32` (`load1` `13.35` -> `3.61`) | **Lower gate & seat rate than normal:** around `00:55Z`, 4 workers (`c-717`, `c-718`, `c-719`, `c-720`) paused their own pre-push gates so lander `c-625` ran alone, and the orchestrator cordoned `deb` until the hour ended. Only 2 seats started on `deb` (`g-722` at `00:49:27Z`, `g-723` at `00:55:48Z`). Gate slot holders serialized: `c-625` land gate until `01:02:45Z`, `c-597` land gate `01:03:58Z`–`01:21:55Z`, `c-717` worker gate from `01:22Z` (plus `c-705`, `c-713`, `a-651`, `g-723` gate/test snapshots). Because fewer gates and seats ran, the `gates_tests` share of box totals is likely lower than a normal hour, and the `control_flow` share of box totals is correspondingly higher. |

- **Completeness check (`/proc/stat` `processes`):**
  - `11.5 min`: `/proc/stat` `processes` delta = `978,746` forks (`1,418 forks/s`); `NETLINK_CONNECTOR` captured `978,713` `PROC_EVENT_FORK` events (`99.997%` coverage, `33` missed).
  - `1 h`: `/proc/stat` `processes` delta = `7,242,523` forks (`2,011.8 forks/s`); `NETLINK_CONNECTOR` captured `6,849,026` process-fork events (`c_pid == c_tgid`, `94.57%` coverage, `0` `ENOBUFS`); the remaining `5.43%` (`393,497` `copy_process()` events) were probably thread creations (`clone(CLONE_THREAD)`, `c_pid != c_tgid`) filtered out by `c_pid == c_tgid` (plus any kernel threads); the sampler has no thread counter.
- **Leaked `winch` probe loops (listed apart):**
  - **11.5 min (`00:22:31Z`–`00:34:01Z`):** `1` orphaned `bash /tmp/winch.<id>/probe.sh` (box owner user, pid `3799023`, started ~`00:06Z`, script dir gone) ran through the entire `11.5 min` window (`a-716` had reported `1` before/after and `0` inside; `test-agent-winch.sh` itself also ran `11` times inside `gates_tests` for `71.60` CPU-s and `9,218` forks without leaking).
  - **1 h (`00:49:09Z`–`01:49:09Z`):** `2` orphaned `bash /tmp/winch.<id>/probe.sh` loops at window start (`3799023` from ~`00:06Z`, `259219` from ~`00:44Z`) and `6` at window end (joined by `1231425` ~`00:49:30Z`, `2586925` ~`00:59Z`, `407073` ~`01:18Z`, `1245932` ~`01:23Z`; all `6` ended by `c-001` at ~`01:51Z`). Our sampler's `count_winch_probes()` check read `0` because it matched `test-agent-winch.sh` instead of `/tmp/winch.<id>/probe.sh`. Because these orphaned `probe.sh` processes were reparented to PID 1 and did not match `test-agent-winch.sh`, their forks and CPU (~`0.2%` CPU each by `ps`) were credited to `gates_tests` or `other`, depending on the parent seen at fork; not to `do_spl_watchdog`.
- **Raw sampler output (kept until review closes):** `~/.gemini/antigravity-cli/brain/d53908db-405e-4dbf-85d4-b2a4e8565fbd/scratch/measure_1h.json`

## 2. Breakdown by process ancestry (`deb`)

Every process is credited to one group by walking its ancestor chain with precedence `gates_tests` > `agents` > `control_flow` > `other` (so an agent running `do_spl_push_master` or `run-all-tests.sh` is credited to `gates_tests`, and an agent CLI below `spawn-*.sh` is credited to `agents`):

### Full 1 h window (`3,600.02 s`, `n = 1`, `00:49:09Z`–`01:49:09Z`; note reduced gate/seat conditions above)

| Group | CPU-s | Avg CPUs | Share of box CPU | Forks | Forks/s | Share of netlink forks | Execs |
|---|---|---|---|---|---|---|---|
| `control_flow` | `5,182.09` | `1.44` | `18.8%` | `1,501,478` | `417.1` | `21.9%` | `750,569` |
| `gates_tests` | `15,738.92` | `4.37` | `57.0%` | `4,747,761` | `1,318.8` | `69.3%` | `2,794,591` |
| `agents` | `2,837.12` | `0.79` | `10.3%` | `221,483` | `61.5` | `3.2%` | `148,682` |
| `other` (kernel/system) | `2,591.45` | `0.72` | `9.4%` | `378,304` | `105.1` | `5.5%` | `404,111` |
| **Sum (measured groups)** | `26,349.58` | `7.32` | `95.4%` | `6,849,026` | `1,902.5` | `100.0%` | `4,097,953` |
| **`/proc/stat` box total** | `27,611.67` | `7.67` | `100.0%` | `7,242,523` | `2,011.8` | — | — |

*(The 1 h listener filtered to `TASKSTATS_TYPE_AGGR_PID` only and subtracted `t=0` per-TID `/proc/<pid>/task/<tid>/stat` CPU-s, eliminating the multi-threaded `other` overlap seen in the 11.5 min run.)*

### Initial 11.5 min window (`690.2 s`, `n = 1`, `00:22:31Z`–`00:34:01Z`)

| Group | CPU-s | Avg CPUs | Forks | Forks/s | Share of forks | Execs |
|---|---|---|---|---|---|---|
| `control_flow` | `1,533.6` | `2.22` | `453,743` | `657.4` | `46.4%` | `224,208` |
| `gates_tests` | `5,086.5` | `7.37` | `437,467` | `633.8` | `44.7%` | `233,786` |
| `agents` | `619.7` | `0.90` | `15,322` | `22.2` | `1.6%` | `6,815` |
| `other` (kernel/system) | `4,169.1`* | — | `72,181` | `104.6` | `7.4%` | `65,232` |

*\*`/proc/stat` box-wide CPU delta over the `690.2 s` window was `5,633.08` user + `2,123.65` sys = `7,756.73` CPU-s (`11.24` busy CPUs avg). In this `690.2 s` run, `other` appears larger than the remaining `516.9` CPU-s because it includes `3,918.46` CPU-s of pre-window / thread-group overlap from exiting multi-threaded worker tasks whose `TASKSTATS` total was not subtracted from a `t=0` per-PID snapshot; `control_flow`, `gates_tests`, and `agents` are single-threaded shell/CLI trees and sum to `7,239.8` CPU-s.*

## 3. Top fleet control-flow callers (`deb`)

### By CPU-seconds (1 h vs 11.5 min)

| Rank (1 h) | Caller | 1 h CPU-s (`3,600.02 s`) | 1 h Share | 1 h Forks | 1 h Execs | 11.5 min CPU-s (`690.2 s`) | 11.5 min Share | Notes |
|---|---|---|---|---|---|---|---|---|
| 1 | `do_spl_watchdog` | `3,066.57` | `59.2%` | `952,288` | `479,651` | `795.08` | `51.8%` | 3 persistent daemons by design (spec 102 section 10.4.1) |
| 2 | `spool-bin` (`spool`) | `564.73` | `10.9%` | `8,847` | `9,019` | — | — | Go `spool` binary invocations outside `agents`/`gates_tests` |
| 3 | `cron-no-stack:spawn-remote.sh` | `283.62` | `5.5%` | `160,410` | `79,087` | `165.91` | `10.8%` | 1/min cron tick (reduced spawns during cordon) |
| 4 | `do_spl_dispatch_lease` | `209.63` | `4.0%` | `54,340` | `38,973` | `79.41` | `5.2%` | called inside loops |
| 5 | `do_spl_agent_login_check` | `147.22` | `2.8%` | `46,602` | `23,317` | `38.97` | `2.5%` | `agent-login-check-cron.sh` (`12,277` forks in 11.5 min) |

*(In the `690.2 s` window, `box-disk-sweep.sh` was #3 at `131.70` CPU-s / `8.6%` / `35,990` forks from `1` scheduled run, and `spool-send.sh` was #5 at `75.34` CPU-s / `4.9%` / `19,069` forks.)*

### By forks (1 h vs 11.5 min)

| Rank (1 h) | Caller | 1 h Forks (`3,600.02 s`) | 1 h Forks/s | 1 h Share | 1 h CPU-s | 11.5 min Forks (`690.2 s`) | 11.5 min Forks/s | 11.5 min Share |
|---|---|---|---|---|---|---|---|---|
| 1 | `do_spl_watchdog` | `952,288` | `264.5` | `63.4%` | `3,066.57` | `245,114` | `355.1` | `54.0%` |
| 2 | `cron-no-stack:spawn-remote.sh` | `160,410` | `44.6` | `10.7%` | `283.62` | `59,684` | `86.5` | `13.2%` |
| 3 | `do_spl_dispatch_lease` | `54,340` | `15.1` | `3.6%` | `209.63` | `18,975` | `27.5` | `4.2%` |
| 4 | `do_spl_agent_login_check` | `46,602` | `12.9` | `3.1%` | `147.22` | `12,277` | `17.8` | `2.7%` |
| 5 | `spool-send.sh` | `44,591` | `12.4` | `3.0%` | `96.34` | `19,069` | `27.6` | `4.2%` |

Next notable control-flow callers in the 1 h window:
- `do_spl_spawn_place`: `70.50` CPU-s, `33,921` forks (`9.4/s`).
- `cron-no-stack:lane-rebase-tick.sh`: `106.32` CPU-s, `26,092` forks (`7.2/s`) (11.5 min: `30.26` CPU-s, `9,677` forks).
- `do_spl_spawn_enqueue`: `51.57` CPU-s, `23,283` forks (`6.5/s`).
- `do_spl_lane_map`: `60.82` CPU-s, `17,468` forks (`4.9/s`).
- `do_spl_review_go`: `22.29` CPU-s, `12,234` forks (`3.4/s`).
- `tmux-close-window.sh`: `24.28` CPU-s, `10,861` forks (`3.0/s`) (11.5 min: `30.61` CPU-s, `5,212` forks).
- `spool-notify.sh`: `17.71` CPU-s, `9,612` forks (`2.7/s`) (11.5 min: `26.41` CPU-s, `15,072` forks).
- `do_spl_asks_tick`: `53.75` CPU-s, `6,772` forks (`1.9/s`).
- `do_spl_push_orphan_check`: `46.82` CPU-s, `7,500` forks (`2.1/s`).
- `agent-top.sh --status-line`: remained out of the top 15 after `churn-cut-2026-12-18.md`.

## 4. What remains and #1 port target

1. **`do_spl_watchdog` (`59.2%` of control-flow CPU, `63.4%` of control-flow forks over 1 h):** Three persistent bash watchdog daemons (by design, spec 102 section 10.4.1) accounted for `952,288` forks / `479,651` execs / `3,066.57` CPU-s in `3,600.02 s` (`264.5 forks/s`, `0.85` avg CPUs; `355.1 forks/s` and `1.15` CPUs in the `690.2 s` window). Porting the watchdog loop into one Go `spool watchdog` subcommand (still 3 processes, keeping the peer checks of spec 102 section 10.4.1) targets up to `~265`–`355 forks/s` and up to `~0.85`–`1.15` CPUs on `deb` as an **upper bound** (a Go watchdog still consumes CPU, without the bash/jq/ps/tmux fork churn).
2. **`cron-no-stack:spawn-remote.sh` (`5.5%` CPU, `10.7%` forks over 1 h; `10.8%` CPU, `13.2%` forks in 11.5 min):** `160,410` forks in 1 h (`44.6 forks/s` even under cordon; `86.5 forks/s` in the 11.5 min window). Second-best Go port candidate (`spool` queue/placer).
3. **`gates_tests` (`15,738.92` CPU-s / `57.0%` of box CPU, `4,747,761` forks / `69.3%` of netlink forks over 1 h):** Even with workers pausing their own gates during most of the hour, serialized gate/test runs remain the largest overall consumer on `deb`.
