# Plan 173: developing and tracking several software projects per workspace

Version **0.2** (2026-12-13, by a-564 (agy), folds R7 review `c-571@sat` W1–W3
and N1–N4). Spec: [spec.md](spec.md) v0.2. Tasks: [tasks.md](tasks.md). Prior
build-round plan: [spec-173-build-plan.md](../../doc/md/spec-173-build-plan.md)
v0.3 (SPL-6816, SPL-6842, passed by grok seat `g-732`, msg `72f354bc`). Epic
SPL-5152, this plan's issue SPL-7847. Priority 4 (owner HUM-10, csitea
`50e26cfe`, msg `b11a7c84`: "put on the pipeline to be done , with lower
priority"). Docs only: this plan writes no product code and changes no decision
of the spec or of the owner's answers.

Every count and line number below carries the command that gave it. All were
measured on `origin/master` `c35d7c1f8d` (2026-12-13; 3,615 commits after spec
173's `c9a176a31` and 997 commits after `spec-173-build-plan.md` v0.3's
`1dfd685d4`). What I could not read directly is stated in section 0.

Paths: `api:` = `csi-spl-api/src/go/spool-hub-api/internal/`, `orc:` =
`csi-spl-orc/src/bash/`, `sa:` = `orc:features/spawn-agents/`, `rdb:` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `cnf` =
`csi-spl-cnf/csi-spl/all.env.yaml`, `wui:` = `csi-spl-wui/src/`.

## 0. Sources, and what I did not read

- **Read directly by me**: [spec.md](spec.md) v0.2;
  [spec-173-build-plan.md](../../doc/md/spec-173-build-plan.md) v0.3;
  [lane-issue-and-docs.md](../../doc/md/lane-issue-and-docs.md) section 5;
  [releases-projects.md](../143-reporting-section/releases-projects.md) v0.2.10;
  `origin/master` `c35d7c1f8d` and its `git log`; `rdb:0266`, `rdb:0267`,
  `api:hub/operator_repos.go`, `api:hub/operator_deploys.go`,
  `api:hub/repo_sync_routes.go`, `api:hub/reporting_releases.go`,
  `orc:run/workspace-repo-register.func.sh`, `orc:run/spl-deploy-record.func.sh`,
  `sa:lib/workspace-repo.inc.sh`, `sa:hooks/pre-push-trampoline`,
  `wui:pages/tenant-settings/general.vue`, `wui:utils/reporting-releases.ts`.
- **Not read directly by me (relayed from prd hub)**: my seat `a-564` has no
  hub mode (`spool issue get` -> `$SPOOL_HUB_URL is not set`) and no desk
  (`do_spl_issue_list` -> no desk for `a-564` in `t1`; I did not run
  `do_spl_desk_up`). The current dispatch lease holder `c-003@sat` read the prd
  hub for me at 2026-12-13T08:27Z (spool note `5ce85955`, relay file
  `/var/spool-hub/dispatch/c003-epic5152-relay.md`), and I repeat it as
  **relayed, unchecked by me**:
  - **Epic SPL-5152** is `todo`, priority 4, level 1, description: `Source:
    /t/07b2d7b2-4371-4264-8dc0-367c55a761fc. Spec:
    csi-spl-doc/specs/173-multi-project-lifecycle. 13 lifecycle gaps, sizes and
    order in the spec, seven owner questions at its end. Separate from
    SPL-4975. No build issue is filed yet.`
  - **Child issues (5)**: SPL-5150 (`done`, prio 5, spec 173 v0.2), SPL-6731
    (`diss`, prio 5, superseded claude panel seat), SPL-6816 (`done`, prio 5,
    `spec-173-build-plan.md` v0.1..v0.3), SPL-6842 (`done`, prio 2, consensus
    fold), SPL-7847 (`wip`, prio 4, this lane). **Zero build issues exist.**
  - **Owner HUM-10 decisions**:
    - `t1` `07b2d7b2`, poll `ee587494`, msg `c7561cda` (2026-11-26): **A** —
      plan the build, cross-vendor review signs it, then queue the rows.
    - `t1` `07b2d7b2`, poll `ec2e9447`, msg `b4765768` (2026-11-28): **spec 173
      section 7 Q1-Q7, all A** (the recommended answer each time: Q1 per
      workspace with a project field; Q2 a field with workspace default; Q3 per
      project, on by default; Q4 GitHub-hosted runners and workspace's own
      keys; Q5 profile states branching, trunk-only by default; Q6 operator and
      dispatcher only until pilot runs; Q7 pilot = a repo already in a box
      map).
    - `csitea` `50e26cfe`, msg `b11a7c84` (2026-12-11): "Three big plans nobody
      works on: notes section, software projects, Nuxt 3 to 4 they have to be
      put on the pipeline to be done , with lower priority".
    - `t1` `b1442956`: status-check prompts only, no new design asks on SPL-5152.
