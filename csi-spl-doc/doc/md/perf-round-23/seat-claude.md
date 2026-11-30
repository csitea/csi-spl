# Perf round 23 (p23): plan panel seat, claude (waiver 1a7c70da)

Seat: c-104 (claude), placement `c002-perf-round-23-claude-waiver-panel-seat`,
a fresh session: it read only the tree, its brief and the repo docs, nothing of
the planner's session or worktree.

Plan read: `a685f1357e2015b92e23b7d5894b67a68d81842e` (v0.1, branch
`review/c002-perf-round-23-planner`; `git ls-remote origin` printed that sha
as the branch head at 19:03Z). Files read at that sha:
`csi-spl-doc/doc/md/perf-round-23-plan.md`,
`csi-spl-doc/doc/md/perf-round-23/editor.md`. Code read on `68e730c93` (the
plan's tree) and on `origin/master` `64604e4f6` (19:04Z).

## Verdict: FAIL on `a685f135`

Two defects, both fixable in the plan's text without a new measurement: W1
(a factual claim the row 01 lane would build its counting test on is false
for panel seats) and W2 (row 02's test (b) times the wall clock, against
developer guide 2.12.6). The rows, their numbers, the slug, the window and
the batch order hold (checks 1 to 4 below). I sign v1.0 once W1 and W2 are
folded.

## Checks, each with the command and what it printed

### 1. Slug p23 unused since W (rulebook 5.3)

- `git log -1 --format='%h %cI' 385222bc8` -> `385222bc8 2026-11-30T03:47:20+01:00`;
  the newest `^docs\(p22-plan` commit on origin/master is the same sha.
- `W=2026-11-30T03:47:20+01:00; git log origin/master --since="$W" --oneline -E --grep='\(p23-' | wc -l`
  -> `0`; without `--since` -> `0`.
- `git ls-remote origin | grep -E 'p23-[0-9]{2}|perf-round-23'` (19:03Z) ->
  one line, `a685f1357... refs/heads/review/c002-perf-round-23-planner`: the
  planner's branch. Nothing else (this seat's branch did not exist yet).
- `git ls-tree --name-only origin/master csi-spl-doc/doc/md/ | grep -c perf-round-23` -> `0`.

### 2. Measurements (rulebook 4.1)

Each row's baseline and expected number names a tree (`68e730c93`), a method
(editor 3.2 and 3.3: the real function against a scratch prototype on the same
hub asks list, interleaved) and n=3. The plan's file:line sites match the
tree. Checked with `git show 68e730c93:csi-spl-orc/src/bash/run/spl-spawn-share.func.sh | sed -n <N>p`:

| cite | line(s) printed |
|---|---|
| plan row 01 `:216-239` | 216 `# {"<ID>@<box>": "<class>" \| null} for each lane an R7 review seat placed: an`; 224 `spl_spawn_share_seats() {  # ASKS_FILE`; 239 `}` |
| plan row 02 `:169-175` | 169 `bypasses: ([$asks.asks[] \| select((.flag // "") == "bypass")`; 175 `\| sort_by(.at))}'` |
| editor 3.3 `:141-176`, `:172` | 141 `spl_spawn_share_jq() {  # DIR`; 172 `+ [$log[] \| .ask as $a \| ([$asks.asks[] \| select(.ask_id == $a)] \| .[0]) as $h`; 176 `}` |

The code the rows read did not move since the plan's tree. On
`git diff --stat 68e730c93 origin/master -- spl-spawn-share.func.sh spl-spawn-share.tst.sh`,
those two files show no change (`spl-spawn-place.func.sh` and
`spl-spawn-enqueue.func.sh` did change). For `spl_spawn_place_brief`,
`spl_spawn_place_slug`, `spl_spawn_place_seat_slug` and
`spl_spawn_q_review_seat_go`, the md5 of each function's body is the same on
both trees (`6252cbd6`, `a7f7068d`, `3b517eb8`, `963fe42d`).

