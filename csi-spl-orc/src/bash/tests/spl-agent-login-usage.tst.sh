#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: agent-login-cred.sh usage and do_spl_agent_login_usage (spec 192
# section 6.3). A local stub stands in for the usage endpoint. No network
# beyond 127.0.0.1.
# Red on origin/master: usage is not an op (exit 2, the usage string).
# Green here. That missing-op check is not asserted in this file: it would
# go red the moment the op lands on trunk.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

TOK1=fixture-token-slot-one-9f3a
TOK2=fixture-token-slot-two-7c1b
fail() {
  local m="$1"
  m="${m//$TOK1/<token>}"
  m="${m//$TOK2/<token>}"
  echo "FAIL: $m"
  fails=$((fails + 1))
}

CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
: >"$T/all.out"
: >"$T/auth"
: >"$T/hits"
printf '%s\n' 200 >"$T/status"
printf '%s\n' '{}' >"$T/body"

cat >"$T/stub.py" <<'PY'
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
portfile, statusfile, bodyfile, authfile, hitsfile = sys.argv[1:6]
class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return
    def do_GET(self):
        if self.path != "/api/oauth/usage":
            self.send_response(404)
            self.end_headers()
            return
        auth = self.headers.get("Authorization", "")
        with open(authfile, "a", encoding="utf-8") as f:
            f.write(auth + "\n")
        with open(hitsfile, "a", encoding="utf-8") as f:
            f.write("1\n")
        code = int(open(statusfile, encoding="utf-8").read().strip() or "200")
        data = open(bodyfile, "rb").read()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(portfile, "w", encoding="utf-8") as f:
    f.write(str(srv.server_address[1]))
    f.flush()
srv.serve_forever()
PY

trap 'if [ -f "$T/stub.pid" ]; then kill "$(cat "$T/stub.pid")" 2>/dev/null || true; fi; rm -rf "$T"' EXIT
python3 "$T/stub.py" "$T/port" "$T/status" "$T/body" "$T/auth" "$T/hits" >"$T/stub.err" 2>&1 &
echo $! >"$T/stub.pid"
wait_event 5 test -s "$T/port" || { fail "stub did not bind"; echo "spl-agent-login-usage: $fails failed"; exit 1; }
PORT=$(cat "$T/port")
URL="http://127.0.0.1:${PORT}/api/oauth/usage"

write_cred() {
  mkdir -p "$(dirname "$1")"
  jq -n --arg t "$2" '{claudeAiOauth:{accessToken:$t}}' >"$1"
}
write_cred "$T/slot1.json" "$TOK1"
mkdir -p "$T/home/.claude" "$T/home/.claude-2"
write_cred "$T/home/.claude/.credentials.json" "$TOK1"
write_cred "$T/home/.claude-2/.credentials.json" "$TOK2"

nlines() { wc -l <"$1" | tr -d '[:space:]'; }
mark() { before=$(nlines "$T/hits"); : >"$T/auth"; }
grew() { after=$(nlines "$T/hits"); [ $((after - before)) = "$1" ]; }
run_cap() {
  out="$("$@" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >>"$T/all.out"
  return "$rc"
}
cred_env() {
  run_cap env LOGIN_SUDO= LOGIN_KIND=claude LOGIN_USAGE_TIMEOUT=5 "$@" bash "$CRED" usage
}
set_body() { printf '%s\n' "$1" >"$T/body"; printf '%s\n' "${2:-200}" >"$T/status"; }
ok_line() { [ "$out" = "$1" ]; }

# 1. 200
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 12.5 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK1" "$T/auth" \
  && pass "1. 200 prints status, utilization and reset time" || fail "1. 200 (rc $rc: $out)"

# 2. integer utilization and a fractional offset reset
set_body '{"seven_day":{"utilization":0,"resets_at":"2026-12-26T08:00:00.5+00:00"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 0 2026-12-26T08:00:00.5+00:00" && [ "$rc" = 0 ] \
  && pass "2. integer utilization and an offset reset" || fail "2. offset (rc $rc: $out)"

# 3. 401
set_body '{"error":"unauthorized"}' 401
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "401 - -" && [ "$rc" = 1 ] \
  && pass "3. 401 prints the status and exits non-zero" || fail "3. 401 (rc $rc: $out)"

# 4. missing login file
mark
cred_env LOGIN_CRED_FILE="$T/missing.json" LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: slot 1 has no login file" ] \
  && pass "4. a missing login file is FATAL and makes no request" || fail "4. missing (rc $rc: $out)"

# 5. no access token
printf '%s\n' '{}' >"$T/empty.json"
mark
cred_env LOGIN_CRED_FILE="$T/empty.json" LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: slot 1 login has no access token" ] \
  && pass "5. a login with no access token is FATAL and makes no request" || fail "5. token (rc $rc: $out)"

