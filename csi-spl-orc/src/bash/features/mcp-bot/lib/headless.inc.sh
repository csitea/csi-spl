# shellcheck shell=bash
# headless.inc.sh — _mcp_bot_headless, the one copy: mcp-start.sh and
# mcp-start-chrome.sh source it to decide whether the browser they launch may
# show a window.
#
# SPL-8422 (owner, 2026-12-18: "WHY YOU KEEP STEALING MY FOCUS"): an agent
# seat's browser is HEADLESS. A window opens on the desktop only when the
# owner asks for it, by starting the server with MCP_BOT_OWNER_BROWSER=1 in
# its env AND the launcher's own headed switch (MCP_BOT_CHROME_HEADLESS=0,
# MCP_BOT_FIREFOX_HEADLESS=0). A headed switch alone runs headless and says so.
#
# _mcp_bot_headless <the launcher's headed switch value>
#   prints 1 (headless) or 0 (headed) on stdout; the reason goes to log()
_mcp_bot_headless() {
  case "${1:-1}" in
    0|false|no) ;;
    *) echo 1; return 0 ;;
  esac
  if [ "${MCP_BOT_OWNER_BROWSER:-0}" = 1 ]; then
    log "headed: MCP_BOT_OWNER_BROWSER=1 (the owner asked for a window)"
    echo 0; return 0
  fi
  log "headed asked without MCP_BOT_OWNER_BROWSER=1: running headless (SPL-8422)"
  echo 1
}
