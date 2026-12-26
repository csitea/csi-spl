# sat cron CPU per crontab line, 2026-12-23 (SPL-8973)

Read-only measurement for spec 206 (delivery throughput), lane c-673, issue
SPL-8973, decision of the orchestrator, msg 5af69a11, on c-001@sat msg 80733e80. No crontab was
edited, no cron line paused, no process stopped.

## 1. Result in one paragraph

Over 64.2 min (n = 2111 cron runs of 70 lines), cron lines on sat used
**9069 CPU-s, that is 8471 CPU-s/h = 2.35 of the 16 cores** (14.7 % of the box).
The box was 12.4 cores busy on average, so cron is about one fifth of the load;
the rest is agent seats under tmux, containers and Chrome (section 5). Five
lines take 59 % of cron's CPU: `topic-status-card` alone is 2010 CPU-s/h
(0.56 core). It hit its own `timeout 240` on **every** run in the window
(15 of 15 `rc=124` in its cron.log), so it runs 4 of every 5 minutes.

## 2. Window, version, n

| item | value |
|---|---|
| box | sat, 16 cores (`nproc`) |
| window 1 | 2026-12-22T23:04:49Z .. 23:48:02Z (2593 s; ended early: the hourly lane rotation stopped the sampler, which turned accounting off on SIGTERM) |
| window 2 | 2026-12-22T23:49:41Z .. 2026-12-23T00:10:42Z (1261 s) |
| total | 3854 s = 64.2 min; the per-hour numbers are CPU-s x 3600 / 3854 |
| n | 2111 cron job starts (journal `CRON[pid]: (user) CMD`), 4.8 M process records |
| crontabs | owner (cnf `box_owner_user`) 59 lines, agent (cnf `box_agent_user`) 29 lines (copies at 23:03Z, unchanged at 00:10Z: `crontab -l` cmp), no root crontab; root lines from `/etc/crontab` and `/etc/cron.d/{sysstat,e2scrub_all}` |
| code version | the cron lines run `/opt/csi/csi-spl` and `/opt/csi/csi-spl-desk-cron` (the latter re-checks out origin/master every minute); origin/master moved 7f0833bf4a -> 76124c21a7 during the window |

## 3. Method and why

BSD process accounting (kernel `acct(2)`, v3 records) for the window, plus
`/proc/<pid>/stat` snapshots at the start, every 5 s (first-seen parent of each
pid) and at the end. Run as root by a 40-line sampler, read-only apart from its
own accounting file.

- Why acct: it has one record per process at exit, with user+sys time and the
  parent pid, so a 1-second `git` or `jq` child is not missed. A /proc sampler
  misses short children, which are most of what these cron lines spawn. The
  existing `cron-no-stack.sh` wrappers log only start and stop, not CPU.
- Attribution: each process walks up its parents (acct ppid, else the
  first-seen ppid) to a child of the cron daemon. Its pid is matched to the
  journal line `CRON[pid]: (user) CMD (<command>)`, and that command to the
  crontab line by exact text.
- In-window CPU only: a process alive at the start counts its end (or exit)
  value minus its start value. A process alive at the end counts up to the end.
- Cross-check: the cron daemon's own reaped-children counter (`cutime+cstime`
  of the cron pid) rose 13004 s in the window. That counter includes the
  lifetime CPU of children reaped in the window and nothing from children still
  running, so it is a cross-check, not the truth.

## 4. Controls

| control | expected | measured |
|---|---|---|
| cheap: owner:61 `grok-cred-sync`, every minute (sat has no `SPOOL_LOGIN_PEERS` in box.env, so it does nothing) | ~0 | 0.3 CPU-s/h over 65 runs |
| cheap: root `/etc/cron.d/sysstat` `debian-sa1 1 1` (one sample) | ~0 | 0.3 CPU-s/h over 7 runs |
| heavy: agent:20 `topic-status-card` (timeout 240, every 5 min) | clearly higher | 2010 CPU-s/h over 14 runs |

The method tells lines apart: the controls are almost four orders of magnitude apart.