- **Not checked**: prd live rows of `software_projects` / `workspace_repos`,
  the contents of the box's `workspace-repos.tsv` (only its non-comment row
  count was checked: 1), and runtime execution in another repo.

## 1. What exists on `origin/master` (`c35d7c1f8d`)

`git log --oneline --grep="SPL-5152" origin/master` -> 1 commit: `442a647939
docs(doc, SPL-5150): spec 173 names its epic SPL-5152`. None of the 23 build
rows of `spec-173-build-plan.md` v0.3 has landed. However, substantial
foundation work landed under **spec 143** (`releases-projects.md`, epic
SPL-2389) and **spec 171** (`workspace-own-repo`):

| area | measured on `origin/master` `c35d7c1f8d` |
|---|---|
| Registry schema & seed (143 B-1) | `rdb:0266_software_projects_workspace_repos.sql` (`software_projects`, `workspace_repos`, RLS, seeded `t1` -> `csi-spl` -> `csitea/csi-spl`); `rdb:0267` + `0270` + `0281` (release notes & deploys scoped by `tenant_id`, `repo_slug` under RLS) |
| Hub project & repo routes (143 B-2..B-6b) | `git grep -l 'repo_slug\|RepoSlug' origin/master -- 'csi-spl-api/src/go/*'` -> **33 files** (including `hub/operator_repos.go` `PUT /v1/operator/workspaces/{id}/repos`, `hub/reporting_releases.go` `GET /v1/reporting/releases/projects`, `hub/repo_sync_routes.go` `POST /v1/repos/{owner}/{name}/sync` + `POST /v1/webhooks/github`, `store/workspace_repo_put.go`, `store/release_projects.go`) |
| Operator registration action (143 B-6) | `orc:run/workspace-repo-register.func.sh` + `orc:tests/workspace-repo-register.tst.sh` (`do_workspace_repo_register` PUTs project + repo on the hub; writes no box file) |
| WUI Releases project picker (143 B-7, B-8) | `wui:pages/reporting/releases.vue`, `wui:utils/reporting-releases.ts` (`e8005826af`, SPL-5853, with B-8 language review folded in; `releases-projects.md` updated by `146134017c` SPL-6839). Only 143 **B-9** (live registration/verification) remains under SPL-2389, so **G9 = 0 rows here** |
| Hub deploy ingest (G8 hub half) | `api:hub/operator_deploys.go:46-47,98`: `POST /v1/operator/deploys` already reads `tenant` and `repo_slug` through `ingestScope` |
| Single-repo workspace issue lifecycle | `lane-issue-and-docs.md` section 5 and `sa:lib/workspace-repo.inc.sh`: one repo per workspace via `$SPOOL_ROOT/workspace-repos.tsv` (`Workspace:` brief header, filing, closing, exit gate, `spl_landed_repo`) |
| Prior build-round plan | `csi-spl-doc/doc/md/spec-173-build-plan.md` v0.3 (`9ed4aa0b11` + `7e7022cf60`, passed by grok seat `g-732`) |

