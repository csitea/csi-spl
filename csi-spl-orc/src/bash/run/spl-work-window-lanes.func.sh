#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_work_window_lanes - the running lanes of THIS box
# @description against their class's work window (spec 166 row B10, SPL-7147;
# @description owner poll 4f78f5f4 answer A, msg 443558a7: "A lane held by its
# @description work window: Is closed at the hold start (handoff and worktree
# @description kept) and restored when its window opens"). One tick, every
# @description minute from work-window-cron.sh (its own row, SPL-10332, and
# @description before the rotation in lane-rotate-cron.sh), under its own lock:
# @description   CLOSE   - a live agent of this box (a vendor CLI carrying
# @description             SPOOL_AGENT_ID, spl_lane_rotate_scan), no role
# @description             seat, under no human hold, whose own brief
# @description             (<spool>/<id>/lifetime/brief.md) is of a class
# @description             held now (spl_ww_class, do_spl_work_windows): a
# @description             push or pre-push under it is never cut (DEFER,
# @description             ROTATE_LANE_GATE_RE); else its handoff is written
# @description             (do_spl_agent_handoff), then the record
# @description             <spool>/<id>/lifetime/work-window-held (class,
# @description             label, held_at, opens_at, pane), then its pane is
# @description             respawned with a one-line hold notice (the CLI
# @description             ends, the window stays). The worktree, branch,
# @description             issue and spool dirs stay as they are.
# @description   HELD    - the hourly rotation and the watchdog leave it
# @description             alone (spl_work_window_lane_why): no new session,
# @description             no restart inside its window.
# @description   RESTORE - a record whose class is open now (the cnf read
# @description             again): do_spl_agent_restart CAUSE=work-window
# @description             starts the next session under the same id in the
# @description             same worktree from its brief and handoff, in a new
# @description             window (the held one is closed), and the record
# @description             goes. The restart lists the id itself
# @description             (WD_BOOT_ID), so a lane whose window and process
# @description             a reboot took is restored too. A refusal that
# @description             never changes (rc 3: retired, done, gone) drops
# @description             the record with no blocker (GONE). A lane this
# @description             box may never run (SPL-8025: its brief says
# @description             "Box: <other> ONLY", or the restart refuses
# @description             "this box has no <kind> CLI") is not retried
# @description             here: the record dropped, ONE blocker naming the
# @description             box (NOT-HERE). Any other failed restore keeps
# @description             the record, its tries counted; the 3rd failure
# @description             sends ONE blocker to the orchestrator, and it is
# @description             tried again each tick.
# @description   OPEN    - a lane whose brief says `Blocker: <why>`
# @description             (spl_ww_blocker, SPL-7709; owner msg 6ab8dfbf
# @description             "The rule should be for non-blockers only") is
# @description             never closed; a held one marked later is
# @description             restored at the next tick.
# @description   PAUSED  - a lane whose topic the owner paused (spec 179,
# @description             spl_paused_lane_why) belongs to the pause: never
# @description             closed here; its record is dropped unrestored.
# @description A work window table that cannot be read holds nothing: the
# @description held lanes are restored (fail-open, as the placer).
# @description One line per decision in <spool>/dispatch/work-window/lanes.log.
# @description Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default): the plan only; 0: close and restore
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param RHYTHM_NOW RHYTHM_CNF (optional) - as do_spl_work_windows
# @param WORK_WINDOW_LANES_SCAN_CMD (optional, tests) - prints "<id> <kind> <pid> <age> <pane>" rows; default spl_lane_rotate_scan
# @param WORK_WINDOW_LANES_HANDOFF_CMD (optional, tests) - gets <id>; default do_spl_agent_handoff
# @param WORK_WINDOW_LANES_STOP_CMD (optional, tests) - gets <id> <pid> <pane> <notice>; default tmux respawn-pane -k
# @param WORK_WINDOW_LANES_RESTORE_CMD (optional, tests) - gets <id>; default do_spl_agent_restart CAUSE=work-window
# @param WORK_WINDOW_LANES_GATE_CMD (optional, tests) - gets <pid>, prints the push or pre-push running under it; default spl_lane_rotate_gate
# @param WORK_WINDOW_LANES_SEND (optional, tests) - the sender script, default spool-send.sh
# @example ./run -a do_spl_work_window_lanes
# @example DRY_RUN=0 ./run -a do_spl_work_window_lanes
#------------------------------------------------------------------------------
do_spl_work_window_lanes() {
  local dir lock rc=0 now
  # sourced here, not at the top, so ./run does not read them eager (run-eager-files.tst.sh)
  declare -F spl_ww_conf >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  dir="$SPOOL_ROOT/dispatch/work-window"
  mkdir -p "$dir" 2>/dev/null || { do_log "FATAL cannot create $dir"; return 1; }
  WWL_LOG="$dir/lanes.log"
  exec {lock}>>"$dir/lanes.lock"
  flock -n "$lock" || { do_log "INFO another work window tick runs ($dir/lanes.lock): skipped"; exec {lock}>&-; return 0; }
  WWL_LOCK="$lock"
  spl_wwl_init || { exec {lock}>&-; return 1; }
  now="$(spl_ww_now)" || { exec {lock}>&-; return 1; }
  WWL_CLOSED=0 WWL_RESTORED=0 WWL_DEFER=0
  spl_wwl_close_all "$now" || rc=1
  spl_wwl_restore_all "$now" || rc=1
  do_log "OK work window lanes: closed=$WWL_CLOSED restored=$WWL_RESTORED deferred=$WWL_DEFER held=$(spl_wwl_records | grep -c . || true)$([[ "${DRY_RUN:-1}" == 1 ]] && echo ' (DRY_RUN)')"
  exec {lock}>&-
  return "$rc"
}

