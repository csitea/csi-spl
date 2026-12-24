# 194 Workspace Google Drive upload

Version v0.2.2 (2026-12-23), owner decisions recorded from poll `b9a1142c` (msg
`327915c1-fe4b-44ba-9287-2c3baabfa553`). Built so far: row B1's code only and
row B3 (section 8); no GCP resource or key was made, no Google API was called.

Source: the owner's topic in the csitea workspace, channel `#csi-legal`,
`topic:32f85fd8-ed3f-4cc2-95f6-431b2bfbcd0d`. Issue: SPL-6398 (v0.1), SPL-8695
(v0.2), epic SPL-2750. Sibling: [149 Google Calendar connect](../149-google-calendar-connect/spec.md)
(the only Google integration on master; it is per-member OAuth, this one is a
per-workspace service account).

Number: 194. `git ls-tree --name-only origin/master csi-spl-doc/specs/` ends
at `192-agent-login-from-wui`; 193 is used by the review branch
`review/c-774-spl6375-skills-per-kind` (`193-skills-per-agent-kind`), and no
other `review/*` branch adds a spec folder at 193 or above (all 360 checked
with `git ls-tree`).

Paths used below:

- `api/` = `csi-spl-api/src/go/spool-hub-api/`, `hub/` = `api/internal/hub/`
- `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`
- `cnf/` = `csi-spl-cnf/csi-spl/`, `tf/` = `csi-spl-iac/src/terraform/`

Every `file:line` was read on origin/master `a626af26c` with `grep -n` or
`sed -n`. A claim about Google's own behaviour that was not tested is marked
"unchecked, I believe". This spec says **workspace**; **tenant** appears only
in code identifiers.

Placeholders: `<DRIVE_ROOT_FOLDER_ID>` (the folder the owner named, msg
c733355a; it lives in the workspace settings, never in git), `<SA_EMAIL>`
(the new service account), `<WS>` (a workspace id, e.g. `csitea`).

## 0. The owner's ask, verbatim (HUM-10, 2026-11-24)

- 8585027d: "create the programatic means to upload files uploaded here to
  the google drive of the csitea"
- 9fca2272: "for eample this document needs to be uploaded to the google
  drive ..." (a PDF, 805043 bytes, file_id `e5a0537e...3889`)
- c733355a: "it should up here https://drive.google.com/drive/folders/<DRIVE_ROOT_FOLDER_ID>"
- 7dcbeefb: "but as the admin and the biz owner of this csitea workspace I
  would like to have the system account and the means to be able to just
  update a file here in this system and for it to end up in the correct
  folders in the google drive , and the correct should be invesitgated by
  the agents and they should have the system account key files to do this ..."
- 19b79f6b: "aka we might have to create some integration and system account
  , we do have some system accounts and keys files though check the backup
  jobs under /opt , can we use some of them"
- 5e515539 (poll 612e62d9): **C - Both: automatic in #csi-legal, the action
  everywhere else.** Decided; this spec builds both triggers.

The topic was re-read from prd (`do_spl_db_query`, messages where task_id =
the topic: 8 rows, the last at 13:20Z): no later owner post in v0.1.

In v0.2 (2026-12-20), the owner answered the 6 open questions of section 9 in
poll `b9a1142c`, final answer msg `327915c1-fe4b-44ba-9287-2c3baabfa553`
(two earlier sends of the same poll had Q6 = A; this final answer holds):

> "Answer 1: A — In a Shared Drive of the csitea Google Workspace: add the service account as Content manager (recommended) Answer 2: A — A new dedicated one for this workspace, with no GCP roles (recommended) Answer 3: A — A new revision of the same Drive file (recommended) Answer 4: A — Ask me with a form and hold the upload (recommended) Answer 5: A — Rename to YYYY-MM-DD_type_counterparty (recommended) Answer 6: B — Every member who may read the file"

## 1. What exists today

### 1.1 How a posted file is stored

