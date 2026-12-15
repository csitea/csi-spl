#!/usr/bin/env bash
# chromium-ext-open.sh — the "browser executable" that mcp-start-chromium-ext.sh
# hands to @playwright/mcp in --extension mode.
#
# In --extension mode the server does not launch a browser: it spawns
# `<executable> [--no-sandbox] chrome-extension://<id>/connect.html?...` and
# waits for the Playwright Extension to dial back. It passes no
# --user-data-dir, so a plain `chromium` would open the connect page in the
# user's DEFAULT profile. This shim adds the profile of the browser the agent
# is meant to drive, and Chromium's single-instance handoff opens the URL as a
# new tab in that RUNNING browser. Nothing is restarted.
#
# It never starts a browser: when no live process holds the profile it refuses
# (exit 3), so an agent cannot open a second browser on someone's profile.
#
#   MCP_BOT_EXT_USER_DATA_DIR  (required) the running browser's --user-data-dir
#   MCP_BOT_EXT_BROWSER        browser binary (default /usr/bin/chromium)
set -uo pipefail
log() { printf '[chromium-ext-open] %s\n' "$*" >&2; }
DIR="${MCP_BOT_EXT_USER_DATA_DIR:?MCP_BOT_EXT_USER_DATA_DIR must be set (the running browser profile dir)}"
BROWSER="${MCP_BOT_EXT_BROWSER:-/usr/bin/chromium}"

# a live MAIN browser process on that profile (children carry --type=)
_held() {
  local d pid args
  for d in /proc/[0-9]*; do
    pid=${d#/proc/}
    args=$({ tr '\0' '\n' < "/proc/$pid/cmdline"; } 2>/dev/null) || continue
    printf '%s\n' "$args" | grep -xF -- "--user-data-dir=$DIR" >/dev/null || continue
    printf '%s\n' "$args" | grep -- '^--type=' >/dev/null && continue
    return 0
  done
  return 1
}

if ! _held; then
  log "no running browser holds $DIR: refusing to start one (start it by hand first)"
  exit 3
fi

# keep only the URLs: switches such as --no-sandbox or --profile-directory
# mean nothing to a running instance and must never start a fresh one
urls=()
for a in "$@"; do
  case "$a" in -*) ;; *) urls+=("$a") ;; esac
done
[ "${#urls[@]}" -gt 0 ] || { log "no URL to open"; exit 2; }
exec "$BROWSER" "--user-data-dir=$DIR" "${urls[@]}"
