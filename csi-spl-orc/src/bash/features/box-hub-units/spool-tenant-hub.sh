#!/bin/bash
#------------------------------------------------------------------------------
# The one hub connection of this box to its own workspace, run by the system
# unit spool-<tenant>-hub.service as the agents' OS user (SPL-7885). Installed
# by do_install_box_hub_units; a hand edit on the box is drift.
# It writes hub-run.pid and hub-run.log where the dispatch gate reads them. A
# live hub-run that somebody else started wins: this one exits 1 and systemd
# tries again, so the connection moves over by itself when that one ends.
#------------------------------------------------------------------------------
env_file="${SPOOL_HUB_ENV_FILE:-$HOME/.spool/env}"
# shellcheck disable=SC1090  # the agent user's own env file
. "$env_file" || { echo "cannot read $env_file" >&2; exit 1; }
[[ -n "${SPOOL_ROOT:-}" ]] || { echo "SPOOL_ROOT is not set in $env_file" >&2; exit 1; }
h="$SPOOL_ROOT/.hub"
mkdir -p "$h" || exit 1
export SPOOL_KEYS_DIR="${SPOOL_KEYS_DIR:-$HOME/.spool/keys}" # the fleet relay reads it from this process
exec 9>"$h/hub-run.lock"
flock -w 20 9 || { echo "hub-run.lock is held" >&2; exit 1; }
p="$(cat "$h/hub-run.pid" 2>/dev/null)"
if [[ "$p" =~ ^[0-9]+$ && "$p" != "$$" ]] &&
  [[ "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" == *" hub-run"* ]]; then
  echo "a hub-run is already up (pid $p): not starting a second one" >&2
  exit 1
fi
echo $$ >"$h/hub-run.pid" # exec keeps this pid
exec spool hub-run >>"$h/hub-run.log" 2>&1 9>&-
