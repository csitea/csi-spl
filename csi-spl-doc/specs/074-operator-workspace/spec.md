# 074: the operator workspace (one place to manage every workspace on a cloud instance)

**Feature ID**: `074-operator-workspace` · **Milestone**: M3 · **Status**: In Progress
**Created**: 2026-10-04 · **Lane**: a-209 · **Topic**: aa35699c-94ef-44b7-8f28-a51f53664d91
**Authority**: this file for the behaviour and its rules; `tasks.md` for what is built, with the sha and the check for each item. Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing (`../README.md` §2.4).

Builds on, and does not repeat:
[006 workspace rental](../006-spool-hub-rental/spec.md) (workspace lifecycle and billing),
[025 workspace RBAC](../025-spool-tenant-rbac/spec.md) (roles, permissions, and gates),
[026 workspace from identity](../026-spool-tenant-from-identity/spec.md) (single API host, identity resolution),
[044 open source](../044-spool-open-source/spec.md) (self-hosted and export rules),
[046 workspace settings](../046-spool-tenant-settings/spec.md) (workspace-internal settings),
[054 admin act-as](../054-spool-admin-view-as/spec.md) (temporary technical clone),
[072 rapid deployability](../072-rapid-deployability/spec.md) (one-command setup, dev usability),
[073 agent join tokens](../073-agent-join-tokens/spec.md) (seat a box without root key),
and `../../doc/md/SPEC-spool-identity-routing.md` (identity and routing).

`<BASE_DOMAIN>`, `<fqdn>`, `<workspace_id>`, `<operator_workspace>`, and `<human_id>` are placeholders. No estate value appears as a value to copy.
Per the owner's wording rule, this specification uses the term **workspace** throughout the narrative, requirements, user stories, and acceptance scenarios; the term **tenant** appears strictly when citing existing code identifiers, database columns, shell functions, or API headers.

---

## 1. Why and The Owner's Ask

Today, workspaces are created and governed through low-level operational scripts (`do_spl_tenant_*`), direct database insertions via the spool CLI (`spool hub-tenant`, `spool hub-tenant-billing`), or raw database migrations. Each workspace operates in an isolated silo with no administrative console to govern the multi-workspace cloud instance as a unified whole. Furthermore, provisioning individual DNS subdomains (`<workspace>.<BASE_DOMAIN>`) introduces substantial latency (~30 minutes for TLS certificate provisioning) and operational fragility.

The owner established the architectural requirements in prd workspace `t1`, topic `aa35699c-94ef-44b7-8f28-a51f53664d91`, verbatim, in chronological order:

1. Owner HUM-10, msg `15ba3d07-3624-4591-9ddc-158a32a6447b`:
   > "we need to make the spool-hub tenant a bit special , so thhat it will be the only place to magage the other spool-hub tenants on a cloud instance ( aka one DNS entry point )"

2. Owner HUM-10, msg `9e90b5d6-8bfb-4e0c-ab9a-7e55b53e2f6f`:
   > "and it will be the only tenant to provid the ui for that as well"

3. Owner HUM-10, msg `94071e2e-10a8-45e5-817d-fd51d8592424`:
   > "and only the admin of the spool-hub could perform any spool-hub instance specific changes , like add or remove tenants - he has to be admin , not biz owner"

4. Owner HUM-10, msg `880e9e40-6050-4887-ac96-44bc11311337`:
   > "first we need to create / update the api for the CRUD of tenants , than add the shell actions to e possible to create it via the CLI and than at the end create the UI for it with all ofthe possible actions to perform in order for a tenant to become useful"

5. Owner HUM-10, msg `e76a7b38`:
   > "go do it"

### Core Principles
1. **One Designated Operator Workspace per Cloud Instance**: One workspace on the instance is configured as the operator workspace (the instance management hub). It serves as the single administrative pane of glass.
2. **Single DNS Entry Point**: The entire cloud instance is accessed via one DNS entry point (the apex domain `<BASE_DOMAIN>` on production, `dev.<BASE_DOMAIN>` on development). Workspaces are distinguished by URL path prefixes (e.g. `/w/<workspace_id>/`) or session context, retiring legacy per-workspace vanity DNS routing.
3. **Exclusive Management Interface**: The UI to list, create, suspend, rename, configure billing, and inspect member/agent counts across workspaces exists **only** within the operator workspace. No regular workspace exposes this UI.
4. **Strict Administrative Gate (`admin`, not `biz_owner`)**: Only a member holding the `admin` role in the operator workspace may execute instance-level actions. A business owner (`biz_owner`) of the operator workspace is explicitly refused permission for instance mutations. A workspace administrator of workspace A has zero access to workspace B.
5. **Universal Model for Self-Hosted and Cloud Deployments**: On a self-hosted or open-source instance (spec 044, 072), the first workspace provisioned during bootstrap automatically becomes the operator workspace, empowering the self-hoster without requiring cloud infrastructure tools.
6. **Ordered Three-Phase Implementation**:
   - Phase 1: Hub API for full workspace CRUD (operator-admin only, built in parallel by lane c-210).
   - Phase 2: Shell actions (`./run -a do_spl_tenant_*`) and CLI verbs (`spool hub-tenant-*`) re-routed over that API.
   - Phase 3: The operator workspace UI incorporating every action needed to make a newly provisioned workspace immediately useful.

---

## 2. Today, Measured (Baseline Architecture)

Every claim below is verified against master (tree `origin/master` @ `803aff49a`):

