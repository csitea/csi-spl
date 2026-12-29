#!/bin/bash
#------------------------------------------------------------------------------
# @description The GC (garbage collector) agent of a box (owner HUM-10, t1
# @description 91a36ace): every 30 min the box's cron starts ONE GC session,
# @description which walks every agent on this box once, judges it (working,
# @description stuck, done and idle), helps a stuck one, pokes it, restarts it
# @description on a later pass when the poke changed nothing, asks the
# @description orchestrator to close a finished one, sends one summary line and
# @description closes itself. The agent only judges: every step is this action.
# @description   start     - the cron's (gc-cron.sh): the slot's vendor from
# @description               cnf/gc/gc.conf (:00 claude, :30 grok); a vendor
# @description               off or paused in the instance agent kinds
# @description               setting (do_spl_hub_agent_kinds), or a failed
# @description               read of it, or its weekly reading on this box at
# @description               or over its mark (the box pick's hold, SPL-6929),
# @description               starts the cnf fallback; no overlap
# @description               (a live GC younger than GC_MAX_AGE = SKIP; an
# @description               older one is ended first), a window gc@<box>;
# @description               its pane is watched GC_START_CHECK_S s: on a limit
# @description               dialog (grok weekly limit, usage limit) the window
# @description               is ended and the cnf fallback starts once
# @description   scan      - the facts of every agent of this box, one block each
# @description   begin     - start the clock on AGENT_ID (GC_AGENT_CAP s, the
# @description               owner's 3 minutes), print its issue and last errors
# @description   poke      - GC_HINT as a spool note on task gc-<id> + the ring
# @description   restart   - only after a poke from an earlier pass (GC_POKE_WAIT)
# @description               with no heartbeat progress since: do_spl_agent_restart
# @description               CAUSE=gc, detached (its own guards: human, rotation,
# @description               held out, limits). Progress unknown (`-`, agy
# @description               writes none) is never "no progress": a pane that
# @description               changed or moved, or a post, ack or session since
# @description               the poke = moved, no restart (SPL-2443)
# @description   close-ask - GC_WHY to the report addressee (below): close this
# @description               finished lane; the orch lease holder gets a cc.
# @description               A sha GC_WHY says landed that is not on
# @description               origin/master (one fetch) = refused (SPL-3270)
# @description   done      - GC_SUMMARY: one log line + one note to the report
# @description               addressee, then the GC window is closed
# @description The report addressee is read at send time (owner HUM-10, form
# @description 84d604dd, msg 1c446016): the fleet DISPATCH lease holder
# @description (do_spl_dispatch_lease LEASE_CMD=show) as <ID>@<box>; a stale
# @description (> LEASE_STALE s) or missing lease = the ORCH lease holder
# @description (lease.orch, else lease.conf LEASE_ORCH), and the line says so.
# @description   status    - the current pass and the log tail
# @description An id with two panes is judged in the one whose process tree
# @description carries SPOOL_AGENT_ID=<id> (a kept old pane never is).
# @description Role seats (001..003) are scanned, never poked, restarted or
# @description closed (rotation and the watchdog own them); a human hold
# @description refuses every step. One id can be a seat on two boxes (SPL-5317):
# @description AGENT_ID=<id>@<another box> is refused (never stripped to this
# @description box's <id>), the log naming both seats; a poke names <id>@<box>
# @description and its GC_HINT must write every agent as <id>@<box> (a bare id,
# @description or the poked id at another box, = refused). An owner pane seat
# @description (its brief: do not post unless the owner says so) is idle by
# @description design: scan only, no poke, restart or close-ask. So is a lander
# @description whose brief has a LAND FREEZE line, until a dispatch seat (002,
# @description 003) sends it a RELEASE (SPL-9426). A standing
# @description seat (lifetime/standing, or its brief says so) gets no close-ask.
# @description poke, restart and close-ask are refused
# @description past the cap of the agent begun last. Log: <dispatch>/gc/gc.log.
# @description Dry run unless DRY_RUN=0. Exit: 0 done, 3 nothing to do, 4 refused.
# @param GC_CMD - start | scan | begin | poke | restart | close-ask | done | status (default status)
# @param AGENT_ID - the agent of begin / poke / restart / close-ask
# @param GC_HINT / GC_WHY / GC_SUMMARY - the text of poke / close-ask / done
# @param GC_VENDOR (optional) - start: this vendor instead of the slot's
# @param GC_KINDS_TIMEOUT (optional) - start: seconds for the hub read of the agent kinds off (default 15)
# @param GC_QUOTA_CNF (optional) - start: the cnf of the weekly marks (default <app>/<org-app>-cnf/<org-app>/all.env.yaml)
# @param GC_START_CHECK_S (optional) - start: how long to watch the new pane for a limit dialog (default 20)
# @param GC_CONF (optional) - default <orc>/cnf/gc/gc.conf
# @param GC_STATE_DIR (optional) - default <spool root>/dispatch/gc
# @param GC_REPORT_TO (optional) - a fixed addressee instead of the dispatch lease holder (no cc, no fallback)
# @param GC_REPO (optional) - close-ask: the checkout whose origin/master a landed sha is checked on (default this tree)
# @param GC_NOW / GC_CLOSE_DELAY / GC_RESTART_CMD / GC_SEND / ROTATE_TMUX / GC_PROC_ROOT (optional) - seams for the tests
# @param DRY_RUN (optional) - 1 (default) or 0
# @example GC_CMD=start ./run -a do_spl_gc
# @example GC_CMD=scan ./run -a do_spl_gc
# @example GC_CMD=poke AGENT_ID=c-123 GC_HINT="the gate is red on lint: run do_check_pre_push_lint" DRY_RUN=0 ./run -a do_spl_gc
# @example GC_CMD=done GC_SUMMARY="12 agents: 9 working, 2 poked, 1 close asked" DRY_RUN=0 ./run -a do_spl_gc
#------------------------------------------------------------------------------
declare -F spl_rotate_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"
declare -F spl_lane_init >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"

# _spl_gc_deps: its .inc.sh libraries and SPL_GC_RUN_DIR, set on the first
# call, not at source time, so the ./run loader keeps this file lazy (spec
# 027, p8-01)
_spl_gc_deps() {
  SPL_GC_RUN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  declare -F spool_proc_env_get >/dev/null ||
    source "$SPL_GC_RUN_DIR/../features/spawn-agents/lib/proc-owner.inc.sh"
  declare -F spool_start_check >/dev/null ||
    source "$SPL_GC_RUN_DIR/../features/spawn-agents/lib/start-check.inc.sh"
}

do_spl_gc() {
  local cmd="${GC_CMD:-status}"
  _spl_gc_deps
  case "$cmd" in start|scan|begin|poke|restart|close-ask|done|status) ;;
    *) do_log "FATAL GC_CMD must be start, scan, begin, poke, restart, close-ask, done or status, got: '$cmd'"; return 1 ;;
  esac
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  spl_gc_init || return 1
  case "$cmd" in
    start) spl_gc_start ;;
    scan) spl_gc_scan ;;
    status) spl_gc_status ;;
    done) spl_gc_done ;;
    *) spl_gc_step "$cmd" ;;
  esac
}

