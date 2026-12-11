# Spec 205: Qto Document Version Control Page — Build Tasks

Authority for what is built; [spec.md](spec.md) holds the behaviour and contracts.
Version **v0.1** (2026-12-11), matching `spec.md` v0.1. Epic: **SPL-2403**. Issue: **SPL-7671**.
Status vocabulary (`../README.md` §2.3): `[x]` Implemented · `[~]` Partial · `[ ]` Planned.

Every build row is one lane with **disjoint file ownership**. A row starts only after every row in its `Depends` list has landed on `origin/master` (and for DDL row `V1`, applied on dev and prd via wf 20 before `V2` rolls). Fleet `Kind:` follows `20-spawn-an-agent.md` (`complex_coding`, `simple_coding`, `specs_and_docs`).

Execution order:
`V1 (DDL + RLS + grants)` -> `V2 (store sessions, compare, restore + Postgres tests)` -> in parallel: `V3 (hub API + OpenAPI)`, `V4 (move/copy/purge/sweep registries)` -> after `V3`: in parallel: `V5 (WUI diff utils + lazy Version Control page + mock + 19 locales + GCT review)`, `V6 (CLI verbs + desk doctree)` -> after `V5`: `V7 (Chrome e2e desktop + phone)` -> `V8 (user help doc + spec 113 link + version log)`.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`, `orc/` = `csi-spl-orc/`.

---

## Summary Table (Disjoint Lanes)

| row | title | kind | depends | status |
|---|---|---|---|---|
| **V1** | RDB migration, RLS policies, immutability trigger, runtime grants | `complex_coding` | — | `[ ]` Planned |
| **V2** | Store: session recording, lazy baseline, compare, whole-doc & section restore, concurrency proof | `complex_coding` | V1 | `[ ]` Planned |
| **V3** | Hub HTTP API routes, cnf idle timeout, OpenAPI, Postgres hub tests | `complex_coding` | V2 | `[ ]` Planned |
| **V4** | Cross-cutting registries: RLS tests, channel move/copy, workspace docs purge, orphan snap GC | `simple_coding` | V2 | `[ ]` Planned |
| **V5** | WUI: pure diff engine, lazy Version Control page (list, side-by-side compare, restore), desktop-only menu hooks, mock, 19 locales + GCT check | `complex_coding` | V3 | `[ ]` Planned |
| **V6** | CLI `spool doctree versions / version-show / version-restore` + `do_spl_desk_doctree` | `simple_coding` | V3 | `[ ]` Planned |
| **V7** | Chrome E2E verification (`qto-doc-versions.test.mjs`, desktop + phone, light/dark themes) | `tests` | V5 | `[ ]` Planned |
| **V8** | User help docs (`csi-spl-doc/doc/help/docs.md`), spec 113 link line, spec 205 build log | `specs_and_docs` | V5, V6, V7 | `[ ]` Planned |

*(If owner selects **Q1 B** 365-day pruning, `V1` adds the `spool_doc_version_purger` `SECURITY DEFINER` function and `V4` wires its bounded sweep pass. If **Q2 B** omits named versions in v1, `V3`/`V5` skip `PATCH /versions/{v}` and the "Named only" UI filter while keeping `label` defaulted empty in `V1`. If **Q3 B** restricts restore to admins, `V3` checks `rbac.Admin` / `rbac.TenantSettings` on `POST .../restore` and `V5` reflects it.)*

---

## Detailed Tasks

- [ ] **V1 — RDB migration, RLS, immutability trigger & runtime grants** (`spec.md` §2.2, §2.5, §2.6, §7 T1)
  - **Kind:** `complex_coding`
  - **Depends:** none (claim migration number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`; deploy DDL to dev & prd before `V2` rolls).
  - **Owns:**
    - `rdb/<next>_workspace_doc_versions.sql` (*new*)
    - `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql`
    - `orc/src/bash/tests/workspace-doc-versions-migration.tst.sh` (*new*)
  - **Scope:**
    - Create `workspace_doc_item_snap` and `workspace_doc_version` with composite tenant FKs, `workspace_doc_version_one_open` partial unique index, list/named indexes, `ENABLE` + `FORCE` RLS (`tenant_scope`, `operator_scope`, `doc_version_select_repo`, `doc_item_snap_select_repo`, `human_lock AS RESTRICTIVE`).
    - Add `BEFORE UPDATE` immutability trigger (`workspace_doc_version_immutable`) refusing any change to non-`label` columns once `OLD.closed_at IS NOT NULL`.
    - Revoke `UPDATE` on `workspace_doc_item_snap` and `DELETE` on `workspace_doc_version` from `:"runtime_role"` in `runtime-grants.sql`.
    - Under `SET LOCAL lock_timeout = '5s'`, idempotent, forward-only.
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `workspace-doc-versions-migration.tst.sh` passes on Postgres 16 as non-superuser runtime & owner roles.
    - **RED controls:** (1) dropping `human_lock` leaks a restricted doc's version to another human; (2) dropping the immutability trigger permits mutating a closed version's `tree`; (3) runtime role `DELETE` on `workspace_doc_version` and `UPDATE` on `workspace_doc_item_snap` are refused with `permission denied`; (4) cross-tenant `(tenant_id, doc_id)` insert is refused by the composite FK.