| Concern | Current Implementation | Source Citation |
|---|---|---|
| **Workspace Creation Verb** | `do_spl_tenant_create` in `csi-spl-orc`: requires `TENANT_ID`, generates Ed25519 root keypair, inserts into DB via `spool hub-tenant`, pins `box-wui` (SPL-1290), provisions host via terraform/Cloud Run mapping (SPL-959). Default `DRY_RUN=1`. | `csi-spl-orc/src/bash/run/spl-tenant-create.func.sh:41-60` |
| **Workspace Display Name Verb** | `do_spl_tenant_display_name`: updates `tenants.display_name` directly in Postgres via Cloud SQL proxy. | `csi-spl-orc/src/bash/run/spl-tenant-display-name.func.sh:22-38` |
| **Workspace Role Mutation Verb** | `do_spl_tenant_member_role`: updates `tenant_memberships.role` via direct `psql` update. | `csi-spl-orc/src/bash/run/spl-tenant-member-role.func.sh:17-35` |
| **Workspace Member Add Verb** | `do_spl_tenant_member_add`: provisions human and membership directly via `psql`. | `csi-spl-orc/src/bash/run/spl-tenant-member-add.func.sh:35-80` |
| **Workspace Responders Verb** | `do_spl_tenant_responders`: updates fallback responder agent IDs in `tenants.fallback_responders`. | `csi-spl-orc/src/bash/run/spl-tenant-responders.func.sh:18-35` |
| **Workspace Sort Order Verb** | `do_spl_tenant_sort_order`: updates `tenants.sort_order`. | `csi-spl-orc/src/bash/run/spl-tenant-sort-order.func.sh:17-30` |
| **Workspace Host Provisioning Verb** | `do_spl_tenant_host_provision`: manages Cloud Run domain mapping, Firebase hosting domain, and Gandi LiveDNS/GCP Cloud DNS. | `csi-spl-orc/src/bash/run/spl-tenant-host-provision.func.sh:28-65` |
| **Workspace Host Deprovisioning Verb** | `do_spl_tenant_host_deprovision`: tears down domain mapping and DNS records. | `csi-spl-orc/src/bash/run/spl-tenant-host-deprovision.func.sh:24-50` |
| **Workspace Host Reconcile Verb** | `do_spl_tenant_host_reconcile`: reconciles mapped workspace hosts against cnf. | `csi-spl-orc/src/bash/run/spl-tenant-host-reconcile.func.sh:20-55` |
| **Workspace Test Purge Verb** | `do_spl_tenant_test_purge`: cleans up test workspace data in Postgres. | `csi-spl-orc/src/bash/run/spl-tenant-test-purge.func.sh:15-40` |
| **CLI Workspace Bootstrap** | `spool hub-tenant --tenant <id> --root-pubkey <b64> [--billing-status <status>]`: directly inserts into `tenants` table via `$SPOOL_HUB_DB_DSN`. | `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go:516-544`, `cmd/spool/main.go:46, 137, 175` |
| **CLI Workspace Billing** | `spool hub-tenant-billing --tenant <id> --event paid\|unpaid\|failed\|refund\|cancel`: applies billing event via `$SPOOL_HUB_DB_DSN`. | `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go:550-571`, `cmd/spool/main.go:47, 138, 177` |
| **Intra-Workspace Settings (046)** | `GET/PATCH /v1/tenant/settings`: guarded by permission `tenant.settings` (biz_owner, admin). Edits only the caller's active workspace. No route lists or edits other workspaces. | `csi-spl-doc/specs/046-spool-tenant-settings/spec.md:47-68`, `csi-spl-wui/src/pages/tenant-settings.vue` |
| **Intra-Workspace Act-As (054)** | Admin clones a user via a temporary technical human `HUM-*` (`humans.technical = true`) within the *same* workspace. Strict boundary: cannot clone cross-workspace. | `csi-spl-doc/specs/054-spool-admin-view-as/spec.md:20-29, 54-74, 93` |
| **Intra-Workspace Agent Join (073)** | Short-lived single-use join token (`spj1.<tenant>.<secret>`) seats a box within that *single* workspace. Guarded by `keys.manage`. | `csi-spl-doc/specs/073-agent-join-tokens/spec.md:21-27, 77-95, 120-127` |
| **Apex Host Serving Default Workspace** | Production apex `<BASE_DOMAIN>` serves default workspace `t1` via `wui_default_tenant: "t1"`. Legacy vanity subdomains (`<tenant>.<BASE_DOMAIN>`) route via `wui_tenant_hosts: true`. | `csi-spl-cnf/csi-spl/prd.env.yaml:67-73`, `csi-spl-doc/specs/README.md:240-260`, `csi-spl-wui/src/plugins/tenant-host.client.ts:1-5` |
| **Single API Host (026)** | Hub API consolidated under `api.<BASE_DOMAIN>`. Workspace resolution operates via `X-Spool-Tenant` header, session cookie `t`, or pinned box public key. Per-tenant API DNS retired. | `csi-spl-doc/specs/026-spool-tenant-from-identity/spec.md:11-26, 173-176`, `csi-spl-doc/specs/README.md:351` |
| **Database RLS Scoping** | Postgres RLS enforces workspace isolation: `inTenant(workspace, fn)` sets transaction-local `app.tenant_id`. Every tenant table enforces RLS. Cross-workspace operations require `asOperator()`. | `csi-spl-api/src/go/spool-hub-api/internal/store/rls.go:17-20, 37-47, 159-166` |
| **`asOperator` Callers Whitelist** | Static test asserts all callers of `asOperator` are whitelisted (retention sweeper, checkout, migrations, session memberships). No general cross-workspace management route exists today. | `csi-spl-api/src/go/spool-hub-api/internal/store/operator_scope_test.go:19-35, 45-60` |
| **RBAC Roles & Permissions** | `biz_owner` holds every permission including `billing.manage`, `tenant.settings`, `members.invite`. `admin` holds `tenant.settings`, `members.invite`, `keys.manage`, but *not* `billing.manage`. | `csi-spl-api/src/go/spool-hub-api/internal/rbac/rbac.go:39-47, 84-95` |

---

## 3. The Design

```
+----------------------------------------------------------------------------------------------------+
|                                    CLOUD INSTANCE (ONE DNS ENTRY POINT)                            |
|                                    https://<BASE_DOMAIN>/                                          |
+----------------------------------------------------------------------------------------------------+
                                                  │
                                                  │
                       ┌──────────────────────────┴──────────────────────────┐
                       ▼                                                     ▼
    ┌──────────────────────────────────────┐              ┌──────────────────────────────────────┐
    │     DESIGNATED OPERATOR WORKSPACE    │              │          REGULAR WORKSPACES          │
    │     e.g. /w/operator/ (or /w/t1/)    │              │    /w/engineering/, /w/marketing/    │
    │  (cnf: instance.operator_workspace)  │              │                                      │
    ├──────────────────────────────────────┤              ├──────────────────────────────────────┤
    │ Role: admin                          │              │ Role: admin / biz_owner / member     │
    │  ├─ Instance Workspaces Console (UI) │              │  ├─ Intra-Workspace Settings (046)   │
    │  ├─ List / Search all workspaces     │              │  ├─ Local Members / Roles (CRUD)     │
    │  ├─ "Make Useful" Creation Wizard    │              │  ├─ Local Seated Agents (073)        │
    │  ├─ Suspend / Reactivate / Archive   │              │  ├─ Local Channels & Topics          │
    │  ├─ Update display name & settings   │              │  │                                   │
    │  ├─ Set billing / plan tier          │              │  │  [NO Instance Workspaces UI]      │
    │  └─ Inspect members / agent counts   │              │  │  [NO Cross-Workspace Controls]    │
    │                                      │              │  │  [Attempt to access operator      │
    │ Role: biz_owner                      │              │  │   routes returns 403 Forbidden]   │
    │  └─ [REFUSED instance mutations]     │              │  │                                   │
    └──────────────────────────────────────┘              └──────────────────────────────────────┘
                       │                                                     │
                       ▼                                                     ▼
        /v1/operator/workspaces (API)                             /v1/tenant/settings (API)
            asOperator() store scope                                inTenant() store scope
                       │                                                     │
                       └──────────────────────────┬──────────────────────────┘
                                                  ▼
                                      PostgreSQL + Row-Level Security
                                (operator_audit table, rdb 0115)
```

