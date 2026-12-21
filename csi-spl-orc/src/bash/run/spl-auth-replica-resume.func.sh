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
# @description A seat whose own gate runs (SPL-8862: a pre-push or push gate,
# @description a module suite or the review-ready self-check under its claude,
# @description or a gate ticket or slot naming it in the box's gate slot dir)
# @description is left until the gate ends, for at most cnf
# @description env.prepush.rotate_defer_max_s (14400 s) of it; after a renewal
# @description the run then exits 76, so the replicator keeps the resume
# @description pending and a later tick resumes that seat.
# @description Each one, one at a time: left alone while it cools down (this
# @description check or login-check restored it, or its claude started, under
# @description cnf env.box.login_check.cooldown_min ago); not stopped when the
# @description restore cannot bring it back (session, worktree, adapter,
# @description transcript); a stuck seat that recovered before the stop is
# @description left alone; else its pane and ITS OWN claude pid are stopped and
# @description do_spl_agent_identity_restore resumes ITS OWN session (--resume
# @description <sid>, its worktree, its tmux window, the launcher's flags, as
# @description the agent user), its restore note naming the real cause: the
# @description Auth Replicator's resume after a login renewal, or of a seat
# @description stuck on the login or limit screen (IDENTITY_RESTORE_CAUSE).
# @description Then the seat must reach its input box in the
# @description pane the restore names (start-check.inc.sh, AUTH_REPLICA_READY_WAIT
# @description s): Claude's "This session belongs to another account" dialog
# @description is answered in code with "Continue, and don't ask again" ONLY
# @description when both accounts it names are on the owner's list, the
# @description private overlay's section claude_trusted_accounts (cnf
# @description env.box.auth_replicator.trusted_accounts stays empty: the repo
# @description is public; owner HUM-10 t1 45c362c9 msgs 62147140, a3bbcfae);
# @description any other account gets no keys and one
# @description spool blocker to the dispatch holder naming the box and the
# @description agent, never an account. Any other known dialog, or no input
# @description box, counts the seat failed, named (exit 1).
# @description Then every other running claude seat of the box (one this run
# @description did not resume: parked by a hand restart, a login-check
# @description restore, a seat left alone above) whose screen shows that
# @description dialog live gets the SAME rule (SPL-8461): both accounts
# @description trusted = answered; else no keys, the seat failed, and one
# @description blocker per seat and claude pid (<state>/parked.<id>.<pid>),
# @description not one per run. A dry run plans it, no keys.
# @description It holds login-check's tick lock (one per box), so two ticks
# @description never restart at once. Held: it waits up to cnf
# @description env.box.auth_replicator.resume_lock_wait_s (60) s. Still held,
# @description or anything else that stops it before the first seat (the state
# @description directory, the lock file, a library, a bad parameter or cnf value):
# @description exit 75, its own code for "did NOT run, nothing restarted, try
# @description again" (SPL-8361), with what has the lock open when this user
# @description can read it. Exit 0 = it ran, 1 = it ran and a seat failed,
# @description 76 = it ran after a renewal and left a seat whose gate runs
# @description (76 wins over 1: another seat that failed is retried with it).
# @description Last line: "auth-replica-resume@<tag>: changed=.. seats=..
# @description stuck=.. stopped=.. restored=.. failed=.. parked=.. gated=..". Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_CHANGED (optional) - 1: the login's bytes changed, every running claude seat is restarted; default 0, the stuck ones only
# @param AUTH_REPLICA_SINCE (optional) - epoch; with AUTH_REPLICA_CHANGED=1 a seat restarted or started at or after it already runs on the new login and is left alone (a retry goes on where the last one stopped)
# @param AUTH_REPLICA_RESUME_LOCK_WAIT (optional) - s to wait for login-check's tick lock, default cnf env.box.auth_replicator.resume_lock_wait_s, else 60
# @param AUTH_REPLICA_READY_WAIT (optional) - s a resumed seat gets to draw its input box, default 60
# @param AUTH_REPLICA_KEYS_CMD (optional, tests) - stands in for tmux send-keys: gets <pane> <key>, one key a call
# @param SPL_PRIVATE_CNF (optional) - the private overlay, default ~/.gcp/.csi/csi-spl-private.yaml
# @param AUTH_REPLICA_CNF (optional) - the cnf that holds trusted_accounts, default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param LOGIN_SEND (optional, tests) - stands in for spool-send.sh
# @param LOGIN_STOP_WAIT (optional) - s a stopped claude gets before KILL, default 15
# @param AUTH_REPLICA_GATE_SLOT_DIR (optional) - the box's gate slot dir, default SPL_GATE_SLOT_DIR, else /var/tmp/csi-spl-gate-slots
# @param AUTH_REPLICA_GATE_MAX_AGE (optional) - s a seat's gate holds its resume, default cnf env.prepush.rotate_defer_max_s, else 14400
# @param LOGIN_STATE_DIR (optional) - login-check's state dir (its lock and cool-down marks), default <SPL_VAR_APP_DIR>/agent-login-check
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_auth_replica_resume
# @example AUTH_REPLICA_CHANGED=1 DRY_RUN=0 ./run -a do_spl_auth_replica_resume
#------------------------------------------------------------------------------
do_spl_auth_replica_resume() {
  local dry="${DRY_RUN:-1}" changed="${AUTH_REPLICA_CHANGED:-0}" wait="${LOGIN_STOP_WAIT:-15}" seats stuck todo lw
  [[ "$dry" == 0 || "$dry" == 1 ]] || { _arr_norun "DRY_RUN must be 0 or 1, got: '$dry'"; return; }
  [[ "$changed" == 0 || "$changed" == 1 ]] || { _arr_norun "AUTH_REPLICA_CHANGED must be 0 or 1, got: '$changed'"; return; }
  [[ "${AUTH_REPLICA_SINCE:-}" =~ ^[0-9]{0,12}$ ]] || { _arr_norun "AUTH_REPLICA_SINCE must be an epoch, got: '$AUTH_REPLICA_SINCE'"; return; }
  [[ "$wait" =~ ^[0-9]+$ ]] || { _arr_norun "LOGIN_STOP_WAIT must be seconds, got: '$wait'"; return; }
  declare -F _lc_scan >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  declare -F do_spl_agent_identity_restore >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-identity-restore.func.sh"
  _lc_deps
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh" || { _arr_norun "agent-identity.inc.sh does not load"; return; }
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
  LC_NOTE=(); LC_WARN=(); LC_STOPPED=0; LC_RESTORED=0; LC_FAILED=0; ARR_DONE=" "; ARR_PARKED=0; ARR_ONCE=""; ARR_GATED=0
  seats="$(_lc_agents)"; stuck="$(_lc_scan)"
  if [[ "$changed" == 1 ]]; then todo="$(awk 'NF >= 3 { print $1, $2, $3, "changed" }' <<<"$seats")"; else todo="$stuck"; fi
  [[ -n "$todo" ]] && _arr_each "$todo" "$wait"
  _arr_parked "$seats"
  local n; for n in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do echo "  $n"; done
  echo "auth-replica-resume@${LC_TAG:-box}: changed=$changed seats=$(grep -c . <<<"$seats") stuck=$(grep -c . <<<"$stuck") stopped=$LC_STOPPED restored=$LC_RESTORED failed=$LC_FAILED parked=$ARR_PARKED gated=$ARR_GATED$([[ "$dry" == 1 ]] && echo ' (DRY_RUN)')"
  exec 8>&-
  # 76 wins over a seat's failure: the replicator must keep resume.pending
  # for the gated seat (R7 g-787 W1); the failure lines are printed above
  [[ "$changed" == 1 && "$dry" == 0 && "$ARR_GATED" -gt 0 ]] && return 76
  ((LC_FAILED == 0)) || return 1
  return 0
}

