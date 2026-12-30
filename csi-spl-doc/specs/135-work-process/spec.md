# 135: The work process: discussions, issues, lanes, docs, releases

Status: **v1.0, signed** by all four seats (section 10); rc1 43f203c17 signed unchanged.
Editor s135-claude (c-882). Owner questions Q1-Q8 (section 9) are the owner's to decide.
Merged from the four seat files in `reviews/` against origin/master
28484d78a. Build lanes make every code and doc-page change after v1.0;
this spec changes no code.

Paths: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `orc/` = `csi-spl-orc/src/bash/`.

## 0. The owner's ask

HUM-10, t1 #refactoring, topic 5ea2e615, 2026-10-12, verbatim:

> 18:02 "An owner question should not become an issue until the owner decides that."

> 18:02 "What we have been doing by now is omitting the part of doing some kind of official flow. Rather, we have been super agile in a way that the agents have been taking orders from me directly in the discussions. They have been implementing the features without actually going through the whole process of any certain issues, changing the statuses of the issues, keeping track, and so on and so forth."

> 18:04 "Probably the correct way for this whole system to work will be for the discussions to be discussions, but the concrete decision on what needs to be done and the tracking of the statuses must be reflected in the issues. The agents must be updating those issues constantly and also making sure that the documentation is kept up to date as well, just like a regular software project."

> 18:07 "One discussion might spawn one or more issues, but empty discussions (discussions without issues): why not? ... Maybe spawn one issue always, and the agents should discuss with me how to define the issue properly. ... Even if the entity of work is to do some kind of evaluation and some kind of answering my questions, just to keep track of what is happening. The issues might also be used for the mechanism of keeping the context window smaller and for the mechanism of being able to more quickly stop agents and start new instances of those agents."

> 18:21 "we need a panel with consensus once again to agree on the whole process - what objects are created - what role of what agents what is doing etc." ... "once agreed it will become as part of the overall development life cycle , related to the branching and deployment strategy"

Earlier, the rule the closer codes (t1 dee4081d, msg ea519baa): "Done should be the automatic target".

## 1. Today, measured

| fact | evidence |
|---|---|
| The rule exists, unenforced: "Agents do concrete, specced work as issues ... Talk stays in topics and messages" | `csi-spl-doc/specs/039-spool-issues/spec.md:93-97` (FR-008) |
| Commits citing an issue key | `git log origin/master --since=2026-10-05 --format=%s \| grep -cE 'SPL-[0-9]+'` -> 13 of 1959 subjects (s135-claude) |
| Eight statuses, any transition accepted | `api/internal/store/issues.go:25-44`; `applyPatch` sets any status (`issues.go:464-475`); `done` stamps `completed_at`, `diss` stamps `canceled_at` (`issues.go:484-494`); new = `eval` (`api/internal/hub/issues.go:323`) |
| History of every field change | `issue_events`, trigger-written (`rdb/0181_issue_events.sql:30-47,112`) |
| An issue's own discussion | a topic on `issues.task_id` in the reserved `issues` channel (`api/internal/hub/issues.go:27-31`); comments are notes on it (`api/internal/hub/issues_agent.go:263-297`) |
| Link from an issue to the discussion it came FROM | none: no column (`rdb/0047_issues.sql:44-75`); only blocker-made issues link their message (`api/internal/hub/blocker_issue.go:66`) |
| A blocker that tags anyone, the owner included, becomes a `todo` issue after 3 min | `api/internal/hub/blocker_issue.go:31-41,181` |
| A landed `fix/feat/perf/refactor(…, SPL-n)` commit or a `Closes: SPL-n` trailer sets `done`, hourly | `do_spl_issue_close_landed` (`orc/run/spl-issue-close-landed.func.sh:1-16`, 8202595fe), parse `orc/scripts/issue-close-landed.py:75-84` |
| The parser's header says a `docs` commit never closes; `commit_keys` closes on any `Closes:` trailer | `issue-close-landed.py:25-29` vs `:75-84` (s135-grok) |
| A lane's shas checked for still-open issues | `do_spl_issue_close_check` (4160581d3), not wired into `/exit-clean` (`git grep -l do_spl_issue_close_check` -> the action and its test) |
| Waiting for the owner | `do_spl_issue_needs_owner`: label `needs-owner`, open -> `blocked`, one "Needs owner" line; daily digest `do_spl_owner_digest_post` (both ada13012e) |
| Stale discard | `do_spl_issue_discard_stale` (a21286f20): `diss` + reason, never deletes; `needs-owner`, `keep` protect |
| UI-only `qas` accepted by a CI browser proof | `do_spl_qas_ci_accept` (368450c92) |
| Lane issue at placement, docs rule at exit | c-880, in flight, not on master |
| The deploys are path-filtered; a docs-only push gets no tag | `20_hub-build-deploy.yml:48-64,157`, `30_wui-build-deploy.yml:37-45,135`; the quality gate runs on every push (`10_ci-quality.yml:40-47`) (s135-grok) |

The gap: the hub has the issue machinery and several rules already landed
today. The flow from an owner post to a lane does not require an issue,
and nothing links an issue to the discussion it came from.

## 2. Objects

| object | created by | states, and who moves them | links | ends |
|---|---|---|---|---|
| **discussion** (topic) | whoever posts; the dispatch holder that takes it owns it (`SPEC-spool-fleet-roles.md:126-162`) | open; on hold (⏸️, `do_spl_react`); closed or archived by a human only | its issues: a `Source:` line in each issue, and the taker posts each key back into the topic (7.1) | a human closes it; issues it spawned stay and keep their link |
| **issue** | the dispatch holder, from the first answer (section 4) or before a spawn; the blocker rule; spec import (`do_spl_spec_import_issues`) | section 5's state table; every write by a named action | `Source:` (the discussion), `task_id` (its own discussion), assignee (the lane), parent (feature or spec epic), commits (key in subject scope or `Closes:`), release (the closer's comment) | `done` or `diss` with a comment; archive later |
| **lane** (agent + worktree + branch) | the spawner, for exactly one issue key (c-880: no key, no start) | `live` -> `done` in the lane map (`lane-map.sh put` / `done`); rotation and takeover keep the id and the key | `lifetime/issue`, the issue's assignee, branch `<id>-<slug>` | `/exit-clean` after ACCEPTED; worktree and branch removed |
| **spec** | a panel (seats + editor), `csi-spl-doc/specs/NNN-*/` | draft -> v1.0-rc -> v1.0 signed; owner questions decided by the owner | an issue for the panel itself; a spec epic for its build issues | superseded by a later spec named in its header |
| **doc page** | the lane whose behaviour change needs it | none: git history; one home per rule (`fleet-rules-index.md`, `do_check_fleet_rules_drift`) | the commit citing the issue key | edited in place |
| **release** (v-tag) | CI inside the hub (20) or WUI (30) deploy, `do_release_version` | minted once, never edited | commits since the previous tag -> their keys -> issues | permanent |

### 2.1 Issue kinds, by label

No new status or column (all seats).

| label | the work | done when |
|---|---|---|
| (none) | build: code, test, land | its citing commit lands (section 5) |
| `answer` | an evaluation, an analysis, an answer to the owner | the answer is posted in the discussion; the closing comment links it |
| `needs-owner` | on any issue: a step only the owner can take | the owner acts; `OWNER_STEP_CLEAR=1 do_spl_issue_needs_owner` |

## 3. Roles

| role | does | never does |
|---|---|---|
| **owner** (HUM-10) | says what the work is; agrees the entity of work (eval -> todo); decides owner questions and whether a question becomes an issue; pauses work (`onhold`); reopens a `done` issue; closes discussions | is filed an issue by the blocker rule; is asked to move a status or paste a command |
| **orchestrator** (`c-001`) | decides; places, re-seats and closes lanes; refuses a placement without an issue key; verifies "live" claims; prd operations the dispatchers' harness refuses | takes a post the dispatch holder took; files issues for a discussion it does not own |
| **dispatchers** (`c-002`/`c-003`, the lease holder) | take the post (`do_spl_take`); file the issue(s) in `eval` from the first answer; define each with the owner and set `todo`; mark `needs-owner` while an owner question blocks; spawn the lane; tell the owner in the source topic with the key and the sha | build lane code; file an issue for a question addressed TO the owner; set `done` on a claim nobody checked; dispatch on standby |
| **lane agents** (c-, g-, m-, a-, q-) | one issue; cite its key in the landing commits; keep the issue's restart card current and comment a checkpoint per landed sha, blocker and rotation (section 7); docs in the same lane; end the issue with a reason if they stop without landing | a second task; another issue's status; posting in the owner's topic; setting their own issue `done` by hand |
| **panel seats + editor** | one seat file each against a named sha; the editor merges `spec.md`, tallies, collects signatures; the panel's issue is `answer`-labelled | another seat's file; deciding an owner question |
| **language reviewer** (agy) | the last word on multilingual user-facing text, as a subtask of the text's issue | blocking English rule text or code commits |
| **CI** | the quality gate on every push; hub and WUI deploys to dev and prd with a minted tag; the UI `qas` proof | choosing a status; reviewing a design |
| **the closer** (hourly cron) | `do_spl_issue_close_landed`: sets `done` on a citing commit, with sha and release link | closing an epic or a feature; re-closing what the owner reopened |

## 4. The flow