### 3.1 Designated Operator Workspace (Database Authority)
- **Database Authority (`tenants.is_operator`)**: The designated operator workspace is declared directly in the database via column `tenants.is_operator boolean NOT NULL DEFAULT false`, enforced by a partial unique index `CREATE UNIQUE INDEX tenants_operator_unique ON tenants (is_operator) WHERE is_operator = true;` (per owner Decision 1, HUM-10 msg `5d2e5ab5`).
- **Reversal of v8.5.6 Configuration Lookup**: In v8.5.6 (Phase 1, c-210), the operator workspace was resolved from environment `SPOOL_HUB_OPERATOR_TENANT` (fallback `SPOOL_HUB_WUI_APEX_TENANT`). The owner decided that the database is the sole authority (`tenants.is_operator`). Migration `0116_operator_workspace_flag.sql` adds the column and sets `is_operator = true` for the apex workspace (e.g. `t1`); the hub replaces environment variable lookup with a cached database lookup `store.OperatorTenant(ctx)`. `SPOOL_HUB_OPERATOR_TENANT` is retained strictly as a fallback bootstrap default when no row has `is_operator = true`.
- **No Hardcoded Slug**: The codebase contains no literal workspace identifier (such as `t1` or `operator`) hardcoded as an authority. In existing estates, migration 0116 flags the existing root workspace (e.g. `t1`); in fresh or self-hosted deployments, it defaults to the first created workspace.
- **Dual Functionality**: The operator workspace is a standard, fully functioning workspace (carrying channels, members, topics, notes, agents, and local settings), but additionally serves as the administrative cockpit for the entire cloud instance.

### 3.2 Single DNS Entry Point and Unified Routing
- **Consolidated Entry Point**: The entire cloud instance is reached via **one DNS entry point**:
  - Production: `https://<BASE_DOMAIN>/`
  - Development: `https://dev.<BASE_DOMAIN>/`
  - Local / Self-Hosted: `http://localhost:8080/` or `https://<self-hosted-domain>/`
- **Unified Navigation**: Workspaces are addressed via URL path prefixes:
  - Format: `https://<BASE_DOMAIN>/w/<workspace_id>/[channel|settings|...]`
  - Deep-link compatibility: Legacy routes (e.g. `/lobby?tenant=<id>`) seamlessly normalize to the `/w/<workspace_id>/` path structure.
  - Active workspace context: The active workspace is pinned in the browser session and transmitted via the `X-Spool-Tenant` header and the authenticated session token (spec 026).
- **Retirement of Per-Workspace DNS Routing**:
  - Legacy vanity routing (`https://<workspace>.<BASE_DOMAIN>`) is formally phased out.
  - Existing vanity domains issue an HTTP 301 Permanent Redirect to `https://<BASE_DOMAIN>/w/<workspace>/`.
  - Deprecates terraform step `032-gcp-cloud-run-domain-mapping` for individual workspaces, eliminates workflow 40 (`tenant-host-reconcile`), and terminates the 30-minute TLS certificate provisioning wait time (addressing spec 047 B5 and spec 072 research 08).
  - Workspace creation becomes instantaneous (sub-second database commit).

### 3.3 The Operator Management Interface (WUI)
The operator management interface lives exclusively in the operator workspace:
- **Visibility Condition**: In `csi-spl-wui`, the "Instance Workspaces" navigation tab and route (`/operator/workspaces`) appear **if and only if**:
  1. The current active workspace has `is_operator = true` (exposed in workspace config / settings / session from `tenants.is_operator`), **and**
  2. The authenticated user holds the `admin` role in that workspace.
- **Strict Isolation**: When navigating any regular workspace, or when viewing the operator workspace as a non-admin (e.g. `biz_owner`, `developer`, `member`), the navigation item is entirely omitted from DOM and router definitions. Direct navigation to `/operator/workspaces` redirects to `/lobby` with an access alert.

### 3.4 The "Making a New Workspace Useful" Checklist (Owner msg `880e9e40`)
When an operator creates a new workspace, creating the database row alone leaves it empty and inert. Per the owner's explicit mandate, the operator API, CLI, and UI must provide every action required for the workspace to become immediately operational:

1. **Core Workspace Creation**:
   - Slug validation (`^[a-z0-9][a-z0-9-]{0,31}$`, no reserved words `dev`, `prd`, `api`, `www`, `operator`).
   - Root Ed25519 keypair generation; public key stored in DB.
   - Immediate pinning of `box-wui` (signed with the root key while in memory, resolving SPL-1290) so browser posts are verified.
2. **Initial Administrator / Member Onboarding**:
   - Prompt for the initial workspace administrator's email and role (`first_admin_email`, `first_admin_role`, default `admin`).
   - Option A: Mint an email invitation with an immediate join link.
   - Option B: Create the account directly with a one-time temporary password (046 `POST /v1/members`), allowing immediate sign-in.
3. **Workspace Configuration & Metadata**:
   - Set the workspace display name (e.g. "Acme Engineering").
   - Set default preferred locale (`default_locale`, e.g. `en`, `sv`, `nl`, `de`).
   - Configure the workspace issue key prefix (e.g. `ENG-`, `OPS-`).
   - Configure default locale (`default_locale`, e.g. `en`, `sv`, `nl`, `de`) and topic archive policies (`topic_archive_policy`). Fallback responders remain managed at the workspace settings level (spec 046 `PATCH /v1/tenant/settings` or CLI verb `do_spl_tenant_responders`), not via the operator workspace PATCH route.
4. **Default Communication Channels**:
   - Automatically seed default public channels (`#general`, `#lobby`, `#announcements`) so members have an immediate home upon landing.
5. **Seating Agent Boxes**:
   - Provide an immediate action to mint an initial agent join token (`spj1.<tenant>.<secret>`, spec 073) so developers can attach CLI or worker agents to the new workspace in seconds without touching the root private key.
6. **Billing & Plan Assignment**:
   - Assign initial billing status (`billing_status`, default `manual`, or `active`, `grace`, `unpaid`, `internal`). Workspace suspension is an orthogonal lifecycle state controlled via `suspended: true|false` setting `tenants.suspended_at`, not a billing status.
   - Allocate seat and monthly message quotas per instance policies.
7. **Lifecycle Controls**:
   - Suspend / reactivate toggle: instantly cut off access (`403 workspace_suspended`) while preserving data. Queued agent messages remain intact in PostgreSQL queues until regular message retention expires (per owner Decision 5, HUM-10 msg `5d2e5ab5`). If reactivated before expiry, delivery resumes immediately.
   - Soft delete: mark workspace archived (`tenants.archived_at = now()`) and suspended (`tenants.suspended_at = now()`) via `DELETE /v1/operator/workspaces/{id}`.
   - Hard purge: explicitly refused (`?purge` returns 400).

---

## 4. Security Architecture

### 4.1 Role and Permission Enforcement

