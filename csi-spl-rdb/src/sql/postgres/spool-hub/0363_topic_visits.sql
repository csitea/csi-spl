-- 0363_topic_visits.sql - a member's topic opens, for the left panel's Recent
-- tab (SPL-7385). Forward-only, additive, idempotent.
--
-- Owner HUM-10, t1 4aebdaf5 (2026-12-06): "Recent should be defined by the
-- most visited topics that particular user has visited", then "not today's,
-- but the last 24 hours: just the last 24 hours' most visited topics". One row
-- per open of a topic by a member (POST /v1/me/visits); Recent counts a
-- member's rows of the last 24 hours per topic, most first (GET /v1/me/visits).
-- A write deletes that member's rows older than 24 hours, so the table holds
-- one day of opens per member and nothing older.
--
--   task_id  the topic opened (a uuid, checked by the hub)
--   at       when it was opened (the hub's clock)
--
-- No personal data beyond the member id and the topic ids they opened, kept
-- 24 hours. RLS: the 0098 read_marks shape (a member's own rows in its tenant
-- scope; the operator scope for the purge).
-- Live-data safety: one new empty table.
-- DEPLOY ORDER: apply BEFORE the hub that reads it (wf 20 does).

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS topic_visits (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    member_id  text        NOT NULL CHECK (member_id <> ''),
    task_id    text        NOT NULL CHECK (task_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    at         timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS topic_visits_member_at ON topic_visits (tenant_id, member_id, at);

ALTER TABLE topic_visits ENABLE ROW LEVEL SECURITY;
ALTER TABLE topic_visits FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON topic_visits;
CREATE POLICY tenant_scope ON topic_visits
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON topic_visits;
CREATE POLICY operator_scope ON topic_visits
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
