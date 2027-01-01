#!/bin/bash
#------------------------------------------------------------------------------
# A box's never_workspaces (spl-box-limits.func.sh) for its DESK, not only for
# its lanes (SPL-7916, spec 058 section 13): the fleet seat enrols no desk of
# the box in a listed workspace and the drift check asks for none. No second
# list: both read spl_box_limits. Limits that do not read are "unknown", never
# "no limit": the caller then enrols and seats nothing new. A private overlay
# that is missing, empty or unreadable is such limits here (SPL-5030): it may
# hold the box's list. For lanes spl_box_limits only warns and uses the cnf.
#------------------------------------------------------------------------------

# spl_desk_overlay_ok -> 0 when the private overlay holds a section line, else
# one line on stderr names the file (never its content).
spl_desk_overlay_ok() {
  # in here, not at top level: the run loader then stubs this file (run-eager-files.tst.sh)
  declare -F spl_private_cnf_path >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh"
  grep -q '^[^[:space:]#]' "$(spl_private_cnf_path)" 2>/dev/null && return 0
  do_log "FATAL the private overlay is missing, empty or unreadable: $(spl_private_cnf_path): a box's never_workspaces may be in it, so no limits are known" >&2
  return 1
}

# spl_desk_never_pairs BOX -> one "<workspace> <box>" per never_workspaces
# entry of any box; "* <box>" for a box whose limits do not read, and for BOX
# when none do or there is no private overlay. Whole or not at all: a jq that
# fails half way gives the star only.
spl_desk_never_pairs() {
  local own out app="${PROJ_PATH##*/}"; app="${app%-orc}"
  # in here, not at top level: the run loader then stubs this file (run-eager-files.tst.sh)
  declare -F spl_box_limits >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-limits.func.sh"
  spl_desk_overlay_ok && own="$(spl_box_limits "${BOX_PICK_CNF:-$PROJ_PATH/../$app-cnf/$app/all.env.yaml}")" && [[ -n "$own" ]] &&
    out="$(jq -r 'to_entries[] | .key as $b | if .value | has("bad") then "* \($b)" else (.value.never_workspaces // [])[] | "\(.) \($b)" end' <<<"$own" 2>/dev/null)" ||
    out="* $1"
  [[ -z "$out" ]] || printf '%s\n' "$out"
}

# spl_desk_ws_never BOX WS -> 0 BOX never runs WS, 2 its limits do not read
# (both print the reason), 1 neither.
spl_desk_ws_never() {
  local pairs; pairs="$(spl_desk_never_pairs "$1")"
  if grep -qxF -- "$2 $1" <<<"$pairs"; then echo "workspace $2 never runs on $1 (its never_workspaces)"; return 0; fi
  if grep -qxF -- "* $1" <<<"$pairs"; then echo "the limits of $1 do not read, so it cannot be cleared for workspace $2"; return 2; fi
  return 1
}