> **Changed by §12 (SPL-2192, 2026-10-16, Planned, not built yet)**: the
> operator routes move from "admin of the operator workspace" to the
> operator-only roles `devops` and `operator`, one `operator.*` permission per
> operation. What follows is the rule as built today.
The owner established a decisive security rule (msg `94071e2e-10a8-45e5-817d-fd51d8592424`):
> "and only the admin of the spool-hub could perform any spool-hub instance specific changes , like add or remove tenants - he has to be admin , not biz owner"

- **New Permission: `operator.workspaces`**:
  - Catalogued in `internal/rbac/rbac.go` as `operator.workspaces` ("manage every workspace on the cloud instance").
  - Granted **strictly to the `admin` role** within the designated operator workspace.
  - **Withheld from `biz_owner`**: The business owner (`biz_owner`) of the operator workspace does **not** receive `operator.workspaces`. An operator workspace `biz_owner` attempting to create, suspend, or modify another workspace is refused with HTTP 403 (`permission: operator.workspaces`).
  - **Withheld from Regular Workspaces**: Neither `admin` nor `biz_owner` of any regular workspace holds this permission.
- **Server-Side Authorization Middleware**:
  Every operator route executes the middleware `requireOperatorAdmin(r)`:
  ```go
  func (s *Server) requireOperatorAdmin(w http.ResponseWriter, r *http.Request) (*auth.Session, error) {
      sess := auth.FromContext(r.Context())
      if sess == nil || sess.HumanID == "" {
          http.Error(w, `{"error":"unauthorized"}`, http.StatusUnauthorized)
          return nil, errUnauthorized
      }
      if sess.Tenant != s.operatorWorkspace {
          http.Error(w, `{"error":"forbidden","permission":"operator.workspaces","reason":"operator_workspace_required"}`, http.StatusForbidden)
          return nil, errForbidden
      }
      role, err := s.store.MemberRole(r.Context(), sess.Tenant, sess.HumanID)
      if err != nil || role != rbac.Admin {
          http.Error(w, `{"error":"forbidden","permission":"operator.workspaces","reason":"operator_admin_required"}`, http.StatusForbidden)
          return nil, errForbidden
      }
      return sess, nil
  }
  ```

### 4.2 Hub Operator API Routes (Phase 1, c-210 contract)

| Method & Route | Auth & Permission | Request Body | Response & Behaviour |
|---|---|---|---|
| `GET /v1/operator/workspaces` | Operator `admin`, or the operator SA token | - | 200 OK: array of `{id, display_name, billing_status, plan_id, created_at, suspended_at, archived_at, operator}`. |
| `POST /v1/operator/workspaces` | Operator `admin`, or the operator SA token | `{id, display_name?, billing_status?, root_pubkey?, first_admin_email?, first_admin_role?, no_mail?}` | 201 Created: answers generated `root_private_key` once; 409 conflict if slug exists. Reuses `CreateTenant` and `PutInvite`. |
| `GET /v1/operator/workspaces/{id}` | Operator `admin`, or the operator SA token | - | 200 OK: workspace metadata plus its last 50 `operator_audit` trail entries. |
| `PATCH /v1/operator/workspaces/{id}` | Operator `admin`, or the operator SA token | `{display_name?, billing_status?, suspended?, default_locale?, topic_archive_policy?}` | 200 OK: updates configuration; toggles `suspended_at`. Suspended doors return 403 `workspace_suspended`. |
| `DELETE /v1/operator/workspaces/{id}` | Operator `admin`, or the operator SA token | - | 200 OK: SOFT delete (sets `suspended_at = now()` and `archived_at = now()`, rows stay). Calling with `?purge` returns 400. |

- **Operator service account (T007, hub half; SPL-7120)**: these five routes and `GET /v1/operator/workspaces/{id}/readiness` also take `Authorization: Bearer <Google id token>` of a service account listed in `SPOOL_HUB_OPERATOR_EMAILS`, bound to `SPOOL_HUB_OPERATOR_AUDIENCE`: the same allow-list, audience and verifier as `POST /v1/operator/invites` (`internal/hub/operator_workspaces_sa.go`). A token that fails verification, or names an unlisted identity, gets **401** (`bad_token` / `not_operator`). A request without a Bearer header, one that carries a member session (the web UI sends its view token as a Bearer next to the session cookie), and every request while the allow-list is empty, take the operator admin session path unchanged. The audit row of an SA call names the SA email; a first-admin invite it stores has `invited_by = operator`. The other `/v1/operator/workspaces/{id}/...` routes (agent caps, join tokens, projects, repos, cancel) keep their own auth. Matrix tests: `operator_workspaces_sa_test.go`.
- **Suspension Door Lock**: A suspended workspace's doors (browser login, box API hello/pins, and WebSocket frames) answer **403 `workspace_suspended`**.
- **Self-Protection**: The operator workspace cannot suspend or archive itself (`409 conflict`, self-lockout forbidden).

### 4.3 Database Schema & RLS Boundaries (rdb 0115)
- **Schema Migration (`0115_operator_workspaces.sql`)**:
  - Adds `tenants.suspended_at timestamptz NULL`.
  - Adds `tenants.archived_at timestamptz NULL`.
  - Creates the immutable audit table `operator_audit`:
  ```sql
  CREATE TABLE operator_audit (
      id           bigserial   PRIMARY KEY,
      at           timestamptz NOT NULL,
      tenant_id    text        NOT NULL,
      actor_tenant text        NOT NULL,
      actor_hum    text        NOT NULL,
      action       text        NOT NULL CHECK (action IN (
                        'list', 'read', 'create', 'update', 'suspend', 'resume', 'archive'
                    )),
      detail       jsonb       NOT NULL DEFAULT '{}'::jsonb
  );
  CREATE INDEX operator_audit_tenant_at ON operator_audit (tenant_id, at);
  ```
  The primary key `id` is a `bigserial` sequence (resolving drift 1). `tenant_id` names the target workspace without a foreign key constraint, ensuring the audit history outlives any soft-deleted or archived workspace. Indexes on `(tenant_id, at)` allow fast retrieval of the latest 50 audit entries. RLS policies `tenant_scope` and `operator_scope` guard access.
- **Scoped Isolation (`inTenant`)**:
  All standard member, channel, message, and agent operations continue to run strictly within the transaction-local `inTenant(workspace, fn)` scope (`SELECT set_config('app.tenant_id', $1, true)`).
- **Operator Scope (`asOperator`)**:
  - Cross-workspace queries and mutations execute within dedicated store functions using `asOperator(ctx, fn)` (`SELECT set_config('app.rls_scope', 'operator', true)`).
  - Reuses existing vetted store methods (`CreateTenant`, `SetTenantConfig`, `SetBillingStatus`, `PutInvite`).
  - Whitelist validation: Methods registered in `operatorCallers` in `internal/store/operator_scope_test.go`.

---

## 5. Self-Hosted and Open-Source Deployments (044, 072)

To maintain complete architectural parity across public cloud, private enterprise, and developer environments (spec 044 §1, spec 072 §3):
1. **Initial Bootstrap**:
   - When a self-hosted instance boots with an empty database (e.g. via `docker compose up` or single-server deployment), the setup process or first-run wizard prompts for the initial instance configuration.
   - The very first workspace created is automatically flagged as the designated operator workspace (setting `tenants.is_operator = true` directly in the database).
