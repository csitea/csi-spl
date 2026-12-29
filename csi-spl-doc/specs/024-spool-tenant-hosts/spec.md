# Spec 024: per-tenant hosts, automated (no wildcard)

> **SUPERSEDED 2026-09-19 by 026 (tenant from identity):** one api host, no per-tenant DNS. The mappings this spec created are retired through 026 §8.

**Feature**: `specs/024-spool-tenant-hosts` · **Created**: 2026-09-19 · **Lane**: CLE-3404

## 0. STATUS: PAUSED, superseded by "tenant from identity" (owner, 2026-09-19 16:43Z)

> "csi-spl moves to 'tenant from identity' (one API host; the tenant comes
> from the signed-in session or the box's pinned key; no DNS per tenant; a
> Slack-like workspace switcher later). PAUSE the per-tenant DNS automation
> now: do NOT install/enable the scheduled GitHub Actions reconcile and do NOT
> map more tenants. Keep the existing t1/e2e (prd) and t1 (dev) mappings
> untouched." (relayed by ORC)

Live state at the pause (measured 16:45Z, `do_spl_db_query`, n=1 per env):

| what | state |
|---|---|
| workflow 40 | **disabled** in GitHub (`gh workflow disable`), schedule REMOVED from the file (dispatch only; the gate test fails if a schedule returns). The one scheduled run (35455589938) was cancelled while it was still building the tf stack: no cnf push, no apply. |
| dev 032 / 025 | t1 + the 7 backfill tenants mapped (16:22Z, 7 + 7 added, 0 destroyed, cnf 4c5b914). Not removed: the pause says map no MORE; retiring them belongs to the tenant-from-identity lane. |
| dev `tenant_hosts` | ready: m2proof1, m2proof2, p1gone164717, p1proof164647 (cert + probe PASS). pending: p1proof164658, p1proof171204, p1site174600, t1 (mapped, but the local run was stopped before their probe) |
| prd | untouched: t1 + e2e mapped as before (CLE-3382), rows pending, no reconcile ever applied there |
| rdb 0015 + triggers | live in dev + prd (harmless: one row per tenant; the new lane may drop it in a later migration) |
| hub `host_status` (da13814) | ships in hub 0.1.10; reads `pending` for a tenant whose row was never reconciled. Under tenant-from-identity the claim page should stop showing "being prepared". Handed to the new lane (§5). |

Everything below is the design as built. It is kept as the record, and it is
not the plan any more.

Re-checked 2026-09-25, tree `4ae33835`, n=1. `40_tenant-host-reconcile.yml`
`on:` is `workflow_dispatch` only (`grep -c '^  schedule:'` → 0).
`tenant-host-workflow-40.tst.sh` still rejects a planted `schedule`. No new
tenant was mapped from this lane. Retiring the mappings already in cnf belongs
to spec 026.

Re-checked again 2026-09-25, origin/master `885e144e` (ancestor of the report
tree `6dd55c68`, exit 0), n=1. Spec 026 T050 has retired the mappings:
`git grep -n -A1 mapped_tenants: origin/master -- csi-spl-cnf/csi-spl/dev.env.yaml csi-spl-cnf/csi-spl/prd.env.yaml`
→ `mapped_tenants: []` in both files. `getent hosts t1.spool-hub.ai` prints
nothing. The emitters are still in the tree and this lane is not deleting
them in the same commit as that measurement:

- checkout status and claim still send `tenant_host` and `host_status`
  (`internal/payments/handler.go` lines 418, 421, and 468-469 on `885e144e`).
- `SPOOL_HUB_TENANT_HOST_PATTERN` is `internal/config/config.go` line 241, and
  the fail-fast is line 351. A cite of `config.go:335` or `server.go:143` does
  not match `6dd55c68` or `885e144e` (`git grep` of that name in `server.go` is
  empty).
- `CheckoutHostStatus.vue` is not mounted: `git grep CheckoutHostStatus -- csi-spl-wui/src/pages` → 0.
  `pollHostReady` is used by that component and by its unit test.
- workflow 40 is still the paused dispatch-only file.

026 `tasks.md` lists these as leftovers and says they are not 026's scope.
024 §5 still holds: a drop of rdb 0015, workflow 40, the three actions, and
the checkout fields is one change, and the 006 checkout contract's legacy
paragraph has to go with it. That paragraph is 006's file. This note records
the state. It does not delete the code.


