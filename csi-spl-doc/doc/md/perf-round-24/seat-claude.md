# Perf round 24 (p24): plan panel seat, claude (waiver 1a7c70da)

Seat: c-463 (claude), placement `c002-perf-round-24-claude-waiver-panel-seat`,
under waiver 1a7c70da as extended by c-001 for SPL-6949. A fresh session: it
read only the tree, its brief and the repo docs, nothing of the planner's
session or worktree.

Plan read: `885712480bb1324dedf0cd2a08535f34accfb0e6` (v0.1, branch
`review/c002-perf-round-24-planner`; `git ls-remote origin` printed that sha
as the branch head at 21:46Z). Files read at that sha:
`csi-spl-doc/doc/md/perf-round-24-plan.md`,
`csi-spl-doc/doc/md/perf-round-24/editor.md`. Code read on `9bda732bc` (the
plan's tree, the parent of `88571248`) and on `origin/master` `33d0a8162`
(21:46Z). Rules read: `rounds-rulebook.md` sections 1 to 5,
`lesson-speed-up-measure-first.md`, `developer-guide.md`; form:
`perf-round-23-plan.md` and `perf-round-23/seat-claude.md` on origin/master.

## Verdict: FAIL on `88571248`

Three defects, all fixable in the plan's text with no new measurement: W1
(row 01 has 6 code files, not 5, over rulebook 3.1's 5 sites), W2 (both rows
put a number that needs a deploy into the landing commit body, which cannot
hold it), W3 (row 02's header cite misses the line that row 02 makes false).
The finding, the numbers, the slug, the window, the API shape, the fallback
and the batch order hold (checks 1 to 5 below). I sign v1.0 once W1 to W3
are folded.

## Checks, each with the command and what it printed

### 1. Slug p24 unused since W (rulebook 5.3)

- `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(p23-plan'`
  -> `8cdf651c8c 2026-12-01T07:57:29+02:00`, the plan's `W`.
- `W=2026-12-01T07:57:29+02:00; git log origin/master --since="$W" --oneline -E --grep='\(p24-' | wc -l`
  -> `0`.
- `git ls-remote origin | grep -E 'p24-[0-9]{2}|perf-round-24'` (21:46Z) ->
  one line, `885712480bb1324dedf0cd2a08535f34accfb0e6 refs/heads/review/c002-perf-round-24-planner`:
  the planner's branch. Nothing else (this seat's branch did not exist yet).

### 2. Measurements (rulebook 4.1)

Each row's baseline names the tree (`9bda732bc`), a method (an untraced
`strace -f -e trace=execve` count, editor 3.3; an interleaved A/B with the
reads stubbed, editor 3.4; `ps -o etimes` tick sampling, editor 4) and an n
(n=1 count, n=42 per call, n=3 A/B, n=8 ticks). The expected numbers are
derived from those (44 x 0.394 s = 17.3 s; 58.82 - 14.58 s = 40.2 s).

The row files did not change between the plan's tree and today's master:
`git diff --stat 9bda732bc origin/master --` the 10 row code and test files
printed nothing (rc 0); `git rev-list --count 9bda732bc..origin/master` -> `5`.

**Every file:line cite of the rows, checked** with
`git show 9bda732bc:<file> | sed -n <N>p`:

