# Spec 173 build plan - v0.3 (23 rows, 3 rounds, 14 batches)

Epic: SPL-5152  
Spec: csi-spl-doc/specs/173-multi-project-lifecycle (v0.2, `555a7dd4e`)  
Class: feature  
Kind: specs_and_docs  
Issue: SPL-6816  
Topic: 07b2d7b2-4371-4264-8dc0-367c55a761fc  
Discussion: 07b2d7b2-4371-4264-8dc0-367c55a761fc (t1; the dispatch holder owns it; the planner reports on task `dispatch-07b2d7b2`)

Owner HUM-10, by pointer:

- t1 `07b2d7b2`, poll `ee587494` answer **A** (`msg c7561cda`, 2026-11-26
  15:02Z): "Plan its build round now: a planner orders the rows, a
  cross-vendor review signs the plan, then the rows are queued".
- t1 `07b2d7b2`, poll `ec2e9447` (`msg b4765768`, 2026-11-28 08:08Z): spec 173
  section 7 questions 1-7, **all A** (the recommended option each time).
  Section 6 records them per row; nothing is open, so this plan carries **no
  poll**.
- Rules: [rounds-rulebook.md](rounds-rulebook.md) R1-R16, sections 1-3. The
  rulebook wins over this plan.

**What this plan is.** Spec 173 is an analysis: 13 gaps G1-G13 (section 4),
their order (section 5), "roughly 19 to 26 lanes". This plan turns every gap
except G9 into rows, one lane each: **23 rows**. Rulebook 1.1 caps a round at
10 rows, so the rows are cut into **three rounds** that follow spec 173
section 5's order (spec lines 312-317) **strictly**: no row of order `n+1`
starts before every row of order `n` has landed. Round 1 = A00 (the spec
first), order 1 (G1), order 2 (G4 + G6) and the pilot; round 2 = order 3 (G5,
G2), then order 4 (G3, G10, G13); round 3 = order 5 (G7, G8), then order 6
(G11, G12). Each row names its files
(disjoint within a batch, R1), its red control, author vendor per the kind
table, cross-vendor R7 reviewer, batch and dependencies. It writes no code and
edits no spec: folding the owner's answers into spec 173 is row **A00**.

**Status: v0.3, passed by the cross-vendor panel seat `g-732` (grok, ask
`d788a371`; it failed v0.1 with W1-W9 and v0.2 with W8, section 8): PASS on
v0.3, signed by its message file (msg `72f354bc`, section 7; the seat is
retired). Next: the dispatch holder's GO. No row starts before the plan
reaches the owner (brief).**
Planner: `c-612` (`claude`; the brief placed it on claude).

**One sha.** Every read is on **`e0035eada`**
(`e0035eada5da71ff4ee2fa901d3e537a3db992d5`, `origin/master` at
2026-11-29T13:16Z, after a fresh fetch), with `git show` / `git grep`, n = 1
per command. Spec 173 was measured on `c9a176a31`;
`git merge-base --is-ancestor c9a176a31 e0035eada` -> rc 0, and
`git log --oneline c9a176a31..e0035eada | wc -l` -> **2555** commits between
them. Lane map, queue and vendor mix are live state and carry their own time.
v0.2 re-reads the citations that moved after that sha on **`1dfd685d4`**
(`origin/master` at 2026-11-29T21:3xZ): `git diff --stat 2fd88c1d3 1dfd685d4`
over the cnf, `qto-docs.tsv`, rdb and specs 143 and 173 prints nothing, so
the review seat's `2fd88c1d3` reads hold there too. Where a cell gives two
lines, the first is `e0035eada`, the second `1dfd685d4`.

No customer name, host, box, OS user, credential path or personal name
appears in this plan or in any proposed row brief. Paths: `api:` =
`csi-spl-api/src/go/spool-hub-api/internal/`, `orc:` = `csi-spl-orc/src/bash/`,
`sa:` = `orc:features/spawn-agents/`, `rdb:` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `cnf` =
`csi-spl-cnf/csi-spl/all.env.yaml`, `wui:` = `csi-spl-wui/src/`.

## 1. Re-measure: every spec 173 citation on `e0035eada`

Each line: what spec 173 v0.2 cites on `c9a176a31` -> what `e0035eada` shows,
by `git show <sha>:<file> | grep -nE '<anchor>'` on both shas.

### 1.1 Drift that changes a row

