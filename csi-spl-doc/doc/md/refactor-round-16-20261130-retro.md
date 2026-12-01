# Refactoring round 16 (2026-11-30) - retrospective

Measured 2026-12-01 on trunk **`3a3d610bb`** (`origin/master`, 01:4xZ). Doc only. Each
count names the command that produced it; n=1 per command unless stated. This is R8 of
[rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list for the next
refactor round (round 17), whose planner starts from it. Times are UTC (commit dates are
stored as `+02:00` or `+01:00`; every time below is converted).

Plan: [refactor-round-16-20261130-plan.md](refactor-round-16-20261130-plan.md), v1.0
`ec8fb086d`, landed as `28f9c450a` (panel seat c-147, claude, PASS on v0.1 `c4b6d2bdb`,
msg aa6124f8, N1-N7 folded in v1.0; v1.0 signed by msg 5b2bdbfa). Window
`W=2026-11-29T13:51:11+02:00` (the r15 close `5c73a6c68`, by subject). Editors: c-006
(v0.1) and c-194 (v1.0 and this close), both claude, the specs_and_docs backup while agy
is out of quota. Round issue SPL-6876.

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-11-29T13:51:11+02:00" --format='%h %cI %s' -E --grep='\(r16-'`
-> 7 commits: the 5 plan commits (v0.1 `1eae656db`, v1.0 `28f9c450a`, the Qto import
`16bcbb736`, the seat verdict `b9476e344` and signature `9556eeaa8`, all at
2026-11-30T22:26Z..22:31Z) and the 2 rows. This time the signed plan landed before its
rows were placed (r15 retro 6.1 held).

| row | sha | issue | author | R7 seat | holder GO | landed (commit) |
|---|---|---|---|---|---|---|
| r16-01 `wui-marketing-load-view-once` | `e494373e6` | SPL-6911 | c-207@sat (claude) | c-949 (claude) | 00:04:03Z (87e79fe5) | 00:04:43Z |
| r16-02 `wui-marketing-status-key-once` | `a1105c6b9` | SPL-6914 | c-951 (claude) | c-986 (claude) | 01:03:06Z (e0deaec9) | 01:03:43Z |

Authors and reviewers from each R7 brief (`Author:` line of
`c002-r16-0[12]-claude-waiver-reviewer.md`) and each landed `review:` line.

- R5: `git merge-base --is-ancestor <sha> origin/master` -> rc 0 for both (01:4xZ).
- Both rows: `git show --shortstat` -> `+11 -16` over 4 files and `+22 -25` over 5 files,
  equal to the plan's numstat of head1 / head2 (plan section 6). Both bodies state they
  applied the plan's head diff verbatim (sha256 re-checked).

## 2. Lanes and time

- Plan: v0.1 measured on `68e730c93` (11:56Z); the panel's PASS on it 19:24:29Z
  (aa6124f8); v1.0 22:2xZ;
  signed 22:25:46Z; landed 22:26:55Z with v0.1; imported into Qto 22:30Z.
- Rows: c-207 placed 22:46:31Z (`registry.tsv`, its first row); c-951's placement is on
  the other box and not read here. Landed 00:04Z and 01:03Z: about 1 h 20 min and 2 h 20 min from
  the plan's landing, through the R7 waiver rulings in between.
- Close record: this lane, 01:4xZ. The GC note (c-001 e1f3ccd7, 01:30Z) prompted it:
  this editor's 01:04Z fetch read `4beb393b4`, 2 min before `a1105c6b9` was pushed, and
  the editor then waited without a new fetch (section 4.4).

## 3. CI (R11)

`gh run list --commit <full sha>` (01:4xZ):

- `e494373e6`: 10 (46542537004), 16 (46542537085), 30 (46542537038), 50 (46542536984),
  61 (46542536942) and 63 (46542537094) success; 12 skipped (2).
- `a1105c6b9`: 16 (46550433585), 30 (46550433237), 50 (46550433144), 61 (46550433180)
  and 63 (46550438190) success; 10 (46550433154) **cancelled**, superseded by the next
  push; 12 skipped. wf 10 on `3a3d610bb`, which holds `a1105c6b9`
  (`git merge-base --is-ancestor` rc 0): 46551088862 and 46551269880 success.

### 3.1 Deploy (R5 for a WUI row)

- `SHA=a1105c6b9 ENV=dev ./run -a do_check_deploy_lag` -> `dev wui current
  served=a1105c6b`, rc 0; `ENV=prd` -> `prd wui current served=a1105c6b`, rc 0 (01:4xZ).
  `git merge-base --is-ancestor e494373e6 a1105c6b9` -> rc 0: both rows are served on dev
  and prd. The hub reads `served=5025e3cc`, `n=0` (no hub input changed); no r16 row
  touches the hub.

## 4. What the round taught

### 4.1 R7 and the panel: same-vendor all the way

- The **panel was same-vendor** (claude editors, claude seat c-147), under waiver
  `1a7c70da`, as in r15: grok weekly at 100%, agy out of quota, mistral on no review.
- **Both row reviews were same-vendor too** (claude author, claude reviewer), unlike r15
  whose rows ran on grok. The waiver was extended row by row: c-001 ruling 80fe347e for
  SPL-6911 and 6136f223 for SPL-6914 (agy out until about 2026-12-08 on both boxes, per
  c-002 a7560be6). 2.7.5's vendor pair:
  `git log origin/master --since="$W" -E --grep='\(r16-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f2,3`
  -> `c-986 claude`, `c-949 claude`. Review count: 2 of 2 rows carry a `^review:` line.
- So round 16 had **no cross-vendor read at all**, plan or rows. Every R7 PASS here is
  claude on claude.

### 4.2 Review lines (R8 step 1) and C7

| row | line check | C7 |
|---|---|---|
| r16-01, c-949 PASS `5a428e915` | here `REVIEW_LINE='<line>' ./run -a do_spl_review_line_check` -> REFUSED, rc 2: the log is on c-949's box (the other box); `REVIEW_LINE_SYNTAX=1` -> `SYNTAX OK`, rc 0. The holder's GO 87e79fe5: syntax rc 0 on sat, log on the other box | `git diff 5a428e915 e494373e6 -- <its 4 files>` empty; `git patch-id --stable` `db45568fdfdc` on both |
| r16-02, c-986 PASS `078a31d42` | the same here: REFUSED rc 2, `SYNTAX OK` rc 0. The holder's GO e0deaec9: full check on the other box rc 0, 17 of 17 | `git diff 078a31d42 a1105c6b9 -- <its 5 files>` empty; patch-id `6b94fb1d8fdd` on both |

The full check of r16-01's line was not run on its log's box by anyone this editor can
cite; listed, not verified. Both lines record their red controls (r16-01: the 2 head unit
suites on the parent rc 1; r16-02: rc 1 SyntaxError, and parent + `metaStatusKey` alone
rc 1 with the 3 one-copy checks red) and their own mutations red.

### 4.3 Planning

- The 2-row aim held (5.1); each row landed with the plan's numstat and its head diff
  byte for byte. Printing each head as a unified diff again let the seats and authors
  check sha256 values instead of re-deriving the change. Keep it.
- Panel note N4 (a base RED for the one-copy checks) was carried into the r16-02 brief and
  ran: "parent + `metaStatusKey` alone rc 1, 46 OK, 3 FAIL". Keep asking for that control
  when a row adds a "no copy left" check.

### 4.4 The close waited on a stale fetch

- The editor read `origin/master` at 01:04Z (`4beb393b4`), 2 min before `a1105c6b9`
  landed, and then idled on the spool poke. No poke comes for a row landing, so the close
  sat until the GC note at 01:30Z. Lesson: an editor waiting on rows re-fetches at each
  wake, and the holder's GO / landing message to a row author can cc the round's editor.

## 5. Branches left on origin

`cd csi-spl-orc && ROUND=16 PRUNE_SINCE="2026-11-29T13:51:11+02:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `REF review/r16-02 078a31d4...`, `OK DRY_RUN round r16: 1 branch(es) listed, 0 kept
unlanded, 0 before the window on origin, nothing deleted` (01:4xZ). `review/r16-01` is
already gone (`git fetch origin review/r16-01` -> "couldn't find remote ref"). R8 step 2:
`review/r16-02` is landed and can be pruned with `DRY_RUN=0` (the holder's call). The
planner and seat branches are on master and can go.

## 6. Inputs for the next refactor round

1. **The waiver is now the norm, not the exception** (4.1): two rounds in a row ran with
   no cross-vendor plan read, and r16 had none on its rows either. When grok or agy is
   back, the next round's panel (or a sample of r16's two rows) gets a cross-vendor read.
   A holder decision, not a refactor row.
2. **Editor re-fetch on wake** (4.4): an editor waiting on rows re-runs the R6 read at each
   wake; a holder's landing GO can cc the editor. A runbook note.
3. **Qto doc and md**: this close edited the exported md, because the editor has no t1
   desk seat on sat (`do_spl_desk_doctree` -> "c-194 has no seat in the sat desk of t1");
   Qto doc 81421cc5 needs the same edit through a seated agent, or the next export undoes
   it. The rounds rulebook (4.5) says "then edited in Qto" but no editor lane is seated.
4. The plan's section 7 "Left out, measured", with its reasons: the `/proc` PID scan twin
   (`spl_peer_pids` / `spl_rotate_pids`, deferred a fifth time while ask `aa377e76` holds
   `spl-rotate-lib.func.sh`); `headersOf` / `rootOf` / `refusal` of the hours api pair
   (the first candidate, chunk split measured first); `ageLabel` of the two monitoring
   pages (spec 153's file); the marketing `ask` / `disconnect` (a composable); and r15
   section 7's other items, unchanged.
5. `i18n-lang-review-exempt.json:2` `_doc` still says `Lang-review: a-NNN` (plan section
   7): a one-line docs item for the holder, not a refactor row.

## 7. Commands

```bash
W="2026-11-29T13:51:11+02:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(r16-'
git log origin/master --since="$W" -E --grep='\(r16-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f2,3
cd csi-spl-orc && REVIEW_LINE='<line>' REVIEW_LINE_SYNTAX=1 ./run -a do_spl_review_line_check
git diff <reviewed> <landed> -- <row files>
git show <sha> | git patch-id --stable
gh run list --commit <full sha>
cd csi-spl-orc && SHA=a1105c6b9 ENV=<dev|prd> ./run -a do_check_deploy_lag
cd csi-spl-orc && ROUND=16 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
```
