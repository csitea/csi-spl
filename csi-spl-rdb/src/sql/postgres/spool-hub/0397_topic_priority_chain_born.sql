-- 0397_topic_priority_chain_born.sql - an issue created at a chosen
-- priority after its topic's set made the newer change (spec 153 section
-- 3.34, SPL-8291). Forward-only, idempotent: it replaces one function of
-- rdb 0390 and adds one.
--
-- The gap of 0390. Its last-change-wins rule compared the topic sets with
-- issues.priority_set_at (rdb 0273), which only an issue's own update
-- stamps; an issue never updated by hand has NULL there, and 0390 read NULL
-- as "older than every set". So an issue created after its topic's set, at
-- a priority its creator chose, was moved by a set it was newer than: prd
-- 2026-12-17 (read-only preview, n=3), SPL-8258 created at 1 after its lane
-- topic was set to 2 would go 1 -> 2.
--
-- The rule (c-001 ruling f6c3db50, on c-074's prd read): with NULL
-- priority_set_at, the issue's creation is its own change, at created_at,
-- only when it was created at a priority other than the default 5 (rdb
-- 0055, store.IssuePriorityDefault) and its priority has not changed since
-- (no 'changed' 'priority' row in issue_events, rdb 0181, which a trigger
-- writes for every change). At the default it follows its topics: SPL-8280,
-- created at 5 after the owner set its topic to 1, goes to 1. Known limit,
-- accepted: an issue deliberately created at 5 reads as the default.
--
-- issue_priority_own_at is that rule, one home for the trigger and the
-- hub's store read (store.IssuePriorityBornAt). The hub's sweep
-- (hub/topic_priority_follow.go) and the Memory store
-- (store/topic_priority_chain.go) apply the same rule in Go. A creation
-- counts for the follow only: it never sets a topic (no spread), and
-- priority_set_at stays as it is.
--
-- Live-data safety: two CREATE OR REPLACE FUNCTION, no table change, no
-- row written. No personal data, no secret.
-- DEPLOY ORDER: any time; the trigger of 0390 calls the replaced function
-- by name, and the running hub calls neither.
SET LOCAL lock_timeout = '5s';

-- issue_priority_own_at: when issue (p_tenant, p_number) last made its own
-- priority change; NULL when it never did (it follows its topics).
CREATE OR REPLACE FUNCTION issue_priority_own_at(p_tenant text, p_number integer, p_set_at timestamptz,
    p_priority smallint, p_created_at timestamptz) RETURNS timestamptz
LANGUAGE sql STABLE AS $$
    SELECT coalesce(p_set_at, CASE WHEN p_priority <> 5 AND NOT EXISTS (
        SELECT 1 FROM issue_events e
         WHERE e.tenant_id = p_tenant AND e.number = p_number
           AND e.event = 'changed' AND e.field = 'priority') THEN p_created_at END)
$$;

-- topic_priority_chain_issues: 0390's, with the last-change-wins test read
-- through issue_priority_own_at (its last line).
CREATE OR REPLACE FUNCTION topic_priority_chain_issues(p_tenant text, p_task uuid, p_by text) RETURNS void
LANGUAGE sql AS $$
    WITH pfx AS (
        SELECT coalesce((SELECT prefix FROM issue_counters WHERE tenant_id = p_tenant), 'SPL') AS p
    ), lanes AS (
        SELECT l.issue_number AS number, l.topic_task AS task_id FROM fleet_lanes l, pfx
         WHERE l.tenant_id = p_tenant AND l.state <> 'done'
           AND l.topic_task IS NOT NULL AND l.issue_number IS NOT NULL
           AND split_part(l.issue_key, '-', 1) = pfx.p
    ), hit AS (
        SELECT d.number FROM issue_discussions d
         WHERE d.tenant_id = p_tenant AND d.task_id = p_task AND d.origin_tenant IS NULL
           AND p_task <> issue_discussion_default(p_tenant)
        UNION
        SELECT number FROM lanes WHERE task_id = p_task
    ), links AS (
        SELECT d.number, d.task_id FROM issue_discussions d
         WHERE d.tenant_id = p_tenant AND d.number IN (SELECT number FROM hit)
           AND d.origin_tenant IS NULL AND d.task_id <> issue_discussion_default(p_tenant)
        UNION
        SELECT number, task_id FROM lanes WHERE number IN (SELECT number FROM hit)
    ), best AS (
        SELECT k.number, min(tp.priority) AS prio, max(tp.set_at) AS newest
          FROM links k
          JOIN topic_priorities tp ON tp.tenant_id = p_tenant AND tp.task_id = k.task_id
         GROUP BY k.number
    )
    UPDATE issues i SET priority = b.prio, updated_by = left(p_by, 64), updated_at = now()
      FROM best b
     WHERE i.tenant_id = p_tenant AND i.number = b.number AND i.priority <> b.prio
       AND i.status NOT IN ('done', 'diss') AND i.deleted_at IS NULL AND i.archived_at IS NULL
       AND coalesce(issue_priority_own_at(i.tenant_id, i.number, i.priority_set_at, i.priority, i.created_at),
                    '-infinity') < b.newest
$$;
