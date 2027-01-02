#!/bin/bash
#------------------------------------------------------------------------------
# @description A paused discussion frees its lanes at a safe point, and its
# @description Resume restarts the interrupted work as fresh lanes (spec 179
# @description 3.3.2 and 4.2 step 3, row B5; owner HUM-10: "Pause all agents
# @description on this discussion. No need to stand by", "once a lane is paused
# @description - all of the resources it was reserviing must be released , but
# @description once requested it should be possible to be restartd albeit in
# @description slower fassion"). It asks the hub for the live lanes of THIS box
# @description whose topic is paused (`spool lane --paused --box <box>`,
# @description lane_op paused) and judges each one by its own brief, as the
# @description archive does (spl_archived_seat_topics: bound to the topic of
# @description any `Ask-Topic:`, `Task:`, `Topic:` or `Discussion:` line, so an
# @description R7 seat whose Ask-Topic: is its review ask is bound to the topic
# @description it reviews too, SPL-7169; a standing seat's heading when it has
# @description none). Skipped, a line of
# @description the output only: a role seat (001-003), a seat on the desks of a
# @description whole workspace, a multi-topic standing seat (it binds to no one
# @description topic), a lane bound to another topic or none, one whose brief
# @description was written after the pause, one not running here.
# @description A lane at a safe point (worktree clean, nothing unpushed, no
# @description push RUNNING, no busy child such as a pre-push or a test run)
# @description ends: its issue goes onhold (an issue the pause already holds,
# @description issue_held, is not written: only lifetime/issue-end, the hub owns
# @description its status until Resume), one row in
# @description <spool root>/dispatch/paused-lanes.tsv with a copy of its brief,
# @description then tmux-close-window.sh --agent <id> --retire (window closed,
# @description id retired, desk seat dropped, lane row done, worktree listed for
# @description the disk sweep, never removed). A dirty or busy lane gets its
# @description work snapshotted to refs/heads/wip/<branch> (do_spl_lane_wip_push)
# @description and ONE `PAUSED` note from the orch role seat, which lets its
# @description /exit-clean pass once it ended its issue onhold. One still
# @description running N minutes after the pause (the paused topic's workspace
# @description setting pause_stop_after_min, on the hub's row; default 17,
# @description SPL-7187) is snapshotted again, its agent's process groups are
# @description STOPPED (SIGTERM, then SIGKILL after PAUSED_STOP_GRACE_S), even
# @description mid-push or mid-pre-push, and it is closed the same way; a
# @description failed snapshot stops and closes it too and names the lost work
# @description in one blocker to the orchestrator.
# @description Resume: a row of paused-lanes.tsv whose topic the hub reads as
# @description live again, and whose issue is still open, becomes a resume
# @description brief <slug>-resume-<ts>.md in the briefs dir (the old brief,
# @description its issue, its wip ref and the Restart card to read first), a
# @description spawn ask (do_spl_ask_put) queued with
# @description SPAWN_PLACE=<vendor>:<resume slug> (do_spl_spawn_enqueue), and a
# @description note to the dispatch lease holder; then the row goes. A hub that
# @description does not answer frees nothing and resumes nothing (spec 179 7.3).
# @description Free up resources and Close lane (SPL-7064, spec 186 addendum):
# @description the hub answers, in the same read, the live lanes of a topic with
# @description a fresh free-up request (topic_free_at, topic_free_by,
# @description topic_free_scope all|lanes, no topic_paused_at). They are freed
# @description by the same verdict, free and drain, with the reason "resources
# @description freed by <by> at <at>", a FREED note instead of PAUSED, and NO
# @description paused-lanes.tsv row: nothing resumes, the topic stays open.
# @description Scope lanes skips a standing seat ("# ... standing ... seat").
# @description Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param LANE_FLEET / LANE_BOX / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @param PAUSED_DRAIN_MAX_MIN (optional) - minutes after the pause a lane still running is stopped and closed when the hub's row carries no pause_stop_after_min (an older hub), default 17 (1..1440)
# @param PAUSED_STOP_GRACE_S (optional) - seconds between the SIGTERM and the SIGKILL of a lane's process groups, default 10 (0..120)
# @param PAUSED_SEATS_GROUPS_CMD (optional, tests) - replaces the process group lookup: gets `<id>`, prints `<pgid> <user>` lines
# @param PAUSED_SEATS_KILL_CMD (optional, tests) - replaces the signal: gets `<TERM|CONT|KILL|0> <pgid> <user>`; for 0, rc 0 while the group lives
# @param PAUSED_DEAD_MAX_MIN (optional) - minutes a lane that ended onhold for the pause may have no window or agent process before ONE blocker, default 30 (1..1440)
# @param PAUSED_SEATS_FROM (optional) - the PAUSED note's, the ask's and the blocker's sender, default the orch role seat
# @param PAUSED_SEATS_STATE_DIR (optional) - the dedup keys, default $XDG_STATE_HOME/csi-spl/paused-seats-free
# @param PAUSED_SEATS_RUN (optional, tests) - replaces ./run for do_spl_lane_issue, do_spl_lane_wip_push, do_spl_issue_status, do_spl_ask_put and do_spl_spawn_enqueue
# @param PAUSED_SEATS_CLOSE_CMD (optional, tests) - replaces tmux-close-window.sh: gets `--agent <id> --retire`
# @param PAUSED_SEATS_SEND (optional, tests) - the sender script, default spool-send.sh
# @param PAUSED_SEATS_BUSY_CMD (optional, tests) - gets `<id> <worktree>`, prints why the lane is busy, nothing when idle
# @param PAUSED_SEATS_ALIVE_CMD (optional, tests) - gets `<id>`, rc 0 when the lane's window and agent process live, 1 when gone
# @param PAUSED_SEATS_HOLDER (optional) - the dispatch lease holder <id>@<box>; default LEASE_CMD=show do_spl_dispatch_lease
# @param SPAWN_PLACE_BRIEF_DIR (optional) - where the resume brief goes, default <spool root>/dispatch/briefs
# @param LANE_HUB_CMD / LANE_PANES_CMD / ARCHIVED_SEATS_DESKS_CMD (optional, tests) - as do_spl_archived_seats_free
# @example ./run -a do_spl_paused_seats_free
# @example DRY_RUN=0 ./run -a do_spl_paused_seats_free
#------------------------------------------------------------------------------
do_spl_paused_seats_free() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 json live row v n_free=0 n_drain=0
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if [[ ! "${PAUSED_DRAIN_MAX_MIN:-17}" =~ ^[1-9][0-9]{0,3}$ ]] || (( ${PAUSED_DRAIN_MAX_MIN:-17} > 1440 )); then
    do_log "FATAL PAUSED_DRAIN_MAX_MIN must be 1..1440 minutes, got ${PAUSED_DRAIN_MAX_MIN:-}"; return 1
  fi
  if [[ ! "${PAUSED_STOP_GRACE_S:-10}" =~ ^(0|[1-9][0-9]{0,2})$ ]] || (( ${PAUSED_STOP_GRACE_S:-10} > 120 )); then
    do_log "FATAL PAUSED_STOP_GRACE_S must be 0..120 seconds, got ${PAUSED_STOP_GRACE_S:-}"; return 1
  fi
  if [[ ! "${PAUSED_DEAD_MAX_MIN:-30}" =~ ^[1-9][0-9]{0,3}$ ]] || (( ${PAUSED_DEAD_MAX_MIN:-30} > 1440 )); then
    do_log "FATAL PAUSED_DEAD_MAX_MIN must be 1..1440 minutes, got ${PAUSED_DEAD_MAX_MIN:-}"; return 1
  fi
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LEASE_FLEET unset): no lane map, nothing to free"; return 0; }
  spl_archived_seats_role_check || return 1 # SPL-10393
  json="$(spl_lane_hub --fleet "$LANE_FLEET" --paused --box "$LANE_BOX" 2>&1)"
  if ! jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$json"; then
    do_log "FATAL the hub did not answer the paused-lanes read of $LANE_BOX (a spool binary older than spec 179 B2 has no --paused): nothing freed, nothing resumed. $(head -c 300 <<<"$json")"
    return 1
  fi
  live="$(spl_lane_live_here)"
  if [[ "$live" == null ]]; then
    do_log "WARN no tmux server to read on $LANE_BOX: nothing freed"
  else
    while IFS= read -r row; do
      [[ -n "$row" ]] || continue
      v="$(spl_paused_seat_verdict "$root" "$row" "$live")"
      # a lane the Pause click stopped (do_spl_paused_sigstop) continues to save and
      # exit; one not stopped yet is marked released, never stopped after this (R7 W2)
      [[ "$v" == skip* ]] || spl_paused_sigstop_locked "$(jq -r .agent_id <<<"$row")" spl_paused_sigcont "$root" \
        "$(jq -r .agent_id <<<"$row")" drain "$dry" "$(jq -r .topic <<<"$row")" "$(jq -r '.topic_paused_at // ""' <<<"$row")"
      case "$v" in
        skip*) do_log "INFO $(jq -r .agent_id <<<"$row"): ${v#skip$'\t'}" ;;
        free) n_free=$((n_free + 1)); spl_paused_seat_free "$root" "$row" "$dry" "" ;;
        drain*) n_drain=$((n_drain + 1)); spl_paused_seat_drain "$root" "$row" "$dry" "${v#drain$'\t'}" ;;
      esac
    done < <(jq -c '.lanes[]' <<<"$json")
  fi
  spl_paused_sigcont_live "$root" "$dry" "$json"
  PAUSED_SEATS_LIVE="$live" spl_paused_seats_resume "$root" "$dry"
  v="freed"; ((dry)) && v="to free (dry run)"
  do_log "OK $LANE_BOX: $n_free lane(s) $v at a safe point, $n_drain busy or dirty (PAUSED)"
}

