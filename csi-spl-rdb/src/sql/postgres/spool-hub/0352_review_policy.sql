-- 0352_review_policy.sql - Workspace settings -> Vendor split -> Code reviews
-- (spec 115 section 13, SPL-7253; owner HUM-10, t1 c5f2991a, msgs cc80e1a0
-- "we need the settings for the code reviews here", 01c4012c (the numbers
-- and the fallback) and 10ce89de (poll 0ad69890 answer T: today's rule
-- first). Forward-only; 0344 is not edited, this file supersedes two of its
-- CHECKs:
--
--   tenant_agent_split_kind_kind_check  the eight kinds of 0344 + code_review
--   tenant_agent_model_kind_check       the same nine kinds, or '*' (0309
--                                       mirrors store.SplitTaskKinds, which
--                                       store/agent_model.go checks against)
--
-- and adds:
--
--   tenant_agent_split_kind_review_no_mistral  mistral sits on no review
--       (owner 2026-11-24, msgs 65a45673 and 591ca574): in code_review it
--       weighs 0 and is never the backup.
--   tenant_review_policy  one row per workspace: same_vendor_fallback (the
--       code_review backup may review its own vendor's author; default
--       false, today's rule) and exception_hours (how long an owner's
--       per-row same-vendor exception holds, 1..168, default 24). No row =
--       the default. Tenant RLS as 0163.
--
-- No seed rows: a workspace with no code_review row reads the default (agy
-- 100, backup claude), today's cross-vendor rule. Every statement re-runs
-- cleanly. The CHECKs only widen or bind code_review, and no code_review row
-- exists before this file, so no existing row fails.
-- DEPLOY ORDER: apply on dev AND prd BEFORE the hub that writes the kind
-- (the hub deploy migrates before it rolls).

ALTER TABLE tenant_agent_split_kind DROP CONSTRAINT IF EXISTS tenant_agent_split_kind_kind_check;
ALTER TABLE tenant_agent_split_kind ADD CONSTRAINT tenant_agent_split_kind_kind_check
    CHECK (kind IN ('specs_and_docs', 'tests', 'simple_coding', 'complex_coding', 'i18n', 'secret', 'orchestration',
                    'reporting', 'code_review'));

ALTER TABLE tenant_agent_model DROP CONSTRAINT IF EXISTS tenant_agent_model_kind_check;
ALTER TABLE tenant_agent_model ADD CONSTRAINT tenant_agent_model_kind_check
    CHECK (kind IN ('*', 'specs_and_docs', 'tests', 'simple_coding', 'complex_coding', 'i18n',
                    'secret', 'orchestration', 'reporting', 'code_review'));

ALTER TABLE tenant_agent_split_kind DROP CONSTRAINT IF EXISTS tenant_agent_split_kind_review_no_mistral;
ALTER TABLE tenant_agent_split_kind ADD CONSTRAINT tenant_agent_split_kind_review_no_mistral
    CHECK (kind <> 'code_review' OR vendor <> 'mistral' OR (weight = 0 AND NOT is_backup));

CREATE TABLE IF NOT EXISTS tenant_review_policy (
    tenant_id            text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    same_vendor_fallback boolean     NOT NULL DEFAULT false,
    exception_hours      smallint    NOT NULL DEFAULT 24,
    updated_by           text        NOT NULL DEFAULT '' CHECK (length(updated_by) <= 200),
    updated_at           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT tenant_review_policy_pkey PRIMARY KEY (tenant_id),
    CONSTRAINT tenant_review_policy_hours_check CHECK (exception_hours BETWEEN 1 AND 168)
);

ALTER TABLE tenant_review_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant_review_policy FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON tenant_review_policy;
CREATE POLICY tenant_scope ON tenant_review_policy
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON tenant_review_policy;
CREATE POLICY operator_scope ON tenant_review_policy
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
