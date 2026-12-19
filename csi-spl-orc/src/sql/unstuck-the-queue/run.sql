-- unstuck-the-queue/run.sql: the steps A (rows), B (shift) and C (pin) of
-- do_spl_unstuck_the_queue, in ONE transaction under the operator RLS scope
-- (SPL-8403). Committed only when dry = 0 and every guard holds; dry = 1
-- runs the same writes and rolls them back, so its counts are exact.
--
-- psql variables:
--   prefix, num   the issue that must go first (UNSTUCK_ISSUE = <prefix>-<num>)
--   by            the writer on every row: "<owner msg uuid> unstuck-the-queue"
--   dry           1 | 0
--   expect        '' (dry) or the dry run's counts "a,own,topics,open,pin"
--   bk_tp, bk_is, bk_fa   backup CSVs (topic_priorities, issues, fleet_asks),
--                 written BEFORE any write; /dev/null on a dry run
--   ledger_keys   the keys of the env's open runs, comma separated, or ''
--
-- Output lines (TAB separated):
--   LEDGER_DONE <key>              a ledger run whose key is no longer open
--   KEY <tenant> <key> <prio> <title>
--   AROW <ask_id> <placement> <reason>     step A: priority 1 that cannot start
--   KEYROW <ask_id> <placement> <hold>     the key's waiting queue rows
--   PIN <tenant> <topic> <prio after the shift, or unset>   step C
--   CONFLICT <what> <tenant> <id> <topic>  refused: it would be priority 1 too
--   PLAN <a>,<own>,<topics>,<open>,<pin>   the counts (the guard's input)
--   DONE <step> <n>                rows written per step
--   P1LEFT <what> <id>             refused: another priority 1 after the run
--   AFTER <table> <prio> <n>       the counts by priority after the run
--   TELL <tenant> <agent> <box> <issue key> <old> <new> <role 0|1>
--   ROLLED_BACK | COMMITTED
\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL app.rls_scope = 'operator';
SELECT set_config('u.key', :'prefix' || '-' || :'num', true), set_config('u.expect', :'expect', true) \g /dev/null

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

-- The ledger's runs whose key is no longer open close.
SELECT 'LEDGER_DONE', k FROM unnest(string_to_array(:'ledger_keys', ',')) k
 WHERE k <> '' AND NOT EXISTS (SELECT 1 FROM u_open o JOIN u_op p USING (tenant_id) WHERE o.prefix || '-' || o.number = k);
-- At most 3 runs stacked: a 4th would squash every priority into 5.
SELECT set_config('u.still', coalesce((SELECT string_agg(k, ', ' ORDER BY n) FROM unnest(string_to_array(:'ledger_keys', ',')) WITH ORDINALITY AS l (k, n)
        WHERE k <> '' AND EXISTS (SELECT 1 FROM u_open o JOIN u_op p USING (tenant_id) WHERE o.prefix || '-' || o.number = k)), ''),
       true) \g /dev/null
DO $$ BEGIN
  IF cardinality(string_to_array(nullif(current_setting('u.still'), ''), ', ')) >= 3 THEN
    RAISE EXCEPTION 'unstuck: 3 unstuck runs are open (their issues: %), the limit: a 4th would squash every priority into 5: refused, nothing changed. Land one of them, or undo the newest',
      current_setting('u.still');
  END IF;
END $$;

CREATE TEMP TABLE u_key ON COMMIT DROP AS
SELECT o.tenant_id, o.number, o.priority, o.title FROM u_open o JOIN u_op p USING (tenant_id)
 WHERE o.prefix = :'prefix' AND o.number = :'num'::int;
DO $$ BEGIN
  IF (SELECT count(*) FROM u_key) <> 1 THEN
    RAISE EXCEPTION 'unstuck: % is no open issue of the operator workspace (unknown, done, diss, deleted or archived): refused',
      current_setting('u.key');
  END IF;
END $$;
SELECT 'KEY', tenant_id, current_setting('u.key'), priority, title FROM u_key;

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

-- Every waiting queue row of the operator workspace and its effective
-- priority as the hub reads it (store askFillPriorities): own and
-- discussion both set, the newer write wins, own on a tie; one set, that
-- one; neither, 3.
CREATE TEMP TABLE u_ask ON COMMIT DROP AS
SELECT a.tenant_id, a.ask_id, a.state, a.placement, a.issue_key, a.discussion, a.topic,
       coalesce(a.hold_reason, '') AS hold,
       CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN a.priority
            WHEN tp.priority IS NOT NULL THEN tp.priority ELSE 3 END AS eff,
       CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN 'own'
            WHEN tp.priority IS NOT NULL THEN 'discussion' ELSE 'default' END AS src
  FROM fleet_asks a JOIN u_op p USING (tenant_id)
  LEFT JOIN topic_priorities tp ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion
 WHERE a.state IN ('open', 'acked', 'queued', 'paused');

-- Step A: a queued priority-1 row of another issue that cannot start, by
-- the reason the placer last gave the hub (hold_reason: its After: line,
-- its paused discussion) or by having no brief to start (no placement).
CREATE TEMP TABLE u_a ON COMMIT DROP AS
SELECT ask_id, placement,
       CASE WHEN coalesce(placement, '') = '' THEN 'no placement: no brief to start'
            WHEN hold ~ 'held: waiting on ' THEN 'After: not landed (' || substring(hold FROM 'held: waiting on [^;:]*') || ')'
            ELSE 'discussion paused (' || left(hold, 80) || ')' END AS reason
  FROM u_ask
 WHERE state = 'queued' AND eff = 1 AND issue_key <> current_setting('u.key')
   AND (coalesce(placement, '') = '' OR hold ~ 'held: waiting on ' OR hold ~ '^topic [0-9a-f]+ paused by ');
SELECT 'AROW', ask_id, coalesce(nullif(placement, ''), '-'), reason FROM u_a ORDER BY ask_id;

CREATE TEMP TABLE u_keyrow ON COMMIT DROP AS
SELECT ask_id, placement, hold FROM u_ask WHERE issue_key = current_setting('u.key');
SELECT 'KEYROW', ask_id, coalesce(nullif(placement, ''), '-'), coalesce(nullif(hold, ''), '-') FROM u_keyrow ORDER BY ask_id;

-- Step B, the asks: a row whose OWN priority ranks it moves n+1 like a
-- discussion does (5 stays 5); a row ranked by its discussion follows the
-- topic shift below.
CREATE TEMP TABLE u_own ON COMMIT DROP AS
SELECT ask_id FROM u_ask
 WHERE src = 'own' AND eff BETWEEN 1 AND 4
   AND ask_id NOT IN (SELECT ask_id FROM u_a) AND ask_id NOT IN (SELECT ask_id FROM u_keyrow);

-- Step B, the topics: every set topic below 5 that is not archived (a
-- messages row archived on msg_id = task or task_id = task, as
-- store/topic_archive_postgres.go) and is not only a role seat's.
CREATE TEMP TABLE u_topic ON COMMIT DROP AS
SELECT t.tenant_id, t.task_id FROM topic_priorities t
 WHERE t.priority < 5
   AND NOT EXISTS (SELECT 1 FROM messages z WHERE z.tenant_id = t.tenant_id AND z.archived_at IS NOT NULL
                     AND (z.msg_id = t.task_id OR z.task_id = t.task_id))
   AND NOT EXISTS (SELECT 1 FROM u_role_topic r WHERE r.tenant_id = t.tenant_id AND r.task_id = t.task_id);

-- Step B, the issues: open, 1..4, not the key, not a role seat's.
CREATE TEMP TABLE u_issue ON COMMIT DROP AS
SELECT o.tenant_id, o.number, o.priority FROM u_open o
 WHERE o.priority BETWEEN 1 AND 4
   AND (o.tenant_id, o.number) NOT IN (SELECT tenant_id, number FROM u_key)
   AND (o.tenant_id, o.number) NOT IN (SELECT tenant_id, number FROM u_role_issue);

-- Step C: the topics the key links (its issue_discussions, the workspace's
-- default discussion and foreign links left out, as the hub's spread). A
-- topic is written in the workspace that holds it (hub topicHome): another
-- live workspace whose messages carry it, else the operator's.
CREATE TEMP TABLE u_pin ON COMMIT DROP AS
SELECT coalesce((SELECT m.tenant_id FROM messages m JOIN tenants w ON w.tenant_id = m.tenant_id
                  WHERE w.archived_at IS NULL AND m.tenant_id <> k.tenant_id
                    AND (m.task_id = d.task_id OR m.msg_id = d.task_id)
                  ORDER BY m.tenant_id LIMIT 1), k.tenant_id) AS tenant_id,
       d.task_id
  FROM u_key k JOIN issue_discussions d ON d.tenant_id = k.tenant_id AND d.number = k.number
 WHERE d.origin_tenant IS NULL AND d.task_id <> issue_discussion_default(k.tenant_id);
SELECT 'PIN', p.tenant_id, p.task_id,
       coalesce((SELECT (CASE WHEN EXISTS (SELECT 1 FROM u_topic u WHERE u.tenant_id = t.tenant_id AND u.task_id = t.task_id)
                              THEN t.priority + 1 ELSE t.priority END)::text
                   FROM topic_priorities t WHERE t.tenant_id = p.tenant_id AND t.task_id = p.task_id), 'unset')
  FROM u_pin p ORDER BY 2, 3;

-- What a pinned topic would also raise to 1 (refused, named): another open
-- issue linking it, the issue of an open lane on it, a waiting queue row
-- ranked by it (its discussion, or a dispatch-<topic8> row the rdb 0390
-- trigger links). Role seats aside: they rank 1 anyway.
CREATE TEMP TABLE u_conflict ON COMMIT DROP AS
SELECT 'issue' AS what, o.tenant_id, o.prefix || '-' || o.number AS id, p.task_id
  FROM u_pin p JOIN issue_discussions d ON d.task_id = p.task_id AND d.origin_tenant IS NULL
  JOIN u_open o ON o.tenant_id = d.tenant_id AND o.number = d.number
 WHERE d.task_id <> issue_discussion_default(d.tenant_id)
   AND (o.tenant_id, o.number) NOT IN (SELECT tenant_id, number FROM u_key)
   AND (o.tenant_id, o.number) NOT IN (SELECT tenant_id, number FROM u_role_issue)
UNION
SELECT 'lane', l.tenant_id, l.agent_id || ' ' || l.issue_key, p.task_id
  FROM u_pin p JOIN fleet_lanes l ON l.tenant_id = p.tenant_id AND l.topic_task = p.task_id
 WHERE l.state <> 'done' AND l.issue_key <> current_setting('u.key')
   AND l.agent_id !~ '^([acgmoqu]-00[1-3]|CLE-00[1-3])$'
UNION
SELECT 'queue row', a.tenant_id, a.ask_id || ' ' || coalesce(nullif(a.issue_key, ''), '-'), p.task_id
  FROM u_pin p JOIN u_ask a ON a.tenant_id = p.tenant_id
   AND (a.discussion = p.task_id OR (a.discussion IS NULL AND a.topic = 'dispatch-' || left(p.task_id::text, 8)))
 WHERE a.issue_key <> current_setting('u.key') AND a.src <> 'own'
   AND a.ask_id NOT IN (SELECT ask_id FROM u_a);
SELECT 'CONFLICT', what, tenant_id, id, task_id FROM u_conflict ORDER BY 1, 2, 3, 4;

-- An own-ranked row at 5 whose discussion this run writes (shift or pin)
-- keeps its own 5: restamped now, so its own write stays the newer (R7 c-366
-- W1: else the discussion's new set_at won and a parked 5 jumped to 3).
CREATE TEMP TABLE u_stamp ON COMMIT DROP AS
SELECT a.ask_id FROM u_ask a
 WHERE a.src = 'own' AND a.eff = 5
   AND a.ask_id NOT IN (SELECT ask_id FROM u_a) AND a.ask_id NOT IN (SELECT ask_id FROM u_keyrow)
   AND EXISTS (SELECT 1 FROM (SELECT tenant_id, task_id FROM u_topic UNION SELECT tenant_id, task_id FROM u_pin) t
                WHERE t.tenant_id = a.tenant_id AND t.task_id = a.discussion);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM u_conflict) THEN
    RAISE EXCEPTION 'unstuck: pinning % to 1 would raise its topics and put the CONFLICT rows above at 1 too: refused, nothing changed',
      current_setting('u.key');
  END IF;
END $$;

-- The plan, then the count guard: DRY_RUN=0 needs the dry run's counts.
SELECT set_config('u.plan', (SELECT count(*) FROM u_a) || ',' || (SELECT count(*) FROM u_own) || ','
       || (SELECT count(*) FROM u_topic) || ',' || (SELECT count(*) FROM u_issue) || ',' || (SELECT count(*) FROM u_pin), true) \g /dev/null
SELECT 'PLAN', current_setting('u.plan');
DO $$ BEGIN
  IF current_setting('u.expect') <> '' AND current_setting('u.expect') <> current_setting('u.plan') THEN
    RAISE EXCEPTION 'unstuck: count mismatch: the dry run planned % (a,own,topics,open,pin), now %: refused, nothing changed; run the dry run again and read it',
      current_setting('u.expect'), current_setting('u.plan');
  END IF;
END $$;

-- The writes. Step A.
WITH w AS (
  UPDATE fleet_asks f SET priority = 2, priority_by = left(:'by', 64), priority_at = now(),
         queue_rank = NULL, rank_by = NULL, rank_at = NULL
    FROM u_op p WHERE f.tenant_id = p.tenant_id AND f.state = 'queued' AND f.ask_id IN (SELECT ask_id FROM u_a)
  RETURNING 1)
SELECT 'DONE', 'rows', count(*) FROM w;
-- Step B: the own-ranked asks, then the topics (the rdb 0390 trigger moves
-- their linked issues), then every open issue the trigger did not move, +1
-- once (no double shift). 5 stays 5; priority 0 (none) stays 0.
WITH w AS (
  UPDATE fleet_asks f SET priority = f.priority + 1, priority_by = left(:'by', 64), priority_at = now(),
         queue_rank = NULL, rank_by = NULL, rank_at = NULL
    FROM u_op p WHERE f.tenant_id = p.tenant_id AND f.ask_id IN (SELECT ask_id FROM u_own)
  RETURNING 1)
SELECT 'DONE', 'own', count(*) FROM w;
WITH w AS (
  UPDATE fleet_asks f SET priority_by = left(:'by', 64), priority_at = now()
    FROM u_op p WHERE f.tenant_id = p.tenant_id AND f.ask_id IN (SELECT ask_id FROM u_stamp)
  RETURNING 1)
SELECT 'DONE', 'own 5 restamped', count(*) FROM w;
WITH w AS (
  UPDATE topic_priorities t SET priority = t.priority + 1, set_by = left(:'by', 64), set_at = now()
    FROM u_topic u WHERE t.tenant_id = u.tenant_id AND t.task_id = u.task_id
  RETURNING 1)
SELECT 'DONE', 'topics', count(*) FROM w;
CREATE TEMP TABLE u_moved ON COMMIT DROP AS
SELECT i.tenant_id, i.number FROM issues i JOIN u_issue o USING (tenant_id, number) WHERE i.priority <> o.priority;
SELECT 'DONE', 'issues moved by the topic trigger', count(*) FROM u_moved;
WITH w AS (
  UPDATE issues i SET priority = o.priority + 1, updated_by = left(:'by', 64), updated_at = now(),
         priority_set_at = CASE WHEN i.priority_set_at IS NULL THEN NULL ELSE now() END
    FROM u_issue o
   WHERE i.tenant_id = o.tenant_id AND i.number = o.number AND i.priority = o.priority
     AND (o.tenant_id, o.number) NOT IN (SELECT tenant_id, number FROM u_moved)
  RETURNING 1)
SELECT 'DONE', 'issues +1 by this run', count(*) FROM w;
-- Step C: the key to 1 (its own change, the newest), its topics to 1, its
-- waiting queue rows to own priority 1.
UPDATE issues i SET priority = 1, priority_set_at = now(), updated_by = left(:'by', 64), updated_at = now()
  FROM u_key k WHERE i.tenant_id = k.tenant_id AND i.number = k.number;
WITH w AS (
  INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
  SELECT tenant_id, task_id, 1, left(:'by', 64), now() FROM u_pin
  ON CONFLICT (tenant_id, task_id) DO UPDATE SET priority = 1, set_by = EXCLUDED.set_by, set_at = EXCLUDED.set_at
  RETURNING 1)
SELECT 'DONE', 'pin topics', count(*) FROM w;
WITH w AS (
  UPDATE fleet_asks f SET priority = 1, priority_by = left(:'by', 64), priority_at = now(),
         queue_rank = NULL, rank_by = NULL, rank_at = NULL
    FROM u_op p WHERE f.tenant_id = p.tenant_id AND f.ask_id IN (SELECT ask_id FROM u_keyrow)
  RETURNING 1)
SELECT 'DONE', 'key rows', count(*) FROM w;

-- The read-back: the key is the only open priority-1 issue of the instance
-- (role seats aside) and its rows the only waiting priority-1 rows (a ci
-- row ranks 1 by class, never by this run).
CREATE TEMP TABLE u_p1 ON COMMIT DROP AS
SELECT 'issue' AS what, o.tenant_id || ' ' || o.prefix || '-' || o.number AS id
  FROM issues i JOIN u_open o USING (tenant_id, number)
 WHERE i.priority = 1 AND (i.tenant_id, i.number) NOT IN (SELECT tenant_id, number FROM u_key)
   AND (i.tenant_id, i.number) NOT IN (SELECT tenant_id, number FROM u_role_issue)
UNION ALL
SELECT 'queue row', a.ask_id FROM fleet_asks a JOIN u_op p USING (tenant_id)
  LEFT JOIN topic_priorities tp ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion
 WHERE a.state IN ('open', 'acked', 'queued', 'paused') AND a.class <> 'ci'
   AND a.ask_id NOT IN (SELECT ask_id FROM u_keyrow)
   AND CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN a.priority
            WHEN tp.priority IS NOT NULL THEN tp.priority ELSE 3 END = 1;
SELECT 'P1LEFT', what, id FROM u_p1 ORDER BY 1, 2;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM u_p1) THEN
    RAISE EXCEPTION 'unstuck: read-back: % is not the only priority 1 (the P1LEFT rows above): refused, nothing changed',
      current_setting('u.key');
  END IF;
  IF (SELECT i.priority FROM issues i JOIN u_key k USING (tenant_id, number)) <> 1 THEN
    RAISE EXCEPTION 'unstuck: read-back: % is not at priority 1: refused, nothing changed', current_setting('u.key');
  END IF;
END $$;

SELECT 'AFTER', 'topics', priority, count(*) FROM topic_priorities GROUP BY priority
UNION ALL
SELECT 'AFTER', 'open issues', i.priority, count(*) FROM issues i JOIN u_open o USING (tenant_id, number) GROUP BY i.priority
ORDER BY 2, 3;

-- Step D's list: every live or paused lane of the fleet, any box, with its issue's
-- priority before and after (role seats too: FYI, they stay at 1).
SELECT 'TELL', l.tenant_id, l.agent_id, l.agent_box, coalesce(nullif(l.issue_key, ''), '-'),
       coalesce(o.priority::text, '-'), coalesce(i.priority::text, '-'),
       CASE WHEN l.agent_id ~ '^([acgmoqu]-00[1-3]|CLE-00[1-3])$' THEN 1 ELSE 0 END
  FROM fleet_lanes l
  LEFT JOIN u_open o ON o.tenant_id = l.tenant_id AND o.number = l.issue_number AND split_part(l.issue_key, '-', 1) = o.prefix
  LEFT JOIN issues i ON i.tenant_id = o.tenant_id AND i.number = o.number
 WHERE l.state IN ('live', 'paused')
 ORDER BY l.agent_box, l.agent_id;

\if :dry
ROLLBACK;
\echo ROLLED_BACK
\else
COMMIT;
\echo COMMITTED
\endif
