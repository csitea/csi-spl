-- 0335_messages_fwd_of.sql - the forwarded-from id on messages (spec 185
-- row F1, section 7.1.2). Forward-only, additive, idempotent.
--
-- fwd_of is the msg_id of the message a forward copies, stored on the
-- forward; NULL on every other message. The hub writes it (row F2); this
-- file only adds the column and its index.
--
-- No FK, no default: a source removed later must not take its forwards
-- with it, and the id is checked by the hub at send time. RLS unchanged:
-- messages keeps its policies, the new column is read and written under
-- them.
--
-- The index is partial (WHERE fwd_of IS NOT NULL): only forwards are
-- indexed, so the existing rows add nothing to it.
--
-- Live-data safety: ADD COLUMN with no default is a catalogue change, no
-- table rewrite; the index build reads messages once and indexes no
-- existing row.
-- DEPLOY ORDER: apply BEFORE the hub that writes fwd_of (wf 20 does).

SET LOCAL lock_timeout = '5s';

ALTER TABLE messages ADD COLUMN IF NOT EXISTS fwd_of uuid NULL;

CREATE INDEX IF NOT EXISTS messages_fwd_of ON messages (tenant_id, fwd_of) WHERE fwd_of IS NOT NULL;
