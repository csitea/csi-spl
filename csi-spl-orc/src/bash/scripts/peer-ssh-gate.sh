#!/usr/bin/env bash
# peer-ssh-gate.sh <from-box> - the forced command of a peer box's key
# (SPL-1766): do_box_peer_ssh_grant installs that key in this box's agent
# user's authorized_keys as
#   from="127.0.0.1,::1",restrict,command="bash <this file> <from-box>" <key>
# so whatever the peer asks for arrives here in SSH_ORIGINAL_COMMAND, and only
# the verbs below run. No shell, no pty, no forwarding (restrict).
#   ping       - "pong <user>@<box tag> from <from-box>"
#   lease      - the dispatch lease line (<spool root>/dispatch/lease)
#   relay <id> - one line per Playwright relay of that seat:
#                "relay <id> port=<n> started=<utc> connections=<n>"; port=none
#                when it runs none, port=unknown when it cannot be read
#   state <id> - "state <id> alive=yes|no state=working|idle|unknown
#                tool=<name>|- last_output_s=<n>|-"
# relay and state (SPL-7751) are read-only and answer only for a seat listed in
# <spool root>/dispatch/peer-gate-allow (PEER_GATE_ALLOW): one id per line, #
# starts a comment; no file or no line = refused. Never list a finance seat,
# and drop a seat's line when it retires (ids are used again). Neither prints
# pane text, an argv, a token or a connect URL.
# Anything else: "refused" on stderr, exit 3. Every call goes to syslog
# (tag spl-peer-ssh) when logger is there.
set -uo pipefail
export LC_ALL=C
PATH="${PATH:-/usr/bin:/bin}:/usr/sbin:/sbin"
from="${1:-?}"
req="${SSH_ORIGINAL_COMMAND:-}"
root="${SPOOL_ROOT:-/var/spool-hub}"
allow="${PEER_GATE_ALLOW:-$root/dispatch/peer-gate-allow}"
tag="$(sed -n 's/^SPOOL_BOX_TAG=\([a-z0-9-]*\)$/\1/p' "$root/box.env" 2>/dev/null | tail -n1)"

note() { command -v logger >/dev/null 2>&1 && logger -t spl-peer-ssh -- "from=$from $*"; return 0; }

refuse() {  # WHY: one line, whatever bytes the peer sent
  local shown="${req:0:80}"
  shown="${shown//[^[:print:]]/?}"
  note "refused: $shown"
  echo "peer-ssh-gate: refused '$shown' ($1)" >&2
  exit 3
}

allowed() { sed 's/#.*//; s/[[:space:]]//g' "$allow" 2>/dev/null | grep -xF -- "$1" >/dev/null; }

# ID -> the pid of its agent CLI, only while that very process still runs
seat_pid() {
  local pid start stat
  read -r pid start < <(jq -r '"\(.pid // "") \(.proc_start // "")"' "$root/agents/$1.json" 2>/dev/null)
  [[ "${pid:-}" =~ ^[1-9][0-9]*$ ]] || return 1
  stat="$(cat "/proc/$pid/stat" 2>/dev/null)" || return 1
  stat="$(awk '{ print $1, $20 }' <<<"${stat##*) }")"
  [[ "${stat%% *}" != Z && "${stat#* }" == "${start:-}" ]] && echo "$pid"
}

# PID -> the pids below it whose argv is a Playwright MCP server
relay_pids() {
  local p
  while read -r p; do
    cat "/proc/$p/cmdline" 2>/dev/null | tr '\0' ' ' | grep -E 'playwright-mcp|@playwright/mcp' >/dev/null && echo "$p"
  done < <(ps -eo pid=,ppid= | awk -v top="$1" '
    { kids[$2] = kids[$2] " " $1 }
    END { q[n = 1] = top
          for (i = 1; i <= n; i++) { m = split(kids[q[i]], k, " "); for (j = 1; j <= m; j++) { q[++n] = k[j]; print k[j] } } }')
}

# PID -> the lines of its listening sockets; another user's need sudo
listeners() {
  local ss=(ss)
  [[ "$(stat -c %u "/proc/$1" 2>/dev/null)" == "$(id -u)" ]] || ss=(sudo -n ss)
  "${ss[@]}" -Hltnp 2>/dev/null | awk -v p="pid=$1," 'index($0, p)'
  return "${PIPESTATUS[0]}"
}

relay_of() {  # ID
  local id="$1" pid p rows port n since found=0 blind=0
  pid="$(seat_pid "$id")" || { echo "relay $id port=none started=- connections=0"; return; }
  while read -r p; do
    rows="$(listeners "$p")" || { blind=1; continue; }
    since="$(date -u -d "$(ps -o lstart= -p "$p" 2>/dev/null)" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
    while read -r port; do
      n="$(ss -Htn state established "sport = :$port" 2>/dev/null | grep -c .)"
      echo "relay $id port=$port started=${since:--} connections=$n"; found=1
    done < <(awk '{ sub(/.*:/, "", $4); if ($4 ~ /^[0-9]+$/) print $4 }' <<<"$rows" | sort -un)
  done < <(relay_pids "$pid")
  (( found )) && return
  if (( blind )); then echo "relay $id port=unknown started=- connections=-"
  else echo "relay $id port=none started=- connections=0"; fi
}

state_of() {  # ID
  local id="$1" pid alive=no st=unknown tool=- hb_pid raw t at age=-
  # heartbeat.json is written by the seat's own hooks (spec 093); an agy seat has none
  IFS='|' read -r hb_pid raw t at < <(jq -r '[.pid, .state, .tool, .progress_ts] | map(. // "" | tostring | gsub("[|\\s]"; "")) | join("|")' \
    "$root/$id/heartbeat.json" 2>/dev/null)
  if pid="$(seat_pid "$id")"; then
    alive=yes
    if [[ "${hb_pid:-}" == "$pid" ]]; then  # not one an earlier session left
      case "${raw:-}" in
        in-tool) st=working; tool="${t//[^A-Za-z0-9_.-]/}"; tool="${tool:0:64}"; tool="${tool:--}" ;;
        working) st=working ;;
        idle|starting) st=idle ;;
      esac
    fi
  fi
  [[ "${at:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]] && at="$(date -u -d "$at" +%s 2>/dev/null)" && age=$(( $(date +%s) - at ))
  echo "state $id alive=$alive state=$st tool=$tool last_output_s=$age"
}

case "$req" in
  ping)
    note "ok ping"
    echo "pong $(id -un)@${tag:-?} from $from" ;;
  lease)
    note "ok lease"
    cat "$root/dispatch/lease" ;;
  relay\ *|state\ *)
    verb="${req%% *}" id="${req#* }"
    [[ "$id" =~ ^[acgmq]-[0-9]{3}$ ]] || refuse "usage: $verb <id>, one seat id"
    allowed "$id" || refuse "$id is not on this box's allow-list"
    note "ok $verb $id"
    "${verb}_of" "$id" ;;
  *)
    refuse "allowed: ping, lease, relay <id>, state <id>" ;;
esac
