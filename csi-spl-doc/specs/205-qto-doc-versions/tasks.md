# Spec 205: Qto Document Version Control Page — Build Tasks

Authority for what is built; [spec.md](spec.md) holds the behaviour and contracts.
Version **v0.8** (2026-12-11; v0.8 moves the table registries from `V4` to `V1`, dispatch holder msg `cbd0300b`), matching `spec.md` v0.7 (cross-vendor review `c-899` W1–W9 folded; owner poll `38f19445` settled in `t1 d32ecff8` msg `30fbf1d7`: Q1 A, Q2 A, Q3 A; delta review `c-017` PASS on `88d900d4c8` and notes W1, N1–N4 folded). Epic: **SPL-2403**. Issue: **SPL-7671**.
Status vocabulary (`../README.md` §2.3): `[x]` Implemented · `[~]` Partial · `[ ]` Planned.

Every build row is one lane with **disjoint file ownership**. A row starts only after every row in its `Depends` list has landed on `origin/master` (and for DDL row `V1`, applied on dev and prd via wf 20 before `V2` rolls). Fleet `Kind:` follows `20-spawn-an-agent.md` (`complex_coding`, `simple_coding`, `tests`, `specs_and_docs`).

Execution order:
`V1 (DDL + RLS + grants)` -> `V2 (store deferred-seal sessions, compare, restore + Postgres tests)` -> in parallel: `V3 (hub API + cnf + OpenAPI)`, `V4 (move/copy/purge/repair/GC registries)` -> after `V3`: in parallel: `V5 (WUI diff utils + lazy Version Control page + mock + 19 locales + GCT review)`, `V6 (CLI verbs + desk doctree)` -> after `V5`: `V7 (Chrome e2e desktop + phone)` -> `V8 (user help doc + spec 113 link + version log)`.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`, `orc/` = `csi-spl-orc/`.

---

## Summary Table (Disjoint Lanes)

| row | title | kind | depends | status |
|---|---|---|---|---|
| **V1** | RDB migration, `workspace_doc_content_sha`, deferred-seal CHECK, RLS, immutability trigger, `label`/`label_by`/`label_at` + named index, runtime grants (no purger under Q1 A), cross-cutting table registries (RLS, cross-tenant, system-tenant, channel move/copy) | `complex_coding` | — | `[x]` Implemented (`cfd21b47bb`) |
| **V2** | Store: deferred-seal session recording (incl. `DocItemUpdateField`), lazy baseline, list (`namedOnly`), label (`label_by`/`label_at` audit), compare, whole-doc & section restore, concurrency & timing proofs | `complex_coding` | V1 | `[ ]` Planned |
| **V3** | Hub HTTP API (all 5 routes incl. `?named=1` & `PATCH` label returning `label_by`/`label_at`), `DocsWrite` restore/label gate (Q3 A), `WithDocActor`, cnf idle timeout, OpenAPI, Postgres hub tests | `complex_coding` | V2 | `[ ]` Planned |
| **V4** | Purge, `do_spl_doc_tree_repair` repair version, background idle sealer, daily bounded cursor (`<= 50` docs/tick) + single-doc lock-205 orphan snap GC (no version pruning under Q1 A) | `simple_coding` | V2 | `[ ]` Planned |
| **V5** | WUI: pure diff engine, lazy Version Control page (list + "Named only" filter + version naming, side-by-side compare, editor restore), desktop-only menu hooks, mock, 19 locales + GCT check | `complex_coding` | V3 | `[ ]` Planned |
| **V6** | CLI `spool doctree versions [--named] / version-show / version-restore` + `do_spl_desk_doctree` | `simple_coding` | V3 | `[ ]` Planned |
| **V7** | Chrome E2E verification (`qto-doc-versions.test.mjs`, desktop + phone, light/dark themes, incl. named versions & "Named only" filter) | `tests` | V5 | `[ ]` Planned |
| **V8** | User help docs (`csi-spl-doc/doc/help/docs.md`), spec 113 link line, spec 205 build log | `specs_and_docs` | V5, V6, V7 | `[ ]` Planned |

*(Owner poll `38f19445` settled in `t1 d32ecff8` msg `30fbf1d7`: **Q1 A** keep versions forever — no `spool_doc_version_purger` role/function in `V1` and no 365-day version pruning in `V4`; **Q2 A** named versions + "Named only" filter shipped in v1 across `V1`–`V8`; **Q3 A** anyone with `rbac.DocsWrite` may restore in `V3`/`V5` — no `rbac.TenantSettings` admin gate.)*

---

## Detailed Tasks

- [x] **V1 — RDB migration, deferred-seal CHECK, RLS, immutability trigger & runtime grants** (`spec.md` §2.2, §2.5, §2.6, §7 T1)
  - **Kind:** `complex_coding`
  - **Depends:** none (claim migration number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`; deploy DDL to dev & prd before `V2` rolls).
  - **Owns:**
    - `rdb/<next>_workspace_doc_versions.sql` (*new*)
    - `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql`
    - `orc/src/bash/tests/workspace-doc-versions-migration.tst.sh` (*new*)
    - `api/internal/store/rls_test.go`, `api/internal/store/crosstenant_test.go`, `api/internal/store/system_tenant_test.go`
    - `api/internal/channelmove/catalogue.go`
    - `api/internal/store/channel_move_docs_postgres.go`, `api/internal/store/channel_copy_apply_postgres.go`
  - **Scope:**
    - Create `workspace_doc_content_sha(title, body, attrs)` (built-in `sha256(bytea)`, `E'\\x00'::bytea` separator, no `pgcrypto`), `workspace_doc_item_snap`, and `workspace_doc_version` (`kind IN ('baseline','create','edit','restore_doc','restore_section','repair')`; no `'import'` until an importer exists; `label`, `label_by`, `label_at` with `workspace_doc_version_label_audit` CHECK `label = '' OR (label_by <> '' AND label_at IS NOT NULL)`; `workspace_doc_version_open_closed` CHECK enforcing `(closed_at IS NULL AND tree IS NULL) OR (closed_at IS NOT NULL AND tree IS NOT NULL AND jsonb_typeof(tree) = 'object')`; no FK on `restored_from_version`) with composite tenant FKs, `workspace_doc_version_one_open` partial unique index, list/named indexes, `ENABLE` + `FORCE` RLS (`tenant_scope`, `operator_scope`, `doc_version_select_repo`, `doc_item_snap_select_repo`, `human_lock AS RESTRICTIVE`).
    - Add `BEFORE UPDATE` immutability trigger (`workspace_doc_version_immutable`) permitting the one-time seal (`OLD.closed_at IS NULL -> NEW.closed_at IS NOT NULL`), refusing any change to columns outside `{label, label_by, label_at}` once `OLD.closed_at IS NOT NULL`, and requiring `NEW.label_by <> '' AND NEW.label_at IS NOT NULL` whenever `NEW.label IS DISTINCT FROM OLD.label` (including clearing `label` to `''`).
    - Revoke `UPDATE` on `workspace_doc_item_snap` and `DELETE` on `workspace_doc_version` from `:"runtime_role"` in `runtime-grants.sql` (no `spool_doc_version_purger` role or function under **Q1 A**, msg `30fbf1d7`; `label`/`label_by`/`label_at` columns and `workspace_doc_version_named` index included for **Q2 A**).
    - Under `SET LOCAL lock_timeout = '5s'`, idempotent, forward-only.
    - Register both tables where every tenant table is registered, in the same commit, so trunk never goes red between `V1` and `V4` (`TestCrossTenantEveryTable` and `TestCatalogueCoversEveryTenantTable` fail on a tenant table missing from them; dispatch holder `c-003` msg `cbd0300b`, moved here from `V4`): `rlsTables`, the cross-tenant seed (`seedDocVersion`) and `systemReadTables`, `TestSystemTenantRLS`, channel move catalogue (`Class: Moved, Set: "doc_id = ANY(@docs)"`), `channel_move_docs_postgres.go` (stash and copy after `workspace_doc`), `channel_copy_apply_postgres.go` (`cpCarried: false`).
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `workspace-doc-versions-migration.tst.sh` passes on Postgres 16 as non-superuser runtime & owner roles.
    - **RED controls:** (1) dropping `human_lock` leaks a restricted doc's version to another human; (2) dropping the immutability trigger permits mutating a closed version's `tree` or clearing `label` with empty `label_by`; (3) runtime role `DELETE` on `workspace_doc_version` and `UPDATE` on `workspace_doc_item_snap` are refused with `permission denied`; (4) inserting a closed version with `tree IS NULL` or open version with non-NULL `tree` is refused; (5) cross-tenant `(tenant_id, doc_id)` insert is refused by the composite FK; (6) `workspace_doc_content_sha` returns identical 64-hex digests for reordered nested/Unicode JSONB attrs.

