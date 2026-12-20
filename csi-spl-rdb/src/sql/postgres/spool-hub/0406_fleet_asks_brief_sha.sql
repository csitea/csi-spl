-- 0406_fleet_asks_brief_sha.sql - a queued spawn request names its brief
-- (SPL-8520, split from SPL-8503). Forward-only, additive, idempotent.
--
--   fleet_asks.brief_sha  the sha256 file id of the lane brief, put as a hub
--                         blob by the enqueuing box; "" = none named. Any
--                         box of the tenant may read that blob while a
--                         fleet_asks row names it (GET /v1/files/{id}), so a
--                         placer on any box reads the brief of a row queued
--                         on another; retention keeps the blob while a row
--                         names it.
--
-- 0183's issue_key (already a column) is now also written by ask_op queue.
--
-- Live-data safety: a new column with a constant default (catalogue-only on
-- PostgreSQL 11+) and a partial index over no row yet. No row changes. No
-- personal data, no secret (a content hash).

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_asks ADD COLUMN IF NOT EXISTS brief_sha text NOT NULL DEFAULT ''
    CHECK (brief_sha ~ '^([0-9a-f]{64})?$');

CREATE INDEX IF NOT EXISTS fleet_asks_brief_sha_idx
    ON fleet_asks (tenant_id, brief_sha) WHERE brief_sha <> '';
