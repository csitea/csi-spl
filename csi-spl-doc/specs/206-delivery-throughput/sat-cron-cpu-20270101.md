# sat cron CPU per crontab line, 2027-01-01 (SPL-10329)

The third measurement, after [2026-12-23](sat-cron-cpu-20261223.md) and
[2026-12-28](sat-cron-cpu-20261228.md), and one repair. No crontab was edited,
no cron line paused, slowed or stopped.

## 1. Result

- Counted exactly, all cron lines used **3.66 of 16 cores**; the box was 10.2
  cores busy. By process accounting it is 2.57 cores (2.28 on 12-28): accounting
  drops what a process uses below 10 ms. The exact count on 12-28 covered 13 min
  and eight lines, so a growth of cron as a whole is not proven.
- No line dominates. Five take 1.59 cores: `review-go`, `spawn-place`,
  `archived-seats-tick`, `desk-reconcile-prd`, `ci-red-note`.
- Repaired: `archived-seats-tick`, 14.8 to 3.4 CPU-s a run, **0.19 core less**.

## 2. Window and method

2027-01-01T04:57:52Z, 1,500 s, sat, 16 cores. Code: the desk and the
main checkout, which follow master (bd9430a3af at the start). 844 job trees seen.

- **Exact**: every 0.5 s the own and reaped-children CPU of each job's process
  tree, its highest value kept (12-28, section 3). A job's last half second can
  be missing, a job under 0.5 s too.
- **Accounting**: as on 12-23. That it was off before the window is inferred: no
  tool for it on the box, no growing file found in a search that was cut short. A
  stop hook turned it off; the file no longer grew.

## 3. The repair: `archived-seats-tick`

Six times a minute the job started two whole actions, 1.2 to 1.4 CPU-s each. Each
asks the hub one question, which lanes here belong to an archived discussion or
issue, and as a rule the answer is an empty list. Now the first tick of a run does
that and leaves its two hub calls as a small script; the next ones, at most five
in a row, make only these calls. Two empty lists end the tick. Anything else (a
lane, a failed or an odd answer) starts both actions in the same tick.

Old and new side by side, 05:35:44Z, one run a minute each, same sampler, load 8 to
13. The real hub reads and the real actions as dry runs, each side on a spool root
of its own, so not the live job:

| script | whole runs | CPU-s a run, mean (range) | CPU-s/h | core |
|---|---|---|---|---|
| before | 9 | 14.8 (13.7 to 21.1) | 889 | 0.247 |
| after | 9 | 3.4 (3.1 to 4.6) | 205 | 0.057 |

The live job took 16.8 CPU-s a run in the window, on a busier box. It runs master, so
its own "after" can be read only once this has landed. While the hub names a lane of
this box, each tick costs what it did before.

Guard: `csi-spl-orc/src/bash/tests/archived-seats-tick-cron.tst.sh`, cases k to p.
They count started actions: 2 a minute, 12 before.

## 4. Seen, not repaired here

- `review-go`: `spl_review_pair_lines` reads the holder's whole mail (about 83,000
  files) once per pair still `open` in `review-pairs.tsv`, each tick. Three are open
  since 12-17, 12-18 and 12-29: 225 CPU-s in the window, 0.15 core.
- `accepted-close`: `_spl_accepted_close_mail` parses every mail of the three role
  seats each tick, also mail older than the seat: 304 of its 342 CPU-s.
- `uplink-probe` (44 CPU-s/h) and `rel-external-api` (28) are cheap.

## 5. Every line that ran in the window

Runs: the job trees seen. The last column is process accounting, CPU-s/h.

