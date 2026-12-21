# Watchdog Go port, slice 1: the agents' file reads (SPL-8806)

Follow-up of [ctlflow-load-measure-2026-12-21.md](ctlflow-load-measure-2026-12-21.md)
section 4, which names `do_spl_watchdog` as the #1 port target (owner GO
d1de6886 on c-361's proposal 301af0f7). The owner's shape is kept: one
`spool watchdog` subcommand of the Go `spool` binary, called by the existing
bash loop, so the box still runs 3 watchdog daemons with the peer checks,
locks and per-instance scratch of spec 102 section 10.4.1.

## 1. Measure first: the hottest path of one tick

**Method.** The `wd-fork-budget.tst.sh` sandbox: 8 agents on the dialog
fixtures, a ps / tmux / transcript stub, `DRY_RUN=1`. To it I added a
heartbeat, a heartbeat log, a session file, a registry row, an inbox job and
an outbox result per agent: a live agent has all of them, and the bare
sandbox skips the reads they feed. One warm-up tick, then tick 2 under
`strace -f -e trace=clone,clone3,fork,vfork,execve`. Every bash in the tree
ran a `DEBUG` trap (`set -T`, `BASH_ENV` for the situation scripts) that
logged `$BASHPID`, `$EPOCHREALTIME` and `${FUNCNAME[*]}`. Each fork went to
the stack its parent showed at that instant, and each situation script took
its descendants. The tree was origin/master `f1dea2eff0`. n = 1 tick. Not
`measure_ctlflow.py`, so its pid-reuse limit does not apply here.