# The table (fail-open: unread = nothing held, WWL_UNREAD=1) and, unless the
# tests replace them, the rotation lib for the scan, the gate and tmux.
spl_wwl_init() {
  WWL_UNREAD=""
  if [[ -z "${WORK_WINDOW_LANES_SCAN_CMD:-}" || -z "${WORK_WINDOW_LANES_STOP_CMD:-}" ]]; then
    declare -F spl_lane_rotate_scan >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-rotate.func.sh"
    spl_rotate_conf || return 1
    spl_lane_rotate_conf || return 1
  fi
  spl_ww_conf || { WWL_UNREAD=1; spl_wwl_log - WARN "the work windows (cnf env.rhythm.work_windows) could not be read: no lane is closed, the held ones are restored (fail-open)"; }
  return 0
}

# One line to lanes.log and the action log: ID VERDICT TEXT.
spl_wwl_log() {
  local l
  l="$(date -u +%FT%TZ) $1 $2 $3"
  printf '%s\n' "$l" >>"$WWL_LOG" 2>/dev/null || true
  do_log "$([[ "$2" == WARN || "$2" == FAIL ]] && echo WARN || echo INFO) work window: $1 $2 $3"
}

# The held records of this box's spool: one "<id>" per line, each lane ONCE
# (SPL-7535). A spool dir can have two names: the dir <id>@<box> and the
# symlink <id> -> <id>@<box>, or a role alias CLE-001 -> c-001 (two boxes);
# the glob matches the record through both, and the second pass restarted a
# just-restored lane. Grouped by the real dir, the name kept is one without
# "@" (the agent id), then one that is not a symlink, then the first.
spl_wwl_records() {
  local f d r
  for f in "$SPOOL_ROOT"/*/lifetime/work-window-held; do
    [[ -f "$f" ]] || continue
    d="${f%/lifetime/work-window-held}"
    r="$(readlink -f "$d" 2>/dev/null)" || r="$d"
    printf '%s\t%d%d\t%s\n' "${r:-$d}" "$([[ "${d##*/}" == *@* ]] && echo 1 || echo 0)" "$([[ -L "$d" ]] && echo 1 || echo 0)" "${d##*/}"
  done | sort -t$'\t' -k1,1 -k2,2 -s | awk -F'\t' '!s[$1]++ { print $3 }'
}

# CLOSE every live agent of this box whose class is held at NOW.
spl_wwl_close_all() {  # NOW
  local scan id pid pane c
  [[ -z "$WWL_UNREAD" ]] || return 0
  scan="$(if [[ -n "${WORK_WINDOW_LANES_SCAN_CMD:-}" ]]; then $WORK_WINDOW_LANES_SCAN_CMD; else spl_lane_rotate_scan; fi)" ||
    { spl_wwl_log - WARN "the live agents could not be read: none closed this tick"; return 0; }
  while read -r id _ pid _ pane _; do
    [[ -n "$id" ]] || continue
    [[ -e "$SPOOL_ROOT/$id/lifetime/work-window-held" ]] && continue
    spl_is_role_seat "$id" 2>/dev/null && continue
    [[ -f "$SPOOL_ROOT/$id/lifetime/brief.md" ]] || continue
    c="$(spl_ww_class "$SPOOL_ROOT/$id/lifetime/brief.md" "" "")"
    [[ -n "$c" ]] && spl_ww_in "$c" "$1" || continue
    if spl_ww_blocker "$SPOOL_ROOT/$id/lifetime/brief.md"; then
      spl_wwl_log "$id" OPEN "blocker: class $c held by the $(spl_ww_label "$c"), not closed: its brief says Blocker: ${REPLY:0:200} (SPL-7709)"
      continue
    fi
    spl_wwl_close "$id" "$pid" "$pane" "$c" "$1"
  done < <(awk '!s[$1]++' <<<"$scan")
  return 0
}

