#!/bin/bash
#------------------------------------------------------------------------------
# @description The hourly rotation of EVERY agent on this box (owner HUM-10,
# @description 2026-10-11, t1 0bb05176: "hourly rotation for every freaky
# @description agent"; "There shouldn't be an agent which is running for more
# @description than 1 hour"; "exactly the same type of rotation as the other
# @description important boxes have"). Every live agent CLI that carries a
# @description spool id (c-, g-, m-, a-, q-), except the role seats the role
# @description rotations of THIS box own (do_spl_orch_rotate while this box
# @description holds the orch lease, do_spl_dispatch_rotate while it holds the
# @description dispatch lease; also every id a role rotation in flight acts
# @description on, spec 060 FR-010d), gets a fresh session under the same id by the
# @description spec 060 flow of spl-rotate-lib.func.sh: QUIESCE, HANDOFF (from
# @description files, /proc and tmux), SPAWN (a new window beside the old one,
# @description seeded with the lane's brief + the handoff + the ACK command),
# @description ACK (no ack = the new session is closed, the old one keeps the
# @description lane), RETIRE (/exit, TERM, KILL), CLOSE. Mechanical: nothing
# @description calls a model. ROTATE_CMD=auto is one cron tick (every minute,
# @description row lane-rotate of cnf/box-crons/box-crons.manifest):
# @description   at ROTATE_LANE_WARN_AGE (45 min) of session age the agent gets
# @description     ONE spool note "rotation at <UTC>: push what is green, write
# @description     your state" (and the pane poke); <UTC> is the earliest
# @description     start, ROTATE_LANE_WARN_LEAD after the warning, and no
# @description     START fires before it (SPL-8038);
# @description   from <UTC> on it is rotated at a quiet point: an idle pane, no
# @description     unpushed commit in its worktree, no test, push or apply under
# @description     its process; else DEFERred, the reason logged;
# @description   at its deadline it is rotated anyway, the handoff naming what
# @description     was in flight. The deadline is ROTATE_LANE_MAX_AGE (60 min)
# @description     less ROTATE_LANE_SLOT (5 min) per stagger round ahead of it,
# @description     so the cap never pushes a session past 60 min;
# @description   except mid-gate (SPL-4820): a pre-push or push gate under it
# @description     (ROTATE_LANE_GATE_RE) is never cut, DEFER gate each tick,
# @description     and it is rotated on the first tick after the gate ends, at
# @description     any age (SPL-7618: no cap by default; ROTATE_LANE_GATE_MAX_AGE
# @description     > 0 brings one back, then a gate that old is cut);
# @description   so is a lane that owns a gate ticket or slot (SPL-7829: a
# @description     q-* or slot-*.who line naming it in the gate slot dir,
# @description     foreground or backgrounded, waiting or running), DEFER gate,
# @description     up to ROTATE_LANE_GATE_SLOT_MAX_AGE; past it the lane is
# @description     rotated, and at RETIRE the old session's gate runs are
# @description     stopped and their tickets removed (never another lane's);
# @description   at most ROTATE_LANE_CAP (3) rotations run at once on a box,
# @description     each in its own worker, each seat stopped and restored on
# @description     its own; a seat rotated < 1 h ago (or failed < RETRY ago)
# @description     is never stopped again; a lane whose work was ACCEPTED is
# @description     left to the orchestrator to close; a seat under a human
# @description     hold (<spool root>/<id>/.human-hold, do_spl_wd_hold, an
# @description     epoch in the future) is never touched (SPL-2431), nor one
# @description     whose hold ended < ROTATE_LANE_HOLD_GRACE ago; the worker
# @description     reads the hold again right before the QUIESCE and right
# @description     before the old session's /exit (SPL-8038);
# @description   a lane whose vendor is on its usage limit (the watchdog's S2
# @description     kind=limit, agy's quota banner) is SKIPped, no failure,
# @description     until its reset (SPL-3779); so is one whose vendor stopped a
# @description     new session on its limit dialog here, no verdict needed
# @description     (SPL-4590, lane-rotate/limit.<kind>);
# @description   a claude seat starts only while the claude login probe (the
# @description     one do_spl_agent_login_check runs) says ok; else no rotation
# @description     and ONE note to the dispatch lease holder;
# @description   any session older than ROTATE_LANE_REPORT_AGE (65 min) is
# @description     reported to the dispatch lease holder (do_spl_agent_age_check);
# @description   a lane LOST after its rotation is told (SPL-7970): each started
# @description     rotation of an id with an agents/<id>.json is watched
# @description     (lane-rotate/watch.<id>) for ROTATE_LANE_LOST_WATCH; the record
# @description     gone with no close record (a closer's lane-rotate/closed.<id>, or
# @description     since the start an ACCEPTED, a lifetime/done or a
# @description     lifetime/issue-end, live or .retired/<id>.*) is ONE note to the
# @description     orch lease holder, then the watch ends; a note that could not
# @description     be sent keeps the watch for the next tick; a rotation still in
# @description     flight waits, a boot since the start ends it.
# @description The worker is ROTATE_CMD=one ID=<id> (it holds the id lock of
# @description spec 102 4.2); the new session runs ROTATE_CMD=ack. One line
# @description per step in <spool root>/dispatch/rotate.log (run id
# @description <UTC>-lane-<id>, which the watchdog reads as in flight); a tick's
# @description decisions in dispatch/lane-rotate/lane-rotate.log, a line only
# @description when an agent's decision changes. Dry run unless DRY_RUN=0.
# @param ROTATE_CMD (optional) - auto (default, a tick) | one | ack | handoff
# @param DRY_RUN (optional) - 1 (default) or 0
# @param ID (one, ack, handoff) - the agent id
# @param ROTATE_ID (ack) - the rotation id named in the new session's seed
# @param ROTATE / ROTATE_LANE (optional) - 0 turns it off (also <spool root>/dispatch/rotate.conf)
# @param ROTATE_LANE_CAP (optional) - rotations at once on this box, default 3
# @param ROTATE_LANE_WARN_AGE / ROTATE_LANE_MAX_AGE / ROTATE_LANE_SLOT (optional) - seconds, default 2700 / 3600 / 300
# @param ROTATE_LANE_WARN_LEAD (optional) - seconds from the warning to the start it announces, default 120
# @param ROTATE_LANE_HOLD_GRACE (optional) - seconds a seat stays untouched after its human hold lapsed, default 120 (0 = none)
# @param ROTATE_LANE_RETRY (optional) - seconds after a failed rotation before the next try, default 900
# @param ROTATE_LANE_REPORT_AGE (optional) - seconds, default 3900
# @param ROTATE_LANE_LOST_WATCH (optional) - seconds a started rotation is watched for a lost lane, default 3600
# @param ROTATE_LANE_ACK_TIMEOUT / ROTATE_LANE_EXIT_WAIT (optional) - seconds, default 600 / 120
# @param ROTATE_LANE_TMUX_TIMEOUT (optional) - seconds each tmux call of RETIRE may take, default 15 (0 = no bound)
# @param ROTATE_LANE_LIMIT_PROOF (optional) - seconds a seat started after a recorded limit dialog must run clean to lift it, default 300
# @param ROTATE_LANE_RUN_PROC (optional) - the proc root the run files are checked against, default /proc
# @param ROTATE_LANE_GATE_MAX_AGE (optional) - seconds a gate may run before the deadline cuts it anyway, default 0 (never: the gate always ends first)
# @param ROTATE_LANE_GATE_RE (optional) - the gate commands the deadline waits for, default do_check_pre_push and git push
# @param ROTATE_LANE_GATE_SLOT_DIR (optional) - the box's gate slot dir, default SPL_GATE_SLOT_DIR, else /var/tmp/csi-spl-gate-slots
# @param ROTATE_LANE_GATE_SLOT_MAX_AGE (optional) - seconds a gate ticket or slot of the lane defers it, default cnf env.prepush.rotate_defer_max_s, else 14400
# @example ./run -a do_spl_lane_rotate
# @example DRY_RUN=0 ./run -a do_spl_lane_rotate
# @example ROTATE_CMD=handoff ID=c-123 ./run -a do_spl_lane_rotate
#------------------------------------------------------------------------------
declare -F spl_rotate_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"
declare -F spl_work_window_seed_line >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
declare -F spl_gate_re >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-gate-re.func.sh"

do_spl_lane_rotate() {
  spl_rotate_conf || return 1
  spl_lane_rotate_conf || return 1
  case "${ROTATE_CMD:-auto}" in
    auto)    spl_lane_rotate_tick ;;
    one)     spl_lane_rotate_one ;;
    ack)     spl_lane_rotate_seat "${ID:-}" || return 3
             spl_rotate_ack_send lane "$ID" ;;
    handoff) spl_lane_rotate_seat "${ID:-}" || return 1
             ROTATE_QUIESCE="not run (preview)" ROTATE_OLD_PID="$(spl_rotate_pids "$ID" | sed -n 1p)" spl_lane_rotate_handoff "$ID" preview - ;;
    *) do_log "FATAL ROTATE_CMD must be auto, one, ack or handoff, got: '${ROTATE_CMD:-}'"; return 1 ;;
  esac
}

# The ROTATE_LANE_* knobs (env > rotate.conf, read by spl_rotate_conf > defaults).
spl_lane_rotate_conf() {
  local k
  : "${ROTATE_LANE:=1}" "${ROTATE_LANE_CAP:=3}" "${ROTATE_LANE_WARN_AGE:=2700}" "${ROTATE_LANE_MAX_AGE:=3600}"
  : "${ROTATE_LANE_SLOT:=300}" "${ROTATE_LANE_RETRY:=900}" "${ROTATE_LANE_REPORT_AGE:=3900}"
  : "${ROTATE_LANE_ACK_TIMEOUT:=600}" "${ROTATE_LANE_EXIT_WAIT:=120}" "${ROTATE_LANE_PROBE_MAX_AGE:=600}" "${ROTATE_LANE_REPORT_GRACE:=900}"
  : "${ROTATE_LANE_TMUX_TIMEOUT:=15}" "${ROTATE_LANE_LIMIT_PROOF:=300}" "${ROTATE_LANE_GATE_MAX_AGE:=0}"
  : "${ROTATE_LANE_WARN_LEAD:=120}" "${ROTATE_LANE_HOLD_GRACE:=120}" "${ROTATE_LANE_LOST_WATCH:=3600}"
  : "${ROTATE_LANE_GATE_SLOT_DIR:=${SPL_GATE_SLOT_DIR:-${SPL_GATE_SLOT_REAL_DIR:-/var/tmp/csi-spl-gate-slots}}}"
  [[ -n "${ROTATE_LANE_GATE_SLOT_MAX_AGE:-}" ]] || ROTATE_LANE_GATE_SLOT_MAX_AGE="$(spl_lane_rotate_slot_cap_cnf)"
  for k in ROTATE_LANE ROTATE_LANE_CAP ROTATE_LANE_WARN_AGE ROTATE_LANE_MAX_AGE ROTATE_LANE_SLOT ROTATE_LANE_RETRY \
           ROTATE_LANE_REPORT_AGE ROTATE_LANE_ACK_TIMEOUT ROTATE_LANE_EXIT_WAIT ROTATE_LANE_PROBE_MAX_AGE ROTATE_LANE_REPORT_GRACE \
           ROTATE_LANE_TMUX_TIMEOUT ROTATE_LANE_LIMIT_PROOF ROTATE_LANE_GATE_MAX_AGE ROTATE_LANE_GATE_SLOT_MAX_AGE \
           ROTATE_LANE_WARN_LEAD ROTATE_LANE_HOLD_GRACE ROTATE_LANE_LOST_WATCH; do
    [[ "${!k}" =~ ^[0-9]+$ ]] || { do_log "FATAL $k must be a whole number, got: '${!k}'"; return 1; }
  done
  (( ROTATE_LANE_CAP > 0 )) || { do_log "FATAL ROTATE_LANE_CAP must be at least 1"; return 1; }
  : "${ROTATE_LANE_BUSY_RE:=git (push|rebase|commit|fetch|pull)|terraform|tf-(plan|apply)|do[_-]provision|do_check_pre_push|run-all-tests|\.tst\.sh|go (test|build)|playwright|pnpm|npm (run|test)|pytest|docker (build|compose)|gh run watch|do_ci_wait_sha|make do-}"
  # a subset of ROTATE_LANE_BUSY_RE: the runs the deadline never cuts (SPL-4820)
  ROTATE_LANE_GATE_RE="$(spl_gate_re)"
  ROTATE_LANE_DIR="$LEASE_DIR/lane-rotate"
  mkdir -p "$ROTATE_LANE_DIR" 2>/dev/null || { do_log "FATAL cannot create $ROTATE_LANE_DIR"; return 1; }
  ROTATE_LANE_LOG="$ROTATE_LANE_DIR/lane-rotate.log"
  if [[ -z "${ROTATE_LANE_LOGIN_CACHE:-}" ]]; then
    declare -F spl_claude_login_state_dir >/dev/null ||
      source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-claude-login.func.sh"
    # no dir known: no cache, the probe command answers (spl_lane_rotate_login_ok)
    ROTATE_LANE_LOGIN_CACHE="$(spl_claude_login_state_dir)/probe" || ROTATE_LANE_LOGIN_CACHE=""
  fi
  return 0
}

