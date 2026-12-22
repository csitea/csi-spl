#!/usr/bin/env bash
# Owner HUM-10, msg 80caa015 (2026-12-21): "YOU MUST USE ONLY CHROMIUM MCP
# INSTANCES NOT CHROME". An agent's chrome MCP seat runs Chromium, never the
# Google Chrome binary. No real browser: a fake `npx` records the config.
#  1. the shipped base config names Chromium, no Google Chrome channel
#  2. a seat config rendered from it runs MCP_BOT_CHROMIUM_BIN
#  3. a live base config on channel chrome (the boxes before this fix) or on a
#     Google Chrome path still renders a Chromium seat, and says so
#  4. control: a config already on Chromium is left byte for byte
#  5. a Chromium bin that is Google Chrome (exit 8) or missing (exit 9)
#     refuses the start: no server runs
#  6. the install step y1 rewrites a live channel-chrome base config (DRY=1
#     plans it and writes nothing) and refuses a Google Chrome bin (rc 8)
#  7. what counts as Google Chrome (no host browser: every path is a stub in
#     T_TMP, or a name that is never run): a Chromium build whose binary is
#     named chrome (the CI runner's and Playwright's chrome-linux/chrome) is
#     accepted; /opt/google/chrome/chrome, a link to it and google-chrome-stable
#     are refused (rc 8); a msedge or chrome channel is still dropped
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset MCP_BOT_OWNER_BROWSER MCP_BOT_CHROME_HEADLESS
export MCP_BOT_CHROME_IDLE_SEC=0
mkdir -p "$T_TMP/bin"
cat > "$T_TMP/bin/npx" <<'NPX'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_OUT"
NPX
chmod +x "$T_TMP/bin/npx"
export PATH="$T_TMP/bin:$PATH" FAKE_OUT="$T_TMP/out"
BASE="$MCP_BOT_HOME/mcp-config-chrome.json"
CR="$MCP_BOT_CHROMIUM_BIN"
lo() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["browser"]["launchOptions"].get(sys.argv[2], "-"))' "$1" "$2"; }
set_lo() {  # FILE KEY VALUE
  python3 - "$@" <<'PY'
import json, sys
p, k, v = sys.argv[1:4]; d = json.load(open(p))
d["browser"]["launchOptions"][k] = v
json.dump(d, open(p, "w"), indent=2)
PY
}
run_cr() { rm -f "$FAKE_OUT"; env "$@" bash "$T_SCRIPTS/mcp-start-chrome.sh" </dev/null >/dev/null 2>"$T_TMP/err"; }

# ── 1. the shipped asset ────────────────────────────────────────────────────
A="$T_FEAT/assets/mcp-config-chrome.json"
eq "the shipped base config has no channel" - "$(lo "$A" channel)"
eq "  and runs /usr/bin/chromium" /usr/bin/chromium "$(lo "$A" executablePath)"

# ── 2. a seat rendered from it ──────────────────────────────────────────────
run_cr MCP_BOT_AGENT_ID=t1; rc=$?
C="$MCP_BOT_HOME/run/mcp-config-chrome-t1.json"
eq "seat start exits 0" 0 "$rc"
eq "  the seat config runs MCP_BOT_CHROMIUM_BIN" "$CR" "$(lo "$C" executablePath)"
eq "  with no channel" - "$(lo "$C" channel)"
eq "  and stays headless" True "$(lo "$C" headless)"
check "  the server got that config" grep -qxF "$C" "$FAKE_OUT"

# ── 3. a live base config on Google Chrome ──────────────────────────────────
python3 - "$BASE" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
lo = d["browser"]["launchOptions"]; lo.pop("executablePath"); lo["channel"] = "chrome"
json.dump(d, open(p, "w"), indent=2)
PY
run_cr MCP_BOT_AGENT_ID=t2
C="$MCP_BOT_HOME/run/mcp-config-chrome-t2.json"
eq "base on channel chrome -> the seat drops the channel" - "$(lo "$C" channel)"
eq "  and runs Chromium" "$CR" "$(lo "$C" executablePath)"
has "  and says so" "drop channel chrome" "$(cat "$T_TMP/err")"
set_lo "$BASE" executablePath /opt/google/chrome/chrome
run_cr MCP_BOT_AGENT_ID=t3
eq "base on /opt/google/chrome/chrome -> the seat runs Chromium" "$CR" \
  "$(lo "$MCP_BOT_HOME/run/mcp-config-chrome-t3.json" executablePath)"
set_lo "$BASE" executablePath /usr/bin/google-chrome-stable
run_cr MCP_BOT_AGENT_ID=t4
eq "base on google-chrome-stable -> the seat runs Chromium" "$CR" \
  "$(lo "$MCP_BOT_HOME/run/mcp-config-chrome-t4.json" executablePath)"

# ── 4. control: already on Chromium ─────────────────────────────────────────
K="$T_TMP/keep.json"
printf '{"browser": {"browserName": "chromium", "launchOptions": {"executablePath": "/usr/bin/chromium", "headless": true}}}' > "$K"
cp "$K" "$K.orig"
out=$(python3 "$T_SCRIPTS/chromium-only.py" --apply --bin "$CR" "$K"); rc=$?
eq "control: a Chromium config -> exit 0" 0 "$rc"
check "  left byte for byte" cmp -s "$K" "$K.orig"
eq "  and nothing reported" "" "$out"
printf '{"browser": {"browserName": "firefox", "launchOptions": {"channel": "chrome"}}}' > "$K"
cp "$K" "$K.orig"
python3 "$T_SCRIPTS/chromium-only.py" --apply --bin "$CR" "$K" >/dev/null
check "  a firefox config is not touched" cmp -s "$K" "$K.orig"

