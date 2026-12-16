#!/bin/bash
#------------------------------------------------------------------------------
# @description The post-renewal probe (SPL-8162, spec 058
# @description post-renewal-probe.md; owner HUM-10 t1 45c362c9 msgs a95e3e9a,
# @description 3daa84d5, f444589e): after every renewal of the agent login a
# @description fresh plain claude checks that EVERY agent seat of this box is
# @description running and operational, restarts the ones that are not with
# @description their own session, and exits. Started by login-check
# @description (_lc_probe_kick) when the login's sha12 changed, whichever path
# @description renewed it. One probe per box (<state>/probe.lock, flock -n:
# @description held = skipped); its repairs hold login-check's tick.lock, so
# @description they never race login-check or the Auth Replicator's resume.
# @description Per seat of the identity map ($SPOOL_ROOT/agents/<id>.json):
# @description   ok     - its process proven alive (ai_alive_fast), its pane
# @description            present, not on a login / limit screen (login-check's
# @description            two signals) nor on a dialog (spl_lease_modal_hit,
# @description            LEASE_BLOCK_RE, the auto-mode offer; seen twice,
# @description            PROBE_DIALOG_SETTLE s apart);
# @description   login | limit | dialog | nopane (alive, no pane): stuck;
# @description   dead   - no process while the record says alive, or while its
# @description            tmux window is still open;
# @description   gone   - no process, the record says not alive, no window:
# @description            it exited on its own; not restarted;
# @description   held   - <id>/lifetime/heldout: the admin clears it; not
# @description            restarted; self - the caller's own seat; not restarted.
# @description A stuck or dead seat: left alone in its cool-down (login-check's
# @description restored.<id> marks, shared with it and the replicator's
# @description resume), else re-read right before the stop, stopped (pane,
# @description then its own pid) and resumed by do_spl_agent_identity_restore
# @description (the same session id). One whose session cannot resume goes to
# @description do_spl_agent_restart (a NEW session from its handoff), said so.
# @description The orchestrator (fleet orch lease, SPEC-spool-fleet-roles.md
# @description 4.1), read on the hub: a holder fresher than LEASE_STALE s, or
# @description one whose seat runs fine on this box, is never touched. A stale
# @description one: the probe takes the lease by compare-and-set (--if-gen,
# @description reason failover) for this box's orch seat (lease.conf
# @description LEASE_ORCH), restarts that seat FIRST, asks the stale holder's
# @description box for its own probe through box-exec (row post-renewal-probe,
# @description no wait), then hands the lease back to the holder before it by
# @description compare-and-set (reason handback). A lost compare-and-set
# @description (someone else wrote) = no take, or no hand-back. A probe that
# @description dies holding it lets the lease go stale: the fleet loop fails
# @description over as usual.
# @description PROBE_VIA=claude runs the probe inside ONE plain `claude -p` as
# @description the agent user (<state>/claude.lock); no PROBE-DONE answer =
# @description the shell runs it. Report: one line per seat (stdout and
# @description <state>/probe.log) and one spool note per run to the dispatch
# @description lease holder. Last line: "post-renewal-probe@<tag>: seats=..
# @description ok=.. login=.. limit=.. dialog=.. nopane=.. dead=.. gone=..
# @description held=.. self=.. stopped=.. restored=.. failed=.. lease=..".
# @description Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param PROBE_VIA (optional) - shell (default) or claude
# @param PROBE_STATE_DIR (optional) - default <SPL_VAR_APP_DIR>/post-renewal-probe
# @param PROBE_LOCK_WAIT (optional) - s to wait for login-check's tick.lock, default 300
# @param PROBE_DIALOG_SETTLE (optional) - s between the two dialog reads, default 3
# @param PROBE_LEASE (optional) - 1 (default): the orch lease step; 0 off
# @param PROBE_REMOTE_BOXES (optional) - more boxes to ask for their own probe through box-exec, space-separated
# @param PROBE_CLAUDE_TIMEOUT (optional) - s the probe claude may run, default 900
# @param PROBE_TASK (optional) - the report's task id, default dispatch-post-renewal-probe
# @param LOGIN_STATE_DIR (optional) - login-check's state dir (its tick.lock and cool-down marks)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param PROBE_SEATS_CMD (optional) - tests: replaces the seat list
# @param PROBE_WINDOWS_CMD (optional) - tests: replaces the tmux window names
# @param PROBE_LEASE_CMD (optional) - tests: replaces the hub lease call (read | write <holder> <gen> <reason>)
# @param PROBE_LEASE_CONF (optional) - tests: "<orch id> <machine> <stale s>"
# @param PROBE_BOX_EXEC_CMD (optional) - tests: replaces the box-exec request
# @param PROBE_RESTART_CMD (optional) - tests: replaces do_spl_agent_restart
# @param PROBE_CLAUDE_CMD (optional) - tests: replaces the probe claude, gets the prompt as $1
# @example ./run -a do_spl_post_renewal_probe
# @example PROBE_VIA=claude DRY_RUN=0 ./run -a do_spl_post_renewal_probe
#------------------------------------------------------------------------------
do_spl_post_renewal_probe() {
  local dry="${DRY_RUN:-1}" via="${PROBE_VIA:-shell}" rc
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$via" == shell || "$via" == claude ]] || { do_log "FATAL PROBE_VIA must be shell or claude, got: '$via'"; return 1; }
  _prp_init || return 1
  if [[ "$via" == claude ]]; then _prp_claude; return; fi
  exec 6>>"$PRP_STATE/probe.lock" || return 1
  flock -n 6 || { echo "post-renewal-probe: another probe holds $PRP_STATE/probe.lock - skipped, nothing restarted"; exec 6>&-; return 0; }
  exec 8>>"$LC_STATE/tick.lock" || { exec 6>&-; return 1; }
  if ! flock -w "${PROBE_LOCK_WAIT:-300}" 8; then
    echo "post-renewal-probe: login-check's tick.lock still held after ${PROBE_LOCK_WAIT:-300}s - skipped, nothing restarted"
    exec 8>&- 6>&-; return 0
  fi
  _prp_run; rc=$?
  exec 8>&- 6>&-
  return "$rc"
}

