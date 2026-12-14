# 091: Public dataset export of the Spool Hub workspace (daily bootstrap seed)

**Feature ID**: `091-public-dataset-export` · **Status**: Consensus (v0.5.3)
**Created**: 2026-10-05 · **Author**: c-307 (claude) · **Panel**: g-308 (grok), a-287 (agy), c-288 (claude)
**Topic**: `67b63c88-9de3-40d9-a54e-66aae05e4583` (also `afa6259d…`, `acec3b7f…`)
**Authority**: this file for behaviour and requirements. Status vocabulary: `../README.md` §2.3. Docs only:
this spec builds nothing (`../README.md` §2.4). Build starts only after the Consensus section (§13) says YES.

Builds on, and does not repeat:
- [044 open source](../044-spool-open-source/spec.md) (the export gate FR-OS-001/002: allow-list, fail closed)
- [029 backups](../029-spool-db-backup-health/) and workflow `45_db-backup.yml` (`do_spl_db_backup`,
  `do_spl_db_backup_verify`: restore into a throwaway Postgres and compare)
- [065 release notes table](../065-release-notes-table/spec.md), `do_release_note_link`, `do_release_stable`
- [077 demo users](../077-demo-users/spec.md) (isolation by workspace is the strongest fence, §2.4)

Wording: this spec says **workspace** everywhere. `tenant` appears only where it cites a code identifier
(`tenant_id`, `app.tenant_id`, `tenants`).

## 1. The owner's ask (HUM-10, verbatim)

1. msg `dae6a3fa`: "We need to add the DB exports for only the Spoolhub tenant, which are done on a daily basis,
   with their links to the release notes. This is so that the persons who are checking out the open source would
   be able to also download not only the schemas but also the data of the first tenant of the school, at least on
   a daily basis."
2. msg `356619c8`: "There should be a separate, entirely public bucket for that. Really important: only the
   Spoolhub tenant data should be exported. This has to be verified multiple times: no other internal data should
   be exported."
3. msg `1b49301e`: "This verification that no other data other than the public SpoolHub tenant data is exported
   has to be done separately by AntiGravity, by Grok, and by Claude. Each instance should verify separately that
   there is no internal data from the other tenants other than the SpoolHub tenant."
4. msg `113d2463`: "And only after this is done, then this should be started for implementation. And actually
   published so that anyone checking out the open source project would be able to also download and apply the
   database so that he will get an initial boot with at least one tenant, which is the Spool Hub tenant. All of
   the rest of the data for the creation of the other tenants should not be exported."

In one line: **once a day, an allow-listed, verified slice of the Spool Hub workspace is published as a seed file;
on a fresh database, the repo's migrations plus that file boot a working instance with exactly one workspace,
Spool Hub, and nothing about any other workspace.**

## 2. Today, measured (trunk `65d92246`)

| fact | command or file | result |
|---|---|---|
| the schema is public: forward-only migrations in the repo | `ls csi-spl-rdb/src/sql/postgres/spool-hub/*.sql \| wc -l` | 124 |
| the workspace fence is Postgres RLS, FORCE on every `tenant_id` table | `grep -n 'FORCE ROW LEVEL' csi-spl-rdb/src/sql/postgres/spool-hub/0014_tenant_rls.sql` | line 38 (one generic loop) |
| a session sees one workspace through `app.tenant_id`; an empty setting matches nothing | `0021_rls_fail_closed.sql` | `NULLIF(current_setting('app.tenant_id', true), '')` |
| the other way in is the operator scope `app.rls_scope = 'operator'` | `0014_tenant_rls.sql` line 43 | the export must never set it |
| some tables are estate-wide: no `tenant_id`, no RLS | `humans`, `human_identities`, `password_credentials`, `rbac_*`, `release_notes` | RLS cannot fence them |
| `humans` holds `email` and `display_name` | `0006_users_and_memberships.sql` | a global table |
| `messages` holds the signed envelope twice (`msg` jsonb, `env` bytea, `env_sig`) and `files` | `0001_hub_core.sql` | a column allow-list must drop them |
| DMs are messages with no channel; private channels have `channels.is_private = true` | `0001`, `0002` | the row filter needs both |
| the daily backup exports as the instance superuser, which bypasses RLS | `45_db-backup.yml` header | that path cannot be reused for a public file |
| the backup proves itself by restoring into a throwaway Postgres | `do_spl_db_backup_verify` | the pattern §9.3 reuses |
| terraform steps 045..052 are GCS buckets; 053..058 are free | `ls csi-spl-iac/src/terraform` | next free: `053` |
| stable releases are cut weekly with notes listing the migrations; every deploy mints a `v<X.Y.Z>` tag | `do_release_stable`, `do_release_version` | where the link goes (§7) |

## 3. Principles

1. **A projection, never a dump.** What leaves is built by named queries that each list their output columns; no
   `pg_dump`, no `SELECT *` (a test greps the export code for it). It is an **allow-list** of tables, columns and
   rows (§4); a table, column or row not on it is excluded, including anything a future migration adds.
2. **Three fences, each enough on its own** (§5): a dedicated Postgres login that can only SELECT the allow-listed
   columns; that login's session pinned under FORCE RLS to the listed workspaces; a `tenant_id IN (<the list>)`
   filter in every query. The export fails if any row carries the id of a workspace not on the list.
