#!/bin/bash
#------------------------------------------------------------------------------
# @description Start every registered named browser profile again on its CDP
# @description port with its sign-ins intact, e.g. after a reboot (SPL-9074,
# @description owner HUM-10 t1 a5cb0407: "each time when I reboot the [...] box
# @description to be able to just prompt the agents and them to be able to
# @description quickly just login"). The registry is box-local:
# @description MCP_BOT_HOME/profiles.tsv, one row per profile:
# @description   <profile> <port> <headless|visible> [basic] [account=<label>] [url ...]
# @description Every start is --password-store=basic, no keyring (owner
# @description ae09d7c9, 600288e5); a profile still holding keyring-sealed
# @description cookies is re-sealed first, since a basic start deletes them
# @description (measured 2026-12-22, n=2). visible opens a window only with
# @description MCP_BOT_OWNER_BROWSER=1 (SPL-8422). A running profile is left as
# @description it is (UP). The code: features/mcp-bot/scripts/profiles-relaunch.sh;
# @description the how-to: csi-spl-doc/doc/md/browser-profiles-reboot.md.
# @description Run as the desktop user who owns the profiles. Dry run unless DRY_RUN=0.
# @param MCP_BOT_HOME (optional) - default $HOME/.local/mcp-bot
# @param MCP_BOT_PROFILES (optional) - the registry; default MCP_BOT_HOME/profiles.tsv
# @param MCP_BOT_OWNER_BROWSER (optional) - 1 lets a visible row open a window; default 0
# @param PROFILES_ONLY (optional) - comma-separated profiles; default every row
# @param PROFILES_RESTART (optional) - 1 stops the running browser of PROFILES_ONLY first; default 0
# @param PROFILES_WAIT_SEC (optional) - how long to wait for a WAIT row (keyring needed to re-seal, or no desktop); default 0
# @param PROFILES_POLL_SEC (optional) - the wait's poll; default 30
# @param PROFILES_UP_SEC (optional) - how long one start may take; default 30
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_browser_profiles_relaunch
# @example DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
# @example MCP_BOT_OWNER_BROWSER=1 PROFILES_ONLY=cr-mail-x-c-001 PROFILES_RESTART=1 DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
#------------------------------------------------------------------------------
do_spl_browser_profiles_relaunch() {
  do_require_bin python3 || return 1
  bash "$PROJ_PATH/src/bash/features/mcp-bot/scripts/profiles-relaunch.sh"
}