# The shared state: login-check's helpers and dir, this probe's dir, the counts.
_prp_init() {
  local d
  d="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  declare -F _lc_scan >/dev/null || source "$d/spl-agent-login-check.func.sh"
  declare -F do_spl_agent_identity_restore >/dev/null || source "$d/spl-agent-identity-restore.func.sh"
  declare -F spl_lease_modal_hit >/dev/null || source "$d/spl-dispatch-lease.func.sh"
  _lc_deps
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh" || return 1
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then spool_test_guard || return 96; fi
  LC_STATE="$(_lc_state_dir)" || return 1
  PRP_STATE="${PROBE_STATE_DIR:-$(dirname "$LC_STATE")/post-renewal-probe}"
  mkdir -p "$LC_STATE" "$PRP_STATE" 2>/dev/null || { do_log "FATAL cannot create $LC_STATE or $PRP_STATE"; return 1; }
  LC_TAG="$(ai_tag)"; LC_DRY="${DRY_RUN:-1}"
  LC_COOL="$(_lc_cooldown_min)" || return 1; LC_COOL=$((LC_COOL * 60))
  [[ -n "${SPOOL_AGENT_USER:-}" ]] || SPOOL_AGENT_USER="$(SPOOL_AGENT_USER=''; _spool_box_env_load; printf '%s' "${SPOOL_AGENT_USER:-}")"
  LC_NOTE=(); LC_WARN=(); LC_STOPPED=0; LC_RESTORED=0; LC_FAILED=0
  PRP_LINES=(); PRP_LEASE="none"; PRP_ORCH=""; PRP_TOOK=0; PRP_PREV=""; PRP_GEN=""; PRP_WANT=""; PRP_REMOTE=()
  declare -gA PRP_N=()
}

