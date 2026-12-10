# 1. Prerequisites: when to use this prompt

## 1.1 Who runs this prompt

Use this prompt:
- on the daily topic loop scheduled at `01:00Z` (UTC) to audit both the `csi-spl` codebase (`origin/master`) and the live cloud and box setup (`dev` and `prd`);
- only as a seat cleared under the fleet data rule (`claude` or `grok` seat; never `agy` or `qwen`, because cloud audits and box checks touch operational telemetry and IAM metadata) and placed on a box that has the per-environment GCP service account identities configured;
- only by running named, tested `./run` actions (or the explicit read-only commands listed in Table 1). Never run ad-hoc mutating `gcloud`, `psql`, `terraform`, or Firebase API commands.

## 1.2 Execution window and stop rule (01:00Z to 03:00Z)

- **Window:** `01:00Z` to `03:00Z` UTC, daily.
- **Pacing:** run fast read-only checks first (CI status, live exposure, RLS live check, IAM, secret metadata, box hygiene), then apply any qualifying `fix` actions (`dev` first, then `prd`), then run heavier local suites only while time remains.
- **Hard stop at `03:00Z`:**
  - Do **not** start any new check or any mutating action after `02:50Z`.
  - Never leave a half-applied fix or an unverified rollback. Finish and verify the active step, post the nightly report (with every skipped check listed under `not checked:`), and stop by `03:00Z`.
  - The only exception to the `02:50Z` cutoff is completing an already-triggered `detach` and posting the detach alert + reconnect command.

## 1.3 Checks before you start

Check before you begin the checklist:
1. Fetch the latest trunk read-only (`git fetch origin master`) and record the exact `origin/master` commit sha and UTC start time (`date -u +%Y-%m-%dT%H:%M:%SZ`).
2. Confirm the current dispatch and orchestrator lease holders (`cd csi-spl-orc && LEASE_CMD=show ./run -a do_spl_dispatch_lease`) so any escalation, blocker, or detach alert reaches the active lease holder immediately.
3. Confirm `dev` and `prd` deployment status (`cd csi-spl-orc && ENV=dev ./run -a do_check_deploy_lag` and `ENV=prd ./run -a do_check_deploy_lag`) and environment order (`cd csi-spl-orc && ./run -a do_check_env_order`).
4. Confirm you are working inside your own clean lane worktree (never mutate the shared main checkout).

## 1.4 Non-negotiable guardrails

Every rule below overrides any check or finding in this document:

1. **`dev` before `prd`:** Every `fix` runs and is proven green on `dev` first, then repeated on `prd` from the same commit and procedure (`CLAUDE.md`, `fleet-rules-index.md` section 2). Never mutate `prd` while `dev` is failing or unverified. Exception: an active, empirically verified data leak occurring **live in `prd`** under Section 2.4 may trigger an immediate `prd` `detach` (once the detach action exists and is tested) while notifying the owner at once.
2. **`DRY_RUN=1` first, always:** Before executing any mutating `./run` action with `DRY_RUN=0`, run the exact same command with `DRY_RUN=1` (the default), inspect its plan output, and verify it targets only the intended resource(s).
3. **Never delete data:** Never drop or truncate database tables or rows, never delete GCS objects or buckets, never delete a Firebase Hosting site (Terraform `prevent_destroy = true`), never delete Cloud SQL instances or backups, and never destroy Terraform state.
4. **Never rotate, read, or print a key or secret:** Never read, print, or name any credential or key file path or content; never run `gcloud secrets versions access`; never run `do_gcp_sa_key_rotate` or `do_spl_secret_rotate` automatically in the nightly loop; never print DSNs, tokens, cookies, or secret payloads. Key age and secret version checks are metadata-only.
5. **Service accounts only, pinned per environment:** Every GCP call uses the per-environment project service account via `do_gcp_pin_account` inside a throwaway `CLOUDSDK_CONFIG` (`--account` on every call). Never fall back to the owner account or write to the shared gcloud config.
6. **Terraform runs only in `tf-runner`, never ad hoc on the host:** Never run `terraform apply` from this nightly loop. Infrastructure drift that requires a Terraform apply is reported to the owner with a `poll` form for explicit approval.
7. **Existing, tested actions only:** This prompt may call **only** named `./run` actions that exist on `origin/master` and have passing tests (Table 2, status `EXISTS`). Any step marked `MISSING` in Table 2 is strictly `report`-only (or immediate owner escalation for `detach`) until its build-lane row lands and passes CI.
8. **Detach only on listed active leak signs:** Never detach on a timeout, transient 5xx, single probe flake, or scanner tool error. Detach requires empirical verification of at least one leak sign in Section 2.4.
9. **Every change posted with its undo:** Immediately after any `fix` or `detach` runs with `DRY_RUN=0`, post in the topic (and notify the orchestrator) with: what changed, exact command run, before/after verification proof, and the exact tested undo/reconnect command.
10. **Stop at `03:00Z`:** Respect the `01:00Z`–`03:00Z` UTC window (Section 1.2).

---

# 2. The nightly security check

## 2.1 Three-tier response model

Every check in Table 1 maps to one of three response tiers:

| tier | when it applies | what the agent does |
|---|---|---|
| **report** | Always (every check produces a row in the nightly report, PASS or FINDING). Used alone for code/CVE/IAM-policy/key-age/Terraform findings that need a code PR, secret rotation, or owner decision. | Record exact evidence (command, sha, env, UTC timestamp, `n`), open or update the tracked issue/blocker via the orchestrator, and ask any owner decision as a `poll` form. Mutates nothing. |
| **fix** | Only for the bounded, reversible runtime/config drifts explicitly listed as `fix` in Table 1 AND backed by an `EXISTS` tested action in Table 2. | Run `DRY_RUN=1` first, verify the plan, apply to `dev` first (`DRY_RUN=0`), prove green on `dev`, repeat on `prd` (where applicable), and post the change + verification + exact undo command. |
| **detach** | **Emergency only:** verified active or imminent data leak matching one of the explicit leak signs in Section 2.4. | Take hub + WUI off the Internet using the one tested detach action (`do_sec_detach_internet`, Table 2 row M1 — until landed, escalate immediately to owner + orchestrator with zero ad-hoc writes), verify public endpoints are unreachable, and post at once with the single reconnect command. |

## 2.2 Master security checklist (Table 1)

Every path and line number below was verified on `origin/master` (`355a035565`). Where a `fix` or `detach` action is not yet built (`Table 2: MISSING`), the column marks `report (fix/detach gated on Table 2 row M<n>)` so the loop never runs an unbuilt or ad-hoc command.

