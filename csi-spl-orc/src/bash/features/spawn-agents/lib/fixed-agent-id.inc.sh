#!/usr/bin/env bash
# fixed-agent-id.inc.sh — pre-numbered agent seats (SPL-7593, spec 061
# section 8): a lane started on a CHOSEN id (c-333) instead of the next free
# number, and the reservation that keeps auto-numbering off such ids.
#
# Owner (HUM-10, #laskut 76bdacd9, msg 08c78210): "add also pre-numbered
# agents, they should be spawned if they do not exist - starting with
# c-333@<box>" (the box name withheld here).
#
# Where a fixed id comes from (fai_wanted, first non-empty wins):
#   1. SPAWN_ID_FIXED=c-333 (the launcher's env; a hand spawn)
#   2. the brief's `Agent-Id: c-333` line (the queue placer passes the brief,
#      spawn-remote.sh carries it to the far box, so a hand-<box>- pin works)
# `Agent-Id: c-333 reuse` (or SPAWN_ID_REUSE=1) allows an id retired less
# than SPAWN_ID_REUSE_DAYS ago, or a spool dir left on this box by a dead one.
#
# The reserved ids (fai_reserved): cnf env.box.fixed_agent_ids (a list), plus
# SPOOL_FIXED_AGENT_IDS (ids split on commas or blanks). next-agent-id.sh holds
# every one of them (its rule 7), so auto-numbering never hands one out.
#
# Seams (tests): SPOOL_FIXED_ID_CNF the cnf file; the fleet map comes from the
# caller (spawn-window's sw_load_map, seam SPAWN_PLACE_MAP_CMD).

_FAI_LIB_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
FAI_ID_RX='^[acgmoq]-[0-9]{3}$'

# 0 when ID may be a fixed id: [acgmoq]-NNN, but never 000 (no agent id,
# spl_is_agent_id) nor a role seat 001..003 (spl_is_role_seat: lane-map done
# and agent-id-retire never close one, so a fixed seat there could not end).
fai_id_ok() {  # ID
  [[ "${1:-}" =~ $FAI_ID_RX ]] && [[ ! "${1#?-}" =~ ^00[0-3]$ ]]
}

# The fixed ids the cnf reserves, one per line; nothing when the file, yq or
# the key is missing (a failed read never stops a spawn: it only reserves less).
fai_reserved() {
  local cnf="${SPOOL_FIXED_ID_CNF:-$_FAI_LIB_DIR/../../../../../../csi-spl-cnf/csi-spl/all.env.yaml}" id
  {
    printf '%s\n' "${SPOOL_FIXED_AGENT_IDS:-}" | tr ', ' '\n\n'
    if [ -r "$cnf" ] && command -v yq >/dev/null 2>&1; then
      yq -r '.env.box.fixed_agent_ids // [] | .[]' "$cnf" 2>/dev/null
    fi
  } | while IFS= read -r id; do
    fai_id_ok "$id" && printf '%s\n' "$id"
  done | sort -u
  return 0
}

# The brief's `Agent-Id:` line: "<id>" or "<id> reuse"; nothing when it has
# none. A malformed value is one line on stderr and return 2.
fai_from_brief() {  # BRIEF
  local line id rest
  [ -n "${1:-}" ] && [ -r "$1" ] || return 0
  line="$(grep -m1 -E '^Agent-Id:' "$1" 2>/dev/null)" || return 0
  line="$(printf '%s' "${line#Agent-Id:}" | tr '\t' ' ' | sed -E 's/^ +//; s/ +$//; s/ +/ /g')"
  id="${line%% *}"; rest=""; [ "$id" = "$line" ] || rest="${line#* }"
  fai_id_ok "$id" || { echo "fixed-agent-id: the brief's Agent-Id '${line}' is not a fixed agent id ([acgmoq]-NNN, not 000 nor a role seat 001..003)" >&2; return 2; }
  case "$rest" in
    "")    printf '%s\n' "$id" ;;
    reuse) printf '%s reuse\n' "$id" ;;
    *) echo "fixed-agent-id: the brief's Agent-Id line '${line}' may only add the word reuse" >&2; return 2 ;;
  esac
}

# The fixed id this spawn asks for, as "<id>" or "<id> reuse"; nothing = none.
# SPAWN_ID_REUSE=1 adds "reuse" to either source.
fai_wanted() {  # BRIEF
  local id="${SPAWN_ID_FIXED:-}" b reuse=""
  b="$(fai_from_brief "${1:-}")" || return 2
  [ "${b#* }" = reuse ] && [ "$b" != "${b%% *}" ] && reuse=1
  [ "${SPAWN_ID_REUSE:-0}" = 1 ] && reuse=1
  if [ -n "$id" ]; then
    fai_id_ok "$id" || { echo "fixed-agent-id: SPAWN_ID_FIXED '${id}' is not a fixed agent id ([acgmoq]-NNN, not 000 nor a role seat 001..003)" >&2; return 2; }
    [ -z "$b" ] || [ "${b%% *}" = "$id" ] ||
      { echo "fixed-agent-id: SPAWN_ID_FIXED=${id} but the brief says Agent-Id: ${b%% *}" >&2; return 2; }
  else
    id="${b%% *}"
  fi
  [ -n "$id" ] || return 0
  printf '%s%s\n' "$id" "${reuse:+ reuse}"
}

# The box(es) where ID is live, from the fleet map JSON (lane-map.sh --json):
# a live lane row of the hub, or a box's live panes (busy, seat or clean ids).
# Comma-joined; nothing when it is live nowhere.
fai_live_box() {  # ID MAP_JSON
  jq -r --arg id "$1" '
    [ (.lanes[]? | select(.state == "live" and ((.agent_id // "") | sub("@.*$"; "")) == $id) | .agent_box),
      (.load[]? | select(((.busy_ids // []) + (.seat_ids // []) + (.clean_ids // []))
                         | map(sub("@.*$"; "")) | index($id) != null) | .box) ]
    | map(select(. != null and . != "")) | unique | join(",")' <<<"$2" 2>/dev/null
}

# 0 when the map was read from the hub (the only proof that no OTHER box runs
# the id); 1 when it is missing or the hub did not answer.
fai_map_ok() {  # MAP_JSON
  [ "$(jq -r '.hub // ""' <<<"${1:-}" 2>/dev/null)" = ok ]
}

# The latest retire time of ID in this box's registry.retired.tsv (column 6,
# %Y%m%dT%H%M%SZ) inside the last SPAWN_ID_REUSE_DAYS days (default 7), or
# nothing.
fai_retired_recent() {  # ID
  local f="${SPOOL_ROOT}/registry.retired.tsv" days="${SPAWN_ID_REUSE_DAYS:-7}" from now
  [ -r "$f" ] || return 0
  [[ "$days" =~ ^[0-9]+$ ]] || days=7
  now="${SPOOL_NOW:-}"
  if [ -z "$now" ]; then now="$(date -u +%s)"
  elif ! [[ "$now" =~ ^[0-9]+$ ]]; then now="$(date -u -d "$now" +%s)"; fi
  from="$(date -u -d "@$(( now - days * 86400 ))" +%Y%m%dT%H%M%SZ)"
  awk -F'\t' -v id="$1" -v from="$from" '
    { sub(/@.*$/, "", $1) } $1 == id && $6 >= from && $6 > last { last = $6 }
    END { if (last != "") print last }' "$f"
}
