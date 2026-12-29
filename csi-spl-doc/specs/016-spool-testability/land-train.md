# The land train (spec 206 F3, row R10)

Issue: **SPL-8222** (row R10 of [spec 206](../206-delivery-throughput/spec.md),
feature F3 = SPL-7813, epic SPL-2398). Code:
`csi-spl-orc/src/bash/run/spl-land-train.func.sh` (`do_spl_land_train`), test
`csi-spl-orc/src/bash/tests/spl-land-train.tst.sh`, knobs cnf
`env.land_train` in `csi-spl-cnf/csi-spl/all.env.yaml`. It builds on the land
queue (row R09, `do_spl_land_queue`, SPL-7859) and the
[land slot](land-slot-2026-12-10.md).

## 1. What it does

One train lands every ready change with one gate and one push, so no lane's
final gate is thrown away because another lane landed first (spec 206
section 2.4). The worker is one pass; whoever runs it runs:

    cd csi-spl-orc && LAND_TRAIN_CMD=run DRY_RUN=0 ./run -a do_spl_land_train

`LAND_TRAIN_CMD=show` (the default) prints the queue and whether a train
would leave; `run` without `DRY_RUN=0` prints the entries it would take and
changes nothing.

**The schedule** (SPL-7813): the box-crons row `land-train`
(`csi-spl-orc/cnf/box-crons/box-crons.manifest`, script
`csi-spl-orc/src/bash/scripts/land-train-cron.sh`, test
`csi-spl-orc/src/bash/tests/land-train-cron.tst.sh`) runs that pass every
minute on every box. Off the holder's machine it is one `SKIP`; there the
leave rule (item 2 below) holds the train for `wait_s`. Idle ticks write
nothing to `land-train/cron.log`. A train may gate and bisect past the
1800 s stuck age of `cron-no-stack.sh`, so the job declares its own:
`LAND_TRAIN_CRON_TIMEOUT_S` (7200) + 600. Off with no crontab edit:
`LAND_TRAIN_CRON=0` in the dispatch `lease.conf`. Over the box's CPU band
the row is shed (cnf `env.box.cpu_guard.shed_jobs`; it still runs once per
`max_shed_min`). Until R11's switch is on (section 4), only an entry pushed
by hand reaches the queue.

A pass, in order:

1. **Only on the holder's machine.** A stale lease, or a lease held on another
   machine, is `SKIP` before any fetch: nothing is fetched, read further or
   touched (the GO messages and `automation.log` the checks read are only
   there). `show` fetches and prints the queue on any machine.
2. **The leave rule.** It leaves when 2+ entries are queued, or the oldest
   waited `wait_s`; it takes at most `max` of them: ranges whose every commit
   is a `fix` / `revert` first, then the rest, each by entry number.
3. **The lock** is the land slot: the train claims `refs/land-slot/<NNNNNN>`
   as `land-train@<box tag>`, waits for any claim ahead of it, and releases it
   at its end. A lane's own `do_spl_push_master` waits for it as for any claim.
4. **The stack**, in a scratch worktree on `<remote>/master`, entry by entry:
   - R09's checks (a)..(d) run again on the entry, the full check (`strict`):
     the train is the one gate (SPL-9450). An enqueue off the holder's
     machine checked only the form, the lane and (d) (`queued, NOT
     checked`); here the GO must be in the outbox of a dispatch seat of this
     machine (the holder, `LEASE_MASTER` or `LEASE_FAILOVER`), or the go is
     the review msg of a `LANDER` row of that sha; its `PASS` row must be in
     `automation.log`; and no reviewer's newest `VERDICT` row of the sha in
     `dispatch/verdicts.log` may be a FAIL (section 1.2). A refusal sends
     the lane back and releases the entry; a reason that only says something
     cannot be read now (the lease, master, a missing sha, the verdict rows), or
     that the lease is held on another machine, leaves the entry queued.
   - Its GO'd range is `<its base>..<GO sha>`. The base is the merge base with
     master, or the head of a queued entry the sha sits on. That entry must
     ride ahead of it in this train: otherwise its commits would land under
     this lane's GO alone, so the lane is sent back.
   - One author address per range. The range is rebased onto the stack, the
     committer set to the sha's author (the repo identity).
   - **S1 on the exact patch**: the rebased commits against the GO'd range,
     with Rule 2's matcher (`_spl_accepted_close_patches`, reused, not copied):
     an empty commit, an extra commit, a missing one or a changed hunk sends the
     lane back.
   - **S8**: a second range that adds an rdb migration waits for the next train.
