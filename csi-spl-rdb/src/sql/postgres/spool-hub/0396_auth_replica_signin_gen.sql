-- 0396_auth_replica_signin_gen.sql - the newest login wins (SPL-8158, spec 058
-- "Auth Replicator" section 2.6; owner HUM-10 t1 45c362c9 form e35ddebb
-- answer 6e8417bd: "S - Only the newest-login-wins part"). Forward-only,
-- additive.
--
-- A human sign-in on ANY trusted box, with ANY account, replaces the stored
-- copy; a renewal (claude's own 8 h refresh) only renews it. The hub orders
-- sign-ins by generation, not by expiry:
--
--   signin_gen    the sign-in generation of the stored copy: 1 for the first
--                 copy, +1 at each accepted sign-in; a renewal keeps it
--   signed_in_at  when that sign-in happened (the box's claim, never later
--                 than the hub's clock at the put); a renewal keeps it
--
-- DEPLOY ORDER: apply BEFORE the hub that reads them (wf 20 does).
-- Live-data safety: two columns on a table of one row per workspace; the
-- existing rows take generation 1 and their published_at.

SET LOCAL lock_timeout = '5s';

ALTER TABLE auth_replica_blobs
    ADD COLUMN signin_gen bigint NOT NULL DEFAULT 1
        CONSTRAINT auth_replica_blobs_signin_gen_check CHECK (signin_gen >= 1),
    ADD COLUMN signed_in_at timestamptz NULL;

UPDATE auth_replica_blobs SET signed_in_at = published_at WHERE signed_in_at IS NULL;

ALTER TABLE auth_replica_blobs ALTER COLUMN signed_in_at SET NOT NULL;
ALTER TABLE auth_replica_blobs ALTER COLUMN signed_in_at SET DEFAULT now();