| # | line | schedule | runs | CPU-s/h, exact | CPU-s a run, mean | max | accounting |
|---|---|---|---|---|---|---|---|
| 1 | `review-go` | `* * * * *` | 17 | 1627.9 | 39.9 | 273.6 | 1356.2 |
| 2 | `spawn-place` | `* * * * *` | 25 | 1213.6 | 20.2 | 31.9 | 680.2 |
| 3 | `archived-seats-tick` | `* * * * *` | 26 | 1046.6 | 16.8 | 45.1 | 511.3 |
| 4 | `desk-reconcile-prd` | `1-59/5 * * * *` | 5 | 934.7 | 77.9 | 110.9 | 490.2 |
| 5 | `ci-red-note` | `*/10 * * * *` | 3 | 900.0 | 125.0 | 357.4 | 450.6 |
| 6 | `unanswered-sweep` | `* * * * *` | 25 | 842.1 | 14.0 | 20.3 | 770.7 |
| 7 | `accepted-close` | `* * * * *` | 25 | 822.0 | 13.7 | 21.2 | 834.8 |
| 8 | `topic-status-card` | `3-59/5 * * * *` | 5 | 749.7 | 62.5 | 68.9 | 516.3 |
| 9 | `desk-reconcile` | `*/3 * * * *` | 8 | 647.5 | 33.7 | 48.5 | 439.7 |
| 10 | `spawn-remote` | `* * * * *` | 25 | 373.8 | 6.2 | 16.8 | 90.7 |
| 11 | `push-orphan-check` | `* * * * *` | 22 | 337.3 | 6.4 | 8.7 | 367.9 |
| 12 | `tenant-host-reserve` | `* * * * *` | 25 | 306.6 | 5.1 | 11.2 | 250.8 |
| 13 | `gh-runner-cpu-budget` | `* * * * *` | 25 | 278.6 | 4.6 | 77.8 | 262.0 |
| 14 | `issue-close-landed` | `1-59/5 * * * *` | 5 | 248.8 | 20.7 | 28.0 | 193.8 |
| 15 | `poll-ack` | `* * * * *` | 25 | 220.2 | 3.7 | 5.7 | 175.1 |
| 16 | `agent-login-check` | `* * * * *` | 25 | 193.4 | 3.2 | 7.4 | 80.8 |
| 17 | `lane-rotate` | `* * * * *` | 22 | 175.7 | 3.3 | 4.5 | 80.3 |
| 18 | `file-streams` | `* * * * *` | 9 | 147.8 | 6.8 | 61.5 | 81.7 |
| 19 | `dispatch-rotate` | `15,45 * * * *` | 1 | 145.8 | 60.8 | 60.8 | 96.4 |
| 20 | `paused-seats-free` | `* * * * *` | 22 | 138.3 | 2.6 | 3.5 | 121.4 |
| 21 | `box-stats` | `*/5 * * * *` | 5 | 135.3 | 11.3 | 22.9 | 105.5 |
| 22 | `done-claim-check` | `2-59/5 * * * *` | 5 | 118.1 | 9.8 | 15.6 | 99.1 |
| 23 | `go-cache-prune` | `*/5 * * * *` | 5 | 113.9 | 9.5 | 39.1 | 47.9 |
| 24 | `lane-self-check` | `*/2 * * * *` | 13 | 104.7 | 3.4 | 5.0 | 60.3 |
| 25 | `token-burn` | `* * * * *` | 22 | 94.6 | 1.8 | 2.8 | 79.8 |
| 26 | `archived-seats-free` | `3-59/5 * * * *` | 5 | 92.2 | 7.7 | 9.8 | 80.2 |
| 27 | `release-notes-lag-alarm` | `*/15 * * * *` | 2 | 86.5 | 18.0 | 18.4 | 80.5 |
| 28 | `auth-replicator` | `*/5 * * * *` | 5 | 67.5 | 5.6 | 9.2 | 27.2 |
| 29 | `wd-start` | `* * * * *` | 25 | 64.3 | 1.1 | 1.6 | 45.6 |
| 30 | `lane-rebase` | `* * * * *` | 22 | 63.0 | 1.2 | 13.9 | 37.8 |
| 31 | `brief-fetch` | `* * * * *` | 22 | 61.4 | 1.2 | 1.6 | 34.8 |
| 32 | `issue-next-part` | `11,41 * * * *` | 1 | 61.0 | 25.4 | 25.4 | 57.9 |
| 33 | `dispatch-heal` | `1-59/3 * * * *` | 9 | 61.0 | 2.8 | 4.3 | 44.6 |
| 34 | `weekly-limit-alert` | `4-59/5 * * * *` | 5 | 60.1 | 5.0 | 6.2 | 48.1 |
| 35 | `scheduled-prompts` | `* * * * *` | 25 | 58.8 | 1.0 | 2.6 | 47.6 |
| 36 | `fleet-stopped-alarm` | `4-59/5 * * * *` | 5 | 55.4 | 4.6 | 5.7 | 36.3 |
| 37 | `agent-identity-reconcile` | `* * * * *` | 25 | 48.2 | 0.8 | 1.2 | 48.9 |
| 38 | `msg-unreadable` | `17 7 * * *` | 1 | 47.6 | 19.9 | 19.9 | 43.0 |
| 39 | `land-train` | `* * * * *` | 22 | 46.9 | 0.9 | 1.2 | 40.4 |
| 40 | `uplink-probe` | `* * * * *` | 25 | 43.9 | 0.7 | 1.1 | 35.7 |
| 41 | `cpu-guard` | `* * * * *` | 6 | 42.0 | 2.9 | 10.2 | 29.5 |
| 42 | `box-disk-sweep` | `11-59/15 * * * *` | 1 | 29.6 | 12.3 | 12.3 | 17.6 |
| 43 | `rel-external-api` | `* * * * *` | 22 | 28.4 | 0.5 | 0.8 | 35.3 |
| 44 | `box-save-sessions` | `* * * * *` | 22 | 28.3 | 0.5 | 0.9 | 27.2 |
| 45 | `box-proc-sample` | `*/5 * * * *` | 5 | 22.8 | 1.9 | 2.4 | 16.8 |
| 46 | `box-link-watch` | `* * * * *` | 22 | 20.5 | 0.4 | 0.7 | 21.7 |
| 47 | `spawn-fill` | `*/10 * * * *` | 3 | 19.6 | 2.7 | 3.6 | 10.9 |
| 48 | `rel-orphan-process` | `11,41 * * * *` | 1 | 14.9 | 6.2 | 6.2 | 15.4 |
| 49 | `rel-gh-runner` | `3,18,33,48 * * * *` | 2 | 14.0 | 2.9 | 3.0 | 12.6 |
| 50 | `rel-box-beat` | `* * * * *` | 25 | 12.5 | 0.2 | 0.4 | 8.4 |
| 51 | `rel-tmux-health` | `* * * * *` | 22 | 9.9 | 0.2 | 0.4 | 7.8 |
| 52 | `auth-replica-pub` | `*/5 * * * *` | 5 | 9.2 | 0.8 | 1.0 | 6.5 |
| 53 | `claude-account-moves` | `2-59/5 * * * *` | 5 | 8.8 | 0.7 | 1.0 | 5.7 |
| 54 | `main-checkout-ff` | `4-59/5 * * * *` | 5 | 7.7 | 0.6 | 1.3 | 5.4 |
| 55 | `tmp-scratch-sweep` | `17 * * * *` | 1 | 6.7 | 2.8 | 2.8 | 2.9 |
| 56 | `box-restart` | `*/5 * * * *` | 5 | 6.5 | 0.5 | 0.7 | 6.6 |
| 57 | `agent-id-reap` | `*/15 * * * *` | 2 | 6.5 | 1.4 | 1.4 | 5.5 |
| 58 | `rel-cron-snitch` | `*/5 * * * *` | 5 | 6.0 | 0.5 | 0.7 | 5.0 |
| 59 | `login2-sync` | `1-59/5 * * * *` | 5 | 5.9 | 0.5 | 0.6 | 5.1 |
| 60 | `discussion-over-limit` | `2-59/5 * * * *` | 5 | 5.8 | 0.5 | 0.6 | 4.8 |
| 61 | `channel-move-pickup` | `*/5 * * * *` | 5 | 4.9 | 0.4 | 0.5 | 4.9 |
| 62 | `asks-auto-close` | `3-59/5 * * * *` | 5 | 4.8 | 0.4 | 0.6 | 4.9 |
| 63 | `reflection` | `*/15 * * * *` | 2 | 4.6 | 1.0 | 1.0 | 3.4 |
| 64 | `review-verify` | `4-59/5 * * * *` | 5 | 4.5 | 0.4 | 0.5 | 5.4 |
| 65 | `gc` | `* * * * *` | 6 | 4.3 | 0.3 | 1.8 | 4.6 |
| 66 | `zombie-topics` | `*/15 * * * *` | 2 | 3.9 | 0.8 | 0.8 | 3.0 |
| 67 | `rel-clock-sync` | `2-59/5 * * * *` | 5 | 2.8 | 0.2 | 0.3 | 2.0 |
| 68 | `restore-drill-red-note` | `7,37 * * * *` | 1 | 2.6 | 1.1 | 1.1 | 2.0 |
| 69 | `rel-systemd-unit` | `1-59/5 * * * *` | 5 | 2.5 | 0.2 | 0.3 | 1.4 |
| 70 | `orch-rotate` | `5 * * * *` | 1 | 2.3 | 1.0 | 1.0 | 1.8 |
| 71 | `agy-cred-sync` | `* * * * *` | 16 | 2.1 | 0.1 | 0.1 | 0.9 |
| 72 | `grok-cred-sync` | `* * * * *` | 17 | 1.7 | 0.0 | 0.1 | 0.9 |
| 73 | `owner-digest` | `7 * * * *` | 1 | 1.6 | 0.7 | 0.7 | 1.1 |
| 74 | `disk-headroom` | `7-59/15 * * * *` | 2 | 0.4 | 0.1 | 0.2 | 0.5 |
| 75 | `nowindow-alert` | `0-59/5 * * * *` | 2 | 0.1 | 0.0 | 0.0 | 0.1 |
