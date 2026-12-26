#!/bin/bash
#------------------------------------------------------------------------------
# @description List the discussions with more than 9 messages of their
# @description requester, and whether a goal is agreed there (spec 157 4.12,
# @description SPL-9594): `no goal`, `proposed` (a line starting "Goal:"),
# @description `agreed` (the requester wrote after it). Then one count line,
# @description new and older discussions apart, for the hourly post.
# @description DRY_RUN=0 sends one spool reminder per `no goal` discussion and
# @description UTC day to the last agent that posted there, else to the lease
# @description holder; only the machine with the lease sends. It posts in no
# @description discussion, closes none, prints no text; read-only on the hub.
# @param ENV (required) - dev or prd
# @param DRY_RUN (optional) - 1 (default) prints the table and the plan only; 0 sends
# @param GOAL_ROWS_FILE (optional) - read the rows from this file instead of the hub (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ENV=prd ./run -a do_spl_discussion_goal_check
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_discussion_goal_check
#------------------------------------------------------------------------------
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
do_spl_discussion_goal_check() {
  spl_require_cloud_env || return 1
  local dry="${DRY_RUN:-1}" tmp rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  spl_lease_init ro || return 1
  spl_lease_conf
  # shellcheck disable=SC2034 # read by spl_sweep_holder and spl_sweep_send
  local SWEEP_ORCH="${LEASE_ORCH:-$(spl_role_seat 1)}" SWEEP_FROM="${LEASE_ORCH:-$(spl_role_seat 1)}"
  if (( ! dry )) && spl_lease_read && spl_lease_remote; then
    do_log "INFO the dispatch lease is held by $LH: this machine sends nothing"; return 0
  fi
  tmp="$(mktemp -d)" || return 1
  if spl_goal_rows "$tmp/rows" &&
    SKIP_T="$(spl_test_workspaces)" SKIP_RE="${SWEEP_SKIP_RE-(^|[-_ ])(e2e|test|proof)([-_ ]|$)}" \
      python3 "$PROJ_PATH/src/bash/scripts/discussion-goal-check.py" "$tmp/rows" "$tmp/remind"; then
    if (( dry )); then spl_goal_remind "$tmp" 1
    else ( flock -n 9 || { do_log "INFO another goal check is sending - skipped"; exit 0; }
      spl_goal_remind "$tmp" 0 ) 9>"$LEASE_DIR/goal-check.lock" || rc=1; fi
  else rc=1; fi
  rm -rf "$tmp"
  return $rc
}

# spl_goal_remind <tmp> <dry>: one note per line of <tmp>/remind not yet
# reminded today; one that does not reach its agent goes to the lease holder.
spl_goal_remind() {
  local tmp="$1" dry="$2" state="$LEASE_DIR/goal-check-$ENV.state" day t task who n agent key holder rc=0
  day="$(date -u +%F)"; holder="$(spl_sweep_holder)"
  while IFS=$'\t' read -r t task who n agent; do
    key="$day $t $task"
    grep -qxF -- "$key" "$state" 2>/dev/null && continue
    [[ "$agent" == - ]] && agent="$holder"
    if (( dry )); then echo "PLAN remind $agent: $t $task"; continue; fi
    printf '%s\n\n%s\n' "**Goal check** ($ENV): discussion $task (workspace $t) has $n messages of its requester $who and no goal." \
      "Propose one there now: a line that starts with \`Goal:\`, with a clear scope, and a form for the requester's yes. The rule: \`csi-spl-doc/specs/157-dispatch-automation/spec.md\` section 4.12." >"$tmp/note.md"
    spl_sweep_send "$agent" "$tmp/note.md" discussion-goal-check ||
      { [[ "$agent" != "$holder" ]] && spl_sweep_send "$holder" "$tmp/note.md" discussion-goal-check; } || { rc=1; continue; }
    { grep "^$day " "$state" 2>/dev/null; echo "$key"; } >"$tmp/state" && cp "$tmp/state" "$state" || rc=1
  done <"$tmp/remind"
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
              WHEN coalesce(w.settings->'spool_enc' = 'true'::jsonb, false) THEN 'spool_enc'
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
