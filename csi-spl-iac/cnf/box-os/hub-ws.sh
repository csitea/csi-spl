#!/bin/bash
# Box OS baseline (csi-spl-iac/cnf/box-os, SPL-7885). Install and check it only
# with do_box_os_apply / do_box_os_drift; a hand edit on the box is drift.
# Run by hub-ws.service: every 30 s, each desk that is pinned, holds this box's
# key and has no live hub-run gets one. Never the own workspace (hub-own.sh) nor
# one in WS_HUBS_SKIP. WS_HUBS_ONCE=1: one pass (tests).
# @box-os-classes pc
# @box-os-if-box-env BOX_OS_HUB_TENANT
# @box-os-target /usr/local/bin/spool-ws-hubs
# @box-os-mode 0755
# @box-os-owner root:root
# @box-os-check bash -n /usr/local/bin/spool-ws-hubs
# val <NAME>: one value of the agent user's env file; nothing else leaks into a desk
# shellcheck disable=SC1091
val() { (. "$HOME/.spool/env" >/dev/null 2>&1; printf '%s' "${!1:-}"); }
box="$(val SPOOL_BOX_ID)" own="$(val SPOOL_TENANT)" url="$(val SPOOL_HUB_URL)" root="$(val SPOOL_ROOT)" audit="$(val SPOOL_SENDER_AUDIT)"
[[ -n "$box" && -n "$own" && -n "$url" && -n "$root" ]] ||
  { echo "$HOME/.spool/env lacks SPOOL_BOX_ID, SPOOL_TENANT, SPOOL_HUB_URL or SPOOL_ROOT" >&2; exit 1; }
uid="$(id -u "${SPOOL_BOX_USER:?}")" || exit 1
PATH="$HOME/.local/bin:$PATH" cloud="$HOME/.local/share/csi-spl/cloud/prd"
# alive <pid file> <desk's spool root>: a live hub-run of THIS desk (SPL-10354: an old
# number can be another desk's hub-run now); an environ that cannot be read is not ours
alive() { local p; p="$(cat "$1" 2>/dev/null)"
  [[ "$p" =~ ^[0-9]+$ && "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" == *" hub-run"* &&
    "$(sed -zn 's/^SPOOL_ROOT=//p' "/proc/$p/environ" 2>/dev/null | tr -d '\0')" -ef "$2" ]]
}
while :; do
  for d in "$cloud"/desk/*/"$box"; do
    ws="${d%/*}" ws="${ws##*/}" h="$d/spool/.hub"
    [[ " $own ${WS_HUBS_SKIP:-} " != *" $ws "* && -s "$d/pinned" && -s "$d/keys/box-$box.key" ]] || continue; mkdir -p "$h" || continue
    ( flock -w 20 9 || exit 0
      alive "$h/hub-run.pid" "$d/spool" && exit 0
      echo "starting the connection to $ws"
      # no login relay on purpose: a workspace must not change this box's logins
      env -u SPOOL_SIGNIN_RELAY_CMD ${audit:+"SPOOL_SENDER_AUDIT=$audit"} SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" \
        SPOOL_BOX_ID="$box" SPOOL_TENANT="$ws" SPOOL_HUB_URL="$url" SPOOL_FLEET_ROOT="$root" SPOOL_AGENT_DROP_AFTER=60 \
        SPOOL_TMUX_SOCKET="/tmp/tmux-$uid/default" SPL_WS_BASE="$HOME/.spool/ws" "$cloud/bin/spool" hub-run >>"$h/hub-run.log" 2>&1 9>&- &
      echo $! >"$h/hub-run.pid"
    ) 9>"$h/hub-run.lock"
  done
  [[ "${WS_HUBS_ONCE:-0}" != 1 ]] || break; sleep 30
done
