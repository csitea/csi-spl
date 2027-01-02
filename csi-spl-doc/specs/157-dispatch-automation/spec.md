# Spec 157: Dispatch Automation — Deterministic Execution of Mechanical Dispatch Procedures

**Feature ID**: `157-dispatch-automation` · **Status**: Draft · **Epic**: SPL-2398 · **Issue**: SPL-3392  
**Created**: 2026-10-25 · **Lead**: a-213 · **Placement slug**: `c002-spec-157-dispatch-automation`  
**Changes**: a lane adds no version entry here or in a section: `git log` on this file and the issue key in each section say what changed and when (a `v0.n` in a section is an old label).  
**Related Specs & Docs**:  
- [prompt-rules-to-code.md](prompt-rules-to-code.md) (SPL-9979: which orchestrator and dispatcher prompt rules become code, the jobs, the proof a job needs before it deletes a prompt text, and the copies that disagree)  
- [SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md) (Fleet roles, 3-minute SLA, routing rules, lease failover, owner go gates, and asks ledger)  
- [spec 060 Role Rotation](../060-role-rotation/spec.md) (Hourly rotation, standby states, handoff files)  
- [developer-guide.md](../../doc/md/developer-guide.md) (Trunk branching, deploy lag, coding standards)  
- [rounds-rulebook.md](../../doc/md/rounds-rulebook.md) (R7 review line verification, cross-vendor requirements § 2.7.2, red controls)  
- [how-to-post.md](../../doc/help/how-to-post.md) (Post rules, poll forms, Rule 14 served ancestor, Rule 15 in-progress, Rule 16 Live proof, Section 4 clock times)  
- [lane-integration-rules.md](../../doc/md/lane-integration-rules.md) (Exit-clean ACCEPTED gate, git workflow)  
- SPL-7644 orchestration reports: [Panel A top-7](reports/panel-a-top7-orchestration-2026-12-10.md), [Panel B top-7](reports/panel-b-top7-orchestration-2026-12-10.md), [Evaluator A top-3](reports/top3-evaluator-a-c207-2026-12-05.md), [Evaluator B top-3](reports/top3-evaluator-b-c302-2026-12-06.md).

**Authority**: This document defines the architectural specifications, deterministic safety predicates, refusal invariants, execution topologies, red-control test suites, and build task decomposition for automating the mechanical dispatching actions identified by the owner and the dispatch team on 2026-10-25. Docs only; this specification introduces no immediate code, cron, or infrastructure mutations.

---

## 1. Context & Owner Mandate

