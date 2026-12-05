-- 0356_topic_free_requests.sql - Free up resources and Close lane on a
-- discussion (spec 186 section 7.1.9, SPL-7064). Forward-only, idempotent
-- (a second apply changes nothing).
--
-- Owner HUM-10 (t1 9eef3919, msg 2f513dab): "there should be also an
-- explicit - free-up resources , which basiclly means that wheterver there
-- is an opened agent it will be prompted to stop and save the discussino ,
-- but exit immediately and if he is not within a reasonable time - killed".
--
--   topic_free_requests  one row per topic: the last request to free its
--                        agents, who made it, when, and its scope ('all':
--                        every lane and single-topic seat; 'lanes': the
--                        task lanes only). No row = none. A new request
--                        overwrites the row; the hub answers only a request
--                        younger than its window (hub/topic_free.go), so an
--                        old row is inert and nothing deletes it.
--
-- Its own table, as topic_pauses (rdb 0297): no paused state, no issue is
-- touched, nothing resumes. The box action do_spl_paused_seats_free reads
-- the request through lane_op paused and frees the lanes.
--
-- Live-data safety: one new, empty table; no existing table is touched.
-- Runtime grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: any time before the hub that reads it.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS topic_free_requests (
    tenant_id    text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    task_id      uuid        NOT NULL,
    scope        text        NOT NULL CHECK (scope IN ('all', 'lanes')),
    requested_by text        NOT NULL CHECK (requested_by <> '' AND length(requested_by) <= 64),
    requested_at timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, task_id)
);

-- RLS in the 0021 fail-closed NULLIF shape, as topic_pauses (rdb 0297): a
-- tenant reads and writes only its own rows; the operator scope sees
-- everything.
ALTER TABLE topic_free_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE topic_free_requests FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON topic_free_requests;
CREATE POLICY tenant_scope ON topic_free_requests
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON topic_free_requests;
CREATE POLICY operator_scope ON topic_free_requests
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