## 5. Residual (CPU not tied to a line)

| part | CPU-s in 64.2 min | cores |
|---|---|---|
| all processes, in-window | 31999 | 8.30 (1) |
| tied to a cron line | 9069 | 2.35 |
| not tied to any line | 22929 | 5.95 |
| ... of it under `tmux: server` (agent seats) | 10927 | 2.84 |
| ... `chrome` | 4215 | 1.09 |
| ... `containerd-shim` | 3531 | 0.92 |
| ... rooted at pid 1 as `bash` / `run` / `timeout` / `spool` / `sudo` / `jq` (2) | 2639 | 0.68 |
| ... `kthreadd`, `dockerd`, `systemd`, `sshd`, others | 1617 | 0.42 |
| cron daemon counter minus tied (3) | 3935 | 1.02 |

(1) Lower than the 12.4 busy cores from `/proc/stat`, which also counts
kernel, irq and softirq time and the CPU of processes that started before the
window and are still running without a record. (2) These are the likely
untied cron CPU: a job that backgrounds or double-forks a child that reaches
pid 1 before the first 5-second snapshot loses its cron parent. (3) An upper
bound for that same untied cron CPU, see section 3. So cron's true share lies
between 2.35 cores (tied) and about 3.0..3.4 cores (tied plus the pid-1 orphans,
or the daemon counter). The 3.78 cores of c-001@sat 80733e80 came from the
daemon counter over a different period. Read it as the upper bound, not as
"cores nobody can tie".

## 6. Top 5 (59 % of the tied cron CPU)

