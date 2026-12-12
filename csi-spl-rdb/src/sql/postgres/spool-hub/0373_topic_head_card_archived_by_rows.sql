-- 0373_topic_head_card_archived_by_rows.sql - topic_heads.card_archived is
-- true for every topic the lists hide as archived (SPL-7775, spec 041
-- section 3.1). Forward-only, idempotent (a second apply changes nothing).
--
-- What was wrong (c-033's walk of csitea on prd, 2026-12-11, SPL-7770):
-- 287 heads read card_archived = false while the WUI listed 63 topics. The
-- head's card rule probes the row whose msg_id IS the task id, the shape of
-- a browser-opened topic. A box-opened topic's card has its own msg_id (its
-- card is the task's earliest is_parent = 1 row, store.TaskCard), so
-- archiving it raised archived_rows and left card_archived false. The lists
-- hide the topic by archived_rows (store/view_topics_head.go headArchived,
-- archivedTopicHideSQL); a reader of card_archived alone (the zombie list,
-- the channel loop's open topics, a count) took it as open. A topic archived
-- by its anchor (the card past retention, store/topic_archive_anchor.go) is
-- the same case.
--
-- The rule now: card_archived = the card probe OR archived_rows > 0, rdb
-- 0301's topic_head_expected otherwise unchanged. The one task whose
-- archived rows do not archive it is the lobby (an archived lobby card
-- hides only its own thread), and only the hub knows the lobby's id: its
-- head may now read card_archived = true, and the hub's head filter lists
-- the lobby whatever its flags (headArchived). topic_head_add needs no
-- change: it keeps the stored flag, and on a new topic's placeholder
-- archived_rows is 0, so the probe it reads is the whole rule.
--
-- Backfill: every head whose stored flag differs from the new rule
-- (archived_rows > 0 AND NOT card_archived) is rebuilt by
-- topic_head_rebuild, in the operator scope (messages FORCEs RLS, 0014).
-- prd held 141 such csitea heads (c-033's numbers, not re-checked). A rebuild
-- locks only those heads; no table is rewritten.
-- DEPLOY ORDER: with the hub of the same commit (SPL-7775). An older hub
-- hides the same topics (its filter reads archived_rows too), except the
-- lobby: once its head is rebuilt with an archived lobby card (this
-- backfill, or the next lobby archive) an older hub leaves the lobby task
-- out of the topic lists until the new hub serves, the deploy's minutes.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION topic_head_expected(tns text[], tks uuid[])
    RETURNS TABLE (tenant_id text, task_id uuid, part text, channel text, dm_a text, dm_b text,
                   last_at timestamptz, last_msg_id uuid, valid_until timestamptz,
                   dm_last_at timestamptz, dm_last_msg_id uuid, card_archived boolean, archived_rows integer)
    LANGUAGE sql STABLE
    AS $$
    WITH l AS (
        SELECT m.tenant_id, m.task_id, m.msg_id, m.received_at, m.expires_at, m.archived_at, m.channel,
               m.loop_id IS NULL AS line,
               CASE WHEN m.channel IS NULL THEN least(m.from_id, m.to_id) END AS dm_a,
               CASE WHEN m.channel IS NULL THEN greatest(m.from_id, m.to_id) END AS dm_b
        FROM topic_head_set(tns, tks) s
        CROSS JOIN LATERAL (SELECT * FROM messages m WHERE m.tenant_id = s.tn AND m.task_id = s.tk) m
    ), p0 AS (
        -- One row per part: its latest line and its archived rows. One
        -- grouping, no join between two aggregates (rdb 0144 says why).
        SELECT l.tenant_id, l.task_id, l.channel, l.dm_a, l.dm_b,
               (array_agg(l.received_at ORDER BY l.received_at DESC, l.msg_id DESC) FILTER (WHERE l.line))[1] AS received_at,
               (array_agg(l.msg_id ORDER BY l.received_at DESC, l.msg_id DESC) FILTER (WHERE l.line))[1] AS msg_id,
               (array_agg(l.expires_at ORDER BY l.received_at DESC, l.msg_id DESC) FILTER (WHERE l.line))[1] AS expires_at,
               (count(*) FILTER (WHERE l.archived_at IS NOT NULL))::int AS archived
        FROM l
        GROUP BY l.tenant_id, l.task_id, l.channel, l.dm_a, l.dm_b
    ), h AS (
        SELECT p0.tenant_id, p0.task_id,
               (array_agg(p0.received_at ORDER BY p0.received_at DESC, p0.msg_id DESC) FILTER (WHERE p0.msg_id IS NOT NULL))[1] AS last_at,
               (array_agg(p0.msg_id ORDER BY p0.received_at DESC, p0.msg_id DESC) FILTER (WHERE p0.msg_id IS NOT NULL))[1] AS last_msg_id,
               (array_agg(p0.received_at ORDER BY p0.received_at DESC, p0.msg_id DESC)
                    FILTER (WHERE p0.msg_id IS NOT NULL AND p0.channel IS NULL))[1] AS dm_last_at,
               (array_agg(p0.msg_id ORDER BY p0.received_at DESC, p0.msg_id DESC)
                    FILTER (WHERE p0.msg_id IS NOT NULL AND p0.channel IS NULL))[1] AS dm_last_msg_id,
               min(p0.expires_at) AS valid_until,
               sum(p0.archived)::int AS archived_rows
        FROM p0 GROUP BY p0.tenant_id, p0.task_id
    )
    SELECT p0.tenant_id, p0.task_id, topic_head_part(p0.channel, p0.dm_a, p0.dm_b), p0.channel, p0.dm_a, p0.dm_b,
           p0.received_at, p0.msg_id, p0.expires_at, NULL::timestamptz, NULL::uuid, NULL::boolean, NULL::integer
    FROM p0 WHERE p0.msg_id IS NOT NULL
    UNION ALL
    SELECT h.tenant_id, h.task_id, NULL, NULL, NULL, NULL, h.last_at, h.last_msg_id, h.valid_until,
           h.dm_last_at, h.dm_last_msg_id,
           coalesce((SELECT c.archived_at IS NOT NULL FROM messages c
                     WHERE c.tenant_id = h.tenant_id AND c.msg_id = h.task_id), false) OR h.archived_rows > 0,
           h.archived_rows
    FROM h WHERE h.last_msg_id IS NOT NULL
$$;

SELECT set_config('app.rls_scope', 'operator', true);
SELECT topic_head_rebuild(array_agg(h.tenant_id ORDER BY h.tenant_id, h.task_id),
                          array_agg(h.task_id ORDER BY h.tenant_id, h.task_id))
FROM topic_heads h
WHERE h.archived_rows > 0 AND NOT h.card_archived
HAVING count(*) > 0;
