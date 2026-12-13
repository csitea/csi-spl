# Tasks: multi-project lifecycle per workspace (spec 173)

**Feature**: `csi-spl-doc/specs/173-multi-project-lifecycle` | **Spec**: [spec.md](spec.md) | **Plan**: [plan.md](plan.md)
**Epic**: SPL-5152 | **Issue of this plan**: SPL-7847 | **Priority**: 4 (queued 1–2 rows at a time behind bugs and refactoring)

Version 0.2, 2026-12-13, by a-564 (agy), folds R7 review `c-571@sat` W1–W3 and
N1–N4. Measured on `origin/master` `c35d7c1f8d`. Builds on
[spec-173-build-plan.md](../../doc/md/spec-173-build-plan.md) v0.3 (`A00`–`C07`),
prepends `T01` as the smallest owner-visible slice, and splits `C02`
(`T20a`/`T20b`) and `C05` (`T22a`/`T22b`) so every row stays `<= 1 day` (26
rows total).
Paths: `api:` = `csi-spl-api/src/go/spool-hub-api/internal/`, `orc:` =
`csi-spl-orc/src/bash/`, `sa:` = `orc:features/spawn-agents/`, `rdb:` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `cnf` =
`csi-spl-cnf/csi-spl/all.env.yaml`, `wui:` = `csi-spl-wui/src/`, `wui-tests:` =
`csi-spl-wui/tests/`.

## Format & standing gates

- **[P]** = may run beside another `[P]` row in the same phase (disjoint files).
- Each row is one lane (`<= 1 day`), lands alone and green, and carries:
  **Files**, **Test** (RED on `origin/master`, GREEN after; both outputs in the
  commit body, developer guide 2.12.1), **Docs**, **After**, **Kind**.
- **`gate: Txx`** = migration/route deploy gate: `Txx`'s sha must be served on
  **both** `dev` and `prd` (`SHA=<sha> ENV=<dev|prd> ./run -a do_check_deploy_lag`
  exits 0) before the dependent row is placed.
- **Per-tree gates**: `api:`/`rdb:` -> `bash csi-spl-api/src/bash/tests/run-all-tests.sh`
  + `PRE_PUSH_TIER=full ./run -a do_check_pre_push` (migrations claim their
  number via `DRY_RUN=0 ./run -a do_rdb_migration_next`); `orc:` -> touched
  `.tst.sh`/`sa:tests/*.sh` + `bash-cleancode.tst.sh`; `wui:` -> `pnpm run
  typecheck`, unit tests, `BASE_URL=<bundle> pnpm run test:e2e` (1440 and 390
  px), 19 locales + `do_spl_lang_review_gct`, never `mistral` (developer guide
  5.1). Every row runs `do_check_pre_push_lint` and `do_check_dist_hygiene`.

## Phase 1: first visible slice + spec truth

- [ ] T01 [P] Read-only "Software projects" card in Workspace Settings (🎯 first row, smallest thing the owner can SEE; proved on `csi-rel` beside `csi-spl`)
  - **Does**: adds an async `WorkspaceProjectsCard.vue` to Workspace Settings ->
    General (`tenant-settings/general.vue`), calling the already-deployed
    `GET /v1/reporting/releases/projects`. When `projects.length >= 2`, shows
    each project's name, slug, default badge, its repos (linked `web_url`,
    `trunk_branch`, `sync_status`, `last_synced_at`), and a link to
    `/reporting/releases?project=<slug>`. Read-only (spec 143 §4.5). When
    `projects.length <= 1` (single-project or unconfigured workspace), renders
    nothing so single-project workspaces see zero change.
  - **Files**: new `wui:components/WorkspaceProjectsCard.vue`,
    `wui:pages/tenant-settings/general.vue` (async mount),
    `csi-spl-wui/i18n/locales/*.json` (19 files),
    `csi-spl-wui/i18n/lang-review/<run>.json`, new
    `wui-tests/e2e/tenant-settings-projects.test.mjs` (1440 and 390 px).
  - **Test**: RED on master: `grep -in project csi-spl-wui/src/pages/tenant-settings/general.vue`
    -> 0 and e2e finds no `[data-test=workspace-projects-card]` on a 2-project
    workspace (`csi-spl` + `csi-rel`). GREEN: e2e on a workspace with `csi-spl`
    (`csitea/csi-spl`, default) + `csi-rel` (`csitea/csi-rel`) shows both
    projects, their repos, and links to `/reporting/releases?project=csi-rel`;
    twin: a 1-project workspace (`csi-spl` only) renders no card. `ci_home_gzip_kb`
    re-measured (async chunk keeps core flat).
  - **Docs**: `csi-spl-doc/doc/help/reporting.md` (or workspace settings help)
    one line + `node src/node/help/sync-help.mjs`.
  - **After**: nothing. **Kind**: `simple_coding` (WUI, never `mistral`).