| # | area | what | how (exact named `./run` action or read-only command) | what counts as a finding | severity | tier |
|---|---|---|---|---|---|---|
| 1 | CI scanners (`master`) | Semgrep SAST (Go + WUI TS, OWASP) | `gh run list --workflow=61_semgrep.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local spot-check: `cd csi-spl-iac && ./run -a do_sec_semgrep` (`sec-semgrep.func.sh:38`) | Latest `master` run `failure`/`timed_out`, stale >7 d, or new finding above `.semgrep-baseline.txt` | High | `report` |
| 2 | CI scanners (`master`) | Gosec Go SAST (HIGH severity) | `gh run list --workflow=62_gosec.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && ./run -a do_sec_gosec` (`sec-gosec.func.sh:105`) | Latest `master` run failed, or new HIGH Go finding above `.gosec-baseline.txt` | High | `report` |
| 3 | CI scanners (`master`) | Gitleaks full git history secret scan | `gh run list --workflow=15_sec-deps-secrets.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && SEC_SCAN=secrets ./run -a do_sec_scan` (`sec-scan.func.sh:466`) | Any leak detected in git history or tool control failure (never print matched secret) | Critical | `report` (escalate immediately; `detach` if live production credential leaked per §2.4) |
| 4 | CI scanners (`master`) | TruffleHog verified-secret second opinion | `gh run list --workflow=64_trufflehog.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && ./run -a do_sec_trufflehog` (`sec-trufflehog.func.sh:102`) | Any verified secret finding (never print matched secret) | Critical | `report` (`detach` if live production credential verified active per §2.4) |
| 5 | CI scanners (`master`) | Trivy (hub base image + Terraform IaC misconfig) | `gh run list --workflow=70_supply-chain.yml --branch=master --limit=5 --json databaseId,conclusion,headSha,createdAt`; local: `cd csi-spl-iac && SEC_SCAN=images ./run -a do_sec_scan` and `SEC_SCAN=iac ./run -a do_sec_scan` (`sec-scan.func.sh:466`) | Un-triaged HIGH/CRITICAL image CVE or Terraform misconfiguration not in `.trivyignore.yaml` | High | `report` |
| 6 | CI scanners (`master`) | OSV-Scanner (Go + WUI lockfile CVEs) | `gh run list --workflow=70_supply-chain.yml --branch=master --limit=5`; local: `cd csi-spl-iac && SEC_SCAN=osv ./run -a do_sec_scan` (`sec-scan.func.sh:466`) | Any un-triaged vulnerability in Go or WUI lockfiles not in `osv-scanner.toml` | High | `report` |
| 7 | CI scanners (`master`) | ShellCheck (`iac`/`orc`/`cnf` bash, ERROR level) | `gh run list --workflow=67_shellcheck.yml --branch=master --limit=5`; local: `cd csi-spl-iac && ./run -a do_sec_shellcheck` (`sec-shellcheck.func.sh:56`) | Any ERROR-level shellcheck finding or failed control | Medium | `report` |
| 8 | CI scanners (`master`) | Supporting CI security gates (CodeQL 60, ESLint-sec 63, Checkov 65, Hadolint 66, DAST 68, Actionlint 85) + baseline growth | `gh run list --workflow=<wf> --branch=master --limit=3` for `60_codeql.yml`, `63_eslint-security.yml`, `65_iac-checkov.yml`, `66_hadolint.yml`, `68_dast.yml`, `85_actionlint.yml`; `cd csi-spl-iac && ./run -a do_check_baseline_growth` (`check-baseline-growth.func.sh:38`) | Any failed scanner workflow, missed weekly full scan (`do_check_weekly_full_scan`), or baseline growth without ticket id | Medium–High | `report` |
| 9 | Dependency CVEs | Go reachable vulnerabilities (`govulncheck`) | `cd csi-spl-iac && SEC_SCAN=go ./run -a do_sec_scan` (`sec-scan.func.sh:466`) + wf `15_sec-deps-secrets.yml` | Any reachable Go stdlib or module vulnerability (`govulncheck` exit 3) | High (Critical if remotely exploitable in hub) | `report` |
| 10 | Dependency CVEs | WUI dependency CVEs (`pnpm audit`) | `cd csi-spl-iac && SEC_SCAN=wui ./run -a do_sec_scan` (`sec-scan.func.sh:466`) + wf `15_sec-deps-secrets.yml` | Any moderate+ vulnerability in `csi-spl-wui` | Medium–High | `report` |
| 11 | Dependency & repo alerts | Open GitHub Dependabot, code-scanning, and secret-scanning alerts | Read-only: `gh api repos/csitea/csi-spl/dependabot/alerts?state=open --jq 'length'`, `gh api repos/csitea/csi-spl/code-scanning/alerts?state=open --jq 'length'`, `gh api repos/csitea/csi-spl/secret-scanning/alerts?state=open --jq '[.[] \| {number,secret_type,state}]'`; triage secret alerts via `cd csi-spl-iac && ALERT=<n> ./run -a do_spl_secret_scan_alert_triage` (`spl-secret-scan-alert-triage.func.sh:26`) | Any open Critical/High Dependabot or code-scanning alert, or any open secret-scanning alert | High–Critical | `report` |
| 12 | Tenant isolation (code) | RLS coverage, fail-closed policies, and cross-tenant Go tests on PostgreSQL | Check latest `10_ci-quality.yml` `hub-pg` job on `origin/master`; if stale or red, run `HUB_SUITE_PART=pg bash csi-spl-api/src/bash/tests/run-all-tests.sh` (covers `rls_test.go:117`, `rls_failclosed_test.go:252`, `crosstenant*_test.go`) | Any failing RLS or cross-tenant test (`TestRLSCoversEveryTenantTable`, `TestRLSControl`, `TestRLSPoliciesFailClosed`, `TestRLSHubRoleCannotLiftRLS`, `crosstenant*_test.go`) | Critical | `report` (block deploys; `fix` via `do_hub_rollback` if already deployed and causing regression; `detach` if live cross-tenant leak confirmed) |
| 13 | Tenant isolation (live DB) | Live PostgreSQL RLS enabled & forced on every tenant table; hub runtime role `NOBYPASSRLS` & non-superuser (`dev` and `prd`) | Read-only via `cd csi-spl-orc && ENV=<dev\|prd> SQL="SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind = 'r' ORDER BY 1" ./run -a do_spl_db_query` (`spl-db-query.func.sh:21`) and `SQL="SELECT rolname, rolsuper, rolbypassrls FROM pg_roles WHERE rolname NOT LIKE 'pg_%' ORDER BY 1"` (planned named action: `do_sec_rls_live_audit`, Table 2 row M5) | Any tenant table with `relrowsecurity = f` or `relforcerowsecurity = f`, missing RLS policy, or hub runtime role with `rolbypassrls = t` or `rolsuper = t` | Critical | `detach` (gated on Table 2 row M1; until M1 lands, escalate P1 immediately) |
| 14 | Tenant isolation (GCS) | Per-workspace docs buckets (`052`) isolation (`dev` and `prd`) | `cd csi-spl-iac && ENV=dev ./run -a do_gcp_audit_wsdoc_buckets` then `ENV=prd ./run -a do_gcp_audit_wsdoc_buckets` (`gcp-audit-wsdoc-buckets.func.sh:32`) | Any `FINDING`: `public` (`allUsers`/`allAuthenticatedUsers`), unexpected `member`, `not-uniform`, `not-enforced`, `unreadable`, `no-bucket`, or `on-050` | High (`Critical` if `public` or unauthorized external `member`) | `report` for `no-bucket`/`on-050`; `fix` + `detach` if `public` (gated on Table 2 rows M2 and M1) |
| 15 | Tenant isolation (public export) | Public dataset customer-leak check (`prd`) | `cd csi-spl-orc && ENV=prd ./run -a do_spl_public_dataset_customer_check` (`spl-public-dataset-customer-check.func.sh:16`) | Any customer host/identifier detected in public dataset gate or check failure | Critical | `report` + immediate owner escalation (takedown via `do_spl_public_dataset_takedown` requires owner msg id; `detach` if live customer data exposed) |
| 16 | IAM (`dev` and `prd`) | Full project, SA, secret, bucket (`050`), registry (`028`), and Cloud Run (`030`) IAM policy audit | `cd csi-spl-iac && ENV=dev ./run -a do_gcp_audit_iam` then `ENV=prd ./run -a do_gcp_audit_iam` (`gcp-audit-iam.func.sh:25`, pass `IAM_BASELINE=<prior.json>` when present) | Any `UNOWNED` binding, unexpected `user:` or `deleted:` principal, `allUsers`/`allAuthenticatedUsers` on private resources, `{"error":"unreadable"}`, or unexpected diff vs baseline | High (`Critical` if private secret/bucket/project granted to `allUsers` or unknown principal) | `report` (`detach` if unauthorized external principal has live access to tenant data/secrets per §2.4) |
| 17 | IAM (`dev` and `prd`) | Service accounts inventory & default Compute SA `roles/editor` check | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_service_accounts` (`gcp-list-service-accounts.func.sh:17`); `ENV=<dev\|prd> ./run -a do_spl_compute_sa_editor_drop` (`spl-compute-sa-editor-drop.func.sh:26`, `DRY_RUN=1` first) | Unexpected SA created, or default Compute SA holds unconditional `roles/editor` with 0 measured usage | High | `fix` for unused default Compute SA `roles/editor` (`do_spl_compute_sa_editor_drop`, dev first then prd); `report` for unknown SA |
| 18 | IAM (`dev` and `prd`) | Vendor-key KMS (`057`) & fingerprint pepper IAM grants | wf `48_vendor-key-grant-check.yml` + `cd csi-spl-iac && ENV=dev ./run -a do_spl_vendor_key_grant_check` then `ENV=prd ./run -a do_spl_vendor_key_grant_check` (`spl-vendor-key-grant-check.func.sh:27`) | Output `FAIL` (any member other than hub runtime SA on 057 KMS key/ring/pepper, project-level `roles/cloudkms.*` other than viewer, or project-level `roles/secretmanager.admin/secretAccessor`) | Critical | `report` (`detach` if unknown/external principal holds KMS decrypt or secretAccessor on `prd` per §2.4) |
| 19 | IAM & secret metadata (`dev` and `prd`) | Secret Manager enabled versions, slot readiness, unused creds, and user-managed SA key age (metadata only) | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_spl_secret_age_report` (`spl-secret-age-report.func.sh:26`), `ENV=<dev\|prd> ./run -a do_spl_secret_unused_list` (`spl-secret-unused-list.func.sh:42`), `cd csi-spl-orc && ENV=<dev\|prd> ./run -a do_spl_secrets_check` (`spl-secrets-check.func.sh:28`) | `OVER` (age exceeds cnf max), `NO-EXPIRY` user-managed SA key, `EMPTY` required slot, or `MULTI` (older enabled Secret Manager version not pinned by hub) | Medium (`High` if `OVER` or `EMPTY`) | `fix` ONLY for unpinned `MULTI` older Secret Manager versions via `do_spl_secret_version_disable_old` (`dev` first, then `prd`); `report` for `OVER` / `NO-EXPIRY` / unused (never rotate keys automatically) |
| 20 | IAM audit logs (`dev` and `prd`) | Service account audit-log anomaly spot-check (when IAM drift or incident suspected, or weekly) | `cd csi-spl-iac && ENV=<dev\|prd> SA_USAGE_DAYS=1 ./run -a do_gcp_report_sa_usage` (`gcp-report-sa-usage.func.sh:30`) | Unexpected caller class, disabled audit config, or unapproved mutating method call | Medium–High | `report` |
| 21 | Cloud Run exposure (`dev` and `prd`) | Hub (`030`) & PDF renderer (`031`) deploy parity, no load balancer, ingress, and invoker IAM | `cd csi-spl-orc && ENV=<dev\|prd> ./run -a do_check_hub_deploy` (`check-hub-deploy.func.sh:37`), `ENV=<dev\|prd> ./run -a do_spl_lb_absent_check` (`spl-lb-absent-check.func.sh:18`), `HOST=<api_fqdn from cnf> ./run -a do_spl_probe_hub_host` (`spl-probe-hub-host.func.sh:22`); read-only `031` PDF IAM check (`gcloud run services get-iam-policy` pinned via `do_gcp_pin_account` for no `allUsers`/`allAuthenticatedUsers`) | Unintended LB resource, unexpected Cloud Run image/revision, broken TLS/probe, or `031-cloud-run-pdf` granting `allUsers`/`allAuthenticatedUsers` `roles/run.invoker` | High (`Critical` if `031` public or unauthorized image serving `prd`) | `fix` for bad recent hub release via `do_hub_rollback` (`dev` then `prd`); `fix` for `031` public invoker gated on Table 2 row M4 (`report` until landed) |
| 22 | WUI hosting exposure (`dev` and `prd`) | Firebase Hosting (`019`) security headers, CSP, TLS certs, and public probes | `cd csi-spl-iac && ENV=dev ./run -a do_sec_headers` then `ENV=prd ./run -a do_sec_headers` (`sec-headers.func.sh:113`); `cd csi-spl-orc && HOST=<wui_fqdn from cnf> ./run -a do_spl_probe_wui_host` (`spl-probe-wui-host.func.sh:19`); `cd csi-spl-utl && ./run -a do_net_cert_expiry_check` (`net-cert-expiry-check.func.sh:56`) | Missing HSTS / `X-Content-Type-Options` / `Referrer-Policy` / CSP or `X-Frame-Options`, cert expiring within threshold, or broken/unauthorized WUI build | High | `fix` for newly deployed broken WUI headers/build via `do_wui_rollback` (`dev` first, then `prd`); `report` for cert expiry |
| 23 | Cloud SQL exposure (`dev` and `prd`) | Cloud SQL (`040`) connector enforcement, SSL mode, zero authorized networks, and daily backup health | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_cloudsql` (`gcp-list-cloudsql.func.sh:15`); read-only `gcloud sql instances describe` (pinned SA: check `settings.connectorEnforcement`, `settings.ipConfiguration.sslMode`, `settings.ipConfiguration.authorizedNetworks`, `settings.databaseFlags`); `cd csi-spl-utl && ENV=<dev\|prd> ./run -a do_cloud_sql_backup_verify` (`cloud-sql-backup-verify.func.sh:296`) | Non-empty `authorizedNetworks` (especially `0.0.0.0/0`), `connectorEnforcement != REQUIRED`, `sslMode != ENCRYPTED_ONLY`, `log_statement=all` enabled, or failed daily backup | Critical (exposure) / High (backup) | `fix` for exposure drift gated on Table 2 row M3 (`report` + P1 alert until landed; `detach` if DB directly exposed with active breach signs) |
| 24 | Network & VM firewall (`dev` and `prd`) | GCP VPC firewall rules & satellite VM ingress | `cd csi-spl-iac && ENV=<dev\|prd> ./run -a do_gcp_list_firewall_rules` (`gcp-list-firewall-rules.func.sh:15`); `cd csi-spl-iac && ./run -a do_satellite_verify` (`satellite-verify.func.sh:32`) | Any ingress rule wider than `tcp:22` from IAP (`35.235.240.0/20`) on satellite VPC, unexpected public IP on satellite VM, or stray `0.0.0.0/0` firewall rule | High (`Critical` if open DB/SSH port to `0.0.0.0/0`) | `report` |
| 25 | Secrets in git & repo controls | Tracked key material, distribution hygiene, commit-msg hygiene, pinned gcloud guard, and `master-no-force` ruleset | `cd csi-spl-iac && ./run -a do_check_dist_hygiene` (`check-dist-hygiene.func.sh:34`), `HYGIENE_MSG_RANGES=origin/master~20..origin/master ./run -a do_check_commit_msg_hygiene` (`check-commit-msg-hygiene.func.sh:22`), `bash csi-spl-iac/src/bash/tests/no-key-material-in-tree.tst.sh`, `bash csi-spl-iac/src/bash/tests/gcloud-account-pinned.tst.sh`, `cd csi-spl-iac && ./run -a do_spl_gh_master_ruleset` (`spl-gh-master-ruleset.func.sh:24`, `DRY_RUN=1`) | Any private key header / SA key field in tree, banned literal in tree or commit msg, unpinned `gcloud` call, or `master-no-force` ruleset disabled/drifted | Critical (key material) / High (hygiene, ruleset) | `fix` for drifted `master-no-force` ruleset (`do_spl_gh_master_ruleset DRY_RUN=0`); `report` for code/commit hits (`detach` if active live credential exposed per §2.4) |
| 26 | Secrets in Cloud Logging (`dev` and `prd`) | Scan last 24 h Cloud Run / hub logs for leaked tokens, DSNs, or private key headers (counts & labels only, never print values) | Read-only `cd csi-spl-iac && ENV=<dev\|prd> LINES=200 FRESHNESS=24h ./run -a do_gcp_tail_logs` (`gcp-tail-logs.func.sh:26`) piped to a redacting pattern counter (planned named action: `do_sec_cloud_logs_scan`, Table 2 row M6) | Any secret/token/DSN/PEM pattern emitted into Cloud Logging | Critical | `fix` (roll back offending hub revision via `do_hub_rollback`, `dev` then `prd`) + `report` for out-of-band rotation; `detach` if live customer secrets actively leaking |
| 27 | Secrets in Terraform & state | No key resources in `.tf`/`.tfvars`/`.tpl` or live tfstate (except documented owner exception `002-gcp-billing-sa`) | Code gate: `bash csi-spl-iac/src/bash/tests/no-keys-in-tf.tst.sh`; live state audit: planned named action `do_sec_tfstate_scan` (Table 2 row M7) | Any `google_service_account_key`, `tls_private_key`, `random_password`, `google_sql_user` password, or PEM header outside `002-gcp-billing-sa` | High–Critical | `report` (owner-gated state removal + out-of-band rotation) |
| 28 | Box hygiene: open ports | Non-loopback container ports (`0.0.0.0`/`[::]`) & host TCP/UDP listeners | `cd csi-spl-orc && ./run -a do_spl_box_ports_loopback` (`spl-box-ports-loopback.func.sh:32`, `DRY_RUN=1` first); read-only `ss -Hltune` (and `do_spl_local_hub_ports_gate` [`spl-local-hub-ports-gate.func.sh:15`] where local hub runs) | Any container publishing local service ports (e.g. Postgres 5432, local hub/WUI) on `0.0.0.0`/`[::]`, or unexpected non-loopback listener | High | `fix` for compose container ports via `do_spl_box_ports_loopback` (`DRY_RUN=0`, undo in `PORTS_LOOPBACK_UNDO`); `report` for non-compose/host listeners |
| 29 | Box hygiene: key & secret file modes (by rule) | Permissions and ACLs on GCP key dir and secret file classes across box homes, without reading or naming any key | `cd csi-spl-orc && ./run -a do_spl_gcp_secret_perms` (`spl-gcp-secret-perms.func.sh:26`, `DRY_RUN=1` first) and `cd csi-spl-orc && ./run -a do_spl_secret_perms_world` (`spl-secret-perms-world.func.sh:24`, `DRY_RUN=1` first) | Any row reporting `change=yes` (group or world readable secret/key file, or broken ACL mask) | High | `fix` via `do_spl_gcp_secret_perms DRY_RUN=0` and `do_spl_secret_perms_world SECRET_PERMS_UNDO=<file> DRY_RUN=0` (reported by index/role/class only, never path or content) |
| 30 | Box hygiene: OS baseline & packages | Sysctl hardening, `/proc` `hidepid`, gate-slot dir modes, seat checks, package drift, kernel reboot, systemd health | `cd csi-spl-utl && ./run -a do_box_os_daily_check` (`box-os-daily-check.func.sh:44`), `cd csi-spl-iac && ./run -a do_box_pkg_drift` (`box-pkg-drift.func.sh:121`), `cd csi-spl-utl && ./run -a do_os_reboot_required_check` (`reboot-required-check.func.sh:203`), `cd csi-spl-utl && ./run -a do_os_systemd_unit_check` (`systemd-unit-health.func.sh:183`) | `box-os DRIFT` or `ERROR`, unexpected installed packages, pending security kernel reboot, or failed systemd unit | Medium | `report` (preview fix with `do_box_os_apply DRY_RUN=1`; apply only owner-preapproved files, else ask owner GO via `poll`) |
| 31 | Box hygiene: `sudo` & dormant users | Sudoers syntax & unexpected grants, privileged group membership (`sudo`/`docker`/`spool-agents`) | Read-only `sudo -n visudo -c`, list `/etc/sudoers.d/` names + modes (must be `0440`, `root:root`), `getent group sudo docker spool-agents` (planned named action: `do_box_sudoers_audit`, Table 2 row M8); for a confirmed dormant user: `DORMANT_USER=<user> ./run -a do_spl_dormant_user_revoke` (`spl-dormant-user-revoke.func.sh:35`, `DRY_RUN=1`) | Failed `visudo -c`, loose `/etc/sudoers.d/` file mode, unexpected `NOPASSWD:ALL` user, or dormant user retaining sudo/docker access | High | `report` (ask owner GO via `poll` before running `do_spl_dormant_user_revoke DRY_RUN=0`, unless the user was pre-approved for revocation) |
| 32 | Box & fleet integrity | Agent sender-impersonation audit & box-operator bindings | `cd csi-spl-orc && ./run -a do_spl_sender_audit` (`spl-sender-audit.func.sh:35`, `DRY_RUN=1`); `cd csi-spl-orc && ENV=<dev\|prd> TENANT_ID=t1 ./run -a do_spl_box_operator_list` (`spl-box-operator-list.func.sh:12`) | Spoofed `--from` message, unjudgeable audit lines, missing audit journal, or unauthorized box-operator binding | High (`Critical` if active impersonation or rogue box) | `fix` to contain a rogue/compromised box (`do_spl_box_cordon` + `do_spl_box_operator_revoke`, `dev` then `prd`); `report` + escalate to orchestrator |

