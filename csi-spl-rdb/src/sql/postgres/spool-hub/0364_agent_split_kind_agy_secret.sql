-- 0364_agent_split_kind_agy_secret.sql - agy takes secret-class work, as
-- main or backup (owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4,
-- 0e7b7586: "add also antigravity for this one", "and to this one too";
-- SPL-7604). Forward-only; 0178 is not edited, this file supersedes one of
-- its CHECKs:
--
--   tenant_agent_split_kind_secret_vendors  secret AND orchestration: only
--                                           claude, grok, mistral and agy
--                                           may be non-zero or the backup;
--                                           qwen and codex stay refused
--
-- No row changes: the defaults stay claude main (store.DefaultSplitKinds).
-- The CHECK only widens, so no existing row fails; every statement re-runs
-- cleanly (DROP ... IF EXISTS).
-- DEPLOY ORDER: apply on dev AND prd BEFORE the hub that accepts agy in a
-- secret-class kind (the hub deploy migrates before it rolls).

SET LOCAL lock_timeout = '5s';

ALTER TABLE tenant_agent_split_kind DROP CONSTRAINT IF EXISTS tenant_agent_split_kind_secret_vendors;
ALTER TABLE tenant_agent_split_kind ADD CONSTRAINT tenant_agent_split_kind_secret_vendors
    CHECK (kind NOT IN ('secret', 'orchestration') OR vendor IN ('claude', 'grok', 'mistral', 'agy')
           OR (weight = 0 AND NOT is_backup));
