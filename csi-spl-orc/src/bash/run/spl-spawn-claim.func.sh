#!/bin/bash
#------------------------------------------------------------------------------
# @description Claim a spawn request at the hub before a seat starts for it
# @description (SPL-7233): every placement path (the placer, a hand placement,
# @description the far box's spawn-remote --serve) runs it through
# @description spawn-window.sh, so one ask never starts two seats. The claim
# @description is the hub's ack: the ask goes acked by ASK_BY ("placing" in
# @description do_spl_spawn_queue), and the hub refuses an ack by another
# @description placer while it holds (ask_held) and any op on a closed ask
# @description (ask_closed). On 2026-12-03 a hand placement on one box and a
# @description request served there from another took no claim between them:
# @description c-483/c-484 and c-517/c-518 started for one ask each.
# @description The ask is ASK_ID, else the one open ask whose placement slug
# @description is CLAIM_SLUG (a hand-<box>- pin read on both sides: a pin
# @description matches the bare slug and a pin of another box); with no open
# @description one, an ask of that slug closed "placed: <ID>@<box>" in the last
# @description SPAWN_CLAIM_RECENT_MIN minutes refuses (the late second placer).
# @description One stdout line: "claim ok <ask> prior=<state> by=<ID>@<box>",
# @description "claim none <why>" (nothing to claim: the spawn goes on) or
# @description "claim refused ask <ask8> <why, naming the first placer>".
# @description CLAIM_RELEASE=1 puts a claimed ask back in line (queue op) after
# @description a spawn that did not start: "claim released <ask>".
# @description The refusal reads the spool CLI's "hub refused: <token> (<detail>)"
# @description (hubclient.HubError) and names the detail whole.
# @description A seat that closed releases its claim (SPL-7619): an ask closed
# @description "placed: <ID>@<box>" whose seat closed after that placement (this
# @description box's retire record, else the hub's lane row of <ID>@<box> done
# @description since) refuses no re-seat: "claim none". On 2026-12-10 a-620@sat
# @description died at once on agy's quota, was closed and retired 5 min after
# @description its placement, and its re-seat was refused twice by its ask.
# @description A hub that does not answer the lane read proves nothing: refused.
# @description PRIO-01 FIRST (SPL-8310, owner HUM-10 2026-12-17): an ask below
# @description priority 1 that no placer holds yet is refused while a priority-1
# @description row of the fleet waits queued, naming those rows (spl_spawn_claim_p1);
# @description an unfinished issue of a priority-1 discussion refuses none (SPL-9581).
# @description THE PRIORITY BARRIER (spec 150 3.4.1): an ask the placer's barrier
# @description would hold is refused too, so a priority 3 ask while a priority 2
# @description row that can start is queued; the same for every level (owner msgs
# @description 4097729f, d02b43dd, 9edd5141, SPL-9581; spl_spawn_claim_barrier).
# @description A reviewed landing (LAND row) of priority 2 or 3 passes both while a box
# @description has room for it beside every priority 1 row that can start (SPL-9747;
# @description spl_spawn_claim_land).
# @description On a box with env.box.intake order_here on, an ask that would start
# @description there is refused only while a queued row of a higher priority can
# @description start on that box (SPL-9990; spl_spawn_claim_ahead_here).
# @description Exit: 0 ok, none or released; 3 refused; 1 the hub could not judge.
# @param ASK_ID (optional) - the ask id, or its first 8 hex digits
# @param CLAIM_SLUG (optional) - the placement slug to find the ask by, when ASK_ID is unset
# @param ASK_BY (optional) - the placer, <ID>@<box>; default this machine's orchestrator
# @param CLAIM_RELEASE (optional) - 1 = put ASK_ID back in line instead of claiming it, default 0
# @param SPAWN_CLAIM_RECENT_MIN (optional) - how long a placed ask of the slug refuses a new claim, default 60
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example CLAIM_SLUG=c002-bug-x ASK_BY=c-001@box-a ./run -a do_spl_spawn_claim
#------------------------------------------------------------------------------

