-- 0370_messages_revoked.sql - message and topic revoke state, append-only
-- revocation log, offline box revoke queue and workspace revoke policy
-- (spec 195 v0.3 section 4.3 and 6.1, build plan v1.2 row T1, SPL-7646).
-- Forward-only, additive, idempotent (a second apply changes nothing).
--
--   messages.revoked_at / revoked_by / revoke_id
--     Marks a revoked card while keeping the row visible (D1). Two partial
--     indexes cover lookup by revoke_id and ViewChanges catch-up by
--     revoked_at without indexing live messages.
--   message_revocations
--     Append-only audit log of every revoke act (one row per act; no op
--     column, Q3: no unrevoke). reason is required, 1..200 characters (Q4).
--     No FK to messages so a hard delete never cascades into or trips the
--     append-only audit log. Per holder ruling (spec 195 4.3 read with 6.1),
--     the append-only trigger allows UPDATE of effects alone (when box
--     walker reports arrive) and refuses every other UPDATE and every
--     non-cascade DELETE.
--   box_revokes
--     Per-box queue of revoke frames for offline boxes (deliveries references
--     messages and cannot hold revoke frames). Drained oldest-first on hello.
--   tenants.message_revoke_policy
--     Per-workspace door ('authors_and_admins' | 'admins'); NULL means
--     'authors_and_admins', matching tenants.topic_archive_policy (rdb 0093).
--
-- RLS: 0021 fail-closed NULLIF tenant_scope + operator_scope on both new
-- tables, ENABLE + FORCE ROW LEVEL SECURITY.
-- Live-data safety: ADD COLUMN with NULL default is catalogue-only on
-- messages and tenants; both new tables start empty.
-- Runtime grants: default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: apply before the hub that reads or writes them (wf 20 does).

SET LOCAL lock_timeout = '5s';

ALTER TABLE messages ADD COLUMN IF NOT EXISTS revoked_at timestamptz NULL;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS revoked_by text NULL;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS revoke_id uuid NULL;

CREATE INDEX IF NOT EXISTS messages_revoke_id
    ON messages (tenant_id, revoke_id)
    WHERE revoke_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS messages_revoked_at
    ON messages (tenant_id, revoked_at)
    WHERE revoked_at IS NOT NULL;

CREATE TABLE IF NOT EXISTS message_revocations (
    tenant_id   text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    revoke_id   uuid        NOT NULL,
    scope       text        NOT NULL CHECK (scope IN ('card', 'topic')),
    root_msg_id uuid        NOT NULL,
    n_rows      integer     NOT NULL CHECK (n_rows >= 0),
    by          text        NOT NULL CHECK (length(by) BETWEEN 1 AND 64),
    at          timestamptz NOT NULL DEFAULT now(),
    reason      text        NOT NULL
                CONSTRAINT message_revocations_reason_check
                CHECK (char_length(btrim(reason)) >= 1 AND char_length(reason) <= 200),
    effects     jsonb       NOT NULL DEFAULT '{}'::jsonb,
    PRIMARY KEY (tenant_id, revoke_id)
);

CREATE INDEX IF NOT EXISTS message_revocations_at
    ON message_revocations (tenant_id, at);

CREATE TABLE IF NOT EXISTS box_revokes (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    revoke_id  uuid        NOT NULL,
    to_box     text        NOT NULL CHECK (length(to_box) BETWEEN 1 AND 64),
    state      text        NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'sent')),
    created_at timestamptz NOT NULL DEFAULT now(),
    sent_at    timestamptz NULL,
    PRIMARY KEY (tenant_id, revoke_id, to_box),
    FOREIGN KEY (tenant_id, revoke_id)
        REFERENCES message_revocations (tenant_id, revoke_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS box_revokes_queue
    ON box_revokes (tenant_id, to_box, created_at)
    WHERE state = 'queued';

ALTER TABLE tenants
    ADD COLUMN IF NOT EXISTS message_revoke_policy text NULL
        CONSTRAINT tenants_message_revoke_policy_check
        CHECK (message_revoke_policy IS NULL OR message_revoke_policy IN
            ('authors_and_admins', 'admins'));

-- Append-only audit (spec 195 4.3 read with 6.1): UPDATE is allowed ONLY when
-- effects changes and every other column is unchanged (so box walker reports
-- can complete effects while any other edit or no-op UPDATE is refused);
-- DELETE is allowed only as a tenant delete's cascade.
CREATE OR REPLACE FUNCTION message_revocations_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
        RETURN OLD;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.effects IS DISTINCT FROM OLD.effects
           AND NEW.tenant_id IS NOT DISTINCT FROM OLD.tenant_id
           AND NEW.revoke_id IS NOT DISTINCT FROM OLD.revoke_id
           AND NEW.scope IS NOT DISTINCT FROM OLD.scope
           AND NEW.root_msg_id IS NOT DISTINCT FROM OLD.root_msg_id
           AND NEW.n_rows IS NOT DISTINCT FROM OLD.n_rows
           AND NEW."by" IS NOT DISTINCT FROM OLD."by"
           AND NEW."at" IS NOT DISTINCT FROM OLD."at"
           AND NEW.reason IS NOT DISTINCT FROM OLD.reason THEN
            RETURN NEW;
        END IF;
    END IF;
    RAISE EXCEPTION 'message_revocations is append-only: % refused (only effects may be updated, and only a tenant delete removes rows)', TG_OP;
END $$;

DROP TRIGGER IF EXISTS append_only ON message_revocations;
CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON message_revocations
    FOR EACH ROW EXECUTE FUNCTION message_revocations_append_only();

-- RLS in the 0021 fail-closed NULLIF shape: a tenant reads and writes only
-- its own rows; the operator scope sees everything.
ALTER TABLE message_revocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE message_revocations FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON message_revocations;
CREATE POLICY tenant_scope ON message_revocations
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON message_revocations;
CREATE POLICY operator_scope ON message_revocations
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

ALTER TABLE box_revokes ENABLE ROW LEVEL SECURITY;
ALTER TABLE box_revokes FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON box_revokes;
CREATE POLICY tenant_scope ON box_revokes
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON box_revokes;
CREATE POLICY operator_scope ON box_revokes
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
