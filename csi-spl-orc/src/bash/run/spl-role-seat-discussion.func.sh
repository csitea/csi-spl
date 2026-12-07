#!/bin/bash
#------------------------------------------------------------------------------
# @description Give a role seat <id>@<box> its own discussion (spec 153 3.38,
# @description SPL-7129; owner HUM-10, t1 7eb7ac4f, msgs 102460bf and d27001a8:
# @description "each time a new role seat is seated it will get it's own
# @description discussion"). Idempotent, in this order:
# @description   1. the seat's lane-map row already names its discussion (a
# @description      topic of the channel with the title below): kept. Any
# @description      other topic on the row (an ask's or an alert's a spawn
# @description      left there, SPL-7422) is never kept: 2 or 3 replace it;
# @description   2. the channel (default `system`) has a topic titled
# @description      "Role seat <id>@<box> - <role>": that one;
# @description   3. else it posts that topic (do_spl_desk_post, as the seat
# @description      itself on this machine's desk).
# @description Then the seat's row is put with that topic (do_spl_lane_put),
# @description its other fields kept, so the Lanes page links it instead of
# @description "unknown". A second run posts and puts nothing. The spawn path
# @description runs it for a role seat whose put names no topic
# @description (spawn-core.inc.sh _spawn_lane_put_live). Prints one JSON line
# @description {seat, box, title, topic, source: row|channel|created|none}.
# @description Dry run unless DRY_RUN=0: it reads, it never posts or puts.
# @description A desk that moved under another user's 0700 root (spec 069
# @description 8.3.1, do_spl_desk_move): the whole action re-runs as that user
# @description (spl_desk_action_hop), as do_spl_desk_post does; the topic list
# @description and the post read and sign with that desk (R7 a-299 W1).
# @description Every FATAL goes to stderr: the helpers run in $(...).
# @param ROLE_SEAT (required) - the role seat, 001..003 of any vendor letter, e.g. c-002 or c-002@box-b
# @param ROLE_SEAT_BOX (optional) - the seat's box when ROLE_SEAT has no @<box>; default this machine's desk box (spl_desk_box_default)
# @param ROLE_SEAT_CHANNEL (optional) - the channel of the discussions, default system
# @param ROLE_SEAT_POSTER (optional) - the agent that reads and posts, default the seat's own id (seated on this machine's desk)
# @param ENV TENANT_ID (optional) - default the lane map's (lease.conf LEASE_ENV / LEASE_TENANT)
# @param LANE_REPO LANE_BRANCH LANE_SCOPE LANE_FILES (optional) - the row's fields; default the hub row's (the spawn path passes its own)
# @param ROLE_SEAT_TOPICS_CMD ROLE_SEAT_POST_CMD (optional, tests) - replace do_spl_topic_list and do_spl_desk_post (same env, same JSON)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ROLE_SEAT=c-002 ./run -a do_spl_role_seat_discussion
# @example ROLE_SEAT=c-001@box-b DRY_RUN=0 ./run -a do_spl_role_seat_discussion
#------------------------------------------------------------------------------
declare -F spl_lane_init >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"

