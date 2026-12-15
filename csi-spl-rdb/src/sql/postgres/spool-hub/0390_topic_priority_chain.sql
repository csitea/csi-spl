-- 0390_topic_priority_chain.sql - a topic's priority reaches the whole
-- chain in the database: its linked issues, the issues of its open lanes and
-- its waiting spawn requests (spec 153 section 3.34, SPL-8085).
-- Forward-only, idempotent.
--
-- Owner HUM-10, t1 343d150f: "once the user changes the priority in the
-- topics level , it MUST get reflected to the wole chain - discussion -
-- linked inssues , lanes , use db triggers for this implmentation" (msg
-- 4302970b); "if not they must be linked on the db level" (msg b32c65f9).
--
-- The links. A lane named its topic and its issue only as text, so nothing
-- joined a lane to either: a lane's issue that did not also link the lane's
-- topic in issue_discussions kept its own priority, and the lanes tab
-- showed that one (prd 2026-12-15: lane topic set to 3, its issue at 5).
--   fleet_lanes.topic_task   the lane's topic as a uuid; NULL when the text
--                            is none ('unknown', a dispatch name)
--   fleet_lanes.issue_number the number of the lane's issue_key; NULL for
--                            'unknown'. The key's prefix is matched against
--                            the workspace's (issue_counters) where it is used.
-- Both are generated from the text the box writes, so no writer changes.
--
-- The trigger topic_priority_chain, after a set of topic_priorities (a PUT,
-- the operator copy, an inherit), in that row's workspace only:
--   1. every open issue (not done, not diss, not deleted, not archived) that
--      links the topic (issue_discussions, its own workspace's link, not the
--      default "Issue backlog" discussion) or is the issue of an open lane
--      (state live or paused) on the topic takes the highest (lowest
--      number) set priority of all its topics, the same rule as the hub's
--      follow (hub/topic_priority_follow.go). The last change wins (spec
--      150 3.4 item 4 v1.3): an issue whose own change (priority_set_at) is
--      as new as every set row of its topics or newer keeps its own. Its
--      history row comes from issue_events_record (rdb 0181), the setter as
--      actor; its lane reads the issue's priority (hub lanePrio).
--   2. every waiting ask (open, acked, queued, paused) of the workspace with
--      no discussion whose topic is dispatch-<the topic's first 8 hex> takes
--      the topic as its discussion, unless another set topic of the
--      workspace starts the same (never guessed, spec 150 panel F3). The
--      queue reads the discussion's priority at request time, newer than the
--      ask's own wins (store askFillPriorities), so it re-ranks at once.
-- A trigger writes only rows of the workspace the set runs in, so the
-- tenant_scope RLS of every table holds.
--
-- The memory store does the same in Go (store/topic_priority_chain.go).
--
-- Live-data safety: two STORED generated columns rewrite fleet_lanes once
-- under ACCESS EXCLUSIVE (a table of some hundred rows); lock_timeout bounds
-- the wait. One partial index. No personal data, no secret.
-- DEPLOY ORDER: any time; the running hub neither reads nor writes the new
-- columns (no SELECT *, names its columns on every insert).
SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS topic_task uuid GENERATED ALWAYS AS (
    CASE WHEN topic ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         THEN topic::uuid END) STORED;
ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS issue_number integer GENERATED ALWAYS AS (
    CASE WHEN issue_key ~ '^[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}$'
         THEN split_part(issue_key, '-', 2)::integer END) STORED;
CREATE INDEX IF NOT EXISTS fleet_lanes_topic_task ON fleet_lanes (tenant_id, topic_task)
    WHERE topic_task IS NOT NULL;

-- topic_priority_chain_issues moves the issues of one set (step 1 above).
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
       AND (i.priority_set_at IS NULL OR i.priority_set_at < b.newest)
$$;

-- topic_priority_chain_asks links the waiting asks of one set (step 2).
CREATE OR REPLACE FUNCTION topic_priority_chain_asks(p_tenant text, p_task uuid) RETURNS void
LANGUAGE sql AS $$
    UPDATE fleet_asks a SET discussion = p_task
     WHERE a.tenant_id = p_tenant AND a.discussion IS NULL
       AND a.state IN ('open', 'acked', 'queued', 'paused')
       AND a.topic = 'dispatch-' || left(p_task::text, 8)
       AND NOT EXISTS (SELECT 1 FROM topic_priorities o
                        WHERE o.tenant_id = p_tenant AND o.task_id <> p_task
                          AND left(o.task_id::text, 8) = left(p_task::text, 8))
$$;

CREATE OR REPLACE FUNCTION topic_priority_chain() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.priority = OLD.priority AND NEW.set_at = OLD.set_at THEN
        RETURN NULL;
    END IF;
    PERFORM topic_priority_chain_issues(NEW.tenant_id, NEW.task_id, NEW.set_by);
    PERFORM topic_priority_chain_asks(NEW.tenant_id, NEW.task_id);
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS topic_priority_chain ON topic_priorities;
CREATE TRIGGER topic_priority_chain AFTER INSERT OR UPDATE ON topic_priorities
    FOR EACH ROW EXECUTE FUNCTION topic_priority_chain();
