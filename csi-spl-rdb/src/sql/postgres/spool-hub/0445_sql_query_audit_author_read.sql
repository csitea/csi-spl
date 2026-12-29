-- 0445_sql_query_audit_author_read.sql - in the SQL tab's query log every
-- human reads only their own queries (owner HUM-10, csitea topic d60edc91,
-- msg 1addb33c, answer to form e59d88fe: "Everyone sees only their own
-- queries in the log, enforced by person as for the bank transactions; no
-- guessing from the text"; spec 143 section 3.5, SPL-9928). Forward-only.
--
-- author_read is RESTRICTIVE and FOR SELECT only, in the NULLIF shape of
-- 0443's owner_scope: a row is read only when human_id = app.human_id. No
-- human set reads 0 rows. The WRITE is unchanged: AuditReportingSQL inserts
-- in the workspace scope alone (no RETURNING), so an older hub that sets no
-- app.human_id still writes every audit row while this migration is live.
--
-- Who still reads all rows: the operator scope (app.rls_scope = 'operator')
-- keeps its read, for backups (pg_dump), the channel move (rdb 0251) and the
-- workspace delete. The SQL tab clears app.rls_scope and refuses set_config,
-- SET and RESET in the admin's text, so it never reaches that term.
-- The workspace delete's counting door (rdb 0414) runs as
-- spool_workspace_counter and refuses a restrictive read policy that does
-- not name that role, so the policy names it first, in 0414's shape
-- (current_user = 'spool_workspace_counter' OR (<predicate>)). The tenant
-- cascade delete is a referential action and is not filtered by RLS.
--
-- Live-data safety: one CREATE POLICY, no row read or written; it takes an
-- ACCESS EXCLUSIVE lock on sql_query_audit until COMMIT, hence lock_timeout.
-- DEPLOY ORDER: none. An older hub's tab closes the table (its catalogue
-- read refuses a policy naming app.human_id) until the new hub is live.

SET LOCAL lock_timeout = '5s';

DROP POLICY IF EXISTS author_read ON sql_query_audit;
CREATE POLICY author_read ON sql_query_audit AS RESTRICTIVE FOR SELECT
    USING (current_user = 'spool_workspace_counter'
        OR (current_setting('app.rls_scope', true) = 'operator'
            OR human_id = NULLIF(current_setting('app.human_id', true), '')));