do_spl_role_seat_discussion() {
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  local seat="${ROLE_SEAT:-}" box="${ROLE_SEAT_BOX:-}" channel="${ROLE_SEAT_CHANNEL:-system}" dry=1
  [[ "$seat" == *@* ]] && { box="${seat#*@}"; seat="${seat%%@*}"; }
  [[ -n "$box" ]] || box="$(spl_desk_box_default)"
  channel="${channel#\#}"
  spl_is_role_seat "$seat" ||
    { do_log "FATAL ROLE_SEAT must be a role seat (001..003 of any vendor letter), got '${ROLE_SEAT:-}'"; return 1; }
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL the seat's box must be ONE box id, got '$box'"; return 1; }
  [[ "$channel" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || { do_log "FATAL ROLE_SEAT_CHANNEL must be a channel id, got '${ROLE_SEAT_CHANNEL:-}'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL no fleet (LANE_FLEET / LEASE_FLEET in lease.conf): no lane map to record the seat's discussion in"; return 1; }
  spl_rsd_hop "$seat" "$box" "$channel"; local hrc=$?
  (( hrc == 255 )) || return "$hrc"
  local title row was topic="" source=none poster="${ROLE_SEAT_POSTER:-$seat}"
  title="Role seat $seat@$box - $(spl_rsd_role "$seat")"
  row="$(spl_rsd_row "$seat" "$box")" || return 1
  was="$(jq -r '.topic // ""' <<<"${row:-{\}}")"
  topic="$(spl_rsd_find "$channel" "$poster" "$title" "$was")" || return 1
  if [[ -n "$topic" && "$topic" == "$was" ]]; then
    source=row
  elif [[ -n "$topic" ]]; then
    source=channel
  fi
  if spl_rsd_uuid "$was" && [[ "$source" != row ]]; then
    do_log "INFO the row of $seat@$box names $was, which is not its discussion '$title': replaced (SPL-7422)" >&2
  fi
  if (( dry )); then
    [[ "$source" == none ]] && do_log "INFO DRY_RUN would post '$title' into #$channel as $poster"
    [[ "$source" != row ]] && do_log "INFO DRY_RUN would put the lane row of $seat@$box with ${topic:-that new topic}"
    spl_rsd_print "$seat" "$box" "$title" "$topic" "$source"
    do_log "OK DRY_RUN nothing was posted or put. Re-run with DRY_RUN=0."
    return 0
  fi
  if [[ "$source" == none ]]; then
    topic="$(spl_rsd_post "$channel" "$poster" "$title" "$seat" "$box")" || return 1
    source=created
  fi
  if [[ "$source" != row || -n "${LANE_SCOPE+x}${LANE_BRANCH+x}${LANE_REPO+x}${LANE_FILES+x}" ]]; then
    spl_rsd_put "$seat" "$box" "$topic" "$row" || return 1
  fi
  spl_rsd_print "$seat" "$box" "$title" "$topic" "$source"
  do_log "OK role seat $seat@$box: discussion $topic ($source)"
}

# spl_rsd_hop ID BOX CHANNEL: when the desk moved under another user's root,
# this action again as that user, its rc; 255 when it runs here. A LANE_* row
# field goes along only when the caller set it: an empty one would blank the
# row's field (spl_rsd_put keeps the hub's for an unset one).
spl_rsd_hop() {
  local u v poster="${ROLE_SEAT_POSTER:-$1}"
  u="$(spl_desk_action_hop_to "$LANE_TENANT" "$LANE_DESK_BOX")" || return 255
  local -a vars=(LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX ROLE_SEAT_TOPICS_CMD ROLE_SEAT_POST_CMD)
  for v in LANE_REPO LANE_BRANCH LANE_SCOPE LANE_FILES; do [[ -z "${!v+x}" ]] || vars+=("$v"); done
  ROLE_SEAT="$1" ROLE_SEAT_BOX="$2" ROLE_SEAT_CHANNEL="$3" ROLE_SEAT_POSTER="$poster" ENV="${ENV:-$LANE_ENV}" \
    spl_desk_action_hop do_spl_role_seat_discussion "$u" "$LANE_TENANT" "$LANE_DESK_BOX" "$poster" \
    ROLE_SEAT ROLE_SEAT_BOX ROLE_SEAT_CHANNEL ROLE_SEAT_POSTER "${vars[@]}"
}

# spl_rsd_role ID: the seat's role (SPEC-spool-fleet-roles.md section 1).
spl_rsd_role() {
  case "${1##*-}" in
    001) echo orchestrator ;;
    002) echo "master dispatcher" ;;
    *) echo "failover dispatcher" ;;
  esac
}

