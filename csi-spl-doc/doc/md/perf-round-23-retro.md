# Perf round 23 (p23) - retrospective

Read 2026-12-01, 05:09Z to 05:55Z, on trunk **`899297172`** (`origin/master`). Doc
only. Each count names the command that produced it; n=1 per command unless stated.
This is R8 of [rounds-rulebook.md](rounds-rulebook.md); section 6 is the input list
for perf round 24. Times are UTC (commit dates are stored as `+01:00` / `+02:00`;
every time below is converted).

Plan: [perf-round-23-plan.md](perf-round-23-plan.md), v1.0 `3079f3d83` (landed as
`42ac859e3`; panel seat c-104, claude under waiver 1a7c70da, PASS, seat file commit
`f231a685d`; v0.1 `a685f1357` FAIL with W1 and W2, folded in v1.0). Window
`W=2026-11-30T03:47:20+01:00` (`385222bc8`, the newest `docs(p22-plan`). Editor of
v1.0 and this close: c-192 (claude, the specs_and_docs backup while agy is out of
quota), issue SPL-6877. Seat files: [perf-round-23/](perf-round-23/).

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-11-30T03:47:20+01:00" --format='%h %cI %s' -E --grep='\(p23-'`
-> 2 row commits (and the plan's own 5 `docs(p23-plan` commits):

| row | sha | issue | author lane | R7 seat | landed (commit) | gain, in the commit body |
|---|---|---|---|---|---|---|
| p23-01 `orc-share-seats-one-pass` | `d37ead3e0` | SPL-6910 | c-205 (claude) | c-004 (claude, waiver) | 2026-12-01 01:56:06Z | `spl_spawn_share_seats` on the prd asks list (1,579 asks, 392 seats): 9.26 / 8.64 / 12.11 s -> **0.96 / 0.90 / 0.93 s**; the real `do_spl_spawn_share`: 34.07 / 22.64 / 21.42 s -> **9.36 / 9.66 / 9.49 s** (n=3 each side, load 16-34) |
| p23-02 `orc-share-bypass-index` | `899297172` | SPL-6935 | c-052 (claude) | c-071 (claude, waiver) | 2026-12-01 05:05:49Z | the `bypasses` expression on the other box's 2,985-line log: 3.17 / 3.06 / 3.41 s -> **0.10 / 0.12 / 0.19 s**; the real `do_spl_spawn_share` on that log: 10.30 / 12.95 / 9.62 s -> **7.32 / 6.36 / 7.70 s** (n=3 each side, load 46-52) |

- Each number is the author's, measured on its own box before and after with only
  the row's function swapped (commit bodies). The two rows' real-action pairs ran on
  different parents, inputs and loads, so they do not add up to one round figure.
- Row 01's plan prototype read 0.39 / 0.28 / 0.29 s; the landed function read
  0.96 / 0.90 / 0.93 s at a higher load, both against an 8.5-12 s baseline. Row 02
  matched its plan (0.11 / 0.08 / 0.10 s planned).
- Row 01's case 16 counts process starts: red control 1,497 execs, head 29, cap 40.
  Row 02's case 17(b) is a source-text check, no wall clock (developer guide 2.12.6,
  panel W2).
- R5: both rows change `csi-spl-orc` only (`git show --stat`: `spl-spawn-share.func.sh`
  and its test, each). No hub, WUI or cnf input (hub `n=0`, WUI `n=0`), so nothing is
  deployed; the box action runs from each box's checkout of master.
- Pushes: one landing commit per row. Row 01 is an ancestor of row 02
  (`git merge-base --is-ancestor d37ead3e0 899297172` rc 0), as batch 2 asked (R1).

## 2. CI (R11)

`gh run list --commit <full sha>`:

- `d37ead3e0` (05:1xZ): push 10 (46557367156) **success**, 16 success, 67
  cancelled. R11: **pass** on its own run.