| cite | line printed |
|---|---|
| `box_lane_archived.go:34` / `:78` / `:97` | `func (s *Server) laneArchived(...)` / `func (s *Server) laneOneTopicArchived(...)` / `}` |
| `box_lane_paused.go:46` / `:92` / `:111` | `func (s *Server) lanePaused(...)` / `func (s *Server) laneOneTopicPaused(...)` / `}` |
| `box_lane.go:66-78` | 66 `type laneAnswer struct {` ... 78 `}` |
| `cmd/spool/lane.go:30-35`, `:61-62` | 30 `topic := fs.String("topic", ...)` ... 35 `paused := fs.Bool("paused", ...)`; 61-62 `action.Lane(ctx, cfg, action.LaneArgs{... Topic: *topic, ...})` |
| `cmd/spool/main.go:51` | `//	          --archived / --paused [--box B] [--topic T]: the live rows whose topic is archived / paused` |
| `internal/action/lane.go:31`, `:38`, `:59` | 31 `// Archived reads the live rows ...`; 38 `Paused bool \`json:"-"\``; 59 `if in.Archived \|\| in.Paused {` |
| `spl-spawn-place.func.sh:1064` / `:1081` | `spl_spawn_topic_archived() { # TOPIC` / `}` |
| `spl-spawn-place.func.sh:1069`, `:1116` | `out="$(spl_lane_hub --fleet "$LANE_FLEET" --archived --topic "$1" 2>&1)"`; the same with `--paused` |
| `spl-spawn-place.func.sh:1111` / `:1167` | `spl_spawn_topic_paused() { # TOPIC` / `}` (end of `spl_spawn_paused_why`) |
| `spl-spawn-place.func.sh:1178` / `:1193` | `spl_spawn_place_paused_hold() { # MARKED ROWS [take]` / `}` |
| `spl-spawn-place.func.sh:191`, `:338` | `# @description (spl_spawn_place_paused_hold, one hub read per topic per`; `rows="$(spl_spawn_place_paused_hold "$rows")"` |
| `spl-spawn-queue.func.sh:98` / `:113` / `:119` / `:139` | `spl_spawn_q_paused() {  # ROWS` / `}` / `spl_spawn_q_archived() {  # ROWS` / `}` |
| `spl-spawn-queue.func.sh:25-31` | 25 `# @description archived gets one WARN line (SPL-5671, ...`; 31 `# @description (.place.wait), else the queue view's read of the topic`: see W3 |

**Re-run, the cheapest baseline (read-only, on `origin/master` `33d0a8162`).**
The queue view, share off, untraced, every process start counted (21:48:27Z
to 21:50:34Z, load 51.5; strace makes it slow, so only the count is used):
`SPAWN_QUEUE_SHARE=0 strace -f -e trace=execve -o <tmp>/q.txt ./run -a do_spl_spawn_queue`
(rc 0), then `grep -c 'execve("[^"]*/spool"' <tmp>/q.txt` -> `86`, split by
`grep -oE '"--(paused|archived)", "--topic"|"ask", "list"' | sort | uniq -c`:

| `spool` call | count today | plan (editor 3.3, 21:09Z) |
|---|---|---|
| `lane --paused --topic <id>` | 42 | 44 |
| `lane --archived --topic <id>` | 43 | 45 |
| `ask list` | 1 | 1 |

The queue moved between the two reads; the shape (one call per topic per
pass, 85 of 86 calls) holds. n=1.

**One single-topic call, timed** (21:51Z, load 61.7), the exact `env ... spool
lane --fleet main --<kind> --topic ec5e6237-a8fc-422e-8b30-2b72f61df302`
command the queue view started (taken from a 40 s `strace -s 400` of the same
view), under `TIMEFORMAT="%R real"; time ...`, n=3 each kind:
`--paused` 0.351 / 0.444 / 0.431 s, `--archived` 0.392 / 0.393 / 0.367 s;
median of the 6 0.392 s, against the plan's 0.394 s (n=42). Answer:
`{"fleet":"main","lanes":[],"topic":"ec5e6237-a8fc-422e-8b30-2b72f61df302"}`.

NOT RUN: the A/B of editor 3.4 (stub against hub, n=3, about 3 min a pair)
and the placer tick sampling (it runs on the other box). The count and the
per-call time above are the inputs of both rows' expected numbers.

**Is row 01's expected number measurable as written?** Not where the plan
puts it: see W2.

### 3. Row 01's API change; row 02's fallback; tests and red controls

- **Bounded**: 1 to 200 ids, `[]`, 201 ids and `topic` + `topics` together
  answer `bad_frame` (plan :96). Each id's length is not bounded (N2).
- **Workspace-scoped, no new data**: the one-topic read resolves the id with
  `laneTopic(ctx, x.tenant, topic)` (`box_lane_archived.go:80`) and reads
  `laneTopicArchivedAt(ctx, x.tenant, full)`, whose operator-workspace walk
  runs only when `op == tenant` (read in `box_lane_archived.go:99-132`). The
  plan has `topics` call the same per-id code ("never a second rule",
  plan :96 and :162-167), so each entry answers what the one-topic read
  answers for that id, in the session's tenant. The one new field, `full`,
  is what the one-topic answer already returns as `topic`. No new exposure.
  The cost per frame grows (N2).
