-- unstuck-the-queue/close.sql: the end both shift actions share (run.sql,
-- triage.sql): the counts after, step D's list, then the commit (dry = 0).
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