2. **Initial Administrator Account**:
   - The initial account created during bootstrap is granted both `admin` and `biz_owner` roles in that first workspace, immediately equipping them to access the operator management console.
3. **Zero Cloud Dependencies**:
   - Self-hosters manage all subsequent workspaces entirely through the web interface, without needing GCP IAM, Cloud SQL proxies, gcloud CLI tools, or terraform runs.
   - The single DNS entry point model operates seamlessly on `localhost:8080`, private IP addresses, or internal company domains.

---

## 6. User Stories and Priorities

| ID | Priority | Role | Story | Benefit |
|---|---|---|---|---|
| **US1** | **P1** | Operator Admin | Navigate to the Operator Workspace UI and view a catalogue of all workspaces on the cloud instance with member and agent counts. | Instant visibility into estate health and tenant activity from one place. |
| **US2** | **P1** | Operator Admin | Create a new workspace directly from the UI and execute the complete onboarding checklist (invite admin, configure settings, seed channels, mint join token). | Reduces workspace onboarding time from 30+ minutes of manual ops to under 2 seconds. |
| **US3** | **P1** | Operator Admin | Suspend an abusive, unpaid, or compromised workspace with a single click, instantly cutting off member and agent sessions while preserving data. | Rapid incident containment and automated billing enforcement. |
| **US4** | **P1** | Workspace Member | Access their workspace under the single DNS entry point (`https://<BASE_DOMAIN>/w/<workspace>/`) without relying on custom subdomains. | Immediate availability, consistent cookie context, and no certificate provisioning delays. |
| **US5** | **P1** | Security / Owner | Verify that a `biz_owner` of the operator workspace is strictly refused permission to execute instance mutations. | Guarantees technical separation of duties per the owner's explicit mandate. |
| **US6** | **P2** | Operator Admin | Update another workspace's display name, default locale, topic archive policy, and billing status from the UI. | Eliminates reliance on `do_spl_tenant_*` CLI wrappers for everyday adjustments. |
| **US7** | **P2** | Operator Admin | Inspect the member roster and seated agent keys of a workspace in read-only mode to assist with support requests. | Enables effective troubleshooting without violating workspace member privacy. |
| **US8** | **P2** | Self-Hoster | Start a new spool instance via Docker Compose and have the first workspace automatically serve as the operator workspace. | Frictionless developer experience and turnkey open-source deployment. |
| **US9** | **P3** | Workspace Member | Navigate to an old vanity URL (`<workspace>.<BASE_DOMAIN>`) and be transparently redirected (HTTP 301) to the unified single DNS entry point. | Backward compatibility and seamless migration for existing bookmarks. |

---

## 7. Functional Requirements

| ID | Description | Status |
|---|---|---|
| **FR-001** | **Designated Operator Workspace in Database**: One workspace per cloud instance is designated as the operator workspace via database column `tenants.is_operator boolean NOT NULL DEFAULT false` (with unique partial index); replaces the interim v8.5.6 cnf env lookup (`SPOOL_HUB_OPERATOR_TENANT`) per owner Decision 1 (HUM-10 msg `5d2e5ab5`). | Changed (re-opened for DB migration) |
| **FR-002** | **Single DNS Entry Point**: The cloud instance serves all workspaces under one DNS entry point; workspace context is resolved via `/w/<workspace_id>/` URL paths, session cookies, and `X-Spool-Tenant` headers. | Planned |
| **FR-003** | **Vanity Subdomain Deprecation**: Legacy per-workspace subdomains (`<workspace>.<BASE_DOMAIN>`) issue an HTTP 301 redirect to the single DNS entry point for a 30-day grace period (owner Decision 3); after 30 days workflow 40 and terraform step 032 are retired for individual workspaces. | Planned |
| **FR-004** | **Exclusive Operator UI**: The workspace management interface (`/operator/workspaces`) is exposed exclusively in the designated operator workspace to members holding the `admin` role; it is completely omitted in all other workspaces and for non-admin roles. | Planned; changed by §12 (roles `devops` / `operator`) |
| **FR-005** | **Workspace Catalogue API & UI**: An operator admin can list all workspaces on the instance (`GET /v1/operator/workspaces`) with status, display name, created_at, suspended_at, archived_at, and operator flag. | Implemented (v8.5.6) |
| **FR-006** | **Instant Workspace Provisioning & Useful Checklist**: An operator admin can create a new workspace via `POST /v1/operator/workspaces` and complete the onboarding checklist (admin invite, display name, default channels, join token, billing) without DNS delays. | Implemented (v8.5.6) |
| **FR-007** | **Workspace Suspension & Soft Delete**: An operator admin can suspend (`PATCH /v1/operator/workspaces/{id}` with `suspended: true`) and soft-delete (`DELETE /v1/operator/workspaces/{id}`) a workspace. Suspended doors return 403 `workspace_suspended`; queued agent messages are preserved until retention expires (owner Decision 5). | Implemented (v8.5.6) |
| **FR-008** | **Operator Workspace Immortality**: The designated operator workspace cannot be suspended or deleted; attempts fail with `409 conflict`. | Implemented (v8.5.6) |
| **FR-009** | **Cross-Workspace Settings Management**: An operator admin can update display name, default locale, and topic archive policy of any workspace (`PATCH /v1/operator/workspaces/{id}`). Fallback responders remain managed within workspace settings (spec 046). | Implemented (v8.5.6) |
| **FR-010** | **Cross-Workspace Billing Control**: An operator admin can update the billing status (`active`, `grace`, `unpaid`, `manual`, `internal`) via `PATCH /v1/operator/workspaces/{id}`. (Suspension is an orthogonal state controlled via `suspended: true|false`, not a billing status). | Implemented (v8.5.6) |
| **FR-011** | **Roster & Audit Inspection (Zero-Trust Privacy)**: An operator admin can view a workspace's configuration, members, and its last 50 audit entries (`GET /v1/operator/workspaces/{id}`); message channels, topics, and DM contents remain strictly inaccessible (owner Decision 4). | Implemented (v8.5.6) |
| **FR-012** | **Strict Role Boundary (`admin`, not `biz_owner`)**: Instance mutation routes require the `admin` role in the operator workspace; a `biz_owner` lacking the `admin` role is refused with `403` (`permission: operator.workspaces`). | Implemented (v8.5.6); changed by §12 (Planned): `devops` / `operator`, never `admin` alone |
| **FR-013** | **Cross-Tenant Admin Rejection**: An administrator of regular workspace A attempting to access operator endpoints or another workspace's data is refused with HTTP 403 `forbidden`. | Implemented (v8.5.6) |
| **FR-014** | **Immutable Audit Trail**: Every cross-workspace action is recorded in `operator_audit` (`id bigserial PRIMARY KEY`, `at`, `tenant_id`, `actor_tenant`, `actor_hum`, `action`, `detail`). | Implemented (v8.5.6) |
| **FR-015** | **Store & RLS Isolation**: Cross-workspace store methods run strictly under `asOperator(ctx, fn)`; all intra-workspace operations remain strictly bound to `inTenant(workspace, fn)`. | Implemented (v8.5.6) |
| **FR-016** | **Self-Hosted First-Run Designation**: In fresh or self-hosted environments without an explicit operator workspace configured, the first created workspace automatically becomes the operator workspace and its initial administrator is granted `admin`. | Planned; §12.5 adds `devops` |