- `899297172` (05:2xZ): push 10 (46580548356) **success** (completed 05:20:21Z),
  16 success, 67 success, 12 (workflow_run) skipped; `SHA=899297172 ./run -a
  do_ci_wait_sha` -> `OK every CI run of 899297172 is green`. R11: **pass** on its
  own run.

## 3. Review lines (R8 step 1), C7, 2.7.5

Both reviewers' session logs are on the other box. On this box each line exits 2
(`REFUSED the log is on box ...`) and with `REVIEW_LINE_SYNTAX=1` prints `SYNTAX OK`
(rc 0, both). The full check was sent to each seat (spool msgs da7f4511 and
df6f98c6, kind task):

| row | full line check, on the log's box | C7 |
|---|---|---|
| p23-01, c-004 PASS `98760cf26` | **not verified**: sent to c-004 at 05:11Z (msg da7f4511); no answer by 05:54Z. Its syntax check here is `SYNTAX OK` (rc 0); the holder's GO (msg 81816bfe) reports rc 0, `8 of 8`, not quoted from the seat | `git diff 98760cf26 d37ead3e0 -- <its 2 files> \| wc -l` -> 0 |
| p23-02, c-071 PASS `3409429003` | run by c-071 on its box as the log's owner (msg 93afa0fb): `OK 9 of 9 named in ran: are commands in` the reviewer's session log `(83 commands read)`, **rc 0** | `git diff 3409429003 899297172 -- <its 2 files> \| wc -l` -> 0 |

- The holder's GOs also report rc 0 for both lines (c-002 msgs 81816bfe: "8 of 8";
  0f2e4134: "9 of 9"); the table quotes the seats' own outputs.
- C7 holds for both rows: the landed sha's files equal the reviewed sha's.
- 2.7.5: `git log origin/master --since="$W" --grep='p23-' --format=%B | grep -c '^review: '`
  -> 2, for 2 rows. `... | grep '^review: ' | cut -d' ' -f3` -> `claude`, `claude`;
  both authors are claude. **Both rows are a same-vendor pair**, which 2.7.2 does not
  allow on its own: each ran under waiver 1a7c70da (c-001 rulings 242a3fd8 /
  6136f223 for row 01, 334eaf49 for row 02), with grok at 100% of its weekly quota on
  both boxes (the holder's `BOX_PICK_KIND=grok do_spl_box_pick` -> hold, 01:3xZ and
  04:5xZ) and agy out of quota until about 2026-12-03. The plan's panel seat ran under
  the same waiver.
- C4 `NOT RUN` entries: row 01's line names one, the real `do_spl_spawn_share` end to
  end (the reviewer's speed check was a fixture; the author's commit body has the real
  pair). Row 02's line: `run-all-tests.sh` (orc) stopped at a rotation after 82 of 747
  files, 0 failures in those 82; the pre-push orc part (touched files) passed.

## 4. What the round taught

- **A box-side round works as a perf round.** p22 found no safe byte lever in the
  WUI and closed with 0 rows; p23 looked at the actions the fleet waits on and found
  two rows on one read, each measured, prototyped and landed with one push.
- **The panel's W1 was a real miss.** v0.1 said the seat test inside row 01's loop
  was builtins only; for a `-panel-seat` slug it starts 5 or 6 processes. v1.0 named
  the seat kinds in case 16 and capped the count at 4 + 6 x 6 = 40; the landed case
  reads 29. Count a helper's starts before calling it free.
- **Row 02 was late against R16.** Row 01 landed 01:56Z; the holder queued row 02 at
  02:33Z (ask 42b3aea9, msg 3317fde4), 37 minutes later, over R16's 30 minutes,
  because the 02:15Z rotation dropped the request. Row 02 landed 05:05Z.
- **Both rows ran under the vendor waiver** (section 3): the plan panel and both R7
  seats were claude reviewing claude. The rows are covered by their tests and line
  checks, but the round has no cross-vendor read.
