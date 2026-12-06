-- 0371_global_tags.sql - one tag table for every object kind (spec 196
-- section 8, SPL-7387). Forward-only, idempotent (a second apply changes
-- nothing).
--
-- Owner HUM-10 (t1 da6aac64, 2026-12-06): "Tags should be global." ... "we
-- have tags also on the issues. Those should be combined into one
-- structure, one table structure." ... "the search should be able to find
-- any of the documents by using the tag:tag-name function".
--
-- The one structure is rdb 0328's: topic_tags is the workspace's tag list,
-- topic_tag_links one row per (object, tag). An object is named by its
-- task_id: a topic and a discussion are topics, and an issue is named by its
-- discussion's task_id (issues.task_id, UNIQUE per tenant), so an issue's
-- tags and its discussion's tags are one set. A Qto document joins later
-- (no UI or function now, owner).
--
--   1. issue_label_tag_slug  an issue label id as a tag slug: label ids
--                            (0047: ^[a-z0-9][a-z0-9-]{0,39}$) are already
--                            lower-case slugs; the tag rule (spec 196 2.3)
--                            also folds a run of '-' into one and trims a
--                            trailing '-'.
--   2. backfill              every label of every issue row (live, archived
--                            and deleted alike, so no row is lost) becomes a
--                            link on the issue's task_id; the tag is made in
--                            topic_tags when the workspace has no tag of
--                            that slug. A check at the end refuses the file
--                            when any (issue, label) pair has no link.
--   3. issue_tags_sync       keeps the links equal to issues.labels on every
--                            later write, whichever writer: the hub's create
--                            and update, a channel move's copy, a hand fix.
--                            A label removed from an issue unlinks it, and
--                            the tag goes when no object links it any more
--                            (the 2.3 prune: FOR UPDATE first, then the
--                            delete re-checks, as pruneTopicTagsTx).
--
-- issues.labels and issue_labels (name, colour) stay: the issue pages, the
-- label: operator and the label catalogue read them unchanged; the links are
-- the one cross-kind index that tag: searches (spec 196 section 8.2).
--
-- Live-data safety: no existing row changes or goes; rows are only added to
-- topic_tags / topic_tag_links (ON CONFLICT DO NOTHING). The hub pods still
-- running when wf 20 applies it keep working: their tag counts skip issue
-- discussions (ViewTopicTags), and a topic read that shows an issue's
-- discussion now lists the issue's labels as its tags, which is the owner's
-- one set. So it is safe before the hub that uses it.

SET LOCAL lock_timeout = '5s';
-- FORCE RLS on both tables: the backfill works across workspaces.
SELECT set_config('app.rls_scope', 'operator', true);

-- 1. The slug of a label id.
CREATE OR REPLACE FUNCTION issue_label_tag_slug(label text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT NULLIF(btrim(regexp_replace(lower(label), '-{2,}', '-', 'g'), '-'), '')
$$;

-- 2. The backfill.
INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at)
SELECT DISTINCT ON (i.tenant_id, s.slug) i.tenant_id, gen_random_uuid(), s.slug,
       left(COALESCE(NULLIF(i.created_by, ''), 'issue'), 64), i.created_at
FROM issues i
CROSS JOIN LATERAL (SELECT issue_label_tag_slug(l) AS slug FROM unnest(i.labels) AS l) s
WHERE s.slug IS NOT NULL
ORDER BY i.tenant_id, s.slug, i.created_at
ON CONFLICT (tenant_id, slug) DO NOTHING;

INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at)
SELECT DISTINCT ON (i.tenant_id, i.task_id, t.tag_id) i.tenant_id, i.task_id, t.tag_id,
       left(COALESCE(NULLIF(i.updated_by, ''), 'issue'), 64), i.updated_at
FROM issues i
CROSS JOIN LATERAL unnest(i.labels) AS l
JOIN topic_tags t ON t.tenant_id = i.tenant_id AND t.slug = issue_label_tag_slug(l)
ON CONFLICT DO NOTHING;

-- The backfill lost no label: every (issue, label) pair has its link.
DO $$
DECLARE
    missing bigint;
BEGIN
    SELECT count(*) INTO missing
    FROM issues i CROSS JOIN LATERAL unnest(i.labels) AS l
    WHERE issue_label_tag_slug(l) IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM topic_tag_links k JOIN topic_tags t ON t.tenant_id = k.tenant_id AND t.tag_id = k.tag_id
        WHERE k.tenant_id = i.tenant_id AND k.task_id = i.task_id AND t.slug = issue_label_tag_slug(l));
    IF missing > 0 THEN
        RAISE EXCEPTION '0371_global_tags: % issue label(s) have no tag link', missing;
    END IF;
END
$$;

-- 3. The sync. AFTER ROW: labels are a text[] of the row, so the trigger
-- unlinks the slugs the old row had and the new one has not, then links the
-- new row's slugs (ON CONFLICT DO NOTHING: a slug already linked, by the
-- issue or by a topic tag on its discussion, stays as it is).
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
                WHERE k.tenant_id = OLD.tenant_id AND k.task_id = OLD.task_id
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
        INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at)
        SELECT NEW.tenant_id, NEW.task_id, t.tag_id, who, NEW.updated_at
        FROM topic_tags t WHERE t.tenant_id = NEW.tenant_id AND t.slug = ANY(now_slugs)
        ON CONFLICT DO NOTHING;
    END IF;
    RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS issue_tags_sync ON issues;
CREATE TRIGGER issue_tags_sync AFTER INSERT OR DELETE OR UPDATE OF labels, tenant_id, task_id ON issues
    FOR EACH ROW EXECUTE FUNCTION issue_tags_sync();