## 2. What is missing (measured on `c35d7c1f8d`)

Every gap of spec 173 except G9 (covered by spec 143 B-9) is still unbuilt:

| gap | what is missing | proof on `c35d7c1f8d` |
|---|---|---|
| **Visible WUI overview** | Outside `Reporting -> Releases`, no workspace page shows registered projects | `grep -in project csi-spl-wui/src/pages/tenant-settings/general.vue` -> `0`; `git grep -l 'project_slug' origin/master -- csi-spl-wui/src` -> 0 files |
| **G1 Registry (box half)** | No `GET /v1/operator/workspaces/{id}/repos` read; box map is still 1 row per workspace; no box-to-hub sync check | `git grep -hoE 'HandleFunc\("[A-Z]+ /v1/[^"]*repos[^"]*"' origin/master -- 'csi-spl-api/src/go/spool-hub-api/internal/hub/*.go'` -> PUT + sync only; `sa:lib/workspace-repo.inc.sh` has no `wr_row_repo` / `wr_rows`; `orc:run/workspace-repo-sync.func.sh` absent |
| **G4 Placement & seed** | Placer ignores `Workspace:` / `Repo:` and always launches in `${SPAWN_PLACE_WORKDIR:-$APP_PATH}`; seed hardcodes `cd csi-spl-orc` / `cd csi-spl-iac` | `git grep -cE '\bwr_[a-z_]+|Workspace:|Repo:' origin/master -- csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` -> 0 (`:2309,:2312`); `sa:scripts/spawn-core.inc.sh:522,529` hardcode `cd csi-spl-orc` / `cd csi-spl-iac` |
| **G6 Gate profile & hook** | No per-repo gate profile; `pre-push-trampoline` exits 0 in any repo without `csi-spl-orc/.../hooks/pre-push` | `sa:hooks/pre-push-trampoline:27` is `exit 0`; `csi-spl-orc/lib/bash/funcs/spl-repo-profile.func.sh` and `sa:hooks/pre-push-project.inc.sh` absent; `check-pre-push.func.sh` has 91 `csi-spl-[a-z]+` lines |
| **G5 Issue project** | No `project_slug` column on `issues`; no `ISSUE_PROJECT` on `do_spl_issue_create` | `git grep -c 'project_slug' origin/master -- 'csi-spl-rdb/src/sql/postgres/spool-hub/*issue*' 'csi-spl-api/src/go/spool-hub-api/internal/store/issues*.go'` -> 0 |
| **G2 Discussion project** | No `topic_projects` table, route, or WUI rail project field/filter | `ls csi-spl-rdb/src/sql/postgres/spool-hub/*topic_project*` -> absent |
| **G3 Spec root** | `spl-issue-create.func.sh:71` and `lane-issue.inc.sh:202` bypass spec checks on any box-map row instead of reading a per-repo spec root | `git grep -hE 'csi-spl-doc/specs' origin/master -- csi-spl-orc/src | wc -l` -> 275 lines in 84 files |
| **G10 Commit citation** | Commit-issue citation check runs only on `csi-spl` (`cnf:832-833` `commit_issue_tenant: t1`, `commit_issue_prefix: SPL`), not per project repo | `sa:hooks/pre-push-project.inc.sh` absent |
| **G13 Fleet rules split** | The 10 rule files in `orc:features/spool-install/assets/claude/claude-md/` do not declare `any-repo` vs `csi-spl-only` scope | `ls csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/ | wc -l` -> 10, none carry a repo-scope marker |
| **G7 Project CI** | No reusable project CI templates or scaffold; no per-repo CI runs table/sync | `orc:run/project-ci-scaffold.func.sh` and `rdb:*repo_ci*` absent; 37 of 39 workflows name `csi-spl` |
| **G8 Project deploy (box)** | `do_spl_deploy_record` takes no workspace/repo and restricts component to `hub\|wui`; `do_check_deploy_lag` reads workflow 30 paths on `$APP_PATH` | `git grep -niE 'tenant\|workspace' c35d7c1f8d -- csi-spl-orc/src/bash/run/spl-deploy-record.func.sh` -> 0 lines; `DEPLOY_COMPONENT` restricted to `hub\|wui` at `:23,:41`; `orc:run/check-deploy-lag.func.sh:85,107` |
| **G11 Status & reports** | `fleet_lanes` has no `project_slug`; `Reporting -> Issues` / `Lanes` tabs are `ready: false` | `wui:utils/reporting-tabs.mjs:39,42` `ready: false`; `rdb:*fleet_lanes_project*` absent |
| **G12 Private docs export** | `docs.private_repos` still lives in public `cnf:1069` instead of the hub registry | `git grep -n 'private_repos' origin/master -- csi-spl-cnf/csi-spl/all.env.yaml` -> `:1069` |

