-- 0347_issue_reviewer.sql — every issue gets a reviewer (SPL-7177, spec 039
-- section Reviewer). Forward-only.
--
-- Owner HUM-10, csitea owner topic 283e1d2c, msg 42d8973b (answer A to poll
-- 673e4400): "Yes: add a reviewer field to every issue, set when the review
-- is queued". Assignee = the lane that builds; reviewer = the R7 seat that
-- reviews it.
--
--   issues.reviewer  NULL = none; else one agent id, bare or <ID>@<box>, in
--                    the new grammar of rdb 0238 (no legacy CLE-*: the column
--                    is born after the cutoff). A member HUM-* / GST-* is
--                    refused: the reviewer is a seat, not a person. The
--                    hub stores the id as given and never asks the roster: a
--                    queued R7 seat is set before it announces.
--   issue_events     a reviewer change is a 'changed' row with field
--                    'reviewer', so the issue keeps only the CURRENT reviewer
--                    and every earlier round is in its History tab. The
--                    trigger function of rdb 0181 is replaced with the same
--                    body plus that row (NULL reads as '').
--
-- Adding a nullable column with no default rewrites no row.

SET LOCAL lock_timeout = '5s';

ALTER TABLE issues ADD COLUMN reviewer text NULL
    CONSTRAINT issues_reviewer_check
    CHECK (reviewer ~ '^[acgmoqu]-(00[1-9]|0[1-9][0-9]|[1-9][0-9]{2})(@[a-z0-9][a-z0-9-]{0,31})?$');

ALTER TABLE issue_events DROP CONSTRAINT issue_events_field_check;
ALTER TABLE issue_events ADD CONSTRAINT issue_events_field_check
    CHECK (field IN ('', 'title', 'description', 'status', 'priority', 'level',
                     'assignee', 'kind', 'parent', 'deadline', 'labels', 'reviewer'));

CREATE OR REPLACE FUNCTION issue_events_record() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    who text := left(NEW.updated_by, 64);
    ts  timestamptz := CASE WHEN TG_OP = 'UPDATE' AND NEW.updated_at IS DISTINCT FROM OLD.updated_at
                            THEN NEW.updated_at ELSE now() END;
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO issue_events (tenant_id, number, at, actor, event)
        VALUES (NEW.tenant_id, NEW.number, NEW.created_at, left(NEW.created_by, 64), 'created');
        RETURN NULL;
    END IF;

    IF NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL THEN
        INSERT INTO issue_events (tenant_id, number, at, actor, event)
        VALUES (NEW.tenant_id, NEW.number, NEW.deleted_at, left(coalesce(NEW.deleted_by, who), 64), 'deleted');
    ELSIF NEW.deleted_at IS NULL AND OLD.deleted_at IS NOT NULL THEN
        INSERT INTO issue_events (tenant_id, number, at, actor, event)
        VALUES (NEW.tenant_id, NEW.number, ts, who, 'restored');
    END IF;
    IF NEW.archived_at IS NOT NULL AND OLD.archived_at IS NULL THEN
        INSERT INTO issue_events (tenant_id, number, at, actor, event)
        VALUES (NEW.tenant_id, NEW.number, NEW.archived_at, left(coalesce(NEW.archived_by, who), 64), 'archived');
    ELSIF NEW.archived_at IS NULL AND OLD.archived_at IS NOT NULL THEN
        INSERT INTO issue_events (tenant_id, number, at, actor, event)
        VALUES (NEW.tenant_id, NEW.number, ts, who, 'unarchived');
    END IF;

    INSERT INTO issue_events (tenant_id, number, at, actor, event, field, old_value, new_value)
    SELECT NEW.tenant_id, NEW.number, ts, who, 'changed', c.field, left(c.o, 1000), left(c.n, 1000)
    FROM (VALUES
        (1,  'title',       OLD.title,                         NEW.title,                         OLD.title IS DISTINCT FROM NEW.title),
        (2,  'description', NULL,                              NULL,                              OLD.description IS DISTINCT FROM NEW.description),
        (3,  'status',      OLD.status,                        NEW.status,                        OLD.status IS DISTINCT FROM NEW.status),
        (4,  'priority',    OLD.priority::text,                NEW.priority::text,                OLD.priority IS DISTINCT FROM NEW.priority),
        (5,  'level',       OLD.level::text,                   NEW.level::text,                   OLD.level IS DISTINCT FROM NEW.level),
        (6,  'assignee',    OLD.assignee,                      NEW.assignee,                      OLD.assignee IS DISTINCT FROM NEW.assignee),
        (7,  'kind',        OLD.kind,                          NEW.kind,                          OLD.kind IS DISTINCT FROM NEW.kind),
        (8,  'parent',      OLD.parent_number::text,           NEW.parent_number::text,           OLD.parent_number IS DISTINCT FROM NEW.parent_number),
        (9,  'deadline',    issue_event_ts(OLD.deadline),      issue_event_ts(NEW.deadline),      OLD.deadline IS DISTINCT FROM NEW.deadline),
        (10, 'labels',      array_to_string(OLD.labels, ','),  array_to_string(NEW.labels, ','),  OLD.labels IS DISTINCT FROM NEW.labels),
        (11, 'reviewer',    coalesce(OLD.reviewer, ''),        coalesce(NEW.reviewer, ''),        OLD.reviewer IS DISTINCT FROM NEW.reviewer)
    ) AS c (ord, field, o, n, changed)
    WHERE c.changed
    ORDER BY c.ord;
    RETURN NULL;
END
$$;