## 2.3 Auto-fix procedure (tier: fix)

Run an auto-fix **only** when all six conditions hold:
1. The finding matches a `fix` row in Table 1.
2. The action has status `EXISTS` in Table 2 (exists on `origin/master` and has a passing test).
3. The UTC clock is earlier than `02:50Z`.
4. `DRY_RUN=1` ran cleanly and its printed plan changes **only** the expected target(s).
5. For any cloud environment fix (`dev` and `prd`), **`dev` runs first** (`DRY_RUN=1` -> `DRY_RUN=0` -> verify PASS on `dev`) before running `prd` (`DRY_RUN=1` -> `DRY_RUN=0` -> verify PASS on `prd`).
6. The undo path is captured (e.g. `SECRET_PERMS_UNDO`, `PORTS_LOOPBACK_UNDO`, prior release tag/version id, or printed `undo:` command) before `DRY_RUN=0` executes.

After every `DRY_RUN=0` fix:
- Re-run the corresponding read-only check to prove the finding is now `PASS`.
- Record the fix in the nightly report table: `check # | env/box | action & flags | before -> after proof | exact undo command`.
- If `dev` fails verification after a fix, **stop** immediately, run the undo on `dev` if needed, do **not** touch `prd`, and escalate as a `blocker`.

## 2.4 Emergency Internet detach procedure (tier: detach)

