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
ACCT_ID=fixture-account-4c2e
ACCT_PFX=$(printf '%s' "$ACCT_ID" | sha256sum | cut -c1-12)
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
: >"$T/slow"
printf '%s\n' 200 >"$T/status"
printf '%s\n' '{}' >"$T/body"

cat >"$T/stub.py" <<'PY'
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
portfile, statusfile, bodyfile, authfile, hitsfile, slowfile = sys.argv[1:7]
class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return
    def _serve(self):
        path = self.path.split("?", 1)[0]
        with open(hitsfile, "a", encoding="utf-8") as f:
            f.write(self.command + " " + path + "\n")
        try:
            slow = open(slowfile, encoding="utf-8").read().strip()
        except OSError:
            slow = ""
        if slow == "wait":
            for _ in range(150):
                time.sleep(0.05)
                try:
                    now = open(slowfile, encoding="utf-8").read().strip()
                except OSError:
                    break
                if now == "go":
                    break
        if self.command != "GET" or path != "/api/oauth/usage":
            self.send_response(404)
            self.end_headers()
            return
        auth = self.headers.get("Authorization", "")
        with open(authfile, "a", encoding="utf-8") as f:
            f.write(auth + "\n")
        code = int(open(statusfile, encoding="utf-8").read().strip() or "200")
        data = open(bodyfile, "rb").read()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        self._serve()
    def do_POST(self):
        self._serve()
    def do_PUT(self):
        self._serve()
    def do_DELETE(self):
        self._serve()
srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(portfile, "w", encoding="utf-8") as f:
    f.write(str(srv.server_address[1]))
    f.flush()
srv.serve_forever()
PY

trap 'if [ -f "$T/use.pid" ]; then kill "$(cat "$T/use.pid")" 2>/dev/null || true; fi
      if [ -f "$T/stub.pid" ]; then kill "$(cat "$T/stub.pid")" 2>/dev/null || true; fi
      rm -rf "$T"' EXIT
python3 "$T/stub.py" "$T/port" "$T/status" "$T/body" "$T/auth" "$T/hits" "$T/slow" >"$T/stub.err" 2>&1 &
echo "$!" >"$T/stub.pid"
wait_event 5 test -s "$T/port" || { fail "stub did not bind"; echo "spl-agent-login-usage: $fails failed"; exit 1; }
PORT=$(cat "$T/port")
URL="http://127.0.0.1:${PORT}/api/oauth/usage"

write_cred() {
  mkdir -p "$(dirname "$1")"
  jq -n --arg t "$2" '{claudeAiOauth:{accessToken:$t}}' >"$1"
}
write_acct() {
  mkdir -p "$(dirname "$1")"
  jq -n --arg u "$ACCT_ID" '{oauthAccount:{accountUuid:$u}}' >"$1"
}
write_cred "$T/slot1.json" "$TOK1"
mkdir -p "$T/home/.claude" "$T/home/.claude-2"
write_cred "$T/home/.claude/.credentials.json" "$TOK1"
write_cred "$T/home/.claude-2/.credentials.json" "$TOK2"
write_acct "$T/home/.claude.json"
write_acct "$T/home/.claude-2/.claude.json"

mkdir -p "$T/cnf" "$T/app/csi-spl-cnf/csi-spl" "$T/app2/csi-spl-cnf/csi-spl"
printf '%s\n' 'env:' '  box:' '    external_api_check:' '      endpoints:' \
  '        - name: anthropic' '          host: fixture-host' >"$T/cnf/host.yaml"
printf '%s\n' 'env:' '  box:' '    external_api_check:' '      endpoints: []' >"$T/empty.yaml"
cp "$T/cnf/host.yaml" "$T/app/csi-spl-cnf/csi-spl/all.env.yaml"
cp "$T/empty.yaml" "$T/app2/csi-spl-cnf/csi-spl/all.env.yaml"