# CLOSE one lane: ID PID PANE CLASS NOW.
spl_wwl_close() {
  local id="$1" pid="$2" pane="$3" c="$4" now="$5" why e lab rec
  why="$(spl_rotate_human_hold "$id" 2>/dev/null)"
  [[ -z "$why" ]] || { spl_wwl_log "$id" SKIP "$why"; return 0; }
  if why="$(spl_wwl_paused "$id")"; then spl_wwl_log "$id" SKIP "$why: the pause (spec 179) owns it, not closed"; return 0; fi
  why="$(if [[ -n "${WORK_WINDOW_LANES_GATE_CMD:-}" ]]; then $WORK_WINDOW_LANES_GATE_CMD "$pid"; else spl_lane_rotate_gate "$pid"; fi)"
  if [[ -n "$why" && "$why" != past\ * ]]; then WWL_DEFER=$((WWL_DEFER + 1)); spl_wwl_log "$id" DEFER "gate: $why (closed when it ends)"; return 0; fi
  [[ -n "$pane" && "$pane" != - ]] || { spl_wwl_log "$id" DEFER "pid $pid is in no tmux pane"; WWL_DEFER=$((WWL_DEFER + 1)); return 0; }
  e="$(spl_ww_next_edge "$c" "$now")"; lab="$(spl_ww_label "$c")"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_wwl_log "$id" PLAN "close: class $c held by the $lab until $(spl_ww_when "${e:-$now}")"; return 0; fi
  spl_wwl_handoff "$id" || { spl_wwl_log "$id" FAIL "its handoff could not be written: not closed, tried again next tick"; return 1; }
  rec="$SPOOL_ROOT/$id/lifetime/work-window-held"
  printf 'class=%s\nlabel=%s\nheld_at=%s\nopens_at=%s\npane=%s\npid=%s\ntries=0\n' "$c" "$lab" "$now" "$e" "$pane" "$pid" >"$rec.tmp" && mv -f "$rec.tmp" "$rec" ||
    { spl_wwl_log "$id" FAIL "cannot write $rec: not closed"; return 1; }
  if ! spl_wwl_stop "$id" "$pid" "$pane" "$id is held by its $lab: closed at $(date -u -d "@$now" +%H:%MZ), restored from its handoff at $(spl_ww_when "${e:-$now}") (spec 166 B10)"; then
    rm -f "$rec"; spl_wwl_log "$id" FAIL "its pane $pane could not be respawned: the session keeps running"; return 1
  fi
  WWL_CLOSED=$((WWL_CLOSED + 1))
  spl_wwl_log "$id" CLOSED "class $c, $lab: session pid $pid ended, handoff $SPOOL_ROOT/$id/handoff.md, worktree and branch kept; restored at $(spl_ww_when "${e:-$now}")"
}

# The handoff of ID (the seam, or do_spl_agent_handoff in a subshell).
spl_wwl_handoff() {  # ID
  if [[ -n "${WORK_WINDOW_LANES_HANDOFF_CMD:-}" ]]; then $WORK_WINDOW_LANES_HANDOFF_CMD "$1"; return; fi
  declare -F do_spl_agent_handoff >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-agent-handoff.func.sh"
  ( ID="$1" DRY_RUN=0 do_spl_agent_handoff ) >/dev/null
}

# The session ends, the window stays: its pane respawned (-k ends the CLI
# and its tool children) with the notice and a sleep, so the human's tmux
# navigation still finds the lane. The lock fd is not passed on.
spl_wwl_stop() {  # ID PID PANE NOTICE
  if [[ -n "${WORK_WINDOW_LANES_STOP_CMD:-}" ]]; then $WORK_WINDOW_LANES_STOP_CMD "$@"; return; fi
  local q
  printf -v q '%q' "$4"
  spl_rotate_tmux respawn-pane -k -t "$3" "printf '%s\n' $q; exec sleep infinity" {WWL_LOCK}>&-
}

