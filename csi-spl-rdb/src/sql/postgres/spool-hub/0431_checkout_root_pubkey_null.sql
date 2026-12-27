-- 0431_checkout_root_pubkey_null.sql - a kept paid checkout holds no root key
-- once its workspace is fully deleted (spec 203 D8, SPL-9508; owner HUM-10,
-- t1 aad2bbf1, msg d4aa55c3: "Keep the order number, who did it and the
-- workspace's name; blank the rest"). Forward-only, idempotent.
--
-- store.EraseWorkspace blanks buyer_locale, org, app and root_pubkey of the
-- paid checkouts it keeps. The first three were nullable already (rdb 0016,
-- 0025); root_pubkey was NOT NULL (rdb 0003). NULL says "no key"; 32 zero
-- bytes would read as a key. The length CHECK stays: a key that is there has
-- 32 bytes. No other writer leaves it out: HoldCheckout refuses a checkout
-- without a key, and tenants.root_pubkey stays NOT NULL, so no workspace can
-- be created from a blank row.
--
-- Live-data safety: a catalog-only change, no row is read or written; ACCESS
-- EXCLUSIVE on payment_checkouts until COMMIT, hence lock_timeout. RLS and
-- grants are unchanged. No personal data, no secret.
-- DEPLOY ORDER: before the hub that blanks the column (wf 20 does); the hub
-- before it reads a NULL key as no key.

SET LOCAL lock_timeout = '5s';

ALTER TABLE payment_checkouts ALTER COLUMN root_pubkey DROP NOT NULL;
