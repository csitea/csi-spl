-- 0411_auth_replica_kind_token.sql - the hub takes any agent kind token in the
-- Auth Replicator (SPL-8611, spec 058 auth-replicator.md section 6, "Hub after
-- that change"; owner HUM-10 t1 26fb2390 msg 8b133524: "A - Narrow the
-- scope"). Forward-only; 0386 is not edited.
--
-- 0386 pinned both kind checks to ('claude'). The hub does not read the box
-- registry, so it checks the token's shape only: ^[a-z][a-z0-9-]{0,15}$. The
-- box factory (not built yet) refuses a kind that is not in its registry.
--
-- DEPLOY ORDER: apply BEFORE the hub that accepts the wider kinds (wf 20 does).
-- Live-data safety: every stored row is kind 'claude', which matches the new
-- pattern, so the new checks validate without a rewrite.

SET LOCAL lock_timeout = '5s';

ALTER TABLE auth_replica_blobs DROP CONSTRAINT IF EXISTS auth_replica_blobs_kind_check;
ALTER TABLE auth_replica_blobs ADD CONSTRAINT auth_replica_blobs_kind_check
    CHECK (kind ~ '^[a-z][a-z0-9-]{0,15}$');

ALTER TABLE auth_replica_audit DROP CONSTRAINT IF EXISTS auth_replica_audit_kind_check;
ALTER TABLE auth_replica_audit ADD CONSTRAINT auth_replica_audit_kind_check
    CHECK (kind ~ '^[a-z][a-z0-9-]{0,15}$');
