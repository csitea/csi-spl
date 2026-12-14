#!/bin/bash
#------------------------------------------------------------------------------
# @description Resume a recorded seat whose agent process has exited (SPL-7919,
# @description spec 102 4.5): the CLI is gone, its tmux window is left at the
# @description bare shell its launcher ends in, and on a box whose watchdog
# @description only observes nothing else brings it back before a reboot. One
# @description tick, every minute from the box cron (row seat-exit-resume of
# @description cnf/box-crons/box-crons.manifest, role seat-resume: only a box
# @description whose box.env BOX_CRONS_ROLES names it, never one whose
# @description watchdog acts, which has its own S3 restart).
# @description A seat is resumed through do_spl_agent_identity_restore for that
# @description id alone: ITS OWN session (--resume <sid>), the same id, the same
# @description tmux window, its worktree, the agent user, the restore adapter's
# @description permission flags. Only when ALL hold, each read live:
# @description   1. its window is there and at a bare shell prompt
# @description      (spool_tty_at_shell). A window that is gone is a close, or a
# @description      tmux restart: never resumed here.
# @description   2. no process on the box carries its id (_ai_harness_pid); the
# @description      restore reads that again under the id lock, and refuses a
# @description      session id any other live process holds.
# @description   3. nothing says it ended on purpose or is held (_resume_closed):
# @description      registry.tsv has no open row (agent-id-retire.sh moves it to
# @description      registry.retired.tsv); agents/<id>.json is gone (retired);
# @description      <id>/lifetime/done, not older than session.json's start
# @description      (/exit-clean); <id>/lifetime/rebirth (a planned end, the
# @description      watchdog's restart); <id>/lifetime/heldout or
# @description      <wd>/<id>.heldout (spec 102 6.1); <id>/lifetime/
# @description      work-window-held (spec 166); <id>/.human-hold still running;
# @description      the recorded worktree is gone.
# @description   4. the box is not fenced (spl_wd_fence_why).
# @description SMALL STEPS: at most one start per tick, role seats first, none
# @description while the 1-min load is at SEAT_RESUME_LOAD_MAX_PCT of the cpus.
# @description TRIES: SEAT_RESUME_TRIES starts with SEAT_RESUME_BACKOFF_MIN
# @description between them; a seat down again counts as a failed try, and so
# @description does a start the restore refused. While this box's claude login
# @description is dead (the login check's probe) a claude seat's due try is
# @description counted without a start: it would exit again at once. After the
# @description last try: ONE alert to the orchestrator and no more tries until
# @description the seat runs again. A dead login is one alert for the box, not
# @description one per seat. An alert that does not leave is sent again by the
# @description next tick.
# @description State: <SPL_VAR_APP_DIR>/seat-exit-resume/<id>; nothing is ever
# @description deleted, a finished state is overwritten with zeros. One tick at
# @description a time (flock). Dry run unless DRY_RUN=0: plans, writes nothing.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SEAT_RESUME_TRIES (optional) - starts before the alert, default 4
# @param SEAT_RESUME_BACKOFF_MIN (optional) - minutes to wait after try 1, 2, ...; the last one repeats, default "2 10 30"
# @param SEAT_RESUME_GRACE_S (optional) - a seat is down this long before try 1, and a start has this long to come up, default 120
# @param SEAT_RESUME_RESET_MIN (optional) - a seat that ran this long after a try has its tries cleared, default 60
# @param SEAT_RESUME_LOAD_MAX_PCT (optional) - no start at or over this 1-min load, % of the cpus, default 80
# @param SEAT_RESUME_STATE_DIR (optional) - default <SPL_VAR_APP_DIR>/seat-exit-resume (spl_run_paths)
# @param SEAT_RESUME_ALERT_TO (optional) - default orchestrator
# @param SEAT_RESUME_LOADAVG / SEAT_RESUME_NOW / SEAT_RESUME_SEND (optional) - the seams (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_seat_exit_resume
# @example DRY_RUN=0 ./run -a do_spl_seat_exit_resume
#------------------------------------------------------------------------------
# The defaults, and why:
#   4 tries, 2 / 10 / 30 min: the first retry is quick (a crash, an OOM kill),
#   the last is 42 min after the first, so an uplink or login gap of half an
#   hour does not use them up; a seat that cannot start costs 4 starts, not 60
#   an hour.
#   120 s: /exit-clean's closer, a rotation or a hand restart ends a CLI and
#   starts the next within it; IDENTITY_RESTORE_COMING_UP_S (60) is inside it.
#   80 %: the owner's CPU band of a box (SPL-7426).
_resume_deps() {
  local d; d="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$d/../features/spawn-agents/lib/agent-identity.inc.sh" || return 1
  declare -F _ai_harness_pid >/dev/null || source "$d/spl-agent-identity-restore.func.sh" || return 1
  declare -F spl_lease_agent_pid >/dev/null || source "$d/spl-dispatch-lease.func.sh" || return 1
  declare -F spl_rotate_human_hold >/dev/null || source "$d/spl-rotate-lib.func.sh" || return 1
  declare -F spl_wd_fence_why >/dev/null || source "$d/spl-watchdog.func.sh" || return 1
  declare -F _lc_alert_from >/dev/null || source "$d/spl-agent-login-check.func.sh" || return 1
  declare -F spl_var_app_subdir >/dev/null || source "$d/../../../lib/bash/funcs/spl-run-paths.func.sh"
}

