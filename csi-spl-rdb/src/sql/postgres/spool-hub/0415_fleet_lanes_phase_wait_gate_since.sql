-- 0415_fleet_lanes_phase_wait_gate_since.sql - a lane row's phase may read
-- wait-gate, and the row says since when it is in its phase (spec 206
-- section 2.5, F4; SPL-8958). Forward-only, additive, idempotent.
--
--   fleet_lanes.phase        adds wait-gate to 0400's build, wait-review,
--                            wait-go, wait-land and landed: the lane's
--                            pre-push or land gate waits for a box gate slot
--                            or the orc-features lock. The box limit does not
--                            count it, like the other waits; the state stays
--                            live (S7).
--   fleet_lanes.phase_since  timestamptz NOT NULL: the hub stamps it (its
--                            clock) when a put changes the phase, and keeps
--                            it on a put with the same phase or none. A row
--                            from before reads its updated_at, the last time
--                            it is known to hold its phase.
--
-- Measured before it (csi-spl-doc/specs/206-delivery-throughput/
-- lane-phase-waits.md, n=1 reading on one box): 4 lanes waited 7..52 min
-- for a gate slot while their rows read build, and no row said when it had
-- entered its phase.
--
-- Live-data safety: the CHECK is only widened, every value 0400 accepted is
-- still accepted. The new column is added nullable, filled from updated_at
-- in one UPDATE (the table holds one row per open or week-old lane), then
-- gets its default and NOT NULL, as 0264 did. Runs under the operator RLS
-- scope (spool migrate, rdb 0014). No personal data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_phase_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_phase_check
    CHECK (phase IN ('build', 'wait-gate', 'wait-review', 'wait-go', 'wait-land', 'landed'));

ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS phase_since timestamptz;
UPDATE fleet_lanes SET phase_since = updated_at WHERE phase_since IS NULL;
ALTER TABLE fleet_lanes ALTER COLUMN phase_since SET DEFAULT now();
ALTER TABLE fleet_lanes ALTER COLUMN phase_since SET NOT NULL;
