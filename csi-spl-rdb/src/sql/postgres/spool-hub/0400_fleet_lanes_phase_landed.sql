-- 0400_fleet_lanes_phase_landed.sql - a lane row's phase may read landed
-- (spec 206 section 2.5, F4; SPL-8319). Forward-only, additive, idempotent.
--
--   fleet_lanes.phase  adds landed to 0374's build, wait-review, wait-go and
--                      wait-land: the lane's pushed sha is on origin/master
--                      (the push worker's PUSHED point) and it only waits for
--                      its ACCEPTED (green wf 10). The box limit does not
--                      count it, like the wait phases; the state stays live,
--                      so the lane map keeps its files in collision control
--                      (S7).
--
-- Live-data safety: only the CHECK is widened; no row changes, every value
-- 0374 accepted is still accepted. No personal data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_phase_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_phase_check
    CHECK (phase IN ('build', 'wait-review', 'wait-go', 'wait-land', 'landed'));