- [ ] T02 [P] Spec 173 v0.3: fold owner Q1–Q7 answers and `c35d7c1f8d` drift (v0.3 `A00`)
  - **Does**: updates `spec.md` section 7 with HUM-10's answers (poll `ec2e9447`,
    msg `b4765768`, all **A**) and sections 3–4 with the drift measured in
    [plan.md](plan.md) section 3 (143 B-1..B-8 built so G9 = B-9 only;
    `do_workspace_repo_register` exists; `POST /v1/operator/deploys` accepts
    `tenant` + `repo_slug`; 39 workflows, 7 `workflow_call`, `GCP_KEY_CSI_SPL`
    on 97 lines across 14 files).
  - **Files**: `csi-spl-doc/specs/173-multi-project-lifecycle/spec.md` only.
  - **Test**: RED on master: `grep -c 'b4765768' csi-spl-doc/specs/173-multi-project-lifecycle/spec.md`
    -> 0. GREEN: `>= 1`, and `do_check_dist_hygiene` exits 0.
  - **Docs**: itself.
  - **After**: nothing. **Kind**: `specs_and_docs`.

## Phase 2: registry — Order 1 (G1)

- [ ] T03 [P] Operator `GET /v1/operator/workspaces/{id}/repos` and projects read (v0.3 `A01`)
  - **Does**: adds operator-scoped read of a workspace's registered projects
    and repos so box scripts can reconcile against the hub registry; never a
    member route (spec 143 §4.5).
  - **Files**: `api:hub/operator_repos.go`, `api:hub/operator_repos_test.go`,
    `api:store/workspace_repo_put.go` (plus list read & store test),
    `api:hub/openapi.json`.
  - **Test**: RED on master: `GET /v1/operator/workspaces/{id}/repos` returns
    404/405; test asserts non-operator caller receives 401/403 (0 rows). GREEN:
    operator SA receives registered projects + repos for `{id}` only; RLS and
    `openapi_routes_test.go` pass.
  - **Docs**: `Docs: none (operator API documented in openapi.json)`.
  - **After**: `T02`. **Kind**: `complex_coding`.

- [ ] T04 [P] Repo-keyed box map helpers `wr_row_repo` and `wr_rows` (v0.3 `A02`)
  - **Does**: extends `sa:lib/workspace-repo.inc.sh` so `$SPOOL_ROOT/workspace-repos.tsv`
    supports multiple repo rows per workspace via `wr_row_repo TENANT REPO` and
    `wr_rows TENANT`; keeps `wr_row TENANT` returning the first row unchanged
    for every existing single-repo caller.
  - **Files**: `sa:lib/workspace-repo.inc.sh`, new
    `sa:tests/test-workspace-repo-map.sh`.
  - **Test**: RED on master: `wr_row_repo` is undefined and a second row for
    one tenant is unreachable. GREEN: `wr_row_repo` resolves each repo row;
    `wr_row` output on a 1-row map is byte-identical; `test-lane-issue.sh` and
    `spl-lane-issue.tst.sh` pass.
  - **Docs**: `csi-spl-doc/doc/md/lane-issue-and-docs.md` section 5 (multi-row
    map note, edited in Qto doc or noted for export).
  - **After**: `T02`. **Kind**: `complex_coding`.

