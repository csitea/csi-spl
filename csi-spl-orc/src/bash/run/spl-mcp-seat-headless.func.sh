#!/bin/bash
#------------------------------------------------------------------------------
# @description Make the live browser MCP configs of agent seats headless and
# @description take the owner's browser out of every agent seat (SPL-8422,
# @description owner 2026-12-18: "WHY YOU KEEP STEALING MY FOCUS"). The mcp-bot
# @description launchers now write every seat config headless; this rewrites
# @description the ones already on the box (features/mcp-bot/scripts/
# @description seat-headless.py):
# @description   1. as the box user who runs it: MCP_BOT_HOME/run/mcp-config*.json
# @description      and the two base configs get launchOptions.headless=true
# @description   2. as AGENT_USER (when set): its agent CLIs' MCP configs
# @description      (MCP_SEAT_FILES) lose every entry that drives the owner's
# @description      browser (@playwright/mcp --extension, the extension
# @description      launcher, the owner's Chrome or Chromium profile); the old
# @description      file is kept as <file>.bak-<ts>
# @description One PLAN|FIX line per finding, then the before / after counts.
# @description Values (args, env, tokens) are never printed. A running agent
# @description CLI loads a changed MCP config only after a restart.
# @description The owner's own browser seat is not an agent seat: it runs
# @description mcp-start-chromium-ext.sh with MCP_BOT_OWNER_BROWSER=1 set by
# @description the owner (mcp-bot README section 3.1). Dry run unless DRY_RUN=0.
# @param MCP_BOT_HOME (optional) - default $HOME/.local/mcp-bot
# @param AGENT_USER (optional) - the OS user of the agent CLIs; unset = step 2 skipped
# @param MCP_SEAT_FILES (optional) - space-separated agent MCP configs; default the
# @param   agent home's .gemini/config/mcp_config.json, .claude.json and .qwen/settings.json
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_mcp_seat_headless
# @example AGENT_USER=<agent user> DRY_RUN=0 ./run -a do_spl_mcp_seat_headless
#------------------------------------------------------------------------------
do_spl_mcp_seat_headless() {
  do_require_bin python3 || return 1
  local py="$PROJ_PATH/src/bash/features/mcp-bot/scripts/seat-headless.py"
  local home="${MCP_BOT_HOME:-$HOME/.local/mcp-bot}" rc=0 ahome f
  local apply=()
  [[ "${DRY_RUN:-1}" == 0 ]] && apply=(--apply)
  echo "== browser configs of $home (as $(id -un))"
  python3 "$py" ${apply[@]+"${apply[@]}"} --run-dir "$home/run" \
    --base "$home/mcp-config.json" --base "$home/mcp-config-chrome.json" || rc=1
  [[ -n "${AGENT_USER:-}" ]] || return "$rc"
  ahome=$(getent passwd "$AGENT_USER" | cut -d: -f6)
  [[ -n "$ahome" ]] || { do_log "FATAL no such user AGENT_USER=$AGENT_USER"; return 1; }
  local seats=()
  for f in ${MCP_SEAT_FILES:-$ahome/.gemini/config/mcp_config.json $ahome/.claude.json $ahome/.qwen/settings.json}; do
    seats+=(--seat "$f")
  done
  echo "== agent seat MCP configs of $AGENT_USER"
  if [[ "$AGENT_USER" == "$(id -un)" ]]; then
    python3 "$py" ${apply[@]+"${apply[@]}"} "${seats[@]}" || rc=1
  else
    sudo -n -u "$AGENT_USER" python3 "$py" ${apply[@]+"${apply[@]}"} "${seats[@]}" || rc=1
  fi
  return "$rc"
}
