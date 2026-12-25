-- unstuck-the-queue/triage.sql: do_spl_priority_triage_shift (SPL-9556), in
-- ONE transaction under the operator RLS scope. A list of issues is at 1,
-- every other open issue goes 1->2, 2->3, 3->4, 4->5 (5 and 0 stay). First
-- the new value of every issue, topic and queue row is decided, then each is
-- written once. The issues go before the topics, stamped now(): an issue's
-- own change as new as its topics' wins (spec 150 3.4 item 4), so neither
-- the rdb 0390 trigger nor the 5-min prio-sync moves one a second time.
--
-- psql variables: run.sql's (no prefix, num), and keep = +SPL-1+SPL-2, the
-- keys that stay at 1; bk_ia = the CSV of the issues after the run (undo).
--
-- Output lines (TAB separated), besides open.sql's and close.sql's:
--   KEEP <key> <prio> <title>
--   SPLIT <tenant> <topic> <old> <new> <its kept keys> <its other open issues>
--   LEVEL <prio> <open issues before> <after>
--   RANK1 <ask_id> <placement> <issue key> <kept|ci|role seat>
--   MOVED <issues that move> <issues that stay>
--   PLAN <kept>,<1->2>,<2->3>,<3->4>,<4->5>,<topics>,<split>,<rows>
--   P1LEFT <what> <id>             refused: not where this run puts it
\ir open.sql

CREATE TEMP TABLE t_keep ON COMMIT DROP AS
SELECT k.key, o.tenant_id, o.number, o.priority, o.title
  FROM unnest(string_to_array(ltrim(:'keep', '+'), '+')) k (key)
  LEFT JOIN (SELECT u.* FROM u_open u JOIN u_op USING (tenant_id)) o ON o.prefix || '-' || o.number = k.key;
SELECT 'KEEP', key, priority, title FROM t_keep WHERE number IS NOT NULL ORDER BY number;
DO $$ DECLARE bad text; BEGIN
  SELECT string_agg(key || ' (' || coalesce((SELECT CASE WHEN i.status IN ('done', 'diss') THEN i.status ELSE 'deleted or archived' END
           FROM issues i JOIN u_op USING (tenant_id) LEFT JOIN issue_counters c USING (tenant_id)
          WHERE coalesce(c.prefix, 'SPL') || '-' || i.number = key), 'unknown') || ')', ', ' ORDER BY key)
    INTO bad FROM t_keep WHERE number IS NULL;
  IF bad IS NOT NULL THEN
    RAISE EXCEPTION 'triage: no open issue of the operator workspace: %: refused, nothing changed; take it off the keep list', bad;
  END IF;
END $$;

-- Every open issue: its priority now and after. A role seat's stays.
CREATE TEMP TABLE t_issue ON COMMIT DROP AS
SELECT o.tenant_id, o.number, o.prefix || '-' || o.number AS key, o.priority AS old, k.key IS NOT NULL AS kept, r.number IS NOT NULL AS role,
       CASE WHEN k.key IS NOT NULL THEN 1 WHEN r.number IS NULL AND o.priority BETWEEN 1 AND 4 THEN o.priority + 1 ELSE o.priority END AS new
  FROM u_open o LEFT JOIN t_keep k USING (tenant_id, number) LEFT JOIN u_role_issue r USING (tenant_id, number);

-- The topics of each open issue, as the rdb 0390 trigger links them.
CREATE TEMP TABLE t_link ON COMMIT DROP AS
SELECT o.tenant_id, o.number, d.task_id FROM u_open o JOIN issue_discussions d USING (tenant_id, number)
 WHERE d.origin_tenant IS NULL AND d.task_id <> issue_discussion_default(o.tenant_id)
UNION
SELECT o.tenant_id, o.number, l.topic_task FROM u_open o JOIN fleet_lanes l ON l.tenant_id = o.tenant_id AND l.issue_number = o.number
 WHERE l.state <> 'done' AND l.topic_task IS NOT NULL AND split_part(l.issue_key, '-', 1) = o.prefix;

