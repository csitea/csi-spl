-- 0381_global_tags_docs_events.sql - Qto documents and calendar entries join
-- the one tag table (spec 196 section 9, SPL-7830). Forward-only, idempotent
-- (a second apply changes nothing).
--
-- Owner HUM-10 (t1 da6aac64): "Issues, discussions, QTO docs, everything,
-- calendar entries, even notes" ... "Calendar entries, everything". rdb 0371
-- made topic_tag_links the one (object, tag) table for topics, discussions
-- and issues; this file adds the two workspace kinds a person opens as a
-- page that had no link yet. Notes live in the personal realm, outside every
-- workspace (rdb 0225): not here.
--
--   1. topic_tag_links.kind  what the object is: 'topic' (a topic, a
--                            discussion, an issue: rdb 0328 / 0371; the
--                            default, so every writer that names no kind
--                            stays as it was), 'doc' (workspace_doc.id) or
--                            'event' (calendar_events.event_id). task_id
--                            keeps its name: it is the object's id.
--   2. doc_tags_drop         a deleted document's links and lock row go, and
--                            the tags nothing links any more are pruned
--                            (tag_prune_unlinked, the 2.3 order). The hub
--                            writes a doc's links (store.AddObjectTag); a
--                            channel move carries them by slug first.
--   3. calendar entries      an entry's tags stay its calendar tags (rdb
--                            0296: catalogue, colours, order, the calendar's
--                            own editor); each one whose name is a tag slug
--                            (calendar_tag_slug) is linked, kind 'event'.
--                            calendar_event_tags_sync makes an entry's
--                            'event' links equal to its tag_ids' slugs on
--                            every write of the entry, whichever writer (the
--                            hub, the Google import, a channel move), and
--                            calendar_tag_rename_sync on a calendar tag's
--                            rename. A calendar tag's delete strips it from
--                            the entries (the hub's array_remove), which
--                            syncs them.
--   4. backfill              every entry with tag_ids gets its links; a check
--                            at the end refuses the file when an
--                            (entry, slug) pair has no link.
--
-- calendar_tag_slug is store.NormalizeTopicTag's rule for the names a
-- calendar tag can hold (rdb 0296: 1..40 chars): NFC, trimmed, a leading '#'
-- stripped, lower case, whitespace and '-' runs one '-', no '-' at either
-- end; letters, digits, '-', '_', '.' only. A name with another character
-- (a combining mark included) is no tag: the store's memory twin
-- (calendarEventSlugs) refuses the same names.
--
-- Live-data safety: the column has a constant default (a catalogue-only
-- add); no existing row changes; rows are only added to topic_tags /
-- topic_tag_links. Hub pods still running when wf 20 applies it never read
-- a doc or event link as a topic: every topic read joins a topic's own
-- task_id (messages, issues), which no doc or event id is.

SET LOCAL lock_timeout = '5s';
-- FORCE RLS on the tag tables: the backfill works across workspaces.
SELECT set_config('app.rls_scope', 'operator', true);

-- 1. The kind.
ALTER TABLE topic_tag_links ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'topic'
    CONSTRAINT topic_tag_links_kind CHECK (kind IN ('topic', 'doc', 'event'));

-- tag_prune_unlinked is store.pruneTopicTagsTx: the workspace's given tags,
-- held FOR UPDATE, are deleted only while nothing links them.
CREATE OR REPLACE FUNCTION tag_prune_unlinked(tenant text, tags uuid[]) RETURNS void
    LANGUAGE plpgsql AS $$
BEGIN
    IF tags IS NULL OR cardinality(tags) = 0 THEN
        RETURN;
    END IF;
    PERFORM 1 FROM topic_tags WHERE tenant_id = tenant AND tag_id = ANY(tags) ORDER BY tag_id FOR UPDATE;
    DELETE FROM topic_tags t WHERE t.tenant_id = tenant AND t.tag_id = ANY(tags)
        AND NOT EXISTS (SELECT 1 FROM topic_tag_links k WHERE k.tenant_id = t.tenant_id AND k.tag_id = t.tag_id);
END
$$;

-- 2. A document's links go with it.
CREATE OR REPLACE FUNCTION doc_tags_drop() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    gone uuid[];
BEGIN
    DELETE FROM topic_tag_stamps WHERE tenant_id = OLD.tenant_id AND task_id = OLD.id;
    WITH d AS (DELETE FROM topic_tag_links WHERE tenant_id = OLD.tenant_id AND task_id = OLD.id AND kind = 'doc'
        RETURNING tag_id)
    SELECT array_agg(tag_id) INTO gone FROM d;
    PERFORM tag_prune_unlinked(OLD.tenant_id, gone);
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS doc_tags_drop ON workspace_doc;
CREATE TRIGGER doc_tags_drop AFTER DELETE ON workspace_doc
    FOR EACH ROW EXECUTE FUNCTION doc_tags_drop();

-- 3. A calendar entry's links follow its calendar tags.
CREATE OR REPLACE FUNCTION calendar_tag_slug(name text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT CASE WHEN s ~ '^[[:alnum:]_.-]{1,40}$' AND s ~ '[[:alnum:]]' AND octet_length(s) <= 128 THEN s END
    FROM (SELECT btrim(regexp_replace(lower(btrim(ltrim(btrim(normalize(name, NFC)), '#'))), '[[:space:]-]+', '-', 'g'), '-') AS s) x
$$;

-- calendar_event_tags_resync makes the entry's 'event' links equal to the
-- slugs of the calendar tag ids ids: the others are unlinked (their tags
-- pruned when nothing links them), the missing ones made and linked.
CREATE OR REPLACE FUNCTION calendar_event_tags_resync(tenant text, event uuid, ids text[], who text, at timestamptz)
    RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    now_slugs text[];
    gone uuid[];
BEGIN
    SELECT COALESCE(array_agg(DISTINCT x) FILTER (WHERE x IS NOT NULL), '{}') INTO now_slugs
    FROM calendar_tags c, calendar_tag_slug(c.name) AS x
    WHERE c.tenant_id = tenant AND c.tag_id = ANY(COALESCE(ids, '{}'));
    WITH d AS (
        DELETE FROM topic_tag_links k USING topic_tags t
        WHERE k.tenant_id = tenant AND k.task_id = event AND k.kind = 'event'
            AND t.tenant_id = k.tenant_id AND t.tag_id = k.tag_id AND NOT (t.slug = ANY(now_slugs))
        RETURNING k.tag_id)
    SELECT array_agg(tag_id) INTO gone FROM d;
    PERFORM tag_prune_unlinked(tenant, gone);
    IF cardinality(now_slugs) = 0 THEN
        RETURN;
    END IF;
    -- A prune that deleted a tag between the make and the hold leaves no row
    -- to hold: make it again (as topicTagHoldTx and 0371, three tries).
    FOR i IN 1..3 LOOP
        INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at)
        SELECT tenant, gen_random_uuid(), x, who, at FROM unnest(now_slugs) AS x
        ON CONFLICT (tenant_id, slug) DO NOTHING;
        PERFORM 1 FROM topic_tags WHERE tenant_id = tenant AND slug = ANY(now_slugs) ORDER BY tag_id FOR KEY SHARE;
        EXIT WHEN (SELECT count(*) FROM topic_tags WHERE tenant_id = tenant AND slug = ANY(now_slugs))
            = cardinality(now_slugs);
    END LOOP;
    INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
    SELECT tenant, event, t.tag_id, who, at, 'event'
    FROM topic_tags t WHERE t.tenant_id = tenant AND t.slug = ANY(now_slugs)
    ON CONFLICT DO NOTHING;
END
$$;

CREATE OR REPLACE FUNCTION calendar_event_tags_sync() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (OLD.tenant_id <> NEW.tenant_id OR OLD.event_id <> NEW.event_id)) THEN
        PERFORM calendar_event_tags_resync(OLD.tenant_id, OLD.event_id, '{}', 'calendar', now());
    END IF;
    IF TG_OP <> 'DELETE' THEN
        PERFORM calendar_event_tags_resync(NEW.tenant_id, NEW.event_id, NEW.tag_ids,
            left(COALESCE(NULLIF(NEW.creator_id, ''), 'calendar'), 64), now());
    END IF;
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS calendar_event_tags_sync ON calendar_events;
CREATE TRIGGER calendar_event_tags_sync AFTER INSERT OR DELETE OR UPDATE OF tag_ids, tenant_id, event_id ON calendar_events
    FOR EACH ROW EXECUTE FUNCTION calendar_event_tags_sync();

