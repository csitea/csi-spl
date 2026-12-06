# Row brief r17-09: r17-09-iac-sql-and-gcs-data-access-audit (refactor round 17, 2026-12-06, security: the hub's Postgres)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r17-09 iac-sql-and-gcs-data-access-audit: refactor round 17 row, plan refactor-round-17-20261206-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-01T03:39:05+02:00
Plan: csi-spl-doc/doc/md/refactor-round-17-20261206-plan.md (v1.0; sections 1.2, 2, 2.1, 3)
Wave: 2 (place within 30 min of r17-10 landing)
Vendor: claude (re-checked at placement; never mistral, never agy or qwen for a secret-class row)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The plan row, verbatim (R4)

| # | row (subject slug) | severity / F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 09 | `feat(r17-09-iac-sql-and-gcs-data-access-audit)` | medium, F8 | a new step `iac:072-gcp-data-access-audit/` (`01-provider.tf`, `02-variables.tf`, `03-audit-config.tf`), its cnf rows in `cnf:all.env.yaml` and the rendered `cnf:{dev,prd}/tf/072-*.tfvars` | `google_project_iam_audit_config` for the Cloud SQL service and for `storage.googleapis.com`, with `DATA_READ` and `DATA_WRITE`. It is a new step, because the resource is authoritative per service, and 057 keeps KMS. **Stops at the plan:** `ENV=dev STEP=072-gcp-data-access-audit make do-tf-plan`, then prd. The output goes in the row body, and **no apply without the owner's go** (rulebook 1.4 last bullet). The row body also states the log volume and cost estimate. Test: the iac terraform lint parts (`lint-checkov`, `PRE_PUSH_TIER=full`) and `do_tpl_gen` parity (`git diff --exit-code`). Wave 2: it adds its `cnf:all.env.yaml` keys after row 10 lands (R1, panel W2). | simple_coding | claude | grok | 2 |

- **r17-09 / r17-10:** terraform and cnf, rendered tfvars, and `make do-tf-plan` for dev and prd. The plan outputs go in the row body (no secret, no project id). **Never `make do-provision`**: the holder asks the owner for the go on each apply.

## Files: ONLY
- `csi-spl-iac/src/terraform/072-gcp-data-access-audit/` (new step: 01-provider.tf, 02-variables.tf, 03-audit-config.tf)
- `csi-spl-cnf/csi-spl/all.env.yaml` (its keys, after r17-10 lands)
- the rendered csi-spl-cnf/csi-spl/{dev,prd}/tf/072-*.tfvars

## NOT
- `csi-spl-doc/doc/md/spool-cli-reference.md` and every file under `csi-spl-doc/specs/017-spool-security-hardening/` (the close record writes those lines);
- every other r17 row's files: `csi-spl-doc/specs/017-spool-security-hardening/spec.md`, `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go`, `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub_rls_guard_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres_tls_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/rls_failclosed_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/mcp/mcp.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/reporting_sql.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/http.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/pgerr_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa_test.go`, `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_login_failures_hashed.sql`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_postgres.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_hash_test.go`, `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_public_export_workspace_force.sql`, `csi-spl-api/src/go/spool-hub-api/internal/store/public_export_scope_test.go`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/03-cloud-sql.tf`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/02-variables.tf`, the rendered `csi-spl-cnf/csi-spl/{dev,prd}/tf/040-cloud-sql-postgres.vars.tfvars`;
- nothing under `csi-spl-wui/`, `csi-spl-orc/` or `.github/`; no other file.

## Do
1. Re-measure first: re-read the row's sites and the 1.2 counts on the `origin/master` you start from; say in your result if any moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A probe runs only on the row's own throwaway Postgres (`hub-pg`, `PRE_PUSH_TIER=full`), never against a live database.
3. Stops at the plan: `ENV=dev STEP=072-gcp-data-access-audit make do-tf-plan`, then prd. Output in the row body (no secret, no project id), with the log volume and cost estimate. **Never `make do-provision`**: the apply needs the owner's go, asked by the holder.
4. Subject `feat(r17-09-iac-sql-and-gcs-data-access-audit, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md.
Commit body: `Docs: none (r17 close record writes the spool-cli-reference.md line and the spec 017 status line)`.
5. Push `review/r17-09` first; master only after the grok R7 PASS and `do_spl_review_line_check` rc 0 (rulebook 2.7). The review line in the commit body is box-free (2.7.4).
6. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push` (`PRE_PUSH_TIER=full` for a store, auth or migration change), and for `csi-spl-api/**` `bash csi-spl-api/src/bash/tests/run-all-tests.sh`.

## Never
Read no key, print no secret, quote no customer data, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP mutation. No owner-topic post. Report to the dispatch holder on the row's task.
