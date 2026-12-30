#!/usr/bin/env bash
# spool-topic-kind.sh — is a topic uuid an OWNER topic? spool-send.sh asks it,
# as the box user, before an agent message goes out on a --task uuid.
#
#   spool-topic-kind.sh [--spool-root <dir>] [--workspaces] <task uuid>
#
# --workspaces (SPL-9384): stdout is each workspace whose desk said "owner",
# one slug per line, exit 0; none: no output, exit 3 (unknown). An agent-only
# answer names no workspace: relays go out on another workspace's topic uuid.
# When no desk said "owner" (a box never party to the topic, or not seated in
# its channel, or its opening post is gone), the hub itself is asked
# through the fleet desk for the names of the workspaces that hold it
# (SPL-10081, `spool lane --archived --topic`, topic_workspaces: names only).
#
# stdout: "owner" when the hub holds a message of the topic with a human seat
# (from or to HUM-*) or posted to the channel (to ALL-0) in ANY workspace this
# box has a live desk in: a topic a human reads in the WUI. "agent" when every
# live desk answered rc 0, none saw an owner post, and AT LEAST ONE desk saw
# >=1 row of the topic (all agent-only) that this box did not relay itself.
# "unknown" (exit 3) when every live desk answered rc 0 with 0 rows, or with
# only rows this box relayed: hub-tail uses BoxTaskEnvelopes, so a box that
# was never a party to a topic sees 0 rows with rc 0 and must never call it
# "agent" (SPL-6527), and a box that only ever sent on it sees nothing but its
# own relays (SPL-8521).
# Measured 2026-10-10 on sat's prd desk, n=1313 task uuids of the local spool:
# 156 owner (148 with a HUM-* post, 8 channel-only), 936 agent, 221 not on
# the hub; 0.108 s per lookup. The uuid shape cannot tell them apart: all 156
# owner topics and 913 of the agent ones are v4.
#
# Every workspace, not only the fleet's (SPL-3538): the hub serves a topic
# only to a desk seated in its workspace, so a topic of another workspace
# read "agent" from the fleet desk alone, and 38+ agent relays went out on
# such topic uuids on 2026-10-26 (prd, measured by c-001@sat). The desks are
# asked in parallel, each within the timeout: the fleet tenant's, then every
# other tenant's under the env's desk dir; in each, the desk box
# (SPOOL_DESK_BOX, else lease.conf LEASE_DESK_BOX, else box-desk) first, then
# its other desk boxes: the first with a live sidecar. A tenant with no live
# sidecar is one this box cannot see, and is skipped.
#
# It reads the topic through the desk sidecars, with the desk lookup
# spool-fleet-relay.sh and topic-text.sh make (keep the three in step).
#
# The timeout covers a slow hub, not only a fast one. Measured 2026-10-26, one
# hub-tail per live desk, all in parallel, cap 30 s: a fleet box (11 desks,
# load ~9) n=64 rounds, per answering desk min 0.46 / median 0.66 / max 9.3 s,
# and in 6 rounds every desk's hub-tail gave up by itself at ~10.0 s (exit 1);
# a second box (10 desks) n=24 rounds, min 0.21 / median 0.31 / max 0.51 s.
# The old 1 s default failed open in 7 of 12 back-to-back runs on the first,
# so the default is 12 s: the max seen plus a margin, above hub-tail's own ~10
# s. The desks run in parallel, so one lookup waits at most about that long.
#
# Exit codes: 0 answered (owner or agent); 2 usage; 3 cannot tell, unless a
# desk said owner: no desk or no live sidecar for the fleet tenant, a live
# desk gave no hub answer within SPOOL_TOPIC_KIND_TIMEOUT s (default 12), or
# every live desk returned 0 rows (stdout: "unknown").
set -uo pipefail

ROOT="${SPOOL_ROOT:-/var/spool-hub}" TASK="" WSLIST=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --spool-root) [ "$#" -ge 2 ] || exit 2; ROOT="$2"; shift 2 ;;
    --workspaces) WSLIST=1; shift ;;
    *) [ -z "$TASK" ] || exit 2; TASK="$1"; shift ;;
  esac
