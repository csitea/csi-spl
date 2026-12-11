-- 0372_workspace_doc_versions.sql - the version history of a Qto document:
-- one row per editing session, the section texts it points at stored once
-- per content (spec 205 v0.7 sections 2.2, 2.5, 2.6, row V1; owner HUM-10,
-- t1 d32ecff8, msgs 182ee991 and 30fbf1d7: Q1 A keep forever, Q2 A named
-- versions, Q3 A editors restore; SPL-7671). Forward-only, additive,
-- idempotent: a second apply changes nothing.
--
--   workspace_doc_item_snap   one row per (document, content_sha): a
--                             section's title, body and attrs as they were.
--                             Content-addressed, so it is immutable: the
--                             runtime login may INSERT ... ON CONFLICT DO
--                             NOTHING and SELECT, never UPDATE
--                             (spool-hub-roles/runtime-grants.sql).
--   workspace_doc_version     one row per editing session (version_no 1..n
--                             per document). While a session is OPEN
--                             (closed_at NULL) tree is NULL: the live
--                             workspace_doc_item rows are its state. On the
--                             SEAL tree is written once: an object keyed by
--                             item id, {"p": parent, "o": ord, "s": sha}.
--     label, label_by,        the version's optional name (Q2 A), who set
--     label_at                it and when; the only columns a sealed row may
--                             still change. Every label change, a clear
--                             included, names its actor and time.
--     restored_from_version   an audit reference with no FK: it outlives any
--                             future archive of the version it names.
--   workspace_doc_content_sha(title, body, attrs)
--                             THE content hash, sha256 over title, NUL,
--                             body, NUL, attrs::text (jsonb's canonical text:
--                             keys sorted, whitespace fixed), built-in
--                             sha256(bytea), no pgcrypto. The hub's seal
--                             (V2) and the tree repair (V4) both call it, so
--                             one content never gets two shas.
--   workspace_doc_version_immutable
--                             BEFORE UPDATE: an open row folds edits and is
--                             sealed once; a sealed row refuses any change
--                             outside label, label_by and label_at; a label
--                             change without label_by and label_at is
--                             refused on any row; tenant_id, doc_id and
--                             version_no never change.
--   RLS                       ENABLE + FORCE, the 0157 tenant_scope and
--                             operator_scope pair, 0191's system-tenant
--                             SELECT, and 0256's RESTRICTIVE human_lock: a
--                             document locked to one human hides its
--                             versions and snapshots from everyone else.
--
-- No purger role or function (Q1 A): versions go only with their document,
-- through the ON DELETE CASCADE of the composite tenant FKs (FK checks
-- bypass RLS, so the FK carries the tenant). The runtime login has no DELETE
-- on workspace_doc_version (runtime-grants.sql), as for 0157's rev log.
--
-- Live-data safety: two new empty tables, no row copied (a pre-existing
-- document gets its baseline lazily, at its first write, spec 2.4). CREATE
-- POLICY and CREATE TRIGGER are catalog changes that hold their table's
-- lock until COMMIT, hence lock_timeout. DEPLOY ORDER: wf 20 applies this
-- on dev and prd before the hub that writes the tables (row V2) rolls. Runs
-- under the operator RLS scope (spool migrate, rdb 0014). No personal data,
-- no secret. Test: csi-spl-orc/src/bash/tests/workspace-doc-versions-migration.tst.sh.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION workspace_doc_content_sha(
    p_title text, p_body text, p_attrs jsonb
) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT encode(
        sha256(
            convert_to(p_title, 'UTF8')
            || E'\\x00'::bytea
            || convert_to(p_body, 'UTF8')
            || E'\\x00'::bytea
            || convert_to(p_attrs::text, 'UTF8')
        ),
        'hex'
    )
$$;

CREATE TABLE IF NOT EXISTS workspace_doc_item_snap (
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

CREATE TABLE IF NOT EXISTS workspace_doc_version (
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
CREATE UNIQUE INDEX IF NOT EXISTS workspace_doc_version_one_open
    ON workspace_doc_version (doc_id) WHERE closed_at IS NULL;
-- Newest-first pagination, and the "Named only" filter (Q2 A).
CREATE INDEX IF NOT EXISTS workspace_doc_version_list
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC);
CREATE INDEX IF NOT EXISTS workspace_doc_version_named
    ON workspace_doc_version (tenant_id, doc_id, version_no DESC) WHERE label <> '';

-- The guard. A sealed row is compared whole minus the three label columns,
-- so a column added later is immutable on a sealed row without a change here.
CREATE OR REPLACE FUNCTION workspace_doc_version_immutable() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF (NEW.tenant_id, NEW.doc_id, NEW.version_no) IS DISTINCT FROM (OLD.tenant_id, OLD.doc_id, OLD.version_no) THEN
        RAISE EXCEPTION 'workspace_doc_version_immutable: tenant_id, doc_id and version_no never change'
            USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.label IS DISTINCT FROM OLD.label AND (NEW.label_by = '' OR NEW.label_at IS NULL) THEN
        RAISE EXCEPTION 'workspace_doc_version_immutable: a label change needs label_by and label_at'
            USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.closed_at IS NOT NULL
       AND (to_jsonb(NEW) - ARRAY['label', 'label_by', 'label_at'])
           IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['label', 'label_by', 'label_at']) THEN
        RAISE EXCEPTION 'workspace_doc_version_immutable: a sealed version changes only label, label_by and label_at'
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS workspace_doc_version_immutable ON workspace_doc_version;
CREATE TRIGGER workspace_doc_version_immutable BEFORE UPDATE ON workspace_doc_version
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_version_immutable();

-- RLS in the 0021 fail-closed NULLIF shape (0157's pair), 0191's system
-- tenant read, 0256's human_lock.
ALTER TABLE workspace_doc_item_snap ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_doc_item_snap FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON workspace_doc_item_snap;
CREATE POLICY tenant_scope ON workspace_doc_item_snap
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON workspace_doc_item_snap;
CREATE POLICY operator_scope ON workspace_doc_item_snap
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
DROP POLICY IF EXISTS doc_item_snap_select_repo ON workspace_doc_item_snap;
CREATE POLICY doc_item_snap_select_repo ON workspace_doc_item_snap
    FOR SELECT USING (tenant_id = 'system');
DROP POLICY IF EXISTS human_lock ON workspace_doc_item_snap;
CREATE POLICY human_lock ON workspace_doc_item_snap AS RESTRICTIVE
    USING (doc_id IN (SELECT d.id FROM workspace_doc d))
    WITH CHECK (true);

ALTER TABLE workspace_doc_version ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_doc_version FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON workspace_doc_version;
CREATE POLICY tenant_scope ON workspace_doc_version
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON workspace_doc_version;
CREATE POLICY operator_scope ON workspace_doc_version
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
DROP POLICY IF EXISTS doc_version_select_repo ON workspace_doc_version;
CREATE POLICY doc_version_select_repo ON workspace_doc_version
    FOR SELECT USING (tenant_id = 'system');
DROP POLICY IF EXISTS human_lock ON workspace_doc_version;
CREATE POLICY human_lock ON workspace_doc_version AS RESTRICTIVE
    USING (doc_id IN (SELECT d.id FROM workspace_doc d))
    WITH CHECK (true);
