-- unstuck-the-queue/open.sql: the start both shift actions share (run.sql,
-- triage.sql): the transaction, the backups, the open issues, the ledger's
-- limit of 3 open runs and the role seats. Reads the psql variables expect,
-- bk_tp, bk_is, bk_fa and ledger_keys (run.sql's header).
\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL app.rls_scope = 'operator';
SELECT set_config('u.expect', :'expect', true) \g /dev/null

-- The backups first (DRY_RUN=0 only, /dev/null otherwise).
\o :bk_tp
COPY (SELECT tenant_id, task_id, priority, set_by, set_at FROM topic_priorities ORDER BY 1, 2) TO STDOUT CSV HEADER;
\o :bk_is
COPY (SELECT tenant_id, number, priority, priority_set_at, updated_by, updated_at FROM issues ORDER BY 1, 2) TO STDOUT CSV HEADER;
\o :bk_fa
COPY (SELECT tenant_id, fleet, ask_id, priority, priority_by, priority_at, queue_rank, rank_by, rank_at
        FROM fleet_asks ORDER BY 1, 2, 3) TO STDOUT CSV HEADER;
\o

-- The operator workspace holds the fleet's queue and lane issues.
CREATE TEMP TABLE u_op ON COMMIT DROP AS
SELECT tenant_id FROM tenants WHERE is_operator;
DO $$ BEGIN
  IF (SELECT count(*) FROM u_op) <> 1 THEN
    RAISE EXCEPTION 'unstuck: no single operator workspace (tenants.is_operator): refused';
  END IF;
END $$;

-- An issue is open: not done or diss, not deleted, archived, completed or canceled.
CREATE TEMP TABLE u_open ON COMMIT DROP AS
SELECT i.tenant_id, i.number, i.priority, coalesce(c.prefix, 'SPL') AS prefix, i.title
  FROM issues i LEFT JOIN issue_counters c USING (tenant_id)
 WHERE i.status NOT IN ('done', 'diss') AND i.deleted_at IS NULL AND i.archived_at IS NULL
   AND i.completed_at IS NULL AND i.canceled_at IS NULL;

-- The ledger's runs whose key is no longer open close; a triage run's key is
-- its keep list (+SPL-1+SPL-2), open while one of them is.
SELECT 'LEDGER_DONE', k FROM unnest(string_to_array(:'ledger_keys', ',')) k
 WHERE k <> '' AND NOT EXISTS (SELECT 1 FROM u_open o JOIN u_op p USING (tenant_id) WHERE o.prefix || '-' || o.number = ANY (string_to_array(k, '+')));
-- At most 3 runs stacked: a 4th would squash every priority into 5.
SELECT set_config('u.still', coalesce((SELECT string_agg(k, ', ' ORDER BY n) FROM unnest(string_to_array(:'ledger_keys', ',')) WITH ORDINALITY AS l (k, n)
        WHERE k <> '' AND EXISTS (SELECT 1 FROM u_open o JOIN u_op p USING (tenant_id) WHERE o.prefix || '-' || o.number = ANY (string_to_array(k, '+')))), ''),
       true) \g /dev/null
DO $$ BEGIN
  IF cardinality(string_to_array(nullif(current_setting('u.still'), ''), ', ')) >= 3 THEN
    RAISE EXCEPTION 'unstuck: 3 unstuck runs are open (their issues: %), the limit: a 4th would squash every priority into 5: refused, nothing changed. Land one of them, or undo the newest',
      current_setting('u.still');
  END IF;
END $$;

-- Role seats (001-003, any vendor letter, or the legacy CLE-00n) are never
-- written for their own sake: the hub ranks a role seat 1 (lanePrio).
CREATE TEMP TABLE u_role_issue ON COMMIT DROP AS
SELECT DISTINCT tenant_id, issue_number AS number FROM fleet_lanes
 WHERE state <> 'done' AND issue_number IS NOT NULL AND agent_id ~ '^([acgmoqu]-00[1-3]|CLE-00[1-3])$';
CREATE TEMP TABLE u_role_topic ON COMMIT DROP AS
SELECT DISTINCT l.tenant_id, l.topic_task AS task_id FROM fleet_lanes l
 WHERE l.state <> 'done' AND l.topic_task IS NOT NULL AND l.agent_id ~ '^([acgmoqu]-00[1-3]|CLE-00[1-3])$'
   AND NOT EXISTS (SELECT 1 FROM fleet_lanes o WHERE o.tenant_id = l.tenant_id AND o.topic_task = l.topic_task
                     AND o.state <> 'done' AND o.agent_id !~ '^([acgmoqu]-00[1-3]|CLE-00[1-3])$');
