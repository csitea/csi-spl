-- 0350_fleet_lanes_paused.sql - a lane whose topic is paused has its own
-- state, paused (spec 179 section 3.4; SPL-7196, owner HUM-10, t1 8ed88c16:
-- "the status should be paused / on-hold", "queued and paused are different
-- statuses"). Forward-only.
--
-- The hub writes it, never a box: the topic's Pause moves its live rows to
-- paused, Resume moves them back to live, and a box's put of live on a lane
-- whose topic is paused stores paused. The lane's close still writes done.
-- A paused lane is an open lane: it keeps its files, its branch and its seat.
ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_state_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_state_check
    CHECK (state IN ('live', 'paused', 'done'));

-- Backfill: a lane live when this lands whose topic is paused reads paused,
-- as the next Pause would write it. Matched by the topic's full id.
UPDATE fleet_lanes l SET state = 'paused'
    WHERE l.state = 'live'
      AND EXISTS (SELECT 1 FROM topic_pauses p WHERE p.task_id::text = lower(l.topic));
