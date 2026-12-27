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
  local tmp="$1" dry="$2" f py="$PROJ_PATH/src/bash/scripts/discussion-over-limit.py"
  local state="$LEASE_DIR/discussion-over-limit-$ENV.state" ledger="$LEASE_DIR/discussion-over-limit-$ENV.started.tsv"
  if (( ! dry )); then for f in "$LEASE_DIR/discussion-over-limit-$ENV.send."*; do [[ ! -f "$f" ]] || spl_over_limit_finish "$f"; done; fi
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
# after the send never sends it twice; taken out again when the hub refused.
spl_over_limit_send() {
  local ws topic kind f
  IFS=$'\t' read -r ws topic kind < <(jq -r '[.ws, .topic, .kind] | @tsv' "$1/start.json")
  f="$LEASE_DIR/discussion-over-limit-$ENV.send.${topic:0:8}.$(</proc/sys/kernel/random/uuid)"
  cp "$2" "$1/ledger.old" && printf '%s\t%s\t%s\t%s\n' "$ws" "$topic" "$(date -u +%FT%TZ)" "$kind" >>"$2" &&
    cp "$1/task.md" "$f" || { do_log "FATAL cannot write $2 or $f: nothing was sent"; rm -f "$f"; return 1; }
  echo "START $kind $ws $topic"
  spl_over_limit_finish "$f" && return 0
  (( $? == 1 )) && return 0
  cat "$1/ledger.old" >"$2"; rm -f "$f"; return 1
}

# spl_over_limit_finish <file>: one task, <...>.send.<topic8>.<msg id>: first
# the hub's record of it, WAITED for (spool-send.sh copies a same-box message to
# the hub detached and drops the result, and --to-this-box never leaves the
# box), then the holder's inbox and pane. The file goes last: a run that died
# in between is finished by the next one; the hub keeps one row per msg id.
# 0 delivered; 1 on the hub, not in the inbox yet; 2 not on the hub, not sent.
# A record the desk answers `pending` for is signed and queued there: exit 0.
spl_over_limit_finish() {
  local dir="$PROJ_PATH/src/bash/features/spawn-agents/scripts" id="${1##*.}" task="${1%.*}" holder rc=0
  local -a msg; task="dispatch-${task##*.}"; holder="$(spl_sweep_holder)"
  msg=(--from "$SWEEP_FROM" --to "$holder" --kind task --task "$task"); export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  bash "$dir/spool-record-forward.sh" "${msg[@]}" --msg-id "$id" --body "$(<"$1")" >/dev/null 2>&1 9>&- ||
    { do_log "WARN discussion-over-limit: the hub did not take the task to $holder (exit $?), not sent: $SPOOL_ROOT/.record/forward.log"; return 2; }
  SPOOL_RECORD_CMD=true bash "${SWEEP_SEND:-$dir/spool-send.sh}" "${msg[@]}" --body-file "$1" >/dev/null 2>&1 9>&- || rc=$?
  # 5, 6 and 7: in the inbox, only the pane was not rung
  case "$rc" in
    0|5|6|7) rm -f "$1"; echo "SENT $holder: $task" ;;
    *) do_log "WARN discussion-over-limit: $task is on the hub but did not reach $holder (exit $rc); the next run sends it"; return 1 ;;
  esac
}