nlines() { wc -l <"$1" | tr -d '[:space:]'; }
mark() { before=$(nlines "$T/hits"); : >"$T/auth"; }
grew() { after=$(nlines "$T/hits"); [ $((after - before)) = "$1" ]; }
last_hit() { tail -n 1 "$T/hits"; }
one_get() { grew 1 && [ "$(last_hit)" = "GET /api/oauth/usage" ]; }
# The login files a read must leave alone. snap() records each one's bytes,
# inode and mtime in ns, so a rewrite with the same bytes (temp copy, then
# cat back, or a mv over it) still changes the snap. The mtimes are set in
# the past first: a write during the run cannot land on the same ns.
SNAP_FILES=(
  "$T/home/.claude/.credentials.json"
  "$T/home/.claude-2/.credentials.json"
  "$T/home/.claude.json"
  "$T/home/.claude-2/.claude.json"
  "$T/slot1.json"
)
touch -d '2026-01-01' "${SNAP_FILES[@]}"
snap() {
  { sha256sum "${SNAP_FILES[@]}"; stat -c '%n %i %.9Y' "${SNAP_FILES[@]}"; } \
    | sha256sum | cut -c1-64
}
H0=$(snap)
run_cap() {
  out="$("$@" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >>"$T/all.out"
  return "$rc"
}
run_out() {
  out="$("$@" 2>"$T/err.one")"
  rc=$?
  err="$(cat "$T/err.one")"
  printf '%s\n' "$out" >>"$T/all.out"
  printf '%s\n' "$err" >>"$T/all.out"
  return "$rc"
}
usage_env() {
  env LOGIN_SUDO= LOGIN_AGENT_HOME="$T/home" LOGIN_KIND=claude LOGIN_USAGE_TIMEOUT=5 "$@"
}
cred_env() { run_cap usage_env "$@" bash "$CRED" usage; }
cred_split() { run_out usage_env "$@" bash "$CRED" usage; }
set_body() { printf '%s\n' "$1" >"$T/body"; printf '%s\n' "${2:-200}" >"$T/status"; }
ok_line() { [ "$out" = "$1" ]; }
# Descendants of the usage pid only. Never scan an unrelated process.
curl_child() {
  local root queue q n cmd ch
  root=$(cat "$T/use.pid" 2>/dev/null) || return 1
  case "$root" in
    ''|*[!0-9]*) return 1 ;;
  esac
  queue="$root"
  n=0
  while [ -n "$queue" ] && [ "$n" -lt 32 ]; do
    q=${queue%% *}
    if [ "$queue" = "$q" ]; then queue=""; else queue=${queue#* }; fi
    n=$((n + 1))
    cmd=$(tr '\0' ' ' <"/proc/$q/cmdline" 2>/dev/null) || cmd=""
    case "$cmd" in
      *curl*"$URL"*) printf '%s\n' "$q"; return 0 ;;
    esac
    ch=$(cat "/proc/$q/task/$q/children" 2>/dev/null) || ch=""
    if [ -n "$ch" ]; then
      if [ -n "$queue" ]; then queue="$queue $ch"; else queue="$ch"; fi
    fi
  done
  return 1
}
tok_in_proc() {
  local pid="$1" blob
  case "$pid" in
    ''|*[!0-9]*) return 2 ;;
  esac
  [ -r "/proc/$pid/cmdline" ] && [ -r "/proc/$pid/environ" ] || return 2
  blob=$({ tr '\0' '\n' <"/proc/$pid/cmdline"; tr '\0' '\n' <"/proc/$pid/environ"; }) || return 2
  case "$blob" in
    *"$TOK1"*|*"$TOK2"*) return 0 ;;
  esac
  return 1
}

# 1. 200
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
one_get && ok_line "200 1 $ACCT_PFX 12.5 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK1" "$T/auth" && [ "$(snap)" = "$H0" ] \
  && pass "1. 200 prints status, slot, account prefix, utilization and reset time" \
  || fail "1. 200 (rc $rc)"

