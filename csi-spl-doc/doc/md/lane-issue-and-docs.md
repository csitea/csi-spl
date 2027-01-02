# Lane issue and docs: how the rule is enforced

> Generated from qto doc `eda81f36-f08f-436c-b370-48eecdc55aec`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The rule's one home is the fleet fragment
`csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/27-lane-issue-and-docs.md`,
rendered into every seat's global `CLAUDE.md` (and `AGENTS.md` for vibe).
This page says what code enforces it, and how to use it. It homes no rule
([fleet rules index](fleet-rules-index.md)).

Owner, HUM-10, t1 topic 5ea2e615 (2026-10-12), in order: msg 5b6f2aa7 (the
agents "have been implementing the features without actually going through the
whole process of any certain issues, changing the statuses of the issues,
keeping track"), msg 5c4c410e ("too cowboy a way to work"), msg 346238a8 ("the
concrete decision on what needs to be done and the tracking of the statuses
must be reflected in the issues ... making sure that the documentation is kept
up to date as well"). And: orchestration is code, not intelligence.
Then spec 135 section 9 (`csi-spl-doc/specs/135-work-process/spec.md`): Q1 A
(msg 2ec08981, every discussion an agent takes gets an issue from the first
answer), Q2 (msg f2c24a7b, an issue holds condensed state and links the
discussion; it does not become one), Q3 A (msg e2a3f127, `done` when the
closing commit lands), Q4 A (msg 910b14c9, the source link and the restart
card at the top of the description, the key posted back in the topic, no
migration; the source link is an enforced link since SPL-1593, section 0.2).

<a id="ws-doc-d435f230-282c-4ef0-a51c-601fb1aa6381"></a>
## 0. A discussion's issue, at the first answer

Whoever takes a discussion files its issue with the first answer (no lane
needed): status `eval`, the taker assigned, the topic linked, the card (0.1)
on top, the key printed and posted back in the topic. An evaluation or an answer to the owner is an
`answer` issue (`LANE_ISSUE_ANSWER=1`, label `answer`). Acks, chatter and
announcements file none (no `LANE_ISSUE_TITLE`: refused).

```bash
cd csi-spl-orc && AGENT_ID=<taker> LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=<topic uuid> LANE_ISSUE_TITLE='<the work>' LANE_ISSUE_ANSWER=1 DRY_RUN=0 ./run -a do_spl_lane_issue
```

<a id="ws-doc-fa5a0388-7fa7-451f-a746-4b5a794e8fb8"></a>
### 0.1 The card and the key in the topic

Every issue this code files (0, and 1.1 with no key) starts its description
with the spec 135 section 7.1 card, the owner's words below it:

    ## Source
    /t/<topic uuid>

    ## Restart
    - key: SPL-n
    - spec: <the brief's Spec: folder, else the first csi-spl-doc/specs/NNN-slug it names>
    - scope: the brief of lane <id>
    - must not touch: <the brief's first "not touch" line, or see the brief>
    - test: see the brief
    - last citing sha: none
    - next: <one line>
    - open question: none
    - docs: none yet

The five required attributes ([issues](../help/issues.md) section 7) are not in
that text: the create sends each as its own field (`--context`, `--scope`,
`--acceptance`, `--anchor`, `--type`; `spl_lane_issue_attrs`), and a brief's own
line of one, e.g. `Scope & Non-Goals: ...`, moves into its field.

The key is unknown until the create, so a second `update` writes it into the
card. Then the filing desk posts the key in the topic
(`do_spl_desk_reply DESK_TASK=<topic>`), in the state of how-to-post.md rule
15 (SPL-6912):

- a placement (1.1), whose lane is already building:
  `**In progress** (lane <id>, since <HH:MM>Z): tracked as **SPL-n**: <title>.`
  A lane another box asked for (`spawn-remote.sh`) is noted by the desk of the
  box it runs on, since the hub takes a post only from an agent the posting box
  announces. That note names the lane's box and the dispatcher who asked
  (SPL-7922), so it does not read as a post of that box's own role seat:
  `**In progress** (lane <id>@<box>, asked by <id>@<box>, since <HH:MM>Z): tracked as **SPL-n**: <title>.`
- a row's issue filed at its enqueue (0.3.1), where no lane exists yet:
  `**Planned, not built yet.** Tracked as **SPL-n**: <title> (queued; its lane starts when a box has room).`
  Its placement then posts the first form.
- a discussion's first answer (0), where nothing is built yet:
  `**Planned, not built yet.** Tracked as **SPL-n**: <title> (lane <id>).`

`LANE_ISSUE_POST=0` skips the post. A failed card update or post warns and the issue stands. An
issue that is linked, not filed, is not rewritten (no migration). The lane
keeps its card current with
`do_spl_issue_update ISSUE_DESCRIPTION_FILE=<file>`.

A lane placed later from that discussion carries the key in its brief
(`Issue: <KEY>`), so it links that issue instead of filing a second one.

<a id="ws-doc-072a8acd-990f-4887-970d-02abf5618e3b"></a>
### 0.2 The issue links its discussion (SPL-1593, rdb 0194)

Every issue links to one or more discussions, enforced by the database
(issues-v1 §2.2; owner HUM-10, t1 fcf09921, msgs 3e75e13e, 62f96f94). The
card's `Source` line is what links it: the hub reads the `/t/` links of a
create's description when the create names no `discussions` (every `spool`
binary sends the card). `do_spl_lane_issue` takes the topic from
`LANE_ISSUE_TOPIC`, else the brief's first full topic id after "topic", else
its first 8-hex short id after "topic" or "dispatch-"; the hub resolves a
short id inside the issue's own workspace and links it only when exactly one
topic matches. With no topic, or one the hub does not resolve (no such topic,
an ambiguous short id), the issue links the workspace's default discussion
(every workspace, t1 included since SPL-6212: its "Issue backlog" topic) and one
`WARN brief <path> ...` line names the brief so it can be fixed. A placement
never fails on the link (c-002, dispatch-fcf09921 msg c5c7d032). Once filed,
the card's `Source` line carries the full id the hub linked, and the key is
posted back only in a named topic, never in the default one. Every further
`Topic: <full uuid>` line of the brief is linked to the issue too
(`spool issue link`, SPL-6096), so a row taken from an owner topic reaches it;
best effort: a refused link is one WARN line, never a failed placement, and a
dry run prints the call. A link does not reopen a closed issue: when the hub's
answer says the issue is `diss` or `done` (archiving a topic it links
can dismiss it, SPL-5284), `do_spl_issue_link` logs one `WARN <KEY> is <status>`
line with the `do_spl_issue_update ISSUE_STATUS=wip` command that reopens it,
and changes nothing (SPL-7753).

<a id="ws-doc-95b49ee8-d0f1-44d4-9ece-f6d87fa89181"></a>
### 0.3 No issue without an epic and a git spec (SPL-2355)