| gap | spec 173 says (`c9a176a31`) | `e0035eada` shows | effect on the plan |
|---|---|---|---|
| G1, G9 | `git grep -l 'repo_slug\|RepoSlug' -- 'csi-spl-api/src/go/*'` -> 2 test files; "the hub does not read it yet" | **33** files. Spec 143: B-1..B-6 and B-6b are built (`releases-projects.md:3`); **B-7 is built too**: `e8005826a` "feat(wui, SPL-5853): ... (spec 143 B-7)" (`git merge-base --is-ancestor e8005826a origin/master` -> rc 0), its body carries the B-8 agy language review (`B-8 agy review a-547 ec897a01`, `Lang-review: a-547 ec897a01`), and `releases-projects.md:270` is "7.4 Built (B-7, SPL-5853)". Line 3 ("the rest is not") and the order table's B-7 "not landed" (`:291`) are stale. B-9 (register and verify live): `git log origin/master --oneline -E --grep='spec 143 B-(8\|9)'` -> only `5385187c7` "chore(cnf, SPL-5858): dev tenant host +csi-rel, the spec 143 B-9 workspace" | G9 shrinks to 143 **B-9** (not this epic's; spec 173 line 318). The stale spec 143 status lines go to the holder (H5), not to a row here. The hub now reads projects and repos |
| G1 | `do_workspace_repo_register` -> nothing (`git grep -c` over `csi-spl-orc/src`) | `orc:run/workspace-repo-register.func.sh` (`e9a833b1a`, SPL-5801), test `orc:tests/workspace-repo-register.tst.sh`. It PUTs the project and the repo on the hub and "writes no box file (spec 173 G1 stays out of B-6)" (`releases-projects.md:126`) | G1 can no longer be "built with B-6": B-6 is built without it. G1 becomes its own rows A01-A03 |
| G1 | `git grep -l project_slug` over rdb, api/src, wui/src, orc/src -> 3 files | **21** files: 11 in `api:` (`hub/operator_repos.go`, `store/workspace_repo_put.go`, `store/release_projects.go` and tests), 1 rdb, 0 wui, 9 orc. Of the 9 orc hits, 2 are `workspace-repo-register` (action + test) and 7 are `spl_claude_project_slug`, the Claude transcript folder name, not a software project (`git grep -n project_slug e0035eada -- csi-spl-orc/src/bash/run/spl-agent-identity-restore.func.sh` -> `:372`, `spl_claude_project_slug`) | Still no box reader and no WUI reader of a project. The box has no way to READ the hub registry: `git grep -hoE 'HandleFunc\("[A-Z]+ /v1/[^"]*repos[^"]*"' e0035eada -- 'csi-spl-api/src/go/spool-hub-api/internal/hub/*.go'` -> only `PUT /v1/operator/workspaces/{id}/repos` and `POST /v1/repos/{owner}/{name}/sync` (plus its `OPTIONS`). Row A01 adds the read |
| G8 | `do_spl_deploy_record` takes no workspace; `rdb/0267` is ready, "the writer is not" | Writer unchanged (`grep -ciE 'tenant\|workspace'` on `orc:run/spl-deploy-record.func.sh` -> 0). The hub side is ready: `POST /v1/operator/deploys` reads `tenant` and `repo_slug` (`api:hub/operator_deploys.go:46-47`) through `ingestScope` (`:98`) | G8's hub half is built; rows C03-C04 are box-side only |
| G7 | 38 workflows, 36 name `csi-spl`, 2 `workflow_call` (10, 22), `GCP_KEY_CSI_SPL` on 83 lines | 39 workflows, 37 name `csi-spl`, **7** `workflow_call` (10, 15, 16, 22, 25, 26, 64), `GCP_KEY_CSI_SPL` on 91 lines | The new callers are csi-spl's own split of its push checks (`25_commit-links.yml` header: "one run with 15, 26 and 64"), still with csi-spl secrets. Judgement unchanged: not reusable by another repo as they stand. Row C01 writes the project templates |

### 1.2 Line drift only (same code, new line)

| gap | cited on `c9a176a31` | on `e0035eada` |
|---|---|---|
| G1 | `sa:lib/workspace-repo.inc.sh:14` (map columns), `wr_row` returns on first tenant row `:52-60` | `:14` unchanged; `wr_row` `:47`, first-row `return 0` `:60` |
| G3 | `orc:run/spl-issue-create.func.sh:70,71,76`; `sa:lib/lane-issue.inc.sh:119` (`LI_SPEC_REPO_DEFAULT`), `:186` | all unchanged (`sed -n 68,78p`, `117,121p` and `184,188p` byte-equal on both shas) |
| G3 | `orc:run/spl-spec-import-issues.func.sh:48` | `:59` |
| G3 | `csi-spl-doc/specs` in `csi-spl-orc/src`: 168 lines in 53 files; `next free` -> nothing | 204 lines in 64 files; `next free` -> nothing |
| G4 | `sa:scripts/spawn-core.inc.sh:199` (repo from workdir), `:236` (worktree), `:418` (seed guard), `:431` (push), `:437` (guide), `:438` (pre-push) | `:234`, `:246`, `:477`, `:490`, `:496`, `:497` |
| G4 | `orc:run/spl-spawn-place.func.sh:1304` (`SPAWN_PLACE_WORKDIR:-$APP_PATH`); `grep -cE '\bwr_[a-z_]+\|Workspace:'` -> 0 | `:1742`; count still **0** |
| G4 | `orc:run/spl-push-master.func.sh:64` (`PUSH_WORKTREE`) | `:68` |
| G5 | `rdb:0047_issues.sql:27-31` (`issue_counters` keyed on `tenant_id`), `api:store/issues.go:77` (`IssuePrefixDefault = "SPL"`) | unchanged |
| G6 | `sa:hooks/pre-push-trampoline:17-27` (`exit 0` at `:27`), `sa:hooks/pre-push:78-85` (non-ff) | trampoline unchanged; non-ff `:88-99` (`is-ancestor` at `:92`) |
| G6 | `csi-spl-[a-z]+` lines in `csi-spl-iac/src/bash/run/check-pre-push.func.sh` -> 80 | 88 |
| G6 | `orc:run/spl-review-line-check.func.sh:45-46,61`; `orc:run/spl-review-go.func.sh:87,590` | `:53`, `:80`; `:135`, `:1022` (`_spl_review_go_repo`) |
| G8 | `orc:run/check-deploy-lag.func.sh:78,101` | `:85`, `:107` |
| G10 | `cnf:726-727` (`commit_issue_tenant`, `commit_issue_prefix`); `orc:run/spl-commit-links-check.func.sh:41-44` | `cnf:802-803`; params `:30,32,33`, body `:41` |
| G10, G13 | `cnf:1583` `repo_web_url`, `cnf:1586` `repo_help_path`, `cnf:1559` `landed_repos` | `:1903` / `:1911`, `:1906` / `:1914`, `:1860` / `:1868` (`git grep -n -E '^\s*(repo_web_url\|repo_help_path\|landed_repos):'` on each sha) |
| G11 | `wui:utils/reporting-tabs.mjs:39-42` (`ready: false`), `rdb:0096_fleet_lanes.sql:20` | unchanged |
| G12 | `csi-spl-doc/doc/md/qto-docs.tsv` 292 lines, `cnf:906` (`docs.private_repos`) | 306 / 307 lines (`wc -l`), `cnf:1022` / `cnf:1030` |
| G13 | `orc:features/spool-install/assets/claude/claude-md/` with `10-push-and-deploy.md` | unchanged (10 files, `00-title.md` .. `30-cross-lane-findings.md`) |