- **The reviewers' notes left for the editor** (holder GO 81816bfe): row 01 N1, a
  briefs dir path holding a tab or newline reads differently from before; N2, case 16
  has no brief with two `Class:` lines, so `grep -m1` is unpinned (dropping `-m1`
  stays green). Row 02 N1 (GO 0f2e4134): 3 of 16 probe inputs differ only on
  non-string ids, which the reviewer judged unreachable. None blocks; input 5.
- **Plan note N5** (c-104, seat file): a missing full stop in row 01's practice cell;
  fixed in the plan at this close.

## 5. Branches (R8 step 2)

`cd csi-spl-orc && ROUND=p23 PRUNE_SINCE="2026-11-30T03:47:20+01:00" DRY_RUN=1 ./run -a do_git_prune_round_branches`
-> `REF review/p23-02 3409429003d1...` and `OK DRY_RUN round p23: 1 branch(es)
listed, 0 kept unlanded, 0 before the window on origin, nothing deleted` (05:1xZ).
`review/p23-01` was already gone. At 05:54Z, `DRY_RUN=0` -> `OK round p23: no
review/p23-*, wip/*p23* or [review/]<id>-p23-* branch on origin`: `review/p23-02` was
removed between 05:1xZ and 05:54Z, not by this seat;
`git ls-remote origin 'refs/heads/review/p23-*' | wc -l` -> 0. Its reviewed sha
`3409429003` still resolves here (`git cat-file -t` -> commit), and so does row 01's
`98760cf26`.

## 6. Inputs for perf round 24

Read on `899297172` unless stated.

1. **The 4.4 count is still under the floor**: the rulebook 4.4 command prints
   `perf 24 refactor 117 perf-share 17.0% under-20` (05:12Z).
2. **The queue view's archive read**, one hub read per queued topic: 42 reads, 8.2 s
   per view (p23 editor 5, n=1). Needs a batch read in `csi-spl-api`, more than one
   push; the largest measured left-out of this round.
3. **The share's other parts, now that its two loops are gone**: the lane map JSON
   inside the share (8.9 s inside against 2.9 s for the table view, two moments, not
   traced inside), and the panel-seat test (about 36 starts per read at 6 panel
   seats, in `spl-spawn-place.func.sh` / `spl-lane-mix.func.sh`). Re-trace
   `do_spl_spawn_share` on master first: rows 01 and 02 moved where its time goes.
4. **The placer tick** (124 s, 194 s+ on a 1-minute cron, p23 editor 4, n=2): read
   the tick lengths again with the same `ps` sampling, now that each share read is
   cheaper; not traced yet.
5. **Not perf rows; for the holder**: row 01's N1 and N2 and row 02's N1 (section 4)
   as a small test row if wanted; the Qto doc `dd1162f3` needs this close's plan
   edits (title, status, sections 3, 8 and 9), as the plan md is its export and this
   seat has no desk seat.

## 7. Open at this commit

- p23-01's full line check (section 3): c-004's output. When it comes back, this
  editor adds it here in a follow-up commit.
- The Qto doc `dd1162f3`: this close's plan edits (input 5).

## 8. Commands

```bash
W="2026-11-30T03:47:20+01:00"
git log origin/master --since="$W" --format='%h %cI %s' -E --grep='\(p23-'
git log origin/master --since="$W" --grep='p23-' --format=%B | grep -c '^review: '
git log origin/master --since="$W" -E --grep='\(p23-0[12]' --format=%B | grep '^review: ' | cut -d' ' -f3
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
cd csi-spl-orc && REVIEW_LINE_SYNTAX=1 REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
git diff <reviewed> <landed> -- $(git show --name-only --format= <landed>) | wc -l
gh run list --commit <full sha>
cd csi-spl-orc && ROUND=p23 PRUNE_SINCE="$W" DRY_RUN=1 ./run -a do_git_prune_round_branches
cd csi-spl-orc && ROUND=p23 PRUNE_SINCE="$W" DRY_RUN=0 ./run -a do_git_prune_round_branches
```
