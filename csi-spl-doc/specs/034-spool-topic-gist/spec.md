# Feature Specification: Download the Gist of a Topic

**Feature ID**: `034-spool-topic-gist` · **Milestone**: M3 · **Status**: Planned
**Created**: 2026-09-25 · **Lane**: topic-gist (docs only)
**Authority**: this file for the request and the open questions; `tasks.md` for
the build steps. Every one of them is Planned.

Status vocabulary follows `../README.md` §2.3: **Implemented** (cited), **Partial**
(missing part named), **Planned**. Nothing in this feature is built. The owner
decides how a download is performed; this file records the request.

## Naming

The owner wrote "jist". This spec spells the same word **gist**. The spelling
says nothing about what the file contains. That is OQ-1.

## The owner's request, verbatim (2026-09-25)

> add the functoinality to enable the download the jist of a topic - write this down in the git-spec I will figure out how exactly to perform that later on

## Clarifications

### Session 2026-09-25

- **The what is written down; the how waits.** **OWNER-STATED** (the quote
  above). Endpoint, renderer and file layout stay unnamed until the owner
  names them.
- **A topic is one `task_id`.** Spec 033: the level-1 opening message
  (`is_parent = 1`, the card in the middle pane) plus that topic's level-2
  lines (`is_parent = 0`, drawn only in the right-hand pane). A gist is of
  that one topic. **INFERRED** from 033, which already states the two levels.
  The level rule stays 033's.
- **Open and a download are different controls.** Spec 033 T016: Open is drawn
  on middle cards only and opens the right-hand topic pane. The pane-header
  link to `/t/<task_id>` was removed (`data-test="live-topic-open"` is absent
  from the topic pane; `LiveFeed` takes `openButton`). Where a download
  control sits is OQ-4.
- **Edits already have a register.** Spec 032: `message_revisions` is
  append-only. The view shows the latest body together with `edited_at`,
  `edited_by` and `revision`. Whether a gist carries the latest body or the
  history is OQ-6.
- **A read is per message.** Spec 003 `contracts/channels-v1.md` §7 (rdb
  `0028`): the topic read returns only the messages that principal may read.
  Refusing a topic does not tell "missing" apart from "not yours" (§7.1).
  Attachments follow §7.5 (rdb `0030`): knowing a `file_id` is not a grant.
  A download stays inside those two rules. Whether "may download" is exactly
  "may read", or a narrower grant, is OQ-7.

## Open questions for the owner

None of these is decided. A later edit records the answer beside the question.

| id | question | options named, none chosen |
|---|---|---|
| OQ-1 | What is the gist? | the full transcript of the topic; a summary; both |
| OQ-2 | When a summary is part of the gist, who writes it? | the hub; an agent; the browser. Falls away if OQ-1 is transcript only |
| OQ-3 | Which file format(s)? | md; txt; json; pdf; more than one of these |
| OQ-4 | Where does the control sit? | the topic pane header; a middle card; some other place. 033 T016 draws Open on middle cards only and leaves the topic pane header without that link |
| OQ-5 | What happens to attachments? | the file bytes are included; the gist carries links only |
| OQ-6 | What does an edit contribute (032 `message_revisions`)? | the latest body only; the revision history |
| OQ-7 | Which topics may a reader download? | The floor is already binding (FR-TG-007): the file contains only messages this reader may read under spec 003 §7 / rdb `0028` (per message, not per thread), and only attachments §7.5 / rdb `0030` already allows. Still open: whether download is exactly that read grant or a narrower one, and what a topic the reader can only partly read returns (the readable lines, or a refusal of the whole topic) |

## User stories

### US1 — download the gist of a topic (P1)

A reader who can already read at least one message of a topic asks for its
gist and receives a file of that one `task_id`. What the file contains is
OQ-1. Its format is OQ-3. The control they used is OQ-4.

### US2 — the file stays inside the read door (P1)

A message the reader cannot read stays out of the file, and so does any
attachment that message carries. A topic the reader cannot open is refused
under the same oracle rule as the topic read (003 §7.1): a missing topic and
a topic they may not read look the same. A topic the reader can only partly
read follows OQ-7, and the hidden lines stay out either way.

### US3 — edits and attachments follow the answer (P2)

Once OQ-5 and OQ-6 have answers, the file treats attachments and
`message_revisions` that way, and still obeys US2.

### US4 — the control sits where the owner says (P2)

The reader starts the download from the place OQ-4 names. Until that answer,
the product draws no download control.

## Functional requirements

