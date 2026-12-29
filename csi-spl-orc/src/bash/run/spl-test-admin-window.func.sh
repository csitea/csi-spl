#!/bin/bash
#------------------------------------------------------------------------------
# @description SPL-9978: open or close the Test Admin account of the env, the
# @description workspace admin workflows 23 and 24 sign in as (cnf env.box
# @description join_check_human in join_check_tenant). Its resting state is
# @description closed: access_until in the past (do_spl_hub_member_access_until).
# @description   open   access ends 19 min from now, so a killed test leaves it
# @description          closed within 20 min, 1 min kept for the clocks
# @description   close  access ended 1 min ago; fails unless the hub says ended
# @description Runs as the env's project service account. In CI the key comes in
# @description TEST_ADMIN_SA_KEY (the JSON): it goes into a 0600 temp file,
# @description removed on exit, and leaves the environment first.
# @param ENV (required) - dev or prd
# @param TEST_ADMIN_WINDOW (required) - open or close
# @param TEST_ADMIN_SA_KEY (optional) - the project key JSON; default the box's key file
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TEST_ADMIN_WINDOW=close DRY_RUN=0 ./run -a do_spl_test_admin_window
#------------------------------------------------------------------------------
do_spl_test_admin_window() {
  local at human tenant
  case "${TEST_ADMIN_WINDOW:-}" in
    open) at='+19 minutes' ;;
    close) at='-1 minute' ;;
    *) do_log "FATAL TEST_ADMIN_WINDOW must be open or close, got: '${TEST_ADMIN_WINDOW:-}'"; return 1 ;;
  esac
  do_require_bin yq jq || return 1
  do_spl_cloud_cnf || return 1
  human="$(yq -r '.env.box.join_check_human // ""' "$SPL_CNF")"
  tenant="$(yq -r '.env.box.join_check_tenant // ""' "$SPL_CNF")"
  [[ -n "$human" && -n "$tenant" ]] || { do_log "FATAL cnf env.box.join_check_human / join_check_tenant is not set for $ENV"; return 1; }
  # a subshell: the key file goes with it, whatever ends the run
  ( if [[ -n "${TEST_ADMIN_SA_KEY:-}" ]]; then
      GCP_SA_KEY_FILE="$(umask 077 && mktemp)" || exit 1
      # shellcheck disable=SC2064 # the path now, not at exit
      trap "rm -f '$GCP_SA_KEY_FILE'" EXIT
      printf '%s' "$TEST_ADMIN_SA_KEY" >"$GCP_SA_KEY_FILE"
      export GCP_SA_KEY_FILE
    fi
    unset TEST_ADMIN_SA_KEY MEMBER_EMAIL
    export TENANT_ID="$tenant" HUMAN_ID="$human" ORDERED_BY=HUM-10 ORDERED_VIA="SPL-9978 test window"
    ACCESS_UNTIL="$(date -u -d "$at" +%Y-%m-%dT%H:%M:%SZ)"; export ACCESS_UNTIL
    do_spl_hub_member_access_until || exit 1
    [[ "$TEST_ADMIN_WINDOW" == open || "${DRY_RUN:-1}" != 0 ]] ||
      jq -e '.access_ended == true' <<<"$SPL_HUB_OP_BODY" >/dev/null ||
      { do_log "FATAL the hub does not say the access of $human in $tenant has ended"; exit 1; } )
}