# _arr_norun <why>: the action stopped before the first seat. Exit 75, never
# 0 or 1 (those say it ran), so the replicator runs it again (_ar_retry).
_arr_norun() { echo "auth-replica-resume@${LC_TAG:-box}: did NOT run, nothing restarted (exit 75): $1"; return 75; }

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
    if w="$(_arr_gate "$id" "$pid")"; then ARR_GATED=$((ARR_GATED + 1)); LC_NOTE+=("$id left alone until its gate ends: $w"); continue; fi
    if ! w="$(_lc_restorable "$id")"; then LC_WARN+=("$id ($why) cannot be restored: $w; not stopped"); continue; fi
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN stop $id (pane $pane, pid $pid, $why) and resume its own session"); continue; fi
    if [[ "$why" != changed ]] && ! _lc_stuck_now "$pid" "$pane" >/dev/null; then
      if _lc_bare "$pid" "$pane"; then LC_NOTE+=("$id: its claude exited, pane $pane is a bare shell; resumed without a stop")
      else LC_NOTE+=("$id recovered before the stop; left alone"); continue; fi
    elif _lc_stop "$id" "$pid" "$pane" "$wait"; then LC_STOPPED=$((LC_STOPPED + 1))
    else LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to stop $id (pid $pid)"); continue; fi
    _arr_restore "$id" "$why"
    date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  done <<<"$1"
}

