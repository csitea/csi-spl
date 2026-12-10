# 0. Topic loop pointer prompt (under 8,000 chars)

Because `TopicLoopPromptMax = 8000` characters on `origin/master` (`csi-spl-api/src/go/spool-hub-api/internal/store/topic_loop.go:56`), paste the short pointer prompt below into the topic loop configuration. It fits well inside 8,000 characters while pinning the full checklist doc, window, all 10 guardrails verbatim, leak signs, poll-only rules, and report format:

```markdown
Run the nightly security check in Qto doc "Nightly security check prompt - spool-hub" (`/prompts`; git reference `csi-spl-doc/doc/md/prompts/nightly-security-check.md`, verified at `origin/master` `355a035565`). Read that full doc first, then run its checklist on `origin/master` and live `dev` and `prd`.

Window: `01:00Z` to `03:00Z` UTC. Do not start any new check or fix after `02:50Z`. Hard stop at `03:00Z` (including any already-triggered detach and its alert post).

Non-negotiable guardrails (verbatim from §1.4):
1. `dev` before `prd`: Every `fix` runs and is proven green on `dev` first, then repeated on `prd` from the same commit and procedure (`CLAUDE.md`, `fleet-rules-index.md` section 2). Never mutate `prd` while `dev` is failing or unverified. Note: `do_hub_rollback` (`hub-rollback.func.sh:32`) and `do_wui_rollback` (`wui-rollback.func.sh:31`) enforce this gate in code and refuse a `prd`-first rollback without `ENV_ORDER_OVERRIDE=<owner msg id>`. Exception: once `M1` (`do_sec_detach_internet`) lands and passes tests, an empirically verified `L1`–`L6` active data leak in live `prd` may trigger an immediate `prd` `detach` while notifying the owner at once.
2. `DRY_RUN=1` first, always: Before executing any mutating `./run` action with `DRY_RUN=0`, run the exact same command with `DRY_RUN=1` (the default), inspect its plan output, and verify it targets only the intended resource(s).
3. Never delete data: Never drop or truncate database tables or rows, never delete GCS objects or buckets, never delete a Firebase Hosting site (Terraform `prevent_destroy = true`), never delete Cloud SQL instances or backups, and never destroy Terraform state. Sole owner-GO exception: `E13` (`do_spl_public_dataset_takedown`) deletes a leaked public dataset artifact from GCS ONLY with explicit `TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG` (never unattended in the loop).
4. Never rotate, read, or print a key or secret: Never read, print, or name any credential or key file path or content; never run `gcloud secrets versions access` (including indirectly through actions that call it); never run `do_gcp_sa_key_rotate` or `do_spl_secret_rotate` automatically in the nightly loop; never print DSNs, tokens, cookies, or secret payloads. Key age and secret version checks are metadata-only.
5. Service accounts only, pinned per environment: Every GCP call uses the per-environment project service account through a named `./run` action inside a throwaway `CLOUDSDK_CONFIG` (`--account` on every call). Never fall back to the owner account or write to the shared gcloud config.
6. Terraform runs only in `tf-runner`, never ad hoc on the host: Never run `terraform apply` or GCP IAM mutations from this nightly loop. Infrastructure drift and IAM changes are reported to the owner with a `poll` form for explicit approval (`CLAUDE.md`).
7. Existing, tested actions only: This prompt may call only named `./run` actions that exist on `origin/master` and have passing tests (Table 2, status `EXISTS`). Any step marked `MISSING` in Table 2 is strictly `report`-only (`not checked: M<n> not built` for missing scanners; immediate owner escalation for `detach`) until its build-lane row lands and passes CI.
8. Detach only on listed active leak signs: Never detach on a timeout, transient 5xx, single probe flake, or scanner tool error. Detach requires empirical verification of at least one leak sign (`L1`–`L6`) in Section 2.4.
9. Every change posted with its undo: Immediately after any `fix` or `detach` runs with `DRY_RUN=0`, post in the topic (and notify the orchestrator) with: what changed, exact command run, before/after verification proof, and the exact undo/reconnect command.
10. Stop at `03:00Z`: No new check or fix after `02:50Z`; absolute wall-clock stop at `03:00Z` (Section 1.2).

Execution rules:
- Only Table 2 `EXISTS` actions may run; `MISSING` (`M1`–`M9`) = `report` only (`not checked: M<n> not built`) until built.
- Poll-only (never unattended in this loop): `E1` (no replayable path undo), `E5` (IAM mutation), `E8`/`E9` (box cordon/operator revoke), `E10` (dormant user revoke), `E11` (box OS apply), `E13` (public dataset takedown).
- Never print a secret value or a key file path. Never run `do_gcp_tail_logs`, `do_spl_secret_unused_list`, `do_spl_secret_scan_alert_triage`, or `do_check_weekly_full_scan` in this loop.
- Listed leak signs (detach triggers only): `L1` live tenant-table RLS disabled/unforced or `spool_hub_rt` `rolsuper`/`rolbypassrls` (verified twice via §2.2 row 13 SQL); `L2` `allUsers`/`allAuthenticatedUsers` on `050`/`052` bucket or live customer data in public dataset; `L3` Cloud SQL `040` open to Internet (once M3 checks it); `L4` unknown/external principal on `057` KMS/pepper with active audit reads (or M6 secret-log leak persisting after rollback); `L5` verified active production credential in public repo/asset; `L6` hostile Cloud Run/WUI image/bundle takeover surviving rollback.
- Until `M1` (`do_sec_detach_internet`) lands and passes tests: NO detach; send immediate `blocker` to `orchestrator` + current dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`) naming `L1`–`L6` and verified evidence.