5. **One gate** on the top: `do_check_pre_push`, tier `auto`, ref `master`,
   with the push worker's record paths, so the hook's own run on the push finds
   the tree passed. Each verdict is kept per tree.
6. **Red**: bisect by halves over the stack's prefixes (master is green), at
   most log2 N more gates; the first red entry is the culprit, sent back with
   the first FAIL lines of its gate log. The rest is rebuilt without it and
   gated again on its own tree (once per tree). A pushed sha is always one a gate
   passed on that exact tree; the push step refuses a top with no PASS on its tree.
7. **One push** of the gated sha to `refs/heads/master`, never forced. A
   refusal by a moved master rebuilds the whole train on the new master,
   `retries` times; any other refusal gives up with every entry left queued.
   After the push it fetches and checks the sha is on master.
8. **Per lane**: `<iso time> <base>..<top>` appended to
   `<SPOOL_ROOT>/<lane>/lifetime/push-master/pushes.log`, the range exactly that
   lane's rebased commits, so Rule 2 (`do_spl_accepted_close`) reads it as one
   the lane's own push worker wrote. Then its entry is released
   (`refs/land-queue/<NNNNNN>-done`), and the release names that range
   (`range: <base>..<top>`). A lane of another box has no spool here: the
   train writes no `pushes.log` line for it, and its own `PUSH_CMD=status`
   on its box reads the range from the release, checks it as it checks a
   `pushes.log` line (its top on the train's top, the queued sha as rebased),
   then appends it to its own `pushes.log` once, where Rule 2, the lane end
   post and the lane issue's landed check read it (SPL-9450, review r1 T2;
   test case 16).
9. **A killed run** (SPL-9450): before the push the train writes the journal
   `<state>/landing` (`top <sha>`, then `<seq> <lane> <sha> <go> <base>
   <top>` per entry) and removes it after the last release. A run killed
   between the push and the releases leaves it, and so does a push that
   failed (it may have been cut off after master moved, case 22);
   the next pass reads it under the lock before it builds a train. Its top on
   master: the push landed, so each entry not yet released gets its range
   in `pushes.log` (a line already there is not written twice) and is
   released `landed-<top>`, as in item 8, and nobody is sent back. Its top
   not on master: the entries stay queued for this train. Before this, the
   next pass found the landed patch empty on the new stack and sent the lane
   back. Test: case 9 of `spl-land-train.tst.sh` (the origin's post-receive
   hook kills the train's shell once master moved) and case 10 (a run killed
   before its push: the journal's top is not on master, the entry lands for
   real in that pass and is released for that land only).
   The replay does not wait for the leave rule: a journal is read even when
   no train leaves, and no young entry rides with it (case 18). The journal is
   removed only when every entry of it is released: a refused release (in the
   push step or in the replay), a queue that cannot be fetched, an unreadable
   journal or a line of it that is no whole entry keeps it, says `GAVE-UP`
   and builds no train, because a train built then would send a landed lane
   back (cases 19 and 20). A journal cut before its push names no top on
   master: its entries stay queued.

A send-back is a `reject` from the lease holder to the lane on the task of its
GO message (`spool-send.sh`, `LAND_TRAIN_SEND_CMD` in tests), and releases the
entry: the lane rebases onto `origin/master` and asks for a delta GO. It
also writes the lane's phase `build` on the fleet lane map (row R14b,
SPL-8401): the lane works again, so the box pick counts it; the enqueue
wrote `wait-land` (`do_spl_land_queue`). The box of that row is the `@box`
of the GO's `to` (a bare `to` is the holder's), used only when it hashes to
the entry's box tag; test `csi-spl-orc/src/bash/tests/spl-land-train-phase.tst.sh`.
The GO is read from the outbox of a dispatch seat of this machine. With no
GO there (a lander, whose go is its review msg), the box is the fleet box
whose name hashes to the entry's tag: this box and the boxes the dispatch
`lease.conf` names (`LEASE_MACHINE`, `LEASE_DESK_BOX`, the `LEASE_PRIORITY*`
rankings, `LEASE_FALLBACK_BOXES`, `LEASE_INTERMITTENT`); a lander's task is
the review's task of its `LANDER` row plus `-land`. So the `reject` reaches
`<id>@<its box>` on its own task, and its status there reads `REFUSED`
(SPL-9450, review r1 W4; test case 17). A box none of them names gets no
`reject` (a WARN); its status still reads `REFUSED`.

