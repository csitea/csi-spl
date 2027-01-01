#!/bin/bash
# Box OS baseline (csi-spl-iac/cnf/box-os, SPL-7885). Install and check it only
# with do_box_os_apply / do_box_os_drift; a hand edit on the box is drift.
# Run by hub-own.service: the one `spool hub-run` of this box to its own
# workspace. A hub-run of this SPOOL_ROOT that is already up wins: this one exits 1,
# systemd retries. Another desk's hub-run under an old number does not (SPL-10354).
# @box-os-classes pc
# @box-os-if-box-env BOX_OS_HUB_TENANT
# @box-os-target /usr/local/bin/spool-${BOX_OS_HUB_TENANT}-hub
# @box-os-mode 0755
# @box-os-owner root:root
# @box-os-check bash -n /usr/local/bin/spool-${BOX_OS_HUB_TENANT}-hub
# shellcheck disable=SC1091  # the agent user's own env file
. "$HOME/.spool/env" || { echo "cannot read $HOME/.spool/env" >&2; exit 1; }
[[ -n "${SPOOL_ROOT:-}" ]] || { echo "SPOOL_ROOT is not set in $HOME/.spool/env" >&2; exit 1; }
h="$SPOOL_ROOT/.hub"; mkdir -p "$h" || exit 1
uid="$(id -u "${SPOOL_BOX_USER:?}")" || exit 1
export SPOOL_ROOT SPOOL_TMUX_SOCKET="/tmp/tmux-$uid/default" SPOOL_KEYS_DIR="$HOME/.spool/keys"
exec 9>"$h/hub-run.lock"; flock -w 20 9 || { echo "hub-run.lock is held" >&2; exit 1; }
p="$(cat "$h/hub-run.pid" 2>/dev/null)"
if [[ "$p" =~ ^[0-9]+$ && "$p" != "$$" && "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" == *" hub-run"* &&
  "$(sed -zn 's/^SPOOL_ROOT=//p' "/proc/$p/environ" 2>/dev/null | tr -d '\0')" -ef "$SPOOL_ROOT" ]]; then
  echo "a hub-run is already up (pid $p): not starting a second one" >&2; exit 1
fi
echo $$ >"$h/hub-run.pid" # exec keeps this pid; the dispatch gate reads it
exec spool hub-run >>"$h/hub-run.log" 2>&1 9>&-
