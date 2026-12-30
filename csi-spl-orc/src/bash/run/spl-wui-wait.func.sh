#!/bin/bash
#------------------------------------------------------------------------------
# @description Judge a web UI release by the time people waited (spec 066
# @description section 14, SPL-9763): its p75 of load_messages (first, repeat
# @description and all visits), switch_view, send_ack and type_next_paint
# @description against the release before, phone and desktop apart, n beside
# @description each number. Reads wui_perf_samples and estate_deploys through
# @description do_spl_db_query (READ ONLY); samples of automated browsers are
# @description left out. Under the minimum n of cnf/wui-wait/limits.json it
# @description says "too few visits to judge"; a second table then takes
# @description neighbouring releases together until both sides have enough.
# @description A slowdown, a size over its ceiling or a sudden growth of the
# @description package is ONE #alerts note until it is over. It never stops or
# @description rolls back a deploy. Dry run unless DRY_RUN=0: the dry run
# @description prints the note and keeps no state.
# @param ENV (required) - dev or prd
# @param WAIT_CMD (optional) - compare (default) or propose (the limits, from the spread of the data)
# @param WAIT_RELEASE (optional) - the version to judge, default the newest
# @param WAIT_DAYS (optional) - 1..20 days of samples, default 14 (a version number comes back after some 25)
# @param WAIT_LIMITS (optional) - the limits file, default cnf/wui-wait/limits.json
# @param WAIT_STATE (optional) - what was told already, default <state>/wui-wait/told.json
# @param WAIT_INPUT (optional) - a saved wui-wait document, read instead of the hub's database
# @param WAIT_ALERT_CMD (optional, tests) - replaces the #alerts note: the text on stdin
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_wui_wait
# @example ENV=prd WAIT_CMD=propose ./run -a do_spl_wui_wait
#------------------------------------------------------------------------------
do_spl_wui_wait() {
  do_require_bin python3 yq || return 1
  do_spl_cloud_cnf || return 1
  local cmd="${WAIT_CMD:-compare}" days="${WAIT_DAYS:-14}" dry="${DRY_RUN:-1}" rc=0 dir
  [[ "$cmd" == compare || "$cmd" == propose ]] || { do_log "FATAL WAIT_CMD must be compare or propose, got: '$cmd'"; return 1; }
  [[ "$days" =~ ^[0-9]{1,2}$ ]] && ((10#$days >= 1 && 10#$days <= 20)) || { do_log "FATAL WAIT_DAYS must be 1..20, got: '$days'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  dir="$(mktemp -d)" || return 1
  _spl_wui_wait_run "$dir" "$cmd" "$((10#$days))" "$dry" || rc=$?
  rm -rf "$dir"
  return "$rc"
}

_spl_wui_wait_run() {
  local dir="$1" cmd="$2" days="$3" dry="$4" py="$PROJ_PATH/src/bash/scripts/wui-wait.py" in="${WAIT_INPUT:-}"
  local state="${WAIT_STATE:-$SPL_STATE_DIR/wui-wait/told.json}"
  if [[ -z "$in" ]]; then
    in="$dir/in"
    SQL="$(_spl_wui_wait_sql "$days")" do_spl_db_query >"$in" 2>&1 || { do_log "FATAL cannot read the $ENV samples: $(tail -c 600 "$in")"; return 1; }
  fi
  if [[ "$cmd" == propose ]]; then
    python3 "$py" propose --input "$in" --source "$ENV wui_perf_samples, $days days to $(date -u +%FT%H:%MZ), automated browsers left out"
    return
  fi
  python3 "$py" compare --input "$in" --limits "${WAIT_LIMITS:-$PROJ_PATH/cnf/wui-wait/limits.json}" --release "${WAIT_RELEASE:-}" \
    --budgets "$APP_PATH/$SPL_ORG_APP-doc/specs/027-spool-performance/contracts/perf-budgets.json" \
    --alerts "$dir/alerts" --state "$state" --state-out "$dir/state" || return 1
  if [[ -s "$dir/alerts" ]]; then
    sed -i "1i **$ENV web UI: a release needs a look** (nothing was stopped or rolled back)\n" "$dir/alerts"
    if [[ "$dry" == 1 ]]; then do_log "OK DRY_RUN would post in #alerts:"; cat "$dir/alerts"; return 0; fi
    if [[ -n "${WAIT_ALERT_CMD:-}" ]]; then bash -c "$WAIT_ALERT_CMD" <"$dir/alerts"; else DESK_ALERT_KIND=wui-slower do_spl_alerts_note <"$dir/alerts"; fi ||
      { do_log "FATAL the #alerts note failed: nothing is marked as told, the next run tries again"; return 1; }
  fi
  [[ "$dry" == 1 ]] && return 0
  mkdir -p "$(dirname "$state")" && mv "$dir/state" "$state"
}

# One statement, one line of JSON (jsonb prints no newline). auto is NULL on
# the rows from before rdb 0440: nobody knows for a desktop; no automated
# phone was seen in the request log (spec 066 section 13.3).
_spl_wui_wait_sql() {
  cat <<SQL
SELECT jsonb_build_object('kind', 'wui-wait', 'days', $1,
 'releases', (SELECT coalesce(jsonb_agg(jsonb_build_array(version, extract(epoch FROM deployed_at), package_files, package_kb, first_gzip_kb, home_gzip_kb)), '[]')
   FROM estate_deploys WHERE env = '$ENV' AND component = 'wui' AND status = 'success' AND deployed_at > now() - interval '$1 days'),
 'samples', (SELECT coalesce(jsonb_agg(jsonb_build_array(extract(epoch FROM at)::bigint, session_id, metric, value_ms, device, visit, build)), '[]')
   FROM wui_perf_samples WHERE at > now() - interval '$1 days' AND outcome = 'ok'
    AND metric IN ('load_messages', 'switch_view', 'send_ack', 'type_next_paint')
    AND (auto IS FALSE OR (auto IS NULL AND device = 'phone'))))::text
SQL
}