# spl_lane_rotate_seat ID: the lib's globals for ID's rotation: its ctx and
# .state in <spool root>/<ID>/lifetime (family lane), its kind (the tick
# passes LANE_ROTATE_KIND; else the identity map; else claude).
spl_lane_rotate_seat() {
  local id="$1" k
  spl_is_agent_id "$id" || { do_log "FATAL ID must be an agent id like c-123, got: '$id'"; return 1; }
  # shellcheck disable=SC2034 # read by spl-rotate-lib.func.sh
  ROTATE_FAMILY=lane ROTATE_STATE_DIR="$SPOOL_ROOT/$id/lifetime"
  mkdir -p "$ROTATE_STATE_DIR" 2>/dev/null || true
  k="${LANE_ROTATE_KIND:-$(jq -r '.kind // empty' "$SPOOL_ROOT/agents/$id.json" 2>/dev/null || true)}"
  ROTATE_KIND="${k:-claude}"
  [[ "$ROTATE_KIND" =~ ^(claude|grok|mistral|agy|qwen)$ ]] || { do_log "FATAL unknown agent kind '$ROTATE_KIND' for $id"; return 1; }
  return 0
}

# ---- the tick ------------------------------------------------------------------

spl_lane_rotate_tick() {
  [[ "$ROTATE" != 0 && "$ROTATE_LANE" != 0 ]] || { echo "lane-rotate: disabled (ROTATE=$ROTATE ROTATE_LANE=$ROTATE_LANE)"; return 0; }
  exec 6>> "$ROTATE_LANE_DIR/tick.lock"
  flock -n 6 || { echo "lane-rotate: another tick holds $ROTATE_LANE_DIR/tick.lock - skipped"; return 0; }
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(spl_rotate_uptime) < ROTATE_BOOT_GRACE )); then
    echo "lane-rotate: boot ($(spl_rotate_uptime)s < ${ROTATE_BOOT_GRACE}s) - skipped"; exec 6>&-; return 0
  fi
  local scan rows id kind pid age pane n
  local -A LR_LIMIT=()
  scan="$(spl_lane_rotate_scan)"
  LR_SCAN="$scan"
  spl_lane_rotate_run_sweep
  spl_lane_rotate_lost_check
  LR_ROLE_ROT="$(spl_lane_rotate_role_inflight)"
  LR_ROLES=" $(spl_lane_rotate_role_ids | tr '\n' ' ') " LR_INFLIGHT=" $(spl_lane_rotate_inflight | tr '\n' ' ') "
  LR_SLOTS=$(( ROTATE_LANE_CAP - $(wc -w <<<"$LR_INFLIGHT") )) LR_K=0 LR_STARTED=0 LR_STARTED_IDS=" " LR_DEFER=0 LR_LOGIN="" LR_LOGIN_HELD=""
  # one row per id, the oldest first: "<id> <kind> <pid> <age> <pane> <processes>"
  rows="$(awk '{n[$1]++; if (!($1 in r)) r[$1] = $0} END {for (i in r) print r[i], n[i]}' <<<"$scan" | sort -k4,4nr)"
  while read -r id kind pid age pane n; do
    [[ -n "$id" ]] || continue
    spl_lane_rotate_consider "$id" "$kind" "$pid" "$age" "$pane" "$n"
  done <<<"$rows"
  [[ -n "$LR_LOGIN_HELD" ]] && spl_lane_rotate_login_alert
  spl_lane_rotate_age_alert "$scan"
  echo "lane-rotate@$ROTATE_BOX: agents=$(grep -c . <<<"$rows" || true) in-flight=$(wc -w <<<"$LR_INFLIGHT") started=$LR_STARTED deferred=$LR_DEFER$([[ "${DRY_RUN:-1}" == 1 ]] && echo ' (DRY_RUN)')"
  exec 6>&-
  return 0
}

# spl_lane_rotate_consider ID KIND PID AGE PANE N: one agent's decision.
spl_lane_rotate_consider() {
  local id="$1" kind="$2" pid="$3" age="$4" pane="$5" n="$6" why forced=0 at gate slot
  why="$(awk -v i="$id" '$1 == i {print $2; exit}' <<<"$LR_ROLE_ROT")"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "SKIP role seat: the role rotation $why acts on $id"; return 0; }
  [[ "$LR_ROLES" == *" $id "* || "$LR_INFLIGHT" == *" $id "* ]] && return 0
  # a human hold (do_spl_wd_hold): hands off, before any quiesce or kill (SPL-2431)
  why="$(spl_lane_rotate_hold_why "$id")"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "SKIP $why"; return 0; }
  # its work window closed it (spec 166 B10): no rotation until it is restored
  why="$(spl_work_window_lane_why "$id")" && { spl_lane_rotate_say "$id" "SKIP $why"; return 0; }
  if spl_lane_rotate_ctx_open "$id"; then
    spl_lane_rotate_paused "$id" && return 0
    (( LR_SLOTS > 0 )) || { spl_lane_rotate_say "$id" "DEFER resume: cap $ROTATE_LANE_CAP"; return 0; }
    spl_lane_rotate_start "$id" "$kind" "$pid" 0 "resume a rotation left mid-way"; return 0
  fi
  [[ "$age" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ ]] || { spl_lane_rotate_say "$id" "DEFER pid $pid has no age (age='$age' n='$n')"; return 0; }
  (( age >= ROTATE_LANE_WARN_AGE )) || return 0
  spl_lane_rotate_paused "$id" && return 0
  (( n == 1 )) || { spl_lane_rotate_say "$id" "DEFER duplicate: $n live processes carry $id"; return 0; }
  # its vendor on its limit: a new session would only show the limit banner
  # and time out its ack (SPL-3779); no warning, no failure, re-judged each
  # tick. Read once per kind a tick (LR_LIMIT): the verdict is the vendor's,
  # not the lane's, and one read took 54..90 s on a loaded box, so a read per
  # lane held tick.lock for an hour (SPL-4358).
  [[ -n "${LR_LIMIT[$kind]+x}" ]] || LR_LIMIT[$kind]="$(spl_lane_rotate_limit "$id" "$kind")"
  why="${LR_LIMIT[$kind]}"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "SKIP $id: $why"; return 0; }
  spl_lane_rotate_warn "$id" "$pid" "$age"
  why="$(spl_lane_rotate_recent "$id")"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "DEFER $why"; return 0; }
  spl_lane_rotate_accepted "$id" && { spl_lane_rotate_say "$id" "SKIP accepted: its task is done, the orchestrator closes it"; return 0; }
  # the stagger: the k-th oldest must start by MAX - (k/CAP + 1) * SLOT
  at=$(( ROTATE_LANE_MAX_AGE - (LR_K / ROTATE_LANE_CAP + 1) * ROTATE_LANE_SLOT )); LR_K=$((LR_K + 1))
  why="$(spl_lane_rotate_warn_wait "$id" "$pid")"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "DEFER $why"; return 0; }
  (( LR_SLOTS > 0 )) || { spl_lane_rotate_say "$id" "DEFER cap: $ROTATE_LANE_CAP rotating"; return 0; }
  [[ -n "$pane" && "$pane" != - ]] || { spl_lane_rotate_say "$id" "DEFER pid $pid is in no tmux pane"; return 0; }
  why="$(spl_rotate_stalled "$pane")"
  [[ -z "$why" ]] || { spl_lane_rotate_say "$id" "DEFER stalled: pane shows '$why' (the login self-heal acts)"; return 0; }
  slot="$(spl_lane_rotate_gate_slot "$id")"
  [[ -z "$slot" || "$slot" == past\ * ]] || { spl_lane_rotate_say "$id" "DEFER gate: $slot"; return 0; }
  why="$(spl_lane_rotate_busy "$pid" "$pane" "$(spl_lane_rotate_workdir "$id" "$pid")")"
  if [[ -n "$why" ]]; then
    (( age >= at )) || { spl_lane_rotate_say "$id" "DEFER not quiet: $why (rotated anyway from $((at / 60)) min)"; return 0; }
    gate="$(spl_lane_rotate_gate "$pid")"
    [[ -z "$gate" || "$gate" == past\ * ]] || { spl_lane_rotate_say "$id" "DEFER gate: $gate"; return 0; }
    # a hung gate is what the handoff names, not an older busy match (R7 N3)
    [[ -z "$gate" ]] || why="${gate#past }"
    forced=1
  fi
  [[ -z "$slot" ]] || { forced=1 why="${slot#past }"; }
  if [[ "$kind" == claude ]] && ! spl_lane_rotate_login_ok; then
    LR_LOGIN_HELD+=" $id"; spl_lane_rotate_say "$id" "DEFER login: the claude probe says $LR_LOGIN"; return 0
  fi
  spl_lane_rotate_start "$id" "$kind" "$pid" "$forced" "$why"
}

# spl_lane_rotate_paused ID: 0 (one SKIP line) when ID's brief binds it to a
# paused discussion: no successor, the lane ends onhold (spec 179 5.2 row 6,
# do_spl_paused_seats_free). Read only for a lane the tick would rotate (one
# hub read each), never for every young lane.
spl_lane_rotate_paused() {
  local why
  why="$(spl_paused_lane_why "$1")" || return 1
  spl_lane_rotate_say "$1" "SKIP $1: $why"
}

# spl_lane_rotate_limit ID KIND: "<kind> is on its limit until <UTC>
# (<evidence>)" when KIND is on its usage limit here, nothing otherwise
# (SPL-3779: a box on 2026-10-27, agy lanes spawned on "Individual quota reached",
# FAIL ACK after 600 s, again every ROTATE_LANE_RETRY). The readers the role
# rotations and the spawn placer use, no new verdict source: claude
# spl_rotate_claude_out (its limit line only), grok spl_rotate_grok_out, agy
# spl_spawn_place_agy_out (any a- seat's verdict or quota banner), mistral and
# qwen lane-mix's _spl_lane_mix_limit. The reset is agy's own when it prints
# one, else the verdict's time plus that reader's window. No reader says so:
# the limit dialog a SPAWN of this box stopped on (spl_rotate_limit_recorded).
spl_lane_rotate_limit() {
  local kind="$2" out fresh="${LANE_MIX_LIMIT_FRESH:-21600}" at=""
  case "$kind" in
    claude) out="$(spl_rotate_claude_out)" fresh="${ROTATE_CLAUDE_LIMIT_FRESH:-21600}" ;;
    grok) out="$(spl_rotate_grok_out)" fresh="${ROTATE_GROK_LIMIT_FRESH:-604800}" ;;
    agy)
      declare -F spl_spawn_place_agy_out >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
      out="$(spl_spawn_place_agy_out)"
      if [[ "$out" =~ ^agy\ is\ out\ of\ quota\ until\ ([^ ]+)\ \((.*)\)$ ]]; then
        echo "agy is on its limit until ${BASH_REMATCH[1]} (${BASH_REMATCH[2]})"
        return 0
      fi
      out="" ;;
    mistral|qwen)
      declare -F _spl_lane_mix_limit >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-mix.func.sh"
      out="$(_spl_lane_mix_limit "$kind" "$SPOOL_ROOT" "${LANE_MIX_REGISTRY:-$SPOOL_ROOT/registry.tsv}")"
      [[ -n "$out" ]] && at=$(( ${out%%$'\t'*} + fresh )) out="${out#*$'\t'}" ;;
    *) return 0 ;;
  esac
  if [[ -z "$at" && "$out" =~ ^[^\ ]+\ S2\ kind=limit\ ([0-9]+)m\ ago ]]; then
    at=$(( $(date +%s) - BASH_REMATCH[1] * 60 + fresh ))
  fi
  if [[ -n "$at" ]]; then
    echo "$kind is on its limit until $(date -u -d "@$at" +%FT%TZ) ($out)"
    return 0
  fi
  spl_rotate_limit_recorded "$kind" "$fresh"
  return 0
}

