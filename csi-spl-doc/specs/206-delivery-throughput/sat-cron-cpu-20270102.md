# sat cron CPU per crontab line, 2027-01-02 (SPL-10428)

The fourth measurement, after [2027-01-01](sat-cron-cpu-20270101.md), and one
repair. No crontab was edited, no cron line paused, slowed or stopped.

## 1. Result

- All cron lines used **4.41 of 16 cores** (3.66 on 01-01); the box was 12.1
  cores busy. One window each day: a growth is suggested, not proven.
- Repaired: `archived-seats-free`, 92 CPU-s/h on 01-01 and 1,128 now. It costs
  that only on the box that holds the orch role. About **0.23 core less** while
  sat holds it, nothing while another box does.

## 2. Window and method

2027-01-02T12:39:27Z, 1,500 s, n = 1, 16 cores, desk checkout a66e4bd43a at the
start. The exact method of 01-01 (own and reaped-children CPU of each job's
process tree from `/proc`, every 0.5 s, the highest value kept). Process
accounting was neither used nor touched. Jobs already running at the start are
left out; one still running at the end counts up to there.

The watchdog is no cron child (its starter leaves it under pid 1), so it is not in
the table. Three of its loops ran at once. Since 01-01 only its tests changed.

## 3. The repair: `do_spl_archived_queue_park`

Every 5 minutes, on the orch holder's box, it asked the hub about each queued and
each parked row, one by one: 24 issue reads, each a whole `./run`, and 48 topic
reads, 19 of them for one topic. As a rule nothing had changed. Then it tried to
restore two rows parked since 12-04, which the enqueue refuses each time, as the
hub knows no discussion of them: 17.7 and 16.5 CPU-s (n = 1 live run, traced).

Now one topic read and one issue read answer for all rows, and a row with nothing
new is skipped. Any other row is read again alone before it is parked or restored,
as before. A restore refused for that one reason is tried again when its brief
changes, else once an hour. So a discussion that only the hub comes to know can
bring such a row back up to an hour later than before.

Old and new in turn, from 13:22Z, load 18 to 30, dry runs with the real hub reads on
a spool root of their own, 41 parked rows. Both printed the same decisions:

| script | runs | CPU-s a run, mean (range) | CPU-s/h | core |
|---|---|---|---|---|
| before | 4 | 61.6 (53.7 to 78.1) | 739 | 0.205 |
| after | 4 | 22.4 (20.1 to 25.7) | 269 | 0.075 |

A dry run restores nothing, so the two refused restores come on top: computed from
the trace, 410 CPU-s/h before and 34 after, 0.10 core. The live job's own "after"
can be read only once this has landed.

Guard: `csi-spl-orc/src/bash/tests/spl-archived-queue-park.tst.sh`, case 15. It counts
reads: 1 and 1 for 9 rows; the code before makes 7 and 8.

### 3.1 `review-go`, line 1 of the table (SPL-10462)

A passed review that waits for its other half is judged again in each run. One step
made that dear: working out which browser tests the change selects. That answer is now
kept in a file named by the hash of all its inputs (`_spl_review_line_kept_path`);
everything else is still read in full. Old and new in turn, dry runs on one waiting
review, load 21 to 34, n = 4 each, the same decision: 87.0 CPU-s a run (72.2 to 103.5)
and 17.9 (14.7 to 21.5). Computed, as the shorter job starts every minute and not every
second one: 0.3 to 0.4 core less while such a review waits, nothing otherwise. Guard:
`csi-spl-orc/src/bash/tests/spl-review-line-check.tst.sh`, case 30.

## 4. Every line that ran in the window

Runs: the jobs that started in the window. The two `desk-reconcile` lines run one
script and are counted together.

