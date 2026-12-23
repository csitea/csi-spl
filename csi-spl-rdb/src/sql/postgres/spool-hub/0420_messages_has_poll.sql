-- 0420_messages_has_poll.sql - does a message carry a poll form? (spec 209
-- section 4.10, row R3, SPL-8765). Forward-only, additive, idempotent.
--
-- has:poll and is:unanswered (row A4) must not scan every body, and messages
-- is FORCE row level security (0014), so a non-LEAKPROOF test on body is never
-- an index condition. As in 0075, a bare boolean and a partial index on the
-- few rows where it is true answer it (prd 2026-12-23: 2341 of 220915).
--
-- Why a trigger and not 0075's STORED generated column: adding one rewrites
-- messages and rebuilds its 25 indexes under ACCESS EXCLUSIVE. Scratch pg16,
-- 220916 rows, 885 MB, 1 CPU, n=1: 37.8 s with every read and write waiting.
-- A constant default is a catalogue change, no rewrite. The trigger also
-- fires on a direct write of has_poll, so the column cannot disagree with
-- body. Existing poll rows are filled by 0421, in its own transaction, so
-- the ACCESS EXCLUSIVE lock is not held while the bodies are read.
--
-- The index build reads the heap once and indexes no existing row.
-- lock_timeout: a busy table fails this file whole; the next run re-applies it.
-- RLS unchanged: the column and index are read under the table's policies.
-- DEPLOY ORDER: apply BEFORE the hub that reads has_poll (wf 20 does).

SET LOCAL lock_timeout = '5s';

ALTER TABLE messages ADD COLUMN IF NOT EXISTS has_poll boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION messages_has_poll_set() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.has_poll := left(NEW.body, 7) = '```poll' OR strpos(NEW.body, E'\n```poll') > 0;
    RETURN NEW;
END
$$;

CREATE OR REPLACE TRIGGER messages_has_poll
    BEFORE INSERT OR UPDATE OF body, has_poll ON messages
    FOR EACH ROW EXECUTE FUNCTION messages_has_poll_set();

CREATE INDEX IF NOT EXISTS messages_with_polls ON messages (tenant_id, received_at DESC) WHERE has_poll;
