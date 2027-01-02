# Box-State Backup Setup

> Generated from qto doc `b33e7547-c300-4c8e-9260-b800a7a69cf8`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-a11c6996-c102-49ab-9691-d5e90f09e2c0"></a>
## 1. What and Why

The box-state backup is a nightly copy of each box's **box-only state** to a Google Cloud Storage (GCS) bucket. This ensures that a new box can be restored to its last known state if the original box is lost or replaced. The backup includes:

- Agent transcripts and memory (`~/.claude/projects`)
- The spool root (`/var/spool-hub`)
- The `csi-spl` state directories (`/var/csi/csi-spl` and `~/.local/state/csi-spl`)

The backup **excludes** keys, tokens, `.env` files, the tenants store, NetVisor/bank credential files, and any `0600` file under a home's dot-directories not explicitly allow-listed.

This setup is owned by [t1 `151d85fc`](https://spool-hub.ai/m/151d85fc-fc7e-454d-bfed-1698044350e3).


<a id="ws-doc-d54030a0-acab-4855-b9ae-6c205d005385"></a>
## 2. What Is Saved and What Never Leaves the Box

<a id="ws-doc-3f00084f-7f60-4804-8407-20d2e670b159"></a>
### 2.1 Included

- **Agent transcripts and memory**: `~/.claude/projects` (read as the agent user)
- **Spool root**: `/var/spool-hub` (the spool messaging system's root directory)
- **`csi-spl` state directories**:
  - `/var/csi/csi-spl` (excluding `graft/` and `backups/`)
  - `~/.local/state/csi-spl`

<a id="ws-doc-535faea3-6f96-46bc-bde8-ec23842d2ea1"></a>
### 2.2 Excluded

The following are **never** included in the backup:

- **Keys and tokens**:
  - `~/.gcp`, `~/.ssh`, key files, `.env` files, `*.pem`, `*.key`, `*.p12`, `key-*.json`
  - The tenants store (`~/.spool-hub/tenants`)
  - NetVisor and bank credential files (matched by name)
- **`0600` files under home dot-directories**: Unless explicitly allow-listed (e.g., `*/.claude/projects/*` for transcripts).
- **Unreadable files**: Each source is read as the owner of its top folder, or as the user who runs the job when that user can read more of its files. A file or folder that user cannot read stays out, and the result line names their number per source. Over `BOX_STATE_UNREADABLE_MAX` (default 3, all sources together) the copy is still uploaded, but the run ends with a `WARN` result and exit code 4.
- **The agent user's own files in the spool root** (mode `0600`, and its `0700` folders): counted on their own as `agent-only`, outside that limit, until the owner decides whether they may leave the box.

The backup is scanned for excluded paths and key material before upload. If any are found, the upload is **refused**.

<a id="ws-doc-73c601fc-18df-46dd-98ef-ca764a1c3d81"></a>
## 3. Where and How Long

<a id="ws-doc-a139db0e-4d45-43c7-8328-5cd4b003d0e9"></a>
### 3.1 Storage Location

- **Bucket**: `<bucket from cnf>` (derived from `env.steps."056-gcs-box-state".state_bucket_name`)
- **Location**: `europe-north1` (GCP region)
- **Object name**: `<box>/<YYYY-MM-DD>/<box>-<YYYYMMDDTHHMMSSZ>.tar.zst`

<a id="ws-doc-02a69b99-5b68-4adb-a5f7-c13b4e3fdf7d"></a>
### 3.2 Retention and Soft Delete

- **Retention**: 30 days (objects are deleted after this period)
- **Soft delete**: 7 days (objects can be recovered within this window after deletion)
- **Versioning**: Disabled (each night's backup is a new object)
- **Encryption**: Google-managed (no customer-managed encryption key)
- **Access control**: Uniform bucket-level access (no object ACLs)
- **Public access prevention**: Enforced (no object can be made public)

<a id="ws-doc-aaa6d757-3001-47c4-9b98-0f3f1296c8a9"></a>
### 3.3 Writer Identity

- **Service Account**: `<bucket from cnf>-writer` (derived from `env.steps."056-gcs-box-state".writer_sa_account_id`)
- **Permissions**: `roles/storage.objectCreator` (write-only, no read/list/delete)
- **Impersonation**: The box uploads as the project's service account, impersonating the writer service account (no key is used).


<a id="ws-doc-97d0418a-4ec8-4d59-bf79-d9369c74adb7"></a>
## 4. When (Schedule)

- **Frequency**: Nightly (run by `box-state-backup-cron.sh`)
- **Cron job**: Installed as `# csi-spl:box-cron:box-state-backup` in the box user's crontab
- **Environment**: Defaults to `prd`; can be overridden with `BOX_STATE_ENV`
- **Load**: Packing runs at `nice` 19 and the compression uses a quarter of the CPUs (at least 1)
- **Work folder**: The archive is built on disk, in `BOX_STATE_WORK_DIR` (the environment, else that key in the box's `box.env`, else `TMPDIR`, else `/var/tmp`; the cron line sets none, so a box with a small `/var/tmp` names a folder on a large disk in `box.env`), and removed when the run ends, also on a `TERM`; only a `KILL` or a power cut leaves a `box-state-backup.*` folder there
- **Free space**: Before packing, the run adds up the files (at most what they take in a tar) and a quarter of that again for the compressed copy. With less free it stops with one `FATAL` line: the folder, the free and the needed bytes
- **When it goes wrong**: The run logs to `box-state/backup.log`; any exit code but 0 also sends one spool note to the orchestrator
- **Dry run**: Defaults to `DRY_RUN=1` (pack and scan only). Set `DRY_RUN=0` to upload.

<a id="ws-doc-60642e9b-93dc-4d9d-afb5-a4dc8b163393"></a>
## 5. Restore a Lost Box

To restore a box's state from the backup:

1. **Fetch the backup**:
   ```bash
   ENV=<env> BOX=<box> DATE=<YYYY-MM-DD> ./run -a do_spl_box_state_restore
   ```
   - `<env>`: `dev` or `prd`
   - `<box>`: The box name (defaults to the current box)
   - `<DATE>`: The night to restore (e.g., `2026-10-10`)

2. **Dry run (default)**: The restore stages the backup in a temporary directory and compares it with the target root (`/`). It reports:
   - `NEW`: Files that would be created
   - `OVERWRITE`: Files that would be overwritten (content differs)

3. **Apply the restore**: Set `DRY_RUN=0` to copy the staged tree onto the target root. Runs as `root` if the target root is `/`.

4. **Scan**: The restore scans the archive for excluded paths or key material. If any are found, the restore is **refused**.


<a id="ws-doc-a9c3fe99-904e-4213-868c-1c92429d3b19"></a>
## 6. Mapped Drives

The mapped drives `SPL_BOX_STATE_RO` and `SPL_BOX_STATE_RW` are **planned** but not yet implemented. See the owner topic [t1 `151d85fc`](https://spool-hub.ai/m/151d85fc-fc7e-454d-bfed-1698044350e3) for details.


<a id="ws-doc-bb27f0c5-b859-4c6c-bc7d-f45ad1da950b"></a>
## 7. Open Items

- **Test failures**: The test `spl-box-state-backup.tst.sh` has red cases that are being fixed in lane `c-875`.
- **Mapped drives**: `SPL_BOX_STATE_RO` and `SPL_BOX_STATE_RW` are not yet on `origin/master`.
- **Key material scan**: The scan for key material in the backup is strict and may require tuning.