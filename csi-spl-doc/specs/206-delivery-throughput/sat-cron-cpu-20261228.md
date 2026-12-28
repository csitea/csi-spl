# sat cron CPU per crontab line, 2026-12-28 (SPL-9883)

The second measurement, same method as
[sat-cron-cpu-20261223.md](sat-cron-cpu-20261223.md) (SPL-8973), and one repair.
No crontab was edited, no cron line paused, slowed or stopped.

## 1. Result

- By process accounting, cron lines used **8,215 CPU-s/h = 2.28 of 16 cores**
  (8,471 = 2.35 on 12-23). The method sees only part of it (section 3): it
  rounds each process down to 10 ms ticks.
- Counted exactly, the two `desk-reconcile` lines are first and third: 174 and
  90 CPU-s per tick. They run one script.
- Of that, 77 to 114 CPU-s per tick was **one number**: how many unread
  messages a dispatcher has. `spl_dispatch_unread` started one `jq` for each of
  about 12,400 files in the inbox. One process now reads them all: 0.37 CPU-s.
- `topic-status-card`, first on 12-23, no longer runs into its 240 s limit:
  0 of 14 runs ended with rc 124 (15 of 15 then). SPL-9496 repaired it.

## 2. Window, version, n

| item | value |
|---|---|
| box | sat, 16 cores |
| window | 2026-12-28T14:12:11Z, 3,905 s = 65.1 min, one piece |
| n | 2,186 cron job starts of 75 lines, 3.9 M process records |
| box busy (`/proc/stat`) | 12.33 cores |
| cgroups (`cpu.stat`) | cron.service 5.32, user.slice 5.79 cores |
| code | the desk checkout, at origin/master c362371e83 at the start; it follows master |
| exact window | about 15:20Z to 15:33Z, 780 s (section 3) |

Beside the cron lines the box carried agent seats, a push gate and web builds.
Two runs of one test file of this lane are in the window too, not tied to a line.

## 3. Method, and what it misses

Process accounting as in sections 3 to 6 of the first report. Changed: the
sampler ran as a transient systemd unit with a time limit, and a stop hook turns
accounting off however it ends (tried with a SIGTERM first: the file stopped
growing).

**The miss.** The kernel stores user and system time of a process in whole 10 ms
ticks, rounded down. A `jq` of 5 ms counts as 0: 308,371 `jq` of one line read
as 24 CPU-s/h. A line that starts many short processes looks cheap, here and
on 12-23. So a second window counted exactly: every 0.5 s, the own and
reaped-children CPU of each job's process tree, its highest value kept.

| line | whole jobs in 780 s | CPU-s per job, mean | max | CPU-s in the window |
|---|---|---|---|---|
| `desk-reconcile-prd` | 3 | 174.0 | 209.5 | 521.9 |
| `spawn-place` | 13 | 27.9 | 40.1 | 362.3 |
| `desk-reconcile` | 4 | 90.3 | 124.5 | 361.1 |
| `box-disk-sweep` | 1 | 294.2 | 294.2 | 294.2 |
| `review-go` | 12 | 15.5 | 86.0 | 186.2 |
| `unanswered-sweep` | 13 | 13.5 | 18.9 | 175.7 |
| `topic-status-card` | 2 | 64.4 | 65.9 | 128.8 |
| `push-orphan-check` | 13 | 5.6 | 8.3 | 72.4 |

`archived-seats-tick` and `file-streams` ran across the window's end and are not
in this table. A job's last half second can be missing.

## 4. Tied and untied

| part, CPU-s/h (accounting) | 12-23 | 12-28 |
|---|---|---|
| tied to a cron line | 8,471 | 8,215 |
| not tied to any line | 21,418 | 22,300 |
| ... under `tmux: server` (agent seats) | 10,207 | 13,358 |
| ... `containerd-shim` | 3,298 | 3,690 |
| ... rooted at pid 1 as `bash`, `run`, `timeout`, `sudo`, `python3`, `jq`, `spool` | 2,465 | 4,132 |

The all-process sum is 8.48 cores against 12.33 busy: kernel threads, interrupts
and the lost ticks make the difference. cron.service's 5.32 cores also hold the
tmux server and the watchdogs, so they are not cron's cost.

**Quarter hours.** Accounted CPU of the jobs by the minute they started: 241 CPU-s
on :00, :15, :30 and :45 (n = 5), 236 on the other fifth minutes (n = 8), 126 on
all minutes but the quarters (n = 60). The peak is every five minutes, not every
quarter hour.

## 5. Top 5 by accounting, old beside new

