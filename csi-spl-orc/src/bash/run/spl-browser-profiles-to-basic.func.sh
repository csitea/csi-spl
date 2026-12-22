#!/bin/bash
#------------------------------------------------------------------------------
# @description One-shot switch of the named browser profiles to Chromium's
# @description built-in key (--password-store=basic), keeping their sign-ins
# @description (SPL-9074, owner HUM-10 t1 a5cb0407, msgs ae09d7c9 and 600288e5,
# @description poll 592e7bbb answer A). A profile whose cookies are sealed with
# @description the desktop keyring (v11) is re-sealed with the built-in key
# @description (v10) while the keyring is unlocked; a profile whose browser runs
# @description is skipped. Counts and names only, never a value.
# @description The code: features/mcp-bot/scripts/profiles-to-basic.sh; the
# @description how-to: csi-spl-doc/doc/md/browser-profiles-reboot.md.
# @description Run as the desktop user, inside its session. Dry run unless DRY_RUN=0.
# @param MCP_BOT_HOME (optional) - default $HOME/.local/mcp-bot
# @param MCP_BOT_BUS (optional) - the session bus socket; default $XDG_RUNTIME_DIR/bus
# @param PROFILES_ONLY (optional) - comma-separated profiles; default every cr-* dir
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_browser_profiles_to_basic
# @example PROFILES_ONLY=cr-mail-x-c-001 DRY_RUN=0 ./run -a do_spl_browser_profiles_to_basic
#------------------------------------------------------------------------------
do_spl_browser_profiles_to_basic() {
  do_require_bin python3 || return 1
  bash "$PROJ_PATH/src/bash/features/mcp-bot/scripts/profiles-to-basic.sh"
}