# One probe run: the lease, the seats (the orch seat first), the remote asks,
# the hand-back, the report.
_prp_run() {
  local seats id st pid pane cls k summary
  [[ "${PROBE_LEASE:-1}" == 1 ]] && _prp_lease_take
  seats="$(_prp_seats)"
  [[ -n "$PRP_ORCH" ]] && seats="$(awk -v o="$PRP_ORCH" '$1 == o' <<<"$seats"; awk -v o="$PRP_ORCH" '$1 != o' <<<"$seats")"
  while read -r id st pid pane; do
    [[ -n "$id" ]] || continue
    cls="$(_prp_class "$id" "$st" "$pid" "$pane")"
    PRP_N[$cls]=$(( ${PRP_N[$cls]:-0} + 1 ))
    case "$cls" in
      ok) _prp_line "$id" ok "running and operational" ;;
      gone) _prp_line "$id" gone "no process, no window: exited on its own; not restarted" ;;
      held) _prp_line "$id" held "held out ($SPOOL_ROOT/$id/lifetime/heldout): the admin clears it; not restarted" ;;
      self) _prp_line "$id" self "the caller's own seat; not restarted" ;;
      *) _prp_fix "$id" "$cls" "$pid" "$pane" ;;
    esac
  done <<<"$seats"
  _prp_remote_all
  ((PRP_TOOK == 1)) && _prp_lease_return
  summary="post-renewal-probe@${LC_TAG:-box}: seats=$(grep -c . <<<"$seats")"
  for k in ok login limit dialog nopane dead gone held self; do summary+=" $k=${PRP_N[$k]:-0}"; done
  summary+=" stopped=$LC_STOPPED restored=$LC_RESTORED failed=$LC_FAILED lease=$PRP_LEASE$([[ "$LC_DRY" == 1 ]] && echo ' (DRY_RUN)')"
  for k in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do echo "  $k"; done
  _prp_report "$summary"
  echo "$summary"
  ((LC_FAILED == 0))
}

# Every seat of the identity map: "<id> live|dead|off <pid|-> <pane|->".
# live = ai_alive_fast proves it; dead = the record says alive, no process;
# off = the record says not alive.
_prp_seats() {
  if [[ -n "${PROBE_SEATS_CMD:-}" ]]; then bash -c "$PROBE_SEATS_CMD"; return 0; fi
  local f id pid pane live
  live="$(ai_tmux list-panes -a -F '#{pane_id}' 2>/dev/null)"
  for f in "$(ai_dir)"/*.json; do
    [[ -e "$f" ]] || continue
    id="${f##*/}"; id="${id%.json}"
    [[ "$id" =~ ^${SPOOL_AGENT_ID_RX}$ ]] || continue
    if pid="$(ai_alive_fast "$id")"; then
      pane="$(ai_pane_of "$id" "$live")" || pane=-
      echo "$id live $pid $pane"
    elif [[ "$(ai_field "$id" alive)" == true ]]; then echo "$id dead - -"
    else echo "$id off - -"; fi
  done
}

# The class of one seat (see the header).
_prp_class() {
  local id="$1" st="$2" pid="$3" pane="$4"
  [[ -e "$SPOOL_ROOT/$id/lifetime/heldout" ]] && { echo held; return; }
  [[ -n "${SPOOL_AGENT_ID:-}" && "${SPOOL_AGENT_ID%@*}" == "$id" ]] && { echo self; return; }
  case "$st" in
    live)
      [[ "$pane" == - ]] && { echo nopane; return; }
      _prp_live_bad "$pid" "$pane" || echo ok ;;
    dead) echo dead ;;
    *) if _prp_window_of "$id"; then echo dead; else echo gone; fi ;;
  esac
}

# Prints login | limit | dialog when the live seat's pane is stuck; non-zero
# when it answers.
_prp_live_bad() {
  local w
  w="$(_lc_stuck_now "$1" "$2")" && { echo "$w"; return 0; }
  _prp_dialog "$2" || return 1
  sleep "${PROBE_DIALOG_SETTLE:-3}"
  _prp_dialog "$2" || return 1
  echo dialog
}

# 0 when PANE shows a dialog the seat waits on: a modal of the lease's list,
# a login-method / trust / text-style screen, or the auto-mode offer.
_prp_dialog() {
  local text
  text="$(_lc_capture "$1" | grep -v '^[[:space:]]*$' | tail -n "${PROBE_PANE_TAIL:-24}")"
  [[ -n "$text" ]] || return 1
  [[ -n "$(spl_lease_modal_hit "$text")" ]] && return 0
  grep -qiE -- "${LEASE_BLOCK_RE:-$LEASE_BLOCK_RE_DEFAULT}|make auto mode your default" <<<"$text"
}