# The record (spl_rotate_limit_record) and its reader (spl_rotate_limit_recorded)
# live in spl-rotate-lib.func.sh: the dispatch rotation reads the same file
# (SPL-7073). Its lane-only lift is below.

# spl_lane_rotate_limit_lifted KIND AT: 0 when a live KIND seat of this tick's
# scan started after AT and its newest verdict, written at least
# ROTATE_LANE_LIMIT_PROOF after its start, holds no limit. A session older than
# the record proves nothing: it was running while the dialog stopped a new one.
spl_lane_rotate_limit_lifted() {
  local kind="$1" at="$2" wd="${LANE_MIX_WD_DIR:-$SPOOL_ROOT/dispatch/wd}" now id k age start t f best bestf
  now="$(date +%s)"
  while read -r id k _ age _; do
    [[ "$k" == "$kind" && "$age" =~ ^[0-9]+$ ]] || continue
    start=$(( now - age ))
    (( start > at )) || continue
    best=-1 bestf=""
    while read -r t f; do
      (( t > best )) && best="$t" bestf="$f"
    done < <(stat -c '%Y %n' -- "$wd"/ctx*/"$id"/out.s2 2>/dev/null || true)
    (( best >= start + ROTATE_LANE_LIMIT_PROOF )) || continue
    grep -qE '^HIT S2 kind=limit( |$)' "$bestf" 2>/dev/null || return 0
  done <<<"${LR_SCAN:-}"
  return 1
}

# spl_lane_rotate_say ID LINE: LINE to stdout and lane-rotate.log when it
# differs from ID's last one (digits aside), so a tick a minute logs changes.
# why.<id>: line 1 the digit-free dedupe key, line 2 the line as said (the
# age report prints line 2; SPL-3792: it printed the key, digits lost).
spl_lane_rotate_say() {
  local f="$ROTATE_LANE_DIR/why.$1" key last=""
  [[ "$2" == DEFER* ]] && LR_DEFER=$((LR_DEFER + 1))
  key="$(tr -d '0-9' <<<"$2")"
  [[ -r "$f" ]] && { read -r last < "$f" || true; } 2>/dev/null
  [[ "$key" == "$last" ]] || echo "$(date -u +%FT%TZ) $1 $2"
  [[ "${DRY_RUN:-1}" == 1 ]] && return 0
  printf '%s\n%s\n' "$key" "$2" > "$f" 2>/dev/null || true
  [[ "$key" == "$last" ]] || echo "$(date -u +%FT%TZ) $1 $2" >> "$ROTATE_LANE_LOG"
  return 0
}

