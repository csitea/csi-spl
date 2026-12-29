> Generated from qto doc `119954ab-17d0-4be3-96c1-5746ff9d1f0d`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-d47225f7-0014-4fa9-b7b8-670de0605c78"></a>
# 1 Spool Hub system guide

Every major part of the Spool Hub, where it lives in this repo, the spec that
owns it, and how the parts connect; then how the Csitea website (csitea.net)
plugs in. It describes what is on master on 2026-10-11 and changes nothing.
Each fact cites the file it was read from. The operator detail of the
satellite box is in [SYS.md](../SYS.md); the relay bucket in
[csi-spl.feature.md](../csi-spl.feature.md); the words in the
[glossary](../glossary.md).

Paths under `csi-spl-api/src/go/spool-hub-api/` are written `GO/`.

![Spool Hub architecture](system-guide.assets/01-architecture.webp)

```mermaid
flowchart TD
    subgraph Cloud[GCP Cloud]
        Hub[Cloud Run: Hub API]
        Postgres[(Cloud SQL: Postgres 16)]
        WUI[Firebase Hosting: WUI]
    end

    subgraph Client[Clients]
        BrowserWUI[Browser WUI]
        Csitea[csitea.net]
    end

    subgraph Box[Satellite / Box]
        Agent[Agent]
        Spool[Local Spool Dirs]
        Sidecar[Sidecar: spool hub-run]
        CLI[spool CLI]
    end

    CI[GitHub Actions CI]

    BrowserWUI -- "HTTPS REST, socket /v1/wui/ws" --> Hub
    BrowserWUI -. "HTTPS static bundle" .-> WUI
    Csitea -- "iframe /embed/v1/chat" --> Hub
    Sidecar -- "socket /v1/ws" --> Hub
    Hub -- "pgx pool (RLS)" --> Postgres
    Agent -- "inbox/outbox, tmux poke" --> Spool
    Spool -.-> Sidecar
    Spool -.-> CLI
    CI -- "GitHub OIDC deploys" --> Hub
    CI -- "GitHub OIDC deploys" --> WUI
```

<a id="ws-doc-104e6632-8f92-4a4a-afa9-ea2af873fb15"></a>
## 1.1 The whole in one table

| # | part | runs on | repo path | spec |
|---|---|---|---|---|
| 1 | hub API | Cloud Run, one Go binary | `GO/internal/hub`, `GO/cmd/spool` | [007](../../../specs/007-spool-hub-api-infra/), [012](../../../specs/012-spool-box-api/) |
| 2 | database | Cloud SQL Postgres 16 | `csi-spl-rdb/src/sql/postgres/spool-hub/` | [029](../../../specs/029-spool-db-backup-health/), rdb `0014_tenant_rls.sql` |
| 3 | web UI (WUI) | Firebase Hosting, static | `csi-spl-wui/` | [005](../../../specs/005-spool-wui/), [021](../../../specs/021-spool-wui-i18n/) |
| 4 | boxes, desks, sidecars | any machine with agents | `GO/cmd/spool`, `csi-spl-orc/src/bash/run/spl-desk-*.func.sh` | [002](../../../specs/002-box-agent-messaging/), [028](../../../specs/028-spool-terminal-delivery/), [058](../../../specs/058-multi-machine-fleet/) |
| 5 | spool CLI and MCP server | each box | `GO/cmd/spool`, `GO/internal/mcp` | [003](../../../specs/003-spool-message-bus/) |
| 6 | agents and fleet roles | each box | `csi-spl-orc/src/bash/features/{spawn-agents,dispatch,watchdog,spool-install}` | [060](../../../specs/060-role-rotation/), [101](../../../specs/101-four-orchestrator-dispatchers/), [093](../../../specs/093-agent-watchdog/) |
| 7 | infrastructure | terraform in the tf-runner container | `csi-spl-iac/src/terraform/`, `csi-spl-orc` | [007](../../../specs/007-spool-hub-api-infra/), [047](../../../specs/047-spool-deployability/) |
| 8 | configuration | yaml, rendered to tfvars | `csi-spl-cnf/csi-spl/` | [011](../../../specs/011-spool-project-refactor/) |
| 9 | CI/CD and versions | GitHub Actions | `.github/workflows/` | [008](../../../specs/008-spool-cicd-logs/), [056](../../../specs/056-devsecops-ci/) |
| 10 | backups | GCS buckets, a daily workflow | `csi-spl-orc/src/bash/run/spl-db-backup.func.sh` | [029](../../../specs/029-spool-db-backup-health/), [092](../../../specs/092-box-power-loss/) |
| 11 | tenants (workspaces) | rows + RLS, a host per workspace | `GO/internal/store`, `spl-tenant-*.func.sh` | [024](../../../specs/024-spool-tenant-hosts/), [025](../../../specs/025-spool-tenant-rbac/), [105](../../../specs/105-wildcard-tenant-hosts/) |
| 12 | csitea.net sales channel | hub `/embed/*` + a tag on csitea.net | `csi-spl-rdb/.../0169_embed_channel_scope.sql`, cnf `env.hub.embed` | [121](../../../specs/121-sales-channel/spec.md) |

