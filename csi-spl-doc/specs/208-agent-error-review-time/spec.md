# Spec 208: Agent Error Prevention, Post-Error Process, and Review Time

Status: **v0.1 draft** (2026-12-18). Docs only; this specification builds nothing and changes no gate, workflow, or prompt.  
Epic: **SPL-2398** · Issues: **SPL-8344** (lead), **SPL-8345**, **SPL-8347** · Class: `feature` · Kind: `specs_and_docs` · Priority: `PRIO-02` · Lane: `a-358` · Placement slug: `c003-spec-agent-error-review-time`.  
Topics (HUM-10, t1, 2026-12-17):
- `a63d0a0b-6d53-49c3-8296-409008115c70` (post `97fe038a`, poll `d275ef41` answer `a0ebc79f`) — **SPL-8347** (1. Prevent Errors Before Code Is Written, Parts 1–4)
- `e2b17b80-2f13-4999-8ee8-69ee4b63121d` (post `f9d3e422`, poll `4ade06d0` answer `878600e1`) — **SPL-8345** (2. Fix the Post-Error Process, Parts 5–7)
- `efed6da3-7801-4008-8ad3-ff7f6ed79eac` (post `09e88595`, poll `42aec5b5` answer `ba999b9f`) — **SPL-8344** (3. Cut Human and Agents' Review Time, Parts 8–11)

Every `file:line` and measurement below was read on `origin/master` `a3bd56bac6ebac87275ede4d1ba3f336f501f706` (`a3bd56bac`, 2026-12-18).  
Numbering: `do_spl_numbered_id_check` (`NUMBERED_ID_CMD=next NUMBERED_ID_KIND=spec`) returned `NEXT 208`.

---

## Summary of the 11 Build Lanes

| Part | Issue | Topic | Summary | Build Lane Slug (1 small task each) |
|---|---|---|---|---|
| 1 | SPL-8347 | `a63d0a0b` | Architecture boundary checks in `do_check_pre_push` | `build-s208-p01-arch-checks-gate` |
| 2 | SPL-8347 | `a63d0a0b` | Fixed brief body template check in `do_spl_brief_header_check` | `build-s208-p02-brief-template-check` |
| 3 | SPL-8347 | `a63d0a0b` | Golden-path templates for `./run` action + test and WUI part | `build-s208-p03-golden-path-templates` |
| 4 | SPL-8347 | `a63d0a0b` | Prune global `CLAUDE.md` and memory index with line budget check | `build-s208-p04-prune-claude-md-memory` |
| 5 | SPL-8345 | `e2b17b80` | Cleanup queue for `N` notes; never hold a land | `build-s208-p05-n-notes-cleanup-queue` |
| 6 | SPL-8345 | `e2b17b80` | Circuit breaker: 2x same error in one lane -> stop + summary | `build-s208-p06-lane-circuit-breaker` |
| 7 | SPL-8345 | `e2b17b80` | Weekly top-5 `W` categories report + rule/check promotion | `build-s208-p07-weekly-w-categories` |
| 8 | SPL-8344 | `efed6da3` | Diff cap (200 code lines) in `do_check_pre_push` | `build-s208-p08-diff-cap-push-gate` |
| 9 | SPL-8344 | `efed6da3` | Fixed 5-line author summary incl. blast radius before R7 seat | `build-s208-p09-author-5line-summary` |
| 10 | SPL-8344 | `efed6da3` | Risk tiers (low / medium / high) for review and sign-off routing | `build-s208-p10-risk-tiers-routing` |
| 11 | SPL-8344 | `efed6da3` | Track reviewer false-`W` rate per vendor; tighten prompt > 15% | `build-s208-p11-reviewer-false-w-rate` |

---

## Section 1 — Prevent Errors Before Code Is Written (SPL-8347)

### 1.1 Part 1: Architecture checks in the push gate

- **Owner's words** (`a63d0a0b`, post `97fe038a`, poll `d275ef41` answer `a0ebc79f` A): *"Architecture checks in the push gate"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-iac/src/bash/run/check-pre-push.func.sh:7-55` defines the gate parts (`hygiene`, `stale-tree`, `owner-orders`, `commit-links`, `iac`, `wui-vendor`, `wui`, `wui-lang-review`, `wui-e2e`, `api`, `orc`, `orc-features`, `cnf`, `blog`, `lint-*`).
  - Clean-code limits (function line cap 75, nesting depth 4, parameter count, `SELECT *` ban, folded helpers) exist per language: `csi-spl-api/src/go/spool-hub-api/internal/cleancode/cleancode_test.go`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh` (`csi-spl-doc/doc/md/developer-guide.md:177-210`).
  - `csi-spl-orc/src/bash/tests/no-literal-paths.tst.sh` and `csi-spl-iac/src/bash/tests/no-box-path-source.tst.sh` check path layout rules (`developer-guide.md:232-234`).
- **The gap**: There is no cross-layer dependency / architecture boundary check in `do_check_pre_push`. Three candidate forbidden edges already exist on `origin/master` `a3bd56bac`: `internal/store` -> `internal/wire` (12 non-test files, e.g. `csi-spl-api/src/go/spool-hub-api/internal/store/dm_mirror.go:8`), WUI `src/utils/` -> `src/components/` (`csi-spl-wui/src/utils/msg-print-run.ts:11` imports `~/components/MessagePrint.vue`), and `csi-spl-orc/lib/` -> `src/bash/features/` (`csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh:145,239,311` source `src/bash/features/spawn-agents/lib/spool-env.inc.sh`). Scanning changed files without a shrink-only baseline would fail unrelated edits to those files.
- **Proposed rule**: Add a deterministic `arch-checks` sub-check in `do_check_pre_push` (fast tier, `PRE_PUSH_REF=review` and `master`) reading an explicit allowed/forbidden import table in `csi-spl-cnf/csi-spl/arch-boundaries.yaml` and a shrink-only baseline `csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt` (matching `no-literal-paths.baseline` in `developer-guide.md:233-234`) for Go `internal/*`, WUI `src/*`, and Bash `lib/` vs `run/` vs `features/`. Existing baseline entries are allowed only to shrink; any new violation fails.
- **Checked by code**:
  - `csi-spl-iac/src/bash/run/check-pre-push-arch.func.sh` (called from `_pp_part_hygiene` or a dedicated `arch` part in `check-pre-push.func.sh`) parses Go `import (...)` statements, WUI `import ... from` statements, and Bash `source`/`.` lines in `origin/master...HEAD` changed files against the forbidden-edge table and shrink-only baseline, exiting 1 with `ARCH-VIOLATION <file>:<line> <from> -> <to>` on any non-baselined violation.
- **Test**: `csi-spl-iac/src/bash/tests/check-pre-push-arch.tst.sh` with red controls on synthetic temp fixtures not in the baseline: (1) new Go file in `internal/store` importing `internal/hub` -> FAIL, (2) new WUI `src/utils/` file importing `src/pages/` -> FAIL, (3) valid import or baselined file -> PASS.
- **Build lane**: `build-s208-p01-arch-checks-gate` (`simple_coding`, 1 task: add boundary table + `check-pre-push-arch.func.sh` + test).

### 1.2 Part 2: Fixed brief template (inputs, outputs, edge cases, touched modules, red test)

- **Owner's words** (`a63d0a0b`, post `97fe038a`, poll `d275ef41` answer `a0ebc79f` B): *"Fixed brief template: inputs, outputs, edge cases, touched modules, red test"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-brief-header-check.func.sh:4-18` (`do_spl_brief_header_check`) checks only header metadata lines: `Issue:`, `Epic:`, `Spec:`, `Kind:`, `Topic:`, and optional `Blocker:`.
  - `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh:313-323` (`spl_spawn_q_enqueue_header`) calls `spl_brief_header_refuse` / `spl_brief_header_missing` via `SPAWN_HEADER_CHECK` (default `warn`, `refuse`, or `off`).
- **The gap**: `do_spl_brief_header_check` never checks whether a coding brief defines its contract before code is written: `Inputs:`, `Outputs:`, `Edge cases:`, `Touched modules:`, and `Red test:`. Missing edge cases or missing red-test names cause rework in R7.
- **Proposed rule**: Extend `do_spl_brief_header_check` for coding kinds (`simple_coding`, `complex_coding`, `tests`) so that a `SPAWN_PLACE` brief must include non-empty sections or fields for `Inputs`, `Outputs`, `Edge cases`, `Touched modules`, and `Red test` (exempting `specs_and_docs`, `i18n`, `orchestration`, and `-reviewer` / `-review` briefs). Set `SPAWN_HEADER_CHECK=refuse` for coding briefs once existing queue briefs conform.
- **Checked by code**:
  - `spl_brief_header_refuse` in `csi-spl-orc/src/bash/run/spl-brief-header-check.func.sh` checks `Kind:` against coding kinds and verifies the 5 required section headings/keys (`Inputs`, `Outputs`, `Edge cases`, `Touched modules`, `Red test`) are present and non-empty (not `TBD`/`none` without justification), returning rc 1 with `FATAL brief <path> missing contract sections: ...`.
- **Test**: `csi-spl-orc/src/bash/tests/spl-brief-header-check.tst.sh` (add cases for coding brief missing `Red test` or `Edge cases` -> FAIL; `specs_and_docs` brief without them -> PASS; complete coding brief -> PASS).
- **Build lane**: `build-s208-p02-brief-template-check` (`simple_coding`, 1 task: extend `spl-brief-header-check.func.sh` + update brief template docs + test).
- **Built** (SPL-9259, lane c-678, on `origin/master` `0a8b1d797`; Refs: SPL-8347): `spl_brief_contract_gate` / `spl_brief_contract_missing` in `csi-spl-orc/src/bash/run/spl-brief-header-check.func.sh`, called by `do_spl_brief_header_check` and by `spl_spawn_q_enqueue_header` (`spl-spawn-enqueue.func.sh`) for a NEW row only; the placer never reads it. The five fields are a `## <Field>` section or a `<Field>: <text>` line; empty, `TBD`, a `<placeholder>` or a bare `none` is missing, `none (<why>)` is not. Its own cnf switch `env.box.brief_contract` (`mode: warn`, `kinds: [simple_coding, complex_coding, tests]`, `exempt_slugs` for the briefs code writes: review, R7 and panel seats, landers, takeovers, resumes, rebases, alert, supply and fill rows); `refuse` is the dispatch holder's later switch, `BRIEF_CONTRACT_CHECK` overrides it for one run. Template: `csi-spl-orc/src/bash/run/assets/spl-brief-header-check/coding-brief-template.md`, described in `csi-spl-doc/specs/193-skills-per-agent-kind/orchestration-actions.md` section 3.2. Live queue on 2026-12-24 (`BRIEF_HEADER_QUEUE=1`): `rows=109 would_refuse=0 no_brief=0 ok=109 no_contract=59`. Tests: `spl-brief-header-check.tst.sh` cases 11-15 and `spl-brief-contract-placed.tst.sh` (a queued row without the fields is placed, an auto lander row is queued and placed); on `origin/master` `0a8b1d797` 38 and 1 FAIL, on the lane head ALL PASS. Not done here: the `/spawn-an-agent` prompt (Qto doc `f9c81c09`, admin-only) does not point to the template yet; the dispatch holder applies that edit.

### 1.3 Part 3: Golden-path templates for a `./run` action + test, and a WUI part

- **Owner's words** (`a63d0a0b`, post `97fe038a`, poll `d275ef41` answer `a0ebc79f` C): *"Golden-path templates for a ./run action + test, and a WUI part"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-doc/doc/md/developer-guide.md:270-325` describes `./run` action conventions (`do_<verb>_<noun>`, `@description`, `@param`, `@example`, `set -uo pipefail`), and lines `446-485` describe WUI i18n and unit-test conventions.
  - No `csi-spl-orc/src/bash/features/spawn-agents/assets/templates/` or `csi-spl-doc/doc/templates/` directory exists (`ls csi-spl-orc/src/bash/run/*template* csi-spl-doc/doc/md/*template*` -> no such file or directory). Agents copy arbitrary existing files, often copying legacy patterns or baseline exceptions.
- **The gap**: There is no single canonical, gate-clean golden-path template for (a) a `./run` action (`*.func.sh`) + its hermetic `*.tst.sh` test, and (b) a WUI component/composable + its unit test (`*.test.mjs`) + i18n keys.
- **Proposed rule**: Maintain canonical golden-path starter templates under `csi-spl-doc/doc/templates/`:
  1. `run-action.func.sh.tmpl` + `run-action.tst.sh.tmpl` (compliant with `action-header-tags.tst.sh`, `param-required.tst.sh`, `bash-cleancode.tst.sh`, `SPOOL_TEST=1`, `mktemp -d`, no literal box paths).
  2. `wui-component.vue.tmpl` + `wui-component.test.mjs.tmpl` (compliant with `cleancode.test.mjs`, `i18n-no-raw-text.test.mjs`, `font-size.test.mjs`, `focus-tokens.test.mjs`).
- **Checked by code**:
  - A new test `csi-spl-iac/src/bash/tests/golden-templates.tst.sh` instantiates the `./run` template in a `mktemp -d` and runs `bash-cleancode`, `action-header-tags`, and `param-required` against it; and `csi-spl-wui/tests/unit/golden-templates.test.mjs` validates the WUI template against `cleancode` and `i18n-no-raw-text` rules so templates can never rot.
- **Test**: `golden-templates.tst.sh` and `golden-templates.test.mjs` (both with red control: introduce a raw string or missing `@description` in a temp copy -> FAIL).
- **Built** (SPL-9261): the four templates in `csi-spl-doc/doc/templates/`, `csi-spl-iac/src/bash/tests/golden-templates.tst.sh` and `csi-spl-wui/tests/unit/golden-templates.test.mjs`. Both tests fill the templates in with the commands in the template's own header, in a temp copy of the tree, and run the real gate files there (also `font-size` and `focus-tokens`); developer guide 2.4.5 points to the templates.
- **Build lane**: `build-s208-p03-golden-path-templates` (`simple_coding`, 1 task: add templates + both self-validating tests).

### 1.4 Part 4: Prune global `CLAUDE.md` and the memory index

- **Owner's words** (`a63d0a0b`, post `97fe038a`, poll `d275ef41` answer `a0ebc79f` D): *"Prune global CLAUDE.md and the memory index"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - The global `CLAUDE.md` fragments live in `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/*.md` (11 files, `376` lines total; `20-spawn-an-agent.md` alone is `108` lines).
  - `csi-spl-orc/src/bash/features/spool-install/steps/y18-grok-memory.sh` and `y20-agy-memory.sh` (`install.sh:93-108`) link/render the Claude `MEMORY.md` index into Grok and Agy rules.
- **The gap**: Global `CLAUDE.md` and `MEMORY.md` accumulate prose rules and historical incidents, consuming context tokens on every turn across every agent without a size ceiling or stale-entry pruning check.
- **Proposed rule**:
  1. Prune `spool-install/assets/claude/claude-md/*.md` to concise imperative rules + pointers (target ceiling `<= 250` total lines across all fragments) and prune `MEMORY.md` index to active pointers (`<= 120` lines).
  2. Enforce a deterministic line-count ceiling in `csi-spl-orc/src/bash/features/spool-install/tests/test-claude-md-budget.sh`, which also holds the memory-index line and broken-link check. Because `MEMORY.md` is a per-user file under `$HOME/.claude/projects/.../memory/MEMORY.md` (not tracked in git), the test reads `CLAUDE_MEMORY_FILE` (a fixture file in hermetic CI runs, or the active `MEMORY.md` locally).
- **Checked by code**:
  - `test-claude-md-budget.sh` counts lines of `assets/claude/claude-md/*.md` against cnf `env.box.prompt_budgets.claude_md_max_lines` (250; `CLAUDE_MD_MAX_LINES` in the environment overrides it) and fails if exceeded; when `CLAUDE_MEMORY_FILE` is set, checks that file's line count (`<= 120`) and that every linked `csi-spl-doc/` path exists on the tree.
- **Test**: `csi-spl-orc/src/bash/features/spool-install/tests/test-claude-md-budget.sh` (red control: exceeding 250 lines fails).
- **Build lane**: `build-s208-p04-prune-claude-md-memory` (`specs_and_docs`, 1 task: prune fragments + add budget test).
- **Built** (SPL-9260, Refs: SPL-8347):
  - The fragments went from 455 lines (31195 bytes, 12 files; `29-rebase-every-5-min.md` came after this spec and is unchanged) to 217 lines (26769 bytes). Only sentences that carry no order went (history, dates, message ids, reasons, code names); each order keeps its old words. The line count fell more than the size because each rule now stands on one line. `claude-md-today.fixture.md` is re-pinned (486 to 248 lines).
  - The limits are cnf: `env.box.prompt_budgets.claude_md_max_lines` (250) and `memory_index_max_lines` (120) in `csi-spl-cnf/csi-spl/all.env.yaml`, rendered into `dev.env.json` and `prd.env.json`.
  - `test-claude-md-budget.sh` (run by `csi-spl-orc/src/bash/tests/spool-install-claude-md-budget.tst.sh`) checks both limits and the `csi-spl-doc/` links of the memory index, with red controls: a text over the limit, no fragment, no cnf key, no cnf file, a broken link.
  - `MEMORY.md` is a private file outside git; this change does not touch it.

---

## Section 2 — Fix the Post-Error Process (SPL-8345)

### 2.1 Part 5: Cleanup queue for `N` notes; they never hold a land

- **Owner's words** (`e2b17b80`, post `f9d3e422`, poll `4ade06d0` answer `878600e1` A): *"Cleanup queue for N notes; they never hold a land"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-review-go.func.sh:18-21,1150-1161` parses `W<n>` findings in the `read:` part of an R7 `PASS` line and holds GO (rc 13) when a `W<n>` is open; `N<n>` notes are non-blocking in `review-go`, but there is no structured extraction or follow-up queue for `N<n>` notes.
  - Because `N` notes have no queue, reviewers either escalate `N` notes into `W` findings (holding the land) or `N` notes are forgotten permanently.
- **The gap**: No code extracts `N<n>` notes from R7 review messages into a persistent cleanup queue, so authors/dispatchers either lose them or block lands over non-blocking cleanups.
- **Proposed rule**:
  1. `N<n>` notes **never** hold GO or landing (`do_spl_review_go` only blocks on `W<n>`, never `N<n>`).
  2. When `do_spl_review_go` processes a `PASS` review message containing `N<n>` items in `read:`, it appends each `N<n>` note (task, reviewer, sha, note text, timestamp) to `$SPOOL_ROOT/dispatch/n-notes-queue.tsv` (or a hub cleanup queue) via a dedicated helper `do_spl_n_notes_queue` (`add|list|take|done`).
  3. Cleanup lanes batch-drain open `N` notes asynchronously without blocking the original author's land.
- **Checked by code**:
  - `spl-review-go.func.sh` explicitly asserts `N<n>` never triggers rc 13, and invokes `spl_n_notes_enqueue` on `PASS` lines with `N<n>` notes.
  - `do_spl_n_notes_queue` manages the TSV queue under `flock`.
- **Test**: `csi-spl-orc/src/bash/tests/spl-n-notes-queue.tst.sh` + case in `spl-review-go.tst.sh` proving `PASS` with open `N1, N2` still sends `GO` (rc 0) and records `N1, N2` in `n-notes-queue.tsv`.
- **Build lane**: `build-s208-p05-n-notes-cleanup-queue` (`simple_coding`, 1 task: `spl-n-notes-queue.func.sh` + `spl-review-go.func.sh` hook + tests).
- **Built** (SPL-8345, lane c-747): `cd csi-spl-orc && N_NOTES_CMD=<add|list|take|done> ./run -a do_spl_n_notes_queue` (`csi-spl-orc/src/bash/run/spl-n-notes-queue.func.sh`).
  - The queue is `$SPOOL_ROOT/dispatch/n-notes-queue.tsv`, every change under `flock` on `n-notes-queue.lock`; one row a note: `id state ts task reviewer sha ref taker text`, `id` = `<sha:0:12>-N<n>`, `state` = `open|taken|done`.
  - `add` keeps a note already queued (same `id`), so a re-checked message adds nothing twice. `list` shows `N_NOTES_STATE` (default `open`, `all` = every row). `take` moves the oldest open row (or `N_NOTES_ID`) to `taken` by `N_NOTES_BY`. `done` moves `N_NOTES_ID` to `done`.
  - `do_spl_review_go` calls `spl_n_notes_enqueue` once the reviewer is placed and of another vendor. It reads an `N<n>` where it reads a `W<n>` (a ref list at a clause start; `N1-N3` is N1 N2 N3) and skips a note its clause marks closed, folded, fixed or resolved. The note's text is its clause. It always returns 0: a queue it cannot write is a WARN, never a hold. A dry run prints `PLAN N-NOTE` lines.

### 2.2 Part 6: Circuit breaker: same error 2 times in one lane, stop and post a failure summary

- **Owner's words** (`e2b17b80`, post `f9d3e422`, poll `4ade06d0` answer `878600e1` B): *"Circuit breaker: same error 2 times in one lane, stop and post you a failure summary"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-lane-mix.func.sh:124,450-451` implements `LANE_MIX_TRIES_MAX=2` across *separate* lane spawns on the same `task_id` (switching vendor after 2 failed lanes in `attempts.tsv` via `spl-lane-mix-journal.func.sh:33-55`).
  - `csi-spl-iac/src/bash/run/check-pre-push.func.sh` logs `PART <part> FAIL ...` to `~/.cache/csi-spl/pre-push.log` with `lane=<AGENT_ID>`.
- **The gap**: Inside a *single* running lane, an agent can hit the same gate failure or test failure 3, 5, or 10 times in a loop, burning tokens and gate slots without stopping or escalating. `LANE_MIX_TRIES_MAX=2` only triggers *after* a lane exits and fails.
- **Proposed rule**:
  1. Track consecutive identical failure signatures per lane (`<agent_id>:<part>:<failing-test-or-lint>`) in `$SPOOL_ROOT/<agent_id>/circuit-breaker.tsv` (or gate log state).
  2. On the **2nd consecutive identical failure** in the same lane (`count >= 2`), the gate/wrapper returns exit code `42` (`CIRCUIT-BREAKER-TRIPPED`), writes a structured failure summary (`agent`, `task`, `part`, `signature`, `last 20 log lines`), and posts a `blocker` message to the owner's discussion (`ask_topic` / `Topic:` from the brief, via the dispatch holder / `--to orchestrator` for routing) so the lane stops and posts the owner a failure summary instead of retrying blindly.
- **Checked by code**:
  - `csi-spl-orc/src/bash/run/spl-circuit-breaker.func.sh` (called by `do_check_pre_push` on `PART ... FAIL` when `AGENT_ID` is set, or by `do_spl_review_ready`) records `(lane, sha_or_tree_unchanged_fix, signature)` and trips at `count >= 2`, resetting on `PASS` or when the failing signature changes.
- **Test**: `csi-spl-orc/src/bash/tests/spl-circuit-breaker.tst.sh` (red control: 1st fail -> rc 1, 2nd identical fail -> rc 42 + summary message written to mock spool; different signature resets count).
- **Build lane**: `build-s208-p06-lane-circuit-breaker` (`simple_coding`, 1 task: `spl-circuit-breaker.func.sh` + gate hook + test).
- **Built** (SPL-9253, lane c-640): `csi-spl-orc/src/bash/run/spl-circuit-breaker.func.sh`, sourced by `do_check_pre_push` (`_pp_cb_load`, `_pp_cb_setup`, `_pp_cb_end`; `_pp_verdict` hands each FAIL to `_pp_cb_note`).
  - On for a lane only: `AGENT_ID`, or `SPL_CB_AGENT` that the push worker (`_spl_push_master_pregate_run`) passes, since it unsets `AGENT_ID` (SPL-1583), and only with a `$SPOOL_ROOT/<id>` dir. No lane (a person pushing), or a gate nested in a part of another (`SPL_CB_NESTED`): nothing changes.
  - Counted: a FAIL that is the lane's own break: trunk green (`trunk=<sha>-green`), trunk red with NEW items (`new=`), or an unparseable red. Never counted, and never a reset: a part timeout (`timed-out-not-compared`), `SLOT-BUSY`, `RUN-BUDGET`, `INTERRUPTED`, a missing tool, rc 127 (a pre-existing `WARN` is no FAIL: the gate passes and resets).
  - Counted on its own (SPL-8278): `INCONCLUSIVE`, test files killed on their per-test cap which trunk finished. The signature is `<agent>:<part>:timeout:<files>`, one count per part. The 1st and 2nd keep rc 1; the 3rd with the same files, no passed gate between, stops the lane the same way (rc 42, the summary file, one blocker). Its summary says it is a timeout and not a proven break, and gives the cap, trunk's time and the load of the last 3 runs in place of the log lines. Other killed files start at 1 again. An `INCONCLUSIVE` neither raises nor clears the count of real failures, nor the other way round; a gate PASS or `CB_CMD=reset` clears both, `CB_CMD=show` shows both. In `circuit-breaker.tsv` such a row has two more columns, `timeout` and its runs; a file without them reads as before. When both are due, the one message holds both.
  - The signature is `<agent>:<part>:<failing>` (the verdict line's `failing=` names), one per counted part, joined by `;`, in `$SPOOL_ROOT/<id>/circuit-breaker.tsv`. The 1st failure keeps rc 1. The 2nd identical one in a row returns 42, prints `CIRCUIT-BREAKER-TRIPPED (rc 42) ... STOP retrying`, writes `circuit-breaker.summary.md` (agent, task, issue, topic, part, signature, the part's last 20 output lines, the whole text through `spool_redact.py`; no redaction = no log lines) and sends it ONCE, kind `blocker`, to the dispatch holder (role seat 3 in its vendor's letter, `spl_role_seat 3`, which `spool-send.sh` resolves to the dispatch lease holder), who posts it to the owner in the brief's topic. The state is read and written under a `flock` on the lane's dir; a state that cannot be read or written is a `WARN` and that run is not counted. A gate PASS or another signature resets. `CB_AGENT=<id> CB_CMD=show|reset ./run -a do_spl_circuit_breaker` reads or clears it. The seed's DEPLOY-GATE (f) says rc 42 = stop retrying.
  - Who sends: `spool-send.sh` takes a message only from the lane's own window (SPL-7850). A gate run there sends at once. The detached push worker cannot: it keeps the summary (`sent` 0), the gate's line says so and names the file, and the lane's next `PUSH_CMD=status ./run -a do_spl_push_master` sends it, once. A 36-character uuid on the brief's `Task:` line goes as `dispatch-<first 8>`.
  - Spec 211: the breaker is a second trigger into `escalate_human`, beside `max_retries` (which stays for failures that differ; holder c-003, msg 3b23c393). Gap: the delivery graph (`graph.py`, `AGENTS_WORKFLOW.md`) has no edge `same failure twice -> escalate_human` while `ci_retries < max_retries`; the holder files it as its own follow-up.
  - Test: `csi-spl-orc/src/bash/tests/spl-circuit-breaker.tst.sh`.

### 2.3 Part 7: Weekly top 5 `W` categories, each turned into a check or a brief rule

- **Owner's words** (`e2b17b80`, post `f9d3e422`, poll `4ade06d0` answer `878600e1` C): *"Weekly top 5 W categories, each turned into a check or a brief rule"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/report-delivery-throughput.func.sh` computes weekly delivery-throughput metrics (`SINCE..UNTIL`, reading `$SPOOL_ROOT/*/outbox`, `automation.log`, `pre-push.log`).
  - `csi-spl-iac/src/bash/run/report-ci-gate.func.sh` reports per-job CI failure counts.
  - Neither report parses `W<n>` findings from R7 `FAIL` / `PASS` messages to categorize recurring review defects.
- **The gap**: Recurring `W` findings (e.g., missing red control, unpinned path, missing `Docs: none`, wrong identity, stale test) are fixed ad-hoc lane by lane without weekly aggregation into automated checks or brief rules.
- **Proposed rule**:
  1. Add `do_spl_report_w_categories` (reading `$SPOOL_ROOT/*/outbox` / `dispatch` review messages over `SINCE..UNTIL`, default 7 days), classifying each `W<n>` finding into canonical categories via a deterministic keyword/pattern table (`csi-spl-cnf/csi-spl/w-categories.yaml`, plus `other` bucket), and printing the **Top 5 `W` categories** with counts, sample message IDs, and current enforcement status (`gate` | `brief-rule` | `none`).
  2. Wire it into the weekly report (`report-delivery-throughput.func.sh` or weekly ops summary) so each top-5 `none` category spawns one `simple_coding` check/rule task.
- **Checked by code**:
  - `csi-spl-orc/src/bash/run/spl-report-w-categories.func.sh` parses `review: ... FAIL|PASS` messages, extracts `W<n>` clauses, matches against `w-categories.yaml`, and outputs the ranked top-5 table (never inventing categories; unmatched items go to `uncategorized` for review).
- **Test**: `csi-spl-orc/src/bash/tests/spl-report-w-categories.tst.sh` using fixture outbox JSON messages with known `W1..W5` findings -> asserts exact top-5 counts and ranking.
- **Build lane**: `build-s208-p07-weekly-w-categories` (`simple_coding`, 1 task: `w-categories.yaml` + `spl-report-w-categories.func.sh` + test).
- **Built** (SPL-9254, lane c-369): `cd csi-spl-orc && ./run -a do_spl_report_w_categories` (`csi-spl-orc/src/bash/run/spl-report-w-categories.func.sh`, parser `spl-report-w-categories.py`, table `csi-spl-cnf/csi-spl/w-categories.yaml`); `do_report_delivery_throughput` ends with it. It queues nothing: each top-5 category with `none` prints one ready-to-queue task text. How it counts: [delivery-throughput-report.md](../../doc/md/delivery-throughput-report.md) section 6.

---

## Section 3 — Cut Human and Agents' Review Time (SPL-8344)

### 3.1 Part 8: Diff cap (~200 lines per lane), checked in the push gate

- **Owner's words** (`efed6da3`, post `09e88595`, poll `42aec5b5` answer `ba999b9f` A): *"Diff cap ~200 lines per lane, checked in the push gate"*.
- **Empirical measurement on `origin/master`** (`a3bd56bac`, last `200` commits):
  - All files (`git log -n 200 --shortstat origin/master`): `n = 200`, `min = 1`, `median = 103.5` changed lines (`insertions + deletions`), `p90 = 371`, `p95 = 525`, `max = 1459`; `> 200`: `56 / 200` (`28.0%`); `> 300`: `32 / 200` (`16.0%`); `> 400`: `18 / 200` (`9.0%`).
  - With cap exclusions applied (`*.tfvars`, `*.lock`, `pnpm-lock.yaml`, `go.sum`, `csi-spl-wui/i18n/locales/*.json`, `csi-spl-doc/specs/**`, `*.svg`): `n = 200`, `min = 0`, `median = 97.0`, `p90 = 369`, `p95 = 525`, `max = 1377`, `> 200`: `51 / 200` (`25.5%`); non-zero commits only (`n = 196`): `median = 106.0`, `p90 = 369`, `> 200`: `51 / 196` (`26.0%`).
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-iac/src/bash/run/check-pre-push.func.sh` has no diff-size check. Lanes routinely push 400–1400 line diffs, slowing down both agent R7 review and human review.
- **The gap**: Nothing in `do_check_pre_push` measures or caps the changed-line count of `origin/master...HEAD`.
- **Proposed rule**:
  1. Matching the owner's `"Diff cap ~200 lines per lane"` and the measured median (`97.0` excluded / `103.5` total), set the default **code diff cap** to `200` changed lines (`insertions + deletions`, configurable via `env.prepush.diff_cap_lines: 200` in `csi-spl-cnf/csi-spl/all.env.yaml`), excluding generated/data/doc-spec files (`*.tfvars`, `*.lock`, `pnpm-lock.yaml`, `go.sum`, `csi-spl-wui/i18n/locales/*.json`, `csi-spl-doc/specs/**`, `*.svg`).
  2. Checked in `do_check_pre_push` (`PRE_PUSH_REF=review` and `master`, inside `_pp_part_hygiene` or `diff-cap` part). Exceeding the cap is `FAIL` unless the commit carries an explicit `Diff-cap-waiver: <owner msg uuid>` trailer (or `PRE_PUSH_DIFF_CAP_WAIVER=<uuid>` verified against the owner message, matching the `Owner-go:` pattern).
- **Checked by code**:
  - `git -C "$tree" diff --numstat "$base...HEAD"` filtered by the exclusion globs; sum `added + deleted` (binary `-` lines skipped or counted as 0); compare against `diff_cap_lines` (`200`).
- **Test**: `csi-spl-iac/src/bash/tests/check-pre-push-diff-cap.tst.sh` (red control: 210-line `.sh`/`.go` diff without waiver -> FAIL; 260-line `csi-spl-doc/specs/` or `i18n/locales/*.json` diff -> PASS; 180-line code diff -> PASS).
- **Build lane**: `build-s208-p08-diff-cap-push-gate` (`simple_coding`, 1 task: cnf key + `check-pre-push-diff-cap` check + test).
- **Built, part a** (SPL-9256, lane c-118; a rewrite after two review FAILs of lanes c-363/c-398): the part `diff-cap`, `csi-spl-iac/src/bash/run/check-pre-push-diff-cap.func.sh`, right after `arch` on every tier, in a review push and in `do_spl_review_ready`; alone: `cd csi-spl-iac && ./run -a do_check_pre_push_diff_cap`. The limit is `env.prepush.diff_cap_lines: 0` (off) until part b (the owner's waiver and the switch to 200).
  - The limit is read from the push base's cnf, never from the push; no key or 0 = off, PASS with no counting; a value that is not a whole number refuses.
  - Not counted: exactly the list of rule 1 above. Tests, docs outside `csi-spl-doc/specs/` and the rendered `<env>.env.json` count.
  - Over the limit, a push passes only when every commit is a clean revert (exactly the inverse patch of a commit it descends from) or is, as the same patch, on an `origin/review/*` branch that gives the pass: its merge-base with the base has no limit in its cnf (it predates the limit), or it holds no merge, its own merge-base..head is within that limit, and the push carries the WHOLE branch (each of its commits is under HEAD or, as the same patch, in the push or on the base). A part of a branch never gets the pass; that was the hole of both FAILs (a +500 and its revert on one branch, then the +500 alone; +150 +150 -200, then the first two alone).
  - Two branches of 150, each landed whole in one push, pass (a land train); two jobs of 150 stacked on one branch are one branch of 300 and do not.
  - Left open, by the rule: a branch started on purpose from a commit before the limit gives the pass with no size check; and a job split by its author over several review branches of under 200 each passes as a train. The GO, not this part, reads whether each was reviewed.
  - The pass over 1159 `origin/review/*` branches takes 1.2 to 3.0 s, fetch included (2026-12-25, c7df99c54a; a 523- and a 626-line push, n=3 each; a rebased 3-commit branch 1.1 to 1.6 s); a push within the limit does not run it.
  - Measured again on c7df99c54a (2026-12-25, last 200 non-merge commits, same exclusions, per commit): median 115, p90 760, p95 1396, max 5218, over 200: 74 / 200 (37.0%).
- **Built, part b** (SPL-9256, lane c-550): the owner's waiver, and the switch `env.prepush.diff_cap_lines: 200`.
  - Over the limit and with no pass, a push goes through with `Diff-cap-waiver: <full message uuid>` (or `PRE_PUSH_DIFF_CAP_WAIVER`). The message must be on the prd hub (`do_spl_db_query`, read-only), be neither a copy nor revoked, be sent by exactly the human in `env.prepush.diff_cap_waiver_from`, and say "diff cap" and an issue key of the push's commit subjects. The key is read from the push base's cnf, so a push cannot name its own; none or a malformed one = nobody can waive. A denial ("no diff cap", "the diff cap stays") and a hub that cannot be read refuse.
  - A waiver in a commit of a review branch counts for its lander: a branch over the limit with a valid waiver gives the pass, still only when the push carries the whole branch.
  - The switch holds no work that was open: a review branch whose merge-base predates the limit gives the pass.
  - Left open, by the rule: a waiver names an issue, not a size or a sha, so it covers every commit of the push that carries its trailer, and a later push of the same issue may name it again.
- **Changed: a bigger change may land on a green CI run** (SPL-9600, lane c-158). Owner HUM-10, t1 3830d600, msg `ec549b7f-0b26-4fe1-ab32-eea3e18ea2db` (2026-12-26): *"We need to modify the rule to allow bigger changes, if the tests pass and if the CICD is green"*. There is no upper limit; the reviews and the waiver stay as they are, and at or under the limit nothing changes and GitHub is not asked.
  - A review push over the limit is a WARN: CI cannot run before the branch is there. Any other push over it (`PRE_PUSH_REF` master or other) needs a revert, a whole review branch, the waiver or the CI run.
  - The CI run: the newest finished `10_ci-quality.yml` run whose head is the pushed head, or a head of a review branch that holds exactly the push's commits, as the same patches, on another base. A rebase alone needs no new run, also when the rebased branch was pushed again; one more commit does. The runs are ordered by the start of their newest attempt.
  - It counts only when it is green and ran every whole test set of the parts the push touches (`ci-doc-only.sh`, merge-base..HEAD). A skipped set and a mapped one (a run with `express_base`) refuse. The verdict of each set is read by the rule of `do_spl_review_line_check`.
  - Refused, with the reason and the command that starts a run: no run, one still going, red, cancelled, on other commits, a skipped set, GitHub not reached.
  - A review run's whole-tree pass record no longer stands for a land: a docs-only change has the same parts on both, so the land would have skipped this check.
  - **The author's self-check starts that run** (SPL-9672, lane c-780). SPL-8871 (436 lines) was refused at the land on 2026-12-26, 16:46:56Z, and its run started only then; workflow 10 takes about 29 min (median, n=45). `do_spl_review_ready` runs before READY, so after its PASS it asks this part, as the land does, about the whole change, never only a re-review's fix. When the part refuses for want of a green run, it starts one run on the `review/` branch that origin has at HEAD, never with `express_base`.
    - None is started when the part passes the change (a revert, a review branch, the waiver, a green run), when a run on it is queued or running, when no `review/` branch is at HEAD, or when GitHub or origin is not reached. A newest finished run that is red or cancelled does start one, since the land would refuse on it.
    - The line `review-ready: CI: ...`, also in the self-check's `read:`, names the run or the reason and the command to type. The verdict never changes; every GitHub call has a time limit. At or under the limit, and with `REVIEW_READY_PLAN=1`, GitHub is not asked.
    - The switch: `REVIEW_READY_CI=on|off`, else cnf `env.box.review_standing.ready_starts_ci` (on when absent).
    - Left open: a run still going is not read for its parts, so one started with `express_base` holds back the full run; the land gate still refuses a run that skipped a needed set.
  - Left open, by the rule: a push that edits workflow 10 or the test files is judged by the run of its own edit; the review reads that. A land train with a change over the limit does not pass on that change's run, since the push holds more than its commits: land it alone.

### 3.2 Part 9: Fixed 5-line author summary incl. blast radius, checked before the R7 seat

- **Owner's words** (`efed6da3`, post `09e88595`, poll `42aec5b5` answer `ba999b9f` B): *"Fixed 5-line author summary incl. blast radius, checked before the R7 seat"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-review-ready.func.sh:30-31` outputs `self-check: <sha> PASS|FAIL ran: ... | read: ... | log: ...`.
  - `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh` queues an R7 seat when the author sends `READY`, without checking whether the author provided a structured 5-line summary.
- **The gap**: Reviewers spend turns re-discovering what changed, why, what the blast radius is, and what proof ran, because author `READY` reports vary freely in format.
- **Proposed rule**:
  1. Every author `READY` report (and `do_spl_review_ready` output) must include a fixed 5-line `Author-Summary:` block:
     - `1. What changed:` (files/symbols, 1 line)
     - `2. Why:` (issue + root cause / goal, 1 line)
     - `3. Blast radius:` (affected modules, tenants, or `docs-only`, 1 line)
     - `4. Proof:` (exact test/command + verdict, 1 line)
     - `5. Risk tier:` (`low` | `medium` | `high`, 1 line — spec addition beyond the owner's 4 items, tied to Part 10)
  2. Checked deterministically before placing the R7 seat (`do_spl_spawn_enqueue` when `SPAWN_PLACE` is a `-reviewer` / `-r7` slug and `REVIEW_SUMMARY_FILE` / message body is provided, or via `do_spl_author_summary_check`). Missing or malformed lines refuse the R7 placement with `FATAL missing 5-line author summary`.
- **Checked by code**:
  - `csi-spl-orc/src/bash/run/spl-author-summary-check.func.sh` validates the 5 numbered/labelled lines exist, are non-empty, and `5. Risk tier:` is one of `low|medium|high` matching the diff's tier.
- **Test**: `csi-spl-orc/src/bash/tests/spl-author-summary-check.tst.sh` (red control: missing `3. Blast radius:` -> FAIL; invalid risk tier -> FAIL; valid 5-line block -> PASS).
- **Build lane**: `build-s208-p09-author-5line-summary` (`simple_coding`, 1 task: `spl-author-summary-check.func.sh` + enqueue/review-ready integration + test).
- **Built** (SPL-9262, lane c-697): `cd csi-spl-orc && AUTHOR_SUMMARY_FILE=<file> ./run -a do_spl_author_summary_check` (`csi-spl-orc/src/bash/run/spl-author-summary-check.func.sh`). The author writes lines 2, 3 and 5 into `REVIEW_READY_SUMMARY` (default `$SPOOL_ROOT/<id>/lifetime/author-summary.md`); `do_spl_review_ready` fills line 1 (the touched files) and line 4 (its own self-check and verdict) when left out, checks the block before it runs anything (rc 2, no READY, the block to fill printed), and prints the block after the `self-check:` line for READY; on a re-review both lines and the tier are of the whole change, not of the fix alone. The block is one, unquoted, its lines `1.` to `5.` in order directly under `Author-Summary:`; a second block, a `<...>` anywhere in a value or a word after the tier is refused. `do_spl_spawn_enqueue` refuses a `-reviewer` / `-r7` seat whose brief has a bad block, or none while its `Author:` line names a `READY msg <id>` and its `Head:` sha already carries this check, naming the missing lines; no author READY (a post-land docs seat, a plan review), or a READY sent before part 9, needs no block. The tier is cross-checked with part 10's `spl_risk_tier` once that file is on the tree (a classifier that cannot read the change FAILs); until then the OK line says it was not cross-checked. The R7 brief template (`run/assets/spl-review-split/r7-brief-template.md`) carries the block. Test: `csi-spl-orc/src/bash/tests/spl-author-summary-check.tst.sh`.

### 3.3 Part 10: Risk tiers (low / medium / high) and path globs from the real tree

- **Owner's words** (`efed6da3`, post `09e88595`, poll `42aec5b5` answer `ba999b9f` C): *"Risk tiers: docs/tests land on CI green + agent review; auth, billing, schema, infra keep a full R7 + your sign-off"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-review-standing.func.sh:241-244` already defines a single high-risk regex `REVIEW_HIGH_RISK_RX`:
    `^csi-spl-rdb/|^csi-spl-api/src/go/spool-hub-api/internal/(store|auth)/|spl-push-master|spl-land-|lane-rebase-tick|land-train`
  - When `pair_high_risk: true` (`csi-spl-cnf/csi-spl/all.env.yaml:1943`), high-risk changes get two parallel R7 reviewers.
  - There is no `low` / `medium` / `high` tier classification that differentiates docs/tests from general code and from auth/billing/schema/infra.
- **The gap**: Low-risk docs/test changes wait on the same review/sign-off path as general code, while `REVIEW_HIGH_RISK_RX` does not yet cover `billing`, `payments`, `rbac`, `key*`, or `csi-spl-iac/src/terraform/` infra paths.
- **Proposed rule — Risk Tiers (path globs from the real tree `a3bd56bac`)**:
  - **Tier `high`** (any touched file matches -> **full R7 (pair if enabled)**, the owner's sign-off only at serious availability risk (SPL-9655, below) — strictly the 4 areas named by the owner: auth, billing, schema, infra):
    - Schema / DB: `csi-spl-rdb/**`
    - Auth / RBAC / Keys / Crypto: `csi-spl-api/src/go/spool-hub-api/internal/auth/**`, `internal/rbac/**`, `internal/enc/**`, `internal/sign/**`, `internal/key*/**`, `internal/lockkey/**`, `internal/vendorkey/**`, `internal/secretfile/**`
    - Billing / Payments: `csi-spl-api/src/go/spool-hub-api/internal/billing/**`, `internal/payments/**`
    - Infra / Terraform / CI / Deploy: `csi-spl-iac/src/terraform/**`, `.github/workflows/**`, `csi-spl-cnf/csi-spl/**`
  - **Tier `low`** (ALL touched files match -> **CI green + single agent review PASS, no human sign-off**):
    - Docs & specs: `csi-spl-doc/**`, `*.md`
    - Tests & fixtures only: `**/tests/**`, `**/*_test.go`, `**/*.tst.sh`, `**/*.test.mjs`, `**/testdata/**`, `**/fixtures/**`
  - **Tier `medium`** (everything else not `high` and not `low`-only -> **cross-vendor R7 PASS + `do_spl_review_go` automated GO**; paths matching `internal/store/**`, `internal/hub/**`, or `csi-spl-orc/src/bash/**` / `csi-spl-iac/src/bash/**` for `spl-push-master|spl-land-|lane-rebase-tick|land-train` keep `pair_high_risk` pair R7 as today without adding owner sign-off):
    - Remaining `csi-spl-api/**`, `csi-spl-wui/**`, `csi-spl-orc/**`, `csi-spl-iac/**`, `csi-spl-utl/**`.
  - *Note for dispatch holder*: reconcile `low`/`medium` single-reviewer routing with concurrent review-speedup orders (`SPL-8408` two-reviewer split, `SPL-8379` auto GO) before placing `build-s208-p10-risk-tiers-routing`.
- **Checked by code**:
  - `csi-spl-orc/src/bash/run/spl-risk-tier.func.sh` (reading globs from `csi-spl-cnf/csi-spl/risk-tiers.yaml`) classifies any `base..head` diff as `high`, `medium`, or `low` (highest tier of any touched file wins). `spl-review-go.func.sh` and `spl-review-standing.func.sh` read this single classifier instead of hardcoding `REVIEW_HIGH_RISK_RX` separately.
- **Test**: `csi-spl-orc/src/bash/tests/spl-risk-tier.tst.sh` testing representative paths from every tier (`csi-spl-doc/specs/x.md` -> `low`, `csi-spl-wui/src/pages/index.vue` -> `medium`, `internal/billing/foo.go` -> `high`, mixed `low`+`high` -> `high`).
- **Build lane**: `build-s208-p10-risk-tiers-routing` (`simple_coding`, 1 task: `risk-tiers.yaml` + `spl-risk-tier.func.sh` + `spl-review-standing.func.sh` integration + test).
- **Built** (SPL-9257, lane c-372): `cd csi-spl-orc && RISK_SHA=<sha> ./run -a do_spl_risk_tier` prints the tier of a change, whether it gets two reviewers, and the tier of each path (`csi-spl-orc/src/bash/run/spl-risk-tier.func.sh`).
  - The one path list is `csi-spl-cnf/csi-spl/risk-tiers.yaml`: `high`, `low` and `pair` (the hub store and the push, land and rebase code: medium, two reviewers). A path no glob names is medium. A list that cannot be read gives no tier and two reviewers.
  - Readers: `do_spl_review_standing` (two reviewers for `high` and `pair`, in place of its own regex; every path of that regex still gets two), `do_spl_review_go` (logs the tier; the hold below) and the delivery graph's `classify_risk` (`risk.py`).
  - **The list grew** past the globs above (dispatch holder, msg `49ea688f`): sign-in, roles and billing code also sits in the hub, the store and the CLI, outside `internal/auth/` and `internal/billing/`, and those globs made it medium while the owner's words are "auth, billing". Added by file name: `auth_*`, `*_auth`, `rbac*`, `*_rbac*`, `signin_*`, `*_signin`, `vendor_logins*`, `role_grants*`, `session_revocations*`, `payments*`, `invoices*`, `*_invoices*`, `invoice_reminder*` (`.go`). `author` and `oauth` names do not match.
  - **The named gates** (first review, W1): files of `internal/hub` and `internal/store` that decide who gets in, who may do what or who pays under another name are listed one by one: box join tokens, fleet enrolment, the box hello (`ws.go`, `box_lock_routes*`), human signing keys, workspace vendor keys and their leases, embed sign-in tokens, sign-in addresses, the member password reset, upload tokens, `resolve.go`, `privacy*`, `operator.go` and `operator_workspaces*`. The rest of both folders stays medium.
  - Unchanged: the two seats of a PRIO-01 or > 300-line change (SPL-8408), the vendor precedence and the automatic GO.
  - **A settings file is `high` only with a terraform value change** (owner HUM-10, `5749eb85`, form `7b3f5acd`, msg `a163211e`: *"B — The same list, but settings files only when they change terraform values: about 4 to 5 a day"*). So the `csi-spl-cnf/csi-spl/**` glob above is `csi-spl-cnf/csi-spl/*/tf/**` in the table: the rendered values, which CI keeps equal to the yaml. Any other cnf change is medium.
  - **The owner is asked only at serious availability risk** (owner HUM-10, form `c3e0da16`, msg `27d4deff`, 2026-12-26: *"No. Ask me only when availability is at serious risk."*; SPL-9655; it replaces the sign-off of answer C above). A `high` tier, or one that cannot be read, is logged and holds no GO. `do_spl_review_go` holds (rc 19) only when the author brief carries, outside a code fence, the line `Availability-Risk: serious (<why>)`: one note per change (author and sha), quoting the why, to the holder, who asks the owner and then runs `DRY_RUN=0 REVIEW_GO_MSG=<file> REVIEW_GO_SIGNOFF=<owner msg id> ./run -a do_spl_review_go`. An `Owner-go:` line of the author brief counts too, outside a code fence. Either id must be a `HUM-<n>` message on that box about this change: on the review's task or the brief's `Discussion:` or `Task:`, or naming the brief's `Issue:` key or the sha (7 or more hex). The docs-only and pure-revert land requests do not ask for it. The owner's go for terraform, IAM, billing changes and a force-push is another rule and stays.
  - **Fresh `origin/master`**: `do_spl_review_go` fetches it once per run before it reads the first tier, and `do_spl_review_standing` before it picks the seats, so a commit that landed since is not counted as the change's own. A failed fetch is an unread tier, and two reviewers.
  - Measured on the 200 commits `b42210f36..c43eeecb4` (2026-12-22 to 2026-12-24): 16 commits of 12 issues are high by this table (14 of 11 before the named gates; both new ones touch `ws.go`).
  - **The list itself and the web UI's sign-in pages are high too** (owner HUM-10, `5749eb85`, form `4b251ea9`, msg `a066e062`: *"A - Both"*; SPL-9586): `csi-spl-cnf/csi-spl/risk-tiers.yaml`, so a change of who reviews what gets two reviewers, and the web UI files where a person signs in or sets a password: `pages/login.vue`, `reset-password.vue`, `verify-email.vue`, `components/NativeAuthForm.vue`, `SocialAuthButtons.vue`, `SigninRelayPanel.vue`, `ChangePasswordForm.vue`, `SignInEmailsPanel.vue`, `composables/useAuthClient.ts`, `utils/auth-client.mjs`, `auth-client-core.mjs`, `signin-relay.mjs` (under `csi-spl-wui/src/`). Their frame, `layouts/login.vue` (wallpaper, logo, theme, language), stays medium.
  - **The rest of the named gates** (the files SPL-9257 left unjudged, each read against the owner's test: does it decide who gets in, who may do what, or who pays): the box owner lock (`hub/box_lock.go`, the check at every queue point; `store/box_locks*`, the lock rows verified on load), `hub/join_token_channels.go` (a token's channels need `channels.edit`), `store/vendor_key*` (the sealed keys, the boxes approved for them, the metered fall-back switch), `store/password_reset.go` (the operator's reset: a new hash, every session revoked) `store/operator_workspaces.go` (suspend, resume, archive), and from the round 2 review notes `hub/actas.go` (an act-as clone is refused at every DM gate, failing closed) and `hub/channel_operator.go` (the operator channel create: the operator allow-list, one workspace, a member orders it). All are high.
  - Measured on the last 1000 commits of `origin/master` (`9990b4975a..7ae06d9413`, 2026-12-16 to 2026-12-26): 3 more are high because of the list and the sign-in pages (the two SPL-9257 commits, which edit the list, and `8a95d24900`, which touches `auth-client-core.mjs`), none because of the server files.

### 3.4 Part 11: Count wrong `W` findings per reviewer vendor; above 15% tighten the prompt

- **Owner's words** (`efed6da3`, post `09e88595`, poll `42aec5b5` answer `ba999b9f` D): *"Count wrong W findings per reviewer vendor; above 15% the prompt is tightened"*.
- **What exists today** (`origin/master` `a3bd56bac`):
  - `csi-spl-orc/src/bash/run/spl-review-go.func.sh` logs `HOLD` and `PASS` verdicts to `$SPOOL_ROOT/dispatch/automation.log`, and reviewers send `FAIL` / `PASS` lines with `W<n>` findings to the dispatch holder.
  - There is no counter for false-positive `W` findings (a `W` finding later overruled as `false-W` / `invalid` by the dispatcher, second reviewer in a pair, or owner).
- **The gap**: Reviewer vendors that produce noisy/wrong `W` findings (> 15% false-positive rate) waste author turns and delay lands without triggering prompt tightening.
- **Proposed rule**:
  1. Add a structured ruling verb `FALSE-W <msg_id> <W_id> <reviewer_vendor> <reason>` (recorded via `do_spl_review_false_w record` into `$SPOOL_ROOT/dispatch/false-w.tsv` when a `W` finding is overruled).
  2. Add `do_spl_report_reviewer_false_w` (over `SINCE..UNTIL`, default 14 days, minimum sample `n >= 10` `W` findings per vendor) computing `false_w_rate = false_w_count / total_w_count` per reviewer vendor (`c`, `g`, `a`, `q`, `m`).
  3. Any vendor with `n >= 10` and `false_w_rate > 0.15` (`15%`) is flagged `ALERT tighten-prompt` in the report and emits a note to `--to orchestrator` to open a prompt-tightening task (or disable the noisy check).
- **Checked by code**:
  - `csi-spl-orc/src/bash/run/spl-review-false-w.func.sh` handles `record` and `report` subcommands deterministically from `false-w.tsv` + spool review messages, failing closed (`n/a`) if `total_w_count < 10`.
- **Test**: `csi-spl-orc/src/bash/tests/spl-review-false-w.tst.sh` with fixture messages + `false-w.tsv` rows: vendor at 2/10 (20%) -> `ALERT tighten-prompt`; vendor at 1/10 (10%) -> `OK`; vendor at 2/5 (n < 10) -> `INSUFFICIENT-SAMPLE`.
- **Build lane**: `build-s208-p11-reviewer-false-w-rate` (`simple_coding`, 1 task: `spl-review-false-w.func.sh` + test).
- **Built** (SPL-9255, lane c-370): `do_spl_review_false_w` records one ruling, `cd csi-spl-orc && ./run -a do_spl_report_reviewer_false_w` prints the rate (`csi-spl-orc/src/bash/run/spl-review-false-w.func.sh`, `spl-report-reviewer-false-w.func.sh`, `spl-review-false-w.py`; the verdicts are read by the parser of part 7). Different from the rule above: two actions, no subcommands; under 10 findings it prints `too few to judge`; above 15% it prints one ready-to-queue task text and sends no note. How to use it: [delivery-throughput-report.md](../../doc/md/delivery-throughput-report.md) section 7.
