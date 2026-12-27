# Lane brief: the night's reflection, night of {NIGHT} (one small task, refactor, from do_spl_reflection_gather)

> Generated from qto doc `4ba957e9-9937-475a-9c05-daadef78d8ec`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Class: refactor
Kind: specs_and_docs
Epic: SPL-2129
Spec: csi-spl-doc/specs/166-orchestrator-daily-rhythm
Topic: {DISCUSSION}
Discussion: {DISCUSSION}

Queued by `do_spl_reflection_gather` (spec 166 row B8, section 3.3), placement
slug `reflection-{NIGHT}`. Window: {SINCE} .. {UNTIL}, the last 24 h. Report
to the CURRENT dispatch lease holder (`cd csi-spl-orc && LEASE_CMD=show ./run
-a do_spl_dispatch_lease`) on task `dispatch-reflection-{NIGHT}`, kind result.
Never post in an owner topic or a channel. What HUM-10 gets is one message
card in the reflection discussion (steps 0 and 2), posted by the holder.

<a id="ws-doc-ba8e3f78-6d5e-4e23-af77-5282b5dbd573"></a>
## Why

Owner HUM-10, t1 msg 421e479a: "internal reflections ...
shoould be performed each 24h, starting from 20:00 till 07:00 CET". Poll
d102c775 Q4 A: "A Qto doc page per day in the system workspace, linked from
the morning owner digest; never git, the repo is public".

<a id="ws-doc-6973220b-1c48-4f5e-b38a-cf90936abdcf"></a>
## Origin topics

The live topics of the night's owner messages (section 4 of the gathered
file), newest first, without the backlog topic, relay hashes and archived
topics. They are for the page and the rows only: name them on the page as
links, and on a proposed row's `Topic:` and `Discussion:` lines. Your own
issue never links them (owner HUM-10, t1 8bdf63d0 msg 8eb8b0e9, SPL-7694:
"the reflection links only its own page, never the topics it read").
`Topic:` and `Discussion: {DISCUSSION}` above are the reflection discussion
of `#reports` (step 0). The placer files your issue on the brief's first
`topic <uuid>`, so the `Topic:` line keeps it off the topics of section 4
below (SPL-7826). The commit-links gate refuses a commit whose issue links
only the backlog topic (owner HUM-10, t1 ef94396b msg 61bf7791; SPL-5829).

{ORIGIN_TOPICS}

<a id="ws-doc-44037f87-1cf8-4db4-b807-55e25b144998"></a>
## Do

0. Every night's reflection goes into ONE discussion of `#reports`:
   `{DISCUSSION}` (cnf `env.rhythm.reflection_discussion`; owner HUM-10, t1
   1b31d6b1 msg e80d9623). The earlier nights are there too; yours is the
   night of {NIGHT}. HUM-10 gets ONE message card there (step 2) and nothing
   else of yours. Your issue is filed on it and links nothing else. Open no
   other topic, and never link an origin topic: an issue linked there shows on that
   topic's issue list and status card as unrelated work.
1. Read the gathered file below (also on the queuing box at `{GATHER_FILE}`).
   For each owner message id in its section 4, read the message
   (`spool tail --task <topic>` on the hub) and mark the **corrections**: the
   owner saying a rule was broken or a result was wrong, each with its msg id.
   On a busy night the paste is bounded to fit the start budget: section 4
   lists each topic once with its count of owner messages (read the topic's
   owner messages of the window on the hub, from any box), and a section
   past its cap ends with a "(N more line(s) not pasted ...)" line; those
   lines are in the whole file on the queuing box only.
2. Two texts, the page first, then the card.
   **The page** is the agents' own record. Write ONE Qto doc page in the workspace `system`, titled
   `Reflection {NIGHT}`, through `do_spl_desk_doctree` under your own seat
   in the operator workspace: `ENV=prd TENANT_ID=t1 DESK_AGENT=<you>
   DOCTREE_FS=repo` (the system docs are that tree; `TENANT_ID=system` has no
   desk seat on either box). No seat of your own: send the `DRY_RUN=0`
   command list to the dispatch holder instead. Its sections: CI reds,
   reverts, lanes ended without
   landing, owner corrections (msg id each), what each correction asks the
   fleet to change, the class share and the zombie count, the stalled wip
   issues (its section 7: each key, its title and its last commit; nobody
   carries them, so the owner should not have to ask for their status), and
   at most 3 proposed rows. An origin topic is named on the page as a link
   (`/t/<uuid>`) only.
   **The card** is what HUM-10 reads (owner HUM-10, t1 20199f5c msg 43cf96c4:
   "Instead of an ND file, present a simple message card, a nicely formatted
   one"). The whole review is in the message text, in plain English: no
   attached file, no page id, no link to the page. At most 4 table rows and
   at most 3 bullets, one line each, an issue linked as rule 24 of
   `csi-spl-doc/doc/help/how-to-post.md` says. Its form:

       **Night review, <day> <month>**

       | What | Last 24 h |
       |---|---|
       | Corrections by HUM-10 | <n> |
       | Corrections settled | <n> of <n> |
       | Failed test runs | <n>, from <n> causes |

       **What to remember**
       - <one line, with its issue link>

       checked: <what was read, and when, UTC>

   Send its text to the dispatch holder with your result (step 5), who posts
   it once (`do_spl_desk_reply DESK_TASK={DISCUSSION} DESK_TO=HUM-10`: the
   topic holds no human post, so name the human).
3. Each proposed row is refactor or bug, one small task, with its own
   `Class:`, `Epic: SPL-<n>` and `Spec: <spec folder on origin/master>` lines,
   and these two lines right after its heading, both naming the live topic it
   came from (the origin topic of the owner message it answers, else the
   discussion of the issue or lane it fixes):

   Topic: <topic uuid>
   Discussion: <topic uuid>

   The placer files the lane's issue on the brief's first `Topic: <uuid>`
   (`spl_lane_issue_topic`; it never reads `Discussion:`), and the lane map
   reads the first `Discussion:` line. Never `{DISCUSSION}`: it is the
   reflection discussion, not where a row came from; nor the backlog topic, whose
   push would fail commit-links. A row with no such topic is not sent as a spawn request: name it on the page
   as a question for the holder.
   Send each to the dispatch holder as a spawn request (kind task); it goes
   through the normal enqueue gates (`do_spl_spawn_enqueue`,
   `SPAWN_CLASS=refactor|bug`), so it runs the same night.
4. **Never git**: no commit, no file in the repository, no branch. The owner's
   messages may carry private matter; quote ids, not text, outside the page.
5. Result, to the dispatch holder only: the card's text, ready to post; then,
   for the agents, the page's doc id and title, the counts per section, the
   stalled wip keys (section 7), the rows sent.
   Nothing to land: end your issue with `LANE_ISSUE_OP=end` and the page id as
   the reason once the result is sent.

<a id="ws-doc-792db10a-56d9-4d93-af4b-db31c0b8b024"></a>
## The gathered file

{GATHER}