- [ ] T05 `do_workspace_repo_sync` box-to-hub drift check (v0.3 `A03`)
  - **Does**: new `./run` action reading `T03` for a workspace, verifying every
    box-map row's repo is registered on the hub and reporting missing/drifted
    rows; box keeps only local clone path and desk seat.
  - **Files**: new `orc:run/workspace-repo-sync.func.sh`, new
    `orc:tests/workspace-repo-sync.tst.sh`.
  - **Test**: RED on master: action does not exist; control fixture with a box
    row absent from the hub must fail (exit non-zero), not report OK. GREEN:
    matched rows exit 0, unregistered box row exits non-zero with drift line.
  - **Docs**: `csi-spl-doc/doc/md/lane-issue-and-docs.md` section 5 (one line
    naming `do_workspace_repo_sync`).
  - **After**: `gate: T03`, `T04`. **Kind**: `complex_coding`.

## Phase 3: placement, gate profile, hook, seed, and pilot — Order 2 (G4 + G6)

- [ ] T06 [P] Per-repo gate profile format and `spl_repo_profile` reader (v0.3 `A04`)
  - **Does**: defines the repo gate profile (`key=value`, parsed without `eval`
    per developer guide 2.3.3: `trunk`, `branching`, `strict`, `build_cmd`,
    `test_cmd`, `lint_cmd`, `spec_root`, `issue_prefix`, `deploy_envs`) with
    owner defaults `branching=trunk` (Q5), `strict=1` (Q3).
  - **Files**: new `csi-spl-orc/lib/bash/funcs/spl-repo-profile.func.sh`, new
    `orc:tests/spl-repo-profile.tst.sh`, new
    `csi-spl-doc/doc/md/project-gate-profile.md`.
  - **Test**: RED on master: reader absent; test asserts an unknown key is
    refused and missing profile yields `branching=trunk` + `strict=1`. GREEN:
    valid profile parses cleanly, unknown key fails, defaults hold.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (created here).
  - **After**: `T05`. **Kind**: `complex_coding`.

- [ ] T07 [P] Placer resolves `Repo:` brief to box clone with Q6 enqueue guard (v0.3 `A06`)
  - **Does**: `do_spl_spawn_place` reads a brief's `Repo:` line, resolves its
    clone through `T04`, launches there, refuses a box without that clone, and
    refuses a `Repo:` brief not enqueued by the operator/dispatch holder (Q6).
    Briefs without `Repo:` keep launching in `$APP_PATH` unchanged.
  - **Files**: `orc:run/spl-spawn-place.func.sh`,
    `sa:tests/test-spawn-placement.sh`.
  - **Test**: RED on master: a `Repo:` brief launches in `$APP_PATH` and any
    enqueuer is accepted. GREEN: launches in resolved clone, refuses missing
    clone and non-holder enqueuer; no-`Repo:` briefs unchanged.
  - **Docs**: `csi-spl-doc/doc/md/lane-issue-and-docs.md` section 5 (`Repo:`
    header rule).
  - **After**: `T05`. **Kind**: `complex_coding`.

- [ ] T08 [P] Pre-push trampoline fallback hook for project repos (v0.3 `A05`)
  - **Does**: when the pushing repo lacks `csi-spl-orc/.../hooks/pre-push`,
    `pre-push-trampoline` falls through to the fleet hook (`pre-push-project.inc.sh`),
    which always enforces repo-neutral checks (non-ff, identity, no AI trailers,
    secrets scan) and runs `T06` profile commands. `csi-spl`'s own path stays
    unchanged.
  - **Files**: `sa:hooks/pre-push-trampoline`, `sa:hooks/pre-push`, new
    `sa:hooks/pre-push-project.inc.sh`, `sa:tests/test-pre-push-hook.sh`, new
    `sa:tests/test-pre-push-project.sh`.
  - **Test**: RED on master: in a repo without `csi-spl-orc/.../hooks/pre-push`,
    a non-ff push or `Co-Authored-By:` commit exits 0 (`pre-push-trampoline:27`).
    GREEN: both are refused; valid push passing profile commands exits 0;
    `test-pre-push-non-ff.sh` and `test-pre-push-dev-guide.sh` stay green.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (hook section).
  - **After**: `T06`. **Kind**: `complex_coding`.