**Forks per tick, 8 agents (steady state, without the 106-109 forks of the
daemon's one-time start):**

| path | forks, bash (`f1dea2eff0`) | per agent |
|---|---|---|
| **`spl_wd_gather`** (fills the agent's context dir) | **543** | **67.9** |
| situation script `s9` | 352 | 44.0 |
| `spl_wd_run_scripts` (starts the 9 scripts: subshell, `timeout`, `bash`) | 216 | 27.0 |
| situation script `s7` | 183 | 22.9 |
| `spl_wd_judge` | 110 | 13.8 |
| situation script `s2` | 100 | 12.5 |
| `spl_wd_skip` | 96 | 12.0 |
| the tick's own steps (ps, tmux lists, agents, heartbeat, log) | 92 | - |
| `s1` 72, `s3` 56, `s8` 48, `s9 --norm` 24, `s4` 16, `s5` 8, `spl_wd_one` itself 40 | 264 | - |
| **total** | **1,956** | |

`spl_wd_gather` was the single hottest path: 543 of 1,956 forks (27.8%).
Measured CPU, same sandbox, n = 20 calls of one agent: 164 ms per agent.

## 2. What was ported

**Ported to Go: the file reads of `spl_wd_gather`.** That is
`spl_wd_gather_files`: the heartbeat check and its log, `input_log`, `held`,
`seat`, `inbox`, the registry's `rundir` and `registry_open`, `done`,
`rebirth`, `session_start`, `proc_age`, `proc_comm`, `proc_pane`, `gate`,
`fg`, `tree`, `client_age` and `last_poke`. They now run as
`spool watchdog gather` (`csi-spl-api/src/go/spool-hub-api/internal/wdgather`).

**One call per tick, not per agent.** One exec of the `spool` binary costs
21-30 ms of CPU (`spool version`, n = 200 each: its 451 package inits).
One `awk` costs about 1 ms. So `spl_wd_go_gather` calls it ONCE a tick,
for every agent of `<tick>/agents`, before the per-agent jobs start. It
writes each agent's `ctx.<inst>/<id>/`, the instance's own scratch, and ends
each dir with `.go` = the tick's epoch.

**Still bash, per agent, under the judge lock (`spl_wd_gather_live`).** The
idle wait, the transcript, the OS user, the grok prompt, the pane capture,
the input box, and the `since` state files (`s9pane`, `spin`, `input`).
Spec 102 10.4.1 is unchanged: no state file is written outside the judge
lock, and no instance touches another's scratch.

**The bash path stays.** The probe `spool watchdog probe` must print
`wd-gather 1`. It runs on the first tick, and every 20 ticks while it fails,
because the box `spool` is rebuilt from source after a land. With no binary,
an older one, or a failed or timed-out call, an agent with no `.go` of this
tick is read in bash, as before. `WD_GO_GATHER=0` forces the bash path.

## 3. Before and after

**Forks per tick, 8 agents, same sandbox and method, n = 1 tick each.**

| | bash | Go gather | change |
|---|---|---|---|
| whole tick, steady | 1,956 | 1,705 | -251 (-12.8%) |
| `spl_wd_gather` | 543 | 295 | -248 (-45.7%) |
| `spl_wd_one` itself (its `rm`/`mkdir` of the ctx dir) | 40 | 24 | -16 |
| the tick's own steps (+ the one `timeout` + `spool` exec) | 92 | 105 | +13 |

strace counts the Go runtime's threads as `clone` too, so the Go row
includes them.

**CPU, sandbox, 8 agents.** `cutime + cstime` of the loop over 10 ticks, the
two paths alternating, n = 3 runs each. Go gather: 863, 871 and 913 ms per
tick. Bash: 1,144, 1,159 and 1,184 ms per tick. That is about 24% less.

**The 3 live daemons.** `utime + stime + cutime + cstime` of the 3
processes in `run.<inst>.pid`, read from `/proc`, on a lane box with about
20 agents (`<DEV_BOX>`); `deb` was cordoned.

- Before, `<DEV_BOX>`, 1,800 s window, n = 1: 0.627 CPUs (section 3.1).
- After: not measured yet. The live daemons run the new code only once it
  lands on master, desk-cron rolls it out (spec 102 10.4.4) and the box
  `spool` is rebuilt with the verb. Until then the probe keeps them on bash.
  The same 1,800 s read on `<DEV_BOX>` after both is the after number. The lander
  posts it on SPL-8806.

For reference, on `deb` (the SPL-8785 report): 0.85 CPUs in the measured
hour, 1.00 over 100 s, 2.70 on average over 7.07 days.

### 3.1 Before on the lane box

`/proc/<pid>/stat` fields 14-17 of the pids in `run.1.pid`..`run.3.pid`
(4566, 5041, 5186; the same at both ends), `CLK_TCK` 100, read at
2026-12-21T04:10:29Z and 04:40:29Z. That is 112,897 ticks, so 1,128.97
CPU-s in 1,800.0 s: **0.627 CPUs**, n = 1 window. The box had about 20
agents (`tick.<inst>/agents`, 20 lines; it reads 0 for an instant while a
tick rewrites it). The code was the bash gather (the box `spool` has no
`watchdog` verb yet). `cutime`/`cstime` count only children that were
reaped by the end of the window, so a tick running across either end is
split between windows.

## 4. The guards

- `csi-spl-orc/src/bash/tests/wd-go-gather.tst.sh` builds two sandboxes
  alike, with 9 agents and the edge files. Through the Go path and the
  bash path, every agent's context dir must match file for file, and so
  must the verdict lines. `spool` must be called ONCE for the tick. It also
  checks the fallbacks: no binary, an older one, and a failed gather. A red
  control plants one wrong `proc_comm`, and the diff must name it.
- `wd-fork-budget.tst.sh` now runs on the Go gather. Its awk budget drops
  from 25 to 15 per agent (bash 195, Go 107 for the 8 agents). A new
  budget allows no `cp` and no `find` in the tick (bash 24). Its control
  runs the bash path and must break both.
- `internal/wdgather` has unit tests, with its coverage floor at 95.4.

## 5. Next candidates (not in this slice)

These are from the section 1 table:

1. The situation scripts: 9 `bash` starts per agent (216 forks for the
   launch alone), with `s9` at 352 and `s7` at 183. Port the scripts'
   reads, or run them as one process.
2. The rest of `spl_wd_gather` (295): the `since` files (59, with the
   POSIX `cksum` kept so the state files carry over), the idle wait (52)
   and the input box parse (48).
3. `spl_wd_judge` (110) and `spl_wd_skip` (96).
4. The #2 control-flow caller, `cron-no-stack:spawn-remote.sh`, is another
   lane (the brief's "Not yours").
