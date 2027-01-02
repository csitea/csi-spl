# Spec 166: the orchestrators' daily rhythm (day and night window)

Version **v0.6** (2026-12-21): the refactor supply queues its own rows from
the backlog's todo refactor issues, row B11 (SPL-8808; owner HUM-10, t1
b3bde931, msg 84a07eb8). Version v0.5 (2026-12-11): a blocker is outside the work windows and
placed first, rows B9 and B10 (SPL-7709; owner HUM-10, csitea 50e26cfe, msgs
bef455a4, 6ab8dfbf "The rule should be for non-blockers only" and ae03e77c
"Should we know something is a blocker the rule is different it gets
prioritized"). Version v0.4 (2026-12-04): the work windows, row B10 (SPL-7147): which
class of work may run when is one cnf table, refactor AND perf rounds are held
Mon-Fri 08-20, bug fixes never; a lane held by its window is closed at the
hold start and restored at the open edge (poll 4f78f5f4 answer A, section 7.1),
replacing row B9's pause note. Version v0.3 (2026-10-29), the owner's poll answers folded in (section 7:
Q1 A, Q2 B, Q3 A, Q4 A, Q5 A, Q6 A). v0.3: bugs shift to the night with
refactoring (3.1, B2, B4); the zombie age is 7 days and the cap 500 (3.2); the
reflection is a Qto page (3.3); weekends are the same window (4.5); bypass rows
are placed at any hour (3.1, 6). v0.2: review W1, the zone is `Europe/Berlin`,
not `TZ=CET` (0.2, 4.1, B1).
Placement slug `c002-s166-daily-rhythm-spec`. Epic **SPL-2129**. Issue
**SPL-4217**. Class: feature. Kind: specs_and_docs (agy is the main vendor
for specs; agy is out until 2026-11-03, so claude writes this draft).
Gate spec line: `csi-spl-doc/specs/135-work-process`.
Next free number on `origin/master` checked: `git ls-tree --name-only
origin/master csi-spl-doc/specs/ | tail -2` -> `165-agy-orchestrator-watcher-seats`,
`README.md`; no remote branch names this spec (`git ls-remote origin
'refs/heads/review/*' | grep -iE '166|rhythm'` -> nothing).

This spec changes nothing by itself. It lists what runs on a clock for the
orchestrator and dispatcher roles today, says which of it moves to a nightly
window, defines the new night jobs, and lists the build rows. The owner's
choices were one poll, section 7, now answered in full.

## 0. The owner's order and the baseline

### 0.1 The order (HUM-10, t1, 2026-10-29)

- Topic `5d1c5023-8e41-4af4-898c-ca82af18bba6`, msg `fc06e0dc`: "we need to
  define daily rythm to the orchestrators ..."
- Topic `c0b0d572-c575-4849-8792-4c3ce4d170f2`, msg `421e479a`: "the majority
  of the refactoring , clean up old zombie discussions , internal reflections
  and refactoring jobs shoould be performed each 24h , starting from 20:00 till
  07:00 CET".

### 0.2 The window, in every clock the fleet uses

The rule is stated in Central European time: **night = 20:00 to 07:00
CET/CEST**, day = the rest. CET/CEST is read from the tz database zone `Europe/Berlin` (CET in winter,
CEST in summer); the code reads the hour with `TZ=Europe/Berlin date +%H`,
never a fixed UTC offset and never `TZ=CET`: box 1 has no
`/usr/share/zoneinfo/CET` (`ls` -> No such file or directory), so glibc reads
`TZ=CET` as a POSIX zone name with no offset, which is UTC (`TZ=CET date +%H`
-> `12` at 12:3xZ, 2026-10-29, n=1). Checked on box 1:
`TZ=Europe/Berlin date -d 2026-01-15T19:00Z +%H:%M%Z` -> `20:00CET`, the same
for `2026-07-15T18:00Z` -> `20:00CEST`; `2026-01-15T06:00Z` -> `07:00CET`,
`2026-07-15T05:00Z` -> `07:00CEST`.

| period | CET/CEST (the rule) | UTC | box-local `Europe/Helsinki` (EET/EEST) |
|---|---|---|---|
| winter (CET = UTC+1), e.g. today | night 20:00-07:00 | **19:00Z-06:00Z** | 21:00-08:00 |
| summer (CEST = UTC+2) | night 20:00-07:00 | **18:00Z-05:00Z** | 21:00-08:00 |

The EU switches CET/CEST and EET/EEST on the same dates, so in Helsinki time
the window is 21:00-08:00 the whole year. That matters because **crontab
fields run in the box's local zone**, not UTC: on box 1 `date` -> `Thu Oct 29
12:22:57 EET 2026` (n=1, 2026-10-29T10:22Z). Box 2's zone was not measured.
A cron line that must follow the window either uses Helsinki hours or (the
safe form, row B1) runs every N minutes and asks `do_spl_rhythm_phase`.

### 0.3 Baseline facts (measured 2026-10-29, tree `e3a00cecb`, n=1 each)

- Class share of the live lanes:
  `SPAWN_SHARE_FORMAT=line ./run -a do_spl_spawn_share` (csi-spl-orc, desk-cron
  checkout at `e3a00cecb`, 10:25Z) -> `share of 21 known live lanes (16
  unknown, left out): refactor 0 0% (band 20-30%: UNDER), bug 1 4% (band
  20-30%: UNDER), feature 20 95% (band 40-%: ok); 647 bypass(es)`.
  Refactoring is at 0% at mid-day: the bands alone do not produce refactor
  work; supply does (section 2.3).
- Idle discussions in prd tenant t1, not archived (`ENV=prd SQL="select
  count(*) filter (where last_at < now() - interval '3 days') as idle3, ...
  from topic_heads where tenant_id='t1' and not card_archived" ./run -a
  do_spl_db_query`, about 10:35Z) -> idle3 **7741**, idle7 **6443**, idle14
  **4158**, open total **9692**. `topic_heads` is rdb
  `0144_topic_heads.sql:62`; a soft archive is `messages.archived_at`
  (`0065_messages_archived.sql:16`). This count includes agent task topics;
  section 3.2 narrows it.
- No zombie-discussion cleanup exists: `git grep -lnE 'spool archive|archive --'
  -- csi-spl-orc/src/bash/scripts csi-spl-orc/cnf` -> no file. Topic archive
  exists only as a manual verb (`spool archive`,
  `csi-spl-api/src/go/spool-hub-api/internal/action/archive.go`, CLE-77869).
- No reflection job exists. The nearest thing is the round retrospective
  (`rounds-rulebook.md` R8, files `refactor-round-<N>-retro.md`, last
  `refactor-round-16-retro.md`), written per round, not per day.

## 1. Goals and non-goals

### 1.1 Goals

1. One shared definition of day and night (`do_spl_rhythm_phase`), read by
   every job that changes behaviour by hour.
2. At night the placer prefers refactor and bug rows (a band shift by hour,
   poll Q2 B), so the majority of refactoring and bug fixing runs 20:00-07:00
   CET while each 24 h share stays in the owner's 20-30% band, and the day
   keeps more room for features.
3. A nightly zombie-discussion sweep with a measurable definition.
4. A nightly reflection job that writes a review of the day and turns it into
   at most a few rows for the next night.
5. Owner-facing work keeps its promise round the clock: answers within 3 min
   (the unanswered sweep) are never moved to a window.

### 1.2 Non-goals

- No change to the role rotation cadence (spec 060, hourly), to the GC slots,
  or to the reliability checks (spec 146).
- No new work class; the classes stay `ci`, `refactor`, `bug`, `feature`.
- No quiet hours for the owner: the owner may post at any hour and is
  answered as by day.

## 2. Inventory: what runs on a clock today

### 2.1 How it was read

- Box 1: `sudo -u <box user> crontab -l` and `sudo -u <agent user> crontab -l`,
  2026-10-29T10:2xZ (box user: 56 `csi-spl:` lines; agent user: 1 line).
- Box 2: the same command, run by the orchestrator there on request, reply msg
  `99c83c38` at 10:22Z (box user: 62 `csi-spl:` lines plus lines of other
  projects, left out here; agent user: 1 line).
- Activity: the jobs' own logs under `/var/csi/csi-spl/` on box 1.
- "Today" says when the job runs against the window of 0.2; "24h" = every
  hour.
- Cost: agents started where the log shows it; tokens were **not measured**
  (the token-burn collector exists, row `token-burn`, but no per-job split of
  it was read for this draft).

### 2.2 The table

Only jobs that belong to, or are driven by, the orchestrator and dispatcher
roles (placing, rotation, sweeps, rounds, owner-facing timers). Pure box
upkeep is in 2.4, one line each.

| # | job (crontab tag) | where defined | schedule | boxes | what it costs | today | spec 166 |
|---|---|---|---|---|---|---|---|
| 1 | orchestrator rotation (`csi-spl:orch-rotate`) | `csi-spl-orc/src/bash/scripts/orch-rotate-cron.sh:4`; install `src/bash/run/spl-peer-crons.func.sh:8`; `specs/060-role-rotation/spec.md:19` (R3) | `5 * * * *` | 1, 2 | at most 1 new orchestrator session an hour; skips a young holder (`GATE SKIP young: pid ... 3158s old (< 3300)`, 10:05Z) | 24h | **stays** |
| 2 | dispatcher rotation (`csi-spl:dispatch-rotate`) | `src/bash/scripts/dispatch-rotate-cron.sh:5`; install `spl-peer-crons.func.sh:8` | `15 * * * *` | 1, 2 | at most 1 new dispatcher session an hour (`GATE SKIP young: the last rotation was 2779s ago`, 10:15Z) | 24h | **stays** |
| 3 | dispatcher heal (`csi-spl:dispatch-heal`) | `dispatch-rotate-cron.sh:6` | `1-59/3 * * * *` | 2 (not in box 1's crontab) | script; an agent only when a seat is dead | 24h | **stays** |
| 4 | lane rotation, every agent under 60 min (`box-cron:lane-rotate`) | `csi-spl-orc/cnf/box-crons/box-crons.manifest:24`; `src/bash/scripts/lane-rotate-cron.sh` | `* * * * *` | 1, 2 | box 1, 2026-10-28: 122 `START` lines (a new session each) in `lane-rotate/cron.log` | 24h | **stays** |
| 5 | GC agent (`box-cron:gc`) | `box-crons.manifest:32`; slots `csi-spl-orc/cnf/gc/gc.conf` (`slot 00 claude`, `slot 30 grok`, `GC_AGENT_CAP=180`) | every minute, acts at :00 and :30 | 1, 2 | 2 GC sessions an hour a box (box 1 `gc/cron.log`: `START ...0830Z... grok`, `0900Z claude`, `0930Z grok`, `1000Z claude` on 10-29), at most 180 s on each agent | 24h | **stays**; the night sweep (B6) is a script, not a GC task |
| 6 | unanswered sweep, owner answer in 3 min (`csi-spl:unanswered-sweep`) | `src/bash/scripts/unanswered-sweep-cron.sh:6`; install `spl-peer-crons.func.sh:9`; `SWEEP_MIN_AGE=3 SWEEP_ESCALATE_AGE=5` in box 1's line | `* * * * *` | 1, 2 | script, 1440 runs a day; agents only through the escalation | 24h | **stays** (goal 5) |
| 7 | asks timer, `ASKS STILL OPEN` re-raise | `src/bash/run/spl-asks-tick.func.sh:224`, run by the dispatch lease loop (not cron) | each lease-loop tick | every box with the lease loop | posts to every live DO seat | 24h | **stays** |
| 8 | placer: spawn queue, bands, supply blocker (`csi-spl:spawn-place`) | install `src/bash/run/spl-spawn-place-install-cron.func.sh:34`; bands `SPL_SPAWN_BANDS` `src/bash/run/spl-spawn-share.func.sh:25`; band pick `spl-spawn-place.func.sh:37-46`, `:263`; supply `:226-248`; rule home `csi-spl-doc/doc/md/fleet-rules-index.md:53` | `* * * * *` | 1, 2 | every lane placed is an agent; refactor 20-30%, bug 20-30%, feature rest, the same at every hour | 24h | **moves**: bands by phase (B2), supply lead (B3) |
| 9 | idle filler (`csi-spl:spawn-fill`) | install `src/bash/run/spl-spawn-fill-install-cron.func.sh:36`; classes `spl-spawn-fill.func.sh:145-153`; rule `fleet-rules-index.md:54` | `*/10 * * * *` | 1 | queues bug/feature issues when the queue is empty; latest tick: `the spawn queue is not empty (30 queued, 0 placing): nothing to fill` | 24h | **moves**: the night fill takes bug issues only (B4, poll Q2 B) |
| 10 | refactor / bug rounds (planner, rows, reviewer seats, retro) | `csi-spl-doc/doc/md/rounds-rulebook.md` 1.4 (continuous, no owner go), R8 (retro, then the next planner), R10 (hourly placement check); last plan `refactor-round-17-plan.md` | no clock: started by the dispatcher on the supply blocker or the previous retro | either | round 16: 10 actions, "2 row lanes in parallel" | whenever | **moves**: planner by day, rows at night (B3) |
| 11 | security round queue (`csi-spl:security-round`) | install `src/bash/run/spl-security-round-install-cron.func.sh:36` | `30 * * * *`, acts when `date -u +%u%H` = `505` (Fri 05:30Z) | 1 | one round a week | night in winter; day in summer (05:30Z is after 05:00Z) | **stays weekly**, pinned to the phase (B7) |
| 12 | owner digest (`box-cron:owner-digest`) | `box-crons.manifest:27`; cnf `csi-spl-cnf/csi-spl/prd.env.yaml:477` (`hour: 9`, `timezone: Europe/Helsinki`) | `7 * * * *`, posts once a day at 09 Helsinki (07:00Z winter) | lease holder's box | script, one post | day | **stays**; links the reflection (row 20) |
| 13 | topic status cards (`box-cron:topic-status-card`) | `box-crons.manifest`, row `topic-status-card` | `3-59/5 * * * *` | 1 (not in box 2's crontab); acts on the lease holder's box | script; a card per topic where an issue OR a spawn ask moved (an ask-only topic carried over by the archived follow-up, SPL-5542), one row per ask: state, lane, landed sha ("placed" only while the lane is live, else "lane <state>": the desk reply refuses an ended lane said placed, which held 80e54ed8's card off from 11-17 to 11-24); plus ONE new post per issue of the topic that turned done and landed inside the window: key, landed sha, live on dev / prd or not yet (SPL-6433; the card is an edit of an older message and tells the topic nothing new). The place in line moving alone edits a card at most once every 30 min, and the place says from when it is (SPL-9917, spec 206 section 4i). A result the hub refuses as a duplicate (desk reply exit 7, duplicate_to_human: the person got the same text in the last 24 h, e.g. from the issue's other topic) is final: the keys go to `<topic>.done` with one INFO and are not tried again (SPL-7107: d6c53e6f was refused 5 times in 30 min on 12-02, every refusal retried). An archived topic gets that post in the topic itself: archive is per message, the new post is an unarchived row. A night-reflection issue (title "Lane brief: the night's reflection ...", the B8 lane's brief heading) is left out of every card: until SPL-7694 it linked every origin topic of the night, and it always ends diss, so a topic where only such an issue moved gets no card change and no new card (SPL-7538: 7 such rows in 91992830, and a new card in 7653cb85 after the owner closed it). By hand, `--print --topic <uuid>` prints one topic's card whatever its age, with its open forms and a Waits line; an owner's status ask is answered from it (SPL-6835, runbook-dispatcher.md section 3) | 24h | **stays** |
| 14 | issue closer (`box-cron:issue-close-landed`) | `box-crons.manifest:28` | `*/5 * * * *` | 1, 2 | script | 24h | **stays** |
| 15 | done-claim check (`box-cron:done-claim-check`) | `box-crons.manifest:29` | `*/5 * * * *` | 1, 2 | script | 24h | **stays** |
| 16 | QAS CI accept (`box-cron:qas-ci-accept`) | `box-crons.manifest:26` | `23 * * * *` | 1, 2 | script | 24h | **stays** |
| 17 | CI red note (`box-cron:ci-red-note`) | `box-crons.manifest:22` | `*/10 * * * *` | 1, 2 | script; CI fix rows go to the queue head (`ci`) | 24h | **stays** |
| 18 | issue key rate (`box-cron:issue-key-rate`) | `box-crons.manifest:31` | `53 6 * * 1` (Mon 06:53 local) | in the manifest, in neither crontab read | script | day | **stays** (not installed: reported, section 6) |
| 19 | zombie-discussion cleanup | none (0.3) | none | none | none; 6443 t1 topics idle 7+ days | none | **new**: B5, B6 |
| 20 | reflection job | none (0.3) | none | none | none | none | **new**: B8 |
| 21 | weekly full scan (`csi-spl:weekly-full-scan`) | install role `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml:69` | `0 17 * * 5` (Fri 17:00 Helsinki = 15:00Z winter) | 1 | the slow scanners, CPU on the runner box | day | **moves** to Fri 21:00 Helsinki (B7) |
| 22 | merged-branch prune (`csi-spl:git-prune-merged`) | install `src/bash/run/git-prune-merged-install-cron.func.sh:25` | `47 * * * *` | 2 | script | 24h | **stays** |
| 23 | round branch prune (`do_git_prune_round_branches`) | `src/bash/run/git-prune-round-branches.func.sh`; run by the retro lane (R8) | no clock | the retro lane's box | script | with the retro | **moves** with the retro to the night |
| 24 | graft index refresh / final (`box-cron:graft-index-*`) | `box-crons.manifest:18-19` | `*/15 8-19 * * *`, `0 20 * * *` (Helsinki) | 2 | script | day, final at 20:00 Helsinki | **stays** (already day-only) |

### 2.3 What the inventory says

- Nothing role-related changes by hour except rows 11, 12, 21, 24 (fixed
  clock times). The placer, the filler and the rounds run the same at 03:00
  as at 14:00.
- The refactor band does not fill itself: the placer only *orders* queued
  rows; when no refactor row is queued it sends one supply blocker an hour
  (`spl-spawn-place.func.sh:226-248`) and the dispatcher must start a round.
  At 10:25Z refactor was 0%. A night band without supply would change
  nothing, so B3 moves the supply ahead of the night.
  Since row B11 (SPL-8808) the supply step queues refactor rows itself from
  the backlog's todo refactor issues when the 24 h share is under its floor;
  the band still only orders rows already queued.

### 2.4 Box upkeep (not role work, all stay)

Listed so the inventory is complete; both boxes unless noted. The spec 146
reliability rows `rel-*` (`box-crons.manifest`, under its `# reliability
round` comment): systemd-unit, reboot-required (`7 4 * * *`), cert-expiry
(`13 6 * * *`), external-api, tmux-health, orphan-process, docker-prune,
gh-runner, clock-sync, cron-snitch, box-beat. Also: box-restart (`--at '0
04:30 Europe/Helsinki'`, `src/bash/scripts/box-restart-cron.sh:6`, night
already), desk-reconcile (dev `*/3`; prd `1-59/5` box 1, `1-59/3` box 2),
agent-identity-reconcile, spawn-remote, wd-start, box-stats, go-cache-prune,
disk-headroom, box-disk-sweep, disk-growth (03:23 UTC, hourly tick through `cron-zone-gate.sh`), docker-prune (`23 4
* * 0`), cost-rollup (`0 5 * * *`), box-state-backup (`41 2 * * *`, box 2),
msg-unreadable (`17 7 * * *`), box-save-sessions, agent-login-check,
login2-sync, uplink-probe, reverse-tunnel (box 2), token-burn,
push-orphan-check, restore-drill-red-note, agent-id-reap, fx-rates-fetch,
weekly-limit-alert, archived-seats-free, file-streams, poll-ack (box 1),
env-order (box 1), gh-runner-cpu-budget, shadow-feed (box 2), ci-overflow
(box 2), box-update (box 2), vendor-terms-check, and the agent user's
tmp-scratch-sweep (`17 * * * *`).

