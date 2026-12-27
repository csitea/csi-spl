#!/bin/bash
#------------------------------------------------------------------------------
# @description The 10th issue of a discussion starts its re-incarnation by
# @description itself (spec 034 FR-RI-005, SPL-9726). Counts ALL issues of each
# @description discussion (archived too, deleted not); when an issue that was
# @description not there at the last run takes one over cnf
# @description env.box.discussion_over_limit.limit, the dispatch holder gets ONE
# @description task: the web page's own "Re-incarnate discussion" instruction,
# @description or, with more OPEN issues than the limit, the split rule (spec 135
# @description section 13). At most one start per run, one per discussion ever.
# @description The first run, and one with a lost state file, records and starts
# @description nothing. Never for a paused, archived, private, encrypted or
# @description AI-off discussion, a direct message, an issue's own discussion,
# @description the lobby, the backlog, an excluded one, or one already asked.
# @description DRY_RUN=1 (default) is the report: it writes and sends nothing and
# @description judges the workspaces that are off too. DRY_RUN=0 acts only on the
# @description machine with a fresh dispatch lease, for the workspaces that are on.
# @description Read-only on the hub.
# @param ENV (required) - dev or prd
# @param DRY_RUN (optional) - 1 (default) reports; 0 records and sends
# @param OVER_LIMIT_CNF (optional) - default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param OVER_LIMIT_ROWS_FILE (optional) - the discussions, instead of the hub (tests)
# @param OVER_LIMIT_EVIDENCE_FILE (optional) - the candidates' read, instead of the hub (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ENV=prd ./run -a do_spl_discussion_over_limit
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_discussion_over_limit
#------------------------------------------------------------------------------
do_spl_discussion_over_limit() {
  spl_require_cloud_env || return 1
  do_require_bin yq jq node python3 || return 1
  local dry="${DRY_RUN:-1}" tmp rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  # on the first call, not at load time: no eager file (run-eager-files.tst.sh)
  declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_lease_init ro || return 1
  spl_lease_conf
  # shellcheck disable=SC2034 # read by spl_sweep_holder and spl_sweep_send
  local SWEEP_ORCH="${LEASE_ORCH:-$(spl_role_seat 1)}" SWEEP_FROM="${LEASE_ORCH:-$(spl_role_seat 1)}"
  spl_lease_read
  if (( ! dry )) && { spl_lease_remote || (( $(spl_lease_now) - LT > 2 * LEASE_STALE )); }; then
    do_log "INFO discussion-over-limit: this machine has no fresh dispatch lease (holder $LH): nothing done"; return 0
  fi
  tmp="$(mktemp -d)" || return 1
  if ! spl_over_limit_cnf "$tmp/cnf.json" "$dry"; then rc=1
  elif (( ! dry )) && jq -e '.workspaces | any(.[]; .) | not' "$tmp/cnf.json" >/dev/null; then
    do_log "INFO discussion-over-limit: off in the cnf for every workspace: nothing done"
  elif (( dry )); then spl_over_limit_run "$tmp" 1 || rc=1
  else ( flock -n 9 || { do_log "INFO discussion-over-limit: another run holds the lock - skipped"; exit 0; }
    spl_over_limit_run "$tmp" 0 ) 9>"$LEASE_DIR/discussion-over-limit.lock" || rc=1; fi
  rm -rf "$tmp"
  return $rc
}

