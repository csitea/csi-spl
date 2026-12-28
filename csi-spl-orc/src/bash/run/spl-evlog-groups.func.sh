#!/bin/bash
#------------------------------------------------------------------------------
# @description The bug lane's read of the backend error groups (spec 162
# @description 10.7, row T8, SPL-6768): GET /v1/operator/events?kind=error.
# @description as the env's project service account, every page, and one line
# @description per group that needs a bug issue: `new` (no issue_key) or
# @description `growing` (n > 2 * issue_n and n - issue_n >= 10, or its issue
# @description is done and the group fired after the issue closed). A linked,
# @description quiet group prints nothing. Each line, tab-separated:
# @description evlog-group, new|growing, fingerprint, kind, n, first_at, at
# @description (last seen), issue_key, message. Then one summary line
# @description `evlog-groups env=<env> open=<n> unissued_7d=<n> new=<n>
# @description growing=<n>` (10.8 M1: open = seen in 7 days, issue not done;
# @description unissued_7d = no issue, first seen over 7 days ago). The done
# @description rule reads each linked issue through the lease's seated desk
# @description (`spool issue get`) on the lease's hub and tenant (LEASE_ENV,
# @description LEASE_TENANT), whatever ENV the groups come from: the issues
# @description live there; with no desk it warns and skips that rule only. A read: it writes nothing, so there is no DRY_RUN.
# @param ENV (required) - dev or prd, the hub read
# @param EVLOG_KIND (optional) - the kind prefix, default error. (M4: error.cloudrun_)
# @param EVLOG_SINCE (optional) - only groups first seen at or after this UTC time, e.g. 2026-11-28T10:00:00Z (M3)
# @param EVLOG_ISSUE_CHECK (optional) - 1 (default): read linked issues for the done rule; 0: skip it
# @param GCP_ACCOUNT (optional) - pinned via do_gcp_pin_account
# @example ENV=prd ./run -a do_spl_evlog_groups
# @example ENV=dev EVLOG_SINCE=2026-11-28T10:00:00Z EVLOG_ISSUE_CHECK=0 ./run -a do_spl_evlog_groups
#------------------------------------------------------------------------------
do_spl_evlog_groups() {
  do_require_bin jq yq curl gcloud || return 1
  spl_require_cloud_env || return 1
  local kind="${EVLOG_KIND:-error.}" since="${EVLOG_SINCE:-}" chk="${EVLOG_ISSUE_CHECK:-1}"
  [[ "$kind" =~ ^error\.[a-z._]{0,41}$ ]] || { do_log "FATAL EVLOG_KIND must start with error. (lowercase, dots, underscores), got: '$kind'"; return 1; }
  [[ -z "$since" || "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] ||
    { do_log "FATAL EVLOG_SINCE must be a UTC time like 2026-11-28T10:00:00Z, got: '$since'"; return 1; }
  [[ "$chk" == 0 || "$chk" == 1 ]] || { do_log "FATAL EVLOG_ISSUE_CHECK must be 0 or 1, got: '$chk'"; return 1; }
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  local groups done_at
  groups="$(_spl_evlog_groups_fetch "$kind")" || return 1
  done_at="$(_spl_evlog_groups_done_at "$groups" "$chk")" || return 1
  TZ=UTC jq -nr --argjson g "$groups" --argjson d "$done_at" --arg since "$since" --arg env "$ENV" '
    def t: if . == null or . == "" then 0 else sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 end; # TZ=UTC jq
    def growing($d): .issue_key != "" and ((.n > 2 * .issue_n and .n - .issue_n >= 10)
      or (($d[.issue_key] // "") as $c | $c != "" and (.at | t) > ($c | t)));
    (now - 7 * 86400) as $wk
    | [$g[] | select($since == "" or (.first_at | t) >= ($since | t))] as $all
    | [$all[] | if .issue_key == "" then . + {state: "new"} elif growing($d) then . + {state: "growing"} else empty end] as $out
    | ($out[] | ["evlog-group", .state, .fingerprint, .kind, .n, .first_at, .at, .issue_key, .message] | @tsv),
      "evlog-groups env=\($env) open=\([$all[] | select((.at | t) >= $wk and (($d[.issue_key] // "") == "" or growing($d)))] | length)"
      + " unissued_7d=\([$all[] | select(.issue_key == "" and (.first_at | t) < $wk)] | length)"
      + " new=\([$out[] | select(.state == "new")] | length) growing=\([$out[] | select(.state == "growing")] | length)"'
}

# _spl_evlog_groups_fetch <kind prefix>: every error group the hub's System log
# holds under that prefix, as one JSON array, following next_before to the end.
_spl_evlog_groups_fetch() {
  local kind="$1" before=0 all='[]' q
  while :; do
    q="/v1/operator/events?kind=$kind&limit=200"
    (( before > 0 )) && q+="&before=$before"
    spl_hub_operator_call GET "$q" || return 1
    [[ "$SPL_HUB_OP_STATUS" == 200 ]] ||
      { do_log "FATAL GET $q answered HTTP $SPL_HUB_OP_STATUS: $(jq -r '.message // .error // empty' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)" >&2; return 1; }
    all="$(jq -c --argjson a "$all" '$a + [.events[] | select((.fingerprint // "") != "")]' <<<"$SPL_HUB_OP_BODY")" || return 1
    before="$(jq -r '.next_before // 0' <<<"$SPL_HUB_OP_BODY")"
    [[ "$before" =~ ^[0-9]+$ ]] && (( before > 0 )) || break
  done
  printf '%s\n' "$all"
}

# _spl_evlog_groups_done_at <groups json> <check 0|1>: {"SPL-n": "<completed_at>"}
# for each linked issue that is done; {} when the check is off or no desk.
# Run in a subshell ($(...)): it re-points ENV, TENANT_ID and the desk state at
# the lease, so ENV=dev groups still read their issues on the lease's hub.
_spl_evlog_groups_done_at() {
  local out='{}' key raw st at
  local -a keys
  [[ "$2" == 1 ]] || { printf '{}\n'; return 0; }
  mapfile -t keys < <(jq -r '[.[].issue_key | select(. != "")] | unique[]' <<<"$1")
  (( ${#keys[@]} )) || { printf '{}\n'; return 0; }
  export ENV="" TENANT_ID="" SPL_STATE_DIR="" SPL_DESK_ISSUE_READY=""
  if ! spl_lane_issue_desk "${SPOOL_ROOT:-/var/spool-hub}" 0 >&2; then
    do_log "WARN no seated desk to read the ${#keys[@]} linked issue(s): the done-issue rule is skipped (EVLOG_ISSUE_CHECK=0 silences this)" >&2
    printf '{}\n'; return 0
  fi
  for key in "${keys[@]}"; do
    if ! raw="$(spl_desk_issue_run get --ref "$key" 2>/dev/null | tail -n 1)"; then
      do_log "WARN $key was not read: its group gets no done-issue check" >&2; continue
    fi
    st="$(jq -r '.result.issue.status // ""' <<<"$raw" 2>/dev/null)"
    at="$(jq -r '.result.issue.completed_at // ""' <<<"$raw" 2>/dev/null)"
    [[ "$st" == "done" && -n "$at" ]] && out="$(jq -c --arg k "$key" --arg v "$at" '. + {($k): $v}' <<<"$out")"
  done
  printf '%s\n' "$out"
}