- [ ] **V2 — Store: editing-session recording, lazy baseline, compare & restore** (`spec.md` §2.4, §3, §5, §7 T2)
  - **Kind:** `complex_coding`
  - **Depends:** `V1`
  - **Owns:**
    - `api/internal/store/workspace_doc_versions.go` (*new*: `DocVersionsList`, `DocVersionGet`, `DocVersionCompare`, `DocVersionRestore`, `DocVersionSetLabel`, `wsDocVersionRecord`, `wsDocVersionEnsureBaseline`, canonical SHA-256 helper)
    - `api/internal/store/workspace_doc_versions_test.go` (*new*, Postgres)
    - `api/internal/store/workspace_docs.go` (wire `DocCreate` v1 open session)
    - `api/internal/store/workspace_docs_ops.go` (add `DocItemUpdateFieldBy` taking `actor` and recording session; wire `add`, `move`, `deleteSubtree`; skip operational root-attrs-only writes)
    - `api/internal/store/workspace_docs_kinds.go` (wire `rename` into session recording)
  - **Scope:**
    - Implement session boundary state machine (§3.1) using configurable `idleWindow` (default 10 min) under deadlock-free lock order (`lock(113)` -> row locks -> `lock(205)`).
    - Implement lazy baseline snapshot (`kind = 'baseline'`) on first write to pre-existing docs (§2.4).
    - Implement `DocVersionCompare` (section alignment by `item.id`, authoritative outline derivation via `outlineOf`/`authorOutline`, 6-state classification, batched `item_snap` fetch only for changed sections when `unchanged=false`).
    - Implement conflict-free whole-doc restore (§5.2) and single-section restore (§5.3: preamble, live item, deleted subtree re-insertion + nearest surviving ancestor fallback, `422 item_not_in_version`), `head_token` optimistic concurrency (`412 ErrDocStale` on both structural and text edits), preserving live `restricted_to_human`, `namespace_id`, root `attrs.topic_id`, and `attrs.assets`.
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `go test -race ./internal/store -run 'WorkspaceDoc'` passes on testkit Postgres; existing `TestWorkspaceDocProperty`, `TestWorkspaceDocConcurrent`, and `TestWorkspaceDocTiming` remain green within spec 113 ceilings.
    - **RED controls:** (1) disabling `head_token` `edit_count` check lets a restore silently overwrite a concurrent text-only edit (test fails); (2) 8-writer concurrent test mixing adds/moves/deletes/text edits/restores proves `deadlocks == 0`, `lock_waits > 0`, and reconstructed latest version == live `workspace_doc_item`; (3) post-restore tree passes spec 113 I1–I6 check; (4) `DocLock` and root `attrs.topic_id` edits create zero versions.

