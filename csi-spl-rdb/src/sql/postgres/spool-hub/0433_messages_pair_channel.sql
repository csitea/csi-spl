-- spool:migrate no-transaction
-- 0433_messages_pair_channel.sql - one pair's channel lines, newest first
-- (SPL-9749 part 3, spec 175 section 9). Forward-only, additive, idempotent.
--
-- The DM pointer read (internal/store/dm_pointers_postgres.go) takes the
-- newest lines between a person and an agent, one arm per direction. Each
-- arm is a range of this index: equality on both ids, then received_at, so
-- the read stops at the page. Without it an arm reads every channel line of
-- the pair, or walks the viewer's whole inbox (messages_to_human) for a pair
-- that never met: scratch pg16, n=5, 9 697 shared buffers for that pair.
-- Partial on the arms' own filter: DM lines (channel NULL) and loop rows
-- are not indexed.
--
-- The first line makes the runner (internal/store/migrate.go, noTxMarker)
-- apply this ONE statement outside a transaction, so the build is
-- CONCURRENTLY: messages takes writes for the whole build. A failed build's
-- INVALID index is dropped by the runner, and the next run builds it again.
-- RLS unchanged: the index is read under messages' policies.
-- DEPLOY ORDER: apply BEFORE the hub that reads it (wf 20 does). That hub
-- answers the same without it, but a pair that never met then walks the
-- viewer's inbox.
CREATE INDEX CONCURRENTLY IF NOT EXISTS messages_pair_channel
    ON messages (tenant_id, from_id, to_id, received_at)
    WHERE channel IS NOT NULL AND loop_id IS NULL;
