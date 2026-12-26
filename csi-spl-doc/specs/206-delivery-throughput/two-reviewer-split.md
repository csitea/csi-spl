# Two R7 seats for a PRIO-01 or large change (SPL-8408)

Part of spec 206 (delivery throughput), epic SPL-2398. Issue SPL-8408.

## 1. The owner's words

Owner HUM-10, 2026-12-18 10:53Z-10:54Z, relayed by c-001 (msgs 6b1086a7,
cf42dfd6, 5b7ea31d on task d50ef410; discussion 45c362c9):

- "yes, post the 2-reviewer rule as my order", asked "can we assign 2
  reviewers on 1 lane": PRIO-01 changes and changes over ~300 lines get TWO
  R7 reviewers at once, cross-vendor (agy -> grok -> claude; Kind secret:
  no agy), the work split: one reads and judges the CODE, the other runs
  and judges the TESTS, red controls included. GO on one PASS when the
  other has no FAIL; a FAIL from either sends it back. All other changes:
  one R7 reviewer, as now. Both seats fresh and single-use (amends
  SPL-8240).
- "and improve the qto prompts to implement it in the prompting next time
  when reviewers are instantiated".
- "create a new issue with prio-01 to codify as much as possible this
  change" -> SPL-8408.

"GO on one PASS when the other has no FAIL" is read as: the other seat's
line is in and it is no FAIL. One PASS while the other seat has not
reported waits, as check [10] of `do_spl_review_go` already did for any
second seat.

## 2. What is in code

| part | where | what it does |
|---|---|---|
| the brief template | `csi-spl-orc/src/bash/run/assets/spl-review-split/r7-brief-template.md` | the R7 brief the dispatch holder fills: `Priority:`, `Author:`, `Head: <sha> (branch origin/<b>)`, `Task:`, the scope and the verdict line |
| the split | `do_spl_review_split` (`csi-spl-orc/src/bash/run/spl-review-split.func.sh`) | reads the brief, counts the head's changed lines (insertions + deletions of merge-base(origin/master, head)..head). Priority 1 or over `REVIEW_SPLIT_LINES` (300): the brief becomes the CODE half and `<slug>-tests[-r7\|-reviewer].md` the TESTS half, each with `Review-Half:`, `Review-Pair:` and `Review-Vendor:` lines and the section `assets/spl-review-split/two-seat.md`; else one seat, the brief byte-identical. The vendors: the first two of agy -> grok -> claude, the author's skipped except claude, agy skipped on Kind secret or orchestration. It prints one `enqueue:` line per seat, and with `REVIEW_SPLIT_ASK` and `DRY_RUN=0` queues the CODE seat on that ask and the TESTS seat on a new ask (one row per ask) |
| the prompt | `spawn-agents/assets/seed-review-split.txt`, rendered by `spool_review_split_seed` (`spawn-agents/lib/review-scope.inc.sh`) | a brief with a `Review-Half:` line gets the split rule, its half filled in, right after the issue-scope rule, in every vendor's seed (`spawn-core.inc.sh`), a rotation's and a restart's, and in chain and task prompts (`spawn-chain-core.inc.sh`) |
| the GO | `_spl_review_go_pair_fail`, check [10] of `do_spl_review_go` | in a two-seat review, another reviewer's newest R7 line for the sha in any dispatch seat's spool (SPL-9349) that is a FAIL turns this PASS into a WAIT naming it; that seat's later PASS on the sha still sends the one GO. A one-seat review keeps today's rule |

How the holder runs it:

1. Fill the template, save it as `dispatch/briefs/<slug>.md`.
2. `cd csi-spl-orc && REVIEW_BRIEF=<that file> ./run -a do_spl_review_split`
   (a dry run: it says one seat or two, and why).
3. `REVIEW_BRIEF=<file> REVIEW_SPLIT_ASK=<ask> SPAWN_CLASS=<class> DRY_RUN=0 ./run -a do_spl_review_split`
   writes the halves and queues both rows; without `REVIEW_SPLIT_ASK` it
   writes them and prints the two `enqueue:` lines. A missing `SPAWN_CLASS`
   is refused before anything is written. A queue that fails after the
   write (rc 1, "the briefs are written, not queued") is re-run with the
   same three variables: the CODE half then queues its pair again, the same
   two rows (the TESTS ask id is a uuid5 of the R7 ask and the TESTS slug;
   both puts are idempotent). A dry run never queues.

## 3. Not in code yet

- The placer (`spl-spawn-place.func.sh`) and `do_spl_spawn_enqueue` do not
  split a review brief by themselves: the holder runs the action. Those two
  files belonged to the SPL-8367 lane while this lane ran; a hook there is a
  follow-up.