### 1.1 The Owner's Direct Words
In topic `99ffa592-3717-4b9e-8a80-62c70456ceff` (`#spool-hub-ops`, prd tenant `t1`, HUM-10):
- **msg `a99676b7`**: *"Also, I would expect some kind of suggestions for improvements on the whole dispatching process. What could be automated to be done without any intelligence?"*
- **msg `1c8a754e`**: *"If he has not done that till now"* (addressing Grok's dispatching performance).
- **poll `6de8b12d`**: Asked whether to (A) grade Grok's 58 hours and build rules 1–6, (B) only grade Grok's 58 hours, or (C) build a 10-hour shadow mode.
- **msg `c9213bd2` (Answer A)**: The owner explicitly voted **Answer A**: *"Grade grok's 58 hours, and build rules 1-6"*.

### 1.2 Empirical Baseline: The 2026-10-25 Shift Measurement
On 2026-10-25, the active dispatcher (`c-002@sat`, post `6de8b12d`) recorded approximately **30 purely mechanical interventions** performed manually over a single operating shift:
1. Manually reading reviewer result messages, checking that the verdict was `PASS` and the git branch head had not moved, and sending a manual `GO` task to the author.
2. Manually inspecting landed commits on `origin/master`, diffing added/removed lines against the reviewed commit to detect rogue rebase modifications, checking GitHub Actions CI status, checking served `/version` (Cloud Run) and `/build.json` (Firebase Hosting) endpoints, and sending an `ACCEPTED` result to allow the lane to exit.
3. Reading newly placed reviewer seat briefs, extracting target author IDs and branches, and manually sending notification messages to each author lane.
4. Manually collecting commit SHAs, deployment proofs across dev/prd, and testing evidence to assemble the `**Live**` proof table demanded by `how-to-post.md` Rule 16.
5. Manually replying with acknowledgments when the owner clicked poll options in active discussions.
6. Manually typing UTC timestamps into status posts, which repeatedly resulted in human/model timezone transposition errors (e.g. typing local EET as UTC).

In parallel, `c-003@sat` (standby dispatcher, message `604472ca` / `17:17:10Z`) documented seven additional mechanical frictions:
- Standby seats being woken by unaddressed channel messages and routine test alerts that could be auto-archived.
- Lanes sending final reports to hardcoded dispatcher IDs rather than dynamically querying the live lease holder.
- Cross-box brief path fragmentation between `sat` and `<box-far>`.
- Repetitive ask bookkeeping (`ask_put`, `ask_ack`, `ask_close`) where task completion could deterministically close the ask.
- Manual drafting of standby handoff text when the queue, ask ledger, and hold notes already contain the complete state.
- Redundant and varied manual checks across lanes to determine if work is done.

### 1.3 The Problem: Cognitive Burden and Model Churn
LLM agents serving as dispatchers (`c-002`, `g-002`, `a-002`) are provisioned to make context-dependent evaluations: understanding human questions, breaking down ambiguous requests into specced work, assigning appropriate lane vendors, and handling unpredicted operational failures.

When dispatchers are forced to spend context tokens, prompt turns, and execution time executing static binary checks (e.g. `is git commit X an ancestor of master?`, `does diff line count match?`, `is CI status == success?`), three systemic failure modes emerge:
1. **Context Window Exhaustion**: A dispatcher's context window rapidly fills with git diffs, curl outputs, and repetitive notification logs, accelerating session degradation and triggering premature rotation.
2. **Turn Latency & Missed Pokes**: The dispatcher becomes occupied executing bash scripts for simple checks, delaying responses to inbound human posts beyond the mandatory 3-minute SLA ([SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md) § 3).
3. **Model Hallucination & Transcription Errors**: LLMs regularly misread hex SHAs, omit trailing whitespace, or botch timezone calculations (as seen on 2026-10-25 when `c-002` typed incorrect UTC hours).

**Design Principle**: Anything that can be evaluated as a deterministic predicate on disk or via API must be executed by a shell script or daemon. Model intelligence is strictly reserved for judgment, ambiguity, and human conversation (owner: *"the less intelligence, the better"*).

---

## 2. Architecture & Existing Foundation (State on origin/master)

```mermaid
flowchart TD
    subgraph ReviewAndLanding["1. Review & Landing Flow"]
        Rev[Reviewer Lane] -->|review line| R1[Rule 1: Review Watcher]
        R1 -->|Checks: cross-vendor, PASS rx, reviewer lifetime brief, owner-go files and brief line, branch tip| R1Check{All Predicates Pass?}
        R1Check -->|Yes: PASS & Valid| GoMsg[Send GO to Author & Append to automation.log]
        R1Check -->|FAIL verdict / Moved branch / Owner-go needed / remote log / docs no-test| Esc1[Hold: Escalate to Dispatcher]
        
        Author[Author Lane] -->|Pushes to master| R2[Rule 2: Accepted Closer]
        R2 -->|Reads msg_id & sha from automation.log| R2CheckLog{Review entry found?}
        R2CheckLog -->|No| Esc2[Hold: Escalate to Dispatcher]
        R2CheckLog -->|Yes| R2Recheck[Re-verify original review msg & journal transcript]
        R2Recheck --> R2CheckBranch[Verify all commits on lane worktree branch match reviewed patch-id set]
        R2CheckBranch -->|Extra unreviewed commit landed| Esc3[Hold: Escalate to Dispatcher]
        R2CheckBranch -->|All patches match, no extras, CI green, served| AccMsg[Send ACCEPTED auto... from Dispatch Holder]
    end

    subgraph QueueAndProof["2. Queue & Owner Interaction Flow"]
        QP[Seat Placer spl-spawn-place.func.sh:584] -->|Places reviewer seat| R3[Rule 3: Review Notifier]
        R3 -->|Parses brief: decorated cells & registry| AuthNotif[Notify Authors across boxes]
        
        OwnerPoll[Owner votes on Poll] -->|Spool delivery to dispatcher| R5[Rule 5: Poll Ack Daemon]
        R5 -->|Matches ^Poll: msg-id| AckPost[Post '**In progress**: noted.' & wake topic owner]
        
        DeployVerif[Landed Change + LIVE_CHECKED + LIVE_NOT_CHECKED] -->|Empirical record| R4[Rule 4: Live Proof Builder]
        R4 -->|Validates dev/prd ancestor + shas| LiveTable[Post **Live** table to Owner]
        
        AnyPost[Outbound Desk Post] -->|Pre-post filter| R6[Rule 6: Machine Time Injection]
        R6 -->|Token expansion & Section 4 syntax| FormattedPost[Post with Exact UTC Time]
    end
```

### 2.1 Existing Infrastructure on origin/master

The codebase already contains substantial verification primitives that Rules 1–6 must leverage and compose rather than rebuild:

| Component | Path on origin/master | Existing Capabilities | Missing Automation Gap |
|---|---|---|---|
| **R7 Review Line Check** | `csi-spl-orc/src/bash/run/spl-review-line-check.func.sh` | Strictly validates format of `review: <id>@<box> <vendor> PASS <40-hex sha> ran: ... \| read: ... \| log: <id>@<box>:<path>`, or in a commit message the box-free form `review: <id> <vendor> PASS <40-hex sha> ran: ... \| read: ... \| log: <id>:~/<path>` (SPL-5634: the commit-message sweep bans a box shorthand and a `/home/<user>/` path; a bare id's box is this box when its `registry.tsv` / `registry.retired.tsv` has a row of it and the log exists here, else another box, exit 2 (ids are reused across boxes), `~/` is read under the first home holding the path; rounds-rulebook.md 2.7.4). Requires test names in `ran:` (`_spl_review_line_names`: `*.tst.sh`, `test-*.sh` but not a `*.inc.sh` helper, `*.test.mjs`, `*_test.go`, `go test <pkg>`, `pnpm run <script>`, and for a csi-web lane a mocha `*.spec.js` by basename and `mocha <file or dir>` per operand of a `mocha` / `npx mocha` call, SPL-8961: the log must hold a mocha call naming that operand, the file itself or a path or `<stem>.spec.js` ending in it; and a Python unittest, `test_*.py` by basename or `python3 -m unittest <test_*>`, SPL-10210: both forms are one test, and the log must hold a command that runs it, `python3 ... test_x.py`, `python3 -m unittest ... test_x` or `pytest ... test_x.py`; a cat, sed, grep or `git show` of the file is no run). Reads the reviewer's session transcript and proves each test named in `ran:` appears in a command of that log once the review line's own text (a `REVIEW_LINE=` value, or `review: ... | log: ...` in a check, a post or a commit message) is cut from it; this does not prove the test executed, because a name inside another command (an echo, a grep, a cat) still counts, except for the mocha and Python kinds. Returns exit 2 if log is on a remote box (never fetched locally). Exits non-zero (exit 1 syntax fail / exit 3 missing) for docs-only reviews naming no module tests. | Invoked manually by dispatcher and called by `spl-done-claim-check.func.sh`. (Pre-push and push-master run `_spl_push_master_review_why`, which checks format, 40-hex sha, and log tag, not journal commands). Does not automatically trigger on inbound review messages, nor does it check branch head immutability, reviewer lifetime brief assignments, or cross-vendor rules. |
| **Lane Served Checker** | `csi-spl-orc/src/bash/run/check-lane-served.func.sh` | Evaluates lane landing and deployment: proves commit is on trunk (`git merge-base --is-ancestor`), author/committer identity (`%ae %ce`), absence of AI trailers (`Co-Authored-By:`, `Claude-Session:`), and served status on dev and prd via `do_check_deploy_lag`. Does NOT check commit subject issue key (`SPL-XXXX`). | Standalone read-only checker. Does not verify review branch patch-id equivalence against original reviewed commits, does not check issue keys, and does not emit `ACCEPTED`. |
| **Done Claim Checker** | `csi-spl-orc/src/bash/run/spl-done-claim-check.func.sh` | Checks lane done claims against repository trunk; uses `git cherry` patch-id comparison (`git cherry -`) to verify that rebased review-branch SHAs landed on trunk. A result with no sha that names a doc-store doc by a label (`doc id <uuid>`, `qto doc <8 hex>`, a `doc: <id>` line; spec 113: the DB is the source) is verdict `doc`: ledger, no note (SPL-5724); free prose never decides it, and a doc label beside a sha leaves the sha judged. With its switch on (SPL-9988), a job that commits nothing is `no-code` with no note, and a coding lane with no sha is asked itself before the holder is told ([done-claim-check.md](../../doc/md/done-claim-check.md) section 1.6). | Periodic cron audit; does not check for unreviewed extra commits landed alongside reviewed patches, and does not emit `ACCEPTED`. |
| **Trunk Push Action** | `csi-spl-orc/src/bash/run/spl-push-master.func.sh` | Detached background worker (`do_spl_push_master`). Enforces author identity, verifies R7 review line format on round rows (`_spl_push_master_review_why`), rejects unreviewed commits, handles fetch-and-rebase loops. | Does not verify semantic range-diff parity between reviewed SHA and rebased SHA after rebase conflicts. Does not emit `ACCEPTED`. |
| **Exit-Clean Gate** | `csi-spl-orc/src/bash/features/spawn-agents/scripts/kill-your-self-report.sh` | The `--gate` flag inspects `$SPOOL_ROOT/<id>/{inbox,archive}`. Performs case-sensitive prefix matching `[[ "$body" == ACCEPTED* ]]` (line 173) from an authorized sender: a role seat (`c-001..003` / `lease.conf` `LEASE_*`), the lane's spawner/reporter, or `HUM-n`. | The `ACCEPTED` message is manually authored and sent by a human or model dispatcher typing into a terminal. |
| **Desk Live Proof Validator** | `csi-spl-orc/src/bash/run/spl-desk-live-proof.func.sh` | Evaluates posts opening with `**Live**`. Enforces commit existence on `origin/master`, checks deployment lag via `_spl_served_env` on `dev` and `prd` (`git merge-base --is-ancestor <sha> <served>` per `how-to-post.md` Rule 14), and verifies presence of `checked:` and `not checked:` clauses per Rule 16. | Purely a validator/linter that rejects invalid posts. Cannot synthesize or format the Live proof markdown table from git, CI, and deployment state. |
| **Deploy Lag Checker** | `csi-spl-orc/src/bash/run/check-deploy-lag.func.sh` | `do_check_deploy_lag` queries live Cloud Run `/version` and Firebase Hosting `/build.json`. Accurately determines if a commit is served. | Queried manually by dispatchers during shift work. |
| **Unanswered Post Sweep** | `csi-spl-orc/src/bash/run/spl-unanswered-sweep.func.sh` | Sweeps active channel topics on an interval, classifying unanswered owner posts and escalating to the dispatch holder. | Standing cron sweep on interval; does not provide immediate sub-minute acknowledgment to poll answers. |
| **Seat Placer & Launcher** | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` | `do_spl_spawn_place` reads the queue from the hub DB (`do_spl_spawn_queue`) and launches lane containers/tmux panes via `spawn-window.sh` inside `spl_spawn_place_launch` at line 584. | Does not notify target authors when their designated reviewer seat is placed and launched. |

The dispatch check's `<workspace> OD seats` row (`do_spl_dispatch_check`, `spl_dispatch_check_tenant`) counts only the OD ids a fleet box runs, that is, ids the box seats (under any vendor letter) in at least one workspace the check read. An id the box does not run is an ok info row `<id>@<box> not run on this box`, never `GAP unseated` (SPL-8507; test `csi-spl-orc/src/bash/tests/dispatch-check-od-not-run.tst.sh`). The desk tick's own OD-seats item comes from `do_spl_dispatch_subscribe`'s `UNSEATED` line, which uses the same rule: subscribe reads every workspace first (in the one proxy session), then judges each one, so an id the box does not run is a report-only `NOT-RUN <workspace> <id>@<box>` line and no tick GAP, while an id the box seats in another workspace and this one misses stays `UNSEATED` and the GAP (SPL-8597; tests `dispatch-subscribe.tst.sh` case 12, `dispatch-tick.tst.sh` case 5b). When a workspace fails to read, subscribe judges no `NOT-RUN`: the unread workspace may be the one that seats the id, so a missing seat stays `UNSEATED` and the run fails (rc 1; case 13). `do_spl_dispatch_check` does the same: after a partial read its `<workspace> OD seats` row judges no `not run on this box`, the missing id stays `unseated` and the GAP, and the check fails (SPL-8630; `dispatch-check-od-not-run.tst.sh` C4, C4b).

---

## 3. The Six Core Automation Rules

### Rule 1: Automated GO After Review Approval

> **Objective**: When a designated cross-vendor reviewer approves a lane's work with `PASS`, immediately append an audit entry (`PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>`) into `$SPOOL_ROOT/dispatch/automation.log` and emit the authorization token (`GO <sha>`) to the author lane without human or model intervention, provided the code has not changed since the review, the reviewer is confirmed via `$SPOOL_ROOT/<reviewer-id>/lifetime/brief.md`, and the author brief contains no unapproved owner-go keywords.

```mermaid
sequenceDiagram
    participant R as Reviewer Lane
    participant S as Spool Inbox
    participant W as Rule 1 Watcher
    participant G as Git Remote / Local Repo
    participant L as automation.log
    participant A as Author Lane
    participant D as Dispatcher

    R->>S: Result msg: review: ... PASS <sha> ran: ... log: ...
    W->>S: Inbound review message detected
    alt Verdict != PASS (e.g. FAIL)
        W->>D: Escalate FAIL verdict to Dispatcher (no GO, no automated REJECT)
    else Verdict == PASS
        W->>W: Validate cross-vendor (§ 2.7.2)
        alt Same vendor
            W->>D: REFUSE: Reviewer shares vendor with author
        else Cross-vendor OK
            W->>W: Verify reviewer brief at $SPOOL_ROOT/<reviewer-id>/lifetime/brief.md
            alt Unplaced reviewer or author not in brief table
                W->>D: REFUSE: Reviewer unplaced or author not assigned in brief
            else Reviewer Validated
                W->>W: Check the changed files against the owner-go path list and the author brief for a Needs-owner-go line (spec 206 section 2.19)
                alt Owner-go file or line found without verified Owner-go token
                    W->>D: REFUSE: Requires Owner Go per SPEC-spool-fleet-roles § 1.2
                else Safe Task Scope
                    W->>W: Run do_spl_review_line_check
                    alt Remote box log / check failure / docs-only (no test in ran:)
                        W->>D: REFUSE: Log check failed, remote log, or docs-only no-test
                    else Journal Check PASS
                        W->>G: Resolve branch origin/review/<slug> (or author branch)
                        alt Branch HEAD != <sha> (Author pushed changes)
                            W->>D: REFUSE: Branch moved past reviewed commit
                        else Branch HEAD == <sha>
                            W->>L: Append: PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>
                            W->>A: spool-send --kind task --body "GO <sha>"
                            W->>D: Audit log: Automated GO sent to author
                        end
                    end
                end
            end
        end
    end
```

#### 1. Trigger
- An incoming spool message of kind `result` or `note` arrives in the dispatch holder's inbox (or dedicated review task) containing an R7 review line matching regex:  
  `^review:[[:space:]]+([acgmq]-[0-9]{3,})@([A-Za-z0-9._-]+)[[:space:]]+([a-z]+)[[:space:]]+(PASS|FAIL)[[:space:]]+([0-9a-f]{40})[[:space:]]+ran:[[:space:]]+(.*)[[:space:]]+\|[[:space:]]+read:[[:space:]]+(.*)[[:space:]]+\|[[:space:]]+log:[[:space:]]+([^[:space:]@]+)@([^[:space:]:]+):(/[^\s]+)$`

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Verdict & Non-PASS Predicate**:
   - The verdict field must literally equal `PASS`.
   - **Critical**: `_spl_review_line_syntax` accepts `PASS` or `FAIL` (a `FAIL` must name at least one defect `W<n>`, else `SYNTAX FAIL`; SPL-4251), so a reviewer can write the verdict it means. If the verdict is `FAIL` (or anything other than `PASS`), the script MUST NOT execute `do_spl_review_line_check`, and MUST NOT emit a `GO` or send an automated `REJECT`/send-back. It immediately logs the failure and escalates directly to the dispatcher (judgment preserved).
2. **Cross-Vendor Verification**:
   - The reviewer's vendor (derived from reviewer ID prefix or registry record) must strictly differ from the author's vendor per `rounds-rulebook.md` § 2.7.2 (`same vendor = 0`). If author and reviewer share the same vendor, refuse and escalate to the dispatcher.
3. **Placed Reviewer Seat Verification (Resolves N5, X5, Y3)**:
   - Author briefs do not name a specific reviewer ID (they specify only requirements such as "a claude seat reviews it").
   - To strictly verify that the reviewer was legitimately placed for this specific review duty, Rule 1 reads the placed reviewer's brief directly from disk:  
     `$SPOOL_ROOT/<reviewer-id>/lifetime/brief.md`.
   - **Provenance & File Mode**: This brief copy is written by `spawn_record_brief` in `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh:398-404` (invoked during `_spawn_brief_step` in `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh:423`) with permissions mode `0664` (owned by the repo OS user, group `spool-agents`).
   - **Threat Model**: Because the brief file is mode `0664` and writable by group `spool-agents`, it provides reliable seat evidence against misconfigurations, stale sessions, and unassigned reviews, rather than cryptographic immunity against same-UID tampering. (The hub queue DB record `placed: <ID>@<box>` provides the secondary canonical placement record).
   - Rule 1 verifies that `$SPOOL_ROOT/<reviewer-id>/lifetime/brief.md` exists, is non-empty, and contains the author `<author-id>` in its target review table row (`| author | branch | sha | task |`).
   - If the file is missing or the author is not listed, REFUSE: `REFUSED: unplaced reviewer or author not assigned in reviewer brief` and escalate.
   - If the brief has one author but names neither the reviewed sha nor the task (a delta re-review on a later sha, SPL-5128), it is still REFUSED, rc 3, with the true reason: `reviewed sha <sha> and task <task> are not in <brief>; its author is <id>`. A sha the brief does not name never gets the GO.
4. **Owner-Go Scope & Verification (Resolves N5, X1, Y5, Z2)**:
   - A change needs the owner's go by the files it touches (terraform, access rights, keys: the cnf list `env.box.review_go.owner_go_paths`) or by a line `Needs-owner-go: <why>` in its author brief. Rule, measurement and limits: spec 206 section 2.19 (owner HUM-10, msg 4e58b74e, SPL-9744). It replaced the scan of the brief for ten words (apply, `DRY_RUN=0`, `ENV=prd`, IAM, billing, ...), which held 201 of 217 changes that touch no such file.
   - In plain words (owner HUM-10, 2026-12-30, msg e5a70a0a: "no more false stops of finished changes because of one word in a text"): a word in a brief never stops a finished change. When the GO goes out and the brief has one of the old words, the log gets one WARN that names them (SPL-10218). The coding brief template and the dispatcher's brief name the `Needs-owner-go:` line.
   - Rule 1 then checks that an explicit `Owner-go: <msg-id>` line exists in the author brief, and verifies that `<msg-id>` represents an authentic authorization message from human owner `HUM-<n>`.
   - **Default Refusal Invariant**: without a verified `Owner-go:` line, and when the files or the list cannot be read, Rule 1 strictly REFUSES (rc 4) and hands off to the dispatcher, naming the file or the line.

5. **Review Line & Journal Execution Check (Resolves Minor item)**:
   - For `PASS` lines, execute `do_spl_review_line_check REVIEW_LINE="<line>"`.
     For an agy PASS it also refuses a changed code line that stood only in the
     cut middle of a tool output (`MISSING SHOWN`, exit 3; spec 206
     `two-reviewer-split.md` section 5.1, SPL-9576).
   - **Remote Log Handling**: If the reviewer's log is on another box (e.g. `<box-remote>` while check runs on `sat`), `do_spl_review_line_check` returns exit code 2 (`REFUSED the log is on box...`). Remote logs are never fetched locally. The check must either be dispatched to run on the reviewer's box or refused and escalated to the dispatcher. It must never attempt to read remote paths locally.
   - **Docs-Only Reviews with No Tests**: `do_spl_review_line_check` requires test names in `ran:` (`_spl_review_line_names`). A documentation or specification review (such as a review of `spec.md`) runs commands like `git diff` or hygiene checks without `.tst.sh` test files, returning `SYNTAX FAIL no test names found in ran:` (or exit 3 if missing). Therefore, docs-only reviews exit non-zero and automatically escalate to the dispatcher (judgment preserved). Automated `GO` applies strictly to reviews containing verified module test executions.
   - For local logs with tests, exit code must be 0 (confirming syntax, log ownership, and that all tests named in `ran:` were executed).
6. **Git Branch Immutability Check**:
   - Resolve author branch ref on `origin` (e.g. `origin/review/<slug>` or worktree branch).
   - Fetch fresh ref: `git fetch -q origin <branch>`.
   - Resolve tip commit: `git rev-parse origin/<branch>`.
   - The resolved commit SHA must exactly match the 40-hex `<sha>` from the review line.
7. **Author Liveness Check**:
   - Author lane must exist and be active in `$SPOOL_ROOT/<author-id>` or the fleet registry `$SPOOL_ROOT/registry.tsv`.
8. **Authoritative Review Record Emission (Resolves N1, X2)**:
   - Upon successful verification of all predicates 1–7, Rule 1 appends an authoritative audit entry to `$SPOOL_ROOT/dispatch/automation.log`:  
     `PASS <timestamp> <msg_id> <task_id> <author_id> <reviewer_id> <40-hex-sha>`  
   - This log entry records the exact review message ID `<msg_id>` and verified SHA consumed by Rule 2.

#### 3. Refusals & Escalations (Model/Human Judgment Preserved)
- **Verdict == `FAIL`**: The script logs `REVIEW FAIL for author <id>` and escalates to the dispatcher. It sends NO `GO` and NO automated `REJECT`.
- **Same-Vendor Review**: Refuses auto-GO (`REFUSED: reviewer shares vendor with author`). Escalates to dispatcher.
- **Unassigned or Unplaced Reviewer (X5)**: Refuses auto-GO (`REFUSED: unplaced reviewer or author not assigned in brief`). Escalates to dispatcher.
- **Owner-Go File or Line Lacking Token (X1)**: Refuses auto-GO (`REFUSED: task touches protected scope without Owner-go token`). Hands off to dispatcher.
- **Branch Head Divergence**: If `git rev-parse origin/<branch>` != `<sha>`, author pushed additional commits during/after review. Script logs `REFUSED: branch moved past reviewed sha` and halts. Re-review is mandatory.
- **Journal Check Failure, Remote Log, or Docs-Only No-Test**: If `do_spl_review_line_check` exits non-zero, refuse auto-GO and alert dispatcher.

#### 4. Execution Location & Cron Installation (Resolves N10, X6)
- Named action `do_spl_review_go` in `csi-spl-orc/src/bash/run/spl-review-go.func.sh`, executed on a 60-second cron on the active dispatch box or invoked upon spool inbox review results.
- **Cron Installation**: Installed by `csi-spl-orc/src/bash/run/spl-review-go-install-cron.func.sh` under the OS user configured by `env.box.box_agent_user` (defined in `csi-spl-cnf/csi-spl/prd.env.yaml:242` and `prd.env.json:316`).
- The action queries `do_spl_dispatch_lease show` (read-only); if the local machine does not hold the dispatch lease, it exits 0 immediately without mutating state. Does NOT modify or touch `spl-dispatch-lease*`.

#### 5. Test Plan & Red Controls
- **Test File**: `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`
- **Red Controls**:
  1. *FAIL verdict*: Feed review message with `FAIL` -> script exits 1, asserts no `GO` emitted, asserts no `REJECT` emitted, asserts escalation logged.
  2. *Same vendor*: Feed review line where author and reviewer are both `claude` -> script exits 2, asserts no `GO` emitted, logs `REFUSED: same vendor`.
  3. *Unassigned reviewer (X5)*: Feed review line where author is not listed in reviewer brief table -> script exits 3, asserts no `GO` emitted, logs `REFUSED: unassigned reviewer`.
  4. *Owner-go scope without token (Resolves X1, Y5, Z2)*: Feed review of a sha that changes a `.tf` file, its brief lacking an `Owner-go:` line -> script exits 4, asserts no `GO` emitted, logs `REFUSED: task touches owner-go scope`.
  5. *Branch head moved*: Branch ref points to commit different from `<sha>` -> script exits 5, asserts no `GO` emitted, logs `REFUSED: branch moved`.
  6. *Remote box log*: Reviewer log path on remote box -> script exits 6, asserts no local file read attempted, logs remote execution requirement.
- **Green Pass**: Valid cross-vendor `PASS` from assigned reviewer on immutable branch with verified journal and no unapproved owner-go file or line -> script exits 0, writes `PASS ... <sha>` to `automation.log`, and executes `spool-send.sh --kind task --body "GO <sha>"`.

#### 6. As built (row B4, SPL-4101)
- **Where the review is read**: the spool of every dispatch seat of the box, `$SPOOL_ROOT/<seat>/{inbox,archive}` (which seats: "Which mailboxes are read" below) (reviewer briefs say "send to the author, cc the dispatch lease holder"), messages of kind `result` or `note` newer than `REVIEW_GO_MAX_AGE` (60 min), whose `from` (bare id) is the reviewer the `review:` line names. A relayed or quoted copy from anyone else is not read. `REVIEW_GO_MSG=<file>` checks one message and returns its exit code.
- **The author** is not in the review message: it is the `author` cell of the reviewer's `$SPOOL_ROOT/<reviewer>/lifetime/brief.md` table row (`| author | review branch | sha | ... | task |` and its variants) whose sha / head / commits cell abbreviates the reviewed sha, else whose task cell is the message's task. The same row gives the branch and the task the GO is sent on.
- **A retired reviewer, a prose brief** (measured on sat 2026-10-28, n=61 review messages in 12 h: the table-only reader planned 0 GO, 47 rc 3): a retired seat's `lifetime/` dir is gone, so the brief is `dispatch/briefs/<slug>.md`, the slug being the `title` of its live `agents/<id>.json` or its newest `agents/retired/<id>.<spawned>.json`; when that file does not exist and exactly one `dispatch/briefs/hand-<box>-<slug>.md` does, that one (a hand placement pins the box in the brief's name, the window title drops it; zero or several: no guess, SPL-5645). Placement briefs name the author in prose (`Author c-805@<box> (claude)`, `Branch `review/<slug>``): with no table row, the brief must name exactly one author and hold an abbreviation of the reviewed sha or the message's task (ids are reused across boxes and over time: a brief naming neither is another seat's, rc 3). A brief with a line-start `Author: <id>` line names its author(s) on those lines only, for the row and for the rc 3 reason alike; an "author <id>" in its prose elsewhere is context (bug round 23 row 01: a reviewer brief with `Author: c-981@<box>` that also named another lane's "author c-414" read two authors and held rc 3 "author not assigned"). Two `Author:` lines with two ids are still not one author (rc 3); a brief with no such line reads the prose form. An author on another box has no `lifetime/` brief here: the reviewer brief's `Author brief: $SPOOL_ROOT/dispatch/briefs/<slug>.md` line (or `Author's brief:`, SPL-5793) is read instead (no other path), else the lane map (next bullets), else rc 7. The same 61 messages then planned 2 GO (both reviewed PASS lanes whose brief has that line), 17 rc 7 (an author on another box, no `Author brief:` line), 24 rc 3 (reviewers on another box, ids reused). The prose branch is, in order: `Branch `<b>``, a bare `review/...` or `wip/...` name, a backticked `` `origin/<b>` `` (never `origin/master`, `main` or `HEAD`); one leading `origin/` is stripped. An empty field of the row (no branch, no author box) never takes the next field's value: the readers split it on `\037`, not tab, which is IFS whitespace and collapses (SPL-5612: three PASSes held rc 5 on the task id or on `refs/heads/origin/...`).
- **A FAIL is a FAIL wherever it is written** (SPL-4251): until the line check took `FAIL` in the header, g-161 had to send `grok PASS <sha> ... read: JUDGMENT FAIL W1 ...` (msg 95d5ed90, spec 155 B5). A `PASS` header whose `read:` says FAIL as a verdict (`JUDGMENT|VERDICT|OVERALL|REVIEW FAIL`, or `FAIL W<n>`) is rc 1 like a `FAIL` header. A count is no verdict: measured on one box over 242 `PASS` lines since 2026-10-22, the bare word `FAIL` outside a count was in 36 (red controls), the verdict form in 1: g-161's message of 2026-10-29T01:04:50Z (that box's copy: msg 37b6d545).
- **Every required review seat, then one GO** (SPL-4251): a web UI row with new locale strings is placed with two reviewers for the same sha, the cross-vendor code R7 and an agy review of the strings (fleet language rule: agy has the final word on multilingual text), e.g. `c002-s155-b5-grok-reviewer.md` and `c002-s155-b5-agy-strings.md`, both naming `Author c-049@<box>` and branch `review/s155-b5-wui-shell` at `cf7ac03c1271...`. A verified PASS therefore sends the GO only when no other review seat waits: every other `dispatch/briefs/<slug>.md` (not the reviewer's own by slug or content) whose row, matched by the reviewed sha only, names the same author must already have its verified PASS recorded as `WAIT <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha> <slug>`. While one has none, this PASS is written as such a WAIT line (rc 10; the holder told once, and the message checked again on each later run, see the record below) and the last seat's PASS sends the one GO and the one `PASS` record (Rule 2 reads only `PASS` rows). A seat placed or queued counts as soon as its brief is in `dispatch/briefs`. It fails closed: a sibling seat that never sends a PASS checkable on this box (its log on another box: rc 6) keeps the GO with the dispatcher, whose hold note names the waiting slugs. A brief that names the reviewed sha only as the base of a later change is no sibling (SPL-10260): when its line-start `Head:` line (outside a code fence, read up to the first `(`) holds another full 40-hex sha and no such line names the reviewed one, one INFO line names the brief and its head and the GO does not wait for it; with no `Head:` line, or no full sha on it, it is still waited for. A re-review of a new sha needs briefs naming the new sha.
- **A reviewer retired before the GO run, a title that is no slug** (SPL-8981; a-398@sat for SPL-8919, 2026-12-22, n=1): a single-use seat sends its PASS, then its own `/exit-clean` retires it (`agent-id-retire.sh` moves the spool dir whole to `.retired/<id>.<spawned-utc>[.<n>]/`; a-398 PASS 06:20:45Z, retired 06:21:44Z, the dir named for its spawn 05:23:35Z), so the GO run finds no `lifetime/brief.md`; and its identity `title` was `R7 SPL-8919`, no slug, so neither `dispatch/briefs/<title>.md` nor its own slug resolved: rc 10 on its own dispatch brief read as another seat while the dir was live, then rc 3 on the gone lifetime path. The seat's dir is retired only after its verdict was sent, so the retire stays. On this box, with no live lifetime brief, the newest `.retired/<id>.*/lifetime/brief.md` is the brief when its row places an author for the sha or task and its `Placement slug` is the seat's: the identity title (bare or `hand-<box>-`), or, when the title is no slug, a `dispatch/briefs` copy of that slug whose row names the same author; else the lookup goes on as before (rc 3 when nothing matches). The seat's own slug is then that `Placement slug`, and, for a live seat whose title and worktree branch give none, the `Placement slug` of its lifetime brief. Test: `spl-review-go.tst.sh` case 66.
- **A re-placed seat waits for nothing** (SPL-4316; c-001@sat msg 7f1bd557, n=1): a seat that fails 2 tries is closed, retired and re-placed on another vendor under another slug (m-874 `c002-s154-b5-mistral-reviewer` by g-636), and its brief stays in `dispatch/briefs`, so until this rule the replacement's PASS logged a WAIT for it that never cleared. A sibling seat is gone, and no longer waited for, when every identity record whose `title` is its slug is a retired one (`agents/retired/<id>.<spawned>.json`, written by `agent-id-retire.sh` when the window closes; that is the signal, because it is the one record on the box that ties a slug to a seat and says the seat ended) and none is live (`agents/<id>.json`), and none of those ids sent the holder (`inbox/`, `archive/`) a review line for the reviewed sha. Not chosen: `registry.retired.tsv` (no slug), the queue row (on the placing box) and a later brief for the same sha (a second seat beside it reads the same). It still waits for a seat placed but not yet spawned (no record), live, re-used under the same slug, or retired with its PASS or FAIL in a dispatch seat's spool (a PASS not yet checked would otherwise send a second GO; a FAIL stays the dispatcher's). The skip is logged `INFO review seat <slug> (<ids>) retired with no review line for <sha12>`. A claude or agy record's `title` is empty (SPL-6810: its session name is the bare id; n=30 retired records 11-01..11-02, claude 19/19 and agy 1/1 empty; c-110@sat 2026-11-29 for SPL-6750), so a seat is also the id of a lane branch `<id>-<slug>` (a `hand-<box>-` prefix and a `-<n>` suffix allowed) in the repo's reflog: the spawn makes that branch for every vendor and a rotation keeps it (it starts `<id>-rotate`). That id counts as gone when it has no live record and a retired record spawned (its `<spawned>` or `updated_at`) no earlier than the branch was created; an older record is an earlier lane of the id, which is then still spawning. Not chosen: a slug field written into the record (claude's and agy's existing retired records would still not carry it) and the worktree's checked-out branch (a rotation moves it to `<id>-rotate`). **A seat that died on another box** (SPL-10352; c-003@sat 2027-01-01, n=1: a restart of its box ended a-395, the reviewer of SPL-10344, with no verdict; its replacement's PASS waited 17 minutes, until the old brief was renamed by hand) has neither record nor branch on the holder's box. It is gone, and the skip is logged with its `<id>@<box>`, when all of this holds: every lane map row of its slug (branch `<id>-[hand-<box>-]<slug>`, matched with the row's box, since one id is two seats on two boxes) is `done`, for 5 minutes or more; no dispatch seat here holds a review line of it for the sha; and role seat 1 of its box sent a dispatch seat here the reaper's note `Seat <id>@<box> died together with its window ... Slug <slug>` (`agent-id-reap.sh`, SPL-7919): a message of kind `note` whose body starts with that text; a message that quotes it, on any line, or of another kind is no such note. The `done` row alone proves nothing: `/exit-clean` after a verdict and `--retire` of a dead seat write the same row, and both asks read `placed: <id>@<box>`; the note is sent only for a seat with no window, no process and no done mark. The 5 minutes cover a seat that was started again after its note and whose verdict is still on its way; the times cannot tell such a seat from a dead one, since both have the note before the `done` row (a-395: note 12:45:02Z, its retire 12:57:11Z) and the lane map keeps only the last write. Done rows with no such note still wait, and one INFO line names the brief to rename when the seat gave no verdict. The hub silent, its list cut, no row or a live row: it waits as before, and a two-seat half still needs a PASS of its own half.
- **A never-placed seat waits for nothing** (SPL-8024; c-002, confirmed by c-001 msg 816a2750, n=2 on 2026-12-15): the R7 of SPL-7994 and of SPL-8012 moved from agy to grok, and the agy seats' spawn asks were declined (e19dfcc5, f53033e7), so they never spawned. Their briefs stayed in `dispatch/briefs`, so the grok PASS (g-222 ae538087, g-226 c313a8f5) logged a WAIT that nothing would ever clear, and the GO was sent by hand both times. A sibling seat with no identity record and no lane branch for its slug (the "not yet spawned" case above) counts as gone when the hub's spawn asks of every state (read as `do_spl_asks_open` reads them, `spool ask list --all`) hold one whose `placement` is `<vendor>:[hand-<box>-]<slug>`, and every such ask is `declined` or `dead`. An ask for the slug that is `open`, `acked`, `queued` or `paused` (it may still be placed) or `done` (placed: its seat has a record somewhere), no ask for the slug at all (a hand placement raises none), or a hub that does not answer: it still waits, as before. The skip is logged `INFO review seat <slug> was never placed (ask <id8> <state>, no identity record)`.
- **A reviewer on another box** (the `PLAN HOLD msg a148700d (rc 3)` of a reviewer on box B seen from the holder's box A): intended, holder box only. Its identity record and lifetime brief are on its own box, and even with the brief found its session log is there too, so the journal check is rc 6 (never fetched). Such a review stays with the dispatcher.
- **A check on another box is done there** (spec 206 F2, rows R05 / R06, SPL-7833; one box's `automation.log` 2026-12-05..12: 53 rc 6, 26 rc 7 and 9 cross-box rc 3 of the week's holds were a reviewer or an author on the other box, each then checked by hand). Every box that does not hold the lease runs `do_spl_review_verify` (row R05), which reads every live agent's outbox, inbox and archive and every retired agent's outbox (`.retired/<id>.<spawned-utc>[.<n>]/outbox`, SPL-8328: a single-use reviewer retires before the next run): for a PASS line whose reviewer or author is on that box B it runs `do_spl_review_line_check` there and sends the holder `review-verified: <msg_id> <sha> line=ok|rc<n> author-brief=<sha256|none> [author=<id>@<box>] [branch=<branch>] [task=<task>]`, a second line `review-line-sha256: <sha256 of the review line>`, then the author brief's text. The line check reads the sha in the first repo that holds it, this checkout and then each clone on B that `spl_landed_repo_rows` names, never fetched (SPL-10305; 3d008645 and 381a7c81 of the box settings repo read rc 1 against csi-spl and rc 0 in their own repo); a sha in none is `line=rc1` with a third line `line-reason: the sha is in no repository known on this box (B): not a wrong line`, which names no repo. One note per verdict, not per message (SPL-8831; deb's `review-verify.log` 2026-12-21: 3 VERIFIED notes for one verdict, b2e00deb / b871cf53 / 923af993, the same on SPL-8761, and the holder twice asked a reviewer to resend): a reviewer copies its verdict to the holder, the author and c-001, one msg_id each, so the verifier keys a note on `<reviewer>@<box>:<sha>:<verdict>:<sha256 of the review line>`: only the same line is a copy, a corrected line gets its own note whoever holds the lease (SPL-10357; a log row without the line's sha256 covers every line of its verdict); the note names the copy whose `to` is the lease holder (else the oldest copy), its log row carries `key=<key> copy=holder|other`, the other copies are logged `VERIFIED <ts> <msg_id> <sha> dup-of=<noted msg_id> key=<key>` and send nothing; every copy whose `to` is the holder (a resend to it, or one seen only after a note named another copy) still gets its own note; a failed send of a key sends no other copy that run. Review-go reads such a note only when its spool `from` (never a box named in its text) is role seat 1 of B, `[acgmq]-001@B` (any vendor letter: the holder cannot read B's `lease.conf`; another agent of B, seat 2 or 3 of B, a bare id or seat 1 of another box is ignored), in the inbox or archive of any dispatch seat, not only the current holder's (SPL-8919; deb 2026-12-21, n=3: notes sent to c-003@sat were missed after the lease moved to c-002@sat and resent by hand): the holder, `LEASE_MASTER` and `LEASE_FAILOVER` of `lease.conf`, and every role seat 2 or 3 of any vendor letter with a spool dir on the box (`_spl_review_go_vseats`), never another agent's spool, for the same sha and the same msg_id, or another copy of the verdict (SPL-9193; SPL-9085 on 2026-12-23 and SPL-9319 on 2026-12-24: the note named the author's copy, the dispatch seat held the other one, and the GO waited for a second note by hand): the note's second line is the sha256 of the received message's own review line, so reviewer, sha, verdict, `ran:` and `log:` are the same bytes and the note's `line=` result carries over unchanged. A copy whose review line differs is not covered and waits as before; a note for the received msg_id goes before any other copy's; a note without that second line (an older verifier) counts for its own msg_id only (and matching `task=` when present, else spool `task_id` matching the review task across `spool-fleet-relay.sh`'s `uuid5(NAMESPACE_URL, "spool-task:" + name)` mapping on either side; or, without `task=`, literal `review-verify` or its relayed `uuid5(NAMESPACE_URL, "spool-task:review-verify")` `c0214d07-fc22-5ff7-bf61-571ddd64586a`), newest first. B is the message's `from` box for [3] (the reviewer's brief), the row's author box for [7], the line's reviewer box for [6]. Then: [3] takes the note's `author=<id>@<box>` and `branch=<branch>` (a note without `author=` holds rc 3), and every later check ([2], [7], [4], [6], [12], [5], [10]) runs on them; [7] takes the carried text when its sha256 (with up to 3 newlines the sender's `$(cat)` cut) is `author-brief=`, else rc 7, and the owner-go scan [4] and C4 [12] read that text; [6] takes `line=ok`, while `line=rc<n>` holds rc 8 (a remote line check cannot say DOCS-ONLY, so C4 always runs). With no such note yet the message waits: nothing is logged or sent and it is not marked seen, so each run checks it again until it is `REVIEW_GO_VERIFY_WAIT` minutes old (default 20, by its `ts`; it must stay below `REVIEW_GO_MAX_AGE` or the message would leave the scan unheld), then it is held as before with "no review-verified note ... within <n> min". `REVIEW_GO_REMOTE_VERIFY=0` reads no note: the rc 3 / 6 / 7 holds come at once, as before. The 20 min is this row's proposal (R05's cron runs every 5 min); the spec names no number for it.
- **A cross-box reviewer, an author retired on a third box** (SPL-8969; SPL-8931 on 2026-12-22, n=1: CODE seat a-712 on box B PASS, B's role seat 1 sent `review-verified: ... author-brief=<sha256> author=c-909@<box C>`, c-909 retired, the holder on box A held rc 7 waiting for C's note, which C cannot send: C's verifier answers only a line of a reviewer on C). When [3] came from B's note, [7] first reads the reviewer's placed brief on this box: `dispatch/briefs/<slug>.md` of the reviewer's placement slug (the standing table, the lane map, the asks' `placed: <id>@<box>` record or a `review-<slug>` task), whose row names that author on that author box for the sha or task. The file its `Author brief:` line names (the rules of the `Author brief:` bullet above) is the author brief only when its sha256 is the note's `author-brief=`; a mismatch, `author-brief=none`, no such line, no such brief or a row of another author or box waits for C's note as before, then holds rc 7. The other checks ([2], [4], [6], [12], [5], [10]) run unchanged, [4] and [12] on that file (`_spl_review_go_xbox_abrief`).
- **An open W in a PASS is rc 13** (spec 206 F2 target 4, row R06): a `PASS` line whose `read:` names a blocking finding `W<n>` that it does not close is held rc 13 before the placement checks. The `read:` part is normalised first: every Unicode whitespace run (a tab, a no-break space) is one space and the case is folded, so `W1`, `w1`, `W 1`, `W  1`, `W<TAB>1` and `W<NBSP>1` all read W1. It is cut into clauses at `;`, a sentence's `. ` and a `,` not followed by another ref. A `W<n>` is a finding only where a finding line starts: at a clause's start, or after `, `, `; `, `: ` or `. ` (markup `*`, a backtick, `>` or `-` may come first), as the first ref list there; a `W<n>` inside free text, such as a red-control count `3 fail (the W1 cases) with <sha> funcs`, is no finding (SPL-8492). A W is closed only when closed, folded, fixed or resolved follows the ref list that holds it (`W1-W3`, `W1..W4`, `W1/N1/N2`, `W1 W2 N1-N4`, `W1, W2 and N1`; between them only `of <id>`, a `<file>:<line>`, `is`, `are`, `now`, `all`, `been`, `verified` or `repros`), with no negation (not, no, never, cannot, nor, without, n't) before that word in its clause. Read on 571 distinct PASS lines of one box's spool archives since 2026-12-01: `W1-W3 closed`, `W1-W4 folded cleanly`, `W1 W2 N1 resolved`, `W1-W3, N1-N6 closed`, `W1 <file>:<line> fixed` pass; `W1..W5 blocking`, `W1 <file>:<line> ...`, `W1 isn't closed`, `W1 cannot be closed` and `W1 open, W2 closed` (W1) hold. A ref list that leads `control:` and whose sentence (up to `;` or `. `) then says `green on head`, with no negation, is closed too: its red control proved it fixed (SPL-8911, hold 9170f847: `W1 control: head with the 76e9e4647 ...: 1 failure (...), green on head.`). A W named beside an unrelated close, or with its details after the close word, holds too (the safe side: a hand GO; 54 of those 571 lines hold, 53 under the reader before). The docs-only path's rc 13 (a change set outside `*.md`) is that path's own code; the two never meet on one message.
- **An author on another box, its own lane's brief** (SPL-5793, bug round 11 row 01; 36 rc 7 holds 2026-11-11..15, every one "author X has no brief on this box"). After the `Author brief:` line, the author's brief is a lane map brief of `<author>@<author box>` tied to the review (it names the review branch or abbreviates the sha), else the lane's OWN placement brief: every lane map row of `<author>@<author box>` names one branch, `<author>-<slug>`, its `issue_key` is the reviewer brief's first `Issue: <KEY>` line, and `dispatch/briefs/<slug>.md` exists; it needs no other tie, because the placement wrote it for that lane of that issue. Never an untied brief of another lane of the same id: the hub keeps ONE lane row per `id@box` (rdb `0102_agent_at_box_key.sql`, the upsert overwrites the branch), so a re-tasked seat is one row of its new lane, whose other issue key holds rc 7 (R7 c-996 W1); a row with no issue key, a reviewer brief with no `Issue:` line, a rotated branch (`<author>-rotate`, its brief only by scope) or a row of the id on another box hold rc 7 too (R7 c-972 N1/W1). The `Author brief:` / `Author's brief:` path may be backticked (43 of one box's briefs, R7 c-996 N1). The replay of msg d3a83a98 (author c-490, rotated) passes [7] by its reviewer brief's `Author's brief:` line (77 readable `dispatch/briefs` on one box spell it so on 2026-11-17) and holds at [6]: the reviewer's log is on its own box.
- **Exit codes**: 1 not PASS (or no R7 line, or a `read:` that says FAIL), 2 same vendor, 3 unplaced reviewer or author not in the brief, 4 owner-go scope (a changed file on the path list or a `Needs-owner-go:` line, spec 206 section 2.19) without a verified `Owner-go:`, 5 branch moved, 6 log on another box, plus 7 (the author's brief is not on this box: the owner-go check cannot read it, fails closed), 8 (`do_spl_review_line_check` failed: a docs-only `ran:`, a test the log never ran), 9 (the GO send failed: nothing logged, retried next run; not for the sender's exits 5, 6 and 7, which follow a delivery (no live window carries the author, the pane holds unsent typed text, the agent has exited): the GO is recorded as sent (the `PASS` record and the `OK` log line) with a WARN naming the rc and that the pane was not rung, and never sent again (b21-01, SPL-5962: one delivered GO was logged as failed and sent again); and except the sender's exits 14 (an author retired on this machine inside its quarantine) and 8 (the box guard: the author id is not live on its named box), which mean the author exited after its READY (owner order 67117faf) and can never be delivered: the `PASS` record is written and the lander queued as on a delivered GO, the lander's brief carrying the GO (`GO <sha> was not delivered ... THIS brief carries the GO`), with one WARN `author exited: GO carried by the lander` naming the rc, never retried (SPL-9069; it replaces the b20-01 hold of SPL-5953, rc 9 with no `PASS`, which queued no lander and needed a hand GO and a hand lander). A relayed send to another box exits 11 for a retired author and a hub error alike, so it is still retried) 10 (verified, but another review seat for the same author and sha has no PASS yet: WAIT, no GO) and 13 (a PASS whose `read:` names an open W<n>, spec 206 R06). A cross-box check waiting for its `review-verified:` note returns 0 with nothing logged (`REVIEW_GO_MSG`).
- **The lander lands at once** (SPL-9780, owner HUM-10 t1 b6081470, msg 9fe7a417 rule 5: "Every reviewed change is released at once, side by side up to each box's limit, without waiting for another change's CI"; it ends SPL-9461's LAND FREEZE, under which nothing reached master from 16:38Z to 17:51Z on 2026-12-27 while finished changes stood ready). The lander a GO queues sends the holder its `PREPARED` line and goes on: FETCH, rebase again if master moved, re-check the patch-id, rerun the tests when master changed a file they read, push by `do_spl_push_master`, then CI and LANDED. It waits for no RELEASE, no other change and no other change's CI; the box's land lock (cnf `env.prepush.land_concurrency_by_box`) is the only line. It still stops on another patch-id, a rebase conflict, a red test, a head already on master or a `BLOCKED BY` line, and never force-pushes or overrides. No fleet-wide brake for the holder exists today (a hand claim of the land slot, `LAND_SLOT_CMD=claim`, holds only its own box's line). Test: `spl-review-go-lander.tst.sh` case 12.
- **Branch immutability** reads `git ls-remote origin refs/heads/<branch>` (read only) instead of a fetch, so the shared checkout's refs are never moved.
- **The reviewed sha off the row's branch** (SPL-5670; holds rc 5 by hand-sent GO on 2026-11-16: msgs 6bdca213, 78f95965, ef24c4c6). When the row's branch on origin is not the reviewed sha, the PASS still gets the GO when (c) the sha is the tip of a related origin branch (`git ls-remote origin`, the full sha): one named for the row's branch plus any suffix after a `-`, `.`, `_` or `/`, or one named `<author>-*`; no `-r<N>` / `-n<N>` suffix is guessed, the next author picks another; a tag or another lane's branch never counts (g-416 W1, review d9f99d24), or (a) `git ls-remote origin` answers, origin has no such branch, the sha is a commit of this box's repository, and, in the code's order: the sha is on origin's master (an ancestor of the master tip that `ls-remote` names, else of this box's `refs/remotes/origin/master`; nothing is fetched), and the GO says "on origin/master" (it landed; b27-01, SPL-6027); else it is reachable from the local branch of that name or from the HEAD of a worktree on that branch or named for the author, and the GO says "found locally only" (the author must still push it to land). The GO body and the log line say which ref carried it. A failed `git ls-remote origin` (the hold says so: origin unread is not "no such branch", g-416 W3), a branch on origin that points elsewhere with the sha on no related origin branch, a row that names no branch, and a box commit on no such branch or worktree still hold rc 5; a sha not on this box is held earlier by the line check (rc 8).
- **C4 reads the tests as the holder narrowed them** (SPL-8595; rc 12 held SPL-8501, a-110's PASS e3bb746b, on `test-tmux-close-window-windowless.sh`, which the holder had taken out of the lane, c-003 3d17abda; a GO by hand). When the reviewer's brief has a section whose heading opens with `Scope as narrowed` (any case and level) and that section names at least one test, C4 requires the author brief's tests that the section names, plus the section's own tests; an author-brief test the section does not name is not required (`_spl_review_go_c4_narrow`). No such section, a section that names no test, or no reviewer brief (a cross-box `review-verified:` note carries only the author brief): C4 reads the author brief as before. The rule is the holder's written narrowing, not "the reviewed range does not touch the test": a brief often names a test the lane must run but never edits, and that test stays required.
- **The C4 test-column check reads fenced blocks too** (check [12] of `do_spl_review_go`, `_spl_review_go_c4_missing`, rulebook C4; b55-02): it skips narrative sections (Why, What happened, Evidence, ...) and never sections (Never, Do not, Out of scope, ...), and a fenced block (```` ``` ```` or `~~~`) is dropped only with the section it stands in; elsewhere its lines are read like prose, so a test the author brief names only in a fenced block under `## Do`, `## Test` or a verbatim plan row is required in `ran:` (or `read:` as `NOT RUN <item>: <why>`), as the same test written inline is (on `05da63571b` a fenced `bash .../foo.tst.sh` under `## Do` required nothing, so a review line that skipped it got its GO). Measured on one box's 8906 readable `dispatch/briefs`: 114 hold a fence; the required set of 0 of the 5927 that require a test grows.
- **C4 skips `not in scope` / `out-of-scope` labels and headings** (SPL-8619; c-001 msg b5e560c8, a-900 PASS abe5f4f2 on SPL-8499 held at rc 12 on `- NOT in scope: test-spawn-window-dead-tmux.sh 'took 11 s'.`): `_spl_review_go_c4_missing` (check [12]) treats `not in scope` and `out-of-scope` headings the same as `out of scope` in `NEVER`, and strips inline `not in scope` / `out of scope` / `out-of-scope` labels (`(...)` or `<label>[, note]: ...` up to `;`, a sentence-ending `.`, or `)`). Tests named in the rest of the sentence (after `.` or `;`, or outside a parenthesised label) and real test-column / `## Do` items stay required (rc 12).
- **C4 does not require a test named only as an example** (SPL-10367; in one day 10 of 19 rc 12 holds named `check-pre-push-verdict-forks.tst.sh`, which the author briefs give only as "the way to do it"; each cost a GO by hand): `_spl_review_go_c4_missing` (check [12]) does not read an `Example to copy` (or `to follow`) section, nor a sentence of a section whose heading opens with `Inputs` that holds `the way to do it`, `example(s) to copy` (or `to follow`) or `as an example`. Every other test under `Inputs` stays required, since some briefs name a test the lane must run only there. The same test named on any other line is required, and a brief that names no test file outside its examples requires the examples' tests, so it never falls to "no test required" in silence.
- **C4 never asks a reviewer for the pre-push gate** (SPL-8797; rc 12 held SPL-8627, a-424's PASS 26bd2deb, on `do_check_pre_push, PRE_PUSH_TIER=full`, the gate step of the author's own brief, c-001 ddc5079b; a GO by hand). The gate is the author's step and a reviewer seat never runs it (owner order SPL-8240), so check [12] (`_spl_review_go_c4_missing`) requires `do_check_pre_push` and `PRE_PUSH_TIER=full` of no `review:` line, wherever the author brief names them, its test column and fenced blocks included; `do_check_pre_push_lint` was never an item. A real test file named beside the gate, on the same line too, is still required (rc 12). For a `self-check:` line the same read still lists both: `do_spl_review_ready` takes its brief-named tests and its full gate tier from it.
- **One seat, two names** (SPL-5670; WAIT rc 10 on 2026-11-16 for SPL-5606, 5607, 5657, 5658): a hand placement's brief is `hand-<box>-<slug>.md` while the seat's identity title, so its WAIT line, is `<slug>`; the sibling check took the seat's own brief for a second seat. `<slug>` and `hand-<box>-<slug>` are now one seat, for the own-brief skip, the WAIT match and the retired-seat check. A real second seat that has not answered still WAITs rc 10.
- **A seat retitled by hand keeps its slug** (SPL-6505; c-001@sat msg 82e39142, a-565 WAITed on itself): the reviewer's own slug is its brief's name (a `dispatch/briefs` copy), else its identity `title` when that is a slug, else the `<slug>` of the `<id>-<slug>` branch in the worktree its identity record names (read from the worktree's `HEAD` file), else `-`. A human `/rename` (title `review human-order actor`) with a lifetime brief no longer makes the seat its own sibling; a real second seat still WAITs rc 10.
- **Only a review seat is a sibling** (SPL-8617; c-001 msg 0a8b49e8, 2026-12-19, SPL-8403 N2 WAITed at rc 10 on its lander `c003-spl8403-n2-land`): a land brief written before the PASS names the sha and the author because it carries the holder's GO condition, so the sibling check took it for a second seat. A `dispatch/briefs/<slug>.md` now counts only when it places a review seat (`_spl_review_go_is_seat`): its slug ends `-reviewer` or `-review` (a `-r<n>` round allowed), its first `# ` title holds `R7 REVIEW` or starts `Lane brief: review`, or it carries a `Review-Half:` / `Review-Pair:` line. Any other brief naming the sha is ignored; a real second seat still WAITs rc 10.
- **A re-placed half counts for its half** (SPL-8918; c-002@sat msg 771b70a5, n=1: SPL-8827's review-go WAITed rc 10 at 2f13b6c1, because the CODE brief `hand-sat-c003-spl8827-r2-reviewer` keeps `Review-Pair: hand-sat-c003-spl8827-r2-tests-reviewer` while the TESTS half was re-placed as `c003-spl8827-r2b-grok-tests-reviewer`, g-409 PASS 765c5dc7): a sibling brief with a `Review-Half:` line is not waited for when that half is covered (`_spl_review_go_half_covered`): the reviewer's own brief carries the same `Review-Half:`, or another review seat's brief for the same author and sha does and that seat's PASS is in (its WAIT line). A half with no seat of its own still holds the GO at rc 10, and a FAIL from any seat still sends it back. The re-placed brief must keep the `Review-Half:` line (a copy of the half's brief does). The review line check takes the same slug: a CODE half's `NOT RUN tests/e2e/<f>: TESTS half, <slug>` passes when `<slug>` is its `Review-Pair:` or a dispatch brief of `<slug>` says `Review-Half: TESTS` and names the sha (`_spl_review_line_tests_half`).
- **Which mailboxes are read** (SPL-9349; one box, n=2: SPL-9339, 2026-12-23, PASS and note with one dispatch seat, the lease moved to the other, the GO sent by hand; SPL-8944, 2026-12-22, PASS with one seat, its note with the other, lost for 33 hours): each tick reads `{inbox,archive}` of every dispatch seat of the box, whoever holds the lease (`_spl_review_go_vseats`: the holder, `LEASE_MASTER` and `LEASE_FAILOVER` of `lease.conf`, every role seat 2 or 3 of any vendor letter with a spool dir on the box), never another agent's spool and never another box's. That holds for the review line, the `review-verified:` note, the FAIL of the other seat of a pair, the line of a retired sibling seat and the `Owner-go:` message. The GO, the hold and the WAIT note are still the holder's only; a box that does not hold the lease does nothing. One GO per sha: a message in two mailboxes is read once, a second copy under another msg_id is a dedup (also when the reviewer's brief is on another box: a `PASS` row of the same reviewer and sha exists). `REVIEW_GO_MAX_AGE` bounds the review lines and notes as before, and `REVIEW_GO_VERIFY_WAIT` counts from the review message's own `ts`, so a lease move does not restart it. Measured on a box with 77318 and 50431 archived messages (dry runs, n=3 each, loaded box): the scan 0.12..0.29 s before, 0.20..0.33 s after; the whole tick 8.2..18.8 s before, 8.7..12.0 s after.
- **The record** (what Rule 2 reads): `PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>`, bare ids, `task_id` = the review message's own. A refusal is logged as `<ts> review-go <msg_id> action=refused rc=<n> ...` and told to the holder once (spool note, task `review-go`); a message with a final line in the log (a `PASS` or `POSTLAND` row, a refusal, a dedup) is never checked again.
- **A waiting hold is checked again** (SPL-8755; 2026-12-20, SPL-8655's CODE seat held rc 6 before c-001@deb's verify note came, its TESTS seat rc 10 on it, both then PASS + `line=ok`, and the GO went by hand; SPL-8658 the same): until this rule every `review-go <msg>` and `WAIT` line made the message seen. Two holds wait on a condition that can clear, and are checked again on each run while the message is inside `REVIEW_GO_MAX_AGE` (by its delivery time, the scan's window; then it ages out with its hold): a `WAIT` row (rc 10: another seat has no PASS yet, or its FAIL stands; it clears when that seat's PASS is in, or the seat retires with no line) and an `action=refused` line rc 3, 6 or 7 whose why says `no review-verified note for this msg and sha` (the check of another box past `REVIEW_GO_VERIFY_WAIT`; it clears when the note comes). Every other hold is final: rc 1, 2, 4, 5, 8, 9, 12, 13, 14..18, a rc 3 / 7 of this box, the holds of `REVIEW_GO_REMOTE_VERIFY=0`, and a dedup. A re-check that waits or holds again for the same reason sends no second note and writes no second line; one that ends in a final hold logs it, which makes the message seen. One that passes sends the GO; when the other seat of a pair sent it first, the `PASS` row makes it a dedup (no second GO).
- **A split R7 GOes on both halves' PASS** (SPL-8929; 2026-12-21, SPL-8868's CODE half `c003-spl8868-r7` PASSed while its TESTS half had no line, and the GO went out with its lander `c003-spl8868-land-ef3496fb`, withdrawn by hand). When the reviewer's brief carries `Review-Half: CODE|TESTS` (`do_spl_review_split`, SPL-8408), its PASS sends no GO and queues no lander until a verified PASS of the other half is logged for the author and sha (`_spl_review_go_pair_missing`): a WAIT row of another reviewer whose seat is the brief's `Review-Pair:` slug, or whose seat brief carries the other half (a re-placed seat keeps its half, not its slug). Until then it WAITs rc 10 with one INFO line naming the missing half; the second half's PASS sends the one GO. A FAIL from either half still holds it; a one-seat brief GOes on its one PASS as before.
- **`Owner-go:`** is verified by a message with that id from `HUM-<n>` in a dispatch seat's spool or its desk spools under the running user's state dir. Run as `box_agent_user`, the desk spools are usually not readable, so a change in owner-go scope is in practice refused and handed to the dispatcher (fails closed).
- **Cron**: `do_spl_review_go_install_cron` (tag `<org>-<app>:review-go`, every minute, flock), installed as `box_agent_user`; its live install waits for the dispatch holder's go. The line sets no `SPOOL_ROOT`: `do_spl_review_go` defaults it to `/var/spool-hub` before its first use, as `spl_lease_init` does (SPL-4316; under `./run`'s `set -u` the first two live ticks on sat, 2026-10-29 ~17:08Z, died with `SPOOL_ROOT: unbound variable` and sent nothing). The test runs the installed line itself with `SPOOL_ROOT` unset.
- **The lane map as the user that holds the desk pin** (SPL-4563; c-959, msg f6ed7e61, n=3 holds 1621b8e6, b10dcb2d, 42f74d87): a reviewer or author on another box is found through the fleet lane map, whose hub read is signed by a pinned desk. The cron runs as `box_agent_user` (it reads the reviewers' 0700 session logs), while on sat the t1 desk is pinned under the box user's 0700 state root, so `spl_lane_init` refused (`FATAL sat is not pinned in t1`) and every such review was held as "the lane map names no dispatch/briefs copy". Now, when `spl_lane_init` refuses, the rows are read as the first other user of `spl_desk_roots` whose root holds that desk's `pinned` file, through `sudo -n -u <user>` (`REVIEW_GO_SUDO`), as `LANE_FORMAT=json LANE_ALL=1 do_spl_lane_map`. A lane map that still cannot be read is no longer silent: the hold says `the lane map unreadable: <reason>` (rc 3 for the reviewer, rc 7 for the author), not "names no copy". The cron stays with `box_agent_user`; moving it to the pin's user would lose the session logs (check 6).
- **The heal reads the desk owner's pins** (SPL-7894; sat `rotate.log`, 138 `HEAL FAIL` from 2026-11-14T18:25Z, each `FATAL no workspace ... none pinned under <box user home>`): `do_spl_dispatch_setup` took its workspaces from the runner's `$HOME`, while the rotation runs as the box user and the desks live under the agent user. Its state dir is now `SPL_STATE_DIR`, else the desk owner's root (`DISPATCH_DESK_USER`, else `SPOOL_DESK_USER`, else the box user since SPL-8510, see below), else the runner's `$HOME`; when that root is 0700 to the runner, the pinned desks are listed, each seat checked and a missing one seated (step 7) through `sudo -n -u <owner>`. Test: `csi-spl-orc/src/bash/tests/dispatch-setup-desk-owner.tst.sh`.
- **No desk user: the box user owns the desks, never the agent user** (SPL-8510; a satellite box's `/var/spool-hub/dispatch/rotate.out`, 13 heal failures in a row on origin/master b0740d7b1d, each looking under the agent user's home): the SPL-7894 fallback took `SPOOL_AGENT_USER` when `SPOOL_DESK_USER` was unset, while `spool_desk_user` (spec 069 section 8.3) defaults that key to `SPOOL_BOX_USER`, the user whose home holds the desks on a box whose box.env sets no `SPOOL_DESK_USER`. The desk owner is now `DISPATCH_DESK_USER`, else `SPOOL_DESK_USER`, else `SPOOL_BOX_USER` (environment, else box.env), else `DISPATCH_BOX_USER`; a box that sets `SPOOL_DESK_USER` (sat: the agent user) is unchanged. Test: `csi-spl-orc/src/bash/tests/dispatch-setup-desk-owner.tst.sh` cases 2 and 2b.

---

## Rule 2: Automated ACCEPTED After Landing Verification

> **Objective**: When an author lane lands changes on `origin/master`, compose `do_check_lane_served` and `do_spl_done_claim_check` to re-verify the original review message from `automation.log`, verify that every commit on the author's worktree branch matches a patch-id in the reviewed set (with zero extra unreviewed commits), verify that no logic was altered during rebase, that CI is completely green, and that the change is actively served on dev and prd. Upon passing, emit `ACCEPTED (auto, spec 157 rule 2, automation.log <id>): on master <sha>` from the active dispatch role seat, enabling `/exit-clean`.

```mermaid
flowchart TD
    Start[Author reports Landing or Lease Tick] --> ReadLog[1. Read automation.log for author & task_id]
    ReadLog --> CheckLog{PASS entry found in automation.log?}
    CheckLog -->|No: Unreviewed row or bypass| RefuseLog[REFUSE: No verified PASS in automation.log - Dispatcher Review]
    CheckLog -->|Yes: Extract msg_id & sha| Reverify[2. Re-verify review msg & reviewer journal transcript]
    Reverify -->|Journal check fails| RefuseJournal[REFUSE: Journal re-verification failed - Tamper Alert]
    Reverify -->|Journal PASS| GetBranch[3. Read lane worktree branch from registry.tsv col 4]
    GetBranch --> CheckExtras{Any commit on lane branch NOT in reviewed patch-id set?}
    CheckExtras -->|Yes: Extra unreviewed commit landed| RefuseExtra[REFUSE: Unreviewed extra commit landed - Dispatcher Review]
    CheckExtras -->|No: All branch commits in reviewed set| DoneClaim[4. Compose do_spl_done_claim_check: git cherry patch-id]
    DoneClaim --> PatchMatch{All reviewed patches on origin/master?}
    PatchMatch -->|No: Missing patch or empty commit| RefusePatch[REFUSE: Incomplete landing or empty commit]
    PatchMatch -->|Yes| RangeDiff[5. Check git range-diff vs reviewed commits]
    RangeDiff --> HunkCheck{Any code hunk modified during rebase?}
    HunkCheck -->|Yes: Modified logic| RefuseHunk[REFUSE: Rebase conflict altered logic - Dispatcher Review]
    HunkCheck -->|No: Clean rebase| LaneServed[6. Compose do_check_lane_served]
    LaneServed --> ServedCheck{Landed, Identity %ae %ce, No AI Trailers, Served dev+prd?}
    ServedCheck -->|Lagging| DeferDeploy[DEFER: Wait next tick for deploy propagation]
    ServedCheck -->|Failed| RefuseServed[REFUSE: Identity / Trailer / Trunk failure]
    ServedCheck -->|PASS| KeyCheck[7. Check SPL-XXXX key in commit subject or Closes trailer]
    KeyCheck -->|Missing Key| RefuseKey[REFUSE: Missing tracked issue key]
    KeyCheck -->|Valid Key| CICheck[8. Verify gh run list --commit SHA: success or skipped]
    CICheck -->|Pending / Cancelled| DeferCI[DEFER / Escalate after 3 ticks if cancelled]
    CICheck -->|Failed| RefuseCI[REFUSE: CI Red - Lane must fix]
    CICheck -->|All Green / Skipped| SendAcc[9. Send ACCEPTED auto... from active dispatch role seat]
```

#### 1. Trigger
- Author lane sends result message on task `dispatch-<slug>` citing landed SHA, or periodic dispatch cron execution (`spl-accepted-close.func.sh`).

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Authoritative Reviewed Commit Resolution (Resolves N1, X2)**:
   - Do NOT attempt to read reviewed SHAs from the author lane's brief (author briefs name only `review/<slug>` branches, not 40-hex SHAs, and branch tips can move after review; briefs may also cite other lanes' foreign branches).
   - Rule 2 reads the verified entry from `$SPOOL_ROOT/dispatch/automation.log` for that `<task_id>` / `<author_id>` to extract `<msg_id>` and `<sha>`.
   - **Invariable Refusal**: If no `PASS` entry exists in `automation.log` for that task/author, automated acceptance is strictly REFUSED: `REFUSED: no verified PASS record in automation.log`. Judgment remains with the dispatcher.
2. **Journal Re-Verification & Threat Model (Resolves X2, Y2, Minor)**:
   - Because `automation.log` is located in `$SPOOL_ROOT/dispatch/` (group-writable by `spool-agents`), Rule 2 treats `automation.log` as a pointer rather than an unverified truth source.
   - Rule 2 locates the original review message `<msg_id>` in `$SPOOL_ROOT/<dispatch-holder>/archive/` (or inbox).
   - **Strict Field Equality (Y2)**: Rule 2 strictly verifies that every field in `automation.log` (`task_id`, `author_id`, `reviewer_id`, and `sha`) exactly matches the corresponding field in the archived review message. If any field mismatches, execution immediately halts with `REFUSED: journal transcript re-verification failed`.
   - Rule 2 re-executes `do_spl_review_line_check` against that review message, verifying the reviewer's private session transcript.
   - **Honest Threat Model & Residual Risk (Y2, Minor)**:
     - On the local box, all agent processes (across both Claude and Agy seats) execute under the single shared OS user configured by `env.box.box_agent_user`. The mode-700 transcript directories are owned by that shared agent user, and `$SPOOL_ROOT` is mode 2770 in group `spool-agents` (unsigned and group-writable). Similarly, push status and `pushes.log` are writable by group `spool-agents`.
     - Therefore, this re-verification mechanism does NOT claim tamper-proof security against an active adversarial same-UID agent that deliberately crafts both a forged spool message and a forged journal transcript (the `m-857` class of agent failure).
     - Instead, re-verification provides robust deterministic protection against:
       (a) accidental file corruption, truncation, or write collisions in `automation.log` and push records;
       (b) stale or orphaned log entries left over from prior sessions;
       (c) bogus log injections where no reviewer session or journal ever existed.
     - **Residual Risk Retention**: To guard against same-UID forgery, residual risk remains explicitly with the human dispatcher: every automated `ACCEPTED` emits an audit notification note to the dispatch holder containing `<msg_id>`, `<task_id>`, `<author_id>`, `<reviewer_id>`, and `<sha>` for dispatcher oversight.
     - Note: Whether the central spool hub server enforces an authenticated sender identity for cross-box relayed review messages is **not checked** by this spec.
3. **Anti-Extra Guard Across All Pushed Commit Ranges (Resolves N2, X3, Y1, Z1, Z3)**:
   - **The Post-Land Invalidation Problem (Y1)**: Evaluating `git rev-list $(git merge-base origin/master <branch>)..<branch>` after landing is vacuous: once the lane has landed and pushed, `<branch>` HEAD is on `origin/master`, so the merge-base is HEAD itself and the commit list evaluates to empty (0 commits), allowing unreviewed extra commits pushed on top of trunk to slip past unnoticed.
   - **The Single-Status Overwrite Vulnerability (Z1)**: Lane seeds instruct agents to push continuously ("every commit at once, never more than ONE unpushed"). Because `_spl_push_master_end` overwrites `$PUSH_STATE/status` with `mv -f` on each push, relying on a single status file captures only the final push. If an unreviewed commit was pushed in push 1 and the reviewed commit in push 2, checking only the final push status completely misses the unreviewed commit in push 1, erroneously sending `ACCEPTED`.
   - **Push-Time Append-Only Range Logging (Z1, Z3)**:
     - To capture all pushes, Build Row B5 will enhance `do_spl_push_master` (`csi-spl-orc/src/bash/run/spl-push-master.func.sh`):
       - Before the push attempt at line 313, it captures the pre-push remote trunk tip:  
         `pushed_base="$(git rev-parse "$remote/$branch")"`
       - Upon successful push verification, `_spl_push_master_end` (lines 180–188) appends an entry to an append-only log file:  
         `$PUSH_STATE/pushes.log` (and `$SPOOL_ROOT/<author-id>/lifetime/push-master/pushes.log`):  
         `<iso-timestamp> <pushed_base>..<landed-sha>`
   - In addition, to locate the lane worktree, Rule 2 queries `$SPOOL_ROOT/registry.tsv` (column 4: worktree path; note that column 3 is the tmux pane, and there is no dedicated branch column). The active branch is read via `git -C <col 4> rev-parse --abbrev-ref HEAD`.
   - **Cumulative Range Enumeration & Patch-ID Guard (Z1)**:
     - Rule 2 reads all pushed ranges recorded in `pushes.log` for the lane's active task lifetime.
     - For each recorded range `$pushed_base..$landed-sha`, Rule 2 enumerates every pushed commit:  
       `git rev-list "$pushed_base..$landed-sha"`
     - Rule 2 aggregates the full set of commits landed across all pushes by the lane.
     - Every single commit in this aggregated sequence MUST have its patch-id match a commit in the verified reviewed set resolved from `automation.log`. If any unreviewed commit exists across any of the lane's pushes (e.g. an unreviewed fixup in push 1 or push 2, even if it lacks an issue key), Rule 2 strictly REFUSES:  
       `REFUSED: unreviewed extra commit landed on master (<extra-sha>)`  
       and escalates to the dispatcher.
   - **Cherry Patch-ID Verification (`do_spl_done_claim_check`)**:
     - Run `git cherry origin/master <review-sha>`: must return `-` for every reviewed commit (proving that the exact patch-id is on trunk).
     - **Multi-Commit Coverage**: For multi-commit branches, every individual reviewed commit patch must be present on master. A partial landing (e.g. landing 1 of 3 commits) is REFUSED.
     - **Anti-Empty Guard**: Verify that the landed commit contains non-zero additions/deletions matching the touched deliverables (guarding against `m-689`'s empty commit and `T008`'s tasks.md-only tick).
4. **Semantic Parity via Range-Diff**:
   - Run `git range-diff <reviewed-sha>^..<reviewed-sha> <landed-sha>^..<landed-sha>` across each landed commit.
   - Diff hunks must contain zero substantive code changes (only commit SHAs and line offset numbers may vary).
5. **Lane Served Verification (`do_check_lane_served`)**:
   - Execute `do_check_lane_served SHA=<landed-sha> BASE=<parent>`:
     - *Trunk ancestry*: Verifies `git merge-base --is-ancestor <landed-sha> origin/master`.
     - *Committer identity*: Verifies `%ae %ce` match `LANE_EMAIL` (the canonical committer email per `developer-guide.md` § 2.9).
     - *Trailers*: Verifies absence of forbidden AI trailers (`Co-Authored-By:`, `Claude-Session:`).
     - *Served status*: Verifies `dev=served prd=served` via `do_check_deploy_lag` (or `dev=n/a prd=n/a` for docs/orc).
6. **Issue Key Verification (Resolves N6)**:
   - `do_check_lane_served` does NOT check the issue key.
   - Rule 2 (new code in B5) explicitly verifies that the commit subject cites `SPL-XXXX` or contains `Closes: SPL-XXXX` in the commit body. If missing, refuse acceptance.
7. **CI Quality Gate & Cancellation Handling (Resolves Minor items)**:
   - Query `gh run list --commit <landed-sha> --json name,status,conclusion`.
   - Every relevant workflow must have `status: "completed"`.
   - Workflow conclusions must be `success` or `skipped` (where `skipped` represents workflows not triggered by the commit's touched file paths).
   - If any workflow reports `failure`, REFUSE.
   - If any workflow is `in_progress` or `queued`, DEFER to the next tick.
   - If any workflow is `cancelled` (e.g. superseded deploy), DEFER for up to 3 ticks (3 minutes); if still cancelled with no newer succeeding workflow on trunk, escalate to the dispatcher (`HOLD: CI workflow cancelled`).

#### 3. Sender Identity & Message Body Architecture (Resolves N3, X4)
- **Honest Automated Attribution**:
  To prevent the `m-857` forged-ACCEPTED shape (where a script speaks in the persona of `c-002`), the emitted message body MUST explicitly state its automated origin:  
  `ACCEPTED (auto, spec 157 rule 2, automation.log <id>): on master <sha>`
- The exit-clean gate in `kill-your-self-report.sh` line 173 performs case-sensitive prefix matching `[[ "$body" == ACCEPTED* ]]`, so `ACCEPTED (auto...)` passes the gate cleanly.
- Both human dispatchers and automated audit scans can immediately distinguish automated acceptances from model-judged acceptances.
- **Recipients (SPL-8240)**: the same message goes to the author lane first, then to the row's reviewer seat on the same task: a reviewer seat waits on an `ACCEPTED` to `/exit-clean` too, and before SPL-8240 it never got one (a-188 waited 2 h 15 min after its review landed). A failed reviewer send is logged as `reviewer_rc=<n>` on the `action=accepted` line and named in the audit note; it is not retried, because the row is already accepted.
- **A review seat needs no `ACCEPTED` to exit** (owner order 67117faf, SPL-9267): the exit-clean gate (`ksr_advance_verdict_ok` in `kill-your-self-report.sh`) lets a review seat go once its own `review: <id>[@<box>] <vendor> PASS|FAIL <40-hex sha>` line is in its outbox, sent to another agent and newer than any `REJECT` / `SEND-BACK`. Its brief needs no `ACCEPTED IN ADVANCE` line; the words are not read there. A coding lane and a review seat with no verdict sent are refused as before. Cases: `test-kill-your-self-gate.sh` B(a) to B(d).
- **The taken-over lane (SPL-8307, part 1)**: a takeover lane is queued with `SPAWN_TAKEOVER_OF=<ID>[@<box>]` (`do_spl_spawn_enqueue`), which writes `Takeover-Of: <ID>[@<box>]` into its brief, the one record that travels with the lane to `lifetime/brief.md` on any box (the precedent is `Parent-Lane:`). When the landed lane's brief carries the line, the same `ACCEPTED` goes third to the original lane, on the task of the original's own brief (`Task:`, else the row's): on this machine only while its `registry.tsv` row is there (a retired lane gets nothing, `takeover_rc=gone`), on another machine through the relay. Once: the `action=accepted` line and the audit note name it (`takeover=<ID>[@<box>] takeover_rc=<n|gone|self>`), and a failed send is not retried. Test: `spl-accepted-close.tst.sh` case 15, `spl-spawn-queue.tst.sh` case 22b.
- **Process Architecture (Resolves N3, N10, X6)**:
  Rule 2 runs under the OS user configured by `env.box.box_agent_user` via named action `do_spl_accepted_close` in `csi-spl-orc/src/bash/run/spl-accepted-close.func.sh`, executed on a 60-second cron on the box holding the dispatch lease.
  It queries `do_spl_dispatch_lease show` (read-only); if this box does not hold the dispatch lease, it exits cleanly.
  It emits messages using `--from "$DISPATCH_HOLDER"`, operating within the authority of the active dispatch lease. It does NOT modify `kill-your-self-report.sh` or `spl-dispatch-lease*`.

#### 4. Refusals & Escalations (Model/Human Judgment Preserved)
- **No Reviewed Record**: If row lacks a verified `PASS` in `automation.log`, log `REFUSED: no verified PASS in automation.log` and escalate.
- **Journal Re-verification Failure (Resolves X2, Y2)**: If transcript check fails, or if any field (task_id, author_id, reviewer_id, sha) in automation.log does not strictly match the corresponding field in the archived review message, log `REFUSED: journal transcript re-verification failed` and escalate.
- **Unreviewed Extra Commit in Pushed Range (Resolves N2, X3, Y1)**: If the pushed commit range recorded by `spl-push-master` contains commits not present in the reviewed patch-id set, log `REFUSED: unreviewed extra commit landed on master (<sha>)` and escalate.
- **Substantive Rebase Conflict Resolution**: If `git range-diff` reveals modified code hunks, log `REFUSED: rebase altered code logic` and escalate.
- **Partial or Incomplete Landing**: If any reviewed patch is missing from master, or the commit is empty, log `REFUSED: incomplete landing` and escalate.
- **CI Failure / Persistent Cancellation**: If CI reports `failure`, emit an alert; lane cannot exit until fixed. If `cancelled` persists past 3 ticks, escalate.
- **Deploy Lag**: Defer execution to next tick.

#### 5. Execution Location & Cron Installation (Resolves N10, X6)
- Named action `do_spl_accepted_close` in `csi-spl-orc/src/bash/run/spl-accepted-close.func.sh`, executed on a 60-second cron on the active dispatch box.
- **Cron Installation**: Installed by `csi-spl-orc/src/bash/run/spl-accepted-close-install-cron.func.sh` under `env.box.box_agent_user`. Queries `do_spl_dispatch_lease show` (read-only); does NOT touch `spl-dispatch-lease*`.

#### 6. Test Plan & Red Controls
- **Test File**: `csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh`
- **Red Controls**:
  1. *Empty commit*: Fabricate landed commit with no file changes -> script exits 1, asserts no `ACCEPTED` emitted, logs refusal.
  2. *Partial landing*: 2-commit review branch where only 1 commit landed -> script exits 2, asserts no `ACCEPTED` emitted, logs missing patch.
  3. *Unreviewed extra commit across multiple pushes (Resolves N2, X3, Y1, Z1)*: In a test fixture with a bare origin and clone, lane executes `do_spl_push_master` twice: push 1 pushes commit A ("unreviewed fixup"), push 2 pushes commit B ("reviewed PASS commit"), appending both ranges to `pushes.log`. Rule 2 runs after the second real push, evaluates all ranges in `pushes.log`, detects commit A lacking review verification in `automation.log`, exits 3, asserts no `ACCEPTED` emitted, and logs `REFUSED: unreviewed extra commit landed on master`.
  4. *Forged log entry (Resolves X2)*: Append fake PASS line to `automation.log` without valid reviewer journal transcript -> script exits 4, asserts no `ACCEPTED` emitted, logs journal failure.
  5. *Rebase logic change*: Range-diff detects altered code hunk -> script exits 5, asserts no `ACCEPTED` emitted, logs hunk mismatch.
  6. *Unreviewed row (Resolves N1)*: No `PASS` entry in `automation.log` -> script exits 6, asserts no `ACCEPTED` emitted, logs unreviewed row.
  7. *CI red*: Workflow failed -> script exits 7, asserts no `ACCEPTED` emitted.
- **Green Pass**: All landed commits on branch match reviewed set in `automation.log`, journal re-verified, `do_check_lane_served` PASS, green/skipped CI -> script exits 0, executes `spool-send.sh --from "$DISPATCH_HOLDER" --to <lane> --kind result --body "ACCEPTED (auto, spec 157 rule 2, automation.log <id>): on master <sha>"`. The same message then goes `--to <reviewer>` (SPL-8240).

#### 7. As built (row B5, SPL-4102)
- `do_spl_accepted_close` (`csi-spl-orc/src/bash/run/spl-accepted-close.func.sh`), cron `do_spl_accepted_close_install_cron`; test `csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh`.
- `do_spl_push_master` appends `<iso-ts> <pushed_base>..<landed-sha>` to `<state>/pushes.log` on every `PUSHED` (the state dir is `$SPOOL_ROOT/<id>/lifetime/push-master` for a lane).
- **The reviewed set** is the reviewed sha back to the first pushed base, minus the landed sha of every push older than the PASS row's timestamp. Without that cut, a fixup pushed before the review and sitting under the reviewed tip would count as reviewed (red control 3 with the review built on top of push 1).
- **Pairing**: a landed commit matches a reviewed one by stable patch-id (`spl_done_claim_patch_id`). Otherwise it pairs by the same subject, and `git range-diff --creation-factor=100` decides: a changed inner `+`/`-` line outside `Metadata` / `Commit message` is exit 5, and a context or line-offset change passes. A landed commit that neither matches nor pairs is exit 3. A reviewed commit that `git cherry` does not find and nothing pairs with is exit 2.
- **The author** is re-derived with row B4's `_spl_review_go_row` on the reviewer's `lifetime/brief.md`. While B4 is not loaded, that check fails closed (exit 4).
- **Exit codes beyond section 6**: 8 = DEFER (not landed yet, a fetch failed, deploy lag, CI queued, running or not started, or a cancelled run inside the 3 ticks). 9 = a refusal with no number in section 6: an issue key is missing, `do_check_lane_served` FAILs, there is no lane worktree, the reviewed sha is unknown, or `HOLD: CI workflow cancelled`. A cancelled run passes when a newer successful master run of the same workflow contains the sha.
- A refusal is logged as `<ts> accepted-close <msg> action=refused rc=<n> ...` and sent to the holder once per message and code. It is judged again on every run, so a lane that fixes the cause is accepted later.
- **Start watermark, what a first install does (SPL-8423)**: a run over all lanes judges only the PASS rows at or after `$SPOOL_ROOT/dispatch/accepted-close/since`. The first live run on a box (no valid since file) writes the current UTC time there and judges no older review. Older rows are skipped silently: no refusal line, no note to the holder, no ACCEPTED. The dry run assumes that time without writing it. A one-lane run (`ACCEPT_AUTHOR`) is not cut. Why: the first install on a box (2026-12-17 23:59Z) judged every old review in `automation.log` and sent the holder 42 refusal notes (rc 9, lanes retired long before, no worktree). To judge an older review, run `ACCEPT_AUTHOR=<lane>`, or move `since` back by hand.
- **Known limit (box-local)**: `pushes.log`, `registry.tsv` and the lane worktrees live on the lane's own box, and the action runs only on the box holding the dispatch lease. So only lanes on that box are judged. A lane on another box gets no automatic ACCEPTED (a run over all lanes leaves it out, a one-lane run fails closed: no worktree, exit 9), and its ACCEPTED stays with the dispatcher. Its close is automatic on its own box (next point).
- **The close of an accepted seat (SPL-9987)**, first in every run over all lanes, on **every** box, whichever box holds the lease, only while the lease is fresh. Each box judges the seats of its own `registry.tsv`:
  - An ACCEPTED counts when a dispatch role seat (002 or 003, any box) sent it, by the envelope's `from`, with `ACCEPTED` as the first word, after the seat was registered (a reused id has old mail).
  - 180 s after it (`ACCEPT_CLOSE_S`) the window is closed and the id retired, once: `tmux-close-window.sh --agent <id> --retire`.
  - **Held**, one note to the lease holder, judged again on every run: a dispatch seat wrote to it again or a newer task came; its worktree cannot be read; a commit, an uncommitted file or a stash is on no remote branch (`wls_unsaved`, asked here because the close tool asks it only for a seat with no window); or the seat's own exit gate refuses (a newer REJECT, its issue still open).
  - **Kept** for good, one log line: a role, desk or standing seat. A close that did not retire the id is noted once and never tried again.
  - The record is `$SPOOL_ROOT/dispatch/accepted-close/closed.log` on that box.
- **An author that already left (SPL-9987)**: a run over all lanes judges only authors registered on this box since before their PASS. Since authors leave at READY (owner order 67117faf) most are gone, and each would be a refusal note.
- **The cron (SPL-9987)**: row `accepted-close` of `box-crons.manifest`, every minute, on every box, script `accepted-close-cron.sh`. Off until cnf `env.box.accepted_close.enabled` is true; `SPOOL_BOX_ACCEPTED_CLOSE=1` or `0` in a box's own `box.env` wins. The end posts of spec 206 R16 stay off in it (`LANE_END_POST=0`). It replaces `do_spl_accepted_close_install_cron`; never install both.

#### 8. The landed-wait sweep (row B5b, SPL-8307)
- Why: a lane whose reviewed work is already on master can sit idle for hours when B5 holds its row (a refusal, a defer, another box), and nobody looks (SPL-8240, part 2).
- `do_spl_lane_landed_sweep` (`csi-spl-orc/src/bash/run/spl-lane-landed-sweep.func.sh`), test `csi-spl-orc/src/bash/tests/spl-lane-landed-sweep.tst.sh`. Read only: it judges nothing B5 judges and sends no ACCEPTED.
- It reads B5's own open rows (`_spl_accepted_close_rows`: the newest PASS per task and author with no `action=accepted` line), keeps the authors that are a live lane of `LANE_FORMAT=json do_spl_lane_map` (any box), and prints `WAITING <id>@<box> task <task>: reviewed <sha> is on origin/master (ancestor|patch-id) ...` when the reviewed sha is an ancestor of `origin/master`, or `git cherry` finds its patch-id there (a rebased land). A sha the repo does not hold is an INFO line, not judged. An unreadable lane map or a failed fetch stops the run (rc 1).
- A dry run unless `DRY_RUN=0`: then the dispatch lease holder gets one note per lane (kind note, the row's task), recorded as `<ts> landed-sweep <msg> action=noted ...` in `automation.log`, so the next run is quiet. No cron yet: a daily cron line is a later slice.

---

## Rule 3: Automated Reviewer Notification to Author Lanes

> **Objective**: When the seat placer spawns and launches a reviewer seat, immediately and deterministically parse the reviewer brief and notify every referenced author lane across boxes, eliminating author idle time and dispatcher manual lookups.

#### 1. Trigger (Resolves N4, X4)
- The seat placer in `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` inside `spl_spawn_place_launch` at line 584 (`spawn-window.sh`) successfully places and starts a reviewer seat (`*-reviewer*`, `*-review`, or class `review`).

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Brief Parsing**: Read the placed seat's brief file at `/var/spool-hub/dispatch/briefs/<slug>.md`.
2. **Robust Author Extraction**:
   - Scan for table rows matching markdown table syntax with decorated author cells:  
     `\|[[:space:]]*([acgmq]-[0-9]{3,})(@[A-Za-z0-9._-]+)?([[:space:]]*\([^)]+\))?[[:space:]]*\|`  
     (Correctly handles cells such as `| a-213@sat (agy) | ... |` and handles 3+ digit IDs).
   - Scan for explicit author headers:  
     `^Author:[[:space:]]*([acgmq]-[0-9]{3,})(@[A-Za-z0-9._-]+)?`
   - Extract `<author-id>` and optional `<box>`.
   - **As built (B6, SPL-4109)**: the author header is matched as a phrase, any case, colon optional, anywhere on a line (`Author: c-372@boxa`, `Author c-372@boxa.`, `(author c-418, vendor claude)`). Measured 2026-10-28 over the 352 `dispatch/briefs/*-reviewer.md` briefs on one box: the line-start `^Author:` form matched 0, the phrase form 130, the cell form 12. A brief that has a line-start `Author: <id>` line names its authors on those lines only, and the phrase elsewhere in it is not read (b22-02, SPL-5976: an R7 brief's "never ... row 01's author c-944" told c-944 too; 2 of 796 such briefs on one box, 2026-11-19); a brief with none reads the phrase form as above, and the cell form is read either way. Role seats and the reviewer itself are left out. An author on this box counts as live when `registry.tsv` has a row for it that has not ended, or its spool dir exists (ids are reused, so an old retired row does not make a live id retired). An author on another box is sent through the relay, which refuses an id that box does not know. Action: `do_spl_spawn_review_notify` (`csi-spl-orc/src/bash/run/spl-spawn-review-notify.func.sh`); the placer's hook is `spl_review_notify_placed`. A failed send exits 1, and the placer goes on.
3. **Cross-Box Author Existence & Routing (Resolves N9, X4)**:
   - Check author lane existence via local `$SPOOL_ROOT/<author-id>` or fleet registry `$SPOOL_ROOT/registry.tsv` (and `$SPOOL_ROOT/registry.retired.tsv`).
   - (Note: `lane-map.sh --check` takes file path arguments, not agent IDs).
   - Route to the destination box `<box>` extracted directly from the reviewer brief cell (e.g. `a-213@sat` routes to `sat`, `c-168@<box-remote>` routes to `<box-remote>` via `spool-send.sh --to <id>@<box>`).

#### 3. Refusals & Escalations
- **Brief Lacks Author Identifiers**: If brief contains no extractable author IDs, log a warning to `dispatch/queue.log` and notify the dispatcher.
- **Retired Author (X4)**: If the extracted author lane has already retired in `$SPOOL_ROOT/registry.retired.tsv`, skip messaging that lane and log `SKIP: author <id> already retired`.

#### 4. Execution Location & Dependency (Resolves N4, X4)
- Post-spawn hook in `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`, invoked inside `spl_spawn_place_launch` immediately after successful seat launch at line 584 (`spawn-window.sh`).
- **Ordering Dependency**: Because `spl-spawn-place.func.sh` is touched by queued bug row `c002-bug-placer-brief-other-box` and `c-187`'s open change, Rule 3 (Row B6) touches `spl-spawn-place.func.sh` and **MUST be ordered AFTER `c002-bug-placer-brief-other-box`**.

#### 5. Test Plan & Red Controls
- **Test File**: `csi-spl-orc/src/bash/tests/spl-spawn-review-notify.tst.sh`
- **Red Controls**:
  1. *Malformed brief*: Brief with no author IDs -> hook logs warning, exits 1, sends 0 spool messages.
  2. *Decorated cell verification*: Brief with `| a-213@sat (agy) |` must NOT fail to match (red control asserts author `a-213` is successfully extracted).
  3. *Retired author (X4)*: Author marked retired in `registry.retired.tsv` -> hook skips send, logs skip notice.
- **Green Pass**: Reviewer brief referencing authors `a-213@sat` and `c-168@<box-remote>` -> hook exits 0, sends notifications to both lanes with reviewer ID and review branch.

---

## Rule 4: Automated Live Proof Table Generation for Owner Posts

> **Objective**: Programmatically construct the complete Markdown `**Live**` proof table adhering strictly to `how-to-post.md` Rule 14 (served ancestor check) and Rule 16 (`checked:` and `not checked:` must name measured test cases), eliminating manual markdown construction and post gate rejections.

```mermaid
flowchart LR
    Inputs[SHA + LIVE_CHECKED + LIVE_NOT_CHECKED] --> ValInput{LIVE_CHECKED & LIVE_NOT_CHECKED provided?}
    ValInput -->|No: Either missing or empty| RefuseCases[REFUSE: how-to-post.md Rule 16 requires measured cases]
    ValInput -->|Yes| GitCheck[1. Check Trunk Ancestry on origin/master]
    GitCheck --> DeployProbe[2. Probe Cloud Run & Firebase Hosting via _spl_served_env]
    DeployProbe --> CIProbe[3. Probe GitHub Actions Workflows]
    CIProbe --> FormatTable[4. Render Markdown Table with checked: and not checked:]
```

#### 1. Trigger (Resolves N7)
- Invoked via named action:  
  `./run -a do_spl_desk_live_proof_render SHA=<sha> LIVE_CHECKED="<measured cases>" LIVE_NOT_CHECKED="<not checked cases>"`

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Mandatory Measured Cases Inputs (Resolves N7)**:
   - Per `how-to-post.md` Rule 16, `checked:` and `not checked:` MUST explicitly state the measured test and verification cases (the owner's *"every card"* requirement, SPL-2122).
   - Both `LIVE_CHECKED` and `LIVE_NOT_CHECKED` are **mandatory**. If either parameter is omitted or empty, the action REFUSES to generate a `**Live**` post:  
     `FATAL: LIVE_CHECKED and LIVE_NOT_CHECKED are required by how-to-post.md Rule 16 (pass literal 'none' to LIVE_NOT_CHECKED if all checked)`.
   - Defaulting `not checked:` to `none` without explicit caller input is strictly forbidden.
2. **Trunk Ancestry Check**:
   - Execute `git merge-base --is-ancestor <sha> origin/master`. Must return exit code 0.
3. **Component Touchpoints**:
   - Inspect files modified by `<sha>` via `git diff-tree --no-commit-id --name-only -r <sha>` to identify relevant targets (`hub`, `wui`, `iac`, `orc`, `doc`).
4. **Served Status Probing (`how-to-post.md` Rule 14)**:
   - Probe dev and prd using `_spl_served_env`.
   - **Crucial Rule 14 Implementation**: Served status requires that the commit served on Cloud Run (`/version`) and Firebase Hosting (`/build.json`) contains `<sha>` via `git merge-base --is-ancestor <sha> <served>` (not string equality).
5. **CI Status Probing**:
   - Validate workflow conclusions via `gh run list --commit <sha>`.
6. **Table Synthesis**:
   Assemble standard markdown table:
   ```markdown
   | target | commit / version | dev | prd | CI |
   |---|---|---|---|---|
   | hub | <short-sha> (`<version>`) | served | served | green |
   | wui | <short-sha> (`<version>`) | served | served | green |

   checked: <LIVE_CHECKED>
   not checked: <LIVE_NOT_CHECKED>
   ```

#### 3. Refusals & Escalations (Resolves N7)
- **Missing `LIVE_CHECKED` or `LIVE_NOT_CHECKED`**: Action halts with exit code 1 (`REFUSED: LIVE_CHECKED and LIVE_NOT_CHECKED required`).
- **Commit Not on Trunk**: If `<sha>` is not an ancestor of `origin/master`, halts with exit code 2.
- **Deploy Incomplete**: If deployment is lagging, formats table header as `**Landed, not live yet**` rather than `**Live**`, preventing `spl_desk_live_proof` FATAL errors.

#### 4. Execution Location
- Named action `do_spl_desk_live_proof_render` in `csi-spl-orc/src/bash/run/spl-desk-live-proof-render.func.sh`.

#### 5. Test Plan & Red Controls (Resolves N7)
- **Test File**: `csi-spl-orc/src/bash/tests/spl-desk-live-proof-render.tst.sh`
- **Red Controls**:
  1. *Omitted `LIVE_CHECKED`*: Action exits 1, asserts refusal, no table rendered.
  2. *Omitted `LIVE_NOT_CHECKED` (Resolves N7)*: Action exits 1, asserts refusal, no table rendered.
  3. *Unlanded SHA*: Action exits 2, logs `REFUSED: not on master`.
  4. *Lagging deploy*: Action renders `**Landed, not live yet**` and marks lagging environment.
- **Green Pass**: Deployed SHA with valid `LIVE_CHECKED` and `LIVE_NOT_CHECKED` -> action renders table, passes `spl_desk_live_proof` with exit code 0.

---

## Rule 5: Automated Acknowledgement of Owner Poll Answers

> **Objective**: Instantly reply to owner poll submissions with an immediate confirmation post ("**In progress**: noted."), assuring the human owner their input is received while dispatch logic is engaged.

#### 1. Trigger (Resolves N8, Minor item)
- An inbound spool message in the desk spool of any dispatcher seat of the lease machine, its inbox or archive (delivered from the hub via the desk delivery loop; since SPL-8364 every seat the lease moves between is read, not only the active holder's: role seats 2 and 3 in any vendor letter, the lease's master and failover, `spl_dispatch_seat_spools`) matching the WUI poll reply format. (Note: `do_spl_desk_poll_check` is the outgoing poll form validator before sending, not the incoming receiver).

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Sender Authentication**:
   - Message author must match authorized human owner format: `HUM-<n>` (e.g. `HUM-10` in tenant `t1`).
   - Never check `env.gcp.gcp_account_owner_email` (which is a GCP bootstrap credential reserved exclusively for gcp-000..004 per repo `CLAUDE.md`).
2. **Deterministic Poll Message Matching (Resolves N8)**:
   - Match on the deterministic format emitted by the WUI poll component (`csi-spl-wui/src/utils/poll.mjs` line 201 `answerBody`):  
     Line 1: `^Poll:[[:space:]]*([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})`  
     Line 2: `^Answer([[:space:]]+[0-9]+)?:[[:space:]]+([A-Za-z0-9,]+)`  
   - Extract `<poll-msg-id>` from Line 1 and option key(s) from Line 2.
   - Confirm that `<poll-msg-id>` corresponds to an active poll in the topic.
   - Drops all subjective "explicit voting text" matching.
3. **De-duplication Check**:
   - Verify no agent reply has been posted in the topic since the owner's answer timestamp.
4. **Immediate Acknowledgment Body (`how-to-post.md` Rule 15)**:
   - The acknowledgment body must strictly adhere to `how-to-post.md` Rule 15:  
     `**In progress**: noted.` or `**In progress**: noted (<head>).`  
   - **Never** say "Acting on option (A)" before anyone acts! The model/dispatcher acts after being woken.
5. **Topic Owner Wakeup**:
   - Immediately send a spool poke/task to the topic owner or active dispatch lease holder, waking the agent to execute the substantive work.
6. **Relationship to `do_spl_unanswered_sweep`**:
   - Complements the standing `do_spl_unanswered_sweep` cron (which sweeps and escalates unanswered owner posts across topics on an interval) by providing sub-minute instant acknowledgment to satisfy human interactive responsiveness.
7. **Deferred, not instant (SPL-5514, owner poll d0c7b716 item 1)**:
   - An answer younger than cnf `env.box.desk_ack_defer_s` seconds (300; `ACK_DEFER_S` overrides it) is left for a later cron tick. When an agent posts in the topic inside that window, the de-duplication check (step 3) finds it and no acknowledgement is posted at all; otherwise exactly one is posted on the first tick past the window. The wake (step 5) goes with that acknowledgement.
   - Only an answer counts: a take line or an earlier "noted" line after the vote is an acknowledgement already, so the tick posts no second line and still wakes the holder (log `action=acked`); a post to another agent answers nobody.
   - Why: c-518 counted 55 take and noted lines in csitea in the week to 2026-11-14; 37 of the 54 that an agent post followed got a real answer within 5 minutes anyway. The take line (`do_spl_take`, [SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md) section 3) waits the same way.
   - Test: `csi-spl-orc/src/bash/tests/spl-ack-take-quiet.tst.sh` (cases a and b, poll part).
8. **The escalations wait for the deferral (SPL-5594, owner poll answer B on SPL-5514, msg 207e98c8)**:
   - The hub's unanswered escalation (`internal/hub/relay.go` `escalateUnanswered`) waits `env.box.desk_ack_defer_s` plus `SPOOL_HUB_UNANSWERED_GRACE` (300 s + 120 s): step 030 renders the cnf key as `SPOOL_HUB_DESK_ACK_DEFER` for dev and prd, and `hub.UnansweredAfter` adds it to the grace. Test: `internal/hub/unanswered_defer_test.go`; the render: `csi-spl-iac/src/bash/tests/hub-desk-ack-defer-030.tst.sh`.
   - `do_spl_unanswered_sweep` lists and escalates a post only after the same deferral plus `SWEEP_DEFER_MARGIN` (60 s), whatever `SWEEP_MIN_AGE` / `SWEEP_ESCALATE_AGE` say: with the cron's 3 / 5 minutes it lists at minute 6 and escalates at minute 7. Test: `csi-spl-orc/src/bash/tests/unanswered-sweep-defer.tst.sh`.
   - The hub value reaches Cloud Run with the next step 030 apply on each env; the CI hub deploy rolls only the image.

#### 3. Refusals & Escalations
- **Non-Owner Response**: If poll answer is from an agent or non-owner, ignore.
- **The lease moved** (SPL-8364): the answer lands with the seat that posted the poll, so the action reads the desk spools of every dispatcher seat of the lease machine (role seats 2 and 3 in any vendor letter, the lease's master and failover), and a poll any of them posted is the current holder's to acknowledge. A vote that two seats hold gets one acknowledgement.
- **Already Answered**: If an agent reply exists, abort to avoid duplicate posts.
- **Closed Topic**: If topic is locked/closed, abort.

#### 4. Execution Location & Cron Installation (Resolves N10, X6)
- Named action `do_spl_desk_poll_ack` in `csi-spl-orc/src/bash/run/spl-desk-poll-ack.func.sh`, executed on a 60-second cron or inbox event hook on the active dispatch box.
- **Cron Installation**: Installed by `csi-spl-orc/src/bash/run/spl-desk-poll-ack-install-cron.func.sh` in the crontab of the user that runs it, which is the desk owner user (`env.steps."060-gcp-vm-satellite".box_owner_user`, the user that runs `do_spl_desk_up`), as for every other csi-spl cron line. It is NOT installed under `box_agent_user`: the action reads the dispatcher seats' desk spools, and those belong to the desk owner (measured 2026-10-28 on the PC box: `~<owner>/.local/share/csi-spl/cloud/prd/desk` is mode 700 and owned by the owner user, the agent user's desk dir holds one unrelated seat, and all 40 csi-spl cron lines, the unanswered sweep included, are in the owner user's crontab). Under the agent user it would find no holder desk and do nothing (dispatch holder ruling, c-002 msg 0dac3b66). Queries `do_spl_dispatch_lease show` (read-only); does NOT touch `spl-dispatch-lease*`.
- **Known limit (accepted, fails closed)**: `hub-tail` serves only the messages the holder's desk box holds (measured 2026-10-28, csitea topic 26a21b5a: the box held the owner's answers, not the poll another box posted). So a poll posted from another box's desk gets no acknowledgement (the active-poll check fails, nothing is posted), and a reply posted from another box is not seen by the de-duplication check. No fix in row B3.

#### 5. Test Plan & Red Controls
- **Test File**: `csi-spl-orc/src/bash/tests/spl-desk-poll-ack.tst.sh`
- **Red Controls**:
  1. *Non-owner response*: Agent ID `c-168` voting on poll -> script exits silently 0, sends 0 posts.
  2. *Duplicate reply prevention*: Topic where reply was already sent -> script exits silently 0.
- **Green Pass**: Valid owner `HUM-10` vote with `Poll: <uuid>` -> script executes `do_spl_desk_reply` posting `**In progress**: noted.`, and pokes topic owner.

---

## Rule 6: Machine-Stamped ISO / UTC Clock Times in Posts

> **Objective**: Standardize and automate time generation across all dispatcher posts, eliminating manually calculated time strings and enforcing `how-to-post.md` Section 4 compliance.

#### 1. Trigger
- An agent or script prepares a post body containing time template tokens or invokes `do_spl_desk_reply` / `do_spl_desk_post`.

#### 2. Exact Deterministic Checks (Safe for zero intelligence)
1. **Machine Token Expansion**:
   - `{{NOW_UTC}}` -> Formatted as `HH:MM:SSZ` (e.g. `17:15:30Z`).
   - `{{TODAY_UTC}}` -> Formatted as `YYYY-MM-DD` (e.g. `2026-10-25`).
   - `{{NOW_ISO}}` -> Formatted as `YYYY-MM-DDTHH:MM:SSZ`.
   - **The 10-25 Defect Insight**: On 2026-10-25, an agent typed the wrong UTC hour WITH a `Z` suffix (typing local EET time as UTC). No syntax linter can detect an incorrect hour number when it is syntactically valid `Z`; only deterministic machine token expansion eliminates this error class entirely.
2. **Supported Time Grammar (`how-to-post.md` Section 4)**:
   - Accept short UTC times: `HH:MM:SSZ`, `HH:MMZ`, `10:4xZ` (x = "about"), and ranges `10:15-10:17Z`, `09:53Z..10:23Z`.
   - Accept ISO 8601 date-times with a zone: `Z` or timezone offset such as `+03:00` (which `how-to-post.md` Section 4 explicitly permits and translates for the reader).
3. **Refusal Invariant (No Guessing)**:
   - Do NOT attempt to "automatically convert" raw colloquial times (e.g. "at 3pm local"). Guessing the timezone can introduce severe errors. Unrecognized or ambiguous times must be REFUSED with a clear linter error.

#### 3. Refusals & Escalations
- **Ambiguous Relative Time**: If post body contains colloquial times without a timezone, pre-post linter halts with error.

#### 4. Execution Location
- Filter library `csi-spl-orc/src/bash/run/spl-post-time.func.sh`, integrated into `csi-spl-orc/src/bash/run/spl-desk-reply.func.sh` and `csi-spl-orc/src/bash/run/spl-desk-post.func.sh`.
- **Built (row B1, SPL-4023)**: `spl_post_time_apply` runs first in both actions, right after the body is read (FATAL, nothing sent). One clock reading per post fills all three tokens; any other `{{NOW_*}}` / `{{TODAY_*}}` token is refused. Refused as colloquial: an am/pm hour (`3pm`, `9 a.m.`), a clock time with no zone (`10:45`), one with a named zone (`13:45 EEST`) and an ISO date-time with no zone. Text in `code` or a fenced block is not read, so a log line or a duration that is no clock time goes there. Try a draft without posting: `cd csi-spl-orc && POST_TIME_BODY='Taken at {{NOW_UTC}}' ./run -a do_spl_post_time` (no body: the three stamps). `how-to-post.md` section 4 is a Qto export; its token paragraph is written in the Qto doc, not here.

#### 5. Test Plan & Red Controls
- **Test File**: `csi-spl-orc/src/bash/tests/spl-post-time.tst.sh`
- **Red Controls**:
  1. *Ambiguous time*: Body containing `at 3pm today` without zone -> linter rejects with error.
- **Green Passes**:
  1. Draft containing `Taken at {{NOW_UTC}}` -> expands to exact current machine UTC time.
  2. Draft containing valid Section 4 forms (`10:4xZ`, ISO with `+03:00`) -> passes unaltered.

---

## 4. Analysis of Secondary Mechanical Steps & Queued Bug Rows

In message `604472ca`, standby dispatcher `c-003@sat` highlighted seven candidate friction points. Here we evaluate their disposition and confirm disjointness against queued bug rows:

| # | Candidate Mechanical Step | Operational Problem | Proposed Solution & Architecture | Fit & Disposition |
|---|---|---|---|---|
| **C1** | **Standby Inbox Auto-Archive** | Standby dispatcher (`c-003` while `c-002` holds lease) receives pokes for broadcast messages and channel copies, waking model needlessly. | Daemon monitors `$SPOOL_ROOT/<standby-id>/inbox/`. When in `STANDBY`, auto-archives unaddressed copies. | **Accepted**: Extension row B7 (`spl-standby-archive.func.sh`). |
| **C2** | **Dynamic Dispatch Holder Routing** | Lanes send final reports to hardcoded `c-002`, failing when `c-003` holds lease. | Route to active lease holder. Queued bug row `c002-bug-ksr-reporter-dispatch-holder` fixes `ksr_reporter` in `kill-your-self-report.sh`. Spool-send dynamic resolution is complementary. | **Handled**: Covered by `c002-bug-ksr-reporter-dispatch-holder`. Do not modify its files in rows B1–B6. |
| **C3** | **Cross-Box Path / File Inlining** | `<box-far>` cannot read local files on `sat` (`/var/spool-hub/...`). Cross-box messages citing local paths fail. | Update `spool-fleet-relay.sh`: detect referenced sat file paths in message body and embed contents as payload attachments when relaying across boxes. | **Accepted**: Extension row B8 (`spool-fleet-relay.sh`). Note: Does NOT solve or collide with `c002-bug-placer-brief-other-box` (which fixes placer brief reading in `spl-spawn-place.func.sh`). |
| **C4** | **Deterministic Ask Bookkeeping** | Dispatchers manually run `ask_put`, `ask_ack`, and `ask_close` when handling asks. | Automatically mark ask `done` when an outgoing message of kind `result` (or task completion) on the matching task ID succeeds. **Never** close on an `In progress` note! | **Accepted**: Extension row B9 (`spl-asks-auto-close.func.sh`). |
| **C5** | **DM Reply Starter Fallback** | Owner DM waited 35 minutes because only session starter could reply. | Add fallback authorization allowing active dispatch lease holder to answer DMs when starter session is dead. | **Handled**: Already queued in bug row `c003-bug-dm-reply-starter-gone`. |
| **C6** | **Deterministic Handoff Generation** | Each rotation requires manually writing open items handoff file. | Synthesize handoff file from active queue state (`do_spl_spawn_place`), open asks (`asks.json`), and hold notes. | **Accepted**: Extension row B10 (`spl-handoff-render.func.sh`). |
| **C7** | **Unified `do_spl_verify_done`** | Multiple disjoint checks to confirm whether a lane is done. | Compose `do_check_lane_served` and `do_spl_done_claim_check` into a single action returning binary `PASS` or `FAIL`. | **Accepted**: Incorporated directly into Rule 2 (Row B5). |

- **Remote placement never doubles a seat (SPL-8593)**: a placement on another box files its request on a v5 task id, and the local fallback first reads a late reply and a live lane for the slug; the rule: [HOWTO-satellite-work.md](../../doc/md/HOWTO-satellite-work.md), "Late reply before local fallback".

### Queued Bug Row Disjointness Confirmation (Resolves N4, N10, N11, X6):
1. `c002-bug-ksr-reporter-dispatch-holder` (Resolves N11): touches `csi-spl-orc/src/bash/features/spawn-agents/scripts/kill-your-self-report.sh` (`ksr_reporter`) and `test-kill-your-self-report.sh`. (Does NOT touch `spl-asks-tick.func.sh`, which is listed under "Must NOT touch"). Build rows B1–B6 touch neither of those files.
2. `c002-bug-lane-issue-end-apply-only`: touches `spl-lane-issue.func.sh`. Build rows B1–B6 touch neither file.
3. `c002-bug-placer-brief-other-box` (Resolves N4, X4): touches `spl-spawn-place.func.sh`. Row B6 (Rule 3) touches `spl-spawn-place.func.sh:584` (`spl_spawn_place_launch`) and is therefore **strictly ordered AFTER `c002-bug-placer-brief-other-box`**.
4. `c-184@sat` lease scripts (Resolves N10, X6): rows B1–B6 do NOT touch `spl-dispatch-lease*` or `spl-orch-lease*`. They perform read-only lease queries via `do_spl_dispatch_lease show`.

### 4.1 The owner's prio word puts its ask at the head of the queue (v0.7, SPL-5524) — RETIRED (v0.10)

> **Retired 2026-11-26** by spec 150 section 3.4.2, build row B14 (SPL-6622; owner HUM-10, poll `32527755` Q2 = B "Drop the word rule"). Under spec 150 v1.8 priority 1 preempts running lanes, so scanning prose for `prio` / `urgent` raised false escalations. The hub no longer scans posts: `owner_prio_word.go`, its tests and `SPOOL_HUB_OWNER_PRIO_WORDS` are deleted. A priority is set only by the topic's 1..5 chooser, a trailing `prio:N` token on a new topic's first post (`hub/topic_create_prio.go`), the channel default, the issue priority field or the operator queue. What stays from this section: the operator copy (`priorityToOperator`, `priorityOperatorTenant` in `hub/topic_priority.go`, test `TestTopicPriorityOperatorQueue` in `topic_priority_test.go`) and the placer's priority 1 head (`spl-spawn-place-owner-prio.tst.sh`). The text below is the v0.7 design, kept as history. Test of the retirement: `TestOwnerPrioWordRemoved` (`hub/topic_create_prio_test.go`, case C410).

Origin: csitea weekly item 10 (topic `48d75e5f`, poll `d0c7b716`, ticked by HUM-10 in msg `457da676`). Evidence (c-518's, not re-measured): queue positions up to 74 of 80, and "priority one" written twice by the owner (`89bedc75`, `28ad6624`) before a dispatcher acted on it.

- **Trigger**: a browser post, stored, whose author is a signed-in member that owns the workspace (`rbac` TenantOwner) or is the biz owner of the operator workspace. A member, an admin, a guest socket or an agent never triggers it. The body holds one word of the hub list `SPOOL_HUB_OWNER_PRIO_WORDS` (default `prio,priority one,urgent`) as a whole word: no letter, digit or underscore on either side, any case, a space inside a word matching any white space. `prioritize`, `priority` and `urgently` do not match. Only the owner's own words count: a fenced code block, an inline code span and a `>` quote line (a reply quoting a post, the WUI's "Chat about this" prefill) are dropped before the match. A note to self and the lobby topic set nothing.
- **Effect, at once, in the hub** (`csi-spl-api/src/go/spool-hub-api/internal/hub/owner_prio_word.go`, after the ack of the send): the topic's priority is set to 1, as `PUT /v1/topics/{task_id}/priority` would (its issues and lanes follow; open views get the `topic_priority` frame). The queue ranks by the discussion's priority first (`askPositions`), so every queued ask on that topic leads the queue on the next list. The hub logs `owner prio word: topic priority 1` and one `owner prio word: queued ask moved` line per queued ask, with its position. A topic already at 1 logs one line and writes nothing.
- **Across workspaces** (R7 W1, item 10's own case: the topic is in csitea, the spawn queue in the operator workspace): when the poster owns the operator workspace and the topic is in another workspace, the hub also sets the topic's priority 1 in the operator workspace, whose queue ranks its asks by that row, and logs the operator workspace's asks it moved. Another workspace's own owner sets the topic in that workspace only and never reorders the operator workspace's queue.
- **Placement**: the placer (`spl_spawn_place_band`) takes a priority 1 head as it is, after a `ci` or flagged head and before a review seat and the class bands, logging `INFO priority 1 head`.
- **Limits**: two topics at priority 1 share the head in the hub's order (class, then time in line). The word list is a hub env var, not yet a `csi-spl-cnf` key; set and empty turns the feature off (unset = the default words).
- **Tests**: `TestOwnerPrioWordMovesAskToHead`, `TestOwnerPrioWordRefusals`, `TestOwnerPrioWordOff`, `TestOwnerPrioWordOperatorQueue` (`owner_prio_word_test.go`), `TestLoadHubOwnerPrioWords` (`internal/config`); `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh`. Red controls: without the hook the ask stays at position 2; a substring match moves it on `prioritize`; without the owner check a developer's or an admin's post moves it; origin/master's placer takes the review seat over a priority 1 head; without the operator workspace step the operator owner's post leaves op's ask at 2; without `prioOwnText` the quoted, code span and fence posts move it; without the empty-value check `SPOOL_HUB_OWNER_PRIO_WORDS=""` loads the 3 defaults.

### 4.2 The dependent queue row: an ask held until its prerequisite lands (v0.8, SPL-5874)

Origin: owner HUM-10, csitea topic `dfe850d9`, msg `01e9793b` (2026-11-18): "automate every single thing that can be automated". The miss: spec 170 B3 was to be queued "after B2 lands" in a dispatcher note only; B2 landed on 2026-11-15 (`6b5667bad`) and B3 sat unqueued for 3 days until the owner asked (ask `9d54a51b`). Orchestrator GO: c-001 msg `b8477882`.

- **Input**: `do_spl_spawn_enqueue` takes `SPAWN_AFTER=<issue key | row slug>` and an optional `SPAWN_AFTER_DELAY=<minutes>` (whole minutes 0..1440, default 0; the rounds rulebook R16 allows 30). The row must be placed (`SPAWN_PLACE=<vendor>:<slug>`) with its brief here: the prerequisite is written into that brief as `After: <x>` and `After-Delay: <n>` lines, so it travels with the brief to the box that places it. A hand-written `After:` line in a brief is the same thing.
- **Refused at enqueue** (one FATAL line, nothing queued, the brief untouched): a key the hub does not know (`not_found`), a key that is `diss` (it will never land), a key the hub could not be asked about and no trunk commit closes, a slug with no brief here that was never placed from this box and that no row of the hub's queue was ever placed as (`<vendor>:<slug>`, any box, any state), the row's own slug, a value that is neither a key nor a slug, a bad delay, `SPAWN_AFTER` with no `SPAWN_PLACE`, `SPAWN_AFTER_DELAY` alone.
- **Landed** (read on `origin/master` of the placer's checkout, `SPAWN_AFTER_GIT_DIR`, fetched once a tick while such a row waits):
  - an issue key: a trunk commit closes it by the close rule of [lane-issue-and-docs.md](../../doc/md/lane-issue-and-docs.md) (`li_landed`: a `fix|feat|perf|refactor` subject with the key in its scope, or a `Closes:` trailer). A `docs(...)` commit citing it does not count.
  - a row slug: its lane's issue landed by that same rule. The lane's key is the slug brief's `Issue:` line, else the key the placer read from the launcher's `<ID> carries issue <KEY>` line when it launched that slug (`<asks dir>/.place.slugs`), else, for a lane on this box, its `lifetime/issue`, else the `issue_key` of its lane row on the hub (`do_spl_lane_map`, done rows too: `<id>@<box>` with branch `<id>-<slug>` or `<id>-rotate[-N]`; an empty branch never matches), written back into `.place.slugs`. The lane map answer is kept in `<asks dir>/.place.lanes` for `SPAWN_AFTER_LANES_MIN` (default 15) minutes, a miss included, so a tick reads it at most once. That last step is for a slug placed on another box: the far launcher's issue line never comes back (SPL-5929). No key known yet: held, and the reason says so; a hub that did not answer holds too, with that reason, never frees.
  - a row slug whose lane pushed `review/<slug>` to origin (SPL-6261): that branch decides, before any key. Landed = every commit of the branch not on trunk has a twin on `origin/master` since their merge base (the same stable patch-id, else the same subject: a rebase or a conflict fix on landing), or the branch is under trunk; the land time is the newest twin's committer time. A slug with no such branch falls back to its lane's key as above, and the placer logs one `WARN after: <slug> has no review/<slug> or review/<agent id>-<slug> on origin: judged by its lane's issue key` line. Without a `review/<slug>`, a `review/<agent id>-<slug>` (the id as in spec 061 section 0; no other prefix counts) is judged the same way (SPL-9701): of several, one fully on trunk is enough, and the log and the `HELD` reason name the branch that decided. Seen 2026-12-27 (n=1): ask `3a7c54f0` (SPL-9613 part 4b, priority 1) stayed held about 20 min after part 4a, pushed as `review/c-837-<slug>`, was on trunk, because no commit closes a multi-piece issue's key before its last piece. Why: one key is cited by several commits (a split fix of the same lane, a multi-row issue), so a key on trunk does not prove the row's own work landed. Seen 2026-11-22 (n=1): spec 154 B16 was held `After: c002-s154-b8-contacts-sync`, B8's lane landed a split fix `bbc56e5e5` `fix(api, SPL-6253)` on its key, B8's review head `ef51ede0c` was not on trunk (`git merge-base --is-ancestor ef51ede0c origin/master` -> 1), and B16 was placed. The lane's `push-master/pushes.log` was not used: it holds that split fix as the lane's only range, so it would release the same row.
  - a row slug with no such branch whose brief says `Issue-Role: shared` (SPL-6721): a row of a multi-row issue cites the key outside its commit scope with no `Closes:` ([lane-issue-and-docs.md](../../doc/md/lane-issue-and-docs.md) 1.6, SPL-6257), so no commit ever closes the key for it, and every row's commits cite the same key. Its own work decides, read the way the exit gate reads it (`li_own_cites`): the `<base>..<sha>` ranges its lane's `do_spl_push_master` appended to `lifetime/push-master/pushes.log`, on `origin/master`, whose message names the key; the land time is the newest such commit's committer time (`spl_spawn_after_shared_landed`). The lane is the slug's `.place.slugs` agent on this box, and its lifetime is each generation (the live dir, a `.retired/<id>.<utc>` one) whose brief has the slug brief's first heading, so a sibling row's commit on the same key, and a reused id's later lane, never release it. The key's close rule never releases a shared row (SPL-6735): the key says nothing about whether this row was built. A slug with no `.place.slugs` row on the placer's box is looked up on the hub's lane map (a lane row on branch `<id>-<slug>`, any box; `spl_spawn_after_hub_lane`); found nowhere, it is held "never placed"; a hub that did not answer holds it too. A shared row whose lane ran on another box is held, the reason naming the lane and the box: its `pushes.log` is on that box and no other box reads it, so only its own `review/<slug>` on origin, with every commit's twin on trunk (the rule above), releases it. Seen 2026-11-28 (n=1 read each, `do_spl_spawn_queue` on the placer's box, tree `5043d07ba`): six spec 190 rows printed RELEASED after W1 (`c002-s190-w1-wui-editor-media-insert`, SPL-6152), which was queued (ask 897752f8) but never placed (no `.place.slugs` row, no hub lane row, no lifetime, no commit); its "landing" was the spec docs commit `5d9bcef49` (`Closes: SPL-6152`). The spec 071 rows after T12a and T13 (SPL-6318) read "lane is not on this box", while those two were placed nowhere either; they now read "never placed". Seen 2026-11-27 (n=2): A1b and A2 of topic 8acbaf69 (SPL-6385) stayed held after their prerequisites landed (`a464b5399` `perf(ci-a1)`, `03616908d` `perf(ci-a1b)`) until a holder released them by hand. Open: both prerequisite lanes ran on another box than the placer (`.place.slugs` of the placer's box: `c-160@<far box>`, `c-966@<far box>`), so this rule alone would still hold those two; a proof the placer can read across boxes is not built yet.
  - a row slug placed by another box's placer (SPL-7146): its brief and its `.place.slugs` row live on that box only, but its queue row is the fleet's. The enqueue therefore also asks the hub's queue (`spl_spawn_after_hub_row`: `spl_asks_hub_list`, the asks read of `do_spl_spawn_queue`, every state) for a row placed as `<vendor>:<slug>`; found, the row is queued. A queue that did not answer refuses nothing: the row is queued with one `WARN`, and the placer holds it until the slug is known. Its lane's key is then read from the hub's lane map (`spl_spawn_after_hub_lane`, then `spl_spawn_after_hub_key`), so it is held until that key lands. Seen 2026-12-03 (n=14 runs on the placer box, from 08:33Z): the resume of c-775 (SPL-7060, ask `2114619b`) after `c001-s192-l5-kind-pause-seat-restart`, whose brief was on another box, was refused every minute "no known row slug ... never placed from this box".
  - The brief asked for "the lane's done-claim verdict landed" for a slug. That verdict lives in the done-claim ledger of the box that judged it, has no lane column and is pruned after 48 h; the lane's issue landing is the same proof read from git, on any box, for good.
- **Held**: the placer (`spl_spawn_place_after_hold`, step 2g) leaves the row queued and out of the tick's line, never acked or closed, so no close of another row drops it. `.place.wait` carries `held: waiting on <x>: <why>`; `do_spl_spawn_queue` asks the same `spl_spawn_after_state` and prints `HELD <ask8> <slug> after <x>: <why>` and that WAIT line; a queued row whose prerequisite is free (landed, past its delay, not yet placed for want of room) prints `RELEASED <ask8> <slug> after <x>: <x> landed <time>` instead (SPL-6701). The view is read-only: it judges on the last fetched trunk (the placer's tick fetches it) and writes nothing under `<asks dir>` (`SPAWN_AFTER_READONLY=1`: no `.place.lanes`, no `.place.slugs` key write-back), each prerequisite once.
- **A row that cannot be judged is held** (SPL-9342): the tick's whole row list goes to jq through a file, never as one argument (Linux takes at most 128 KiB in one). A jq that fails on that list holds every row for the tick, with one `WARN hold: jq could not list the rows`. A brief that is on the box but cannot be read holds its own row only (`held: its brief <file> cannot be read on <box>, so its After: line is unknown`); the rows behind it go on, and at priority 1 it holds no lower row (`spl_spawn_q_p1_stuck`). A brief that is not on the box is fetched from the hub first, else held (section 4.4). Seen 2026-12-23 and 2026-12-24 (n=3, one box's placer log, origin/master `33d31fb122` and `2787e69ecd`): with about 110 rows the log says `jq: Argument list too long`, no `After:` line was judged, and asks `5d489f89`, `56781ced` and `24091653`, held in the ticks before, were placed. Test: cases 18 to 20 of `spl-spawn-after.tst.sh`.
- **Released**: the land time is the committer time of the oldest closing commit; once it plus the delay has passed, the row joins the line and is placed by the normal rules (bands, room, gap, one at a time), once: the placement closes the ask.
- **Never held unseen** (v0.9, SPL-5897; R7 c-434 W1 of SPL-5874): each tick the placer (`spl_spawn_after_alarm`) re-checks every held row it can launch. A prerequisite that will never land (a key that went `diss` or is unknown on the hub after the enqueue, a slug known nowhere, a bad `After:` line hand-copied into a queued brief, which skipped the enqueue check) gives the dispatch lease holder ONE note per ask with the close command (`ASK_ID=<ask8> ASK_STATE=declined ASK_REASON=... ./run -a do_spl_ask_close`); a hub that did not answer is no verdict. The hub is read at most once per `SPAWN_AFTER_CHECK_MIN` (15). A row still held `SPAWN_AFTER_ALARM_MIN` minutes in line (cnf `env.box.spawn_after.alarm_min`, default 1440; 0 = never) gives ONE held-age note. `<asks dir>/.place.after-alarm` keeps what was sent; an undelivered note is retried next tick. The row stays queued: ending it is the holder's call.
- **An intended hold is no alarm and no supply** (v0.9, SPL-5897; R7 c-434 N1, N2): a logged review seat its `After:` line holds (e.g. a reviewer row waiting on its GO) is skipped by the review-seat alarm (`spl_spawn_place_seat_alarm`, `spl_spawn_after_held`), and a row its `After:` line holds is not queued supply of its class (`spl_spawn_place_supply`, `spl_spawn_after_unheld`), so the band supply blocker still fires. Its line then names the held rows (`no unheld <c> row is queued; held: <ask8> after <target>, ...`), and while that held set equals the one the last blocker named (`<asks dir>/.share.<c>.held`) it repeats only every `SPAWN_SHARE_HELD_REPEAT_MIN` minutes (default 360) instead of every `SPAWN_SHARE_SUPPLY_MIN`; a new or released held row keeps the hourly cadence (SPL-7372).
- **A held seat says what it is** (SPL-6219; owner HUM-10, msgs b8f1b546 and c97d462d, 2026-11-21: "what is the issue, which reviewers, what is the thing"): each seat line of the review-seat alarm, in the #alerts post and in the holder's note, ends with `reviews: <Issue: key> "<brief heading>"; seat: <placement vendor>[; author: <Author: lane>]` (`spl_spawn_place_seat_what`), and `reviews: brief not on this box` when the brief cannot be read here. The #alerts post still never carries the slug or the hold line, only the hold's class. Test: case 40m of `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh`.
- **Code**: `csi-spl-orc/src/bash/run/spl-spawn-after.func.sh`, called from `spl-spawn-enqueue.func.sh`, `spl-spawn-place.func.sh` and `spl-spawn-queue.func.sh`. **Test**: `csi-spl-orc/src/bash/tests/spl-spawn-after.tst.sh` (red on origin/master `8de44d393`: rc 1, 20 FAIL lines (19 failed checks + the `FAIL: 19` summary) and 2 PASS; green on the lane's tree: rc 0, 20 PASS lines + `PASS: all`; n=3 each, the R7 by c-434@sat measured the same). SPL-5897 cases 8..11 (N1, N2, W1 diss and hand-copied line, W1 held-age): red on origin/master `a58cc3434`, rc 1, 5 FAIL checks; green on the lane's tree, rc 0, `PASS: all`. SPL-6261 case 12 (the row's own review commits): red on origin/master `bbc56e5e5`, rc 1, 6 FAIL checks (the held row placed on the split fix's key); green on the lane's tree, rc 0, 45 PASS lines incl. `PASS: all`.

### 4.2a Which review-seat holds raise an alert (SPL-9930)

Origin: HUM-10, 2026-12-28, t1 `d6d26697`, msgs `e6c61900`, `acffa90f`, `65be26ca`: the same review-seat alerts "keep poppping up on regular basis". HUM-10's rule that priority 1 goes first is not changed.

**Part 1. What the code does.** Functions `spl_spawn_place_*` are in `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`, `spl_spawn_q_*` in `spl-spawn-queue.func.sh` beside it.

| hold class | alert | minutes | cnf `env.box.seat_alarm` |
|---|---|---|---|
| seat behind a priority 1 row, or behind a pinned row of a higher priority (`PRIO-01 first`) | no | never | |
| any row held by a `pause` | no | never | |
| any row held by its work window, which opens again by itself (SPL-10344) | no | never | |
| any row held by its `After:` line | only by the alarm rule of section 4.2 | | |
| priority 1 row that cannot start | yes, naming that row and its cause | 15 | `p1_stuck_min` |
| capacity: CPU overflow, lane cap, free capacity, window ceiling, CI cap, box limits, hardware load | yes | 60 | `capacity_min` |
| vendor quota: weekly or agy | only when another allowed vendor can review | 30 | `quota_min` |
| box cordoned, box draining, silent box, box health, disk, vendor CLI missing (the agy program or its login too), brief on another box, brief not readable, workspace box rule, a work window with no next opening (`work window, no opening`), failed start, lane map unread, unknown (`other`) | yes | 30 | `other_min` |

- **Who acts, and where it goes**: the dispatch holder gets a note ([alarm-kind-note.md](alarm-kind-note.md)) with the slug and the whole hold line. #alerts gets the ask id, the minutes, the class from a fixed list and what the row is (issue key, brief heading, vendor), never the slug or the hold line (section 4.2).
- **A private job shows no title in #alerts** (SPL-10206, `spl_spawn_place_brief_private`): the line has the issue key, `a private job` and the vendor; the holder's blocker is unchanged. A title is shown only when the brief's header proves an ordinary t1 job: a `Kind:` line, not `secret`, no data-rule marker, t1 named as its workspace and no other one, only `SPL-` keys on `Issue:` and `Epic:`. Anything else counts as private. Test: cases 40n and 42c of `csi-spl-orc/src/bash/tests/spl-spawn-queue-cron.tst.sh`.
- **The times** (`spl_spawn_place_alarm_cnf`): whole minutes, read each tick. A key that is missing takes the default above; a bad value does too, with one `WARN`. For a priority 1 row they count its time in line, so one that has waited longer alarms as soon as its hold is seen. For a review seat they count the time it has been held (next line), and its alarm states both times.
- **How long a seat is held** (SPL-10058, `spl_spawn_place_seat_held_r`; on 2026-12-30 a cordon of under 4 minutes raised an alarm for 12 seats that had been 30 to 133 minutes in line): each tick of the dispatch holder's placer, also inside the gap between alarms, writes one line per logged seat that is held to `<asks dir>/.place.seat-held`: the ask, since when, the last tick.
  - A hold that changes its reason or its class goes on counting. A tick in which the seat could start ends it. The next try of a silent box or of a failed start does not end it.
  - Time under a hold that never alarms (behind a priority 1 row, the priority barrier, a pause, an `After:` line, a work window) is not counted, and what was counted before it stays. Else a short cordon after two hours behind a priority 1 row would alarm at once, the same fault again.
  - No record, a record of the future, or one with no tick for `SPAWN_PLACE_SEAT_HELD_GAP_MIN` (30) minutes: it counts from now. So when the lease moves to another box, whose placer has no record, a held seat alarms up to its class's minutes later, never too early.
- **Which rows** (`spl_spawn_place_seat_alarm`): logged review seats (`spl_spawn_place_seats`), and every queued priority 1 row, a `ci` row too, whether or not a seat waits behind it (`spl_spawn_place_p1_alarm`). A seat of priority 3 to 5 that the priority barrier holds is skipped (`spl_spawn_place_held_jq`).
- **How often**: once per ask, and at most one seat alarm per `SPAWN_PLACE_SEAT_ALARM_GAP_MIN` (30) minutes. The alarm of a priority 1 row is outside that gap: it neither waits for it nor starts it. One alarm may name several rows.
- **A seat that may pass** (`spl_spawn_place_seat_past`): a seat with no hold line of its own, or only a `no room:` one, is judged on the room now. A CPU overflow, lane cap or free capacity hold (`spl_spawn_place_seat_hold`) raises no alarm when a box has room at the review seats' own mark.
- **The class** (`spl_spawn_place_hold_class`) is read from the hold line. `PRIO-01 first` and `paused` are read first, so a slug named in such a line never gives another class. A line that quotes another one is read before the one it quotes: a full box and the pick without it is `window ceiling`. A full pinned box is a capacity class, whatever words its hold uses: at or over its high mark, `WINDOWS` or `AGENTS` at the ceiling, `NO ROOM`. The same holds for the last look before a launch and for `spawn-window`'s own hold. A line no pattern knows is `other`, so a new or reworded hold line needs its case in `spl-spawn-place-hold-class.tst.sh`.
- **A work window raises nothing** (SPL-10344; on 2027-01-01 three priority 1 refactoring reviews waiting for their 19:00Z window raised "3 priority 1 row(s) cannot start and need somebody to act"): the window opens by itself, nobody has to act. Its line says when the row is placed (`placed from <time>`). A line that says `placed from the window's end` knows no next opening: it is the class `work window, no opening` and alarms after `p1_stuck_min` (a priority 1 row) or `other_min` (a seat). A work window table that cannot be read holds no row (`spl_ww_state`, fail-open), so it writes no work window line at all. Once the window is open, a row that still does not start alarms for its new hold, after that hold's minutes.
- **Another vendor can review** (`spl_spawn_place_quota_other`): the review precedence of the brief has a vendor that is not out, other than the one the hold line names (the seat's own when it names none). A brief that is not on this box cannot be judged, so the seat alarms.
- **A priority 1 row that cannot start holds no row** (`spl_spawn_q_p1_stuck`, `spl_spawn_q_p1_r`). The causes it knows, each of which alarms but the `After:` line, the pause and a work window that opens again:
  - its `After:` line, its work window, its paused topic, or its brief here that cannot be read;
  - its last hold (`spl_spawn_q_p1_hold_class`): a cordoned box, a silent box, a failed start, agy out or missing, or its pinned box past the vendor's weekly mark;
  - an unread lane map, only on a home placer that may not start the row (`spl_spawn_q_p1_hold_r`); a home placer raises no alarm;
  - it counts as priority 1 only because another row waits on it, and nobody can launch it.
- **A cordon that names one box** (`spl_spawn_q_p1_hold_r`, SPL-9887) counts on that box, for a row pinned to that box, and where this box may not start the row. Elsewhere the priority 1 row can start, so it holds the seat and raises nothing. A cordon that names no one box counts everywhere.
- **Any other cause still holds the rows behind it** (`spl_spawn_place_p1_hold`): for example a full pinned box, box health, disk, a missing brief or a brief on another box. The seats behind are silent, so the priority 1 row itself alarms on this box's hold line for it (`spl_spawn_place_p1_cause_r`): after `capacity_min` for a capacity class, else after `p1_stuck_min`. A priority 1 row with no hold line or a `no room:` one can start and raises nothing.
- **One tick late** (`spl_spawn_place_tick`): the alarm reads the hold lines of the tick before. A cordon that ended in between raises nothing: the box pick no longer shows it (`spl_spawn_place_cordon_over`). Any other hold that ended in between may still alarm once.
- **The exception is a `no room:` hold** (`spl_spawn_q_p1_review_pass`, section 4.6): when every priority 1 row ahead has that line, the seat gets no `PRIO-01 first` line and is judged on the room itself.
- **Tests**: case 10 of `csi-spl-orc/src/bash/tests/spl-spawn-place-pin-p1.tst.sh` (which hold alarms, and when), `spl-spawn-place-hold-class.tst.sh` (the class and minutes of each hold line, as the code writes it), cases 40 to 42 of `spl-spawn-queue-cron.tst.sh` (the whole tick).

**Part 2. Target, not built.** Nothing: the table HUM-10 asked for is built (part 1).

### 4.3 One ask, one seat: a box's spawn-reply ends the placing row (v0.13, SPL-8624)

Origin: c-001@box2, 2026-12-19 (msgs `7eb02d65`, `49a988e5`): ask `865e7630` was placed twice, `c-294@sat` by spawn-remote (its reply `status: ok` at 16:40Z) and a second seat by the box2 placer, whose close was refused `ask_closed (already done by c-001@box2: placed: c-294@sat)` (box2 `cron.out` 186852-186854). The same hour four rows stayed `placing` after their box had answered, until a hand close (`845cbb50`, `97fdb10b`, `ef61f25f`, `865e7630`).

- **The reply is read** (`spl_spawn_place_replied`): a spawn-request in the holder's spool (inbox, outbox, archive, the last `SPAWN_PLACE_REPLY_MIN`, 240, minutes) whose head carries `ask: <id>`, and the spawn-reply `status: ok` whose `request:` is that request's msg_id, give `<id> -> <agent>`.
- **Each tick, first** (`spl_spawn_place_replied_close`, before step 1 STALLED): a queued row, or a row this placer acked (placing), that has such a reply is closed `placed: <agent>` (`spl_spawn_placed_close`: the sender told, an R7 seat's reviewer set). It is never put back in line by `SPAWN_PLACE_LOCK_MIN` and never launched again; a row another holder acked is left to it.
- **Right before the launch** (`spl_spawn_place_still_ours`, after the ack): the ask is read on the hub again. Anything but `acked` by this placer (closed, declined, paused, back in line, acked by another) is not launched: one line `INFO ask <id8> is no longer this placer's since its ack (...)`, and the next row goes. A reply found here closes it as placed in the same way. A hub that does not answer launches nothing and leaves the row placing.
- **Queued again with another placement while a tick runs** (SPL-7786; ask `cb545c0a`, 2026-12-12: queued again `agy` -> `claude` at 02:16:38Z, seated as agy at 02:17:36Z): the same two reads compare the row's placement on the hub with the one the tick read at its start. Different before the ack (`spl_spawn_place_unclaimed`): not started, the next row goes. Different after the ack (`spl_spawn_place_still_ours`): put back in line at its place, not started. One `INFO ask <id8> was queued again as <new> since this tick read it as <old>` line; the next tick judges the new vendor, slug and pin through every hold. A review seat the tick itself moved to another vendor (`spl_spawn_place_review_vendor`) is compared by the hub's placement (`_hp`), so its own move never holds it. **Not covered**: a re-enqueue that lands after the second read. **Test**: case 19 of `spl-spawn-place-cross-box.tst.sh`.
- **Not covered**: a hand close that lands during the launch itself (the launcher is already running). A placement made with no spawn-remote request (a hand `spawn-window.sh`) closes itself since SPL-9543, and a row left acked is closed or put back by section 4.9.
- **Code**: `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`. **Test**: case 14 of `csi-spl-orc/src/bash/tests/spl-spawn-place-cross-box.tst.sh`.

### 4.4 A queued row whose brief is on another box is named (SPL-8503)

A queued row's brief lives only in the briefs dir of the box that queued it, the row's `writer_box`. A placer on another box reads no `After:` or `Issue:` line for it, so the PRIO-01 gate (`spl_spawn_q_p1_pre`, SPL-8310) cannot match it as a prerequisite. Seen 2026-12-18 (n=1, origin/master `227bbdb823`): priority 1 row `c1c62634` (`After: SPL-8241`) held its own prerequisites, the SPL-8241 R7 seats, for about 1 h on the placing box, until their briefs were copied there by hand. Measured 2026-12-19 on deb (origin/master `c5e3c97a0`, n=47, `SPAWN_QUEUE_FORMAT=json ./run -a do_spl_spawn_queue`): all 47 queued rows had `writer_box` sat, none of their briefs was in deb's briefs dir, and none had a hub `issue_key`. The guard (`csi-spl-orc/src/bash/run/spl-spawn-brief-missing.func.sh`) makes the gap visible before it stalls the queue:
- the holder's tick (`spl_spawn_place_tick`, never the home placer's) logs one `WARN ask <ask8> (<slug>, priority <n>, queued on <box>): its brief is not on <here>` per such row, only the first tick it is seen. `<asks dir>/.place.brief-missing` keeps the ids warned, and a row whose brief arrives and then goes again warns again;
- `do_spl_spawn_queue` prints `BRIEF-MISSING <ask8> <slug> (priority <n>, queued on <box>): no brief on <here>` per such row, and `do_spl_orch_inbox` lists the same lines in its section 4.

Built since, by SPL-8520 (`csi-spl-orc/src/bash/run/spl-spawn-brief-fetch.func.sh`): the enqueue puts the brief on the queue row as a hub blob (`brief_sha`) with its `Issue:` key (`issue_key`), and the placer's tick fetches a missing brief first (`spl_spawn_brief_fetch`). The 2p exemption (`spl_spawn_q_p1_pre`) already matched a prerequisite by the row's `issue_key` (SPL-8310 W1), so a row queued with its key is matched on any box. The guard therefore runs right after that fetch and names only what the fetch could not bring: a row queued before SPL-8520 (no `brief_sha`), or a blob that did not come or did not hash to `brief_sha`. **Test**: `csi-spl-orc/src/bash/tests/spl-spawn-brief-missing.tst.sh` (cases 1-4 red on origin/master `c5e3c97a0`: rc 1, 6 FAILED; whole file red on origin/master `50d8c65ab`: rc 1, 7 FAILED, 3 PASS; case 5 red with the fetch and the guard lines swapped: rc 1, 1 FAILED; green on the lane's tree: rc 0, 10 PASS, `ALL PASS`).

### 4.5 Review seats, takeovers and lands go before the author rows of their own priority (SPL-8926, SPL-9674)

The owner's review flow (global CLAUDE.md "Review flow", msg `67117faf`, 2026-12-18) has the dispatch holder place review seats and takeover lanes ahead of every new author lane. The band took a review seat only on the review-seat GO and only for a `-reviewer` or `-panel-seat` slug, and a LAND row only for `-land` / `-land-r<N>`, so in the 17:2xZ queue of 2026-12-21 (all priority 3, n=1) `do_spl_review_split`'s seats (`-r7`, `-tests-r7`), three `-takeover-r<N>` lanes and four `-land-<sha8>` rows sat behind six new bug author rows.

- **Placement order** (`spl_spawn_place_band`, `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`): ci row, priority 1 head (its own order: spec 150 section 3.4.1, SPL-9532), ci / flagged / dragged head, blocker, review seat on the GO, LAND row, then **a review row** (`spl_spawn_place_review_row_pick`, log `INFO review-row pick`), then the resume pick, the tiers and the class bands.
- **Strict priority** (SPL-9674; owner HUM-10, t1 `6d00fb7f`, 2026-12-26, msg `a7adc444`: "the prior one bypasses everything: prior 2 bypasses prior 3, prior 4, and prior 5. Prior 3 bypasses prio 4 and prio 5"): every pick after the ci, priority 1, flagged and dragged head reads only the rows of the highest priority in line (`spl_spawn_place_top`), so a blocker, review seat, takeover, LAND or resume row goes first only among its own priority. It ends SPL-9120 (from 2026-12-22 such a row of any priority 2..5 went before every author row of 2..5) and SPL-9110's place of a released priority 3 LAND row before priority 2. A priority 1 row's `After:` prerequisite keeps its place in these picks (SPL-8310). Logged review seats of several priorities go by priority, also in the pass of section 4.6.
- **A job that blocks a priority 1 job counts as 1** (SPL-9674; owner HUM-10, t1 `6d00fb7f`, 2026-12-26, msg `5eeda7af`: "if there is a 5 which is blocking the execution of 1, this 5 should be turned into 1"): while a priority 1 row waits on it (`After:`, directly or through a chain) a row, and the review, takeover and LAND rows of its issue, are read as priority 1 by every step above, and a running lane is not paused. Computed at each read, never written (`spl_spawn_q_p1_count`); one nobody can launch goes to the holder and holds nothing. The whole rule: spec 150 section 3.4.1.
- **The barrier** (`spl_spawn_place_held_jq`, spec 150 section 3.4.1) holds a review seat, takeover or LAND row behind a higher priority row that can start, like any row (Q13 = A again); so does the claim. One exception (SPL-9747): a LAND row of priority 2 or 3 whose brief states its PASS and GO passes it and PRIO-01 first while the boxes have room for every priority 1 row that can start and for it (spec 150 section 3.4.1, "A reviewed landing"). The other holds (load, quota, `After:`, cross-vendor, PRIO-01) still apply to the picked row.
- **Several starts in one run** (section 4.11): each later start reads the queue, PRIO-01 and the barrier again and takes the same band pick, so the order holds for it too.
- **The pause too**: the victim of `do_spl_lane_preempt` is the lowest priority first (5, 4, 3, 2), a worker before a review seat only within one priority (SPL-9674, msg `0fdfadef`; spec 150 section 3.4.1).
- **A row nobody can launch** (no placement, or its brief is missing) of priority 2..4 holds no other row: the next one that can start, of its own priority first, starts in the same round, and the head goes to the dispatch holder, one hand-off a round (spec 150 section 3.4.1).
- **The one slug rule** (`spl_spawn_place_review_row_jq`): a review seat ends `-reviewer` or `-r7` (so `-tests-r7`), is `hand-<box>-review-standing`, or is a panel seat (`spl_spawn_place_seat_slug`); a takeover ends `-takeover` or `-takeover-r<N>` (SPL-9093); a LAND row ends `-land`, then an optional round digit, an optional `-r<N>` and an optional `-<hex 7..40>` (`-land`, `-land-r<N>`, `-land-<hex>`, `-land-r<N>-<hex>`, `-land<N>-<hex>`; SPL-9110: `-land-r4-ade3f296` and `-land2-2a44fb5b` were missed), or its brief heading says LAND. The lander pick reads the same rule. The review-seat test of the vendor fall-over and the mistral review rule (`spl_lane_mix_review_target`) takes the same `-r7` seat (`-tests-r7`, `-code-r7`, `-delta-r7`, `-r<N>-r7`), not `-takeover-r7` or `-land[N]-r7` (SPL-9118: grok `c002-spl9075-r2-tests-r7`, Kind specs_and_docs, held at grok's weekly mark instead of falling over, 2026-12-22, n=1).
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-review-rows.tst.sh` cases 3 and 5 (SPL-9674: red on origin/master `778ed9be2`, 7 cases), `spl-spawn-place-prio-tiers.tst.sh` cases 3, 5 (five rows of four priorities, started one by one), 6 and `spl-lane-preempt.tst.sh` 1 and 9c, `spl-spawn-place-p1-open.tst.sh` case 10, `spl-spawn-place-landers.tst.sh` case 7, `spl-spawn-place-fill.tst.sh` case 11 (several starts in one run).
- **Both halves of a split R7 at one priority** (SPL-8942): `do_spl_review_split` puts and queues the TESTS seat's ask with the R7 (CODE) ask's discussion (its hub row when exactly one ask id matches the prefix, never the first of several, else the journal copy, else the brief's `Discussion:` / `Topic:` line), so the TESTS half ranks at its CODE half's priority instead of the default 3 (n=3 on 2026-12-21, moved or rebound by hand); none found: one `WARN no discussion on ask ...` line, queued as before. Test: `spl-review-split.tst.sh` case 11 (red on origin/master `46e00a21e9`: 3 of 3) and case 12, an ambiguous prefix (red on `e9b01dfe36`: 1 of 1).

### 4.6 A review seat may start while the priority 1 row ahead of it has no box with room (SPL-9429)

Owner HUM-10, t1 66e16d99, form msg `25b9c79a` (2026-12-24T12:08:14Z): "May reviews start while a priority 1 job is waiting for a box with room?", "only reviews may pass, and only while the priority 1 job has no box with room. New work still waits, as today."; answer msg `b6af3cf9`: "A - Yes, reviews only (recommended)". It narrows PRIO-01 first (SPL-8310, spec 206 section 2.13) for this one case.

From 2026-12-25 to 2026-12-26 SPL-9515 (msg `682cfe6f`) let it apply only when no priority-1 discussion had an unfinished issue; the owner withdrew that rule (msg `1b1fa6c9`, SPL-9581), so it applies again as written (spec 150 section 3.4.1).

- **The rule** (`spl_spawn_q_p1_review_pass`, `csi-spl-orc/src/bash/run/spl-spawn-queue.func.sh`), one function for the placer and the claim: a row PRIO-01 holds may pass when it is a review seat the placer's seat pass would take: a logged seat (`spl_spawn_place_seats`: a `-reviewer`, standing or panel seat slug on the review-seat GO, by its hub flag or the local `bypass.tsv`) whose brief, when it is on this box, has a first heading that says review (`spl_spawn_place_seat_pass`) and not LAND; never a takeover or a LAND row by slug. So a coding lane named `-reviewer`, an unflagged seat and a `-r7` row stay held in the placer (with their `PRIO-01 first:` wait line) and are refused by the claim, and a real seat behind such a row starts (round 1 FAIL no. 1 of SPL-9429). A brief that is not on this box: the claim passes the logged seat, the placer starts it only with its brief (`spl_spawn_place_seat_past`), as before. And EVERY priority 1 row that holds the line is queued with a last hold line that starts `no room: `. One priority 1 row that is acked, has no hold line yet, or is on any other hold (disk, box health, another box) holds everything, as before. The tick writes the room line only on the head of the line, so with two priority 1 rows in line the second has none and the review seats wait.
- **The priority 1 row keeps the first claim on any room.** The hold line is one tick old, so room is asked for again, now:
  - the placer (`spl_spawn_place_tick`) starts a passing seat only on a live load hold, through the review seats' own pass (`spl_spawn_place_seat_take`: a seat on the review-seat GO; no overflow pass since SPL-9529). With room, only the priority 1 row may take the place, also when the launcher then holds it, on a home placer whose priority 1 row is on another box, and on a gap skip;
  - a hold of the same tick that replaces the priority 1 row's room line holds the review seats again (`spl_spawn_place_p1_pass_line`);
  - the claim (`spl_spawn_claim_p1`: a hand placement, a far box's serve) reads the load pick live, for at most 20 s; room, a window ceiling, a cordon or no answer: refused as before.
- **The barrier** (section 4.5) does not hold a passing seat (its row mark `_pp`).
- **Log**: `INFO review seat past the ... hold: ask <id8> ...; it passes priority-1 row(s) <id8> (<placement>), no box has room for them (SPL-9429)`; the claim's line starts `INFO PRIO-01 first (SPL-9429): review row`.
- **Test**: `csi-spl-orc/src/bash/tests/spl-spawn-place-p1-no-room.tst.sh` (red on origin/master `97b587d0f`: 10 FAIL; section 7 red on the round 1 head `6f6add8371`: 12 FAIL; green on the lane's tree).

### 4.7 Free CPU decides, not the load average; the idle filler reads fields (SPL-9353)

Owner HUM-10, 2026-12-18: "each box should be to the max". The load average counts waiting tasks, not processor time (spec 206 section 2.5.1), yet two steps still judged by it.

- **The box pick** (`room_mark`, `csi-spl-orc/lib/bash/funcs/spl-box-room.func.sh`): with `env.box.pick.room.enabled`, a box whose CPU idle is at or over its `min_idle_pct` is not skipped for its load overflow mark (`BOX_PICK_OVERFLOW`). Its line then says `LOAD NOT JUDGED`, and the placer's pinned-row check (`spl_spawn_place_pin_full`) reads that field.
- **The load is the fallback**: it decides when the sample has no `cpu_pct`, or is older than 900 s (`SPL_ROOM_CPU_MAX_S`, three sample ticks) or its time does not read; such a figure counts as none, so the old lane caps apply too. It also still decides for a review seat on a box under its idle floor, and on a box with its own `review_seat_overflow_pct`.
- **HW THROTTLE holds every kind of row, pinned or not** (SPL-9529; HUM-10, t1 db3b180a msg `8ce31e20` rule 3: "Above: start nothing new"). `spl_spawn_place_pin_full` did not read that mark, so on 2026-12-25 a home placer, which judges each of its rows as pinned to its own box, started review seats a-079 and a-081 on a box over its cpu pressure mark. It now holds a review seat, a lane and a ci row on it, and a seat does not fall over from it. `env.box.fleet_load.review_seat_overflow_pct` (300) left the cnf: unset, a review seat holds at the overflow mark of every other row and keeps its pass of the lane-cap and free-capacity holds. The governor's hold ends after two good readings 60 s apart ([spec 122](../122-capacity-scale-out/spec.md) section 15.6). **The last look** (`spl_spawn_place_last_look`): a tick reads its boxes once and may launch 2 min later, so a launch that names its box (a pin, a home placer's row) reads that box again right before the start and goes back in line on any of these holds; on 2026-12-25 c-111 started on a box cordoned in between. An agent's or a person's own `SPAWN_BOX` launch is not judged. Each start logs the time and the load it went on: `INFO ask <id8> started as <agent> on this load: ...`. Tests: `spl-box-pick-hwload.tst.sh` cases 17 to 20 (red on origin/master `d93c3232c7`).
- **Every other hold stays**: HW THROTTLE and HOLD, cordon, disk, memory floor, lane caps, CI-busy cap, weekly marks. No band value changed.
- **The idle filler** (`spl_spawn_fill_pick`, `spl-spawn-fill.func.sh`) looked for the words "below its low mark" in the pick's reason. The free-capacity pick has another reason, so the filler queued nothing (119 such lines in one box's filler log on 2026-12-25). It now takes the box named by `pick=` and reads its `BOX` line: CPU busy (100 - idle), or the load% with no idle, below the band's low mark. The lanes per tick are counted from the same figure. `pick=hold` fills nothing.
- **Tests**: `spl-box-pick-room.tst.sh` cases 15 and 21, `spl-spawn-fill.tst.sh` case 15 (two live ticks on a stub hub: an idle box gets one row, a full one none).

### 4.8 An ordinary row skips the launch gap on a box measured idle (SPL-9352, part 1)

Owner HUM-10, 2026-12-18 (roles spec section 1.5): "each box should be to the max". Before, a row of priority 2 to 5 waited the 3 to 10 min launch gap (`spl_spawn_place_gap_hold`) also on an idle box: the gap skip (spec 206 section 4h, SPL-9093) took only priority 1, review, land and takeover rows.

- **The rule** (`spl_spawn_place_gap_skip`, `csi-spl-orc/src/bash/run/spl-spawn-place-gap-skip.func.sh`): every row may skip the gap on the idle mark of SPL-9093 (`env.box.fleet_load.gap_skip_idle_pct`, 50), an ordinary row only on a reading that reaches `SPAWN_PLACE_GAP_OPEN_S` (90 s) past the end of the last launch (`spl_spawn_place_gap_open_s`), so the start-up load of the lane just placed is in the number. A priority 1, review, land or takeover row keeps its shorter reading.
- **The measure** is the box's CPU busy share (`cpu_pct`; idle = 100 - it). The placing box: the collector's read since the last launch or the placer's last read, at least 90 s long. A far box: its latest hub `box_stats` sample, taken at least 90 s after the launch. That sample comes once per 5 min and covers the time since the one before it, so it can also hold time from before the launch; an ordinary row starts there at the first sample past the 90 s, else the gap holds as before.
- **No reading, the gap holds**: a sample that is missing, from before the launch, dated 0 or in the future, or with a busy share of 0. The last two are new for priority 1, review, land and takeover rows too.
- **Not covered**: a far box's sample carries no mark that its collector had just restarted (it then measured 250 ms), as before (SPL-9093).
- **Unchanged**: one placement per tick, one start per reading, the window ceiling, the load pick and its cordons, the pins, the pick order, and a failed last launch is never skipped.
- **Test**: `csi-spl-orc/src/bash/tests/spl-spawn-place-gap-skip.tst.sh` section 7.

### 4.9 A row whose lane already runs never holds the spawn queue (SPL-9543)

Owner HUM-10, t1 159bec58, 2026-12-25: "And why the fucking jobs are waiting?" "They should be fucking starting." "What are they waiting for?" (msgs `b093c9ec`, `6541f659`, `a6ad30d5`). From about 08:22Z to 08:29Z one box's placer logged `placing 20566a29 3d71b9eb: one at a time, 143 queued` and started nothing, while two boxes read 29 % and 53 % of their CPUs. Both rows had been claimed by hand on that box (`spawn-window.sh`: the claim, the hub's ack, then the start on that box) and their lanes a-029 and a-024 ran, but nobody had closed them `placed:`, so they stayed acked and 30 priority-1 rows stood behind them until a person closed the two (c-001 there, msgs `b98e57d4`, `47306a6d`; that box's placer `cron.out` about lines 235651-235700, n=2).

Why the existing steps did not free them: the spawn-reply close (section 4.3, `spl_spawn_place_replied_close`) reads only a spawn-request and its reply, which a start on the claiming box never writes; the stalled step (`spl_spawn_place_stalled`) puts a row back only after `SPAWN_PLACE_LOCK_MIN` (30) quiet, and runs in the holder's tick only, never in a home placer's.

- **The start closes its own row** (`sw_ask_close`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh`): an ask this run claimed out of the queue is closed `placed: <ID>@<box>` (`do_spl_spawn_placed`) once its seat started (exit 0 and its `<ID> <PANE>` line, a far box's `<ID>@<box>`, a late reply or a lane found live). An ask a placer acked before the spawn is that placer's to close. A close the hub does not take is one `WARN ask <id8> was not closed placed:` line; the seat stays started.
- **The placer frees the line** (`spl_spawn_place_acked_free`, `csi-spl-orc/src/bash/run/spl-spawn-place-acked.func.sh`, each tick, holder and home placer alike, right after the spawn-reply close and before the stalled step): for every acked row with a placement it reads the fleet lane map (`lane-map.sh --json`) once.
  - A live lane whose branch is `<ID>-<slug>` or `<ID>-<slug>-<n>` (spawn-core's name; a `hand-<box>-` pin is matched by its bare slug too) runs it: closed `placed: <ID>@<box>`, one line `INFO ask <id8> (acked by <ID>@<box> <n> min ago): its lane <ID>@<box> runs: closed as placed`.
  - No such lane, the map read with the hub's answer (`"hub": "ok"`), and the row quiet `SPAWN_PLACE_CLAIM_MIN` (10) or more: back in line at its place, one line `INFO ask <id8> (<slug>) was acked by <ID>@<box> <n> min ago and no lane runs it: back in line ...`. Not a row whose launch exited 0 with no id read (`.place.unread`), as in the stalled step.
  - The map not read, or read without the hub's answer: unknown, the row stays acked; `SPAWN_PLACE_LOCK_MIN` still puts it back, as before. So a lane that may run is never started a second time (SPL-7908, SPL-8624).
- **Why 10 min and not the 30 min lock**: the claim limit has to outlast a start in progress. The placer's own launch runs inside its tick, under its lock; a hand start is the claim, then the window and the start check (`SPAWN_START_CHECK_WAIT`, 45 s), or a far box's start, which spawn-remote waits for up to `SPAWN_REMOTE_WAIT` (300 s). The 30 min lock is far longer than "a few minutes", so it does not fit this case, and the new setting has its own name.
- **An acked row holds only itself** (SPL-9542, replaces the `one at a time` hold of the line; section 4.11): the log line names each acked row with who acked it and how long ago: `INFO placing <id8> (acked by <ID>@<box> <n> min ago), ...: each holds only itself, <n> queued`.
- **Unchanged**: the gap, the load bands and the room rules.
- **Not covered**: a lane whose branch does not carry the row's slug (a lane started under another slug for the same ask) is not found by the map; that row goes back in line after the claim limit, and the claim's slug check (SPL-7233) still refuses a second seat only while its ask is acked or placed within `SPAWN_CLAIM_RECENT_MIN`.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-acked-row.tst.sh` (red on origin/master `13acbb8d3b`: 4 FAIL, 3 PASS, the controls; green on the lane's tree: 7 PASS) and `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-ask-claim.sh` cases 4 and 13 (red on `13acbb8d3b`: 5 FAIL, 75 passed; green: 80 passed).

### 4.10 A box at its window ceiling stops only its own rows, and no box gets a 41st window (SPL-9352, part 2)

Owner HUM-10, 2026-12-18: "each box should be to the max". Before, `spl_spawn_place_no_room` counted this box's tmux agent windows against `SPOOL_AGENT_CEILING` (40) before any pick, so a full placing box held the whole queue while other boxes had room; and nothing held a far box at 40.

- **The tick knows the full box first** (`spl_spawn_place_full_here`, `SPAWN_PLACE_FULL_HERE`): read once, before every hold that asks the load pick (the review vendor swap, the pin hold, the agy box hold), so each pick of the tick leaves this box out (`BOX_PICK_FULL`). A home placer (SPL-8809) does not set it: it places only on its own box and holds at the ceiling as before.
- **Room**: at the ceiling, `spl_spawn_place_no_room` asks the pick with this box left out; another box it names is room. None (hold, nokind, this box, nothing): the hold `agent windows N >= the ceiling 40` as before, so the priority 1 preemption reads the same hold.
- **Rows that can start only here leave the line first** (`spl_spawn_place_full_hold`, after the agy box hold, before the dark hold, the band, the gap skip and the take): pinned or held (`_b`) to this box, or a vendor the pick without this box gives no box (agy and mistral asked with no vendor). Each gets its `.place.wait` line (`this box is full: ...`), stays queued, unacked, and uses none of `SPAWN_PLACE_HOLD_TRIES`. Every other unpinned row carries the pick's box as `_b`, the launch's `SPAWN_BOX`. When the pick with no vendor names no other box this step does nothing: the window hold above holds the line.
- **The box pick on every box** (`spl_box_pick_full`, `csi-spl-orc/src/bash/run/spl-box-pick.func.sh`): a box `BOX_PICK_FULL` names is `WINDOWS at the ceiling 40 on this box: not picked`; any other box whose latest sample's `agents_live` is at the ceiling is `AGENTS N >= the ceiling 40: not picked`, review seats and the degraded fallback included. This box's own `agents_live` is not judged: its live window count is. A far box whose sample has no `agents_live` is not proven full: it stays pickable and its BOX line says `AGENTS unknown (no agents_live in its sample): the window ceiling is not judged` (`spl_box_pick_agents_unk`).
- **Pinned rows, review seats and agy**: `spl_spawn_place_pin_full` reads both marks, so a row or review seat pinned to a box at its ceiling holds and never falls over to it, and `spl_spawn_place_agy_target` never names it; its alternative box (`spl_spawn_place_agy_alt`) is never the full one.
- **The launch never falls back to the full box**: `spl_spawn_place_take` launches on the box `spl_spawn_place_full_box` names, else waits (rc 10). A review seat retried as the next vendor after exit 10 (weekly hold) or 13 (no CLI) gets the pick for that vendor with this box left out, else is held (`spl_spawn_place_review_next`). Last guard: a launch with no box, `local` or this box while it is full goes back in line, held (`spl_spawn_place_full_launch_hold`), since spawn-window's own pick does not leave this box out.
- **Unchanged**: the load band and THROTTLE, the disk hold, the cordons, prio-01 first and the barrier, the pick order, one placement per tick, the gap and its skip (section 4.8).
- **Where the windows are counted** (SPL-9983): on the box's one tmux server, `SPOOL_TMUX_SOCKET` (else the box user's default socket), asked as the box user (`spool_tmux_argv`, `sudo -n` when the placer runs as another user), never on the placer's own user's server. A server that does not answer is a hold, never 0 windows; the line names the socket, its user and the asking user. Test: `csi-spl-orc/src/bash/tests/spl-spawn-place-window-count.tst.sh`.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-remote-ceiling.tst.sh` (47 PASS on the lane's tree; red: 33 FAIL on origin/master `1e8031883d`, 16 FAIL on the round 1 head `8a21b66360`); `spl-spawn-place-gap-skip.tst.sh` case 3 (the pick stub answers `BOX_PICK_FULL`); `spl-box-pick.tst.sh` (its samples carry `agents_live`, as the collector sends it).

### 4.11 A box under its load band is filled: several starts a run, no gap (SPL-9542)

Owner HUM-10, t1 159bec58, 2026-12-25: "Put more load on [two boxes]. It should be obvious." (`884df990`), "They should be fucking starting." (`6541f659`), "Why does he start with a 2-minute pause? Who has ordered this pause?" (`d9ef9c6b`). At 08:33Z two boxes read 39 % and 57 % of their cores under bands that start at 70 %, and the placer started one lane a tick with 3 to 10 min between two. His earlier answer "keep one launch at a time" (poll c8026d95, 2026-12-19) is replaced while a box is under its number (the holder's post 902db07b); in its band nothing changed.

- **The rule** (`csi-spl-orc/src/bash/run/spl-spawn-place-fill.func.sh`): while `do_spl_box_pick` reads a box under the low mark of its band, one run of the placer starts up to `starts_per_tick` (3) lanes, with no launch gap (`spl_spawn_place_fill_ticks`). The starts go side by side, on this box and on another one (4.13).
- **One read, several starts** (v0.20): before, the whole tick ran again after each start. Now the run's first tick makes the slow reads (work groups, briefs, the lane map, the `After:` lines and alarms, the pins, the vendor, agy and pause holds) and keeps the rows no such hold keeps out (`spl_spawn_place_fill_keep`). Each later start (`spl_spawn_place_fill_next`) reads again only what a start or the time since can have changed:
  - the queue: a kept row goes on with its fresh state, priority and place; one that left the queue or got another placement drops out. A row that came since waits for the next run, but as a priority 1 row it holds the lower ones at once;
  - PRIO-01 with its `After:` exemption, the priority barrier, the work window, the silent boxes, the agent windows and the load that is coming. When the last priority 1 row went, the rows it held were never judged: that start is a whole tick;
  - at the launch, as before: the archive and pause state of the row's discussion, the row's state at the hub, the claim, and the box itself (`spl_spawn_place_last_look`). A start by the fill now also holds there when the box is no longer under its band with the coming starts.
  - The box pick is asked once a run per vendor, seat and mark, and renewed by each last look (its hub reads are shared by all of them since 4.15); the live share once per start (`<asks dir>/.place.run`, emptied at each run's start).
- **An acked row holds only itself** (v0.20): before, a tick ended while any launchable row was acked, by whomever (the rule of the first placer, `a6f7e0c4d`, 2026-10-12, older than the claim of SPL-7233). What stops a double start now: only `queued` rows are taken; the row is read again right before the ack (SPL-7908); the hub refuses an ack of a row another placer holds (that placer then takes the next row in the same round, SPL-9867, spec 150 section 3.4.1); it is read once more after the ack (SPL-8624); and one placer runs per box (its lock). The old rule also kept starts from piling up on a box, so an acked row written in the last `coming_min` minutes counts as one coming start on its box: its pin, else the box that acked it (`spl_spawn_place_fill_acked`). A row handed to the holder still holds the other rows that need the holder (SPL-2042), and an acked priority 1 row still holds the lower rows (PRIO-01, SPL-8310).
- **Measured** 2026-12-26 on one box, 116 rows queued, tree `15ae2d150`, a trace on the live queue with every write refused and pretend launches: one whole tick takes 98 to 132 s (n=3), most of it the box pick (about 12 s each, 3 or more a tick), the `After:` rows (about 20 s), their alarm (17 s, 49 s when its hub check is due), the live share when due (14 to 18 s) and the agy state. From one start to the next, without the launch itself: 81 to 99 s before (n=4), 2 to 19 s now (n=4). A run of three starts: 268 and 316 s before, 119 and 158 s now (n=2 each); the first start still waits for the whole tick.
- **The box**: the row is the band's own pick, the order does not change. It goes to its pin or hold box when it has one, else to the load pick's box, else to the next box that passes; the launch names that box.
- **The load that is coming**: a start shows in load5 only after minutes, so each start of the last `coming_min` (10) minutes counts `load_per_start` (2) of load5 on its box: the placer's own starts and every ask of this box's journal closed `placed: <ID>@<box>` (hand starts, other placers). A box takes a start only while load5 plus the coming load is under its low mark and one more start stays at or under its high mark. On 25 cores one start counts 8 %, so a band from 70 % is never filled past 78 %.
- **The figure 2, measured** 2026-12-24 to 25 (24 h, `box_stats` every 5 min against the asks closed `placed:`, the change of load5 over 10 min per start in it, least squares): 1.10 ± 0.19 on the 25 core box (216 starts), 0.76 ± 0.24 and 2.21 ± 0.56 on two boxes of 16 cores (154 and 46 starts). 2 is near the highest of the three, so a fill ends rather low in the band than over it.
- **After a fill** the normal single start and the gap skip (4.8) wait too while one more start would put that box over its high mark (`spl_spawn_place_fill_over`): its load does not show the new lanes yet.
- **What still holds a box**: every "not picked" mark of its `BOX` line (HW THROTTLE and HOLD, disk, memory, lane caps, weekly quota), DEGRADED, RECOVERING, the window ceiling 40 (a far box: its sample's `agents_live` plus the coming starts; no figure, no fill), and a box that has not answered since a start there whose result is not known (4.15).
- **The cordon**: the marker had no reason field. `CORDON_REASON=<slug>` of `do_spl_box_cordon` now writes `reason=<slug>` as its last field. Only `reason=spawn-wait`, the wait between two spawns, is lifted, and only on a box the fill is about to start on. Any other reason, no reason, or a cordon known only from another box's row is obeyed. A spawn-wait never replaces a live cordon of another reason, and the CPU guard's cordon replaces a spawn-wait. **A cordon without a reason holds its box as before**: no lane is placed there until it expires or is lifted by hand, also when the box is under its band. So the seat that writes the wait between two spawns must pass `CORDON_REASON=spawn-wait`, or that wait still holds the box. **A cordoned box that sends no load sample** has no `BOX` line, and it holds the rows pinned to it all the same, also at the last look (`spl_spawn_place_pin_dark_cordon`, SPL-10063): this box's markers and the cordons in the hub rows the run already read.
- **The 10 min line** (`spl_spawn_place_fill_alarm`, the orch holder's run only): a box under its band for `alarm_min` (10) while a startable row waits gives one line naming the rule that held it, in the log (`WARN box <box> is under its load band for <n> min ...`) and as a note to the dispatch holder, once per `alarm_gap_min` (60) and box.
- **Settings**: cnf `env.box.fleet_load.fill`; `SPAWN_PLACE_FILL_<KEY>` overrides one; `starts_per_tick: 0` is the undo; `in_flight_per_box` is in 4.13.
- **Not covered**: a lane started by hand with no ask counts only once it shows in load5. No band value changed.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-fill.tst.sh` (sections 9 and 10: the slow reads are counted, the acked row); two placers at once in `spl-spawn-place-cross-box.tst.sh` section 16; the guard's cordon in `cpu-guard.tst.sh` case 6.

### 4.12 A discussion past 9 messages of its requester has an agreed goal (SPL-9594)

Owner HUM-10, t1 d51bae23, 2026-12-26: "during the first 9 msgs of the reguestor person or agent in a discussion a goal definition must be set for each discussion" (`cdb83049`); "If a goal with proper scope is not reached , the discussion must be closed" (`86063504`); the why: "keep the focus tight and the goals clear and the overbloat away" (`70ce5c48`).

- **The rule**: the agent of a discussion proposes a goal, a line that starts with `Goal:`, before the requester's 9th message. No agreed goal with a clear scope after that message: the agent says what was missing and closes the discussion, but only after it has proposed one. An agreed goal whose work still runs stays open. A discussion older than the rule (first message before 2026-12-26T05:13:29Z) gets a proposed goal first and is closed when the requester has not said yes 3 days later; one a timer runs stays open (`cf425760`).
- **The check** (`22668bf4`): `cd csi-spl-orc && ENV=<env> ./run -a do_spl_discussion_goal_check` lists each discussion with more than 9 messages of its requester as `no goal`, `proposed` or `agreed`, then the counts for the hourly post, new and older apart. `DRY_RUN=0` reminds once per discussion and UTC day, oldest first: the last agent there while its lane is live on that discussion (a role seat: on any), at most `GOAL_REMIND_MAX` (5) notes per run, and the output says how many are left; all others go to the lease holder as one list. Only the machine with a fresh lease sends. It posts in no discussion and closes none.
- **How it reads**: the requester is the author of the first message; in a re-incarnated discussion, who picked the action (spec 034), found by the old discussion's link and the new title. `agreed` is any message of the requester, a form answer included, after the first `Goal:` line.
- **Left out**: archived or closed, a loop or `#scheduled-runs`, test workspaces, direct messages, `#issues`, `#tasks`, `#probe`; also private discussions and `spool_enc` workspaces, whose text the check does not read.
- **Tests**: `csi-spl-orc/src/bash/tests/discussion-goal-check.tst.sh`.

### 4.13 Starts go side by side, on another box and on the placer's own (SPL-9542, SPL-9730)

- **Why**: the placer waited for the other box's answer before its next start. On 2026-12-26 one round had one start done after 4 min 45 s while four priority 1 rows waited for a box at load5 1.8 of 25 cores.
- **Measured** on that box, 2026-12-26 15:31Z to 18:45Z, from the request files, the briefs' birth times, `serve.log` and the closed asks:

  | step | n | least | median | most |
  |---|---|---|---|---|
  | the request reaches the box | 30 | 0 s | 1 s | 3 s |
  | it waits for the box's cron minute | 30 | 9 s | 44 s | 60 s |
  | the box launches the lane | 30 | 35 s | 42 s | 68 s |
  | the answer comes back and the row is closed | 29 | 2 s | 4 s | 7 s |

- **The rule** (`csi-spl-orc/src/bash/run/spl-spawn-place-flight.func.sh`): the launcher runs in a process of its own. Once it says it places the row on another box, the start is in flight and the placer takes the next row. The answer is landed before the next start, at the run's end or by a later run (`spl_spawn_place_landed`, the code that always followed a launch). A hold or refusal before the request is waited for as before. A run ends with its starts in flight: it never waits for a silent box.
- **A start on this box** (SPL-9730) is in flight from its first moment, when the launch names this box or the launcher's own pick says the lane stays here; a hold or a refusal is landed like any other answer. A launch made outside a run of the placer is waited for. Before, it was waited for, a median of 60 s each (n=278, 2027-01-01T16:00Z to 01-02T16:00Z), so 227 of 274 rounds with a start made only one (4.15).
  - *One id each*: `next-agent-id.sh` picks and claims the id under one lock (`agent-id.cursor`, then `agent-id.claim.lock`), and the worktree, the branch and the window carry that id.
  - *The 40 windows* count each start in flight here (`spl_spawn_place_windows`). From the moment its window is open until its launcher ends, a lane counts twice: near the ceiling a start may wait a minute longer, none goes over it.
  - *Between two starts* the drain mark, the cordon (the load guard's too), the hardware throttle and the band are read again, as before.
  - *A launcher that hangs* keeps its row's claim on this box's placer while it runs, past `SPAWN_PLACE_CLAIM_MIN` too, until `SPAWN_PLACE_LOCK_MIN` (30): the row never gets a second lane meanwhile. It takes one of the three places.
- **The limit**: `in_flight_per_box` (3) in cnf `env.box.fleet_load.fill`, for each box, this one included; 0 = the placer waits for each answer, as before. Another box handles its requests one after another (`serve` and `handle` in `spawn-remote.sh`, under `serve.lock`), so the third starts at most 60 + 2 x 68 = 196 s after it was sent, inside the 240 s a request is valid. The receiver is not changed: 42 s a start is not slower than the placer's own work per start.
- **Every guard stays**: the claim at the hub before the request, `expires`, the late reply, the vendor fall-over, the claim kept after a launch whose result is not known (4.15). A start in flight counts as a coming start on its box. A row stays acked while its start is in flight, so it is not picked again, and **a sent request is not a started lane**: with the last priority 1 row in flight, a priority 2 to 5 row waits for its answer (SPL-8310).
- **A run or a launcher that was killed**: nothing is started again from the flight. The row is closed by its reply (SPL-8624) or goes back in line after `SPAWN_PLACE_CLAIM_MIN` (SPL-9543).
- **The log**: `ask <id> is in flight to <box> since <time>, <n> there now` and `ask <id>: its start in flight to <box> ended at <time>, exit <rc>`.
- **No reply, no gap** (`spl_spawn_place_flight_undo`, SPL-10063): a start in flight that started nothing gives back the time and the lane of the start before it, so the next row goes at the next tick; while it waits for its answer the gap holds.
- **Not covered**: a review seat that passes a room hold, and the priority 1 pre-emption, can put one start over the limit.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-fill.tst.sh` section 12, and 14 for this box.

### 4.14 A start that failed does not hold the queue (SPL-9542)

- **Why**: on 2026-12-26 at 21:15Z (one case) the launch of ask `e9994180` failed with exit 8. The placer put the row back in line and held every row for 10 min, with the line "its lane has no heartbeat", though there was no lane. 7 priority 1 rows waited while another box had room (load 10 of 25 cores). The hold is from the first placer: a failed launch was not told apart from a lane that starts slowly.
- **The rule** (`csi-spl-orc/src/bash/run/spl-spawn-place-failed.func.sh`): the launcher's exit code says which of two it was.

  | the exit | what it says | what the placer does |
  |---|---|---|
  | 2, 3, 7, 9, 12, 13, 15, 18 | refused before any window | no gap; this row stays off that box |
  | 5, 6, 14 (no tmux session, draining, no DNS) | refused, the fault is the box's | no gap; every row stays off that box |
  | 8, the far box refused | the exit its own launcher names decides, by the two lines above; refused before its launcher ran = nothing started. "Only the orch lease holder", "expired" and "no workdir" are the box's fault | as above |
  | 8, the request did not leave | the send was refused = nothing started; a send that broke off (rc 1 or 11) may have reached the hub = not known | as above, or as the next line |
  | 1, 4, 11, 17, 19, a signal, a timeout, any other | a window may have opened, or nobody knows | it holds its own row and its box only (4.15) |

  Exit 8 with no reply from the box (`spawn-remote exit 5`), 10 (HOLD), 16 and 20 have their own rules, unchanged.
- **The placer's own box is closed to new jobs** (SPL-10341, `spl_spawn_place_closed_hold`). On a draining box (`do_spl_box_leave`) the launcher refuses every start, also one for another box. On 2027-01-01 the orch holder's box began to drain in the middle of a run, and its placer still sent a review seat; a second try would have blamed the healthy box it named and kept every row off it for 10 min. Now the placer reads its box's own drain mark before it claims a row and both marks (drain, and the cordon when the launch names this box) right before the launch. They are local files, so a silent hub changes nothing. The row stays queued, its claim given back, with the wait line `no room: <box> is draining ...`; another box's placer starts it. A launch that names no box on a cordoned one is judged by the launcher's own pick, as before.
- **Nothing was started**: the launch burns no gap, as a HOLD (SPL-4265). The row stays off that box for `SPAWN_PLACE_FAIL_RETRY_MIN` (10). It goes to another box with room first, in the same run or the next. The load pick is asked with those boxes left out, and the launch names the box. When the launcher itself picked the box, its box is read from its own line.
- **No other box has room, or the row is pinned to that box**: the row leaves the line with a wait line, "its start failed on <box> (exit <n>) ...", and the next row goes, on that same box too when the fault was the row's. A priority 1 row in that state holds no lower row (class `failed start` beside the silent box and the cordon, SPL-8402).
- **The result is not known**: section 4.15 (SPL-9730). Until v0.24 no row started anywhere for `SPAWN_PLACE_GAP_MIN` (10).
- **A fault of the whole fleet**: when `SPAWN_PLACE_HOLD_TRIES` (5) starts failed in 10 min and none worked since, the gap holds. So it costs 5 tries and 5 messages to the holder, not one per row.
- **The log**: `ask <id>: the launch of <vendor>:<slug> failed (exit <n>): back in line; on <box> (exit <n>, there exit <m>): nothing was started; ...`, and when the gap holds after five failures its line names the last one: `the last placement started under 10 min ago and its launch failed: ask <id> on <box> (exit <n>)`.
- **The ledger**: `<asks dir>/.place.failed`, one line per failed row and box, kept 60 min. A start that worked takes away its row's lines and those that kept every row off its box.
- **Unchanged**: the reads of the row at the hub before and after the claim (SPL-7908, SPL-8624). A row whose claim is still held is not started again; it holds only itself.
- **Not covered**: an `agy` row whose box was chosen by its login's quota waits for that box, it does not try another. After no reply (`spawn-remote exit 5`) no row goes to that box until it answers (4.15).
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-failed.tst.sh`.

### 4.15 No box stays under its band while a row can start (SPL-9730)

- **Requirement R-4.15**: while a startable row waits and no hardware hold stands on it, a box is under the low mark of its band for no more than **5 minutes at a time**. Accepted by measurement: the table below, made again from 24 h of the holders' placer logs and `box_stats` after this is live, shows no such spell over 5 min. It is **not yet met**: before this change it had 41 of them.
- **Measured before** (2026-12-26T12:16Z to 12-27T11:28Z, 1356 min of the holders' placer logs, `box_stats` every 5 min; box A 25 cores, box B and C 16 cores). Minutes a box was under 70 % of its cores while a startable row waited. Startable = an ask with no pin that was placed later and that no `After:` line held. The times of log lines without one are interpolated, and the cause of a minute is read from the lines around it.

  | what held it | A | B | C | sum |
  |---|---|---|---|---|
  | the placer's own round: no start was decided in that minute | 770 | 83 | 310 | 1163 |
  | the load counted for starts that were coming | 341 | 97 | 400 | 838 |
  | hardware throttle | 12 | 43 | 64 | 119 |
  | cordon | 34 | 10 | 49 | 93 |
  | RECOVERING | 32 | 14 | 26 | 72 |
  | the gap after the last start | 39 | 2 | 9 | 50 |
  | the gap after a start that failed or whose result is not known | 25 | 4 | 4 | 33 |
  | disk | 19 | 0 | 0 | 19 |
  | DEGRADED | 0 | 0 | 9 | 9 |
  | all | 1272 | 253 | 871 | 2396 |

  Longest spell 508, 40 and 86 min; spells over 5 min: 11, 13 and 17. A whole round took 3.0 to 4.2 min on average and started about one lane.
- **The round** (`spl-spawn-place-round.func.sh`). Measured on 2026-12-27 with a trace of the holds of one whole tick on the live queue (94 rows, 13 `After:` prerequisites, every write refused, the hub part of the `After:` alarm and the 24 h sample not due): 81.8 s before, 32.5 s after (n=1 each, one after the other, the box at load 15 to 19). The same nine rows were held by an `After:` line in both. What changed, no check left out:
  - each `After:` prerequisite is judged once a run, on the trunk fetched just before the first (PRIO-01, the supply check, the alarm and the hold asked the same rows again); the keys the trunk closes come from one read of its history, kept under its commit in `<asks dir>/.place.closes`;
  - the box picks of a run share their four hub reads, taken side by side, and this box's weekly quota figures (`BOX_PICK_READS_DIR`); the last look before a launch reads the hub again;
  - the agy state is read once a run;
  - the 24 h share sample, which no start waits for, is taken by a process of its own, one at a time.
- **A slow round says so**: a run over `SPAWN_PLACE_SLOW_S` (60) seconds gives one line: `WARN slow round: this run of the placer took <n> s, over 60 s, with <n> start(s); slowest step: <step> <n> s; then ...`.
- **The coming load**: every start of the last `coming_min` minutes still counts. What one counts for is measured per box every 6 h from the last 24 h (the method of 4.11): the slope plus two standard errors, at least 1 core, from 50 starts or more, and **never more than** `load_per_start` (2). This window: 1.05 ± 0.21 on box A (234 starts, so 1.47), 0.84 ± 0.27 on C (133, 1.38), 2.36 ± 0.57 on B (62, stays 2). In `<asks dir>/.place.per-start`; a figure older than a day is not used; `SPAWN_PLACE_LEARN_MIN=0` is off.
- **A start whose result is not known** (4.14's last line, and an exit 0 that names no lane) holds its own row and its box, nothing else:
  - the row keeps its claim at the hub, so its ask never gets a second lane. A lane or a reply that names it closes it; with neither, and the hub's lane map read, it goes back in line after `SPAWN_PLACE_CLAIM_MIN` (10) quiet minutes (4.9). A claimed priority 1 row holds the lower rows as before (SPL-8310);
  - it counts as one coming start on the box it was sent to, and that box counts as filled: no start there that would pass its high mark;
  - no row goes to that box until it answers: a beat at the hub, or a start that worked, after the failure. The box the placer runs on always answers. After `spawn-remote exit 5` (no reply) the same, but for `SPAWN_PLACE_DARK_RETRY_MIN` (30) at most: then one row tries the box again, as before (SPL-5143). The wait line: `it goes to <box>, which has not answered since a start there whose result is not known`;
  - five failures of any kind in 10 min with no start that worked still hold the gap: a fault of the whole fleet.
- **A fall-back keeps the high mark**: on 2026-12-27 a lane that another box had refused started on the holder's box at 227 % of its cores. Now the launcher reads the pick again before it starts such a lane here, and holds it (exit 10) when this box is at or over its high mark or a "not picked" rule keeps it out; the placer's own second try leaves a box over its high mark out too. With no reading of the box it starts here with a WARN, as before.
- **No author lane on a box at or over its high mark** (SPL-10222; HUM-10: "Above: start nothing new"). A plain author row with no pin starts on no box at or over the high mark of its band, whatever the other boxes read. Until then it waited only while another box was under its **low** mark, so with every box busy it started on one at 89 % (band 70..85, 2026-12-30), while review seats pinned there were held.
  - *Every way a row starts*: a home placer's tick and an own run hold it at the pin hold; the orch holder's tick asks the pick for a box under its high mark (`BOX_PICK_HIGH=1`), as the launcher's own pick then does; a launch on a named box reads that box once more. With such a box the row starts there; with none it waits, out of the line, so the rows behind it go.
  - *The wait line*: `no room: box <a> is at <n>% of its cores, over its high mark <h>%`, or on the holder `no room: box <a> at <n>% is at or over its high mark (<h>%), and no box that takes the row is under its own`.
  - *Judged by load5*, also where free CPU lifts the overflow mark (`LOAD NOT JUDGED`). A box with no load line is not judged by this.
  - *Priority 1 too*: it waits, and the holder's tick asks for the pause a row pinned to that full box asks for (SPL-9736), but not while a box whose own run is on may take it. Meanwhile it holds the lower rows (PRIO-01), but for the review seats of SPL-9429.
  - *As before*: ci, land, review seat and takeover rows, and hand-pinned rows.
- **The box under its band goes first** (SPL-9730): on 2026-12-27 a home placer started one on its own box at 130 % of its cores (band 70..80, 22 % idle), because free CPU is asked before the band (4.7). Now, while a box that can take the lane is under its low mark, the box pick leaves the boxes at or over their high mark out, and a home placer, which starts lanes only on its own box (SPL-8809), keeps an author row with no pin in line for the orch holder. The wait line: `box <a> is at <n>% of its cores, over its high mark <h>%, while <b> is under its band ...: the orch holder starts it there`. With no other box under its band free CPU decides among the boxes the high mark leaves (SPL-10222). On a home placer only plain author rows are judged by this: ci rows, land rows, review seats and takeover rows start there as before, unless a hard limit (cordon, hardware throttle, a cap, the overflow mark) holds them. A row hand-pinned to the box that is no review seat waits at the box's high mark on every placer (SPL-9736, [spec 150](../150-topic-list-priority/spec.md) section 3.4.1).
- **The same on the orch holder's box** (SPL-10080). The holder's pick leaves a box whose own run is on out (`any_row`, 4.19.10 J2), so that box's load counted for nothing: on 2026-12-30 the pick named the holder's box at 86 % and 115 % of its cores (band 70..80) while such a box was at about 60 %, and two author lanes started there. Now the holder keeps a plain author row with no pin in line when its pick is its own box at or over the high mark and a box whose own run is on, and that can take the row, is under its low mark. **That box's own run starts the row, never the holder.** The wait line: `own run: box <a> is at <n>% of its cores, over its high mark <h>%, while <b> is under its band (<m>% < <l>%): its own run starts it there`.
  - *Can take it*: its line in the pick has no other "not picked" mark, cordon, DEGRADED or RECOVERING ("OWN RUN" is now put last, so it hides none of them); for an agy row its agy is in; the brief's `Box: <box> ONLY` line names no other box; its `never_workspaces` does not list the row's workspace.
  - *Never held by both*: the holder cannot see a start that failed there or a brief that did not come, so after `SPAWN_PLACE_OWN_RUN_MIN` (30) minutes in a row any box under its high mark may start it, the holder's only once it is under its own (SPL-10222). 0 = off.
  - *As before*: ci, land, takeover and review rows, a pinned row, and every row when no such box is under its band: then the high mark alone holds an author row (above).
- **RECOVERING ends by good readings** (HUM-10: "Never close a box by the clock"): for the box pick, `good_beats` (30, cnf `env.box.health`) beats after the last bad moment, at no less than half the normal pace, end the hold; before, it was always 30 min. On the replay of the degraded night of 2026-10-11 the box is picked in none of its 22 degraded readings and is back 30 min sooner. The fleet lease keeps the 30 min: a role that moves costs more than a lane. `good_beats: 0` is the undo.
- **Unchanged**: the value of the high mark, the hardware throttle, the 40 windows, PRIO-01 and the priority barrier.
- **Not covered**: the cordon and the gap after a start on a box in its band (causes 4 and 6 of the table); a priority 4 or 5 row at the head reads the live share before each start (about 30 s); the first pick of a run still measures this box's quota (7 to 10 s).
- **Tests**: `spl-box-pick-room.tst.sh` section 22, `spl-spawn-place-cross-box.tst.sh` cases 15f and 20, `spl-box-pick-per-box.tst.sh` section 5b, `spl-spawn-place-fill.tst.sh` section 13, `spl-spawn-place-failed.tst.sh` sections 1 and 2, `spl-spawn-after.tst.sh` section 21, `spl-box-health.tst.sh` section 4, `spl-box-pick.tst.sh` sections 12 and 20 (all in `csi-spl-orc/src/bash/tests`), `test-spawn-hold-no-remote.sh` section 4 (`csi-spl-orc/src/bash/features/spawn-agents/tests`).

### 4.16 The LangGraph checkpointer in the hub's Postgres (SPL-9155)

Owner HUM-10, t1 6c21bb90, 2026-12-23 (`1b5a8331`): "LG — LangGraph's Postgres checkpointer, in the hub's Postgres".

- **What it is**: LangGraph's own `PostgresSaver`, so a run of the delivery graph (spec 211) that is killed goes on from its last finished step. The module is `delivery_graph/checkpointer.py` in `csi-spl-orc/lib/python/delivery-graph`. The land train uses it when its switch is on (section 4.23); no lane does.
- **Where**: the hub's database, in its own schema `langgraph`, 4 tables made by the library. They hold no tenant's rows and are outside the hub's row-level security, so no workspace text belongs in a graph's state.
- **Who**: the schema owner (cnf `hub.db_owner_user`) creates and upgrades the tables. The hub's runtime login (cnf `hub.db_user`) reads and writes rows, nothing more. There is no login of its own yet: that needs a new secret slot, which is a terraform apply.
- **Set up**: `cd csi-spl-orc && ENV=dev LG_CMD=setup DRY_RUN=0 ./run -a do_spl_langgraph_checkpointer`, and again after an upgrade of the library; opening tables of another version is refused. It is an action and not a hub migration, because every hub deploy applies the migrations to prd too. **prd is not set up**: it waits for the owner's go, and the action refuses prd without `LG_OWNER_GO=<message id>`.
- **Check**: the same command without `LG_CMD` writes, reads back and deletes one checkpoint from the delivery-graph container. The Cloud SQL proxy runs inside that container's own network, and the login goes in on stdin. The checkpoint is deleted on the first connection also when the read on the second one fails; only a database that can no longer be reached keeps it.
- **Kept**: the checkpoints of a run are kept; nothing removes them yet.
- **For the caller**: pass `durability=DURABILITY` ("sync") to `invoke()`. LangGraph's default saves a step while the next one already runs, so a kill can lose it. The step that was killed runs again from its start, so a step must be safe to run twice. The checkpointer does not keep two processes off one run id: both run the step. The caller takes a lock per run id first, as the land train does (section 4.23).
- **Tests**: `tests/test_checkpointer.py` of the module kills a run with SIGKILL inside 5 different steps and resumes each in a new process, on a real Postgres; `csi-spl-orc/src/bash/tests/spl-langgraph-checkpointer.tst.sh` (the action).

### 4.17 An issue whose next part nobody queued is named to the dispatch holder (SPL-9829)

Asked for by the reflection of 2026-12-27 (SPL-9787, row 2): SPL-9602 had part 1 of 10 on master at 17:46Z on 26 December, then no lane and no ask until the owner asked at 12:49Z the next day. The reflection's own list names an issue only after 72 h.

- **The action**: `cd csi-spl-orc && ./run -a do_spl_issue_next_part` (box cron `issue-next-part`, every 30 min; it acts only on the box of the dispatch lease holder).
- **Named when all hold**: the issue is `wip` and no epic; no live lane, no live ask and no waiting review branch commit of the last 72 h names it; a commit message on origin/master does; it is not a seat's own issue (`Seat brief: ...`, `Standing seat ...`); and every run of the last `NEXT_PART_HOURS` (2) found it so.
- **One predicate**: the first three are section 7 of the reflection (`spl_reflection_stalled`, spec 166 row B8), asked with 0 hours for commits on master instead of 72.
- **A landed review branch does not wait**: a land rebases, so the branch keeps the old sha. A review commit whose subject is on origin/master counts as landed, in both callers. On 2026-12-28 that was 197 of the 327 review branch commits of 72 h; without it a landed part 1 hides its own issue for 3 days.
- **The 2 hours** are measured from when a run first saw the issue so, in a state file on the box: the lane map lists live lanes only and cannot say when one ended. A gap between two runs longer than that starts the clock again.
- **The note**: one spool note (task `issue-next-part`) to the holder with every key, an issue at most once in 24 h. It changes no issue and posts in no discussion. The holder queues the next part or sets the true status.
- **Fails closed**: the issues, the lane map (LOCAL-ONLY too), the ask book or git unread, or a failed fetch: one FATAL line, no note, the state as it was.
- **Off until switched on**: the cron runs dry (the list in its log) until the dispatch `lease.conf` says `NEXT_PART_DRY_RUN=0`, the orchestrator holder's call. A dry run writes no state, so the first note comes 2 h after the switch.
- **Not covered**: the state is the box's own, so after the lease moves the new box waits its 2 h and may name an issue again the same day. A review branch given up under a subject that never landed hides its issue for up to 72 h. An issue whose last part landed without closing it is named too: its status is wrong.
- **Tests**: `spl-issue-next-part.tst.sh`; the reflection's list `spl-reflection-gather.tst.sh` sections 16 to 16d; the cron row `install-box-crons.tst.sh`.

### 4.18 Refactor first under its floor (SPL-9837)

Owner HUM-10, 2026-12-28 (`fe022442`, form `6bd06ea2`): "A — Yes, file it and queue it".

- **Measured** 2026-12-28T19:03Z, tree `205f1151a5`, the hub's asks closed `placed:` in 24 h (n=445): refactor 14 (3.1 %), bug 82, ci 11, feature 337, no class 1. Landers were 91 and review seats 189 of them; without both, refactor is 8 of 165 (4.8 %). The 24 h samples of the live lanes said refactor 2 % (109 samples). Ten refactor rows were queued.
- **Why**: `spl_spawn_share_jq` counted every live lane, so a review seat or a lander, which passes the bands, still filled a class's share. And a priority 2 or 3 head goes in strict queue order (spec 150 section 3.4.1), so a refactor row behind it got no turn.
- **The share**: a landing lane and a review seat finish work, so they count in no share, live or 24 h. Known by the slug of the newest ask that placed the lane (`spl_spawn_place_review_row_jq`), a panel seat by that ask's review-seat GO, or a title that says LAND. Agent ids are reused, so an older ask of the id never decides: an author lane on the id of a former review seat counts. They stay in the lane list with their class and `fin: true`. A takeover is author work and counts.
- **The pick** (`csi-spl-orc/src/bash/run/spl-spawn-place-floor.func.sh`): while the 24 h share of refactor is under the floor (10 %) and a box is under its load band, the next pick is the oldest refactor row that can start, on that box; one filed at that priority goes before one that aged to it (SPL-9908). Only among the rows of the highest priority in line, 2 to 5; priority 1, ci, flagged, dragged, blocker, review, takeover, landing and resume rows go before it as they did, and a head a priority 1 row waits on is not passed. No box under its band: the order is unchanged. A floor row the launcher holds ends the floor picks of that run, also when another box's answer says so later: the run goes on in the queue's order, so held refactor rows never stop the rows behind them. The work window (Monday to Friday 08:00 to 20:00) still holds refactor rows.
- **The 24 h share** is that of the samples in `<asks dir>/share.24h.tsv`, not of the starts. No sample: no floor pick, so a box that takes no samples (a home placer) keeps the queue's order. A box whose own run is on (`any_row`, 4.19.10 J2) takes its own samples, so the floor holds there too, for its own starts only. Samples from before this change still count landers and seats until they are 24 h old.
- **No refactor row waits**: nothing is invented. The supply step queues `todo` refactor issues of the backlog as before (spec 166 row B11); when there is none, the dispatch holder is told once a day (`SPAWN_SHARE_REFACTOR_NOTE_MIN`, 1440), before once an hour.
- **Settings**: cnf `env.box.spawn_share.refactor_floor` (`enabled`, `pct`); `SPAWN_SHARE_REFACTOR_FLOOR_PCT` overrides, 0 = off. The floor is on only when the setting says so: a missing file, key, `enabled` or `pct`, an unreadable file or a bad value is off, with one WARN per read. `do_spl_spawn_share` prints the floor and the number of lanes not counted.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-floor.tst.sh` (case 7: a box's own run); `spl-spawn-share.tst.sh` case 15.

### 4.19 PLAN: every box takes its own jobs every 5 minutes, in code (SPL-9977)

**Status**: the owner (HUM-10, t1 `b6081470`, 2026-12-29) said yes to its four questions (4.19.12). Built: J1 (SPL-9983), J2 (SPL-9989, `any_row`), J3 (SPL-9990, `order_here`), J4 (SPL-10179, `reasons`) and J13 (SPL-9732, `load_alarm`), all four off on every box until the dispatch holder turns them on, and J6 (SPL-9991, no caller uses it yet). His words: "new jobs MUST BE TAKEN EVERY 5 MIN , BUT THERE SHOULD BE A GUARD / GATE WHICH prevents the boxes from overloading" (`9663bc2b`); "must done in code and NOT as prompt" (`4d820663`); "the guard should be the box'es orchestrator" (`bb4f766e`); the start program "works on every machine with a box orchestrator role" (`55967088`); "we MUST REFACTOR THE TAKING IN OF NEW JOBS" (`8b271164`).

File and line numbers are those of master `ad737f6135`. `<box-a>`, `<box-b>` and `<box-c>` are the three boxes of today, `<box-d>` the fourth one that is to join.

#### 4.19.1 The target in six rules

1. Every 5 minutes each box looks at itself and takes jobs from the one queue on the hub until the load that is coming reaches the low mark of its band.
2. It takes any row it may run, whoever queued it and wherever. No role is needed to start a job.
3. Priority decides the order. A row that cannot start on this box holds nothing back on this box.
4. Fixed limits stop new starts in code: load, memory, disk, heat, windows. No agent can lift them.
5. The box's own orchestrator can stop new starts on its own box, for 10 minutes at a time. It picks nothing and starts nothing.
6. One claim on the hub decides who has a row.

Today one box, the holder of the orch role, starts jobs for all; the others start only what was queued on them (`spl-spawn-place:475`).

#### 4.19.2 Two defects that would defeat the plan

- **One box cannot start anything from its own queue run.** The placer counts agent windows on `/tmp/tmux-<its own uid>/default` (`spl-spawn-place:2095`) and not on the box's configured tmux server (`SPOOL_TMUX_SOCKET`, `spool-env.inc.sh:602`). On `<box-b>` the placer's user and the owner of the tmux server are two users, so the count fails and the run ends with "the agent windows could not be counted" (`spl-spawn-place:1775`). In its log all 36 room holds are this one, 29 of them on 2026-12-29 from 08:08Z to 08:36Z, while that box held the orch role and so was the one that had to start jobs for the whole fleet. Row J1 comes first for this reason.
- **There is no heat check.** `grep -rliE 'temperature|thermal|coretemp' csi-spl-orc/src csi-spl-orc/lib csi-spl-api/src csi-spl-utl/src --include=*.sh --include=*.go` finds no file. "HW THROTTLE" is load and pressure, not degrees. Row J9 adds it.

#### 4.19.3 Every reason a queued row does not start now

"Stays" = one test in the new `can_run_here`; "limit" = a fixed limit of the box; "guard" = the orchestrator's stop; "dropped" = the rule goes.

| # | reason | where | who clears it today | in the plan |
|---|---|---|---|---|
| 1 | nobody holds the orch role | `spl-spawn-place:427` | the lease, or an agent | dropped |
| 2 | the holder's box is off or logged out | same | an agent moves the role | dropped |
| 3 | the row was queued on another box, or here under 10 min ago | `spl-spawn-place:475` | the holder's box | dropped |
| 4 | a start on a far box is refused: the sender is no longer the holder | `spawn-remote.sh:423` | nobody, it is sent again | dropped: no far starts |
| 5 | an earlier run is still going | `spl-spawn-place:427` | code | stays: one run a box |
| 6 | windows could not be counted | `spl-spawn-place:1775` | nobody | fixed (J1) |
| 7 | 40 agent windows | `spl-spawn-place:1827` | code | limit |
| 8 | the wait after the last start | `spl-spawn-place:1983` | code | dropped: the coming load counts instead |
| 9 | 3 starts a run, 3 in flight a box | cnf `fleet_load.fill` | code | dropped: the coming load counts instead |
| 10 | load over the high mark, or in the band | `spl-spawn-place:2248`, `do_spl_box_pick` | code | limit |
| 11 | CPU idle under 15 %, lanes per core, `max_lanes` | cnf `pick.room`, `lanes_per_core` | code | dropped: one load rule |
| 12 | memory or disk too low | `spl-spawn-place:2248` | code | limit |
| 13 | HW THROTTLE | `spl-box-hwload.func.sh` | code, 2 good readings | stays a limit, memory and CPU pressure both (order `e9310604`); a review may start a little above the load mark, as today |
| 14 | box DEGRADED, RECOVERING or silent | `spl-spawn-place:2248`, `spl-spawn-place:4177` | code | dropped: a box that runs its round is up |
| 15 | CORDONED | `spl-box-cordon:32` | the agent on the box that wrote it: `off` removes a local file only | guard, 10 min, own box only |
| 16 | the cordon of the CPU guard | `cpu-guard-cron.sh` | code | limit (the same load mark) |
| 17 | the box is leaving (`box.leave`) | `spawn-window.sh:379` | a person | stays |
| 18 | PRIO-01 first | `spl-spawn-place:715`, again at the claim `spl-spawn-claim:89` | code, when the row starts | dropped as a hold; it is the order |
| 19 | the priority barrier and its 120 min grace | `spl-spawn-place:895`, `spl-spawn-claim:138` | code | dropped as a hold; it is the order |
| 20 | a review or landing may pass, or not | `spl-spawn-place-land-pass`, `-land-places`, `spl-spawn-place:1611` | code | dropped: nothing left to pass |
| 21 | the class shares (bands) pick another row | `spl-spawn-place:1196` | code | dropped as a gate, stays in the share report |
| 22 | `After:` not landed | `spl-spawn-after:453` | code; for a shared issue only the box that ran the lane can tell (`spl-spawn-after:380`) | stays, read from master and the hub only |
| 23 | pinned to another box (`hand-<box>-` in the slug) | `spl-spawn-place:3744` | an agent queues it anew | stays, as a field of the row |
| 24 | the brief is not on this box | `spl-spawn-place:3681` | code, or an agent copies it | dropped: the brief is always on the hub |
| 25 | no brief or no placement: handed to the holder | `spl-spawn-place:618` | an agent | dropped: refused at the enqueue |
| 26 | the workspace is not known, or never runs on this box | `spl-spawn-place:3950` | an agent edits the brief | stays, as a field; unknown is refused at the enqueue |
| 27 | vendor out of quota, or its CLI missing | `spl-spawn-place:2248`, `spl-spawn-place:3641` | code | stays, per vendor |
| 28 | a review by the author's own vendor | `spl-spawn-place:3143` | code (next vendor) | stays |
| 29 | secret work and the vendor | `spl-spawn-place:3290` | code | stays, never relaxed |
| 30 | the login ended | the login check sets no hold; on 2026-12-29 an agent wrote a cordon | an agent | stays, in code, per vendor |
| 31 | the discussion is paused | `spl-spawn-place:2755` | a person | stays |
| 32 | the work window of refactor rows | `spl-work-windows:301` | code | stays |
| 33 | archived topic, closed epic, closed issue | `spl-spawn-place:2790`, `spl-spawn-place:2897`, `spl-spawn-place:2909` | code declines it | stays, read once before the claim |
| 34 | the start failed here | `spl-spawn-place-failed:164` | code, 10 min | stays: this row, this box |
| 35 | 5 starts failed in a row | `spl-spawn-place-failed:71` | code, 10 min | stays: this box takes nothing for one round |
| 36 | claimed and never started | `spl-spawn-place-acked:54`, `spl-spawn-place:1746` | code | stays, simpler (4.19.6) |
| 37 | the hub is silent | `spl-spawn-place:517` | code | stays |

At 09:30Z that day 49 of the 50 queued rows carried reason 18 for one single priority 1 row, which had started by then.

**What agents do by hand today**: name the pin in the slug; write the `After:` line; set and lift cordons; copy briefs; queue again a row that was refused; hand over the role. After the plan two are left: queueing a row (code checks it and fills its fields) and the 10-minute stop.

#### 4.19.4 The round of one box

A box cron, every 5 minutes, a different minute on each box, under one lock. It needs no agent, no session and no login. Today the 5-minute check is a job inside an agent's session and stops with it: on `<box-b>` 240 of 553 slots from 2026-12-27 11:30Z to 2026-12-29 09:32Z have no line of it (count by that box's orchestrator). A round starts no new job after its 4th minute; the rest waits for the next round.

1. **Stop?** A valid stop of this box's orchestrator: write the line, end.
2. **Limits.** Read load, memory, disk, heat, windows. One is over: write which, end. An unreadable load, memory, disk or window count ends the round too, and is told as a defect.
3. **Room.** Starts allowed = (low mark - load now - load already coming) / load of one start, rounded up. A mark in % of the cores is a load figure as mark x cores / 100 (70 % of 25 cores = 17.5 of load5), the same unit as the load now and the load coming. The rounding up may pass the low mark by less than one start, never the upper mark: a start that would bring load now + load coming + its own load over the upper mark is not allowed. One start counts as 2 of load5 for 10 minutes (cnf `load_per_start`, `coming_min`; measured 0.76 to 2.21, 4.11).
4. **Queue.** One read of the hub. No answer: end, nothing starts.
5. **Order.** Priority first (a row that a priority 1 row waits on counts as 1); in one priority trunk red, landing, review, takeover, then new work; then a place given by hand; then the oldest. Trunk red counts as priority 1 and is its first.
6. **For each row, until the room is used:** `can_run_here` answers yes, or the first reason that says no; a no is written down and the next row goes. Yes: claim, read the limits again, start here, write the result to the row.
7. **Report.** One line in the box's decision log and on the hub: load, room, started, and **for every row not started the reason on this box**. It is written also when the round ended at step 1, 2 or 4. The queue view shows it per box. Today 274 of 312 lines "under the band, a job waits" on `<box-b>` say "none-seen", because only the placer's own log knows the reason.

`can_run_here` is one function with one list of tests, the "stays" rows of 4.19.3. A new rule is a new line in that list, never a new hold.

#### 4.19.5 The guard

**In code, no agent can lift it** (per box in cnf or the hub's fleet load setting):

| input | takes nothing when |
|---|---|
| load5 in % of the cores | over the box's upper mark: 80, 85 and 90 % on `<box-a>`, `<box-b>`, `<box-c>`; a review may start a little above it (`e9310604`) |
| free memory | under `min_avail_gb` (8 GB, a box may set more), or memory pressure over 5 (`psi_mem_max`) |
| CPU pressure | over 15 (`psi_cpu_max`), as today (order `e9310604`) |
| free disk | under the box's `min_free_gb` |
| heat | hottest core within 10 °C (a proposal) of the critical value its chip reports; no sensor = not judged, said in the report |
| agent windows | 40 |

It takes jobs again in the first round that reads everything under its mark. Between the low and the upper mark it starts nothing and is not "stopped".

**The orchestrator's stop**: `BOX_STOP_CMD=on|off|show`, on its own box only, at most 10 minutes, a reason required, renewed by calling it again. It ends by itself, so a silent, logged-out or out-of-quota orchestrator never keeps a box empty. No other box can set or needs to lift it. A stop renewed for over 30 minutes is told to the dispatch holder.

**Load that is already running**: the CPU guard (`cpu-guard-cron.sh`, a cron, every minute) stays the one that sheds. It sets and lifts its own marker from the load; no agent asks another box to. Two things are added (J14, J15):

- **Test slots follow the load.** Over the upper mark: 1 slot, in the same minute. Under the low mark for 30 minutes: one more, up to the box's maximum. After two stops in an hour the wait is 60 minutes. The gate reads the number the guard wrote; `SPOOL_BOX_GATE_SLOTS` becomes the maximum. On its own this controls little: 10 of 28 raises on `<box-b>` were followed by a stop within 30 minutes.
- **All heavy work takes a slot**, not only the gate: WUI builds, Go test runs, browser runs, started through one wrapper. 7 of 38 stops on `<box-b>` came with the slots already at 1, and 14 name a WUI build. Heavy work started past the wrapper is found by its process name, named in the guard's line and counted as a used slot; it is not killed.

**What the intake cannot do**: it limits starts only. On 2026-12-29 `<box-a>` went from 59 to 166 % of its cores in 5 minutes with 5 agents and no more. That is work of running lanes (test runs); the CPU guard sheds it, no intake rule can.

#### 4.19.6 One row, one box; and what happens when something is gone

The hub already locks the row for the claim and refuses a second box (`ask_held`, `fleet_ask_od.go`). One gap: a second claim by the **same** id is accepted, so a hand start by the box's orchestrator and its round can both take a row. The claim gets the condition "only while queued" (J6), and the two extra reads around it go.

**J6 as built (SPL-9991).** The ask book's `ack` takes `only_queued: true` (`spool ask ack --only-queued`). With it the hub takes the row only while its state is `queued`; the gate (`askGate`) runs on the row read `FOR UPDATE` on Postgres and under the store's lock in memory, so of two claims at the same moment one wins:

| row | ack with `only_queued` | ack without it (today's callers) |
|---|---|---|
| queued | acked by the caller | acked by the caller |
| acked, by anyone, the caller's own id too | 409 `ask_held`, "held by `<ID>@<box>`" | another holder: 409 `ask_held`; the same id: acked again |
| open (never queued), paused | 409 `ask_op_refused` | open: acked; paused: 409 `ask_op_refused` |
| closed | 409 `ask_closed` | 409 `ask_closed` |

The field goes with `ack` only. On any other op (`list`, `put`, `enqueue`, `lock-next`, `pool`, `category`, `holds`, `holds_merge`, `position`, a seat `release` with no `ask_id`, and every op that changes one row) the CLI refuses `--only-queued` and the hub answers 400 `bad_frame` "only_queued goes with an ack only", in both before the op is dispatched (`askBody`, `boxAsk`). A call without the field, a frame with no ask body and a body that is no object answer as before.

*An older hub ignores the field in silence.* A hub from before SPL-9991 decodes the ask object without refusing unknown fields, so it drops `only_queued` and takes the call as an ordinary `ack`: a second claim, by the same id or after a lost answer, is accepted while the caller believes J6 holds. The hub with this change must therefore be live on the environment (dev, then prd; `/version` at or past the release that carries SPL-9991) before any caller is switched over to `--only-queued`.

*A retry after a lost answer and a second start are refused alike*: both find the row acked by the caller's id, and the hub keeps nothing that tells them apart (no claim token; that would be a schema change). The caller that gets `ask_held` naming its own id never starts: if its first claim did take the row and nothing started, the row is "claimed and never started" (4.19.3 row 36) and goes back in line by that rule (J12), so the cost of a lost answer is a delay, never a second lane.

*What the caller passes (N3 of the plan's review).* Today the placer acks the row (`spl_spawn_place_ack`) and then starts `spawn-window.sh` without `SPAWN_ASK_CLAIM=0`; `spawn-window.sh` claims again by the same id (`sw_ask_claim`, `do_spl_spawn_claim`). That second claim is accepted only because neither passes the condition. A placer that sets `--only-queued` must start the launcher with `SPAWN_ASK_CLAIM=0`, as `spawn-remote.sh` already does for a served start (`claim: 0`): its own claim is the one, and the launcher's would refuse the box's own start. `TestFleetAskClaimOnce` (memory and Postgres) shows that refusal. No bash caller passes the condition yet: switching the placer is its own change.

| case | what happens |
|---|---|
| nobody holds the orch or dispatch role | every box goes on taking jobs. New supply, alarms and hand-offs wait |
| a box is off | the others go on. Rows that may run only there wait and are named after 60 min; nothing moves them silently |
| a box dies between claim and start | its row goes back in line after 30 min without a beat, when the hub has no lane for it. Risk: a box cut off from the hub, not dead, may have started it: then two lanes run; the hub refuses the second "placed", the lane has to be ended |
| a login ended, or ends within 20 min | rows of that vendor do not start on that box; rows of the others do; the box starts again in the first round after the login reads good. No hand step |
| every vendor of a box is out | the box stays empty and says so |
| the hub is silent | nothing starts, because nothing can be claimed. Running lanes go on |
| the box's orchestrator is gone | nothing changes for starts |

#### 4.19.7 Where a job may run is a field of the row

| field | values | set by |
|---|---|---|
| `only_box` | empty (any), or one box with a reason | the enqueue |
| `workspaces` | names the hub knows; unknown = refused at the enqueue | the enqueue, from the discussion |
| `data_class` | `none`, `personal`, `secret` | the enqueue, from the kind and the markers of the data rule |
| `after` | issue keys | the enqueue, slugs resolved to keys |

Today the workspace is parsed from free text: of the 400 briefs of the last 3 days that were read, 18 gave a word that is no workspace, alone or beside a real one (`context` 13, `deletion` 4, `topic` 1). A wrong word can keep a row off a box, or hide that it must stay off.

**Never relaxed, and closed when in doubt**: a row of a workspace on a box's `never_workspaces` never runs there; an unknown workspace runs on no box with such a list; secret work never goes to agy or qwen, on any box, in any fallback; a box with an allow list (`<box-d>`) runs only what is on it.

**Review, landing, trunk red** are ordinary rows with a place in the order (4.19.4, step 5). The rules of a review (another vendor than the author's, two seats for a priority 1 change) stay as they are; they decide what is queued, not when it starts.

#### 4.19.8 What goes

| part | lines now | estimate after |
|---|---|---|
| `spl-spawn-place*.func.sh` (11 files) | 5647 | about 1300 |
| `spl-spawn-claim`, `-after`, `-brief-fetch`, `-brief-missing` | 1189 | about 450 |
| together | 6836 | about 1750 |

Gone: the holder's fleet run and the home placer as two ways; far starts and their flights; the gap, its skip and its report; PRIO-01 and the barrier as holds, the grace, the exemptions, the passes for reviews and landings and the count of free places; the pin in the slug; the cordon set for another box. `spawn-remote.sh` keeps issue, pause and restore requests and loses the queue's starts. The "after" figures are an estimate, no code was written to test them. Supply, work groups and alarms move out of the placer to the holder's own cron; about 400 of the lines move and do not vanish.

#### 4.19.9 The morning of 2026-12-29 on the plan, on paper

Load5 in % of the cores, from the hub's box samples (one per 5 min); low mark 70 % on all three as the assumption. 50 to 65 rows were queued all morning; how many of them each box might run was not recorded, so the starts are upper bounds.

| UTC | what was | what the plan would have done |
|---|---|---|
| 05:55 | `<box-b>` 39 %, `<box-a>` 52 %, `<box-c>` off since 05:54 | `<box-b>` takes 4, `<box-a>` 2 |
| 06:00 to 06:50 | `<box-b>` 52 to 63 %; `<box-a>` 51 to 74 %, over 80 % from 06:35 | `<box-b>` 1 to 3 a round while under 70 %; `<box-a>` 1 or 2 when under 70 %, none from 06:30 (in its band, then over its mark) |
| 06:55 to 07:10 | `<box-b>` falls from 35 to 20 %; pressure flag 07:00 to 07:02, cordon by hand 07:08 | 5 to 7 a round until the login has under 20 min left (07:11) |
| 07:11 to 07:40 | `<box-b>` 15 to 26 %, its Claude login ends 07:31 | **no Claude job starts**; only rows of other vendors, few in this queue. `<box-a>`, over its mark until 07:25, takes 1 or 2 from 07:30 if its login was good then (not known) |
| 07:40 to 08:33 | `<box-b>` 5 to 12 %; `<box-a>` up to 169 %, then 28 to 51 % from 08:10; `<box-c>` off | **`<box-b>` stands empty also on the plan**, and so does `<box-a>` from 08:10: the login was read good again only at 08:33 and 08:40 |
| 08:33 to 08:40 | login good on `<box-a>` 08:33, `<box-b>` 08:40; `<box-c>` back at 35 % | `<box-a>` takes 4, `<box-c>` 3, `<box-b>` 8, in the first round after each |
| 08:40 to 09:25 | `<box-b>` 6 to 15 % until 09:20, cordon lifted by hand 08:52, 3 starts refused, lower rows held for rows pinned elsewhere | `<box-b>` fills up to its low mark in two or three rounds, by about 08:55 instead of not at all by 09:30 (45 %) |

So the plan wins the time before 07:11 and after 08:40. **It does not win 07:40 to 08:40 on `<box-b>`**: with no login there is nothing to start. That hour needs the login to be copied or renewed before it ends (SPL-9889, being landed), and is the second thing to finish. The low mark itself was missed in all 49 samples of `<box-b>` from 05:30Z to 09:30Z, also before the cordon.

Not known: how long one start takes on the box itself. The serve log shows starts under a minute apart, so 8 starts may need two rounds; J8 measures it.

#### 4.19.10 Build rows

Each lands alone, at most about 200 changed lines, and has its own switch in cnf `env.box.intake` (per box), so going back is one value. SPL-9956 rule 1 (a pinned row holds on its own box only) is taken as given.

| row | what | red test (fails on master) | back |
|---|---|---|---|
| J1 | the window count reads the box's configured tmux server | placer user and tmux owner differ, 3 windows: master says "could not be counted" | revert |
| J2 | **every box's run takes any row it may run**, not only rows queued on it; the holder sends no start to a box whose own run is on | a row queued on box A, holder on A, room on B: B starts it, once; two boxes at once: one start | `any_row: false` (built, below) |
| J3 | order per box: a row that cannot start here holds nothing here, in the placer and at the claim | priority 1 `After:` not landed, priority 2 pinned elsewhere, priority 3 free: 3 starts. Priority 1 that can start here and one place: it goes first | `order_here: false` (built, below) |
| J4 | the round writes its line and the reason of every row it did not start, from the cron; the session watch ends | one row each with `After:`, a pin, a missing login, no room: each has its own reason, none says "none-seen"; no agent session: the line is still there | `reasons: false` (built, below; the session watch still runs) |
| J5 | the orchestrator's stop (10 min, own box); a cordon from another box no longer holds; login ended or ending is a test per vendor | a stop of 11 min old holds nothing; login ended: a claude row waits, an agy row starts; good again: starts with no hand step | `own_stop: false` |
| J6 | hub: the claim takes a row only while it is queued (built, SPL-9991: `ack` `only_queued`, 4.19.6); a placer that sets it starts the launcher with `SPAWN_ASK_CLAIM=0`; an older hub ignores the field in silence and takes a plain ack, so the new hub is live before any caller switches | two claims with one id at once: master accepts both | the field left out of the call |
| J7 | hub and rdb: the four fields of 4.19.7 | a put with an unknown workspace is refused; the four read back | fields unused |
| J8 | the 5-minute round: fill to the low mark in one run, no gap, no cap of 3; it logs the time of each start | 25 cores at 6 %, 20 rows: 8 or more starts booked in two rounds; none once the coming load is at the low mark | `round: false` |
| J9 | the limits in one function, with heat | one case per limit just over and just under; no sensor: said, not stopped | `limits: old` |
| J10 | the enqueue fills the fields; old rows are read from their slug and brief until they are gone | "topic #x" in a Topic line gives no workspace `topic`; no brief on the hub: refused | `fields: false` |
| J11 | `can_run_here` reads the fields; data rules as tests | the full table of box x workspace x data class x vendor; every forbidden pair is a no with each other switch on and off | `fields: false` |
| J12 | a claim of a dead box goes back in line; supply, groups and alarms leave the placer | claim, no beat for 31 min, no lane: back; a beat or a lane: kept | revert |
| J13 | an alarm in code: a box under its low mark for 15 min with room and a row it may run | such a box: one line that names the cause; none while its login is out, that has its own line | `load_alarm: false` (built, below) |
| J14 | the CPU guard sets the test slots from the load | one minute over the mark: 1 slot; 29 min under: unchanged, 31: one more; two stops in an hour: 60 min | `slots_by_load: false` |
| J15 | one wrapper: builds, Go tests and browser runs take a slot | a build and a gate at once with 1 slot: the second waits; a build past the wrapper: named and counted | `heavy_slots: false` |
| J16 | `<box-d>` joins (4.19.11) | a row outside its allow list never starts there | its `any_row: false` |
| D1 to D8 | delete what 4.19.8 lists, one rule with its tests a row, 7 days after its replacement is on everywhere | the tests of J1 to J15 stay green | revert |

D rows only delete, so they may pass 200 lines: about 5000 with nothing new to judge. That is a wish against the brief's limit, stated here. J1 to J5 give the owner most of what he asked for; J1 and J2 first. J14 and J15 touch other files than the rest and can be built beside them.

**J2 as built (SPL-9989).** The switch is cnf `env.box.intake.per_box.<box>.any_row: true`; for a box that may not be named in this repository, `any_row=true` in its item of the private overlay's `box_pick` section, which wins, and only once every box runs this code (an older one reads the key as a bad limit and picks that box for nothing). Read once a run (`spl_spawn_place_own_runs`); settings that do not read = off.

- *On a box with it on* the run of a box that does not hold the orch role (`spl_spawn_place_tick` as the home placer) takes the queued rows of every box, at once and also while nobody holds the role. Every other test stays: the brief is here (the fetch refuses a workspace on `never_workspaces`), the pin, pause, vendor, data rule, `After:`, room, and the priority holds until J3. It starts lanes on its own box only.
- *The orch holder* starts nothing on such a box: its picks and the launcher's leave the box out (`BOX_PICK_OWN_RUNS`, "OWN RUN takes its rows itself: not picked"), and a row pinned to it waits with "own run: it is pinned to `<box>`". With its own box over its high mark the holder also leaves such a box, when that is under its band, the author rows with no pin (4.15, SPL-10080). So no lane is paused there for a pinned priority 1 row either. The holder's own box takes any row as before, switch or not.
- *One start*: the hub's claim (`ask_held`). If two boxes read different settings, both may try and one gets the row.
- *A box with it on that is off or silent*: the rows pinned to it wait, the others start elsewhere.

**J3 as built (SPL-9990).** The switch is `order_here: true`, set where `any_row` is (cnf or the overlay's `box_pick` item, the latter only once every box runs this code) and read once a run and at each claim. With it on, the box's placer has no PRIO-01 hold, no priority barrier, no grace and no pin mark: every other hold (`After:`, pin, brief, vendor, pause, work window, failed start, room) takes out the rows that cannot start here, and the first of the rest starts, then the next, while there is room. The order: trunk red; the priority; in one priority the hand-pinned rows before those any box can run (answer 4, so also before a review with no pin); then review, landing and takeover before new work, as before. The claim refuses an ask only while a queued row of a higher priority can start on this box or waits for room here; a row that became startable after the pick stops a hand claim, but not a row the placer already holds, and starts next. A row pinned to another box is claimed by the rules of before, because this box cannot tell what may start there; so is every row on a box with the switch off. When the box holds the orch role, its order also counts for what it starts on boxes whose own run is off.

**J4 as built (SPL-10179).** The switch is `reasons: true`, set where `any_row` is (cnf or the overlay's `box_pick` item, the latter only once every box runs this code) and read once a run; off = nothing is written. With it on, each round of the box's placer, from the cron and with no agent session, adds its lines to `<spool root>/dispatch/intake-rounds.tsv`, tab separated, in one write under a lock. One `ROUND` line: UTC time, `ROUND`, box, load5 now, low mark and upper mark (all % of the cores), starts that are coming, load5 with them (%), room for one more start (`yes`, or `no: <why>`), starts of this round, rows that wait, and what ended the round early (`-` = nothing). Then one `ROW` line for each row it did not start: the same time, `ROW`, box, ask id, priority, placement, reason. The reason is the first one that said no in that round, written down by the hold or the drop that decided it (`spl_spawn_place_reason`), not judged again (the marks are tested before `After:`, so on a box over its high mark a row that also waits on an `After:` says the mark); a row that no test refused carries what ended the round (no room, the most starts of one round). When the queue was not read (hub silent, nobody holds the orch role, this box's placer is off) there is no `ROW` line, the count is `?` and the round's own reason stands for every row. `?` stands for a load the box pick did not give. A run that finds another one going judged nothing and writes nothing. Over 10 MB the file becomes `intake-rounds.tsv.1` and the older one goes, so it holds at most 20 MB; a full disk costs the round's lines and one WARN, never a start. A round with no waiting row asks the box pick for the load, which it did not before. Not built here: the line on the hub, the stop (J5) and the end of the check inside the agent's session.

**J13 as built (SPL-9732).** The switch is `load_alarm: true`, set where `any_row` is; it needs `reasons` on the same box, and says so in its log when that is off. `do_spl_box_load_alarm` runs from the 5-minute cron script that every box has (`fleet-stopped-alarm-cron.sh`), not from the placer, whose silence is one of the causes. It reads J4's lines and measures no load. It sends one line to the box's own orchestrator seat, or its stand-in (`LEASE_ORCH`), for each of three causes: *low*, under the low mark for 15 minutes in every round, with room and a row it may run (the load, the marks, the first such row and J4's reason); *high*, over the upper mark for 15 minutes (the three lanes that used the most CPU since the run before, from the kernel's count per lane; nothing is stopped); *dead*, no round for 10 minutes. A row "it may run" is one that no test refused: its turn did not come, the order or the wait after the last start held it, or its start failed here. A row on its `After:`, pinned elsewhere, paused, or of a vendor that is out does not count, and a claude row does not while the login check says the login is out, nor the minutes before it came back. The same cause is told again after 60 minutes, with how long it stands, and once when it is over; a line that could not be delivered is sent by the next run. A gap of over 10 minutes between two rounds, or a clock set back, starts the 15 minutes anew, and a machine that was off is not told as dead. State: `<spool root>/dispatch/load-alarm.state`. Not covered: the login of a vendor other than claude.

**Risk of the half-built state**: between J2 and D1 the old and the new way run side by side. The claim keeps one row to one lane; what may happen is one start too many on a box when both count the same room.

**Not in this plan**, named by the orchestrators' analysis of 2026-12-29: raising a lane's memory limit by rule, offering a pinned row to another box, ending left-over processes, cheaper timer jobs. Each needs its own issue.

#### 4.19.11 What the fourth box needs first

It is another person's PC. In this order: that person's yes; its join (it is in no `LEASE_PRIORITY*` list of `lease.conf`, and need not be: starting jobs takes no role); its own login or the login copy (SPL-9889); a box orchestrator in a tmux window; a band and an upper mark, low at first; J11 with its **allow list**. Which workspaces it may work for is the owner's answer. Until he gives it: t1 rows with `data_class` `none` at most, never a customer's workspace, nothing secret.

#### 4.19.12 Earlier orders of the owner that this changes

Settled: the owner answered the form (`31afd75f`) with the recommended choice on all four questions (`d7b8adc4`, 2026-12-29). No form is open.

1. Priority 1 goes first on every box where it can start; other jobs then start if there is still room.
2. The same for priority 2 over 3.
3. No fixed wait between two starts; the load of the jobs just started is counted in.
4. The box the form names starts the jobs pinned to it first and takes other jobs only with the room that is left.

| order | what it says | in the plan |
|---|---|---|
| 2026-12-17, relayed in `f8f86835`, `774bda5a` | nothing below priority 1 starts while a priority 1 row is not started | **changed**: only on a box where that priority 1 row can start. There it goes first, then others if there is still room |
| `4097729f`, `9b05df65` | no priority 3 while a 1 or 2 is queued | **changed** the same way; `d02b43dd` and `9edd5141` already say so for a row that cannot start |
| `fd876ec6`, `877622f3` | after 120 min a stuck row no longer holds the others | **not needed**: it never holds them |
| `b6af3cf9`, `f60f6faa`, `97a923c5` | when a review or a landing may pass a priority 1 row | **not needed**: with room all start, the priority 1 row first; without room none does |
| poll `7e32770e` | a wait between two starts on one box | **changed**: no wait, the load that is coming is counted |

Kept: trunk red first (`53e2a77c`), reviews and takeovers before new work of the same priority (`67117faf`, `a7adc444`), a blocker counts as priority 1 (`5eeda7af`), what may be paused for a priority 1 row (`98ac9978` and SPL-9746), the data rules.

---

### 4.20 The open BLOCKED reports, and who should clear each (SPL-9994)

Nobody stays blocked over 4 hours was a prompt line of the orchestrator; no program collected the reports. HUM-10 ticked it on 2026-12-29 (answer `2e63ead1`).

- **Part 1, the list**: `cd csi-spl-orc && ./run -a do_spl_blocked_tick` prints every open report of this box's orchestrator seat (inbox and archive), the oldest first, `OVER 4 h` on those past the limit. It sends nothing and writes nothing.
- **Part 2, not built**: one note per report over 4 hours, a state file, a cnf switch that is off, a box cron row.
- **A report**: a message whose body starts with `BLOCKED BY <X> IN <..>, BECAUSE <..>`, or of kind blocker. A broadcast (`ALL-0`) is none. The same reporter, task and X is one report; its age counts from the first message. One last repeated over 72 hours ago is left out.
- **Cleared**: a later message on the same task that starts with RESOLVED, UNBLOCKED or ACCEPTED, or one of the reporter's own that is a result or says it is cleared.
- **Who should clear it**: the live agent X names, else the live lane that holds the issue X names, else the dispatch holder; also the holder when the reporter has ended or X is a human.
- **Fails closed**: no holder, no inbox or no lane map (LOCAL-ONLY too): one FATAL line, rc 1, no list.
- **Tests**: `spl-blocked-tick.tst.sh`.

### 4.22 The orchestrator's inbox is cleaned by a timer (SPL-9997)

The hourly cron row `orch-inbox-archive` runs `do_spl_orch_inbox` with `ORCH_INBOX_ARCHIVE=1 ORCH_INBOX_CRON=1`. It moves to the archive, and never deletes: FYI (note, result, reject, msg) older than 60 min, messages whose ask is closed, and every scheduled prompt of a box cron but the newest. A human's message, an open ask, a question, a blocker and any other task stay.

- **Where**: the box of the fresh orch lease holder, on that holder's inbox. Every box installs the row; elsewhere one line says why nothing was done.
- **Switch**: cnf `env.box.orch_inbox_archive.enabled`, `false` until the owner's or the holder's go. A message that cannot be moved, also because `archive/` already holds a file of that name, stays, and the run fails with a FATAL line.
- **Test**: `spl-orch-inbox-archive.tst.sh`.

### 4.23 The land train as a LangGraph graph (SPL-9156)

Owner HUM-10, t1 6c21bb90, 2026-12-23 (`1b5a8331`): "TRAIN — The land train runs on LangGraph directly". A train that is killed goes on after its last finished step; the bash train starts over.

- **The switch**: cnf `env.land_train.langgraph` (`LAND_TRAIN_LANGGRAPH` wins). `none`, as committed: the bash train of [land-train.md](../016-spool-testability/land-train.md), as before. `dev`: the same cron row and action run the graph, its checkpoints in dev's hub. `prd` has no checkpoint tables until the owner's go (section 4.16), so a train set to it stops with that message.
- **The graph** is `delivery_graph/land_train.py`, in the delivery-graph container: `take` the queue, `rebase` the stack, `gate`, `push`, `release`, and `send_back` on a red gate. Every gate run is a step of its own, so a bisect that is killed keeps the verdicts it has. An entry that a check refuses or that conflicts is sent back inside `rebase`, as in the bash train.
- **The work stays on the box**: `spl-land-train-steps.func.sh` does each step with the bash train's own functions and answers the graph on its stdin. `refs/land-queue/*` stays the source of truth and the enqueue's GO checks are unchanged. The state holds entry numbers, lane ids and shas, no text.
- **A resume**: `<SPOOL_ROOT>/dispatch/land-train/graph-run` holds the run id until the run is over; the next pass on that box resumes it, also when no new train would leave. The stack is not built again, so the tree is the same: finished gates do not run again, and in the gate that was cut off `do_check_pre_push` skips the parts it had passed (its cache, by content). Before a resumed push each entry is checked again (still queued, its GO, no newer FAIL); a change or a moved master has the train built again. A top already on master is released, not pushed twice. A run started 4 times without an end is dropped and the queue is read afresh.
- **Who holds the lock**: one process per run id, the graph's own (`python -m delivery_graph.land_train`): a session advisory lock in the hub's Postgres, on the connection that also writes the checkpoints, taken before it starts or resumes the run. A second process on that run id runs no step and the pass is a `SKIP`. The lock ends with its process: the graph ends when the pass that started it dies, because its stdin closes. A process whose connection was cut has no lock and cannot save a step, so it starts no other one. On one box the train's `lock` file parts two passes before that, and the land slot parts two boxes.
- **To turn it on**: on the box of the dispatch lease holder `cd csi-spl-orc && make do-setup-delivery-graph`, then the cnf key. Without the container or the database a pass is `GAVE-UP` and nothing lands: set the key back to `none`, and the bash train takes the queue on its next tick.
- **Tests**: `tests/test_land_train.py` of the module (the flow; real processes killed in each step, doubled, and cut off from Postgres), `spl-land-train-graph.tst.sh` (the box's side), and `land-train-graph-e2e.sh`, both together on a real Postgres: a train killed with SIGKILL inside its second gate.

### 4.24 A new lane goes first to a box where few gates wait (SPL-9951)

Measured 2026-12-27T11:30Z to 12-29T04:19Z (n = 363 picks, tree `690ad394c3`): one box was picked 179 times, 89 of them while 1 or more gate runs waited there for a slot, 51 while 2 or more did. The box pick did not read that line.

- **The reading**: `spl_box_gate_line` (`csi-spl-orc/lib/bash/funcs/spl-box-gate-line.func.sh`) counts the live tickets in the box's gate-slot dir; one whose owner is gone does not count. Each box publishes it as `gw=<n>` in its `BOX-0` row, before the long lists that the 500-character cut may shorten. The row is written at most every 5 min; a change of `gw` alone does not write it sooner.
- **The rule**: a box with cnf `env.box.gate_line_max` (2) or more waiting gates comes after the boxes with fewer, for every kind of lane. Its line says `gate line <n> >= <max>: after the boxes with fewer`, and the pick line ends with the boxes put back.
- **An order, never a hold**: when no box with a shorter line can take the lane, the pick is as without the rule. Every hold stands as before, and so does 4.15: an author lane with no pin goes to no box at or over its high mark, however long the line elsewhere.
- **Not known** (an older row, a row over `env.box.ci_busy.max_age_s`, a slot dir that cannot be read): the box is not put back. The box that picks counts its own line live.
- **Undo**: `gate_line_max: 0`, or `BOX_PICK_GATE_LINE_MAX=0` for one run.
- **Not covered**: a row pinned to a box, and a home placer, which judges its rows as pinned to its own box: neither chooses between boxes.
- **Test**: `spl-box-pick-gate-line.tst.sh`.

### 4.25 A queue row that names its only box is never moved to another one (SPL-10169)

HUM-10, 2026-12-30 (msg `9995129b`): work that may run on one box only waits when that box is offline and is not transferred. The brief says it with one line, `Box-only: <box>`, for any kind of row.

- **The line**: at the start of a line, one full box id (`hand-<box>-` uses the same), capitals or not; text after a space is a note. Two lines that name different boxes, or a line with no box id, match no box.
- **At the enqueue** (`spl_spawn_q_box_only_ok`): the slug must be hand-pinned to that box, else one FATAL line with the slug to use, and nothing is queued. A brief that is not on the enqueuing box is not checked there.
- **In the placer**: it starts there or waits. No fall-over of a review seat (`spl_spawn_place_pin_stays`), no standing review seat, and a vendor that is out changes the vendor, never the box. While the box has no BOX line in the box pick, also when the pick gave no answer, nothing is launched (`spl_spawn_place_box_only_why`), at the pin hold and again at the last look. The WAIT line is `pinned to <box>: no reply from <box>: ...`. A box that is cordoned, DEGRADED or full holds the row as any pinned one. A line changed after the enqueue so that it names another box holds the row too, until line and slug agree.
- **A priority 1 row of this kind on a box that is off holds no lower row**: that WAIT line is of the silent box class, which `spl_spawn_q_p1_stuck` reads as "cannot start", from the tick after the first hold on.
- **`Box: <box> ONLY` is unchanged**: it stops the fall-over, but it is accepted without a pin, and a row pinned to a box with no BOX line is still tried there. Hundreds of briefs carry it, so it did not get the stricter rule.
- **Not covered**: a lane started by hand with `spawn-window.sh`, which reads only `Box: <box> ONLY`. A brief may carry both lines.
- **The owner is told once (SPL-10170)**: when such a row waits because its box is off, one note goes to the row's own discussion, in that discussion's workspace, tagged to the owner (cnf `env.owner.quiet_hours.human`): the job, the machine, when it was last heard from, and that the job starts by itself. The last step of a placer run on the box of the dispatch lease starts it, detached (`do_spl_box_off_notice`, by hand a dry run), so a slow or failed send holds no tick; a failed one is tried again next tick.
  - **When**: the hub's hold reason of the row says so, and the box's last `BOX-0` row at the hub is `env.box.box_off_notice.grace_min` (20) minutes old or more: the 15 min after which the box pick drops a silent box, plus one 5 min row that may get lost. Not for a box that is cordoned, busy or DEGRADED, nor for a row that its `After:` line or the priority barrier holds too. It is a note, not a form, so the quiet hours let it through.
  - **Once**: the marker is a hub ask (role `box-off`) whose id is made of the row and the time of that last `BOX-0` row, so a lease move, a restart or the next tick sends nothing again, and a new outage sends one new note. The hub keeps a closed marker 7 days; `<asks dir>/.place.box-off` keeps it on the sending box. An outage over 7 days with a lease move after that may send a second one.
  - **Logged, not sent**: a row with no discussion (once); a discussion whose workspace is unknown, or that several hold (each tick). Log: `dispatch/box-off-notice.log`.
- **Tests**: `spl-spawn-queue-pin.tst.sh` (the enqueue, a whole tick, the note), `spl-spawn-place-pin-p1.tst.sh` case 11.

### 4.26 When a pinned review seat may leave its box (SPL-7935)

A review seat pinned to a box (`hand-<box>-`) leaves it only when that box is past the seats' overflow mark (SPL-6617, [spec 175](../175-alert-root-causes-99-9/spec.md) section 3.4), and only for a box that can run it. Else it holds on its pin, and the hold line says why.

| condition on the other box | judged by | if not met |
|---|---|---|
| it has the vendor's program and its login (codex, agy, grok) | `spool_vendor_clis`: each box measures itself and publishes `cli=` in its `BOX-0` row; the box pick leaves out a box without the vendor | holds on the pin |
| the vendor is under its weekly mark there, agy not out | the box pick; `spl_spawn_place_agy_not_in` | holds on the pin |
| the brief has no `Box: <box> ONLY` or `Box-only:` line and is not under the data rule, whichever box the line names | `spl_spawn_place_pin_stays` | holds on the pin |
| it may run the job's workspace | the launcher (`spawn-window.sh`, `never_workspaces`), not the placer's fall-over | nothing starts, the row goes back in line |

- **The grok login (SPL-7935)**: on 2026-12-14 a grok seat pinned to one box was started on another that had the program and no login, because grok counted by its program alone. It now counts only when its login file (cnf `env.box.agent_split.auth_marker.grok`) is there and not empty. So a box without it takes no grok lane of any kind, by hand neither (exit 13). A login that is there but no longer valid is not seen. claude, qwen and mistral still count by their program alone.
- **Tests**: `spl-spawn-queue.tst.sh` cases 41h to 41r, `spl-spawn-queue-holds.tst.sh` case 41s; the workspace: `test-spawn-window-never-ws.sh` case 3a.

## 5. Boundary Matrix: Deterministic Script vs. Model Intelligence

To prevent automation overreach and protect operational safety, the operational boundaries between scripts and models are strictly partitioned:

```mermaid
flowchart TD
    subgraph FullyAutomated["STRICTLY AUTOMATED (0% Model Intelligence)"]
        A1[R7 Review Line syntax & test execution verification for PASS lines]
        A2[Cross-vendor & reviewer brief lifetime verification]
        A3[Git branch head SHA immutability checks]
        A4[Patch-id cherry comparison & anti-extra unreviewed commit guard over branch]
        A5[Journal transcript re-verification of original review message in archive]
        A6[GitHub Actions CI workflow status queries success or skipped]
        A7[Cloud Run /version & Firebase Hosting /build.json verification]
        A8[Author notifications upon reviewer seat launch at spawn-place line 584]
        A9[Immediate '**In progress**: noted' acknowledgment to ^Poll: msg-id votes]
        A10[Machine UTC timestamp formatting and token expansion]
    end

    subgraph HumanModel["STRICTLY MODEL / HUMAN (Preserved Dispatcher Judgment)"]
        H1[Review FAIL diagnosis: evaluating why code failed and deciding next action]
        H2[Rebase Conflict Semantics: judging whether modified range-diff hunks introduce defects]
        H3[Owner Go Decisions: authorizing changes in owner-go scope]
        H4[Unreviewed rows and ambiguous deliverables lacking PASS in automation.log]
        H5[Owner Conversation: discussing design alternatives, tradeoffs, priorities]
        H6[Emergency overrides and force-push requests]
    end
```

### 5.1 Hard Automation Safety Invariants
1. **Never Bypass an Access Gate**: Automated scripts must never override pre-push hooks, skip review line checks, or force-push commits.
2. **Fail Closed**: Any network timeout, git ambiguity, missing file, or unexpected exit code immediately halts automation and leaves state untouched.
3. **Comprehensive Audit Trail**: Every automated action must write a structured log entry to `$SPOOL_ROOT/dispatch/automation.log` specifying timestamp, message ID, action taken, actor, input SHAs, and verification receipts. The log file and directory `$SPOOL_ROOT/dispatch/` are initialized on first append (`mkdir -p "$SPOOL_ROOT/dispatch" && touch ...`) introduced in build row B4 upon its first logged event and used by B4, B5, and B6.

### 4.21 The count of failed reviews acts (SPL-9993)

Owner HUM-10: "if an implementation cannot pass 2 times its review it has to be rewritten"; "stuck in a loop of fails - more than 3 times it is brought to my attention". With the switch on, each live tick of `do_spl_review_go` judges each FAIL once by the number of `do_spl_review_fail_rounds <ISSUE>`:

| failed rounds | what it does |
|---|---|
| 1 | nothing more than the hold note |
| 2 or 3, plain work | queues ONE rewrite row, `spl<n>-rewrite-r<rounds>`: a fresh lane from origin/master, the old shas and the quoted findings as input only; no takeover |
| 2 or 3, other work | nothing queued, one line to the holder with the reason |
| 4 or more | nothing queued, one line to the holder: ask the owner (the form is the next part, not built) |

- **Switch**: cnf `env.box.review_go.fail_rounds_act`, `false` as shipped. Off, missing or unreadable: no row, no message, no file.
- **Plain work**: every brief of the issue on this box, the author brief among them, can be read, and none has (in any letter case) a hand pin in its file name or placement slug, a `Box:`, `Data:` or `Data rule:` line, `Kind: secret` or `orchestration`, or the word customer. No author brief, or one with no `Kind:`, is not plain. The new brief carries no bound.
- **Once only**: `dispatch/fail-rounds.log`, one row per FAIL; the two halves of a round share the task, and only the newest failed round acts. A `queuing` row stands before the enqueue: a run cut off there queues no second lane, the holder is told unless the queue shows the row.
- **No whole count, no action**, one line: unreadable verdicts, a task of no single issue, a `*-reviewer.md` brief of the issue with no verdict on this box (read on another box, or still open). A FAIL whose line check failed, or a withdrawn one, is not counted; one whose brief is not on this box cannot be seen. Tests: `spl-review-go-rounds.tst.sh`.

---

## 6. Implementation Plan: Build Rows B1..B6 & Extension Rows

### 6.1 Build Rows (Smallest first, completely disjoint files, ordered for safety) (Resolves N4, N10, X6)

```mermaid
flowchart LR
    B1[Row B1: Rule 6<br/>Machine Time Helper] --> B2[Row B2: Rule 4<br/>Live Proof Table Generator]
    B2 --> B3[Row B3: Rule 5<br/>Poll Ack Daemon]
    B3 --> B4[Row B4: Rule 1<br/>Review PASS Watcher & GO]
    B4 --> B5[Row B5: Rule 2<br/>Landed Verifier & ACCEPTED]
    B5 --> B6[Row B6: Rule 3<br/>Placer Launch Hook]
```

| Row | Target Rule | Primary Files Touched | Hooked Subsystem / Integration Point | Scope & Deliverable | Test & Red Controls | Size | Order |
|---|---|---|---|---|---|---|---|
| **B1** | **Rule 6** | `csi-spl-orc/src/bash/run/spl-post-time.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-post-time.tst.sh` | Integrated into `spl-desk-reply.func.sh` and `spl-desk-post.func.sh` | Function `spl_post_timestamp` & template replacer for `{{NOW_UTC}}`, `{{TODAY_UTC}}`, `{{NOW_ISO}}`. Enforces Section 4 syntax. | Control: colloquial time rejected. Passes on valid token expansion and Section 4 times. | Small | 1 |
| **B2** | **Rule 4** | `csi-spl-orc/src/bash/run/spl-desk-live-proof-render.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-desk-live-proof-render.tst.sh` | Standalone named action `do_spl_desk_live_proof_render` (composes `_spl_served_env` and `do_check_deploy_lag`) | Synthesizes verified Markdown `**Live**` table. Requires mandatory `LIVE_CHECKED` and `LIVE_NOT_CHECKED`. Uses `merge-base --is-ancestor` for served check. | Control: omitted `LIVE_CHECKED` or `LIVE_NOT_CHECKED` refused; unlanded SHA refused; deployed commit outputs verified table. | Small | 2 |
| **B3** | **Rule 5** | `csi-spl-orc/src/bash/run/spl-desk-poll-ack.func.sh`<br>`csi-spl-orc/src/bash/run/spl-desk-poll-ack-install-cron.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-desk-poll-ack.tst.sh` | Standalone named action `do_spl_desk_poll_ack` on 1-minute cron installed in the desk owner user's crontab (the user that runs it; Rule 5 section 4 says why not `box_agent_user`). Queries `do_spl_dispatch_lease show` ro. Does NOT touch `spl-dispatch-lease*`. | Evaluates incoming `HUM-<n>` poll votes matching `^Poll: <msg-id>`. Emits immediate `**In progress**: noted.` post via `do_spl_desk_reply` and wakes topic owner. Known limit: a poll or a reply posted from another box is not seen (no ack; fails closed). | Control: non-owner vote ignored; duplicate vote ignored; owner vote immediately replied. | Medium | 3 |
| **B4** | **Rule 1** | `csi-spl-orc/src/bash/run/spl-review-go.func.sh`<br>`csi-spl-orc/src/bash/run/spl-review-go-install-cron.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-review-go.tst.sh` | Standalone named action `do_spl_review_go` on 1-minute cron installed under `env.box.box_agent_user`. Queries `do_spl_dispatch_lease show` ro. Does NOT touch `spl-dispatch-lease*`. | Evaluates cross-vendor `PASS` review lines, verifies reviewer via `$SPOOL_ROOT/<id>/lifetime/brief.md`, checks for owner-go files and lines, branch immutability, and local module tests in `ran:`. Records verified `PASS <ts> <msg_id> ... <sha>` in `automation.log` and emits `GO <sha>`. | Controls: `FAIL` escalates without GO/REJECT; same vendor refused; unassigned reviewer refused; owner-go keyword refused; remote log refused. Valid `PASS` emits `GO`. | Medium | 4 |
| **B5** | **Rule 2** | `csi-spl-orc/src/bash/run/spl-push-master.func.sh`<br>`csi-spl-orc/src/bash/run/spl-accepted-close.func.sh`<br>`csi-spl-orc/src/bash/run/spl-accepted-close-install-cron.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh` | Standalone named action `do_spl_accepted_close` on 1-minute cron installed under `env.box.box_agent_user`. Queries `do_spl_dispatch_lease show` ro. Enhances `do_spl_push_master` to append pushed range to `pushes.log`. Does NOT touch `kill-your-self-report.sh` or `spl-dispatch-lease*`. | Enhances `do_spl_push_master` to append `<iso-timestamp> <pushed_base>..<landed-sha>` to `pushes.log` upon push success. Composes `do_check_lane_served` and `do_spl_done_claim_check`. Reads `<msg_id>` from `automation.log` and re-verifies reviewer journal transcript; enforces cumulative anti-extra unreviewed commit guard across all recorded pushed ranges in `pushes.log`; verifies cherry patch-id presence, range-diff hunk parity, CI green/skipped, issue key, and served build. Emits `ACCEPTED (auto...)`. | Controls: empty commit refused; partial landing refused; unreviewed extra commit in multi-push sequence refused (tested after real 2-push sequence); journal transcript failure refused; rebase logic change refused; unreviewed row refused. Valid landing emits `ACCEPTED (auto...)`. | Medium | 5 |
| **B6** | **Rule 3** | `csi-spl-orc/src/bash/run/spl-spawn-review-notify.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-spawn-review-notify.tst.sh` | Post-spawn hook in `spl-spawn-place.func.sh:584` (`spl_spawn_place_launch`). Ordered AFTER `c002-bug-placer-brief-other-box`. | Parses reviewer brief with decorated cells (`\| a-213@sat (agy) \|`) and notifies authors across boxes using registry. | Control: decorated cell matches; malformed brief logs warning; valid brief notifies authors. | Medium | 6 |

### 6.2 Secondary Extension Rows (Post-Rules 1–6)
- **Row B7 (C1 Standby Auto-Archive)**: `csi-spl-orc/src/bash/run/spl-standby-archive.func.sh` — background daemon auto-archiving unaddressed notifications for standby seats.
- **Row B8 (C3 Cross-Box Relay Inliner)**: `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-fleet-relay.sh` — embeds local file attachments into payloads crossing between `sat` and `<box-far>`. (Enhancement to relay inlining; independent of placer brief reading).
- **Row B9 (C4 Ask Auto-Closer)**: `csi-spl-orc/src/bash/run/spl-asks-auto-close.func.sh` — marks open asks `done` ONLY upon successful outbound message of kind `result` (or verified task completion) on the matching task ID.
  - Built (SPL-9996): `do_spl_asks_auto_close`, box cron row `asks-auto-close`, every 5 minutes on every box, off until cnf `env.box.asks_auto_close.enabled`. The asked seat is who acked the ask, else the orch holder; its own box reads its outbox. The reason of the closed ask names the result's message id. An ask stays open for a note, a result that says in progress or taken or asks something back, another agent's result, a queue row, and one of several asks on a task that the result does not name by id. Test: `spl-asks-auto-close.tst.sh`.
  - The asks tick and a queued ask (SPL-9996): an ask in state `queued` is not raised and not dead-lettered. The fallback reads the book again before it acts, as the re-raise does, so an ask queued (or closed) after the tick's first read keeps its place (`spl_asks_fallback`, `spl-asks-tick.func.sh`; test `spl-asks-tick-queued.tst.sh`). At the delivery limit (`ASKS_MAX_RAISES`) an ask is closed as dead only when its last acker is not live: one held by a seat the tick knows to be live, or by an agent its own box's fresh `agent-run.tsv` shows running, stays open, gets no more reminders and raises no owner alert, and the tick's line counts it as kept (SPL-8086, `spl_asks_keep`; test `asks.tst.sh`).
  - The alert about unanswered asks (SPL-10221): people from outside read #alerts, so the line holds the count, the oldest ask's short id, sender and minutes, who is blocked and what to do, never the text of any ask. Whoever takes it reads the text with the short id; the message to the seats still holds it (`spl_asks_fallback_alert`, `spl_asks_fallback_body`; test `asks.tst.sh`).
- **Row B10 (C6 Standby Handoff Synthesizer)**: `csi-spl-orc/src/bash/run/spl-handoff-render.func.sh` — generates standby handover markdown from live queue and ask registries.

---

## 7. Invariants & Acceptance Criteria

### 7.1 System Invariants
1. **Safety First**: No automated script may execute an action if any prerequisite check yields ambiguous or non-zero return codes.
2. **Dispatcher Judgment Preserved**: Any review `FAIL` verdict, rebase conflict with modified diff hunks, unreviewed row, unreviewed extra commit in any pushed range, change in owner-go scope (spec 206 section 2.19), or docs-only review lacking test executions MUST be escalated to the dispatcher. Automation never rejects or authorizes these cases.
3. **Immutable History**: Automated `ACCEPTED` decisions must record the exact reviewed SHA, landed SHA, original review message ID, and verification receipts in `$SPOOL_ROOT/dispatch/automation.log`.
4. **No Phantom Closes**: A lane must never be issued `ACCEPTED` unless all reviewed commits from its verified `PASS` record in `automation.log` are proven present on `origin/master` (via cherry patch-id equivalence), zero unreviewed extra commits are present on the lane branch, the original review message is re-verified against the reviewer's private transcript, verified by CI (success or skipped), and actively served on dev/prd.

### 7.2 Acceptance Criteria for Build Rows
1. Every build row must deliver its named `./run` action and test in the same commit.
2. Every test must include verified red controls proving every refusal path before demonstrating the passing assertion.
3. Distribution hygiene (`do_check_dist_hygiene`) must remain 100% clean across all new files.
4. Fast pre-push lint (`do_check_pre_push_lint`) must pass with zero errors.
5. R-4.15: while a startable row waits and no hardware hold stands, a box is under its low mark for no more than 5 minutes at a time (measured as in section 4.15).