# spl_lane_rotate_scan: "<id> <kind> <pid> <age-s> <pane|->" for every agent
# CLI process on this box whose environment carries SPOOL_AGENT_ID. A pid that
# exits mid-scan has no age (spl_rotate_age prints nothing): it gets no row, as
# an empty field would shift the row's later fields into age (SPL-5848).
spl_lane_rotate_scan() {
  local root="${LEASE_PROC_ROOT:-/proc}" d pid comm k id age
  local -A kind=() idof=()
  local -a hop=()
  for d in "$root"/[0-9]*; do
    pid="${d##*/}"; comm=""; { read -r comm < "$d/comm"; } 2>/dev/null || true
    case "$comm" in claude|grok|agy|qwen|vibe|"Vibe CLI"|node|nodejs|bun|deno|python|python[0-9]*) ;; *) continue ;; esac
    for k in claude grok mistral agy qwen; do
      ROTATE_KIND="$k" spl_rotate_cli "$d" "$comm" && { kind[$pid]="$k"; break; }
    done
    [[ -n "${kind[$pid]:-}" ]] || continue
    if [[ -r "$d/environ" ]]; then
      id="$(tr '\0' '\n' 2>/dev/null < "$d/environ" | sed -n 's/^SPOOL_AGENT_ID=//p' | sed -n 1p)"
      [[ -n "$id" ]] && idof[$pid]="$id"
    else hop+=("$pid"); fi
  done
  if (( ${#hop[@]} )) && declare -F spool_proc_env_get >/dev/null; then
    while read -r pid id; do [[ -n "$id" ]] && idof[$pid]="$id"; done < <(spool_proc_env_get "$root" SPOOL_AGENT_ID "${hop[@]}")
  fi
  for pid in "${!idof[@]}"; do
    spl_is_agent_id "${idof[$pid]}" || continue
    age="$(spl_rotate_age "$pid")"
    [[ -n "$age" ]] || continue
    echo "${idof[$pid]} ${kind[$pid]} $pid $age $(spl_rotate_pane_of_pid "$pid" | grep . || echo -)"
  done
  return 0
}

# The role seats (lease.conf LEASE_ORCH, LEASE_MASTER, LEASE_FAILOVER): spec
# 060's own rotations (do_spl_orch_rotate, do_spl_dispatch_rotate) own them,
# holder or standby, so this rotation never touches them (c-001, 2026-10-11:
# two rotations must not race on one seat). Each also as its live seat
# (spl_fleet_seat_id), the orch and dispatch lease holders on this box, and
# every id a role rotation in flight acts on (spl_lane_rotate_role_inflight).
spl_lane_rotate_role_ids() {
  local k f h
  for k in LEASE_ORCH LEASE_MASTER LEASE_FAILOVER; do
    [[ -n "${!k:-}" ]] && printf '%s\n' "${!k}" "$(spl_fleet_seat_id "${!k}")"
  done
  for f in "$LEASE_FILE" "$LEASE_FILE.orch"; do
    h=""; [[ -s "$f" ]] && read -r h _ < "$f"
    [[ "$h" == *@"$ROTATE_BOX" ]] && echo "${h%@*}"
  done
  spl_lane_rotate_role_inflight | cut -d' ' -f1
  return 0
}

# spl_lane_rotate_role_inflight: "<id> <rid>" per id a role rotation of this
# box acts on now: its ctx (orch, dispatch, role failover) not final and
# saved within ROTATE_HOLD_MAX; the ids are its seat (the handoff file's
# name) and both ends of its seat switch. SPL-4501: the master rotation
# 20261031T1115Z-master flipped lease.conf LEASE_MASTER g-002 -> c-002 at
# 11:16:00Z; the tick at 11:16:15Z read g-002, still running, as a lane and
# started a second rotation on it; both failed their ack and rolled back.
spl_lane_rotate_role_inflight() {
  local f ph rid hf id now
  now="$(date +%s)"
  for f in "$LEASE_DIR"/rotate.orch.ctx "$LEASE_DIR"/rotate.dispatch.ctx "$LEASE_DIR"/role-failover/rotate.failover-*.ctx; do
    [[ -s "$f" ]] || continue
    (( now - $(stat -c %Y "$f" 2>/dev/null || echo 0) <= ${ROTATE_HOLD_MAX:-1800} )) || continue
    ph="$(sed -n 's/^ROTATE_PHASE=//p' "$f")"
    [[ -n "$ph" && ! "$ph" =~ ^(DONE|FAIL|ABORT|ALERT)$ ]] || continue
    rid="$(sed -n 's/^ROTATE_RID=//p' "$f")" hf="$(sed -n 's/^ROTATE_HANDOFF=//p' "$f")"
    hf="${hf##*/}" hf="${hf%.md}"
    for id in "${hf#"$rid"-}" $(sed -n 's/^ROTATE_SWITCH_\(FROM\|TO\)=//p' "$f"); do
      spl_is_agent_id "$id" && echo "$id ${rid:--}"
    done
  done
  return 0
}

# The orch lease holder to tell, "<id>@<box>" (bare id when it is on this
# box): a bare id on a standby box reaches the standby seat, which acts on nothing.
spl_lane_rotate_holder_to() {
  local h=""
  [[ -s "$LEASE_FILE.orch" ]] && read -r h _ < "$LEASE_FILE.orch"
  spl_is_agent_id "${h%@*}" || { echo orchestrator; return 0; }
  [[ "${h#*@}" == "$ROTATE_BOX" ]] && h="${h%@*}"
  echo "$h"
}

# 0 when run file $1 names its worker, alive: "<pid> <start time>" as
# spl_lane_rotate_run_record wrote them. A pid alone proves nothing: a pid is
# reused, and three run files of retired lanes on chrome and npm pids held
# every slot of a box (SPL-5076). A process's start time survives its exec.
spl_lane_rotate_run_live() {
  local p="" s="" root="${ROTATE_LANE_RUN_PROC:-/proc}"
  [[ -s "$1" ]] || return 1
  read -r p s _ < "$1" || true
  [[ "$p" =~ ^[0-9]+$ && "$s" =~ ^[0-9]+$ && -r "$root/$p/stat" ]] || return 1
  [[ "$(LEASE_PROC_ROOT="$root" spl_rotate_start "$p")" == "$s" ]]
}

# spl_lane_rotate_run_record ID PID: the run file of ID's worker, replaced in
# one step so the tick never reads half of it. Nothing when PID is gone.
spl_lane_rotate_run_record() {
  local s tmp="$ROTATE_LANE_DIR/.run.$1.$2" root="${ROTATE_LANE_RUN_PROC:-/proc}"
  s="$(LEASE_PROC_ROOT="$root" spl_rotate_start "$2")"
  [[ -n "$s" ]] || return 0
  { echo "$2 $s" > "$tmp" && mv -f "$tmp" "$ROTATE_LANE_DIR/run.$1"; } 2>/dev/null || true
}

# spl_lane_rotate_run_mine ID: this worker records itself and drops the file
# on exit, ahead of the EXIT trap ./run set (it waits for the log tees).
spl_lane_rotate_run_mine() {
  local prev me="$BASHPID"
  spl_lane_rotate_run_record "$1" "$me"
  prev="$(trap -p EXIT)"; prev="${prev#"trap -- '"}"; prev="${prev%"' EXIT"}"
  # shellcheck disable=SC2064 # the id and the pid are this worker's, now
  trap "spl_lane_rotate_run_drop '$1' '$me'; $prev" EXIT
}

# spl_lane_rotate_run_drop ID PID: remove ID's run file while it still names PID.
spl_lane_rotate_run_drop() {
  local f="$ROTATE_LANE_DIR/run.$1" p=""
  read -r p _ < "$f" 2>/dev/null || true
  [[ "$p" != "$2" ]] || rm -f "$f" 2>/dev/null || true
}

# The ids whose worker runs now: an exact run.<agent id> name (run.<id>.stale-*
# is no run file), spl_lane_rotate_run_live.
spl_lane_rotate_inflight() {
  local f id
  for f in "$ROTATE_LANE_DIR"/run.*; do
    id="${f##*/run.}"
    spl_is_agent_id "$id" || continue
    if spl_lane_rotate_run_live "$f"; then echo "$id"; fi
  done
  return 0
}

# Remove the run files whose worker is gone (a killed worker never drops its
# own); any other name under run.* is left alone. Not on a dry run.
spl_lane_rotate_run_sweep() {
  local f id n=0
  [[ "${DRY_RUN:-1}" != 1 ]] || return 0
  for f in "$ROTATE_LANE_DIR"/run.*; do
    id="${f##*/run.}"
    [[ -e "$f" ]] && spl_is_agent_id "$id" || continue
    if ! spl_lane_rotate_run_live "$f"; then rm -f "$f" 2>/dev/null || true; n=$((n + 1)); fi
  done
  (( n == 0 )) || echo "lane-rotate: swept $n stale run file(s)"
  return 0
}

# 0 when ID's last rotation was left mid-way (its ctx not final).
spl_lane_rotate_ctx_open() {
  local ph=""
  ph="$(sed -n 's/^ROTATE_PHASE=//p' "$SPOOL_ROOT/$1/lifetime/rotate.lane.ctx" 2>/dev/null || true)"
  [[ -n "$ph" && ! "$ph" =~ ^(DONE|FAIL|ABORT)$ ]]
}

# Why ID may not be rotated again yet: rotated (DONE) < MAX_AGE ago, or
# failed < RETRY ago (<id>/lifetime/rotate.lane.last "<epoch> <rid> <result>").
spl_lane_rotate_recent() {
  local t="" rid="" res="" d
  [[ -s "$SPOOL_ROOT/$1/lifetime/rotate.lane.last" ]] && read -r t rid res < "$SPOOL_ROOT/$1/lifetime/rotate.lane.last"
  [[ "$t" =~ ^[0-9]+$ ]] || return 0
  d=$(( $(date +%s) - t ))
  if [[ "$res" == DONE ]] && (( d < ROTATE_LANE_MAX_AGE )); then echo "rotated $((d / 60)) min ago ($rid): never twice in an hour"
  elif [[ "$res" != DONE ]] && (( d < ROTATE_LANE_RETRY )); then echo "rotation $rid failed $((d / 60)) min ago: next try after $((ROTATE_LANE_RETRY / 60)) min"; fi
  return 0
}

# spl_seat_standing ID: the marker that makes ID a standing seat, printed,
# else rc 1. The one rule (SPL-5577) of the lane rotation, the GC
# (spl_gc_standing, which prints the marker) and the watchdog
# (spl_wd_standing_seat, its S1 and fence):
#   lifetime/standing (SPL-2004);
#   the brief's title marking the seat itself standing ("(standing seat, ..."
#     or "# Brief: the standing ... seat"), "You are a STANDING seat", a
#     "- STANDING seat:" item or "Standing seat: stay up" opening a line or a
#     sentence (a brief that quotes it about another seat is no marker; a
#     title that only names a standing seat is a lane);
#   the brief's own heading opens "# Seat brief" (SPL-5326; a restart seed
#     nested over the brief is read at its innermost section A, as
#     spl_ars_brief_unnest cuts it).
# One box 2026-11-15: c-614 and c-981, standing by the brief only, logged
# "SKIP accepted" on a per-item ACCEPTED and were never rotated again.
spl_seat_standing() {
  local b="$SPOOL_ROOT/$1/lifetime/brief.md" q
  [[ -f "$SPOOL_ROOT/$1/lifetime/standing" ]] && { echo "lifetime/standing"; return 0; }
  [[ -f "$b" ]] || return 1
  if q="$(grep -m1 -iE '^# .*\(standing seat\b|^# (seat )?brief:.*\bstanding\b[^.]*\bseat\b' "$b" 2>/dev/null)" ||
    q="$(grep -m1 -oiE 'you are a standing seat[^.]*|^[-*] +standing seat:[^.]*|(^|[.;] +)standing seat: *stay up[^.]*' "$b" 2>/dev/null)"; then
    q="$(sed -E 's/^[.;] +//' <<<"$q")"
  else
    q="$(awk 'FNR == 1 && /^# Brief: you are / { nest = 1; next }
      nest && /^## A\. Your brief/ { h = ""; next }
      /^# / && h == "" { h = $0 } END { if (tolower(h) ~ /^# +seat brief([^[:alnum:]]|$)/) print h }' "$b" 2>/dev/null)"
    [[ -n "$q" ]] || return 1
  fi
  printf '%s\n' "${q:0:160}"
}

# 0 when ID is a standing seat (spl_seat_standing); the watchdog's S1 reads
# it too (SPL-3737).
spl_lane_standing() { spl_seat_standing "$1" >/dev/null; }

# 0 when ID's inbox or archive holds an ACCEPTED newer than any REJECT / SEND-BACK,
# unless ID is a standing seat (spl_lane_standing): a per-item ACCEPTED never
# ends a standing seat.
spl_lane_rotate_accepted() {
  local a r
  # Standing seat: rotate even if ACCEPTED exists
  spl_lane_standing "$1" && return 1
  a="$(grep -lsE '"body" *: *"ACCEPTED' "$SPOOL_ROOT/$1"/inbox/*.json "$SPOOL_ROOT/$1"/archive/*.json 2>/dev/null | xargs -r ls -t 2>/dev/null | sed -n 1p || true)"
  [[ -n "$a" ]] || return 1
  r="$(grep -lsE '"body" *: *"(REJECT|SEND-BACK|SENDBACK)' "$SPOOL_ROOT/$1"/inbox/*.json "$SPOOL_ROOT/$1"/archive/*.json 2>/dev/null | xargs -r ls -t 2>/dev/null | sed -n 1p || true)"
  [[ -z "$r" || "$a" -nt "$r" ]]
}

# spl_lane_rotate_hold_why ID: why a human hold keeps ID untouched, nothing
# when none does: a hold in force (spl_rotate_human_hold), or one that ended
# less than ROTATE_LANE_HOLD_GRACE ago, so its owner can still renew it
# (SPL-8038: a hold lapsed at 11:06:54Z, START at 11:07:36Z, the renewal came
# at 11:08:00Z and the session with the human's browser login was closed).
spl_lane_rotate_hold_why() {
  local now grace="${ROTATE_LANE_HOLD_GRACE:-120}" why
  now="$(date +%s)"
  why="$(spl_rotate_human_hold "$1" "$now")"
  [[ -n "$why" ]] || [[ -z "$(spl_rotate_human_hold "$1" "$((now - grace))")" ]] ||
    why="human hold lapsed less than ${grace}s ago"
  [[ -z "$why" ]] || echo "$why"
  return 0
}

# The warning, once per session: a note + the pane poke. rotate.lane.warned is
# "<pid> <epoch>", the start it announces, which spl_lane_rotate_warn_wait
# keeps; a file without an epoch (before SPL-8038) is warned again. Nothing is
# announced when it cannot be recorded.
spl_lane_rotate_warn() {
  local id="$1" pid="$2" age="$3" f="$SPOOL_ROOT/$1/lifetime/rotate.lane.warned" p="" t="" at
  { read -r p t < "$f"; } 2>/dev/null || true
  [[ "$p" == "$pid" && "$t" =~ ^[0-9]+$ ]] && return 0
  t=$(( $(date +%s) + ${ROTATE_LANE_WARN_LEAD:-120} ))
  at="$(date -u -d "@$t" +%H:%MZ)"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_lane_rotate_say "$id" "PLAN warn: rotation at $at"; return 0; fi
  mkdir -p "${f%/*}" 2>/dev/null || true
  { echo "$pid $t" > "$f"; } 2>/dev/null || { spl_lane_rotate_say "$id" "no warning: cannot write $f"; return 0; }
  SPOOL_ROOT="$SPOOL_ROOT" bash "$ROTATE_SEND" --from "${LEASE_ORCH:-$id}" --to "$id" --kind note --task "lane-rotate-$id" --no-ask \
    --body "rotation at $at UTC: push what is green, write your state (in your worktree and commits; do not reply to this note). It never starts earlier; from then on it comes at your first quiet point." >/dev/null 2>&1 7>&- 8>&- 9>&- || true
  echo "$(date -u +%FT%TZ) $id WARN rotation at $at UTC (pid $pid, $((age / 60)) min)" | tee -a "$ROTATE_LANE_LOG"
}

# spl_lane_rotate_warn_wait ID PID: why ID may not start yet, nothing once the
# start its warning announced has come (or PID was never warned).
spl_lane_rotate_warn_wait() {
  local p="" t=""
  { read -r p t < "$SPOOL_ROOT/$1/lifetime/rotate.lane.warned"; } 2>/dev/null || true
  [[ "$p" == "$2" && "$t" =~ ^[0-9]+$ ]] || return 0
  (( $(date +%s) >= t )) || echo "warned: no start before $(date -u -d "@$t" +%H:%M:%SZ)"
  return 0
}

# spl_lane_rotate_busy PID PANE WORKDIR: why the agent is not at a quiet
# point; nothing when it is (no test/push/apply under it, no unpushed
# commit, an idle pane).
spl_lane_rotate_busy() {
  local c n
  c="$(spl_lane_rotate_busy_child "$1")"
  [[ -z "$c" ]] || { echo "running '$c'"; return 0; }
  n="$(spl_lane_rotate_unpushed "$3")"
  [[ "$n" =~ ^[1-9] ]] && { echo "$n unpushed commit(s) in $3"; return 0; }
  spl_rotate_idle "$2" || echo "mid turn (the pane is not idle)"
  return 0
}

# spl_lane_rotate_gate PID: why the deadline waits, nothing when it does not.
# A pre-push or push gate (ROTATE_LANE_GATE_RE) under PID is never cut: the
# lane is rotated on the first tick after it ends. c-850 lost two
# PRE_PUSH_TIER=full runs on 2026-11-04, ~60 min in with 0 FAIL, to the
# deadline (SPL-4820); the 2 h cap that fix kept then cut c-049's full gate on
# 2026-12-09 at 120 min (SPL-7618; the issue records it ~1 min before its
# verdict, the SPL-7644 panels 30 gate kills in 14 days): a gate's wall grows
# with the box's load, so no fixed cap fits. The youngest match decides, so an old hung push never hides a live
# gate (R7 N2). ROTATE_LANE_GATE_MAX_AGE > 0 brings a cap back (an operator's
# choice in rotate.conf): past it this prints "past running '<cmd>' (...)" and
# the lane is rotated. A gate that hangs for good keeps its lane, and
# do_spl_agent_age_check reports the session past ROTATE_LANE_REPORT_AGE.
spl_lane_rotate_gate() {
  local l m a best="" ba=-1
  while IFS= read -r l; do
    [[ -n "$l" ]] || continue; m="${l#* }"
    a="$(spl_rotate_age "${l%% *}")"; a="${a:-0}"
    (( ba < 0 || a < ba )) && { ba="$a"; best="$m"; }
  done < <(spl_lane_rotate_child_match "$1" "$ROTATE_LANE_GATE_RE" all)
  [[ -n "$best" ]] || return 0
  if (( ROTATE_LANE_GATE_MAX_AGE > 0 )); then
    (( ba < ROTATE_LANE_GATE_MAX_AGE )) ||
      { echo "past running '$best' (gate past ROTATE_LANE_GATE_MAX_AGE, $((ba / 60)) min)"; return 0; }
    echo "running '$best' for $((ba / 60)) min (never cut: rotated when it ends, or at $((ROTATE_LANE_GATE_MAX_AGE / 60)) min of it)"
    return 0
  fi
  echo "running '$best' for $((ba / 60)) min (never cut: rotated when it ends)"
}

# spl_lane_rotate_slot_cap_cnf: cnf env.prepush.rotate_defer_max_s (the cnf:
# SPL_CNF, else <app>/<org-app>-cnf/<org-app>/all.env.yaml), else 14400.
spl_lane_rotate_slot_cap_cnf() {
  local cnf="${SPL_CNF:-}" oa v=""
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    oa="${BASH_REMATCH[1]}" cnf="$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml"
  fi
  [[ -r "$cnf" ]] && command -v yq >/dev/null && v="$(yq '.env.prepush.rotate_defer_max_s // ""' "$cnf" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ ]] || v=14400
  echo "$v"
}

# spl_lane_rotate_slot_rows ID: "<file> <pid> <start> <label>" for every gate
# ticket (q-*: pid start agent label) and slot holder (slot-*.who: pid start
# user agent since label) in ROTATE_LANE_GATE_SLOT_DIR naming ID, whose pid
# still runs with that start time (gate-slot.func.sh's own liveness test).
# A gate run via 'sudo -u <user>' has no SPOOL_AGENT_ID: its agent field is '-'
# and the id is only the label's last word, the worktree's basename
# ("pre-push api c-583", check-pre-push.func.sh), before the " [land turn]" a
# land gate's label ends with (gate-slot.func.sh, SPL-9328). Both match exactly.
spl_lane_rotate_slot_rows() {
  local f pid st a b c rest who
  for f in "$ROTATE_LANE_GATE_SLOT_DIR"/q-[0-9]* "$ROTATE_LANE_GATE_SLOT_DIR"/slot-*.who; do
    [[ -f "$f" ]] || continue
    read -r pid st a b c rest < "$f" 2>/dev/null || true
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || continue
    if [[ "${f##*/}" == q-* ]]; then who="$a" rest="$b${c:+ $c}${rest:+ $rest}"; else who="$b"; fi
    [[ "$who" == "-" ]] && who="${rest% \[land turn\]}" who="${who##* }"
    [[ "$who" == "$1" ]] || continue
    [[ -n "$st" && "$(spl_rotate_start "$pid")" == "$st" ]] || continue
    echo "$f $pid $st $rest"
  done
  return 0
}

# spl_lane_rotate_gate_slot ID: why ID's gate ticket or slot defers it,
# nothing when it owns none (SPL-7829). The process tree misses a gate run
# that was backgrounded out of it (c-068's full gate, just started and
# waiting for a slot, was cut at its deadline, 2026-12-13 00:17Z, rc 143),
# the slot dir does not. The youngest live run decides; past
# ROTATE_LANE_GATE_SLOT_MAX_AGE (cnf env.prepush.rotate_defer_max_s: the
# slot wait 3600 s plus a full run budget 10800 s) this prints "past ..."
# and the lane is rotated, so a stuck run cannot hold it for ever.
spl_lane_rotate_gate_slot() {
  local f pid st label a best="" ba=-1 cap="$ROTATE_LANE_GATE_SLOT_MAX_AGE"
  while read -r f pid st label; do
    [[ -n "$f" ]] || continue
    a="$(spl_rotate_age "$pid")"; a="${a:-0}"
    (( ba < 0 || a < ba )) || continue
    ba="$a"
    if [[ "${f##*/}" == q-* ]]; then best="waits for a gate slot (ticket ${f##*/}, pid $pid, $((a / 60)) min, $label)"
    else f="${f##*/}"; best="holds gate ${f%.who} (pid $pid, $((a / 60)) min, $label)"; fi
  done < <(spl_lane_rotate_slot_rows "$1")
  [[ -n "$best" ]] || return 0
  (( ba < cap )) || { echo "past $best past the cap rotate_defer_max_s ($((cap / 60)) min)"; return 0; }
  echo "$best (never cut: rotated when it ends, or at $((cap / 60)) min of it)"
}

# spl_lane_rotate_tree PID: PID and every descendant of it, one per line.
spl_lane_rotate_tree() {
  local root="${LEASE_PROC_ROOT:-/proc}"
  find "$root" -maxdepth 2 -path "$root/[0-9]*/stat" -print0 2>/dev/null |
    { xargs -0 -r cat 2>/dev/null || true; } |
    awk -v top="$1" '/^[0-9]+ \(/ {p = $1; sub(/^.*\) /, ""); par[p] = $2}
      END {q[1] = top; n = 1; for (i = 1; i <= n; i++) {print q[i]; for (c in par) if (par[c] == q[i]) q[++n] = c}}'
}

# spl_lane_rotate_under PID TOP: 0 when TOP is PID or one of its ancestors.
spl_lane_rotate_under() {
  local p="$1" k pp hops=0 root="${LEASE_PROC_ROOT:-/proc}"
  [[ "$2" =~ ^[0-9]+$ ]] || return 1
  while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 && hops++ < 64 )); do
    [[ "$p" == "$2" ]] && return 0
    read -r k < "$root/$p/stat" 2>/dev/null || return 1
    k="${k##*) }"; read -r _ pp _ <<<"$k"; p="$pp"
  done
  return 1
}