# spl_paused_lane_topics ROOT ID -> the topics ID's brief binds it to (full
# uuid or 8 hex), one per line, nothing for none. The archive's reading
# (spl_archived_seat_topics: every Ask-Topic:, Task:, Topic: and Discussion:
# line, SPL-7169), else a single-topic standing seat's heading.
spl_paused_lane_topics() {
  local brief="$1/$2/lifetime/brief.md" t
  declare -F spl_archived_seat_topics >/dev/null 2>&1 || return 0
  t="$(spl_archived_seat_topics "$brief")"
  [[ -n "$t" ]] || t="$(spl_archived_seat_binding "$(grep -m1 '^# ' "$brief" 2>/dev/null | grep -iE 'standing .*seat' | sed -E 's/^# [^:]*:/Topic:/')")"
  [[ -z "$t" ]] || printf '%s\n' "$t"
}

# spl_paused_lane_why ID [ROOT] -> "topic <t8> paused by <by> since <at>" when
# ID is no role seat and its brief binds it to a paused topic; 1 otherwise,
# also when the hub does not answer (the rotation then acts as before; the
# hub's onSend still refuses a post into the topic). The one check of the
# rotation, the restart and the watchdog takeover (spec 179 5.2 row 6).
spl_paused_lane_why() {
  local id="$1" root="${2:-${SPOOL_ROOT:-/var/spool-hub}}" t p
  declare -F spl_topic_paused >/dev/null 2>&1 || return 1
  spl_is_role_seat "$id" 2>/dev/null && return 1
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    p="$(spl_topic_paused "$t")" || continue
    printf 'topic %s paused by %s since %s\n' "${t:0:8}" "${p%% *}" "${p#* }"; return 0
  done < <(spl_paused_lane_topics "$root" "$id")
  return 1
}

# spl_paused_topic_seed_line ID [BRIEF]: rotation / restart seed backstop
# (SPL-7068 Fix 4). Reads `spool lane --paused --topic <Ask-Topic>` via
# spl_paused_lane_why; prints nothing when live, role seat, or hub silent.
spl_paused_topic_seed_line() {
  local id="$1" root="${SPOOL_ROOT:-/var/spool-hub}" why
  why="$(spl_paused_lane_why "$id" "$root")" || return 0
  printf '\n## Topic paused: snapshot, then /exit-clean (spec 179)\n\n'
  printf 'PAUSED: %s. Do not post in the topic and do not continue new work.\n' "$why"
  printf 'topic paused: snapshot, then /exit-clean:\n'
  printf '1. Snapshot dirty/unpushed work: `ID=%s DRY_RUN=0 ./run -a do_spl_lane_wip_push`\n' "$id"
  printf "2. End your issue onhold: \`AGENT_ID=%s LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='discussion %s' DRY_RUN=0 ./run -a do_spl_lane_issue\`\n" "$id" "$why"
  printf '3. Run `/exit-clean` (the exit gate passes on PAUSED).\n\n'
}

