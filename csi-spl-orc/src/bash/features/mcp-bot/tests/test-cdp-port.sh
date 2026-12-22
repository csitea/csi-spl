#!/usr/bin/env bash
# test-cdp-port.sh — scripts/cdp-port.sh hands a browser seat a CDP port only
# when nothing listens on it on 127.0.0.1 AND on [::1], and refuses a named
# port held on either (SPL-8931).
#
# Live part: the listeners are this test's own python processes on ephemeral
# ports (port 0), stopped by their own pid at exit. No browser is started and
# no other process's port is touched. Table part: fixture /proc/net dirs for
# the wildcard, v4-mapped, IPv6-off and unreadable-table cases.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.inc.sh"
t_sandbox
CDP="$T_SCRIPTS/cdp-port.sh"
T_PIDS=""

# _listen ADDR FAMILY -> starts a listener on ADDR:0, prints "<pid> <port>"
_listen() {
  local out="$T_TMP/listen.$RANDOM" pid
  python3 -c '
import socket, sys, time
fam = socket.AF_INET6 if sys.argv[2] == "6" else socket.AF_INET
s = socket.socket(fam, socket.SOCK_STREAM)
if fam == socket.AF_INET6:
    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
s.bind((sys.argv[1], 0)); s.listen(1)
open(sys.argv[3] + ".tmp", "w").write(str(s.getsockname()[1]))
import os; os.rename(sys.argv[3] + ".tmp", sys.argv[3])
time.sleep(300)
' "$1" "$2" "$out" &
  pid=$!
  for _ in $(seq 1 50); do [ -s "$out" ] && break; sleep 0.1; done
  printf '%s %s\n' "$pid" "$(cat "$out" 2>/dev/null)"
}

