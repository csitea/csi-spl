#!/bin/bash
#------------------------------------------------------------------------------
# A box's own placement limits (SPL-7875). lanes_per_core is one fleet-wide
# number, so a 32-core box with 30 GB of RAM could take 32 lanes; the load band
# judges CPU only; the disk guard reads one mount. do_spl_box_pick reads here
# what ONE box may take on top of the fleet rules; every key is optional and a
# box without one is judged as before:
#   max_lanes                 whole number: its live task lanes at most (the
#                             tighter of this and the per-core cap; review
#                             seats keep their bypass of both)
#   min_free_gb               its free-memory floor, GiB of its sample's
#                             mem_avail_kb: under it, or with no reading, it
#                             takes nothing, review seats included
#   disk_mounts               the mounts judged, EACH against the disk headroom
#                             mark, in place of the first of BOX_PICK_DISK_MOUNTS
#   review_seat_overflow_pct  its own overflow mark for review seats, % of its
#                             high; 0 = no review seats
#   min_idle_pct              its own CPU idle floor of the free-capacity rule
#                             (spl-box-room.func.sh, SPL-8333), over the room
#                             floors; judged only while that rule is on
#   never_workspaces          the workspace slugs whose lanes never run on
#                             this box (SPL-8884): a pick for a lane whose
#                             brief names one (BOX_PICK_WORKSPACES,
#                             spl_brief_workspaces) leaves the box out, and
#                             spawn-window holds a launch on it. The lane's
#                             discussion on the hub counts too, and "?", a
#                             workspace nobody can name, is refused like a
#                             listed one (spl_lane_workspaces, SPL-9384)
#   any_row                   true: its own placer run takes any row it may run
#                             (SPL-9989, spl_spawn_place_own_runs); no limit
#   order_here                true: only a row that can start on it holds others
#                             back there (SPL-9990); no limit
#   reasons                   true: each round of its placer writes why each
#                             waiting row did not start there (SPL-10179); no limit
#   load_alarm                true: its orchestrator is told when it is outside
#                             its load range (SPL-9732); needs reasons; no limit
# TWO SOURCES, the second wins per key:
#   - the cnf, env.box.pick.per_box.<box>.<key> (disk_mounts: a list);
#   - the private overlay's list section box_pick, for a box id the public repo
#     may not name: one item per box, "<box> <key>=<value> ..." (disk_mounts,
#     never_workspaces: comma separated), put there by do_spl_private_overlay_merge.
# A BAD VALUE NEVER READS AS NO LIMIT: that box is {"bad": "<why>"} and is not
# picked. What cannot be tied to a box (per_box not a map, a section that does
# not parse, an item with no box id) is FATAL; no message prints an overlay item.
#------------------------------------------------------------------------------