-- A renamed calendar tag re-links every entry that carries it.
CREATE OR REPLACE FUNCTION calendar_tag_rename_sync() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    e record;
BEGIN
    IF calendar_tag_slug(OLD.name) IS NOT DISTINCT FROM calendar_tag_slug(NEW.name) THEN
        RETURN NULL;
    END IF;
    FOR e IN SELECT event_id, tag_ids FROM calendar_events
            WHERE tenant_id = NEW.tenant_id AND NEW.tag_id = ANY(tag_ids) ORDER BY event_id LOOP
        PERFORM calendar_event_tags_resync(NEW.tenant_id, e.event_id, e.tag_ids,
            left(COALESCE(NULLIF(NEW.created_by, ''), 'calendar'), 64), now());
    END LOOP;
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS calendar_tag_rename_sync ON calendar_tags;
CREATE TRIGGER calendar_tag_rename_sync AFTER UPDATE OF name ON calendar_tags
    FOR EACH ROW EXECUTE FUNCTION calendar_tag_rename_sync();

-- 4. The backfill.
INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at)
SELECT DISTINCT ON (e.tenant_id, s.slug) e.tenant_id, gen_random_uuid(), s.slug,
       left(COALESCE(NULLIF(e.creator_id, ''), 'calendar'), 64), e.created_at