| # | line | CPU-s/h 12-23 | CPU-s/h 12-28 | changed since |
|---|---|---|---|---|
| 1 | `review-go` | 763.5 | 1,141.7 | many changes; among them the lost GO check every 15 min (SPL-9514) |
| 2 | `unanswered-sweep` | 766.0 | 874.7 | one line (SPL-9594); the cause of the rise was not looked for |
| 3 | `desk-reconcile` | 465.8 | 769.9 | nothing for its cost; repaired here |
| 4 | `desk-reconcile-prd` | 667.8 | 736.0 | the same script |
| 5 | `spawn-place` | 787.1 | 697.8 | one read of the slow parts per run (SPL-9542) |

Of the old top 5, `topic-status-card` went from 2,010.2 to 605.8 (SPL-9496) and
`tenant-host-reserve` from 677.0 to 252.4 (SPL-9691).

## 6. The repair

`do_spl_dispatch_tick`, a step of every `desk-reconcile` tick, runs
`do_spl_dispatch_check`, which prints how many inbox messages of each dispatcher
someone must act on. The c-003 inbox held 12,417 files at 14:42Z.

| the count of one inbox | before | after |
|---|---|---|
| processes per tick | about 12,400 `jq` | 1 `python3` |
| CPU-s, exact | 89.4, 114.4, 113.0, 84.9, 77.1 (live ticks, mean 95.8) | 0.36 to 0.39 (n = 5, live inbox) |
| CPU-s, accounting | 31.5 (mean of 25 ticks) | 0.36 (n = 5) |

| line, accounting, CPU-s/h | before | of it the count | after (computed) |
|---|---|---|---|
| `desk-reconcile` | 769.9 | 446.2 (15 ticks) | 328.7 |
| `desk-reconcile-prd` | 736.0 | 279.7 (10 ticks) | 459.6 |

Exact, 25 counts in the window x 95.8 CPU-s = 2,208 CPU-s/h, 0.61 core, become
about 9. **"After" is computed**: before, minus the count, plus the new count.
The live lines run master, so they can be read again only after the landing.

What it does is unchanged: the same number (700 live messages and 15 odd files:
equal), the same period, nothing cached, so a new message counts on the next
tick. A reader that fails counts every file, as an unreadable file did before.
Guard: `csi-spl-orc/src/bash/tests/dispatch-setup-check.tst.sh`, section 7.

The inbox itself is not touched here; the count grows with it, at 0.03 ms a file.

## 7. Every line that ran in the window

Columns as on 12-23, plus the old CPU-s/h (`-`: not in the old table). Line
numbers are those of 12-28.

