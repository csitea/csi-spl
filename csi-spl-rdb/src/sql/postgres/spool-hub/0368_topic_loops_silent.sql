-- 0368_topic_loops_silent.sql - silent discussion loops and run history
-- (spec 182 v0.18 section 11, SPL-7654; owner HUM-10, t1 10cc6d04 msgs
-- 29cd2d38, a4aa81ae, 1fdd5076, 25a79506 poll 43e23c20 answer A).
-- Forward-only, additive, idempotent.
--
--   topic_loops.silent   boolean NOT NULL DEFAULT false: when true, a run's
--                        prompt and non-blocker reply stay hidden (messages.loop_id
--                        set) and are recorded in topic_loop_runs; on a blocker
--                        reply (failure), the stored prompt is revealed (loop_id
--                        cleared to NULL) and the reply is stored visibly.
--   topic_loop_runs      one row per silent fire (keyed by run_id = prompt_msg_id),
--                        storing timing, agent, outcome ('running'|'ok'|'failed'),
--                        whether shown in the topic, and bounded prompt/reply text
--                        for the loop dialog's last-runs view. Cascades when its
--                        loop is deleted.
--   topic_head_mark_upd  watches loop_id in addition to 0144's head columns so
--   topic_head_apply     clearing messages.loop_id (revealing a failed silent
--                        prompt) rebuilds topic_heads and topic_head_parts in the
--                        same transaction.
--
-- Live-data safety: ADD COLUMN with a constant default is metadata-only; one new
-- empty table with RLS (0021 fail-closed NULLIF shape); two triggers replaced on
-- messages under lock_timeout. No change_stamp trigger on topic_loop_runs (no
-- topic or channel list view reads it, matching scheduled_task_runs). No personal
-- data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE topic_loops ADD COLUMN IF NOT EXISTS silent boolean NOT NULL DEFAULT false;

CREATE TABLE IF NOT EXISTS topic_loop_runs (
    tenant_id     text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    run_id        uuid        NOT NULL,
    loop_id       uuid        NOT NULL,
    task_id       uuid        NOT NULL,
    agent_id      text        NOT NULL DEFAULT '' CHECK (length(agent_id) <= 64 AND (outcome = 'no_target' OR agent_id <> '')),
    prompt_msg_id uuid,
    reply_msg_id  uuid,
    started_at    timestamptz NOT NULL,
    finished_at   timestamptz,
    outcome       text        NOT NULL DEFAULT 'running' CHECK (outcome IN ('running', 'ok', 'failed', 'no_target')),
    shown         boolean     NOT NULL DEFAULT false,
    prompt_text   text        NOT NULL DEFAULT '' CHECK (length(prompt_text) <= 8500),
    reply_text    text        NOT NULL DEFAULT '' CHECK (length(reply_text) <= 4000),
    PRIMARY KEY (tenant_id, run_id),
    CHECK (outcome = 'no_target' OR prompt_msg_id IS NOT NULL),
    FOREIGN KEY (tenant_id, loop_id) REFERENCES topic_loops (tenant_id, loop_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS topic_loop_runs_loop
    ON topic_loop_runs (tenant_id, loop_id, started_at DESC, run_id DESC);
CREATE INDEX IF NOT EXISTS topic_loop_runs_task
    ON topic_loop_runs (tenant_id, task_id);

ALTER TABLE topic_loop_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE topic_loop_runs FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON topic_loop_runs;
CREATE POLICY tenant_scope ON topic_loop_runs
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON topic_loop_runs;
CREATE POLICY operator_scope ON topic_loop_runs
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- rdb 0144's update triggers extended with loop_id: revealing a failed silent
-- loop's prompt clears messages.loop_id from non-NULL to NULL, which makes the
-- row a visible line in topic_head_expected (rdb 0301) and must refresh its head.
DROP TRIGGER IF EXISTS topic_head_mark_upd ON messages;
CREATE TRIGGER topic_head_mark_upd
    AFTER UPDATE OF tenant_id, task_id, msg_id, channel, from_id, to_id, received_at, expires_at, archived_at, loop_id ON messages
    FOR EACH ROW
    WHEN (OLD.tenant_id IS DISTINCT FROM NEW.tenant_id OR OLD.task_id IS DISTINCT FROM NEW.task_id
       OR OLD.msg_id IS DISTINCT FROM NEW.msg_id OR OLD.channel IS DISTINCT FROM NEW.channel
       OR OLD.from_id IS DISTINCT FROM NEW.from_id OR OLD.to_id IS DISTINCT FROM NEW.to_id
       OR OLD.received_at IS DISTINCT FROM NEW.received_at OR OLD.expires_at IS DISTINCT FROM NEW.expires_at
       OR (OLD.archived_at IS NULL) <> (NEW.archived_at IS NULL)
       OR (OLD.loop_id IS NULL) <> (NEW.loop_id IS NULL))
    EXECUTE FUNCTION topic_head_mark_trg();

DROP TRIGGER IF EXISTS topic_head_apply ON messages;
CREATE CONSTRAINT TRIGGER topic_head_apply
    AFTER INSERT OR DELETE
       OR UPDATE OF tenant_id, task_id, msg_id, channel, from_id, to_id, received_at, expires_at, archived_at, loop_id
    ON messages
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION topic_head_apply_trg();