# 6. hostile 200: the two fields are the token string
set_body "{\"seven_day\":{\"utilization\":\"$TOK1\",\"resets_at\":\"$TOK1\"}}"
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "6. a 200 whose fields are not a number and a time prints 200 - -" || fail "6. hostile (rc $rc: $out)"

# 7. negative utilization
set_body '{"seven_day":{"utilization":-1,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "7. a negative utilization prints 200 - -" || fail "7. negative (rc $rc: $out)"

# 8. missing seven_day
set_body '{}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "8. a 200 with no weekly fields prints 200 - -" || fail "8. empty (rc $rc: $out)"

# 9. slot 2 by LOGIN_SLOT
set_body '{"seven_day":{"utilization":3,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_SLOT=2 LOGIN_AGENT_HOME="$T/home" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 3 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK2" "$T/auth" && ! grep -qF "$TOK1" "$T/auth" \
  && pass "9. LOGIN_SLOT=2 reads the second folder" || fail "9. slot 2 (rc $rc: $out)"

# 10. slot 2 by the second argument
mark
run_cap env -u LOGIN_SLOT LOGIN_SUDO= LOGIN_KIND=claude LOGIN_USAGE_TIMEOUT=5 \
  LOGIN_AGENT_HOME="$T/home" LOGIN_USAGE_URL="$URL" bash "$CRED" usage 2 || true
grew 1 && ok_line "200 3 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK2" "$T/auth" \
  && pass "10. the second argument selects slot 2 when LOGIN_SLOT is unset" || fail "10. argv (rc $rc: $out)"

# 11. no host on the script
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL= LOGIN_USAGE_HOST= || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: no usage host" ] \
  && pass "11. no usage host is FATAL and makes no request" || fail "11. no host (rc $rc: $out)"

# 12. query and userinfo are refused before a request
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="${URL}?x=1" || true
qrc=$rc; qout=$out
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="http://x:y@127.0.0.1:${PORT}/api/oauth/usage" || true
grew 0 && [ "$qrc" = 1 ] && [ "$rc" = 1 ] \
  && [ "$qout" = "usage: LOGIN_USAGE_URL must be the usage endpoint" ] \
  && [ "$out" = "usage: LOGIN_USAGE_URL must be the usage endpoint" ] \
  && pass "12. a query or userinfo in the usage URL is refused" || fail "12. url (rc $qrc/$rc: $qout / $out)"

# 13. the endpoint does not answer
dead=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_TIMEOUT=3 \
  LOGIN_USAGE_URL="http://127.0.0.1:${dead}/api/oauth/usage" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: the usage endpoint did not answer" ] \
  && pass "13. an endpoint that does not answer is FATAL" || fail "13. dead (rc $rc: $out)"

# 14. another kind
mark
run_cap env LOGIN_SUDO= LOGIN_KIND=grok LOGIN_USAGE_TIMEOUT=5 LOGIN_USAGE_URL="$URL" \
  bash "$CRED" usage || true
grew 0 && [ "$rc" = 2 ] && grep -q "usage is claude's only" <<<"$out" \
  && pass "14. usage refuses a kind other than claude" || fail "14. kind (rc $rc: $out)"

# 15. the run action, 200
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_KIND=claude LOGIN_SLOT=1 \
  LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" LOGIN_USAGE_TIMEOUT=5 || true
grew 1 && ok_line "200 12.5 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK1" "$T/auth" \
  && pass "15. do_spl_agent_login_usage prints the same 200 line" || fail "15. action (rc $rc: $out)"

# 16. the run action refuses a bad slot before a request
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_SLOT=9 LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 2 ] && [ "$out" = "FATAL LOGIN_SLOT is 1 or 2, got: 9" ] \
  && pass "16. LOGIN_SLOT other than 1 or 2 is FATAL" || fail "16. slot (rc $rc: $out)"

# 17. the run action with no host does not call the endpoint
printf '%s\n' 'env:' '  box:' '    external_api_check:' '      endpoints: []' >"$T/empty.yaml"
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_SLOT=1 LOGIN_USAGE_URL= LOGIN_USAGE_HOST= \
  LANE_QUOTA_CLAUDE_PROFILE_HOST= SPL_CNF="$T/empty.yaml" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL no usage host" ] \
  && ! grep -q '^[0-9][0-9][0-9] ' <<<"$out" \
  && pass "17. no profile host is FATAL and makes no request" || fail "17. wrapper host (rc $rc: $out)"

if grep -qF "$TOK1" "$T/all.out" || grep -qF "$TOK2" "$T/all.out" \
  || grep -qF "$TOK1" "$T/stub.err" || grep -qF "$TOK2" "$T/stub.err"; then
  fail "a token reached the captured output"
else
  pass "no token in any captured output"
fi

echo "spl-agent-login-usage: $fails failed"
exit $(( fails > 0 ))
