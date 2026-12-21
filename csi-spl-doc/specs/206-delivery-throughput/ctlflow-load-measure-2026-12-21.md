# Fleet control-flow CPU and fork cost, measured 2026-12-21 (SPL-8785)

Issue SPL-8785 (PRIO-01, discussion `db3b180a-1584-4145-973a-a7c416fc9900`): measure what the fleet control flow costs in CPU-seconds and fork/exec count per calling script after the `agent-top.sh --status-line` cache cut (`churn-cut-2026-12-18.md`) and the 2026-12-20 `23:53Z` winch probe-loop cleanup, to answer whether to port control-flow paths to Go or Rust.

**Bottom line:**

- **#1 path to port into Go `spool`:** `do_spl_watchdog` (`795.08` CPU-s = `51.8%` of control-flow CPU, `245,114` forks = `54.0%` of control-flow forks in `690.2 s`, i.e. `1.15 CPUs` and `355 forks/s`).
- **Port to Go/Rust:** Go (no Rust) — the repo already ships the Go `spool` binary (`csi-spl-api/src/go/spool-hub-api`) and the bottleneck is process-fork churn (`657 forks/s` from bash/jq/subshells), not Go GC or compute; porting `do_spl_watchdog` alone cuts control-flow CPU (`51.8%`) and forks (`54.0%`) in half without adding a second compiled toolchain.

## 1. Scope, window, and method

- **Box:** main build host (32 CPUs). Other fleet boxes were unreachable from `a-716` (`ssh`: `Could not resolve hostname`), so this measurement covers the main build host only.
- **Tree (`sha`):** `e688977aa64f3b7aaa4f42100c08f9bf750ccee2` (main checkout running `cron` / `tmux` / `watchdog`).
- **Window:** `2026-12-21T00:22:31Z` to `2026-12-21T00:34:01Z` (`n = 1` window of `690.2 s`, `11.5 min`), stopped cleanly by the `load5 >= 16.0` guard (`load` start `9.01, 10.33, 10.69`; `load` end `21.29, 16.34, 13.25`).
- **How short forks are counted:** A `/proc` poller misses short-lived processes. We used a `nice -n 19` read-only Python listener on two kernel netlink feeds:
  1. `NETLINK_CONNECTOR` (`PROC_EVENT_FORK`, `PROC_EVENT_EXEC`) to capture every fork and exec and maintain the full parent-to-child ancestry tree in memory.
  2. `NETLINK_GENERIC` `TASKSTATS` (registered on CPUs `0-31`) to record exact kernel `ac_utime + ac_stime` (microseconds) on every task exit, combined with `/proc/<pid>/stat` snapshots at `t=0` and `t=end` for processes alive across the window boundaries.
- **Completeness check (`/proc/stat` `processes`):** `/proc/stat` `processes` delta = `978,746` forks (`1,418 forks/s`); `NETLINK_CONNECTOR` captured `978,713` `PROC_EVENT_FORK` events (`99.997%` coverage, `33` missed).
- **Leaked `test-agent-winch.sh` probe loops:** `0` at window start (`00:22:31Z`), `0` at window end (`00:34:01Z`). (`1` was present before the run at `00:20Z` and `1` after at `00:34:05Z`; during the window `test-agent-winch.sh` ran `11` times inside `gates_tests` for `71.60` CPU-s and `9,218` forks without leaking.)

## 2. Breakdown by process ancestry (`deb`, `690.2 s`, `n = 1`)

Every process is credited to one group by walking its ancestor chain with precedence `gates_tests` > `agents` > `control_flow` > `other` (so an agent running `do_spl_push_master` or `run-all-tests.sh` is credited to `gates_tests`, and an agent CLI below `spawn-*.sh` is credited to `agents`):

| Group | CPU-s | Avg CPUs | Forks | Forks/s | Share of forks | Execs |
|---|---|---|---|---|---|---|
| `control_flow` | `1,533.6` | `2.22` | `453,743` | `657.4` | `46.4%` | `224,208` |
| `gates_tests` | `5,086.5` | `7.37` | `437,467` | `633.8` | `44.7%` | `233,786` |
| `agents` | `619.7` | `0.90` | `15,322` | `22.2` | `1.6%` | `6,815` |
| `other` (kernel/system) | `4,169.1`* | — | `72,181` | `104.6` | `7.4%` | `65,232` |