Report format (§2.5, post before `03:00Z`):
1. Bold state line: `**Clean (0 findings)**`, `**Findings reported (no fixes applied)**`, `**Fixed and verified (<n> fix(es))**`, or `**DETACHED FROM INTERNET (<env>)**`.
2. Run header: UTC start/end, `origin/master` sha, `dev`/`prd` served versions, box/worktree, lease holders.
3. Summary table: `# | area | check | env/scope | state | severity | evidence (cmd, sha/run id, n, UTC) | undo / next step`.
4. Changes applied table (if any `DRY_RUN=0` ran): `check # | env/box | action | DRY_RUN=1 plan ok | before -> after proof | exact undo / reconnect command`.
5. `checked:` and `not checked:` lines.
6. Any owner decision as a `poll` form (recommended option first; never prose options).
```

---

# 1. Prerequisites: when to use this prompt

## 1.1 Who runs this prompt

Use this prompt:
- on the daily topic loop scheduled at `01:00Z` (UTC) to audit both the `csi-spl` codebase (`origin/master`) and the live cloud and box setup (`dev` and `prd`);
- only as a seat cleared under the fleet data rule (`claude` or `grok` seat; never `agy` or `qwen`, because cloud audits and box checks touch operational telemetry and IAM metadata) and placed on a box that has the per-environment GCP service account identities configured;
- only by running named, tested `./run` actions (or the explicit read-only commands listed in Table 1). Never run ad-hoc mutating `gcloud`, `psql`, `terraform`, or Firebase API commands, and never build ad-hoc shell pipes around unbuilt scanners.

## 1.2 Execution window and stop rule (01:00Z to 03:00Z)

- **Window:** `01:00Z` to `03:00Z` UTC, daily.
- **Pacing:** run fast read-only checks first (CI status, live exposure, RLS live check, IAM, secret metadata, box hygiene), then apply any qualifying `fix` actions (`dev` first, then `prd`), then run heavier local suites only while time remains.
- **Hard stop at `03:00Z`:**
  - Do **not** start any new check or any mutating `fix` action after `02:50Z`.
  - Never leave a half-applied fix or an unverified rollback. Finish and verify the active step, post the nightly report (with every skipped check listed under `not checked:`), and stop by `03:00Z`.
  - An already-triggered `detach` (started before `02:50Z`) may finish after `02:50Z` **only up to the hard cap of `03:00Z`**, posting the detach alert and reconnect command no later than `03:00Z`.

## 1.3 Checks before you start

Check before you begin the checklist:
1. Fetch the latest trunk read-only (`git fetch origin master`) and record the exact `origin/master` commit sha and UTC start time (`date -u +%Y-%m-%dT%H:%M:%SZ`).
2. Confirm the current dispatch and orchestrator lease holders (`cd csi-spl-orc && LEASE_CMD=show ./run -a do_spl_dispatch_lease`) so any escalation, blocker, or detach alert reaches the active lease holder immediately.
3. Confirm `dev` and `prd` deployment status (`cd csi-spl-orc && ENV=dev ./run -a do_check_deploy_lag` and `ENV=prd ./run -a do_check_deploy_lag`) and environment order (`cd csi-spl-orc && ./run -a do_check_env_order`).
4. Confirm you are working inside your own clean lane worktree (never mutate the shared main checkout).

## 1.4 Non-negotiable guardrails

Every rule below overrides any check or finding in this document:

1. **`dev` before `prd`:** Every `fix` runs and is proven green on `dev` first, then repeated on `prd` from the same commit and procedure (`CLAUDE.md`, `fleet-rules-index.md` section 2). Never mutate `prd` while `dev` is failing or unverified. Note: `do_hub_rollback` (`hub-rollback.func.sh:32`) and `do_wui_rollback` (`wui-rollback.func.sh:31`) enforce this gate in code and refuse a `prd`-first rollback without `ENV_ORDER_OVERRIDE=<owner msg id>`. Exception: once `M1` (`do_sec_detach_internet`) lands and passes tests, an empirically verified `L1`–`L6` active data leak in live `prd` may trigger an immediate `prd` `detach` while notifying the owner at once.
2. **`DRY_RUN=1` first, always:** Before executing any mutating `./run` action with `DRY_RUN=0`, run the exact same command with `DRY_RUN=1` (the default), inspect its plan output, and verify it targets only the intended resource(s).
3. **Never delete data:** Never drop or truncate database tables or rows, never delete GCS objects or buckets, never delete a Firebase Hosting site (Terraform `prevent_destroy = true`), never delete Cloud SQL instances or backups, and never destroy Terraform state. Sole owner-GO exception: `E13` (`do_spl_public_dataset_takedown`) deletes a leaked public dataset artifact from GCS ONLY with explicit `TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG` (never unattended in the loop).
4. **Never rotate, read, or print a key or secret:** Never read, print, or name any credential or key file path or content; never run `gcloud secrets versions access` (including indirectly through actions that call it); never run `do_gcp_sa_key_rotate` or `do_spl_secret_rotate` automatically in the nightly loop; never print DSNs, tokens, cookies, or secret payloads. Key age and secret version checks are metadata-only.
5. **Service accounts only, pinned per environment:** Every GCP call uses the per-environment project service account through a named `./run` action inside a throwaway `CLOUDSDK_CONFIG` (`--account` on every call). Never fall back to the owner account or write to the shared gcloud config.
6. **Terraform runs only in `tf-runner`, never ad hoc on the host:** Never run `terraform apply` or GCP IAM mutations from this nightly loop. Infrastructure drift and IAM changes are reported to the owner with a `poll` form for explicit approval (`CLAUDE.md`).
7. **Existing, tested actions only:** This prompt may call **only** named `./run` actions that exist on `origin/master` and have passing tests (Table 2, status `EXISTS`). Any step marked `MISSING` in Table 2 is strictly `report`-only (`not checked: M<n> not built` for missing scanners; immediate owner escalation for `detach`) until its build-lane row lands and passes CI.
8. **Detach only on listed active leak signs:** Never detach on a timeout, transient 5xx, single probe flake, or scanner tool error. Detach requires empirical verification of at least one leak sign (`L1`–`L6`) in Section 2.4.
9. **Every change posted with its undo:** Immediately after any `fix` or `detach` runs with `DRY_RUN=0`, post in the topic (and notify the orchestrator) with: what changed, exact command run, before/after verification proof, and the exact undo/reconnect command.
10. **Stop at `03:00Z`:** No new check or fix after `02:50Z`; absolute wall-clock stop at `03:00Z` (Section 1.2).

---

# 2. The nightly security check

## 2.1 Three-tier response model

Every check in Table 1 maps to one of three response tiers:

| tier | when it applies | what the agent does |
|---|---|---|
| **report** | Always (every check produces a row in the nightly report, PASS, FINDING, or NOT CHECKED). Used alone for code/CVE/IAM-policy/key-age/Terraform/owner-GO findings. | Record exact evidence (command, sha, env, UTC timestamp, `n`), open or update the tracked issue/blocker via the orchestrator, and ask any owner decision as a `poll` form. Mutates nothing. |
| **fix** | Only for the bounded, reversible runtime/config drifts explicitly listed as `fix` in Table 1 AND backed by an `EXISTS` unattended-approved action in Table 2 (`E2`, `E3`, `E4`, `E6`, `E7`, `E12`). | Run `DRY_RUN=1` first, verify the plan, apply to `dev` first (`DRY_RUN=0`), prove green on `dev`, repeat on `prd` (where applicable), and post the change + verification + exact undo command. |
| **detach** | **Emergency only:** verified active or imminent data leak matching one of the explicit leak signs (`L1`–`L6`) in Section 2.4. | Take hub + WUI off the Internet using the one tested detach action (`do_sec_detach_internet`, Table 2 row M1 — until landed, escalate immediately to owner + orchestrator with zero ad-hoc writes), verify public endpoints are unreachable, and post at once with the single reconnect command. |

## 2.2 Master security checklist (Table 1)

Every path and line number below was verified on `origin/master` (`355a035565`). Where a `fix`, `detach`, or scanner action is not yet built (`Table 2: MISSING`), the row stays `report` (`not checked: M<n> not built` for missing scanners) so the loop never runs an unbuilt or ad-hoc command.

| # | area | what | how (exact named `./run` action or read-only command) | what counts as a finding | severity | tier |
|---|---|---|---|---|---|---|
| 1 | CI scanners (`master`) | Semgrep SAST (Go + WUI TS, OWASP) | `gh run list --workflow=61_semgrep.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local spot-check: `cd csi-spl-iac && ./run -a do_sec_semgrep` (`sec-semgrep.func.sh:38`) | Latest `master` run `failure`/`timed_out`, stale >7 d, or new finding above `.semgrep-baseline.txt` | High | `report` |
| 2 | CI scanners (`master`) | Gosec Go SAST (HIGH severity) | `gh run list --workflow=62_gosec.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && ./run -a do_sec_gosec` (`sec-gosec.func.sh:105`) | Latest `master` run failed, or new HIGH Go finding above `.gosec-baseline.txt` | High | `report` |
| 3 | CI scanners (`master`) | Gitleaks full git history secret scan | `gh run list --workflow=15_sec-deps-secrets.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && SEC_SCAN=secrets ./run -a do_sec_scan` (`sec-scan.func.sh:466`, runs `--redact`) | Any leak detected in git history or tool control failure (never print matched secret) | Critical | `report` (`detach` if live production credential leaked per L5) |
| 4 | CI scanners (`master`) | TruffleHog verified-secret second opinion | `gh run list --workflow=64_trufflehog.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && ./run -a do_sec_trufflehog` (`sec-trufflehog.func.sh:102`, prints detector + file only) | Any verified secret finding (never print matched secret) | Critical | `report` (`detach` if live production credential verified active per L5) |
| 5 | CI scanners (`master`) | Trivy (hub base image + Terraform IaC misconfig) | `gh run list --workflow=70_supply-chain.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && SEC_SCAN=images ./run -a do_sec_scan` and `SEC_SCAN=iac ./run -a do_sec_scan` (`sec-scan.func.sh:466`) | Un-triaged HIGH/CRITICAL image CVE or Terraform misconfiguration not in `.trivyignore.yaml` | High | `report` |
| 6 | CI scanners (`master`) | OSV-Scanner (Go + WUI lockfile CVEs) | `gh run list --workflow=70_supply-chain.yml --branch=master --limit=5`; local: `cd csi-spl-iac && SEC_SCAN=osv ./run -a do_sec_scan` (`sec-scan.func.sh:466`) | Any un-triaged vulnerability in Go or WUI lockfiles not in `osv-scanner.toml` | High | `report` |
| 7 | CI scanners (`master`) | ShellCheck (`iac`/`orc`/`cnf` bash, ERROR level) | `gh run list --workflow=67_shellcheck.yml --branch=master --limit=5`; local: `cd csi-spl-iac && ./run -a do_sec_shellcheck` (`sec-shellcheck.func.sh:56`) | Any ERROR-level shellcheck finding or failed control | Medium | `report` |
| 8 | CI scanners (`master`) | Supporting CI security gates (CodeQL 60, ESLint-sec 63, Checkov 65, Hadolint 66, DAST 68, Actionlint 85), baseline growth, and last Friday's weekly scan summary | `gh run list --workflow=<wf> --branch=master --limit=3` for `60_codeql.yml`, `63_eslint-security.yml`, `65_iac-checkov.yml`, `66_hadolint.yml`, `68_dast.yml`, `85_actionlint.yml`; `cd csi-spl-iac && ./run -a do_check_baseline_growth` (`check-baseline-growth.func.sh:38`); read last Friday's cached weekly scan summary only — **never** run `do_check_weekly_full_scan` inside the `01:00Z`–`03:00Z` window | Any failed scanner workflow, missing/red weekly scan summary, or baseline growth without ticket id | Medium–High | `report` |
| 9 | Dependency CVEs | Go reachable vulnerabilities (`govulncheck`) | `cd csi-spl-iac && SEC_SCAN=go ./run -a do_sec_scan` (`sec-scan.func.sh:466`) + wf `15_sec-deps-secrets.yml` | Any reachable Go stdlib or module vulnerability (`govulncheck` exit 3) | High (Critical if remotely exploitable in hub) | `report` |
| 10 | Dependency CVEs | WUI dependency CVEs (`pnpm audit`) | `cd csi-spl-iac && SEC_SCAN=wui ./run -a do_sec_scan` (`sec-scan.func.sh:466`) + wf `15_sec-deps-secrets.yml` | Any moderate+ vulnerability in `csi-spl-wui` | Medium–High | `report` |
| 11 | Dependency & repo alerts | Open GitHub Dependabot, code-scanning, and secret-scanning alerts (metadata only) | Read-only: `gh api repos/csitea/csi-spl/dependabot/alerts?state=open --jq 'length'`, `gh api repos/csitea/csi-spl/code-scanning/alerts?state=open --jq 'length'`, `gh api repos/csitea/csi-spl/secret-scanning/alerts?state=open --jq '[.[] \| {number,secret_type,state}]'`. **Never** run `do_spl_secret_scan_alert_triage` in this loop (it calls `gcloud secrets versions access` even in `DRY_RUN=1`, violating Guardrail 4); ask owner via `poll` for triage | Any open Critical/High Dependabot or code-scanning alert, or any open secret-scanning alert | High–Critical | `report` (`poll` owner for secret-alert triage) |
| 12 | Tenant isolation (code) | RLS coverage, fail-closed policies, and cross-tenant Go tests on PostgreSQL | Check latest `10_ci-quality.yml` `hub-pg` job on `origin/master`; if stale or red, run `HUB_SUITE_PART=pg bash csi-spl-api/src/bash/tests/run-all-tests.sh` (covers `rls_test.go:117`, `rls_failclosed_test.go:252`, `crosstenant*_test.go`) | Any failing RLS or cross-tenant test (`TestRLSCoversEveryTenantTable`, `TestRLSControl`, `TestRLSPoliciesFailClosed`, `TestRLSHubRoleCannotLiftRLS`, `crosstenant*_test.go`) | Critical | `report` (`fix` via `do_hub_rollback` `dev` then `prd` if already deployed regression) |
| 13 | Tenant isolation (live DB) | Live PostgreSQL RLS enabled & forced on every tenant table (`tenant_id` column); hub runtime role (`cnf env.hub.db_user` = `spool_hub_rt`, `all.env.yaml:794`) `NOBYPASSRLS` & non-superuser (`dev` and `prd`) | Read-only via `cd csi-spl-orc && ENV=<dev\|prd> SQL="SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped WHERE n.nspname = current_schema() AND c.relkind = 'r' ORDER BY 1" ./run -a do_spl_db_query` (`spl-db-query.func.sh:21`, matching `rls_test.go:119-122`) and `SQL="SELECT rolname, rolsuper, rolbypassrls FROM pg_roles WHERE rolname = 'spool_hub_rt'"` (resolve role name from cnf `env.hub.db_user`; planned named action: `do_sec_rls_live_audit`, Table 2 row M5) | Any returned `tenant_id` table with `relrowsecurity = f` or `relforcerowsecurity = f`, or `spool_hub_rt` with `rolsuper = t` or `rolbypassrls = t` (confirmed on two consecutive reads) | Critical | `detach` (L1; gated on Table 2 row M1; until M1 lands, escalate P1 immediately) |
| 14 | Tenant isolation (GCS) | Per-workspace docs buckets (`052`) isolation (`dev` and `prd`) | `cd csi-spl-iac && ENV=dev ./run -a do_gcp_audit_wsdoc_buckets` then `ENV=prd ./run -a do_gcp_audit_wsdoc_buckets` (`gcp-audit-wsdoc-buckets.func.sh:32`) | Any `FINDING`: `public` (`allUsers`/`allAuthenticatedUsers`), unexpected `member`, `not-uniform`, `not-enforced`, `unreadable`, `no-bucket`, or `on-050` | High (`Critical` if `public` or unauthorized external `member`) | `report` for `no-bucket`/`on-050`; `fix` M2 + `detach` M1 if `public` (L2; report + P1 escalate until M1/M2 land) |
| 15 | Tenant isolation (public export) | Public dataset customer-leak check (`prd`) | `cd csi-spl-orc && ENV=prd ./run -a do_spl_public_dataset_customer_check` (`spl-public-dataset-customer-check.func.sh:16`) | Any customer host/identifier detected in public dataset gate or check failure | Critical | `report` + immediate owner escalation (`poll` for E13 `do_spl_public_dataset_takedown`, which requires `TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG`; `detach` L2 if live customer data exposed) |
| 16 | IAM (`dev` and `prd`) | Full project, SA, secret, bucket (`050`), registry (`028`), and Cloud Run (`030`) IAM policy audit | `cd csi-spl-iac && ENV=dev ./run -a do_gcp_audit_iam` then `ENV=prd ./run -a do_gcp_audit_iam` (`gcp-audit-iam.func.sh:25`, pass `IAM_BASELINE=<prior.json>` when present) | Any `UNOWNED` binding, unexpected `user:` or `deleted:` principal, `allUsers`/`allAuthenticatedUsers` on private resources, `{"error":"unreadable"}`, or unexpected diff vs baseline | High (`Critical` if private secret/bucket/project granted to `allUsers` or unknown principal) | `report` (`poll` owner for any IAM cleanup; `detach` if unauthorized external principal has live access to tenant data/secrets per L2/L4) |
| 17 | IAM (`dev` and `prd`) | Service accounts inventory & default Compute SA `roles/editor` check | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_service_accounts` (`gcp-list-service-accounts.func.sh:17`); dry-run preview only: `ENV=<dev\|prd> DRY_RUN=1 ./run -a do_spl_compute_sa_editor_drop` (`spl-compute-sa-editor-drop.func.sh:26`) | Unexpected SA created, or default Compute SA holds unconditional `roles/editor` with 0 measured usage | High | `report` (`poll` owner for explicit GO before running E5 `DRY_RUN=0`; `CLAUDE.md` forbids unattended GCP IAM mutations) |
| 18 | IAM (`dev` and `prd`) | Vendor-key KMS (`057`) & fingerprint pepper IAM grants | wf `48_vendor-key-grant-check.yml` + `cd csi-spl-iac && ENV=dev ./run -a do_spl_vendor_key_grant_check` then `ENV=prd ./run -a do_spl_vendor_key_grant_check` (`spl-vendor-key-grant-check.func.sh:27`) | Output `FAIL` (any member other than hub runtime SA on 057 KMS key/ring/pepper, project-level `roles/cloudkms.*` other than viewer, or project-level `roles/secretmanager.admin/secretAccessor`) | Critical | `report` (`detach` L4 if unknown/external principal holds live KMS decrypt or secretAccessor on `prd` with active audit reads) |
| 19 | IAM & secret metadata (`dev` and `prd`) | Secret Manager enabled versions, slot readiness, and user-managed SA key age (metadata only; never lists local key paths) | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_spl_secret_age_report` (`spl-secret-age-report.func.sh:26`) and `cd csi-spl-orc && ENV=<dev\|prd> ./run -a do_spl_secrets_check` (`spl-secrets-check.func.sh:28`). **Never** run `do_spl_secret_unused_list` in this loop (its `where` column prints key file paths, violating Guardrail 4) | `OVER` (age exceeds cnf max), `NO-EXPIRY` user-managed SA key, `EMPTY` required slot, or `MULTI` (older enabled Secret Manager version not pinned by hub) | Medium (`High` if `OVER` or `EMPTY`) | `fix` ONLY for unpinned `MULTI` older Secret Manager versions via E4 `do_spl_secret_version_disable_old` (`dev` first, then `prd`); `report` + `poll` for `OVER` / `NO-EXPIRY` (never rotate keys automatically) |
| 20 | IAM audit logs (`dev` and `prd`) | Service account audit-log anomaly spot-check (when IAM drift or incident suspected, or weekly) | `cd csi-spl-iac && ENV=<dev\|prd> SA_USAGE_DAYS=1 ./run -a do_gcp_report_sa_usage` (`gcp-report-sa-usage.func.sh:30`) | Unexpected caller class, disabled audit config, or unapproved mutating method call | Medium–High | `report` |
| 21 | Cloud Run exposure (`dev` and `prd`) | Hub (`030`) deploy parity, no load balancer, public probe; PDF renderer (`031`) invoker IAM | `cd csi-spl-orc && ENV=<dev\|prd> ./run -a do_check_hub_deploy` (`check-hub-deploy.func.sh:37`), `ENV=<dev\|prd> ./run -a do_spl_lb_absent_check` (`spl-lb-absent-check.func.sh:18`), `HOST=<api_fqdn from cnf> ./run -a do_spl_probe_hub_host` (`spl-probe-hub-host.func.sh:22`). `031-cloud-run-pdf` invoker IAM sub-check: `not checked: M4 (do_sec_pdf_invoker_lockdown) not built` (do not craft ad-hoc `CLOUDSDK_CONFIG` wrappers in the loop) | Unintended LB resource, unexpected Cloud Run image/revision, broken TLS/probe, or (once M4 lands) `031-cloud-run-pdf` granting `allUsers`/`allAuthenticatedUsers` `roles/run.invoker` | High (`Critical` if unauthorized image serving `prd`) | `fix` for bad recent hub release via E6 `do_hub_rollback` (`dev` first, then `prd`); `031` invoker IAM gated on Table 2 row M4 (`report` until landed) |
| 22 | WUI hosting exposure (`dev` and `prd`) | Firebase Hosting (`019`) security headers, CSP, TLS certs, and public probes | `cd csi-spl-iac && ENV=dev ./run -a do_sec_headers` then `ENV=prd ./run -a do_sec_headers` (`sec-headers.func.sh:113`); `cd csi-spl-orc && HOST=<wui_fqdn from cnf> ./run -a do_spl_probe_wui_host` (`spl-probe-wui-host.func.sh:19`); `cd csi-spl-utl && ./run -a do_net_cert_expiry_check` (`net-cert-expiry-check.func.sh:56`) | Missing HSTS / `X-Content-Type-Options` / `Referrer-Policy` / CSP or `X-Frame-Options`, cert expiring within threshold, or broken/unauthorized WUI build | High | `fix` for newly deployed broken WUI headers/build via E7 `do_wui_rollback` (`dev` first, then `prd`); `report` for cert expiry |
| 23 | Cloud SQL exposure (`dev` and `prd`) | Cloud SQL (`040`) inventory, daily backup health, and IP/connector/SSL config | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_cloudsql` (`gcp-list-cloudsql.func.sh:15`); `cd csi-spl-utl && ENV=<dev\|prd> ./run -a do_cloud_sql_backup_verify` (`cloud-sql-backup-verify.func.sh:296`). Detailed `connectorEnforcement`/`sslMode`/`authorizedNetworks`/`databaseFlags` sub-check: `not checked: M3 (do_sec_cloudsql_lockdown) not built` (do not craft ad-hoc `CLOUDSDK_CONFIG` wrappers in the loop) | Missing/unexpected instance, failed daily backup, or (once M3 lands) non-empty `authorizedNetworks`, `connectorEnforcement != REQUIRED`, `sslMode != ENCRYPTED_ONLY`, or `log_statement=all` | Critical (exposure) / High (backup) | `report` today (`fix` for exposure drift gated on Table 2 row M3; `detach` L3 once M3 + M1 land) |
| 24 | Network & VM firewall (`dev` and `prd`) | GCP VPC firewall rules & satellite VM ingress | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_firewall_rules` (`gcp-list-firewall-rules.func.sh:15`); `cd csi-spl-iac && ./run -a do_satellite_verify` (`satellite-verify.func.sh:32`) | Any ingress rule wider than `tcp:22` from IAP (`35.235.240.0/20`) on satellite VPC, unexpected public IP on satellite VM, or stray `0.0.0.0/0` firewall rule | High (`Critical` if open DB/SSH port to `0.0.0.0/0`) | `report` |
| 25 | Secrets in git & repo controls | Tracked key material, distribution hygiene, commit-msg hygiene, pinned gcloud guard, and `master-no-force` ruleset | `cd csi-spl-iac && ./run -a do_check_dist_hygiene` (`check-dist-hygiene.func.sh:34`), `HYGIENE_MSG_RANGES=origin/master~20..origin/master ./run -a do_check_commit_msg_hygiene` (`check-commit-msg-hygiene.func.sh:22`), `bash csi-spl-iac/src/bash/tests/no-key-material-in-tree.tst.sh`, `bash csi-spl-iac/src/bash/tests/gcloud-account-pinned.tst.sh`, `cd csi-spl-iac && ./run -a do_spl_gh_master_ruleset` (`spl-gh-master-ruleset.func.sh:24`, `DRY_RUN=1`) | Any private key header / SA key field in tree, banned literal in tree or commit msg, unpinned `gcloud` call, or `master-no-force` ruleset disabled/drifted | Critical (key material) / High (hygiene, ruleset) | `fix` for drifted `master-no-force` ruleset (E12 `do_spl_gh_master_ruleset DRY_RUN=0`); `report` for code/commit hits (`detach` L5 if active live credential exposed) |
| 26 | Secrets in Cloud Logging (`dev` and `prd`) | Scan last 24 h Cloud Run / hub logs for leaked tokens, DSNs, or private key headers (labels + counts only, never raw log lines) | `not checked: M6 (do_sec_cloud_logs_scan) not built`. **Never** run `do_gcp_tail_logs` in this loop (raw log lines can pull unredacted secrets into the agent session before redaction) | Once M6 lands: any secret/token/DSN/PEM pattern emitted into Cloud Logging | Critical | `report` (`not checked: M6 not built` until M6 lands; once M6 lands, hit triggers E6 `do_hub_rollback` `dev` then `prd` or M1 `detach` per L4) |
| 27 | Secrets in Terraform & state | No key resources in `.tf`/`.tfvars`/`.tpl` or live tfstate (except documented owner exception `002-gcp-billing-sa`) | Code gate: `bash csi-spl-iac/src/bash/tests/no-keys-in-tf.tst.sh`; live state audit: `not checked: M7 (do_sec_tfstate_scan) not built` | Any `google_service_account_key`, `tls_private_key`, `random_password`, `google_sql_user` password, or PEM header outside `002-gcp-billing-sa` | High–Critical | `report` (owner-gated state removal + out-of-band rotation) |
| 28 | Box hygiene: open ports | Non-loopback container ports (`0.0.0.0`/`[::]`) & host TCP/UDP listeners | `cd csi-spl-orc && ./run -a do_spl_box_ports_loopback` (`spl-box-ports-loopback.func.sh:32`, `DRY_RUN=1` first); read-only `ss -Hltune` (and `do_spl_local_hub_ports_gate` [`spl-local-hub-ports-gate.func.sh:15`] where local hub runs) | Any container publishing local service ports (e.g. Postgres 5432, local hub/WUI) on `0.0.0.0`/`[::]`, or unexpected non-loopback listener | High | `fix` for compose container ports via E3 `do_spl_box_ports_loopback` (`DRY_RUN=0`, undo in `PORTS_LOOPBACK_UNDO`); `report` for non-compose/host listeners |
| 29 | Box hygiene: key & secret file modes (by rule) | Permissions and ACLs on GCP key dir and secret file classes across box homes, without reading or naming any key | `cd csi-spl-orc && DRY_RUN=1 ./run -a do_spl_gcp_secret_perms` (`spl-gcp-secret-perms.func.sh:26`, read-only preview — E1 prints index/role only so undo is not replayable by path) and `cd csi-spl-orc && ./run -a do_spl_secret_perms_world` (`spl-secret-perms-world.func.sh:24`, `DRY_RUN=1` first) | Any row reporting `change=yes` (group or world readable secret/key file, or broken ACL mask) | High | `fix` for E2 (`do_spl_secret_perms_world SECRET_PERMS_UNDO=<file> DRY_RUN=0`, replayable undo); `report` + `poll` for E1 (`do_spl_gcp_secret_perms`) until a mode-0600 undo file option is added |
| 30 | Box hygiene: OS baseline & packages | Sysctl hardening, `/proc` `hidepid`, gate-slot dir modes, seat checks, package drift, kernel reboot, systemd health | `cd csi-spl-utl && ./run -a do_box_os_daily_check` (`box-os-daily-check.func.sh:44`), `cd csi-spl-iac && ./run -a do_box_pkg_drift` (`box-pkg-drift.func.sh:121`), `cd csi-spl-utl && ./run -a do_os_reboot_required_check` (`reboot-required-check.func.sh:203`), `cd csi-spl-utl && DRY_RUN=1 ./run -a do_os_systemd_unit_check` (`systemd-unit-health.func.sh:183` — **keep `DRY_RUN=1`** so it stays read-only; `DRY_RUN=0` emits separate spool notes and updates the alert stamp) | `box-os DRIFT` or `ERROR`, unexpected installed packages, pending security kernel reboot, or failed systemd unit | Medium | `report` (preview with `do_box_os_apply DRY_RUN=1`; **always** ask owner GO per file via `poll` — never apply E11 unattended) |
| 31 | Box hygiene: `sudo` & dormant users | Sudoers syntax & unexpected grants, privileged group membership (`sudo`/`docker`/`spool-agents`) | Read-only `sudo -n visudo -c`, list `/etc/sudoers.d/` names + modes (must be `0440`, `root:root`), `getent group sudo docker spool-agents` (planned named action: `do_box_sudoers_audit`, Table 2 row M8); dry-run preview only for a suspected dormant user: `DORMANT_USER=<user> DRY_RUN=1 ./run -a do_spl_dormant_user_revoke` (`spl-dormant-user-revoke.func.sh:35`) | Failed `visudo -c`, loose `/etc/sudoers.d/` file mode, unexpected `NOPASSWD:ALL` user, or dormant user retaining sudo/docker access | High | `report` (**always** ask owner GO via `poll` before running E10 `do_spl_dormant_user_revoke DRY_RUN=0` — never unattended) |
| 32 | Box & fleet integrity | Agent sender-impersonation audit & box-operator bindings | `cd csi-spl-orc && DRY_RUN=1 ./run -a do_spl_sender_audit` (`spl-sender-audit.func.sh:35`); `cd csi-spl-orc && ENV=<dev\|prd> TENANT_ID=t1 ./run -a do_spl_box_operator_list` (`spl-box-operator-list.func.sh:12`) | Spoofed `--from` message, unjudgeable audit lines, missing audit journal, or unauthorized box-operator binding | High (`Critical` if active impersonation) | `report` + escalate immediately to orchestrator (`poll` owner for E8 `do_spl_box_cordon` / E9 `do_spl_box_operator_revoke` — never unattended on judgment) |