spl_rsd_uuid() { [[ "${1:-}" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]; }

# spl_rsd_row ID BOX: the seat's hub row on BOX (JSON), "" for none.
spl_rsd_row() {
  local rows
  rows="$(spl_lane_hub --fleet "$LANE_FLEET" 2>&1)" ||
    { do_log "FATAL the lane map did not answer: $(tail -1 <<<"$rows")" >&2; return 1; }
  jq -c --arg a "$1" --arg b "$2" '[.lanes[]? | select(.agent_id == $a and .agent_box == $b)] | first // empty' <<<"$rows" 2>/dev/null
}

# spl_rsd_find CHANNEL POSTER TITLE [ROW_TOPIC]: the id of CHANNEL's topic
# titled TITLE: ROW_TOPIC when it is one of them, else the newest; "" for
# none. Read-only.
spl_rsd_find() {
  local out
  out="$(ENV="${ENV:-$LANE_ENV}" TENANT_ID="${TENANT_ID:-$LANE_TENANT}" DESK_BOX="${DESK_BOX:-$LANE_DESK_BOX}" CHANNEL="$1" DESK_AGENT="$2" TOPIC_ALL=1 TOPIC_LIMIT=100 DRY_RUN=0 \
    "${ROLE_SEAT_TOPICS_CMD:-do_spl_topic_list}" 2>&1)" ||
    { do_log "FATAL the topics of #$1 as $2 were not read: $(tail -1 <<<"$out")" >&2; return 1; }
  grep -E '^\{' <<<"$out" | tail -1 |
    jq -r --arg t "$3" --arg row "${4:-}" '[.topics[]? | select((.subject // "" | sub("^#+ +"; "")) == $t) | .task_id]
      | (map(select(. == $row)) | first) // first // ""'
}

# spl_rsd_post CHANNEL POSTER TITLE ID BOX: posts the seat's discussion, prints its id.
spl_rsd_post() {
  local out new body
  body="$3

The discussion of role seat $4 on $5: how this role operates, refined here
(owner HUM-10, t1 7eb7ac4f, msg 102460bf). Every seating of $4 on $5 finds
it again (do_spl_role_seat_discussion); the Lanes page links it."
  out="$(ENV="${ENV:-$LANE_ENV}" TENANT_ID="${TENANT_ID:-$LANE_TENANT}" DESK_BOX="${DESK_BOX:-$LANE_DESK_BOX}" DESK_CHANNEL="$1" DESK_AGENT="$2" DESK_BODY="$body" \
    DESK_BODY_FILE="" DESK_KIND=note DESK_FILES="" DESK_TYPED_BY="" DRY_RUN=0 "${ROLE_SEAT_POST_CMD:-do_spl_desk_post}" 2>&1)" ||
    { do_log "FATAL '$3' was not posted into #$1 as $2: $(tail -1 <<<"$out")" >&2; return 1; }
  new="$(grep -E '^\{' <<<"$out" | tail -1 | jq -r '.send.task_id // empty' 2>/dev/null)"
  spl_rsd_uuid "$new" || { do_log "FATAL the post of '$3' named no topic id: $(tail -1 <<<"$out")" >&2; return 1; }
  printf '%s' "$new"
}

# spl_rsd_put ID BOX TOPIC ROW: the seat's live row with TOPIC; a LANE_* the
# caller set wins, else the hub row's field.
spl_rsd_put() {
  local was="${4:-{\}}"
  rsd_was() { jq -r --arg k "$1" '.[$k] // "" | if type == "array" then join(",") else . end' <<<"$was"; }
  LANE_AGENT="$1" LANE_BOX="$2" LANE_TOPIC="$3" LANE_STATE=live \
    LANE_REPO="${LANE_REPO-$(rsd_was repo)}" LANE_BRANCH="${LANE_BRANCH-$(rsd_was branch)}" \
    LANE_SCOPE="${LANE_SCOPE-$(rsd_was scope)}" LANE_FILES="${LANE_FILES-$(rsd_was files)}" do_spl_lane_put
}

spl_rsd_print() {
  jq -cn --arg seat "$1" --arg box "$2" --arg title "$3" --arg topic "$4" --arg source "$5" \
    '{seat: $seat, box: $box, title: $title, topic: $topic, source: $source}'
}
