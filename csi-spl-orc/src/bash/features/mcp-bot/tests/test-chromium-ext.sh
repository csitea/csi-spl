#!/usr/bin/env bash
# The extension-mode launcher (mcp-start-chromium-ext.sh) and its browser shim
# (chromium-ext-open.sh), with no real browser or server:
#  - the launcher refuses without MCP_BOT_EXT_USER_DATA_DIR, and runs
#    `npx @playwright/mcp --extension --browser chromium --executable-path
#    <shim>` with the profile and token in its env
#  - the shim opens ONLY the URLs, with --user-data-dir=<profile> added, when a
#    live main browser holds that profile
#  - the shim refuses (exit 3, nothing run) when only a --type= child or a
#    browser on ANOTHER profile is running: it never starts a browser
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
L="$T_SCRIPTS/mcp-start-chromium-ext.sh"
O="$T_SCRIPTS/chromium-ext-open.sh"
t_sandbox
unset MCP_BOT_EXT_USER_DATA_DIR MCP_BOT_EXT_BROWSER PLAYWRIGHT_MCP_EXTENSION_TOKEN
# the owner's seat (SPL-8422); its refusal without the switch: test-seat-headless.sh
export MCP_BOT_OWNER_BROWSER=1
PROF="$T_TMP/profile"

mkdir -p "$T_TMP/bin"
cat > "$T_TMP/bin/npx" <<'NPX'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo "dir=$MCP_BOT_EXT_USER_DATA_DIR"; echo "tok=${PLAYWRIGHT_MCP_EXTENSION_TOKEN:-}"; } > "$FAKE_OUT"
NPX
cat > "$T_TMP/bin/browser" <<'BR'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_OUT"
BR
chmod +x "$T_TMP/bin/npx" "$T_TMP/bin/browser"
export PATH="$T_TMP/bin:$PATH" FAKE_OUT="$T_TMP/out"
fake() { python3 -c 'import time; time.sleep(300)' "$@" & T_PIDS="${T_PIDS:-} $!"; }
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
# PID: the stand-in browser shows its args in /proc
has_args() { tr '\0' '\n' < "/proc/$1/cmdline" 2>/dev/null | grep -- --user-data-dir >/dev/null; }
wait_args() { wait_event 5 has_args "$1"; }

# ── 1. launcher ─────────────────────────────────────────────────────────────
bash "$L" </dev/null >/dev/null 2>"$T_TMP/err"; rc=$?
check "launcher refuses without MCP_BOT_EXT_USER_DATA_DIR" [ "$rc" -ne 0 ]
has "  and names it" "MCP_BOT_EXT_USER_DATA_DIR" "$(cat "$T_TMP/err")"

rm -f "$T_TMP/out"
MCP_BOT_EXT_USER_DATA_DIR="$PROF" PLAYWRIGHT_MCP_EXTENSION_TOKEN=tk bash "$L" </dev/null >/dev/null 2>"$T_TMP/err"
got="$(cat "$T_TMP/out" 2>/dev/null)"
has "server runs in extension mode" "--extension" "$got"
has "  on chromium" "$(printf -- '--browser\nchromium')" "$got"
has "  with the shim as the executable" "$(printf -- '--executable-path\n%s' "$O")" "$got"
has "  sees the profile" "dir=$PROF" "$got"
has "  sees the token" "tok=tk" "$got"
has "token value is not logged" "token=set" "$(cat "$T_TMP/err")"
check "  and the stderr line does not carry it" [ "$(grep -c 'tk$' "$T_TMP/err")" = 0 ]

# ── 2. shim refuses when nothing holds the profile ──────────────────────────
export MCP_BOT_EXT_USER_DATA_DIR="$PROF" MCP_BOT_EXT_BROWSER="$T_TMP/bin/browser"
URL='chrome-extension://x/connect.html?mcpRelayUrl=ws%3A%2F%2F127.0.0.1%3A1'
fake --type=renderer "--user-data-dir=$PROF"; wait_args $!
fake "--user-data-dir=$PROF-other";           wait_args $!
rm -f "$T_TMP/out"
bash "$O" --no-sandbox "$URL" 2>/dev/null; rc=$?
eq "shim: no main browser on the profile -> exit 3" 3 "$rc"
check "  and no browser was run" [ ! -e "$T_TMP/out" ]

# ── 3. shim hands the URL to the running browser ────────────────────────────
fake "--user-data-dir=$PROF"; wait_args $!
rm -f "$T_TMP/out"
bash "$O" --no-sandbox --profile-directory=Default "$URL"; rc=$?
eq "shim: live browser -> exit 0" 0 "$rc"
eq "  runs the browser with the profile and the URL only" \
  "$(printf -- '--user-data-dir=%s\n%s' "$PROF" "$URL")" "$(cat "$T_TMP/out" 2>/dev/null)"
t_done