# spl_over_limit_cnf <out> <dry>: the checked cnf row as JSON; a live run
# keeps only the workspaces that are on.
spl_over_limit_cnf() {
  local cnf="${OVER_LIMIT_CNF:-}" oa
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  [[ -n "$cnf" ]] || cnf="$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml"
  yq -o=json '.env.box.discussion_over_limit' "$cnf" 2>/dev/null | jq -e --argjson dry "$2" '
    select((.limit | type) == "number" and .limit >= 1 and .limit == (.limit | floor)
      and (.workspaces | type) == "object" and (.workspaces | length) > 0
      and all(.workspaces | to_entries[]; (.key | test("^[A-Za-z0-9_-]+$")) and (.value | type) == "boolean")
      and ((.excluded // []) | type) == "array"
      and all((.excluded // [])[]; test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")))
    | if $dry == 1 then . else .workspaces |= with_entries(select(.value)) end
    | if (.workspaces | length) == 0 then .workspaces = {"-": false} else . end' >"$1" ||
    { do_log "FATAL cnf env.box.discussion_over_limit in $cnf: needs limit (whole number), workspaces (id: true|false) and excluded (full uuids)"; return 1; }
}

# spl_over_limit_run <tmp> <dry>: read, judge, then send one and record.
spl_over_limit_run() {
  local tmp="$1" dry="$2" py="$PROJ_PATH/src/bash/scripts/discussion-over-limit.py"
  local state="$LEASE_DIR/discussion-over-limit-$ENV.state" ledger="$LEASE_DIR/discussion-over-limit-$ENV.started.tsv"
  spl_over_limit_read "$tmp" || return 1
  python3 "$py" pick "$tmp/cnf.json" "$tmp/rows" "$state" "$ledger" "$tmp" || return 1
  spl_over_limit_evidence "$tmp" || return 1
  python3 "$py" start "$tmp/evidence" "$tmp" || return 1
  if [[ -s "$tmp/start.json" ]]; then
    spl_over_limit_text "$tmp" || return 1
    if (( dry )); then echo "TASK (not sent):"; cat "$tmp/task.md"; fi
  fi
  if (( dry )); then do_log "OK discussion-over-limit: report only, nothing written or sent"; return 0; fi
  # writable before any send: a start that cannot be recorded would be sent again
  cp "$tmp/state.new" "$state.tmp" && touch "$ledger" || { do_log "FATAL cannot write $state: nothing was sent"; rm -f "$state.tmp"; return 1; }
  if [[ -s "$tmp/start.json" ]]; then
    spl_over_limit_send "$tmp" "$ledger" || { rm -f "$state.tmp"; return 1; }
  fi
  mv -f "$state.tmp" "$state" || return 1
  do_log "OK discussion-over-limit: state recorded"
}

# spl_over_limit_text <tmp>: the task of start.json into task.md.
spl_over_limit_text() {
  local oa; oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  node "$PROJ_PATH/src/bash/scripts/discussion-over-limit-task.mjs" "$1/start.json" \
    "$(dirname "$PROJ_PATH")/$oa-wui/src/utils/msg-ai-actions.mjs" >"$1/task.md" && [[ -s "$1/task.md" ]] ||
    { do_log "FATAL the task text could not be written: nothing starts"; return 1; }
}

# spl_over_limit_send <tmp> <ledger>: the ledger row first, so a run killed
# after the send never sends it twice; taken out again when nothing was sent.
spl_over_limit_send() {
  local ws topic kind send="${SWEEP_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" holder rc=0
  IFS=$'\t' read -r ws topic kind < <(jq -r '[.ws, .topic, .kind] | @tsv' "$1/start.json")
  holder="$(spl_sweep_holder)"
  cp "$2" "$1/ledger.old" && printf '%s\t%s\t%s\t%s\n' "$ws" "$topic" "$(date -u +%FT%TZ)" "$kind" >>"$2" ||
    { do_log "FATAL cannot write $2: nothing was sent"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$SWEEP_FROM" --to "$holder" --kind task \
    --task "dispatch-${topic:0:8}" --body-file "$1/task.md" >"$1/send.out" 2>&1 9>&- || rc=$?
  # 5, 6 and 7: in the inbox, only the pane was not rung
  case "$rc" in
    0|5|6|7) echo "SENT $holder: $kind $ws $topic" ;;
    *) cat "$1/ledger.old" >"$2"
      do_log "WARN discussion-over-limit: the task to $holder was not sent (exit $rc): $(tail -1 "$1/send.out")"; return 1 ;;
  esac
}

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
# "started on another box" reads the hub's copy of the task this action sent
# (spec 058 section 7), so a lease that moved starts no second one.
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