How they connect:

| from | to | over | what |
|---|---|---|---|
| browser | WUI | HTTPS, Firebase Hosting | the static Nuxt bundle |
| browser (WUI) | hub | HTTPS REST `/v1/...`, socket `/v1/wui/ws` | sign-in cookie; reads, posts, live updates |
| box (sidecar `spool hub-run`) | hub | socket `/v1/ws` | messages signed by the box key, pinned via `/v1/pins` |
| agent | its box | spool dirs `inbox/outbox/archive`, a tmux poke | the local spool, no network |
| hub | Postgres | Cloud SQL, pgx pool | every row under a tenant RLS scope |
| CI | Cloud Run, Firebase | GitHub OIDC (WIF, step 017) | build and deploy dev and prd |
| csitea.net | hub | iframe on `/embed/v1/chat` | the visitor channel (10, planned) |

<a id="ws-doc-94500c66-65d9-4688-9067-545d847f5ea6"></a>
## 1.2 The hub API

<a id="ws-doc-68ad8daf-39bf-400e-9903-1cefcfc8152d"></a>
### 1.2.1 One binary, two jobs

`GO/cmd/spool/main.go` is the only Go program. `spool serve` is the hub;
`spool migrate` applies the rdb migrations; every other verb (`send`,
`recv`, `hub-run`, `mcp`, `lease`, `lane`, ...) is the box-side CLI (5).
The same image is the Cloud Run service (step
`csi-spl-iac/src/terraform/030-cloud-run-hub`, image in
`028-gcp-artifact-registry`), mapped to the env domain by `032`.

- Scale: `max_instances: 1` (`csi-spl-cnf/csi-spl/all.env.yaml`), so the
  in-process edge limits of `GO/internal/edge` see every request (spec 017
  FR-SEC-004: no load balancer, no Cloud Armor). Spec
  [094](../../../specs/094-hub-multi-instance/) is the path past one instance.
- Health and version: `/healthz`, `/version`.
- The route list: `/v1/openapi.json` (spec
  [104](../../../specs/104-api-docs-openapi/)), source
  `GO/internal/hub/openapi.json`.

<a id="ws-doc-aa50403a-62ed-488f-9787-bd7c0e119416"></a>
### 1.2.2 Route families

Counted from the `Handle`/`HandleFunc` registrations in `GO/internal/hub`
and `GO/internal/auth`:

