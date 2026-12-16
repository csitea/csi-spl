-- 0395_issue_assignee_default_created_by.sql — an issue filed with no
-- assignee is assigned to its reporter (created_by). Forward-only.
--
-- Owner, typed into the orchestrator seat's terminal 2026-12-16 ~10:30Z: "can you DDL a
-- change that if no assignee is provided the reporter value will be taken",
-- then "yes it should take the value of the created_by". The same day the
-- owner had every empty assignee set to c-001@sat by hand (dev 60, prd 2100
-- rows), so this migration has no backfill.
--
--   issues.assignee  a BEFORE INSERT trigger copies created_by into an empty
--                    assignee, but only when created_by passes
--                    issues_assignee_check (rdb 0238): a 'hub' reporter is
--                    not an id, so that row stays unassigned instead of
--                    failing the insert. An UPDATE that clears the assignee
--                    is left alone: unassigning stays possible.
--
-- Idempotent (CREATE OR REPLACE, DROP TRIGGER IF EXISTS): it was first run by
-- hand on dev and prd before this file landed.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION issues_assignee_from_created_by() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.assignee = ''
       AND NEW.created_by ~ '^([acgmoqu]-(00[1-9]|0[1-9][0-9]|[1-9][0-9]{2})|[A-Z]{2,4}-[0-9]+)(@[a-z0-9][a-z0-9-]{0,31})?$' THEN
        NEW.assignee := NEW.created_by;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS issues_assignee_from_created_by ON issues;
CREATE TRIGGER issues_assignee_from_created_by
    BEFORE INSERT ON issues
    FOR EACH ROW EXECUTE FUNCTION issues_assignee_from_created_by();
