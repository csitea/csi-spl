-- 0426_issue_attr_columns.sql — an issue's fields each in its own column
-- (SPL-9355, spec 135 section 14, build row P2-01). Forward-only.
--
-- Owner HUM-10, t1 3bd6710e, msg 6b5d6f36: "Start dividing all of the
-- just-written fields for DOD acceptance criteria, and so on and so forth,
-- into their own non-null text fields, and also modify the data attributes of
-- the underlying table in the database as well." Msg 1b3a8f12: "The
-- description should still be there anyway." issues.description is kept as
-- it is.
--
--   issues.attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type
--   issues.dod_ac, dod_review, dod_go, dod_checks, dod_trace, dod_deploy
--     text NOT NULL DEFAULT 'to be defined'. An INSERT that names none of
--     them (today's hub) stores 'to be defined' in each.
--
-- NO BACKFILL HERE. Copying the fields out of today's descriptions is its own
-- later migration (P2-08), after the new hub writes these columns. One file is
-- one transaction (store/migrate.go applyMigration), so an UPDATE of every
-- issue here would hold the ACCESS EXCLUSIVE lock of this ALTER for as long as
-- it ran. With a constant default an ADD COLUMN is a catalogue change on
-- PostgreSQL 11+, no table rewrite: the lock is held for milliseconds.
--
-- lock_timeout: a busy issues table makes the ALTER fail after 5 s instead of
-- queueing every read behind it; the file rolls back, `spool migrate` exits
-- non-zero and the deploy stops before the roll, the old revision serving.
-- The next deploy applies it again. The statement re-runs cleanly.
-- DEPLOY ORDER: before any hub that reads or writes these columns.

SET LOCAL lock_timeout = '5s';

ALTER TABLE issues
    ADD COLUMN IF NOT EXISTS attr_context    text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS attr_scope      text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS attr_acceptance text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS attr_anchor     text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS attr_type       text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_ac          text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_review      text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_go          text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_checks      text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_trace       text NOT NULL DEFAULT 'to be defined',
    ADD COLUMN IF NOT EXISTS dod_deploy      text NOT NULL DEFAULT 'to be defined';
