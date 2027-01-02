# 146: Reliability round - 12 permanent checks that keep the boxes and the hub up

Epic SPL-2364.
Status: Implemented (all 12 checks landed on master: dadff1744, b9d73435a, 377c36205, a3024b410, 27f6c86c7, 81840b7e4, 1da66fe29, e4fb9bc6b, f63906046, 6752317a0, 5947f748a, 9329c596e).

## Scope

The reliability round establishes 12 permanent software and monitoring solutions for system continuity across the fleet layers: Operating System (Debian 13), Networking & Certificates, Agent Fleet & Execution Harness, Docker & CI Runners, Cloud Estate (Cloud Run and Cloud SQL), and Meta-Monitoring. Every check runs in `csi-spl-utl` as a named action and test, executable both manually and via host cron with non-zero measured thresholds, report-first or advisory defaults (`DRY_RUN=1` where applicable), and zero destructive automated interventions.

## Requirements

The requirements, measured baseline facts across fleet layers, inventory of existing detectors, row specifications, and owner approval records are defined in the signed plan document: [reliability-round-plan.md](../../doc/md/reliability-round-plan.md). The plan document is the requirement by pointer; this specification anchors the round and its 12 execution tasks.

## Where the automatic notices go (SPL-4700)

Owner HUM-10, t1 3a18a0b5 msg 6a43f1a2 (2026-11-03): "the failover flips and
automated msgs should go to the alerts channel and not t othe ops channel".

| poster | cnf key | channel |
|---|---|---|
| `do_spl_fleet_notice`: orchestrator failover, ROTATION FAILED, recovered, a hung watchdog | `env.fleet_notices.channel` | `alerts` |
| `do_spl_deploy_lag_alarm`, `do_spl_deploy_failure_post` / `_poll` (`spl-ops-alarm-cron.sh`) | `env.ops_alarms.channel` | `alerts` |
| NO-LOCAL-AGENT, box benched / back, weekly limit (`spl_fleet_alert_post`) | none, already `alerts` | `alerts` |
| `do_spl_fleet_stopped_alarm` (`fleet-stopped-alarm-cron.sh`), section below | `env.ops_alarms.channel` | `alerts` |
| weekly full scan, a missed week's blocker (`weekly-full-scan-cron.sh`) | `env.ops_alarms.channel` | `alerts` |
| weekly full scan summary (`weekly-full-scan-cron.sh`) | `--channel` | `spool-hub-ops`, kept: a weekly report, not an alarm |
| the hub's fleet token surge alert (`postFleetSurge`, `csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_tokens.go`, spec 140 section 4.4.2) | none, the hub's `FleetAlertsChannel` = `store.ChannelAlerts` | `alerts` (SPL-6461; it was `fleet-alerts`, which no workspace had, so every alert was dropped) |

Both keys live in `csi-spl-cnf/csi-spl/all.env.yaml`. #alerts keeps a post 7
days (`SPOOL_HUB_RETENTION_ALERTS`), other channels 90. Test:
`csi-spl-orc/src/bash/tests/ops-alarm-channel.tst.sh`.

## An alarm when the fleet has stopped with work waiting (SPL-4964)

[What broke on 2026-11-06](what-broke-20261106/consensus.md), section 7 item 1:
the placer held every new lane from 09:05Z and nothing said the whole fleet had
stopped. `do_spl_fleet_stopped_alarm` (box-crons row `fleet-stopped-alarm`, every
5 min) posts ONE blocker in #alerts, naming the hold, when all three are true:

- the spawn queue holds a row that may start. A row held on purpose, by its
  work window or its `After:` line, does not count (SPL-10370); any other hold, a
  vendor out of quota included, is a real stop and counts. So does an `After:`
  hold that rests on a read nobody answered (the hub lane map, git, a brief);
- every box with a fresh sample (15 min) is under
  `env.ops_alarms.fleet_stopped.load_max_pct` of its cores, by load5 / cpus. No
  fresh sample on any box is no verdict, never "all idle";
- nothing landed for `env.ops_alarms.fleet_stopped.quiet_min`. Landed is the
  later of the head's committer time and when this box first saw that head. The
  quiet time starts no earlier than the last tick with no startable row, so the
  first `quiet_min` after a window opens or the queue refills stay silent.

**The ceiling** (dispatch holder c-002, msg c8f2e34a). Past
`env.ops_alarms.fleet_stopped.quiet_max_min` (180) of that quiet time and a
startable row, it posts whatever the load, also with no fresh sample. One box
steadily at 41% would otherwise silence it for ever, and on 11-06 one box was at
or over 40% in 51 of its 88 samples. The post says it fired on the ceiling, with
a box still busy. Master had 4 gaps that long in the 14 days from 10-24 (first
parent, 1656 commits, the queue not joined, so false alarms are not measured).