## 3. What spec 173 (`spec.md` v0.2) says that is no longer true

None of these changes a spec decision; `origin/master` moved 3,615 commits past
`c9a176a31` and the owner answered section 7. Row **T02** folds them into
`spec.md` v0.3:

1. **Section 3 & G1/G9 ("B-1 only; hub does not read `repo_slug` yet; 2 test
   files")**: false. `repo_slug` / `RepoSlug` appears in **33** Go files;
   spec 143 B-1..B-7 and B-6b are built (with B-8 folded into B-7 `e8005826af`,
   `releases-projects.md` updated by `146134017c`). G9 is 143 B-9 only.
2. **Section 3 & G1 ("`do_workspace_repo_register` -> nothing; G1 to be built
   with B-6")**: false. `orc:run/workspace-repo-register.func.sh` (`e9a833b1ab`,
   SPL-5801) is built without the box-map bridge. G1 is its own rows (`T03`–`T05`).
3. **G1 ("`project_slug` -> 3 files")**: over spec 173's exact four paths
   (`git grep -l project_slug c35d7c1f8d -- csi-spl-rdb csi-spl-api/src csi-spl-wui/src csi-spl-orc/src`)
   now **22** files (11 api, 1 rdb, 0 wui, 10 `csi-spl-orc/src`: 2
   `workspace-repo-register`, 8 Claude transcript slug helpers; the whole
   `csi-spl-orc` tree adds 1 more in `lib/`).
4. **G7 ("38 workflows, 2 `workflow_call`, `GCP_KEY_CSI_SPL` on 83 lines")**:
   now **39** workflows (37 name `csi-spl`), **7** use `workflow_call` (10, 15,
   16, 22, 25, 26, 64), and `git grep -n GCP_KEY_CSI_SPL c35d7c1f8d -- .github/workflows | wc -l`
   -> **97** lines across 14 files (up from 83; workflows remain csi-spl-specific).
5. **G8 ("the writer is not ready" — ambiguous about hub vs orc)**: the hub
   route `POST /v1/operator/deploys` (`api:hub/operator_deploys.go:46-47,98`)
   already accepts `tenant` and `repo_slug`; only the box wrapper
   `do_spl_deploy_record` and `do_check_deploy_lag` remain.
6. **Section 7 ("Questions only the owner can answer", Q1-Q7 open)**: all 7 were
   answered **A** by HUM-10 in `t1` `07b2d7b2` poll `ec2e9447` (msg `b4765768`,
   2026-11-28 08:08Z).
7. **Line numbers & counts drifted**: `csi-spl-doc/specs` in `orc/src` is 275
   lines in 84 files (was 168 in 53); `spl-spawn-place.func.sh` `SPAWN_PLACE_WORKDIR`
   is `:2309,:2312` (was `:1304`); `spawn-core.inc.sh` worktree `:251`,
   `INTEGRATION` `:522`, `DEV_GUIDE` `:528`, `DEPLOY_GATE` `:529`;
   `check-pre-push.func.sh` has 91 `csi-spl-[a-z]+` lines (was 80); `cnf`
   `commit_issue_*` `:832-833`, `docs.private_repos` `:1069`, `landed_repos`
   `:2040`, `repo_web_url` `:2094`, `repo_help_path` `:2097`; `qto-docs.tsv`
   342 lines (was 292); `rdb` head is `0374_fleet_lanes_phase.sql`.

## 4. First proof project (`csi-rel`) and single-project workspace invariants

- **The one project besides `csi-spl` that Row 1 (`T01`) proves it on**:
  **`csi-rel`** (`csitea/csi-rel`), Csitea's own public release-automation
  repository, already listed in `cnf:2040` `landed_repos` (`${SPL_ORG_DIR}/csi-rel`,
  trunk `master`) and cloned on the box. In `T01`, the e2e fixture registers
  two projects in `t1` — `csi-spl` (`csitea/csi-spl`, default) and `csi-rel`
  (`csitea/csi-rel`) — proving multi-project display in one workspace with zero
  customer names in this public repository. (For the later live ops pilot `T10`,
  Q7's decision stands: the operator selects a repo from `$SPOOL_ROOT/workspace-repos.tsv`
  at placement, keeping any customer repo out of git.)
- **What MUST NOT change for workspaces with one project (or zero)**:
  1. **UI**: Workspace Settings -> General (`T01`), the discussion rail and
     topic header (`T14`), and issue views show **no** project card, **no**
     project selector, **no** project badge, and **no** project filter when a
     workspace has `<= 1` project.
  2. **API defaults**: `issues.project_slug` (`T11`) and `topic_projects`
     (`T13`) are nullable / optional on write and resolve to the workspace's
     default project on read. Existing `POST /v1/issues` and topic callers that
     omit `project_slug` behave identically.
  3. **Issue keys**: `issue_counters` stays keyed on `tenant_id` (Q1 A). No key
     format or parser changes.
  4. **Box map & `csi-spl` pushes**: `wr_row TENANT` (`T04`) keeps returning
     the first row for every existing single-repo caller; `pre-push-trampoline`
     (`T08`) still runs `csi-spl`'s own `hooks/pre-push` unchanged whenever that
     path exists; a brief without `Repo:` still places in `$APP_PATH` (`T07`).

## 5. Summary of rows (26 small rows, prio 4 trickle)

Full per-row specification (files, RED/GREEN test, docs line, dependencies,
task kind, migration gates) is in [tasks.md](tasks.md). This plan preserves all
23 rows of `spec-173-build-plan.md` v0.3 (`A00`–`C07`), adds **T01** at the
front so the very first row is a small, zero-backend, owner-visible WUI slice,
and splits `C02` (`T20a`/`T20b`) and `C05` (`T22a`/`T22b`) into store/migration
and route/notice rows so every row stays `<= 1 day`:

| phase | rows | maps to v0.3 | what it delivers |
|---|---|---|---|
| 1. First visible slice + spec truth | `T01`, `T02` | new, `A00` | Read-only Software projects card in Workspace Settings (proved on `csi-spl` + `csi-rel`, hidden for `<= 1` project); `spec.md` v0.3 |
| 2. Registry (Order 1, G1) | `T03`–`T05` | `A01`–`A03` | Operator `GET /repos`, repo-keyed box map, `do_workspace_repo_sync` |
| 3. Placement, hook, seed, pilot (Order 2, G4+G6) | `T06`–`T10` | `A04`–`A08` | Gate profile, `Repo:` placer, trampoline fallback hook, non-csi-spl seed, end-to-end pilot |
| 4. Issues & discussions (Order 3, G5+G2) | `T11`–`T14` | `B01`–`B04` | `issues.project_slug`, `ISSUE_PROJECT`, `topic_projects`, WUI discussion project field/filter |
| 5. Spec root, citations, rules (Order 4, G3+G10+G13) | `T15`–`T17` | `B05`–`B07` | Per-repo spec root, per-repo commit citation hook, fleet rules split |
| 6. CI & deploy (Order 5, G7+G8) | `T18`, `T19`, `T20a`, `T20b`, `T21` | `C01`, `C03`, `C02` (split), `C04` | Project CI templates + scaffold, `do_spl_deploy_record` workspace/repo, `repo_ci_runs` store + GitHub runs read, sync + red-run notice, `do_check_deploy_lag --repo` |
| 7. Reports & docs export (Order 6, G11+G12) | `T22a`, `T22b`, `T23`, `T24` | `C05` (split), `C07`, `C06` | `fleet_lanes.project_slug` + store filters, per-project status API, private docs export from registry, WUI per-project status view |

**Migration gate**: any row reading a column/table added by an earlier row's
migration (`gate: Txx` in [tasks.md](tasks.md)) is placed only after
`SHA=<writer sha> ENV=dev ./run -a do_check_deploy_lag` AND `ENV=prd` both exit
0. **Priority**: epic SPL-5152 is priority 4; the dispatch holder queues 1–2
rows at a time behind bugs and refactoring. No WUI row (`T01`, `T14`, `T24`)
goes to `mistral` (developer guide 5.1).

## 6. Open questions (at most 3; work starts without an answer)

Spec 173 section 7's Q1–Q7 are **closed** (owner HUM-10 answered all **A**,
poll `ec2e9447`, msg `b4765768`). Three small execution choices remain:

