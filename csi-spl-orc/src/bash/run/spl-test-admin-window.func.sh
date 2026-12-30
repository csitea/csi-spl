#!/bin/bash
#------------------------------------------------------------------------------
# @description SPL-9978: open or close the Test Admin account of the env, the
# @description workspace admin workflows 23 and 24 sign in as (cnf env.box
# @description join_check_human in join_check_tenant). Its resting state is
# @description closed: access_until in the past (do_spl_hub_member_access_until).
# @description   open   access ends 19 min from now, so a killed test leaves it
# @description          closed within 20 min, 1 min kept for the clocks
# @description   close  access ended 1 min ago; fails unless the hub says ended
# @description Before the write it reads the sign-in emails of that id on the hub and
# @description refuses when cnf join_check_email is not one of them (SPL-10062). A
# @description failed read refuses open; close goes on with a WARN, for a close that
# @description does not run leaves the account open. Prints no email.
# @description Runs as the env's project service account. In CI the key JSON comes
# @description on stdin, never in the environment (every child of ./run would
# @description inherit it), and is in a 0600 temp file for the call only.
# @param ENV (required) - dev or prd
# @param TEST_ADMIN_WINDOW (required) - open or close
# @param TEST_ADMIN_KEY_STDIN (optional) - 1: read the project key JSON from stdin; default the box's key file
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TEST_ADMIN_WINDOW=close DRY_RUN=0 ./run -a do_spl_test_admin_window
#------------------------------------------------------------------------------
do_spl_test_admin_window() {
  local at human tenant want key=""
  case "${TEST_ADMIN_WINDOW:-}" in
    open) at='+19 minutes' ;;
    close) at='-1 minute' ;;
    *) do_log "FATAL TEST_ADMIN_WINDOW must be open or close, got: '${TEST_ADMIN_WINDOW:-}'"; return 1 ;;
  esac
  if [[ "${TEST_ADMIN_KEY_STDIN:-0}" == 1 ]]; then
    IFS= read -r -d '' key || true
    [[ -n "$key" ]] || { do_log "FATAL TEST_ADMIN_KEY_STDIN=1 but stdin holds no key (is the secret GCP_KEY_CSI_SPL_${ENV^^} set?)"; return 1; }
  fi
  do_require_bin yq jq || return 1
  do_spl_cloud_cnf || return 1
  human="$(yq -r '.env.box.join_check_human // ""' "$SPL_CNF")"
  tenant="$(yq -r '.env.box.join_check_tenant // ""' "$SPL_CNF")"
  want="$(yq -r '.env.box.join_check_email // ""' "$SPL_CNF")"
  [[ -n "$human" && -n "$tenant" && -n "$want" ]] || { do_log "FATAL cnf env.box.join_check_human / join_check_tenant / join_check_email is not set for $ENV"; return 1; }
  # a subshell: the key file goes with it, whatever ends the run
  ( if [[ -n "$key" ]]; then
      GCP_SA_KEY_FILE="$(umask 077 && mktemp)" || exit 1
      # shellcheck disable=SC2064 # the path now, not at exit
      trap "rm -f '$GCP_SA_KEY_FILE'" EXIT
      printf '%s' "$key" >"$GCP_SA_KEY_FILE"
      export GCP_SA_KEY_FILE
    fi
    unset MEMBER_EMAIL
    export TENANT_ID="$tenant" HUMAN_ID="$human" ORDERED_BY=HUM-10 ORDERED_VIA="SPL-9978 test window"
    ACCESS_UNTIL="$(date -u -d "$at" +%Y-%m-%dT%H:%M:%SZ)"; export ACCESS_UNTIL
    [[ "${DRY_RUN:-1}" != 0 ]] || _spl_test_admin_is_ours || exit 1
    do_spl_hub_member_access_until || exit 1
    [[ "$TEST_ADMIN_WINDOW" == open || "${DRY_RUN:-1}" != 0 ]] ||
      jq -e '.access_ended == true' <<<"$SPL_HUB_OP_BODY" >/dev/null ||
      { do_log "FATAL the hub does not say the access of $human in $tenant has ended"; exit 1; } )
}

# _spl_test_admin_is_ours: 0 when the caller's $human has the caller's $want as
# an ACTIVE sign-in email on the hub (one human at most has it), 1 when not. No
# readable answer: 1 for open, 0 with a WARN for close.
_spl_test_admin_is_ours() {
  local ours=""
  if spl_hub_operator_url && do_gcp_pin_account "$SPL_CNF" && do_gcp_require_live_account "$GCP_ACCOUNT" &&
    spl_hub_operator_call GET "/v1/operator/humans/$human/emails" && [[ "$SPL_HUB_OP_STATUS" == 200 ]]; then
    ours="$(jq -r --arg h "$human" --arg w "${want,,}" 'if .human_id == $h and (.emails | type) == "array"
      then any(.emails[]; .state == "active" and (.email | ascii_downcase) == $w) else empty end' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"
  fi
  case "$ours:$TEST_ADMIN_WINDOW" in
    true:*) return 0 ;;
    false:*) do_log "FATAL $human in $ENV is not the account of cnf env.box.join_check_email: check join_check_human. Nothing changed."; return 1 ;;
    *:close) do_log "WARN could not read whose account $human is; closing it all the same"; return 0 ;;
    *) do_log "FATAL could not read whose account $human is on the hub: not opened"; return 1 ;;
  esac
}
