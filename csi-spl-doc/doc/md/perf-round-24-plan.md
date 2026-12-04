# Perf round 24 (p24) - one hub read per pass for the topic states - plan (2 rows, v1.0, closed)

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-6949  
Topic: b15f4059-b245-4dde-b846-a5250e1304a2  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting or
  timing test and its red control. A candidate with no measured gain is
  dropped.
- Section 5.1: aim at 2 rows, at most 3. **This round has 2.**

Why this round now: on `9bda732bc` the rulebook 4.4 count printed `perf 21
refactor 113 perf-share 15.7% under-20` (editor 1), so under the owner's floor
(HUM-10 msg 98dedfc4) the holder asked for this perf round in place of
refactor round 17 (rulebook 1.4, 4.4). Rounds need no owner go (msg 3d22fcea;
rulebook 1.4, 4.2). No mistral row, panel or review seat (developer guide 5.1;
rulebook 2.7.2).

**Status: closed 2026-12-04**, 2 rows landed: p24-01 `cf1d829fc`, p24-02 `0604525f7`; retro [perf-round-24-retro.md](perf-round-24-retro.md). v1.0 signed (panel PASS by c-463 on `3836983c2`, holder GO msg 1f2c9105; v0.1 failed the panel on W1 to W3, section 8). Planner and editor: c-441 (claude).
Kind `specs_and_docs` has agy as its main vendor; agy's quota is out until
about 2026-12-08, so this seat is the claude backup, as p21's to p23's were.

