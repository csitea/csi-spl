# Delivery throughput: the lowest-hanging fruits (2026-12-12)

Issue SPL-7777, epic SPL-2398, spec 146 (reliability round). Asked by the
owner (HUM-10, csitea 50e26cfe, msgs ac9378d5, 7d0d22a9, 66e3e075, 988f1ba6,
bf77acce, 26d522bd, a1075b16): what are the lowest-hanging fruits to speed up
the end-to-end delivery of features, from the driver's point of view, while
keeping (or raising) performance and reliability.

Written for the driver (the owner): each fruit is first the request he gives
the agents, then what it saves, what could break and who decides it.

Status: analysis and proposals. Nothing here is decided; every target and
every fruit is the owner's to set or refuse.

## 1. How it was measured

Window: 2026-12-05T00:00Z .. 2026-12-11T22:30Z (6.9 days). Tree:
origin/master at `349b7d90e2`. Read-only, `nice -n 19`.

| source | what | n |
|---|---|---|
| hub (prd), `messages`, channel-less (the spool traffic) | GO, PASS / FAIL, READY, SLOT, LANDED, ACCEPTED lines naming an `SPL-n`, 8 days | 37,043 messages |
| hub (prd), `fleet_asks` | ask created / enqueued, class, work kind, placement | 1,272 asks |
| hub (prd), `issues` (tenant t1) | `created_at` = the lane was placed (the spawn files the issue) | 674 issues |
| placer log (`spawn-place/cron.out`, this box) + the hub's `placed: <id>@<box>` notes | ask -> placement time, both boxes | 535 asks |
| git, `origin/master` | the first `fix`, `feat`, `perf` or `refactor` commit citing the key = landed (committer date, i.e. the last rebase before the push) | 495 commits |
| `gh run list`, workflows 10 / 20 / 30 on master | push runs, conclusion, wall time | 234 / 60 / 104 runs |
| the box user's gate log (`pre-push.log`, this box only) | gate runs, parts, `slot-wait=` | 1,552 gate runs |
| `do_report_pre_push_part_times`, `do_report_ci_gate` (`CI_GATE_SIGNATURES=1`) | part times, red jobs | 100 runs per part, 300 runs |

Limits, said once so every number below can be read with them:

- The lane stages are joined on the issue key named in the message. A
  message that names more than two keys is left out (orch summaries). A
  stage is counted only when both of its ends exist and are in order, so
  every row has its own `n`.
- "Landed" is the committer time of the lane's first closing commit. A
  push lands 10..30 min after that (the gate runs inside the push), so the
  land stages read short by that much and the CI stage reads long by it.
- "Queue wait" counts rows held on purpose by an `After:` line (a
  dependency) the same as rows held by the cap; the two were not split. It
  is an upper bound of the waste.
