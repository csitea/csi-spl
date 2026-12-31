#!/usr/bin/env bash
#------------------------------------------------------------------------------
# spl_hub_operator_call's request body (SPL-10304): a body of 128 KiB or more
# never left the box, Linux refuses an argument that long, and the log blamed
# the hub. Real curl against a stub hub that keeps what it got.
#   1. 200 KB with newlines, quotes, UTF-8 and an inner @ line arrives whole,
#      also with the caller's stdin closed (cron); no file is left
#   2. "@<file>" sends the content of the file
#   3. no body and an empty body: nothing is sent, no Content-Type
#   4. an "@..." that names no readable file: FATAL before any call
#   5. two calls at once: each sends its own body
#   6. no answer: the FATAL line has curl's exit code, no token and no body
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v python3 >/dev/null || { echo "FAIL: no python3"; exit 1; }
mkdir -p "$T/stub" "$T/bad" "$T/got" "$T/tmp"
printf '#!/usr/bin/env bash\necho stub-t0ken\n' >"$T/stub/gcloud"
# starts everywhere, ends with a code of its own: curl has no 113. A curl that
# cannot start gives 126 on one machine, 127 on another: no case may want those
printf '#!/usr/bin/env bash\nexit 113\n' >"$T/bad/curl"
chmod +x "$T/stub/gcloud" "$T/bad/curl"
cat >"$T/hub.py" <<'P'
import http.server, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path == "/slow": time.sleep(3)
        open(sys.argv[2] + self.path, "wb").write(body)
        open(sys.argv[2] + self.path + ".type", "w").write(self.headers.get("Content-Type") or "none")
        try: self.send_response(200); self.end_headers()
        except OSError: pass
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_address[1]) + "\n")
s.serve_forever()
P
python3 "$T/hub.py" "$T/port" "$T/got" & SRV=$!
trap 'kill "$SRV" 2>/dev/null; rm -rf "$T"' EXIT
wait_event 10 test -s "$T/port" || { echo "FAIL: the stub hub did not start"; exit 1; }

post() { # <PATH prefix dir> <path> <bash word for the body> [VAR=value...]
  local dir="$1" path="$2" word="$3"; shift 3
  env PATH="$dir:$T/stub:$PATH" LIB="$PROJ_ROOT/lib/bash/funcs/spl-hub-operator.func.sh" T="$T" TMPDIR="$T/tmp" \
    SPL_HUB_URL="http://127.0.0.1:$(cat "$T/port")" GCP_ACCOUNT=pinned@example.com "$@" \
    bash -c 'set -uo pipefail; do_log() { echo "$*"; }; source "$LIB"
      big() { local x; x="$(cat "$1"; printf .)"; printf -v "$2" %s "${x%.}"; }; big "$T/a" A; big "$T/b" B
      spl_hub_operator_call POST '"$path $word"' && echo "st=$SPL_HUB_OP_STATUS"' 2>&1
}
for n in a b; do # over 200 KB, ends with newlines
  { printf '{"%s":"q \\"x\\" äö 日本"}\n@line\n' "$n"; for _ in {1..12000}; do echo "row $n 'one' \$two"; done; echo; } >"$T/$n"
done
(( $(wc -c <"$T/a") > 200000 )) || fail "the fixture is under 200 KB"

out="$(post "" /big '"$A"')"
[[ "$out" == st=200 ]] && cmp -s "$T/a" "$T/got/big" && pass "1. a 200 KB body arrives whole" || fail "1. ${out:0:300}"
out="$(post "" /cron '"$A"' <&-)"
[[ "$out" == st=200 ]] && cmp -s "$T/a" "$T/got/cron" && pass "1. the same with stdin closed" || fail "1. stdin closed: ${out:0:300}"
[[ -z "$(find "$T/tmp" -type f)" ]] && pass "1. no file left" || fail "1. a file is left"

printf '{"from":"file"}' >"$T/body.json"
out="$(post "" /file '"@$T/body.json"')"
[[ "$out" == st=200 ]] && cmp -s "$T/body.json" "$T/got/file" && pass "2. @<file>: its content" || fail "2. ${out:0:300}"

for w in '' '""'; do
  rm -f "$T"/got/none*; out="$(post "" /none "$w" <&-)"
  [[ "$out" == st=200 && ! -s "$T/got/none" && "$(cat "$T/got/none.type")" == none ]] && pass "3. body [$w]: nothing sent" || fail "3. [$w] ${out:0:300}"
done

out="$(post "" /at '"@not-a-f1le"')"
[[ "$out" == FATAL* && "$out" != *f1le* && ! -e "$T/got/at" ]] && pass "4. @ and no such file: FATAL, no call" || fail "4. ${out:0:300}"

post "" /two-a '"$A"' >/dev/null & p=$!
post "" /two-b '"$B"' >/dev/null; wait "$p"
cmp -s "$T/a" "$T/got/two-a" && cmp -s "$T/b" "$T/got/two-b" && pass "5. two at once: each its own body" || fail "5. a body is wrong"

for c in "$T/bad|113|SPL_HUB_OP_MAX_TIME=5" "|28|SPL_HUB_OP_MAX_TIME=1" "|7|SPL_HUB_URL=http://127.0.0.1:1"; do
  IFS='|' read -r dir code var <<<"$c"
  out="$(post "$dir" /slow '"$B"' "$var")"
  [[ "$out" == "FATAL no HTTP response"*"curl exit $code"* && "$out" != *t0ken* && "$out" != *row* ]] && pass "6. curl exit $code is named" || fail "6. want $code: ${out:0:300}"
done

echo "spl-hub-operator-body: $fails failure(s)"
[[ $fails -eq 0 ]]