-- The topics that shift: set below 5, not archived, not only a role seat's
-- (as run.sql), but one at 1 stays when it has open issues and all are kept.
CREATE TEMP TABLE t_topic ON COMMIT DROP AS
SELECT t.tenant_id, t.task_id, t.priority AS old,
       (SELECT string_agg(i.key, ' ' ORDER BY i.number) FROM t_link l JOIN t_issue i USING (tenant_id, number) WHERE l.task_id = t.task_id AND i.kept) AS kept,
       (SELECT count(*) FROM t_link l JOIN t_issue i USING (tenant_id, number) WHERE l.task_id = t.task_id AND NOT i.kept) AS others
  FROM topic_priorities t
 WHERE t.priority < 5
   AND NOT EXISTS (SELECT 1 FROM messages z WHERE z.tenant_id = t.tenant_id AND z.archived_at IS NOT NULL
                     AND (z.msg_id = t.task_id OR z.task_id = t.task_id))
   AND NOT EXISTS (SELECT 1 FROM u_role_topic r WHERE r.tenant_id = t.tenant_id AND r.task_id = t.task_id);
DELETE FROM t_topic WHERE old = 1 AND kept IS NOT NULL AND others = 0;
SELECT 'SPLIT', tenant_id, task_id, old, old + 1, kept, others FROM t_topic WHERE kept IS NOT NULL ORDER BY old, task_id;

-- Every waiting queue row and its rank as the hub reads it (store
-- askFillPriorities, the brief's Priority: of rdb 0413 included).
CREATE TEMP VIEW t_rank AS
SELECT a.tenant_id, a.ask_id, a.placement, a.issue_key, a.class, a.discussion,
       CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN 'own'
            WHEN a.brief_priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR a.brief_priority > tp.priority) THEN 'brief'
            WHEN tp.priority IS NOT NULL THEN 'discussion' ELSE 'default' END AS src,
       CASE WHEN a.priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR tp.set_at <= a.priority_at) THEN a.priority
            WHEN a.brief_priority BETWEEN 1 AND 5 AND (tp.priority IS NULL OR a.brief_priority > tp.priority) THEN a.brief_priority
            ELSE coalesce(tp.priority, 3) END AS eff
  FROM fleet_asks a JOIN u_op p USING (tenant_id)
  LEFT JOIN topic_priorities tp ON tp.tenant_id = a.tenant_id AND tp.task_id = a.discussion
 WHERE a.state IN ('open', 'acked', 'queued', 'paused');
-- A row ranks as its issue does, held by its After: or not; an own 5 stays
-- 5. With no open issue: +1 when something set its rank. A ci row and a role
-- seat's row are not written (why).
CREATE TEMP TABLE t_ask ON COMMIT DROP AS
SELECT r.tenant_id, r.ask_id, CASE WHEN r.class = 'ci' THEN 'ci' WHEN i.kept THEN 'kept' WHEN i.role OR rt.task_id IS NOT NULL THEN 'role seat' END AS why,
       CASE WHEN r.src = 'own' AND r.eff = 5 THEN 5 WHEN i.new > 0 THEN i.new
            WHEN r.src <> 'default' AND r.eff < 5 THEN r.eff + 1 ELSE r.eff END AS new
  FROM t_rank r LEFT JOIN t_issue i ON i.tenant_id = r.tenant_id AND i.key = r.issue_key
  LEFT JOIN u_role_topic rt ON rt.tenant_id = r.tenant_id AND rt.task_id = r.discussion AND i.key IS NULL;

-- The writes: issues, topics, then each row that does not already rank right.
WITH w AS (
  UPDATE issues i SET priority = t.new, priority_set_at = now(), updated_by = left(:'by', 64), updated_at = now()
    FROM t_issue t
   WHERE i.tenant_id = t.tenant_id AND i.number = t.number AND i.priority = t.old
     AND (t.new <> t.old OR EXISTS (SELECT 1 FROM t_link l JOIN t_topic s USING (task_id) WHERE l.tenant_id = t.tenant_id AND l.number = t.number))
  RETURNING 1)
SELECT 'DONE', 'issues (moved, or fixed where they are)', count(*) FROM w;
WITH w AS (
  UPDATE topic_priorities t SET priority = s.old + 1, set_by = left(:'by', 64), set_at = now()
    FROM t_topic s WHERE t.tenant_id = s.tenant_id AND t.task_id = s.task_id AND t.priority = s.old
  RETURNING 1)
SELECT 'DONE', 'topics', count(*) FROM w;
CREATE TEMP TABLE t_row ON COMMIT DROP AS
SELECT a.tenant_id, a.ask_id, a.new FROM t_ask a JOIN t_rank r USING (tenant_id, ask_id)
 WHERE a.new <> r.eff AND (a.why IS NULL OR a.why = 'kept');
