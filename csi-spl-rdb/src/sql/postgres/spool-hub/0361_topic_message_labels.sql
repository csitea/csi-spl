-- 0361_topic_message_labels.sql - labels on topics and messages (spec 187
-- section 4.3.1 and 8.1, decision D19, build row S11, SPL-7443).
-- Forward-only, idempotent (a second apply changes nothing).
--
--   topic_labels     one row per (topic, label): the label_id a topic
--                    carries, who set it and when
--   message_labels   one row per (message, label), the same for a message
--
-- One catalogue: label_id is a row of the workspace's existing issue_labels
-- (rdb 0047), so a label means the same on an issue, a topic and a message.
-- Removing a label from the catalogue removes it from every topic and
-- message (ON DELETE CASCADE). At most 20 labels per object, the issues'
-- cap: the store enforces it (store.ObjectLabelsMax).
--
-- Rows, not a labels text[] column as on issues: messages is the hub's
-- largest table, written once per row; a column would put a GIN index on
-- the hot insert path. Rows touch only the labelled objects. The search
-- compile reads them with EXISTS on the primary key (store/search_postgres.go).
--
-- The change_stamp trigger (rdb 0103): a label change moves the tenant's
-- stamp, so a stamped repeat read of a list never answers 304 with the old
-- chips (as topic_priorities, rdb 0214).
--
-- Live-data safety: two new, empty tables; no existing table is touched.
-- Runtime grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- DEPLOY ORDER: any time before the hub that reads it.

CREATE TABLE IF NOT EXISTS topic_labels (
    tenant_id text        NOT NULL,
    task_id   uuid        NOT NULL,
    label_id  text        NOT NULL,
    set_by    text        NOT NULL CHECK (length(set_by) <= 64),
    set_at    timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, task_id, label_id),
    FOREIGN KEY (tenant_id, label_id) REFERENCES issue_labels (tenant_id, label_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS topic_labels_label ON topic_labels (tenant_id, label_id);

CREATE TABLE IF NOT EXISTS message_labels (
    tenant_id text        NOT NULL,
    msg_id    uuid        NOT NULL,
    label_id  text        NOT NULL,
    set_by    text        NOT NULL CHECK (length(set_by) <= 64),
    set_at    timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, msg_id, label_id),
    FOREIGN KEY (tenant_id, msg_id) REFERENCES messages (tenant_id, msg_id) ON DELETE CASCADE,
    FOREIGN KEY (tenant_id, label_id) REFERENCES issue_labels (tenant_id, label_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS message_labels_label ON message_labels (tenant_id, label_id);

-- RLS in the 0021 fail-closed NULLIF shape, as topic_priorities (rdb 0214):
-- a tenant reads and writes only its own rows; the operator scope sees
-- everything (a channel move runs there).
ALTER TABLE topic_labels ENABLE ROW LEVEL SECURITY;
ALTER TABLE topic_labels FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON topic_labels;
CREATE POLICY tenant_scope ON topic_labels
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON topic_labels;
CREATE POLICY operator_scope ON topic_labels
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

ALTER TABLE message_labels ENABLE ROW LEVEL SECURITY;
ALTER TABLE message_labels FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_scope ON message_labels;
CREATE POLICY tenant_scope ON message_labels
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
DROP POLICY IF EXISTS operator_scope ON message_labels;
CREATE POLICY operator_scope ON message_labels
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

-- message_labels reaches a channel through its message, so it carries
-- rdb 0169's restrictive channel_scope policy in the message_reactions
-- shape: a session scoped to one channel (an embed visitor) reads and
-- writes only the labels of that channel's messages; an unscoped session
-- is unchanged. topic_labels names no channel and no message (a topic
-- spans channels), as topic_priorities.
DROP POLICY IF EXISTS channel_scope ON message_labels;
CREATE POLICY channel_scope ON message_labels AS RESTRICTIVE
    USING (CASE WHEN NULLIF(current_setting('app.channel_scope', true), '') IS NULL THEN 1 END IS NOT NULL
           OR EXISTS (SELECT 1 FROM messages m
                      WHERE m.tenant_id = message_labels.tenant_id AND m.msg_id = message_labels.msg_id
                        AND m.channel = current_setting('app.channel_scope', true)))
    WITH CHECK (CASE WHEN NULLIF(current_setting('app.channel_scope', true), '') IS NULL THEN 1 END IS NOT NULL
           OR EXISTS (SELECT 1 FROM messages m
                      WHERE m.tenant_id = message_labels.tenant_id AND m.msg_id = message_labels.msg_id
                        AND m.channel = current_setting('app.channel_scope', true)));

DROP TRIGGER IF EXISTS change_stamp ON topic_labels;
CREATE CONSTRAINT TRIGGER change_stamp AFTER INSERT OR UPDATE OR DELETE ON topic_labels
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump();
DROP TRIGGER IF EXISTS change_stamp ON message_labels;
CREATE CONSTRAINT TRIGGER change_stamp AFTER INSERT OR UPDATE OR DELETE ON message_labels
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump();
