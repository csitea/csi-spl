-- 0450_workspace_cluster_share.sql - each workspace's min and max share of
-- the cluster per time window, and what its lanes use (spec 199 section 4.3,
-- build row B1a part 1, SPL-7152). Forward-only, additive, idempotent.
--
--   workspace_cluster_shares  one schedule per workspace. A member reads the
--                             own row; only the operator scope writes. The
--                             API checks the windows; the rule that all mins
--                             together stay within 100 % is checked on write
--                             (spec 199 4.4), not by a CHECK.
--   box_lane_usage            CPU and RAM per lane, one row per box tick.
--   cluster_share_waiting     the placer's last published waiting set (2.6).
--   work_tenant               on fleet_asks and fleet_lanes: the workspace
--                             the row works for; NULL = the operator's own.
--
-- operator_audit takes set_cluster_share and delete_cluster_share: every
-- write of a schedule leaves a row there (4.3, audit trail).
--
-- Runtime grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: before the hub that reads it.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS workspace_cluster_shares (
    tenant_id       text        PRIMARY KEY REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    timezone        text        NOT NULL DEFAULT 'Europe/Berlin' CHECK (length(timezone) BETWEEN 1 AND 64),
    default_min_pct integer     NOT NULL DEFAULT 0 CHECK (default_min_pct BETWEEN 0 AND 100),
    default_max_pct integer     NOT NULL DEFAULT 100 CHECK (default_max_pct BETWEEN 0 AND 100),
    windows         jsonb       NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(windows) = 'array'),
    enabled         boolean     NOT NULL DEFAULT true,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    updated_by      text        NOT NULL CHECK (length(updated_by) BETWEEN 1 AND 64),
    CONSTRAINT workspace_cluster_shares_min_max CHECK (default_min_pct <= default_max_pct)
);
ALTER TABLE workspace_cluster_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_cluster_shares FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON workspace_cluster_shares;
CREATE POLICY tenant_scope ON workspace_cluster_shares
    FOR SELECT
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON workspace_cluster_shares;
CREATE POLICY operator_scope ON workspace_cluster_shares
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- Operator scope only, as fleet_token_burn_events (rdb 0199, 0229).
CREATE TABLE IF NOT EXISTS box_lane_usage (
    id          bigserial   PRIMARY KEY,
    box         text        NOT NULL CHECK (box ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    writer_box  text        NOT NULL CHECK (writer_box ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    at          timestamptz NOT NULL,
    agent_id    text        NOT NULL CHECK (length(agent_id) BETWEEN 1 AND 100),
    work_tenant text        NULL CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    cpu_cores   real        NOT NULL CHECK (cpu_cores >= 0 AND cpu_cores <= 100000),
    rss_kb      bigint      NOT NULL CHECK (rss_kb >= 0),
    swap_kb     bigint      NOT NULL CHECK (swap_kb >= 0)
);
CREATE INDEX IF NOT EXISTS box_lane_usage_box_at ON box_lane_usage (box, at DESC);
CREATE INDEX IF NOT EXISTS box_lane_usage_work_tenant_at
    ON box_lane_usage (work_tenant, at DESC) WHERE work_tenant IS NOT NULL;
CREATE INDEX IF NOT EXISTS box_lane_usage_at ON box_lane_usage (at); -- the 30-day prune
ALTER TABLE box_lane_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE box_lane_usage FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS operator_scope ON box_lane_usage;
CREATE POLICY operator_scope ON box_lane_usage
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- Replaced whole on each placer tick; operator scope only. No FK: a published
-- id of a workspace deleted meanwhile must not fail the tick.
CREATE TABLE IF NOT EXISTS cluster_share_waiting (
    tenant_id     text        PRIMARY KEY CHECK (tenant_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    published_at  timestamptz NOT NULL,
    stalled_until timestamptz NULL
);
ALTER TABLE cluster_share_waiting ENABLE ROW LEVEL SECURITY;
ALTER TABLE cluster_share_waiting FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS operator_scope ON cluster_share_waiting;
CREATE POLICY operator_scope ON cluster_share_waiting
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

ALTER TABLE fleet_asks ADD COLUMN IF NOT EXISTS work_tenant text NULL
    CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');
ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS work_tenant text NULL
    CHECK (work_tenant ~ '^[a-z0-9][a-z0-9-]{0,31}$');
CREATE INDEX IF NOT EXISTS fleet_lanes_work_tenant_live
    ON fleet_lanes (work_tenant) WHERE state = 'live' AND work_tenant IS NOT NULL;

-- The workspace delete's counting door (rdb 0414) counts every tenant table
-- as this role (as 0423, 0428, 0448).
GRANT SELECT ON workspace_cluster_shares, cluster_share_waiting TO spool_workspace_counter;

ALTER TABLE operator_audit DROP CONSTRAINT IF EXISTS operator_audit_action_check;
ALTER TABLE operator_audit ADD CONSTRAINT operator_audit_action_check
    CHECK (action IN ('list', 'read', 'create', 'update', 'suspend', 'resume', 'archive',
                      'set_agent_caps', 'delete_agent_cap', 'mint_join_token',
                      'cancel_workspace', 'purge_workspace', 'delete_workspace',
                      'set_cluster_share', 'delete_cluster_share'));