# 2. integer utilization and a fractional offset reset
set_body '{"seven_day":{"utilization":0,"resets_at":"2026-12-26T08:00:00.5+00:00"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 1 $ACCT_PFX 0 2026-12-26T08:00:00.5+00:00" && [ "$rc" = 0 ] \
  && pass "2. integer utilization and an offset reset" || fail "2. offset (rc $rc)"

# 3. 401
set_body '{"error":"unauthorized"}' 401
mark
cred_split LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
one_get && [ "$out" = "401 - -" ] && [ "$err" = "slot 1 needs the owner to sign in again" ] \
  && [ "$rc" = 1 ] && [ "$(snap)" = "$H0" ] \
  && pass "3. 401 prints the status, says to sign in again, exits non-zero and writes no login file" \
  || fail "3. 401 (rc $rc)"

# 4. missing login file
mark
cred_env LOGIN_CRED_FILE="$T/missing.json" LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: slot 1 has no login file" ] \
  && pass "4. a missing login file is FATAL and makes no request" || fail "4. missing (rc $rc)"

# 4b. unreadable login file (present, mode 000): FATAL, named line, no request
write_cred "$T/unreadable.json" "$TOK1"
chmod 000 "$T/unreadable.json"
mark
cred_env LOGIN_CRED_FILE="$T/unreadable.json" LOGIN_USAGE_URL="$URL" || true
if [ "$(id -u)" = 0 ]; then
  pass "4b. unreadable: skipped as root (root reads a mode-000 file)"
else
  grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: slot 1 login has no access token" ] \
    && pass "4b. an unreadable login file is FATAL with a named line and makes no request" \
    || fail "4b. unreadable (rc $rc grew $(( $(nlines "$T/hits") - before )))"
fi
chmod 600 "$T/unreadable.json"

# 5. no access token
printf '%s\n' '{}' >"$T/empty.json"
mark
cred_env LOGIN_CRED_FILE="$T/empty.json" LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: slot 1 login has no access token" ] \
  && pass "5. a login with no access token is FATAL and makes no request" || fail "5. token (rc $rc)"

# 6. hostile 200: the two fields are the token string
set_body "{\"seven_day\":{\"utilization\":\"$TOK1\",\"resets_at\":\"$TOK1\"}}"
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "6. a 200 whose fields are not a number and a time prints 200 - -" || fail "6. hostile (rc $rc)"

# 7. negative utilization
set_body '{"seven_day":{"utilization":-1,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "7. a negative utilization prints 200 - -" || fail "7. negative (rc $rc)"

# 8. missing seven_day
set_body '{}'
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 - -" && [ "$rc" = 1 ] \
  && pass "8. a 200 with no weekly fields prints 200 - -" || fail "8. empty (rc $rc)"

# 9. slot 2 by LOGIN_SLOT
set_body '{"seven_day":{"utilization":3,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_SLOT=2 LOGIN_USAGE_URL="$URL" || true
grew 1 && ok_line "200 2 $ACCT_PFX 3 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK2" "$T/auth" && ! grep -qF "$TOK1" "$T/auth" \
  && pass "9. LOGIN_SLOT=2 reads the second folder" || fail "9. slot 2 (rc $rc)"

# 10. slot 2 by the second argument
mark
run_cap env -u LOGIN_SLOT LOGIN_SUDO= LOGIN_AGENT_HOME="$T/home" LOGIN_KIND=claude \
  LOGIN_USAGE_TIMEOUT=5 LOGIN_USAGE_URL="$URL" bash "$CRED" usage 2 || true
grew 1 && ok_line "200 2 $ACCT_PFX 3 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK2" "$T/auth" \
  && pass "10. the second argument selects slot 2 when LOGIN_SLOT is unset" || fail "10. argv (rc $rc)"

# 11. no host on the script
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL= LOGIN_USAGE_HOST= || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: no usage host" ] \
  && pass "11. no usage host is FATAL and makes no request" || fail "11. no host (rc $rc)"

