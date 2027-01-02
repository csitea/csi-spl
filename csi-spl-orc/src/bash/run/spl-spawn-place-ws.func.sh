#!/bin/bash
#------------------------------------------------------------------------------
# AN AGY LANE OF A CUSTOMER'S WORKSPACE (SPL-10382, spec 159 5.3). Its brief
# has a `Workspace: <W>` line and it works on W's own agy sign-in, which only
# the box that hosts W has. So the placer sends it there and nowhere else, and
# holds it, queued, with the reason while that cannot be. It holds no other row.
# Which box hosts W: `hosts` of the lane map (spl_lane_hosts), where a hash
# stands for W. W's name goes into no hold line and no log line here. A
# workspace no box hosts is one of our own: placed as before.
# Sourced by spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# The workspace of BRIEF as the launcher reads it; nothing for none or t1;
# "!" = its Workspace: line does not read (wr_ws_line_unreadable): held.
spl_spawn_place_ws_of() {  # BRIEF
  declare -F wr_ws_line_unreadable >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh"
  if wr_ws_line_unreadable "$1"; then echo '!'; else wr_tenant_of_brief "$1" || :; fi
}
SPL_PLACE_WS_UNREAD="wait its Workspace: line cannot be read"

# Where an agy lane of workspace W starts: "box <box>"; "ours" = no box hosts W
# and every box said so; "wait <why>" = nowhere now. The boxes: each with a
# load row, however old, and each that is up. Anything unread is a wait.
spl_spawn_place_ws_box() {  # W
  local out
  declare -F ws_lane_hash >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/ws-lane-user.inc.sh"
  out="$(jq -r --arg h "$(ws_lane_hash "$1")" '
    if (.hub // "ok") != "ok" or (.hosts | type) != "array" then empty else
      (.hosts | map(select(.ws != null and (.ws | has($h))))) as $c
      | ([.load[]? | select(.live) | .box]) as $up
      | (([.hosts[].box] + $up | unique) - [.hosts[] | select(.ws != null and (.unread | not)) | .box]) as $unknown
      | if ($c | length) > 1 then "wait \([$c[].box] | join(" and ")) both say they host its workspace"
        elif ($c | length) == 1 then $c[0] as $x
          | if ($up | index([$x.box])) == null then "wait \($x.box) hosts its workspace and is away, its last load row is \($x.age_s / 60 | floor) min old"
            elif $x.ws[$h] == "y" then "box \($x.box)"
            elif $x.ws[$h] == "n" then "wait its workspace has no agy sign-in on \($x.box), which hosts it: a person of the workspace signs in there first"
            else "wait \($x.box) hosts its workspace and could not read whether it has an agy sign-in" end
        elif ($unknown | length) > 0 then "wait no box says it hosts its workspace, and \($unknown | join(", ")) did not say which ones it hosts"
        else "ours" end
    end' <<<"$(spl_spawn_place_agy_load)" 2>/dev/null)"
  case "$out" in "box "?*|ours|"wait "?*) ;; *) out="wait the lane map did not say which box hosts its workspace" ;; esac
  printf '%s\n' "$out"
}