done
[[ "$TASK" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || exit 2

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
# shellcheck source=../lib/desk-root.inc.sh
. "$_here/../lib/desk-root.inc.sh"
BOXENV="${SPOOL_BOX_ENV:-$ROOT/box.env}" LCONF="$ROOT/dispatch/lease.conf"
ENVN="${SPOOL_FLEET_ENV:-$(spool_box_kv "$BOXENV" SPOOL_FLEET_ENV)}"; ENVN="${ENVN:-$(spool_box_kv "$LCONF" LEASE_ENV)}"
TENANT="${SPOOL_FLEET_TENANT:-$(spool_box_kv "$BOXENV" SPOOL_FLEET_TENANT)}"; TENANT="${TENANT:-$(spool_box_kv "$LCONF" LEASE_TENANT)}"
BOX="${SPOOL_DESK_BOX:-$(spool_box_kv "$BOXENV" SPOOL_DESK_BOX)}"; BOX="${BOX:-$(spool_box_kv "$LCONF" LEASE_DESK_BOX)}"; BOX="${BOX:-box-desk}"
NAME_RX='^[a-z0-9][a-z0-9-]{0,31}$'
[[ "$ENVN" =~ ^(dev|prd|self)$ && "$TENANT" =~ $NAME_RX && "$BOX" =~ $NAME_RX ]] || exit 3
STATE="${SPOOL_FLEET_STATE_ROOT:-$(spool_desk_root "$(getent passwd "$(id -un)" | cut -d: -f6)" "$BOXENV")}" || exit 3
DESKS="$STATE/$ENVN/desk"
BIN="${SPOOL_FLEET_BIN:-$STATE/$ENVN/bin/spool}"
[ -x "$BIN" ] || BIN="${SPOOL_BIN:-spool}"

# The live sidecar pid of TENANT's first desk box that has one; 1 = none.
live_sidecar() {  # TENANT
  local d pid
  for d in "$DESKS/$1/$BOX" "$DESKS/$1"/*; do
    pid="$(cat "$d/spool/.hub/hub-run.pid" 2>/dev/null)"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline" | grep ' hub-run' >/dev/null || continue
    echo "$pid"; return 0
  done
  return 1
}

# The topic's kind in one sidecar's workspace: owner | agent | unknown (0 rows,
# or only rows this box relayed itself); 3 = no answer (timeout, hub error,
# corrupt JSON).
#
# Own relays prove nothing (SPL-8521): hub-tail shows a box only the rows it
# sent, was sent or was delivered, so a box that never received a row of an
# owner topic sees just the rows it relayed there. Measured 2026-12-19 on
# a second fleet box (prd, fleet workspace): owner topic 8f048051 read "agent" from
# its 9 own relays of 2026-12-18 (one lane to the three dispatch seats), and
# every one went out with no WARN. A relayed row opens with
# "from_agent: <ID>@<box>" (spool-fleet-relay.sh); the ones naming this
# sidecar's box are skipped when telling agent from unknown, never when
# looking for an owner row.
desk_env() {  # PID -> envv, box
  local e
  envv=() box=""
  while IFS= read -r -d '' e; do
    case "${e%%=*}" in
      SPOOL_ROOT|SPOOL_KEYS_DIR|SPOOL_PINS_DIR|SPOOL_BOX_ID|SPOOL_HUB_URL|SPOOL_TENANT|SPOOL_MSG_VERSION) envv+=("$e") ;;
    esac
    [ "${e%%=*}" = SPOOL_BOX_ID ] && box="${e#*=}"
  done 2>/dev/null <"/proc/$1/environ"
  [ "${#envv[@]}" -ge 5 ]
}
ask_desk() {  # PID
  local out kind box
  local -a envv
  desk_env "$1" || return 3
  out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin SPOOL_LOG_LEVEL=error "${envv[@]}" \
    timeout "${SPOOL_TOPIC_KIND_TIMEOUT:-12}" "$BIN" hub-tail --task "$TASK" --json 2>/dev/null)" || return 3
  kind="$(awk '/^\{/' <<<"$out" | jq -r -s --arg own "from_agent: " --arg box "@$box" '
    def own: ($box != "@") and ((.body // "") | tostring | split("\n")[0] | startswith($own) and endswith($box));
    if any(.[]; ((.from // "") | tostring | startswith("HUM-")) or ((.to // "") | tostring | startswith("HUM-")) or .to == "ALL-0") then "owner"
    elif any(.[]; own | not) then "agent" else "unknown" end' 2>/dev/null)"
  case "$kind" in
    owner|agent|unknown) echo "$kind" ;;
    *) return 3 ;;
  esac
}

# Every workspace the hub holds TASK in, one slug per line; 3 = no answer, an
# answer about another topic, an older hub, or a name that is no slug.
ask_hub_workspaces() {
  local sc out box fleet
  local -a envv
  sc="$(live_sidecar "$TENANT")" && desk_env "$sc" || return 3
  fleet="$(spool_box_kv "$LCONF" LEASE_FLEET)"
  out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin SPOOL_LOG_LEVEL=error "${envv[@]}" \
    timeout "${SPOOL_TOPIC_KIND_TIMEOUT:-12}" "$BIN" lane --fleet "${fleet:-main}" --archived --topic "$TASK" 2>/dev/null)" || return 3
  jq -er --arg t "$TASK" 'select(.topic == $t) | .topic_workspaces
    | select(type == "array" and length > 0 and all(.[]; type == "string" and test("^[a-z0-9][a-z0-9-]{0,31}$"))) | .[]' 2>/dev/null <<<"$out" || return 3
}

# The fleet tenant first (it must answer), then every other seated tenant.
mapfile -t TENANTS < <({ echo "$TENANT"; for t in "$DESKS"/*/; do [ -d "$t" ] && basename "$t"; done; } 2>/dev/null |
  awk 'NF && !seen[$0]++' | grep -E "$NAME_RX")
tmp="$(mktemp -d)" || exit 3
trap 'rm -rf "$tmp"' EXIT
declare -a pids=()
for t in "${TENANTS[@]}"; do
  if ! sc="$(live_sidecar "$t")"; then
    [ "$t" = "$TENANT" ] && echo 3 >"$tmp/$t.rc"
    continue
  fi
  { ask_desk "$sc" >"$tmp/$t.out"; echo "$?" >"$tmp/$t.rc"; } &
  pids+=("$!")
done
for p in "${pids[@]}"; do wait "$p"; done

if [ "$WSLIST" = 1 ]; then
  rc=3
  for t in "${TENANTS[@]}"; do
    [ "$(cat "$tmp/$t.out" 2>/dev/null)" != owner ] || { echo "$t"; rc=0; }
  done
  [ "$rc" = 0 ] || ask_hub_workspaces || exit 3
  exit 0
fi
grep -qx owner "$tmp"/*.out 2>/dev/null && { echo owner; exit 0; }
for f in "$tmp"/*.rc; do
  [ "$(cat "$f")" = 0 ] || exit 3
done
grep -qx agent "$tmp"/*.out 2>/dev/null && { echo agent; exit 0; }
echo unknown
exit 3
