-- 0379_auth_replica.sql - the Auth Replicator's hub side (SPL-7854, spec 058
-- section "Auth Replicator"; owner HUM-10 t1 4c62d073 msgs c5eeae69,
-- dcd766ae, 63d8d654, 2ab64983). Forward-only, additive.
--
-- A trusted box fetches the workspace's Claude Code sign-in from the hub
-- every 30 min; the source box (the one that renews it) publishes each new
-- one. The hub NEVER holds the sign-in in the clear: the source seals it
-- with age to the desk recipients (pins.box_x25519, rdb 0235) of the
-- trusted boxes before it leaves the source, so a row, a dump, a statement
-- log or a backup holds ciphertext only.
--
--   auth_replica_boxes   the boxes an owner or admin trusted: one source
--                        (publishes) at most per workspace, any number of
--                        replicas (fetch); revoked_at set = refused at once
--   auth_replica_blobs   the newest sealed sign-in per (workspace, kind):
--                        the age ciphertext, the recipients it was sealed
--                        to (public keys), its expiry and account label
--   auth_replica_audit   one row per publish, fetch, trust and revoke;
--                        append-only. No token, code, URL or email: the
--                        result word and the account label (acct-<8 hex>).
--
-- RLS: tenant_scope + operator_scope on every table, as rdb 0336.
-- DEPLOY ORDER: apply BEFORE the hub that reads them (wf 20 does).
-- Live-data safety: three new empty tables; no rewrite, no personal data.

SET LOCAL lock_timeout = '5s';

CREATE TABLE auth_replica_boxes (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    box_id     text        NOT NULL CHECK (box_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    role       text        NOT NULL CHECK (role IN ('source', 'replica')),
    trusted_by text        NOT NULL CHECK (trusted_by ~ '^HUM-[0-9]+$'),
    trusted_at timestamptz NOT NULL DEFAULT now(),
    revoked_by text        NULL CHECK (revoked_by ~ '^HUM-[0-9]+$'),
    revoked_at timestamptz NULL,
    PRIMARY KEY (tenant_id, box_id),
    CHECK ((revoked_at IS NULL) = (revoked_by IS NULL))
);
-- one live source per workspace
CREATE UNIQUE INDEX auth_replica_boxes_one_source ON auth_replica_boxes (tenant_id)
    WHERE role = 'source' AND revoked_at IS NULL;

CREATE TABLE auth_replica_blobs (
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    kind          text        NOT NULL CHECK (kind IN ('claude')),
    sealed        text        NOT NULL CHECK (octet_length(sealed) BETWEEN 1 AND 262144
                                              AND sealed LIKE '-----BEGIN AGE ENCRYPTED FILE-----%'),
    recipients    text[]      NOT NULL CHECK (cardinality(recipients) BETWEEN 1 AND 64),
    account_label text        NOT NULL CHECK (account_label ~ '^acct-[0-9a-f]{8}$'),
    expires_at    timestamptz NOT NULL,
    published_by  text        NOT NULL CHECK (published_by ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    published_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, kind)
);

CREATE TABLE auth_replica_audit (
    id            bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    kind          text        NOT NULL CHECK (kind IN ('claude')),
    box_id        text        NOT NULL CHECK (box_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    op            text        NOT NULL CHECK (op IN ('publish', 'fetch', 'trust', 'revoke')),
    actor         text        NOT NULL CHECK (actor ~ '^(HUM-[0-9]+|[a-z0-9][a-z0-9-]{0,31})$'),
    at            timestamptz NOT NULL DEFAULT now(),
    result        text        NOT NULL CHECK (result ~ '^[a-z0-9_]{1,32}$'),
    account_label text        NULL CHECK (account_label ~ '^acct-[0-9a-f]{8}$')
);
CREATE INDEX auth_replica_audit_tenant_at ON auth_replica_audit (tenant_id, at);

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['auth_replica_boxes', 'auth_replica_blobs', 'auth_replica_audit'] LOOP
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

-- Append-only audit: no UPDATE ever; a DELETE only as a tenant delete's cascade.
CREATE FUNCTION auth_replica_audit_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'auth_replica_audit is append-only: % refused (only a tenant delete removes rows)', TG_OP;
END $$;
CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON auth_replica_audit
    FOR EACH ROW EXECUTE FUNCTION auth_replica_audit_append_only();