# 12. query and userinfo are refused before a request
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="${URL}?x=1" || true
qrc=$rc; qout=$out
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="http://x:y@127.0.0.1:${PORT}/api/oauth/usage" || true
grew 0 && [ "$qrc" = 1 ] && [ "$rc" = 1 ] \
  && [ "$qout" = "usage: LOGIN_USAGE_URL must be the usage endpoint" ] \
  && [ "$out" = "usage: LOGIN_USAGE_URL must be the usage endpoint" ] \
  && pass "12. a query or userinfo in the usage URL is refused" || fail "12. url (rc $qrc/$rc)"

# 13. the endpoint does not answer
dead=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')
mark
cred_env LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_TIMEOUT=3 \
  LOGIN_USAGE_URL="http://127.0.0.1:${dead}/api/oauth/usage" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL: the usage endpoint did not answer" ] \
  && pass "13. an endpoint that does not answer is FATAL" || fail "13. dead (rc $rc)"

# 14. another kind
mark
run_cap usage_env LOGIN_KIND=grok LOGIN_USAGE_URL="$URL" bash "$CRED" usage || true
grew 0 && [ "$rc" = 2 ] && grep -q "usage is claude's only" <<<"$out" \
  && pass "14. usage refuses a kind other than claude" || fail "14. kind (rc $rc)"

# 15. the run action, 200
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_KIND=claude LOGIN_SLOT=1 \
  LOGIN_AGENT_HOME="$T/home" LOGIN_CRED_FILE="$T/slot1.json" \
  LOGIN_USAGE_URL="$URL" LOGIN_USAGE_TIMEOUT=5 SPL_CNF="$T/cnf/host.yaml" \
  LANE_QUOTA_CLAUDE_PROFILE_HOST= || true
one_get && ok_line "200 1 $ACCT_PFX 12.5 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && grep -qxF "Bearer $TOK1" "$T/auth" \
  && pass "15. do_spl_agent_login_usage prints the same 200 line" || fail "15. action (rc $rc)"

# 16. the run action refuses a bad slot before a request
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_SLOT=9 LOGIN_USAGE_URL="$URL" || true
grew 0 && [ "$rc" = 2 ] && [ "$out" = "FATAL LOGIN_SLOT is 1 or 2, got: 9" ] \
  && pass "16. LOGIN_SLOT other than 1 or 2 is FATAL" || fail "16. slot (rc $rc)"

# 17. the run action with no host does not call the endpoint
mark
IN_ORC_RUN=spl-agent-login-usage SNIPPET='do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_SLOT=1 LOGIN_USAGE_URL= LOGIN_USAGE_HOST= \
  LANE_QUOTA_CLAUDE_PROFILE_HOST= SPL_CNF="$T/empty.yaml" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL no usage host" ] \
  && ! grep -q '^[0-9][0-9][0-9] ' <<<"$out" \
  && pass "17. no profile host is FATAL and makes no request" || fail "17. wrapper host (rc $rc)"

# 18. two slots, one account, one prefix, neither token
set_body '{"seven_day":{"utilization":4,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
cred_env LOGIN_SLOT=1 LOGIN_USAGE_URL="$URL" || true
a_rc=$rc
a_hit=$(last_hit)
case "$out" in
  "200 1 $ACCT_PFX 4 2026-12-26T08:00:00Z") a_ok=1 ;;
  *) a_ok=0 ;;
esac
mark
cred_env LOGIN_SLOT=2 LOGIN_USAGE_URL="$URL" || true
case "$out" in
  "200 2 $ACCT_PFX 4 2026-12-26T08:00:00Z") b_ok=1 ;;
  *) b_ok=0 ;;
esac
[ "$a_rc" = 0 ] && [ "$rc" = 0 ] && [ "$a_ok" = 1 ] && [ "$b_ok" = 1 ] \
  && [ "$a_hit" = "GET /api/oauth/usage" ] && [ "$(last_hit)" = "GET /api/oauth/usage" ] \
  && pass "18. slot 1 and slot 2 with one account print one prefix" \
  || fail "18. same account prefix (rc $a_rc/$rc)"