| id | requirement | status |
|---|---|---|
| FR-TG-001 | A reader can download the gist of one topic: one `task_id`, its level-1 opening message plus its level-2 lines (033) | Planned — what "gist" contains is OQ-1 |
| FR-TG-002 | The download is a file in the format(s) the owner names | Planned — OQ-3 |
| FR-TG-003 | When the gist includes a summary, the producer is the one the owner names (the hub, an agent, or the browser). When OQ-1 is a transcript only, there is no summary | Planned — OQ-1, OQ-2 |
| FR-TG-004 | The control that starts the download sits where the owner names it. 033 T016 is the neighbouring control: Open is on middle cards only and opens the right pane; the pane header has no Open link | Planned — OQ-4 |
| FR-TG-005 | Each attachment is either included or linked, as the owner names, and remains subject to 003 §7.5 | Planned — OQ-5 |
| FR-TG-006 | An edited message contributes either its latest body or its `message_revisions` history (032), as the owner names | Planned — OQ-6 |
| FR-TG-007 | The file contains only messages this reader may already read (003 `channels-v1.md` §7, rdb `0028`, per message) and only attachments this reader may already fetch (§7.5, rdb `0030`). A refusal does not tell "no such topic" apart from "not yours" (003 §7.1) | Planned — this row is the floor; a narrower grant, and a partly readable topic, are OQ-7 |

## Success criteria

- **SC-TG-1**: After the owner answers OQ-1 through OQ-7, a reader who can
  read a topic receives a file that matches those answers, on dev and on prd.
  Not measured. `tasks.md` T010.
- **SC-TG-2**: A reader who cannot read a message of that topic receives
  neither that message nor its attachment in the file. The case already
  covered for the topic read is `TestMixedTopicHidesTheDMHalf`
  (`csi-spl-api/src/go/spool-hub-api/internal/hub/channel_privacy_test.go`):
  a reader who shares only the channel-tagged line of a topic receives that
  line and not the untagged half. Not measured for a download. `tasks.md` T009.

## Re-incarnate a discussion (SPL-8900)

Added 2026-12-21 under epic SPL-52. It lives here, not in a new spec folder,
because it is the first use of a topic's gist: an agent writes it as the
opening post of the new topic. It answers OQ-1 and OQ-2 for this action only
(a summary, written by an agent); the download (US1..US4) stays open.

### The owner's words (HUM-10, t1 35d083a3, 2026-12-21 14:32:54Z, verbatim)

> we need the ai-action on topic level which will be called - re-incarnate discussion
>
> meaning that the orchestrator agent promt another agent to copy the same title + the current date at end wit hthe yyyy-mm-dd format of the discussion and create the gist of that has happened in it + the lnks to the old discussion and create a new discussion out of it , if there are opened discussions in the old discussions they should be moved to the new discussion so that we could start fresh

Reading (OWNER-STATED, OQ-R1 A, below): "opened discussions in the old
discussion" are the old topic's **open issues**: every issue that links the
old topic and is not `done` or `diss`. Its loops move too (OQ-R3 B) and the
old topic is archived at the end (OQ-R4 B).

### What it does

1. **The action.** "Re-incarnate discussion" is one more entry of the AI
   actions group (`csi-spl-wui/src/utils/msg-ai-actions.mjs`, id
   `ai-reincarnate`, key `reincarnate`), mode `post` like Debate or Spec: no
   parallel mechanism. It is offered on topic level only: a topic row
   (`ai_kind: topic`) and a topic's opening card (`is_parent = 1`); never on
   a level-2 line or an issue. On a desktop `Shift + I` runs it on the
   selected topic card, or on the right panel's whole discussion
   ([081](../081-command-palette-and-pane-keys/spec.md) FR-019, SPL-9179).
2. **The ask.** The pick posts, as the member's reply in the old topic, the
   instruction the dispatcher desk reads (as every AI action post):
   `**AI action: Re-incarnate discussion** (ai-action=reincarnate): ...`. It
   carries the new title, computed in the browser: the old topic's title, a
   space, today's date in UTC as `yyyy-mm-dd`
   (`reincarnateTitle(title, now)`). A title that already ends with a date
   gets the new one in its place, never a second one.
