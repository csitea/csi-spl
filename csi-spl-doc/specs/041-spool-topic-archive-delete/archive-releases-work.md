# What archiving does to the work (SPL-4955)

Addendum to [spec 041](spec.md).

The owner, HUM-10, msg 51465f86, 2026-11-07:

> once the end user has archived a discussion the dispathers must send it to the orchestrator
> to release the lanes used by it , and if there is somethign else to be done to create an
> additional discussion to complete the tasks on the archived discussion if there were any

All of it is code on the box, not a dispatcher's judgement. Refusing human input in an
archived discussion is another lane's work and is not described here.

- **A queued row is not placed.** At take, `do_spl_spawn_place` reads the archive state of
  the row's discussion, else of its `dispatch-<topic8>` or full-id topic
  (`spool lane --archived --topic <id>`, the hub's `lane_op archived` naming a topic). An
  archived one declines the row with the reason `discussion archived: ...`, tells its sender
  and the holder, and takes the next row in the same tick. The sender requeues a row that
  should live on. A failed read places as before, with one WARN; a binary or hub older than
  this ignores the topic and answers lanes with no stamp: placed as before, with one WARN.
- **A placed lane carries its binding.** A launch writes `Ask-Topic: <topic>` into the brief,
  so a brief that names the topic only in prose still binds (t1 2e46fcb6: c-702's brief said
  "t1 topic 2e46fcb6", and the 5-minute run skipped it).
- **A bound lane is released.** `do_spl_archived_seats_free` reads `Ask-Topic:`, then a
  `Task:`, `Topic:` or `Discussion:` line. A line whose value starts with `none`, `n/a`, `na`
  or `no topic` (any case, `**Topic:** None` too) binds no topic, even when it quotes a topic
  later on: "Topic: none live (owner topic 476aff8f archived 11-05)" is a lane with no topic on
  purpose (SPL-5266), and so are "Topic: n/a (was <t8>)" and "Topic: no topic, <t8> archived"
  (SPL-5273). A word that only starts with those letters (`nominal`, `notes`) still binds. A freed lane's open issue goes `onhold`, no longer
  `diss`: it is work left over, not work thrown away. An issue already `done`, `diss` or `qas`
  stays as it is: a hold neither reopens finished or discarded work nor takes it out of review.
- **A lane whose issue moved to a live discussion stays (SPL-8069).** The brief binds a lane
  to a topic, but its issue may have moved on: HUM-10 asked twice why a discussion still showed
  a lane whose work had moved (2026-12-15), and since SPL-9614 the same match would close it.
  So before a lane is freed or its work saved, its open lane issue (`lifetime/issue`, no
  `issue-end`) is read once on the hub, in its own workspace:
  `ISSUE_STATUS_LINKS=1 ./run -a do_spl_issue_status` lists its discussions with their state,
  the workspace's issue backlog left out. A link to a live discussion other than the archived
  one makes the lane a skip line naming the issue and that discussion's first 8 digits; the
  hub's archive keeps such an issue open by the same rule (SPL-8715). No issue, a `done`, `diss`
  or archived issue, or only archived or gone links: freed as before. A brief with
  `Issue-Role: shared` stays only once its issue no longer links the archived topic: a shared
  issue linked to it and to a live one still frees the lane, or a shared issue would keep every
  lane of it alive as long as any topic lived. A read that fails or answers no discussion frees
  nothing that run (one WARN); a later run decides. Only a lane about to be freed is read, so
  the 10-second tick makes no read for the others. Test: `spl-archived-seats-free.tst.sh`
  case 18; `spl-issue-status.tst.sh`.
- **An archive frees lanes only once it has settled.** `do_spl_archived_seats_free` frees a
  lane only when its topic's archive has held `ARCHIVED_SEATS_SETTLE_SEC` seconds (default 30,
  0..86400; SPL-9614, owner HUM-10, msg 0818a9e4: "after 30 seconds of the archiving"). A
  younger archive is a skip line of the run, and so is a lane whose archive stamp is empty or
  unreadable; a topic put back inside that time is no longer in the hub's archived answer, so
  no later run frees its lanes (2026-11-10: a topic archived and put back 23 s later). The
  follow-up below keeps its own, longer wait (`ARCHIVED_FOLLOWUP_SETTLE_MIN`, 10 minutes); up
  to SPL-9614 the two shared that knob (SPL-5324). The lanes of one run are closed side by side,
  up to 8 at a time. A lane with unsaved work is saved first, in its own close step
  ([below](#saving-a-lanes-work-before-a-close-spl-9613)).
- **A seat that answers a whole workspace is never closed by one topic.** Skipped: role seats
  (001-003), a brief whose heading says "standing ... seat", an id seated on desks of 2+
  workspaces, or on a desk box other than this box's own. One desk dir on this box's own desk
  is a plain lane, and is freed.
  The desk walk reads every user's root of the box: a root the cron's user cannot enter (0700) is
  read as its owner, and one it cannot read at all gets a WARN.
- **The free step ticks every 10 s, on its own.** The box cron row `archived-seats-tick`
  (`archived-seats-tick-cron.sh`) starts once a minute and runs the action at second 0, 10 ..
  50 under its own lock, so a close starts at most about 10 s after the archive has settled
  while a tick takes under 10 s. A tick that outlasts its minute (a slow close) makes cron skip the next
  start, so the loop then covers that minute too; an archive made during such a close waits for
  its end. A run that is 10 minutes old ends with the minute it is in, and cron's next start
  takes over (SPL-10064). The CPU guard never sheds this row (`cron-no-stack.md` section 4). A failed tick is logged and the loop goes on. The 5-minute row `archived-seats-free` keeps the two slow steps (the
  follow-up and the queue park); it frees lanes itself, with a WARN, only where no tick ended
  clean in the last 10 minutes (the new row not installed there yet, or failing).
- **A tick with nothing to close only asks the hub (SPL-10329).** The first tick of a run starts both
  actions and keeps their two hub reads as a small script (`ARCHIVED_SEATS_ASK_FILE`); the next ones, at
  most 5 in a row, make only these reads. Two empty lists end the tick. A lane in either, a failed read or
  any other answer starts both actions in the same tick, so a close starts as early as before. Numbers:
  `csi-spl-doc/specs/206-delivery-throughput/sat-cron-cpu-20270101.md`.
- **Declined rows only since SPL-5284; issues follow at archive time.** The issues now follow
  their discussion in the hub (section "An issue follows its discussion" below), so
  `do_spl_archived_followup` drops every issue line it reads (`ARCHIVED_FOLLOWUP_ISSUES=1` brings
  the old issue move back, for a hand run). It still carries on the queue rows the placer declined
  because of the archive: the owner asked for that carry-over (msg 51465f86), and dropping it
  needs the owner (holder c-002, R7 c-574 W2). It runs in the same
  cron on every box, for topics archived after that box's first run (forward-only). Per topic
  it posts one new discussion in the archived topic's channel, under the dispatch lease holder's
  id, naming the old topic and listing the declined rows; before SPL-5284 each issue was also
  linked there, then unlinked from the old one. `journal.tsv` keeps old -> new, so a crash between the post and the links never
  posts twice. A post that fails sends one blocker to the orchestrator, and is retried every run.
  The new discussion's title (its opening line) is `leftover from "<title of the archived
  discussion>"`, that title being the opening of the archived topic's first message as the WUI
  shows it, at most 100 characters (owner HUM-10, 2026-12-03; before it: "Left over from an
  archived discussion").
- **A held channel gets no follow-up.** Where nothing may post on its own, the code does not:
  a channel with `no-auto-post` in column 7 of the box map `<spool root>/channel-rules.tsv`, every
  channel of a workspace with a `*` row, a sole seat that is not the holder here, a box whose
  map is missing or unreadable, or a column 7 other than that word, empty or `-`. No post, no
  reply, no link change: one blocker to the orchestrator names the workspace, the topic and what
  was left, once per topic, under its own key in `failed.keys`, so an earlier blocker of the topic
  does not swallow it. The map is
  box-side, never in git: a channel name can be a customer's. A row declined later on such a topic
  stays with its sender and the holder.
- **The map has a named action** (SPL-5146), `do_spl_channel_rule`, never a hand edit. Check, the
  default, reads and changes nothing: `cd csi-spl-orc && ./run -a do_spl_channel_rule`, on each
  box. Exit 0 is fine; 2 is a map that is missing, unreadable or has a bad row; 3 is a stale map:
  older than `CHANNEL_RULE_CHECK_NOT_BEFORE` (default 2026-11-07T05:58:00Z, when the first holds
  were written), holding nothing, or without a hold named in `CHANNEL_RULE_CHECK_WANT`
  (`<tenant> <channel>,...`, from env so that no name reaches git). A map restored with a new
  mtime that still holds something is seen only through `CHANNEL_RULE_CHECK_WANT`.
  `CHANNEL_RULE_CMD=set` writes one row from env, a dry run unless `DRY_RUN=0`.
  It takes `<map>.lock`, the lock of the map's other writer, around the read and the rename,
  waits `CHANNEL_RULE_LOCK_WAIT` seconds (default 30), and exits 1 if the lock is still held. It
  also exits 1, the map unchanged, for a user who could not keep the file's owner: run it as the owner.
  Such a user leaves no lock behind, and `set` opens an existing lock read-only, so a lock of another user does not stop it.
- **A map that cannot be read holds, with an alarm.** Missing or unreadable: every channel reads
  as held, and the log and the blocker say `ALARM`. A map with no row for a channel leaves it
  free. A `*` row without the word in column 7 is malformed, so it holds too.
- **One box posts for a topic.** The holder's box when the hub's roster has the holder's id on
  it in that workspace, else the first such box by name, so every box reads the same answer. A
  box's desk may be under another user's state root, 0700 (measured 2026-11-07 on one box: t1 under the box user's,
  two others only under the agent user's), so the box finds the user whose root holds the live seat (a non-empty `pinned`, not a stub)
  and runs the post, the reply and the links as that user. A desk is seated with the workspace's
  root key, so this run never seats one. No box in the roster
  and no desk here, or no desk on the box the roster names: no post, one blocker, and the run
  stays green.
- **"Unfinished" means** an issue linked to the topic with status `eval`, `todo`, `wip`,
  `blocked` or `onhold`; not archived; not an epic or feature; no `answer` label; title not a
  standing seat's, nor a reviewer seat's (`Seat brief: R7 review ...`, `Lane brief: R7 review ...`:
  the work it reviews has its own issue); every other discussion it links is archived too. Also a
  row declined for the archive in the last hour, bound by its discussion or its topic, in full, as
  8 hex or as `dispatch-<topic8>`. A row declined after the follow-up was posted is added to that
  discussion once (`rows.seen`), answering the archived topic's last human; a topic with no human
  leaves it with its sender and the holder. A workspace's default discussion is never followed up.
  Test workspaces are skipped. A lane kept because its work could not be saved is named in the blocker, not listed.

## Requirements

| id | requirement | status |
|---|---|---|
| FR-AW-001 | a queued row whose discussion is archived is declined, not placed; its sender and the holder are told | Implemented — SPL-4955 |
| FR-AW-002 | a lane bound to an archived topic by `Ask-Topic:`, `Task:`, `Topic:` or `Discussion:` is released, its open issue `onhold`; a seat that answers a whole workspace is never closed by one topic | Implemented — SPL-4955 |
| FR-AW-003 | an archived topic with queue rows declined for the archive gets one new discussion in its channel, listing them (declined rows only; issues follow at archive time, FR-AW-004) | Implemented — SPL-4955; issue move superseded by FR-AW-004 — SPL-5284 |
| FR-AW-004 | archiving a discussion closes its open issues (`diss`) in the same transaction, except an issue that also links another live discussion ([spec.md section 8](spec.md#8-an-archive-leaves-open-an-issue-moved-to-a-live-discussion-spl-8715), SPL-8715); unarchiving puts each back to its previous status unless it was changed in between; deleting it deletes its open issues; any ONE linked discussion decides; a channel archive (its creator's, or an admin's from the workspace settings), unarchive or delete does the same for its topics | Implemented — SPL-5284 |
| FR-AW-005 | each closed or reopened issue gets an `issue` update frame and one comment naming the discussion, on the topic, box and channel paths alike; a deleted one an `issue` delete frame | Implemented — SPL-5284 |
| FR-AW-006 | uncommitted or unpushed work never keeps a lane of an archived discussion or issue open: it is on `wip/<agent id>-<issue key or topic8>` of origin, proven, before the close; work that cannot be saved keeps the lane open, named with the reason | Implemented — SPL-9613 |
| FR-AW-007 | a live lane whose own issue is archived is saved, then closed and retired once the archive has held 30 s (`spl_park_settle_sec`), at most one 10-second tick later, by one hub read per box; a role seat, a standing or workspace-wide seat and a landed (`done`) issue's lane are not | Implemented — SPL-9613; measured 30 to 39 s, n=5 |

## An issue follows its discussion (SPL-5284)

The owner, HUM-10, t1 fcf09921, 2026-11-11:

> (a081dcf2) Once a customer closes a discussion, all of the open issues should be changed to
> this status and closed as well. If he happens to unarchive or undelete, the same goes for the
> deletion operation. If the customer deletes a discussion, then all of the open issues should be
> deleted as well.
>
> (eae27b5d) Respectively, if the customer then reopens a discussion, all of the issues which are
> related to it and which were in this status should be reopened and changed back to To Do or Work
> in Progress (whatever the previous status was).

Poll 063a4bdd (same topic): an issue linked to several discussions follows any ONE of them (1 B;
since SPL-8715 an archive leaves open an issue that also links a live discussion, owner msg 3a74f48a,
[spec.md section 8](spec.md#8-an-archive-leaves-open-an-issue-moved-to-a-live-discussion-spl-8715));
a deleted discussion deletes its open issues, it no longer moves them to the backlog (2 A); a
discussion undelete is its own lane (3 A).

It is the hub, in the store transaction of the discussion's own change, so the two never disagree
(`internal/store/issue_follow.go`, rdb `0282_issue_discussion_closes.sql`):

- **Open** is `eval`, `todo`, `wip`, `blocked` or `onhold`. `done`, `diss` and `qas` stay as they
  are. An epic or a feature is never closed by one discussion (its children have their own), nor
  through a link from another workspace (SPL-5126), nor an issue already archived or deleted.
- **Archive** (`PUT /v1/messages/{card}/archive`, the box's archive, or a channel archive:
  `PUT /v1/channels/{channel}/archive` or the admin's `DELETE /v1/tenant/channels/{channel}`): each
  open issue the topic links goes to `diss`; `issue_discussion_closes` keeps its previous status
  and the `canceled_at` it was given.
- **Unarchive** (the `DELETE` twin, or a channel unarchive): each issue that archive closed goes
  back to the kept status, when it is still `diss` with that same `canceled_at`. An issue changed
  by hand in between keeps the hand change. The kept rows of the topic are dropped either way.
- **Delete** (`DELETE /v1/messages/{card}/topic`, or a channel delete): each open issue the topic
  links is soft-deleted (`deleted_at`), its status and link kept for a discussion undelete.
- **Who is told:** every open tab gets an `issue` frame (update, or delete with the key), and each
  closed or reopened issue gets one hub comment naming the discussion as `/t/<task id>`, who did it
  and when. A deleted issue gets the frame only.

This replaces the follow-up's issue move (FR-AW-003): one box cron runs `do_spl_archived_seats_free`
(and the lanes pass of `do_spl_archived_queue_park`, SPL-9613) every 10 s, another `do_spl_archived_followup`, for the declined queue rows only.
The hub closes issues the old follow-up left alone: one with the `answer` label, or a standing or
reviewer seat's own issue, when it links the archived discussion (any ONE linked discussion
decides, poll answer 1 B).
A freed lane's issue that the hub already closed is `diss`, which that run leaves as it is.

<!-- version: 0.3.1 · updated: 2026-11-11 -->

## The follow-up keeps the priority (SPL-5147)

`do_spl_archived_followup` gives the new discussion the archived one's stored priority, so a queue row re-homed there keeps its place. It calls the agent issue op `inherit-priority` (`spool issue inherit-priority --from <archived> --to <live>`, action `do_spl_topic_inherit_priority`). The caller names no number. The hub copies the row only within one workspace, refuses unless the source is archived and the target live, refuses (`not_followup`) unless the target's opening post names the source as `/t/<source id>`, as the follow-up post does, writes nothing when the source has no row, and keeps a priority the target already has. Any other priority write stays `PUT /v1/topics/{task_id}/priority`, a member session's.

A copy that fails does not stop the move: the issues still go to the follow-up, the run fails, and ONE blocker names it. The archived topic then has no rows left, so the copy is kept in `<state dir>/inherit.pending` and later runs try it again until it takes. A `not_found` answer (the hub may not have stored the follow-up yet) is tried on at most `ARCHIVED_FOLLOWUP_PRIORITY_RUNS` later runs (default 12), then it is a final refusal (SPL-5818). A final refusal (`source_not_archived`, `target_not_live`, `not_followup`, or `not_found` past that bound) is not kept: its blocker is the record. A blocker whose send fails waits in `<state dir>/blocker.pending`, and every run sends it first until it goes (SPL-5849).

## A gone issue and an archived follow-up end the retry (SPL-5244)

A deleted issue is not work left: the read skips an issue with `deleted_at` set, as it skips an archived one. A move the hub refuses `not_found (no such issue)` (the issue was deleted or archived after the read) is final: ONE blocker names it, its key `move:<ref>` goes to `<state dir>/failed.keys`, and later runs skip that issue instead of a WARN every run. A follow-up that was itself archived and followed up is not a move target: `journal.tsv` keeps each hop, so the issues go to the last discussion of that chain (no hub read; a cycle or 20 hops ends the walk), and that later hop takes no priority again, since its own follow-up already copied it. When the chain's last discussion is archived too, the next run follows it up once like any other archive.

## What counts as archived, and when (SPL-5259)

`do_spl_archived_followup` reads "archived" as the hub does (`store.TopicArchived`, the check behind `source_not_archived`): a row of the topic carries `archived_at`. The hub stamps only a topic's opening card (any other message is refused `not_a_card`) or every row of an archived channel, so a reply or a poll card never archives a discussion. An archive is followed up only after it has held `ARCHIVED_FOLLOWUP_SETTLE_MIN` minutes (default 10, at most 1440); the cron runs every 5 minutes, so a follow-up comes 10 to 15 minutes after the archive. A topic put back inside that time is read as live again and gets nothing.

Why: on 2026-11-10 a customer archived the csi-rel topic 637bfd01 at 11:25:18Z (`PUT /v1/messages/<its opening card>/archive`, hub log `topic archive` archived=true) and put it back at 11:25:41Z (`DELETE` on the same card, archived=false). The follow-up had read the archive and posted its new discussion at 11:25:39Z, moving five open issues off a live discussion; the hub then refused the priority copy `source_not_archived`.

## One read: a box's lanes whose issue is archived (SPL-9613)

The hub's `lane_op archived_issues` (lane object `{"agent_box": "<b>"}`) answers, in one frame, the open lanes of that box whose own `issue_key` is archived: the row of `lane_op archived` plus `issue_status` and `issue_archived_at` (RFC 3339, UTC). It writes nothing. The CLI: `spool lane --fleet <f> --archived-issues --box <b>`. The lanes pass of `do_spl_archived_queue_park` calls it on the 10-second tick ([below](#an-archived-issue-closes-its-lanes-spl-9613)).

- **A done issue is answered**, with its status: a landing closes and archives it, and the box decides (that lane waits for its ACCEPTED).
- **A doubt answers no row**: no key, a live or deleted issue, a lane that is not open, a key of no workspace or of more than one. A key is a workspace's when it has its prefix and a number that workspace has handed out: workspaces that never set a prefix all share the default one, so the prefix alone would not tell them apart. A box of the operator workspace reads every workspace, archived ones included (an archived one keeps the numbers it handed out, so a key it shares stays a doubt), any other box its own only. A key is matched with a workspace's present prefix.
- **A failed read refuses the whole frame**, never a short list. A hub older than this answers `bad_frame`, so "not there yet" is told apart from "no lane".
- **Cost**: the workspaces' prefixes and last numbers once per frame, then one issue read per distinct key.

Code: `internal/hub/box_lane_archived_issues.go`; tests `box_lane_archived_issues_test.go`.

## An archived discussion or issue leaves the queue; put back, it joins the back (SPL-7085)

Owner HUM-10, t1 304a24f5, msg 0020748f: "once an issue is archvied ... it MUST be removed both from the queue and from the live status having lanes, and the resources it is occupying freed up, if un-archived, it would go at the back of the queue, based on it's prio". Before, a queued row of an archived topic stayed in line (and in Monitoring > Lanes as queued) until it reached the head, where the placer declined it for good; an archived issue changed nothing at all, since the hub's issue archive only stamps `archived_at`.

`do_spl_archived_queue_park` (csi-spl-orc) runs from the same 5-minute box cron, after `do_spl_archived_followup` (its lanes pass also on the 10-second tick):

- **Park** (the orch holder's box only): a queued row whose topic is archived (the placer's read, `spl_spawn_topic_archived`) or whose placement brief's `Issue:` key the hub answers `archived` / `auto-closed` (`do_spl_issue_status`) is declined with the reason `... parked (SPL-7085): it rejoins the back of its priority band once ... put back`, so it leaves the queue and the Lanes view at once. Its whole row (sender, topic, discussion, summary, placement, class, flag and its owner message, priority, the binding `topic:<t>` or `issue:<key>`) goes to `<spool root>/asks/.parked.jsonl` with state `parked` BEFORE the decline, and its sender is told on its task. The placer checks the head row the same way, by topic AND by `Issue:` key, every tick (`spl_spawn_place_drop_archived`; it loads the issue reads of `lane-issue.inc.sh` itself, so a standalone `do_spl_spawn_place` checks the key too), so a row archived between two cron runs is never placed. The journal line and its decline are written only under `<spool root>/asks/.parked.lock`, by the placer and by the action alike: one parked line per ask, and a row the other one parked first is left as it is.
- **Restore**: a parked row whose binding, and any other binding of its row, reads live again is put again as a new ask (an id derived from the old one) and enqueued with its placement, class and flag (`urgent`, or `bypass` with its owner message) through `do_spl_spawn_enqueue`; a topic paused meanwhile holds it at the placer. Its time in line starts then, so it is the last row of its priority band (the hub orders by priority, class, time in line). A dragged rank of its own (spec 153 3.22.7) is not carried; its discussion's priority is. The journal line turns `restored` and names the new ask; a row whose old ask is still queued (a stop between the journal line and the decline) is in line already, and its line turns `in_line`.
- **A finished job is not restored (SPL-10315)**: a parked row whose brief's `Issue:` key (own, or `Issue-Role: shared`) reads `done` or `diss` on the hub is not put back; its line turns `finished` with `issue` and `issue_state`, its sender is told once, and a later reopen of the issue does not bring it back (enqueue it again); a failed read keeps it parked.
- **Lanes**: a live lane on the box whose open lane issue (`lifetime/issue`, no `issue-end`) is archived is saved and closed: section "An archived issue closes its lanes" below (SPL-9613; before it, the lane was only named in a blocker). A lane of an archived topic is freed by `do_spl_archived_seats_free`, as before.

- **A landed lane is not named (SPL-7106)**, and since SPL-9613 not closed: an issue the hub answers `done` and archived (`issue-status<TAB><key><TAB>done<TAB>archived`, field 3 of `do_spl_issue_status`) was closed by its lane's landing, and its epic's auto-close archived the tree with it (`txAutoCloseEpic`; only the epic row is `auto-closed`). Every landed lane would read that way between its land and its ACCEPTED (SPL-7085's own author and reviewer were named, n=2), so the lanes pass skips it with one INFO line. An issue archived while not done (`wip`, `onhold`, `diss`: dropped, superseded, archived by the owner) is still named. Park and restore read it as before: a queued row on a done archived issue is parked, and only a `live` read restores it. Known limit: an epic the owner closes by hand as `done` closes its open children `done` and archives them too, so a lane under it reads as landed and is not named; telling the two apart needs a landed-commit check, not in this action.
- **Doubt parks nothing**: a read that fails or a hub too old for it parks, restores and names nothing (one WARN), and the next run reads again. This holds for each binding, its own one included: a row whose topic is put back while its `Issue:` key cannot be read stays parked, and an issue read that fails is told apart from a deleted issue (`not_found`).
- **One read for what did not change (SPL-10428)**: a run first asks the hub about all queued and parked rows in one topic read and one issue read, and skips each row that reads as before. A row that reads otherwise, or gets no answer there, is read again alone before it is parked or restored. A restore the enqueue refuses because the hub knows no discussion of the row leaves a mark (`<asks dir>/.parked.jsonl.refused.<ask id>`): it is tried again once the row's brief changes, else after an hour. Any other failed restore is tried on the next run.
- **The placer reads the brief's topics too (SPL-7213)**: its head check (`spl_spawn_place_drop_archived`) reads the row's topic and discussion, then every hub uuid on its placement brief's `Topic:`, `Discussion:` and `Ask-Topic:` lines (`spl_spawn_place_archive_topics`); the first archived one parks the row as above, with one note to the holder. A spool task id on a brief line (`dispatch-<t8>`, a bare 8-hex) is not read. Ask d715c84f (topic `dispatch-desk-stale-test-desks`, no discussion, its brief's topic archived 2026-11-26) was placed on 2026-12-03 because the row alone named no topic. The enqueue (`spl_spawn_q_enqueue_archived`, with the `SPAWN_PLACE` of that enqueue) and this action's park pass (`spl_park_why`) read the same topics through the same helper (SPL-7234): the enqueue refuses the ask with its one FATAL line, the park pass parks the row by `topic:<uuid>`. Tests: `csi-spl-orc/src/bash/tests/spl-spawn-place-archived-brief.tst.sh`, the SPL-7234 cases of `spl-spawn-queue.tst.sh` and `spl-archived-queue-park.tst.sh`.
- **A key is read in its own workspace (SPL-7212)**: park, restore, the placer's head check and the lanes pass read an `Issue:` key in the workspace the brief's `Workspace:` line (or a lane's `lifetime/issue-tenant`) names, through its row of the workspace map (`wr_row`); a key of the fleet's own prefix (cnf `env.hub.commit_issue_prefix`) reads in the lease's. Any other key with no workspace named, or a workspace with no map row on this box, is a failed read (one WARN: not parked, not restored, not named), never a read by its number in the lease's workspace: `CSI-152` read in t1 found t1's own done and archived 152 and parked a live owner row.
- **The follow-up carries no parked row**: `do_spl_archived_followup` lists only declined rows without `parked (SPL-7085)` in their reason. A parked row waits for its put-back instead of moving to a new discussion.

A row is parked on the first run after the archive, with no settle time: a topic archived and put back within minutes still sends its rows to the back of their band. Tests: `csi-spl-orc/src/bash/tests/spl-archived-queue-park.tst.sh`.

## Saving a lane's work before a close (SPL-9613)

Owner HUM-10, t1 2ae79d91, msg 0818a9e4, 2026-12-26: after an archive "all of its claims and resources, agents, and anything which is allocated to it must be closed". Unsaved work used to keep a lane open; `do_spl_lane_save_wip` gives it a safe place first. `do_spl_archived_seats_free` calls it for a lane of an archived discussion. `do_spl_archived_queue_park` calls it for a lane of an archived issue (below).

1. Everything unsaved goes in: the unpushed commits, the changed files, and the untracked files `.gitignore` does not cover. The commit is built in a temporary index, so the lane's own index, HEAD and files stay as they are. Its author is the repo's commit identity (the `Commits:` line of its `CLAUDE.md`, else the trunk's last author).
2. The secret scan of the pre-push lint (gitleaks, `do_sec_scan`) reads every commit that would leave. A hit, or a scan that could not run, refuses the save.
3. A plain push to `wip/<agent id>-<issue key>` (without an issue: `-<topic8>`), through the pre-push hook. Never master, never forced.
4. `git ls-remote` must show the pushed sha; only then does it print `OK SAVE-WIP`, the one line a caller may close on.

Refused with nothing pushed: a rebase or merge half done, a repo with no `.gitleaks.toml`, and an untracked file that never goes to a public ref (`STATE-*.md`, `.lane-state-*.md`, an image, a file over 1 MB: gitleaks reads no picture).

**In the archive pass.** The save runs in the lane's own background close step, as the box's agent user (`SPOOL_AGENT_USER`; the cron's user may have no push credential), at most 300 s:

- Saved and proven: the lane's issue goes on hold, the lane is closed and retired.
- Not saved (a refusal above, a failed or unproven push, a timeout) or a worktree git cannot read: the lane stays open, its issue is not touched, and the one blocker to the orchestrator names it with the reason. A failed save is tried again after 5 minutes.
- Other lanes of the run are closed meanwhile; a ninth lane starts when one of the eight running ends. The run ends with its last close, so an archive made during a slow save waits for that save.

Limit: an edit the agent makes between the save and the close, a few seconds, is not on the wip branch; it stays in the worktree, which the retire only lists for the disk sweep.

`do_spl_issue_status` prints an archived issue's `archived_at` as a 5th field.

Tests: `csi-spl-orc/src/bash/tests/spl-lane-save-wip.tst.sh`, `spl-archived-seats-free.tst.sh` case 14, `spl-issue-status.tst.sh`.

## An archived issue closes its lanes (SPL-9613)

The lanes pass of `do_spl_archived_queue_park` closes a live lane whose open lane issue is archived with the close of an archived discussion's lane: its unsaved work saved first (above), then `tmux-close-window.sh --agent <id> --retire`. It takes no `onhold`: the issue is archived. Never closed: a role seat, a standing seat, a seat that answers a whole workspace, and a lane whose issue is `done` (its landing closed it; it waits for its ACCEPTED).

- **A standing seat** is told by the one rule, `spl_seat_standing` (`lifetime/standing`, a `# Seat brief` title, the marker in the brief's body), which the lane rotation, the GC and the watchdog read too. A rule that cannot be loaded closes no lane.
- **Read again before the close**: a save takes up to 300 s, so right before the close the lane's issue key, `issue-end` and the archive's stamp are read once more. A difference, or a read that fails, closes nothing (one INFO line, a later run decides); the wip branch stays.
- **The wait** is one function, `spl_park_settle_sec`: 30 s (`ARCHIVED_PARK_SETTLE_SEC`), counted from the hub's `archived_at`. An archive with no readable time closes nothing; the lane is named.
- **30 seconds, plus at most one tick.** The 10-second tick (`archived-seats-tick-cron.sh`) runs this pass alone (`ARCHIVED_PARK_ONLY=lanes`) after `do_spl_archived_seats_free`. Its candidates come from one hub call, `lane_op archived_issues` (above), whatever the number of lanes; only a lane about to be closed has its issue read once more. Measured 2026-12-27 from the archive's stamp to the closed window: 30, 33, 35, 37 and 39 s (n=5; the real tick, action and wait, on a fixture lane in its own tmux server; the hub's answers and the retire were stubs). The real hub call took 0.4 s (n=3). Lanes are closed one after the other, so a save (up to 300 s) or a slow close delays the next lane.
- **One pass at a time**: the tick and the 5-minute job take one lock, `<spool root>/asks/.lanes.<box>.lock`; the second pass closes nothing.
- **The fallback**: on a box whose `spool` CLI, or a hub that, does not know the read, the tick closes nothing and the 5-minute job reads each lane's issue with its own call, as before: 30 s to 5.5 min there. A read that fails closes nothing in either.
- **The hub's row must agree with the lane**: when its `issue_key` is not the key in the lane's `lifetime/issue`, the lane stays open and is named. A live lane with no hub row, or none with a key, is not in the answer, so it is not closed.
- **Still open**, named with the reason in one blocker to the orchestrator, once per lane and issue: a failed save (as above), a failed close, no archive time, another key in the hub's row.

Tests: `spl-archived-queue-park.tst.sh` case 3, `archived-seats-tick-cron.tst.sh`.

