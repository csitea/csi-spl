#!/bin/bash
#------------------------------------------------------------------------------
# The hub reads of do_spl_discussion_over_limit (SPL-9726), read-only: the
# discussions with their issues, and what is known of each candidate.
#------------------------------------------------------------------------------
# spl_over_limit_read <tmp>: <tmp>/rows from the hub (or the test's file).
spl_over_limit_read() {
  if [[ -n "${OVER_LIMIT_ROWS_FILE:-}" ]]; then cp "$OVER_LIMIT_ROWS_FILE" "$1/rows"; return; fi
  do_require_bin psql && do_spl_cloud_cnf && do_gcp_pin_account "$SPL_CNF" &&
    do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_over_limit_rows "$1" || { do_log "FATAL could not read the discussions of $ENV: nothing starts"; return 1; }
}

# spl_over_limit_evidence <tmp>: <tmp>/evidence for the candidates; no hub
# call without one.
spl_over_limit_evidence() {
  if [[ ! -s "$1/cand.tsv" ]]; then echo END >"$1/evidence"; return; fi
  if [[ -n "${OVER_LIMIT_EVIDENCE_FILE:-}" ]]; then cp "$OVER_LIMIT_EVIDENCE_FILE" "$1/evidence"; return; fi
  spl_via_proxy _spl_over_limit_evidence "$1" || { do_log "FATAL could not read the candidates of $ENV: nothing starts"; return 1; }
}

# _spl_over_limit_psql <out> [psql arg]...: stdin, in one read-only transaction.
_spl_over_limit_psql() {
  local out="$1"; shift
  { echo "BEGIN READ ONLY; SET LOCAL app.rls_scope = 'operator'; SET LOCAL statement_timeout = '60s';"; cat; echo "COMMIT;"; } |
    PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
      psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 "$@" >"$out"
}

# The rows (discussion-over-limit.py says the columns). A link to another
# workspace's topic is not counted. The state is asked over the limit only.
_spl_over_limit_rows() {
  _spl_over_limit_psql "$1/rows" -v lim="$(jq -r .limit "$1/cnf.json")" \
    -v ws="$(jq -r '.workspaces | keys | join(",")' "$1/cnf.json")" <<SQL
SELECT 'W', t.tenant_id, (SELECT count(*) FROM issue_discussions d WHERE d.tenant_id = t.tenant_id)
  FROM tenants t WHERE t.tenant_id = ANY (string_to_array(:'ws', ','));
WITH d AS MATERIALIZED (
  SELECT d.tenant_id, d.task_id, count(*) AS n,
         count(*) FILTER (WHERE i.archived_at IS NULL AND i.status NOT IN ('done', 'diss')) AS open,
         string_agg(d.number || ':' || extract(epoch FROM d.linked_at)::bigint, ',' ORDER BY d.number) AS nums
    FROM issue_discussions d JOIN issues i ON i.tenant_id = d.tenant_id AND i.number = d.number
   WHERE d.tenant_id = ANY (string_to_array(:'ws', ',')) AND d.origin_tenant IS NULL AND i.deleted_at IS NULL
   GROUP BY 1, 2)
SELECT 'D', d.tenant_id, d.task_id, CASE WHEN d.n <= :lim THEN 'ok'
         WHEN d.task_id = issue_discussion_default(d.tenant_id) THEN 'the issue backlog'
         WHEN o.msg_id IS NULL THEN 'no message left'
         WHEN o.channel IS NULL THEN 'direct message'
         WHEN o.channel = 'issues' THEN 'an issue''s own discussion'
         WHEN o.channel = 'lobby' THEN 'the lobby'
         WHEN o.channel IN ('tasks', 'probe') THEN 'system channel'
         WHEN c.archived_at IS NOT NULL OR c.deleted_at IS NOT NULL OR EXISTS (SELECT 1 FROM messages a
               WHERE a.tenant_id = d.tenant_id AND a.task_id = d.task_id AND a.archived_at IS NOT NULL) THEN 'archived'
         WHEN EXISTS (SELECT 1 FROM topic_pauses p WHERE p.tenant_id = d.tenant_id AND p.task_id = d.task_id) THEN 'paused'
         WHEN $(_spl_sweep_private_sql o) THEN 'private'
         WHEN coalesce(w.settings->'spool_enc' = 'true'::jsonb, false) THEN 'encrypted workspace'
         WHEN c.humans_only_at IS NOT NULL
              OR NOT coalesce(c.ai_agents, (w.settings->>'channel_ai_agents')::boolean, true) THEN 'AI agents are off'
         ELSE 'ok' END, d.n, d.open, d.nums
  FROM d JOIN tenants w ON w.tenant_id = d.tenant_id
  LEFT JOIN LATERAL (SELECT f.tenant_id, f.msg_id, f.channel, f.is_private_scope FROM messages f
         WHERE d.n > :lim AND f.tenant_id = d.tenant_id AND f.task_id = d.task_id
         ORDER BY f.received_at, f.msg_id LIMIT 1) o ON true
  LEFT JOIN channels c ON c.tenant_id = o.tenant_id AND c.channel_id = o.channel
 ORDER BY 2, 3;
SELECT 'END';
SQL
}

# Per candidate: why it is not started ('' = it may), and its opening post.
# "started on another box" reads the hub's copy of the task this action sent,
# stored before the task is delivered (spl_over_limit_finish), so a lease that
# moved starts no second one.
_spl_over_limit_evidence() {
  _spl_over_limit_psql "$1/evidence" -v cand="$(jq -Rsc 'split("\n") | map(select(. != "") | split("\t"))' "$1/cand.tsv")" <<'SQL'
WITH k AS MATERIALIZED (SELECT e->>0 AS tenant_id, (e->>1)::uuid AS task_id, (e->>2)::uuid AS sent_on
  FROM jsonb_array_elements(:'cand'::jsonb) e)
SELECT k.tenant_id, k.task_id,
       CASE WHEN EXISTS (SELECT 1 FROM messages r WHERE r.tenant_id = k.tenant_id AND r.task_id = k.task_id
                AND r.body LIKE '**AI action: Re-incarnate discussion** (ai-action=reincarnate)%') THEN 'a re-incarnation was already asked there'
            WHEN EXISTS (SELECT 1 FROM tenants t JOIN messages r ON r.tenant_id = t.tenant_id AND r.task_id = k.sent_on
                WHERE strpos(r.body, 'discussion-over-limit ' || k.task_id) > 0) THEN 'started on another box'
            WHEN EXISTS (SELECT 1 FROM fleet_asks f WHERE f.state IN ('open', 'acked', 'queued', 'needs_owner')
                AND (f.discussion = k.task_id OR f.topic IN (k.task_id::text, 'dispatch-' || left(k.task_id::text, 8)))
                AND concat_ws(' ', f.topic, f.placement, f.summary) ~* 're-?incarnat|issue.?split') THEN 'such a task is queued or running'
            ELSE '' END,
       translate(encode(convert_to(json_build_object('task_id', o.task_id, 'msg_id', o.msg_id, 'channel', o.channel,
         'from', o.from_id, 'from_box', o.from_box, 'typed_by', o.typed_by, 'is_parent', 1, 'body', o.body)::text, 'UTF8'), 'base64'), E'\n', '')
  FROM k JOIN LATERAL (SELECT m.* FROM messages m WHERE m.tenant_id = k.tenant_id AND m.task_id = k.task_id
         ORDER BY m.received_at, m.msg_id LIMIT 1) o ON true;
SELECT 'END';
SQL
}
