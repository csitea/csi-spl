-- 0410_workspace_doc_translation.sql - Qto documents in several languages:
-- a translation is its own workspace_doc, linked to its source document
-- (spec 202 v0.3 section 3.1, row L1; owner HUM-10, csitea 73eb1f1b, msg
-- dfbfb823; SPL-8868). Forward-only, additive, idempotent: a second apply
-- changes nothing.
--
--   workspace_doc_translation  one row per (source document, language): the
--                              translation's own doc_id, the source revs it
--                              was made from (section 6.3), who made it,
--                              draft / published, the GCT check it passed
--                              (section 6.2) and the person who confirmed it.
--     composite tenant FKs     both doc columns point at a document OF THE
--                              ROW'S TENANT (FK checks bypass RLS, so the FK
--                              carries the tenant, as 0157 does): a tenant-a
--                              session cannot name tenant b's document.
--   workspace_doc_translation_no_chain
--                              BEFORE INSERT OR UPDATE: a translation is never
--                              itself a source, and a source is never a
--                              translation (section 3.1). Serialised per
--                              tenant by a transaction advisory lock, so two
--                              concurrent rows cannot build a chain.
--   workspace_doc_translation_drop_doc
--                              AFTER DELETE: the translation's document goes
--                              with its row. Deleting the source cascades to
--                              the row (the FK), and so to the translation's
--                              document; deleting the translation's document
--                              cascades to the row, and the trigger then finds
--                              nothing left to delete.
--   workspace_doc.lang         the source language; NULL = the workspace
--                              language (tenants.default_locale, else the hub
--                              default). The 19 codes of 0074.
--   tenants.doc_locales        the languages the workspace turned on for its
--                              documents (spec 202 Q1 = B); each one of the
--                              19 codes; empty = no translations, which is
--                              every workspace until its admin turns one on.
--   RLS                        ENABLE + FORCE, the 0157 tenant_scope and
--                              operator_scope pair, 0191's system-tenant
--                              SELECT, and 0256's RESTRICTIVE human_lock: a
--                              source locked to one human hides its
--                              translation rows from everyone else.
--
-- The 19 codes are 0074's list (and internal/i18n Supported); adding a locale
-- replaces every check that carries it.
--
-- Live-data safety: one new empty table; two new columns, one NULL and one
-- with a constant default (no table rewrite); their CHECKs scan tenants and
-- workspace_doc once, every row passing (NULL, '{}'). CREATE POLICY and
-- CREATE TRIGGER hold their table's lock until COMMIT, hence lock_timeout.
-- DEPLOY ORDER: wf 20 applies this on dev and prd before the hub that reads
-- it (row L2); the running hub reads none of it. Runs under the operator RLS
-- scope (spool migrate, rdb 0014). No personal data, no secret. Test:
-- csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_translation_test.go.

SET LOCAL lock_timeout = '5s';

ALTER TABLE workspace_doc
    ADD COLUMN IF NOT EXISTS lang text NULL;
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'workspace_doc_lang_check') THEN
        ALTER TABLE workspace_doc ADD CONSTRAINT workspace_doc_lang_check
            CHECK (lang IS NULL OR lang IN
                ('bg','fi','ru','en','sv','he','tr','mk','el','lt','et','lv','sr','ro','uk','sk','pl','es','nl'));
    END IF;
END $$;