- The review line check still refuses a `ran:` with no test, so the CODE
  seat runs at least one test; the other brief-named tests go in `read:` as
  `NOT RUN <test>: TESTS half, <pair slug>` (check [12] reads that form; for
  e2e files see section 5).

## 4. Tests

- `csi-spl-orc/src/bash/tests/spl-review-split.tst.sh`: one seat at
  priority 3 and 10 lines, two seats at PRIO-01 (dry run and live), 301 vs
  300 lines, the vendors, not split twice, the head fetched, the queue rows.
- `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh` case 56: PASS + the other
  seat's FAIL holds, PASS + none holds, PASS + PASS GOes, a one-seat review
  keeps today's rule.
- `csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-review-scope.sh`
  case 6: the CODE and TESTS seeds of claude, grok and agy carry the split
  rule once, a one-seat review none.
- `csi-spl-orc/src/bash/tests/spl-review-line-check.tst.sh` case 24 and
  `spl-review-go.tst.sh` case 56b: section 5.
- `csi-spl-orc/src/bash/tests/spl-review-standing.tst.sh` case 7 (SPL-8830):
  the split counts as the F12 high-risk pair (spec 206 section 2.12 item 5).
  A CODE or TESTS half (`Review-Half:`) on a high-risk sha gets one seat,
  no `-p2` brief, pair row or queued row (`spl_review_split_half` in
  `spl-review-standing.func.sh`); before it, SPL-8761 had four R7 seats.

## 5. Who runs the e2e files of a web UI change (SPL-8794)

`do_spl_review_line_check` asks for every e2e file the pre-push map selects
for the sha. Until SPL-8794 it asked the CODE seat too, so a clean CODE PASS
was refused (rc 3) and `do_spl_review_go` held it (rc 8): a-658 on SPL-8658
(msg f594c62c), a-709 on SPL-8739.

1. **The CODE half may leave a selected file to the TESTS half.** Its `read:`
   says so per file: `NOT RUN tests/e2e/<file>: TESTS half, <pair slug>`; a
   comma list before the colon is fine. The check prints `E2E-HALF <file>`
   and passes. A file with no such entry is still `MISSING e2e`, rc 3.
2. **Who is the CODE half.** The reviewer's brief on this box
   (`<spool root>/<id>/lifetime/brief.md`, when it names the sha) decides:
   only `Review-Half: CODE`, with the line's slug as its `Review-Pair:`, may
   leave a file out. A one-seat brief or a TESTS half may not: rc 3. With no
   such brief here (another box, a reused id) the line's own word is taken,
   with a `NOTE`; point 4 still guards the GO.
3. **Everything else is unchanged in both halves.** `ran:` names at least one
   test, and a name in `ran:` that no command in the log ran is `MISSING`: a
   `NOT RUN` entry never excuses a run the line claims. Other brief-named
   tests are read by check [12], which already took the `NOT RUN` form.
4. **The GO proves that the pair together ran every selected file.** Check
   [10] of `do_spl_review_go` waits (rc 10) on a PASS that left e2e files
   out until another verified PASS for the same author and sha, one that left
   none out, is logged. That seat's own line check saw every selected file in
   its log. Each PASS that left files out is logged as `E2E-HALF <ts> <msg_id>
   <sha>`, so two CODE halves never prove each other. The TESTS PASS that
   comes second sends the GO. The FAIL rule and the wait for a second seat
   (section 2) are unchanged.

### 5.1 What the CODE seat was shown (SPL-9576)

The agy harness cuts the middle of a command output over about 10 KB
(`<truncated N of M bytes from the middle of the output>`) and names the file
that holds all of it. A reviewer who reads a large diff in one go and never
opens that file has not seen the middle. So `do_spl_review_line_check` asks it
for an agy PASS of a CODE half or a one-seat review:

1. The added code lines of the change set are compared with every tool output
   of the session. A line that stood in a cut and in no other output is
   `MISSING SHOWN <file> lines <n>`, exit 3. The reviewer reads those lines and
   runs the check again in the same session. How it reads them does not
   matter: a slice, the full output file, a `cat` of the file.
2. Not counted: tests, docs, generated files, locales, comments, lines without
   a word. What is a comment is read from the whole file at that sha, by its
   language (a CSS `*` rule and code after a `/* */` are code); in doubt a line
   is code. The brief, mail and the agent's own words are no tool output here.
3. A changed line that was never printed at all, cut or not, is a `NOTE`: a
   review of a rebase (range-diff), an e2e seat or a review that a rotation
   split has a reason for it. The holder judges it.
4. It fails open, always with a `WARN SHOWN`: a change set git cannot read, no
   full log, a log of an unknown form, a cut whose full text is gone, a log on
   another box, a failure of the check itself.
5. A TESTS half, a FAIL and the other vendors are not held to it.