---

## 8. Acceptance Scenarios

| # | Check / Test | Proves |
|---|---|---|
| **AC1** | **List Workspaces from Operator Workspace**: Authenticated as `admin` in the operator workspace, call `GET /v1/operator/workspaces` -> receives 200 OK with JSON array of all instance workspaces including metadata, counts, and status. | FR-004, FR-005 |
| **AC2** | **Create Workspace via Operator API**: Call `POST /v1/operator/workspaces` with slug `acme-test` -> receives 201 Created; root public key stored in DB; `box-wui` is pinned; workspace is immediately resolvable under `/w/acme-test/`. | FR-002, FR-006 |
| **AC3** | **Suspend and Reactivate Workspace**: Operator admin calls `PATCH /v1/operator/workspaces/acme-test` with `suspended: true` -> member sign-in and agent WS connect return 403 `workspace_suspended`; subsequent call with `suspended: false` -> access restored immediately. | FR-007 |
| **AC4** | **Owner Rule: `biz_owner` of Operator Workspace Refused**: Authenticated as `biz_owner` (without `admin` role) in the operator workspace, call `POST /v1/operator/workspaces` or `DELETE /v1/operator/workspaces/acme-test` -> receives **403 Forbidden** (`permission: operator.workspaces`). | FR-012 (HUM-10 mandate) |
| **AC5** | **Regular Workspace Admin Refused**: Authenticated as `admin` of regular workspace `acme-test`, call `GET /v1/operator/workspaces` or attempt mutation on workspace `t1` -> receives **403 Forbidden** (`operator_workspace_required`). | FR-013 |
| **AC6** | **Operator Workspace Immortality**: Call `DELETE /v1/operator/workspaces/<operator_workspace>` or `PATCH` with `suspended: true` -> receives **409 Conflict** (`cannot_suspend_operator_workspace`); operator workspace remains active. | FR-008 |
| **AC7** | **Audit Log Verification**: Following AC2 and AC3, query `operator_audit` -> records exist matching `actor_hum`, actions (`create`, `suspend`), `tenant_id`, and `detail`. | FR-014 |
| **AC8** | **Single DNS Entry Point Navigation**: Accessing `https://<BASE_DOMAIN>/w/acme-test/lobby` loads the WUI in `acme-test` context with no external subdomain request; browser console shows 0 network calls to `<workspace>.<BASE_DOMAIN>`. | FR-002 |
| **AC9** | **Vanity Subdomain 301 Redirect**: Sending HTTP request to `https://acme-test.<BASE_DOMAIN>/lobby` -> receives HTTP 301 redirecting to `https://<BASE_DOMAIN>/w/acme-test/lobby`. | FR-003 |
| **AC10** | **Self-Hosted Bootstrap Designation**: Starting a fresh test hub with an empty database, invoke initial setup -> first workspace created is assigned as operator workspace and initial admin receives `admin` role. | FR-016 |

---

## 9. Owner Decisions (HUM-10, t1 aa35699c, msg 5d2e5ab5-9dab-4ffc-8749-f30e1c8b0459)

The owner resolved each of the five architectural questions in prd workspace `t1`, topic `aa35699c-94ef-44b7-8f28-a51f53664d91`, msg `5d2e5ab5-9dab-4ffc-8749-f30e1c8b0459`. Every decision is final and authoritative:

| # | Topic | Question | Owner Decision | Architectural Impact |
|---|---|---|---|---|
| **D1** | Operator Authority | Where is the operator workspace recorded: cnf, db, or both? | **in the db** (`tenants.is_operator`) | Reverses interim v8.5.6 cnf `SPOOL_HUB_OPERATOR_TENANT` lookup. Adds migration `0116_operator_workspace_flag.sql` with column `tenants.is_operator boolean NOT NULL DEFAULT false` and unique partial index. Hub resolves operator workspace dynamically from DB. |
| **D2** | Web Routing | One web address: path per workspace or switch in session? | **path per workspace** (`/w/<workspace>/...`) | Confirms single DNS entry point model: WUI routes are explicitly path-prefixed (`https://<BASE_DOMAIN>/w/<workspace>/...`), allowing multi-tab workspace access and deep bookmarking. |
| **D3** | Legacy DNS Retirement | How long do old per-workspace DNS names and wf 40 stay? | **30 days** | Establishes a 30-day migration grace period during which HTTP 301 redirects are maintained on legacy CNAMEs before tearing down terraform step 032 resources and retiring workflow 40. |
| **D4** | Support Access Scope | Can operator admins read other workspaces' channels/topics? | **no: metadata and members only** | Enforces zero-trust tenant privacy: operator admins inspect workspace rosters, agent keys, quotas, and audit trails only. Channel and topic message contents are never exposed to operator admins. |
| **D5** | Suspension Message Retention | Suspended workspace: queued agent messages kept or dropped? | **kept until retention expires** | Unexpired agent messages in PostgreSQL queues are preserved during suspension (per spec 006 FR-010). Delivery resumes if the workspace is reactivated before TTL expiration. |

---

## 10. Not in Scope

- Changing the underlying message bus protocol (specs 003, 020).
- Modifying intra-workspace RBAC permissions or channel management (specs 025, 046).
- Creating cross-workspace message bridges or cross-workspace agent routing (workspaces remain fully air-gapped namespaces).
- Cloud billing integration for automated Stripe tenant checkout (handled by existing spec 006 contracts).

---

## 11. Version Log

