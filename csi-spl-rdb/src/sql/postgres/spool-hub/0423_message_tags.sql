-- 0423_message_tags.sql - tags on a single message (spec 212 sections 3.1 and
-- 3.3, build row M1, SPL-9334). Forward-only, idempotent (a second apply
-- changes nothing).
--
-- Owner HUM-10 (t1 6e0c6a0c, msg 1f35bf82): "we have to add the capability
-- to add tags on the msg level as well". A message's tags are links in the
-- one tag table (rdb 0328, 0371, 0383), kind 'message', the link's task_id
-- holding messages.msg_id.
--
--   1. topic_tag_links.kind   takes 'message'.
--   2. its primary key        (tenant_id, task_id, tag_id, kind): a card
--                             whose msg_id is its task_id holds the same slug
--                             as a topic tag and as a message tag.
--   3. topic_tag_links.source who made the link: 'manual' (the API, later
--                             the M5 editor; the default, so every writer
--                             that names none stays as it was), 'auto_issue'
--                             (row M2) or 'auto_issue_backfill' (row M2b). An
--                             edit reconciles only the automatic ones.
--   4. an index               (tenant_id, kind, tag_id, task_id): a message
--                             tag read never walks the topic, doc and event
--                             links.
--   5. message_tag_stamps     a message's lock row and newest change, as
--                             topic_tag_stamps is a topic's (spec 196 2.3
--                             rule 1). Its own table, not a kind on
--                             topic_tag_stamps: that key change would leave
--                             the hub still running at the apply with an ON
--                             CONFLICT (tenant_id, task_id) that has no
--                             arbiter (dispatch holder, msg 02eeae16), and a
--                             message's lock never takes or drops a topic's
--                             even when msg_id = task_id. It goes with its
--                             message (ON DELETE CASCADE).
--   6. message_tags_drop      a deleted message's links go, and the tags
--                             nothing links any more are pruned
--                             (tag_prune_unlinked, FOR UPDATE first),
--                             whichever writer deletes it (DeleteMessage,
--                             DeleteTopic, the retention sweep, a channel
--                             move's <SRC> delete). One statement-level
--                             trigger, as rdb 0023 and 0144.
--
-- Live-data safety: the source column has a constant default (a
-- catalogue-only add; its CHECK scans the small link table once); the link
-- key is rebuilt under ACCESS EXCLUSIVE on a table of one row per tag link.
-- No row changes or goes. The hub still running at the apply writes links
-- with a plain INSERT or ON CONFLICT DO NOTHING (no named target), and its
-- topic_tag_stamps upsert keeps its key. DEPLOY ORDER: any time before the
-- hub that reads it (wf 20 applies it before the roll).

SET LOCAL lock_timeout = '5s';

-- 1. The kind.
ALTER TABLE topic_tag_links DROP CONSTRAINT IF EXISTS topic_tag_links_kind;
ALTER TABLE topic_tag_links ADD CONSTRAINT topic_tag_links_kind
    CHECK (kind IN ('topic', 'doc', 'event', 'message'));

-- 2. The link key.
DO $$
BEGIN
    IF (SELECT cardinality(conkey) FROM pg_constraint
            WHERE conrelid = 'topic_tag_links'::regclass AND contype = 'p') <> 4 THEN
        ALTER TABLE topic_tag_links DROP CONSTRAINT topic_tag_links_pkey,
            ADD CONSTRAINT topic_tag_links_pkey PRIMARY KEY (tenant_id, task_id, tag_id, kind);
    END IF;
END
$$;

-- 3. The source.
ALTER TABLE topic_tag_links ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'manual'
    CONSTRAINT topic_tag_links_source CHECK (source IN ('manual', 'auto_issue', 'auto_issue_backfill'));

-- 4. The index.
CREATE INDEX IF NOT EXISTS topic_tag_links_by_kind_tag
    ON topic_tag_links (tenant_id, kind, tag_id, task_id);

-- 5. The message lock rows.
CREATE TABLE IF NOT EXISTS message_tag_stamps (
    tenant_id  text        NOT NULL,
    msg_id     uuid        NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, msg_id),
    FOREIGN KEY (tenant_id, msg_id) REFERENCES messages (tenant_id, msg_id) ON DELETE CASCADE
);

ALTER TABLE message_tag_stamps ENABLE ROW LEVEL SECURITY;
ALTER TABLE message_tag_stamps FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON message_tag_stamps;
CREATE POLICY tenant_scope ON message_tag_stamps
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON message_tag_stamps;
CREATE POLICY operator_scope ON message_tag_stamps
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- It reaches a channel through its message: rdb 0169's restrictive
-- channel_scope policy in the message_labels shape (rdb 0361), so a session
-- scoped to one channel (an embed visitor) reaches only that channel's
-- messages' rows; an unscoped session is unchanged.
DROP POLICY IF EXISTS channel_scope ON message_tag_stamps;
CREATE POLICY channel_scope ON message_tag_stamps AS RESTRICTIVE
    USING (CASE WHEN NULLIF(current_setting('app.channel_scope', true), '') IS NULL THEN 1 END IS NOT NULL
           OR EXISTS (SELECT 1 FROM messages m
                      WHERE m.tenant_id = message_tag_stamps.tenant_id AND m.msg_id = message_tag_stamps.msg_id
                        AND m.channel = current_setting('app.channel_scope', true)))
    WITH CHECK (CASE WHEN NULLIF(current_setting('app.channel_scope', true), '') IS NULL THEN 1 END IS NOT NULL
           OR EXISTS (SELECT 1 FROM messages m
                      WHERE m.tenant_id = message_tag_stamps.tenant_id AND m.msg_id = message_tag_stamps.msg_id
                        AND m.channel = current_setting('app.channel_scope', true)));

-- The workspace delete's counting door (rdb 0414) counts every tenant
-- table as spool_workspace_counter: the operator_scope policy above lets
-- that role read, and it needs SELECT. 0414 granted only the tables that
-- existed then, so a later tenant table grants it itself; without it
-- spool_workspace_table_counts fails 42501 on this table.
GRANT SELECT ON message_tag_stamps TO spool_workspace_counter;

-- 6. A message's links go with it.
CREATE OR REPLACE FUNCTION message_tags_drop() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    tns text[];
    ids uuid[];
    r record;
BEGIN
    WITH d AS (DELETE FROM topic_tag_links k USING message_tags_gone g
        WHERE k.tenant_id = g.tenant_id AND k.task_id = g.msg_id AND k.kind = 'message'
        RETURNING k.tenant_id, k.tag_id)
    SELECT array_agg(tenant_id), array_agg(tag_id) INTO tns, ids FROM d;
    IF tns IS NULL THEN
        RETURN NULL;
    END IF;
    FOR r IN SELECT x.tn, array_agg(DISTINCT x.id) AS tags FROM unnest(tns, ids) AS x (tn, id)
            GROUP BY x.tn ORDER BY x.tn LOOP
        PERFORM tag_prune_unlinked(r.tn, r.tags);
    END LOOP;
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS message_tags_drop ON messages;
CREATE TRIGGER message_tags_drop AFTER DELETE ON messages
    REFERENCING OLD TABLE AS message_tags_gone
    FOR EACH STATEMENT EXECUTE FUNCTION message_tags_drop();
