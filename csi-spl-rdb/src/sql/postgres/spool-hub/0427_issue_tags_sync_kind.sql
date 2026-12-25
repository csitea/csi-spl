-- 0427_issue_tags_sync_kind.sql - an issue's labels own only its topic tags
-- (SPL-9346, spec 212 section 3.1 item 5). Forward-only, idempotent (a second
-- apply changes nothing).
--
-- rdb 0371's issue_tags_sync unlinks a removed label by (tenant, task_id,
-- slug). Since rdb 0423 a message's tags are links too, kind 'message', with
-- the message's msg_id as task_id. A card whose msg_id is its topic's task_id
-- shares that id with the topic's issue, so removing a label from the issue
-- took the message's own tag of the same name.
--
-- The function is 0371's, with two changes: the DELETE takes kind 'topic'
-- only, and the INSERT names kind 'topic' (the column's default, so the rows
-- are the same). The trigger on issues stays as 0371 made it.
--
-- Live-data safety: one CREATE OR REPLACE FUNCTION; no row changes and no
-- table lock. A message tag removed by the old function is not restored.
-- DEPLOY ORDER: any; the hub calls nothing new.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION issue_tags_sync() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    was text[] := '{}';
    now_slugs text[] := '{}';
    gone uuid[];
    who text;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        SELECT COALESCE(array_agg(DISTINCT x) FILTER (WHERE x IS NOT NULL), '{}') INTO was
        FROM unnest(OLD.labels) AS l, issue_label_tag_slug(l) AS x;
    END IF;
    IF TG_OP <> 'DELETE' THEN
        SELECT COALESCE(array_agg(DISTINCT x) FILTER (WHERE x IS NOT NULL), '{}') INTO now_slugs
        FROM unnest(NEW.labels) AS l, issue_label_tag_slug(l) AS x;
    END IF;
    IF TG_OP <> 'INSERT' THEN
        IF TG_OP = 'UPDATE' AND OLD.tenant_id = NEW.tenant_id AND OLD.task_id = NEW.task_id THEN
            was := ARRAY(SELECT unnest(was) EXCEPT SELECT unnest(now_slugs));
        END IF;
        IF cardinality(was) > 0 THEN
            WITH d AS (
                DELETE FROM topic_tag_links k USING topic_tags t
                WHERE k.tenant_id = OLD.tenant_id AND k.task_id = OLD.task_id AND k.kind = 'topic'
                    AND t.tenant_id = k.tenant_id AND t.tag_id = k.tag_id AND t.slug = ANY(was)
                RETURNING k.tag_id)
            SELECT array_agg(tag_id) INTO gone FROM d;
            IF gone IS NOT NULL THEN
                PERFORM 1 FROM topic_tags WHERE tenant_id = OLD.tenant_id AND tag_id = ANY(gone)
                    ORDER BY tag_id FOR UPDATE;
                DELETE FROM topic_tags t WHERE t.tenant_id = OLD.tenant_id AND t.tag_id = ANY(gone)
                    AND NOT EXISTS (SELECT 1 FROM topic_tag_links k WHERE k.tenant_id = t.tenant_id AND k.tag_id = t.tag_id);
            END IF;
        END IF;
    END IF;
    IF TG_OP <> 'DELETE' AND cardinality(now_slugs) > 0 THEN
        who := left(COALESCE(NULLIF(NEW.updated_by, ''), 'issue'), 64);
        -- A prune that deleted a tag between the make and the hold leaves
        -- no row to hold: make it again (as topicTagHoldTx, three tries).
        FOR i IN 1..3 LOOP
            INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at)
            SELECT NEW.tenant_id, gen_random_uuid(), x, who, NEW.updated_at FROM unnest(now_slugs) AS x
            ON CONFLICT (tenant_id, slug) DO NOTHING;
            PERFORM 1 FROM topic_tags WHERE tenant_id = NEW.tenant_id AND slug = ANY(now_slugs)
                ORDER BY tag_id FOR KEY SHARE;
            EXIT WHEN (SELECT count(*) FROM topic_tags WHERE tenant_id = NEW.tenant_id AND slug = ANY(now_slugs))
                = cardinality(now_slugs);
        END LOOP;
        INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
        SELECT NEW.tenant_id, NEW.task_id, t.tag_id, who, NEW.updated_at, 'topic'
        FROM topic_tags t WHERE t.tenant_id = NEW.tenant_id AND t.slug = ANY(now_slugs)
        ON CONFLICT DO NOTHING;
    END IF;
    RETURN NULL;
END
$$;
