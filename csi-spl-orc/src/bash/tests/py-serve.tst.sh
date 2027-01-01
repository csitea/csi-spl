#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: py_serve (py-serve.inc.sh, SPL-10288) answers python3 -, -c and
#          -I -c from one resident process, and a caller cannot tell.
#   1. each form run by the real python3 and served: equal stdout, stderr and
#      rc for arguments with spaces and newlines, the caller's environment and
#      directory, stdin (a pipe, a here-document, a file), a <( ) argument, a
#      child process, rc from sys.exit(n), a text exit, an exception, 200 KB
#   2. 40 calls, 8 at once: 40 answers and no python start (RED CONTROL: the
#      real python3 is one start a call); a script file starts the real one;
#      40 answers of 200 KB into one file: every byte (RED: a cat that splices)
#   3. a call whose answer is lost, whole or in part: rc not 0, a line on stderr
#   4. the server ends once its shim is removed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=py-serve.inc.sh
source "$TEST_DIR/py-serve.inc.sh"
fails=0
# the real python3, each start of it one line of $T/starts
mkdir -p "$T/count" "$T/wd"
printf '#!/bin/bash\necho x >>"%s"\nexec "%s" "$@"\n' "$T/starts" "$(command -v python3)" >"$T/count/python3"; chmod +x "$T/count/python3"
OLD="$T/count:$PATH"; PATH="$OLD"
py_serve "$T/served" || fail "0. py_serve did not start"
starts() { grep -c . "$T/starts"; }
SHOW='import json, os, sys; print(json.dumps([sys.argv, os.environ.get("PS_V"), os.getcwd(), __name__]))'
# same <label> <bash code>: the code under the real python3 and under the served one
same() {
  local a b n p
  for p in "$OLD" "$T/served:$OLD"; do
    ( cd "$T/wd" && SHOW="$SHOW" PATH="$p" bash -c "$2" </dev/null >"$T/out" 2>"$T/err" ); n=$?
    a="${b:-}"; b="rc=$n $(cat "$T/out") | $(sed -E '/^    /d' "$T/err")"
  done
  [[ "$a" == "$b" ]] && pass "1. $1" || fail "1. $1: [${a:0:300}] / [${b:0:300}]"
}
n0=$(starts)
same "-c, arguments with spaces, an empty one, a newline" 'python3 -c "$SHOW" "a b" "" "c
d" "*" -c ä'
same "-I -c" 'python3 -I -c "$SHOW" x'
same "- with a here-document and arguments" $'python3 - x "y z" <<\'E\'\nimport sys\nprint(sys.argv, sys.stdin.read() == "")\nE'
same "the caller's environment" $'PS_V=$\'one\\ntwo=2\' python3 -c "$SHOW"'
same "stdin from a pipe, a string and a file" 'P="import sys; print(sys.stdin.read()[::-1])"; echo abc | python3 -c "$P"; python3 -c "$P" <<<"d ü"; echo f >f; python3 -c "$P" <f'
same "a <( ) argument" 'python3 -c "import sys; print(open(sys.argv[1]).read())" <(echo from-fd)'
same "a child process and its rc" 'python3 -c "import subprocess; print(subprocess.run([\"sh\", \"-c\", \"cat; exit 3\"], input=b\"in\", capture_output=True))"'
same "rc 3 with both streams" 'python3 -c "import sys; print(1); print(2, file=sys.stderr); sys.exit(3)"'
same "a text exit is rc 1" 'python3 -c "import sys; sys.exit(\"why\")"'
same "an exception is rc 1" $'python3 - <<\'E\'\nprint("before")\n{}["k"]\nE'
same "a syntax error is rc 1" 'python3 -c "print(" 2>/dev/null'
same "200 KB, bytes that are no text" 'python3 -c "import sys; print(\"x\" * 200000); sys.stdout.flush(); sys.stdout.buffer.write(bytes(range(256)))" | cksum'
[[ "$(starts)" == $((n0 + 14)) ]] && pass "1. the 14 real calls are 14 python starts, the served ones none" || fail "1. $(( $(starts) - n0 )) starts, want 14"

n0=$(starts)
seq 40 | PATH="$T/served:$OLD" xargs -P 8 -I{} python3 -c 'import sys; print(sys.argv[1])' {} >"$T/many" 2>"$T/err"; rc=$?
got="$(sort -n "$T/many" | paste -sd' ')"
[[ "$got" == "$(seq -s' ' 40)" && "$(starts)" == "$n0" && $rc == 0 && ! -s "$T/err" ]] && pass "2. 40 calls, 8 at once: 40 answers, no python start" ||
  fail "2. $(( $(starts) - n0 )) python starts, xargs rc=$rc, answers [$got], stderr [$(head -c 600 "$T/err")]"
seq 101 140 | PATH="$T/served:$OLD" xargs -P 8 -I{} python3 -c 'import sys; print(sys.argv[1] * 70000)' {} >"$T/many" 2>"$T/err"; rc=$?
got="$(wc -c <"$T/many")"
[[ "$got" == 8400040 && $rc == 0 && ! -s "$T/err" ]] && pass "2. 40 answers of 210 KB, 8 at once into one file: every byte" ||
  fail "2. $got bytes of 8400040, xargs rc=$rc, stderr [$(head -c 600 "$T/err")]"
python3 -c 'pass'; echo 'print("script")' >"$T/s.py"; got="$(PATH="$T/served:$OLD" python3 "$T/s.py")"
[[ "$got" == script && "$(starts)" == $((n0 + 2)) ]] && pass "2. RED CONTROL: the real python3 is one start a call, and a script file goes to it" || fail "2. control: [$got] $(( $(starts) - n0 )) starts"

# lost <label> <python code that ends its own fork>
lost() {
  got="$(PATH="$T/served:$OLD" python3 -c "import os, socket; die = lambda: os.kill(os.getpid(), 9); $2" 2>"$T/err" </dev/null)"; rc=$?
  [[ $rc != 0 && -s "$T/err" ]] && pass "3. $1: rc $rc and a line on stderr" || fail "3. $1: rc=$rc, stderr [$(cat "$T/err")], answer [$got]"
}
lost "no answer" 'die()'
lost "half an answer" 'socket.socket.sendall = lambda c, b: (c.send(b[:9]), die()); print("x" * 99)'

port="$(<"$T/served/python3.port")"; rm -f "$T/served/python3"
closed() { ! (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; }
wait_event 20 closed && pass "4. its shim removed: the server has ended" || fail "4. the server still answers"
[[ ! -s "$T/served/py-serve.log" ]] || fail "the server logged: $(cat "$T/served/py-serve.log")"
(( fails == 0 )) || { echo "$fails failure(s)"; exit 1; }