## 3. The rhythm

### 3.1 Day and night

| | day: 07:00-20:00 CET/CEST (06:00Z-19:00Z winter) | night: 20:00-07:00 CET/CEST (19:00Z-06:00Z winter) |
|---|---|---|
| owner answers | within 3 min (unanswered sweep, row 6) | the same, within 3 min |
| placer bands (B2) | refactor **10-20%**, bug **15-20%**, feature the rest (60-75%) | refactor **40-60%**, bug **30-40%**, feature the rest (0-30%) |
| idle filler (B4) | bug and feature issues, as today | bug issues only (poll Q2 B) |
| owner-approved bypass rows | placed as today | placed as today (poll Q6 A) |
| refactor rounds (B3) | the planner and its panel | the round's row lanes, reviewer seats, the retro |
| new jobs | none | zombie sweep (B5, B6), reflection (B8) |
| rotation, GC, CI fixes | as today | as today |

**The 24 h shares stay in the owner's bands** (refactor 20-30%, bug 20-30%,
feature the rest; `fleet-rules-index.md:53`). The owner chose poll Q2 B: bugs
shift to the night with refactoring, and the day keeps more room for
features. With 13 day hours and 11 night hours and the same lane count, the
time-weighted 24 h shares are:

| class | day band | night band | 24 h, low ends | 24 h, high ends |
|---|---|---|---|---|
| refactor | 10-20% | 40-60% | `(13 x 10 + 11 x 40) / 24 = 23.75%` | `(13 x 20 + 11 x 60) / 24 = 38.3%` |
| bug | 15-20% | 30-40% | `(13 x 15 + 11 x 30) / 24 = 21.9%` | `(13 x 20 + 11 x 40) / 24 = 29.2%` |

The refactor high end is over 30%, so the share report (B2) also prints the
**last 24 h weighted share** per class, and the placer stops preferring a
class at night once its 24 h share reaches 30% (refactor or bug alike). The
night then carries the bigger part of the refactoring and the bug fixing,
which is what the owner asked ("the majority"); features get 60-75% of the
lanes by day and 0-30% at night. CI fix rows keep the queue head at every
hour, and owner-approved feature bypass rows are placed at any hour as today
(poll Q6 A), outside the bands.

