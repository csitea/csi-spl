# Spec 205: Qto Document Version Control Page (Version List, Side-by-Side Compare, Restore)

Status: **v0.7 (owner poll `38f19445` settled in msg `30fbf1d7`: Q1 A, Q2 A, Q3 A; R7 PASS by `c-899` + delta PASS by `c-017` on `88d900d4c8`, notes W1 & N1–N4 folded)** (2026-12-11). Lane `a-891` (`agy`, `specs_and_docs`). Docs only: this spec builds nothing (`../README.md` §2.4).
Epic: **SPL-2403**. Issue: **SPL-7671**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:d32ecff8-59be-46cd-9ba6-5cd288d2a84e` (`t1`, task `dispatch-qto-doc-versions`; owner poll `38f19445` answered in msg `30fbf1d7`: Q1 A, Q2 A, Q3 A).
Parent spec: [113 workspace docs (Qto)](../113-workspace-docs-qto/spec.md).
Builds on & reconciles with: [114 workspace doc privacy and sharing](../114-workspace-doc-privacy-sharing/spec.md), [120 Qto doc tree](../120-qto-doc-tree/spec.md), [125 B8 per-person doc lock](../125-netvisor-integration/spec.md), [137 Qto as the only doc editor](../137-qto-only-doc-editor/spec.md), [138 Qto section links](../138-qto-section-links/spec.md), [190 media in Qto docs](../190-qto-doc-media/spec.md), and [202 Qto docs in several languages](../202-qto-docs-multilang/spec.md).
Build tasks: [tasks.md](tasks.md).

**Numbering & collision note:** Checked on `origin/master` `7551983793` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3` -> `202-qto-docs-multilang`, `204-qto-link-long-prompts`, `README.md`; `git ls-remote origin 'refs/heads/*' | grep -iE '205|version'` -> no `205-*` branch). `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` is currently edited by live lane `a-443` (`SPL-7642`, `lane-map.sh --check` exit 3), so this WIP draft does not touch `113/spec.md`; the single link line from `113/spec.md` to `205-qto-doc-versions/spec.md` is added when landing after `a-443` finishes (or in row `V8`).

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`, `orc/` = `csi-spl-orc/`. Every `file:line` and `git grep` claim was verified on `origin/master` `7551983793`; every `prd` size measurement was run read-only via `do_spl_db_query` on 2026-12-11; write-latency and WAL measurements (§2.3.1) were run on a throwaway `postgres:16-alpine` container on 2026-12-11.

---

## 0. Owner Requirements and Decisions (Verbatim, HUM-10, `t1` topic `d32ecff8`)

| msg | text (verbatim) |
|---|---|
| `cf2c60ce` | "we need version comparing in the qto docs , which works similarly to the confluence doc -versions comparing , so old to new left to right ( could use github approach also ) - for each document to work separately" |
| `2d878190` | "aka there should be right click version control page and the actions should be perfomranble there .." |
| `5037dd4c` | "this feature should not be implmented for mobile for now" |
| `182ee991` (poll `7df222c0`) | **View = A**: side by side, old left, new right (Confluence); **Version = B**: changes grouped per editing session (e.g. 10 min idle ends a version); **Restore = A**: yes: restore the whole doc or one section to that version |
| `30fbf1d7` (poll `38f19445`) | **Q1 = A**: keep versions forever (~35-60 MB/year in all; removed only with the document); **Q2 = A**: named versions, with a "Named only" filter; **Q3 = A**: anyone who can edit the document may restore (a restore is a new version, nothing is lost) |

Settled constraints that bind every section below:

- **D1 (Per-document, Confluence-style side-by-side compare):** Each document has its own version history; comparing two versions displays **old on the left, new on the right**, at section level with in-text diffs and clear moved/added/deleted markers.
- **D2 (Version = editing session):** Edits are grouped into sessions (10-minute idle timeout closes a session; a different editor starts a new session; a restore creates its own dedicated version).
- **D3 (Restore whole doc or one section):** Both whole-document restore and single-section restore are supported; restore always appends a new version and never rewrites history.
- **D4 (Entry points & desktop-only):** Reached by right-clicking a document in the Qto file tree and from the open document's header menu. **Desktop only for now**: no mobile layout is built, and neither menu offers the "Version control" entry on a phone (`<= 820 px`).
- **D5 (Retention — keep forever, msg `30fbf1d7` Q1 A):** Keep all versions indefinitely (no automatic time- or count-based pruning); versions are removed only when the document itself is deleted (`ON DELETE CASCADE`).
- **D6 (Named versions in v1, msg `30fbf1d7` Q2 A):** Editors may assign, update, or clear optional custom names (`label <= 120` chars) on versions (`PATCH .../versions/{v}`, stamping `label_by` and `label_at` on every set, rename, or clear), and the Version Control list provides a "Named only" filter (`?named=1`).
- **D7 (Restore permission — editors, msg `30fbf1d7` Q3 A):** Anyone who can edit the document (`rbac.DocsWrite` + `DocHeadOf`, plus future doc/namespace edit ACL once spec 114 / spec 137 NS-2 wire it) may restore a whole document or a single section; read-only roles (`demo_user`) and `fs=repo` remain read-only. No workspace-admin gate is added because restore always appends a new version and never loses history.

---

## 1. Current State on `origin/master` (`7551983793`)

### 1.1 Document tables, rev log, and what is missing today

| fact | verified location (`7551983793`) |
|---|---|
| Document header: `workspace_doc (id, tenant_id, title, rev, created_by, created_at, updated_at)`, plus `description`, `restricted_to_human`, `namespace_id` | `rdb/0157_workspace_docs.sql:33-42`, `0164_workspace_doc_description.sql`, `0256_workspace_doc_restricted_to_human.sql:48-50`, `0349_workspace_doc_namespace.sql:219` |
| Document sections: `workspace_doc_item (id, tenant_id, doc_id, parent_id, ord, title <= 1000, body <= 1 000 000, attrs jsonb, rev, timestamps)`; one hidden root (`parent_id IS NULL, ord = 1`) holds preamble in `body`, plus operational root `attrs` keys: `topic_id`, `assets`, and `goal` | `rdb/0157_workspace_docs.sql:44-69`, `api/internal/hub/wsdoc_tree.go:1064`, `api/internal/store/workspace_docs_assets.go`, `api/internal/hub/roadmap_goal_docs.go:216-220` |
| Existing rev log: `workspace_doc_rev_log (tenant_id, doc_id, rev, op jsonb, actor, created_at)`, PK `(doc_id, rev)`, append-only (`REVOKE UPDATE, DELETE` for runtime login) | `rdb/0157_workspace_docs.sql:71-81`, `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql:40` |
| **Gap 1 — Text edits are NOT logged at all:** `DocItemUpdateField` (`title`, `body`, `attrs`) takes a shared advisory lock (`wsDocAdvisory(..., true)`), bumps only `workspace_doc_item.rev` and `workspace_doc_item.updated_at` (not `workspace_doc.updated_at`), takes no `actor` argument, and writes **zero** rows to `workspace_doc_rev_log` | `api/internal/store/workspace_docs_ops.go:241-295, 307`; `api/internal/hub/wsdoc_tree.go:1010-1032` |
| **Gap 2 — Structural ops do not store content:** `add` logs `{kind, where, item, anchor, to_parent, to_ord}` without `title`/`body`/`attrs`; `delete` logs `{kind, item, from_parent, from_ord, items}` without the deleted subtree's rows; `rename` logs `{kind, from, to}`; `lock` logs `{kind, on}` | `api/internal/store/workspace_docs_ops.go:81-82, 146-147, 234-235`; `workspace_docs_kinds.go:233`; `workspace_doc_lock.go:44` |
| **Gap 3 — Out-of-store writer:** `orc/src/bash/run/spl-doc-tree-repair.func.sh:129,150` directly `UPDATE`s `workspace_doc_item` `parent_id`/`ord` inside its repair transaction (the only other item writers outside `workspace_docs*.go` are channel move/copy, covered in §2.6; no bulk importer exists on master) | `orc/src/bash/run/spl-doc-tree-repair.func.sh:129,150,159-170` |
| **Gap 4 — No reader exists:** no HTTP route, CLI verb, or WUI component reads `workspace_doc_rev_log` (`git grep -n workspace_doc_rev_log -- csi-spl-api csi-spl-wui` returns only store writes, channel move/copy, and tests) | `api/internal/hub/wsdoc_tree.go:122-152` |
| **Consequence for existing docs:** prior edits before this feature cannot be reconstructed retroactively; pre-existing documents begin their history with a lazy baseline snapshot captured before the first post-deploy write (§2.4) | — |

### 1.2 Access control, RLS, media, and multi-language today

- **Hub door (`docTreeCaller`):** `api/internal/hub/wsdoc_tree.go:178-205` checks `rbac.DocsRead` or `rbac.DocsWrite` (`internal/rbac/rbac.go:40-41`; `demo_user` holds `DocsRead` only, `:307`), calls `docTreeHuman` (`api/internal/hub/wsdoc_lock.go:32-42`) to set `app.doc_human_id` only for a non-act-as signed-in human, and routes `?fs=repo` to `store.SystemTenant` (read-only unless operator-workspace admin/agent, `wsdoc_tree.go:195-220`).
- **Database RLS:** All Qto tables carry `ENABLE` and `FORCE ROW LEVEL SECURITY`, `tenant_scope` + `operator_scope` (`0157:84-109`), `*_select_repo` (`0191_system_doc_tenant.sql:59-66`), and `human_lock AS RESTRICTIVE` (`0256:52-67`, hiding locked docs from all other humans, admins, agents, act-as clones, and operator scope).
- **Per-node & namespace ACLs:** `workspace_doc_acl` + `workspace_doc_acl_effect(tenant, node, subjects, action)` (`0192_workspace_doc_acl.sql:28-70`) and `workspace_doc_namespace` (`0349_workspace_doc_namespace.sql`) exist in RDB; once hub routes enforce them (spec 114 / spec 137 NS-2), version routes inherit them automatically by calling the same `docTreeCaller` + `DocHeadOf` gate (§2.6).
- **Media (`spec 190`):** `workspace_doc_media` (`0306_workspace_doc_media.sql:54-68`) tracks `qto-media/<doc>/<sha256>.<ext>` objects; `DocMediaSweep` (`store/workspace_docs_media.go:141-174`) marks a row `unnamed_since = now` when no current `workspace_doc_item` references its token and deletes row + GCS object 7 days later (spec 190 Q6 A). Legacy `qto-assets/` uses `spool_doc_asset_held(sha)` (`0307_workspace_doc_asset_held.sql:84-96`).
- **Multi-language (`spec 202`, v0.3, planned):** Each translation is its own `workspace_doc` row linked via `workspace_doc_translation (source_doc_id, lang, doc_id)` (`specs/202-qto-docs-multilang/spec.md:177-202`).
- **Cross-cutting table registries:** Any new `workspace_doc_*` table MUST also be registered in: `api/internal/store/rls_test.go` (`TestRLSCoversEveryTenantTable`), `crosstenant_test.go`, `system_tenant_test.go`, `api/internal/channelmove/catalogue.go`, `store/channel_move_docs_postgres.go`, `store/channel_copy_apply_postgres.go`, `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql`, `orc/src/bash/run/spl-workspace-docs-purge.func.sh`, and `orc/src/bash/run/spl-doc-tree-repair.func.sh`.

### 1.3 WUI entry points, routing, and mobile detection today

- **Route & chunk budget:** `/workspace/docs` (`wui/src/pages/workspace/docs.vue:1-15`) is a 15-line async shell loading `WorkspaceDocsLayout.vue` via `defineAsyncComponent`, keeping the initial entry chunk within its 160 KB ceiling (spec 113 9g: initial JS delta `<= 100 B`). `WorkspaceDocsPage.vue:114,146` switches between `view = 'doc' | 'grid'` via `?doc=<id>&view=<view>`. Locale JSON files are loaded as their own per-locale lazy chunks (`wui/nuxt.config.ts:195`).
- **Left tree context menu:** `wui/src/components/workspace-docs/QtoFileTree.vue:417-451` defines `MENUS.doc` (`edit`, `rename`, `copy_link`, `copy_text`, `copy_md`, `new_tab`, `delete`) rendered with `UiPointMenu`. Today `QtoFileTree.vue` uses `props.drill` (`drilling`, `:226`) and does not yet import `useMobileStack`.
- **Doc header menu:** `wui/src/components/workspace-docs/-doc-file-items.ts:11-29` (`DocPageView = 'doc' | 'grid'`, `docFileItems(view, empty)`) feeds `WorkspaceDocFileMenu.vue` in `WorkspaceDocsPage.vue:46,172-179`, with checked view radios (`view_doc` / `view_grid`) at `:26-27`.
- **Desktop vs phone boundary:** `useMobileStack()` (`wui/src/composables/useMobileStack.ts:48`, `wui/src/utils/mobile-stack.mjs:21-22`: `MOBILE_STACK_MAX_PX = 820`; `stack.isMobile.value === true` at `<= 820 px`, `false` at `>= 821 px`).
- **Icons & diff libraries:** `history` already exists in `wui/src/utils/uiIcons.ts`. `wui/package.json` has zero diff libraries (no new npm dependency will be added).

---

## 2. Data Model, Storage Cost, Retention, Security, Media & Multi-Language

### 2.1 Architecture decision: Deferred-Seal Hybrid Content-Addressed Snapshots + Per-Session Tree Manifest

Four storage options were evaluated (including empirical Postgres 16 timing at 11,111 items, §2.3.1):

| option | mechanism | verdict |
|---|---|---|
| **1. Event log only** (before/after diffs in `workspace_doc_rev_log`) | Replay ops from rev 1 or backwards from HEAD to materialize any version | **Rejected.** O(revs) replay on compare (fragile on docs with 3,120+ item edits like `csitea f5614ae4`); requires serializing text edits onto `workspace_doc.rev` exclusive lock; would block a future retention policy. |
| **2. Full JSONB doc snapshot per session** | Copy every item's full `title`, `body`, `attrs` into every version row | **Rejected.** A 1-section edit to a 240 KiB doc duplicates 240 KiB every session (~13.7x larger on disk). |
| **3a. Eager hybrid manifest** (`tree jsonb` updated on every edit via `jsonb_set` or full rebuild) | Maintain `tree jsonb` on the open session on every save | **Rejected (measured in §2.3.1).** At spec 113's 11,111-item timing target (`workspace_docs_timing_test.go:41`, 50 ms ceiling), `jsonb_set` took **65.1 ms median / 1.04 MB WAL** and full rebuild took **274.5 ms median** — breaking spec 113's 50 ms ceiling on every single save. |
| **3b. Deferred-seal hybrid (`tree = NULL` while open; materialized ONCE on seal) + `workspace_doc_item_snap`** | While a session is **open** (`closed_at IS NULL`), `tree IS NULL`: the live `workspace_doc_item` table IS the open session's exact state, so each folded edit only updates `last_edit_at`, `end_doc_rev`, `edit_count`, and doc metadata (**O(1), +1.85 ms text / +3.51 ms add-first at 11k items**). When the session **seals**, `tree jsonb` and missing `workspace_doc_item_snap` rows are materialized **once** and sealed permanently. | **Chosen.** Meets spec 113's 50 ms ceiling at 11,111 items; creates **zero** orphan snaps during mid-session typing; ~13.7x smaller than full snapshots; O(1) compare/restore; `workspace_doc_rev_log` stays 100% untouched & append-only. |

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
                              'restore_doc', 'restore_section', 'repair')),
    started_at            timestamptz NOT NULL DEFAULT now(),
    last_edit_at          timestamptz NOT NULL DEFAULT now(),
    closed_at             timestamptz NULL,
    start_doc_rev         bigint      NOT NULL CHECK (start_doc_rev >= 0),
    end_doc_rev           bigint      NOT NULL CHECK (end_doc_rev >= 0),
    edit_count            integer     NOT NULL DEFAULT 1 CHECK (edit_count >= 0),
    doc_title             text        NOT NULL CHECK (length(doc_title) BETWEEN 1 AND 500),
    doc_description       text        NOT NULL DEFAULT '' CHECK (length(doc_description) <= 1000),
    label                 text        NOT NULL DEFAULT '' CHECK (length(label) <= 120),
    label_by              text        NOT NULL DEFAULT '' CHECK (length(label_by) <= 200),
    label_at              timestamptz NULL,
    restored_from_version bigint      NULL CHECK (restored_from_version IS NULL OR restored_from_version >= 1),
    restored_item_id      uuid        NULL,
    summary               jsonb       NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(summary) = 'object'),
    tree                  jsonb       NULL,
    CONSTRAINT workspace_doc_version_pk PRIMARY KEY (doc_id, version_no),
    CONSTRAINT workspace_doc_version_doc_fk FOREIGN KEY (tenant_id, doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT workspace_doc_version_label_audit CHECK (
        label = '' OR (label_by <> '' AND label_at IS NOT NULL)),
    CONSTRAINT workspace_doc_version_open_closed CHECK (
        (closed_at IS NULL AND tree IS NULL) OR
        (closed_at IS NOT NULL AND tree IS NOT NULL AND jsonb_typeof(tree) = 'object'))
);

-- At most one open editing session per document at any moment.
CREATE UNIQUE INDEX workspace_doc_version_one_open
    ON workspace_doc_version (doc_id) WHERE closed_at IS NULL;

-- Fast newest-first pagination and named-version filtering.
CREATE INDEX workspace_doc_version_list
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC);
CREATE INDEX workspace_doc_version_named
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC) WHERE label <> '';

-- Single canonical content hash (built-in PostgreSQL sha256(bytea), no pgcrypto):
-- used by both Go store seals and SQL repair so content_sha is byte-identical.
CREATE OR REPLACE FUNCTION workspace_doc_content_sha(
    p_title text, p_body text, p_attrs jsonb
) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT encode(
        sha256(
            convert_to(p_title, 'UTF8')
            || E'\x00'::bytea
            || convert_to(p_body, 'UTF8')
            || E'\x00'::bytea
            || convert_to(p_attrs::text, 'UTF8')
        ),
        'hex'
    )
$$;
```