- The gate numbers are one box only (the other box's log was not read).
- Hours below are **lane-hours** (time a lane waits), not wall-clock hours
  of the fleet. Lane-hours divided by the lanes that landed (170 in the
  window) give the mean lead time a fruit removes from one feature.

## 2. Where a lane's time goes

| stage | n | median | p90 | mean | share of the mean lead time |
|---|---|---|---|---|---|
| 0 ask -> placed (queue wait), every class | 292 | 1.35 h | 29.1 h | 8.4 h | 25 % |
| ... feature / bug / refactor | 127 / 97 / 59 | 1.77 / 2.03 / 0.88 h | 39.9 / 24.8 / 12.4 h | 11.3 / 7.7 / 4.2 h | |
| 1 placed -> first review PASS (build, self-gate, review, send-backs) | 150 | 3.82 h | 25.6 h | 11.0 h | 36 % |
| ... a review seat: ask -> verdict, agy / claude / grok | 97 / 67 / 76 | 0.47 / 0.24 / 0.67 h | 2.0 / 1.5 / 9.5 h | | |
| 2 PASS -> GO | 103 | 0.19 h | 4.16 h | 3.2 h | 9 % |
| 3 GO -> landed (the land queue) | 144 | 5.07 h | 23.3 h | 10.0 h | 27 % |
| ... GO -> READY (the re-gate after GO) | 25 | 4.20 h | 12.9 h | 8.5 h | |
| ... READY -> landed | 25 | 2.42 h | 17.4 h | 5.7 h | |
| ... a SLOT held: "SLOT is yours" -> LANDED | 27 | 12.5 min | 88 min | | |
| 4 landed -> wf 10 green covering the commit | 437 commits | 27 min | 78 min | 61 min | 3 % |
| ... landed -> deployed: hub (wf 20) / WUI (wf 30) | 65 / 132 | 35 / 12 min | 81 / 38 min | | |
| 5 landed -> ACCEPTED | 166 | 0.88 h | 2.37 h | 1.35 h | |
| **placed -> landed, end to end** | 170 | **11.3 h** | **45.5 h** | 19.8 h | |

The shares are of the sum of the stage means (8.4 + 12.2 + 3.2 + 9.1 +
1.0 h; the middle three are taken on the 99 lanes that have all four of
placed, PASS, GO and landed in order, which split 50 % / 13 % / 37 %).

Reds and send-backs in the same window:

| measure | value |
|---|---|
| wf 10 push runs on master | 234: 173 green, 32 red, 27 cancelled before they started (a newer push replaced the pending run), 2 running |
| master red (wf 10, push and schedule runs, from the first red to the next green) | 20 episodes, 45.2 h of 167 h (27 %); two of them 11.0 h and 12.7 h |
| keys that needed 2 or more review seats | 32 of 196 (16 %): 24 x 2, 5 x 3, 2 x 4, 1 x 8; 47 extra review seats |
| gate runs per lane tree (distinct head, tier and hour), one box | median 6, p90 20; 1,757 in all from 214 trees |
| gate wall time, one box | fast: n=1,237, median 9.9 min, p90 43 min; full: n=315, median 24 min, p90 121 min; 11 % / 10 % of runs had a failed part |
| gate-slot wait (`slot-wait=`, summed over parts), one box | 528 h in the week; per heavy part median 13..18 min, p90 ~50 min |
| lanes on the boxes (the GC notes, hourly) | this box: median 18 agents, 16 or more in 129 of 159 hours; the other box: median 25, 16 or more in 128 of 138 hours |

The CI red classes: section 7.

## 3. The bottlenecks, and the suspects confirmed or refuted

1. **Build to first PASS (36 %)** is the largest stage, and inside it the
   gate is the shared, scarce part: a lane runs it 6 times (median, p90 20),
   the box has 2 gate slots, and those runs waited 528 h for a slot in the
   week on one box. Confirmed as the first bottleneck.
2. **The land queue, GO -> landed (27 %, median 5.1 h, p90 23 h).** The
   gate runs inside the push, so master moving during it throws the run
   away (spec 016 land-slot page: 16 lost full gates, 8.8 h, in 2 days),
   and the orch therefore lands one lane at a time. At 22:00Z on 12-11,
   13 of the 14 working lanes on this box were idle, waiting for the SLOT
   behind one push that ran 27 min. Confirmed.
3. **The queue wait (25 %, p90 29 h)** follows from 2: the cap counts the
   lanes that wait for their land turn, and both boxes sat at or over 16
   lanes in 81 % and 93 % of the hours. The lane cap is confirmed as the
   gate of new work, but its cause is the land queue, not too few seats.
4. **The one-at-a-time land SLOT**: confirmed as the mechanism of 2. One
   hold is short (median 12.5 min) but the p90 is 88 min, and the re-gate
   that precedes it (GO -> READY, median 4.2 h) is what lanes wait on.
5. **wf 10 runs cancelled by the next push**: 27 of 234 (12 %). Refuted as
   a time cost: the pending run is replaced, nobody waits for it, and the
   next run covers the commit (landed -> green median 27 min, p90 78 min).
   It costs one thing: a commit with no verdict of its own, so a red is
   pinned to a range, not a sha.
6. **The review-vendor quota (agy out to 12-18)**: refuted as a fleet
   bottleneck. A review seat is placed in 5..9 min (median) and gives its
   verdict in 0.45 h (median, n=240). It shows in the tail only: grok's p90
   is 9.5 h, and single rows pinned to agy wait (the placer held 1 such row
   at 22:2xZ; c-871 waits on the owner's form 5cfbab6b).
7. **The pre-push gate time**: confirmed, but as runs x slots, not as one
   run's length: a fast gate is 9.9 min (median); the full tier 24 min
   (median) and 121 min (p90).
8. **Send-back loops**: confirmed small: 16 % of keys need a second review
   seat; 47 extra seats in the week.
9. **Master red 27 % of the time**: not on the brief's list, found here.
   A red master holds every ACCEPTED (wf 10 green is part of it) and lands
   lanes onto a red base.

## 4. The fruits

Seven at most, ranked by lane-hours saved per week per hour of work. The
savings are estimates built on section 2; each says what it assumes.

| rank | the driver's request | saves (lane-h / week) | work (h) | ratio | decides |
|---|---|---|---|---|---|
| 1 F1 | "Gate a head once. Before the review, run only your module's suite; the full tier only at land and for store, migration and auth changes; never re-run a gate on a head that passed it." | ~300 | 2 | ~150 | owner (a gate rule) |
| 2 F4 | "A lane that waits (for review, a GO or its land turn) frees its seat; the cap counts lanes that build." | ~1,200 (upper bound) | 16 | ~75 (upper bound) | owner (a cap rule) |
| 3 F2 | "A clean PASS is a GO without a human: the dispatcher rules only on a PASS with a W, a failed line check or a red test column." | ~270 | 6 | ~45 | orch |
| 4 F3 | "Land in trains: when 2 or more lanes are READY, the slot holder lands them as one stack with one gate; a red stack is bisected and its culprit goes back." | ~1,000 | 24 | ~40 | owner |
| 5 F6 | "Before you ask for a review, run the reviewer's checks on yourself (the review line check and the test column)." | ~60..100 | 4 | ~20 | orch |
| 6 F5 | "Master is never red for more than 1 hour: the lane that caused it fixes or reverts it first, ahead of every land." | ~25 master-red h (each holds every ACCEPTED) | 4 | ~6 | orch |
| 7 F7 | "Every instruction that changes a lane's state is written once where I read: in the lane's issue, with who, why and the outcome, and one post per lane when it ends, with a poll when it needs my ruling." | the owner's time | 8 | n/a | owner |

F3 saves the most in absolute hours; F1 is the cheapest and should go
first, since F3 and F4 both add gate load that F1 takes away. F7 is
ranked by the owner: it buys his view, not lane time.

### 4.1 F1: gate a head once

- **The request**: "Gate a head once. Before the review, run only your
  module's suite; run the full tier only at land and for store, migration
  and auth changes; never re-run a gate on a head that passed it."
- **The change**: a rule in the lane seed and the briefs, no code. The
  gate already caches a passed tree (`PASS-cached`, 4,682 part lines in
  the week on this box).
- **Saving**: the 1,757 gate runs and 528 h of slot wait in the week on
  one box come from a median of 6 runs per lane. At 3 runs per lane,
  about half of the slot wait goes: ~260 h, plus ~45 h of the 240 h of
  part time. Assumes the slot wait falls with the run count.
- **Risk and its guard**: fewer early runs find a red later. Guards: the
  land gate (inside the push) and wf 10 still run everything; the red
  target (section 5) must not rise; the gate log counts runs per lane (a
  count in `do_report_pre_push_part_times` is the follow-up).
- **How we see it worked**: gate runs per lane median 3, slot wait under
  150 h a week per box, red episodes not up.
- **Decides**: the owner (it changes when the gate runs).

### 4.2 F2: a clean PASS is a GO

- **The request**: "A clean PASS is a GO without a human; the dispatcher
  rules only on a PASS with a W, a failed line check or a red test column."
- **The change**: `do_spl_review_go` (spec 157 Rule 1, cron on the lease
  holder's box) already sends this GO; it sent 314 GOs since 2026-10-29
  (its `cron.out`, which has no timestamps, so this week's share is not
  known). Find which of its checks refuse the rest (its WARN lines name
  the message) and fix the R7 line or the check, whichever is wrong.
- **Saving**: PASS -> GO mean 3.2 h (n=103, p90 4.2 h). At a 0.5 h mean,
  ~270 lane-h a week.
- **Risk and its guard**: a GO on a PASS that was not clean. Guard: the
  checks review-go runs today; the dispatcher's send-back stays.
- **How we see it worked**: PASS -> GO p90 under 0.5 h.
- **Decides**: the orch.

### 4.3 F3: land in trains

- **The request**: "When 2 or more lanes are READY, the slot holder lands
  them as one stack with one gate; a red stack is bisected and its culprit
  goes back."
- **The change**: the land slot (`do_spl_land_slot`, refs on origin,
  SPL-7602) takes a list of READY heads; one worker rebases them in order,
  runs one gate on the top, pushes once. A red gate splits the stack.
- **Saving**: GO -> landed mean 10.0 h (n=144). With trains of 3..4 the
  READY lanes of one hour land with one gate; at a 3 h mean that is
  ~7 h x 144 ~ 1,000 lane-h a week, and the lost tries of spec 016 (8.8 h
  in 2 days) end too.
- **Risk and its guard**: one bad lane holds the others. Guards: bisect
  on red (at most log2 N extra gates); the gate runs on the exact stack
  that is pushed; wf 10 green before ACCEPTED, as today.
- **How we see it worked**: GO -> landed median 1 h, p90 4 h.
- **Decides**: the owner (it changes how a lane lands).

### 4.4 F4: the cap counts lanes that build

- **The request**: "A lane that waits (for review, a GO or its land turn)
  frees its seat; the cap counts lanes that build."
- **The change**: the placer's cap counts only lanes that are not
  waiting (READY, waiting for a review or a GO); or a waiting lane parks
  and is resumed on its message.
- **Saving**: queue wait mean 8.4 h (n=292). If half of it is the cap
  holding seats for idle lanes, ~1,200 lane-h a week; an upper bound,
  since the `After:` holds are in the same number.
- **Risk and its guard**: more lanes building means more gate load (2
  slots per box, 528 h of wait). Guards: F1 first; the box's CPU guard
  (load per core) stays the real cap; the slot-wait target (section 5)
  must not rise.
- **How we see it worked**: ask -> placed p90 under 8 h with the slot
  wait flat.
- **Decides**: the owner (lane caps are his).

### 4.5 F5: master red for at most 1 hour

- **The request**: "Master is never red for more than 1 hour: the lane
  that caused it fixes or reverts it first, ahead of every land."
- **The change**: a rule for the orch and the lanes; the red is found by
  `do_report_ci_gate` and the ci-red-note cron that exist. The fix or the
  revert takes the next land turn.
- **Saving**: 45.2 red hours in the week, two episodes over 11 h. At most
  1 h per episode: ~25 h less red a week.
- **Risk and its guard**: a hasty revert of a good change. Guard: the
  revert is a normal commit through the gate; the reverted lane goes back
  to READY.
- **How we see it worked**: no episode over 1 h; under 10 red hours a
  week.
- **Decides**: the orch.

### 4.6 F6: review-ready before the review

- **The request**: "Before you ask for a review, run the reviewer's checks
  on yourself: the review line check and the test column."
- **Saving**: 47 extra review seats in the week (16 % of keys). Halving
  them saves ~24 seats x (0.45 h review + ~2 h fix and re-gate, assumed)
  ~ 60..100 lane-h.
- **Risk and its guard**: none to reliability; the reviewer still runs.
- **How we see it worked**: keys with 2+ review seats under 8 %.
- **Decides**: the orch.

### 4.7 F7: the owner sees every instruction and can overrule it

What exists today:

- The discussions (`/t/<uuid>`) show the channel posts: agents posted
  4,494 of them in 1,128 topics in the week.
- Monitoring -> Lanes (`csi-spl-wui/src/pages/monitoring/lanes/index.vue`)
  lists live lanes with scope, discussion and issue keys; Monitoring ->
  Topics (`csi-spl-wui/src/pages/monitoring/topics/index.vue`) lists
  discussions with their issues.
- The issues hold condensed state ([lane issue and docs](lane-issue-and-docs.md)).
- **Not visible to him**: the spool traffic between the seats and the
  lanes. A channel-less message is shown only to its sender or recipient
  (`csi-spl-api/src/go/spool-hub-api/internal/store/view_topics_head.go:346`),
  and that traffic is where the instructions are: 9,086 messages from the
  three role seats to 654 lanes in the week (13.9 per lane), of which
  ~2,600 change a lane's state (1,264 with a GO, 734 ACCEPTED, 363
  send-backs, 218 SLOT); plus 13,544 messages between the role seats
  themselves (43 % of all spool traffic).

The smallest change that shows him all of it in one place:

- **The request**: "Every instruction that changes a lane's state (GO,
  send-back, HOLD, SLOT, ACCEPTED, a decline) is written once, as one
  line in the lane's issue: who, what, why, the outcome. The discussion
  gets one post when the lane ends, with the issue link, and a poll only
  when a decision is mine."
- **Cost**: ~2,600 issue lines a week, no topic noise (the issue already
  exists). Posts: one per landed lane at its end, ~170 a week across the
  112 discussions that had asks, about 1.5 per discussion a week; polls
  only on his rulings. A post per instruction instead would be ~2,600
  posts a week (~370 a day) on top of today's 4,494, which is the noise
  he complained of (d09832aa).
- **His vote**: the end-of-lane post carries a poll
  ([how to post](../help/how-to-post.md) section 7) with "keep" and
  "overrule"; an overrule files the follow-up issue.
- **Work**: one helper the seats call on each state change, which writes
  the issue line (~1 day); no new page.
- **Decides**: the owner.

The noise inside the seats (SPL-7776, c-003 msg 3e2fa66d): the done-claim
check sent c-003 9 false "names no sha" notes in one night, from lanes
whose work has no commit. Every checker should honour the result format's
`sha: none` line, and a dispatcher should not have to triage such notes.

## 5. Targets (proposals; the owner sets them)

| target | today (section 2) | proposed | where it is measured |
|---|---|---|---|
| ask -> placed, feature | median 1.8 h, p90 39.9 h | median 1 h, p90 8 h | `fleet_asks` + the placer's `placed:` notes |
| placed -> first PASS | median 3.8 h, p90 25.6 h | median 3 h, p90 12 h | issue `created_at` + the R7 PASS line |
| PASS -> GO | median 0.19 h, p90 4.2 h | p90 0.5 h | the R7 line + the GO message |
| GO -> landed | median 5.1 h, p90 23.3 h | median 1 h, p90 4 h | the GO message + git |
| landed -> live (hub / WUI) | p90 81 / 38 min | p90 45 / 20 min | wf 20 / 30 runs, `do_check_deploy_lag` |
| placed -> landed | median 11.3 h, p90 45.5 h | median 6 h, p90 24 h | issue + git |
| master red hours a week | 45.2 h (20 episodes) | 10 h, none over 1 h | wf 10 runs, `do_report_ci_gate` |
| keys with 2+ review seats | 16 % | 8 % | `fleet_asks` review seats per key |
| gate runs per lane | median 6, p90 20 | median 3, p90 8 | the gate log |
| gate-slot wait a week, per box | 528 h | 150 h | the gate log, `slot-wait=` |

Each of these needs one read-only report to be watched each week (the
joins of section 1); that report is the follow-up issue to file.

## 6. The owner's view and vote

Section 4.7 is the proposal (F7). What it gives him: one place per lane
(the issue) with every instruction, its reason and its outcome; one post
per lane in its discussion, read on his own time; a poll to overrule.
What it does not do: show the role seats' talk among themselves (13,544
messages a week); that stays in the spool, as relays and coordination,
not instructions.