3. **The seat.** The desk places one seat (one spool task) whose prompt is
   that post. The seat:
   1. reads the old topic as an agent of the workspace;
   2. creates a NEW topic in the same channel, its opening line the new
      title, and names the old topic as its origin, so it takes its
      priority (`DESK_ORIGIN` or `--origin`, spec 150 section 3.3.3);
   3. posts there the gist: what was asked, decided, done and is still
      open, each point linking its message in the old topic (`/t/<old>`
      links), and a link to the old topic itself;
   4. moves the old topic's open issues and its loops with
      `spool issue move-open --from <old> --to <new>` (the agent door of
      `POST /v1/topics/{old}/issues/move`, below);
   5. posts in the old topic one pointer line to the new topic;
   6. then archives the old topic: `spool archive --task <old>` (OQ-R4 B:
      the pointer is posted before the archive).
4. **Privacy of the gist.** The seat copies no secret (a key, a token, a
   password, a credential path) and no line of a direct message into the
   new topic; such a point is named ("a credential was exchanged, see the
   old topic"), never quoted. The topic read the seat uses already returns
   only the lines a reader may read (003 section 7).

### The move endpoint

`POST /v1/topics/{task_id}/issues/move` with `{"to": "<topic id or /t/ link>"}`:

- **Who**: the issue writers (`issueWriter`, as `POST /v1/issues/{ref}/discussions`).
  A guest or demo role, a member of another workspace and an anonymous call
  are refused as on that route. The caller must be able to read both topics
  (`resolveDiscussion` for `to`, `canReadTopic` for the old one); an
  unreadable or unknown old topic is 404 `not_found`, as a missing one.
- **What**: in ONE transaction, every issue of the workspace that links the
  old topic, is not deleted or archived and whose status is not `done` or
  `diss` gets the new topic linked (by the caller, now) and the old link
  removed. An issue that already links the new topic only loses the old
  link. A closed issue keeps its old link. The issue rows are locked
  (`FOR UPDATE`), so two moves at once move each issue once.
- **Target**: `to` must be live (409 `target_not_live`) and its opening post
  must link `/t/<old>` (409 `not_reincarnation`), so issues never move into
  an unrelated topic.
- **Agents**: the seat has no browser session; it calls the same rule as the
  agent issue op `move-open`: `spool issue move-open --as <id> --from <old> --to <new>`.
- **Loops** (OQ-R3 B): after the issues, every loop of the old topic, on or
  paused, takes the new topic and goes after the new topic's own loops, its
  order kept; an armed idle wait and an awaited agent of the old topic are
  dropped, the time keys kept (`store.MoveTopicLoops`,
  `internal/store/topic_loop_move.go`). The route does not archive the old
  topic: the seat does, last.
- **Queue rows**: the waiting lane requests of the moved issues go with them,
  at their place in the queue (spec 153 3.45).
- **Answer**: 200 `{"moved": ["SPL-12", ...], "loops_moved": 2, "asks_moved": 1, "to": "<new>"}`; an issue
  frame is fanned out for each moved issue. `to` equal to the old topic is
  400 `same_topic`.

### Open questions for the owner (re-incarnate): answered

Asked as one form (poll 75fe30e5, t1 35d083a3); the owner (HUM-10) answered
A/A/B/B/A (msg 72b18601-e44b-41a3-a137-132a6cd455a8, relayed by the dispatch
holder). Built as answered.

| id | question | answer |
|---|---|---|
| OQ-R1 | "opened discussions in the old discussion" = the old topic's open issues? | A: the old topic's open issues (not done, not dismissed) |
| OQ-R2 | Does a moved issue keep its link to the old topic as well? | A: no, it moves |
| OQ-R3 | Topic loops (spec 182) also hang on a topic: move them to the new topic? | B: move them |
| OQ-R4 | The old topic after the re-incarnation | B: it is archived (after the pointer line) |
| OQ-R5 | Who may pick the action | A: anyone who may post in the topic; moving the issues needs issue-write rights |

### The 10th issue starts it by itself (SPL-9726)

The owner's words (HUM-10, t1 96cccb6b, 2026-12-27, verbatim):

> Well, regardless of whether or not the issues are archived, they must be shown there, belonging to those discussions. (6cd4a2de)

> And then, if there are more than 9 issues, kicks the logic for the discussion incarnation. (b3d3b7bb)

> This is just done solely for the fact that humans cannot handle more than 10 items at once. (8d8c8267)

`do_spl_discussion_over_limit` (csi-spl-orc) runs every 5 min on the box that
holds the dispatch lease:

- **What counts**: all issues linked to the discussion, archived ones too,
  deleted ones not. `limit` is 9.
- **What starts one**: an issue that was not there before joins a discussion
  that then has more than 9. A discussion that was over 9 already starts one
  only with its next new issue. An issue that is taken out and comes back is
  not a new one.
- **What starts**: the dispatch holder gets one task, the same text as the
  menu action (`reincarnatePost`, run from the web page's own module). Nothing
  is posted in the discussion. The seat's steps above do the rest: the open
  issues move, the finished ones stay.
- **More than 9 open issues**: a re-incarnation would carry them all along, so
  the task names the split rule (spec 135 section 13) instead.
- **How often**: at most one start per run (the oldest new link first, the
  others wait for the next run) and one per discussion ever; the new
  discussion is another one.
- **Never for**: a paused or archived discussion, a direct message, an issue's
  own discussion, the lobby, the system channels, the issue backlog, one
  excluded in the cnf, one where a re-incarnation was already asked or such a
  task is queued or running. Also left out, because an agent may not read or
  answer there: a private scope, an encrypted workspace, a channel with AI
  agents off. An issue that joins during a pause is recorded; after the
  resume the next new issue starts one.
- **The record**: `$SPOOL_ROOT/dispatch/discussion-over-limit-<env>.state` on
  the box, and `.started.tsv` beside it. The first run, and a run whose state
  is lost or damaged, records and starts nothing. When the lease moves, the
  new box records first; it finds a start of the other box in the hub's copy
  of the task (kept 90 days), so none is started twice in that time. So the
  hub gets its copy first, and the holder's inbox only after the hub took it: a
  task the hub refuses counts as not sent, and the next run tries again. An issue
  that crosses the limit just before such a first run starts nothing; the next
  one does.
- **The switch**: cnf `env.box.discussion_over_limit` (`limit`, `workspaces`,
  `excluded`). It ships off. A workspace that is off keeps no record.
- **The report**: `ENV=prd ./run -a do_spl_discussion_over_limit` (the
  default) lists every discussion over the limit and what a run would do. It
  writes and sends nothing.

To turn it on: read the report, set `workspaces: { t1: true }`, land it, then
on each box that may hold the lease
`cd csi-spl-orc && BOX_CRONS_ONLY=discussion-over-limit DRY_RUN=0 ./run -a do_install_box_crons`.

### Requirements

| id | requirement | status |
|---|---|---|
| FR-RI-001 | A topic row and a topic's opening card offer "Re-incarnate discussion" in the AI actions group; a level-2 line and an issue do not. The selection bar's AI actions menu lists it too (it runs on each ticked topic's opening card) | Implemented (SPL-8900): `isTopicLevel`, `aiMenuItems` in `csi-spl-wui/src/utils/msg-ai-actions.mjs`; unit `tests/unit/msg-ai-actions.test.mjs`, e2e `tests/e2e/msg-ai-actions.test.mjs` and `topic-select-bulk.test.mjs` |
| FR-RI-002 | The pick posts the desk instruction with the new title `<old title> <yyyy-mm-dd UTC>` and the seat's six steps (the last: archive the old topic) | Implemented (SPL-8900): `reincarnateTitle`, `reincarnatePost` (same file); unit + e2e as above |
| FR-RI-003 | `POST /v1/topics/{task_id}/issues/move` moves the open issues of the old topic to the new one in one transaction, then its loops, issue writers only; the agent op `move-open` (`spool issue move-open --from <old> --to <new>`) is the seat's door to the same rule | Implemented (SPL-8900): `internal/hub/topic_issue_move.go`, `internal/store/issue_discussion_move.go`; contract `../039-spool-issues/contracts/issues-v1.md` section 2.3; tests `topic_issue_move_test.go`, `issue_discussion_move_test.go` (Postgres, two writers), `topic_loop_move_test.go` |
| FR-RI-004 | The gist links the old topic and copies no secret and no DM line | Partial (SPL-8900): stated in the seat's prompt (`reincarnatePost` step 3, unit-tested); what a seat writes is review only. The move itself checks that the new topic's opening post links `/t/<old>` |
| FR-RI-005 | A new issue that takes a discussion over 9 issues (archived ones count) hands the dispatch holder one re-incarnate task by itself, or the split rule when more than 9 are open; one start per run, one per discussion ever, none for what was over before | Implemented, ships off (SPL-9726): `csi-spl-orc/src/bash/run/spl-discussion-over-limit.func.sh`, judged by `src/bash/scripts/discussion-over-limit.py`; test `src/bash/tests/discussion-over-limit.tst.sh` |

<!-- version: 0.5.1 · updated: 2026-12-27 · last-edit: 2026-12-27T20:00:00Z -->
