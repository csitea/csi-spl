# Spec 205: Qto Document Version Control Page (Version List, Side-by-Side Compare, Restore)

Status: **v0.1 (Draft for cross-vendor review & owner poll)** (2026-12-11). Lane `a-891` (`agy`, `specs_and_docs`). Docs only: this spec builds nothing (`../README.md` §2.4).
Epic: **SPL-2403**. Issue: **SPL-7671**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:d32ecff8-59be-46cd-9ba6-5cd288d2a84e` (`t1`, task `dispatch-qto-doc-versions`).
Parent spec: [113 workspace docs (Qto)](../113-workspace-docs-qto/spec.md).
Builds on & reconciles with: [114 workspace doc privacy and sharing](../114-workspace-doc-privacy-sharing/spec.md), [120 Qto doc tree](../120-qto-doc-tree/spec.md), [125 B8 per-person doc lock](../125-netvisor-integration/spec.md), [137 Qto as the only doc editor](../137-qto-only-doc-editor/spec.md), [138 Qto section links](../138-qto-section-links/spec.md), [190 media in Qto docs](../190-qto-doc-media/spec.md), and [202 Qto docs in several languages](../202-qto-docs-multilang/spec.md).
Build tasks: [tasks.md](tasks.md).

**Numbering & collision note:** Checked on `origin/master` `7551983793` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3` -> `202-qto-docs-multilang`, `204-qto-link-long-prompts`, `README.md`; `git ls-remote origin 'refs/heads/*' | grep -iE '205|version'` -> no `205-*` branch). `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` is currently edited by live lane `a-443` (`SPL-7642`, `lane-map.sh --check` exit 3), so this WIP draft does not touch `113/spec.md`; the single link line from `113/spec.md` to `205-qto-doc-versions/spec.md` is added when landing after `a-443` finishes (or in row `V8`).

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`, `orc/` = `csi-spl-orc/`. Every `file:line` and `git grep` claim was verified on `origin/master` `7551983793`; every `prd` size measurement was run read-only via `do_spl_db_query` on 2026-12-11.

---

## 0. Owner Requirements and Decisions (Verbatim, HUM-10, `t1` topic `d32ecff8`)

| msg | text (verbatim) |
|---|---|
| `cf2c60ce` | "we need version comparing in the qto docs , which works similarly to the confluence doc -versions comparing , so old to new left to right ( could use github approach also ) - for each document to work separately" |
| `2d878190` | "aka there should be right click version control page and the actions should be perfomranble there .." |
| `5037dd4c` | "this feature should not be implmented for mobile for now" |
| `182ee991` (poll `7df222c0`) | **View = A**: side by side, old left, new right (Confluence); **Version = B**: changes grouped per editing session (e.g. 10 min idle ends a version); **Restore = A**: yes: restore the whole doc or one section to that version |

Settled constraints that bind every section below:

- **D1 (Per-document, Confluence-style side-by-side compare):** Each document has its own version history; comparing two versions displays **old on the left, new on the right**, at section level with in-text diffs and clear moved/added/deleted markers.
- **D2 (Version = editing session):** Edits are grouped into sessions (10-minute idle timeout closes a session; a different editor starts a new session; a restore creates its own dedicated version).
- **D3 (Restore whole doc or one section):** Both whole-document restore and single-section restore are supported; restore always appends a new version and never rewrites history.
- **D4 (Entry points & desktop-only):** Reached by right-clicking a document in the Qto file tree and from the open document's header menu. **Desktop only for now**: no mobile layout is built, and neither menu offers the "Version control" entry on a phone (`<= 820 px`).

---

## 1. Current State on `origin/master` (`7551983793`)

### 1.1 Document tables, rev log, and what is missing today

| fact | verified location (`7551983793`) |
|---|---|
| Document header: `workspace_doc (id, tenant_id, title, rev, created_by, created_at, updated_at)`, plus `description`, `restricted_to_human`, `namespace_id` | `rdb/0157_workspace_docs.sql:33-42`, `0164_workspace_doc_description.sql`, `0256_workspace_doc_restricted_to_human.sql:48-50`, `0349_workspace_doc_namespace.sql:219` |
| Document sections: `workspace_doc_item (id, tenant_id, doc_id, parent_id, ord, title <= 1000, body <= 1 000 000, attrs jsonb, rev, timestamps)`; one hidden root (`parent_id IS NULL, ord = 1`) holds preamble in `body`, topic link in `attrs.topic_id`, assets map in `attrs.assets` | `rdb/0157_workspace_docs.sql:44-69`, `api/internal/hub/wsdoc_tree.go:1038-1071`, `api/internal/store/workspace_docs_assets.go` |
| Existing rev log: `workspace_doc_rev_log (tenant_id, doc_id, rev, op jsonb, actor, created_at)`, PK `(doc_id, rev)`, append-only (`REVOKE UPDATE, DELETE` for runtime login) | `rdb/0157_workspace_docs.sql:71-81`, `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql:40` |
| **Gap 1 — Text edits are NOT logged at all:** `DocItemUpdateField` (`title`, `body`, `attrs`) takes a shared advisory lock (`wsDocAdvisory(..., true)`), bumps only `workspace_doc_item.rev`, takes no `actor` argument, and writes **zero** rows to `workspace_doc_rev_log` | `api/internal/store/workspace_docs_ops.go:259-295, 307`; `api/internal/hub/wsdoc_tree.go:1010-1032` |
| **Gap 2 — Structural ops do not store content:** `add` logs `{kind, where, item, anchor, to_parent, to_ord}` without `title`/`body`/`attrs`; `delete` logs `{kind, item, from_parent, from_ord, items}` without the deleted subtree's rows; `rename` logs `{kind, from, to}`; `lock` logs `{kind, on}` | `api/internal/store/workspace_docs_ops.go:81-82, 146-147, 234-235`; `workspace_docs_kinds.go:233`; `workspace_doc_lock.go:44` |
| **Gap 3 — No reader exists:** no HTTP route, CLI verb, or WUI component reads `workspace_doc_rev_log` (`git grep -n workspace_doc_rev_log -- csi-spl-api csi-spl-wui` returns only store writes, channel move/copy, and tests) | `api/internal/hub/wsdoc_tree.go:122-152` |
| **Consequence for existing docs:** prior edits before this feature cannot be reconstructed retroactively; pre-existing documents begin their history with a lazy baseline snapshot captured before the first post-deploy write (§2.4) | — |

### 1.2 Access control, RLS, media, and multi-language today

- **Hub door (`docTreeCaller`):** `api/internal/hub/wsdoc_tree.go:178-205` checks `rbac.DocsRead` or `rbac.DocsWrite` (`internal/rbac/rbac.go:40-41`; `demo_user` holds `DocsRead` only, `:307`), calls `docTreeHuman` (`api/internal/hub/wsdoc_lock.go:32-42`) to set `app.doc_human_id` only for a non-act-as signed-in human, and routes `?fs=repo` to `store.SystemTenant` (read-only unless operator-workspace admin/agent, `wsdoc_tree.go:195-220`).
- **Database RLS:** All Qto tables carry `ENABLE` and `FORCE ROW LEVEL SECURITY`, `tenant_scope` + `operator_scope` (`0157:84-109`), `*_select_repo` (`0191_system_doc_tenant.sql:59-66`), and `human_lock AS RESTRICTIVE` (`0256:52-67`, hiding locked docs from all other humans, admins, agents, act-as clones, and operator scope).
- **Per-node & namespace ACLs:** `workspace_doc_acl` + `workspace_doc_acl_effect(tenant, node, subjects, action)` (`0192_workspace_doc_acl.sql:28-70`) and `workspace_doc_namespace` (`0349_workspace_doc_namespace.sql`) exist in RDB; once hub routes enforce them (spec 114 / spec 137 NS-2), version routes inherit them automatically by calling the same `docTreeCaller` + `DocHeadOf` gate (§2.6).
- **Media (`spec 190`):** `workspace_doc_media` (`0306_workspace_doc_media.sql:54-68`) tracks `qto-media/<doc>/<sha256>.<ext>` objects; `DocMediaSweep` (`store/workspace_docs_media.go:141-174`) marks a row `unnamed_since = now` when no current `workspace_doc_item` references its token and deletes row + GCS object 7 days later (spec 190 Q6 A). Legacy `qto-assets/` uses `spool_doc_asset_held(sha)` (`0307_workspace_doc_asset_held.sql:84-96`).
- **Multi-language (`spec 202`, v0.3, planned):** Each translation is its own `workspace_doc` row linked via `workspace_doc_translation (source_doc_id, lang, doc_id)` (`specs/202-qto-docs-multilang/spec.md:177-202`).
- **Cross-cutting table registries:** Any new `workspace_doc_*` table MUST also be registered in: `api/internal/store/rls_test.go` (`TestRLSCoversEveryTenantTable`), `crosstenant_test.go`, `system_tenant_test.go`, `api/internal/channelmove/catalogue.go`, `store/channel_move_docs_postgres.go`, `store/channel_copy_apply_postgres.go`, `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql`, and `orc/src/bash/run/spl-workspace-docs-purge.func.sh`.

### 1.3 WUI entry points, routing, and mobile detection today

- **Route & chunk budget:** `/workspace/docs` (`wui/src/pages/workspace/docs.vue:1-15`) is a 15-line async shell loading `WorkspaceDocsLayout.vue` via `defineAsyncComponent`, keeping the initial entry chunk within its 160 KB ceiling (spec 113 9g: initial JS delta `<= 100 B`). `WorkspaceDocsPage.vue:114,146` switches between `view = 'doc' | 'grid'` via `?doc=<id>&view=<view>`.
- **Left tree context menu:** `wui/src/components/workspace-docs/QtoFileTree.vue:417-451` defines `MENUS.doc` (`edit`, `rename`, `copy_link`, `copy_text`, `copy_md`, `new_tab`, `delete`) rendered with `UiPointMenu`.
- **Doc header menu:** `wui/src/components/workspace-docs/-doc-file-items.ts:14-29` (`docFileItems(view, empty)`) feeds `WorkspaceDocFileMenu.vue` in `WorkspaceDocsPage.vue:46,172-179`.
- **Desktop vs phone boundary:** `useMobileStack()` (`wui/src/composables/useMobileStack.ts:48`, `wui/src/utils/mobile-stack.mjs:21-22`: `MOBILE_STACK_MAX_PX = 820`; `stack.isMobile.value === true` at `<= 820 px`, `false` at `>= 821 px`). `QtoFileTree.vue:226` also has `drilling = computed(() => typeof props.drill === 'string')` for the phone drill-down list.
- **Icons & diff libraries:** `history` already exists in `wui/src/utils/uiIcons.ts`. `wui/package.json` has zero diff libraries (no new npm dependency will be added).

---

## 2. Data Model, Storage Cost, Retention, Security, Media & Multi-Language

### 2.1 Architecture decision: Hybrid Content-Addressed Snapshots + Per-Session Tree Manifest

Three storage options were evaluated:

| option | mechanism | verdict |
|---|---|---|
| **1. Event log only** (before/after diffs in `workspace_doc_rev_log`) | Replay ops from rev 1 or backwards from HEAD to materialize any version | **Rejected.** O(revs) replay on compare (fragile on docs with 3,120+ item edits like `csitea f5614ae4`); requires serializing text edits onto `workspace_doc.rev` exclusive lock; breaks retention pruning (cannot drop old ops without a snapshot base). |
| **2. Full JSONB doc snapshot per session** | Copy every item's full `title`, `body`, `attrs` into every version row | **Rejected.** A 1-section edit to a 240 KiB doc duplicates 240 KiB every session (~13x larger on disk); on a 20,000-item doc (spec 113 ceiling) every session rewrite copies 20,000 full bodies. |
| **3. Hybrid: `workspace_doc_version` (tree manifest) + `workspace_doc_item_snap` (content-addressed item blobs)** | Each version holds a compact JSONB manifest mapping every `item_id -> {p: parent_id, o: ord, s: content_sha}`; actual `(title, body, attrs)` live once per unique `content_sha` per `(tenant_id, doc_id)` | **Chosen.** O(1) random access to any version; unchanged sections are never duplicated across versions; comparing two versions reads ONLY `item_snap` rows whose `content_sha` differs; `workspace_doc_rev_log` stays 100% untouched & append-only; retention pruning + orphan snap GC are trivial and safe. |

### 2.2 Schema (`<next>_workspace_doc_versions.sql`, number claimed via `do_rdb_migration_next`)

```sql
CREATE TABLE workspace_doc_item_snap (
    tenant_id   text        NOT NULL,
    doc_id      uuid        NOT NULL,
    content_sha text        NOT NULL CHECK (content_sha ~ '^[0-9a-f]{64}$'),
    title       text        NOT NULL DEFAULT '' CHECK (length(title) <= 1000),
    body        text        NOT NULL DEFAULT '' CHECK (length(body) <= 1000000),
    attrs       jsonb       NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(attrs) = 'object'),
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_item_snap_pk PRIMARY KEY (tenant_id, doc_id, content_sha),
    CONSTRAINT workspace_doc_item_snap_doc_fk FOREIGN KEY (tenant_id, doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);