- [ ] **V2 — Store: deferred-seal sessions, `DocItemUpdateField` recording, lazy baseline, compare & restore** (`spec.md` §2.3.1, §2.4, §3, §5, §7 T2)
  - **Kind:** `complex_coding`
  - **Depends:** `V1`
  - **Owns:**
    - `api/internal/store/workspace_doc_versions.go` (*new*: `WithDocActor`, `DocActorOf`, `docOperationalRootAttrs = {topic_id, assets, goal}`, `DocVersionsList`, `DocVersionGet`, `DocVersionCompare`, `DocVersionRestore`, `DocVersionSetLabel`, `wsDocVersionRecord`, `wsDocVersionSeal`, `wsDocVersionEnsureBaseline`, calls SQL `workspace_doc_content_sha`)
    - `api/internal/store/workspace_doc_versions_test.go` (*new*, Postgres)
    - `api/internal/store/workspace_docs.go` (wire `DocCreate` v1 open session)
    - `api/internal/store/workspace_docs_ops.go` (take `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` right after `lock(113, shared)` and before item UPDATE in `DocItemUpdateField` — matching `editDocLock`'s `wsDocPlant.rowLocks` statement, §3.3 — and record versions directly inside `DocItemUpdateField` using `DocActorOf(ctx)` -> `HumanOf(ctx)` -> `"hub"` so zero drift occurs between V2 and V3; wire `add`, `move`, `deleteSubtree`; exempt root `attrs` writes whose stripped `docOperationalRootAttrs` did not change)
    - `api/internal/store/workspace_docs_kinds.go` (wire `rename` into session recording)
  - **Scope:**
    - Implement deferred-seal session state machine (§3.1: `tree = NULL` while open -> O(1) fold; materialize `tree`, `summary`, and missing `item_snap` once on seal via `workspace_doc_content_sha`) under deadlock-free lock order (§3.3); emit structured `doc.version.seal` log `{doc_id, version_no, items, seal_ms, trigger}` on every seal.
    - Implement lazy baseline snapshot (`kind = 'baseline'`, `closed_at = greatest(doc.updated_at, max(item.updated_at))`) on first content write to pre-existing docs (§2.4).
    - Implement `DocVersionCompare` (supports comparing against live open `tree = NULL` session via `workspace_doc_item`, section alignment by `item.id`, authoritative outline derivation via `outlineOf`/`authorOutline`, 6-state classification, batched `item_snap` fetch only for changed sections when `unchanged=false`).
    - Implement `DocVersionsList` (supporting `namedOnly` filter for **Q2 A**, msg `30fbf1d7`) and `DocVersionSetLabel` stamping `label_by = actor` and `label_at = now()` on every set, rename, or clear, acquiring `lock(113, shared)` -> `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` -> `lock(205, exclusive)` when sealing an open version (else `lock(205, exclusive)`), ensuring concurrent folds cleanly open `v + 1` and concurrent deletes never deadlock.
    - Implement conflict-free whole-doc restore (§5.2) and single-section restore (§5.3: preamble, live item, deleted subtree re-insertion + nearest surviving ancestor fallback, `422 item_not_in_version`), `head_token` optimistic concurrency (`412 ErrDocStale` on both structural and text edits), preserving live `restricted_to_human`, `namespace_id`, and `docOperationalRootAttrs` (`topic_id`, `assets`, `goal`).
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `go test -race ./internal/store -run 'WorkspaceDoc'` passes on testkit Postgres; `SPOOL_TEST_WSDOC_TIMING_GATE=1 go test ./internal/store -run 'TestWorkspaceDocTiming|TestWorkspaceDocVersionSealTiming'` stays green: spec 113's 50 ms ceiling at 11,111 items, **enforced opt-in 500-item seal `< 50 ms` median** (a red on a loaded runner means re-measure on a quiet box first, as in spec 113's timing test), and printed-only 11,111-item seal.
    - **RED controls:** (1) latest version tree (materialized on seal and read live) == live `workspace_doc_item` after a text edit via `DocItemUpdateField` (disabling `DocItemUpdateField` recording turns test red); (2) disabling `head_token` `edit_count` check lets a restore silently overwrite a concurrent text-only edit (test fails); (3) removing `goal` from `docOperationalRootAttrs` fails the goal-binding exemption & restore-preservation case; (4) 8-writer concurrent test mixing adds/moves/deletes/text edits/restores/label-seals proves `deadlocks == 0`, `lock_waits > 0`, and reconstructed latest version == live `workspace_doc_item`; (5) post-restore tree passes spec 113 I1–I6 check; (6) Go store seal and direct SQL `workspace_doc_content_sha` produce byte-identical shas on nested/Unicode attrs; **(7) delete-vs-sealer deadlock red control:** a sealing save racing a plain `DELETE FROM workspace_doc` WITHOUT `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` first raises PostgreSQL `40P01` deadlock (red), and commits cleanly WITH `FOR KEY SHARE` before the item UPDATE (green), with a save racing a committed delete returning `404` (`ErrDocNotFound`), never `500`.

