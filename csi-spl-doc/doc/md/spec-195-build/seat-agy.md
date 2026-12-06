# Spec 195 build round plan — panel seat `agy` (`a-966`, cross-vendor)

- **Seat:** `a-966` (`agy`, **cross-vendor** review of `claude` author `c-499`; waiver `1a7c70da` lapsed after owner HUM-10's ~16:25Z post naming both `agy` and `grok` available, `c-003` ruling ask `1f4fa741`)
- **Issue:** `SPL-6608` (Epic `SPL-21`, Spec `csi-spl-doc/specs/195-message-revoke` v0.3)
- **Target branch:** `review/c-499-spec195-build-plan-v1`
- **Target sha:** `135f332a53c45b71d27aec03f3fed92a32b0fe21` (plan v1.2, fast-forward of v1.1 `758e4dc74cdca2d54cf277f3f1014b11f15bebe9`; 4 commits on `f74dea19a453ebad781bde7803307bcbf2afaf22`, not on `origin/master` `aec74973b6d51f3a165dd31fe36242bce71fe665`)
- **Reviewed at:** `2026-12-06T17:35Z` (v1.1 FAIL), `2026-12-06T18:38Z` (v1.2 PASS)
- **Verdict:** **PASS (signed)** on `135f332a53c45b71d27aec03f3fed92a32b0fe21` (W1–W3 closed; N1–N3 folded in)

## Summary of verdicts

| plan version | sha | verdict | open defects |
|---|---|---|---|
| v1.1 | `758e4dc74cdca2d54cf277f3f1014b11f15bebe9` | **FAIL** | W1, W2, W3 |
| v1.2 | `135f332a53c45b71d27aec03f3fed92a32b0fe21` | **PASS (signed)** | none (W1–W3 closed; N1–N3 folded in) |

## Checks (each with command and observed output)

### Check 1 — Coverage (spec 195 section 7, T1–T12, and section 9 out-of-scope)

- Command: `git show 758e4dc74cdca2d54cf277f3f1014b11f15bebe9:csi-spl-doc/doc/md/spec-195-build-plan.md | sed -n '162,183p;692,696p'` and `git show origin/master:csi-spl-doc/specs/195-message-revoke/spec.md | sed -n '517,546p'`
- Output / finding:
  - All 12 build rows `T1`–`T12` of spec 195 section 7 appear in section 2.1 (lines 164–177) and sections 3.1–3.10 + 4: 10 change rows (`T1`–`T7`, `T9`, `T10`, `T11`), `T8` folded into `T6` with owner question Q1 (P5, lines 174, 419–423, 735–738), and `T12` as a post-deploy live run with owner question Q2 (P7, lines 177, 669–676, 739–741).
  - Spec 195 section 9 out-of-scope items (reverts, rollbacks, terraform destroys, transcript rewrites, agent revokes, unrevoke) are excluded in section 6 (lines 694–696). Forwards (`fwd_of`) are properly included in `T2` because spec 185 F1 landed on trunk (`git merge-base --is-ancestor 6d2523f2d 6622ff476` -> rc 0; `git log --oneline -n 1 6d2523f2d` -> `6d2523f2d0 feat(s185-f1-rdb-fwd-of, SPL-6780): messages.fwd_of nullable uuid and partial index messages_fwd_of (spec 185 F1)`).
  - **Gap (W2, W3):** While every row is named, the `Files:` lists for `T2` (lines 235–247) and `T6` (lines 291–300) omit mandatory files that those rows must edit to satisfy spec 4.2 and 4.3 under section 3's `no file outside Files: ONLY` rule (line 462).

### Check 2 — Dependency order

- Command: `git show 758e4dc74cdca2d54cf277f3f1014b11f15bebe9:csi-spl-doc/doc/md/spec-195-build-plan.md | sed -n '188,200p;234,316p;388,431p'` and `git show origin/master:.github/workflows/20_hub-build-deploy.yml | sed -n '59p;718p;727p'`
- Output / finding:
  - `20_hub-build-deploy.yml:59` triggers hub deploy on `csi-spl-rdb/src/sql/postgres/spool-hub/**`, and `:718`/`:727` run `do_spl_db_bootstrap` before rolling the revision on dev and prd.
  - Batch order holds: Batch 1 (`T1`, `T5`, `T9`, `T11` push 1a; `T11` push 1b once `wui-live-ws.md` is free) -> Batch 2 (`T2`, after `T1`, `T9`, and `SPL-7064`) -> Batch 3 (`T3` after `T2`, `T10` after `T2` and `T9`) -> Batch 4 (`T4` after `T2`, `T5`, `T3`; `T6` + `T8` codes beside `T4` and pushes only after `T2`, `T3`, and `T4` are served on dev and prd via `do_check_deploy_lag`, plus `T11` 1a/1b and `SPL-7064`) -> Batch 5 (`T7` after `T6` lands; `T11` push 2 after `T6` is served on dev and prd; `T12` last after `T2`–`T7` are served on dev and prd plus owner GO).
  - Order check passes.

### Check 3 — R1 (disjoint files per batch)

- Command: Python check counting duplicates per batch across all files listed in section 2.2 (lines 196–315).
- Output:
  ```text
  Batch 1: 29 files, duplicates=0 []
  Batch 2: 22 files, duplicates=0 []
  Batch 3: 25 files, duplicates=0 []
  Batch 4: 29 files, duplicates=0 []
  Batch 5: 3 files, duplicates=0 []
  ```
- Adding W2's files to `T2` (sole row in Batch 2) and W3's `csi-spl-wui/` files to `T6` (Batch 4's other row `T4` is `csi-spl-api/` only) preserves zero overlap in every batch.

### Check 4 — Cited `file:line` accuracy on base sha (`3b9ece70e`) and `origin/master` (`6622ff476`)

- Command: Python script running `git show <sha>:<path>` on every cited `file:line` across section 1.2 (lines 83–124) and section 2.2 (`20_hub-build-deploy.yml`, `rls_test.go`, `spl-lang-review-gct.func.sh`) on both `3b9ece70e188b40126784ad634336d66f93d84b6` and `origin/master` `6622ff476977b36727ce68611e6a4c629f47cfee`, plus printing each line's text.
- Output:
  ```text
  TOTAL_SITES=127 MISSING_BASE=0 DRIFTED=0
  ```
- Also checked spec drift since `3b9ece70e`:
  - `git log --oneline 3b9ece70e..origin/master -- csi-spl-doc/specs/195-message-revoke` -> empty (0 commits).
  - `git ls-tree --name-only origin/master csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1` -> `0355_join_token_channels.sql` (unchanged).
  - `git ls-remote origin 'refs/rdb-claims/*' | tail -2` -> `0356`, `0357` (claim `0357` is new since `3b9ece70e`; see N2).
- All 127 cited `file:line` references match their claimed symbols on `3b9ece70e` and have 0 drift on `origin/master` `6622ff476`.

### Check 5 — Red controls, tests, kind/vendor table, R7 reviewer, GCT language check

- Commands:
  - `cd csi-spl-orc && ENV=prd ./run -a do_spl_hub_agent_kinds`
  - `cd csi-spl-orc && for k in complex_coding simple_coding tests specs_and_docs i18n; do LANE_MIX_KIND="$k" ./run -a do_spl_lane_mix; done`
- Output:
  - `prd instance agent kinds: off [qwen], paused []` (note: `grok` is **not** off on prd).
  - `complex_coding`: `main=claude backup=agy`, `pick=claude`.
  - `simple_coding`: `main=claude backup=agy`, `pick=agy` (claude over at 95%, agy under at 5%).
  - `tests`: `main=claude backup=agy`, `pick=claude`.
  - `specs_and_docs`: `main=agy backup=claude`, `pick=agy`.
  - `i18n`: `main=agy backup=claude`, `pick=agy` (`the required language check is Google Cloud Translation (do_spl_lang_review_gct)`).
- Findings:
  - Every row carries a red control (R2) and a test column; no coding or testing row is assigned to `mistral`; `T8` (in `T6`) uses `do_spl_lang_review_gct` with `Lang-review: gct <run id>` and report under `csi-spl-wui/i18n/lang-review/<run id>.json`.
  - **Defect (W1):** The plan still records `agy` as out of quota, `grok` as off on prd, the panel as `same-vendor panel, waiver 1a7c70da` (`c-519`), T11 as `claude (agy out)`, and every row's R7 reviewer as `agy (fallback / claude waiver while agy is out)`. Waiver `1a7c70da` lapsed at ~16:25Z and both `agy` and `grok` are available.

### Check 6 — R3 (`lane-map.sh --check` per row and `do_spl_spawn_queue`)

- Commands:
  - `lane-map.sh --check <row paths> --agent a-966` for each of `T1`, `T5`, `T9`, `T11-1a`, `T11-1b`, `T2`, `T3`, `T10`, `T4`, `T6`, `T7`, `T11-2`, plus the W2 (`T2` extra) and W3 (`T6` extra) paths.
  - `cd csi-spl-orc && ./run -a do_spl_spawn_queue`
- Output:
  - **`T6` -> `rc=3`**: `csi-spl-wui/src/components/MessageCard.vue owned by c-310 c-310-c002-wui-drop-topic-page-issue-chips-in-split (changed in its worktree; no files recorded)`.
  - **W3 extra `T6` files -> `rc=3`**: `csi-spl-wui/src/components/TopicPane.vue` and `csi-spl-wui/src/types/mjs-shims.d.ts` are also owned by `c-310` (`c-310-c002-wui-drop-topic-page-issue-chips-in-split`).
  - **All other rows (`T1`, `T5`, `T9`, `T11-1a`, `T11-1b`, `T2`, `T3`, `T10`, `T4`, `T7`, `T11-2`, and W2 extra `T2` files) -> `rc=4`**: no local exit-3 collision; 14–16 remote live lanes with no recorded files (including `c-073` `c-073-c001-spl7064-land-c837-branch` and `c-502` `c-502-c002-s185-f7-docs-help`, which remain live on the other box; `git log --oneline origin/master --grep='SPL-7064'` still shows no landing commit).
  - `do_spl_spawn_queue` -> `20 queued, 0 placing (fleet main)`. None of the 20 queued rows names spec 195 or revoke (`SPL-7064` is still listed as unlanded in `HELD d26e21c8 ... waiting on SPL-7064: not landed on origin/master`). See N1.

### Check 7 — Poll block (how-to-post.md section 7)

- Command: `node --input-type=module` importing `parsePoll` and `pollProblems` from `./csi-spl-wui/src/utils/poll.mjs` against `git show 758e4dc74cdca2d54cf277f3f1014b11f15bebe9:csi-spl-doc/doc/md/spec-195-build-plan.md` (lines 734–742).
- Output:
  ```text
  pollProblems: []
  questions: 2 keys: ["A","B","C","A","B"] maxKeyLen: 1
  ```
- Both questions are radio (`multi: false`), keys are 1 character (`<= 3`), and option `(A)` is the recommended option for both Q1 and Q2 (matching lines 732, 744–750). Check 7 passes.

### Check 8 — Distribution hygiene

- Command: `git checkout -B review/a-966-spec195-seat-agy 758e4dc74cdca2d54cf277f3f1014b11f15bebe9 && cd csi-spl-iac && ./run -a do_check_dist_hygiene`
- Output:
  ```text
  ok - non-Csitea org or bank reference
  ok - personal name
  ok - literal OS user / box / AD id
  ok - personal home directory
  ok - owner mail address or domain
  ok - hidden workspace or private literal (SPL-1874)
  ok - retired relay estate (SPL-1910)
  ok - no tracked .vibe/ dir
  distribution-hygiene: clean over the tracked tree
  ```
- Check 8 passes.

## Blocking defects (`W1`–`W3`)

### W1 — Stale same-vendor / waiver `1a7c70da` / vendor availability state (plan lines 35–38, 130–158, 164–176, 470–660, 719–728)

- Plan v1.1 states:
  - lines 35–38: `agy is out of quota ... Panel: same-vendor panel, waiver 1a7c70da (claude planner, claude seat c-519 ...); grok is off on prd.`
  - lines 130–131: `ENV=prd ./run -a do_spl_hub_agent_kinds (03:52Z: off [grok,qwen], paused [])`
  - lines 136, 138, 167–168, 176: `T11` forced to `claude (agy out)`
  - lines 151–156, 164–176, 470–660: every change row's R7 reviewer carries `claude waiver while agy is out`
  - lines 719–728 (section 9 Panel): `Same-vendor panel, waiver 1a7c70da`, listing only `c-519` (`claude`, v1.1 pending).
- Reality verified at `2026-12-06T17:28Z`:
  - Owner HUM-10 announced at ~16:25Z that both `agy` and `grok` are available (ask `9d30870a`), lapsing waiver `1a7c70da` for verdicts after it (`c-003` ruling ask `1f4fa741`).
  - `ENV=prd ./run -a do_spl_hub_agent_kinds` -> `prd instance agent kinds: off [qwen], paused []`.
  - `LANE_MIX_KIND=specs_and_docs ./run -a do_spl_lane_mix` -> `pick=agy` (`main=agy backup=claude`).
  - This review is a **cross-vendor** `agy` panel seat (`a-966`).
- **Required fix:** Update Status (lines 32–38), section 2 vendor & R7 text (lines 128–158, 164–176, and briefs 3.1–3.10: drop the lapsed `claude` waiver fallback and stale `grok` off / `agy` out claims; reflect `specs_and_docs` main `agy` / backup `claude` for `T11` and cross-vendor R7 `agy` / `grok` for `claude`-authored rows), and section 9 Panel (lines 717–728: record this cross-vendor `agy` seat `a-966` alongside the v0.1/v1.0 history and note `c-519`'s v1.1 PASS was under the lapsed waiver).

### W2 — `T2`'s `Files:` list omits the core view files required for spec 4.3 view rows and topic-read blanking (plan lines 235–247, 462, 552)

- Section 3 (line 462) enforces `no file outside Files: ONLY`, and section 3.5 (line 552) points `T2` to section 2.2 batch 2 (lines 235–247).
- Spec 195 section 4.3 ("View rows") and T2 require `GET /v1/view/topics/{task_id}` to emit `revoked: {at, by, reason}` and blank `body: ""` / `files: []` for non-viewers, and `GET /v1/view/topics` to carry the opening card's `revoked_at` for the revoked badge and subject.
- Verified on `origin/master` `6622ff476`:
  - `csi-spl-api/src/go/spool-hub-api/internal/store/view.go:77` (`type TopicRow struct`), `:166` (`type ViewMsg struct`), `:257` (`Memory.ViewTopics`), `:379` (`Memory.ViewTopic`).
  - `csi-spl-api/src/go/spool-hub-api/internal/store/view_postgres.go:146` (`scanTopicRows`, called by `view_topics_head.go:133`), `:225` (`viewTopicsSQL`), `:512` (`Postgres.ViewTopic`).
  - `csi-spl-api/src/go/spool-hub-api/internal/hub/view.go:568` (`type viewTopic struct`), `:662` (`handleViewTopics`), `:1086` (`topicView`), `:1141` (`type viewMsg struct`), `:1204` (`handleViewTopic`), `:1454` (`viewMsgsIn`).
- None of those three files is listed in `T2` (lines 235–247), so `T2` cannot add `revoked` fields to `TopicRow`/`ViewMsg`/`viewTopic`/`viewMsg` or blank `body`/`files` in `GET /v1/view/topics/{task_id}` without breaking its `Files: ONLY` boundary. (Note: `api:hub/view_delta.go:118-120` already adds every `ViewChanges` row's `TaskID` and `HomeTask` to `a.tasks`, so `ChangeRevoke` works without editing `view_delta.go`.)
- **Required fix:** Add `api:store/view.go`, `api:store/view_postgres.go`, and `api:hub/view.go` to `T2`'s `Files:` list in section 2.2 batch 2 (still zero overlap: `T2` is the sole row in batch 2), and add `api:hub/view_test.go` / `api:store/view_test.go` to `T2`'s test column (section 3.5).

### W3 — `T6`'s `Files:` list omits mandatory WUI normaliser, menu component, TypeScript shims, and live-frame plumbing (plan lines 291–300, 462, 584)

- Section 2.2 batch 4 `T6` (lines 291–300, enforced by line 462 `no file outside Files: ONLY`) omits files required for `T6` to decode `revoked`, wire menu clicks, pass `pnpm run typecheck`, and update open views live:
  1. `csi-spl-wui/src/utils/view-api-core.mjs`: `normalizeTopicRow` (`:36`) and `flattenViewMessage` (`:102`, comment `:140`: `This function is allow-listed like its neighbours`). Without updating this allow-list, `revoked: {at, by, reason}` from `GET /v1/view/topics/{task_id}` and `revoked_at` on topic rows are dropped on every load and reload.
  2. `csi-spl-wui/src/components/MessageMenu.vue`: declares explicit props (`:39`), `defineEmits` (`:95`), the object passed to `msgMenuItems({...})` (`:173`), and explicit `if (id === ...)` dispatch in `choose(id)` (`:204`). Without editing it, `MessageCard.vue` cannot pass revoke options to `msgMenuItems` or receive `'revoke'` / `'revoke-topic'` events.
  3. `csi-spl-wui/src/types/mjs-shims.d.ts` (`:237` `SpoolClient`, `:329` live-ws listeners, `:915` `msgMenuItems` closed `id`/`icon` union, `:984` `topicMenuLocks`) and `csi-spl-wui/src/types/spool.ts` (`:115`, `SpoolMessage`): `pnpm run typecheck` fails if new client methods, live listeners, menu ids, lock keys, or `revoked` fields are added without updating these declarations.
  4. `csi-spl-wui/src/composables/useCardMove.ts:59` (passes `topicMenuLocks` into `MessageCard.vue`) and the non-`stores/live.ts` live frame subscribers (`csi-spl-wui/src/components/TopicPane.vue:259-260`, `csi-spl-wui/src/composables/useSpoolEvents.ts:75`, `csi-spl-wui/src/stores/channel.ts:443`) so `message_revoked` / `topic_revoked` frames redraw open channel feeds and topic panes immediately per spec 4.2.
- **Required fix:** Add these `csi-spl-wui/` files to `T6`'s `Files:` list in section 2.2 batch 4 (still zero R1 overlap: `T4` touches `csi-spl-api/` only).

## Notes (`N1`–`N3`, non-blocking)

- **N1 — Live R3 snapshot moved (`c-310` now exit 3 on `T6`):** At `2026-12-06T17:30-17:35Z`, `c-310` (`c-310-c002-wui-drop-topic-page-issue-chips-in-split`, previously in the exit-4 list at line 347) holds `csi-spl-wui/src/components/MessageCard.vue`, `TopicPane.vue`, and `types/mjs-shims.d.ts` (`rc=3`). `T6` waits for `c-310` as well as `c-073` (`SPL-7064`) if still live at batch 4 placement (section 5 item 1 already mandates `lane-map.sh --check` before each batch).
- **N2 — `refs/rdb-claims/*` moved to `0357`:** `git ls-remote origin 'refs/rdb-claims/*' | tail -1` is now `0357` (plan line 67 saw `0356`), so today's next unclaimed migration is `0358+`. Plan N1 (lines 435–436) already requires `T1` and `T9` to claim via `do_rdb_migration_next` at work time.
- **N3 — `T11` push 2 post-land R7 e2e selection:** `T11` push 2 writes `csi-spl-wui/src/public/help-md/message-actions-and-formatting.md` (a regular `.md` file, so `do_spl_review_go` accepts it as `docs-only` at `spl-review-go.func.sh:1047-1050` and `:1070`). Because the path is under `csi-spl-wui/`, the post-land R7 `do_spl_review_line_check` (`spl-review-line-check.func.sh:243`) will check `do_check_pre_push_e2e` for any selected e2e files; the `T11` brief or R7 seat should keep that in mind when running the post-land check.

## Delta review — plan v1.2 (`135f332a53c45b71d27aec03f3fed92a32b0fe21`) — PASS

- **Target:** `135f332a53c45b71d27aec03f3fed92a32b0fe21` on `refs/heads/review/c-499-spec195-build-plan-v1` (verified via `git ls-remote origin`).
- **Fast-forward & diff:** `git merge-base --is-ancestor 758e4dc74cdca2d54cf277f3f1014b11f15bebe9 135f332a53c45b71d27aec03f3fed92a32b0fe21` -> rc 0; `git show --stat 135f332a53` -> `csi-spl-doc/doc/md/spec-195-build-plan.md | 188 +++++++++++++++++++-----------` (`1 file changed, 119 insertions(+), 69 deletions(-)`).

### Resolution of v1.1 defects (`W1`–`W3`) and notes (`N1`–`N3`)

- **W1 (CLOSED):** `git show 135f332a53:csi-spl-doc/doc/md/spec-195-build-plan.md | grep -niE 'waiver|same-vendor|agy.*out|out of quota|grok|c-519|fallback'` returns only historical pre-16:25Z notes, the lapsed-waiver explanation, and `fallback_postgres.go`/`fallback_memory.go` filenames. Status (lines 32–44), section 2 vendor & R7 rules (lines 144–175), table 2.1 (lines 177–192), all briefs 3.1–3.10, and section 9 Panel (lines 763–778) are updated consistently (`T11` on `agy` / backup `claude`; every `claude`-authored change row R7 = `agy` with no `claude` waiver fallback; cross-vendor `agy` seat `a-966` recorded; `c-519` v1.1 PASS `ecbd1bbe3` verified via `git ls-remote origin '*spec195*'` and marked as not carrying the plan alone after the 16:25Z lapse).
- **W2 (CLOSED):** `T2` adds `api:store/view.go`, `api:store/view_postgres.go`, `api:hub/view.go` plus test files `api:store/view_test.go` and `api:hub/view_test.go` across section 1.2 (lines 124–126), section 2.2 batch 2 (lines 260–270), and section 3.5 test column (lines 616–618). Zero R1 overlap (batch 2 has only `T2`).
- **W3 (CLOSED):** `T6` adds `wui:utils/view-api-core.mjs`, `wui:components/MessageMenu.vue`, `wui:types/mjs-shims.d.ts`, `wui:types/spool.ts`, `wui:composables/useCardMove.ts`, `wui:components/TopicPane.vue`, `wui:composables/useSpoolEvents.ts`, and `wui:stores/channel.ts` across section 1.2 (lines 127–130) and section 2.2 batch 4 (lines 320–330). Zero R1 overlap with `T4` (`csi-spl-api/` only).
- **N1 (FOLDED IN):** Section 2.3 (lines 395–404) and section 5 item 2 (line 726) record both box reads (`c-310` on `MessageCard.vue`, `TopicPane.vue`, `mjs-shims.d.ts` and `c-073` on `MessageCard.vue`, `MessageMenu.vue`, `mjs-shims.d.ts`) and serialise `T6` after both.
- **N2 (FOLDED IN):** Section 1.1 (lines 76–80) records the 17:41Z claim high-water mark (`0358`, next `0359+`) and keeps dynamic claiming via `do_rdb_migration_next` at work time.
- **N3 (FOLDED IN):** Section 2.2 batch 5 (lines 344–347) and section 3.4 test column (lines 586–590) document the `docs-only` status of `T11` push 2 plus the post-land `WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e` check on its synced `csi-spl-wui/` copy.

### Re-verified checks on v1.2 (`135f332a53`) and `origin/master` (`aec74973b6`)

- **Cited `file:line` accuracy:**
  - `git diff --name-only 6622ff476 origin/master` -> only `csi-spl-wui/src/utils/pane-edge.mjs`, `csi-spl-wui/tests/e2e/calendar-phone-month.test.mjs`, `csi-spl-wui/tests/unit/pane-scroll.test.mjs` (0 overlap with all 127 prior sites).
  - `git log --oneline 3b9ece70e..origin/master -- csi-spl-doc/specs/195-message-revoke` -> empty (0 commits).
  - Verified all 35 newly-cited v1.2 `file:line` entries with `git show <sha>:<path>` on both `6622ff476` and `origin/master` (`aec74973b6`): `V12_SITES_CHECKED=35 DRIFTED_ON_MASTER=0` (including `spool.ts:115` -> `archived_at?: string` on `TopicRow`).
- **R1 batch disjointness:**
  - `Batch 1: 30 files, duplicates=0 []`
  - `Batch 2: 27 files, duplicates=0 []`
  - `Batch 3: 23 files, duplicates=0 []`
  - `Batch 4: 33 files, duplicates=0 []`
  - `Batch 5: 3 files, duplicates=0 []`
- **Live checks (`2026-12-06T18:35-18:37Z`):**
  - `ENV=prd ./run -a do_spl_hub_agent_kinds` -> `prd instance agent kinds: off [qwen], paused []`.
  - `LANE_MIX_KIND=<kind> ./run -a do_spl_lane_mix` -> `complex_coding` `pick=claude`, `simple_coding` `pick=agy` (`main=claude backup=agy`), `tests` `pick=claude`, `specs_and_docs` `pick=agy` (`main=agy backup=claude`), `i18n` `pick=agy` (GCT required).
  - `./run -a do_spl_spawn_queue` -> `10 queued, 1 placing (fleet main)`; none names spec 195 or revoke (`SPL-7064` still unlanded).
  - `lane-map.sh --check` on `T2` new view paths -> `rc=4` (16 remote unknown lanes, no local exit-3 collision); on `T6` full paths -> `rc=3` (`c-310` on `MessageCard.vue`, `TopicPane.vue`, `types/mjs-shims.d.ts`, consistent with section 2.3 and section 5).
  - `git ls-remote origin 'refs/rdb-claims/*' | tail -1` -> `0359` (non-blocking note: claims advanced from `0358` to `0359`; `T1` and `T9` still claim dynamically via `do_rdb_migration_next` at work time, next `0360+`).
- **Poll block:** `poll.mjs` check on `135f332a53` -> `pollProblems: []`, `questions: 2 keys: ["A","B","C","A","B"] maxKeyLen: 1`.
- **Hygiene, lint, and pre-push gate at `135f332a53` (throwaway clone):**
  - `cd csi-spl-iac && ./run -a do_check_dist_hygiene` -> rc 0 (`distribution-hygiene: clean over the tracked tree`).
  - `cd csi-spl-iac && ./run -a do_check_pre_push_lint` -> rc 0 (`lint-mdlinks`, `lint-trufflehog`, `lint-gitleaks` all PASS).
  - `cd csi-spl-iac && nice -n 19 ./run -a do_check_pre_push` -> rc 0 (`all parts PASSED -- safe to push`: `distribution-hygiene`, `stale-tree`, `owner-orders`, `commit-links`, `lint-mdlinks`, `lint-trufflehog`, `lint-gitleaks`, `csi-spl-iac` cross-tests 3/3, `typos` 0, `release-note` 4 commits).

### Signature

- **Signed:** `a-966` (`agy`, cross-vendor panel seat) — **PASS** on `135f332a53c45b71d27aec03f3fed92a32b0fe21` (`2026-12-06T18:38Z`).