CREATE TABLE workspace_doc_version (
    tenant_id             text        NOT NULL,
    doc_id                uuid        NOT NULL,
    version_no            bigint      NOT NULL CHECK (version_no >= 1),
    actor                 text        NOT NULL CHECK (length(actor) BETWEEN 1 AND 200),
    kind                  text        NOT NULL CHECK (kind IN (
                              'baseline', 'create', 'edit',
                              'restore_doc', 'restore_section', 'import', 'repair')),
    started_at            timestamptz NOT NULL DEFAULT now(),
    last_edit_at          timestamptz NOT NULL DEFAULT now(),
    closed_at             timestamptz NULL,
    start_doc_rev         bigint      NOT NULL CHECK (start_doc_rev >= 0),
    end_doc_rev           bigint      NOT NULL CHECK (end_doc_rev >= 0),
    edit_count            integer     NOT NULL DEFAULT 1 CHECK (edit_count >= 0),
    doc_title             text        NOT NULL CHECK (length(doc_title) BETWEEN 1 AND 500),
    doc_description       text        NOT NULL DEFAULT '' CHECK (length(doc_description) <= 1000),
    label                 text        NOT NULL DEFAULT '' CHECK (length(label) <= 120),
    restored_from_version bigint      NULL CHECK (restored_from_version IS NULL OR restored_from_version >= 1),
    restored_item_id      uuid        NULL,
    summary               jsonb       NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(summary) = 'object'),
    tree                  jsonb       NOT NULL CHECK (jsonb_typeof(tree) = 'object'),
    CONSTRAINT workspace_doc_version_pk PRIMARY KEY (doc_id, version_no),
    CONSTRAINT workspace_doc_version_doc_fk FOREIGN KEY (tenant_id, doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);

-- At most one open editing session per document at any moment.
CREATE UNIQUE INDEX workspace_doc_version_one_open
    ON workspace_doc_version (doc_id) WHERE closed_at IS NULL;

