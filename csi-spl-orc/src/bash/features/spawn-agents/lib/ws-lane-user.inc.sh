#!/usr/bin/env bash
# ws-lane-user.inc.sh - an agy lane of a customer's workspace runs on that
# workspace's own agy sign-in or not at all (spec 159 5.3, SPL-10374). Sourced
# by spawn-core.inc.sh and restore-core.inc.sh, after spool-env.inc.sh.
#
# agy reads its login from the HOME of the user it runs as, and a launcher
# takes that user from SPOOL_AGENT_USER. On a fleet box that is the fleet's
# agent user, so a lane with a `Workspace: <W>` line ran on the fleet's login.
# Nothing here changes the user: a start with the wrong one is refused.
#
# "Hosted on this box" is the box's own binding, never a brief's word:
#   <fleet_workspace_base>/<W>/claim names W, its home is <that dir>/<W>
#     (do_spl_fleet_ws_host)
#   <workspace_base>/claim names W, its home is <workspace_base>/<W>
#     (do_spl_box_workspace_setup, a private VM)
# and W's OS user is the owner of that home.

# _wlu_bases: sets WLU_WB (workspace_base) and WLU_FB (fleet_workspace_base);
# 1 = they do not read. Under SPOOL_TEST=1 the cnf is never read, only
# SPL_WS_BASE and SPL_FLEET_WS_BASE.
_wlu_bases() {
  local PROJ_PATH APP_PATH
  PROJ_PATH="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../.." && pwd)" || return 1
  # shellcheck disable=SC2034  # read by spl_box_ws_cnf
  APP_PATH="${PROJ_PATH%/*}"
  # shellcheck source=../../../../../lib/bash/funcs/spl-box-workspace.func.sh
  . "$PROJ_PATH/lib/bash/funcs/spl-box-workspace.func.sh" || return 1
  WLU_WB="$(spl_box_ws_base)" WLU_FB="${SPL_FLEET_WS_BASE:-}"
  [ "${SPOOL_TEST:-}" = 1 ] && return 0
  [ -n "$WLU_FB" ] || WLU_FB="$(spl_box_ws_cnf fleet_workspace_base)"
  # a private VM has no yq: its claim under SPL_WS_BASE is enough
  { [ -n "$WLU_WB" ] && [ -n "$WLU_FB" ]; } || [ -s "${WLU_WB:-/nonexistent}/claim" ]
}

# _wlu_hosted: "<workspace> <OS user> <home>" per workspace hosted here.
_wlu_hosted() {
  local c w h
  for c in ${WLU_WB:+"$WLU_WB/claim"} ${WLU_FB:+"$WLU_FB"/*/claim}; do
    [ -s "$c" ] || continue
    w="$(head -n 1 "$c" | tr -d '[:space:]')" h="${c%/claim}/$w"
    printf '%s %s %s\n' "$w" "$(stat -c %U "$h" 2>/dev/null || echo '?')" "$h"
  done
}

# ws_lane_refusal KIND TENANT: 0 = this start may go on. 1 = refused, the
# reason on stdout. TENANT is the lane's workspace ("" = the brief names none:
# then the spool root's own, SPOOL_FLEET_TENANT). Only agy is judged.
ws_lane_refusal() {
  local t="${2:-}" au="${SPOOL_AGENT_USER:-}" WLU_WB="" WLU_FB="" all w u h user="" home="" out
  [ "$1" = agy ] || return 0
  if ! _wlu_bases; then
    [ -n "$t" ] || return 0
    echo "the workspaces hosted on this box do not read (cnf env.box), so a lane of workspace '$t' cannot be given its own agy sign-in"; return 1
  fi
  t="${t:-${SPOOL_FLEET_TENANT:-}}" all="$(_wlu_hosted)"
  while read -r w u h; do
    [ -n "$w" ] && [ "$w" = "$t" ] && user="$u" home="$h"
  done <<<"$all"
  if [ -z "$user" ]; then
    while read -r w u h; do
      [ -n "$w" ] && [ "$u" = "$au" ] || continue
      echo "'$au' is the OS user of workspace '$w': a lane of '${t:-no workspace}' never runs on that workspace's agy sign-in"; return 1
    done <<<"$all"
    return 0
  fi
  if [ "$user" != "$au" ]; then
    echo "workspace '$t' is hosted on this box: its agy lane runs as its own OS user '$user', never as '${au:-?}' on another agy sign-in"; return 1
  fi
  # asked as the launch asks it: that user's login shell and its HOME
  out="$(spool_agent_exec "echo wlu-home=\"\$HOME\"; { $(spool_agy_login_probe); } >/dev/null && echo wlu-login=yes" </dev/null 2>/dev/null)"
  if ! grep -qxF "wlu-home=$home" <<<"$out"; then
    echo "a login shell of '$au' does not have the home of workspace '$t' ($home), so agy would read another sign-in"; return 1
  fi
  grep -qx 'wlu-login=yes' <<<"$out" && return 0
  echo "workspace '$t' has no agy sign-in on this box: a person of the workspace signs in to agy first; no other sign-in is used"; return 1
}