| # | step | status | who | tool |
|---|---|---|---|---|
| 1 | the owner posts | - | owner | WUI |
| 2 | taken within 3 min | - | dispatch holder | `do_spl_take` |
| 3 | first answer: the issue(s) (Q1); an evaluation or question is an `answer` issue; acks, chatter and announcements file none | new -> `eval` | holder | `do_spl_issue_create`, description starts `Source: /t/<uuid>`; the key posted back in the topic |
| 4 | a question TO the owner stays a line in the discussion (Q2) | the issue it blocks -> `blocked` + `needs-owner` | holder or lane | `do_spl_issue_needs_owner` |
| 5 | the entity of work agreed with the owner, or covered by a standing order (refactoring rounds, `SPEC-spool-fleet-roles.md:63-77`) | `eval` -> `todo` | holder | `do_spl_issue_update` |
| 6 | a lane spawned for the key; several lanes of one decision sit under one `feature` | `todo` -> `wip`, assignee = lane | spawn path | c-880 (`spawn-window.sh`) |
| 7 | branch, commits `feat(<area>, SPL-n): ...`, pre-push gate, rebase, push to master | checkpoint comment per landed sha | lane | `git`, `do_check_pre_push`, `do_spl_issue_comment` |
| 8 | quality gate; hub/WUI deploy to dev and prd with a tag when their paths changed | - | CI | workflows 10, 20, 30 |
| 9 | the citing commit on master | -> `done` (Q3) | the closer, hourly | `do_spl_issue_close_landed` |
| 10 | before exit: no named issue still open; docs changed or `Docs: none (<why>)` | - | lane | `do_spl_issue_close_check` + c-880's docs check in `/exit-clean` |
| 11 | a lane that stops without landing | -> `diss`, `onhold` or `blocked` + reason | lane | `do_spl_lane_issue LANE_ISSUE_OP=end` (c-880) |
| 12 | the owner told, in the source topic, with the key, sha and release | - | holder | `do_spl_desk_reply` |

An `answer` issue skips 6-9: whoever answers posts the answer and closes the
issue with a `Closes:` commit (a panel) or `do_spl_issue_update
ISSUE_STATUS=done` plus a comment linking the answer (no commit).

## 5. Issue states