Owner HUM-10, t1 topic 7a98c2d1 (2026-10-17), msg ef77b762 ("you shouldn't
create issues without an epic and without a git spec. They should go hand in
hand") and msg 5863d0d6. Measured on prd by the dispatcher c-002 before the guard: of t1's SPL-2300..2353,
54 of 54 had no epic and 35 named no spec. So every level-2 issue this code
files names both, or nothing is filed:

- **The spec**: a folder `csi-spl-doc/specs/<NNN-slug>` that is a tree on
  `origin/master` (a miss fetches once). `do_spl_lane_issue` reads the
  brief's `Spec:` line, else the first such path in the brief
  (`LANE_ISSUE_SPEC` overrides; required for `LANE_ISSUE_OP=discussion`);
  `do_spl_issue_create` reads it from the description
  (`ISSUE_DESCRIPTION` or `ISSUE_DESCRIPTION_FILE`).
- **The epic** (the level-1 parent, sent as `--epic`): the brief's
  `Epic: SPL-<n>` line (`LANE_ISSUE_EPIC`, `ISSUE_EPIC`), else the spec's pin
  (`Epic SPL-74` in the first 40 lines of its `spec.md`), else the tenant's
  one epic titled `Spec NNN - ...`: the mapping of the spec import
  (`do_spl_spec_import_issues`), read with one `spool issue list --kind epic`.
  None or two: refused. `do_spl_issue_create` takes only `ISSUE_EPIC`.
- An epic or feature (level 1) and a child of `ISSUE_PARENT` need neither; a
  linked key (`Issue: <KEY>`) files nothing and is not checked.
- **At enqueue**: `do_spl_spawn_enqueue` with `SPAWN_PLACE=<vendor>:<slug>`
  checks the slug's brief file the same way before it queues, so the
  dispatcher fixes the brief first: `FATAL ask not queued: ...`, the ask stays
  open. There the epic must be on the brief or pinned in the spec (no hub
  read). A brief placed without that check (an ask queued before the rule, a
  hand spawn) is refused at placement: `do_spl_lane_issue` fails, so
  `spawn-window.sh` exits 12 and releases the id (1.2); the lane never starts.
- **The epic must be open** (SPL-2508). The hub refuses an issue under an
  epic that is archived or deleted (`unknown_parent`), and an epic closes and
  is archived by itself when its last open issue closes (SPL-1729). On
  2026-10-18 at 00:25Z the landed-fix closer moved SPL-2461 to done, which
  closed and archived its epic SPL-2372 while queued briefs still named it;
  each of them then failed at launch with exit 12, retried every 10 min, and
  the queue stalled behind them. Three checks now:
  - `do_spl_spawn_enqueue` reads the brief's epic on the hub
    (`do_spl_issue_status`): done, diss or not a live issue refuses the ask,
    `FATAL ask not queued: brief <file> names epic SPL-<n>, but ...: point its
    'Epic:' line at an open epic, or reopen SPL-<n>`.
  - `do_spl_spawn_place` checks the head row's brief the same way before it
    launches: a closed epic hands the ask to the orchestrator in ONE blocker with
    that line (the hand-off of a brief that needs judgement), nothing is
    launched, and the queue moves on. It checks the brief's `Origin-Issue:`
    key too (SPL-8128): done or diss hands the ask over the same way.
  - `do_spl_issue_close_landed`: a move whose answer says it closed the
    issue's epic (`epic_closed`) while a queued spawn ask's brief ON THIS BOX
    names that epic reopens it (unarchive, `wip`, a comment naming the asks).
    The closer runs on one box; a brief on another box is caught by that
    box's placer (above).
  A hub that does not answer refuses nothing; the launch still reports it.

The one FATAL line names the order and what to add, for example:

    FATAL refused, nothing filed: no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6): no spec folder named. Add a 'Spec: csi-spl-doc/specs/<NNN-slug>' line (a folder on origin/master) and an 'Epic: SPL-<n>' line

Existing issues are not touched here (their epics are linked by a separate
lane, owner msg 52da8fbb). Code: `li_epic_spec`, `li_brief_epic_spec`,
`li_epic_closed`, `li_brief_epic_closed` in
`spawn-agents/lib/lane-issue.inc.sh`; `spl_lane_issue_guard`;
`spl_issue_create_epic_spec`.

<a id="ws-doc-0b63b584-1dff-4d61-9259-dc6b7110a64b"></a>
### 0.3.1 A queued row has its issue from the enqueue on (SPL-8780)

