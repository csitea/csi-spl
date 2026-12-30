#!/bin/bash
#------------------------------------------------------------------------------
# A START THAT FAILED (SPL-9542, spec 157 section 4.14). Before, every failed
# launch held the whole queue SPAWN_PLACE_GAP_MIN (10): on 2026-12-26 one ask
# whose box refused it (exit 8) kept 7 priority 1 rows waiting while another
# box had room. Now the launcher's exit code says which of two it was:
#   - it certainly started nothing (a refusal before any window): burns no gap,
#     as a HOLD. The row stays off that box for SPAWN_PLACE_FAIL_RETRY_MIN (10):
#     another box with room is tried first; with none the next row goes
#   - its result is not known (killed, a timeout, a request that may have left,
#     a window that opened, an exit 0 that named no lane; SPL-9730): it holds its
#     own row and its box, nothing else. The row keeps its claim at the hub, so no
#     second lane can start for it: spl_spawn_place_replied_close and _acked_free
#     close it when a lane runs, or put it back after SPAWN_PLACE_CLAIM_MIN (10)
#     quiet minutes when the hub's lane map names none. It counts as one start
#     that is coming on the box it was sent to, and no row goes to that box until
#     it answers: a beat at the hub, or a start that worked, after the failure.
#     Before, it held every start on every box for up to 10 min
# <asks dir>/.place.failed, one line per failed launch and box:
#   "<ask id>\t<box>\t<epoch>\t<exit, in words>\t<row|box|unknown|heard>\t<0|1>"
#   row = this row stays off the box, box = every row does (no tmux session, no
#   DNS, draining, not taking requests), heard = unknown, but its box started a
#   lane since; 1 = no lane started anywhere since.
# At SPAWN_PLACE_HOLD_TRIES (5) such lines the fault is no row's or box's: the
# gap holds, so a fault of the whole fleet costs 5 tries per 10 min, not all.
# Sourced by spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# The launcher's exit RC (its stderr in the file ERR), for the ledger:
# "<row|box|unknown>\t<exit in words>\t<boxes>": the other box the launcher said
# it places on, then "local" when it went on to start here instead. The codes:
# spawn-window.sh's and spawn-remote.sh's headers. 1, 4, 11, 17 and 19
# come after a window may have opened, or say nothing. An exit 8 carries
# spawn-remote's exit: 4 = the far box refused, with the exit of its own
# spawn-window when it got that far; 3 = the request did not leave, but a send
# that broke off (rc 1 or 11) may have reached the hub.
spl_spawn_place_failed_kind() {  # RC ERR
  local rc="$1" far="" words="exit $1" why="" kind=row on
  on="$(sed -n 's/^spawn-window: placing .* on \([a-z0-9][a-z0-9-]*\) (.*/\1/p' "$2" 2>/dev/null | sed -n 1p)"
  ! grep -q '^spawn-window: WARN .*: starting here instead$' "$2" 2>/dev/null || on+=" local"
  if [[ "$rc" == 8 ]]; then
    far="$(sed -n 's/^spawn-window: the spawn on SPAWN_BOX=.* did not start (spawn-remote exit \([0-9]*\))$/\1/p' "$2" 2>/dev/null | tail -1)"
    case "${far:-2}" in
      2) rc=2 ;;
      3) rc=2; ! grep -qE 'the request did not leave \(rc=(1|11)\)' "$2" || rc=1 ;;
      4) why="$(sed -n 's/^spawn-remote: refused by [^:]*: //p' "$2" | tail -1)"; rc=2
         [[ ! "$why" =~ ^spawn-window\ rc=([0-9]+): ]] || { rc="${BASH_REMATCH[1]}"; words+=", there exit $rc"; } ;;
      *) rc=1; words+=", spawn-remote exit $far" ;;
    esac
  fi
  case "$rc" in
    5|6|14) kind=box ;;
    2|3|7|9|10|12|13|15|18) [[ ! "$why" =~ ^(only\ the\ fleet\ orch\ lease|expired\ at\ |workdir\ .*is\ not\ a\ directory) ]] || kind=box ;;
    *) kind=unknown ;;
  esac
  printf '%s\t%s\t%s' "$kind" "$words" "$on"
}