- [ ] **V3 — Hub HTTP API, cnf idle timeout & OpenAPI** (`spec.md` §3.1, §5.5, §6.1, §7 T4)
  - **Kind:** `complex_coding`
  - **Depends:** `V2`
  - **Owns:**
    - `api/internal/hub/wsdoc_versions.go` (*new*: 5 handlers, `actor_name` lookup, validation, error mapping)
    - `api/internal/hub/wsdoc_versions_test.go` (*new*, Postgres)
    - `api/internal/hub/wsdoc_tree.go` (register 5 routes in `routeDocTree`, pass `c.who` to `DocItemUpdateFieldBy` in `handleDocTreeEdit`, add version methods to `docTreeStore` interface)
    - `api/internal/hub/openapi.json` (document all 5 operations)
    - `api/internal/config/config.go` (`SPOOL_HUB_DOC_VERSION_IDLE`, Go duration, default `10m`, range `1m..24h`)
    - `csi-spl-cnf/csi-spl/all.env.yaml` + re-rendered `*.tfvars` via `do_tpl_gen` (`env.hub.env.SPOOL_HUB_DOC_VERSION_IDLE: "10m"`)
  - **Scope:**
    - Wire `GET .../versions`, `GET .../versions/{v}`, `GET .../versions/compare`, `POST .../versions/{v}/restore`, and (`[Q2 A]`) `PATCH .../versions/{v}`.
    - Enforce `docTreeCaller(rbac.DocsRead)` on GETs and `docTreeCaller(rbac.DocsWrite)` (or admin per `[Q3]`) on restore/label, plus `DocHeadOf` and `fs=repo` write refusal (`403 repo_docs_read_only`).
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `go test -race ./internal/hub -run 'WorkspaceDoc|DocVersion'` passes on Postgres; `ENV=dev ./run -a do_tpl_gen && git diff --exit-code` clean.
    - **RED controls:** (1) removing `docTreeHuman` exposes restricted doc history to another member (`404` test fails); (2) removing `DocsWrite` gate lets `demo_user` restore (`403` test fails); (3) concurrent text edit makes restore return `412 stale_rev`.