### Listed leak signs (the ONLY triggers for `detach`)

Trigger `detach` **only** when empirical verification (command output + live re-check, never a single timeout or tool error) confirms at least one of these six active/imminent data-leak conditions:

| sign id | verified leak sign | verification proof required before detach |
|---|---|---|
| **L1** | **Live tenant isolation (RLS) broken:** any tenant table in live `dev` or `prd` Postgres has `relrowsecurity = false` or `relforcerowsecurity = false`, or the hub runtime DB role has `rolbypassrls = true` or `rolsuper = true`, or a cross-tenant read succeeded in live logs/probe. | Live `do_spl_db_query` output (two consecutive reads) showing the disabled table/role, or confirmed cross-tenant response log. |
| **L2** | **Private tenant storage publicly exposed:** `do_gcp_audit_wsdoc_buckets` or `do_gcp_audit_iam` reports `allUsers` or `allAuthenticatedUsers` on any `052` workspace docs bucket or `050` files bucket, OR `do_spl_public_dataset_customer_check` confirms live customer data in the public dataset bucket. | Re-read bucket IAM policy confirming `allUsers`/`allAuthenticatedUsers` binding or live public object URL check. |
| **L3** | **Cloud SQL directly exposed to the Internet:** live `040` Cloud SQL instance has a non-empty `authorizedNetworks` (e.g. `0.0.0.0/0`) combined with `connectorEnforcement != REQUIRED` or `sslMode != ENCRYPTED_ONLY`, or unauthorized external DB logins in Cloud Audit Logs. | Live `gcloud sql instances describe` JSON (pinned SA) confirming the open config. |
| **L4** | **Active exfiltration or unauthenticated hub/KMS/secret access:** `do_spl_vendor_key_grant_check` reports an unknown/external principal holding `057` KMS decrypt or pepper access with active audit-log reads, OR live hub logs show active secret/DSN/token leakage into responses or public logs that `do_hub_rollback` cannot stop within 2 minutes. | Live `do_spl_vendor_key_grant_check` `FINDING` + audit log proof, or repeated live secret-leak hits after rollback attempt. |
| **L5** | **Verified active production credential leaked publicly:** `do_sec_trufflehog` (`--only-verified`) or `do_sec_scan` (`SEC_SCAN=secrets`) confirms an active, unrevoked production hub/DB/KMS credential committed to the public repository or published in a live asset. | Scanner exit code + commit sha + secret type (never print secret value) + confirmation via `do_spl_secret_age_report` that the credential is still enabled. |
| **L6** | **Confirmed hostile takeover of live Cloud Run or WUI:** `do_check_hub_deploy` / `do_spl_probe_wui_host` detects an unapproved container image or tampered WUI bundle serving `prd` that `do_hub_rollback` / `do_wui_rollback` fails to replace or that reappears immediately. | Live image digest / `build.json` sha not on `origin/master` + failed or reverted rollback proof. |

