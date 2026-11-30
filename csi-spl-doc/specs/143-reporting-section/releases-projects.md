# Releases: software projects of a workspace, the project drop box (SPL-4963)

Status: **Draft v0.2.10**. Rows B-1 (the schema, SPL-4983), B-2 (store and hub scoped, SPL-5108), B-3 (the contract, SPL-5475), B-4 (the store per project, SPL-5705), B-5 (the hub per project, SPL-5772), B-6 (registration and the box push per repo, SPL-5801) and B-6b (the hub's GitHub sync, its 5-minute loop, SPL-5808, then the webhook and "Sync now", SPL-6006, section 5) and B-7 (the drop box, repo pills, URL picks and the Unreleased card, SPL-5853, `e8005826a`) are built. B-8 (the language review of B-7's keys, a-547 `ec897a01`) was done inside B-7's commit, not as a commit of its own. The rest, B-9, is not built. The owner answered every question (section 9), nothing stays open. Epic SPL-2389.
Amends: [spec.md](spec.md) sections 2 and 6.1, and [spec 171](../171-workspace-own-repo/spec.md) where section 3 says so.
Topic: `93b73456-c662-4785-85ea-00986338a550` (HUM-10, prd t1).

`<WORKSPACE>`, `<BASE_DOMAIN>`, `<ORG>` and `<head+n>` are placeholders. The examples use the made-up project `web-shop`. As in spec.md, "workspace" is the term here; "tenant" appears only in code identifiers.

Why a sibling file and not a long section 2.5: spec.md is already over 1,100 lines and this folder already keeps later additions beside it (`incomes.md`, `expenses-cost-entries.md`, `costs-redesign.md`). Section 2.5 of spec.md points here.

## 1. The owner's words

| msg | text |
|---|---|
| `ae60a8d9` | "the releases tab should be able to track the releases also the development of pre-configured software projects from a drop box switch `https://<WORKSPACE>.<BASE_DOMAIN>/reporting/releases`" (host replaced by placeholders, the rest verbatim) |
| `8262d099` | "the ER model is as follows - each workspace might have 1 or many software projects and each software project might have one or many repos" |
| `cd72fcbd` | "the releases reporting view should be able to show the comits per software project ( which is configured for the workspace where the release is running and not only a single repo" |

## 2. Where this starts from

### 2.1 What runs today

Read on the tree at `7f5c87f35`:

- `release_notes` is estate-wide: no workspace, project or repo column, primary key `sha` alone (`0108_release_note.sql:14`, `:25`). `estate_deploys` is the same, read by everyone (`0202_estate_deploys.sql:42`).
- The hub reads both and drops the caller's workspace (`hub/reporting_releases.go:47`). The filter has no project or repo field (`store/reporting_releases.go:35`).
- The WUI has fixed area pills (`utils/reporting-releases.ts:48`) and no project control (`components/reporting/ReleasesFilterBar.vue:12`).
- Rows reach the table from the deploy-time ingest of this one repo (`csi-spl-orc/src/bash/run/release-note-ingest.func.sh`, `POST /v1/operator/release-notes`, `hub/release_notes.go:67`).

### 2.2 Spec 171 already designs most of the way

[Spec 171](../171-workspace-own-repo/spec.md) (SPL-4808) gives each workspace its own repo and scopes these tables. Its owner decisions bind this file and are not reopened: Q2 ingest (hub polls every 5 min, webhook, "Sync now", and a box may push), Q3 credentials (fleet GitHub App, optional KMS-sealed read-only token per workspace), Q4 (area from the commit scope, else the top folder; commits without trailers show subject and body), Q5 (per-commit cost visible to every member).

Spec 171 is **not built**: `git grep -c workspace_repos origin/master -- csi-spl-rdb csi-spl-api csi-spl-wui csi-spl-orc` prints nothing on 2026-11-07, and `git log origin/master --grep=SPL-4808` shows only `docs(` commits. So this amendment changes its design on paper, with no migration to undo.

Spec 171 stops at workspace -> repo. The owner's ER model puts a project between them. Its Q1 (repos per workspace, poll `4b5869d5`) closed with the owner's answer in msg `24e35756`: many repos, grouped by project, one primary (section 9, Q1).

## 3. What changes in spec 171

Spec 171 stays the authority except for these points. Its Q1 records the answer and points here; the rest of its text is not edited.

