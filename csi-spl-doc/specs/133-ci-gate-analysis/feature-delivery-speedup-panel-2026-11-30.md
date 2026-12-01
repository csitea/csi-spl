# Feature delivery end to end: where the time goes, and 7 actions

Status: **v1.0**, analysis only (SPL-6915, epic SPL-2402). Nothing in code,
cnf, infra or the rulebook was changed to write it.

Owner HUM-10, t1 d14b7820, 2026-11-30 23:22Z (msgs 479b8ed3, b52b3d48):

> speed-up refactoring round
> e2e speed-up a new panel of experts is needed ... with 7 concrete
> executable actions to undertake to speed the whole software features
> delivery e2e

Rule followed: [lesson-speed-up-measure-first.md](../../doc/md/lesson-speed-up-measure-first.md).
Measure first, rank by the measurement, and land each action with a counting check.

## 1. How it was measured

- **Window**: 7 days, 2026-11-24 00:00Z to 2026-12-01 00:25Z. The code
  tree was `origin/master` `ef7298e61`.
- **Hub tables (prd)**: read with `cd csi-spl-orc && ENV=prd SQL="..." ./run -a do_spl_db_query`,
  read only. The tables were `fleet_asks` (the QUEUE asks: `created_at`,
  `enqueued_at`, and `updated_at` at `placed: <id>`), `messages`, and
  `estate_deploys`.
- **GitHub runs**: `gh run list -R csitea/csi-spl -w <file> -b master -L 1000 --created '>=2026-11-24' --json ...`.
  Step times came from `gh api repos/csitea/csi-spl/actions/jobs/<id>`.
- **Pre-push gate**: its verdict log (the `PASS` / `REFUSE` lines, `secs=`)
  for the window. Per-part times came from `cd csi-spl-iac && ./run -a do_report_pre_push_part_times`.
- **R7 review**: the `review/*` branches on origin. Each tip's committer time
  was matched to its commit's subject landing on `origin/master`.
- **Placer holds**: the spawn queue (`cd csi-spl-orc && ./run -a do_spl_spawn_queue`).
  The placer's `.place.wait` file on the orchestrator box was read once, at
  2026-12-01T00:22Z.
- **Percentiles**: p50 and p95 by nearest rank. Every number below carries its n.

## 2. The hop table

Times are in minutes. A **bold** hop is one of the 3 largest.