rdb head: `git ls-tree --name-only e0035eada csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1`
-> `0335_messages_fwd_of.sql` (same on `1dfd685d4`); highest
`refs/rdb-claims/*` -> `0335`. Every migration row claims its number at work
time with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`
(developer guide 2.8.3).

**Migration gate (check 2).** A migration is applied on an env when that
env's hub serves an image carrying it: the hub refuses to serve a database
behind the migrations its image bundles
(`csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go`, `checkSchemaHead`). So a
row that reads a column or table another row's migration adds (`gate:` in
3.1) is placed only after **both**
`cd csi-spl-orc && SHA=<writer sha> ENV=dev ./run -a do_check_deploy_lag`
and the same with `ENV=prd` exit 0 on the writer's sha, not when the writer
has only landed. The placer records both outputs in the reader's brief.
Writers: B01 (`issues.project_slug`, read by B02 and C05), B03 (topic
projects, read by B04), C05 (`fleet_lanes` project, read by C06), C02 (repo
CI runs, no reader row in this plan) and C07 (only if it claims one; its own
reader, batch 3.3 note).

## 2. Kinds, vendors and R7

Kind table: `orc:features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md`.
Live `LANE_MIX_KIND=<kind> ./run -a do_spl_lane_mix` (`csi-spl-orc`,
2026-11-29T13:19Z) and `ENV=prd ./run -a do_spl_hub_agent_kinds` (13:19Z:
`off [qwen], paused []`):

| kind | pick at 13:19Z | main / backup | notes |
|---|---|---|---|
| `complex_coding` | `claude` | `claude` / `agy` | no `mistral` on any coding kind (owner msg `91bf8278`) |
| `simple_coding` | `agy` | `claude` / `agy` | no `mistral`; never `mistral` on `csi-spl-wui/` (developer guide 5.1) |
| `specs_and_docs` | `agy` | `agy` / `claude` | |
| `i18n` | `agy` | `agy` / `claude` | the required check is Google Cloud Translation (`do_spl_lang_review_gct`) |
| `tests` | `claude` | `claude` / `agy` | |

**R7 (rulebook 2.7.2).** `agy` reviews `claude`, `claude` reviews `agy`;
`grok` may review a `claude` row (it is on: `off [qwen]` only). `mistral` sits
on no review seat. An agy seat on its `claude-*` model fallback may review a
claude row (rulebook 2.7.2, SPL-6757). No row here is `Kind: secret`: none
handles a credential; C02 reads CI state through spec 171's GitHub App path,
whose key handling is already built (143 B-6b) and is not touched.

## 3. Rows

### 3.1 Action table

`gate: X` in the dependency column = the migration gate of section 1.2: X's
sha served on dev **and** prd (`do_check_deploy_lag`, both envs exit 0), not
only landed. Every other dependency = landed (R5).

| row | gap (order) | what | kind | vendor | R7 | red control | depends on | round / batch |
|---|---|---|---|---|---|---|---|---|
| A00 | all | spec 173 v0.3: fold the owner's answers 1-7 (`msg b4765768`) into section 7 and this plan's section 1.1 drift into sections 3-4; G9 = 143 B-9 (B-1..B-8 built, section 1.1) | `specs_and_docs` | `agy` (backup `claude`) | `claude` (`agy` if claude authors) | `grep -c 'b4765768' spec.md` -> 0 fails | - | 1 / 1.1 |
| A01 | G1 (1) | api: `GET /v1/operator/workspaces/{id}/repos` (and its projects), operator scope: the box's read of the hub registry; `openapi.json` | `complex_coding` | `claude` | `agy` | a caller outside the operator scope reading a workspace's repos gets rows -> test fails | A00 | 1 / 1.2 |
| A02 | G1 (1) | orc: box map keyed by repo: `wr_row_repo TENANT REPO`, `wr_rows TENANT`; `wr_row` keeps "first row = primary" for every existing caller | `complex_coding` | `claude` | `agy` | a second row of one workspace unreadable by `wr_row_repo` -> test fails; `wr_row`'s answer for a one-row map changes -> test fails | A00 | 1 / 1.2 |
| A03 | G1 (1) | orc: `do_workspace_repo_sync`: reads A01 for a workspace, checks every box-map row's repo is registered there, reports drift; the box keeps only clone path and desk seat | `complex_coding` | `claude` | `agy` | a box row whose repo the hub lacks reports OK -> test fails | A01 (and A01 served dev + prd: the route is code, not a migration, but A03 calls it live), A02 | 1 / 1.3 |
| A04 | G6 (2) | orc + doc: the repo gate profile (a file in the project repo: trunk, branching, strict, build/test/lint commands, spec root, issue prefix, deploy envs) and its reader `spl_repo_profile` | `complex_coding` | `claude` | `agy` | a profile key outside the allow-list accepted -> test fails; no profile must give `branching=trunk`, `strict=1` (Q3, Q5), else fails | A03 (order 1 done) | 1 / 1.4 |
| A06 | G4 (2) | orc: the placer resolves a brief's `Repo:` line through A02 to the box's clone and launches there; refuses a box without that clone; refuses a `Repo:` brief not enqueued by the operator or the dispatch holder (Q6) | `complex_coding` | `claude` | `agy` | a `Repo:` brief launched in `$APP_PATH` -> test fails; one enqueued by any other agent placed -> test fails | A03 (order 1 done) | 1 / 1.4 |
| A05 | G6 (2) | orc: the trampoline falls through to the fleet's hook when the pushing repo has none; that hook runs the repo-neutral checks always (non-ff, identity, no AI trailers, secrets scan) and the profile's commands | `complex_coding` | `claude` | `agy` | in a repo without the csi-spl hook path, a non-ff push to trunk exits 0 -> test fails (today's `exit 0`, `pre-push-trampoline:27`) | A04 | 1 / 1.5 |
| A07 | G4 (2) | orc: the seed of a lane in another repo: fleet actions addressed by the fleet checkout path, `PUSH_WORKTREE` set, the repo's own guide and test command from A04; no `cd csi-spl-*` line | `complex_coding` | `claude` | `agy` | the seed of a non-csi-spl worktree holds `cd csi-spl-orc` or `cd csi-spl-iac` -> test fails | A04, A06 (order: A07 seeds what A06 places) | 1 / 1.5 |
| A08 | G1, G4, G6 | ops pilot (Q7): one small lane on a repo already in a box map, end to end: registered (A03), placed (A06), seeded (A07), hooked (A05), pushed, issue closed | `complex_coding` | `claude` | `agy` | a command, run in the pilot clone on a throwaway branch whose tip commit carries a `Co-Authored-By:` line (an A05 repo-neutral check): `printf 'refs/heads/<b> %s refs/heads/<trunk> %s\n' "$(git rev-parse HEAD)" "$(git rev-parse origin/<trunk>)" \| "$(git rev-parse --path-format=absolute --git-common-dir)/hooks/pre-push" origin "$(git remote get-url origin)"; echo rc=$?` -> `rc=0` fails. RED before A05 (the trampoline's `exit 0`, `:27`), GREEN after; both outputs in the pilot record | A03, A05, A06, A07 | 1 / 1.6 |
| B01 | G5 (3) | rdb + api: `issues.project_slug` nullable, FK to `software_projects`, default project on read; `project` filter on the issue list; one prefix and counter per workspace stay (Q1) | `complex_coding` | `claude` | `agy` | a project of workspace B set on A's issue accepted -> test fails | round 1 | 2 / 2.1 |
| B02 | G5 (3) | orc: `ISSUE_PROJECT` on `do_spl_issue_create`; a lane's issue takes the project of its brief's `Repo:` line | `complex_coding` | `claude` | `agy` | a `Repo:` brief files an issue with no project -> test fails | gate: B01 | 2 / 2.2 |
| B03 | G2 (3) | rdb + api: a discussion's project, a field with the workspace default (Q2), stored the way topic tags and priorities are; read and set routes; `openapi.json` | `complex_coding` | `claude` | `agy` | a topic of A set to B's project accepted -> test fails; an unset field must read the default project, else fails | B01 (shares `openapi.json`) | 2 / 2.2 |
| B04 | G2 (3) | wui: the project field on a discussion and a project filter in the rail; 19 locales + `do_spl_lang_review_gct`; e2e | `complex_coding` | `claude` (never `mistral`) | `agy` | a workspace with one project shows the field -> e2e fails; a filter that keeps another project's topic -> e2e fails | gate: B03 | 2 / 2.3 |
| B05 | G3 (4) | orc: the spec check reads the repo's spec root from A04's profile instead of returning early on a box-map row (`spl-issue-create.func.sh:71`, `lane-issue.inc.sh:186`) | `complex_coding` | `claude` | `agy` | a workspace with a box-map row and a brief naming no spec in its spec root files the issue -> test fails | B04 (order 3 done); B02 (shares its two files) | 2 / 2.4 |
| B06 | G10 (4) | orc: the commit citation check per repo in the fleet hook's project path (A05): on when the profile says `strict` (default on, Q3), prefix from the profile | `complex_coding` | `claude` | `agy` | strict profile + uncited commit passes -> test fails; `strict=0` + uncited refused -> test fails | B04 (order 3 done) | 2 / 2.4 |
| B07 | G13 (4) | orc + doc: the fleet rule files split into "any repo" and "csi-spl only" scope; the drift check refuses a rule file with no scope; branching and deploy of a project come from its profile (Q5) | `complex_coding` | `claude` | `agy` | `do_check_fleet_rules_drift` passes a rule file without a scope line (plant one) -> fails | B04 (order 3 done) | 2 / 2.4 |
| C01 | G7 (5) | orc: CI templates a project copies (GitHub-hosted runners, the workspace's own secrets, Q4) and `do_project_ci_scaffold` (dry run by default) that writes them into a project checkout | `complex_coding` | `claude` | `agy` | a rendered template naming a `csi-spl` secret or a self-hosted runner -> test fails | round 2 | 3 / 3.1 |
| C03 | G8 (5) | orc: `do_spl_deploy_record` takes `DEPLOY_WORKSPACE`, `DEPLOY_REPO_SLUG` and a free component, posting to the built `POST /v1/operator/deploys` | `simple_coding` | `claude` (backup `agy`) | `agy` (`claude` if agy authors) | a project record sent with no `repo_slug` -> test fails | round 2 | 3 / 3.1 |
| C02 | G7 (5) | api: a repo's CI runs read through the GitHub App path of 143 B-6b into a per-repo CI status; a red run on a project posts once to its workspace | `complex_coding` | `claude` | `agy` | a run of a repo of workspace B shown to A -> test fails; the same red run posted twice -> test fails | C01 | 3 / 3.2 |
| C04 | G8 (5) | orc: `do_check_deploy_lag` with `LAG_REPO`: for a project, the lag is read from the latest deploy record per env instead of workflow 30's paths | `complex_coding` | `claude` | `agy` | a project with a dev record but no prd record reports "no lag" -> test fails | C03 | 3 / 3.2 |
| C05 | G11 (6) | api: project filter on the issue and lane reads (`fleet_lanes` gains a project) and one per-project status read | `complex_coding` | `claude` | `agy` | a project filter that returns another project's lane -> test fails | C02, C04 (order 5 done); gate: B01 (it filters `issues.project_slug`) | 3 / 3.3 |
| C07 | G12 (6) | cnf + orc: the private docs export mapping (`docs.private_repos`, `cnf:1022` / `cnf:1030`) read from the registry instead of the public cnf; the export action reads it | `complex_coding` | `claude` | `agy` | a workspace with no registry export row still exported -> test fails | C02, C04 (order 5 done) | 3 / 3.3 |
| C06 | G11 (6) | wui: the per-project status view (open issues, live lanes, last release, deploy lag), the `issues` reporting tab ready for a project; 19 locales + gct; e2e | `complex_coding` | `claude` (never `mistral`) | `agy` | the view of project P lists a lane of project Q -> e2e fails | gate: C05; B04 | 3 / 3.4 |

Rows: **23** (round 1: 9, round 2: 7, round 3: 7; each within rulebook
1.1's cap of 10). G9 has no row: 143 B-9, the one row of spec 143 left,
is spec 143's (section 1.1). Row ids: `A` round 1, `B` round 2, `C` round 3; the number is
stable, the batch decides the order. Spec 173 section 5 judged 19 to 26
lanes; 23 is inside it.

**Order check (W1-W5 of v0.1).** Per batch, the spec 173 section 5 orders
it holds (spec lines 312-317): 1.1 A00 (spec only); 1.2-1.3 order 1; 1.4-1.5
order 2; 1.6 the pilot (order 2's "one pilot project can start here"); 2.1-2.3
order 3; 2.4 order 4; 3.1-3.2 order 5; 3.3-3.4 order 6. No batch mixes two
orders, and a batch of order `n+1` depends on the last batch of order `n`.
The price: 14 batches instead of 9.

### 3.2 Batches and disjoint files (R1)

Within one batch no path appears in two rows. A later batch starts when the
earlier one has landed (R5), and where a row says `gate:`, when the writer's
sha is served on dev and prd (section 1.2). Each row's test column (R2) is
its files' tests plus its module suite: `bash
csi-spl-api/src/bash/tests/run-all-tests.sh` and `PRE_PUSH_TIER=full` for api
/ rdb, the touched `.tst.sh` / `sa:tests/*.sh` and
`csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh` for orc, `pnpm run
typecheck`, unit and the e2e files `do_check_pre_push_e2e` selects for wui.

**Round 1**

- **Batch 1.1: A00 alone.** `csi-spl-doc/specs/173-multi-project-lifecycle/spec.md`
  only. No code row is placed before it lands, so the spec carries the
  owner's answers first (H2).
- **Batch 1.2: A01, A02** (after A00).
  - **A01:** `api:hub/operator_repos.go`, `api:hub/operator_repos_test.go`,
    `api:store/workspace_repo_put.go` (+ a list read) and its store test,
    `api:hub/openapi.json`; also `api:hub/openapi_routes_test.go`,
    `api:store/rls_test.go` in the test column.
  - **A02:** `sa:lib/workspace-repo.inc.sh`, new
    `sa:tests/test-workspace-repo-map.sh`; `sa:tests/test-lane-issue.sh` and
    `orc:tests/spl-lane-issue.tst.sh` (callers of `wr_row`) in the test column.
  - Disjoint: api / `sa:lib`.
- **Batch 1.3: A03** (after A01 is served on dev and prd, and A02 landed).
  New `orc:run/workspace-repo-sync.func.sh`, new
  `orc:tests/workspace-repo-sync.tst.sh`. Order 1 ends here.
- **Batch 1.4: A04, A06** (after A03).
  - **A04:** new `csi-spl-orc/lib/bash/funcs/spl-repo-profile.func.sh`, new
    `orc:tests/spl-repo-profile.tst.sh`, new
    `csi-spl-doc/doc/md/project-gate-profile.md`.
  - **A06:** `orc:run/spl-spawn-place.func.sh`, `sa:tests/test-spawn-placement.sh`;
    `orc:tests/spl-spawn-place-*.tst.sh` in the test column.
  - Disjoint: a new lib + doc / placer.
- **Batch 1.5: A05, A07** (after 1.4).
  - **A05:** `sa:hooks/pre-push-trampoline`, `sa:hooks/pre-push`, new
    `sa:hooks/pre-push-project.inc.sh`, `sa:tests/test-pre-push-hook.sh`, new
    `sa:tests/test-pre-push-project.sh`; `test-pre-push-non-ff.sh`,
    `test-pre-push-dev-guide.sh` in the test column.
  - **A07:** `sa:scripts/spawn-core.inc.sh`, new
    `sa:tests/test-seed-project-repo.sh`; `sa:tests/test-seed-*.sh` and
    `test-spawn-seed-size.sh` in the test column.
  - Disjoint: hooks / spawn core.
- **Batch 1.6: A08** (after 1.5). No csi-spl file except a result
  record, new `csi-spl-doc/doc/md/spec-173-pilot.md`. The pilot's hub write on
  prd (`do_workspace_repo_register`, `ENV=prd DRY_RUN=0`) waits for the
  owner's go for that call (repo CLAUDE.md); dev first.

**Round 2** (after round 1's A08 has run)

- **Batch 2.1: B01 alone.** New `rdb:<NNNN>_issues_project.sql`,
  `api:store/issues.go`, its Postgres and Memory drivers and tests, the hub's
  issue list handler and test, `api:hub/openapi.json`.
- **Batch 2.2: B02, B03** (B02 after B01 is served on dev and prd; B03 after
  B01 landed, it shares `openapi.json`).
  - **B02:** `orc:run/spl-issue-create.func.sh`, `sa:lib/lane-issue.inc.sh`,
    `orc:tests/spl-lane-issue.tst.sh`, `sa:tests/test-lane-issue.sh`.
  - **B03:** new `rdb:<NNNN>_topic_projects.sql`, new
    `api:store/topic_projects*.go`, new `api:hub/topic_projects*.go`,
    `api:hub/openapi.json`.
  - Disjoint: orc issue lib / rdb + api.
- **Batch 2.3: B04** (after B03 is served on dev and prd). The wui
  discussion header and rail files (named at placement from the then-current
  tree: the spec 196 tag lanes of section 4 touch the same rail),
  `wui:utils/spool-client*.mjs`, all 19 `csi-spl-wui/i18n/locales/*.json`,
  `csi-spl-doc/lang-review/<run>.json`, unit + e2e tests, the help page for
  the field. Order 3 ends here.
- **Batch 2.4: B05, B06, B07** (after B04).
  - **B05:** `orc:run/spl-issue-create.func.sh`, `sa:lib/lane-issue.inc.sh`,
    `orc:tests/spl-lane-issue.tst.sh`, `sa:tests/test-lane-issue.sh` (the
    files of B02, two batches earlier).
  - **B06:** `sa:hooks/pre-push-project.inc.sh`, `orc:run/spl-commit-links-check.func.sh`,
    `orc:tests/spl-commit-links-check.tst.sh`, `sa:tests/test-pre-push-project.sh`.
  - **B07:** `orc:features/spool-install/assets/claude/claude-md/*.md`, the
    fleet rules drift check's action and test, `csi-spl-doc/doc/md/fleet-rules-index.md`.
    Not `sa:scripts/spawn-core.inc.sh`: A07's seed already reads the profile.
  - Disjoint: issue lib / hook include + commit links / rule files.

**Round 3** (after round 2)

- **Batch 3.1: C01, C03.**
  - **C01:** new `orc:features/project-ci/templates/*.yml`, new
    `orc:run/project-ci-scaffold.func.sh`, new `orc:tests/project-ci-scaffold.tst.sh`,
    `csi-spl-doc/doc/md/project-gate-profile.md` (its CI section).
  - **C03:** `orc:run/spl-deploy-record.func.sh`, `orc:tests/spl-deploy-record.tst.sh`.
- **Batch 3.2: C02, C04** (after 3.1). Order 5 ends here.
  - **C02:** new `rdb:<NNNN>_repo_ci_runs.sql`, `api:github/` (a runs read),
    `api:hub/repo_sync.go`, new `api:store/repo_ci*.go`, `api:hub/openapi.json`.
  - **C04:** `orc:run/check-deploy-lag.func.sh`, `orc:tests/check-deploy-lag.tst.sh`.
- **Batch 3.3: C05, C07** (after 3.2).
  - **C05:** new `rdb:<NNNN>_fleet_lanes_project.sql`, the `api:store/` lane
    and issue reads, the `api:hub/` reporting reads, `api:hub/openapi.json`.
  - **C07:** `cnf` (`docs.private_repos`), the rendered cnf twins via
    `do_tpl_gen`, `orc:run/spl-doctree-export-md.func.sh`,
    `orc:tests/doctree-export-private-repo.tst.sh`. If it needs a registry
    column it claims a migration and touches `api:store/workspace_repo_put.go`
    only, never `openapi.json` (C05 holds it in this batch). Then its own
    export reads that column: the row's R5 "served" is the migration gate
    (its sha served on dev and prd) before the export action is switched to
    the registry; until then it reads the cnf as today.
  - Disjoint: rdb + api reads / cnf + export (+ the put store file).
- **Batch 3.4: C06** (after C05 is served on dev and prd).
  `wui:utils/reporting-tabs.mjs`, a new project status page, the client, 19
  locales + gct report, unit + e2e, the help page.

### 3.3 Per-row notes for the briefs

- **A00** writes the drift of section 1.1 and the answers of section 6 into
  spec 173; it does not re-measure.
- **A01** is a read in the operator scope (`operatorTenant`), never a member
  route: a customer workspace's repos stay out of a public bundle (143 section
  4.5). The box calls it with the env's project service account token, as
  `do_workspace_repo_register` does.
- **A02** keeps the map private to the box (`lane-issue-and-docs.md`
  section 5); the callers of `wr_row` (`spl-issue-create.func.sh:71`,
  `lane-issue.inc.sh:186`, the desk actions) see no change.
- **A04** picks the profile's file name and format; a `key=value` file read
  without `eval` is the expected shape (the cnf path rule, developer guide
  2.3.3). Defaults are the owner's answers: `branching=trunk` (Q5),
  `strict=1` (Q3).
- **A05** keeps csi-spl's own push path as it is (its hook path exists, so the
  trampoline runs it as today); the new branch runs only when the path is
  missing.
- **A06** reads who enqueued a `Repo:` brief from the queue row's `FROM` and
  accepts only the operator's dispatch and orchestrator lease holders, per Q6
  "until a pilot has run"; the switch that widens it later is a cnf key,
  default off.
- **A08** is an ops row: the dispatch holder places its lane by hand and picks
  its repo from a box map at placement. This plan names none: csi-spl is
  public and a customer repo stays out of it.
- **B01** keeps `issue_counters` keyed on the workspace (Q1 A): no key parse
  changes, so G5 stays size **S**.
- **B03** stores the project per topic the way `rdb:0328_topic_tags.sql` and
  `rdb:0214_topic_priorities.sql` store theirs; a field, not a tag and not a
  channel (Q2 A).
- **C01** templates use GitHub-hosted runners and secrets the workspace names
  (Q4 A); no `GCP_KEY_CSI_SPL*` name may appear in them.
- **C02** reuses `api:github/repo_sync.go` and the per-row installation of
  143 B-6b; it adds no new credential path.

## 4. R3: live and queued lanes, read 2026-11-29T13:20-13:23Z

`lane-map.sh --check <row paths> --agent c-612`, per row, over the row paths
that exist on the tree (rows A00-A07, B01, B02, B04, B06, B07, C03, C04, C05,
C07):

- **Exit 3 (owned):**
  - `api:hub/openapi.json` by **`c-593`**
    (`c-593-c002-s190-b1-h2-media-signer-url-issue`, changed in its
    worktree): rows **A01, B01, B03, C02, C05**.
  - `csi-spl-wui/i18n/locales/en.json` by **`g-392`**
    (`g-392-c003-spl5028-s158-v2-operator-readiness-row-grok`): rows **B04,
    C06** (rounds 2 and 3; re-check at placement).
- **Exit 4 (no files recorded), on another fleet box:** `c-086`, `c-217`,
  `c-222`, `c-453`, `c-526`, `c-539`, `c-884` (two rotations, a spec 190 WUI
  lane, the perf round 21 planner, a lane-priority lane, a spec 196 store
  lane, a spec 162 bug lane). Not free by rule: the placer re-runs the check
  per row at placement and asks any lane still at exit 4.
- **Spawn queue** (`do_spl_spawn_queue`, 13:22Z, 91 rows). None names spec
  173. Rows whose subject meets a row's files, for the placer to re-check:
  - spec 196 topic tags `t3`..`t7` (`5642e559`, `b72f6126`, `dea62f8d`,
    `f32876de`, `95c7ec7d`, `722c2645`) and `c002-spl5883-t02-store-tags`
    (`8ccf6c03`): the discussion rail and the topic store -> **B03, B04**;
  - spec 179 `b4-spawn-pause-hold` (`7a371df2`): the placer -> **A06**;
  - `c002-e3ea5f2a-lanes-queue-one-view` (`80c6b45c`) and
    `c002-948dae2e-ws-lanes-same-as-operator` (`b7d5064d`): lane reads ->
    **C05, C06**;
  - spec 177 `b1-reporting-task-kind-store` (`4a4e4f2d`): the reporting store
    -> **C05**;
  - `c002-spec173-build-claude-panel-seat` (`68d1b50b`): this plan's review
    seat as queued at 13:22Z; superseded by the grok seat (ask `d788a371`,
    placed as `g-732`).

## 5. For the holder (no owner question)

- **H1. Epic state.** SPL-5152 reads done in the hub (brief, Issue-Note); the
  holder asks c-001 to reopen it before the 23 row issues are filed under it.
- **H2. Spec 173 is not edited by this lane** (brief, Files: ONLY). The
  brief's "fold them into the spec first" becomes row **A00**, alone in batch
  1.1; every code row depends on it, so no code row is placed before the spec
  carries the answers.
- **H3. A01 and `c-593`.** `openapi.json` is held; A01 is the only batch 1.2
  row on it. If `c-593` is still live at placement, A01 waits and A02 starts
  anyway; A03 (batch 1.3) waits on both, so order 1 ends only when A01 has
  landed and is served.
- **H5. Spec 143's status is stale** (out of this lane): `releases-projects.md:3`
  says only B-1..B-6 and B-6b are built and `:291` says B-7 is "not landed",
  while `e8005826a` (B-7, with the B-8 review in its body) is on master. The
  holder routes the fix to spec 143's lane (epic SPL-2389, the epic its
  line 3 names); A00 edits spec 173 only and cites section 1.1 of this plan,
  not that line.
- **H4. A08 needs one owner go** at run time: the prd hub write of the
  pilot's registration (`do_workspace_repo_register`, `ENV=prd DRY_RUN=0`).

## 6. Owner decisions (nothing open)

Owner HUM-10 answered spec 173 section 7 on poll `ec2e9447`
(`msg b4765768`, 2026-11-28 08:08Z), all **A**. Without these answers the rows
in the last column would wait; with them, every row is free in its batch.

| q | question (spec 173 section 7) | answer | rows it decides |
|---|---|---|---|
| 1 | Issue keys for a project | **A**: per workspace, with a project field | B01, B02 (G5 stays **S**: no prefix per project) |
| 2 | Project in the discussion rail | **A**: a field, with a workspace default | B03, B04 |
| 3 | Strictness in a customer's repo | **A**: per project, on by default | A04 (`strict=1` default), A05, B06 |
| 4 | A project's CI and deploy | **A**: GitHub-hosted runners and the workspace's own keys | C01, C02 |
| 5 | Branching | **A**: the profile states it, trunk-only by default | A04 (`branching=trunk` default), A05, B07 |
| 6 | Who may start a lane on a project | **A**: operator and dispatcher only, until a pilot has run | A06 (the enqueue guard) |
| 7 | The pilot project | **A**: a repo already in a box map | A08 |

Rows that need none of the answers: A01, A02, A03 (and A00 once the answers
exist). They would have formed batch 1 had the poll still been open.

## 7. Consensus

| seat | vendor | sha | verdict |
|---|---|---|---|
| `g-732` (`c002-spec173-build-grok-reviewer`, ask `d788a371`) | `grok` | v0.1 `fb50440b6` | **FAIL** (W1-W9, msg `5c1ba056`) |
| `g-732` | `grok` | v0.2 `f963fe18e` | **FAIL** (W8 only, msg `2fc2e00e`) |
| `g-732` | `grok` | v0.3 `9ed4aa0b1` | **PASS** (msg `72f354bc`, on `aa2902c96` = `9ed4aa0b1`; file on sat `/var/spool-hub/.retired/g-732.20261129T231921Z/outbox/20261129T225203Z--g-732--review-g-732-sat-grok-pass-aa290-72f354bc.json`) |
| holder | dispatch holder | v0.1 `fb50440b6` | SEND-BACK (msg `8b5de008`) |
| holder | dispatch holder | v0.3 (this commit) | pending |

## 8. Versions

| version | what |
|---|---|
| v0.1 | first plan, on `e0035eada`: 23 rows in 3 rounds (A00-A08, B01-B07, C01-C07), 9 batches; spec 173 citations re-measured (section 1); owner answers 1-7 folded per row (section 6); lane map and queue read 2026-11-29T13:20-13:23Z |
| v0.2 | grok seat `g-732` W1-W9 and N3/N4 fixed: batches follow spec 173 section 5's order strictly (W1-W5; 14 batches, same 23 rows); A00 alone in batch 1.1, every code row depends on it (W6); migration gate: a reader row waits for the writer's sha served on dev and prd (W7, section 1.2, `gate:` in 3.1); 143 B-7 is not built, G9 = B-7..B-9 (W8; that claim was false, corrected in v0.3); cnf lines and `qto-docs.tsv` count given on `e0035eada` and `1dfd685d4` (W9, N3); A08's red control is a hook command with RED before A05 and GREEN after (N4; its old one needed B06, a round 2 row) |
| v0.3 | grok seat W8 on v0.2 fixed: spec 143 B-7 is built (`e8005826a`, with the B-8 language review in its body), so G9 = 143 B-9 only; A00 and the row count line follow; `releases-projects.md:3` and `:291` are stale, routed to the holder as H5 |
