-- 0355_join_token_channels.sql - a join token carries the agent and the
-- channels it seats (spec 073 4.10, SPL-7289). Forward-only, additive.
--
-- The Connect-an-agent panel mints a token bound to a box id, an agent id and
-- the channels the admin picked (default lobby). Redeeming it pins the box and
-- adds that agent on that box to those channels (channel_subscriptions, origin
-- invite), so no person has to press "Add to #lobby" afterwards.
--
--   agent_id  NULL = the token seats no agent in any channel (every row today)
--   channels  the channel ids, empty = none; at most 20, checked by the hub
--
-- No personal data, no secret: an agent id and channel ids.
-- Live-data safety: two nullable / defaulted columns, no row is rewritten.
-- DEPLOY ORDER: apply BEFORE the hub that reads the columns (wf 20 does).

SET LOCAL lock_timeout = '5s';

ALTER TABLE agent_join_tokens
    ADD COLUMN IF NOT EXISTS agent_id text NULL
        CHECK (agent_id IS NULL OR agent_id ~ '^[A-Za-z0-9][A-Za-z0-9-]{0,15}$'),
    ADD COLUMN IF NOT EXISTS channels text[] NOT NULL DEFAULT '{}'
        CHECK (cardinality(channels) <= 20);
