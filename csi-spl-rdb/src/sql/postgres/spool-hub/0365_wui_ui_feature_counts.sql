-- 0365_wui_ui_feature_counts.sql - the WUI usage counter (SPL-7607, spec 027
-- lazy-load study row L0). Forward-only; re-applies cleanly (IF NOT EXISTS,
-- DROP POLICY IF EXISTS), like 0356 and 0361.
--
-- Owner, poll 227a22c7 (A): the next lazy-load round ranks the rarely used
-- parts of the web UI by real opens, not by code reachability. One row per
-- (workspace, day, feature) holds how often that feature was opened.
--
--   wui_ui_feature_counts  a daily counter per workspace and feature key.
--                          The hub adds to it (INSERT .. ON CONFLICT DO
--                          UPDATE); nothing else writes it. The hub's
--                          retention sweep deletes days older than
--                          store.UIFeatureCountRetention (90 days).
--
-- No personal data: no user id, session id, email, name, IP, user-agent,
-- URL, topic, channel, message or issue id, no text. tenant_id and day come
-- from the hub (the session and its clock), never from the request body.
-- feature_key is one of the hub's allow-listed keys (store.UIFeatureKeys);
-- the CHECK below holds the key shape, so no free text fits even if the
-- allow-list grows.
--
-- The runtime grants come from the default privileges of
-- spool-hub-roles/runtime-grants.sql, like every table since 017.
-- DEPLOY ORDER: apply BEFORE the hub that writes this table.

CREATE TABLE IF NOT EXISTS wui_ui_feature_counts (
    tenant_id   text   NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    day         date   NOT NULL,
    feature_key text   NOT NULL CHECK (feature_key ~ '^(dialog|panel|action|composer|route):[a-z0-9_]{1,40}$'),
    opens       bigint NOT NULL CHECK (opens >= 0),
    PRIMARY KEY (tenant_id, day, feature_key)
);
-- The retention prune: every workspace at once.
CREATE INDEX IF NOT EXISTS wui_ui_feature_counts_day ON wui_ui_feature_counts (day);

-- RLS in the 0106 shape, with the empty-setting guard (NULLIF).
ALTER TABLE wui_ui_feature_counts ENABLE ROW LEVEL SECURITY;
ALTER TABLE wui_ui_feature_counts FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON wui_ui_feature_counts;
CREATE POLICY tenant_scope ON wui_ui_feature_counts
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON wui_ui_feature_counts;
CREATE POLICY operator_scope ON wui_ui_feature_counts
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
