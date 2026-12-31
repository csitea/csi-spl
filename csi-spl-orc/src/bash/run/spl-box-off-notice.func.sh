#!/bin/bash
#------------------------------------------------------------------------------
# @description Tell the owner ONCE that a queued job waits for a machine that
# @description is off (SPL-10170, spec 157 4.25; HUM-10, msg 9995129b). For each
# @description queued row the placer holds because the one box its brief allows
# @description ("Box-only: <box>") has no BOX line, one note goes to the row's own
# @description discussion, in that discussion's workspace, tagged to the owner
# @description (cnf env.owner.quiet_hours.human). Only the box of the dispatch
# @description lease sends. The placer starts it, detached
# @description (spl_spawn_place_box_off_start), so a slow send holds no tick.
# @description   - off since: the last BOX-0 row the box wrote at the hub. It stands
# @description     still while the box is off, so it names the outage on every box,
# @description     and a box that is back is not off, whatever an old reason says
# @description   - the marker: a hub ask (role box-off) whose id is made of the row
# @description     and that time. Closed = told. Still open = the send failed: tried
# @description     again next tick. The hub keeps a closed ask 7 days;
# @description     <asks dir>/.place.box-off keeps it on this box, and is the log
# @description   - no note: within the grace, a row its After: line or the priority
# @description     barrier holds too, a box that is cordoned, busy or DEGRADED (its
# @description     reason is another one), a row with no discussion (logged once)
# @param BOX_OFF_GRACE_MIN (optional) - minutes since the box's last row before the note, default cnf env.box.box_off_notice.grace_min, else 20
# @param SPAWN_SHARE_DISPATCH SPAWN_PLACE_CNF SPAWN_PLACE_BRIEF_DIR (optional) - as do_spl_spawn_place
# @param BOX_OFF_REPLY_CMD SPL_TOPIC_WS_CMD (optional, tests) - in place of do_spl_desk_reply / the workspace read of a discussion
# @param DRY_RUN (optional) - 1 (default, prints each note, claims and sends nothing) or 0
# @example ./run -a do_spl_box_off_notice
#------------------------------------------------------------------------------
do_spl_box_off_notice() {
  local dry="${DRY_RUN:-1}" cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" holder all rows lanes owner grace row
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  declare -F spl_brief_discussions >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || return 0
  holder="$(spl_spawn_place_dispatch)"
  [[ -n "$holder" && "${holder##*@}" == "$ASKS_BOX" ]] || { do_log "INFO the dispatch lease is not held here (${holder:-nobody}): no box-off note from this box"; return 0; }
  exec 5>>"$(spool_asks_dir)/.place.box-off.lock"
  flock -n 5 || return 0
  owner="$(yq -r '.env.owner.quiet_hours.human // ""' "$cnf" 2>/dev/null)"
  [[ "$owner" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL cnf env.owner.quiet_hours.human names no person: '$owner'"; return 1; }
  grace="${BOX_OFF_GRACE_MIN:-$(yq -r '.env.box.box_off_notice.grace_min // 20' "$cnf" 2>/dev/null)}"
  [[ "$grace" =~ ^(0|[1-9][0-9]{0,4})$ ]] || { do_log "WARN env.box.box_off_notice.grace_min '$grace' is not a whole number of minutes: 20"; grace=20; }
  all="$(spl_spawn_q_rows)" || { do_log "WARN the hub did not answer the queue read: tried again next tick"; return 0; }
  rows="$(spl_box_off_rows "$all")"
  [[ -n "$rows" ]] || return 0
  lanes="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>/dev/null)" && jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$lanes" ||
    { do_log "WARN the hub did not answer the box rows: tried again next tick"; return 0; }
  while IFS= read -r row; do
    spl_box_off_row "$holder" "$owner" "$grace" "$dry" "$lanes" "$row" </dev/null || :
  done <<<"$rows"
}

# The rows of ALL held because their only box is off, one JSON object a line:
# the hub's hold reason (spl_spawn_place_box_only_why, sent by the orch holder's
# box) says so, and the priority barrier does not hold them.
spl_box_off_rows() {  # ALL
  jq -e 'any(.[]; .hold_reason // "" | contains("no reply from"))' >/dev/null 2>&1 <<<"$1" || return 0
  spl_spawn_q_p1_r "$1" >/dev/null 2>&1 || :
  # shellcheck disable=SC2034 # read by spl_spawn_place_held_jq
  SPAWN_PLACE_P1_EXEMPT="$SPL_SPAWN_P1_EXEMPT"
  spl_spawn_place_barrier_read "$1" >/dev/null
  jq -c --argjson bar "${SPAWN_PLACE_BARRIER:-5}" "$(spl_spawn_place_held_jq)"' .[] | select(.state == "queued" and (held($bar) | not))
    | . as $r | (.hold_reason // "" | capture("^pinned to (?<b>[a-z0-9][a-z0-9-]*): no reply from \\k<b>: .*\"Box-only: \\k<b>\"")) as $m
    | {id: $r.ask_id, box: $m.b, place: ($r.placement // ""), disc: ($r.discussion // "")}' <<<"$1"
}

# One held row: 0 = told, now or before, or nothing to tell yet; 1 = next tick.
spl_box_off_row() {  # HOLDER OWNER GRACE DRY LANES ROW
  local id box place disc since at cid out ws body rc=0 f REPLY brief uuid='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
  IFS=$'\x1f' read -r id box place disc < <(jq -r '[.id, .box, .place, .disc] | join("\u001f")' <<<"$6")
  since="$(jq -r --arg i "${LANE_BOX_ROW_ID:-BOX-0}" --arg b "$box" '[.lanes[] | select(.agent_id == $i and .agent_box == $b) | .updated_at // empty] | max // ""' <<<"$5")"
  at="$(date -u -d "${since:-none}" +%s 2>/dev/null)" || { do_log "WARN box $box has no row at the hub: since when it is off is unknown, no note for ask ${id:0:8}"; return 1; }
  (( $(date +%s) - at >= $3 * 60 )) || return 0
  ! spl_spawn_after_held "$place" || return 0
  f="$(spool_asks_dir)/.place.box-off"
  cid="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-box-off:" + ":".join(sys.argv[1:])))' "$id" "$since")" || return 1
  ! grep -qs "^$cid"$'\t' "$f" || return 0
  spl_spawn_place_brief_r "${place#*:}"; brief="$REPLY"
  [[ "$disc" =~ $uuid ]] || disc="$(spl_brief_discussions "$brief" | sed -n 1p)"
  body="$(spl_box_off_body "$2" "$box" "$since" "$brief" "${place#*:}")"
  if [[ "$4" == 1 ]]; then do_log "INFO DRY_RUN would post in ${disc:-no discussion}: $body"; return 0; fi
  if [[ -z "$disc" ]]; then spl_box_off_told "$f" "$cid" "$id" "$box" "$since" "no discussion, nothing sent"; return 0; fi
  out="$(spl_asks_hub put --fleet "$LANE_FLEET" --role box-off --id "$cid" --kind task --from "$1" --topic "box-off-${id:0:8}" \
    --summary "the one note that ask ${id:0:8} waits for $box, off since $since (spec 157 4.25)" 2>/dev/null)" && out="$(jq -er '.asks[0].state' <<<"$out" 2>/dev/null)" ||
    { do_log "WARN the hub did not take the box-off marker of ask ${id:0:8}: tried again next tick"; return 1; }
  if [[ "$out" != open ]]; then spl_box_off_told "$f" "$cid" "$id" "$box" "$since" "told before, from another box"; return 0; fi
  ws="$(spl_topic_workspaces "$disc")" && [[ "$ws" != *$'\n'* ]] ||
    { do_log "WARN the workspace of discussion $disc is not known (${ws//$'\n'/, }): no note for ask ${id:0:8}, tried again next tick"; return 1; }
  spl_box_off_send "$1" "$ws" "$disc" "$2" "$body" || rc=$?
  # 7: the hub has this very text to him from the last 24 h, so an earlier try arrived
  (( rc == 0 || rc == 7 )) || { do_log "WARN the box-off note of ask ${id:0:8} was not sent (rc $rc): tried again next tick"; return 1; }
  spl_box_off_told "$f" "$cid" "$id" "$box" "$since" "sent in $ws $disc"
  spl_asks_hub "done" --fleet "$LANE_FLEET" --id "$cid" --by "$1" --reason "told the owner in $ws $disc" >/dev/null 2>&1 ||
    do_log "WARN the box-off marker of ask ${id:0:8} is not closed at the hub: only this box knows the note went out"
}

# The ledger line of one row and outage, and its log line.
spl_box_off_told() {  # FILE MARKER ASK_ID BOX SINCE WHAT
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$(date -u +%FT%TZ)" "$3" "$4" "$5" "$6" >>"$1"
  do_log "OK ask ${3:0:8} waits for $4, off since $5: $6"
}

# The note, the same text on every try. The brief's heading names the job; one
# the desk's post checks could refuse (a clock time, a hex id, "placed") is left out.
# With neither heading nor issue key (no brief on this box) its queue name does:
# two rows never share a text, which the hub would take for a repeat (rc 7).
spl_box_off_body() {  # OWNER BOX SINCE BRIEF SLUG
  local title="" key="" job
  if [[ -r "${4:-}" ]]; then
    title="$(grep -m1 '^# ' "$4" | sed -E 's/^# +//; s/^Lane brief: *//; s/ *\([A-Z][A-Z0-9]*-[0-9]+\)$//; s/[@`{}]//g' | cut -c1-160)"
    key="$(grep -m1 -E '^[*]{0,2}Issue[*]{0,2}:' "$4" | grep -oE '\b[A-Z][A-Z0-9]*-[0-9]+\b' | sed -n 1p)"
  fi
  ! grep -qiE '[0-9]:[0-9]{2}|\b[0-9a-f]{8}\b|\bplaced\b|\b[0-9]{1,2} ?[ap]m\b' <<<"$title" || title=""
  job="${title:+\"$title\"}${key:+${title:+ (}$key${title:+)}}"
  printf '@%s A job waits for a machine that is off.\n\n- The job: %s\n- The machine: %s, last heard from at %s\n\nThe job may run only on that machine, so it is not moved to another one. It starts by itself when the machine is back.' \
    "$1" "${job:-${5#"hand-$2-"}}" "$2" "$3"
}

# The note into DISC of workspace WS, as the lease holder's seat; do_spl_desk_reply's rc.
spl_box_off_send() {  # HOLDER WS DISC OWNER BODY
  local -a cmd=(timeout 120 "$PROJ_PATH/run" -a do_spl_desk_reply)
  [[ -z "${BOX_OFF_REPLY_CMD:-}" ]] || cmd=("$BOX_OFF_REPLY_CMD")
  env ENV="${LANE_ENV:-}" TENANT_ID="$2" DESK_BOX="${LANE_DESK_BOX:-$ASKS_BOX}" DESK_AGENT="${1%@*}" DESK_TASK="$3" DESK_TO="$4" DESK_KIND=note \
    DESK_BODY="$5" DESK_BODY_FILE='' DESK_FILES='' DESK_ACK=0 DRY_RUN=0 "${cmd[@]}" </dev/null >/dev/null 5>&-
}