| # | Spec 171 says | This file says | Why |
|---|---|---|---|
| A1 | `workspace_repos` hangs directly off the workspace (§3.2) | Each repo row also names its project (section 4) | The owner's ER model |
| A2 | `release_notes` key `(tenant_id, sha)`, and `commit_token_burn` refers to it (§3.3.1 step 3, §3.3.3) | `(tenant_id, repo_slug, sha)`, in both | With several repos, a fork or a split repo shares shas inside one workspace. The narrower key leaves one row for both repos, so one of them loses that commit |
| A3 | Only a primary repo's slug is unique across workspaces (`workspace_repos_primary_slug_idx`) | Every repo slug is unique across workspaces (section 4.3) | Non-primary repos are now normal, and the guard must cover them too |
| A4 | The anonymous release-note read stays, now scoped to the workspace (§3.5 item 2) | Anonymous readers get only repos flagged `notes_public` (section 6.3) | **A private repo would leak.** Those reads are public because the rows come "from the public trunk" (`hub/release_notes.go:35`, SPL-4530). A customer's private repo breaks that premise: its commit subjects would be readable with no session on the workspace's host |
| A5 | One `repo` object on the daily answer (§3.5 item 1) | `project` and `repos[]`, and each commit names its `repo_slug` (section 6.2) | One project shows several repos |
| A6 | Trailer-free commits show "subject and body" (Q4) | `release_notes` gains a `body` column (section 4.3) | The decision stands, but the table has no column to hold a body: `grep -nw body` on the `release_notes` migrations (0108, 0114, 0177, 0261) -> one line, `0261_release_note_issue_keys.sql:14`, a comment |
| A7 | The hub sync writes to `PutReleaseNotes` (§3.4.1) | It writes through `buildRows` (`hub/release_notes.go:160`) | The ban filter and the row checks live there (`:168`); a direct write would skip them |

## 4. ER model and tables

### 4.1 The model

```
workspace 1 --- n software project 1 --- n repo 1 --- n commit (release_notes)
                                              1 --- n deploy (estate_deploys)
```

A repo belongs to exactly one project. Commits attach to the repo, never to the project directly, so moving a repo to another project moves its history with it and rewrites no commit row.

### 4.2 New table `software_projects`

```sql
CREATE TABLE software_projects (
    tenant_id    text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    project_slug text        NOT NULL CHECK (project_slug ~ '^[a-z0-9][a-z0-9-]{0,47}$'),
    name         text        NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    is_default   boolean     NOT NULL DEFAULT false,
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, project_slug)
);

CREATE UNIQUE INDEX software_projects_one_default ON software_projects (tenant_id) WHERE is_default;

ALTER TABLE software_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE software_projects FORCE ROW LEVEL SECURITY;
CREATE POLICY software_projects_tenant_read ON software_projects
    FOR SELECT
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
CREATE POLICY operator_scope ON software_projects
    FOR ALL
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
```

The same shape as `workspace_repos`: members read, only the operator scope writes. The slug is the URL value and never changes; `name` may.

The gates that must learn the table: `rlsTables` (`store/rls_test.go`), `tenantReadOnlyTables` and `seedTenantAll` (`store/crosstenant_test.go`), and `notChannelTables` (`channelmove/catalogue.go`).

No archive column in v1: a later forward-only migration can add it when a project first retires.

### 4.3 Changes to spec 171's tables, before they are created

- `workspace_repos`:
  - add `project_slug text NOT NULL` with `FOREIGN KEY (tenant_id, project_slug) REFERENCES software_projects (tenant_id, project_slug) ON DELETE CASCADE`. It cascades because both tables also cascade from `tenants`: a workspace delete must succeed whichever path runs first (B-1 tests it);
  - add `notes_public boolean NOT NULL DEFAULT false` (A4);
  - replace `workspace_repos_primary_slug_idx` with `CREATE UNIQUE INDEX workspace_repos_slug_once ON workspace_repos (repo_slug)` (A3), and drop the plain `workspace_repos_slug_idx` it makes redundant.
- `is_primary` keeps spec 171's meaning, one per workspace: the repo that chat commit links, the settings page and an ingest naming no repo all use. A commit hash in chat still links to the primary repo only, so a hash from another repo gets a wrong link. That is a known v1 limit.
- `release_notes`:
  - Step A adds `CREATE UNIQUE INDEX release_notes_tenant_repo_sha ON release_notes (tenant_id, repo_slug, sha)` in place of spec 171's `release_notes_tenant_sha`, and Step C makes it the primary key. It must be an index and not a `UNIQUE` constraint: `ADD PRIMARY KEY USING INDEX` refuses a constraint's index with `index "..." is already associated with a constraint`. Built (B-3, `*_release_notes_deploys_rls_contract.sql`): the key keeps the name `release_notes_pkey`, so the index is renamed to it, and a write that names no workspace now fails (no `t1` default);
  - add `body text NOT NULL DEFAULT '' CHECK (length(body) <= 2000)` (A6);
  - add `CREATE INDEX release_notes_tenant_repo_time ON release_notes (tenant_id, repo_slug, committed_at DESC)` for the report's window.
  - Step A does not rebuild `release_notes_release_key`: B-2's migration does, as amended in spec 171 section 3.3.1 step 4, because the old hub's list needs the old index until then.