| # | line | runs | CPU-s/h | CPU-s a run, mean | max |
|---|---|---|---|---|---|
| 1 | `review-go` | 13 | 2611.2 | 83.7 | 211.2 |
| 2 | `desk-reconcile + desk-reconcile-prd` | 13 | 2471.8 | 79.2 | 174.8 |
| 3 | `spawn-place` | 9 | 1836.0 | 85.0 | 140.0 |
| 4 | `archived-seats-free` | 5 | 1128.1 | 94.0 | 121.6 |
| 5 | `unanswered-sweep` | 25 | 1009.4 | 16.8 | 23.6 |
| 6 | `topic-status-card` | 5 | 967.7 | 80.7 | 101.6 |
| 7 | `gh-runner-cpu-budget` | 25 | 390.3 | 6.5 | 119.0 |
| 8 | `poll-ack` | 25 | 385.8 | 6.4 | 8.5 |
| 9 | `push-orphan-check` | 20 | 353.5 | 7.4 | 9.5 |
| 10 | `spawn-remote` | 25 | 337.0 | 5.6 | 7.2 |
| 11 | `tenant-host-reserve` | 25 | 332.6 | 5.5 | 13.6 |
| 12 | `archived-seats-tick` | 25 | 283.6 | 4.7 | 5.9 |
| 13 | `agent-login-check` | 25 | 265.6 | 4.4 | 13.1 |
| 14 | `dispatch-rotate` | 10 | 263.9 | 11.0 | 74.6 |
| 15 | `issue-close-landed` | 5 | 256.6 | 21.4 | 31.2 |
| 16 | `spawn-fill` | 3 | 199.1 | 27.7 | 41.5 |
| 17 | `paused-seats-free` | 20 | 181.3 | 3.8 | 5.1 |
| 18 | `accepted-close` | 25 | 176.2 | 2.9 | 4.0 |
| 19 | `lane-self-check` | 13 | 170.3 | 5.5 | 7.1 |
| 20 | `work-window` | 25 | 141.1 | 2.4 | 4.7 |
| 21 | `fleet-stopped-alarm` | 5 | 133.7 | 11.1 | 29.7 |
| 22 | `done-claim-check` | 5 | 133.7 | 11.1 | 22.9 |
| 23 | `lane-rotate` | 20 | 130.0 | 2.7 | 5.1 |
| 24 | `lane-rebase` | 20 | 127.1 | 2.6 | 24.0 |
| 25 | `token-burn` | 20 | 121.0 | 2.5 | 3.3 |
| 26 | `go-cache-prune` | 5 | 116.0 | 9.7 | 36.6 |
| 27 | `box-stats` | 5 | 109.0 | 9.1 | 18.7 |
| 28 | `issue-next-part` | 1 | 105.4 | 43.9 | 43.9 |
| 29 | `scheduled-prompts` | 25 | 104.8 | 1.7 | 2.6 |
| 30 | `auth-replicator` | 5 | 80.8 | 6.7 | 8.7 |
| 31 | `wd-start` | 25 | 78.1 | 1.3 | 2.0 |
| 32 | `box-disk-sweep` | 2 | 74.4 | 15.5 | 16.0 |
| 33 | `weekly-limit-alert` | 5 | 73.4 | 6.1 | 8.3 |
| 34 | `release-notes-lag-alarm` | 2 | 71.8 | 15.0 | 16.5 |
| 35 | `brief-fetch` | 20 | 69.4 | 1.4 | 1.8 |
| 36 | `agent-identity-reconcile` | 25 | 64.8 | 1.1 | 1.6 |
| 37 | `uplink-probe` | 25 | 54.7 | 0.9 | 1.5 |
| 38 | `ci-red-note` | 3 | 53.2 | 7.4 | 8.2 |
| 39 | `land-train` | 20 | 50.9 | 1.1 | 1.6 |
| 40 | `box-save-sessions` | 20 | 45.0 | 0.9 | 1.4 |
| 41 | `channel-move-pickup` | 5 | 42.2 | 3.5 | 5.4 |
| 42 | `rel-external-api` | 20 | 31.7 | 0.7 | 0.9 |
| 43 | `cpu-guard` | 2 | 27.6 | 5.7 | 11.4 |
| 44 | `box-proc-sample` | 5 | 25.0 | 2.1 | 2.5 |
| 45 | `rel-orphan-process` | 1 | 24.4 | 10.2 | 10.2 |
| 46 | `nowindow-alert` | 5 | 21.8 | 1.8 | 2.1 |
| 47 | `box-link-watch` | 20 | 21.3 | 0.4 | 0.7 |
| 48 | `auth-replica-pub` | 5 | 17.7 | 1.5 | 2.2 |
| 49 | `rel-box-beat` | 25 | 12.8 | 0.2 | 0.4 |
| 50 | `rel-tmux-health` | 20 | 12.1 | 0.3 | 0.4 |
| 51 | `box-restart` | 5 | 11.3 | 0.9 | 1.3 |
| 52 | `claude-account-moves` | 5 | 9.8 | 0.8 | 1.1 |
| 53 | `rel-gh-runner` | 2 | 8.7 | 1.8 | 2.0 |
| 54 | `rel-cron-snitch` | 5 | 7.2 | 0.6 | 0.7 |
| 55 | `discussion-over-limit` | 5 | 6.8 | 0.6 | 0.7 |
| 56 | `review-verify` | 5 | 6.5 | 0.5 | 0.8 |
| 57 | `asks-auto-close` | 5 | 6.1 | 0.5 | 0.7 |
| 58 | `login2-sync` | 5 | 5.5 | 0.5 | 0.6 |
| 59 | `agent-id-reap` | 2 | 5.2 | 1.1 | 1.1 |
| 60 | `main-checkout-ff` | 5 | 4.1 | 0.3 | 0.6 |
| 61 | `rel-clock-sync` | 5 | 3.0 | 0.3 | 0.3 |
| 62 | `zombie-topics` | 2 | 2.8 | 0.6 | 0.6 |
| 63 | `reflection` | 2 | 2.7 | 0.6 | 0.6 |
| 64 | `grok-cred-sync` | 16 | 2.0 | 0.1 | 0.1 |
| 65 | `agy-cred-sync` | 15 | 1.9 | 0.1 | 0.1 |
| 66 | `rel-systemd-unit` | 5 | 1.7 | 0.1 | 0.2 |
| 67 | `(ended too fast to name)` | 5 | 0.6 | 0.1 | 0.1 |
| 68 | `file-streams` | 3 | 0.2 | 0.0 | 0.0 |
