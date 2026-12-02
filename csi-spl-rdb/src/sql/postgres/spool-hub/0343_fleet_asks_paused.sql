-- 0343_fleet_asks_paused.sql - allow state = 'paused' for queued asks of a paused
-- topic (spec 179 section 5.2; SPL-7075, CSI-139). Forward-only.
--
-- When a discussion topic is paused, its queued spawn asks move to state = 'paused'
-- (still open in the book, out of queue order and placement). Unpausing moves them
-- back to 'queued' with a fresh enqueued_at and cleared queue_rank.
ALTER TABLE fleet_asks DROP CONSTRAINT IF EXISTS fleet_asks_state_check;
ALTER TABLE fleet_asks ADD CONSTRAINT fleet_asks_state_check
    CHECK (state IN ('open', 'acked', 'queued', 'paused', 'needs_owner', 'done', 'declined', 'dead'));

DROP INDEX IF EXISTS fleet_asks_open;
CREATE INDEX fleet_asks_open ON fleet_asks (tenant_id, fleet, role, created_at)
    WHERE state IN ('open', 'acked', 'queued', 'paused');
