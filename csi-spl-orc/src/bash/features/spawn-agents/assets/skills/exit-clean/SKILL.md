---
name: exit-clean
description: >
  Cleanly finish THIS agent: land the finished work, send the handoff report,
  schedule the deferred tmux window close, then /exit with status 0. Use when
  the user runs /exit-clean, says "exit clean", "I'm done" or "close this window".
---

# /exit-clean — finish this agent cleanly

> Generated from qto doc `e8a4ee71-3318-4e0f-913e-3bdc66af00c2`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Order is hard: **commit and push the finished work → report → schedule the
window close → end the turn (the caller then sends `/exit`, status 0)**. Never force-kill the agent CLI, never
close the window before `/exit`.

<a id="ws-doc-921bdcc3-dd7d-4599-86a0-cb2a95727956"></a>
## 0. When

A lane runs this only after the reviewer's verdict: a spool message on its
task whose body starts with `ACCEPTED`, from the dispatch holder or its
spawner; or after it has pushed its `review/` or `wip/` branch and sent
READY (owner 67117faf, SPL-8535); or a human typing `/exit-clean`. Its own
"done" is not that: send the result, then stay idle and answer send-backs. A lane that retired before the
verdict made the ACCEPTED bounce ("retired on this machine less than 24 h
ago", c-878 and a-884, 2026-10-10). Every kind, mistral (vibe,
`~/.vibe/skills`) included.

Section 0 is enforced, not only stated (m-930 retired after a REJECT,
2026-10-10). Before anything else, with any argument except `--rebirth` and
`report-only` (they neither close nor retire), run the gate:

```bash
bash {{HARNESS_DIR}}/scripts/kill-your-self-report.sh --gate
```

It exits 0 on an ACCEPTED from the dispatch holder or your spawner that is
newer than every REJECT / SEND-BACK in your spool `inbox` and `archive`, on
a READY that `li_ready_pushed` accepts when there is no ACCEPTED (SPL-8535),
and for a role seat (the rotation). For a read-only R7 review lane whose outbox
holds a sent `review: ... PASS <sha>` verdict (with no newer `REJECT` /
`SEND-BACK`), `--gate` also exits 0 once the reviewed sha has landed on
`origin/master` (or its `review/` branch was deleted on `origin` and its
`Issue:` is `done`), so the reviewer does not wait indefinitely for `ACCEPTED`
(SPL-8241). A review seat whose brief has a line that starts with `ACCEPTED IN
ADVANCE` (owner order, SPL-8240) passes once its own verdict line
(`review: <its id>[@<box>] <vendor> PASS|FAIL <40-hex sha>`) is in its outbox,
sent to another agent, with no newer `REJECT` / `SEND-BACK`; a coding lane
whose brief quotes those words still needs a real ACCEPTED. If it exits 3: stop. Land, report, close and retire nothing; the
one line it printed names the missing ACCEPTED or the newer REJECT. Fix what a
REJECT asks, send your result, stay idle.
Only when a human typed `/exit-clean` in your pane as their own turn (never a
spool message, a poke or your own decision), prefix the gate and the
`--reporter` call with `EXIT_CLEAN_BY=human EXIT_CLEAN_REASON="<what they typed>"`;
each use is logged in `{{SPOOL_ROOT}}/exit-override.log` for the dispatcher.
The report send's `--reporter` runs the same gate, so a refused lane has no
recipient.

After the ACCEPTED or that READY the same gate checks your issue (the `YOUR ISSUE` key of
your seed): it refuses while no commit on origin/<trunk> cites the key and the
issue has no end reason, and when those commits change behaviour with no
`csi-spl-doc/` change and no `Docs: none (<why>)` line. Its line names the
fix: land the commit or the doc change, or end the issue with
`LANE_ISSUE_OP=end ./run -a do_spl_lane_issue`
(`csi-spl-doc/doc/md/lane-issue-and-docs.md`). `--rebirth` and `report-only` send with `--reporter --no-gate`.

<a id="ws-doc-1602bf98-1ca6-4266-a4ff-fe850c1d53c7"></a>
## 1. Land the work

Start with the read-only discovery: your id, unread spool mail, what git
holds unpushed, and the spec tasks.md files to tick. It changes nothing.

```bash
bash {{HARNESS_DIR}}/scripts/kill-your-self-report.sh
```

A read-only (or ACCEPTED IN ADVANCE) review lane skips the `tasks.md` scan and is not expected to have
a commit of its own on `origin/<trunk>` (SPL-8241).

Everything finished is committed with explicit pathspecs and on the trunk
(fetch, rebase, push, then confirm with `git merge-base --is-ancestor HEAD
origin/<trunk>`). Tick the spec's `tasks.md` in the same commit as the work.
Work that is not finished is named in the report, never silently dropped.

Then mark your lane done in the fleet-wide lane map, so no other machine's
scope check still reads you as owning your files:

```bash
bash {{HARNESS_DIR}}/scripts/lane-map.sh done --agent <YOUR-AGENT-ID>
```

A role seat (c-001..c-003, the ids in the dispatch lease) runs it too: it
prints one INFO line and changes nothing, because the rotation successor keeps
the same id and so the lane.