-- Fast newest-first pagination and named-version filtering.
CREATE INDEX workspace_doc_version_list
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC);
CREATE INDEX workspace_doc_version_named
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC) WHERE label <> '';
```

Key schema details:

- **`content_sha`**: lowercase hex SHA-256 of canonical UTF-8 payload `title + "\x00" + body + "\x00" + canonical_json(attrs)` (keys sorted recursively via Go `encoding/json.Marshal` on `map[string]any` / deterministic canonicalizer). Operational root-only keys (`topic_id`, `assets`) are stripped from the root item's `attrs` before hashing so linking a discussion topic or uploading an asset never creates spurious content diffs or gets clobbered on restore (§5.2).
- **`tree` JSONB shape**: object keyed by `item_id` (UUID string):
  ```json
  {
    "<root-uuid>": { "p": "", "o": 1, "s": "<64-hex-sha>" },
    "<sec-1-uuid>": { "p": "<root-uuid>", "o": 1, "s": "<64-hex-sha>" }
  }
  ```
  Compact keys (`p` = parent UUID or `""` for root, `o` = sibling `ord`, `s` = `content_sha`) keep each item entry to ~115 raw bytes (~30 bytes after PostgreSQL TOAST compression). Updating one section in an open session is a single-row `jsonb_set(tree, ARRAY[$item_id, 's'], to_jsonb($sha::text))`.
- **Immutability guard trigger on `workspace_doc_version` (`BEFORE UPDATE`)**:
  - When `OLD.closed_at IS NOT NULL`, **every column except `label` is immutable**: any `UPDATE` changing `tree`, `doc_title`, `doc_description`, `actor`, `kind`, `started_at`, `last_edit_at`, `closed_at`, `start_doc_rev`, `end_doc_rev`, `edit_count`, `summary`, `restored_from_version`, or `restored_item_id` raises `check_violation` (`workspace_doc_version_immutable`).
  - Once `closed_at` transitions from `NULL` to non-`NULL`, the version is sealed forever.
  - `restored_from_version` carries no FK so it stays an immutable audit reference even if an older version is later pruned under **[Q1 B]** (the store validates that the target version exists at restore time).
- **Runtime role grants (`runtime-grants.sql`)**:
  - `REVOKE UPDATE ON workspace_doc_item_snap FROM :"runtime_role";` (snapshots are content-addressed and immutable; `INSERT ... ON CONFLICT DO NOTHING` and `SELECT` are the only live operations; `DELETE` occurs via `ON DELETE CASCADE` on doc delete or via the snap GC sweep).
  - `REVOKE DELETE ON workspace_doc_version FROM :"runtime_role";` (doc delete cascades as the table owner, identical to `workspace_doc_rev_log` at `runtime-grants.sql:40`; if retention pruning is enabled under **[Q1 B]**, a `SECURITY DEFINER` function owned by a NOLOGIN `spool_doc_version_purger` role handles pruning, matching `rdb/0226` `personal.purge_deleted_contacts`).

### 2.3 Measured `prd` Storage Baseline and Cost Projection

Measured read-only on `prd` (`csi-spl-prd-pg`, 2026-12-11, `do_spl_db_query`, excluding `restricted_to_human IS NOT NULL` for individual rows, no document titles or text read):

#### Top 3 largest documents across `t1` + `csitea` (by body bytes)

| tenant | doc (8-hex) | `rev` | items (incl. root) | `title_bytes` | `body_bytes` | `attrs_bytes` | total text+attrs | existing `rev_log` rows |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `csitea` | `6d9ab068` | 52 | 52 | 1,452 | 239,852 | 1,212 | 242,516 B (237 KiB) | 52 |
| `csitea` | `eb770990` | 52 | 52 | 1,446 | 239,522 | 1,443 | 242,411 B (237 KiB) | 52 |
| `csitea` | `3947c99b` | 168 | 52 | 1,446 | 239,522 | 1,443 | 242,411 B (237 KiB) | 168 |

#### Top 3 largest documents in `t1` (by body bytes)

| tenant | doc (8-hex) | `rev` | items (incl. root) | `title_bytes` | `body_bytes` | `attrs_bytes` | total text+attrs | existing `rev_log` rows |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `t1` | `f37919a1` | 28 | 28 | 1,092 | 71,329 | 76 | 72,497 B (71 KiB) | 28 |
| `t1` | `78e51717` | 92 | 92 | 1,656 | 64,480 | 6,498 | 72,634 B (71 KiB) | 92 |
| `t1` | `8bb1751e` | 63 | 63 | 880 | 35,159 | 126 | 36,165 B (35 KiB) | 63 |

#### Top 3 documents by item count across `t1` + `csitea` (showing text-edit volume)

| tenant | doc (8-hex) | `rev` | items | `sum(item.rev - 1)` (text edits) | `body_bytes` |
|---|---|---:|---:|---:|---:|
| `csitea` | `f5614ae4` | 412 | 410 | **3,120** | 57,703 B |
| `csitea` | `530ba672` | 231 | 230 | 1 | 58,870 B |
| `csitea` | `88cfd398` | 178 | 170 | 182 | 0 B |

#### Whole-estate totals (`prd`, 2026-12-11)

| tenant | docs | items | raw text+attrs bytes | `rev_log` rows | `workspace_doc_item` total rel size | `workspace_doc_rev_log` total rel size |
|---|---:|---:|---:|---:|---|---|
| `csitea` | 782 | 14,227 | 11,180,378 B (10.7 MiB) | 23,242 | — | — |
| `system` | 336 | 3,669 | 4,254,560 B (4.1 MiB) | 3,731 | — | — |
| `t1` | 81 | 786 | 599,314 B (0.6 MiB) | 797 | — | — |
| **Total** | **1,199** | **18,682** | **16,034,252 B (15.3 MiB)** | **27,770** | **38 MB** (all tenants) | **9,592 kB** (all tenants) |

#### Storage projection (100 editing sessions per doc, 2 sections changed/session, conservative 2.5x PostgreSQL TOAST compression)

| document profile | full JSONB snapshot (not chosen) | chosen hybrid (manifest + deduped `item_snap`) | reduction |
|---|---:|---:|---:|
| Largest by bytes (`csitea 6d9ab068`, 52 items, 242.5 KiB) | 24.3 MB raw (~9.7 MB TOAST) | **1.77 MB raw (~0.71 MB TOAST)** | **~13.7x** |
| Largest in `t1` (`f37919a1`, 28 items, 72.5 KiB) | 7.3 MB raw (~2.9 MB TOAST) | **0.90 MB raw (~0.36 MB TOAST)** | **~8.1x** |
| Largest by items (`csitea f5614ae4`, 410 items, 58 KiB, 3,120 edits -> ~100 sessions) | 6.8 MB raw (~2.7 MB TOAST) | **4.8 MB raw (~1.4 MB TOAST)** | **~1.9x** (and 0 replay of 3,120 ops) |
| **Whole estate (1,200 docs × avg 25 sessions/year)** | ~400 MB raw (~160 MB TOAST) | **~35–60 MB disk/year** (incl. indexes) | Negligible (~$0.01/month Cloud SQL SSD) |

### 2.4 Pre-existing documents: Lazy Baseline Snapshot (Zero Backfill)

- Migration adds empty tables with zero data copy (`< 50 ms`, safe under `SET LOCAL lock_timeout = '5s'`).
- On `GET /v1/workspace/doctree/{doc}/versions` for a doc with 0 rows in `workspace_doc_version`: returns `versions: []`, `has_baseline: false`, `rev: doc.rev`, `head_token: "<doc.rev>:0:0"`; the UI shows an empty state ("No version history recorded yet — changes made from now on will appear here").
- On the **first write** to an existing doc with 0 rows in `workspace_doc_version`:
  - Structural ops (`add`, `move`, `delete`, `rename`): inside the same exclusive transaction, **before** mutating items, capture the pre-edit state as **Version 1** (`kind = 'baseline'`, `closed_at = doc.updated_at`, `actor = coalesce(nullif(doc.created_by, ''), 'system')`, `start_doc_rev = doc.rev`, `end_doc_rev = doc.rev`, `edit_count = 0`), then apply the write as **Version 2** (`kind = 'edit'`, open).
  - Text edits (`DocItemUpdateFieldBy`): use `UPDATE workspace_doc_item n SET ... FROM workspace_doc_item o WHERE n.doc_id = $1 AND n.id = $2 AND n.rev = $4 AND o.id = n.id RETURNING o.title, o.body, o.attrs, n.title, n.body, n.attrs, n.parent_id, n.ord, n.rev` (the pattern `workspace_docs_kinds.go:222` already uses for `rename`). Under lock 205, if `workspace_doc_version` has 0 rows for `doc_id`, build Version 1 (`kind = 'baseline'`, sealed) using the pre-edit `(o.title, o.body, o.attrs)` for `item_id`, and open Version 2 with the post-edit values.
  - Result: the **very first edit** to any existing document immediately produces a comparable pair (`v1 Baseline` vs `v2 Edit`) and supports instant undo via Restore!

### 2.5 Retention & Snapshot Garbage Collection (`[Q1]`)

- **Document deletion:** `ON DELETE CASCADE` on both `workspace_doc_version` and `workspace_doc_item_snap` removes all history automatically when a document is deleted.
- **Version retention (`[Q1]`):**
  - **[Q1 A] (recommended):** Keep all versions indefinitely (no automatic time/count pruning; projected ~35–60 MB/year estate-wide).
  - **[Q1 B]:** Retain the last 365 days per document (always preserving `version_no = 1`, the latest version, and any version with `label <> ''`), pruned in bounded batches by the existing DB retention sweep via a `SECURITY DEFINER` `spool_doc_version_purger` function.
- **Unreferenced `workspace_doc_item_snap` GC:** An open session that saves section X five times within 10 minutes creates up to 4 intermediate `item_snap` rows that are no longer referenced once the session updates `tree[X].s` to the 5th save. A lightweight chunked pass in the existing DB maintenance/retention sweep deletes `workspace_doc_item_snap` rows whose `content_sha` is referenced by no `workspace_doc_version.tree` of that `doc_id` AND whose `created_at < now() - interval '1 hour'` (the 1-hour grace guarantees no in-flight transaction's snap is ever touched). Because the sweep runs without `app.doc_human_id`, `human_lock` hides restricted documents from it, so restricted docs' snapshots are never wrongly deleted (same fail-safe pattern as `0306` / `0307`).

### 2.6 Security, RLS, Restricted Docs, and Doc ACLs

- **Row-Level Security on both `workspace_doc_version` and `workspace_doc_item_snap`:**
  - `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`.
  - `tenant_scope`: `tenant_id = NULLIF(current_setting('app.tenant_id', true), '')`.
  - `operator_scope`: `current_setting('app.rls_scope', true) = 'operator'`.
  - `doc_version_select_repo` / `doc_item_snap_select_repo`: `FOR SELECT USING (tenant_id = 'system')` (mirrors `0191_system_doc_tenant.sql:65-66`).
  - `human_lock AS RESTRICTIVE`:
    ```sql
    USING (doc_id IN (SELECT d.id FROM workspace_doc d))
    WITH CHECK (true)
    ```
    Mirrors `0256_workspace_doc_restricted_to_human.sql:59-67`. Because `workspace_doc` itself carries `human_lock`, a restricted document's versions and item snapshots return **0 rows (`404 not_found`)** to every other member, admin, agent token, act-as clone, and operator scope — fail-closed at the database layer.
- **Composite tenant FKs:** Both tables carry `FOREIGN KEY (tenant_id, doc_id) REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE` (spec 113 §2.2 seat 5: FK checks bypass RLS, so the FK itself enforces tenant match).
- **Hub ACL & Namespace inheritance:** Every version read calls `docTreeCaller(rbac.DocsRead)` + `DocHeadOf`; every restore/label write calls `docTreeCaller(rbac.DocsWrite)` (or admin check under **[Q3 B]**) + `DocHeadOf`. When spec 114 (`workspace_doc_acl_effect`) and spec 137 NS-2 (namespace readers/writers) are wired into `DocHeadOf` / `docTreeCaller`, history reads and restores automatically enforce the exact same document and namespace ACLs with zero separate policy to drift.
- **Cross-workspace move, copy, and purge:**
  - `channelmove/catalogue.go`: add `workspace_doc_version` and `workspace_doc_item_snap` (`Class: Moved, Set: "doc_id = ANY(@docs)"`).
  - `store/channel_move_docs_postgres.go`: stash and copy both tables alongside `workspace_doc_rev_log` (inserting `workspace_doc_item_snap` and `workspace_doc_version` after `workspace_doc`).
  - `store/channel_copy_apply_postgres.go`: register both tables in `cpCarried` as `false` (a channel snapshot copy creates brand-new `doc_id` and `item_id` UUIDs and starts fresh at v1, matching `workspace_doc_media: false` at `:80`; a channel move preserves identical IDs and carries full version history).
  - `orc/src/bash/run/spl-workspace-docs-purge.func.sh`: export `versions.json` and `item_snaps.json` counts in `spl_wsdoc_purge_export` and verify 0 rows remain after `ON DELETE CASCADE`.

### 2.7 Interaction with Media (`spec 190`) and Multi-Language (`spec 202`)

- **Media (`spec 190`, `rdb 0306`):**
  - Historical snapshots keep the exact markdown tokens (`![caption](/v1/workspace/doctree/<doc>/media/<sha256>.<ext>)`) and `attrs.img_http_path` / `attrs.assets` references stored in each section at that version.
  - **Quota safety:** Spec 190 Q6 A's 7-day orphan grace (`DocMediaSweep` checking live `workspace_doc_item`) is **NOT** extended to pin deleted blobs forever from old versions; deleting a 32 MiB video must still free workspace quota after 7 days.
  - **Within 7 days of removal:** Viewing an old version loads the media normally via `POST .../media/{name}/url`; restoring the section puts the token back into `workspace_doc_item`, so the next `DocMediaSweep` clears `unnamed_since = NULL` and keeps the object.
  - **After 7 days of removal:** The GCS object was swept. In the side-by-side compare view (or after restoring such a section), `POST .../media/{name}/url` returns `404` and the WUI displays the existing localized `ws_doctree.media_gone` placeholder ("Media no longer available") while still showing the exact filename / markdown token diff.
- **Multi-language (`spec 202`, v0.3):**
  - Per spec 202 §3.1, each language translation is its own `workspace_doc` row with its own `doc_id`. Therefore, each language copy automatically receives its own independent `workspace_doc_version` history with zero schema change.
  - When spec 202 L2 is live and a user opens Version Control from `/<lang>/workspace/docs?doc=<source_id>`, the WUI passes `?locale=<lang>` on `head()` to resolve the served `doc_id` (the `<lang>` translation when visible, else the source), calls the version routes on that served `doc_id`, and shows a language pill in the Version Control header (e.g., `English` or `Finnish`).
  - Restoring a translation restores ONLY that translation's `workspace_doc`, never overwriting the source document or other languages.

---

## 3. Version = Editing Session (Exact Rules, Owner Poll B)

### 3.1 Session boundary state machine

Configuration key in `csi-spl-cnf/csi-spl/all.env.yaml` (following `env.hub.env.SPOOL_HUB_*` Go durations at `:582-586`):
- `env.hub.env.SPOOL_HUB_DOC_VERSION_IDLE: "10m"` (Go duration, default `10m`, valid range `1m..24h` enforced in `api/internal/config/config.go`).

Every content write to `doc_id` by `actor` at timestamp `now` acquires version lock `pg_advisory_xact_lock(hashtextextended(doc_id, 205))` inside the write's transaction and runs one deterministic decision:

| event | condition on current latest version `L` | action |
|---|---|---|
| **First write to a pre-existing doc** | No rows in `workspace_doc_version` for `doc_id` | First insert sealed `v1` (`kind = 'baseline'`, `closed_at = doc.updated_at`), then apply the event below as `v2`. |
| **`DocCreate`** | New doc | Insert open `v1` (`kind = 'create'`, `closed_at = NULL`, `actor = creator`). Immediate `seedStarterDoc` + initial edits by the creator within 10 min fold into `v1` cleanly (no empty `v1` + starter `v2`). |
| **Same-actor edit** (`add`, `move`, `delete`, `rename`, `edit` title/body/attrs) | `L.closed_at IS NULL` AND `L.actor == actor` AND `now - L.last_edit_at <= idle_window` | **Fold into `L`**: update `L.last_edit_at = now`, `L.end_doc_rev = doc.rev`, `L.edit_count = L.edit_count + 1`, `L.doc_title`, `L.tree` (patch single item on text edit, or rebuild/update on structural op), and recompute `L.summary` against `L - 1`. |
| **Idle timeout elapsed** | `L.closed_at IS NULL` AND `L.actor == actor` AND `now - L.last_edit_at > idle_window` | **Seal `L`** (`SET closed_at = L.last_edit_at`), then insert new open `version_no = L.version_no + 1` (`kind = 'edit'`, `started_at = now`, `last_edit_at = now`, `closed_at = NULL`). |
| **Different editor** | `L.closed_at IS NULL` AND `L.actor != actor` | **Seal `L`** immediately (`SET closed_at = L.last_edit_at`), then insert new open `version_no = L.version_no + 1` (`kind = 'edit'`, `actor = new_actor`). Every version always has one unambiguous `actor`. |
| **Previous version already closed** | `L.closed_at IS NOT NULL` | Insert new open `version_no = L.version_no + 1` (`kind = 'edit'`). |
| **Restore** (`restore_doc` or `restore_section`) | Any `L` | If `L.closed_at IS NULL`, seal `L` (`SET closed_at = L.last_edit_at`). Insert **immediately sealed** `version_no = L.version_no + 1` (`kind = 'restore_doc' \| 'restore_section'`, `closed_at = now`, `restored_from_version = V`, `restored_item_id = item_id or NULL`). Subsequent edits always start a fresh version. |
| **Bulk import / tree repair** | Any `L` | Seal open `L` if any; insert immediately sealed version (`kind = 'import' \| 'repair'`, `closed_at = now`). |
| **Naming an open version (`[Q2 A]`)** | `PATCH .../versions/{v}` sets non-empty `label` while `closed_at IS NULL` | Set `label` and **seal immediately** (`SET closed_at = last_edit_at`) so further edits cannot mutate a named checkpoint. |
| **Non-content metadata writes** (`DocLock`, `PUT /topic` updating root `attrs.topic_id`, `wsdoc_assets.go` updating root `attrs.assets`) | Any `L` | **Do NOT open, fold, or seal a version.** Security locks and topic/asset links are operational metadata, not document content revisions. |

**Read-time active indicator:** When `GET /versions` returns a row with `closed_at IS NULL`:
- `is_open = (now() - last_edit_at <= idle_window)`.
- If `now() - last_edit_at > idle_window`, the API reports `is_open = false` and `effective_closed_at = last_edit_at` without requiring a background cron to sweep idle docs. (The next write seals `closed_at` in DB.)

### 3.2 How each version is named and summarized

- **Who:** `actor` stored (`HUM-<n>` for humans, `<box>`/`<agent>` for agents); hub resolves `actor_name` live from `humans.display_name` on read (fallback to `actor` if agent or deleted human).
- **When:** `started_at` and `last_edit_at` (RFC 3339 UTC); UI displays `last_edit_at` in local `YYYY-MM-DD HH:MM`, with hover tooltip showing session span (`started_at – last_edit_at`) and `edit_count`.
- **Summary (`summary` jsonb):** Computed cleanly against the previous version's manifest (`v - 1`, or empty tree for `v1`):
  ```json
  {
    "title_changed": false,
    "preamble_changed": true,
    "added": 2,
    "modified": 3,
    "deleted": 1,
    "moved": 1,
    "sample_titles": ["Scope", "Data model"]
  }
  ```
  - `sample_titles`: up to 2 titles of changed/added sections (truncated to 60 chars each) so the version list is scannable at a glance.
  - Note: for `restore_doc` / `restore_section`, UI renders localized `"Restored whole document from v{n}"` / `"Restored section from v{n}"` alongside the counts.
- **Named versions on top (`[Q2 A]`):** Optional `label` (`<= 120` chars, trimmed; e.g. `"Board review v1.0"`), displayed as a distinct pill on the version row and filterable via "Named only".

### 3.3 Deadlock-Free Lock Ordering Proof

Existing spec 113 lock order (`store/workspace_docs.go:113-171`, `workspace_docs_ops.go:250-308`):
- Structural ops: `wsDocAdvisory(doc, exclusive, seed=113)` -> `workspace_doc FOR UPDATE` -> `workspace_doc_item` rows.
- Text edits (`DocItemUpdateField`): `wsDocAdvisory(doc, shared, seed=113)` -> one `workspace_doc_item` row (`WHERE doc_id = $1 AND id = $2 AND rev = $4`).

With version recording added:
1. **Structural ops & restores**: `lock(113, exclusive)` -> `workspace_doc FOR UPDATE` -> `workspace_doc_item` mutations -> `lock(205, exclusive)` -> `workspace_doc_item_snap` + `workspace_doc_version`.
2. **Text edits (`DocItemUpdateFieldBy`)**: `lock(113, shared)` -> single-row `UPDATE workspace_doc_item` -> `lock(205, exclusive)` -> `workspace_doc_item_snap` + `workspace_doc_version`.

**Why zero deadlocks are possible:**
- A structural op (`113` exclusive) and a text edit (`113` shared) are mutually exclusive at lock `113` — they never execute concurrently on the same document.
- Two concurrent text edits on the same doc both hold `113` shared. Each locks **at most one** `workspace_doc_item` row BEFORE acquiring `205` exclusive:
  - If they target **different items** (`item A` vs `item B`), their row locks are disjoint, and both serialize cleanly at `205`. Under PostgreSQL `READ COMMITTED`, if opening a new version scans `workspace_doc_item` with plain `SELECT`, MVCC never blocks on row locks, and the second transaction sees the first's committed write after waiting at `205`.
  - If they target the **same item** (`item A`), one acquires `item A`'s row lock, bumps `item.rev`, records the version at `205`, and commits; the second unblocks on `item A`, sees `rev` no longer matches (`0 rows updated` -> `412 ErrDocStale`), and rolls back without ever requesting `205`.
- Therefore, no cycle exists in the wait-for graph. Proven empirically by the 8-writer concurrent Postgres test in §7.

---

## 4. Version Control Page & Side-by-Side Compare (Desktop Only)

### 4.1 Entry points and strict desktop-only gating (Owner `2d878190`, `5037dd4c`)

| surface | desktop (`>= 821 px`, `!stack.isMobile.value`) | phone (`<= 820 px`, `stack.isMobile.value`) |
|---|---|---|
| **Qto file tree right-click menu** (`QtoFileTree.vue:418-426`, `MENUS.doc`) | Includes `{ id: 'versions', icon: 'history', labelKey: 'ws_doctree.doc_menu.versions' }` ("Version control") between `rename` and `copy_link`. Clicking navigates to `/workspace/docs?doc=<id>&view=versions` (clearing `?repo=`). | **Not offered.** Omitted from `menuItems` whenever `drilling.value \|\| stack.isMobile.value`. |
| **Document header menu** (`WorkspaceDocFileMenu.vue` / `-doc-file-items.ts`) | Includes `{ id: 'versions', icon: 'history', labelKey: 'ws_doctree.doc_menu.versions' }` when `desktop === true && view !== 'versions'`. | **Not offered.** `docFileItems(view, empty, { desktop: false })` omits it. |
| **Direct URL on a phone** (e.g. a shared `/workspace/docs?doc=<id>&view=versions` link or window resized to `<= 820 px`) | Opens `WorkspaceDocVersions.vue` (lazy chunk). | **Does NOT load or render `WorkspaceDocVersions.vue`.** Renders a compact inline notice (`ws_doctree.versions.desktop_only`) with one button **Open document** (`?view=doc`). |

### 4.2 URL & navigation model

- **URL:** `/workspace/docs?doc=<id>&view=versions[&from=<vA>&to=<vB>]` (respecting any `/<lang>/` prefix automatically via Vue Router).
- **Why `?view=versions` instead of a new Nuxt page file:**
  - Keeps `wui/src/pages/workspace/docs.vue` unchanged (0 new routes across 19 locales in `router.options.ts`, 0 B initial-chunk delta).
  - Automatically preserves `layouts/default.vue:378` (`docsTreePage`), `section-strip.mjs:35`, `topic-pane.mjs:110` (`routeLeavesTopic` closes the right topic pane), and `signed-out-redirect*.mjs`.
  - Keeps the collapsible left `QtoFileTree` visible on desktop so the user can jump directly to another document's Version Control via right-click or fold the tree to a strip for maximum side-by-side compare width.

### 4.3 Layout and interaction

```text
+----------------------------------------------------------------------------------+
| [<- Back to document]  Doc title   [v12 versions] [EN]   [Prev Δ] [Next Δ]       |
| Comparing v9 (old)  <->  v12 (new)   [ ] Show unchanged   [Restore doc to v9]    |
+-------------------------+--------------------------------------------------------+
| Version history         |  OLD: v9 · FirstName · 2026-12-10 14:20  |  NEW: v12   |
| [ ] Named only [Q2 A]   +------------------------------------------+-------------+
|                         |  Document title (if changed):            |             |
| Old New                 |  Old [-deleted-] title                   | New [+add+] |
|  ○   ●  v12 [Current]   +------------------------------------------+-------------+
|         Editor · 15:02  |  -- 14 unchanged sections (click to expand) --         |
|         ~2 +1 · "Scope" +------------------------------------------+-------------+
|  ○   ○  v11             |  [Modified] 2.1 Data model       [Restore section v9]  |
|         Editor · 14:50  |  Old text with [-removed-] words  | New with [+added+] |
|  ●   ○  v9  [Sign-off]  +-----------------------------------+--------------------+
|         Editor · 14:20  |  [Moved 1.3 -> 3.1] 3.1 Retention [Restore section v9] |
|  ...                    |  (content unchanged - click to expand)                 |
| [Load older versions]   +-----------------------------------+--------------------+
|                         |  [Deleted] 2.4 Legacy notes      [Restore section v9]  |
|                         |  Full old section text            | (removed)          |
|                         +-----------------------------------+--------------------+
|                         |  [Added] 4.2 Rollout plan                              |
|                         |  (not in v9)                      | Full new text      |
+-------------------------+-----------------------------------+--------------------+
```

- **Default comparison on open:** Compares `v(N-1)` (Old, left) against `vN` (New, right). If `from`/`to` are in the URL query and valid, opens that pair. If only 1 version exists (`N = 1`), shows `v1` in read-only preview with a calm note ("Only one version exists so far").
- **Picking two versions:**
  - Two radio columns (`Old`, `New`) in the version list. Selecting an `Old` newer than `New` (or `New` older than `Old`) automatically swaps them so **Old is always on the left and New is always on the right** (Confluence rule, owner A).
  - Clicking a version row's quick action **"Compare with previous"** sets `from = v(k-1), to = v(k)`. Clicking **"Compare with current"** sets `from = v(k), to = vN`.
- **Section-level alignment & badges (6 states, dark + light themes, icon + text + colour — never colour-only):**
  1. `unchanged`: collapsed into clickable `"N unchanged sections"` separator bands (GitHub style) unless "Show unchanged" is toggled on.
  2. `modified`: side-by-side Old (left) vs New (right) with inline `<del>` (red highlight) and `<ins>` (green highlight) word diffs on `title`, `body`, `attrs.src` (code blocks in monospace line diff), `attrs.img_http_path` (image/media diff), and `attrs` meta lines (`key: value` sorted).
  3. `moved`: same `item_id` and `content_sha`, different `(parent_id, ord)` or outline number -> badge `Moved: 1.3 -> 3.1`, body collapsed by default with expand toggle so moves don't obscure text edits.
  4. `moved_and_modified`: badge `Moved (1.3 -> 3.1) & edited` + full side-by-side word diff.
  5. `added`: left cell hatched empty (`Not in v<from>`), right cell green-tinted full section.
  6. `deleted`: left cell red-tinted full section, right cell hatched empty (`Removed in v<to>`).
- **In-text diff engine (`wui/src/utils/doc-version-diff.mjs`):**
  - Pure ES module, zero external dependencies, tested directly under `node:test`.
  - Step 1: line-level LCS/Myers diff to align paragraphs/lines.
  - Step 2: within paired changed lines, word/whitespace token LCS diff producing `{type: 'eq' | 'del' | 'ins', text}` runs.
  - **Safety cap:** if a single section exceeds 50,000 characters or 4,000 tokens per side, degrades gracefully to line-level diff (and prints a subtle "Large section: line diff shown" note) so the browser main thread never freezes.
  - **XSS / CSP safety:** renders diff tokens via Vue text interpolation (`{{ run.text }}`), **never** `v-html`.
- **Keyboard navigation (desktop):** `j` / `k` (or `[` / `]`) jump to next/previous changed section (respecting `useMsgShortcutsOn()` and ignoring inputs/overlays); `Escape` closes any open confirm/label dialog.

---

## 5. Restore Semantics, Concurrency, and Permissions (Owner Poll A)

### 5.1 Non-destructive history invariant

- **Restore never deletes or edits any existing version.** Every restore runs in one transaction under `wsDocAdvisory(doc, exclusive, 113)` + `workspace_doc FOR UPDATE`, bumps `workspace_doc.rev`, appends a `workspace_doc_rev_log` entry (`{"kind": "restore_doc"|"restore_section", "from_version": V, ...}`), seals any open session, and inserts a **new, immediately sealed** `workspace_doc_version` row (`version_no = prev + 1`, `restored_from_version = V`).
- Undoing a restore is simply restoring the version immediately before it.

### 5.2 Whole-document restore (`scope: "doc"`)

Restores the document to match version `V` while preserving operational metadata and all spec 113 hierarchy invariants (I1–I6):

- **Restored:** `workspace_doc.title`, `workspace_doc.description`, hidden root `body` (preamble), and all visible items (`parent_id IS NOT NULL`: exact tree hierarchy, `ord`, `title`, `body`, `attrs`, keeping their original `item.id` UUIDs from `V` so `#ws-doc-<item>` permalinks stay valid).
- **Preserved (NEVER overwritten by restore):**
  - `workspace_doc.restricted_to_human` (security lock cannot be lifted by restoring an older version!)
  - `workspace_doc.namespace_id` and `workspace_doc_node` file-tree placement
  - Live hidden root `attrs.topic_id` (linked discussion topic) and `attrs.assets` (asset registry)
