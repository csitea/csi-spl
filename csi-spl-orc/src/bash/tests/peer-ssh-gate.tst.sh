#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7751 - the read-only verbs `relay <id>` and `state <id>` of
#          peer-ssh-gate.sh (ping and lease: reverse-tunnel.tst.sh, 8).
#          Offline, on its own spool root. The seat is a real process tree: a
#          fake agent whose child, named like the Playwright MCP server and
#          with a token and a connect URL in its argv, listens on a port.
#   1. relay: port, start time and connection count of a listed seat
#   2. state: working + tool, idle, dead, another session's heartbeat, none
#   3. refused (exit 3): not listed, no allow-list, a commented id, a bad id,
#      extra words, a second line
#   4. no token, connect URL or argv in any output or syslog line; one syslog
#      line per call
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # rc, port and conn are read inside the check strings (eval)
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
check() { if eval "$2"; then pass "$1"; else fail "$1"; sed 's/^/    /' "$T/o"; fi; }

GATE="${PEER_GATE_UNDER_TEST:-$PROJ_ROOT/src/bash/scripts/peer-ssh-gate.sh}"
R="$T/spool"
SECRET=tok-5e3c7e7
mkdir -p "$R/dispatch" "$R/agents" "$R/c-701" "$R/c-702" "$R/c-703" "$T/stub"
printf 'SPOOL_BOX_TAG=hub1\n' >"$R/box.env"
printf '# seats a peer may read\nc-701\nc-703  # no process\n#c-704\n' >"$R/dispatch/peer-gate-allow"
printf '#!/bin/sh\necho "$*" >>"%s/syslog"\n' "$T" >"$T/stub/logger"
chmod +x "$T/stub/logger"
: >"$T/syslog"; : >"$T/all"

