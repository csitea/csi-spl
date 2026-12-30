-- events-clear/clear.sql: delete the entries of ONE event type from one table
-- of the event log (spec 162), up to the time its fix went live, in ONE
-- transaction (do_spl_events_clear, src/bash/run/spl-events-clear.func.sh).
--
-- psql variables (quoted by psql, never spliced): tbl, level, kind, code (the
-- fingerprint of a system_events group, the code of a human_events row, else
-- ''), fixed_at, issue, env, dry (1|0), journal (the undo file).
--
-- An entry's time is the hub's clock: at, for human_events received_at. A
-- group row is one row whose at is its LAST sighting, so a group seen after
-- the fix stays whole, with the sightings from before it.
--
-- Output lines: N|to delete|later|later that began before|first|last,
-- ALSO|table|n (the same kind and level in the other hub log), and on a real
-- run WROTE|n, DELETE|n, COMMITTED.
\set VERBOSITY terse
BEGIN;
SET LOCAL app.rls_scope = 'operator';
SET LOCAL lock_timeout = '5s';
\if :dry
\else
-- No sighting may be added to a group between the backup and the delete.
LOCK TABLE :"tbl" IN SHARE ROW EXCLUSIVE MODE;
\endif
SELECT CASE WHEN :'tbl' = 'human_events' THEN 'event_id' ELSE 'id' END AS idcol \gset
CREATE TEMP TABLE ev_hit ON COMMIT DROP AS
SELECT id, j, seen, COALESCE((j->>'first_at')::timestamptz, seen) AS since, seen <= :'fixed_at'::timestamptz AS due
  FROM (SELECT e.:"idcol" AS id, to_jsonb(e) AS j FROM :"tbl" e) r,
       LATERAL (SELECT COALESCE(j->>'received_at', j->>'at')::timestamptz AS seen) s
 WHERE j->>'kind' = :'kind' AND COALESCE(j->>'level', 'error') = :'level'
   AND COALESCE(j->>'fingerprint', j->>'code', '') = :'code';
SELECT count(*) FILTER (WHERE due) AS n, count(*) FILTER (WHERE NOT due) AS later,
       count(*) FILTER (WHERE NOT due AND since <= :'fixed_at'::timestamptz) AS span,
       COALESCE(to_char(min(since) FILTER (WHERE due) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '-') AS t0,
       COALESCE(to_char(max(seen) FILTER (WHERE due) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '-') AS t1,
       NOT :'dry'::boolean AND count(*) FILTER (WHERE due) > 0 AS go
  FROM ev_hit \gset
\echo N|:n|:later|:span|:t0|:t1
SELECT 'ALSO|' || tbl || '|' || count(*) FROM (
  SELECT 'workspace_events' AS tbl, kind, level FROM workspace_events UNION ALL
  SELECT 'system_events', kind, level FROM system_events) o
 WHERE kind = :'kind' AND level = :'level' AND tbl <> :'tbl' GROUP BY tbl;
\if :go
-- The backup, BEFORE the delete: one line per row, "<table>\t<row json>".
\o :journal
SELECT '=meta' || E'\t' || jsonb_build_object('env', :'env', 'table', :'tbl', 'n', :n, 'issue', :'issue')::text;
SELECT :'tbl' || E'\t' || j::text FROM ev_hit WHERE due ORDER BY id;
\o
\set wrote `grep -c '' :'journal'`
\echo WROTE|:wrote
DELETE FROM :"tbl" WHERE :"idcol" IN (SELECT id FROM ev_hit WHERE due);
SELECT :ROW_COUNT AS del, :ROW_COUNT = :n AND :'wrote' = (:n + 1)::text AS same \gset
\echo DELETE|:del
-- The trace a delete leaves in these two logs (spec 162 section 3.1).
INSERT INTO workspace_events (tenant_id, kind, level, actor, message, origin_kind, origin_ref)
SELECT j->>'tenant_id', 'log.deleted', 'info', 'do_spl_events_clear',
       count(*) || CASE WHEN count(*) = 1 THEN ' row deleted' ELSE ' rows deleted' END, 'issue', :'issue'
  FROM ev_hit WHERE due AND :'tbl' = 'workspace_events' GROUP BY 1;
INSERT INTO system_events (kind, level, actor, message, origin_kind, origin_ref)
SELECT 'log.deleted', 'info', 'do_spl_events_clear',
       :n || CASE WHEN :n = 1 THEN ' row deleted' ELSE ' rows deleted' END, 'issue', :'issue'
 WHERE :'tbl' = 'system_events';
\if :same
COMMIT;
\echo COMMITTED
\else
ROLLBACK;
\endif
\else
ROLLBACK;
\endif