# spl_paused_seat_verdict ROOT ROW LIVE -> `free` (a safe point), `drain<TAB>why`
# (busy or dirty) or `skip<TAB>why`. ROW is one lane_op paused row (JSON).
spl_paused_seat_verdict() {
  local root="$1" row="$2" live="$3" id topic at spawned bound line wt
  IFS=$'\t' read -r id topic at < <(jq -r '[.agent_id, .topic, (.topic_paused_at // .topic_free_at // "")] | @tsv' <<<"$row")
  [[ -n "$at" ]] || { printf 'skip\tthe row carries neither a pause nor a free-up request\n'; return 0; }
  if [[ "$(jq -r '.topic_paused_at // ""' <<<"$row")" == "" && -z "$(spl_paused_row_free "$row")" ]]; then
    printf 'skip\ta free-up request with no valid scope (all|lanes)\n'; return 0
  fi
  jq -e --arg a "$id" 'index($a) != null' >/dev/null 2>&1 <<<"$live" ||
    { printf 'skip\tits lane row is live, but no window of it runs on this box\n'; return 0; }
  if spl_is_role_seat "$id"; then printf 'skip\ta role seat (001-003) is never freed by a pause\n'; return 0; fi
  if [[ "$(spl_paused_row_free "$row")" == lanes ]] && grep -qiE '^# .*standing .*seat' "$root/$id/lifetime/brief.md" 2>/dev/null; then
    printf 'skip\ta standing seat: Close lane frees the task lanes only\n'; return 0
  fi
  line="$(spl_archived_seat_desks "$id")"
  if spl_archived_seat_workspace_wide "$line"; then
    printf 'skip\tit answers a whole workspace (%s): one paused topic never closes it\n' "$(tr '\n' ' ' <<<"$line" | sed 's/ *$//')"; return 0
  fi
  bound="$(spl_paused_lane_topics "$root" "$id")"
  [[ -n "$bound" ]] || { printf 'skip\tits brief binds it to no one topic (a multi-topic seat, or the topic in prose only)\n'; return 0; }
  spl_archived_seat_bound "$bound" "$topic" || { printf 'skip\tits brief binds it to %s, not to the paused topic\n' "$(paste -sd' ' <<<"$bound")"; return 0; }
  spawned="$(spl_paused_seat_spawned "$root" "$id")"
  if [[ -n "$at" && -n "$spawned" ]] && (( spawned > $(date -d "$at" +%s 2>/dev/null || echo 0) )); then
    printf 'skip\tit was spawned after the pause (%s): placed on the paused topic on purpose\n' "$at"; return 0
  fi
  wt="$(spl_archived_seat_worktree "$root" "$id")"
  if [[ -n "$wt" ]]; then
    line="$(spl_archived_seat_git_counts "$wt")"
    [[ "$line" == "0 0" ]] || { printf 'drain\t%s changed, %s unpushed in %s\n' "${line% *}" "${line#* }" "$wt"; return 0; }
  fi
  line="$(spl_paused_seat_busy "$root" "$id" "$wt")"
  [[ -z "$line" ]] || { printf 'drain\tbusy: %s\n' "$line"; return 0; }
  echo free
}

# spl_paused_row_free ROW -> the row's free-up scope (`all` or `lanes`, SPL-7064:
# a Free up resources or Close lane request, no pause), nothing for a pause row.
spl_paused_row_free() {
  [[ "$(jq -r '.topic_paused_at // ""' <<<"$1")" == "" ]] || return 0
  jq -r '.topic_free_scope // ""' <<<"$1" | grep -xE 'all|lanes' || true
}

# spl_paused_row_reason ROW -> the issue end reason: "discussion paused by
# <by> at <at>", or for a free-up row "resources freed by <by> at <at>".
spl_paused_row_reason() {
  local by at
  IFS=$'\t' read -r by at < <(jq -r '[(.topic_paused_by // .topic_free_by // "?"), (.topic_paused_at // .topic_free_at // "?")] | @tsv' <<<"$1")
  if [[ -n "$(spl_paused_row_free "$1")" ]]; then echo "resources freed by $by at $at"; else echo "discussion paused by $by at $at"; fi
}

# spl_paused_seat_spawned ROOT ID -> the epoch of ID's FIRST registry.tsv row
# (column 5, <YYYYmmdd>T<HHMMSS>Z): its placement; nothing when there is none.
# A respawn of the same id (a watchdog restart, a rotation, a restore) appends
# a row of its own and never moves it (SPL-7358: the last row read c-693's
# 08:32Z S3 restart as a placement after its topic's 08:28Z pause); a retired
# id's rows leave registry.tsv (agent-id-retire.sh), so a reused id starts
# over. A brief edited after the pause (an appended order) never moves it.
spl_paused_seat_spawned() {
  local t
  t="$(awk -F'\t' -v a="$2" '$1 == a { print $5; exit }' "$1/registry.tsv" 2>/dev/null)"
  [[ "$t" =~ ^([0-9]{8})T([0-9]{2})([0-9]{2})([0-9]{2})Z$ ]] || return 0
  date -u -d "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" +%s 2>/dev/null
}

# spl_paused_seat_gate BUSY -> 0 when the busy reason is a push or a pre-push
# (ROTATE_LANE_GATE_RE). The drain no longer waits for one: the stop at the
# workspace's N minutes cuts it (SPL-7187); kept for the callers that still
# spare a push in flight.
spl_paused_seat_gate() {
  [[ "$1" == *'push is RUNNING'* ]] && return 0
  declare -F spl_gate_re >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-gate-re.func.sh"
  [[ "$1" == running* ]] && grep -qE -- "$(spl_gate_re)" <<<"$1"
}

# spl_paused_seat_busy ROOT ID WT -> why the lane is not at a safe point: its
# push RUNNING, or a child of its agent running a gate, a test or a push
# (ROTATE_LANE_BUSY_RE); nothing when idle.
spl_paused_seat_busy() {
  local root="$1" id="$2" wt="$3" f gd pid c
  if [[ -n "${PAUSED_SEATS_BUSY_CMD:-}" ]]; then $PAUSED_SEATS_BUSY_CMD "$id" "$wt" 2>/dev/null; return 0; fi
  gd=""; [[ -z "$wt" ]] || gd="$(git -c safe.directory='*' -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)"
  for f in "$root/$id/lifetime/push-master/status" ${gd:+"$gd/spl-push-master/status"}; do
    [[ -r "$f" && "$(sed -n 1p "$f")" == RUNNING ]] && { echo "its push is RUNNING ($f)"; return 0; }
  done
  pid="$(spl_rotate_pids "$id" 2>/dev/null | sed -n 1p)"
  [[ -n "$pid" ]] || return 0
  : "${ROTATE_LANE_BUSY_RE:=git (push|rebase|commit|fetch|pull)|terraform|tf-(plan|apply)|do[_-]provision|do_check_pre_push|run-all-tests|\.tst\.sh|go (test|build)|playwright|pnpm|npm (run|test)|pytest|docker (build|compose)|gh run watch|do_ci_wait_sha|make do-}"
  c="$(spl_lane_rotate_busy_child "$pid" 2>/dev/null)"
  [[ -z "$c" ]] || echo "running '$c'"
  return 0
}