3. **Fail closed, publish nothing.** A gate failure, a verifier FAIL or a missing verdict means that day is not
   published; the previous file stays the latest.
4. **A pattern list cannot prove absence.** The gate's scans only catch what someone guessed. That is why the three
   verifiers (§8) each use a different method, and why one of them reads the data.
5. **A seed, not a mirror.** The file boots a fresh instance (§9). No member can sign in with a real secret; the
   instance's first admin is created at load time.
6. **Nothing ad hoc.** Every step is a named action plus its test; the buckets are a terraform step; the apply
   needs the owner's go.

## 4. The allow-list (version 1)

Source: the **prd** workspaces **`t1`, `spool` and `demo`**, their ids read from cnf as a list
(`env.public_dataset.workspace_ids`), never a literal. Owner HUM-10, t1 topic `e2c0e6b4-5479-472c-9c4d-bc1929ef959c`
(SPL-3808):

- msg `c72b919b-2d78-4f72-9281-ff8353f0c457`: "make sure the open source aimed data export for the spool-hub does
  include only the data from the t1 , spool and demo workspaces"
- msg `c68e6073-44cc-4b8f-aff8-80536067f281`: "make sure it does not include any data of users - except my admin
  account ( I hope the password is crypted ) ."
- poll msg `823be927-b655-4e4c-b978-554d9620c9fc`, answer msg `afb3d81d-42dc-4b3e-86ca-8d30be309b5d`: "A — t1,
  spool and demo, as you wrote".