- **An older hub ignores `topics`**: the frame's lane object is
  `Lane json.RawMessage` (`internal/wire/wire.go:529`) and the op decodes it with
  plain `json.Unmarshal(f.Lane, &want)` into a struct of `agent_box` and
  `topic` (`box_lane_archived.go:40`), which drops an unknown key. So an older
  hub answers its lane list with no `topics` key, as the plan says.
- **An older binary refuses `--topics`**: run against the box's current
  binary, `spool lane --fleet main --paused --topics a,b` -> rc `1`,
  `flag provided but not defined: -topics` (no hub call: `flag.ContinueOnError`,
  `cmd/spool/lane.go:22`, and `:36-37` return 1 on a parse error).
- **Row 02's fallback is safe on an older hub or binary**: neither answer
  carries a `topics` array, so the plan's helper fills nothing and the pass
  reads per topic as today, the `@down` rule included (plan :97, :168-170).
  A timeout costs one more timeout per kind and pass (N3).
- **Tests and red controls**: row 01 names `TestFleetLaneTopicsArchived`,
  `TestFleetLaneTopicsPaused` (new) and a `lane_test.go` case, with a red
  that holds against today's code (the hub answers the lane list, the CLI
  refuses the flag: both read above). Row 02 names a counting case in each of
  `spl-spawn-queue.tst.sh` (at most 2 calls) and `spl-spawn-paused.tst.sh`
  (at most 1), red at 40 + 40 and 40. The named test files exist on
  `9bda732bc` (`git cat-file -e`): all of row 01's three and row 02's eight.
  R2 also asks for two more files for row 02 (N4).

### 4. Order and collisions

- **Batch 2 after row 01's deploy and after SPL-6891**: plan :97 and :103-108.
  `git log origin/master --since=2026-11-25 --grep=SPL-6891` -> nothing, so
  the wait is live. `--grep=SPL-6992` -> `db28a7c74` and `fded48fb7`
  (12-01, the reference pages); the follow-up ask b3df477f that row 01 may
  wait on is a separate, queued ask (plan :137-141), not read here.
- **R1**: the two rows share no file (row 01: `csi-spl-api` and the CLI
  reference; row 02: `csi-spl-orc`).
- **Lane map**, 21:52:13Z:
  `lane-map.sh --check <the 9 api files>,<the 4 orc files>,csi-spl-doc/doc/md/spool-cli-reference.md --agent c-463`
  -> rc `4`: `WARN no live lane lists <them all>, but 7 live lane(s) record
  no files`, the 7 being c-401, c-492, c-501, c-534, c-554, c-557 and c-728
  on the other box (the plan read 8 at 21:04Z, with c-530). Of those, two
  have a branch on origin (`git ls-remote origin | grep -E 'c-(401|492|501|534|554|557|728)'`):
  `review/c-401-c001-s169-l7-hub` (`90d6c17e3`, 2026-11-02) and
  `review/c-492-c002-s153-live-lane-prio-set` (`f1ae181fd`, 2026-12-01). Their
  `git diff --name-only <merge-base> <branch> | grep -E 'box_lane|cmd/spool/(lane|main)|action/lane|spl-spawn-(place|queue)|spl-spawn-(queue|paused).tst|spool-cli-reference'`
  -> nothing (rc 1) for both. I did not read the other box's worktrees.
  So no lane is known to own a row file; the holder re-runs the check at
  placement (R3).

### 5. Distribution hygiene

`cd csi-spl-iac && ./run -a do_check_dist_hygiene` (before this file) ->
`INFO distribution-hygiene: clean over the tracked tree`, rc 0.

## Defects

