-- 0341_workspace_kind_pauses.sql - an agent kind's pause per workspace, kind
-- and box (spec 192 row L5, section 6.2 items 3-5; build plan v1.0 sections
-- 3.5 and 2.4 N3). Forward-only, additive.
--
-- rdb 0149's tenants.fleet_agent_kinds_paused is one pause per kind on the
-- operator workspace's row, for every box. A box whose login was switched
-- must lift only its own pause, never one another box still needs (R8), and
-- one workspace never lifts or sets another's (R10): one row per
-- (tenant_id, kind, box_id).
--
--   until      the pause runs until then; a lift that reports its seat
--              restarts keeps the row with until = the lift, so the AI
--              vendors page shows them (restarted, skipped)
--   reason     at most 200 characters (store.MaxPauseReason)
--   restarted  the seats the box restarted on the lift, else NULL
--   skipped    the seats it could not restore, by agent id
--
-- The hub bounds until to store.MaxKindPause (8 days) ahead. The legacy
-- column stays: the hub keeps it as the operator workspace's latest live
-- box pause per kind, for the box readers not moved over yet.
-- RLS: tenant_scope + operator_scope, as rdb 0336.
-- DEPLOY ORDER: apply BEFORE the hub that writes it (wf 20 does).

SET LOCAL lock_timeout = '5s';

CREATE TABLE workspace_kind_pauses (
    tenant_id text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    kind      text        NOT NULL CHECK (kind IN ('claude', 'grok', 'agy', 'qwen', 'mistral', 'codex')),
    box_id    text        NOT NULL CHECK (box_id ~ '^[a-z0-9][a-z0-9-]{0,31}$'),
    until     timestamptz NOT NULL,
    reason    text        NOT NULL DEFAULT '' CHECK (char_length(reason) <= 200),
    restarted smallint    NULL CHECK (restarted BETWEEN 0 AND 999),
    skipped   text[]      NOT NULL DEFAULT '{}' CHECK (cardinality(skipped) <= 64),
    PRIMARY KEY (tenant_id, kind, box_id)
);

ALTER TABLE workspace_kind_pauses ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_kind_pauses FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_scope ON workspace_kind_pauses
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
CREATE POLICY operator_scope ON workspace_kind_pauses
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