- [ ] **V4 — Cross-cutting registries: RLS tests, channel move/copy, purge & orphan snap GC** (`spec.md` §2.5, §2.6, §7 T3)
  - **Kind:** `simple_coding`
  - **Depends:** `V2`
  - **Owns:**
    - `api/internal/store/rls_test.go`, `api/internal/store/crosstenant_test.go`, `api/internal/store/system_tenant_test.go`
    - `api/internal/channelmove/catalogue.go`, `api/internal/channelmove/catalogue_test.go`
    - `api/internal/store/channel_move_docs_postgres.go`, `api/internal/store/channel_move_docs_postgres_test.go`
    - `api/internal/store/channel_copy_apply_postgres.go`, `api/internal/store/channel_copy_apply_postgres_test.go`
    - `api/internal/store/workspace_doc_versions_gc.go` + `_test.go` (*new*: chunked orphan `item_snap` GC with 1 h grace; plus 365 d version pruning only if `[Q1 B]`)
    - `orc/src/bash/run/spl-workspace-docs-purge.func.sh`, `orc/src/bash/tests/spl-workspace-docs-purge.tst.sh`
  - **Scope:**
    - Register `workspace_doc_version` and `workspace_doc_item_snap` in all tenant RLS, cross-tenant, system-tenant, channel move (`Moved`), channel copy (`cpCarried: false`), and purge checks.
    - Add bounded orphan `workspace_doc_item_snap` GC pass (1 h grace) to the hub retention sweep.
  - **Done & RED/GREEN controls:**
    - `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `spl-workspace-docs-purge.tst.sh` and `TestRLSCoversEveryTenantTable` pass.
    - **RED controls:** (1) omitting either table from `rlsTables` or `catalogue.go` fails the registry tests; (2) GC test proves an unreferenced snap older than 1 h is deleted while a snap referenced by any version or younger than 1 h is kept.

- [ ] **V5 — WUI: diff engine, lazy Version Control page, desktop-only entry points & mock** (`spec.md` §4, §6.2, §6.3, §7 T5)
  - **Kind:** `complex_coding`
  - **Depends:** `V3`
  - **Owns:**
    - `wui/src/utils/doc-version-diff.mjs` (*new*)
    - `wui/src/components/workspace-docs/-doc-versions-api.ts` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersions.vue` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersionList.vue` (*new*)
    - `wui/src/components/workspace-docs/WorkspaceDocVersionCompare.vue` (*new*)
    - `wui/src/components/workspace-docs/-doc-file-items.ts`
    - `wui/src/components/workspace-docs/QtoFileTree.vue`
    - `wui/src/components/workspace-docs/WorkspaceDocsLayout.vue`
    - `wui/src/components/workspace-docs/WorkspaceDocsPage.vue`
    - `wui/src/components/workspace-docs/-doctree-mock.ts`
    - `wui/tests/unit/doc-version-diff.test.mjs` (*new*), `wui/tests/unit/doc-file-items.test.mjs` (*extended*), `wui/tests/unit/doc-versions-chunk.test.mjs` (*new*)
    - `wui/i18n/locales/*.json` (all 19 locales + `do_spl_lang_review_gct` report, `Lang-review: gct <run id>`, so `i18n-parity` and `i18n-no-raw-text` stay green on trunk)
  - **Scope:**
    - Build pure diff utility (line + word LCS, 50k char / 4k token work cap, unchanged band collapse, meta attrs diff).
    - Build lazy-loaded `WorkspaceDocVersions.vue`, `WorkspaceDocVersionList.vue`, `WorkspaceDocVersionCompare.vue` (Old left / New right, 6 status badges with icon + text + dark/light tokens, restore whole doc & section dialogs, stale-rev reload banner, missing-media placeholder, optional label dialog under `[Q2 A]`).
    - Gate right-click `QtoFileTree` entry and `WorkspaceDocFileMenu` entry strictly to desktop (`!stack.isMobile.value && !drilling.value`); render desktop-only notice without loading `WorkspaceDocVersions` on phone (`<= 820 px`).
    - Add all `ws_doctree.versions.*` and `ws_doctree.doc_menu.versions` keys across all 19 locales and pass `do_spl_lang_review_gct` (`Lang-review: gct <run id>`).
  - **Done & RED/GREEN controls:**
    - `pnpm run typecheck`, `pnpm run lint`, `pnpm run test:unit`, `do_spl_lang_review_gct`, and `nuxt generate` initial-chunk budget (0 B delta) all pass.
    - **RED controls:** (1) adding a static import of `WorkspaceDocVersions.vue` in `WorkspaceDocsPage.vue` fails `doc-versions-chunk.test.mjs`; (2) `docFileItems('doc', false, { desktop: false })` returning `versions` fails `doc-file-items.test.mjs`; (3) swapping `<del>`/`<ins>` fails `doc-version-diff.test.mjs`.

- [ ] **V6 — CLI `spool doctree` version verbs & `do_spl_desk_doctree`** (`spec.md` §6.1)
  - **Kind:** `simple_coding`
  - **Depends:** `V3`
  - **Owns:**
    - `api/cmd/spool/doctree.go`, `api/cmd/spool/doctree_help.go`
    - `api/cmd/spool/doctree_versions.go`, `api/cmd/spool/doctree_versions_test.go` (*new*)
    - `orc/src/bash/run/spl-desk-doctree.func.sh`, `orc/src/bash/tests/doctree-versions-verb.tst.sh` (*new*)
  - **Scope:**
    - Add `versions`, `version-show`, and `version-restore` verbs to `spool doctree`.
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
    - Verify right-click tree menu, doc header menu, version list selection & auto-swap (old left / new right), word-level `<del>`/`<ins>` diff, Added/Deleted/Moved badges, unchanged band expand, single-section restore, whole-doc restore, stale `head_token` conflict banner, and strict phone exclusion (menu omission + desktop-only notice + 0 requests for `WorkspaceDocVersions` chunk).
  - **Done & RED/GREEN controls:**
    - `BASE_URL=<generated bundle> pnpm run test:e2e -- qto-doc-versions` green; `pnpm run test:unit` green (including `font-size.test.mjs` and `focus-tokens.test.mjs`).
    - **RED controls:** (1) showing `versions` menu item at `390×844` turns the phone e2e red; (2) mutating mock state before restore turns the stale-conflict test red if `head_token` is not sent.

- [ ] **V8 — User help documentation & spec cross-link** (`spec.md` §0, §4)
  - **Kind:** `specs_and_docs`
  - **Depends:** `V5`, `V6`, `V7` (and `a-443` landed on `113-workspace-docs-qto/spec.md`)
  - **Owns:**
    - `csi-spl-doc/doc/help/docs.md` (document desktop-only Version control page, session grouping, side-by-side compare, and restore)
    - `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` (one link line to `../205-qto-doc-versions/spec.md`)
    - `csi-spl-doc/specs/205-qto-doc-versions/spec.md` + `tasks.md` (mark build rows `[x]` with landing shas)
  - **Done:** `cd csi-spl-iac && ./run -a do_check_dist_hygiene` green; `cd csi-spl-orc && ./run -a do_check_fleet_rules_drift` green; relative links verified.

<!-- version: 0.1.0 · updated: 2026-12-11 · last-edit: 2026-12-11T01:29:00Z -->
