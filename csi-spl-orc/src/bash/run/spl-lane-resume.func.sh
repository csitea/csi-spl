#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description RESUME A LANE A PRIORITY 1 ASK PAUSED (spec 150 section 3.4.1
# @description step 4, row B16c, case C414b; owner HUM-10 poll 42eb27c6 Q7 = A,
# @description msg 9b05df65: the resume is mandatory). The pause
# @description (do_spl_lane_preempt, row B16b) left the lane's worktree, branch
# @description and spool dir, its work on refs/heads/wip/<branch> and
# @description <spool root>/<id>/lifetime/paused.json, and queued a resume ask
# @description whose brief says `Resume-Lane: <id>`. When the placer takes
# @description that ask, spawn-window.sh runs this action first:
# @description   A. the worktree is here: paused.json goes aside (the reboot
# @description      restore skips a paused lane), and the lane comes back in
# @description      its own worktree and session through restore-<vendor>.sh
# @description      (IDENTITY_RESTORE_IDS=<id> do_spl_agent_identity_restore);
# @description      prints "<id> <pane>" as a launcher does, rc 0
# @description   B. no paused.json here, no worktree, or the restore did not
# @description      start it: handover Mode B, rc 3: spawn-window.sh starts a
# @description      fresh lane on the resume brief, which takes the work from
# @description      the wip ref. paused.json goes aside so it never goes stale.
# @description Then: lifetime/resumed is touched (the SPAWN_PREEMPT_COOLDOWN_MIN
# @description immunity reads it), the lane (A) gets a resume note, the
# @description dispatch holder a note on spawn-queue, the lane's issue one
# @description comment, and queue.lane_resumed is appended to
# @description <spool root>/dispatch/queue-events.jsonl.
# @param RESUME_LANE (optional) - the paused lane's id; default the Resume-Lane: line of RESUME_BRIEF
# @param RESUME_BRIEF (optional) - the resume ask's brief, read when RESUME_LANE is unset
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param RESUME_RESTORE_CMD (optional, tests) - replaces the restore; gets the id, prints restore's STARTED/REFUSE lines
# @param DRY_RUN (optional) - 1 (default) prints the plan; 0 resumes
# @example RESUME_LANE=c-123 ./run -a do_spl_lane_resume
# @example RESUME_LANE=c-123 DRY_RUN=0 ./run -a do_spl_lane_resume
#------------------------------------------------------------------------------
do_spl_lane_resume() {
  local id="${RESUME_LANE:-}" pj wt out pane why
  : "${SPOOL_ROOT:=/var/spool-hub}"
  [[ "${DRY_RUN:-1}" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '${DRY_RUN}'"; return 1; }
  [[ -n "$id" || -z "${RESUME_BRIEF:-}" ]] || id="$(spl_lane_resume_id "$RESUME_BRIEF")"
  [[ "$id" =~ ^[a-z]-[0-9]{3}$ ]] || { do_log "FATAL RESUME_LANE (or the brief's Resume-Lane: line) must be an agent id, got: '$id'"; return 1; }
  pj="$SPOOL_ROOT/$id/lifetime/paused.json"
  if [[ ! -f "$pj" ]]; then
    do_log "INFO lane resume: $id has no paused.json on this box: a fresh lane from the resume brief (handover Mode B)"
    printf 'resume-mode\t%s\tB\n' "$id"; return 3
  fi
  wt="$(jq -r '.worktree // ""' "$pj")"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    if [[ -n "$wt" && -d "$wt" ]]; then do_log "INFO lane resume (DRY_RUN): would restore $id in $wt"; printf 'resume-mode\t%s\tA\n' "$id"
    else do_log "INFO lane resume (DRY_RUN): $id's worktree '$wt' is gone: would start a fresh lane (Mode B)"; printf 'resume-mode\t%s\tB\n' "$id"; fi
    return 0
  fi
  why="its worktree '$wt' is gone"
  if [[ -n "$wt" && -d "$wt" ]]; then
    mv -f "$pj" "$pj.resuming" || { do_log "FATAL $pj could not be moved aside"; return 1; }
    out="$(spl_lane_resume_restore "$id")"
    pane="$(sed -nE "s/^STARTED +$id: .*\[(%[0-9]+)\].*/\1/p" <<<"$out" | sed -n 1p)"
    if [[ -n "$pane" ]]; then
      spl_lane_resume_done "$id" "$pj.resuming" A ""
      printf '%s %s\n' "$id" "$pane"; return 0
    fi
    why="the restore did not start it: $(grep -m1 -E '^(REFUSE|FAILED|SKIP)' <<<"$out" | tr -s ' ' | cut -c1-200)"
    [[ "$why" != *": " ]] || why="the restore did not start it: $(tail -1 <<<"$out" | cut -c1-200)"
    pj="$pj.resuming"
  fi
  spl_lane_resume_done "$id" "$pj" B "$why"
  printf 'resume-mode\t%s\tB\n' "$id"
  return 3
}

# The id on a brief's `Resume-Lane: <id>` line, nothing when none.
spl_lane_resume_id() {  # BRIEF
  sed -nE 's/^[*]*Resume-Lane[*]*: *([a-z]-[0-9]{3})\b.*/\1/p' "$1" 2>/dev/null | sed -n 1p
}

# The restore of ID in its own worktree and session (restore-<vendor>.sh
# through do_spl_agent_identity_restore, by id: no reboot window), its lines.
spl_lane_resume_restore() {  # ID
  if [[ -n "${RESUME_RESTORE_CMD:-}" ]]; then $RESUME_RESTORE_CMD "$1" 2>&1; return; fi
  env IDENTITY_RESTORE_IDS="$1" DRY_RUN=0 SPOOL_ROOT="$SPOOL_ROOT" timeout 300 "$PROJ_PATH/run" -a do_spl_agent_identity_restore </dev/null 2>&1 6>&- 7>&- 8>&- 9>&-
}

# Clears the pause of ID (PJ, its paused.json or the copy moved aside, goes to
# lifetime/paused.json.<ts>.<mode> as the record), touches lifetime/resumed
# and tells the lane (A), the dispatch holder and the issue; one
# queue.lane_resumed event. MODE A restored, B a fresh lane (WHY).
spl_lane_resume_done() {  # ID PJ MODE WHY
  local id="$1" life="$SPOOL_ROOT/$1/lifetime" p wip key ask rask text ts
  p="$(jq -r '.original_priority // 3' "$2")"; wip="$(jq -r '.wip_ref // ""' "$2")"; key="$(jq -r '.original_issue // ""' "$2")"
  ask="$(jq -r '.preempted_by_ask // ""' "$2")"; rask="$(jq -r '.resume_ask_id // ""' "$2")"
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  mv -f "$2" "$life/paused.json.$ts.$3" 2>/dev/null || rm -f "$2"
  touch "$life/resumed"
  if [[ "$3" == A ]]; then
    text="**Resumed $id (priority $p${key:+, $key})** in its own worktree and session, paused for priority 1 ask ${ask:0:8} (spec 150 3.4.1, row B16c; resume ask ${rask:0:8}). Immune to another pause for ${SPAWN_PREEMPT_COOLDOWN_MIN:-5} min."
    spl_lane_resume_send "$id" note "lane-preempt-$id" "**RESUMED after the priority 1 pause:** carry on with your brief where you stopped. Your work at the pause is also on $wip."
  else
    text="**Resumed $id (priority $p${key:+, $key}) as a fresh lane (handover Mode B)**, paused for priority 1 ask ${ask:0:8}: $4. The new lane takes the work from $wip; the old worktree stays (spec 150 3.4.1, row B16c; resume ask ${rask:0:8})."
  fi
  spl_lane_resume_send "$(spl_spawn_place_dispatch 2>/dev/null)" note spawn-queue "$text"
  if [[ -n "$key" ]] && declare -F spl_lane_preempt_issue >/dev/null; then spl_lane_preempt_issue "$key" "$text"; fi
  mkdir -p "$SPOOL_ROOT/dispatch" &&
    jq -n -c --arg ts "$ts" --arg id "$id" --arg box "${ASKS_BOX:-${SPOOL_DESK_BOX:-${SPOOL_BOX_TAG:-}}}" --argjson p "$p" --arg key "$key" \
      --arg m "$3" --arg why "$4" --arg ask "$ask" --arg r "$rask" --arg wip "$wip" \
      '{kind: "queue.lane_resumed", ts: $ts, lane: "\($id)@\($box)", priority: $p, issue: $key, mode: $m, why: $why, preempted_by_ask: $ask, resume_ask: $r, wip_ref: $wip}' \
      >>"$SPOOL_ROOT/dispatch/queue-events.jsonl"
  do_log "INFO lane resume: $id resumed (mode $3${4:+: $4})"
}

# One spool message to TO, nothing when TO is empty.
spl_lane_resume_send() {  # TO KIND TASK BODY
  [[ -n "$1" ]] || { do_log "WARN lane resume: no one to tell ($2 on $3)"; return 0; }
  declare -F spl_spawn_q_send >/dev/null || return 0
  spl_spawn_q_send "${AGENT_ID:-orchestrator}" "$1" "$2" "$3" "$4" || true
}
