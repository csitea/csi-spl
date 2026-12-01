-- 0336_vendor_login_audit.sql - the hub side of signing a workspace's agent
-- CLIs in and out from Settings (spec 192 row L2, sections 5.3, 7.3, 10;
-- build plan v1.0 section 3.3). Forward-only, additive.
--
-- Three tenant tables, none of which holds a token, a pasted code, a vendor
-- URL or an email (red control R1):
--
--   workspace_vendor_login_audit    one row per box per op, written when the
--                                   box answers; append-only. actor is the
--                                   member's HUM-<n> id (plan 2.4 N1), never
--                                   an email or a display name: the page
--                                   joins the name at read time.
--   workspace_vendor_login_labels   the name an admin gives an account label
--                                   (acct-<8 hex>): 1 to 40 letters, digits,
--                                   spaces, - or _; an @ never fits.
--   workspace_vendor_login_pending  a log out or a copy that waits for an
--                                   offline box's next hello (spec 7.3);
--                                   one row per (kind, box), no secret.
--
-- kind: store.VendorKeyKinds, as rdb 0283 widened the vendor-key tables.
-- RLS: tenant_scope + operator_scope on every table, as rdb 0174.
-- DEPLOY ORDER: apply BEFORE the hub that writes them (wf 20 does).

SET LOCAL lock_timeout = '5s';

CREATE TABLE workspace_vendor_login_audit (
    id            bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    kind          text        NOT NULL CHECK (kind IN ('claude', 'grok', 'agy', 'mistral', 'qwen', 'codex')),
    box_id        text        NOT NULL CHECK (box_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    op            text        NOT NULL CHECK (op IN ('login', 'logout', 'renew', 'switch', 'copy')),
    actor         text        NOT NULL CHECK (actor ~ '^HUM-[0-9]+$'),
    at            timestamptz NOT NULL DEFAULT now(),
    result        text        NOT NULL CHECK (result ~ '^[a-z0-9_]{1,32}$'),
    account_label text        NULL CHECK (account_label ~ '^acct-[0-9a-f]{8}$')
);
CREATE INDEX workspace_vendor_login_audit_tenant_at ON workspace_vendor_login_audit (tenant_id, at);

CREATE TABLE workspace_vendor_login_labels (
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    account_label text        NOT NULL CHECK (account_label ~ '^acct-[0-9a-f]{8}$'),
    name          text        NOT NULL CHECK (name ~ '^[A-Za-z0-9 _-]{1,40}$'),
    set_by        text        NOT NULL CHECK (set_by ~ '^HUM-[0-9]+$'),
    set_at        timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, account_label)
);

CREATE TABLE workspace_vendor_login_pending (
    tenant_id text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    kind      text        NOT NULL CHECK (kind IN ('claude', 'grok', 'agy', 'mistral', 'qwen', 'codex')),
    box_id    text        NOT NULL CHECK (box_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    op        text        NOT NULL CHECK (op IN ('logout', 'copy')),
    actor     text        NOT NULL CHECK (actor ~ '^HUM-[0-9]+$'),
    at        timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, kind, box_id)
);

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['workspace_vendor_login_audit', 'workspace_vendor_login_labels', 'workspace_vendor_login_pending'] LOOP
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
CREATE FUNCTION workspace_vendor_login_audit_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'workspace_vendor_login_audit is append-only: % refused (only a tenant delete removes rows)', TG_OP;
END $$;
CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON workspace_vendor_login_audit
    FOR EACH ROW EXECUTE FUNCTION workspace_vendor_login_audit_append_only();
