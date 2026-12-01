-- 0338_channel_loops.sql - channel loops (spec 182 v0.10 section 9.7, build
-- row C1, SPL-6982). Forward-only, idempotent (a second apply changes
-- nothing).
--
-- Owner HUM-10 (t1 cbb1897b, 2026-11-24, msgs 1d74013c, 3e75de18,
-- 3fb74ba3): "add the loops feature on the channel level as well ... so that
-- one could specifiy the similar kind of loops actions as they were defined
-- on the topics level ... for each topic in the channel"; poll 13fb1941 msg
-- facaaf33 (CL1 A, CL2 B, CL3 B, CL4 B); one trigger per loop (t1 6e8c1cdb
-- msg febf1db4).
--
--   channel_loops       one row per loop of a channel: its prompt, its ONE
--                       trigger (a 1-element array, the wire shape of
--                       topic_loops; the keys of store TopicLoopTriggers,
--                       rdb 0330) and the field it needs, its two time due
--                       times (every_*, daily_at), its state, its author and
--                       the loop's hour counter (spec 182 9.6: 60 fires an
--                       hour across the channel's topics). At most 20 a
--                       channel (store ChannelLoopsMax). The channel FK
--                       cascades a hard delete (store DeleteChannel); a
--                       channel archive keeps the rows, and every claim
--                       skips an archived channel.
--   channel_loop_state  the per-topic runtime of one channel loop on one
--                       topic, made lazily on the first fire, idle arm or
--                       awaited answer: its hour counter (12 an hour),
--                       the agent whose answer it awaits (Q10 A) and the
--                       idle count after a human post. It cascades from
--                       its loop.
--
-- topic_loops and messages are not changed: a channel loop's prompt carries
-- messages.loop_id = channel_loops.loop_id (rdb 0301, no FK).
--
-- Live-data safety: two new, empty tables; no existing row is read or
-- written. RLS and the change stamp as topic_loops (rdb 0301). Runtime
-- grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: apply before a hub that writes either (spec 182 row C2a);
-- an older hub names neither. No personal data, no secret.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS channel_loops (
    tenant_id      text        NOT NULL,
    loop_id        uuid        NOT NULL,
    channel_id     text        NOT NULL,
    prompt         text        NOT NULL CHECK (prompt <> '' AND length(prompt) <= 4000),
    triggers       text[]      NOT NULL CHECK (triggers <@ ARRAY['after_agent_reply', 'before_agent_reply', 'after_human_reply',
                                                                 'every_hour', 'every_n_minutes',
                                                                 'post_has_keyword', 'post_has_file', 'post_has_file_agent', 'post_has_file_human',
                                                                 'blocker_posted', 'no_reply_after_human', 'issue_status_changed', 'daily_at']
                                               AND cardinality(triggers) = 1),
    interval_min   integer     CHECK (interval_min BETWEEN 5 AND 1440),
    next_due_at    timestamptz,
    keyword        text        CHECK (keyword <> '' AND length(keyword) <= 200),
    idle_min       integer     CHECK (idle_min BETWEEN 5 AND 1440),
    daily_at       time,
    daily_tz       text        NOT NULL DEFAULT 'UTC' CHECK (daily_tz <> '' AND length(daily_tz) <= 64),
    daily_due_at   timestamptz,
    set_by         text        NOT NULL CHECK (set_by <> '' AND length(set_by) <= 64),
    set_at         timestamptz NOT NULL,
    state          text        NOT NULL DEFAULT 'on' CHECK (state IN ('on', 'paused')),
    hour_start     timestamptz,
    fires_in_hour  integer     NOT NULL DEFAULT 0 CHECK (fires_in_hour >= 0),
    fires_total    integer     NOT NULL DEFAULT 0 CHECK (fires_total >= 0),
    last_fired_at  timestamptz,
    PRIMARY KEY (tenant_id, loop_id),
    FOREIGN KEY (tenant_id, channel_id) REFERENCES channels (tenant_id, channel_id) ON DELETE CASCADE,
    CHECK ((interval_min IS NOT NULL) = ('every_n_minutes' = ANY (triggers))),
    CHECK ((keyword IS NOT NULL) = ('post_has_keyword' = ANY (triggers))),
    CHECK ((idle_min IS NOT NULL) = ('no_reply_after_human' = ANY (triggers))),
    CHECK ((daily_at IS NOT NULL) = ('daily_at' = ANY (triggers)))
);

CREATE INDEX IF NOT EXISTS channel_loops_channel ON channel_loops (tenant_id, channel_id);
-- The time ticker's claim (store ClaimDueChannelLoops): every workspace's
-- loops by their earliest due time; least() skips NULLs.
CREATE INDEX IF NOT EXISTS channel_loops_due ON channel_loops (least(next_due_at, daily_due_at)) WHERE state = 'on';

CREATE TABLE IF NOT EXISTS channel_loop_state (
    tenant_id      text        NOT NULL,
    loop_id        uuid        NOT NULL,
    task_id        uuid        NOT NULL,
    hour_start     timestamptz,
    fires_in_hour  integer     NOT NULL DEFAULT 0 CHECK (fires_in_hour >= 0),
    fires_total    integer     NOT NULL DEFAULT 0 CHECK (fires_total >= 0),
    last_fired_at  timestamptz,
    awaiting       text        NOT NULL DEFAULT '' CHECK (length(awaiting) <= 64),
    awaiting_until timestamptz,
    idle_due_at    timestamptz,
    idle_post      uuid,
    PRIMARY KEY (tenant_id, loop_id, task_id),
    FOREIGN KEY (tenant_id, loop_id) REFERENCES channel_loops (tenant_id, loop_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS channel_loop_state_task ON channel_loop_state (tenant_id, task_id);
CREATE INDEX IF NOT EXISTS channel_loop_state_idle ON channel_loop_state (idle_due_at) WHERE idle_due_at IS NOT NULL;

-- RLS in the 0021 fail-closed NULLIF shape, as topic_loops (rdb 0301).
ALTER TABLE channel_loops ENABLE ROW LEVEL SECURITY;
ALTER TABLE channel_loops FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON channel_loops;
CREATE POLICY tenant_scope ON channel_loops
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON channel_loops;
CREATE POLICY operator_scope ON channel_loops
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

ALTER TABLE channel_loop_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE channel_loop_state FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON channel_loop_state;
CREATE POLICY tenant_scope ON channel_loop_state
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON channel_loop_state;
CREATE POLICY operator_scope ON channel_loop_state
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

DROP TRIGGER IF EXISTS change_stamp ON channel_loops;
CREATE CONSTRAINT TRIGGER change_stamp AFTER INSERT OR UPDATE OR DELETE ON channel_loops
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump();
DROP TRIGGER IF EXISTS change_stamp ON channel_loop_state;
CREATE CONSTRAINT TRIGGER change_stamp AFTER INSERT OR UPDATE OR DELETE ON channel_loop_state
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump();
