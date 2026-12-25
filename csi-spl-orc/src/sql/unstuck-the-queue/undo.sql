-- unstuck-the-queue/undo.sql: put back the priorities one run of
-- run.sql wrote, from its backup CSVs (topic_priorities, issues,
-- fleet_asks), in ONE transaction under the operator RLS scope
-- (do_spl_unstuck_the_queue_undo, SPL-8403).
--
-- Only rows that still carry the run's writer (by) are restored: a row
-- someone changed after the run keeps its newer value and is listed (KEPT).
-- A topic row the run created (not in the backup) is deleted. The issues
-- are read before the topics go back, because the rdb 0390 trigger restamps
-- the ones it moves.
--
-- A triage run (SPL-9556) also saved the issues as it left them (a_is): an
-- issue goes back when its priority is still that one, whoever edited the
-- issue since; without a_is the writer decides.
--
-- psql variables: by (the run's writer), dry (1|0), loader (a file of
-- \copy lines that fill b_tp, b_is, b_fa and a triage run's a_is from the CSVs: \copy takes no
-- psql variable).
-- Output lines (TAB separated): DONE <what> <n>, KEPT <table> <n>,
-- LEFT <table> <id> <priority now> <before the run>, ROLLED_BACK | COMMITTED.
\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL app.rls_scope = 'operator';
CREATE TEMP TABLE b_tp (tenant_id text, task_id uuid, priority smallint, set_by text, set_at timestamptz) ON COMMIT DROP;
CREATE TEMP TABLE b_is (tenant_id text, number int, priority smallint, priority_set_at timestamptz,
                        updated_by text, updated_at timestamptz) ON COMMIT DROP;
CREATE TEMP TABLE b_fa (tenant_id text, fleet text, ask_id text, priority smallint, priority_by text, priority_at timestamptz,
                        queue_rank bigint, rank_by text, rank_at timestamptz) ON COMMIT DROP;
CREATE TEMP TABLE a_is (tenant_id text, number int, priority smallint, priority_set_at timestamptz) ON COMMIT DROP;
\i :loader
DO $$ BEGIN
  IF (SELECT count(*) FROM b_tp) = 0 OR (SELECT count(*) FROM b_is) = 0 THEN
    RAISE EXCEPTION 'unstuck undo: the backup is empty: refused, nothing changed';
  END IF;
END $$;

CREATE TEMP TABLE u_is ON COMMIT DROP AS
SELECT i.tenant_id, i.number FROM issues i JOIN b_is b USING (tenant_id, number) LEFT JOIN a_is a USING (tenant_id, number)
 WHERE CASE WHEN EXISTS (SELECT 1 FROM a_is)
            THEN (i.priority, i.priority_set_at) IS NOT DISTINCT FROM (a.priority, a.priority_set_at)
                 AND (a.priority, a.priority_set_at) IS DISTINCT FROM (b.priority, b.priority_set_at)
            ELSE i.updated_by = left(:'by', 64) END;
CREATE TEMP TABLE u_left ON COMMIT DROP AS
SELECT 'issue' AS what, coalesce(c.prefix, 'SPL') || '-' || i.number AS id, i.priority AS now, b.priority AS was
  FROM issues i JOIN b_is b USING (tenant_id, number) JOIN a_is a USING (tenant_id, number) LEFT JOIN issue_counters c USING (tenant_id)
 WHERE (i.priority, i.priority_set_at) IS DISTINCT FROM (a.priority, a.priority_set_at)
   AND (a.priority, a.priority_set_at) IS DISTINCT FROM (b.priority, b.priority_set_at);

WITH w AS (
  DELETE FROM topic_priorities t WHERE t.set_by = left(:'by', 64)
     AND NOT EXISTS (SELECT 1 FROM b_tp b WHERE b.tenant_id = t.tenant_id AND b.task_id = t.task_id)
  RETURNING 1)
SELECT 'DONE', 'topics the run created, deleted', count(*) FROM w;
WITH w AS (
  UPDATE topic_priorities t SET priority = b.priority, set_by = b.set_by, set_at = b.set_at
    FROM b_tp b WHERE t.tenant_id = b.tenant_id AND t.task_id = b.task_id AND t.set_by = left(:'by', 64)
  RETURNING 1)
SELECT 'DONE', 'topics restored', count(*) FROM w;
WITH w AS (
  UPDATE issues i SET priority = b.priority, priority_set_at = b.priority_set_at,
         updated_by = CASE WHEN i.updated_by = left(:'by', 64) THEN b.updated_by ELSE i.updated_by END, updated_at = now()
    FROM b_is b, u_is u
   WHERE i.tenant_id = b.tenant_id AND i.number = b.number AND u.tenant_id = b.tenant_id AND u.number = b.number
  RETURNING 1)
SELECT 'DONE', 'issues restored', count(*) FROM w;
WITH w AS (
  UPDATE fleet_asks f SET priority = b.priority, priority_by = b.priority_by, priority_at = b.priority_at,
         queue_rank = b.queue_rank, rank_by = b.rank_by, rank_at = b.rank_at
    FROM b_fa b
   WHERE f.tenant_id = b.tenant_id AND f.fleet = b.fleet AND f.ask_id = b.ask_id AND f.priority_by = left(:'by', 64)
  RETURNING 1)
SELECT 'DONE', 'queue rows restored', count(*) FROM w;

SELECT 'KEPT', 'topics changed since the run', count(*) FROM topic_priorities t JOIN b_tp b USING (tenant_id, task_id)
 WHERE t.set_by <> left(:'by', 64) AND (t.priority, t.set_at) IS DISTINCT FROM (b.priority, b.set_at);
SELECT 'KEPT', 'queue rows changed since the run', count(*) FROM fleet_asks f JOIN b_fa b USING (tenant_id, fleet, ask_id)
 WHERE coalesce(f.priority_by, '') <> left(:'by', 64) AND f.priority IS DISTINCT FROM b.priority;
SELECT 'LEFT', what, id, now, was FROM u_left
UNION ALL
SELECT 'LEFT', 'topic', t.task_id::text, t.priority, b.priority FROM topic_priorities t JOIN b_tp b USING (tenant_id, task_id)
 WHERE t.set_by <> left(:'by', 64) AND (t.priority, t.set_at) IS DISTINCT FROM (b.priority, b.set_at)
UNION ALL
SELECT 'LEFT', 'queue row', f.ask_id::text, f.priority, b.priority FROM fleet_asks f JOIN b_fa b USING (tenant_id, fleet, ask_id)
 WHERE coalesce(f.priority_by, '') <> left(:'by', 64) AND f.priority IS DISTINCT FROM b.priority
ORDER BY 2, 3;

\if :dry
ROLLBACK;
\echo ROLLED_BACK
\else
COMMIT;
\echo COMMITTED
\endif