# spl_paused_run VAR=VALUE... -- ACTION: one ./run action as this box's user,
# output and rc returned (PAUSED_SEATS_RUN replaces ./run in tests).
spl_paused_run() {
  local -a vars=()
  while [[ $# -gt 0 && "$1" != -- ]]; do vars+=("$1"); shift; done
  shift
  env "${vars[@]}" SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" timeout 300 \
    "${PAUSED_SEATS_RUN:-$PROJ_PATH/run}" -a "$1" </dev/null 2>&1 6>&- 7>&- 8>&- 9>&-
}

# spl_paused_seat_end ROOT ROW: the lane's open issue goes onhold. One the
# pause holds (issue_held) is the hub's until Resume: only issue-end is
# written; any other is ended through do_spl_lane_issue (spec 179 3.3.2).
spl_paused_seat_end() {
  local root="$1" row="$2" id held by at key life reason
  IFS=$'\t' read -r id held by at < <(jq -r '[.agent_id, (.issue_held // false), (.topic_paused_by // .topic_free_by // "?"), (.topic_paused_at // .topic_free_at // "?")] | @tsv' <<<"$row")
  life="$root/$id/lifetime"
  [[ -s "$life/issue" && ! -e "$life/issue-end" ]] || return 0
  key="$(head -1 "$life/issue")" reason="$(spl_paused_row_reason "$row")"
  if [[ "$held" == true ]]; then
    printf 'onhold\t%s\t%s\n' "$reason" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$life/issue-end" &&
      do_log "INFO $id: $key is held by the pause: issue-end written, nothing sent to the issue"
    return 0
  fi
  spl_paused_run AGENT_ID="$id" LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON="$reason" DRY_RUN=0 -- do_spl_lane_issue >/dev/null && return 0
  do_log "WARN $id: its issue $key was not put on hold: the lane is kept, the next run tries again"; return 1
}

# spl_paused_seat_record ROOT ROW WIPREF: one paused-lanes.tsv row, the lane
# Resume re-enqueues (spec 179 4.2 step 3): paused_at topic issue tenant id
# vendor:slug class wip_ref brief_copy. Never twice for one (id, topic, at).
spl_paused_seat_record() {
  local root="$1" row="$2" wip="${3:--}" id topic at br key kind slug class copy f="$1/dispatch/paused-lanes.tsv"
  [[ -z "$(spl_paused_row_free "$row")" ]] || return 0 # a free-up keeps no resume row (SPL-7064)
  IFS=$'\t' read -r id topic at br < <(jq -r '[.agent_id, .topic, (.topic_paused_at // .topic_free_at // "?"), (.branch // "")] | @tsv' <<<"$row")
  if awk -F'\t' -v a="$at" -v t="$topic" -v i="$id" '$1 == a && $2 == t && $5 == i { f = 1 } END { exit !f }' "$f" 2>/dev/null; then
    [[ "$wip" == - ]] || spl_paused_row_wip_set "$f" "$at" "$topic" "$id" "$wip"
    return 0
  fi
  key="$(head -1 "$root/$id/lifetime/issue" 2>/dev/null)"
  kind="$(awk -F'\t' -v a="$id" '$1 == a { k = $2 } END { print k }' "$root/registry.tsv" 2>/dev/null)"
  slug="${br#"$id"-}"; [[ -n "$slug" && "$slug" != "$br" ]] || slug="$id"
  class="$(sed -nE 's/^[*]*Class[*]*:[*[:space:]]*([a-z]+).*/\1/p' "$root/$id/lifetime/brief.md" 2>/dev/null | sed -n 1p)"
  copy="$root/dispatch/paused-briefs/$id-$(tr -d ':-' <<<"$at").md"
  { mkdir -p "${copy%/*}" && cp "$root/$id/lifetime/brief.md" "$copy"; } 2>/dev/null || copy=-
  mkdir -p "${f%/*}"
  printf '%s\t%s\t%s\t%s\t%s\t%s:%s\t%s\t%s\t%s\n' "$at" "$topic" "${key:--}" "${LANE_TENANT:--}" "$id" \
    "${kind:-claude}" "$slug" "${class:-feature}" "$wip" "$copy" >>"$f"
}

# spl_paused_row_wip_set FILE AT TOPIC ID WIPREF: the row's wip column, when
# it is `-` (its first snapshot failed), becomes WIPREF (R7 N1 of SPL-6968).
# No FILE (only free-up rows so far): nothing to set, no .tmp left.
spl_paused_row_wip_set() {
  [[ -f "$1" ]] || return 0
  awk -F'\t' -v OFS='\t' -v a="$2" -v t="$3" -v i="$4" -v w="$5" \
    '$1 == a && $2 == t && $5 == i && $8 == "-" { $8 = w } { print }' "$1" >"$1.tmp" && mv "$1.tmp" "$1"
}

# spl_paused_row_wip ROOT ID TOPIC AT -> the wip column of the lane's
# paused-lanes.tsv row, nothing when it has none.
spl_paused_row_wip() {
  awk -F'\t' -v i="$2" -v t="$3" -v a="$4" '$1 == a && $2 == t && $5 == i { w = $8 } END { print w }' \
    "$1/dispatch/paused-lanes.tsv" 2>/dev/null
}

# spl_paused_seat_free ROOT ROW DRY WIPREF: a lane at its safe point (or a
# drained one): issue onhold, the paused-lanes.tsv row, then the close+retire.
spl_paused_seat_free() {
  local root="$1" row="$2" dry="$3" wip="${4:-}" id topic at act=paused close=()
  IFS=$'\t' read -r id topic at < <(jq -r '[.agent_id, .topic, (.topic_paused_at // .topic_free_at // "?")] | @tsv' <<<"$row")
  [[ -z "$(spl_paused_row_free "$row")" ]] || act="freed up"
  if ((dry)); then do_log "WOULD free $id (topic $topic, $act $at): issue onhold, tmux-close-window.sh --agent $id --retire"; return 0; fi
  spl_paused_seat_end "$root" "$row" || return 0
  spl_paused_seat_record "$root" "$row" "$wip"
  close=("${PROJ_PATH}/src/bash/features/spawn-agents/scripts/tmux-close-window.sh")
  # shellcheck disable=SC2206 # a command line, split on purpose
  [[ -z "${PAUSED_SEATS_CLOSE_CMD:-}" ]] || close=($PAUSED_SEATS_CLOSE_CMD)
  if SPOOL_ROOT="$root" timeout 300 bash "${close[@]}" --agent "$id" --retire </dev/null; then
    do_log "FREED $id (topic $topic, $act $at): issue onhold, window closed, id retired"
  else
    do_log "WARN $id: tmux-close-window.sh --agent $id --retire failed (rc $?)"
  fi
}

# spl_paused_seat_wip ROOT ID -> the wip ref after a snapshot of ID's work
# (do_spl_lane_wip_push), rc 1 when the snapshot failed or was skipped for a
# no-push repo (SPL-7844: rc 0, but no ref holds the work).
spl_paused_seat_wip() {
  local wt br out
  wt="$(spl_archived_seat_worktree "$1" "$2")"
  [[ -n "$wt" ]] || { printf -- '-'; return 0; }
  out="$(spl_paused_run ID="$2" DRY_RUN=0 -- do_spl_lane_wip_push)" && [[ "$out" != *"nothing pushed (SPL-7844)"* ]] || return 1
  br="$(git -c safe.directory='*' -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  printf 'refs/heads/wip/%s' "${br:-$2}"
}

# spl_paused_stop_min ROW -> the minutes after the pause a lane still running
# is stopped: the row's pause_stop_after_min (the paused topic's workspace
# setting, SPL-7187), else PAUSED_DRAIN_MAX_MIN (an older hub), else 17.
spl_paused_stop_min() {
  local n
  n="$(jq -r '.pause_stop_after_min // empty' <<<"$1" 2>/dev/null)"
  if [[ "$n" =~ ^[1-9][0-9]{0,3}$ ]] && (( n <= 1440 )); then echo "$n"; return 0; fi
  echo "${PAUSED_DRAIN_MAX_MIN:-17}"
}

# spl_paused_seat_drain ROOT ROW DRY WHY: a busy or dirty lane. Once: the
# snapshot and the PAUSED note. After N minutes (spl_paused_stop_min): a last
# snapshot, the agent's process stopped even mid-push (spl_paused_seat_stop),
# then closed; a failed snapshot is stopped and closed too, ONE blocker.
spl_paused_seat_drain() {
  local root="$1" row="$2" dry="$3" why="$4" id topic at by key wip age stop
  IFS=$'\t' read -r id topic at by < <(jq -r '[.agent_id, .topic, (.topic_paused_at // .topic_free_at // "?"), (.topic_paused_by // .topic_free_by // "?")] | @tsv' <<<"$row")
  local row_note=PAUSED act=paused; [[ -z "$(spl_paused_row_free "$row")" ]] || { row_note=FREED; act="freed up"; }
  key="$id"$'\t'"$topic"$'\t'"$at"
  PAUSED_LAST_MSG_ID=""
  if ((dry)); then do_log "WOULD snapshot $id and send it $row_note ($why)"; return 0; fi
  if ! spl_paused_seen noted "$key"; then
    wip="$(spl_paused_row_wip "$root" "$id" "$topic" "$at")"
    if [[ -z "$wip" || "$wip" == - ]]; then
      wip="$(spl_paused_seat_wip "$root" "$id")" || { wip=-; do_log "WARN $id: the wip snapshot failed ($why)"; }
      # the Resume row now: a lane that exits itself on PAUSED is re-enqueued too
      spl_paused_seat_record "$root" "$row" "$wip"
    fi
    spl_paused_note "$id" "$topic" "$at" "$by" "$(spl_paused_row_free "$row")" && spl_paused_seen noted "$key" add
  fi
  stop="$(spl_paused_stop_min "$row")"
  age=$(( $(date +%s) - $(date -d "$at" +%s 2>/dev/null || date +%s) ))
  if (( age < stop * 60 )); then
    if spl_paused_seen noted "$key"; then
      do_log "DRAIN $id (topic $topic, $act $at): $why; $row_note sent${PAUSED_LAST_MSG_ID:+ (msg_id ${PAUSED_LAST_MSG_ID:0:8})}, waits for its /exit-clean or the stop at $stop min"
    else
      do_log "DRAIN $id (topic $topic, $act $at): $why; $row_note NOT sent (retries next run)"
    fi
    return 0
  fi
  spl_paused_seat_last_wip "$root" "$row" "$key" "$stop" "$why"
  spl_paused_seat_stop "$id" "$stop" "$root" "$topic" "$at"
  spl_paused_seat_free "$root" "$row" 0 "$PAUSED_LAST_WIP"
}

# spl_paused_seat_last_wip ROOT ROW KEY MIN WHY: PAUSED_LAST_WIP = the lane's
# wip ref after its last snapshot (taken once per pause), `-` when it has
# none (a variable, not stdout: the step logs). A failed one
# keeps the earlier ref, if any, and names the lost work in ONE blocker: the
# lane is stopped and closed anyway (SPL-7187), its worktree stays listed for
# the disk sweep (24 h).
spl_paused_seat_last_wip() {
  local root="$1" row="$2" key="$3" stop="$4" why="$5" id topic at wip wt counts act=paused since="the pause"
  IFS=$'\t' read -r id topic at < <(jq -r '[.agent_id, .topic, (.topic_paused_at // .topic_free_at // "?")] | @tsv' <<<"$row")
  [[ -z "$(spl_paused_row_free "$row")" ]] || { act="freed up"; since="the free-up request"; }
  wip="$(spl_paused_row_wip "$root" "$id" "$topic" "$at")"
  if spl_paused_seen snapped "$key" && [[ -n "$wip" && "$wip" != - ]]; then
    do_log "INFO $id: its last snapshot is on $wip already: only its stop, issue end and close are tried again"
  elif wip="$(spl_paused_seat_wip "$root" "$id")"; then
    spl_paused_seen snapped "$key" add
    # a free-up keeps no resume row (spl_paused_seat_record), so none to set
    [[ "$act" != paused ]] || spl_paused_row_wip_set "$root/dispatch/paused-lanes.tsv" "$at" "$topic" "$id" "$wip"
    do_log "INFO $id: still running $stop min after $since ($why); its work is on $wip: stopped and closed"
  else
    wip="$(spl_paused_row_wip "$root" "$id" "$topic" "$at")"; [[ -n "$wip" ]] || wip=-
    wt="$(spl_archived_seat_worktree "$root" "$id")"
    counts="$(spl_archived_seat_git_counts "$wt" 2>/dev/null)"
    do_log "WARN $id: its last wip snapshot failed: stopped and closed anyway, lost since ${wip/#-/the pause}: ${counts% *} changed, ${counts#* } unpushed in ${wt:-no worktree}"
    if ! spl_paused_seen blocked "$key"; then
      spl_paused_send blocker orchestrator paused-seats-free "**BLOCKER** $act discussion $topic: lane $id@$LANE_BOX still ran $stop min after $since ($why) and its last wip snapshot failed. It is STOPPED and closed anyway (SPL-7187). Not saved: ${counts% *} changed and ${counts#* } unpushed commit(s) in ${wt:-no worktree} since $( [[ "$wip" == - ]] && echo 'the pause (no snapshot)' || echo "its snapshot $wip"). The worktree is kept until the disk sweep (24 h): recover from it there or let it go. Rule: spec 179 3.3.2 step 5." &&
        spl_paused_seen blocked "$key" add
    fi
  fi
  PAUSED_LAST_WIP="$wip"
}

# spl_paused_seat_stop ID MIN: the agent's process groups (its vendor CLI's
# and every descendant's, spl_paused_seat_groups) get SIGTERM, then SIGCONT
# (a group the Pause click froze takes the TERM), and SIGKILL for any still
# alive PAUSED_STOP_GRACE_S later. No push or pre-push is waited for: the
# workspace's time is the limit (owner HUM-10, t1 8ed88c16: "simply sent with
# a stop process"). Nothing found: nothing signalled.
spl_paused_seat_stop() {
  local id="$1" grace="${PAUSED_STOP_GRACE_S:-10}" groups g u left i=0
  groups="$(spl_paused_seat_groups "$id")"
  [[ -n "$groups" ]] || { do_log "INFO $id: no agent process left to stop"; return 0; }
  while read -r g u; do spl_paused_stop_signal TERM "$g" "$u"; spl_paused_stop_signal CONT "$g" "$u"; done <<<"$groups"
  while :; do
    left="$(while read -r g u; do spl_paused_stop_signal 0 "$g" "$u" && printf '%s %s\n' "$g" "$u"; done <<<"$groups")"
    if [[ -z "$left" ]] || (( i >= grace )); then break; fi
    sleep 1; i=$((i + 1))
  done
  [[ -z "$left" ]] || while read -r g u; do spl_paused_stop_signal KILL "$g" "$u"; done <<<"$left"
  do_log "STOPPED $id ($2 min after the pause): SIGTERM to process group(s) $(cut -d' ' -f1 <<<"$groups" | paste -sd' ')${left:+, SIGKILL to $(cut -d' ' -f1 <<<"$left" | paste -sd' ') after ${grace}s}"
  [[ -z "${3:-}" ]] || spl_paused_stop_record "$3" "$id" "${4:-}" "${5:-}" "$2"
}

# spl_paused_stop_record ROOT ID TOPIC AT MIN: the Pause click's record
# (spl-paused-sigstop.func.sh, `lifetime/paused-sigstop`) of THIS pause becomes
# `gone`, so a Resume never sends SIGCONT to the stopped lane and the restart
# path takes it (spec 179 3.3.2 step 5). Another pause's record is left as is.
spl_paused_stop_record() {
  local f="$1/$2/lifetime/paused-sigstop" state pid st groups ts topic at
  [[ -r "$f" ]] || return 0
  IFS=$'\t' read -r state pid st groups ts topic at _ <"$f"
  [[ "$topic" == "$3" && "$at" == "$4" && "$state" != gone ]] || return 0
  { (set -- gone "$pid" "$st" "$groups" "$ts" "$topic" "$at" \
      "stopped $5 min after the pause at $(date -u +%Y-%m-%dT%H:%M:%SZ) (SPL-7187)"
    IFS=$'\t'; printf '%s\n' "$*") >"$f.tmp" && mv "$f.tmp" "$f"; } 2>/dev/null ||
    do_log "WARN $2: its paused-sigstop record $f was not set to gone"
}

# spl_paused_seat_groups ID -> `<pgid> <user>` per process group of ID's agent:
# its vendor CLI (spl_rotate_pids, any ROTATE_CLI_KINDS, on SPOOL_AGENT_ID)
# and every descendant (a tool command may run in a group of its own). Never
# pgid 0 or 1, never this action's own group. A push worker that detached
# from the agent (do_spl_push_master) is no descendant and finishes alone.
spl_paused_seat_groups() {
  local id="$1" pids self
  if [[ -n "${PAUSED_SEATS_GROUPS_CMD:-}" ]]; then $PAUSED_SEATS_GROUPS_CMD "$id" 2>/dev/null; return 0; fi
  pids="$(ROTATE_CLI_KINDS="${ROTATE_CLI_KINDS:-claude grok mistral agy qwen codex}" spl_rotate_pids "$id" 2>/dev/null | paste -sd' ')"
  [[ -n "$pids" ]] || return 0
  self="$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')"
  ps -e -o pid=,ppid=,pgid=,user:32= 2>/dev/null | awk -v roots="$pids" -v self="${self:-0}" '
    { pp[$1] = $2; pg[$1] = $3; us[$1] = $4; n++; ord[n] = $1 }
    END {
      split(roots, r, " "); for (k in r) in_tree[r[k]] = 1
      do { grew = 0; for (k = 1; k <= n; k++) { p = ord[k]; if (!(p in in_tree) && (pp[p] in in_tree)) { in_tree[p] = 1; grew = 1 } } } while (grew)
      for (k = 1; k <= n; k++) { p = ord[k]; g = pg[p]
        if ((p in in_tree) && g > 1 && g != self && !(g in seen)) { seen[g] = 1; print g, us[p] } }
    }'
}

# spl_paused_stop_signal SIG PGID USER: SIG (TERM, CONT, KILL) to the whole group,
# as USER when that is not this user (sudo -n); SIG 0: rc 0 while any process
# of the group lives (ps, which needs no right to signal it).
spl_paused_stop_signal() {
  if [[ -n "${PAUSED_SEATS_KILL_CMD:-}" ]]; then $PAUSED_SEATS_KILL_CMD "$1" "$2" "$3" >/dev/null 2>&1; return; fi
  [[ "$2" =~ ^[0-9]+$ ]] && (( $2 > 1 )) || return 1
  if [[ "$1" == 0 ]]; then [[ -n "$(ps -o pid= -g "$2" 2>/dev/null)" ]]; return; fi
  if [[ -z "$3" || "$3" == "$(id -un)" ]]; then kill -s "$1" -- "-$2" 2>/dev/null; return; fi
  local u="$3"; [[ ! "$u" =~ ^[0-9]+$ ]] || u="#$u"
  sudo -n -u "$u" kill -s "$1" -- "-$2" </dev/null 2>/dev/null
}

# spl_paused_seen KIND KEY [add]: 0 when KEY is in the KIND dedup file; with
# add, records it.
spl_paused_seen() {
  local d="${PAUSED_SEATS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-seats-free}"
  local f="$d/$1.${LANE_BOX:-box}"
  if [[ "${3:-}" == add ]]; then mkdir -p "$d" && printf '%s\n' "$2" >>"$f"; return; fi
  grep -qxF -- "$2" "$f" 2>/dev/null
}

# spl_paused_send KIND TO TASK BODY: one spool message from the orch seat.
# Succeeds (rc 0, PAUSED_LAST_MSG_ID set) ONLY when spool-send.sh delivered
# the message (rc 0 or poke-only 5..7) AND returned a JSON msg_id (SPL-7068).
spl_paused_send() {
  local send="${PAUSED_SEATS_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  local from out err errf rc=0 mid=""
  declare -F spl_role_seat >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  from="${PAUSED_SEATS_FROM:-$(spl_role_seat 1)}"
  errf="$(mktemp)" || return 1
  PAUSED_LAST_MSG_ID=""
  local -a send_env=(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}")
  [[ -n "${SPL_SPOOL:-}" ]] && send_env+=(SPOOL_BIN="$SPL_SPOOL")
  out="$(env "${send_env[@]}" \
    bash "$send" --from "$from" --to "$2" --kind "$1" --task "$3" --body "$4" 2>"$errf" 6>&- 7>&- 8>&- 9>&-)" || rc=$?
  err="$(tr '\r\n' '  ' <"$errf" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c1-300)"
  rm -f "$errf"
  mid="$(jq -Rr 'try (fromjson | .msg_id // empty) catch empty' <<<"$out" | sed -n 1p)"
  if [[ -n "$mid" ]] && (( rc == 0 || (rc >= 5 && rc <= 7) )); then
    PAUSED_LAST_MSG_ID="$mid"
    (( rc == 0 )) || do_log "INFO the $1 to $2 on $3 delivered (msg_id ${mid:0:8}), pane poke skipped/refused (rc $rc): ${err:-no detail}"
    return 0
  fi
  [[ -n "$err" ]] || err="$(tr '\r\n' '  ' <<<"$out" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c1-300)"
  do_log "WARN the $1 to $2 on $3 was not sent (rc $rc, from ${from:-empty}): ${err:-no msg_id returned}; the next run tries again"
  return 1
}

# spl_paused_note ID TOPIC AT BY [SCOPE]: the one PAUSED note (spec 179 3.3.2
# step 3); with a free-up SCOPE (all|lanes, SPL-7064) the one FREED note.
spl_paused_note() {
  local reason="discussion paused by $4 at $3"
  if [[ -n "${5:-}" ]]; then
    reason="resources freed by $4 at $3"
    spl_paused_send note "$1" "dispatch-${2:0:8}" "FREED: $4 freed the resources of discussion $2 at $3 ($5). Stop now: finish your current command, commit/push green work (or leave refs/heads/wip/<branch>: do_spl_lane_wip_push ran), update your issue Restart card, run \`AGENT_ID=$1 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='$reason' DRY_RUN=0 ./run -a do_spl_lane_issue\`, and run /exit-clean (this FREED passes its gate). Still running ${PAUSED_DRAIN_MAX_MIN:-17} min after the request, your window is closed. Nothing resumes you; the topic stays open."
    return
  fi
  spl_paused_send note "$1" "dispatch-${2:0:8}" "PAUSED: discussion $2 was paused by $4 at $3. Do not post in the topic. Finish your current command, commit/push green work (or leave refs/heads/wip/<branch>: do_spl_lane_wip_push ran), update your issue Restart card, run \`AGENT_ID=$1 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='$reason' DRY_RUN=0 ./run -a do_spl_lane_issue\`, and run /exit-clean (this PAUSED passes its gate). Resume re-enqueues your work as a fresh lane."
}

# spl_paused_seats_resume ROOT DRY: the paused-lanes.tsv rows whose topic the
# hub reads as live again become fresh lanes (spec 179 4.2 step 3, Q3 A). A
# topic still paused, or a read with no answer, keeps its rows.
spl_paused_seats_resume() {
  local root="$1" dry="$2" f="$1/dispatch/paused-lanes.tsv" t rc line
  [[ -s "$f" ]] || return 0
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    rc=0; spl_topic_paused "$t" >/dev/null || rc=$?
    case "$rc" in
      0) do_log "INFO topic ${t:0:8} is still paused: its $(awk -F'\t' -v t="$t" '$2 == t' "$f" | grep -c .) closed lane(s) wait" ;;
      2) do_log "WARN no pause answer for topic ${t:0:8}: its closed lanes wait for the next run" ;;
      *) while IFS= read -r line; do spl_paused_lane_resume "$root" "$dry" "$line"; done < <(awk -F'\t' -v t="$t" '$2 == t' "$f") ;;
    esac
  done < <(cut -f2 "$f" | sort -u)
}