| from | to | when | who |
|---|---|---|---|
| (new) | `eval` | filed at the first answer | holder |
| `eval` | `todo` | entity of work agreed | holder |
| `eval`, `todo`, `wip`, `onhold` | `blocked` | waits on the owner (`needs-owner`) or on someone named in a comment | holder, lane |
| `blocked` | `todo` / `wip` | answered | holder |
| `todo`, `wip` | `onhold` | paused on purpose (the owner's word) | holder |
| `todo` | `wip` | lane spawned | spawn path |
| `wip` (any open) | `done` | a citing commit on master | the closer |
| `wip` | `qas` | only when a human asks for a review (Q7) | holder |
| `qas` | `done` | the review passes, or the CI browser proof for UI-only | reviewer, `do_spl_qas_ci_accept` |
| `qas` | `wip` | sent back | reviewer |
| any open | `diss` | not work, stale, or dropped, with a reason | holder, `do_spl_issue_discard_stale`, lane at exit |
| `done` | (reopened) | the owner reopens | owner; the closer never re-closes for the same sha |

```mermaid
stateDiagram-v2
    [*] --> eval: first answer
    eval --> todo: agreed
    todo --> wip: lane spawned
    wip --> done: citing commit (closer)
    wip --> qas: a human asks for review
    qas --> done: review / CI proof
    qas --> wip: sent back
    eval --> blocked
    todo --> blocked
    wip --> blocked: needs-owner / waits
    blocked --> todo: answered
    todo --> onhold
    wip --> onhold
    onhold --> todo
    eval --> diss: reason
    todo --> diss: reason
    done --> [*]
    diss --> [*]
```

The hub keeps accepting any transition (`issues.go:464-475`): the owner and
the WUI must stay able to correct a status. The actions above are the only
writers in the flow; `issue_events` shows any jump outside the table.

## 6. Branching and deployment

All four seats: **keep the trunk** (Q5). One `master`; a lane branch is
scratch, removed after the land; fetch, rebase, `do_check_pre_push`, `git
push origin HEAD:master`; CI deploys dev and prd and mints the tag
(`developer-guide.md` 1.1-1.3). The issue rides on this path:

- the key in the landing commit's subject scope, or a `Closes: SPL-n`
  trailer, is the link from trunk history to the issue, and what the closer
  reads;
- a docs-only push gets no deploy and no tag: its issue is `done` when the
  commit lands;
- a `Refs: SPL-n` trailer or a body mention links without closing.

How hard the key is enforced is Q6.

## 7. Context and restart

### 7.1 The card

The issue description starts with a card (s135-grok), kept current by the
lane with `do_spl_issue_update ISSUE_DESCRIPTION_FILE=...` (budget 20000
characters, `issues.go:71`):

    ## Source
    /t/<topic uuid>
    origin issue: <url of the issue the lane came from; spec 153 3.12, absent for none>

    ## Restart
    - key: SPL-n
    - spec: csi-spl-doc/specs/NNN-slug/spec.md (or none)
    - scope: <paths>
    - must not touch: <paths>
    - test: <one command>
    - last citing sha: <sha or none>
    - next: <one line>
    - open question: <one line + who has it, or none>
    - docs: <path, or none: why>

Below it: the owner's words and the acceptance.

### 7.2 Checkpoints

A comment `checkpoint: <what>; next: <one line>` per landed sha, per blocker
raised, and per rotation, watchdog restart or takeover. The rotation composes
it from handoff sections 3, 5 and 6 only, never terminal lines, which can
carry secrets (`specs/102-agent-lifetime/spec.md` 5.3) (s135-claude).

### 7.3 Restart from the issue alone

A fresh agent's brief is `spool issue get <key>`: the card, the last
checkpoint, the lane branch and its wip ref (102 5.4) when the work has not
landed, a new branch off `origin/master` when it has. `handoff.md` stays the
machine detail for the same id; the hold directory
(`SPEC-spool-fleet-roles.md:43`) is a cache of the card, not the source,
because it dies with the box (s135-grok). Role seats are not assignees of
build work: their lanes never end. Proof to build: kill a lane mid-task,
respawn from the key alone, reach the same next step.

## 8. Today's lanes and the build after v1.0

| lane | keep / change |
|---|---|
| c-880 | KEEP: issue at placement, key in the seed, no key no start, exit refuses `wip` with no landed citing sha and no reason, the docs rule. CHANGE: call `do_spl_issue_close_check` for the land half (no second parser); write the `Source:` line and the card |
| c-350 | KEEP the rule. BUILD: `blocker_issue.go` files no issue for a blocker that tags a human with the owner role; the issue that waits gets `needs-owner` instead |
| c-340 | KEEP as landed (a21286f20) |
| c-339 | KEEP as landed (ada13012e): `needs-owner` + daily digest |
| c-341 | KEEP as landed (8202595fe, 4160581d3): `done` is the automatic target. CHANGE: make `issue-close-landed.py:25-29` and `commit_keys` agree |
| slice checks (g-342..) | KEEP read-only; input to the discard and the closer |
| c-373 (SPL-2358) | BUILT: `do_spl_epic_stall_check`, on the idle filler's 10-min tick. An epic run "two lanes at a time" (title, or `EPIC_STALL_KEYS`) with an open issue, 0 live lanes and 0 queue rows naming its keys, and its last issue done > 30 min ago, gets ONE blocker to the dispatch holder (epic, topic, next rows) per 6 h; it never spawns. A round's plan rows that are not issues yet stay invisible to it |
| c-488 (SPL-2370) | BUILT: work groups (section 11). The stall check also reads every group: waiting rows and fewer than its width N in flight for 30 min is a stalled group, ONE blocker per group per 6 h (`spl_spawn_group_stall`) |

Build order: (1) c-350's blocker exclusion; (2) c-880 with the card and
`close_check` in `/exit-clean`; (3) the parser header fix; (4)
`spl-issue-update.func.sh:6-7` still says `in_review` (one-line fix); (5) the
doc pages (Q8): `developer-guide.md`, `SPEC-spool-fleet-roles.md`,
`SPEC-spool-task-lifecycle.md`. No new column, no new status, no branch-model
change.

## 9. Owner questions

| Q | question | A | B | panel | recommendation |
|---|---|---|---|---|---|
| **Q1** | Does every discussion an agent takes get an issue? | yes, at least one from the first answer; evaluations and answers to you are `answer` issues; acks, chatter and announcements none | only when concrete work, evaluations included, is named; pure talk none | A: claude, agy, mistral; B: grok | **A** (your 18:07 "maybe spawn one issue always") |
| **Q2** | A question agents ask YOU (a decision): what is it in Issues? | a line in the discussion; the issue it holds up is `blocked` + `needs-owner` (in your daily digest); your answer unblocks it or creates new issues; a blocker that tags you no longer files an issue | its own `eval` issue, labelled `needs-owner` | A: all four | **A** (your 18:02 rule) |
| **Q3** | When is an issue `done`? | automatically, when its citing commit lands on master (the hourly closer; today's default, set by c-002 from your ea519baa) | `qas` once deployed to dev and prd; `done` on acceptance (dispatcher ACCEPTED, CI proof, or you) | A: grok, agy, mistral; B: claude | **A** (3 to 1) |
| **Q4** | Where do the source link and the restart card live? | the top of the description, the key posted back in the topic; no migration | new columns (`source_task_id`, scope, test, head sha) | A: grok; claude B, yields to A until a gate needs a column | **A** |
| **Q5** | Does the branch model change? | no: trunk, rebase, pre-push gate, push to master, CI deploys dev and prd, minted tags | a branch per issue, merged after `qas` | A: all four | **A** |
| **Q6** | How hard is the issue key enforced on commits? | at the lane's exit (c-880 + `close_check`); the fleet's key rate is measured weekly | also the pre-push hook: one warn week, then a lane push without a key is refused | A: grok; B: claude | **A**, then B if the measured rate stays low after two weeks |
| **Q7** | What is `qas` for? | a review a human asked for; nothing automatic enters it | remove it (a migration and a WUI change) | A: grok, claude | **A** |
| **Q8** | Where do the docs of this process live? | build lanes update `developer-guide.md` (a material change: every coder re-confirms, its section 6), `SPEC-spool-fleet-roles.md`, `SPEC-spool-task-lifecycle.md` | a new page only; the guide points to it | A: claude | **A**: the guide holds the branching strategy |

## 10. Panel and consensus

Seat files: `reviews/s135-claude.md` (c-882, 7c90b87f1),
`reviews/s135-agy.md` (a-353, 6fc84ad75), `reviews/s135-grok.md` (g-351,
303ebfe40), `reviews/s135-mistral.md` (m-352, 465417b10). Each commit is its
own one file (`git show --stat`).

| decision | claude | agy | grok | mistral | in v1.0 |
|---|---|---|---|---|---|
| issue from the first answer, in `eval` | every taken discussion | every discussion | concrete work only | every discussion | every taken discussion (Q1) |
| `answer` issues for evaluations | yes | yes | yes | n/a | yes, label `answer` |
| owner question: no issue until he decides | yes, blocked + `needs-owner` | yes | yes, `do_spl_issue_needs_owner` | yes | yes (Q2) |
| blocker that tags the owner files no issue | yes | n/a | yes | n/a | build (c-350) |
| `done` | `qas` after deploy, then acceptance | automatic on land | automatic on land | automatic on land | automatic (Q3, 3:1) |
| `qas` | acceptance step | review | a human-asked review | lane sets it | a human-asked review (Q7) |
| source link | new column | `task_id` (that is the issue's own topic, not the source) | description line + key posted back | n/a | description line (Q4); since SPL-1593 an enforced link table, rdb 0194 (owner t1 fcf09921, msg 62f96f94; issues-v1 §2.2) |
| restart state | checkpoint comments | hub record + hold dir | the card in the description | logged in the issue | the card + checkpoints (7) |
| branching | trunk | trunk | trunk | trunk (+ per-part CI) | trunk (Q5) |
| key enforcement | pre-push after a warn week | n/a | exit check | n/a | exit check, measured (Q6) |
| docs | c-880 exit gate | when the task needs it | same commits or `Docs: none` | lane updates | same lane, `Docs: none (<why>)` |
| c-341 | to `qas` | keep `done` | keep `done` | keep `done` | keep `done` |

Not folded, with the reason:

- s135-mistral, option A of section 4 (per-part CI gates): spec 133's
  subject, not this process.
- s135-mistral, "should the orchestrator hold the lease for prd operations"
  as an owner question: already the rule (`SPEC-spool-fleet-roles.md:16`).
- s135-mistral, "CI moves issues to done": the hourly closer cron does,
  not a workflow; "wf 10 deploys both environments": workflows 20 and 30
  deploy, 10 is the gate.
- s135-mistral, the quote "one issue at least, from the first answer"
  credited to the owner: it is the panel brief's wording.
- s135-agy, the issue's link to the discussion "via `TaskID`": `task_id`
  is the issue's own discussion (`api/internal/hub/issues.go:27-31`).

Signatures on v1.0-rc1 43f203c17 (replies on `dispatch-5ea2e615`); v1.0 is
that text with this table and the status line filled in:

| seat | signed |
|---|---|
| s135-claude | SIGN (editor, c-882) |
| s135-agy | SIGN (a-353, msg 072a16ee) |
| s135-grok | SIGN (g-351, msg 2f430818) |
| s135-mistral | SIGN (m-352, msg 4cc5d42c) |

## 11. Work groups: N lanes at a time, one lane is N = 1

Owner HUM-10, t1 d4c0c0a8 (2026-10-17), msg 09958ea6: "We need a mechanism
to be able to queue more than one work ... or the running of one is a
subcase of running one or multiple in parallel", and msg e8b2b36a: "When
there is one, there will always be many". SPL-2370, epic SPL-2368.

### 11.1 Today, measured (origin/master 32337edbb)

- An ask is one row in `fleet_asks` (rdb 0097); a spawn request becomes a
  queue row by `do_spl_spawn_enqueue`: `spl_spawn_q_resolve`
  (`spl-spawn-enqueue.func.sh:43`) then the hub's queue op with the
  placement `<vendor>:<slug>` and the class (`:44`, rdb 0180 + 0195); the
  sender is told its position (`:53`).
  A human sender (`HUM-<n>`) has no spool inbox: its "queued" and "placed"
  notes go to the dispatch lease holder instead, naming the human, the full
  topic and the lane, for an In progress post there (`spl_spawn_q_reply`,
  SPL-2429).
- The position is computed on read by the hub (`askPositions`,
  `store/fleet_ask.go:251`: class rank `askClassRank` `:174`, then
  `enqueued_at`); the orc reads the queued and placing rows with
  `spool ask list --role orch` (`spl-spawn-queue.func.sh:84`, ordered
  `:89`).
- The placer (`do_spl_spawn_place`, every minute on the orch box) reads the
  rows (`spl-spawn-place.func.sh:88`), places nothing while one it launched
  is placing (`:95`, ONE AT A TIME), picks the line (`:98`) and the band
  (`:105`) and takes the head (`:106`): the brief is `<slug>.md` in the
  briefs dir (`spl_spawn_place_brief`, `:286`), the launch is
  `spawn-window.sh` (`:337`) and the row closes `done "placed: <ID>@<box>"`
  (`:345`, `spl-spawn-placed.func.sh:27`).
- Nothing follows a row after it is placed: when its lane lands or closes,
  no code queues the next one. An epic run "two lanes at a time" needs the
  dispatcher to queue the next pair by hand; the stall check (SPL-2358) found
  3 stalled epics on its first tick (SPL-2151, SPL-2130, SPL-2129, idle
  10-27 h), and a 4-lane ask showed as 1 queue row (ask 0a4acf1c).

### 11.2 The group

A work group is keyed by its epic and holds ordered rows (class, placement
`<vendor>:<slug>`, the issue key the lane closes) and a width N:

`GROUP_EPIC=SPL-2151 GROUP_WIDTH=2 GROUP_ROWS=<file> ./run -a do_spl_spawn_group_put`

one row a line, `<class> <vendor>:<slug> <ISSUE-KEY> [urgent|<owner msg
uuid>]`. The file is `<spool root>/dispatch/groups/<EPIC>.json` on the orch
box, next to the briefs the placer needs anyway; a re-put may change the
width or add rows and keeps the rows' recorded ends. Each row's brief
carries `Issue: <ISSUE-KEY>`: the placer files the lane's issue from the
brief, and the enqueue refuses a brief with neither that key nor a
`Spec:`/`Epic:` pair (SPL-2355), so a row without it stays waiting.

A row's state is read, never kept by hand:

| state | read from |
|---|---|
| waiting | no ask on the hub yet |
| open, queued, placing | its ask is open, queued or acked (in flight) |
| running | its ask is done `placed: <ID>@<box>` and that lane is live in the lane map (or was placed under `SPAWN_GROUP_GRACE_MIN`, 15) |
| done | its issue is done (read alone when the epic's list leaves it out: an archived issue, SPL-5864): the lane landed |
| closed | its issue is diss (read alone as for done), or its lane is gone with the issue not done |
| failed | its ask was declined or dead |

done, closed and failed are kept in the group file: the hub prunes closed
asks after a week. Each row's ask id is derived from fleet, epic and slug (a
UUID), and the hub's put is idempotent on it, so no tick, re-put or second
machine can queue or place a row twice.

### 11.3 The placer keeps N in flight

Step 0b of every placer tick (`spl_spawn_group_feed`): per group, while a
row has not ended, the lane map and the epic's issues are read at most once
per `SPAWN_GROUP_POLL_MIN` (2); the ends are recorded; the ask of a row
whose issue is already done or diss leaves the queue (declined); and while
fewer than N rows are in flight the next waiting rows are put on the hub and
queued through `spl_spawn_q_enqueue`, the same function
`do_spl_spawn_enqueue` calls. From there a group row is a queue row like
any other: the bands, the bypass and ONE AT A TIME apply to it unchanged. A
single request is a group of one row at width 1: one mechanism, no second
queue. `./run -a do_spl_spawn_group_list` shows each group (done, running,
in line, waiting) and each row.

### 11.4 The backstop

`do_spl_epic_stall_check` (section 8) reads every group: waiting rows and
fewer than N in flight continuously for `EPIC_STALL_IDLE_MIN` (30) is a
stalled group (the placer is not feeding it: its cron, the hub or a brief),
and the dispatch holder gets ONE blocker per group per `EPIC_STALL_REPEAT_H`
(6), naming the next rows.

Tests: `csi-spl-orc/src/bash/tests/spl-spawn-group.tst.sh` (4 rows at width 2
run to the end with no hand step; width 1 matches a single enqueue; a
landed, a closed and a failed lane each free a slot; bands still apply; no
duplicate placement; the stall; a control: today's placer places none of
the rows).

## 12. Required issue attributes

Owner HUM-10, t1 457d4cd2 (msgs 07546ba0, 83fedc09, 835e06b1, 80901441,
864d29bd): every issue says why it exists, its scope and its acceptance
criteria, so a reader with a middle-level grasp of the spool understands it
at a glance and can trace it back to the discussion. The attributes are
required **at creation** of every new issue (answer A); existing issues are
not touched. Each attribute has its own issue (SPL-8203..8207) and lane.

- **Phase 1 (now):** each attribute is a `Name: value` line in the
  Description (owner msg 835e06b1), for example
  `Context / Why: the owner cannot trace agents' work to its discussion`.
- **Phase 2 (later):** each attribute moves into its own NOT NULL field.

Rollout (holder c-003 msg cde281a5): the writers (WUI template, agents'
filing) and the check's code land first, with the check not yet called; the
two doors call it in a second push, once every box's filing checkout
carries the writers. That push is P2-07 (14.6): since then a create is refused.

The one check (SPL-8203), `api/internal/hub/issue_required_attrs.go`: a new
issue created through the browser (`POST /v1/issues`) or by an agent
(`spool issue create`) is refused with HTTP 400 `issue_attrs_required` when
one of its five `attr_*` fields is unset after it followed its line (14.4), or
a check of `issueAttrChecks` names a field. One error names every missing field. Not
checked: epics and features (they are the anchor), subtasks (their parent, a
level-2 issue, carries the lines), issues the hub files itself (the blocker
sweep, the epic-cascade bug) and every update. The hub option
`IssueAttrs` is `required` unless set to `optional`; only the hub package's
test setup lowers it.

An attribute lane adds its line in three places that list the same names:
`IssueAttrLines` (hub), `ISSUE_ATTR_LINES` in
`csi-spl-wui/src/utils/issue-attrs.ts` (the new-issue template; its unit
test compares the two lists) and the agents' filing
(`spl_lane_issue_attrs` in `orc/run/spl-lane-issue.func.sh`,
`spl_issue_field_args` in
`csi-spl-orc/lib/bash/funcs/spl-desk-issue.func.sh`, which sends flags, not lines,
`_spl_spec_attrs_env` in `orc/run/spl-spec-import-issues.func.sh`). A check
that needs more than a present line (a value from a fixed set, an epic, a
linked discussion) goes in `issueAttrChecks`; it may read a line with
`IssueAttrValue`.

### 12.1 Context / Why (SPL-8203)

`Context / Why: <the user or system problem this issue solves>`. The name
is matched at the start of a line in any case, a list marker or bold around
it allowed; the value must be on the same line and not empty.

- **WUI:** the new-issue form opens with `Context / Why: ` in Description;
  once the doors refuse, the hub's refusal shows as the save error's reason.
  Above 820 px the new issue is the sheet's top row, and its Description
  editor sits in that row, under the cells (SPL-8976): the lines are seen
  and filled before Create, and what Create sends is what the row shows. A
  phone keeps the full-screen form. Test:
  `csi-spl-wui/tests/e2e/issues-newrow-desc.test.mjs`.
- **Agents:** `do_spl_lane_issue` writes the line from `LANE_ISSUE_CONTEXT`,
  else the brief's own `Context / Why:` line, else derived from the
  brief's heading and topic (place) or the title and topic (discussion);
  `do_spl_issue_create` and `do_spl_issue_update` send `ISSUE_CONTEXT` as
  `--context`, to its own field (14.4, P2-05a); the spec import sets it on
  each created task row, never on an update. The automatic filers write
  their own: the alert issue tick (`ISSUE_CONTEXT`), the vendor terms check,
  the lane-end overrule follow-up (`_spl_lane_end_file`) and the epic close
  probe (its JSON fields `attr_*`); none writes a line (P2-05g).
  Epics (the spec import's missing epics, the epic backfill) need none.
- **WUI "Turn into an issue"** (SPL-8212), a message's AI action, creates
  nothing: it opens the Issues page's new-issue draft prefilled, the
  message's first line as the title, the lines of `ISSUE_ATTR_LINES`
  (`Traceability anchor` carrying the message's link, once that line is
  listed), then the message and its source, its topic as the discussion.
  The member fills the lines in and presses Create, where the check runs.
  The draft rides in memory to `/issues`, no query names it
  (`utils/issue-draft-handoff.ts`, `composables/useIssueDraftEntry.ts`);
  the selection bar no longer offers it in bulk. Test:
  `csi-spl-wui/tests/e2e/msg-ai-issue-draft.test.mjs`.

### 12.2 Scope & Non-Goals (SPL-8204)

`Scope & Non-Goals: <what is in, what is left out>`, the second line of
`IssueAttrLines`, matched as 12.1. For a bug the value is its reproduction
and its expected vs actual result.

- **WUI:** the new-issue template's second line, `Scope & Non-Goals: `.
- **Agents:** `do_spl_lane_issue` writes it from `LANE_ISSUE_SCOPE`, else
  the brief's own `Scope & Non-Goals:` line, else a pointer to the brief's
  scope (a `Class: bug` brief: to its reproduction and expected vs actual)
  or, with no brief, to what the discussion decides; `do_spl_issue_create`
  sends `ISSUE_SCOPE` as `--scope`; the spec import sets it on
  each created task row. The alert issue tick writes a bug's value
  (reproduction: the alert's source and fingerprint; expected no alert,
  actual its count); the vendor terms check, the lane-end overrule
  follow-up and the epic close probe write their own.

### 12.3 Acceptance Criteria (SPL-8205)

`Acceptance Criteria: <what must be true for the issue to be done>`, the
third line of `IssueAttrLines`, matched as 12.1.

- **WUI:** the new-issue template's third line, `Acceptance Criteria: `.
- **Agents:** `do_spl_lane_issue` writes it from `LANE_ISSUE_ACCEPTANCE`,
  else the brief's own `Acceptance Criteria:` line, else derived: the
  brief's ask is on master, the tests it names pass and its files not to
  touch are unchanged (a `Class: bug` brief: its reproduction shows the
  expected result and a test that was red on the bug is green) or, with no
  brief, what the discussion decides is done and answered there;
  `do_spl_issue_create` sends `ISSUE_ACCEPTANCE` as `--acceptance`; the
  spec import sets it on each created task row (its `tasks.md` line done
  and ticked). The alert issue tick writes "the alert no longer fires after
  the fix, and a test that reproduces it is green"; the vendor terms check,
  the lane-end overrule follow-up and the epic close probe write their own.

Tests: `api/internal/hub/issue_required_attrs_internal_test.go` (the line
rule's cases, `TestIssueRequiredAttrsScope`, `TestIssueRequiredAttrsAcceptance`, `TestIssueRequiredAttrsAnchor`, `TestIssueRequiredAttrsTypePriority`, the shared check with a second line and two checks),
`issue_required_attrs_test.go` (both doors, with the second push: refused,
created, epic and subtask exempt, update not checked, `optional` control);
`csi-spl-wui/tests/unit/issue-attrs-template.test.mjs`;
`orc/tests/spl-lane-issue.tst.sh`, `desk-actions.tst.sh`,
`spec-import-issues.tst.sh`, `alert-issue-tick.tst.sh`,
`spl-vendor-terms-check.tst.sh`, `spl-lane-end-post.tst.sh` (the attrs
cases).

### 12.4 Default values: never null or empty (SPL-8205 add-on)

Owner HUM-10, t1 3bd6710e, msg ba32ca1c (2026-12-23): "make sure to add
some default values for the newly required attributes to enforce the
certain non null values".

The default value of every attribute (Context / Why, Scope & Non-Goals,
Acceptance Criteria, Traceability anchor, Type & Priority) is `to be defined`
(`IssueAttrDefault`, `api/internal/hub/issue_required_attrs.go`). It is
applied in the hub, the one place every create passes (the browser and agent
doors, the CLI, every orc filer, the blocker sweep and the epic cascade), so
no filer needs its own default:

- **Create:** the default is in the attribute's own field (section 14, rdb
  0434: NOT NULL, `to be defined`), never in `description`, which is stored as
  it was sent. Until P2-03c the hub wrote a missing line into it.
- **Lines and fields in step** (`issueFollowLines`, rules 2 and 3 of 14.4): a
  create takes the value of each line whose field the request does not name;
  an update takes a changed one, and a placeholder never replaces a value. A
  field that is still unset counts as the value its old line had, for a
  changed line as for a removed one, which is what it holds once P2-08 has
  run. A field cleared by a request has its line set to `to be defined`.
- **Read** (`toIssueJSON` -> `issueAttrsOf`): a single issue (not an epic or a
  feature) carries `attrs`, `{name: value}` for each attribute, `to be
  defined` where neither the field nor its line has a value.
- **Definition of Done (SPL-8208)** gets no default: it is a done-gate whose
  lines must carry evidence, and a default would be fake evidence; an issue
  without its block stays ungated, as SPL-8208 defines (phase 2 moves these
  into dedicated columns and updates the DoD gate and
  `csi-spl-doc/doc/md/issue-definition-of-done.md`: see section 14).

Tests: `api/internal/hub/issue_attr_defaults_internal_test.go`
(`TestIssueFollowLines`, `TestIssueAttrsOf`, `TestIssueAttrDefaultsCreate`,
`TestIssueRequiredAttrsOldIssueReads`) and `issue_fields_follow_test.go`
(`TestIssueFieldsFollowLines`, `TestIssueFieldsFollowTwoAtOnce`).

### 12.5 Traceability anchor (SPL-8206)

`Traceability anchor: <epic, spec, discussion>`, the fourth line of
`IssueAttrLines`, matched as 12.1 (owner HUM-10, msgs 83fedc09 and
835e06b1). Its default is 12.4's (msg ba32ca1c).

- **Checks:** a line of words is not an anchor, so two `issueAttrChecks` go
  with it: `issueAnchorEpic` names `epic` when the create carries no `epic`
  or `parent` (`parent_number`), `issueAnchorDiscussion` names `discussions`
  when it links none (an empty list, or no list and no `/t/<id>` link in the
  description or in `attr_anchor`).
  A workspace with no open epic or feature of its own has none to choose, so
  there a create is not refused for its epic (`hasOpenEpic`).
- **WUI:** the new-issue template's fourth line, `Traceability anchor: `;
  "Turn into an issue" (12.1) fills it with the message's link.
- **Agents:** `do_spl_lane_issue` writes it from `LANE_ISSUE_ANCHOR`, else
  the brief's own `Traceability anchor:` line, else the epic, spec and
  discussion it files under; `do_spl_issue_create` sends `ISSUE_ANCHOR`
  as `--anchor`; the spec import, the alert issue tick, the
  vendor terms check, the lane-end overrule follow-up and the epic close
  probe write their own epic, spec and discussion.

### 12.6 Type & Priority (SPL-8207)

`Type & Priority: <Feature|Bug|Chore>, prio <1..5>`, the fifth line of
`IssueAttrLines`, matched as 12.1 (owner HUM-10, msgs 83fedc09 and
835e06b1).

- **Default** (msg ba32ca1c): `to be defined`, as every line (12.4), not
  `Feature, prio <N>`: the hub does not guess a type nobody chose, and the
  priority is never null anyway, it has its own field (`priority`, 1..5,
  default 5), which this line repeats and does not set.
- **Check:** the refusal names it, with the three types, when `attr_type` is
  unset. A line counts when its first word is one of the three in that
  spelling (14.1); its priority is not judged.
- **WUI:** the new-issue template's fifth line, `Type & Priority: `.
- **Agents:** `do_spl_lane_issue` writes it from `LANE_ISSUE_TYPE_PRIO`, else
  the brief's own `Type & Priority:` line, else from the brief: `Class: bug`
  or `alert` is Bug, `refactor`, `ci` or an answer is Chore, the rest is
  Feature; a queued row's priority is the brief's `Priority:`, which the
  enqueue sends to the hub. `do_spl_issue_create` sends the first
  word of `ISSUE_TYPE_PRIO` as `--type` and refuses any but the three types; the spec import takes the type from the row's
  labels; the alert issue tick writes `Bug, prio 1`; the vendor terms check,
  the lane-end overrule follow-up and the epic close probe write Chore. A
  filer that names no priority writes the hub's class default and says that
  a priority set on the discussion wins (SPL-4725).

## 13. Issue arbitrage: splitting discussions with more than 9 open issues

Owner HUM-10, t1 `d51bae23-c049-408c-b22f-eb2b656670f3` (msgs `085c88fa`,
`23ced551`, `8edfc5e4`, `b4d71a19`, 2026-12-23 ~09:37Z), verbatim:

> "we MUST implement one really important rule , for the isssues arbitrage ... whenever - there are more than 9 issues per issue , pop-ing up , you MUST RE-ORGANISE THE ISSUES in the following way : - either split the discussion's scope into 2 or more discussions , as much as posible logically grouped - introduce hierarchy in the split - if something is depending on something else , that add the discussion into 'level 1' discussion - and than maek the one which has to execute firtst as 'level-2' , you can make-up to 'level-03' sdiscussoins"

Reading: "more than 9 issues per issue" is read as **more than 9 open issues
bound to one discussion** (flagged as owner question Q9 below).

### 13.1 Today, measured

| fact | evidence |
|---|---|
| Issue-to-discussion binding: many-to-many table `issue_discussions(tenant_id, number, task_id, linked_by, linked_at)` with `issue_discussions_keep_one` enforcing at least one link per issue | `rdb/0194_issue_discussions.sql:11-16,35-43`; `origin_tenant` in `rdb/0271_issue_discussions_origin_tenant.sql:14` |
| `issues.task_id` is the issue's own comment thread in reserved channel `store.ChannelIssues`, not its source discussion; `issues.level` (0..5) is t-shirt size and `issues.parent_number` is issue-to-issue (epic/feature) | `api/internal/hub/issues.go:27-31`; `rdb/0047_issues.sql:55` |
| Single-issue link/unlink exists (`LinkIssueDiscussion`, `UnlinkIssueDiscussion`, refusing unlink of last link); `do_spl_issue_link` wraps it | `api/internal/store/issue_discussions.go:351-475`; `orc/run/spl-issue-link.func.sh:21-38` |
| Bulk move of ALL open issues from one topic to another exists (`MoveOpenIssueDiscussions`, for topic re-incarnation); no selective split of subsets into multiple discussions exists | `api/internal/store/issue_discussion_move.go:22-24,82-89` |
| Discussion issue creation (`LANE_ISSUE_OP=discussion`) creates an `eval` issue with `## Source` + `## Restart` card and links the discussion | `orc/run/spl-lane-issue.func.sh:46-56` |
| Topic tags (`topic_tags` / `topic_tag_links`, max 10 lowercase slugs per topic, spec 196) exist and can hold `level-1`/`level-2`/`level-3`; no `parent_task_id` or `level` column exists on `topic_heads` (`messages.parent_task_id` is message-level loop/reply threading) | `rdb/0328_topic_tags.sql:36-54`; `rdb/0301_topic_loops.sql:205,209` |

### 13.2 The rule

- **Trigger:** Any open discussion (topic) with **more than 9 open issues**
  (`eval`, `todo`, `wip`, `blocked`, `onhold`, `qas`; excluding `done` and
  `diss`, and excluding the tenant's default backlog topic
  `issue_discussion_default`) bound to it in `issue_discussions`.
- **Who runs the split:** The current dispatch lease holder (`c-002`/`c-003`)
  or the discussion's owning seat (including the 4-hourly steering loop tick
  under the holder's authority).
- **Logical grouping and hierarchy (up to 3 levels):**
  - Split the discussion's scope into 2 or more logically grouped discussions,
    each holding `<= 9` open issues.
  - Name and order the levels by execution dependency:
    - **`level-1`** (dependent umbrella): a discussion whose work depends on
      other split discussions finishing first.
    - **`level-2`** (runs first): independent or prerequisite discussions that
      must execute first so `level-1` can proceed.
    - **`level-3`** (deepest prerequisite, **at most `level-3`**): when a
      `level-2` discussion itself depends on a smaller prerequisite group,
      split that prerequisite into `level-3`. Never create `level-4` or deeper.
  - Execution order: `level-3` -> `level-2` -> `level-1`.
- **How levels are linked:**
  - Each split discussion carries its level tag (`level-1`, `level-2`,
    `level-3` via `topic_tags` once wired, and `[level-N]` in its opening
    post) plus explicit `Parent: /t/<parent-uuid>` and
    `Prerequisites: /t/<child-uuid>` links in its opening post.
  - The original discussion receives a summary post linking every new
    discussion, which issues moved where, and the execution order.
- **How issues move:**
  - Until row B2 lands, move each grouped issue with `do_spl_issue_link`:
    first `MODE=link ISSUE_REF=<SPL-n> ISSUE_DISCUSSION=<new-uuid> DRY_RUN=0`,
    then `MODE=unlink ISSUE_REF=<SPL-n> ISSUE_DISCUSSION=<old-uuid> DRY_RUN=0`
    (link first, because `issue_discussions_keep_one` refuses unlinking an
    issue's last discussion).

### 13.3 Build rows (all planned; none built yet)

| row | status | builds | tests | red control |
|---|---|---|---|---|
| **B1** | **planned** | `do_spl_issue_arbitrage_check` (orc) + read helper: scans open discussions (excluding `issue_discussion_default`) and flags any with `> 9` open issues (`eval,todo,wip,blocked,onhold,qas`), reporting count and keys; emits one note/blocker per episode to the dispatch holder | `orc/tests/spl-issue-arbitrage-check.tst.sh` (9 open -> clean; 10 open -> flagged; 9 open + 2 `done`/`diss` -> clean) | plant a discussion with 10 open issues before the check lands (seen RED/unflagged), then GREEN with the check |
| **B2** | **planned** | `do_spl_discussion_split` (orc) + selective hub endpoint `POST /v1/operator/discussions/split` (`MoveSelectedIssueDiscussions` in `api/internal/store/issue_discussion_move.go`): atomically links/unlinks issue subsets into target `level-1`/`level-2`/`level-3` discussions, tags levels, and posts the split summary | `api/internal/store/issue_discussion_split_test.go`, `orc/tests/spl-discussion-split.tst.sh` (atomic subset move, enforces `<= 9` per target and `<= level-3`, preserves `issue_discussions_keep_one`) | attempt a split leaving a target with 10 issues, `level-4`, or 0 links -> refused (RED), valid split GREEN |
| **B3** | **planned** | WUI topic header & list (`csi-spl-wui/`): displays `level-1` / `level-2` / `level-3` badge and parent/prerequisite links, with i18n keys in `en.json` and all locales | `csi-spl-wui/tests/e2e/topic-level-badge.test.mjs`, `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs` | render a `level-2` tagged topic without the badge component (RED), then GREEN in Chrome |

### 13.4 Open owner question

| Q | question | A | B |
|---|---|---|---|
| **Q9** | Does "more than 9 issues per issue" mean `> 9` open issues bound to one **discussion**? | Yes: `> 9` open issues per discussion (excluding `done`/`diss` and the default backlog) | No: something else (clarify) |

## 14. Required issue attributes in their own database fields (phase 2, SPL-9355)

Decided by the owner (HUM-10, t1 `3bd6710e`, 2026-12-24):

- Every attribute gets its own non-null text field, in the database and in
  the web app's issue form, the Definition of Done included (msg
  `6b5d6f36-2094-4bb1-9634-810dfe19dd16`; NOT NULL first in t1 `457d4cd2` msg
  `07546ba0`, the default in t1 `3bd6710e` msg `ba32ca1c`).
- "The description should still be there anyway" (msg
  `1b3a8f12-602a-4893-a25f-7de3b03b10e0`).
- The hub starts to refuse a create without the fields only once the web app,
  the command line and our own scripts all send them (Q10, 14.7).

This section is a plan: a row is built only when 14.6 says so. Every
statement about today's code was read on `origin/master` `e1ba65f8b`. Short
paths: `hub/` and `store/` are in
`csi-spl-api/src/go/spool-hub-api/internal/`, `cmd/` and `mcp/` beside them
(`mcp/` in `internal/`), `rdb/` is `csi-spl-rdb/src/sql/postgres/spool-hub/`,
`run/`, `scripts/` and `tests/` are in `csi-spl-orc/src/bash/`, `wui/` is
`csi-spl-wui/src/`.

Words used below:

- **field**: one of the 11 new columns, and the JSON field of the same name.
- **line**: the `Name: value` line of a field in `description` (for the
  Definition of Done, its item in the block).
- **unset**: the value `to be defined` (`IssueAttrDefault`).
- **served**: `cd csi-spl-orc && ENV=<dev|prd> ./run -a do_check_deploy_lag`
  reads `current` for that commit, on dev AND prd.
- **on every desk box**: `do_spl_box_update` has run there after the land
  (cron, twice a day): it brings the checkout and the `spool` binary to trunk.

### 14.1 Today, and the 11 fields

| what | today | where |
|---|---|---|
| the five attribute lines | `IssueAttrLines`, read by `IssueAttrValue`: the first line with a value wins | `hub/issue_required_attrs.go:36`, `:114`, `:189` |
| create | `issueAttrsFill` adds or fills each missing line with `to be defined` | `hub/issues.go:411-413`, `hub/issue_required_attrs.go:148` |
| read | `attrs`, name to value, built from the lines; none on an epic or a feature | `hub/issues.go:81`, `:154`, `hub/issue_required_attrs.go:172` |
| the refusal | `checkIssueAttrs` exists and is tested; no door calls it | `hub/issue_required_attrs.go:253` |
| Definition of Done | six items of the first `Definition of Done:` block, the last item of a name wins | `hub/issue_dod.go:25`, `:54` |
| the done gate | `dodGate`: `409 dod_incomplete` on a move to done, `409 dod_removed` when an edit drops the block; no block = not gated | `hub/issue_dod.go:95-123`, called at `hub/issues.go:495` |
| lists | the browser's sheet reads no `description` (`issueSheetCols`); the agent list carries it | `store/issues_postgres.go:21`, `hub/issues.go:856` |

The fields, each `text NOT NULL DEFAULT 'to be defined'` on `issues`:

| field | its line | note |
|---|---|---|
| `attr_context` | `Context / Why` | |
| `attr_scope` | `Scope & Non-Goals` | |
| `attr_acceptance` | `Acceptance Criteria` | |
| `attr_anchor` | `Traceability anchor` | |
| `attr_type` | `Type & Priority` | `Feature`, `Bug` or `Chore`, in that spelling, the first word of the line. Any other line leaves the field unset and stays in `description`. The priority keeps its own column, `issues.priority` |
| `dod_ac` | `AC verified` | |
| `dod_review` | `Review passed` | |
| `dod_go` | `GO given` | |
| `dod_checks` | `Checks green` | |
| `dod_trace` | `Traceability complete` | |
| `dod_deploy` | `Deployed` | |

An epic, a feature and a subtask have the columns too. An epic or a feature
answers no `attrs` and is never gated, as today.

### 14.2 The migrations

Three files, each in its own push. Each takes its number with
`cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`. All are forward
only, and start with `SET LOCAL lock_timeout = '5s'`: a busy table then fails
the file, not the readers behind it.

1. **The columns (P2-01), built apart, not landed.** `0434_issue_attr_columns.sql`
   on `origin/review/c-376-c003-spl9355-p2-01-columns` (`63ede8b91b`) adds the
   11 columns and nothing else. With a constant default this is a catalogue
   change, no table rewrite. It holds no backfill, because one file is one
   transaction (`applyMigration`, `store/migrate.go:156`) and an `UPDATE` in it
   would keep the `ACCESS EXCLUSIVE` lock until it ended.
2. **The history (P2-01b).** The trigger function `issue_events_record` lists
   its fields one by one, and so does the CHECK `issue_events_field_check`
   (`rdb/0347_issue_reviewer.sql:29-76`). The file adds the 11 names to both,
   with NULL old and new values, as `description` has: the history says that a
   field changed and who changed it, not the text. The trigger records no
   change of the 11 fields while
   `current_setting('app.issue_attr_backfill', true) = 'on'`.
3. **The backfill (P2-08).** Section 14.3.

- **Row-level security:** `issues` has it on, forced, with its tenant and
  operator policies (`rdb/0047_issues.sql:99-106`). Policies are per row, so
  the new columns need none.
- **Old and new hub side by side:** the old hub's INSERT names no new column,
  so the default fills it; its SELECTs name their columns
  (`store/issues_postgres.go:15`, `:21`); its UPDATE leaves the new columns
  alone (`:324`). So P2-01 and P2-01b can be applied under the old hub.
- **Copying or moving a channel** takes the columns along with no change: both
  build the column list from the database (`cpInsert`,
  `store/channel_copy_apply_postgres.go:223`; `issueCols`,
  `store/channel_move_issues_postgres.go:79`).

### 14.3 The backfill of existing issues (P2-08)

- **When:** after P2-01b, P2-03c and P2-03d are served. It need not wait for
  the writers: until they change they write lines, and from P2-03c on the hub
  copies a written line into its field itself (14.4).
- **How many issues:** not measured.
- **What it writes:** a field that is still unset takes the value of its line.
  A field with a value is never touched, and `description` is never touched.
  Archived and deleted issues are included: both can be restored.
- **How:** SQL functions that walk the lines, called from ONE `UPDATE issues`
  whose SET reads only the row's own columns. PostgreSQL then works on the
  newest version of a row that somebody edits meanwhile. A loop that reads
  first and writes later could put back a value that was just cleared.
- **No false history:** `SET LOCAL app.issue_attr_backfill = 'on'` follows the
  `lock_timeout` line. Without it the trigger adds up to 11 "changed" rows per
  issue, in the name of its last editor. The file sets neither `updated_at`
  nor `updated_by`.

| the line is | the field gets |
|---|---|
| absent, empty, or has no colon | nothing: it stays unset |
| there twice (attribute) | the first line with a value, as `IssueAttrValue` |
| there twice (Definition of Done) | the last item of that name in the first block, as `dodBlock` |
| a placeholder item (`pending`, `tbd`, a bare `n/a`) | that text, copied as it is; the gate counts it as no evidence |
| `Type & Priority` with another first word or spelling | nothing: it stays unset |

**Proof that no text is lost:** `store/issue_attr_backfill_migrate_test.go`, in
the style of `messages_has_poll_migrate_test.go`, on PostgreSQL. A table of
descriptions (double, empty, CRLF, bold, checkbox, a no-break space, two
blocks, text after a block) shows for each row that the SQL gives what
`IssueAttrValue` and `dodBlock` give, that `description`, `updated_at` and
`updated_by` are as before, that no `issue_events` row was added, and that a
second run changes nothing.

### 14.4 One source of truth

**The field is the truth.** `description` stays, with whatever lines it has;
nothing strips them. New writers send fields and add no lines. The hub keeps
the two in step while old writers exist:

**Read.** Every single-issue answer and live frame carries the 11 fields and
`attrs`. `attrs["Type & Priority"]` is `<attr_type>, prio <priority>`, or
`to be defined` when `attr_type` is unset. A list row carries neither, in the
browser or for an agent: the agent list already met the 1 MiB answer limit
(SPL-9290). **The fallback:** a field that is unset reads as its line, until
P2-08b.

**Write.** Each rule works on the row `UpdateIssue` has locked, not on an
earlier read, so two edits at once cannot mix.

1. **A field in the request wins** over its line. A blank value is stored as
   `to be defined`. `attr_type` takes `Feature`, `Bug`, `Chore` or
   `to be defined`; anything else is `400 bad_issue`. A value has at most
   20000 characters (`IssueDescriptionMax`); the request as a whole keeps
   today's 64 KiB limit (`issueMaxBody`, `hub/issues.go:37`).
2. **A field that is not in the request follows its line:**

   | request | the line | the field |
   |---|---|---|
   | create | has a value | takes it |
   | update | changed or added | takes the new value; but a placeholder never replaces a value |
   | update | unchanged | stays |
   | update | removed | stays; if it is still unset it first takes the value of the removed line (until P2-08b) |

   A placeholder may still fill a field that has no value yet. It is
   `to be defined`, or for the Definition of Done a value that
   `dodNoEvidenceValue` rejects, or for the type a line whose first word is
   not one of the three. So an old script that appends a block full of
   `pending` cannot wipe evidence.
3. **Clearing a field clears its line** (until P2-08b). When a request sets a
   field to blank or `to be defined` and the description it leaves has a value
   for that line, the same update writes `to be defined` as the value of every
   matching line. The rest of `description` is not touched. So neither the
   fallback nor the backfill brings a withdrawn value back.

Rules 1 and 2 stay for good: people and agents may go on writing lines by
hand. P2-08b removes the fallback, rule 3 and the "first takes" half of the
last row together, because each exists only for fields the backfill has not
filled yet.

**The Definition of Done gate.**

- An issue is gated when one of its six `dod_*` values is set, or its
  `description` has the block. With neither it is not gated, as today
  (12.4). The block counts for good, also after P2-08b.
- The gate judges the values the request leaves, after the rules above.
- `to be defined` is no evidence. The hub and its twin `no_evidence`
  (`scripts/issue-dod.py`) learn this first, in P2-03a: today both take it for
  evidence, so rule 3 would open the gate.
- `409 dod_removed` now means: the request sets fields so that a gated issue
  would end with all six unset and no block. To withdraw the only evidence,
  write `pending`. Dropping the block from `description` is allowed: rule 2
  has its values in the fields.

### 14.5 Who reads and who writes

Found with `git grep -nE '\.Description\b'` in `hub/` and `store/`,
`git grep -nE "description"` in `run/`, `scripts/` and `wui/`, and
`git grep -n do_spl_issue_create` in `run/`.

**Readers.** Each must see the fields before any writer stops adding lines.

| reader | what is lost if it is late | row |
|---|---|---|
| search `type:issue` `hub/search.go:851`; scheduled task scope and digest `hub/scheduled_task_events.go:285`, `:296`; calendar deadline `hub/calendar.go:195`; `/t/` links at create `hub/issue_discussions.go:201-204`; link rewrite on a channel copy `store/channel_copy_apply_postgres.go:501` | no hit, no task run, no text, no discussion link, old keys in a copy | P2-03b |
| the open issue `wui/pages/issues.vue:797`; the AI actions' subject `wui/utils/msg-ai-actions.mjs:118-133`; the history's names `wui/components/IssueHistory.vue:75` | people do not see the text | P2-06d |
| the idle filler `run/spl-spawn-fill.func.sh:252-268`, `:405`; the refactor supply `run/spl-spawn-supply-enqueue.func.sh:86-101`, `:145`; the card `run/spl-spawn-enqueue.func.sh:558-568` | the lane's brief lacks the text, and a secret word does not mark the issue as sensitive | P2-05c |
| `do_spl_issue_dod` (its missing list) and the closer `run/spl-issue-close-landed.func.sh:478-500` | an issue gated only by its fields gets no trace and stays open | P2-05d |
| the key rename `run/spl-issue-ref-scan.func.sh:88`, `run/spl-issue-ref-rewrite.func.sh:79`, `:110`; the epic backfill `scripts/issue-epic-backfill.py:147`, `:222` | old keys stay in the fields; an issue whose spec is only in the anchor goes under an area epic | P2-05e |

These read `description` too and need no change, because what they look for is
never a field's line: the blocker and needs-owner marks
(`hub/blocker_issue.go`, `hub/blocker_issue_hold.go`,
`run/spl-owner-digest-post.func.sh`), `Source:` links
(`run/spl-zombie-topics.func.sh`, `run/spl-lane-issue.func.sh:1222`), the alert
tick's `alert-lane-at`, the vendor terms fingerprints, `ci-proof:`
(`scripts/qas-ci-accept.py`) and the stale sweep's card marks. The discard
picker reads shas (`scripts/issue-discard-select.py:55`); a trace sha is also
found there by the commit that cites the key.

**Writers.**

| writer | how it writes the lines today | row |
|---|---|---|
| `spool issue create` / `update`, the MCP tool `spool_issue` | only what the caller puts in `--description` / `description` | P2-04 |
| `do_spl_issue_create` | `spl_issue_attrs_append` turns `ISSUE_CONTEXT` .. `ISSUE_TYPE_PRIO` into lines (`run/spl-issue-create.func.sh:71`) | P2-05a |
| the alert tick (`run/spl-alert-issue-tick.func.sh:389`), the spec import (`run/spl-spec-import-issues.func.sh:421`, `:438`) | through those variables: they change with P2-05a | P2-05a |
| `do_spl_lane_issue` | its own lines (`run/spl-lane-issue.func.sh:535`, `:625`, `:792`) | P2-05b |
| the lane-end follow-up (`run/spl-lane-end-post.func.sh:566-579`), the vendor terms check (`run/spl-vendor-terms-check.func.sh:111-117`), the epic close probe (`scripts/issue-epic-close-probe.py:132`) | lines written into the description text. The first two file through `do_spl_issue_create` but set no `ISSUE_CONTEXT` .. `ISSUE_TYPE_PRIO`, so P2-05a does not change them | P2-05g |
| `do_spl_issue_dod` and the closer | the block in `description` | P2-05f |
| the new-issue form, "Turn into an issue" | the template of `wui/utils/issue-attrs.ts:21` (`wui/composables/useIssueDetailForm.ts:40`, `wui/utils/msg-ai-actions.mjs:331`) | P2-06b |

The issues the hub files itself need no row: from P2-03c an unset field simply
stays `to be defined`.

### 14.6 Build rows

**The rule of the order:** no writer of 14.5 stops adding lines before every
reader of 14.5 is changed: hub and web app rows served, `csi-spl-orc` rows on
every desk box. P2-04 only makes the flags available, because P2-05d and
P2-05e need them; nothing of ours sends an attribute by flag before step 9.

The order. Everything a row waits for is in an earlier step. Rows in one step
can run side by side.

| step | rows | waits for | after this step |
|---|---|---|---|
| 1 | P2-01, P2-03a, P2-06a | nothing: start now | the columns exist; `to be defined` is no evidence |
| 2 | P2-01b, P2-02 | P2-01 | the store reads and writes the fields |
| 3 | P2-03 | P2-01b, P2-02 | the hub takes and answers the fields |
| 4 | P2-03b, P2-03c | P2-03 (P2-03c also P2-03a) | hub readers done; lines and fields in step |
| 5 | P2-03d | P2-03c | the gate reads the fields |
| 6 | P2-05c, P2-06d, P2-08 | 05c, 06d: P2-03 served (06d also P2-06a); 08: P2-01b, P2-03c, P2-03d served | filler, supply, card and web app read the fields; old issues are filled |
| 7 | P2-04 | P2-03b, P2-03d, P2-06d served; P2-05c on every desk box | the command line can send the fields |
| 8 | P2-05d, P2-05e | P2-04 on every desk box | **the last readers are done** |
| 9 | P2-05a, P2-05b, P2-05f, P2-06b | P2-05d and P2-05e on every desk box | the writers send fields and stop adding lines |
| 10 | P2-05g, P2-06c, P2-08b | 05g: P2-05a; 06c: P2-06b; 08b: P2-08 applied on dev AND prd | no writer adds lines; the fallback is gone |
| 11 | P2-07 | P2-04, P2-05a, P2-05b, P2-05f, P2-05g on every desk box; P2-06b, P2-06c served | a create without the fields is refused |

P2-08b may land as soon as P2-08 is applied; it does not wait for the writers.
The rows of steps 9 and 10 also rely on P2-03b, P2-04, P2-05c and P2-06d, which
steps 7 and 8 already wait for. P2-01 to P2-03c each need a deploy before the
next step only where the table says "served".

The rows. Each is about 200 changed lines at most, tests included (an
estimate; a row that grows past it is split before it is pushed). A row that
touches the store or a migration runs
`PRE_PUSH_TIER=full ./run -a do_check_pre_push`. "Red" is the control that
must fail before the change.

| row | depends on | files and change | test, and its red control |
|---|---|---|---|
| **P2-01** | none | Built apart (14.2): `rdb/0434_issue_attr_columns.sql`, `store/issue_attr_columns_0434_test.go`. Needs its own code review. | `TestIssueAttrColumns0434`: 11 columns, text, NOT NULL, the default. Red: one column without NOT NULL. |
| **P2-03a** | none | `hub/issue_dod.go`, `scripts/issue-dod.py`: `to be defined` is no evidence, in `dodNoEvidenceValue` and `no_evidence`. Docs: `issue-definition-of-done.md` section 1. | `TestDoDBlockParseEdges` and `tests/spl-issue-dod.tst.sh` case 10 (the same table on the script). Red: `Review passed: to be defined` passes the gate. |
| **P2-06a** | none | `csi-spl-wui/i18n/locales/*.json` (19 files): the 11 field names, and the text shown for an unset field. | `i18n-parity`, `i18n-untranslated`; `do_spl_lang_review_gct` with its report and `Lang-review:` line. Red: a key missing in one locale. |
| **P2-01b** | P2-01 | `rdb/<next>_issue_events_attr_fields.sql`, a store test: the 11 names in the CHECK and the trigger, and the backfill switch (14.2). | An update of `attr_context` adds one row with NULL values; with the switch on it adds none. Red: without the new trigger no row; without the switch a row. |
| **P2-02** | P2-01 | `store/issues.go`, `store/issues_postgres.go`, `store/issue_history.go`: the fields in `Issue`, `IssuePatch` (`Empty`, `ApplyIssuePatch`), `issueCols`, `scanIssue`, the INSERT and the UPDATE, `Memory`; `issueChanges`, the trigger's memory twin; blank is stored as `to be defined`. `issueSheetCols` stays. | A create with none of the fields reads `to be defined` 11 times, on PostgreSQL and in `Memory`; both histories agree. Red: without the blank rule it reads empty. |
| **P2-03** | P2-01b, P2-02 | `hub/issues.go`, `hub/issue_required_attrs.go`: the fields in `issueRequest`, `patch()` and `issueJSON`; rule 1; the fallback; `attrs` from the fields; no fields and no `attrs` on list rows. Docs: `hub/openapi.json`, `specs/039-spool-issues/contracts/issues-v1.md`. | One test per case, both doors: set, blank, bad type, fallback, a list row without them. Red: an old issue's `attr_context` reads unset although its line has a value. |
| **P2-03b** | P2-03 | The five hub readers of 14.5: each reads `description` and every set field. The channel copy rewrites the 11 columns too. | A word, a `/t/` link and an issue key only in `attr_context`: found by search, linked, rewritten in the copy. Red: each is missed. |
| **P2-03c** | P2-03, P2-03a | `store/issues.go`, `store/issues_postgres.go`, `hub/issues.go`, `hub/issue_required_attrs.go`: rules 2 and 3, as a function in the patch that both `UpdateIssue` run on the locked row; `createIssueOn` applies the create row and stops calling `issueAttrsFill`. Docs: `doc/help/issues.md` section 7, 12.4 here. | One case per row of rule 2: a create with lines only; a removed line whose field was unset; an added `pending` block over evidence. Rule 3: `dod_review` has evidence as a line, the patch clears it, the read shows `to be defined`. Two updates at once keep both values. Red, each: without its rule the value is lost or comes back. |
| **P2-03d** | P2-03c | `hub/issue_dod.go`: the gate of 14.4. Docs: `issue-definition-of-done.md` sections 1 and 2. | `dod_review` set, `dod_ac` unset, move to done: 409. `dod_review` cleared, then done: 409. All unset and no block: done passes. Old patch with a full block and done: passes. Dropping the block: allowed, values kept. Red: today's gate lets the first one pass. |
| **P2-05c** | P2-03 served | `run/spl-spawn-fill.func.sh`, `run/spl-spawn-supply-enqueue.func.sh`, `run/spl-spawn-enqueue.func.sh`: the filler and the supply read each issue they are about to queue with `issue get`, best first, until they have N. They take the brief text, the spec and the secret-word check from that answer: `description` plus the 11 fields. The supply's spec filter runs after that read. An issue whose get fails is not queued. The card already reads by get; it gains the fields. | `spl-spawn-fill`, `spl-spawn-supply-enqueue` and the enqueue tests. The list stub carries NO field, only the get stub does: a secret word only in `attr_context` gives `sensitive=true`; a spec only in `attr_anchor` is found; a failed get queues nothing. Red: without the get it is false. |
| **P2-06d** | P2-03 served, P2-06a | `wui/utils/issues.mjs` (`normalizeIssue`, the mock's `HISTORY_FIELDS`), `wui/pages/issues.vue`, `wui/components/IssueHistory.vue`, `wui/utils/msg-ai-actions.mjs`, one new component: the open issue SHOWS the 11 fields, read only, apart from the description; the AI subject carries the set ones; the history names them. None on an epic or a feature. | Unit tests, and an e2e at 360 px and desktop width: an issue with text only in `attr_context` and `dod_ac` shows both. Red: neither is on the page. |
| **P2-08** | P2-01b, P2-03c, P2-03d served | `rdb/<next>_issue_attr_backfill.sql`, `store/issue_attr_backfill_migrate_test.go` (14.3). | The proof of 14.3. Red: the first item instead of the last; without the switch history rows appear. |
| **P2-04** | P2-03b, P2-03d, P2-06d served; P2-05c on every desk box | `cmd/spool/issue.go`, `mcp/mcp.go`, `mcp/testdata/tools.golden`: `--context`, `--scope`, `--acceptance`, `--anchor`, `--type`, `--dod-ac`, `--dod-review`, `--dod-go`, `--dod-checks`, `--dod-trace`, `--dod-deploy`; the fields in `IssueIn`'s text. The help of the `--dod-*` flags names `do_spl_issue_dod` as the way to write them. | `issue_test.go`, `mcp_test.go`: each flag gives its field, an empty one gives `""`. Red: an unknown flag. |
| **P2-05d** | P2-04 on every desk box | `run/spl-issue-dod.func.sh`, `run/spl-issue-close-landed.func.sh`: both take the values and "is it gated" from the `dod_*` fields of the get. The closer writes `dod_trace` with the flag on a gated issue only, and still writes the line where there is a block. `do_spl_issue_dod` still writes the block. | `spl-issue-dod.tst.sh`, `spl-issue-close-landed.tst.sh`: gated only by fields, the issue gets its trace and closes; an ungated one gets no write. Red: today the first ends as `dod-wait`. |
| **P2-05e** | P2-04 on every desk box | `run/spl-issue-ref-scan.func.sh`, `run/spl-issue-ref-rewrite.func.sh`, `scripts/issue-epic-backfill.py`: the scan reads and the rewrite writes the 11 columns; the backfill gets an issue whose `description` names no spec and looks in `attr_anchor`. | Their three `.tst.sh`. Red: an old key only in `attr_scope` is not in the plan. |
| **P2-05a** | P2-05d, P2-05e on every desk box | `run/spl-issue-create.func.sh`, `run/spl-issue-update.func.sh`: the `ISSUE_*` variables go out as flags, `ISSUE_TYPE_PRIO` as its first word; `spl_issue_attrs_append` goes. The alert tick and the spec import change with it, tests only. | `desk-actions`, `alert-issue-tick`, `spec-import-issues` `.tst.sh`: the flags are sent, the description has no line. Red: today it has. |
| **P2-05b** | P2-05d, P2-05e on every desk box | `run/spl-lane-issue.func.sh`: `spl_lane_issue_attrs` gives flags, not lines, at both call sites. | `spl-lane-issue.tst.sh`: place and discussion. Red: the lines are in the description. |
| **P2-05f** | P2-05d, P2-05e on every desk box | `run/spl-issue-dod.func.sh`, `run/spl-issue-close-landed.func.sh`: write the fields only, append no block, write no trace line. Docs: `issue-definition-of-done.md` sections 1 to 3. | The same two tests: `DOD_AC` sets `dod_ac`, `description` is not sent; `DOD_CLOSE=1` closes. Red: today a block is appended. |
| **P2-06b** | P2-05d, P2-05e on every desk box; P2-06d served | `wui/composables/useIssueDetailForm.ts`, `useIssuePicker.ts`, `useIssueDraftEntry.ts`, `wui/utils/issue-attrs.ts`, `msg-ai-actions.mjs`, `msg-ai-run.ts`, `issue-draft-handoff.ts`, `wui/pages/issues.vue`: the new-issue form has one input per attribute (five) beside the description; the template goes; "Turn into an issue" puts the link in `attr_anchor`; a mention in a field notifies as one in the description does. | `issue-attrs-template` (rewritten), `msg-ai-actions` unit; e2e `issues-newrow-desc`, `msg-ai-issue-draft`: the create body carries the fields, the description has no line. Red: today it has. |
| **P2-06c** | P2-05d on every desk box, P2-05e on every desk box, P2-06b | The component of P2-06d, `wui/composables/useIssueDetailForm.ts`, `wui/pages/issues.vue`: each of the 11 fields can be edited on the open issue and is saved alone; clearing it saves `""`. | e2e: edit `dod_ac`, the PATCH carries only `dod_ac`; clear `attr_scope`, the unset text shows. Red: no input. |
| **P2-05g** | P2-05a | `run/spl-lane-end-post.func.sh`, `run/spl-vendor-terms-check.func.sh`, `scripts/issue-epic-close-probe.py`: send the five attributes through the `ISSUE_*` variables or, for the probe, as JSON fields. | Their `.tst.sh`: the five are sent, the description has no line. Red: today the lines are in the text. |
| **P2-08b** | P2-08 applied on dev AND prd | `hub/issues.go`, `hub/issue_required_attrs.go`, `hub/issue_dod.go`: remove the fallback, rule 3 and the "first takes" half of rule 2. Docs: 14.4. | An issue with a line and an unset field reads `to be defined`; an issue with a block is still gated. Red: the line's value shows. |
| **P2-07** | the last row: P2-04, P2-05a, P2-05b, P2-05f, P2-05g on every desk box; P2-06b, P2-06c served | `hub/issues.go`, `hub/issues_agent.go`, `hub/issue_required_attrs.go`: `POST /v1/issues` and `agentCreateIssue` call `checkIssueAttrs`, which judges the five `attr_*` values after rules 1 and 2. A line still counts, because rule 2 has copied it; `to be defined` does not. `issueAnchorDiscussion` also reads a link in `attr_anchor`. The exceptions of section 12 stay (epics, features, subtasks, issues the hub files). A missing Definition of Done does not refuse a create: 12.4. Docs: `doc/help/issues.md` section 7. | `TestIssueRequiredAttrs*`, both doors: a create with one attribute unset is `400 issue_attrs_required` and names it (for the type with its three spellings); fields only passes; lines only passes. Red: today it is 201. |

### 14.7 Decided owner question

| Q | question | decision |
|---|---|---|
| **Q10** | When does the hub start to refuse a create that lacks a required attribute (`400 issue_attrs_required`), instead of storing `to be defined`? | **A**, HUM-10, t1 `3bd6710e`, 2026-12-24, msg `b455f184-0896-433c-8cdf-dd17caffefc0` (answer to form msg `c7dcd3a0-834b-427c-ac6f-62df9f60d99a`): "A - Once the web app, the command line and our own scripts all send the fields (recommended: nothing breaks on the way)". Built as P2-07, the last row. |

<!-- version: 1.8.0 · updated: 2026-12-24 · last-edit: 2026-12-24T12:40:00Z -->