## 2.3 Auto-fix procedure (tier: fix)

Run an unattended auto-fix **only** when all six conditions hold:
1. The finding matches an unattended `fix` row in Table 1 AND one of the six unattended-approved `EXISTS` actions in Table 2 (**E2**, **E3**, **E4**, **E6**, **E7**, **E12**). Owner-GO / poll-only actions (**E1**, **E5**, **E8**, **E9**, **E10**, **E11**, **E13**) never run unattended in this loop.
2. The UTC clock is earlier than `02:50Z`.
3. `DRY_RUN=1` ran cleanly and its printed plan changes **only** the expected target(s).
4. For any cloud environment fix (`dev` and `prd`), **`dev` runs first** (`DRY_RUN=1` -> `DRY_RUN=0` -> verify PASS on `dev`) before running `prd` (`DRY_RUN=1` -> `DRY_RUN=0` -> verify PASS on `prd`).
5. The exact undo artifact or printed undo command is captured (e.g. `SECRET_PERMS_UNDO`, `PORTS_LOOPBACK_UNDO`, prior release tag/version id, saved ruleset JSON, or printed `gcloud` command) before `DRY_RUN=0` executes.
6. No credential, key path, or secret value is printed at any step.

After every `DRY_RUN=0` fix:
- Re-run the corresponding read-only check to prove the finding is now `PASS`.
- Record the fix in the nightly report table: `check # | env/box | action & flags | before -> after proof | exact undo command`.
- If `dev` fails verification after a fix, **stop** immediately, run the undo on `dev` if needed, do **not** touch `prd`, and escalate as a `blocker`.