gate() {
  env PATH="$T/stub:$PATH" SPOOL_ROOT="$R" SSH_ORIGINAL_COMMAND="$1" bash "$GATE" sat >"$T/o" 2>&1
  rc=$?; cat "$T/o" >>"$T/all"; return "$rc"
}
start_of() { awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$1/stat"; }
agent() { printf '{"id":"%s","pid":%s,"proc_start":"%s"}\n' "$1" "$2" "$3" >"$R/agents/$1.json"; }
beat() {  # ID PID STATE TOOL-JSON SECONDS-AGO
  printf '{"pid":%s,"state":"%s","tool":%s,"progress_ts":"%s"}\n' "$2" "$3" "$4" \
    "$(date -u -d "@$(( $(date +%s) - $5 ))" +%Y-%m-%dT%H:%M:%SZ)" >"$R/$1/heartbeat.json"
}

# the relay: listens, holds one client of its own, ends when its stdin closes
cat >"$T/playwright-mcp" <<'PY'
import os, socket, sys
s = socket.create_server(("127.0.0.1", 0))
c = socket.create_connection(s.getsockname()); a = s.accept()
with open(sys.argv[1] + ".tmp", "w") as f: f.write(str(s.getsockname()[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
sys.stdin.read()
PY
mkfifo "$T/hold"
bash -c 'python3 "$1/playwright-mcp" "$1/port" --extension "--token=$2" "ws://127.0.0.1/extension/$2" <"$1/hold"; :' seat "$T" "$SECRET" &
SEAT=$!
exec 7>"$T/hold"
wait_event 20 test -s "$T/port" || fail "0. the fixture relay did not start"
port="$(cat "$T/port" 2>/dev/null)"
agent c-701 "$SEAT" "$(start_of "$SEAT")"
agent c-703 "$SEAT" 1

# --- 1. relay
gate "relay c-701"
check "1. relay: port, start time, 1 connection" '[[ $rc == 0 ]] && grep -qxE "relay c-701 port=$port started=20[0-9-]{8}T[0-9:]{8}Z connections=1" "$T/o"'
gate "relay c-703"
check "1. relay: a pid that is now another process is not the seat" '[[ $rc == 0 ]] && grep -qx "relay c-703 port=none started=- connections=0" "$T/o"'
agent c-703 "$$" "$(start_of "$$")"; gate "relay c-703"
check "1. relay: a process that ends during the read (the gate's own ps) adds no line" '[[ $rc == 0 && $(wc -l <"$T/o") == 1 ]] && grep -q "^relay c-703 port=$port " "$T/o"'
agent c-703 "$SEAT" 1

# --- 2. state
beat c-701 "$SEAT" in-tool '"Bash"' 40; gate "state c-701"
check "2. in a tool: working, its name, the seconds" '[[ $rc == 0 ]] && grep -qxE "state c-701 alive=yes state=working tool=Bash last_output_s=4[0-9]" "$T/o"'
beat c-701 "$SEAT" working null 3; gate "state c-701"
check "2. between tools: working, no tool" 'grep -qE "^state c-701 alive=yes state=working tool=- last_output_s=[0-9]+$" "$T/o"'
beat c-701 "$SEAT" idle null 3; gate "state c-701"
check "2. idle" 'grep -qE "alive=yes state=idle tool=- " "$T/o"'
beat c-701 "$SEAT" in-tool '"x ws://h/z\nstate c-702|y"' 3; gate "state c-701"
check "2. a crafted tool name stays one word on one line" '[[ $(wc -l <"$T/o") == 1 ]] && grep -qE " tool=[A-Za-z0-9_.-]+ last_output_s=" "$T/o" && ! grep -q "://" "$T/o"'
beat c-701 1 in-tool '"Bash"' 3; gate "state c-701"
check "2. an earlier session's heartbeat: unknown, no tool" 'grep -qE "alive=yes state=unknown tool=- " "$T/o"'
beat c-703 "$SEAT" in-tool '"Bash"' 3; gate "state c-703"
check "2. a dead seat: alive=no, no tool" 'grep -qE "^state c-703 alive=no state=unknown tool=- " "$T/o"'
rm "$R/c-701/heartbeat.json"; gate "state c-701"
check "2. no heartbeat: unknown" '[[ $rc == 0 ]] && grep -qx "state c-701 alive=yes state=unknown tool=- last_output_s=-" "$T/o"'

# --- 3. refused
agent c-702 "$SEAT" "$(start_of "$SEAT")"
for v in relay state; do
  for bad in "$v c-702" "$v c-704" "$v" "$v " "$v C-701" "$v c-7011" "$v b-701" "$v ../c-701" "$v c-701 x" "$v  c-701" "$v c-701;id" "$v c-701"$'\n'"id"; do
    gate "$bad"
    check "3. refused (exit 3), one line: ${bad@Q}" '[[ $rc == 3 && $(wc -l <"$T/o") == 1 ]] && grep -q "^peer-ssh-gate: refused " "$T/o"'
  done
  mv "$R/dispatch/peer-gate-allow" "$T/allow"; gate "$v c-701"
  check "3. no allow-list: $v refused" '[[ $rc == 3 ]] && grep -q "not on this box" "$T/o"'
  mv "$T/allow" "$R/dispatch/peer-gate-allow"
done

# --- 4. nothing leaks, one syslog line per call
gate "relay c-701"
check "4. no token, connect URL or argv in any output or syslog line" '! grep -qE "$SECRET|://|--token|--extension" "$T/all" "$T/syslog"'
check "4. CONTROL: the relay process does carry the token" 'tr "\0" " " <"/proc/$(pgrep -P "$SEAT")/cmdline" | grep -q -- "--token=$SECRET"'
: >"$T/syslog"; gate "state c-701"; gate "state c-702"; gate "relay c-701"$'\n'"x"
check "4. one syslog line per call: ok, refused, refused" '[[ $(wc -l <"$T/syslog") == 3 ]] && grep -q "from=sat ok state c-701$" "$T/syslog" && [[ $(grep -c "from=sat refused: " "$T/syslog") == 2 ]]'

exec 7>&-
wait "$SEAT" 2>/dev/null
[[ $fails -eq 0 ]] && echo "peer-ssh-gate: ALL PASS" || echo "peer-ssh-gate: $fails FAIL"
exit "$fails"