# 0 when a tmux window still carries ID: "<id>", "<id>@<tag>" or "<tag>: <id>...".
_prp_window_of() {
  local names
  if [[ -n "${PROBE_WINDOWS_CMD:-}" ]]; then names="$(bash -c "$PROBE_WINDOWS_CMD")"
  else names="$(ai_tmux list-windows -a -F '#{window_name}' 2>/dev/null)"; fi
  grep -qE "^([a-z0-9-]+: )?$1(@[a-z0-9-]+)?( |\$)" <<<"$names"
}

_prp_line() {
  local l="$1: $2 - $3"
  PRP_LINES+=("$l"); echo "  $l"
  [[ "$LC_DRY" == 0 ]] && printf '%s %s\n' "$(date -u +%FT%TZ)" "$l" >>"$PRP_STATE/probe.log" 2>/dev/null
  return 0
}

# Repair ONE dead or stuck seat (CLS login|limit|dialog|nopane|dead).
_prp_fix() {
  local id="$1" cls="$2" pid="$3" pane="$4" why r0="$LC_RESTORED" f0="$LC_FAILED"
  if why="$(_lc_cooling "$id" "$pid")"; then _prp_line "$id" "$cls" "left alone: $why"; return 0; fi
  if ! why="$(_lc_restorable "$id")"; then _prp_restart "$id" "$cls" "$why"; return 0; fi
  if [[ "$LC_DRY" == 1 ]]; then _prp_line "$id" "$cls" "PLAN stop (pane $pane, pid $pid) and resume its own session"; return 0; fi
  if [[ "$pid" != - ]]; then
    if [[ "$cls" != nopane ]] && ! _prp_live_bad "$pid" "$pane" >/dev/null; then
      if ! _lc_bare "$pid" "$pane"; then _prp_line "$id" "$cls" "recovered before the stop; left alone"; return 0; fi
    elif _lc_stop "$id" "$pid" "$pane" "${LOGIN_STOP_WAIT:-15}"; then LC_STOPPED=$((LC_STOPPED + 1))
    else LC_FAILED=$((LC_FAILED + 1)); _prp_line "$id" "$cls" "FAILED to stop pid $pid; not restored"; return 0; fi
  fi
  _lc_restore "$id"
  date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  if ((LC_RESTORED > r0)); then _prp_line "$id" "$cls" "restarted: identity_restore resumed its own session"
  else
    ((LC_FAILED == f0)) && LC_FAILED=$((LC_FAILED + 1))
    _prp_line "$id" "$cls" "FAILED: identity_restore did not start it"
  fi
}

# A seat whose session cannot resume (WHY): do_spl_agent_restart, a new
# session under the same id from its handoff (spec 102 4.1).
_prp_restart() {
  local id="$1" cls="$2" why="$3" out rc
  if [[ "$LC_DRY" == 1 ]]; then _prp_line "$id" "$cls" "PLAN its session cannot resume ($why): do_spl_agent_restart"; return 0; fi
  if [[ -n "${PROBE_RESTART_CMD:-}" ]]; then out="$(ID="$id" DRY_RUN=0 bash -c "$PROBE_RESTART_CMD" 2>&1)"; rc=$?
  else
    declare -F do_spl_agent_restart >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-restart.func.sh"
    out="$(ID="$id" DRY_RUN=0 do_spl_agent_restart 2>&1)"; rc=$?
  fi
  printf '%s\n' "$out" | tail -n 5 | sed 's/^/  restart: /'
  date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  if ((rc == 0)); then LC_RESTORED=$((LC_RESTORED + 1)); _prp_line "$id" "$cls" "its session cannot resume ($why): do_spl_agent_restart started a NEW session"
  else LC_FAILED=$((LC_FAILED + 1)); _prp_line "$id" "$cls" "its session cannot resume ($why): do_spl_agent_restart exited $rc"; fi
}

