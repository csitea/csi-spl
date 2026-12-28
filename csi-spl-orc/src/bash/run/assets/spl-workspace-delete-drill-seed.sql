-- The rows of do_spl_workspace_delete_drill_seed (spec 203 row B8), run by psql
-- as the hub's own login, so row level security and every trigger bind.
-- Variables: t the workspace, role its own role (the mark of a finished seed:
-- with it there, nothing is written twice), repo, edit and key of a doc edit.
-- All values are made up.
BEGIN;
SET LOCAL app.rls_scope = 'operator';
SELECT set_config('app.tenant_id', :'t', true) \g /dev/null
SELECT count(*) = 0 AS gone FROM tenants WHERE tenant_id = :'t' \gset
\if :gone
DO $$ BEGIN RAISE EXCEPTION 'no such workspace in the dev hub: make it first (do_spl_tenant_create)'; END $$;
\endif
SELECT count(*) = 0 AS fresh FROM rbac_roles WHERE role_id = :'role' \gset
\if :fresh

-- a member with a role of its own, a channel, two messages, an issue
INSERT INTO rbac_roles (role_id, tenant_id, description) VALUES (:'role', :'t', 'deletion drill');
INSERT INTO humans (display_name, email) VALUES ('FirstName LastName', :'t' || '@example.com') RETURNING human_id AS hum \gset
INSERT INTO tenant_memberships (tenant_id, human_id, role, admitted_by) VALUES (:'t', :'hum', 'developer', 'deletion-drill');
INSERT INTO tenant_member_roles (tenant_id, human_id, role_id, granted_by) VALUES (:'t', :'hum', :'role', :'hum');
INSERT INTO channels (tenant_id, channel_id, name, created_by) VALUES (:'t', 'drill', 'drill', :'hum');
SELECT gen_random_uuid() AS topic, gen_random_uuid() AS msg, gen_random_uuid() AS poll \gset
INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, expires_at, channel)
  SELECT :'t', m.id::uuid, :'topic', now(), 'box-wui', :'hum', 'box-wui', 'ALL-0', 'note', m.body,
         jsonb_build_object('v', 1, 'msg_id', m.id, 'body', m.body), 'drill-' || m.id, ''::bytea, now() + interval '7 days', 'drill'
    FROM (VALUES (:'msg', 'drill message, with a file'), (:'poll', E'```poll\nDrill?\n- [A] yes\n- [B] no\n```')) AS m (id, body);
INSERT INTO message_reactions (tenant_id, msg_id, actor, emoji) VALUES (:'t', :'msg', :'hum', '👍');
INSERT INTO message_revisions (tenant_id, msg_id, revision, body, edited_by, edited_at) VALUES (:'t', :'msg', 1, 'drill message', :'hum', now());
INSERT INTO issue_labels (tenant_id, label_id, name) VALUES (:'t', 'drill', 'drill');
INSERT INTO issue_counters (tenant_id, last_number) VALUES (:'t', 1)
  ON CONFLICT (tenant_id) DO UPDATE SET last_number = issue_counters.last_number + 1 RETURNING last_number AS num \gset
INSERT INTO issues (tenant_id, number, title, task_id, labels, created_by, updated_by) VALUES (:'t', :num, 'drill issue', :'topic', '{drill}', :'hum', :'hum');
INSERT INTO issue_discussions (tenant_id, number, task_id) VALUES (:'t', :num, :'topic') ON CONFLICT DO NOTHING;

-- a doc three sections deep, and one only its person can read
SELECT set_config('app.doc_human_id', :'hum', true) \g /dev/null
SELECT gen_random_uuid() AS doc, gen_random_uuid() AS lock, gen_random_uuid() AS i1, gen_random_uuid() AS i2 \gset
INSERT INTO workspace_doc (id, tenant_id, title, restricted_to_human) VALUES (:'doc', :'t', 'drill doc', NULL), (:'lock', :'t', 'drill locked doc', :'hum');
INSERT INTO workspace_doc_item (id, tenant_id, doc_id, parent_id, ord) VALUES (:'i1', :'t', :'doc', NULL, 1), (gen_random_uuid(), :'t', :'lock', NULL, 1);
INSERT INTO workspace_doc_item (id, tenant_id, doc_id, parent_id, ord) VALUES (:'i2', :'t', :'doc', :'i1', 1);
INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) VALUES (:'t', :'doc', :'i2', 1);