- [ ] **V3 — Hub HTTP API, `WithDocActor`, cnf idle timeout & OpenAPI** (`spec.md` §3.1, §5.5, §6.1, §7 T4)
  - **Kind:** `complex_coding`
  - **Depends:** `V2`
  - **Owns:**
    - `api/internal/hub/wsdoc_versions.go` (*new*: 5 handlers, `actor_name` lookup, validation, error mapping)
    - `api/internal/hub/wsdoc_versions_test.go` (*new*, Postgres)
    - `api/internal/hub/wsdoc_tree.go` (register 5 routes in `routeDocTree`, attach `store.WithDocActor(ctx, c.who)` in `docTreeCaller`, add version methods to `docTreeStore` interface)
    - `api/internal/hub/openapi.json` (document all 5 operations)
    - `api/internal/config/config.go` (`SPOOL_HUB_DOC_VERSION_IDLE`, Go duration, default `10m`, range `1m..24h`)
    - `csi-spl-cnf/csi-spl/all.env.yaml` + re-rendered `*.tfvars` via `do_tpl_gen` (`env.hub.env.SPOOL_HUB_DOC_VERSION_IDLE: "10m"`)
  - **Scope:**
    - Wire all 5 routes: `GET .../versions` (with `?named=1` filter, **Q2 A**), `GET .../versions/{v}`, `GET .../versions/compare`, `POST .../versions/{v}/restore`, and `PATCH .../versions/{v}` (**Q2 A**, msg `30fbf1d7`, returning `label_by` and `label_at`, also included in `VersionMeta`).
    - Enforce `docTreeCaller(rbac.DocsRead)` on GETs and `docTreeCaller(rbac.DocsWrite)` on restore and label (**Q3 A**, msg `30fbf1d7` — anyone who can edit may restore; no `rbac.TenantSettings` admin gate), plus `DocHeadOf` and `fs=repo` write refusal (`403 repo_docs_read_only`).
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `go test -race ./internal/hub -run 'WorkspaceDoc|DocVersion'` passes on Postgres (covering `?named=1`, `PATCH` label on open & closed versions, and non-admin `DocsWrite` editor restore succeeding `200 OK`); `ENV=dev ./run -a do_tpl_gen && git diff --exit-code` clean.
    - **RED controls:** (1) removing `docTreeHuman` exposes restricted doc history to another member (`404` test fails); (2) removing `DocsWrite` gate lets `demo_user` restore or label (`403` test fails); (3) concurrent text edit makes restore return `412 stale_rev`.

