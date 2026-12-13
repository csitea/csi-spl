#!/bin/bash
#------------------------------------------------------------------------------
# Keep this box connected to every other workspace it is pinned in, run by the
# system unit spool-ws-hubs.service as the agents' OS user (SPL-7885).
# Installed by do_install_box_hub_units; a hand edit on the box is drift.
# Each pass looks at <desks>/<workspace>/<box>: a desk that is pinned, holds
# this box's key and has no live hub-run gets one. WS_HUBS_SKIP names the
# workspaces it never touches. WS_HUBS_ONCE=1 does one pass (tests).
# No login relay on purpose: a workspace must not change this box's logins.
#------------------------------------------------------------------------------
env_file="${SPOOL_HUB_ENV_FILE:-$HOME/.spool/env}"
# one value of the env file, read in a subshell: nothing else leaks into a desk
# shellcheck disable=SC1090  # the agent user's own env file
val() { (. "$env_file" >/dev/null 2>&1; printf '%s' "${!1:-}"); }
box="$(val SPOOL_BOX_ID)" own="$(val SPOOL_TENANT)" url="$(val SPOOL_HUB_URL)" root="$(val SPOOL_ROOT)"
[[ -n "$box" && -n "$own" && -n "$url" && -n "$root" ]] ||
  { echo "$env_file lacks SPOOL_BOX_ID, SPOOL_TENANT, SPOOL_HUB_URL or SPOOL_ROOT" >&2; exit 1; }
cloud="${WS_HUBS_CLOUD:-$HOME/.local/share/csi-spl/cloud/prd}"

# alive <pid file>: rc 0 when it names a running hub-run
alive() {
  local p
  p="$(cat "$1" 2>/dev/null)"
  [[ "$p" =~ ^[0-9]+$ && "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" == *" hub-run"* ]]
}

while :; do
  for d in "$cloud"/desk/*/"$box"; do
    ws="$(basename "$(dirname "$d")")"
    [[ " $own ${WS_HUBS_SKIP:-} " != *" $ws "* ]] || continue
    [[ -s "$d/pinned" && -s "$d/keys/box-$box.key" ]] || continue
    h="$d/spool/.hub"
    mkdir -p "$h" || continue
    (
      flock -w 20 9 || exit 0
      alive "$h/hub-run.pid" && exit 0
      echo "starting the connection to $ws"
      env -u SPOOL_SIGNIN_RELAY_CMD SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" \
        SPOOL_BOX_ID="$box" SPOOL_TENANT="$ws" SPOOL_HUB_URL="$url" SPOOL_FLEET_ROOT="$root" \
        SPOOL_AGENT_DROP_AFTER=60 SPL_WS_BASE="$HOME/.spool/ws" \
        "$cloud/bin/spool" hub-run >>"$h/hub-run.log" 2>&1 9>&- &
      echo $! >"$h/hub-run.pid"
    ) 9>"$h/hub-run.lock"
  done
  [[ "${WS_HUBS_ONCE:-0}" != 1 ]] || break
  sleep 30
done