do_spl_spawn_claim() {
  local by rows id row
  [[ -n "${ASK_ID:-}${CLAIM_SLUG:-}" ]] || { echo "claim none no ask id and no slug"; return 0; }
  spl_spawn_q_init || return 1
  by="$(spl_asks_by)" || return 1
  rows="$(spl_asks_hub_list)" || { do_log "WARN the hub did not answer: ask ${ASK_ID:-of slug $CLAIM_SLUG} not claimed" >&2; return 1; }
  if [[ -n "${ASK_ID:-}" ]]; then
    id="$(jq -r --arg w "$ASK_ID" '[.[] | select(.ask_id | startswith($w)) | .ask_id] | unique | if length == 1 then .[0] else "" end' <<<"$rows")"
    [[ -n "$id" ]] || { echo "claim none no single ask $ASK_ID on the hub"; return 0; }
    [[ "${CLAIM_RELEASE:-0}" == 1 ]] || ! spl_spawn_claim_seat_gone "$(jq -c --arg i "$id" '.[] | select(.ask_id == $i)' <<<"$rows")" || return 0
  else
    id="$(spl_spawn_claim_by_slug "$rows" "$CLAIM_SLUG")" || { local rc=$?; printf '%s\n' "$id"; return "$rc"; }
    [[ "$id" =~ ^[0-9a-f-]{36}$ ]] || { printf '%s\n' "$id"; return 0; }
  fi
  row="$(jq -c --arg i "$id" '.[] | select(.ask_id == $i)' <<<"$rows")"
  if [[ "${CLAIM_RELEASE:-0}" == 1 ]]; then
    spl_spawn_claim_release "$id" "$by" "$row"
    return
  fi
  spl_spawn_claim_p1 "$rows" "$row" || return 3
  spl_spawn_claim_ack "$id" "$by" "$(jq -r '.state' <<<"$row")"
}

