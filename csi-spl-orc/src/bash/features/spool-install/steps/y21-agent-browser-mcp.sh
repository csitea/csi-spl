#!/usr/bin/env bash
#------------------------------------------------------------------------------
# spool-install step Y21: no agent CLI drives the owner's browser (SPL-8554).
#
#   spool_install_agent_browser_mcp <home> <dry 0|1> <fleet 0|1>
#
# Owner 2026-12-19: an agent that needs a browser opens Chromium, "NOT chrome".
# A hand-added MCP server entry in the agent user's CLI configs
# (`npx @playwright/mcp --extension --browser chrome --user-data-dir <the
# owner's google-chrome profile>`) attached every agy seat of a box to the
# owner's own Chrome and respawned after each stop. This step drops every
# such entry, so an install never leaves one behind: an entry that runs
# @playwright/mcp --extension, the extension launcher mcp-start-chromium-ext.sh,
# or names the owner's Chrome or Chromium profile (.config/google-chrome,
# .config/chromium) - the rule of features/mcp-bot/scripts/seat-headless.py,
# which does the work (a dropped entry is kept in <file>.bak-<ts>; values are
# never printed). An agent's browser is the mcp-bot seat: its own headless
# cr-profile-<ID> (mcp-bot README section 3).
#
# Files: <home>/.gemini/config/mcp_config.json (agy), <home>/.claude.json
# (claude, every nested mcpServers) and <home>/.qwen/settings.json (qwen);
# a missing one is skipped.
#
# Only on a --fleet install, and only when this user IS the agent user:
# SPOOL_AGENT_USER, else the SPOOL_AGENT_USER of the box config
# (SPOOL_BOX_ENV, default $SPOOL_ROOT/box.env, SPOOL_ROOT default
# /var/spool-hub). The owner's own CLIs are his: his browser seat runs
# mcp-start-chromium-ext.sh with MCP_BOT_OWNER_BROWSER=1.
# DRY=1 prints the PLAN lines and writes nothing.
# SPOOL_INSTALL_AGENT_BROWSER_MCP=0 skips the step.
# Returns 0 done (or nothing to do), 6 a config could not be read or written.
#------------------------------------------------------------------------------
spool_install_agent_browser_mcp() {
  local home="$1" dry="${2:-0}" fleet="${3:-0}" here py agent_user f out rc
  if [ "${SPOOL_INSTALL_AGENT_BROWSER_MCP:-1}" = 0 ]; then
    echo "spool-install: agent browser MCP: skipped (SPOOL_INSTALL_AGENT_BROWSER_MCP=0)" >&2
    return 0
  fi
  [ "$fleet" = 1 ] || return 0
  agent_user="${SPOOL_AGENT_USER:-}"
  f="${SPOOL_BOX_ENV:-${SPOOL_ROOT:-/var/spool-hub}/box.env}"
  if [ -z "$agent_user" ] && [ -r "$f" ]; then
    agent_user="$(sed -n 's/^SPOOL_AGENT_USER=//p' "$f" | tail -1 | tr -d "\"'\r")"
  fi
  if [ -z "$agent_user" ]; then
    echo "spool-install: agent browser MCP: skipped (no SPOOL_AGENT_USER, none in $f)" >&2
    return 0
  fi
  if [ "$(id -un)" != "$agent_user" ]; then
    echo "spool-install: agent browser MCP: skipped ($(id -un) is not the agent user $agent_user)" >&2
    return 0
  fi
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  py="$here/../../mcp-bot/scripts/seat-headless.py"
  local args=()
  [ "$dry" = 1 ] || args+=(--apply)
  for f in "$home/.gemini/config/mcp_config.json" "$home/.claude.json" "$home/.qwen/settings.json"; do
    args+=(--seat "$f")
  done
  out="$(python3 "$py" "${args[@]}" 2>&1)"; rc=$?
  # no --run-dir: the "headed:" count is always 0 here, only the seat lines matter
  printf '%s\n' "$out" | grep -v '^headed: ' | sed 's/^/spool-install: agent browser MCP: /' >&2
  [ "$rc" = 0 ] || return 6
}
