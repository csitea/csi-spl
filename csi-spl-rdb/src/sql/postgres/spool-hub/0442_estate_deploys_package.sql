-- 0442_estate_deploys_package.sql - the size of the web UI package of each
-- deploy, so its growth can be read (SPL-9763, spec 066 section 14.5).
-- Forward-only.
--
--   package_files  every file of the build
--   package_kb     their bytes, uncompressed, in KB
--   first_gzip_kb  the first download of 200.html, gzipped
--   home_gzip_kb   the first download of index.html, gzipped
--
-- All four or none; NULL on a hub or infra deploy, on a deploy the reconcile
-- check filled in, and on every row from before this migration.
--
-- Live-data safety: nullable columns with no default, so no table rewrite; the
-- new CHECK reads some 10k rows once.
-- DEPLOY ORDER: apply BEFORE the hub that writes these columns.

SET LOCAL lock_timeout = '5s';

ALTER TABLE estate_deploys
    ADD COLUMN IF NOT EXISTS package_files integer NULL CHECK (package_files > 0),
    ADD COLUMN IF NOT EXISTS package_kb    integer NULL CHECK (package_kb > 0),
    ADD COLUMN IF NOT EXISTS first_gzip_kb double precision NULL CHECK (first_gzip_kb > 0 AND first_gzip_kb < 1000000),
    ADD COLUMN IF NOT EXISTS home_gzip_kb  double precision NULL CHECK (home_gzip_kb > 0 AND home_gzip_kb < 1000000),
    DROP CONSTRAINT IF EXISTS estate_deploys_package,
    ADD CONSTRAINT estate_deploys_package CHECK (num_nonnulls(package_files, package_kb, first_gzip_kb, home_gzip_kb) IN (0, 4));