| # | line | CPU-s/h | the code it runs | one line |
|---|---|---|---|---|
| 1 | agent:20 `topic-status-card` `*/5` | 2010 | `csi-spl-orc/src/bash/scripts/topic-status-card-cron.sh:27` -> `card_main`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/topic-status-card.sh:510` | every run in the window hit `timeout 240` (15 of 15 rc=124): find what makes one tick take more than 4 min |
| 2 | owner:54 `spawn-place` `* * * * *` | 787 | `do_spl_spawn_place`, `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh:374` | each tick re-reads the whole queue while the PRIO-01 barrier holds 50 rows: skip the tick when the queue has not changed |
| 3 | owner:1 `unanswered-sweep` `* * * * *` | 766 | `unanswered-sweep-cron.sh:56` -> `do_spl_unanswered_sweep`, `csi-spl-orc/src/bash/run/spl-unanswered-sweep.func.sh:141` | a full sweep plus the seat alarm every minute against prd: measure whether every 2..5 min keeps the SLA |
| 4 | agent:1 `review-go` `* * * * *` | 764 | `do_spl_review_go`, `csi-spl-orc/src/bash/run/spl-review-go.func.sh:284` | 94 of its last 98 logged ticks sent 0 GOs: run it only when a new verdict arrives |
| 5 | owner:49 `tenant-host-reserve` `* * * * *` | 677 | `do_spl_tenant_host_reserve`, `csi-spl-orc/src/bash/run/spl-tenant-host-reserve.func.sh:50` | starts gcloud for dev and prd every minute: a longer period or a cached listing |

Next after them: agent:6 `desk-reconcile-prd` 668 and agent:4
`desk-reconcile` 466 (`csi-spl-orc/src/bash/scripts/desk-reconcile-cron.sh`).
The seven lines together are 6136 CPU-s/h, 1.70 cores, 72 % of tied cron CPU.

## 7. Every line that ran in the window

Line = `<user>:<crontab line number>`, owner = cnf `box_owner_user`, agent = cnf `box_agent_user`. Sorted by CPU. Runs = cron starts in the 64.2 min. Share = CPU-s / window / 16 cores.

| # | line (user:crontab line, tag) | schedule | runs | CPU-s | CPU-s/h | share of 16 cores |
|---|---|---|---|---|---|---|
| 1 | agent:20 `topic-status-card` | `*/5 * * * *` | 14 | 2152.1 | 2010.2 | 3.49 % |
| 2 | owner:54 `spawn-place` | `* * * * *` | 65 | 842.6 | 787.1 | 1.37 % |
| 3 | owner:1 `unanswered-sweep` | `* * * * *` | 65 | 820.1 | 766.0 | 1.33 % |
| 4 | agent:1 `review-go` | `* * * * *` | 65 | 817.4 | 763.5 | 1.33 % |
| 5 | owner:49 `tenant-host-reserve` | `* * * * *` | 65 | 724.8 | 677.0 | 1.18 % |
| 6 | agent:6 `desk-reconcile-prd` | `1-59/5 * * * *` | 13 | 715.0 | 667.8 | 1.16 % |
| 7 | agent:4 `desk-reconcile` | `*/3 * * * *` | 22 | 498.7 | 465.8 | 0.81 % |
| 8 | owner:30 `push-orphan-check` | `* * * * *` | 65 | 268.5 | 250.8 | 0.44 % |
| 9 | agent:2 `issue-close-landed` | `*/5 * * * *` | 14 | 183.5 | 171.4 | 0.30 % |
| 10 | agent:19 `archived-seats-free` | `*/5 * * * *` | 14 | 170.4 | 159.2 | 0.28 % |
| 11 | owner:27 `lane-rotate` | `* * * * *` | 65 | 141.1 | 131.8 | 0.23 % |
| 12 | agent:11 `paused-seats-free` | `* * * * *` | 65 | 127.4 | 119.0 | 0.21 % |
| 13 | owner:59 `box-disk-sweep` | `11-59/15 * * * *` | 4 | 118.0 | 110.2 | 0.19 % |
| 14 | agent:12 `prompts-sys-export` | `37 * * * *` | 1 | 115.6 | 107.9 | 0.19 % |
| 15 | owner:20 `poll-ack` | `* * * * *` | 65 | 109.3 | 102.1 | 0.18 % |
| 16 | owner:21 `agent-login-check` | `* * * * *` | 65 | 96.9 | 90.5 | 0.16 % |
| 17 | agent:3 `file-streams` | `* * * * *` | 65 | 89.7 | 83.7 | 0.15 % |
| 18 | owner:47 `agent-identity-reconcile` | `* * * * *` | 65 | 75.6 | 70.6 | 0.12 % |
| 19 | owner:25 `done-claim-check` | `*/5 * * * *` | 14 | 73.9 | 69.0 | 0.12 % |
| 20 | owner:3 `dispatch-rotate` | `15,45 * * * *` | 2 | 65.3 | 61.0 | 0.11 % |
| 21 | owner:11 `gh-runner-cpu-budget` | `* * * * *` | 65 | 63.2 | 59.1 | 0.10 % |
| 22 | agent:13 `token-burn` | `* * * * *` | 65 | 54.7 | 51.1 | 0.09 % |
| 23 | agent:14 `lane-self-check` | `*/2 * * * *` | 33 | 52.9 | 49.4 | 0.09 % |
| 24 | agent:26 `release-notes-lag-alarm` | `*/15 * * * *` | 4 | 49.3 | 46.0 | 0.08 % |
| 25 | owner:6 `spawn-remote` | `* * * * *` | 65 | 49.3 | 46.0 | 0.08 % |
| 26 | owner:4 `box-stats` | `*/5 * * * *` | 14 | 48.3 | 45.1 | 0.08 % |
| 27 | owner:9 `wd-start` | `* * * * *` | 65 | 47.3 | 44.2 | 0.08 % |
| 28 | owner:45 `dispatch-heal` | `1-59/3 * * * *` | 21 | 44.4 | 41.4 | 0.07 % |
| 29 | owner:22 `box-save-sessions` | `* * * * *` | 65 | 42.8 | 40.0 | 0.07 % |
| 30 | owner:56 `land-train` | `* * * * *` | 65 | 41.0 | 38.3 | 0.07 % |
| 31 | agent:21 `weekly-limit-alert` | `*/5 * * * *` | 14 | 36.1 | 33.7 | 0.06 % |
| 32 | agent:28 `lane-rebase` | `* * * * *` | 65 | 35.5 | 33.2 | 0.06 % |
| 33 | owner:24 `ci-red-note` | `*/10 * * * *` | 7 | 34.0 | 31.8 | 0.06 % |
| 34 | owner:43 `uplink-probe` | `* * * * *` | 65 | 31.4 | 29.4 | 0.05 % |
| 35 | agent:23 `box-link-watch` | `* * * * *` | 65 | 29.0 | 27.1 | 0.05 % |
| 36 | owner:36 `rel-external-api` | `* * * * *` | 65 | 20.0 | 18.7 | 0.03 % |
| 37 | owner:5 `go-cache-prune` | `*/5 * * * *` | 14 | 19.9 | 18.6 | 0.03 % |
| 38 | owner:48 `box-proc-sample` | `*/5 * * * *` | 14 | 18.6 | 17.4 | 0.03 % |
| 39 | agent:22 `fleet-stopped-alarm` | `*/5 * * * *` | 14 | 15.0 | 14.0 | 0.02 % |
| 40 | agent:29 `auth-replicator` | `*/5 * * * *` | 14 | 13.9 | 13.0 | 0.02 % |
| 41 | owner:41 `rel-tmux-health` | `* * * * *` | 65 | 11.5 | 10.8 | 0.02 % |
| 42 | owner:31 `rel-box-beat` | `* * * * *` | 65 | 11.2 | 10.4 | 0.02 % |
| 43 | owner:38 `rel-orphan-process` | `11,41 * * * *` | 2 | 9.7 | 9.1 | 0.02 % |
| 44 | owner:15 `spawn-fill` | `*/10 * * * *` | 7 | 9.4 | 8.8 | 0.02 % |
| 45 | owner:12 `box-restart` | `*/5 * * * *` | 14 | 7.9 | 7.4 | 0.01 % |
| 46 | owner:57 `claude-account-moves` | `2-59/5 * * * *` | 13 | 6.9 | 6.4 | 0.01 % |
| 47 | owner:28 `login2-sync` | `*/5 * * * *` | 14 | 5.8 | 5.4 | 0.01 % |
| 48 | agent:18 `review-verify` | `*/5 * * * *` | 14 | 5.6 | 5.3 | 0.01 % |
| 49 | owner:55 `main-checkout-ff` | `*/5 * * * *` | 14 | 5.2 | 4.9 | 0.01 % |
| 50 | owner:50 `channel-move-pickup` | `*/5 * * * *` | 14 | 5.2 | 4.8 | 0.01 % |
| 51 | owner:46 `gc` | `* * * * *` | 65 | 4.7 | 4.4 | 0.01 % |
| 52 | owner:34 `rel-cron-snitch` | `*/5 * * * *` | 14 | 4.7 | 4.4 | 0.01 % |
| 53 | owner:40 `rel-systemd-unit` | `*/5 * * * *` | 14 | 3.4 | 3.2 | 0.01 % |
| 54 | owner:52 `agy-cred-sync` | `* * * * *` | 65 | 3.4 | 3.1 | 0.01 % |
| 55 | owner:37 `rel-gh-runner` | `3,18,33,48 * * * *` | 4 | 3.3 | 3.1 | 0.01 % |
| 56 | owner:42 `restore-drill-red-note` | `7,37 * * * *` | 3 | 3.0 | 2.8 | 0.00 % |
| 57 | owner:19 `agent-id-reap` | `*/15 * * * *` | 4 | 2.6 | 2.4 | 0.00 % |
| 58 | owner:33 `rel-clock-sync` | `*/5 * * * *` | 14 | 1.9 | 1.8 | 0.00 % |
| 59 | owner:2 `orch-rotate` | `5 * * * *` | 2 | 1.8 | 1.7 | 0.00 % |
| 60 | agent:25 `reflection` | `*/15 * * * *` | 4 | 1.7 | 1.6 | 0.00 % |
| 61 | agent:24 `zombie-topics` | `*/15 * * * *` | 4 | 1.7 | 1.6 | 0.00 % |
| 62 | owner:7 `disk-headroom` | `7-59/15 * * * *` | 5 | 1.5 | 1.4 | 0.00 % |
| 63 | agent:17 `owner-digest` | `7 * * * *` | 2 | 1.1 | 1.0 | 0.00 % |
| 64 | agent:8 `tmp-scratch-sweep` | `17 * * * *` | 1 | 1.0 | 0.9 | 0.00 % |
| 65 | owner:35 `rel-docker-prune` | `29 * * * *` | 1 | 0.9 | 0.8 | 0.00 % |
| 66 | agent:16 `qas-ci-accept` | `23 * * * *` | 1 | 0.8 | 0.8 | 0.00 % |
| 67 | root /etc/cron.d/sysstat:6 `command -v debian-sa1 > /dev/null && deb` | `5-55/10 * * * *` | 7 | 0.3 | 0.3 | 0.00 % |
| 68 | owner:61 `grok-cred-sync` | `* * * * *` | 65 | 0.3 | 0.3 | 0.00 % |
| 69 | root /etc/crontab:18 `cd / && run-parts --report /etc/cron.hou` | `17 * * * *` | 1 | 0.1 | 0.1 | 0.00 % |
| 70 | owner:16 `security-round` | `30 * * * *` | 1 | 0.0 | 0.0 | 0.00 % |

Lines that did not run in the window (daily, weekly or `@reboot`, so 0 here):
owner 8, 10, 13, 14, 17, 18, 23, 26, 29, 32, 39, 44, 51, 53, 58, 60; agent 5, 7, 9, 10,
15, 27. owner:16 (`security-round`) started once and exited at its date test.

## 8. Reproduce

The sampler and the parser are not committed: this lane's brief allows one file.
To repeat: as root, start `acct(2)` on a file, snapshot `/proc/*/stat` at the
start, every 5 s and at the end, then stop accounting. For each v3 record,
walk the ppids to a child of the cron pid and match its pid to `journalctl -t
CRON` `CMD` lines. The raw accounting files hold every user's process names
and were deleted after this file was written.

## 9. 2026-12-27: row 5, `tenant-host-reserve`, holds its DB login (SPL-9691)

One dry tick (`do_spl_tenant_host_reserve`, DRY_RUN=1, nothing to reserve)
traced per tool on a 16-core desk box other than sat, the master box
overridden for the read only; the CPU is user+sys of each tool's process tree, from PATH shims around it. Before
(origin/master c5ce75b762, n = 3): 6.05 CPU-s and 10.7 s per tick, of it
gcloud 3.60 CPU-s in 8 starts (per env: `auth list`, `auth
activate-service-account`, `secrets versions access`, `auth
print-access-token`), yq 1.36 in 24, docker 0.30 in 10 (the Cloud SQL proxy;
the container's own CPU is not counted), psql 0.05 in 2. After (n = 3 warm
ticks): 3.04 CPU-s and 5.8 s, no gcloud; yq 1.80, docker 0.36, psql 0.06 as
before. The env's DSN and access token are read once as its SA and held
`RESERVE_CACHE_TTL` seconds (default 1800, at most 3000; 0 holds and uses none)
in memory only: a mode 600 file in a 0700 directory of the job's user in
`/dev/shm`, not in the state directory, which the box backup packs. Where that
directory cannot be had safely, nothing is held and each tick reads the login
as before; a failed read or write on a held login drops
it, reads it again and runs once more in the same tick, so a new row is still
reserved minutes after the create. The warm ticks were measured with the login
still in the state directory and not repeated after it moved. Guard:
`csi-spl-orc/src/bash/tests/tenant-host-reserve.tst.sh` section 11 (10 idle
ticks: 2 secret reads on the change, 20 on c5ce75b762). Not measured: sat
itself (the measuring box has no cloud-sql-proxy binary, so it runs the proxy in
docker), and the cold tick every 30 minutes, which costs what every tick cost
before.