### 1.2 Where the proof is (SPL-9450)

The GO and its `PASS` row are local files on the holder's machine, so the
train, which runs only there, is the one place that checks them. An entry
from another box needs no proof of its own: no hub message and no hub ask is
read, and nothing an enqueue writes on its own box counts. What a lane can
change with its own environment (`SPOOL_ROOT`, `LEASE_*`) is only whether
its enqueue checks; the train's check runs in the train's own environment.

- **Seats swap.** `c-002` and `c-003` of the holder's box swap the lease
  every 30 min: a GO in the outbox of either (`LEASE_MASTER`,
  `LEASE_FAILOVER` of `lease.conf`) counts, so an entry is never sent back
  only because the seat changed.
- **The box changes.** A GO sent while the lease was on another box is not
  here: the entry is sent back with that reason (fail closed: a forged
  entry looks the same), and the lane asks the new holder for a GO.
- **The verdict rows.** `do_spl_review_go` writes one `VERDICT <ts> <review
  msg> <task> <reviewer> <PASS|FAIL> <sha> <form>` row in
  `dispatch/verdicts.log` (`spl_review_verdict_write`,
  `csi-spl-orc/src/bash/run/spl-review-verdict.func.sh`): for a FAIL as soon
  as it reads it; for a PASS only once its placement, vendor, owner go, line
  check, C4 and branch hold, so a PASS it refuses clears nothing. `<ts>` is
  when the reviewer sent the message, so a PASS verified late is not newer
  than the FAIL sent after it. A FAIL whose row cannot be written is not
  logged as seen: the next tick reads it again. Form `header` (the
  verdict is no PASS), `read` (a PASS header whose `read:` says FAIL),
  `open-w` (a PASS that names an open blocking finding) or `pass`.
- **Who clears a FAIL.** The queue and the train read the rows with one
  reader, `spl_review_verdict_newest`: each reviewer's newest row of the sha
  counts, and one FAIL among them refuses, in whichever order two seats
  report. Only a newer PASS of the same reviewer on that sha clears its FAIL;
  another reviewer's PASS does not. After a FAIL the usual way on is a new
  sha, which has no rows. A PASS that clears its own FAIL after the GO went
  out sends no second GO.
- **A log that is not there, or not whole.** No `verdicts.log`: no review was
  read on this machine since these rows exist, so no FAIL is known; the entry
  still needs its GO and its `PASS` row. The same holds for a sha reviewed
  before these rows: a FAIL of that time is not seen (the window closes as
  those shas land or are replaced). A log that is there and cannot be read,
  is no file, or holds a line that is no whole row (a write cut short): the
  line may be a FAIL of any sha, so every enqueue on this machine is
  refused with `cannot read ...` and every queued entry stays queued, none
  is sent back. A cut row stops counting when the whole row of the same
  review msg follows (review-go writes it again on its next tick when the
  message was not finished); else the holder looks the message up and
  completes or removes that line by hand.
- **A lander** enqueues with `LAND_QUEUE_GO=<the review msg>`: the `LANDER`
  row of that msg names the sha, and the `PASS` row of that msg names the
  author and the sha. Which lane queued it decides only who hears the answer.

Tests: `spl-land-queue.tst.sh` cases 7 to 10, `spl-land-train.tst.sh` cases
11 to 21, `spl-review-go.tst.sh` cases 63 and 71.

### 1.1 A conflict stops the lane

Owner rule, t1 feb11733 msg `c97fc3b0`, relayed by the dispatch holder (msg
`4c9b9d55`): "a conflict stops the lane.- and the agent MUST fix it within the
scope of it's issue and cheking the issue from wher the conflict came from".

So a range that conflicts with the stack stops its lane with a send-back that
names the conflicted files and each commit of `<base>..<stack>` that touched
them, with the issue key its subject cites, and tells the lane to fix it within
its own issue's scope after reading that issue. The train never resolves a
conflict itself.

## 2. Knobs