**Read `transcript_full.jsonl`, never `transcript.jsonl`**: the short log
shortens every record over about 4 KB by itself (`<truncated N bytes>`), so it
shows cuts the reviewer never had. Measured 2026-12-25 on two boxes, the code
PASSes of 6 days: by the short log 176 of 216 sessions lacked 10 % or more of
the changed code lines, by the full log 21. The token counts of the sessions
fit the full log (2.7 characters per token, as for uncut outputs) and not the
short one (0.55). The rule refuses 18 of 295 of those sessions.

Tests: `spl-review-line-check-shown.tst.sh`.

## 6. Whole test sets come from CI (SPL-9277)

Owner HUM-10, t1 159bec58, msg a1fe6f51 (2026-12-23), asked where whole test
sets of a review should run: "A - In CI, on the reviewed commit. The reviewer
cites that run, and runs only the new tests on the box". It holds for a
one-seat review and for the TESTS half.

1. **On the box**: the tests the change adds or touches, each red control red
   on origin/master and green on head, and the e2e files the line check
   selects (`tests/e2e/ci-skip.txt` leaves files out of CI, so a green e2e job
   is not yet taken for them).
2. **From CI**: every whole module suite and the database suite, from a
   finished, green run of `10_ci-quality.yml` on exactly the reviewed sha.
3. **Who starts it**: the seat, as its first step, when the sha has no run
   yet (`gh api` with `head_sha=<sha>`: `gh run list` of gh 2.23 has no commit
   filter): `gh workflow run 10_ci-quality.yml --ref review/<branch>
   -f runner='"ubuntu-latest"'` (the self-hosted runners take this workflow at
   master only, so a branch run needs a hosted one), with
   `-f express_base=<merge-base>`. A change that touches `csi-spl-orc` adds
   `-f express_full=true` (SPL-9608; owner HUM-10, t1 159bec58, msg c8bebf2c):
   only the parts it needs run, each with its whole suite, so a shell change
   runs every shell test and no browser test. A head older than that input
   (`Unexpected inputs`, 422) is started with the runner alone: every part.
   The seat waits for it (`do_ci_wait_sha` with
   `CI_WAIT_EVENTS=workflow_dispatch`) while it runs the change's own tests.
4. **Cost**, one run each, 2026-12-23: with `express_base` 22 min of wall time
   and about 56 job-minutes (run 51440380437); every part, 28 min and about
   311 job-minutes (run 51359781157).
5. **The cite** is `CI <run id> job <job id>` in `ran:`.
   `do_spl_review_line_check` reads the run with `gh run view`: same sha, the
   run and the job (all its k/n shards) finished with success, and a job that
   runs a whole set. A mapped job (`orc: hermetic (mapped) ...`) is refused:
   it runs only the files its base selects, and the run does not show the
   base. Else `MISSING CI ...` naming the job, exit 3.
6. **What a cite does not do**: it excuses no test named in `ran:` that the
   log lacks and no selected e2e file. A `ran:` of cites alone passes only for
   a change that touches no test file. A line that cites nothing is checked as
   before.

Tests: `spl-review-line-check.tst.sh` case 27; `spl-review-split.tst.sh` case 13
(the texts).

## 7. A head that lacks a test repair every head needs (SPL-9501)

A test that breaks by itself (a date, a changed runner) turns the CI run of
every head without its repair red, and `do_spl_review_line_check` refuses a
job cited from a red run. On 2026-12-25 four review runs were red that way
(repair cf46d18cbe, SPL-9489). So `do_spl_review_split` refuses such a head
before a seat is written or queued.

**How the holder adds a repair**: when a test is found that breaks every head
by itself, and its repair is on master, add one line to
`<spool root>/dispatch/review-base-needs`:

    <40-hex sha of the repair on master> <reason, in a few words>

`#` lines and empty lines are skipped; no file, no rule. List only a repair
that every head needs, never any test-only commit: 87 of 692 commits of
12-18 to 12-24 changed only test files, nearly all harmless to an older head.
Delete a line when no open head is older than its repair.

What the split does with it, for one seat, two seats and the re-queue of a
brief split before:

1. A listed sha that is on origin/master and is neither an ancestor of the
   head nor in it by patch-id: one line with the short sha, its subject and
   the reason, rc 3, nothing written, nothing queued. A dry run says the same.
2. The way out: rebase the branch on origin/master (the author, or a rebase
   lane when the author has exited), then a fresh head and a fresh brief.
3. `REVIEW_SPLIT_BASE_OK=<reason>` goes on anyway: the reason is printed and
   written into the brief (both halves) as `Review-Base: behind, <reason>`. A
   re-run of a failed queue needs it again.
4. On doubt it goes on with one `WARN` that names the cause: a malformed line,
   a sha that is not on origin/master here (it is fetched once), an unreadable
   list, head or origin/master, or a merge commit (no patch-id).

Tests: `spl-review-split.tst.sh` cases 14 to 18.
