-- 0437_wui_perf_load_parts.sql - the opening time in parts, and the samples of
-- automated browsers marked (SPL-9762, spec 066 section 13). Forward-only.
--
--   net_ms .. show_ms  where a load_messages sample's value_ms went: until the
--                      page's first byte, downloading files, starting the app,
--                      waiting for the hub, showing. All five or none; they
--                      add up to value_ms (store.PerfPartsErrMs for rounding).
--   visit              'first' = most app files came over the network,
--                      'repeat' = most were already on the device. Not
--                      `cache`: that one is about the page document only.
--   auto               true = a browser under automation (our tests, agents):
--                      left out of the summary. NULL = a row from before this
--                      migration, nobody knows.
--
-- No personal data (spec 066 section 4.2): numbers, one enum, one boolean.
-- Live-data safety: nullable columns with no default, so no table rewrite. The
-- new CHECKs read the table once: 30 days of samples, some 10k rows.
-- Safe to run twice by hand: a second run leaves the same columns and CHECKs.
-- DEPLOY ORDER: apply BEFORE the hub that writes these columns.

SET LOCAL lock_timeout = '5s';

ALTER TABLE wui_perf_samples
    ADD COLUMN IF NOT EXISTS net_ms   integer NULL CHECK (net_ms BETWEEN 0 AND 600000),
    ADD COLUMN IF NOT EXISTS files_ms integer NULL CHECK (files_ms BETWEEN 0 AND 600000),
    ADD COLUMN IF NOT EXISTS start_ms integer NULL CHECK (start_ms BETWEEN 0 AND 600000),
    ADD COLUMN IF NOT EXISTS wait_ms  integer NULL CHECK (wait_ms BETWEEN 0 AND 600000),
    ADD COLUMN IF NOT EXISTS show_ms  integer NULL CHECK (show_ms BETWEEN 0 AND 600000),
    ADD COLUMN IF NOT EXISTS visit    text    NULL CHECK (visit IN ('first', 'repeat')),
    ADD COLUMN IF NOT EXISTS auto     boolean NULL,
    DROP CONSTRAINT IF EXISTS wui_perf_samples_parts,
    ADD CONSTRAINT wui_perf_samples_parts CHECK (num_nonnulls(net_ms, files_ms, start_ms, wait_ms, show_ms) IN (0, 5));