# The minutes a row stays off the box its start failed on.
spl_spawn_place_failed_min() {
  local v="${SPAWN_PLACE_FAIL_RETRY_MIN:-10}"
  [[ "$v" =~ ^(0|[1-9][0-9]{0,3})$ ]] || v=10
  printf '%s' "$v"
}

# What follows a failed launch of WHAT (<vendor>:<slug>) on BOX, its row back in
# line, or claimed when the result is not known: the ledger, one WARN, one
# blocker to the holder. Returns 10 (no gap burnt, SPAWN_PLACE_FAILED_ASK = the
# ask) when it certainly started nothing, 11 (no gap either) when that is not
# known, 0 at the fifth failure in a row: the gap holds.
spl_spawn_place_failed() {  # HOLDER ASK_ID RC WHAT BOX KIND OUT
  local f box on kind words now min n next back="back in line" at="it is back at position 1"
  IFS=$'\x1f' read -r kind words on <<<"${6//$'\t'/$'\x1f'}"
  f="$(spool_asks_dir)/.place.failed"; now="$(date +%s)"; min="$(spl_spawn_place_failed_min)"
  box="${on##* }" box="${box:-${5:-local}}"; [[ "$box" != local ]] || box="${ASKS_BOX:-this box}"
  [[ "$on" != *" local" ]] || spl_spawn_place_failed_line "$2" "${on% local}" "its request came back" row 0
  spl_spawn_place_failed_line "$2" "$box" "$words" "$kind"
  spl_spawn_place_reason "$2" "its start failed on $box ($words)"
  n="$(awk -F'\t' -v t="$(( now - min * 60 ))" '$3 >= t && $6 == 1' "$f" | grep -c .)"
  if [[ "$kind" == unknown ]]; then
    back="it stays claimed" at="its row stays claimed"
    next="its result is not known: the row starts again only when no lane of it is seen for ${SPAWN_PLACE_CLAIM_MIN:-10} min"
    if (( n >= ${SPAWN_PLACE_HOLD_TRIES:-5} )); then next+="; $n starts failed and none worked since, so no other start for ${SPAWN_PLACE_GAP_MIN:-10} min"
    else next+="; the other rows go on, none to $box until it answers (SPL-9730)"; fi
  elif (( n >= ${SPAWN_PLACE_HOLD_TRIES:-5} )); then
    next="nothing was started; $n starts failed and none worked since, so no other start for ${SPAWN_PLACE_GAP_MIN:-10} min"
  else
    next="nothing was started; it goes to another box with room, to $box again after $min min; no other row waits for it"
  fi
  do_log "WARN ask ${2:0:8}: the launch of $4 failed (exit $3): $back; on $box ($words): $next (SPL-9542)"
  spl_spawn_q_send "$1" "$1" blocker spawn-queue "**SPAWN QUEUE: the launch of ask ${2:0:8} ($4) failed** (spawn-window exit $3) on $box; $at: $next. Last lines: $(tail -3 <<<"$7" | tr '\n' ' ' | cut -c1-400)" || true
  (( n < ${SPAWN_PLACE_HOLD_TRIES:-5} )) || return 0
  if [[ "$kind" == unknown ]]; then spl_spawn_place_failed_coming "$box"; return 11; fi
  # shellcheck disable=SC2034 # read by spl_spawn_place_take_next, the fill and the flights
  SPAWN_PLACE_FAILED_ASK="$2"; return 10
}

