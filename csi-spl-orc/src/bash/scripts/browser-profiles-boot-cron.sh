#!/usr/bin/env bash
# browser-profiles-boot-cron.sh - after a reboot, start every registered named
# browser profile again with its sign-ins (SPL-9074): runs
# do_spl_browser_profiles_relaunch DRY_RUN=0 once, @reboot, from the box
# user's crontab, as the manifest row browser-profiles-boot
# (cnf/box-crons/box-crons.manifest), tagged
# `# csi-spl:box-cron:browser-profiles-boot`. It starts browsers only; no agent
# CLI (the agents come back in tmux through box-sessions-boot).
#
# A box with no registry (MCP_BOT_HOME/profiles.tsv) does nothing. Every
# profile starts with the built-in key, no keyring (owner ae09d7c9). Only a
# profile that still holds keyring-sealed rows (none once
# do_spl_browser_profiles_to_basic ran) waits for the owner's desktop login,
# which unlocks the keyring for its one re-seal, up to
# BROWSER_PROFILES_BOOT_WAIT_SEC. Install the row as the desktop user who
# owns the profiles: another user's crontab reads an empty MCP_BOT_HOME.
#
#   BROWSER_PROFILES_BOOT_WAIT_SEC   default 14400 (4 h)
#
# Exit: the action's own (0 all up, 1 a row refused or failed, 4 rows still
# waiting), 2 a refusal here.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

SELF="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ORC="$(cd "$SELF/../../.." && pwd)"
case "$ORC" in
  *-wt/*)
    [ "${BROWSER_PROFILES_ALLOW_WORKTREE:-0}" = 1 ] ||
      { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
wait_sec="${BROWSER_PROFILES_BOOT_WAIT_SEC:-14400}"
[[ "$wait_sec" =~ ^[0-9]+$ ]] || { say "FATAL BROWSER_PROFILES_BOOT_WAIT_SEC: '$wait_sec' is not whole seconds"; exit 2; }

say "START browser profiles relaunch (wait up to ${wait_sec}s for a profile that still needs the keyring to re-seal)"
( cd "$ORC" && env DRY_RUN=0 PROFILES_WAIT_SEC="$wait_sec" ./run -a do_spl_browser_profiles_relaunch ); rc=$?
say "STOP browser profiles relaunch rc=$rc"
exit $rc
