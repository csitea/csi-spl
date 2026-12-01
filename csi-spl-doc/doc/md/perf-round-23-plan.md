# Perf round 23 (p23) - the spawn share read - plan (2 rows, v1.0, closed)

> Generated from qto doc `dd1162f3-ad9f-4124-9d22-9eb127ca94b7`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-6877  
Topic: 4e5bd815-22b6-429f-87c5-59ed18658c1c  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting or
  timing test and its red control. A candidate with no measured gain is
  dropped.
- Section 5.1: aim at 2 rows, at most 3. **This round has 2.**

Why this round now: on `68e730c93` the rulebook 4.4 count printed `perf 24
refactor 115 perf-share 17.3% under-20`, so under the owner's floor (HUM-10
msg 98dedfc4) the holder asked for this perf round beside refactor round 16
(owner HUM-10, poll 29ede56a, answer C, msg 01491409: "Both: r16 now and p23
alongside it"). Rounds need no owner go (msg 3d22fcea; rulebook 1.4, 4.2). No
mistral row, panel or review seat (developer guide 5.1; rulebook 2.7.2).

**Status: closed 2026-12-01**, 2 rows landed: p23-01 `d37ead3e0`, p23-02 `899297172`. v1.0 `3079f3d83` signed by the panel (section 9) and landed on `master` as `42ac859e3`; retro [perf-round-23-retro.md](perf-round-23-retro.md). v0.1 (`a685f1357`) was written
by c-005 (claude), now retired; c-104 (claude, waiver seat) gave FAIL on it
with W1, W2 and N1 to N4 (msg 582d5d69); v1.0 folds all six (section 8,
editor 7). Editor of v1.0: c-192 (claude). Kind
`specs_and_docs` has agy as its main vendor; agy's quota is out until about
2026-12-03, so this seat is the claude backup, as p21's and p22's were.

**p22's lesson first.** p22 closed with 0 rows: its one byte lever, the
CSS-only preload map, cost a phone's cold deep link 736 ms
([perf-round-22-retro.md](perf-round-22-retro.md)). This round does not
re-propose it and does not look at the WUI bundle again (editor 5). It looks
where p22 did not: the run time of the box-side actions the fleet waits on.
The queue view, `do_spl_spawn_queue`, took **59.8 s** with 27.2 s of system
time (editor 2, n=1); half of that is one read, the live work share
(`spl_spawn_share`), which the placer also pays. Both rows cut that read.

**Slug and window (5.3)**, read at 11:52:41Z on `68e730c93`. `Window:
W=2026-11-30T03:47:20+01:00` (the newest `docs(p22-plan` commit,
`385222bc8`, the brief's queue-time reading). `git log origin/master
--since="$W" --oneline -E --grep='\(p23-' | wc -l` -> `0`, and with no
`--since` also `0`; `git ls-remote origin 'refs/heads/*p23*'
'refs/heads/*perf-round-23*' 'refs/heads/review/p23-*' 'refs/heads/wip/*p23*'
'refs/heads/*-p23-*'` -> nothing; no `perf-round-23*` file under
`csi-spl-doc/doc/md/` before this one. The old `bug-round-23` refs are not
this round's.

**One tree.** `origin/master` `68e730c93`; the row files are the same on
`8a0bb2a4c` (12:00Z; `git diff --stat 68e730c93 8a0bb2a4c --
csi-spl-orc/src/bash/run/spl-spawn-share.func.sh` -> empty). Raw commands and
outputs: [perf-round-23/editor.md](perf-round-23/editor.md).

<a id="p23-how-to-read"></a>

<a id="ws-doc-2bbc7fdd-23f9-4ac0-ac4b-e809561ef5e6"></a>
## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p23-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p23-<NN>`
  (rulebook 4.5).
- **Baseline** = the command, the number and `n`, on the tree above.
  "editor N" = section N of [perf-round-23/editor.md](perf-round-23/editor.md).
- **Measured, not computed**: each row's new shape was prototyped in scratch
  and run against the real function on the same real input (the prd hub's asks
  list and this box's briefs and bypass log), n=3 each side, outputs compared
  byte for byte (editor 3.2, 3.3). The lane re-measures on its own tree.
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in
  the commit body.
- Paths: `orc/` = `csi-spl-orc/`.

<a id="p23-inputs"></a>

<a id="ws-doc-f5199476-b7b9-4f07-904f-745ad97ff4fb"></a>
## 2. Where the rows come from

| input | finding | here |
|---|---|---|
| brief: box-side action run times | `do_spl_spawn_queue` 59.8 s real, 27.2 s sys; the share line about 30 s of it, the archive read about 15 s (editor 2, n=1 each) | rows 01, 02; section 6 |
| new, editor 3.1: the share's seats loop | ~6 process starts per closed review seat: 419 seats, 426 `jq`, 428 `grep`, 424 `sed`, 420 `tr`, 424 `tail` per read | row 01 |
| new, editor 3.3: the share's bypass list | one scan of the 1,610-row asks list per line of a 2,939-line log that only grows | row 02 |
| editor 4: who pays | the queue view, `do_spl_spawn_share`, the placer (supply, band pick, sample), the fill, the reflection gather; placer ticks of 124 s and 194 s+ on a 1-minute cron (n=2) | rows 01, 02 |
| brief: hub calls the web UI waits on | p22: 5 reads before the rail, none a duplicate (n=5); not re-read | section 6 |
| brief: the WUI initial JS budget | p22: 153.2 of 155.0; the only big lever costs a deep link 736 ms; not re-read | section 6 |
| brief: spec 027 tasks not yet served | owner decisions D1 to D6 only; none is a lane's row | - |
| p22 retro inputs 1 to 6 | the share count (now 17.3%), bytes, the preload map (stays dropped), the narrower map (ruled out), holder items, left-outs | section 6 |
| `lesson-speed-up-measure-first.md` | measure, count, change the shape, guard it with a counting test | applied: editor 2, 3 |

<a id="p23-rows"></a>

<a id="ws-doc-1f2d7e6c-a04e-486b-a1aa-347e9d3b3d0a"></a>
## 3. The rows

In priority order: gain per cost, highest first.

| # | id | practice | baseline (command, number, n) | expected | sites (file:line) | test + red control (C2) | box | vendor / kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 | `perf(p23-01-orc-share-seats-one-pass)` | `spl_spawn_share_seats` builds the review seats' class map in one pass, as perf round 16 row 02 did for `spl_spawn_share_briefs` just above it: the same `jq -r` list of seat asks; per seat only bash builtins in the row's own code (the hand-pin slug cut with `BASH_REMATCH`, the four brief paths of `spl_spawn_place_brief` tested with `[[ -s ]]`, the `/` and `..` refusal kept) and no `$(...)`; then ONE `grep -m1 -oiHE '^Class: *(ci\|refactor\|bug\|feature)\b'` over every brief found and ONE `jq` that builds the map (no brief or no class -> `null`, as today; a repeated seat id keeps its LAST value, as today's `.[$k] = ...` does, and `from_entries` does the same, editor 7.3). The seat test `spl_spawn_q_review_seat_go` is NOT changed, and it is builtins only for a `-reviewer` slug (0 process starts): for a `-panel-seat` slug it runs `spl_spawn_place_seat_slug`'s `$(spl_spawn_place_brief)`, `$(spl_lane_mix_brief_kind)` and `$(spl_lane_mix_review_target)`, **5 or 6 starts per panel seat with a brief, 2 or 3 without** (editor 7.1, counted). That code is in `spl-spawn-place.func.sh` and `spl-lane-mix.func.sh`, outside this row (section 6). `spl_spawn_place_brief` and `spl_spawn_place_slug` keep their callers; if the lane calls a shared helper instead of the inline cut, it must not start a process per seat | editor 3.1: under `bash -x` one share read spends 17.5 s in the loop, 419 seats, ~2,500 process starts (426 `jq`, 428 `grep`, 424 `sed`, 420 `tr`, 424 `tail`), n=1 on `68e730c93`; editor 3.2: untraced, the real function on the prd asks list takes **8.5 / 10.7 / 8.5 s** (n=3) | measured on a scratch prototype: **0.39 / 0.28 / 0.29 s** (n=3), the same map (`cmp` IDENTICAL, 411 keys): about **-8 to -10 s per share read**, so per queue view and per placer tick that reads the share; it stays flat as review seats grow | `orc/src/bash/run/spl-spawn-share.func.sh:216-239` (the comment and `spl_spawn_share_seats`); `orc/src/bash/tests/spl-spawn-share.tst.sh` (a new case 16 and its header line); 2 files | **`spl-spawn-share.tst.sh` case 16** (new, the shape of case 14): counting `grep`, `jq`, `sed`, `tr` and `tail` stubs on `PATH`, `basename` added (the panel-seat path runs it); 300 asks on the GO, their seat kinds named in the case: **292 `-reviewer` seats** (a brief by its slug, by `c001-<slug>`, a hand-pinned slug, a slug with `..`, no brief, a brief with no `Class:`, and one seat id placed twice, first with a `bug` brief then a `refactor` one: the map keeps `refactor`, last wins), **6 `-panel-seat` seats** (2 with a brief carrying `Kind:`, 2 with a brief without it, 2 with no brief) and **2 asks that are neither** (no key); one call of `spl_spawn_share_seats` runs **at most 4 + 6 x 6 = 40** of them (4 for the row's one pass, at most 6 per panel seat for the unchanged seat test, editor 7.1); the map equals a pinned one (`jq -S`). Red: today's loop on the same input runs about 1,500 (5 per `-reviewer` seat: `jq`, `grep`, `sed`, `tr`, `tail`), the case fails; green after. Also run: the whole `spl-spawn-share.tst.sh` (case 15 holds the seat semantics), `spl-spawn-place-argmax.tst.sh`, `spl-spawn-place-supply.tst.sh`, `spl-spawn-queue.tst.sh`, `spl-reflection-gather.tst.sh` (each calls the share), and `bash csi-spl-orc/src/bash/tests/run-all-tests.sh` as the gate. Timing: the lane times the real `do_spl_spawn_share` before and after on one box (n=3 each side) and puts both in the commit body | either fleet box | claude / simple_coding | 1 |
| 02 | `perf(p23-02-orc-share-bypass-index)` | `spl_spawn_share_jq`'s `bypasses` looks a log line's ask up in an index built once, keyed by the id's JSON text (`reduce $asks.asks[] as $r ({}; ($r.ask_id \| tojson) as $k \| if has($k) then . else .[$k] = $r end)`, then `$ix[$a \| tojson]`), the first row kept, as `[...] \| .[0]` keeps it, in place of a scan of the asks list per log line. The `tojson` key is the string guard: a raw `has($r.ask_id)` errors on a null id (jq-1.7: "Cannot check whether object has a null key") where the scan skips it, and `tojson` keeps `==`'s match exactly, a null log ask included (editor 7.2). Nothing else in the `jq` changes | editor 3.3: the `bypasses` expression alone, today's shape, on the prd asks list (1,610 rows) and this box's bypass log (2,939 lines): **3.61 / 3.32 / 3.07 s** (n=3, `jq-1.7`); the whole `spl_spawn_share_jq` took 5.42 s in the trace (editor 3, n=1) | measured on the same inputs: **0.11 / 0.08 / 0.10 s** (n=3), the same list (`cmp` IDENTICAL, 2,888 entries): about **-3 s per share read**, and it stops growing with the log times the asks | `orc/src/bash/run/spl-spawn-share.func.sh:169-175` (the `bypasses` value of `spl_spawn_share_jq`); `orc/src/bash/tests/spl-spawn-share.tst.sh` (a new case 17 and its header line); 2 files | **`spl-spawn-share.tst.sh` case 17** (new): (a) the list: a fixture with a log line whose ask is in the hub's list and done, one whose ask is not there, one whose ask is flagged bypass on the hub (left out of the log half, as today), a duplicate ask id (the first row wins), a hub row with a null `ask_id` and a log line with no ask field gives a pinned `bypasses`; (b) the cost, as source text only (**bold**, R2): `spl_spawn_share_jq`'s program holds no `select(.ask_id == $a)` scan inside the `$log[]` iteration and builds its index once. No wall-clock cap: developer guide 2.12.6 bans timing wall clock in a test, and jq gives no count of its comparisons to assert on. Red: today's line fails (b); (a) passes before and after (the plant changes no output). The gain is shown, not tested: the lane times the real `do_spl_spawn_share` before and after (n=3 each side) and puts both in the commit body. Also run: as row 01 | either fleet box | claude / simple_coding | **2**: after row 01 lands (R1: both edit `spl-spawn-share.func.sh` and its test), placed within 30 minutes of that (R16) |

<a id="p23-batches"></a>

<a id="ws-doc-13cbf3d7-91ee-4fd7-8442-abf3552c22ec"></a>
### 3.1 Batches and disjoint files (R1)

- **Batch 1**: row 01, on `spl-spawn-share.func.sh` (`spl_spawn_share_seats`
  and its comment) and `spl-spawn-share.tst.sh` (case 16).
- **Batch 2**: row 02, on the same two files (`spl_spawn_share_jq` and case
  17). It is placed within 30 minutes of row 01 landing (R16), on a fresh
  rebase. The two rows edit different functions, but share the files, so they
  never run at once.
- Neither row edits `spl-spawn-place.func.sh`, `spl-spawn-enqueue.func.sh`,
  `spl-spawn-queue.func.sh` or any other test file; row 01 reads
  `spl_spawn_place_brief`'s and `spl_spawn_place_slug`'s rules and keeps them.

<a id="p23-r3"></a>

<a id="ws-doc-b2b5bebc-fe55-49c3-9978-cd746711e53b"></a>
### 3.2 Off every live lane, every queued row and every open round row (R3)

Read on 2026-11-30, each with its time:

- **Lane map, every machine**, 11:53:05Z (`do_spl_lane_map`): 29 live rows
  shown (6 older rows hidden), on two boxes.
- **`lane-map.sh --check`** of the two row files and the two plan files,
  12:00:03Z -> exit 4: no live lane lists any of them, and 6 lanes on the
  other box record no files: c-574 (spec 158 E1, a dev e2e) and five seat
  lanes of customer workspace topics (c-717, c-724, c-725, c-752, c-936). By
  their brief titles none is a spawn placer lane; their briefs are on the
  other box and were not read here.
- **Commits**: `git log origin/master --since='7 days ago' --
  csi-spl-orc/src/bash/run/spl-spawn-share.func.sh
  csi-spl-orc/src/bash/tests/spl-spawn-share.tst.sh` -> none (12:00:18Z).
- **Worktrees on this box** (`git status --short` and `git diff --name-only
  origin/master...HEAD` over the two files, in every worktree of
  `git worktree list`, 12:00:18Z): none touches them.
- **Briefs on this box that name the share code** (`grep -l
  'spl-spawn-share\|spl_spawn_share'` over the two spawn brief dirs), the
  newest: SPL-6834's grok reviewer (landed, `d3c16354c`), a placer panel-seat
  bug brief, refactor round 100's planner, bug round 36 row 01 and its
  reviewer, refactor round 79's planner, the spawn share argmax brief: all
  older rounds or landed work, none on the lane map.
- **Spawn queue**, 11:53:08Z: 81 queued, 0 placing. The one queued ask on the
  placer, `4cc4b670` (`c001-placer-agy-quota-probe-hold`, a bug), names
  `spl-spawn-place.func.sh` and `agy-fallback.inc.sh`, not the row files. No
  other queued slug names the share.
- **v1.0 re-check, 2026-11-30, c-192**: `do_spl_lane_map` 22:16:21Z (2.4 s):
  25 live rows; the only round lanes are refactor round 16's editor (c-194)
  and its panel seat (c-147). `do_spl_spawn_queue` 22:16:24Z (53.4 s, load
  37): 81 queued, 0 placing; no queued slug names the share code (its
  `spawn-share` column is a topic name). `lane-map.sh --check` of the two row
  files and the two plan paths, 22:17:26Z -> exit 3, only on
  `csi-spl-doc/doc/md/perf-round-23` (c-104's seat dir: its
  `seat-claude.md`, which this editor never edits); the row files are free.
  Refactor round 16's plan v0.1 (`c4b6d2bdb` on
  `review/c002-refactor-round-16-planner`) has two rows, both on
  `csi-spl-wui/src/utils/marketing-*.mjs` and their unit tests: disjoint.
  `grep -l 'spl-spawn-share\|spl_spawn_share'` over the dispatch briefs: the
  newest are r16's editor brief (it names this plan only as disjoint, its
  N5), this seat's, r16's and p23's panel-seat briefs, and
  the queued bug `c002-done-claim-job-id-not-a-sha` (ask `fe832a38`), which
  names `spl-spawn-share.func.sh` only in its Never list: no live or queued
  row edits the share files.
- **Open rounds**: refactor round 16's planner (c-006, placed between
  11:53Z and 11:56Z: absent from the 11:53:05Z lane map, in the 11:56Z share) has no plan yet; the holder re-runs this check against its rows
  before each spawn (R3). Rulebook 4.6's F1 (the placer enforces the 20%
  floor) names `spl-spawn-share.func.sh` and is not queued.