- `commit_token_burn`: `repo_slug` joins its primary key and its foreign key (A2).
- No foreign key from `release_notes` or `estate_deploys` to `workspace_repos`, as in spec 171. The ingest refuses a `repo_slug` the workspace has not registered, extending spec 171's `409 repo_not_registered`.
- Reporting's SQL tab admits `software_projects` and `workspace_repos`, a recorded choice: they hold a workspace's own rows and no secret column, so an admin there can read that workspace's `auth_mode`, `github_installation_id`, `live_url` and `sync_error`, which the member-facing projects answer (section 6.1) leaves out. `estate_deploys` stayed refused there until B-3: from B-1 it had a `tenant_id` but its read policy was still `USING (true)`. From B-3 `release_notes` and `estate_deploys` read through `app.tenant_id`, so the tab admits both, scoped to the workspace.

### 4.4 How csi-spl maps in

- Workspace `t1`, as spec 171's core invariant says (`hub.commit_issue_tenant`, `all.env.yaml:722`). One project, slug `csi-spl`, `is_default = true`, with one repo `csitea/csi-spl`, `is_primary = true`, `notes_public = true`.
- Spec 171's seed gains the project row, in the same operator-scope block and with the same no-op on a database with no `t1`.
- Every existing row gets `repo_slug = 'csitea/csi-spl'` by spec 171's backfill. Nothing else moves.
- Every other workspace stops seeing csi-spl rows, as the owner already required (spec 171 msg `0fcabe44`).

### 4.5 How a project is pre-configured

Decided: **the operator registers, workspace admins do not** (section 9, Q2).

- Not cnf: `csi-spl-cnf` is in this public repo, and a customer's repo name must not ship in it (`lane-issue-and-docs.md` section 5).
- Not a workspace admin form in v1: the fleet GitHub App can read every repo it is installed on, so a free-typed slug could point one workspace at another's private repo. Spec 171 made `repo_slug` operator-only for this reason.
- The path: `PUT /v1/operator/workspaces/{id}/projects/{project}` (name, default flag) and spec 171's `PUT /v1/operator/workspaces/{id}/repos`, now with a required `project_slug`. Driven by the box action `do_workspace_repo_register` with `WORKSPACE_PROJECT=<slug>` as a new required input. It fails fast when the input is missing, with no default.
- A workspace's first project becomes its default. A project with no repo yet is not listed by the reads, so "1 or many repos" holds for what a member sees.
- Built (B-6): `PUT /v1/operator/workspaces/{id}/repos` (`hub/operator_repos.go`, store `PutWorkspaceRepo` in the operator scope) takes `{repo_slug, project_slug, repo_web_url, trunk_branch, auth_mode, is_primary, notes_public}`. A project the workspace lacks answers `404 unknown_project`, a slug another workspace holds `409 repo_taken`. A workspace's first repo becomes its primary; `is_primary` moves it, a `false` never moves it away. The box action is `cd csi-spl-orc && ENV=<env> WORKSPACE_ID=<WORKSPACE> WORKSPACE_PROJECT=<slug> WORKSPACE_REPO_SLUG=<ORG>/<REPO> WORKSPACE_REPO_WEB_URL=https://... DRY_RUN=0 ./run -a do_workspace_repo_register`: it PUTs the project, then the repo. It reads nothing from the cnf and writes no box file (spec 173 G1 stays out of B-6).

## 5. Ingest

Spec 171 §3.4 stands (sync, webhook, box push, credentials). This file only adds what several repos need.

- **Per repo**: `last_synced_sha`, `version_tag_glob`, `trunk_branch` and the credential already sit on each repo row, so the sync treats two repos of a project as two independent walks.
- **Identity**: read-only (Contents and Metadata) through the App installation or the row's sealed token, as Q3 decided. This file names no credential or key path.
- **Trailers are optional** outside csi-spl (Q4). A trailer-free commit stores its body (A6) and state `skip`, not `missing`: per spec 065, `missing` means a commit bypassed the trailer rule, and that rule does not bind another project's repo. The parser (`hub/release_notes_parse.go:110`) takes this from the repo row, never from the repo's name.
  - **Interim rule (B-6, c-001 msg 76363745):** the rule binds the repos of the operator workspace only, read from the workspace of the repo row the ingest resolved (`trailersOptional`, `hub/release_notes.go`). In any other workspace a commit with no `Lay-*` / `Tech-*` trailer at all is `skip` and stores its message after the subject as `body` (up to 2000 bytes, through the same ban filter). A commit with some trailer is derived as before (`ok` or `missing`). A per-repo "trailers required" column is a later migration row, not B-6.