This replaces the 2026-10-13 rule (topic dd1fdead: public exports "should contain only the data from the spool
tenant"), which had replaced `t1` alone (SPL-1687). Every other workspace stays private. Dev lists the same three
(all three are rows of dev's `tenants`, `do_spl_db_query` 2026-10-27); nothing on dev is public.

No data of any user: §4.2 stands unchanged. The owner's admin account appears like every member, as its `HUM-n`
id only (§4.3: `display_name` = `human_id`, `email` NULL). No password leaves the database in any form: the
stored one is an argon2id hash (`password_credentials.password_hash`, rdb 0009 `CHECK (password_hash LIKE
'$argon2id$%')`), and `password_credentials` is on the never-exported list. A loaded seed gets its own first admin
(§9.1).

Every fence covers exactly the list: the RESTRICTIVE policy reads the set `public_export_workspace` (rdb 0239,
one row per listed workspace, written by `do_spl_public_export_role`), fence 3 filters on the list, and the gate
fails a row of any other workspace (§5.5 item 2). The store test `TestPublicExportOutputListedWorkspacesOnly`
(`csi-spl-api/src/go/spool-hub-api/internal/store/public_export_output_test.go`) checks the output: as the real
export login it reads every column it is granted, with a fourth workspace and two people with an e-mail, a real
name and a password hash present, and finds none of them.

### 4.1 Rows and columns that ARE exported

| table | rows | columns | transform |
|---|---|---|---|
| `tenants` | the rows of the listed workspaces (§4) | `tenant_id`, `display_name`, `created_at` | `root_pubkey` NOT exported; the loader generates a new key (§9.1). `billing_status` written as `internal`, `plan_id` as `default` |
| `channels` | `is_private = false AND deleted_at IS NULL AND archived_at IS NULL` (archived channels out, §11 Q9) | `channel_id`, `name`, `description`, `created_by`, `created_at` | `created_by` is a member or agent id (§4.3) |
| `messages` | `channel` in the exported channels; no message of an **archived task** (0065: `archived_at` sits on the card and means the whole task, so every message sharing an archived row's `task_id` is out); the thread's root message also in an exported channel; `expires_at > now()`. A message whose `from_id` or `to_id` is a `HUM-n` that is not a member of a listed workspace is dropped and counted (no person is invented for it) | `msg_id`, `task_id`, `parent_task_id`, `channel`, `ts`, `from_id`, `to_id`, `kind`, `body`, `is_parent`, `received_at`, `expires_at` | `from_box` / `to_box` set to one synthetic box id; `msg`, `env`, `env_sig`, `files`, `typed_by` NOT exported (§11 Q6) |
| `humans` | members of a listed workspace who author or are the addressee of an exported message (membership alone is not enough) | `human_id` | `display_name` = `human_id`; `email` NULL; `disabled_at` NULL |
| `tenant_memberships` | the listed workspaces' rows of the humans above | `tenant_id`, `human_id`, `role`, `created_at` | `role` forced to `member`; `admitted_by` = `seed` |

RBAC roles and permissions are not exported: the migrations seed them. `release_notes` is not exported either: it
is estate-wide text with no workspace column; a fresh checkout fills it from the public git history through the
existing ingest (065), and §7 links the seed from the notes, as the owner asked.

Topics are not a table: a topic is a `task_id` thread, so it comes with its messages.

Specs and help are not in the database: they are Markdown in the repo (`csi-spl-doc`), public with the code, and
the manifest links them at the export's version. Workspace docs (spec 075 Phase 2) live in a per-workspace bucket,
not the database, and are out of v1 (§11 Q4).

### 4.2 Never exported (the gate refuses these whatever an allow-list says)

Emails and any other contact data; real names (members become their `HUM-n` id); `password_credentials`,
`human_identities`, `human_keys`, sessions, `tenant_invites`, `email_verification_tokens`,
`password_reset_tokens`, `agent_join_tokens`; tokens, keys and signatures of any kind (`root_pubkey`, `pins`,
`pins_history`, `env`, `env_sig`); DM links (`messages.ref_task_id`, `messages.mirror_of`, 0112), each a C3
`withheld` entry; IPs and user agents; DMs (`channel IS NULL`) and private channels; files and
`files` columns; auth, audit and telemetry tables (`operator_audit`, `human_events`, `flow_events`,
`wui_perf_samples`, `member_activity`); payment and seat tables; fleet tables (`fleet_*`, `boxes`, `box_stats`,
`roster`, `deliveries`); archived tasks and archived channels (hidden on purpose); message revisions (an earlier version may hold what an edit removed); issues (§11 Q5);
the channel of the dataset topic (§5.6); and **every row of every other workspace**.

**Personal data, EVER NEVER** (owner HUM-10, csitea eaf71db0, msgs e29398ff and 060e88bf, v0.5.3; SPL-5789): no
contact, note, calendar entry, payroll, hours, identity, e-mail or credential row of anyone is exported. The gate refuses it by **table name, in
its own code, whatever any allow-list file says** (`PERSONAL_TABLES` and `PERSONAL_PREFIXES` in
`csi-spl-orc/src/bash/scripts/public-dataset-gate.py`, gate C3 `personal data, never exported`), so an allow-list
edit cannot lift it and the allow-list file and its version stay unchanged (§4.5):
- every table of schema `personal` (rdb 0168: `contacts`, `contact_photos`, `notes`, `note_items`, `note_links`,
  `settings`, `profile`, `hours_receipts`, `receipt_due`), by name, and **any later one with no edit**: the gate's
  live catalog read lists every `personal` table as `personal.<t>` and the gate refuses each of those names;
- every name that starts with `personal.`, `contact`, `calendar`, `gcal`, `note`, `hr_` (people, names, rates, tax
  cards, payslips), `hours_` (a member's hours and their notes), `human_` (identities, keys, pending e-mails, links,
  status, events; the exported `humans` table does not match), `password_` or `email_verification`;
- `contacts_sync`, `calendar_events`, `calendar_guests`, `gcal_connections`, `gcal_event_map`, `tenant_invites`,
  `agent_join_tokens`.

These are the families the code covers. A copy of personal data under a new, innocent public table name matches no
name rule; the default deny of an unlisted table, C2 and C4 are the backstop there.

The test (`csi-spl-orc/src/bash/tests/public-dataset-gate.tst.sh` cases 4p and 15) measures the tables of every family
above from the migrations, so a new migration's table is checked without a test edit.

### 4.3 Member ids

A member is published as the `HUM-n` id the workspace already shows, nothing else. Agent ids (`c-NNN` and the like)
are product ids and stay. The mapping is identity: no pseudonym table that could itself leak.

### 4.4 Withheld columns that the schema requires (seed-load NOT NULL)

The tables carry far more columns than §4.1 exports (measured from the migrations, multi-line `ADD COLUMN`
included: `messages` gains 30 columns after 0001, `tenants` 24, `humans` 15, `tenant_memberships` 5; a single-line
grep finds about half of them, which is why gate C3 reads the live catalog, not a grep). A withheld column with a
default simply takes its default on load (the `COPY` names its columns). A withheld column that is `NOT NULL` with no
default gets a **fixed constant emitted by the projection, never read from the database**. It is never derived from the
stored `msg`, `env` or `env_sig`, not even a trimmed copy; the C5 canaries planted in those three columns prove it:

| column | constant | why |
|---|---|---|
| `messages.msg` | the v:1 object rebuilt from the exported public columns only (`v`, `msg_id`, `task_id`, `ts`, `from`, `to`, `kind`, `body`, `files: []`), no `sig` | the stored object holds the original addressing, files and signature (L3 in the claude opinion) |
| `messages.env` | empty bytea | the signed envelope is never exported |
| `messages.env_sig` | empty string | as above |
| `messages.from_box`, `to_box` | the synthetic box id `seed` | box names are estate data |
| `tenants.root_pubkey` | 32 zero bytes | the loader replaces it with the new key in the same transaction and refuses to commit while it is zero (§9.1) |

Withheld by name, beyond §4.2: `messages.ref_task_id` and `messages.mirror_of` (0112: they point at DMs),
`moved_from_channel` / `moved_from_parent` / `moved_from_task` (may name a private channel), `responsible`,
`handled_*`, `claim_n`, `locked_until`, `edited_by`, `kind_set_by`, `typed_by`, `search_tsv` (the loader's
migration-level trigger or a rebuild recomputes search from `body`); every per-person preference column of `humans`;
`tenant_memberships.settings`, `channel_order`, `last_active_at`, `access_until`; every `tenants` column except the
three in §4.1. A channel copy of a person's DM answer (a row with `mirror_of` set) is a channel row and follows the
channel's rule; only its link to the DM is withheld.

Build note (c-288): in the lobby, `archived_at` marks one row, not a task, so the archived-task rule drops the whole
lobby thread. That is the safe direction; narrowing it needs its own canary first.

### 4.5 Changing the allow-list

The allow-list lives in ONE file (`csi-spl-orc/cnf/public-dataset/allow-list.v<N>.yaml`), versioned in its name,
and matches §4.1 and §4.4. It classifies **every** column of every listed table as `public` or `withheld`; a live column in
neither list (a later `ADD COLUMN`) fails the export and its CI test (gate C3), so a new column is a red gate, not
a silent leak. A change is a spec change first (this section, a panel review), then the file, and bumps `N`.
The verifiers check against this section, not the file (§8).

## 5. The export (`do_spl_public_dataset_export`, csi-spl-orc)

### 5.1 Fence 1: a login that cannot read anything else

A new Postgres role `spool_public_export`: `LOGIN NOSUPERUSER NOBYPASSRLS NOINHERIT`, not a table owner, never
granted the operator scope. It holds **column-level** `GRANT SELECT (<cols>) ON <table>` for exactly the §4.1
columns and nothing else, so a query naming any other column fails in Postgres itself. The grants are a file in
`spool-hub-roles/`, generated from the allow-list file, with a store test that pins the two equal. It is not the
migration owner (`spool_hub`): ownership would defeat FORCE RLS. Its password is a Secret Manager secret seeded by a
named seed action, like the other `spl-*-secret-seed` actions.

**Filter columns** (SPL-4704, ruled by the orchestrator, c-001 msg 875d406b). Postgres needs SELECT on every
column a `WHERE` names; a column only an RLS policy names needs none. With grants on the §4.1 columns alone, §5.3
could not be written: `channels` and `messages` carry no granted `tenant_id`, so `WHERE tenant_id = $1` fails, and
neither do the row-rule flags of §4.1. So the allow-list adds a per-table `filter` list, granted with the public
columns: `channels` (`tenant_id`, `is_private`, `deleted_at`, `archived_at`) and `messages` (`tenant_id`,
`archived_at`). These are metadata, not content. Each is also `withheld`: the flags are never emitted, and gate C3 refuses
any of them in the file except `tenant_id`, which a row needs to name its workspace (§5.5 item 2). The generator
refuses a filter column that is public, not withheld, or a §4.2 column. The store test `TestPublicExportGrantsLive`
reads each filter column as the login, then checks that every other live column of a listed table is refused, one
query per column.

### 5.2 Fence 2: FORCE RLS pinned to the listed workspaces

The export reads one listed workspace per transaction, and each starts with `SET LOCAL app.tenant_id = <that
id>`; `app.rls_scope` is never set.
FORCE RLS (0014, fail closed since 0021) hides every other workspace's row from this role even if a query forgot
its filter. Estate-wide tables (no RLS) are read only through the joins in §4.1, never whole.

The operator policy applies to every role, and any login can set `app.rls_scope` for its own transaction, so
"never set it" alone would leave fence 2 one statement away from every workspace. Fence 2 therefore also carries a
**`RESTRICTIVE` policy `public_export_scope`** on every exported `tenant_id` table, `TO spool_public_export` only:
`tenant_id IN (SELECT workspace_id FROM public_export_workspace)`, a table of one row per listed workspace (rdb
0239; it held one row under 0126) that this role can read and cannot write. Restrictive policies are AND-ed with the
permissive ones, so even with the operator scope set the role sees only the listed workspaces. The hub's roles are
not this role and are unaffected. The §9.3 fence test sets the operator scope on purpose and must still see only
them.

### 5.3 Fence 3: the explicit filter

Every query carries `WHERE tenant_id = $1` (or joins through a row that does). After the read, every emitted row's
`tenant_id` is compared with the listed ids; one row of another workspace = FATAL, nothing written.

### 5.4 Where it runs

On the GitHub-hosted runner through the Cloud SQL proxy as `spool_public_export` (the env key opens the proxy
only). Unlike the backup, rows transit the runner, but only rows the three fences let out, which are meant to be
public. The output goes to the PRIVATE staging bucket (§6), never straight to the public one.

### 5.5 The gate (fail closed, before staging)

1. **Shape (C3)**: every table and column in the file is a `public` column of the allow-list; every live column of a
   listed table is classified; anything else = FATAL.
2. **Workspace (C1, C2)**: no `tenant_id` outside the list; `tenants` has exactly one row per listed workspace;
   with more than one listed, every table but `humans` carries `tenant_id` (a row names its own workspace, so the
   same channel id in two of them is two rows); every exported row is re-read on a second connection pinned by
   RLS alone (no filter), once per listed workspace, and must be found there by (workspace, key), so no row was
   read around RLS.
3. **Content scan (C4)** of the whole file: e-mail addresses, IPv4/IPv6 addresses, JWTs, PEM blocks, cloud, Slack and
   GitHub token shapes, `iam.gserviceaccount.com`, gitleaks with the repo's config, and every other workspace's id
   and display name, matched as whole words. One exception (owner HUM-10, answer A, msg a72d7e73; SPL-3671):
   the id `system` of the built-in docs workspace is a plain word, so it is not matched in a message body
   (`BODY_WORD_IDS` in `csi-spl-orc/src/bash/scripts/public-dataset-gate.py`); its display name is, and the id is
   still matched in every other column. Those names are read by a **separate step** whose only grant is
   `SELECT (tenant_id, display_name) ON tenants` under the operator scope (the export role cannot, by design); it
   writes the list, and its lower-cased sha256 list for the grok lane (§8.2), to private staging only. Neither list
   is ever published (short names are guessable, so their hashes are reversible): both are deleted when the
   candidate is published or dropped, and the publish step proves they were not copied. A hit in a **message body** removes that message
   and counts it in the manifest by class; a hit anywhere else = FATAL. After removal the scan runs again and must
   be clean (§11 Q3: drop or fail).

   **Customer strings (owner HUM-10, csitea topic b996e0e5, msgs 294d0522 and bac75a85; SPL-5124).** The C4 scan also
   matches the customer list, class `customer-string`: ticket-key prefixes (`key:`, the hyphen form only: the prefix in its listed
   case, a hyphen (ASCII, U+2010 or U+2011) and a letter or digit; SPL-7910), domains (`domain:`, every host under it, any case) and server names (`server:`, whole words, any case). The list is the
   `customer_strings` section of the private overlay (`csi-spl-doc/doc/md/private-overlay.md`), never in git; the
   runner reads it from the overlay file written from the secret `SPL_PRIVATE_CNF_YAML`. The scan also reads each value with
   percent encoding, literal `\n` or `\/`, and defanged dots undone. A missing or empty section,
   an overlay that is not valid YAML, or one malformed line (the reader's form check, not only a bad entry), fails the day. A body hit drops the message as above and counts against
   `body_drop_cap_pct`; a hit anywhere else = FATAL. Output names the class and the row key, never the value (§5.6).
   A prefix can be a common word, so the key's other forms are not matched (SPL-7910; this narrows the "any such string" of
   msg 294d0522 for `key:` only): matching any case and at most one separator hit about 5972 of 127773 messages on prd (4.7%, SPL-7842,
   overlap not removed), above the 1% cap, so the day would fail.
   Known limits, not matched today (invented prefix `QZX`): another case (`qzx-12`), no separator (`QZX12`), any separator but a
   hyphen (`QZX_12`, `QZX 12`, `QZX:12`, `QZX.12`, `QZX/12`, `QZX+12`, `QZX#12`, `QZX=12`, `QZX~12`, an en dash), two or more (`QZX--12`, `QZX - 12`), `(QZX)-12`, the HTML entity `QZX&#45;12`, `QZX\u002d12`, `\x2F`, percent nesting
   deeper than 3, zero-width and full-width characters, `[dot]`, the ideographic full stop.
   A ban list proves only what it names, so `do_spl_public_dataset_customer_check` (read-only) reads the channels of
   the overlay's `customer_channels` for URL hosts and ticket prefixes and fails, with counts only, on one that is in
   neither `customer_strings` nor `customer_ignore`; it does not detect a server name outside a URL, and its OK line
   says so. `do_spl_private_overlay_merge` writes one of the three sections `customer_strings`, `customer_ignore`,
   `customer_channels` into the overlay on its master box, and refuses any other.
4. **Canaries (C5, CI)**: the CI fixture (§9.3) plants a unique marker string in each of: a second workspace with a
   channel of the SAME `channel_id` as a public one; a private channel; a DM; a reply in an archived task; an
   archived channel; a message revision; the `msg`, `env`, `env_sig` and `files` of a public message; the e-mail of
   a human who is a member of both workspaces; an invite; a box name; any marker
   in the file = FATAL. This proves absence by planting what must be absent, which a ban list cannot.
5. **Size sanity**: row counts within ±50% of the previous file unless the allow-list version changed, or there is no previous file (the first one); else FATAL
   (a mass drop or mass add is a defect until someone explains it).

### 5.6 CI is public: logs name classes, never content

The repo and its GitHub-hosted runner logs are public. Gate and verifier output names only the table, the primary
key and the class of a hit, never the matched text. No `upload-artifact` of the candidate or of either name list,
no `set -x` in the export, gate or publish steps; a workflow test checks for both. The verifier's post on the dataset
topic (§8.3) is verifier output too: class and key only. The channel that topic lives in is on the never-export list
(§4.2), configured by cnf.

### 5.7 The file

- `spool-hub-public-<YYYY-MM-DD>-v<X.Y.Z>.sql.gz`: plain SQL, data only (`COPY ... FROM stdin`), tables in FK
  order. `<X.Y.Z>` is the version prd's hub reports on `/version` at export time, so the file matches that
  version's migrations.
- `<same name>.manifest.json`: the file's sha256, the version and its commit sha, the migration head, the
  allow-list version and its sha256, row counts per table, the rows removed by class (§5.5 item 3), the link to that
  version's release note, and once published the three verdicts (§8).

## 6. Storage: terraform step `053-gcs-public-dataset` (csi-spl-iac)

| bucket | cnf key (no literal name in this spec) | access | content |
|---|---|---|---|
| public | `env.steps."053-gcs-public-dataset".public_bucket_name` | uniform access, `allUsers` object viewer, used for this dataset only | published files, manifests, verdicts, `latest.json` |
| staging | `env.steps."053-gcs-public-dataset".staging_bucket_name` | private; the export SA writes, the verifier lanes read and write `verdicts/` | the day's candidate and its verdicts |

- **Two service accounts, no account does both** (made by the step): the **export** SA reads the database (the
  proxy) and writes staging, and cannot write the public bucket; the **publish** SA reads staging and may only
  **create** objects in the public bucket (plus `latest.json`), and has no database access. Names are dated, a
  published file never changes. Removal is by lifecycle rule or by the take-down action (§10).
- **The publish SA's delete on staging** (SPL-5006 W3, owner go t1 80e54ed8 msg 116787fe): a project custom role
  (cnf `publish_delete_role_id`) holding `storage.objects.delete` alone, bound on the staging bucket with an IAM
  condition on the cnf `publish_delete_prefixes` (`candidates/`, `verdicts/`), so the publish removes the name lists
  and drops a candidate past its ttl; no other staging object and nothing in the public bucket. The step README
  (`csi-spl-iac/src/terraform/053-gcs-public-dataset/README.md`) section 2.1.
- **Retention** (a lifecycle rule in the step, numbers in cnf): daily files 30 days; the file a stable release
  links (§7) is copied under `stable/` and kept 365 days (§11 Q2).
- `latest.json` (the one overwritten object, `Cache-Control: no-cache`) names the newest published file.
- The step runs through the tf-runner (`make do-tf-plan`, then `make do-provision` with the owner's go). Both envs
  get it: dev's buckets carry dev's Spool Hub workspace to test the pipeline; only prd's is linked from releases.

## 7. Links to the release notes

- **Manifest to note**: each manifest carries `do_release_note_link` of its version.
- **Note to file**: the weekly stable release (`do_release_stable`, workflow 55) gains a "Data" section linking the
  newest published file whose version is at or below the stable commit, next to that release's migrations (the
  schema). The README's self-hosting section links `latest.json`.
- No per-commit release note row changes: one file a day against ~5 deploys an hour; the version in the file name
  is the join.

## 8. Verification: three independent verifiers, publish only on 3/3 PASS (owner msg 3)

### 8.1 The lanes

Every day, after the export stages a candidate, three verifier lanes check the SAME staged file, bound by its
sha256: one **agy** (`a-NNN`), one **grok** (`g-NNN`), one **claude** (`c-NNN`). Each gets the staged file's URI and
sha256 and this spec, nothing else: no access to the export action's code or allow-list file, no view of the other
verdicts before writing its own, no write access to the public bucket.

### 8.2 What each checks (different methods on purpose)

| lane | method | checks |
|---|---|---|
| **claude** | **structure**: restore into a throwaway Postgres at the file's migration head | every table and column against §4.1 as written here; `tenants` has exactly the rows of the listed workspaces; no row with another `tenant_id`; every §4.2 table empty; `humans.email` all NULL and `display_name = human_id`; no DM, no private channel (cross-checked against the live channel list read as `spool_public_export`) |
| **grok** | **content**: its own scanners, written by that lane, not the gate's | every string token of the file against its own patterns for contact data, credentials and keys; gitleaks default rules; a list of **sha256 hashes** of every other workspace's id and display name, lower-cased, from the names step (§5.5 item 3; the verifier never sees the names in clear, and the list is never published) |
| **agy** | **reading**: a human-style review | a stratified random sample of at least 200 messages (every channel, every day present) plus every message new since the previous published file, read for what no pattern finds: another workspace or a customer named in prose, a quote from a private channel or DM, an internal host, path or credential described in words; and a shape diff against the previous file (new table, column or channel) |

Every lane reports `n` for each check. The reading lane's sample is evidence, not proof: principle 4 applies to it
as to a pattern list. The proof that no other workspace's rows were copied is the structure lane, C2, C5 and the
restrictive policy (§5.2). A FAIL names the row (table, primary key) and the class, never the matched text. A lane may add checks; none may drop the ones above.

### 8.3 The verdict file

`verdicts/<sha256>/<lane-kind>.json` in staging: `{v:1, file_sha256, lane_id, lane_kind (agy|grok|claude),
method, checks:[{name, n, result, detail}], verdict (PASS|FAIL), ts, hub_msg_id}`. The lane also posts the same
verdict as a spool message on the dataset topic from its own id; `hub_msg_id` is that message, carried in the box's
signed envelope like every hub message. This is a superset of the agy opinion's attestation (§3.3 there): `artifact_sha256` = `file_sha256`,
`verifier` = `lane_kind` plus `lane_id`, `timestamp` = `ts`, and its named checks are entries of `checks` with an
`n` (rows or tokens examined) so a PASS states how much it looked at. The three are consolidated into the published
manifest (§5.7); the file layout stays date plus version (§5.7), as the owner's brief asks.

### 8.4 Enforcement (`do_spl_public_dataset_publish`)

Publishes only when, for the candidate's sha256: three verdict files exist; their `lane_kind`s are exactly
{agy, grok, claude}; their `lane_id`s are distinct and match their kind's prefix; each says `PASS`; each
`hub_msg_id` resolves to a hub message from that `lane_id` carrying the same sha256 and verdict. Then a server-side
copy of the file, the manifest (with the verdicts) and the verdicts to the public bucket, then `latest.json`.
Anything less = nothing published, and a note on the dataset topic names what is missing. A candidate not published
within 24 h is dropped.

Residual risk, stated: this proves that three lanes of three kinds posted PASS, not which model ran inside a lane.
That trust is the fleet's lane registry, as for every other agent action.

## 9. The bootstrap seed: load and test

### 9.1 Loading (`do_spl_public_dataset_load`, csi-spl-orc; one command)

`SEED_FILE=<path or URL> SEED_ADMIN_EMAIL=<email> ./run -a do_spl_public_dataset_load`

1. Fetches the file and its manifest; checks the sha256; refuses a manifest without three PASS verdicts.
   Refuses any statement in the file other than `COPY ... FROM stdin` blocks and their data: no DDL, no `SET`, no
   function bodies. Each `COPY` target must be a §4.1 table and its column list exactly that table's public columns
   plus the §4.4 constants; any other target (a credential table is still a `COPY`) refuses the whole file. The schema comes from the repo's migrations, never from the file.
2. Refuses unless the target database is at the manifest's migration head (`spool migrate` first; a mismatch
   names the release to check out) and holds **no
   workspace row**: the seed is for a fresh database only, never a merge.
3. Loads in one transaction under the operator scope, the empty-database check of step 2 inside that same
   transaction, then checks: one workspace; counts equal the manifest. (Built for one workspace, T010; a seed of
   the §4 list of three needs the loader to take a set: its own task, T019.)
4. Creates the instance's own secrets: a new workspace root keypair (the private key written to the operator's
   path, mode `0600`, never into the database), and the **first admin**: a new human (`humans_seq` set past the
   highest loaded `HUM-n`), membership role `owner`, a native password credential for `SEED_ADMIN_EMAIL` with a
   generated password printed once.
5. Prints how to sign in.

### 9.2 What replaces the stripped credentials

No loaded member has an identity, password, key or e-mail, so no one can sign in as a member of the real workspace;
loaded members stay only as authors of their messages. The one principal that can sign in is the admin from step 4.
The real box keys (`pins`) are not exported, so no real box can talk to a seeded hub.

### 9.3 Tests

| test | where | proves |
|---|---|---|
| seed round trip | CI on every PR touching the export, the loader or a migration: a fresh Postgres service, `spool migrate`, a **synthetic** two-workspace fixture, export, load into a second fresh Postgres, boot the hub, sign in as the seeded admin | the loader; the fences (the second workspace never appears); sign-in works with no real member's credentials |
| fences | store tests on Postgres: `spool_public_export` cannot read a non-allow-listed column, and sees no other workspace with or without the filter | §5.1, §5.2, §5.3 each on its own |
| grants equal allow-list | store test | §5.1 |
| the published file boots | scheduled, daily after publish: the round trip from `latest.json` | the published artifact, not only the code |
| the gate catches plants | gate tests with a planted e-mail, token, other workspace's name, extra column, unclassified column, extra workspace row | each §5.5 class fails closed |
| canaries (C5) | the round-trip fixture carries the §5.5 item 4 markers | none reaches the file |
| no `SELECT *`, no `pg_dump` | a grep test over the export code | §3, principle 1 |

## 10. Operations

- **Schedule**: a new workflow (next free number), daily, after the 00:17 backup slot: export to staging (prd and
  dev), dispatch the three verifier lanes (prd, and dev whenever dev holds real workspaces), publish on 3/3 (§11 Q7).
- **Kill switch**: cnf `env.public_dataset.enabled`, default `false` until the owner's go; `false` = the workflow
  says so and exits 0.
- **Take-down**: if something wrong is found after publishing, a named action deletes that file from the public
  bucket and points `latest.json` at the previous good one (a delete: the owner's go). A downloaded copy cannot be
  recalled, which is why §8 runs before publishing.

## 11. Open owner questions

| # | question | recommendation |
|---|---|---|
| Q1 | **Members' consent**: are the Spool Hub workspace's members told that their public-channel messages (under their `HUM-n` id) are published daily, and can a member opt out? | not decided by the panel. a-287 suggests a notice in the public channels plus an opt-out; if opt-out exists, an opted-out member's messages are dropped by the export and counted in the manifest |
| Q1b | Members appear as `HUM-n` only. May Spool Hub members' real display names be public instead? | no: `HUM-n` only |
| Q9 | Archived channels (0092): out of the dataset, like archived tasks | yes, out |
| Q2 | Retention: 30 days for daily files, 365 days for the stable-linked copy | yes |
| Q3 | A scan hit in a message body: drop that message and publish the rest, or fail the whole day | drop and count; fail the day if more than 1% of messages are dropped |
| Q4 | Workspace docs (spec 075 Phase 2 bucket) in the dataset | not in v1 |
| Q5 | Issues (the workspace's tracker) in the dataset | not in v1 |
| Q6 | Loaded messages carry no signed envelope; accept that they are history only (shown, never re-delivered) | yes; the build measures the hub's behaviour first |
| Q7 | Three verifier lanes every day is ~3 agent sessions a day. Keep it daily (the owner's words), or daily gate plus each vendor's verifier script (written once by that lane, run in CI), with the three lanes re-verifying on any allow-list or schema change and weekly. Dev: gate only? | split panel: a-287 and the author keep daily lanes for prd (the owner's words); c-288 proposes lanes on the first publish and on any allow-list, export-code or migration change, machine gates alone otherwise. Dev publishes on the gate alone only while its Spool Hub workspace is synthetic; a dev database holding real workspaces uses the same three lanes |
| Q8 | Go for the terraform apply of step 053 and for `env.public_dataset.enabled: true` on prd | the owner's go each, once the build is green |

## 12. Functional requirements

| FR | requirement | severity |
|---|---|---|
| FR-PD-001 | Allow-list only (§4.1); §4.2 never, enforced by the gate whatever the allow-list says | must |
| FR-PD-002 | Three fences (§5.1-§5.3), each tested on its own | must |
| FR-PD-003 | The gate (§5.5) fails closed; the export never writes to the public bucket | must |
| FR-PD-004 | Separate public bucket and private staging, step `053-gcs-public-dataset`, names from cnf, retention rule | must |
| FR-PD-005 | Daily file named with date and version; manifest with sha256, counts, links | must |
| FR-PD-006 | Three verifier lanes (agy, grok, claude), methods §8.2, verdict files §8.3, publish only on 3/3 PASS §8.4 | must |
| FR-PD-007 | One-command loader on a fresh database; first admin at load time; no real secret loaded | must |
| FR-PD-008 | CI round trip and daily boot of the published file (§9.3) | must |
| FR-PD-009 | Release note links both ways (§7) | should |
| FR-PD-010 | Kill switch and take-down action (§10) | must |

## 13. Consensus

**YES: consensus reached at `51b40dca` (v0.4.0)**, over three rounds on topic `67b63c88`. The owner's panel rule
(c6daa209: at least 1 agy, 1 grok and 2 claude) is met. Build may start (tasks.md is a separate lane); Q1-Q9 and Q1b in §11 stay the owner's.

| lane | kind | role | verdict | where |
|---|---|---|---|---|
| c-307 | claude | author | YES at `51b40dca` | this file |
| c-288 | claude | reviewer | YES at `b76c46b2`, re-signed YES at `51b40dca` | `claude-opinion.md` at `71b9af0d`; topic msg `e4fd745c` |
| g-308 | grok | reviewer | YES at `51b40dca` | `grok-opinion.md` at `689b6e53`; topic msg `623efb09` |
| a-287 | agy | reviewer | YES at `51b40dca` | `agy-opinion.md` at `4ff58441`; topic msg `fa240653` |

What the panel changed, by round:

| round | from | change |
|---|---|---|
| 1 | c-288 | projection, never a dump; every column classified (C3); RLS re-read (C2); canary fixture (C5); export and publish SAs apart; loader takes `COPY` only; public-CI logging rule; names step whose list is never published; archived tasks and channels out |
| 1 | a-287 | withheld NOT NULL columns get fixed constants so the seed loads (§4.4); DM links withheld; attestation fields mapped (§8.3) |
| 2 | g-308 | restrictive policy so fence 2 holds with the operator scope set; `COPY` targets limited to §4.1; `release_notes` out of the seed; six edge rules |

Disputed and left to the owner, not blocking: Q7 cadence (c-288's change-triggered option recorded beside the
panel's daily lanes); Q1 consent (a-287 suggests a notice plus an opt-out).

## 14. Version log

| version | date | change |
|---|---|---|
| v0.1.0 | 2026-10-05 | first draft for the panel (c-307) |
| v0.5.3 | 2026-11-17 | §4.2 personal data, EVER NEVER: every `personal` schema table (a new one too, from the live catalog), contacts, notes, calendar, hr, hours, human_, password and e-mail-token tables refused by name in the gate's code, whatever the allow-list says; the allow-list file is unchanged, so its version stays 1 (SPL-5789, owner msgs e29398ff, 060e88bf) |
| v0.5.2 | 2026-11-08 | §5.5 item 3: the customer list, a C4 class fed by the private overlay, fail closed, with its completeness check (SPL-5124, owner msgs 294d0522, bac75a85) |
| v0.5.1 | 2026-11-03 | §5.1 filter columns: §5.3 could not be written under §5.1, because the login held no `tenant_id` or row-rule flag on `channels` / `messages`. The allow-list gets `filter` lists, granted; only `tenant_id` of them is emitted, §5.5 item 2 (SPL-4704, c-001 ruling 875d406b) |
| v0.5.0 | 2026-10-27 | owner HUM-10 (t1 e2c0e6b4, msgs c72b919b, c68e6073, poll answer afb3d81d): the export holds the workspaces t1, spool and demo, a cnf list; fence 2 reads a set (rdb 0239); the gate keys rows by (workspace, key); §4.2 unchanged (SPL-3808) |
| v0.4.1 | 2026-10-05 | §13 consensus recorded; no requirement changed |
| v0.4.0 | 2026-10-05 | round 2, g-308: restrictive policy for the export role (fence 2 holds with the operator scope set), loader COPY targets limited to §4.1, `release_notes` out of the seed; non-member ids dropped, expired out, first file skips size check, reading lane `n`, dev lanes when real, topic post class-only and its channel never exported |
| v0.3.0 | 2026-10-05 | round 1, a-287: §4.4 withheld NOT NULL columns get fixed constants, 0112 DM links withheld, the full measured column count, Q1/Q7 panel positions |
| v0.2.0 | 2026-10-05 | round 1: c-288's points (projection, C2/C3/C5, archived tasks and channels out, publish SA, loader statement whitelist, Q1b; R1-1..R1-5: public-CI logging rule, the names step, hash list never published, canary list, Q9) |
