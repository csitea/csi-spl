# Spec 206: Delivery throughput, the owner's seven changes (F1-F7)

Status: **v0.4 draft, a plan for the panel review and the owner's view**
(2026-12-12). No build row starts before both. v0.4 closes the two F5 holes
of the grok R7 FAIL on v0.3 (g-276, msg `9e1cbd2e`; holder send-back
`8f787d07`): W1 a pure revert is one commit on the range end with the
range parent's tree (tree equality, not the tip's diff), W2 an owner-go
keyword refuses the auto-revert even with a valid `Owner-go:` line; and
its notes N2 (the enqueue checks the GO's sha and refuses a landed sha), N3
(the commit messages go to a file for the classifier), N1 (open point 6).
v0.3 closed the three holes
of the grok R7 FAIL on v0.2 (g-276, msg `1d22a766`; holder send-back
`f7cbb115`): W1 the verify note is bound to its spool sender, W2 the train
takes only a GO'd patch and pushes only a gated tree, W3 the auto-revert uses
review-go's own owner-go check and a real inverse check; and its notes N1,
N2, N3, N5. v0.2 folded the orch's order
review of v0.1 (c-001, msg `ade96b60`): R14 split into R14a / R14b with the
writers' call sites in their file lists, F5 target 3 says what holds until
R10, the R7 vendor is ruled at placement; and c-003's send-back
(`bb90bf51`): R14a in wave 3 (R08 to wave 4), the issue key per F
(SPL-7810..7816). Docs only: this spec builds
nothing ([specs README](../README.md) section 2.4).
Epic: **SPL-2398**. Issue: **SPL-7817**. Class: `feature`. Kind:
`complex_coding`. Lane `c-270`.
Discussion: csitea `50e26cfe-fa62-4448-b2a8-393c30cd3c73` (context only; the
owner adopted all seven in form `1dc71ae7`, answer msg `bc33e10b`).
Source analysis: `delivery-throughput-fruits-20261212.md` on
`origin/wip/c-042-throughput` (`e8d7156e4f`), "the analysis" below; its
numbers are cited by section, not re-measured, unless a line says otherwise.
Builds on: [016 land slot](../016-spool-testability/land-slot-2026-12-10.md),
[133 CI gate analysis](../133-ci-gate-analysis/), [157 dispatch
automation](../157-dispatch-automation/spec.md), [pre-push gate](../../doc/md/pre-push-gate.md).

Every `file:line` below was read on `origin/master` `53f959e951`
(2026-12-12T11:13Z). Paths: `iac/` = `csi-spl-iac/src/bash/`, `orc/` =
`csi-spl-orc/src/bash/`, `api/` = `csi-spl-api/src/go/spool-hub-api/`,
`rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`.

Numbering: `ls csi-spl-doc/specs` on that tree ends at `205-qto-doc-versions`;
`203` is taken by `origin/wip/a-358-spl7630-spec`
(`203-workspace-full-delete`); no ref on origin and no local worktree holds a
`206-*` dir (`ls -d /opt/csi/csi-spl-wt/*/csi-spl-doc/specs/20[6-9]-*` -> none).

---

## 0. The owner's words (form 1dc71ae7, all seven adopted)

| F | issue | rows | the change |
|---|---|---|---|
| F1 | SPL-7810 | R01, R02, R03 | Gate a change once: quick tests before review, the full gate only when it lands, never again on a passed change. |
| F4 | SPL-7811 | R13, R14a, R14b | A lane that only waits gives its place back; the box limit counts only lanes that build (after F1). |
| F2 | SPL-7812 | R05, R06 | A clean review pass is the go, without a dispatcher. |
| F3 | SPL-7813 | R09, R10, R11, R12 | Land in trains: ready changes go in together, one gate, split only on a red. |
| F6 | SPL-7814 | R04 (and R03's seed line) | Every lane runs the reviewer's checks on itself before the review (incl. the full module suite of every module it touches: the SPL-7775 / SPL-7654 hygiene misses of 12-12). |
| F5 | SPL-7815 | R07, R08 | Master is never red for more than an hour: the cause fixes or reverts first. |
| F7 | SPL-7816 | R15, R16 | Each instruction to an agent becomes one line in its issue, and each lane ends with one post the owner can keep or overrule. |
| F10 | SPL-8315 | section 2.10 | Share the box, not the slots: each gate part runs in its own cgroup with a % of the CPU, RAM and IO, behind a cnf switch; pilot on one box for a day, the other box the control (owner HUM-10, poll 5594693f answer A). Pilot result: better on pilot box vs baseline (slot-wait 0.342 -> 0.040 h/h 24h, 0.019 h/h full); control box pending (down 2026-12-22). |
| F11 | SPL-8330 | R18, R19 | Keep pre-push hooks sub-second (fast formatting and secret scanning only; heavier static analysis to parallel CI jobs) and use remote build/test caching across CI runners and agent sandboxes (owner HUM-10, t1 e0b0eb5c, msg 13c20a0f; poll cdf9f3a8 answer 0904e8be). |
| F14 | SPL-8403 | section 2.14 | Unstuck the queue: one named operation demotes the priority-1 rows that cannot start, shifts every open priority n+1, pins the one fleet blocker to 1 and tells every live and paused lane (owner HUM-10, 2026-12-18 ~10:0xZ). |
| F12 | SPL-8329 | section 2.12 | Standing reviewer seats (one per box) keep their lanes' re-reviews, and a change on the high-risk paths gets two parallel reviewers; two cnf switches (owner HUM-10, poll 66cf1766 answer A). |
| F13 | SPL-8310, SPL-8402 | section 2.13 | PRIO-01 first, and alone: while a priority 1 row of the fleet is not started, no row below priority 1 is placed or claimed by hand; its `After:` prerequisites stay in line (owner HUM-10, 2026-12-17 ~11:5xZ); a priority 1 row that cannot start (held on an unlanded `After:`, by its work window, paused) holds no row (2026-12-18). |
| F15 | SPL-8404 | section 2.15, R20, R21, R22 | Smaller, faster lanes: a diff-size cap per lane (~200 lines, split above it), docs and tests land on the deterministic gates alone with no R7, and stacked lanes (a dependent lane starts on its parent's unlanded branch) (owner HUM-10, topic 83a983d9, poll b329b9dc answer A,B,C, msg 9743150a). |
| F16 | SPL-8404 | section 2.16, R23, R24, R25 | Verify by progressive delivery: API contract tests between the WUI and the hub with the browser e2e cut to a smoke set in the critical path, a WUI canary (a Firebase Hosting preview channel, then promote), and a rollback trigger on latency and error SLOs after the canary window (owner HUM-10, topic d3ad74f8, poll 505a1752 answer A,B,C, msg d8d8194c). |
| F18 | SPL-9514 | section 2.18 | An approved change is never forgotten: every GO, by hand too, queues a lander, a GO goes only to a live seat, and a check on the review-go tick finds an approved change that nobody lands (owner HUM-10, topic 587aedf5, msgs 9fd0d036, 33899413). |

The issue keys per F are the dispatch holder's (c-003, prio 1, epic SPL-2398,
t1 discussion `68a77df1`); a row's commit cites its F's key. R00 (the
measures of every F) cites SPL-7817, this plan's issue.

## 1. The safety rules every F keeps

These hold before and after every row; a row whose test cannot show it keeps
them is not done.

| id | rule | where it lives today |
|---|---|---|
| S1 | No unreviewed code on master: every commit that lands has a verified cross-vendor R7 PASS on its patch-id, or is a docs-only land with its post-land R7 due in 1 h | `orc/run/spl-review-go.func.sh` (Rule 1, rc 1..12), `orc/run/spl-accepted-close.func.sh:290` (Rule 2: "unreviewed extra commit landed on master", rc 3; the patch-id match is `_spl_accepted_close_patches`, `:267-303`) |
| S2 | Owner-go scopes: a change to terraform, access rights or keys (section 2.19), and running an apply, a provision or any other prd or GCP change, never move without the owner's message id | `_spl_review_go_owner_go` in `spl-review-go.func.sh` (rc 4, the GO of a commit); the gate's `owner-orders` part (`iac/run/check-pre-push.func.sh:14-19`) |
| S3 | The data rule: secrets and personal data go only to claude / grok / mistral lanes, never into an issue line, a post or a log | global CLAUDE.md "Spawn an agent", `do_spl_lane_mix` |
| S4 | Dev before prd: dev equals or leads prd | [fleet-rules-index.md](../../doc/md/fleet-rules-index.md) section 2 |
| S5 | No force-push, no delete of master, no `SPL_PREPUSH_OVERRIDE` by an agent | ruleset `master-no-force`; `orc/features/spawn-agents/hooks/pre-push` |
| S6 | Every gate has a red control; a control that turns master red runs on a throwaway branch | developer guide 2.12.1 |
| S7 | Lane collision control sees every open lane's files | `orc/run/spl-lane-map.func.sh:98`, `:207` (reads `state live`) |
| S8 | Rdb migrations are forward-only: never reverted, a fix goes forward | developer guide 2.8.3 |

## 2. Per F: today, target, the rule it keeps, the measure, the undo

### 2.1 F1: gate a change once

**Today.**

- The gate `do_check_pre_push` (`iac/run/check-pre-push.func.sh:1706`) runs
  the parts a push touches; a part's green verdict is cached by the git trees
  of the paths it reads (`_pp_key`, `:322-354`), and a whole-tree pass is
  recorded with the merge-base in its key (`_pp_tree_key`, `:389-406`,
  `base=$mb` at `:405`). Every rebase onto a moved master is therefore a new
  tree-pass key; a part whose own paths moved (orc is the hot one) runs again.
- It runs: by hand in the lane (the seed's DEPLOY_GATE (a): "before EVERY
  push and AGAIN after the mandatory rebase",
  `orc/features/spawn-agents/scripts/spawn-core.inc.sh:529`; INTEGRATION (3)
  at `:522` adds "re-run the module tests" after the rebase); in the push worker before every try, on
  every branch but `wip/*` (`orc/run/spl-push-master.func.sh:448`), so a
  `review/*` push runs the same heavy parts as a land; and in the hook
  (`hooks/pre-push:176-181`), which skips only an exact tree pass.
- The full tier (`PRE_PUSH_TIER=full`: hub-pg, go test -race, slow iac tests)
  is chosen by hand, by the seed rule for store / migration / auth changes
  (`spawn-core.inc.sh:529` (b)).
- The PART log line (`_pp_verdict`, `:425-433`) names tree, HEAD and tier but
  not the ref pushed nor the lane: runs per lane per stage cannot be counted.
- Measured, this box, 2026-12-05T00Z..2026-12-12T12Z, tree `53f959e951`,
  read as the box user: PART lines by verdict: 12,406 PASS, 4,923 PASS-cached,
  215 FAIL, 22,737 SKIP-untouched; 203 whole-tree lines of which 78
  PASS-tree. The analysis section 2: median 6 gate runs per lane tree (p90
  20), 528 h of slot wait in the week on one box.

**Target.**

1. Before the review, a lane runs its touched modules' suites (F6 defines
   the set), once per change; a `review/*` push runs only the seconds-cheap
   correctness parts (hygiene, stale-tree, owner-orders, commit-links,
   lint on touched files), never the heavy slotted parts.
2. The full gate runs once, at the land, inside the push worker (or the
   train, F3), on the exact tree that is pushed. The tier is chosen by the
   change, not by hand: `PRE_PUSH_TIER=auto` picks `full` when the change
   touches `csi-spl-rdb/`, the hub store or auth packages, else `fast`.
   Amended by SPL-9248 (owner HUM-10, 2026-12-23, msg 9f6eec1e): `auto` is
   always `fast`, and such a change adds only the Postgres tests (gate part
   `api-pg`), chosen from the diff; the full set stays in CI.
3. "Never again on a passed change": the lane never re-runs the gate by hand
   after a rebase; the push worker's retry after a moved master re-uses every
   part whose paths the new master commits did not touch (the part cache
   does this today) and re-runs only the parts they did touch.
4. The PART line carries `ref=<review|master|other>` and `lane=<id>`.

**Keeps.** S1 (the land gate and wf 10 still run every part on the pushed
tree), S5, S6. The CLAUDE.md cheap-gate table row "anything the browser
renders: test:e2e" stays a lane duty before the review (the analysis section
7: 76 % of CI reds are WUI e2e).

**Measure.** Before / after from the gate log (`pre-push.log`, every box)
through the report of row R00: gate runs per lane (median 6 -> 3, p90 20 ->
8), slot wait per box a week (528 h -> 150 h), red episodes per week on
master (20, must not rise).

**Undo.** `PRE_PUSH_REVIEW_PARTS=all` (the review push runs every touched
part again) and `PRE_PUSH_TIER` set by hand override `auto`; the seed text
is one revert of row R03.

### 2.2 F6: review-ready before the review

**Today.** Nothing makes a lane run the reviewer's checks first. The
reviewer's checks are: the review line check (`orc/run/spl-review-line-check.func.sh`),
the C4 test column (every test the author brief names is in `ran:`,
`spl-review-go.func.sh` header `[12]`), and the module suites. The SPL-7775 /
SPL-7654 misses of 12-12 were hygiene and module-suite reds a reviewer found
that the lane could have run (the owner's form; I did not re-read those two
issues). The analysis section 2: 32 of 196 keys needed 2+ review seats
(16 %), 47 extra seats in the week.

**Target.** One action, `do_spl_review_ready` (orc), that a lane runs on its
`review/*` head before it asks for the review. For the change
`origin/master..HEAD` it runs:

1. `do_check_dist_hygiene` and the lint parts on the touched files;
2. the FULL suite of every touched module (`csi-spl-api`, `-iac`, `-orc`
   `run-all-tests.sh`; `csi-spl-wui` typecheck + unit; the mapped e2e when
   the browser renders the change), each as a gate part so its verdict lands
   in the part cache under the same key the land gate reads (F1 3). Since
   SPL-8239 (owner, t1 feb11733) review-ready runs the fast tier only, the
   changed area of each touched module; the full tier runs in CI after the
   land (SPL-7958), and the Postgres tests here on a store, auth or rdb
   change (`api-pg`, SPL-9248);
3. every test the lane's brief names (the C4 list, by the same parser
   review-go uses, read-only reuse of `_spl_review_go_c4_missing`). The brief
   is `REVIEW_READY_BRIEF`, else `<spool root>/<id>/lifetime/brief.md`, the
   root `/var/spool-hub` when `SPOOL_ROOT` is not set, as in the seed's
   command (SPL-9486); a lane whose brief is not readable gets one `WARN` line
   on the terminal, never a FAIL;
4. prints one `self-check: <sha> PASS|FAIL ran: ... | log: ...` line the lane
   puts in its ready-for-review result, so the reviewer sees what already ran.

It checks a csi-spl tree only. Another repo's tree (no `csi-spl-iac`, e.g. a
csi-web lane, SPL-8961) is refused, rc 2, with one line naming the repo and
the gate to run there instead (`<app>-utl`'s `./run -a do_check_pre_push_lint`);
that lane's READY carries that gate's result in place of a `self-check:` line.

**Keeps.** The reviewer still runs (S1); F6 adds no waiver. S6: the action
ships with a red control (a planted hygiene literal and a planted orc test
red, each FAIL, then PASS).

**Measure.** Keys with 2+ review seats: 16 % -> 8 % (`fleet_asks` review
seats per key, report R00).

**Undo.** The seed line that asks for it (row R03) is one revert; the action
is read-only and can stay.

### 2.3 F2: a clean review pass is the go

**Today.** The GO is already automatic: `do_spl_review_go` (spec 157 Rule 1,
cron on the lease holder's box) checks each R7 line and sends `GO <sha>`
(`spl-review-go.func.sh:974-1032`, send at `:1562`). What still lands on a
dispatcher is every hold (`_spl_review_go_hold`, `:1604-1617`). Measured on
this box's `dispatch/automation.log`, 2026-12-05T00Z..2026-12-12T12:33Z,
grouped by reason (n = refusal lines, one per review message; one box only):
36 PASS (GO sent) and

| rc | n | reason | kind |
|---|---|---|---|
| 1 | 121 | REVIEW FAIL | a real FAIL: stays with the dispatcher |
| 2 | 57 | reviewer shares the author's vendor | rulebook 2.7.2: stays a hold |
| 6 | 53 | the reviewer's log is on the other box: "run the check there (never fetched)" | **mechanical** |
| 7 | 26 | the author's brief is on the other box | **mechanical** |
| 3 | 16 | the reviewer's brief / placement not found here (9 of them: on the other box) | mostly **mechanical** |
| 4 | 17 | owner-go keyword in the author brief | S2: stays a hold (by files and a brief line since SPL-9744, section 2.19) |
| 12 | 15 | `ran:` misses a brief-named test (C4) | F6 removes most |
| 5 | 5 | the branch moved since the review | real: re-review |

So ~88 of the week's holds (rc 6, rc 7 and the 9 cross-box rc 3) are a
reviewer or an author on the other box, which a dispatcher then checks by
hand. The analysis section 2: PASS -> GO median 0.19 h, p90 4.16 h, mean
3.2 h (n=103).

**Target.**

1. Every box runs a verifier for the review lines whose reviewer or author
   lives on it: `do_spl_review_verify` (orc, new) runs
   `do_spl_review_line_check` (and reads the author brief) where the log
   and the brief are, and sends the lease holder one `review-verified:
   <msg_id> <sha> line=ok|rc<n> author-brief=<sha256 of the brief>` note
   (relayed through the hub as every cross-box message is). A reviewer that
   retired before the run is read too, from its
   `.retired/<id>.<spawned-utc>[.<n>]/outbox`, with the brief of that same
   generation (SPL-8328).
2. Review-go accepts that note in place of its own rc 6 / rc 7 / cross-box
   rc 3 check only when the note's spool sender (the message's `from`, as
   review-go already binds a reviewer to its message's `from`,
   `spl-review-go.func.sh:26`), never a box named in its text, is
   `<role seat 1 of box B>@B`, where B is the box the reviewer's (rc 6) or
   the author's (rc 7) `@<box>` names; for the same msg_id and sha. The
   verifier sends as that role seat only (`spl_role_seat 1` of its box); a
   note from any other sender, the same box included, is ignored and the
   hold stays.
3. The verifier writes `line=ok` only after `do_spl_review_line_check`
   exits 0 on that line; any other exit is `line=rc<n>` and review-go holds
   as rc 8. `author-brief=` is the sha256 of the author brief the reviewer's
   brief names (its `Author brief:` line, else the lane's lifetime brief),
   the one the reviewer read; the brief's text travels with the note and
   review-go runs the owner-go check [4] on that text after it checks the
   hash.
4. A PASS whose `read:` names an open blocking finding (`W<n>` not marked
   closed or folded) is held, a new rc 13. Today a PASS holds when its
   `read:` says `FAIL W<n>` or a JUDGMENT / VERDICT / OVERALL / REVIEW
   FAIL (`_spl_review_go_read_fail`, `:292-306`, header `:14-17`); both
   holds stay.

**Keeps.** Every hold that protects the owner stays as it is: owner-go scope
(rc 4, S2), the review line check (rc 8; now also run on the other box, never
skipped), the cross-vendor rule (rc 2), C4 (rc 12), a moved branch (rc 5),
FAIL (rc 1). "A reviewer on another box" stays verified on that box: the
verifier runs the same check there; nothing is waived because it is far.

**Measure.** `automation.log` on the lease box, per week: rc 6 + rc 7 +
cross-box rc 3 from ~88 to under 10; PASS -> GO p90 from 4.16 h to 0.5 h
(report R00).

**Undo.** `REVIEW_GO_REMOTE_VERIFY=0` makes review-go ignore the notes (the
holds come back as today); the verifier cron line is removed by
`do_install_box_crons` from its manifest row.

**Beside it, F12: review depth by file type** (SPL-8334; owner poll
f60b3046 answer A, item 7): with cnf `env.box.review_depth.docs_only:
short`, a docs-only land request of an author on the other box is verified
by that box's review-verified note, and its post-land seat is a short diff
read (under 5 min) when only regular `*.md` files on the docs allow-list
landed (`csi-spl-doc/` outside the specs, or a `README.md`; a spec, a test
fixture, a skill, a file under any dot-dir such as `.specify/` or `.claude/`,
an agent instructions file at any depth, in any case (`CLAUDE.md`,
`CLAUDE.local.md`, `AGENTS.md`, `Agents.md`, `AGENT.md`, `Claude.md`,
`AGENTS.override.md`, `GEMINI.md`, `QWEN.md`, `SKILL.md`, ...), code, a code revert or an unreadable
commit: the R7 seat); `full` is today's rule.
Measure, rule and undo: [review-depth-by-type.md](review-depth-by-type.md).

### 2.4 F3: land in trains

**Today.** One push at a time: each lane's `do_spl_push_master` worker
rebases, runs the gate, pushes (`spl-push-master.func.sh:486-565`); a push
refused by a moved master retries up to `PUSH_RETRIES` (4); after
`LAND_SLOT_AFTER` (2) refusals it claims the land slot
(`refs/land-slot/<NNNNNN>`, `orc/run/spl-land-slot.func.sh:1-30`,
`_spl_push_master_slot_moved`, `:590-603`) and every other worker waits
(`_spl_push_master_slot_wait`, `:579-588`). On top of that the dispatcher
hands out a land turn by message (GO -> READY -> "SLOT is yours" -> LANDED, the
dispatcher's hand practice; its known trap, a READY row that conflicts with
the SLOT holder, is the runbook row at
`csi-spl-doc/doc/md/runbook-orchestrator.md:444`). The
analysis section 2: GO -> landed median 5.07 h, p90 23.3 h (n=144); GO ->
READY (the re-gate) median 4.2 h; at 22:00Z on 12-11, 13 of 14 lanes on one
box idle behind one 27-min push.

**Target.** A land queue and one train worker per fleet:

1. A GO'd lane's `do_spl_push_master` (branch master) enqueues its head
   instead of pushing: `refs/land-queue/<NNNNNN>` on origin, an empty-tree
   commit naming lane, sha, GO msg id (the same create-once, never-moved ref
   scheme as the land slot, so the remote is the lock and either box reads
   it). The pre-push hook also refuses a delete of an entry or of its
   `-done` release (SPL-8288): deleting one would drop a lane's place in
   line, and the top entry's number would be taken again. The lane then
   waits (F4).
2. **Only a GO enqueues.** The entry is refused, at the enqueue and again by
   the train, unless (a) the GO msg id it names is a `GO <sha>` message to
   that lane from the lease holder, in the holder's spool (the same agent
   is the same id AND the same box: a GO to `<id>@<other box>` counts only
   for the lane `LAND_QUEUE_LANE=<id>@<other box>`, so the holder can
   enqueue the GO of an author on another box that exited, never for `<id>`
   of this box, SPL-8524), and (b)
   `automation.log` has the `PASS` row review-go writes only after that GO
   was sent (`_spl_review_go_send`, `spl-review-go.func.sh:1580`) for that
   author and sha. A verified PASS without a GO (a WAIT row, rc 10; an
   owner-go hold, rc 4, `:999`, which writes no `PASS` row) never enqueues.
   The post-land `PASS` row (`:1395`) has the same six fields as the GO
   one (`:1580`), and its sha already had a docs-only GO, so "a PASS row
   plus a GO" cannot tell them apart. The check is therefore exact: (c) the
   GO message's sha equals the entry's sha and the `PASS` row's sha, and
   (d) that sha is not yet on origin/master (`git merge-base --is-ancestor
   <sha> origin/master` fails). A post-land PASS is always for a landed
   sha, so (d) refuses it, and re-enqueuing an already-landed docs-only sha
   with it is refused.
   The enqueue ref is not ungated: the pre-push hook lets a
   `refs/land-queue/*` push through only when (a) to (d) hold for the
   entry it creates, and refuses it otherwise (today `:281` lets land-slot
   and rdb-claim refs through unchecked; land-queue refs are not added
   there).
3. The train worker (`do_spl_land_train`, on the lease holder's box, the
   only one that runs it; the land slot is its lock) takes every queued
   entry in order, rebases each onto the stack in a scratch worktree
   (committer = the repo identity), and checks S1 for that exact patch: the
   patch-ids of each lane's rebased commits equal those of the GO'd range
   (`<its base>..<GO sha>`), with Rule 2's matcher
   (`_spl_accepted_close_patches`, `spl-accepted-close.func.sh:267-303`,
   reused). A commit that is not in it, or a conflict, sends that lane back
   ("rebase, delta GO") and drops it from this train.
4. One gate on the top (tier `auto`, F1), one push of the top sha.
   Per lane it appends that lane's own range to its `pushes.log`, so Rule 2
   (ACCEPTED) attributes each lane's commits as today.
5. A red gate splits the train: bisect by halves (at most log2 N extra
   gates); the first red half's culprit lane goes back with the FAIL line.
   **Only a gated tree is pushed**: the rest is rebuilt without the culprit,
   and that rebuilt stack is gated again before its push; a sha the train
   pushes is always one a gate passed on that exact tree (the push sends the
   gated sha, never HEAD, as `do_spl_push_master` does today). A `fix` /
   `revert` for a red master (F5) rides at the front of the next train.
6. A train has at most `LAND_TRAIN_MAX` lanes (cnf, default 4) and leaves
   when it has 2+ entries or the oldest has waited `LAND_TRAIN_WAIT_S`
   (default 300 s).

**Keeps.** S1 (only a GO'd patch enqueues, the patch-id check on the
stack, only a gated tree is pushed, and Rule 2 after the land), S2 (an
owner-go lane gets no GO, so its enqueue is refused, item 2), S5 (the train pushes a
fast-forward; a moved master means rebuild the train, never force), S8 (a
stack with a migration takes the `refs/rdb-claims` number as today; two
migrations in one train are refused, the second waits).

**Measure.** GO -> landed median 5.07 h -> 1 h, p90 23.3 h -> 4 h (GO message +
git, report R00); lost full gates to a moved master (spec 016: 16 in 2 days)
-> 0.

**Undo.** `LAND_TRAIN=0`: `do_spl_push_master` pushes itself as today (the
land slot stays); queued refs are drained by the worker or released by hand
(`LAND_QUEUE_CMD=release`).

### 2.5 F4: the box limit counts lanes that build

**Today.** `do_spl_box_pick` holds a new lane when a box's live task lanes
reach `floor(env.box.lanes_per_core * cpus)` (`orc/run/spl-box-pick.func.sh:193-220`,
cnf `lanes_per_core: 1.0`, `csi-spl-cnf/csi-spl/all.env.yaml:1869`). The
count is every hub lane row in `state == "live"` (`:211`) that is not a role
or seat row, whether it builds or waits for a review, a GO or its land turn.
The hub lane states are `live`, `paused` (a paused topic) and `done`
(`rdb/0354_fleet_lanes_paused.sql`). The analysis section 2: ask -> placed
mean 8.4 h (n=292); both boxes at or over 16 lanes in 81 % / 93 % of hours.

**Target.** A lane row gets a `phase`: `build` (default) or `wait-review`,
`wait-go`, `wait-land`, `landed`. The state stays `live`, so collision control (S7:
the lane map reads `--state live`, `spl-lane-map.func.sh:98`, `:207`) still
sees the lane's files. Who writes it:

- `wait-review`: `do_spl_review_ready` (F6) when it passes and the lane
  sends its ready result;
- `wait-go`: review-go's PASS record for that author (the GO turns it back to
  `build` only when the lane must still act, else straight to `wait-land`);