- [ ] T09 [P] Non-csi-spl lane seed rendering (v0.3 `A07`)
  - **Does**: updates `sa:scripts/spawn-core.inc.sh` so a worktree outside
    `csi-spl` addresses fleet actions via the fleet checkout path with
    `PUSH_WORKTREE` set, reads the repo's guide and test command from `T06`,
    and emits no `cd csi-spl-orc` or `cd csi-spl-iac`. `csi-spl` seeds stay
    byte-identical.
  - **Files**: `sa:scripts/spawn-core.inc.sh`, new
    `sa:tests/test-seed-project-repo.sh`.
  - **Test**: RED on master: seed for a non-csi-spl worktree contains
    `cd csi-spl-orc` and `cd csi-spl-iac`. GREEN: 0 occurrences for a project
    repo, `PUSH_WORKTREE` present; `test-seed-*.sh` and `test-spawn-seed-size.sh`
    stay green.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (seed section).
  - **After**: `T06`, `T07`. **Kind**: `complex_coding`.

- [ ] T10 Ops pilot: one real lane end-to-end in a box-map repo (v0.3 `A08`, Q7)
  - **Does**: runs one small lane end-to-end on a repo already in a box map
    (picked by operator at placement; no customer name in git): registered
    (`T05`), placed (`T07`), seeded (`T09`), hooked (`T08`), pushed, issue
    closed. Prd hub registration (`do_workspace_repo_register ENV=prd DRY_RUN=0`)
    waits for owner go; `dev` first.
  - **Files**: new `csi-spl-doc/doc/md/spec-173-pilot.md` (sanitised result
    record only).
  - **Test**: RED before `T08`: running the pilot clone's `hooks/pre-push` on a
    throwaway branch with a `Co-Authored-By:` tip commit returns `rc=0`. GREEN
    after `T08`: returns non-zero; clean commit pushes and closes the pilot
    issue. Both outputs recorded in `spec-173-pilot.md`.
  - **Docs**: `csi-spl-doc/doc/md/spec-173-pilot.md`.
  - **After**: `T05`, `T07`, `T08`, `T09`. **Kind**: `complex_coding`.

## Phase 4: issues & discussions carry a project — Order 3 (G5 + G2)

