#!/bin/bash
#------------------------------------------------------------------------------
# A box's vendor deny list (SPL-7942): the vendors whose lanes never run on that
# box. The owner answered "Not allowed" to Google collecting data from agy jobs
# on one box, so no agy lane may start there, pinned or not. Before, only the
# placer's choice and hand pins kept agy off it.
# TWO SOURCES, joined (a vendor denied in either is denied):
#   - the cnf, env.box.vendor_deny.<box>: [<vendor>, ...];
#   - the private overlay's list section vendor_deny, for a box id the public
#     repo may not name: one item per box, "<box> <vendor>[,<vendor>...]", put
#     there by do_spl_private_overlay_merge.
# A vendor is claude, grok, agy, qwen or mistral. A cnf file that does not exist
# denies nothing (the overlay still counts). What does not read (the cnf key
# not a map, a section that does not parse, a bad box id, an unknown vendor) is
# FATAL, never "nothing denied"; no message prints an overlay item.
# Who obeys it: do_spl_box_pick (BOX_PICK_KIND denied on a box -> not picked),
# do_spl_spawn_enqueue and do_spl_spawn_place (a row pinned hand-<box>- with a
# denied vendor is refused), spawn-window.sh (never starts a denied lane).
#------------------------------------------------------------------------------

# spl_box_vendor_deny CNF -> {"<box>": ["<vendor>", ...]}, {} when none.
spl_box_vendor_deny() {
  # in here, not at top level: the run loader then stubs this file (run-eager-files.tst.sh)
  declare -F spl_private_cnf_path >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh"
  local pub='{}' items=""
  # no cnf file at all (a checkout without one, a test sandbox): the cnf denies nothing; the overlay is still read
  [[ ! -e "$1" ]] || pub="$(yq -o=json -I=0 '.env.box.vendor_deny // {}' "$1" 2>/dev/null)" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$pub" ||
    { do_log "FATAL cnf env.box.vendor_deny must be a map of box id -> vendor list" >&2; return 1; }
  if [[ -s "$(spl_private_cnf_path)" ]]; then
    items="$(spl_private_list_strict vendor_deny)" ||
      { do_log "FATAL the private overlay's vendor_deny section does not read as a list: the vendor deny list is unknown" >&2; return 1; }
  fi
  jq -nc --argjson pub "$pub" --arg items "$items" '
    [$items | split("\n")[] | select(test("[^ ]")) | [splits(" +") | select(length > 0)]
      | if length == 2 then {(.[0]): (.[1] | split(","))} else error("item") end] as $priv
    | reduce ($priv[] | to_entries[]) as $e ($pub; .[$e.key] = ((.[$e.key] // []) + $e.value | unique))
    | if all(to_entries[]; (.key | test("^[a-z0-9][a-z0-9-]{0,31}$"))
        and (.value | type == "array" and all(.[]; type == "string" and test("^(claude|grok|agy|qwen|mistral)$"))))
      then . else error("deny") end' 2>/dev/null ||
    { do_log "FATAL a vendor deny entry does not read: a box id and a list of claude|grok|agy|qwen|mistral (cnf env.box.vendor_deny, the private overlay's vendor_deny)" >&2; return 1; }
}

# spl_box_vendor_denied DENY BOX VENDOR -> 0 when DENY (spl_box_vendor_deny's
# object) denies VENDOR on BOX, else 1. An empty BOX or VENDOR is never denied.
spl_box_vendor_denied() {
  [[ -n "${2:-}" && -n "${3:-}" ]] || return 1
  jq -e --arg b "$2" --arg v "$3" '(.[$b] // []) | index($v) != null' >/dev/null 2>&1 <<<"$1"
}

# spl_box_vendor_deny_why BOX VENDOR -> the one line that names the refusal.
spl_box_vendor_deny_why() {
  printf '%s lanes are denied on box %s (vendor deny list: cnf env.box.vendor_deny, the private overlay vendor_deny)' "$2" "$1"
}