1. **Live registration of `csi-rel` in `t1` for `T01`?** `T01` proves
   `csi-spl` + `csi-rel` in e2e immediately; to also see it live in `t1`,
   `do_workspace_repo_register` must register `csi-rel` (`csitea/csi-rel`) in
   `t1` on `dev` first, then `prd` on owner go (distinct from 143 B-9's
   separate `csi-rel` dev workspace `5385187c73`). **Recommendation**: register
   `csi-rel` in `t1` on `dev` after `T01` lands, and ask owner go before `prd`.
   *Until answered*: land `T01` proven in e2e (and `dev` only); do not mutate `prd`.
2. **Placement of `T01`'s read-only Projects card?** Workspace Settings ->
   General (`tenant-settings/general.vue`, alongside `MarketingAccounts` /
   `BlockerIssueSetting`) vs a new Workspace Settings -> Projects tab.
   **Recommendation**: an async card on `tenant-settings/general.vue`, hidden
   when `projects.length <= 1`, so single-project workspaces gain zero nav or
   page clutter. *Until answered*: build on `general.vue`.
3. **Strict order before Phase 4 (`T11`–`T14`)?** `T11` (`issues.project_slug`)
   technically depends only on `rdb:0266` (already live), not on Phase 3's ops
   pilot (`T10`), whereas spec 173 section 5 orders G1 -> G4/G6 -> G5/G2.
   **Recommendation**: keep strict order (wait for `T10`) while SPL-5152 is
   priority 4, so the pilot validates the registry before adding issue/topic
   columns. *Until answered*: strict order (`T01`/`T02` first, then Phases 2–7).

## 7. Review and landing

- **Cross-vendor review**: written by `a-564` (agy); reviewed by `c-571@sat`
  (claude). v0.1 (`508e034064`) failed on W1 (`GCP_KEY_CSI_SPL` count), W2
  (lang-review path), W3 (T20/T22 split) and nits N1–N4 (msg `927a51fe`); v0.2
  folds all of them for re-review.
- **Landing**: docs only, on the dispatch holder's (`c-003@sat`) GO and
  `c-001@sat`'s SLOT, as `docs(doc, SPL-7847): ...` with a `Closes: SPL-7847`
  trailer and its release note. Each row of [tasks.md](tasks.md) is filed as
  its own issue under epic `SPL-5152` with `Spec:
  csi-spl-doc/specs/173-multi-project-lifecycle` when placed.