# One line of the ledger, in place of ASK_ID's line for BOX; those over an hour
# old go.
spl_spawn_place_failed_line() {  # ASK_ID BOX WORDS KIND [0|1]
  local f now; f="$(spool_asks_dir)/.place.failed"; now="$(date +%s)"
  [[ -n "$2" ]] || return 0
  { awk -F'\t' -v a="$1" -v b="$2" -v t="$(( now - 3600 ))" '$3 >= t && !($1 == a && $2 == b)' "$f" 2>/dev/null
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$now" "$3" "$4" "${5:-1}"; } >"$f.$$" && mv -f "$f.$$" "$f"
}

# SPL-9730: a start on BOX that may have worked is one of this run's starts, and
# BOX was filled by it: no normal start there either while it would pass the band.
spl_spawn_place_failed_coming() {  # BOX
  # shellcheck disable=SC2034 # spl_spawn_place_fill_note reads it
  local SPAWN_PLACE_FILL_NOW="$1"
  declare -p SPAWN_PLACE_FILL_CNF >/dev/null 2>&1 || declare -gA SPAWN_PLACE_FILL_CNF=()
  spl_spawn_place_fill_note sent
}

# SPL-9730: the asks whose start on BOX ("" = any box) may have worked, of the
# last coming_min minutes, one per line.
spl_spawn_place_failed_unsure() {  # BOX
  awk -F'\t' -v b="$1" -v t="$(( $(date +%s) - ${SPAWN_PLACE_FILL_CNF[coming_min]:-10} * 60 ))" \
    '$3 >= t && ($5 == "unknown" || $5 == "heard") && (b == "" || $2 == b) { print $1 }' "$(spool_asks_dir)/.place.failed" 2>/dev/null
  return 0
}

# SPL-9730: the boxes that have not answered since a start there whose result is
# not known, or, within SPAWN_PLACE_DARK_RETRY_MIN (30), since a launch that got
# no reply (.place.dark; then one row tries it again), space separated.
# Answered: this box always; another one with a beat at the hub after that try.
# A hub that does not answer proves nothing: the box stays out.
spl_spawn_place_failed_silent() {
  local d b at asked=0 beats="" out=""; d="$(spool_asks_dir)"
  while IFS=$'\t' read -r b at; do
    [[ -n "$b" && "$b" != "${ASKS_BOX:-}" ]] || continue
    (( asked )) || { asked=1; beats="$(spl_lane_spool box-beat list --since 15m 2>/dev/null)"; }
    TZ=UTC jq -e --arg b "$b" --argjson t "$at" '[.rows[]? | select(.box == $b) | (.beat_at // "" | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch 0)] | (max // 0) > $t' \
      >/dev/null 2>&1 <<<"${beats:-{\}}" || out+="${out:+ }$b"
  done < <({ awk -F'\t' '$5 == "unknown" { print $2 "\t" $3 }' "$d/.place.failed" 2>/dev/null; awk -F'\t' -v t="$(( $(date +%s) - ${SPAWN_PLACE_DARK_RETRY_MIN:-30} * 60 ))" '$4 > t { print $2 "\t" $4 }' "$d/.place.dark" 2>/dev/null; } |
    awk -F'\t' -v t="$(( $(date +%s) - 3600 ))" '$2 >= t && $2 > m[$1] { m[$1] = $2 } END { for (b in m) print b "\t" m[b] }')
  printf '%s' "$out"
}

# A lane of ASK_ID started on BOX: the ask's lines and those that kept every row
# off BOX go (another box's stay), BOX is heard, and no older failure counts for
# the gap any more.
spl_spawn_place_failed_clear() {  # ASK_ID BOX
  local f; f="$(spool_asks_dir)/.place.failed"
  [[ -s "$f" ]] || return 0
  awk -F'\t' -v OFS='\t' -v a="$1" -v b="$2" '($5 == "box" && $2 != b) || ($5 != "box" && $1 != a) { $6 = 0; if ($5 == "unknown" && $2 == b) $5 = "heard"; print }' "$f" >"$f.$$" && mv -f "$f.$$" "$f"
}

# "ask <id8> on <box> (<exit>)" of the launch that failed since LAST, the epoch
# of the last launch, for the gap's hold line; 1 when there is none. The 5 s: a
# start in flight is written down just before its gap starts.
spl_spawn_place_failed_last() {  # LAST
  awk -F'\t' -v t="$(( $1 - 5 ))" '$3 >= t { l = "ask " substr($1, 1, 8) " on " $2 " (" $4 ")" (($5 == "unknown") ? ", its result is not known" : "") }
    END { if (l == "") exit 1; printf "%s", l }' "$(spool_asks_dir)/.place.failed" 2>/dev/null
}

# 2h. The rows and the boxes they stay off. Each launchable row gets _x = the
# boxes its start failed on in the last SPAWN_PLACE_FAIL_RETRY_MIN, and those
# that take no row now; the picks leave them out (spl_spawn_place_gap_box, the
# fill, the take). A row whose own box is one of them (its pin, or the box an
# agy login or a review seat's fall-over chose, _b), or whose start failed and no other box has room, leaves the line
# with its .place.wait line, so it holds no row behind it. The same for the boxes
# where a pinned row of a higher priority goes first (_pb, SPL-9956). Prints ROWS
# minus the held ones.
spl_spawn_place_failed_hold() {  # MARKED ROWS
  local f id slug b own at pb bf rows why silent held=() rx="^its start failed on |^it goes to [^ ]+, which has not answered|^it stays off "
  f="$(spool_asks_dir)/.place.failed"
  silent="$(spl_spawn_place_failed_silent)"
  [[ -s "$f" || -n "$silent" || "$1" == *'"_x"'* || "$1" == *'"_pb"'* ]] || { spl_spawn_place_wait_keep held "" "$rx"; printf '%s' "$1"; return 0; }
  rows="$(jq -c --argjson t "$(( $(date +%s) - $(spl_spawn_place_failed_min) * 60 ))" --arg silent "$silent" --rawfile f <(cat "$f" 2>/dev/null) '
    [$f | split("\n")[] | select(. != "") | split("\t") | select((.[2] | tonumber) > $t and (.[4] == "row" or .[4] == "box"))] as $l
    | ($silent | split(" ") | map(select(. != ""))) as $quiet
    | map(del(._x, ._xo) | .ask_id as $i | (._pb // []) as $pb | [$l[] | select(.[0] == $i)] as $o | ([$o[], ($l[] | select(.[4] == "box"))] | map(.[1]) + $quiet + $pb | unique) as $x
      | if ._l and .state == "queued" and ($x | length) > 0 then . + {_x: $x} + (if ($o | length) > 0 then {_xo: ($o | map(.[1] + " (" + .[3] + ")") | join(", "))} else {} end) else . end)' <<<"$1")" ||
    { printf '%s' "$1"; return 0; }
  while IFS=$'\x1f' read -r id slug b own at pb bf; do
    [[ -n "$id" ]] || continue
    spl_spawn_place_pin_r "$slug"
    if [[ -n "$b" && -z "$REPLY" && "$bf" == true && " $at " == *" $b "* ]]; then
      # only the window ceiling's pick named it (spl_spawn_place_full_hold): pick again
      b="" rows="$(jq -c --arg i "$id" 'map(if .ask_id == $i then del(._b, ._bf) else . end)' <<<"$rows")"
    fi
    b="${b:-$REPLY}"
    if [[ -n "$b" ]]; then
      [[ " $at " == *" $b "* ]] || continue
      why="its start failed on ${own:-$b, as another row}, the box it goes to"
      [[ -n "$own" || " $silent " != *" $b "* ]] || why="it goes to $b, which has not answered since a start there whose result is not known (SPL-9730)"
    else
      [[ -n "$own$pb" ]] || continue
      ! spl_spawn_place_gap_box "$(jq -c --arg i "$id" '.[] | select(.ask_id == $i)' <<<"$rows")" >/dev/null || continue
      why="its start failed on $own and no other box has room"
    fi
    [[ -n "$own" || -z "$pb" || ( -n "$b" && " $pb " != *" $b "* ) ]] ||
      why="it stays off $pb, where a pinned row of a higher priority goes first (SPL-9956), and $([[ -n "$b" ]] && printf 'it goes to %s' "$b" || printf 'no other box has room')"
    [[ "$why" == "it "* ]] || why+=": tried there again $(spl_spawn_place_failed_min) min after"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued, the next row goes (SPL-9542)" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(._x) | [.ask_id, (.placement // "" | sub("^[^:]*:"; "")), ._b // "", ._xo // "", (._x | join(" ")), (._pb // [] | join(" ")), (._bf // false | tostring)] | join("\u001f")' <<<"$rows")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "$rx"
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not) | del(._xo)]' <<<"$rows"
}

# The boxes ROW stays off, space separated ("" = none).
spl_spawn_place_failed_boxes() {  # ROW
  [[ "$1" != *'"_x"'* ]] || jq -r '._x // [] | join(" ")' <<<"$1"
}
