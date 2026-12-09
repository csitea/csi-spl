#!/bin/bash
#------------------------------------------------------------------------------
# @description Claim a fixed agent id (SPL-7593, spec 061 section 8) at the
# @description hub before a box starts it, so two boxes never both start
# @description c-333. The lane map read in spawn-window.sh only sees a seat
# @description once it runs: two boxes resolving c-333 within that window
# @description both read "live on no box" (R7 a-122 N1, reproduced). The claim
# @description is the fleet lease row "fixed-<id>" (rdb 0094), written by the
# @description hub's compare-and-set on gen, so of two writers of one gen
# @description exactly one wins. A row held by ANOTHER box younger than
# @description FIXED_ID_HOLD_S refuses without a write; an older one is stale
# @description (by then the seat is in the lane map, which spawn-window reads)
# @description and is taken over. The hub has no lease delete: a claim ends
# @description by age, never by a retire. The hub ignores lease roles it does
# @description not route (role_group.go roleNumbers: orch, dispatch).
# @description One stdout line: "fixed ok <id> gen=<n> was=<holder|none>",
# @description "fixed refused <id> <why, naming the holder>" or "fixed unknown <why>".
# @description Exit: 0 claimed; 3 refused; 1 the hub could not judge.
# @param FIXED_ID - the fixed id, e.g. c-333
# @param FIXED_BOX - the box that starts it (the holder is <id>@<box>)
# @param FIXED_ID_HOLD_S (optional) - how long a claim of another box holds, default 900
# @param LEASE_FLEET (optional) - the fleet, default lease.conf
# @param LEASE_HUB_CMD (optional, tests) - replaces the hub: gets `lease <args>`
# @example FIXED_ID=c-333 FIXED_BOX=box-a ./run -a do_spl_fixed_id_claim
#------------------------------------------------------------------------------
declare -F spl_fleet_hub >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-dispatch-lease.func.sh"

do_spl_fixed_id_claim() {
  local id="${FIXED_ID:-}" box="${FIXED_BOX:-}" hold="${FIXED_ID_HOLD_S:-900}" role out FH FG FA FW
  [[ "$id" =~ ^[acgmoq]-[0-9]{3}$ ]] || { echo "fixed unknown FIXED_ID must be an agent id, got '$id'"; return 1; }
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "fixed unknown FIXED_BOX must be a box name, got '$box'"; return 1; }
  [[ "$hold" =~ ^[1-9][0-9]*$ ]] || { echo "fixed unknown FIXED_ID_HOLD_S must be seconds, got '$hold'"; return 1; }
  spl_lease_init ro >/dev/null 2>&1 && spl_lease_conf || { echo "fixed unknown no lease conf"; return 1; }
  [[ "${LEASE_FLEET:-}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "fixed unknown no fleet (LEASE_FLEET)"; return 1; }
  spl_fleet_hub_init >/dev/null 2>&1 || { echo "fixed unknown the lease desk of this box is not ready"; return 1; }
  role="fixed-$id"
  out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" 2>&1)" && spl_fleet_read "$out" ||
    { echo "fixed unknown the hub did not answer the read of $role: $(tail -1 <<<"$out" | cut -c1-160)"; return 1; }
  if (( FG > 0 )) && [[ "${FH##*@}" != "$box" ]] && [[ "$FA" =~ ^[0-9]+$ ]] && (( FA < hold )); then
    echo "fixed refused $id is claimed by $FH ${FA}s ago (under ${hold}s): it is starting there"
    return 3
  fi
  local was="${FH:-none}"
  out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" --holder "$id@$box" --if-gen "$FG" --reason claim 2>&1)" &&
    spl_fleet_read "$out" || { echo "fixed unknown the hub did not answer the claim of $role: $(tail -1 <<<"$out" | cut -c1-160)"; return 1; }
  if [[ "$FW" != true ]]; then
    echo "fixed refused $id was claimed first by ${FH:-another box} (gen $FG): it is starting there"
    return 3
  fi
  echo "fixed ok $id gen=$FG was=$was"
}