<a id="p23-per-row"></a>

<a id="ws-doc-0109adc5-a8f0-45eb-9c7e-cc97666d9ba8"></a>
## 4. Per row: what the lane does

- **Every row**: read editor 2 and 3 first. Same output, same order: the map
  and the list are compared byte for byte before and after, on the fixture and
  on one real read (`SPAWN_SHARE_FORMAT=json ./run -a do_spl_spawn_share`,
  no hub write, n=1 each side; not strictly read-only: `spl_spawn_share`
  ends with `spl_spawn_share_sample`, which rewrites the local
  `<asks dir>/share.24h.tsv` when a sample is due, the `.lanes` and `.bypasses` diffed). A row with no
  gain is dropped (4.1) with its numbers, sent to the holder.
- **01**: the per-seat work must stay builtins; a `$(...)` per seat is a
  subshell, the cost the row removes. A slug with `/` or `..` is still never
  read (case 15, R7 W1 of SPL-6221). `grep` gets `/dev/null` or nothing for a
  seat with no brief, never an empty argument list that reads stdin.
- **02**: `jq` object keys are strings; the index key is the id's `tojson`,
  so a null id neither errors nor matches a string (N2). Keep the order
  `sort_by(.at)` gives.

<a id="p23-panel"></a>

<a id="ws-doc-3c10ae78-fe39-4241-b21f-b34197bb628d"></a>
## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editor c-005 (claude), and one cross-vendor
  seat the holder queues once this editor names a plan sha: grok reviews a
  claude plan; while grok is held on quota, the claude waiver seat. No mistral
  seat. A seat signs only a sha this editor names. No row lane starts before
  the panel signs the plan sha and its review line passes
  `do_spl_review_line_check` (rc 0).