- **Box push per repo (B-6)**: `do_release_note_ingest` reads a workspace clone with `RELEASE_NOTE_REPO_PATH`, and then requires `RELEASE_NOTE_TENANT` and `RELEASE_NOTE_REPO_SLUG` (no default, so a workspace's commits never land in the operator workspace). Its versions come from that clone's own tags (`RELEASE_NOTE_TAG_GLOB`, default `v*`, kept as written): the nearest tag at or after the commit on its trunk. A repo whose tags carry a path prefix names it in the glob, `RELEASE_NOTE_TAG_GLOB='shop-wui/v*'` (git's `*` stops at a `/`, so `shop-wui*` matches none), and its version is the tag after its last `/` (`shop-wui/v1.2.0` -> `v1.2.0`), because a stored version holds no `/` (rdb 0267); the hub's sync (B-6b) applies the same rule to `version_tag_glob`. The glob is `/`-joined parts of letters, digits, `.`, `_`, `-` and `*`, at most 64 bytes; a leading `/`, an empty part, a part starting with `.` or any `..` is refused (SPL-6277). The batch carries `tenant` and `repo_slug`, and the hub runs every row through `buildRows`. The hub's own GitHub sync is row B-6b.
- **The hub's own GitHub sync, built (B-6b: the sync and its loop SPL-5808, the webhook and "Sync now" SPL-6006)**: `internal/github/repo_sync.go` reads one repo through an App installation (the row's `github_installation_id`, else the hub's) or, for `auth_mode = 'public'`, with no credential; `internal/hub/repo_sync.go` syncs it; `internal/store/repo_sync*.go` reads the rows and writes the state back in the operator scope. No migration: the columns are 0266's.
  - Every 5 minutes the loop takes each `workspace_repos` row with `auth_mode` `github_app`, `public` or `pat_kms`, one at a time, one hub instance per repo (a Postgres advisory lock). `ingest_only` rows stay the box's.
  - It reads the trunk commits newer than `last_synced_sha` (a first sync: the newest 2000). A cursor that is not among the newest 2000 (history rewritten, or a larger gap) is written back `error`, naming the gap; what was read is stored and the cursor moves to the new head, so the next sync is `ok` again. A commit's area is its subject's scope, else the top folder most of its files changed (one commit read each, at most 300 per sync), less the row's `area_strip_prefix`.
  - A commit's version is the nearest version tag at or after it on trunk, of this repo only, from up to 5000 tags and 5000 releases (a repo with more is an `error`, never a cut list). A version tag is a tag that matches `version_tag_glob` or the tag of a published GitHub Release; a tag the hygiene filter would redact is none. `released_at` is when the sync first saw the tag; a Release's own publish time needs a store change, a later row.
  - Every row goes through `buildRows`, with the workspace's own issue prefix and trailer rule, then `PutReleaseNotes`. A tag pushed after its commits were stored versions them, only where no version is set, so no commit is read twice.
  - It writes `last_synced_sha`, `last_synced_at`, `sync_status` (`ok` or `error`) and `sync_error` back on the row. A repo is synced only as the workspace that registered it: any other slug is refused before a GitHub call.
  - `pat_kms` has no sealed-token store yet (`workspace_repos` has no token column and `workspace_vendor_keys.kind` names no `github`): such a row is written back `error`, `pat_kms: no sealed token store yet`. Building that store is a later rdb row.
  - Off unless `SPOOL_HUB_REPO_SYNC_ENABLED=true`. It reads through the Docs edit App (`SPOOL_HUB_DOCS_EDIT_GITHUB_APP_ID`, `SPOOL_HUB_DOCS_EDIT_INSTALLATION_ID`, the key in `SPOOL_GITHUB_APP_KEY`); `SPOOL_HUB_REPO_SYNC_GITHUB_API` overrides the API base, else `SPOOL_HUB_DOCS_EDIT_GITHUB_API`. With no App key it reads `public` rows only.
  - **"Sync now"** (`POST /v1/repos/{owner}/{name}/sync`, `internal/hub/repo_sync_routes.go`): a workspace admin, signed in as themself, syncs one of the workspace's registered repos at once. 404 `not_registered` for any other slug, before a GitHub call; 409 `sync_busy` while another sync holds the repo; 503 `repo_sync_off` while the switch is off.
  - **The webhook** (`POST /v1/webhooks/github`, spec 171 section 3.4.1): mounted only while the switch is on and `SPOOL_HUB_REPO_SYNC_WEBHOOK_SECRET` is set. `X-Hub-Signature-256` is checked in constant time (401 otherwise); a body over 1 MiB is 413 with no sync. A push to a row's trunk branch, or a release, starts one background sync per workspace that registered the repo and answers 202. At most one such sync runs per workspace and repo, a trigger whose repo is already syncing is dropped (the loop catches up), and each runs on its own context with a 4-minute deadline.
  - **The switch and the webhook secret are set only on the owner's go, after the live console steps** (SPL-6006, GO msg 95aab05f): the Docs edit App granted read on each synced repo, its webhook pointed at the hub's `/v1/webhooks/github` for push and release events, and the secret put in its Secret Manager slot. The dispatcher takes those steps to the owner; no agent sets either.
  - Tests: `internal/hub/repo_sync_test.go` (two repos on a fake GitHub, `internal/github/githubtest/repos.go`), `internal/hub/repo_sync_gaps_test.go` (a rewritten trunk, a 2001-commit gap, one target read per tick), `internal/hub/repo_sync_routes_test.go` ("Sync now", the webhook, its bounds, off by default), `internal/github/repo_sync_test.go` (1001 tags read, 5001 an error) and `internal/config/repo_sync_default_test.go`.
  - Not built: the WUI "Sync now" button (a WUI row), the `pat_kms` token store (an rdb row) and the live steps above.
- **Tags as versions**: as csi-spl does it, a commit's version is the first tag on trunk that contains it, within that repo only. `released_at` comes from the GitHub Release's publish time when one exists, else the time the sync first saw the tag. An untagged commit has `version` NULL and counts as unreleased.
- **Other git hosts**: `provider` allows them, but the hub syncs only GitHub in v1. Any other host uses the box push (`auth_mode = 'ingest_only'`).
- **No default URLs**: the box action requires `WORKSPACE_REPO_SLUG`, `WORKSPACE_REPO_WEB_URL` and `WORKSPACE_PROJECT`, each `: "${VAR:?...}"`. The hub's API base stays the cnf value (`github_api`, `all.env.yaml:895`).
- **Personal data**: the sync stores no commit author name or email, as `release_notes` holds none today. The body passes the same ban filter as the rest of the row.

## 6. API

### 6.1 The list for the drop box: `GET /v1/reporting/releases/projects`

Mounted beside the two reads (`routeReportingReleases`, `hub/reporting_releases.go:36`), with its `OPTIONS` route and its `openapi.json` entry. The projects of the caller's workspace, default first, then by name:

```json
{
  "configured": true,
  "default": "web-shop",
  "projects": [
    {
      "slug": "web-shop",
      "name": "Web shop",
      "is_default": true,
      "repos": [
        { "slug": "<ORG>/web-shop-api", "web_url": "https://example.com/<ORG>/web-shop-api", "commit_path": "/commit/", "trunk_branch": "main", "sync_status": "ok", "last_synced_at": "2026-11-07T06:00:00Z" }
      ]
    }
  ]
}
```

With no project: `{"configured": false, "default": "", "projects": []}`, and the WUI shows spec 171's empty state. `auth_mode`, `github_installation_id`, `live_url` and `sync_error` stay out of the answer.

### 6.2 The filter on both reads

`GET /v1/reporting/releases/daily` and `/commits` gain:

| param | meaning |
|---|---|
| `project` | a project slug of the caller's workspace. Absent: the workspace's default project. Never "every project" (section 9, Q5) |
| `repo` | optional, a repo slug of that project. Absent: every repo of the project |

- The hub resolves them to a repo list and passes it as a new `Repos []string` on `ReleaseReportFilter`. The store **refuses an empty list** (`ErrNoRepos`) rather than reading everything, so a bug fails closed.
- Built (B-5): `releaseReportScope` (`hub/reporting_releases.go`) resolves the two params, and an absent `project` reads the default project, as B-4's bridge did. A workspace with no project gets `200` with `configured: false` and no rows; a `repo` alone, with no project, must be a repo of the default project.
- Bad shape: `400 bad_query`, as today. A project or repo the workspace does not have: `404 unknown_project` / `404 unknown_repo`, the same answer whether it does not exist or belongs to another workspace, so the status reveals nothing.
- No project configured: `200` with `configured: false` and no days.

The daily answer adds, and each day gains `repos`:

```json
{
  "configured": true,
  "project": { "slug": "web-shop", "name": "Web shop" },
  "repos": [ { "slug": "<ORG>/web-shop-api", "web_url": "https://example.com/<ORG>/web-shop-api", "commit_path": "/commit/", "sync_status": "ok", "last_synced_at": "2026-11-07T06:00:00Z" } ],
  "unreleased_commits": 14,
  "days": [ { "date": "2026-11-07", "commits_count": 9, "repos": { "<ORG>/web-shop-api": 6, "<ORG>/web-shop-wui": 3 } } ]
}
```

(`days` is cut down here; its other fields stay as in spec.md 2.4.1, plus spec 171's `available_areas` and `available_kinds`.)

Three existing behaviours change with this:

- `total_versions` counts distinct `(repo_slug, version)`. It counts the version string alone today (`store/reporting_releases.go:185`), which would make two repos' `v1.0.0` one release.
- Deploys on a day are those of the selected repos. Each deploy and each commit names its `repo_slug`, and a commit's link comes from its own repo.
- Without a deploy report a project's days keep the existing neutral "Deploys: not recorded".

### 6.3 Release notes page and Flow

These stay single-repo in v1, which keeps the change small: the modal list, `GET /v1/release-notes` and the Flow release lines read the workspace's **primary repo** only. Otherwise two repos' `v1.0.0` would merge into one version and share one read mark (`f:rel:<version>`, `store/flow_fold.go:164`).

`GET /v1/release-notes/{ref}` takes an optional `repo`, so a commit row from another repo can open its own note. It must belong to the workspace; absent means primary.

**The version card's dialog is the platform's (SPL-6274)**: the Release notes dialog and `/releases/<ref>` read with `scope=platform` in every workspace (owner HUM-10, t1 `95c5be35`, msgs `315e9644` and `228bbd19`; spec 065 7.1 item 6): the operator workspace's primary repo, read as a visitor of it (its `notes_public` repos only) unless the session is a member there. Without the scope both reads stay the workspace's own, as this section says; the workspace's own projects are read in Reporting -> Releases (`/v1/reporting/releases/*`), unchanged. A `repo` that is not the operator workspace's answers 404 in that scope.

**Anonymous readers (A4)**: with no member session (`releaseReader`, `hub/release_notes.go:186`), these reads return rows of repos with `notes_public = true` only. A workspace whose primary repo is not flagged answers an anonymous reader with an empty list, and `/releases/<ref>` with 404. A member session reads every repo of the workspace.

### 6.4 Access (spec.md 6.1)

Access comes through the workspace (owner, msg `cf6a27b3`, section 9, Q4): a member of a workspace reads the releases of every repo of that workspace's software projects. There is no per-repo or per-project access list.

- **Member**: reads the projects and both reports, as the Releases tab admits today (`humanTenant`, `hub/reporting_releases.go:47`), and the release notes of every repo of the workspace (section 6.3).
- **Reader with no login**: sees only repos flagged `notes_public`, and only through the release-note reads of section 6.3. The projects route and both reports refuse them, as the reports do today (`hub/reporting_releases.go:52`). A session of someone who is not a member of this workspace counts as no login.
- **Cost fields** follow spec 171's Q5. **Registration** is operator scope only (section 9, Q2).

B-5 changed one thing for this to hold: `releaseReader` (`hub/release_notes.go`) now reads the session when the page names a workspace too, so it tells a member of that workspace from a reader with no login. Before B-5 every visitor there got the member's answer.

How B-5 builds 6.3 (SPL-5772):

- The store's three note reads (`ReleaseNote`, `ListReleaseNotes`, `ReleaseNotesOfVersion`) take a repo, `""` for every repo. A version's `seq` counts that repo's rows.
- The hub picks the repo with `noteRepo`: the `repo` param, else the primary repo, read from `ReleaseProjects` (each repo carries `IsPrimary` and `NotesPublic`, never in the answer). A repo the workspace lacks, or a private one for a reader with no login, answers like an unknown one: an empty list, or `404 not_found` on `{ref}`. A member of a workspace with no primary repo reads every repo, as before B-5; a visitor there reads nothing.
- The Flow's release lines and its release badge fold the primary repo's rows only (`flowPrimaryRepoSQL`, `store/flow_fold.go`), in the store, so the hub passes nothing. A workspace with no primary repo keeps every row.
- Each note the hub answers names its `repo_slug`.
- The operator route of section 4.5, `PUT /v1/operator/workspaces/{id}/projects/{project}` with `{name, is_default}`, takes the operator token, like the ingest, and answers `{workspace, project, name, is_default}` (`hub/operator_projects.go`, store `PutSoftwareProject`). A `false` never moves the default away.

## 7. WUI

### 7.1 The drop box

- A `<select>` first in the filter bar (`ReleasesFilterBar.vue:12`), hook `data-test="releases-project"`, loaded once from the projects route.
- One project: its name as plain text, no control. No project: spec 171's empty state and no filter bar.
- A project with more than one repo also shows a repo row of pills with counts, the same pattern as kinds and areas, hook `releases-repo-<slug>`. One pill on filters to that repo.
- Commit rows and deploy chips show the repo's short name only when the project has more than one repo, so csi-spl looks as it does now.

### 7.2 The URL

- `?project=<slug>&repo=<org/name>`, read on load and written with `router.push` on a pick, so a link keeps the pick and Back undoes it. Only these two go into the URL; range and pills stay as they are.
- No param: the workspace's default, and the URL stays clean.
- A stale param (404 from the hub): fall back to the default with `router.replace`, no error shown.
- Picking a project clears `repo` and the area picks, since areas differ per project, and keeps kinds, range and search.
- The label cloud's cache key must include project and repo: today it is range and search only (`pages/reporting/releases.vue:74`), so a switch would show the last project's counts.
- `releaseQuery` (`utils/reporting-releases.ts:70`) sends the two params. `mockReleaseReport` (`:318`) gains two projects, one with two repos, because the offline e2e runs only on the mock.

### 7.3 What "development" shows in v1

The owner asked for "the releases also the development". v1 adds no new view, only what the rows already hold:

- commits per day across the project's repos (the existing day list, now per project);
- a new KPI card, `14  -  Unreleased`, commits in the window that no tag carries yet, in the existing one-line card form (spec.md 2.2);
- commits per repo, as counts on the repo pills.

Open work is left out of v1 (section 9, Q6): nothing links an issue to a project, and guessing one from commit citations would miss every issue not yet cited.

### 7.4 Built (B-7, SPL-5853)

- `utils/reporting-releases.ts`: `releaseProjectsRead` (the projects route, read once), `releasePickOf` (the URL's `project` and `repo` checked against that list; a stale one falls back to the default, and the default project is no param), `releasePickQuery`, `repoShort`; `releaseQuery` sends `project` and `repo`; `releaseSummary` carries `unreleased` (`unreleased_commits`). The mock serves two projects, `spool` (default, one repo, the commits it always served) and `web-shop` (two repos, nine unreleased commits), and answers a stale pick with 404 as the hub does.
- `pages/reporting/releases.vue`: a pick is `router.push`, a stale one `router.replace`; a 404 the list did not catch falls back the same way, with no error shown. The label cloud's key is project, range, search and repo; the repo pills' counts come from a read without the repo pick. A workspace with no project (`configured: false`) shows `reporting.releases.unconfigured` and no filter bar: that is the only part of spec 171 Lane 4 built here. Dynamic areas (`available_areas`, not served by the hub), per-commit cost and binding `ReleaseNotesDialog.vue` / `commit-links.client.ts` to the project's repo stay a later row.
- `ReleasesFilterBar.vue` (drop box `releases-project`, or the name as text for one project; pills `releases-repo-<short name>`), `ReportingReleasesSummary.vue` (card `releases-kpi-unreleased`), `ReleasesDailyList.vue` (the repo's short name on rows and deploy chips only for a project with more than one repo).
- Keys: `reporting.releases.project_label`, `repo_label`, `kpi_unreleased`, `unconfigured`, drafted in all 19 locales, outside the first-screen catalogue; the language review is B-8.
- Tests: `tests/unit/reporting-releases.test.mjs` (B-7 block), `tests/e2e/releases-project-picker.test.mjs` at 1440 and 390 px (P1..P7). Red control: the cloud key without project and repo fails P7 at both widths (the old project's counts stay).

## 8. Build rows

One row, one lane, in this order. Rows B-1 to B-3 and B-6 are spec 171's Lanes 1, 2, 2b and 3 **as amended here**, so they replace those lanes rather than run beside them. Spec 171's expand, deploy, contract order is kept: no non-`t1` registration before B-3 is live on dev and prd. Spec 171 Lane 4 (dynamic areas, empty state, workspace commit links) runs with B-7 and goes through the same language review.

| ID | Area | Summary | Test | Red control |
|---|---|---|---|---|
| B-1 | `rdb` | Spec 171 Lane 1 plus `software_projects`, the columns and indexes of 4.3, and the `t1` project seed | `PRE_PUSH_TIER=full ./run -a do_check_pre_push`; the RLS and catalogue gates name the new table; deleting a workspace with a project and a repo succeeds | A second default project in one workspace, and one repo slug registered in two workspaces, each fail on their unique index |
| B-2 | `api` | Spec 171 Lane 2: store and hub scoped by workspace, upserting on `(tenant_id, repo_slug, sha)`; its migration rebuilds `release_notes_release_key` guarded | Spec 171 Lane 2's list, plus the same sha stored in two repos of one workspace keeps two rows | With spec 171's two-column key, the shared-sha test reads one row |
| B-3 | `rdb` | Spec 171 Lane 2b: contract, the three-column primary key | Spec 171 Lane 2b's list; the shared-sha rows survive the swap | A second row with the same workspace, repo and sha fails on the primary key |
| B-4 | `api` | Store: `ReleaseProjects`, `Repos` on the filter, the unreleased count, per-repo day counts, versions counted per repo, in the Postgres and Memory drivers | Store tests: one project's report excludes the other's commits; two repos' `v1.0.0` count as 2 | An empty `Repos` must return an error; a store that reads everything on it fails the test |
| B-5 | `api` | Hub: the projects route, `project` and `repo` params, `repo_slug` on commits, `notes_public` on anonymous reads, `repo` on `{ref}`, primary-only modal and Flow, operator project route, `openapi.json` | Hub tests per section 6, including a member of workspace A asking for B's project gets 404 | An anonymous read of a private repo's note must be empty; returning it fails the test |
| B-6 | `api`, `orc` | Spec 171 Lane 3: sync and box push per repo through `buildRows`, trailer-free state `skip` with `body`, `WORKSPACE_PROJECT` on `do_workspace_repo_register` | Sync test on a two-repo fixture with tags: versions stay per repo; `.tst.sh` for the action | The action run without `WORKSPACE_PROJECT` must exit non-zero; a row synced around `buildRows` keeps a banned word and fails |
| B-6b | `api` | The hub's own GitHub sync, split from B-6 (c-001 msg 76363745): a per-repo client (App installation or the row's sealed token, Q3), `Commits` since `last_synced_sha` with the top changed folder, `Tags` and `Releases`; the 5-minute loop over `workspace_repos`, the webhook and "Sync now"; every row through `buildRows`; `last_synced_sha`, `last_synced_at`, `sync_status` and `sync_error` written back | Sync test on a two-repo fixture served by a fake GitHub: versions stay per repo; a second sync sends only the new commits | A row synced around `buildRows` keeps a banned word and fails; a sync of a slug registered for another workspace is refused |
| B-7 | `wui` | Drop box, repo pills, URL params, Unreleased card, cloud key, mock; pushed to `review/<slug>` with all 19 locales drafted, **not landed** until B-8 passes | `pnpm run typecheck`, unit tests, `BASE_URL=<bundle> pnpm run test:e2e` at 1440 and 390 px: pick, reload keeps it, Back undoes it, stale param falls back | A cloud key without the project shows the old project's counts after a switch; the e2e must see that fail |
| B-8 | `i18n` | agy language review of B-7's keys as the last step before they ship, per the language rule. Then B-7 lands | `i18n-parity`, `i18n-untranslated` and `i18n-no-raw-text` gates green | A missing key in one locale fails `i18n-parity` |
| B-9 | ops | Register the first real projects through the operator route, then verify live on dev and prd. The first one: workspace `csi-rel`, project `csi-rel`, its primary repo `csitea/csi-rel` (the slug `do_workspace_repo_register` takes); owner HUM-10, csi-rel #spool-hub topic c4e61b2f, msg `06218e90`: "The releases of this workspace should follow the Git commits from the CSI-REL project." | Live read of both reports on one workspace: only its own commits, zero csi-spl rows | The same read from a second workspace on the first one's project answers 404 |

Keys B-7 adds: `reporting.releases.project_label`, `repo_label`, `kpi_unreleased`. `grep -c reporting csi-spl-wui/src/utils/i18n-first-screen.mjs` -> 0, so they should stay out of the first-screen catalogue. That is unmeasured, so B-7 still runs the WUI budget check before it lands.

If agy is still out of quota when B-7 is ready (the brief for this amendment puts its return at about 2026-11-10), B-7 waits on its review branch and does not land.

## 9. The owner's answers

Form `baeb59f7`, complete in msg `24e35756` (HUM-10, 2026-11-07 06:39:23Z): all six A, the recommended answer of v0.1.0. Nothing stays open. "Section 9, Qn" means this list; a bare Q2..Q5 in sections 2, 3 and 5 is spec 171's.

1. **Does your ER message close spec 171's open Q1 (repos per workspace)?** Yes, msg `24e35756`: "A — Yes: several repos per workspace, grouped by project, one primary repo for chat commit links". Spec 171 section 5 records it.
2. **Who registers a project and its repos?** The operator, msg `24e35756`: "A — Only the operator in v1 (you or an agent); a workspace admin form later, since a typed repo name could reach another workspace's private repo". See section 4.5.
3. **Which workspace holds csi-spl?** `t1`, msg `24e35756`: "A — t1 only, and each repo in exactly one workspace". The workspace of the owner's link gets its own projects. See sections 4.3 and 4.4.
4. **May anyone without a login read a private repo's release notes?** No, msg `24e35756`: "A — No: public only for a repo flagged public, as csi-spl is. This narrows your SPL-4530 \"release notes are public\" for private customer repos". See section 6.3.
   **Which members may read them?** Every member of the workspace, msg `cf6a27b3`: "well if the person does have access to the workspace and the the workspace does have access to the repos of this software project , than the members will have access to the repos of this software project". This is the later word: it replaces the note in msg `01bbead4` (06:38:29Z), which spoke of members "having access to that repo". See section 6.4.
5. **Should the drop box have an "All projects" entry?** No, msg `24e35756`: "A — Not in v1: it mixes unrelated versions and deploys". See sections 6.2 and 7.1.
6. **Should v1 show open work?** No, msg `24e35756`: "A — Not yet: v1 shows commits per day, unreleased commits and commits per repo". See section 7.3.

### 9.1 What the answers change in sections 4.5 and 8

No build row changes, and neither does the path in section 4.5; each answer is the recommendation they were drafted on.

- **Answer 2**: section 4.5 and rows B-5, B-6 and B-9 already register through the operator route only.
- **Answer 3**: the seed of section 4.4 and B-1's red control (one repo slug in two workspaces fails) already hold it.
- **Answer 5**: no row builds an "All projects" entry, and B-4's empty `Repos` refusal stands.
- **Answer 6**: B-7's Unreleased card and repo pills are what the answer lists, and no row builds open work.
- **Answer 4 with msg `cf6a27b3`**: no row builds a per-repo list. B-5's `notes_public` row stands, and section 6.4 names what it must read.

<!-- version: 0.2.9 · updated: 2026-11-20 -->