# The hub's orch lease: "read" or "write <holder> <gen> <reason>", the hub's
# JSON on stdout (the fleet loop's own calls, spl_fleet_hub).
_prp_lease_hub() {
  if [[ -n "${PROBE_LEASE_CMD:-}" ]]; then bash -c "$PROBE_LEASE_CMD \"\$@\"" _ "$@"; return; fi
  (
    spl_lease_init ro && spl_fleet_ids && spl_fleet_hub_init || exit 1
    if [[ "$1" == read ]]; then spl_fleet_hub --fleet "$LEASE_FLEET" --role orch
    else spl_fleet_hub --fleet "$LEASE_FLEET" --role orch --holder "$2" --if-gen "$3" --reason "$4"; fi
  )
}

# "<orch seat id> <this machine> <stale s>" from lease.conf; non-zero = no fleet lease here.
_prp_lease_conf() {
  [[ -n "${PROBE_LEASE_CONF:-}" ]] && { echo "$PROBE_LEASE_CONF"; return 0; }
  ( spl_lease_init ro && spl_fleet_ids >/dev/null 2>&1 && [[ -n "${LEASE_ORCH:-}" ]] && echo "$LEASE_ORCH $LEASE_MACHINE $LEASE_STALE" )
}

# Take the orch lease only when its holder is stale and not running fine here.
_prp_lease_take() {
  local conf orch me stale out FH FG FA FW want hid prev age
  conf="$(_prp_lease_conf 2>/dev/null)" || { PRP_LEASE="none(no fleet lease on this box)"; return 0; }
  read -r orch me stale <<<"$conf"
  out="$(_prp_lease_hub read 2>&1)" && spl_fleet_read "$out" || { PRP_LEASE="unread"; LC_WARN+=("the orch lease could not be read: $(tail -n 1 <<<"$out" | cut -c1-120)"); return 0; }
  hid="${FH%@*}"
  [[ "${FH#*@}" == "$me" && -n "$hid" ]] && PRP_ORCH="$hid"
  ((FA < 0)) && { PRP_LEASE="empty(not taken)"; return 0; }
  ((FA <= stale)) && { PRP_LEASE="live($FH,${FA}s)"; return 0; }
  if [[ -n "$PRP_ORCH" ]]; then
    local st pid pane
    read -r _ st pid pane < <(_prp_seats | awk -v i="$hid" '$1 == i')
    [[ -n "${st:-}" && "$(_prp_class "$hid" "$st" "$pid" "$pane")" == ok ]] && { PRP_LEASE="kept($FH runs here,${FA}s)"; return 0; }
  fi
  want="$orch@$me"; prev="$FH"; age="$FA"
  if [[ "$LC_DRY" == 1 ]]; then PRP_LEASE="PLAN-take($prev,${age}s)"; PRP_ORCH="$orch"; return 0; fi
  # the write's answer is the row after it: FG its new gen, FH the new holder
  if out="$(_prp_lease_hub write "$want" "$FG" failover 2>&1)" && spl_fleet_read "$out" && [[ "$FW" == true ]]; then
    PRP_TOOK=1; PRP_PREV="$prev"; PRP_GEN="$FG"; PRP_WANT="$want"; PRP_ORCH="$orch"; PRP_LEASE="taken($prev,${age}s)"
    [[ -n "$prev" && "${prev#*@}" != "$me" ]] && PRP_REMOTE+=("${prev#*@}")
  else PRP_LEASE="lost($prev,${age}s)"; fi
}

# Hand the lease back to the holder before the take, unless someone wrote since.
_prp_lease_return() {
  local out FH FG FA FW
  if [[ "$PRP_PREV" == "$PRP_WANT" ]]; then
    PRP_LEASE+="+kept(same holder)"; return 0
  fi
  if out="$(_prp_lease_hub write "$PRP_PREV" "$PRP_GEN" handback 2>&1)" && spl_fleet_read "$out" && [[ "$FW" == true ]]; then
    PRP_LEASE+="+returned"
  else PRP_LEASE+="+not-returned(moved since)"; fi
}