| cnf `env.land_train` | env (wins) | default | what |
|---|---|---|---|
| `max` | `LAND_TRAIN_MAX` | 4 | the most lanes in one train |
| `wait_s` | `LAND_TRAIN_WAIT_S` | 300 | a single entry leaves after this wait |
| `retries` | `LAND_TRAIN_RETRIES` | 3 | rebuilds after a push refused by a moved master |
| `langgraph` | `LAND_TRAIN_LANGGRAPH` | none | `dev`: the same pass as a LangGraph graph that resumes after a kill ([spec 157 section 4.23](../157-dispatch-automation/spec.md), SPL-9156) |

`max` and `wait_s` are the spec's proposals (open point 3); the report of
row R00 measures them. The cnf is read from `SPL_CNF`, else the checkout's
`all.env.yaml`; a value that is not a positive integer (`langgraph`: not none, dev or prd) is FATAL.

## 3. The test and its red controls

`spl-land-train.tst.sh` runs on a temp bare origin and a fake spool, with
entries made by the real `do_spl_land_queue`, a stub gate (red when the tree
holds a `red-*` file, each call logged with its tree) and a stub send-back. Run on
the R09 head `d91a3effce` plus this row, n=1 run per state:

| planted defect (the row's RED) | the test |
|---|---|
| no dependency scan: a forged entry's commit rides under the next lane's GO | 2 FAIL (`3. master moved: ... f.txt;... g.txt`) |
| the gate verdict ignored: a red stack pushes | 19 FAIL (the later scenarios cascade) |
| the rebuilt rest marked green with no gate on its tree | 1 FAIL (`2. the pushed tree ... had no gate`) |
| bisect names the entry before the culprit | 3 FAIL (`2. the send-backs are wrong`) |
| none (the code as committed) | 0 failure(s), 47 PASS |

## 4. Not in this row

- `do_spl_push_master` enqueuing a GO'd master push instead of pushing
  (`LAND_TRAIN=1`), its status reading the queue, and the runbook's land-turn
  steps: row R11 (SPL-8286), built. A GO'd push enqueues only when the
  switch is on (`LAND_TRAIN=1` for one push, or cnf `env.land_train.enqueue`
  1). The switch is off on every box until the orchestrator turns it on,
  so until then the row `land-train` (section 1) runs the train only on
  entries pushed by hand or by a `LAND_TRAIN=1` push.
  The lane's `PUSH_CMD=status` reads its entry's own release: `PUSHED <its own
  landed top>` with its own `range=` (the train's top is `train=`), and
  `QUEUED`, exit 3, while that land cannot be confirmed (a failed fetch);
  the how-to: `csi-spl-doc/doc/md/runbook-orchestrator.md` section 3.2.
- **A changed GO'd head needs a delta GO** (SPL-8354, built; R7 r2 N1 + N2
  of SPL-8286). With the switch on, a HEAD with no GO of its own enqueues
  the GO'd sha only when its patch is that sha's (`git patch-id --verbatim`
  of `<merge base>..<sha>`: a clean replay onto a moved master). While a GO'd
  sha of the lane has not landed (not on master, and no commit there is it as
  a rebase leaves it: the same author, author date and subject), any other
  HEAD is `REFUSED ... it needs a delta GO`, exit 1, never queued and never
  pushed: a new commit on the GO'd head, a rebase next to a line master
  changed (the hunk's context is another patch), a whitespace-only change
  such as a dedent. A GO'd sha the train landed blocks nothing: the lane's
  next commit with no GO pushes as before. Tests: cases 11 to 14 of
  `csi-spl-orc/src/bash/tests/spl-push-master-train.tst.sh` (case 8 is the
  clean replay).
- Rule 2 reading a train range that holds other lanes' commits: row R12,
  section 5.
- While master is red, landing only the fix / revert and changes clear of the
  red job's paths (spec 206 section 3 item 4): not built. Here `fix` / `revert`
  ranges only ride first.

## 5. Rule 2 after a train (row R12)

Issue **SPL-8287** (row R12 of spec 206). Code:
`csi-spl-orc/src/bash/run/spl-accepted-close.func.sh` (`do_spl_accepted_close`),
test `csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh` sections 12 and 13.
Rule 2 (ACCEPTED, spec 157) reads every range of the lane's `pushes.log`; two
things differ when a train landed it:

1. **A neighbour's commit in the range.** A range may hold another lane's
   commit (a range recorded over the whole train, or one stacked on another
   lane's entry). Only the lane's own patch-ids must be reviewed by its PASS: a
   landed commit that matches no reviewed commit is not an extra one (check 3)
   when ANOTHER lane's `pushes.log` range holds that very commit (above the
   range's base, at or under its top), a PASS row of that lane reviewed a
   commit with its patch-id, and that row's review message re-verifies as
   check 4 does. Every PASS row of that lane counts, not only its newest: its
   round 1 reviewed the commit, a round 2 only the fix on top. A row's
   reviewed set is the lane's own rule (Z1): its sha back to its first pushed
   base, minus what that lane's pushes OLDER than the row landed. So a
   neighbour's round 2 PASS on a fix above a whole-train push never
   "reviews" the train under it. Such a commit is that lane's to answer for, so the issue-key check
   (9) skips it too. A commit no other lane's PASS reviewed stays an extra one
   (rc 3), whichever range holds it: two lanes whose ranges each hold the
   whole train cannot excuse each other's unreviewed commit. The train's own
   S1 check calls the same matcher without the lane, so it never excuses.
   A neighbour PASS reviewed the commit but no range of that lane holds it:
   still rc 3. Two edge cases, both on the safe side or reviewed: the
   neighbour's review message must re-verify in the CURRENT dispatch
   holder's inbox or archive (check 4), so a neighbour reviewed under an
   earlier holder on another box is refused (rc 3, a false refusal, never a
   hole); and when a neighbour's review branch was stacked on this lane's
   branch, the neighbour's reviewed set holds this lane's commit, so the
   neighbour's PASS excuses it: that commit was in the neighbour reviewer's
   diff, so it was reviewed.
2. **CI under the top.** The train pushes only its top, so a lane stacked
   below it has no workflow run on its own landed sha. When `gh run list
   --commit <landed sha>` lists none and a recorded range of any lane starts
   at that sha (`<ts> <sha>..<top>`, the lane stacked next, on master above
   it), check 7 reads that top instead, up to 32 ranges: the train's pushed
   sha. With no such range it stays a DEFER (rc 8), as before. The range
   may be any lane's, not only the next train lane: a later solo push based
   on that sha holds the lane's commit too, so its CI covers the lane's
   code (a solo lane whose own sha has no run, e.g. every workflow
   path-filtered, now reads its successor instead of deferring). A red top
   is refused rc 7 as `CI red on the train's top <top> (the lane's own
   <sha> has no run)`: the red may be a neighbour's, so it does not say the
   lane must fix it.

Run on `f19dba0cd6` (origin/master) plus this row, n=1 run per state:

| state | the test |
|---|---|
| master's `spl-accepted-close.func.sh`, the new sections | 4 failure(s): 12 GREEN refused rc 3 (the neighbour's commit), 13 DEFER rc 8 forever (`none started`) x3 |
| this row | 0 failure(s), 40 PASS (42 after the send-back fix: the new red control, and the W2 check that a red top names the train, not the lane) |
| red controls, both states | the neighbour's commit reviewed by no PASS, a neighbour PASS whose journal fails, the lane's unreviewed commit held by the neighbour's whole-train range too: each rc 3 |
| send-back fix (review FAIL W1, c-144 on `32a6ead3bd`), the mutant `[[ -n "$hit" ]]` -> `[[ 1 ]]` | the new red control (the neighbour's PASS reviewed the commit, no range of the neighbour holds it) fails: rc 0, ACCEPTED sent; this row: rc 3 |
| send-back r2 (review FAIL W1, c-219 on `281d491a86`): `281d491a86`'s function | the new red control (the neighbour's round 2 PASS above the whole train) fails: rc 0, ACCEPTED sent; this row: rc 3 |
| send-back r2 W2, one mutant each, n=1 | `a2 != me` removed: the lane's own PASS on another task fails (rc 0); the range's lower bound removed: the commit below the neighbour's base fails (rc 0); the `ACC_NEIGHBOUR` skip in check 9 removed: the neighbour commit with no key fails (rc 9); older pushes not excluded: the round 2 control fails (rc 0); only the newest row per task and lane read: the round 1 GREEN fails (rc 3). Each: 1 failure, that control only |

<!-- last-edit: 2026-12-17T13:40:00Z -->
