-- 0374_fleet_lanes_phase.sql - a lane row's phase (spec 206 section 2.5,
-- row R13, F4; SPL-7811). Forward-only, additive, idempotent.
--
--   fleet_lanes.phase  text NOT NULL DEFAULT 'build': build, wait-review,
--                      wait-go or wait-land. A lane that only waits (for its
--                      review, its GO or its land turn) says so here, so the
--                      box limit can count the lanes that build (R14a). The
--                      state stays live: the lane map reads state live, so a
--                      waiting lane keeps its files in collision control (S7).
--
-- The hub stores what a box's put sends; a put with no phase keeps the
-- stored one (a new row reads build). Nothing reads it until R14a.
--
-- Live-data safety: ADD COLUMN with a constant default is metadata-only;
-- every existing row reads build, as every lane counted before. No personal
-- data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS phase text NOT NULL DEFAULT 'build';

ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_phase_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_phase_check
    CHECK (phase IN ('build', 'wait-review', 'wait-go', 'wait-land'));
