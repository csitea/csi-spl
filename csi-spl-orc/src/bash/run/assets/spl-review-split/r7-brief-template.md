# Lane brief: R7 of {{KEY}} ({{PRIO}}): {{TITLE}}, {{SHA}} on review/{{BRANCH}} ({{AUTHOR}})

Issue: {{KEY}}
Issue-Role: shared
Kind: specs_and_docs
Priority: {{PRIORITY 1..5}}
Author: {{AUTHOR id@box}} ({{AUTHOR vendor}})
Head: {{SHA 40-hex}} (branch origin/review/{{BRANCH}})
Task: {{TASK}}

FRESH session, read-only. Review `git log -p origin/master..{{SHA}}`.

## Scope
1. {{what the author lane's issue asks for, one numbered item each}}

## Verdict
First line `review: <you>@<box> <vendor> PASS|FAIL {{SHA}} ran: <tests you ran> | read: <outputs> | log: <you>@<box>:<your session log>`; for a FAIL list each defect as W<n> with file:line. Run `cd csi-spl-orc && REVIEW_LINE='<full verdict text>' ./run -a do_spl_review_line_check` and paste its output (must be OK). Send kind result on task {{TASK}} to {{AUTHOR id@box}}, cc the dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`). Then exit.

## Do NOT
Edit, commit or push; file or edit hub issues; post in any topic; start seats or lanes.

<!-- For the dispatch holder, not the seat: fill every {{...}}, save it as
dispatch/briefs/<slug>.md (a slug ending -r7 or -reviewer), then run
`cd csi-spl-orc && REVIEW_BRIEF=<that file> ./run -a do_spl_review_split`
(DRY_RUN=0 to write). A PRIO-01 change or one over 300 changed lines
becomes two briefs, CODE and TESTS, one queue row each (SPL-8408); a
smaller one stays one seat. -->
