#!/usr/bin/env bash
# y1-mcp-bot.sh - install step of spec 069 lane Y1: the browser MCP entrypoints.
#
# y1_mcp_bot FEATURE_DIR
#   Points $MCP_BOT_HOME (default ~/.local/mcp-bot) at FEATURE_DIR/scripts:
#   mcp-start.sh (firefox), mcp-start-chrome.sh (chrome), mcp-start-chromium-ext.sh
#   (extension mode on a running Chromium) and reap-profiles.sh become symlinks
#   into this checkout, so every agent's browser MCP server runs the csi-spl copy. A link that points anywhere else (the
#   frozen box engine) is repointed. The base configs are seeded from
#   FEATURE_DIR/assets only when missing: a live config is never rewritten.
#
#   One exception: the chrome base config runs Chromium, never Google Chrome
#   (owner msg 80caa015, 2026-12-21). A live one that names a Google Chrome
#   channel or path is rewritten to MCP_BOT_CHROMIUM_BIN (default
#   /usr/bin/chromium) by mcp-bot/scripts/chromium-only.py, other keys kept.
#
#   DRY=1 prints the plan and changes nothing. SPOOL_INSTALL_MCP_BOT=0 skips
#   the step (a box whose user runs no browser MCP).
#
# Returns 0 done (or nothing to do), 7 a file in the way is not a symlink
# (left alone; the other entries still ran), 6 a write failed, 8
# MCP_BOT_CHROMIUM_BIN is Google Chrome (refused).
y1_mcp_bot() {
  local feat="$1" home="${MCP_BOT_HOME:-$HOME/.local/mcp-bot}" dry="${DRY:-0}" rc=0 n src dst cur
  [ "${SPOOL_INSTALL_MCP_BOT:-1}" = 0 ] && { echo "spool-install: mcp-bot: skipped (SPOOL_INSTALL_MCP_BOT=0)" >&2; return 0; }
  [ -d "$feat/scripts" ] || { echo "spool-install: mcp-bot: FAIL no $feat/scripts" >&2; return 6; }
  [ "$dry" = 1 ] || mkdir -p "$home/run" || return 6
  for n in mcp-start.sh mcp-start-chrome.sh mcp-start-chromium-ext.sh reap-profiles.sh; do
    src="$feat/scripts/$n" dst="$home/$n"
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "spool-install: mcp-bot: $dst is not a symlink: left alone" >&2; rc=7; continue
    fi
    cur="$(readlink "$dst" 2>/dev/null || true)"
    [ "$cur" = "$src" ] && continue
    if [ "$dry" = 1 ]; then echo "would: link $dst -> $src${cur:+ (was $cur)}"; continue; fi
    ln -sfn "$src" "$dst" || return 6
    echo "spool-install: mcp-bot: $dst -> $src${cur:+ (was $cur)}" >&2
  done
  for n in mcp-config.json mcp-config-chrome.json; do
    dst="$home/$n"
    [ -f "$dst" ] && continue
    if [ "$dry" = 1 ]; then echo "would: seed $dst from $feat/assets/$n"; continue; fi
    sed "s|__MCP_BOT_HOME__|$home|g" "$feat/assets/$n" >"$dst" || return 6
  done
  y1_mcp_bot_chromium_only "$feat" "$home/mcp-config-chrome.json" "$dry" || return $?
  return "$rc"
}

# y1_mcp_bot_chromium_only FEATURE_DIR CONFIG DRY - the chrome base config runs
# Chromium (owner msg 80caa015). Returns 0, 8 the Chromium bin is Google
# Chrome, 6 the config could not be rewritten.
y1_mcp_bot_chromium_only() {
  local feat="$1" cfg="$2" dry="$3" out r=0
  [ -f "$cfg" ] || return 0
  local args=(--bin "${MCP_BOT_CHROMIUM_BIN:-/usr/bin/chromium}")
  [ "$dry" = 1 ] || args+=(--apply)
  out="$(python3 "$feat/scripts/chromium-only.py" "${args[@]}" "$cfg")" || r=$?
  [ "$dry" != 1 ] || printf '%s\n' "$out" | sed -n 's/^PLAN /would: chromium-only /p'
  [ -z "$out" ] || printf '%s\n' "$out" | grep -v '^PLAN ' | sed 's/^/spool-install: mcp-bot: /' >&2
  case "$r" in 0) return 0 ;; 8) return 8 ;; *) return 6 ;; esac
}