- **W1. Row 01 has 6 code files, over the 5 sites of rulebook 3.1, and plan
  :103 counts them as 5.** Plan :96's sites cell names
  `box_lane_archived.go`, `box_lane_paused.go`, `box_lane.go`,
  `cmd/spool/lane.go`, `cmd/spool/main.go` and `internal/action/lane.go`:
  6 code files. Plan :103 says "row 01, on `csi-spl-api` only (5 code
  files, 3 test files)". Rulebook 3.1 asks for "file:line sites (at most
  5)". Fix: correct the count, and either fold the usage line `main.go:51`
  into the `cmd/spool` site with a line saying why, or say why the row needs
  a 6th site.
- **W2. Two expected numbers need a deploy, but the plan puts them in the
  landing commit body.** Row 01 (plan :96, expected): "the lane times
  `spool lane --paused --topics <...>` ... on the prd hub after its deploy
  ... and puts both in the commit body". The hub deploys only after the push
  lands (developer guide 1.2), so the commit body cannot hold a reading
  that needs the deploy, and rulebook 1.2 wants 1 push. Row 02 has the same
  gap for its placer tick (plan :97: "the lane reads the tick lengths before
  and after on the orch box ... and puts both in the commit body"). The tick
  runs the orch box's main checkout, which has row 02's code only after the
  land and its fast-forward. Row 02's queue-view timing is fine: batch 2
  starts after row 01 is served, so the lane's worktree can time it before
  the push. Fix: the commit body carries the counting test's RED/GREEN and
  any reading that can run before the push (row 01: one call against a
  local or dev hub with the branch's binary, or none). The served before and
  after times go to the row's discussion and the retro (R12), and the plan
  names that place.
- **W3. Row 02's header cite `spl-spawn-queue.func.sh:25-31` misses line 32,
  the sentence row 02 makes false.** `git show 9bda732bc:csi-spl-orc/src/bash/run/spl-spawn-queue.func.sh | sed -n 32p`
  -> `# @description (spl_spawn_q_paused, one per topic); the row stays queued at its`.
  The archived sentence starts at :24
  (`... A queued ask whose topic is`). Fix: cite `:24-33`.

## Notes (not blocking)

- **N1.** The re-run count is 86 (42 + 43 + 1), against 90 in editor 3.3,
  because the queue shrank between the two reads (section 2 above). The
  plan's "89 one-topic calls" is a point reading; row 02's lane should
  re-count before its change, as plan :156-161 already says.
- **N2. Row 01's frame cost and id size.** Per id, an operator-workspace
  session runs `laneTopic` (with `TopicsByPrefix` and possibly
  `laneTopicElsewhere`), `TopicArchived`, `TopicsByPrefix`,
  `operatorTenant`, `ListWorkspaces` and one `TopicArchived` per other
  workspace (`box_lane_archived.go:99-132`). With 200 ids that is
  200 x (5 + W) store reads in one frame, where today each costs a frame.
  It is bounded and the data is the same. Suggest reading `operatorTenant`
  and `ListWorkspaces` once per frame, and a per-id size check (e.g. the
  uuid, 8-hex or relay-hash forms `laneTopic` knows, else `bad_frame`), so
  one frame cannot carry 200 long strings.
- **N3. Row 02's fallback on a hub that does not answer.** Plan :168-170
  falls back to the per-topic path on "any answer that is not the `topics`
  array", a timeout included. On a hub that is down, the batch call costs one
  `LANE_TIMEOUT` (default 30 s, `spl-lane-map.func.sh:395`), then the first
  per-topic read costs one more before `@down` stops the pass: two timeouts
  per kind and pass instead of one. Suggest: a batch call that times out or
  fails to connect sets `@down` for its pass, and only a readable answer with
  no `topics` key (an older hub) or a flag error (an older binary) falls back.
- **N4. R2's test column for row 02 misses two files.**
  `git grep -lE 'spl_spawn_paused_why|spl_spawn_topic_archived|spl_spawn_topic_paused|spl_spawn_place_paused_hold|spl_spawn_q_(paused|archived)|SPAWN_PLACE_(PAUSED|ARCHIVED)_CMD|spl-spawn-queue\.func|do_spl_spawn_queue' 9bda732bc -- 'csi-spl-orc/**/*.tst.sh'`
  also lists `alarm-kind-note.tst.sh` (:118 sources `spl-spawn-queue.func.sh`)
  and `in-orc-run-set.tst.sh` (:29 names `do_spl_spawn_queue`). The gate
  `run-all-tests.sh` runs every `*.tst.sh` (its :118), so they run anyway.
  Name them for R2.
- **N5. Row 02's fixture arithmetic.** "40 queued rows over 40 topics ...
  one row with two topics" is 41 pause topics, so the fallback count is not
  80 unless the second topic is one of the 40. The caps (at most 2, at most
  1) do not depend on it. Pin the exact fallback count from the fixture.
- **N6. Batch 2's binary gate.** Plan :97 waits for "the box's `spool lane
  --help` lists `--topics`". The placer runs on the orch box and the queue
  view on every box, so name the boxes: the orch box's binary at least. The
  fallback keeps any other box correct, only slower.

## v1.0: PASS on `3836983c`

Plan read: `3836983c2a28b178eacfd030c92e2269db589a82` (v1.0, named by the
planner in msg be8a6df9 and sent to this seat by the dispatch holder in msg
59e4b1b5). Checked at 22:00Z to 22:03Z:

- `git ls-remote origin refs/heads/review/c002-perf-round-24-planner` ->
  `3836983c2a28b178eacfd030c92e2269db589a82`.
- `git log --no-mailmap --format='%h %ae %ce %P %s' 885712480b..3836983c2a`
  -> one commit, parent `885712480`, author and committer the repo's
  address; AI trailers in its body: `0`. `git diff --stat 885712480b 3836983c2a`
  -> `perf-round-24-plan.md | 44 +++--` only. `git merge-tree --write-tree
  origin/master 3836983c2a` -> rc 0.
- The row files have not changed since the plan's tree: `git diff --stat
  9bda732bc origin/master --` the 10 row code and test files printed nothing
  (rc 0, master `e0666b4b7`), so every cite of section 2 above still holds.

Each defect and note, read in the v1.0 text:

| item | v1.0 | folded |
|---|---|---|
| W1 | sites cell: `api/cmd/spool/` (one site, the CLI flag: `lane.go:30-35,61-62` and its usage line `main.go:51`); 3.1: "6 code files in 5 file:line sites" | yes |
| W2 | section 1 "Served numbers": a reading that needs the deploy goes to the holder, kind result, then to the round's discussion (R12) and the retro, "never in the landing commit body"; row 01 and row 02 cells split "Before the push, in the commit body" from "Served, after ..." | yes |
| W3 | row 02 cites the queue header `:24-33` | yes |
| N1 | section 8, v1.0 entry | noted |
| N2 | section 4, row 01: the operator tenant and the workspace list read once per frame; each id's form checked before any store read, length bounded | yes |
| N3 | row 02: "A timeout or no readable answer of the batch call sets the memo's `@down` ... one timeout per kind and pass, not two"; only an older hub or binary falls back | yes |
| N4 | row 02's also-run list names `alarm-kind-note.tst.sh` (:118) and `in-orc-run-set.tst.sh` (:29) | yes |
| N5 | "40 queued rows over 41 distinct topics"; the fallback count is read once from the fixture and pinned | yes |
| N6 | batch 2 gate: `--topics` in the binary of the orch box and of the box that times the queue view | yes |

A check of a new text in v1.0: row 01's id-form check ("a uuid or 8 hex",
section 4) keeps the relay-hash ids the one-topic read resolves, because a
relay hash is a version-5 uuid (`store.RelayTaskHashRe`,
`internal/store/issue_discussions.go:115`), so the many-topic answer still
equals the one-topic answer for every id the box sends
(`spl_spawn_place_row_topic`, `spl-spawn-place.func.sh:1048-1056`: a full
uuid or 8 hex only). No new defect.

## Consensus row

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-463 | claude (waiver 1a7c70da) | `885712480bb1324dedf0cd2a08535f34accfb0e6` (v0.1) | FAIL: W1, W2, W3 |
| c-463 | claude (waiver 1a7c70da) | `3836983c2a28b178eacfd030c92e2269db589a82` (v1.0) | PASS: signed |
