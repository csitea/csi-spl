-- 0429_fleet_rows_links_required.sql - no queue row and no open lane without
-- its discussion and its issue (spec 153 section 3.44, SPL-9351; epic
-- SPL-2398). Forward-only, idempotent (a second apply changes nothing).
-- It backs the hub's refusal; what is judged and why: the spec.
--
-- The old rows (prd 2026-12-26, read only: 11 of 129 queue rows, 0 of 33 open
-- lanes break the rule): no discussion = the one its issue links, the issue
-- backlog aside, parked when it is archived; still without a link = declined
-- with the reason; an open lane reading 'unknown' = done. The lane patterns
-- are never narrower than store.LaneIsNotLane.
--
-- Live-data safety: a few thousand rows; each CHECK reads its table once under
-- the lock, hence lock_timeout. No personal data, no secret. Operator RLS
-- scope (rdb 0014). DEPLOY ORDER: after the hub that refuses; an older hub's
-- queue op without a link would answer 500 instead of the reason.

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
