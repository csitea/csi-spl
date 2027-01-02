-- 0452_fleet_lanes_phase_wait_gate_since.sql - a lane row's phase may read
-- wait-gate (its pre-push or land gate waits for a box gate slot; not
-- counted by the box limit, state stays live, S7), and the row says since
-- when it is in its phase (spec 206 section 2.5, F4; SPL-8958).
-- Forward-only, additive, idempotent.
--
-- phase_since is stamped by the hub (its clock) when a put makes the row or
-- changes its phase, and kept on a put with the same phase or none. It is
-- nullable with no default and no backfill: a row from before, or one the
-- older hub makes while both run (its INSERT does not name the column),
-- reads NULL = unknown, and the hub sends no phase_age_s for it until a put
-- changes its phase; updated_at would be a made-up start.
--
-- Safe while the older hub still runs: the CHECK is only widened; ADD
-- COLUMN without a default rewrites no row; that hub names its columns, so
-- it never reads the new one, and its upsert leaves it as it is (a phase
-- change it writes in the switch-over keeps the stamp of the phase before:
-- that row reads too long until its next change, no failed write).
-- Runs under the operator RLS scope (spool migrate, rdb 0014).

SET LOCAL lock_timeout = '5s';

ALTER TABLE fleet_lanes DROP CONSTRAINT IF EXISTS fleet_lanes_phase_check;
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_phase_check
    CHECK (phase IN ('build', 'wait-gate', 'wait-review', 'wait-go', 'wait-land', 'landed'));

ALTER TABLE fleet_lanes ADD COLUMN IF NOT EXISTS phase_since timestamptz;
