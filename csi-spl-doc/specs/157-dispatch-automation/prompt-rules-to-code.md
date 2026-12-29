# Prompt rules to code: the jobs, and the proof a deletion needs

**Issue**: SPL-9979 · **Epic**: SPL-2364 · **Spec**: [157 dispatch automation](spec.md) · **Status**: v1.0, 2026-12-29, written anew after two review FAILs, four spots corrected after a third · **Tree read**: `651e3f8a6d` · **Docs only**: this page changes no prompt, rule or code.

The owner, HUM-10, asked in t1 75e345ae (msgs 57f227b2 and d54573c7, as the first list quotes them) that the orchestrator and dispatcher logic held in prompts become code, because agents with too many gates drop them. A first list of 468 rule statements (`git show 582aa871e6d2:csi-spl-doc/specs/157-dispatch-automation/prompt-rules-inventory.md`) failed review twice: rows said "its text can go now" while code held only a part. **This page claims for no prompt text that it can go.** It names the jobs, and the proof each job brings in its own review before it deletes a text.

Short names: P06, P20, P29 = the global CLAUDE.md parts `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/{06,20,29}-*.md`; P2H = the 2-hourly orch prompt (Qto doc `be6e6b23`), as delivered to the orchestrator 2026-12-29T10:13Z (body line); RBO, RBD, GD, FR, FRI = `runbook-orchestrator.md`, `runbook-dispatcher.md`, `guide-how-to-be-a-dispatcher.md`, `SPEC-spool-fleet-roles.md`, `fleet-rules-index.md` in `csi-spl-doc/doc/md/`; TPL = `csi-spl-orc/src/bash/features/dispatch/brief-dispatcher.tpl.md`; S157 = this spec's `spec.md`; ORS, RL = `spl-orch-rotate.func.sh`, `spl-rotate-lib.func.sh` in `csi-spl-orc/src/bash/run/`. A prompt held in Qto is changed in its Qto doc, then exported (`cd csi-spl-orc && ./run -a do_spl_doctree_export_md`).

## 1. The rule for deleting a prompt text

A job may delete a prompt text only when its own review sees all four of these:

1. **The code line**: file and line of the code that does what the text asks, on the sha under review.
2. **A test that fails without it**: the test named, its red output with the code line removed, its green output with it.
3. **Every copy of the text**: each file and line that states the rule (prompts, Qto docs, runbooks, seeds, handoff generators, the global CLAUDE.md parts), each deleted or shortened in the same change. A copy left behind keeps the old rule alive.
4. **Every box it runs on**: the code runs where the text was read: the cron or manifest row (`csi-spl-orc/cnf/box-crons/box-crons.manifest`) or the switch, and its state on each box that reads the text. Code on the tree that no box runs holds nothing.

A part of the rule that no code holds stays in the prompt, or is written shorter, naming what the code now does. "Partly held" is never a reason to delete. A grep proves code is on the tree, not that it runs, and not that it does the whole rule.

## 2. The jobs

Each job lands alone, at most about 200 changed lines, with its red test. "Old J" numbers are those of the first list's section 6; spec 157 section 4.19 has its own J1-J16 (the job intake, SPL-9977), which are other jobs. Issue states read 2026-12-29 with `ISSUE_REF=<key> ./run -a do_spl_issue_status`; no commit on `origin/master` cites any key below (`git log origin/master --since=2026-12-28 --format=%s | grep -cE 'SPL-99(8[6-8]|9[2-9])'` -> 0).

### 2.1 SPL-9986: a brief reaches every box without a hand copy (old J1)
- **Rule**: a row queued with a brief written on another box is placed without anyone copying the file.
- **Case**: 2026-12-29, the orchestrator handoff of 05:05Z: `grep -c 'BRIEF COPY'` on it -> 5 notes from the dispatch holder, `grep -c 'sha256 read back'` -> 8 hand copies.
- **Copies**: RBO:360-363, RBO:502, GD:194-197.
- **State**: wip. `spl_spawn_brief_fetch` (`spl-spawn-brief-fetch.func.sh`) fetches a row's hub blob; why it did not cover those rows is not known.

