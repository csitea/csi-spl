-- 0451_milestones_and_epic_dates.sql — milestones as records, and an epic's
-- start date, end date and milestone (SPL-9960, spec 112 section 13.3.1,
-- build row L11a). Forward-only, additive, idempotent.
--
--   milestones            one row per milestone of a workspace. "missed" is
--                         never stored: a read derives it from target_date.
--   issues.start_date,    an epic's or feature's own dates and its ONE
--   end_date,             milestone (owner HUM-10, msg 6cddc87d, Q1 = A);
--   milestone_id          NULL on every row of today and on every issue.
--
-- An epic KEEPS its deadline: since SPL-8737 every issue has one (owner msg
-- 53a21d8e, 2026-12-20), so the spec's backfill of deadline into end_date and
-- its "no deadline on an epic" CHECK are not here.
--
-- The running hub names none of these columns, so it works unchanged before
-- and after this file: they are nullable with no default (no row is
-- rewritten) and every CHECK passes on NULL.
--
-- Live-data safety: the three CHECKs and the foreign key on issues are added
-- NOT VALID, as 0305, so no old row is checked under the ACCESS EXCLUSIVE
-- lock (lock_timeout bounds only the wait for it). They STAY NOT VALID: every
-- old row holds NULL in the new columns, which all four admit, and every new
-- or changed row is checked all the same. No VALIDATE here: a file is one
-- transaction, so it would scan under that same lock.
-- What still reads issues once under the lock: the build of its two partial
-- indexes, both empty at first (CONCURRENTLY cannot run in a transaction).
--
-- SET CONSTRAINTS first, as 0210: `spool migrate --dry-run` applies every
-- pending file in ONE transaction, and a deferred trigger event on issues
-- (rdb 0194) would make the ALTER fail (SQLSTATE 55006).
-- DEPLOY ORDER: before the hub that reads or writes them (STORE-2).

SET CONSTRAINTS ALL IMMEDIATE;
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS milestones (
    milestone_id uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    title        text        NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
    description  text        NOT NULL DEFAULT '' CHECK (length(description) <= 4000),
    target_date  date        NOT NULL,
    status       text        NOT NULL DEFAULT 'planned' CHECK (status IN ('planned', 'active', 'reached', 'canceled')),
    goal_id      text        NOT NULL DEFAULT '' CHECK (goal_id = '' OR goal_id ~ '^G[0-9]{2}$'),
    reached_at   timestamptz NULL,
    created_by   text        NOT NULL CHECK (length(created_by) BETWEEN 1 AND 64),
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_by   text        NOT NULL CHECK (length(updated_by) BETWEEN 1 AND 64),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    deleted_at   timestamptz NULL,
    deleted_by   text        NULL,
    UNIQUE (tenant_id, milestone_id) -- the target of issues_milestone_fkey
);
CREATE INDEX IF NOT EXISTS milestones_tenant_date ON milestones (tenant_id, target_date) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS milestones_tenant_goal ON milestones (tenant_id, goal_id) WHERE goal_id <> '' AND deleted_at IS NULL;

ALTER TABLE milestones ENABLE ROW LEVEL SECURITY;
ALTER TABLE milestones FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON milestones;
CREATE POLICY tenant_scope ON milestones
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON milestones;
CREATE POLICY operator_scope ON milestones
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
-- The workspace delete counts every tenant table as this role (rdb 0414);
-- without the grant every workspace's count is refused, as 0448.
GRANT SELECT ON milestones TO spool_workspace_counter;

-- The foreign key holds the workspace too: an epic never names another
-- workspace's milestone. A deleted milestone clears the link, not the epic.
ALTER TABLE issues
    ADD COLUMN IF NOT EXISTS start_date   date NULL,
    ADD COLUMN IF NOT EXISTS end_date     date NULL,
    ADD COLUMN IF NOT EXISTS milestone_id uuid NULL,
    DROP CONSTRAINT IF EXISTS issues_date_range_check,
    DROP CONSTRAINT IF EXISTS issues_epic_dates_check,
    DROP CONSTRAINT IF EXISTS issues_milestone_epic_check,
    DROP CONSTRAINT IF EXISTS issues_milestone_fkey;
ALTER TABLE issues
    ADD CONSTRAINT issues_date_range_check CHECK (end_date >= start_date) NOT VALID,
    ADD CONSTRAINT issues_epic_dates_check
        CHECK ((start_date IS NULL AND end_date IS NULL) OR kind IN ('epic', 'feature')) NOT VALID,
    ADD CONSTRAINT issues_milestone_epic_check CHECK (milestone_id IS NULL OR kind IN ('epic', 'feature')) NOT VALID,
    ADD CONSTRAINT issues_milestone_fkey FOREIGN KEY (tenant_id, milestone_id)
        REFERENCES milestones (tenant_id, milestone_id) ON DELETE SET NULL (milestone_id) NOT VALID;
CREATE INDEX IF NOT EXISTS issues_epic_dates_idx ON issues (tenant_id, start_date, end_date)
    WHERE kind IN ('epic', 'feature') AND deleted_at IS NULL AND (start_date IS NOT NULL OR end_date IS NOT NULL);
CREATE INDEX IF NOT EXISTS issues_milestone_idx ON issues (tenant_id, milestone_id) WHERE milestone_id IS NOT NULL AND deleted_at IS NULL;
