#!/bin/bash
#------------------------------------------------------------------------------
# @description Link a backend error group to its bug issue (spec 162 10.7,
# @description row T8, SPL-6768): POST /v1/operator/events/link
# @description {"fingerprint": FP, "issue_key": ISSUE_KEY} as the env's project
# @description service account. The hub sets the group's issue_key and
# @description issue_n = n (the count when the issue was filed), so
# @description do_spl_evlog_groups lists it again only once it grows. The
# @description issue holds the other half, its body line `evlog-fp: <FP>`.
# @description DRY_RUN=1 (default): check the input, print the body, call nothing.
# @param ENV (required) - dev or prd, the hub that holds the group
# @param FP (required) - the group's fingerprint, 16 lowercase hex
# @param ISSUE_KEY (required) - the bug issue, e.g. SPL-123
# @param DRY_RUN (optional) - 1 (default) or 0
# @param GCP_ACCOUNT (optional) - pinned via do_gcp_pin_account
# @example ENV=prd FP=0123456789abcdef ISSUE_KEY=SPL-123 ./run -a do_spl_evlog_link
# @example ENV=prd FP=0123456789abcdef ISSUE_KEY=SPL-123 DRY_RUN=0 ./run -a do_spl_evlog_link
#------------------------------------------------------------------------------
do_spl_evlog_link() {
  do_require_bin jq || return 1
  spl_require_cloud_env || return 1
  local fp="${FP:-}" key="${ISSUE_KEY:-}" body dry=1
  [[ "$fp" =~ ^[0-9a-f]{16}$ ]] || { do_log "FATAL FP must be a group fingerprint, 16 lowercase hex, got: '$fp'"; return 1; }
  [[ "$key" =~ ^SPL-[1-9][0-9]{0,9}$ ]] || { do_log "FATAL ISSUE_KEY must look like SPL-123, got: '$key'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  body="$(jq -cn --arg fp "$fp" --arg k "$key" '{fingerprint: $fp, issue_key: $k}')" || return 1
  if (( dry )); then
    printf '%s\n' "$body"
    do_log "OK DRY_RUN would link group $fp to $key on the $ENV hub; wrote nothing. Re-run with DRY_RUN=0."
    return 0
  fi
  do_require_bin yq curl gcloud || return 1
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_hub_operator_call POST /v1/operator/events/link "$body" || return 1
  case "$SPL_HUB_OP_STATUS" in
    200) ;;
    404) do_log "FATAL the $ENV hub has no error group $fp (404): nothing linked"; return 1 ;;
    *) do_log "FATAL POST /v1/operator/events/link answered HTTP $SPL_HUB_OP_STATUS: $(jq -r '.message // .error // empty' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"; return 1 ;;
  esac
  jq -c '{fingerprint, kind, n, issue_key, issue_n}' <<<"$SPL_HUB_OP_BODY"
  do_log "OK group $fp is linked to $(jq -r '.issue_key' <<<"$SPL_HUB_OP_BODY") at n=$(jq -r '.issue_n' <<<"$SPL_HUB_OP_BODY") on $SPL_HUB_URL ($ENV)"
}
