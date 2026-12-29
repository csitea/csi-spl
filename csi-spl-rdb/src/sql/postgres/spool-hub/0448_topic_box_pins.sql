-- 0448_topic_box_pins.sql - discussion-level box pins (spec 164 section
-- 11.2, build row D1, SPL-9335). Forward-only, additive: one new, empty
-- table; no existing table is touched. Idempotent.
--
--   topic_box_pins  the boxes a discussion is pinned to. No row for a topic
--                   = its channel's pins (channel_box_pins, rdb 0246). The
--                   FK to pins catches a box the workspace never pinned; a
--                   revoked pin keeps its row, so the hub's write check
--                   refuses a revoked box.
--
-- No FK to a topic: there is no topics table (topic_heads is a trigger
-- projection of messages, rdb 0144); keyed as topic_pauses (rdb 0297). The
-- store's topic delete and channel move remove the rows.
--
-- The change_stamp trigger (rdb 0103): a pin moves the tenant's stamp, so a
-- stamped topic-list read never answers 304 with the old badge.
--
-- Runtime grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: before the hub that reads it.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS topic_box_pins (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    task_id    uuid        NOT NULL,
    box_id     text        NOT NULL,
    pinned_at  timestamptz NOT NULL DEFAULT now(),
    pinned_by  text        NOT NULL CHECK (pinned_by <> '' AND length(pinned_by) <= 64), -- HUM-<n>, or 'operator'
    PRIMARY KEY (tenant_id, task_id, box_id),
    FOREIGN KEY (tenant_id, box_id) REFERENCES pins (tenant_id, box_id) ON DELETE CASCADE
);
-- "which topics pin this box"; the primary key serves the per-topic read.
CREATE INDEX IF NOT EXISTS topic_box_pins_box ON topic_box_pins (tenant_id, box_id);

ALTER TABLE topic_box_pins ENABLE ROW LEVEL SECURITY;
ALTER TABLE topic_box_pins FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON topic_box_pins;
CREATE POLICY tenant_scope ON topic_box_pins
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON topic_box_pins;
CREATE POLICY operator_scope ON topic_box_pins
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- The workspace delete's counting door (rdb 0414) counts every tenant table
-- as this role; operator_scope lets it see the rows, SELECT it needs here
-- (as 0423, 0428), else every workspace's count is refused (42501).
GRANT SELECT ON topic_box_pins TO spool_workspace_counter;

DROP TRIGGER IF EXISTS change_stamp ON topic_box_pins;
CREATE CONSTRAINT TRIGGER change_stamp AFTER INSERT OR UPDATE OR DELETE ON topic_box_pins
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump();
