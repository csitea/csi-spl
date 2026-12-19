#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spool-install step Y21 (SPL-8554) - after an install, no agent CLI
# MCP config drives the owner's browser.
#   1. a sandbox agent home holds the entry found on a box (agy: `npx
#      @playwright/mcp --extension --browser chrome --user-data-dir <owner's
#      google-chrome profile>`), a claude project entry running the extension
#      launcher, a qwen entry on the owner's Chromium profile, and the entries
#      that must stay (spool, the mcp-bot Chromium seat)
#   2. the dry run names each owner-browser entry and writes nothing
#   3. the install drops them: no --extension, no google-chrome / chromium
#      user-data-dir left in agy, claude or qwen; the other entries stay; each
#      changed file keeps a .bak-<ts> and its mode; no value is printed
#   4. a re-run finds nothing and writes no new backup
#   5. skipped for a user that is not the agent user, without --fleet, and with
#      SPOOL_INSTALL_AGENT_BROWSER_MCP=0
#   6. install.sh calls the step once; the MCP registration writers
#      (do_spl_agent_mcp_install, the spool-install assets) carry no --extension
# On a tree without the step (origin/master 830762cd2c) 8 of 13 FAIL: 2, 3, 4,
# the box-config case and the install.sh wiring; the entries survive.
#------------------------------------------------------------------------------
# shellcheck disable=SC2016  # the bash -c bodies expand in the child
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
FEAT="$(cd "$TEST_DIR/.." && pwd)"
ORC_BASH="$(cd "$FEAT/../.." && pwd)"
STEP="$FEAT/steps/y21-agent-browser-mcp.sh"
fails=0 n=0
pass() { n=$((n + 1)); echo "PASS: $1"; }
fail() { n=$((n + 1)); echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ME="$(id -un)"
H="$T/agent"
AGY="$H/.gemini/config/mcp_config.json" CLA="$H/.claude.json" QWN="$H/.qwen/settings.json"
SECRET="tok-$$-not-printed"

seed() {
  rm -rf "$H"; mkdir -p "$H/.gemini/config" "$H/.qwen"
  cat >"$AGY" <<EOF
{"mcpServers": {
  "spool-prd": {"command": "/h/.local/bin/spool-mcp", "args": ["prd"]},
  "chrome-ext": {"command": "sudo", "args": ["-u", "owner", "npx", "-y", "@playwright/mcp@0.0.79", "--extension",
     "--browser", "chrome", "--user-data-dir", "$T/owner/.config/google-chrome"],
     "env": {"PLAYWRIGHT_MCP_EXTENSION_TOKEN": "$SECRET"}}}}
EOF
  cat >"$CLA" <<'EOF'
{"numStartups": 3, "projects": {"/opt/x": {"mcpServers": {
  "chromium": {"type": "stdio", "command": "/h/.local/mcp-bot/mcp-start-chrome.sh", "args": []},
  "chromium-ext": {"type": "stdio", "command": "sudo", "args": ["-u", "owner", "/h/.local/mcp-bot/mcp-start-chromium-ext.sh"]}}}}}
EOF
  cat >"$QWN" <<EOF
{"mcpServers": {"pw": {"command": "npx", "args": ["@playwright/mcp", "--user-data-dir", "$T/owner/.config/chromium"]}}}
EOF
  chmod 600 "$AGY" "$CLA" "$QWN"
}
run_step() {  # <dry> <fleet> [env...]
  local dry="$1" fleet="$2"; shift 2
  env -u SPOOL_INSTALL_AGENT_BROWSER_MCP "$@" bash -c '. "$1"; spool_install_agent_browser_mcp "$2" "$3" "$4"' _ "$STEP" "$H" "$dry" "$fleet" 2>&1
}
owner_browser_left() { cat "$AGY" "$CLA" "$QWN" | grep -cE -- '--extension|mcp-start-chromium-ext|\.config/(google-chrome|chromium)'; }
sums() { md5sum "$AGY" "$CLA" "$QWN"; }

# 2. dry run
seed; before="$(sums)"
out="$(run_step 1 1 SPOOL_AGENT_USER="$ME")"; rc=$?
if [ "$rc" = 0 ] && [ "$(sums)" = "$before" ] && grep -q "PLAN drop-owner-browser $AGY chrome-ext" <<<"$out" &&
  grep -q "PLAN drop-owner-browser $CLA chromium-ext" <<<"$out" && grep -q "PLAN drop-owner-browser $QWN pw" <<<"$out"; then
  pass "dry run names the three owner-browser entries and writes nothing"
else fail "dry run rc=$rc: $out"; fi

# 3. install
out="$(run_step 0 1 SPOOL_AGENT_USER="$ME")"; rc=$?
left="$(owner_browser_left)"
if [ "$rc" = 0 ] && [ "$left" = 0 ]; then pass "no --extension and no owner Chrome / Chromium profile left (agy, claude, qwen)"
else fail "install rc=$rc, $left owner-browser lines left: $out"; fi
if [ "$(jq -r '.mcpServers | keys | join(",")' "$AGY")" = spool-prd ] &&
  [ "$(jq -r '.projects["/opt/x"].mcpServers | keys | join(",")' "$CLA")" = chromium ] &&
  [ "$(jq -r .numStartups "$CLA")" = 3 ]; then pass "the spool entry, the mcp-bot Chromium seat and the rest of .claude.json stay"
else fail "kept entries: agy=$(jq -c .mcpServers "$AGY") claude=$(jq -c . "$CLA")"; fi
nbak() { find "$H" -name '*.bak-*' | wc -l; }
nb="$(nbak)"
if [ "$nb" = 3 ] && [ "$(stat -c %a "$AGY")" = 600 ]; then pass "one .bak-<ts> per changed file; mode kept"
else fail "backups=$nb mode=$(stat -c %a "$AGY")"; fi
if ! grep -q "$SECRET" <<<"$out" && grep -q 'owner-browser seat entries: before=3 after=0' <<<"$out"; then pass "counts printed, no value printed"
else fail "output: $out"; fi

# 4. re-run
out="$(run_step 0 1 SPOOL_AGENT_USER="$ME")"; rc=$?
nb2="$(nbak)"
if [ "$rc" = 0 ] && [ "$nb2" = 3 ] && grep -q 'before=0 after=0' <<<"$out"; then pass "re-run: nothing to drop, no new backup"
else fail "re-run rc=$rc backups=$nb2: $out"; fi

# 5. skips
skip_case() {
  local label="$1"; shift
  seed; local b; b="$(sums)"
  run_step 0 "${FLEET_ARG:-1}" "$@" >/dev/null
  if [ "$(sums)" = "$b" ]; then pass "skipped: $label"; else fail "changed although $label"; fi
}
skip_case "not the agent user" SPOOL_AGENT_USER="not-$ME"
FLEET_ARG=0 skip_case "no --fleet" SPOOL_AGENT_USER="$ME"
skip_case "SPOOL_INSTALL_AGENT_BROWSER_MCP=0" SPOOL_AGENT_USER="$ME" SPOOL_INSTALL_AGENT_BROWSER_MCP=0
skip_case "no agent user anywhere" -u SPOOL_AGENT_USER SPOOL_BOX_ENV="$T/none.env"
printf 'SPOOL_AGENT_USER=%s\n' "$ME" >"$T/me.env"
seed; run_step 0 1 -u SPOOL_AGENT_USER SPOOL_BOX_ENV="$T/me.env" >/dev/null
if [ "$(owner_browser_left)" = 0 ]; then pass "agent user read from the box config"; else fail "box config agent user not honoured"; fi

# 6. wiring and the writers
c="$(grep -c 'spool_install_agent_browser_mcp "$HOME" "$DRY" "$FLEET"' "$FEAT/install.sh")"
if [ "$c" = 1 ]; then pass "install.sh calls the step once"; else fail "install.sh calls the step $c times"; fi
w="$({ cat "$ORC_BASH/run/spl-agent-mcp-install.func.sh" "$ORC_BASH/run/spl-agent-mcp-gcp-alerts-install.func.sh"
  find "$FEAT/assets" -type f -exec cat {} +; } | grep -cE -- '--extension|\.config/google-chrome')"
if [ "$w" = 0 ]; then pass "the MCP registration writers carry no --extension and no google-chrome profile"
else fail "$w --extension / google-chrome lines in the MCP registration writers"; fi

echo "test-y21-agent-browser-mcp: $((n - fails))/$n passed"
[ "$fails" = 0 ]