| # | line (user:crontab line, tag) | schedule | runs | CPU-s | CPU-s/h | share of 16 cores | CPU-s/h 12-23 |
|---|---|---|---|---|---|---|---|
| 1 | agent:1 `review-go` | `* * * * *` | 65 | 1238.3 | 1141.7 | 1.98 % | 763.5 |
| 2 | owner:1 `unanswered-sweep` | `* * * * *` | 65 | 948.7 | 874.7 | 1.52 % | 766.0 |
| 3 | agent:29 `desk-reconcile` | `*/3 * * * *` | 21 | 835.1 | 769.9 | 1.34 % | 465.8 |
| 4 | agent:4 `desk-reconcile-prd` | `1-59/5 * * * *` | 13 | 798.3 | 736.0 | 1.28 % | 667.8 |
| 5 | owner:61 `spawn-place` | `* * * * *` | 65 | 756.9 | 697.8 | 1.21 % | 787.1 |
| 6 | agent:18 `topic-status-card` | `*/5 * * * *` | 13 | 657.0 | 605.8 | 1.05 % | 2010.2 |
| 7 | agent:31 `archived-seats-tick` | `* * * * *` | 65 | 595.1 | 548.7 | 0.95 % | - |
| 8 | owner:30 `push-orphan-check` | `* * * * *` | 65 | 398.1 | 367.0 | 0.64 % | 250.8 |
| 9 | owner:49 `tenant-host-reserve` | `* * * * *` | 65 | 273.8 | 252.4 | 0.44 % | 677.0 |
| 10 | agent:2 `issue-close-landed` | `*/5 * * * *` | 13 | 203.1 | 187.2 | 0.33 % | 171.4 |
| 11 | owner:25 `done-claim-check` | `*/5 * * * *` | 13 | 189.3 | 174.5 | 0.30 % | 69.0 |
| 12 | agent:9 `paused-seats-free` | `* * * * *` | 65 | 157.3 | 145.1 | 0.25 % | 119.0 |
| 13 | owner:11 `gh-runner-cpu-budget` | `* * * * *` | 65 | 155.7 | 143.5 | 0.25 % | 59.1 |
| 14 | owner:20 `poll-ack` | `* * * * *` | 65 | 153.8 | 141.8 | 0.25 % | 102.1 |
| 15 | agent:17 `archived-seats-free` | `*/5 * * * *` | 13 | 112.2 | 103.5 | 0.18 % | 159.2 |
| 16 | owner:27 `lane-rotate` | `* * * * *` | 65 | 103.4 | 95.3 | 0.17 % | 131.8 |
| 17 | agent:3 `file-streams` | `* * * * *` | 65 | 95.5 | 88.0 | 0.15 % | 83.7 |
| 18 | owner:21 `agent-login-check` | `* * * * *` | 65 | 94.3 | 86.9 | 0.15 % | 90.5 |
| 19 | owner:3 `dispatch-rotate` | `15,45 * * * *` | 3 | 92.0 | 84.8 | 0.15 % | 61.0 |
| 20 | agent:26 `lane-rebase` | `* * * * *` | 65 | 72.6 | 66.9 | 0.12 % | 33.2 |
| 21 | agent:12 `lane-self-check` | `*/2 * * * *` | 32 | 70.8 | 65.2 | 0.11 % | 49.4 |
| 22 | owner:4 `box-stats` | `*/5 * * * *` | 13 | 70.4 | 64.9 | 0.11 % | 45.1 |
| 23 | owner:6 `spawn-remote` | `* * * * *` | 65 | 65.7 | 60.5 | 0.11 % | 46.0 |
| 24 | agent:24 `release-notes-lag-alarm` | `*/15 * * * *` | 5 | 65.6 | 60.5 | 0.10 % | 46.0 |
| 25 | agent:11 `token-burn` | `* * * * *` | 65 | 65.0 | 59.9 | 0.10 % | 51.1 |
| 26 | owner:47 `agent-identity-reconcile` | `* * * * *` | 65 | 54.8 | 50.5 | 0.09 % | 70.6 |
| 27 | owner:45 `dispatch-heal` | `1-59/3 * * * *` | 22 | 52.5 | 48.4 | 0.08 % | 41.4 |
| 28 | owner:55 `land-train` | `* * * * *` | 65 | 46.6 | 43.0 | 0.07 % | 38.3 |
| 29 | owner:22 `box-save-sessions` | `* * * * *` | 65 | 45.9 | 42.3 | 0.07 % | 40.0 |
| 30 | owner:9 `wd-start` | `* * * * *` | 65 | 41.4 | 38.2 | 0.07 % | 44.2 |
| 31 | agent:19 `weekly-limit-alert` | `*/5 * * * *` | 13 | 35.1 | 32.4 | 0.06 % | 33.7 |
| 32 | owner:43 `uplink-probe` | `* * * * *` | 65 | 34.3 | 31.7 | 0.05 % | 29.4 |
| 33 | owner:2 `orch-rotate` | `5 * * * *` | 1 | 30.4 | 28.0 | 0.05 % | 1.7 |
| 34 | owner:24 `ci-red-note` | `*/10 * * * *` | 6 | 29.8 | 27.5 | 0.05 % | 31.8 |
| 35 | agent:21 `box-link-watch` | `* * * * *` | 65 | 28.5 | 26.3 | 0.05 % | 27.1 |
| 36 | owner:5 `go-cache-prune` | `*/5 * * * *` | 13 | 26.5 | 24.5 | 0.04 % | 18.6 |
| 37 | owner:48 `box-proc-sample` | `*/5 * * * *` | 13 | 20.9 | 19.3 | 0.03 % | 17.4 |
| 38 | owner:36 `rel-external-api` | `* * * * *` | 65 | 19.0 | 17.5 | 0.03 % | 18.7 |
| 39 | agent:20 `fleet-stopped-alarm` | `*/5 * * * *` | 13 | 17.5 | 16.2 | 0.03 % | 14.0 |
| 40 | agent:27 `auth-replicator` | `*/5 * * * *` | 13 | 15.3 | 14.1 | 0.02 % | 13.0 |
| 41 | owner:26 `fx-rates-fetch` | `37 16 * * *` | 1 | 12.8 | 11.8 | 0.02 % | - |
| 42 | owner:38 `rel-orphan-process` | `11,41 * * * *` | 2 | 12.2 | 11.3 | 0.02 % | 9.1 |
| 43 | owner:15 `spawn-fill` | `*/10 * * * *` | 6 | 9.8 | 9.1 | 0.02 % | 8.8 |
| 44 | owner:31 `rel-box-beat` | `* * * * *` | 65 | 9.6 | 8.9 | 0.02 % | 10.4 |
| 45 | owner:41 `rel-tmux-health` | `* * * * *` | 65 | 9.6 | 8.8 | 0.02 % | 10.8 |
| 46 | owner:37 `rel-gh-runner` | `3,18,33,48 * * * *` | 4 | 7.6 | 7.0 | 0.01 % | 3.1 |
| 47 | agent:28 `auth-replica-pub` | `*/5 * * * *` | 13 | 7.3 | 6.8 | 0.01 % | - |
| 48 | owner:56 `claude-account-moves` | `2-59/5 * * * *` | 13 | 7.1 | 6.6 | 0.01 % | 6.4 |
| 49 | owner:12 `box-restart` | `*/5 * * * *` | 13 | 7.1 | 6.5 | 0.01 % | 7.4 |
| 50 | agent:16 `review-verify` | `*/5 * * * *` | 13 | 5.9 | 5.4 | 0.01 % | 5.3 |
| 51 | owner:54 `main-checkout-ff` | `*/5 * * * *` | 13 | 5.8 | 5.4 | 0.01 % | 4.9 |
| 52 | owner:28 `login2-sync` | `*/5 * * * *` | 13 | 5.8 | 5.4 | 0.01 % | 5.4 |
| 53 | owner:62 `discussion-over-limit` | `*/5 * * * *` | 13 | 5.6 | 5.1 | 0.01 % | - |
| 54 | owner:50 `channel-move-pickup` | `*/5 * * * *` | 13 | 5.5 | 5.0 | 0.01 % | 4.8 |
| 55 | owner:34 `rel-cron-snitch` | `*/5 * * * *` | 13 | 4.4 | 4.0 | 0.01 % | 4.4 |
| 56 | owner:19 `agent-id-reap` | `*/15 * * * *` | 5 | 3.7 | 3.4 | 0.01 % | 2.4 |
| 57 | owner:46 `gc` | `* * * * *` | 65 | 2.8 | 2.5 | 0.00 % | 4.4 |
| 58 | owner:42 `restore-drill-red-note` | `7,37 * * * *` | 2 | 2.6 | 2.4 | 0.00 % | 2.8 |
| 59 | agent:10 `prompts-sys-export` | `37 * * * *` | 1 | 2.4 | 2.2 | 0.00 % | 107.9 |
| 60 | agent:6 `tmp-scratch-sweep` | `17 * * * *` | 2 | 2.3 | 2.1 | 0.00 % | 0.9 |
| 61 | agent:23 `reflection` | `*/15 * * * *` | 5 | 2.2 | 2.0 | 0.00 % | 1.6 |
| 62 | agent:22 `zombie-topics` | `*/15 * * * *` | 5 | 2.2 | 2.0 | 0.00 % | 1.6 |
| 63 | owner:35 `rel-docker-prune` | `29 * * * *` | 1 | 2.1 | 2.0 | 0.00 % | 0.8 |
| 64 | owner:33 `rel-clock-sync` | `*/5 * * * *` | 13 | 2.0 | 1.9 | 0.00 % | 1.8 |
| 65 | owner:40 `rel-systemd-unit` | `*/5 * * * *` | 13 | 1.6 | 1.5 | 0.00 % | 3.2 |
| 66 | owner:7 `disk-headroom` | `7-59/15 * * * *` | 4 | 1.2 | 1.1 | 0.00 % | 1.4 |
| 67 | agent:14 `qas-ci-accept` | `23 * * * *` | 1 | 1.1 | 1.0 | 0.00 % | 0.8 |
| 68 | agent:15 `owner-digest` | `7 * * * *` | 1 | 0.9 | 0.8 | 0.00 % | 1.0 |
| 69 | owner:52 `agy-cred-sync` | `* * * * *` | 65 | 0.5 | 0.5 | 0.00 % | 3.1 |
| 70 | owner:60 `grok-cred-sync` | `* * * * *` | 65 | 0.5 | 0.5 | 0.00 % | 0.3 |
| 71 | agent:8 `orch-prompt-tick` | `13 */2 * * *` | 1 | 0.3 | 0.3 | 0.00 % | - |
| 72 | owner:58 `box-disk-sweep` | `11-59/15 * * * *` | 4 | 0.1 | 0.1 | 0.00 % | 110.2 |
| 73 | root sysstat | - | 7 | 0.0 | 0.0 | 0.00 % | 0.3 |
| 74 | root cron.hourly | - | 2 | 0.0 | 0.0 | 0.00 % | 0.1 |
| 75 | owner:16 `security-round` | `30 * * * *` | 1 | 0.0 | 0.0 | 0.00 % | 0.0 |

`box-disk-sweep` skipped its sweep in this window; a run that sweeps cost 294 CPU-s
(section 3, n = 1).