-- a fake vendor key, and a row in every table that refuses a direct DELETE
INSERT INTO workspace_vendor_keys (tenant_id, kind, key_id, ciphertext, wrapped_dek, kms_key_version, last4, fingerprint, set_by)
  VALUES (:'t', 'claude', gen_random_uuid(), convert_to('sk-test-0000', 'UTF8'), '\x00'::bytea, 'drill', '0000', repeat('0', 64), :'hum');
INSERT INTO workspace_vendor_key_audit (tenant_id, kind, action, actor, last4) VALUES (:'t', 'claude', 'set', :'hum', '0000');
INSERT INTO workspace_vendor_login_audit (tenant_id, kind, box_id, op, actor, result) VALUES (:'t', 'claude', 'box-del-drill', 'login', :'hum', 'ok');
INSERT INTO auth_replica_audit (tenant_id, kind, box_id, op, actor, result) VALUES (:'t', 'claude', 'box-del-drill', 'fetch', :'hum', 'ok');
INSERT INTO usage_events (tenant_id, kind, key_source, turn_id) VALUES (:'t', 'unmetered', 'hub', 'drill');
INSERT INTO hours_changes (tenant_id, actor, actor_kind, object, key) VALUES (:'t', :'hum', 'member', 'entry', 'drill');
INSERT INTO sql_query_audit (audit_id, tenant_id, human_id, query_text, duration_ms) VALUES (gen_random_uuid()::text, :'t', :'hum', 'SELECT 1', 1);
INSERT INTO demo_post_audit (tenant_id, action, human_id, msg_id, body) VALUES (:'t', 'post', :'hum', :'msg', 'drill');
INSERT INTO marketing_post_events (tenant_id, channel_id, event_type, actor_type) VALUES (:'t', gen_random_uuid(), 'channel_connect', 'system');
INSERT INTO marketing_metric_definitions (tenant_id, metric, version) VALUES (:'t', 'drill', 1);
INSERT INTO marketing_metric_samples (tenant_id, source, object_type, metric, value, period_start, period_end) VALUES (:'t', 'drill', 'site', 'drill', 1, now(), now());
INSERT INTO message_revocations (tenant_id, revoke_id, scope, root_msg_id, n_rows, by, reason) VALUES (:'t', gen_random_uuid(), 'card', :'msg', 0, :'hum', 'drill');
INSERT INTO drive_upload_events (tenant_id, upload_id, action, state, actor) VALUES (:'t', gen_random_uuid(), 'queue', 'queued', :'hum');

-- rows that name the workspace from outside it, its repository and its doc
-- edit. The task is paused and the edit superseded: no hub worker takes them.
INSERT INTO fleet_token_burn_events (box_tag, agent_id, vendor, minute_bucket, work_tenant) VALUES (:'t', 'c-999', 'claude', date_trunc('minute', now()), :'t');
INSERT INTO scheduled_tasks (task_id, level, name, owner_id, scope_object, trigger_kind, trigger_spec, action_kind, action_spec, state, paused_reason,
    instance_tenants, created_by, created_at, updated_at)
  VALUES (gen_random_uuid(), 'instance', 'deletion drill ' || :'t', :'hum', 'topic', 'daily', '{"at": "03:00"}', 'notify', '{}', 'paused', 'by_person',
    ARRAY[:'t'], :'hum', now(), now());
INSERT INTO software_projects (tenant_id, project_slug, name) VALUES (:'t', 'drill', 'drill');
INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, is_primary, repo_web_url) VALUES (:'t', :'repo', 'drill', true, 'https://github.com/' || :'repo');
INSERT INTO repo_doc_edits (edit_id, tenant_id, human_id, actor_kind, path, base_blob, overlay_key, text_sha256, author_name, author_email, author_source, status,
    next_try_at, first_saved_at)
  VALUES (:'edit', :'t', :'hum', 'member', 'drill', 'drill', :'key', 'drill', 'FirstName LastName', :'t' || '@example.com', 'signin', 'superseded', now(), now());

\endif
COMMIT;
SELECT 'wdds-end';
