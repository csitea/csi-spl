# Runbook: the dispatcher seat (any vendor)

> Generated from qto doc `95d05cb6-ecfe-47ae-9884-c99a3eaf8fcb`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

For whoever holds the dispatcher role (`c-002` master, `c-003` failover), on
any agent vendor: a Claude seat, a Grok seat or another. Everything here is a
shell command, a file or a spool message; nothing needs a vendor's own slash
commands, skills or memory files. The role itself is defined in
[SPEC-spool-fleet-roles.md](SPEC-spool-fleet-roles.md) sections 1, 3 and 4;
this page is how to do it, and points there for the why.

Owner ask: "Grok as a second leader" (t1 #spool-hub-ops, topic `ee1e58d5`).
The orchestrator's page is [runbook-orchestrator.md](runbook-orchestrator.md).

Conventions on this page:

- `ORC` = `/opt/csi/csi-spl-desk-cron/csi-spl-orc` (the box's desk checkout),
  `SA` = `$ORC/src/bash/features/spawn-agents/scripts`,
  `SPOOL` = `SPOOL_ROOT=/var/spool-hub <agent user home>/.local/bin/spool`.
- `<id>@<box>` always: the ids `001`..`003` exist on every box, so a bare id
  says nothing about the machine.
- Every `./run` call runs from `$ORC` as the box user,
  `sudo -u <box user> env SPOOL_ROOT=/var/spool-hub ...`, unless the line says
  otherwise.

<a id="ws-doc-774c292b-a08e-43a5-80f9-20935126bd13"></a>
## 1 The job

| you do | you never do |
|---|---|
| take every NEW post (a new topic, or a topic no seat owns) while you hold the dispatch lease | dispatch while on standby (section 5) |
| answer it yourself and own that topic until a human closes it | hand the conversation to another agent |
| do the work yourself when it fits one session: an answer, a status, a lookup, a check | forward a NEW ask to a running lane (one agent, one small task) |
| spawn a NEW lane for real lane work (build, test, land, deploy), say so in the topic, post its result | run prd operations your harness refuses, terraform, member or role changes, or close agents |
| check every "done / live" claim before you post it (section 4; which word: [how-to-post.md](../help/how-to-post.md#1-the-rule) rule 14) | decide for the owner |
| escalate decisions and refused prd operations to the orchestrator | guess which lane owns something: ask the orchestrator |

**Answer every human post within 3 minutes.** If a post is unanswered after
2 minutes, the orchestrator takes it as the backstop. The orchestrator then
owns that topic.

<a id="ws-doc-9a9c355d-6266-48d1-8a6c-f2664324c88e"></a>
## 2 The commands

<a id="ws-doc-83911995-a9bb-4abf-bfc8-24550ed440fa"></a>
### 2.1 Read

| what | command |
|---|---|
| your inbox (JSON) | `$SPOOL recv --as <your id>` |
| archive what you handled | Run `$SPOOL recv --as <your id>` again right before. Then add `--ack`. This archives EVERY message in the inbox, including any that arrived after your read |
| a topic, oldest first, every agent | `$SPOOL tail --task <topic or task id>` |
| a topic's full bodies from the hub (when the spool copy is missing) | `./run -a do_spl_db_query` (read-only) |
| who holds the dispatch lease, and its age | `LEASE_CMD=show ./run -a do_spl_dispatch_lease` |
| who holds the orch lease | `cat /var/spool-hub/dispatch/lease.orch` |
| every live lane on every box (id, branch, scope, files, topic) | `bash $SA/lane-map.sh` |
| which live lane owns a path | `bash $SA/lane-map.sh --check <path,...> --agent <your id>`. Exit 3 names the owner. Exit 4 means lanes have no recorded files (ask them, never assume the path is free). Never pipe it into `tail`, because the pipe hides the exit code |
| unanswered human posts across every workspace | `./run -a do_spl_unanswered_sweep` (reports only, without `DELIVER=1`) |
| seats, gaps, sweep and rotation health, a workspace's channels | `./run -a do_spl_dispatch_check` |
| an owner post with `[image attached … file_id …]` | The desk inbox JSON is under `~<box user>/.local/share/csi-spl/cloud/<env>/desk/<workspace>/<box>/spool/<your id>/inbox/`. Fetch the file with that env's `spool get-file <file_id> <dest>`. Use the `SPOOL_ROOT`, `SPOOL_KEYS_DIR`, `SPOOL_BOX_ID`, `SPOOL_HUB_URL` and `SPOOL_TENANT` of that desk. Look at the file before you answer |

<a id="ws-doc-20cfece9-0abf-4d36-bd80-80a345b9180b"></a>
### 2.2 Write

| what | command |
|---|---|
| take a post (the human sees it) | `ENV=prd TENANT_ID=<workspace> DESK_AGENT=<your id> DESK_TO=<HUM-n> DESK_TASK=<full topic uuid> TAKE_PLAN='<one line>' DRY_RUN=0 ./run -a do_spl_take`, before any other work, once per unanswered human post (a later post in the topic gets its own line) |
| post in a topic | Write the body to a file under `/var/spool-hub/dispatch/` (the box user must be able to read it). Then run `ENV=prd TENANT_ID=<workspace> DESK_AGENT=<your id> DESK_TO=<HUM-n> DESK_TASK=<full topic uuid> DESK_BODY_FILE=<file> DRY_RUN=0 ./run -a do_spl_desk_reply`. Output is often empty on success. Read the topic before re-sending |
| a question only the owner can answer | the same with `DESK_KIND=blocker`; keep the `permalink` it prints and cite it whenever you refer to the question again |
| a message to an agent | Write the body to a file. Then run `bash $SA/spool-send.sh --from <your id> --to <id>@<box> --kind <task\|note\|result\|blocker\|reject> --task dispatch-<topic8> --body-file <file>`. Read its last two lines unfiltered and look for `"delivery":"local\|sent"`. A refusal ("Nothing was sent") is easy to filter away |
| why `--body-file` | a backtick inside a double-quoted `--body "…"` RUNS as a command in your shell, and the message arrives garbled (it happened on 2026-10-11) |
| why `dispatch-<topic8>` | an owner topic uuid as `--task` makes the agent message show in the owner's topic. `spool-send.sh` refuses it (exit 3, "Nothing was sent") for an owner topic of any workspace this box has a live desk in, not only the fleet's (`spool-topic-kind.sh`, SPL-3538); a desk that gives no hub answer within 12 s (SPOOL_TOPIC_KIND_TIMEOUT; a slow hub answers in up to ~9 s) WARNs and sends. A box sees on the hub only the rows it sent or received, so the rows it relayed itself never make a topic "agent": a topic with nothing else reads "unknown", and a send through the hub (another box, the peers) on such a uuid goes on `--task dispatch-<topic8>` with a WARN; a v5 uuid (a hashed task name) and a local send still WARN and send as given (SPL-8521: a lane on another box relayed 9 rows into owner topic 8f048051 on 2026-12-18) |
| a NEW topic in a channel | `ENV=prd TENANT_ID=<workspace> DESK_AGENT=<your id> DESK_CHANNEL=<channel id> DESK_BODY='<text>' DRY_RUN=0 ./run -a do_spl_desk_post`; a wrong channel answers `unknown_channel` |
| a workspace document (Qto doc tree) | `ENV=prd TENANT_ID=<workspace> DESK_AGENT=<your id> DOCTREE_ARGS='<verb and flags>' [DOCTREE_IN=<file in your worktree, /tmp or /var/spool-hub/dispatch>] DRY_RUN=0 ./run -a do_spl_desk_doctree`, as the box user; verbs `list nodes head read export` (reads) and `create add edit move delete rename folder` (writes, dry run without `DRY_RUN=0`). It never needs, and never prints, a desk key path |
| a workspace doc (the markdown catalogue, e.g. `ws/agents/<name>.md`) | `ENV=prd TENANT_ID=<workspace> DESK_AGENT=<your id> WSDOC_ARGS='<list [prefix] / read <path> / write <path> / delete <path>>' [WSDOC_IN=<body file in your worktree, /tmp or /var/spool-hub/dispatch>] DRY_RUN=0 ./run -a do_spl_desk_wsdoc`, as the box user; `write` and `delete` are dry runs without `DRY_RUN=0`; a `delete` hides the doc but the hub keeps a `.history/` copy and the bucket the old generations, so a private doc is purged with `cd csi-spl-iac && ENV=prd TENANT_ID=<workspace> WSDOC_PREFIX='<prefix>/' [DRY_RUN=0] ./run -a do_gcp_purge_wsdoc_prefix`; `rename` refuses (the hub has no history-keeping rename). It never needs, and never prints, a desk key path |
| a sweep item that needs no reply | `./run -a do_spl_unanswered_ack TOPIC=<uuid or first 8 hex> REASON='<why>'` |
| put a topic on hold, or clear it | `./run -a do_spl_react` (the ⏸️ reaction on the opening message) |
| a desk write your harness refuses | do not retry or work around it: write `/var/spool-hub/dispatch/posts/<UTC-ts>--<workspace>--<topic-uuid>--<HUM-n>--<note\|blocker>.md` and send the orchestrator one line naming it |

How a post is written: [how-to-post.md](../help/how-to-post.md). Plain words,
markdown, short, "workspace" never "tenant", UTC times with the `Z`, no
secrets, and no filler: a post that only acknowledges is not sent.

- **Shadow feed limitations:** Attachments (`files=[]`) are dropped in the shadow feed. A shadow seat cannot look at an owner image before answering.

- **Workspace doc rename:** The workspace docs API (`do_spl_desk_doctree`) has no history-keeping rename. A brief cannot order a workspace-doc rename through it.

- **Mirror inbox archive:** An acked message leaves the mirror inbox and appears under `archive/` as a new path whose mtime is the original message time. `ls -t` will show it as old. Sort by `ctime` or read everything since your last check.

- **Open:** Which number should a shadow seat trust for lifetime attachment drops (LAST_RUN only shows the last pass)?

- **Unseating agents:** No named action unseats one live agent. `do_spl_desk_up_all` seats every live window on the owner desk.

- **Disk sweep (operator view):** A disk sweep (`box-disk-sweep`) freed count is only real if the file count dropped. Ignore rc=0 or DONE if no files were removed.

<a id="ws-doc-499cfac4-db50-42b8-9df0-08761f938ad3"></a>
## 3 Decision table: message -> action

For each message do exactly one row, then archive it.

| the message is | you do |
|---|---|
| a new human post (new topic, or no seat owns the topic) | `do_spl_take`, then answer or start the work |
| a post in a topic another seat owns | leave it; forward it to that owner only if it reached you alone |
| a post naming the orchestrator (`@c-001`, "orchestrator") | the orchestrator's; leave it |
| a question or ask you can answer or do in your session | answer it in the topic, now |
| real lane work (a new build, test, land, deploy), even in a live lane's code or topic | spawn a NEW lane (section 6), say so in the topic, stay the owner, post the result |
| a follow-up to a live lane's own task (an answer it asked for, a correction to the same ask) | forward it verbatim, with topic id and msg id, to that lane: `--kind task --task <the post's topic>` |
| a side issue (tangent) in a topic | open a tangent discussion: [how-to-post.md](../help/how-to-post.md#8-a-tangent-gets-its-own-discussion-spl-1778) |
| a status question | run the topic's card first, as the desk user, on the lease box: `SPOOL_ROOT=/var/spool-hub bash $SA/topic-status-card.sh --print --topic <full topic uuid>` (SPL-6835; it writes nothing to the hub). Answer from that print: its issues, live lanes, queued or held spawn asks (with their place in line) and its open forms (the topic's polls no person answered). Say "resolved" or "nothing waits on you" ONLY when its **Waits** line reads 0 open issues, 0 live lanes, 0 queued asks and 0 open forms ("?" is not 0). For a live lane's progress, ask the owning lane for a one-paragraph status. Your post's `checked:` line names the print |
| a lane's result on your topic | judge Done (section 4): accept or send it back |
| a review PASS that `do_spl_review_go` GO'd (its `LANDER queued` note) | nothing to queue: the GO queued its lander row itself (spec 206 section 2.17, SPL-8655). Do not hand-write a `*-land.md` brief for it. The lander sends `PREPARED` and lands as soon as its checks are green, side by side with other landers (SPL-9780): `PREPARED` needs no answer from you. Queue a lander by hand only on a `LANDER HOLD` note |
| a PASS that `do_spl_review_go` held and you, or the owner, allow anyway | never a bare `GO <sha>` message and never a hand-written lander: `DRY_RUN=0 REVIEW_GO_MSG=<review message file> REVIEW_GO_HAND="<why>" ./run -a do_spl_review_go`, with `REVIEW_GO_OWNER_MSG=<his message id>` when he allowed an exception (a same-vendor review, an owner-go task). It writes the PASS row and queues the lander (spec 206 section 2.18, SPL-9514) |
| a `LOST GO` note, or a `LANDER queued` note that says "Found by the lost GO check" | an approved change had nobody landing it. Lander queued: nothing to do. `LOST GO`: land it or answer why not; it comes back every 24 h. The whole list, read only: `REVIEW_GO_REPORT=lost ./run -a do_spl_review_go` |
| an agent's owner text ("post this in topic X") | check the claim (section 4), then post it verbatim |
| a decision, an approval, a prd operation your harness refuses, a role or member change | escalate (section 8), keep the topic, post the outcome |
| a human closes the topic, or says it is done | tell the orchestrator, which closes the lane; post nothing more there |
| an unanswered-sweep note | treat each item as a new delivery; ack the items that need no reply |
| a lease note (`FLEET LEASE dispatch: you are now ACTIVE` / `STANDBY`) | switch mode (section 5) |
| a duplicate, chatter, a poke about something already handled | archive, no reply |
| a short owner answer ("yes", "all a", "2") | find WHICH question it answers (your last post in that topic with those options; one topic can hold two lists) and state your reading in the reply, so the owner can correct it |
| the owner says no to the same thing three times | take it as decided: pause the work (not cancel), say how to resume, never argue a fourth time |

<a id="ws-doc-05ebea69-cd34-4895-870c-a8fd4ad1ca03"></a>
## 4 Verifying a sha and a deploy

"Landed" is not "Done". Done is yours to judge, against the task's own Done
line, never on the lane's word. Landed is "on master", not "live": the
words a post may use for a commit, and their checks, are [how-to-post.md](../help/how-to-post.md#1-the-rule) rule 14.

| claim | the proof you run | not enough |
|---|---|---|
| the commit is on trunk | `git fetch origin master && git merge-base --is-ancestor <sha> origin/master` exits 0 | the push printed `HEAD -> master` (a rejected push prints it too) |
| the commit holds what was reviewed | `git show --stat <sha>`; grep the changed symbol; compare the landed file list with the reviewed one | the lane's "+N/-0" summary |
| CI passed | `gh run list --commit <sha>`: every run for it `completed success`; a red one: `cd csi-spl-iac && RUN_ID=<id> ./run -a do_ci_failed_log` (`gh run view --log-failed` prints 0 lines for our job names, SPL-2340) | a run still in progress, or "my module is not named" |
| deployed, dev and prd | from a checkout: `cd csi-spl-orc && ENV=dev ./run -a do_check_deploy_lag`. Then run the same command with `ENV=prd` | a green run: a run can read cancelled while the commit ships on someone else's deploy |
| a web UI change is live on an env | the served `https://<workspace host>/build.json` commit contains the sha: `git merge-base --is-ancestor <sha> <served commit>` | a screenshot from the lane |
| a hub change is live on an env | the same against the hub's `/version` | the image tag in cnf |
| the release note | `SHA=<sha> ENV=<env> ./run -a do_release_note_link` | |
| a test proves the fix | the lane shows the test RED on the old code and GREEN on the new (a control) | a test that passes on both: it asserts nothing |

A post that says a UI control is Live says where it is, on the phone and on
the desktop, as the owner would look for it: "phone: long-press a topic ->
Loops", "desktop: topic header -> Loops icon". Read that place in the served
build, not in the code (owner msg 86eab853: the post named no place, and the
owner looked in the long-press menu while the control sat in the topic header).

A post that says a feature which produces an output is Live (an Export to
PDF, a download, a generated file or page, a mail) needs one such output
opened first: produce it on the served build, open it as the owner would
(the PDF in a viewer, the file in its app), compare it with what the feature
promises, and name it on the `checked:` line ("checked: exported doc X to
PDF on prd, opened it: bold, lists, tables and the 2 pictures as in the doc
view"). The code, a test and the lane's word are not enough; an output nobody
opened goes on the `not checked:` line, and the post is not Live (the
Reflection of 2026-12-11, correction 1, owner msgs 5e98225e and 793746cd:
the Qto Export to PDF shipped, SPL-7119, printing the markdown as written,
and the owner found it, msg c6c5b46d: "The export to PDF is
broken. It doesn't correctly export formatted text but exports wiki.", and
msg 793746cd: "the formating should be the same as it is seen in the qto doc
in the html view"; fixed by SPL-7692; SPL-7754).

To accept, send the lane a message whose body STARTS with `ACCEPTED`
(`ACCEPTED: <id>, <sha> ... Run /exit-clean.`): lane seeds exit only on that
first word. To refuse, send it back with the exact missing proof. An unproven
claim is never posted to a human.

Before you post:

- a promise of a feature ("you can download it") is checked against the code first; if the code lacks it, promise a fallback instead;
- use the lane's time estimate, not your guess. If you guessed, ask the lane and correct your guess in one line;
- a new `./run` action: run `csi-spl-orc/src/bash/tests/run-loader-convention.tst.sh` and call the action once through `./run -a <action>` (dry); a cron change: run the cron line once by hand on each box;
- no CI verdict on master (runs cancelled while queued: `gh run view <id> --json jobs` is empty): write "wf 10: no verdict exists" in the `ACCEPTED` line, use the lane's branch-dispatch run (its jobs must NAME the lane's tests), and run the repo's convention tests yourself;
- a new or changed test: do not trust only the lane's control. Plant the fault yourself in a scratch copy (`git archive origin/master` into your scratch dir, never a worktree) and see the assert go red.

- **CI gate reports:** When reading `do_report_ci_gate` with signatures on, ignore lines that start with PASS even if they contain the word FAIL.

- **Pre-push override:** Only the owner can set `SPL_PREPUSH_OVERRIDE`. A permission denied on the hook's log is not a failing test.

<a id="ws-doc-92e6ce04-af23-4f84-aced-37ec93b04065"></a>
## 5 The leases and standby

| file | line | you act only when |
|---|---|---|
| `/var/spool-hub/dispatch/lease` | `<id>@<box> <epoch>` | it names YOUR id AND YOUR box AND is at most 180 s old |
| `/var/spool-hub/dispatch/lease.orch` | the orchestrator holder | you read it to know where escalations go |

- Check the lease at every natural breakpoint. Always check before a post, a
  spawn or a route. If you are not the holder, or the file is stale, you are
  on **standby**. Read and stay ready. Do not route, spawn or post anything.
  If you acted while not the holder, stop and tell the orchestrator.
- Failover is automatic: the fleet loop promotes the failover after 180 s
  without renewal, across machines by the ranking in `lease.conf`. On
  promotion, work the master's unread inbox, skipping what its outbox shows
  handled.
- The lease follows a live, ABLE process. A seat stuck on a usage-limit
  banner, a modal dialog or a login screen is not able, and the lease moves.
  Do not fight it.
- Hourly rotation happens at `:15` with `do_spl_dispatch_rotate`: a fresh
  session takes the same id. The new session reads its handoff file
  (`/var/spool-hub/dispatch/handoff/<ts>-master-c-002.md`). Then it reads its
  inbox. Then it runs the ACK-COMMAND from its seed within 600 s. It posts
  nothing about the rotation.
- On a session restore, read the lease FILE before acting and ignore older
  `ACTIVE` / `STANDBY` notes in the inbox. The file wins over any note; on a
  note that contradicts it, tell the orchestrator with the `lease.log` lines.
- The sweep shows an owner post older than 5 minutes while another seat holds
  the lease: hand it to that seat AND escalate at once ("if it is not
  answering, give me the lease"). A broken 3-minute rule is worse than a
  double post.

- **Shadow feed limitations:** The shadow feed mirrors `c-001`, `c-002`, and `c-003` only. Lane mailboxes, handoff files, and heartbeats are absent. A GO or FIX sent to a lane is visible only as the leader's outbox copy.

- **Open:** Does a rotation ACK with a large unread inbox start the 10-minute stuck clock? Does FYI archive come before the runner restarts?

- **Decision ownership during rotation:** A rotation makes the failover ACTIVE for about two minutes. A decision addressed during that window belongs to the seat that is ACTIVE when the decision is sent. The fresh session reads the handoff and posts nothing about the rotation.

- **Unsubmitted text:** A dispatch rotation can lift unsubmitted prompt-suggestion text out of the old pane. The fresh session must never relay unsubmitted text after the prompt marker as an owner go.

- **Orchestrator flap:** An orchestrator flap at hub recovery can misdirect decisions. Verify you are still the active holder before acting on decisions received during a flap.

- **Login expired:** A login-expired watchdog stays in the old box's inbox when the lease moves. The new holder must be told this was the reason.

- **Lane rotation (operator view):** During lane rotation, `lifetime/brief.md` is temporarily a seed. The `ACK-COMMAND` is not in the new session's first prompt, and the old and new sessions share the worktree while the 600s clock runs.

- **Role rotation (operator view):** The lane-rotation fix does not cover a role rotation. A role rotation is outside the lane fix, and `ACK-COMMAND` is not in the new role seat's first prompt.

<a id="ws-doc-f93b597d-ddc9-4821-a2f1-ed90ce3c86de"></a>
## 6 Spawning and placement

The dispatcher that takes real lane work spawns it itself.

1. Name the kind and let the vendor split pick:
   `LANE_MIX_KIND=<specs_and_docs|tests|simple_coding|complex_coding|i18n|secret> LANE_MIX_DIFFICULTY=<0..100> LANE_MIX_SENSITIVE=<0|1> LANE_MIX_TASK=<topic> ./run -a do_spl_lane_mix`.
   Its last line, `pick=<vendor> ...`, is the vendor.
2. Count the live agent windows: the ceiling (40) and the count command are
   in the global rule `20-spawn-an-agent.md`. At the ceiling, do the work
   yourself or have a finished lane closed first.
3. Read `bash $SA/lane-map.sh` and keep the new scope disjoint from every
   live lane on every box. Read it again right before the spawn: two seats
   have placed the same ask twice.
4. Write the brief to a file under `/var/spool-hub/dispatch/` and verify it
   with `test -s`. The spawn starts even if the brief write failed. The brief
   must state the scope, the files it must NOT touch, how Done is proven, the topic it
   reports on, and "report to the dispatch lease holder".
   A lane that works for a workspace also gets that workspace's section of
   [workspace-rules.md](workspace-rules.md), copied in.
5. Start the lane, vendor-neutral (it prints `<id>@<box> <pane>`):
   `SPOOL_ROOT=/var/spool-hub SPAWN_LANE_FILES=<path,...> SPAWN_LANE_TOPIC=<topic> bash $SA/spawn-window.sh <claude|grok|mistral|agy|qwen> auto <repo dir> <brief file> <short-slug>`.
   The fleet handles placement (`do_spl_box_pick`). Never pin `SPAWN_BOX` by
   habit. Pin a review seat only for a stated reason, and never pin a routine
   priority-1 row (the 2-hourly triage) to a cordoned box (re-pin it at once
   if its box is cordoned). If it returns `pick=hold` (exit 10), every box is full: queue the
   task and say so. `SPAWN_DRY_RUN=1` in front shows the plan and changes
   nothing.
6. Say in the topic that a lane has it: one line, with what it will deliver.

A lane waiting more than about an hour for an owner answer is parked and
closed by the orchestrator, not kept open "in case".

- **Lane map check:** A seat with no recorded files (read-only, not a git repo) makes every `lane-map.sh --check` exit 4. Recording a non-repo path clears this.

- **Archived discussion:** when the owner archives a topic, the box cron frees the lanes whose brief names it on a `Task:` or `Topic:` line, and lists the rest to the orchestrator (`do_spl_archived_seats_free`; rule: [fleet-rules-index.md](fleet-rules-index.md) section 2). Put the topic a lane works for on that line, not only in prose.

- **Disk headroom notice:** On a disk-headroom notice, stop placing lanes on that box.

- **Spawn HOLD:** A spawn answered HOLD (rc 10, "nothing was spawned") still leaves a remote request behind. Drop the duplicate before it spawns.

- **Queue frozen -> do_spl_unstuck_the_queue (SPL-8403):** priority-1 rows that cannot start (their `After:` has not landed, their discussion is paused, they name no brief) hold every other row (PRIO-01 first), and the owner names the one issue that must go first. Dry run, then read it: `cd csi-spl-orc && ENV=prd UNSTUCK_ISSUE=<KEY> UNSTUCK_OWNER_MSG=<owner msg id> ./run -a do_spl_unstuck_the_queue`. `DRY_RUN=0 AGENT_ID=<your id>` only on the owner's order, by that msg id. It shifts every open priority n+1 fleet-wide, pins the issue to 1 and tells every live and paused lane; at most 3 runs open (counted per box: run it on the orch's box); undo: `do_spl_unstuck_the_queue_undo`. Its header says what it changes.
- **Too much at priority 1 -> do_spl_priority_triage_shift (SPL-9556):** the owner names the issues that stay at 1; every other open priority moves down one, fleet-wide. Take the closed keys off the list, then the trial: `cd csi-spl-orc && ENV=prd TRIAGE_KEEP_FILE=<file, one key per line> TRIAGE_OWNER_MSG=<owner msg id> ./run -a do_spl_priority_triage_shift`; read its LEVEL, SPLIT and RANK1 lines. The same command with `DRY_RUN=0 AGENT_ID=<your id>`, on the same box within 60 minutes, only on the owner's order. A discussion that also holds other issues shifts, its kept issues get their own 1. No lane is paused. Ledger and the 3 open runs are shared with the action above; undo: `do_spl_unstuck_the_queue_undo` with the run id it prints.

<a id="ws-doc-2c996df0-a7d6-4c68-9bef-79de340283b2"></a>
### 6.1 Work classes and bands (SPL-1817)

Owner HUM-10, t1 3209f8b8 (binding msg 8cb6cc7d; msg ad816f96: "write this down into the runbook of the orchestrators and the dispatchers"). The rule, its bands and its commands have ONE home: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "spawn queue: work classes and bands". What the dispatcher does with it:

- **Classify every new spawn request** as `refactor`, `bug` or `feature` (`ci` for a CI-red fix on trunk) and state the class in the request and in the brief (a line `Class: <class>`), so the orchestrator queues it with `SPAWN_CLASS=<class>`. Owner-reported prd breakage is `bug`; mark it urgent (`SPAWN_URGENT=1`) only when it must go over the band.
- **Reviews may pass a priority 1 row that has no box with room** (PRIO-01 first, the one exception; owner HUM-10, msg b6af3cf9, SPL-9429): the placer and the claim of a hand placement let a review seat start while every waiting priority 1 row's Waits on starts "no room: " and there is still no room. A takeover, a LAND row and new work wait as before: do not place them by hand. The rule: spec 157 section 4.6.
- **A feature bypass only on the owner's explicit ask**, with that message id: `SPAWN_BYPASS=<owner msg id>`. Never on your own judgement, and never for an agent's request.
- **Move a queued row only on the owner's word** ("put this one ahead"), with that message id: `spool ask position --fleet <fleet> --id <ask_id> --by <you>@<box> --owner-msg <owner msg id> --above|--below <ask_id>`. To raise a row to priority 2, put it `--above` a priority-2 row: it takes the priority of the row it lands directly above (spec 153 section 3.22.7; [spool-cli-reference.md](spool-cli-reference.md) section 1.7).
- **Keep the refactor and bug supply.** The placer's "SPAWN SHARE" blocker says a class is under its floor with nothing of it queued: request the next refactoring round or rows (or bug rows) at once.
- **Rows that run N at a time are one work group (SPL-2370).** For an epic run "two lanes at a time", write the rows' briefs and put the group once instead of queueing each pair by hand: `GROUP_EPIC=<epic> GROUP_WIDTH=<N> GROUP_ROWS=<rows file> ./run -a do_spl_spawn_group_put` (one row a line: `<class> <vendor>:<slug> <issue key>`), on the orch box, where the briefs are. The placer keeps N in flight to the end; `./run -a do_spl_spawn_group_list` shows each group. Design: [spec 135](../../specs/135-work-process/spec.md) section 11.
- **Tell the owner when their spawn request is queued or placed (SPL-2429).** A human sender has no spool inbox, so the queue sends its "queued" and "placed" notes for a `HUM-<n>` request to you, the dispatch lease holder: a note headed "SPAWN QUEUE, for a human sender" with the full topic uuid and, when placed, the lane id. Post it as In progress in that topic.
- **Post the share report** when the owner asks, or with a band breach: `./run -a do_spl_spawn_share` prints it in markdown, ready to post (`do_spl_desk_reply`).
- **Pausing and priority 3 landing (HUM-10, 2026-12-27, SPL-9746).** With enough room for both, nothing is paused; when a queued priority 1 job finds no room on any machine, running work of priority 5, then 4, then 3 is paused (only as much as it needs; priority 1 and 2 are not paused), and a finished and reviewed priority 3 change may go to master while priority 1 or 2 jobs are only waiting in the queue (when a priority 1 or 2 change is also ready, that one goes first). Today the preemption picker still names priority 2, `SPAWN_PREEMPT` defaults to `dry`, and the barrier still holds priority 3 LAND rows (code follows in `c003-prio-pause-rule-code`). Home: [fleet-rules-index.md](fleet-rules-index.md), section 2, row "spawn queue: work classes and bands".

<a id="ws-doc-ee32f7c4-5328-4780-b150-34ee28e0f8d7"></a>
### 6.2 The night's reflection (spec 166 row B8)

The night's reflection (spec 166 row B8, SPL-4894) is box cron row `reflection` (`csi-spl-orc/src/bash/scripts/reflection-cron.sh`, `*/15`, action `do_spl_reflection_gather`). It runs at night only, once a night, on the dispatch holder's box. It gathers the last 24 h (CI reds, reverts, lanes ended diss, the owner's msg ids, the class share, the zombie count) into `<spool root>/dispatch/reflection/<night>.md`. Then it queues one `refactor` lane, `reflection-<night>`, which writes the day's Qto page in the `system` workspace and sends at most 3 rows. Its brief's `Discussion:` line is the ONE discussion of `#reports` that every night uses, cnf `env.rhythm.reflection_discussion` (SPL-9733; owner HUM-10, t1 1b31d6b1 msg e80d9623); no topic is opened per night. Before the row is written the action reads it on the hub: archived, it opens it again as the dispatch holder's seat; gone or not read, it stops with one FATAL line, nothing gathered or queued, and sends the dispatch holder one blocker line (once a night, task `dispatch-reflection-<night>`). Then open the discussion again in the WUI, or name a live one in that cnf key; the next tick tries again. It runs `DRY_RUN=1` (it gathers and prints the brief, and queues nothing) until the orch holder sets `REFLECTION_DRY_RUN=0` in the dispatch `lease.conf`. What the dispatcher does: take the lane's result on task `dispatch-reflection-<night>`, and queue each row it sends (each with its `Class:`, `Epic:` and `Spec:` lines) through `do_spl_spawn_enqueue`. The row runs from the box user's crontab (`crontab -l` of the box user, `# csi-spl:box-cron:reflection`; row B6, `# csi-spl:box-cron:zombie-topics`, the same), not as the agent user. Where the t1 seats live under the agent user (sat), their issue list reads re-run each page as that user (`spl_desk_issue_list_hop`, SPL-5465); before that they read "FATAL no desk for" and section 3 of the gathered file said "(not read: ...)".

<a id="ws-doc-5af882b9-82ca-40ba-a468-e9d732595220"></a>
## 7 The data rule

Owner rule (2026-10-08, msg 803c3b38, spec 110 D2), extended by the owner on
2026-10-11 (t1 `ee1e58d5`, msgs 26117740 and 474f32a0) and on 2026-12-09
(t1 `bc110159`, msgs 6bc5e849 and b846aec4: agy): work that carries
**personal data or secrets** (credentials, keys, customer data) goes to a
**claude, grok or agy** lane (or mistral, as before), **never to qwen**. The
rule's one home is the global rule `20-spawn-an-agent.md`
([fleet-rules-index.md](fleet-rules-index.md) section 2); where this page and
that file disagree, the home wins.

| the work touches | lane | `do_spl_lane_mix` |
|---|---|---|
| credentials, keys, tokens, passwords | claude or grok (or mistral) | `LANE_MIX_KIND=secret` |
| personal data: email addresses, phone numbers, names, a person's messages | claude or grok (or mistral) | `LANE_MIX_SENSITIVE=1` |
| a customer's private code or data | claude or grok (or mistral); the lane writes under `/var/spool-hub/dispatch/<topic>/work/` or in a private repo, never in `csi-spl` | `LANE_MIX_SENSITIVE=1` |
| none of the above | any vendor the split picks | |

Whatever the vendor:

- a brief never names a credential path and never holds a secret value; the
  lane reaches its key through the documented action;
- `csi-spl` is a PUBLIC repository: no customer, workspace or person names,
  no hosts, no tokens in a commit or a spec
  (`cd csi-spl-iac && ./run -a do_check_dist_hygiene`);
- personal data stays in its own workspace; a post never carries it into
  another;
- a customer's content goes into that customer's PRIVATE workspace docs or
  a private repo. Rewriting public history, or making a repository private,
  is the owner's decision alone.

<a id="ws-doc-5f745821-7db2-455c-9b8e-835134c4a95f"></a>
## 8 Escalation

| what | to | how |
|---|---|---|
| a decision, an approval, a prd operation your harness refuses, a role or member change, closing an agent | the orchestrator (`--to orchestrator` resolves the orch lease holder on any box) | ONE message, `--kind task`: who asked, where (workspace, topic, msg id), the exact words, what you think it needs. Keep the topic; post the outcome |
| a question only the owner can answer | the owner, in the topic | apply `22-ui-forms-for-user-input.md` (take the recommended option at once and inform him; wait only on its named exceptions with `DESK_KIND=blocker` and one recommended action); never an option menu on something a standing order already settles |
| a red CI run you did not cause | the lane that caused it | `--kind note` with the run id and the failing job |
| an ask to the orchestrator nobody answered | nothing more | asks are tracked (`do_spl_ask_*`): re-raised after 15 min, sent to the owner after 60 |

- **Decide mundane things yourself, day and night:** queue order, keep or close an issue, how to split work, which vendor, a retry, archiving — decide, do it, and tell the owner what was done and how to change it (no form, no waiting); ask first only for critical decisions (his own sign-in, spending, outside email, cloud setup changes, and calls reserved for him by rule); a lane that is unsure asks you, not the owner. Home: [fleet-rules-index.md](fleet-rules-index.md) section 2 (`22-ui-forms-for-user-input.md`).

Two seats relaying the same owner post to one lane: one seat decides. Send
the other "I relay <msg> to <lane>" before instructing the lane, and settle
any crossing with ONE final message.

- **Destructive action lanes:** An accepted restore lane (or other destructive action) must not re-run the action while it exits. Stop and restore the same seat, then observe a 10-minute cool-down.

- **S4 Watchdog:** A lane that waits with one bash call longer than 15 minutes is restarted by S4. This drops instructions the old session had. Re-send them if this happens.

- **Report detail paths:** `kill-your-self-report.sh --result` gives a role seat (c-001..c-003) its own detail file per run, `reports/<id>-<UTC stamp>.md`, so a rotation never reuses or cites an older session's `reports/<id>.md` (SPL-8275). When the detail write is refused it prints no result and exits 1 (`FAILED to write the detail file ...`): send nothing that names that path; fix the write or pass `--detail-path` to a file you wrote.

- **Backing up untracked tests:** Read the copy's result before reporting the backup. A mode 711 file owned by another user needs a different copy (`sudo` and a `cmp` check).

- **Exit gate ACCEPTED:** An `ACCEPTED` line must come from a role seat or the spawner. An editor's line is refused, and a seat on the other box needs its own line from the spawner.

<a id="ws-doc-bf09aa57-889d-4d53-a77c-88b95187b0d3"></a>
## 9 Traps we hit

| trap | what happened | what to do |
|---|---|---|
| the split lease | 2026-10-11: (a) 07:59:55Z one box's fleet loop saw the other box's holder silent for 19 s and took dispatch. The other box's lease file still named its own seat until 08:00:49Z. This caused 54 s with two holders, plus two crossing orchestrator notes (ACTIVE, then STANDBY). (b) 09:16Z-09:55Z the lease stayed with a seat whose login had hit its weekly usage limit. It answered nothing, and two owner posts in a customer workspace waited 26-28 min. (c) 08:12:55Z a DNS failure on one box set the holder to `none@unreachable` for 17 s. | The lease FILE wins over any note. It must name your id AND your box AND be at most 180 s old; otherwise, go to standby. If a note contradicts the file, tell the orchestrator with the `lease.log` lines. If an owner post is older than 5 min while another seat holds the lease, hand it over AND escalate at once (section 5). Escalations go to the box named in `lease.orch`, never to a bare `c-001`. |
| the spec 128 leak | a request asked for a spec in `csi-spl` about a customer's private code; the brief copied it, and 18 commits describing the customer's private kit and live host landed in the public repo (2026-10-11) | a request that names private customer code AND a `csi-spl` path contradicts itself: the brief says "push nothing to csi-spl" and the work goes under `/var/spool-hub/dispatch/<topic>/work/`. Check before spawning |
| accepting without a CI verdict | 2026-10-11: every master wf 10 run since about 07:00Z was cancelled while QUEUED (`gh run view <id> --json jobs` empty), so "CI green" did not exist; three results (M2, M3, M4) were accepted on local proof plus scanners, and M2 was wrong | Say "wf 10: no verdict exists" in the `ACCEPTED` line. Use the lane's branch-dispatch run (its jobs must name the lane's tests). Run the repo's convention tests yourself (section 4). |
| the M2 loader red | M2 (bfbc7c638) added a SECOND action (`do_spl_desk_check_mutes`) to an existing file (`spl-desk-check.func.sh`). `./run` resolves one action per file, so the cron that called it every minute only logged a WARN: the 24 h mute alarm never ran in production. It was accepted on the lane's own tests while master CI had no verdict; a later lane's branch run caught it (`run-loader-convention.tst.sh`), and the action moved to its own file | a new `./run` action: run `run-loader-convention.tst.sh` and call the action once through `./run -a <action>` (dry) before accepting; a cron change: run the cron line once by hand on each box |
| the vacuous test assert | a restarted lane added a second commit (1626729e0) to a test (`spl-desk-cron-checkout.tst.sh` 5.1) that compared two grep results: both empty when nothing changed, both the same line when something did, so it passed either way. The lane's own control (5.2) tested something else and stayed green. Caught by planting the fault by hand (new assert PASS, old assert FAIL); reverted | Do not trust only the lane's control. Plant the fault yourself in a scratch copy (`git archive origin/master` into your scratch dir, never a worktree) and watch the assert go red. |
| "landed" is not Done | a lane was about to be closed on "landed" while the dispatcher had already sent it back (its numbers 500x off, raw output missing) | relay a lane result as "for your Done verdict"; close only after `ACCEPTED` |
| an empty or clobbered commit | one lane landed an empty commit; another reported "+47/-0" over a file it had cut down | `git show --stat <sha>` and `wc -l` before accepting |
| `--ack` swallowed a result | a lane result arrived between `recv` and `recv --ack` and was archived unread | list right before acking; when a lane says it reported, look in your `archive/` first |
| a filtered send hid a refusal | `spool-send.sh ... \| grep delivery` printed nothing, the send had been refused, and the reviewer was never asked | read the send's last two lines unfiltered |
| a backtick in `--body "…"` | the shell ran it as a command and the message arrived garbled | `--body-file <file>` |
| two seats relayed one owner post | four contradictory messages reached one lane within seconds | one seat relays; the other says so |
| a Qto doc link that opens nothing | 2026-12-12: a post linked a Qto doc as `/docs?doc=<id>`, the repo-docs page, and the owner saw nothing (owner msg 11c829ea); another link showed a parent page that only lists its children, so the feature looked empty | a Qto doc link is `https://<ws>.<base domain>/workspace/docs?doc=<id>&view=doc`. Before linking a doc to show a feature, open it and check it holds content of that kind |
| a review that ran only the target tests | 2026-12-12: SPL-7775 passed its review, then failed the full gate on the hygiene test `TestExportedDocs` | a review of hub API code runs the full suite, `bash csi-spl-api/src/bash/tests/run-all-tests.sh`; put it in the reviewer brief's Check list |
| review-go holds rc 6 | 2026-12-12, several cases: the grok or agy reviewer sat on another box, so its log was there and `do_spl_review_go` held with rc 6 (all rc 0 when checked there; the red control rc 3) | ask that box's orchestrator to run `do_spl_review_line_check` before the GO; the review rule's home: `rounds-rulebook.md` 2.7.2 |
| posting after a lease handback | 2026-12-12: after a handback the other holder had already answered in the topic | read the topic before you post in it |
| "queued" before the ask existed | 2026-12-12: a first enqueue often fails with `no ask <id> in this fleet's book` (hub lag) and succeeds on a retry after about 15 s | never tell the owner "queued" before the enqueue printed OK with an ask id |
| a paused lane that lost its agent | an owner-chosen feature (SPL-7594) was paused on 2026-12-10; at the resume its agent was gone, and it stayed unlanded with nobody saying so | at a resume, list each paused lane's branch and whether it is on master |
| unfinished work called "built" | 2026-12-12: SPL-7594 was described to the owner as "built" while its agy review had FAILED (owner msg 686d9eda) | before describing unfinished work to the owner, read its review result and state it: PASS, FAIL or none, with the check that gave it |

| the split lease (shadow) | A shadow seat reads the lease from the feed's notes, not the spool root. | No age is defined for a lease note; trust the lease file when you can read it. |

| 429 fencing (maxScale >= 2) | Both leases can become none@unreachable in the same minute the hub returns 429, and spec 102 fences both boxes. | The recovery and who may restart prd is an open owner decision (maxScale >= 2). |

<a id="ws-doc-08c0e5bb-57c7-42b3-859c-c8ef952d5c9d"></a>
## 10 Gaps for a non-Claude seat

These parts of today's setup still assume a Claude seat; a Grok seat works
around them as shown until they are vendor-neutral. The Grok shadow run
(lane B of `ee1e58d5`) lists the rest.

| part | today | a Grok seat |
|---|---|---|
| `/spawn-an-agent`, `/claude-spawn`, `/grok-spawn` | Claude slash commands | section 6, steps 1-5, as shell |
| `/exit-clean` | a skill the lane runs on `ACCEPTED` | unchanged: it is the lane's, not yours |
| the lease's "able" check | reads the seat's pane footer (spinner, usage-limit banner, modal) | to be confirmed by the shadow run |
| hourly rotation | restarts the seat's session and waits for its ack | to be confirmed by the shadow run |
| memory files | `~/.claude/projects/*/memory/` | this page and the role spec carry what the memory held; the traps above come from it |

<!-- version: 0.2.0 · updated: 2026-10-11 · with the master dispatcher's additions -->

- **Shadow feed limitations:** The feed has no pane footer, so confirming "able" cannot be done from the feed alone.