# spl_lane_rotate_gate_stop ID: at RETIRE, every live gate run that holds a
# ticket or slot naming ID and is not under the new session is the old
# session's: TERM to it and its descendants (KILL after ROTATE_TERM_WAIT),
# its ticket removed; a slot whose holder is gone is reclaimed by the next
# waiter (gate-slot.func.sh). c-336's orc suite ran on as an orphan (ppid 1)
# beside the new session's suite after its rotation (2026-12-12 20:53Z,
# SPL-7829). A line naming another id is never read.
spl_lane_rotate_gate_stop() {
  local f pid st label p t0 kill="${ROTATE_KILL:-sudo -n kill}"
  local -a tree
  while read -r f pid st label; do
    [[ -n "$f" ]] || continue
    spl_lane_rotate_under "$pid" "${ROTATE_NEW_PID:-}" && continue
    mapfile -t tree < <(spl_lane_rotate_tree "$pid")
    spl_rotate_log "$ROTATE_RID" RETIRE WAIT "gate run pid $pid ($label, ${f##*/}) of the old session: stopped (pids ${tree[*]})"
    for p in "${tree[@]}"; do $kill -TERM "$p" 2>/dev/null || true; done
    t0=$SECONDS
    while (( SECONDS - t0 < ${ROTATE_TERM_WAIT:-10} )) && [[ "$(spl_rotate_start "$pid")" == "$st" ]]; do sleep 1; done
    [[ "$(spl_rotate_start "$pid")" == "$st" ]] && for p in "${tree[@]}"; do $kill -KILL "$p" 2>/dev/null || true; done
    [[ "${f##*/}" == q-* ]] && rm -f "$f"
  done < <(spl_lane_rotate_slot_rows "$1")
  return 0
}

# The first descendant of PID whose command line matches ROTATE_LANE_BUSY_RE.
spl_lane_rotate_busy_child() {
  local m
  m="$(spl_lane_rotate_child_match "$1" "$ROTATE_LANE_BUSY_RE")"
  [[ -z "$m" ]] || echo "${m#* }"
  return 0
}