# spl_paused_lane_alive ID: 0 while ID has a live window here and an agent
# process of any vendor kind (ROTATE_CLI_KINDS, default every vendor CLI)
# carrying SPOOL_AGENT_ID=ID, 1 when either is gone, 2 when the window read
# had no answer.
# PAUSED_SEATS_ALIVE_CMD (tests) replaces it: gets ID, its rc is the answer.
spl_paused_lane_alive() {
  if [[ -n "${PAUSED_SEATS_ALIVE_CMD:-}" ]]; then $PAUSED_SEATS_ALIVE_CMD "$1" >/dev/null 2>&1; return; fi
  [[ "${PAUSED_SEATS_LIVE:-null}" != null ]] || return 2
  jq -e --arg a "$1" 'index($a) != null' >/dev/null 2>&1 <<<"$PAUSED_SEATS_LIVE" || return 1
  [[ -n "$(ROTATE_CLI_KINDS="${ROTATE_CLI_KINDS:-claude grok mistral agy qwen codex}" spl_rotate_pids "$1" 2>/dev/null | sed -n 1p)" ]]
}

# spl_paused_lane_dead ID TOPIC AT: a lane that ended onhold for the pause but
# keeps its registry.tsv row waits for its close. When its window or its
# agent process is gone for PAUSED_DEAD_MAX_MIN, ONE blocker to the orchestrator
# (R7 N2 of SPL-6968): nothing else would ever close it.
spl_paused_lane_dead() {
  local id="$1" key="$1"$'\t'"$2"$'\t'"$3" rc=0 f since now
  f="${PAUSED_SEATS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-seats-free}/deadsince.${LANE_BOX:-box}"
  spl_paused_lane_alive "$id" || rc=$?
  ((rc != 2)) || return 0
  if ((rc == 0)); then
    [[ ! -s "$f" ]] || { grep -vF -- "$key"$'\t' "$f" >"$f.tmp"; mv "$f.tmp" "$f"; }
    return 0
  fi
  now="$(date +%s)" since="$(grep -F -- "$key"$'\t' "$f" 2>/dev/null | awk -F'\t' 'NR == 1 { print $NF }')"
  [[ -n "$since" ]] || { mkdir -p "${f%/*}" && printf '%s\t%s\n' "$key" "$now" >>"$f"; since="$now"; }
  (( now - since >= ${PAUSED_DEAD_MAX_MIN:-30} * 60 )) || return 0
  spl_paused_seen deadblocked "$key" && return 0
  spl_paused_send blocker orchestrator paused-seats-free "**BLOCKER** paused discussion $2 is live again, but lane $id@$LANE_BOX, which ended its issue onhold for the pause at $3, has had no live window or agent process for $(( (now - since) / 60 )) min and keeps its registry.tsv row, so Resume never re-enqueues it. Decide: retire it (\`tmux-close-window.sh --agent $id --retire\` on $LANE_BOX; the next run resumes it) or leave it. Rule: spec 179 4.2 step 3." &&
    spl_paused_seen deadblocked "$key" add
}

