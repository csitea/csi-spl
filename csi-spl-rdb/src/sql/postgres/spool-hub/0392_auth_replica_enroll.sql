-- 0392_auth_replica_enroll.sql - a trusted box registers its own desk key for
-- the Auth Replicator (SPL-8077, spec 058 "Auth Replicator" section 2.1).
-- Forward-only, additive.
--
-- pins.box_x25519 (rdb 0235) is set only by a join as a dedicated box, so a
-- shared box (one that serves several workspaces) had no desk recipient and no
-- sign-in could be sealed to it. It is not written for shared boxes: the
-- sign-in relay picks its box by that column.
--
--   desk_recipient  the age X25519 recipient ("age1...", public) the box
--                   registered over a session its pinned key signed
--   desk_pubkey     that pinned key: a recipient counts only while the box's
--                   live pin still holds it, so a re-pinned box registers again
--
-- The audit gains op 'enroll'.
-- DEPLOY ORDER: apply BEFORE the hub that reads them (wf 20 does).
-- Live-data safety: two NULL columns and a wider CHECK on small tables.

SET LOCAL lock_timeout = '5s';

ALTER TABLE auth_replica_boxes
    ADD COLUMN desk_recipient text NULL
        CONSTRAINT auth_replica_boxes_desk_recipient_check CHECK (desk_recipient ~ '^age1[02-9ac-hj-np-z]{58}$'),
    ADD COLUMN desk_pubkey bytea NULL
        CONSTRAINT auth_replica_boxes_desk_pubkey_check CHECK (octet_length(desk_pubkey) = 32),
    ADD CONSTRAINT auth_replica_boxes_desk_pair_check CHECK ((desk_recipient IS NULL) = (desk_pubkey IS NULL));

ALTER TABLE auth_replica_audit DROP CONSTRAINT auth_replica_audit_op_check;
ALTER TABLE auth_replica_audit ADD CONSTRAINT auth_replica_audit_op_check
    CHECK (op IN ('publish', 'fetch', 'trust', 'revoke', 'enroll'));
