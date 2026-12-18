#!/usr/bin/env bash
# SPL-8422 (owner, 2026-12-18: "WHY YOU KEEP STEALING MY FOCUS"): an agent
# seat's browser never opens a window and never drives the owner's browser.
# No real browser: a fake `npx` records the args and the config it was given.
#  1. mcp-start.sh (firefox) writes a headless seat config from the shipped
#     base, and runs no --extension server and no Wayland session
#  2. a headed switch alone (MCP_BOT_FIREFOX_HEADLESS=0, _CHROME_HEADLESS=0)
#     still runs headless; only MCP_BOT_OWNER_BROWSER=1 opens a window
#  3. mcp-start-chrome.sh does the same, the base profile included
#  4. mcp-start-chromium-ext.sh (the owner's seat) refuses without
#     MCP_BOT_OWNER_BROWSER=1 and runs nothing
#  5. do_spl_mcp_seat_headless: a dry run writes nothing and counts; DRY_RUN=0
#     makes every browser config headless and drops the owner-browser entries
#     from an agent seat config, keeping the rest, a backup and no token
#     in its output
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset MCP_BOT_OWNER_BROWSER MCP_BOT_FIREFOX_HEADLESS MCP_BOT_CHROME_HEADLESS \
      MCP_BOT_PROFILE MCP_BOT_EXT_USER_DATA_DIR WAYLAND_DISPLAY
export MCP_BOT_REAP=0 MCP_BOT_CHROME_IDLE_SEC=0
sed "s|__MCP_BOT_HOME__|$MCP_BOT_HOME|g" "$T_FEAT/assets/mcp-config.json" > "$MCP_BOT_HOME/mcp-config.json"

mkdir -p "$T_TMP/bin"
cat > "$T_TMP/bin/npx" <<'NPX'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_OUT"
echo "wayland=${WAYLAND_DISPLAY:-}" >> "$FAKE_OUT"
NPX
chmod +x "$T_TMP/bin/npx"
export PATH="$T_TMP/bin:$PATH" FAKE_OUT="$T_TMP/out"
headless() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["browser"]["launchOptions"]["headless"])' "$1"; }
run_ff() { rm -f "$FAKE_OUT"; env "$@" bash "$T_SCRIPTS/mcp-start.sh" </dev/null >/dev/null 2>"$T_TMP/err"; }
run_cr() { rm -f "$FAKE_OUT"; env "$@" bash "$T_SCRIPTS/mcp-start-chrome.sh" </dev/null >/dev/null 2>"$T_TMP/err"; }

# ── 1. firefox seat config ──────────────────────────────────────────────────
run_ff MCP_BOT_AGENT_ID=t1
C="$MCP_BOT_HOME/run/mcp-config-t1.json"
eq "firefox seat config is headless" True "$(headless "$C")"
check "  the server got that config" grep -qxF "$C" "$FAKE_OUT"
check "  no --extension server" bash -c '! grep -qx -- --extension "$1"' _ "$FAKE_OUT"
check "  and no Wayland session" grep -qx 'wayland=' "$FAKE_OUT"

# ── 2. a headed switch alone stays headless; the owner switch opens one ─────
run_ff MCP_BOT_AGENT_ID=t2 MCP_BOT_FIREFOX_HEADLESS=0
eq "MCP_BOT_FIREFOX_HEADLESS=0 alone -> headless" True "$(headless "$MCP_BOT_HOME/run/mcp-config-t2.json")"
has "  and says why" "without MCP_BOT_OWNER_BROWSER=1" "$(cat "$T_TMP/err")"
run_ff MCP_BOT_AGENT_ID=t3 MCP_BOT_FIREFOX_HEADLESS=0 MCP_BOT_OWNER_BROWSER=1
eq "the owner switch opens a window" False "$(headless "$MCP_BOT_HOME/run/mcp-config-t3.json")"
check "  in the Wayland session" grep -qx 'wayland=wayland-0' "$FAKE_OUT"
run_ff MCP_BOT_AGENT_ID=base
eq "firefox base profile runs headless too" True "$(headless "$MCP_BOT_HOME/run/mcp-config-base.json")"

# ── 3. chrome ───────────────────────────────────────────────────────────────
run_cr MCP_BOT_AGENT_ID=t4 MCP_BOT_CHROME_HEADLESS=0
eq "MCP_BOT_CHROME_HEADLESS=0 alone -> headless" True "$(headless "$MCP_BOT_HOME/run/mcp-config-chrome-t4.json")"
python3 - "$MCP_BOT_HOME/mcp-config-chrome.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["browser"]["launchOptions"]["headless"] = False
json.dump(d, open(p, "w"))
PY
run_cr MCP_BOT_AGENT_ID=base
eq "chrome base profile is headless even from a headed base config" True \
  "$(headless "$MCP_BOT_HOME/run/mcp-config-chrome-base.json")"

