#!/usr/bin/env bash
#------------------------------------------------------------------------------
# spl_hub_operator_call writes no file (SPL-10062): a call stopped by a signal
# left its id token in the state dir.
#   1. SIGTERM while curl runs: no file with the token under the state dir or
#      TMPDIR; curl had the token from its -K config, not in argv or environ
#   2. a finished call leaves no file, and the caller's EXIT trap still runs
#   3. real curl: a large body with quotes and newlines, two calls in one run
#   4. two runs at the same time with one state dir: each reads its own answer
#   5. an empty answer body: the status is read, the body is empty
#   6. a curl that gives no answer (nothing, or exit 0 and no code): FATAL
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0 SRV=""
command -v python3 >/dev/null || { echo "FAIL: no python3"; exit 1; }
mkdir -p "$T/stub" "$T/fake" "$T/state" "$T/tmp"
printf '#!/usr/bin/env bash\necho stub-t0ken\n' >"$T/stub/gcloud"
# records what it was given, then hangs (a fixture: the slow hub) or answers
cat >"$T/fake/curl" <<'S'
#!/usr/bin/env bash
tr '\0' '\n' <"/proc/$$/cmdline" >"$SEEN.argv"; tr '\0' '\n' <"/proc/$$/environ" >"$SEEN.env"
while (( $# )); do [[ "$1" != -K ]] || cat "$2" >"$SEEN.cfg"; shift; done
echo "$$" >"$SEEN.pid"
[[ -z "${HANG:-}" ]] || exec sleep 60
printf '%s' "${ANSWER-200}"
S
chmod +x "$T/stub/gcloud" "$T/fake/curl"
cat >"$T/hub.py" <<'P'
import http.server, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/empty": self.send_response(204); self.end_headers(); return
        if self.path.startswith("/slow"): time.sleep(1)
        body = ('{"p":"%s","q":"a \\"b\\""}\n%s\n200' % (self.path, "x\n" * 60000)).encode()
        self.send_response(409); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_address[1]) + "\n")
s.serve_forever()
P
python3 "$T/hub.py" "$T/port" & SRV=$!
trap 'kill "$SRV" 2>/dev/null; rm -rf "$T"' EXIT
wait_event 10 test -s "$T/port" || { echo "FAIL: the stub hub did not start"; exit 1; }

# the env a run gets; exec, so $! is the run itself
op() { # <PATH prefix dir> <snippet> [VAR=value...]
  local dir="$1" snip="$2"; shift 2
  exec env PATH="$dir:$T/stub:$PATH" LIB="$PROJ_ROOT/lib/bash/funcs/spl-hub-operator.func.sh" SEEN="$T/seen" TMPDIR="$T/tmp" \
    SPL_HUB_URL="http://127.0.0.1:$(cat "$T/port")" GCP_ACCOUNT=pinned@example.com SPL_STATE_DIR="$T/state" tok=x "$@" \
    bash -c 'set -uo pipefail; do_log() { echo "$*"; }; source "$LIB"; '"$snip" </dev/null
}
files() { find "$T/state" "$T/tmp" -type f; }

op "$T/fake" 'spl_hub_operator_call GET /x' HANG=1 >"$T/o" 2>&1 & run=$!
wait_event 10 test -s "$T/seen.pid" || fail "1. the stub curl never ran: $(cat "$T/o")"
kill -TERM "$run"; kill -TERM "$(cat "$T/seen.pid")"; wait "$run" 2>/dev/null; rc=$?
[[ $rc -eq 143 ]] && pass "1. the run was ended by SIGTERM" || fail "1. rc=$rc, want 143"
[[ -z "$(files)" ]] && pass "1. no file left" || fail "1. left on disk: $(files | sed "s|$T/||"), with the token: $(grep -rl stub-t0ken "$T/state" "$T/tmp" | wc -l)"
grep -qx 'header = "Authorization: Bearer stub-t0ken"' "$T/seen.cfg" && pass "1. curl read the token from its config" || fail "1. no token in the -K config"
[[ -s "$T/seen.argv" && -s "$T/seen.env" ]] && ! grep -q stub-t0ken "$T/seen.argv" "$T/seen.env" \
  && pass "1. the token is in neither argv nor environ of curl" || fail "1. the token is in curl's argv or environ"

(op "$T/fake" 'trap "echo caller-trap" EXIT; spl_hub_operator_call GET /x; echo "st=$SPL_HUB_OP_STATUS"') >"$T/o" 2>&1
[[ "$(cat "$T/o")" == $'st=200\ncaller-trap' && -z "$(files)" ]] && pass "2. no file; the caller's trap ran" || fail "2. $(cat "$T/o") $(files)"

want() { printf '409 {"p":"%s","q":"a \\"b\\""}\n' "$1"; for _ in {1..60000}; do echo x; done; printf '\n200\n'; }
show='; printf "%s %s\n" "$SPL_HUB_OP_STATUS" "$SPL_HUB_OP_BODY"'
(op "" "spl_hub_operator_call GET /a$show; spl_hub_operator_call GET /b$show") >"$T/o" 2>&1
cmp -s "$T/o" <(want /a; want /b) && pass "3. both bodies whole, status 409" || fail "3. $(head -c 200 "$T/o")"

op "" "spl_hub_operator_call GET /slow1$show" >"$T/o1" 2>&1 & a=$!
op "" "spl_hub_operator_call GET /slow2$show" >"$T/o2" 2>&1 & b=$!
wait "$a" "$b"
cmp -s "$T/o1" <(want /slow1) && cmp -s "$T/o2" <(want /slow2) && pass "4. two runs at once: each has its own answer" || fail "4. $(head -qn1 "$T/o1" "$T/o2")"

(op "" "spl_hub_operator_call GET /empty; echo \"[\$SPL_HUB_OP_STATUS][\$SPL_HUB_OP_BODY]\"") >"$T/o" 2>&1
[[ "$(cat "$T/o")" == '[204][]' ]] && pass "5. empty body" || fail "5. $(cat "$T/o")"

for c in "$T/fake|ANSWER=" "$T/fake|ANSWER=garbage" "|SPL_HUB_URL=http://127.0.0.1:1"; do
  (op "${c%|*}" 'spl_hub_operator_call GET /x' "${c#*|}") >"$T/o" 2>&1; rc=$?
  [[ $rc -ne 0 ]] && grep -q 'FATAL no HTTP response' "$T/o" && pass "6. no answer (${c#*|}): FATAL" || fail "6. ${c#*|}: rc=$rc $(cat "$T/o")"
done

echo "spl-hub-operator-no-token-file: $fails failure(s)"
[[ $fails -eq 0 ]]