Exit 6 with `INFO no hub lane row of <ID> on <box>: nothing to close` is done
too: the lane never had a row (a review-only lane whose task names no
discussion), so there is nothing to close. Do not retry it with `--topic`: a
done closes a row, it never mints one (SPL-5344).

<a id="ws-doc-81e59222-9f9c-44be-a3c5-813747d4a03b"></a>
## 2. Report

Send the summary to your named reporter (the one your brief or seed says to
report to; `{{ORCHESTRATOR_ID}}` only when none is named): what landed (shas),
what is open, and anything another lane must act on. The result is <= 800
chars + a path: the sha(s), the one-line outcome and the numbers, with the full
detail in a file. The detail file is never empty: an unreadable `--detail` is
refused, and an empty one gets the outcome, numbers and sha(s).

```bash
bash {{HARNESS_DIR}}/scripts/kill-your-self-report.sh --result --outcome "<one line>" --sha <sha> --numbers "<n, before -> after>" --detail <detail-file> > <summary-file>
```

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/spool-send.sh --from <YOUR-ID> --to "$(bash {{HARNESS_DIR}}/scripts/kill-your-self-report.sh --reporter)" --kind result --task <ACCEPTED-TASK-ID> --body-file <summary-file>
```

`--reporter` prints your named reporter: a `Spawner:` / `Reporter:` /
`Report to:` line in your brief naming an id, else the live dispatch lease
holder when your brief's report line names "the (CURRENT) dispatch lease
holder" (a failed lease read falls through), else the spawner your seed names,
else your registry row's requester, else `{{ORCHESTRATOR_ID}}` (stderr says
which).
`REPORT_TO=<id>` overrides it when your brief names a reporter in prose. The
`--body-file` is the summary `--result` printed, never the detail file.
`<ACCEPTED-TASK-ID>` is the `task_id` of the ACCEPTED message you just
received (`spool recv`), so the report lands in the topic of whoever accepted
you; with no ACCEPTED (a READY, a human or the rotation ran this), your brief's task.

<a id="ws-doc-f38cfc05-478f-4edf-88ab-7c2c4187014e"></a>
## 3. Schedule the window close, then exit

First stop every background shell or job you started that still runs (on
claude: TaskStop on each; the footer must no longer read `N shell(s)`). A
watch left running keeps the session open after /exit-clean (c-585, c-602,
c-623, 2026-10-08/09).

Pass YOUR OWN id; the helper refuses any window that does not carry it.
Run it with NO outer `sudo`: `--defer` also needs your own pane
(`$CLE_TMUX_PANE` ...), which sudo strips, and without it the helper refuses
and closes nothing (an id alone may name your rotation successor's window).
`--retire` then retires the id once the window is gone (specs/061 3.6): your
spool dir, registry row and identity record move aside, so the number can be
handed out again after a 24 h quarantine. A role id (001-003) is never retired.
The retire then LISTS your worktree, branch, /tmp scratch and /var/tmp
leftovers in the box's workdir table (`$SPOOL_ROOT/workdirs.tsv`) instead of
removing them: a fix after the push still finds them. The disk sweep removes
them after 24 h (6 h when the disk is critical), a worktree only when clean.
Any harness, no step of yours.

```bash
bash {{HARNESS_DIR}}/scripts/tmux-close-window.sh --agent <YOUR-AGENT-ID> --defer --retire
```

It writes `lifetime/done` in your spool dir first, while you still run, so
the watchdog reads your exit as finished, never as a crash to restart.

With `--rebirth` (the 1 h rebirth, specs/102): land what is green, write your
notes, then mark the rebirth instead of closing. The window stays open, the id
is not retired, and the watchdog restarts you with your handoff. Run it from
your own pane, never under an outer `sudo`: a detached closer then types
`/exit` into that pane once you sit idle at an empty prompt (any harness).

```bash
bash {{HARNESS_DIR}}/scripts/tmux-close-window.sh --agent <YOUR-AGENT-ID> --rebirth
```

Then end your turn: your last message is the one-line report, nothing after it.

`/exit` is a built-in CLI command, not a tool: you cannot run it, and asking
the human to type it is wrong. The `--defer` closer types `/exit` into your
pane once you sit idle at an empty prompt (any harness), and kills the window
and retires the id at its timeout if you never leave. Whoever invoked `/exit-clean` ends the session
once your turn is over: the hourly rotation's RETIRE step sends
`/exit-clean no-close` and types `/exit` into this pane when it reads idle
(it closes the window itself: a retiring session whose successor carries the
same id never schedules the close above), and the
deferred close kills the window after its timeout. The closer runs detached,
so a harness ending your command (agy) does not stop it.

<a id="ws-doc-1ea4a3ad-0ad3-44df-acf5-5ed38b8a4904"></a>
## 4. Arguments

| arg | behaviour |
|---|---|
| (none) | sections 1-3, then `/exit` |
| `report-only` | sections 1-2; do not exit, do not close |
| `no-close` | `/exit` without scheduling the window close |
| `--rebirth` | sections 1-2, then the `--rebirth` marker (section 3), then `/exit`; no close, no retire |