# spl_paused_issue_open KEY -> the issue's status when it is open (not done,
# diss or qas), rc 1 when closed, rc 2 when the hub did not say.
spl_paused_issue_open() {
  local st
  [[ "$1" != - ]] || { echo none; return 0; }
  st="$(spl_paused_run ISSUE_REF="$1" -- do_spl_issue_status |
    awk -F'\t' -v k="$1" '$1 == "issue-status" && $2 == k && $3 ~ /^[a-z_]+$/ { s = $3 } END { print s }')"
  [[ -n "$st" ]] || return 2
  echo "$st"
  [[ ! "$st" =~ ^(done|diss|qas)$ ]]
}

# spl_paused_lane_resume ROOT DRY LINE: one closed lane re-enqueued: the
# resume brief, the ask, the queue row, the holder's note; then its row goes,
# also when the hub parked the queue row (SPL-9351): the ask is stored and the
# unarchive queues it, a kept row would enqueue it again at every run.
spl_paused_lane_resume() {
  local root="$1" dry="$2" line="$3" at topic key id vs class wip copy st rc=0 ts rslug brief ask out from parked said
  IFS=$'\t' read -r at topic key _ id vs class wip copy <<<"$line"
  if awk -F'\t' -v a="$id" '$1 == a { f = 1 } END { exit !f }' "$root/registry.tsv" 2>/dev/null; then
    if [[ "$(cut -f1,2 "$root/$id/lifetime/issue-end" 2>/dev/null)" == "onhold"$'\t'"discussion paused"* ]]; then
      do_log "INFO $id: ended onhold for the pause but not closed yet: resumed once it is gone"
      ((dry)) || spl_paused_lane_dead "$id" "$topic" "$at"; return 0
    fi
    do_log "INFO $id: still runs, its issue not ended for the pause: it carries on itself, nothing resumed"
    ((dry)) || spl_paused_row_drop "$root" "$line"; return 0
  fi
  st="$(spl_paused_issue_open "$key")" || rc=$?
  if (( rc == 2 )); then do_log "WARN $id: no status for its issue $key: resumed by the next run"; return 0; fi
  if (( rc == 1 )); then
    do_log "INFO $id: its issue $key is $st: nothing to resume"; ((dry)) || spl_paused_row_drop "$root" "$line"; return 0
  fi
  ts="$(date -u -d "$at" +%Y%m%d%H%M 2>/dev/null || date -u +%Y%m%d%H%M)"
  rslug="${vs#*:}" && rslug="${rslug:0:43}-resume-$ts"
  if ((dry)); then do_log "WOULD resume $id (topic ${topic:0:8} live again, issue $key $st) as ${vs%%:*}:$rslug"; return 0; fi
  brief="${SPAWN_PLACE_BRIEF_DIR:-$root/dispatch/briefs}/$rslug.md"
  if ! { mkdir -p "${brief%/*}" && spl_paused_resume_brief "$line" "$rslug" >"$brief"; }; then
    do_log "WARN $id: the resume brief $brief was not written: resumed by the next run"; return 0
  fi
  ask="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-paused-resume:" + sys.argv[1]))' "$id/$topic/$at")"
  from="${PAUSED_SEATS_FROM:-$(spl_role_seat 1)}"
  out="$(spl_paused_run ASK_ID="$ask" ASK_KIND=task ASK_FROM="$from" ASK_TOPIC="$topic" ASK_DISCUSSION="$topic" \
    ASK_SUMMARY="resume of $id ($key): discussion ${topic:0:8} resumed (spec 179 4.2)" -- do_spl_ask_put)" ||
    { do_log "WARN $id: the resume ask was not recorded: $(spl_paused_why "$out" | cut -c1-200)"; return 0; }
  out="$(spl_paused_run ASK_ID="$ask" SPAWN_CLASS="$class" SPAWN_PLACE="${vs%%:*}:$rslug" ASK_BY="$from" ASK_DISCUSSION="$topic" \
    -- do_spl_spawn_enqueue)" || { do_log "WARN $id: the resume lane was not enqueued: $(spl_paused_why "$out" | cut -c1-200)"; return 0; }
  parked="$(spl_paused_parked "$out" "$ask")" said="RESUMED: discussion $topic is live again; lane $id (closed by its pause at $at, issue $key) is re-enqueued as"
  [[ -z "$parked" ]] || said="PARKED, not in the queue: $parked. It starts only after that discussion is unarchived, the hub then queues it by itself. Lane $id (closed by its pause at $at, issue $key) waits as"
  spl_paused_send note "$(spl_paused_holder)" "dispatch-${topic:0:8}" \
    "$said ${vs%%:*}:$rslug (ask ${ask:0:8}, class $class, wip ${wip:--}). Spec 179 4.2 step 3." || true
  spl_paused_row_drop "$root" "$line"
  [[ -z "$parked" ]] || { do_log "PARKED $id, not queued, as ${vs%%:*}:$rslug (ask ${ask:0:8}, issue $key): $parked"; return 0; }
  do_log "RESUMED $id as ${vs%%:*}:$rslug (ask ${ask:0:8}, issue $key)"
}