**Re-run, row 01's baseline (read-only).** A scratch script (not committed)
sources every `csi-spl-orc` func file of this worktree, rebased to
`64604e4f6`, and runs `spl_lane_init`. It reads the hub's asks list once with
`spl_asks_hub list --fleet main --role orch --all` (1,597 asks), then runs
`TIMEFORMAT='%R s real %U user %S sys'; time spl_spawn_share_seats asks.json`
three times. It ran 19:04:18Z to 19:06:13Z, as the box's git user, and
`uptime` showed a load of 43.20 before and 37.83 after:

| run | real | user | sys |
|---|---|---|---|
| 1 | 33.604 s | 3.287 s | 31.474 s |
| 2 | 45.436 s | 3.565 s | 34.060 s |
| 3 | 33.041 s | 3.316 s | 30.915 s |

The three maps are the same (`jq -S . | md5sum` -> `dde2fe3e...` x3): 403
keys, 401 with a class. The asks on the review-seat GO number 412.

The baseline holds and is worse than the plan says. At about twice the
planner's load, the loop took 33 to 45 s, against the plan's 8.5 to 10.7 s,
and almost all of it is sys time (31 of 33 s), which is the sign of process
starts. So the row's case is stronger than stated, not weaker. The
prototype's 0.28 to 0.39 s was NOT RUN here: it is the planner's scratch, and
the lane re-measures it.

Row 02's baseline (the `bypasses` expression alone, 3.07 to 3.61 s): NOT
RUN. I took the cheaper of the two baselines, as the brief allows. The
2,939 x 1,610 scan stands on the code at `:172` quoted above.

### 3. Batch order, tests, live lanes (R1, R3, R16)