# ── 4. the owner's extension seat ───────────────────────────────────────────
rm -f "$FAKE_OUT"
MCP_BOT_EXT_USER_DATA_DIR="$T_TMP/prof" bash "$T_SCRIPTS/mcp-start-chromium-ext.sh" </dev/null >/dev/null 2>"$T_TMP/err"
eq "extension launcher without MCP_BOT_OWNER_BROWSER=1 -> exit 7" 7 "$?"
check "  and runs no server" [ ! -e "$FAKE_OUT" ]

# ── 5. do_spl_mcp_seat_headless ─────────────────────────────────────────────
R="$T_TMP/live"; mkdir -p "$R/run" "$T_TMP/agent/.gemini/config"
for i in 1 2 3; do
  printf '{"browser":{"launchOptions":{"headless":false}}}' > "$R/run/mcp-config-c-00$i.json"
done
printf '{"browser":{"launchOptions":{"headless":true}}}' > "$R/run/mcp-config-chrome-c-001.json"
printf '{"browser":{"launchOptions":{"headless":false}}}' > "$R/mcp-config.json"
SEAT="$T_TMP/agent/.gemini/config/mcp_config.json"
TOK="fixture-$$"
cat > "$SEAT" <<JSON
{"mcpServers": {
  "firefox": {"command": "sudo", "args": ["-u", "x", "mcp-start.sh"]},
  "chrome-ext": {"command": "sudo", "args": ["npx", "-y", "@playwright/mcp@0.0.79", "--extension",
     "--browser", "chrome", "--user-data-dir", "/h/.config/google-chrome"],
     "env": {"PLAYWRIGHT_MCP_EXTENSION_TOKEN": "$TOK"}},
  "spool-prd": {"command": "spool-mcp", "args": ["prd"]}}}
JSON
chmod 600 "$SEAT"
cp "$SEAT" "$T_TMP/seat.orig"
act() {
  ( PROJ_PATH="$(cd "$T_FEAT/../../../.." && pwd)"
    do_require_bin() { command -v "$1" >/dev/null; }
    do_log() { echo "$*" >&2; }
    # shellcheck source=../../../run/spl-mcp-seat-headless.func.sh
    . "$PROJ_PATH/src/bash/run/spl-mcp-seat-headless.func.sh" || exit 9
    DRY_RUN="$1" MCP_BOT_HOME="$R" AGENT_USER="$(id -un)" MCP_SEAT_FILES="$SEAT" do_spl_mcp_seat_headless )
}
out=$(act 1 2>&1); rc=$?
eq "dry run exits 0" 0 "$rc"
has "  counts the headed configs" "headed: before=4 after=0 (planned)" "$out"
has "  counts the owner-browser seat entries" "owner-browser seat entries: before=1 after=0 (planned)" "$out"
has "  names the entry" "PLAN drop-owner-browser $SEAT chrome-ext" "$out"
eq "  writes nothing" False "$(headless "$R/run/mcp-config-c-001.json")"
check "  leaves the seat config as it was" cmp -s "$SEAT" "$T_TMP/seat.orig"
out=$(act 0 2>&1); rc=$?
eq "DRY_RUN=0 exits 0" 0 "$rc"
has "  after: no headed config" "headed: before=4 after=0" "$out"
has "  after: no owner-browser entry" "owner-browser seat entries: before=1 after=0" "$out"
eq "  a seat config is headless" True "$(headless "$R/run/mcp-config-c-003.json")"
eq "  the base config is headless" True "$(headless "$R/mcp-config.json")"
eq "  the seat keeps its other servers" "firefox,spool-prd" \
  "$(python3 -c 'import json,sys; print(",".join(sorted(json.load(open(sys.argv[1]))["mcpServers"])))' "$SEAT")"
check "  no --extension left in the seat config" bash -c '! grep -q -- --extension "$1"' _ "$SEAT"
eq "  mode kept" 600 "$(stat -c %a "$SEAT")"
check "  the old file kept as .bak-<ts>" cmp -s "$(compgen -G "$SEAT.bak-*")" "$T_TMP/seat.orig"
check "  the token is never printed" bash -c '! grep -qF -- "$1" "$2"' _ "$TOK" <(printf '%s' "$out")
out=$(act 0 2>&1)
has "a second run finds nothing" "headed: before=0 after=0" "$out"
t_done
