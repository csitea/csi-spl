-- 0425_drive_uploads.sql - a workspace's uploads of posted files to its
-- Google Drive (spec 194 v0.2 sections 5 and 7, build row B3, SPL-9141).
-- Forward-only, additive.
--
-- 1. drive_uploads: one row per (workspace, file, Drive folder). file_id is
--    the posted blob's id, the sha256 of its bytes (internal/blob), so the
--    unique (tenant_id, file_id, folder_id) is the idempotence key of
--    section 5: a re-post of the same bytes to the same folder is a no-op.
--    It is NULLS NOT DISTINCT: a row is queued before the desk worker routes
--    it (folder_id NULL), and a second queue of the same file while the
--    first waits is the same no-op. sha256 is the bytes this row put in
--    Drive; revision is the Drive file's revision count once state is done
--    (section 5, Q3 = A: same target name in the same folder with other
--    bytes is a new revision of the same Drive file id). name is the posted
--    file name, drive_name the renamed one (Q5 = A,
--    YYYY-MM-DD_<type>_<counterparty>.<ext>). trigger: 'auto' (a channel of
--    cnf drive.auto_channels) or 'action' ("Save to Drive", Q6 = B).
--    state queued | done | noop | failed | asked (section 7); claimed_by and
--    claimed_at name the desk worker holding a queued row (row B4's claim).
--    No key, no token, no Drive URL: ids only.
-- 2. drive_upload_events: every state change of a drive_uploads row
--    (queue, claim, report, requeue), append-only in the rdb 0174 audit
--    shape: an UPDATE is refused always, a DELETE always except the cascade
--    of a tenant delete (pg_trigger_depth() > 1). It names its upload by
--    upload_id with no FK to drive_uploads, as 0174's audit names a key by
--    kind.
--
-- RLS: tenant_scope + operator_scope on both tables (section 7; the 0174
-- boxes / audit shape): an operator may read that an upload happened, the
-- tenant scope reads and writes its own rows only. A tenant delete cascades
-- both (FK ON DELETE CASCADE; the RI action passes the audit trigger at
-- depth 2). Store: internal/store/drive_uploads.go and
-- drive_uploads_postgres.go; tests drive_uploads_rls_test.go,
-- drive_uploads_test.go, crosstenant_test.go, rls_failclosed_test.go (from
-- the catalogue). Grants: SELECT on both to spool_workspace_counter, the
-- workspace-delete counter: 0414 granted it once, in a loop over the tables
-- that existed then, so a later tenant table grants it itself. The runtime
-- login gets DML from the default privileges of
-- spool-hub-roles/runtime-grants.sql.
--
-- Live-data safety: two new empty tables, no row copied. The FKs take a
-- SHARE ROW EXCLUSIVE lock on tenants until COMMIT, hence lock_timeout. No
-- running hub reads them (row B4 does, later). DEPLOY ORDER: wf 20 applies
-- this on dev and prd before the hub that writes them. Runs under the
-- operator RLS scope (spool migrate, rdb 0014). No personal data beyond a
-- requester id (HUM-n or a box) and a posted file name; no secret.

SET LOCAL lock_timeout = '5s';

CREATE TABLE drive_uploads (
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    upload_id     uuid        NOT NULL,
    file_id       text        NOT NULL CHECK (file_id ~ '^[0-9a-f]{64}$'),
    sha256        text        NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    name          text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 1024),
    bytes         bigint      NOT NULL CHECK (bytes >= 0),
    trigger       text        NOT NULL CHECK (trigger IN ('auto', 'action')),
    requested_by  text        NOT NULL CHECK (char_length(requested_by) BETWEEN 1 AND 200),
    channel_id    text        NULL CHECK (char_length(channel_id) BETWEEN 1 AND 200),
    task_id       uuid        NULL,
    msg_id        uuid        NULL,
    folder_id     text        NULL CHECK (folder_id ~ '^[A-Za-z0-9_-]{1,200}$'),
    drive_file_id text        NULL CHECK (drive_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
    drive_name    text        NULL CHECK (char_length(drive_name) BETWEEN 1 AND 255),
    revision      integer     NULL CHECK (revision >= 1),
    state         text        NOT NULL DEFAULT 'queued'
                              CHECK (state IN ('queued', 'done', 'noop', 'failed', 'asked')),
    error         text        NULL CHECK (char_length(error) BETWEEN 1 AND 2000),
    claimed_by    text        NULL CHECK (char_length(claimed_by) BETWEEN 1 AND 200),
    claimed_at    timestamptz NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, upload_id),
    CONSTRAINT drive_uploads_file_folder_key UNIQUE NULLS NOT DISTINCT (tenant_id, file_id, folder_id),
    -- done names the Drive file, its folder and its revision; noop names the
    -- Drive file already holding the bytes; failed says why.
    CONSTRAINT drive_uploads_done_check CHECK (
        state <> 'done' OR (drive_file_id IS NOT NULL AND folder_id IS NOT NULL AND revision IS NOT NULL)),
    CONSTRAINT drive_uploads_noop_check CHECK (state <> 'noop' OR drive_file_id IS NOT NULL),
    CONSTRAINT drive_uploads_failed_check CHECK (state <> 'failed' OR error IS NOT NULL),
    CONSTRAINT drive_uploads_claim_check CHECK ((claimed_by IS NULL) = (claimed_at IS NULL))
);
CREATE INDEX drive_uploads_state ON drive_uploads (tenant_id, state, created_at);

CREATE TABLE drive_upload_events (
    id            bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    upload_id     uuid        NOT NULL,
    action        text        NOT NULL CHECK (action IN ('queue', 'claim', 'report', 'requeue')),
    state         text        NOT NULL CHECK (state IN ('queued', 'done', 'noop', 'failed', 'asked')),
    actor         text        NOT NULL CHECK (char_length(actor) BETWEEN 1 AND 200),
    at            timestamptz NOT NULL DEFAULT now(),
    folder_id     text        NULL CHECK (folder_id ~ '^[A-Za-z0-9_-]{1,200}$'),
    drive_file_id text        NULL CHECK (drive_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
    revision      integer     NULL CHECK (revision >= 1),
    error         text        NULL CHECK (char_length(error) BETWEEN 1 AND 2000)
);
CREATE INDEX drive_upload_events_upload ON drive_upload_events (tenant_id, upload_id, id);

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['drive_uploads', 'drive_upload_events'] LOOP
        EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
        EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
        EXECUTE format($p$CREATE POLICY tenant_scope ON %I
            USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
            WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))$p$, t);
        EXECUTE format($p$CREATE POLICY operator_scope ON %I
            USING (current_setting('app.rls_scope', true) = 'operator')
            WITH CHECK (current_setting('app.rls_scope', true) = 'operator')$p$, t);
    END LOOP;
END
$$;

-- The 0414 counter reads every tenant table; operator_scope lets it see the rows.
GRANT SELECT ON drive_uploads, drive_upload_events TO spool_workspace_counter;

-- Append-only audit: no UPDATE ever; a DELETE only as a tenant delete's cascade.
CREATE FUNCTION drive_upload_events_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'drive_upload_events is append-only: % refused (only a tenant delete removes rows)', TG_OP;
END $$;
CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON drive_upload_events
    FOR EACH ROW EXECUTE FUNCTION drive_upload_events_append_only();