# spl_paused_parked OUT ASK: why the hub parked the row ASK, from the PARKED line
# of the enqueue's output (spl_spawn_q_enqueue_said, compact or full log mode:
# the enqueue ran in its own ./run, its variables are gone); nothing when queued.
spl_paused_parked() {
  local why
  why="$(sed -nE "s/^ ?\\[?PARKED\\]? (.* )?ask ${2:0:8} \\([^)]*\\), not in the queue: (.*)/\\2/p" <<<"$1" | sed -n 1p)"
  printf '%s' "${why%, placement *}"
}

# spl_paused_why OUT: why a ./run of spl_paused_run failed: OUT's first
# FATAL line (the action's own refusal), else its last line; never one of the
# run wrapper's two lines (run.sh: "ERROR Action failed with status N", then
# "FATAL Command '<action>' failed at line N with status M", in full log mode
# with the time and tags between FATAL and Command), which say nothing
# (SPL-7146: an enqueue refused every minute for 25 min logged only that
# line). A wrapper line only when OUT has nothing else.
spl_paused_why() {
  local wrap='Action failed with status [0-9]+|Command .?do_[a-z0-9_]+.? failed at line [0-9]+' l
  l="$(awk -v w="$wrap" '/FATAL/ && $0 !~ w { print; exit }' <<<"$1")"
  [[ -n "$l" ]] || l="$(awk -v w="$wrap" '$0 !~ w && NF { l = $0 } END { print l }' <<<"$1")"
  [[ -n "$l" ]] || l="$(tail -1 <<<"$1")"
  printf '%s\n' "$l"
}