FROM calendar_events e
CROSS JOIN LATERAL (SELECT calendar_tag_slug(c.name) AS slug FROM calendar_tags c
    WHERE c.tenant_id = e.tenant_id AND c.tag_id = ANY(e.tag_ids)) s
WHERE s.slug IS NOT NULL
ORDER BY e.tenant_id, s.slug, e.created_at
ON CONFLICT (tenant_id, slug) DO NOTHING;

INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
SELECT DISTINCT ON (e.tenant_id, e.event_id, t.tag_id) e.tenant_id, e.event_id, t.tag_id,
       left(COALESCE(NULLIF(e.creator_id, ''), 'calendar'), 64), e.updated_at, 'event'
FROM calendar_events e
JOIN calendar_tags c ON c.tenant_id = e.tenant_id AND c.tag_id = ANY(e.tag_ids)
JOIN topic_tags t ON t.tenant_id = e.tenant_id AND t.slug = calendar_tag_slug(c.name)
ON CONFLICT DO NOTHING;

-- The backfill lost no tag: every (entry, slug) pair has its link.
DO $$
DECLARE
    missing bigint;
BEGIN
    SELECT count(*) INTO missing
    FROM calendar_events e
    JOIN calendar_tags c ON c.tenant_id = e.tenant_id AND c.tag_id = ANY(e.tag_ids)
    WHERE calendar_tag_slug(c.name) IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM topic_tag_links k JOIN topic_tags t ON t.tenant_id = k.tenant_id AND t.tag_id = k.tag_id
        WHERE k.tenant_id = e.tenant_id AND k.task_id = e.event_id AND k.kind = 'event'
            AND t.slug = calendar_tag_slug(c.name));
    IF missing > 0 THEN
        RAISE EXCEPTION '0381_global_tags_docs_events: % calendar tag(s) have no tag link', missing;
    END IF;
END
$$;