# _arr_cause <why>: the cause the seat's restore note names (SPL-8862),
# never "the box tmux server restarted": why changed = a renewal, login or
# limit = the seat was stuck on that screen.
_arr_cause() {
  if [[ "$1" == changed ]]; then echo "the Auth Replicator, which resumed every claude seat of the box after a login renewal"
  else echo "the Auth Replicator's resume of this seat, stuck on the $1 screen"; fi
}

# _arr_gate <id> <pid>: why the seat's own gate runs, exit 0; exit 1 when
# none runs (SPL-8862: c-703's ~70 min land gate and c-710's gate died with
# the sweep at 00:00Z 2026-12-21). A gate = a process under its claude whose
# command line matches spl_wd_gate_re (the pre-push gate, a push, a module
# suite, the review-ready self-check), or a live gate ticket or slot naming
# it in the box's gate slot dir (do_spl_push_master's worker runs out of
# that tree; the rows as the lane rotation reads them, SPL-7829). One older
# than AUTH_REPLICA_GATE_MAX_AGE (cnf env.prepush.rotate_defer_max_s, 14400
# s) holds nothing, so a hung gate cannot keep a seat on an old login.
_arr_gate() {
  local dir="${AUTH_REPLICA_GATE_SLOT_DIR:-${SPL_GATE_SLOT_DIR:-/var/tmp/csi-spl-gate-slots}}" cap f gp st a b c rest who age m
  cap="${AUTH_REPLICA_GATE_MAX_AGE:-$(_arr_gate_cap)}"; [[ "$cap" =~ ^[0-9]+$ ]] || cap=14400
  for f in "$dir"/q-[0-9]* "$dir"/slot-*.who; do
    [[ -f "$f" ]] || continue
    read -r gp st a b c rest <"$f" 2>/dev/null || true
    [[ "$gp" =~ ^[1-9][0-9]*$ && -n "$st" && "$(_arr_pstart "$gp")" == "$st" ]] || continue
    if [[ "${f##*/}" == q-* ]]; then who="$a" rest="$b${c:+ $c}${rest:+ $rest}"; else who="$b"; fi
    [[ "$who" == - ]] && who="${rest##* }"
    [[ "$who" == "$1" ]] || continue
    age="$(_arr_page "$gp")"; [[ "$age" =~ ^[0-9]+$ ]] && ((age < cap)) || continue
    echo "gate ${f##*/} (pid $gp, $((age / 60)) min)"; return 0
  done
  [[ "$2" =~ ^[1-9][0-9]*$ ]] || return 1
  while read -r gp m; do
    age="$(_arr_page "$gp")"; [[ "$age" =~ ^[0-9]+$ ]] && ((age < cap)) || continue
    echo "pid $gp runs '$(cut -c1-80 <<<"$m")' ($((age / 60)) min)"; return 0
  done < <(_arr_gate_kids "$2")
  return 1
}

