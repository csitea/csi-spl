#!/usr/bin/env bash
# cdp-port.sh — pick a free Chromium DevTools (CDP) port for a browser seat,
# or check the one the caller names (SPL-8931).
#
# Why: 2026-12-21 a seat started Chromium with --remote-debugging-port=9355
# while another seat's Chromium already listened on 127.0.0.1:9355. The new
# browser bound only [::1]:9355, so its GET http://127.0.0.1:9355/json/list
# read the OTHER seat's tabs: one seat could drive another seat's browser and
# its signed-in profile by accident. A port is therefore free only when
# nothing listens on it on 127.0.0.1 AND on [::1] (a wildcard 0.0.0.0 / [::]
# listener, or a v4-mapped ::ffff:127.0.0.1 one, holds it too).
#
# Usage:
#   cdp-port.sh          print the first free port in MIN..MAX, exit 0
#   cdp-port.sh <port>   print <port> and exit 0 when it is free; else one
#                        ERROR line naming the address and the holder pid
#                        (when readable) and exit 2
#   a seat launch:  PORT=$(cdp-port.sh) || exit 1
#                   chromium --remote-debugging-port="$PORT" ...
#
# Exit codes: 0 free (port on stdout), 2 the named port is held, 3 no free
# port in the range, 4 a bad argument, 5 the IPv4 table is unreadable (fail
# closed: a port that cannot be checked is never handed out).
#
# It reads the kernel's listen tables (/proc/net/tcp, /proc/net/tcp6) and
# never binds, connects to or probes a port, so it cannot disturb a live
# browser, and it needs neither ss nor lsof. No tcp6 table means IPv6 is off:
# nothing can listen on [::1], so that half counts as free (one INFO line on
# stderr).
#
# Env:
#   MCP_BOT_CDP_PORT_MIN   first port of the pick range (default 9300)
#   MCP_BOT_CDP_PORT_MAX   last port of the pick range (default 9399)
#   MCP_BOT_CDP_PROC_NET   the listen tables' dir (default /proc/net; tests)
#   MCP_BOT_CDP_PROC       the /proc used to name a holder pid (default /proc)
set -uo pipefail

PROC_NET="${MCP_BOT_CDP_PROC_NET:-/proc/net}"
PROC="${MCP_BOT_CDP_PROC:-/proc}"
PMIN="${MCP_BOT_CDP_PORT_MIN:-9300}"
PMAX="${MCP_BOT_CDP_PORT_MAX:-9399}"

err() { printf 'ERROR: cdp-port: %s\n' "$*" >&2; }

_is_port() { [[ "$1" =~ ^[0-9]{1,5}$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }

# _listeners FILE KIND -> "<port-dec> <inode> <addr-label>" per LISTEN socket
# on a loopback or wildcard address. KIND is 4 or 6.
_listeners() {
  local file="$1" kind="$2"
  awk -v kind="$kind" '
    function hex(h,   i, n) {
      n = 0
      for (i = 1; i <= length(h); i++) n = n * 16 + index("0123456789ABCDEF", substr(h, i, 1)) - 1
      return n
    }
    NR == 1 { next }
    $4 != "0A" { next }
    {
      split($2, a, ":"); addr = toupper(a[1]); port = hex(toupper(a[2]))
      label = ""
      if (kind == 4) {
        if (addr == "0100007F") label = "127.0.0.1"
        else if (addr == "00000000") label = "0.0.0.0"
      } else {
        if (addr == "00000000000000000000000001000000") label = "[::1]"
        else if (addr == "00000000000000000000000000000000") label = "[::]"
        else if (addr == "0000000000000000FFFF00000100007F") label = "[::ffff:127.0.0.1]"
      }
      if (label != "") print port, $10, label
    }' "$file"
}

# _holder INODE -> "pid <n> (<comm>)" or "pid not readable"
_holder() {
  local inode="$1" fd pid comm
  if [ "$inode" != 0 ]; then
    for fd in "$PROC"/[0-9]*/fd/*; do
      [ "$(readlink "$fd" 2>/dev/null)" = "socket:[$inode]" ] || continue
      pid=${fd#"$PROC"/}; pid=${pid%%/*}
      comm=$(cat "$PROC/$pid/comm" 2>/dev/null || echo '?')
      printf 'pid %s (%s)' "$pid" "$comm"; return 0
    done
  fi
  printf 'pid not readable'
}

# _table -> every loopback/wildcard listener of both families; rc 5 when the
# IPv4 table is unreadable
_table() {
  if [ ! -r "$PROC_NET/tcp" ]; then
    err "cannot read $PROC_NET/tcp: refusing to hand out an unchecked port"
    return 5
  fi
  _listeners "$PROC_NET/tcp" 4
  if [ -r "$PROC_NET/tcp6" ]; then
    _listeners "$PROC_NET/tcp6" 6
  else
    printf 'INFO: cdp-port: no %s/tcp6 (IPv6 off): [::1] counts as free\n' "$PROC_NET" >&2
  fi
}

# _check PORT TABLE -> rc 0 free; rc 2 held, with the ERROR line
_check() {
  local want="$1" table="$2" port inode label
  while read -r port inode label; do
    if [ -z "$port" ] || [ "$port" != "$want" ]; then continue; fi
    err "port $want is held on $label by $(_holder "$inode"); pick another (run cdp-port.sh with no argument)"
    return 2
  done <<< "$table"
  return 0
}

main() {
  local table rc p
  if [ $# -gt 1 ]; then err "usage: cdp-port.sh [port]"; return 4; fi
  if [ $# -eq 1 ] && ! _is_port "$1"; then err "not a port: '$1'"; return 4; fi
  if ! _is_port "$PMIN" || ! _is_port "$PMAX" || [ "$PMIN" -gt "$PMAX" ]; then
    err "bad range MCP_BOT_CDP_PORT_MIN=$PMIN MCP_BOT_CDP_PORT_MAX=$PMAX"; return 4
  fi
  table=$(_table); rc=$?
  [ "$rc" = 0 ] || return "$rc"
  if [ $# -eq 1 ]; then
    _check "$1" "$table" || return 2
    printf '%s\n' "$1"; return 0
  fi
  for ((p = PMIN; p <= PMAX; p++)); do
    if _check "$p" "$table" 2>/dev/null; then printf '%s\n' "$p"; return 0; fi
  done
  err "no free port in $PMIN..$PMAX on both 127.0.0.1 and [::1]"
  return 3
}

main "$@"