# ---- settings ----------------------------------------------------------------

spl_gc_init() {
  local SPL_GC_KNOBS="GC_AGENT_CAP GC_MAX_AGE GC_POKE_WAIT GC_SILENT_AGE GC_CLOSE_ASK_EVERY GC_START_CHECK_S"
  _spl_gc_deps
  spl_rotate_conf || return 1
  GC_DIR="${GC_STATE_DIR:-$LEASE_DIR/gc}"
  GC_LOG="$GC_DIR/gc.log"
  GC_CONF="${GC_CONF:-$PROJ_PATH/cnf/gc/gc.conf}"
  [[ -r "$GC_CONF" ]] || { do_log "FATAL no GC config $GC_CONF"; return 1; }
  spl_gc_conf || return 1
  GC_NOW="${GC_NOW:-$(date +%s)}"
  GC_BOX="${SPOOL_BOX_TAG:-$ROTATE_BOX}"
  GC_WIN="gc@$GC_BOX"
  GC_FROM="${GC_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}"
  GC_REPORT_TO="${GC_REPORT_TO:-}"
  GC_SEND="${GC_SEND:-$ROTATE_SEND}"
  GC_RUN="${GC_RUN:-$ROTATE_RUN}"
  GC_DRY="${DRY_RUN:-1}"
  mkdir -p "$GC_DIR" || { do_log "FATAL cannot create $GC_DIR"; return 1; }
}