Owner HUM-10, t1 topic 2d3c710f, msg e46258bd ("there are quite a lot of lanes
without issues") and msg 03e81620 ("and this is unacceptable , a lane should
not start without an issue , which should be at least spec creation issue").
Before, the placement filed the issue, so a row had none for as long as it
waited in line. Now `do_spl_spawn_enqueue` with `SPAWN_PLACE` files it, after
its other checks and before the hub's queue op:

- **A brief with an `Issue: <KEY>` line** keeps it; nothing is filed.
- **A brief with none** gets one issue (`LANE_ISSUE_OP=enqueue ./run -a
  do_spl_lane_issue`): status `todo`, the title its `Issue-Note: ... ("<title>")`
  line quotes, else its heading; its epic, spec, `Class:`, `Priority:` and
  discussion. A `specs_and_docs` brief whose title says it writes a spec is
  titled `Spec creation: ...`. No lane exists yet, so no assignee is sent and
  the hub gives the issue its reporter, the filing desk, until the placement
  hands it to the lane.
- **The key is recorded** on the hub row (`issue_key`, what the Lanes page
  reads) and in the brief, as `Issue: <KEY>` and
  `Issue-Filed: at the enqueue, topic <uuid>`. The second line says the key is
  the lane's own issue, not one it reviews or shares.
- **It cannot be filed** (no epic or spec, the hub refuses, no brief on this
  box): one line `FATAL ask not queued: no queued row without an issue ...`,
  nothing is queued and the brief is as it was.
- **Queued again**: the ask keeps its key, also when its brief was written
  again without it. Two enqueues at once file one issue (a lock on the briefs
  dir, `.issue.lock`).
- **The placer** files none for a row with a key: it writes the row's key into
  a brief that lacks it before the launch. Only a row queued before this rule
  is still filed at its placement (1.1).
- **Dropped before placement**: a row declined for good
  (`do_spl_ask_close ASK_STATE=declined`, or a work group's decline of a row
  whose lane ended) ends the issue its enqueue filed, `diss`, with a comment
  naming the row, who declined it and the decline's reason
  (`LANE_ISSUE_OP=drop ./run -a do_spl_lane_issue`, through the desk as the
  filing). Only a key with the `Issue-Filed: at the enqueue` line, and only
  while it is still `todo`: a key the brief brought, or one a placed lane
  took (`wip` and on), is left as it is. A park (`do_spl_archived_queue_park`,
  `spl_park_decline`) ends nothing: a restore queues the row again with its
  key. A failed end is one `WARN` line; the decline stands.

Rows queued before the rule: `./run -a do_spl_spawn_queue_issue_backfill` prints
one line per row (`WOULD FILE`, `WOULD RECORD`, `CANNOT` with the reason);
`DRY_RUN=0` files them, on the box of the dispatch holder. The rows keep their
place in line. Code: `spl-spawn-queue-issue.func.sh`,
`spl-spawn-queue-issue-backfill.func.sh`, `spl-lane-issue-enqueue.func.sh`; tests `spl-spawn-queue-issue.tst.sh`,
`spl-lane-issue.tst.sh`.

<a id="ws-doc-52d5f8b6-62a6-4b1e-9fb5-d42ddd9cf96f"></a>
### 0.4 A signed plan files its rows (spec 153 3.22.5, row Q12)

A round plan or a spec's section 5 table is work someone decided on, and a row
needs a key before it lands. So the planner files the rows of the signed plan
as the **last step of signing**, after the panel's PASS and the holder's GO:

```bash
cd csi-spl-orc && ENV=prd TENANT_ID=t1 DESK_AGENT=<seat> SPEC_IMPORT_PLAN=<plan.md> SPEC_IMPORT_PLAN_TABLE='<heading of the rows table>' DRY_RUN=0 ./run -a do_spl_spec_import_issues
```

- One issue per row of the first table under that heading: title
  `[NNN <row>] <second cell>` (NNN from the plan's `Spec:` path), status
  `eval`, parent the plan's `Epic: SPL-<n>` line, the card's `Source` the
  plan's `Topic:` (or `Discussion:`) uuid, else `ISSUE_DISCUSSIONS` (a spec
  has no `Topic:` line). The row's cells are the description; a cell
  `class bug|feature|refactor` adds that label, nothing else is guessed.
- A row that names an `SPL-n` already has its issue and is not filed. An
  existing `[NNN <row>]` issue under the epic is left as it is (its status
  is its lane's), so a second run files none.
- Refused, nothing filed: a plan with no `Epic:` line, no discussion, no
  heading holding `SPEC_IMPORT_PLAN_TABLE` or no table under it. A dry run
  (the default) prints the report: create, unchanged, and the rows that
  already name a key.
- Nothing detects a signed plan whose planner skipped this step: its rows
  have no issue (spec 153 3.22.5 reads plans from open issues) until someone
  runs it.

Code: `csi-spl-orc/src/bash/run/spl-spec-import-issues.func.sh`
(`_spl_spec_make_plan`), `csi-spl-orc/src/bash/scripts/spec-import-issues.py`
(`parse_plan`); test `csi-spl-orc/src/bash/tests/spec-import-issues.tst.sh`
(C126).

<a id="ws-doc-33e2dfe3-ac34-4c97-a628-cbcb87906328"></a>
## 1. The life of a lane's issue

| step | what happens | code |
|---|---|---|
| 1.1 placement | `spawn-window.sh` (the front door of every spawn, the remote serve's included), after the id claim and before the window: a git lane with a brief gets its issue from `do_spl_lane_issue`. The key in `SPAWN_ISSUE` or the brief's `Issue: <KEY>` line is linked (status `wip`, assignee the lane unless another live agent holds the key or the brief says `Issue-Role: shared` (SPL-7723, below), a comment with the topic link); a review lane on that key (1.6: a review heading with an `Author:` line naming another lane or a placement, with or without an `Issue-Role: shared` line; a shared row lane with no review heading is placed as any lane, but keeps the key's assignee, SPL-7723) leaves the status and the assignee as they are and writes only the comment `Review lane <id> placed on <KEY>, status and assignee left as they are.`, so an R7 seat placed after its fix landed never reopens the `done` key (SPL-6294, bug round 40 row b40-02: 114 done to wip placements on 57 issues in 30 days); no key: one is filed under the brief's epic and spec (0.3), title = the brief's heading, description = the brief's text up to its first `## ` (the owner's words, at most 1500 bytes) + the lane id + the topic link, under the card (0.1), and the key is posted back in the topic; a brief line `Kind: answer` labels it `answer`. The key lands in `<spool root>/<id>/lifetime/issue`. | `spawn-agents/scripts/spawn-window.sh` `sw_issue`; `csi-spl-orc/src/bash/run/spl-lane-issue.func.sh` (`spl_lane_issue_reviews`) |
| 1.1b prio of a new issue | Owner HUM-10, t1 3aac280f msg b364e9d5 ("the issues should inherit the prio attributes of their parent discussions"), t1 6c9aa54b msgs c1a3ab4b (bugs prio 1, replaced by t1 e1139a1e msg 4e1adcfa: bugs are always prio 2, SPL-5930) and 9e0911ed (alerts prio 1), t1 3aac280f msg 1ee85284 (refactoring prio 2). One rule, in the hub's one create path, for every issue created (placer, `do_spl_issue_create`, crons, the blocker sweep, the API): (1) a priority the create names wins (`ISSUE_PRIORITY`, `--priority`; the WUI always names one, default 5, so a WUI create never inherits); (2) else the highest (lowest number) priority SET on a linked discussion: a stored `topic_priorities` row, a set 3 too; a topic nobody set reads 3 everywhere (spec 150 v1.1) and does not count; (3) else the class, read from the issue's labels: `alert` 1, `bug` and `refactor` 2; the placer labels a lane issue from its brief's `Class:` (bug, refactor, alert, the first word of the line: `Class: bug. Kind: fix` is bug, `Class: bugfix` is none; ci and feature add none); (4) else 5, as before. That is the create, with no backfill of it. After the create an open issue follows its discussions (spec 150 v1.2 section 3.4 item 4, owner csitea b0f50875 msgs ee3d6efc and f061e485, SPL-4813): it takes the highest priority SET on its linked discussions (the workspace's default discussion does not count) at once when the topic's priority is set, and from the 5-min `do_spl_topic_prio_sync` cron; an issue with no set discussion keeps its own, and a lane shows the highest of its issues. Nothing marks an alert today (no `alert` label, no path files an issue from an alert); the vendor-terms cron names its prio 2 explicitly. Spec 150 D4 ("an issue keeps its own priority") is replaced by v1.2. | `hub/issue_prio_default.go` `defaultIssuePriority`, `store.SetTopicPriorities`, `spl_lane_issue_class`; tests `TestIssuePriorityDefault`, `spl-lane-issue.tst.sh` (SPL-4725, SPL-5930); `hub/topic_priority_follow.go` `followTopicPriority`, `do_spl_topic_prio_sync`; tests `TestTopicPriorityFollowsToIssuesAndLanes`, `TestTopicPrioritySyncOp`, `spl-topic-prio-sync.tst.sh` (SPL-4813) |
| 1.2 refusal | No issue placed (the hub refused, no seated desk, a brief with no spec or epic (0.3), or `SPAWN_ISSUE_CREATE=0` with no key): exit 12, the claimed id released, one line with the command that makes one. | `sw_issue`, `sw_release_claim` |
| 1.3 the seed | The seed's `YOUR ISSUE` block names the key, the commit-subject form, the docs rule, the end command and the idle rule (1.5d); the recorded brief (`lifetime/brief.md`) gets the `Issue:` line. | `spawn-core.inc.sh` `_spawn_issue_block` |
| 1.4 landing | Every commit cites the key in its subject scope (`feat(orc, SPL-123): ...`). Only two forms close it: a `fix`, `feat`, `perf` or `refactor` subject with the key in its scope, or a `Closes: SPL-123` trailer (in any paragraph of trailer lines only, not just the last one git reads; outside the last paragraph the line must hold keys only, with no words after them and no indented line continuing it: SPL-5783); `docs`/`test`/`chore`/`ci` subjects, reverts, `Fixes:`, `Refs:` and bare mentions never close. The exit gate's "landed" and the docs check both read it from the one parser. **A change taken back (SPL-7896):** a landed commit, whatever its subject, with a body line that starts `This reverts commit <sha>` (short or full) of a commit that closed issues by this rule sets each of them back to `wip` with one comment that names both shas. The status alone decides: only a `done` issue moves (not archived, no epic or feature); one a hand has set open or `diss` stays as it is, one edited but still `done` goes back. Once per revert: set it `done` by hand and the same revert never reopens it. No reopen when a commit at or after the revert closes the key. A closing commit reverted in the same closer range closes nothing. A revert of that revert closes the issue again, and only an issue the revert had put back. | `csi-spl-orc/src/bash/scripts/issue-close-landed.py --keys` (`commit_keys`); reverts: `revert_rows` there and `spl_icl_reopen` (`do_spl_issue_close_landed`), test `spl-issue-close-landed.tst.sh` 28 to 30 |
| 1.5 ending without landing | `cd csi-spl-orc && AGENT_ID=<id> LANE_ISSUE_OP=end LANE_ISSUE_STATUS=diss LANE_ISSUE_REASON='<why>' DRY_RUN=0 ./run -a do_spl_lane_issue`: the status (`diss`, `onhold` or `blocked`), a comment with the reason, and `lifetime/issue-end`. A lane whose window was already closed (`tmux-close-window.sh --retire` moved `$SPOOL_ROOT/<id>` to `.retired/<id>.<spawned-utc>`) is ended from its newest retired generation: the key is read and `issue-end` written there, `$SPOOL_ROOT/<id>` is never recreated, and a live `$SPOOL_ROOT/<id>` always wins (SPL-4320). Every end form (1.5, 1.5b, 1.5c) reads it so. An end of a key the lane only reviews or shares (1.6: the placed key, and `Issue-Role: shared` or a review heading with an `Author:` line naming another lane or a placement) is refused in one line, any status, nothing changed: `FATAL refused, nothing changed: <KEY> is <owner>'s, lane <id> only reviews or shares it ...` (SPL-6099); its exit needs no end and the owner lands or ends the key. A shared brief with no `Author:` line and no review heading names no other owner, so its `onhold` end alone may go through (`diss`, `blocked` and `done` stay refused), and only when no other live lane of the fleet holds the key: no `registry.tsv` row of this box whose `lifetime/issue` is the key with no `lifetime/issue-end`, and no live row of the fleet lane map (`lane-map.sh list --json`) on any box. A holder is named in the refusal; a `registry.tsv` that is missing, unreadable or empty, or a map that the hub did not answer (`LOCAL-ONLY`), refuses it too, in one line that says so (SPL-7824: c-024 on SPL-7557, paused, could not end it onhold, so the issue stayed `wip` with nobody on it). `/exit-clean` on a `PAUSED` asks the same helper: such a sole holder is asked for its `onhold` end first; a lane whose end is refused exits with no end (SPL-9008). An end (and an `assign`) acts on the lane's own key only: a `LANE_ISSUE_KEY` that differs from it is refused before anything is read or written, a dry run too: `FATAL refused, nothing changed: LANE_ISSUE_OP=end acts on lane <id>'s own issue (<KEY>), never on LANE_ISSUE_KEY=<other> ...`; another issue changes with `ISSUE_REF=<other> ./run -a do_spl_issue_update` (SPL-8479: c-116's dry run of an end with `LANE_ISSUE_KEY=SPL-8245` named its own seed issue SPL-8228). | `spl_lane_issue_end`, `spl_lane_issue_life`, `spl_lane_issue_shared`, `spl_lane_issue_foreign_key`; `lib/lane-issue.inc.sh` `li_share_owner`, `li_other_holder`, `li_fleet_holders` |
| 1.5b landed in another repo | The lane's work landed in another repo (its brief barred any csi-spl change), so no csi-spl commit can close the key (SPL-2229): `cd csi-spl-orc && AGENT_ID=<id> LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_REPO=<name> LANE_LANDED_SHA=<sha> DRY_RUN=0 ./run -a do_spl_lane_issue`. It sets the issue `done` and writes `lifetime/issue-end` only after it checked the sha on that repo's fetched `origin/<trunk>`; landed is not live (the dispatcher's ACCEPTED still checks served). The repos it knows are the cnf list `env.box.landed_repos` (`name`, `src_dir`, `trunk`, optional `box`; today csi-rel, its clone on one box) plus each hosted site's `src_dir`, resolved by the one `spl_landed_repo` that the **Live** proof (`LIVE_REPO=<name>`) and the done-claim check use too (SPL-2420). How the repo is resolved and checked: the `do_spl_lane_issue` header, its one home. | `spl_lane_issue_landed`, `spl_landed_repo`, `spl_lane_issue_on_trunk` |
| 1.5c applied, no commit | The lane's work is an apply (a terraform step, an IAM grant, a prd action) on the owner's go, and the step's code is already on master, so no commit can close the key (SPL-3471; c-754's SPL-3375 on 2026-10-25 needed a hand-set done): `cd csi-spl-orc && AGENT_ID=<id> LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_APPLIED_EVIDENCE='owner=<owner msg uuid> accepted=<ACCEPTED msg uuid>' DRY_RUN=0 ./run -a do_spl_lane_issue`. It sets the issue `done`, comments both ids and writes `lifetime/issue-end` only after it checked on the hub that the owner msg is from a human (`HUM-<n>`) and the ACCEPTED msg is addressed to the lane, from a role seat or a human (never the lane itself), its body starting with `ACCEPTED`. A same-box ACCEPTED never reaches the hub: then the lane's inbox or archive copy counts only when the sender's outbox holds the same message. Anything else is refused in one line, nothing changed. How each id is read: the `spl-lane-issue-applied.func.sh` header, its one home. | `spl_lane_issue_applied`, `spl_lane_issue_accepted` |
| 1.5d before the lane goes idle | Before it idles on its ACCEPTED, a lane's issue says where the task stands (SPL-7070: the ops lane c-893 sent its result with one part refused by `do_spl_agent_cred_sync`'s guard and one waiting on the owner's poll answer, went idle, and its issue sat `wip` with nobody to close it). Exactly one is true: landed here (1.4); landed in another repo (1.5b); applied, no commit (1.5c); dropped or superseded (1.5, `diss`); or **part done, the rest blocked outside its brief** (an action's guard, another lane's code, the owner's answer). In that last case the lane comments the condensed state on the issue (`do_spl_issue_comment`: what is done, what is not and why, who unblocks it), asks the dispatch holder to file the rest as its own issue and names that key in the comment, then parks its own: `LANE_ISSUE_OP=end LANE_ISSUE_STATUS=blocked` (waiting on code or a lane) or `onhold` (waiting on the owner), with that reason (1.5's command). Whoever unblocks it reopens or closes it. The seed states the five cases with the lane's own commands. | `spawn-core.inc.sh` `_spawn_issue_block`; `lib/lane-issue.inc.sh` `li_blocked_cmd` |
| 1.6 exit | `/exit-clean`'s gate (`kill-your-self-report.sh --gate`), after the ACCEPTED, refuses while no commit on `origin/<trunk>` closes the key (1.4) and there is no end reason (1.5; a 1.5b `done` record passes with `issue gate: <KEY> landed in another repo: <repo> <sha>`, one with no repo + sha is refused; a 1.5c one passes with `issue gate: <KEY> applied, no commit: owner go <id8>, ACCEPTED <id8> (checked)`, one without both full ids is refused), unless the key is already `done` on the hub: an apply-only lane (no code commit) whose issue the orchestrator set done (`do_spl_issue_update ISSUE_STATUS=done`) exits with `issue gate: <KEY> done on the hub (no landed commit)` and never needs an end reason that would overwrite `done`. That read is last and best effort (`do_spl_issue_status`, as the box user, `LI_HUB_TIMEOUT` seconds, default 20): any other status or no answer is refused as before (SPL-1813). A review lane does not own the issue it names: when the key is the one it was placed on (`lifetime/origin-issue`, never one it filed), its brief's `Author:` line names another lane and its heading says review (R7, reviewer, re-review, language review, review seat, review only, panel seat or doc review; SPL-5633: a spec or perf round's panel seat), the gate passes with `issue gate: <KEY> is <author>'s, this lane only reviews it: not checked, left as it is`, makes no hub call and writes no end record, so a reviewer's exit never changes the author's issue (SPL-5096). A review brief with no `Author:` line is gated as any lane. A seat that shares an issue it does not own (SPL-6099: the round panel seats m-484 and m-486 ended SPL-6081 and SPL-6080 diss at their exit while the rounds' rows were live) passes the same way: an `Author:` line that names no lane id (a placement, "Author: the planner seat (claude, placement ...)") counts as another lane, its text up to the first `(` or `;` named as the owner, and on the placed key a brief line `Issue-Role: shared` passes with any heading (owner: the `Author:` lane, else "the owning lane"; an `Author:` naming only the lane itself is refused). A placer writing a panel, planner-peer or R7 reviewer brief on a round's or another lane's issue adds `Issue-Role: shared` under its `Issue:` line. A docs lane on a key it does not own shares it too (SPL-6167; c-655 on SPL-6086, an earlier lane's key: its docs commit never closed it, so the gate refused): `do_spl_spawn_enqueue` reads the card of the `Issue:` key of a placed `Kind: specs_and_docs` brief that has no `Issue-Role:` line, and appends `Issue-Role: shared` (a discussion key, an earlier lane's key and a card with no scope line alike: at the enqueue no lane exists that a card could name); a card read that fails leaves the brief as it is, with one WARN line. A row lane on a shared multi-row issue exits on its own work (SPL-6257; the rows T1..T9 of spec 071 section 7.9 on one key): each row cites the key outside its commit scope with no `Closes:`, so the key stays wip for the next rows, and every end status would write the issue they still need. When the key is the placed one (`lifetime/origin-issue`), the brief says `Issue-Role: shared` and no trunk commit closes the key (1.4), the gate reads the lane's own commits from `lifetime/push-master/pushes.log` (the `<base>..<sha>` ranges `do_spl_push_master` appends once per landed push of that lane; the key's trunk commits are every row's, so they cannot tell the lanes apart): at least one of them on `origin/<trunk>` whose message names the key passes with `issue gate: <KEY> is shared: this lane landed <n> commit(s) citing it, newest <sha12>; docs: <why>; the issue is left as it is for its other rows`, no hub call and no end record, the docs rule (2) applied to those commits. A shared lane with no such commit (none pushed, an empty range, another key, a `review/` branch commit only) is gated as before. Today `do_spl_spawn_enqueue` writes `Issue-Role: shared` only into a `Kind: specs_and_docs` brief, so a coding row brief needs that line from its placer. | `lib/lane-issue.inc.sh` `li_gate`, `li_review_lane`, `li_shared_row`, `li_own_cites`, `li_hub_status`; `csi-spl-orc/src/bash/run/spl-issue-status.func.sh` |

A READY worker exits; its issue stays wip for the lander (SPL-8506). A
worker that filed its own issue pushes its `review/` or `wip/` branch, sends
READY and exits at once (owner 67117faf), but no commit closing the key is on
the trunk until a lander lands the branch, so the 1.6 gate trapped it (c-546
on SPL-8463, refused after its ACCEPTED), and an end reason is no way out: it
ends the issue the lander still needs. After the end record and the hub read
(1.6), the gate reads the lane's newest READY (`<spool root>/<id>/outbox`,
kind `result`, body opening `READY`): sent to a role seat or the lane's
reporter, it names a `review/` or `wip/` branch that `git ls-remote origin`
shows at a sha the READY names (7 or more hex), the worktree is clean and
`HEAD` is that sha, behind it (nothing unpushed) or a pure rebase of it
(SPL-10266: the 5-minute rebase moves the local branch after the READY): the
commits of both that are not on `origin/master` have the same patch-ids in the
same order, less those whose patch the trunk already holds; a merge, an empty
commit or an empty range never counts as equal. Then the lane exits with
`issue gate: <KEY> READY <id8> to <holder>: <branch> at <sha12> is on origin,
the worktree clean and nothing unpushed; the issue is left wip for the
lander`, with no hub write and no end record. Anything else is refused as
before: no READY, a READY sent as a note or to a peer, a branch or sha that is
not on origin, a dirty tree, an unpushed commit. When only `HEAD` is wrong, the
refusal names `HEAD`, the pushed sha and the `git range-diff` that shows the
difference (`li_ready_pushed`, `li_pure_rebase`; test section Y of
`test-lane-issue.sh`).

`ksr_gate` (`kill-your-self-report.sh --gate`) now lets that same READY stand
in for ACCEPTED, so `/exit-clean` reaches `li_gate` (SPL-8535, owner 67117faf).
With no ACCEPTED, a READY that `li_ready_pushed` accepts prints
`exit gate: READY <id8> at <ts> on <branch>@<sha12>; no ACCEPTED needed (67117faf)`
and continues; a REJECT/SEND-BACK newer than any ACCEPTED still refuses first
(test-kill-your-self-gate.sh K1–K7).

The issue is filed by a seated desk of the fleet lease (`LEASE_MASTER`, then
`LEASE_ORCH`, then `LEASE_FAILOVER` in `<spool root>/dispatch/lease.conf`,
in its `LEASE_ENV` / `LEASE_TENANT`), the first of them that the box's desk
sidecar announces; failing all three, any other agent of that desk it
announces (SPL-1707). The sidecar leaves out an agent its fresh run report
(`dispatch/agent-run.tsv`) has said "stop" for an hour, unless a lease mirror
seats that role on this box or a rotation holds it, and the hub refuses an
issue call as an unannounced agent (`from_not_announced`). On 2026-10-13 every
role seat on a satellite box was on a usage-limit screen while the lease was on another box, and
every spawn there was refused at this step. The hub takes as assignee only an agent
its roster announces, and a box announces only the agents seated on its desk.
A lane it does not know (`bad_assignee`) is placed again with no `--assignee`,
never `--assignee ''`: an issue is never unassigned (SPL-7967, below), so a
key keeps its holder and a new issue is held by its reporter, the placing desk.
That holder is only a placeholder, never a keeper (SPL-7172): the lane id is
named in the description and the placement comment,
`<spool root>/<lane>/lifetime/issue-assignee-pending` (key, tenant, env,
placeholder) marks it, and the desk-up seat (`do_spl_desk_up`) assigns the
lane when it seats it (`LANE_ISSUE_OP=assign`), taking the key from the
placeholder.

The lane is named as `<id>@<box>`, the box the lane runs on: `LANE_ISSUE_BOX`,
else the desk's (`DESK_BOX`, else `SPOOL_DESK_BOX`). A desk on another box that
files the issue gets it with the request (`spawn-remote.sh --issue --lane-box`;
a request without it, from an older sender, means the box it came from), so a
lane of the same id on the desk's box never gets the issue. Every machine numbers its lanes on its own, and the hub
refuses a bare id that two boxes announce, also as `bad_assignee` ("is
ambiguous", SPL-7969). That answer has its own log line and keeps the pending
file, which names the lane's box as a fifth field when it is not the desk's. A bare id reads as one of the desk's own box; the same id on another box
is another agent. The live-lane checks of the idle filler, the refactor supply
and the stale discard drop the box, and `do_spl_issue_list` asks for both forms.

The spawn seats such a lane itself (SPL-8490). A lane started anywhere (the
queue placer, a hand spawn, the far box of a `spawn-remote.sh` request) lives
in the fleet spool root, while a desk announces the agents in its own
`<desk>/spool`. So a placed lane was not on the roster until someone ran
`do_spl_desk_up` for it by hand: c-371, c-349 and c-366 on one box,
2026-12-18. Now `spawn-window.sh` (`sw_seat`) runs
`do_spl_lane_issue LANE_ISSUE_OP=seat` once the lane's window is up and the
start did not fail on a dialog, as the desk user, whenever the pending file exists:

- the desk is not pinned on this box: a WARN with the command, nothing run
  (a lane start never mints a desk key);
- the desk's spool dir is the fleet spool root itself (a symlink): the lane is
  on its scan already, so only the assign is retried
  (`LANE_ISSUE_SEAT_TRIES` x `LANE_ISSUE_SEAT_WAIT`, default 4 x 8 s);
- else `do_spl_desk_up` seats the lane (idempotent: the pinned box key and the
  one sidecar are reused), and its seat step assigns the key;
- a brief whose workspace desk is on another box: a WARN, nothing run.

It never fails the spawn. One `spawn-window: seat <id>: ...` line on stderr
says what happened, or why not with the command to run. Code:
`csi-spl-orc/src/bash/run/spl-lane-issue-seat.func.sh`. Tests:
`spawn-agents/tests/test-spawn-window-seat.sh`, the `seat:` cases of
`csi-spl-orc/src/bash/tests/spl-lane-issue.tst.sh`.

Every issue has an assignee, always (owner HUM-10, t1 fe1786b9, msgs fa1c4990
and 5eed8c23, SPL-7967): "until it has an assignee the reporter is the
assignee". A create with no assignee gets its reporter in the store: rdb 0395's
BEFORE INSERT trigger `issues_assignee_from_created_by` copies `created_by`
when it is an assignee id (a member or an agent; a `hub` reporter stays
unassigned). The hub's one update path
(`csi-spl-api/src/go/spool-hub-api/internal/hub/issue_assignee_always.go`)
refuses an update that clears a set assignee, `400 assignee_required`: hand
the issue on by naming the next assignee. Clearing one already empty (a row
from before the rule) changes nothing. Test:
`internal/hub/issue_assignee_always_test.go`.

A lane placed on an existing key never takes it from another agent
(SPL-7723: SPL-7711 went c-039 to c-055 at a desk up and to c-060 at an R7
placement, SPL-7712 c-047 to c-049). When its brief says `Issue-Role: shared`,
or the hub names another agent as the key's assignee and that agent is live,
the placement sets `wip` with no `--assignee`, writes no pending file, and
names the lane in its comment (`Lane <id> placed on <KEY>, status wip; the
assignee is left as it is: <why>.`); the desk-up retry checks the same, then
comments `Lane <id> is seated on <KEY>; the assignee is left as it is: <why>.`
and drops the pending file. Live means: an agent of another box (not provable
from here), or one this box's fresh run report (`dispatch/agent-run.tsv`, at
most 5 min old) runs or a rotation holds; no fresh report counts as live. A
key with no assignee, the lane itself, a member (`HUM-*`), an agent the fresh
report does not run, an unreadable issue, and every issue the spawn files
itself are assigned to the lane as before (`spl_lane_issue_keeper`).

A respawn of an id (`SPAWN_REUSE_ID=1`: the rotation, a restart) keeps the key
it has. A lane placed before this rule has no key; its exit is not checked.

<a id="ws-doc-edd9e6f3-8469-4103-aaa2-519b185699e4"></a>
## 2. Docs kept current

At the same exit gate (1.6): the lane's commits on trunk (those naming its key in the subject scope, any type, or in a `Closes:` trailer)
that change behaviour, meaning a path under `csi-spl-api/`, `csi-spl-orc/`,
`csi-spl-iac/` or `csi-spl-wui/` that is not a test, a fixture or markdown,
need either

- a change under `csi-spl-doc/` in one of those commits, or
- a line `Docs: none (<why>)` in one of their messages.

Neither: the exit is refused, naming the first code path.

The pre-push gate does not check it: a lane pushes each commit as it is green
(seed INTEGRATION (2)), so the doc change often lands in a later push than the
code. The exit is the first point where the lane's whole change is known.

<a id="ws-doc-c5ae354f-5463-4a6d-b48d-d5a6e9760a43"></a>
## 3. Tests

`csi-spl-orc/src/bash/features/spawn-agents/tests/test-lane-issue.sh`: every
refusal (no key at placement, a wip issue with no landed commit, a behaviour
change with no docs) and each way through, with a control per refusal that
runs the same case with the gate removed.
`csi-spl-orc/src/bash/tests/spl-lane-issue.tst.sh`: the hub calls of
placement, discussion and end, the card (0.1) and the key posted back.
`csi-spl-orc/src/bash/tests/spl-issue-key-rate.tst.sh`: what the key rate (4)
counts.

<a id="ws-doc-94dc154f-5e0c-4ce2-a8ec-fe039d404563"></a>
## 4. The key rate, weekly

Owner Q6 A (msg 910b14c9): the key is enforced at the lane's exit (1.6), not
by the pre-push hook, and the fleet's key rate is measured weekly. If the rate
stays low after two weeks, the hook is the next step (spec 135 section 9, Q6
B), and that is the owner's call.

```bash
cd csi-spl-orc && ./run -a do_spl_issue_key_rate
```

Of the non-merge commits on `origin/master` in the last 7 days
(`KEY_RATE_SINCE`, `KEY_RATE_REF`): `cite` = the key in the subject scope (any
type) or a `Closes:` trailer; `close` = the commits the landed-fix rule closes
an issue with (1.4, the same parser). It prints one JSON line (with the
uncited commits per subject type) and one OK line. The box cron
`issue-key-rate` (Mondays 06:53, `cnf/box-crons/box-crons.manifest`) fetches
trunk and appends the week's row to
`/var/csi/csi-spl/issue-key-rate/history.tsv`:
`<utc> <since> <commits> <cite> <close> <cite %> <close %>`.

Baseline, 2026-10-12, the day the rule landed: 1978 commits in 7 days, 17
cite a key (0.9%), 13 close one (0.7%).

<a id="ws-doc-f5916b06-5576-417d-b431-ad5b8b4244cb"></a>
## 5. A lane in a workspace's own repo

Owner HUM-10, msgs ca8a036d and dbead7a1: a workspace's issues are used in the
software development lifecycle of its own site, and they are visible to all of
the agents and humans in that workspace. So a lane whose work lands in a
workspace's own repo files, moves and closes its issue in THAT workspace, under
that workspace's key prefix (Settings, General, "Issue key prefix"), not in the
lease's tenant, where the workspace's members cannot see it.

The brief names the workspace with a header line:

```text
Workspace: <tenant>
```

The box map `$SPOOL_ROOT/workspace-repos.tsv` (`SPOOL_WORKSPACE_REPOS_MAP`)
gives the workspace its repo. It is box-side and never in git: a customer's
tenant, repo and host do not ship in this public repo. One TAB-separated row
per workspace: tenant, env (`dev`, `prd` or `self`), repo name, the absolute
path of its clone on this box, trunk (`-` = `origin/HEAD`, `master`, `main`),
the live url (`https://...`), the workspace's seated desk agent, and that
desk's box. The format's one home: the header of
`csi-spl-orc/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh`.

| step | what changes for a workspace lane | code |
|---|---|---|
| 5.1 the brief check | A `Workspace:` line passes the enqueue's check (0.3) as `workspace:<tenant>`, with no csi-spl spec and no csi-spl epic: its spec lives in the workspace's repo. `Workspace: t1` is the fleet's own and changes nothing. | `li_brief_epic_spec`, `wr_tenant_of_brief` |
| 5.1b a topic of another workspace (SPL-10083) | Owner HUM-10, csitea msg b69140b3: "you MUST use the CSI code". A brief with no `Workspace:` line (any one skips this, `Workspace: t1` included; an empty one names no tenant and counts as none) and no `Issue:` key whose first `Topic:` or `Discussion:` line names a full topic uuid is asked about through a desk (`spool hub-tail`; the hub answers rows only in the topic's own workspace). The lease's own workspace is asked first, and a hit there decides: no other desk is asked. Else every other workspace with a desk on the placing box is asked. Exactly one answers: place or enqueue adds `Workspace: <tenant>` at the end of the brief (a placer's line, as `Issue:`, so the brief fetch keeps it) and the issue is filed there, as in 5.2; a hit decides even when another desk failed. None answers and no other workspace failed: the lease's tenant, also when the lease's own read failed. None answers and another workspace's read failed (the topic may be its own), or two answer: refused in one line that names the workspace and the box map, nothing filed, the brief unchanged. A workspace that answers with no map row: refused as in 5.2. Each read waits at most `SPL_TOPIC_WS_TIMEOUT` (15) s and a failed read is asked once more, so a lane of the lease's workspace costs one read and a hung desk at most two timeouts. A failed read logs the binary's last stderr line only, never a post. A dry run says where and writes nothing. The hub fully silent: every read fails, so on a box with another workspace's desk a lane with a topic is refused; nothing is filed, the issue create would fail on that hub anyway, and the next run places it. | `spl_lane_issue_topic_ws`, `spl_lane_issue_topic_ask`, `spl_lane_issue_ws_stamp` (`spl-lane-issue-topic-ws.func.sh`), `spl_spawn_brief_same` |
| 5.2 placement (1.1) | The issue is filed (or the brief's `Issue:` key linked) in the workspace, as the map's desk agent, under the brief's own `Epic:` line if it has one (an epic the workspace does not know: one WARN, filed without it; the hub refuses the issue for its missing epic: one WARN, filed under the oldest open epic of that workspace), and it links the workspace topic the brief names. The key is NOT posted back in that topic: a workspace topic is the customer's own talk. `lifetime/issue-tenant` records `<tenant>\t<env>`. A `Workspace:` line with no map row on the placing box: refused, nothing filed. | `spl_lane_issue_ws`, `spl_lane_issue_place`, `spl_lane_issue_file`, `spl_lane_issue_oldest_epic` |
| 5.3 ending (1.5, 1.5b) | The end acts in the workspace from `lifetime/issue-tenant`. `LANE_LANDED_REPO=<the map's repo name>` checks the sha on the map's clone. | `spl_lane_issue_ws`, `spl_lane_issue_landed` |
| 5.4 landing and done | The closer's workspace mode, `ISSUE_CLOSE_WORKSPACE=<tenant> DRY_RUN=0 ./run -a do_spl_issue_close_landed`, reads the commits on the workspace repo's trunk (the clone, fetched) by the same rule (1.4) and moves each open issue they name to `done`, with a comment that names the repo, each sha and the live url. The box cron `issue-close-landed` runs it after the fleet's own run, for each map workspace whose clone is on this box. Its first run (no cursor) reads the last `ISSUE_CLOSE_WS_FIRST_N` trunk commits, default 50, the head included (all of a shorter trunk): a lane may cite a workspace key before the map row exists. `ISSUE_CLOSE_SINCE=<sha>` reads from a given commit instead. | `do_spl_issue_close_landed` (`spl_icl_ws`), `issue-close-landed-cron.sh` |
| 5.5 exit (1.6) | The gate reads the landing on the map's clone (as of the closer's last fetch) and asks the workspace's hub for its status; a `done` set by the closer passes. A workspace with no map row on the exit box: refused. | `li_gate`, `li_gate_ws`, `li_hub_read` |
| 5.6 the landed-repo checks | The map also feeds the landed-repo resolver `spl_landed_repo` (SPL-3794), for a lane with or without a `Workspace:` line: each map row is a landed repo, name = its repo, its clone, its trunk (`-` = found on the clone), box = its desk's box. So `LANE_LANDED_REPO=<repo>` (1.5b), the **Live** proof's `LIVE_REPO=<repo>` and `do_spl_done_claim_check` accept a workspace's own repo whose clone is on this box. A public cnf row of the same name wins. No map on the box: the cnf rows only, unchanged. A malformed map row is skipped with one WARN, never a FATAL. A refusal never names a map row's repo or clone: the "no repo the cnf knows" list names the public rows, then `and <N> workspace repo(s)`; the other refusals say "a workspace repo". A test sandbox (`SPOOL_TEST=1`) reads the map from `SPOOL_WORKSPACE_REPOS_MAP` only. | `spl_landed_repo_rows`, `spl_landed_repo_map_rows`, `spl_landed_repo_shown` |

Tests: `test-lane-issue.sh` section W, `spl-lane-issue.tst.sh` (the workspace
cases, and the box map cases of 5.6), `desk-live-proof.tst.sh` case 10
(`LIVE_REPO` through the map) and `spl-issue-close-landed.tst.sh` case 18,
each with a control.

### 5.7 Moving issues to another workspace (SPL-10083)

`ISSUE_KEY=<k1,k2> TO_TENANT=<ws> [FROM_TENANT=<ws>] [TO_EPIC=<key>] ./run -a do_spl_issue_move`
(csi-spl-orc) plans the move of issues into another workspace and writes
nothing to any hub; with `DRY_RUN=0` it moves them: every copy, then a note on
every old issue, then their close.

- **The read is whole.** Every field of the issue, the six Definition of Done
  fields (`dod_ac`, `dod_review`, `dod_go`, `dod_checks`, `dod_trace`,
  `dod_deploy`) included, and every post of its discussion, oldest first,
  with its author. The plan prints one line per key (status, kind, epic,
  posts, `dod n/6`, the fields that hold a value, title), then one line per
  post (author, time, length).
- **The read is proven complete, or the key is refused** in one FATAL line,
  and the run ends with rc 1 after planning the other keys. A box reads only
  the posts it sent, got or carries; the hub's agent count
  (`spool hub-tail --agent-count`) counts every box's. Refused: the count
  cannot be read or parsed (never taken as 0); the agent posts read differ
  from the count; 0 posts read with a count of 0 on an issue that has a
  discussion, because a closed count door answers 0 too
  (`onTailCount`, `tail_count_door.go`), unless `ISSUE_MOVE_EMPTY_OK` names
  that key. Also refused: an answer that is another issue than the key asked
  for, and one that names no discussion (an empty `task_id`).
- **Human, guest and responder posts are not in the hub's count**, so they
  cannot be proven complete: the plan line and the FATAL lines of a count
  that is unreadable or differs name how many were read and by whom, marked
  unproven. The other FATAL lines come before a post was read, or with 0
  posts read, so they have none to name. The responder is `SPL_RSP_AGENT`
  (`csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh`).
- **`TO_EPIC`** is read in `TO_TENANT` first: no such issue, not an epic or
  a feature, or closed (`done`, `diss`, archived): refused, no issue read.
- **The copy is made once.** One lock (`<journal>.lock`) for the whole run on
  the box: a second `DRY_RUN=0` run is refused before it reads. The journal
  `<spool root>/dispatch/issue-moves.tsv` has one row per step (`creating`
  with the topic it links, `created`, `comment`, `copied`, `noted`, `closed`), so a stopped run
  resumes. Before any create every issue of `TO_TENANT`, archived ones too,
  is matched by the head of its description ("Moved from workspace t1 as
  SPL-12. "); a list that cannot be read, or a copy the journal does not
  know, refuses the key.
- **The copy loses nothing it read.** The six `dod_*` fields go with the
  create, and so does the status: an update to `done` would close the epic it
  hangs under there (SPL-1729), a create does not. Then every comment in
  order, headed by author and time. The description's head names every field the copy does not carry. A
  text over the room is cut and says so. Attached files stay on the old issue.
- **One note, then the close.** The old issue gets one comment, "Moved to
  workspace <to> as <KEY>" and nothing else; only an agent's post that is
  exactly that line counts as the note, never one that quotes it. An open old
  issue then goes to `diss`; a `done` or `diss` one keeps its status. Nothing
  is closed while a key of the run has no copy or no note: one FATAL line
  names it, and the next run goes on.
- **An epic and a feature take the same path**: copied first, closed last. An
  issue hangs under `TO_EPIC`, else under the copy of its own epic. The hub
  closes and archives an epic by itself when its last open issue closes
  (SPL-1729), and an archived issue takes no comment, so all notes come before
  the first close, and an old epic the hub closed counts as closed. With open
  issues left under it an old epic stays open with its note, and a WARN names
  them: closing it would close them (SPL-1643), so `--cascade` is never sent.
  Run again with the same keys once they are closed or moved.
- **What the hub does besides**: a closed epic's `done` and `diss` issues are
  archived with it, listed or not. An old epic that is not in `ISSUE_KEY`
  closes too, with no note, when its last open issue is moved away; an INFO
  line says so. A comment written on the old issue after its copy stays there.
- **Not checked**: posts tagged with the key in other discussions. A box
  cannot read them, every run says so, and they stay in `FROM_TENANT`.
- Refused by `DRY_RUN=0`: an issue archived in `FROM_TENANT` (it can take no
  note: unarchive it first); an issue under an epic that has no copy, with no
  `TO_EPIC`. The hub refuses a create whose required attributes are unset.
- `TO_TENANT` needs a box-map row (section 5); `FROM_TENANT` uses its row,
  else the lease's desk.
- The issue text sits in one temp dir, removed on every exit, a TERM
  included.

Code: `spl-issue-move.func.sh`, `spl-issue-move-read.func.sh`,
`spl-issue-move-copy.func.sh`, `spl-issue-move-close.func.sh`, `csi-spl-orc/src/bash/scripts/issue-move.py`. Test:
`spl-issue-move.tst.sh`, `spl-issue-move-copy.tst.sh` (invented issues only), each case with a red control.

<a id="ws-doc-762a542f-cde2-4349-b6be-e7da90a3ce9a"></a>
## 6. One issue line per instruction to a lane (spec 206 F7, R15)

The owner reads what the dispatchers told a lane on its issue, not in the
spool. Every `spool-send.sh` send of **kind `task`** whose body's first word
is `GO`, `SEND-BACK`, `HOLD`, `ACCEPTED`, `DECLINE` (`DECLINED` too),
`QUEUED` or `LANDED` (a trailing `:` `,` `.` and markdown emphasis allowed),
to a lane (not a role seat 001-003, not a human, not the sender itself),
writes ONE comment on that lane's own issue:

`<from> -> <lane>: <WORD> <sha12> — <allowlisted tokens> (msg <id8>)`

The issue is visible to the workspace, so the line copies no free text: a
denylist cannot prove absence (the R7 send-back of 95daffac4b, c-003 msg
d02f0609). A note or a result that opens with a state word writes nothing:
spec 2.7 counts the instructions that change a lane's state, and those are
sent as tasks.

| step | rule | code |
|---|---|---|
| 6.1 the gate | kind `task` only (`spool-send.sh` launches its helper `spool-send-issue-line.sh` only for a task, so a cron that only sends notes, such as cpu-guard, has no call path to the desk: `install-box-crons.tst.sh` case 7); no line on a task id that starts `dispatch-ci` or names `secret` or the retired relay channel (the word the hygiene Sweep bans, SPL-1910) | `spl_lane_instr_gate` |
| 6.2 the lane | its `lifetime/brief.md` must be readable on this box (fail closed: a lane of another box gets no line) and must not say `Issue-Role: shared` (not its own issue), `Kind: secret` / `orchestration`, `Data: secret`, `Data rule:` (secret-class work), or a `Topic:` / `Channel:` on the relay channel or an owner channel. A skip is a `skip:<why>` row in the log | `spl_lane_instr_lane_skip` |
| 6.3 the scan (S3) | the WHOLE body, every line, nothing cut first, passes a secret / personal-data scan (key blocks, cloud / chat / git token prefixes, JWTs, `password=`-style values, an `Authorization` header, Basic or Bearer, a `user:pass@` URL, an e-mail address, a card, IBAN or phone number, long mixed-case tokens, a hex run of 17 or more) and the 10 ci distribution-hygiene Sweep (read out of the workflow, never a copy). A hit, or a sweep that cannot run, writes NO line (a `withheld` row in the log). A full 40-hex sha trips it too: send a sha12. For the issue line this is the second wall: 6.4 alone keeps a number out of it. The end post (section 7) writes a title and a reason whole when they pass, so for it these limits count. Numbers are matched by shape, no checksum, also over a line break at any place. NOT known, they pass: a phone with no `+`, `00` or local `0` (`358401234567`, `4155551212`, `612 345 678`), `+ 358 40 1234567`, `0 40 123 4567`, `040 -- 123 4567`, `040, 1234567`, a 12-digit card, a card in groups of 7-9, 9-7 or 5-5-6, a spaced IBAN with fewer than 10 digits or with other groups than 4 (`KZ86 125KZT5004100100`). Withheld for nothing: a 14-digit timestamp, an epoch in ms, `100 200 3000`, four 4-digit numbers in a row, `01.02.2026`, 2 letters and 2 digits before a run id (`ci52 49101490528`). A 16-hex patch-id passes | `spl_lane_instr_clean`, `spl_lane_instr_secret`, `spl_lane_instr_number`, `spl_lane_instr_hygiene` |
| 6.4 the line | built from the first line's allowlisted tokens only: issue keys (`SPL-7816`), row ids (`R15`, `W1`), shas (7..15 hex, cut to 12, with a letter after the 2nd character and no 8 digits in a row), agent ids (their `@<box>` dropped) and `PASS` `FAIL` `GREEN` `RED` `READY` `OK`; 12 at most, each once; everything else is dropped. No token is digits only, so no count (`50`, `50/50`) is in the line, and a token with a digit is dropped when a word beside it can be the rest of a number (`F R14 2004`; `R7 50/50` loses its `R7` too). A word with no letter or digit (`-`, `/`, `--`) is skipped, the next real word is the neighbour. One exception: beside a sha, a count `N/N` of 1 to 3 digits a side and an ISO date do not count, so `<sha> 50/50` keeps its sha; every other word of digits and marks does. Limits, left as they are: digits typed as one of these tokens with no such word beside them stay, at most 5 in a key (`TEL-40123`), 3 in an agent id, 2 in a row id, and in a sha-like piece 11 in all, 7 in a row (`0401234a`). A real word between two halves (`and`) hides the rest, so ONE break can leave such a piece, also of a lower-case IBAN with letters in it. The rest on the next line is not seen either: an allowed token that ends the first line stays (a key of at most 5 digits, or a sha-like piece). These limits are per token, not per line: several such tokens side by side all stay | `spl_lane_instr_line`, `spl_lane_instr_shape`, `spl_lane_instr_tokens` |
| 6.5 the key | the lane's `lifetime/issue` (written at placement, 1.1), else the fleet lane map's `issue_key` of its live row (on the box `--to` names). No key: no comment, a `nokey` row | `spl_lane_instr_key` |
| 6.6 one per msg id | the first run claims `<spool root>/lane-instr-line.d/<msg id>`; a resend or a second run writes nothing (a `dup` row); a failed comment frees it again | `do_spl_lane_instr_line` |
| 6.7 fail-open | the comment runs DETACHED after the message is delivered, under a timeout (`SPL_LANE_INSTR_TIMEOUT`, 180 s): a failed or hung comment never blocks or fails the send. It comments as the lease's seated desk, like an end (1.5); a workspace lane's in its workspace (5.3) | `spl_lane_instr_line_bg`, `do_spl_lane_instr_line` |
| 6.8 the log | one TSV row per tried line in `<spool root>/lane-instr-line.log`: ts, from, lane, msg id8, key, `ok` / `fail` / `nokey` / `withheld` / `dup` / `skip:<why>` (spec 206's measure: lines per state-changing instruction) | `spl_lane_instr_log` |
| 6.9 undo | `SPOOL_SEND_ISSUE_LINE=0` in the sender's environment: no line | `spl_lane_instr_line_bg` |

By hand: `cd csi-spl-orc && LANE_INSTR_FROM=c-003 LANE_INSTR_TO=c-123
LANE_INSTR_MSG_ID=<uuid> LANE_INSTR_KIND=task LANE_INSTR_BODY='GO <sha12>: R7
PASS' DRY_RUN=0 ./run -a do_spl_lane_instr_line` (a dry run says what it
would write).

Test: `csi-spl-orc/src/bash/tests/spl-lane-instr-line.tst.sh`. Its red
controls: a body with a key-shaped secret is written to the issue (planted:
no scrub); a failed or hung comment blocks the send (planted: the comment
in the foreground, its rc passed on); and one per review finding: a note,
a result, a dispatch-ci task or a shared / secret / relay-channel lane writes a line
(W1); a `user:pass@` URL, Basic auth, a phone, an e-mail or a 40-hex run is
written (W2); a key after char 190 or on a later line is written (W3); a
resend writes a second line (N2). SPL-7857: a break, a separator or a label at
any position of a card, IBAN or phone number leaves a digit of it in the line.

<a id="ws-doc-dd9fbb25-2706-416a-bec6-e56dd2a7901f"></a>
## 7. One end post per lane (spec 206 F7, R16)

When a lane ends, the owner gets ONE post in the lane's discussion, from the
dispatch holder's desk, and can keep the result or overrule it. A lane writes
no such post itself.

| step | rule | code |
|---|---|---|
| 7.1 when | `do_spl_accepted_close` calls it after each run, on the machine that holds the dispatch lease. It reads the ends since the last look: `action=accepted` lines of `dispatch/automation.log`, and `lifetime/issue-end` files (1.5), also of retired lanes. An ACCEPTED line counts for the generation whose `pushes.log` holds its ranges, never for a later lane with the same id. Only lanes of that machine | `spl_lane_end_post_tick`, `_spl_lane_end_rows`, `_spl_lane_end_bound` |
| 7.2 the post | the outcome, the sha, served on dev and prd (or "no deploy"), the issue link, what was and was not checked, and a poll Keep / Overrule. A landed lane's post opens with **Live**, so the desk proves the sha again before it sends. A lane that pushed commits and parked the rest reads **Ended, part landed**. It goes to the newest person in the topic, else the first `HUM-<n>` of the brief | `_spl_lane_end_body`, `_spl_lane_end_tip` |
| 7.3 the scan (S3) | the brief's title and the end's reason pass the scan of 6.3 or are left out; a text a desk gate refuses is left out of the next try | `_spl_lane_end_quote` |
| 7.4 one per lane | the record `dispatch/lane-end-post/<lane>.<KEY>.<generation>` (the generation: `lifetime/end-post-gen`): a lane with a post, a skip or a refusal gets no second one. One exception: a lane that stopped (`blocked`, `onhold`, `diss`) and is ACCEPTED later gets its landed post, which says it replaces the first | `_spl_lane_end_one`, `_spl_lane_end_mark` |
| 7.5 no post | a lane on another lane's issue, secret-class work, a relay or owner channel (6.2), a review seat, a lane of a workspace's own repo, a brief with no topic. One `action=skip` line in `automation.log` says why | `_spl_lane_end_skip` |
| 7.6 an overrule | a person's answer O to that poll, in that topic, files ONE follow-up issue (`eval`) under the lane's epic and spec, names it in the topic and sends the holder a note. Keep is only recorded. The answer is read from the desk inbox and archive of every dispatcher seat of that machine (role seats 2 and 3 in any vendor letter, the lease's master and failover), not only the current holder's: it lands with the seat that posted, and the lease moves between them (SPL-8364). A copy in two seats counts once. A seat on another machine is not read. `do_spl_desk_poll_ack` reads the same seats | `_spl_lane_end_answers`, `_spl_lane_end_followup`, `spl_dispatch_seat_spools` |
| 7.7 a failure | tried again every `LANE_END_RETRY_MIN` minutes (10), `LANE_END_TRIES` times (5). A topic where people talk to each other (exit 9), and the owner's quiet hours (exit 12, SPL-9687), are waited out for up to `LANE_END_WAIT_H` hours (24) and use up no try. Exit 6, 8 and 10 are final. Every post given up or refused sends the holder one note. A retry first looks for its own poll in the topic, and a follow-up filing for its own issue: a lost answer never makes a second one. Nothing here changes an ACCEPTED or its exit code | `_spl_lane_end_failed`, `_spl_lane_end_seen` |
| 7.8 the first run | posts nothing: it writes `dispatch/lane-end-post/since`. An end older than `LANE_END_MAX_AGE_H` (72) is never posted | `_spl_lane_end_cut` |
| 7.9 undo | `LANE_END_POST=0` in the cron's environment, or revert the row | `do_spl_lane_end_post` |

A lane the holder ACCEPTED by hand has no `automation.log` line, so it gets no
post by itself. The holder posts it: `cd csi-spl-orc && LANE_END_LANE=c-123
DRY_RUN=0 ./run -a do_spl_lane_end_post` (a dry run prints the post). The same
command posts after a final refusal.

Test: `csi-spl-orc/src/bash/tests/spl-lane-end-post.tst.sh`. Its red controls:
two posts for one lane (planted: the record is not read); a post with no poll
(planted: the poll is not written); an overrule lost when the lease moves
(planted: only the holder's seat is read).