| Version | Change | Author |
|---|---|---|
| v0.1 | Initial complete specification: background audit, single DNS entry point, operator workspace UI and API, strict `admin` role enforcement, audit logging, self-hosted bootstrap, user stories, requirements, acceptance scenarios, and owner questions. | a-209 |
| v0.2 | Incorporated owner messages 880e9e40 & e76a7b38: explicit "useful workspace" onboarding checklist (admin invite, channel seed, join tokens, settings, billing), aligned Phase 1 API route contract (`GET/POST/PATCH/DELETE /v1/operator/workspaces`) with c-210 implementation. | a-209 |
| v0.3 | Aligned with c-210 live API contract (msg 6fd5cf85): `SPOOL_HUB_OPERATOR_TENANT`, permission `operator.workspaces`, `operator_audit` table (rdb 0115), `tenants.suspended_at`/`archived_at`, 403 `workspace_suspended`. | a-209 |
| v0.4 | Reconciled 3 Phase 1 drifts identified by c-001/c-210 (v8.5.6): (1) `operator_audit.id` is `bigserial PRIMARY KEY` (not uuid), no FK on `tenant_id`; (2) `billing_status` valid values are `active\|grace\|unpaid\|internal\|manual` - workspace suspension is orthogonal via `PATCH {"suspended": true\|false}` setting `tenants.suspended_at`; (3) removed fallback responders from `PATCH /v1/operator/workspaces/{id}` (retained in workspace settings spec 046). Marked Phase 1 FRs as Implemented (v8.5.6). | a-209 |
| v0.5 | Folded owner decisions (HUM-10 msg 5d2e5ab5): (D1) operator workspace stored in DB (`tenants.is_operator`), reversing v8.5.6 cnf lookup; (D2) confirmed path per workspace (`/w/<workspace>/...`); (D3) 30-day grace period for legacy DNS; (D4) confirmed zero-trust privacy (metadata/members only, no channels/topics); (D5) queued agent messages preserved during suspension until retention expiry. Marked FR-001 Changed (Phase 1b). | a-209 |
| v0.6 | §12 (SPL-2192, c-287): the operator routes move to the operator-only roles `devops` and `operator` (025 §10), one `operator.*` permission per operation, the DevOps vs Operator table and its poll, D4 narrowed to metadata only for these roles. FR-004, FR-012, FR-016 amended by §12 (Planned). | c-287 |
| v0.7 | §13 (SPL-3876, c-436): a per-box band carries an aim, low <= aim <= high, the level the box pick aims to keep that box at; the fleet load card labels every per-box box and shows the aim. | c-436 |
| v0.8 | §14 (SPL-7496, c-579): the fleet band and the per-box bands per time slot of the day, a day slot 08:00-20:00 and a night slot 20:00-08:00 on the UTC clock; a slot's empty value is the single band's; the hub answers each box the band of the slot in force. | c-579 |

---

## 12. DevOps and Operator: who holds the operator routes (SPL-2192)

