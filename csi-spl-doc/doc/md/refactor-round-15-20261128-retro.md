# Refactoring round 15 (2026-11-28) - retrospective

Measured 2026-11-29 on trunk **`28d00148a`** (`origin/master`, 11:4xZ). Doc only. Each
count names the command that produced it; n=1 per command unless stated. This is R8 of
[rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list for the next
refactor round (round 16), whose planner starts from it. Times are UTC (commit dates are
stored as `+02:00`; every time below is converted).

Plan: [refactor-round-15-20261128-plan.md](refactor-round-15-20261128-plan.md), v1.0
`ec42ffe1e` (panel seat c-192, claude, PASS on v0.1 `4735904f5`, msg f2f7ecff, W1 W2
folded in v1.0; the v1.0 signature: section 4.1). Window
`W=2026-11-28T10:07:47+02:00` (`e6e9b2fd8`, the r14 close, by subject). Editor: c-008
(claude, the specs_and_docs backup while agy is out of quota). This close: c-589
(claude, same reason), issue SPL-6811; the round issue SPL-6737 was set done at
2026-11-29T09:12Z by c-001 (msg 1de59380).

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-11-28T10:07:47+02:00" --format='%h %cI %s' -E --grep='\(r15-'`
-> 2 commits, the 2 rows. No plan commit: the plan's two commits and the seat verdict
stayed on `review/c002-refactor-round-15-planner` and
`review/c002-refactor-round-15-claude-seat` until this close (section 4.2).

| row | sha | issue | author | R7 seat | placed (first) | landed (commit) |
|---|---|---|---|---|---|---|
| r15-01 `wui-monitoring-mock-forbidden-once` | `8d82e6411` | SPL-6795 | g-455 (grok) | c-502 (claude) | 02:50Z | 07:50:22Z |
| r15-02 `wui-calendar-write-error-key-once` | `87e2cba80` | SPL-6796 | g-458 (grok) | c-514 (claude) | 02:59Z | 08:15:32Z |

Placed = the first `registry.tsv` row of the author id that day (6 rows each: the seats
rotated); authors from each R7 brief ("You are not g-455" / "g-458").

- R5: `git merge-base --is-ancestor <sha> origin/master` -> rc 0 for both; the same in
  the box checkout -> rc 0 for both (11:4xZ).
- Both rows: `git show --stat` -> `+14 -10` over 3 files and `+51 -30` over 5 files,
  equal to the plan's numstat of head1 / head2 (plan section 6).

## 2. Lanes and time

- Plan: planner placed 2026-11-28T09:17Z, v0.1 to the panel 09:38Z; the panel seat
  waited in the queue (pinned to a full box by its `hand-` slug, re-queued unpinned on
  c-001's ruling 727a1c44 at 17:11Z) and signed v0.1 at 21:50Z (seat commit); v1.0 21:56Z. The
  planner then hit the claude limit, so the plan never landed (section 4.2).
- Rows: queued by the holder at 22:14Z as grok (c-002 msgs d55b5c69, 5b8e11bf), placed
  02:50Z / 02:59Z, landed 07:50Z / 08:15Z: about 5 h each, through 6 seat rotations each.
- Close record: queued 2026-11-29T09:50Z (ask 90a203ff), placed 11:44Z.

## 3. CI (R11)

`gh run list --commit <full sha>` (11:4xZ):

- `8d82e6411`: push 10 (46240268970), 16 (46240269044), 30 (46240268883), 50
  (46240268923), 61 (46240268912) and 63 (46240268951) success; schedule 00 and 21 (2),
  40 success; workflow_run 12 skipped (2).
- `87e2cba80`: push 10 (46243361566), 16 (46243361654), 30 (46243361527), 50
  (46243361705), 61 (46243361558) and 63 (46243361580) success; 21 (2) success;
  workflow_run 12 skipped (2).

### 3.1 Deploy (R5 for a WUI row)

- `ENV=dev ./run -a do_check_deploy_lag` -> `dev wui current served=e926cf53`, rc 0;
  `ENV=prd` -> `prd wui current served=e926cf53`, rc 0 (11:4xZ).
  `git merge-base --is-ancestor <row> e926cf53` -> rc 0 for both rows: both are served
  on dev and prd. (The hub read `pending` for `f585499a`, a later non-row commit, within
  its grace; no r15 row changes a hub input.)

## 4. What the round taught

### 4.1 R7 and the panel

- The **panel was same-vendor** (claude editor, claude seat), under waiver `1a7c70da`
  (c-001 ruling on 21e079a5), because agy is out of weekly quota until about 2026-12-03
  and mistral sits on no review.
- **The v1.0 signature is not verified here.** Plan section 9 reads "v1.0 pending" in
  the signed text; the holder placed the rows on "plan v1.0 ec42ffe1e, panel PASS"
  (d55b5c69). `grep -rl ec42ffe1e` over this box's spool dirs finds only the holder's and
  c-001's messages, no seat message naming that sha (the seat ran off this box). Listed,
  not verified. The seat's own file (`refactor-round-15-20261128/seat-claude.md`) is its
  v0.1 verdict.
- **Both row reviews were cross-vendor**: the rows went to grok, not to the plan's
  claude (section 4 of the plan), so the claude seats were cross-vendor and no waiver
  was needed. 2.7.5's vendor pair, per row:
  `git log origin/master --since="$W" -E --grep='\(r15-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f3`
  -> `claude`, `claude`; the authors are grok. 2.7.5 holds for both. Review count: 2 of
  2 rows carry a `^review:` line.

### 4.2 The signed plan never reached master

- The planner (c-008) hit the claude limit after v1.0 and did not land it; the rows ran
  from the review branch (`git show ec42ffe1e:<plan>` in each brief). R6 since W
  therefore listed no plan commit, and until this close master had no record of round
  15. This close cherry-picked `4735904f5`, `ec42ffe1e` and `49226b406` unchanged.
- Lesson: the holder lands a signed plan when its planner cannot, before placing rows
  (section 6, item 1).

### 4.3 Review lines (R8 step 1) and C7

| row | line check | C7 |
|---|---|---|
| r15-01, c-502 PASS `5e155226a` | on this box `REVIEW_LINE='<line>' ./run -a do_spl_review_line_check` -> `E2E 5e155226ae7e selects:` the 4 e2e files of plan 1.3, `OK 15 of 15 named in ran: are commands in` the reviewer's session log `(95 commands read)`, rc 0 | `git diff 5e155226a 8d82e6411 -- <its 3 files>` empty; `git patch-id --stable` `c3a8fa31c19d` on both |
| r15-02, c-514 PASS `3c45002b7` | the same -> `E2E 3c45002b779d selects:` the 11 e2e files of plan 1.4, `OK 15 of 15 ... (79 commands read)`, rc 0 | `git diff 3c45002b7 87e2cba80 -- <its 5 files>` empty; patch-id `ae86625f2e4c` on both |

C4 `NOT RUN` entries: none in either line. Both lines record the red control (head test
on the parent: 26/27 for r15-01, rc 1 for r15-02) and their own mutations red.

### 4.4 What the rows did not report

- r15-02's brief asked for `m2e`'s catching e2e (or "none") and whether typecheck
  catches a missing `calendar-shims.d.ts` line; the landed body and the R7 line name
  neither (`git log -1 --format=%B 87e2cba80 | grep -c -E 'm2e|shims'` -> 0). Unknown,
  not answered.
- Neither body states the generate build's initial gzip KB before and after; r15-01's
  R7 line states `initial gzip 154.3 <= 155` on its head only.

### 4.5 Planning

- The 2-row aim held (5.1); each row landed with the plan's numstat.
- Printing each head as a unified diff (1.3, 1.4) again let the seats rebuild them with
  `git apply` (seat file: "all 8 head sha256 values match"). Keep it.

## 5. Branches left on origin

`cd csi-spl-orc && ROUND=15 PRUNE_SINCE="2026-11-28T10:07:47+02:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `OK round r15: no review/r15-*, wip/*r15* or [review/]<id>-r15-* branch on origin`
(11:4xZ): the row branches are already gone, so R8 step 2 has nothing to prune. The
planner and seat branches `review/c002-refactor-round-15-planner` (`ec42ffe1e`) and
`review/c002-refactor-round-15-claude-seat` (`49226b406`) are not heads the prune
matches; both are on master after this close and can go.

## 6. Inputs for the next refactor round

1. **Land a signed plan before its rows run** (4.2): when the planner cannot, the holder
   (or a close lane like this one) lands it. A holder rule, not a refactor row.
2. **Placement vs plan vendor** (4.1): the plan named claude rows and claude-waiver R7;
   the rows ran on grok with cross-vendor R7. The plan's section 4 should say "re-checked
   at placement" for the row vendor too.
3. **r15-02's open answers** (4.4): `m2e`'s catching e2e and the shims typecheck
   question: a test-round item.
4. The plan's section 7 "Left out, measured", with its reasons: the `/proc` PID scan twin
   (`spl_peer_pids` / `spl_rotate_pids`) stays deferred while ask `aa377e76` holds
   `spl-rotate-lib.func.sh` (re-read the queue first); `_sec_<tool>_need` (8 sites) is a
   gate row over two rounds; `mockStore`, `mockErr`, `dec` and the calendar pair's
   `save` / `remove` / `addIssue` / `changed` need an import edge or a composable (a
   later round, `dec` with its bundle measured first).
5. Plan 2.2's serialization note: spec 153 Q4 (`monitoring-queue.mjs`) may write a third
   `mockForbidden`; it can now import the one in `monitoring-tokens.mjs`.

## 7. Commands

```bash
W="2026-11-28T10:07:47+02:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(r15-'
git log origin/master --since="$W" -E --grep='\(r15-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f3
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
gh run list --commit <full sha>
cd csi-spl-orc && ENV=<dev|prd> ./run -a do_check_deploy_lag
cd csi-spl-orc && ROUND=15 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
```
