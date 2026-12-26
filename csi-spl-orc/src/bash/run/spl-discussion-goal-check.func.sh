#!/bin/bash
#------------------------------------------------------------------------------
# @description List the discussions with more than 9 messages of their
# @description requester, and whether a goal is agreed there (spec 157 4.12,
# @description SPL-9594): `no goal`, `proposed` (a line starting "Goal:"),
# @description `agreed` (the requester wrote after it). Then one count line,
# @description new and older discussions apart, for the hourly post.
# @description It posts nothing, sends nothing, prints no message text; read-only.
# @param ENV (required) - dev or prd
# @param GOAL_ROWS_FILE (optional) - read the rows from this file instead of the hub (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ENV=prd ./run -a do_spl_discussion_goal_check
#------------------------------------------------------------------------------
do_spl_discussion_goal_check() {
  spl_require_cloud_env || return 1
  local tmp rc=0
  tmp="$(mktemp -d)" || return 1
  spl_goal_rows "$tmp/rows" &&
    SKIP_T="$(spl_test_workspaces)" SKIP_RE="${SWEEP_SKIP_RE-(^|[-_ ])(e2e|test|proof)([-_ ]|$)}" \
      python3 "$PROJ_PATH/src/bash/scripts/discussion-goal-check.py" "$tmp/rows" || rc=1
  rm -rf "$tmp"
  return $rc
}

# spl_goal_rows <out>: from GOAL_ROWS_FILE or the hub, one TSV line per
# message: workspace, its name, discussion, state (open, or why it is left
# out: then its first message only), who ordered a re-incarnation ('' = none),
# epoch, msg_id, author, author's box, 1 when it has a Goal line.
spl_goal_rows() {
  if [[ -n "${GOAL_ROWS_FILE:-}" ]]; then
    cp "$GOAL_ROWS_FILE" "$1"; return
  fi
  do_require_bin yq psql && do_spl_cloud_cnf && do_gcp_pin_account "$SPL_CNF" &&
    do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_goal_rows_read "$1" || { do_log "FATAL could not read the discussions of $ENV"; return 1; }
}

# Read-only, inside spl_via_proxy; no body leaves the hub. What is private, a
# pause notice and a loop prompt is the unanswered sweep's own SQL.
_spl_goal_rows_read() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 >"$1" <<SQL
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
WITH a AS MATERIALIZED (SELECT DISTINCT m.tenant_id, m.task_id FROM messages m WHERE m.archived_at IS NOT NULL),
t AS MATERIALIZED (
  SELECT m.tenant_id, m.task_id, bool_or(m.loop_id IS NOT NULL) AS loop
    FROM messages m WHERE m.expires_at > now() GROUP BY 1, 2 HAVING count(*) > 9),
d AS MATERIALIZED (
  SELECT t.tenant_id, w.display_name, t.task_id, o.msg_id AS first_id,
         CASE WHEN o.channel IS NULL THEN 'dm'
              WHEN o.channel IN ('issues', 'tasks', 'probe') THEN 'channel'
              WHEN a.task_id IS NOT NULL OR c.archived_at IS NOT NULL OR c.deleted_at IS NOT NULL THEN 'closed'
              WHEN t.loop OR o.channel = 'scheduled-runs' OR EXISTS (SELECT 1 FROM topic_loops l
                    WHERE l.tenant_id = t.tenant_id AND l.task_id = t.task_id) THEN 'timer'
              WHEN $(_spl_sweep_private_sql o) THEN 'private'
              WHEN coalesce(w.settings->'spool_enc' = 'true'::jsonb, false) THEN 'encrypted'
              ELSE 'open' END AS state
    FROM t JOIN tenants w ON w.tenant_id = t.tenant_id
    LEFT JOIN a ON a.tenant_id = t.tenant_id AND a.task_id = t.task_id
    JOIN LATERAL (SELECT f.tenant_id, f.msg_id, f.channel, f.is_private_scope FROM messages f
                   WHERE f.tenant_id = t.tenant_id AND f.task_id = t.task_id
                   ORDER BY f.received_at, f.msg_id LIMIT 1) o ON true
    LEFT JOIN channels c ON c.tenant_id = o.tenant_id AND c.channel_id = o.channel),
b AS MATERIALIZED (
  SELECT d.tenant_id, d.task_id, r.from_id AS ordered_by
    FROM d JOIN messages o ON o.tenant_id = d.tenant_id AND o.msg_id = d.first_id AND o.from_id NOT LIKE 'HUM-%'
    JOIN LATERAL (SELECT r.from_id FROM messages r
           WHERE r.tenant_id = o.tenant_id
             AND r.task_id = ANY (ARRAY(SELECT (regexp_matches(o.body, '/t/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})', 'g'))[1]::uuid))
             AND r.body LIKE '**AI action: Re-incarnate discussion** (ai-action=reincarnate)%'
             AND strpos(o.body, substring(r.body from 'titled \*\*([^*]+)\*\*')) > 0
           ORDER BY r.received_at DESC LIMIT 1) r ON true
   WHERE d.state = 'open')
SELECT d.tenant_id, coalesce(d.display_name, ''), d.task_id, d.state, coalesce(b.ordered_by, ''),
       extract(epoch FROM m.received_at)::bigint, m.msg_id, coalesce(m.typed_by, m.from_id), coalesce(m.from_box, ''),
       CASE WHEN strpos(m.body, 'Goal') > 0 AND m.body ~ '(^|\n)[ \t]*(\*\*|__)?Goal(\*\*|__)?:' THEN 1 ELSE 0 END
  FROM d JOIN messages m ON m.tenant_id = d.tenant_id AND m.task_id = d.task_id
  LEFT JOIN b ON b.tenant_id = d.tenant_id AND b.task_id = d.task_id
 WHERE (d.state = 'open' OR m.msg_id = d.first_id) AND m.expires_at > now()
   AND NOT m.note_to_self AND NOT $(_spl_sweep_pause_notice_sql m)
 ORDER BY 1, 3, m.received_at, m.msg_id;
COMMIT;
SQL
}
