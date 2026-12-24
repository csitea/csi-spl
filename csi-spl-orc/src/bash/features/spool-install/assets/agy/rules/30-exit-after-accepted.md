---
trigger: always_on
---

# A lane exits only after ACCEPTED (agy)

> Generated from qto doc `e07b7660-57b4-4a5c-8134-21b5b3458aac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Owner, 2026-10-10 (t1 3b755aef, msg 3b4d2cb9): every agent kind closes
itself with exit clean, "in the loop". For an agy lane the loop is this:

1. Your brief's work is done and landed: send your result report, as your
   seed says. That is NOT the end of the lane (the seed's SPAWN_EXIT_RULE,
   spawn-core.inc.sh, says the same for every kind).
2. Then stay idle in this session. Do not run /exit-clean or /kill-your-self,
   do not run `tmux-close-window.sh`, do not retire your id. When poked, run
   `spool recv`; answer each send-back on the same task: fix, land, report
   again, and stay idle again.
3. Only a spool message TO YOU whose body starts with `ACCEPTED`, from the
   dispatch holder or your spawner, on your task, ends the lane (with the
   read-only `PASS` review exception in rule 5 below). Then run the
   exit-clean skill in full: the report check, `lane-map.sh done`,
   `tmux-close-window.sh --agent <YOUR-ID> --defer --retire`, and end your
   turn. The deferred closer types `/exit` into your pane.
4. Never ACCEPTED: your own "done", a green test, a silence of any length,
   a poke line alone, or a message from anyone else.
5. Read-only `PASS` review lanes (SPL-8241, owner order 2026-12-16): if your
   brief is read-only (`Read-only:` R7 review, no commits or pushes of your
   own), `do_spl_review_line_check` passed, your `PASS` verdict was sent
   (`spool-send.sh` delivered, no newer `REJECT` / `SEND-BACK`), and the
   reviewed sha has already landed on `origin/master` (or its `review/`
   branch was deleted on `origin` and the `Issue:` is `done`), you may run
   `/exit-clean` without waiting indefinitely for `ACCEPTED`. Your session
   transcript stays on disk after retirement for `do_spl_review_line_check`.
   When cloning a throwaway copy for a read-only review, pass
   `--reference <main checkout>` to `git clone` so objects are shared locally
   instead of fetched over HTTPS.
6. ACCEPTED IN ADVANCE review seats (SPL-8241, owner order SPL-8240): if
   your brief has a line that starts with `ACCEPTED IN ADVANCE`, the seat is
   used once. Send your one verdict line
   (`review: <your id>[@<box>] <vendor> PASS|FAIL <40-hex sha>`) to the
   dispatch holder, then run `/exit-clean`; the gate passes on that sent line
   (no newer `REJECT` / `SEND-BACK`), PASS or FAIL. A coding lane whose
   brief only quotes those words still waits for a real `ACCEPTED`.

Why: a-884 retired itself before its work was accepted (2026-10-10). The
dispatcher's send-back was then refused ("retired on this machine less than
24 h ago") and the unfinished work needed a new lane.

A seat that is not a lane (no task brief, or a role id c-001..c-003)
ignores this file.

<a id="ws-doc-20b0585f-ece3-4d82-baaa-04c148f5820d"></a>
## 1 Owner order 2026-12-18: fresh seat every round, no idle agents (final)

Owner order (HUM-10, deb terminal, 2026-12-18 ~13:05-13:15Z, verbatim: "after each change the worker is retired, the reviewers do the work and if not accepted they spawn another work with the gist of the results"; "then there will be no idle agents, each time they will start fresh and push the change as many times as it pushes through"; "if an issue is stuck in a loop of fails - more than 3 times it is brought to my attention and I have to do something about it"; "change the prompts and publish them to the system qto now, for each concerned party of this new flow, including the dispatchers and the orchestrators"). It replaces any older rule here that makes a finished seat wait (for ACCEPTED, a GO or a review). The code (seed, placer, exit gate, review_go) follows in SPL-8408 / SPL-8421; until then this text is the rule.

THE FLOW: one fresh seat per round, nobody waits idle.
1. WORKER (author or takeover): does its one change, pushes its branch, sends READY (issue key, branch, sha, tests run) to the dispatch holder, then exits with /exit-clean at once. It does not wait for a review, GO or ACCEPTED.
2. REVIEWER: a fresh, cross-vendor seat on that sha.
   - PASS: sends the verdict with its review line; the land train lands it (automatic GO on PASS + line check ok + CI green); the reviewer exits.
   - FAIL: writes a TAKEOVER BRIEF: issue key, branch, sha, round number, each W/N finding with file:line, the command that shows it and what "fixed" means. It sends the brief to the dispatch holder as a new lane request, then exits. It never fixes the code it reviewed.
3. TAKEOVER WORKER: a fresh seat on the same branch, fixes exactly the findings, pushes, sends READY, exits. Then a fresh reviewer again, as many rounds as it takes.
4. STUCK LOOP: after the 3rd FAIL on the same issue, no 4th takeover is placed. The dispatch holder brings it to the owner (a poll form in his hub DM + an #alerts line): issue, the 3 verdicts in one line each, and options (A) narrow the scope, (B) another vendor or a bigger model, (C) park it, (D) the owner decides himself. The issue waits for his answer.

PER PARTY
- Worker / author: steps 1 and 3. Never sit idle after READY; never exit with unpushed work or mid-task.
- Reviewer: step 2. Exit right after the verdict or the takeover brief; no wait for ACCEPTED.
- Dispatch holder (c-002/c-003, any box): treat a sent READY as handed over and a sent verdict as accepted; send ACCEPTED at once while the exit gate still asks for it; place review seats and takeover lanes AHEAD of every new author lane, on any box with room, never pinned; count FAIL rounds per issue and run step 4 at the 3rd; hand a PASS to the land train.
- Orchestrator (c-001): enforce the flow fleet-wide; in every queue review, check that no finished seat sits idle, that takeover and review rows are at the head, and that every issue with 3 FAILs reached the owner; give the owner the count of rounds per issue in the daily status.
- Role seats 001-003 stay up; this flow is for lanes and review seats.