# spl_paused_resume_brief LINE RSLUG: the fresh lane's brief: what it resumes,
# then the old brief without its own Issue:/Ask-Topic: lines.
spl_paused_resume_brief() {
  local at topic key id vs class wip copy
  IFS=$'\t' read -r at topic key _ id vs class wip copy <<<"$1"
  printf '# Lane brief: resume %s (lane %s, closed when discussion %s was paused)\n\n' "$2" "$id" "${topic:0:8}"
  [[ "$key" == - ]] || printf 'Issue: %s\n' "$key"
  printf 'Ask-Topic: %s\nResumes: %s (closed at the pause of %s)\nWIP: %s\n\n' "$topic" "$id" "$at" "${wip:--}"
  printf '## Resume first (spec 179 4.2 step 3)\n\n'
  printf '1. Read the Restart card of %s: it says what was done, what was doing and what is next.\n' "$key"
  # shellcheck disable=SC2016 # the backticks are markdown
  [[ "${wip:--}" == - ]] || printf '2. Start from the snapshot of the closed lane: `git fetch origin %s` and take its work onto your branch.\n' "$wip"
  printf '3. The closed lane'"'"'s brief follows; its scope is yours.\n\n---\n\n'
  [[ -r "$copy" ]] && grep -vE '^[*]*(Issue|Ask-Topic)[*]*:' "$copy"
  return 0
}

# spl_paused_row_drop ROOT LINE: LINE out of paused-lanes.tsv.
spl_paused_row_drop() {
  local f="$1/dispatch/paused-lanes.tsv"
  awk -v l="$2" '$0 != l' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}

# spl_paused_holder -> the dispatch lease holder <id>@<box>, else orchestrator.
spl_paused_holder() {
  local h="${PAUSED_SEATS_HOLDER:-}"
  [[ -n "$h" ]] || h="$(spl_paused_run LEASE_CMD=show RUN_STDOUT_IS_DATA=1 -- do_spl_dispatch_lease | awk 'NR == 1 { print $1 }')"
  [[ "$h" =~ ^[a-z]-[0-9]{3}@[A-Za-z0-9._-]+$ ]] || h=orchestrator
  printf '%s' "$h"
}
