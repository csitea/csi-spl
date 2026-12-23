#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_box_vendor_facts (SPL-9190, spec 192 row L9), the box's agent
# logins that ride its box-stats snapshot to GET /v1/vendor-limits:
#   1. one row per (kind, OS user): claude's token expiry of each OS user
#      from its credentials file (only the number; never the token), the
#      kept weekly readings (% , reset, limited at 100) as the agent user's,
#      merged with that user's expiry; read_at the oldest of its facts, never
#      ahead of now; a kept row whose reset passed is left out; a grok row
#      with no reset keeps its % and limited.
#   2. an unreadable or missing credentials file, a file with no expiresAt:
#      no expiry row, never a guess; no readings and no file: "[]".
#   3. the agent user comes from SPOOL_AGENT_USER; a bad user name is skipped.
#   RED CONTROLS: read accessToken in place of expiresAt -> case 1's row
#   check fails (the numeric guard drops the token: no row gets it); drop
#   the reset filter -> the qwen row shows and case 1 fails.
# No real home, credentials file or quota state is read.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
NOW=1799999000
mkdir -p "$T/h/agent-a/.claude" "$T/h/agent-b/.claude" "$T/h/agent-c/.claude"
echo '{"claudeAiOauth":{"accessToken":"sk-ant-oat01-SECRET","refreshToken":"sk-ant-ort01-SECRET","expiresAt":1800000000123}}' >"$T/h/agent-a/.claude/.credentials.json"
echo '{"claudeAiOauth":{"accessToken":"sk-ant-oat01-SECRET","expiresAt":1799999900000}}' >"$T/h/agent-b/.claude/.credentials.json"
echo '{"claudeAiOauth":{"accessToken":"sk-ant-oat01-SECRET"}}' >"$T/h/agent-c/.claude/.credentials.json"
printf 'claude\t96\t1800003600\t1799990000\tacct\nqwen\t3\t1700000000\t1699999000\ngrok\t100\t\t1799999500\n' >"$T/q.tsv"

facts() {
  env SPOOL_AGENT_USER=agent-a VENDOR_FACTS_HOME_ROOT="$T/h" VENDOR_FACTS_NOW="$NOW" LANE_QUOTA_STATE="$T/q.tsv" "$@" \
    bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-vendor-facts.func.sh"
      spl_box_quota_keep_file() { printf "%s" "${LANE_QUOTA_STATE:-}"; }
      spl_box_vendor_facts'
}

# 1. the rows
out="$(facts VENDOR_FACTS_USERS="agent-a agent-b agent-c Bad-User")"
want='[{"kind":"claude","os_user":"agent-a","expires_at":"2027-01-15T08:00:00Z","read_at":"2027-01-15T05:13:20Z","weekly_pct":96,"limited":false,"weekly_reset":"2027-01-15T09:00:00Z"},{"kind":"claude","os_user":"agent-b","expires_at":"2027-01-15T07:58:20Z","read_at":"2027-01-15T07:43:20Z"},{"kind":"grok","os_user":"agent-a","weekly_pct":100,"limited":true,"read_at":"2027-01-15T07:43:20Z"}]'
jq -e --argjson w "$want" '. == $w' <<<"$out" >/dev/null &&
  pass "one row per (kind, OS user): expiry per user, readings as the agent user's, merged; oldest read_at; grok 100 limited, its read time clamped to now; qwen past its reset left out" ||
  fail "rows: $out"
[[ "$out" != *SECRET* && "$out" != *Token* && "$out" != *acct* ]] && pass "no token, refresh token or account in the rows" || fail "a secret leaked: $out"
[[ "$out" != *Bad-User* && "$out" != *agent-c* ]] && pass "a bad user name is skipped; a file with no expiresAt gives no row" || fail "users: $out"

# 2. nothing to read
out="$(facts VENDOR_FACTS_USERS="agent-x" LANE_QUOTA_STATE="$T/none.tsv")"
[[ "$out" == "[]" ]] && pass "no credentials file and no readings: []" || fail "empty: $out"
chmod 000 "$T/h/agent-b/.claude/.credentials.json"
out="$(facts VENDOR_FACTS_USERS="agent-b" LANE_QUOTA_STATE="$T/none.tsv")"
chmod 600 "$T/h/agent-b/.claude/.credentials.json"
if [[ "$(id -u)" == 0 ]]; then pass "unreadable file: skipped as root (root reads any file)"
else [[ "$out" == "[]" ]] && pass "an unreadable credentials file (under the test home root, no sudo): no row" || fail "unreadable: $out"; fi

# 3. the agent user
out="$(facts VENDOR_FACTS_USERS="agent-b" SPOOL_AGENT_USER=agent-b)"
[[ "$(jq -r '[.[] | select(.kind == "grok") | .os_user] | join(",")' <<<"$out")" == agent-b ]] &&
  pass "the readings go to SPOOL_AGENT_USER" || fail "agent user: $out"

[[ $fails -eq 0 ]] && { echo "box-vendor-facts: all passed"; exit 0; }
echo "box-vendor-facts: $fails failure(s)"
exit 1
