#!/bin/bash
#------------------------------------------------------------------------------
# @description Read one login slot's weekly usage: one GET with that slot's
#   current access token. No refresh, no login, no write. On 200 prints the
#   HTTP status, the slot, a 12-character prefix of the hash of the account
#   key (never the token), the seven-day utilization and the reset time. A
#   401 or a 403 also says that slot needs the owner to sign in again. Any other status prints the
#   status and exits non-zero. A missing login file is FATAL. The token is
#   never printed. An unset config path falls back to the repo config, and
#   a usage host that cannot be resolved is FATAL before any request.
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
  if [ -z "${SPL_CNF:-}" ]; then
    SPL_CNF="$(spl_box_quota_cnf)"
    export SPL_CNF
  fi
  host="$(spl_box_quota_profile_host 2>/dev/null || true)"
  if [ -z "$host" ]; then
    do_log "FATAL no usage host"
    return 1
  fi
  if [ -z "${LOGIN_USAGE_URL:-}" ] && [ -z "${LOGIN_USAGE_HOST:-}" ]; then
    LOGIN_USAGE_HOST="$host"
    export LOGIN_USAGE_HOST
  fi
  export LOGIN_SLOT="$slot"
  if [ -n "${LOGIN_USAGE_URL:-}" ]; then export LOGIN_USAGE_URL; fi
  bash "$PROJ_PATH/src/bash/scripts/agent-login-cred.sh" usage
}
