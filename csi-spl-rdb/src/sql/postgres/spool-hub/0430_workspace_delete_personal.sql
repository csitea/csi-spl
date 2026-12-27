-- 0430_workspace_delete_personal.sql - the workspace delete's door into the
-- personal realm (spec 203 row B3, section 2.2, decision D10, SPL-9508;
-- owner HUM-10, t1 c9b7c495, msg 9d107262: "Also delete accounts whose only
-- workspace was this one"). Forward-only, additive, idempotent: the whole
-- file can run a second time and changes nothing. It deletes nothing and
-- writes no row.
--
-- An account whose only workspace is the deleted one goes with its humans
-- row, and every personal.* row of it by the FK cascade. An account that is
-- also in another workspace, or already left, keeps its realm; only what
-- names the deleted workspace goes. The operator scope reads 0 realm rows
-- (rdb 0168, OQ-1 A) and stays so: that cleanup, and the counts that prove
-- it, run through two SECURITY DEFINER doors, the realm's precedent (0168,
-- 0226):
--
--   spool_realm_workspace_eraser  NOLOGIN NOBYPASSRLS; owns both. Its one
--                      policy per table, and column grants on the workspace
--                      columns only: it can read no note text, no link
--                      label, no hours, no profile field.
--   personal.workspace_ref_counts(p_tenant)  (table_name, row_count) of the
--                      five columns that name a workspace. Counts only.
--   personal.erase_workspace_refs(p_tenant)  the cleanup, answering the same
--                      five names with the rows it changed:
--       hours_receipts, receipt_due, note_links  the rows are deleted
--       profile.primary_workspace_id             set NULL
--       notes.ask_workspace_id                   set NULL, together with
--                      added_by_agent and ask_msg_id: rdb 0288's CHECK
--                      notes_agent_ask_all_or_none holds the three all set
--                      or all NULL, and the ask was a message of the deleted
--                      workspace. The note itself stays.
--
-- Both refuse any scope but the operator's (42501); the erase also refuses
-- unless app.workspace_delete = 'on', as demo_post_audit's door (rdb 0414).
-- EXECUTE is revoked from PUBLIC; the migrator holds it WITH GRANT OPTION and
-- spool-hub-roles/runtime-grants.sql grants it to the runtime login by name.
--
-- And one policy outside the realm: public_export_workspace (rdb 0126) had a
-- SELECT policy alone, so row security made the hub's own DELETE there match
-- 0 rows without an error, and its NO ACTION key then stopped the delete of
-- the tenants row (23503). public_export_workspace_erase lets a workspace
-- delete, in the operator scope, take a row out; nothing else changes it.
--
-- DEPLOY ORDER: before a hub that calls store.EraseWorkspace (rows B3, B4).
-- No personal data, no secret.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spool_realm_workspace_eraser') THEN
        BEGIN
            CREATE ROLE spool_realm_workspace_eraser NOLOGIN NOBYPASSRLS;
        EXCEPTION WHEN duplicate_object OR unique_violation THEN
            NULL; -- created by a concurrent migrator of another database
        END;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_auth_members
                   WHERE roleid = 'spool_realm_workspace_eraser'::regrole
                     AND member = current_user::regrole
                     AND set_option AND NOT inherit_option) THEN
        BEGIN
            GRANT spool_realm_workspace_eraser TO CURRENT_USER WITH INHERIT FALSE, SET TRUE;
        EXCEPTION WHEN unique_violation THEN
            NULL; -- granted by a concurrent migrator of another database
        END;
    END IF;
END
$$;

-- USAGE + CREATE on the schema (CREATE only so the migrator, as the role,
-- can create its functions; as 0168), and only the columns they touch.
GRANT USAGE, CREATE ON SCHEMA personal TO spool_realm_workspace_eraser;
GRANT SELECT (workspace_id), DELETE ON personal.hours_receipts, personal.receipt_due, personal.note_links
    TO spool_realm_workspace_eraser;
GRANT SELECT (primary_workspace_id), UPDATE (primary_workspace_id) ON personal.profile TO spool_realm_workspace_eraser;
GRANT SELECT (ask_workspace_id), UPDATE (ask_workspace_id, added_by_agent, ask_msg_id) ON personal.notes
    TO spool_realm_workspace_eraser;

