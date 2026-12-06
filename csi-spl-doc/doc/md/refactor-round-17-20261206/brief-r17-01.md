# Row brief r17-01: r17-01-sec-operator-scope-needs-a-role (refactor round 17, 2026-12-06, security: the hub's Postgres)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue-Note: the spawn files it ("r17-01 sec-operator-scope-needs-a-role: refactor round 17 row, plan refactor-round-17-20261206-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-01T03:39:05+02:00
Plan: csi-spl-doc/doc/md/refactor-round-17-20261206-plan.md (v1.0; sections 1.2, 2, 2.1, 3)
Wave: 1 (tonight)
Vendor: claude (re-checked at placement; never mistral, never agy or qwen for a secret-class row)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The plan row, verbatim (R4)

| # | row (subject slug) | severity / F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `docs(r17-01-sec-operator-scope-needs-a-role)` | high, F1 | `csi-spl-doc/specs/017-spool-security-hardening/spec.md` (a new FR-SEC-046 and its 1.10 threat), `rdb:spool-hub/0215_hours_v2_record.sql:30-34` (read only: the role-switch pattern that is already on master) | Design only, no code. FR-SEC-046 states that cross-tenant power needs a role the runtime login does not hold: a second, operator login and pool, or `SET ROLE` to a NOLOGIN role with `INHERIT FALSE`; policies then test `pg_has_role`, not a setting. It names the red probe the build row will carry: as the runtime login, `set_config('app.rls_scope','operator',true)` then `SELECT count(DISTINCT tenant_id) FROM messages` is > 1 today (red) and 0 after the change (green), on `hub-pg` Postgres. It counts the policy branches the migration rewrites (337 on `6b15d2a81`, 339 on `a801d31ee`: it re-counts on its own start sha) and the 162 callers that move to the new pool. A new login is a new Secret Manager secret, so the build row needs the owner's go for its apply. | specs_and_docs (secret class: claude) | claude | grok | 1 |

- **r17-01:** writes FR-SEC-046 and threat 1.10 into spec 017. It also states the build row's shape: the new role or login, the migration that rewrites the 337 branches (339 on `a801d31ee`, v1.0 N1), the pool split for the 162 callers, the probe and the owner-go point for the new secret. Docs only. No code, and no probe run.

## Files: ONLY
- `csi-spl-doc/specs/017-spool-security-hardening/spec.md`

## NOT
- `csi-spl-doc/doc/md/spool-cli-reference.md`;
- every other r17 row's files: `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go`, `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub_rls_guard_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres_tls_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/rls_failclosed_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/mcp/mcp.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/reporting_sql.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/http.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/pgerr_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa_test.go`, `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_login_failures_hashed.sql`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_postgres.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_hash_test.go`, `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_public_export_workspace_force.sql`, `csi-spl-api/src/go/spool-hub-api/internal/store/public_export_scope_test.go`, `csi-spl-iac/src/terraform/072-gcp-data-access-audit/`, `csi-spl-cnf/csi-spl/all.env.yaml`, the rendered `csi-spl-cnf/csi-spl/{dev,prd}/tf/072-*.tfvars`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/03-cloud-sql.tf`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/02-variables.tf`, the rendered `csi-spl-cnf/csi-spl/{dev,prd}/tf/040-cloud-sql-postgres.vars.tfvars`;
- nothing under `csi-spl-wui/`, `csi-spl-orc/` or `.github/`; no other file.

## Do
1. Re-measure first: re-read the row's sites and the 1.2 counts on the `origin/master` you start from; say in your result if any moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A probe runs only on the row's own throwaway Postgres (`hub-pg`, `PRE_PUSH_TIER=full`), never against a live database.
3. Docs-only (rulebook 2.7.3): it lands after its own gate and the grok R7 seat reviews the landed commit within 1 h. No code, no probe run. Secret class by content (a cross-tenant leak class): claude only, and it names no exploit path into the live system, only the class and the probe on a test DB.
4. Subject `docs(r17-01-sec-operator-scope-needs-a-role, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md.
5. Docs-only: push to master after the gate; the R7 grok seat reviews after the land (2.7.3).
6. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push` (`PRE_PUSH_TIER=full` for a store, auth or migration change), and for `csi-spl-api/**` `bash csi-spl-api/src/bash/tests/run-all-tests.sh`.

## Never
Read no key, print no secret, quote no customer data, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP mutation. No owner-topic post. Report to the dispatch holder on the row's task.
