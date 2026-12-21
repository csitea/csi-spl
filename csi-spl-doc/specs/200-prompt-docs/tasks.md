# Tasks: Qto Docs as Master Store of Agent Prompts and Templates

Executes [plan.md](plan.md) and [spec.md](spec.md) §0.1 without a big bang. Each task is **one lane-sized change** (`1` prompt kind or `1` cohesive layer), with explicit files, tests, and done checks.

> **Spec 204 status on `origin/master`:** `QL-1` (`api/internal/promptdoc/promptdoc.go`) and `QL-2` (`api/internal/hub/prompt_doc.go`, `wsdoc_tree.go:139` `GET /v1/workspace/doctree/{doc}/prompt`) are **already landed**. `PD-4` and out-of-band cache refresh reuse `QL-2` directly (`PD-1` and `PD-3`'s preview route are already done); Phase C launchers read the box-local cache and git export fallback without calling the hub at spawn.

---

## Phase A — Initial Sync (`system -> Qto`) & Drift Fix (Step a)

### `QM-1` — Reconcile `20-spawn-an-agent.md` drift (`1939d06d`)
- **Parallelizable with:** `QM-2`, `QM-3`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md` (and `claude-md-today.fixture.md` if needed)
- **Action:** Run `do_spl_doctree_export_md QTO_CHECK=1` to inspect the drift on `1939d06d-f995-482e-9461-29e513c2b90a`, sync git/Qto so all 11 `claude-md/*.md` files match Qto byte-for-byte.
- **Test & Done check:** `cd csi-spl-orc && QTO_CHECK=1 ./run -a do_check_qto_doc_drift` exits `0` for all 11 `claude-md/*.md` files; `bash csi-spl-orc/src/bash/features/spool-install/tests/test-claude-config.sh` passes.

### `QM-2` — Sync the 2 un-exported review `.txt` templates into `system` Qto docs
- **Parallelizable with:** `QM-1`, `QM-3`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv`, `csi-spl-orc/src/bash/features/spawn-agents/assets/{seed-review-scope.txt,seed-review-split.txt}` (headers/export)
- **Action:** Create 2 Qto docs in `system` (`seed-review-scope`, `seed-review-split`) containing the exact current text of each `.txt` file inside a `## Prompt` fenced block; map both in `qto-docs.tsv`. (`seed-truth-rule.txt` is omitted here because `c-760` builds it in `c003-qto-tpl01-truth-rule` under `SPL-2398`.)
- **Test & Done check:** `grep -cE "seed-(review-scope|review-split)" csi-spl-doc/doc/md/qto-docs.tsv` prints `2` once mapped; `do_check_fleet_rules_drift` exits `0`.

### `QM-3` — Populate `system` lane-seed doc `9906498b` & reconcile `t1` `90be12ad`
- **Parallelizable with:** `QM-1`, `QM-2`, `QM-4`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv` (and Qto `system` doc `9906498b-f826-497b-ae44-41a04b10b549`)
- **Action:** Populate empty `system` doc `9906498b` with the current lane-seed template (`spawn-core.inc.sh:600` `_spawn_seed_blocks()`, `682` `_spawn_issue_block()`, `991`, and `1015` `PROMPT=` placeholders preserved); mark `t1` `90be12ad` as superseded/reference; add `9906498b` to `qto-docs.tsv` and export its `.tpl.md` snapshot under `csi-spl-orc/src/bash/features/spawn-agents/assets/`.
- **Test & Done check:** `grep -c "9906498b-f826-497b-ae44-41a04b10b549" csi-spl-doc/doc/md/qto-docs.tsv` prints `1` once mapped; exported template has all placeholders (`${TITLE}`, `${BRIEF_READ}`, `${SPAWN_EXIT_RULE}`, etc.).

### `QM-4` — Create `system` Qto docs for `c-001` role seed & `spl_role_failover_seed`
- **Parallelizable with:** `QM-1`, `QM-2`, `QM-3`, `PD-2`
- **Depends on:** —
- **Files:** `csi-spl-doc/doc/md/qto-docs.tsv` (and 2 new `system` Qto docs + exported `.tpl.md` snapshots under `assets/`)
- **Action:** Extract the non-worktree role seed template (`spawn-core.inc.sh:600, 1015`) and failover seed template (`spl-role-failover.func.sh:438-462`) into 2 new `system` Qto docs (`## Prompt` fenced block, preserving `${...}` / `$ROTATE_*` placeholders) and map them in `qto-docs.tsv`.
- **Test & Done check:** Both new doc UUIDs appear in `qto-docs.tsv`; `do_check_dist_hygiene` exits `0`.

---

## Phase B — Owner Gate, ACLs & `spool doctree prompt` (Before Any Switch)

### `QM-9` — Enable `do_spl_prompts_sys_export` & enforce admin-only prompt-doc write rights (`SPL-8920`)
- **Parallelizable with:** —
- **Depends on:** `QM-1`, `QM-2`, `QM-3`, `QM-4`
- **Files:** `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go` (no per-document prompt-doc write check exists yet on `origin/master`; add it there, building on the existing `rbac.Admin` role check in `repoDocsWriter` at `wsdoc_tree.go:214, 223` and `docTreeCaller` at `wsdoc_tree.go:182` / `handleDocTreeEdit` at `wsdoc_tree.go:1014`), `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree_test.go`, `csi-spl-orc/src/bash/run/spl-prompts-sys-export.func.sh`, `csi-spl-doc/doc/md/qto-docs.tsv`, `csi-spl-orc/src/bash/tests/check-qto-doc-drift.tst.sh`
- **Action:** Include the newly mapped `system` seed/template docs in `do_spl_prompts_sys_export` (review-branch `prompts-sys/*` export) and `do_check_qto_doc_drift` (`QTO_CHECK=1`), and land **SPL-8920** (discussion `t1` `21746643`, per-document write rights in the hub: only workspace admins may write the prompt docs, every other role and every box token gets `403`) **before any template switch goes live** (owner HUM-10, form `89e427db`: build per-document write rights first, then land `SPL-8819`; `SPL-8819` lands only after `SPL-8920` has landed).
- **Test & Done check:** A non-admin edit (any non-admin role or any box token) of a prompt doc is refused with `403` while a workspace admin edit succeeds, proved by unit/integration tests in `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree_test.go`; `QTO_CHECK=1 ./run -a do_check_qto_doc_drift` exits `0`; `check-qto-doc-drift.tst.sh` passes.

### `PD-4` — CLI `spool doctree prompt <doc>` + `do_spl_orch_prompt_tick`
- **Parallelizable with:** `PD-2`
- **Depends on:** `QL-1` & `QL-2` (already on `origin/master`), `QM-9`
- **Files:** `api/cmd/spool/{doctree.go,doctree_help.go,doctree_test.go,doctree_help_test.go}`, `orc/src/bash/run/{spl-desk-doctree.func.sh,spl-orch-prompt-tick.func.sh:95}`, `orc/src/bash/tests/{spl-desk-doctree.tst.sh,spl-orch-prompt-tick.tst.sh}`
- **Action:** Add `spool doctree prompt <doc>` calling `GET /v1/workspace/doctree/{doc}/prompt` (`QL-2`), printing `.prompt` to stdout; switch `do_spl_orch_prompt_tick` (`spl-orch-prompt-tick.func.sh:95`) from `DOCTREE_ARGS="export $doc"` to `DOCTREE_ARGS="prompt $doc"`.
- **Test & Red control:** `go test ./cmd/spool/...` + `spl-desk-doctree.tst.sh` + `spl-orch-prompt-tick.tst.sh`. Red control: revert `DOCTREE_ARGS` to `export $doc` -> test fails.

---

## Phase C — Runtime Template Fill & Fallback (One Prompt Kind per Lane, Step b)

Each task in Phase C implements the [plan.md §5 Fallback Rule](plan.md#5-fallback-rule-hub--qto-unreachable): each launcher reads the **box-local cache** (`$SPOOL_ROOT/dispatch/prompt-cache/<doc-uuid>.txt`, refreshed out of band) with immediate fallback to the **git export** in `assets/` regardless of age, `WARN` log on fallback, **no live hub read at spawn**, and a failure-path test proving a seat still starts when both the cache and the hub are stale or down.

> **Dropped (`QM-5`):** Switching `spool_truth_rule()` is handled by `c-760` (`c003-qto-tpl01-truth-rule`, `SPL-2398`) and is not duplicated here.

### `QM-6a` — Switch `seed-review-scope` in `spool_review_scope_seed()` to cache + git fallback
- **Parallelizable with:** `QM-7`
- **Depends on:** `QM-2`, `QM-9`
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/lib/review-scope.inc.sh:20, 91`, `csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-review-scope.sh`
- **Action:** Read `seed-review-scope` from the box-local cache (`$SPOOL_ROOT/dispatch/prompt-cache/<doc-uuid>.txt`) with fallback to `assets/seed-review-scope.txt`. No live hub read at spawn; control flow unchanged.
- **Test & Done check:** Byte-equal output to legacy `seed-review-scope.txt`; fallback test proves review seat starts when cache and hub are stale or down; `test-seed-review-scope.sh` passes.

### `QM-6b` — Switch `seed-review-split` in `spool_review_scope_seed()` to cache + git fallback
- **Parallelizable with:** `QM-7`
- **Depends on:** `QM-2`, `QM-9`, `QM-6a` (ordered after `QM-6a` so only one task edits `review-scope.inc.sh:91`)
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/lib/review-scope.inc.sh:83, 91`, `csi-spl-orc/src/bash/features/spawn-agents/tests/test-seed-review-scope.sh`
- **Action:** Read `seed-review-split` from the box-local cache (`$SPOOL_ROOT/dispatch/prompt-cache/<doc-uuid>.txt`) with fallback to `assets/seed-review-split.txt`. No live hub read at spawn; control flow unchanged.
- **Test & Done check:** Byte-equal output to legacy `seed-review-split.txt`; fallback test proves review seat starts when cache and hub are stale or down; `test-seed-review-scope.sh` passes.

### `QM-7` — Switch `spl_role_failover_seed()` to cache + git fallback
- **Parallelizable with:** `QM-6a`, `QM-6b`
- **Depends on:** `QM-4`, `QM-9`
- **Files:** `csi-spl-orc/src/bash/run/spl-role-failover.func.sh:438-462`, `csi-spl-orc/src/bash/tests/spl-role-failover.tst.sh`
- **Action:** Replace inline `cat <<EOF` body in `spl_role_failover_seed()` with template fill from the box-local cache + local exported `.tpl.md` fallback. No live hub read at spawn; control flow unchanged.
- **Test & Done check:** Byte-equal rendered failover seed for identical inputs; fallback test passes when cache and hub are stale or down; `spl-role-failover.tst.sh` passes.

### `QM-8a` — Switch `spawn-core.inc.sh` lane seed (`9906498b`) to cache + git fallback
- **Parallelizable with:** `QM-7`
- **Depends on:** `QM-3`, `QM-9` (baseline order: because rendered `prompt.txt` includes `spool_truth_rule()` and `spool_review_scope_seed()`, capture `QM-8a`'s byte-equal baseline **after** `c003-qto-tpl01-truth-rule`, `QM-6a`, and `QM-6b` if any of them land first)
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh:600, 682, 991, 1015` (lane seed path only), `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-dry-run.sh`
- **Action:** Load the lane seed template from the box-local cache (`9906498b`) with fallback to exported `.tpl.md` in `assets/` and substitute runtime variables (`${TITLE}`, `${WORKTREE_DIR}`, `${ISSUE_BLOCK}`, etc.). No live hub read at spawn; leave all `_spawn_*` control flow, worktree creation, and registry writes untouched.
- **Test & Done check:** `test-spawn-dry-run.sh` and `test-spawn-seed-size.sh` pass; rendered lane `prompt.txt` is byte-equal to baseline across all adapter kinds; fallback test passes when cache and hub are stale or down.

### `QM-8b` — Switch `spawn-core.inc.sh` `c-001` role seed to cache + git fallback
- **Parallelizable with:** `QM-7`
- **Depends on:** `QM-4`, `QM-9`, `QM-8a` (ordered after `QM-8a` so `spawn-core.inc.sh` baseline changes are sequential)
- **Files:** `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh:600, 1015` (non-worktree role seed path only), `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-dry-run.sh`
- **Action:** Load the `c-001` role seed template from the box-local cache with fallback to exported `.tpl.md` in `assets/` and substitute runtime variables. No live hub read at spawn; leave all `_spawn_*` control flow and registry writes untouched.
- **Test & Done check:** `test-spawn-dry-run.sh` passes; rendered `c-001` role `prompt.txt` is byte-equal to baseline; fallback test passes when cache and hub are stale or down.

---

## Phase D — Loops, Tasks, WUI & `/prompts` Namespace (Spec 204 `QL-4a`..`QL-8` + Spec 200 `PD-2`, `PD-3`, `PD-5`..`PD-8`)

Execute [spec.md §7](spec.md#7-build-rows-disjoint-one-lane-each) rows **`PD-2`** (rdb + store 20k cap + `prompt_doc_id`), **`PD-3`** (loop fire + OpenAPI, reusing `QL-2`'s `readPromptDoc`), **`PD-5`**, **`PD-6`** (parallel), **`PD-7`** (E2E), and **`PD-8`** (`/prompts` namespace seed + starter library).