## 2.4 Emergency Internet detach procedure (tier: detach)

### Listed leak signs (the ONLY triggers for `detach`)

Trigger `detach` **only** when empirical verification (command output + live re-check, never a single timeout or tool error) confirms at least one of these six active/imminent data-leak conditions:

| sign id | verified leak sign | verification proof required before detach |
|---|---|---|
| **L1** | **Live tenant isolation (RLS) broken:** in live `dev` or `prd` Postgres, the exact Table 1 row 13 `tenant_id` table query returns any row with `relrowsecurity = f` or `relforcerowsecurity = f`, OR the exact `pg_roles` query for `cnf env.hub.db_user` (`spool_hub_rt`) returns `rolsuper = t` or `rolbypassrls = t`. | Exact output of both row 13 `do_spl_db_query` statements, confirmed identically on **two consecutive reads** (or once M5 `do_sec_rls_live_audit` lands, two consecutive exit-3 runs). |
| **L2** | **Private tenant storage publicly exposed:** `do_gcp_audit_wsdoc_buckets` or `do_gcp_audit_iam` reports `allUsers` or `allAuthenticatedUsers` on any `052` workspace docs bucket or `050` files bucket, OR `do_spl_public_dataset_customer_check` confirms live customer data in the public dataset bucket. | Re-read bucket IAM policy via `do_gcp_audit_wsdoc_buckets` / `do_gcp_audit_iam` confirming `allUsers`/`allAuthenticatedUsers` binding, or `do_spl_public_dataset_customer_check` non-zero finding. |
| **L3** | **Cloud SQL directly exposed to the Internet (gated on M3):** live `040` Cloud SQL audit (`M3`, `do_sec_cloudsql_lockdown DRY_RUN=1`) reports a non-empty `authorizedNetworks` (e.g. `0.0.0.0/0`) combined with `connectorEnforcement != REQUIRED` or `sslMode != ENCRYPTED_ONLY`. | Live `M3` dry-run output confirming the open IP/connector/SSL config (not triggerable before M3 lands). |
| **L4** | **Active KMS/secret compromise:** `do_spl_vendor_key_grant_check` reports an unknown/external principal holding `057` KMS decrypt or pepper access AND `do_gcp_report_sa_usage` / audit logs confirm active reads by that principal; OR (once M6 lands) `do_sec_cloud_logs_scan` reports active secret/DSN/token leakage into Cloud Logging that persists after `do_hub_rollback`. | Live `do_spl_vendor_key_grant_check` `FINDING` + audit read evidence, or repeated `M6` exit-3 hits after rollback. |
| **L5** | **Verified active production credential leaked publicly:** `do_sec_trufflehog` (`--only-verified`) or `do_sec_scan` (`SEC_SCAN=secrets`) confirms an active, unrevoked production hub/DB/KMS credential committed to the public repository or published in a live asset. | Scanner exit code + commit sha + secret type (never print secret value) + confirmation via `do_spl_secret_age_report` that the secret version is still `ENABLED`. |
| **L6** | **Confirmed hostile takeover of live Cloud Run or WUI:** `do_check_hub_deploy` / `do_spl_probe_wui_host` detects an unapproved container image or tampered WUI bundle serving `prd` (digest/commit not on `origin/master`) that `do_hub_rollback` / `do_wui_rollback` (`dev` first, then `prd`) fails to replace or that reappears immediately. | Live image digest / `build.json` sha not on `origin/master` + failed or reverted rollback proof. |

