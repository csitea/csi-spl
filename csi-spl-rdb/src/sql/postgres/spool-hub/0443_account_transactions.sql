-- account_transactions - bank account transactions of a workspace's company,
-- read from the bank's own web page (owner HUM-10, csitea topic d60edc91,
-- msgs ca7e2e00, a297f5ae, 82532d01, 097e37b8). Applied to prd by hand on
-- his order 097e37b8; this migration (0443, spec 125 section 12, SPL-9927)
-- commits that DDL unchanged, so on prd it changes nothing and on dev it
-- builds the table. Additions: lock_timeout, and the last block below.
--
-- One row per transaction. details keeps every field the bank shows, under
-- the bank's own name, also those with no column here. last_refreshed_at is
-- set on ALL rows of an account at each load, so max(last_refreshed_at) is
-- when the data was last refreshed, also when a load brings no new row.
--
-- RLS: tenant_scope as in 0240, plus a RESTRICTIVE owner_scope as in 0255:
-- a row passes only for the human named in owner_human_id. Another member,
-- an admin, another workspace and the operator scope read and write 0 rows.
--
-- Live data on prd: every statement is IF NOT EXISTS, a COMMENT, or a
-- DROP + CREATE POLICY in this one transaction (no moment without the
-- policy); no row is rewritten or seeded. The ALTERs and the FK take short
-- locks, hence lock_timeout as in 0255. Backups: a pg_dump under the
-- operator scope holds no row of this table (no operator_scope policy, as in
-- 0255); the data is reloaded from the CSV kept on the box.
-- The last block, the one addition to the prd DDL: the workspace delete's
-- counting door (rdb 0414) refuses every count while a tenant table hides
-- rows from its NOLOGIN role spool_workspace_counter, so the table gets
-- 0414's three pieces for it. It reads count(*) only, inside that door; for
-- every login the access rule above is unchanged.
-- Store tests: account_transactions_test.go, crosstenant_test.go,
-- rls_test.go, rls_failclosed_test.go, workspace_delete*_test.go.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS account_transactions (
    tenant_id            text          NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    owner_human_id       text          NOT NULL CHECK (owner_human_id ~ '^HUM-[0-9]+$'),
    bank                 text          NOT NULL CHECK (length(bank) BETWEEN 1 AND 100),
    account_number       text          NOT NULL CHECK (length(account_number) BETWEEN 1 AND 64),
    transaction_key      text          NOT NULL CHECK (length(transaction_key) BETWEEN 1 AND 300),
    archive_id           text          NULL,
    booking_date         date          NOT NULL,
    value_date           date          NULL,
    payment_date         date          NULL,
    amount               numeric(18,2) NOT NULL,
    currency             text          NOT NULL DEFAULT 'EUR' CHECK (currency ~ '^[A-Z]{3}$'),
    balance_after        numeric(18,2) NULL,
    transaction_type     text          NULL,
    counterparty_name    text          NULL,
    counterparty_account text          NULL,
    counterparty_bic     text          NULL,
    reference            text          NULL,
    message              text          NULL,
    details              jsonb         NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details) = 'object'),
    first_loaded_at      timestamptz   NOT NULL DEFAULT now(),
    last_refreshed_at    timestamptz   NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, owner_human_id, bank, account_number, transaction_key)
);
-- Several sources share the table (HUM-10, a21c6c36): the company's bank
-- account and card, and the owner's private account and card. holder keeps
-- company and private money apart; source_kind tells an account from a card.
-- A card's account_number is its last 4 digits, never the full number.
ALTER TABLE account_transactions
    ADD COLUMN IF NOT EXISTS holder text NOT NULL DEFAULT 'company' CHECK (holder IN ('company', 'private')),
    ADD COLUMN IF NOT EXISTS source_kind text NOT NULL DEFAULT 'account' CHECK (source_kind IN ('account', 'card'));
-- The account's name as the bank shows it, next to its number (HUM-10,
-- csitea topic 4f4a424b, msg 65001516), so each row says where it came from.
ALTER TABLE account_transactions
    ADD COLUMN IF NOT EXISTS account_name text NULL CHECK (length(account_name) BETWEEN 1 AND 200);
CREATE INDEX IF NOT EXISTS ix_account_transactions_booking
    ON account_transactions (tenant_id, owner_human_id, booking_date DESC);
COMMENT ON TABLE account_transactions IS
    'Bank account transactions, one row each; last refreshed: max(last_refreshed_at)';
COMMENT ON COLUMN account_transactions.last_refreshed_at IS
    'When the data was last refreshed from the bank; set on every row of the account at each load';

ALTER TABLE account_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE account_transactions FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON account_transactions;
CREATE POLICY tenant_scope ON account_transactions
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS owner_scope ON account_transactions;
CREATE POLICY owner_scope ON account_transactions AS RESTRICTIVE
    USING (owner_human_id = NULLIF(current_setting('app.human_id', true), ''))
    WITH CHECK (owner_human_id = NULLIF(current_setting('app.human_id', true), ''));

-- The workspace delete's counting door (rdb 0414, as 0423 and 0428 for
-- their tables): SELECT for its role, a permissive read for it alone, and
-- owner_scope passes it, its predicate kept (WITH CHECK unchanged).
GRANT SELECT ON account_transactions TO spool_workspace_counter;
DROP POLICY IF EXISTS workspace_counter_read ON account_transactions;
CREATE POLICY workspace_counter_read ON account_transactions FOR SELECT TO spool_workspace_counter USING (true);
ALTER POLICY owner_scope ON account_transactions
    USING (current_user = 'spool_workspace_counter' OR (owner_human_id = NULLIF(current_setting('app.human_id', true), '')));
