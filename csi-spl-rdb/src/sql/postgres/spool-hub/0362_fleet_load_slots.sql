-- 0362_fleet_load_slots.sql - the fleet load bands per time slot of the day.
-- Forward-only, additive.
--
-- Owner HUM-10, t1 a71d8e63 msg ec440d26: "add time slots for the fleed load
-- bands here"; t1 39155c5f msg 400721ab: "it should be possible to have at
-- least 2 time slopts from 08:00 till 20:00 and from 20:00 till 08:00 as
-- daily and nightly time stlots with the same ui as the cureent single one".
--
--   tenants.fleet_load_slots   a JSON array of slots, each
--                              {name, from, to, low?, high?, runner_cpu_pct?,
--                               runner_cpus?, boxes?}; from / to are "HH:MM"
--                              UTC and the slots tile the day without overlap
--                              (store.CheckFleetLoad). A value a slot leaves
--                              out is the single band's (fleet_load_low,
--                              fleet_load_high, fleet_runner_cpu_pct,
--                              fleet_runner_cpus, fleet_box_bands). NULL = no
--                              slots: the single band all day, as before.
--
-- The setting is the INSTANCE's, as 0118 / 0134 / 0149 / 0152 / 0185: only
-- the operator workspace's row (tenants.is_operator, rdb 0116) is read. The
-- hub answers each box the band of the slot in force (`spool fleet-load get`)
-- and enforces nothing.
--
-- A NULL column: a catalog-only ADD COLUMN, no rewrite, and the running image
-- ignores it. RLS is unchanged: tenants already ENABLE + FORCE it (0021).
-- No personal data: numbers and box ids.
-- DEPLOY ORDER: apply BEFORE the hub that bundles this file (spec 072 A45).

ALTER TABLE tenants
    ADD COLUMN IF NOT EXISTS fleet_load_slots jsonb NULL
        CONSTRAINT tenants_fleet_load_slots_check CHECK (fleet_load_slots IS NULL OR jsonb_typeof(fleet_load_slots) = 'array');