# spl_lane_rotate_child_match PID RE [all]: "<pid> <command line>" of the
# first descendant of PID whose command line matches RE, the line cut to 120;
# with "all", one such line per matching descendant, not searched below it.
# Long-lived MCP server children (ROTATE_LANE_IGNORE_RE: @playwright/mcp,
# mcp-server-playwright, spool-mcp.sh, spool mcp) and their subtrees are
# skipped so an idle lane with a standing MCP server is never reported busy
# (SPL-7068).
spl_lane_rotate_child_match() {
  local root="${LEASE_PROC_ROOT:-/proc}" d p pp cl
  local ign="${ROTATE_LANE_IGNORE_RE-@playwright/mcp|playwright-mcp|mcp-server-playwright|spool-mcp\.sh|(^|[[:space:]/])spool[[:space:]]+mcp(-[a-z-]+)?([[:space:]]|$)}"
  local -A kids=()
  # one cat and one awk over every stat file ("<pid> <ppid>"), not a fork per
  # process. cat skips a stat file whose process exited mid-scan; mawk with the
  # files as arguments dropped the rest of its batch there (SPL-5728)
  while read -r d pp; do
    [[ "$pp" =~ ^[0-9]+$ ]] && kids[$pp]+=" $d"
  done < <(find "$root" -maxdepth 2 -path "$root/[0-9]*/stat" -print0 2>/dev/null |
    { xargs -0 -r cat 2>/dev/null || true; } |
    awk '/^[0-9]+ \(/ {p = $1; sub(/^.*\) /, ""); print p, $2}')
  local -a q=("$1")
  while (( ${#q[@]} )); do
    p="${q[0]}"; q=("${q[@]:1}")
    for d in ${kids[$p]:-}; do
      # NULs and line breaks to spaces: a multi-line command (a heredoc, a bash -c
      # script) stays one rotate.log line (SPL-2841)
      cl="$(tr '\0\n\r' '   ' 2>/dev/null < "$root/$d/cmdline" || true)"
      # skip long-lived MCP server children and their subtrees (SPL-7068)
      if [[ -n "$ign" ]] && grep -qE -- "$ign" <<<"$cl"; then continue; fi
      # with "all", a match's own subtree is not searched: a bash subshell of a
      # gate carries the gate's command line and a younger start (R7 W1 c-162)
      grep -qE -- "$2" <<<"$cl" && { echo "$d $(cut -c1-120 <<<"$cl")"; [[ "${3:-}" == all ]] || return 0; continue; }
      q+=("$d")
    done
  done
  return 0
}

# Commits in WORKDIR that origin/<trunk> does not hold (0 for no git checkout).
spl_lane_rotate_unpushed() {
  local wt="$1" tr
  [[ -n "$wt" && -d "$wt" ]] || { echo 0; return 0; }
  tr="$(git -c safe.directory='*' -C "$wt" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/master)"
  git -c safe.directory='*' -C "$wt" rev-list --count "$tr..HEAD" 2>/dev/null || echo 0
}

# The agent's working dir: the identity map's worktree, else the registry's.
spl_lane_rotate_workdir() {
  local w
  w="$(jq -r '.worktree // empty' "$SPOOL_ROOT/agents/$1.json" 2>/dev/null || true)"
  [[ -n "$w" && -d "$w" ]] && { echo "$w"; return 0; }
  ROTATE_OLD_PID="$2" spl_rotate_workdir "$1" || true
}

# ---- the login probe (do_spl_agent_login_check's) -------------------------------

# 0 while the claude login probe says ok; LR_LOGIN keeps the verdict for the tick.
spl_lane_rotate_login_ok() {
  local at="" line=""
  if [[ -z "$LR_LOGIN" ]]; then
    if [[ -z "${ROTATE_LANE_PROBE_CMD:-}" && -r "$ROTATE_LANE_LOGIN_CACHE" ]]; then
      read -r at line < "$ROTATE_LANE_LOGIN_CACHE" || true
      [[ "$at" =~ ^[0-9]+$ ]] && (( $(date +%s) - at < ROTATE_LANE_PROBE_MAX_AGE )) || line=""
    fi
    [[ -n "$line" ]] || line="$(${ROTATE_LANE_PROBE_CMD:-bash $PROJ_PATH/src/bash/scripts/agent-login-cred.sh probe} 2>/dev/null | sed -n 1p || true)"
    LR_LOGIN="${line:-unknown no probe output}"
  fi
  [[ "${LR_LOGIN%% *}" == ok ]]
}

# One note to the dispatch lease holder per login verdict (deduplicated).
spl_lane_rotate_login_alert() {
  local f="$ROTATE_LANE_DIR/login.alert" v="${LR_LOGIN%% *}" to
  [[ "$(cat "$f" 2>/dev/null || true)" == "$v" ]] && return 0
  to="$(spl_lane_rotate_holder_to)"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then echo "PLAN alert $to: login $v, held:$LR_LOGIN_HELD"; return 0; fi
  echo "$v" > "$f" 2>/dev/null || true
  spl_rotate_note "$to" dispatch-lane-rotate \
    "**lane-rotate@$ROTATE_BOX**: the claude login probe says '$LR_LOGIN': no claude rotation starts until it is ok (held:$LR_LOGIN_HELD). The login self-heal (do_spl_agent_login_check) repairs it."
  echo "$(date -u +%FT%TZ) ALERT login $v to $to (held:$LR_LOGIN_HELD)" | tee -a "$ROTATE_LANE_LOG"
}

# ---- the age report (do_spl_agent_age_check) -----------------------------------

# Sessions older than ROTATE_LANE_REPORT_AGE in a scan, "<id>@<box> <kind> pid <pid> <min> min".
spl_lane_rotate_old() {
  awk -v max="$ROTATE_LANE_REPORT_AGE" -v box="$ROTATE_BOX" '$4 > max {printf "%s@%s %s pid %s %d min\n", $1, box, $2, $3, $4 / 60}' <<<"$1" | sort
}

# The incidents: sessions over ROTATE_LANE_REPORT_AGE that this cron could
# not rotate (no worker on them, none started, a role seat aside) for over
# ROTATE_LANE_REPORT_GRACE. ONE note per session (id + pid) to the orch lease
# holder; a normal tick sends nothing (c-002 msg bb8fe212: one a minute).
spl_lane_rotate_age_alert() {
  local old f="$ROTATE_LANE_DIR/age.reported" now id pid first new="" to line
  now="$(date +%s)"
  old="$(spl_lane_rotate_old "$1")"
  while read -r id _ _ pid _; do
    [[ -n "$id" ]] || continue
    id="${id%@*}"
    [[ "$LR_ROLES" == *" $id "* || "$LR_INFLIGHT" == *" $id "* || "$LR_STARTED_IDS" == *" $id "* ]] && continue
    first="$(sed -n "s/^over $id $pid //p" "$f" 2>/dev/null | sed -n 1p)"
    if [[ -z "$first" ]]; then [[ "${DRY_RUN:-1}" == 1 ]] || echo "over $id $pid $now" >> "$f"; continue; fi
    (( now - first >= ROTATE_LANE_REPORT_GRACE )) || continue
    grep -qx "told $id $pid" "$f" 2>/dev/null && continue
    line="$(grep "^$id@" <<<"$old" | sed -n 1p)"
    new+="${new:+; }$line ($(spl_lane_rotate_why_last "$id"))"
    [[ "${DRY_RUN:-1}" == 1 ]] || echo "told $id $pid" >> "$f"
  done <<<"$old"
  [[ -n "$new" ]] || return 0
  to="$(spl_lane_rotate_holder_to)"
  [[ "${DRY_RUN:-1}" == 1 ]] && { echo "PLAN age report to $to: $new"; return 0; }
  spl_rotate_note "$to" dispatch-lane-rotate \
    "**agent-age@$ROTATE_BOX**: not rotated, older than $((ROTATE_LANE_REPORT_AGE / 60)) min: $new. Log: $ROTATE_LANE_LOG"
  echo "$(date -u +%FT%TZ) ALERT age to $to: $new" | tee -a "$ROTATE_LANE_LOG"
}

# ---- a lane lost after its rotation (SPL-7970) --------------------------------------
# c-701, 2026-12-14: do_spl_archived_seats_free retired it while its rotation
# was at RETIRE, and nobody was told.

# spl_lane_rotate_watch_start ID: lane-rotate/watch.ID "<epoch> <rid>", when ID
# has an identity record to lose.
spl_lane_rotate_watch_start() {
  [[ -f "$SPOOL_ROOT/agents/$1.json" ]] || return 0
  echo "$(date +%s) $ROTATE_RID" > "$ROTATE_LANE_DIR/watch.$1" 2>/dev/null || true
}

# spl_lane_rotate_lost_check: each watch. Record there: the watch ends after
# ROTATE_LANE_LOST_WATCH. Record gone: a boot since the start or a close record
# is an INFO line, a rotation still in flight waits, else ONE alert. The watch
# then ends (a dry run or a failed send keeps it), so nothing is said twice.
# A close mark is dropped after a day.
spl_lane_rotate_lost_check() {
  local f id t rid why boot
  boot=$(( $(date +%s) - $(spl_rotate_uptime) ))
  for f in "$ROTATE_LANE_DIR"/watch.*; do
    id="${f##*/watch.}" t="" rid=""
    [[ -f "$f" ]] && spl_is_agent_id "$id" || continue
    read -r t rid _ < "$f" 2>/dev/null || true
    if [[ ! "$t" =~ ^[0-9]+$ ]]; then why=""
    elif [[ -f "$SPOOL_ROOT/agents/$id.json" ]]; then
      (( $(date +%s) - t >= ROTATE_LANE_LOST_WATCH )) || continue
      why=""
    elif (( boot > t )); then why="INFO gone after rotation $rid: the box restarted since, its restore and reaper own it"
    elif spl_lane_rotate_ctx_open "$id"; then continue
    elif why="$(spl_lane_rotate_close_record "$id" "$t")"; then why="INFO closed after rotation $rid: $why"
    else spl_lane_rotate_lost_alert "$id" "${rid:-?}" || continue; why=""
    fi
    [[ -z "$why" ]] || spl_lane_rotate_say "$id" "$why"
    [[ "${DRY_RUN:-1}" == 1 ]] || rm -f "$f" 2>/dev/null || true
  done
  [[ "${DRY_RUN:-1}" == 1 ]] || find "$ROTATE_LANE_DIR" -maxdepth 1 -name 'closed.*' -mmin +1440 -delete 2>/dev/null || true
  return 0
}

# spl_lane_rotate_close_record ID SINCE: rc 0 + what closed ID on purpose: the
# mark do_spl_accepted_close and do_spl_archived_seats_free leave at their close
# (lane-rotate/closed.ID) or /exit-clean's lifetime/done, both also up to 600 s
# before SINCE (a rotation can start while a close, 300 s at most, runs); since
# SINCE an ACCEPTED message or a lifetime/issue-end. An older ACCEPTED alone
# closes nothing: it may be an earlier task's.
spl_lane_rotate_close_record() {
  local f m="$ROTATE_LANE_DIR/closed.$1" early="@$(( $2 - 600 ))"
  while IFS= read -r f; do
    [[ "$f" != *.json ]] || grep -qsE '"body" *: *"ACCEPTED' "$f" || continue
    echo "${f#"$SPOOL_ROOT"/}"; return 0
  done < <(find -H "$m" "$SPOOL_ROOT/$1" "$SPOOL_ROOT/.retired/$1".* -maxdepth 2 -type f \
    \( \( -path "$m" -o -path '*/lifetime/done' \) -newermt "$early" -o \
       \( -path '*/lifetime/issue-end' -o -path '*/inbox/*.json' -o -path '*/archive/*.json' \) -newermt "@$2" \) 2>/dev/null || true)
  return 1
}

# spl_lane_rotate_lost_alert ID RID: ONE note to the orch lease holder naming
# the run and the retired record. rc 1 on a dry run or a note that was not
# delivered (the watch stays, the next tick tries again). Sent here, not by
# spl_rotate_note, which hides a failed send; spool-send.sh's 5, 6 and 7 are a
# delivered note whose poke was not shown.
spl_lane_rotate_lost_alert() {
  local to rec body rc=0
  rec="$(ls -t "$SPOOL_ROOT/agents/retired/$1".*.json 2>/dev/null | sed -n 1p || true)"
  to="$(spl_lane_rotate_holder_to)"
  body="**lane-rotate@$ROTATE_BOX**: $1 LOST after rotation $2: no agents/$1.json and no close record (ACCEPTED, done or issue end) since the rotation started, so no window, process or watchdog line carries it.${rec:+ Its record: ${rec#"$SPOOL_ROOT"/}.} Decide whether its work goes on (SPL-7970)."
  if [[ "${DRY_RUN:-1}" == 1 ]]; then echo "PLAN lost alert to $to: $1 ($2)"; return 1; fi
  SPOOL_ROOT="$SPOOL_ROOT" bash "$ROTATE_SEND" --from "${LEASE_ORCH:-$to}" --to "$to" --kind note --task "lane-rotate-lost-$1" --no-ask --body "$body" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || rc=$?
  case "$rc" in 0|5|6|7) ;; *) spl_lane_rotate_say "$1" "WARN lost after rotation $2: the note to $to was not sent (exit $rc), the next tick tries again"; return 1 ;; esac
  echo "$(date -u +%FT%TZ) $1 ALERT lost after rotation $2: one note to $to" | tee -a "$ROTATE_LANE_LOG"
}

# ID's last decision line (why it was not rotated), as said, digits kept
# (line 2 of why.<id>; a file from before SPL-3792 has the key only).
spl_lane_rotate_why_last() {
  local f="$ROTATE_LANE_DIR/why.$1" w=""
  [[ -r "$f" ]] || { echo "no decision"; return 0; }
  w="$(sed -n 2p "$f" 2>/dev/null || true)"
  [[ -n "$w" ]] || w="$(sed -n 1p "$f" 2>/dev/null || true)"
  echo "${w:0:120}"
}

# ---- the worker ------------------------------------------------------------------

# spl_lane_rotate_start ID KIND PID FORCED WHY: the worker of one seat, in
# the background (ROTATE_LANE_SYNC=1: in this shell, the tests).
spl_lane_rotate_start() {
  local id="$1" out="$ROTATE_LANE_DIR/worker.$1.out"
  LR_SLOTS=$((LR_SLOTS - 1)) LR_STARTED=$((LR_STARTED + 1)) LR_STARTED_IDS+="$id "
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_lane_rotate_say "$id" "PLAN rotate $2 pid $3$([[ "$4" == 1 ]] && echo " at its deadline, in flight: $5")"; return 0
  fi
  spl_lane_rotate_say "$id" "START rotate $2 pid $3$([[ "$4" == 1 ]] && echo " at its deadline, in flight: $5")"
  if [[ "${ROTATE_LANE_SYNC:-0}" == 1 ]]; then
    ( ID="$id" LANE_ROTATE_KIND="$2" LANE_ROTATE_PID="$3" LANE_ROTATE_FORCED="$4" LANE_ROTATE_WHY="$5" spl_lane_rotate_one ) >> "$out" 2>&1 7>&- 6>&- || true
    return 0
  fi
  local -a worker=("$ROTATE_RUN" -a do_spl_lane_rotate)
  [[ -n "${ROTATE_LANE_WORKER:-}" ]] && worker=("$ROTATE_LANE_WORKER")
  env ROTATE_CMD=one DRY_RUN=0 ID="$id" LANE_ROTATE_KIND="$2" LANE_ROTATE_PID="$3" LANE_ROTATE_FORCED="$4" LANE_ROTATE_WHY="$5" \
    setsid "${worker[@]}" >> "$out" 2>&1 < /dev/null 6>&- 7>&- 8>&- 9>&- &
  spl_lane_rotate_run_record "$id" "$!"
  return 0
}

# ROTATE_CMD=one: rotate ID (resume first when its last rotation was left mid-way).
spl_lane_rotate_one() {
  local id="${ID:-}" rid pid age pane idl=0 why
  spl_lane_rotate_seat "$id" || return 1
  [[ "${DRY_RUN:-1}" == 1 ]] && { spl_rotate_log "lane-$id" GATE SKIP "DRY_RUN=1: no rotation"; return 0; }
  spl_lane_rotate_run_mine "$id"
  rid="$(date -u +%Y%m%dT%H%MZ)-lane-$id"
  spl_agent_id_lock "$id" do_spl_lane_rotate "$rid" || idl=$?
  (( idl == 0 )) || { spl_rotate_log "$rid" GATE SKIP "id lock: $SPL_ID_LOCK_WHY"; return 0; }
  why="$(spl_lane_rotate_hold_why "$id")"
  [[ -z "$why" ]] || { spl_rotate_log "$rid" GATE SKIP "$why"; return 0; }
  # a role seat, or one a role rotation took since the tick (SPL-4501)
  if grep -xF -- "$id" <<<"$(spl_lane_rotate_role_ids)" >/dev/null; then
    why="$(awk -v i="$id" '$1 == i {print " (" $2 ")"; exit}' <<<"$(spl_lane_rotate_role_inflight)")"
    spl_rotate_log "$rid" GATE SKIP "role seat: $id is a role seat or a role rotation acts on it$why"; return 0
  fi
  # a fenced or held box starts nothing (spec 102 10.2, SPL-6638)
  why="$(spl_lane_rotate_fence_why)" && { spl_rotate_log "$rid" GATE SKIP "$why"; return 0; }
  if spl_rotate_ctx_load lane && [[ -n "$ROTATE_PHASE" && ! "$ROTATE_PHASE" =~ ^(DONE|FAIL|ABORT)$ ]]; then
    spl_lane_rotate_resume "$id"; return 0
  fi
  local -a pids
  mapfile -t pids < <(spl_rotate_pids "$id")
  (( ${#pids[@]} == 1 )) || { spl_rotate_log "$rid" GATE SKIP "${#pids[@]} live $ROTATE_KIND processes carry $id"; return 0; }
  pid="${pids[0]}"
  [[ -z "${LANE_ROTATE_PID:-}" || "$pid" == "$LANE_ROTATE_PID" ]] || { spl_rotate_log "$rid" GATE SKIP "pid $pid is not the tick's $LANE_ROTATE_PID: re-judged next tick"; return 0; }
  age="$(spl_rotate_age "$pid")"; age="${age:-0}"
  (( age >= ROTATE_LANE_WARN_AGE )) || { spl_rotate_log "$rid" GATE SKIP "young: pid $pid is ${age}s old"; return 0; }
  [[ -z "$(spl_lane_rotate_recent "$id")" ]] || { spl_rotate_log "$rid" GATE SKIP "$(spl_lane_rotate_recent "$id")"; return 0; }
  why="$(spl_lane_rotate_limit "$id" "$ROTATE_KIND")"
  [[ -z "$why" ]] || { spl_rotate_log "$rid" GATE SKIP "$why"; return 0; }
  pane="$(spl_rotate_pane_of_pid "$pid")"
  [[ -n "$pane" ]] || { spl_rotate_log "$rid" GATE SKIP "pid $pid is in no tmux pane"; return 0; }
  if spl_lane_rotate_brief_is_seed "$id"; then
    spl_rotate_log "$rid" GATE SKIP "$SPOOL_ROOT/$id/lifetime/brief.md is a rotation seed, not a task brief: restore it first"; return 0
  fi
  # again: the limit read above can take a minute, and QUIESCE types into the pane
  why="$(spl_lane_rotate_hold_why "$id")"
  [[ -z "$why" ]] || { spl_rotate_log "$rid" GATE SKIP "$why"; return 0; }
  # shellcheck disable=SC2034 # the lib's globals (spl_rotate_ctx_save, spl_rotate_spawn, spl_rotate_restore)
  ROTATE_RID="$rid" ROTATE_OLD_PID="$pid" ROTATE_OLD_PANE="$pane" ROTATE_NEW_PID="" ROTATE_NEW_PANE="" ROTATE_QUIESCE="" ROTATE_SWITCH_FROM=""
  # shellcheck disable=SC2034 # read by spl_rotate_spawn / spl_rotate_restore
  ROTATE_OLD_NAME="$(spl_rotate_tmux display-message -p -t "$pane" '#{window_name}' 2>/dev/null || true)"
  ROTATE_OLD_WIN="$(spl_rotate_window_of_pane "$pane")"
  ROTATE_HANDOFF="$ROTATE_HANDOFF_DIR/$rid.md"
  ROTATE_ACK_TIMEOUT="$ROTATE_LANE_ACK_TIMEOUT"
  spl_lane_rotate_step GATE OK "$ROTATE_KIND pid $pid, $((age / 60)) min old, pane $pane$([[ "${LANE_ROTATE_FORCED:-0}" == 1 ]] && echo "; deadline, in flight: ${LANE_ROTATE_WHY:-}")"
  spl_lane_rotate_watch_start "$id"
  spl_lane_rotate_run "$id"
}

# spl_lane_rotate_fence_why: spl_wd_fence_why (spl-watchdog.func.sh, the writer
# of <wd>/fenced and held), sourced on first use. rc 0 + why while this box
# is fenced or held.
spl_lane_rotate_fence_why() {
  declare -F spl_wd_fence_why >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-watchdog.func.sh"
  spl_wd_fence_why
}

# Record the phase (log + .state + ctx).
spl_lane_rotate_step() {
  ROTATE_PHASE="$1"
  spl_rotate_ctx_save lane
  spl_rotate_log "$ROTATE_RID" "$1" "$2" "${3:-}"
}

# QUIESCE -> HANDOFF -> SPAWN -> ACK -> RETIRE -> CLOSE, one seat.
spl_lane_rotate_run() {
  local id="$1" seed head rc=0
  ROTATE_QUIESCE="$(spl_rotate_quiesce "$ROTATE_OLD_PANE")"
  spl_lane_rotate_step QUIESCE "$([[ "$ROTATE_QUIESCE" == busy-rotated ]] && echo WAIT || echo OK)" "$ROTATE_QUIESCE"
  mkdir -p "$ROTATE_HANDOFF_DIR" 2>/dev/null || true
  spl_rotate_handoff_prune
  spl_lane_rotate_handoff "$id" "$ROTATE_RID" "$ROTATE_HANDOFF"
  seed="$ROTATE_HANDOFF_DIR/$ROTATE_RID.seed.md" head="$ROTATE_HANDOFF_DIR/$ROTATE_RID.head.md"
  spl_lane_rotate_seed "$id" "$seed"
  spl_lane_rotate_prompt_head "$id" "$seed" > "$head"
  chmod 0644 "$ROTATE_HANDOFF" "$seed" "$head" 2>/dev/null || true
  spl_lane_rotate_step HANDOFF OK "$ROTATE_HANDOFF ($(wc -l < "$ROTATE_HANDOFF") lines)"
  # shellcheck disable=SC2034 # read by spl_rotate_spawn (the lane map row keeps the lane's scope)
  ROTATE_LANE_SCOPE="$(grep -m1 -E '^#+ ' "$SPOOL_ROOT/$id/lifetime/brief.md" 2>/dev/null | sed -E 's/^#+ +//; s/^Brief: *//' | cut -c1-120 || true)"
  # spawn-core records a BRIEF as lifetime/brief.md unless SPAWN_REUSE_ID
  # reaches it, which the launcher in the new window does not get: the seed
  # replaced the task brief (P0, 2026-10-11). The brief is put back
  # byte for byte right after the spawn; the new session reads the seed file.
  cp -p "$SPOOL_ROOT/$id/lifetime/brief.md" "$ROTATE_STATE_DIR/brief.keep.md" 2>/dev/null || true
  SPAWN_PROMPT_HEAD_FILE="$head" spl_rotate_spawn "$id" "$seed" || rc=1
  spl_lane_rotate_brief_back "$id"
  (( rc == 0 )) || { spl_lane_rotate_fail "$id" SPAWN "$ROTATE_ERR"; return 1; }
  spl_lane_rotate_step SPAWN OK "new $ROTATE_KIND pid $ROTATE_NEW_PID pane $ROTATE_NEW_PANE; old window $(spl_rotate_retiring_name "$id")"
  spl_lane_rotate_from_spawn "$id"
}

# The task brief back from brief.keep.md when the spawn changed it.
spl_lane_rotate_brief_back() {
  local b="$SPOOL_ROOT/$1/lifetime/brief.md" k="$ROTATE_STATE_DIR/brief.keep.md"
  [[ -s "$k" ]] || return 0
  cmp -s "$k" "$b" && return 0
  # -p: the mtime is the lane's placement stamp (spl_lane_have_placed_after, SPL-7695)
  cp -fp "$k" "$b" 2>/dev/null && chmod 0664 "$b" 2>/dev/null
  spl_rotate_log "$ROTATE_RID" SPAWN WAIT "the spawn rewrote $b: the task brief put back"
  return 0
}

spl_lane_rotate_from_spawn() {
  local id="$1" rc=0
  spl_lane_rotate_step ACK WAIT "up to ${ROTATE_ACK_TIMEOUT}s for $(spl_rotate_ack_task "$ROTATE_RID")"
  spl_rotate_ack_wait "$id" "$ROTATE_RID" "$ROTATE_ACK_TIMEOUT" || rc=$?
  case "$rc" in
    0) ;;
    2) spl_lane_rotate_fail "$id" ACK "the new session (pid $ROTATE_NEW_PID) ended before it acked"; return 1 ;;
    *) spl_lane_rotate_fail "$id" ACK "no ack within ${ROTATE_ACK_TIMEOUT}s"; return 1 ;;
  esac
  spl_lane_rotate_step ACK OK "acked by pid $ROTATE_NEW_PID"
  spl_lane_rotate_from_ack "$id"
}

# spl_lane_rotate_held ID: 0 when a human hold came in since the GATE while
# the old session still lives (SPL-8038): the new session is closed, the old
# one keeps the lane (name and map back), ctx ABORT. No rotate.lane.last: it
# is no failure, and the hold itself stops the next ticks.
spl_lane_rotate_held() {
  local id="$1" why
  spl_rotate_alive "$ROTATE_OLD_PID" || return 1
  why="$(spl_lane_rotate_hold_why "$id")"
  [[ -n "$why" ]] || return 1
  spl_rotate_restore "$id" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  spl_lane_rotate_step ABORT HELD "$why: the old session (pid $ROTATE_OLD_PID) keeps the lane, the new one (pid ${ROTATE_NEW_PID:-none}) is closed"
  spl_rotate_note "$id" "lane-rotate-$id" "Rotation $ROTATE_RID was called off ($why); you keep your task. Read $ROTATE_HANDOFF for anything you were interrupted on."
  return 0
}

# RETIRE: the hold read once more, the last step before the old session is
# touched; then /exit (a lane's /exit-clean would land and report a task that goes
# on), the restore wrapper stopped before the TERM (it would relaunch the old
# session in place), TERM, KILL. Every tmux call is bounded by
# ROTATE_LANE_TMUX_TIMEOUT, so a stuck one falls through to the TERM
# (SPL-3982: one hung 42 min and both sessions of c-423 acted meanwhile).
spl_lane_rotate_from_ack() {
  local id="$1"
  spl_lane_rotate_held "$id" && return 0
  spl_lane_rotate_step RETIRE WAIT "/exit into $ROTATE_OLD_PANE (pid $ROTATE_OLD_PID)"
  if ! ROTATE_TMUX_TIMEOUT="$ROTATE_LANE_TMUX_TIMEOUT" ROTATE_PRE_TERM=spl_lane_rotate_unwrap \
       spl_rotate_end "$ROTATE_OLD_PANE" "$ROTATE_OLD_PID" /exit "$ROTATE_LANE_EXIT_WAIT" "$ROTATE_TERM_WAIT"; then
    spl_lane_rotate_step RETIRE FAIL "pid $ROTATE_OLD_PID survived SIGKILL: two sessions carry $id until a human clears it"
    spl_lane_rotate_last FAIL
    spl_rotate_note "$(spl_lane_rotate_holder_to)" dispatch-lane-rotate "**lane-rotate@$ROTATE_BOX**: $ROTATE_RID: the old session of $id (pid $ROTATE_OLD_PID) survived SIGKILL; the new one is pid $ROTATE_NEW_PID."
    return 1
  fi
  spl_lane_rotate_step RETIRE OK "pid $ROTATE_OLD_PID gone"
  spl_lane_rotate_gate_stop "$id"
  spl_lane_rotate_close "$id"
}

# The pane's root process (a restore-core wrapper whose `||` fallback would
# start the old session again once it is signalled) goes first.
spl_lane_rotate_unwrap() {
  local root
  root="$(spl_rotate_tmux display-message -p -t "$1" '#{pane_pid}' 2>/dev/null || true)"
  [[ "$root" =~ ^[0-9]+$ && "$root" != "$2" ]] || return 0
  spl_rotate_log "$ROTATE_RID" RETIRE WAIT "the pane's wrapper pid $root stopped before the TERM"
  ${ROTATE_KILL:-sudo -n kill} -TERM "$root" 2>/dev/null || true
}

# Every other session of ID in a pane of its own (a hand restore started
# after GATE counted one, SPL-3982) is retired the same way, by its own pid;
# one in the new pane (a child of the new session) or in no pane is left,
# and CLOSE's check counts it.
spl_lane_rotate_retire_extra() {
  local id="$1" p pane
  while read -r p; do
    [[ -n "$p" && "$p" != "$ROTATE_NEW_PID" && "$p" != "$ROTATE_OLD_PID" ]] || continue
    pane="$(ROTATE_TMUX_TIMEOUT="$ROTATE_LANE_TMUX_TIMEOUT" spl_rotate_pane_of_pid "$p")"
    if [[ -z "$pane" || "$pane" == "$ROTATE_NEW_PANE" ]]; then
      spl_rotate_log "$ROTATE_RID" RETIRE WAIT "pid $p also carries $id, in ${pane:-no pane}: left"; continue
    fi
    spl_rotate_log "$ROTATE_RID" RETIRE WAIT "pid $p in $pane also carries $id: /exit, then by its pid"
    ROTATE_TMUX_TIMEOUT="$ROTATE_LANE_TMUX_TIMEOUT" ROTATE_PRE_TERM=spl_lane_rotate_unwrap \
      spl_rotate_end "$pane" "$p" /exit "$ROTATE_LANE_EXIT_WAIT" "$ROTATE_TERM_WAIT" || continue
    ROTATE_TMUX_TIMEOUT="$ROTATE_LANE_TMUX_TIMEOUT" spl_rotate_tmux kill-window -t "$pane" 2>/dev/null || true
  done < <(spl_rotate_pids "$id")
  return 0
}

# CLOSE: the old window by its id, any other session of the id, the checks, DONE.
# The window, not the pane (SPL-7665): an agy pane closes with its CLI at
# RETIRE, and the notice strip (spool-notice-pane.sh) kept the window up.
spl_lane_rotate_close() {
  local id="$1" n mp warn="" win st=OK
  win="$(spl_lane_rotate_close_window)"
  spl_lane_rotate_retire_extra "$id"
  n="$(spl_rotate_pids "$id" | grep -c . || true)"
  [[ "$n" == 1 ]] || warn+=" processes=$n"
  mp="$(spl_rotate_ai pane-of "$id" 2>/dev/null || true)"
  [[ "$mp" == "$ROTATE_NEW_PANE" ]] || warn+=" map=${mp:-none}"
  [[ -z "$warn" ]] || st=WAIT
  if [[ "$win" == up:* ]]; then
    spl_lane_rotate_step CLOSE FAIL "old window ${win#up:} still up; checks:${warn:- one process, map -> $ROTATE_NEW_PANE}"
  else
    spl_lane_rotate_step CLOSE "$st" "old window closed; checks:${warn:- one process, map -> $ROTATE_NEW_PANE}${win:+, window $win gone}"
  fi
  spl_lane_rotate_step DONE OK "$id@$ROTATE_BOX is $ROTATE_KIND pid $ROTATE_NEW_PID in $ROTATE_NEW_PANE (was pid $ROTATE_OLD_PID)"
  spl_lane_rotate_last DONE
  return 0
}

# spl_lane_rotate_close_window: kill the old window by its id (GATE's
# ROTATE_OLD_WIN, else the old pane's), never the new pane's. Prints the id
# when it is gone, up:<id> when it survived, nothing when no id resolved (a
# ctx from before SPL-7665: then by the old pane id while that pane is up).
spl_lane_rotate_close_window() {
  local win="${ROTATE_OLD_WIN:-}" new
  [[ -n "$win" ]] || win="$(spl_rotate_window_of_pane "$ROTATE_OLD_PANE")"
  if [[ ! "$win" =~ ^@[0-9]+$ ]]; then
    spl_rotate_tmux display-message -p -t "$ROTATE_OLD_PANE" '#{pane_id}' >/dev/null 2>&1 &&
      { spl_rotate_tmux kill-window -t "$ROTATE_OLD_PANE" 2>/dev/null || true; }
    return 0
  fi
  new="$(spl_rotate_window_of_pane "$ROTATE_NEW_PANE")"
  if [[ -n "$new" && "$new" == "$win" ]]; then echo "up:$win"; return 0; fi
  spl_rotate_window_up "$win" && { spl_rotate_tmux kill-window -t "$win" 2>/dev/null || true; }
  if spl_rotate_window_up "$win"; then echo "up:$win"; else echo "$win"; fi
}

spl_lane_rotate_last() { echo "$(date +%s) $ROTATE_RID $1" > "$ROTATE_STATE_DIR/rotate.lane.last" 2>/dev/null || true; }

# A failure before RETIRE: the new session closed, the old one keeps the
# lane (name and map back), one note to the dispatch lease holder; after an
# ack timeout the lane is told where its handoff is. Returns 0.
# An old session that is gone too (a box fence TERMed it meanwhile,
# SPL-6638: c-853 and c-752 at one box's fence of 2026-11-07) keeps nothing:
# the row and the note say so, and that the watchdog's restart owns the lane.
spl_lane_rotate_fail() {
  local id="$1" phase="$2" reason="$3" keeps
  keeps="the old session (pid $ROTATE_OLD_PID) keeps the lane"
  spl_rotate_alive "$ROTATE_OLD_PID" ||
    keeps="the old session (pid $ROTATE_OLD_PID) is gone too: no session carries the lane, the watchdog's restart (S3) owns it"
  [[ "$phase" == SPAWN ]] && spl_rotate_limit_record "$ROTATE_KIND" "$id" "${ROTATE_NEW_DIALOG:-}"
  spl_rotate_restore "$id" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  # the old window was gone before SPAWN renamed it (SPL-2898 fix E): the
  # lane was retired, nothing to tell
  if [[ "$phase" == SPAWN && -n "${ROTATE_OLD_GONE:-}" ]]; then
    spl_rotate_gone_end lane
    spl_lane_rotate_last SKIP
    return 0
  fi
  spl_lane_rotate_step FAIL FAIL "$phase: $reason; $keeps"
  spl_lane_rotate_last FAIL
  spl_rotate_note "$(spl_lane_rotate_holder_to)" dispatch-lane-rotate \
    "**lane-rotate@$ROTATE_BOX**: rotation $ROTATE_RID of $id failed at $phase: $reason. ${keeps^}; next try in $((ROTATE_LANE_RETRY / 60)) min."
  if [[ "$phase" == ACK ]] && spl_rotate_alive "$ROTATE_OLD_PID"; then
    spl_rotate_note "$id" "lane-rotate-$id" "Rotation $ROTATE_RID failed; you keep your task. Read $ROTATE_HANDOFF for anything you were interrupted on."
  fi
  return 0
}

# A rotation left mid-way (a worker that died, a reboot): finish what can be
# checked, else fail it the safe way (the old session keeps the lane).
spl_lane_rotate_resume() {
  local id="$1" old=0 new=0 why
  if why="$(spl_rotate_booted_after "$ROTATE_RID")"; then
    spl_rotate_log "$ROTATE_RID" ABORT BOOT "interrupted by boot at $ROTATE_PHASE: $why; ctx removed"
    rm -f "$ROTATE_STATE_DIR/rotate.lane.ctx"; return 0
  fi
  spl_rotate_alive "$ROTATE_OLD_PID" && old=1
  [[ -n "$ROTATE_NEW_PID" ]] && spl_rotate_alive "$ROTATE_NEW_PID" && new=1
  spl_rotate_log "$ROTATE_RID" RESUME OK "from $ROTATE_PHASE (old alive=$old, new alive=$new)"
  case "$ROTATE_PHASE:$old$new" in
    SPAWN:11|ACK:11) spl_lane_rotate_from_spawn "$id" || true ;;
    RETIRE:11)       spl_lane_rotate_from_ack "$id" || true ;;
    RETIRE:01|CLOSE:01|ACK:01) spl_lane_rotate_close "$id" ;;
    *:10|GATE:*|QUIESCE:*|HANDOFF:*) spl_lane_rotate_fail "$id" "$ROTATE_PHASE" "resumed with no live new session" ;;
    *) spl_lane_rotate_step FAIL FAIL "resumed at $ROTATE_PHASE with neither session alive"; spl_lane_rotate_last FAIL ;;
  esac
  return 0
}

