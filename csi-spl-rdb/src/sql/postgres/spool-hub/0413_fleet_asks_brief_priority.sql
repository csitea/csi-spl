-- 0413_fleet_asks_brief_priority.sql - a queued spawn request keeps its
-- brief's `Priority:` (SPL-8975, spec 150 row B10b). Forward-only, additive,
-- idempotent.
--
--   fleet_asks.brief_priority  1..5, the `Priority:` line of the lane brief
--                              the queue op carried; 0 = none. The queue
--                              ranks by it when the ask's discussion has no
--                              priority, and by the less urgent of it and the
--                              discussion's when both are set (the store's
--                              askFillPriorities); the ask's own priority
--                              (an operator's set or drag) is unchanged.
--
-- Live-data safety: a new column with a constant default (catalogue-only on
-- PostgreSQL 11+). No row changes, so no queued row is re-ranked. No
-- personal data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_asks ADD COLUMN IF NOT EXISTS brief_priority smallint NOT NULL DEFAULT 0
    CHECK (brief_priority BETWEEN 0 AND 5);