# _free_port -> a port nothing listens on right now (bound then closed)
_free_port() {
  python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

# ── live listeners ──────────────────────────────────────────────────────────
read -r P4 PORT4 < <(_listen 127.0.0.1 4)
T_PIDS="$T_PIDS $P4"   # _listen runs in a subshell: the pid is kept here
out=$("$CDP" "$PORT4" 2>&1); rc=$?
eq  "held on 127.0.0.1 only: refused (rc 2)" 2 "$rc"
has "held on 127.0.0.1 only: names the address" "held on 127.0.0.1" "$out"
has "held on 127.0.0.1 only: names the holder pid" "pid $P4 (python3)" "$out"
eq  "held on 127.0.0.1 only: one line" 1 "$(printf '%s\n' "$out" | grep -c .)"

if [ -r /proc/net/tcp6 ] && python3 -c 'import socket; s=socket.socket(socket.AF_INET6); s.bind(("::1",0))' 2>/dev/null; then
  read -r P6 PORT6 < <(_listen ::1 6)
  T_PIDS="$T_PIDS $P6"
  out=$("$CDP" "$PORT6" 2>&1); rc=$?
  eq  "held on [::1] only: refused (rc 2)" 2 "$rc"
  has "held on [::1] only: names the address and pid" "held on [::1] by pid $P6" "$out"
else
  echo "SKIP - [::1] live listener: IPv6 is off on this box (the table cases cover it)"
fi

out=$(MCP_BOT_CDP_PORT_MIN="$PORT4" MCP_BOT_CDP_PORT_MAX="$PORT4" "$CDP" 2>&1); rc=$?
eq  "pick: a range of one held port has no free port (rc 3)" 3 "$rc"
has "pick: says so" "no free port in $PORT4..$PORT4" "$out"

FREE=$(_free_port)
out=$("$CDP" "$FREE" 2>/dev/null); rc=$?
eq "free port: accepted (rc 0)" 0 "$rc"
eq "free port: printed" "$FREE" "$out"

# ── fixture tables ──────────────────────────────────────────────────────────
HDR4='  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode'
# _row ADDR PORTHEX INODE -> one LISTEN row
_row() { printf '   0: %s:%s 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 %s 1\n' "$1" "$2" "$3"; }
_fx() {  # DIR: makes an empty tcp and tcp6 table
  mkdir -p "$1"; printf '%s\n' "$HDR4" > "$1/tcp"; printf '%s\n' "$HDR4" > "$1/tcp6"
}
FX="$T_TMP/net"; _fx "$FX"
# 9300 = 0x2454 on 127.0.0.1, 9301 = 0x2455 on [::1]; 9303 = 0x2457 on 127.0.0.2
_row 0100007F 2454 0 >> "$FX/tcp"
_row 00000000000000000000000001000000 2455 0 >> "$FX/tcp6"
_row 0200007F 2457 0 >> "$FX/tcp"
fx() { MCP_BOT_CDP_PROC_NET="$1" MCP_BOT_CDP_PROC="$T_TMP/noproc" "${@:2}"; }

out=$(fx "$FX" env MCP_BOT_CDP_PORT_MIN=9300 MCP_BOT_CDP_PORT_MAX=9310 "$CDP" 2>/dev/null)
eq "pick skips a port held on 127.0.0.1 and one held on [::1]" 9302 "$out"
out=$(fx "$FX" "$CDP" 9300 2>&1); rc=$?
eq  "table: 9300 on 127.0.0.1 refused" 2 "$rc"
has "table: unreadable holder is said" "by pid not readable" "$out"
fx "$FX" "$CDP" 9301 >/dev/null 2>&1; eq "table: 9301 on [::1] refused" 2 "$?"
fx "$FX" "$CDP" 9303 >/dev/null 2>&1; eq "table: 127.0.0.2 does not hold 127.0.0.1" 0 "$?"

W="$T_TMP/wild"; _fx "$W"
_row 00000000 2454 0 >> "$W/tcp"
_row 00000000000000000000000000000000 2455 0 >> "$W/tcp6"
_row 0000000000000000FFFF00000100007F 2456 0 >> "$W/tcp6"
fx "$W" "$CDP" 9300 >/dev/null 2>&1; eq "wildcard 0.0.0.0 holds it" 2 "$?"
fx "$W" "$CDP" 9301 >/dev/null 2>&1; eq "wildcard [::] holds it" 2 "$?"
fx "$W" "$CDP" 9302 >/dev/null 2>&1; eq "v4-mapped ::ffff:127.0.0.1 holds it" 2 "$?"

# a non-LISTEN row (st 01, established) on the port does not hold it
E="$T_TMP/est"; _fx "$E"
_row 0100007F 2454 0 | sed 's/ 0A / 01 /' >> "$E/tcp"
fx "$E" "$CDP" 9300 >/dev/null 2>&1; eq "an established socket does not hold it" 0 "$?"

# ── failure paths ───────────────────────────────────────────────────────────
N6="$T_TMP/no6"; _fx "$N6"; rm -f "$N6/tcp6"
out=$(fx "$N6" "$CDP" 9300 2>&1); rc=$?
eq  "IPv6 off (no tcp6): named fail-open, port free" 0 "$rc"
has "IPv6 off: says so" "INFO: cdp-port: no $N6/tcp6 (IPv6 off)" "$out"

N4="$T_TMP/no4"; mkdir -p "$N4"
out=$(fx "$N4" "$CDP" 9300 2>&1); rc=$?
eq  "no tcp table: fail closed (rc 5)" 5 "$rc"
has "no tcp table: says why" "refusing to hand out an unchecked port" "$out"

# no ss or lsof on PATH: only the tools the helper needs
NB="$T_TMP/nobin"; mkdir -p "$NB"
for t in awk cat readlink; do ln -s "$(command -v "$t")" "$NB/$t"; done
out=$(PATH="$NB" MCP_BOT_CDP_PROC_NET="$FX" /bin/bash "$CDP" 9302 2>/dev/null); rc=$?
eq "no ss/lsof on PATH: a free fixture port is accepted" "0 9302" "$rc $out"
PATH="$NB" MCP_BOT_CDP_PROC_NET="$FX" /bin/bash "$CDP" 9300 >/dev/null 2>&1
eq "no ss/lsof on PATH: a held fixture port is refused" 2 "$?"

"$CDP" 70000 >/dev/null 2>&1; eq "bad port refused (rc 4)" 4 "$?"
"$CDP" 93a >/dev/null 2>&1;   eq "non-numeric port refused (rc 4)" 4 "$?"
"$CDP" 1 2 >/dev/null 2>&1;   eq "two args refused (rc 4)" 4 "$?"
MCP_BOT_CDP_PORT_MIN=9400 MCP_BOT_CDP_PORT_MAX=9300 "$CDP" >/dev/null 2>&1
eq "inverted range refused (rc 4)" 4 "$?"

t_done
