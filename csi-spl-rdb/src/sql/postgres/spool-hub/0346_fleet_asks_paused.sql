-- 0346_fleet_asks_paused.sql - allow state = 'paused' for queued asks of a paused
-- topic (spec 179 section 5.2; SPL-7075, CSI-139). Forward-only.
--
-- When a discussion topic is paused, its queued spawn asks move to state = 'paused'
-- (still open in the book, out of queue order and placement). Unpausing moves them
-- back to 'queued' with a fresh enqueued_at and cleared queue_rank (ranked by
-- priority again). An archived topic's queued asks are paused the same way.
ALTER TABLE fleet_asks DROP CONSTRAINT IF EXISTS fleet_asks_state_check;
ALTER TABLE fleet_asks ADD CONSTRAINT fleet_asks_state_check
    CHECK (state IN ('open', 'acked', 'queued', 'paused', 'needs_owner', 'done', 'declined', 'dead'));

DROP INDEX IF EXISTS fleet_asks_open;
CREATE INDEX fleet_asks_open ON fleet_asks (tenant_id, fleet, role, created_at)
    WHERE state IN ('open', 'acked', 'queued', 'paused');

-- Backfill (SPL-7075, CSI-144): a spawn ask already queued for a topic that is
-- paused or archived when this lands leaves the queue too, as the hub's pause
-- and archive now do at the click. Matched by the ask's discussion (rdb 0241);
-- an ask with no discussion is left as it is. od rows are never queued here.
UPDATE fleet_asks a SET state = 'paused', hold_reason = NULL, updated_at = now()
    WHERE a.state = 'queued' AND a.role <> 'od' AND a.discussion IS NOT NULL
      AND (EXISTS (SELECT 1 FROM topic_pauses p WHERE p.task_id = a.discussion)
        OR EXISTS (SELECT 1 FROM messages m WHERE m.task_id = a.discussion AND m.archived_at IS NOT NULL));
