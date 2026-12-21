#!/bin/bash
#------------------------------------------------------------------------------
# @description Read one login slot's weekly usage: one GET with that slot's
#   current access token. No refresh, no login, no write. Prints the HTTP
#   status, the seven-day utilization and the reset time on 200; any other
#   status prints the status and exits non-zero. A missing login file is
#   FATAL. The token is never printed.
# @param LOGIN_SLOT (optional) - 1 (default, the main login folder) or 2
#   (the second folder)
# @param LOGIN_USAGE_URL (optional) - full usage URL; a test points this at
#   a local stub so the call never leaves the machine
# @param LOGIN_USAGE_HOST (optional) - hostname only, used when
#   LOGIN_USAGE_URL is unset; else the profile host from the config
# @example ./run -a do_spl_agent_login_usage
# @example LOGIN_SLOT=2 ./run -a do_spl_agent_login_usage
#------------------------------------------------------------------------------
do_spl_agent_login_usage() {
  local slot="${LOGIN_SLOT:-1}" host
  case "$slot" in
    1|2) ;;
    *) do_log "FATAL LOGIN_SLOT is 1 or 2, got: $slot"; return 2 ;;
  esac
  if [ -z "${LOGIN_USAGE_URL:-}" ] && [ -z "${LOGIN_USAGE_HOST:-}" ]; then
    host="$(spl_box_quota_profile_host 2>/dev/null || true)"
    if [ -z "$host" ]; then
      do_log "FATAL no usage host"
      return 1
    fi
    LOGIN_USAGE_HOST="$host"
    export LOGIN_USAGE_HOST
  fi
  export LOGIN_SLOT="$slot"
  if [ -n "${LOGIN_USAGE_URL:-}" ]; then export LOGIN_USAGE_URL; fi
  bash "$PROJ_PATH/src/bash/scripts/agent-login-cred.sh" usage
}