# Ask each remote box (the stale holder's, PROBE_REMOTE_BOXES) for its own
# probe through box-exec, no wait: a box whose own claude cannot start is
# repaired from here.
_prp_remote_all() {
  local b out seen=" "
  # shellcheck disable=SC2206 # a space-separated list, split on purpose
  local -a boxes=("${PRP_REMOTE[@]}" ${PROBE_REMOTE_BOXES:-})
  for b in "${boxes[@]}"; do
    [[ -n "$b" && "$seen" != *" $b "* && "$b" != "${LC_TAG:-}" ]] || continue
    seen+="$b "
    if [[ "$LC_DRY" == 1 ]]; then _prp_line "@$b" remote "PLAN box-exec post-renewal-probe"; continue; fi
    if [[ -n "${PROBE_BOX_EXEC_CMD:-}" ]]; then out="$(bash -c "$PROBE_BOX_EXEC_CMD \"\$1\"" _ "$b" 2>&1)"
    else out="$(bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/box-exec.sh" --box "$b" --wait 0 post-renewal-probe 2>&1)"; fi
    if [[ $? == 0 ]]; then _prp_line "@$b" remote "box-exec post-renewal-probe asked: $(tail -n 1 <<<"$out" | cut -c1-80)"
    else _prp_line "@$b" remote "box-exec refused: $(tail -n 1 <<<"$out" | cut -c1-120)"; fi
  done
}

# One spool note to the dispatch lease holder per run.
_prp_report() {
  local to body send l
  to="$(_lc_alert_to)"
  body="**$1**"$'\n'
  for l in "${PRP_LINES[@]}" "${LC_NOTE[@]}" "${LC_WARN[@]}"; do body+="- $l"$'\n'; done
  if [[ "$LC_DRY" == 1 ]]; then echo "PLAN report to $to"; return 0; fi
  send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind note \
    --task "${PROBE_TASK:-dispatch-post-renewal-probe}" --no-ask --body "$body" >/dev/null 2>&1 ||
    { do_log "WARN the probe report to $to was not sent"; return 0; }
  echo "REPORT sent to $to"
}

# PROBE_VIA=claude: ONE plain claude runs the shell probe and answers
# PROBE-DONE <rc>; it did not start, failed or never answered = the shell runs it.
_prp_claude() {
  local out rc t="${PROBE_CLAUDE_TIMEOUT:-900}" user="${SPOOL_AGENT_USER:-$(id -un)}"
  exec 7>>"$PRP_STATE/claude.lock" || return 1
  flock -n 7 || { echo "post-renewal-probe: another probe claude runs - skipped"; exec 7>&-; return 0; }
  if [[ -n "${PROBE_CLAUDE_CMD:-}" ]]; then out="$(bash -c "$PROBE_CLAUDE_CMD \"\$1\"" _ "$(_prp_prompt)" 2>&1)"; rc=$?
  else
    [[ "$t" =~ ^[1-9][0-9]*$ ]] || t=900
    local run=(); [[ "$user" == "$(id -un)" ]] || run=(sudo -n -u "$user" -H)
    out="$("${run[@]}" bash -lc 'cd "$1" && exec timeout "$2" claude -p --dangerously-skip-permissions "$3"' _ "$PROJ_PATH" "$t" "$(_prp_prompt)" </dev/null 2>&1)"; rc=$?
  fi
  exec 7>&-
  if ((rc == 0)) && grep -qE '^PROBE-DONE [0-9]+$' <<<"$out"; then
    echo "post-renewal-probe: the probe claude ran it, $(grep -E '^PROBE-DONE [0-9]+$' <<<"$out" | tail -n 1)"; return 0
  fi
  echo "post-renewal-probe: WARN the probe claude did not finish (exit $rc: $(tail -n 1 <<<"$out" | cut -c1-160)); the shell probe runs instead"
  PROBE_VIA=shell do_spl_post_renewal_probe
}

_prp_prompt() {
  printf '%s\n' "You are the post-renewal probe of box ${LC_TAG:-this box}: the agent login was just renewed. Do exactly these steps, nothing else:" \
    "1. Run: cd $PROJ_PATH && PROBE_VIA=shell DRY_RUN=${LC_DRY} ./run -a do_spl_post_renewal_probe ; echo RC=\$?" \
    "2. Answer with one line, exactly: PROBE-DONE <the RC of step 1>. Then stop."
}
