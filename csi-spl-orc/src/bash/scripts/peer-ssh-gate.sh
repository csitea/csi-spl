#!/usr/bin/env bash
# peer-ssh-gate.sh <from-box> - the forced command of a peer box's key
# (SPL-1766): do_box_peer_ssh_grant installs that key in this box's agent
# user's authorized_keys as
#   from="127.0.0.1,::1",restrict,command="bash <this file> <from-box>" <key>
# so whatever the peer asks for arrives here in SSH_ORIGINAL_COMMAND, and only
# the verbs below run. No shell, no pty, no forwarding (restrict).
#   ping        - "pong <user>@<box tag> from <from-box>"
#   lease       - the dispatch lease line (<spool root>/dispatch/lease)
#   state <id>  - one line: alive, working|idle, the running tool, seconds
#                 since the seat's last output, from its heartbeat (SPL-7751)
#   relay <id>  - one line per Playwright extension relay of the seat: pid,
#                 port, start time, established connections (SPL-7751)
# state and relay read ONLY seats listed in <spool root>/dispatch/peer-gate.allow
# (one id per line, # comments); no file = every id refused. They never print
# pane text, a file's content, a token or a connect URL.
# Anything else: "refused" on stderr, exit 3. Every call goes to syslog
# (tag spl-peer-ssh) when logger is there.
set -uo pipefail
from="${1:-?}"
req="${SSH_ORIGINAL_COMMAND:-}"
root="${SPOOL_ROOT:-/var/spool-hub}"
tag="$(sed -n 's/^SPOOL_BOX_TAG=\([a-z0-9-]*\)$/\1/p' "$root/box.env" 2>/dev/null | tail -n1)"
# the relay runs as another user: its listening socket is read through sudo
ss_cmd="${PEER_GATE_SS:-sudo -n ss}"

note() { command -v logger >/dev/null 2>&1 && logger -t spl-peer-ssh -- "from=$from $*"; return 0; }
refuse() {
  note "refused: ${req:0:80}${1:+ ($1)}"
  echo "peer-ssh-gate: refused '${req:0:80}'${1:+: $1} (allowed: ping, lease, state <id>, relay <id>)" >&2
  exit 3
}

# seat_id <verb>: the one id after the verb, well formed and on the allow-list
seat_id() {
  local id="${req#"$1" }"
  [[ "$id" =~ ^[a-z]-[0-9]{3}$ ]] || refuse "bad id"
  grep -qxF -- "$id" <(sed 's/#.*//; s/[[:space:]]//g' "$root/dispatch/peer-gate.allow" 2>/dev/null) || refuse "id not allowed"
  printf '%s' "$id"
}

# hb <id> <field>: one field of the seat's heartbeat, "-" when absent
hb() {
  python3 -I -c 'import json,sys
try: v=json.load(open(sys.argv[1])).get(sys.argv[2])
except Exception: v=None
print("-" if v in (None,"") else v)' "$root/$1/heartbeat.json" "$2"
}

iso_age() { local t; t="$(date -u -d "$1" +%s 2>/dev/null)" || { echo -; return; }; echo $(( $(date +%s) - t )); }

do_state() {
  local id pid alive=0
  id="$(seat_id state)" || exit 3
  pid="$(hb "$id" pid)"
  [[ "$pid" =~ ^[0-9]+$ ]] && ps -p "$pid" >/dev/null 2>&1 && alive=1
  note "ok state $id"
  echo "state $id alive=$alive state=$(hb "$id" state) tool=$(hb "$id" tool) since_output_s=$(iso_age "$(hb "$id" progress_ts)")"
}

do_relay() {
  local id pid p port n started found=0
  id="$(seat_id relay)" || exit 3
  pid="$(hb "$id" pid)"
  note "ok relay $id"
  [[ "$pid" =~ ^[0-9]+$ ]] || { echo "relay $id none (no seat pid)"; return 0; }
  # every descendant of the seat's agent process that is an extension relay
  for p in $(ps -eo pid=,ppid= | awk -v root="$pid" '
      { kid[$2]=kid[$2] " " $1 }
      END { q[1]=root; n=1; for (i=1; i<=n; i++) { split(kid[q[i]], k, " "); for (j in k) { q[++n]=k[j]; print k[j] } } }'); do
    ps -o args= -p "$p" 2>/dev/null | grep -E 'playwright-mcp .*--extension' >/dev/null || continue
    [[ "$(ps -o comm= -p "$p" 2>/dev/null)" == node ]] || continue
    port="$($ss_cmd -tlnpH 2>/dev/null | grep -F "pid=$p," | awk 'NR==1 {sub(/.*:/, "", $4); print $4}')"
    [[ -n "$port" ]] || continue
    n="$(ss -tnH state established "( sport = :$port )" 2>/dev/null | wc -l)"
    started="$(date -u -d "$(TZ=UTC ps -o lstart= -p "$p")" +%FT%TZ 2>/dev/null || echo -)"
    echo "relay $id pid=$p port=$port started=$started connections=$n"
    found=1
  done
  (( found )) || echo "relay $id none"
}

case "$req" in
  ping)
    note "ok ping"
    echo "pong $(id -un)@${tag:-?} from $from" ;;
  lease)
    note "ok lease"
    cat "$root/dispatch/lease" ;;
  state\ *) do_state ;;
  relay\ *) do_relay ;;
  *) refuse ;;
esac
