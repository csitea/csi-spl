-- runtime-grants.sql - DML-only privileges for the hub's RUNTIME login
-- (017 T029 / FR-SEC-014). NOT a migration (outside spool-hub/). psql runs it
-- AS THE SCHEMA OWNER after every `spool migrate`, with
--   :runtime_role  the runtime login (cnf hub.db_user)
-- Idempotent: re-running changes nothing.
--
-- The runtime login owns nothing, so it cannot ALTER TABLE ... NO FORCE ROW
-- LEVEL SECURITY, DROP POLICY or DROP a table. It reads and writes rows,
-- still bound by the tenant policies. No TRUNCATE, REFERENCES or TRIGGER.
-- The default privileges cover tables, sequences and functions the owner
-- creates in later migrations, so a new table works for the hub the moment
-- it exists.

GRANT USAGE ON SCHEMA public TO :"runtime_role";

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO :"runtime_role";
-- humans_seq (nextval) and the identity column of human_keys
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO :"runtime_role";
-- the trigger functions and message_period() (PUBLIC has EXECUTE by default;
-- explicit, so a later REVOKE FROM PUBLIC cannot break the hub)
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO :"runtime_role";
-- spec 100 S1r (rdb 0143): the one door to the search index. Its owner is
-- spool_search_reader and PUBLIC has no EXECUTE, so it is named here; the
-- schema owner holds EXECUTE on it WITH GRANT OPTION (rdb 0143). The runtime
-- login is never a member of spool_search_reader.
GRANT EXECUTE ON FUNCTION public.spool_search_candidates(tsquery, int) TO :"runtime_role";
-- SPL-6180 (rdb 0307): the orphan sweep's lock-blind door, a boolean only.
-- Its owner is spool_doc_asset_reader and PUBLIC has no EXECUTE, so it is
-- named here; the runtime login is never a member of spool_doc_asset_reader.
GRANT EXECUTE ON FUNCTION public.spool_doc_asset_held(text) TO :"runtime_role";
-- SPL-8979 (rdb 0414, spec 203 row B1): the workspace delete's counting
-- door, (schema, table, count) rows only. Its owner is
-- spool_workspace_counter and PUBLIC has no EXECUTE, so it is named here; it
-- refuses unless the session is in the operator scope. The runtime login is
-- never a member of spool_workspace_counter.
GRANT EXECUTE ON FUNCTION public.spool_workspace_table_counts(text) TO :"runtime_role";
-- SPL-1832 (rdb 0197): the channel rule on messages binds the members of
-- spool_channel_scoped, never spool_search_reader; the runtime login is one,
-- by inheritance, so a visitor session still reads its one channel only.
GRANT spool_channel_scoped TO :"runtime_role" WITH INHERIT TRUE;

-- The migrator's ledger is read (do_spl_db_rls_check), never written, by the hub.
REVOKE INSERT, UPDATE, DELETE ON spool_schema_migrations FROM :"runtime_role";
-- spec 113 D-Q1 (rdb 0157): the doc revision log is append-only; a doc
-- delete still removes its entries through the FK cascade (run as the owner).
REVOKE UPDATE, DELETE ON workspace_doc_rev_log FROM :"runtime_role";
-- spec 205 V1 (rdb 0391): a snapshot is content-addressed, so it is written
-- once (INSERT ... ON CONFLICT DO NOTHING) and never changed; a version is
-- never deleted by the hub (Q1 A, keep forever): both go only with their
-- document, through the FK cascade (run as the owner). No purger role.
REVOKE UPDATE ON workspace_doc_item_snap FROM :"runtime_role";
REVOKE DELETE ON workspace_doc_version FROM :"runtime_role";

-- spec 119 7.5 (rdb 0168): the personal realm, named grants only and no
-- default privileges in `personal`, so a later realm table is invisible to
-- the hub until it is granted here by name. hours_receipts is append-only:
-- a receipt is removed only through personal.delete_my_receipts (OQ-4 A),
-- which runs as NOLOGIN spool_realm_eraser; personal.due_receipts (the
-- sweep's read, 8.1) runs as NOLOGIN spool_realm_sweeper. The runtime login
-- is a member of neither, and spool_search_reader gets no USAGE here.
GRANT USAGE ON SCHEMA personal TO :"runtime_role";
GRANT SELECT, INSERT, UPDATE, DELETE ON personal.profile, personal.settings TO :"runtime_role";
GRANT SELECT, INSERT ON personal.hours_receipts TO :"runtime_role";
GRANT SELECT, INSERT, UPDATE ON personal.receipt_due TO :"runtime_role";
REVOKE UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON personal.hours_receipts FROM :"runtime_role";
REVOKE DELETE, TRUNCATE, REFERENCES, TRIGGER ON personal.receipt_due FROM :"runtime_role";
GRANT EXECUTE ON FUNCTION personal.delete_my_receipts(text), personal.due_receipts(timestamptz) TO :"runtime_role";
-- spec 155 4 (rdb 0225): the Notes tables, a person's own to change and delete.
GRANT SELECT, INSERT, UPDATE, DELETE ON personal.notes, personal.note_items, personal.note_links TO :"runtime_role";
-- spec 154 (rdb 0226): the person's contacts, read and written in the
-- person's own scope; the 30-day purge of soft-deleted rows runs through
-- personal.purge_deleted_contacts, owned by NOLOGIN
-- spool_realm_contacts_purger, of which the runtime login is no member.
GRANT SELECT, INSERT, UPDATE, DELETE ON personal.contacts TO :"runtime_role";
GRANT EXECUTE ON FUNCTION personal.purge_deleted_contacts(timestamptz) TO :"runtime_role";
-- spec 154 v1.3 (rdb 0265): a contact's picture, the person's own to read,
-- replace and delete; the purge door's DELETE of a contact cascades to it.
GRANT SELECT, INSERT, UPDATE, DELETE ON personal.contact_photos TO :"runtime_role";
-- spec 203 row B3 (rdb 0430): the workspace delete's two realm doors, counts
-- and the cleanup of what names the deleted workspace. Owned by NOLOGIN
-- spool_realm_workspace_eraser, of which the runtime login is no member;
-- both refuse outside the operator scope.
GRANT EXECUTE ON FUNCTION personal.workspace_ref_counts(text), personal.erase_workspace_refs(text) TO :"runtime_role";

ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO :"runtime_role";
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO :"runtime_role";
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO :"runtime_role";

-- SPL-984 (spec 029 D3): ceilings for the runtime login, so one stuck
-- statement or an abandoned transaction cannot hold a connection, a lock or
-- the vacuum horizon forever (both were 0 = unlimited). Measured 2026-09-26
-- (Query Insights, 7 d, prd): the hub's longest statement took 2.6 s. A
-- session that needs longer sets its own (the search seed and purge already
-- SET statement_timeout = 0). Applies to NEW sessions: the hub pool picks it
-- up as connections recycle. Undo: ALTER ROLE ... RESET <setting>.
ALTER ROLE :"runtime_role" SET statement_timeout = '30s';
ALTER ROLE :"runtime_role" SET idle_in_transaction_session_timeout = '60s';