Status: **Planned, not built yet**. The roles, several roles per member, the
migration and the build rows are in
[025 §10](../025-spool-tenant-rbac/spec.md#10-several-roles-per-member-the-devops-and-operator-roles-spl-2192-2026-10-16)
and [025 data-model.md](../025-spool-tenant-rbac/data-model.md); this section
is the operator-workspace side only. Code facts read on `bba5cedb6`.

### 12.1 What changes

Owner HUM-10, 2026-10-16 (verbatim in 025 §10.1): a second admin of the
operator workspace must not see the workspaces; "DevOps would be like admin ,
but cannot actually SEE what is the workspace , but CAN manipulate workspaces
as big objects"; "Operator is a differnt role than DevOps - imagine it like
off shore support - less "wise tasks"".

- Today the gate is a role rule: an active session in the operator workspace
  whose role is exactly `admin` (`internal/hub/operator_workspaces.go:103`;
  §4.1 above). Every such admin lists every workspace.
- After: the gate is a permission per operation (§12.3), held only by the
  operator-only roles `devops` and `operator`. A t1 `admin` is a plain
  workspace admin. This replaces §4.1's rule, FR-004 and FR-012 ("admin, not
  biz_owner" becomes "devops or operator, never by admin or biz_owner
  alone"); AC4 and AC5 keep their 403s, and a new AC: a t1 `admin` without
  devops gets 403 too.

### 12.2 The operations: DevOps vs Operator

DevOps holds every row. The Operator column is this spec's recommendation;
the owner decides it with the poll below (025 §10.7 OPEN-1).

| # | operation | route (today) | permission | DevOps | Operator (recommended) |
|---|---|---|---|---|---|
| O1 | list the workspaces (id, name, status) | `GET /v1/operator/workspaces` | `operator.ws.read` | Y | Y |
| O2 | read one workspace's metadata and its operator audit | `GET /v1/operator/workspaces/{id}` | `operator.ws.read` | Y | Y |
| O3 | rename; default locale; topic archive policy | `PATCH …/{id}` `display_name`, `default_locale`, `topic_archive_policy` | `operator.ws.settings` | Y | Y |
| O4 | read the fleet load | `GET /v1/operator/fleet-load` | `operator.fleet.read` | Y | Y |
| O5 | suspend or resume a workspace | `PATCH …/{id}` `suspended` | `operator.ws.suspend` | Y | — |
| O6 | create a workspace and invite its first admin | `POST /v1/operator/workspaces` | `operator.ws.create` | Y | — |
| O7 | change a workspace's billing status | `PATCH …/{id}` `billing_status` | `operator.ws.billing` | Y | — |
| O8 | archive a workspace (soft delete) | `DELETE …/{id}` | `operator.ws.archive` | Y | — |
| O9 | switch box join on or off (spec 108) | `PATCH …/{id}` `box_join_enabled` | `operator.ws.box_join` | Y | — |
| O10 | change the fleet load target / pause | `PATCH /v1/operator/fleet-load` | `operator.fleet.write` | Y | — |
| O11 | grant or remove `devops` / `operator` | new `PUT /v1/operator/staff/{human_id}` | `operator.roles` | Y | never (025 §10.3 rule 4) |

Why this cut: O1-O4 read or relabel and are undone by the next edit; O5-O10
cut members off, create estate, move money, lose a workspace from view or
change capacity for every box. O5 is the closest call: suspending stops an
abusive or compromised workspace at night, which offshore support may need;
it is first among the "no" rows so the owner can tick it.

The poll the dispatcher posts (how-to-post.md §7; one form, checkboxes; DevOps
keeps all of them whatever is picked):

```poll
Which of these may an Operator do? DevOps can do all of them. I recommend O1, O2, O3 and O4.
[O1] List the workspaces (id, name, status)
[O2] Read one workspace's details and its operator audit
[O3] Rename a workspace; set its default language and topic archive policy
[O4] Read the fleet load
[O5] Suspend or resume a workspace
[O6] Create a workspace and invite its first admin
[O7] Change a workspace's billing status
[O8] Archive a workspace
[O9] Switch box join on or off for a workspace
[O10] Change the fleet load target or pause it
```

O11 is not in the poll: only a DevOps grants these roles (owner: Operator is
the "less wise" tier).

### 12.3 The gate

1. Every `/v1/operator/*` SESSION route (the five workspace routes, the two
   fleet-load session calls through `fleetLoadCaller`,
   `internal/hub/fleet_load.go:120`, and the new staff route) enters through
   `operatorDoor`: a member session whose ACTIVE workspace is the operator
   workspace (`tenants.is_operator`). It does not ask `topics.read`
   (`humanTenant` does, `internal/hub/resolve.go:109`, which a devops-only
   member lacks).
2. Then the operation's permission (§12.2). A `PATCH` that names several
   fields needs each field's permission; one missing → `403 forbidden` naming
   it, nothing applied, nothing audited as a change.
3. The 403 body names the missing permission (`operator.ws.suspend`, …)
   instead of today's `operator.workspaces`. The WUI already hides on any
   403 (`stores/operator-pane.ts`, `components/BoxLoadBand.vue`), so it needs
   no token change; `operator.workspaces` stays reserved and is granted to
   nobody.
4. The id-token / env service account routes (`internal/hub/operator.go:266-271`:
   invites, replay, repairs, member access-until) are unchanged: outside RBAC
   (025 §3.4 rule 4).
5. Every operation keeps writing its `operator_audit` row (FR-014); the staff
   route writes `action = 'update'` with `detail = {add, remove, human_id}`.

### 12.4 No workspace content (narrows D4)

D4 said "metadata and members only" for operator admins. For `devops` and
`operator` it is **metadata only**:

- `GET /v1/operator/workspaces/{id}` answers `workspace` (the
  `workspaceJSON` fields: id, display name, billing status, plan, created,
  suspended, archived, operator) and `audit` (the operator audit rows), as it
  does today (`internal/hub/operator_workspaces.go:191-211`): no member list,
  no channel, topic, message, doc or issue. US7 ("inspect the member
  roster") is dropped for these roles.
- The `create` audit row keeps `first_admin_email`
  (`operator_workspaces.go:311`): the object operation needs it to show whom
  the first-admin invite went to. No other member data is answered.
- In t1 itself a devops-only member gets 403 `topics.read` on every content
  route (025 §10.3 rule 3); proven by `TestDevOpsNoContent` (025 §10.5).
- The WUI for a member whose `/v1/view/me` lists no `topics.read` but an
  `operator.*` permission: the operator pane alone, no channel list, no
  socket (025 row R5). T008's rail button shows to `devops` / `operator`,
  not to `admin`.

### 12.5 Self-hosted first run

FR-016 / AC10: the first account of a fresh instance gets `biz_owner` +
`admin` + `devops` in the first workspace, so the instance is never without
someone who manages workspaces (025 §10.3 rule 8).

## 13. The per-box aim (SPL-3876)

Owner HUM-10, t1 f456ecd5: msg 7043519b ("70 lower band, 90 highest band and
80% average" for one box), poll 04e8ad85 answer A, msg 61cd77e7: the 80 % is
the level the placer aims to keep that box at, a new per-box setting between
low and high.

1. **Stored with the band.** `PATCH /v1/operator/fleet-load`
   `boxes.<box>` takes an optional `aim`, an integer with `low <= aim <= high`
   (`store.CheckFleetLoad`; anything else is `400 bad_setting` and leaves the
   row). It rides the rdb 0134 jsonb `tenants.fleet_box_bands`, no DDL. A box
   with no aim reads as aim = high, so a band without one behaves as before.
2. **Used by the box pick** (`csi-spl-orc` `do_spl_box_pick`, its header is
   the rule's code-side text): in the fill order, the first box below its low
   mark; else the first below its aim; else the first below its high mark;
   else the overflow and hold rules as before. So between its aim and its
   high a box takes a new lane only when no box is under its own aim. A box
   running CI keeps its aim inside the lower CI-busy band.
3. **Shown and set** on Workspace settings -> Fleet load -> Per-box bands:
   each box's boxes carry a visible label (Low %, Aim %, High %, Runner CPU
   cap %, CI runner CPUs), on desktop and phone, and the card refuses an aim
   outside the box's low..high before it saves. The box page's band
   (`BoxLoadBand.vue`) keeps a box's aim when it saves the band. By hand:
   `cd csi-spl-orc && ENV=<env> BOX=<box> BAND=<low>..<high> AIM=<n>
   ORDERED_BY=HUM-<n> DRY_RUN=0 ./run -a do_spl_hub_box_band`.

## 14. Fleet load bands per time slot (SPL-7496)

Owner HUM-10, t1 a71d8e63 msg ec440d26 (on Workspace settings -> Fleet load,
"Per-box bands"): "add time slots for the fleed load bands here"; t1 39155c5f
msg 400721ab: "it should be possible to have at least 2 time slopts from
08:00 till 20:00 and from 20:00 till 08:00 as daily and nightly time stlots
with the same ui as the cureent single one".

1. **What a slot holds.** A slot is `{name, from, to}` plus any of the band
   values of the single band: `low`, `high`, `runner_cpu_pct`,
   `runner_cpus` and `boxes` (the per-box bands, each with its aim, cap and
   cores as §13). A value the slot leaves out is the single band's, so a
   workspace with no slots, or a slot with no values, behaves exactly as
   before. Box order, CI overflow and the agent types are not per slot.
2. **The clock is UTC.** `from` and `to` are `"HH:MM"` UTC, `from`
   inclusive, `to` exclusive; a slot whose `to` is before its `from` runs
   over midnight. Why UTC: the boxes, the hub, cron and every log of the
   fleet run on UTC, and UTC has no daylight-saving jump, so a 12-hour slot
   stays 12 hours all year and a box and the hub can never disagree on the
   hour. The owner's screenshot clock (Europe/Helsinki) is UTC+2 in winter
   and UTC+3 in summer: day 08:00-20:00 UTC is 10:00-22:00 there in winter.
   The card prints "UTC" on each slot.
3. **The rules** (`store.CheckFleetLoad`; anything else is `400 bad_setting`
   and leaves the row): none, or 2..6 slots; distinct names
   (`[a-z][a-z0-9-]{0,15}`); the slots tile the day, every minute in exactly
   one slot (sorted by `from`, each `to` is the next `from`, the last `to`
   the first `from`); each own value in the single band's range; low < high
   on the values in force in each slot; low <= aim <= high on each per-box
   band.
4. **Stored and served.** rdb 0362 `tenants.fleet_load_slots` (jsonb, NULL =
   no slots), the operator workspace's row like every fleet load setting.
   `GET` / `PATCH /v1/operator/fleet-load` carry `slots` additively (a PATCH
   replaces the list; `null` or `[]` resets it; an old client that sends no
   `slots` changes nothing) and `slot`, the name of the slot in force now. The
   admin door's top fields stay the single band, the values the card edits.
   The box door (`lane_op fleet_load_get`, `spool fleet-load get`) answers the
   band IN FORCE: the slot's own values laid over the single band, on the
   hub's clock. Every box reader (`do_spl_box_pick` and the placer
   `do_spl_spawn_place` through it, `do_apply_gh_runner_cpu_budget`,
   `spl_ci_overflow_settings` / `do_route_ci_overflow`) takes the current
   slot's band with no clock of its own; the box pick prints the slot.
5. **The card.** Workspace settings -> Fleet load shows "Day, 08:00-20:00
   UTC" over the band fields it always had (the single band) and "Night,
   20:00-08:00 UTC" with the same fields (low, high, runner CPU cap, CI
   runner CPUs, per-box bands), each empty = the day's value; the slot in
   force is marked "In force now"; one Save. A night with no value of its own
   saves no slots. The Boxes view's band (`BoxLoadBand.vue`) and
   `do_spl_hub_box_band` keep setting the single (day) band.

<!-- version: 0.8.0 · updated: 2026-12-08 · last-edit: 2026-12-08T10:30:00Z -->
