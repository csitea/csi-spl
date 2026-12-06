# Refactoring round 17 (2026-12-06) - plan (10 rows, security: the hub's Postgres)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-7398
Topic: 22a07714-88a2-4270-9dd0-01d34c992010
Discussion: 22a07714-88a2-4270-9dd0-01d34c992010 (t1 #refactoring; the dispatch holder posts there)
Window: W=2026-12-01T03:39:05+02:00

Owner HUM-10 directives and fleet rules, by pointer:
- **This round is a security round, and its size and timing are the owner's.**
  - t1 #refactoring 22a07714, msg 6a6a0dfa, 20:15Z: *"Let's use today's refactoring round for this night to be solely dedicated to security refactoring."*
  - t1 c3f17c77, msg 38e43c53, 20:15:44Z: *"especially for the stuff which is in the DB. Now we have pretty valuable information in the DB, which should not be leaked. Any type of threats which might be used against the DB, starting with the most severe ones: at least 10 concrete tasks to be started this night"*
  - t1 c3f17c77, 20:16:14Z: *"This night refactoring must be used for security refactoring."*
- **What those words override, for this round only:**
  - the perf floor (rulebook 4.4);
  - the aim of 2 or 3 rows and the row cap of 5.1.
  - The round takes **10 rows**, ranked most severe first, and Wave 1 starts tonight.
  - 1.1's hard cap of 10 still holds. The owner asked for at least 10, so this round takes exactly 10. Every other measured finding is listed in section 7 as input for the next round.
- Rounds run continuously and need no owner go (rulebook 1.4). A row that would mutate GCP (an IAM change, a Cloud SQL flag, a `terraform apply`) still needs the owner's go for that apply. Rows 09 and 10 therefore stop at a reviewed `make do-tf-plan` output (section 3).
- Vendors:
  - No mistral rows (owner 10-17, t1 b61851fb msg 91bf8278), and no mistral on any review seat (owner t1 91992830 msgs 65a45673, 591ca574).
  - The data rule (global CLAUDE.md "Spawn an agent") sends a `secret` row to claude or grok only, and its brief names no credential path.
- Rules: [rounds-rulebook.md](rounds-rulebook.md), R1-R16 and sections 3 and 5. The rulebook wins over this plan, except where the owner's words above override it.

**Numbering (rulebook 5.3).**
- The last refactor round is r16 ([refactor-round-16-20261130-plan.md](refactor-round-16-20261130-plan.md), closed by `b1b346325` and `79c096f26`).
- An older cycle already used 17: `refactor-round-17-plan.md` and `-retro.md` exist, and its rows are `r17-01`..`r17-10`, e.g. `d10fe5d9a`, SPL-28xx, 2026-10-22.
- So this round's files carry its open date:
  - plan: `refactor-round-17-20261206-plan.md`;
  - retro: `refactor-round-17-20261206-retro.md`;
  - seat dir: `refactor-round-17-20261206/`.
- Rows are `r17-<NN>`. The plan commit scope is `docs(r17-plan, SPL-7398)`.
- c-003's first post in the round's topic called it "round 100". The rulebook number is r17.

**One sha.**
- Every count below was read on **`6b15d2a81`** (`6b15d2a81deb93fb92863e519df134b763d16ad9`, `origin/master` at 2026-12-06T20:22Z, commit time 2026-12-06T21:48:23+02:00), n=1 per command.
- All reads are static reads of the TREE. Nothing was run against any database, live or test, and no key was read.
- A probe named in a row is designed here. The row lane runs it on its own throwaway Postgres (`PRE_PUSH_TIER=full`, the `hub-pg` path).
- Live state (the lane map, the queue, branches) carries its own times.

**Editor:** c-773 (claude). The `specs_and_docs` main vendor is agy, which is out of weekly quota, so the claude backup took the seat.

**Status: v1.0.** The grok panel seat g-028 passed v0.2 `92b64df37` (msg 69b819c6, no W), and the holder c-003 ran `do_spl_review_line_check` on its line: rc 0 (msg f7ccfab9). v1.0 folds g-028's one note (N1, section 8) and adds the row brief files (section 5); no row, site, wave or test changed.

## 1. Baseline

### 1.1 Window, slug proof and old-cycle leftovers (rulebook 5.3)

Read at 2026-12-06T20:22Z, after a fresh fetch:

- **Window: W=2026-12-01T03:39:05+02:00.** Command:
  `git log origin/master --format='%h %cI %s' | grep -E '^[0-9a-f]+ \S+ docs\(r16-(plan|close)' | head -1`
  -> `79c096f265 2026-12-01T03:39:05+02:00 docs(r16-plan, SPL-6876): round 16 close and retro read times are 01:3xZ, not 01:4xZ`.
  This is the same sha and date the brief quoted at queue time. It was read once. Every later R4, R6, 2.7.5 and `PRUNE_SINCE` read for this round uses this W.
- **Slug proof since W:**
  `git log origin/master --since="2026-12-01T03:39:05+02:00" --oneline -E --grep='\(r17-' | wc -l` -> **0**.
- **Remote heads:**
  `git ls-remote origin 'refs/heads/*r17*' 'refs/heads/*refactor-round-17*' | wc -l` -> **0**.
- **Old-cycle leftovers:** `git log origin/master --oneline -E --grep='\(r17-' | wc -l` -> **10**. These are the 2026-10-22 `r17-01`..`r17-10` WUI decompose rows, e.g. `d10fe5d9a` (r17-01) and `35f30c26e` (r17-02). All of them are older than W, so they belong to the earlier cycle, and every read of this round starts at W.

### 1.2 Threat model: what is in the database, and who can reach it

What the database holds:
- message bodies of every workspace;
- member emails;
- password hashes (argon2id);
- token hashes (sha256);
- sealed vendor, marketing and Google tokens (KMS);
- personal-realm rows (notes, contacts, hours).

The defences that exist and hold (re-read, kept as is):
- **Tenant RLS.**
  - Every table with a `tenant_id` column carries `ENABLE` + `FORCE` and a policy that fails closed on an unset or empty `app.tenant_id` (spec 017 FR-SEC-013/014).
  - The gates are `TestRLSCoversEveryTenantTable` and `TestRLSPoliciesFailClosed` (`api:internal/store/rls_test.go`, `rls_failclosed_test.go`).
  - The schema audit found no `tenant_id` table without RLS.
- **The runtime login is not the owner.**
  - `spool_hub_rt` gets DML grants only (`rdb:spool-hub-roles/runtime-grants.sql:14-21`). Migrations run as the owner, whose DSN the hub never receives (FR-SEC-014e).
  - `grep -E 'BYPASSRLS|SUPERUSER'` over the migrations, without the `NO...` forms and comments -> 0.
- **Secrets at rest are hashed or sealed.**
  - Token columns are `token_hash`; passwords use argon2id (`rdb:0009`, `api:internal/auth/password.go`).
  - Vendor keys (`0174`), marketing tokens (`0187`) and Google tokens (`0217`) are KMS-sealed.
- **No user-controlled string-built SQL.**
  - There are 5 `fmt.Sprintf` SQL sites in `api:internal/store`, and every interpolated value is a constant fragment.
  - The one quoted interpolation, `rls.go:107`, is checked against `^HUM-[0-9]+$` first.
- **Free SQL is fenced.**
  - `POST /v1/reporting/sql` (`api:internal/hub/reporting_sql.go`) runs one statement for workspace admins.
  - The transaction is read-only and tenant-scoped, with a 10 s timeout.
  - An EXPLAIN allow-list limits the tables and functions it may use.
  - Results are capped at 2,001 rows, and every run writes an audit row.
- **Cloud SQL's network edge.**
  - No authorized networks (`grep authorized_networks` over `iac:040-cloud-sql-postgres` -> 0).
  - `ssl_mode = "ENCRYPTED_ONLY"` (`03-cloud-sql.tf:55`).
  - `connector_enforcement = "REQUIRED"` in both rendered tfvars (`cnf:{dev,prd}/tf/040-cloud-sql-postgres.vars.tfvars:19`).
  - The hub reaches the database over the Cloud Run `/cloudsql` socket. Its DSN comes from Secret Manager, pinned to a version.
- **The hub's service account is narrow.**
  - It holds no `roles/(editor|owner|cloudsql.admin|storage.admin|secretmanager.admin)` binding in terraform (grep -> 0 bindings).
  - The backup buckets enforce uniform access and public access prevention (`iac:045-gcs-db-backups/03-backups-bucket.tf:31-32`).

Path prefixes used below:
- `api:` = `csi-spl-api/src/go/spool-hub-api/`
- `rdb:` = `csi-spl-rdb/src/sql/postgres/`
- `iac:` = `csi-spl-iac/src/terraform/`
- `cnf:` = `csi-spl-cnf/csi-spl/`

The findings, ranked most severe first: data leak first, then integrity, then detection. Each was re-measured on `6b15d2a81`.

| F | severity | class | evidence (file:line, command -> count) |
|---|---|---|---|
| F1 | high | cross-tenant read | Any tenant policy also passes on `current_setting('app.rls_scope', true) = 'operator'`: `cat rdb:spool-hub/*.sql \| grep -c "app.rls_scope', true) = 'operator'"` -> **337**. A transaction-local setting is all that guards it, and the runtime login can set it with `set_config`. The schema says so itself at `rdb:spool-hub/0215_hours_v2_record.sql:32-33` ("No custom setting is a guard: any session can set_config one (app.rls_scope, rdb 0014)"). So RLS stops a forgotten `WHERE`, but not a statement an attacker can shape. The operator scope has 162 named callers (`grep -cE '^\s+"[A-Za-z]+":' api:internal/store/operator_scope_test.go` -> 162). For 101 of them the stated reason says none of "no route", "goroutine", "CLI" or "ticker" (same grep, with `grep -viE 'no route\|goroutine\|cli\|ticker'` -> 101), so a request path reaches them. |
| F2 | high | RLS silently off | When the hub's login is superuser or BYPASSRLS, or can lift FORCE, the hub only **warns** (`db.rls_bypassed`, `db.rls_liftable`) and keeps serving: `api:cmd/spool/hub.go:588-603`. A mis-set DSN, such as the owner's DSN given to the hub, would turn off tenant RLS everywhere, and the only trace would be one WARN line. |
| F3 | high | data in transit | `OpenPostgres` passes the DSN to `pgxpool.ParseConfig` and never looks at its TLS settings: `api:internal/store/postgres.go:92`. `grep -rn sslmode --include=*.go api: \| grep -v _test.go \| wc -l` -> **1**, and that one hit is the evlog redaction regex. pgx's default `prefer` falls back to plaintext, so a TCP DSN without TLS is accepted (the lde and compose DSNs say `sslmode=disable`, `cnf:lde.env.yaml:127`, `docker-compose.yml:192`). The Cloud Run `/cloudsql` unix socket is safe, because the connector tunnels with TLS. The risk is any TCP path: a box, a proof, a runner. |
| F4 | medium | gate blind spot | The fail-closed gate skips every **restrictive** policy (`api:internal/store/rls_failclosed_test.go:158,203`, `if !p.permissive \|\| p.confined { continue }`). `cat rdb:spool-hub/*.sql \| grep -ciE 'AS RESTRICTIVE'` -> **30**. Three files build a restrictive sub-scope that passes everything while its setting is unset (`grep -lE "unscoped text := " rdb:spool-hub/*.sql` -> 3: `0169_embed_channel_scope.sql:133,154` for `app.channel_scope`, `0176_hours_entry_spans.sql:74` for `app.member_id`, `0219_dedicated_agents.sql:117` for `app.agent_id`). That is by design for a member request. But a guest request path that forgets to set its sub-scope would see its whole workspace, and no gate would turn red. The gate's synthetic row also sets only `tenant_id`, so a permissive `USING (tenant_id = ... OR <other column>)` passes unseen (rls_failclosed_test.go:119-129). |
| F5 | medium | info leak via errors | `grep -rnE "(writeErr\|http\.Error\|writeJSONErr\|jsonErr)\(.*err\.Error\(\)" api:internal/hub api:internal/mcp \| grep -v _test.go \| wc -l` -> **61** places where raw error text goes into an HTTP body. MCP wraps any error verbatim (`api:internal/mcp/mcp.go:420-421`, `toolErr`). Reporting SQL returns Postgres's own `pe.Message` for the 22xxx and 0Axxx classes (`api:internal/store/reporting_sql.go:200`), and a data exception message can echo a value. So a Postgres error (constraint detail, value text) can reach a client. |
| F6 | medium | PII in logs | Two log lines write a plaintext email: `api:internal/hub/operator.go:64` and `api:internal/hub/operator_workspaces_sa.go:39`. Every other email log line hashes it first: `grep -rn 'Str("email", ' api:internal api:cmd \| grep -v _test \| grep -vi digest \| wc -l` -> **2**, and the helper is `mail.Digest` (`api:internal/mail/mail.go:368`). |
| F7 | medium | PII at rest | `native_login_failures` (`rdb:spool-hub/0311_*.sql:37-39`) stores the email that was tried (`subject`) and the client IP, both in plaintext, for the lockout window. The table has no RLS, so the runtime login can read it. The store reads and writes by equality only (`api:internal/auth/native_store_postgres.go:200-232`), so a keyed hash would keep the lockout working. |
| F8 | medium | detection | No data-access audit log exists for Cloud SQL or Storage: `grep -rn --include=*.tf google_project_iam_audit_config iac:` -> **1**, and that one is KMS only (`iac:057-gcp-kms-vendor-keys/06-kms-audit-logs.tf:5-7`). So nothing records who read a backup dump (045/046) or the files and docs buckets. |
| F9 | medium | detection / auth | The Cloud SQL instance has no `database_flags`: `grep -rnE --include=*.tf 'database_flags\|pgaudit\|iam_authentication' iac:` -> **0**. So pgaudit is off for DDL and role changes, and IAM database auth is off. Separately, `connector_enforcement` defaults to `"NOT_REQUIRED"` (`iac:040-cloud-sql-postgres/02-variables.tf:141`): drop the cnf key and enforcement turns off silently. |
| F10 | low | over-broad read | `public_export_workspace` has `ENABLE` without `FORCE`, and its `FOR SELECT USING (true)` has no `TO` clause, so it applies to PUBLIC (`rdb:spool-hub/0126_public_export_scope.sql:54-56`). The runtime grant then lets any tenant session read which workspace is exported. The gate does not see the table, because its column is `workspace_id` (1.2, F4). |

How the gate decides that a table is a tenant table (`rls_test.go:115-118`, `rls_failclosed_test.go:66-70`): the table is in `current_schema()`, it has a live column named exactly `tenant_id`, and its relkind is `r` (or `r`/`p`). A table keyed by any other name (`workspace_id`, `human_id`, `added_in`) is outside the gate.

## 2. The 10 rows

`api:`, `rdb:`, `iac:` and `cnf:` as in 1.2.

| # | row (subject slug) | severity / F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `docs(r17-01-sec-operator-scope-needs-a-role)` | high, F1 | `csi-spl-doc/specs/017-spool-security-hardening/spec.md` (a new FR-SEC-046 and its 1.10 threat), `rdb:spool-hub/0215_hours_v2_record.sql:30-34` (read only: the role-switch pattern that is already on master) | Design only, no code. FR-SEC-046 states that cross-tenant power needs a role the runtime login does not hold: a second, operator login and pool, or `SET ROLE` to a NOLOGIN role with `INHERIT FALSE`; policies then test `pg_has_role`, not a setting. It names the red probe the build row will carry: as the runtime login, `set_config('app.rls_scope','operator',true)` then `SELECT count(DISTINCT tenant_id) FROM messages` is > 1 today (red) and 0 after the change (green), on `hub-pg` Postgres. It counts the policy branches the migration rewrites (337 on `6b15d2a81`, 339 on `a801d31ee`: it re-counts on its own start sha) and the 162 callers that move to the new pool. A new login is a new Secret Manager secret, so the build row needs the owner's go for its apply. | specs_and_docs (secret class: claude) | claude | grok | 1 |
| 02 | `fix(r17-02-hub-refuses-rls-bypass-role)` | high, F2 | `api:cmd/spool/hub.go:588-603`, a new `api:cmd/spool/hub_rls_guard_test.go` (its `spool-cli-reference.md` line is the close record's, 2.1) | Behaviour change: `spool hub` exits non-zero when `RLSBypassed` is true or `HubRoleCanLiftRLS` returns a reason, unless `SPOOL_HUB_ALLOW_RLS_BYPASS=1` is set (for lde only, logged as WARN). **Red control:** a test with a fake that reports bypass shows the start continuing on base (red), and exit 1 after the change (green). A `hub-pg` case starts the hub with the owner DSN and gets the refusal. Dev and prd already read `db.rls_not_liftable` (FR-SEC-014e), so neither environment is refused. The lane re-reads this in the last prd start log before landing. | simple_coding | claude | grok | 1 |
| 03 | `fix(r17-03-store-dsn-needs-tls-on-tcp)` | high, F3 | `api:internal/store/postgres.go:91-120`, a new `api:internal/store/postgres_tls_test.go` (its `spool-cli-reference.md` line is the close record's, 2.1) | Behaviour change: `OpenPostgres` refuses a TCP host whose parsed `ConnConfig.TLSConfig` is nil (`sslmode=disable`, or `prefer`/`allow` with fallbacks). A unix-socket host (`/cloudsql/...`, `host=/...`) and a loopback host pass. `SPOOL_DB_ALLOW_PLAINTEXT=1` lets lde and compose through. **Red control:** `OpenPostgres("postgres://u@10.0.0.1/db?sslmode=disable")` returns no TLS error on base (red) and the refusal after the change (green), with no network: the check runs before the ping. The socket and loopback cases stay green. The brief names no DSN value and no credential path. | secret | claude | grok | 1 |
| 04 | `test(r17-04-rls-gate-reads-restrictive-and-or-branches)` | medium, F4 | `api:internal/store/rls_failclosed_test.go:66-70,119-129,158,203` | The gate also evaluates every restrictive policy: with the tenant set and each sub-scope setting unset, each restrictive policy that passes must be on a listed allow-list with its reason (the 3 to 4 `unscoped` ones of 0169, 0176 and 0219). A new one fails. The synthetic row also fills every boolean column with true and every text column with a foreign value, so an `OR <other column>` branch fails. **Red controls,** each on a scratch table in the test's own Postgres: an unlisted restrictive `unscoped` policy -> red; `USING (tenant_id = ... OR flag)` -> red; the tree as is -> green. Runs under `PRE_PUSH_TIER=full` (R9). | tests | claude | grok | 1 |
| 05 | `fix(r17-05-no-postgres-text-to-clients)` | medium, F5 | `api:internal/mcp/mcp.go:420-421`, `api:internal/store/reporting_sql.go:200`, `api:internal/wire/http.go:19` (a helper only), a new `api:internal/wire/pgerr_test.go` | Behaviour change: a `*pgconn.PgError` anywhere in an error chain reaches a client only as its SQLSTATE and a generic text: one helper in `wire`, called by `toolErr`. Reporting SQL keeps `pe.Message` for the 42xxx syntax class (the author's own text) and drops it for 22xxx and 0Axxx. **Red control:** a fake error carrying `Detail: "Key (email)=(x) already exists"` shows that text in the MCP error on base (red) and not after the change (green). A reporting `SELECT 'abc'::int` shows no value text. The other 61 sites are counted again in the row's body, and a follow-up row takes them if any carries store text. | complex_coding | claude | grok | 1 |
| 06 | `fix(r17-06-operator-logs-digest-email)` | medium, F6 | `api:internal/hub/operator.go:64`, `api:internal/hub/operator_workspaces_sa.go:39`, `api:internal/hub/operator_test.go`, `api:internal/hub/operator_workspaces_sa_test.go` | Both lines write `mail.Digest(email)` under the key `email_digest`, which is the form every other email log line uses. **Red control:** a log-capture test on the not-allowlisted path finds `@` in the line on base (red), and none after the change (green). The grep of 1.2 F6 goes from 2 to 0. | secret | claude | grok | 1 |
| 07 | `fix(r17-07-login-failures-store-hashed)` | medium, F7 | a new `rdb:spool-hub/<next>_login_failures_hashed.sql` (number from `do_rdb_migration_next`), `api:internal/auth/native_store_postgres.go:200-232`, `api:internal/auth/native.go` (the key derivation, if it lives there), a new `api:internal/auth/native_store_hash_test.go` | Migration: `subject` and `client_ip` hold `hmac-sha256(<server pepper>, value)` hex. Existing rows are short-lived (they are pruned on every write), so the migration deletes them rather than rewriting them. The store hashes before each read and write. **Red control** on `hub-pg` Postgres: after N failed logins, `SELECT count(*) FROM native_login_failures WHERE subject LIKE '%@%'` is > 0 on base (red) and 0 after the change (green), and the lockout test still locks at the same count. Where the pepper comes from (an existing hub secret, or a new one, which needs the owner's go) is decided in the row, without naming any path. Serialised: the only Wave 1 migration. | secret | claude | grok | 1 |
| 08 | `fix(r17-08-public-export-workspace-forced)` | low, F10 | a new `rdb:spool-hub/<next>_public_export_workspace_force.sql`, `rdb:spool-hub-roles/public-export-grants.sql` (read only), a new store test in `api:internal/store/public_export_scope_test.go` | Migration: `FORCE ROW LEVEL SECURITY`, and the policy recreated `TO spool_public_export`. **Red control** on `hub-pg`: as the runtime login, `SELECT count(*) FROM public_export_workspace` is 1 on base with a seeded row (red), and 0 after the change (green). The export role still reads 1. Wave 2: it takes its migration number after row 07 lands (forward-only DDL, one number each). | simple_coding | claude | grok | 2 |
| 09 | `feat(r17-09-iac-sql-and-gcs-data-access-audit)` | medium, F8 | a new step `iac:072-gcp-data-access-audit/` (`01-provider.tf`, `02-variables.tf`, `03-audit-config.tf`), its cnf rows in `cnf:all.env.yaml` and the rendered `cnf:{dev,prd}/tf/072-*.tfvars` | `google_project_iam_audit_config` for the Cloud SQL service and for `storage.googleapis.com`, with `DATA_READ` and `DATA_WRITE`. It is a new step, because the resource is authoritative per service, and 057 keeps KMS. **Stops at the plan:** `ENV=dev STEP=072-gcp-data-access-audit make do-tf-plan`, then prd. The output goes in the row body, and **no apply without the owner's go** (rulebook 1.4 last bullet). The row body also states the log volume and cost estimate. Test: the iac terraform lint parts (`lint-checkov`, `PRE_PUSH_TIER=full`) and `do_tpl_gen` parity (`git diff --exit-code`). Wave 2: it adds its `cnf:all.env.yaml` keys after row 10 lands (R1, panel W2). | simple_coding | claude | grok | 2 |
| 10 | `feat(r17-10-iac-cloud-sql-pgaudit-and-connector-default)` | medium, F9 | `iac:040-cloud-sql-postgres/03-cloud-sql.tf:50-62`, `iac:040-cloud-sql-postgres/02-variables.tf:138-147`, `cnf:all.env.yaml` (the flag values), the rendered `cnf:{dev,prd}/tf/040-cloud-sql-postgres.vars.tfvars` | `database_flags`: `cloudsql.enable_pgaudit=on` and `pgaudit.log=ddl,role`. Never `read`, `write` or `log_statement=all`: those would log values and PII. `cloudsql.iam_authentication=on` is added for the later move to IAM database users. `connector_enforcement` defaults to `"REQUIRED"`. **Stops at the plan:** dev, then prd `make do-tf-plan`. The output is in the body, and the plan names whether a flag restarts the instance. **No apply without the owner's go.** Test: `lint-checkov`, `do_tpl_gen` parity, and a variable `validation` test (a plan with the cnf key removed still reads `REQUIRED`). Row 10 is the Wave 1 owner of `cnf:all.env.yaml`. | simple_coding | claude | grok | 1 |

Notes on the table:
- **Re-measure first.** Each row lane re-reads its sites and counts (1.2) on the `origin/master` it starts from, and says in its result if any moved.
- **Subjects.** Each subject is the row's `<type>(r17-NN-<slug>, SPL-<row issue>): ...`, as above. Row 01 is docs-only (rulebook 2.7.3, reviewed after the land). Every other row pushes `review/r17-NN` and gets its R7 PASS before master. The review line in a commit body is box-free (2.7.4).
- **Docs (v0.2, panel W1 and W3).** Two doc files would be shared, so no code row writes either of them:
  - Row 01 writes spec 017 (FR-SEC-046 and threat 1.10). It is the only Wave 1 row that edits a file under `csi-spl-doc/specs/017-spool-security-hardening/`.
  - Rows 02 to 10 do **not** edit `spool-cli-reference.md` or spec 017. Each behaviour-changing row carries `Docs: none (r17 close record writes the spool-cli-reference.md line and the spec 017 status line)`.
  - The **close record** writes the shared doc lines after the last row lands, which is a later batch than every row (2.1). It is the editor's docs-only commit, `docs(r17-plan, SPL-7398)`, with `Closes: SPL-7398` in its last paragraph:
    - the `spool hub` start refusal (02) and the plaintext-DSN refusal (03) in `csi-spl-doc/doc/md/spool-cli-reference.md`;
    - one FR-SEC status line per landed row (02 to 10) in spec 017.
- **Kinds and the data rule.** 03, 06 and 07 are `secret`: a DSN, emails, login subjects. They go to claude, with grok as backup, never agy or qwen, and their briefs name no credential path. 01 describes a cross-tenant leak class, so it is kept on claude too. It names no exploit path into the live system, only the class and the probe on a test DB.

### 2.1 Waves (R1, R16)

- **Wave 1, tonight, 8 rows at once: 01 to 07 and 10.** No file is shared between them (v0.2, panel W1-W3):
  - Row 01 is the only one that edits spec 017. No row edits `spool-cli-reference.md` (2, Docs).
  - Row 07 is the only migration, and it takes its number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`.
  - Row 10 is the only row that edits `cnf:all.env.yaml`. It also edits step 040 and its rendered tfvars.
- **Wave 2, two rows.** Each is placed within 30 minutes of its prerequisite landing (R16):
  - **08**, after 07 lands: its migration number is claimed after 07's;
  - **09**, after 10 lands: a new step directory, its keys in `cnf:all.env.yaml` and its own rendered tfvars.
- **Wave 3, the close record.** The editor writes it after the last row lands. It is the one writer of the shared doc lines (2, Docs), so it shares no batch with any row.
- Every code row touches nothing under `csi-spl-wui/`, `csi-spl-orc/` or `.github/`, and nothing in the other rows' files.

### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: every file of section 2, plus `rdb:spool-hub/` as a directory.

- **Lane map, every machine.** `lane-map.sh --check <the row paths> --agent c-773` at 2026-12-06T20:36:07Z returned **exit 3**, on the directory `csi-spl-rdb/src/sql/postgres/spool-hub` only.
  - The three lanes that hit are `c-073` (SPL-7064 land), `c-697` (left-panel tabs) and `c-701` (global tags search). Each "changed in its worktree; no files recorded", i.e. each adds its own migration.
  - Rows 07 and 08 add **new** files under a number claimed through `do_rdb_migration_next` (`refs/rdb-claims/NNNN`), so they edit no file of theirs.
  - **The holder re-runs `--check` on the two new migration paths at placement.**
  - No other row path is owned.
- **Live lanes (`do_spl_lane_map`, 20:23:49Z):** 33 live rows shown, 26 older hidden. None names a security, store, auth, rdb or terraform-040 scope, and this editor is the only `r17` lane.
- **Spawn queue (`do_spl_spawn_queue`, 20:38:01Z):** 20 queued. Their briefs were grepped for every row file (`cmd/spool/hub\.go|store/postgres\.go|rls_failclosed|wire/http\.go|mcp/mcp\.go|reporting_sql|hub/operator(_workspaces_sa)?\.go|native_store_postgres|040-cloud-sql|017-spool-security|audit_config`).
  - **5 briefs are on this box: 0 hits.**
  - **15 are not on this box,** among them the spec 187 rows S5..S11 and the other box's asks. They are unread here, so they are **not free**: the holder (on the box that holds them) re-runs the same grep before placing a row.
  - Spec 187's spec names `api/hub/operator.go` only as a reference (`spec.md:236,540`), not as an edit.
- **Perf round 25:** its rows `p25-01` and `p25-02` are WUI-only (their slugs say `wui-tenant-nav-labels-off-core` and `wui-operator-mock-module`) and are held on SPL-7064. They share no path with this round.
- **Remote branches committed in the last 48 h** (54): each branch's `git diff --name-only $(merge-base) <b>` was grepped for the row files -> **0**.
- **Commits in the last 7 days on the row files** (`git log origin/master --since='7 days ago' -- <files>`): 6, all landed:
  - `549b10401` SPL-7294, the 040 maintenance window. Row 10 rebases over it.
  - `aae9646dc` SPL-7120, operator routes. Row 06 rebases over it.
  - Nothing unlanded.

## 3. Per row: what the lane does

- **r17-01:** writes FR-SEC-046 and threat 1.10 into spec 017. It also states the build row's shape: the new role or login, the migration that rewrites the 337 branches (339 on `a801d31ee`, v1.0 N1), the pool split for the 162 callers, the probe and the owner-go point for the new secret. Docs only. No code, and no probe run.
- **r17-02:** turns the two warnings into a refusal, behind an lde-only override. Adds the test. The CLI reference line is the close record's (2, Docs).
- **r17-03:** adds the TLS check in `OpenPostgres` before the ping, with the socket and loopback exemptions and the plaintext override. Adds the test (the CLI reference line is the close record's). It checks `docker-compose.yml` and `cnf:lde.env.yaml`: if lde would stop, it sets the override in **lde's own env**, not in prd.
- **r17-04:** extends the gate (restrictive policies, other-column branches) and adds the allow-list of today's unscoped restrictive policies with their reasons. Red controls on scratch tables.
- **r17-05:** adds the `wire` helper that strips Postgres error text, calls it from `toolErr`, and narrows reporting SQL's message passing. Re-counts the 61 sites.
- **r17-06:** two log lines to `mail.Digest`, plus the log-capture tests.
- **r17-07:** the migration, the hashing in the native store, and the `hub-pg` probe with the lockout test. If the pepper needs a new secret, the row stops at the code with the secret named as a slot (no value), and the owner's go creates it.
- **r17-08:** the migration and its store test, after 07.
- **r17-09 / r17-10:** terraform and cnf, rendered tfvars, and `make do-tf-plan` for dev and prd. The plan outputs go in the row body (no secret, no project id). **Never `make do-provision`**: the holder asks the owner for the go on each apply.

## 4. Reviewers (R7)

- Every row's author is claude, so its **R7 seat is grok**: cross-vendor, never mistral, never agy (agy is out of quota).
- `cd csi-spl-orc && BOX_PICK_KIND=grok ./run -a do_spl_box_pick` at 2026-12-06T20:23:29Z read:
  - box A load5 47.52 / 16 cpus (297 %, `full`, band 70..90), grok weekly 4 %;
  - box B (this editor's) load5 59.28 / 16 cpus (370 %, `full`), grok weekly 5 %;
  - result: `pick=hold reason=no box with a sample is below its overflow mark (200% of its high): queue the lane, spawn nothing`.
- So the R7 seats are **queued, not spawned**, and the placer places them when a box drops below its mark. Grok's weekly quota is not the limit; box load is.
- The holder re-reads the pick when it places each seat.
- Row 01 is docs-only: its grok seat reviews after the land (2.7.3).

## 5. Proposed row briefs

One file per row, in the seat dir, each carrying its section 2 row verbatim (R4), its files, NOT-files, test, Kind, R7 seat and wave. The holder enqueues them as they are, filling only the row's own `Topic:` (rulebook 4.3).

| row | brief | wave |
|---|---|---|
| r17-01 | [refactor-round-17-20261206/brief-r17-01.md](refactor-round-17-20261206/brief-r17-01.md) | 1 |
| r17-02 | [refactor-round-17-20261206/brief-r17-02.md](refactor-round-17-20261206/brief-r17-02.md) | 1 |
| r17-03 | [refactor-round-17-20261206/brief-r17-03.md](refactor-round-17-20261206/brief-r17-03.md) | 1 |
| r17-04 | [refactor-round-17-20261206/brief-r17-04.md](refactor-round-17-20261206/brief-r17-04.md) | 1 |
| r17-05 | [refactor-round-17-20261206/brief-r17-05.md](refactor-round-17-20261206/brief-r17-05.md) | 1 |
| r17-06 | [refactor-round-17-20261206/brief-r17-06.md](refactor-round-17-20261206/brief-r17-06.md) | 1 |
| r17-07 | [refactor-round-17-20261206/brief-r17-07.md](refactor-round-17-20261206/brief-r17-07.md) | 1 |
| r17-10 | [refactor-round-17-20261206/brief-r17-10.md](refactor-round-17-20261206/brief-r17-10.md) | 1 |
| r17-08 | [refactor-round-17-20261206/brief-r17-08.md](refactor-round-17-20261206/brief-r17-08.md) | 2, after 07 lands |
| r17-09 | [refactor-round-17-20261206/brief-r17-09.md](refactor-round-17-20261206/brief-r17-09.md) | 2, after 10 lands |

R4 slug check before placing (read at 2026-12-06T23:57Z on `a801d31ee`): `git log origin/master --since="2026-12-01T03:39:05+02:00" --oneline -E --grep='\(r17-'` -> 0. `git ls-remote origin 'refs/heads/review/r17-*' 'refs/heads/wip/*r17*' 'refs/heads/*-r17-*'` prints one head, `review/g-028-r17-seat`: the panel's seat file, not a row; no row branch exists.

## 6. Counts

- Rows: 10. Wave 1: 8 (01-07, 10). Wave 2: 2 (08 after 07, 09 after 10). Wave 3: the editor's close record (the shared doc lines).
- Kinds:
  - `secret`: 3 (03, 06, 07);
  - `simple_coding`: 4 (02, 08, 09, 10);
  - `complex_coding`: 1 (05);
  - `tests`: 1 (04);
  - `specs_and_docs`: 1 (01).
- GCP-mutating rows that stop at the plan: 2 (09, 10). Migration rows: 2 (07, 08), serialised.

## 7. Left out, measured: the input list for the next security round

These are ranked. Each was read on `6b15d2a81`. They are not in this round only because of the cap of 10.

1. **The 101 operator-scope callers that a route can reach** (F1): each one states the key that confines it (an unguessable id, a verified webhook, the session's own human). They land as a column of `operatorCallers` with a gate. The comment on `asOperator` (`api:internal/store/rls.go:340-344`) still names only 5 callers.
2. **The backup bucket 045 can be deleted from.** No retention policy and versioning is off (`iac:045-gcs-db-backups/03-backups-bucket.tf:35-37`); a soft-delete policy (`:39-41`) and `force_destroy = false` (`:33`) soften it (panel N8). The SQL service agent holds `objectAdmin` (`:78-82`): try `objectCreator`. Plan only.
3. **046's retention policy is not locked** (`is_locked = false`, `iac:046-gcs-offsite-backups/03-offsite-bucket.tf:33`). Locking is irreversible: the owner decides.
4. **No customer-managed keys** on the instance or the backup buckets. CMEK on Cloud SQL means recreating the instance: the owner decides.
5. **Public dataset bucket 053** (`allUsers` objectViewer, `iac:053-gcs-public-dataset/03-public-bucket.tf:64-69`): add an IAM condition that limits reads to the published prefixes.
6. **Hub-wide identity tables without RLS** (`password_credentials`, the token tables, `human_keys`, `session_revocations`, `system_events`, `human_pending_emails`): the runtime login can read all of them. Defence in depth with per-human policies. No listing query was shown, and reporting SQL already excludes secret columns and needs FORCE RLS plus `tenant_id`, so this ranks below F10 (panel N3).
7. **`embed_visitor_channel`** (SECURITY DEFINER, `rdb:spool-hub/0172_*.sql:42-49`, `search_path` pinned to `pg_catalog, pg_temp`) takes the tenant as an argument. Its migration revokes EXECUTE from PUBLIC and grants it only to `spool_public_export` (`:48-49`). But `rdb:spool-hub-roles/runtime-grants.sql:21` grants `EXECUTE ON ALL FUNCTIONS IN SCHEMA public` to the runtime role. Whether the runtime role holds it therefore depends on the order the grants file runs in, which is **unverified**: a `has_function_privilege` probe on a test DB decides. Low, below F10 (panel N1).
8. **Reporting SQL builds `EXPLAIN` and `DECLARE CURSOR` by concatenating text** (`api:internal/store/reporting_sql.go:209,389`). The function allow-list is checked after planning, when the planner may already have run immutable functions. Unverified: a probe on a test DB decides.
9. **Plaintext `sync_token`s** (`gcal_connections`, `contacts_sync`) and `google_email`: low risk, so seal them or justify them.
10. **An unescaped LIKE** at `api:internal/store/blocker_issue.go:313` (`from_id LIKE $4 || '@%'`). The escape helper is at `personal_contacts_postgres.go:53`.
11. **The remaining 61 raw-error sites** that row 05 does not cover, if its re-count finds store text in any of them.

## 8. Changes

- v0.1 (c-773, 2026-12-06T20:4xZ): the first draft, measured on `6b15d2a81`.
- v0.2 (c-773, 2026-12-06T21:2xZ): folds the grok panel FAIL of g-028 on `7fcbae771` (msg 839e359d; line check rc 0, docs-only), which the holder sent back (msg b097e4c2).
  - **W1, W2, W3** (R1 wave overlaps): no code row edits `spool-cli-reference.md` or spec 017 any more. Row 01 is the only spec 017 writer in Wave 1. The close record (Wave 3) writes the CLI reference lines of 02 and 03 and every row's FR-SEC status line. Row 09 moves to Wave 2, after 10, so `cnf:all.env.yaml` has one Wave 1 writer (2, Docs; 2.1).
  - **N1:** section 7 item 7 is restated. The migration grants EXECUTE to the export role only; the runtime grant file's `ALL FUNCTIONS` line makes the runtime role's access depend on order, which is unverified.
  - **N2:** the old item 8 is dropped. `0143:80` and `0307:87` already pin `pg_catalog, public, pg_temp`, and CREATE on `public` goes to NOLOGIN roles.
  - **N3, N4, N8:** wording and line cites in items 6, 8 and 2.
  - **N5:** the Spec line keeps `011-spool-project-refactor`; the holder confirmed it.
  - **N6, N7, N9:** confirmations, no change.
  - No count and no sha of 1.2 moved.
- v1.0 (c-773, 2026-12-06T23:5xZ): g-028's grok PASS on v0.2 `92b64df37` (msg 69b819c6, no W; hygiene, `do_check_pre_push` and fleet-rules drift rc 0; line check rc 0, re-run by the holder c-003, msg f7ccfab9).
  - **N1:** the operator policy count is 339 on `3f209f2f` and on `a801d31ee` (origin/master at 23:57Z), 337 on `6b15d2a81`: the two new branches are the USING and WITH CHECK of one policy in `rdb:spool-hub/0356_topic_free_requests.sql` (SPL-7064). Not a W. Row 01 and section 3 say so; the row re-counts on its own start sha.
  - Re-checked on `a801d31ee` (n=1): the 162 callers are unchanged; `git log 6b15d2a81..a801d31ee` on every row file outside `rdb:spool-hub/` -> 0 commits; on `rdb:spool-hub/` only SPL-7064's `0356` migration (rows 07 and 08 take numbers at placement).
  - Section 5: the row briefs are files in the seat dir.

## 9. Consensus

Panel (rulebook 3.2): cross-vendor, so a **grok** seat for this claude plan (agy is out of quota). It sits on `review/c001-refactor-round-17-20261206-db-security-planner`. No row starts before the seat signs the plan sha **and** its review line passes `do_spl_review_line_check` (rc 0).

| seat | vendor | sha | verdict |
|---|---|---|---|
| g-028 | grok | `7fcbae771` (v0.1) | FAIL: W1-W3 (R1 wave overlaps), N1-N9; folded in v0.2 |
| g-028 | grok | `92b64df37` (v0.2) | PASS, no W, N1 folded in v1.0 (msg 69b819c6); line check rc 0 (holder c-003, msg f7ccfab9; seat file `review/g-028-r17-seat` `41605461f`) |