Key schema details:

- **One canonical operational root-`attrs` list (`docOperationalRootAttrs`):**
  `{"topic_id", "assets", "goal"}` — corresponding to `wsdoc_tree.go:1064` (discussion topic link), `workspace_docs_assets.go` (asset map), and `roadmap_goal_docs.go:216-220` (roadmap goal binding). This single named list in `api/internal/store/workspace_doc_versions.go` is used in all three places:
  1. **Hash strip:** stripped from the hidden root item's `attrs` before computing `content_sha` and storing `workspace_doc_item_snap.attrs`.
  2. **Session exemption (§3.1):** a `DocItemUpdateField` write to the hidden root's `attrs` whose stripped `attrs` did not change does NOT open, fold, or seal a version.
  3. **Restore preservation (§5.2, §5.3):** whole-doc and preamble restores merge the live root's `topic_id`, `assets`, and `goal` keys back so restoring content never unlinks a discussion, asset map, or roadmap goal.
- **`content_sha` (single SQL canonical implementation — zero Go-vs-SQL hash drift):** computed exclusively by `workspace_doc_content_sha(title, body, effective_attrs)` in PostgreSQL (using built-in `pg_catalog.sha256(bytea)`, `E'\x00'::bytea` separators, and PostgreSQL's deterministic `jsonb::text` canonicalization, after stripping `docOperationalRootAttrs` on the hidden root via `attrs - ARRAY['topic_id','assets','goal']`). Both the Go store seal path (`V2`) and `orc/src/bash/run/spl-doc-tree-repair.func.sh` (`V4`) call this exact SQL function — verified deterministic on nested & Unicode JSONB (`sha_deterministic = t`, `sha_len = 64` on `postgres:16-alpine`), so a tree repair produces **zero** spurious content diffs and **zero** duplicate `item_snap` rows.
- **`tree` JSONB shape (populated ONLY on seal; `NULL` while open):** object keyed by `item_id` (UUID string):
  ```json
  {
    "<root-uuid>": { "p": "", "o": 1, "s": "<64-hex-sha>" },
    "<sec-1-uuid>": { "p": "<root-uuid>", "o": 1, "s": "<64-hex-sha>" }
  }
  ```
  `workspace_doc_version_open_closed` guarantees in the DB that every sealed version has a complete JSONB object `tree` and every open version keeps `tree IS NULL`.
- **Immutability guard trigger on `workspace_doc_version` (`BEFORE UPDATE`):**
  - When `OLD.closed_at IS NULL AND NEW.closed_at IS NOT NULL`: one-time seal transition (allowed; populates `closed_at`, `tree`, `summary`, `end_doc_rev`, `doc_title`, `doc_description`, and optional `label`/`label_by`/`label_at`).
  - When `OLD.closed_at IS NOT NULL`: **every column except `label`, `label_by`, and `label_at` is strictly immutable**; any `UPDATE` modifying `tree`, `doc_title`, `doc_description`, `actor`, `kind`, `started_at`, `last_edit_at`, `closed_at`, `start_doc_rev`, `end_doc_rev`, `edit_count`, `summary`, `restored_from_version`, or `restored_item_id` raises `check_violation` (`workspace_doc_version_immutable`). Whenever `NEW.label IS DISTINCT FROM OLD.label` (including clearing `label` to `''`), the trigger requires `NEW.label_by <> ''` and `NEW.label_at IS NOT NULL` so renaming or clearing another editor's label always leaves an audit trace.
  - `restored_from_version` carries no FK so it stays an immutable audit reference across any future manual archive/maintenance (the store validates that the target version exists at restore time).
  - `'import'` is omitted from `kind` until a bulk-import writer exists on master.
- **Runtime role grants (`runtime-grants.sql`):**
  - `REVOKE UPDATE ON workspace_doc_item_snap FROM :"runtime_role";` (content-addressed and immutable; `INSERT ... ON CONFLICT DO NOTHING` and `SELECT` on live paths; `DELETE` via doc `ON DELETE CASCADE` or defensive orphan GC).
  - `REVOKE DELETE ON workspace_doc_version FROM :"runtime_role";` (doc delete cascades as table owner, matching `workspace_doc_rev_log` at `runtime-grants.sql:40`; because **Q1 A** keeps all versions indefinitely, no automatic version-pruning purger role or `SECURITY DEFINER` function is created).

### 2.3 Measured `prd` Storage Baseline, Write-Cost Benchmark, and Cost Projection

#### 2.3.1 Measured write latency & WAL at 11,111 items (spec 113 timing target)

Measured on a throwaway `postgres:16-alpine` container (2026-12-11, `0157_workspace_docs.sql` with RLS + deferred triggers, 11,111-item fanout-10 doc + 52-item 240 KiB doc matching `prd`'s largest doc, 1 warm-up + **n = 5** committed transactions per op, per-tx `clock_timestamp()` and `pg_wal_lsn_diff`):

| operation (`postgres:16-alpine`, n = 5) | median ms | max ms | median WAL | spec 113 50 ms ceiling |
|---|---:|---:|---:|---|
| 11,111-item **baseline text edit** (no versioning) | 6.12 ms | 6.33 ms | 248 B | baseline |
| 11,111-item **eager `jsonb_set` text edit** (v0.1 — rejected) | 65.11 ms | 95.99 ms | up to 1,044 KB | **FAILS (> 50 ms)** |
| 11,111-item **eager full rebuild** (v0.1 structural op — rejected) | 274.45 ms | 279.46 ms | ~1,048 KB | **FAILS (> 50 ms)** |
| 11,111-item **deferred-seal open-fold text edit** (`tree = NULL` — **chosen**) | **7.97 ms** (+1.85 ms) | 8.78 ms | **352 B** (+104 B) | **PASSES (<< 50 ms)** |
| 11,111-item **baseline add-first** (no versioning, 0157 triggers) | 15.26 ms | 20.68 ms | 5,968 B | baseline |
| 11,111-item **deferred-seal open-fold add-first** (`tree = NULL` — **chosen**) | **18.77 ms** (+3.51 ms) | 20.60 ms | **8,232 B** (+2,264 B) | **PASSES (<< 50 ms)** |
| 52-item (240 KiB, `prd` largest by bytes) **once-per-session seal** | **14.95 ms** | 28.73 ms | **7,072 B** | **PASSES (< 50 ms)** |
| 501-item (`prd` real-size gate, exceeds 410-item `prd` max) **once-per-session seal** (`workspace_doc_content_sha`) | **34.03 ms** | 45.70 ms | **46,616 B** | **PASSES (< 50 ms, ENFORCED)** |
| 11,111-item **once-per-session seal** (idle boundary / actor switch / restore) | 363.92 ms | 464.75 ms | 1,027 KB | printed only (not per op) |

- **Why `TestWorkspaceDocTiming` stays green:** During a same-actor session, every edit (text or structural) takes the O(1) open-fold path (**+1.85–3.51 ms**, well under 50 ms). Even if a timing run triggers a one-time baseline seal on iteration 1, `TestWorkspaceDocTiming` gates the **median** of n = 5 runs (`workspace_docs_timing_test.go:59-64`), and iterations 2–5 fold in O(1).
- **Seal timing test gates (row `V2`, under `SPOOL_TEST_WSDOC_TIMING_GATE=1`):**
  - **Enforced (opt-in `SPOOL_TEST_WSDOC_TIMING_GATE=1`, matching `workspace_docs_timing_test.go:24-27`):** 500-item seal **`< 50 ms` median** (covers `prd`'s real largest 410-item document with ~32% headroom; a red on a loaded shared runner means re-measure on a quiet box first, as spec 113's timing test already does).
  - **Printed only:** 11,111-item seal median and max ms (reported alongside the existing wide-parent printed rows).
- **Seal observability & numeric fallback trigger:** Every seal emits a structured hub log event `doc.version.seal` with `{doc_id, version_no, items, seal_ms, trigger}` (`trigger`: `idle | bg_idle | actor_switch | restore | label | baseline | repair`). **Numeric trigger for the delta-row fallback:** if **p95 `seal_ms > 50 ms` on any `prd` document over a 7-day window** (or alternating-actor co-editing triggers `> 10` seals/hour on a doc with `> 5,000` items), switch sealed versions to incremental per-op delta rows (`workspace_doc_version_delta`) with periodic full `tree` checkpoints every K = 20 sessions (preserving the exact same HTTP API and UI).

#### 2.3.2 Measured `prd` document sizes (2026-12-11)

Measured read-only on `prd` (`csi-spl-prd-pg`, 2026-12-11, `do_spl_db_query`, excluding `restricted_to_human IS NOT NULL` for individual rows, no document titles or text read):

##### Top 3 largest documents across `t1` + `csitea` (by body bytes)

| tenant | doc (8-hex) | `rev` | items (incl. root) | `title_bytes` | `body_bytes` | `attrs_bytes` | total text+attrs | existing `rev_log` rows |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `csitea` | `6d9ab068` | 52 | 52 | 1,452 | 239,852 | 1,212 | 242,516 B (237 KiB) | 52 |
| `csitea` | `eb770990` | 52 | 52 | 1,446 | 239,522 | 1,443 | 242,411 B (237 KiB) | 52 |
| `csitea` | `3947c99b` | 168 | 52 | 1,446 | 239,522 | 1,443 | 242,411 B (237 KiB) | 168 |

##### Top 3 largest documents in `t1` (by body bytes)

| tenant | doc (8-hex) | `rev` | items (incl. root) | `title_bytes` | `body_bytes` | `attrs_bytes` | total text+attrs | existing `rev_log` rows |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `t1` | `f37919a1` | 28 | 28 | 1,092 | 71,329 | 76 | 72,497 B (71 KiB) | 28 |
| `t1` | `78e51717` | 92 | 92 | 1,656 | 64,480 | 6,498 | 72,634 B (71 KiB) | 92 |
| `t1` | `8bb1751e` | 63 | 63 | 880 | 35,159 | 126 | 36,165 B (35 KiB) | 63 |

##### Top 3 documents by item count across `t1` + `csitea` (showing text-edit volume)

| tenant | doc (8-hex) | `rev` | items | `sum(item.rev - 1)` (text edits) | `body_bytes` |
|---|---|---:|---:|---:|---:|
| `csitea` | `f5614ae4` | 412 | 410 | **3,120** | 57,703 B |
| `csitea` | `530ba672` | 231 | 230 | 1 | 58,870 B |
| `csitea` | `88cfd398` | 178 | 170 | 182 | 0 B |

##### Whole-estate totals (`prd`, 2026-12-11)

| tenant | docs | items | raw text+attrs bytes | `rev_log` rows | `workspace_doc_item` total rel size | `workspace_doc_rev_log` total rel size |
|---|---:|---:|---:|---:|---|---|
| `csitea` | 782 | 14,227 | 11,180,378 B (10.7 MiB) | 23,242 | — | — |
| `system` | 336 | 3,669 | 4,254,560 B (4.1 MiB) | 3,731 | — | — |
| `t1` | 81 | 786 | 599,314 B (0.6 MiB) | 797 | — | — |
| **Total** | **1,199** | **18,682** | **16,034,252 B (15.3 MiB)** | **27,770** | **38 MB** (all tenants) | **9,592 kB** (all tenants) |

##### Storage projection (100 editing sessions per doc, 2 sections changed/session, conservative 2.5x PostgreSQL TOAST compression)

| document profile | full JSONB snapshot (not chosen) | chosen deferred-seal hybrid (manifest + deduped `item_snap`) | reduction |
|---|---:|---:|---:|
| Largest by bytes (`csitea 6d9ab068`, 52 items, 242.5 KiB) | 24.3 MB raw (~9.7 MB TOAST) | **1.77 MB raw (~0.71 MB TOAST)** | **~13.7x** |
| Largest in `t1` (`f37919a1`, 28 items, 72.5 KiB) | 7.3 MB raw (~2.9 MB TOAST) | **0.90 MB raw (~0.36 MB TOAST)** | **~8.1x** |
| Largest by items (`csitea f5614ae4`, 410 items, 58 KiB, 3,120 edits -> ~100 sessions) | 6.8 MB raw (~2.7 MB TOAST) | **4.8 MB raw (~1.4 MB TOAST)** | **~1.9x** (and 0 replay of 3,120 ops) |
| **Whole estate (1,200 docs × avg 25 sessions/year)** | ~400 MB raw (~160 MB TOAST) | **~35–60 MB disk/year** (incl. indexes) | Negligible (~$0.01/month Cloud SQL SSD) |

### 2.4 Pre-existing documents: Lazy Baseline Snapshot (Zero Backfill)

- Migration adds empty tables with zero data copy (`< 50 ms`, safe under `SET LOCAL lock_timeout = '5s'`).
- On `GET /v1/workspace/doctree/{doc}/versions` for a doc with 0 rows in `workspace_doc_version`: returns `versions: []`, `has_baseline: false`, `rev: doc.rev`, `head_token: "<doc.rev>:0:0"`; the UI shows an empty state ("No version history recorded yet — changes made from now on will appear here").
- On the **first content write** to an existing doc with 0 rows in `workspace_doc_version`:
  - Baseline timestamp `baseline_at = greatest(doc.updated_at, coalesce((SELECT max(updated_at) FROM workspace_doc_item WHERE doc_id = $1), doc.updated_at))` (captures the true last text edit timestamp, since text edits bump `workspace_doc_item.updated_at` without bumping `workspace_doc.updated_at`, `workspace_docs_ops.go:242-246`).
  - Structural ops (`add`, `move`, `delete`, `rename`): inside the same exclusive transaction, **before** mutating items, acquire lock 205, insert sealed **Version 1** (`kind = 'baseline'`, `closed_at = baseline_at`, `last_edit_at = baseline_at`, `actor = coalesce(nullif(doc.created_by, ''), 'system')`, `start_doc_rev = doc.rev`, `end_doc_rev = doc.rev`, `edit_count = 0`, materialized `tree`), then apply the write and open **Version 2** (`kind = 'edit'`, `closed_at = NULL`, `tree = NULL`).
  - Text edits (`DocItemUpdateField`): use `UPDATE workspace_doc_item n SET ... FROM workspace_doc_item o WHERE n.doc_id = $1 AND n.id = $2 AND n.rev = $4 AND o.id = n.id RETURNING o.title, o.body, o.attrs, o.updated_at, n.title, n.body, n.attrs, n.parent_id, n.ord, n.rev` (the pattern `workspace_docs_kinds.go:222` already uses for `rename`). Under lock 205, if `workspace_doc_version` has 0 rows for `doc_id`, materialize sealed Version 1 (`kind = 'baseline'`) substituting `(o.title, o.body, o.attrs)` and `o.updated_at` for `item_id`, and open Version 2 (`closed_at = NULL`, `tree = NULL`).
  - Result: the **very first edit** to any existing document immediately produces a comparable pair (`v1 Baseline` vs live `v2 Edit`) and supports instant undo via Restore.

### 2.5 Retention & Lock-Serialized Snapshot Garbage Collection (Settled: Q1 A, msg `30fbf1d7`)

- **Document deletion:** `ON DELETE CASCADE` on both `workspace_doc_version` and `workspace_doc_item_snap` removes all history automatically when a document is deleted.
- **Version retention (D5, Q1 A, msg `30fbf1d7`):** Keep all versions indefinitely — **no** automatic time- or count-based version pruning and **no** `spool_doc_version_purger` role or function (projected ~35–60 MB/year estate-wide; removed only when the document is deleted).
- **Defensive unreferenced `workspace_doc_item_snap` GC (bounded daily cursor + lock-205 serialized — prevents dangling-sha race):**
  - Under deferred-seal with **Q1 A** (no automatic version pruning), normal operation creates **zero** orphan snaps; orphans can arise only after a manual operator version deletion or a future retention policy change.
  - **Cadence & per-tick bound (prevents unbounded scans as version history grows forever):** The background GC pass runs **daily** (24 h cadence) with a hard cap of **`N = 50` documents per tick** ordered by `doc_id > cursor` (advancing an in-memory `doc_id` cursor that wraps to `uuid.Nil` after EOF, filtering to docs that have at least one `workspace_doc_item_snap` row). The store also exposes a single-document entry point (`DocVersionGCOrphanSnapsForDoc(ctx, tenant, docID)`) so an operator can reclaim orphan snaps for one document immediately after a manual version delete without scanning the rest of the estate.
  - **Race prevention (critical invariant):** A writer that seals a version reverting a section to text it held > 1 h ago hits `INSERT INTO workspace_doc_item_snap ... ON CONFLICT DO NOTHING` on an existing row whose `created_at` is older than 1 h; `ON CONFLICT DO NOTHING` takes no row lock, so an unlocked GC could delete that row right before the writer commits a `tree` pointing to it!
  - **Rule:** Each candidate `doc_id` runs in its own short transaction and MUST acquire **`pg_try_advisory_xact_lock(hashtextextended(doc_id::text, 205))`** BEFORE deleting unreferenced snaps for that `doc_id`. If the lock is busy (a writer/sealer holds lock 205), GC skips that doc until its next cursor cycle. Only snaps referenced by NO `workspace_doc_version.tree` of that `doc_id` AND with `created_at < now() - interval '1 hour'` are deleted while lock 205 is held.
  - **Restricted docs & GC trade-off:** Because the sweep runs without `app.doc_human_id`, `human_lock` hides restricted documents from GC. Consequently, any orphan snaps of restricted documents (which cannot arise in normal **Q1 A** operation) are **never collected** — an intentional, bounded storage trade-off so no lock-bypassing delete role is introduced (no data loss, zero leak of restricted content).

### 2.6 Security, RLS, Restricted Docs, Out-of-Store Writers, and Doc ACLs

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
- **Hub ACL & Namespace inheritance:** Every version read calls `docTreeCaller(rbac.DocsRead)` + `DocHeadOf`; every restore/label write calls `docTreeCaller(rbac.DocsWrite)` + `DocHeadOf` (D7, Q3 A, msg `30fbf1d7`). When spec 114 (`workspace_doc_acl_effect`) and spec 137 NS-2 (namespace readers/writers) are wired into `DocHeadOf` / `docTreeCaller`, history reads and restores automatically enforce the exact same document and namespace ACLs with zero separate policy to drift.
- **Cross-workspace move, copy, purge, and tree repair:**
  - `channelmove/catalogue.go`: add `workspace_doc_version` and `workspace_doc_item_snap` (`Class: Moved, Set: "doc_id = ANY(@docs)"`).
  - `store/channel_move_docs_postgres.go`: stash and copy both tables alongside `workspace_doc_rev_log` (inserting `workspace_doc_item_snap` and `workspace_doc_version` after `workspace_doc`).
  - `store/channel_copy_apply_postgres.go`: register both tables in `cpCarried` as `false` (a channel snapshot copy creates brand-new `doc_id` and `item_id` UUIDs and starts fresh at v1, matching `workspace_doc_media: false` at `:80`; a channel move preserves identical IDs and carries full version history).
  - `orc/src/bash/run/spl-workspace-docs-purge.func.sh`: export `versions.json` and `item_snaps.json` counts in `spl_wsdoc_purge_export` and verify 0 rows remain after `ON DELETE CASCADE`.
  - `orc/src/bash/run/spl-doc-tree-repair.func.sh` (row `V4`): inside its repair transaction (`:83-175`), acquire **`pg_advisory_xact_lock(hashtextextended(:'doc', 113))` EXCLUSIVE BEFORE** its `SELECT ... FROM workspace_doc FOR UPDATE` (`:89`) — matching `wsDocTx.lock` (`workspace_docs.go:157-171`) so no `113`-shared sealer can deadlock on the FK `FOR KEY SHARE` lock (§3.3). Snapshot pre-repair items into a temp table before step 1; when `:changed` is true (`:159`), acquire `pg_advisory_xact_lock(hashtextextended(:'doc', 205))`, seal any currently open version using the pre-repair items, and insert an immediately-sealed `kind = 'repair'` version from the post-repair `workspace_doc_item`, computing every `content_sha` through `workspace_doc_content_sha(...)` (identical to Go's store hash -> zero spurious diffs or duplicate snaps, upserting `workspace_doc_item_snap` `ON CONFLICT DO NOTHING`). In dry run (`DRY_RUN=1`), the transaction rolls back unchanged.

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

### 3.1 Session boundary state machine (Deferred-Seal)

Configuration key in `csi-spl-cnf/csi-spl/all.env.yaml` (following `env.hub.env.SPOOL_HUB_*` Go durations at `:582-586`):
- `env.hub.env.SPOOL_HUB_DOC_VERSION_IDLE: "10m"` (Go duration, default `10m`, valid range `1m..24h` enforced in `api/internal/config/config.go`).

**Actor resolution for `DocItemUpdateField` (zero drift between `V2` and `V3`):**
`DocItemUpdateField` itself records versions from the moment `V2` ships (never splitting structural vs text recording across deploys!). It reads `actor` from `store.DocActorOf(ctx)` (a context helper added in `V2`), falling back to `store.HumanOf(ctx)` (already set by `wsdoc_lock.go:36-40` for every signed-in human), else `"hub"`. `V3` attaches `store.WithDocActor(ctx, c.who)` in `docTreeCaller` so box/agent tokens also stamp their exact box/agent id.

Every content write to `doc_id` by `actor` at timestamp `now` acquires version lock `pg_advisory_xact_lock(hashtextextended(doc_id::text, 205))` inside the write's transaction and runs one deterministic decision:

| event | condition on current latest version `L` | action |
|---|---|---|
| **First content write to a pre-existing doc** | No rows in `workspace_doc_version` for `doc_id` | First materialize & insert sealed `v1` (`kind = 'baseline'`, `closed_at = baseline_at`, §2.4), then open `v2` (`kind = 'edit'`, `closed_at = NULL`, `tree = NULL`). |
| **`DocCreate`** | New doc | Insert open `v1` (`kind = 'create'`, `closed_at = NULL`, `tree = NULL`, `actor = creator`). Immediate `seedStarterDoc` + initial edits by the creator within 10 min fold into `v1` cleanly (no empty `v1` + starter `v2`). |
| **Same-actor edit** (`add`, `move`, `delete`, `rename`, `edit` title/body/non-operational attrs) | `L.closed_at IS NULL` AND `L.actor == actor` AND `now - L.last_edit_at <= idle_window` | **O(1) fold into `L`**: `UPDATE workspace_doc_version SET last_edit_at = now, end_doc_rev = doc.rev, edit_count = edit_count + 1, doc_title = $title, doc_description = $desc WHERE doc_id = $1 AND version_no = L.version_no AND closed_at IS NULL`. (`tree` stays `NULL`; zero item scan, zero snap insert!) |
| **Idle timeout elapsed** | `L.closed_at IS NULL` AND `L.actor == actor` AND `now - L.last_edit_at > idle_window` | **Seal `L`** (materialize `L.tree` + `L.summary` + upsert missing `item_snap` from pre-edit state, `SET closed_at = L.last_edit_at`), then insert new open `version_no = L.version_no + 1` (`kind = 'edit'`, `closed_at = NULL`, `tree = NULL`). |
| **Different editor** | `L.closed_at IS NULL` AND `L.actor != actor` | **Seal `L`** immediately from pre-edit state (`SET closed_at = L.last_edit_at`), then insert new open `version_no = L.version_no + 1` (`kind = 'edit'`, `actor = new_actor`, `closed_at = NULL`, `tree = NULL`). *(Note on co-editing: two people alternating saves within 10 min create one version per actor switch so every version has a single unambiguous author; list growth is handled by pagination `?limit=50&before=<v>`.)* |
| **Previous version already closed** (e.g. sealed by idle, restore, repair, or `PATCH` label) | `L.closed_at IS NOT NULL` | Insert new open `version_no = L.version_no + 1` (`kind = 'edit'`, `closed_at = NULL`, `tree = NULL`). |
| **Restore** (`restore_doc` or `restore_section`) | Any `L` | Under `lock(113, exclusive)` -> `lock(205, exclusive)`: if `L.closed_at IS NULL`, seal `L` from pre-restore `workspace_doc_item`; execute restore; insert **immediately sealed** `version_no = L.version_no + 1` (`kind = 'restore_doc' \| 'restore_section'`, `closed_at = now`, materialized `tree` + `summary`, `restored_from_version = V`, `restored_item_id = item_id or NULL`). |
| **Tree repair** (`do_spl_doc_tree_repair`) | Any `L` (only when `reattached + renumbered > 0`) | Under `lock(113, exclusive)` -> doc `FOR UPDATE` -> item updates -> `lock(205, exclusive)`: if `L.closed_at IS NULL`, seal `L` from pre-repair snapshot; insert immediately-sealed `kind = 'repair'` version from post-repair `workspace_doc_item` (§2.6, §3.3). |
| **Naming an open version (D6, Q2 A)** | `PATCH .../versions/{v}` sets non-empty `label` while `closed_at IS NULL` | Acquire `lock(113, shared)` -> `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` (0 rows -> `404`) -> `lock(205, exclusive)` (same deadlock-free order as a text edit, §3.3), materialize `tree` + `summary` from `workspace_doc_item`, set `label`, `label_by = actor`, `label_at = now()`, and `closed_at = last_edit_at`. Any concurrent edit that arrives next sees `closed_at IS NOT NULL` under lock 205 and cleanly opens `v + 1` (never hits the immutability trigger!). |
| **Non-content operational writes** (`DocLock`; root `attrs` updates that change ONLY keys in `docOperationalRootAttrs = {topic_id, assets, goal}`) | Any `L` | **Do NOT open, fold, or seal a version.** Security locks, topic links, asset maps, and roadmap goal bindings are operational metadata, not document content revisions. |

**When a seal runs inside a user's save path (and what waits):**
- A seal runs synchronously inside a write transaction on: (1) the first save after `> idle_window` (10 min), unless already sealed by the background idle sealer below; (2) an actor switch (another editor's save); (3) a restore, `PATCH` label on an open version, or `do_spl_doc_tree_repair`; and (4) the lazy baseline on the first write to a pre-existing doc.
- While a seal runs, `lock(205, exclusive)` is held (plus `lock(113, shared)` + `workspace_doc FOR KEY SHARE` on a text edit/label, or `lock(113, exclusive)` on a structural op/restore), so **other writers of THAT document wait** until the seal commits. **Readers never wait** (PostgreSQL MVCC; an open version reads live `workspace_doc_item`), **orphan snap GC skips the doc** (`pg_try_advisory_xact_lock`), and **other documents are unaffected**.
- **Background idle sealer (row `V4`, one short tx per doc, non-blocking locks):** A lightweight periodic pass in the existing hub maintenance loop selects up to 50 idle open versions (`closed_at IS NULL AND last_edit_at < now() - idle_window`) and seals each in **its own short transaction** using `pg_try_advisory_xact_lock_shared(113)` -> `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE NOWAIT` -> `pg_try_advisory_xact_lock(205)`, skipping any busy or deleted doc (`trigger = "bg_idle"`). Skipping an idle doc costs nothing (the next tick or save seals it), never queues behind a structural op or deleter, and removes the most common seal (10-min idle expiry) from the user's save path.

**Read-time active indicator & live open-session reads:**
- When `GET /versions` returns a row with `closed_at IS NULL`: `is_open = (now() - last_edit_at <= idle_window)`. If `now() - last_edit_at > idle_window`, the API reports `is_open = false` and `effective_closed_at = last_edit_at` (the next write seals it in DB).
- When `GET /versions/{v}` or `GET /versions/compare?from=vA&to=vB` reads an open version (`tree IS NULL`, which can only ever be the latest version `vN`), it reads the live items directly from `workspace_doc_item` (via `DocSubtree` in the same read transaction) — zero lag, 100% consistent with live edits.

### 3.2 How each version is named and summarized

- **Who:** `actor` stored (`HUM-<n>` for humans, `<box>`/`<agent>` for agents); hub resolves `actor_name` live from `humans.display_name` on read (fallback to `actor` if agent or deleted human).
- **When:** `started_at` and `last_edit_at` (RFC 3339 UTC); UI displays `last_edit_at` in local `YYYY-MM-DD HH:MM`, with hover tooltip showing session span (`started_at – last_edit_at`) and `edit_count`.
- **Summary (`summary` jsonb):** Computed once at seal time against the previous version's manifest (`v - 1`, or empty tree for `v1`):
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
  - For an **open** version (`tree IS NULL`), `GET /versions` computes live summary counts against `v - 1` when `doc.items <= 2000`, else returns `{"live": true, "edit_count": L.edit_count}` so listing never scans a 20,000-item doc.
  - `sample_titles`: up to 2 titles of changed/added sections (truncated to 60 chars each) so the version list is scannable at a glance.
  - For `restore_doc` / `restore_section`, UI renders localized `"Restored document from v{v}"` / `"Restored section from v{v}"` alongside the counts.
- **Named versions on top (D6, Q2 A, msg `30fbf1d7`):** Optional `label` (`<= 120` chars, trimmed; e.g. `"Board review v1.0"`), displayed as a distinct pill on the version row and filterable via "Named only" (`?named=1`). Every `PATCH .../versions/{v}` (set, rename, or clear to `""`) stamps `label_by = actor` and `label_at = now()` so label edits or clears by another editor always leave an audit trace.

### 3.3 Deadlock-Free Lock Ordering Proof

Existing spec 113 lock order (`store/workspace_docs.go:113-171`, `workspace_docs_ops.go:250-308`):
- Structural ops: `wsDocAdvisory(doc, exclusive, seed=113)` -> `workspace_doc FOR UPDATE` -> `workspace_doc_item` rows.
- Text edits (`DocItemUpdateField`): `wsDocAdvisory(doc, shared, seed=113)` -> one `workspace_doc_item` row (`WHERE doc_id = $1 AND id = $2 AND rev = $4`).

**Ordering rule:** Every path that takes `workspace_doc FOR UPDATE` or `DELETE`s `workspace_doc` is ordered before any FK `FOR KEY SHARE` taker — by `lock(113, exclusive)` (hub structural writers, restores, `DocDelete`, and `spl-doc-tree-repair`) OR by every transaction that may `INSERT` under `205` taking `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` **before** any item row lock and **before** `lock(205, exclusive)` (covering the four existing `DELETE FROM workspace_doc` paths outside lock `113`: channel move `channel_move_docs_postgres.go:128`, namespace delete `workspace_doc_namespace.go:840`, folder delete `workspace_doc_node_edit.go:171`, and orc purge `spl-workspace-docs-purge.func.sh:208` — leaving all four deleters untouched).

1. **Structural ops, restores, `DocDelete`, and tree repair (`do_spl_doc_tree_repair`)**: `lock(113, exclusive)` -> `workspace_doc FOR UPDATE` -> `lock(205, exclusive)` (or, in repair, `item updates -> lock(205, exclusive)` while still holding `113` exclusive) -> `workspace_doc_item` + `workspace_doc_item_snap` + `workspace_doc_version`.
2. **Text edits (`DocItemUpdateField`)**: `lock(113, shared)` -> **`SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE`** (same statement as `editDocLock`'s existing `wsDocPlant.rowLocks` control, `workspace_docs_ops.go:297-304`; 0 rows -> `ErrDocNotFound`; ~0.1 ms, 0 WAL) -> single-row `UPDATE workspace_doc_item` -> `lock(205, exclusive)` -> `workspace_doc_item_snap` + `workspace_doc_version` (`FOR KEY SHARE` on `workspace_doc` is already held before any `INSERT`).
3. **Label seal (`PATCH /versions/{v}` on an open version)**: `lock(113, shared)` -> **`SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE`** (0 rows -> `ErrDocNotFound`) -> `lock(205, exclusive)` -> read `workspace_doc_item` + `INSERT` `item_snap` + `UPDATE` seal `workspace_doc_version` (setting `label`, `label_by`, `label_at`). (On an already-closed version, `PATCH` label takes `lock(205, exclusive)` only and updates only `label`, `label_by`, `label_at`, taking no FK lock and never bumping `workspace_doc.rev`.)
4. **Background idle sealer (`bg_idle`, one short tx per doc)**: `pg_try_advisory_xact_lock_shared(113)` -> **`SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE NOWAIT`** -> `pg_try_advisory_xact_lock(205)` (skip doc if either advisory lock is busy, `55P03` lock unavailable, or 0 rows) -> read `workspace_doc_item` + `INSERT` `item_snap` + `UPDATE` seal `workspace_doc_version`.
5. **Deleters outside lock `113`** (`channel_move_docs_postgres.go:128`, `workspace_doc_namespace.go:840`, `workspace_doc_node_edit.go:171`, `spl-workspace-docs-purge.func.sh:208`): `DELETE FROM workspace_doc` (takes exclusive row lock on `workspace_doc`) -> `ON DELETE CASCADE` to `workspace_doc_item`, `workspace_doc_version`, and `workspace_doc_item_snap`.
6. **Orphan snap GC (daily bounded cursor `<= 50` docs/tick or single-doc post-delete call, one short tx per doc)**: `pg_try_advisory_xact_lock(205)` ONLY (non-blocking try; skips doc if busy; never touches `workspace_doc` or `workspace_doc_item`).

**Why zero deadlocks are possible (including PostgreSQL's implicit FK `FOR KEY SHARE` locks and `DELETE` cascades):**
- Every `INSERT` into `workspace_doc_item_snap` or `workspace_doc_version` requires PostgreSQL's **`FOR KEY SHARE`** row lock on `workspace_doc` (via `FOREIGN KEY (tenant_id, doc_id) REFERENCES workspace_doc (tenant_id, id)`), which conflicts with both `workspace_doc FOR UPDATE` and `DELETE FROM workspace_doc`.
- **Against `FOR UPDATE` writers (structural ops, restores, `do_spl_doc_tree_repair`):** every `FOR UPDATE` path takes `lock(113, exclusive)` BEFORE `workspace_doc FOR UPDATE`, while every `INSERT`-performing sealer takes `lock(113, shared)` BEFORE `workspace_doc FOR KEY SHARE` and `lock(205, exclusive)`. They are mutually excluded at `113` and can NEVER overlap (`c-899` verified both arrival orders commit cleanly under `113` exclusive in repair).
- **Against `DELETE FROM workspace_doc` outside `113` (two-way AND three-way cycles):** a deleter locks `workspace_doc` first and then cascades into `workspace_doc_item` rows. Because text edits, label seals, and `bg_idle` all acquire `workspace_doc FOR KEY SHARE` **before** locking any `workspace_doc_item` row and **before** `lock(205, exclusive)`, both sides acquire `workspace_doc` -> `workspace_doc_item` in the exact same order — no two-way cycle is possible (`c-899` reproduced `40P01` without `FOR KEY SHARE` first and confirmed both transactions commit cleanly with it). Taking `FOR KEY SHARE NOWAIT` **before** `205` in `bg_idle` also eliminates the three-way cycle where `bg_idle` holds `205` waiting on a deleter's doc row while a text edit holds an item row waiting on `205` and the deleter's cascade waits on that item row: `bg_idle` immediately skips any doc held by a deleter (`55P03`).
- Every path that takes both advisory locks takes `113` BEFORE `205`; GC and `bg_idle` use non-blocking locks (`try` / `NOWAIT`) and never wait.
- Two concurrent text edits both hold `113` shared and `workspace_doc FOR KEY SHARE` (both compatible with themselves), and each locks **at most one** `workspace_doc_item` row before `205`:
  - Disjoint items (`A` vs `B`): row locks are disjoint; both serialize at `205`. Under PostgreSQL `READ COMMITTED`, a seal's plain `SELECT` on `workspace_doc_item` never blocks on row locks, sees all committed prior writes plus `OLD` values for its own item (if sealing a prior editor's session), and commits cleanly.
  - Same item (`A`): one updates `rev`, records at `205`, and commits; the second unblocks, sees `0 rows` (`412 ErrDocStale`), and rolls back without requesting `205`.
- Proven empirically by the 8-writer concurrent Postgres test + delete-vs-sealer `40P01` red/green test (§7 T2, `V2`) and the repair-vs-sealer `40P01` red/green test (§7 T3, `V4`).

---

## 4. Version Control Page & Side-by-Side Compare (Desktop Only)

### 4.1 Entry points and strict desktop-only gating (Owner `2d878190`, `5037dd4c`)

| surface | desktop (`>= 821 px`, `!stack.isMobile.value`) | phone (`<= 820 px`, `stack.isMobile.value`) |
|---|---|---|
| **Qto file tree right-click menu** (`QtoFileTree.vue:418-426`, `MENUS.doc`) | Includes `{ id: 'versions', icon: 'history', labelKey: 'ws_doctree.doc_menu.versions' }` ("Version control") between `rename` and `copy_link`. Clicking navigates to `/workspace/docs?doc=<id>&view=versions` (clearing `?repo=`). | **Not offered.** `QtoFileTree.vue` imports `useMobileStack()` (added in `V5`) and omits `versions` from `menuItems` whenever `drilling.value \|\| stack.isMobile.value`. |
| **Document header menu** (`WorkspaceDocFileMenu.vue` / `-doc-file-items.ts`) | `versions` is an **action** entry (placed alongside `print` / `export_pdf` / `export_md` / `background`, NOT a third radio in the Outline/Grid view group). Shown when `desktop === true && view !== 'versions'`. While `view === 'versions'`, `DocPageView` is `'versions'`, neither `view_doc` nor `view_grid` carries a `check` icon, and clicking either switches back to Outline or Grid. | **Not offered.** `docFileItems(view, empty, { desktop: false })` omits `versions`. |
| **Direct URL on a phone** (e.g. a shared `/workspace/docs?doc=<id>&view=versions` link or window resized to `<= 820 px`) | Opens `WorkspaceDocVersions.vue` (lazy chunk). | **Does NOT load or render `WorkspaceDocVersions.vue`.** Renders a compact inline notice (`ws_doctree.versions.desktop_only`) with one button **Open document** (`?view=doc`). |

### 4.2 URL & navigation model

- **URL:** `/workspace/docs?doc=<id>&view=versions[&from=<vA>&to=<vB>]` (respecting any `/<lang>/` prefix automatically via Vue Router).
- **Why `?view=versions` instead of a new Nuxt page file:**
  - Keeps `wui/src/pages/workspace/docs.vue` unchanged (0 new routes across 19 locales in `router.options.ts`, 0 B initial JS entry-chunk delta).
  - Automatically preserves `layouts/default.vue:378` (`docsTreePage`), `section-strip.mjs:35`, `topic-pane.mjs:110` (`routeLeavesTopic` closes the right topic pane), and `signed-out-redirect*.mjs`.
  - Keeps the collapsible left `QtoFileTree` visible on desktop so the user can jump directly to another document's Version Control via right-click or fold the tree to a strip for maximum side-by-side compare width.

### 4.3 Layout and interaction

```text
+----------------------------------------------------------------------------------+
| [<- Back to document]  Doc title   [v12 versions] [EN]   [Prev Δ] [Next Δ]       |
| Comparing v9 (old)  <->  v12 (new)   [ ] Show unchanged   [Restore doc to v9]    |
+-------------------------+--------------------------------------------------------+
| Version history         |  OLD: v9 · FirstName · 2026-12-10 14:20  |  NEW: v12   |
| [ ] Named only          +------------------------------------------+-------------+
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

- **Restore never deletes or edits any existing version.** Every restore runs in one transaction under `wsDocAdvisory(doc, exclusive, 113)` + `workspace_doc FOR UPDATE` + `lock(205, exclusive)`, bumps `workspace_doc.rev`, appends a `workspace_doc_rev_log` entry (`{"kind": "restore_doc"|"restore_section", "from_version": V, ...}`), seals any open session from the pre-restore state, and inserts a **new, immediately sealed** `workspace_doc_version` row (`version_no = prev + 1`, `restored_from_version = V`).
- Undoing a restore is simply restoring the version immediately before it.

### 5.2 Whole-document restore (`scope: "doc"`)

Restores the document to match version `V` while preserving operational metadata and all spec 113 hierarchy invariants (I1–I6):

- **Restored:** `workspace_doc.title`, `workspace_doc.description`, hidden root `body` (preamble), and all visible items (`parent_id IS NOT NULL`: exact tree hierarchy, `ord`, `title`, `body`, `attrs`, keeping their original `item.id` UUIDs from `V` so `#ws-doc-<item>` permalinks stay valid).
- **Preserved (NEVER overwritten by restore):**
  - `workspace_doc.restricted_to_human` (security lock cannot be lifted by restoring an older version!)
  - `workspace_doc.namespace_id` and `workspace_doc_node` file-tree placement
  - Live hidden root operational `attrs` keys from `docOperationalRootAttrs`: **`topic_id`**, **`assets`**, and **`goal`** (§2.2).
- **Conflict-free SQL execution order (respects non-deferrable `ON DELETE RESTRICT` parent FK `0157:66-67` AND deferrable `sibling_ord` UNIQUE `0157:62-63`):**
  1. Check `len(V.tree) - 1 <= DocTreeMaxItems` (else `413 doc_too_large`).
  2. Check optimistic concurrency precondition `head_token` (§5.4; else `412 stale_rev`).
  3. Acquire `lock(205, exclusive)`. If the latest version `L` is open (`closed_at IS NULL`), seal `L` from the live pre-restore `workspace_doc_item` before mutating any item.
  4. `SET CONSTRAINTS workspace_doc_item_sibling_ord DEFERRED`.
  5. Park all currently live non-root items that also exist in `V` (`keep_ids`) directly under the hidden `root_id`: `UPDATE workspace_doc_item SET parent_id = $root WHERE doc_id = $1 AND parent_id IS NOT NULL AND id = ANY($keep_ids)`. Now zero surviving items point to any item scheduled for deletion.
  6. Delete live non-root items not in `V` (`drop_ids`) **bottom-up by depth DESC** (computing depths of `drop_ids` via recursive CTE, deleting max depth down to 1 so `ON DELETE RESTRICT` never fires on a parent before its children).
  7. Insert items present in `V` that do not exist in the live doc **top-down by depth ASC** (root's children first, then grandchildren), with their original `id` UUIDs from `V`, `rev = 1`, and snapshot `(title, body, attrs)`.
  8. Update surviving items (`keep_ids`) to their target `(parent_id, ord, title, body, attrs)` from `V`, bumping `rev = rev + 1, updated_at = now()`.
  9. Update hidden root `body` (merging live `docOperationalRootAttrs` keys `topic_id`, `assets`, `goal` back into root `attrs`) and `workspace_doc` (`title`, `description`).
  10. Call `d.bump` (`workspace_doc.rev + 1` + `workspace_doc_rev_log` entry `{"kind": "restore_doc", "from_version": V, "items": n}`), and insert the new immediately-sealed `workspace_doc_version` (`kind = 'restore_doc'`, `restored_from_version = V`, `tree = V.tree`).
  11. `COMMIT`: triggers deferred `workspace_doc_item_sibling_ord` and `workspace_doc_item_tree` checks, guaranteeing invariants I1–I6 hold atomically.

### 5.3 Single-section restore (`scope: "section"`, `item_id`)

| case | condition | behaviour |
|---|---|---|
| **1. Hidden root (preamble)** | `item_id == root_id` | Restores root `body` from `V`, preserving live `docOperationalRootAttrs` (`topic_id`, `assets`, `goal`). Bumps `root.rev` and `workspace_doc.rev`; seals any open session first, then writes sealed `restore_section` version. |
| **2. Live section** | `item_id` exists in both `V` and live doc | Updates `item_id`'s `title`, `body`, `attrs` to `V`'s snapshot (`rev = rev + 1`). Preserves current tree position so unrelated reordering done since `V` is not scrambled. Bumps `workspace_doc.rev`; seals open session first, then writes sealed `restore_section` version. |
| **3. Deleted section** | `item_id` existed in `V`, absent in live doc | Re-inserts `item_id` with its original UUID and content from `V`, **plus any descendants of `item_id` in `V` that are also absent in the live doc** (descendants that were moved elsewhere and still live are not duplicated). Placement: under `V`'s original `parent_id` at `min(V.ord, max_ord + 1)` (shifting following siblings `+1`), or if that parent was also deleted, under the nearest surviving ancestor in `V`'s chain (falling back to the hidden root at `max_ord + 1`) and returning `reattached_under: <parent_id>` so the UI notifies the user. |
| **4. Section added after `V`** | `item_id` not present in `V` | Refused with `422 item_not_in_version`. (Deleting a newer section is done explicitly in the editor or via whole-doc restore, never hidden behind a "Restore" button.) |

### 5.4 Concurrent editor safety (`head_token`)

- Because spec 113 text edits (`DocItemUpdateField`) bump `workspace_doc_item.rev` **without** bumping `workspace_doc.rev`, checking `workspace_doc.rev` alone would fail to detect a concurrent text-only edit made while a user was viewing the Version Control page.
- Therefore, `GET /versions` and `GET /versions/compare` return a `head_token` string: `"<doc.rev>:<latest_version_no>:<latest_edit_count>"`.
- `POST /versions/{v}/restore` requires `head_token` (explicit no-precondition applies only when `head_token == ""` and `rev == 0`, matching `DocItemDeleteSubtree`).
- Inside the exclusive doc lock (`113` + `205`), the store computes the live `head_token` and returns **`412 stale_rev`** if either `doc.rev` OR `(latest_version_no, latest_edit_count)` moved — protecting against **both** concurrent structural ops and concurrent text edits. The WUI shows the stale reload banner and never overwrites.

### 5.5 Permissions (Settled: Q3 A, msg `30fbf1d7`)

- **List, view, compare (`GET`):** `rbac.DocsRead` + `DocHeadOf` (`human_lock` + future doc/namespace `read` ACL). Includes `demo_user` and workspace readers of `fs=repo`.
- **Restore & name version (`POST .../restore`, `PATCH .../versions/{v}` — D7, Q3 A, msg `30fbf1d7`):** Anyone who can edit the document: `rbac.DocsWrite` + `DocHeadOf` (+ future doc/namespace `edit` ACL); refused `403` for `demo_user`, refused `403 repo_docs_read_only` for non-operator writers on `fs=repo`. No workspace-admin (`rbac.TenantSettings`) gate is added because restore always creates a new version and never loses history.
- **UI reflection:** Restore and Name buttons are hidden when the caller lacks `rbac.DocsWrite` or when viewing a read-only `fs=repo` document (and the hub enforces the rule independently).

---

## 6. API Routes, WUI Components, i18n Keys & Performance Budget

### 6.1 Hub HTTP API (`api/internal/hub/wsdoc_versions.go`, routes in `wsdoc_tree.go:routeDocTree`, OpenAPI in `api/internal/hub/openapi.json`)

| method & path | query / body | perm | response (`200 OK`) | errors |
|---|---|---|---|---|
| `GET /v1/workspace/doctree/{doc}/versions` | `?limit=50` (1..200), `?before=<v>`, `?named=1`, `?fs=workspace\|repo` | `DocsRead` | `{doc, rev, head_token, total, has_more, versions: [VersionMeta]}` | `400 bad_query`, `404 not_found` |
| `GET /v1/workspace/doctree/{doc}/versions/{v}` | `?fs=workspace\|repo` | `DocsRead` | `{doc, version: VersionMeta, doc_title, doc_description, items: [docTreeItem]}` | `400`, `404`, `413 doc_too_large` |
| `GET /v1/workspace/doctree/{doc}/versions/compare` | `?from=<vA>&to=<vB>&unchanged=0\|1&fs=...` | `DocsRead` | `{doc, head_token, from: VersionMeta, to: VersionMeta, doc_meta, preamble, stats, sections: [CompareSection]}` | `400 bad_query` (`from==to`, non-int), `404 not_found`, `413 doc_too_large` |
| `POST /v1/workspace/doctree/{doc}/versions/{v}/restore` | `{scope: "doc"\|"section", item_id?, rev, head_token}` | `DocsWrite` | `{rev, version_no, head_token, restored_from_version, scope, item_id?, reattached_under?}` | `400`, `403`, `404`, `412 stale_rev`, `413 doc_too_large`, `422 item_not_in_version` |
| `PATCH /v1/workspace/doctree/{doc}/versions/{v}` | `{label}` (`<= 120` chars; `""` clears; stamps `label_by = actor`, `label_at = now()`; takes `lock(113, shared)` -> `doc FOR KEY SHARE` -> `lock(205, exclusive)` when sealing an open version, else `lock(205, exclusive)`) | `DocsWrite` | `{version_no, label, label_by, label_at, closed_at}` | `400 bad_request`, `403`, `404` |

`VersionMeta` JSON fields:
`{version_no, actor, actor_name, kind, label, label_by, label_at, started_at, last_edit_at, closed_at, is_open, edit_count, doc_title, summary, restored_from_version, restored_item_id}`.

**CLI parity (`cmd/spool/doctree_versions.go` + `do_spl_desk_doctree`):**
- `spool doctree versions <doc> [--named]` (read)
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
| `wui/src/components/workspace-docs/-doc-file-items.ts` | Modified: `DocPageView = 'doc' \| 'grid' \| 'versions'`, accept `{ desktop?: boolean }`; add `versions` action entry only when `desktop && view !== 'versions'` | Existing docs chunk |
| `wui/src/components/workspace-docs/QtoFileTree.vue` | Modified: import `useMobileStack`; add `versions` entry to `MENUS.doc` only when `!drilling && !stack.isMobile`; emit `versions` | Existing docs chunk |
| `wui/src/components/workspace-docs/WorkspaceDocsLayout.vue` | Modified: handle `@versions` from `QtoFileTree` -> navigate `?doc=<id>&view=versions` | Existing docs chunk |
| `wui/src/components/workspace-docs/WorkspaceDocsPage.vue` | Modified: `View = 'doc' \| 'grid' \| 'versions'`, async-import `WorkspaceDocVersions`, desktop-only notice on mobile | Existing docs chunk |
| `wui/src/components/workspace-docs/-doctree-mock.ts` | Modified: mock version history, compare, restore, and stale-token handling for e2e tests | Existing lazy mock chunk |

### 6.3 Performance Budget

- **Initial JS entry chunk (first screen):** **0 B delta** (`pages/workspace/docs.vue` and `router.options.ts` untouched; verified by static-import unit test + `nuxt generate` 160 KB budget check).
- **Active-locale JSON chunk (`nuxt.config.ts:195`, loaded lazily per locale):** **+~60 keys (~3.5 KB raw / ~1.2 KB gzipped)** for the new `ws_doctree.versions.*` + `ws_doctree.doc_menu.versions` strings.
- **Normal `/workspace/docs` read/edit JS load:** **0 B delta** from `WorkspaceDocVersions.vue`, `WorkspaceDocVersionList.vue`, `WorkspaceDocVersionCompare.vue`, `doc-version-diff.mjs`, and `-doc-versions-api.ts` (loaded strictly on demand when `view === 'versions'` on desktop).
- **Phone load:** **0 B** — `WorkspaceDocVersions` is never mounted when `stack.isMobile.value === true`.
- **Write-path latency (measured §2.3.1):** +1.85 ms / +104 B WAL on text edit and +3.51 ms / +2.2 KB WAL on structural op at 11,111 items (well inside spec 113's 50 ms ceiling); enforced 500-item seal `< 50 ms` median (measured 34.03 ms at 501 items), printed-only 11,111-item seal (363.9 ms), background idle sealer offloads 10-min expiry from the save path, `doc.version.seal` structured log on every seal, delta-row fallback triggered at p95 `seal_ms > 50 ms` on any `prd` doc.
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
| **T1** | `orc/src/bash/tests/workspace-doc-versions-migration.tst.sh` | Migration DDL, `workspace_doc_content_sha` (nested + Unicode JSONB determinism, zero `pgcrypto`), `workspace_doc_version_open_closed` CHECK (`closed_at IS NULL <=> tree IS NULL`), `workspace_doc_version_label_audit` CHECK, composite tenant FKs, FORCE RLS (`tenant_scope`, `operator_scope`, `select_repo`, `human_lock`), immutability trigger on sealed versions (`closed_at IS NOT NULL`, exempting only `label`/`label_by`/`label_at` and requiring non-empty `label_by` + non-NULL `label_at` on any `label` change including clear), runtime `REVOKE UPDATE` on `item_snap` & `REVOKE DELETE` on `version`, `ON DELETE CASCADE` | Dropping `human_lock` leaks a restricted doc's version to another human; removing immutability trigger permits mutating a closed version's `tree` or clearing `label` with empty `label_by` |
| **T2** | `api/internal/store/workspace_doc_versions_test.go` (Postgres) | Session grouping (same actor <= 10m folds O(1) with `tree = NULL`; > 10m idle seals & opens; different actor seals & opens; restore seals & writes dedicated sealed version; lazy baseline on pre-existing doc uses `greatest(doc.updated_at, max(item.updated_at))`; `DocLock` and root `attrs` writes changing only `topic_id`/`assets`/`goal` skip versioning); whole-doc restore & section restore (live, deleted with live parent, deleted with missing parent reattached, item not in version -> 422); I1–I6 invariants post-restore; operational root `attrs` (`topic_id`, `assets`, `goal`) + `restricted_to_human` preserved; `PATCH` label sealing an open version races a fold cleanly (no 500) and stamps `label_by`/`label_at` on set, rename, and clear; 8-writer concurrent test (0 deadlocks, `lock_waits > 0`, latest version tree == live DB); stale `head_token` on concurrent text edit -> `412`; **latest version tree == live DB after a text edit**; **Go-vs-SQL `workspace_doc_content_sha` agreement** on nested/Unicode attrs; **enforced 500-item seal `< 50 ms` median** + printed 11,111-item seal + `doc.version.seal` log emitted; **delete-vs-sealer deadlock control** | Disabling `DocItemUpdateField` recording makes "latest version == live after text edit" fail; disabling `head_token` edit_count check allows silent overwrite of a concurrent text edit (test fails); removing `goal` from `docOperationalRootAttrs` makes the goal-preservation test fail; **delete-vs-sealer control:** a sealing save racing a plain `DELETE FROM workspace_doc` WITHOUT `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` first raises `40P01` (red), and commits cleanly WITH `FOR KEY SHARE` before item UPDATE (green); a save racing a concurrent delete returns `404` (`ErrDocNotFound`), never `500` |
| **T3** | `api/internal/store/rls_test.go`, `crosstenant_test.go`, `system_tenant_test.go`, `channel_move_docs_postgres_test.go`, `channel_copy_apply_postgres_test.go`, `api/internal/store/workspace_doc_versions_gc_test.go`, `orc/src/bash/tests/spl-workspace-docs-purge.tst.sh`, `orc/src/bash/tests/spl-doc-tree-repair.tst.sh` | Cross-tenant isolation (0 rows), `system` tenant read-only, channel move preserves versions + snaps, purge exports and cascades cleanly, `do_spl_doc_tree_repair` appends a sealed `repair` version matching post-repair live tree with byte-identical `content_sha`s (0 spurious content diffs), bounded daily cursor (`<= 50` docs/tick with cursor wrap + single-doc helper) lock-205-serialized orphan `item_snap` GC, background idle sealer (one tx/doc, `try_lock_shared(113) -> doc FOR KEY SHARE NOWAIT -> try_lock(205)`) | Removing a table from `rlsTables` or `catalogue.go` turns registry tests red; planted GC race (writer reverting to > 1 h-old unreferenced snap racing GC with lock 205 skipped) produces a dangling `content_sha` (red), passes with lock 205 (green); skipping repair version leaves latest manifest != repaired tree (red); **repair-vs-sealer deadlock control**: sealing save holding `205` + inserting snaps racing repair WITHOUT `lock(113, exclusive)` raises `40P01` (red), passes with `lock(113, exclusive)` before `doc FOR UPDATE` (green) |
| **T4** | `api/internal/hub/wsdoc_versions_test.go` (Postgres) | All 5 HTTP routes: pagination & `?named=1` filter, `compare` classification (`added`/`modified`/`deleted`/`moved`/`moved_and_modified`/`unchanged`, `unchanged=0` omits unchanged bodies, comparing against live open session works), whole-doc & section restore (allowed for regular editor with `DocsWrite`, no `TenantSettings` required), `412 stale_rev` after text edit, `403` for `demo_user` restore/label, `403 repo_docs_read_only` for `fs=repo` restore/label, `404` for restricted doc by other human/admin/agent, `413` above `DocTreeMaxItems`, `PATCH` label seals open version and updates/clears label on closed version returning `label_by` and `label_at` | Removing `docTreeHuman` or `DocsWrite` check lets a foreign human / `demo_user` succeed (test fails) |
| **T5** | `wui/tests/unit/doc-version-diff.test.mjs`, `doc-file-items.test.mjs`, `doc-versions-chunk.test.mjs` | Line + word LCS diff accuracy, work-cap fallback, unchanged-band collapse, `docFileItems(..., { desktop: false })` omits `versions`, `view === 'versions'` unchecks `view_doc`/`view_grid`, 0 static imports of `WorkspaceDocVersions` / `doc-version-diff` outside `defineAsyncComponent` | Adding a static import of `WorkspaceDocVersions.vue` in `WorkspaceDocsPage.vue` turns `doc-versions-chunk.test.mjs` red |
| **T6** | `wui/tests/e2e/qto-doc-versions.test.mjs` (Chrome, mock tenant) | Desktop (1280×800): right-click tree -> Version control; doc menu -> Version control; version list, naming a version, `"Named only"` filter, & Old/New radio pair (enforces old left, new right); side-by-side `<del>`/`<ins>` diff + Added/Deleted/Moved badges + expand unchanged; section restore & whole-doc restore create new versions and update doc; stale `head_token` shows reload banner. Phone (390×844): neither tree menu nor doc menu shows Version control; direct `?view=versions` shows desktop-only notice and never mounts `WorkspaceDocVersions`. | Showing `versions` in mobile menu or swapping left/right order turns the e2e red |

---

## 8. Open Questions (Closed — Poll `38f19445` Answered in Msg `30fbf1d7`)

**None remaining.** All three policy questions from poll `38f19445` (`t1` topic `d32ecff8`) were decided by HUM-10 in msg `30fbf1d7` (2026-12-11):

| # | question | owner decision (msg `30fbf1d7`) | build impact (`tasks.md`) |
|---|---|---|---|
| **Q1** | How long should Qto document versions be kept? | **A — Keep forever** (~35–60 MB/year across the estate; removed only with the document via `ON DELETE CASCADE`) | `V1`: no `spool_doc_version_purger` role or function; `V4`: defensive lock-205 orphan `item_snap` GC only, no 365-day version pruning; `V8`: document indefinite retention |
| **Q2** | Should users be able to add optional custom names to versions in v1? | **A — Yes, named versions with a "Named only" filter** | `V1`: `label` + `workspace_doc_version_named` index; `V2`: `DocVersionSetLabel` + `namedOnly` filter; `V3`: `PATCH .../versions/{v}` + `?named=1`; `V5`: Name dialog + `"Named only"` filter; `V6`: `--named` flag on `versions`; `V7`: desktop e2e coverage; `V8`: user help docs |
| **Q3** | Who may restore a document or section to an older version? | **A — Anyone who can edit the document** (a restore creates a new version, nothing is lost) | `V3`: `rbac.DocsWrite` + `DocHeadOf` only (no `rbac.TenantSettings` gate; `demo_user` and `fs=repo` stay `403`); `V5`: show restore/name actions for editors; `V8`: document editor restore |

---

## 9. Version Log

- **v0.1** (2026-12-11, `a-891`, `81fe03a32d`): initial draft on `origin/master` `7551983793` with read-only `prd` storage measurements, hybrid content-addressed schema, editing-session state machine, deadlock-free lock proof, Confluence-style desktop-only Version Control page design, conflict-free restore algorithm, API/WUI/i18n/test contracts, build lanes (`tasks.md`), and owner poll Q1–Q3.
- **v0.2** (2026-12-11, `a-891`): folded cross-vendor Claude review `c-899` (`W1`–`W5`, `N1`–`N8`; msg `014db9ae`):
  - **W1**: orphan `item_snap` GC acquires `pg_try_advisory_xact_lock(205)` per doc (skip if busy) + planted-race red control in `V4` (§2.5, §7 T3).
  - **W2**: `DocItemUpdateField` itself records text edits in `V2` (via `DocActorOf(ctx)` -> `HumanOf(ctx)` -> `"hub"`, `V3` adds `WithDocActor` for agent/box ids), eliminating V2->V3 manifest drift while keeping `V2`/`V3` file-disjoint + T2 text-edit parity control (§3.1, §7 T2).
  - **W3**: one canonical `docOperationalRootAttrs = {topic_id, assets, goal}` list covering `roadmap_goal_docs.go:216-220` across hash strip, session exemption, and restore merge + T2 goal test (§1.1, §2.2, §5.2, §5.3, §7 T2).
  - **W4**: `orc/src/bash/run/spl-doc-tree-repair.func.sh` seals any open version and appends a sealed `repair` version inside its repair transaction (row `V4`); dropped unused `'import'` kind until an importer exists (§1.1, §2.2, §2.6, §3.1, §7 T3).
  - **W5**: empirically benchmarked on `postgres:16-alpine` at 11,111 items (n = 5); rejected eager `jsonb_set` (65.1 ms) / full rebuild (274.5 ms) and adopted **deferred-seal** (`tree = NULL` while open, materialized once on seal: **7.97 ms text / 18.77 ms add-first**, within spec 113's 50 ms ceiling) + documented delta-row fallback (§2.1, §2.2, §2.3.1, §3.1, §6.3).
  - **N1–N8**: `PATCH` label lock order `113 shared -> 205 exclusive` (§3.1, §3.3, §6.1); baseline `closed_at = greatest(doc.updated_at, max(item.updated_at))` (§2.4); co-editing alternating-version note (§3.1); active-locale chunk delta (~60 keys / ~1.2 KB gz) stated alongside 0 B initial JS delta (§6.3); `versions` clarified as action item in `-doc-file-items.ts` with radios unchecked when `view === 'versions'` (§4.1, §6.2); Q3 B pinned to `rbac.TenantSettings` (`rbac.go:27`, §5.5); restricted-doc GC leak trade-off stated (§2.5); `QtoFileTree.vue` `useMobileStack` import noted (§4.1, `V5`).
- **v0.3** (2026-12-11, `a-891`): folded delta review `c-899` (`W6`, `W7`, `N1`, `N2`; msg `8e577078`):
  - **W6**: explicitly documented synchronous save-path seals and per-doc writer blocking (§3.1), measured 501-item seal on `postgres:16-alpine` (34.03 ms median / 45.70 ms max / 46.6 KB WAL), added enforced 500-item `< 50 ms` seal gate + printed 11,111-item seal row (`V2`), structured `doc.version.seal` log on every seal, concrete numeric fallback trigger (p95 `seal_ms > 50 ms` on any `prd` doc), and background idle sealer (`V4`, `113 shared -> 205 exclusive`) (§2.3.1, §3.1, §6.3, §7 T2/T3).
  - **W7**: added single canonical `workspace_doc_content_sha(title, body, attrs)` SQL function using built-in `sha256(bytea)` (`V1`, verified deterministic on nested & Unicode JSONB, zero `pgcrypto`), called by both Go (`V2`) and `spl-doc-tree-repair.func.sh` (`V4`), plus Go-vs-SQL agreement test (§2.2, §2.6, §7 T1/T2/T3).
  - **N1–N2**: unified §3.3 structural/restore lock order (`113 excl -> doc FOR UPDATE -> 205 excl -> item mutations`), and documented `spl-doc-tree-repair`'s lock order (`doc FOR UPDATE -> item updates -> 205 excl` after updates) with deadlock-freedom proof and `V4` rule.
- **v0.4** (2026-12-11, `a-891`): folded delta 2 review `c-899` (`W8`, `N1`, `N2`; msg `131433d2`):
  - **W8**: `spl-doc-tree-repair.func.sh` now takes `pg_advisory_xact_lock(hashtextextended(:'doc', 113))` EXCLUSIVE before `workspace_doc FOR UPDATE` (same order as `wsDocTx.lock`), eliminating the FK `FOR KEY SHARE` vs `FOR UPDATE` deadlock with inserting sealers; named FK `FOR KEY SHARE` in §3.3's deadlock proof and added the `40P01` red/green control to §7 T3 and `V4`.
  - **N1**: background idle sealer runs one short transaction per doc using non-blocking `pg_try_advisory_xact_lock_shared(113)` -> `pg_try_advisory_xact_lock(205)`, skipping any busy doc (§3.1, §3.3, `V4`).
  - **N2**: noted that the opt-in 500-item `< 50 ms` seal gate (~32% headroom) means re-measure on a quiet box first if red on a loaded runner (§2.3.1, `V2`).

- **v0.5** (2026-12-11, `a-891`): folded delta 3 review `c-899` (`W9`, `N1`; msg `44b549f6`):
  - **W9**: every transaction that may `INSERT` under lock `205` (text-edit `DocItemUpdateField`, open-version `PATCH` label seal, and `bg_idle` sealer) now acquires `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE` (with `NOWAIT` + skip in `bg_idle`) **before** any item row lock and **before** `lock(205, exclusive)` — ordering all sealers identically with the four `DELETE FROM workspace_doc` paths outside `113` (`channel_move_docs_postgres.go:128`, `workspace_doc_namespace.go:840`, `workspace_doc_node_edit.go:171`, `spl-workspace-docs-purge.func.sh:208`) without touching those four files; stated the complete ordering rule in §3.3 and added the delete-vs-sealer `40P01` red/green control to §7 T2 and `V2`.
  - **N1**: documented in §3.3 that `FOR KEY SHARE NOWAIT` before `lock(205)` in `bg_idle` also eliminates the three-way deadlock cycle (`deleter -> item row -> text edit -> 205 -> bg_idle -> doc row`).

- **v0.5.1** (2026-12-11, `a-891`, `b8289ef3f2`): R7 PASS (`c-899`, msg `bea481ae`); folded N1 T2/V2 assertion that a save racing a concurrent doc delete returns `404` (`ErrDocNotFound`), never `500`.

- **v0.6** (2026-12-11, `a-891`, `88d900d4c8`): folded HUM-10 answers to poll `38f19445` (`t1` topic `d32ecff8`, msg `30fbf1d7`): **Q1 A** (keep versions forever; removed only with the doc; no purger role/function or 365-day pruning), **Q2 A** (named versions + "Named only" filter in v1 across `V1`–`V8`), and **Q3 A** (anyone with `rbac.DocsWrite` may restore; no `rbac.TenantSettings` admin gate). Closed §8 open questions, added D5–D7 in §0, and aligned `tasks.md` header and `V1`–`V8` rows to `v0.6`.

- **v0.7** (2026-12-11, `a-891`): R7 delta review PASS (`c-017`, msg `e63135fb` / `97dca9c2` on `88d900d4c8`); folded non-blocking notes (`W1`, `N1`–`N4`):
  - **W1**: bounded defensive orphan-snap GC to a **daily** (24 h) pass of **`<= 50` docs per tick** advancing an in-memory `doc_id` cursor (filtering to docs with snaps, wrapping on EOF), plus a single-doc entry point (`DocVersionGCOrphanSnapsForDoc`) for immediate post-delete operator cleanup (§2.5, §3.3, §7 T3, `tasks.md` V4).
  - **N1**: updated option 1 rejection in §2.1 from `"breaks retention pruning"` to `"would block a future retention policy"`.
  - **N2**: marked doc/namespace edit ACL in §0 D7 as future (`once spec 114 / spec 137 NS-2 wire it`), matching §1.2, §2.6, and §5.5.
  - **N3**: added `label_by` and `label_at` columns + `workspace_doc_version_label_audit` CHECK + immutability-trigger audit guard (stamped on every `PATCH` set, rename, or clear) and exposed them in `PATCH` response and `VersionMeta` (§0 D6, §2.2, §3.1–§3.3, §6.1, §7 T1/T2/T4, `tasks.md` V1–V3).
  - **N4**: updated spec status header and `tasks.md` version header/footer to `v0.7` (R7 PASS + delta PASS folded).

<!-- version: 0.7 · updated: 2026-12-11 · last-edit: 2026-12-11T07:45:00Z -->
