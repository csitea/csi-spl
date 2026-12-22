-- 0414_workspace_delete.sql - the schema the workspace delete counts and
-- journals through (spec 203 row B1, section 2.3 and 3.5, SPL-8979; owner
-- HUM-10, t1 c9b7c495, 2026-12-09: "we need to enable the full deletion of
-- all of the data of a workspace"). Forward-only, additive, idempotent: the
-- whole file can run a second time and changes nothing. It deletes nothing
-- and writes no row.
--
-- The defect it solves: a count in the operator scope (app.rls_scope =
-- 'operator') under-reads. workspace_vendor_keys has no operator_scope
-- policy (rdb 0174), and 14 AS RESTRICTIVE SELECT / ALL policies with no TO
-- clause hide rows from every login that is not their person:
--   human_lock   x7  workspace_doc, _item, _media, _rev_log (rdb 0256, 0306),
--                    _version, _item_snap (0391), _translation (0410)
--   member_read  x4  netvisor_settings, _snapshots, _forecast_items,
--                    _card_cost_lines (rdb 0260, 0409)
--   tax_read     x2  tax_snapshots, tax_documents (rdb 0326)
--   owner_scope  x1  saved_views (rdb 0407)
-- Spec 203 v0.3 counted 10 (its tree predates 0391, 0407 and 0410). A
-- DRY-RUN or a RE-COUNT that reads 0 there while rows exist would let the
-- delete report "verified zero" over live data.
--
-- 1. spool_workspace_counter, NOLOGIN NOBYPASSRLS, rdb 0307's pattern: the
--    migrator becomes a member WITH INHERIT FALSE, SET TRUE (Cloud SQL needs
--    SET ROLE before a function can be handed to it), never by inheritance.
--    The runtime login is never a member. SELECT on every counted table, no
--    write grant.
-- 2. The door runs in the operator scope (it refuses any other), so a
--    table's own permissive operator_scope policy, or a USING (true) read,
--    lets the role through; a later tenant table that follows that
--    convention is counted with no new migration. The 8 counted tables with
--    neither (workspace_vendor_keys, rdb 0174; the 4 netvisor_* tables; the
--    2 tax_* tables; saved_views) get a permissive workspace_counter_read
--    FOR SELECT TO spool_workspace_counter USING (true). Alone it is not
--    enough: a permissive policy is ORed, every restrictive one is ANDed
--    (spec 203 2.3, c-289's probe counted 1 of 2 docs).
-- 3. So each of the 14 restrictive policies gains one leading term:
--    current_user = 'spool_workspace_counter' OR (<its predicate as it is>).
--    current_user is that role only inside the function below (SECURITY
--    DEFINER runs as its owner). The predicate is read back from pg_policy,
--    so a later migration's wording is kept; a policy that already names the
--    role is left alone (the second run). The GUC-scoped restrictive
--    policies (channel_scope, member_scope, agent_scope) pass when their GUC
--    is empty, and the function clears those GUCs.
-- 4. spool_workspace_table_counts(p_tenant text) RETURNS TABLE (schema_name,
--    table_name, row_count): plpgsql VOLATILE (it sets GUCs) SECURITY DEFINER, created AS
--    spool_workspace_counter so that role owns it, search_path ending in
--    pg_temp. It sets app.channel_scope / app.member_id / app.agent_id to
--    '' for the counts and puts the caller's values back (a function SET
--    clause on a placeholder GUC is refused to a non-superuser).
--    It runs only count(*): no row content, no secret, no PII leaves it.
--    - It refuses unless the session is in the operator scope: the hub's
--      tenant sessions cannot probe another workspace's counts.
--    - It counts every public table with a tenant_id column (catalog read at
--      call time, so a later table is counted), except
--      workspace_deletion_journal (it outlives the workspace by design), plus
--      the registered indirect columns of spec 203 2.2, as rows named
--      '<table>.<column>'.
--    - It fails closed: a counted table with row level security and no
--      permissive policy the role passes (2.), or a restrictive SELECT / ALL policy
--      on it that binds the role and neither names it nor is GUC-scoped,
--      raises naming the table and the policy, instead of reading 0.
--    EXECUTE is revoked from PUBLIC; the schema owner holds it WITH GRANT
--    OPTION, so roles/runtime-grants.sql grants it to the runtime login.
-- 5. workspace_deletion_journal (spec 203 3.5): counts only, no FK to
--    tenants (a row outlives its workspace), ENABLE + FORCE row level
--    security, operator_scope ONLY: no workspace ever reads it.
-- 6. demo_post_audit's append-only guard (rdb 0131, 0251) gains one door:
--    a DELETE passes when app.workspace_delete = 'on' AND app.rls_scope =
--    'operator'. The demo purge door and the channel move door are unchanged.
--    An UPDATE stays refused always.
-- 7. operator_audit's action check gains 'delete_workspace'.
--
-- Live-data safety: no row is written or deleted. ALTER POLICY and ALTER
-- TABLE hold ACCESS EXCLUSIVE on their table until COMMIT, hence
-- lock_timeout. DEPLOY ORDER: none; nothing calls the function or writes the
-- journal until row B3/B7 lands. Runs under the operator RLS scope (spool
-- migrate, rdb 0014). No personal data, no secret.

SET LOCAL lock_timeout = '5s';

-- 1. the role
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spool_workspace_counter') THEN
        BEGIN
            CREATE ROLE spool_workspace_counter NOLOGIN NOBYPASSRLS;
        EXCEPTION WHEN duplicate_object OR unique_violation THEN
            NULL; -- created by a concurrent migrator of another database
        END;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_auth_members
                   WHERE roleid = 'spool_workspace_counter'::regrole
                     AND member = current_user::regrole
                     AND set_option AND NOT inherit_option) THEN
        BEGIN
            GRANT spool_workspace_counter TO CURRENT_USER WITH INHERIT FALSE, SET TRUE;
        EXCEPTION WHEN unique_violation THEN
            NULL; -- granted by a concurrent migrator of another database
        END;
    END IF;