-- Permissive policies OR together; this one is TO the role alone.
DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['hours_receipts', 'receipt_due', 'note_links', 'profile', 'notes'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS realm_workspace_eraser ON personal.%I', t);
        EXECUTE format('CREATE POLICY realm_workspace_eraser ON personal.%I TO spool_realm_workspace_eraser
            USING (true) WITH CHECK (true)', t);
    END LOOP;
END
$$;

DROP POLICY IF EXISTS public_export_workspace_erase ON public_export_workspace;
CREATE POLICY public_export_workspace_erase ON public_export_workspace FOR DELETE
    USING (current_setting('app.rls_scope', true) = 'operator' AND current_setting('app.workspace_delete', true) = 'on');

-- As the owner role, then back to the migrator's own role: CREATE OR REPLACE
-- on a second run is the owner's own replace, never an OWNER TO.
DO $$
DECLARE
    me text := current_user;
BEGIN
    SET LOCAL ROLE spool_realm_workspace_eraser;
    CREATE OR REPLACE FUNCTION personal.workspace_ref_counts(p_tenant text)
        RETURNS TABLE (table_name text, row_count bigint)
        LANGUAGE plpgsql STABLE SECURITY DEFINER
        SET search_path = pg_catalog, pg_temp
    AS $fn$
    BEGIN
        IF current_setting('app.rls_scope', true) IS DISTINCT FROM 'operator' THEN
            RAISE EXCEPTION 'workspace_ref_counts: operator scope only' USING ERRCODE = '42501';
        END IF;
        IF p_tenant IS NULL OR length(p_tenant) NOT BETWEEN 1 AND 64 THEN
            RAISE EXCEPTION 'workspace_ref_counts: bad workspace id' USING ERRCODE = '22023';
        END IF;
        RETURN QUERY
            SELECT 'personal.hours_receipts', count(*) FROM personal.hours_receipts r WHERE r.workspace_id = p_tenant
            UNION ALL SELECT 'personal.receipt_due', count(*) FROM personal.receipt_due d WHERE d.workspace_id = p_tenant
            UNION ALL SELECT 'personal.note_links', count(*) FROM personal.note_links l WHERE l.workspace_id = p_tenant
            UNION ALL SELECT 'personal.profile.primary_workspace_id', count(*) FROM personal.profile p WHERE p.primary_workspace_id = p_tenant
            UNION ALL SELECT 'personal.notes.ask_workspace_id', count(*) FROM personal.notes n WHERE n.ask_workspace_id = p_tenant;
    END
    $fn$;
    REVOKE ALL ON FUNCTION personal.workspace_ref_counts(text) FROM PUBLIC;
    EXECUTE format('GRANT EXECUTE ON FUNCTION personal.workspace_ref_counts(text) TO %I WITH GRANT OPTION', me);

    CREATE OR REPLACE FUNCTION personal.erase_workspace_refs(p_tenant text)
        RETURNS TABLE (table_name text, row_count bigint)
        LANGUAGE plpgsql VOLATILE SECURITY DEFINER
        SET search_path = pg_catalog, pg_temp
    AS $fn$
    BEGIN
        IF current_setting('app.rls_scope', true) IS DISTINCT FROM 'operator'
           OR current_setting('app.workspace_delete', true) IS DISTINCT FROM 'on' THEN
            RAISE EXCEPTION 'erase_workspace_refs: a workspace delete only' USING ERRCODE = '42501';
        END IF;
        IF p_tenant IS NULL OR length(p_tenant) NOT BETWEEN 1 AND 64 THEN
            RAISE EXCEPTION 'erase_workspace_refs: bad workspace id' USING ERRCODE = '22023';
        END IF;
        DELETE FROM personal.hours_receipts r WHERE r.workspace_id = p_tenant;
        table_name := 'personal.hours_receipts'; GET DIAGNOSTICS row_count = ROW_COUNT; RETURN NEXT;
        DELETE FROM personal.receipt_due d WHERE d.workspace_id = p_tenant;
        table_name := 'personal.receipt_due'; GET DIAGNOSTICS row_count = ROW_COUNT; RETURN NEXT;
        DELETE FROM personal.note_links l WHERE l.workspace_id = p_tenant;
        table_name := 'personal.note_links'; GET DIAGNOSTICS row_count = ROW_COUNT; RETURN NEXT;
        UPDATE personal.profile p SET primary_workspace_id = NULL WHERE p.primary_workspace_id = p_tenant;
        table_name := 'personal.profile.primary_workspace_id'; GET DIAGNOSTICS row_count = ROW_COUNT; RETURN NEXT;
        UPDATE personal.notes n SET ask_workspace_id = NULL, added_by_agent = NULL, ask_msg_id = NULL
            WHERE n.ask_workspace_id = p_tenant;
        table_name := 'personal.notes.ask_workspace_id'; GET DIAGNOSTICS row_count = ROW_COUNT; RETURN NEXT;
    END
    $fn$;
    REVOKE ALL ON FUNCTION personal.erase_workspace_refs(text) FROM PUBLIC;
    EXECUTE format('GRANT EXECUTE ON FUNCTION personal.erase_workspace_refs(text) TO %I WITH GRANT OPTION', me);
    EXECUTE format('SET LOCAL ROLE %I', me);
END
$$;