- A file is a blob keyed by the sha256 of its bytes: `t/<tenant_id>/files/<sha256>`
  in one bucket (`api/internal/blob/blob.go:1-4`, `Key` at `:29`); the bucket
  is cnf `050-gcs-files.files_bucket_name` (`cnf/prd.env.yaml:158-161`).
- Upload: `POST /v1/files` (`hub/server.go:517`, `hub/rest.go:31`). The same
  bytes uploaded twice are stored once: `blobExists` answers the existing
  file_id (`hub/rest.go:57`). So **file_id = sha256 is already the
  idempotence key** this spec needs.
- A message carries its files as `Attachment{mode, kind, file_id, name,
  bytes, sha256}` (`api/internal/msg/msg.go:90-98`); in prd the owner's PDF
  is one `{"mode":"blob","bytes":805043,"file_id":"e5a0537e...","sha256":"e5a0537e..."}`
  on msg 9fca2272.
- Read: `GET /v1/files/{file_id}` (`hub/server.go:518`, `hub/rest.go:188`)
  behind the read door `mayReadFile` (`hub/rest.go:287`): a file is readable
  only by who may read a message carrying it. Delete: `DELETE
  /v1/files/{file_id}` (`hub/server.go:527`, `hub/wui.go:1375`).
- Retention: a blob that no message in retention carries is removed by
  `orphanDelete` (`hub/file_retention.go:192`). **The hub is not an archive;
  Drive would be the durable copy.**
- Specs 137 (Qto doc editor), 160 (file streams) and 190 (Qto doc media)
  were read for this: none stores a posted attachment elsewhere or exports
  it, so none applies beyond the blob store above.

### 1.2 How a desk agent gets the file

- The box client pulls every blob attachment of an inbound message into its
  box store: `fetchBlobs` (`api/internal/hubclient/hubclient.go:1100`) ->
  `FetchFile` (`:1240-1253`, `GET /v1/files/{id}`, re-hashed before it is
  kept) into `$SPOOL_ROOT/files/<file_id>` (`api/internal/config/config.go:1092`).
- An agent copies it out, verified, with `spool get-file` or the MCP tool
  `spool_get_file` (`api/internal/mcp/mcp.go:59-63`, `:175`).
- Checked: the owner's PDF is already in the csitea desk's box store (a
  `find` on the desk dir for `e5a0537e*` -> 1 file). The bytes are on the
  box where the desk agent runs; nothing new is needed to reach them.

### 1.3 How Google APIs are reached today

- Spec 149: per-member OAuth (cnf `gcal`, `cnf/all.env.yaml:1198-1205`),
  tokens sealed with the KMS sealer; the hub calls Calendar and People. No
  service account talks to a Google Workspace API.