END
$$;

GRANT USAGE, CREATE ON SCHEMA public TO spool_workspace_counter;

-- 5. the journal (before the grants loop: it is not counted, and gets none)
CREATE TABLE IF NOT EXISTS workspace_deletion_journal (
    deletion_id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id            text        NOT NULL CHECK (length(tenant_id) BETWEEN 1 AND 64),
    env                  text        NOT NULL CHECK (env IN ('lde', 'dev', 'prd')),
    started_at           timestamptz NOT NULL DEFAULT now(),
    finished_at          timestamptz NULL,
    offsite_scrub_due_at timestamptz NULL,
    offsite_scrubbed_at  timestamptz NULL,
    actor                text        NOT NULL CHECK (length(actor) BETWEEN 1 AND 200),
    owner_go_msg_id      text        NOT NULL DEFAULT '',
    status               text        NOT NULL CHECK (status IN ('in_progress', 'verified_zero', 'incomplete')),
    before_counts        jsonb       NOT NULL DEFAULT '{}'::jsonb,
    after_counts         jsonb       NOT NULL DEFAULT '{}'::jsonb,
    stores_erased        jsonb       NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS workspace_deletion_journal_tenant ON workspace_deletion_journal (tenant_id, started_at);

ALTER TABLE workspace_deletion_journal ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_deletion_journal FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS operator_scope ON workspace_deletion_journal;
CREATE POLICY operator_scope ON workspace_deletion_journal
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- 1 + 2. SELECT on every counted table: each public table with tenant_id
-- (but the journal) and the registered indirect tables of spec 203 2.2; the
-- permissive policy only where no operator_scope or USING (true) read is.
DO $$
DECLARE
    t record;
BEGIN
    FOR t IN
        SELECT c.relname, c.relrowsecurity
          FROM pg_class c
         WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND NOT c.relispartition
           AND c.relname <> 'workspace_deletion_journal'
           AND (EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
                OR c.relname IN ('public_export_workspace', 'channel_move_redirects', 'cost_allocations', 'cost_splits',
                                 'cost_view_rules', 'fleet_token_burn_events', 'fleet_token_burn_daily',
                                 'human_pending_emails', 'scheduled_tasks', 'issue_discussions', 'release_notes'))
    LOOP
        EXECUTE format('GRANT SELECT ON public.%I TO spool_workspace_counter', t.relname);
        IF t.relrowsecurity AND NOT EXISTS (
                SELECT 1 FROM pg_policy p
                 WHERE p.polrelid = format('public.%I', t.relname)::regclass AND p.polpermissive
                   AND p.polcmd IN ('r', '*')
                   AND (0::oid = ANY (p.polroles) OR 'spool_workspace_counter'::regrole::oid = ANY (p.polroles))
                   AND pg_get_expr(p.polqual, p.polrelid) IN ('true', '(current_setting(''app.rls_scope''::text, true) = ''operator''::text)')) THEN
            EXECUTE format('CREATE POLICY workspace_counter_read ON public.%I FOR SELECT TO spool_workspace_counter USING (true)', t.relname);
        END IF;
    END LOOP;
END
$$;

-- netvisor_reader_seat() and tax_person_seat() (member_read, tax_read) are
-- inlined SQL that joins humans, so the plan checks SELECT on it even when
-- the counter term below is true: the three columns they read, no more.
GRANT SELECT (human_id, disabled_at, technical) ON humans TO spool_workspace_counter;

-- 3. the 14 restrictive policies: one leading term each, the predicate kept.
DO $$
DECLARE
    r    record;
    qual text;
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('human_lock', 'workspace_doc'), ('human_lock', 'workspace_doc_item'),
            ('human_lock', 'workspace_doc_media'), ('human_lock', 'workspace_doc_rev_log'),
            ('human_lock', 'workspace_doc_version'), ('human_lock', 'workspace_doc_item_snap'),
            ('human_lock', 'workspace_doc_translation'),
            ('member_read', 'netvisor_settings'), ('member_read', 'netvisor_snapshots'),
            ('member_read', 'netvisor_forecast_items'), ('member_read', 'netvisor_card_cost_lines'),
            ('tax_read', 'tax_snapshots'), ('tax_read', 'tax_documents'),
            ('owner_scope', 'saved_views')) AS v (pol, tbl)
    LOOP
        SELECT pg_get_expr(p.polqual, p.polrelid) INTO qual
          FROM pg_policy p
         WHERE p.polrelid = format('public.%I', r.tbl)::regclass AND p.polname = r.pol AND NOT p.polpermissive;
        IF qual IS NULL THEN
            RAISE EXCEPTION '0414: restrictive policy %.% not found', r.tbl, r.pol;
        END IF;
        IF position('spool_workspace_counter' IN qual) = 0 THEN
            EXECUTE format('ALTER POLICY %I ON public.%I USING (current_user = %L OR (%s))',
                           r.pol, r.tbl, 'spool_workspace_counter', qual);
        END IF;
    END LOOP;