# _arr_gate_kids <pid>: "<pid> <command line>" of each descendant of pid
# whose command line matches spl_wd_gate_re; a match's own subtree is not
# searched.
_arr_gate_kids() {
  local root="${AUTH_REPLICA_PROC_ROOT:-/proc}" re p d pp cl
  declare -F spl_wd_gate_re >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-gate-re.func.sh"
  re="$(spl_wd_gate_re)"
  local -A kids=()
  while read -r d pp; do [[ "$pp" =~ ^[0-9]+$ ]] && kids[$pp]+=" $d"; done < <(
    find "$root" -maxdepth 2 -path "$root/[0-9]*/stat" -print0 2>/dev/null | { xargs -0 -r cat 2>/dev/null || true; } |
      awk '/^[0-9]+ \(/ {p = $1; sub(/^.*\) /, ""); print p, $2}')
  local -a q=("$1")
  while ((${#q[@]})); do
    p="${q[0]}"; q=("${q[@]:1}")
    for d in ${kids[$p]:-}; do
      cl="$(tr '\0\n\r' '   ' 2>/dev/null <"$root/$d/cmdline" || true)"
      if grep -qE -- "$re" <<<"$cl"; then echo "$d $cl"; continue; fi
      q+=("$d")
    done
  done
}

# _arr_pstart <pid>: its start in clock ticks since boot (field 22 of stat),
# as gate-slot.func.sh writes it; empty when it is gone.
_arr_pstart() { awk '{sub(/^.*\) /, ""); print $20}' "${AUTH_REPLICA_PROC_ROOT:-/proc}/$1/stat" 2>/dev/null || true; }

# _arr_page <pid>: its age in seconds; empty when it is gone.
_arr_page() {
  local st up
  st="$(_arr_pstart "$1")"; [[ "$st" =~ ^[0-9]+$ ]] || return 0
  up="$(awk '{print int($1)}' /proc/uptime)"
  echo $((up - st / $(getconf CLK_TCK)))
}

# _arr_gate_cap: cnf env.prepush.rotate_defer_max_s (the lane rotation's cap
# on a gate's hold), else 14400.
_arr_gate_cap() {
  local cnf="${AUTH_REPLICA_CNF:-}" v=""
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  v="$(yq -r '.env.prepush.rotate_defer_max_s // ""' "$cnf" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ ]] && echo "$v" || echo 14400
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

# _arr_restore <id> [why]: do_spl_agent_identity_restore of ONE seat, its
# restore note naming the cause (why: changed, login or limit) (its own
# session, LOGIN_RESTORE_CMD in the tests), then the seat must reach its
# input box (_arr_ready) in the pane the restore names ("STARTED <id>: ...
# [%N]"). Not started, or no pane named = failed.
_arr_restore() {
  local id="$1" out rc pane cause
  ARR_DONE+="$id "; cause="$(_arr_cause "${2:-changed}")"
  if [[ -n "${LOGIN_RESTORE_CMD:-}" ]]; then out="$(IDENTITY_RESTORE_IDS="$id" IDENTITY_RESTORE_CAUSE="$cause" DRY_RUN=0 bash -c "$LOGIN_RESTORE_CMD" 2>&1)"; rc=$?
  else out="$(IDENTITY_RESTORE_IDS="$id" IDENTITY_RESTORE_CAUSE="$cause" DRY_RUN=0 IDENTITY_RESTORE_PAUSE="${LOGIN_RESTORE_PAUSE:-3}" do_spl_agent_identity_restore 2>&1)"; rc=$?; fi
  printf '%s\n' "$out" | sed 's/^/  restore: /'
  pane="$(sed -n "s/^STARTED $id: .*\[\(%[0-9][0-9]*\)\].*/\1/p" <<<"$out" | tail -n 1)"
  if ((rc != 0)) || [[ -z "$pane" ]]; then
    LC_FAILED=$((LC_FAILED + 1)); LC_WARN+=("the resume of $id did not start it in a pane (exit $rc)"); return 1
  fi
  LC_RESTORED=$((LC_RESTORED + 1))
  _arr_ready "$id" "$pane"
}

# _arr_ready <id> <pane>: proof the resumed seat reaches its input box,
# spool_start_check (start-check.inc.sh) over the pane for
# AUTH_REPLICA_READY_WAIT s (60). Claude's account dialog after a resume
# under the new login is answered by _arr_account, at most twice; any other
# known dialog, or no input box, fails the seat, named.
_arr_ready() {
  local id="$1" pane="$2" name rc n=0
  declare -F spool_start_check >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/start-check.inc.sh"
  local -a SPOOL_START_DIALOGS=("${SPOOL_START_DIALOGS[@]}" 'account dialog|^ARR-ACCOUNT-DIALOG$')
  while :; do
    name="$(spool_start_check "$pane" "${AUTH_REPLICA_READY_WAIT:-60}" _arr_capture)"; rc=$?
    ((rc == 0)) && { LC_NOTE+=("$id ready: its input box is drawn in pane $pane"); return 0; }
    if [[ "$rc" == 3 && "$name" == "account dialog" ]] && ((n < 2)) && _arr_account "$id" "$pane"; then
      n=$((n + 1)); LC_NOTE+=("$id: Claude's account dialog answered \"Continue, and don't ask again\" (both accounts are on the trusted list)"); continue
    fi
    LC_FAILED=$((LC_FAILED + 1)); LC_WARN+=("$id NOT ready after its resume (pane $pane): $name$(spool_start_hint "$name")"); return 1
  done
}

# _arr_parked <"id pid pane" lines>: the seats this run did not resume
# (SPL-8461: a seat restarted by hand that stops on Claude's account dialog
# was never looked at). One whose screen shows the dialog live gets the rule
# of _arr_account; answered = the dialog must be gone after the Enter. Not
# answered: failed, and its blocker is sent once per seat and claude pid
# (ARR_ONCE, the mark <state>/parked.<id>.<pid>); a seat with no live dialog
# loses its marks, so a later park is reported again.
_arr_parked() {
  local id pid pane ok
  while read -r id pid pane _; do
    [[ -n "$pane" && "$ARR_DONE" != *" $id "* && "$id" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    if [[ -z "$(_arr_dialog "$pane")" ]]; then rm -f -- "$LC_STATE/parked.$id".* 2>/dev/null; continue; fi
    ARR_PARKED=$((ARR_PARKED + 1))
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN answer Claude's account dialog $id is parked on (pane $pane), only if both its accounts are trusted"); continue; fi
    ARR_ONCE="$LC_STATE/parked.$id.${pid//[^0-9]/}"; ok=0
    if _arr_account "$id" "$pane"; then
      if [[ -z "$(_arr_dialog "$pane")" ]]; then ok=1; else _arr_report "$id" "it is still on the screen after the Enter"; fi
    fi
    if ((ok)); then
      rm -f -- "$LC_STATE/parked.$id".* 2>/dev/null
      LC_NOTE+=("$id: parked on Claude's account dialog (pane $pane), answered \"Continue, and don't ask again\" (both accounts are on the trusted list)")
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

# _arr_dialog <pane>: "<started as> <logged in as> <cursor row> <wanted row>"
# of the live account dialog ("-" for what cannot be read), nothing when none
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
_arr_dialog() {
  _lc_capture "$1" | sed -E "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g; s/$(printf '\302\240')/ /g" | awk '
    { s = $0; sub(/^[ \t]*(│)?[ \t]*/, "", s); sub(/[ \t]*(│)?[ \t\r]*$/, "", s); if (s == "") next; last = s }
    s == "This session belongs to another account" { on = 1; from = to = ""; i = c = w = 0; next }
    !on { next }
    s ~ /^Started as +[^ ]+$/ { from = s; sub(/^.* /, "", from); next }
    s ~ /^Logged in as +[^ ]+$/ { to = s; sub(/^.* /, "", to); next }
    { cur = sub(/^❯[ \t]*/, "", s) }
    s ~ /^(Exit Claude Code|Change login|Copy to .* and continue|Continue, and don.t ask again.*)$/ {
      i++; if (cur) c = i
      if (from != "" && to != "" && s == "Continue, and don\047t ask again for " from " → " to) w = i }
    END { if (on && last ~ /^enter to confirm .* esc to exit$/)
      print (from == "" ? "-" : from), (to == "" ? "-" : to), (c ? c : "-"), (w ? w : "-") }'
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
# and don't ask again" when both its accounts are trusted: the cursor is
# moved by the rows read from the screen, re-read there, and only then Enter.
# Anything else: no keys (or no Enter), a blocker to the dispatch holder,
# exit 1. No line here carries an account.
_arr_account() {
  local id="$1" pane="$2" from to cur want k t=0
  read -r from to cur want < <(_arr_dialog "$pane")
  if [[ "${from:--}" == - || "${to:--}" == - ]]; then _arr_report "$id" "its two accounts cannot be read from the screen"; return 1; fi
  _arr_trusted "$from" "$to"; k=$?
  ((k != 2)) || { _arr_report "$id" "the owner's trusted list is empty or unreadable on this box"; return 1; }
  ((k == 0)) || { _arr_report "$id" "an account in it is not on the owner's trusted list"; return 1; }
  if ! [[ "$cur" =~ ^[0-9]+$ && "$want" =~ ^[0-9]+$ ]]; then _arr_report "$id" "its options are not the known ones"; return 1; fi
  for ((k = cur; k < want; k++)); do _arr_key "$pane" Down || return 1; done
  for ((k = cur; k > want; k--)); do _arr_key "$pane" Up || return 1; done
  while [[ "$(_arr_dialog "$pane")" != "$from $to $want $want" ]]; do
    ((t++ < 20)) || { _arr_report "$id" "its cursor did not reach the option"; return 1; }
    sleep "${START_CHECK_POLL:-0.5}"
  done
  _arr_key "$pane" Enter || return 1
  for ((t = 0; t < 20; t++)); do [[ -n "$(_arr_dialog "$pane")" ]] || break; sleep "${START_CHECK_POLL:-0.5}"; done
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
    --body "**auth-replica-resume@${LC_TAG:-box}**: agent $1 is parked on Claude's \"This session belongs to another account\" dialog, not answered: $2 (private overlay, section \`claude_trusted_accounts\`). A person must choose in its pane." >/dev/null 2>&1 ||
    { LC_WARN+=("the blocker about $1 to $to was not sent"); return 0; }
  [[ -z "${ARR_ONCE:-}" ]] || : >"$ARR_ONCE" 2>/dev/null || LC_WARN+=("cannot write $ARR_ONCE: the blocker about $1 may be sent again")
}
