-- 0421_messages_has_poll_backfill.sql - has_poll for the rows older than
-- 0420's trigger (spec 209 row R3, SPL-8765). Forward-only, idempotent: a
-- second run finds no row.
--
-- Only the poll rows are written (prd 2026-12-23: 2341 of 220915), under row
-- locks: other reads and writes of messages go on. A row that arrived after
-- 0420 already has its value from the trigger. lock_timeout: a row held
-- longer than 5 s fails this file whole; the next run re-applies it.

SET LOCAL lock_timeout = '5s';

UPDATE messages SET has_poll = true
WHERE NOT has_poll AND (left(body, 7) = '```poll' OR strpos(body, E'\n```poll') > 0);