# RESTORE every record whose class is open at NOW.
spl_wwl_restore_all() {  # NOW
  local id c
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    c="$(spl_ww_rec "$SPOOL_ROOT/$id/lifetime/work-window-held" class)"
    if [[ -z "$WWL_UNREAD" && -n "$c" ]] && spl_ww_in "$c" "$1" && ! spl_ww_blocker "$SPOOL_ROOT/$id/lifetime/brief.md"; then continue; fi
    spl_wwl_restore "$id" "$c" "$1"
  done < <(spl_wwl_records)
  return 0
}

# RESTORE one lane: ID CLASS NOW. The record goes first (the rotation and
# the watchdog read it); a paused topic, a refusal that never changes (rc 3)
# or a lane this box may not run (NOT-HERE) leaves it gone; any other failed
# restart puts it back, tries + 1.
spl_wwl_restore() {
  local id="$1" c="$2" rec="$SPOOL_ROOT/$1/lifetime/work-window-held" keep n rc=0 out why
  if why="$(spl_wwl_paused "$id")"; then
    [[ "${DRY_RUN:-1}" == 1 ]] || rm -f "$rec"
    spl_wwl_log "$id" SKIP "$why: the pause (spec 179) owns it, not restored, its record dropped"; return 0
  fi
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_wwl_log "$id" PLAN "restore: class ${c:-?} is open now"; return 0; fi
  # a record with no class was never written by a close: a write-back of a
  # refused restart (SPL-7535); restarting on it replaces a live session
  if [[ -z "$c" ]]; then
    rm -f "$rec"; spl_wwl_log "$id" WARN "its held record has no class (not written by a close): not restored, the record dropped"; return 0
  fi
  keep="$(cat "$rec" 2>/dev/null)" && [[ -n "$keep" ]] || { spl_wwl_log "$id" SKIP "its held record is gone (restored under another name this tick)"; return 0; }
  rm -f "$rec"
  if why="$(spl_wwl_pinned_elsewhere "$id")"; then spl_wwl_not_here "$id" "$why"; return 0; fi
  out="$(spl_wwl_restart "$id" 2>&1)" || rc=$?
  if (( rc == 0 )); then
    WWL_RESTORED=$((WWL_RESTORED + 1)); spl_wwl_log "$id" RESTORED "class ${c:-?} open: a new session from its handoff (do_spl_agent_restart CAUSE=work-window)"; return 0
  fi
  if (( rc == 3 )); then
    spl_wwl_log "$id" GONE "nothing to restore (rc 3): $(grep -m1 '^REFUSED' <<<"$out" | cut -c1-300); the record dropped, no blocker"; return 0
  fi
  if why="$(spl_wwl_no_cli "$id" "$out")"; then
    spl_wwl_not_here "$id" "the restart refused (rc $rc): $why"; return 0
  fi
  n="$(sed -n '/^tries=/{s///p;q;}' <<<"$keep")"; n=$(( ${n:-0} + 1 ))
  printf '%s\n' "$(grep -v '^tries=' <<<"$keep")" "tries=$n" >"$rec"
  spl_wwl_log "$id" FAIL "restore try $n failed (rc $rc): $(tail -n 2 <<<"$out" | tr '\n' ' ' | cut -c1-300); the record stays, tried again next tick"
  (( n == 3 )) && spl_wwl_blocker "$id" "$n" "$out"
  return 0
}

# The spawn-window refusal of ID itself for a vendor CLI this box lacks
# (sw_refuse_kind): "spawn-window: REFUSED <id> (<kind>) on <box>: ... this
# box has no <same kind> CLI", printed; 1 for any other line (another
# lane's id, two kinds, no "spawn-window:" prefix): that one is retried.
spl_wwl_no_cli() {  # ID OUT
  local l re
  re="spawn-window: REFUSED ([^ ]+) \(([a-z]+)\) on [^:]+: [^(]*this box has no ([a-z]+) CLI"
  while IFS= read -r l; do
    [[ "$l" =~ $re && "${BASH_REMATCH[1]}" == "${1%%@*}" && "${BASH_REMATCH[2]}" == "${BASH_REMATCH[3]}" ]] || continue
    printf '%s' "${BASH_REMATCH[0]}"; return 0
  done <<<"$2"
  return 1
}