# spl_box_limits CNF -> {"<box>": {max_lanes, min_free_gb, disk_mounts,
# review_seat_overflow_pct, min_idle_pct, never_workspaces} | {bad}}, {} when
# no box has any.
spl_box_limits() {
  # in here, not at top level: the run loader then stubs this file (run-eager-files.tst.sh)
  declare -F spl_private_cnf_path >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh"
  local pub items=""
  pub="$(yq -o=json -I=0 '.env.box.pick.per_box // {}' "$1" 2>/dev/null)" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$pub" ||
    { do_log "FATAL cnf env.box.pick.per_box must be a map of box id -> limits" >&2; return 1; }
  if [[ -s "$(spl_private_cnf_path)" ]]; then
    items="$(spl_private_list_strict box_pick)" ||
      { do_log "FATAL the private overlay's box_pick section does not read as a list: the per-box limits are unknown" >&2; return 1; }
  elif [[ "${SPL_PRIVATE_WARN:-1}" != 0 ]]; then
    do_log "WARN no private overlay ($(spl_private_cnf_path)): the per-box limits come from the cnf alone" >&2
  fi
  jq -nc --argjson pub "$pub" --arg items "$items" '
    def whole: type == "number" and . >= 0 and . == floor;
    def val($k): if $k == "disk_mounts" or $k == "never_workspaces" then split(",") elif ($k == "any_row" or $k == "order_here" or $k == "reasons" or $k == "load_alarm") and (. == "true" or . == "false") then . == "true" else (tonumber? // .) end;
    def why:
      if type != "object" then "not a map"
      elif (keys - ["max_lanes", "min_free_gb", "disk_mounts", "review_seat_overflow_pct", "min_idle_pct", "never_workspaces", "any_row", "order_here", "reasons", "load_alarm"] | length) > 0 then "unknown key"
      elif has("max_lanes") and (.max_lanes | whole | not) then "max_lanes is not a whole number"
      elif has("min_free_gb") and (.min_free_gb | type == "number" and . >= 0 | not) then "min_free_gb is not a number"
      elif has("min_idle_pct") and (.min_idle_pct | type == "number" and . >= 0 and . <= 100 | not) then "min_idle_pct is not a number 0..100"
      elif has("any_row") and (.any_row | type != "boolean") then "any_row is not true or false"
      elif has("order_here") and (.order_here | type != "boolean") then "order_here is not true or false"
      elif has("reasons") and (.reasons | type != "boolean") then "reasons is not true or false"
      elif has("load_alarm") and (.load_alarm | type != "boolean") then "load_alarm is not true or false"
      elif has("review_seat_overflow_pct") and (.review_seat_overflow_pct | whole | not) then "review_seat_overflow_pct is not a whole number"
      elif has("disk_mounts") and (.disk_mounts | type == "array" and length > 0 and all(.[]; type == "string" and test("^/[^ ]*$")) | not) then "disk_mounts is not a list of mounts"
      elif has("never_workspaces") and (.never_workspaces | type == "array" and length > 0 and all(.[]; type == "string" and test("^[a-z0-9][a-z0-9-]{0,31}$")) | not) then "never_workspaces is not a list of workspace slugs"
      else null end;
    [$items | split("\n")[] | select(test("[^ ]")) | [splits(" +") | select(length > 0)]
      | {(.[0]): ([.[1:][] | capture("^(?<k>[^=]*)(=(?<v>.*))?$") | {key: .k, value: ((.v // "") as $v | .k as $k | $v | val($k))}] | from_entries)}] as $priv
    | reduce $priv[] as $p ($pub; . * $p)
    | if all(keys[]; test("^[a-z0-9][a-z0-9-]{0,31}$")) then . else error("box id") end
    | map_values(why as $w | if $w == null then . else {bad: $w} end)' 2>/dev/null ||
    { do_log "FATAL a per-box limit names no valid box id (cnf env.box.pick.per_box, the private overlay's box_pick)" >&2; return 1; }
}

# spl_box_ws_never OWN BOX WORKSPACES -> the first of WORKSPACES (comma or
# space separated) that BOX's never_workspaces lists (OWN: spl_box_limits'
# object), rc 0; rc 1 when none does or WORKSPACES is empty (SPL-8884). "?" in
# WORKSPACES (unknown, SPL-9384) is refused by a box with any list, printed as
# "?" when no named one is listed. A box whose limits do not read ({bad}) is
# not judged here: the pick leaves it out, and spawn-window's sw_ws_check holds
# a hand pin to it (SPL-9042).
spl_box_ws_never() {  # OWN BOX WORKSPACES
  local w
  [[ -n "${3//[ ,]/}" ]] || return 1
  w="$(jq -r --arg b "$2" --arg ws "$3" '
    (.[$b].never_workspaces // []) as $n
    | [$ws | splits("[ ,]+") | select(length > 0)] as $lw
    | first($lw[] | select(. as $w | $n | index([$w]))) // (if ($n | length) > 0 and ($lw | index(["?"])) then "?" else empty end)' <<<"$1" 2>/dev/null)"
  [[ -n "$w" ]] || return 1
  printf '%s\n' "$w"
}

# spl_box_ws_listed OWN [BOX] -> rc 0 when BOX, or with no BOX any box, has a
# never_workspaces list: only then is a lane's discussion looked up (SPL-9384).
spl_box_ws_listed() {  # OWN [BOX]
  jq -e --arg b "${2:-}" 'to_entries | any(.[]; ($b == "" or .key == $b) and ((.value.never_workspaces // []) | length) > 0)' >/dev/null 2>&1 <<<"$1"
}

# spl_box_ws_refused OWN WORKSPACES -> rc 0 when any box refuses WORKSPACES.
spl_box_ws_refused() {  # OWN WORKSPACES
  local b
  while IFS= read -r b; do
    ! spl_box_ws_never "$1" "$b" "$2" >/dev/null || return 0
  done < <(jq -r 'keys[]' <<<"$1" 2>/dev/null)
  return 1
}

# spl_brief_workspaces BRIEF -> the workspace slugs BRIEF names, one per line,
# each once (SPL-8884): the tenant of its `Channel: <tenant> #<channel>` line,
# the first word of a `Workspace:` line, and on each Topic:, Discussion: or
# Ask-Topic: line (bare or bold), as the dispatch briefs write it:
#   - the word after "workspace"          (owner HUM-10, workspace csitea)
#   - every "<slug> #<channel>"            csitea #laskut <uuid>; (t1 #bugs; ...)
#   - the word before the topic id         Discussion: csitea <uuid>
#   - the first word of the bracket after  <uuid> (csitea, the owner's; ...),
#     the id, past "owner <who>," and a   <id8> (prd csitea; ...),
#     prd / dev                            (owner HUM-10, csitea)
# It reads more words than workspaces on purpose: a word is only matched
# against a box's never_workspaces, so an extra one keeps a lane off a box
# that refuses it and changes nothing else, while a missed one is the bug
# (a-769, c-774, c-800 on 2026-12-21). No file: none.
spl_brief_workspaces() {  # BRIEF
  local l id='([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8}|dispatch-[0-9a-f]{8})' w='[a-z0-9][a-z0-9-]{0,31}'
  local hd='^[*]{0,2}(Topic|Discussion|Ask-Topic)([*]{0,2}:|:[*]{0,2})[[:space:]]*`?'
  [[ -n "${1:-}" && -r "$1" ]] || return 0
  {
    sed -nE \
      -e "s/^[*]{0,2}Channel([*]{0,2}:|:[*]{0,2})[[:space:]]*($w)[[:space:]]+#.*\$/\\2/p" \
      -e "s/^[*]{0,2}Workspace([*]{0,2}:|:[*]{0,2})[[:space:]]*\`?($w)([^a-z0-9-].*)?\$/\\2/p" "$1" 2>/dev/null
    while IFS= read -r l; do
      l="${l%$'\r'}"
      grep -oE "(^|[^a-z0-9-])workspace[[:space:]]+\`?$w" <<<"$l" | sed -E 's/.*workspace[[:space:]]+`?//'
      grep -oE "(^|[[:space:](,;:])${w}[[:space:]]+#[a-z0-9]" <<<"$l" | sed -E 's/^[[:space:](,;:]//; s/[[:space:]]+#.*$//'
      [[ "$l" =~ ${hd}(${w})[[:space:]]+\`?${id} ]] && printf '%s\n' "${BASH_REMATCH[3]}"
      [[ "$l" =~ ${hd}${id}\`?[[:space:]]+\((owner[[:space:]]+[A-Za-z0-9-]+,[[:space:]]+)?((prd|dev)[[:space:]]+)?(${w})([[:space:],;#\)]|$) ]] && printf '%s\n' "${BASH_REMATCH[8]}"
    done < <(grep -E "$hd" "$1" 2>/dev/null)
  } | awk 'NF && !seen[$0]++'
}

# spl_brief_discussions BRIEF -> the discussion ids BRIEF names, one full uuid
# per line, each once: the first on each Discussion: line, then on each Topic:
# line, then on each Ask-Topic: line. No file: none.
spl_brief_discussions() {  # BRIEF
  local k
  [[ -n "${1:-}" && -r "$1" ]] || return 0
  for k in Discussion Topic Ask-Topic; do
    grep -E "^[*]{0,2}$k([*]{0,2}:|:[*]{0,2})" "$1" 2>/dev/null |
      sed -nE 's/^[^:]*:(.*[^0-9a-f-])?([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})([^0-9a-f-].*)?$/\2/p'
  done | awk '!seen[$0]++'
}

# spl_topic_workspaces ID -> the workspaces the hub holds discussion ID in, one
# slug per line; any other rc than 0: unknown, nothing printed (no full uuid,
# or neither a desk on this box nor the hub's own read names one).
# One hub read per seated desk, then, when none of them sees a person's or a
# channel post of it, one that names the workspaces holding it (SPL-10081;
# spool-topic-kind.sh --workspaces), as the desk user, who alone may read the
# sidecars. Seam: SPL_TOPIC_WS_CMD <uuid>.
spl_topic_workspaces() {  # ID
  local d out k du home hop=()
  [[ "${1:-}" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 3
  if [[ -n "${SPL_TOPIC_WS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPL_TOPIC_WS_CMD "$1" 2>/dev/null)" || return 3
  else
    d="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents" 2>/dev/null && pwd)" || return 3
    # in a subshell: SPOOL_DESK_USER is set only once spool_env_resolve ran
    IFS=$'\t' read -r du home < <(source "$d/lib/spool-env.inc.sh" && spool_env_resolve && du="$(spool_desk_user)" &&
      printf '%s\t%s\n' "$du" "$(_spool_home_of "$du")") && [[ -n "$du" ]] || return 3
    if [[ "$(id -un)" != "$du" ]]; then
      # shellcheck disable=SC2206 # a command prefix, split on purpose
      hop=(${SPAWN_PICK_HOP_CMD:-sudo -n -u} "$du" env HOME="$home")
      for k in SPOOL_BOX_ENV SPOOL_DESK_BOX SPOOL_FLEET_ENV SPOOL_FLEET_TENANT SPOOL_TOPIC_KIND_TIMEOUT; do
        [[ -z "${!k:-}" ]] || hop+=("$k=${!k}")
      done
    fi
    out="$(timeout "${SPL_TOPIC_WS_TIMEOUT:-30}" "${hop[@]}" env "SPOOL_ROOT=${SPOOL_ROOT:-/var/spool-hub}" \
      bash "$d/scripts/spool-topic-kind.sh" --workspaces "$1" 2>/dev/null </dev/null)" || return 3
  fi
  out="$(grep -xE '[a-z0-9][a-z0-9-]{0,31}' <<<"$out")" || return 3
  printf '%s\n' "$out"
}

# spl_lane_workspaces BRIEF TOPIC WORDS -> the workspaces a lane works for,
# comma separated (SPL-9384): WORDS (what the brief says,
# spl_brief_workspaces) plus the ones the hub holds its discussions in: those
# of BRIEF, then TOPIC, the spawn request's own. The FIRST of them is the
# lane's discussion: when there is none or the hub names no workspace for it,
# "?" is added and one line on stderr says why; the others only add names.
spl_lane_workspaces() {  # BRIEF TOPIC WORDS
  local id got all="${3:-}" first="" why="no discussion"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    if got="$(spl_topic_workspaces "$id")"; then
      all+=",$got"; [[ -n "$first" ]] || why=""
    elif [[ -z "$first" ]]; then
      why="the hub names none for discussion $id (asked: this box's desks, then the hub's workspace read)"
    fi
    first="${first:-$id}"
  done < <({ spl_brief_discussions "${1:-}"; printf '%s\n' "${2:-}"; } | awk 'NF && !seen[$0]++')
  [[ -z "$why" ]] || { all+=",?"; echo "workspace unknown: $why: not on a box with a never_workspaces list (SPL-9384)" >&2; }
  tr ' ,' '\n\n' <<<"$all" | awk 'NF && !seen[$0]++' | paste -sd, -
}