# ---- handoff and seed ----------------------------------------------------------------

# spl_lane_rotate_handoff ID RID OUT: the lane's handoff from files, /proc and
# tmux ("-" prints). In flight first: the screen, the git state, the outbox.
spl_lane_rotate_handoff() {
  local id="$1" rid="$2" out="$3" pid="${ROTATE_OLD_PID:-}" pane="${ROTATE_OLD_PANE:-}" wt tr
  [[ -n "$pane" || -z "$pid" ]] || pane="$(spl_rotate_pane_of_pid "$pid")"
  wt="$(spl_lane_rotate_workdir "$id" "$pid")"
  tr=""; [[ "$ROTATE_KIND" == claude ]] && tr="$(spl_rotate_transcript "$id")"
  if [[ "$out" == - ]]; then spl_lane_rotate_handoff_body; else spl_lane_rotate_handoff_body > "$out"; fi
  return 0
}

# Every kind=result message in an outbox (the rotation acks aside), newest 10.
spl_lane_rotate_results() {
  local out
  out="$(find "$1" -maxdepth 1 -name '*.json' -print0 2>/dev/null | xargs -0 -r jq -r 'select(.kind == "result" and ((.task_id // "") | test("-rotate-") | not))
    | "- \(.ts // "" | .[5:16]) -> \(.to // "") [\(.task_id // "" | .[0:12])] \((.body // "") | split("\n") | map(select(test("\\S"))) | join(" ") | .[0:160])"' 2>/dev/null | sort | tail -n 10)"
  printf '%s\n' "${out:-none}"
}