### Detach execution sequence

1. **Today (before Table 2 row M1 `do_sec_detach_internet` lands and passes tests):**
   - **Do NOT run ad-hoc GCP mutations and do NOT attempt detach.**
   - If a recent bad hub or WUI release is the root cause AND `dev` can roll back first, run `do_hub_rollback` / `do_wui_rollback` (`DRY_RUN=1` -> `DRY_RUN=0`, **`dev` first, then `prd`** — note both actions refuse `prd`-first without `ENV_ORDER_OVERRIDE=<owner msg id>`).
   - Immediately send a `blocker` to the orchestrator AND the current dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`) naming the sign id (`L1`–`L6`), exact verified evidence, affected env (`dev`/`prd`), and requesting immediate owner action (detach or `ENV_ORDER_OVERRIDE=<owner msg id>`).
2. **Once Table 2 row M1 (`do_sec_detach_internet` / `do_sec_reconnect_internet`) exists and is tested on `origin/master`:**
   - Run `cd csi-spl-iac && ENV=<env> DETACH_REASON="<sign id>: <one-line proof>" DETACH_EVIDENCE="<cmd/sha>" ./run -a do_sec_detach_internet` (`DRY_RUN=1` first).
   - Env-order rule for M1: `detach` may target `ENV=prd` directly when a listed `L1`–`L6` leak is empirically verified live on `prd` (detaching an actively leaking production service never waits on `dev`); `reconnect` enforces `dev` before `prd` unless `ENV_ORDER_OVERRIDE=<owner msg id>` is set.
   - If the dry-run plan is clean, execute `DRY_RUN=0` (must finish and post by `03:00Z` hard cap):
     - saves pre-detach state (Cloud Run `030` ingress + `allUsers` invoker binding, `031` ingress if present, Firebase Hosting `019` live version id) to a mode-0600 state file;
     - sets Cloud Run `030` (and `031`) ingress to `internal` and removes `allUsers` from `roles/run.invoker`;
     - disables Firebase Hosting `019` live channel (`SITE_DISABLE` release; site itself is preserved, never deleted);
     - verifies both public endpoints refuse traffic.
   - **Post at once** (no later than `03:00Z`) in the topic AND to the orchestrator and dispatch lease holder:
     - bold header `**DETACHED FROM INTERNET (<env>) at <UTC>**`;
     - leak sign (`L1`–`L6`) and empirical evidence (never any secret value);
     - verification proof that public hub and WUI endpoints no longer serve;
     - the **one exact reconnect command**:
       `cd csi-spl-iac && ENV=<env> DETACH_STATE=<state-file> DRY_RUN=0 ./run -a do_sec_reconnect_internet`
     - a `poll` form asking the owner whether to keep detached pending fix or reconnect after verification.

## 2.5 Report format and follow-up

Post ONE structured nightly report before `03:00Z` with:

1. **Opening state line in bold:** `**Clean (0 findings)**`, `**Findings reported (no fixes applied)**`, `**Fixed and verified (<n> fix(es))**`, or `**DETACHED FROM INTERNET (<env>)**`.
2. **Run header:** UTC start/end timestamps, `origin/master` sha, `dev` and `prd` served versions, box/worktree, and lease holders.
3. **Summary table (every check from Table 1):**
   `# | area | check | env/scope | state (PASS / FINDING / FIXED / DETACHED / NOT CHECKED) | severity | evidence (command, sha/run id, n, UTC) | undo / next step`
4. **Changes applied table** (when any `fix` or `detach` ran):
   `check # | env/box | action | DRY_RUN=1 plan ok | before -> after proof | exact undo / reconnect command`
5. **`checked:` and `not checked:` lines** naming every item verified and every item skipped (with reason, e.g. `02:50Z` cutoff or `not checked: M<n> not built`).
6. **Owner decisions (`poll` form):** Any finding needing an owner decision (key rotation, secret-alert triage, Terraform apply, IAM binding removal / E5, box cordon / E8–E9, dormant user revoke / E10, box OS apply / E11, E1 perms without undo file, public dataset takedown / E13, `ENV_ORDER_OVERRIDE`, or reconnect after detach) MUST be posed as a `poll` form with the recommended option first — never prose options or a bare "shall I proceed?".

---

# 3. Fix and detach action inventory and build backlog (Table 2)

## 3.1 Existing vs missing fix and detach actions

Every `fix`, `detach`, and automated audit step referenced by this prompt was checked with `git grep` across `csi-spl-iac/src/bash/run/`, `csi-spl-orc/src/bash/run/`, and `csi-spl-utl/src/bash/run/` on `origin/master` (`355a035565`).

