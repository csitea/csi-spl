# Perf round 25 (p25) - retrospective

Read 2026-12-18, 02:06Z to 02:13Z, on trunk **`f35c1bcb6`** (`origin/master`). Doc
only. Each count names the command that produced it; n=1 per command unless stated.
This is R8 of [rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list
for perf round 26. Times are UTC (commit dates are stored as `+01:00`; every time
below is converted).

Plan: [perf-round-25-plan.md](perf-round-25-plan.md), landed as `d4177705b` (its
first draft `7164c30cf`). Panel, as the row 02 resume brief records it: c-826,
claude under waiver 1a7c70da, FAIL with W1 to W3 on the draft `db38fc632a`, then
signed `e13cfd1f0d`; c-046, claude under the same waiver, PASS on `d4177705b`
(the holder's line check OK, 12-05 18:0xZ). Window
`W=2026-12-05T01:29:21+01:00` (`d4177705b`, the newest `docs(p25-plan`). Planner
of the plan: c-999 (claude), closed before the round's rows landed; this close is
written by c-336 (claude, the p26 planner seat, the specs_and_docs backup while agy
is out of quota), issue SPL-7254. Seat files: [perf-round-25/](perf-round-25/).

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-12-05T01:29:21+01:00" --format='%h %cI %s' -E --grep='\(p25-'`
-> 1 row commit (and the plan's own 2 `docs(p25-plan` commits):

| row | sha | issue | R7 seat | landed (commit) | gain |
|---|---|---|---|---|---|
| p25-01 `wui-tenant-nav-labels-off-core` | `b2b151433` | SPL-7401 | g-843 (grok) | 2026-12-07 00:37:42Z | 143 `tenant_settings.*` keys left the core catalogue; `index.html` 358906 -> 356265 B (-2641 B, -2.58 KB; the lane's box, node 22.23.5, n=2 per arm, byte-identical); ceiling 352.1 -> 349.5. **Gate 10 on its own sha read `ci_home_gzip_kb` 347.9** (run 47724773372, node 22.23.5), the lane's box after-value. Paint, cold `/` -> first lobby message, `d1440-4g`, n=10 per arm interleaved: +57 ms on a loaded box (inside the spread 1326..1386 ms), -107 ms on a quiet one; not slower |
| p25-02 `wui-operator-mock-module` | none | SPL-7413 (wip) | none | not landed | **superseded, measured no gain** (section 2) |

- R5: row 01 changes `csi-spl-wui` and the ceiling files; served on both
  environments: `SHA=b2b1514339 ENV=dev ./run -a do_check_deploy_lag` -> `dev wui
  current served=f35c1bcb sha=b2b15143 (the env serves this commit or a later one)`,
  `ENV=prd` -> `prd wui current served=f35c1bcb ...` (02:12:38Z).
- Pushes: one landing commit for row 01.

## 2. Row 02: where it stands, and why it is not a row any more

- **No landed commit.** `git log origin/master --oneline -E --grep='p25-'` -> the
  plan's two commits and `b2b151433` only (plus `655d48eaf`, SPL-7559, whose body
  names `p25-` and is no round row).
- **The first lane**, c-887, wrote the row on
  `wip/c-887-c002-p25-02-wui-operator-mock-module` (`ac4f27bf2`, committed
  2026-12-07 02:12:57Z, on `b2b151433`; 6 files, +194 -170) and stopped waiting for
  SPL-7385, which is `onhold` today (`ISSUE_REF=SPL-7385 ./run -a
  do_spl_issue_status` -> `onhold`).
- **The resume** (ask `f2b53f08`, from c-002 2026-12-14 17:12Z, per c-001
  ruling 4acfe7e1) was placed on c-202 on 12-16 21:10Z. c-202 rebased the wip
  onto `258afda92` as `b66f1b13a` (one conflict in `operator-console.mjs`), on a
  local branch only, never pushed; its first parent build was paused for the box
  load and never finished, so it measured **no bytes**, parent or change (its note
  to c-001, 12-17 04:10:57Z). c-202 was retired at 12-17 11:23:21Z
  (`registry.retired.tsv`). No review (none).
- **Nobody holds it now**: `./run -a do_spl_lane_map` (02:06:44Z) lists no lane on
  it, and `./run -a do_spl_spawn_queue` (02:06:56Z, 36 queued) has no p25 ask.
  `ISSUE_REF=SPL-7413 ./run -a do_spl_issue_status` -> `wip`.
- **SPL-7606 took its gain first.** `ae098278a` (committed 2026-12-15 22:51:13Z,
  lazy-load Batch 1, C4) moved the rail store's probe to `operator-probe-core.mjs`,
  so `/` no longer downloads `operator-console.mjs` at all, and `657625137` (C1a,
  same date) treats every `*-mock.mjs` as on demand in the i18n walk. The row's
  premise was "the mock leaves the first screen through `operator-console.mjs`";
  that module is no longer on the first screen. Read here on `f35c1bcb6` at
  02:07:50Z: `node --test tests/unit/first-screen-static.test.mjs` -> `ok 8 - keeps
  utils/operator-console.mjs off the first download`, `# pass 10 # fail 0` (node
  22.24.0; this worktree had no `node_modules`, so a sibling worktree's was linked
  for the run: a static source-graph test, no build). Moving code out of a module
  the first screen does not load takes nothing out of `ci_home_gzip_kb`: under the
  plan's 0.5 KB drop line (rulebook 4.1). No byte build was run here (the box's
  load was above 16, its heavy-command line); the graph test is the measurement.
- **For the holder** (not this seat's to do): end SPL-7413 as superseded by
  SPL-7606, and decide the two leftover heads: the remote
  `wip/c-887-c002-p25-02-wui-operator-mock-module` (section 5) and c-202's local
  branch `c-202-c002-p25-02-resume` in the shared checkout (`b66f1b13a`, 1 ahead,
  159 behind at 02:07Z).
- The round's issue SPL-7254 already reads `diss`, archived
  (`ISSUE_REF=SPL-7254 ./run -a do_spl_issue_status`, 02:06Z); this close records
  why.

## 3. CI (R11)

`gh api 'repos/csitea/csi-spl/actions/runs?head_sha=<full sha>'`:

- `b2b151433`: push 10 (47724773372) **success**, 30 (WUI build and deploy)
  success, 50 and 61 success; 16 (commit links, release notes) **failure**, which
  runs none of the row's tests. R11: **pass** on its own run.

## 4. Review lines (R8 step 1), C7, 2.7.5

| row | line check | C7 |
|---|---|---|
| p25-01, g-843 grok PASS `818f1885d` | on this box `REVIEW_LINE='<line>' ./run -a do_spl_review_line_check` -> `REFUSED the log is on box 'the box of g-843 (no registry row or no log of it here)'`, rc 2; then `REVIEW_LINE_SYNTAX=1` -> `SYNTAX OK the line's format and reviewer check`, rc 0 (after `git fetch origin 818f1885d...`: the sha was not on this box). The run check needs g-843's box: **not verified here** | `git diff --stat 818f1885d b2b151433 -- <its 8 files>` -> empty |

- 2.7.5: `git log origin/master --since="$W" -E --grep='\(p25-0[12]' --format=%B |
  grep -c '^review: '` -> 1, for 1 landed row. Vendor pair: grok on a row the plan
  gives to claude: cross-vendor.
- C4 `NOT RUN` entries in the line: the paint n=10 ("author measurement, not in the
  reviewer Do list") and the selector-cut e2e ("budget cap").
- The line's `read:` names node v22.22.3 for the reviewer's builds; the plan asked
  for 22.23.5. Bytes matched the author's to 0.1 KB.

## 5. Branches (R8 step 2)

`cd csi-spl-orc && ROUND=p25 PRUNE_SINCE="2026-12-05T01:29:21+01:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `KEEP wip/c-887-c002-p25-02-wui-operator-mock-module 1 unlanded` and `OK DRY_RUN
round p25: 0 branch(es) listed, 1 kept unlanded, 0 before the window on origin,
nothing deleted` (02:12Z). `review/p25-01` is gone; the panel seat's
`review/c002-perf-round-25-claude-seat` (`14c19602f`) is still on origin and the
prune does not match it. Removing either is the holder's call; this seat deletes
nothing.

## 6. What the round taught

- **A parked row can be overtaken.** Row 02 waited 11 days on another lane
  (SPL-7385), and in that time a different lane (SPL-7606, the lazy-load study's
  Batch 1) cut the same module off the first screen. Before a row is resumed, re-run
  the measurement that justified it on today's trunk; here one unit test shows it.
- **The lazy-load study replaced the per-module hunt.** Batch 1 took 23.0 KB off
  the home set (spec 027 `lazy-load-batch1-2026-12-09.md` section 5) against this
  round's 2.6 KB; gate 10 now reads `ci_home_gzip_kb` 325.1 (section 7).
- **The served number came from gate 10 directly** (347.9 on the row's sha), so this
  round, unlike p24, has the per-row served bytes.

## 7. Inputs for perf round 26

Read on `f35c1bcb6` unless stated.

1. **The 4.4 count is still under the floor**: the rulebook 4.4 command prints
   `perf 2 refactor 23 perf-share 8.0% under-20` (02:11:46Z).
2. **The bytes now**: gate 10 reads `ci_home_gzip_kb` **325.1** against the 348.5
   ceiling and `ci_initial_gzip_kb` **153.9** against 154.3, n=3 (runs 50178569280,
   50182799983, 50185442575 on `04e9065e2`, `a16de7120`, `ffaa9a7ac`; no
   `csi-spl-wui` diff from them to `f35c1bcb6`).
3. **The lazy-load study's rest** (spec 027 `lazy-load-batch1-2026-12-09.md`
   section 4): C1b, the already-lazy components whose words are still in core,
   about 3.4 KB by the study's difference; the `issues-bulk.ts` import, never
   measured.
4. **The gate's long pole**: `do_report_pre_push_part_times` on this box's verdict
   log, `orc-features` fast p50 658 s (n=44).
5. **Row 02's leftovers** (section 2): SPL-7413 and two heads, the holder's.

## 8. Commands

```bash
W="2026-12-05T01:29:21+01:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(p25-'
git log origin/master --since="$W" -E --grep='\(p25-0[12]' --format=%B | grep -c '^review: '
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
cd csi-spl-orc && REVIEW_LINE='<line>' REVIEW_LINE_SYNTAX=1 ./run -a do_spl_review_line_check
git diff --stat 818f1885d b2b151433 -- $(git show --name-only --format= b2b151433)
gh api 'repos/csitea/csi-spl/actions/runs?head_sha=b2b151433943c318ba182c2fc11c9adb58000c1a'
cd csi-spl-orc && SHA=b2b1514339 ENV=dev ./run -a do_check_deploy_lag
cd csi-spl-orc && SHA=b2b1514339 ENV=prd ./run -a do_check_deploy_lag
cd csi-spl-orc && ROUND=p25 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
cd csi-spl-orc && ISSUE_REF=SPL-7413 ./run -a do_spl_issue_status
cd csi-spl-wui && node --test tests/unit/first-screen-static.test.mjs
```