### Detach execution sequence

1. **Today (before Table 2 row M1 `do_sec_detach_internet` lands and passes tests):**
   - **Do NOT run ad-hoc GCP mutations.**
   - If a rollback (`do_hub_rollback` / `do_wui_rollback`) or box containment (`do_spl_box_cordon` / `do_spl_box_operator_revoke`) can stop the leak using an existing tested action, run `DRY_RUN=1` -> `DRY_RUN=0` immediately.
   - Immediately send a `blocker` to the orchestrator and the current dispatch lease holder naming the sign id (`L1`–`L6`), exact verified evidence, affected env (`dev`/`prd`), and requesting immediate owner action to detach.
2. **Once Table 2 row M1 (`do_sec_detach_internet` / `do_sec_reconnect_internet`) exists and is tested on `origin/master`:**
   - Run `cd csi-spl-iac && ENV=<env> DETACH_REASON="<sign id>: <one-line proof>" DETACH_EVIDENCE="<cmd/sha>" ./run -a do_sec_detach_internet` (`DRY_RUN=1` first).
   - If the plan is clean, execute `DRY_RUN=0`:
     - saves pre-detach state (Cloud Run `030` ingress + `allUsers` invoker binding, `031` ingress if present, Firebase Hosting `019` live version id) to a mode-0600 state file;
     - sets Cloud Run `030` ingress to `internal` and removes `allUsers` from `roles/run.invoker`;
     - disables Firebase Hosting `019` live channel (`SITE_DISABLE` release; site itself is preserved, never deleted);
     - verifies both public endpoints refuse traffic.
   - **Post at once** in the topic AND to the orchestrator and dispatch lease holder:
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
5. **`checked:` and `not checked:` lines** naming every item verified and every item skipped (with reason, e.g. `02:50Z` cutoff or `Table 2 row M<n> not built yet`).
6. **Owner decisions (`poll` form):** Any finding needing an owner decision (key rotation, Terraform apply, IAM binding removal, dormant user revoke, or reconnect after detach) MUST be posed as a `poll` form with the recommended option first — never prose options or a bare "shall I proceed?".

---

# 3. Fix and detach action inventory and build backlog (Table 2)

## 3.1 Existing vs missing fix and detach actions

Every `fix`, `detach`, and automated audit step referenced by this prompt was checked with `git grep` across `csi-spl-iac/src/bash/run/`, `csi-spl-orc/src/bash/run/`, and `csi-spl-utl/src/bash/run/` on `origin/master` (`355a035565`).