- GCP service accounts: one project SA per env, its key minted out of band
  to the per-env key dir (repo `CLAUDE.md`, "Service accounts only, per
  environment"), with `roles/owner` on its project
  (`csi-spl-iac/src/bash/run/gcp-003-configure-proj-sa-permissions.func.sh:34`).
- The pattern for a **dedicated, narrow SA** exists: step
  `tf/071-gcp-evlog-reader-sa/03-sa.tf:11` makes the SA and says "NO key
  here"; the key is minted by `do_gcp_evlog_reader_key`
  (`csi-spl-iac/src/bash/run/gcp-evlog-reader-key.func.sh:90`, one `gcloud
  iam service-accounts keys create` as the env project SA, on the owner's
  go). This spec copies it.
- The Drive API is not enabled in any project the repo manages: cnf
  `001-enable-gcp-services.gcp_services` (`cnf/all.env.yaml:61-94`) lists
  `calendar-json` and `people` but no Drive;
  `git grep -n 'drive.googleapis' -- csi-spl-iac csi-spl-cnf` -> 0 lines.

### 1.4 The gap

Nothing in csi-spl writes to Google Drive: `git grep -niE
'googleapis.com/auth/drive|drive/v3|\brclone\b' origin/master` -> one hit,
the `rclone` package in a box package list
(`csi-spl-iac/cnf/box-pkgs/base-pc.txt:429`). Missing: an identity that may
write the folder, its key on the desk box, a routing map, a hub record per
upload, the two triggers and the reply.

## 2. Reuse first (owner 19b79f6b): the inventory

Read-only, names and roles only, 2026-11-24. Box 1 = the desk box (read by
this lane); box 2 = the second fleet box (read by its orchestrator for this
lane, relay msg e41f66a4, n=1). No key content, no key path and no other
organisation's project is named.

| what | box 1 | box 2 |
|---|---|---|
| crontab lines on backup, sync, rclone, gsutil, gcloud, drive, bucket | none about backups or Drive (the matches are clock and login sync); `/etc/cron.d` holds none | one user: `do_backup_creds` (2), `box-state-backup-cron.sh` (1), the `cron-no-stack.sh` wrapper (3), login and clock sync; **none mentions Drive or rclone** |
| backup code under /opt | the repo's own: workflow 45 (`.github/workflows/45_db-backup.yml`), steps 045 / 046 | the same repo actions (`spl-backup-offsite`, `spl-box-state-backup`, `spl-db-backup*`, `spl-wsdoc-backup`), the release repo's DB backups; no rclone script |
| rclone | not installed, no `rclone.conf` | installed; one `rclone.conf` with only a `DEFAULT:` entry: **no Drive remote is configured** |
| code that writes Drive | the web repos carry `do_upload_txt_to_gdrive` (rclone with `--drive-service-account-file`, a utility SA) | the same, plus personal Drive sync scripts; not checked whether any runs today |

Service accounts found (any GCP SA can call the Drive API once a folder is
shared with it; this lane did not check which folders are shared with each):

| SA (by role) | project | what it holds | reuse for Drive? |
|---|---|---|---|
| env project SA, dev / prd | the env project | `roles/owner` on it; held by every agent on the box and by CI (workflow 45 writes it from a GitHub secret, `45_db-backup.yml:42-43`) | **no**: the widest key there is; a share to it gives every agent and every CI job the legal folder |
| release SAs, dev / prd / all | the env projects | release and deploy | no: the same holders, an unrelated purpose |
| backup SA | the off-project backup project (step 046, `cnf/dev.env.yaml:114-133`) | owner of the backup project and the off-site dumps | no: one leak would expose both the DB backups and the legal Drive |
| billing SA | the satellite project | billing, budgets | no: unrelated; the billing key stays narrow by owner rule |
| utility "rclone backup" SA | a utility project outside this repo | a key on box 2 that no cron uses | possible, not advised: kept in a personal home, not made by a repo action, scope unknown |
| sheets-sync SA | the release satellite project | edits the owner's sheets and invoice files in Drive (box 2 note, unchecked here) | possible, not advised: already shared into other Drive files, so its key reaches more than this folder |

**Decision (Q2 = A, poll `b9a1142c`): a new, dedicated SA** (section 3).
Reusing any of the above adds every holder of that key to the readers of the
legal folder; a dedicated SA with **no GCP IAM role at all** reaches exactly
the Shared Drive shared with it and nothing in GCP. The one argument for
reuse, "no console step", does not hold: any SA needs the Shared Drive shared
with it once.

## 3. Identity

- **One SA per workspace, in prd only**: account id from cnf
  `drive.sa_id` (e.g. `drv-<WS>`, at most 30 characters) in the prd
  project. Dev has no SA and no Drive: its tests run against a fake Drive
  (row B6), so a dev run can never land in the real folder.
- Made by a new terraform step `072-gcp-drive-sa` (the 071 shape: the SA, no
  IAM binding, no key), plan then apply in the tf-runner, the owner's go per
  apply. The Drive API is enabled through cnf `001-enable-gcp-services`
  (one line, `drive.googleapis.com`), the existing home for APIs.
- The key: minted out of band by a new named action `do_gcp_drive_sa_key`
  (the `do_gcp_evlog_reader_key` shape: `DRY_RUN=0` makes one key as the prd
  project SA, mode 0600, a `.prev` guard for rotation), on the owner's go.
  It is written only on the box that hosts the workspace's desk, readable
  only by that desk's OS user; its file name comes from cnf. Never in git,
  terraform state, a log, a message or the hub.
- Data rule: only `claude` or `grok` lanes touch the key (Kind `secret`),
  never `agy` or `qwen`.
- **Honest limit**: every fleet seed says "you keep sudo", so file mode keeps
  other OS users out, not other agents on that box. Real isolation is spec
  159's per-workspace OS user without sudo (159 rows L19, L21, T3; not
  built). Until then the key's reach is bounded by the share (section 7),
  not by the box.