- [ ] T11 `issues.project_slug` column, FK, default on read, `?project=` filter (v0.3 `B01`, Q1 A)
  - **Does**: adds nullable `project_slug` on `issues` with composite FK
    `(tenant_id, project_slug)` to `software_projects`, resolving to the
    workspace's default project on read; adds `?project=` filter on `GET
    /v1/issues`. `issue_counters` stays per workspace (Q1 A).
  - **Files**: new `rdb:<NNNN>_issues_project.sql`, `api:store/issues.go`,
    Postgres + Memory store drivers and tests, `api:hub/issues.go` + test,
    `api:hub/openapi.json`.
  - **Test**: RED on master: `issues` has no `project_slug` column; setting
    workspace B's project on workspace A's issue must fail (FK + RLS). GREEN:
    cross-tenant project rejected, null reads default project, `?project=`
    filters cleanly, single-project callers unchanged.
  - **Docs**: `Docs: none (schema + API documented in openapi.json)`.
  - **After**: `T10` (see plan §6 Q3). **Kind**: `complex_coding`.

- [ ] T12 [P] `ISSUE_PROJECT` on `do_spl_issue_create` and `Repo:` brief auto-fill (v0.3 `B02`)
  - **Does**: adds optional `ISSUE_PROJECT` to `do_spl_issue_create`; a lane
    placed from a `Repo:` brief automatically passes that repo's project when
    filing its issue.
  - **Files**: `orc:run/spl-issue-create.func.sh`, `sa:lib/lane-issue.inc.sh`,
    `orc:tests/spl-lane-issue.tst.sh`, `sa:tests/test-lane-issue.sh`.
  - **Test**: RED on master: a `Repo:` brief files an issue with no
    `--project` flag. GREEN: passes `--project <slug>`, non-`Repo:` briefs
    unchanged.
  - **Docs**: `csi-spl-doc/doc/md/lane-issue-and-docs.md` section 5.
  - **After**: `gate: T11`. **Kind**: `complex_coding`.

- [ ] T13 [P] Topic project field `topic_projects` table and hub routes (v0.3 `B03`, Q2 A)
  - **Does**: adds `topic_projects` table (same shape as `topic_tags` /
    `topic_priorities`), composite FK to `software_projects`, RLS, read/set
    routes defaulting unset topics to the workspace's default project.
  - **Files**: new `rdb:<NNNN>_topic_projects.sql`, new
    `api:store/topic_projects*.go`, new `api:hub/topic_projects*.go`,
    `api:hub/openapi.json`.
  - **Test**: RED on master: table and routes absent; cross-tenant project set
    must fail; unset topic must return default project. GREEN: set/read/filter
    pass on Postgres + RLS.
  - **Docs**: `Docs: none (schema + API documented in openapi.json)`.
  - **After**: `T11` (shares `openapi.json`). **Kind**: `complex_coding`.

- [ ] T14 WUI discussion project field and rail project filter (v0.3 `B04`, Q2 A)
  - **Does**: shows a project selector on discussions and a project filter in
    the discussion rail **only when the workspace has `>= 2` projects**; hidden
    for single-project workspaces.
  - **Files**: discussion header + rail components (resolved on current tree at
    placement), `wui:utils/spool-client*.mjs`, 19 `csi-spl-wui/i18n/locales/*.json`,
    `csi-spl-wui/i18n/lang-review/<run>.json`, unit + e2e tests (1440 and 390 px).
  - **Test**: RED on master: no project selector/filter in rail; e2e asserts
    1-project workspace shows no field and 2-project filter hides other
    project's topics. GREEN: both assertions pass, `ci_home_gzip_kb` checked.
  - **Docs**: `csi-spl-doc/doc/help/` discussion help page + synced copy.
  - **After**: `gate: T13`. **Kind**: `complex_coding` (WUI, never `mistral`).

## Phase 5: spec root, commit citations, fleet rules — Order 4 (G3 + G10 + G13)

- [ ] T15 [P] Per-repo spec root check from `T06` profile (v0.3 `B05`)
  - **Does**: replaces the early `return 0` on a box-map row in
    `spl-issue-create.func.sh:71` and `lane-issue.inc.sh:202` with a check
    against the repo's `spec_root` from `T06` (supporting `spec_root=none` for
    qto-only repos).
  - **Files**: `orc:run/spl-issue-create.func.sh`, `sa:lib/lane-issue.inc.sh`,
    `orc:tests/spl-lane-issue.tst.sh`, `sa:tests/test-lane-issue.sh`.
  - **Test**: RED on master: a workspace with a box-map row and a brief naming
    no spec in its `spec_root` still files the issue. GREEN: refused when
    `spec_root` is set and missing, accepted when present or `spec_root=none`.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (`spec_root` rule).
  - **After**: `T12`, `T06` (no file overlap with `T14`). **Kind**: `complex_coding`.

- [ ] T16 [P] Per-repo commit citation check in project pre-push hook (v0.3 `B06`, Q3 A)
  - **Does**: wires `do_spl_commit_links_check` into `sa:hooks/pre-push-project.inc.sh`
    using the profile's `issue_prefix` and `strict` flag (default `1` per Q3 A).
  - **Files**: `sa:hooks/pre-push-project.inc.sh`,
    `orc:run/spl-commit-links-check.func.sh`,
    `orc:tests/spl-commit-links-check.tst.sh`, `sa:tests/test-pre-push-project.sh`.
  - **Test**: RED on master: strict profile + uncited commit passes. GREEN:
    strict + uncited refused; `strict=0` + uncited allowed.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (`strict` section).
  - **After**: `T14`, `T08`. **Kind**: `complex_coding`.

- [ ] T17 [P] Split fleet rules into `any-repo` vs `csi-spl-only` scope (v0.3 `B07`, Q5 A)
  - **Does**: adds a scope header to every rule file in
    `orc:features/spool-install/assets/claude/claude-md/*.md` (`any-repo` vs
    `csi-spl-only`), updates `do_check_fleet_rules_drift` to refuse an unscoped
    file, and documents that project branching/deploy come from the profile.
  - **Files**: `orc:features/spool-install/assets/claude/claude-md/*.md`,
    drift-check action + test, `csi-spl-doc/doc/md/fleet-rules-index.md`.
  - **Test**: RED on master: planting a rule file without a scope header passes
    `do_check_fleet_rules_drift`. GREEN: fails on unscoped file, passes on all
    10 scoped files.
  - **Docs**: `csi-spl-doc/doc/md/fleet-rules-index.md`.
  - **After**: `T14`. **Kind**: `complex_coding`.

## Phase 6: CI & deploy — Order 5 (G7 + G8)

- [ ] T18 [P] Project CI workflow templates and `do_project_ci_scaffold` (v0.3 `C01`, Q4 A)
  - **Does**: adds project CI templates (GitHub-hosted runners, workspace's own
    secrets, zero `csi-spl` secrets) and dry-run-by-default scaffold action
    `do_project_ci_scaffold`.
  - **Files**: new `orc:features/project-ci/templates/*.yml`, new
    `orc:run/project-ci-scaffold.func.sh`, new
    `orc:tests/project-ci-scaffold.tst.sh`,
    `csi-spl-doc/doc/md/project-gate-profile.md` (CI section).
  - **Test**: RED on master: action absent; test fails if any rendered template
    references a `csi-spl` secret or self-hosted runner. GREEN: renders clean
    workflows into a temp checkout and passes `actionlint`.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md`.
  - **After**: `T15`, `T16`, `T17`. **Kind**: `complex_coding`.

- [ ] T19 [P] `do_spl_deploy_record` workspace, repo, and free component (v0.3 `C03`)
  - **Does**: adds optional `DEPLOY_WORKSPACE` and `DEPLOY_REPO_SLUG` to
    `do_spl_deploy_record` and allows project-defined `DEPLOY_COMPONENT` when
    targeting a project repo, posting to the already-built `POST
    /v1/operator/deploys`. Default `csi-spl` calls stay unchanged.
  - **Files**: `orc:run/spl-deploy-record.func.sh`,
    `orc:tests/spl-deploy-record.tst.sh`.
  - **Test**: RED on master: `DEPLOY_WORKSPACE`/`DEPLOY_REPO_SLUG` ignored and
    non-`hub|wui` component refused. GREEN: project deploy payload includes
    `tenant`, `repo_slug`, and component; `csi-spl` defaults unchanged.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md` (deploy section).
  - **After**: `T15`, `T16`, `T17`. **Kind**: `simple_coding`.

- [ ] T20a [P] `repo_ci_runs` schema, store, and GitHub App runs reader (v0.3 `C02` part 1, Q4 A)
  - **Does**: adds `repo_ci_runs` table (RLS, keyed by `(tenant_id, repo_slug,
    run_id)`), Postgres + Memory store methods, and the GitHub App workflow-runs
    read helper on top of 143 B-6b's existing installation auth.
  - **Files**: new `rdb:<NNNN>_repo_ci_runs.sql`, `api:github/` (runs read +
    unit test), new `api:store/repo_ci*.go` (+ Postgres + RLS tests).
  - **Test**: RED on master: `repo_ci_runs` table and store absent; test asserts
    workspace B's run is invisible to workspace A under RLS. GREEN: Postgres +
    RLS + GitHub runs parser tests pass.
  - **Docs**: `Docs: none (internal schema and store; API added in T20b)`.
  - **After**: `T18`. **Kind**: `complex_coding`.

- [ ] T20b [P] Per-repo CI sync loop integration and once-only red-run notice (v0.3 `C02` part 2, Q4 A)
  - **Does**: wires `T20a`'s runs reader into `api:hub/repo_sync.go`, exposes
    the per-repo CI status read in `openapi.json`, and posts once to the
    workspace when a trunk run turns red.
  - **Files**: `api:hub/repo_sync.go`, `api:hub/repo_sync_test.go`,
    `api:hub/openapi.json`.
  - **Test**: RED on master: `repo_sync.go` does not sync CI runs; test asserts
    the same red run never posts twice and workspace B's run never posts to A.
    GREEN: idempotency, tenant isolation, and `openapi_routes_test.go` pass.
  - **Docs**: `Docs: none (API documented in openapi.json)`.
  - **After**: `gate: T20a`. **Kind**: `complex_coding`.

- [ ] T21 [P] `do_check_deploy_lag` with `LAG_REPO` from deploy records (v0.3 `C04`)
  - **Does**: when `LAG_REPO` is set, computes deploy lag per env from the hub's
    latest `estate_deploys` record for that repo instead of workflow 30 paths.
    Unset `LAG_REPO` keeps `csi-spl`'s existing behaviour unchanged.
  - **Files**: `orc:run/check-deploy-lag.func.sh`,
    `orc:tests/check-deploy-lag.tst.sh`.
  - **Test**: RED on master: `LAG_REPO` is ignored and a project with a `dev`
    deploy but no `prd` deploy is not flagged. GREEN: flags `prd` lag and exits
    0 when both envs match.
  - **Docs**: `csi-spl-doc/doc/md/project-gate-profile.md`.
  - **After**: `T19`. **Kind**: `complex_coding`.

## Phase 7: status reports & private docs export — Order 6 (G11 + G12)

- [ ] T22a [P] `fleet_lanes.project_slug` migration and store project filters (v0.3 `C05` part 1)
  - **Does**: adds nullable `project_slug` on `fleet_lanes` (RLS) and adds
    project filtering to the lane store reads and the per-project status store
    query (open issues, live lanes, last release, deploy lag).
  - **Files**: new `rdb:<NNNN>_fleet_lanes_project.sql`, `api:store/` lane +
    status reads and Postgres/RLS tests.
  - **Test**: RED on master: `fleet_lanes` has no `project_slug` column; test
    asserts filtering by project P returns zero lanes of project Q. GREEN:
    Postgres + RLS + filter tests pass.
  - **Docs**: `Docs: none (internal schema and store; API added in T22b)`.
  - **After**: `T20b`, `T21`, `gate: T11`. **Kind**: `complex_coding`.

- [ ] T22b [P] Per-project status HTTP route and lane project filter parameter (v0.3 `C05` part 2)
  - **Does**: exposes `?project=` on the lane read route and adds one
    per-project status endpoint backed by `T22a`, documented in `openapi.json`.
  - **Files**: `api:hub/` reporting + lane handlers and tests,
    `api:hub/openapi.json`.
  - **Test**: RED on master: status endpoint returns 404 and `?project=` is
    ignored; test asserts project P response excludes project Q's lanes and
    issues. GREEN: handler + `openapi_routes_test.go` pass.
  - **Docs**: `Docs: none (API documented in openapi.json)`.
  - **After**: `gate: T22a`. **Kind**: `complex_coding`.

- [ ] T23 [P] Private docs export mapping moved from `cnf` to hub registry (v0.3 `C07`)
  - **Does**: reads each workspace's private docs export repo from the hub
    registry instead of public `cnf:1069` `docs.private_repos`, removes the
    public-cnf customer mapping once migrated, and re-renders tfvars via
    `do_tpl_gen`.
  - **Files**: `cnf` (`docs.private_repos`) + rendered twins,
    `orc:run/spl-doctree-export-md.func.sh`,
    `orc:tests/doctree-export-private-repo.tst.sh` (plus migration +
    `api:store/workspace_repo_put.go` if a dedicated column is needed, never
    touching `openapi.json` while `T22b` is in flight).
  - **Test**: RED on master: a workspace with no registry export row still
    exports from `cnf`. GREEN: exports only from registry row and refuses
    unregistered workspace.
  - **Docs**: `csi-spl-doc/doc/md/lane-issue-and-docs.md` (or docs export guide).
  - **After**: `T20b`, `T21`. **Kind**: `complex_coding`.

- [ ] T24 WUI per-project status view (`Reporting -> Issues` tab ready) (v0.3 `C06`)
  - **Does**: flips `issues` tab in `wui:utils/reporting-tabs.mjs` to `ready:
    true` and renders the per-project status view (open issues, live lanes,
    last release, deploy lag) backed by `T22b`; single-project workspaces see
    the view directly without a project picker.
  - **Files**: `wui:utils/reporting-tabs.mjs`, new project status page + client,
    19 `csi-spl-wui/i18n/locales/*.json`,
    `csi-spl-wui/i18n/lang-review/<run>.json`, unit + e2e tests (1440 and 390 px).
  - **Test**: RED on master: `issues` tab has `ready: false` and no status page
    exists; e2e asserts project P view lists zero lanes of project Q. GREEN:
    renders P only, 1-project workspace shows no picker.
  - **Docs**: `csi-spl-doc/doc/help/reporting.md` + synced copy.
  - **After**: `gate: T22b`, `T14`. **Kind**: `complex_coding` (WUI, never `mistral`).

## Coverage note (spec 173 gaps -> rows)

| spec 173 gap | rows | notes |
|---|---|---|
| Visible multi-project overview (first row) | `T01` | Smallest owner-visible slice, proved on `csi-rel` beside `csi-spl`, zero backend work |
| Spec 173 v0.2 stale state & Q1–Q7 fold | `T02` | Folds HUM-10 `b4765768` answers + `c35d7c1f8d` drift |
| G1 Registry | `T03`–`T05` | Hub side already built (143 B-1..B-6); box read + repo-keyed map + sync |
| G2 Discussion project | `T13`–`T14` | Q2 A: field with workspace default; hidden for `<= 1` project |
| G3 Spec root | `T15` | Per-repo `spec_root` from `T06` profile |
| G4 Placement & seed | `T07`, `T09`, `T10` | `Repo:` placer + Q6 guard, non-csi-spl seed, end-to-end pilot (Q7) |
| G5 Issue project | `T11`–`T12` | Q1 A: `issues.project_slug`, `issue_counters` stays per workspace |
| G6 Gate profile & hook | `T06`, `T08`, `T10` | Q3 A + Q5 A defaults (`strict=1`, `branching=trunk`) |
| G7 CI | `T18`, `T20a`, `T20b` | Q4 A: GitHub-hosted runners + workspace's own secrets; store/runs read split from sync/notice |
| G8 Deploy | `T19`, `T21` | Hub `POST /v1/operator/deploys` already takes `tenant` + `repo_slug`; box side only |
| G9 Release notes & versions | — | 143 B-1..B-8 built; only 143 B-9 remains under epic SPL-2389 |
| G10 Commit links | `T16` | Wired into `T08` project hook under Q3 A |
| G11 Status & reports | `T22a`, `T22b`, `T24` | Reopens 143 Q6 once `T11` lands; schema/store split from HTTP route |
| G12 Private docs export | `T23` | Moves `docs.private_repos` out of public `cnf` |
| G13 Agent rules split | `T17` | `any-repo` vs `csi-spl-only` enforced by `do_check_fleet_rules_drift` |