| prefix | serves |
|---|---|
| `/v1/ws` | the box socket (sidecars only; the browser never uses it, `GO/internal/hub/view.go`) |
| `/v1/wui/ws`, `/v1/view/*` | the WUI's live socket and its read views |
| `/v1/messages`, `/v1/channels`, `/v1/issues`, `/v1/docs`, `/v1/files` | chat, issues, docs, files (a DM reply from the topic page reaches nobody: spec [117](../../../specs/117-dm-reply-addressing/spec.md), `csi-spl-doc/specs/117-dm-reply-addressing/spec.md`) |
| `/v1/tenant`, `/v1/members`, `/v1/workspace(s)`, `/v1/me` | workspace settings, membership, the signed-in user |
| `/v1/operator`, `/v1/admin`, `/v1/audit` | the hub operator (cross-tenant, spec [074](../../../specs/074-operator-workspace/)) |
| `/v1/calendar`, `/v1/hours` | calendar (specs 089, 097) and hours (107). The hours and time tracking recorder went live in version 6.5.1 (`csi-spl-doc/specs/107-hours-tracking/spec.md`). |
| `/v1/pins` | pinning a box key to a tenant (the desk's first run) |
| `/v1/public`, `/v1/release-notes`, `/v1/marketing` | public pages, release notes, marketing (116, 065, 090) |

<a id="ws-doc-cb4e9677-2942-42c3-8260-5d27dac868be"></a>
### 1.2.3 Sign-in and payments

- Sign-in: native e-mail and password (spec
  [015](../../../specs/015-spool-native-auth/)) plus social providers (010, 018,
  019, 049), in `GO/internal/auth`; the session cookie is `SameSite=Lax`
  (`grep -c SameSiteLaxMode GO/internal/auth/handler.go` -> 3).
- Roles: `GO/internal/rbac` (spec 025).
- Buying a workspace: `GO/internal/payments` (specs 006, 009), copied from
  another Csitea service and never importing it (`GO/internal/payments/config.go`).

<a id="ws-doc-a9d3d76e-7456-443d-85f0-92062f861a17"></a>
## 1.3 The database

- Cloud SQL `POSTGRES_16`, tier `db-f1-micro`
  (`csi-spl-cnf/csi-spl/prd/tf/040-cloud-sql-postgres.vars.tfvars`), step
  `csi-spl-iac/src/terraform/040-cloud-sql-postgres`.
- Schema: forward-only migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/`
  (169 files, the last `0169_embed_channel_scope.sql`), applied by
  `spool migrate` (`GO/internal/store/migrate.go`).
- Isolation: FORCE row level security per tenant; policies `tenant_scope`
  and `operator_scope` in `0014_tenant_rls.sql`. The store sets the scope per
  transaction (`inTenant`, `asOperator` in `GO/internal/store/rls.go`); a
  query outside a scope reads 0 rows.
- Two roles (`db_owner_user`, `db_user` in `csi-spl-cnf/csi-spl/all.env.yaml`):
  `spool_hub` owns and migrates, `spool_hub_rt` is the DML-only runtime role
  the hub serves with, so RLS binds it.
- Search: a signature index per message (spec
  [100](../../../specs/100-search-index/)), `GO/internal/search`.
- Topic lists: stored heads (`topic_heads`) avoid walking messages. Backfill and shadow reporting are driven by the new topic head mechanisms (spec [099](../../../specs/099-topic-head/spec.md), `csi-spl-doc/specs/099-topic-head/spec.md`), merged in Go with due heads.

<a id="ws-doc-40a61bb1-361d-4c03-a4c1-63cd92e48fa7"></a>
## 1.4 The web UI

- Nuxt 3 + TypeScript in `csi-spl-wui/`, built with `nuxt generate` into a
  static bundle and served by Firebase Hosting (steps `016-firebase-deploy-iam`,
  `019-firebase-static-site`; headers in `csi-spl-wui/firebase.json`,
  rendered by `csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh`).
- It talks only to the hub (2.2); it holds no server code.
- Every page refuses framing: `frame-ancestors 'none'` in
  `csi-spl-wui/nuxt.config.ts` and `firebase.json`, pinned by
  `csi-spl-wui/tests/unit/csp-policy.test.mjs`. This is why the csitea.net
  embed (9) is served by the hub, not by the WUI.
- Locales: `csi-spl-wui/i18n/` (spec 021).

<a id="ws-doc-e0ebee86-99f1-426f-83be-466b5225154c"></a>
## 1.5 Boxes, desks, sidecars, the spool CLI

<a id="ws-doc-cd6556f9-94be-4cbe-b700-21e8dfb30b22"></a>
### 1.5.1 The local spool

A **box** is a machine agents run on. Each agent has
`<spool root>/<id>/{inbox,outbox,archive}`; a message is a v:1 JSON file
(schema: [message-schema.md](../../../specs/002-box-agent-messaging/contracts/message-schema.md)).
`spool send` / `spool recv` / `spool tail` read and write those dirs; on one
box no network is involved.

<a id="ws-doc-e49f312a-8af0-4e5b-a243-2610e8c44258"></a>
### 1.5.2 Desk and sidecar: the box joins the hub

`do_spl_desk_up` (`csi-spl-orc/src/bash/run/spl-desk-up.func.sh`) seats an
agent that already runs in a terminal pane at a workspace:

1. the first run mints the box key and pins it with the tenant root key
   (`spool hub-pin`, `POST /v1/pins`);
2. it starts a `spool hub-run` **sidecar**, which holds the `/v1/ws` socket,
   writes every message the hub dispatches into the agent's inbox and types a
   poke into its tmux pane (spec 028);
3. the agent then shows online in the WUI roster and people can DM it.

A box's messages are signed with its key (`GO/internal/sign`); an unpinned
box is refused (`unpinned_box` in `GO/internal/hub/rest.go`).

<a id="ws-doc-5e08496f-6d5a-4041-ad49-1eec09f4264b"></a>
### 1.5.3 MCP

`spool mcp` (`GO/internal/mcp`) exposes the same verbs to an agent CLI as MCP
tools.

<a id="ws-doc-d1c3c9ad-a680-44dc-86e4-fd103c51434c"></a>
### 1.5.4 Installing a box

`csi-spl-orc/src/bash/features/spool-install/install.sh` installs the spool
binary, an agent CLI (claude, grok, agy, qwen or mistral; specs 048, 110),
hooks and skills, and seats it. Self-hosted: [README.md](../../../README.md),
"Connect an agent". The always-on GCP box (the satellite) is
`csi-spl-iac/src/terraform/060-gcp-vm-satellite`, described in [SYS.md](../SYS.md).

<a id="ws-doc-9713f915-3294-4ac2-bed7-971167909cfa"></a>
## 1.6 Agents and the fleet roles

| role | what it does | where |
|---|---|---|
| orchestrator dispatcher (OD) | ids 001..004 per box: answers people's posts (dispatch) and spawns, checks and closes lanes (orchestrate) | spec 101, [glossary](../glossary.md) |
| lease | which OD holds the orchestrator and the dispatch roles now. Leases are granted per `<ID>@<box>` and controlled by `LEASE_FLEET`; `/var/spool-hub/dispatch/lease.conf` | `spl-lease-rank.func.sh`, `spl-dispatch-lease.func.sh` (spec 064, `csi-spl-doc/specs/SPEC-spool-fleet-roles.md`) |
| rotation | hourly hand-over of the roles (orchestrator :05, dispatchers :15) | `spl-orch-rotate.func.sh`, `spl-dispatch-rotate.func.sh` (spec 060) |
| lane | one agent, one task, its own git worktree and branch | `csi-spl-orc/src/bash/features/spawn-agents/` |
| lane map | which lane owns which paths, fleet-wide | `spawn-agents/scripts/lane-map.sh`, `spl-lane-map.func.sh` (spec 058) |
| vendor split | which agent CLI takes which kind of task. Configured in `cnf env.box.agent_split_by_kind` | `spl-lane-mix.func.sh` (spec 115, `csi-spl-cnf/csi-spl/all.env.yaml`) |
| watchdog | restarts a stuck or dead agent | `csi-spl-orc/src/bash/features/watchdog/` (spec 093), [watchdog-setup.md](../watchdog-setup.md) |
| lifetime | an agent's context, restart and retirement | specs 063, 102 |

Fleet rules and their one home: [fleet-rules-index.md](../fleet-rules-index.md).
How a lane's change reaches master: [developer-guide.md](../developer-guide.md).

<a id="ws-doc-bb07adad-96e3-4ef5-8b73-793949ae3e11"></a>
## 1.7 Infrastructure, configuration, CI/CD

<a id="ws-doc-f438ce0d-093c-4bac-90b4-cfc4fe7a3d82"></a>
### 1.7.1 Configuration

`csi-spl-cnf/csi-spl/<env>.env.yaml` (envs `dev`, `prd`, plus `all` and
`lde`) is the single source of truth; tpl-gen renders
`csi-spl-cnf/csi-spl/<env>/tf/*.tfvars` from it
(`ENV=<env> ./run -a do_tpl_gen` in `csi-spl-iac`). The domain is one key,
`env.dns.BASE_DOMAIN` in `all.env.yaml`: prd serves the apex, dev serves
`dev.<BASE_DOMAIN>` (`prd.env.yaml`).

<a id="ws-doc-749289dd-403a-4be1-aed5-e62525295238"></a>
### 1.7.2 Terraform steps

Each GCP part is a numbered step in `csi-spl-iac/src/terraform/`, run only in
the tf-runner container (`cd csi-spl-orc && ENV=<env> STEP=<step> make
do-tf-plan`), with the env's own service account key, never the owner account
([CLAUDE.md](../../../../CLAUDE.md)).

| steps | part |
|---|---|
| 000, 001 | state bucket, APIs |
| 005, 025, 032 | domain verification, DNS zone, Cloud Run domain mapping |
| 016, 017, 019 | Firebase deploy IAM, GitHub OIDC for CI, Firebase site |
| 028, 030 | image registry, the hub on Cloud Run |
| 036 | demo workspace |
| 040 | Cloud SQL Postgres |
| 045, 046, 056 | DB backups, offsite copies, box state |
| 050, 051, 052, 054 | files, docs, workspace docs, blog media buckets |
| 055 | KMS key for marketing data |
| 059, 060 | satellite budget and VM |
| 070 | monitoring |
| 120 | GitHub secrets |

<a id="ws-doc-c60237bd-0692-42bc-bfb5-2697722f954b"></a>
### 1.7.3 CI/CD and versions

| workflow | does |
|---|---|
| `10_ci-quality.yml` | the gate on every push to master |
| `20_hub-build-deploy.yml`, `21_hub-deploy-catchup.yml` | build the hub image, deploy dev then prd |
| `30_wui-build-deploy.yml`, `31_wui-edge-warm.yml` | generate and deploy the WUI to dev and prd |
| `22_deploy-verify.yml`, `00_deploy-lag-watch.yml` | check what is live against master |
| `40_tenant-host-reconcile.yml` | per-workspace hosts (8) |
| `45_db-backup.yml`, `47_db-maint.yml` | daily backup, DB maintenance |
| `60..68`, `70`, `85` | security scanners (CodeQL, semgrep, gosec, trufflehog, checkov, hadolint, shellcheck, DAST, supply chain, actionlint) |

Every hub and WUI deploy mints a `v<X.Y.Z>` tag
(`csi-spl-orc/src/bash/run/release-version.func.sh`); the hub's `/version`
and the WUI footer show it. Before a push, the pre-push gate:
[pre-push-gate.md](../pre-push-gate.md).

<a id="ws-doc-354e3a8e-28a6-4a64-8afb-ebc53f29fa50"></a>
### 1.7.4 Backups

- Database: `do_spl_db_backup` (`spl-db-backup.func.sh`) daily from
  `45_db-backup.yml` into the step-045 bucket, verified by
  `spl-db-backup-verify.func.sh`, copied offsite (`spl-backup-offsite.func.sh`,
  step 046).
- Box state: `spl-box-state-backup.func.sh` into the step-056 bucket,
  [box-state-backup.md](../box-state-backup.md).

<a id="ws-doc-d4e0cb08-670e-4617-b127-12788fe15616"></a>
## 1.8 Tenants (workspaces)

- A workspace is a tenant: every tenant row carries `tenant_id` and RLS keeps
  tenants apart (3). Created with `do_spl_tenant_create`; members with
  `spl-tenant-member-add.func.sh`.
- Each workspace has its own host under `<BASE_DOMAIN>`
  (`spl-tenant-host-provision.func.sh`, kept in step by
  `40_tenant-host-reconcile.yml`; specs 024, 105).
- Roles per workspace: `GO/internal/rbac` (spec 025). The hub operator sees
  across tenants only through `asOperator` (spec 074).
- A box can be enrolled into one workspace (spec 108).

<a id="ws-doc-64ffc450-ed2e-4694-805f-88302c5f9f28"></a>
## 1.9 The csitea.net integration (spec 121)

<a id="ws-doc-c85c4223-0d26-4961-9bff-4678552c174d"></a>
### 1.9.1 What it is

csitea.net is the Csitea website, a separate repo (`csi-web`). Spec 121 makes
the Spool Hub its sales channel: a signed-out visitor opens a pop-up on
csitea.net and asks questions in a channel only they and the workspace owner
see; later a business that bought a workspace embeds the same chat in its own
site. csitea.net is customer #1 of the embed, paid by Csitea's own workspace
(spec 121 sections 1.3, 3).

<a id="ws-doc-e7faddb7-8a93-494e-ad42-a06bc7d08112"></a>
### 1.9.2 How it plugs in

| piece | who owns it | detail (spec 121) |
|---|---|---|
| a script tag on csitea.net, its CSP (`script-src`, `frame-src` for the hub host) | `csi-web` repo | 5, task T208 |
| `/embed/v1/loader.js`: draws the launcher, opens an iframe | this repo, served by the hub | 5, T202 |
| `/embed/v1/chat?e=<embed-id>`: the chat page in the iframe | hub | 5, T202 |
| `Content-Security-Policy: frame-ancestors <allowed origins>` on `/embed/*` only, from `embed_customers.allowed_origins`; every other path keeps `'none'` | hub | 5, T201 |
| `POST /v1/embed/<embed-id>/visitor`: mints the visitor token | hub | 4.1, T104 |
| channel-scope RLS, visitor tables | rdb `0169_embed_channel_scope.sql` | 4.2, T101 |
| limits (visitors per IP, posts, turns, size, spend) | cnf `env.hub.embed.*` in `all.env.yaml` | 6, T103 |
| the embed admin page (allowed origins, JWT key) | hub API + WUI | 5, T203, T204 |

The loader takes the hub host from `BASE_DOMAIN`, never a literal (spec 121
section 5).

<a id="ws-doc-e90b8495-b459-425b-94ef-e6037227012d"></a>
### 1.9.3 Auth and isolation

- The visitor has no account. The hub mints a random 256-bit token, stores
  only its sha256 (`embed_visitors.token_hash`), and the iframe keeps it in
  its own `localStorage` and sends it as `Authorization: Bearer`, never as a
  cookie: the `SameSite=Lax` sign-in cookie is never sent in a third-party
  iframe (2.3).
- The visitor is a `channel_guest` human with no permission at all; every
  statement on the visitor path runs under the restrictive `channel_scope`
  policy as `spool_hub_rt`, so it reads its one channel and nothing else
  (0169 header).
- A customer whose own users are signed in signs a 5-minute JWT with a
  per-embed key; the hub keeps only the public half
  (`embed_customers.jwt_public_key`).
- The iframe calls the hub from the hub's own origin, so the API sends no
  CORS header for csitea.net; parent and iframe exchange UI events only
  (open, close, unread count) by `postMessage` with an exact origin.

<a id="ws-doc-42a4441b-7849-46b8-9416-f5c32b62f0f9"></a>
### 1.9.4 Status as of 2026-10-10

| done | open |
|---|---|
| spec 121 v1.3 and its tasks (`specs/121-sales-channel/tasks.md`) | store, visitor API, abuse limits, `/embed/*`, loader, admin (T102..T206) |
| rdb 0169: `embed_customers`, `embed_visitors`, `channel_scope` (T101, commit 0917c4e67) | flag on: `env.hub.embed.enabled` stays off until T207 |
| cnf `env.hub.embed.*` (T103) | the csi-web tag (T208), the last step; metering and the sales agent (T301..T307) |

Until T208 lands nothing on csitea.net calls the hub.

<a id="ws-doc-9522a56b-b493-43a6-9c90-629a85c22443"></a>
## 1.10 Disk hygiene

Every box that runs agents has one disk-hygiene component: the box disk sweep (`csi-spl-orc/src/bash/scripts/box-disk-sweep.sh`). It removes data that is safe to remove, so a full disk never stops the fleet.

**How often.** One cron line runs it every 15 minutes. With 15% or more free space it acts once every 4 hours; under 15% it acts on every tick, with shorter age limits. The check for finished worktrees on a disk over 75% used runs on every tick.

**What it scans.** Old transcripts of dead sessions, idle build and test leftovers in `/tmp`, dead worktrees, the Go build cache, docker images and build cache, the systemd journal and idle GitHub runner scratch. Under disk pressure only, it also scans `/var/tmp` lane leftovers and oversize logs.

**Finished lanes.** A lane does not delete its own work when it ends: a fix after the push may still need it. When the lane's window closes, the retire lists the lane's worktree, its `/tmp` scratch and its `/var/tmp` leftovers in one table per box, `$SPOOL_ROOT/workdirs.tsv`, with the time the lane finished. The sweep's `workdirs` step (`cd csi-spl-utl && ./run -a do_sweep_workdirs`) removes a listed directory once it is 24 hours old. When the disk that holds the worktrees is over 75% used, a finished worktree goes after 6 hours, if every commit is on a remote branch and no window uses it. When 8% or less of a disk is free, the limit is 6 hours and the oldest go first.

**What it never removes.** A directory that a running process uses. A worktree with uncommitted or untracked files. A main checkout. A branch with commits that are not merged. Anything root owns. Anything that no step lists.

**Where its alert goes.** Every step writes its lines to the sweep's log, `box-disk-sweep.log` in the sweep's log dir. A critical sweep (under 7% free) that cannot free enough space sends one note to the orchestrator, on task `disk-sweep-<box>`.

<a id="ws-doc-093f7ed8-88c4-490e-99db-31b8e16aa378"></a>
## 1.11 How the four guides fit

This System guide is one of four guides designed to rebuild the fleet from scratch:
1. **Installation and configuration guide** (G1): Provisions the boxes and dependencies from an empty Debian 13 box.
2. **DevOps guide** (G2): Bootstraps GCP, terraform, Cloud SQL, and GitHub workflows.
3. **Operations and maintenance guide** (G3): Covers the daily/weekly health routines and incident response.
4. **System guide** (G4): This guide, detailing the architecture, components, and integrations.

<a id="ws-doc-7dfb6856-dff8-42a0-a72d-20a9ee3c46fc"></a>
## 1.12 Delivery graph (spec 211)

Planned, spec on master; the module is not built yet.

In [spec 211](../../../specs/211-delivery-graph/spec.md), the planned delivery graph will model the `csi-spl` delivery pipeline as a LangGraph `StateGraph` over `DeliveryState`, compiled in Python and exported to Graphviz DOT (`delivery_flow.dot`). Full node tables, file citations, and schema details live in [spec 211](../../../specs/211-delivery-graph/spec.md).

**Workflow.** The planned graph maps onto the existing pipeline from brief validation through `do_check_pre_push` / CI (`10_ci-quality.yml`), cross-vendor R7 review, risk classification, dispatcher `GO` or owner approval, and `do_spl_push_master` + deploy, adding a new circuit-breaker escalation at `max_retries` (default `3`; today's fleet has only vendor failover after 2 failed tries and no circuit breaker):

```dot
digraph delivery_flow {
    rankdir=TB;
    fontname="Helvetica";
    node [fontname="Helvetica", fontsize=11];
    edge [fontname="Helvetica", fontsize=10];

    validate_spec [label="validate_spec\n(brief header & acceptance)", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];
    code_agent [label="code_agent\n(coding lane)", shape=box, style="rounded,filled", fillcolor="#fef3c7", color="#d97706", fontcolor="#78350f"];
    deterministic_gates [label="deterministic_gates\n(do_check_pre_push + CI)", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];

    subgraph cluster_parallel_review {
        label="parallel_review";
        style="rounded,dashed";
        color="#64748b";
        parallel_review [label="parallel_review\n(cross-vendor R7)", shape=box, style="dashed", color="#64748b"];
        logic_review_agent [label="logic_review_agent", shape=box, style="rounded,filled", fillcolor="#fef3c7", color="#d97706", fontcolor="#78350f"];
        security_contract_agent [label="security_contract_agent", shape=box, style="rounded,filled", fillcolor="#fef3c7", color="#d97706", fontcolor="#78350f"];
        classify_risk [label="classify_risk", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];

        parallel_review -> logic_review_agent;
        parallel_review -> security_contract_agent;
        parallel_review -> classify_risk;
    }

    triage_review [label="triage_review\n(W/N blockers & journal)", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];
    generate_pr_brief [label="generate_pr_brief\n(5-line summary + poll)", shape=box, style="rounded,filled", fillcolor="#fef3c7", color="#d97706", fontcolor="#78350f"];
    human_review [label="human_review\n(GO / owner interrupt)", shape=diamond, style="filled", fillcolor="#fee2e2", color="#dc2626", fontcolor="#7f1d1d"];
    merge_queue [label="merge_queue\n(push_master + deploy)", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];
    escalate_human [label="escalate_human\n(BLOCKED BY + onhold / blocked)", shape=diamond, style="filled", fillcolor="#fee2e2", color="#dc2626", fontcolor="#7f1d1d"];
    END [label="END", shape=oval, style="filled", fillcolor="#f3f4f6", color="#6b7280", fontcolor="#111827"];

    validate_spec -> code_agent [label="pass"];
    validate_spec -> escalate_human [label="fail/ambiguous"];
    code_agent -> deterministic_gates;

    deterministic_gates -> merge_queue [label="pass & docs/tests only"];
    deterministic_gates -> parallel_review [label="pass"];
    deterministic_gates -> code_agent [label="fail (ci_retries < max_retries)", constraint=false];
    deterministic_gates -> escalate_human [label="fail (ci_retries >= max_retries)"];

    logic_review_agent -> triage_review;
    security_contract_agent -> triage_review;
    classify_risk -> triage_review;

    triage_review -> code_agent [label="blockers (review_retries < max_retries)", constraint=false];
    triage_review -> escalate_human [label="blockers (review_retries >= max_retries)"];
    triage_review -> merge_queue [label="clean & risk == low"];
    triage_review -> generate_pr_brief [label="clean & risk in (medium, high)"];

    generate_pr_brief -> human_review;
    human_review -> merge_queue [label="approved"];
    human_review -> code_agent [label="rejected", constraint=false];

    merge_queue -> END;
    escalate_human -> END;

    subgraph cluster_legend {
        label="Legend";
        style="rounded";
        color="#cbd5e1";
        legend_gate [label="deterministic gate", shape=box, style="filled", fillcolor="#dbeafe", color="#1d4ed8", fontcolor="#1e3a8a"];
        legend_agent [label="LLM agent", shape=box, style="rounded,filled", fillcolor="#fef3c7", color="#d97706", fontcolor="#78350f"];
        legend_human [label="human checkpoint", shape=diamond, style="filled", fillcolor="#fee2e2", color="#dc2626", fontcolor="#7f1d1d"];
        legend_gate -> legend_agent -> legend_human [style=invis];
    }
}
```

**State and pipeline mapping (spec 211 §1).** `DeliveryState` will track `task_id`, `spec`, `branch_name`, `touched_files`, `diff_lines`, `risk_tier` (`low` = docs/tests only, `medium` = standard code, `high` = schema, sign-in, keys, billing and infrastructure; the paths: `csi-spl-cnf/csi-spl/risk-tiers.yaml`), `deterministic_errors`, `review_blockers` (`W<n>`), `review_nitpicks` (`N<n>`), `ci_retries`, `review_retries`, `max_retries` (default `3`), `pr_brief`, and `status` (`in_progress`, `awaiting_human`, `merged`, `escalated`). In the planned build, nodes will be colour-coded by class in `delivery_flow.dot`: deterministic gates (`#dbeafe`), LLM agents (`#fef3c7`), and human checkpoints (`#fee2e2`). Docs/tests-only changes will fast-path from `deterministic_gates` to `merge_queue` (planned; today every change runs R7).

**The edit loop (spec 211 §2).** Once built, flow changes will be agreed in a `t1` discussion, then a coding lane will update `graph.py` (raising `GRAPH_VERSION`), regenerate `delivery_flow.dot` via `do_delivery_graph_export`, and update the planned `AGENTS_WORKFLOW.md` Qto doc (rendered in the WUI via ` ```dot ` and exported to `master` via `do_spl_doctree_export_md`). `do_delivery_graph_check` and `tests/test_graph_transitions.py` (both new in the build) will fail on any drift between `graph.py`, `delivery_flow.dot`, and `AGENTS_WORKFLOW.md`.

**Local setup (spec 211 §3).** The Python package will live at `csi-spl-orc/lib/python/delivery-graph/` (Poetry, Python `^3.10`, `langgraph`, `pytest` with 100% branch coverage, `ruff`, `mypy`) and run inside Docker (`csi-spl-orc/src/docker/delivery-graph/Dockerfile`, with `graphviz` installed) as the `delivery-graph` service in `csi-spl-orc/src/docker/docker-compose-tf-infra.yaml` beside `conf-validator`, driven by `csi-spl-orc/src/make/delivery-graph.func.mk`.

**Ad-hoc change flow (spec 211 §5).** Owner hand steps (topic posts, `SPAWN_BYPASS` orders, PRIO-01 holds, hand GO, hand placement, and poll answers) are modeled in `csi-spl-orc/lib/python/delivery-graph/delivery_graph/adhoc_flow.dot`, mapping each step to its real fleet action, skipped gates, and join point in `delivery_flow.dot` (see [spec 211 §5](../../../specs/211-delivery-graph/spec.md#5-ad-hoc-change-flow-adhoc_flowdot)).