# 19. 403
set_body '{"error":"forbidden"}' 403
mark
cred_split LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" || true
one_get && [ "$out" = "403 - -" ] && [ "$err" = "slot 1 needs the owner to sign in again" ] \
  && [ "$rc" = 1 ] && [ "$(snap)" = "$H0" ] \
  && pass "19. 403 prints the status, says to sign in again, makes one request and writes no login file" \
  || fail "19. 403 (rc $rc)"

# 20. SPL_CNF unset: the fixture config is found and the stub gets one GET
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
IN_ORC_RUN=spl-agent-login-usage \
  SNIPPET='APP_PATH="$APP_PATH_FIXTURE"; do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_KIND=claude LOGIN_SLOT=1 \
  LOGIN_AGENT_HOME="$T/home" LOGIN_CRED_FILE="$T/slot1.json" \
  LOGIN_USAGE_URL="$URL" LOGIN_USAGE_TIMEOUT=5 \
  SPL_CNF= LANE_QUOTA_CLAUDE_PROFILE_HOST= APP_PATH_FIXTURE="$T/app" || true
one_get && ok_line "200 1 $ACCT_PFX 12.5 2026-12-26T08:00:00Z" && [ "$rc" = 0 ] \
  && pass "20. an unset config path still finds the fixture host and makes one GET" \
  || fail "20. unset config (rc $rc)"

# 21. SPL_CNF unset and the fixture has no host: fatal even when a URL is set
mark
IN_ORC_RUN=spl-agent-login-usage \
  SNIPPET='APP_PATH="$APP_PATH_FIXTURE"; do_spl_agent_login_usage' \
  run_cap in_orc LOGIN_SUDO= LOGIN_KIND=claude LOGIN_SLOT=1 \
  LOGIN_AGENT_HOME="$T/home" LOGIN_CRED_FILE="$T/slot1.json" \
  LOGIN_USAGE_URL="$URL" LOGIN_USAGE_TIMEOUT=5 \
  SPL_CNF= LANE_QUOTA_CLAUDE_PROFILE_HOST= APP_PATH_FIXTURE="$T/app2" || true
grew 0 && [ "$rc" = 1 ] && [ "$out" = "FATAL no usage host" ] \
  && pass "21. an unset config path with no host is FATAL and makes no request" \
  || fail "21. empty fixture host (rc $rc)"

# 22. the curl child carries no token on its command line or in its environment
set_body '{"seven_day":{"utilization":12.5,"resets_at":"2026-12-26T08:00:00Z"}}'
mark
printf '%s\n' wait >"$T/slow"
: >"$T/slow.out"
: >"$T/slow.err"
usage_env LOGIN_USAGE_TIMEOUT=15 LOGIN_CRED_FILE="$T/slot1.json" LOGIN_USAGE_URL="$URL" \
  bash "$CRED" usage >"$T/slow.out" 2>"$T/slow.err" &
echo "$!" >"$T/use.pid"
found=0
leaked=2
pid=""
if pid="$(wait_event 5 curl_child)"; then
  found=1
  tok_in_proc "$pid"
  leaked=$?
fi
printf '%s\n' go >"$T/slow"
wait "$(cat "$T/use.pid")"
rc=$?
printf '%s\n' "" >"$T/slow"
cat "$T/slow.out" "$T/slow.err" >>"$T/all.out"
out=$(cat "$T/slow.out")
one_get && [ "$found" = 1 ] && [ "$leaked" = 1 ] && [ "$rc" = 0 ] \
  && ok_line "200 1 $ACCT_PFX 12.5 2026-12-26T08:00:00Z" \
  && pass "22. the curl child command line and environment hold no token" \
  || fail "22. curl child (found $found leaked $leaked rc $rc hit $(last_hit))"

if grep -qF "$TOK1" "$T/all.out" || grep -qF "$TOK2" "$T/all.out" \
  || grep -qF "$TOK1" "$T/stub.err" || grep -qF "$TOK2" "$T/stub.err"; then
  fail "a token reached the captured output"
else
  pass "no token in any captured output"
fi

echo "spl-agent-login-usage: $fails failed"
exit $(( fails > 0 ))