- **The owner's one manual step (Q1 = A, poll `b9a1142c`)**: `<DRIVE_ROOT_FOLDER_ID>`
  is in a **Shared Drive** of the `csitea` Google Workspace. Add `<SA_EMAIL>`
  as a member of that Shared Drive with the role **Content manager**. Files
  the SA uploads belong to the Shared Drive and use its storage (no personal
  My Drive storage quota issue). Unchecked, I believe: Drive API v3 calls
  against a Shared Drive must pass `supportsAllDrives=true` (and
  `includeItemsFromAllDrives=true` on list/search requests) so folders and
  files inside the Shared Drive are visible and writable by the SA.
- No owner account and no member OAuth token is used for an upload.

## 4. Routing: "the correct folders"

- The map lives in the **workspace settings** (`tenants.settings`, rdb
  `0136_tenant_settings_jsonb.sql:32`, key `drive_map`, checked by the hub's
  settings registry): it is workspace data the workspace admin owns, not
  fleet config. cnf holds only the switch and the defaults:
  `drive.workspaces`, `drive.sa_id`, `drive.max_bytes`,
  `drive.auto_channels`. The root folder id is in the settings, never in
  git.
- The map is a list of rules, first match wins, then a default:
  `{match: {channel?, doc_type?, name_glob?}, folder_path, folder_id}`.
  `doc_type` is read from the file by the desk agent (invoice, contract,
  insurance, tax letter, bank statement, other), with the date and the
  counterparty. **Rename rule (Q5 = A, poll `b9a1142c`)**: every uploaded file
  is renamed in Drive to `YYYY-MM-DD_<type>_<counterparty>.<ext>` (the
  original posted filename stays in `drive_uploads` and the topic reply).
- **Investigation once**: a named action `do_spl_drive_tree` lists the
  folder tree under the root (folder names and ids, read only, with
  `supportsAllDrives=true` and `includeItemsFromAllDrives=true`). The desk
  agent proposes a map from it and from the channel's past files; the
  dispatcher asks the owner **one poll form** to confirm it. Only a
  confirmed map is written to the settings.
- **Unknown case (Q4 = A, poll `b9a1142c`)**: a file no rule matches with
  confidence is **not** uploaded (`drive_uploads.state = 'asked'`). The desk
  agent asks the owner in the topic with a `poll` form
  (`csi-spl-doc/doc/help/how-to-post.md` section 7) offering the likely
  folders as options and holds the upload until the owner answers; once
  answered, the answer is added as a rule and the held upload proceeds.
- **Dry run first**: `do_spl_drive_upload` with `DRY_RUN=1` (the default)
  prints, per queued file, the target path and name and writes nothing. The
  first real run waits for the owner's go on that listing.

## 5. Trigger

- **Automatic** in the channels of `drive.auto_channels` (`["csi-legal"]`
  for `csitea`): every message with a blob attachment queues one upload per
  file.
- **The action** everywhere else: "Save to Drive" on a file of a message
  card (`csi-spl-wui/src/components/FileAttachment.vue`), shown when the
  workspace has Drive on and the viewer may read the file (`mayReadFile`).
  **Access rule (Q6 = B, poll `b9a1142c`)**: **every workspace member who
  may read the file** may press "Save to Drive" (no admin-only gate; guests
  or callers failing `mayReadFile` receive 403 and do not see the button).
  It queues the same row with `trigger = 'action'`.