| id | loop authority | step needed by prompt | exists today? | action & exact `file:line` | test file | dry run | undo / reconnect |
|---|---|---|---|---|---|---|---|
| **E1** | `report -> poll` (no path-replayable undo) | Tighten GCP key dir file & ACL modes (by rule, never prints paths/keys) | **EXISTS** | `do_spl_gcp_secret_perms` — `csi-spl-orc/src/bash/run/spl-gcp-secret-perms.func.sh:26` | `csi-spl-orc/src/bash/tests/spl-gcp-secret-perms.tst.sh` | `DRY_RUN=1` default | Output masks paths by index/role (`:16-18`), so undo is NOT replayable from output; manual `chmod`/`setfacl` by box owner (keep `report -> poll` until a mode-0600 `GCP_PERMS_UNDO` option is added) |
| **E2** | **`fix` (unattended)** | Close world/group-open secret files across box homes (by rule, never prints paths/keys) | **EXISTS** | `do_spl_secret_perms_world` — `csi-spl-orc/src/bash/run/spl-secret-perms-world.func.sh:24` | `csi-spl-orc/src/bash/tests/spl-secret-perms-world.tst.sh` | `DRY_RUN=1` default | Replay mode-0600 `SECRET_PERMS_UNDO` file (`<mode> <path>`) written by action |
| **E3** | **`fix` (unattended)** | Move non-loopback compose container ports (`0.0.0.0`/`[::]`) to `127.0.0.1` | **EXISTS** | `do_spl_box_ports_loopback` — `csi-spl-orc/src/bash/run/spl-box-ports-loopback.func.sh:32` | `csi-spl-orc/src/bash/tests/spl-box-ports-loopback.tst.sh` | `DRY_RUN=1` default | Manual CLI undo (no `./run` undo action): restore saved compose file from `PORTS_LOOPBACK_UNDO` dir + `docker compose -p <proj> -f <file> up -d --no-deps --no-build <svc>` |
| **E4** | **`fix` (unattended, `dev` then `prd`)** | Disable older unpinned enabled Secret Manager versions (`MULTI`) | **EXISTS** | `do_spl_secret_version_disable_old` — `csi-spl-iac/src/bash/run/spl-secret-version-disable-old.func.sh:24` | `csi-spl-iac/src/bash/tests/spl-secret-version-disable-old.tst.sh` | `DRY_RUN=1` default | Manual CLI undo printed by action (`:98`, no `./run` undo action): `gcloud secrets versions enable <n> --secret=<id> --project=<proj> --account=<sa>` |
| **E5** | `report -> poll` (IAM mutation; `CLAUDE.md`) | Drop unconditional `roles/editor` from default Compute SA after 0-usage proof | **EXISTS** | `do_spl_compute_sa_editor_drop` — `csi-spl-iac/src/bash/run/spl-compute-sa-editor-drop.func.sh:26` | `csi-spl-iac/src/bash/tests/spl-compute-sa-editor-drop.tst.sh` | `DRY_RUN=1` default | Manual CLI undo printed by action (`:58`, no `./run` undo action): `gcloud projects add-iam-policy-binding <proj> --member=serviceAccount:<sa> --role=roles/editor --condition=None --account=<sa>` |
| **E6** | **`fix` (unattended, `dev` then `prd`)** | Roll back Cloud Run hub (`030`) to previous known-good release | **EXISTS** | `do_hub_rollback` — `csi-spl-orc/src/bash/run/hub-rollback.func.sh:38` | `csi-spl-orc/src/bash/tests/rollback.tst.sh` | `DRY_RUN=1` default (refuses `prd`-first without `ENV_ORDER_OVERRIDE`) | Action undo: `ENV=<env> TO=<prior v-tag/revision> DRY_RUN=0 ./run -a do_hub_rollback` |
| **E7** | **`fix` (unattended, `dev` then `prd`)** | Roll back WUI Firebase Hosting (`019`) to previous known-good version | **EXISTS** | `do_wui_rollback` — `csi-spl-orc/src/bash/run/wui-rollback.func.sh:37` | `csi-spl-orc/src/bash/tests/rollback.tst.sh` | `DRY_RUN=1` default (refuses `prd`-first without `ENV_ORDER_OVERRIDE`) | Action undo: `ENV=<env> TO=<prior Firebase version id> DRY_RUN=0 ./run -a do_wui_rollback` |
| **E8** | `report -> poll` (orchestrator/owner call) | Cordon a compromised/anomalous fleet box (stop new lane placements) | **EXISTS** | `do_spl_box_cordon` — `csi-spl-orc/src/bash/run/spl-box-cordon.func.sh:27` | `csi-spl-orc/src/bash/tests/spl-box-cordon.tst.sh` | `DRY_RUN=1` default | Action undo: `BOX=<box> CORDON_CMD=off DRY_RUN=0 ./run -a do_spl_box_cordon` |
| **E9** | `report -> poll` (orchestrator/owner call) | Revoke a compromised box-operator binding | **EXISTS** | `do_spl_box_operator_revoke` — `csi-spl-orc/src/bash/run/spl-box-operator-revoke.func.sh:16` | `csi-spl-orc/src/bash/tests/box-operator.tst.sh` | `DRY_RUN=1` default | Action undo: `do_spl_box_operator_grant` (`csi-spl-orc/src/bash/run/spl-box-operator-grant.func.sh:26`) |
| **E10** | `report -> poll` (owner GO per user) | Revoke a confirmed dormant local user's sudoers grant & supplementary groups | **EXISTS** | `do_spl_dormant_user_revoke` — `csi-spl-orc/src/bash/run/spl-dormant-user-revoke.func.sh:35` | `csi-spl-orc/src/bash/tests/spl-dormant-user-revoke.tst.sh` | `DRY_RUN=1` default | Restore backed-up sudoers file (`0440`) + replay `groups.undo` from `DORMANT_UNDO` |
| **E11** | `report -> poll` (owner GO per file) | Re-apply drifted box OS baseline file (`sysctl`, `file-modes.tsv`, etc.) | **EXISTS** | `do_box_os_apply` — `csi-spl-iac/src/bash/run/box-os-apply.func.sh:220` | `csi-spl-iac/src/bash/tests/box-os.tst.sh` | `DRY_RUN=1` default | Restore backup from `/var/lib/csi-spl/box-os/backup/<ts>/` and reload sysctl/service |
| **E12** | **`fix` (unattended)** | Restore GitHub `master-no-force` branch protection ruleset | **EXISTS** | `do_spl_gh_master_ruleset` — `csi-spl-iac/src/bash/run/spl-gh-master-ruleset.func.sh:24` | `csi-spl-iac/src/bash/tests/spl-gh-master-ruleset.tst.sh` | `DRY_RUN=1` default | Manual CLI undo (no `./run` undo action): restore previous ruleset JSON (saved before apply) via `gh api -X PUT repos/<owner>/<repo>/rulesets/<id>` |
| **E13** | `report -> poll` (owner GO; deletes GCS objects) | Take down a leaked public dataset artifact | **EXISTS** | `do_spl_public_dataset_takedown` — `csi-spl-orc/src/bash/run/spl-public-dataset-takedown.func.sh:34` | `csi-spl-orc/src/bash/tests/public-dataset-takedown.tst.sh` | `DRY_RUN=1` default; refuses without `TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG` | Action undo: re-publish verified snapshot via `do_spl_public_dataset_publish` (a downloaded copy cannot be recalled) |
| **M1** | **`detach`** (gated until built) | **Emergency Internet detach + single-action reconnect for hub (`030`/`031`) and WUI (`019`)** | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_detach_internet` & `do_sec_reconnect_internet` (`csi-spl-iac/src/bash/run/sec-detach-internet.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-detach-internet.tst.sh` | `DRY_RUN=1` default (reads live ingress/IAM/Firebase version; prints exact plan & state path; zero writes) | Action undo: `ENV=<env> DETACH_STATE=<state.json> DRY_RUN=0 ./run -a do_sec_reconnect_internet` (enforces `dev` before `prd` unless `ENV_ORDER_OVERRIDE=<owner msg id>`) |
| **M2** | `fix` / `detach` (gated until built) | Lock down a publicly exposed private GCS bucket (`050`/`052`): remove `allUsers`/`allAuthenticatedUsers`, enforce UBLA + PAP | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_bucket_lockdown` (`csi-spl-iac/src/bash/run/sec-bucket-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-bucket-lockdown.tst.sh` | `DRY_RUN=1` default (prints offending bindings & `gcloud storage` commands; zero writes) | Action undo: `ENV=<env> BUCKET=<name> LOCKDOWN_STATE=<state.json> LOCKDOWN_CMD=restore DRY_RUN=0 ./run -a do_sec_bucket_lockdown` (requires `ALLOW_PUBLIC_RESTORE=1` to re-add public members) |
| **M3** | `fix` (gated until built) | Audit & lock down Cloud SQL (`040`) exposure drift: check/clear stray `authorizedNetworks`, enforce `connectorEnforcement=REQUIRED` and `sslMode=ENCRYPTED_ONLY` | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_cloudsql_lockdown` (`csi-spl-iac/src/bash/run/sec-cloudsql-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-cloudsql-lockdown.tst.sh` | `DRY_RUN=1` default (prints current vs target IP/connector/SSL JSON & patch command; zero writes) | Action undo: `ENV=<env> SQL_LOCKDOWN_STATE=<state.json> SQL_LOCKDOWN_CMD=restore DRY_RUN=0 ./run -a do_sec_cloudsql_lockdown` |
| **M4** | `fix` (gated until built) | Audit & lock down `031-cloud-run-pdf` invoker IAM: remove any `roles/run.invoker` member other than hub runtime SA | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_pdf_invoker_lockdown` (`csi-spl-iac/src/bash/run/sec-pdf-invoker-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-pdf-invoker-lockdown.tst.sh` | `DRY_RUN=1` default (lists unexpected `run.invoker` members & removal commands; zero writes) | Action undo: `PDF_LOCKDOWN_CMD=restore PDF_LOCKDOWN_STATE=<state.json> DRY_RUN=0 ./run -a do_sec_pdf_invoker_lockdown` |
| **M5** | `report` (feeds L1) | Live DB RLS & runtime-role audit (`dev` & `prd`) without ad-hoc SQL | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_rls_live_audit` (`csi-spl-orc/src/bash/run/sec-rls-live-audit.func.sh`) | Proposed: `csi-spl-orc/src/bash/tests/sec-rls-live-audit.tst.sh` | Always read-only (`BEGIN TRANSACTION READ ONLY ... ROLLBACK` via `do_spl_db_query`) | N/A (read-only audit; exit 3 on leak sign **L1**) |
| **M6** | `report` (feeds L4) | Redacting secret-pattern scan over last 24 h Cloud Logging (`dev` & `prd`) | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_cloud_logs_scan` (`csi-spl-iac/src/bash/run/sec-cloud-logs-scan.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-cloud-logs-scan.tst.sh` | Always read-only (in-memory scan; prints pattern label + count only, never secret text) | N/A (read-only audit; hit triggers E6 `do_hub_rollback` or M1) |
| **M7** | `report` | Read-only live Terraform state secret scan (`dev` & `prd`, allowing only `002-gcp-billing-sa` exception) | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_tfstate_scan` (`csi-spl-iac/src/bash/run/sec-tfstate-scan.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-tfstate-scan.tst.sh` | Always read-only (streams state in mode-0700 tmpdir, scrubbed on `trap EXIT`; prints resource address + rule only) | N/A (read-only audit; remediation is owner-gated state removal + rotation) |
| **M8** | `report` | Read-only box `sudoers` & privileged-group drift audit | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_box_sudoers_audit` (`csi-spl-utl/src/bash/run/box-sudoers-audit.func.sh`) | Proposed: `csi-spl-utl/src/bash/tests/box-sudoers-audit.tst.sh` | Always read-only (`visudo -c`, `/etc/sudoers.d/` modes, `sudo`/`docker`/`spool-agents` membership vs baseline) | N/A (read-only audit; confirmed dormant user escalated to owner for E10) |
| **M9** | `report` | Aggregated `master` CI security workflow + GitHub alert status report | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_ci_status_report` (`csi-spl-iac/src/bash/run/sec-ci-status-report.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-ci-status-report.tst.sh` | Always read-only (`gh run list` on `15`, `48`, `60`–`68`, `70`, `85` + open alert counts; never prints secret text) | N/A (read-only audit; exit 3 on red/stale workflow or open critical alert) |

## 3.2 Build-lane rows for missing actions

Each missing row (`M1`–`M9`) is an independent, small build lane under `csi-spl-iac`, `csi-spl-orc`, or `csi-spl-utl` that lands with its hermetic test and red control in the same commit (`CLAUDE.md`, `developer-guide.md` §2.4.5 and §2.12.1):

1. **Row M1 (P1 — prerequisite for `detach` tier): `do_sec_detach_internet` + `do_sec_reconnect_internet`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-detach-internet.func.sh`
   - **What it does:** Pinned per-env SA in throwaway `CLOUDSDK_CONFIG`. Reads and saves pre-detach state (Cloud Run `030` `ingress` + `roles/run.invoker` `allUsers`, `031` PDF `ingress`, Firebase Hosting `019` current live version id) to a mode-0600 JSON file; switches Cloud Run `030` (and `031`) to `--ingress=internal`, removes `allUsers` invoker binding, posts a `SITE_DISABLE` release to Firebase Hosting `019` `channels/live` (preserving the site, respecting `prevent_destroy = true`), and probes both public endpoints to prove they refuse traffic. **Env-order rule:** `do_sec_detach_internet` allows `ENV=prd` directly on a verified `L1`–`L6` live `prd` leak (never waits on `dev` while `prd` is actively leaking); `do_sec_reconnect_internet` enforces `dev` before `prd` unless `ENV_ORDER_OVERRIDE=<owner msg id>` is set, restores the exact saved state, and probes `/healthz`, `build.json`, and `do_sec_headers`.
   - **Test (with red controls):** `csi-spl-iac/src/bash/tests/sec-detach-internet.tst.sh` — stubbed `gcloud` + local HTTP mock for Firebase Hosting REST API; proves: (a) refuses `DRY_RUN=0` without `DETACH_REASON` matching `L1`–`L6`, (b) `DRY_RUN=1` emits zero mutating calls, (c) pre-detach state JSON is written mode `0600` before any mutation, (d) detach fails closed if state save fails, (e) reconnect restores exact saved ingress, invoker, and Firebase version id and refuses `prd`-first reconnect without `ENV_ORDER_OVERRIDE`.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** `ENV=<env> DETACH_STATE=<state.json> DRY_RUN=0 ./run -a do_sec_reconnect_internet`.

2. **Row M2 (P1): `do_sec_bucket_lockdown`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-bucket-lockdown.func.sh`
   - **What it does:** Removes `allUsers` and `allAuthenticatedUsers` IAM bindings and enforces `uniform_bucket_level_access` + `public_access_prevention=enforced` on a private `050`/`052` GCS bucket (refusing `053`/`054` public buckets unless explicitly forced), saving prior bindings to mode-0600 undo JSON first.
   - **Test:** `csi-spl-iac/src/bash/tests/sec-bucket-lockdown.tst.sh` — stubbed `gcloud storage`; red controls for planted `allUsers` binding, refused public-bucket target, and dry-run zero-write guarantee.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** `LOCKDOWN_CMD=restore LOCKDOWN_STATE=<state.json> DRY_RUN=0`.

3. **Row M3 (P2): `do_sec_cloudsql_lockdown`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-cloudsql-lockdown.func.sh`
   - **What it does:** Audits `040` Cloud SQL IP/connector/SSL/flags config via pinned per-env SA; exits `3` on drift in `DRY_RUN=1`. On `DRY_RUN=0`, saves current IP config JSON, clears stray `authorizedNetworks`, and patches `connectorEnforcement=REQUIRED` + `sslMode=ENCRYPTED_ONLY` (`dev` before `prd`).
   - **Test:** `csi-spl-iac/src/bash/tests/sec-cloudsql-lockdown.tst.sh` — stubbed `gcloud sql`; red control plants `0.0.0.0/0` network and verifies dry-run plan (exit 3) + apply + restore.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** `SQL_LOCKDOWN_CMD=restore SQL_LOCKDOWN_STATE=<state.json> DRY_RUN=0`.

4. **Row M4 (P2): `do_sec_pdf_invoker_lockdown`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-pdf-invoker-lockdown.func.sh`
   - **What it does:** Reads `031-cloud-run-pdf` IAM policy via pinned per-env SA (exits `3` on unexpected invoker in `DRY_RUN=1`) and removes any `roles/run.invoker` member other than `cnf hub.runtime_sa_account_id`, saving removed members to mode-0600 undo JSON first (`dev` before `prd`).
   - **Test:** `csi-spl-iac/src/bash/tests/sec-pdf-invoker-lockdown.tst.sh` — stubbed `gcloud run`; red control plants `allUsers` alongside hub runtime SA and verifies only `allUsers` is removed and restore re-applies saved state.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** `PDF_LOCKDOWN_CMD=restore PDF_LOCKDOWN_STATE=<state.json> DRY_RUN=0 ./run -a do_sec_pdf_invoker_lockdown`.

5. **Row M5 (P1 — feeds leak sign L1): `do_sec_rls_live_audit`**
   - **Module & file:** `csi-spl-orc/src/bash/run/sec-rls-live-audit.func.sh`
   - **What it does:** Runs the exact `tenant_id` table query (`rls_test.go:119-122`) and `pg_roles` query for `cnf env.hub.db_user` (`spool_hub_rt`, `all.env.yaml:794`) via `do_spl_db_query` on `dev` or `prd`, verifies `relrowsecurity = true`, `relforcerowsecurity = true`, >=1 policy per tenant table, and `rolsuper = false` + `rolbypassrls = false`. Exits `3` with `FINDING` lines on breach.
   - **Test:** `csi-spl-orc/src/bash/tests/sec-rls-live-audit.tst.sh` — stubbed `do_spl_db_query` with planted `relrowsecurity=f` tenant table and planted `rolbypassrls=t` role (both must exit `3`), non-tenant table without RLS (must pass `0`), plus clean pass (`0`).
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

6. **Row M6 (P2): `do_sec_cloud_logs_scan`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-cloud-logs-scan.func.sh`
   - **What it does:** Reads recent Cloud Logging inside a throwaway `CLOUDSDK_CONFIG` as per-env SA and scans in memory for secret/token/DSN/PEM patterns, printing `<timestamp> <service> <revision> <label> count=<n>` only — never printing raw log lines or matched text. Exits `3` on hit.
   - **Test:** `csi-spl-iac/src/bash/tests/sec-cloud-logs-scan.tst.sh` — synthetic secret fixtures; asserts exit `3`, asserts label printed, and asserts the raw synthetic secret string does NOT appear anywhere in stdout/stderr.
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

7. **Row M7 (P2): `do_sec_tfstate_scan`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-tfstate-scan.func.sh`
   - **What it does:** Streams live GCS tfstate objects per env into a mode-0700 temp dir (scrubbed on `trap EXIT`) as the per-env SA and flags forbidden secret resources/fields (`google_service_account_key`, `tls_private_key`, `random_password`, `google_sql_user` password, PEM headers), honoring ONLY the documented `002-gcp-billing-sa` exception. Prints `<step> <address> <rule>` only, never values.
   - **Test:** `csi-spl-iac/src/bash/tests/sec-tfstate-scan.tst.sh` — fixture state JSONs proving red control on planted key outside `002-gcp-billing-sa`, red control on non-billing key inside `002`, pass on documented billing exception, and zero secret values in output.
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

8. **Row M8 (P3): `do_box_sudoers_audit`**
   - **Module & file:** `csi-spl-utl/src/bash/run/box-sudoers-audit.func.sh`
   - **What it does:** Read-only check of `visudo -c`, `/etc/sudoers.d/` modes (`0440`, `root:root`), and privileged group membership (`sudo`, `wheel`, `docker`, `spool-agents`) against box-class expectations.
   - **Test:** `csi-spl-utl/src/bash/tests/box-sudoers-audit.tst.sh` — fake `ETC_ROOT` fixture with planted world-readable sudoers file and unexpected `NOPASSWD:ALL` user (exits `3`), plus clean pass (`0`).
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

9. **Row M9 (P3): `do_sec_ci_status_report`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-ci-status-report.func.sh`
   - **What it does:** Queries `gh run list` on `master` for workflows `15`, `48`, `60`–`68`, `70`, `85` plus open GitHub Dependabot/code-scanning/secret-scanning alert counts (metadata only), prints one Markdown table, and exits `3` on red/stale (>7 d) workflow or open critical/high alert.
   - **Test:** `csi-spl-iac/src/bash/tests/sec-ci-status-report.tst.sh` — stubbed `gh` CLI; red controls for failed `62_gosec.yml` and open secret-scanning alert.
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

---

# 4. Lessons learnt and standing rules

## 4.1 Reporting, proof, and tables

- **Truth first:** Verify every claim empirically (run the action, read the exit code, check `origin/master` and live `dev`/`prd`) before posting it. What you did not run goes under `not checked:`.
- **Negative controls prove a scanner worked:** Every `do_sec_*` action runs a planted negative control before scanning. A tool error or missing binary is a `FAIL` (not verified), never a `PASS`.
- **A finding that asks another lane to act carries three fields:** the version/config it ran under, the tree/sha it ran on, and `n` (rule `30-cross-lane-findings`).
- **A wrong claim gets a `CORRECTION` post** citing `msg:<uuid>` of the earlier post; never edit or erase silently.

## 4.2 Environment order, dry runs, and reversibility

- **`dev` always equals or leads `prd`:** Every `fix` is proven on `dev` first, then repeated on `prd`. Never run a `prd` fix while `dev` failed or has pending drift.
- **No action without `DRY_RUN=1` first:** Even tested actions can hit unexpected live drift; inspecting the dry-run plan before `DRY_RUN=0` is mandatory.
- **Every change carries its undo in the same post:** If you cannot capture a concrete, verifiable undo before running `DRY_RUN=0`, do not apply the change — report it to the owner instead.

## 4.3 Credentials, secrets, and data boundaries

- **Never read, print, or name any key path or secret value:** Use metadata-only actions (`do_spl_secret_age_report`, `do_spl_secrets_check`) and rule-based mode checkers (`do_spl_gcp_secret_perms DRY_RUN=1`, `do_spl_secret_perms_world`) that report by index/role/class only. Never invoke `do_spl_secret_unused_list`, `do_spl_secret_scan_alert_triage`, or `do_gcp_tail_logs` from this loop.
- **Public repo hygiene:** Never paste customer names, personal names, box names, literal hostnames, or workspace-private content into public repository commits or public logs (`do_check_dist_hygiene`, `do_check_commit_msg_hygiene`).
- **Data rule:** Only `claude` or `grok` seats run this prompt; never delegate live secret/IAM/audit telemetry to `agy` or `qwen`.

## 4.4 Polls, owner escalation, and UTC times

- **Owner input is always a `poll` form:** Any decision waiting on the owner (Terraform apply, IAM removal / E5, key rotation, secret-alert triage, box cordon / E8–E9, dormant user revoke / E10, box OS apply / E11, E1 perms, public dataset takedown / E13, `ENV_ORDER_OVERRIDE`, or reconnect after detach) is posed as a `poll` form with the recommended option first (`csi-spl-doc/doc/help/how-to-post.md` section 7).
- **Times are always in UTC (`Z`):** e.g. `2026-12-10T01:14:22Z` or `02:45Z`. Bare local clock times without a zone are refused.
- **Route escalations to the active lease holders:** Send blockers/anomalies `--to orchestrator` and owner-facing alerts to the current dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`).

---

# 5. Security and ops action capabilities

All actions below exist on `origin/master` (`355a035565`) and are run as `./run -a <action>` from their sub-project directory (mutating actions default to `DRY_RUN=1`). Actions excluded from this loop by Guardrail 4 or window limits (`do_gcp_tail_logs`, `do_spl_secret_unused_list`, `do_spl_secret_scan_alert_triage`, `do_check_weekly_full_scan`) are intentionally omitted here.

## 5.1 Code, dependency, and CI scanners (`csi-spl-iac`)

- `do_sec_scan`: Dependency, container-image, IaC, OSV, and full-history secret scans (`SEC_SCAN=go|wui|secrets|images|iac|osv|all`) with planted negative controls (`sec-scan.func.sh:466`).
- `do_sec_semgrep`: Semgrep SAST over hub Go + WUI TS against `.semgrep-baseline.txt` (`sec-semgrep.func.sh:38`).
- `do_sec_gosec`: Gosec HIGH-severity Go SAST against `.gosec-baseline.txt` (`sec-gosec.func.sh:105`).
- `do_sec_trufflehog`: TruffleHog `--only-verified` secret scan (`sec-trufflehog.func.sh:102`).
- `do_sec_shellcheck`: ShellCheck ERROR-level bash static analysis (`sec-shellcheck.func.sh:56`).
- `do_sec_checkov`: Checkov Terraform IaC scan against `.checkov.baseline` (`sec-checkov.func.sh:45`).
- `do_sec_eslint`: ESLint security lint over WUI plain JS against `.eslint-security-baseline.txt` (`sec-eslint.func.sh:91`).
- `do_sec_hadolint`: Hadolint Dockerfile lint (`sec-hadolint.func.sh:48`).
- `do_sec_actionlint`: Actionlint GitHub workflow lint (`sec-actionlint.func.sh:67`).
- `do_sec_headers`: Read-only live security-headers check (HSTS, `X-Content-Type-Options`, `Referrer-Policy`, CSP/`X-Frame-Options`) against `dev` or `prd` (`sec-headers.func.sh:113`).
- `do_check_dist_hygiene` / `do_check_commit_msg_hygiene`: Public distribution banned-literal sweep over tracked files and commit messages (`check-dist-hygiene.func.sh:34`, `check-commit-msg-hygiene.func.sh:22`).
- `do_check_baseline_growth`: Verifies every security baseline addition carries a tracked ticket id (`check-baseline-growth.func.sh:38`).
- `do_spl_gh_master_ruleset`: Inspects or restores GitHub `master-no-force` branch protection ruleset (`spl-gh-master-ruleset.func.sh:24`).

## 5.2 Cloud IAM, secrets, and storage (`csi-spl-iac` / `csi-spl-orc`)

- `do_gcp_audit_iam`: Read-only IAM dump + baseline diff for project, SAs, secrets, `050` bucket, `028` registry, and `030` Cloud Run (`csi-spl-iac`, `gcp-audit-iam.func.sh:25`).
- `do_gcp_audit_wsdoc_buckets`: Read-only audit of per-workspace `052` GCS docs buckets for uniform access, PAP enforced, public exposure, and unauthorized members (`csi-spl-iac`, `gcp-audit-wsdoc-buckets.func.sh:32`).
- `do_spl_vendor_key_grant_check`: Daily read-only proof that only the hub runtime SA can access `057` vendor-key KMS and pepper (`csi-spl-iac`, `spl-vendor-key-grant-check.func.sh:27`).
- `do_spl_secret_age_report`: Read-only metadata report of Secret Manager enabled versions (`EMPTY`/`MULTI`/`OVER`) and user-managed SA key ages (`OVER`/`NO-EXPIRY`) (`csi-spl-iac`, `spl-secret-age-report.func.sh:26`).
- `do_spl_secret_version_disable_old`: Disables older unpinned enabled Secret Manager versions, keeping newest enabled; prints exact enable undo (`csi-spl-iac`, `spl-secret-version-disable-old.func.sh:24`).
- `do_spl_compute_sa_editor_drop`: Dry-run preview in loop (`DRY_RUN=1`); drops unconditional `roles/editor` from default Compute SA only on owner GO (`csi-spl-iac`, `spl-compute-sa-editor-drop.func.sh:26`).
- `do_gcp_report_sa_usage`: Read-only Cloud Audit Log + IAM Recommender usage report for a service account (`csi-spl-iac`, `gcp-report-sa-usage.func.sh:30`).
- `do_spl_secrets_check`: Read-only check that every Secret Manager slot referenced by `030` has an enabled version (`csi-spl-orc`, `spl-secrets-check.func.sh:28`).

## 5.3 Hub, WUI, Cloud SQL, and rollback (`csi-spl-orc` / `csi-spl-iac` / `csi-spl-utl`)

- `do_check_hub_deploy` / `do_check_deploy_lag` / `do_check_env_order`: Read-only deployed image, served commit, and `dev`-leads-`prd` verification (`csi-spl-orc`, `check-hub-deploy.func.sh:37`, `check-deploy-lag.func.sh:73`, `check-env-order.func.sh:50`).
- `do_spl_lb_absent_check`: Read-only proof that no stray GCP load balancer exists in an env (`csi-spl-orc`, `spl-lb-absent-check.func.sh:18`).
- `do_spl_probe_hub_host` / `do_spl_probe_wui_host`: Read-only DNS, TLS cert, and HTTP probes of public hub and WUI hosts (`csi-spl-orc`, `spl-probe-hub-host.func.sh:22`, `spl-probe-wui-host.func.sh:19`).
- `do_spl_db_query`: Single-statement read-only SQL against `dev` or `prd` hub Postgres (`BEGIN TRANSACTION READ ONLY ... ROLLBACK`) via Cloud SQL proxy (`csi-spl-orc`, `spl-db-query.func.sh:21`).
- `do_spl_public_dataset_customer_check` / `do_spl_public_dataset_takedown`: Customer-leak check and owner-GO takedown (`TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG`) of public dataset exports (`csi-spl-orc`, `spl-public-dataset-customer-check.func.sh:16`, `spl-public-dataset-takedown.func.sh:34`).
- `do_hub_rollback` / `do_wui_rollback`: Reversible rollback of Cloud Run hub (`030`) or Firebase Hosting WUI (`019`) to a prior known-good version, `dev` before `prd` (`csi-spl-orc`, `hub-rollback.func.sh:38`, `wui-rollback.func.sh:37`).
- `do_gcp_list_service_accounts` / `do_gcp_list_cloudsql` / `do_gcp_list_firewall_rules` / `do_satellite_verify`: Read-only GCP inventory and satellite ingress check (`csi-spl-iac`, `gcp-list-service-accounts.func.sh:17`, `gcp-list-cloudsql.func.sh:15`, `gcp-list-firewall-rules.func.sh:15`, `satellite-verify.func.sh:32`).
- `do_net_cert_expiry_check` / `do_cloud_sql_backup_verify`: Public HTTPS certificate expiry and daily Cloud SQL backup checks (`csi-spl-utl`, `net-cert-expiry-check.func.sh:56`, `cloud-sql-backup-verify.func.sh:296`).

## 5.4 Box hygiene and hardening (`csi-spl-orc` / `csi-spl-iac` / `csi-spl-utl`)

- `do_spl_gcp_secret_perms` (`DRY_RUN=1` preview only in loop) / `do_spl_secret_perms_world` (`fix` with `SECRET_PERMS_UNDO`): Rule-based secret/key file permission & ACL checks without printing paths or content (`csi-spl-orc`, `spl-gcp-secret-perms.func.sh:26`, `spl-secret-perms-world.func.sh:24`).
- `do_spl_box_ports_loopback` / `do_spl_local_hub_ports_gate`: Detects and rebinds non-loopback compose container ports to `127.0.0.1`, and verifies local hub listeners (`csi-spl-orc`, `spl-box-ports-loopback.func.sh:32`, `spl-local-hub-ports-gate.func.sh:15`).
- `do_spl_dormant_user_revoke`: Dry-run preview only in loop; revokes a dormant local user's sudoers grant + supplementary groups only on owner GO (`csi-spl-orc`, `spl-dormant-user-revoke.func.sh:35`).
- `do_spl_sender_audit`: Read-only (`DRY_RUN=1`) detection of spoofed `--from` agent sends from the local sender-audit journal (`csi-spl-orc`, `spl-sender-audit.func.sh:35`).
- `do_spl_box_cordon` / `do_spl_box_operator_list` / `do_spl_box_operator_revoke`: Audits box-operator bindings (`list` read-only; `cordon` and `revoke` on owner/orchestrator call only) (`csi-spl-orc`, `spl-box-cordon.func.sh:27`, `spl-box-operator-list.func.sh:12`, `spl-box-operator-revoke.func.sh:16`).
- `do_box_os_daily_check` / `do_box_os_drift` / `do_box_os_apply` / `do_box_pkg_drift`: Daily box OS baseline and package drift checks (`do_box_os_apply` on owner GO per file only) (`csi-spl-utl`, `box-os-daily-check.func.sh:44`; `csi-spl-iac`, `box-os-drift.func.sh:144`, `box-os-apply.func.sh:220`, `box-pkg-drift.func.sh:121`).
- `do_os_reboot_required_check` / `do_os_systemd_unit_check` (keep `DRY_RUN=1` in loop): Kernel/library reboot and systemd unit health checks (`csi-spl-utl`, `reboot-required-check.func.sh:203`, `systemd-unit-health.func.sh:183`).