do_spl_seat_exit_resume() {
  local box_sock why
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  _resume_deps || { do_log "FATAL cannot load the restore's helpers"; return 1; }
  _resume_settings || return 1
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then spool_test_guard || return 96; fi
  box_sock="$(SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1; printf '%s' "$SPOOL_TMUX_SOCKET")"
  local -x SPOOL_TMUX_SOCKET="$box_sock"
  if [[ "$RESUME_DRY" == 0 ]]; then
    mkdir -p "$RESUME_STATE/told" 2>/dev/null || { do_log "FATAL cannot create $RESUME_STATE"; return 1; }
    exec 8>>"$RESUME_STATE/tick.lock" || return 1
    flock -n 8 || { echo "seat-resume: another tick holds $RESUME_STATE/tick.lock - skipped"; return 0; }
  fi
  RESUME_STARTED=0 RESUME_DOWN=0 RESUME_FAILED=0 RESUME_GAVEUP=()
  if why="$(spl_wd_fence_why)"; then echo "seat-resume: nothing started: $why"
  elif [[ ! -s "$SPOOL_ROOT/registry.tsv" || ! -r "$SPOOL_ROOT/registry.tsv" ]]; then
    # else every seat would read as retired, and its tries go back to zero
    do_log "FATAL cannot read $SPOOL_ROOT/registry.tsv: nothing started"; RESUME_FAILED=1
  elif ! ai_tmux list-sessions >/dev/null 2>&1; then
    # no failure: a box with no tmux server has no window to resume in
    echo "seat-resume: nothing started: no tmux server answers on ${SPOOL_TMUX_SOCKET:-the default socket}"
  else _resume_pass; fi
  _resume_alert || RESUME_FAILED=$((RESUME_FAILED + 1))
  echo "seat-resume@$(ai_tag): down=$RESUME_DOWN started=$RESUME_STARTED gave_up=${#RESUME_GAVEUP[@]} failed=$RESUME_FAILED$([[ "$RESUME_DRY" == 1 ]] && echo ' (DRY_RUN)')"
  [[ "$RESUME_DRY" == 1 ]] || exec 8>&-
  (( RESUME_FAILED == 0 ))
}

