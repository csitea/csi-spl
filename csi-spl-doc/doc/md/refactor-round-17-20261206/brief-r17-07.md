# Row brief r17-07: r17-07-login-failures-store-hashed (refactor round 17, 2026-12-06, security: the hub's Postgres)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: secret
Issue-Note: the spawn files it ("r17-07 login-failures-store-hashed: refactor round 17 row, plan refactor-round-17-20261206-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-01T03:39:05+02:00
Plan: csi-spl-doc/doc/md/refactor-round-17-20261206-plan.md (v1.0; sections 1.2, 2, 2.1, 3)
Wave: 1 (tonight)
Vendor: claude (re-checked at placement; never mistral, never agy or qwen for a secret-class row)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The plan row, verbatim (R4)

| # | row (subject slug) | severity / F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 07 | `fix(r17-07-login-failures-store-hashed)` | medium, F7 | a new `rdb:spool-hub/<next>_login_failures_hashed.sql` (number from `do_rdb_migration_next`), `api:internal/auth/native_store_postgres.go:200-232`, `api:internal/auth/native.go` (the key derivation, if it lives there), a new `api:internal/auth/native_store_hash_test.go` | Migration: `subject` and `client_ip` hold `hmac-sha256(<server pepper>, value)` hex. Existing rows are short-lived (they are pruned on every write), so the migration deletes them rather than rewriting them. The store hashes before each read and write. **Red control** on `hub-pg` Postgres: after N failed logins, `SELECT count(*) FROM native_login_failures WHERE subject LIKE '%@%'` is > 0 on base (red) and 0 after the change (green), and the lockout test still locks at the same count. Where the pepper comes from (an existing hub secret, or a new one, which needs the owner's go) is decided in the row, without naming any path. Serialised: the only Wave 1 migration. | secret | claude | grok | 1 |

- **r17-07:** the migration, the hashing in the native store, and the `hub-pg` probe with the lockout test. If the pepper needs a new secret, the row stops at the code with the secret named as a slot (no value), and the owner's go creates it.

## Files: ONLY
- `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_login_failures_hashed.sql` (new; number from `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`)
- `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_postgres.go`
- `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go` (the key derivation, only if it lives there)
- `csi-spl-api/src/go/spool-hub-api/internal/auth/native_store_hash_test.go` (new)

## NOT
- `csi-spl-doc/doc/md/spool-cli-reference.md` and every file under `csi-spl-doc/specs/017-spool-security-hardening/` (the close record writes those lines);
- every other r17 row's files: `csi-spl-doc/specs/017-spool-security-hardening/spec.md`, `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go`, `csi-spl-api/src/go/spool-hub-api/cmd/spool/hub_rls_guard_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/postgres_tls_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/rls_failclosed_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/mcp/mcp.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/reporting_sql.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/http.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/pgerr_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces_sa_test.go`, `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_public_export_workspace_force.sql`, `csi-spl-api/src/go/spool-hub-api/internal/store/public_export_scope_test.go`, `csi-spl-iac/src/terraform/072-gcp-data-access-audit/`, `csi-spl-cnf/csi-spl/all.env.yaml`, the rendered `csi-spl-cnf/csi-spl/{dev,prd}/tf/072-*.tfvars`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/03-cloud-sql.tf`, `csi-spl-iac/src/terraform/040-cloud-sql-postgres/02-variables.tf`, the rendered `csi-spl-cnf/csi-spl/{dev,prd}/tf/040-cloud-sql-postgres.vars.tfvars`;
- nothing under `csi-spl-wui/`, `csi-spl-orc/` or `.github/`; no other file.

## Do
1. Re-measure first: re-read the row's sites and the 1.2 counts on the `origin/master` you start from; say in your result if any moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A probe runs only on the row's own throwaway Postgres (`hub-pg`, `PRE_PUSH_TIER=full`), never against a live database.
3. Kind `secret` (login subjects): claude, backup grok. The only Wave 1 migration: claim the number at start, re-run `lane-map.sh --check` on the new path. Where the pepper comes from is decided in the row without naming any path; a new secret stops the row at the code with the secret named as a slot (no value), and the owner's go creates it. Runs under `PRE_PUSH_TIER=full`.
4. Subject `fix(r17-07-login-failures-store-hashed, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md.
Commit body: `Docs: none (r17 close record writes the spool-cli-reference.md line and the spec 017 status line)`.
5. Push `review/r17-07` first; master only after the grok R7 PASS and `do_spl_review_line_check` rc 0 (rulebook 2.7). The review line in the commit body is box-free (2.7.4).
6. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push` (`PRE_PUSH_TIER=full` for a store, auth or migration change), and for `csi-spl-api/**` `bash csi-spl-api/src/bash/tests/run-all-tests.sh`.

## Never
Read no key, print no secret, quote no customer data, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP mutation. No owner-topic post. Report to the dispatch holder on the row's task.