- `wait-land`: the land queue enqueue (F3); `build` again on a send-back
  (review FAIL, train red, conflict);
- `landed` (rdb 0400, SPL-8319): `do_spl_push_master`'s worker at its
  `PUSHED <sha>` on master (the sha is on `origin/master` after a fresh
  fetch), for the lane named by `AGENT_ID`, only when the pushed range
  closes the lane's issue (`<spool root>/<id>/lifetime/issue`; a
  fix|feat|perf|refactor subject with the key in its scope, or `Closes:
  <key>`, parsed by `issue-close-landed.py --keys`); never for a `review/*`
  push or a hand push. A push that closes nothing (the first piece of a
  multi-commit lane) writes nothing: the lane still builds and counts. The
  lane then only waits for its ACCEPTED (green wf 10, rule unchanged) and
  its `/exit-clean`, which writes `done`. A lane that pushes again after a
  landed write (a send-back, a CI red fix; any branch) writes `build` at its
  worker's start and counts until its next closing land; between the land
  and that push it stays uncounted (R7 W1, c-182). The worker releases its
  lock before the write, so the lane's next push is never refused by it.
  Measured before it, 2026-12-10T12:41Z..12-17T12:41Z (n=40 lanes whose issue
  key no other row carries; prd `fleet_lanes` + `origin/master` `ffa2d4de34`):
  315.8 lane-h live after the last citing commit (per box 141.0, 131.2 and
  43.6), ~1.9 slots held across the fleet.

The pick counts `phase == build` only, in both caps. Both are judged by `now`,
the BOX-0 row's running ids (`max_lanes` since SPL-8040, the per-core cap since
SPL-8101), which since SPL-8319 subtracts each id whose open row on that box
has another phase (the busiest box hits its `max_lanes` first); `counts`, the
rows under 2 h, is used only for a box with no fresh BOX-0 row. The CPU band and
its overflow mark (`spl-box-pick.func.sh` header) stay the real ceiling, for
review seats too since SPL-9529.

**Keeps.** S7 (state stays live). The 40-window ceiling of the global
CLAUDE.md is a window count, not this cap: it is unchanged, and a waiting
lane still holds its window.

**Measure.** ask -> placed, feature: median 1.77 h -> 1 h, p90 39.9 h -> 8 h,
with the slot wait flat (F1's measure) (report R00).

**Undo.** `BOX_PICK_COUNT_PHASE=all` (cnf `env.box.lane_cap_counts`) counts
every live lane again, in both caps; the column stays, unread.
`LANE_PHASE_OFF=1` in a lane's env stops its push worker writing `landed`.

**Order.** After F1 (the brief): more building lanes means more gate load;
F4's box-side rows start only when F1's slot-wait measure is down. F4 is the
owner's second item, so it is split: R14a (`wait-review`, `wait-go` and the
pick's count) needs only R04, R06 and R13 and goes in wave 3 (R08, the other
row on `spl-review-go.func.sh`, moves to wave 4 behind it); R14b
(`wait-land` and the send-backs of the train) needs the land queue and the
train (R09, R10, R11) and lands last.

#### 2.5.1 F4 box side: free capacity, not a fixed lane count (SPL-8333)

Owner HUM-10, poll f60b3046 answer A (msg 160688ee): "lane count by real box
load"; msg 0ef15078: no hand moves, the pick sends lanes where CPU is free.

**Measured** (12-10..12-17, n = 719 placements, sar + hub `box_stats`): the
busiest box took 121 of 231 at CPU idle < 10 %, in the last 24 h 34 of 34
(idle p50 0.8 %), while another idled at 69 %; 151 of 432 placements between
the two older boxes went to the one with less CPU idle. Memory was not the limit on any box (p10 >= 12.9 GB).

**Rule** (cnf `env.box.pick.room`, `orc/lib/bash/funcs/spl-box-room.func.sh`).
With `enabled: true` a box takes one more lane only while its latest
sample's CPU idle (`100 - cpu_pct`) >= `min_idle_pct` (15) and its
MemAvailable >= `min_avail_gb` (8); PSI cpu/mem some avg60 is judged against
`psi_cpu_some_max` / `psi_mem_some_max` only when the sample carries it (no
`box_stats` sample does yet: adding it is an api + rdb follow-up). A box
under a floor reads `NO ROOM (...): not picked`; of the boxes with room the
one with the most CPU idle is picked. For a box whose sample has `cpu_pct`,
`lanes_per_core` stops being the limit and `room.max_lanes` (per box, else
fleet), else `pick.per_box.<box>.max_lanes`, is its hard safety cap (sat:
16, its old 10 stays in `pick.per_box`). Cordons, disk, CI-busy, vendor and
weekly checks are unchanged; review seats keep their bypass: the pick lets
them under the floors, and the placer lets a logged review seat past the
room hold as past the overflow and lane-cap holds
(`spl_spawn_place_seat_past`; the #alerts class is "no free capacity", R7 r3
W1, test 19). **Except on a box that sets its own `min_idle_pct`** (in
`room.per_box`, or its per-box limits, e.g. the private overlay's
`box_pick`): there every room floor holds a review seat too, because that
box's heat limit is absolute (c-003 2594db14, deb's 80 % limit). The seat
goes to a box with room or a fleet floor, else waits; it never starts on
that box under its floor, pinned or not (test 20). `per_box.<box>` overrides any floor; `BOX_PICK_ROOM=1|0`
overrides `enabled` and crosses the desk-user hop in `spawn-window.sh`.

**No CPU reading keeps the old caps** (R7 W1). A sample with no `cpu_pct`
(the bash collector's fallback, `spl_lane_box_sample`) has no idle: that box
keeps the per-core cap and its `pick.per_box` `max_lanes`, and the band order
(test 16).

**A box's own floor** (blocker c-001 0b50750e: a box held at 80 % CPU for
heat). `min_idle_pct` is also a per-box limit (`spl-box-limits.func.sh`): in
`pick.per_box.<box>` or, for a box the public repo may not name, as an item of
the private overlay's `box_pick` section (`<box> min_idle_pct=20`, merged with
`do_spl_private_overlay_merge` on the overlay's master box). It wins over the
room floors; a value outside 0..100 holds that box (test 17).

**A pin to a box with no room is held** (R7 W2). The placer's pinned-row check
(`spl_spawn_place_pin_full`) holds a row pinned to a box whose line says
`NO ROOM (...)`, as it does one at its lane cap (test 18).

**Idle is 100 - cpu_pct** (SPL-8700; until then also capped by load5, blocker
174f5e35). `cpu_pct` is the busy share since the box's previous box-stats
sample (spec 071 section 8.3.3), over the cores the sampler may run on, the
same cores `cpus` counts: on a box with 32 cores whose agents are capped to
25 the 7 others are not counted, which was the reason for the load5 term.
load5 counts runnable and D-state tasks, not CPU time: load5 15.93 on 16
cpus, read idle 0 % on a box whose live idle was 46-56 %. A box with that
free CPU is not skipped for its load overflow mark either (SPL-9353, [spec
157](../157-dispatch-automation/spec.md) section 4.7, which also says how HW THROTTLE holds a pinned row; test 14: cpus 25,
cpu_pct 40, load5 25 has its 60 % idle; tests 15 and 21: the mark).

**Undo.** `enabled: false` (or no key): the pick before SPL-8333, byte for
byte (`orc/src/bash/tests/spl-box-pick-room.tst.sh` test 1, 48 cases per form).

**On top: the hardware governor** (SPL-9075, [spec 122](../122-capacity-scale-out/spec.md)
section 15.6). The reads above are one host sample each (load5, the host
`cpu_pct` delta, host MemAvailable); none reads the cgroup limits or PSI.
Since slice 2 the pick also holds a box whose `hwload` governor says
`THROTTLE` (review seats too) or `HOLD` (new lanes), cnf `env.box.hwload`;
the room rule is unchanged and still decides among the admitted boxes.

### 2.6 F5: master red for at most one hour

**Today.** `do_report_ci_red_note` (`iac/run/report-ci-red-note.func.sh`,
cron every 10 min, `orc/scripts/ci-red-note-cron.sh`) sends ONE blocker per
red job per streak to the lease holder, and one note to each lane whose
commit is in the suspect range (header `:1-30`), since SPL-8331 with an
excerpt of the failing log and the diff of its suspect commits; an exited
lane's red goes to the holder as a re-open line instead
([spec 131](../131-ci-red-trunk/spec.md) C2). Nothing escalates after
that. The analysis section 7: 20 red episodes, 45.2 h of 167 h; two of
11.0 h and 12.7 h, each one defect repeating over 6..17 runs.

**Target.**

1. At red age 45 min with no fix on master, the watcher prepares
   `revert/<first-red-sha12>` on origin: `git revert` of the suspect lane's
   commits when the suspect range names exactly one lane, and tells the
   holder and that lane: "fix within 15 min or this revert lands".
2. A revert is a GO without a new R7 when review-go verifies it is a pure
   inverse (a `revert:` line, the docs-only path's shape, the POSTLAND row
   and its post-land R7 within 1 h, `spl-review-go.func.sh` header and
   `:1145`). Pure means both of these, checked on the revert branch's
   whole range, not on its tip alone:
   (a) the branch is exactly ONE commit and its parent is the range end
   (`git rev-list --count <range end>..<revert>` is 1 and
   `git rev-parse <revert>^` is the range end), and
   (b) its tree equals the tree of the reverted range's parent
   (`git rev-parse <revert>^{tree}` equals `git rev-parse
   <range start>^^{tree}`).
   Tree equality makes the whole branch the inverse: a second commit under a
   byte-equal tip fails (a), and anything the revert adds or keeps fails
   (b). A revert that cannot be built on the range end itself (a later
   commit on master touched the same paths, so it would have to sit on a
   newer parent) is not pure and takes the normal R7 path. Landing it then
   goes through the train (F3), whose S1 check compares the rebased
   patch-ids with the GO'd range. (git patch-id has no negation, so a
   patch-id compare is not used.)
3. **Owner-go ranges are never auto-reverted.** Before it prepares the
   branch, the watcher runs review-go's own owner-go rule (section 2.19,
   `_spl_review_go_owner_go`, sourced, not copied) on the range's files, on
   the brief of every lane whose commit is in the range, and on the range's
   commit messages (written to a temp file first: the rule reads a file).
   It reads them without their `Owner-go:` lines, so a file on the path list
   or a `Needs-owner-go:` line stops it whatever an `Owner-go:` line says.
   An owner-approved owner-go range is the owner's: reverting it would
   undo, and deploy, an owner-go change with no new owner message. It also
   refuses a range that touches `csi-spl-rdb/` (S8), `csi-spl-cnf/` or a
   terraform step. Any hit: no revert branch, the holder is told
   ("owner-go range: fix forward or ask the owner"); a revert there needs
   the owner's message id like any owner-go change.
4. A `fix` or `revert` head for the red job goes to the front of the land
   queue (F3) or claims the land slot before any other lane. This is built
   only in the train worker (R10, wave 4). Until R10 is live it stays the
   orch's hand order of the land SLOT (today: the trunk-red fix first); R07
   builds no priority of its own.

**Keeps.** S1 (a revert restores reviewed code; its post-land R7 still runs),
S8 (a range with an rdb migration is never reverted: the watcher refuses
and says "fix forward"), S2 (target 3: the same owner-go rule as
review-go, plus `csi-spl-cnf/` and terraform paths; never auto-reverted, the
holder is told), S6 (the
escalation's red control runs on a temp origin, never on master).

**Measure.** Red episodes over 1 h: 2 a week -> 0; red hours a week 45.2 h ->
10 h (wf 10 runs, `do_report_ci_gate`).

**Undo.** `CI_RED_REVERT=0` stops the revert branch; the note stays.

### 2.7 F7: one issue line per instruction, one end post per lane

**Today.** The instructions to a lane are spool messages (GO, send-back,
HOLD, SLOT, ACCEPTED, a decline). A channel-less message is shown only to
its sender and recipient (`api/internal/store/view_topics_head.go:345-346`:
`m.channel IS NULL AND (m.from_id = <reader> OR m.to_id = <reader>)`). The
analysis section 4.7: 9,086 such messages from the three role seats to 654
lanes in the week, ~2,600 of them change a lane's state.
`do_spl_issue_comment` (`orc/run/spl-issue-comment.func.sh`) can post a
line on an issue; nothing calls it per instruction.

**Target.**

1. Every message that changes a lane's state, sent by a role seat or by the
   automation (review-go, accepted-close, the train), writes one issue
   comment on the lane's issue (the lane map's `issue_key`): `<from> ->
   <lane>: <GO|SEND-BACK|HOLD|ACCEPTED|DECLINE|QUEUED|LANDED> <sha12> — <why,
   first line> (msg <id8>)`. One call site: `spool-send.sh`, by the body's
   first word, fail-open (a failed comment never blocks the send), in the
   background.
2. When a lane ends (ACCEPTED, or ended with a reason), one post in its
   discussion through the dispatch holder's desk: outcome, sha, served on
   dev / prd, the issue link, and a `poll` block (how-to-post section 7)
   with "keep" and "overrule". An overrule files the follow-up issue
   (the poll answer path of spec 157 Rule 5). The answer is read from the
   desk spool of every dispatcher seat of the lease machine (SPL-8364); a
   seat dir that cannot be read is named in a WARN and the read window
   (`answers.since`) stays where it was, so the next run reads it again
   (SPL-8435). The same holds for one answer file in that window it cannot
   open, and for a desk dir or desk spool root it cannot search, each named
   in its own WARN (SPL-8448).