WITH w AS (
  UPDATE fleet_asks f SET priority = r.new, priority_by = left(:'by', 64), priority_at = now(), queue_rank = NULL, rank_by = NULL, rank_at = NULL
    FROM t_row r WHERE f.tenant_id = r.tenant_id AND f.ask_id = r.ask_id
  RETURNING 1)
SELECT 'DONE', 'queue rows', count(*) FROM w;
\o :bk_ia
COPY (SELECT tenant_id, number, priority, priority_set_at FROM issues ORDER BY 1, 2) TO STDOUT CSV HEADER;
\o

SELECT 'LEVEL', p, (SELECT count(*) FROM t_issue WHERE old = p),
       (SELECT count(*) FROM issues i JOIN u_open USING (tenant_id, number) WHERE i.priority = p) FROM generate_series(0, 5) p;
SELECT 'MOVED', count(*) FILTER (WHERE new <> old), count(*) FILTER (WHERE new = old) FROM t_issue;
SELECT 'RANK1', r.ask_id, coalesce(nullif(r.placement, ''), '-'), coalesce(nullif(r.issue_key, ''), '-'), a.why
  FROM t_rank r JOIN t_ask a USING (tenant_id, ask_id) WHERE r.eff = 1 OR a.why = 'ci' ORDER BY 5, 4, 2;

-- The count guard: DRY_RUN=0 needs the trial's counts.
SELECT set_config('u.plan', concat_ws(',', (SELECT count(*) FROM t_keep),
       (SELECT string_agg((SELECT count(*) FROM t_issue WHERE old = p AND new = p + 1)::text, ',' ORDER BY p) FROM generate_series(1, 4) p),
       (SELECT count(*) FROM t_topic), (SELECT count(*) FROM t_topic WHERE kept IS NOT NULL), (SELECT count(*) FROM t_row)), true) \g /dev/null
SELECT 'PLAN', current_setting('u.plan');
DO $$ BEGIN
  IF current_setting('u.expect') <> '' AND current_setting('u.expect') <> current_setting('u.plan') THEN
    RAISE EXCEPTION 'triage: count mismatch: the trial planned % (kept,1,2,3,4,topics,split,rows), now %: refused, nothing changed; run the trial again and read it',
      current_setting('u.expect'), current_setting('u.plan');
  END IF;
END $$;

-- The read-back, on the tables as they are now (a row another session wrote
-- meanwhile shows here): the open issues at 1 are the keep list, no waiting
-- row of another issue ranks 1, and each issue, topic and row is where this
-- run puts it.
CREATE TEMP TABLE t_bad ON COMMIT DROP AS
SELECT 'issue' AS what, coalesce(c.prefix, 'SPL') || '-' || i.number || ' (' || i.tenant_id || ') at ' || i.priority AS id
  FROM issues i LEFT JOIN issue_counters c USING (tenant_id) LEFT JOIN t_issue t USING (tenant_id, number)
 WHERE i.status NOT IN ('done', 'diss') AND i.deleted_at IS NULL AND i.archived_at IS NULL AND i.completed_at IS NULL AND i.canceled_at IS NULL
   AND CASE WHEN t.number IS NULL THEN i.priority = 1 ELSE i.priority <> t.new END
UNION ALL
SELECT 'topic', t.task_id || ' at ' || t.priority FROM topic_priorities t JOIN t_topic s USING (tenant_id, task_id) WHERE t.priority <> s.old + 1
UNION ALL
SELECT 'queue row', r.ask_id || ' ' || coalesce(nullif(r.issue_key, ''), '-') || ' ranks ' || r.eff
  FROM t_rank r LEFT JOIN t_ask a USING (tenant_id, ask_id)
 WHERE r.class IS DISTINCT FROM 'ci' AND CASE WHEN a.ask_id IS NULL THEN r.eff = 1 ELSE a.why IS DISTINCT FROM 'role seat' AND r.eff <> a.new END;
SELECT 'P1LEFT', what, id FROM t_bad ORDER BY 1, 2, 3;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM t_bad) THEN
    RAISE EXCEPTION 'triage: read-back: the P1LEFT rows above are not where this run puts them: refused, nothing changed';
  END IF;
END $$;
\ir close.sql