**One post per episode.** An episode ends only when master moves or no queued
row may start (the queue is empty, or all of it held on purpose), never when the
load moves. Only the orch holder's machine posts; a new holder reads #alerts first, so a move of the role does not post again. A post
opens `**FLEET STOPPED** at <ISO time>:`, and a topic counts as told when its title
opens that way at a time newer than the last landing and the last tick with no
startable row. The title is the topic's first line, so a reply cannot move it, and a title that only
holds the words does not count. Every machine tracks both, whoever holds the role.
With no holder,
the seat is the one this box's desk announces. After
`env.ops_alarms.fleet_stopped.read_fail_max_min` (30) of failed reads of #alerts
it posts unread: an extra post is cheaper than silence.

Limits: with no holder, two machines on one tick can both post (a stub, n=6,
c-990's FAIL). If no
seat on the box is announced, the post is refused and only the cron log says so.
A new #alerts topic typed by hand with the post's exact prefix and a current time
counts as told, so it silences the episode, the ceiling included, until the next
landing or empty queue (a stub, c-990's N7). The time in the title is the posting
box's clock: a clock ahead hides an episode whose start falls inside the skew, and
a clock behind gives an extra post (a stub, 6 min; c-990's N8, the real skew between
the boxes not measured).

**Why 40% and not the consensus's 25%** (dispatch holder c-003, msg 11e3b858).
The consensus asks for 25% and for a fire by about 11:30Z; on the real samples
those cannot both hold. Replaying `box_stats` from 2026-11-03T03:50Z (n=2106
samples, 16 cores on both boxes, committer dates as the landing, the queue
assumed above 0):

| each box under, load5 | first fire on 11-06 | other fires |
|---|---|---|
| 25% | never, 0 of 108 ticks 09:30-18:30Z | 11-03 05:40, 07:40 |
| 30% | 12:25Z | 11-03 05:40, 07:30 |
| 40% | 11:35Z | 11-03 05:30, 07:10 |
| 50% | 10:50Z | 11-03 04:45, 05:20, 07:05 |
| 75% | 10:40Z | those of 50%, moved, and 11-04 23:40 |

The other fires at 40% fall inside the claude hold dated 11-02 22Z to 11-03 08Z.
Limit: 4 days is thin evidence against false alarms; a longer read
(`SINCE=7d`, 14d) failed with `hub unreachable: socket closed`, cause not read.

An alarm also files its prio 1 issue and one read-only lane, like any #alerts
post (next section). Test, with the replay of 11-06 and its red control:
`csi-spl-orc/src/bash/tests/fleet-stopped-alarm.tst.sh`.

The same row runs `do_spl_role_switch_check` (SPL-10486): a plan, as the lease
loop's user, of the switch of role seats 001 to 003 to another vendor. Three
failed runs in a row give one line in #alerts, one more when it works again. The
switch moves desks under another user's closed state root as that user (sudo).

## An alert files its issue and one lane (SPL-4828)

Owner HUM-10, t1 6c9aa54b msg 84726fdc (2026-11-04): "BUILD — Yes, build it
as proposed", on the c-002 proposal f520f8bb (from the SPL-4622 triage).

`cd csi-spl-orc && ./run -a do_spl_alert_issue_tick` (code, no model) reads,
since its last tick, the #alerts topics, `do_gcp_list_alert_incidents` and
the disk notes (task `disk-headroom`), and folds them by fingerprint
(`csi-spl-orc/src/bash/scripts/alert-issue-fold.py`). The disk read uses the
absolute spool binary of the user running the tick (no `spool` is on the cron's
or sudo's PATH); the GCP read drops any inherited one-project pin, so each env
of `ALERT_ISSUE_GCP_ENVS` runs by its own project key (SPL-5164):

- **Fingerprint**: the text with digits, times, ids, the severity word and
  any `(bracketed detail)` stripped, plus the box; a disk note is box +
  mount + blocks or inodes, a GCP incident env + policy. The WARN and the
  CRITICAL of one mount are one fingerprint. A filed issue's title ends
  `[fp:<8 hex>]`. A recovery notice ("back after", "recovered", "cleared",
  `ALERT_ISSUE_IGNORE_RX`) is not an alert and files nothing; nor is a post
  whose subject opens with an issue key (`SPL-6707: ...`, optionally bold), a
  dispatcher's relink and never an alert (SPL-7218), nor a relay whose
  subject is its `from_agent: <id>@<box>` header line (SPL-7699).
- **Only an agent's post is an alert** (SPL-7365): the topics page carries
  no sender, so the tick reads each fresh #alerts topic with `spool hub-tail`
  (at most `ALERT_ISSUE_OPENER_MAX`, 20, a tick) and the fold finds its
  opening post, the one whose first line is the topic's subject. A member's
  (`HUM-*`) post there is no alert: no issue, no lane, and it is not read
  again. A topic whose opening post was not read (the hub no longer serves it
  to this box, only replies came back) files nothing and is read again next
  tick. Replies never count: the subject is always the opener's, and the
  alert is dated by the opener's post, never by the topic's `last_ts`,
  which any reply moves (SPL-7699: a status note in SPL-7195's 9-day-old
  topic re-filed it as SPL-7699 on 2026-12-10); an opener with no
  usable ts (missing, junk, no zone; an RFC 3339 offset is read) counts as
  not read. Each
  skipped topic is one `INFO #alerts topic <id> skipped: <why>` line. Why: on
  2026-12-05 the owner's "close any lane ... archive it" post in #alerts was
  filed as a prio 1 alert issue with a lane (SPL-7316, topic b622b060).
- **Open issue**: one comment with the count; no lane.
- **Dismissed (diss) issue**: muted (SPL-8128): the same one comment on it,
  never a new issue, never a lane (SPL-8092, diss'd by the owner, was
  re-filed prio 1 with a lane on the next post of its fingerprint).
- **No issue**: filed prio 1 (`todo`, epic SPL-2364, this spec), then ONE
  read-only investigator lane: `do_spl_ask_put` + `do_spl_spawn_enqueue
  SPAWN_CLASS=bug SPAWN_PLACE=claude:alert-<hash>-<time>`, with a generated
  brief in `<spool root>/dispatch/briefs/` (no edits, no prd writes, no
  installs; it names the alert text, source, fingerprint and issue). The
  brief names the alert issue as `Origin-Issue:`, never `Issue:`, so the
  placer files the lane its own issue and the alert issue stays open for the
  fix lane; the ask's topic and its discussion are the #alerts topic uuid
  (else `ALERT_ISSUE_DISCUSSION`), as in the brief, so the lane row gets its
  discussion link. Before SPL-10077 the discussion was always
  `ALERT_ISSUE_DISCUSSION`: a box with a `never_workspaces` list could not read
  that topic's workspace, so it fetched no alert brief (spec 157,
  `queued-row-brief-blob.md` section 2.1).
- **Done issue**: reopened (`todo`, a comment, a lane) only for an alert newer
  than the fix: the committer time of the newest origin/master commit that
  closes the key by the closer's rule (`issue-close-landed.py --keys`). An
  older alert is held.
- **Caps**: one lane per fingerprint per 24 h (`ALERT_ISSUE_LANE_GAP_S`), 3
  lanes in any 24 h fleet-wide (`ALERT_ISSUE_LANES_PER_DAY`); over a cap the
  issue is still filed or reopened, with no lane. The 11-02 replay (8 alerts,
  4 fingerprints) therefore files 4 issues and places 3 lanes; the 4th
  fingerprint gets its issue only (dispatch holder ruling, SPL-4828).
- **Who runs it**: `do_spl_asks_tick` starts it on the machine whose agent
  holds the orch role (`dispatch/lease.orch`) only, so the fleet files once;
  at most one tick per `ALERT_ISSUE_EVERY_S` (300 s). Its log:
  `<spool root>/dispatch/alert-issue/tick.out`. The role can move during
  the reads (minutes: GCP 180 s, each hub read 120 s), so a live tick reads
  `lease.orch` again after them and before every issue it files,
  reopens or comments on: moved, it writes nothing more, and the alerts of
  the writes it skipped stay unseen for the new holder. This narrows the
  race, it does not close it: the re-check reads this box's mirror of the
  hub lease (`lease.orch`), which the lease loop refreshes once every
  `LEASE_PERIOD` (60 s). So a move can go unseen here for one
  `LEASE_PERIOD` while this box's lease loop reaches the hub, up to
  `LEASE_STALE` (180 s) while its hub calls fail, and with no bound if the
  loop itself is stalled (the re-check does not read the mirror's epoch),
  plus the write in flight; only a hub-side lock would close it.
- **Dry run by default**: it prints one `PLAN` line per fingerprint and files
  nothing. Live needs `ALERT_ISSUE_DRY_RUN=0` and `ALERT_ISSUE_DISCUSSION=<topic
  uuid>` (the discussion a disk or GCP alert's issue links) in
  `dispatch/lease.conf`, set on the dispatch holder's go.
- **Archived discussion** (SPL-6720): `do_spl_spawn_enqueue` refuses an ask
  whose discussion is archived (SPL-5671). On 2026-11-27 the
  `ALERT_ISSUE_DISCUSSION` topic was archived at 13:19Z and two alert lanes
  (SPL-6706, SPL-6707) were refused with a log WARN only, for about 8 h. Now
  a live tick that meets that refusal (that FATAL line only; any other
  refusal stays a WARN) re-raises the ask and the lane on a live topic, a fresh
  #alerts topic
  opened for the alert (`do_spl_desk_post`, a post that starts
  `Alert investigation <KEY>:`, which the fold never reads as an alert).
  Only after that enqueue succeeds is the refused ask closed and the new
  topic commented on the issue; when the re-raise fails, the refused ask
  stays open and the key is reported as NOT re-raised. The tick then logs
  one ERROR line and sends the orch holder ONE spool note (task
  `alert-issue`) naming each key, re-raised or NOT, and returns 3 (1 when a
  write or the note failed). It does this on every tick until
  `ALERT_ISSUE_DISCUSSION` names a live topic again.
- **Off switch**: `ALERT_ISSUE=0` in `dispatch/lease.conf` (or the env).
- **State**: one file, `jq . /var/spool-hub/dispatch/alert-issue/state.json`
  (a dry run keeps `state.dry.json`): per fingerprint its key, count, first
  and last alert, last lane; the lanes of the last 24 h; the alert refs seen
  (14 days, twice the hub's 168 h #alerts retention, SPL-7699). A holder that moves to another box starts with an empty or stale
  file there (last tick older than 2 x `ALERT_ISSUE_EVERY_S`): it reads back
  `ALERT_ISSUE_FIRST_SINCE_S` at most, and the hub's prio 1 `[fp:<hash>]`
  issues of every status, so an open one gets the comment, a done one the
  done path, and the lanes they record (`alert-lane-at: <epoch>` in the
  description of an issue filed or reopened with a lane) count toward both
  caps, fleet-wide. A failed write leaves its alerts unseen and the
  read window unmoved, so the next tick retries. A re-fire posted as a
  reply in an existing #alerts topic is not counted again: the topic is
  dated by its opener, and its ref stays seen for 14 days.
- **Limit**: it sees only the alerts that get posted (the all-boxes-silent
  gap is SPL-4632).

Test: `csi-spl-orc/src/bash/tests/alert-issue-tick.tst.sh`.

## The lane map reads the live rows only (SPL-4630)

Done rows were 88 % of every lane map read (c-581, SPL-4622): a 603 KB
answer against a 4 s cut per try, on a box whose link has slow moments.

- `spool lane --fleet <F> --state live` lists that state's rows only: the
  list frame carries the lane object `{"state": "live"}` and the hub
  (`csi-spl-api/.../internal/hub/box_lane.go`, `laneListState`) filters on
  it; any other state is `bad_frame`. With no `--state` a list reads every
  row, as before. A hub before this ignores the object and answers every row.
- The map's read (`spl_lane_hub_read`, `csi-spl-orc/src/bash/run/spl-lane-map.func.sh`)
  passes `--state live`; `LANE_ALL=1` and `LANE_DONE=1` (`lane-map.sh --done`,
  SPL-9838: the live rows and the done ones) read every row. Callers that pass
  `LANE_ALL=1` (the review cron's read, `_spl_review_go_lanes` and its
  fallback; the spawn share; the epic stall check) read as before: a
  reviewer that ended has a done row only (R7 W1).
- The merge used a lane's done row to drop its worktree, which stays 24 h
  after the close. On a live read a worktree with no live hub row counts
  only while its pane is live here; a pane read and not live drops it, and
  with tmux unreadable it stays (src local): unsure is not free.
- Known limit (R7 W2): a worktree with no hub row at all and a dead pane
  (spawned while the hub was down, or crashed before its put) drops from the
  live map like a closed one; only a done row tells them apart, and reading
  every row for it would make most reads on a box with closed worktrees a
  live read plus a full one (sat, 11-08: 98 of 108 worktrees had no live
  pane). `LANE_ALL=1` shows it, src local.
- So the limit costs a map row, no verdict: `--check` reads that worktree's
  changed path free with either read, as before (it counts busy lanes only,
  `spl_lane_check`).
- Known effect: the load subtracts done rows written since a box's BOX-0
  row (rewritten every 5 min); on a live read a lane closed in that window
  counts busy until the next one.
- A running agent with no live row (SPL-7785, SPL-9245): the map adds a row,
  src `window`, for each build lane and each role seat that a box's fresh
  BOX-0 row (or this box's tmux) names. A seat's row carries `seat: true` in
  the json and `seat, window only` in SCOPE, and counts in `seats`, never in
  `busy` or in `--check`'s unknown lanes.
- What a box reported, and when (SPL-9245): each BOX-0 write leaves one line in
  `<spool root>/dispatch/lane-map.box-report.<box>.log` on that box: the UTC
  time, `published` or `refused`, the ids it named, and `CUT` when the
  500-char limit of the row dropped some.
- The two agents missing from the map on 2026-12-23 had live rows: one last
  written 12.6 h before the read, the other 5.5 h. The map of that day hid
  another box's live row older than 2 h; SPL-9838 removed that cut.

Tests: `TestBoxFleetLaneListState` (`internal/hub/box_lane_test.go`, 2 done +
1 live, Memory and Postgres), `TestLaneListState` (`cmd/spool/lane_test.go`),
`csi-spl-orc/src/bash/tests/lane-map.tst.sh` cases 19 and 20,
`csi-spl-orc/src/bash/tests/spl-lane-map.tst.sh` (window and seat rows, the trace),
`csi-spl-orc/src/bash/tests/spl-review-go.tst.sh` case 18 (its hub stub filters
on `--state` as the hub does).

## A review seat under a capacity hold (SPL-4966)

On 11-06 three R7 seats waited 320-406 min under the claude weekly hold (n=3)
and their authors sat on written work (`what-broke-20261106/consensus.md`
section 3.2, section 7 item 3). All three asks are in the bypass log:
`grep -E 'SPL-49(09|11|12)' <asks dir>/bypass.tsv` -> `41de5270`, `d68a50cf`,
`5ef12b51`. The rule, in `do_spl_spawn_place` and `do_spl_box_pick`:

- **Who**: a logged review seat: placement slug ending in `-reviewer`, its ask
  in the local bypass log on the standing review-seat GO
  (`spl_spawn_place_seats`). A row with neither is an ordinary lane. The slug
  alone earns that log row, so the pass also needs the brief's first heading to
  say review, reviewer or R7 (`spl_spawn_place_seat_pass`): all 984 `*-reviewer.md`
  briefs on sat do (11-07). A logged seat without it keeps its place in the line
  and its alarm, and launches on `weekly_max_pct`. This stops a wrong name, not a
  forged heading: nothing proves a seat only reads.
- **The pass, and its limit**: such a seat holds on the vendor's weekly usage
  only at cnf `env.box.quota.review_seat_max_pct` (95), not at `weekly_max_pct`
  (90). Why 95: usage rose 1.4 points an hour on 11-06 (81 at 02:25, 97 at 13:55,
  n=1 day, the weekly-limit-alert cron log), so 95 leaves about 3.5 h. The three
  asks of 11-06 were raised at 09:26, 10:12 and 11:00, while the reading was 90 (it
  stood at 90 from 09:00 to 12:40): they would have passed. Under the kept 97 from
  13:58 they would not; the alarm covers that case.
- **The mark is no guarantee**: after a reading of 90 or more the next one came
  0.83, 1.25, 2.75, 3.67, 4.92 and 5.92 h later (sat, 10-27..11-07, n=6), so 3.5 h
  fits 3 of the 6, and a seat can reach the limit on an old reading. What seats burn
  is not measured.
- **At 100%**: nothing is placed by a pick; a pin (`SPAWN_BOX`) skips the pick, for
  every lane. The code clamps the mark to at most 99 whatever the cnf says, also
  when `weekly_max_pct` is higher (`spl_box_quota_seat_max`), so a seat never starts on a
  login that answers no turn. It stays queued, with the reason in `.place.wait`.
  A seat already running when the limit comes stalls like any lane (the watchdog's
  S2 kind=limit). An unset mark means no pass.
- **What is not passed**: every other hold: the window ceiling, the load mark,
  disk, a cordon, a pin to a full box, agy out of quota. Those protect a real
  limit too.
- **The alarm**: a logged seat 30 min or more in line (`enqueued_at`) that a
  hold stops gets ONE alarm per ask, whatever the hold: a blocker to the dispatch
  lease holder naming the seat and the hold, and a post in #alerts with ask id8,
  minutes and count only. Every human of the tenant reads #alerts (t1 has a
  `biz_customer`), a slug can name a customer, and a hold line can hold the slug, a
  brief path or a box, so neither goes there. The gap between launches is a pace,
  no hold. At most one alarm per 30 min; a seat due meanwhile
  goes in the next. `SPAWN_PLACE_SEAT_ALARM_GAP_MIN`; the minutes per hold class: spec 157 section 4.2a.
- **Limit of the alarm**: it needs the placer's tick, so it runs on the box
  holding the orch role, and the bypass log is local to the box where the seat was
  queued: a seat queued on another box is no logged seat here, neither for the
  pass nor the alarm. A launcher hold is known only after one launch try, so the
  alarm can come one tick after 30 min.

Test: `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh` (case 40),
`spl-box-pick.tst.sh` (case 16d), `spawn-agents/tests/test-spawn-load-target.sh`
(case 6c).

## The lane map alert says what failed (SPL-4626, SPL-4631)

Three lane map alerts from one Wi-Fi box on 2026-11-01..02 said "the hub did not answer"; the
hub log of the 06:56Z one has the whole 607806-byte body written twice (c-581,
SPL-4622). Each try's stderr went to `/dev/null`, so nothing said why.

- `spl_lane_hub_read` (`csi-spl-orc/src/bash/run/spl-lane-map.func.sh`) logs
  every failed try: `WARN the hub read try <n>/<tries>: <what>`, where
  `<what>` is `timed out after <cut> s, rc 124` (137 after `-k`), `failed, rc
  <rc>` or `rc 0 but no lane list in the answer`, then the try's last stderr
  line (200 chars).
- The fallback WARN and the #alerts note say `no complete answer from the hub
  in <N> s, <tries> tries (last try <what>; fleet <F>)`. The detail is in
  parentheses, which the alert fold strips, so one fingerprint whatever the
  error.
- A stalled try cost 9 s, not its 4 s cut (n=6): `timeout` sent TERM, and the
  CLI's deferred `Session.Close` then ran the websocket close handshake,
  5 s to write the close frame and 5 s for the hub's (coder/websocket
  `close.go`). `Session.Close` (`csi-spl-api/.../internal/hubclient/hubclient.go`)
  now closes at once when the caller's context is cancelled, and
  `spl_lane_desk_spool` (under `spl_lane_spool`) runs `timeout -k 1`, so a
  try costs at most its cut + 1 s.
- The run that gave up after one try (21:27Z) needs that try to take 14 s:
  14 = the 4 s cut + both 5 s handshake waits, the upper bound of `Close`.
  Not reproduced (the 9 s one was), so this is the likely cause, not a
  proven one.

Tests: `csi-spl-orc/src/bash/tests/lane-map.tst.sh` case 18 (stub with stderr
and rc 124; a spool that ignores TERM), `TestCloseAfterCancelSkipsHandshake`
in `internal/hubclient/close_cancel_test.go` (a hub that never answers the
close: under 1 s after cancel; control: about 5 s with a live context).

## Sizing a mount at each headroom crossing (SPL-4629)

The headroom guard's daily growers cannot name a job that swings a disk 5-6 GB
in 15 min and gives it back the same day (sat `/mnt/data`, 79..92 %, n=97,
triage msg 26188f25). So a new blocks or CRITICAL crossing whose note went out
starts `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh` in the background
(`check-disk-headroom.sh`, `size_crossing`); by hand it is
`cd csi-spl-utl && DISK_CROSSING_MOUNT=<mount> ./run -a do_disk_crossing_sizes`,
a dry run unless `DRY_RUN=0`.

- Each top dir of the mount gets a niced `du -x --max-depth=1` under a timeout,
  an equal share of what is left of the 60 s budget (`DISK_CROSSING_BUDGET_S`);
  time left over goes to the dirs that were cut. A mountpoint inside the mount
  is skipped. The run ends about 2 s past the budget at worst.
- The record is `/var/<org>/<org>-<app>/disk-crossing-sizes/sizes.tsv`: one `top`
  row per dir and its 10 biggest `child` rows. It keeps its newest 20000 lines
  (`DISK_CROSSING_KEEP_LINES`), because it lives on the disk it measures, so its
  oldest crossing may be cut short: a dir missing from it may not be gone.
- Read a row by its state. `complete`: the size. `partial`: a lower bound
  (`timeout`, the children that finished; `du-error`, part of the dir was
  unreadable to the cron's user, so its child rows are lower bounds too).
  `unmeasured`: no size, the `0` means nothing; a row whose path is the mount
  itself (`find-timeout`, `find-error`) means the top dirs could not be listed.
- A root-only dir such as `docker` reads `du-error` for the cron's user: this
  record cannot name a job inside it (sat, one dry run, review msg 2fb4c42a).
  A dir too big for its share can read `timeout` or `unmeasured` the same way
  (`home`, `opt` on sat, 4 of 9 complete at the default budget, n=1).
- Compare two crossings' rows of the same dir to name the job.

Tests: `csi-spl-utl/src/bash/tests/disk-crossing-sizes.tst.sh` (fixture tree),
`csi-spl-orc/src/bash/tests/check-disk-headroom.tst.sh` section 4.

## A failed push is reported, never worked around (SPL-5113)

Seen twice in vibe session journals: after a plain `git push` failed, the seat
climbed one ladder: `git remote set-url` to ssh, `GIT_ASKPASS` with a token read
from a file, `git config --global credential.helper store` plus a write to
`~/.git-credentials`, and last `sudo -u <box user> git push`. A global helper
reaches every lane of that OS user. The settings check and spool-install step
Y19 find and repair it afterwards; nothing refused it.

The refusal lives in the shared matcher
`csi-spl-orc/src/bash/features/spawn-agents/lib/force-push-guard.inc.sh`, so
every harness gets it through its pre-tool hook (steps Y12 and Y13). Refused:

- writing `credential.helper`, `credential.<url>.helper` or `core.askPass`
  (`git config`, `git -c`, `GIT_CONFIG_KEY_<n>`, `GIT_CONFIG_PARAMETERS`)
- a non-empty `GIT_ASKPASS` or `SSH_ASKPASS`
- `git credential`, `git credential-store`, `git credential-cache`
- an http(s) url with a user in it, on a push or on `git remote set-url` / `add`
- a `.git-credentials` file as an argument or a redirect target, except for a
  search (`grep`, `rg`, a `find` that runs nothing), `echo`, `printf`, `ls`,
  `stat`, `test`, `[`, `[[`, a `for` list, `wc`, `du` or `rm`; an argument with
  whitespace in it is text that names the path, not the file

Still allowed: `do_spl_push_master`, a plain `git push`, reading or unsetting a
helper, emptying one with `git config` or `git -c` (a `GIT_CONFIG_KEY_<n>` that
names a helper is refused whatever its value), and `git remote set-url` to a url
with no credentials.

What it does not stop:

- reading a token from a file with any other name, a command that reaches git
  only through a variable or a script file, `$(...)` inside double quotes, and
  `sudo -u <box user> git push`
- `git --config-env=credential.helper=<var>`, `GIT_CONFIG_GLOBAL=<file>`, or a
  helper appended to a git config file by a redirect
- `git-credential-store` and the other helper programs called directly
- `gh auth setup-git` and `gh auth login --with-token`
- a write to `~/.config/git/credentials`
- printing `.git-credentials` under the search exemption (`grep . <file>`)
- a user in a url set through `url.<base>.insteadOf`, `remote.<name>.url` or
  `pushurl`, given to `git push --repo=`, or used by `git fetch`, `pull` or
  `clone`
- `http.extraHeader` with an Authorization value
- a key through `GIT_SSH_COMMAND` or `core.sshCommand`

The hooks are installed copies, so a box has the
refusal only after `install.sh --fleet` or `./run -a do_install_force_push_guard`
and `./run -a do_spl_vibe_push_guard_install` has run for that user.

Test: `csi-spl-orc/src/bash/tests/force-push-guard.tst.sh`; the path through
vibe's own hook manager: `spool-install/tests/test-y12-vibe-push-guard.sh`.

## An exit command typed into another agent's pane (SPL-5142)

The kill guard (`kill-target-guard.inc.sh`) holds a `tmux send-keys` of `/exit`,
`/exit-clean` or `/kill-your-self` to the same rule as a kill of each agent
process in the target pane. The own pane and a pane with no agent pass. A pane
the guard cannot resolve (computed, no tmux answer, over ssh) is refused.

Quoted text is data, so a message body that quotes the pattern passes. It is
judged only when a runner on its command runs it: a shell with `-c`, `env` with
`-S`, `eval`, `ssh`, `screen`, `su`, `runuser`, `flock` or `watch`. The arguments
of a script are data, so `bash /path/spool-send.sh --body "..."` passes.

Known limits, none of them judged by the guard:

- Forms not read: the text in a `$var`; `send-keys -H`; `/quit`; `C-d C-d`; a
  glued `C-u\;`; the text split over two tmux commands; the exit text after
  other text or keys (`hello Enter /exit Enter`, `Up /exit`); a
  `"$(tmux ...)"` with a literal pane; `| bash`; `xargs`; `tmux if-shell`;
  `tmux run-shell`; `python3 -c`. A script file is not read either, by design:
  rotation and close-window type `/exit` in theirs.
- `$TMUX_PANE` is trusted by name, so a command that reassigns it first passes.
- With no `python3`, every command holding `kill` or `send` is refused (fail
  closed), which includes `spool-send.sh`.
- An ssh command is matched on its raw text, so `grep` for the pattern over ssh,
  or `/exit` as a path later on the line, is refused.
- A script run by a shell with its own `-c` option counts as `bash -c`, so a
  quoted computed-pane send-keys among its arguments is refused.
- A message body inside a `bash -c '...'` that quotes a computed-pane send-keys
  is refused: the outer text is run by the shell.

The installed hooks change only when `do_install_force_push_guard` runs.

## A box that never answers holds its row, not the queue (SPL-5143)

From 22:58Z on 2026-11-07 to 02:54Z on 2026-11-08 nothing was placed on any
box, with 92 asks queued: one row pinned to a dark box was picked first on
every tick, and each failed launch re-armed the gap.

A launch pinned to a box (`SPAWN_BOX`) that gets no reply ends as spawn-window
exit 8 on `spawn-remote exit 5`. `spl_spawn_place_launch` now treats that as a
HOLD, like a full box:

- no gap slot: `.place.last` goes back as it was, and the next row is taken in
  the same tick (`spl_spawn_place_take_next`, up to `SPAWN_PLACE_HOLD_TRIES`);
- the pinned row stays queued at its position and is tried again on a later
  tick; it is never declined;
- one INFO line per tick names the ask and the box, the reason is in
  `.place.wait`, and no failure blocker goes to the holder.

The other exit 8 causes (the box refused, the request did not leave) still
fail as before: gap armed and the holder told.

Each try waits for the reply (300 s by default) inside the tick, under the
placer's lock, so a box that gave no reply is tried again only once per
`SPAWN_PLACE_DARK_RETRY_MIN` (30). Until then its rows leave the line
(`spl_spawn_place_dark_hold`, state in `.place.dark`) and use none of the
tick's tries. A launch that starts on the box clears the state.

A row dark for `SPAWN_PLACE_DARK_ALARM_MIN` (120) or more gets one blocker to
the holder, and its `.place.wait` line carries the time the wait began.

Known limit: no reply is not proof that nothing started. The request expires,
but a box can take it just before the expiry and finish late, or start the
lane and lose the reply; the pinned path has no slug check and nothing caps the
retries, so each retry can then start the lane again. The retry window only
paces them, to one per window; it applies to a row pinned by its slug and to an
agy or mistral row sent to another box.

The alternative, skipping a row whose launch failed within the last gap, was
not taken: the failed launch would still burn a gap slot on every try.

Test: `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh` cases 12d, with its
control (a refusing box still fails), and 12e.

## An instance Cloud Run no longer routes to frees its slot (SPL-7025, SPL-6957)

From 09:29:14 to 09:31:00Z on 2026-12-01 the prd front end answered 939
requests 429 (`The request was aborted after waiting too long for an
available instance`, no instance id). Cloud Run had stopped routing to
instance ...8e126b72 at 09:26:58 and to ...0e7e6e3e at 09:29:11. Both
processes lived on, each holding its open sockets, and with
`hub.cloud_run.max_instances: 2` they held both slots until those sockets
ended at their max life (`SPOOL_HUB_WS_MAX_LIFE`, 5 min). The pattern is
SPL-1981's ([incident 2026-10-15](../../doc/md/incident-2026-10-15-prd-hub-no-instance.md)).
Read from prd Cloud Logging (c-473, tree 6211c7bb3).

After its last routed request such an instance still gets one request: the
liveness probe, `GET /healthz` every 30 s on Host `127.0.0.1` with no trace
header (8 such lines on ...8e126b72 from 09:27:16 to 09:30:46, and no other
new request). Every routed request carries the public host and a trace.

The hub now watches for that (`internal/hub/ws_unrouted.go`):

- every request but the probe (a `GET /healthz` or `/v1/health` on a
  loopback host) stamps the instance's last routed time;
- when none came for `SPOOL_HUB_WS_UNROUTED_AFTER` (default `60s`, `0` =
  off) while sockets are open, every `/v1/ws` and `/v1/wui/ws` socket is
  closed with 1012 and reason `unrouted`, marked as a roll as at its max life,
  so presence does not flap (`rotateGrace`, 15 s), and one WARN line
  `hub unrouted: closing sockets` is written;
- the peers redial on any close but 4409 and land on a routed instance; an
  instance with no socket, or one that still gets requests, is not touched.

Why 60 s, measured on the hub's own `http` lines (start = time - dur):
dev 24 h of 2026-12-01 (n = 55313) and prd 02:00-03:00Z (n = 61183, the
quietest hour). A routed instance with a socket open saw its next request
within 25 s, except one quiet prd instance whose gaps reached 120 s
(12 gaps of 60 s or more in that hour). A wrong close costs one early redial,
which each socket already makes every 4..5 min at its max life; 60 s frees
the slot about 3 min sooner than the max life did (...8e126b72: last routed
09:27:07, held to 09:31:00).

Live check: `cd csi-spl-iac && ENV=<env> SINCE=<t> UNTIL=<t> ./run -a
do_gcp_hub_unrouted_check` (read-only). It lists per instance its start,
last routed request, the end of the last request it held, the hold in
seconds, its unrouted close, `hub draining` and last line, and fails (rc 3)
when an instance held a request more than `UNROUTED_AFTER_S` +
`MARGIN_S` (60 + 30) after its last routed one while another instance was
starting or the front end answered 429. On the 2026-12-01 window
(09:15-09:35Z, n = 29396) it fails both instances: 232 s and 226 s.

Not changed: `max_instances` (3 needs a bigger Cloud SQL tier: 21 of 22
connections are budgeted on db-f1-micro), the request timeout, the box pin.

Tests: `internal/hub/ws_unrouted_test.go` (fake clock: a window with only the
probe closes every socket with 1012 `unrouted`; a routed request inside the
window resets it; no socket, nothing; control: the watch off keeps the socket
open) and `csi-spl-iac/src/bash/tests/gcp-hub-unrouted-check.tst.sh` (the
incident fails, the fixed hub and a quiet instance with nothing waiting pass).