**p23's inputs first** ([perf-round-23-retro.md](perf-round-23-retro.md)
section 6). Input 3, the share read, is done: 8.2 to 10.1 s now, two single
calls left, no loop (editor 2). Input 2, the queue view's archive read, is
bigger than p23 saw, and it has a twin: the pause read (SPL-6859, landed after
p23's readings) asks the hub once per topic too, in the queue view AND in
every placer tick (input 4). Untraced, the queue view starts **90 `spool`
processes**, 89 of them one-topic state reads (editor 3.3), and those reads
are **40 to 44 s** of a 56 to 59 s view (editor 3.4, n=3). A `bash -x` trace
does not show them: under `-x` the reads fail to parse and stop early (editor
3.2), which is why p23 read 8.2 s. Both rows cut those reads to one call per
pass: row 01 gives the hub a many-topic read, row 02 uses it.

**Slug and window (5.3)**, read at 20:41:56Z on `9bda732bc`. `Window:
W=2026-12-01T07:57:29+02:00` (the newest `docs(p23-plan` commit, `8cdf651c8`,
the brief's queue-time reading). `git log origin/master --since="$W"
--oneline -E --grep='\(p24-' | wc -l` -> `0`, and with no `--since` also `0`;
`git ls-remote origin 'refs/heads/*p24*' 'refs/heads/*perf-round-24*'
'refs/heads/review/p24-*' 'refs/heads/wip/*p24*' 'refs/heads/*-p24-*'` ->
nothing; no `perf-round-24*` file under `csi-spl-doc/doc/md/` before this one
(editor 1). Nothing new to name.

**One tree.** `origin/master` `9bda732bc` (20:41Z). Raw commands and outputs:
[perf-round-24/editor.md](perf-round-24/editor.md).

<a id="p24-how-to-read"></a>

## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p24-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p24-<NN>`
  (rulebook 4.5).
- **Baseline** = the command, the number and `n`, on the tree above.
  "editor N" = section N of [perf-round-24/editor.md](perf-round-24/editor.md).
- **Untraced.** Every time of the two passes is read without `bash -x`
  (editor 3.2). A lane that profiles them counts the `spool` starts with
  `strace -f -e trace=execve`, or times the run plain.
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in
  the commit body, with every reading that can run before the push.
- **Served numbers** (a reading that needs the row deployed, W2): the row's
  lane sends them to the holder on its task, kind result, with the command,
  n and sha; the holder posts them in the round's discussion
  (`b15f4059`, rulebook 2.12 R12), and the retro's section 1 carries them.
  Never in the landing commit body: they do not exist before the push.
- Paths: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `orc/` = `csi-spl-orc/`.

<a id="p24-inputs"></a>

## 2. Where the rows come from

| input | finding | here |
|---|---|---|
| p23 retro 6.1: the 4.4 count | now `perf 21 refactor 113 perf-share 15.7% under-20` | this round |
| p23 retro 6.2: the queue view's archive read | 45 one-topic reads per view, 18 to 26 s (A/B, n=3); p23's 8.2 s was a traced read (editor 3.2, 3.4) | rows 01, 02 |
| new, editor 3.2-3.3: the pause read | 44 one-topic reads per view, the same topics again; untraced only | rows 01, 02 |
| p23 retro 6.3: the share's other parts | the share is 8.2 to 10.1 s (n=3); the lane map 4.4 to 7.2 s and spread over small steps; the seats pass 1.0 s (editor 2, 2.1) | section 6 |
| p23 retro 6.4: the placer tick | each tick runs the pause pass over every queued row: about 44 one-topic reads per tick (editor 4) | row 02 |
| p23 retro 6.5: holder items | not perf rows | section 6 |
| spec 027 tasks | owner decisions D1 to D6 only | - |
| `lesson-speed-up-measure-first.md` | measure, count, change the shape, guard it with a counting test | applied: editor 3 |

<a id="p24-rows"></a>

## 3. The rows

In batch order. Row 02 holds the gain; row 01 is the hub read it needs and has
its own counted and timed gain on one call.

| # | id | practice | baseline (command, number, n) | expected | sites (file:line) | test + red control (C2) | box | vendor / kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 | `perf(p24-01-api-lane-topics-batch)` | `lane_op archived` and `lane_op paused` also take `topics` in the frame's lane object: a list of 1 to 200 ids (full or 8-hex, as `topic` takes). The answer then carries `topics`: one object per asked id, in the asked order, `{topic: <as asked>, full: <resolved id or "">}` plus that op's fields (`topic_archived_at`, or `topic_paused_at`, `topic_paused_by`, `topic_pause_reason`), each id's values being what the one-topic read answers for it today (`laneOneTopicArchived` / `laneOneTopicPaused` called per id, or their bodies factored so both paths share one, never a second rule); no `lanes` rows. `topic` and `topics` together, an empty list or more than 200 ids: `bad_frame`. A store error fails the frame (500), as one topic does today. The CLI: `spool lane --fleet F --archived --topics a,b,c` (and `--paused`), `action.LaneArgs.Topics`; `--topic` is unchanged. What an older peer does stays readable for row 02: an older hub ignores the unknown field and answers its lane list with no `topics` key; an older binary refuses `--topics` (flag error, rc 1). No route, `openapi.json` or `ws.go` change (editor 3.5) | editor 3.3: the queue view makes 89 one-topic `spool lane` calls per view (44 `--paused`, 45 `--archived`, `strace` count, n=1); one call's time, median **0.394 s** (min 0.288, max 0.642, n=42) | one call answers all of a pass's topics; expected about one call's time against about 17 s (44 x 0.394 s). Before the push, in the commit body: the counting tests' RED/GREEN. Served, after the hub's deploy (section 1, "served numbers"): the lane times `spool lane --paused --topics <the ids of one view>` against the same one-topic calls on the prd hub (read only, n=3 each side) and sends both to the holder for the round's discussion and the retro | `api/internal/hub/box_lane_archived.go:34-97`; `api/internal/hub/box_lane_paused.go:46-111`; `api/internal/hub/box_lane.go:66-78` (`laneAnswer.Topics`); `api/cmd/spool/` (one site, the CLI flag: `lane.go:30-35,61-62` and its usage line `main.go:51`); `api/internal/action/lane.go:31-38,59-67`. Tests: `api/internal/hub/box_lane_archived_test.go`, `box_lane_paused_test.go`, `api/cmd/spool/lane_test.go`. Docs: `spool lane` in `csi-spl-doc/doc/md/spool-cli-reference.md` 6.2 (a Qto export, Qto 8bb1751e: edit the Qto item, dry run, the DRY_RUN=0 list to the holder) | **`TestFleetLaneTopicsArchived` and `TestFleetLaneTopicsPaused`** (new): ONE frame naming 4 ids (an archived or paused topic by full id, the same by its 8-hex, a live topic, an unknown id) answers 4 entries in that order, each equal to the one-topic frame's answer for that id (the test sends both and compares); `topic` + `topics`, `[]` and 201 ids answer `bad_frame`. The counting half: the 4 answers come from 1 frame. **`lane_test.go`** (new case): `--topics a,b` sends ONE frame whose lane object holds `"topics":["a","b"]` (the fake hub records it); `--topic` with `--topics` is refused. Red: today's hub answers the `topics` frame with its lane list and no `topics` key, so both hub tests fail; today's CLI refuses `--topics`. Also run: `go test ./internal/hub/ -run 'FleetLane'`, `go test ./cmd/spool/ ./internal/action/`, `bash csi-spl-api/src/bash/tests/run-all-tests.sh`, and `PRE_PUSH_TIER=full ./run -a do_check_pre_push` (a hub change) | either fleet box | claude / complex_coding | 1 |
| 02 | `perf(p24-02-orc-topic-state-one-read)` | A helper `spl_spawn_topics_state KIND TOPIC...` (KIND `archived` or `paused`) in `spl-spawn-place.func.sh`, beside the two one-topic reads, makes ONE `spl_lane_hub --fleet F --<KIND> --topics <ids>` call (200 ids per call at most) and fills a memo keyed by the id as given with exactly the rc and the stdout the one-topic read gives for it (archived: 0 + its stamp, or 1; paused: 0 + `<by>\t<at>\t<reason>`, or 1). The passes read that memo first: `spl_spawn_q_archived` (its `seen` map) and the pause pass, whose callers `spl_spawn_q_paused` and `spl_spawn_place_paused_hold` fill `SPL_SPAWN_PAUSED_MEMO` for the topics of all their rows before their loop (each row's `spl_spawn_place_row_topics` is still called once per row: collected in that first pass, not called twice). Only an older peer falls back: an answer with no `topics` array (an older hub) or a refused flag (an older binary, rc 1) fills nothing, and the pass reads per topic exactly as today, `@down` rule included. A timeout or no readable answer of the batch call sets the memo's `@down` as today's first failed per-topic read does (rc 2 or 3), so a dead hub costs one timeout per kind and pass, not two. A set `SPAWN_PLACE_ARCHIVED_CMD` / `SPAWN_PLACE_PAUSED_CMD` (the test hooks) skips the batch, so today's tests keep their meaning. Same output lines, same order. Not changed: the enqueue's and the take's one-topic reads (one row each), `spl_spawn_place_drop_archived` (the head row), the reflection gather (section 6) | editor 3.4: the queue view with `SPAWN_QUEUE_SHARE=0`, untraced: **58.82 / 56.38 / 56.95 s** (n=3, load 58-67); the same with every topic read answered at once by a stub: 14.58 / 14.14 / 18.21 s; 89 one-topic calls per view (editor 3.3). The full view (share on): 62.6 / 64.9 s (n=2, editor 3.1). The placer: about 44 one-topic pause reads per tick (editor 4) | about **-40 s per queue view** (the stub's time plus 2 calls of about 0.4-0.6 s), so the full view at about 20 to 25 s; about **-17 s per placer tick** (44 x 0.394 s, computed). Before the push, in the commit body: the counting tests' RED/GREEN and the real queue view timed untraced before and after (row 01's read is served by then, the batch gate). Served, after the orc change reaches the orch box (section 1, "served numbers"): the tick lengths on the orch box with the same `ps` sampling, n>=3 ticks each side, sent to the holder for the round's discussion and the retro | `orc/src/bash/run/spl-spawn-place.func.sh:1064-1081` (the archive read and the new helper beside it), `:1111-1167` (the pause read, the memo), `:1178-1193` (`spl_spawn_place_paused_hold` fills it), `:191` (its header: one read per pass); `orc/src/bash/run/spl-spawn-queue.func.sh:98-139` (`spl_spawn_q_paused`, `spl_spawn_q_archived`) and its header lines `:24-33`; tests `orc/src/bash/tests/spl-spawn-queue.tst.sh`, `orc/src/bash/tests/spl-spawn-paused.tst.sh` | **`spl-spawn-queue.tst.sh`** new case: a `LANE_HUB_CMD` stub that counts its calls and answers `--topics` with a `topics` array: 40 queued rows over 41 distinct topics (2 paused, 1 archived, one row with two topics, one 8-hex id): the view makes **at most 2** topic-state calls (one per kind) and prints the same WAIT and WARN lines, in the same order, as the same fixture read with the per-topic hooks (pinned); a second stub that answers `--topics` with no `topics` key: the same per-topic call count as today's code on this fixture (read once from it and pinned in the test, not computed here), the same lines (the fallback). **`spl-spawn-paused.tst.sh`** new case: `spl_spawn_place_paused_hold` over the same 40 rows makes **at most 1** call and holds the same asks. Red: today's code makes one call per topic and kind on this fixture (the pinned count, far over 2 and 1), so both caps fail; green after. Also run: the whole of both files, `spl-spawn-place-argmax.tst.sh`, `spl-spawn-place-supply.tst.sh`, `spl-take-paused.tst.sh` (the take's hold), `spl-spawn-after.tst.sh` and `spl-reflection-gather.tst.sh` (both set the one-topic hooks), `alarm-kind-note.tst.sh` (:118) and `in-orc-run-set.tst.sh` (:29) (both source `spl-spawn-queue.func.sh`), and `bash csi-spl-orc/src/bash/tests/run-all-tests.sh` as the gate. Timing: the lane times the real queue view, untraced, before and after (n=3 each side) and counts its `spool` starts with `strace -f -e trace=execve` (90 -> 3 expected) | either fleet box | claude / complex_coding | **2**: after row 01 lands AND its hub is served on dev and prd (`ENV=<env> ./run -a do_check_deploy_lag`) AND `spool lane --help` lists `--topics` in the binary of the orch box (the placer's) and of the box the lane times the queue view on; after SPL-6891 (ask a272aec2) lands, as both edit `spl-spawn-place.func.sh` (R1); placed within 30 minutes of the last of those (R16) |

<a id="p24-batches"></a>

### 3.1 Batches and disjoint files (R1)

- **Batch 1**: row 01, on `csi-spl-api` only (6 code files in 5 file:line sites,
  rulebook 3.1: `cmd/spool/lane.go` and its usage line `main.go:51` are one
  site, the CLI flag; 3 test files)
  and the CLI reference's `spool lane` line.
- **Batch 2**: row 02, on `csi-spl-orc` only (2 code files, 2 test files).
  It needs row 01's read on the prd hub and in each box's binary, so it waits
  for row 01's deploy, not only its land; until then its fallback would make
  it a no-op. The two rows share no file.
- Neither row edits `spl-spawn-enqueue.func.sh`, `spl-spawn-share.func.sh`,
  `spl-reflection-gather.func.sh`, `openapi.json`, `ws.go` or any store file.

<a id="p24-r3"></a>

### 3.2 Off every live lane, every queued row and every open round row (R3)

Read on 2026-12-01, each with its time:

- **Lane map, every machine**, 21:09:36Z (`do_spl_lane_map`): 39 lines; the
  only round lane is this seat. c-430 (spec 150 B18 perf follow-up) records
  files that `--check` below does not flag.
- **`lane-map.sh --check`** of the 11 row files and the two plan paths,
  21:04:13Z -> exit 4: no live lane lists any of them; 8 lanes on the other
  box record no files (c-401, c-492, c-501, c-530, c-534, c-554, c-557,
  c-728). Their worktrees there have no change against `origin/master` and no
  dirty file (read over ssh, 21:05Z); the two with review branches on origin
  touch none of the row files (`review/c-492-...-s153-live-lane-prio-set`:
  `fleet_lanes_view.go`, `lanes_queue_prio.go`, WUI locales;
  `review/c-401-...-s169-l7-hub`, a 2026-11-02 head: none).
- **Commits**: `git log origin/master --since='7 days ago' --` the row files:
  the newest are SPL-6907 (11-30), SPL-6890 (11-30) and SPL-6859 (11-30, the
  pause read itself), all landed; none open.
- **Spawn queue**, 20:43:58Z: 69 queued, 0 placing. Four queued asks are near
  these files; their briefs were read on the other box (21:07Z):
  - `a272aec2` SPL-6891 placer agy quota probe hold: **edits
    `spl-spawn-place.func.sh`** (`spl_spawn_place_agy_out`, about
    :1351-1382) and a placer test. Row 02 waits for it (R1, batch 2 above).
  - `b3df477f` SPL-6992 follow-up (pause docs N1-N4): edits
    `check-fleet-rules-drift.func.sh` and **`spool-cli-reference.md` 6.2**
    (through its Qto item); it only cites `box_lane_paused.go` and `lane.go`.
    Row 01's doc line is in the same section: if that lane is live when row 01
    is placed, row 01 waits for it (R3 at placement).
  - `019c6878` SPL-6973 follow-up (archive loops): `topic_loop.go`,
    `topic_pause.go` and their store / tests: disjoint.
  - `54cbb2da` SPL-6968 follow-up (paused seats): `spl-paused-seats-free.func.sh`
    and its test: disjoint.
- **The brief's known lanes**: c-136 holds `perf-round-23-plan.md` (not
  edited here); c-138 and c-277 edit `openapi.json` and `ws.go` (no row edits
  either).
- **Open rounds**: none besides this one on the lane map. Refactor round 17
  waits for the 20% floor (rulebook 4.4).

<a id="p24-per-row"></a>

## 4. Per row: what the lane does

- **Every row**: read editor 3 first, and time untraced (editor 3.2). Same
  output, same order: the lines of a real queue view are compared before and
  after (`SPAWN_QUEUE_SHARE=0 ./run -a do_spl_spawn_queue`, read only; the
  hub's answers move between two runs, so compare the WAIT and WARN lines
  against a run made right before). A row with no gain is dropped (4.1) with
  its numbers, sent to the holder.
- **01**: the many-topic read must not add a second rule: per id it gives what
  the one-topic read gives, through the same code. An id that resolves to no
  single topic (an 8-hex prefix two topics share, a non-uuid) answers
  `full: ""` and no stamp, as `topic` does. Keep the operator-workspace walk
  of `laneTopicArchivedAt` / `laneTopicPause` per id, but read what is the
  same for every id (the operator tenant, the workspace list) once per frame,
  not once per id: 200 ids must not cost 200 x (5 + workspaces) store reads.
  Check each id's form before any store read (a uuid or 8 hex): an id of
  neither form answers `full: ""` with no read, and its length is bounded.
  No new store method is needed for this row; a store batch is a later
  round's question.
- **02**: the fallback is the point of safety: any answer that is not the
  `topics` array leaves today's per-topic path untouched for that pass. Do
  not capture stderr into the answer you parse (editor 3.2) in the new call.

<a id="p24-panel"></a>

## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editor c-441 (claude), and one cross-vendor
  seat the holder queues once this editor names a plan sha: grok reviews a
  claude plan; while grok is held on quota, the claude waiver seat. No mistral
  seat. A seat signs only a sha this editor names. No row lane starts before
  the panel signs the plan sha and its review line passes
  `do_spl_review_line_check` (rc 0).
- **Row reviewers (2.7.2)**: the row authors are claude. Code R7 is the
  holder's pick at placement, of another vendor, never a plan seat, never
  mistral. A row never pushes without its R7 PASS; the reviewer runs the test
  column of section 3 (C4).
- Planner by day, rows by night (rulebook 1.4): both rows are `Class:
  refactor` and wait for the evening on a workday (the refactor workday hold).

<a id="p24-left-out"></a>

## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| the lane map JSON inside the share (p23 input 3) | **no lever**: 4.4 to 7.2 s, spread over small steps; the longest single lines are the hub's lane list (0.99 s) and `spool_vendor_clis` (0.81 s); nothing repeats per lane at a cost | editor 2.1 (n=3 timed, n=1 traced) |
| the share's panel-seat test (p23 input 3) | **small now**: the whole seats pass is 1.03 s of a traced share read | editor 2 (n=1) |
| the share's asks list | **one call already**: 2.38 s | editor 2 (n=1) |
| the reflection gather's archive loop (`spl-reflection-gather.func.sh:154`) | **not measured**: once per reflection, not per view or tick; it can call row 02's helper later | - |
| a store batch for the many-topic read | **not needed yet**: the cost measured is the box's one process and connection per topic; the hub's per-topic reads stay as they are inside one frame | editor 3.3 |
| `bash -x` profiles hide the hub reads of the two passes | **a tooling note, not perf**: for the holder; the two reads capture stderr into the answer they parse | editor 3.2 |
| the placer tick's other parts | **not traced**: it places and sends, so not read-only | editor 4 |
| p23 retro input 5 (row 01's N1 and N2, row 02's N1; Qto `dd1162f3`) | **not perf rows**: the holder's | p23 retro |
| spec 027 D1 to D6 | **owner decisions**, not lane rows | `tasks.md` |
| field p75 per (metric, device, view) | **not read**: `do_spl_wui_perf_report` needs a workspace admin's sign-in, as in p20 to p23 | - |

<a id="p24-counts"></a>

## 7. Counts

- Rows: 2 (rulebook 5.1: aim at 2, at most 3).
- Every row aims for one push (1.2) and lands with a counting test and its red
  control (4.1).
- Status (R6): `git fetch origin master && git log origin/master --since=2026-12-01T07:57:29+02:00 --grep='(p24-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-12-01T07:57:29+02:00 --grep='p24-' --format=%B | grep -c '^review: '` must reach the row count.

<a id="p24-changes"></a>

## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel
signs and the plan lands on `master`, not from the review branch, as in rounds
20 to 23. From then on the Qto doc is the primary copy.

- v0.1 (c-441, 2026-12-01): first draft on `9bda732bc`: 2 rows, both on the
  per-topic state reads of the queue view and the placer; each baseline read
  untraced.
- v1.0 (c-441, 2026-12-01): the panel's v0.1 FAIL (c-463, claude waiver seat,
  msg b20a635e) folded, no row added or dropped. W1: row 01 is 6 code files
  in 5 sites (`cmd/spool/` one site), section 3.1 says so. W2: readings that
  need a deploy (row 01's prd timing, row 02's placer ticks) go to the holder
  for the round's discussion and the retro, not the commit body (section 1).
  W3: row 02 cites the queue header `:24-33`. Taken: N2 (per-frame reads, id
  form, section 4), N3 (a batch timeout sets `@down`; only an older peer
  falls back), N4 (two more tests), N5 (41 topics, fallback count pinned
  from the fixture), N6 (the orch box's binary). N1 noted: the seat's re-run
  on `33d0a8162` counts 86 `spool` calls (42 + 43 + 1) against 90 here; the
  queue moved, the shape and the per-call median (0.392 s) hold. The row
  files are unchanged from `9bda732bc` to `e0666b4b7` (`git diff --stat`
  empty), so the cites stand.

<a id="p24-consensus"></a>

## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-441 (editor) | claude | v0.1, v1.0 (named to the holder) | author |
| c-463 (waiver seat) | claude | v0.1 `885712480` | FAIL (W1 to W3), [seat file](perf-round-24/seat-claude.md) |
| c-463 (waiver seat) | claude | v1.0 `3836983c2a28b178eacfd030c92e2269db589a82` | PASS: signed, [seat file](perf-round-24/seat-claude.md) section "v1.0: PASS" |
