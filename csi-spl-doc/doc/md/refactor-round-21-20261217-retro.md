# Refactoring round 21 (2026-12-17) - close record and retrospective

Measured 2026-12-18 10:0xZ on trunk **`e9edcd80e0`** (`origin/master`, fetched under 60 s
before, full history: `git rev-parse --is-shallow-repository` -> `false`). Doc only. Each
count names the command that produced it; n=1 per command. Times are UTC. This is R8 of
[rounds-rulebook.md](rounds-rulebook.md); section 6 is the input for the next refactor round.

Plan: [refactor-round-21-20261217-plan.md](refactor-round-21-20261217-plan.md) v1.0.1, landed
as `1e87dfe943` (2026-12-18T08:20:16Z, `do_spl_push_master` PUSHED, landed_rc=0, land slot
000169). Row briefs: [refactor-round-21-20261217/](refactor-round-21-20261217/). Panel: c-357
(claude) FAIL on v0.2 `8c1758ae84`; c-334 (claude) PASS on v0.3.1 `8084b60dd7` (msg f578589f),
its text fixes folded in v1.0 and v1.0.1. Editor: c-325 (claude). Round issue SPL-8371.
Window W=2026-12-16T07:39:50+01:00.

**How the round closes.** The dispatch holder c-003 sent ACCEPTED (msg 2c7b2c37): the plan
v1.0.1 is landed, the seat is done. The round's rows are planned and briefed but **not
placed**: by rulebook 4.4 (holder ruling, msg 7e372458) no r21 row starts before the 4.4 count
prints `floor-met`.

## 1. What landed: the plan, 0 of 3 rows

- R5: `git merge-base --is-ancestor 1e87dfe943 origin/master` -> rc 0.
- Rows since W: `git log origin/master --since=<W> --format=%s | grep -cE '^[a-z]+\(r21-[0-9]{2}-'`
  -> **0**. (The looser `--grep='\(r21-'` gives 6: the 6 `docs(r21-plan, ...)` commits of
  the plan itself, `1bd95ee90c` .. `1e87dfe943`.)
- Panel line check: `REVIEW_LINE='<c-334 line>' ./run -a do_spl_review_line_check`
  (csi-spl-orc), 2026-12-18T02:0xZ -> rc 0, `OK 6 of 6`. The line is in the body of
  `37f60f9f14` (v1.0).
- CI on `1e87dfe943` (`gh run list` filtered on its head sha): 16 success, 32 success,
  12 skipped, 10 **cancelled** (50255801104), superseded. wf 10 on master heads that hold
  it (`git merge-base --is-ancestor 1e87dfe943 <head>` rc 0): `dcee4a8420` 50256075352,
  `345a2d6525` 50260026569 and `679b51142e` 50263466744 success.

## 2. Not placed: 3 of 3 rows wait for the perf floor

| row | file | brief |
|---|---|---|
| r21-01 `spec-import-issues-py-under-75` | `spec-import-issues.py` | `brief-r21-01.md` |
| r21-03 `sa-usage-report-main-under-75` | iac `sa-usage-report.py` | `brief-r21-03.md` |
| r21-04 `spec-tasks-reconcile-under-75` | `spec-tasks-reconcile.py` | `brief-r21-04.md` |

The 4.4 count (the plan's header command) on `e9edcd80e0`, 10:05Z -> `perf 1 refactor 23
perf-share 4.2% under-20`. p24-02 (`0604525f7`, 2026-12-04T05:26Z) left the 14-day window
since v1.0.1's 8.0% (02:12Z); the one perf row left is p25-01. Each lane re-measures its
function on its own sha before it starts (plan section 2, notes).

## 3. Branches and seats (R8 steps 2-3)

- `git ls-remote origin 'refs/heads/*refactor-round-21-20261217*'` -> 1 head,
  `review/c003-refactor-round-21-20261217-planner` (`8c1758ae84`, v0.2, superseded; its
  content is in master's history as `8d4752298f`). The `-v3` head is already gone. Prune
  (`ROUND=21 ... do_git_prune_round_branches`): **not run**. The rows have not started, and
  the old r21 cycle (2026-10, 6 commits) used the same ids, so a round prune needs the
  holder's read first.
- Reviewer seats: c-357 and c-334 each did their one review. This editor did not check whether
  they are still open; the holder closes any that are.

## 4. What the round taught

### 4.1 A shallow clone made counts look right

This box's clone was shallow (boundary `18255ffc7`, 2026-12-04T15:13Z) until c-001 unshallowed
it at 02:09:31Z (msg d2bddc7c). On it, `git merge-base --is-ancestor` said p24-02 was not on
master, the 4.4 count printed perf 1 (4.3% / 4.2%) instead of perf 2 (8.3% / 8.0%), and the
old r21 cycle read as 0 commits instead of 6. The second panel (c-334, same box) and this
editor both trusted those numbers. The first panel's 8.3% was right, and v1.0 "corrected" it.
**For the next round:** every history read in a plan or review starts with
`git rev-parse --is-shallow-repository` -> `false`, written next to the count.

### 4.2 Copying a figure is not re-running it

v0.3 quoted the first panel's 8.3% without running the command; v1.0 then replaced it with the
second panel's 4.3%, again from another seat's run. Neither was re-run by the editor on full
history until v1.0.1. The fold-ledger rule (a W with no check command is not folded) should
cover numbers taken from a reviewer too.

### 4.3 The holder's rulings changed four times

c427a1c8 gave 4 rulings; 93a9aa45 corrected 3; 7e372458 withdrew 2 and 4 but called them
"1 and 2"; 2a5055b2 fixed the numbering. Each change cost a plan version. **For the next
round:** a ruling that withdraws or corrects another quotes the earlier ruling's text, not its
number.

### 4.4 The push as the box user fails on this box

The first `do_spl_push_master`, run as the box owner's OS user as the seed says, failed
closed (the land-slot claim got `Invalid username or token`; nothing pushed): that user has
no push credential on this box. The re-run as the agent's own user landed. The box rule
(global CLAUDE.md, "run git as" the agent user on this box) wins over the seed's form here.

### 4.5 A planned round can wait on another class

The plan was signed and landed while 4.4 holds its rows. That is by design (the plan is ready
when the floor is met), but the round has no end date: its rows depend on perf rounds landing.

## 5. Input for the next refactor round

1. **Rows r21-01, -03, -04** as briefed, placed once the 4.4 count prints `floor-met`; each
   re-measures on its own sha. The holder has asked for the perf round's planner (msg
   7e372458).
2. **Plan section 7.1**, unchanged: issue-epic-close-probe main (after SPL-8203), the keep
   form in the no-literal-paths ratchet, the 8 SC2034 disables (after r20-08), the
   py-cleancode LONG shrink.
3. Section 4.1 as a rulebook amendment (3.1: the shallow check beside every count), and 4.3 as
   a holder-process note; for the holder to file.

Closes: SPL-8371