# ── 5. refusals ─────────────────────────────────────────────────────────────
run_cr MCP_BOT_AGENT_ID=t5 MCP_BOT_CHROMIUM_BIN=/opt/google/chrome/chrome; rc=$?
eq "MCP_BOT_CHROMIUM_BIN=Google Chrome -> exit 8" 8 "$rc"
check "  and runs no server" [ ! -e "$FAKE_OUT" ]
has "  and says why" "is Google Chrome" "$(cat "$T_TMP/err")"
run_cr MCP_BOT_AGENT_ID=t6 MCP_BOT_CHROMIUM_BIN="$T_TMP/none/chromium"; rc=$?
eq "a missing Chromium -> exit 9" 9 "$rc"
check "  and runs no server" [ ! -e "$FAKE_OUT" ]
has "  never falls back" "never fall back to Google Chrome" "$(cat "$T_TMP/err")"

# ── 6. the install step y1 ──────────────────────────────────────────────────
# shellcheck source=../../spool-install/steps/y1-mcp-bot.sh
. "$T_FEAT/../spool-install/steps/y1-mcp-bot.sh"
set_lo "$BASE" channel chrome
python3 - "$BASE" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["browser"]["launchOptions"].pop("executablePath"); d["browser"]["mine"] = 1
json.dump(d, open(p, "w"), indent=2)
PY
cp "$BASE" "$T_TMP/base.orig"
plan=$(DRY=1 y1_mcp_bot "$T_FEAT" 2>/dev/null)
has "y1 DRY=1 plans the rewrite" "would: chromium-only $BASE drop channel chrome" "$plan"
check "  and writes nothing" cmp -s "$BASE" "$T_TMP/base.orig"
MCP_BOT_CHROMIUM_BIN=/usr/bin/google-chrome y1_mcp_bot "$T_FEAT" 2>"$T_TMP/err"; rc=$?
eq "y1 with a Google Chrome bin -> rc 8" 8 "$rc"
check "  and writes nothing" cmp -s "$BASE" "$T_TMP/base.orig"
y1_mcp_bot "$T_FEAT" 2>"$T_TMP/err"; rc=$?
eq "y1 exits 0" 0 "$rc"
eq "  the live base config has no channel" - "$(lo "$BASE" channel)"
eq "  runs Chromium" "$CR" "$(lo "$BASE" executablePath)"
eq "  keeps its other keys" 1 "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["browser"]["mine"])' "$BASE")"
has "  and reports it" "spool-install: mcp-bot: FIX $BASE drop channel chrome" "$(cat "$T_TMP/err")"
y1_mcp_bot "$T_FEAT" 2>"$T_TMP/err"
eq "a y1 re-run reports nothing" "" "$(cat "$T_TMP/err")"

# ── 7. what counts as Google Chrome ─────────────────────────────────────────
co() { python3 "$T_SCRIPTS/chromium-only.py" "$@"; }
J="$T_TMP/seven.json"
R="$T_TMP/runner"  # the CI runner: /usr/bin/chromium -> .../chrome-linux/chrome
mkdir -p "$R/share/chrome-linux" "$R/bin"
printf '#!/bin/sh\n' > "$R/share/chrome-linux/chrome"; chmod +x "$R/share/chrome-linux/chrome"
ln -s "$R/share/chrome-linux/chrome" "$R/bin/chromium"
printf '{"browser": {"browserName": "chromium", "launchOptions": {"executablePath": "%s"}}}' "$R/bin/chromium" > "$J"
cp "$J" "$J.orig"
out=$(co --apply --require-bin --bin "$R/bin/chromium" "$J"); rc=$?
eq "a Chromium build named chrome-linux/chrome -> exit 0" 0 "$rc"
eq "  nothing refused or changed" "" "$out"
check "  the config is left byte for byte" cmp -s "$J" "$J.orig"
printf '{"browser": {"browserName": "chromium", "launchOptions": {"executablePath": "%s"}}}' "$R/share/chrome-linux/chrome" > "$J"
cp "$J" "$J.orig"
co --apply --bin "$R/bin/chromium" "$J" >/dev/null
check "  an executablePath on .../chrome-linux/chrome is kept" cmp -s "$J" "$J.orig"
ln -s /opt/google/chrome/chrome "$R/bin/linked-chromium"
for b in /opt/google/chrome/chrome "$R/bin/linked-chromium" "$T_TMP/bin/google-chrome-stable"; do
  out=$(co --bin "$b" "$J"); rc=$?
  eq "--bin $(basename "$b") -> REFUSED rc 8" 8 "$rc"
  has "  says it is Google Chrome" "is Google Chrome" "$out"
done
for ch in msedge chrome; do
  printf '{"browser": {"browserName": "chromium", "launchOptions": {"channel": "%s", "executablePath": "%s"}}}' "$ch" "$R/bin/chromium" > "$J"
  co --apply --bin "$R/bin/chromium" "$J" >/dev/null
  eq "channel $ch is still dropped" - "$(lo "$J" channel)"
done
t_done