- **Conflict-free SQL execution order (respects non-deferrable `ON DELETE RESTRICT` parent FK `0157:66-67` AND deferrable `sibling_ord` UNIQUE `0157:62-63`):**
  1. Check `len(V.tree) - 1 <= DocTreeMaxItems` (else `413 doc_too_large`).
  2. Check optimistic concurrency precondition `head_token` (§5.4; else `412 stale_rev`).
  3. `SET CONSTRAINTS workspace_doc_item_sibling_ord DEFERRED`.
  4. Park all currently live non-root items that also exist in `V` (`keep_ids`) directly under the hidden `root_id`: `UPDATE workspace_doc_item SET parent_id = $root WHERE doc_id = $1 AND parent_id IS NOT NULL AND id = ANY($keep_ids)`. Now zero surviving items point to any item scheduled for deletion.
  5. Delete live non-root items not in `V` (`drop_ids`) **bottom-up by depth DESC** (computing depths of `drop_ids` via recursive CTE, deleting max depth down to 1 so `ON DELETE RESTRICT` never fires on a parent before its children).
  6. Insert items present in `V` that do not exist in the live doc **top-down by depth ASC** (root's children first, then grandchildren), with their original `id` UUIDs from `V`, `rev = 1`, and snapshot `(title, body, attrs)`.
  7. Update surviving items (`keep_ids`) to their target `(parent_id, ord, title, body, attrs)` from `V`, bumping `rev = rev + 1, updated_at = now()`.
  8. Update hidden root `body` (merging live `topic_id` / `assets` back into root `attrs`) and `workspace_doc` (`title`, `description`).
  9. Call `d.bump` (`workspace_doc.rev + 1` + `workspace_doc_rev_log` entry `{"kind": "restore_doc", "from_version": V, "items": n}`), seal any open version, and insert the new immediately-sealed `workspace_doc_version` (`kind = 'restore_doc'`, `restored_from_version = V`).
  10. `COMMIT`: triggers deferred `workspace_doc_item_sibling_ord` and `workspace_doc_item_tree` checks, guaranteeing invariants I1–I6 hold atomically.

### 5.3 Single-section restore (`scope: "section"`, `item_id`)

| case | condition | behaviour |
|---|---|---|
| **1. Hidden root (preamble)** | `item_id == root_id` | Restores root `body` from `V`, preserving live `attrs.topic_id` and `attrs.assets`. Bumps `root.rev` and `workspace_doc.rev`; writes sealed `restore_section` version. |
| **2. Live section** | `item_id` exists in both `V` and live doc | Updates `item_id`'s `title`, `body`, `attrs` to `V`'s snapshot (`rev = rev + 1`). Preserves current tree position so unrelated reordering done since `V` is not scrambled. Bumps `workspace_doc.rev`; writes sealed `restore_section` version. |
| **3. Deleted section** | `item_id` existed in `V`, absent in live doc | Re-inserts `item_id` with its original UUID and content from `V`, **plus any descendants of `item_id` in `V` that are also absent in the live doc** (descendants that were moved elsewhere and still live are not duplicated). Placement: under `V`'s original `parent_id` at `min(V.ord, max_ord + 1)` (shifting following siblings `+1`), or if that parent was also deleted, under the nearest surviving ancestor in `V`'s chain (falling back to the hidden root at `max_ord + 1`) and returning `reattached_under: <parent_id>` so the UI notifies the user. |
| **4. Section added after `V`** | `item_id` not present in `V` | Refused with `422 item_not_in_version`. (Deleting a newer section is done explicitly in the editor or via whole-doc restore, never hidden behind a "Restore" button.) |

### 5.4 Concurrent editor safety (`head_token`)

- Because spec 113 text edits (`DocItemUpdateField`) bump `workspace_doc_item.rev` **without** bumping `workspace_doc.rev`, checking `workspace_doc.rev` alone would fail to detect a concurrent text-only edit made while a user was viewing the Version Control page!
- Therefore, `GET /versions` and `GET /versions/compare` return a `head_token` string: `"<doc.rev>:<latest_version_no>:<latest_edit_count>"`.
- `POST /versions/{v}/restore` requires `head_token` (or `rev` + `head_token`; explicit no-precondition applies only when `head_token == ""` and `rev == 0`, matching `DocItemDeleteSubtree`).
- Inside the exclusive doc lock, the store computes the live `head_token` and returns **`412 stale_rev`** if either `doc.rev` OR `(latest_version_no, latest_edit_count)` moved — protecting against **both** concurrent structural ops and concurrent text edits! The WUI shows the stale reload banner and never overwrites.

### 5.5 Permissions (`[Q3]`)

- **List, view, compare (`GET`):** `rbac.DocsRead` + `DocHeadOf` (`human_lock` + future doc/namespace `read` ACL). Includes `demo_user` and workspace readers of `fs=repo`.
- **Restore & name version (`POST .../restore`, `PATCH .../versions/{v}`):**
  - **[Q3 A] (recommended):** `rbac.DocsWrite` + `DocHeadOf` (+ future doc/namespace `edit` ACL); refused `403` for `demo_user`, refused `403 repo_docs_read_only` for non-operator writers on `fs=repo`.
  - **[Q3 B]:** Requires workspace admin (`rbac.Admin` / `rbac.TenantSettings`) in addition to `rbac.DocsWrite`; regular editors can view and compare, only admins can restore.
- **UI reflection:** Restore and Name buttons are hidden when the caller lacks the required permission or when viewing a read-only `fs=repo` document (and the hub enforces the rule independently).

---

## 6. API Routes, WUI Components, i18n Keys & Performance Budget

### 6.1 Hub HTTP API (`api/internal/hub/wsdoc_versions.go`, routes in `wsdoc_tree.go:routeDocTree`, OpenAPI in `api/internal/hub/openapi.json`)

| method & path | query / body | perm | response (`200 OK`) | errors |
|---|---|---|---|---|
| `GET /v1/workspace/doctree/{doc}/versions` | `?limit=50` (1..200), `?before=<v>`, `?named=1`, `?fs=workspace\|repo` | `DocsRead` | `{doc, rev, head_token, total, has_more, versions: [VersionMeta]}` | `400 bad_query`, `404 not_found` |
| `GET /v1/workspace/doctree/{doc}/versions/{v}` | `?fs=workspace\|repo` | `DocsRead` | `{doc, version: VersionMeta, doc_title, doc_description, items: [docTreeItem]}` | `400`, `404`, `413 doc_too_large` |
| `GET /v1/workspace/doctree/{doc}/versions/compare` | `?from=<vA>&to=<vB>&unchanged=0\|1&fs=...` | `DocsRead` | `{doc, head_token, from: VersionMeta, to: VersionMeta, doc_meta, preamble, stats, sections: [CompareSection]}` | `400 bad_query` (`from==to`, non-int), `404 not_found`, `413 doc_too_large` |
| `POST /v1/workspace/doctree/{doc}/versions/{v}/restore` | `{scope: "doc"\|"section", item_id?, rev, head_token}` | `DocsWrite` (`[Q3]`) | `{rev, version_no, head_token, restored_from_version, scope, item_id?, reattached_under?}` | `400`, `403`, `404`, `412 stale_rev`, `413 doc_too_large`, `422 item_not_in_version` |
| `PATCH /v1/workspace/doctree/{doc}/versions/{v}` (`[Q2 A]`) | `{label}` (`<= 120` chars; `""` clears) | `DocsWrite` | `{version_no, label, closed_at}` | `400 bad_request`, `403`, `404` |

`VersionMeta` JSON fields:
`{version_no, actor, actor_name, kind, label, started_at, last_edit_at, closed_at, is_open, edit_count, doc_title, summary, restored_from_version, restored_item_id}`.

**CLI parity (`cmd/spool/doctree_versions.go` + `do_spl_desk_doctree`):**
- `spool doctree versions <doc>` (read)
- `spool doctree version-show <doc> <v>` (read)
- `spool doctree version-restore <doc> <v> [--item <item_id>] [--rev <rev>] [--head-token <tok>]` (write; dry-run by default in `do_spl_desk_doctree` unless `DRY_RUN=0`).

### 6.2 WUI Components and Pure Modules

| path | role | chunk |
|---|---|---|
| `wui/src/utils/doc-version-diff.mjs` | Pure line + word LCS diff, work cap, `collapseUnchangedBands`, meta `attrs` line diff | Lazy (`WorkspaceDocVersions` chunk) |
| `wui/src/components/workspace-docs/-doc-versions-api.ts` | Typed client (`listVersions`, `getVersion`, `compareVersions`, `restoreVersion`, `labelVersion`) + mock bridge | Lazy (`WorkspaceDocVersions` chunk) |
| `wui/src/components/workspace-docs/WorkspaceDocVersions.vue` | Version Control page shell: sticky top bar, two-column layout, restore `UiConfirm`, stale-rev reload banner | Lazy via `defineAsyncComponent` |
| `wui/src/components/workspace-docs/WorkspaceDocVersionList.vue` | Version timeline, Old/New radio columns, quick compare actions, named-only filter, pagination, label `UiDialog` | Lazy |
| `wui/src/components/workspace-docs/WorkspaceDocVersionCompare.vue` | Side-by-side Old (left) vs New (right) compare canvas, doc title/preamble diff, collapsed unchanged bands, per-section diff cards & restore action | Lazy |
| `wui/src/components/workspace-docs/-doc-file-items.ts` | Modified: accept `{ desktop?: boolean }`; add `versions` entry only when `desktop && view !== 'versions'` | Existing docs chunk |
| `wui/src/components/workspace-docs/QtoFileTree.vue` | Modified: add `versions` entry to `MENUS.doc` only when `!drilling && !stack.isMobile`; emit `versions` | Existing docs chunk |
| `wui/src/components/workspace-docs/WorkspaceDocsLayout.vue` | Modified: handle `@versions` from `QtoFileTree` -> navigate `?doc=<id>&view=versions` | Existing docs chunk |
| `wui/src/components/workspace-docs/WorkspaceDocsPage.vue` | Modified: `View = 'doc' \| 'grid' \| 'versions'`, async-import `WorkspaceDocVersions`, desktop-only notice on mobile | Existing docs chunk |
| `wui/src/components/workspace-docs/-doctree-mock.ts` | Modified: mock version history, compare, restore, and stale-token handling for e2e tests | Existing lazy mock chunk |

### 6.3 Performance Budget

- **First screen / initial JS entry chunk:** **0 B delta** (`pages/workspace/docs.vue` and `router.options.ts` untouched; verified by static-import unit test + `nuxt generate` 160 KB budget check).
- **Normal `/workspace/docs` read/edit load:** **0 B delta** from `WorkspaceDocVersions.vue`, `WorkspaceDocVersionList.vue`, `WorkspaceDocVersionCompare.vue`, `doc-version-diff.mjs`, and `-doc-versions-api.ts` (loaded strictly on demand when `view === 'versions'` on desktop).
- **Phone load:** **0 B** — `WorkspaceDocVersions` is never mounted when `stack.isMobile.value === true`.
- **Compare API payload:** `unchanged=0` by default returns full text ONLY for changed/moved/added/deleted sections; unchanged sections return only `{item_id, status: "unchanged", outline, title}` so comparing two versions of a 410-section doc where 2 sections changed transfers ~5 KiB instead of 60+ KiB.

### 6.4 i18n Keys (all 19 locales, verified with `do_spl_lang_review_gct`)

All user-visible strings use `$t(...)` / `t(...)` (developer guide §2.7), added to `wui/i18n/locales/en.json` and all 18 other locales (`bg, el, es, et, fi, he, lt, lv, mk, nl, pl, ro, ru, sk, sr, sv, tr, uk`), passing `i18n-parity.test.mjs`, `i18n-untranslated.test.mjs`, `i18n-no-raw-text.test.mjs`, and `do_spl_lang_review_gct` (`Lang-review: gct <run id>`):

- Menu entry: `ws_doctree.doc_menu.versions` (`"Version control"`)
- Page & navigation: `ws_doctree.versions.title`, `back_to_doc`, `desktop_only`, `desktop_only_open`, `empty`, `single_version`, `loading`, `load_older`, `count`, `current`, `active_session`, `named_only`
- Compare header & controls: `old_col`, `new_col`, `comparing`, `prev_change`, `next_change`, `show_unchanged`, `hide_unchanged`, `unchanged_band` (`"{n} unchanged sections"`), `large_section_line_diff`, `no_changes`
- Section & doc statuses: `doc_title_label`, `preamble_label`, `status_added`, `status_deleted`, `status_modified`, `status_moved` (`"Moved: {from} -> {to}"`), `status_moved_modified` (`"Moved ({from} -> {to}) & edited"`), `status_unchanged`, `not_in_old`, `removed_in_new`, `code_label`, `meta_label`
- Session summary: `kind_baseline`, `kind_create`, `kind_restore_doc` (`"Restored document from v{v}"`), `kind_restore_section` (`"Restored section from v{v}"`), `summary_counts` (`"+{added} ~{modified} -{deleted}"`), `compare_prev`, `compare_current`
- Restore & naming: `restore_doc`, `restore_doc_title`, `restore_doc_body`, `restore_section`, `restore_section_title`, `restore_section_body`, `restore_confirm`, `restoring`, `restored_ok`, `restored_reattached`, `stale_conflict`, `name_version`, `name_label`, `name_placeholder`, `name_save`, `name_clear`

---

## 7. Verification Matrix (RED / GREEN Controls)

Every build row ships with its red control proven before green:

| # | test file | verifies | red control (must fail before fix / with planted bug) |
|---|---|---|---|
| **T1** | `orc/src/bash/tests/workspace-doc-versions-migration.tst.sh` | Migration DDL, composite tenant FKs, FORCE RLS (`tenant_scope`, `operator_scope`, `select_repo`, `human_lock`), immutability trigger on sealed versions (`closed_at IS NOT NULL`), runtime `REVOKE UPDATE` on `item_snap` & `REVOKE DELETE` on `version`, `ON DELETE CASCADE` | Dropping `human_lock` leaks a restricted doc's version to another human; removing immutability trigger permits mutating a closed version's `tree` |
| **T2** | `api/internal/store/workspace_doc_versions_test.go` (Postgres) | Session grouping (same actor <= 10m folds; > 10m idle seals & opens; different actor seals & opens; restore seals & writes dedicated sealed version; lazy baseline on pre-existing doc; `DocLock`/topic/asset writes skip versioning); whole-doc restore & section restore (live, deleted with live parent, deleted with missing parent reattached, item not in version -> 422); I1–I6 invariants post-restore; operational root `attrs` + `restricted_to_human` preserved; 8-writer concurrent test (0 deadlocks, `lock_waits > 0`, latest version tree == live DB); stale `head_token` on concurrent text edit -> `412` | Disabling `head_token` edit_count check allows silent overwrite of a concurrent text edit (test fails); skipping lock 205 causes concurrent session corruption / unique violation |
| **T3** | `api/internal/store/rls_test.go`, `crosstenant_test.go`, `system_tenant_test.go`, `channel_move_docs_postgres_test.go`, `channel_copy_apply_postgres_test.go`, `orc/src/bash/tests/spl-workspace-docs-purge.tst.sh` | Cross-tenant isolation (0 rows), `system` tenant read-only, channel move preserves versions + snaps, purge exports and cascades cleanly | Removing a table from `rlsTables` or `catalogue.go` turns the registry tests red |
| **T4** | `api/internal/hub/wsdoc_versions_test.go` (Postgres) | All 5 HTTP routes: pagination, `compare` classification (`added`/`modified`/`deleted`/`moved`/`moved_and_modified`/`unchanged`, `unchanged=0` omits unchanged bodies), whole-doc & section restore, `412 stale_rev` after text edit, `403` for `demo_user` restore, `403 repo_docs_read_only` for `fs=repo` restore, `404` for restricted doc by other human/admin/agent, `413` above `DocTreeMaxItems`, `PATCH` label seals open version | Removing `docTreeHuman` or `DocsWrite` check lets a foreign human / `demo_user` succeed (test fails) |
| **T5** | `wui/tests/unit/doc-version-diff.test.mjs`, `doc-file-items.test.mjs`, `doc-versions-chunk.test.mjs` | Line + word LCS diff accuracy, work-cap fallback, unchanged-band collapse, `docFileItems(..., { desktop: false })` omits `versions`, 0 static imports of `WorkspaceDocVersions` / `doc-version-diff` outside `defineAsyncComponent` | Adding a static import of `WorkspaceDocVersions.vue` in `WorkspaceDocsPage.vue` turns `doc-versions-chunk.test.mjs` red |
| **T6** | `wui/tests/e2e/qto-doc-versions.test.mjs` (Chrome, mock tenant) | Desktop (1280×800): right-click tree -> Version control; doc menu -> Version control; version list & Old/New radio pair (enforces old left, new right); side-by-side `<del>`/`<ins>` diff + Added/Deleted/Moved badges + expand unchanged; section restore & whole-doc restore create new versions and update doc; stale `head_token` shows reload banner. Phone (390×844): neither tree menu nor doc menu shows Version control; direct `?view=versions` shows desktop-only notice and never mounts `WorkspaceDocVersions`. | Showing `versions` in mobile menu or swapping left/right order turns the e2e red |

---

## 8. Open Questions for the Owner (Poll-Ready)

Only three policy questions remain; everything else is settled by section 0. First option of each is the recommendation.

Recommended: **Q1 A, Q2 A, Q3 A**.

```poll
Q1. How long should Qto document versions be kept?
(A) Keep all versions forever (~35-60 MB/year across the estate; deleted only when the document is deleted)
(B) Keep the last 365 days per document (always keeping v1, the latest version, and any named version)
Q2. Should users be able to add optional custom names to versions (e.g. "Q4 sign-off") in v1?
(A) Yes: include optional "Name version" labels and a "Named only" filter in v1
(B) No: automatic session versions only in v1 (who, when, change summary)
Q3. Who may restore a document or section to an older version?
(A) Anyone who can edit the document (docs.write; restore creates a new version and never rewrites history)
(B) Workspace admins / owners only (editors can view and compare; only admins can restore)
```

---

## 9. Version Log

- **v0.1** (2026-12-11, `a-891`): initial draft on `origin/master` `7551983793` with read-only `prd` storage measurements, hybrid content-addressed schema, editing-session state machine, deadlock-free lock proof, Confluence-style desktop-only Version Control page design, conflict-free restore algorithm, API/WUI/i18n/test contracts, build lanes (`tasks.md`), and owner poll Q1–Q3.

<!-- version: 0.1.0 · updated: 2026-12-11 · last-edit: 2026-12-11T01:28:00Z -->