# 2b2. Each queued row that launches as agy for a workspace some box hosts goes
# on as a row hand-pinned to that box (_hp keeps the hub's placement), so every
# later hold, the fill and the take judge that box only; _ws keeps it out of the
# two holds on OUR agy quota. The rest HOLD. Prints ROWS minus the held ones.
spl_spawn_place_ws_hold() {  # MARKED ROWS
  # shellcheck disable=SC2034 # PIN_SLUG and PIN_KNOWN are set by spl_spawn_place_pin_r
  local id vendor slug w got box why pin REPLY PIN_SLUG PIN_KNOWN held=() to='{}'
  local -A seen=()
  while IFS=$'\t' read -r id vendor slug; do
    spl_spawn_place_brief_r "$slug"
    w="$(spl_spawn_place_ws_of "$REPLY")"
    [[ -n "$w" ]] && { [[ "$vendor" == agy ]] || [[ "$(spl_spawn_place_swap mistral "$REPLY" | cut -f1)" == agy ]]; } || continue
    [[ "$w" != '!' ]] || seen[$w]="$SPL_PLACE_WS_UNREAD"
    [[ -v "seen[$w]" ]] || seen[$w]="$(spl_spawn_place_ws_box "$w")"
    got="${seen[$w]}" why=""
    [[ "$got" != ours ]] || continue
    if [[ "$got" == "wait "* ]]; then why="${got#wait }"
    else
      box="${got#box }"
      SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"; pin="$REPLY"
      [[ -n "$pin" ]] || { slug="hand-$box-$slug"; SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"; }
      if [[ -n "$pin" && "$pin" != "$box" ]]; then why="it is pinned to $pin, and $box hosts its workspace"
      elif [[ "$REPLY" != "$box" ]]; then why="$box hosts its workspace and is in no box list of this placer"
      elif [[ "${SPAWN_PLACE_ONLY_BOX:-$box}" != "$box" ]]; then why="$box hosts its workspace: it starts there, not on $SPAWN_PLACE_ONLY_BOX"
      elif [[ " ${BOX_PICK_OWN_RUNS:-} " == *" $box "* ]]; then why="$box hosts its workspace and starts its rows itself (SPL-9989)"; fi
    fi
    if [[ -z "$why" ]]; then to="$(jq -c --arg i "$id" --arg p "agy:$slug" '.[$i] = $p' <<<"$to")"; continue; fi
    spl_spawn_place_wait "$id" "workspace agy: $why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued (SPL-10382)" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l and ((.placement // "") | test("^(mistral|agy):")))
    | "\(.ask_id)\t\(.placement | sub(":.*$"; ""))\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^workspace agy: "
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson to "$to" '[.[] | select(.ask_id as $i | $h | index($i) | not)
    | if $to[.ask_id] then ._hp = (._hp // .placement) | .placement = $to[.ask_id] | ._ws = true else . end]' <<<"$1"
}

# 4a. Right before a launch, whatever path chose VENDOR and BOX. 0 = go, REPLY =
# the WORKDIR of such a lane, its workspace's home on that box (SPL-10381: a
# checkout of ours is refused there), "" for any other lane. 1 = it would start
# on another box than the workspace's: back in line with the reason.
spl_spawn_place_ws_launch() {  # HOLDER ASK_ID VENDOR BRIEF BOX
  # shellcheck disable=SC2034 # WLU_WB is set by _wlu_bases
  local w got why WLU_WB="" WLU_FB=""
  REPLY=""
  [[ "$3" == agy ]] && w="$(spl_spawn_place_ws_of "$4")" && [[ -n "$w" ]] || return 0
  if [[ "$w" == '!' ]]; then got="$SPL_PLACE_WS_UNREAD"; else got="$(spl_spawn_place_ws_box "$w")"; fi
  [[ "$got" != ours ]] || return 0
  declare -F _wlu_bases >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/ws-lane-user.inc.sh"
  if [[ "$got" == "wait "* ]]; then why="${got#wait }"
  elif [[ "${5/#local/${ASKS_BOX:-}}" != "${got#box }" ]]; then why="${got#box } hosts its workspace, and this start names ${5:-no box}"
  elif ! _wlu_bases || [[ "$WLU_FB" != /* ]]; then why="the cnf names no home for its workspace (env.box.fleet_workspace_base)"
  else REPLY="$WLU_FB/$w/$w"; return 0; fi
  spl_spawn_q_op queue "$2" "$1" >/dev/null
  spl_spawn_place_wait "$2" "workspace agy: $why"
  do_log "INFO hold: ask ${2:0:8}: $why; back in line (SPL-10382)"
  return 1
}
