# Tasks: Qto Docs as Master Store of Agent Prompts and Templates

Executes [plan.md](plan.md) and [spec.md](spec.md) §0.1 without a big bang. Each task is **one lane-sized change** (`1` prompt kind or `1` cohesive layer), with explicit files, tests, and done checks.

> **Spec 204 status on `origin/master`:** `QL-1` (`api/internal/promptdoc/promptdoc.go`) and `QL-2` (`api/internal/hub/prompt_doc.go`, `wsdoc_tree.go:139` `GET /v1/workspace/doctree/{doc}/prompt`) are **already landed**. Tasks `PD-4` and `QM-5`..`QM-8` reuse `QL-2` directly (`PD-1` and `PD-3`'s preview route are already done).

---

## Phase A — Initial Sync (`system -> Qto`) & Drift Fix (Step a)

### `QM-1` — Reconcile `20-spawn-an-agent.md` drift (`1939d06d`)
- **Parallelizable with:** `QM-2`, `QM-3`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md` (and `claude-md-today.fixture.md` if needed)
- **Action:** Run `do_spl_doctree_export_md QTO_CHECK=1` to inspect the drift on `1939d06d-f995-482e-9461-29e513c2b90a`, sync git/Qto so all 11 `claude-md/*.md` files match Qto byte-for-byte.
- **Test & Done check:** `cd csi-spl-orc && QTO_CHECK=1 ./run -a do_check_qto_doc_drift` exits `0` for all 11 `claude-md/*.md` files; `bash csi-spl-orc/src/bash/features/spool-install/tests/test-claude-config.sh` passes.

### `QM-2` — Sync the 3 un-exported git `.txt` templates into `system` Qto docs
- **Parallelizable with:** `QM-1`, `QM-3`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv`, `csi-spl-orc/src/bash/features/spawn-agents/assets/{seed-truth-rule.txt,seed-review-scope.txt,seed-review-split.txt}` (headers/export)
- **Action:** Create 3 Qto docs in `system` (`seed-truth-rule`, `seed-review-scope`, `seed-review-split`) containing the exact current text of each `.txt` file inside a `## Prompt` fenced block; map all 3 in `qto-docs.tsv`.
- **Test & Done check:** `grep -cE "seed-(truth-rule|review-scope|review-split)" csi-spl-doc/doc/md/qto-docs.tsv` -> `3`; `do_check_fleet_rules_drift` exits `0`.

### `QM-3` — Populate `system` lane-seed doc `9906498b` & reconcile `t1` `90be12ad`
- **Parallelizable with:** `QM-1`, `QM-2`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv` (and Qto `system` doc `9906498b-f826-497b-ae44-41a04b10b549`)
- **Action:** Populate empty `system` doc `9906498b` with the current lane-seed template (`spawn-core.inc.sh:579-680, 994` placeholders preserved); mark `t1` `90be12ad` as superseded/reference; add `9906498b` to `qto-docs.tsv` and export its `.tpl.md` snapshot under `csi-spl-orc/src/bash/features/spawn-agents/assets/`.
- **Test & Done check:** `grep -c "9906498b-f826-497b-ae44-41a04b10b549" csi-spl-doc/doc/md/qto-docs.tsv` -> `1`; exported template has all placeholders (`${TITLE}`, `${BRIEF_READ}`, `${SPAWN_EXIT_RULE}`, etc.).

### `QM-4` — Create `system` Qto docs for `c-001` role seed & `spl_role_failover_seed`
- **Parallelizable with:** `QM-1`, `QM-2`, `QM-3`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv` (and 2 new `system` Qto docs + exported `.tpl.md` snapshots under `assets/`)
- **Action:** Extract the non-worktree role seed template (`spawn-core.inc.sh:579, 994`) and failover seed template (`spl-role-failover.func.sh:438-462`) into 2 new `system` Qto docs (`## Prompt` fenced block, preserving `${...}` / `$ROTATE_*` placeholders) and map them in `qto-docs.tsv`.
- **Test & Done check:** Both new doc UUIDs appear in `qto-docs.tsv`; `do_check_dist_hygiene` exits `0`.

---

## Phase B — CLI `spool doctree prompt` & `orch-prompt-tick` (Reuses `QL-1`/`QL-2`, Step b)

### `PD-4` — CLI `spool doctree prompt <doc>` + `do_spl_orch_prompt_tick`
- **Parallelizable with:** `QM-1`..`QM-4`, `PD-2`
- **Depends on:** `QL-1` & `QL-2` (already on `origin/master`)
- **Files:** `api/cmd/spool/{doctree.go,doctree_help.go,doctree_test.go,doctree_help_test.go}`, `orc/src/bash/run/{spl-desk-doctree.func.sh,spl-orch-prompt-tick.func.sh:95}`, `orc/src/bash/tests/{spl-desk-doctree.tst.sh,spl-orch-prompt-tick.tst.sh}`
- **Action:** Add `spool doctree prompt <doc>` calling `GET /v1/workspace/doctree/{doc}/prompt` (`QL-2`), printing `.prompt` to stdout; switch `do_spl_orch_prompt_tick` (`spl-orch-prompt-tick.func.sh:95`) from `DOCTREE_ARGS="export $doc"` to `DOCTREE_ARGS="prompt $doc"`.
- **Test & Red control:** `go test ./cmd/spool/...` + `spl-desk-doctree.tst.sh` + `spl-orch-prompt-tick.tst.sh`. Red control: revert `DOCTREE_ARGS` to `export $doc` -> test fails.

---

## Phase C — Runtime Template Fill & Fallback (One Prompt Kind per Lane, Step b)

Each task in Phase C implements the [plan.md §5 Fallback Rule](plan.md#5-fallback-rule-hub--qto-unreachable): `<= 2s` live read timeout, fallback to the local exported file in `assets/` (or `$SPOOL_ROOT/dispatch/prompt-cache/`) regardless of age, `WARN` log on fallback, and a failure-path test proving a seat still starts when the hub is down.

### `QM-5` — Switch `spool_truth_rule()` to Qto template fill + fallback
- **Parallelizable with:** `QM-6`, `QM-7`, `QM-8`
- **Depends on:** `QM-2`, `PD-4`
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh:110`, `csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-truth-first.sh`
- **Action:** Read the truth rule via `spool doctree prompt <doc>` (`<= 2s` timeout) with immediate fallback to `assets/seed-truth-rule.txt`. Control flow unchanged.
- **Test & Done check:** Byte-equal output to legacy `seed-truth-rule.txt`; failure-path test proves seat starts when hub is unreachable; `test-seed-truth-first.sh` passes.

### `QM-6` — Switch `spool_review_scope_seed()` (scope + split) to Qto template fill + fallback
- **Parallelizable with:** `QM-5`, `QM-7`, `QM-8`
- **Depends on:** `QM-2`, `PD-4`
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/lib/review-scope.inc.sh:20, 83, 91`, `csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-review-scope.sh`
- **Action:** Read `seed-review-scope` and `seed-review-split` via `spool doctree prompt <doc>` (`<= 2s` timeout) with fallback to `assets/seed-review-{scope,split}.txt`. Control flow unchanged.
- **Test & Done check:** Byte-equal output to legacy files; failure-path test proves review seat starts when hub is unreachable; `test-seed-review-scope.sh` passes.

### `QM-7` — Switch `spl_role_failover_seed()` to Qto template fill + fallback
- **Parallelizable with:** `QM-5`, `QM-6`, `QM-8`
- **Depends on:** `QM-4`, `PD-4`
- **Files:** `csi-spl-orc/src/bash/run/spl-role-failover.func.sh:438-462`, `csi-spl-orc/src/bash/tests/spl-role-failover.tst.sh`
- **Action:** Replace inline `cat <<EOF` body in `spl_role_failover_seed()` with template fill from the Qto doc (`<= 2s` timeout) + local exported `.tpl.md` fallback. Control flow unchanged.
- **Test & Done check:** Byte-equal rendered failover seed for identical inputs; failure-path test passes with hub unreachable; `spl-role-failover.tst.sh` passes.

### `QM-8` — Switch `spawn-core.inc.sh` lane & role seed body to Qto template fill + fallback
- **Parallelizable with:** `QM-5`, `QM-6`, `QM-7`
- **Depends on:** `QM-3`, `QM-4`, `PD-4`
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh:579, 661, 970, 994`, `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-dry-run.sh`
- **Action:** Load the static prompt template blocks from `9906498b` (lane) / role-seed doc (`<= 2s` timeout) with local exported `.tpl.md` fallback and substitute runtime variables (`${TITLE}`, `${WORKTREE_DIR}`, `${ISSUE_BLOCK}`, etc.). Leave all `_spawn_*` control flow, worktree creation, and registry writes untouched.
- **Test & Done check:** `test-spawn-dry-run.sh` and `test-spawn-seed-size.sh` pass; rendered `prompt.txt` is byte-equal to baseline across all adapter kinds; fallback test passes when hub is unreachable.

---

## Phase D — Loops, Tasks, WUI & `/prompts` Namespace (Spec 204 `QL-4a`..`QL-8` + Spec 200 `PD-2`, `PD-3`, `PD-5`..`PD-8`)

Execute [spec.md §7](spec.md#7-build-rows-disjoint-one-lane-each) rows **`PD-2`** (rdb + store 20k cap + `prompt_doc_id`), **`PD-3`** (loop fire + OpenAPI, reusing `QL-2`'s `readPromptDoc`), **`PD-5`**, **`PD-6`** (parallel), **`PD-7`** (E2E), and **`PD-8`** (`/prompts` namespace seed + starter library).

---

## Phase E — Qto-Master Cutover & Owner Gate (Step c)

### `QM-9` — Enable `do_spl_prompts_sys_export` & owner-gate protections for new `system` prompt docs
- **Parallelizable with:** —
- **Depends on:** `QM-1`..`QM-8`, `PD-8`
- **Files:** `csi-spl-orc/src/bash/run/spl-prompts-sys-export.func.sh`, `csi-spl-doc/doc/md/qto-docs.tsv`, `csi-spl-orc/src/bash/tests/check-qto-doc-drift.tst.sh`
- **Action:** Include the newly mapped `system` seed/template docs in `do_spl_prompts_sys_export` (review-branch `prompts-sys/*` export) and `do_check_qto_doc_drift` (`QTO_CHECK=1`), and verify `NS-2` `writers` ACLs restrict prompt-doc edits to owner/maintainers.
- **Test & Done check:** `QTO_CHECK=1 ./run -a do_check_qto_doc_drift` exits `0`; `check-qto-doc-drift.tst.sh` passes.
