#!/bin/bash
#------------------------------------------------------------------------------
# @description Back-fill the issue of every queued spawn row that has none
# @description (SPL-8780; owner HUM-10, t1 2d3c710f msgs e46258bd "there are
# @description quite a lot of lanes without issues", 03e81620 "a lane should
# @description not start without an issue"). do_spl_spawn_enqueue files the
# @description issue at once since SPL-8780; this is for the rows queued
# @description before. Each queued row with a placement and no issue_key on
# @description the hub: its brief is read here, else from the hub blob; a key
# @description the brief names is recorded, else the issue is filed as the
# @description enqueue files it (status todo, the brief's title, epic, spec,
# @description class and priority) and its key goes into the brief and onto
# @description the row. The row keeps its place in line. One line per row:
# @description WOULD FILE / WOULD RECORD (dry run), FILED / RECORDED, or
# @description CANNOT with the reason; exit 1 when a live run left a row
# @description without an issue. DRY_RUN=0 holds the placer's lock on this
# @description box (nothing is placed from it meanwhile): run it on the box of
# @description the dispatch holder. A run again files only what is left.
# @param DRY_RUN (optional) - 1 (default) prints the plan and writes nothing; 0 files
# @param SPAWN_BACKFILL_POST (optional) - 1 posts each key in its topic, as an enqueue does; default 0 (no burst of posts)
# @param SPAWN_BACKFILL_LOCK_WAIT (optional) - seconds to wait for the placer's tick to end, default 300
# @param SPAWN_Q_ISSUE_CMD (optional, tests) - replaces do_spl_lane_issue LANE_ISSUE_OP=enqueue
# @param ASK_BY (optional) - the acting agent, <ID>@<box>; default this machine's orchestrator
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_spawn_queue_issue_backfill
# @example DRY_RUN=0 ./run -a do_spl_spawn_queue_issue_backfill
#------------------------------------------------------------------------------
do_spl_spawn_queue_issue_backfill() {
  local dry=1 by rows row d tmp="" n=0 bad=0 rc LANE_ISSUE_POST="${SPAWN_BACKFILL_POST:-0}"
  case "${DRY_RUN:-1}" in 1) ;; 0) dry=0 ;; *) do_log "FATAL DRY_RUN must be 1 (print only, the default) or 0, got '$DRY_RUN'"; return 1 ;; esac
  export LANE_ISSUE_POST
  declare -F spl_spawn_q_issue_load >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-queue-issue.func.sh"
  spl_spawn_q_init || return 1
  by="$(spl_asks_by)" || return 1
  spl_spawn_q_issue_load || return 1
  if (( ! dry )); then
    exec 6>>"$(spool_asks_dir)/.place.lock"
    flock -w "${SPAWN_BACKFILL_LOCK_WAIT:-300}" 6 || { do_log "FATAL a placer tick held its lock for ${SPAWN_BACKFILL_LOCK_WAIT:-300} s: nothing filed, run it again"; return 1; }
  fi
  rows="$(spl_spawn_q_rows)" || { do_log "FATAL the hub did not answer: the spawn queue lives there (rdb 0180)"; return 1; }
  d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}"
  if (( dry )); then tmp="$(mktemp -d)" || return 1; d="$tmp"; fi
  while IFS= read -r row; do
    rc=0; spl_spawn_q_backfill_row "$row" "$by" "$dry" "$d" || rc=$?
    if (( rc == 0 )); then n=$((n + 1)); else bad=$((bad + 1)); fi
  done < <(jq -c '.[] | select(.state == "queued" and (.placement // "") != "" and (.issue_key // "") == "")' <<<"$rows")
  [[ -z "$tmp" ]] || rm -rf "$tmp"
  (( dry )) || exec 6>&-
  if (( dry )); then do_log "OK DRY_RUN $n row(s) would get their issue, $bad cannot; nothing written. Re-run with DRY_RUN=0."; return 0; fi
  do_log "$( (( bad )) && echo WARN || echo OK) $n row(s) got their issue, $bad did not"
  (( bad == 0 ))
}

# One row of the back-fill: 0 = it has (or would get) its issue. D is where a
# brief that is not here goes: the briefs dir, or a throwaway one (DRY).
spl_spawn_q_backfill_row() {  # ROW BY DRY D
  local id place slug sha brief why key now
  id="$(jq -r '.ask_id' <<<"$1")"; place="$(jq -r '.placement' <<<"$1")"; sha="$(jq -r '.brief_sha // ""' <<<"$1")"
  slug="${place#*:}"
  brief="$(spl_spawn_place_brief "$slug")"
  if [[ -z "$brief" ]]; then
    [[ -n "$sha" ]] || { echo "CANNOT ${id:0:8} $place: its brief is not on this box and the hub has no copy; run this on $(jq -r '.writer_box // "the box that queued it"' <<<"$1")"; return 1; }
    ! spl_spawn_brief_refused "$1" || { echo "CANNOT ${id:0:8}: its brief is kept off $ASKS_BOX: $REPLY; run this on another box"; return 1; }  # SPL-9386
    why="$(spl_spawn_brief_fetch_one "$sha" "$4/$slug.md")" || { echo "CANNOT ${id:0:8} $place: its brief is not here and did not come from the hub: $why"; return 1; }
    brief="$4/$slug.md"
  fi
  if key="$(li_key_from_brief "$brief")"; then
    (( ! $3 )) || { echo "WOULD RECORD ${id:0:8} $place -> $key (its brief names it)"; return 0; }
  else
    why="$(LI_REFUSED='no issue' li_brief_epic_spec "$brief" 2>&1 >/dev/null)" || { echo "CANNOT ${id:0:8} $place: ${why#FATAL }"; return 1; }
    why="$(li_brief_epic_closed "$brief")"
    [[ "$why" != *$'\t'auto-closed ]] || { (( $3 )) || spl_spawn_q_enqueue_reopen "$brief" "$slug" "${why%$'\t'auto-closed}"; why=""; }
    [[ -z "$why" ]] || { echo "CANNOT ${id:0:8} $place: $why"; return 1; }
    if (( $3 )); then
      echo "WOULD FILE ${id:0:8} $place -> a new issue (todo) under $(li_brief_epic_spec "$brief" | tr '\t' ' ' | awk '{ print $2 ", " $1 }'): $(spl_lane_issue_title "$brief")"
      return 0
    fi
    why="$(spl_spawn_q_issue_locked spl_spawn_q_issue "$1" "$2" "$place" "$brief" 2>&1)" || { echo "CANNOT ${id:0:8} $place: $(grep FATAL <<<"$why" | tail -1)"; return 1; }
    key="$(li_key_from_brief "$brief")" || { echo "CANNOT ${id:0:8} $place: no key in $brief after the filing"; return 1; }
    sha=""
  fi
  # placed or closed since the list was read: never put it back in line
  now="$(spl_spawn_q_rows | jq -r --arg i "$id" '.[] | select(.ask_id == $i) | .state')"
  [[ "$now" == queued ]] || { echo "CANNOT ${id:0:8} $place: $key is in its brief, but the row is no longer queued (${now:-gone or unread}): left as it is"; return 1; }
  spl_spawn_q_op queue "$id" "$2" "" "" "" "" "" "$key" "$brief" >/dev/null || { echo "CANNOT ${id:0:8} $place: $key is in its brief, but the hub did not take it for the row; run this again"; return 1; }
  echo "$([[ -n "$sha" ]] && echo RECORDED || echo FILED) ${id:0:8} $place -> $key"
}