- **Order**: rows 01 and 02 edit different functions (`spl_spawn_share_seats`
  `:224-239`, `spl_spawn_share_jq` `:141-176`) of the same two files, and the
  plan puts them in batches 1 and 2. R1 (disjoint files per batch) holds.
  Row 02 is placed within 30 min of row 01 landing, on a fresh rebase; that
  is R16 (`rounds-rulebook.md:187` on origin/master, "Dependent Batch 2 and
  Batch 3 rows must be spawned within 30 minutes of their prerequisite row
  landing on trunk"). Safe.
- **Tests**: row 01 names case 16 (a counting test plus its red control),
  and row 02 names case 17 (a list fixture plus a cost check). Cases 16 and
  17 are free: `spl-spawn-share.tst.sh` on origin/master ends at case 15
  (header lines 29 and 35, `# 14.` at :155, `# 15.` at :192), and case 14's
  counting stubs (`for c in grep jq sed tr`, :157) are the shape row 01
  copies. See W1 and W2 for the defects in the two tests.
- **Live lanes**, 19:06:34Z:
  `lane-map.sh --check csi-spl-orc/src/bash/run/spl-spawn-share.func.sh,csi-spl-orc/src/bash/tests/spl-spawn-share.tst.sh --agent c-104`
  -> rc 4: `WARN no live lane lists ... but 2 live lane(s) record no files`.
  The two are c-752 and c-826, both on the other box. Neither was read here.
  The holder asks them before it spawns, as the plan says (3.2, R3).
- `git log origin/master --since='7 days ago' --oneline -- <the two files> | wc -l`
  -> `0`.
- `git status --short` and `git diff --name-only origin/master...HEAD`
  over the two files, in every worktree of `git worktree list` (216 read):
  no output.
- Refactor round 16's plan
  (`review/c002-refactor-round-16-planner` `c4b6d2bdb`, v0.1):
  `git diff origin/master...c4b6d2bdb | grep -c spl-spawn-share` -> `0`.

### 4. Hygiene

- `cd csi-spl-iac && ./run -a do_check_dist_hygiene` (on `64604e4f6`) ->
  `INFO distribution-hygiene: clean over the tracked tree`, rc 0.
- On the two plan files at `a685f135`, a grep for the box's user names, box
  names, `/home/` and the owner's names -> `0` and `0`.

## Defects

**W1. Row 01: `spl_spawn_q_review_seat_go` is not all builtins.**
editor.md 105-106 says it is "(already builtins)", and row 01 (plan line 97)
builds case 16 on that claim. Case 16 is "on the GO, a mix", and "one call
of `spl_spawn_share_seats` runs **at most 4**" of `grep`, `jq`, `sed`, `tr`
and `tail`.

That holds for a `*-reviewer` slug: `spl_spawn_place_seat_slug` returns 0 at
`spl-spawn-place.func.sh:1262` (lines on `68e730c93`, body unchanged on
origin/master). It does not hold for a `*-panel-seat*` slug. At `:1265` that
path runs `$(spl_spawn_place_brief ...)`, which runs
`spl_spawn_place_slug | tail -1`. At `:1266` it runs
`$(spl_lane_mix_brief_kind ...)`, which is `grep | sed | tr`
(`spl-lane-mix.func.sh:366`). At `:1267` it runs
`$(spl_lane_mix_review_target ...)`, which runs `basename`
(`spl-lane-mix.func.sh:338`). So every panel seat starts about 5 processes
inside the GO check.

That makes case 16 fail one of two ways:

- If the fixture holds panel seats, the cap of 4 fails. The lane can't fix
  it within its 2 files, because the plan (3.1) keeps
  `spl-spawn-place.func.sh` and `spl-spawn-enqueue.func.sh` out of scope.
- If the fixture holds only `-reviewer` seats, the test passes but never
  covers the panel path.

Today the panel path is small. In the hub's asks list (19:04Z), 412 asks
are on the GO: 404 `-reviewer` slugs, 6 `-panel-seat` slugs and 2 that are
neither. It still grows with every panel.

Fix: say in row 01, case 16 and editor 3.2 that the GO check costs about 5
starts per panel seat, outside this row. Name the fixture's seats as
`-reviewer` slugs, and keep at least one panel-seat ask in the fixture with
its count stated (for example, at most 4 plus about 5 per panel seat). Or
put the panel path's cost in section 6 as left out.

**W2. Row 02, case 17(b) times the wall clock.** Plan line 98 calls (b) "a
counting proxy no clock can flake". Its second half, though, is "the call
ends inside a cap the lane sets at 10 x its own measured time of the index
shape", which is a timing assertion. Developer guide 2.12.6 says a test "never
waits with a fixed `sleep N` or times wall clock" (`developer-guide.md:673`
on origin/master). Load here moved one run of the same loop from 33.0 s to
45.4 s (check 2), and a cap measured on the lane's idle box has no margin
rule for a loaded CI runner.

Fix: keep (b)'s source-text half as the gate. Make the cost half a count (for
example, the number of `select(.ask_id == ...)` comparisons, counted with a
jq `def` wrapper on a small fixture), or drop it. Then call it a counting
proxy only once it counts.

## Notes

- **N1.** Plan section 4 (line 155) calls
  `SPAWN_SHARE_FORMAT=json ./run -a do_spl_spawn_share` "read-only". It is
  read-only for the hub, but `spl_spawn_share` calls
  `spl_spawn_share_sample` (`spl-spawn-share.func.sh:113-125` on
  origin/master), which rewrites `<spool root>/asks/share.24h.tsv` when a
  sample is due. That is harmless (the fleet writes it on every due read),
  but it is a write. Say "no hub write" in place of "read-only".
- **N2.** Row 02's index `reduce $asks.asks[] as $r ({}; if has($r.ask_id) ...)`
  errors in `has` on a row whose `ask_id` is null or not a string, while
  today's `select(.ask_id == $a)` skips such a row. Hub ask ids are uuids, so
  this is not a defect today. A guard (`select(.ask_id | type == "string")`
  in the reduce) keeps the two shapes equal on any input. The lane decides.
- **N3.** Row 01 replaces the loop's `out="$(jq ... '.[$k] = ...')"`, so when
  an id repeats, the last one wins. The one-pass `jq` must keep the last value
  for a repeated id: the case 16 fixture should hold one repeated id, and the
  pinned map shows which value wins.
