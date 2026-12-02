-- 0344_agent_split_kind_reporting.sql - an eighth task kind, reporting
-- (spec 177 sections 5.3 and 8.1 row B1; owner HUM-10, t1 #reports
-- 8319e41b: "a new type of task which is called reporting ... 1. AGY
-- 2. Claude 3. Grok 4. Codex 5. Mistral"). Forward-only; 0178 and 0309 are
-- not edited, this file supersedes two of their CHECKs:
--
--   tenant_agent_split_kind_kind_check  the seven kinds of 0178 + reporting
--   tenant_agent_model_kind_check       the same eight kinds, or '*' (0309
--                                       mirrors store.SplitTaskKinds, which
--                                       store/agent_model.go checks against)
--
-- tenant_agent_split_kind_secret_vendors stays on ('secret',
-- 'orchestration'): reporting is not a secret-class kind (spec 177 5.3.1).
-- No seed rows: a workspace with no reporting row reads the default
-- (agy 100, backup claude). Every statement re-runs cleanly (DROP ... IF
-- EXISTS). Both CHECKs only widen, and reporting rows cannot exist before
-- this file, so no existing row fails.
-- DEPLOY ORDER: apply on dev AND prd BEFORE the hub that writes the kind
-- (the hub deploy migrates before it rolls).

ALTER TABLE tenant_agent_split_kind DROP CONSTRAINT IF EXISTS tenant_agent_split_kind_kind_check;
ALTER TABLE tenant_agent_split_kind ADD CONSTRAINT tenant_agent_split_kind_kind_check
    CHECK (kind IN ('specs_and_docs', 'tests', 'simple_coding', 'complex_coding', 'i18n', 'secret', 'orchestration',
                    'reporting'));

ALTER TABLE tenant_agent_model DROP CONSTRAINT IF EXISTS tenant_agent_model_kind_check;
ALTER TABLE tenant_agent_model ADD CONSTRAINT tenant_agent_model_kind_check
    CHECK (kind IN ('*', 'specs_and_docs', 'tests', 'simple_coding', 'complex_coding', 'i18n',
                    'secret', 'orchestration', 'reporting'));