*\*`/proc/stat` box-wide CPU delta over the `690.2 s` window was `5,633.08` user + `2,123.65` sys = `7,756.73` CPU-s (`11.24` busy CPUs avg). `other` includes `3,918.46` CPU-s from exiting multi-threaded worker tasks whose thread-group `TASKSTATS` total was not subtracted from a `t=0` per-PID snapshot; `control_flow`, `gates_tests`, and `agents` are single-threaded shell/CLI trees and sum to `7,239.8` CPU-s.*

## 3. Top 5 fleet control-flow callers (`deb`, `690.2 s`, `sha` `e688977a`, `n = 1`)

### By CPU-seconds

| Rank | Caller | CPU-s | Share of `control_flow` CPU | Forks | Execs | Call frequency |
|---|---|---|---|---|---|---|
| 1 | `do_spl_watchdog` | `795.08` | `51.8%` | `245,114` | `120,047` | 3 persistent daemons |
| 2 | `cron-no-stack:spawn-remote.sh` | `165.91` | `10.8%` | `59,684` | `27,026` | `11` calls (`0.96/min`) |
| 3 | `box-disk-sweep.sh` | `131.70` | `8.6%` | `35,990` | `20,323` | `1` call (`0.09/min`) |
| 4 | `do_spl_dispatch_lease` | `79.41` | `5.2%` | `18,975` | `12,242` | called inside loops |
| 5 | `spool-send.sh` | `75.34` | `4.9%` | `19,069` | `7,288` | `3` root + daemon/script calls |

### By forks

| Rank | Caller | Forks | Forks/s | Share of `control_flow` forks | CPU-s | Call frequency |
|---|---|---|---|---|---|---|
| 1 | `do_spl_watchdog` | `245,114` | `355.1` | `54.0%` | `795.08` | 3 persistent daemons |
| 2 | `cron-no-stack:spawn-remote.sh` | `59,684` | `86.5` | `13.2%` | `165.91` | `11` calls (`0.96/min`, `5,426` forks/call) |
| 3 | `box-disk-sweep.sh` | `35,990` | `52.1` | `7.9%` | `131.70` | `1` call (`0.09/min`) |
| 4 | `spool-send.sh` | `19,069` | `27.6` | `4.2%` | `75.34` | `3` root + daemon/script calls |
| 5 | `do_spl_dispatch_lease` | `18,975` | `27.5` | `4.2%` | `79.41` | called inside loops |

Next notable control-flow callers in the same window:
- `cron-no-stack:agent-login-check-cron.sh`: `38.97` CPU-s, `12,277` forks (`11` calls, `0.96/min`).
- `tmux-close-window.sh`: `30.61` CPU-s, `5,212` forks (`5` calls, `0.43/min`).
- `cron-no-stack:lane-rebase-tick.sh`: `30.26` CPU-s, `9,677` forks (`11` calls, `0.96/min`).
- `spool-notify.sh`: `26.41` CPU-s, `15,072` forks (`213` calls, `18.5/min`).
- `spool-notice-pane.sh`: `8.43` CPU-s, `3,176` forks (`6` calls, `0.52/min`).
- `agent-top.sh --status-line`: dropped out of the top 15 after `churn-cut-2026-12-18.md`.

## 4. What remains and #1 port target

1. **`do_spl_watchdog` (`51.8%` of control-flow CPU, `54.0%` of control-flow forks):** Three persistent bash watchdog daemons (`245,114` forks / `120,047` execs in `690.2 s` = `355 forks/s`, `1.15 CPUs`) continuously shell out to `spool`, `jq`, `ps`, `tmux`, and `git` helpers. Porting the watchdog loop into a single Go `spool watchdog` subcommand eliminates ~`355 forks/s` and ~`1.15` CPUs on `deb`.
2. **`cron-no-stack:spawn-remote.sh` (`10.8%` CPU, `13.2%` forks):** `5,426` forks per 1-minute cron tick (`86.5 forks/s`). Second-best Go port candidate (`spool` queue/placer).
3. **`gates_tests` (`5,086.5` CPU-s, `437,467` forks):** Nearly half of all box forks and `65.6%` of box CPU during this window came from test/land-gate runs (`run-all-tests.sh`, `do_check_pre_push`, `spl-spawn-queue.tst.sh`, `spl-review-go.tst.sh`), which pushed `load5` from `10.33` to `16.34`.