| # | hop | p50 | p95 | n | source |
|---|---|---|---|---|---|
| H1 | owner post -> first agent reply in the topic | 6.6 | 39.8 | 1,432 | `messages`, tenant t1, from HUM-10, first later message not from HUM-10 in the same task |
| H2 | owner's last post -> QUEUE ask created | 24.1 | 843 | 503 of 695 `dispatch-<8hex>` asks | `messages` x `fleet_asks.created_at`; it includes the discussion rounds |
| H3 | ask created -> enqueued | 0.2 | 2.5 | 962 | `fleet_asks` (`enqueued_at - created_at`), placed asks |
| **H4** | **queue wait, enqueued -> placed** | **25.8** | **2,257** | 962 | `fleet_asks` (`updated_at - enqueued_at`, reason `placed:%`) |
| H4a | of which: feature, no flag | 200.2 | 4,639 | 206 | same, `class='feature' and flag=''` |
| H4b | of which: feature + bypass | 10.4 | 279 | 433 | same, `flag='bypass'` |
| H4c | of which: bug / refactor | 72.3 / 28.3 | 477 / 277 | 170 / 137 | same |
| H4d | of which: R7 / review seats | 9.3 | 159 | 409 | same, `summary ~* '(R7\|review)'` |
| **H5** | **lane work, placed -> first `result` message** | **57** | **651** | 432 of 970 placed (45 % of lanes post a hub result) | `fleet_asks` x `messages` (`kind='result'`, from the placed id) |
| H6 | pre-push gate, whole run (PASS) | 0.35 (21 s) | 11.7 (703 s) | 802 | pre-push verdict log, `secs=` |
| H6a | pre-push refusals (deploy gate) | - | - | 61 in 7 d | same log, `REFUSE ... deploy-gate FAILED` |
| **H7** | **R7: review branch tip -> the commit on master (seat, verdict, GO, land)** | **198** | **1,356** | 33 of 91 `review/*` branches made in the window | `git for-each-ref refs/remotes/rv` x `git log origin/master` by subject |
| H8 | commit -> its wf 10 run created (pre-push + push) | 1.3 | 23.2 | 541 | `gh run list`, `createdAt` - committer time |
| H9 | wf 10 push -> verdict | 23.1 | 37.8 | 369 (303 green = 82 %; 170 of 640 runs cancelled as superseded) | `gh run list -w 10_ci-quality.yml` |
| H10 | wf 20 hub run (suite + deploys) | 27.1 | 43.1 | 85 (78 green) | `gh run list -w 20_hub-build-deploy.yml` |
| H10a | of which: hub suite pg leg / plain leg | ~22 / ~17 | 26 / 21 | 12 runs | `gh run view --json jobs` |
| H10b | of which: "Roll the 030 service" (canary), when it rolled | 12.3 (736 s) | 12.4 (741 s) | 34 of 80 deploy jobs (40 runs) | jobs API, step times |
| H11 | wf 30 WUI run | 10.6 | 12.1 | 134 (134 green) | `gh run list -w 30_wui-build-deploy.yml` |
| H12 | head commit -> served on prd, hub | 47.7 | 90.1 | 51 | `estate_deploys` (prd, success) x committer time |
| H12b | head commit -> served on prd, WUI | 10.5 | 38.3 | 139 | same |
| H13 | dev deploy -> prd deploy (same sha) | -0.1 | 0.7 / 1.4 | 51 hub / 138 WUI | `estate_deploys`: dev and prd roll in parallel |
| H14 | lane result -> ACCEPTED | not measurable | - | 5 (one box's spool only) | ACCEPTED messages are local spool files, not hub rows |

**The 3 largest hops**:

1. **H4, queue wait.** Its p95 is 37 h. A feature with no flag waits 200 min
   at p50 and 77 h at p95. In the window 1,097 asks were enqueued and 970
   were placed, so the line grows by about 18 a day. 80 rows were waiting at
   00:22Z. Half of what was placed is review seats (H4d: 465 of 974).
2. **H7, R7 review to land.** The p50 is 198 min. 52 of the 91 review
   branches change only `.md` or `csi-spl-doc/` files.
3. **H5, lane work.** The p50 is 57 min and the p95 is 651 min. Only 45 % of
   lanes send a hub `result` at all, so this hop is the least well observed.

Next after those is **H12, hub to prd** (47.7 min). 12.3 min of it is a
fixed canary window, and about 22 min is a pg test leg that runs before both
deploys.

**One fact changes the CI picture.** wf 10 (H9) is not on the path to
"served": a landed commit deploys through wf 20 / wf 30 whatever wf 10 says.
The owner deferred gating prd on wf 10 (spec 133 analysis.md, lines 434-440).
That is why no action below targets wf 10.

## 3. The panel

### 3.1 CI / build engineer

- **wf 10.** It gives a verdict in 23 min at p50, 82 % green (n=369), on
  hosted runners with no runner queue (start wait p50 0, n=369). The spec 133
  axis X1 target of 30 min or less is met. Its open items (F6 merge queue, the
  prd gate on wf 10) are owner-deferred, so they are not re-proposed here.
- **wf 20 hub legs.** These are on the served path. The pg leg (17-26 min)
  is the critical path before both deploys, and the prebuild (5-7 min) is
  already beside it. A5 (reusing wf 10's hub verdict, `075c1babd`) rarely
  hits: the file says wf 10's job "was never green when this job started" on
  31 push runs (`grep -n "WAIT_S = 0" .github/workflows/20_hub-build-deploy.yml`).
- **Proposal: action 4.** Split the wf 20 pg leg.

### 3.2 Release / deploy engineer

- **Canary time.** A hub roll spends 736 s (p50, n=34) in the canary step.
  The canary is on in dev and in prd (`grep -n -A1 "canary:" csi-spl-cnf/csi-spl/{dev,prd}.env.yaml`
  shows `enabled: true` in each). Its window is a fixed `minutes: 10`
  (`csi-spl-cnf/csi-spl/all.env.yaml` line 474).
- **Dev proves nothing first.** Dev and prd deploy in parallel (H13, about
  0 min apart, n=51). The dev canary therefore lets nothing reach dev before
  prd, and it holds a runner for 12 min.
- **WUI.** It is fast (H11, 10.6 min) and needs nothing.
- **Proposal: action 3.**

### 3.3 Fleet scheduling / queueing engineer

- **Arrivals beat throughput.** 1,097 asks arrived against 970 placements in
  7 days (`fleet_asks`, enqueued per day vs placed per day). No ordering rule
  shortens the line while that holds. Only more capacity or less demand per
  feature does.
- **Review seats.** They are 48 % of placements (465 of 974). That makes
  action 1 the biggest capacity lever, not just a review-time lever.
- **Starvation.** A feature with no flag is starved at the tail (p95 77 h).
  A bypass feature waits 10 min. Order is priority, then class, then time
  (spec 150 3.4). Nothing ages a row up.
- **Holds at 00:22Z.** 20 of the 80 queued rows had a reason in `.place.wait`:
  - 10 After-holds (`csi-spl-orc/src/bash/run/spl-spawn-after.func.sh`
    lines 241 and 251)
  - 4 quota "weekly unknown" pins
  - 3 owner pauses
  - 2 grok quota holds
  - 1 overflow hold

  The priority-1 row had waited 4 days on a prerequisite lane on the other
  box, "its own pushes are not readable from here" (line 251).
- **Proposals: actions 2 and 5.**

### 3.4 Code review process engineer

- **Time per reviewed row.** R7 costs 198 min at p50 per reviewed row (n=33).
  The R7 seat itself is placed fast (H4d, p50 9.3 min). The rest is review
  work, the review line check, the GO and the land.
- **Docs-only share.** 52 of 91 review branches are docs-only. Rulebook R7
  (`csi-spl-doc/doc/md/rounds-rulebook.md`, section 2.7) already lets a
  trunk-red fix be reviewed after it lands (2.11.3). The same post-land review
  fits a docs-only change that is not a spec sign-off.
- **Already in flight, not re-proposed:**
  - the review-go fixes (SPL-6843, SPL-6846, SPL-6857)
  - the queued lanes `c002-review-seat-30min-kick` and
    `c002-review-line-check-second-log` (`do_spl_spawn_queue`, 00:2xZ)
- **Proposal: action 1.**

### 3.5 Developer-experience engineer

- **Gate time.** The pre-push gate is cheap at p50 (21 s) and long at the
  tail (p95 703 s, n=802).
- **Refusals.** The 61 refusals cost a fix, a rebase and a rerun each. The
  most frequent causes were:
  - release-note: 12
  - hygiene: 8
  - api: 8
  - wui: 7
  - iac: 5
  - commit-links: 4

  The release-note, hygiene and commit-links parts run in 1-25 s
  (`do_report_pre_push_part_times`). They could run when the commit is made,
  so the error shows before the push.
- **No such hook today.** `ls csi-spl-orc/src/bash/features/spawn-agents/hooks/`
  -> `post-checkout pre-push pre-push-trampoline`.
- **Measurement noise.** 153 of the 168 `REFUSE` lines and all 153
  `OVERRIDE` lines in the log come from test fixtures under a temp dir, not
  from pushes. They are noise in the measurement only.
- **Missing measurement.** The feature hops H5 and H14 cannot be measured
  from the hub, because lanes' results and ACCEPTED messages mostly stay in
  box-local spool files.
- **Proposals: actions 6 and 7.**

## 4. The 7 actions, ranked by expected saving

| # | action | hop | baseline (command, number, n, sha) | expected gain and its basis | files / actions it changes | lands with (test or count) | risk | owner decision |
|---|---|---|---|---|---|---|---|---|
| 1 | **Post-land review for docs-only changes.** A change that touches only `csi-spl-doc/**` or `*.md`, and is not a spec v1.0 sign-off, lands after the author's gate. The R7 seat reviews it on master within 1 h, as 2.11.3 does for a trunk-red fix. A FAIL becomes a revert plus a fix lane. | H7, H4 | review tip -> master p50 198 min, p95 1,356, n=33; 52 of 91 review branches docs-only; review seats 465 of 974 placements (`fleet_asks`, `ef7298e61`) | **~198 min** off about 57 % of reviewed rows. Review seats on the blocking path fall by up to half, so placements free up about 25 % (465 x 0.57 / 974 ≈ 27 %). This is the largest lever on H4 too. | `rounds-rulebook.md` R7 / 2.11.3 (the rulebook's own lane), `do_spl_review_go` (a docs-only class), `do_spl_spawn_enqueue` (review seat placed after the land) | a review-go test: a docs-only sha gets GO without PASS, and a sha touching any `.sh`/`.go`/`.vue` still needs PASS (red control). A weekly count of post-land FAILs, target < 5 % | doc errors land unreviewed for up to 1 h; a revert costs one commit | **yes**: it changes the R7 rule |
| 2 | **Age a queued row up.** A queued row moves up one class tier per 24 h in line. The enqueue says when the line is longer than one day of placements (about 139 a day). | H4 | non-flag feature wait p50 200 min, p95 4,639, n=206; 80 queued, oldest 115 h (`fleet_asks`, 2026-12-01 00:2xZ) | p95 for a non-flag feature from about 77 h to 24-48 h. The basis is that the oldest rows rise every 24 h, so a row stays waiting only while all older or higher rows do too. p50 changes little. | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` (the pick), the hub's queue order (rdb `queue_rank`, spec 150 3.4), `spl-spawn-enqueue.func.sh` (the line-length WARN) | `spl-spawn-queue.tst.sh` / placer test: a 25 h feature row outranks a 1 h bug row of the same prio, a 1 h one does not (red control). Weekly `fleet_asks` p95 per class | the bypass rows lose some head-of-line priority | **yes**: spec 150 poll Q5 fixed the order |
| 3 | **Prd canary ends on evidence; no dev canary.** End the prd canary once at least N probed requests have shown 0 5xx, with a floor of 3 min and the cap of 10 min. Turn the dev canary off: dev and prd roll in parallel. | H12, H10b | rolled canary step p50 736 s, p95 741 s, n=34 of 80 deploy jobs; dev->prd lag p50 -0.1 min, n=51; hub commit -> prd p50 47.7 min, n=51 | **~7-9 min** off every hub prd roll, from 12.3 down to 3-5 min. The basis is the floor plus about 2 min of `metrics_lag_s` (cnf 120). It also frees 12 runner-minutes per dev roll. | `csi-spl-cnf/csi-spl/dev.env.yaml` (`canary.enabled`), `all.env.yaml` (`canary.min_requests`, `min_minutes`), `do_canary_hub_deploy` | canary test with a stub probe (`canary-hub-deploy.tst.sh` case 14): N clean probes after the floor end the window early, one non-200 probe stops the early end and runs the window to the cap, and 2 non-200 in a row still fail (red controls). Case 2: an early-ended window still rolls back when the Monitoring 5xx of the canary revision reach `max_5xx` and exceed `max_5xx_pct`. wf 20 step time is reported by `do_report_ci_gate` | a low-traffic hour ends at the 10 min cap, same as today | **yes**: canary policy (SPL-2249) |
| 4 | **Split the wf 20 hub pg leg in two.** Two package shards replace the one pg leg, as wf 10 does with its hub jobs. Deploy still needs both green. | H10, H12 | wf 20 run p50 27.1 min, n=85; pg leg 17-26 min, plain 15-21 min, prebuild 5-7 min (12 runs) | **~6-9 min** off hub push -> served. The basis is that the pg leg is the longest pre-deploy job. Halving it leaves plain (about 17 min) as the critical path. | `.github/workflows/20_hub-build-deploy.yml` (matrix `part`), `csi-spl-api/src/bash/tests/run-all-tests.sh` (a shard selector) | a test that the shard union equals the full package list (no package dropped, red control: drop one). wf 20 suite time before and after, n ≥ 20 | coverage floor computed per shard must be merged | no |
| 5 | **Cross-box After: release through the hub, plus a stale-hold alarm.** `do_spl_push_master` records `(lane slug, landed sha)` on the hub. `spl-spawn-after` reads it for a far lane instead of waiting for a `review/<slug>` branch. A row held over 12 h pages the dispatch holder once. | H4 | the priority-1 row waited 4 d on a far lane (`.place.wait`, 2026-12-01 00:22Z); 10 of 80 queued rows are After-held (n=1 snapshot, no history kept) | the far-lane hold ends within one placer tick (1 min) of the prerequisite landing, instead of never. The size of the gain is unproven: no hold history exists. The 12 h alarm also bounds the never-releasing case. | `csi-spl-orc/src/bash/run/spl-spawn-after.func.sh` (line 251 path), `do_spl_push_master`, the hub lane-map write | `spl-spawn-after.tst.sh` (the far-lane case at line 628): its row is released by a hub push record (red control: no record stays held). A count of held rows over 12 h, target 0 | a hub write per push (one row) | no |
| 6 | **Commit-time hook for the 1-second parts.** A `commit-msg` hook in `spawn-agents/hooks/` runs release-note, hygiene and commit-links on the commit being made. It warns, and the pre-push gate stays the gate. | H6 | 61 deploy-gate refusals in 7 d, 24 of them release-note/hygiene/commit-links; pre-push PASS p50 21 s, p95 703 s, n=802 | 24 of 61 refusals (about 39 %) are caught at commit time. Each saves a fix + rebase + gate rerun, roughly 1-12 min. That is about 1-4 agent-hours a week, little on the critical path. | `csi-spl-orc/src/bash/features/spawn-agents/hooks/commit-msg` (new), the hook installer, `check-release-note.func.sh` (reuse) | hook test: a commit without a release note warns, and one with it is silent. A count of release-note refusals per week, target ≤ 2 | a slow hook would tax every commit; cap it at 3 s | no |
| 7 | **`do_report_feature_flow`: the hop table as an action, weekly.** Lanes send their `result` and the ACCEPTED through the hub as well, so H5 and H14 become measurable. | all, H5, H14 | H5 seen for only 432 of 970 placed lanes; H14 n=5, one box only | no direct minutes. It turns this one-off table into the guard every action above lands against (as F0 `do_report_ci_axes` did for spec 133). **Land it first.** | new `csi-spl-orc/src/bash/run/report-feature-flow.func.sh`, `spool-send.sh` (hub copy of result/ACCEPTED) | a test on a fixture DB: a known 3-ask, 2-deploy history gives the known p50s. A count of placed lanes with a hub result, target ≥ 90 % | none in prd; reads only | no |

**The order to run them.** Action 7 lands first, so actions 1-6 have their
before-and-after numbers. Actions 1, 2 and 3 need the owner. Actions 4, 5 and
6 can go to lanes now.

## 5. The owner's decisions

These are the questions only the owner can answer. They should go to the
owner as a poll form in topic d14b7820; the dispatch holder posts it.

1. **Action 1.** Should a docs-only change that is not a spec sign-off get
   its R7 review after it lands, within 1 h, with a revert on FAIL?
2. **Action 2.** Should a queued row move up one class tier per 24 h in line?
   This changes spec 150 Q5's order.
3. **Action 3.** Should the dev hub canary go off, and should the prd canary
   end after N clean requests, between 3 and 10 min?

## 6. What this does not claim

- **H2 and H5 are lower bounds of the real waiting.** H2 starts at the
  owner's *last* post before the ask. H5 ends at a lane's *first* hub result,
  which can be an early status.
- **H7 matches by subject.** 58 of the 91 review branches matched no master
  subject. They were not landed yet, were reworded, or were not code reviews.
  The 198 min p50 is for the 33 that matched.
- **Some numbers are from one box or one moment.** The ACCEPTED count (n=5)
  is from one box's spool. The hold counts are one snapshot.