spl_lane_rotate_handoff_body() {
  local qline
  qline="$(spl_rotate_quiesce_line "$rid" "$pane")"
  echo "# $id@$ROTATE_BOX handoff, rotation $rid ($ROTATE_KIND lane)"
  echo
  echo "Written by the rotation script from files, /proc and tmux (spec 060 section 6); no model wrote it."
  echo "- old session: pid ${pid:-?}, $(( $(spl_rotate_age "$pid" | grep . || echo 0) / 60 )) min old, pane ${pane:-?}; quiesce: $qline"
  [[ "${LANE_ROTATE_FORCED:-0}" == 1 ]] && echo "- rotated at its 60-min deadline while: ${LANE_ROTATE_WHY:-?}"
  echo "- task brief: $SPOOL_ROOT/$id/lifetime/brief.md; worktree: ${wt:-?}"
  echo
  echo "## 1. In flight: the old pane's last terminal lines (after quiesce)"
  if [[ "$qline" == *"by rotation "* ]]; then echo "quiesce: $qline"; fi
  if [[ -n "$pane" ]]; then
    echo '```text'
    spl_rotate_handoff_screen "$pane"
    echo '```'
  else echo "UNAVAILABLE: no pane"; fi
  echo
  echo "## 2. Git: the worktree's status and its commits not on origin"
  if [[ -n "$wt" && -d "$wt/.git" || -f "$wt/.git" ]]; then
    git -c safe.directory='*' -C "$wt" status --short --branch 2>/dev/null | head -n 30 || true
    git -c safe.directory='*' -C "$wt" log --oneline -n 10 "$(git -c safe.directory='*' -C "$wt" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/master)..HEAD" 2>/dev/null || true
  else echo "UNAVAILABLE: no git worktree"; fi
  echo
  echo "## 3. Sent by the old session: its last hour, and every result it ever sent (never send those again)"
  spl_rotate_msgs "$SPOOL_ROOT/$id/outbox" to 60 40 160
  echo "Results already sent:"
  spl_lane_rotate_results "$SPOOL_ROOT/$id/outbox"
  echo
  echo "## 4. Unread inbox: $(find "$SPOOL_ROOT/$id/inbox" -maxdepth 1 -name '*.json' 2>/dev/null | wc -l) message(s), the 20 newest"
  spl_rotate_msgs "$SPOOL_ROOT/$id/inbox" from "" 20 120
  echo
  echo "## 5. Session tail (the old transcript: last 10 user lines, last 10 assistant texts)"
  if [[ -n "$tr" ]]; then spl_rotate_transcript_tail "$tr"; else echo "UNAVAILABLE: no transcript for a $ROTATE_KIND session; read sections 1-4"; fi
  return 0
}

# 0 when ID's lifetime/brief.md is one of this rotation's seeds.
spl_lane_rotate_brief_is_seed() {
  local l=""
  { IFS= read -r l < "$SPOOL_ROOT/$1/lifetime/brief.md"; } 2>/dev/null || true
  [[ "$l" =~ ^\#\ Brief:\ you\ are\ .*\ again\ \(hourly\ rotation\  ]]
}

# The ack the new session runs, as its seed and its first prompt state it.
spl_lane_rotate_ack_cmd() {
  echo "cd $PROJ_PATH && sudo -u ${SPOOL_BOX_USER:-$USER} env SPOOL_ROOT=$SPOOL_ROOT ROTATE_CMD=ack ROTATE_ID=$ROTATE_RID ID=$1 ./run -a do_spl_lane_rotate"
}

# spl_lane_rotate_prompt_head ID SEED: the head of the new session's FIRST
# prompt (spawn-core SPAWN_PROMPT_HEAD_FILE), the ack line itself. A pointer to
# the seed was not enough: n=4 new sessions on 2026-10-11 never opened the
# seed and never acked (msg 1764e609).
spl_lane_rotate_prompt_head() {
  printf '%s\n\nROTATION %s: you are the new %s session. Run the ack, exactly; run it before anything else (even the rename):\nACK-COMMAND: %s\nThen read your rotation seed %s (your task brief and the handoff) and continue.' \
    "$(spool_truth_rule)" "$ROTATE_RID" "$1" "$(spl_lane_rotate_ack_cmd "$1")" "$2"
}

# spl_lane_rotate_seed ID OUT: the new session's brief: its task brief
# unchanged (lifetime/brief.md; the old seed when no brief was recorded), the
# handoff, the ACK command. The brief's Files: line keeps the lane map row.
spl_lane_rotate_seed() {
  local id="$1" out="$2" brief="$SPOOL_ROOT/$1/lifetime/brief.md" ack files
  if [[ ! -s "$brief" ]]; then
    if [[ -s "$SPOOL_ROOT/$id/lifetime/prompt.txt" ]]; then cp -f "$SPOOL_ROOT/$id/lifetime/prompt.txt" "$brief" 2>/dev/null || true
    else echo "# Brief: $id (no brief was recorded at spawn: ask your spawner)" > "$brief" 2>/dev/null || true; fi
  fi
  files="$(grep -m1 -E '^Files: *' "$brief" 2>/dev/null || true)"
  ack="$(spl_lane_rotate_ack_cmd "$id")"
  cat > "$out" <<EOF
# Brief: you are $id@$ROTATE_BOX again (hourly rotation $ROTATE_RID)
${files}

You are the new $id@$ROTATE_BOX session: same id, same inbox, same worktree and branch, same task. The hourly rotation (owner HUM-10: no session runs past 60 min) replaced the previous session with you. Do not greet; post nothing about the rotation.

1. Your task brief, unchanged: $brief. Its steps you already did stay done (the git log, your outbox and the handoff show which).
2. The handoff: $ROTATE_HANDOFF - what the previous session was doing when it was stopped (its screen, git state, outbox, unread inbox, transcript tail). $(spl_rotate_screen_rule) $(spl_rotate_stop_rule)
3. Run the ack, exactly, before anything else:
ACK-COMMAND: $ack
   Without the ack within $((ROTATE_ACK_TIMEOUT / 60)) min you are closed and the previous session keeps the task.
EOF
  spl_work_window_seed_line "$id" "$brief" >>"$out"  # spec 166 B10: a session started inside its class's hold says so, before step 4
  declare -F spl_paused_topic_seed_line >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-paused-seats-free.func.sh"
  spl_paused_topic_seed_line "$id" "$brief" >>"$out"  # SPL-7068 Fix 4: lane-side backstop if the topic paused
  cat >> "$out" <<EOF
4. Then continue the task where the previous session stopped. A result the previous session already sent (handoff section 3) is NOT sent again: when the task is done and waits for its verdict, stay idle and answer only send-backs.
EOF
}
