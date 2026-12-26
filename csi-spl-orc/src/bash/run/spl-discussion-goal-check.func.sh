#!/bin/bash
#------------------------------------------------------------------------------
# @description List the discussions with more than 9 messages of their
# @description requester, and whether a goal is agreed there (spec 157 4.12,
# @description SPL-9594): `no goal`, `proposed` (a line starting "Goal:"),
# @description `agreed` (the requester wrote after it). Then one count line,
# @description new and older discussions apart, for the hourly post.
# @description DRY_RUN=0 reminds, once per `no goal` discussion and UTC day and
# @description oldest first, the last agent that posted there while its lane is
# @description live; the rest (a closed seat, no agent, the lease holder itself)
# @description go to the lease holder as ONE note. Only the machine with a fresh
# @description lease sends. It posts in no discussion, closes none, prints no
# @description message text; read-only on the hub.
# @param ENV (required) - dev or prd
# @param DRY_RUN (optional) - 1 (default) prints the table and the plan only; 0 sends
# @param GOAL_REMIND_MAX (optional) - notes to agents per run, default 5; the output says how many are left for the next run
# @param GOAL_LANES_FILE (optional) - read the fleet lane map JSON from this file instead of lane-map.sh (tests)
# @param GOAL_ROWS_FILE (optional) - read the rows from this file instead of the hub (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ENV=prd ./run -a do_spl_discussion_goal_check
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_discussion_goal_check
#------------------------------------------------------------------------------
do_spl_discussion_goal_check() {
  spl_require_cloud_env || return 1
  local dry="${DRY_RUN:-1}" tmp rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  [[ "${GOAL_REMIND_MAX:=5}" =~ ^[1-9][0-9]{0,2}$ ]] || { do_log "FATAL GOAL_REMIND_MAX must be 1 to 999, got '$GOAL_REMIND_MAX'"; return 1; }
  # on the first call, not at load time: no eager file (run-eager-files.tst.sh)
  declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_lease_init ro || return 1
  spl_lease_conf
  # shellcheck disable=SC2034 # read by spl_sweep_holder and spl_sweep_send
  local SWEEP_ORCH="${LEASE_ORCH:-$(spl_role_seat 1)}" SWEEP_FROM="${LEASE_ORCH:-$(spl_role_seat 1)}"
  spl_lease_read
  # no lease file reads as epoch 0, too old; one older than 2 x LEASE_STALE is a stopped
  # loop's: another machine may hold it now
  if (( ! dry )) && { spl_lease_remote || (( $(spl_lease_now) - LT > 2 * LEASE_STALE )); }; then
    do_log "INFO this machine has no fresh dispatch lease (holder $LH): it sends nothing"; return 0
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

# spl_goal_lanes <out>: "<id>@<box> <its discussion>" per live lane of the
# fleet; a role seat has "*". An id is used again for a new lane, so an id
# alone does not say that the agent of an old discussion is still there.
spl_goal_lanes() {
  if [[ -n "${GOAL_LANES_FILE:-}" ]]; then cat "$GOAL_LANES_FILE"
  else timeout 60 bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-map.sh" --json 2>/dev/null 9>&-; fi | sed -n '/^{/,$p' |
    jq -r --arg rx "^${SPL_ROLE_SEAT_RX:?}$" 'if .hub == "ok" then .lanes[] else error("no hub") end | select(.state == "live") |
      "\(.agent_id)@\(.agent_box) \(if (.agent_id | test($rx)) then "*" else .topic end)"' >"$1" 2>/dev/null && [[ -s "$1" ]]
}

# spl_goal_remind <tmp> <dry>: the lines of <tmp>/remind not yet reminded
# today: one note to each live agent, up to GOAL_REMIND_MAX, then one list.
spl_goal_remind() {
  local tmp="$1" dry="$2" state="$LEASE_DIR/goal-check-$ENV.state" day t task who n agent holder at sent=0 left=0 rc=0
  local ask="Propose one there now: a line that starts with \`Goal:\`, with a clear scope, and a form for the requester's yes. The rule: \`csi-spl-doc/specs/157-dispatch-automation/spec.md\` section 4.12."
  day="$(date -u +%F)"; holder="$(spl_sweep_holder)"; at="$LH"
  [[ "$at" == *@* ]] || at="$holder@${LEASE_MACHINE:-$(spl_desk_box_default)}"
  spl_goal_lanes "$tmp/lanes" || { do_log "WARN the fleet lane map was not read: no reminder planned or sent"; return $((! dry)); }
  grep "^$day " "$state" >"$tmp/state" 2>/dev/null
  # written before any send: a day that cannot be recorded would be sent again
  (( dry )) || cp "$tmp/state" "$state" || { do_log "FATAL cannot write $state: nothing was sent"; return 1; }
  while IFS=$'\t' read -r t task who n agent; do
    grep -qxF -- "$day $t $task" "$tmp/state" && continue
    if [[ "$agent" != "$at" ]] && grep -qxF -e "$agent $task" -e "$agent *" "$tmp/lanes"; then
      (( sent < GOAL_REMIND_MAX )) || { left=$((left + 1)); continue; }
      sent=$((sent + 1))
      (( dry )) && { echo "PLAN remind $agent: $t $task"; continue; }
      printf '%s\n\n%s\n' "**Goal check** ($ENV): discussion $task (workspace $t) has $n messages of its requester $who and no goal." "$ask" >"$tmp/note.md"
      spl_goal_send "$agent" "$tmp/note.md" 6 && { echo "$day $t $task" >>"$state"; continue; }
    fi
    (( dry )) && echo "PLAN list to $holder: $t $task"
    echo "| $t | $task | $who | $n |" >>"$tmp/list"; echo "$day $t $task" >>"$tmp/listed"
  done <"$tmp/remind"
  if (( ! dry )) && [[ -s "$tmp/list" ]]; then
    { printf '%s\n\n%s\n\n' "**Goal check** ($ENV): $(wc -l <"$tmp/list") discussion(s) have no goal and no live agent of their own." "$ask"
      printf '| workspace | discussion | requester | messages |\n|---|---|---|---|\n'; cat "$tmp/list"; } >"$tmp/note.md"
    if spl_goal_send "$holder" "$tmp/note.md" '[567]'; then cat "$tmp/listed" >>"$state"; else rc=1; fi
  fi
  echo "REMINDERS left for the next run: $left (at most $GOAL_REMIND_MAX notes to agents per run)"
  return $rc
}

# spl_goal_send <to> <note> <ok>: 0 when delivered. <ok> matches the exits of
# spool-send.sh that count too: 6 = in the inbox, the pane was busy; 5 and 7 =
# in the inbox, no agent in a pane (the next lease holder reads it).
spl_goal_send() {
  local rc=0
  spl_sweep_send "$1" "$2" discussion-goal-check || rc=$?
  # shellcheck disable=SC2053 # a pattern on purpose
  [[ $rc == 0 || $rc == $3 ]]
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
