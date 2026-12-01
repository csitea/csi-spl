-- 0339_pg_stat_statements.sql - per-statement timings for the hub's DB
-- (spec 027, in-memory KV panel 2026-11-30 R2, SPL-6999). Forward-only,
-- idempotent (a second apply changes nothing).
--
-- Owner HUM-10 (t1 aa2d17f9, 2026-12-01, msg 8dfa8485, poll 7520dced):
-- "A - Yes, dev then prd". R6 (the query and index work) reads it.
--
-- Measured read-only on dev and prd 2026-12-01 (do_spl_db_query, as the hub
-- runtime login): pg_stat_statements 1.10 is available and not installed;
-- its postmaster setting pg_stat_statements.max is registered (5000,
-- source default), so the library is already preloaded by the server and
-- NO database flag and NO instance restart is needed: the extension's
-- objects are all that is missing. The instance carries no database flags
-- (gcloud sql instances describe, settings.databaseFlags empty).
--
-- pg_stat_statements is NOT a trusted extension: only a superuser, or the
-- managed server's admin role that the migration login belongs to, may
-- create it. Every throwaway Postgres of the tests (hub-pg, the backup
-- drill, the OSS standalone) migrates as a plain owner, so the file creates
-- the extension only when the server has it AND the login may; on a plain
-- owner it says so (NOTICE) and changes nothing. Only insufficient_privilege
-- is caught: any other error still fails the migration.
--
-- Reading it: the view is granted to PUBLIC, so the runtime login counts
-- every row; the text of another login's statements reads as
-- <insufficient privilege> without pg_read_all_stats. Its reset function
-- stays revoked from PUBLIC. Catalog-only, no table lock, no personal data
-- (the server normalises the literals out of the statement text).
-- Test: csi-spl-rdb/src/bash/tests/pg-stat-statements.tst.sh.

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_stat_statements') THEN
    RAISE NOTICE 'pg_stat_statements is not available on this server; not created';
    RETURN;
  END IF;
  CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'pg_stat_statements not created: % (needs a superuser or the managed admin role)', SQLERRM;
END
$$;