> Numbering note: the commits of this lane before this spec landed, and the
> header of `csi-spl-rdb/.../0015_tenant_hosts.sql`, say "specs/022". Two other
> lanes took 022 (WUI top bar search) and 023 (user settings keys) at the same
> time. 022 in those places means THIS spec. 0015 is forward-only and
> sha-checked by `spool migrate`, so its comment stays as applied.

## 1. Why

The M1 hub load balancer (step 031) carried a wildcard `*.<fqdn>`. The owner
removed it on 2026-09-19 ("exactly csi-rel: no load balancer"). The hub is now
served only by Cloud Run domain mappings (step 032), and a domain mapping
cannot take a wildcard. So every tenant host `<tenant>.<fqdn>` needs:

- its own Cloud Run domain mapping (032, `cloud_run_additional_domains`),
- its own `ghs.googlehosted.com.` CNAME (025, `cloud_run_mapping_records`),
- its own Google-managed certificate (issued after the DNS is live:
  ~9-11 min, then ~5-8 min of edge propagation, measured n=1 per host by
  CLE-3382).

Tenants are created continuously by self-serve checkout, so without this a
paid tenant's host stays dark until someone edits cnf and applies. CLE-3382
measured 7 dark dev tenants on 2026-09-19.

**Owner decision (2026-09-19)**: of (a) operator step, (b) tenant-in-path
redesign and (c) automate, the owner chose **"Automate per tenant"**. No
hub/box/WUI redesign. For the trigger, the owner chose **option 2, "GitHub
Actions schedule"**, and gave a standing go for these applies.

## 2. Requirements

- **FR-001** A tenant host is provisioned ONLY through terraform (032 + 025)
  run by the make / tf-runner path, as the per-env project SA. The hub never
  runs terraform and never calls GCP for this.
- **FR-002** Every creation path queues the host in the same transaction as
  the tenant row: the paid webhook, fake-pay, `CreateTenant`, and `spool
  hub-tenant` / `do_spl_tenant_create`. A deleted tenant marks its host for
  removal. (rdb 0015: `tenant_hosts` plus triggers on `tenants`.)
- **FR-003** Terraform reads the tenant list from ONE committed source:
  cnf `env.dns.mapped_tenants`, rendered into the 032 and 025 tfvars. Adding a
  tenant appends to that list, so a re-apply keeps every existing mapping.
- **FR-004** The checkout status (§1.3) and claim (§1.4) responses carry
  `tenant_host` and `host_status` (`pending` | `ready` | `unknown`). The
  success and claim pages say "your address <host> is being prepared" while
  the status is pending, and poll until it is ready.
- **FR-005** A plan that would replace anything, or destroy anything other
  than a deprovisioned tenant's own mapping + CNAME, is refused before any
  apply.
- **FR-006** One apply per env at a time: a `flock` per env on a machine, and
  a concurrency group per env in CI. Dev runs before prd.
- **FR-007** Idempotent: a tenant that is already mapped re-runs as a no-op
  plan, a cert check and a probe.
- **FR-008** Nothing ad hoc: every step is a named action with a test.
- **FR-009** (SPL-5008) A row whose apply never finished is completed by a later
  run. The cnf is pushed before the apply, so mapped does not prove applied: the
  reconcile reads the custom domain once, and a mapped row with no custom domain,
  or with host or ownership not active, goes back to the apply with no cnf edit
  and no cert wait first. A live host stays check-only (dispatch c7b6e8db), and so
  does an unreadable state. Workflow 40's prd job writes the dev key too: the
  order gate (SPL-1947) plans dev from inside the prd apply, read-only.

## 3. Design

### 3.1 Status model (`tenant_hosts`, rdb 0015)

| status | set by | meaning |
|---|---|---|
| `pending` | trigger on `tenants` INSERT (also a re-created slug) | the tenant exists; its host is not provisioned yet |
| `ready` | reconcile, after the cert and the probe | mapping + record applied, cert provisioned, host answers |
| `failed` | reconcile | the last attempt to ADD failed (`detail`); retried on the next run; the buyer still sees `pending` |
| `removing` | trigger on `tenants` DELETE | the reconcile takes the host down; a failed push or apply keeps it `removing`, the failure in `detail` (SPL-1811) |
| `removed` | reconcile | deprovisioned |

There is no FK to `tenants`, because the row must outlive a deleted tenant.
RLS works as in 0014 (enable + force, tenant scope + operator scope).
Existing tenants were queued once by the migration.

### 3.2 Named actions (csi-spl-orc)

