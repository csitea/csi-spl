# Lane brief: R7 of {{KEY}} ({{PRIO}}): {{TITLE}}, {{SHA}} on review/{{BRANCH}} ({{AUTHOR}})

Issue: {{KEY}}
Issue-Role: shared
Kind: specs_and_docs
Priority: {{PRIORITY 1..5}}
Author: {{AUTHOR id@box}} ({{AUTHOR vendor}}), READY msg {{READY msg id}}
Head: {{SHA 40-hex}} (branch origin/review/{{BRANCH}})
Task: {{TASK}}

FRESH session, read-only. Review `git log -p origin/master..{{SHA}}`.

READ IN SLICES: the agy harness shows at most about 10 KB of a command's output
and cuts the middle. Read the code file by file, in slices that stay under that
(`git show <sha>:<file> | sed -n 1,150p`), or open the full output file it
names. Every changed line of the code must have been on your screen; name in
read: the line ranges you read of each changed file. The review line check
refuses an agy PASS when a changed code line stood only in a cut
(`MISSING SHOWN <file> lines <n>`): read those lines and run it again.

## The author's summary
{{the author's READY Author-Summary: block, all 5 lines as sent (spec 208 part 9)}}

## Scope
1. {{what the author lane's issue asks for, one numbered item each}}

## Whole test sets: from CI on the head, not on the box (SPL-9277)
Run on the box only the tests the change adds or touches, with their red
control on origin/master, and on a web UI change every `tests/e2e/` file the
line check selects (a green e2e job in CI does not stand for them). A whole
module suite or the database suite is a finished, green CI run on exactly
{{SHA}}. A CODE half leaves the e2e files and this run to its TESTS half:
1. First: `gh api 'repos/{owner}/{repo}/actions/workflows/10_ci-quality.yml/runs?head_sha={{SHA}}' --jq '.workflow_runs[] | "\(.id) \(.status) \(.conclusion)"'` (not `gh run list`: in gh 2.23 it has no commit filter); use a run that is there. A `Review-Base: behind, <reason>` line above says that the head lacks a test repair already on master: a job red only for that repair is not the change's own red, name it in the verdict. None: `git ls-remote origin review/{{BRANCH}}` must still print {{SHA}}; then start one, `gh workflow run 10_ci-quality.yml --ref review/{{BRANCH}} -f runner='"ubuntu-latest"' -f express_base=$(git merge-base origin/master {{SHA}})`. When the change touches csi-spl-orc, add `-f express_full=true`: the parts the change needs run their whole suites (without it the orc suite is only a mapped part, which is refused). `Unexpected inputs` (422): the head is older than that input, start it with `-f runner=...` alone.
2. Run the change's own tests meanwhile. Wait in the background: `cd csi-spl-orc && SHA={{SHA}} CI_WAIT_EVENTS=workflow_dispatch ./run -a do_ci_wait_sha`.
3. Cite each set in `ran:` as `CI <run id> job <job id>` (ids: `gh api --paginate 'repos/{owner}/{repo}/actions/runs/<run id>/jobs?per_page=100' --jq '.jobs[] | "\(.id) \(.name)"'`, not `gh run view --json jobs`: in gh 2.23 it gives only 30 jobs; one shard stands for all). The line check reads the run and refuses another sha and a red, cancelled or unfinished one. A red job is read like a red test: the change's own red is a FAIL.

## Verdict
First line `review: <you>@<box> <vendor> PASS|FAIL {{SHA}} ran: <tests you ran; CI <run id> job <job id>> | read: <outputs> | log: <you>@<box>:<your session log>`; for a FAIL list each defect as W<n> with file:line. Run `cd csi-spl-orc && REVIEW_LINE='<full verdict text>' ./run -a do_spl_review_line_check` and paste its output (must be OK). Send kind result on task {{TASK}} to {{AUTHOR id@box}}, cc the dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`). Then exit.

## Do NOT
Edit, commit or push; file or edit hub issues; post in any topic; start seats or lanes.

<!-- For the dispatch holder, not the seat: fill every {{...}}, save it as
dispatch/briefs/<slug>.md (a slug ending -r7 or -reviewer), then run
`cd csi-spl-orc && REVIEW_BRIEF=<that file> ./run -a do_spl_review_split`
(DRY_RUN=0 to write). The enqueue refuses an R7 seat whose brief has
no valid 5-line Author-Summary: block (spec 208 part 9) and names the
missing lines: answer the author's READY with them. A READY sent before
part 9 (its head has no spl-author-summary-check.func.sh) needs none,
nor does a seat with no author READY: its Author: line names no
`READY msg <id>`. A PRIO-01 change or one over 300 changed lines
becomes two briefs, CODE and TESTS, one queue row each (SPL-8408); a
smaller one stays one seat. rc 3: the head lacks a repair every head needs
(two-reviewer-split.md section 7). -->
