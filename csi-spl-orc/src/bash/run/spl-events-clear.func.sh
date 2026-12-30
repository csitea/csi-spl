#!/bin/bash
#------------------------------------------------------------------------------
# @description Remove the entries of ONE fixed event type from the event log
# @description of /monitoring/events (spec 162 section 11, SPL-10207), up to
# @description the time its fix went live. The type is named exactly: table,
# @description level, kind, and the fingerprint (an error group of
# @description system_events) or the code (human_events). No pattern, no "all".
# @description An entry after FIXED_AT means the fix did not work: it stays and
# @description a WARN line says so. The rows go to a backup file first (mode
# @description 0600, $SPL_STATE_DIR/events-clear); do_spl_events_clear_undo
# @description puts them back. Prints counts and times, never an entry's text.
# @description DRY_RUN=1 (default) changes nothing. DRY_RUN=0 is refused
# @description unless ISSUE_REF is done on the hub that holds the issues.
# @param ENV (required) - dev or prd
# @param EVENT_TABLE (required) - human_events (Mine), workspace_events or system_events
# @param EVENT_LEVEL (required) - info, warn or error; human_events holds error only
# @param EVENT_KIND (required) - the kind, e.g. error.http_server; error for human_events
# @param EVENT_CODE (optional) - the group's 16 hex fingerprint or the row's code; needed for an error.* kind of system_events and for human_events
# @param ISSUE_REF (required) - the issue of the fix, e.g. SPL-123
# @param FIXED_AT (required) - when the fix went live in ENV, UTC, e.g. 2026-12-30T15:00:00Z
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=dev EVENT_TABLE=system_events EVENT_LEVEL=error EVENT_KIND=error.log EVENT_CODE=0123456789abcdef ISSUE_REF=SPL-123 FIXED_AT=2026-12-30T15:00:00Z ./run -a do_spl_events_clear
#------------------------------------------------------------------------------
do_spl_events_clear() {
  do_require_bin yq psql jq || return 1
  spl_require_cloud_env && _spl_events_clear_check || return 1
  local dry=1 st
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if (( ! dry )); then
    st="$(_spl_events_clear_issue_status)"
    [[ "$st" == "done" ]] || { do_log "FATAL $ISSUE_REF is '${st:-not read}', not done: nothing is removed before the fix is done"; return 1; }
  fi
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_EV_DRY="$dry" spl_via_proxy _spl_events_clear_run
}

# The type, the issue key and the time, each refused unless it is exact.
_spl_events_clear_check() {
  local t="${EVENT_TABLE:-}" l="${EVENT_LEVEL:-}" k="${EVENT_KIND:-}" c="${EVENT_CODE:-}" at="${FIXED_AT:-}"
  [[ "$l" =~ ^(info|warn|error)$ ]] || { do_log "FATAL EVENT_LEVEL must be info, warn or error, got: '$l'"; return 1; }
  case "$t" in
    human_events)
      [[ "$k" == error && "$l" == error ]] || { do_log "FATAL human_events holds kind error, level error only, got: '$k', '$l'"; return 1; }
      [[ -n "$c" ]] || { do_log "FATAL EVENT_CODE must name the code: without it every person's errors would match"; return 1; } ;;
    workspace_events | system_events)
      [[ "$k" =~ ^[a-z]+(\.[a-z_]+)+$ ]] || { do_log "FATAL EVENT_KIND must be one full kind, e.g. error.log, got: '$k'"; return 1; }
      if [[ "$t" == system_events && "$k" == error.* ]]; then
        [[ "$c" =~ ^[0-9a-f]{16}$ ]] || { do_log "FATAL EVENT_CODE must be the group's 16 hex fingerprint for $k, got: '$c'"; return 1; }
      else
        [[ -z "$c" ]] || { do_log "FATAL $t has no code or fingerprint for $k: leave EVENT_CODE out"; return 1; }
      fi ;;
    *) do_log "FATAL EVENT_TABLE must be human_events, workspace_events or system_events, got: '$t'"; return 1 ;;
  esac
  [[ "${ISSUE_REF:-}" =~ ^[A-Z][A-Z0-9]{0,9}-[1-9][0-9]{0,9}$ ]] || { do_log "FATAL ISSUE_REF must look like SPL-123, got: '${ISSUE_REF:-}'"; return 1; }
  [[ "$at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && date -u -d "$at" >/dev/null 2>&1 ||
    { do_log "FATAL FIXED_AT must be a UTC time like 2026-12-30T15:00:00Z, got: '$at'"; return 1; }
  [[ ! "$at" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || { do_log "FATAL FIXED_AT $at is in the future"; return 1; }
}

# The issue's status, read on the lease's hub whatever ENV the events are on
# (the issues live there); empty when it was not read. Run in a subshell.
_spl_events_clear_issue_status() {
  export ENV="" TENANT_ID="" SPL_STATE_DIR="" SPL_DESK_ISSUE_READY=""
  do_spl_issue_status 2>/dev/null | awk -F'\t' -v k="$ISSUE_REF" '$1 == "issue-status" && $2 == k { print $3 }'
}

# One clear.sql transaction, its counts printed.
_spl_events_clear_run() {
  local out n later span t0 t1 file=/dev/null dir="$SPL_STATE_DIR/events-clear" what line
  what="$ENV/$EVENT_TABLE level=$EVENT_LEVEL kind=$EVENT_KIND${EVENT_CODE:+ code=$EVENT_CODE}"
  if (( ! SPL_EV_DRY )); then
    mkdir -p "$dir" && chmod 700 "$dir" && file="$(mktemp "$dir/$ENV-$EVENT_TABLE-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX.undo.tsv")" ||
      { do_log "FATAL cannot make a backup file in $dir"; return 1; }
  fi
  out="$(spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v env="$ENV" -v tbl="$EVENT_TABLE" \
    -v level="$EVENT_LEVEL" -v kind="$EVENT_KIND" -v code="${EVENT_CODE:-}" -v fixed_at="$FIXED_AT" -v issue="$ISSUE_REF" \
    -v dry="$SPL_EV_DRY" -v journal="$file" -f "$PROJ_PATH/src/sql/events-clear/clear.sql" </dev/null)" ||
    { do_log "FATAL the clear of $what ended in an error; run it again as a dry run to see what is there. Backup kept: $file"; return 1; }
  IFS='|' read -r _ n later span t0 t1 < <(grep '^N|' <<<"$out")
  do_log "INFO $what: $n up to the fix ($FIXED_AT, $ISSUE_REF), first $t0, last $t1"
  (( later == 0 )) || do_log "WARN $later later than the fix: $ISSUE_REF did not stop it. They stay, $span of them a group that began before the fix and keeps its whole count"
  sed -n 's/^ALSO|\(.*\)|\(.*\)/INFO the same kind and level is also in \1: \2, not touched/p' <<<"$out" | while read -r line; do do_log "$line"; done
  if (( SPL_EV_DRY )); then do_log "OK DRY_RUN changed nothing in $ENV. Re-run with DRY_RUN=0."; return 0; fi
  if (( n == 0 )); then rm -f "$file"; do_log "OK nothing to remove in $ENV"; return 0; fi
  grep -qx COMMITTED <<<"$out" ||
    { rm -f "$file"; do_log "FATAL $(grep -E '^(WROTE|DELETE)\|' <<<"$out" | tr '\n' ' ')do not match $n: rolled back, nothing changed"; return 1; }
  do_log "OK removed $n in $ENV; backup $file; undo: ENV=$ENV JOURNAL=$file DRY_RUN=0 ./run -a do_spl_events_clear_undo"
}
