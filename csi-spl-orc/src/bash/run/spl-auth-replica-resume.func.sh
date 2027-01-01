#!/bin/bash
#------------------------------------------------------------------------------
# @description The Auth Replicator's resume step (SPL-8156, spec 058 "Auth
# @description Replicator"; owner HUM-10 t1 45c362c9 msgs ca68fe31 and
# @description 3daa84d5: after a renewal the running claude agents "restart
# @description ... with their own old state so that they can continue"). Shell
# @description only, no model decides or restarts. Which seats:
# @description   AUTH_REPLICA_CHANGED=1 (the replicator installed a login whose
# @description   bytes differ from the one before): every running claude agent
# @description   of the identity map on this box;
# @description   else: only the seats stuck on the login or the usage-limit
# @description   screen, by do_spl_agent_login_check's two signals (the pane
# @description   footer AND the transcript's last answer an API error), so an
# @description   unchanged login with healthy seats restarts nothing.
# @description Each one, one at a time: left alone while it cools down (this
# @description check or login-check restored it, or its claude started, under
# @description cnf env.box.login_check.cooldown_min ago); not stopped when the
# @description restore cannot bring it back (session, worktree, adapter,
# @description transcript); a stuck seat that recovered before the stop is
# @description left alone; else its pane and ITS OWN claude pid are stopped and
# @description do_spl_agent_identity_restore resumes ITS OWN session (--resume
# @description <sid>, its worktree, its tmux window, the launcher's flags, as
# @description the agent user). Then the seat must reach its input box in the
# @description pane the restore names (start-check.inc.sh, AUTH_REPLICA_READY_WAIT
# @description s): Claude's "This session belongs to another account" dialog
# @description is answered in code with "Continue, and don't ask again", and the
# @description "Continue this session as ...?" screen that can follow it with
# @description "Continue" (SPL-9302), ONLY
# @description when both accounts it names are on the owner's list, the
# @description private overlay's section claude_trusted_accounts (cnf
# @description env.box.auth_replicator.trusted_accounts stays empty: the repo
# @description is public; owner HUM-10 t1 45c362c9 msgs 62147140, a3bbcfae);
# @description any other account gets no keys and one
# @description spool blocker to the dispatch holder naming the box and the
# @description agent, never an account. Any other known dialog, or no input
# @description box, counts the seat failed, named (exit 1).
# @description A seat whose own check runs (SPL-8862, _arr_gate: a pre-push gate, a
# @description push, a module suite or the review-ready self-check under its claude,
# @description or a live gate ticket or slot that names it, a land worker's too) is not
# @description stopped until that check ends, or is env.prepush.rotate_defer_max_s old.
# @description Then every other running claude seat of the box (one this run
# @description did not resume: parked by a hand restart, a login-check
# @description restore, a seat left alone above) whose screen shows that
# @description dialog live gets the SAME rule (SPL-8461): both accounts
# @description trusted = answered; else no keys, the seat failed, and one
# @description blocker per seat and claude pid (<state>/parked.<id>.<pid>),
# @description not one per run. A dry run plans it, no keys.
# @description AUTH_REPLICA_PARKED_ONLY=1 (SPL-8508, each replicator tick that ran no
# @description resume to its end) is that step alone, under the same lock: no seat is
# @description stopped or restored; its last line is "auth-replica-resume@<tag>:
# @description parked seats only: seats=.. failed=.. parked=..".
# @description A seat is marked (<state>/stopped.<id>) right before its stop
# @description and unmarked once its restore starts it; a run cut off in
# @description between (the checker claude at its time limit, the tick
# @description killed) leaves the seat stopped with no claude and no pane,
# @description so the next run restores every marked seat that is not
# @description running, without a stop (SPL-8361 N3). A seat whose restore did
# @description not start it keeps the mark, with its count of tries, for the next
# @description run (the replicator's next tick, SPL-9904); after
# @description AUTH_REPLICA_RESUME_TRIES tries, or when it cannot be restored, it
# @description is tried no more: one spool note to the dispatch holder, and the
# @description mark goes once that note is sent. A held seat
# @description (<id>/lifetime/heldout) is not started while the hold stands.
# @description It holds login-check's tick lock (one per box), so two ticks
# @description never restart at once. Held: it waits up to cnf
# @description env.box.auth_replicator.resume_lock_wait_s (60) s. Still held,
# @description or anything else that stops it before the first seat (the state
# @description directory, the lock file, a library, a bad parameter or cnf value,
# @description no tmux server on the box's socket or one with 0 panes, SPL-9302,
# @description unless a seat marked stopped can be brought back):
# @description exit 75, its own code for "did NOT run, nothing restarted, try
# @description again" (SPL-8361), with what has the lock open when this user
# @description can read it. Exit 0 = it ran, 1 = it ran and a seat failed,
# @description 76 = after a renewal it ran (a failed seat is counted in failed=) and
# @description left a seat whose check runs: run it again with AUTH_REPLICA_SINCE.
# @description Last line: "auth-replica-resume@<tag>: changed=.. seats=..
# @description stuck=.. stopped=.. restored=.. failed=.. parked=.. gated=..". Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_KIND (optional) - the kind that was installed, as do_spl_auth_replicator takes it; one with no resume: true in the registry = nothing done, exit 0; unknown or off = FATAL, exit 2
# @param AUTH_REPLICA_CHANGED (optional) - 1: the login's bytes changed, every running claude seat is restarted; default 0, the stuck ones only
# @param AUTH_REPLICA_PARKED_ONLY (optional) - 1: only look at the seats parked on the account dialog, nothing stopped or restored; default 0
# @param AUTH_REPLICA_SINCE (optional) - epoch; with AUTH_REPLICA_CHANGED=1 a seat restarted or started at or after it already runs on the new login and is left alone (a retry goes on where the last one stopped)
# @param AUTH_REPLICA_RESUME_LOCK_WAIT (optional) - s to wait for login-check's tick lock, default cnf env.box.auth_replicator.resume_lock_wait_s, else 60
# @param AUTH_REPLICA_RESUME_TRIES (optional) - how often a stopped seat is started before it is given up with one note, default 3
# @param AUTH_REPLICA_GATE_MAX_AGE (optional) - s; a check older than this holds its seat no longer, default cnf env.prepush.rotate_defer_max_s, else 14400
# @param SPL_GATE_SLOT_DIR (optional) - the box's gate slot dir, default /var/tmp/csi-spl-gate-slots
# @param AUTH_REPLICA_READY_WAIT (optional) - s a resumed seat gets to draw its input box, default 60
# @param AUTH_REPLICA_KEYS_CMD (optional, tests) - stands in for tmux send-keys: gets <pane> <key>, one key a call
# @param SPL_PRIVATE_CNF (optional) - the private overlay, default ~/.gcp/.csi/csi-spl-private.yaml
# @param AUTH_REPLICA_CNF (optional) - the cnf that holds trusted_accounts, default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param LOGIN_SEND (optional, tests) - stands in for spool-send.sh
# @param LOGIN_STOP_WAIT (optional) - s a stopped claude gets before KILL, default 15
# @param LOGIN_STATE_DIR (optional) - login-check's state dir (its lock and cool-down marks), default <SPL_VAR_APP_DIR>/agent-login-check
# @param SPOOL_TMUX_SOCKET (optional) - the box user's tmux socket; default the box config's, else /tmp/tmux-<uid of the box user>/default
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_auth_replica_resume
# @example AUTH_REPLICA_CHANGED=1 DRY_RUN=0 ./run -a do_spl_auth_replica_resume
#------------------------------------------------------------------------------
do_spl_auth_replica_resume() {
  local dry="${DRY_RUN:-1}" changed="${AUTH_REPLICA_CHANGED:-0}" wait="${LOGIN_STOP_WAIT:-15}" seats stuck todo lw w sock n kind
  [[ "$dry" == 0 || "$dry" == 1 ]] || { _arr_norun "DRY_RUN must be 0 or 1, got: '$dry'"; return; }
  [[ "$changed" == 0 || "$changed" == 1 ]] || { _arr_norun "AUTH_REPLICA_CHANGED must be 0 or 1, got: '$changed'"; return; }
  [[ "${AUTH_REPLICA_PARKED_ONLY:-0}" == [01] ]] || { _arr_norun "AUTH_REPLICA_PARKED_ONLY must be 0 or 1, got: '$AUTH_REPLICA_PARKED_ONLY'"; return; }
  [[ "${AUTH_REPLICA_SINCE:-}" =~ ^[0-9]{0,12}$ ]] || { _arr_norun "AUTH_REPLICA_SINCE must be an epoch, got: '$AUTH_REPLICA_SINCE'"; return; }
  [[ "$wait" =~ ^[0-9]+$ ]] || { _arr_norun "LOGIN_STOP_WAIT must be seconds, got: '$wait'"; return; }
  kind="$(spl_auth_replica_kind)" || return 2
  w="$(AR_KIND="$kind" spl_auth_replica_slot .resume)" || { _arr_norun "the registry entry of kind $kind cannot be read"; return; }
  [[ "$w" == true ]] || { echo "auth-replica-resume: kind $kind has no seats to resume (cnf env.box.agent_cred_sync.$kind.main.resume is not true): nothing done"; return 0; }
  declare -F _lc_scan >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  declare -F do_spl_agent_identity_restore >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-identity-restore.func.sh"
  _lc_deps
  _arr_gate_load || { _arr_norun "no check of a seat can be read: AUTH_REPLICA_GATE_MAX_AGE='${ARR_CAP:-}' or spl-lane-rotate.func.sh"; return; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh" || { _arr_norun "agent-identity.inc.sh does not load"; return; }
  sock="$(_arr_socket)"; local -x SPOOL_TMUX_SOCKET="$sock" # read first: a bare local would hide the caller's value
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then spool_test_guard || return 96; fi
  LC_TAG="$(ai_tag)"; LC_DRY="$dry"
  LC_STATE="$(_lc_state_dir)" || { _arr_norun "no login-check state directory"; return; }
  mkdir -p "$LC_STATE" 2>/dev/null || { _arr_norun "cannot create $LC_STATE"; return; }
  LC_COOL="$(_lc_cooldown_min)" || { _arr_norun "$LC_COOL"; return; }; LC_COOL=$((LC_COOL * 60))
  lw="${AUTH_REPLICA_RESUME_LOCK_WAIT:-$(spl_auth_replica_cnf resume_lock_wait_s 60)}"
  [[ "$lw" =~ ^[0-9]+$ ]] || { _arr_norun "cnf env.box.auth_replicator.resume_lock_wait_s must be whole seconds, got '$lw'"; return; }
  { exec 8>>"$LC_STATE/tick.lock"; } 2>/dev/null || { _arr_norun "cannot open $LC_STATE/tick.lock"; return; }
  flock -w "$lw" 8 || { exec 8>&-; _arr_norun "another tick holds $LC_STATE/tick.lock after a wait of $lw s ($(_arr_holder "$LC_STATE/tick.lock"))"; return; }
  [[ -n "${SPOOL_AGENT_USER:-}" ]] || SPOOL_AGENT_USER="$(SPOOL_AGENT_USER=''; _spool_box_env_load; printf '%s' "${SPOOL_AGENT_USER:-}")"
  LC_NOTE=(); LC_WARN=(); LC_STOPPED=0; LC_RESTORED=0; LC_FAILED=0; ARR_DONE=" "; ARR_PARKED=0; ARR_GATED=0; ARR_ONCE=""
  w="$(_arr_no_panes)" || w=""
  [[ "${AUTH_REPLICA_PARKED_ONLY:-0}" == 0 ]] || { _arr_only "$w"; return; }
  seats="$(_lc_agents)"; stuck="$(_lc_scan)"
  if [[ "$changed" == 1 ]]; then todo="$(awk 'NF >= 3 { print $1, $2, $3, "changed" }' <<<"$seats")"; else todo="$stuck"; fi
  _arr_stopped "$seats"
  if [[ -n "$w" ]] && ((${#LC_NOTE[@]} == 0)); then # no pane, and no stopped seat to bring back
    for n in "${LC_WARN[@]}"; do echo "  $n"; done
    exec 8>&-; _arr_norun "$w"; return
  fi
  [[ -n "$todo" ]] && _arr_each "$todo" "$wait"
  _arr_parked "$seats"
  for n in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do echo "  $n"; done
  echo "auth-replica-resume@${LC_TAG:-box}: changed=$changed seats=$(grep -c . <<<"$seats") stuck=$(grep -c . <<<"$stuck") stopped=$LC_STOPPED restored=$LC_RESTORED failed=$LC_FAILED parked=$ARR_PARKED gated=$ARR_GATED$([[ "$dry" == 1 ]] && echo ' (DRY_RUN)')"
  exec 8>&-
  ((ARR_GATED == 0 || changed == 0 || dry == 1)) || return 76 # before a failure's 1, which would end the renewal's resume
  ((LC_FAILED == 0))
}

# _arr_only <why no pane can be read, or "">: AUTH_REPLICA_PARKED_ONLY=1, the
# parked seats alone (SPL-8508). No pane at all = no seat can be parked: 0.
_arr_only() {
  local seats n
  if [[ -n "$1" ]]; then exec 8>&-; echo "auth-replica-resume@${LC_TAG:-box}: no parked seat to look for: $1"; return 0; fi
  seats="$(_lc_agents)"; _arr_parked "$seats"
  for n in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do echo "  $n"; done
  echo "auth-replica-resume@${LC_TAG:-box}: parked seats only: seats=$(grep -c . <<<"$seats") failed=$LC_FAILED parked=$ARR_PARKED$([[ "$LC_DRY" == 1 ]] && echo ' (DRY_RUN)')"
  exec 8>&-
  ((LC_FAILED == 0))
}

# _arr_norun <why>: the action stopped before the first seat. Exit 75, never
# 0 or 1 (those say it ran), so the replicator runs it again (_ar_retry).
_arr_norun() { echo "auth-replica-resume@${LC_TAG:-box}: did NOT run, nothing restarted (exit 75): $1"; return 75; }

# _arr_socket: the box user's tmux socket (SPL-9302). This action runs as the
# agent user, whose own default socket has no server. SPOOL_TMUX_SOCKET of the
# environment, else of the box config (spl_box_key, as spl_box_env_apply reads
# it; a leading ~/ is the caller's $HOME, as there), else the one
# do_spl_agent_identity_restore resolves.
_arr_socket() {
  local s; s="$(spl_box_key SPOOL_TMUX_SOCKET)"
  [[ -n "$s" ]] || s="$(SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1; printf '%s' "${SPOOL_TMUX_SOCKET:-}")"
  [[ "$s" != \~/* ]] || s="$HOME/${s#\~/}"
  printf '%s' "$s"
}

# _arr_no_panes: why no seat can be listed, when none can: no tmux server on
# the socket, or a server with 0 panes. _lc_agents drops tmux's error, so
# either one read as "no seats", done (SPL-9302).
_arr_no_panes() {
  [[ -z "${LOGIN_AGENTS_CMD:-}" ]] || return 1
  local out
  out="$(ai_tmux list-panes -a -F '#{pane_id}' 2>&1)" && [[ "$out" == *%* ]] && return 1
  echo "no tmux pane to read on socket ${SPOOL_TMUX_SOCKET:-(none resolved)}: $(tail -n 1 <<<"${out:-0 panes}")"
}

# _arr_holder <lock file>: "open in pid <pid> <its do_ action or name>; ..."
# of the processes that have the lock file open, read from /proc (the kernel's
# lock table names the flock child, which is gone). Another user's process
# cannot be read: then "holder not readable". Never a whole command line.
_arr_holder() {
  local f p a out=""
  f="$(readlink -f "$1")"
  for p in $(find /proc/[0-9]*/fd -lname "$f" 2>/dev/null | cut -d/ -f3 | sort -nu); do
    a="$(tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep -oE 'do_[a-z0-9_]+' | sed -n 1p)"
    out+="${out:+; }pid $p ${a:-$(cat "/proc/$p/comm" 2>/dev/null)}"
  done
  echo "${out:+open in }${out:-holder not readable}"
}

# _arr_each <"id pid pane why" lines> <wait>: login-check's stop and restore,
# seat by seat. A stuck seat (why login|limit) is re-read right before its
# stop; a seat of a changed login is restarted whatever its pane shows.
_arr_each() {
  local id pid pane why w
  while read -r id pid pane why; do
    [[ -n "$pane" ]] || continue
    if w="$(_lc_cooling "$id" "$pid")"; then LC_NOTE+=("$id left alone: $w"); continue; fi
    if [[ "$why" == changed ]] && w="$(_arr_since "$id" "$pid")"; then LC_NOTE+=("$id left alone: $w"); continue; fi
    if w="$(_arr_gate "$id" "$pid")"; then ARR_GATED=$((ARR_GATED + 1)); LC_NOTE+=("$id left alone until its check ends: $w"); continue; fi
    if ! w="$(_lc_restorable "$id")"; then LC_WARN+=("$id ($why) cannot be restored: $w; not stopped"); continue; fi
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN stop $id (pane $pane, pid $pid, $why) and resume its own session"); continue; fi
    if [[ "$why" != changed ]] && ! _lc_stuck_now "$pid" "$pane" >/dev/null; then
      if _lc_bare "$pid" "$pane"; then LC_NOTE+=("$id: its claude exited, pane $pane is a bare shell; resumed without a stop")
      else LC_NOTE+=("$id recovered before the stop; left alone"); continue; fi
      _arr_mark "$id"
    elif _arr_mark "$id"; _lc_stop "$id" "$pid" "$pane" "$wait"; then LC_STOPPED=$((LC_STOPPED + 1))
    else LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to stop $id (pid $pid)"); continue; fi
    _arr_restore "$id" "$why"
    date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  done <<<"$1"
}

# _arr_gate_load: the lane rotation's gate readers, and ARR_CAP, the age in s
# from which a check holds its seat no longer.
_arr_gate_load() {
  declare -F spl_lane_rotate_slot_rows >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-lane-rotate.func.sh" || return 1
  ARR_CAP="${AUTH_REPLICA_GATE_MAX_AGE:-$(spl_lane_rotate_slot_cap_cnf)}"
  [[ "$ARR_CAP" =~ ^(0|[1-9][0-9]{0,8})$ ]]
}

# _arr_gate <id> <pid>: the seat's own running check, exit 0; exit 1 when it
# has none (SPL-8862: a stop kills the check with the seat). Read as the lane
# rotation reads it: a live ticket or slot that names the seat (pid AND start
# time, so a reused pid is no check), then the processes under its claude that
# match spl_wd_gate_re. What ends the wait: the check's end, or its age: one
# older than ARR_CAP s (the slot wait plus a full run, the rotation's own
# limit) hangs, and a hung check must not keep a seat on a dead login.
_arr_gate() {
  # shellcheck disable=SC2034 # read by spl_lane_rotate_slot_rows
  local ROTATE_LANE_GATE_SLOT_DIR="${SPL_GATE_SLOT_DIR:-/var/tmp/csi-spl-gate-slots}" pid what age
  while read -r pid what; do
    age="$(spl_rotate_age "$pid")"
    [[ "$age" =~ ^[0-9]+$ ]] && ((age < ARR_CAP)) || continue
    echo "pid $pid, $((age / 60)) min: ${what:0:80}"; return 0
  done < <(spl_lane_rotate_slot_rows "$1" | awk '{ sub(/^.*\//, "", $1); p = $2; $2 = $3 = ""; print p, "gate " $0 }'
    spl_lane_rotate_child_match "$2" "$(spl_wd_gate_re)" all)
  return 1
}

# _arr_mark <id>: <state>/stopped.<id>, written right before the seat is
# stopped and removed once its restore starts it (_arr_restore), so a run cut
# off in between (the checker claude at its time limit, the tick killed)
# leaves a mark for _arr_stopped (SPL-8361 N3).
_arr_mark() { date +%s >"$LC_STATE/stopped.$1" 2>/dev/null || LC_WARN+=("cannot write $LC_STATE/stopped.$1: a run cut off now leaves $1 stopped"); return 0; }

# _arr_tries <id>: how often the start of a stopped seat failed (the second
# word of its mark, "<epoch> <tries>"; none = 0).
_arr_tries() {
  local n; read -r _ n _ 2>/dev/null <"$LC_STATE/stopped.$1"
  [[ "${n:-}" =~ ^[0-9]{1,4}$ ]] || n=0
  echo "$n"
}
_arr_max() { local m="${AUTH_REPLICA_RESUME_TRIES:-3}"; [[ "$m" =~ ^[1-9][0-9]{0,3}$ ]] || m=3; echo "$m"; }

# _arr_failed <id>: one more failed start on its mark; the last one tells.
_arr_failed() {
  local n; n=$(($(_arr_tries "$1") + 1))
  echo "$(date +%s) $n" >"$LC_STATE/stopped.$1" 2>/dev/null || LC_WARN+=("cannot write $LC_STATE/stopped.$1: no later run tries $1 again")
  ((n < $(_arr_max))) || _arr_lost "$1" "$n tries did not start it"
}

# _arr_lost <id> <why>: a stopped seat no run starts again: one note to the
# dispatch lease holder. The mark goes only when the note is sent (from the
# checker's window it is refused, SPL-7850: the next tick's shell sends it).
# A seat that runs by now (the watchdog, a rotation) needs none.
_arr_lost() {
  local to send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  if [[ $'\n'"$(_lc_agents)" == *$'\n'"$1 "* ]]; then rm -f -- "$LC_STATE/stopped.$1"; LC_NOTE+=("$1 runs again"); return 0; fi
  to="$(_lc_alert_to)"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind note \
    --task dispatch-auth-replica-resume --no-ask \
    --body "**auth-replica-resume@${LC_TAG:-box}**: agent $1 was stopped for a login renewal and is still down: $2. It is not tried again. Restore it by hand: \`IDENTITY_RESTORE_IDS=$1 DRY_RUN=0 ./run -a do_spl_agent_identity_restore\`" >/dev/null 2>&1 ||
    { LC_WARN+=("the note that $1 is down was not sent to $to; the next run sends it"); return 0; }
  rm -f -- "$LC_STATE/stopped.$1"
  LC_WARN+=("$1 is given up ($2): $to was told")
}

# _arr_stopped <"id pid pane" lines>: the seats an earlier run stopped and
# never brought back (their stopped.<id> mark, _arr_mark). Such a seat runs
# no claude and has no pane, so no list of this run holds it: it is restored
# here, without a stop, whatever AUTH_REPLICA_CHANGED says. A seat that runs
# again (on the list) loses its mark; a held one waits, its mark kept; one
# that can no longer be restored, or is out of tries, is told (_arr_lost).
_arr_stopped() {
  local f id w
  for f in "$LC_STATE"/stopped.*; do
    [[ -e "$f" ]] || continue
    id="${f##*/stopped.}"
    if ! [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || [[ $'\n'"$1" == *$'\n'"$id "* ]]; then rm -f -- "$f"; continue; fi
    if [[ -e "$SPOOL_ROOT/$id/lifetime/heldout" ]]; then LC_NOTE+=("$id stays stopped: held out until the admin clears it"); continue; fi
    if ! w="$(_lc_restorable "$id")"; then LC_WARN+=("$id was stopped by an earlier run and cannot be restored: $w"); [[ "$LC_DRY" == 1 ]] || _arr_lost "$id" "it cannot be restored: $w"; continue; fi
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN resume $id: an earlier run stopped it and did not bring it back"); continue; fi
    if (($(_arr_tries "$id") >= $(_arr_max))); then _arr_lost "$id" "$(_arr_tries "$id") tries did not start it"; continue; fi
    LC_NOTE+=("$id: an earlier run stopped it and did not bring it back; resumed now")
    _arr_restore "$id"
    date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  done
}

# _arr_since <id> <pid>: why the seat already runs on the new login, when it
# does: restored, or its claude started, at or after AUTH_REPLICA_SINCE.
_arr_since() {
  local since="${AUTH_REPLICA_SINCE:-}" at age
  [[ -n "$since" ]] || return 1
  at="$(cat "$LC_STATE/restored.$1" 2>/dev/null)"
  if [[ "$at" =~ ^[0-9]+$ ]] && ((at >= since)); then echo "already restored since the new login"; return 0; fi
  age="$(ps -o etimes= -p "$2" 2>/dev/null | tr -d ' ')"
  [[ "$age" =~ ^[0-9]+$ ]] && (($(date +%s) - age >= since)) && echo "its claude started after the new login"
}

# _arr_restore <id> [why]: do_spl_agent_identity_restore of ONE seat (its own
# session, LOGIN_RESTORE_CMD in the tests), then the seat must reach its
# input box (_arr_ready) in the pane the restore names ("STARTED <id>: ...
# [%N]"). Not started, or no pane named = failed. The seat's restore note names
# the cause by <why> (_arr_each); none for a seat an earlier run stopped, whose
# mark does not say why (SPL-8862).
_arr_restore() {
  local id="$1" out rc pane cause=""
  case "${2:-}" in changed) cause=login-renewal ;; ?*) cause=login-check ;; esac
  ARR_DONE+="$id "
  if [[ -n "${LOGIN_RESTORE_CMD:-}" ]]; then out="$(IDENTITY_RESTORE_IDS="$id" IDENTITY_RESTORE_CAUSE="$cause" DRY_RUN=0 bash -c "$LOGIN_RESTORE_CMD" 2>&1)"; rc=$?
  else out="$(IDENTITY_RESTORE_IDS="$id" IDENTITY_RESTORE_CAUSE="$cause" DRY_RUN=0 IDENTITY_RESTORE_PAUSE="${LOGIN_RESTORE_PAUSE:-3}" do_spl_agent_identity_restore 2>&1)"; rc=$?; fi
  printf '%s\n' "$out" | sed 's/^/  restore: /'
  pane="$(sed -n "s/^STARTED $id: .*\[\(%[0-9][0-9]*\)\].*/\1/p" <<<"$out" | tail -n 1)"
  if ((rc != 0)) || [[ -z "$pane" ]]; then
    LC_FAILED=$((LC_FAILED + 1)); LC_WARN+=("the resume of $id did not start it in a pane (exit $rc)"); _arr_failed "$id"; return 1
  fi
  LC_RESTORED=$((LC_RESTORED + 1)); rm -f -- "$LC_STATE/stopped.$id"
  _arr_ready "$id" "$pane"
}

# _arr_ready <id> <pane> [capture] [answers given]: proof the resumed seat
# reaches its input box, spool_start_check (start-check.inc.sh) over the pane for
# AUTH_REPLICA_READY_WAIT s (60). Claude's account dialog after a resume
# under the new login, and the "Continue this session as ...?" screen after
# it, are answered by _arr_account, at most 3 answers in all; any other
# known dialog, or no input box, fails the seat, named.
_arr_ready() {
  local id="$1" pane="$2" name rc n="${4:-0}"
  declare -F spool_start_check >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/start-check.inc.sh"
  local -a SPOOL_START_DIALOGS=("${SPOOL_START_DIALOGS[@]}" 'account dialog|^ARR-ACCOUNT-DIALOG$')
  while :; do
    name="$(spool_start_check "$pane" "${AUTH_REPLICA_READY_WAIT:-60}" "${3:-_arr_capture}")"; rc=$?
    ((rc == 0)) && { LC_NOTE+=("$id ready: its input box is drawn in pane $pane"); return 0; }
    if [[ "$rc" == 3 && "$name" == "account dialog" ]] && ((n < 3)) && _arr_account "$id" "$pane"; then
      n=$((n + 1)); LC_NOTE+=("$id: Claude's account dialog answered \"$ARR_SAID\" (both accounts are on the trusted list)"); continue
    fi
    LC_FAILED=$((LC_FAILED + 1)); LC_WARN+=("$id NOT ready after its resume (pane $pane): $name$(spool_start_hint "$name")"); return 1
  done
}

# _arr_parked <"id pid pane" lines>: the seats this run did not resume
# (SPL-8461: a seat restarted by hand that stops on Claude's account dialog
# was never looked at). One whose screen shows the dialog live gets the rule
# of _arr_account; answered = the dialog must be gone after the Enter and the
# seat must reach its input box (_arr_ready, which answers the second screen,
# SPL-9302). Not answered: failed, and its blocker is sent once per seat and claude pid
# (ARR_ONCE, the mark <state>/parked.<id>.<pid>); a seat with no live dialog
# loses its marks, so a later park is reported again.
_arr_parked() {
  local id pid pane ok said
  while read -r id pid pane _; do
    [[ -n "$pane" && "$ARR_DONE" != *" $id "* && "$id" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    if [[ -z "$(_arr_dialog "$pane")" ]]; then rm -f -- "$LC_STATE/parked.$id".* 2>/dev/null; continue; fi
    ARR_PARKED=$((ARR_PARKED + 1))
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN answer Claude's account dialog $id is parked on (pane $pane), only if both its accounts are trusted"); continue; fi
    ARR_ONCE="$LC_STATE/parked.$id.${pid//[^0-9]/}"; ok=0
    if _arr_account "$id" "$pane"; then
      said="$ARR_SAID"
      if [[ "$(_arr_dialog "$pane")" == *" $ARR_KIND" ]]; then _arr_report "$id" "it is still on the screen after the Enter"
      elif _arr_ready "$id" "$pane" _arr_capture_box 1; then ok=1
      else ARR_ONCE=""; continue; fi
    fi
    if ((ok)); then
      rm -f -- "$LC_STATE/parked.$id".* 2>/dev/null
      LC_NOTE+=("$id: parked on Claude's account dialog (pane $pane), answered \"$said\" (both accounts are on the trusted list)")
    else
      LC_FAILED=$((LC_FAILED + 1)); LC_WARN+=("$id stays parked on Claude's account dialog (pane $pane)")
    fi
    ARR_ONCE=""
  done <<<"$1"
}

# _arr_capture <pane>: the pane's screen; while Claude's account dialog is
# live on it, one marker line instead, so nothing in the redrawn history
# above it counts. A history that only quotes the dialog is no dialog (R7
# c-208 W1, msg 81259d47).
_arr_capture() { if [[ -n "$(_arr_dialog "$1")" ]]; then echo ARR-ACCOUNT-DIALOG; else _lc_capture "$1"; fi; }

# _arr_capture_box <pane>: _arr_capture for a parked seat that was answered:
# with an input box drawn, only the empty box and what stands below it. An old
# "Please run /login" or "usage limit reached" line in the redrawn history is
# no dialog; the "Not logged in" footer below the box still is one.
_arr_capture_box() {
  local s; s="$(_arr_capture "$1")"
  if spool_screen_input_box <<<"$s" >/dev/null; then
    sed -E "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g" <<<"$s" | awk '{ l[NR] = $0 } /^─/ { r = NR } END { print l[r]; for (i = r; i <= NR; i++) print l[i] }'
  else printf '%s\n' "$s"; fi
}

# _arr_dialog <pane>: "<started as> <logged in as> <cursor row> <wanted row>
# <screen 1|2>" of the live account dialog ("-" for what cannot be read), nothing when none
# is live. Live = its title line, and its own footer as the last text line of
# the screen: with an input box drawn below, the footer is not the last line.
# The screen, measured on deb 2026-12-15 (pane capture, addresses replaced):
#   This session belongs to another account
#   Started as    user1@example.com
#   Logged in as  user2@example.com
#   ❯ Exit Claude Code
#     Change login
#     Copy to user2@example.com and continue
#     Continue, and don't ask again for user1@example.com → user2@example.com
#   enter to confirm · esc to exit
# The wanted row must name the same two accounts in that order. A row the
# pane wrapped or cut is not read: no keys.
# Screen 2 (SPL-9302) can follow the answer to screen 1; as captured on a box
# 2026-12-23 (2 panes, addresses replaced), its text wrapped at the pane width:
#   Continue this session as user2@example.com?
#   Continuing this conversation in a new account shares its history, ... You
#   won't be asked again about sessions started as user1@example.com while
#   you're logged in as user2@example.com.
#     Continue
#   ❯ Go Back
#   enter to confirm · esc to cancel
# A title line with another last line and no input box drawn is live too, its
# rows "-": no keys, reported.
# Accounts, rows and footer count only from ONE block: the title, its text, the
# option rows without a line between them (screen 2: exactly one Continue and
# one Go Back), one cursor, then the footer, then nothing. The text of screen 2
# ends with its one sentence about the accounts. Anything else is a quoted
# screen above another one: rows "-" (screen 2: or the account "-").
_arr_dialog() {
  local scr box=0
  declare -F spool_screen_input_box >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/start-check.inc.sh"
  scr="$(_lc_capture "$1")"
  spool_screen_input_box <<<"$scr" >/dev/null && box=1
  sed -E "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g; s/$(printf '\302\240')/ /g" <<<"$scr" | awk -v box="$box" '
    function start(k) { on = k; from = to = body = ""; i = c = w = cu = nw = ng = foot = bad = 0 }
    function times(re, t) { return gsub(re, "", t) }
    { s = $0; sub(/^[ \t]*(│)?[ \t]*/, "", s); sub(/[ \t]*(│)?[ \t\r]*$/, "", s); if (s == "") next; last = s }
    s == "This session belongs to another account" { start(1); next }
    s ~ /^Continue this session as .*\?$/ { start(2); if (split(s, f, " ") == 5) { to = f[5]; sub(/\?$/, "", to) }; next }
    !on { next }
    foot { bad = 1; next }
    s ~ (on == 2 ? "^enter to confirm .* esc to cancel$" : "^enter to confirm .* esc to exit$") { foot = 1; next }
    on == 1 && !i && s ~ /^Started as +[^ ]+$/ { from = s; sub(/^.* /, "", from); next }
    on == 1 && !i && s ~ /^Logged in as +[^ ]+$/ { to = s; sub(/^.* /, "", to); next }
    { cur = sub(/^❯[ \t]*/, "", s) }
    s ~ (on == 2 ? "^(Go Back|Continue)$" : "^(Exit Claude Code|Change login|Copy to .* and continue|Continue, and don.t ask again.*)$") {
      i++; if (cur) { c = i; cu++ }
      if (s == "Go Back") ng++
      if (on == 2 ? s == "Continue" : from != "" && to != "" && s == "Continue, and don\047t ask again for " from " → " to) { w = i; nw++ }
      next }
    !i { body = body " " s; next }
    { bad = 1 }
    END {
      live = (last ~ (on == 2 ? "^enter to confirm .* esc to cancel$" : "^enter to confirm .* esc to exit$"))
      if (!on || box && !live || on == 1 && !live) exit
      if (!foot || bad || cu != 1 || nw != 1 || on == 2 && ng != 1) c = w = 0
      if (on == 2 && times("sessions started as", body) == 1 && !times("Continue this session as", body) &&
          match(body, /sessions started as [^ ]+ while you[^ ]+re logged in as [^ ]+\.$/)) {
        split(substr(body, RSTART), f, " "); sub(/\.$/, "", f[10]); if (f[10] == to) from = f[4] }
      print (from == "" ? "-" : from), (to == "" ? "-" : to), (c ? c : "-"), (w ? w : "-"), on }'
}

# _arr_trusted <account>...: 0 when EVERY one is on the owner's list, whole
# and in any letter case; 2 when the list is empty or does not read on this
# box (nobody is trusted), else 1. The list (owner HUM-10 t1 45c362c9 msgs
# 62147140 and a3bbcfae): the private overlay's section
# claude_trusted_accounts, never in git; cnf
# env.box.auth_replicator.trusted_accounts stands empty in this public repo
# and is read too.
_arr_trusted() {
  local oa cnf list more="" a
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  cnf="${AUTH_REPLICA_CNF:-$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml}"
  list="$(yq -r '.env.box.auth_replicator.trusted_accounts // [] | .[]' "$cnf" 2>/dev/null)" || return 2
  # shellcheck source=/dev/null
  declare -F spl_private_list_strict >/dev/null || source "$PROJ_PATH/../$oa-iac/lib/bash/funcs/spl-private-cnf.func.sh" || return 2
  if [[ -s "$(spl_private_cnf_path)" ]]; then more="$(spl_private_list_strict claude_trusted_accounts 2>/dev/null)" || return 2; fi
  list+=$'\n'"$more"
  [[ "$list" == *@* ]] || return 2
  (($# > 0)) || return 1
  for a in "$@"; do [[ "$a" == *?@?* ]] && grep -qixF -- "$a" <<<"$list" || return 1; done
}

# _arr_account <id> <pane>: answers the live account dialog with "Continue,
# and don't ask again" (screen 2: "Continue") when both its accounts are
# trusted, both read from the screen itself. The cursor is
# moved by the rows read from the screen, re-read there, and only then Enter.
# Anything else: no keys (or no Enter), a blocker to the dispatch holder,
# exit 1. No line here carries an account.
_arr_account() {
  local id="$1" pane="$2" from to cur want k t=0
  # a "-" may be a screen still being drawn: it must hold over a few reads
  for ((k = 0; k < 6; k++)); do
    read -r from to cur want ARR_KIND < <(_arr_dialog "$pane")
    [[ " ${from:--} ${to:--} ${cur:--} ${want:--} " == *" - "* ]] || break
    sleep "${START_CHECK_POLL:-0.5}"
  done
  ARR_SAID="Continue, and don't ask again"; [[ "$ARR_KIND" != 2 ]] || ARR_SAID=Continue
  if [[ "${from:--}" == - || "${to:--}" == - ]]; then _arr_report "$id" "its two accounts cannot be read from the screen"; return 1; fi
  _arr_trusted "$from" "$to"; k=$?
  ((k != 2)) || { _arr_report "$id" "the owner's trusted list is empty or unreadable on this box"; return 1; }
  ((k == 0)) || { _arr_report "$id" "an account in it is not on the owner's trusted list"; return 1; }
  if ! [[ "$cur" =~ ^[0-9]+$ && "$want" =~ ^[0-9]+$ ]]; then _arr_report "$id" "its options are not the known ones"; return 1; fi
  for ((k = cur; k < want; k++)); do _arr_key "$pane" Down || return 1; done
  for ((k = cur; k > want; k--)); do _arr_key "$pane" Up || return 1; done
  while [[ "$(_arr_dialog "$pane")" != "$from $to $want $want $ARR_KIND" ]]; do
    ((t++ < 20)) || { _arr_report "$id" "its cursor did not reach the option"; return 1; }
    sleep "${START_CHECK_POLL:-0.5}"
  done
  _arr_key "$pane" Enter || return 1
  for ((t = 0; t < 20; t++)); do [[ "$(_arr_dialog "$pane")" == *" $ARR_KIND" ]] || break; sleep "${START_CHECK_POLL:-0.5}"; done
  return 0
}

_arr_key() {
  if [[ -n "${AUTH_REPLICA_KEYS_CMD:-}" ]]; then bash -c "$AUTH_REPLICA_KEYS_CMD \"\$@\"" _ "$1" "$2"; return; fi
  ai_tmux send-keys -t "$1" "$2"
}

# _arr_report <id> <why>: the blocker to the dispatch lease holder, the box
# and the agent named, never an account. With ARR_ONCE (a parked seat) it is
# sent once: the mark file is written after the send, and while it exists
# the next pass only logs.
_arr_report() {
  local to send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  LC_WARN+=("$1: Claude's account dialog NOT answered: $2")
  if [[ -n "${ARR_ONCE:-}" && -e "$ARR_ONCE" ]]; then LC_NOTE+=("$1: the blocker about its account dialog was sent before; not again"); return 0; fi
  to="$(_lc_alert_to)"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind blocker \
    --task dispatch-auth-replica-resume --no-ask \
    --body "**auth-replica-resume@${LC_TAG:-box}**: agent $1 is parked on Claude's account dialog (\"This session belongs to another account\" or \"Continue this session as ...?\"), not answered: $2 (private overlay, section \`claude_trusted_accounts\`). A person must choose in its pane." >/dev/null 2>&1 ||
    { LC_WARN+=("the blocker about $1 to $to was not sent"); return 0; }
  [[ -z "${ARR_ONCE:-}" ]] || : >"$ARR_ONCE" 2>/dev/null || LC_WARN+=("cannot write $ARR_ONCE: the blocker about $1 may be sent again")
}