**Keeps.** S3: the issue line is the first line of the body only, passed
through the hygiene scan (`do_check_dist_hygiene`'s patterns) and a secret
pattern scan; a line that matches is replaced by "instruction withheld: see
msg <id8>". No owner text is written for the owner by a lane: the post goes
through the dispatch holder (seed rule).

**Measure.** Instructions with an issue line / state-changing instructions,
per week, target 95 %+ (spool archive vs issue comments, report R00); one
end post per landed lane (~170 a week per the analysis), not more.

**Undo.** `SPOOL_SEND_ISSUE_LINE=0`; the end post is one revert of its row.

### 2.8 F8: every lane rebased every 5 minutes (SPL-8237)

Owner HUM-10, t1 e30beab4: "rebasing must be done probably each 5 min";
"git fetch --all -p ; git pull --all ; git rebase -i master", so a lane sees
the other boxes' in-flight branches.

- **Today**: a lane rebases only when it pushes; on one box at 17:39Z 6 lanes with
  unlanded work were a median 26 and at most 505 commits behind.
- **Target**: the box cron row `lane-rebase`
  (`csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-rebase-tick.sh`),
  one tick every cnf `env.box.lane_rebase_every_min` minutes (5):
  1. `git fetch --all --prune` per repository;
  2. per lane with unlanded commits whose agent is gone (see **Alive**
     below): `git rebase --fork-point @{u}` (what `git pull
     --rebase` does, without its fetch) when its own upstream is ahead,
     then `git rebase origin/master`, in a throwaway worktree of the same
     repository (detached at the lane's HEAD, hooks off), under the
     committer of its HEAD; never `-i`, `-X`, `--autostash`, a merge commit
     or a push. The lane's folder is then moved to the result by `git reset
     --keep`. A lane whose agent is alive is never written: one `SKIP <lane>
     its agent is alive` line; the agent rebases itself (F9);
  3. the overlap, for each lane whose agent is alive: each `origin/review/*`
     and `origin/wip/*` branch of another lane that is live in the fleet lane map (`lane-map.sh`) and whose
     `git merge-tree --write-tree HEAD <branch>` conflicts makes one line
     `OVERLAP <branch> <lane> <files>`, sent once per branch head to the lane,
     which talks to that lane (c-001 cc only when they cannot agree).
     **Addressing (SPL-8450)**: `<lane>` is `<id>@<box>` from the lane map,
     never the bare id in the branch name (an id is reused, and the same id
     lives on two boxes: one box's c-040 branch was read as the other box's). The
     owner is the live lane holding the issue key in the branch's commit
     subjects (`fix(orc, SPL-12): ...`), whatever its id, and of several
     lanes holding it (a shared key, `Issue-Role: shared`) the one of the
     branch's id; with no key, or
     no live lane holding it, the one live lane of the branch's id whose
     map row has no known key. No owner, the id live on two boxes with no
     key, the lane's own issue, or a key the hub reads diss or done (one
     `do_spl_issue_status` read per key per tick, in the tick's own shell
     for all its lanes, only for a branch that conflicts; no status is
     kept between ticks): no line. Never a guess (SPL-8450 R7 W1, N1): a
     shared key none of whose lanes is the branch's id (or more than one),
     or a key no live lane holds while the id's one live lane holds
     another (a reused id or the lane's second issue), makes one
     `<lane> OWNER? <branch> <files>: <why>` line in the tick's log and no
     note.
- **Rule it keeps**: never under a running check or land push, never over
  anything uncommitted (staged, unstaged or untracked), a
  rebase in progress or a detached HEAD: one `SKIP` line. A conflict: the
  throwaway worktree is dropped and the lane's folder is never touched, one
  `CONFLICT <lane> ... aborted in a throwaway worktree` line and one
  `REBASE-CONFLICT` note per HEAD; the lane does not resolve it alone: it
  posts `BLOCKED BY rebase conflict with <sha / lane> IN <your topic>,
  BECAUSE <files>` and sends the same line to the orchestrator (owner msg
  4fd9909e).
- **A running check (SPL-8458)**: the pre-push gate (`do_check_pre_push`,
  also the one `do_spl_push_master` runs before its push) and the
  `do_spl_review_ready` self-check each mark the lane's tree busy while
  they run: one file `<the tree's git dir>/spl-busy/<pid>` holding
  `<pid> <start time> <what>` (`csi-spl-iac/lib/bash/funcs/tree-busy.func.sh`,
  written by `check-pre-push.func.sh` `_pp_run_parts` and
  `spl-review-ready.func.sh`). The tick (`busy_why`, and again right before
  the move in `move_lane`) skips the lane with `SKIP <lane> its <what> runs
  (pid <n>)`. A marker names a run only while that pid lives with that start
  time: a killed run's marker never blocks, its first reader removes it. A
  gate of older code is still read by its pidfile (`~/.cache/csi-spl/
  pre-push.<tree hash>.pid` of the tick user and of the owner), in the order
  the gate writes it, `<pid> <pgid> <start> <tree>` (the pgid blank when `ps`
  gave none); the push worker by its lock. Before it the tick read the
  pidfile as `<pid> <start>`, took the pgid for the start time and every
  running gate for a gone one (c-676's gate was rebased under it), and read
  nothing of the self-check (c-740's). Test:
  `spawn-agents/tests/test-lane-rebase-tick-busy.sh`.
- **Alive** (R7 r8 W2, W3): the registry pane of the lane's id, or of
  another id on the same folder, is in tmux (every lane when tmux lists no
  pane); or a process other than the tick's has the folder, or a folder
  under it, as its cwd, or the lane's id as its `SPOOL_AGENT_ID` under this
  `SPOOL_ROOT`. The pane of a lane its work window closed (spec 166 B10) runs
  a sleep and does not count, its processes do (SPL-10339). A pane lost in a
  tmux restart leaves its agent running, so the pane alone does not say gone. Processes are read as the tick's user,
  the folder's owner and the box's agent user (box.env `SPOOL_AGENT_USER`;
  each sees only its own, so a tick run as the owner still sees the agents,
  R7 r9 N1); when one user's cannot be read, one `PERM <lane> its processes
  could not be read as <user>` line and nothing written. A PERM of the read
  right before the move (that line, or `its folder's owner is unknown`) is
  not a failed replay and is not remembered: the next tick reads again. The
  tick decides that on the move's return code (5), not on the line's text
  (SPL-8475, R7 r10 N1/N2). Read once per lane, and again right
  before the move: an agent restored while the tick replayed its lane
  stops the move (`SKIP <lane> its agent is alive again`).
- **Why only lanes whose agent is gone** (SPL-8296, the dispatch holder's
  ruling on send-back r8, 2026-12-17): seven review rounds of a tick that
  rebased, aborted and reset inside a live agent's tree each found another
  change of the agent's lost in the window between the tick's checks and
  its write. A tick that never writes a live agent's tree has no such
  window; the agent rebases itself every 5 minutes (F9). Superseded by the
  next point (SPL-9520).
- **Live lanes too** (SPL-9520, 2026-12-25; owner HUM-10, t1 91e93445 msg
  63f0fb81: "REBASING MUST HAPPEN EVERY 5 MIN UNTILL THE FEATURE BRANH IS
  MERGED"). A waiting or paused agent acts only when woken and may not
  poll, so the rule above left every waiting branch behind: one box's log
  held 1884 tick summaries, each `rebased=0` (n=1 box, c-361). Now a lane
  whose agent is alive is replayed in the throwaway worktree too, and its
  own folder moved only when every check holds right before the replay and
  again after the tick takes the lane's `index.lock` the way git does (so
  the agent's own git refuses meanwhile and writes nothing): nothing
  uncommitted, staged or untracked outside the gitignore; no index.lock,
  rebase, merge, cherry-pick, revert or bisect; no gate, self-check, push
  worker, gate slot of its id or tool process in its folder; its agent
  idle for `env.box.lane_rebase_idle_s` (120 s; its claude transcript,
  else its pane's text unchanged across ticks). Any check unreadable is a
  skip. The move is git checkout's own two-tree `read-tree -m -u` on a copy
  of the index (a file changed meanwhile or an untracked one in the way
  refuses it before anything is written), then `update-ref <branch> NEW
  OLD` (refused when the branch moved: the files go back), then the index
  renamed in as git renames its own, and only when `git cherry NEW OLD`
  shows every commit kept. The SPL-8296 losses each came from a write of
  the tick inside the live folder (an abort, a hard reset or a restore over
  an edit made meanwhile); that code is gone since r8, and the one write
  left is this checked move under the lock. A conflict: one `BLOCKED BY
  rebase conflict with <sha> IN <lane>, BECAUSE <files>` note to the lane
  and the dispatch holder, once per HEAD and files. The lanes also include
  the worktree rows of `workdirs.tsv` with no registry row:
  `agent-id-retire.sh` moves a closed lane there, so a READY lander that
  exited at once was never ticked (one box, 2026-12-25: 94 of the 99
  worktrees with commits not on master had no registry row); one closed
  more than `LANE_REBASE_RETIRED_DAYS` (3) days ago is named, not rebased. Each tick ends with one `BEHIND <lane> <branch> behind=<n>
  why=<unsafe|conflict|perm|gone|retired>` line per branch still behind,
  and the summary adds `live_rebased=`. The CPU guard no longer sheds the
  tick (`lane-rebase-tick.sh` out of `cpu_guard.shed_jobs`): shed, it ran
  at most once per `max_shed_min` (60) on the boxes where branches wait.
  Tests: `spawn-agents/tests/test-lane-rebase-live.sh`,
  `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh` case 11b.
- **The move**: `git reset --keep <rebased commit>`, as the worktree's
  owner, only when, right before it, the folder is fully clean (`git status
  --porcelain --untracked-files=all` empty, the index equal to HEAD), HEAD
  is still on the branch, no ignored file stands where the rebased commit
  writes (a path it adds that is there or holds a file, or a parent of one
  that is a file or a symlink git does not track; names read NUL-ended,
  pathspecs `:(literal)`), and the owner may write every directory it
  changes; else one `SKIP` (or `PERM`) line and nothing written. A replay
  that failed (a conflict, a permission, an ignored file in the way) is not
  run again while the lane's HEAD, the trunk and its upstream are the same:
  each later tick repeats its line with `(remembered: ...)` (state
  `<lane>/lifetime/rebase-failed`; R7 r8 N1, each replay is a full tree).
  git checks
  every path before it writes one, so a move git refuses over a change made
  meanwhile wrote nothing: one `SKIP <lane> its folder changed while the
  tick ran (git refused the move, nothing written)` line. The move runs with
  `core.logAllRefUpdates=always` and its own `GIT_REFLOG_ACTION`, so HEAD's
  reflog names the commit it moved from: when that is not the HEAD the
  tick saw (a commit made in between), the folder is moved back to that
  commit with `reset --keep` and the line says the commit is kept. Not
  covered: a change made in the instant between the last check and the
  move; `reset --keep` drops a change that is only staged and a symlink
  where the rebased commit has a directory, and the lane has no live agent
  to make one.
- **Who runs it** (SPL-8296): the cron row's user, but every git step that
  writes (fetch, the throwaway worktree and its rebases, the move, the
  overlap's merge-tree) runs as the OS user that owns the lane's worktree,
  `sudo -n -u <owner>` when that is another user. A step refused by a
  permission (no sudo rule, a directory the owner cannot write, checked
  before the move) is one `PERM <lane> <step> as <owner>: <error>` line and
  the `perms=` count, never a `CONFLICT` and no note: the box, not the lane,
  fixes it. The throwaway worktrees go under `LANE_REBASE_TMPDIR`
  (`/var/tmp`), named `lane-rebase.<tick pid>.*`; every git read in them
  runs as the owner too (the folder is the owner's, mode 0700: R7 r8 W1).
  Each is removed with its own worktree entry whatever happened in it, on
  TERM too (a trap); the next tick removes those of a tick that is gone
  (R7 r8 W5). Never a repository-wide `git worktree prune`: run as one
  owner it drops every worktree that user cannot see, another user's live
  one too (R7 r8 W4). A git
  older than 2.38 (no `merge-tree --write-tree`, which the overlap needs)
  runs no tick: one error line, exit 1.
- **Measure**: the tick's last line, `lanes= rebased= skipped= conflicts=
  overlaps= median_behind= max_behind= perms=`, in `lane-rebase/cron.log`.
- **Undo**: remove the row's crontab line (`# csi-spl:box-cron:lane-rebase`),
  or raise the cnf cadence.

### 2.9 F9: lanes rebase often (SPL-8224, added 2026-12-16)

Owner HUM-10, t1 feb11733: "the feature branches should do in any case
rebase -i master quite often" (msg ef52136a), "prio-01 for issue to enforce
that" (msg aa85a2c3).

**Today.** Before F8 a lane rebased only before its push (INTEGRATION (3)).
Measured on one box 2026-12-16 16:5xZ (n=1 box): 27 of 84 lane worktrees
held unlanded work, median 29 commits behind origin/master, max 220; a lane
that far behind meets every conflict at landing time and its final checks
are thrown away.

**With F8.** The box tick (F8) rebases every clean lane itself. F9 covers
what the tick leaves: a lane with uncommitted work, a rebase in progress or
a detached HEAD (the tick's `SKIP`), and a lane whose rebase conflicted (the
tick aborts it, `REBASE-CONFLICT`). The seed rule tells the lane to do that
rebase itself and, on a conflict, to abort and post BLOCKED as F8 says; the
count names the lanes still behind. A lane and the tick
never rebase one worktree at once: git's index lock refuses the second, and
the tick skips a rebase in progress.

**Enforced at the push (SPL-9517, 2026-12-25).** The pre-push hook refuses a branch push that does not hold origin/master (owner t1 91e93445 msg eede29f4): part `behind-master`, [pre-push gate](../../doc/md/pre-push-gate.md) section 2.

**Target.**

1. The seed: INTEGRATION (3b), `REBASE_OFTEN` in
   `orc/features/spawn-agents/scripts/spawn-core.inc.sh`, rendered into
   every kind's seed: a branch with commits not on origin/master is rebased
   onto it every 5 min, after `git fetch --all -p` and `git pull --rebase`
   (owner HUM-10 msg fe763590, 2026-12-16 ~22:40Z; it was hourly or at 10+
   behind); a plain rebase with the commit identity, never `-i` (the owner
   wrote `rebase -i`; an agent cannot answer the editor `-i` opens); commit
   first, never `git stash`; no gate and no push for it (the
   gate runs at landing); on a conflict the lane stops: `git rebase --abort`,
   then posts `BLOCKED BY rebase conflict with <sha / lane> IN <your topic>,
   BECAUSE <files>` and sends the same line to the orchestrator (owner msg
   4fd9909e, 2026-12-17 08:55Z).
2. The count: `spawn-agents/scripts/lane-behind-report.sh`
   (`cd csi-spl-orc && ./run -a do_spl_lane_behind`), per live lane, no
   role or review seat, with
   unlanded work `<ID> ahead= behind= behind_min= DUE|ok` (DUE at 10 behind
   or 5 min behind, `LANE_BEHIND_MIN`), then `lanes= due= median_behind= max_behind=`.
3. The prompt (SPL-9915; owner HUM-10, t1 b6081470, 2026-12-28, msg
   db71d01b: "a scheduled multicast call, which could be triggered via cron
   to prompt the running agents with anything. The first prompt will be to
   rebase every 5 minutes"; it replaces the hourly nudge): the list
   `csi-spl-orc/cnf/box-crons/scheduled-prompts.list` holds one line per
   prompt, `name | every | audience | boxes | text`; a new prompt is one more
   line. The box cron row `scheduled-prompts` runs
   `spawn-agents/scripts/scheduled-prompts.sh` every minute on every box. It
   sends each running agent, of every vendor, what is due as one spool note
   from the orchestrator id on the task `prompt-<name>`. The first line,
   `rebase`, asks every agent with commits not on origin/master every 5 min.
   - Not asked: a role seat (unless the line says `+seats`), for `unlanded` a
     review seat or a rebase in progress, an agent whose pane is gone, at its
     shell or retiring, a lane its work window closed, and a new agent in its first interval.
   - An agent whose pre-push gate, `do_spl_review_ready` or push worker runs
     is asked by the first run after it ends (a minute later at most).
   - An agent that has not read the last copy gets no second one; the log
     shows how many asks the copy stands for. A paused agent finds one copy.
   - At most 8 agents are woken per run (`PROMPTS_WAKE_MAX`).
   - The log, `scheduled-prompts/cron.log`, ends each run with `prompt=
     asked= unread= failed= later= bad=`. A broken line is skipped, the
     others run; it, and a run in which every send failed (exit 1), is one
     note to the orchestrator.
   It never rebases a lane itself. By hand: `scheduled-prompts.sh --dry-run`.
   The older hand line `# csi-spl:lane-behind` runs the same program until
   `DRY_RUN=0 ./run -a do_spl_lane_behind_install_cron` removes it.

**Keeps.** No gate slot, no push and no change to `do_spl_push_master`, the
land queue or the train (F3): the rebase is the lane's own, in its own
worktree.

**Measure.** `median_behind` and `max_behind` of `do_spl_lane_behind` on
one box, before and 2 h after the cron row is installed, with n (`lanes=`).
Target: every lane with work at most 5 min or 10 commits behind (`due=0`
between nudges).

**Undo.** Take the `rebase` line out of the list; the seed line is one revert.

### 2.10 F10: lane shares instead of the gate-slot count (SPL-8315)

Owner HUM-10, t1 feb11733: "the biggest mistake was the approach to cap on
tests amount, when we should have not restricted the tests amounts, but the
resources which each test lane was running"; poll 5594693f answer A: "A
PRIO-01 lane builds it behind a cnf switch", piloted on one box for one
day and measured against the other box (box ids are estate data).

- **Today**: at most N heavy parts per box (gate slots, SPL-7125 / 8236);
  a 5 s part and a 35 min suite each take one. Measured
  (`do_report_lane_shares`, 2026-12-10..12-17, n = 10821 / 15217 PART
  lines): 57 h / 690 h of slot wait on the two boxes; while lanes waited,
  36..45 GB of 62 were available and CPU was 14.7 / 8.6 % idle.
- **Target**: cnf `env.prepush.lane_shares: on` for a box: a slot part
  takes no slot and runs in its own cgroup v2 scope in `spool-lanes.slice`
  with `env.prepush.lane_share` (CPU weight and cap, MemoryHigh/Max, IO
  weight); the kernel shares the box. Code:
  `csi-spl-iac/src/bash/run/check-pre-push-lane-share.func.sh`; detail:
  `csi-spl-doc/doc/md/pre-push-gate.md` section 1.4.
- **Rule it keeps**: no part starts while PSI memory full or MemAvailable
  is past its cnf floor (the box is never swapped to death); off is the gate
  as before; no test removed, the full tier and CI unchanged.
- **Slot-wait in share mode** (SPL-9100): it is the guard's memory wait
  only; a guard that never slept reports none, so a whole-second tick
  between its reads no longer adds `slot-wait=1s`. The pilot result below
  were taken before this and may count such 1 s ticks. The scope's memory
  limits are computed in bash from the kB that awk prints, because mawk
  prints a product over 2^31 as `6.71089e+10`.
- **Measure**: `do_report_lane_shares` per box for the pilot day: slot-wait
  h, part p50/p90, part PASS %, PSI and swap; landings per hour; the
  control box unchanged.
- **Pilot result (tree `1986118ce60934420a37e2b49a1b50dcf22760bf`, `do_report_lane_shares` from `91a88facfc`)**: pilot switch `SPOOL_BOX_LANE_SHARES=on` ran on the pilot box from `T0=2026-12-17T14:18:25Z` to `2026-12-21T22:58:38Z` (104.67 h).

  | Window | Box | n (PART) | PASS % | Waited | Wait h | Wait h/h | Landings/h (repo) | cpu-guard SHED | CPU idle% (all/waited) | Avail GB (all/min) | PSI mem max% | Swap max% |
  |---|---|---|---|---|---|---|---|---|---|---|---|---|
  | 7d baseline (`2026-12-10T13:00Z..12-17T13:00Z`, 168h) | pilot box | 10889 | 95.2% | 331 | 57.50 | 0.342 | 2.74 | 25* | 31.9 / 14.6 | 37.2 / 9.5 | 43.57 | 63.22 |
  | 7d baseline (`12-10..12-17`) | control box | 15217 | - | - | 690 | - | 2.74 | - | - / 8.6 | - / 45 (waited) | - | - |
  | Pilot 24h (`2026-12-17T14:18:25Z..12-18T14:18:25Z`, 24h) | pilot box | 3347 | 94.9% | 26 | 0.95** | 0.040 | 6.42 | 2 | 37.5 / 21.2 | 40.9 / 30.5 | 39.16 | 14.45 |
  | Pilot 24h | control box | not measured yet (control box down 2026-12-22 from 07:09:45Z) | - | - | - | - | - | - | - | - | - | - |
  | Full pilot (`2026-12-17T14:18:25Z..12-21T22:58:38Z`, 104.67h) | pilot box | 10065 | 95.2% | 74 | 1.97 | 0.019 | 5.05 | 63 | 46.9 / 32.7 | 39.4 / 23.1 | 66.80 | 55.53 |
  | Full pilot | control box | not measured yet (control box down 2026-12-22 from 07:09:45Z) | - | - | - | - | - | - | - | - | - | - |

  `*` `cpu-guard` spool tail on the pilot box starts `2026-12-15T00:16:02Z` (~61 h of baseline). `**` 0.66 h (2376 s) of the 0.95 h was 4 pre-T0 queued lanes finishing at `14:25..14:35Z`.

  Heavy gate parts on the pilot box (`runs / PASS% / wait_h / p50_s / p90_s`):

  | Part | Baseline (168h) | Pilot 24h | Full pilot (104.67h) |
  |---|---|---|---|
  | `api` | 75 / 90.7% / 4.42h / 435 / 2431 | 10 / 80.0% / 0.20h / 299 / 1639 | 37 / 83.8% / 0.21h / 306 / 1390 |
  | `iac` | 83 / 71.1% / 3.88h / 251 / 551 | 10 / 100.0% / 0.15h / 322 / 434 | 28 / 96.4% / 0.15h / 267 / 427 |
  | `iac-cross` | 410 / 99.8% / 7.93h / 4 / 13 | 144 / 99.3% / 0.01h / 6 / 91 | 406 / 99.5% / 0.50h / 4 / 24 |
  | `lint-gosec` | 36 / 97.2% / 3.38h / 449 / 925 | 4 / 100.0% / 0.16h / 299 / 586 | 15 / 100.0% / 0.17h / 299 / 540 |
  | `orc` | 274 / 79.9% / 18.57h / 364 / 2804 | 126 / 91.3% / 0.00h / 111 / 715 | 296 / 93.6% / 0.00h / 178 / 722 |
  | `orc-features` | 162 / 89.5% / 10.43h / 316 / 481 | 97 / 75.3% / 0.42h / 308 / 541 | 213 / 87.8% / 0.95h / 347 / 483 |
  | `wui` | 126 / 94.4% / 6.90h / 109 / 238 | 33 / 100.0% / 0.00h / 4 / 96 | 60 / 100.0% / 0.00h / 10 / 96 |
  | `wui-e2e` | 37 / 91.9% / 1.65h / 469 / 1028 | 5 / 100.0% / 0.00h / 10 / 617 | 23 / 100.0% / 0.00h / 403 / 505 |

  - **Verdict**: **Better** on the pilot box vs its 7-day baseline (control box pending): slot-wait dropped ~18x per hour (`0.342` -> `0.040` h/h 24h, `0.019` h/h full pilot); gate PASS% held steady (`95.2%` -> `94.9%` / `95.2%`) while `orc` p50/p90 improved (`364s/2804s` -> `111s/715s` 24h, `178s/722s` full) and `api` p90 improved (`2431s` -> `1639s` / `1390s`); repo landings/h rose (`2.74/h` -> `6.42/h` 24h, `5.05/h` full); minimum available RAM stayed `23.1 GB` (`30.5 GB` 24h) vs `9.5 GB` in baseline, though peak PSI memory full reached `66.80%` (vs `43.57%`) and `cpu-guard` SHED fired `63` times over `104.67h`.
  - **Not measured / confounds**: (1) control box 24h, full pilot, and `cpu-guard` SHEDs not measured yet (control box down 2026-12-22 from 07:09:45Z; separate re-ask once back); (2) `2026-12-21T22:40Z` and `22:52Z` SHEDs at 99% `us+sy` (UNDO `22:45Z` / `22:55Z`): no `PART` lines in `pre-push.log` for the two concurrent Postgres store gates (run outside `do_check_pre_push`, while another lane's `PART api PASS 279s` ended `22:55:27Z`); (3) `spool-part-` cgroup scope count (`sudo journalctl` returned 0 lines); (4) per-box landings (`git log origin/master` is repo-wide).
- **Undo**: `SPOOL_BOX_LANE_SHARES=off` in the box's `box.env` (or remove
  the line); the next gate run takes slots again.
- **Not in it**: placing lanes on the box with the most free share
  (`spl-box-pick`) is a follow-up the owner decides after the pilot.
- **Beside it, the host `spool` rebuild (SPL-8327)**: after an api commit
  lands, every `./run` action that needs the host binary finds it older than
  the tree. On 2026-12-17 they all built it at once: 8 go builds at 14:36:33Z,
  load 54 on 16 cores. Now `spl_host_spool`
  (`csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh`) builds under one flock
  per binary (`cloud/<env>/bin/spool.lock`, so dev and prd are two). A waiter
  waits up to `SPL_SPOOL_BUILD_WAIT` (300 s), checks again and normally builds
  nothing; when the wait runs out it uses the old binary with a WARN and sets
  `SPL_SPOOL_STALE` to the reason, so `do_spl_box_deploy` prints
  `STALE binary:` and not `OK binary:`; its exit code does not change
  (SPL-8343). On that path it still prints its `DONE changed:` /
  `SAME nothing changed:` summary, then a closing WARN, and writes the reason
  to `BOX_DEPLOY_STALE_FILE` when set. `do_spl_box_update` sets it, prints
  `STALE step deploy:` and ends with a `WARN box update done ... STALE` line
  and exit 75, never `OK box update done`; a failed step still wins with
  exit 1 (SPL-8352, test `csi-spl-orc/src/bash/tests/spl-box-update.tst.sh`
  case 8). Its one caller, the `box-update` cron line, runs it through
  `./run`, ignores the exit code and appends the output to its `cron.out`.
  `./run` adds `ERROR Action failed with status 75` and
  `FATAL Command 'do_spl_box_update' failed ... status 75.` after the WARN
  (`run.sh` `execute_step`: the ERROR line for any non-zero rc,
  `error_handler`: the FATAL line for any but 11), so the bug-round cron sweep, which
  greps `cron.out` for `FATAL` and `ERROR`, sees it: a box-update FATAL with
  status 75 is STALE (run it again), not a failed step (status 1). Not covered: a tree with uncommitted api changes still builds
  on every call, now one after the other. Test:
  `csi-spl-orc/src/bash/tests/host-spool-single-flight.tst.sh`.

### 2.11 F11: sub-second pre-push hook and shared build/test cache (SPL-8330)

Owner HUM-10, t1 `e0b0eb5c`, msg `13c20a0f` (15:15Z): "Keep pre-push hooks
sub-second: Strip heavy linters, type-checkers, and integration tests out of
local pre-push hooks. Limit pre-push to fast formatting and secret scanning;
offload heavier static analysis to parallel CI jobs." and "Use remote build
and test caching: Implement tools like Bazel, Nx, Turborepo, or sccache so
identical build artifacts and test results are shared across both CI runners
and agent sandboxes." Poll `cdf9f3a8`, owner answer `0904e8be`: "B — Add both
as rows to spec 206 now, no measurement first".

#### 2.11.1 Row A (R18): sub-second pre-push hook

- **Today.**
  - `orc/features/spawn-agents/hooks/pre-push:210-231` (`_pp_gate`) and `:397`
    (`_pp_gate "" 1`) always set `PRE_PUSH_REF` and call `do_check_pre_push`
    (`iac/run/check-pre-push.func.sh:2111`, `PRE_PUSH_SKIP_PASSED=1`): a
    `master`/`main` ref runs `ref=master` with `tier=auto` (or `full` if
    `SPL_PREPUSH_TIER=full`, never lower than `auto`, `hooks/pre-push:220-225`),
    a `review/*` ref runs `ref=review` (keeping only `PRE_PUSH_REVIEW_PARTS`,
    `check-pre-push.func.sh:82-84`, `:728`), and any other ref runs `ref=other`
    with `tier=${SPL_PREPUSH_TIER:-fast}` (`hooks/pre-push:226`).
  - `orc/run/spl-push-master.func.sh:454-483` (`_spl_push_master_pregate_run`)
    calls the same `do_check_pre_push` (`PRE_PUSH_SKIP_PASSED=1`,
    `PRE_PUSH_REF=master`, `PRE_PUSH_TIER=auto` unless `full`) as the land gate
    before pushing to `master`.
  - The `lint-*` scanners are defined in `iac/run/check-pre-push-lint.func.sh:1-84`
    (`_PPL_FAST` and `_PPL_SLOW`), which `check-pre-push.func.sh:134-135` sources.
  - A cheap hook profile already exists: `PRE_PUSH_ONLY=override` runs only
    `hygiene` + `lint-migration` (`check-pre-push.func.sh:111-112`,
    `hooks/pre-push:378`).
- **Target.**
  1. **Local pre-push hook (`hooks/pre-push`)**: starting from the existing
     `PRE_PUSH_ONLY=override` cheap profile (`check-pre-push.func.sh:111-112`),
     keep only sub-second checks (target: `< 1 s` on a typical lane push):
     - existing sub-second safety guards: non-ff / master-delete guard,
       `dev-guide-ack` check, `do_check_commit_msg_hygiene` on outgoing commits
       (`hooks/pre-push:234-240`), land-queue check (`hooks/pre-push:175-181`),
       and the SPL-2211 hand-push guard (`hooks/pre-push:183-196`,
       `_spl_push_master_marked`);
     - fast formatting / syntax checks on touched files (`lint-syntax-bash`,
       `lint-syntax-yaml`, `lint-syntax-json`, `lint-syntax-toml`,
       `lint-syntax-make`);
     - secret scanning (`lint-gitleaks`, `lint-trufflehog`, and `hygiene` on
       touched files), plus `lint-migration` if it fits in `< 1 s` (or kept
       in the land gate below; CI has no job for it, `pre-push-gate.md:892`).
     Every heavier static analysis part from `check-pre-push-lint.func.sh:83-84`
     (`lint-shellcheck`, `lint-actionlint`, `lint-hadolint`, `lint-eslint`,
     `lint-py`, `lint-py-heredoc`, `lint-tf`, `lint-wui-syntax`,
     `lint-wui-lock`, `lint-mdlinks`, `lint-sigpipe`, `lint-tmp-path`,
     `lint-semgrep`, `lint-gomod`, `lint-compose`, `lint-typos`,
     `lint-checkov`, `lint-gosec`) and every suite/slot part from
     `PRE_PUSH_SLOT_PARTS` (`check-pre-push.func.sh:120`: `api`, `iac`,
     `iac-cross`, `orc`, `orc-features`, `wui`, `wui-e2e`, `lint-gosec`) plus
     `wui-vendor`, `wui-lang-review`, `cnf`, `blog`, `stale-tree`,
     `owner-orders`, and `commit-links` is stripped from `hooks/pre-push` and
     offloaded to parallel CI jobs in `.github/workflows/10_ci-quality.yml`
     and the existing per-scanner workflows (`61_semgrep.yml`, `62_gosec.yml`,
     `63_eslint-security.yml`, `65_iac-checkov.yml`, `66_hadolint.yml`,
     `67_shellcheck.yml`, `85_actionlint.yml`).
  2. **Land gate (`do_spl_push_master` / F3 train `do_spl_land_train`) and
     ungated `master` pushes**: since today's pre-push is also the land gate,
     the background push worker and train keep the land-gate correctness checks
     (`hygiene`, `lint-migration`, `stale-tree`, `owner-orders`, `commit-links`,
     `cnf`, `blog`), the fast `_PPL_FAST` lint parts (`lint-shellcheck`,
     `lint-actionlint`, `lint-hadolint`, `lint-eslint`, `lint-py`,
     `lint-py-heredoc`, `lint-tf`, `lint-wui-syntax`, `lint-wui-lock`,
     `lint-mdlinks`, `lint-sigpipe`, `lint-tmp-path`, `lint-semgrep`,
     `lint-gomod`, `lint-compose`), and F1's touched module suites
     (`PRE_PUSH_TIER=auto`) before pushing to `master`. On a `master`/`main`
     ref push where `hooks/pre-push` has no valid worker tree-pass
     (`PRE_PUSH_SKIP_PASSED`, `pre-push.tree.pass`, e.g. from the main
     checkout, a human's tree, or a tree without `spl-push-master.func.sh`),
     the slim hook refuses or falls back to running the land-gate profile so
     `master` is never gated solely by post-push CI.
- **Keeps.**
  - **S1**: cross-vendor R7 PASS and Rule 2 patch-id verification are unchanged.
  - **S2**: `spl-review-go.func.sh` owner-go hold and land-gate/CI `owner-orders`
    continue to block unapproved owner-go scopes.
  - **S5**: non-ff / master-delete guard, `dev-guide-ack`, the SPL-2211
    hand-push guard (`hooks/pre-push:183-196`), `do_check_commit_msg_hygiene`
    (`hooks/pre-push:234-240`), the land-queue check (`hooks/pre-push:175-181`),
    and the `master`-ref fallback (refuse or run land-gate when no worker
    `pre-push.tree.pass` exists) stay in `hooks/pre-push`.
  - **S6**: ships with a timing and part-selection test plus red control.
  - **S8**: `lint-migration` stays in the land gate (and in `hooks/pre-push`
    if sub-second; `check-pre-push.func.sh:1992-1995`, `pre-push-gate.md:414-418`,
    and `PRE_PUSH_ONLY=override`), so edited/deleted applied migrations and
    duplicate numbers are still refused before `master` moves.
  - **Master never red > 1 h (F5) and ~3 h scheduled full run (owner poll
    `7024d270` answer A)**: for ranges that F5 may revert, any defect missed
    by the sub-second hook and caught by parallel CI jobs is bounded to `<= 1 h`
    by F5's 45 min revert branch / 60 min auto-revert (R07/R08); ranges
    touching `csi-spl-rdb/` (S8), `csi-spl-cnf/`, or terraform steps are
    refused by F5 auto-revert and fixed forward instead. The `43 */3` scheduled
    full run in `10_ci-quality.yml:113` remains the safety net for anything
    skipped by mapped or typed CI runs.
- **Measure.** From `pre-push.log` and `do_report_ci_gate` (R00): `hooks/pre-push`
  wall-clock duration (p50, p90, max seconds per push; target `< 1 s` on a
  typical lane push), parallel CI lint job wall-clock duration, and master
  red episodes / duration per week (must stay `<= 1 h` per F5).
- **Test (RED first).** `spawn-agents/tests/test-pre-push-subsecond.sh` (new):
  on a fixture push touching `.go`, `.ts`, `.sh`, and `.tf`, `hooks/pre-push`
  runs only fast formatting, secret scanning, and S5/safety guards and finishes
  in `< 1 s` without invoking `PRE_PUSH_SLOT_PARTS` or heavy `lint-*` parts.
  RED control: a hook that still invokes a heavy linter or suite fails the
  part-selection and `< 1 s` assertion; an unmarked `master` push without
  `pre-push.tree.pass` is refused or runs the land-gate profile.
- **Undo.** Restore `do_check_pre_push` invocation in `hooks/pre-push` (one
  env flag `PRE_PUSH_HOOK_FULL=1` or one-commit revert).
- **Open questions for the owner.**
  1. Should the background land gate (`do_spl_push_master` / `do_spl_land_train`)
     keep F1's touched module suites and `owner-orders`/`stale-tree`/`commit-links`
     as proposed above, or should heavy static analysis (`lint-shellcheck`,
     `lint-actionlint`, `lint-hadolint`) also leave the land gate for parallel
     CI jobs?
  2. Which exact fast formatting checks should stay in the sub-second hook
     (e.g. `gofmt -l`, `shfmt -d`, `prettier --check`, or `lint-syntax-*`) to
     guarantee `< 1 s` across all languages?
  3. What file-count or byte-size cap should apply to secret scanning
     (`lint-gitleaks` / `lint-trufflehog`) in the hook on large pushes?

#### 2.11.2 Row B (R19): shared build and test cache

- **Today.** Build and test caches are local and isolated: `PRE_PUSH_CACHE`
  defaults to `~/.cache/csi-spl/pre-push.parts.green` (`iac/run/check-pre-push.func.sh:89`,
  overridden in the hook by `SPL_PREPUSH_LOG_DIR` / `XDG_CACHE_HOME` at
  `hooks/pre-push:31`), `pnpm` stores live per-user or per-CI-runner, and
  Go `GOCACHE` is already partially shared between CI runs (`10_ci-quality.yml`
  `hub-suite`/`hub-pg` via `actions/cache` and `20_hub-build-deploy.yml` via
  `setup-go`), but CI runners (`10_ci-quality.yml`, `20_hub-build-deploy.yml`,
  `30_wui-build-deploy.yml`) do not share test verdicts or build artifacts
  with agent worktrees on the boxes (R19's hit-rate baseline counts this
  existing CI-to-CI Go cache).
- **Target.** Share identical build artifacts and test verdicts across both
  CI runners and agent worktrees across three layers:
  1. **Go build & test cache** (`csi-spl-api/src/go/spool-hub-api`): shared
     `GOCACHE` / `GOMODCACHE` and cacheable `go test` package results.
  2. **pnpm store & WUI build cache** (`csi-spl-wui`): shared `pnpm`
     content-addressable store plus `.nuxt` / `nuxt generate` / `typecheck` /
     unit-test artifacts.
  3. **Test-verdict cache**: remote content-keyed verdict store extending
     `_pp_key` (input git trees/blobs + toolchain version + tier + gate
     version) so a green verdict from CI or a clean worktree is reusable by
     other runners and worktrees.
  **Candidate tools (no choice made yet):** **Bazel** (remote cache via
  `bazel-remote` / Buildbarn / GCS), **Nx** (self-hosted or Nx Cloud remote
  cache), **Turborepo** (remote cache API), **sccache** (GCS/S3 compiler
  cache), or a **GCS-backed CAS + `actions/cache`** integration for the
  existing Go / pnpm / `./run` runners. A spike evaluates them against the
  Go + Nuxt/pnpm + Bash `./run` stack before locking in a choice.
- **Keeps.**
  - **S1 / S6**: verdicts are keyed strictly on content hashes of all declared
    inputs, toolchain versions, and tier; a cache miss or unknown input fails
    safe to executing the build/test. Non-hermetic or external-DB suites
    (`hub-pg` without DB state in key, `wui-e2e` if flaky, `PRE_PUSH_NO_CACHE=1`;
    `hub-live` is a CI job in `10_ci-quality.yml`, not a gate part) are never
    served from the shared cache.
  - **S3**: no secrets, credentials, or private overlay data are written into
    shared cache keys or artifacts.
- **Measure.** Reported in `do_report_delivery_throughput` (R00):
  - **Cache hit rate (%)** per layer (Go build/test, pnpm/WUI build,
    test-verdict cache) across CI runners and agent worktrees;
  - **Minutes saved**: before/after median and p90 wall-clock minutes per CI
    workflow run (`10_ci-quality.yml`, `20_*`, `30_*`) and per land-gate /
    `do_spl_review_ready` run.
- **Test (RED first).** `iac/tests/shared-cache-verdict.tst.sh` (new): a
  warm run populates the shared cache; a second clean worktree/runner with
  identical input trees hits the cache and skips re-execution. RED control:
  mutating any input file or toolchain version in the key produces a cache
  MISS and re-runs the build/test; a tampered/mismatched key is never served
  as a HIT.
- **Undo.** Disable the remote cache env/config (`SPOOL_SHARED_CACHE=0`) to
  fall back to local-only caches and direct execution.
- **Open questions for the owner.**
  1. Which candidate tool or backend should we pilot first: a lightweight
     GCS-backed remote cache for existing Go/pnpm/verdict runners vs adopting
     Bazel, Nx, Turborepo, or sccache?
  2. Should the shared cache be **write-only from trusted CI / land-gate and
     read-only for agent worktrees**, or **read-write from every agent
     worktree** (cache-poisoning risk vs hit rate)?
  3. Which suites (e.g. `wui-e2e`, `hub-pg`) should be excluded from shared
     verdict caching even when inputs match?

### 2.12 F12: standing reviewer seats, two reviewers on high-risk paths (SPL-8329)

Owner HUM-10, t1 feb11733, poll 66cf1766 answer A: "Standing reviewer seats
(one per box, keep their lanes' re-reviews) AND two parallel reviewers for
the high-risk paths (land/push/rebase/train, migrations, store, auth)";
before it: "we could have a constant sitting / role for an reviewer", "lift
the single-use rule for the train reviews", "AND IF IT IS FASTER".

**Today.** A dispatcher writes every R7 brief, and the placer launches a
fresh single-use seat for it (SPL-8240: it exits on its ACCEPTED). Measured
on the prd db, 2026-12-10..12-17 (`fleet_asks` review rows n=304; review
lines from their reviewer, deduped on reviewer + sha + verdict, n=131):

| measure | value |
|---|---|
| ask -> seat placed | p50 13 min, p90 113 min |
| seat placed -> first verdict | p50 18 min, p90 152 min (n=101) |
| FAIL -> next review ask, same author | p50 57 min, p90 297 min (n=16) |
| verdicts per reviewer seat | 1: 94, 2: 11, 3: 1, 4: 1, 8: 1 |
| FAIL share, high-risk paths | 13 / 26 = 50 % |
| FAIL share, other paths | 22 / 100 = 22 % |

**Target.** Code: `orc/run/spl-review-standing.func.sh`
(`do_spl_review_standing`), called by the placer
(`spl_spawn_place_standing` in `spl_spawn_place_launch`) for a logged review
seat row.

1. Standing seats: one `<id>@<box> <vendor>` line per seat in the box-local
   `$SPOOL_ROOT/dispatch/review-standing.conf`. `REVIEW_STANDING_CMD=up
   REVIEW_STANDING_BOX=<box> REVIEW_STANDING_TOPIC=<uuid> DRY_RUN=0` queues
   one, from the template `orc/run/assets/spl-review-standing/standing-brief.md`
   (slug `hand-<box>-review-standing`); the launched seat joins the conf
   (`spl_spawn_after_launched`). It is kept alive as every lane is (hourly
   rotation, watchdog restart) and never exits on a verdict. A box id may
   hold dashes (SPL-8419): `up`, the hub-seat select and the placer's
   review-seat tests take `[A-Za-z0-9._-]+`, and the launched seat's
   `hand-<box>-` is cut by the placer's known-box parse (`spl_spawn_place_pin_r`).
   `do_spl_review_go` cuts a seat's `hand-<box>-` (its brief, WAIT line,
   sibling, never-placed ask, the sibling-gone lane branch and the asks
   slug) by the same parse (SPL-8603).
2. The placer hands a review to a standing seat of the row's vendor (the
   dispatcher's cross-vendor pick is kept; a seat whose id letter is an
   author's is never taken): a seat that holds an unreleased round of one of
   the brief's authors keeps it, busy or not (a delta review: its earlier
   findings, then the new commits); else a free seat; else the row launches
   a fresh single-use seat as before. A handed review is one task message
   (`REVIEW <slug>`, the brief's path, the head sha) and a busy row in
   `dispatch/review-standing.tsv`; the ask closes `placed: <seat>`. The seat
   marks its round done after its line (`REVIEW_STANDING_CMD=done`), and a
   busy row older than `REVIEW_STANDING_BUSY_MIN` (90) frees the seat. An
   author is kept as `<id>@<box>` (the box the brief names, else this box's)
   in every row, the release and the send-back: ids repeat across boxes.
3. Review-go reads a standing seat's per-round brief from that table
   (`_spl_review_go_standing_brief`, matched by the sha or the task) before
   its lifetime brief; every Rule 1 check is the same.
4. Accepted-close sends a standing reviewer `RELEASED <author> <sha>`, never
   ACCEPTED: its exit gate, ask and issue are untouched; the author's rows
   are released and stop being sticky. A single-use seat still gets ACCEPTED.
5. High-risk: the diff of the brief's review branch head from master
   whose risk tier is `high` (spec 208 section 3.3), or that touches a `pair`
   path (hub `internal/store/`, `spl-push-master`, `spl-land-*`,
   `lane-rebase-tick`, `land-train`), both lists in
   `csi-spl-cnf/csi-spl/risk-tiers.yaml` (SPL-9257; before it one regex in
   the code), gets two reviewers on that sha: both briefs carry a `Pair:`
   section with the sha, the second is `dispatch/briefs/<slug>-p2[-reviewer].md`
   (the first plus a `This brief: <slug>-p2...` line: review-go skips a
   byte-equal brief as the reviewer's own), for a second standing seat or a
   queued overflow row. A head that cannot be read is one seat, with a WARN.
   A first row pinned to a box (`hand-<box>-<slug>` or `<box>hand-<slug>`)
   pins the second too (SPL-9380): its slug, its brief's file name, the
   `Pair:` line and the pair row are `hand-<box>-<slug>-p2[-reviewer]`, and a
   standing seat on another box never takes it, it is queued pinned instead;
   an unpinned row's second seat stays unpinned. A second slug over the
   queue's 64 characters has its base cut and 6 hex of the slug's sha1 put
   in: the pin and the `-p2[-reviewer]` end stay.
   A brief that is one half of the SPL-8408 two-seat split (a `Review-Half:
   CODE|TESTS` line, `do_spl_review_split`) gets no pair: the split already
   is the change's two seats, so a high-risk change over the split's
   threshold has two R7 seats, not four (SPL-8830; SPL-8761 had four). A
   high-risk change under the threshold, not split, still gets the pair.
   Review-go's sibling
   WAIT (rc 10) already needs both PASS. Each seat sends its line to the
   author and the holder at once (item 6); `spl_review_pair_merge` (run by
   `do_spl_review_go`) then sends each author ONE send-back that holds both
   lines once both are in and one is FAIL. An author it cannot reach is
   tried once, never every tick (SPL-8896: a retired author got ~1 bounce a
   minute): spool-send.sh exit 14 (retired), 8 (not on the box named), 13
   (no box holds it) or 2 closes the pair row `undeliverable`, one WARN line
   names the author and the holder gets one note with both lines to re-staff
   a takeover; any other exit retries after `REVIEW_PAIR_RETRY_MIN` (10) min,
   at most `REVIEW_PAIR_RETRY_MAX` (3) tries. The ledger is
   `<review-pairs.tsv>.sends`, one row per sha, slug and author; one merge
   runs at a time (`<review-pairs.tsv>.lock`).
6. A FAIL reaches the author lane at the same moment as the holder (owner
   HUM-10 msg 0ef12839, poll 08a5f122 answer A; the holder still decides the
   GO). Measured before the change (prd db, 12-10..12-17): 40 of 40 FAIL
   verdicts were already sent to the author by the reviewer itself in the
   same minute, so this item writes the rule into the standing seat's brief
   and the `Pair:` section; it removes no measured wait.
7. A re-review's pre-review check covers only the fix and takes no gate slot
   (same owner message). `do_spl_review_ready` keeps the lane's last PASS sha
   (`~/.cache/csi-spl/review-ready/last-<id>`); on the next run, when that
   commit is still in the change (itself, or its rebased copy found by
   patch-id) and HEAD is past it, the gate and the shellcheck diff from it,
   and the gate runs with `PRE_PUSH_SLOT_PARTS` empty, so no part waits for a
   slot; its `read:` says `re-review: the fix only`. An amended last commit,
   nothing new, no earlier PASS or the switch off: the whole check as before.
   The full gate still runs at the land (the push worker), unchanged: a
   fix-only run reads the box's part cache and tree-pass record from a copy
   and writes none (a part's cache key holds no base, so its narrower green
   would stand in for the whole change). The last PASS is kept only with the
   switch on. The
   split that motivated it (n=4, suggested only): FAIL -> fix commit p50 ~24
   min, fix -> self-check PASS p50 ~11 min, self-check -> next ask 1..6 min.
8. The issue-scope rule leads each standing seat's prompt (owner HUM-10
   msgs 534dfb1e, 9678eb75: "reviewers must review the changes within the
   scope of the issues", "this must be emphasized into their prompts"):
   review only within the round's issue; a finding outside it is a note
   routed to its own lane, never a FAIL. One text,
   `spl_review_scope_rule`, sits above the first section of the rendered
   standing prompt, opens each REVIEW hand-off and precedes the `Pair:`
   line. The reviewer briefs' own generators and the rulebook get the rule
   in lane c003-reviewer-prompt-issue-scope (ask 603294e3); this item only
   covers the seats this spec adds.

**Keeps.** No review skipped or made lighter; the vendor rule unchanged (the
row's vendor, and never an author's id letter); every review-go hold (rc
1..13) unchanged; the overflow seats keep SPL-8240's single use.

**Limits.** A placer hands only its own box's standing seats
(`spl_review_standing_here`): the handed brief is a file of that box's
dispatch dir, which a seat on another box cannot read. So "any box" holds
per placer: the orch placer hands its box's seats, a home placer its own;
a review row whose box has no free seat launches a fresh seat, which the
orch placer may start on any box as before and a home placer only on its own
box (next paragraph). The merge runs where the pair table
and the holder's spool are: a pair placed on a box that is not the dispatch
lease box gets no merged send-back (each FAIL reaches the holder as today).
Copying a brief to another box's seat is a
follow-up.

**The home placer places only on its own box** (SPL-8809). A home placer is
the placer of a box that does not hold the orch role (SPL-7310). Every other
box starts a lane for the `lease.orch` holder only, so a home placer's launch
there was always refused (`spawn-window` exit 8) and tried again every 10 min
(ask e6e8a601, 2026-12-20, placed by hand after). Now, for every row and not
only review seats:

- a row with no pin is judged and started as one pinned to the home placer's
  box (`SPAWN_PLACE_ONLY_BOX`, read by `spl_spawn_place_pin_r`): room, cordon,
  disk, the vendor's weekly mark and agy's quota are that box's;
- no room there: the row stays queued, its reason in the queue view, for the
  next tick or the `lease.orch` holder; nothing is sent to another box, and a
  review seat never falls over to one (`spl_spawn_place_pin_fallover`);
- a row pinned to another box holds and waits for the holder
  (`spl_spawn_place_home_hold`); the rows behind it go on.

The holder's own placing is unchanged. Test:
`csi-spl-orc/src/bash/tests/spl-spawn-place-cross-box.tst.sh` case 15.

**Measure.** The step-1 query again for the 24 h after the switch, against
the 24 h before: round time (ask -> verdict), rounds per change, FAIL share
by path class.

**Undo.** cnf `env.box.review_standing.enabled: false` and
`pair_high_risk: false` (or `REVIEW_STANDING=off REVIEW_PAIR=off` in the
placer's env): the placer returns before it reads the brief, and every
review seat is placed as before (`spl-review-standing.tst.sh` case 1 proves
it, with a mutant that fails it). `rereview_fix_only: false` (or
`REVIEW_READY_FIX_ONLY=off`): every self-check covers the whole change and
takes its slots (case 12).

### 2.13 F13: PRIO-01 first, and alone (SPL-8310)

Owner HUM-10, 2026-12-17 ~11:5xZ: "DO NOT ENTER INTO THE QUEUE live
anything which is not 1 IF THERE ARE PRIO-01 Not started", "this is what
bypassing means".

- **Today (before)**: text only (global CLAUDE.md). Measured 11:5xZ: two
  priority 1 rows (feature+bypass) waited 2 days, held by their `After:`
  lines, while priority 2, 3 and 5 lanes went live.
- **Target**: while a priority 1 row of the fleet is not started (queued
  on any box, held or not, or acked and not yet placed, for
  `SPAWN_PLACE_LOCK_MIN` (30) after its last write), no row below
  priority 1 is placed: the placer holds them (`spl_spawn_place_p1_hold`,
  `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`) and the hub claim
  refuses a hand placement or a far box's serve of one
  (`spl_spawn_claim_p1`, `spl-spawn-claim.func.sh`). A ci row is
  placed first, then the priority 1 rows, reviews before author rows
  (SPL-9532, spec 150 section 3.4.1). Queue rows that cannot be read,
  or one row jq cannot process, hold every row below priority 1 (the gate
  fails closed, one WARN line).
- **Rule it keeps**: a priority 1 row's prerequisites are never held behind
  it (that would hold the fleet forever): every row it waits on through
  `After:`, by slug or issue key, through a chain, its brief read here or
  its target read from the hub hold reason the brief's box wrote
  ("held: waiting on <slug>[ (<KEY>)]: ..."; a box that does not hold the
  orch role sends it for its own priority 1 rows and for every row they
  wait on, so the chain is followed across boxes,
  `spl_spawn_place_home_p1_send`), hand pins resolved (`spl_spawn_q_p1_r`,
  `spl_spawn_q_p1_pre`, `spl-spawn-queue.func.sh`).
- **An unfinished issue of a priority-1 discussion holds nothing**: SPL-9515
  (owner HUM-10, 2026-12-25, msg `682cfe6f`) held every lower row on it until
  the owner withdrew it on 2026-12-26 (msg `1b1fa6c9`, SPL-9581): spec 150
  section 3.4.1.
- **A priority 1 row that cannot start holds no row** (SPL-8402; owner
  HUM-10, 2026-12-18 ~10:0xZ, "create a bug fix lane to fix this issue"):
  queued and held on an `After:` prerequisite that has not landed on
  origin/master (the placer's own test, `spl_spawn_after_state`, its
  delay included; for a brief on another box the "held: waiting on ..."
  reason its box sent the hub), its class held by its work window now
  (SPL-9271: `spl_ww_ask_held_r`, the verdict of the placer's own window
  hold, read from the window and not from the last tick's wait line; a brief
  with a `Blocker:` line is not held, so it still holds the lower rows), or
  its discussion paused (`spl_spawn_q_p1_stuck`). It stays queued at priority 1 and is taken
  first the moment it can start; its prerequisites keep their exemption,
  also when every priority 1 row is such a row (R7 c-839 W1);
  one INFO line a tick names it, and its own Waits on ends "priority 1:
  does not hold the queue (SPL-8402)". The box that holds its brief takes
  that hub reason off once the prerequisite lands (before, it stayed for
  good). A box with no priority 1 hold of its own asks the hub only while
  its list of such rows (`<asks dir>/.place.p1sent`) is non-empty, missing
  (the first tick after a deploy, a lost file) or older than
  `SPAWN_PLACE_P1_RECHECK_MIN` (15) minutes (a row that came to it later,
  a writer_box change), so a stale reason never depends on that file
  (R7 c-366 W1, `spl_spawn_place_p1sent_due`). Such a row sets no priority
  barrier either (SPL-8167, `spl_spawn_place_barrier` reads the unfiltered
  queue): both barrier reads leave it out (`spl_spawn_place_p1_stuck_ids`),
  else it held every priority 3 row. Measured by the orchestrator (c-001) on prd, 2026-12-18, n=1: 08:0xZ..09:47Z, 50 of 53 rows
  held behind 2 priority 1 rows that were both held on their `After:`
  keys (SPL-8374, SPL-8235); the last land was at 08:51Z, until the two
  rows were set to priority 2 by hand. A row acked off the queue, held on
  another box, pinned, or without a placement still counts as able to
  start and holds every lower row, as before. A cordon hold stops a row only
  on the box it names, for a row pinned to it, and on a box that may not
  start the row; a lane map a cordoned box could not read is a retry, no
  cordon hold (SPL-9887, [held-markers.md](held-markers.md) section 5, 6).
- **One exception, reviews only** (SPL-9429, owner msg b6af3cf9): a review
  seat may start while every priority 1 row that holds the line waits for a
  box with room; [spec 157](../157-dispatch-automation/spec.md) section 4.6.
- **Measure**: `do_spl_spawn_queue` shows no live lane but such a review seat started below
  priority 1 while a priority 1 row that can start waits; each held row's
  Waits on reads "PRIO-01 first: ...".
- **Undo**: revert the SPL-8310 commits; there is no switch (owner order).

### 2.14 F14: unstuck the queue (SPL-8403)

Owner HUM-10, in the orch's terminal (c-001), 2026-12-18 ~10:0xZ: "now we should have
an operation for this one, which is called unstuck-the-queue"; "prioritize
over EVERYTHING THIS ONE issue"; "of course do not touch the role seats";
"all of this should be done as much as possible automatically"; "we can
rinse and repeat with this up to 3 times".

- **Today (before)**: F13's hold is a catch-22 when a priority 1 row cannot
  start. Measured 2026-12-18: two priority 1 rows held by an unlanded
  `After:` froze the queue; the orch (c-001) unfroze it by hand SQL (09:47Z: own
  priority 2 on both rows, 50 rows released on the next tick; 09:54Z: n+1
  on 251 topics, 130 issues moved by the rdb 0390 trigger, 173 more by
  hand; then SPL-8402 set to 1, which also raised its topic).
- **Target**: `cd csi-spl-orc && ENV=<env> UNSTUCK_ISSUE=<KEY>
  UNSTUCK_OWNER_MSG=<owner msg id> ./run -a do_spl_unstuck_the_queue`
  (`csi-spl-orc/src/bash/run/spl-unstuck-the-queue.func.sh`, SQL
  `csi-spl-orc/src/sql/unstuck-the-queue/run.sql`). DRY_RUN=1 (default)
  runs every write and rolls back; DRY_RUN=0 needs that dry run's counts
  (60 min) and AGENT_ID. One transaction: A rows (queued priority 1 rows of
  other issues whose hold reason is an unlanded `After:` or a paused
  discussion, or that name no brief, get own priority 2), B shift (n+1 on
  every set topic below 5 that is not archived, on every open issue once,
  trigger-moved ones included, and on every queue row ranked by its own
  priority; 5 stays 5, 0 stays 0, and a row at own 5 whose discussion
  the run writes is restamped so it keeps ranking 5), C pin (the key, the topics it links and
  its queue rows to 1; refused, named, when a pinned topic would put another
  open issue, lane or queue row at 1), then a read-back: the key is the only
  open priority 1 issue of the instance and its rows the only priority 1
  rows, or nothing commits. Role seats (001-003) are never written for their
  own sake. Backups (CSV) go to `/var/tmp/<run id>/` first. After the
  COMMIT, D tell: one spool note per live or paused lane agent (any box, role seats
  FYI), the dispatch lease holder and the orch, task
  `dispatch-unstuck-<KEY>`; the same inputs again resend only the failed
  ones. Ledger `<spool root>/dispatch/unstuck/ledger.tsv`: at most 3 open
  runs, a run closes when its key is done.
- **Rule it keeps**: S2 (DRY_RUN=0 on prd only on the owner's msg id, which
  every written row carries) and F13 (after the run every queued row at
  priority 2 or lower holds while the key's row places).
- **Measure**: the dry run's PLAN line and the read-back; the test
  `csi-spl-orc/src/bash/tests/spl-unstuck-the-queue.tst.sh` (real Postgres
  with the rdb migrations).
- **Undo**: `ENV=<env> UNSTUCK_RUN=<run id> UNSTUCK_OWNER_MSG=<owner msg id>
  DRY_RUN=0 ./run -a do_spl_unstuck_the_queue_undo` restores the rows that
  still carry the run's writer from its backup; refused while a later run
  is open (newest first).

#### 2.14.1 The priority triage shift (SPL-9556)

Owner HUM-10, t1 `e2be0424`, 2026-12-25 (msgs `2019b18e`, `1f19181b`):
"perform the shift by one which we did in the past", "we should be having a
shell action for that as well".

- **Today (before)**: 2.14 pins ONE issue and refuses when another stays at
  1. Its trial of 2026-12-25 11:06Z refused on the paused queue row
  `7dd0c9ef`: its discussion is archived at priority 1, the shift leaves
  archived discussions out and step A takes queued rows only.
- **Target**: `cd csi-spl-orc && ENV=<env> TRIAGE_KEEP_FILE=<keys, one per
  line> TRIAGE_OWNER_MSG=<owner msg id> ./run -a do_spl_priority_triage_shift`
  (`csi-spl-orc/src/bash/run/spl-priority-triage-shift.func.sh`, SQL
  `csi-spl-orc/src/sql/unstuck-the-queue/triage.sql`). In one transaction,
  all workspaces: the kept issues are at 1, every other open issue goes n+1
  once (5 stays 5, 0 stays 0). A discussion stays at 1 only when all its open
  issues are kept; a split one shifts and its kept issues get their own 1, so
  a new issue there takes 2. A waiting queue row ranks as its issue does,
  read as the hub reads it (own, brief, discussion), held by its `After:` or
  not, its discussion archived or not; an own 5 stays 5. Role seats and ci
  rows are untouched, no lane is paused.
- **Rule it keeps**: S2, as 2.14. An unknown, closed or doubled key refuses
  the run by name; DRY_RUN=0 needs the same keep list and the counts of a
  trial of the last 60 minutes; the read-back commits only when the open
  issues at 1 are the keep list and no waiting row of another issue ranks 1.
  Backups, the ledger, the limit of 3 open runs and the notes are 2.14's; the
  run stays open while one of its kept issues is.
- **Measure**: the trial's PLAN, LEVEL, SPLIT and RANK1 lines; the test
  `csi-spl-orc/src/bash/tests/spl-priority-triage-shift.tst.sh`.
- **Undo**: 2.14's undo action with the run id the run prints. It puts back
  every priority nobody changed since and names each one it left (LEFT).

### 2.15 F15: smaller lanes, docs and tests without R7, stacked lanes (SPL-8404)

Owner HUM-10, topic `83a983d9`: "Enforce micro-PRs behind feature flags ...
(under ~200 lines) ... Implement risk-based auto-merge ... Use stacked PRs".
Poll `b329b9dc`, owner answer msg `9743150a` (15:20:56Z): "A,B,C — A
diff-size cap per lane (~200 lines, split above it); Docs and tests land on
the deterministic gates alone, with no R7; Stacked lanes: a dependent lane
starts on its parent's unlanded branch". Ordered as rows, no measurement
first; the "today" lines below are what the tree and the log show, read
2026-12-18 on `origin/master` `a3bd56bac`.

#### 2.15.1 Row C (R20): a diff-size cap per lane

- **Today.**
  - No cap: `git grep -i -E 'diff.?size|DIFF_MAX|LINES_MAX|lane.?split'` over
    `orc/run/`, `iac/run/` and `orc/features/spawn-agents/scripts/` -> no hit.
    A lane's size is whatever its brief makes it.
  - Measured on `origin/master`, commits 2026-12-11T00Z..12-18T00Z, every
    path counted (added + deleted lines of `git log --numstat`, no
    exemption, so generated files and locales are in it): 539 commits, p50
    80 lines, p90 458, 148 over 200; grouped by the `SPL-<n>` key in the
    subject scope (a lane's change, roughly), 235 keys, p50 192, p90 884,
    115 over 200.
- **Target.**
  1. **The count.** The lane's change is `merge-base(origin/master,
     HEAD)..HEAD`; its size is the sum of added + deleted lines of
     `git diff --numstat` over that range, binary files 0.
  2. **Exempt paths** (counted and printed, never capped): files a generator
     writes and its test proves (the tpl-gen `*.tfvars` and rendered cnf
     twins, `pnpm-lock.yaml`, `go.sum`, the doctree exports that open with
     "Generated from qto doc"); the 18 non-English locale files when
     `en.json` changes by the same keys (only `en.json` counts); a new
     migration under `csi-spl-rdb/` (forward-only, S8: it cannot be split
     after it lands, so it is one unit); and moved files with no content
     change (`git diff -M`, 100 % similarity). The exempt list is one
     file, `orc/run/assets/spl-diff-cap/exempt.txt`, so a reviewer reads it
     in one place.
  3. **The cap.** `env.box.diff_cap.lines` in the cnf, 200 (the owner's
     "~200"). `do_spl_review_ready` (F6, R04) prints `diff-cap: <n> lines
     (<m> exempt) cap 200` in its `self-check:` line and refuses above it
     with `SPLIT: <n> > 200`, naming the files by size, largest first.
     Review-go refuses a review line on a change above the cap (a new rc)
     unless the brief carries `Diff-cap-ok: <owner msg id>` (one change the
     owner allows whole, checked the way `Owner-go:` is).
  4. **The split.** Above the cap the lane splits by what can land alone:
     the first part lands behind a flag or as unused code (the owner's
     "behind feature flags"), the next starts as a stacked lane on it (row
     E). The lane says so in its issue, one line per part.
- **Keeps.** S1 (every part is still reviewed; a smaller review is not a
  lighter one), S6 (the counter ships with a red control), S8 (a migration
  is one unit). Under F5 a smaller land is a smaller revert.
- **Measure.** R00: lines per lane change (p50, p90, the share over 200),
  rounds per change and FAIL share before / after (F12's query), review
  time ask -> verdict by size class (0-200, 201-500, 500+). Target: the
  share over 200 from 115 / 235 keys toward 0 outside `Diff-cap-ok`.
- **Test (RED first).** `orc/tests/spl-diff-cap.tst.sh` (new): a fixture
  repo with a 199-line change passes, a 201-line change refuses `SPLIT`; a
  change of 150 code lines plus a 2,000-line `pnpm-lock.yaml` and 18
  locale files passes; RED controls: a hand-edited `*.tfvars` with no
  tpl-gen twin counts; a renamed file with one changed line counts that
  line; a 201-line change with `Diff-cap-ok:` naming no owner message is
  refused.
- **Undo.** `env.box.diff_cap.lines: 0` (off): the self-check prints the
  count and refuses nothing; review-go skips the new rc.
- **Open questions for the owner.**
  1. Do tests and docs count toward the 200, or only code (a change and its
     test often double the lines; counting only code keeps tests cheap to
     write)?
  2. Is 200 a hard refusal, or a warning up to a second cap (e.g. 400) and a
     refusal above it?
  3. A spec (this file is over 1,700 lines) or a new feature with no flag: does a
     spec count at all, and is `Diff-cap-ok:` the right way out?

#### 2.15.2 Row D (R21): docs and tests land on the deterministic gates alone

- **Today.**
  - Every change needs a cross-vendor R7 PASS before the land (S1), except
    a docs-only change: it lands first and gets its R7 within 1 h
    (`rounds-rulebook.md` 2.7.3), and with cnf
    `env.box.review_depth.docs_only: short` a short docs check seat instead
    of the R7 seat for `*.md` on the docs allow-list
    ([review-depth-by-type](review-depth-by-type.md), F12 / SPL-8334, poll
    `f60b3046`). A tests-only change has no exception.
  - Measured there (2026-12-10..12-17, n=134 verdicts): docs-only 10 (6 PASS,
    4 FAIL, all 4 FAILs on spec files and design findings); tests-only 6 (6
    PASS, ask -> verdict p50 27 min, p90 118 min).
  - The deterministic gates a land already runs: the land gate's `hygiene`,
    `owner-orders`, `commit-links`, `lint-mdlinks` on touched `*.md`, the
    touched module suites (F1), and CI wf 10 after the push.
- **Target.**
  1. **"Docs"** is the docs allow-list of review-depth-by-type section 2
     item 2, as it is: regular `*.md` under `csi-spl-doc/` but not its
     `specs/` or `src/`, or a `README.md`; never a `tests`, `fixtures`,
     `skills`, `claude-md` or `rules` segment, a dot-dir, or an agent
     instructions name. Specs keep their R7: they carry the design, and
     every docs-only FAIL measured was on a spec.
  2. **"Tests"** is, by path: `*_test.go`, `*.tst.sh`, `test-*.sh`,
     `*.test.mjs`, `*.test.ts`, `*.spec.ts`, `*.proof.mjs`, and files under
     a `tests/` or `testdata/` segment. Never a test of a high-risk path
     (F12, the `high` and `pair` lists of `risk-tiers.yaml`, spec 208
     section 3.3): its tests are the guard of that path and keep the R7
     (one reviewer, not F12's pair). Never a baseline or ratchet file
     (`*-baseline*`, `*-keep*.json`, `go-coverage-floor.txt`, the
     clean-code lists): raising one loosens a gate.
  3. **The rule.** A change set whose every path is docs or tests (as
     above) lands on the deterministic gates alone: no R7 before or after,
     no short seat. Review-go GOs it on the land gate's PASS plus two
     checks in code: no test file deleted and no fewer assertions than
     before in a changed test file (a count of `t.Error|t.Fatal|assert|expect|ok -|not ok|fail ` lines per file, base vs head); a test
     change that drops one keeps the R7. A mixed change set (docs or tests
     plus any other path) keeps today's path.
  4. **Interaction with F12.** The review-depth switch stays for the
     post-land short seat of `*.md` off this rule's list; F12's standing
     seats and pair are untouched for everything else.
- **Keeps.** S1 is narrowed by the owner's order to "no unreviewed code":
  docs and tests on this list run no product code on master; S2 (the
  `owner-orders` part still reads every diff, and the owner-go rule of
  section 2.19 still reads its files and its brief); S3 (`hygiene`, gitleaks); S6 (a test that drops an
  assertion is not on this path). A test file runs on the CI runner, so
  the self-hosted runner's rule set is unchanged by it (wf 10 runs every
  push the same).
- **Measure.** R00: docs / tests changes landed per week, push -> land time
  for them (before: the R7 round, p50 27 min tests-only), and red episodes
  caused by a docs or tests change (must stay at today's count; F5 reverts
  them).
- **Test (RED first).** `orc/tests/spl-review-go.tst.sh`, new cases: a
  tests-only change (`*_test.go`, `*.tst.sh`) GOs on the land-gate PASS with
  no review line; RED controls: a test under `internal/store/` waits for
  the R7; a deleted test file waits; a `.tst.sh` with one `fail` line fewer
  waits; a `*-baseline.txt` change waits; a docs + `.sh` change waits; a
  spec file waits.
- **Undo.** cnf `env.box.review_depth.docs_tests_no_r7: false`: every docs
  and tests change takes today's path (the review-depth switch then rules
  `*.md` as before).
- **Open questions for the owner.**
  1. Specs: keep their R7 (proposed: the measured docs-only FAILs were all
     on specs), or land them on the gates too?
  2. Should a test of a high-risk path keep its R7 (proposed), or go with
     the others?
  3. The assertion count is a crude guard: is a test change that removes an
     assertion and adds another (same count) acceptable without a review?

#### 2.15.3 Row E (R22): stacked lanes

- **Today.**
  - A dependent row waits: a brief with `After: <issue key | row slug>`
    is held by the placer until the prerequisite has landed on
    `origin/master` (`orc/run/spl-spawn-after.func.sh:5-7`); a slug whose
    lane pushed `review/<slug>` counts as landed only when every commit of
    that branch has its twin on trunk (`:28-37`).
  - Every lane's worktree starts on trunk:
    `git worktree add -b "$BRANCH" "$WORKTREE_DIR" "origin/${DEFBRANCH}"`
    (`orc/features/spawn-agents/scripts/spawn-core.inc.sh:321`).
  - So a dependent lane starts after its parent's review, GO and land; it
    cannot overlap with any of them.
- **Target.**
  1. **Start.** A brief line `Stack-On: <row slug>` (instead of `After:`)
     places the row as soon as its parent's lane has pushed
     `review/<parent slug>` with a self-check PASS (`do_spl_review_ready`);
     its worktree starts on that branch's head, not on trunk, and its brief
     names the parent head sha it started on.
  2. **Review.** The child's R7 reads only its own commits:
     `review/<parent slug>..review/<child slug>`; the brief names that
     range, and the reviewer never re-reviews the parent's commits.
  3. **Land order.** The child lands only after its parent is on master
     (the push worker refuses a child whose parent's patch-ids are not on
     trunk: the S1 check of F3's train reads the same). Under F3 a stack
     goes into one train, parent first; a red parent sends back the whole
     stack.
  4. **The parent moves.** When the parent's review branch is sent back and
     amended, or rebased onto a moved trunk: the child is told (spool note,
     kind `note`, `PARENT-MOVED <old sha> <new sha>`) and rebases its own
     commits with `git rebase --onto <new parent head> <old parent head>`;
     a conflict is a blocker to the child, as any rebase conflict is today.
     A child review PASS on the old parent head stays valid when its own
     patch-ids are unchanged after the rebase (F12's re-review rule: the fix
     only); else it is reviewed again.
  5. **The parent ends.** A parent that is dropped (`diss`) ends its
     stack: each child is told and either rebases onto trunk (its brief
     says it can stand alone) or ends too. Depth: at most 2 children on one
     parent chain, so a send-back moves at most 2 lanes.
- **Keeps.** S1 (each commit is reviewed once, by its own lane's R7; the
  land order keeps an unreviewed parent off master), S5 (the `--onto`
  rebase is the child's own branch; nothing force-pushes master), S7 (a
  child records its files like any lane; its parent's files are in its
  base, not its change).
- **Measure.** R00: for stacked rows, parent push -> child start, and child
  start -> child land, against `After:` rows of the same week (place ->
  land); rebases forced by a parent move per stack.
- **Test (RED first).** `orc/tests/spl-spawn-stack.tst.sh` (new): a fixture
  origin with `review/p` and a `Stack-On: p` row: the row is placed and its
  worktree head is `review/p`'s; the child brief's review range is
  `review/p..review/c`; RED controls: the child's land is refused while
  `review/p` is not on trunk; after `review/p` is amended, the
  `PARENT-MOVED` note goes out and the rebase keeps only the child's own
  commits; a third level of stack is refused.
- **Undo.** cnf `env.box.spawn.stack_on: false`: a `Stack-On:` line is read
  as `After:` (wait for the land), as today.
- **Open questions for the owner.**
  1. Start on the parent's self-check PASS (proposed), or only on its R7
     PASS (fewer rebases, later start)?
  2. The depth cap of 2: right, or 1 (parent and one child) at first?

### 2.16 F16: contract tests, WUI canary, SLO rollback (SPL-8404)

Owner HUM-10, topic `d3ad74f8`: "Swap heavy E2E tests for contract tests
... keep only a minimal smoke suite in the critical path. Shift verification
to progressive delivery ... canary rollouts ... automated rollback triggers
tied to real-time error rates and latency SLOs". Poll `505a1752`, owner
answer msg `d8d8194c`: "A,B,C — API contract tests between the WUI and the
hub, and the browser e2e cut to a smoke set in the critical path; A canary
for the WUI too (a Firebase Hosting preview channel, then promote); A
rollback trigger on latency and error SLOs after the canary window". Read
2026-12-18 on `origin/master` `a3bd56bac`.

#### 2.16.1 Row F (R23): WUI-hub contract tests, browser e2e cut to a smoke set

- **Today.**
  - The hub publishes `csi-spl-api/src/go/spool-hub-api/internal/hub/openapi.json`
    (376 paths, 484 operations, 184 of them with a response body schema);
    `openapi_routes_test.go` proves every `/v1` route has exactly one
    operation and every operation a route (spec 104). Nothing checks the
    WUI against it: `git grep -l -w pact` -> none, and the WUI's
    in-browser mock tenant (`csi-spl-wui/src/utils/spool-client-mock.mjs`
    and the other `*-mock.mjs`) answers what the e2e tests read, with no
    check that it answers what the hub answers.
  - Browser e2e: `csi-spl-wui/tests/e2e` holds 492 `*.test.mjs` and 148
    `*.proof.mjs`, all on the mock tenant (`NUXT_PUBLIC_USE_MOCK: "1"`,
    `10_ci-quality.yml:830`). In the critical path today: the land gate's
    `wui-e2e` part (mapped files, at most `PRE_PUSH_E2E_MAX` 35 and
    `PRE_PUSH_E2E_BUDGET` 240 CI seconds, `iac/run/check-pre-push-e2e.func.sh:44-45`),
    then wf 10's mapped shards on a push and the whole suite on 8 shards
    on the 3-hourly run (`10_ci-quality.yml:866-886`). The WUI deploy
    (wf 30) waits only for its unit tests + typecheck (`30_wui-build-deploy.yml:356`),
    not for e2e.
- **Target.**
  1. **Contract tests, both sides of one file.** `openapi.json` is the
     contract. Hub side: a Go test runs each operation that has a
     response schema against the test hub and validates the body (status
     and schema); an operation the WUI calls must have one. WUI side: a
     unit test lists every hub call of `spool-client.mjs` (method + path
     template) and fails on one that is not an operation of `openapi.json`,
     and validates every mock-tenant answer for that call against its
     response schema, so the mock the e2e tests drive cannot drift from the
     hub. Both run in the module suites (F1), seconds, no browser.
  2. **A smoke set.** `csi-spl-wui/tests/e2e/smoke.txt` lists at most 15
     files: sign-in, workspace load, post and read a message, open a topic,
     the phone layout, no console errors, no horizontal scroll at 360 px
     (the flows that only a browser shows). Only those run in the land gate
     and in wf 10's push run; the rest of the e2e suite runs on the
     3-hourly full run and on a WUI change's own self-check (its mapped
     files), off the land path. A red there is F5's, as today.
  3. **Measured cut**: e2e files on the land path from up to 35 per push to
     at most 15, the same 15 every time.
- **Keeps.** S6 (each contract test ships with a red control); the
  CLAUDE.md cheap-gate row "anything the browser renders: test:e2e" stays
  for the lane's own self-check (its mapped files) before the review; the
  `e2e-no-swallowed-waits` rules hold for the smoke files; F5 bounds a red
  only the full run sees.
- **Measure.** R00: land-gate `wui-e2e` part seconds per push (p50, p90),
  wf 10 e2e shard minutes per push, reds first seen by the 3-hourly run
  and not by the smoke set (target: no rise in red hours, F5), contract
  test count against operations the WUI calls (target: all).
- **Test (RED first).** `csi-spl-wui/tests/unit/hub-contract.test.mjs`
  (new) and `internal/hub/openapi_contract_test.go` (new); RED controls: a
  WUI call to a path not in `openapi.json` fails; a mock answer with a
  field renamed fails the schema; a hub handler that drops a required field
  fails the Go side. `iac/tests/ci-wui-e2e-plan.tst.sh`: a push run selects
  only `smoke.txt` files; RED: a non-smoke file on the land path.
- **Undo.** cnf `env.prepush.wui_e2e_smoke_only: false`: the land gate and
  wf 10's push run map e2e files as today; the contract tests stay (they
  only add).
- **Open questions for the owner.**
  1. 300 of 484 operations have no response schema: write schemas for the
     calls the WUI makes first (proposed), or for all?
  2. Who keeps `smoke.txt`: the owner's list, or the 15 files that caught
     the most reds in R00's history?
  3. Pact-style consumer contracts (a broker, versioned) or the one
     `openapi.json` both sides test against (proposed: no new tool)?

#### 2.16.2 Row G (R24): a WUI canary on a Firebase Hosting preview channel

- **Today.** wf 30 deploys the WUI straight to the live site:
  `firebase-tools deploy --only hosting` (`30_wui-build-deploy.yml:586-594`),
  dev and prd as two legs of one matrix that run side by side
  (`fail-fast: false`, `:204`; no `max-parallel`), then probes that
  `build.json` names the deployed commit and `/` answers 200. No preview
  channel is used: `git grep -i 'hosting:channel'` -> none. A bad bundle is
  served to every user at once; going back is a new deploy of the old
  commit.
- **Target.**
  1. **Preview first.** Each env deploys the bundle to a preview channel
     (`firebase hosting:channel:deploy canary-<sha8> --expires 1d`), which
     gets its own URL and serves no user.
  2. **The window.** On the preview URL: the probes of today (`build.json`
     commit, `/` 200), the smoke set of row F run against it with a real
     hub (not the mock), and a console-error check, for
     `env.wui.canary.minutes` (proposed 5).
  3. **Promote.** All green: `firebase hosting:clone <site>:canary-<sha8>
     <site>:live` (the same files, no rebuild), then today's live probes.
     A red: the live site is untouched, the leg fails, the channel expires.
  4. **Dev before prd.** prd's leg waits for dev's promote (S4), which today
     runs side by side.
- **Keeps.** S4 (dev leads prd, now in order); S2 (the deploy SA and its
  roles are unchanged; a channel is a Hosting deploy the same SA may make;
  the terraform side, if any, is the owner's go); "done means deployed on
  dev and prd" (`do_check_deploy_lag` reads live, which moves only on the
  promote).
- **Measure.** R00 / `do_check_deploy_lag`: push -> live time per env
  (before / after: the window adds minutes), bad WUI deploys stopped at the
  canary (count), and rollback deploys of the WUI per month (target down).
- **Test (RED first).** `orc/tests/wui-canary-flow.tst.sh` (new) on a
  stubbed `firebase-tools`: a green window calls `hosting:clone` once and
  only after the probes; RED controls: a red probe on the channel still
  clones; prd clones before dev's promote; a stale `build.json` on the
  channel passes.
- **Undo.** cnf `env.wui.canary.enabled: false`: wf 30 deploys to live as
  today.
- **Open questions for the owner.**
  1. Smoke on the preview channel against the real dev / prd hub: it writes
     a message there; a test workspace per env (proposed), or read-only
     smoke only?
  2. A share of live traffic (a true canary) needs the load balancer in
     front of Hosting; the preview channel serves no user. Is
     preview-then-promote enough (proposed), or is a traffic split wanted?

#### 2.16.3 Row H (R25): rollback on latency and error SLOs after the canary window

- **Today.**
  - The hub rolls through a canary (SPL-2249) on dev and on prd (cnf
    `env.hub.cloud_run.canary.enabled: true` in `prd.env.yaml:337-339`;
    defaults `all.env.yaml:485-508`: 10 %, window 3..10 min, 7 probes, 5xx
    gate `max_5xx` 3 and `max_5xx_pct` 1). `do_canary_hub_deploy`
    (`orc/run/canary-hub-deploy.func.sh`) judges 5xx and the WebSocket
    upgrades of the new revision during the window only, no latency; on
    pass it moves traffic `--to-latest` (`:159`) and nothing watches the
    revision after that.
  - The 070 alert policies (`csi-spl-iac/src/terraform/070-gcp-monitoring/05-policies.tf`:
    uptime, 429, 5xx rate `:92`, error logs, memory, instances) notify; none
    rolls back. Cloud Run's `request_latencies` carry no path (`:285`).
- **Target.**
  1. **The SLOs.** cnf `env.hub.cloud_run.slo`: error rate (5xx share of
     requests, proposed < 1 % over 5 min) and latency (p95 of
     `request_latencies`, proposed < the previous revision's p95 x 1.5 and
     < 2 s, WebSocket upgrades excluded: a WS is one request for its whole
     life).
  2. **The watch.** After the promote, `do_canary_hub_deploy` hands over to
     a watch for `env.hub.cloud_run.slo.watch_minutes` (proposed 30): every
     minute it reads the new revision's Monitoring series and compares
     them with the SLOs and with the old revision's last hour.
  3. **The trigger.** A breach for 2 reads in a row pins the previous
     revision at 100 % (`CANARY_CMD=rollback` does this today for a split),
     logs `SLO-ROLLBACK <rev> <metric> <value>`, and tells the orchestrator
     and the holder (spool note): F5's red rule takes it from there (fix
     forward or revert the commit). A rollback across a migration is
     refused (S8): the watch only alerts there.
  4. **The WUI.** Row G's promote is the WUI's window; its rollback is a
     `hosting:clone` of the previous live version, on the same trigger read
     from the hub's error rate for WUI routes (open question 2).
- **Keeps.** S2: a rollback to the previous revision is the deploy's own
  undo, already done by `CANARY_CMD=rollback` without an owner go; it never
  applies terraform or changes IAM. S4 (dev first: the watch runs on dev
  before prd's roll starts); S8 (no rollback over a migration).
- **Measure.** R00: SLO breaches per week, rollbacks fired, time from
  breach to rollback (target < 3 min), false rollbacks (rollback with no
  fix commit after, target 0), red hours on prd.
- **Test (RED first).** `orc/tests/canary-hub-deploy.tst.sh`, new cases on
  stubbed Monitoring reads: a p95 above the SLO for 2 reads pins the old
  revision; RED controls: one bad read rolls back (must not); a breach after
  `watch_minutes` rolls back (must not); a rollback across a migration
  fires (must not).
- **Undo.** cnf `env.hub.cloud_run.slo.watch_minutes: 0`: the canary ends at
  the promote, as today.
- **Open questions for the owner.**
  1. The thresholds (1 % 5xx, p95 x 1.5 and 2 s, 30 min watch) are
     proposals: the owner's numbers?
  2. The WUI has no server-side metric of its own on Hosting: roll it back
     on the hub's error rate, on client error reports, or keep the WUI to
     row G's pre-promote window only?

### 2.17 F17: every PASS + GO gets its lander without a hand step (SPL-8655)

Owner HUM-10, t1 b3bde931, msg 95ae7945: "One of them must be addressed.
Create separate issues" (finding 1 of c-003's post c2b01458). Order 67117faf
says the land train lands a PASS + GO, but the author has exited by the GO
(READY, then `/exit-clean`), and until now no lander row existed until a
dispatcher wrote a `*-land.md` brief and queued it by hand.

- **Today (measured).** This box's spool, 2026-12-18 12:45Z..2026-12-20
  12:45Z: n = 9 `GO <sha>` task messages to this box's authors (the holder's
  own `automation.log` is on its box, not read here). 0 of them have a
  lander brief naming the sha under `spawn-remote/briefs/` here. The
  issues of 5 of the 9 GOs have a commit on master since 2026-12-18; 2 of
  those are post-land reviews, whose commit is older than the GO. The
  issues of the other 4 had none 3.5..5.6 h after their GO.
  SPL-8608: GO 2026-12-19 22:15Z, landed 2026-12-20 08:38Z, about 10.4 h.
- **Target.** A GO that `do_spl_review_go` sends queues exactly ONE lander
  row in the same tick. Nobody queues it by hand.
- **The rule (code: `csi-spl-orc/src/bash/run/spl-review-go-lander.func.sh`,
  called by `_spl_review_go_one` after a GO send that returned 0).** The
  brief `<holder>-spl<n>-land-<sha 8>.md` under `dispatch/briefs` is made
  from the author brief and the review: the Issue, Epic, Spec, Class,
  Priority and Topic lines; the branch, head sha, merge base,
  commit count, stable patch-id and files; the reviewer, the review msg and
  the GO line. It has the hand lander's steps: land exactly the sha or a
  pure rebase. Then an ask (`do_spl_ask_put`, id uuid5 of the sha) is put
  and queued (`do_spl_spawn_enqueue`, `claude:<slug>`, the author's class),
  and a `LANDER <ts> <review msg> <task> <author> <sha> <issue> <patch-id>
  <slug> <ask>` row goes into `automation.log`, with one note to the holder.
  The placer then applies PRIO-01 first and alone, cordon, STOP, `After:`
  and its bands as for any row. This path never sets or skips them.
- **The lander waits for a RELEASE (SPL-9461).** Right under its title the
  brief says LAND FREEZE: no push to master before a RELEASE message from the
  current dispatch lease holder; the brief and the GO are not a RELEASE. The
  lander rebases and tests, sends the holder one `PREPARED` line (new head,
  base, patch-id equal yes/no, tests) and waits. On the RELEASE it fetches,
  rebases again if master moved, re-checks the patch-id and lands. Before,
  the brief went straight to the push (2026-12-24, n = 1: a lander started a
  master push out of turn, stopped before the git push). The brief says it;
  no code blocks the push.
- **The lander's branch (SPL-9654).** The brief names a LOCAL branch
  `<your-id>-spl<n>-land`: the pre-push hook reads who pushes from the start
  of the local name (`dga_who`). A local `review/<your-id>-...` was read as
  the box user and refused at the end of the whole gate (2026-12-26, 4
  landers, one round each). `review/<your-id>-spl<n>-land` is only the remote
  name, for a head pushed for comparison.
- **The lander's discussion (SPL-8939).** The brief's `Discussion:` line
  and the ask's `ASK_DISCUSSION` are the first of: the author brief's
  `Discussion:`, the reviewer brief's `Discussion:` or `Ask-Topic:`, the
  review task when it is a bare uuid. The ask's topic `<task>-land` names no
  hub topic, so without one the enqueue refuses the lander "no discussion"
  (n = 4, 2026-12-21..22: SPL-8893, SPL-8896, SPL-8898, SPL-8931, each
  queued by hand). None of the three: a `LANDER HOLD` naming the author
  brief and the `Discussion: <uuid>` line to add, nothing queued.
- **No duplicate land.** Nothing is queued, and one `action=lander-skip
  why=<reason>` row is written, when one of these holds:
  - the sha's commits are on origin/master (an ancestor, or each by
    patch-id or subject and files);
  - a LANDER row names the sha or its patch-id (one lander per patch-id);
  - a LANDER row of the same issue names a sha not yet on master, its
    lander waits or runs (SPL-10046, below) and it lands the same change
    (SPL-10392, below);
  - a lander brief of the issue (`*spl<n>-land.md` or `*spl<n>-land-*.md`,
    a hand-written one too; what counts as one: section 2.18) names the sha,
    or a sha not on master whose lander waits or runs and lands the same
    change.
  A lander waits or runs while its ask is not done, declined or dead, or its
  lane is live in the lane map; when neither can tell, nothing is queued and
  the row says `why=lander-state-unread:<sha or brief>` (SPL-10046: one dead
  row of SPL-9355 held back 21 later landings, 2026-12-24..29).
- **One lander for each change, side by side (SPL-10392).** A live lander
  of the issue holds the new one back only when it lands the SAME change:
  the same review task (the LANDER row's 4th field, the brief's
  `Task: <task>-land` line), a task that cannot be read, or another task
  whose change is the same by its branch (the brief's `Branch` line), its
  patch-id or its set of files (a takeover filed under a new task), or whose
  files cannot be read; the why then ends in the reason
  (`live-lander-row:<sha>:same-files`, `:same-branch`, `:same-patch-id`,
  `:task-unread`, `:files-unread`). Another change of the issue gets its own
  lander at once, its lander's state is not read; two changes that share only
  some files both start and the second meets the conflict, as before. Why:
  the hold dates from SPL-8655, when landers of an issue went one at a time;
  since SPL-9780 they land side by side. The holder's `automation.log`,
  2026-12-21..2027-01-02T00:07Z: of 76 `live-lander-row` skips 74 were of
  another review task and 2 of the same one; of 45 `lander-brief` skips 26
  were another task on another sha, 14 named the same sha, 5 named no task.
  A lander queued by hand writes no row; its brief counts as above.
- **Holds.** An author brief with no `Issue:` or `Class:` line, no
  discussion (above), a sha that
  is no commit here, or a failed put or enqueue: one `LANDER HOLD` note to
  the holder and an `action=lander-failed` row. The GO is never undone or
  sent again.
- **Not the land queue.** The lander lands through `do_spl_push_master`, as a
  hand lander does. It never writes a `GO <sha>` message or a PASS row for
  `do_spl_land_queue`.
- **Measure.** `grep -c '^LANDER ' automation.log` against the PASS rows of
  the same window, and the hours from a PASS row to its LANDER row (target:
  the same tick).
- **Test.** `csi-spl-orc/src/bash/tests/spl-review-go-lander.tst.sh`: a
  PASS + GO with no lander row gives 1 row; a rerun gives 0; a live lander,
  a hand brief, a landed sha, a relanded patch or the same patch-id on a
  second branch gives 0. Red on origin/master. Section 18: a live lander of another task and other
  files gives 1 (red before SPL-10392); the same task, an unread task, the
  same branch, patch-id or files give 0. Section 19 counts the reads of master.
- **One read of master for each check (SPL-10397).** One lander check reads
  the newest 500 commits of master once, into a temp file it removes at its
  end, and asks each landed sha once. Before, each earlier landing of the issue
  read them again: 107 s for the 53 landing briefs of SPL-10288, 8 s now.
- **Undo.** `REVIEW_GO_LANDER=0` in the review-go cron's env: GOs are sent
  as before and no lander is queued.

### 2.18 F18: an approved change is never forgotten (SPL-9514)

Owner HUM-10, t1 587aedf5, msgs 9fd0d036 ("What whent wrong how to fix the
process. And Land it") and 33899413 ("This is prio 1"). The case is SPL-8528:
its same-vendor PASS was held (rc 2), the owner allowed the landing, and the GO
went by hand on 2026-12-19 to an author told to exit 1 h 42 min before. No
lander was queued and no check looked, for 6 days.

- **A GO by hand goes through the same action.** `DRY_RUN=0
  REVIEW_GO_MSG=<review message file> REVIEW_GO_HAND="<why>" ./run -a
  do_spl_review_go` writes the PASS row, a `review-go <msg> action=hand
  sha=<sha> owner_msg=<id|-> why=<why>` row and queues the lander of section
  2.17. `REVIEW_GO_OWNER_MSG=<uuid>`, a HUM-<n> message on this box, is needed
  for a same-vendor review and a change in owner-go scope (section 2.19). Never waived: a FAIL, an open
  W, a standing FAIL of the sha, a reviewed branch that no longer ends at the
  sha on origin, and another review seat of the sha whose PASS is missing or
  whose FAIL is in the holder's spool: the same check as on every PASS (rc
  10), which names the seat and logs this half's `WAIT` row, so the other
  half's GO counts it.
- **A GO goes only to a live seat.** When the lane map answers and has no live
  row of the author on its box, no GO is sent: the PASS row is written and the
  lander's brief carries the GO and says so. The map unread, or
  `REVIEW_GO_LANDER=0`: the GO is sent as before.
- **What counts as a lander brief** (section 2.17, "No duplicate land"): its
  name ends in `-land.md` or has `-land-` right after the issue key, its
  first heading or its slug (`-land[-<sha 8>]`) says LAND, and it names a head;
  never a `-reviewer` brief. SPL-9450's GO got no lander on 2026-12-25 because
  its review brief is named `c003-spl9450-land-train-any-box-reviewer.md`. A
  word after the key that only starts with land (`-lander-`, `-landing`) is
  none (SPL-9482: on 2026-12-24 `c002-spl9461-lander-release-line-reviewer.md`
  held back SPL-9461's lander).
- **The check** (`csi-spl-orc/src/bash/run/spl-review-go-lost.func.sh`) runs on
  the review-go tick, at most once in 15 minutes, no cron of its own. It reads
  every PASS row, and every `GO <sha>` message in the role seats' outboxes on
  this machine, 2 hours to 14 days old. A change is lost when it is not on
  origin/master (an ancestor, or each commit by patch-id or by subject and
  files), has no later FAIL and no newer GO with the same commits, and its
  issue has no live lane and no waiting row of the spawn queue or the land
  queue. A row parked outside the queue, a `LANDER` row and a lander brief
  cover nothing: their lander may be gone.
- **What must not land gets no lander.** The issue is not open on the hub
  (done, diss or archived) or is `onhold`; the lander's newest ask is paused or
  waits on the owner, or its topic is paused: one INFO line, no note, looked at
  again on the next check, so a resumed one is queued then. The lander's newest
  ask was declined, or another sha of the issue got a FAIL after this GO and no
  GO of its own since (a commit git no longer has counts by its review task):
  the holder is told, nothing is queued.
- **What it does.** It queues the lander once (a second one gets the slug
  suffix `-again`), tells the holder and writes `LOST <ts> <msg> <task>
  <author> <sha> <issue> <queued|told>`. Still lost 24 hours later: the holder
  is told again, nothing is queued. Only told: master has the commit subjects
  with other files, or later commits of the issue (a reworked land?), or no
  origin branch ends at the sha. GOs whose commit git no longer has cannot be
  compared: one note names them all, once. At most 3 changes a check, the
  oldest first, so the first run floods nobody.
- **Cost.** One read each of the log, the outboxes, master's log and origin's
  refs per check; the lane map, the asks (the spawn queue is part of them),
  the open issues, the topics' pause and the land queue are read once each, and
  only when something is lost. One of them, or origin's refs, unread: nothing
  is queued or recorded, one WARN, the next check tries again.
- **Limits.** An approval that left neither a PASS row nor a `GO <sha>` message
  on this machine is not seen: give it with `REVIEW_GO_HAND`. The rows of a
  machine are read while it holds the dispatch lease. The hub keeps a declined
  ask for a week: an older decline is not seen, unless its `LOST` row is here.
- **Look at it.** `REVIEW_GO_REPORT=lost ./run -a do_spl_review_go` prints the
  list (`PLAN LOST`) from this machine's records; it writes, sends and queues
  nothing and needs no lease.
- **Test.** `csi-spl-orc/src/bash/tests/spl-review-go-lost.tst.sh` (case 1 is
  SPL-8528's state of 2026-12-23) and case 13 of `spl-review-go-lander.tst.sh`.
- **Undo.** `REVIEW_GO_LOST=0` in the review-go cron's env stops the check.

### 2.19 F19: the owner's go is asked by the files, not by a word (SPL-9744)

Owner HUM-10, 2026-12-27, t1 d51bae23, msg 4e58b74e, answer A on form
a099cd1c: "By the files that were changed (terraform, access rights, keys)
and by an explicit line in the job; single words no longer stop it".

- **Before.** The automatic GO held a change (rc 4) when its author brief
  had one of ten words outside quoted or forbidden text: apply,
  `DRY_RUN=0`, `ENV=prd`, IAM, billing and five more. The word said nothing
  about the change: a brief that says "do not apply" in a new way was held, a
  terraform change with a brief that has none of the words was not.
- **Measured** (one box's `dispatch/automation.log`, 2026-11-01T18:29Z to
  2026-12-27T23:39Z, read only): 252 holds of this kind on 221 distinct shas.
  The files of 217 could be read (4 are no longer on the git host). The rule
  below holds 16 of the 217 and lets 201 through. Since 2026-12-20: 81 holds,
  57 shas, 3 of them held by the new rule, 1 not readable. The words behind
  the holds were most often apply (119 of 259), `DRY_RUN=0` (62) and
  `ENV=prd` (41).
- **Rule.** `_spl_review_go_owner_go` in
  `csi-spl-orc/src/bash/run/spl-review-go.func.sh`, one function for the
  review PASS, the docs-only request, the revert request, the GO by hand and
  the red watcher's revert branch. A change needs the owner's go when
  1. a file of the reviewed range, merge-base(origin/master, sha)..sha, is on
     the path list, any case, both sides of a rename; or
  2. its author brief has a line `Needs-owner-go: <why>` (also as a list
     item, bold, or in a code fence).

  No other word of the brief counts. The hold names the file or the line. A
  GO whose brief has one of the old words logs one WARN naming them, in the
  log of the run, and goes out (SPL-10218, owner msg e5a70a0a).
- **Released** only by a line `Owner-go: <msg id>` in the brief that names a
  message from HUM-<n> on this box, as before.
- **Fails closed.** A range, a path list or a `yq` that cannot be read holds
  the change and says which.
- **The path list** is data: `env.box.review_go.owner_go_paths` in
  `csi-spl-cnf/csi-spl/all.env.yaml`, one glob per line, checked by the
  conf-validator (`EnvModels/review_go.py`: not empty, no glob the check
  cannot read). It names the terraform steps, templates and rendered tfvars;
  the actions that create a project, a service account, a grant or a
  repository rule, and the database roles; the actions and scripts that make,
  copy, rotate or store a key, a secret or a login. Of the `*-seed` actions it
  holds only those (SPL-9912, owner HUM-10, msg 10d04332): every
  `*secret*-seed` and `*key*-seed` by name, and `spl-release-note-bans-seed`,
  which writes a Secret Manager slot, by its path; a seed of test data or
  contacts is free. A new seed that stores a key or a secret under a name that
  says neither adds its own line. A test fails when a glob
  names no file, so a renamed action takes its line with it. The list read is
  that of the checkout the review-go cron runs from, never the reviewed
  branch's.
- **Not on the list**, because landing the file changes no right and no
  infrastructure: the runners of terraform and of the provisioning (running
  them needs the owner's go, section 1 S2), read-only audits, workflows,
  migrations, and the hub's own sign-in code, which the risk tiers grade
  `high` (section 2.12).
- **Limits.** This is only about who sends the GO of a commit; nothing about
  running an apply changes. A change of the list itself is not held by the
  list: its author writes `Needs-owner-go:`.
- **Undo.** Revert the commit; the cnf list alone holds nothing.
- **Test.** Case 4 of `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`, cases
  21 to 24b of `csi-spl-iac/src/bash/tests/report-ci-red-note.tst.sh`,
  `csi-spl-cnf/src/python/conf-validator/tests/test_review_go.py`.

## 3. Interactions

1. **F1 x F6.** F1's "quick tests before review" and F6's "full module suite
   of every touched module" are one rule: before the review the lane runs its
   touched modules' whole suites (that is the quick part: only its modules,
   no slow tier, no untouched part); the full gate (every touched part, lint
   scanners, cross-module tests, tier `auto`) runs once at the land. F6 runs
   its suites as gate parts so the land gate re-uses their verdicts when the
   part's paths did not move (F1 3). Row R04 comes after R01 for that reason.
2. **F2 keeps the owner's holds.** The owner-go scope (rc 4), the review line
   check (rc 8, now run on the reviewer's own box when it is the other one,
   never skipped), the cross-vendor rule (rc 2) and the moved-branch check
   (rc 5) stay holds. F2 removes only the hand step of checking on the other
   box. The analysis's "a PASS with a W" becomes rc 13.
3. **F2 x F3.** A GO no longer starts a dispatcher's READY / SLOT exchange:
   the lane's push enqueues, the train lands it. The runbook's land-turn
   hand steps are retired by row R11's doc change (in `runbook-orchestrator.md`, where its trap row `:444` lives).
4. **F3 x F5.** A red train never reaches master (the gate on the top runs
   first); it splits by bisection and only the culprit goes back. A red
   master (from a CI-only part or a flake) is F5's: its fix or revert rides
   at the front of the next train, and while master is red the train lands
   only that fix / revert and changes that touch none of the red job's paths
   (so lanes do not land onto an unknown base).
5. **F3 x F1.** One train = one land gate for N lanes; F1's "never again on
   a passed change" holds per part: a lane bisected out and re-queued re-runs
   only the parts its new base moved.
6. **F4 x F1 x F3.** F4 adds building lanes, which adds gate load; F1 and F3
   take it away. F4 is ordered after F1 (the brief) and its box-side row
   starts only when report R00 shows the slot wait down.
7. **F4 x S7.** A `waiting` *state* would drop the lane from `--state live`
   reads and from collision control; hence a `phase` column with the state
   kept `live`.
8. **F7 x S3.** The issue line is visible to the workspace; the scrub and the
   first-line rule keep secrets and long bodies out.
9. **F3 x Rule 2.** ACCEPTED reads each lane's `pushes.log`
   (`spl-accepted-close.func.sh:242-251`); the train writes the per-lane range
   there, so Rule 2 changes only in reading a range that also holds other
   lanes' commits (it already matches by patch-id).

## 3a. What runs in parallel, what runs one at a time

Owner HUM-10, t1 feb11733 (2026-12-16 18:4xZ, poll e8c4a026 answer A):
"codify this and put it into some kind of setting". Measured that day
(topic 483cbf59): one box started 6 land pushes at ~16:59Z on 3 gate
slots and landed **none in 1 h 40 min** (every slot holder alive); one
full orc check used 3.6 to 6 CPUs and up to 19 GB RAM (RSS, an upper
bound; n=3).

Why one land at a time lands faster:

1. **The first one finishes late.** 6 checks share the CPU, each runs ~6x
   slower, all finish about together. One at a time, the 1st lands after
   one check time, the 2nd after two.
2. **Only the first push wins.** A land changes master, so every other land
   check that ran meanwhile checked an old master: refused, rebased, checked
   again. In parallel 5 of 6 checks are thrown away each round; one at a
   time, none is.
3. **Sharing costs extra.** Suites fight for CPU, RAM and disk, and the gate
   queues each one again between its parts.

**May run in parallel:** writing code, a lane's own check before review,
reviews: they do not change master. **Runs in a line:** landing, one line
**per box** since SPL-8302, a few lands of a box at a time.

The one fleet-wide line (SPL-8236, 2026-12-16) cut the landings: 3.50 an
hour before it, 1.8 after, a median wait in line of 230 min, and 8.2 of
13.6 slot-hours held by lands that were refused or died (c-576, msg
`8791e088`). The owner then ordered (HUM-10, t1 `feb11733`, msgs
`eb8d2b60`, `7f795690`, 2026-12-17): "we had to turn on the parallel
landing, BUT based on the capacity of the boxes - 2-3 for sat ..." and "so
turn it on now". So each box has its own line and lets N of its lands run
at once: sat 3, the other two desk boxes 4 and 5 (the top of each of the
owner's ranges), a box not listed 1; the lines of different boxes run side
by side. The cost is reason 2 above: a land on one box can make a parallel
land check stale, which is then refused, rebased and checked again; the cap
keeps a box's own load (reasons 1 and 3) at what it can carry. N lands of a
box that check one base land one per round, so the last needs N tries: each
refusal by a moved master raises the push's tries (`PUSH_RETRIES`, 4) to
the try + 1 + the other claims holding then, in every line, while its own
claim holds; once its claim reached its cap (60 min) no more are added and
it ends `GAVE-UP` (SPL-8302, R7 c-734 W2: before it, the 5th of 5 lands of
one box gave up after a PASS gate).

The two settings (cnf `env.prepush`, SPL-8236):

| setting | value | what it does | code |
|---|---|---|---|
| `gate_slots_auto`, `cpus_per_check`, `ram_gb_per_check`, `gate_slots_max` | true, 5, 8, 4 | a box with no count of its own runs `max(1, min(CPUs / 5, free RAM GB / 8))` checks at once, at most 4 | `gate_slot_count` in `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`; test `gate-slot-auto.tst.sh` |
| `land_concurrency` | 1 | a push to master takes the land lock (`refs/land-slot/*` on origin) at its first try, before its fetch, rebase and gate, waits until its place in its box's line is free (FIFO per box) and keeps it to its verdict; a dead holder's claim ends at its cap (60 min); 0 = off | `_spl_push_master_lock_*` in `csi-spl-orc/src/bash/run/spl-push-master.func.sh`; test `spl-land-lock.tst.sh` |
| `land_concurrency_by_box` | sat 3, the other desk boxes 4 and 5 | SPL-8302: N lands of that box at a time, keyed by the box tag a claim carries (`box-<first 8 hex of sha256(box name)>`) or a box name the repo may carry; a box not listed: 1 | `_spl_land_slot_box_caps`, `_spl_land_slot_schedule` in `csi-spl-orc/src/bash/run/spl-land-slot.func.sh`; tests `spl-land-slot.tst.sh` 12, `spl-land-lock.tst.sh` 5 |

The lock is the land slot's git ref, not a hub lease: every box already
shares origin, a land needs it anyway, and the claim, the FIFO order, the
cap and the release exist and are tested (`spl-land-slot.tst.sh`). Its value
is read from origin/master's cnf, so every box follows the one on master and
every reader computes the same per-box schedule from the claims:
`do_spl_land_slot`, `do_spl_push_master` and the land train, whose wait
(`_spl_land_slot_wait`) reads the box lines itself when its caller set none
(SPL-8302, R7 c-734 W1).
It replaces SPL-7958's "git is the lock" (2026-12-14) for lands on master.
F3's train, when it lands, claims as `land-train@<its box tag>`: one claim
in its own box's line, taking one of that box's N places and waiting only on
claims of that box ahead of it; the lines of the other boxes land beside it,
and a moved master rebuilds the train (`LAND_TRAIN_RETRIES`).

## 4. The build rows

One session each. Rows in the same wave touch disjoint files and may run in
parallel; `After:` orders the rest. Each row ships its test RED first (seen
red on the planted defect, then green, both outputs in the commit body, S6)
and its `csi-spl-doc/` change. Vendor per the kind table of the global
CLAUDE.md: `complex_coding` / `simple_coding` / `tests`: claude main, agy
backup; `specs_and_docs`: agy main, claude backup. The R7 is cross-vendor;
its vendor is ruled by the dispatch holder at each row's placement, under the
R7 rule in force then (orch, msg `ade96b60`), not by this plan.

| row | F | what | files (only these) | test (RED first) | kind | vendor | After |
|---|---|---|---|---|---|---|---|
| R00 | all | read-only weekly report of every measure in section 2 (the joins of the analysis section 1): gate runs per lane, slot wait, review-go holds by rc, PASS -> GO, GO -> landed, ask -> placed, red hours, keys with 2+ seats, issue lines per instruction | `orc/run/report-delivery-throughput.func.sh` (new), `orc/tests/report-delivery-throughput.tst.sh` (new), `csi-spl-doc/doc/md/delivery-throughput-report.md` (new) | fixtures of each source; RED: a stage joined out of order is counted | `simple_coding` | claude / agy | none |
| R01 | F1 | gate: `PRE_PUSH_TIER=auto` (full on `csi-spl-rdb/`, store, auth paths), `PRE_PUSH_REF` + lane on the PART line, `PRE_PUSH_REVIEW_PARTS` (the cheap set for a review push) | `iac/run/check-pre-push.func.sh`, `iac/tests/check-pre-push-auto-tier.tst.sh` (new), `csi-spl-doc/doc/md/pre-push-gate.md` | RED: a migration change under `auto` runs `fast`; a review ref runs the orc part | `complex_coding` | claude / agy | none |
| R02 | F1 | push worker and hook: a `review/*` push passes `PRE_PUSH_REF=review` (cheap parts only), master passes `PRE_PUSH_TIER=auto` | `orc/run/spl-push-master.func.sh` (`_spl_push_master_pregate_run` only), `orc/features/spawn-agents/hooks/pre-push` (`_pp_gate` only), `orc/tests/spl-push-master-review-ref.tst.sh` (new), `spawn-agents/tests/test-pre-push-review-ref.sh` (new) | RED: a review push takes a gate slot | `complex_coding` | claude / agy | R01 |
| R03 | F1 F6 | the seed: DEPLOY-GATE (a) and INTEGRATION (3) say "run `do_spl_review_ready` once before the review; the push worker runs the land gate; never re-run the gate by hand after a rebase" | `orc/features/spawn-agents/scripts/spawn-core.inc.sh` (`DEPLOY_GATE`, `INTEGRATION` (3) only), `spawn-agents/tests/test-seed-gate-once.sh` (new), `csi-spl-doc/doc/md/lane-integration-rules.md` | RED: the seed still says "AGAIN after the mandatory rebase" | `simple_coding` | claude / agy | R02, R04 |
| R04 | F6 | `do_spl_review_ready`: hygiene, lint, touched modules' full suites as gate parts, the brief's C4 list, the `self-check:` line; since SPL-8239 the modules on the fast tier only (the changed area, no whole orc suite), the full tier in CI after the land | `orc/run/spl-review-ready.func.sh` (new), `orc/tests/spl-review-ready.tst.sh` (new), `csi-spl-doc/doc/md/rounds-rulebook.md` (the self-check line only) | RED: a planted hygiene literal and a planted orc test red each pass a stub; then FAIL | `complex_coding` | claude / agy | R01 |
| R05 | F2 | `do_spl_review_verify` on every box + its cron manifest row: verify the review lines whose reviewer / author is here, send `review-verified:` to the holder as that box's role seat 1 only; `line=ok` only after the line check exits 0; the brief hash of the brief the reviewer read, the brief's text with it | `orc/run/spl-review-verify.func.sh` (new), `orc/tests/spl-review-verify.tst.sh` (new), `csi-spl-orc/cnf/box-crons/box-crons.manifest` (one row) | RED: a note for a line whose reviewer is on another box is sent; `line=ok` is written when the line check exits non-zero | `complex_coding` | claude / agy | none |
| R06 | F2 | review-go: accept `review-verified:` for rc 6 / 7 / cross-box 3 only from the spool sender `<role seat 1 of B>@B`, B the box the line's reviewer (rc 6) or author (rc 7) names, same msg and sha; owner-go [4] on the carried brief after its hash checks, new rc 13 for an open W in a PASS | `orc/run/spl-review-go.func.sh`, `orc/tests/spl-review-go.tst.sh`, `csi-spl-doc/specs/157-dispatch-automation/spec.md` (Rule 1 "as built" only) | RED: a forged `review-verified: ... line=ok` note from a wrong sender GOs (another agent on box B, and a sender of another box naming B in the text); a PASS with an open W1 GOs | `complex_coding` | claude / agy | R05 |
| R07 | F5 | the red watcher escalates at 45 min: `revert/<sha12>` for a one-lane suspect range, never over a migration, `csi-spl-cnf/`, a terraform step or a range review-go's owner-go classifier (`_spl_review_go_owner_go`, sourced) flags on its lanes' briefs or its commit messages (written to a temp file first), refusing whatever the `Owner-go:` line says (built with the word rule; by files and a brief line since SPL-9744, section 2.19); the holder and the lane told | `iac/run/report-ci-red-note.func.sh`, `iac/tests/report-ci-red-note.tst.sh`, `csi-spl-doc/doc/md/runbook-orchestrator.md` (one new section) | RED (temp origin, never master): a range with a migration gets a revert branch; a range whose lane brief says `DRY_RUN=0` (outside cnf and terraform) gets one; a range whose lane brief says `DRY_RUN=0` with a valid `Owner-go:` HUM message gets one; a range whose commit message (the planted messages file) says `DRY_RUN=0` gets one | `complex_coding` | claude / agy | none |
| R08 | F5 | review-go: a `revert:` line GOs a pure inverse (exactly one commit whose parent is the range end, and its tree equals `<range start>^^{tree}`), POSTLAND row as docs-only; not pure = the normal R7 path | `orc/run/spl-review-go.func.sh`, `orc/tests/spl-review-go.tst.sh` | RED: a revert that also adds a line GOs; a second commit on the revert branch under a byte-equal tip GOs; a revert whose parent is not the range end GOs | `complex_coding` | claude / agy | R06, R07, R14a (same review-go file) |
| R09 | F3 | the land queue: `do_spl_land_queue` (enqueue / show / release, `refs/land-queue/<NNNNNN>`), enqueue refused unless the named GO msg is a `GO <sha>` from the lease holder to that lane, `automation.log` has its `PASS` row, the GO's sha equals the entry's and the row's, and the sha is not yet on origin/master; the hook checks the same before it lets a `refs/land-queue/*` push through (never added to the unchecked case) | `orc/run/spl-land-queue.func.sh` (new), `orc/tests/spl-land-queue.tst.sh` (new), `orc/features/spawn-agents/hooks/pre-push` (one checked case beside `:281`) | RED: an enqueue with no GO (a WAIT row, an owner-go hold) is accepted, by the action or by a hand push of the ref; an already-landed docs-only sha with its post-land `PASS` row and its docs-only GO is accepted; two enqueues race to one number; a moved ref is accepted | `complex_coding` | claude / agy | R02 (same hook file) |
| R10 | F3 | the train worker `do_spl_land_train`: stack, S1 check (GO record + the lane's rebased patch-ids equal its GO'd range), one gate (tier auto), one push of the gated sha, per-lane `pushes.log`, bisect on red and a new gate on the rebuilt rest before its push, conflict send-back, fix/revert first, `LAND_TRAIN_MAX` / `_WAIT_S` cnf | `orc/run/spl-land-train.func.sh` (new), `orc/tests/spl-land-train.tst.sh` (new), `csi-spl-cnf/csi-spl/all.env.yaml` (`env.land_train` only), `csi-spl-doc/specs/016-spool-testability/land-train.md` (new) | RED (temp origin): an unreviewed commit in the stack is pushed; a red stack pushes; after a split the rest is pushed with no gate on that tree; the culprit is not the one sent back | `complex_coding` | claude / agy | R01, R09 |
| R11 | F3 | `do_spl_push_master` on master with a GO enqueues (`LAND_TRAIN=1`) instead of pushing; status reads the queue; the runbook's land-turn steps retired | `orc/run/spl-push-master.func.sh`, `orc/tests/spl-push-master-train.tst.sh` (new), `csi-spl-doc/doc/md/runbook-orchestrator.md` (the land-turn rows) | RED: a GO'd master push still pushes itself | `complex_coding` | claude / agy | R02, R07 (runbook), R10 |
| R12 | F3 | Rule 2 reads a train range that holds other lanes' commits (only its own patch-ids must be reviewed by its PASS) | `orc/run/spl-accepted-close.func.sh`, `orc/tests/spl-accepted-close.tst.sh` | RED: a lane's ACCEPTED refused because a train neighbour's commit is in its range | `complex_coding` | claude / agy | R10 |
| R13 | F4 | rdb + hub: `fleet_lanes.phase` (`build` default, `wait-review`, `wait-go`, `wait-land`), the lane put and list carry it; tests on Postgres (`PRE_PUSH_TIER=full`) | `rdb/<next>_fleet_lanes_phase.sql` (new, number by `do_rdb_migration_next`), `api/internal/hub/box_lane.go`, `api/internal/hub/box_lane_test.go`, `api/cmd/spool/lane.go` | RED: a put of `wait-land` is refused / dropped | `complex_coding` | claude / agy | none (unread until R14a) |
| R14a | F4 | box side, first half: `do_spl_lane_phase` (the writer), its calls for `wait-review` (R04's pass) and `wait-go` (review-go's PASS record; `build` on a review FAIL hold), and box-pick counts `phase == build` (`BOX_PICK_COUNT_PHASE`) | `orc/run/spl-lane-phase.func.sh` (new), `orc/tests/spl-lane-phase.tst.sh` (new), `orc/run/spl-box-pick.func.sh` (`spl_box_pick_lane_cap` only), `orc/tests/spl-box-pick-phase.tst.sh` (new), `orc/run/spl-review-ready.func.sh` (one call line), `orc/run/spl-review-go.func.sh` (one call line at the PASS record, one at the FAIL hold) | RED: a `wait-go` lane counts against the cap; the lane map loses a waiting lane | `complex_coding` | claude / agy | R13, R04, R06; placed only when R00 shows F1's slot wait down (F1 first); and after c-066's SPL-7780 lands (`spl-box-pick.func.sh`, lane-map check at 13:4xZ, msg `ade96b60`) |
| R14c | F4 | `landed`: rdb 0400 widens the phase CHECK, the hub and `spool lane --phase` take it; `do_spl_push_master`'s worker writes it at a lane's PUSHED on master that closes the lane's issue, and `build` at the lane's next push; the box pick's `max_lanes` count (`now`) skips every phase but `build` too (SPL-8319) | `rdb/0400_fleet_lanes_phase_landed.sql` (new), `api/internal/store/fleet_lane.go`, `api/internal/hub/box_lane.go`, `api/internal/hub/box_lane_test.go`, `orc/run/spl-lane-phase.func.sh`, `orc/run/spl-push-master.func.sh`, `orc/run/spl-box-pick.func.sh`, their tests | RED: a put of `landed` is refused (memory and the Postgres CHECK); a lane's closing PUSHED writes no phase; a piece that closes nothing writes `landed`; a push after a landed write writes no `build`; a landed lane counts in `now` | `complex_coding` | claude / agy | R13, R14a |
| R14b | F4 | box side, second half: the `wait-land` call at the enqueue and the `build` calls at the train's send-backs (red culprit, conflict) | `orc/run/spl-land-queue.func.sh` (one call line), `orc/run/spl-land-train.func.sh` (one call line per send-back), `orc/tests/spl-land-train-phase.tst.sh` (new) | RED: a queued lane reads `build`; a lane sent back by the train stays `wait-land` | `complex_coding` | claude / agy | R14a, R10, R11 |
| R15 | F7 | the instruction line: `spool-send.sh` calls `spl_lane_instr_line` for a state-changing first word to a lane with an issue; scrub + first line only; background, fail-open | `orc/run/spl-lane-instr-line.func.sh` (new), `orc/tests/spl-lane-instr-line.tst.sh` (new), `orc/features/spawn-agents/scripts/spool-send.sh` (one call), `csi-spl-doc/doc/md/lane-issue-and-docs.md` | RED: a body with a key-shaped secret is written to the issue; a failed comment blocks the send | `complex_coding` | claude / agy | none |
| R16 | F7 | the end post: after ACCEPTED (or an end with a reason) one post through the holder's desk with the poll keep / overrule; an overrule files the follow-up issue | `orc/run/spl-lane-end-post.func.sh` (new), `orc/tests/spl-lane-end-post.tst.sh` (new), `orc/run/spl-accepted-close.func.sh` (one call) | RED: two posts for one lane; a post with no poll | `complex_coding` | claude / agy | R12 (same file), R15 |
| R17 | F9 | the seed's INTEGRATION (3b) rebase-often rule, the behind count (DUE at 5 min behind) and its hourly nudge with a cron line (SPL-8224) | `orc/features/spawn-agents/scripts/spawn-core.inc.sh` (`REBASE_OFTEN` only), `spawn-agents/scripts/lane-behind-report.sh` (new), `orc/run/spl-lane-behind.func.sh` (new), `orc/run/spl-lane-behind-install-cron.func.sh` (new), `spawn-agents/tests/test-seed-rebase-often.sh` (new), `spawn-agents/tests/test-lane-behind-report.sh` (new), `orc/tests/spl-lane-behind.tst.sh` (new), `spawn-agents/tests/test-spawn-seed-size.sh` (the budget line) | RED: the parent seed has no (3b) (a control per kind); the report script is missing | `complex_coding` | claude / agy | none |

Waves (what may start together, once the panel and the owner have passed
this plan):

| wave | rows |
|---|---|
| 1 | R00, R01, R05, R07, R13, R15 |
| 2 | R02, R04, R06 |
| 3 | R03, R09, R14a |
| 4 | R08, R10 |
| 5 | R11, R12 |
| 6 | R14b, R16 |

File disjointness inside a wave, checked by hand on the table above. Wave 1:
`report-delivery-throughput*`; `check-pre-push.func.sh` + `pre-push-gate.md`;
`spl-review-verify*` + the cron manifest; `report-ci-red-note*` +
`runbook-orchestrator.md`; `rdb/` + `api/`; `spl-lane-instr-line*` +
`spool-send.sh` + `lane-issue-and-docs.md`: no file in two rows. Wave 2:
`spl-push-master.func.sh` + `hooks/pre-push`; `spl-review-ready*` +
`rounds-rulebook.md`; `spl-review-go*` + spec 157: disjoint. Wave 3:
`spawn-core.inc.sh` + `lane-integration-rules.md`; `spl-land-queue*` +
`hooks/pre-push`; `spl-lane-phase*` + `spl-box-pick*` +
`spl-review-ready.func.sh` + `spl-review-go.func.sh` (R14a's call lines):
disjoint. Wave 4: `spl-review-go*` (R08) vs `spl-land-train*` + cnf +
`land-train.md`: disjoint. Wave 5:
`spl-push-master*` + runbook vs `spl-accepted-close*`. Wave 6:
`spl-land-queue.func.sh` + `spl-land-train.func.sh` + a new test vs
`spl-lane-end-post*` + `spl-accepted-close.func.sh`: disjoint.
Before each row is placed, `lane-map.sh --check <its files>` against the live
fleet is the placer's check; a live lane on one of them moves the row behind
it. Known at v0.2 (orch's check, 13:4xZ): `spl-box-pick.func.sh` is in
c-066's live worktree (SPL-7780), so R14a waits for it; no other wave 1..3
file is in a live lane.

## 4a. Build rows for F11 (R18, R19)

| row | F | what | files (only these) | test (RED first) | kind | vendor | After |
|---|---|---|---|---|---|---|---|
| R18 | F11 | strip heavy linters, type-checkers, and integration/unit suites from `hooks/pre-push` (keep only sub-second formatting, secret scanning, and non-ff/ack/commit-msg guards; target `< 1 s`); offload heavy static analysis to parallel CI jobs; land gate (`do_spl_push_master` / F3 train) keeps F1 correctness & module checks | `orc/features/spawn-agents/hooks/pre-push`, `iac/run/check-pre-push.func.sh` (hook vs land-gate profile), `.github/workflows/10_ci-quality.yml` (parallel lint jobs), `spawn-agents/tests/test-pre-push-subsecond.sh` (new), `csi-spl-doc/doc/md/pre-push-gate.md` | `test-pre-push-subsecond.sh`: fixture push touching `.go/.ts/.sh/.tf` completes `< 1 s`; RED: invoking a heavy linter or suite fails part-selection and timing check | `complex_coding` | claude / agy | R02 |
| R19 | F11 | shared build and test cache across CI runners and agent worktrees (Go build/test cache, pnpm/WUI store & build cache, content-keyed test-verdict cache); candidate tools evaluated first (Bazel, Nx, Turborepo, sccache, or GCS CAS), no choice made here | `iac/run/check-pre-push.func.sh` (remote verdict cache backend), `.github/workflows/10_ci-quality.yml`, `.github/workflows/20_hub-build-deploy.yml`, `.github/workflows/30_wui-build-deploy.yml`, `orc/run/report-delivery-throughput.func.sh` (hit rate & minutes saved), `iac/tests/shared-cache-verdict.tst.sh` (new), `csi-spl-doc/doc/md/pre-push-gate.md` | `shared-cache-verdict.tst.sh`: second clean worktree gets cache HIT on identical inputs; RED: mutating any input file or toolchain version causes MISS and re-run | `complex_coding` | claude / agy | R00, R18 |

## 4b. Build rows for F15 and F16 (R20..R25)

Each row's open questions (sections 2.15, 2.16) are the owner's before it
is placed.

| row | F | what | files (only these) | test (RED first) | kind | vendor | After |
|---|---|---|---|---|---|---|---|
| R20 | F15 | diff-size cap: count, exempt list, `diff-cap:` in the self-check line, `SPLIT` above `env.box.diff_cap.lines`, review-go rc for a change above it without `Diff-cap-ok:` | `orc/run/spl-diff-cap.func.sh` (new), `orc/run/assets/spl-diff-cap/exempt.txt` (new), `orc/tests/spl-diff-cap.tst.sh` (new), `orc/run/spl-review-ready.func.sh` (one call), `orc/run/spl-review-go.func.sh` (one rc), `csi-spl-cnf/csi-spl/all.env.yaml` (`env.box.diff_cap` only), `csi-spl-doc/doc/md/rounds-rulebook.md` | RED: a hand-edited `*.tfvars` is exempt; a 201-line change passes; `Diff-cap-ok:` with no owner message passes | `complex_coding` | claude / agy | R04 |
| R21 | F15 | docs and tests on the deterministic gates alone: the tests path class, the high-risk and baseline exclusions, the assertion-count check, the GO without review line | `orc/run/spl-review-go.func.sh`, `orc/tests/spl-review-go.tst.sh`, `csi-spl-cnf/csi-spl/all.env.yaml` (`env.box.review_depth.docs_tests_no_r7` only), `csi-spl-doc/specs/206-delivery-throughput/review-depth-by-type.md`, `csi-spl-doc/doc/md/rounds-rulebook.md` (2.7.3 only) | RED: a store test, a deleted test, a test with one assertion fewer, a baseline change or a spec GOs without a review | `complex_coding` | claude / agy | R08 (same review-go file), R20 |
| R22 | F15 | stacked lanes: `Stack-On:`, worktree on the parent's review head, child review range, land order, `PARENT-MOVED` note, depth cap | `orc/run/spl-spawn-after.func.sh`, `orc/features/spawn-agents/scripts/spawn-core.inc.sh` (the `worktree add` base only), `orc/run/spl-push-master.func.sh` (the parent check only), `orc/tests/spl-spawn-stack.tst.sh` (new), `csi-spl-doc/specs/157-dispatch-automation/spec.md` (section 4.2 only) | RED: a child lands before its parent; a parent move keeps the parent's old commits in the child; a third level is placed | `complex_coding` | claude / agy | R10, R12 (land order in the train) |
| R23 | F16 | contract tests on `openapi.json` (WUI calls + mock answers; hub handlers), `smoke.txt`, land gate and wf 10 push run on the smoke set | `csi-spl-wui/tests/unit/hub-contract.test.mjs` (new), `csi-spl-api/src/go/spool-hub-api/internal/hub/openapi_contract_test.go` (new), `csi-spl-api/src/go/spool-hub-api/internal/hub/openapi.json` (response schemas the WUI needs), `csi-spl-wui/tests/e2e/smoke.txt` (new), `iac/run/check-pre-push-e2e.func.sh`, `iac/tests/ci-wui-e2e-plan.tst.sh`, `.github/workflows/10_ci-quality.yml` (the e2e plan only), `csi-spl-doc/doc/md/pre-push-gate.md` | RED: a WUI call not in the contract passes; a renamed mock field passes; a non-smoke file runs on the land path | `complex_coding` | claude / agy | none |
| R24 | F16 | WUI canary: preview channel deploy, window probes + smoke on the channel, `hosting:clone` promote, prd after dev | `.github/workflows/30_wui-build-deploy.yml` (the deploy steps only), `orc/run/wui-canary.func.sh` (new), `orc/tests/wui-canary-flow.tst.sh` (new), `csi-spl-cnf/csi-spl/all.env.yaml` (`env.wui.canary` only), `csi-spl-doc/doc/md/developer-guide.md` via its qto doc (1.2 only) | RED: a red channel probe promotes; prd promotes before dev | `complex_coding` | claude / agy | R23 (the smoke set) |
| R25 | F16 | SLO watch after the hub promote: `env.hub.cloud_run.slo`, Monitoring reads, 2-read trigger, `CANARY_CMD=rollback`, no rollback over a migration, the note to the orchestrator | `orc/run/canary-hub-deploy.func.sh`, `orc/tests/canary-hub-deploy.tst.sh`, `csi-spl-cnf/csi-spl/all.env.yaml` (`env.hub.cloud_run.slo` only), `.github/workflows/20_hub-build-deploy.yml` (the watch step only), `csi-spl-doc/doc/md/runbook-orchestrator.md` (one section) | RED: one bad read rolls back; a breach after the watch rolls back; a rollback over a migration fires | `complex_coding` | claude / agy | R07 (F5's red rule) |

## 4c. Build row for the placer's launch gap (R26, SPL-8608)

Owner HUM-10, t1 b3bde931, msg d70c98be (poll c8026d95): "A — Fix the remote
progress proof only; keep one launch at a time". The gap
(`spl_spawn_place_gap_hold`) keeps its 3 min floor, its 10 min cap and one
launch at a time; only the proof a remote lane gives changes. (Since SPL-8828
a shorter cordon on the placed lane's box is the floor: section 4d.)

Measured on the placing box's `spawn-place/cron.out` (copy of 2026-12-19 20:58Z, 187801
lines, n = 1 log; the lines had no time yet, so the counts are per code era,
lines 16048..187801 since the token-burn proof): 55 held minutes past the
floor named their lane, 28 of them on a remote grok lane (9 grok lanes on
two remote boxes, all but one of the remote grok placements of the era), 13 on
remote claude, 13 on local claude, 1 on remote agy; 447 more followed a
failed launch, which holds to the cap by design. Why grok: grok writes its
token counts (`usage.json`) only when a turn ends, and a new lane's first
turn often runs past the cap (g-544 on a remote box: spawned 20:40:19Z, first
`turn_completed` 20:50:29Z, while its `updates.jsonl` logged model answers
from 20:40:22Z).

| row | F | what | files (only these) | test (RED first) | kind | vendor | After |
|---|---|---|---|---|---|---|---|
| R26 | F4 | the box's token-burn collector sends one unmetered grok sample for each minute a g- session logged a model answer (`updates.jsonl`, `_meta.totalTokens`) and has no metered bucket yet, never a token (cost unchanged: only `usage.json` counts); the placer takes a remote grok lane's row, metered or not, as progress (agy and qwen unmetered rows stay pane-only, no proof); each room hold line ends `; at <UTC time>` and the floor line names the placed lane; `do_spl_spawn_place_gap_report` prints the gap minutes per window, floor or cap, local or remote, and per vendor | `orc/run/spl-token-burn-collect.func.sh`, `orc/run/spl-spawn-place.func.sh` (`spl_spawn_place_gap_hold`, `spl_spawn_place_progress`, the room hold line), `orc/run/spl-spawn-place-gap-report.func.sh` (new), `orc/tests/spl-token-burn-grok-answers.tst.sh` (new), `orc/tests/spl-spawn-place-gap-report.tst.sh` (new), `orc/tests/spl-spawn-queue.tst.sh` (section 5) | RED on origin/master: a g- session with model answers and no `usage.json` yet gives no sample; counting one tick a minute, a remote grok lane with answers is held 10 minutes (GREEN: 3, free at the floor); controls held 10 on both trees: no row, an agy pane-only row, the same id on another box | `complex_coding` | claude / agy | none |

## 4d. The gap floor follows the placed lane's box cordon (SPL-8828)

The owner set the wait between two spawns on a box to 2 min (SPL-8696,
t1 869a4f49, poll 7e32770e = C: one box 5 -> 2 min, the placing box the same). That wait is
the cordon the orch writes on the box after each spawn there
(`do_spl_box_cordon`, `<spool root>/dispatch/cordon/<box>`, `min=2`). The
placer's floor (`SPAWN_PLACE_GAP_FLOOR_MIN`, 3) came from SDLC row 06
(SPL-2495), not from the owner, and it is fleet-wide: every placement held
the next one at least 3 min, so the 2 min wait never set the pace (since SPL-9542, spec 157 section 4.11, a
wait written with `CORDON_REASON=spawn-wait` is lifted while the box is under
its load band; the far box: 4 to
8 min between its last 5 spawn-requests, each started within about 1 min of
arriving; the orchestrator, n = 1).

The rule (`spl_spawn_place_cordon_floor`, called by
`spl_spawn_place_gap_hold`): when the cordon on the placed lane's box (its
`@<box>`, else this box) was written at or after the launch and its `min=` is
shorter than the floor, that is the floor. The floor line then reads
`under <N> min ago (the floor) of the cordon on <box>, its lane <id>`, which
`do_spl_spawn_place_gap_report` still counts as a floor minute. Unchanged: the
10 min cap, the progress proof (no heartbeat or token-burn progress holds to
the cap), one launch at a time, and a cordon never lengthens the floor (a
longer cordon keeps its own box out of the pick). An old cordon (written
before the launch), one on another box, or none keeps the 3 min floor.

Tests: `orc/tests/spl-spawn-queue.tst.sh` section 5 (SPL-8828 cases: RED on
origin/master "3 3", GREEN "2 2"; controls: no cordon, an old cordon, a 5 min
cordon, a cordon on another box, no progress -> the 10 min cap);
`orc/tests/spl-spawn-place-gap-report.tst.sh` case 8.

## 4e. An After: blocker inherits its waiters' priority (SPL-8996)

Steering tick 2026-12-22 09:30Z (lane c-838, SPL-8993): the largest placer
hold is `After:` ("held: waiting on SPL-n: not landed on origin/master"), and
a row's place came only from its own or its discussion's priority. The
re-land `c003-spl8919-r3-rebase` sat at P3, position 34, behind the two P2
rows it unblocks (SPL-8971, SPL-8981). Measured on the placing box's
`spawn-place/cron.out`, 24 h to 2026-12-22 09:56Z, each `waiting on` line
stamped with the time of the last timed hold line before it (n = 1 log, so
the minutes are approximate): 294 timed minutes held at least one row on
`After:`; per dependency key, distinct minutes: SPL-8204 141, SPL-8205 141,
SPL-8206 141 (one P2 chain), SPL-8929 122, SPL-8730 103, SPL-8919 69,
SPL-8863 26 (743 key-minutes).

The rule (`askInheritPriorities`,
`csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask_inherit.go`, run by
`askFillPriorities` on every list, both drivers): a queued row whose hold
reason is `held: waiting on <target>` (an issue key, a row slug, or
`<slug> (<key>)`) waits on each queued row of its role that is a land,
rebase or takeover row (a slug word `land`, `reland`, `re-land`, `rebase` or
`takeover`) or a review seat (SPL-9148, below) and matches by slug, by issue key, or by the `spl<n>` word of its
slug. Such a row takes the best effective priority of its waiters, never
better than 2 (a priority-1 waiter's prerequisite is already exempt from the
PRIO-01 hold, section 2.13, and the set of priority-1 rows stays the
owner's; since SPL-9674 the box, not the hub, counts such a prerequisite as 1:
spec 150 section 3.4.1), with `priority_source=inherited:<waiter ask id>`; a chain passes it
on. `blocks` is the number of its waiters (the list's JSON); `do_spl_spawn_queue`
prints it in the PRIO cell, `2 blocks: 1`. Unchanged: the PRIO-01 barrier,
the work-window hold, box room and the pick rules, and the launch gap. A
row held by another reason that tick (PRIO-01 first overwrites its hold
reason) lends nothing until its `After:` hold is written again.

Review seats (SPL-9148): the slugs are the placer's `seatrow` rule (spec 157
section 4.5), so `-reviewer` (also `-tests-reviewer`), `-r7` (also
`-tests-r7`, `-delta-r7`), `hand-<box>-review-standing` and `-panel-seat`,
alone, numbered or with a vendor; `-panel-seat-no-ui-swap` and a plain author
row of the key inherit nothing. Before, on 2026-12-22 22:41Z (c-146, n = 1
snapshot, 69 rows), `agy:c003-spl8205-reviewer` sat at P3, position 55, while
the P2 row that waits on SPL-8205 had waited 24.4 h.
`TestAskReviewSlugMatchesPlacer` fails when the hub's list and the placer's
differ.

Tests: `TestAskInheritCountingRebaseBeforeUnrelated` (a P3 rebase that blocks
a P2 row is placed before an older unrelated P3 row; RED without the call:
"rebase position 3, want before unrelated (position 2)") and
`TestAskInheritPriorities` (`internal/store/fleet_ask_inherit_test.go`);
`orc/tests/spl-spawn-queue.tst.sh` section 20 (the `blocks: 2` cell).

## 4f. A non-ff refused lander carries its gate PASS (SPL-9020)

Owner HUM-10, t1 26fb2390, msg 9fcf0821 (poll 67e55ac8, answer B): "the land
train rebases and pushes inside its land turn (SPL-8956)". Measured by
c-934@deb (speed-up pass SPL-9015, n=1, not re-measured here): SPL-8956 had 6
non-fast-forward refusals over 2 push runs, every gate PASS, each refusal a
new ~45 min gated run; at 12:1xZ the land queue was empty and no crontab ran
the train, so landers land through `do_spl_push_master`.

| row | F | what | files | test | kind | vendor | after |
|---|---|---|---|---|---|---|---|
| R27 | F3 | the push worker, on a retry after a moved-master refusal of a gated (or carried) sha: rebase, then push with no new gate when the rebase is clean, the range's `git patch-id --verbatim` is unchanged and no commit new on master touches a path of the range, at most `PUSH_CARRY_MAX` (3) per run, each carry logged with the master sha it rebased onto; else the gate as before, the reason (`no-carry:`) in the status file; the hook passes only the worker's marked push of the carried sha | `orc/run/spl-push-master.func.sh` (`_spl_push_master_carry_why`, `_spl_push_master_gate_or_carry`, `_spl_push_master_carried`), `orc/features/spawn-agents/hooks/pre-push` (one check before the main gate), `orc/tests/spl-push-master-carry.tst.sh` (new), `csi-spl-doc/doc/md/pre-push-gate.md` | RED on origin/master: a disjoint master move costs a second gate run (`full=2`); a shared path or a changed patch gives no `no-carry:` reason | `complex_coding` | claude / agy | none |

The gated base is the sha the range was rebased onto, read once per try,
before the gate (SPL-9319). The worktrees of a box share their refs, so
another lane's fetch or land moves `origin/master` during a long gate; the
base read after it gave a range nobody gated, `no-carry: the rebased range is
another patch`, and a second full gate for nothing (3 lands reported on
2026-12-23 and 24, gates of 27 to 105 min, n=1 each). The carry record,
`pushes.log` and the landed range use that sha. What a carry needs is
unchanged. Test:
`orc/tests/spl-push-master-carry.tst.sh` cases 8 to 10.

A move is also read from the pre-push hook's own refusal (SPL-9399). When
the moved remote sha is not in the lane's clone, git hands the ref to the
hook, the hook fetches it and refuses `non-fast-forward push to <branch>
(would drop N commit(s): ...)`, and git prints no `[rejected]`: the worker
ended `REFUSED push of <sha>` with no retry and no carry (a-252, real hook on
fixture repos, n=1). `_spl_push_master_moved` now reads that line as a move,
only when it is the output's last `pre-push:` line; the hook's delete and
cannot-be-resolved refusals, and any other refusal, still end REFUSED. A
fetch right before the push was not chosen: master can move after it too,
and the hook already fetches. Retry limits and carry conditions unchanged.
Test: `orc/tests/spl-push-master-carry.tst.sh` cases 11 to 13.

A carried pass does not cover a new migration's number (SPL-10057). A new
file shares no path with another new file, so the carry held while master got
a higher number: 0446 landed after 0447 (`8cec2358e1`, 2026-12-29, n=1, no
harm). The pre-push hook now checks every push to master, carried or not:
each migration the push adds is numbered above the highest one on master, and
no number stands twice; else one `pre-push: REFUSED -- migration <file>` line
says the highest number and what to do. It reads the two shas git names, with
no fetch of its own; a push that adds no migration sees no difference. Code:
`ppm_check` in
`csi-spl-orc/src/bash/features/spawn-agents/lib/pre-push-migration.inc.sh`.
Test: `orc/tests/spl-push-master-carry.tst.sh` cases 14 to 16.

The land train itself (`do_spl_land_train`) is not changed: it already
rebases its entries (S1) and gates the stack once per tree.

## 4g. One gate slot per gate run (SPL-9019)

Owner HUM-10, t1 26fb2390, poll 67e55ac8 answer B (msg 9fcf0821): option A,
"One slot per gate run, held across all parts", plus the land train's rebase
and push inside its land turn (SPL-8956, its own row). Measured before it by
c-934 (speed-up pass SPL-9015, not re-measured here): one box, 24 h, 37 of
141 gate runs waited for a slot, 11.3 h in all, p50 12 min, p90 59 min, and
13 of the 37 waited at 2..3 parts; the far box, 12-22 since 00:00Z, n = 50
waits, 22.0 h, p90 60 min.

The rule (`_pp_run_parts`, `_pp_slot_take_gs`, `_pp_slot_hold_end` in
`csi-spl-iac/src/bash/run/check-pre-push.func.sh`; `gate_slot_relabel` in
`csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`): a gate run takes its slot
once, at its first slot part that runs, and frees it after its last slot
part, at the run's end, or on INT/TERM/HUP. A cached, SKIP or skip-p50 part
never waits. `orc-features` with its box lock busy frees the run's slot
before it waits for the lock. Unchanged: the slot count, the land waiter's
cap (SPL-8853), the land slot reserve and the per-poll count (SPL-8648).

Test: `iac/tests/check-pre-push-slot-hold.tst.sh` (a fake 2-slot box: a
3-part run with a waiter behind it waits once, a cached part never waits,
the run frees its slot after its last slot part, a killed run frees its
slot, orc-features with the lock busy holds no slot, with it free waits no
second time; RED on origin/master 90355be0b9: "the run took 2 tickets" in
cases 1 and 7).

Since SPL-9449 (HUM-10, msg 2764b70c) the run also frees its slot at its first part with a new failure and starts no further slot part: [pre-push gate](../../doc/md/pre-push-gate.md).

Since SPL-9526 (form dc9fc793, option A) the land slot reserve is lent while
no landing on the box is released. Measured on one box, 2026-12-25
12:00Z..19:30Z (pre-push.log and review-ready logs, n = 11 non-land waits):
about 2.2 h of waiting in all, up to 47 min each, with 1 of 2 slots kept and
empty, while 21 land runs came to that box; the other box wrote no gate log
in the window. The signal is on the box itself, read in the wait loop with
no hub call: a live push worker, i.e. a `push-master/lock` under the spool
root's lanes (or one moved to `.retired/` today or yesterday, UTC) that a
process holds in `/proc/locks`; the lock is never taken, only read. With no
such worker a non-land waiter may take ONE kept place (non-land holders up
to N - R + 1); with one, or when the signal cannot be read (also when the
gate's OS user cannot enter `.retired/`, a lane's folder, its `lifetime` or
its `push-master`), the reserve holds as before. The cost: a landing released just after the loan waits
for that run to end or give its slot back (SPL-9449), as for any held slot.
`_gs_land_released`, `_gs_reserve_full` in
`csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`; test
`iac/tests/gate-slot-land-prio.tst.sh` case 10.

The lane rotation leaves a lane alone while its gate waits for or holds a
slot, a land gate included: `spl_lane_rotate_slot_rows`
(`csi-spl-orc/src/bash/run/spl-lane-rotate.func.sh`) reads the lane id before
the ` [land turn]` mark that ends a land gate's label (SPL-9328; test: case
40e of `orc/tests/lane-rotate.tst.sh`).

## 4h. Priority 1, review, land and takeover rows skip the gap on an idle box (SPL-9093)

Owner HUM-10, t1 159bec58: poll 3f3c2b53 answer B (msg d05420ec), priority 1
rows; widened 2026-12-23 12:01Z by poll bd638d0e answer A (msg 942d1a7f):
"Widen SPL-9093 to review, land and takeover rows on a box with 50 % idle or
more, and staff it next". The findings behind the polls, not re-measured
here: SPL-9088 (n = 1 queue read), 3 priority 1 rows not started while two
boxes were 50 to 65 % idle; SPL-9213, 24 review, land and takeover rows
waiting (the oldest 15.6 h) on a box 93 % idle, median gap between its starts
4 min.

The rule (`spl_spawn_place_gap_skip`,
`csi-spl-orc/src/bash/run/spl-spawn-place-gap-skip.func.sh`, called by
`spl_spawn_place_tick` on a gap hold): the row the band takes next starts
without waiting the floor or the ceiling when

- it is at effective priority 1 (a ci row counts as 1) or a review, land or
  takeover row by the band's own slug rule (spec 157 section 4.5). A takeover
  slug may now end in a bare `-takeover` too, for the pick order as well;
- the box it goes to (the box a hold set, else its pin, else the load pick) is
  at least `env.box.fleet_load.gap_skip_idle_pct` % idle (50; 0 = no skip;
  `SPAWN_PLACE_GAP_SKIP_IDLE_PCT` overrides);
- **the burst guard**: that idle was read after the last launch ended, so rows
  that wait together never start on one stale reading. The placing box reads
  itself live (the box-stats collector, the busy share since that launch or
  the last tick, over at least 20 s). A state file that is unreadable or
  corrupt, or a collector that says it measured a 250 ms window instead, is no
  reading: the gap holds. Another box is read from its latest
  `box_stats` sample on the hub, one per 5 min: there the skip helps only when
  a sample came in since the launch, else the gap of sections 4c and 4d holds;
- the last launch named its lane (a failed launch is not retried every tick).

Unchanged: the window ceiling, the load pick and its cordons, the pins, one
placement per tick, and the pick order: a flagged, dragged or blocker author
row the band takes first still waits the gap, and the rows behind it with it.
A row the launcher then holds is not replaced by another row in the same gap.
The log line is `INFO gap skip: ask <ask8> ...`.

Test: `orc/tests/spl-spawn-place-gap-skip.tst.sh` (RED with origin/master's
placer: 19 of 33, "the last placement started under 3 min ago (the floor)";
controls: 40 % and 49.9 % idle, an ordinary P2 author row, near slugs, a
stale reading, five waiting rows on one sample -> one start).

Widened by SPL-9352 ([spec 157](../157-dispatch-automation/spec.md) section
4.8): every row may skip the gap, an ordinary one only on a reading at least
90 s past the last launch.

## 4i. A status-card tick reads each source once (SPL-9496)

`topic-status-card.sh --once` runs every 5 min on the box that holds the lease.
Measured on 2026-12-25 on that box (16 cores, `origin/master` 914eb25a): each
live tick was killed at its 240 s limit (n = 5, 162 CPU-s on average, 0.54 of a
core; 3,473 to 4,805 processes in the 3 ticks they were counted in), and
no tick had ended by itself since 2026-12-23T17:50Z, so the topics late in the
uuid order got no card at all. It was never an idle tick: a replay of one whole
tick on a snapshot of the live sources, without the limit, took 542 s and
508 CPU-s (n = 1). The largest part was a walk of the whole trunk history for
every issue that had not landed yet, about 1 CPU-s each.

`card_index` now reads once per tick, into shell maps:

- every key the trunk closes, in one pass (`li_landed_all`, by the closer's own
  parser: `issue-close-landed.py --closes`), about 1 CPU-s for 14,280 commits;
- the lane map, the `lifetime/issue` files, `landed.tsv`, `served.tsv`, and the
  spawn asks by topic.

A sha that is not served yet is probed once per env and tick, not once per
topic its issue is linked to.

| replay on the snapshot, no hub write, n = 5 each | before | after |
|---|---|---|
| 11 topics, unchanged: CPU-s (mean) | 54.8 | 7.1 |
| 11 topics, unchanged: processes | 1,084 | 422 |
| all 75 topics, unchanged: CPU-s (mean) | not run | 16.6 |

The replay leaves out the four source reads (issues, lane map, queue, asks):
together about 30 CPU-s per tick, n = 1, not changed here. The live tick after
this change is not measured: it runs only once this is on master.

**Nothing is remembered from one tick to the next** but what was before
(`landed.tsv`, `served.tsv`, the cards), so the full pass runs on every tick,
every 5 min: a changed status, a new topic, a landing or an ended lane is acted
on by the next tick, and a failed step runs again on it. When the trunk cannot
be read in one pass, the tick says so in one WARN and reads key by key.

Gate: `csi-spl-orc/src/bash/tests/topic-status-card-process-count.tst.sh` (on
`origin/master`'s script 4 of 11 fail: the three counts and the WARN).

**A place in line that moves alone waits up to 30 min (SPL-9917).** The card's
"queue" column shows the place in line, and every row that enters or leaves the
queue moves it on every card with a queued ask, so those cards were edited on
nearly every tick, one desk action each. On the lease box on 2026-12-28 the last
40 ticks edited 14.5 cards and took 105 s on average (the dispatch holder's
reading of the job's log). Now:

- the work moving (a state, a lane, a landed sha, dev / prd, a new or ended
  row, queued -> placing -> placed) edits the card on the next tick, as before;
- the place moving alone edits it only when its last edit is 30 min old
  (`CARD_PLACE_EVERY_S`); any other edit refreshes the place too;
- the place says from when it is: `12/90 (17:20Z)`, UTC;
- the job starts at minute 3 of each 5 (`3-59/5`), away from the `*/5` rows.

The first tick after the landing edits each card with a queued ask once. The
effect on the live tick is not measured yet. Gate: the cases 6 of the same test.

## 4j. The browser-test bundle leaves out the blog posts no test opens (SPL-9772)

wf 10's `wui-generate` job builds one mock bundle for the e2e shards, and the
last job of the run is an e2e shard behind it (5 of 5 green runs read). It
wrote every public page in every language. Measured on 2026-12-27, master,
5 green runs on hosted runners, 595 pages each:

| part of the `nuxt generate` step | seconds, 5 runs |
|---|---|
| the whole step | 90, 94, 103, 127, 139 |
| client and server bundles | 40, 42, 49, 62, 65 |
| nitro builds its prerenderer (fixed, whatever the page count) | 19, 20, 22, 26, 29 |
| the pages | 27, 28, 29, 35, 39 |

480 of the 595 pages were blog posts, 456 of them in another language: 80 % of
the summed render time (n = 1 log). The e2e files open posts in five languages.

`WUI_TEST_PAGES=1` (`csi-spl-wui/src/node/test/test-build-pages.mjs`, read by
`nuxt.config.ts`) keeps every other page and writes a post only in `en`, the
blog-only languages, `bg`, `fi`, `sv`, and the first other language that has a
copy. Any other post route boots from `200.html`, so a test that starts to need
one of those documents fails on it. Set in two places: the `wui-generate` job
and its pre-push twin (`_ppe_generate`). `nuxt.config.ts` refuses it in a build
for a real hub, and `ci-build-once.tst.sh` fails when a live build names it.

One tree with 35 posts, before and after: the mock bundle has 835 and 310
prerendered pages, 85 and 43 MB; only files under `/blog/` are gone. The live
build (mock off) writes the same 1,546 files outside `_nuxt/`, sorted list equal.

On a hosted runner after the change (n = 1, run 52163360692): 250 pages in 13 s
where 595 took 27 to 39 s, a step of 88 s, and an artifact of 9.2 MB where it
was 14.6 MB. The bundling and the fixed 22 s of the prerenderer are not changed.

## 4k. The timer jobs of a box, measured line by line (SPL-8973, SPL-9691, SPL-9883)

What each cron line of one box costs: [2026-12-23](sat-cron-cpu-20261223.md) and
[2026-12-28](sat-cron-cpu-20261228.md). The second one repaired the costliest: the
desk tick counted a dispatcher's unread messages with one `jq` per file, 77 to
114 CPU-s a tick on 12,400 files; one process now reads them in 0.37. Both reports
name what process accounting misses: a process under 10 ms counts as 0.

## 4l. The 5-minute jobs start spread over the five minutes (SPL-9918)

On sat on 2026-12-28 at 17:22Z, 21 crontab lines started at `*/5`, all in the
same minute, on top of 27 that start every minute. cron.service then peaked at
8.1 to 10.4 of 16 cores, and at 17:15Z the peak set the box's HW THROTTLE
(cpu pressure 54.8) while 2 lanes worked. The minute of 17:20Z cost 313 CPU-s;
its costliest rows: issue-close-landed 15.9, done-claim-check 12.1,
archived-seats-free 8.2, weekly-limit-alert 4.4 (the others under 3.2 or not
named).

Each `*/5` row of `csi-spl-orc/cnf/box-crons/box-crons.manifest` now carries a
fixed start minute, `N-59/5`: still every 5 minutes, 12 runs an hour, nothing
else changed. No sleep and no random delay in a script: the minute stands in
the manifest.

| start | rows |
|---|---|
| 0 | auth-replica-pub, auth-replicator (left where they were: the Claude login), rel-cron-snitch |
| 1 | issue-close-landed, topic-prio-sync, login2-sync (after the replicator), rel-systemd-unit |
| 2 | done-claim-check, discussion-over-limit, rel-clock-sync, claude-account-moves (2 min after the replicator, as before) |
| 3 | archived-seats-free, gcp-vm-reset, topic-status-card (SPL-9917, section 4i) |
| 4 | weekly-limit-alert, main-checkout-ff, review-verify, fleet-stopped-alarm |

The four costly rows start in four different minutes; at most 4 rows share
one. The cron snitch reads a beat's age against the period (300 s), not a
minute, so it sees no change.

Not from the manifest, and not changed here (the `*/5` lines read on sat, same
time): `box-stats` (`do_setup_box_stats_cron`), `go-cache-prune`
(`do_setup_go_cache_prune_cron`), `box-restart`
(`do_spl_box_restart_install_cron`), `channel-move-pickup`
(`do_spl_channel_move_pickup_install_cron`), `lane-behind`
(`do_spl_lane_behind_install_cron`, taken over by SPL-9915) and
`box-proc-sample` (csi-spl-utl `do_box_proc_sample`, no installer action
found on the tree).

Gate: `csi-spl-orc/src/bash/tests/install-box-crons.tst.sh` case 17, counted
from the rendered crontab lines (on `cd8dc9a7bf`, before this change, 17 rows
share minute 0: red); 17e holds topic-status-card in minute 3. Acceptance
after the landing: `cron-peak-by-job.py` on sat for each of the five minutes;
the highest is under 313 CPU-s. Not measured yet.

## 4m. A landing waits by itself for an earlier one on the same files (SPL-9916)

Owner HUM-10, t1 b6081470, msg a5d18249 (2026-12-28, form 269fdb8a, answer A):
"while a change is in its last test, a change to the same files waits, and all
others go on." SPL-9220 had lost three passed land runs of 71 to 75 minutes each
to other changes of its files (form 269fdb8a, measured by c-002@sat).

- **Where:** `do_spl_push_master`, the path landings take: on 2026-12-28 origin
  held 232 `refs/land-slot/*` refs, the newest minutes old, and no
  `refs/land-queue/*`; the land train is off (`env.land_train.enqueue` unset) and does not hold.
- **The record:** `refs/land-gate/<NNNNNN>` on origin, one per landing in its
  final gate: its lane, start and paths (both names of a renamed file). The land
  slot could not serve: its claim comes before the wait in line, names no path,
  and ends at 60 min. Creating the ref takes the number, so the number is the
  start order and no box's clock decides it. A child of the push worker deletes
  the record when the worker ends or is killed.
- **The rule:** before its gate, and again before its push, a landing reads the
  records. One with a lower number and a path in common: it waits, gives its place
  in its box's land line to the next, then fetches, rebases and computes its paths
  anew. Only the higher number waits, so two never wait for each other. One that
  still waits has no record and holds nobody.
- **Never held:** a range with a `fix(ci)` or revert commit, and a lane whose brief says `Class: ci` (trunk red).
- **The end:** the other one landed, failed or died, or `env.land_hold.max_s`
  (5400 s, over the 75 min gate) passed: it goes on with one WARN line. If a whole
  box dies, its record stays: it counts until it is 2 x `max_s` old, and is then
  deleted by the next reader. Origin silent: one WARN line, no wait.
- **Seen in:** the push log, so `PUSH_CMD=status`, and `do_spl_land_slot`: who
  waits, for whom, on which files, since when that gate runs.
- **Paths that do not count** (`env.land_hold.skip_paths`): no file is in nearly
  every change. `e2e-shard-weights.txt`, one line per new browser test, leads
  each of the last three windows of 200 commits (22, 19 and 15); the next ones are
  written by hand (18, 19 and 15) and count. Two landings that share only the list
  go side by side, but the later one gates again, as the carry of 4f counts every path.
  The second list is `orc-shard-weights.txt`, the same for the orc tests (11 of the 200 commits up to cb807e66ad).

Test: `orc/tests/spl-land-hold.tst.sh`; red with `LAND_HOLD_RUN_DIR` on the code before it.

## 4n. A job that waited 48 h moves up one priority step (SPL-9908)

Owner HUM-10, 2026-12-28T16:07Z (msg `8e8916d1`, form `bcb5e6cc`, answer A):
"Yes, file it and queue it". Of the 55 jobs at priority 4 and 5 that morning, 51
had waited three days or more (the review, 07:20Z); on 2026-12-29T02:49Z, 48 of
69 rows move up by this rule, 43 of them to 2 (n = 1 read).

- **The rule:** a queued row counts one priority step higher after 48 h in the
  queue, and one more after each further 48 h, never above 2: a 5 is a 4 at
  48 h, a 3 at 96 h, a 2 at 144 h. Only a human makes a row priority 1. The step
  is cnf `env.box.spawn_priority.age_step_h` (`SPAWN_QUEUE_AGE_STEP_H`; 0 = off).
- **Where:** `spl_spawn_q_age`, in the one read every queue rule uses
  (`spl_spawn_q_rows_of`): the pick, PRIO-01, the claim, the graph.
  Nothing is written: the row carries its own number in `filed_priority` and its
  hub place in `hub_position`. `do_spl_spawn_queue` prints `4>3` and one `AGED`
  line; the web Queue tab shows the hub's numbers. `do_spl_lane_preempt` moves a
  resume ask by the hub's own order.
- **What counts as waiting:** from `enqueued_at`. Not the time held on `After:`:
  the clock starts when that landed and its `After-Delay:` ran. Not the time a
  topic is paused: the row keeps the steps it had at the pause. A row whose
  issue is on hold keeps its filed number (the hub's list, read once per 5 min;
  the time on hold counts once it is over: the hub gives no start of a hold). A
  hold on room, a box cordon, a vendor quota, a work window or PRIO-01 is waiting.
- **Two limits of what the hub records:** the hub gives an ask it paused with its
  discussion a new `enqueued_at` at the resume (spec 179), so its clock starts
  again there; and it keeps no end of a pause, so a row that stayed queued while
  a topic only its brief names was paused counts that pause once it is over.
- **Order:** inside a step the rows filed there come first, then the aged ones in
  the hub's order; review, takeover and LAND rows still go before author rows of
  the same step. A hand position (`queue_rank`) is kept: such a row takes the best
  number of the rows behind it, so none passes it by age, unless it is held itself.
- **It moves up in the order and holds nobody back:** the priority barrier (spec
  150 section 3.4.1) counts an aged row at its filed number (`spl_spawn_place_filed`:
  the tick, the fill, the claim, the grace time, the landings) and judges it by
  the number it has reached. So a row aged 4>2 that no box can start now holds no
  row filed at 3; when it is first in line and fits, it starts before them. It
  holds a row filed at 5, as the 4 it was filed at. An aged row that a priority 1
  row waits on counts as 1.
- **Undo:** `age_step_h: 0`.

Test: `orc/tests/spl-spawn-queue-age.tst.sh`; red with `SRC_ROOT` on the code before it.

## 4o. The land gate follows master between two test files (SPL-10281)

Owner HUM-10, t1 0cf29e1b, 2026-12-31: "Could we implement some kind of lazy
loading on the tests and perform the rebasement between the tests? In any case,
if something has gone to the master, it should be stable code." (msg
`7919a48a`); "sort some files in alphabetical order and just take the next one
in alphabetical order in some kind of a loop" (msg `8d01d30e`).

- **The rule:** the push worker's land gate takes a part's test files in
  alphabetical order, a batch at a time (orc: `ORC_TEST_JOBS` files). Before
  each batch it fetches master; when master moved and the tree is clean it
  rebases, and the next batch runs on the new code. The loop keeps its place.
- **Again, only what the newer commits touch:** a file that ran on an older
  base runs once more when the orc map picks it for the commits since that base
  (SPL-10322, `_ppw_affected`; in doubt every such file runs). A part
  that finished on an older base runs again through `_pp_run` (content cache,
  carry, or a run). A file the new base maps the change to is added.
- **A conflict** aborts the rebase and stops the run; the worker reports it
  as `REFUSED rebase onto <sha> conflicts`. A rebase that changes the gate's
  own code starts the gate over, once; when that second pass passes, the
  worker pushes the head it tested also when the pass rebased no more (it
  began on the head the first pass left; a HEAD moved by hand in between is
  still refused). At most `PRE_PUSH_FOLLOW_MAX` (5)
  rebases a run; then the run ends on the last base and the carried push does
  the rest. `PRE_PUSH_FOLLOW=0` is the undo.
- **Who follows:** only the push worker's land run (`PRE_PUSH_REF=master`
  with `SPL_PUSH_MASTER_STATE`); the hook's own run, a hand run and the land
  train do not. The gate log has one `file:` line per file (ran or repeat,
  its master sha, rc, the batch's seconds) and a last `follow: done:
  rebases=<n> repeated-files=<m>` line.
- **The deadline:** each batch runs under the smaller of the part's budget
  and the time left until the part's deadline (`_pp_budget <fn> <left>`), so
  no batch runs past it.
- **Today:** the orc part. orc-features, wui, wui-e2e and iac still run whole.
  The code: `csi-spl-iac/src/bash/run/check-pre-push-follow.func.sh`; test:
  `check-pre-push-follow.tst.sh`.
- **A plan that cannot fit** (SPL-10394): an orc plan whose weights over the jobs, times a box factor of 3, pass the part's budget runs only the always-run list and the touched orc files' tests; a land then needs a green workflow 10 run (pre-push-gate.md 1.4).

## 5. Open points for the panel and the owner

1. F2's rc 2 (57 holds a week on one box, a reviewer of the author's vendor)
   is left as a hold: it is the cross-vendor rule, the owner's. Whether F2
   should GO such a review under a recorded waiver is the owner's call, not
   this plan's.
2. F5's thresholds (45 min to prepare the revert, 60 min to land it) and its
   "one suspect lane" condition are proposals.
3. F3's train size (4) and wait (300 s) are proposals; R00 measures them.
4. F4 parks no process: a waiting lane keeps its window and its session (the
   40-window ceiling is unchanged). Parking the session itself is a later
   step if memory, not the cap, becomes the limit.
5. The measures need R00 first: every "before" above is the analysis's or
   this spec's one-box reading, with its n.
6. The spool sender (F2's `review-verified:` binding, R05 / R06) is as
   trusted as `spool-send.sh` makes it. It let a caller with no agent id, or
   any role seat, send as seat 1 (g-276's N1 on v0.3); SPL-7850 closed that:
   a sender sends only as its own proven id, seats included, a box job as
   any (`SPEC-spool-fleet-roles.md` 4.2.1).

<!-- version: 0.5 · updated: 2026-12-16 · last-edit: 2026-12-16T19:50:00Z -->