- One queue, one worker: the hub writes a `drive_uploads` row (section 7)
  in state `queued`; the desk's worker (`do_spl_drive_upload`, run on a poke
  and every 5 minutes) claims it, gets the bytes with `spool get-file`,
  routes, renames per Q5 = A, uploads and reports the result back to the
  hub.
- **Idempotence by sha256**: unique `(tenant_id, file_id, folder_id)`. A
  re-post of the same bytes is a no-op that answers the existing Drive link;
  before an upload the worker also looks in Drive for
  `appProperties.spool_sha256 = <sha256>`, so a lost report never makes a
  duplicate.
- **A new version (Q3 = A, poll `b9a1142c`)**: when a file resolves to the
  same target Drive name (`YYYY-MM-DD_<type>_<counterparty>.<ext>`) in the
  same `folder_id` with different `sha256` bytes, the worker updates the
  existing Drive file's content (`files.update` with `supportsAllDrives=true`)
  to create a **new revision** of that same Drive file, preserving Drive
  history and the existing Drive file id/link; the `drive_uploads` row
  records the new `sha256` and `revision`.
- **A delete in spool-hub** (a message or attachment removed, or retention):
  **Drive is untouched**. Drive is the archive; a removal there is the
  owner's, by hand.

## 6. What the poster sees

The desk agent replies in the topic, once per message, a markdown table
(`csi-spl-doc/doc/help/how-to-post.md`): renamed Drive file name
(`YYYY-MM-DD_<type>_<counterparty>.<ext>`), Drive path (e.g.
`<root>/Legal/Contracts/2026`) and the Drive link (noting "new revision"
when Q3 = A updates an existing Drive file), or the error in plain words (no
access, too large, or unknown folder -> upload held in `asked` state and
the poll form of section 4). A no-op re-post answers "already in Drive" with
the link.

## 7. Security

- **Scopes**: `drive.file` (the files the SA creates) plus
  `drive.metadata.readonly` (list the tree for routing). Unchecked, I
  believe: `drive.file` may create a file in a folder the SA did not make,
  once the folder is shared with it; if Google refuses, the fallback is
  `drive`, still bounded by what is shared. For a service account the share
  is the real boundary: it sees only what is shared with it.
- **Least privilege in GCP**: no IAM role at all; the SA cannot read the
  hub, the DB or a bucket.
