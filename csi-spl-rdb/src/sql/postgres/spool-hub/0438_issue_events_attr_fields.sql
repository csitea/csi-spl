-- 0438_issue_events_attr_fields.sql — the issue history records a change of
-- the 11 field columns of rdb 0434 (SPL-9355, spec 135 section 14.2 item 2,
-- build row P2-01b). Forward-only.
--
-- Owner HUM-10, t1 3bd6710e, msg 6b5d6f36: every attribute in its own
-- non-null text field. Each of them is now a column, so a change of one is a
-- 'changed' row of issue_events, as a change of the description is:
--
--   issue_events.field  may be attr_context, attr_scope, attr_acceptance,
--                       attr_anchor, attr_type, dod_ac, dod_review, dod_go,
--                       dod_checks, dod_trace, dod_deploy. The CHECK of rdb
--                       0347 is replaced by the same list plus those 11.
--   old_value/new_value NULL for the 11, as for 'description': the history
--                       says that a field changed and who changed it, not
--                       the text.
--   the backfill switch while current_setting('app.issue_attr_backfill',
--                       true) = 'on' (P2-08 sets it with SET LOCAL) a change
--                       of the 11 adds no row: copying a line of today's
--                       description into its field is not an edit, and
--                       without the switch every issue would get up to 11
--                       rows in the name of its last editor. Every other
--                       field is recorded as before, switch or not.
--
-- The trigger function is the one of rdb 0347 (the latest definition on
-- master; 0390 only reads it) with those 11 rows added after 'reviewer'.
--
-- Safe to run twice by hand: the CHECK is dropped IF EXISTS and added again,
-- the function is CREATE OR REPLACE. lock_timeout: a busy issue_events makes
-- the ALTER fail after 5 s instead of queueing the readers behind it; the
-- file rolls back and the next deploy applies it again.
-- DEPLOY ORDER: after 0434 (the columns). The old hub writes none of the 11,
-- so under it this file adds no row.

SET LOCAL lock_timeout = '5s';

ALTER TABLE issue_events DROP CONSTRAINT IF EXISTS issue_events_field_check;
ALTER TABLE issue_events ADD CONSTRAINT issue_events_field_check
    CHECK (field IN ('', 'title', 'description', 'status', 'priority', 'level',
                     'assignee', 'kind', 'parent', 'deadline', 'labels', 'reviewer',
                     'attr_context', 'attr_scope', 'attr_acceptance', 'attr_anchor', 'attr_type',
                     'dod_ac', 'dod_review', 'dod_go', 'dod_checks', 'dod_trace', 'dod_deploy'));

CREATE OR REPLACE FUNCTION issue_events_record() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    who   text := left(NEW.updated_by, 64);
    ts    timestamptz := CASE WHEN TG_OP = 'UPDATE' AND NEW.updated_at IS DISTINCT FROM OLD.updated_at
                              THEN NEW.updated_at ELSE now() END;
    attrs boolean := current_setting('app.issue_attr_backfill', true) IS DISTINCT FROM 'on';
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
        (1,  'title',           OLD.title,                         NEW.title,                         OLD.title IS DISTINCT FROM NEW.title),
        (2,  'description',     NULL,                              NULL,                              OLD.description IS DISTINCT FROM NEW.description),
        (3,  'status',          OLD.status,                        NEW.status,                        OLD.status IS DISTINCT FROM NEW.status),
        (4,  'priority',        OLD.priority::text,                NEW.priority::text,                OLD.priority IS DISTINCT FROM NEW.priority),
        (5,  'level',           OLD.level::text,                   NEW.level::text,                   OLD.level IS DISTINCT FROM NEW.level),
        (6,  'assignee',        OLD.assignee,                      NEW.assignee,                      OLD.assignee IS DISTINCT FROM NEW.assignee),
        (7,  'kind',            OLD.kind,                          NEW.kind,                          OLD.kind IS DISTINCT FROM NEW.kind),
        (8,  'parent',          OLD.parent_number::text,           NEW.parent_number::text,           OLD.parent_number IS DISTINCT FROM NEW.parent_number),
        (9,  'deadline',        issue_event_ts(OLD.deadline),      issue_event_ts(NEW.deadline),      OLD.deadline IS DISTINCT FROM NEW.deadline),
        (10, 'labels',          array_to_string(OLD.labels, ','),  array_to_string(NEW.labels, ','),  OLD.labels IS DISTINCT FROM NEW.labels),
        (11, 'reviewer',        coalesce(OLD.reviewer, ''),        coalesce(NEW.reviewer, ''),        OLD.reviewer IS DISTINCT FROM NEW.reviewer),
        (12, 'attr_context',    NULL,                              NULL,                              attrs AND OLD.attr_context IS DISTINCT FROM NEW.attr_context),
        (13, 'attr_scope',      NULL,                              NULL,                              attrs AND OLD.attr_scope IS DISTINCT FROM NEW.attr_scope),
        (14, 'attr_acceptance', NULL,                              NULL,                              attrs AND OLD.attr_acceptance IS DISTINCT FROM NEW.attr_acceptance),
        (15, 'attr_anchor',     NULL,                              NULL,                              attrs AND OLD.attr_anchor IS DISTINCT FROM NEW.attr_anchor),
        (16, 'attr_type',       NULL,                              NULL,                              attrs AND OLD.attr_type IS DISTINCT FROM NEW.attr_type),
        (17, 'dod_ac',          NULL,                              NULL,                              attrs AND OLD.dod_ac IS DISTINCT FROM NEW.dod_ac),
        (18, 'dod_review',      NULL,                              NULL,                              attrs AND OLD.dod_review IS DISTINCT FROM NEW.dod_review),
        (19, 'dod_go',          NULL,                              NULL,                              attrs AND OLD.dod_go IS DISTINCT FROM NEW.dod_go),
        (20, 'dod_checks',      NULL,                              NULL,                              attrs AND OLD.dod_checks IS DISTINCT FROM NEW.dod_checks),
        (21, 'dod_trace',       NULL,                              NULL,                              attrs AND OLD.dod_trace IS DISTINCT FROM NEW.dod_trace),
        (22, 'dod_deploy',      NULL,                              NULL,                              attrs AND OLD.dod_deploy IS DISTINCT FROM NEW.dod_deploy)
    ) AS c (ord, field, o, n, changed)
    WHERE c.changed
    ORDER BY c.ord;
    RETURN NULL;
END
$$;