- [ ] **V4 — Cross-cutting registries: RLS tests, channel move/copy, purge, tree repair & lock-205 orphan snap GC** (`spec.md` §2.5, §2.6, §7 T3)
  - **Kind:** `simple_coding`
  - **Depends:** `V2`
  - **Owns:** (the table registries moved to `V1`, msg `cbd0300b`)
    - `api/internal/channelmove/catalogue_test.go`, `api/internal/store/channel_move_docs_postgres_test.go`, `api/internal/store/channel_copy_apply_postgres_test.go` (version rows carried by a move, none by a copy)
    - `api/internal/store/workspace_doc_versions_gc.go` + `_test.go` (*new*: defensive daily bounded cursor `<= 50` docs/tick + single-doc `DocVersionGCOrphanSnapsForDoc` per-doc lock-205 `pg_try_advisory_xact_lock` orphan `item_snap` GC with 1 h grace; no time/count version pruning under **Q1 A**, msg `30fbf1d7`)
    - `orc/src/bash/run/spl-workspace-docs-purge.func.sh`, `orc/src/bash/tests/spl-workspace-docs-purge.tst.sh`
    - `orc/src/bash/run/spl-doc-tree-repair.func.sh`, `orc/src/bash/tests/spl-doc-tree-repair.tst.sh`
  - **Scope:**
    - Register `workspace_doc_version` and `workspace_doc_item_snap` in the purge checks (the RLS, cross-tenant, system-tenant, channel move and copy registries landed in `V1`); prove a channel move carries the version rows and a copy carries none.
    - Update `spl-doc-tree-repair.func.sh` to acquire **`pg_advisory_xact_lock(hashtextextended(:'doc', 113))` EXCLUSIVE BEFORE** its `workspace_doc FOR UPDATE` (`:89`, matching `wsDocTx.lock` so no `113`-shared sealer can deadlock on FK `FOR KEY SHARE`, §3.3); snapshot pre-repair items before step 1 and, when `:changed` is true, acquire lock 205, seal any open version from pre-repair items, and insert a sealed `kind = 'repair'` version using `workspace_doc_content_sha(...)` (0 spurious content diffs; no-op on `DRY_RUN=1`).
    - Add background idle sealer pass (**one short tx per doc**, up to 50 idle open docs/tick, non-blocking `pg_try_advisory_xact_lock_shared(113) -> SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE NOWAIT -> pg_try_advisory_xact_lock(205)`, skips busy/deleted doc — preventing the N1 three-way delete cycle too, `trigger = "bg_idle"`) and defensive lock-205-serialized orphan `workspace_doc_item_snap` GC (**daily** 24 h cadence, hard cap **`<= 50` docs/tick** ordered by `doc_id > cursor` with in-memory cursor wrap over docs with snaps, plus single-doc `DocVersionGCOrphanSnapsForDoc` for post-delete operator cleanup; 1 h grace, skips busy doc via `pg_try_advisory_xact_lock`; no automatic version pruning under **Q1 A**, msg `30fbf1d7`).
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `spl-workspace-docs-purge.tst.sh`, `spl-doc-tree-repair.tst.sh`, `workspace_doc_versions_gc_test.go`, and `TestRLSCoversEveryTenantTable` pass.
    - **RED controls:** (1) omitting either table from the purge export fails `spl-workspace-docs-purge.tst.sh`; (2) planted GC race (writer reverting to an > 1 h-old unreferenced snap via `ON CONFLICT DO NOTHING` racing GC with lock 205 skipped) produces a dangling `content_sha` (red), passes with lock 205 (green); (3) skipping the `repair` version in `spl-doc-tree-repair.func.sh` leaves latest version tree != repaired live tree (red); repair on a doc with unchanged content produces 0 new `item_snap` rows and 0 content diffs; background idle sealer seals an open version older than `idle_window` in one short tx/doc (skipping a busy doc) and logs `doc.version.seal` with `trigger=bg_idle`; **(4) repair-vs-sealer deadlock red control:** a sealing save holding `205` and inserting into `item_snap`/`version` racing `spl-doc-tree-repair` WITHOUT `lock(113, exclusive)` raises PostgreSQL `40P01` deadlock (red), and commits cleanly WITH `lock(113, exclusive)` before `workspace_doc FOR UPDATE` (green).