- **Audit**: one `drive_uploads` row per upload (a new rdb table, RLS
  `tenant_scope` + `operator_scope`, its state changes append-only as rdb
  0174's audit table, `0174_workspace_vendor_keys.sql:74`): tenant,
  file_id, sha256, trigger, requested_by, channel, task, msg, folder_id,
  Drive file id, revision, state (`queued|done|noop|failed|asked`), error,
  timestamps. Never the key.
- **Rotation**: `do_gcp_drive_sa_key` rotates (a new key; `.prev` kept
  until the old one is deleted) every 90 days, and at once on any
  suspicion.
- **If the key leaks**: the holder can read and write exactly the shared
  folders, nothing in GCP. Response: delete the key in GCP (as the prd
  project SA, the owner's go), mint a new one, read Drive's activity log for
  the SA's edits since the leak.
- Gates: gitleaks and trufflehog (pre-push lint) on every push; the worker
  logs the SA email and the Drive ids, never a token or the key.

## 8. Build rows

Each row is small and lands with a red/green test (seen red on the planted
defect, then green).

| row | what | where | red/green test | kind | vendor |
|---|---|---|---|---|---|
| B1 | terraform step `072-gcp-drive-sa` (dedicated SA `drv-<WS>`, no GCP IAM roles) + Drive API line in cnf 001 + tpl-gen | `tf/072-gcp-drive-sa/`, `cnf/`, `csi-spl-iac/src/bash/tests/` | `do_tpl_gen` parity + tf config test (red: unintended IAM binding or missing SA fails; green: SA only, no IAM) | secret | claude |
| B2 | `do_gcp_drive_sa_key` (mint, rotate, `.prev` guard) | `csi-spl-iac/src/bash/run/` | bash test with fake `gcloud` (red: missing `.prev` or non-0600 mode fails; green: mode 0600 and `.prev` kept) | secret | claude |
| B3 | rdb `drive_uploads` + RLS (`tenant_scope` + `operator_scope`) + store | `rdb/`, `api/internal/store/` | Go Postgres RLS + store test (red: cross-tenant read or duplicate `(tenant_id, file_id, folder_id)` fails; green: RLS isolates and upsert/idempotence holds) | complex_coding | claude |
| B4 | hub: queue on post in `drive.auto_channels`, `POST /v1/files/{id}/drive` (every member who may read the file, Q6 = B), worker claim/report routes, `drive_map` settings key | `hub/` | Go route authz matrix + Postgres integration test (red: non-reader gets 403, non-auto channel queues nothing; green: any `mayReadFile` member queues, claim/report transitions work) | complex_coding | claude |
| B5 | WUI: "Save to Drive" on `FileAttachment.vue` (Q6 = B), i18n keys in every locale | `csi-spl-wui/` | Vitest unit + Playwright e2e on generated bundle (red: hidden when Drive off or unreadable; green: visible to any `mayReadFile` member and queues on click, 3x repeat) | simple_coding | claude, language review last |
| B6 | orc: `do_spl_drive_tree`, `do_spl_drive_upload` (dry run default; Shared Drive `supportsAllDrives=true`, Q1 = A; rename `YYYY-MM-DD_<type>_<counterparty>.<ext>`, Q5 = A; new revision on same name/folder, Q3 = A; hold on unknown folder, Q4 = A) | `csi-spl-orc/src/bash/run/` | bash test against fake Drive HTTP server (red: missing `supportsAllDrives`, wrong rename, duplicate file instead of revision, or uploading unknown folder fails; green: all 4 behaviours pass) | secret | claude |
| B7 | desk agent: routing prompt, markdown reply of section 6, unknown-folder `poll` form + hold (Q4 = A) | the desk seat brief | fixture routing + poll-form check (red: unknown folder without poll form or uploading unconfirmed rule fails; green: poll posted, state `asked`) | orchestration | claude |
| B8 | **acceptance**: PDF of msg `9fca2272` (file_id `e5a0537e...3889`) lands in confirmed Shared Drive folder renamed per Q5 = A, re-post is a no-op, changed-bytes re-upload creates a new revision (Q3 = A), reply names path and link | prd, the owner's go | dry-run listing before real run (red: unconfirmed map or dry-run mismatch blocks; green: file lands in Shared Drive, re-post no-op, reply has path and link) | secret | claude |
| B9 | docs: help page "Save files to Google Drive", operations page (key, rotation, leak) | `csi-spl-doc/` | `do_check_dist_hygiene`, `do_check_fleet_rules_drift`, `do_spl_claim_reruns_check` (red: dist hygiene or claim diff fails; green: all 3 exit 0) | specs_and_docs | agy |

Built (code only, nothing applied): **B1** (SPL-9140): step
`tf/072-gcp-drive-sa/` (one `google_service_account.drive`, `count` 0 when
`drive_sa_id` is empty, no IAM resource, no key), cnf `env.drive.sa_id:
drv-csitea` in `cnf/prd.env.yaml` only (dev renders `drive_sa_id = ""` and
makes nothing), `drive.googleapis.com` in `cnf/all.env.yaml` 001
`gcp_services` (enabling an API grants no one access), the tpl-gen renders,
and its test `csi-spl-iac/src/bash/tests/tf-072-drive-sa.tst.sh`. The apply
waits for S1.

Built rows:

- **B3** (SPL-9141): rdb `0425_drive_uploads.sql` makes `drive_uploads`
  (unique `NULLS NOT DISTINCT (tenant_id, file_id, folder_id)`: a row is
  queued unrouted, `folder_id` NULL, and a second queue of the same file
  answers the first; done / noop / failed each name what they need in a
  CHECK; `claimed_by` + `claimed_at` hold a queued row for one worker) and
  the append-only `drive_upload_events` (the 0174 audit shape), both RLS
  `tenant_scope` + `operator_scope`. Store `DriveUploadStore`
  (`api/internal/store/drive_uploads.go`, `drive_uploads_postgres.go`):
  `QueueDriveUpload` (idempotent), `GetDriveUpload`, `ListDriveUploads`,
  `ClaimDriveUpload` (oldest queued row, a claim lease of 10 min, `SKIP
  LOCKED`), `ReportDriveUpload` (done | noop | failed | asked, only by the
  claiming worker; routing a row onto a folder another row of the same file
  holds is `ErrDriveUploadExists`, which the worker reports as `noop`),
  `RequeueDriveUpload` (asked or failed back to queued, optionally on the
  owner's folder, Q4 = A) and `DriveUploadEvents`. Each write appends its
  event in the same transaction. Tests: `drive_uploads_test.go` (Memory and
  Postgres), `drive_uploads_rls_test.go` (Postgres: catalogue, cross-tenant,
  duplicate key, append-only, each with its red control). The channel move
  (spec 169) leaves both tables in the source workspace.

Owner steps, never a lane: S1 the go for the 072 apply; S2 the go for the
key mint; S3 add `<SA_EMAIL>` to the Shared Drive as Content manager
(section 3); S4 confirm the map (poll); S5 the go on the first dry-run
listing.

## 9. Decisions (owner answers, poll `b9a1142c`)

Owner final answer in topic `32f85fd8-ed3f-4cc2-95f6-431b2bfbcd0d`, poll
`b9a1142c`, msg `327915c1-fe4b-44ba-9287-2c3baabfa553` (two earlier sends of
the same poll had Q6 = A; this final answer holds; no seventh item):

> "Answer 1: A — In a Shared Drive of the csitea Google Workspace: add the service account as Content manager (recommended) Answer 2: A — A new dedicated one for this workspace, with no GCP roles (recommended) Answer 3: A — A new revision of the same Drive file (recommended) Answer 4: A — Ask me with a form and hold the upload (recommended) Answer 5: A — Rename to YYYY-MM-DD_type_counterparty (recommended) Answer 6: B — Every member who may read the file"

- **Q1 Drive kind — Decided: A.** `<DRIVE_ROOT_FOLDER_ID>` is in a Shared
  Drive of the `csitea` Google Workspace; add `<SA_EMAIL>` as Content
  manager (section 3).
- **Q2 Reuse or new SA — Decided: A.** A new dedicated SA per workspace
  (`drv-<WS>`) with no GCP IAM roles (sections 2, 3, 7).
- **Q3 A changed file with the same name — Decided: A.** A new revision of
  the same Drive file (section 5).
- **Q4 Unknown folder — Decided: A.** Ask the owner with a `poll` form and
  hold the upload (`state = 'asked'`, section 4).
- **Q5 File names in Drive — Decided: A.** Rename to
  `YYYY-MM-DD_<type>_<counterparty>.<ext>` (section 4).
- **Q6 Who may press "Save to Drive" — Decided: B.** Every member who may
  read the file (`mayReadFile`, section 5).

## Changelog

| version | date | issue | summary |
|---|---|---|---|
| v0.1 | 2026-11-24 | SPL-6398 | First draft for owner and cross-vendor review; 6 open questions in section 9. |
| v0.2 | 2026-12-20 | SPL-8695 | Recorded owner's 6 answers from poll `b9a1142c` (msg `327915c1-fe4b-44ba-9287-2c3baabfa553`) as decisions in section 9; updated sections 2, 3, 4, 5, 6, 7, 8 to match; added red/green test column to build rows. |
| v0.2.1 | 2026-12-23 | SPL-9140 | Section 8: row B1 built (step 072, cnf, renders, test); no apply, no key. |
| v0.2.2 | 2026-12-23 | SPL-9141 | Section 8: row B3 built (rdb 0425 `drive_uploads` + `drive_upload_events`, store `DriveUploadStore`). |
