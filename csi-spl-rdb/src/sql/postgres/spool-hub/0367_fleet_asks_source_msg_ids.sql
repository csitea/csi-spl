-- 0367_fleet_asks_source_msg_ids.sql - record the source message ids an ask
-- acts on, so spec 195's revoke walker can trace asks back to a revoked card
-- (spec 195 section 5.3 G8, row T9; SPL-7648). Forward-only, idempotent.
--
-- source_msg_ids : the message uuids that prompted the ask; empty array '{}'
--                  when none were named (older callers and briefs without
--                  Source-Msg: bind by topic only).
--
-- Constant default, so Postgres 16 adds the column metadata-only without a
-- table rewrite. The partial GIN index skips rows with empty source_msg_ids
-- only when the query includes `AND cardinality(source_msg_ids) > 0` (Postgres
-- does not infer that predicate from `@>` alone); under forced RLS as
-- spool_app, `@>` (`arraycontains`, non-leakproof) remains a Filter above the
-- tenant policy quals rather than an index condition. Built without
-- CONCURRENTLY because migrate.go runs pending migrations in a single
-- transaction (fleet_asks is pruned by AskClosedTTL).
-- No personal data, no secret.
ALTER TABLE fleet_asks ADD COLUMN IF NOT EXISTS source_msg_ids uuid[] NOT NULL DEFAULT '{}';

CREATE INDEX IF NOT EXISTS fleet_asks_source_msg_ids_idx
    ON fleet_asks USING GIN (source_msg_ids)
    WHERE cardinality(source_msg_ids) > 0;