- [ ] **V5 — WUI: diff engine, lazy Version Control page, desktop-only entry points, mock & 19 locales** (`spec.md` §4, §6.2, §6.3, §6.4, §7 T5)
  - **Kind:** `complex_coding`
  - **Depends:** `V3`
  - **Owns:**
    - `wui/src/utils/doc-version-diff.mjs` (*new*)
    - `wui/src/components/workspace-docs/-doc-versions-api.ts` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersions.vue` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersionList.vue` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersionCompare.vue` (*new*)
    - `wui/src/components/workspace-docs/-doc-file-items.ts` (`DocPageView = 'doc' | 'grid' | 'versions'`, `versions` as action entry omitted on phone or when `view === 'versions'`, radios unchecked while `view === 'versions'`)
    - `wui/src/components/workspace-docs/QtoFileTree.vue` (add `useMobileStack` import; hide `versions` menu entry when `drilling.value || stack.isMobile.value`)
    - `wui/src/components/workspace-docs/WorkspaceDocsLayout.vue`
    - `wui/src/components/workspace-docs/WorkspaceDocsPage.vue`
    - `wui/src/components/workspace-docs/-doctree-mock.ts`
    - `wui/tests/unit/doc-version-diff.test.mjs` (*new*), `wui/tests/unit/doc-file-items.test.mjs` (*extended*), `wui/tests/unit/doc-versions-chunk.test.mjs` (*new*)
    - `wui/i18n/locales/*.json` (all 19 locales + `do_spl_lang_review_gct` report, `Lang-review: gct <run id>`, so `i18n-parity` and `i18n-no-raw-text` stay green on trunk)
  - **Scope:**
    - Build pure diff utility (line + word LCS, 50k char / 4k token work cap, unchanged band collapse, meta attrs diff).
    - Build lazy-loaded `WorkspaceDocVersions.vue`, `WorkspaceDocVersionList.vue`, `WorkspaceDocVersionCompare.vue` (Old left / New right, 6 status badges with icon + text + dark/light tokens, restore whole doc & section dialogs, stale-rev reload banner, missing-media placeholder, `"Name version"` `UiDialog` + `"Named only"` list filter per **Q2 A**, and restore/name buttons gated on `DocsWrite` per **Q3 A** — hidden for read-only users and `fs=repo`, msg `30fbf1d7`).
    - Gate right-click `QtoFileTree` entry (`useMobileStack()` + `drilling`) and `WorkspaceDocFileMenu` action entry strictly to desktop; render desktop-only notice without loading `WorkspaceDocVersions` on phone (`<= 820 px`).
    - Add all `ws_doctree.versions.*` and `ws_doctree.doc_menu.versions` keys across all 19 locales and pass `do_spl_lang_review_gct` (`Lang-review: gct <run id>`).
  - **Done & RED/GREEN controls:**
    - `pnpm run typecheck`, `pnpm run lint`, `pnpm run test:unit`, `do_spl_lang_review_gct`, and `nuxt generate` initial-chunk budget (0 B initial JS delta; ~60 keys / ~1.2 KB gz in active-locale chunk) all pass.
    - **RED controls:** (1) adding a static import of `WorkspaceDocVersions.vue` in `WorkspaceDocsPage.vue` fails `doc-versions-chunk.test.mjs`; (2) `docFileItems('doc', false, { desktop: false })` returning `versions` or checking `view_doc` while `view === 'versions'` fails `doc-file-items.test.mjs`; (3) swapping `<del>`/`<ins>` fails `doc-version-diff.test.mjs`.

- [ ] **V6 — CLI `spool doctree` version verbs & `do_spl_desk_doctree`** (`spec.md` §6.1)
  - **Kind:** `simple_coding`
  - **Depends:** `V3`
  - **Owns:**
    - `api/cmd/spool/doctree.go`, `api/cmd/spool/doctree_help.go`
    - `api/cmd/spool/doctree_versions.go`, `api/cmd/spool/doctree_versions_test.go` (*new*)
    - `orc/src/bash/run/spl-desk-doctree.func.sh`, `orc/src/bash/tests/doctree-versions-verb.tst.sh` (*new*)
  - **Scope:**
    - Add `versions` (with `--named` filter for **Q2 A**, msg `30fbf1d7`), `version-show`, and `version-restore` verbs to `spool doctree`.
    - Register `versions` and `version-show` as read verbs and `version-restore` as a `DRY_RUN=1`-default writing verb in `do_spl_desk_doctree`.
  - **Done & RED/GREEN controls:**
    - `go test ./cmd/spool/ -run TestDocTreeVersion` and `doctree-versions-verb.tst.sh` pass against stub hub.
    - **RED control:** running `do_spl_desk_doctree` with `version-restore` and unset `DRY_RUN` must refuse to write; passing an 8-hex short doc/item id must fail before any hub call (`SPL-5338`).

- [ ] **V7 — Chrome E2E verification (desktop + phone) & theme/accessibility audit** (`spec.md` §4, §7 T6)
  - **Kind:** `tests`
  - **Depends:** `V5`
  - **Owns:**
    - `wui/tests/e2e/qto-doc-versions.test.mjs` (*new*)
  - **Scope:**
    - Drive generated mock bundle in headless Chrome at desktop (`1280×800`) and phone (`390×844`) viewports in both light and dark themes.
    - Verify right-click tree menu, doc header menu, version list selection, naming a version + `"Named only"` filter (**Q2 A**, msg `30fbf1d7`), auto-swap (old left / new right), word-level `<del>`/`<ins>` diff, Added/Deleted/Moved badges, unchanged band expand, single-section restore, whole-doc restore, stale `head_token` conflict banner, and strict phone exclusion (menu omission + desktop-only notice + 0 requests for `WorkspaceDocVersions` chunk).
  - **Done & RED/GREEN controls:**
    - `BASE_URL=<generated bundle> pnpm run test:e2e -- qto-doc-versions` green; `pnpm run test:unit` green (including `font-size.test.mjs` and `focus-tokens.test.mjs`).
    - **RED controls:** (1) showing `versions` menu item at `390×844` turns the phone e2e red; (2) mutating mock state before restore turns the stale-conflict test red if `head_token` is not sent.

- [ ] **V8 — User help documentation & spec cross-link** (`spec.md` §0, §4)
  - **Kind:** `specs_and_docs`
  - **Depends:** `V5`, `V6`, `V7` (and `a-443` landed on `113-workspace-docs-qto/spec.md`)
  - **Owns:**
    - `csi-spl-doc/doc/help/docs.md` (document desktop-only Version control page, session grouping, forever retention, named versions + `"Named only"` filter, side-by-side compare, and editor restore per msg `30fbf1d7`)
    - `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` (one link line to `../205-qto-doc-versions/spec.md`)
    - `csi-spl-doc/specs/205-qto-doc-versions/spec.md` + `tasks.md` (mark build rows `[x]` with landing shas)
  - **Done:** `cd csi-spl-iac && ./run -a do_check_dist_hygiene` green; `cd csi-spl-orc && ./run -a do_check_fleet_rules_drift` green; relative links verified.

<!-- version: 0.8 · updated: 2026-12-11 · last-edit: 2026-12-11T10:30:00Z -->