**Work windows** (row B9, owner HUM-10 t1 e4b7878a msgs 2a349537 and
7f37902a, 2026-11-30; row B10, t1 b15f4059, 2026-12-03): on top of the day
band, a class of work held by its window (cnf `env.rhythm.work_windows`;
default refactor and every perf round seat Monday to Friday from 08:00 to
20:00, bug never) has no row placed and its running lanes closed, then
restored at 20:00; a refactor or perf lane's R7 or panel seat is held with
it, and the round planner gets no exemption (poll 8c709e90 answer A). In those hours the day's refactor band is
not sought (the supply blocker for it is silent); on Saturday and Sunday the
table above holds as written. A **blocker** is outside every work window
(SPL-7709, owner msg 6ab8dfbf: "The rule should be for non-blockers only"):
a brief with a `Blocker: <why>` header line is never held or closed by one,
and its queued row is placed ahead of the class bands (msg ae03e77c: "it gets
prioritized").

**The share report** (`do_spl_spawn_share`, SPL-9911, owner msg 8e8916d1):
while the refactor window holds, the refactor row of the live share says
`held: work window refactor (<window>)` after its verdict, read from the same
table as the placer. The bypass list (markdown and json) holds the last 24 h;
`SPAWN_SHARE_BYPASS_HOURS=<hours>` lists more. The first line of the markdown
report, the one-line format and the json's `bypass_total` count every bypass
of all time (the hub's rows and this box's bypass log).

### 3.2 A zombie discussion, measurably

A **zombie discussion** is a topic whose topic head (rdb `topic_heads`)
satisfies **all** of:

1. `not card_archived`;
2. `last_at < now() - 7 days` (poll Q1 A; cnf `env.rhythm.zombie_idle_days: 7`);
3. no hub ask on it in state open, acked, queued or placing
   (`do_spl_asks_open`);
4. no live lane on it (`do_spl_lane_map`: no lane whose task or brief names
   the topic uuid);
5. no open issue (`eval`, `todo`, `wip`, `blocked`, `onhold`, `qas`) that is
   linked to this topic (its `discussions`, SPL-9658), or whose description
   carries `Source: /t/<uuid>` of it (spec 135 Q4);
6. not a DM thread (`dm_last_at IS NULL`) and not in `topic_priorities`.

The sweep **archives** a zombie (the soft card archive of rdb 0065, which
`unarchive` reverses) and never deletes one; a new post brings it back as
today. Each night it archives at most `ZOMBIE_MAX` = **500** topics (poll Q3
A; cnf `env.rhythm.zombie_max: 500`), oldest first, one log line per topic. The first night runs as a dry-run report only,
sent to the dispatch holder.

Size, for the cap: 6443 t1 topics are idle 7+ days today before conditions
3-6 (0.3). At 500 a night that backlog drains in 13 nights.

### 3.3 The reflection job

A **reflection** is a written review of the last 24 h, made once a night,
in the first quarter hour of the window (19:15Z winter):

- **Gathered mechanically** (one action, no tokens): CI reds per job
  (`CI_GATE_CREATED=<since>..<until> CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`,
  csi-spl-iac: every gate run created in the window, and a line that says so
  when a cap or a failed read left some out, SPL-10232), the failed and timed-out master runs of every other workflow
  (SPL-9831), reverts on master (`git log --since=24.hours
  --grep='^Revert'`), lanes that ended without landing (lane issues ended
  `diss`), the owner's messages in t1 in the window (ids only), the class
  share and the 24 h share (B2), and the zombie count (B6).
- **Written by one lane** (class `refactor`, kind `specs_and_docs`, its main
  vendor, the backup when out): it reads the gathered file, marks which owner
  messages were **corrections** (the owner saying a rule was broken or a
  result was wrong), each with its msg id, and writes: reds, reverts, owner
  corrections, what each correction asks the fleet to change, and at most 3
  proposed rows (refactor or bug) with an `Epic:` and `Spec:` line each.
- **Where it goes** (poll Q4 A): a Qto doc page per day in the system
  workspace, **never git**: the repository is public and the owner's messages
  may carry private matter. The page is the agents' own record.
- **What HUM-10 receives** (SPL-9609; owner HUM-10, t1 20199f5c msg 43cf96c4:
  "Instead of an ND file, present a simple message card, a nicely formatted
  one"): ONE message card a night, in the ONE reflection discussion of `#reports`
  that every night uses (SPL-9733, cnf `env.rhythm.reflection_discussion`).
  The card: a title, one table with at most 4 rows of
  numbers, `What to remember` with at most 3 one-line bullets and issue
  links, one `checked:` line. No attached file, no page id, no link to the
  page. The lane writes it, the dispatch holder posts it.
- **The proposed rows** go to the spawn queue
  with `SPAWN_CLASS=refactor|bug` through the normal enqueue gates, so they
  run the same night. The next morning's owner digest (row 12) links the
  page.

## 4. Behaviour in detail

1. `do_spl_rhythm_phase` prints `day` or `night` and exits 0. It reads cnf
   `env.rhythm` (`timezone: Europe/Berlin`, `night_start: 20`, `night_end: 7`;
   the sweep's `zombie_idle_days: 7` and `zombie_max: 500` live there too) and
   honours `RHYTHM_NOW=<ISO-8601>` for tests. Every row below calls it; no
   job does its own hour arithmetic.
2. The placer reads the phase each tick and takes its bands from
   `SPL_SPAWN_BANDS_DAY` / `SPL_SPAWN_BANDS_NIGHT`; the share report prints
   the phase, the bands it used and the last 24 h weighted share.
3. Supply lead: from 2 h before the night the supply check asks for refactor
   rows when fewer than twice the night's refactor lanes are queued, so a
   planner (day) has rows ready at 20:00 CET.
4. A once-a-night job runs from a cron line every 15 min and acts only when
   the phase is `night`, only on the dispatch lease holder's box, and only
   once per night (a stamp file per night date), the guard the owner digest
   uses.
5. Weekend (poll Q5 A): the same window every day, seven days a week; no
   weekend case in `do_spl_rhythm_phase`.

## 5. Build rows

Every row lands with its tests, a red control that fails on today's tree, and
its docs in the same commit (spec 135 lane rules). Files are disjoint per
batch.

| row | slug | files | test and red control |
|---|---|---|---|
| **B1** Implemented `2f46fc829` (SPL-4322) | `s166-b1-rhythm-phase` | `csi-spl-orc/src/bash/run/spl-rhythm-phase.func.sh` (new); `csi-spl-cnf/csi-spl/all.env.yaml` (`env.rhythm`); `csi-spl-cnf/src/python/conf-validator/EnvModels/all.py`; `csi-spl-orc/src/bash/tests/spl-rhythm-phase.tst.sh` (new); `csi-spl-doc/doc/md/fleet-rules-index.md` (new row) | `RHYTHM_NOW=2026-01-15T18:59Z` -> day, `2026-01-15T19:00Z` -> night, `2026-07-15T18:00Z` -> night, `2026-07-15T05:00Z` -> day, `2026-01-15T06:00Z` -> day. **Red:** a variant with a fixed `+1` offset fails both July cases. A variant reading `TZ=CET` fails the 19:00Z winter case on a box with no `zoneinfo/CET` (it reads 19, not 20). conf-validator refuses `night_start` outside 0..23. |
| **B2** Implemented `9e278c273` (SPL-4499) | `s166-b2-bands-by-phase` | `csi-spl-orc/src/bash/run/spl-spawn-share.func.sh`; `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` (band pick only); `csi-spl-orc/src/bash/tests/spl-spawn-share.tst.sh`; `csi-spl-orc/src/bash/tests/spl-spawn-place-argmax.tst.sh`; `fleet-rules-index.md` row at line 53 | bands day `refactor 10-20, bug 15-20`, night `refactor 40-60, bug 30-40`. At night with refactor 35% and one refactor and one feature row queued, the placer takes refactor; at night with bug 25% and one bug and one feature row queued, it takes bug; by day both inputs take feature; last 24 h refactor share at 30% -> the night takes feature over refactor (the same for bug); an owner-approved bypass row is placed at night as by day (Q6 A). **Red:** on today's tree both night cases take feature (one band set). **As built:** the 24 h share is the mean of the live-share samples of the last 24 h (`<asks dir>/share.24h.tsv`, one at most every `SPAWN_SHARE_SAMPLE_MIN` = 10 min, taken by the placer when due); a capped class waits behind the feature rows; `SPAWN_SHARE_BANDS` pins one band set (tests). The supply blocker keeps the owner's 24 h floor (20%, the share's `.h24`) at any phase: a supply change is row B3's. A phase that cannot be read is reported `unknown` and judged by the day bands. Red measured on `e0c06c9b3`: the night refactor case, the day case and both 24 h cap cases fail; the night bug case (25%) passes there, since the old 20-30% band already prefers it, so its red is the day case. |
| **B3** Implemented `ccb439ad7` (SPL-4518) | `s166-b3-supply-lead` | `spl-spawn-place.func.sh` (supply block only, after B2 lands); `csi-spl-orc/src/bash/tests/spl-spawn-place-supply.tst.sh` (new); `csi-spl-doc/doc/md/rounds-rulebook.md` (1.4: planner by day, rows by night) | 2 h before the night with 0 refactor rows queued the holder gets one blocker naming the night; at noon with the same queue only today's hourly one. **Red:** today no blocker is sent ahead of the night. **As built:** the lead is the window where `do_spl_rhythm_phase` says day at now and night at now + `SPAWN_SUPPLY_LEAD_MIN` (120; 0 = off); "the night's refactor lanes" = the night band's refactor floor (40%) of the known live lanes, at least 1; the blocker (`SPAWN SUPPLY LEAD: the night of <UTC date> ...`) goes once per night (`<asks dir>/.share.refactor.lead`) and counts as that hour's refactor supply blocker; it also asks when refactor is inside its 24 h band. Outside the lead the noon blocker is byte-for-byte the old one (test case 2). Red measured on `58f6c3db3`: cases 1, 3 (July), 5 (7 queued), 6 (in band) and 8 (cnf `night_start` 21) fail. |
| **B4** Implemented `e0c06c9b3` (SPL-4502) | `s166-b4-fill-by-phase` | `csi-spl-orc/src/bash/run/spl-spawn-fill.func.sh`; `csi-spl-orc/src/bash/tests/spl-spawn-fill.tst.sh`; `fleet-rules-index.md` row at line 54 | at night with one `feature` and one `bug` issue todo only the bug is queued (poll Q2 B); by day both classes as today. **Red:** today the night tick queues the feature. |
| **B5** | `s166-b5-hub-zombie-list` | `csi-spl-api/src/go/spool-hub-api/internal/hub/` (a read-only list of idle topic heads: `idle_days`, `limit`; conditions 1, 2 and 6 of 3.2 in SQL) and its `_test.go` on Postgres | a topic idle 8 days -> listed; idle 8 days but archived, a DM, or prioritised -> not listed; idle 6 days -> not listed with `idle_days=7`. **Red:** the endpoint does not exist (404). **Implemented** (SPL-4323): `GET /v1/operator/zombie-topics?idle_days=<1..3650, 7>&limit=<1..5000, 500>` -> `{as_of, idle_days, limit, idle_before, topics: [{task_id, last_at}]}`, oldest first; the operator workspace's admin or the operator service account (the fleet-load doors); `hub/zombie_topics.go`, the SQL in `store/zombie_topics_postgres.go` (the memory store answers 501); landed `a59be211a` (W1 test `02070428f`), served on dev and prd as v6.8.4 since 2026-10-30. `&order=newest` (default `oldest`, SPL-5520) lists the young end first for the daily archive suggestion (spec 041 section 7); `&scope=open` (default `all`, SPL-5520 R7 W4) leaves out a topic in no channel, in `#lobby`, in a member-only, humans-only, AI-off or private-scope channel, or with a private-scope line; a bad `order` or `scope` is 400; the answer carries `order` and `scope` next to `idle_before`, and each topic its `last_msg_id` (the topic head's latest line, SPL-5520 R7 delta W1: the archive suggestion keeps a topic whose box tail does not end on it). |
| **B6** Implemented `40a6587cd`, `bbbff1f4e` (SPL-4519) | `s166-b6-zombie-sweep` | `csi-spl-orc/src/bash/run/spl-zombie-topics.func.sh` (new: conditions 3-5 against asks, lane map and issues; `DRY_RUN=1` default; `ZOMBIE_MAX`); `csi-spl-orc/src/bash/scripts/zombie-topics-cron.sh` (new); `csi-spl-orc/cnf/box-crons/box-crons.manifest` (row `zombie-topics`, `*/15 * * * *`); `csi-spl-orc/src/bash/tests/spl-zombie-topics.tst.sh` (new); `csi-spl-doc/doc/md/gc-agent.md` (pointer) | a fake hub list of 3 candidates, one with an open ask and one held by a live lane: only the third is archived; by day nothing runs; a second tick the same night does nothing; `DRY_RUN=1` archives nothing. **Red:** the archive call for the topic with the open ask. Needs B1, B5. **As built** (SPL-4519): `do_spl_zombie_topics` reads the B5 list as the env's project service account (`idle_days` and `zombie_max` from cnf `env.rhythm`, up to 5000 candidates), drops a candidate named by an ask in state open, acked, queued, placing or needs_owner (its `topic` or `summary`), by a live lane (`topic`, `scope`, `files` and its brief: `dispatch/briefs/<slug>.md`, its seed `<id>/lifetime/prompt.txt` and the brief files the seed names) or by an issue in eval, todo, wip, blocked, onhold or qas that is linked to it (`discussions` of the issue list, SPL-9658) or whose description carries `Source: /t/<uuid>` anywhere (the backfill writes it mid-text). A topic is named by its full uuid or by its first 8 hex digits as a whole token (the relay task `dispatch-<topic8>`: 1529 of 5449 asks in the box-2 journal, R7 W1); a collision only keeps a topic. It archives the rest oldest first through `do_spl_topic_archive` as the dispatch holder. A list it cannot read, or a lane map or ask book that read only this machine (hub `off` or `unreachable`), or an issue list that is cut (a cursor left, fewer issues than its `total`) or came without its links, stops the night with no archive and no stamp. The night's stamp is the rhythm-zone date, the day before when the hour is under `night_end` (the DST fall-back morning stays one night). **Known gap:** a live lane whose brief is not on the box (on 2026-10-31, 220 of the 260 live rows of box 1's map had neither a brief nor a seed there, n=1) is judged by its hub row only; the log names those lanes and the night's note counts them. The stamp is written on a `DRY_RUN=1` night too: `ZOMBIE_DRY_RUN=0` set mid-night takes effect the next night (or run once with `ZOMBIE_FORCE=1`). One summary note a night goes to the dispatch holder (from `LEASE_ORCH`, task `dispatch-zombie-sweep`). The cron line passes `DRY_RUN=1` unless the dispatch `lease.conf` says `ZOMBIE_DRY_RUN=0` (the orchestrator holder's switch). Red controls in the test are code variants (cases 2, 11, 12): no ask keep, full-uuid match only, no brief read; each archives the kept topic and the test sees the call. |
| **B7** Implemented `42e062de1` (SPL-4506) | `s166-b7-fixed-clocks` | `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml` (weekly full scan to Fri 21:00 Helsinki); `csi-spl-orc/src/bash/run/spl-security-round-install-cron.func.sh` (act on Friday in phase `night`, not on `%u%H = 505`); their tests | the security round acts on a Friday 02:00Z in July (night) and not on Friday 05:30Z in July (day). **Red:** today it acts on Friday 05:30Z in July. **Implemented** (SPL-4506): the line acts on a UTC Friday when `./run -a do_spl_rhythm_phase` says night (the queue is idempotent per date, so one round a Friday); the weekly scan line is `0 21 * * 5` in `install-weekly-full-scan-cron.func.sh`, which owns the hour (the role runs that action). A box picks it up when its line is re-installed: `DRY_RUN=0 ./run -a do_spl_security_round_install_cron` (orch holder's call) and the satellite role, each with the owner's go. |
| **B8** Implemented (SPL-4894) | `s166-b8-reflection` | `csi-spl-orc/src/bash/run/spl-reflection-gather.func.sh` (new); `csi-spl-orc/src/bash/scripts/reflection-cron.sh` (new); `box-crons.manifest` (row `reflection`, after B6); brief template `csi-spl-orc/src/bash/features/dispatch/brief-reflection.tpl.md` (new); `csi-spl-orc/src/bash/tests/spl-reflection-gather.tst.sh` (new); `csi-spl-doc/doc/md/runbook-dispatcher.md` (pointer) | on a fixture repo with one revert and a fake CI report with 2 reds the gathered file lists all three and the window's owner msg ids; the enqueued brief carries `Class: refactor`, `Epic:` and `Spec:` lines and passes the enqueue gate; nothing is written to git. **Red:** the same brief without its `Spec:` line is refused by the existing gate, and the test sees the refusal. Needs B1. **As built** (SPL-4894): `do_spl_reflection_gather` acts in phase night, on the dispatch holder's box, once a night (the night named as B6 names it, `spl_zombie_night`; stamp `reflection.last`). It writes `<spool root>/dispatch/reflection/<night>.md`: the CI reds of `do_report_ci_gate` (failed runs created in the last 24 h; a job stopped by the gate's fail-fast is counted on one line, not listed, SPL-5648), then the failed and timed-out runs on `master` of every other workflow in the same window (SPL-9831: the gate's report reads `10_ci-quality.yml` only, so on 2026-12-27 it left out the failed scheduled runs 52049832128 and 52050102197, the second one, the nightly backup, red 13 nights in a row): one line per run with its id, time, sha, workflow file, event and failed jobs, and for a scheduled one `<n> red in a row`, counted back to its last green scheduled run (`at least` when the last 100 hold none; a cancelled run with no timeout neither counts nor ends the row); a job past its `timeout-minutes` concludes `cancelled` on GitHub, so a cancelled run is listed when a job's annotation names the timeout; a pull request's run is left out; a list, a run's jobs or a row that cannot be read says `not read` and why (test 24, red control: the old gather lists none of them), the reverts of `origin/master` in the window (after a fetch): a commit whose subject starts with `Revert`, as `git revert` writes it, or with `revert(<scope>)!?:` / `revert:`, as the fleet's commit rules write it (the closer's `REVERT` in `issue-close-landed.py`; SPL-7897: the filter `$4 ~ /^Revert/` read one word and the 2026-12-13 gather said `(none)` past `4f9ec37e8 revert(wui, SPL-7835): ...`; test 22, red control: that filter lists only the `Revert "x"` commit), never a body line (SPL-6639: `--grep='^Revert'` read every line of the message and on 2026-11-26 listed 6a8907804, a feat whose body said `Reverted: postgres PASS`; test 20, red control: the old grep lists both), the issues ended `diss` in the window (each `by <actor>`, its `updated_by`, when the diss was the issue's last write; else no `by` and one line saying why, SPL-5648), archived ones included: the read asks `--status diss,archived --sort updated --limit 100` (the pseudo status `archived` matches archived rows of every status, so only the `diss` ones are kept) and an archived line says ` (archived)` after its time and actor; it follows `next_cursor`, 100 a page (500 rows can pass the CLI's 1 MiB frame limit), up to the first page with an archived issue updated before the window (the hub lists every live issue before the archived ones, so an old live one ends nothing), never the whole archive, and a page that fails makes the section `(not read: ...)`, never a short list (SPL-9290; test 15c, red control: the one-page read lists 59 of 225) (SPL-8476: on 2026-12-17 the diss-only read listed 1 of the 29 issues set diss in the window, the other 28 were archived; test 15b, red control: the old read lists only the live one and marks nothing), the msg ids posted by an owner of the lease's workspace (a READ ONLY hub DB read as the env's project SA: `messages` whose author's role set, `tenant_member_roles`, holds a tenant-owner role or `admin`: the owner runs t1 as `admin`, SPL-5460; a tester is left out), only the posts the owner typed: a generated one is never listed, and each generated kind is one `(generated, not listed: N ...)` count line (SPL-7311: in the window of 2026-12-03, prd db, 127 of the 227 owner posts were generated, 84 status-check prompts, 37 pause / resume cards, 4 mention notices, 2 loop firings, all of `kind` note or task, and 9 of the 18 origin topics held only those; the 84 prompts were one multicast of the status check prompt to 39 topics at 19:06Z, before the AI action existed, and 45 `Check report status` AI actions; a loop firing is told by `messages.loop_id` and a multicast copy by `messages.mc_id` (a fifth count line, checked last, so an AI action run as a multicast counts as an AI action; the cost: a multicast the owner really typed is counted, never listed, so its msg ids are not in the reflection), the structured markers; the other three carry none, so the SQL reads their writer's fixed leading text: `**AI action: <name>** (ai-action=<key>):` (WUI `msg-ai-actions.mjs`), `Agents paused|resumed on this discussion by @` (hub `topic_pause.go`) and `<ID> needs you in <link>: "` (WUI `mention-poke.mjs`, the hub's `pokeRe`), where `<link>` is `<origin>/t/<task>` or, for a mention in an issue, `<origin>/issues?issue=<KEY>` (`mentionPokeRun.ts`; R7 W1: the first build read only the `/t/` form and listed an issue mention as typed; test 13b row 7, red control: the `/t/`-only pattern lists it); a topic with only generated posts is therefore no origin topic; measured on that window with the new SQL: 45 AI action, 37 pause, 4 mention, 2 loop, 39 multicast, 100 typed; tests 21 and 13b, red control: the old SQL's three columns list all six), the share line of `do_spl_spawn_share`, the last `OK zombie sweep` line of B6's log, and the stalled wip issues (section 7, SPL-5825, owner msg 8389d2d8: the owner had to ask for spec 169's status: no lane and no queued row since 11-12, and nobody had said so): each issue in `wip` that no live lane of the fleet lane map names (`issue_key`, `origin_issue`, scope, topic, branch), no ask in `open`, `acked`, `queued`, `placing` or `needs_owner` names (summary, topic, placement) and no commit message (subject or body, b14-01) of the last 72 h names, on `origin/master` or on an `origin/review/*` branch and not on `origin/master` (SPL-6642: on 2026-11-26 the section named SPL-6588 and SPL-6589 stalled while lane c-068 had them built on a pushed review branch, waiting for its R7; one `git log --remotes='origin/review/*' --not origin/master --since=<cutoff>`, the refs as of the box's last fetch; 398 review branches, 131 commits in the window: about 0.03 s; test 16c, red control: without that read the review-only key is listed), one line each with its key, its title cut to 80 chars and the date of the last commit naming it or `none` (a lane map read LOCAL-ONLY is not read; a judge that exits non-zero is one more `(not read: the judge failed: ...)` source, b14-01); a wip epic (`kind = epic`) is never listed and the epics left out are counted on one `(N epic(s) left out)` line after the list (SPL-7285, ruling c-001 d71a1645: on 2026-12-03, prd db, 36 of the 46 listed wip issues were epics, 15 of them carried by open child issues; spec epics are what briefs file under, so a childless one is not stalled either; the issue JSON's `kind`, no extra read; test 16d, red control: the judge without its epic lines lists all three); a source that cannot be read is one `(not read: ...)` line carrying the failed reader's last stderr line (else its last stdout line, where `do_log` writes), cut to 200 chars; sections 3 to 5 mask the state dir, the home dir and any key path in it (`spl_reflection_why`, SPL-5469). It then queues one lane `reflection-<night>` (`SPAWN_CLASS=refactor`, `SPAWN_KIND=specs_and_docs`) through `do_spl_spawn_enqueue`, its brief rendered from `brief-reflection.tpl.md` with the gathered file inside (a lane on another box has no spool file to read). The paste is bounded so the lane can start (SPL-6633: on 2026-11-26 section 4 held 380 owner messages, the brief was 76870 B and `brief-token-estimate.sh` refused the start, seed + brief over its 16000-token budget, 64000 B): `spl_reflection_paste` pastes the whole file, byte for byte, while it is at or under `REFLECTION_BRIEF_GATHER_BYTES` (24000 B: with the 4 KB template and that night's 10 KB seed about 10000 tokens); over it, section 4 is grouped per topic (`- topic <uuid>: <n> owner msg(s), <first> .. <last>`, newest first; the lane reads each topic's owner messages on the hub with `spool tail --task <topic>`, from any box), and while still over, every section keeps its first k item lines (k halved each round, a line cut to 240 chars) and counts the rest on one `(N more line(s) not pasted ...)` line naming the whole file on the queuing box, which is never cut. The budget is unchanged. Test 19: a quiet night pastes as before; 500 owner messages in 60 topics (grouped) and 400 in 400 topics with 60 CI reds (grouped, then capped) pass the estimate with a 10180 B seed; the old paste-all fails it, rc 3. The vendor is `do_spl_lane_mix` with `LANE_MIX_SENSITIVE=1` (the owner's messages may carry private matter: the data rule), so claude, grok or mistral only; none, nothing queued. `DRY_RUN=1` (the cron's default) gathers and prints the brief; the orch holder switches it on with `REFLECTION_DRY_RUN=0` in the dispatch `lease.conf`. **The trigger, in plain words** (SPL-9733; owner HUM-10, t1 1b31d6b1 msg e80d9623: "how are they triggere, configure hte loop which was triggering them into this discussion"): the box cron row `reflection` (`box-crons.manifest`, every 15 minutes, `reflection-cron.sh`) runs `do_spl_reflection_gather`; it acts only in the night phase (from `night_start` 20:00 Europe/Berlin, so the first tick after 19:00Z in winter), only on the dispatch holder's box, and once a night; that run gathers the file and queues the night's one lane. **The fixed discussion**: its `Topic:` and `Discussion:` lines are ONE discussion of `#reports` for every night, cnf `env.rhythm.reflection_discussion` (`1b31d6b1-4303-4834-a417-9e3eb43c60ef`, the owner's discussion; the validator knows the key, a full lowercase uuid). No discussion per night is opened and the gather posts nothing in it. A fixed id went dead twice (SPL-5646 archived; SPL-9395 its messages moved away, and the key was taken out for a topic per night in `#spool-hub-ops`), so with `DRY_RUN=0` `spl_reflection_discussion` reads it on the hub before anything is gathered: live = taken; archived = opened again as the dispatch holder's seat (`do_spl_topic_archive MODE=unarchive`; the owner's order keeps it alive); the hub holds no message of it (`spl_spawn_links_unknown`, SPL-9316: the archive read answers any full uuid back as live), the hub does not answer, or the cnf has no full uuid = one FATAL line, ONE blocker line to the dispatch holder (`spool-send.sh`, task `dispatch-reflection-<night>`, once a night: a mark under the reflection dir), nothing gathered or queued, and never another discussion; the next tick tries again. `DRY_RUN=1` reads the cnf only. Every night's row keeps its own ask id and slug `reflection-<night>`, so a second night in the same discussion is queued while the first night's lane is live or done, and section 8 ends an earlier night's issue only when no live lane or ask names it, never because of the shared discussion; a retry the same night posts nothing and puts the same ask (tests 12, 12c to 12e; red on origin/master 838d5659d5: it opened a topic per night and named it). The commit-links gate passes a commit only when its issue links another discussion (owner HUM-10, t1 ef94396b msg 61bf7791), so a row lane filed on that topic alone failed its push (SPL-5826). The brief therefore lists the night's **origin topics** (SPL-5829): the topics of the owner messages, newest first, without the night's own topic, the backlog topic, a relay hash and any topic archived or whose archive state cannot be read; the lane's own issue never links them (SPL-7694, owner HUM-10, t1 8bdf63d0 msg 8eb8b0e9: "the reflection links only its own page, never the topics it read"; one night's issue had linked 14 owner topics): the reflection discussion of `#reports` (SPL-9733; a topic per night in `#spool-hub-ops` from SPL-9395 until then) is its issue's only link; the lane names the origin topics on the page as links only; HUM-10 gets one message card in that discussion, its text written by the lane and posted by the dispatch holder, naming the human (`DESK_TO`), with no file and no page id (SPL-9609, section 3.3; test 17h, red controls: the template without the card, and with the old page id reply) (test 17e, red control: the old step 0 fails it; test 17f: every command of the brief passes `bash -n`, red controls: a lone apostrophe, and 3fc42089ba's reply); each proposed row carries a `Topic:` and a `Discussion:` line of its own, both the live topic it came from, never the backlog alone (the placer files the row lane's issue on the first `Topic: <uuid>`, `spl_lane_issue_topic`, and never reads `Discussion:`; the lane map reads `Discussion:`); a row with none goes to the holder as a question. The brief itself opens with `Topic:` and `Discussion:` lines, both the reflection discussion, so the placer files the reflection lane's own issue there and never on a topic of the pasted section 4 (SPL-7826: on 2026-12-12 the brief had no `Topic:` line, `spl_lane_issue_topic` took the first `topic <uuid>` of section 4's `- msg <id>, topic <uuid>, <ts>` lines, and the placer filed SPL-7823 and its "In progress" note on owner topic 14994187; test 17g, red control: the template without its `Topic:` line resolves to a section 4 topic). At most `REFLECTION_ORIGIN_MAX` (20) archive reads a night; a topic whose state was not read is left out and counted on one `(not read: ...)` line. Section 8 (SPL-8745; owner, 19d08a0d msg c6c1f9b9: no old issues flowing around; SPL-7977, the reflection of 12-14, sat `wip` 6 days with no page and no report until the owner asked): each gather also ends an EARLIER night's reflection issue (title `... the night's reflection, night of <date> ...`, the brief heading; date before this night; not an epic) still `wip` that no live lane (`issue_key`, `origin_issue`, scope, topic, branch) and no ask in `open`, `acked`, `queued`, `placing` or `needs_owner` names by its key or its slug `reflection-<date>`: a comment, then `diss`, reason `no reflection page reported`, one `- <key> (night of <date>) ended diss: ...` line in the gathered file; `DRY_RUN=1` writes no issue and says `would end diss (DRY_RUN=1)`. A live lane's issue is never touched; a read that fails (issues, a LOCAL-ONLY lane map, the ask book) or a judge that fails is one `(not read: ...: nothing ended)` line. The read, the judge and the ends run under one `flock` (`<REFLECTION_DIR>/.stale-end.lock`, wait `REFLECTION_STALE_LOCK_WAIT`, 300 s), so two gathers at once end an issue once. Test 23: 8 wip issues, 2 stale; red control: the same two gathers without the flock comment SPL-7977 twice, and origin/master's gather ends none. Not in this row: the owner digest's link to the page (row 12's file). |
| **B9** Implemented (SPL-6890) | `c002-s166-refactor-workday-hold` | `csi-spl-orc/src/bash/run/spl-refactor-hold.func.sh` (new: `do_spl_refactor_hold`, the placer hold, the lane pause and resume); `spl-spawn-place.func.sh` (the tick and the supply block call it); `spl-rhythm-phase.func.sh` (`SPL_RHYTHM_CNF`); `csi-spl-cnf/csi-spl/all.env.yaml` (`env.rhythm.refactor_workday_hold`) and its renders `dev.env.json`, `prd.env.json`; `EnvModels/all.py` (`RefactorWorkdayHold`), `schema/env-schema.json`, `tests/test_rhythm.py`; `csi-spl-orc/src/bash/tests/spl-refactor-hold.tst.sh` (new), `spl-spawn-place-supply.tst.sh` (pins the hold open); `fleet-rules-index.md` (row "refactor workday hold"), `rounds-rulebook.md` 1.4 | **The owner's words** (HUM-10, t1 e4b7878a, 2026-11-30): msg 2a349537, "we should not run any refactoring from 08:00 till 20:00 during the work days to fee up space for the ad-hoc work"; msg 7f37902a, "make this the default behaviour"; poll 6cd1249f answer B, msg e1bf95cc: a running refactor lane "Is paused at 07:00Z and resumes at 19:00Z" (the winter edges of 08:00 and 20:00 CET); prio-01 (msgs c6344ae5, 33a4e3f3). **The rule:** a `Class: refactor` row is not placed on `days` (ISO, default 1-5, Monday to Friday) from `start`:00 up to `end`:00 (default 8 and 20) in `env.rhythm.timezone`; default on (`enabled: true`). Day and hour are read with `TZ=<zone> date`, so 08:00 is 07:00Z in winter and 06:00Z in summer. **As built:** (1) the placer (`spl_spawn_place_refactor_hold`, after spec 179's paused-topic hold, which stays independent): each queued refactor row stays queued at its place, never declined or dead-lettered, out of the tick's line, so a bug or feature row behind it is placed. A queued R7 review or panel seat (queued as `feature` + bypass on the review-seat GO, SPL-5638) is held too when its seat brief says `Class: refactor` (`spl_refactor_hold_seat_rows`, the brief found as `spl_spawn_share_seats` finds it): the share counts the live seat by that brief, so one rule holds the seat row and pauses the seat lane (R7 W2); its `.place.wait` line reads `refactor workday hold (08-20 Mon-Fri Europe/Berlin): placed from 20:00 or on a day off` (the queue view's WAIT, the hub's hold map) and the tick logs one line `hold reason=refactor workday hold (08-20 Mon-Fri Europe/Berlin): ...`; outside the window the lines go and the rows are placed in queue order. (2) A running refactor lane (`spl_refactor_hold_lanes`; a live lane whose class in `do_spl_spawn_share` is refactor, read at most every `REFACTOR_HOLD_SCAN_MIN`, 5 min, while held) is paused by ONE spool note `REFACTOR WORKDAY HOLD: PAUSE` on task `refactor-hold` from the orch holder; the note says it is the lane's own brief's rule, not a new task to refuse or forward (R7 N2): finish the running command, commit, start nothing new, stay idle in the session; no exit, no `/exit-clean`, no issue end. Its session, worktree, branch and issue survive, so no work is lost (B10's closed lanes, which have no session, are kept from the dead-agent reaper by their `work-window-held` record, SPL-7739). It is recorded in `<asks dir>/.refactor-hold.paused`, a box-local file; a line from an earlier window is dropped, so that lane is paused again. The resume does not depend on that record (R7 W1: only the orch holder's box ticks, and the role may move inside the window): the first open tick after each hold end (`spl_refactor_hold_last_end`, END:00 of the last hold day read in the zone; the handled end in `<asks dir>/.refactor-hold.resumed`) sends ONE `REFACTOR WORKDAY HOLD: RESUME` note to the recorded lanes AND every live refactor lane of the share, whichever box paused them; a note not delivered is retried on later ticks, 3 tries. A lane that was never paused (placed on a weekend after a holder move) may get one resume note, which says it then changes nothing; a holder that moved inside the window sends a second pause note to a lane already paused, which changes nothing either. Spec 179's lane teardown (end the lane, restart it on resume) does not fit here: it ends the session, and it is not built on master (`git grep -l paused-lanes.tsv origin/master -- csi-spl-orc` -> nothing on `8c6093824`). Spec 179's queued-row hold is the shape reused for (1). (3) The hourly refactor supply blocker (`SPAWN SHARE: refactor share ...`) is silent inside the window; the supply lead (B3) still asks for the night's rows and says they wait until 20:00. A hold cnf that cannot be read places as before, one WARN. `cd csi-spl-orc && ./run -a do_spl_refactor_hold` prints `held` or `open` (`RHYTHM_NOW=` for another moment). The round planner (rounds-rulebook 1.4) is queued as a refactor row, so on weekdays it starts at 20:00; no exemption (owner poll 8c709e90 answer A, 2026-11-30: planners stay held until 19:00Z). A cnf `days: []` is refused (one WARN, placed as before), as the model refuses it. **Test** (`spl-refactor-hold.tst.sh`, 46 cases): Tue 07:59 -> placed, 08:00 -> held, 19:59 -> held, 20:00 -> placed, Sat 12:00 -> placed, in January (CET) and July (CEST); a bug row behind a held refactor row is placed; `enabled: false` -> placed; `days: [6]`; a bad window refused; the pause and resume notes at the two edges, once each; a refactor seat row held at 08:00 and a `Class: bug` seat placed, both placed at 20:00; `days: []` refused; the holder moved to box B at noon: B's first open tick resumes the lane box A paused, once, and box A, holder again the next morning, pauses it again; the supply silence and the lead. **Red controls** (code variants in the test): the hold dropped -> the 08:00 and 19:59 rows are placed; the window read with a fixed UTC+1 offset -> the July 08:00 CEST row is placed; the open edge read from the box-local record only -> the moved holder sends no resume. The seat case also goes red with the seat lookup removed (checked by hand, 08:00 -> `s1 s2 b1`). **A new session starts paused** (SPL-7017, 2026-12-02): the pause note goes once per lane per window, so an hourly rotation (`do_spl_lane_rotate`) or a watchdog restart (`spl-agent-restart.func.sh`) started a session that never read it and worked its brief inside the hold: c-134 (on another box) was paused 07:01Z on 12-01, rotated ~14:47Z and working at 15:0xZ (c-001 a77b0147: no rotation, restart or seed code read the hold). Now `spl_refactor_hold_seed_line ID [BRIEF]` adds the pause note, under `## Refactor workday hold: you start PAUSED`, to the new session's seed (`spl_lane_rotate_seed`, `spl_ars_seed_text`) while `spl_refactor_hold_state` says held and the lane's brief has a `Class: refactor` line; the open edge resumes the lane as before. A `--resume` of the same session (identity restore) keeps the note in its transcript. **Why the seed and not a session mark in the record:** the record lives on the orch holder's box, and the lane map row it reads carries no session (its keys: id, box, branch, scope, files, topic, issue, state, `updated_at`, `age_s`), so a holder on one box cannot tell that a lane on another box started a new session without a new hub field; the seed is written on the lane's own box from its own brief and clock, the same on both boxes, two one-line hooks. Its limit (SPL-7021, R7 N1): the seed reads the class from the lane's brief only, while the share (`spl_spawn_share_jq`) takes it from the ask that placed the lane first and the brief second; an R7 review or panel seat is the exception: the share takes its class from its seat brief first (SPL-6221), so for a seat the seed and the share agree. The seed does not reuse the share's lookup: it is one jq over the whole fleet that needs the hub's asks (orch role) and the holder's queued briefs, which the lane's own box may not have, and the share call appends a 24 h sample; so this row states the gap instead of closing it. The two sides differ in three cases: (i) a refactor ask whose brief has no `Class: refactor` line: the note pauses the lane, its new session's seed does not, and the note is not sent again (one per lane per window, the record), so the new session works its brief for the rest of the window; (ii) a bug, feature or ci ask whose brief says `Class: refactor`, other than a review seat (a seat is queued as `feature` + bypass, SPL-5638, and counted by its brief, so the note pauses it and the open edge resumes it): the seed pauses the new session, the note does not, and the open edge does not resume it (it is no refactor lane in the share), so it stays paused until a message tells it to continue; (iii) a lane with neither a placing ask row nor a `Class:` line (placed before the class existed): unknown in the share, paused by neither. A lane whose ask and brief agree is paused by both and resumed by the open edge. A hold cnf that cannot be read starts the new session unpaused (fail-open, as the placer) with one WARN line (R7 N4): on stderr and in the action log on the rotation path; in the action log only on the watchdog restart path, whose seed call discards stderr (`spl_ars_seed`). The rotation seed puts the pause section before its step 4 (continue the task), as the restart seed puts it before section A (R7 N2). **Test:** section 6, a refactor lane's rotation seed and restart seed at Tue 14:47 CET carry the pause once; none at 20:00, on Saturday or for a `Class: bug` / `feature` lane; a second tick in the same session sends no second note (section 3); the rotation seed's pause line comes before its step 4 (N2); an unreadable hold cnf gives no pause and one WARN, in both seeds (N4). **Red controls:** the hook removed from `spl_lane_rotate_seed` -> `FAIL: 6 rotation seed in the hold: 0 pause line(s)`; the WARN line removed from `spl_refactor_hold_seed_line` -> a silent unpaused seed (in the test); the old rotation seed (pause after step 4) -> `FAIL: 6 rotation seed order: pause at line '13', step 4 at line '11'` (checked by hand). **Reused ids** (SPL-6993, 2026-12-01): a lane is paused by its class in the share, and the share counts a `placed: <ID>@<box>` row (the newest of that id) only while that row placed this lane: it is dropped when the title of the queued brief it names (`dispatch/briefs` on the holder's box, `spl_spawn_share_titles`) and the lane's hub scope (the title of the brief the lane was spawned with) are both known and their first 80 characters differ. The lane then takes its own brief's `Class:` line (on its own box only), else it is unknown, which is never paused. Why: agent ids are reused and the hub keeps a week of placed rows; at 11:29:24Z c-234 (on another box), a hand-placed feature seat, was paused by refactor row dfbc8309, which had placed an earlier c-234 on that box on 11-28. On that day's lane map 3 of the 29 live lanes with a placed row (c-234, c-717 and c-752, all hand-placed seats on one box) read an old row; the other 26 matched (n=1 snapshot). Test `spl-spawn-share.tst.sh` case 18; red control: the titles not read -> c-234 reads refactor. **Blockers** (SPL-7709, 2026-12-11; owner HUM-10, csitea 50e26cfe, msg bef455a4 "No bypass the rule for it", then msg 6ab8dfbf "The rule should be for non-blockers only"): the hold of this row, now B10's work window, never applies to a lane or a queued row whose brief says `Blocker: <why>`; see B10. |
| **B10** (SPL-7147) | `c002-spl7147-work-windows-per-class` | `csi-spl-orc/src/bash/run/spl-work-windows.func.sh` (new: `do_spl_work_windows`, the table, the verdict and next edge per class, the placer hold `spl_spawn_place_work_window_hold`, the seed note, `spl_work_window_lane_why`); `spl-work-window-lanes.func.sh` (new: `do_spl_work_window_lanes`, close and restore); `spl-refactor-hold.func.sh` (now `WORK_CLASS=refactor do_spl_work_windows`; the pause and resume notes go); `spl-spawn-place.func.sh` (the tick, the hold, the supply); `spl-lane-rotate.func.sh` (SKIP a held lane, the seed hook); `spl-watchdog.func.sh` (`spl_wd_skip`: a held lane is out of the situations, the takeover and the restart); `spl-agent-restart.func.sh` (`CAUSE=work-window`, not counted, the seed hook); `src/bash/scripts/lane-rotate-cron.sh` (runs the tick each minute before the rotation); `src/bash/scripts/work-window-cron.sh` and its box-cron row `work-window` (SPL-10332: the tick on every box, also one whose `BOX_CRONS_SKIP` names lane-rotate; test `csi-spl-orc/src/bash/tests/work-window-cron.tst.sh`); `spawn-agents/scripts/agent-identity.py` (a reboot restore SKIPs a held lane); `csi-spl-cnf/csi-spl/all.env.yaml` (`env.rhythm.work_windows` replaces `refactor_workday_hold`), its renders, `EnvModels/all.py` (`WorkWindow`, bug never held), `schema/env-schema.json`, `tests/test_rhythm.py`; `csi-spl-orc/src/bash/tests/spl-work-windows.tst.sh` (was `spl-refactor-hold.tst.sh`); `fleet-rules-index.md` | **The owner's words** (HUM-10, t1 b15f4059, 2026-12-03): msg 3e603ea0, "why are those perf rounds running during the working days between 08:00 and 20:00 , they must not be running than to consume resources"; msg b017d77e, "if we need a new functionality to configure which type of work activities , when does it run , create that issue"; then "ok , so add this new rule fo rthe perf round as well", "the bug fixes must not be in this rule", "the bug fixes must run constantly"; poll 4f78f5f4 answer A (msg 443558a7): "A lane held by its work window: Is closed at the hold start (handoff and worktree kept) and restored when its window opens". **The table:** `env.rhythm.work_windows`, one entry per class holding its HOLD window (`enabled`, `days` ISO 1-7, `start`, `end`, read in `env.rhythm.timezone` with `TZ=<zone> date`, so CET in winter, CEST in summer). A class is a brief's `Class:` value, or `perf`: a brief with a `# ` heading that says "perf round" (planner, panel seat, row, R7 review; a resume brief nests the old brief under a second `# ` heading, as a-648's did on 2026-12-03) and whose class is not `bug`. Default: `refactor` and `perf` Mon-Fri 08-20, `bug` `enabled: false`; a class with no entry is always open; a `bug` entry that holds is refused (the model and the action). Windows of the other classes are not decided (section 7.1): none is set. **The read action:** `cd csi-spl-orc && ./run -a do_spl_work_windows` prints per class held or open, the window and the next edge in the zone and UTC; `WORK_CLASS=<c>` prints `held` or `open`; `do_spl_refactor_hold` is `WORK_CLASS=refactor`. **The placer** (`spl_spawn_place_work_window_hold`, B9's place in the tick): a queued row of a held class stays queued at its place, never declined; its WAIT line reads `work window <class> (08-20 Mon-Fri Europe/Berlin): placed from Tue 2026-12-01 20:00 CET (19:00Z)`, one `hold reason=` log line per class a tick. A row's class is its ask's, else its brief's; an R7 or panel seat (feature + bypass) takes its seat brief's; `perf` from the brief's heading. The hourly refactor supply blocker is silent while refactor is held; the supply lead names the open edge. **The running lanes** (`do_spl_work_window_lanes`, on each box, every minute from its own box-cron row `work-window` (`work-window-cron.sh`, SPL-10332; before it ran only from `lane-rotate-cron.sh`, so on 2027-01-01 a box that skips the rotation kept five refactor lanes open at 07:00Z); `lane-rotate-cron.sh` runs the same script before its rotation and then waits for the action's own lock, so one tick a minute runs and the rotation never starts while it runs; `BOX_CRONS_SKIP` naming `lane-rotate` skips the rotation only, naming `work-window` skips the tick; a box off at the open edge restores at its first tick back, the class being open then): a live agent of the box (no role seat, no human hold) whose own brief is of a held class is CLOSED: a push or pre-push under it is never cut (DEFER until it ends); its handoff is written (`do_spl_agent_handoff`), then `<spool>/<id>/lifetime/work-window-held` (class, label, held_at, opens_at, pane), then its pane is respawned with a one-line notice (the CLI ends, the tmux window stays). Worktree, branch, issue and spool dirs stay. While the record exists the hourly rotation SKIPs the lane and `spl_wd_skip` leaves it out, so the watchdog's situations, its takeover and `do_spl_agent_restart` start no session; a reboot restore SKIPs it, the dead-agent reaper (`spawn-agents/scripts/agent-id-reap.sh`) SKIPs it with `SKIP <id>: dead N h, but its work window holds it (<record>)` so its spool dir, record and id stay for the open edge (SPL-7739: on 2026-12-11 the reaper retired c-187, c-273, c-691, c-852 and c-911 about 6 h after their 07:00Z close, and the 19:00Z restore had nothing left; it skips a live `.human-hold` too; test `test-agent-id-reap.sh`, red on master: 8 FAIL), the 5-minute rebase (`lane-rebase-tick.sh`) does not take its open pane for an agent and rebases its branch like that of any lane whose agent is gone, unless a process of the lane runs, and no scheduled prompt (`scheduled-prompts.sh`) is sent to it (SPL-10339), and the watchdog's boot pass (`spl_wd_boot_why`) leaves it alone with `left alone: work window: ...` in `wd.log`, so it is neither started, refused, given up nor counted `failed` in `boot.result` (SPL-7327; before, the restart's gate refused it 3 times and the pass reported it failed, which also removed the boot restore's retired marker; test `wd-reboot.tst.sh` case 13). At the first tick its class is open (the cnf read again) the record goes and `do_spl_agent_restart CAUSE=work-window` starts the next session under the same id, same worktree, seeded from its brief and handoff, in a new window (the held one is closed); that restart is not counted toward the hourly or task caps (a box event). The restart names the id itself (`WD_BOOT_ID`, as the boot pass does), so a lane that a reboot inside the window left with no window and no process is restored too; without it the restart's gate refuses it "not an agent of this box" (R7 W1, a-788). A refusal that never changes (rc 3: retired, done, its workdir gone) drops the record and logs `GONE`, no blocker, no retry (R7 W2). A lane this box may never run (SPL-8025) is not retried here either: its brief says `Box: <other> ONLY` (checked before the restart), or the restart prints its own `spawn-window: REFUSED <id> (<kind>) on <box>: ... this box has no <same kind> CLI` line (any rc but 3, which is `GONE` above; a-687 got it with rc 1, 395 tries on 12-14/15; another lane's id, two kinds or a line without the `spawn-window:` prefix are retried, R7 W1); the record is dropped, `NOT-HERE` logged and ONE blocker names the box. Any other failed restore puts the record back with its tries; the 3rd failure sends ONE blocker to the orchestrator; it is tried each minute. A lane whose topic the owner paused (spec 179, `spl_paused_lane_why`, the check of the rotation and the restart) belongs to the pause: it is not closed at the hold start, and a held lane whose topic is paused before its open edge is not restored, its record dropped (R7 W3); a hub that does not answer reads as not paused (fail-open, as there). A table that cannot be read closes nothing and restores the held lanes (fail-open, one WARN). A spool dir under two names (the symlink `<id> -> <id>@<box>`, a role alias `CLE-001 -> c-001`) is one held lane: its record is listed once, under the name without `@`, else the real dir; a record with no class restarts nothing and is dropped with one WARN (SPL-7535). A session started anyway inside the window (by hand) carries the held note in its seed (`spl_work_window_seed_line`, rotation and restart seeds) and is not closed again. **Why the lane's own box and not the orch holder:** a close or restore acts on the lane's tmux and processes; the record, the brief and the clock are all on that box, the same on every box, and nothing waits on the hub. **Supersedes** B9's pause and resume notes (`spl_refactor_hold_lanes`, poll 6cd1249f answer B) for work windows only; an owner Pause of a topic (spec 179) is unchanged. **Test** (`spl-work-windows.tst.sh`, 60 cases; red on origin/master `9828fc8eb`: 42 of 51 FAIL): per class at Tue 07:59 / 08:00 / 19:59 / 20:00 and Sat in CET and CEST (refactor and perf held, bug and feature open); the read action's next edge; a bug window refused; the placer at the edges, per class (perf 06-22 against refactor 08-20), the seat rows, the WAIT text; the supply; the lanes: dry run, close at 08:00 (bug, feature, role seat untouched), the push deferral, no second close, 0 rotations and 0 restarts inside the window, restore at 20:00 CET and 20:00 CEST, per class, a failed restore and its ONE blocker, fail-open, the reboot skip; through the real `do_spl_agent_restart` and its gate (only `spl_ars_run` stubbed): a held lane a reboot left windowless is restored at 20:00, a held lane retired during its hold is dropped (GONE) with no blocker and no retry; an owner-paused topic: its lane not closed, a held one not restored; `days: [6]`, `days: []` and `do_spl_refactor_hold`; one `hold reason=` line per class naming that class's rows only (R7 N2); the seeds. **Red controls** (code variants in the test): a fixed UTC+1 window -> no lane closed at 08:00 CEST; the perf heading not read -> the perf lane and row run inside a perf-only window; the held check dropped from the rotation and `spl_wd_skip` -> the held lane is rotated and checked; the seed hook dropped -> no note; the restart without `WD_BOOT_ID` -> the rebooted lane refused "not an agent of this box"; rc 3 read as a failure -> the retired lane retried, a false blocker; the pause check dropped -> the paused lane closed. **Blockers** (SPL-7709, 2026-12-11; owner HUM-10, csitea 50e26cfe: msg bef455a4 "No bypass the rule for it" on SPL-7641 and SPL-7694, msg 6ab8dfbf "The rule should be for non-blockers only", msg ae03e77c "Should we know something is a blocker the rule is different it gets prioritized"). On 2026-12-11 07:00Z the window closed c-661 (SPL-7641, the lane cap) and c-645 (SPL-7694), both reviewed throughput blockers: nothing marked them. **The mark:** a `Blocker: <why>` header line of the brief (bare or bold, before the first `## ` heading, a non-empty reason; `spl_ww_blocker` in `spl-work-windows.func.sh`); `do_spl_brief_header_check` refuses an empty one. **As built:** (1) `do_spl_work_window_lanes` never closes a blocker lane of a held class: one `<id> OPEN blocker: class <c> held by the <window>, not closed: its brief says Blocker: <why>` line in `lanes.log` a tick; a lane held before it was marked is restored at the next tick, inside its window. (2) The placer never holds a blocker row (`spl_spawn_place_work_window_hold`: one `OPEN blocker: ask <id8>` log line). (3) The band pick (`spl_spawn_place_band`, 3b) takes the first queued blocker row the placer can launch (`_k`, marked by `spl_spawn_place_mark`) ahead of the bands, in the review-seat bypass's place (after a ci, flagged, priority 1 or dragged head, before the review seats), with one bypass log line (WHY `blocker`). (4) `do_spl_spawn_queue` shows such a row's class as `<class>+blocker`. (5) A blocker lane's new session gets no held note in its seed. **Test** `spl-work-windows.tst.sh` section 7 (red on master `7084255f9`: its 5 cases FAIL): at Tue 08:00 a refactor lane with `Blocker:` stays open, the same lane without it is closed (control); a held lane marked later is restored; no held note in its seeds; the queued `Blocker:` refactor row stays in line while the plain one holds; the band takes the `Blocker:` row at queue position 3 first on Sat and at Tue 08:00, without the line the bug row (control). `spl-brief-header-check.tst.sh` case 10 (an empty `Blocker:` refused, red on master), `spl-spawn-queue.tst.sh` (`bug+blocker`). |
| **B11** (SPL-8808) | `c003-spl-supply-enqueue-refactor` | `csi-spl-orc/src/bash/run/spl-spawn-supply-enqueue.func.sh` (new: `spl_spawn_supply_enqueue`); `spl-spawn-place.func.sh` (the refactor branch of `spl_spawn_place_supply` only); `csi-spl-orc/src/bash/tests/spl-spawn-supply-enqueue.tst.sh` (new); `spl-spawn-place-supply.tst.sh` (an empty backlog, case 2 compares the note before its new reason); `fleet-rules-index.md` (the supply sentence) | The finding (g-705, SPL-8724, 2026-12-19T17:30Z..2026-12-20T17:30Z): 18 of 325 enqueued rows were refactor (5.5%), all filed by hand; the supply step only sent a note. Owner HUM-10, t1 b3bde931, msg 84a07eb8: "A — Yes: file the issue and queue one lane for it". **As built:** refactor under its 24 h floor, no unheld refactor row queued, outside the supply lead and the refactor work window hold (`spl_ww_held`, unchanged): the step queues up to `SPAWN_SUPPLY_ENQUEUE_MAX` (default 2 per check, 0..10, 0 = off) rows from the hub's `todo` issues labelled `refactor`, under an epic and naming a spec folder (the restart card's `- spec:` line, else the first `csi-spl-doc/specs/<NNN-slug>`), not needs-owner / blocker / epic, not assigned to a person or a live lane, named by no queued or live row (a live lane's key, an ask summary, a queued or placing row's brief `Issue:`), priority first, then the oldest. Each row: the vendor from `do_spl_lane_mix` (kind `SPAWN_SUPPLY_KIND`, default `complex_coding`; the data rule as the idle filler), the lane's discussion as the filler opens it, a brief `supply-<key>.md` (Issue, Epic, Spec, `Class: refactor`, Kind, Topic), an ask whose id is derived from the key, and `do_spl_spawn_enqueue SPAWN_CLASS=refactor`. Rows queued: no note. None: today's note, plus "The refactor supply queued nothing: <why>" (e.g. the backlog has no refactor issue). The bug branch, the lead, the bands, the placement order, PRIO-01 and review-seat precedence are unchanged. **Test** `spl-spawn-supply-enqueue.tst.sh` (12 checks; red on origin/master `20fe7c013`: cases 1, 2, 3, 6 and 7 FAIL, the controls 4 (at floor), 5 (window hold) and 8 (bug) pass on both). |

Order: B1 first; then B2, B4, B5, B7 in parallel (disjoint files); then B3
(after B2, same file), B6 (after B5), B8. B9 (2026-11-30) after spec 179 row B4 (SPL-6859). B10 (2026-12-04) after B9, same files. B11 (2026-12-21) after B3 and B10 (the supply block). The rows that touch
`box-crons.manifest` (B6, B8) land one after the other.

### 5.1 Rows from the nightly reflection

- **R1 of 2026-11-14** Implemented (SPL-5640): the NO-LOCAL-AGENT alert
  fired on one busy tick. At 07:22Z sat posted "NO-LOCAL-AGENT orch on sat
  ... Nobody acts as orch" (owner: "Why ?!", msg 43a2229f) while c-001 was
  working through a 39-message backlog: one message unread over 2 min, the
  watchdog's S1 hit fresh, one tick judged the seat not able. Now
  `spl_fleet_nolocal` (`csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh`)
  holds the alert (the #alerts post and the note to the orch holder) while a
  seat of the role still has a live process on the box (or is under a
  rotation hold), until no seat has been able for `LEASE_NOLOCAL_TICKS`
  consecutive ticks (default 3; 1 = the old first-tick alert). It logs
  `NO-LOCAL-HOLD <role>: ...` once per episode; the `NO-LOCAL-AGENT` log
  line is not held. An able tick or the role leaving the box clears the
  count (`fleet.<role>.nolocal-ticks`); a gap over `LEASE_STALE` restarts
  it. No seat with a process at all is no busy tick: the alert comes on the
  first tick, as before. Test:
  `csi-spl-orc/src/bash/tests/fleet-lease-nolocal-hold.tst.sh` (red on the
  old code: cases 1 to 3 post on the first busy tick).

- **R2 of 2026-11-18** Built, `DRY_RUN=1` only (SPL-5935): stalled wip
  issues. The reflection (SPL-5922, section "Stalled wip issues") counted
  141 wip issues with no live lane, no live ask and no master commit in
  72 h; 84 of them were lane or seat brief issues whose lane was gone and
  never ended (`LANE_ISSUE_OP=end` was never run), and the owner had to ask
  the status of three. Ruled by c-001 (ask af0acaf9): the fleet ends these
  without the owner. `cd csi-spl-orc && ./run -a do_spl_issue_stale_sweep`
  (`csi-spl-orc/src/bash/run/spl-issue-stale-sweep.func.sh`, the verdicts in
  `csi-spl-orc/src/bash/scripts/issue-stale-sweep-judge.py`) ends an issue
  as `diss`, comment "lane gone, never ended (sweep)", only when all ten
  hold: created by an agent, not `HUM-*`; kind `issue`; status `wip`; the
  assignee is not `HUM-*`; not a discussion issue (the card
  `LANE_ISSUE_OP=discussion` files); no live lane of the fleet lane map
  names the key (`issue_key`, `origin_issue`, scope, topic, branch, files,
  its brief and seed on this box); no `origin/master` commit message names
  it (after a fetch; a failed fetch stops); no ask in `open`, `acked`,
  `queued`, `placing` or `needs_owner` names it; its last update is
  `STALE_IDLE_DAYS` (the zombie default, cnf `env.rhythm.zombie_idle_days`,
  7) or more days ago; its title does not start `Seat brief:` (SPL-5940: a
  standing seat's brief issue is ended by the closer or `LANE_ISSUE_OP=end`,
  never by this sweep; the first dry run on prd would have ended 7 of them,
  ruled a defect by c-001, msg 3bfe1569; a `Lane brief: ... reviewer seat`
  issue stays sweepable). c10 is for standing seats only (SPL-6432): a
  one-shot seat that ends with its verdict, a title starting
  `Seat brief: R7 review` or `Seat brief: spec panel`, or naming
  `panel reviewer` or `REVIEW SEAT` (any case), is judged by the other nine
  like a lane issue (the 2026-11-24 reflection found 13 such issues wip
  forever). Oldest first, at most `STALE_MAX` a run (1..50,
  default 50: the brief's ceiling). A lane
  map read only on this machine, or any list it cannot read, stops it with
  nothing written. `DRY_RUN=1` (the default) prints the would-end list and
  the kept count per first failed condition, and writes no issue (the
  readers keep their own housekeeping: the ask book's journal sync, the
  lane map's hub-down note, a git fetch). Ending is reversible (set the
  status back to `wip`). Not in this row: an issue with a commit that was
  never closed (close lag), and turning it on (`DRY_RUN=0`, a cron): the
  orchestrator's call after the first dry-run report. Test:
  `csi-spl-orc/src/bash/tests/spl-issue-stale-sweep.tst.sh` (one issue per
  condition; the cap's default and ceiling; the real commit reader on a
  fixture repo reads `origin/master` after a fetch, not `HEAD`; red
  controls: a judge without the lane, the commit or the seat brief check
  ends the issue it names).

## 6. Not fixed here (reported)

- Manifest row `issue-key-rate` (`box-crons.manifest:31`) is in neither box's
  crontab as read on 2026-10-29. Reported to the dispatch holder with this
  spec; not a row of it.
- 647 recorded feature bypasses in the share report (0.3). The night bands
  do not touch bypasses: owner-approved bypass rows are placed at any hour,
  as today (poll Q6 A).

## 7. The owner's choices (one poll)

Posted by the dispatch holder in t1 `5d1c5023` (poll msg `d102c775`).
**Answered** by the owner (msgs `33fdf316` for Q1-Q5, `c6ad2e61` for Q6):

| Q | answer | folded into |
|---|---|---|
| Q1 | A, 7 days | 3.2 condition 2 |
| Q2 | **B**, bugs shift to the night as well (not the recommended A) | 1.1 goal 2, 2.2 row 9, 3.1, B2, B4 |
| Q3 | A, 500 a night | 3.2 |
| Q4 | A, a Qto doc page per day, never git | 3.3 |
| Q5 | A, the same window every day | 4.5 |
| Q6 | A, bypass rows placed at any hour | 3.1, 6 |

The poll as posted, recommended answers first:

```poll
Zombie discussion: idle how many days (and no open ask, no live lane, no open issue) before the nightly sweep archives it? Archive is reversible.
(A) 7 days (recommended)
(B) 3 days
(C) 14 days
(D) 30 days
Do bug rows also shift to the night, or only refactoring?
(A) Only refactoring shifts; bugs keep 20-30% day and night; the night filler takes bug issues, not feature issues (recommended)
(B) Bugs shift to the night as well; the day keeps more room for features
(C) Only the refactor band changes; the night filler still takes feature issues
How many zombie discussions may one night archive?
(A) 500: the backlog of about 6400 drains in about 13 nights (recommended)
(B) 100
(C) No cap
Where does the nightly reflection go?
(A) A Qto doc page per day in the system workspace, linked from the morning owner digest; never git, the repo is public (recommended)
(B) A post in the spool-hub-devel channel
(C) Both
Weekends?
(A) The same window every day (recommended)
(B) Saturday and Sunday are night all day: refactoring and cleanup only; owner answers as always
Owner-approved feature bypass rows at night?
(A) Placed at any hour, as today (recommended)
(B) They wait for the day
```

### 7.1 The work windows (row B10, 2026-12-03)

The owner's rules in t1 `b15f4059` (#refactoring "Perf round 24"), the
09:43Z set as the dispatch holder relayed them in the lane brief:

- "ok , so add this new rule fo rthe perf round as well": every perf round
  seat (planner, panel, code, review) is held as refactor is.
- "the bug fixes must not be in this rule" and "the bug fixes must run
  constantly": `bug` is never held; a cnf that holds it is refused.

| poll | answer | folded into |
|---|---|---|
| 4f78f5f4 (msg 443558a7, 17:31:38Z) | **A**: a lane held by its work window "Is closed at the hold start (handoff and worktree kept) and restored when its window opens". It supersedes poll 6cd1249f answer B ("paused, session kept") for work windows only; an owner Pause of a topic (spec 179) is not changed | B10 |

Not decided, so not set: a window for any other class (feature, ci, docs,
alert, review seats of those classes). Each is always open until the owner
names one; adding it is one cnf entry.

## 8. Hygiene

Org-neutral: no personal names, user names or host names; the boxes are
"box 1" and "box 2". Every count above carries its command, its time and the
tree it ran on (n=1 each).

## 9. Plan: the nightly reflection as a loop the owner sees and changes (SPL-9734)

A plan; nothing in it is built. Owner HUM-10, t1 `1b31d6b1`, msg `e80d9623`:
"configure hte loop which was triggering them into this discussion". Goal: the
discussion, the hour, the text and the on/off switch are his in the web app.
"Today" = read on `origin/master` `eb5e244227`. `hub/` and `store/` are under
`csi-spl-api/src/go/spool-hub-api/internal/`, `run/` is `csi-spl-orc/src/bash/run/`.

### 9.1 Can a loop start the gathering program?

**No.** A due loop only stores one hidden `task` message for one agent
(`loopSend`, `hub/topic_loop_fire.go`); that agent must run
`do_spl_reflection_gather`. Only a signed-in member can add or resume a loop
(`loopWriter`, `hub/topic_loop.go`).

| way | cost | verdict |
|---|---|---|
| **A. A daily loop in the reflection discussion asks the dispatch seat to run the program** | six small steps, one turn of that seat a night | **recommended**: the only way where all four settings are the loop's own |
| B. A daily channel loop on `#reports` | more than A: the hub stores channel loops (`store/channel_loop.go`) but has no code that fires them | no: it is meant for every open topic of the channel, not once a night |
| C. The box timer stays and reads its hour from the loop | a new box read of `topic_loops` | no: the timer never goes away |

The gathering stays a program; one lane writes the review, as today.

### 9.2 A night can be lost, and who is told

The hub moves the loop's due time on (`ClaimDueTopicLoops`,
`store/topic_loop_postgres.go`) before it picks a seat, and never tries again.
The night is lost when no seat can be reached (`loopSend` only logs `topic
loop: not fired`), when the discussion is archived or paused (archiving pauses
the loop, reopening does not resume it), when the loop's author lost the right
to set loops, or when the seat does not run the command to its end before 07:00.

**Today nobody is told**; the owner digest does not look for a reflection.
Step 5 adds the check. A night runs from 07:00 to 07:00 (`spl_zombie_night`),
so just after 07:00 the last one is over, whatever hour the owner chose. If its
`reflection-<night>` ask was never queued, the dispatch holder gets one line
with the state of the ask and the catch-up command (`RHYTHM_NOW` = 06:59 of
that morning, so the lost night is gathered, not the new one). While the owner
keeps the loop off, that line comes every morning.

### 9.3 The prompt can reach the wrong seat

`loopTarget` first tries `ownSeats`, any announced agent of the discussion that
is no role seat, such as last night's lane; then the seats the prompt names.
And `@c-001` may sit on another box than the dispatch lease. One rule for all:
**only the dispatch lease holder runs the program, every other seat forwards.**
The prompt says it (9.5), so every receiver reads it. `brief-reflection.tpl.md`
does not, and a lane's seed tells it to refuse a second task: step 3 adds the
rule to the brief. The program keeps its lease check, and for a loop run step 2
turns its quiet exit 0 into an error naming the holder. A seat that still does
not forward costs the night, and the check of 9.2 reports it.

### 9.4 Never twice, the first night, the owner's hour

**Today's guard.** The stamp `reflection.last` is per OS user and box, so it
stops no other box. The hub does: the ask id comes from the night's date
(`spl_reflection_ask_id`) and is inserted `ON CONFLICT ... DO NOTHING`
(`store/fleet_ask_postgres.go`), so a night has one row. But
`do_spl_spawn_enqueue` refuses a second run only when the ask is closed (its
lane was placed). A waiting row is queued again with the second run's brief; a
row the placer has just taken goes back in line (`applyAskOp`), so a second
lane is possible for a moment (read in the code, not seen). Before that, the
second run has already gathered the file and run the judge that ends old
reflection issues.

**Step 1 moves the guard to the front.** Before gathering, a `DRY_RUN=0` run
puts a *claim*, an ask with an id made from `reflection-claim:<night>`, and
closes it at once. The hub answers `created: true` to one run only; any other
stops with one OK line, before the file and the judge. Exception: a claim 60
minutes old whose night was never queued belongs to a failed run, and the new
run goes on (today a failed run is tried again after 15 minutes).

**The first night, timer and loop both live.** The claim prevents two gathers:
it is one insert on the hub, so it holds in the same minute, on two boxes and
for two OS users. `REFLECTION_DRY_RUN=1` for the timer would not: a dry run
gathers too. The loop is set to 19:45, before the timer's 20:00 tick, so the
loop is really tried and the timer is still there if no seat ran it.

**The owner's hour wins.** Today `spl_reflection_gate` wants the night phase
(20:00 to 07:00 Europe/Berlin), the lease's box and no stamp. Step 2's
`REFLECTION_LOOP=1` skips the phase and neither reads nor writes the stamp (a
dry run writes it too); the lease check and the claim stay. So every hour
works; only a second fire in the same 07:00 to 07:00 night, after he moved the
hour, does nothing. `REFLECTION_FORCE=1` is not used: it skips the lease check.
On workdays the review lane itself waits for 20:00, like all refactor work (7.1).

### 9.5 Rollout and the way back

1. Steps 1 to 5 land. The holder runs the prompt's command with `DRY_RUN=1`:
   every source the timer could read is read (no new `(not read: ...)` line).
2. **The owner**, signed in (no agent can): in the reflection discussion,
   **Discussion loops…**, **Add loop**, **Every day at** 19:45 Europe/Berlin:

   ```text
   @c-003 @c-002 @c-001 Start tonight's reflection. Only the dispatch lease holder runs it; to see who that is: cd csi-spl-orc && LEASE_CMD=show ./run -a do_spl_dispatch_lease
   You are the holder: run this now. If it fails, repair the cause and run it again after 60 minutes, before 07:00:
   cd csi-spl-orc && REFLECTION_LOOP=1 REFLECTION_DISCUSSION=1b31d6b1-4303-4834-a417-9e3eb43c60ef DRY_RUN=0 ./run -a do_spl_reflection_gather
   You are anyone else, also a lane of this discussion: do not run it and do not refuse it. Send this whole text to the holder with spool-send.sh, kind task, then go on with your own work.
   ```

   For another discussion he adds the loop there, with that id in the text.
3. One night is seen where the loop's run made the claim and queued the lane.
4. Only then step 6 lands: removed earlier, the timer would leave nights with no
   trigger. With the owner's go, `DRY_RUN=0 ./run -a do_install_box_crons` on
   each box drops its line, and `REFLECTION_DRY_RUN` leaves `lease.conf`.

**Way back**: revert step 6, put `REFLECTION_DRY_RUN=0` back, install the box
crons, then the owner pauses the loop. The claim covers the overlap.

### 9.6 Build steps

At most 200 changed lines each, one red test each, harmless alone. Order: 2
after 1, 6 after point 3 of 9.5. Tests: `csi-spl-orc/src/bash/tests/`.

| step | change | red test |
|---|---|---|
| **1 `s166-l1-reflection-night-claim`** (**built**, SPL-9734) | `run/spl-reflection-gather.func.sh`: the claim, after the discussion is read, before the gathering | `spl-reflection-gather.tst.sh` (case 27): a second run with another `REFLECTION_STATE` queues nothing and gathers nothing (red on `origin/master`) |
| **2 `s166-l2-reflection-loop-run`** | same file: `REFLECTION_LOOP=1`, and `REFLECTION_DISCUSSION` in place of the cnf key, checked on the hub the same way | same test: a loop run at 15:00 with a stamp queues the row in the given discussion. Today: exit 0, nothing queued |
| **3 `s166-l3-reflection-forward-rule`** | `brief-reflection.tpl.md`, edited in its Qto document and exported: a message starting `Loop prompt (background;` goes unchanged to the dispatch holder | same test: the rendered brief holds the rule. Today it does not |
| **4 `s166-l4-zombie-keeps-loops`** | `zombieTopicsWhere` (`store/zombie_topics_postgres.go`): a topic with an `on` loop is no zombie, so the sweep does not archive it | `hub/zombie_topics_test.go`: an idle topic with an `on` loop is not listed, with a paused one it is. Today both are |
| **5 `s166-l5-reflection-night-check`** | new `run/spl-reflection-check.func.sh`, an hourly script, its `box-crons.manifest` row, runbook 6.2: on the dispatch holder's box, once a night, after 07:00. A hub that does not answer is no missing night: the next hour asks again | new `spl-reflection-check.tst.sh`: a night without the ask gives one line to the dispatch holder, a night with it none. Today there is no such action |
| **6 `s166-l6-reflection-timer-off`** | remove the manifest row `reflection` and `reflection-cron.sh`; correct the header of `spl-reflection-gather.func.sh`, case 11 of its test, 3.3 and row B8 here, runbook 6.2, the row in `bash-thin-glue-analysis.tsv` | `install-box-crons.tst.sh`: the plan has no `box-cron:reflection` line. Today it has |