| action | does |
|---|---|
| `do_spl_tenant_host_provision TENANT_ID= ENV= [DRY_RUN=1]` | add the slug to `mapped_tenants` → render 032 + 025 (`make do-generate-config-for-step`) → per step `make do-tf-plan` + gate + `make do-provision` → `do_spl_wait_for_mapping_cert` → `do_spl_probe_hub_host` until it passes → `tenant_hosts` ready |
| `do_spl_tenant_host_deprovision TENANT_ID= ENV= [DRY_RUN=1] [FORCE=1]` | the twin. The gate admits ONLY `google_cloud_run_domain_mapping.additional["<host>"]` and `google_dns_record_set.cloud_run_mapping["<tenant>/CNAME"]`. Refuses while the tenant row exists; it reads only the tagged `exists <n>` line, never the proxy's log line on stdout (SPL-1811). |
| `do_spl_tenant_host_reconcile ENV= [DRY_RUN=1] [CNF_PUSH=1]` | reads the open rows as the env SA: pending/failed → add, removing → remove, an unpaid tenant is held. A pending/failed row with no `tenants` row (deleted) is a remove, never an add (SPL-1811). The cnf push runs as the caller's `AGENT_ID` (the pre-push hook checks its developer-guide ack); with a hook installed and no id it fails before any worktree. With CNF_PUSH=1 it commits + pushes the cnf change **before** the apply, so a run that dies mid-apply leaves trunk declaring the host and the next run completes it. Then one gated apply, per tenant cert + probe → ready/failed. Nothing open → exit 0 with no terraform. Prints `open=<n>`. |

The cnf edit changes only the one flow-style `mapped_tenants: [..]` line.
`yq -i` would drop every blank line of the file. The cnf commit carries the
identity that the trunk's own cnf history carries: no literal in the tree, no
AI trailer. Whether it landed is read from `merge-base`, never from the push
output.

Its subject cites an issue key (SPL-5875): `cnf(orc, <TH_ISSUE>): ...` from
the provision, `cnf(024, <TH_ISSUE>): ...` from the reconcile, because the
pre-push part commit-links (SPL-4789) and workflow 25 refuse a commit that
names none. A run that would commit (`DRY_RUN=0`, `CNF_PUSH=1`; for the
reconcile, only when a row needs the apply) stops with a FATAL before any cnf
edit when `TH_ISSUE` is unset or not a key; the dry run says it is needed.
`do_spl_tenant_create` passes it through and refuses before the tenant's keys
when it will chain the host. A `cnf(...)` subject never closes the issue.

### 3.3 Trigger (owner option 2): `40_tenant-host-reconcile.yml`

Every 10 min, plus `workflow_dispatch` (environment, dry_run). Per env, dev
then prd (`max-parallel: 1`), concurrency group `tenant-host-<env>`, never
cancelled:

1. The existing key secret `GCP_KEY_CSI_SPL_<ENV>` (iac 120) is written to
   the key path the actions resolve. dev also gets the prd key for 025's
   delegation record in the prd apex zone. No new credential.
2. `do_spl_tenant_host_reconcile` read-only → `open=<n>`. Zero ends the job.
3. Otherwise: tpl-gen at the pin, `make do-setup-app-inf`, then the reconcile
   with `DRY_RUN=0 CNF_PUSH=1` and `TH_ISSUE` = cnf `env.hub.tenant_host_issue`,
   a standing issue for these automatic commits (SPL-5877).
   The push takes the rendered files as they are only while the env yaml and
   `all.env.yaml` both equal the trunk's; else it merges the render's diff
   onto the trunk's files (SPL-10047).
4. A pushed cnf change dispatches `30_wui-build-deploy.yml` for that env,
   because the WUI CSP lists the tenant hosts from `env.json`, and a
   GITHUB_TOKEN push starts no workflow.

Why this trigger (the owner picked it from three options):

- The hub stays out of GCP IAM. It writes one row, and a compromised hub
  cannot map arbitrary hosts, because the reconcile maps only DB tenants,
  refuses reserved labels, and gates destroys.
- It reuses the credential and the path that already exist (the per-env key
  secret, the make / tf-runner stack), and it does not depend on the operator
  box being up.
- Declaring before applying, plus the destroy gate, makes a crash
  self-healing and a lost cnf line loud, not destructive.

Rejected: (1) a systemd timer on the operator box, which depends on that box
being up; (3) a human go per tenant, where latency is a human.

### 3.4 Member sign-in secrets for a tenant e2e: `do_spl_kdbx_get` (SPL-8916)