# spl_gc_conf: GC_SLOTS ("MM vendor box hours" lines, `-` = any), GC_FALLBACK
# and the knobs: the environment wins, then gc.conf (read, never sourced).
spl_gc_conf() {
  local k v
  GC_SLOTS="$(spl_gc_conf_slots)" || return 1
  GC_FALLBACK="$(awk '$1 == "fallback" {v = $2} END {print v}' "$GC_CONF")"
  GC_FALLBACK="${GC_FALLBACK:-claude}"
  [[ -n "$GC_SLOTS" ]] || { do_log "FATAL $GC_CONF names no slot (slot <MM> <vendor>)"; return 1; }
  while IFS='=' read -r k v; do
    [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v"
  done < <(grep -E '^GC_[A-Z_]+=[0-9]+$' "$GC_CONF" || true)
  : "${GC_AGENT_CAP:=180}" "${GC_MAX_AGE:=1500}" "${GC_POKE_WAIT:=1200}" "${GC_SILENT_AGE:=900}" "${GC_CLOSE_ASK_EVERY:=86400}"
  : "${GC_START_CHECK_S:=20}"
  for k in $SPL_GC_KNOBS; do
    [[ "${!k}" =~ ^[0-9]+$ ]] || { do_log "FATAL $k must be a whole number, got: '${!k}'"; return 1; }
  done
}

# spl_gc_conf_slots: the slot lines of gc.conf as "MM vendor box hours" (`-`
# = any). `slot <MM> <vendor> [box=<b>[,<b>]] [hours=<HH>[,<HH>]]` (SPL-5600):
# box= names the box tags (GC_BOX) the slot is for, hours= the UTC hours. A
# line without them is every box, every hour, as before. A junk box= or hours=,
# a key twice or any other word after the vendor (a `#` ends the line) =
# FATAL naming the line.
spl_gc_conf_slots() {
  local out
  out="$(awk '$1 != "slot" || $2 !~ /^[0-5][0-9]$/ || $3 !~ /^[a-z]+$/ {next}
    {b = "-"; h = "-"; bad = ""
     for (i = 4; i <= NF; i++) {
       if ($i ~ /^#/) break
       else if ($i ~ /^box=[a-z0-9][a-z0-9-]*(,[a-z0-9][a-z0-9-]*)*$/ && b == "-") b = substr($i, 5)
       else if ($i ~ /^hours=([01][0-9]|2[0-3])(,([01][0-9]|2[0-3]))*$/ && h == "-") h = substr($i, 7)
       else {bad = $i; break}
     }
     if (bad != "") {err = "BAD line " NR " (" $0 "): \"" bad "\" is not box=<tag>[,<tag>] or hours=<00-23>[,<HH>], each once"; exit}
     buf = buf $2 " " $3 " " b " " h "\n"}
    END {printf "%s", (err != "" ? err : buf)}' "$GC_CONF")"
  if [[ "$out" == BAD* ]]; then do_log "FATAL $GC_CONF ${out#BAD }" >&2; return 1; fi
  printf '%s\n' "$out"
}

# The vendor of the slot this minute falls in: of the slots for this box
# (GC_BOX) and this UTC hour, the last minute at or before it; at one minute the
# most specific line wins (box= and hours= count one each; a tie, the later).
spl_gc_slot_vendor() {
  local m h
  m="$(date -u -d "@$GC_NOW" +%M)"; h="$(date -u -d "@$GC_NOW" +%H)"
  awk -v m="$((10#$m))" -v h="$h" -v box="$GC_BOX" -v best=-1 -v last=-1 '
    function has(list, x,   a, n, i) {n = split(list, a, ","); for (i = 1; i <= n; i++) if (a[i] == x) return 1; return 0}
    ($3 != "-" && !has($3, box)) || ($4 != "-" && !has($4, h)) {next}
    {s = $1 + 0; sp = ($3 != "-") + ($4 != "-")
     if (!(s in spec) || sp >= spec[s]) {spec[s] = sp; ven[s] = $2}}
    END {for (s in ven) {s += 0; if (s <= m && s > best) best = s; if (s > last) last = s}
         print (best >= 0 ? ven[best] : (last >= 0 ? ven[last] : ""))}' <<<"$GC_SLOTS"
}

spl_gc_log() { echo "$(date -u -d "@$GC_NOW" +%FT%TZ) $*" >> "$GC_LOG"; }

# tmux, bounded; ROTATE_TMUX replaces it in tests. Fd 7 (start.lock) closed:
# a call that starts the server would hand it the lock for good.
spl_gc_tmux() {
  spl_gc_tm
  timeout -k 1 5 "${GC_TM[@]}" "$@" 7>&-
}
spl_gc_tm() {
  if [[ -n "${ROTATE_TMUX:-}" ]]; then GC_TM=("$ROTATE_TMUX"); return 0; fi
  spool_tmux_argv
  GC_TM=("${SPOOL_TM[@]}")
}

# ---- start -------------------------------------------------------------------

# The pane of the live GC window of this box, or nothing.
spl_gc_live_pane() {
  local pane="$1"
  [[ -n "$pane" ]] || return 0
  spl_gc_tmux list-panes -a -F $'#{pane_id}\t#{window_name}' 2>/dev/null |
    awk -F'\t' -v p="$pane" -v w="$GC_WIN" '$1 == p && $2 == w {print $1; exit}' || true
}

spl_gc_start() {
  local t pane v r age vendor rid sess dialog
  exec 7>>"$GC_DIR/start.lock"
  flock -n 7 || { echo "SKIP another GC start runs"; return 0; }
  if read -r t pane v r _ 2>/dev/null < "$GC_DIR/run" && [[ -n "$(spl_gc_live_pane "$pane")" ]]; then
    age=$(( GC_NOW - t ))
    if (( age < GC_MAX_AGE )); then
      spl_gc_log "SKIP $r is alive ($pane, ${age}s, $v): one GC per box"
      echo "SKIP $r is alive ($pane, ${age}s old, $v)"; return 0
    fi
    spl_gc_log "END-STALE $r ($pane, ${age}s >= ${GC_MAX_AGE}s): ended before the next pass"
    [[ "$GC_DRY" == 0 ]] && { spl_gc_tmux kill-window -t "$pane" >/dev/null 2>&1 || true; }
  fi
  vendor="${GC_VENDOR:-$(spl_gc_slot_vendor)}"
  rid="$(date -u -d "@$GC_NOW" +%Y%m%dT%H%MZ)-gc-$GC_BOX"
  if [[ "$vendor" != "$GC_FALLBACK" ]] && { ! spl_gc_kind_on "$vendor" || spl_gc_weekly_over "$vendor"; }; then
    [[ "$GC_DRY" == 1 ]] || spl_gc_log "FALLBACK $rid $vendor -> $GC_FALLBACK: $GC_KIND_WHY"
    echo "FALLBACK $rid $vendor -> $GC_FALLBACK: $GC_KIND_WHY"
    vendor="$GC_FALLBACK"
  fi
  if [[ "$GC_DRY" == 1 ]]; then echo "PLAN start $rid vendor=$vendor window=$GC_WIN: $(spl_gc_session_cmd "$vendor" "$rid")"; return 0; fi
  sess="$(spl_gc_tmux list-sessions -F '#{session_attached} #{session_id}' 2>/dev/null | awk '$1 > 0 {print $2; exit}' || true)"
  [[ -n "$sess" ]] || sess="$(spl_gc_tmux list-sessions -F '#{session_id}' 2>/dev/null | head -1 || true)"
  [[ -n "$sess" ]] || { spl_gc_log "FAIL $rid: no tmux session on this box"; do_log "FATAL no tmux session to start the GC in"; return 1; }
  spl_gc_open "$sess" "$vendor" "$rid" || return 1
  dialog="$(spl_gc_limit_dialog "$GC_PANE")"
  if [[ -n "$dialog" ]]; then
    spl_gc_tmux kill-window -t "$GC_PANE" >/dev/null 2>&1 || true
    [[ "$vendor" != "$GC_FALLBACK" ]] || { spl_gc_fail "$rid" "$vendor stopped on $dialog, it is the fallback"; return 1; }
    spl_gc_log "FALLBACK $rid $vendor -> $GC_FALLBACK: $dialog"
    echo "FALLBACK $rid $vendor -> $GC_FALLBACK: $dialog"
    vendor="$GC_FALLBACK"
    spl_gc_open "$sess" "$vendor" "$rid" || return 1
    dialog="$(spl_gc_limit_dialog "$GC_PANE" any)"
    if [[ -n "$dialog" ]]; then
      spl_gc_tmux kill-window -t "$GC_PANE" >/dev/null 2>&1 || true
      spl_gc_fail "$rid" "the fallback $vendor stopped on $dialog, no third start"; return 1
    fi
  fi
  echo "$GC_NOW $GC_PANE $vendor $rid" > "$GC_DIR/run"
  rm -f "$GC_DIR/cur"
  spl_gc_log "START $rid $vendor $GC_PANE"
  echo "START $rid $vendor $GC_PANE"
}

# spl_gc_kind_on VENDOR: 0 when the instance setting has VENDOR on, else 1
# and GC_KIND_WHY. The setting is the one do_spl_lane_mix and the Fleet load
# page read (`spool fleet-load get`: agent_kinds_off, agent_kinds_paused), for
# the fleet env of lease.conf, signed by this box's desk key (no human login).
# A pause counts only on the box it names (rdb 0341, spec 192 row L5).
# A read that fails is never "on": the owner's off order (HUM-10, t1 476aff8f,
# 11-04) stands until a read says otherwise. Only a slot whose vendor is not
# the fallback reads it (one hub call, at most GC_KINDS_TIMEOUT s).
spl_gc_kind_on() {
  local out last
  GC_KIND_WHY=""
  if ! spl_lane_init >"$GC_DIR/kinds.err" 2>&1; then
    last="$(tail -n 1 "$GC_DIR/kinds.err")"
    GC_KIND_WHY="the agent kinds setting was not read (no hub client: ${last:0:160})"; return 1
  fi
  if [[ "$LANE_MODE" != hub ]]; then
    GC_KIND_WHY="the agent kinds setting was not read (no fleet: LEASE_FLEET unset in lease.conf)"; return 1
  fi
  out="$(LANE_TIMEOUT="${GC_KINDS_TIMEOUT:-15}" spl_lane_spool fleet-load get 2>&1)" || true
  if ! jq -e '(.agent_kinds_off | type == "array") and ((.agent_kinds_paused // {}) | type == "object")
      and ((.agent_kind_box_pauses // {}) | type == "object") and ((.agent_kind_box_pauses // {}) | all(.[]; type == "object"))' >/dev/null 2>&1 <<<"$out"; then
    last="$(tail -n 1 <<<"$out")"
    GC_KIND_WHY="the agent kinds setting was not read (the hub did not answer it: ${last:0:160})"; return 1
  fi
  # the pause is this box's own (rdb 0341, spec 192 row L5): its entry of
  # agent_kind_box_pauses, else, from a hub without that field, agent_kinds_paused
  GC_KIND_WHY="$(jq -r --arg k "$1" --arg e "$LANE_ENV" --arg b "${LANE_DESK_BOX:-}" '((.agent_kind_box_pauses | type) == "object") as $own
    | (if $own then (.agent_kind_box_pauses[$k] // {})[$b] else (.agent_kinds_paused // {})[$k] end) as $p
    | if (.agent_kinds_off | index($k)) != null then "\($k) off in the \($e) instance settings"
      elif $p != null then "\($k) paused\(if $own then " on box \($b)" else "" end) in the \($e) instance settings until \($p.until)"
      else empty end' <<<"$out" 2>&1)" ||
    { GC_KIND_WHY="the agent kinds setting was not read (jq: ${GC_KIND_WHY:0:160})"; return 1; }
  [[ -z "$GC_KIND_WHY" ]]
}

# spl_gc_weekly_over VENDOR: 0 and GC_KIND_WHY when this box's weekly reading
# of VENDOR is at or over VENDOR's mark, else 1 (SPL-6929, alert SPL-6850: on one
# box 6 :30 grok GCs started after grok read 95 %). The reading and the mark
# are the box pick's own for this box: spl_box_quota_from_rows over
# spl_claude_login_wk "$(spl_box_quota_known)" (as spl_box_pick_quota), and
# spl_box_quota_max (cnf vendor_weekly_max_pct.<kind>, else weekly_max_pct).
# No reading, or one whose reset passed, = 1: the slot keeps its vendor as
# before, and the start check still ends it on a limit dialog. The cnf:
# GC_QUOTA_CNF, else <app>/<org-app>-cnf/<org-app>/all.env.yaml of PROJ_PATH.
spl_gc_weekly_over() {
  local cnf="${GC_QUOTA_CNF:-}" funcs pct max
  funcs="$SPL_GC_RUN_DIR/../../../lib/bash/funcs"
  declare -F spl_box_quota_from_rows >/dev/null || source "$funcs/spl-box-quota.func.sh"
  declare -F spl_claude_login_wk >/dev/null || source "$funcs/spl-claude-login.func.sh"
  pct="$(spl_box_quota_from_rows '{}' - 0 "$1" here "$(spl_claude_login_wk "$(spl_box_quota_known 2>/dev/null)")" |
    jq -r '.here // empty' 2>/dev/null)"
  [[ "$pct" =~ ^[0-9]{1,3}$ ]] || return 1
  if [[ -z "$cnf" && "$(basename "$PROJ_PATH")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$(dirname "$PROJ_PATH")/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  max="$(spl_box_quota_max "$cnf" "$1")"
  (( 10#$pct >= max )) || return 1
  GC_KIND_WHY="$1 weekly $(( 10#$pct ))% >= ${max}% on this box (the box pick's hold)"
}

spl_gc_session_cmd() {
  printf "SPOOL_ROOT='%s' bash '%s' '%s' '%s' '%s' '%s'" "$SPOOL_ROOT" "$SPL_GC_RUN_DIR/../features/gc/gc-session.sh" \
    "$1" "$GC_FALLBACK" "$2" "$(cd "$PROJ_PATH/.." && pwd)"
}

# spl_gc_open SESS VENDOR RID: a gc@<box> window running VENDOR's session; its pane in GC_PANE.
spl_gc_open() {
  GC_PANE="$(spl_gc_tmux new-window -d -t "$1:" -n "$GC_WIN" -P -F '#{pane_id}' "$(spl_gc_session_cmd "$2" "$3")" 2>/dev/null |
    grep -m1 -E '^%[0-9]+$' || true)"
  [[ -n "$GC_PANE" ]] || { spl_gc_log "FAIL $3: new-window printed no pane"; do_log "FATAL the GC window did not start"; return 1; }
}

spl_gc_fail() { spl_gc_log "FAIL $1: $2"; do_log "FATAL GC $1: $2"; }

# spl_gc_limit_dialog PANE [any]: the dialog PANE stopped on within
# GC_START_CHECK_S s (start-check's names), or nothing. Without "any" only a
# limit (grok weekly limit, usage limit): a vendor out of quota, which the
# fallback can replace. No input box within the wait = nothing, the window
# stays (a slow CLI never blocks the cron).
spl_gc_limit_dialog() {
  local name rc=0
  name="$(spool_start_check "$1" "$GC_START_CHECK_S" spl_gc_capture spl_gc_pane_gone)" || rc=$?
  (( rc == 3 )) || return 0
  [[ "${2:-}" == any || "$name" == 'grok weekly limit' || "$name" == 'usage limit' ]] || return 0
  printf '%s\n' "$name"
}
spl_gc_capture() { spl_gc_tmux capture-pane -p -e -t "$1"; }
# spl_gc_pane_text PANE START: PANE's text from line START as typed, the
# escape codes stripped. A dim run (ESC[2m up to ESC[0m / ESC[22m) on the
# prompt row is dropped first: it is Claude Code's grey prompt suggestion,
# not input (10-25: the GC read a ghost "/exit-clean" on c-157 as typed).
spl_gc_pane_text() {
  spl_gc_tmux capture-pane -p -e -t "$1" -S "$2" 2>/dev/null |
    perl -pe 's/\e\[2m.*?(?:\e\[(?:0|22)?m|$)//g if /\x{e2}\x{9d}\x{af}/; s/\e\[[0-9;?]*[A-Za-z]//g; s/\e\][^\a]*\a//g'
}
spl_gc_pane_gone() { [[ -z "$(spl_gc_live_pane "$1")" ]]; }

# ---- scan --------------------------------------------------------------------

# "<id>\t<pane>" of every agent window of this box (the watchdog's rule: a
# window named <id>[@<this box>], a "<tag>: " prefix allowed). An id with
# two panes gets the one its live harness runs in (spl_gc_live_panes): on
# 10-17 one box's GC read a-491's kept old pane (%212, at bash under its
# retire banner) and called the live agy in %245 ended.
spl_gc_agents() {
  local re='^[acgqm]-[0-9]{3}$' rows dup
  rows="$(spl_gc_tmux list-panes -a -F $'#{pane_id}\t#{window_name}\t#{pane_pid}' 2>/dev/null |
    while IFS=$'\t' read -r pane name pid; do
      [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*:\  ]] && name="${name#*: }"
      name="${name%% *}"
      local id="${name%%@*}" box=""
      [[ "$name" == *@* ]] && box="${name#*@}"
      [[ "$id" =~ $re ]] || continue
      [[ -z "$box" || "$box" == "$GC_BOX" || "$box" == "$ROTATE_BOX" ]] || continue
      printf '%s\t%s\t%s\n' "$id" "$pane" "${pid:--}"
    done || true)"
  [[ -n "$rows" ]] || return 0
  dup="$(cut -f1 <<<"$rows" | sort | uniq -d)"
  { [[ -z "$dup" ]] || spl_gc_live_panes "$(awk -F'\t' 'NR == FNR {d[$1]; next} $1 in d' <(printf '%s\n' "$dup") - <<<"$rows")"
    cut -f1,2 <<<"$rows"; } | awk -F'\t' '!s[$1]++' | sort -k1,1 || true
}

# "<id>\t<pane>" for each of ROWS ("<id>\t<pane>\t<pane_pid>") whose pane's
# process tree holds a process with SPOOL_AGENT_ID=<id>: the live harness.
# One read of <proc>/*/stat for the tree, one environ read per owner.
spl_gc_live_panes() {
  local root="${GC_PROC_ROOT:-/proc}" tree id pane pid p
  local -A at=()
  tree="$(grep -H '' "$root"/[0-9]*/stat 2>/dev/null |
    awk '{p = $0; sub(/\/stat:.*$/, "", p); sub(/.*\//, "", p); l = $0; sub(/^.*\) /, "", l); split(l, f, " "); print p, f[2]}' || true)"
  while IFS=$'\t' read -r id pane pid; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    while read -r p; do
      at[$p]="$id"$'\t'"$pane"
    done < <(awk -v r="$pid" '{c[$2] = c[$2] " " $1} END {q[1] = r; n = 1; i = 1
        while (i <= n) {x = q[i++]; print x; k = split(c[x], a, " "); for (j = 1; j <= k; j++) q[++n] = a[j]}}' <<<"$tree")
  done <<<"$1"
  (( ${#at[@]} )) || return 0
  spool_proc_env_get "$root" SPOOL_AGENT_ID "${!at[@]}" | while read -r p id; do
    [[ "${at[$p]%%$'\t'*}" == "$id" ]] && printf '%s\n' "${at[$p]}"
  done || true
}

spl_gc_pane_of() { spl_gc_agents | awk -F'\t' -v i="$1" '$1 == i {print $2; exit}'; }

# Epoch of an ISO time, or 0.
spl_gc_epoch() { date -u -d "${1:-x}" +%s 2>/dev/null || echo 0; }

spl_gc_scan() {
  local id pane n=0
  echo "GC SCAN box=$GC_BOX at=$(date -u -d "@$GC_NOW" +%FT%TZ) cap=${GC_AGENT_CAP}s silent>=${GC_SILENT_AGE}s"
  while IFS=$'\t' read -r id pane; do
    [[ -n "$id" ]] || continue
    spl_gc_scan_one "$id" "$pane"
    n=$(( n + 1 ))
  done < <(spl_gc_agents)
  echo "GC SCAN END agents=$n"
}

spl_gc_scan_one() {
  local id="$1" pane="$2" d="$SPOOL_ROOT/$1" role=lane st prog tool err sil wt cm post pa acc hint why
  spl_is_role_seat "$id" && role="role-seat (scan only)"
  [[ -n "$(spl_gc_human "$id")" ]] && role="$role, $(spl_gc_human "$id")"
  IFS=$'\t' read -r st prog tool err < <(jq -r '[.state // "-", .progress_ts // "-", .tool // "-", (.api_error // "-" | tostring)] | @tsv' "$d/heartbeat.json" 2>/dev/null || printf -- '-\t-\t-\t-\n')
  sil=$(( GC_NOW - $(spl_gc_epoch "$prog") ))
  wt="$(awk -F'\t' -v i="$id" '$1 == i {w = $4} END {print w}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null || true)"
  cm="$( [[ -d "$wt" ]] && git -c safe.directory='*' -C "$wt" log -1 --format='%ct %h %s' 2>/dev/null || true)"
  post="$(ls -t "$d/outbox" 2>/dev/null | head -1 || true)"
  pa="-"; [[ -n "$post" ]] && pa="$(( GC_NOW - $(stat -c %Y "$d/outbox/$post" 2>/dev/null || echo "$GC_NOW") ))s"
  acc="$(grep -rlsE '"body": ?"ACCEPTED' "$d/inbox" "$d/archive" 2>/dev/null | head -1 || true)"
  hint=working
  (( sil >= GC_SILENT_AGE )) && hint=silent
  [[ -n "$acc" ]] && hint="accepted (done?)"
  why="$(spl_gc_frozen "$id")" && hint="waits for its turn: frozen, no RELEASE yet, not stuck, scan only ($why)"
  why="$(spl_gc_standing "$id")" && hint="standing seat, never done ($why)"
  why="$(spl_gc_pane_seat "$id")" && hint="idle by design: an owner pane seat, not stuck, scan only ($why)"
  echo "== $id@$GC_BOX pane=$pane $role hint=$hint"
  echo "   issue: $(cat "$d/lifetime/issue" 2>/dev/null || echo -)  brief: $(head -1 "$d/lifetime/brief.md" 2>/dev/null | cut -c1-120 || true)"
  echo "   heartbeat: state=$st silent=${sil}s tool=$tool api_error=$(cut -c1-120 <<<"$err")"
  echo "   last commit: $( [[ -n "$cm" ]] && echo "$(( GC_NOW - ${cm%% *} ))s ago ${cm#* }" | cut -c1-140 || echo -)  worktree: ${wt:--}"
  echo "   last post: ${post:--} ($pa ago)  inbox: $(ls "$d/inbox" 2>/dev/null | wc -l) unread"
  echo "   gc: $(spl_gc_poked_line "$id")"
  spl_gc_pane_text "$pane" -12 | grep -v '^[[:space:]]*$' | tail -n 5 | cut -c1-160 | sed 's/^/   | /' || true
}

spl_gc_poked_line() {
  local t p r
  if read -r t p r _ 2>/dev/null < "$GC_DIR/$1.poked"; then echo "poked $(( GC_NOW - t ))s ago in $r (progress then: $p)"; else echo "not poked"; fi
}

# A human hold on <id>, or nothing.
spl_gc_human() { spl_rotate_human_hold "$1" "$GC_NOW"; }

# ---- one agent ---------------------------------------------------------------

spl_gc_refuse() { spl_gc_log "REFUSED $1 $2: $3"; echo "REFUSED $1 $2: $3"; return 4; }

spl_gc_step() {
  local cmd="$1" id="${AGENT_ID:-}" box="" why
  [[ "$id" == *@* ]] && box="${id#*@}"
  id="${id%@*}"
  [[ "$id" =~ ^[acgqm]-[0-9]{3}$ ]] || { do_log "FATAL AGENT_ID must be an agent id (c-NNN), got: '${AGENT_ID:-}'"; return 1; }
  if [[ -n "$box" ]] && ! spl_gc_this_box "$box"; then spl_gc_other_box "$cmd" "$id" "$box"; return; fi
  if [[ -z "$(spl_gc_pane_of "$id")" ]]; then
    why="$(spl_windowless_why "$id")" || why="not an agent of this box"
    spl_gc_log "NONE $cmd $id: $why"; echo "NONE $id: $why"; return 3
  fi
  if [[ "$cmd" == begin ]]; then spl_gc_begin "$id"; return; fi
  spl_gc_cap "$cmd" "$id" || return
  if spl_is_role_seat "$id"; then spl_gc_refuse "$cmd" "$id" "a role seat: rotation and the watchdog own it"; return; fi
  local h; h="$(spl_gc_human "$id")"
  [[ -z "$h" ]] || { spl_gc_refuse "$cmd" "$id" "$h"; return; }
  if why="$(spl_gc_pane_seat "$id")"; then
    spl_gc_refuse "$cmd" "$id@$GC_BOX" "an owner pane seat, idle by design: it waits for the owner in its pane and may not post ($why)"; return
  fi
  if why="$(spl_gc_frozen "$id")"; then
    spl_gc_refuse "$cmd" "$id@$GC_BOX" "waits for its turn: no RELEASE from the dispatch holder yet ($why)"; return
  fi
  if [[ "$cmd" == close-ask ]] && why="$(spl_gc_standing "$id")"; then
    spl_gc_refuse "$cmd" "$id@$GC_BOX" "a standing seat is never done: no close proposal ($why)"; return
  fi
  case "$cmd" in
    poke) spl_gc_poke "$id" ;;
    restart) spl_gc_restart "$id" ;;
    close-ask) spl_gc_close_ask "$id" ;;
  esac
}

# ---- whose seat, and seats idle by design (SPL-5317) ---------------------------

# 0 when BOX names this box (its tag or its machine).
spl_gc_this_box() { [[ "$1" == "$GC_BOX" || "$1" == "$ROTATE_BOX" ]]; }

# AGENT_ID=<id>@<other box>: refused, never stripped to this box's <id>. One id
# can be two seats: on 11-11 one box's GC (pass 20261111T0100Z) poked
# c-507 there, a different seat, about a FAIL relayed to c-507@sat.
spl_gc_other_box() {  # CMD ID BOX
  local here="no $2 on this box"
  [[ -n "$(spl_gc_pane_of "$2")" ]] && here="$2@$GC_BOX here is a different seat, not touched"
  spl_gc_refuse "$1" "$2@$3" "a seat of box $3, not of this box $GC_BOX ($here): its own box's GC judges it"
}

spl_gc_brief() { printf '%s' "$SPOOL_ROOT/$1/lifetime/brief.md"; }

# The brief line that makes ID an owner pane seat (it answers the owner in its
# pane and may not post unless the owner says so), else rc 1. 11-11: a box's
# GC told the owner's pane seat c-004 it "looks stuck" and to post its questions.
spl_gc_pane_seat() {
  local q
  q="$(grep -m1 -oiE "[^.]*\b(do not|don't|never|must not) post\b[^.]*\b(unless|until|without)\b[^.]*\bowner\b[^.]*|[^.]*\bpost\b[^.]*\bonly when the owner\b[^.]*" "$(spl_gc_brief "$1")" 2>/dev/null)" || return 1
  q="$(sed -E 's/^[[:space:]*-]+//' <<<"$q")"
  printf '%s\n' "${q:0:160}"
}

# The LAND FREEZE line of ID's brief while ID waits for its turn to land, else
# rc 1 (SPL-9426: on 12-24 a pass told a frozen lander to rebase and land). The
# wait ends with a RELEASE in ID's mailbox, not older than the brief, from a
# dispatch seat (002 or 003: the lease moves between them; 001's RELEASE GO is
# only a check). The body opens with RELEASE, after at most the sender's own
# "<id>, dispatch holder:"; "HOLD, no RELEASE yet" and "RELEASE ORDER" are none.
# Any task counts: 5 of 20 real ones came on another task than the lander's.
spl_gc_frozen() {
  local b line t0 f d="$SPOOL_ROOT/$1"
  b="$(spl_gc_brief "$1")"
  line="$(grep -m1 '^LAND FREEZE' "$b" 2>/dev/null)" || return 1
  t0="$(stat -c %Y "$b" 2>/dev/null || echo 0)"
  while IFS= read -r f; do
    TZ=UTC jq -e --argjson t0 "$t0" '(.from | test("^[acgmoq]-00[23](@|$)")) and (.ts | sub("[.][0-9]+"; "") | fromdateiso8601) >= $t0
      and (.body | test("^([acgmoq]-00[23][@ ,(][^:]*: *)?RELEASE(?! (ORDER|NOTES))([ ,.:(]|$)"))' "$f" >/dev/null 2>&1 && return 1
  done < <(grep -rlsw --include='*.json' RELEASE "$d/inbox" "$d/archive" || true)
  printf '%s\n' "${line:0:160}"
}

# The marker that makes ID a standing seat, else rc 1: spl_seat_standing
# (spl-lane-rotate.func.sh), the one rule the lane rotation and the watchdog
# read too (SPL-5577). 11-11: the GC asked to close the standing c-981 as
# "done and idle".
spl_gc_standing() {
  declare -F spl_seat_standing >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-rotate.func.sh"
  spl_seat_standing "$1"
}

# Every agent GC_HINT names carries its box (<id>@<box>): a bare id is read on
# whichever box the reader sits. A hint about the poked id at another box is
# about that seat, never this one's.
spl_gc_hint_ids() {
  local id="$1" bare tok
  bare="$(grep -oP '(?<![@\w-])[acgqm]-[0-9]{3}(?![@\w])' <<<"$GC_HINT" | sort -u | tr '\n' ' ' || true)"
  [[ -z "$bare" ]] || { spl_gc_refuse poke "$id@$GC_BOX" "GC_HINT names ${bare% } with no box: write each agent as <id>@<box>"; return; }
  for tok in $(grep -oE "\b$id@[a-z0-9][a-z0-9-]*" <<<"$GC_HINT" | sort -u || true); do
    spl_gc_this_box "${tok#*@}" && continue
    spl_gc_refuse poke "$id@$GC_BOX" "GC_HINT is about $tok, a seat of another box: this poke would reach $id@$GC_BOX, a different seat"; return
  done
}

# The clock of the owner's cap: <gc>/cur "<id> <epoch>"; the agent before is
# closed with its time (OVER past the cap).
spl_gc_begin() {
  local id="$1" d="$SPOOL_ROOT/$1" f
  spl_gc_end_cur
  echo "$id $GC_NOW" > "$GC_DIR/cur"
  spl_gc_log "BEGIN $id"
  echo "BEGIN $id: ${GC_AGENT_CAP}s, until $(date -u -d "@$(( GC_NOW + GC_AGENT_CAP ))" +%TZ); then begin the next agent"
  echo "issue: $(cat "$d/lifetime/issue" 2>/dev/null || echo -)  brief: $d/lifetime/brief.md"
  echo "api_error: $(jq -c '.api_error' "$d/heartbeat.json" 2>/dev/null || echo -)"
  for f in heartbeat.log hook.err lifetime/handoff.err; do
    [[ -s "$d/$f" ]] && { echo "--- $f"; tail -n 3 "$d/$f" | cut -c1-200; }
  done
  echo "--- last posts"
  ls -t "$d/outbox" 2>/dev/null | sed -n 1,2p | while read -r f; do jq -r --arg b "$GC_BOX" '"\(.ts) \(.kind) to \(.to | if test("@") then . else "\(.)@\($b)" end) task \(.task_id): \(.body)"' "$d/outbox/$f" 2>/dev/null | cut -c1-300; done || true
  echo "--- pane"
  spl_gc_pane_text "$(spl_gc_pane_of "$id")" -30 | grep -v '^[[:space:]]*$' | tail -n 15 | cut -c1-200 || true
}

spl_gc_end_cur() {
  local cid ct el
  read -r cid ct 2>/dev/null < "$GC_DIR/cur" || return 0
  [[ "$ct" =~ ^[0-9]+$ ]] || return 0
  el=$(( GC_NOW - ct ))
  if (( el > GC_AGENT_CAP )); then spl_gc_log "END $cid ${el}s OVER the ${GC_AGENT_CAP}s cap"; else spl_gc_log "END $cid ${el}s"; fi
  rm -f "$GC_DIR/cur"
}

spl_gc_cap() {
  local cmd="$1" id="$2" cid ct el
  read -r cid ct 2>/dev/null < "$GC_DIR/cur" || { spl_gc_refuse "$cmd" "$id" "begin it first (GC_CMD=begin)"; return; }
  [[ "$cid" == "$id" ]] || { spl_gc_refuse "$cmd" "$id" "the agent begun is $cid: begin $id first"; return; }
  el=$(( GC_NOW - ct ))
  (( el <= GC_AGENT_CAP )) || { spl_gc_refuse "$cmd" "$id" "CAP ${el}s > ${GC_AGENT_CAP}s on this agent: move on"; return; }
}

spl_gc_send() {  # TO TASK BODY
  if [[ "$GC_DRY" == 1 ]]; then echo "PLAN note to $1 on $2: $3"; return 0; fi
  local rc=0
  bash "$GC_SEND" --from "$GC_FROM" --to "$1" --kind note --task "$2" --body "$3" >/dev/null 2>&1 7>&- || rc=$?
  (( rc < 10 && rc != 2 ))
}

# ---- the report addressee -------------------------------------------------------

# A lease holder "<holder> <age s>" as <ID>@<box> (a bare id is this box's),
# or nothing when there is none: none, none@unreachable, no age, or older
# than LEASE_STALE (the lease's own failover threshold).
spl_gc_fresh_holder() {
  local h="${1:-}" age="${2:-}"
  [[ -n "$h" && "$h" != none && "$h" != none@* && "$h" != unknown:* ]] || return 0
  [[ "$age" =~ ^[0-9]+$ ]] && (( age <= LEASE_STALE )) || return 0
  [[ "$h" == *@* ]] || h="$h@$ROTATE_BOX"
  printf '%s' "$h"
}

# The orch lease holder: lease.orch while fresh, else lease.conf LEASE_ORCH
# (role seat 001) at this box.
spl_gc_orch_holder() {
  local h="" t="" o
  if [[ -r "$LEASE_DIR/lease.orch" ]]; then read -r h t < "$LEASE_DIR/lease.orch" || true; fi
  [[ "$t" =~ ^[0-9]+$ ]] || t=$(( GC_NOW + 1 ))
  o="$(spl_gc_fresh_holder "$h" "$(( GC_NOW - t ))")"
  [[ -n "$o" ]] || o="$(spl_role_seat 1 || true)"
  [[ -z "$o" || "$o" == *@* ]] || o="$o@$ROTATE_BOX"
  printf '%s' "${o:-orchestrator}"
}

# GC_TO: the addressee of the summary and the close-asks, read at send time
# (the night of 10-13 a fixed c-001 sat on a limit dialog and nobody read the
# GC). GC_TO_NOTE is set when it is the fallback, and goes into the line.
spl_gc_report_to() {
  local h="" a=""
  GC_TO_NOTE=""
  if [[ -n "$GC_REPORT_TO" ]]; then GC_TO="$GC_REPORT_TO"; return 0; fi
  read -r h a < <(LEASE_NOW="$GC_NOW" spl_lease_show) || true
  GC_TO="$(spl_gc_fresh_holder "$h" "$a")"
  [[ -z "$GC_TO" ]] || return 0
  GC_TO="$(spl_gc_orch_holder)"
  if [[ "${h:-none}" == none ]]; then a="no dispatch lease"; else a="dispatch lease $h ${a}s old > ${LEASE_STALE}s"; fi
  GC_TO_NOTE="$a: sent to the orch lease holder $GC_TO"
  spl_gc_log "REPORT-TO $GC_TO_NOTE"
}

spl_gc_rid() { local r; read -r _ _ _ r 2>/dev/null < "$GC_DIR/run" || true; echo "${r:-${GC_RUN_ID:-manual}}"; }

spl_gc_progress() { jq -r '.progress_ts // "-"' "$SPOOL_ROOT/$1/heartbeat.json" 2>/dev/null || echo -; }

# "<pane>:<hash of its last 30 lines>" of <id>, the poke's second witness
# when the heartbeat has no progress field.
spl_gc_screen() {
  local pane h
  pane="$(spl_gc_pane_of "$1")"
  h="$(spl_gc_pane_text "$pane" -30 | md5sum | cut -c1-12 || true)"
  echo "${pane:--}:${h:--}"
}

# What moved since the poke at T (SEEN: the screen then), or nothing: the
# pane changed or is another one, or the agent posted, acked or started a
# session (outbox, archive, lifetime/session.json newer than T).
spl_gc_moved() {  # ID T SEEN
  local id="$1" t="$2" seen="$3" now f d="$SPOOL_ROOT/$1"
  now="$(spl_gc_screen "$id")"
  if [[ -n "$seen" && "$seen" != "$now" ]]; then echo "the pane changed ($seen -> $now)"; return 0; fi
  f="$(find "$d/outbox" "$d/archive" "$d/lifetime/session.json" -maxdepth 1 -type f -newermt "@$t" -print -quit 2>/dev/null || true)"
  [[ -z "$f" ]] || echo "${f#"$d/"} is newer"
}

spl_gc_poke() {
  local id="$1" rid t _p r
  [[ -n "${GC_HINT:-}" ]] || { do_log "FATAL GC_HINT is required: what the agent should try (its issue, its last error)"; return 1; }
  rid="$(spl_gc_rid)"
  if read -r t _p r _ 2>/dev/null < "$GC_DIR/$id.poked" && [[ "$r" == "$rid" ]]; then
    spl_gc_refuse poke "$id" "already poked in this pass"; return
  fi
  spl_gc_hint_ids "$id" || return
  spl_gc_send "$id" "gc-$id" "GC ($GC_BOX, $rid) to $id@$GC_BOX: you look stuck. $GC_HINT -- If you are working, carry on; if not, act on this or reply on this task." ||
    { spl_gc_log "FAIL poke $id@$GC_BOX: not delivered"; echo "FAIL poke $id@$GC_BOX: not delivered"; return 1; }
  [[ "$GC_DRY" == 0 ]] && echo "$GC_NOW $(spl_gc_progress "$id") $rid $(spl_gc_screen "$id")" > "$GC_DIR/$id.poked"
  spl_gc_log "POKE $id@$GC_BOX: $(cut -c1-200 <<<"$GC_HINT")"
  echo "POKE $id@$GC_BOX"
}

spl_gc_restart() {
  local id="$1" t p r seen now_p ev mv
  read -r t p r seen _ 2>/dev/null < "$GC_DIR/$id.poked" || { spl_gc_refuse restart "$id" "never poked: poke first, restart on a later pass"; return; }
  (( GC_NOW - t >= GC_POKE_WAIT )) || { spl_gc_refuse restart "$id" "poked $(( GC_NOW - t ))s ago (< ${GC_POKE_WAIT}s): restart on a later pass"; return; }
  now_p="$(spl_gc_progress "$id")"
  if [[ "$now_p" != "$p" ]] && (( $(spl_gc_epoch "$now_p") > t )); then
    rm -f "$GC_DIR/$id.poked"
    spl_gc_log "MOVED $id: progress $now_p after the poke: no restart"
    echo "MOVED $id: progress since the poke ($now_p): no restart"; return 3
  fi
  ev="gc $(spl_gc_rid): poked in $r at $(date -u -d "@$t" +%FT%TZ), no heartbeat progress since ($now_p)"
  # Unknown progress (agy writes none) is no evidence of none: on 10-17 the
  # GC restarted idle agy seats a-240, a-235 and a-520 (twice) on "(-)".
  if [[ "$p" == - || "$now_p" == - ]]; then
    mv="$(spl_gc_moved "$id" "$t" "$seen")"
    if [[ -n "$mv" ]]; then
      rm -f "$GC_DIR/$id.poked"
      spl_gc_log "MOVED $id: progress unknown (-), $mv since the poke: no restart"
      echo "MOVED $id: progress unknown (-), $mv since the poke: no restart"; return 3
    fi
    ev="gc $(spl_gc_rid): poked in $r at $(date -u -d "@$t" +%FT%TZ), progress unknown (-); pane ${seen:-not seen} and spool unchanged since"
  fi
  if [[ "$GC_DRY" == 1 ]]; then echo "PLAN restart $id CAUSE=gc: $ev"; return 0; fi
  # shellcheck disable=SC2086 # a command line, split on purpose
  ( ID="$id" CAUSE=gc WD_EVIDENCE="$ev" DRY_RUN=0 setsid ${GC_RESTART_CMD:-$GC_RUN -a do_spl_agent_restart} \
      >> "$GC_DIR/restart.$id.out" 2>&1 < /dev/null 7>&- & )
  rm -f "$GC_DIR/$id.poked"
  spl_gc_log "RESTART $id: $ev (do_spl_agent_restart, log $GC_DIR/restart.$id.out)"
  echo "RESTART $id (detached; log $GC_DIR/restart.$id.out)"
}

# spl_gc_landed_check ID: GC_WHY that claims a landing ("on master", "on
# origin/master", "landed", anywhere in it) is checked: after one fetch, every
# 7-40 hex token in it that resolves to a commit must be an ancestor of
# origin/master, else the close-ask is refused. A token that is no commit (an
# 8-hex msg id) is not a sha. Two false "<sha> is on master" asks, 10-24.
spl_gc_landed_check() {
  local id="$1" repo tok head fetched=0
  grep -qiE 'on (origin/)?master|landed' <<<"$GC_WHY" || return 0
  repo="${GC_REPO:-$(git -C "$SPL_GC_RUN_DIR" rev-parse --show-toplevel 2>/dev/null || true)}"
  for tok in $(grep -oiE '\b[0-9a-f]{7,40}\b' <<<"$GC_WHY" | sort -u || true); do
    if (( fetched == 0 )); then
      fetched=1
      git -C "$repo" fetch -q origin master 2>/dev/null || spl_gc_log "WARN close-ask $id: fetch failed, checking the last fetched origin/master"
    fi
    git -C "$repo" rev-parse --verify --quiet "$tok^{commit}" >/dev/null 2>&1 || continue
    git -C "$repo" merge-base --is-ancestor "$tok" origin/master 2>/dev/null && continue
    head="$(git -C "$repo" rev-parse --short origin/master 2>/dev/null || echo unknown)"
    spl_gc_refuse close-ask "$id" "GC_WHY says $tok landed, but it is not on origin/master ($head): check it with git merge-base --is-ancestor $tok origin/master"
    return
  done
}

spl_gc_close_ask() {
  local id="$1" t
  [[ -n "${GC_WHY:-}" ]] || { do_log "FATAL GC_WHY is required: why $id looks done and idle"; return 1; }
  if read -r t 2>/dev/null < "$GC_DIR/$id.closeask" && [[ "$t" =~ ^[0-9]+$ ]] && (( GC_NOW - t < GC_CLOSE_ASK_EVERY )); then
    spl_gc_refuse close-ask "$id" "asked $(( GC_NOW - t ))s ago"; return
  fi
  spl_gc_landed_check "$id" || return
  local body orch
  body="GC ($GC_BOX, $(spl_gc_rid)): $id@$GC_BOX looks done and idle: $GC_WHY. Close it if you agree."
  spl_gc_report_to
  spl_gc_send "$GC_TO" "gc-$id" "$body${GC_TO_NOTE:+ -- $GC_TO_NOTE}" ||
    { spl_gc_log "FAIL close-ask $id to $GC_TO: not delivered"; echo "FAIL close-ask $id to $GC_TO: not delivered"; return 1; }
  orch="$(spl_gc_orch_holder)"
  if [[ -z "$GC_REPORT_TO" && "$orch" != "$GC_TO" ]]; then
    spl_gc_send "$orch" "gc-$id" "cc (sent to the dispatch lease holder $GC_TO): $body" ||
      spl_gc_log "FAIL close-ask cc $id to $orch: not delivered"
  fi
  [[ "$GC_DRY" == 0 ]] && echo "$GC_NOW" > "$GC_DIR/$id.closeask"
  spl_gc_log "CLOSE-ASK $id to $GC_TO: $(cut -c1-200 <<<"$GC_WHY")"
  echo "CLOSE-ASK $id"
}

# ---- end of the pass -------------------------------------------------------------

spl_gc_done() {
  local rid t pane v
  [[ -n "${GC_SUMMARY:-}" ]] || { do_log "FATAL GC_SUMMARY is required: one line for the dispatch lease holder"; return 1; }
  rid="$(spl_gc_rid)"
  [[ "$GC_DRY" == 0 ]] && spl_gc_end_cur
  read -r t pane v _ 2>/dev/null < "$GC_DIR/run" || true
  spl_gc_report_to
  spl_gc_send "$GC_TO" "gc-$GC_BOX" "GC $GC_BOX $rid (${v:-?}): $GC_SUMMARY${GC_TO_NOTE:+ -- $GC_TO_NOTE}" || spl_gc_log "FAIL summary to $GC_TO: not delivered"
  [[ "$GC_DRY" == 1 ]] && { echo "PLAN close ${pane:-?} ($GC_WIN)"; return 0; }
  spl_gc_log "DONE $rid to $GC_TO: $(cut -c1-300 <<<"$GC_SUMMARY")"
  echo "DONE $rid: the window closes"
  [[ -n "$(spl_gc_live_pane "${pane:-}")" ]] || return 0
  if [[ "${GC_CLOSE_DELAY:-5}" == 0 ]]; then
    spl_gc_tmux kill-window -t "$pane" >/dev/null 2>&1 || true
  else
    spl_gc_tm
    ( setsid bash -c 'sleep "$1"; shift; "$@" kill-window -t "$0"' "$pane" "${GC_CLOSE_DELAY:-5}" "${GC_TM[@]}" >/dev/null 2>&1 < /dev/null 7>&- & )
  fi
}

spl_gc_status() {
  local t pane v r
  if read -r t pane v r 2>/dev/null < "$GC_DIR/run"; then
    echo "last pass: $r $v $pane, $(( GC_NOW - t ))s ago, $( [[ -n "$(spl_gc_live_pane "$pane")" ]] && echo alive || echo closed)"
  else
    echo "no GC pass on this box yet"
  fi
  echo "slots: $(tr '\n' ';' <<<"$GC_SLOTS") fallback $GC_FALLBACK"
  tail -n 15 "$GC_LOG" 2>/dev/null || true
}
