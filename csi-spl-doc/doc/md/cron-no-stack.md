# Every frequent box cron line runs at most once at a time (SPL-4495)

On 2026-10-31 the satellite box came back after 2082 s of silence with load
467 / 605 / 583 on 16 cores. The cause was stacked copies of every-minute
cron jobs: 111 runs of `do_apply_gh_runner_cpu_budget`, 75 of
`do_spl_workspace_seat_alarm`, 25 of `do_post_box_stats` and 13 of
`do_spl_lane_rotate` (n=1, c-001@sat msg b00eda40). A job slower than its
period piles up, and each new copy makes the box slower still.

## 1. The rule

Every every-minute and every-few-minute line the installers write runs its
job through `csi-spl-orc/src/bash/scripts/cron-no-stack.sh`, on a lock file of
its own:

```
* * * * * <self-update prefix>VAR=v <orc>/src/bash/scripts/cron-no-stack.sh <logdir>/cron.lock <job> >> <logdir>/cron.out 2>&1 # <tag>
```

- The wrapper takes `flock -n` on the lock and writes the holder into it
  (`pid=<p> start=<epoch> job=<job> pgid=<g> st=<t>`, `pgid` the job's own
  process group, `st` the holder's start time, section 5). While an earlier run of the same line
  still holds it, the new start exits 0 at once and writes one line to the
  line's own log: `SKIP an earlier run of <holder job> (pid <p>) still holds
  <lock>`.
- A holder older than `CRON_NO_STACK_MAX_S` (default 1800 s) is stuck: each
  start writes `STUCK <job> held <n> s by pid <p> on <box> (max <m> s)` and
  exits 3, and the first such start sends one spool note to
  `CRON_NO_STACK_ALERT_TO` (default `orchestrator`, task `cron-no-stack`).
  It is sent from an agent id, as `spool-send.sh` takes no other:
  `CRON_NO_STACK_ALERT_FROM`, else `SPOOL_AGENT_ID`, else this box's
  orchestrator seat (`LEASE_ORCH` of `$SPOOL_ROOT/dispatch/lease.conf`). No
  installer sets the first two, so on a cron line it is `LEASE_ORCH`; with
  none of them the start writes one WARN and sends nothing. This note is the
  only signal: the line's `>> log 2>&1` keeps cron mail empty, and the STUCK
  line keeps the log fresh for the heartbeat snitch.
  The `<lock>.stuck` mark keeps it to one note per stuck holder; the next run
  that gets the lock clears it. Why: a SKIP line keeps the log fresh, so the
  cron heartbeat snitch (log age) would read a hung job as healthy. Under
  its reclaim cap the wrapper kills nothing; past it, section 5.
- A job that runs longer than 1800 s by design declares its own max
  (SPL-4768): the wrapper gives the job `CRON_NO_STACK_LOCK=<lock>`, and the
  job's `spl_cron_no_stack_declare_max <s>`
  (`csi-spl-orc/lib/bash/funcs/spl-desk-cron-lock.func.sh`) appends
  `max=<s>` to the holder record, rewritten in place so the flock holds. It
  refuses (rc 1) an `<s>` that is not a whole number of 1..6 digits. A start
  judges the holder against that `max=`, else `CRON_NO_STACK_MAX_S`, else
  1800: a max it cannot compare (not digits, over 9 digits) falls back, so a
  hung holder always alerts.
  The box file follower (row `file-streams`) runs `run_s` (cnf
  `env.box.file_streams.run_s`, 3600 s) and declares `run_s` +
  `FILE_STREAMS_STUCK_MARGIN_S` (default 600), from the same value it hands
  the follower (`spl_file_stream_stuck_max`). Before it, every start past
  1800 s of a healthy run wrote STUCK: 2475 lines in one box's
  `file-streams/cron.log` by 2026-11-04. A follower still held past
  `run_s` + margin is STUCK as before.
- The job runs with the lock's fd closed, so a daemon it leaves behind never
  holds the lock; the lock goes when the job returns.
- The installer writes the wrapper, so a re-install keeps it. Never add it by
  hand: run the installer.
- `spl_desk_cron_script` and `spl_peer_cron_script_of` skip the wrapper and
  its lock, so `check` actions and the spec 068 8.1 check still name the job.

The shared piece is `spl_cron_no_stack_pre` in
`csi-spl-orc/lib/bash/funcs/spl-desk-cron-lock.func.sh`.

## 2. The lines and their locks

| line (tag `# csi-spl:`) | schedule | installer | lock |
|---|---|---|---|
| `gh-runner-cpu-budget` | every minute | `do_setup_gh_runner_cpu_budget_cron` | `<logdir>/cron.lock` |
| `box-cron:<name>`, every scheduled row of `cnf/box-crons/box-crons.manifest` (lane-rotate, gc, token-burn, rel-*, ...) | per row | `do_install_box_crons` | `<state>/<log dir>/<name>.cron.lock` |
| `unanswered-sweep[-<env>]` (runs the seat alarm) | every `SWEEP_CRON_EVERY` min | `do_spl_unanswered_sweep_install_cron` | `<logdir>/cron[-<env>].lock` |
| `box-stats` | every 5 min | `do_setup_box_stats_cron` | `<logdir>/cron.lock` |
| `box-stats-dev` (optional) | every 5 min | `do_setup_box_stats_cron` with `BOX_STATS_CRON_ENV=dev` | `<logdir>/dev/cron.lock` |
| `go-cache-prune` | every 5 min | `do_setup_go_cache_prune_cron` | `<logdir>/cron.lock` |
| `ci-overflow` | every 5 min | `do_setup_ci_overflow_cron` | `<logdir>/cron.lock` |
| `disk-headroom` | every 15 min | `do_check_disk_headroom_install_cron` | `<logdir>/cron.lock` |
| `box-restart` | every 5 min | `do_spl_box_restart_install_cron` | `<logdir>/box-restart.lock` |
| `dispatch-heal` | every 2..30 min | `do_spl_dispatch_rotate_install_cron` | `<logdir>/heal.lock` |
| `spawn-remote` | every minute | `do_spl_spawn_remote_install_cron` | `<logdir>/cron.lock` |
| `delivery-probe-<env>` | every 10 min | `do_spl_workspace_delivery_probe_install_cron` | `<logdir>/cron-<env>.lock` |
| `peer-ensure`, `peer-restart`, `peer-distill` | 1 / 15 / 15 min | `do_spl_peer_crons` and the three `_install_cron` actions | `<logdir>/<name>.lock` |
| `wd-start`, `wd-ensure` | every minute | `do_spl_wd_ensure_install_cron` | `<logdir>/starter.lock`, `ensure.lock` |
| `agent-identity-reconcile` | every minute | `do_spl_agent_identity_install` | `<spool root>/agents/reconcile.cron.lock` |

Left as they were, because they already lock the whole line or cannot stack:

- `flock -n` in the line already: `spawn-place`, `accepted-close`,
  `desk-poll-ack`, `review-go`, `spawn-fill`, `security-round`, `box-update`,
  `cost-rollup`, `shadow-feed`, `topic-archive-suggest` (hourly,
  `do_spl_topic_archive_suggest_install_cron`, spec 041 section 7).
- `desk-reconcile[-<env>]`: the tick takes its own non-blocking holder lock
  (`desk-reconcile-cron.sh`), and its checkout move waits on the checkout lock
  (`flock -w 300`) on purpose.
- `box-disk-sweep`: the sweep takes `BOX_SWEEP_LOCK` itself.
- Hourly and daily lines (`orch-rotate`, `dispatch-rotate`, `check-env-order`,
  `git-prune-merged`, `agent-id-reap`, `@reboot` lines).

## 3. Test

`csi-spl-orc/src/bash/tests/cron-no-stack.tst.sh`: a line
`do_install_box_crons` writes, run twice by `/bin/sh` over a fake 3 s job: the
second start exits at once with rc 0 and one SKIP line, the first finishes,
one job ran. The red control cuts the wrapper out of the same line and sees
two jobs at once. It also checks the exit code passes through, a daemon left
behind holds no lock, and a re-install keeps the lock.

## 4. The CPU guard sheds the every-minute crons (SPL-7426)

Owner HUM-10, 2026-12-08: "this box must not overreach more than 80 %". The
hub's fleet load band only gates NEW lanes (`do_spl_box_pick`); nothing shed
load that was already running. Measured on the satellite box, 2026-12-08
(ftrace `sched_process_fork`, 60 s, n=1): 2301 forks/s, of them 314/s under
cron, 732/s two `do_spl_watchdog` loops, 285/s two `do_spl_dispatch_lease`
loops, the rest agent lanes and their tests.

### 4.1 The guard

The box-cron row `cpu-guard` runs
`csi-spl-orc/src/bash/scripts/cpu-guard-cron.sh` every minute (through this
wrapper, which never sheds it):

1. One sample: the `cpu` line of `/proc/stat`, read with a bash builtin,
   against the one the last tick saved in `$SPOOL_ROOT/.cpu-guard/stat`.
   us+sy % of that minute = (user + nice + system + irq + softirq) of all
   the jiffies. A steady tick execs nothing.
2. The band, the first one set: `CPU_GUARD_HIGH_PCT` (env), the box's own
   `box.env` `SPOOL_BOX_CPU_HIGH_PCT`, the cnf
   `env.box.cpu_guard.high_pct_by_box.<box>` (`<env>.env.yaml` over
   `all.env.yaml`, cached until a cnf file changes). A box id is estate
   data, so a box that may not be named in this public repo sets its band in
   its `box.env`. A box with none is unguarded.
   The release gap (`hysteresis_pct`, 4) and the UNDO count
   (`undo_after_samples`, 4) are the box's own by the same chain (SPL-8465),
   the first set: `CPU_GUARD_HYSTERESIS_PCT` / `CPU_GUARD_UNDO_AFTER` (env),
   the `box.env` `SPOOL_BOX_CPU_HYSTERESIS_PCT` / `SPOOL_BOX_CPU_UNDO_AFTER`,
   the cnf `hysteresis_pct_by_box.<box>` / `undo_after_samples_by_box.<box>`,
   the cnf `hysteresis_pct` / `undo_after_samples` (the fleet's), then 10 / 3.
   Why: one box at high 62 flapped SHED/UNDO about every 10 minutes on the
   fleet's 52 % release for 3 ticks; it sets its own gap and count in its
   `box.env`, the other boxes keep 10 / 3 (`cpu-guard.tst.sh` case 16).
3. Over the high mark: SHED. It writes the switch
   `$SPOOL_ROOT/.cpu-guard/shed` (`CRON_NO_STACK_SHED_FILE`), one job per
   line from cnf `env.box.cpu_guard.shed_jobs`; cordons the box
   (`dispatch/cordon/<box>`, `by=cpu-guard`, `cordon_min` minutes, renewed
   every minute while shed; a live cordon someone else set is kept, one past
   its `until=` or with no `until=<epoch>` is none, as the cordon readers count
   it, and is replaced: SPL-8340, an expired one had kept the guard's own
   cordon off for good, `cpu-guard.tst.sh` case 15); sends one
   note to the orchestrator (task `cpu-guard-<box>`).
   A shed job still runs once per `max_shed_min` (60) under sustained load
   (4.5).
   Every every-minute row of `box-crons.manifest` is shed (15 of 24) except 9 kept: `cpu-guard` (it undoes the shed), `uplink-probe` and `reverse-tunnel` (the box stays reachable), `rel-box-beat` (it stays beating), `orch-watch` (it sees that no orchestrator runs), `agent-login-check` (it renews the Claude login in its last 20 min only: shed then, the login of every box ends, SPL-9237), `archived-seats-tick` (it closes an archived discussion's agents 30 s after the archive, which is what lowers the load, SPL-9614), `scheduled-prompts` (the 5-minute rebase order, SPL-9915), `accepted-close` (it closes the accepted seats, which lowers the load too, SPL-9987); `cpu-guard.tst.sh` case 11 fails on a new one on neither list.
4. Under high - `hysteresis_pct` (10) for `undo_after_samples` (3) ticks
   in a row: UNDO. The switch goes, its own cordon is lifted, one note.
   Between the two marks it stays as it is. The count (SPL-8027) lives in
   `$SPOOL_ROOT/.cpu-guard/under`; any tick at or over the low mark, and a
   SHED, resets it. While it counts the box stays shed, its cordon is renewed
   and the log line names the count (`under 70% 2/3: still shed`); no note.
   Why: on 2026-12-15 one box flipped SHED/UNDO 11 times in 97 minutes on
   one-minute samples, three UNDOs lasting 1-2 minutes, each lifting the
   cordon long enough for the spawn queue to place a lane. A band that is
   gone (unguarded) still UNDOes at once. Both values are per box (2); a
   count under 1, or a gap that is not 0..999, exits 2.

`DRY_RUN=1 bash cpu-guard-cron.sh` says what it would do and writes nothing.
Its log: `<state dir>/cpu-guard/cron.log`, one `OK`, `SHED` or `UNDO` line a
minute.

### 4.2 The switch

While the switch file exists, this wrapper reads it (builtins, before the
lock) and a job it names, by the basename of its script (also for
`/bin/bash '<script>'`), does not start: one line `SHED <job>: the box is over
its CPU band` to the line's own log, exit 0. The log stays fresh, so the
heartbeat snitch does not read a shed job as silent. No file: one test, no
fork. The cordon is the marker `do_spl_box_cordon` writes, on this box only.
It takes the place of a live `reason=spawn-wait` marker, which the placer may
lift (SPL-9542), and of no other live cordon somebody else set.
A placer on another box sees it through the hub: this box's `BOX-0` row
carries it as `cordon=<box>:<until>`, and `do_spl_box_pick` there skips the
box until that `until` is past (SPL-8136). The row is written by the 5 min
box-stats cron and by every lane map run here. The guard also publishes it at
once, through `spl_box_cordon_publish`, when it newly sets its cordon or lifts
it (SPL-8684: on one box, 2026-12-30 and -31, the row followed a SHED after 24 s at
the median and 248 s at most, n=22). A renewal is not published: the
box-stats tick carries its new `until`, which stays ahead because
`cordon_min` (10) is twice that tick. The publish is best effort, at most
`CPU_GUARD_PUBLISH_MAX_S` (20) seconds, one line in the guard's log, and it
never builds the spool binary; when it fails, that tick tells the others
(`cpu-guard.tst.sh` case 17). A cordon set
or lifted by hand (`do_spl_box_cordon` with `DRY_RUN=0`, for this box or
another) writes the row at once and says so in one line, `published at
<UTC>` or `NOT published now (<why>)` (SPL-8586: a placer on another box
placed a lane 1 minute after a hand cordon, before the next tick). The whole
chain, guard to pick: `spl-box-pick.tst.sh` case 17c (SPL-8362); hand cordon
to pick: case 17d.

### 4.3 The fork cost of every `./run`

Each every-minute cron runs one or more `./run`. Its bootstrap forked 66
times (29 execs) before its action; now 31 (10), n=5 each, ftrace on the
satellite box:

- the log tee is one `sed` per stream (`p` raw to stdout, the masks, `w`
  masked to the log), exec'd in its process substitution: was tee, its
  `>( )` and sed;
- the eager orc func files read `${BASH_SOURCE[0]%/*}`, not
  `$(dirname ...)`;
- no `mkdir -p` of a dir that is there; `printf '%()T'` for the log stamp;
  `$HOSTNAME` for `hostname -s`.

### 4.4 Tests

`csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`: a stubbed `/proc/stat` under
and over the band, the hysteresis, the UNDO count (case 12),
someone else's cordon, where the band
comes from, the dry run, the switch on and off in this wrapper, and a steady
tick that execs nothing, yq found off cron's PATH (case 14, 4.6). `run-fork-budget.tst.sh`: counting shims on PATH, a
warm `./run` of orc, iac and utl execs no tee, no date, no hostname, no
mkdir, at most 2 sed, and (orc) no dirname. Both were red on the tree before
SPL-7426. Case 13 holds the maximum shed time (4.5).

### 4.5 A maximum shed time (SPL-7974)

The guard renews its cordon every still-shed minute and had no maximum: under
sustained load the 13 shed jobs never ran. With the agy and grok login syncs
among them (`agy-cred-sync-cron.sh`, SPL-7877; `grok-cred-sync-cron.sh`,
SPL-8611), a peer's sign-in could expire while the box stayed loaded
(g-021's review of SPL-7877, N1).

- cnf `env.box.cpu_guard.max_shed_min` (60; 0 = no maximum, the old
  behaviour). The guard writes it into the switch's header line as
  `max_shed_s=<min x 60>` when it sheds; a switch with no such field (an
  older guard's) means 3600.
- This wrapper, for a job the switch names: when the first line of the
  job's own lock file says its last `start=` was `max_shed_s` or more ago, or
  there is no start on record, the start writes one line
  `SHED-OVERDUE <job>: shed, but its last start was <n> s ago` and runs the
  job as normal. Its new record restarts the clock, so the next starts are
  shed again: under sustained load each shed job runs once per window.
- The cordon and the UNDO are unchanged; a job that started within the
  window is shed as before.

One knob for all shed jobs, not a per-job "run every N min" list: the cost
under load stays bounded (at most 13 starts an hour, against 780 unshed), and
a second per-job list would have to be kept in step with `shed_jobs` by hand.
60 min is the brief's window, not a per-job measurement: a job that needs a
shorter one comes off `shed_jobs` instead (the KEEP list of case 11).

Test: `cpu-guard.tst.sh` case 13, 8 assertions (case 2 checks the header,
case 11 the real cnf's value): a bad `max_shed_min` exits 2, a start 3540 s
ago is shed, 3600 s ago runs once and the next start is shed again, no
record runs, no field means 3600, and 120 played shed minutes run the agy
sync 2 times at 60 min and 0 times at `max_shed_s=0`. Against the scripts
before SPL-7974: 6 FAIL.

### 4.6 yq under cron's PATH (SPL-8284)

The guard reads the cnf with `yq`. A crontab with no `PATH` line runs its
jobs with cron's `/usr/bin:/bin`, and yq is often in `/usr/local/bin`: on one
box (the guard in root's crontab, no `PATH` line) `command -v yq` failed every
minute from 2026-12-14 to 2026-12-17, so `shed_jobs` was never read, every
`SHED` line said `<no job>` and the guard only cordoned.

- The guard looks for yq on `PATH`, then in `CPU_GUARD_YQ_DIRS` (default
  `/usr/local/bin /usr/bin /snap/bin $HOME/.local/bin $HOME/bin`), and runs
  the one it finds. It covers every crontab (a user's or root's) with no
  reinstall: the next tick of the new script finds it.
- No yq anywhere: the `WARN yq is not installed` line names the PATH and the
  dirs it looked in, every tick, and ONE note goes to the orchestrator (task
  `cpu-guard-<box>`); the marker `$SPOOL_ROOT/.cpu-guard/no-yq` holds it to
  one until yq is found, which removes the marker.

Test: `cpu-guard.tst.sh` case 14, 2 assertions: under a cron PATH with no yq
and yq only in a stand-in for `/usr/local/bin`, the `SHED` names the cnf's
shed jobs; with no yq anywhere, two ticks give two WARN lines and one note.
Against the script before SPL-8284: 2 FAIL (`<no job>`, no note).

## 5. A frozen holder is reclaimed past its cap (SPL-7576)

On 2026-12-07 the done-claim-check holder on one box froze in the box's dark
window: pid 2859970 stayed in state S for 5 h, its child
`timeout 600 ./run -a do_spl_done_claim_check` 5 h past its own timeout.
Every start wrote STUCK and exited 3, the check did not run from about
03:35Z, and nothing could unlock it: the wrapper killed nothing, and the kill
guard refuses an agent's kill of a cron job (c-001 msg 9ce1361e; the log's
last line `STUCK bash held 18299 s by pid 2859970`).

- The job runs in its own session (`setsid`). Before it starts, the child
  rewrites the record with `pgid=<its pid>`, the new group id, and
  `st=<t>`, the wrapper's start time (field 22 of `/proc/<p>/stat`), so a declared
  `max=` (section 1) lands after it. A signal to the wrapper (TERM, HUP,
  INT) is passed to that group.
- The reclaim cap is the holder's max (section 1) times
  `CRON_NO_STACK_RECLAIM_X` (default 3; 0 never reclaims): 5400 s at the
  default max. Between the max and the cap a start is STUCK, rc 3, as
  before; the holder is not touched.
- Past the cap the start writes `RECLAIM <job> held <n> s by pid <p> on
  <box>, past its cap <c> s (max <m> s x <x>): <lock>; ...`. It signals pid
  `<p>` only when all three hold (R7 W1): its argv is this wrapper on this
  lock (`argv[0]` or `argv[1]` is `cron-no-stack.sh`, the next one the lock,
  `/proc/<p>/cmdline`); its fd 9 is the lock file and holds its flock (a
  `FLOCK` line on that inode in `/proc/<p>/fdinfo/9`); its start time is the
  record's `st=`, read again right before each signal. The group `<g>` is
  signalled only while its leader is `<p>`'s child (`/proc/<g>/stat`). Then
  it sends TERM and CONT (a stopped process takes the signal) to that group and
  to the holder, and waits up to `CRON_NO_STACK_RECLAIM_WAIT_S` (10 s) for
  the lock; still held, KILL and the same wait. With the lock it sends one
  spool note (the STUCK note's sender and recipient) and runs its own job.
- Once the checks pass, the signal counts as sent whatever it finds (R7 W1
  of b927c2461b): a holder that the TERM already ended fails the CONT with
  ESRCH, and the flock wait decides, not that CONT.
- The signals go through a pidfd (R7 W2): `python3`'s `os.pidfd_open` pins
  the pid FIRST, then the start time, argv and flock are checked on it and
  every signal to the holder goes through `signal.pidfd_send_signal`, so a
  pid reused between the check and the signal is never signalled. The holder
  is stopped (SIGSTOP) before its job group is signalled: a stopped holder
  cannot reap the group's leader, so the group id cannot be reused meanwhile.
  Where there is no `python3`, its `os` has no `pidfd_open` (Python before
  3.9), or `CRON_NO_STACK_PYTHON=none`, the wrapper falls back to a start
  time check then `kill`: the window between the two, a pid reused in
  between, stays open there (g-958 widened it to 2 s in a private pid
  namespace to hit it, n=1). A Python that has `os.pidfd_open` on a kernel
  without the call (Linux before 5.3) does NOT fall back: the `OSError` from
  `pidfd_open` refuses the signal like a gone holder (one WARN, STUCK, rc 3),
  so on such a kernel a frozen holder is never reclaimed (R7 N2).
- A pid that fails a check is never signalled: one WARN, STUCK, rc 3. That
  covers a stale or rewritten record naming another process with the lock
  path in its argv (a `cat <lock>`, a `flock <lock> ...`), a process shaped
  like the wrapper that holds no flock, and a reused pid (another start
  time). A record with no `st=` (a wrapper from before this check) is never
  reclaimed: STUCK, as before SPL-7576.
- No pid list is built: the one group and the one pid the record names, from
  the wrapper's own code; the kill guard judges agents' commands, not this
  script.
- GNU `timeout` as the job itself is the group's leader and ends with the
  group (g-958, n=1). A `timeout` deeper in the job (`bash -c 'timeout 30
  sleep 31; :'`) makes its own group (`ps -o pgid`: its group is its own
  pid, not the job's), so it and its child outlive the reclaim until its own
  timeout; they hold no lock, since the lock's fd is closed in the job.

Test: `cron-no-stack.tst.sh` case 10. A real wrapper over a job that sleeps,
its record aged in place: between the max and the cap STUCK, the job alive;
`CRON_NO_STACK_RECLAIM_X=0` STUCK; the job stopped (SIGSTOP, as frozen) and
aged past the cap: RECLAIM, the new start runs (rc 0), the job and the
holder end, one note; a holder that is not this wrapper on this lock is
never signalled. Against the wrapper before SPL-7576: 5 FAILED.

Case 11 (R7 W1): a real wrapper holds the lock; each record, past the cap,
names an innocent `bash` with the lock path in its argv (A2), a `flock
<lock>` holder (A1), a fake `cron-no-stack.sh <lock>` with fd 9 on the lock
and no flock, the holder with a wrong `st=` (a reused pid), or the holder
with no `st=`. Each is STUCK, rc 3, and every process lives. Against the
wrapper of a6522cf0e4 (the reclaim before W1): 6 FAILED.

Case 12 (R7 W1 of b927c2461b): a holder past the cap is reclaimed while
`CRON_NO_STACK_TEST_CONT_DELAY_S=0.5` holds the CONT back until the TERM
has ended it: the new start runs, rc 0, no STUCK; once through the pidfd and
once through `kill` (`CRON_NO_STACK_PYTHON=none`). The wrapper of b927c2461b
returned the CONT's ESRCH: STUCK, rc 3 (g-958: 2 of 2 uninjected runs red,
and every run with a 100 ms delay after the TERM).
