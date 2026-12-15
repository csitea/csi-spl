#!/usr/bin/env bash
# mcp-start-chromium-ext.sh — stdio entrypoint for a Playwright MCP server in
# EXTENSION mode, driving tabs of an already RUNNING Chromium through the
# Playwright Extension (each client gets its own tab group in that browser).
#
# Unlike mcp-start-chrome.sh this attaches to a browser a person started and
# is signed in to. It owns nothing: no profile is created, cloned or reaped,
# and there is no idle watchdog (closing that browser would close the
# person's window).
#
# Typical harness entry (run as the user that owns the browser):
#   "chromium-ext": {"type": "stdio", "command": "sudo",
#     "args": ["-u", "<BOX_USER>", "-H",
#              "--preserve-env=MCP_BOT_EXT_USER_DATA_DIR,PLAYWRIGHT_MCP_EXTENSION_TOKEN",
#              "<MCP_BOT_HOME>/mcp-start-chromium-ext.sh"]}
#
#   MCP_BOT_EXT_USER_DATA_DIR      (required) the running browser's --user-data-dir
#   MCP_BOT_EXT_BROWSER            browser binary (default /usr/bin/chromium)
#   PLAYWRIGHT_MCP_EXTENSION_TOKEN optional; without it the person clicks
#                                  Allow in the browser on each new connection
#   PLAYWRIGHT_MCP_VERSION         @playwright/mcp version (default 0.0.79)
set -euo pipefail
MCP_BOT_HOME="${MCP_BOT_HOME:-$HOME/.local/mcp-bot}"
PLAYWRIGHT_MCP_VERSION="${PLAYWRIGHT_MCP_VERSION:-0.0.79}"
: "${MCP_BOT_EXT_USER_DATA_DIR:?MCP_BOT_EXT_USER_DATA_DIR must be set (the running browser profile dir)}"
export MCP_BOT_EXT_USER_DATA_DIR
export MCP_BOT_EXT_BROWSER="${MCP_BOT_EXT_BROWSER:-/usr/bin/chromium}"

# stdout is the MCP stdio channel — diagnostics go to stderr only.
log() { printf '[mcp-start-chromium-ext] %s\n' "$*" >&2; }

# the server spawns this "executable" with the connect URL; it opens the URL
# in the running browser of MCP_BOT_EXT_USER_DATA_DIR (see chromium-ext-open.sh)
OPEN="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/chromium-ext-open.sh"
[ -x "$OPEN" ] || { log "missing or not executable: $OPEN"; exit 6; }

log "profile=$MCP_BOT_EXT_USER_DATA_DIR browser=$MCP_BOT_EXT_BROWSER token=$([ -n "${PLAYWRIGHT_MCP_EXTENSION_TOKEN:-}" ] && echo set || echo none)"
# the caller's cwd may be unreadable for this user (npx spawns `sh` there)
mkdir -p "$MCP_BOT_HOME"
cd "$MCP_BOT_HOME"
exec npx -y "@playwright/mcp@$PLAYWRIGHT_MCP_VERSION" --extension \
  --browser chromium --executable-path "$OPEN"
