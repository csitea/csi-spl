-- 0429_fleet_rows_links_required.sql - no queue row and no open lane without
-- its discussion and its issue (spec 153 section 3.44, SPL-9351; epic
-- SPL-2398). Forward-only, idempotent (a second apply changes nothing).
--
-- Owner HUM-10 (prd t1 3830d600, 2026-12-23): the link of a row on
-- Monitoring > Lanes is NOT NULL in the hub database, so an agent or a
-- spawner without it fails before the row is there. The tools refuse since
-- SPL-9316 and the hub since this change; these two CHECKs back them.
--
--   fleet_asks_links_check   a queue row (state queued, or paused: parked out
--                            of the queue by its topic's pause or archive and
--                            put back by its end) names both. An open or
--                            acked ask is a message or a request being
--                            placed, not a queue row: not judged.
--   fleet_lanes_links_check  an open lane (live or paused) holds no 'unknown'
--                            (the filler of 0264). A done row keeps it. A box
--                            row, a role seat (001-003) and a rotation's row
--                            are no lanes (store.LaneIsNotLane); the patterns
--                            here are never narrower than that function.
--
-- The old rows (prd 2026-12-26, read only: 11 of 129 queue rows, 0 of 33 open
-- lanes break the rule):
--   1. no discussion (2): the one discussion its issue links, the workspace's
--      issue backlog aside; an archived one parks the row (paused), as the
--      archive itself does. None or several: never guessed, see 2.
--   2. still without a link (9, all parked for 8 days or more, from before a
--      queue row kept its issue): declined with the reason, readable for a
--      week like every closed ask.
--   3. an open lane reading 'unknown': done. A lane that still runs writes
--      its row again and is told what is missing.
--
-- Live-data safety: both tables hold a few thousand rows; each CHECK reads
-- its table once under the lock, hence lock_timeout. No personal data, no
-- secret. Runs under the operator RLS scope (spool migrate, rdb 0014).
-- DEPLOY ORDER: before the hub that refuses. The old hub's queue op without a
-- link then answers 500 instead of the reason, for the minutes until it rolls.

SET LOCAL lock_timeout = '5s';

WITH one AS (
    SELECT a.tenant_id, a.fleet, a.ask_id, min(d.task_id::text)::uuid AS task_id,
           min(coalesce(d.origin_tenant, d.tenant_id)) AS home
      FROM fleet_asks a
      LEFT JOIN issue_counters c ON c.tenant_id = a.tenant_id
      JOIN issue_discussions d ON d.tenant_id = a.tenant_id
       AND d.number = split_part(a.issue_key, '-', 2)::integer
       AND d.task_id IS DISTINCT FROM issue_discussion_default(a.tenant_id)
     WHERE a.state IN ('queued', 'paused') AND a.discussion IS NULL AND a.issue_key <> ''
       AND split_part(a.issue_key, '-', 1) = coalesce(c.prefix, 'SPL')
     GROUP BY a.tenant_id, a.fleet, a.ask_id
    HAVING count(*) = 1
)
UPDATE fleet_asks a SET discussion = one.task_id,
       state = CASE WHEN EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = one.home AND m.archived_at IS NOT NULL
                                    AND (m.task_id = one.task_id OR m.msg_id = one.task_id))
                    THEN 'paused' ELSE a.state END
  FROM one
 WHERE a.tenant_id = one.tenant_id AND a.fleet = one.fleet AND a.ask_id = one.ask_id;

UPDATE fleet_asks SET state = 'declined', updated_at = now(), hold_reason = NULL,
       reason = 'ended by the hub (SPL-9351): a queue row needs its discussion and its issue, and this one had no '
                || CASE WHEN discussion IS NULL THEN 'discussion' ELSE 'issue' END || '; still wanted: queue it again with both'
 WHERE state IN ('queued', 'paused') AND (discussion IS NULL OR issue_key = '');

UPDATE fleet_lanes SET state = 'done', updated_at = now()
 WHERE state <> 'done' AND (topic = 'unknown' OR issue_key = 'unknown')
   AND agent_id !~ '^BOX-' AND agent_id !~ '^([a-z]|[A-Z]{2,4})-00[1-3]$'
   AND scope !~ '^role [a-z]-[0-9]{3} \(rotation ';

ALTER TABLE fleet_asks DROP CONSTRAINT IF EXISTS fleet_asks_links_check;
ALTER TABLE fleet_asks ADD CONSTRAINT fleet_asks_links_check
    CHECK (state NOT IN ('queued', 'paused') OR (discussion IS NOT NULL AND issue_key <> ''));

ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_links_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_links_check
    CHECK (state = 'done' OR (topic <> 'unknown' AND issue_key <> 'unknown')
           OR agent_id ~ '^BOX-' OR agent_id ~ '^([a-z]|[A-Z]{2,4})-00[1-3]$'
           OR scope ~ '^role [a-z]-[0-9]{3} \(rotation ');
