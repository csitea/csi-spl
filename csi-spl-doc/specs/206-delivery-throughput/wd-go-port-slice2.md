# Watchdog port, slice 2: one process per agent for the situation scripts (SPL-9424)

Follow-up of [wd-go-port-slice1.md](wd-go-port-slice1.md) section 5, item 1
(owner msg 2dba7cf6, answer 1). The verdict rules, the thresholds, the
takeover and the 3 daemons are unchanged.

## 1. Measure first

**Method.** Slice 1's: 8 agents on the dialog fixtures, each with a heartbeat,
logs, a session, a registry row, an inbox job and an outbox result;
`DRY_RUN=1`; `strace -f` on clone, fork and execve; a `DEBUG` trap to credit
each fork to its function. One warm-up tick, then 3 ticks, 30 s apart. Tree:
origin/master `fd0c2c8aa`. Forks per tick, without the daemon's start (79).

| path | master, ticks 1 / 2 / 3 | this change |
|---|---|---|
| `s9` | 409 / 409 / 409 | in the runner |
| `spl_wd_gather` | 326 / 326 / 326 | 326 |
| `s7` | 191 / 191 / 191 | in the runner |
| `spl_wd_run_scripts` (the launch) | 144 / 144 / 144 | in the runner |
| `s2` 108, `s1` 80, `s3` 64, `s8` 56, `s4` 24, `s5` 16, `s6` 8 | 356 / 356 / 508 | in the runner |
| **all scripts and their launch** | **1,100 / 1,100 / 1,252** | **450 / 450 / 530** |
| the tick's own steps | 110 | 115 |
| `spl_wd_judge` | 110 | 110 |
| `spl_wd_skip` | 96 | 96 |
| `s9 --norm` (the gather's) 32, `spl_wd_one` 24 | 56 | 56 |
| **total** | **1,798 / 1,798 / 1,950** | **1,153 / 1,153 / 1,233 (-36%)** |

The ranking is slice 1's. In tick 3 the inbox job is past `WD_JOB_WAIT`, so
`s1` reads it (232). The launch reads 144 and not 216 because a fork here
counts for a script only from its own `execve` on.

**CPU, same sandbox.** `cutime + cstime` of 10 ticks. Master: 3.75-3.90 s per
tick (n = 6 runs). This change: 2.34, 2.35 and 2.35 s (n = 3). That is 39%
less. With `WD_ONE_PROC=0`: 3.43-3.54 s (n = 3). These are CPU seconds on a
busy box, not comparable with slice 1's milliseconds.

## 2. What was changed

Why one process and not Go:

1. The scripts read the pane and the transcript, which are read per agent
   under its judge lock. One Go call per tick would have to move those reads
   out of the lock; one call per agent costs 21-30 ms of CPU each.
2. The scripts mostly repeated the same reads. Sharing them removes the forks
   and keeps each rule in one place, in one language.
3. It is about 190 lines, with the old path one variable away.

- `features/watchdog/run-situations.sh` runs an agent's `sN.sh` files in one
  bash, each in its own subshell, all at once, under the ONE `timeout`. A hung
  script still costs only its own verdict (FR-014). Before that it reads the
  heartbeat (one `jq`) and the transcript's progress once.
- `s7.sh`, under the runner only: a screen with none of the dialog words is
  no dialog, and the lease lib is not loaded. The watchdog takes the words
  from the lease's own lists each tick (`spl_wd_one_probe`), so they have one
  home.
- `s9.sh`: its six pipelines over `hblog`, `input_log` and `inbox` are one
  `awk`. This part is shared by both paths.
- **The fallback.** Each tick the runner must answer `--probe` with
  `wd-situations 1`. If it does not, if it fails for an agent (wd.log names
  it), or with `WD_ONE_PROC=0`, each script has its own bash, as before.

## 3. The same verdicts

- `wd-one-process.tst.sh`: 819 verdict files (14 agent states over the pane
  fixtures, 9 scripts) are the same through the runner and through one bash
  per script, and S1 to S9 each hit. It also covers the fallbacks and a hung
  script. Its red control plants one wrong verdict, and the diff names it.
- `s9.sh` changed for both paths, so that test cannot judge it alone. Against
  master's own scripts, on random agent states: 1,700 states for `s9` (143
  HIT, 72 POKE) and 650 for all nine scripts, no difference. Of 5
  planted changes to the new `s9.sh`, 4 were seen; the fifth changes nothing
  (the POKE line's own `awk` checks the same limit again). This was a one-off
  check and is not in the repository.
- `wd-fork-budget.tst.sh`, per agent: awk 15 -> 8, grep + sed 20 -> 15, and a
  new budget for bash + jq, 12 (85 for the 8 agents; 164 on master).

## 4. The live daemons after slice 1

Slice 1 section 3.1's read (`/proc/<pid>/stat` fields 14-17 of the 3 pids),
read only, 2026-12-24T19:19:01Z to 19:49:01Z, n = 1 window, on `deb`. The
daemons ran `fd0c2c8aa`, in observe-only mode, with 32-33 agents and the Go
gather on (the `.go` stamp of the running tick was there).

| instance | CPUs, 1,800 s |
|---|---|
| 1 | 0.261 |
| 2 | 0.747 |
| 3 | 0.173 |
| **all** | **1.181** (halves: 1.186 and 1.176) |

**This does not show slice 1's saving.** The before number, 0.627 CPUs, is
from another box with about 20 agents: 0.031 per agent then, 0.036 now. Box,
agent count, load and the rules since added all differ, and this lane's own
tests ran on the box in the first 20 minutes. No before number of `deb` names
its agent count. So slice 1's gain is proven in the sandbox only.

For this slice the 1.181 is the before number. After it lands and the daemons
run it, the same read on `deb`, with its agent count, is the after number.

## 5. Next candidates (not in this slice)

1. `spl_wd_gather` (326): now the hottest path. Slice 1 section 5, item 2.
2. `spl_wd_judge` (110) and `spl_wd_skip` (96).
3. Each of the 3 daemons gathers every agent, and then only one judges it.
   In section 4, instances 1 and 3 used 0.434 CPUs, 37% of the total; how
   much of that is the gather was not measured.