A tenant e2e that signs in as a real account (a member who must be refused
the admin pages) reads that account's password, username or current TOTP
code from a KeePassXC database with `do_spl_kdbx_get` (csi-spl-orc). It
opens the db with a key file and no master password (`KDBX_FPATH`,
`KDBX_KEY_FILE`, `KDBX_ENTRY`, `KDBX_FIELD=password|username|totp`; no
default path in git) and writes the value only to the
sink the caller names: a 0600 `KDBX_OUT_FILE` or an open `KDBX_OUT_FD`.
Never stdout, a log or the spool: it refuses fds 0..2, a dup of stdout or
stderr, a terminal fd or a symlink as the sink. The value is written as its
exact bytes, no trailing newline. An entry without the asked field (an empty
value) fails closed on both sinks: rc 3 and nothing written. The TOTP code comes from the entry's own seed
(`keepassxc-cli show --totp`), so the owner is not asked for it. Test:
`csi-spl-orc/src/bash/tests/spl-kdbx-get.tst.sh`.

**Where the vault is: a box-local conf (SPL-8938).** The vault path, its key
file and the box that holds them live in one conf outside git, written by the
owner or the dispatch holder on the box, never in the repo:

- Where: `$KDBX_CONF`, default `$HOME/.config/csi-spl/kdbx.conf` of the user
  who runs the action. No file at the default path = no conf; a `KDBX_CONF`
  that names no file is refused.
- Form: `KEY=value` lines, `#` comments; parsed, never sourced. A value may
  start with `~/` (the user's `$HOME`). Any other key is refused.

  ```
  KDBX_BOX=<the box name: SPOOL_DESK_BOX or SPOOL_BOX_TAG of its box.env>
  KDBX_FPATH=~/<dir>/<vault>.kdbx
  KDBX_KEY_FILE=~/<dir>/<vault>.keyx
  ```

- Guard: a regular file (not a link) owned by the caller, mode `0600` (or
  `0400`); any group or other bit is refused.
- Use: read only when `KDBX_FPATH` or `KDBX_KEY_FILE` is unset; each unset
  one takes the conf's value, a set one wins. Then the run is refused on any
  box whose configured name (`spl_box_name`, never the OS hostname) is not
  `KDBX_BOX`, with one line, `the vault is on box '<box>', not on this
  one: run it there (ssh <box>)`, which names no path.
- From the env or the conf, the vault and the key file must be readable
  regular files: a symlink or a directory is refused (rc 2).

## 4. Checks and controls

- `csi-spl-orc/src/bash/tests/tenant-host.tst.sh`. **CONTROL (brief)**: a
  re-apply with a new tenant keeps the old mappings. The rendered 032 lists t1
  next to the new tenant, and a plan that drops t1's mapping is refused before
  any `do-provision`, with the tenant marked failed. The same destroy passes
  only when it is on the allow list. Also covered: the cnf add + del
  round-trips byte for byte; a tagged-row parser that ignores the proxy log
  line (regression de06bd7); and a cnf push onto a local bare trunk (author =
  history's, no trailer, only the env's cnf paths, refused on a dirty tree).
- `csi-spl-iac/src/bash/tests/tenant-host-workflow-40.tst.sh`: schedule,
  concurrency per env, dev → prd, key secrets only, no host terraform, and
  the apply is the gated named action. CONTROL: a planted secret and a host
  terraform step are both reported.
- Go: `TestTenantHostQueue` (memory + Postgres), `TestTenantHostTriggers`
  (delete → removing, re-create → pending, a no-op re-insert keeps ready),
  `TestCheckoutHostStatus` (CONTROL: ready flips the same read), and
  `TestRLSCoversEveryTenantTable` covering `tenant_hosts`.
- WUI: `pollHostReady` tests (pending → network error → ready; unknown stops;
  CONTROL: stays pending until maxPolls).

## 5. Out of scope / open

- SUPERSEDED (§0): the new tenant-from-identity lane decides: drop or keep
  `host_status` / the WUI notice, drop rdb `tenant_hosts` (forward-only), delete
  workflow 40 + the three actions, and retire the dev backfill mappings and the
  prd t1/e2e mappings with `do_spl_tenant_host_deprovision` (the gate admits
  only that tenant's mapping + CNAME), or edit cnf and apply 032/025 with make.

- A "delete tenant" action does not exist yet. The DELETE trigger and the
  deprovision twin are ready for it.
- The M2 claim mail still says "Tenant URL" with no "being prepared" note
  (the mail lane can add one; the page covers the buyer meanwhile).

<!-- version: 1.0.4 · updated: 2026-12-21 · last-edit: 2026-12-21T17:20:00Z -->
