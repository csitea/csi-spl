# Plan: Make Qto Docs the Master Store of Every Agent Prompt and Template

Governing order: [spec.md](spec.md) §0.1 (HUM-10, `t1` topic `f00d2b75`, msgs `975abe49`, `ba2f0114`, `a70493ad`, `4c3465af`).
Baseline audit: `/var/spool-hub/dispatch/reports/f00d2b75-prompt-source.md` (SPL-8733, `a-678`).

---

## 1. Three-Step Execution Order

1. **Step (a) — ONE initial sync `system -> Qto`:**
   - Every prompt text and template that is not control flow (seed bodies, role briefs, the 3 un-exported git `.txt` templates, loop/task starter texts, and drifted `CLAUDE.md` fragments) is synced once into Qto docs in the `system` workspace (or reconciled where a `t1` doc already exists) and mapped in `csi-spl-doc/doc/md/qto-docs.tsv`.
   - Placeholder syntax (`{{VAR}}` / `${VAR}`) stays intact inside the Qto doc's template body so the launcher's variable substitution remains unchanged.
2. **Step (b) — Runtime template fill, control flow unchanged:**
   - Each launcher reads its box-local exported cache populated out of band (from Spec 204's landed `QL-1`/`QL-2` endpoint `GET /v1/workspace/doctree/{doc}/prompt` via `spool doctree prompt <doc>` / `do_spl_prompts_sys_export`), with the git-tracked export as fallback, and continues through the **current execution / control flow unchanged**.
   - **One prompt kind per lane**, never all at once. Before any switchover, the rendered prompt must be **byte-equal** (or explicitly diff-reviewed for intentional drift fixes like `90be12ad`) to today's output.
3. **Step (c) — Qto is master; git keeps an export only:**
   - After a prompt kind switches, Qto is its sole authoring master. Git holds exported `.md`/`.txt` snapshots updated by `do_spl_doctree_export_md` / `do_spl_prompts_sys_export`, with drift guarded by `do_check_qto_doc_drift` (`QTO_CHECK=1`).

---

## 2. Spec 204 Reuse (`QL-1` & `QL-2` Already Landed on `origin/master`)

Verified on `origin/master`:
- **`QL-1` (landed):** `csi-spl-api/src/go/spool-hub-api/internal/promptdoc/promptdoc.go` (pure extractor + link parser).
- **`QL-2` (landed):** `csi-spl-api/src/go/spool-hub-api/internal/hub/prompt_doc.go:105, 198` (`readPromptDoc`, `handleDocTreePrompt`) and `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go:139` (`GET /v1/workspace/doctree/{doc}/prompt`).
- **`QL-3` (landed):** `csi-spl-wui/src/components/PromptSourceField.vue` (shared prompt-source field, parser, and 19-locale `prompt_doc` keys).
- **`QL-4a`..`QL-8` (not yet landed):** loop/task `prompt_doc_id` columns, `loopSend` (`topic_loop_fire.go:408`), and `checkTaskAction` (`scheduled_task.go:369`).

**Reuse rule:** `PD-1` and `PD-3`'s `GET /v1/workspace/doctree/{doc}/prompt` reader route are **already built by `QL-1` + `QL-2`**. `PD-4` (`spool doctree prompt <doc>` + `do_spl_orch_prompt_tick`) and out-of-band cache refresh / export jobs call `QL-2`'s existing endpoint directly (Phase C launchers read only the box-local cache and git export fallback, never calling the hub at spawn); `PD-2`, `PD-3` (loop fire), and `PD-5`..`PD-8` build on `QL-2` alongside `QL-4a`..`QL-8`.

---

## 3. Prompt Kind -> Qto Doc ID, Code Line, and Reproducible Grep

Every code line below was verified on `origin/master` with the `grep -n` command shown:

| Prompt kind | Current source | Target Qto doc ID (workspace) | Code line that reads / fills it | Reproducible `grep -n` on `origin/master` |
|---|---|---|---|---|
| **Truth rule** (`seed-truth-rule.txt`, 492 B) | `csi-spl-orc/src/bash/features/spawn-agents/assets/seed-truth-rule.txt` (git only) | `c-760`'s truth-rule doc (`c003-qto-tpl01-truth-rule`, `SPL-2398`, `system`; do not create a second one) | `spool-env.inc.sh:110` (`spool_truth_rule()`) | `grep -n "spool_truth_rule()" csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh` |
| **Review scope rule** (`seed-review-scope.txt`, 572 B) | `csi-spl-orc/src/bash/features/spawn-agents/assets/seed-review-scope.txt` (git only) | **new doc** in `system` (mapped in `qto-docs.tsv`) | `review-scope.inc.sh:20, 91` (`spool_review_scope_seed()`) | `grep -n "seed-review-scope.txt\|spool_review_scope_seed()" csi-spl-orc/src/bash/features/spawn-agents/lib/review-scope.inc.sh` |
| **Review split rule** (`seed-review-split.txt`, 891 B) | `csi-spl-orc/src/bash/features/spawn-agents/assets/seed-review-split.txt` (git only) | **new doc** in `system` (mapped in `qto-docs.tsv`) | `review-scope.inc.sh:83, 91` (`spool_review_scope_seed()`) | `grep -n "seed-review-split.txt\|spool_review_scope_seed()" csi-spl-orc/src/bash/features/spawn-agents/lib/review-scope.inc.sh` |
| **Lane seed** (`prompt.txt`, ~13.5 KiB) | Bash literals in `spawn-core.inc.sh` (`_spawn_seed_blocks`, `_spawn_issue_block`, `SPAWN_EXIT_RULE`, `PROMPT=...`); `t1` `90be12ad` unread; `system` `9906498b` empty | `9906498b-f826-497b-ae44-41a04b10b549` (`system`, populated from current template; reconcile `t1` `90be12ad-97c8-4af3-bff6-62e513b1cddc`) | `spawn-core.inc.sh:600, 682, 991, 1015` | `grep -n "_spawn_seed_blocks()\|_spawn_issue_block()\|_spawn_seed_blocks$\|PROMPT=\"\$(spool_truth_rule)" csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh` |
| **Reviewer seed** (~14.0 KiB) | `spawn-core.inc.sh:1015` + `seed-truth-rule.txt` + `seed-review-scope.txt` + `seed-review-split.txt` | **new doc** in `system` (or shared `9906498b` + review-scope/split docs) | `spawn-core.inc.sh:1015` & `review-scope.inc.sh:91` | `grep -n "spool_review_scope_seed" csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh` |
| **Role seed `c-001`** (~4.8 KiB) | `spawn-core.inc.sh` non-worktree path + `spl_disp_seed_brief` (`brief-dispatcher.tpl.md` = `t1` `7fc31a4a`) | **new doc** in `system` for role seed template + `7fc31a4a-0c66-413c-9947-5939f5abcf21` (`t1` dispatcher brief) | `spawn-core.inc.sh:600, 1015` & `spl-dispatch-rotate.func.sh:1078` | `grep -n "spl_disp_seed_brief()" csi-spl-orc/src/bash/run/spl-dispatch-rotate.func.sh` |
| **Role failover seed** (~1.2 KiB) | Inline `cat <<EOF` in `spl_role_failover_seed()` | **new doc** in `system` (mapped in `qto-docs.tsv`) | `spl-role-failover.func.sh:438-462` | `grep -n "spl_role_failover_seed()" csi-spl-orc/src/bash/run/spl-role-failover.func.sh` |
| **Orch 2h prompt tick** (~8.7 KiB) | `t1` Qto doc `be6e6b23` via whole-doc `export` | `be6e6b23-420f-4866-b83a-8f3b9d6743c5` (`t1`, wrap in `## Prompt` block) | `spl-orch-prompt-tick.func.sh:95` (`DOCTREE_ARGS="export $doc"`) | `grep -n "DOCTREE_ARGS=" csi-spl-orc/src/bash/run/spl-orch-prompt-tick.func.sh` |
| **Topic & channel loops** (29 rows) | Inline `topic_loops.prompt` text | **new doc** per starter prompt in `/prompts` namespace | `topic_loop_fire.go:408` (`loopSend`) & `topic_loop.go:56` | `grep -n "func (s \*Server) loopSend\|TopicLoopPromptMax" csi-spl-api/src/go/spool-hub-api/internal/hub/topic_loop_fire.go csi-spl-api/src/go/spool-hub-api/internal/store/topic_loop.go` |
| **Scheduled tasks** (2 rows) | Inline `scheduled_tasks.action_spec.prompt` | **new doc** per starter prompt in `/prompts` namespace | `scheduled_task_agent.go:287` (`taskAgentPrompt`) | `grep -n "func taskAgentPrompt" csi-spl-api/src/go/spool-hub-api/internal/hub/scheduled_task_agent.go` |
| **Global `CLAUDE.md` parts** (11 files) | `spool-install/assets/claude/claude-md/*.md` (10 `t1` + 1 `repo`/`system`; `20-spawn-an-agent.md` drifted) | `ad19373f` (`repo`/`system`, `06`), `ac9fd82b` (`00`), `59ff0f37` (`05`), `65fc715a` (`07`), `a4d52913` (`10`), `1939d06d` (`20`), `3a10a5d3` (`22`), `01898f21` (`25`), `9fff85ce` (`27`), `cfd2823c` (`28`), `2ba24040` (`30`) (`t1`) | `y4-claude-config.py:153` & `y8-vibe-agents.py` | `grep -n "fragments(\"claude-md\"" csi-spl-orc/src/bash/features/spool-install/steps/y4-claude-config.py` |

---

## 4. Non-Negotiable Guardrails (No Big Bang, Target 130–140 Commits/Day)

1. **No big bang (`4c3465af`):** Each task switches **at most one prompt kind**. No PR/commit may rewrite `spawn-core.inc.sh` control flow, worktree creation, or `SPAWN_EXIT_RULE` state transitions while swapping text sources.
2. **Byte-equal parity gate:** Before switching any launcher to read a Qto-exported template, a test renders both the legacy Bash template and the Qto-exported template with identical env inputs and asserts **byte-for-byte equality** (or documents an explicit, owner-approved diff).
3. **Throughput protection (130–140 commits/day):** `spawn-window.sh` and `spawn-core.inc.sh` must never block seat startup on an unbounded network call to the hub.

---

## 5. Fallback Rule (Hub / Qto Unreachable)

> **Rule:** A launcher (`spawn-core.inc.sh`, `spool-env.inc.sh`, `review-scope.inc.sh`, `spl-role-failover.func.sh`) **must still start a seat** when the hub or Qto is unreachable, slow, or returns an error.

1. **Read order at spawn (no live hub read):**
   - Each launcher reads the **box-local cache** (`$SPOOL_ROOT/dispatch/prompt-cache/<doc-uuid>.txt`, refreshed out of band) first, then falls back to the **git-tracked exported snapshot** in `csi-spl-orc/src/bash/features/spawn-agents/assets/` (or `spool-install/assets/`).
   - **No spawn-time hub read:** seat startup never calls `spool doctree prompt` or waits on the hub; refresh stays out of band (`do_spl_prompts_sys_export` / `do_spl_doctree_export_md`).
2. **How old it may be:**
   - **No hard age-out blocks seat startup:** the seat still starts when both the box-local cache and the hub are stale or down, using the git export fallback.
   - Normal out-of-band refresh cadence is every 2 hours (`do_spl_prompts_sys_export` `interval_hours: 2`). If the cached copy is missing or older than **24 hours**, the launcher logs a warning and proceeds with the git export.
3. **Who is told:**
   - Every fallback logs `WARN spawn-prompt: cache miss/stale for <doc> (<reason>), using local export <path>` to stderr / the spawn log.
   - Repeated out-of-band cache refresh failures (>15 min) are reported to the orchestrator (`spool-send.sh --to orchestrator --kind note`) by the desk monitor, never blocking the seat itself.

---

## 6. Governance: Who May Edit a Prompt Doc (Owner's Gate)

Once Qto is the master store, an unreviewed edit in Qto changes how every agent behaves without a code review or test run. Therefore:

1. **Protected docs:** All `system` prompt docs and `t1` `/prompts/sys` docs mapped in `csi-spl-doc/doc/md/qto-docs.tsv` (seeds, role briefs, git templates, `CLAUDE.md` fragments).
2. **Who may edit:** Only the admins of the workspace may change the prompt texts in Qto (owner HUM-10, deb terminal, 2026-12-21, form `c47b0aa8`).
3. **Review gate before git export lands:** `do_spl_prompts_sys_export` (`spl-prompts-sys-export.func.sh`) exports Qto changes to a `prompts-sys/*` review branch (`SPL-7088`), never directly to `master`, requiring R7 review and owner approval before landing.
4. **How an edit is undone:**
   - Revert in Qto (restore from `workspace_doc_rev_log` / previous content), **or**
   - Revert from git's last-known-good exported snapshot (`git checkout <good-sha> -- <exported-path>` + `do_spl_doctree_import_md`), which immediately restores the previous prompt on the next export/read.