_resume_settings() {
  local k
  RESUME_DRY="${DRY_RUN:-1}" RESUME_NOW="${SEAT_RESUME_NOW:-$(date +%s)}"
  RESUME_TRIES="${SEAT_RESUME_TRIES:-4}" RESUME_GRACE="${SEAT_RESUME_GRACE_S:-120}"
  RESUME_RESET="${SEAT_RESUME_RESET_MIN:-60}" RESUME_LOAD="${SEAT_RESUME_LOAD_MAX_PCT:-80}"
  [[ "$RESUME_DRY" == 0 || "$RESUME_DRY" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$RESUME_DRY'"; return 1; }
  for k in RESUME_NOW RESUME_TRIES RESUME_GRACE RESUME_RESET RESUME_LOAD; do
    [[ "${!k}" =~ ^[0-9]+$ ]] || { do_log "FATAL $k must be a whole number, got: '${!k}'"; return 1; }
  done
  (( RESUME_TRIES > 0 )) || { do_log "FATAL SEAT_RESUME_TRIES must be at least 1"; return 1; }
  read -ra RESUME_BACKOFF <<<"${SEAT_RESUME_BACKOFF_MIN:-2 10 30}"
  (( ${#RESUME_BACKOFF[@]} )) || { do_log "FATAL SEAT_RESUME_BACKOFF_MIN is empty"; return 1; }
  for k in "${RESUME_BACKOFF[@]}"; do
    [[ "$k" =~ ^[0-9]+$ ]] || { do_log "FATAL SEAT_RESUME_BACKOFF_MIN must be minutes, got: '$k'"; return 1; }
  done
  RESUME_STATE="${SEAT_RESUME_STATE_DIR:-}"
  [[ -n "$RESUME_STATE" ]] || spl_var_app_subdir RESUME_STATE seat-exit-resume ||
    { do_log "FATAL cannot derive the state dir (no tree for spl_run_paths): set SEAT_RESUME_STATE_DIR"; return 1; }
}

# "<id> <tty>" of every window named for an agent id, role seats first; an id
# with several panes is listed once per pane, in tmux's order. A rotation's old window
# ("<ID>-<hhmm>Z-retiring") carries no id.
_resume_windows() {
  local tty name id
  ai_tmux list-panes -a -F '#{pane_tty}	#{window_name}' 2>/dev/null |
    while IFS=$'\t' read -r tty name; do
      spool_id_of_window_var id "$name"
      [[ -n "$id" ]] || continue
      if spl_is_role_seat "$id"; then echo "0 $id $tty"; else echo "1 $id $tty"; fi
    done | sort -s -k1,1n -k2,2 | cut -d' ' -f2-
}

# One look at every seat; at most one start. Only the FIRST pane of an id is
# read: it is the one the restore starts the agent in (_ai_dead_pane, which
# kills what runs there); the second is the notice strip, or a person's split.
_resume_pass() {
  local id tty why seen=" "
  while read -r id tty; do
    [[ -n "$tty" && "$seen" != *" $id "* ]] || continue
    seen+="$id "
    if ai_alive_fast "$id" >/dev/null; then _resume_ran "$id"; continue; fi
    spool_tty_at_shell "$tty" || continue
    [[ -z "$(_ai_harness_pid "$id")" ]] || { _resume_ran "$id"; continue; }
    if why="$(_resume_closed "$id")"; then
      echo "LEFT    $id: $why"; _resume_forget "$id"; continue
    fi
    RESUME_DOWN=$((RESUME_DOWN + 1))
    _resume_seat "$id"
  done < <(_resume_windows)
}

# Why ID ended on purpose or is held, rc 0; nothing, rc 1, when it did not.
_resume_closed() {
  local id="$1" lt="$SPOOL_ROOT/$1/lifetime" wd="${WD_STATE_DIR:-$SPOOL_ROOT/dispatch/wd}" start=0 s wt
  awk -F'\t' -v i="$id" '{k = $1; sub(/^.*: /, "", k); sub(/@.*/, "", k)} k == i {f = 1} END {exit !f}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null ||
    { echo "retired or never registered: no open row in registry.tsv"; return 0; }
  ai_load "$id" || { echo "no identity record $(ai_dir)/$id.json (retired)"; return 0; }
  if [[ -f "$lt/done" ]]; then
    # a start that cannot be read leaves 0: the done holds, no resume
    s="$(jq -r '.started // empty' "$lt/session.json" 2>/dev/null)"
    [[ -z "$s" ]] || start="$(date -u -d "$s" +%s 2>/dev/null || echo 0)"
    (( $(stat -c %Y "$lt/done" 2>/dev/null || echo "$RESUME_NOW") < start )) || { echo "done: $lt/done (/exit-clean)"; return 0; }
  fi
  for s in "$lt/rebirth" "$lt/heldout" "$wd/$id.heldout" "$lt/work-window-held"; do
    [[ ! -e "$s" ]] || { echo "ended or held on purpose: $s"; return 0; }
  done
  s="$(spl_rotate_human_hold "$id" "$RESUME_NOW")"
  [[ -z "$s" ]] || { echo "$s ($SPOOL_ROOT/$id/.human-hold)"; return 0; }
  wt="${AI_REC[worktree]:-}"
  [[ "$wt" != /* || -d "$wt" ]] || { echo "done: its worktree $wt is gone"; return 0; }
  return 1
}

# State of ID into RESUME_S_TRIES, RESUME_S_LAST (epoch of the last try), RESUME_S_DOWN
# (first seen down, 0 = it runs), RESUME_S_END (epoch it was given up, 0 = not),
# RESUME_S_WHY. One line "<tries> <last> <down> <end> <why>".
_resume_load() {
  RESUME_S_TRIES=0 RESUME_S_LAST=0 RESUME_S_DOWN=0 RESUME_S_END=0 RESUME_S_WHY=""
  local a b c d e
  # no state, or not our line: a seat with no try yet
  read -r a b c d e 2>/dev/null <"$RESUME_STATE/$1" || return 0
  [[ "$a$b$c$d" =~ ^[0-9]+$ && -n "$d" ]] || return 0
  RESUME_S_TRIES="$a" RESUME_S_LAST="$b" RESUME_S_DOWN="$c" RESUME_S_END="$d" RESUME_S_WHY="$e"
}
_resume_save() {  # ID
  [[ "$RESUME_DRY" == 1 ]] && return 0
  { printf '%s %s %s %s %s\n' "$RESUME_S_TRIES" "$RESUME_S_LAST" "$RESUME_S_DOWN" "$RESUME_S_END" "$RESUME_S_WHY" >"$RESUME_STATE/$1.tmp" &&
    mv -f "$RESUME_STATE/$1.tmp" "$RESUME_STATE/$1"; } 2>/dev/null || { do_log "WARN cannot write $RESUME_STATE/$1"; RESUME_FAILED=$((RESUME_FAILED + 1)); return 1; }
}
_resume_forget() {  # ID: its state back to zeros, when it has one
  [[ "$RESUME_DRY" == 0 && -e "$RESUME_STATE/$1" ]] || return 0
  RESUME_S_TRIES=0 RESUME_S_LAST=0 RESUME_S_DOWN=0 RESUME_S_END=0 RESUME_S_WHY=""
  _resume_save "$1"
}

# ID runs: its tries go once it has run RESUME_RESET minutes since the last one,
# at once when it had been given up (a person brought it back).
_resume_ran() {
  [[ "$RESUME_DRY" == 0 && -e "$RESUME_STATE/$1" ]] || return 0
  _resume_load "$1"
  (( RESUME_S_TRIES + RESUME_S_DOWN > 0 )) || return 0
  if (( RESUME_S_END > 0 || RESUME_NOW - RESUME_S_LAST >= RESUME_RESET * 60 )); then _resume_forget "$1"
  elif (( RESUME_S_DOWN > 0 )); then RESUME_S_DOWN=0; _resume_save "$1"; fi
}

# ID is down and may be resumed: wait, try, or give up.
_resume_seat() {
  local id="$1" n
  _resume_load "$id"
  (( RESUME_S_END == 0 )) || return 0
  if (( RESUME_S_DOWN == 0 )); then
    RESUME_S_DOWN="$RESUME_NOW"; _resume_save "$id" || return 0
    echo "DOWN    $id: its process has exited; resumed when still down in ${RESUME_GRACE}s"
  fi
  (( RESUME_NOW - RESUME_S_DOWN >= RESUME_GRACE && RESUME_NOW - RESUME_S_LAST >= RESUME_GRACE )) || return 0
  if (( RESUME_S_TRIES >= RESUME_TRIES )); then
    RESUME_S_END="$RESUME_NOW"; _resume_save "$id" || return 0
    echo "GAVE UP $id: down again after $RESUME_S_TRIES tries (${RESUME_S_WHY:-it exited again})"; return 0
  fi
  if (( RESUME_S_TRIES > 0 )); then
    n=$(( RESUME_S_TRIES - 1 )); (( n < ${#RESUME_BACKOFF[@]} )) || n=$(( ${#RESUME_BACKOFF[@]} - 1 ))
    (( RESUME_NOW - RESUME_S_LAST >= RESUME_BACKOFF[n] * 60 )) || return 0
  fi
  _resume_try "$id"
}

# One try of ID, counted: a start through the restore, or (a dead claude
# login) none. A lock another actor holds, or an id that came back meanwhile,
# is no try.
_resume_try() {
  local id="$1" k=$((RESUME_S_TRIES + 1)) before="$RESUME_S_LAST" login why="" out kind
  ai_load "$id"; kind="${AI_REC[kind]:-claude}"
  if [[ "$kind" == claude ]] && login="$(_resume_login_dead)"; then why="login $login"
  elif (( RESUME_STARTED > 0 )); then echo "WAIT    $id: one start per tick"; return 0
  elif out="$(_resume_busy)"; then echo "WAIT    $id: $out"; return 0; fi
  if [[ "$RESUME_DRY" == 1 ]]; then
    echo "PLAN    $id: try $k of $RESUME_TRIES: ${why:-resume its session ${AI_REC[session_id]:-?} in its window}"
    RESUME_STARTED=$((RESUME_STARTED + 1)); return 0
  fi
  # counted before the start: a tick killed half way never starts it uncounted
  RESUME_S_TRIES="$k" RESUME_S_LAST="$RESUME_NOW" RESUME_S_WHY="$why"; _resume_save "$id" || return 0
  if [[ -n "$why" ]]; then echo "TRY     $id: $k of $RESUME_TRIES counted, not started: $why"; return 0; fi
  out="$(_resume_restore "$id")"
  printf '%s\n' "$out" | sed 's/^/  restore: /'
  if grep -q "^STARTED $id:" <<<"$out"; then
    RESUME_STARTED=$((RESUME_STARTED + 1)); echo "TRY     $id: $k of $RESUME_TRIES started"; return 0
  fi
  if grep -qE "^SKIP +$id: |^REFUSE +$id: the id lock of " <<<"$out"; then
    RESUME_S_TRIES=$((k - 1)) RESUME_S_LAST="$before"; _resume_save "$id"; echo "WAIT    $id: not started, not counted"; return 0
  fi
  RESUME_S_WHY="$(grep -m1 -E "^(REFUSE|FAILED|FALLBACK) " <<<"$out" | tr -s ' ' | cut -c1-200)"
  RESUME_S_WHY="${RESUME_S_WHY:-the restore started nothing}"; _resume_save "$id"
  echo "TRY     $id: $k of $RESUME_TRIES failed: $RESUME_S_WHY"
}

# The restore of ID alone. This is no admin's act, so a hold is kept.
_resume_restore() {
  ( exec 8>&-; IDENTITY_RESTORE_IDS="$1" IDENTITY_RESTORE_KEEP_HOLD=1 DRY_RUN=0 IDENTITY_RESTORE_PAUSE=0 do_spl_agent_identity_restore 2>&1 )
  return 0
}

# The box's load when it is at the limit, rc 0; rc 1 below it. A load that
# cannot be read is no reason to leave a seat down.
_resume_busy() {
  local l pct
  read -r l _ 2>/dev/null <"${SEAT_RESUME_LOADAVG:-/proc/loadavg}" || return 1
  pct="$(awk -v l="$l" -v n="$(nproc)" 'BEGIN {printf "%d", l * 100 / n}')"
  (( pct >= RESUME_LOAD )) || return 1
  echo "the box load is ${pct}% of its cpus (limit ${RESUME_LOAD}%)"
}

# The login check's verdict when this box's claude login is dead, rc 0; rc 1
# when it works, or no probe of the last 15 min says so.
_resume_login_dead() {
  local at v
  read -r at v _ 2>/dev/null <"$(_lc_state_dir 2>/dev/null)/probe" || return 1
  [[ "$at" =~ ^[0-9]+$ && "$v" =~ ^(expired|limited)$ ]] && (( RESUME_NOW - at < 900 )) || return 1
  echo "$v"
}

# ONE alert per seat given up, all of this tick in one message; the seats a
# dead login stopped are one alert for the box until the login works again
# (<state>/alert.login: "open" | "closed"). <state>/told/<id> holds the end
# epoch already told, so a message that did not leave goes with the next tick.
_resume_alert() {
  local f id n=0 login=0 open="" body="" hint="" new=()
  [[ "$(cat "$RESUME_STATE/alert.login" 2>/dev/null)" == open ]] && open=1
  if [[ -n "$open" && "$RESUME_DRY" == 0 ]] && ! _resume_login_dead >/dev/null; then echo closed >"$RESUME_STATE/alert.login"; open=""; fi
  for f in "$RESUME_STATE"/[a-z]-[0-9][0-9][0-9]; do
    [[ -f "$f" ]] || continue
    id="${f##*/}"; _resume_load "$id"
    (( RESUME_S_END > 0 )) || continue
    RESUME_GAVEUP+=("$id")
    [[ "$(cat "$RESUME_STATE/told/$id" 2>/dev/null)" != "$RESUME_S_END" ]] || continue
    new+=("$id $RESUME_S_END")
    if [[ "$RESUME_S_WHY" == "login "* ]]; then login=1; [[ -z "$open" ]] || continue; fi
    n=$((n + 1)); body+="- $id: $RESUME_S_TRIES tries, ${RESUME_S_WHY:-exited again each time}"$'\n'
  done
  [[ "$RESUME_DRY" == 0 ]] && (( ${#new[@]} )) || return 0
  if (( n > 0 )); then
    (( login == 0 )) || hint=" The claude login of this box is dead: renew it first; other seats it stops get no alert of their own."
    body="$(printf '**seat-resume@%s**: %s seat(s) exited and did not stay up; no more tries.%s\n\n%s\nBy hand, in csi-spl-orc: `IDENTITY_RESTORE_IDS="<ids>" DRY_RUN=0 ./run -a do_spl_agent_identity_restore`' "$(ai_tag)" "$n" "$hint" "$body")"
    _resume_send "$body" || return 1
    (( login == 0 )) || echo open >"$RESUME_STATE/alert.login"
  fi
  for f in "${new[@]}"; do echo "${f#* }" >"$RESUME_STATE/told/${f%% *}"; done
}

_resume_send() {  # BODY
  local to="${SEAT_RESUME_ALERT_TO:-orchestrator}" rc=0
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "${SEAT_RESUME_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" \
    --from "$(_lc_alert_from)" --to "$to" --kind note --task seat-exit-resume --no-ask --body "$1" >/dev/null 2>&1 8>&- || rc=$?
  # 5, 6, 7: delivered, only the pane was not rung (spool-send.sh)
  case "$rc" in
    0|5|6|7) echo "ALERT sent to $to" ;;
    *) do_log "WARN the alert to $to was not sent (rc $rc): the next tick sends it again"; return 1 ;;
  esac
}