# PRIO-01 FIRST (SPL-8310): an ask below priority 1 is not claimed while a
# priority-1 row of the fleet waits queued (spl_spawn_q_p1_r; a prerequisite
# its brief names in After: is exempt): one "claim refused" line naming them,
# rc 1, the ask left as it is. A hand placement and a far box's serve are held
# like the placer's line. An ask a placer already acked passed the placer's
# own gate (spl_spawn_place_p1_hold) and is not judged again.
# SPL-9429: a review seat passes on the placer's rule
# (spl_spawn_q_p1_review_pass) and only while no box has room now, read live
# (at most 20 s, the caller waits 60): with room the priority-1 row goes first.
# Judged on a list read now (spl_spawn_q_rows_of), else on ROWS, so the claim
# and the placer hold on the same rule (SPL-9515 promotes the rows of an
# issue of a priority-1 discussion); such an open issue refuses no ask
# (SPL-9581).
spl_spawn_claim_p1() {  # ROWS ROW
  local raw rows row rule="PRIO-01 first, "
  spl_spawn_q_place_load
  jq -e "$(spl_spawn_place_prio_jq)"' .state == "acked" or eprio == 1' >/dev/null 2>&1 <<<"$2" && return 0
  raw="$(spl_spawn_q_raw)" && rows="$(spl_spawn_q_rows_of "$raw" any)" || rows="$1"
  row="$(jq -c --argjson r "$2" 'map(select(.ask_id == $r.ask_id)) | .[0] // $r' <<<"$rows")"
  if spl_spawn_claim_order_here "$row"; then
    spl_spawn_claim_ahead_here "$(spl_spawn_place_filed "$rows")" "$row" || return 0  # an aged row holds nobody back (SPL-9908)
    rule=""
  else
    spl_spawn_claim_land "$rows" "$row" && return 0
    spl_spawn_q_p1_r "$rows" && spl_spawn_q_p1_holds "$row" || { spl_spawn_claim_barrier "$(spl_spawn_place_filed "$rows")" "$row"; return; }
  fi
  if spl_spawn_q_p1_review_pass "$row" &&
    spl_spawn_place_seat_hold "$(SPAWN_PLACE_GAP_MIN=0 SPAWN_PLACE_TIMEOUT=20 spl_spawn_place_no_room)"; then
    do_log "INFO PRIO-01 first (SPL-9429): review row $(jq -r '"\(.ask_id[0:8]) (\(.placement))"' <<<"$2") passes priority-1 row(s) $REPLY, no box has room for them" >&2
    return 0
  fi
  echo "claim refused ask $(jq -r '"\(.ask_id[0:8]) is priority \(.priority // 3)"' <<<"$row"): $rule$SPL_SPAWN_P1_WHY"
  return 1
}

# SPL-9990 (spec 157 4.19.10 J3): 0 = ROW is judged by the order of this box: its
# switch env.box.intake order_here is on, and ROW is not pinned to another box
# (what can start there is not known here: the rules of before).
spl_spawn_claim_order_here() {  # ROW
  # shellcheck disable=SC2034 # spl_spawn_place_pin_r sets them
  local REPLY PIN_SLUG PIN_KNOWN
  [[ -n "${ASKS_BOX:-}" ]] || return 1
  spl_spawn_place_pin_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$1")"
  [[ -z "$REPLY" || "$REPLY" == "$ASKS_BOX" ]] && [[ " $(spl_spawn_place_own_runs order_here) " == *" $ASKS_BOX "* ]]
}

# 0 = a queued row of ROWS above ROW's priority can start on this box now, or
# waits only for room here: it goes first. REPLY names those rows, and
# SPL_SPAWN_P1_AHEAD holds them for the review seat's pass. Judged now: the
# brief and the pin, After:, work window, pause. From this box's last tick: a
# hold of the row itself (its vendor, workspace, cordon, failed start); any other
# line is room. Another box's word (hold_reason) does not count.
spl_spawn_claim_ahead_here() {  # ROWS ROW
  # shellcheck disable=SC2034 # read by spl_spawn_q_p1_here and the hold tests, in this scope
  local id row names="" SPAWN_PLACE_ONLY_BOX="$ASKS_BOX" SPAWN_PLACE_ANY_ROW=1
  # shellcheck disable=SC2034 # read by spl_spawn_q_p1_room
  SPL_SPAWN_P1_AHEAD="" SPL_SPAWN_P1_ROOM=""
  while IFS=$'\x1f' read -r id row; do
    [[ -n "$id" ]] && spl_spawn_q_p1_here "$row" && ! spl_spawn_q_p1_stuck "$row" || continue
    spl_spawn_q_p1_why_r "$row"
    [[ "$REPLY" == "no room: "* ]] || case "$(spl_spawn_place_hold_class "$REPLY")" in
      "vendor CLI missing"|"workspace box rule"|"weekly quota"|"agy quota") continue ;;  # of the row, not of the box
    esac
    names+="${names:+, }$id" SPL_SPAWN_P1_AHEAD+="$row"$'\n'
  done < <(jq -r --argjson r "$2" "$(spl_spawn_place_prio_jq)"' ($r | eprio) as $p | map(select(.state == "queued" and eprio < $p)) | sort_by(eprio, .position // 0)
    | .[] | ["\(.ask_id[0:8]) (priority \(eprio), \(.placement // "no placement"))", (del(.hold_reason) | tojson)] | join("\u001f")' <<<"$1")
  REPLY="$names" SPL_SPAWN_P1_WHY="what can start on $ASKS_BOX goes first there: $names (SPL-9990)"
  [[ -n "$names" ]]
}

# SPL-9747: 0 = ROW is a reviewed landing of priority 2 or 3 the placer would
# let pass (spl_spawn_place_land_pass), room read live, at most two reads of
# 20 s (the caller waits 60), and it can start itself (its After: line, a
# pause). A priority 1 row that can start now is started first: refused, as
# before, until a placer has it.
spl_spawn_claim_land() {  # ROWS ROW
  # shellcheck disable=SC2034 # read by spl_spawn_place_pick_out, in this scope
  local row="$2" REPLY SPAWN_PLACE_LAND_BY SPAWN_PLACE_TIMEOUT=20
  spl_spawn_place_brief_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$row")"
  [[ -n "$REPLY" ]] || return 1
  ! spl_spawn_place_land_brief "$REPLY" || row="$(jq -c '._d = true' <<<"$row")"
  jq -e "$(spl_spawn_place_prio_jq)$(spl_spawn_place_review_row_jq)"' landrow and (eprio == 2 or eprio == 3)' >/dev/null 2>&1 <<<"$row" || return 1
  # shellcheck disable=SC2034 # read by spl_spawn_place_land_box, in this scope
  SPAWN_PLACE_LAND_BY=$(( $(date +%s) + 20 ))
  spl_spawn_q_p1_r "$1" || :
  spl_spawn_place_land_pass "$1" "[$row]" 1
  if [[ -n "$SPAWN_PLACE_LAND_PASS" ]] && ! spl_spawn_q_p1_stuck "$row"; then
    do_log "INFO landing (SPL-9747): LAND row $(jq -r '"\(.ask_id[0:8]) (\(.placement))"' <<<"$row") passes the higher priority rows" >&2
    return 0
  fi
  [[ -z "$SPAWN_PLACE_LAND_WHY" ]] || do_log "INFO landing (SPL-9747): LAND row waits: $SPAWN_PLACE_LAND_WHY" >&2
  return 1
}

# SPL-9581 (owner HUM-10, t1 2bd9d9df, msg 4097729f: "No prio 3 can start if
# therrme is even 1 prio 1 or 2 lane queued"): ROW, which PRIO-01 lets pass,
# is refused when the placer's barrier would hold it (held(),
# spl_spawn_place_held_jq) on ROWS: the same barrier, stuck priority-1 rows,
# this box's grace exemptions and priority-1 prerequisites; a queued row
# that can start holds every higher number (msgs d02b43dd, 9edd5141: one
# that cannot, spl_spawn_place_tier_stuck, holds none). A pinned row that can
# start refuses only a row pinned to its box (SPL-9956). In the caller's
# shell, after spl_spawn_q_p1_r.
spl_spawn_claim_barrier() {  # ROWS ROW
  # shellcheck disable=SC2034 # read by spl_spawn_place_held_jq and spl_spawn_place_p1_stuck_ids, in this scope
  local bar SPAWN_PLACE_P1_EXEMPT="$SPL_SPAWN_P1_EXEMPT" SPL_SPAWN_TIER_STUCK_IDS SPL_SPAWN_TIER_PINS
  spl_spawn_place_tier_stuck "$1"
  bar="$(spl_spawn_place_barrier "$1" "$(spl_spawn_place_p1_stuck_ids "$1" "$(spl_spawn_place_prio_exempt)")")"
  jq -e --argjson b "$bar" "$(spl_spawn_place_held_jq)"' .[0] | held($b)' >/dev/null 2>&1 < <(spl_spawn_place_pin_mark "[$2]") || return 0
  echo "claim refused ask $(jq -r "$(spl_spawn_place_prio_jq)"' "\(.ask_id[0:8]) is priority \(eprio)"' <<<"$2"): the priority barrier holds it, a higher priority ask is queued (spec 150 3.4.1; a row that cannot start holds none, SPL-9581)"
  return 1
}

# The one open ask of ROWS whose placement slug is SLUG (its id), else a
# "claim none" line, or, with no open one and one closed "placed: ..." within
# SPAWN_CLAIM_RECENT_MIN, a "claim refused" line and rc 3 (the late second
# placer: the hub row is closed before the lane map shows the seat).
spl_spawn_claim_by_slug() {  # ROWS SLUG
  local open recent mins="${SPAWN_CLAIM_RECENT_MIN:-60}"
  [[ "$mins" =~ ^[0-9]+$ ]] || mins=60
  local sel='def slug: (.placement // "" | sub("^[a-z]+:"; "")); def bare: sub("^hand-[a-z0-9]+-|^[a-z0-9]+hand-"; "");
    ($s | bare) as $b | [.[] | select((.placement // "") != "" and (slug == $s or ($b != "" and (slug | bare) == $b)))]'
  open="$(jq -r --arg s "$2" "$sel"' | map(select(.state == "open" or .state == "acked" or .state == "queued" or .state == "paused")) | .[].ask_id' <<<"$1")"
  case "$(grep -c . <<<"$open")" in
    1) printf '%s' "$open"; return 0 ;;
    0) ;;
    *) echo "claim none several open asks carry slug $2 ($(cut -c1-8 <<<"$open" | tr '\n' ' ')): pass SPAWN_ASK_ID to claim one"; return 0 ;;
  esac
  local last
  last="$(TZ=UTC jq -c --arg s "$2" --argjson since "$(( $(date -u +%s) - mins * 60 ))" "$sel"' |
    map(select(.state == "done" and ((.reason // "") | startswith("placed: "))
      and ((.updated_at // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) >= $since))) # TZ=UTC jq
    | sort_by(.updated_at) | last // empty' <<<"$1")"
  [[ -z "$last" ]] || ! spl_spawn_claim_seat_gone "$last" || return 0
  if [[ -n "$last" ]]; then
    recent="$(jq -r '"\(.ask_id[0:8]) was already \(.reason) (closed by \(.closed_by // "?") at \(.updated_at))"' <<<"$last")"
    echo "claim refused ask $recent: not starting a second seat for slug $2 (a re-seat of a seat that died: SPAWN_ASK_CLAIM=0)"
    return 3
  fi
  echo "claim none no ask carries slug $2"
}

# The ack by BY: the hub's own gate refuses another placer (ask_held) and a
# closed ask (ask_closed); either is the refusal, naming the first placer.
# The spool CLI says "hub refused: <token> (<detail>)": the detail is read
# whole, its own parentheses and colons kept ("already done by X: placed: Y").
spl_spawn_claim_ack() {  # ID BY PRIOR
  local out detail
  if out="$(spl_asks_hub ack --fleet "$LANE_FLEET" --id "$1" --by "$2" --reason "" 2>&1)"; then
    spl_asks_mirror "$(jq -c '.asks // []' <<<"$out" 2>/dev/null)" >&2
    echo "claim ok $1 prior=$3 by=$2"
    return 0
  fi
  detail="$(sed -n 's/^.*hub refused: [a-z_]* (\(.*\))[[:space:]]*$/\1/p' <<<"$out" | tail -1 | cut -c1-200)"
  case "$out" in
    *ask_held*)
      case "$detail" in
        "held by "*) echo "claim refused ask ${1:0:8} is already being placed by ${detail#held by }: not starting a second seat" ;;
        *) echo "claim refused ask ${1:0:8}: ${detail:-$(tail -1 <<<"$out" | cut -c1-200)}: not starting a second seat" ;;
      esac
      return 3 ;;
    *ask_closed*)
      echo "claim refused ask ${1:0:8} is ${detail:-closed}: not starting a second seat"
      return 3 ;;
    *ask_op_refused*)
      echo "claim refused ask ${1:0:8}: $(tail -1 <<<"$out" | cut -c1-200)"
      return 3 ;;
  esac
  do_log "WARN the hub did not take the claim of ask ${1:0:8}: $(tail -1 <<<"$out" | cut -c1-200)" >&2
  return 1
}

# Back in line after a spawn that did not start, only while BY still holds it:
# an ask another placer holds now, or one already closed, is left as it is.
spl_spawn_claim_release() {  # ID BY ROW
  if [[ "$(jq -r '.state' <<<"$3")" != acked || "$(jq -r '.acked_by // ""' <<<"$3")" != "$2" ]]; then
    echo "claim none ask ${1:0:8} is not held by $2: left as it is"
    return 0
  fi
  spl_spawn_q_op queue "$1" "$2" >/dev/null || return 1
  echo "claim released $1"
}

# ROW (an ask) closed "placed: <ID>@<box>" whose seat closed after it was
# placed (SPL-7619): one "claim none" line and rc 0; else nothing and rc 1.
# Evidence: this box's retire record of <ID> (registry.retired.tsv, column 6)
# at or after the ask's updated_at, when <box> is this box; else the hub's
# lane rows: one of <ID>@<box> done, updated at or after it, and none live.
spl_spawn_claim_seat_gone() {  # ROW
  local seat id box at ret ev="" lanes
  [[ "$(jq -r '.state // ""' <<<"$1" 2>/dev/null)" == "done" ]] || return 1
  seat="$(jq -r '.reason // ""' <<<"$1" | sed -n 's/^placed: \([a-z]-[0-9][0-9]*\)@\([a-z0-9][a-z0-9-]*\)\b.*$/\1@\2/p')"
  [[ -n "$seat" ]] || return 1
  id="${seat%@*}" box="${seat#*@}"
  at="$(TZ=UTC jq -r '.updated_at // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0' <<<"$1")"
  [[ "$at" =~ ^[0-9]+$ ]] && (( at > 0 )) || return 1
  if [[ "$box" == "${ASKS_BOX:-}" ]]; then
    ret="$(awk -F'\t' -v i="$id" '$1 == i && $6 ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z$/ { print $6 }' "$SPOOL_ROOT/registry.retired.tsv" 2>/dev/null | sort | tail -1)"
    if [[ -n "$ret" ]]; then
      ret="$(date -u -d "$(sed -E 's/^(....)(..)(..)T(..)(..)(..)Z$/\1-\2-\3T\4:\5:\6Z/' <<<"$ret")" +%s 2>/dev/null || echo 0)"
      (( ret >= at )) && ev="retired at $(date -u -d "@$ret" +%FT%TZ) on this box"
    fi
  fi
  if [[ -z "$ev" ]] && lanes="$(spl_lane_hub --fleet "$LANE_FLEET" 2>/dev/null)"; then
    ev="$(TZ=UTC jq -r --arg i "$id" --arg b "$box" --argjson at "$at" '
      [.lanes[]? | select(.agent_id == $i and .agent_box == $b)] as $r
      | if any($r[]; .state != "done") then empty else
        ($r | map(select(.state == "done" and ((.updated_at // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) >= $at))) # TZ=UTC jq
        | sort_by(.updated_at) | last // empty | "its hub lane row is done since \(.updated_at)") end' <<<"$lanes" 2>/dev/null)"
  fi
  [[ -n "$ev" ]] || return 1
  echo "claim none ask $(jq -r '.ask_id[0:8]' <<<"$1") placed $seat, which closed since ($ev): its claim is released, the re-seat goes on"
}