END
$$;

-- 4. the counting door, as spool_workspace_counter, then back to the
-- migrator's own role: CREATE OR REPLACE on the second run is the owner's
-- own replace, never an OWNER TO.
DO $$
DECLARE
    me    text := current_user;
    owner text := (SELECT pg_get_userbyid(relowner) FROM pg_class WHERE oid = 'public.tenants'::regclass);
BEGIN
    SET LOCAL ROLE spool_workspace_counter;
    CREATE OR REPLACE FUNCTION public.spool_workspace_table_counts(p_tenant text)
        RETURNS TABLE (schema_name text, table_name text, row_count bigint)
        LANGUAGE plpgsql VOLATILE SECURITY DEFINER
        SET search_path = pg_catalog, public, pg_temp
    AS $fn$
    DECLARE
        me    oid := (SELECT oid FROM pg_roles WHERE rolname = 'spool_workspace_counter');
        tbls  text[];
        cols  text[];
        kinds text[];
        bad   text;
        n     bigint;
        i     int;
        g     text;
        keep  text[] := ARRAY[]::text[];
    BEGIN
        IF current_setting('app.rls_scope', true) IS DISTINCT FROM 'operator' THEN
            RAISE EXCEPTION 'spool_workspace_table_counts: operator scope only' USING ERRCODE = '42501';
        END IF;
        IF p_tenant IS NULL OR length(p_tenant) NOT BETWEEN 1 AND 64 THEN
            RAISE EXCEPTION 'spool_workspace_table_counts: bad workspace id' USING ERRCODE = '22023';
        END IF;
        -- the counted set: tenant_id tables (but the journal), then the
        -- registered indirect columns (spec 203 2.2)
        SELECT array_agg(x.tbl ORDER BY x.tbl, x.col), array_agg(x.col ORDER BY x.tbl, x.col),
               array_agg(x.kind ORDER BY x.tbl, x.col)
          INTO tbls, cols, kinds
          FROM (SELECT c.relname::text AS tbl, 'tenant_id' AS col, 'eq' AS kind
                  FROM pg_class c
                 WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND NOT c.relispartition
                   AND c.relname <> 'workspace_deletion_journal'
                   AND EXISTS (SELECT 1 FROM pg_attribute a
                                WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
                UNION ALL
                SELECT v.tbl, v.col, v.kind FROM (VALUES
                    ('public_export_workspace', 'workspace_id', 'eq'),
                    ('channel_move_redirects', 'src_tenant_id', 'eq'), ('channel_move_redirects', 'dst_tenant_id', 'eq'),
                    ('cost_allocations', 'workspace_id', 'eq'), ('cost_splits', 'workspace_id', 'eq'),
                    ('cost_view_rules', 'workspace_id', 'eq'),
                    ('fleet_token_burn_events', 'work_tenant', 'eq'), ('fleet_token_burn_daily', 'work_tenant', 'eq'),
                    ('human_pending_emails', 'added_in', 'eq'),
                    ('scheduled_tasks', 'instance_tenants', 'any'),
                    ('issue_discussions', 'origin_tenant', 'eq'),
                    ('release_notes', 'issue_tenant', 'eq')) AS v (tbl, col, kind)) x;
        -- a registered column that is gone is a schema change to classify
        SELECT u.tbl || '.' || u.col INTO bad FROM unnest(tbls, cols) AS u (tbl, col)
         WHERE NOT EXISTS (SELECT 1 FROM pg_attribute a
                            WHERE a.attrelid = to_regclass('public.' || quote_ident(u.tbl))
                              AND a.attname = u.col AND NOT a.attisdropped)
         LIMIT 1;
        IF bad IS NOT NULL THEN
            RAISE EXCEPTION 'spool_workspace_table_counts: registered column % is missing', bad;
        END IF;
        -- fail closed: a policy set that could hide rows from this role
        SELECT c.relname || ' (no permissive policy spool_workspace_counter passes)' INTO bad
          FROM pg_class c
         WHERE c.oid IN (SELECT ('public.' || quote_ident(u.tbl))::regclass FROM unnest(tbls) AS u (tbl))
           AND c.relrowsecurity
           AND NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid AND p.polpermissive
                            AND p.polcmd IN ('r', '*') AND (me = ANY (p.polroles) OR 0::oid = ANY (p.polroles))
                            AND pg_get_expr(p.polqual, p.polrelid) IN ('true', '(current_setting(''app.rls_scope''::text, true) = ''operator''::text)'))
         LIMIT 1;
        IF bad IS NULL THEN
            SELECT c.relname || '.' || p.polname || ' (restrictive, does not name spool_workspace_counter)' INTO bad
              FROM pg_class c JOIN pg_policy p ON p.polrelid = c.oid
             WHERE c.oid IN (SELECT ('public.' || quote_ident(u.tbl))::regclass FROM unnest(tbls) AS u (tbl))
               AND c.relrowsecurity AND NOT p.polpermissive AND p.polcmd IN ('r', '*')
               AND (me = ANY (p.polroles) OR 0::oid = ANY (p.polroles))
               AND p.polname NOT IN ('channel_scope', 'member_scope', 'agent_scope')
               AND position('spool_workspace_counter' IN coalesce(pg_get_expr(p.polqual, p.polrelid), '')) = 0
             LIMIT 1;
        END IF;
        IF bad IS NOT NULL THEN
            RAISE EXCEPTION 'spool_workspace_table_counts: % would hide rows; add it in a new rdb migration', bad;
        END IF;
        -- the GUC-scoped restrictive policies pass on an empty GUC: clear
        -- them for the counts, then put the caller's values back
        FOREACH g IN ARRAY ARRAY['app.channel_scope', 'app.member_id', 'app.agent_id'] LOOP
            keep := keep || coalesce(current_setting(g, true), '');
            PERFORM set_config(g, '', true);
        END LOOP;
        FOR i IN 1 .. coalesce(array_length(tbls, 1), 0) LOOP
            IF kinds[i] = 'any' THEN
                EXECUTE format('SELECT count(*) FROM public.%I WHERE $1 = ANY (%I)', tbls[i], cols[i]) INTO n USING p_tenant;
            ELSE
                EXECUTE format('SELECT count(*) FROM public.%I WHERE %I = $1', tbls[i], cols[i]) INTO n USING p_tenant;
            END IF;
            schema_name := 'public';
            table_name  := CASE WHEN cols[i] = 'tenant_id' THEN tbls[i] ELSE tbls[i] || '.' || cols[i] END;
            row_count   := n;
            RETURN NEXT;
        END LOOP;
        PERFORM set_config('app.channel_scope', keep[1], true);
        PERFORM set_config('app.member_id', keep[2], true);
        PERFORM set_config('app.agent_id', keep[3], true);
    END
    $fn$;
    REVOKE ALL ON FUNCTION public.spool_workspace_table_counts(text) FROM PUBLIC;
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.spool_workspace_table_counts(text) TO %I WITH GRANT OPTION', owner);
    EXECUTE format('SET LOCAL ROLE %I', me);
END
$$;

-- 6. demo_post_audit: the workspace delete door, beside rdb 0251's two.
CREATE OR REPLACE FUNCTION demo_post_audit_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' AND (current_setting('app.demo_audit_purge', true) = 'on'
        OR (current_setting('app.channel_move', true) = 'on' AND current_setting('app.rls_scope', true) = 'operator')
        OR (current_setting('app.workspace_delete', true) = 'on' AND current_setting('app.rls_scope', true) = 'operator')) THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'demo_post_audit is append-only: % refused (only do_spl_demo_audit_purge, a channel move or a workspace delete deletes)', TG_OP;
END $$;

-- 7. operator_audit: the workspace delete's own action.
ALTER TABLE operator_audit DROP CONSTRAINT IF EXISTS operator_audit_action_check;
ALTER TABLE operator_audit ADD CONSTRAINT operator_audit_action_check
    CHECK (action IN ('list', 'read', 'create', 'update', 'suspend', 'resume', 'archive',
                      'set_agent_caps', 'delete_agent_cap', 'mint_join_token',
                      'cancel_workspace', 'purge_workspace', 'delete_workspace'));