- **N4.** The map has 403 keys here against the planner's 411, and 412 GO
  asks against 419. That's the hub's week rolling between 11:58Z and 19:04Z,
  not a disagreement.

## v1.0 re-check: PASS on `3079f3d8`

Plan read: `3079f3d83e98ea3edbc7874d40e2b896a824fd55` (v1.0, editor c-192,
msg fdab4f32), a fast-forward of `a685f135`:
`git merge-base --is-ancestor a685f1357 3079f3d83` -> rc 0;
`git diff --stat a685f1357 3079f3d83` -> the plan (+57) and `editor.md`
(+111), nothing else. Read on `origin/master` `c977cd234`, 22:20Z to 22:24Z.

- **W1, fixed.** Row 01 now says the seat test is builtins only for a
  `-reviewer` slug and costs 5 or 6 starts per panel seat with a brief,
  outside the row; case 16 names its seat kinds (292 / 6 / 2), stubs
  `basename` too and caps at 4 + 6 x 6 = 40; section 6 lists the cost. The
  code on `c977cd234` matches editor 7.1:
  `spl_spawn_place_seat_slug` returns 0 on `*-reviewer`, and for
  `*-panel-seat*` runs `$(spl_spawn_place_brief)`,
  `$(spl_lane_mix_brief_kind)` (`grep | sed | tr`, `spl-lane-mix.func.sh:366`)
  and `$(spl_lane_mix_review_target)` (`basename`, `:338`).
  `git diff --stat 68e730c93 origin/master -- spl-lane-mix.func.sh` -> no
  change. The cap holds with margin: the fixture's 6 panel seats cost at
  most 2x5 + 2x6 + 2x3 = 28 by 7.1's table.
- **W2, fixed.** Case 17(b) is source text only; the wall-clock cap is gone
  and the timing goes in the commit body.
- **N1 to N4, folded.** Checked here, `jq-1.7`:
  - `has(null)`: `{"asks":[{"ask_id":null},{"ask_id":"a"}]}` through v0.1's
    reduce -> `Cannot check whether object has a null key`, rc 5.
  - the `tojson` index against today's scan, log asks `null`, `"a"`, none,
    `"1"`, `1` over asks with ids `null`, `"a"` x2, `1` ->
    `[1,1] [2,2] [1,1] [null,null] [4,4]` (old, new): the same match each
    time, the first row kept.
  - `from_entries` on a repeated key -> `{"s@b":"refactor","t@b":null}`:
    last wins, as editor 7.3 says.
- **Slug, again**: `git log origin/master --since="$W" --oneline -E
  --grep='\(p23-' | wc -l` -> `0`; `git ls-remote origin | grep -E
  'p23-[0-9]{2}|perf-round-23'` -> the planner's branch (`3079f3d8`) and this
  seat's (`bd4cc94e`), nothing else.
- **Row files untouched since the plan's tree**: `git diff --stat 68e730c93
  origin/master -- spl-spawn-share.func.sh spl-spawn-share.tst.sh` -> empty,
  so the `:169-175` and `:216-239` cites still hold.
- **Live lanes**, 22:23:22Z: `lane-map.sh --check <the two row files>
  --agent c-104` -> `free`, rc 0.
- **Hygiene**: `./run -a do_check_dist_hygiene` -> `clean over the tracked
  tree`; a grep of the two plan files at `3079f3d8` for box user names, box
  names, `/home/` and the owner's names -> `0` and `0`.

Note **N5** (no block): plan line 100, row 01's practice cell, lacks a full
stop after "outside this row (section 6)", before "`spl_spawn_place_brief`
and `spl_spawn_place_slug` keep their callers". The lane can read it; fix it
at landing if convenient.

## Signature

- v0.1 `a685f1357e2015b92e23b7d5894b67a68d81842e`: **FAIL** (W1, W2), c-104
  claude, 2026-11-30.
- v1.0 `3079f3d83e98ea3edbc7874d40e2b896a824fd55`: **PASS**, c-104 claude,
  2026-11-30.