| id | tier | step needed by prompt | exists today? | action & exact `file:line` | test file | dry run | undo / reconnect |
|---|---|---|---|---|---|---|---|
| **E1** | `fix` | Tighten GCP key dir file & ACL modes (by rule, never prints paths/keys) | **EXISTS** | `do_spl_gcp_secret_perms` — `csi-spl-orc/src/bash/run/spl-gcp-secret-perms.func.sh:26` | `csi-spl-orc/src/bash/tests/spl-gcp-secret-perms.tst.sh` | `DRY_RUN=1` default | Restore recorded before-state mode & `getfacl` spec printed per row |
| **E2** | `fix` | Close world/group-open secret files across box homes (by rule, never prints paths/keys) | **EXISTS** | `do_spl_secret_perms_world` — `csi-spl-orc/src/bash/run/spl-secret-perms-world.func.sh:24` | `csi-spl-orc/src/bash/tests/spl-secret-perms-world.tst.sh` | `DRY_RUN=1` default | Replay mode-0600 `SECRET_PERMS_UNDO` file (`<mode> <path>`) |
| **E3** | `fix` | Move non-loopback compose container ports (`0.0.0.0`/`[::]`) to `127.0.0.1` | **EXISTS** | `do_spl_box_ports_loopback` — `csi-spl-orc/src/bash/run/spl-box-ports-loopback.func.sh:32` | `csi-spl-orc/src/bash/tests/spl-box-ports-loopback.tst.sh` | `DRY_RUN=1` default | Restore saved compose file from `PORTS_LOOPBACK_UNDO` + `docker compose up -d --no-deps --no-build <svc>` |
| **E4** | `fix` | Disable older unpinned enabled Secret Manager versions (`MULTI`) | **EXISTS** | `do_spl_secret_version_disable_old` — `csi-spl-iac/src/bash/run/spl-secret-version-disable-old.func.sh:24` | `csi-spl-iac/src/bash/tests/spl-secret-version-disable-old.tst.sh` | `DRY_RUN=1` default | `gcloud secrets versions enable <n> --secret=<id> --project=<proj> --account=<sa>` (printed by action) |
| **E5** | `fix` | Drop unconditional `roles/editor` from default Compute SA after 0-usage proof | **EXISTS** | `do_spl_compute_sa_editor_drop` — `csi-spl-iac/src/bash/run/spl-compute-sa-editor-drop.func.sh:26` | `csi-spl-iac/src/bash/tests/spl-compute-sa-editor-drop.tst.sh` | `DRY_RUN=1` default | `gcloud projects add-iam-policy-binding <proj> --member=serviceAccount:<sa> --role=roles/editor --condition=None --account=<sa>` (printed by action) |
| **E6** | `fix` | Roll back Cloud Run hub (`030`) to previous known-good release (`dev` then `prd`) | **EXISTS** | `do_hub_rollback` — `csi-spl-orc/src/bash/run/hub-rollback.func.sh:38` | `csi-spl-orc/src/bash/tests/rollback.tst.sh` | `DRY_RUN=1` default | `ENV=<env> TO=<prior v-tag/revision> DRY_RUN=0 ./run -a do_hub_rollback` |
| **E7** | `fix` | Roll back WUI Firebase Hosting (`019`) to previous known-good version (`dev` then `prd`) | **EXISTS** | `do_wui_rollback` — `csi-spl-orc/src/bash/run/wui-rollback.func.sh:37` | `csi-spl-orc/src/bash/tests/rollback.tst.sh` | `DRY_RUN=1` default | `ENV=<env> TO=<prior Firebase version id> DRY_RUN=0 ./run -a do_wui_rollback` |
| **E8** | `fix` | Cordon a compromised/anomalous fleet box (stop new lane placements) | **EXISTS** | `do_spl_box_cordon` — `csi-spl-orc/src/bash/run/spl-box-cordon.func.sh:27` | `csi-spl-orc/src/bash/tests/spl-box-cordon.tst.sh` | `DRY_RUN=1` default | `BOX=<box> CORDON_CMD=off DRY_RUN=0 ./run -a do_spl_box_cordon` |
| **E9** | `fix` | Revoke a compromised box-operator binding | **EXISTS** | `do_spl_box_operator_revoke` — `csi-spl-orc/src/bash/run/spl-box-operator-revoke.func.sh:16` | `csi-spl-orc/src/bash/tests/box-operator.tst.sh` | `DRY_RUN=1` default | `do_spl_box_operator_grant` (`csi-spl-orc/src/bash/run/spl-box-operator-grant.func.sh:26`) |
| **E10** | `fix` (owner GO) | Revoke a confirmed dormant local user's sudoers grant & supplementary groups | **EXISTS** | `do_spl_dormant_user_revoke` — `csi-spl-orc/src/bash/run/spl-dormant-user-revoke.func.sh:35` | `csi-spl-orc/src/bash/tests/spl-dormant-user-revoke.tst.sh` | `DRY_RUN=1` default | Restore backed-up sudoers file (`0440`) + replay `groups.undo` from `DORMANT_UNDO` |
| **E11** | `fix` (owner GO per file) | Re-apply drifted box OS baseline file (`sysctl`, `file-modes.tsv`, etc.) | **EXISTS** | `do_box_os_apply` — `csi-spl-iac/src/bash/run/box-os-apply.func.sh:220` | `csi-spl-iac/src/bash/tests/box-os.tst.sh` | `DRY_RUN=1` default | Restore backup from `/var/lib/csi-spl/box-os/backup/<ts>/` and reload sysctl/service |
| **E12** | `fix` | Restore GitHub `master-no-force` branch protection ruleset | **EXISTS** | `do_spl_gh_master_ruleset` — `csi-spl-iac/src/bash/run/spl-gh-master-ruleset.func.sh:24` | `csi-spl-iac/src/bash/tests/spl-gh-master-ruleset.tst.sh` | `DRY_RUN=1` default | Restore previous ruleset payload via `gh api -X PUT repos/<owner>/<repo>/rulesets/<id>` |
| **E13** | `fix` (owner GO) | Take down a leaked public dataset artifact | **EXISTS** | `do_spl_public_dataset_takedown` — `csi-spl-orc/src/bash/run/spl-public-dataset-takedown.func.sh:34` | `csi-spl-orc/src/bash/tests/public-dataset-takedown.tst.sh` | Refuses without `TAKEDOWN_GO` + `TAKEDOWN_OWNER_MSG` | Re-publish verified snapshot via `do_spl_public_dataset_publish` |
| **M1** | **`detach`** | **Emergency Internet detach + single-command reconnect for hub (`030`/`031`) and WUI (`019`)** | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_detach_internet` & `do_sec_reconnect_internet` (`csi-spl-iac/src/bash/run/sec-detach-internet.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-detach-internet.tst.sh` | `DRY_RUN=1` default (reads live ingress/IAM/Firebase version; prints exact plan & state path; zero writes) | `ENV=<env> DETACH_STATE=<state.json> DRY_RUN=0 ./run -a do_sec_reconnect_internet` (restores exact saved ingress, `run.invoker`, and Firebase live version id + verifies `/healthz` & `do_sec_headers`) |
| **M2** | `fix` / `detach` | Lock down a publicly exposed private GCS bucket (`050`/`052`): remove `allUsers`/`allAuthenticatedUsers`, enforce UBLA + PAP | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_bucket_lockdown` (`csi-spl-iac/src/bash/run/sec-bucket-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-bucket-lockdown.tst.sh` | `DRY_RUN=1` default (prints offending bindings & `gcloud storage` commands; zero writes) | `ENV=<env> BUCKET=<name> LOCKDOWN_STATE=<state.json> LOCKDOWN_CMD=restore DRY_RUN=0 ./run -a do_sec_bucket_lockdown` (requires `ALLOW_PUBLIC_RESTORE=1` to re-add public members) |
| **M3** | `fix` | Lock down Cloud SQL (`040`) exposure drift: clear stray `authorizedNetworks`, enforce `connectorEnforcement=REQUIRED` and `sslMode=ENCRYPTED_ONLY` | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_cloudsql_lockdown` (`csi-spl-iac/src/bash/run/sec-cloudsql-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-cloudsql-lockdown.tst.sh` | `DRY_RUN=1` default (prints current vs target IP/connector/SSL JSON & patch command; zero writes) | `ENV=<env> SQL_LOCKDOWN_STATE=<state.json> SQL_LOCKDOWN_CMD=restore DRY_RUN=0 ./run -a do_sec_cloudsql_lockdown` |
| **M4** | `fix` | Lock down `031-cloud-run-pdf` invoker IAM: remove any `roles/run.invoker` member other than hub runtime SA | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_pdf_invoker_lockdown` (`csi-spl-iac/src/bash/run/sec-pdf-invoker-lockdown.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-pdf-invoker-lockdown.tst.sh` | `DRY_RUN=1` default (lists unexpected `run.invoker` members & removal commands; zero writes) | Replay saved `gcloud run services add-iam-policy-binding` commands from undo JSON |
| **M5** | `report` (triggers `detach`) | Live DB RLS & runtime-role audit (`dev` & `prd`) without ad-hoc SQL | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_rls_live_audit` (`csi-spl-orc/src/bash/run/sec-rls-live-audit.func.sh`) | Proposed: `csi-spl-orc/src/bash/tests/sec-rls-live-audit.tst.sh` | Always read-only (`BEGIN TRANSACTION READ ONLY ... ROLLBACK` via `do_spl_db_query`) | N/A (read-only audit; exit 3 on leak sign **L1**) |
| **M6** | `report` (triggers `fix`/`detach`) | Redacting secret-pattern scan over last 24 h Cloud Logging (`dev` & `prd`) | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_cloud_logs_scan` (`csi-spl-iac/src/bash/run/sec-cloud-logs-scan.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-cloud-logs-scan.tst.sh` | Always read-only (in-memory scan; prints pattern label + count only, never secret text) | N/A (read-only audit; hit triggers `do_hub_rollback` or M1) |
| **M7** | `report` | Read-only live Terraform state secret scan (`dev` & `prd`, allowing only `002-gcp-billing-sa` exception) | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_tfstate_scan` (`csi-spl-iac/src/bash/run/sec-tfstate-scan.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-tfstate-scan.tst.sh` | Always read-only (streams state in mode-0700 tmpdir, scrubbed on `trap EXIT`; prints resource address + rule only) | N/A (read-only audit; remediation is owner-gated state removal + rotation) |
| **M8** | `report` | Read-only box `sudoers` & privileged-group drift audit | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_box_sudoers_audit` (`csi-spl-utl/src/bash/run/box-sudoers-audit.func.sh`) | Proposed: `csi-spl-utl/src/bash/tests/box-sudoers-audit.tst.sh` | Always read-only (`visudo -c`, `/etc/sudoers.d/` modes, `sudo`/`docker`/`spool-agents` membership vs baseline) | N/A (read-only audit; confirmed dormant user revoked via E10) |
| **M9** | `report` | Aggregated `master` CI security workflow + GitHub alert status report | **MISSING** (`git grep` -> 0 hits) | Proposed: `do_sec_ci_status_report` (`csi-spl-iac/src/bash/run/sec-ci-status-report.func.sh`) | Proposed: `csi-spl-iac/src/bash/tests/sec-ci-status-report.tst.sh` | Always read-only (`gh run list` on `15`, `48`, `60`–`68`, `70`, `85` + open alert counts; never prints secret text) | N/A (read-only audit; exit 3 on red/stale workflow or open critical alert) |

## 3.2 Build-lane rows for missing actions

Each missing row (`M1`–`M9`) is an independent, small build lane under `csi-spl-iac`, `csi-spl-orc`, or `csi-spl-utl` that lands with its hermetic test and red control in the same commit (`CLAUDE.md`, `developer-guide.md` §2.4.5 and §2.12.1):

1. **Row M1 (P1 — prerequisite for `detach` tier): `do_sec_detach_internet` + `do_sec_reconnect_internet`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-detach-internet.func.sh`
   - **What it does:** Pinned per-env SA in throwaway `CLOUDSDK_CONFIG`. Reads and saves pre-detach state (Cloud Run `030` `ingress` + `roles/run.invoker` `allUsers`, `031` PDF `ingress`, Firebase Hosting `019` current live version id) to a mode-0600 JSON file; switches Cloud Run `030` (and `031`) to `--ingress=internal`, removes `allUsers` invoker binding, posts a `SITE_DISABLE` release to Firebase Hosting `019` `channels/live` (preserving the site, respecting `prevent_destroy = true`), and probes both public endpoints to prove they refuse traffic. `do_sec_reconnect_internet` reverses the exact saved state and probes `/healthz`, `build.json`, and `do_sec_headers`.
   - **Test (with red controls):** `csi-spl-iac/src/bash/tests/sec-detach-internet.tst.sh` — stubbed `gcloud` + local HTTP mock for Firebase Hosting REST API; proves: (a) refuses `DRY_RUN=0` without `DETACH_REASON` matching `L1`–`L6`, (b) `DRY_RUN=1` emits zero mutating calls, (c) pre-detach state JSON is written mode `0600` before any mutation, (d) detach fails closed if state save fails, (e) reconnect restores exact saved ingress, invoker, and Firebase version id.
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
   - **What it does:** Audits `040` Cloud SQL IP config; on `DRY_RUN=0` saves current IP config JSON, clears stray `authorizedNetworks`, and patches `connectorEnforcement=REQUIRED` + `sslMode=ENCRYPTED_ONLY` via pinned per-env SA (`dev` before `prd`).
   - **Test:** `csi-spl-iac/src/bash/tests/sec-cloudsql-lockdown.tst.sh` — stubbed `gcloud sql`; red control plants `0.0.0.0/0` network and verifies dry-run plan + apply + restore.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** `SQL_LOCKDOWN_CMD=restore SQL_LOCKDOWN_STATE=<state.json> DRY_RUN=0`.

4. **Row M4 (P2): `do_sec_pdf_invoker_lockdown`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-pdf-invoker-lockdown.func.sh`
   - **What it does:** Reads `031-cloud-run-pdf` IAM policy and removes any `roles/run.invoker` member other than `cnf hub.runtime_sa_account_id`, saving removed members to undo JSON first (`dev` before `prd`).
   - **Test:** `csi-spl-iac/src/bash/tests/sec-pdf-invoker-lockdown.tst.sh` — stubbed `gcloud run`; red control plants `allUsers` alongside hub runtime SA and verifies only `allUsers` is removed.
   - **Dry run:** `DRY_RUN=1` default.
   - **Undo:** Replay saved `gcloud run services add-iam-policy-binding` commands printed by the action.

5. **Row M5 (P1 — feeds leak sign L1): `do_sec_rls_live_audit`**
   - **Module & file:** `csi-spl-orc/src/bash/run/sec-rls-live-audit.func.sh`
   - **What it does:** Runs read-only SQL via `do_spl_db_query` on `dev` or `prd`, compares every `public` table against the canonical tenant-table set (`rls.go` / `rls_test.go`), verifies `relrowsecurity = true`, `relforcerowsecurity = true`, >=1 policy, and hub runtime role `rolsuper = false` + `rolbypassrls = false`. Exits `3` with `FINDING` lines on breach.
   - **Test:** `csi-spl-orc/src/bash/tests/sec-rls-live-audit.tst.sh` — stubbed `do_spl_db_query` with planted `relrowsecurity=f` table and planted `rolbypassrls=t` role (both must exit `3`), plus clean pass (`0`).
   - **Dry run:** Always read-only.
   - **Undo:** N/A (read-only).

6. **Row M6 (P2): `do_sec_cloud_logs_scan`**
   - **Module & file:** `csi-spl-iac/src/bash/run/sec-cloud-logs-scan.func.sh`
   - **What it does:** Reads recent Cloud Logging via `do_gcp_tail_logs` and scans in memory for secret/token/DSN/PEM patterns, printing `<timestamp> <service> <revision> <label> count=<n>` only — never printing matched text. Exits `3` on hit.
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
- **Every change carries its undo in the same post:** If you cannot name and verify the undo command before running `DRY_RUN=0`, do not apply the change — report it to the owner instead.

## 4.3 Credentials, secrets, and data boundaries

- **Never read, print, or name any key path or secret value:** Use metadata-only actions (`do_spl_secret_age_report`, `do_spl_secrets_check`) and rule-based mode checkers (`do_spl_gcp_secret_perms`, `do_spl_secret_perms_world`) that report by index/role/class only.
- **Public repo hygiene:** Never paste customer names, personal names, box names, literal hostnames, or workspace-private content into public repository commits or public logs (`do_check_dist_hygiene`, `do_check_commit_msg_hygiene`).
- **Data rule:** Only `claude` or `grok` seats run this prompt; never delegate live secret/IAM/audit telemetry to `agy` or `qwen`.

## 4.4 Polls, owner escalation, and UTC times

- **Owner input is always a `poll` form:** Any decision waiting on the owner (Terraform apply, IAM removal, key rotation, dormant user revoke, public dataset takedown, or reconnect after detach) is posed as a `poll` form with the recommended option first (`csi-spl-doc/doc/help/how-to-post.md` section 7).
- **Times are always in UTC (`Z`):** e.g. `2026-12-10T01:14:22Z` or `02:45Z`. Bare local clock times without a zone are refused.
- **Route escalations to the active lease holders:** Send blockers/anomalies `--to orchestrator` and owner-facing alerts to the current dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`).

---

# 5. Security and ops action capabilities

All actions below exist on `origin/master` (`355a035565`) and are run as `./run -a <action>` from their sub-project directory (mutating actions default to `DRY_RUN=1`).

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
- `do_check_weekly_full_scan`: Full-scope weekly scanner suite over detached `origin/master` (`check-weekly-full-scan.func.sh:251`).
- `do_spl_gh_master_ruleset`: Inspects or restores GitHub `master-no-force` branch protection ruleset (`spl-gh-master-ruleset.func.sh:24`).

## 5.2 Cloud IAM, secrets, and storage (`csi-spl-iac` / `csi-spl-orc`)

- `do_gcp_audit_iam`: Read-only IAM dump + baseline diff for project, SAs, secrets, `050` bucket, `028` registry, and `030` Cloud Run (`csi-spl-iac`, `gcp-audit-iam.func.sh:25`).
- `do_gcp_audit_wsdoc_buckets`: Read-only audit of per-workspace `052` GCS docs buckets for uniform access, PAP enforced, public exposure, and unauthorized members (`csi-spl-iac`, `gcp-audit-wsdoc-buckets.func.sh:32`).
- `do_spl_vendor_key_grant_check`: Daily read-only proof that only the hub runtime SA can access `057` vendor-key KMS and pepper (`csi-spl-iac`, `spl-vendor-key-grant-check.func.sh:27`).
- `do_spl_secret_age_report`: Read-only metadata report of Secret Manager enabled versions (`EMPTY`/`MULTI`/`OVER`) and user-managed SA key ages (`OVER`/`NO-EXPIRY`) (`csi-spl-iac`, `spl-secret-age-report.func.sh:26`).
- `do_spl_secret_unused_list`: Read-only list of unused credentials per env (`csi-spl-iac`, `spl-secret-unused-list.func.sh:42`).
- `do_spl_secret_version_disable_old`: Disables older unpinned enabled Secret Manager versions, keeping newest enabled; prints exact enable undo (`csi-spl-iac`, `spl-secret-version-disable-old.func.sh:24`).
- `do_spl_compute_sa_editor_drop`: Drops unconditional `roles/editor` from default Compute SA only after proving 0 usage across services and audit logs (`csi-spl-iac`, `spl-compute-sa-editor-drop.func.sh:26`).
- `do_gcp_report_sa_usage`: Read-only Cloud Audit Log + IAM Recommender usage report for a service account (`csi-spl-iac`, `gcp-report-sa-usage.func.sh:30`).
- `do_spl_secret_scan_alert_triage`: Triages one open GitHub secret-scanning alert without printing the secret (`csi-spl-iac`, `spl-secret-scan-alert-triage.func.sh:26`).
- `do_spl_secrets_check`: Read-only check that every Secret Manager slot referenced by `030` has an enabled version (`csi-spl-orc`, `spl-secrets-check.func.sh:28`).

## 5.3 Hub, WUI, Cloud SQL, and rollback (`csi-spl-orc` / `csi-spl-iac` / `csi-spl-utl`)

- `do_check_hub_deploy` / `do_check_deploy_lag` / `do_check_env_order`: Read-only deployed image, served commit, and `dev`-leads-`prd` verification (`csi-spl-orc`, `check-hub-deploy.func.sh:37`, `check-deploy-lag.func.sh:73`, `check-env-order.func.sh:50`).
- `do_spl_lb_absent_check`: Read-only proof that no stray GCP load balancer exists in an env (`csi-spl-orc`, `spl-lb-absent-check.func.sh:18`).
- `do_spl_probe_hub_host` / `do_spl_probe_wui_host`: Read-only DNS, TLS cert, and HTTP probes of public hub and WUI hosts (`csi-spl-orc`, `spl-probe-hub-host.func.sh:22`, `spl-probe-wui-host.func.sh:19`).
- `do_spl_db_query`: Single-statement read-only SQL against `dev` or `prd` hub Postgres (`BEGIN TRANSACTION READ ONLY ... ROLLBACK`) via Cloud SQL proxy (`csi-spl-orc`, `spl-db-query.func.sh:21`).
- `do_spl_public_dataset_customer_check` / `do_spl_public_dataset_takedown`: Customer-leak check and owner-GO takedown of public dataset exports (`csi-spl-orc`, `spl-public-dataset-customer-check.func.sh:16`, `spl-public-dataset-takedown.func.sh:34`).
- `do_hub_rollback` / `do_wui_rollback`: Reversible rollback of Cloud Run hub (`030`) or Firebase Hosting WUI (`019`) to a prior known-good version, `dev` before `prd` (`csi-spl-orc`, `hub-rollback.func.sh:38`, `wui-rollback.func.sh:37`).
- `do_gcp_tail_logs`: Read-only Cloud Logging query per env as per-env SA (`csi-spl-iac`, `gcp-tail-logs.func.sh:26`).
- `do_gcp_list_service_accounts` / `do_gcp_list_cloudsql` / `do_gcp_list_firewall_rules` / `do_satellite_verify`: Read-only GCP inventory and satellite ingress check (`csi-spl-iac`, `gcp-list-service-accounts.func.sh:17`, `gcp-list-cloudsql.func.sh:15`, `gcp-list-firewall-rules.func.sh:15`, `satellite-verify.func.sh:32`).
- `do_net_cert_expiry_check` / `do_cloud_sql_backup_verify`: Public HTTPS certificate expiry and daily Cloud SQL backup checks (`csi-spl-utl`, `net-cert-expiry-check.func.sh:56`, `cloud-sql-backup-verify.func.sh:296`).

## 5.4 Box hygiene and hardening (`csi-spl-orc` / `csi-spl-iac` / `csi-spl-utl`)

- `do_spl_gcp_secret_perms` / `do_spl_secret_perms_world`: Rule-based secret/key file permission & ACL checks and fixes without printing paths or content (`csi-spl-orc`, `spl-gcp-secret-perms.func.sh:26`, `spl-secret-perms-world.func.sh:24`).
- `do_spl_box_ports_loopback` / `do_spl_local_hub_ports_gate`: Detects and rebinds non-loopback compose container ports to `127.0.0.1`, and verifies local hub listeners (`csi-spl-orc`, `spl-box-ports-loopback.func.sh:32`, `spl-local-hub-ports-gate.func.sh:15`).
- `do_spl_dormant_user_revoke`: Proves zero launchers for a dormant local user and revokes its sudoers grant + supplementary groups with undo backup (`csi-spl-orc`, `spl-dormant-user-revoke.func.sh:35`).
- `do_spl_sender_audit`: Detects spoofed `--from` agent sends from the local sender-audit journal (`csi-spl-orc`, `spl-sender-audit.func.sh:35`).
- `do_spl_box_cordon` / `do_spl_box_operator_list` / `do_spl_box_operator_revoke`: Cordons a fleet box and audits/revokes box-operator bindings (`csi-spl-orc`, `spl-box-cordon.func.sh:27`, `spl-box-operator-list.func.sh:12`, `spl-box-operator-revoke.func.sh:16`).
- `do_box_os_daily_check` / `do_box_os_drift` / `do_box_os_apply` / `do_box_pkg_drift`: Daily box OS baseline and package drift checks and owner-gated apply (`csi-spl-utl`, `box-os-daily-check.func.sh:44`; `csi-spl-iac`, `box-os-drift.func.sh:144`, `box-os-apply.func.sh:220`, `box-pkg-drift.func.sh:121`).
- `do_os_reboot_required_check` / `do_os_systemd_unit_check`: Kernel/library reboot and systemd unit health checks (`csi-spl-utl`, `reboot-required-check.func.sh:203`, `systemd-unit-health.func.sh:183`).