# The restart of ID in a subshell, the tick's lock fd closed. WD_BOOT_ID
# lists the id in the restart's gate (spl_wd_boot_listed), as the boot pass
# does: after a reboot the held lane has no window and no process, and
# without it the gate refuses "registered on this box, but it has no window" (rc 3).
spl_wwl_restart() {  # ID
  if [[ -n "${WORK_WINDOW_LANES_RESTORE_CMD:-}" ]]; then $WORK_WINDOW_LANES_RESTORE_CMD "$1" {WWL_LOCK}>&-; return; fi
  declare -F do_spl_agent_restart >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-agent-restart.func.sh"
  ( exec {WWL_LOCK}>&-; ID="$1" CAUSE=work-window DRY_RUN=0 WD_EVIDENCE="" REQ_FROM="" SPOOL_AGENT_ID="" WD_BOOT_ID="$1" do_spl_agent_restart )
}

# "topic <t8> paused by <by> since <at>" when the owner paused ID's topic
# (spec 179, spl_paused_lane_why, the check of the rotation and the
# restart); 1 otherwise, also when the hub does not answer (fail-open).
spl_wwl_paused() {  # ID
  local d f
  d="$(dirname "${BASH_SOURCE[0]}")"
  for f in spl_topic_paused:spl-topic-pause spl_archived_seat_topics:spl-archived-seats-free spl_paused_lane_why:spl-paused-seats-free; do
    # shellcheck source=/dev/null # one of the three files named in the loop
    declare -F "${f%%:*}" >/dev/null || source "$d/${f#*:}.func.sh" || return 1
  done
  spl_paused_lane_why "$1"
}

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
spl_wwl_box() {
  declare -F spl_box_name >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-box.func.sh"
  spl_box_name
}

# 'its brief says "Box: <box> ONLY"' when ID's brief pins a box other than
# this one (the line spl_spawn_place_pin_stays reads); 1 otherwise, also
# when this box has no name (fail-open: restored as before).
spl_wwl_pinned_elsewhere() {  # ID
  local b="$SPOOL_ROOT/$1/lifetime/brief.md" l p here
  [[ -r "$b" ]] || return 1
  l="$(grep -m1 -oiE '^[-*_ ]*Box:[*_ ]*[a-z0-9][a-z0-9.-]*[*_ ]+only\b' "$b")" || return 1
  p="$(sed -E 's/^[-*_ ]*Box:[*_ ]*//I; s/[*_ ]+only$//I' <<<"$l")"
  here="$(spl_wwl_box)"
  [[ -n "$here" && "${p,,}" != "${here,,}" ]] || return 1
  printf 'its brief says "%s"' "$(grep -oiE 'Box:[*_ ]*[a-z0-9][a-z0-9.-]*[*_ ]+only' <<<"$l")"
}

# A lane this box may never run (SPL-8025): not retried here, its record
# stays dropped, ONE blocker naming the box. Before, a-687 was retried 395
# times on a box with no agy CLI and raised one blocker at try 3.
spl_wwl_not_here() {  # ID WHY
  spl_wwl_log "$1" NOT-HERE "$2; this box may not run it: the record dropped, not retried here"
  spl_wwl_send "$1" "**WORK WINDOW RESTORE NOT ON THIS BOX: $1@$(spl_wwl_box).** Its window is open, but $2. The record is dropped and the tick does not try again here; restore it on the box its brief allows (handoff $SPOOL_ROOT/$1/handoff.md, worktree kept). Log: $WWL_LOG (spec 166 row B10)."
}

# ONE blocker to the orchestrator when a held lane failed its 3rd restore.
spl_wwl_blocker() {  # ID N OUT
  spl_wwl_send "$1" "**WORK WINDOW RESTORE FAILED: $1@$(spl_wwl_box).** Its window is open, but $2 restores (do_spl_agent_restart CAUSE=work-window) failed; the lane stays closed (handoff $SPOOL_ROOT/$1/handoff.md, worktree kept) and the tick tries again each minute. Last output: $(tail -n 3 <<<"$3" | tr '\n' ' ' | cut -c1-400). Log: $WWL_LOG (spec 166 row B10)."
}

spl_wwl_send() {  # ID BODY
  local send="${WORK_WINDOW_LANES_SEND:-$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/scripts/spool-send.sh}"
  bash "$send" --from "$1" --to orchestrator --kind blocker --task "work-window-$1" --body "$2" >/dev/null 2>&1 ||
    spl_wwl_log "$1" WARN "the blocker to the orchestrator was not sent"
}