### 2.2 SPL-9987: a finished job is accepted and its agent closed by a program (old J2)
- **Rule**: after ACCEPTED the window is closed and the id retired after 3 minutes, also for a lane on another box; no finished seat sits idle.
- **Case**: S157:414, the known limit: `do_spl_accepted_close` judges only lanes on the lease holder's box. The issue itself (filed 2026-12-29): finished agents waited to be closed by hand.
- **Copies**: RBO:91, RBO:199-200, FR:73, RBD:125-127, GD:121-123, P20:72, P2H:80.
- **State**: wip.

### 2.3 SPL-9988: the done-claim check wakes an agent only when something is wrong
- **Rule** (the job's brief, points 1 to 3): a result without a sha from a job that commits nothing (a review verdict, a seat brief, a kind that is not coding) goes to the ledger as `no-code`, with no note; a coding lane without a sha gets the note itself, on its own task, and the dispatch holder hears of it only when no answer came by the next round; no brief found = the note goes to the holder as today.
- **Case**: the issue title, 2026-12-29: 467 of 523 notes to the dispatcher in 48 hours only said that a job named no commit.
- **Copies**: none found (`grep -nE 'names no sha|done.claim'` on RBO, RBD, GD, TPL -> no output). RBO:39 and FR:370-374 state a neighbouring rule, a "live" claim is checked before it reaches a person; this job does not hold it, so they stay.
- **State**: wip.

### 2.4 SPL-9993: failed reviews are counted (old J3.1, J3.2; idea A)
- **Rule**: FAIL rounds are counted per issue (a CODE and a TESTS FAIL of one round count once); at 2 the holder queues a rewrite from `origin/master` on a new branch; above 3 no takeover is placed and the owner gets a form.
- **Case**: this page: SPL-9979 failed on c85a26c82a (round 1) and on 582aa871e6 (round 2), and its rewrite was queued by hand on 2026-12-29.
- **Copies**: P20:65, P20:66, P20:71, P2H:79 (and P2H:73, which disagrees, section 4.2).
- **State**: todo. No counter on the tree (`git grep -l do_spl_review_fail_rounds origin/master` -> no output). **Spec 211** models the same breaker (`max_retries` 3 per loop, `211-delivery-graph/spec.md`), not wired; the job counts in one place so the two do not diverge.

### 2.5 SPL-9992: only the role holder starts jobs and sends orders (old J5.1, J5.2; idea B)
- **Rule**: the two kinds of role seat differ; the lease counts only while it names the seat's id and box and is at most 180 s old. A **dispatcher** without the dispatch lease: its enqueue, its take and its send to a lane are refused. An **orchestrator** without the orch lease still runs its own box: an enqueue of a row from its own box and a send to a lane on its own box pass; an enqueue or a start for another box, a send to a lane on another box, and `do_spl_take` are refused. A lane, a human or a cron is never asked.
- **Case**: 2026-10-06 15:34-17:01Z, a second orchestrator that did not hold the lease spawned 20 lanes (`csi-spl-doc/specs/101-four-orchestrator-dispatchers/spec.md:57`).
- **Copies**: TPL:51-53, RBD:186-188, GD:240-247 (dispatcher); RBO:349-357 (cluster role only); FR:810-818. **Text that stays**: RBO:358-372 (without the lease the orchestrator still runs its own box) and FR:173 (one box orchestrator per box, which fills its own box); the home placer (`spl-spawn-place.func.sh:434-440`) places such own-box rows without the role and must go on working.
- **State**: wip. The desk lease gate exists for a first desk reply only; `grep -n spl_desk_lease_gate` on `spl-spawn-enqueue.func.sh`, `spl-take.func.sh` and `spool-send.sh` -> no output.

### 2.6 SPL-9994: BLOCKED reports are collected and aged (old J6.1; idea C)
- **Rule**: every `BLOCKED BY <X> IN <...>, BECAUSE <...>` line is collected; one older than 4 h goes to whoever unblocks X.
- **Case**: owner HUM-10, 2026-12-08, ask 55f9c253, SPL-7494 (FR:38-47).
- **Copies**: the orchestrator rotation seed item 7 (generated at ORS:692-693), FR:38-47.
- **State**: todo. Sending the line is in the seed (`_sp_blocked`); no collector (`git grep -l do_spl_blocked_tick origin/master` -> no output).

### 2.7 SPL-9995: bad instructions are refused at the enqueue (old J7.1, J7.2; idea D)
- **Rule**: a brief that is empty, names a credential path, says private but targets the public repo, or lacks its NOT-touch or Done line is refused; the header lint refuses instead of warning.
- **Case**: 2026-10-11, the spec 128 leak: 18 commits of a customer's private work in the public repo (RBD:352).
- **Copies**: RBO:420-424, RBO:433-439, RBO:637, P20:34 (last clause), RBD:240-245, RBD:304, RBD:311-313, TPL:38.
- **State**: todo. `do_spl_brief_header_check` checks header lines (Issue, Epic, ...), none of the five refusals above; `SPAWN_HEADER_CHECK` defaults to warn (`spl-spawn-enqueue.func.sh:504`).

### 2.8 SPL-9998: the 2-hourly queue check is a program (old J4.1, J4.2; idea E)
- **Rule**: rows queued over 4 h with their WAIT/HELD lines, the first blocking link of each After chain and rows whose vendor is off, sent as one poll through the holder; a row that only waits its turn is not flagged (HUM-10, msg d7b8adc4); nothing flagged sends nothing.
- **Case**: the prompt is delivered unread: `ls <spool root>/c-001/inbox | grep -c scheduled-prompt` -> 12 on 2026-12-29 about 10:30Z. Owner msgs cc822d1e and 563a2f79, 2026-12-19: a review was posted into an archived topic (P2H:8).
- **Copies**: P2H:13-46.
- **State**: todo (`git grep -l do_spl_queue_review origin/master` -> no output).

### 2.9 SPL-9996: a question closes by itself when its answer is sent (old J8.1, J8.2; idea F)
- **Rule**: an ask whose task got a `result` from the asked seat is closed `done`, never on an In progress note; a queued ask is not raised towards the 4-raise dead letter.
- **Case**: 2026-10-25, the standby dispatcher's friction list, msg 604472ca (S157:37).
- **Copies**: RBO:217 (the queued ask). The close itself is in no prompt: it is **spec 157 row B9** (S157:1229, problem C4 at S157:631); this job builds B9, not a second design.
- **State**: todo (`git grep -l do_spl_asks_auto_close origin/master` -> no output).

### 2.10 SPL-9997: the orchestrator's inbox is cleaned by a timer (old J9.1; idea G)
- **Rule**: FYI, closed asks and scheduled prompts older than the newest are archived by a cron on the orch holder's box.
- **Case**: `ls <spool root>/c-001/inbox | wc -l` -> 744 on 2026-12-29 about 10:30Z; the 05:05Z handoff reports 365 unread (its line 99).
- **Copies**: RBO:51, RBO:211, FR:1035-1037.
- **State**: built, off in the cnf ([spec.md](spec.md) section 4.20). Before it: the action existed (`grep -c ORCH_INBOX_ARCHIVE csi-spl-orc/src/bash/run/spl-orch-inbox.func.sh` -> 6); no manifest row (`git grep -n ORCH_INBOX origin/master -- csi-spl-orc/cnf/box-crons/box-crons.manifest` -> no output).

### 2.11 SPL-9999: the search for agents outside tmux runs by a timer (idea H, no old J row)
- **Rule**: no agent of any vendor runs outside a tmux window; one found is reported at once with box, pid, user, vendor and id, by a cron, not by a loop of the owner.
- **Case**: owner 2026-12-17, SPL-8341 (FRI:36).
- **Copies**: P06:4-12, P20:49, FRI:36, FRI:55, RBO:92-93.
- **State**: todo. `do_spl_nowindow_check` exists (`spl-nowindow-check.func.sh`, report by default, never names a process with no agent id); no cron row on the tree (`git grep -l -i nowindow origin/master -- csi-spl-orc` -> the action and its test only).

### 2.12 Old J10.1: a review FAIL queues its takeover lane (no issue yet)
- **Rule**: a round 1 FAIL with the reviewer's takeover brief queues one takeover row (`SPAWN_TAKEOVER_OF`) once per sha; rounds 2 and up are SPL-9993's.
- **Case**: owner order 67117faf (the fresh-seat flow, 2026-12-18 by P2H:66). `ls <spool root>/dispatch/briefs | grep -c takeover` -> 332 on this page's box, 2026-12-29: each was queued by hand. A count of files, not of time lost.
- **Copies**: P20:56-65, FRI:48.
- **State**: no issue. `git grep -l do_spl_review_takeover origin/master` -> no output.

## 3. Planned elsewhere

Checked against each issue's state (`do_spl_issue_status`), not only against the first list's labels:

| plan | rules (first list rows) | state 2026-12-29 |
|---|---|---|
| SPL-9977, the job intake: spec 157 section 4.19, its form answered (d7b8adc4); its jobs SPL-9983 (4.19 J1), SPL-9989 (J2), SPL-9990 (J3), SPL-9991 (J6) | the 5-minute load check without an agent, the guard on each box (A12-A17, A23) | 9977 wip; 9983 wip, 9989 todo, 9990 todo, 9991 wip |
| spec 198, the slow-seat cut-off (build rows S1-S5) | C19 | SPL-6864 is **done**, but it was the spec only (its commits bb71bbfd89, 68e730c933 are `docs(spec, ...)`); no issue for the build rows was found, and `git grep -l seat_cutoff origin/master -- csi-spl-api` -> no output. Planned in a label only. |
| SPL-9746, priority pause | A47 | **done** (archived 2026-12-27) by a docs commit (94a4de2dff). Its code landed as **SPL-9747** (done, archived 2026-12-28): d0497444f1 (landings) and b09c09eefa (pause order 5, 4, 3, then 2; `spl-lane-preempt.tst.sh` case 13). `SPAWN_PREEMPT` is still `dry` by default (`spl-spawn-place.func.sh:1952`): the victim is named, nothing is paused. P20:24 is stale (section 4, item 5). |
| SPL-9732, the load program | A11, A18-A20, D44 | onhold |
| SPL-9956, pinned rows | A42 | wip |
| SPL-9974, role hand-off | A03, A61-A63, A78, B43, B52, B53, D29 | wip (an alert issue) |
| SPL-9930, alert per hold class | D33 | wip |
| SPL-9734, reflection by an owner loop | E52, E53 | wip |
| spec 210 T1-T3, spec 101 T008-T023, spec 165 B6/B8, spec 211 build, spec 157 B7/B8 | B03, B46, E61-E66; E03-E17; E33, E34; E70, E72; D24, D26 | no issue key read |

## 4. Copies that disagree

Each opened again on `651e3f8a6d` (P2H in its 2026-12-29T10:13Z delivery). "Holds" names the newest order of HUM-10 found, with its id; where none was found, "not decided".

1. **ACCEPTED at READY.** P20:71 and P2H:79: "send ACCEPTED at once while any older exit gate still asks for it" (P2H: "while the exit gate still asks"). RBD:131-137, GD:144-150 and S157 rule 2 (first list rows B29, D18): ACCEPTED only when the change is on master with the reviewed patch-id, CI green, served on dev and prd. **Holds**: by owner order 67117faf the seat exits at READY with no ACCEPTED (`lane-issue-and-docs.md:291-293`: "no ACCEPTED needed (67117faf)"), so the exit gate no longer asks; ACCEPTED is the Done verdict of B29/D18. The ACCEPTED clause of P20:71 and P2H:79 is stale. One more copy of the old rule: the lane seed's exit rule (`spawn-core.inc.sh:96`, exit "ONLY" on ACCEPTED) beside the same seed's closing step (`spawn-core.inc.sh:728`: after READY "/exit-clean at once, no wait for a review, GO or ACCEPTED").
2. **Rounds.** P2H:73: "a fresh reviewer again, as many rounds as it takes". P20:65: "after the 1st FAIL only. REWRITE after 2 FAILs". **Holds**: P20:65, the newer text (commit f80f170bc4, 2026-12-26, SPL-8606); P2H carries the 2026-12-18 text (P2H:66). The owner message id of the rewrite quote was not found (`git grep -n 'cannot pass 2 times' origin/master` -> P20 and its test fixture only).
3. **Secret work to agy.** P20:22: "a `secret`-class seat never goes to `agy`". P20:34, RBD:293-295, GD:187-188 and the validator (`agent_split.py:28-32`, SPL-7604, msgs 6bc5e849, b846aec4, landed 2026-12-09) let agy take it. **Not decided**: P20:22 cites an order of 2026-12-17 and landed 2026-12-26; whether that order changed the data rule was not read.
4. **Vendor-out order.** P20:22 and `spl-lane-mix.func.sh:400-407`: agy, then grok, then claude (HUM-10, 2026-12-17, msgs 27448ba2, 257dda42). The global CLAUDE.md installed on this page's box: agy out -> claude. **Not decided** (both cite 2026-12-17).
5. **Priority 2 pausing and priority 3 landings.** P20:24: priority 1 and 2 are not paused, and "the barrier still holds priority 3 LAND rows". **Holds** for pausing: HUM-10, 2026-12-27, t1 d51bae23, msg f60f6faa, "prior 1 pauses prior 3 and prior 2 until there is capacity for prior 1": running work of priority 5, then 4, then 3, then 2 last is paused, priority 1 never (`150-topic-list-priority/spec.md:52-54,2001`; code b09c09eefa, `spl-lane-preempt.func.sh:606`). **Holds** for landings: msg 97a923c5, 2026-12-27: a reviewed priority 2 or 3 LAND row may pass (code d0497444f1, `spl-spawn-place-land-pass.func.sh:3-15`). P20:24 is the stale copy in both halves.
6. **The rebase guard's name.** P29:19 waits for `c001-prepush-require-rebased` (`git grep -c` in `csi-spl-orc/src` and `csi-spl-iac/src`: only P29 and its fixture); the pre-push hook holds it under SPL-9517 (`hooks/pre-push:117`). Not a rule conflict: the name is stale.
7. **Ack order and window.** The live rotation seed (line 3): read the handoff, run the inbox, then ack; RL:1972: ack before anything else. RBO:388-389: within 600 s; ORS:57: `ROTATE_ACK_TIMEOUT` 900. **Not decided.**
8. **Standby reading.** The failover dispatcher seed of 2026-12-29T09:15Z, line 51: "read nothing, post nothing"; TPL:53, RBD:188, GD:246 and `spl-role-failover.func.sh:459`: read and stay ready. **Not decided.**
9. **Forwarding to a lane.** TPL:28: `--task <the post's topic>`; `spool-send.sh:605-610` refuses an owner topic there (exit 3). Code holds; TPL:28 is stale.
10. **Rotation posts.** TPL:67: post "taken: ..." to the orchestrator; the master dispatcher seed of 09:15Z, line 76: "post nothing about the rotation". **Not decided.**
11. **When an ask reaches the owner.** RBD:328 (owner after 60 min) and GD:209-210 (after 4 raises) agree with each other; both differ from `spl-asks-tick.func.sh:52-57`: after 60 min the fallback seats, the owner alert `ASKS_ALERT_MIN` later, dead letter after 4 raises. Code holds.
12. **"A prd operation your harness refuses."** TPL:31, TPL:46, RBD:34, RBD:78, RBD:114, RBD:325: the wording predates bypass mode, but a seat in bypass mode can still be refused: by a pre-tool hook (`force-push-guard-hook.sh`, exit 2), by a deny rule in the settings, or by the model itself; the lane seed has the same rule (`spawn-core.inc.sh:735`, "any prd mutation your safety check REFUSES"). What the six texts do, escalate and never work around a refusal, is still needed. **The text stays.**
13. **Load limit.** RBO:477-483: hold a box over about 3x cores or 80 % CPU pressure. FR:199-202: a working lane is never stopped for load (owner msg 6c882cfa); the band is the only limit. **Not decided** here; SPL-9977 replaces both.
14. **The sweep's 3 minutes.** `166-orchestrator-daily-rhythm/spec.md:147`: `SWEEP_MIN_AGE=3`; `spl-unanswered-sweep.func.sh:718`: default 15. The 3 lives only in an installed crontab, not read.
15. **agy on the orchestrator seat.** `165-agy-orchestrator-watcher-seats/spec.md:37-41` keep agy off it because orchestration is secret-class; since SPL-7604 agy is a secret vendor (`agent_split.py:32`). **Not decided.**

## 5. What was not checked

- Whether any code named here runs on a box: no crontab, `lease.conf` or seat file was read.
- Why the brief blob fetch did not cover the hand copies of 2026-12-29 (2.1).
- Any test: none was run for this page. Each "no output" grep proves only that a name is absent.
- The bodies of the issues in sections 2 and 3: only their state and title were read.
- Owner messages: none was re-read in the hub. Ids and dates come from the tree, the delivered prompts and the first list (57f227b2, d54573c7, the 2026-12-18 date of 67117faf).
- The first list's other 450-odd rows: a rule with no job is not on this page unless its copies disagree.
