-- 0360_login_failures_hashed.sql - native_login_failures keeps no email and
-- no client address (refactor round 17 row 07, spec 017 F7). Forward-only,
-- idempotent (a second apply deletes nothing new it should keep).
--
-- From this release the hub (auth.PgCredStore) writes and reads both
-- columns as hmac-sha256 hex (64 chars), keyed by a subkey of the hub's
-- session secret, which never reaches the database. The store matches by
-- equality only, so the lockout counts exactly as before.
--
--   subject     hmac of the lower-cased email tried (rdb 0311's CHECK,
--               lower-case and 3..320 chars, holds for 64 hex chars).
--   client_ip   hmac of the caller's address (rdb 0311's CHECK, at most
--               64 chars, holds too).
--
-- The rows already here are plaintext and short-lived (every write prunes
-- the rows past the lockout window), so they are deleted, not rewritten:
-- the database cannot compute the keyed hash. A lockout in force when this
-- applies ends early; an operator could clear it anyway.
-- No hex-only CHECK: wf 20 applies this file before it rolls the hub, and
-- an old instance still writing plaintext must not fail every sign-in in
-- that gap. Its rows are pruned within one window like any other.
--
-- Live-data safety: one DELETE on a table that holds at most one window of
-- wrong sign-ins. DEPLOY ORDER: before the hub that hashes (wf 20).

SET LOCAL lock_timeout = '5s';

DELETE FROM native_login_failures
 WHERE subject !~ '^[0-9a-f]{64}$' OR client_ip !~ '^[0-9a-f]{64}$';

COMMENT ON COLUMN native_login_failures.subject IS
    'hmac-sha256 hex of the lower-cased email tried (rdb 0360); never the email';
COMMENT ON COLUMN native_login_failures.client_ip IS
    'hmac-sha256 hex of the client address (rdb 0360); never the address';
