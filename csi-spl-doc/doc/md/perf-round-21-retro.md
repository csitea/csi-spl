# Perf round 21 (p21) - retrospective

Read 2026-11-30, 00:58Z to 01:10Z, on trunk **`d3c16354c`** (`origin/master`). Doc
only. Each count names the command that produced it; n=1 per command unless stated.
This is R8 of [rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list
for perf round 22 (planner queued by the holder: ask d284daf0, topic t1 7c9f19b8,
SPL-6841). Times are UTC (commit dates are stored as `+01:00` / `+02:00`; every time
below is converted).

Plan: [perf-round-21-plan.md](perf-round-21-plan.md), v0.2 `01452f49` (panel seat
g-270, grok, PASS, commit `58d3432d9`; v0.1 `ea91beb28` FAIL, folded in v0.2).
Window `W=2026-11-24T21:21:34+02:00` (`92caf63c2`, the newest `docs(p20-plan`).
Editor and this close: c-222 (claude, the specs_and_docs backup while agy is out of
quota), issue SPL-6813. Seat files: [perf-round-21/](perf-round-21/).

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-11-24T21:21:34+02:00" --format='%h %cI %s' -E --grep='\(p21-'`
-> 2 row commits (and the plan's own `docs(p21-plan` commits):

| row | sha | issue | author | R7 seat | landed (commit) | `ci_initial_gzip_kb`, CI |
|---|---|---|---|---|---|---|
| p21-02 `wui-entry-error-journal-view-lazy` | `59c6b8009` | SPL-6824 | c-359 (claude) | g-380 (grok) | 2026-11-29 19:34:54Z | 154.3 -> **153.8** (wf 10 run 46304577799 on `286d832e0`) |
| p21-01 `wui-entry-spool-client-send-select-lazy` | `871194f1a` | SPL-6829 | c-709 (claude) | g-752 (grok) | 2026-11-30 00:31:09Z | 153.8 -> **153.2** (wf 10 run 46329503062 on `871194f1a`) |

The 154.3 baseline is CI's bundle of `e55f43e7e` (plan section 1). Each CI reading is
the `PASS ci_initial_gzip_kb` line of the wf 10 job `wui: nuxt generate (mock
tenant)`, n=1 per run. Between the read trees other WUI commits landed too
(`git log --oneline e55f43e7e..286d832e0 -- csi-spl-wui/src | wc -l` -> 10;
`286d832e0..871194f1a` -> 7), so a CI step is not one row's gain alone. The rows' own
same-base pairs (box, n=2 each side, in the commit bodies): -0.5 KB (row 02) and
-0.7 KB (row 01); planned (computed): -0.41 and -0.56 KB. CI over the round: 154.3 ->
153.2, **1.8 KB under the 155.0 ceiling**. `ci_home_gzip_kb` on `871194f1a`: 345.9 of
352.1.

- R5 (WUI rows): `SHA=871194f1a ENV=dev ./run -a do_check_deploy_lag` -> `dev wui
  current served=871194f1`; `ENV=prd` -> `prd wui current served=871194f1` (00:58Z).
  `59c6b8009` is an ancestor of `871194f1a` (`git merge-base --is-ancestor` rc 0), so
  both rows are served on dev and prd. No row changes a hub input (hub `n=0`).
- Pushes: one landing commit per row.

## 2. CI (R11)

`gh run list --commit <full sha>` (01:0xZ):

- `871194f1a`: push 10 (46329503062), 16, 30, 50, 61, 63 success; schedule 00, 21, 40
  success; workflow_run 12 skipped (3). R11: **pass** on its own run.
- `59c6b8009`: push 16, 30, 50, 61, 63 success; push 10 (46302607754) **failure**: one
  job, `wui: browser e2e (mock, generated) 6/8`, one file,
  `tests/e2e/monitoring-topics-like-lanes.test.mjs` (`FAIL T1/T2 1440 lanes: the Lanes
  layout ...`, on the first run and the retry). That file tests the Lanes view, which
  row 02 does not touch (`git show --stat 59c6b8009`: the error journal, its view
  module, DebugPanel and three unit tests). The next completed, not cancelled wf 10 run
  whose head contains `59c6b8009` is 46304577799 on `286d832e0`: **success**. R11:
  **pass** (R11.2, the red job is not the row's).

## 3. Review lines (R8 step 1), C7, 2.7.5

| row | line check | C7 |
|---|---|---|
| p21-02, g-380 PASS `24a82f0a3` | on this box `REVIEW_LINE='<line>' ./run -a do_spl_review_line_check` -> `E2E 24a82f0a3018 selects:` 13 files, `NOTE read as <user> (sudo -n)`, `OK 27 of 27 named in ran: are commands in` the reviewer's session log `(330 commands read)`, **rc 0** | `git diff 24a82f0a3 59c6b8009 -- <its 7 files> \| wc -l` -> 0 |
| p21-01, g-752 PASS `b398c9e3a` | on this box -> `REFUSED the log is on box 'the box of g-752 ...'`, rc 2 (g-752 is on the other box). With `REVIEW_LINE_SYNTAX=1` -> **`SYNTAX FAIL ran: lacks an e2e file the map selects`**, `E2E b398c9e3ab4c selects: channel-people.test.mjs monitoring-costs.test.mjs calendar.test.mjs tenant-channel-box-pins.test.mjs calendar-phone-peek.test.mjs`, `MISSING e2e monitoring-costs.test.mjs`, rc 1. The full check, run by g-752 on its box (spool msg 3c0a1992, tree `21514b0f7`, n=1): `E2E b398c9e3ab4c selects:` the 11 files the line names, `NOTE read as <user> (sudo -n)`, `OK 26 of 26 named in ran: are commands in` the reviewer's session log `(290 commands read)`, **exit 0** (section 3.1) | `git diff b398c9e3a 871194f1a -- <its 4 files> \| wc -l` -> 0 |

- C7 holds for both rows: the landed sha's files equal the reviewed sha's.
- 2.7.5: `git log origin/master --since="$W" -E --grep='\(p21-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f3`
  -> `grok`, `grok`; both authors are claude. Cross-vendor on both rows; 2 of 2 rows
  carry a `^review:` line.
- C4 `NOT RUN` entries: p21-01's line names two, `perf-budget.py bundle` (the
  published pair was against an older parent) and `send-latency n=6` (same pair, no
  cold tab). Both numbers are in the commit body, measured by the author, not by the
  reviewer; the CI reading in section 1 covers the bytes. p21-02's line has none.

### 3.1 The e2e selection of one sha differs per box

The line's `ran:` names 11 e2e files (`grep -o 'tests/e2e/[a-z-]*.test.mjs'` -> 11).
On the reviewer's box the map selects exactly those 11 for `b398c9e3a` and the full
check exits 0 (section 3, g-752's output). On this box, on the same sha, the map
selects 5, one of them `monitoring-costs.test.mjs` (`cd csi-spl-iac &&
WUI_E2E_RANGE=b398c9e3a^..b398c9e3a ./run -a do_check_pre_push_e2e` prints
`tests/e2e/monitoring-costs.test.mjs 53 180` among its picks, and `CUT ... budget`
lines), so `REVIEW_LINE_SYNTAX=1` here reads `MISSING e2e monitoring-costs.test.mjs`.
Not a tree difference: run again here on `88476e245`, which contains the reviewer box's
tree `21514b0f7` (`git merge-base --is-ancestor` rc 0), the syntax check still selects
the same 5 and fails (01:2xZ, n=1). The holder ran the full check on the reviewer's
box too (spool msg f0357679): the same 11 files, `OK 26 of 26`, rc 0.
The verdict is the full check on the log's box (rc 0): the line is **verified**. The
selection depends on the box that reads it (unchecked guess: per-box timing data
behind the budget cut), so a syntax check on another box can fail a line that is
valid. Input 5 in section 6.

## 4. What the round taught

- **The 2-row aim held** (5.1). Both rows were byte rows on one budget.
- **The plan's computed gains were low by about 0.1 KB each** (-0.41 / -0.56
  planned, -0.5 / -0.7 measured same-base). Computing from the moved functions' own
  bytes misses what goes with them (row 01 also took `uuid` and the `parseMention`
  import).
- **p20-01 and p20-04 stayed out with their numbers** (plan section 6: `fitStrip`
  30.9 -> `readSnap` 43.7 ms/open; topic open 253 -> 232 ms, quartiles overlap,
  n=12 each). They need no p22 row.
- **Row 01 waited behind another lane's files** (seat state `bf855c2bc`: "p21-01 held
  behind c-622's lane"), and its push needed a scope extension for
  `live-ws-request.test.mjs`, granted by the holder (body: `c-002 f8164ae1`, choice T
  on blocker b733e9e4). Row 02 landed about 5 h before row 01.
- **Row 02's own wf 10 was red on a Lanes e2e** it does not touch (section 2). The
  next run was green; R11.2 covered it.
- **p21-01's latency case is half measured**: on the mock, the lazy chunk was already
  loaded before the first send in 6 of 6 runs on both sides. A live tab whose first
  screen loads no lazy method, so the first send waits once for the chunk, was not
  measured (body of `871194f1a`). Input 3.

## 5. Branches (R8 step 2)

`cd csi-spl-orc && ROUND=p21 PRUNE_SINCE="2026-11-24T21:21:34+02:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `REF review/p21-01 b398c9e3ab4c...` and `OK DRY_RUN round p21: 1 branch(es)
listed, 0 kept unlanded, 0 before the window on origin, nothing deleted` (01:0xZ).
`review/p21-02` is already gone. `review/p21-01` holds the reviewed sha that the full
line check on the other box must resolve (3.1), so it is pruned only after that check
is back. It came back rc 0, and
`ROUND=p21 PRUNE_SINCE="$W" DRY_RUN=0 ./run -a do_git_prune_round_branches` -> `DELETED
review/p21-01 b398c9e3ab4c...`, `OK round p21: deleted 1 branch(es) on origin` (01:1xZ);
`git ls-remote origin 'refs/heads/review/p21-*' | wc -l` -> 0. Not matched by the prune and left for the holder:
`review/c002-perf-round-21-grok-seat` and
`wip/g-270-c002-perf-round-21-grok-panel-seat` (both `58d3432d9`; its seat file is on
master as `0cdf2ff54`).

## 6. Inputs for perf round 22

Read on `d3c16354c` unless stated.

1. **First-load bytes: 153.2 of 155.0 on CI** (wf 10 run 46329503062 on `871194f1a`,
   n=1), 1.8 KB of headroom; `ci_home_gzip_kb` 345.9 of 352.1 (6.2 KB).
2. **Spec 027's `perf-budgets.json` still carries `metrics.ci_initial_gzip_kb` 151.9**,
   a box estimate on `f7b35176e` (its own text: "Estimate for CI, not a CI reading").
   CI read 153.8 on `286d832e0` and 153.2 on `871194f1a`. The p21 plan's section 8 said
   this close would fold the readings in; it does not, because that file is outside
   this seat's files (plan, seat dir, retro). A small doc row, or the holder's call.
3. **p21-01's unmeasured case** (section 4): the first send in a tab whose first
   screen called no lazy spool method. Measure on dev with a read-only probe before it
   becomes a row: neither a gain nor a cost is known.
4. **The plan's section 6 left-outs, unchanged**: the default layout's closed-at-paint
   parts (about 0.7 KB, plus at most 2.5 KB for a `UserMenu` panel split, computed);
   the rest of `spool-client.mjs` (5.9 KB of the entry) only after a per-method map of
   what the first screen calls; p20's other left-outs keep their p20 numbers.
5. **Not a perf row; for the holder**: section 3.1, the e2e map selects a different
   set for one sha on each box, so `REVIEW_LINE_SYNTAX=1` on another box fails a line
   the full check passes. Whether the selection is meant to be the same on every box
   is a question for the owner of `check-pre-push-e2e.func.sh` /
   `spl-review-line-check.func.sh`.

## 7. Open at this commit

Nothing: both lines verified, `review/p21-01` pruned. The two seat branches of
section 5 are the holder's.

## 8. Commands

```bash
W="2026-11-24T21:21:34+02:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(p21-'
git log origin/master --since="$W" -E --grep='\(p21-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f3
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
cd csi-spl-orc && REVIEW_LINE_SYNTAX=1 REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
git diff <reviewed> <landed> -- $(git show --name-only --format= <landed>) | wc -l
gh run list --commit <full sha>
cd csi-spl-orc && SHA=<sha> ENV=<dev|prd> ./run -a do_check_deploy_lag
cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e
cd csi-spl-orc && ROUND=p21 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
cd csi-spl-orc && ROUND=p21 PRUNE_SINCE="$W" DRY_RUN=0 ./run -a do_git_prune_round_branches
```