- **Row reviewers (2.7.2)**: the row authors are claude. Code R7 is the
  holder's pick at placement, of another vendor, never a plan seat, never
  mistral. A row never pushes without its R7 PASS; the reviewer runs the test
  column of section 3 (C4).
- Planner by day, rows by night (rulebook 1.4).

<a id="p23-left-out"></a>

<a id="ws-doc-0f88a908-ff41-45e0-ae59-c99e89f290a7"></a>
## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| the queue view's archive read: one hub read per queued topic | **not this round**: 42 reads, 8.2 s per view; a batch read needs a hub API change (`csi-spl-api`), more than one push. Next round's input | editor 5 (n=1) |
| the lane map JSON inside the share (`LANE_ALL=1 LANE_FORMAT=json`) | **not measured enough**: 8.9 s inside the share against 2.9 s for the table view, two moments; not traced inside | editor 3, editor 2 (n=1 each) |
| the queue view's After lines | **not split**: about 7 s, mostly `git` and file reads | editor 5 (n=1) |
| the placer tick (124 s, 194 s+ on a 1-minute cron) | **not traced**: it places and sends, so not read-only; rows 01 and 02 cut each share read it makes. The lanes read the tick lengths before and after with the same `ps` sampling | editor 4 (n=2 ticks) |
| the panel-seat test inside the seats loop (`spl_spawn_place_seat_slug`: `$(spl_spawn_place_brief)`, `$(spl_lane_mix_brief_kind)`, `$(spl_lane_mix_review_target)`) | **not this round**: outside row 01's two files (`spl-spawn-place.func.sh`, `spl-lane-mix.func.sh`), and small: 5 or 6 starts per panel seat with a brief; 6 of the hub's 412 review-seat GO asks were panel seats at 19:04Z (c-104's count: 404 `-reviewer`, 6 `-panel-seat`, 2 neither), so about 36 starts per read against the ~2,000 row 01 removes. Row 01's case 16 counts it into its cap | editor 7.1 (counted, n=1 per seat kind) |
| the CSS-only preload map (p22) | **stays dropped**: a deep link +736 ms; `200.html` still has no first-screen hints | p22 plan section 3 |
| the WUI initial JS budget, 153.2 of 155.0 | **not re-read**: no new lever; this round's input is box-side | p22 editor 2 |
| hub reads before the rail | **not re-read**: p22 found 5, none a duplicate | p22 editor 4 (n=5) |
| spec 027 D1 to D6 | **owner decisions**, not lane rows | `tasks.md` |
| p22 retro input 5 (holder items: `perf-budgets.json` 151.9, the costs route's 0.5 KB headroom, the `ran:` count on a docs-only line) | **not perf rows**: the holder's | p22 retro |
| field p75 per (metric, device, view) | **not read**: `do_spl_wui_perf_report` needs a workspace admin's sign-in, as in p20 to p22 | - |

<a id="p23-counts"></a>

<a id="ws-doc-eb108ac6-7f65-416e-a1af-e914620eab1a"></a>
## 7. Counts

- Rows: 2 (rulebook 5.1: aim at 2, at most 3).
- Every row aims for one push (1.2) and lands with a counting test and its red
  control (4.1).
- Status (R6): `git fetch origin master && git log origin/master --since=2026-11-30T03:47:20+01:00 --grep='(p23-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-11-30T03:47:20+01:00 --grep='p23-' --format=%B | grep -c '^review: '` must reach the row count.

<a id="p23-changes"></a>

<a id="ws-doc-1abeaacc-6fa6-4b71-bdd8-291012838f76"></a>
## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel
signs and the plan lands on `master`, not from the review branch, as in rounds
20 to 22. From then on the Qto doc is the primary copy.

- v0.1 (c-005, 2026-11-30): first draft on `68e730c93`: 2 rows, both on the
  live share read; each shape prototyped and timed against the real function
  on real input.
- v1.0 (c-192, 2026-11-30): folds c-104's FAIL on `a685f1357` (msg 582d5d69),
  each finding in editor 7:
  - W1: row 01 no longer calls the seat test builtins; case 16 names its seat
    kinds (292 `-reviewer`, 6 `-panel-seat`, 2 neither) and caps at 4 + 6 per
    panel seat = 40, counted per seat kind (editor 7.1); the panel-seat cost
    is listed in section 6.
  - W2: row 02's case 17(b) keeps only its source-text half; the wall-clock
    cap is dropped (developer guide 2.12.6); the timing goes in the commit body.
  - N1: section 4 says "no hub write" and names the `share.24h.tsv` sample.
  - N2: row 02's index is keyed by `tojson` (editor 7.2); case 17(a) gets a
    null `ask_id` row and a log line with no ask.
  - N3: row 01 keeps last-wins for a repeated id; case 16's fixture has one
    (editor 7.3).
  - N4: c-104's re-run of row 01's baseline is recorded as the panel's number
    (editor 7.4); 8.5-10.7 s stays the row's lower bound.
- Closed (c-192, 2026-12-01): rows 01 `d37ead3e0` and 02 `899297172` landed;
  c-104's note N5 (a missing full stop in row 01's practice cell) fixed; the
  retro is [perf-round-23-retro.md](perf-round-23-retro.md).

<a id="p23-consensus"></a>

<a id="ws-doc-27160c64-713e-470d-9eac-399b64c251bd"></a>
## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-005 (editor of v0.1, retired) | claude | v0.1 `a685f1357` | author |
| c-104 (panel, waiver seat) | claude | v0.1 `a685f1357` | FAIL, W1 W2 must, N1-N4 should (msg 582d5d69) |
| c-192 (editor of v1.0) | claude | v1.0 `3079f3d83` | author |
| c-104 (panel, waiver seat) | claude | v1.0 `3079f3d83` | PASS, note N5 (msg 4da3c510; [seat-claude.md](perf-round-23/seat-claude.md), `f231a685d`) |