ALTER TABLE tenants
    ADD COLUMN IF NOT EXISTS doc_locales text[] NOT NULL DEFAULT '{}';
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tenants_doc_locales_check') THEN
        ALTER TABLE tenants ADD CONSTRAINT tenants_doc_locales_check
            CHECK (array_position(doc_locales, NULL) IS NULL AND doc_locales <@ ARRAY
                ['bg','fi','ru','en','sv','he','tr','mk','el','lt','et','lv','sr','ro','uk','sk','pl','es','nl']::text[]);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS workspace_doc_translation (
    tenant_id       text        NOT NULL,
    source_doc_id   uuid        NOT NULL,
    lang            text        NOT NULL CHECK (lang IN
                        ('bg','fi','ru','en','sv','he','tr','mk','el','lt','et','lv','sr','ro','uk','sk','pl','es','nl')),
    doc_id          uuid        NOT NULL,
    source_rev      bigint      NOT NULL CHECK (source_rev >= 0),
    source_item_rev bigint      NOT NULL CHECK (source_item_rev >= 0),
    made_by         text        NOT NULL CHECK (made_by IN ('gct', 'agent', 'human')),
    state           text        NOT NULL DEFAULT 'draft' CHECK (state IN ('draft', 'published')),
    check_run       text        NOT NULL DEFAULT '' CHECK (length(check_run) <= 200),
    check_rev       bigint      NOT NULL DEFAULT 0 CHECK (check_rev >= 0),
    check_item_rev  bigint      NOT NULL DEFAULT 0 CHECK (check_item_rev >= 0),
    confirmed_by    text        NOT NULL DEFAULT '' CHECK (confirmed_by = '' OR confirmed_by ~ '^HUM-[0-9]+$'),
    confirmed_at    timestamptz NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_translation_pk PRIMARY KEY (tenant_id, source_doc_id, lang),
    CONSTRAINT workspace_doc_translation_doc UNIQUE (doc_id),
    CONSTRAINT workspace_doc_translation_not_self CHECK (doc_id <> source_doc_id),
    CONSTRAINT workspace_doc_translation_confirm_audit CHECK (
        (confirmed_by = '') = (confirmed_at IS NULL)),
    CONSTRAINT workspace_doc_translation_source_fk FOREIGN KEY (tenant_id, source_doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE,
    CONSTRAINT workspace_doc_translation_doc_fk FOREIGN KEY (tenant_id, doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);

-- The source-side cascade and the "is this doc a source" probe of the trigger.
CREATE INDEX IF NOT EXISTS workspace_doc_translation_source
    ON workspace_doc_translation (source_doc_id);

CREATE OR REPLACE FUNCTION workspace_doc_translation_no_chain() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('workspace_doc_translation:' || NEW.tenant_id));
    IF EXISTS (SELECT 1 FROM workspace_doc_translation t
                WHERE t.doc_id = NEW.source_doc_id) THEN
        RAISE EXCEPTION 'workspace_doc_translation_no_chain: document % is a translation; a translation is never a source', NEW.source_doc_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM workspace_doc_translation t
                WHERE t.source_doc_id = NEW.doc_id) THEN
        RAISE EXCEPTION 'workspace_doc_translation_no_chain: document % is a source; a source is never a translation', NEW.doc_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS workspace_doc_translation_no_chain ON workspace_doc_translation;
CREATE TRIGGER workspace_doc_translation_no_chain
    BEFORE INSERT OR UPDATE OF source_doc_id, doc_id ON workspace_doc_translation
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_translation_no_chain();

CREATE OR REPLACE FUNCTION workspace_doc_translation_drop_doc() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM workspace_doc WHERE tenant_id = OLD.tenant_id AND id = OLD.doc_id;
    RETURN OLD;
END
$$;

DROP TRIGGER IF EXISTS workspace_doc_translation_drop_doc ON workspace_doc_translation;
CREATE TRIGGER workspace_doc_translation_drop_doc
    AFTER DELETE ON workspace_doc_translation
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_translation_drop_doc();

-- RLS in the 0021 fail-closed NULLIF shape (0157's pair), 0191's system
-- tenant read, 0256's human_lock on the source.
ALTER TABLE workspace_doc_translation ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_doc_translation FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON workspace_doc_translation;
CREATE POLICY tenant_scope ON workspace_doc_translation
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON workspace_doc_translation;
CREATE POLICY operator_scope ON workspace_doc_translation
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
DROP POLICY IF EXISTS doc_translation_select_repo ON workspace_doc_translation;
CREATE POLICY doc_translation_select_repo ON workspace_doc_translation
    FOR SELECT USING (tenant_id = 'system');
DROP POLICY IF EXISTS human_lock ON workspace_doc_translation;
CREATE POLICY human_lock ON workspace_doc_translation AS RESTRICTIVE
    USING (source_doc_id IN (SELECT d.id FROM workspace_doc d))
    WITH CHECK (true);