## 7. CI red classes

`CI_GATE_RUNS=300 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`
(csi-spl-iac), wf 10 on master, 2026-12-04T19:28Z .. 2026-12-11T22:24Z:
222 green, 49 red, 27 cancelled, 2 running. First red per job (fail-fast
stops and schedule repeats left out), 54 in all:

| class | first reds | share | the signatures |
|---|---|---|---|
| WUI browser e2e (mock bundle), shards 1..8 and the mapped run | 41 | 76 % | a few UI assertions failing on several shas in a row: "newest-last, smooth" scroll (6 runs, 12-06), "a c-NNN id rewrites the block" (4 runs, 12-05), the topic menu (5 runs), "Cancel closes the box" / message edit (4 runs), FR-003 day tap (3 runs) |
| orc hermetic action tests 3/4 | 11 | 20 % | "no shell outside the allow-list reads the hostname" (4 runs, 12-05), "WUI tree still mentions shop entities" (2 runs, 12-08) |
| orc mapped action tests | 1 | 2 % | a gzip ceiling basis |
| iac suite | 1 | 2 % | the gate-slot wait line (a test of the gate slot itself) |
| hub Postgres gate | 1 | 2 % | `TestWorkspaceDocProperty` (360 s) |

What it says for the fruits:

- The two long red episodes (12-05, 11.0 h; 12-06, 12.7 h) are each one
  defect repeating unfixed over 6..17 runs, not many defects: F5 (fix or
  revert within 1 hour) would have cut both.
- Three quarters of the reds are the browser e2e, which the pre-push fast
  tier runs only when its mapped files are touched. A lane that changes
  what the browser renders proves it in Chrome before the push (repo
  CLAUDE.md cheap-gate table); F1 keeps that, and moves only the repeated
  full runs.
- No job is near its timeout (the highest p90 is 54 % of its limit, the
  orc feature tests), so the CI stage is not a time bottleneck.
