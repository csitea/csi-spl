# Perf round 24 (p24) - retrospective

Read 2026-12-04, 21:19Z to 21:40Z, on trunk **`6230d11a1`** (`origin/master`). Doc
only. Each count names the command that produced it; n=1 per command unless stated.
This is R8 of [rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list
for perf round 25. Times are UTC (commit dates are stored as `+01:00` / `+02:00`;
every time below is converted).

Plan: [perf-round-24-plan.md](perf-round-24-plan.md), v1.0 `3836983c2` (landed as
`9f617d60f`; panel seat c-463, claude under waiver 1a7c70da, PASS; v0.1 `885712480`
FAIL with W1 to W3, folded in v1.0). Window `W=2026-12-01T07:57:29+02:00` (`8cdf651c8`,
the newest `docs(p23-plan`). Planner of v1.0: c-441 (claude), closed before the
round's rows landed; this close is written by c-999 (claude, the p25 planner seat,
the specs_and_docs backup while agy is out of quota), issue SPL-6949. Seat files:
[perf-round-24/](perf-round-24/).

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-12-01T07:57:29+02:00" --format='%h %cI %s' -E --grep='\(p24-'`
-> 2 row commits (and the plan's own 5 `docs(p24-plan` commits):

| row | sha | issue | author lane | R7 seat | landed (commit) | gain |
|---|---|---|---|---|---|---|
| p24-01 `api-lane-topics-batch` | `cf1d829fc` | SPL-7016 | c-503 (claude) | c-564 (claude, waiver 1a7c70da) | 2026-12-02 05:44:21Z | the hub reads many topics in one frame (1 to 200 ids); the counting tests' RED/GREEN are in the commit body. One-topic call before the change on the prd hub: 0.455 / 0.427 / 0.465 s (n=3). Its own served timing was not taken (below) |
| p24-02 `orc-topic-state-one-read` | `0604525f7` | SPL-7100 | c-653 (claude), resuming c-148's branch | a-784 (agy) | 2026-12-04 05:26:47Z | the real queue view on the prd hub, untraced: 48.49 / 24.66 / 34.76 s -> **10.84 / 10.82 / 13.27 s** (n=3 each side, load 41-51, 35-36 queued rows); `spool` starts per view 39 -> **3** (`strace -f -e trace=execve`, n=1 each side) |

- **The placer tick** (row 02's served number, c-653's report to the holder, read
  only on the orch box with the plan's `ps -o etimes` sampling): before (p24 editor
  4, 2026-12-02 21:03-21:27Z) n=8 whole ticks, 45 / **115** / 502 s (min / median
  / max, load 15.5-109.8); after (2026-12-04 05:52-06:11Z) n=13, 35 / **61** / 108 s
  (load 17.0-48.6). The load differed between the windows and the before side was
  not re-taken, so the median drop mixes the code change with a lighter load; the
  computed share of the pause reads stays about 17 s per tick (44 x 0.394 s).
- **Row 01's served timing** (plan section 1: `--topics` against the one-topic calls
  on the prd hub, n=3 each side) **was not taken**: c-503 was paused by the refactor
  workday hold at 07:00Z on 12-02, waiting for the hub roll, and was retired at
  08:36Z (its state file under the spool's `.retired/c-503.20261202T083618Z/`)
  before the resume. Row 02's after-timing ran against that served read, so the
  round's gain is measured end to end, not per row.
- The gain is smaller than the plan's -40 s per view because the queue held 35 rows
  on 12-03, not 69 (c-653's commit body).
- R5: row 01 changes `csi-spl-api` (9 files), served on both environments:
  `SHA=cf1d829fc3 ENV=dev ./run -a do_check_deploy_lag` -> `dev hub current
  served=aae9646d`, `ENV=prd` -> `prd hub current served=aae9646d` (21:2xZ);
  release `v5.8.3-c4` (`do_release_note_link`). Row 02 changes `csi-spl-orc` only (4
  files): nothing to deploy; `git -C <desk checkout> merge-base --is-ancestor
  0604525f72 HEAD` rc 0 (the placer's checkout, at `6230d11a1`).
- Pushes: one landing commit per row. Row 01 is an ancestor of row 02
  (`git merge-base --is-ancestor cf1d829fc3 0604525f72` rc 0), as batch 2 asked (R1).

## 2. CI (R11)

`gh run list --commit <full sha>`:

- `cf1d829fc`: push 10 (46819940480) **success**, 20 (46819940683) success, 16, 50,
  61, 62 success. R11: **pass** on its own run. Wf 20's own roll was held by the
  hub's 2-hour coalesce (c-503's state file); the scheduled catch-up (21) rolled it
  later.
- `0604525f7`: push 10 (47273958757) **cancelled**, superseded by the next master
  commit's run; 16 and 67 success. The first completed wf 10 run whose head contains
  it: 47275698619 on `d360a5977`, **success** (06:10:25Z);
  `git merge-base --is-ancestor 0604525f72 d360a59770` rc 0. R11: **pass** (2.11.1).

## 3. Review lines (R8 step 1), C7, 2.7.5

Both reviewers' session logs are on this box, so each line was checked in full here
(`REVIEW_LINE='<line>' ./run -a do_spl_review_line_check`, csi-spl-orc):

| row | line check | C7 |
|---|---|---|
| p24-01, c-564 PASS `e6f80e78c` | `OK 8 of 8 named in ran: are commands in` the reviewer's session log `(109 commands read)`, **rc 0** | `git diff e6f80e78c cf1d829fc -- <its 9 files> \| wc -l` -> 0 |
| p24-02, a-784 PASS `3013450b5` | `OK 8 of 8 named in ran: are commands in` the reviewer's session log `(48 commands read)`, **rc 0** | `git diff 3013450b5 0604525f7 -- <its 4 files> \| wc -l` -> 0 |

- 2.7.5: `git log origin/master --since="$W" -E --grep='\(p24-0[12]' --format=%B |
  grep '^review: ' | cut -d' ' -f2,3` -> `a-784 agy`, `c-564 claude`: 2 lines for 2
  rows. Row 02 is a cross-vendor pair (agy on a claude author). **Row 01 is a
  same-vendor pair** (claude on claude), under waiver 1a7c70da as c-001 extended it
  for SPL-7016 (named in the line's `read:`), as the plan's panel seat was.
- The wider grep of 2.7.5 (`--grep='p24-'`, no row id) prints 4 lines: also the
  panel seat c-463's line in the signed plan commit `9f617d60f`, and a-341's in
  `f0335807d` (SPL-7075, not a round row, its body names `p24-`). Read per row id,
  as above.
- C4 `NOT RUN` entries: none named in either line. Row 02's author notes that
  csi-spl-orc `run-all-tests.sh` was still running at a rotation and not read; the
  reviewer ran the row's test column and the pre-push gate.
- The reviewer's notes on row 01 (c-503's state file, msg da698d73): N1, an orc
  boot-restore test flake; N4, no test counts the hub's store reads per frame (the
  plan's "200 ids must not cost 200 x (5 + workspaces) reads"). Row 01's author also
  reported a gap: `laneTopic` (`box_lane.go`, outside the row's sites) still walks the
  workspaces per id for an 8-hex id outside its own tenant and for a v5 relay hash.
  None blocks; input 4.

## 4. What the round taught

- **A trace can hide the cost.** p23 read the queue view's archive read at 8.2 s
  under `bash -x`; untraced it was 40 to 44 s of a 56 to 59 s view (p24 editor 3.2,
  3.4). Read waits untraced and count process starts with `strace`.
- **A two-row round across two repos needs a deploy gap in the plan.** Row 02 had to
  wait for row 01's hub roll on both environments and in each box's binary, not only
  its land; the plan said so (batch 2), and the fallback kept a half-served state
  safe.
- **A paused lane loses its served numbers.** Row 01's lane landed at 05:44Z, its
  hub rolled after wf 20's 2-hour hold, the workday hold paused the lane at 07:00Z,
  and the lane was retired before the resume: the per-row served timing was never
  taken. A row whose served number needs a deploy should hand that measurement and
  its harness to the holder (or the retro) when it is paused.
- **Row 02 was resumed by a second lane** (c-148 wrote it, c-653 rebased and landed
  it after the b15f4059 pause), with one test-file conflict; the resume worked
  because the first lane's branch `wip/c-148-c002-perf-round-24-p24-02` stayed on
  origin.
- **R16 was not re-read here**: row 01 landed 12-02 05:44Z and row 02 12-04 05:26Z.
  Row 02's batch gate was row 01 served (after the 2-hour hold) plus SPL-6891 on
  `spl-spawn-place.func.sh`, and the round's topic was paused (b15f4059) in between;
  this retro did not read when the last of those cleared.

## 5. Branches (R8 step 2)

`cd csi-spl-orc && ROUND=p24 PRUNE_SINCE="2026-12-01T07:57:29+02:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `KEEP wip/c-148-c002-perf-round-24-p24-02 1 unlanded` and `OK DRY_RUN round p24: 0
branch(es) listed, 1 kept unlanded, 0 before the window on origin, nothing deleted`
(21:2xZ). `review/p24-01` and `review/p24-02` are already gone. The kept head is
c-148's first version of row 02, superseded by c-653's landed `0604525f7`; it is
unlanded by patch, so the prune keeps it. Removing it is the holder's call
(`PRUNE_UNLANDED=1`); this seat deletes nothing. Both reviewed shas still resolve
here (`git cat-file -t` -> commit).

## 6. Inputs for perf round 25

Read on `6230d11a1` unless stated.

1. **The 4.4 count is still under the floor**: the rulebook 4.4 command prints
   `perf 15 refactor 77 perf-share 16.3% under-20` (21:22Z).
2. **The owner's theme for p25**: the first-screen bundle (`ci_home_gzip_kb`, spec
   027 `contracts/perf-budgets.json`; spec 109 T003). The p25 plan starts from it.
3. **Row 01's served timing** (section 1): `spool lane --paused --topics <one view's
   ids>` against the same one-topic calls on the prd hub, read only, n=3 each side;
   a small measurement, no row.
4. **Row 01's review notes** (section 3): a store-read counting test per frame (N4)
   and `laneTopic`'s per-id workspace walk; for the holder as a small test row if
   wanted, not a perf row until measured.
5. **The placer tick** now has a median of 61 s (n=13); re-read it at a known load
   with both sides in one window before planning on it.
6. **The kept branch** `wip/c-148-c002-perf-round-24-p24-02` (section 5): the
   holder's.

## 7. Commands

```bash
W="2026-12-01T07:57:29+02:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(p24-'
git log origin/master --since="$W" -E --grep='\(p24-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f2,3
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
git diff <reviewed> <landed> -- $(git show --name-only --format= <landed>) | wc -l
gh run list --commit <full sha>
git merge-base --is-ancestor 0604525f72 d360a59770
cd csi-spl-orc && SHA=cf1d829fc3 ENV=dev ./run -a do_check_deploy_lag
cd csi-spl-orc && SHA=cf1d829fc3 ENV=prd ./run -a do_check_deploy_lag
cd csi-spl-orc && ROUND=p24 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
```
