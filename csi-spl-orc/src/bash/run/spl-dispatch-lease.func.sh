#!/bin/bash
#------------------------------------------------------------------------------
# @description The dispatcher heartbeat lease (SPEC-spool-fleet-roles.md
# @description section 4): exactly one dispatcher holds the lease and
# @description dispatches. LEASE_CMD picks the verb:
# @description   show   - print "<holder> <age-seconds>"
# @description   renew  - loop: every LEASE_PERIOD s, while a live (and not
# @description            stalled: usage-limit/login pane, CLE-77935, or a
# @description            dismissable modal such as "Teach auto mode about
# @description            your environment?") claude process carries
# @description            SPOOL_AGENT_ID=<master>, write
# @description            "<master> <epoch>". It follows the master BY ID,
# @description            so a relaunched master is picked up with no manual
# @description            step; no live master process = no renewal
# @description   watch  - loop: promote the failover once the lease is older
# @description            than LEASE_STALE s (never a failover with no live
# @description            process), keep it fresh in the failover's name, and
# @description            send STANDBY once the master renews again
# @description   ensure - start renew + watch when they are not running
# @description            (idempotent; the desk reconcile cron calls it every
# @description            tick, which is what brings them back after a reboot)
# @description   stop   - stop the loops this action started
# @description   fleet  - loop (FLEET MODE, CLE-77911): ONE lease per role across
# @description            every machine of a fleet, held on the hub (spool lease,
# @description            compare-and-set). Each tick, for role orch and dispatch:
# @description            this machine's candidate (orch: LEASE_ORCH; dispatch:
# @description            LEASE_MASTER, else LEASE_FAILOVER - the local order) renews
# @description            when this machine holds it, takes it when the holder is
# @description            silent > LEASE_STALE s on the hub's clock, and takes it
# @description            back from a machine later in LEASE_PRIORITY (handback; it
# @description            names itself locally, and tells its seat ACTIVE, one
# @description            LEASE_PERIOD later, once the old holder's box has read it).
# @description            The result is mirrored into <dir>/lease (dispatch) and
# @description            <dir>/lease.orch as "<ID>@<box> <epoch>" (ids 001-003
# @description            exist on every box, so the box is always there); every holder
# @description            change is logged once and told to the agents it moves.
# @description            ensure runs fleet INSTEAD of renew + watch when lease.conf
# @description            sets LEASE_FLEET. The holder machine also copies each
# @description            won write into every other tenant its desk box is
# @description            pinned in (spec 059 S5: the hub routes a role's post
# @description            from the post's own tenant's row).
# @description Every transition is written ONCE to <dir>/lease.log and sent
# @description as a spool note to the failover and the orchestrator.
# @description The ids come from LEASE_MASTER / LEASE_FAILOVER / LEASE_ORCH,
# @description else from <dir>/lease.conf (KEY=value lines, never sourced).
# @description ensure does nothing while lease.conf is absent: that file is
# @description the opt-in, so a box without dispatchers starts no loop.
# @param LEASE_CMD (required) - show, renew, watch, ensure or stop
# @param SPOOL_ROOT (optional) - default /var/spool-hub; the lease dir is <root>/dispatch
# @param LEASE_MASTER (optional) - the master's agent id (else lease.conf)
# @param LEASE_FAILOVER (optional) - the failover's agent id (else lease.conf)
# @param LEASE_ORCH (optional) - the orchestrator told of every transition (else lease.conf)
# @param LEASE_PERIOD (optional) - seconds between ticks, default 60
# @param LEASE_STALE (optional) - seconds of silence before a failover, default 180
# @param LEASE_UNREACHABLE_RETRY (optional) - fleet mode: seconds between ticks while a hub call fails, default 10 (at most LEASE_PERIOD)
# @param LEASE_HUB_TIMEOUT (optional) - fleet mode: seconds one hub lease call may take, default 12; LEASE_HUB_TRIES (default 2) tries a "hub unreachable" or timed-out call, LEASE_HUB_RETRY_SLEEP (default 2 s) apart; every try is a line in <spool root>/dispatch/dial.log (SPL-2246)
# @param LEASE_FLEET (optional) - fleet mode: the fleet's name on the hub (else lease.conf)
# @param LEASE_KEEP (optional) - fleet mode (SPL-5339): 0 turns off the keeper that renews this machine's held row between slow ticks (off under SPOOL_TEST=1 or LEASE_HUB_CMD unless 1); LEASE_KEEP_EVERY (30 s) between its passes, LEASE_KEEP_AFTER (1.5 x LEASE_PERIOD) the own-write age it renews at, LEASE_KEEP_MAX (2 x LEASE_STALE) the tick-judgement age past which it stops
# @param LEASE_MACHINE (optional) - fleet mode: this machine's box, default its desk box id (spl_desk_box_default)
# @param LEASE_PRIORITY (optional) - fleet mode: machines, comma-separated, preferred first
# @param LEASE_PRIORITY_ORCH / LEASE_PRIORITY_DISPATCH (optional) - fleet mode: that role's own machine ranking, same form as LEASE_PRIORITY (env or lease.conf); unset = LEASE_PRIORITY
# @param LEASE_UNREAD_MAX (optional) - fleet mode: an orchestrator idle while an inbox message newer than its last transcript write is older than this many s is stuck, no candidate (take-over condition 2), default 600, 0 = off
# @param LEASE_OWNER_CMD (optional) - fleet mode: replaces the one ops-channel notice per orch take-over (do_spl_fleet_notice; never a DM to the owner, SPL-2584)
# @param LEASE_MIRROR_TENANTS (optional) - fleet mode: the tenants the holder copies the lease into, space-separated (default: every tenant this machine's desk box is pinned in, minus LEASE_TENANT and the test workspaces); LEASE_MIRROR_TIMEOUT (default 10 s) bounds each copy call
# @param LEASE_ORCH_FALLBACK / LEASE_DISPATCH_FALLBACK (optional) - fleet mode (SPL-2544): the VENDORS, comma-separated, the role's seat (LEASE_ORCH / LEASE_MASTER) switches to IN PLACE when no seat of the role can act (do_spl_role_failover); default LEASE_VENDOR_ORDER; a legacy id list (g-001,a-001) reads as its letters' vendors; none = off (env or lease.conf)
# @param LEASE_VENDOR_ORDER (optional) - fleet mode: the vendors, best first, default claude,grok,agy,claude2 (owner: "the order is claude -> grok -> agy"; claude2 = claude under the second login, SPL-2943); a holder of a better vendor outranks any machine rank (env or lease.conf)
# @param LEASE_FALLBACK_WAIT (optional) - fleet mode: a seat switches to the next vendor (and a seat of a worse vendor takes a role) only when the holder has been silent LEASE_STALE + this many s per step down the vendor order (grok 1x, agy 2x), so an able claude seat on any box takes it first; default 60 (env or lease.conf)
# @param LEASE_ROLE_SWITCH (optional) - fleet mode: 0 turns the in-place vendor switch off; LEASE_SWITCH_RETRY (default 120 s) between two launches for one seat; LEASE_SWITCH_RUN (tests) replaces ./run, LEASE_SWITCH_SYNC=1 runs it in the foreground; off under SPOOL_TEST=1 or a fake LEASE_PROC_ROOT unless LEASE_SWITCH_RUN is set
# @param LEASE_SILENT_ALERT (optional) - fleet mode (SPL-7377): seconds a role may go unrenewed before the NO-LOCAL alert no longer waits for a box whose seat looks able; default LEASE_STALE + 2 LEASE_FALLBACK_WAIT per vendor + 2 LEASE_PERIOD (780)
# @param LEASE_ROSTER_MAX_AGE (optional) - fleet mode: seconds after which the lease desk's roster cache (.hub/roster.json) no longer says which box has a role seat, default 900; LEASE_ROSTER_CMD (tests) prints the roster instead
# @param LEASE_FALLBACK_BOXES (optional) - fleet mode (SPL-7873): the last-rank boxes, comma-separated: a listed box takes a role only when no box outside the list renews it (whatever the vendor tiers), a stale role only past every vendor step of the others, and hands it back to any other box after LEASE_HOLDDOWN; default none (env or lease.conf)
# @param LEASE_HOLDDOWN (optional) - fleet mode: a rank handback waits until this machine's candidate has been able this many s without a break (spec 092), default 300, 0 = at once
# @param LEASE_INTERMITTENT (optional) - fleet mode: boxes, comma-separated, that lose power routinely (a laptop): a listed box never hands back by rank, it takes a role only when empty or stale (env or lease.conf)
# @param LEASE_DESK_GATE / LEASE_DESK_DIR (optional) - fleet mode: 0 turns off the desk gate of the dispatch role (spec 092 FR-002); LEASE_DESK_DIR replaces the desk dir it reads (default <state>/desk/LEASE_TENANT/LEASE_DESK_BOX)
# @param LEASE_HEALTH (optional) - fleet mode: 0 turns off the beat-health demotion (t1 3cfc236e): a box whose hub beats are degraded, or were within the hold-down (cnf env.box.health, lib/bash/funcs/spl-box-health.func.sh), ranks last for both roles; LEASE_HEALTH_TTL (default 60 s) is how often the beats are read; LEASE_BEATS_CMD (tests) replaces the read (with the LEASE_HUB_CMD stub and no LEASE_BEATS_CMD there is none)
# @param SPL_DESK_AS_CMD (optional) - fleet mode: the hop to the owner of a moved lease desk (default sudo -n -u; spl_desk_moved_to reads it too)
# @param LEASE_HOP_TIMEOUT (optional) - fleet mode: seconds one locate or read through that hop may take (default 5; a good one takes 36..550 ms)
# @param LEASE_ALERT (optional) - fleet mode: 0 turns off the bench alert (t1 3cfc236e): one line in LEASE_TENANT's #alerts when a box is benched (beats degraded) or back (healthy for the hold-down), posted by one box only (the first healthy box of the orch order that is not the box itself); LEASE_ALERT_CMD (tests) replaces the post and the edit (LEASE_ALERT_OP=post|edit, LEASE_ALERT_MSG), the text on stdin
# @param LEASE_ALERT_DEBOUNCE_S (optional) - fleet mode: seconds a box must stay benched before its bench is posted, default 300; the back edits that post (SPL-5687)
# @param LEASE_ALERT_ESCALATE_S (optional) - fleet mode: seconds benched before ONE more post about it, default 3600, 0 = never (SPL-5687)
# @param LEASE_BENCH_PAGE (optional) - fleet mode: 0 turns off the bench page (SPL-8042, do_spl_bench_page: a box benched 15+ min pages the owner by mail and #alerts, hourly, one back line), default 1, 0 under SPOOL_TEST=1
# @param LEASE_BENCH_PAGE_TIMEOUT (optional) - seconds one bench page run may take, default 300
# @param LEASE_ENV / LEASE_TENANT / LEASE_DESK_BOX (optional) - fleet mode: the hub env, the tenant holding the lease, the pinned desk box whose key signs the calls (default spl_desk_box_default: SPOOL_DESK_BOX, else box-desk)
# @example LEASE_CMD=show ./run -a do_spl_dispatch_lease
# @example LEASE_CMD=ensure ./run -a do_spl_dispatch_lease
# @example LEASE_CMD=watch LEASE_MASTER=CLE-002 LEASE_FAILOVER=CLE-003 ./run -a do_spl_dispatch_lease
# @example LEASE_CMD=fleet-show ./run -a do_spl_dispatch_lease
#------------------------------------------------------------------------------
# this machine's desk box id (specs/058), also when sourced on its own
declare -F spl_desk_box_default >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-desk-box.func.sh"
# the desk paths (spl_desk_dir, spl_desk_glob) follow the desk user, also when sourced on its own
declare -F spl_desk_glob >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-cloud-cnf.func.sh"
# a desk moved to its desk user (spl_fleet_desk_at), also when sourced on its own
declare -F spl_desk_moved_to >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-desk-moved.func.sh"
# the role seat list (SPL_ROLE_SEAT_RX), its one home
[[ -n "${SPL_ROLE_SEAT_RX:-}" ]] ||
  source "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib/spool-env.inc.sh"
SPL_BOX_HEALTH_SRC="${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-box-health.func.sh"
declare -F spl_box_health_verdicts >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-box-health.func.sh"

do_spl_dispatch_lease() {
  spl_lease_init || return 1
  case "${LEASE_CMD:-}" in
    show)   spl_lease_show ;;
    renew)  spl_lease_ids master || return 1; spl_lease_loop renew ;;
    watch)  spl_lease_ids master failover orch || return 1; spl_lease_loop watch ;;
    ensure) spl_lease_ensure ;;
    stop)   spl_lease_stop ;;
    fleet)  spl_lease_ids master failover orch && spl_fleet_ids || return 1; spl_fleet_hub_init || return 1; spl_lease_loop fleet ;;
    fleet-show) spl_fleet_ids || return 1; spl_fleet_hub_init || return 1; spl_fleet_show ;;
    *) do_log "FATAL LEASE_CMD must be show, renew, watch, fleet, fleet-show, ensure or stop, got: '${LEASE_CMD:-}'"; return 1 ;;
  esac
}

# The lease dir and its files ("ro": do not create the dir); LEASE_NOW (an epoch) and LEASE_PROC_ROOT (a
# fake /proc) exist for the tests only.
spl_lease_init() {
  LEASE_DIR="${SPOOL_ROOT:-/var/spool-hub}/dispatch"
  LEASE_FILE="$LEASE_DIR/lease"
  LEASE_LOG="$LEASE_DIR/lease.log"
  LEASE_CONF="$LEASE_DIR/lease.conf"
  LEASE_PERIOD="${LEASE_PERIOD:-60}"
  LEASE_STALE="${LEASE_STALE:-180}"
  [[ "$LEASE_PERIOD" =~ ^[1-9][0-9]*$ && "$LEASE_STALE" =~ ^[1-9][0-9]*$ ]] ||
    { do_log "FATAL LEASE_PERIOD and LEASE_STALE must be positive integers"; return 1; }
  [[ "${1:-}" == ro ]] && return 0
  mkdir -p "$LEASE_DIR" || { do_log "FATAL cannot create $LEASE_DIR"; return 1; }
}

# The test workspaces nobody dispatches to or sweeps: ONE list, shared by
# do_spl_unanswered_sweep and the dispatch actions. The ids in
# SWEEP_SKIP_TENANTS (default e2e) plus <spool root>/dispatch/test-workspaces
# (one id per line, # comments), printed space-separated.
spl_test_workspaces() {
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/test-workspaces"
  # shellcheck disable=SC2086 # a space-separated list, split on purpose
  { printf '%s\n' ${SWEEP_SKIP_TENANTS-e2e}; [[ -f "$f" ]] && sed 's/#.*//' "$f"; } |
    tr -s ' \t' '\n\n' | grep -E '^[A-Za-z0-9_-]+$' | sort -u | tr '\n' ' '
}

# 0 when workspace <id> is a test one: on that list, or its id matches
# SWEEP_SKIP_RE (the sweep's default).
spl_test_workspace() {
  local re="${SWEEP_SKIP_RE-(^|[-_ ])(e2e|test|proof)([-_ ]|$)}"
  [[ " $(spl_test_workspaces) " == *" $1 "* ]] && return 0
  [[ -n "$re" ]] && grep -qiE -- "$re" <<<"$1"
}

# KEY=value from lease.conf for the ids not already in the environment. Read,
# never sourced: the file sits in a dir every agent on the box may write.
spl_lease_conf() {
  local k v
  [[ -f "$LEASE_CONF" ]] || return 0
  while IFS='=' read -r k v; do
    case "$k" in
      LEASE_MASTER|LEASE_FAILOVER|LEASE_ORCH|LEASE_FLEET|LEASE_MACHINE|LEASE_PRIORITY|LEASE_PRIORITY_ORCH|LEASE_PRIORITY_DISPATCH|LEASE_ENV|LEASE_TENANT|LEASE_DESK_BOX|LEASE_INTERMITTENT|LEASE_FALLBACK_BOXES|LEASE_HOLDDOWN|LEASE_ORCH_FALLBACK|LEASE_DISPATCH_FALLBACK|LEASE_VENDOR_ORDER|LEASE_FALLBACK_WAIT|LEASE_PIN_TTL)
        [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v" ;;
    esac
  done < <(grep -E '^LEASE_(MASTER|FAILOVER|ORCH)=[A-Za-z0-9_-]+$|^LEASE_(FLEET|MACHINE|ENV|TENANT|DESK_BOX)=[a-z0-9][a-z0-9-]*$|^LEASE_PRIORITY(_ORCH|_DISPATCH)?=[a-z0-9][a-z0-9,-]*$|^LEASE_(INTERMITTENT|FALLBACK_BOXES)=[a-z0-9][a-z0-9,-]*$|^LEASE_HOLDDOWN=[0-9]+$|^LEASE_(ORCH|DISPATCH)_FALLBACK=[A-Za-z0-9_-]+(,[A-Za-z0-9_-]+)*$|^LEASE_VENDOR_ORDER=[a-z0-9]+(,[a-z0-9]+)*$|^LEASE_(FALLBACK_WAIT|PIN_TTL)=[0-9]+$' "$LEASE_CONF")
  return 0
}

# Require the named ids (master failover orch); each must be a plain agent id.
spl_lease_ids() {
  spl_lease_conf
  local n var
  for n in "$@"; do
    var="LEASE_${n^^}"
    [[ "${!var:-}" =~ ^[A-Za-z0-9_-]+$ ]] ||
      { do_log "FATAL $var is not set (env or $LEASE_CONF)"; return 1; }
  done
}

spl_lease_now() { echo "${LEASE_NOW:-$(date +%s)}"; }

# Monotonic seconds since boot (/proc/uptime), which a wall-clock step never
# moves. LEASE_MONO fakes it in tests; a test that sets only LEASE_NOW gets
# that fake clock for both.
spl_lease_mono() {
  local up=""
  [[ -n "${LEASE_MONO:-}" ]] && { echo "$LEASE_MONO"; return 0; }
  [[ -n "${LEASE_NOW:-}" ]] && { echo "$LEASE_NOW"; return 0; }
  read -r up _ < /proc/uptime 2>/dev/null || true
  echo "${up%.*}"
}

# The local-mode lease age in s, for the watch (after spl_lease_read). LT is a
# wall-clock epoch, so a clock step made the plain "now - LT" lie: +300 s
# promoted a renewing master's failover, -600 s delayed a real failover 600 s
# (SPL-2139 drill, SPL-2704). The watch keeps the age on the monotonic clock
# in <lease dir>/watch.seen: "<holder> <epoch> <mono at age 0> <mono of the
# look> <btime>". The same lease as at the last look ages by the monotonic
# time since it; a lease written since the last look is at most that old, so
# its wall age is cut to that (and a negative one to 0). No usable last look
# (the first tick, a reboot, no monotonic clock): the wall age, never below 0.
spl_lease_local_age() {
  local f="$LEASE_DIR/watch.seen" mono bt age sh="" st="" sb="" sl="" sbt=""
  age=$(( $(spl_lease_now) - LT )); (( age < 0 )) && age=0
  mono="$(spl_lease_mono)"
  [[ "$mono" =~ ^[0-9]+$ ]] || { echo "$age"; return 0; }
  bt="$(awk '$1 == "btime" {print $2}' "${LEASE_PROC_ROOT:-/proc}/stat" 2>/dev/null)"
  [[ -s "$f" ]] && read -r sh st sb sl sbt < "$f"
  if [[ "$sb" =~ ^-?[0-9]+$ && "$sl" =~ ^[0-9]+$ && "$sbt" == "${bt:-0}" ]] && (( sl <= mono )); then
    if [[ "$sh $st" == "$LH $LT" ]]; then age=$(( mono - sb ))
    elif (( age > mono - sl )); then age=$(( mono - sl ))
    fi
  fi
  printf '%s %s %s %s %s\n' "$LH" "$LT" "$(( mono - age ))" "$mono" "${bt:-0}" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
  echo "$age"
}

# Sets LH (holder) and LT (epoch); no lease reads as "none 0".
spl_lease_read() {
  LH=none LT=0
  [[ -s "$LEASE_FILE" ]] && read -r LH LT < "$LEASE_FILE"
  [[ "$LT" =~ ^[0-9]+$ ]] || LT=0
  return 0
}

# 0 when the dispatch lease is held on ANOTHER machine. Fleet mode mirrors
# every holder as <ID>@<box> (an unreachable hub as none@unreachable); this
# machine's box is LEASE_MACHINE, else its desk box id. The sweep and the gap
# notes then stay silent - the holder's own machine sends them. Needs
# spl_lease_read (and spl_lease_conf) first.
spl_lease_remote() {
  [[ "$LH" == *@* && "${LH##*@}" != "${LEASE_MACHINE:-$(spl_desk_box_default)}" ]]
}

# The holder's bare agent id (<ID>@<box> -> <ID>; a bare id is itself).
spl_lease_holder_id() { echo "${LH%@*}"; }

spl_lease_write() {
  printf '%s %s\n' "$1" "$(spl_lease_now)" > "$LEASE_FILE.tmp.$$" && mv -f "$LEASE_FILE.tmp.$$" "$LEASE_FILE"
}

spl_lease_log() { echo "$(date -u +%FT%TZ) $*" >> "$LEASE_LOG"; }

# A spool note on task dispatch-lease. LEASE_SEND replaces the sender in tests.
spl_lease_tell() {
  local to="$1"; shift
  local send="${LEASE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  local rc=0
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$LEASE_ORCH" --to "$to" \
    --kind note --task dispatch-lease --body "$*" >/dev/null 2>&1 8>&- || rc=$?
  # spool-send.sh: 1-9 = delivered, only the poke did not ring (e.g. 6, the
  # pane holds unsent text); 10+ = nothing delivered
  (( rc >= 10 || rc == 2 )) && spl_lease_log "WARN could not tell $to (spool-send exit $rc)"
  return 0
}

# The owner hop for an agent that runs as another user (lib/proc-owner.inc.sh,
# CLE-77907): its environ is unreadable to the box user. Missing lib (a copied
# tree) = no hop, the readable processes still count.
# shellcheck source=../features/spawn-agents/lib/proc-owner.inc.sh
. "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib/proc-owner.inc.sh" 2>/dev/null || true

# The pid of a live agent process (claude, grok, agy or vibe, spec 134 P0;
# agy since SPL-2521, the last step of the vendor fallback) whose
# environment carries SPOOL_AGENT_ID=<id>; empty when there is none. vibe
# renames itself "Vibe CLI" (setproctitle). The lowest pid wins, so two reads
# in a row agree. An agent of another user (the agent user) is read through
# its owner, one hop for all of them.
spl_lease_agent_pid() {
  local id="$1" root="${LEASE_PROC_ROOT:-/proc}" d pid comm
  local -a other=()
  {
    for d in "$root"/[0-9]*; do
      pid="${d##*/}"
      # `read`, not $(cat): a builtin, so the walk forks only for the few
      # agent processes (measured 2026-10-01: one fork per pid made a tick 26 s)
      comm=""; { read -r comm < "$d/comm"; } 2>/dev/null
      case "$comm" in claude|grok|agy|vibe|"Vibe CLI") ;; *) continue ;; esac
      if [[ -r "$d/environ" ]]; then
        grep -qzx "SPOOL_AGENT_ID=$id" "$d/environ" 2>/dev/null && echo "$pid"
      else
        other+=("$pid")
      fi
    done
    if (( ${#other[@]} )) && declare -F spool_proc_env_get >/dev/null; then
      spool_proc_env_get "$root" SPOOL_AGENT_ID "${other[@]}" | awk -v id="$id" '$2 == id {print $1}'
    fi
  } | sort -n | sed -n 1p
}

# The SPOOL_AGENT_ID of every live process on this box that carries one,
# one per line - any agent kind (an agy or grok agent is not a claude process).
# For the dead-subscription REPORT; the lease itself counts claude, grok and vibe.
# mapfile, not tr/grep: a builtin, so the walk does not fork per process.
# Another user's process: only its agent CLIs (comm claude/grok/agy/qwen/vibe/node,
# and "Vibe CLI": vibe renames itself with setproctitle, spawn-mistral.sh)
# go through the owner hop.
spl_lease_live_ids() {
  local root="${LEASE_PROC_ROOT:-/proc}" d e comm
  local -a env other=()
  {
    for d in "$root"/[0-9]*; do
      env=()
      if [[ ! -r "$d/environ" ]]; then
        comm=""; { read -r comm < "$d/comm"; } 2>/dev/null
        case "$comm" in claude|grok|agy|qwen|vibe|node|bun|"Vibe CLI") other+=("${d##*/}") ;; esac
        continue
      fi
      { mapfile -d '' -t env < "$d/environ"; } 2>/dev/null || continue
      for e in "${env[@]}"; do
        [[ "$e" == SPOOL_AGENT_ID=* ]] && { echo "${e#SPOOL_AGENT_ID=}"; break; }
      done
    done
    if (( ${#other[@]} )) && declare -F spool_proc_env_get >/dev/null; then
      spool_proc_env_get "$root" SPOOL_AGENT_ID "${other[@]}" | awk '{print $2}'
    fi
  } | sort -u
}

# A live process is not enough (CLE-77935): on 2026-10-02 the master sat on
# "Usage limit reached ... Continuing automatically at 7:20am" with an owner
# post in its prompt while the lease stayed fresh every minute, so the 180 s
# failover never fired. The agent must also be ABLE to act, read from the
# footer of its tmux pane (the last LEASE_PANE_TAIL non-blank lines of the
# visible screen). Three tiers:
# - a DISMISSABLE modal (the list in spl_lease_modal_res) blocks the seat
#   on sight. The able check presses Escape once (cancel: nothing chosen),
#   waits LEASE_MODAL_WAIT seconds (default 3) and reads the pane again.
#   Still matching: not able, so the lease can fail over, and the
#   orchestrator (LEASE_ORCH) is told once. An entry is a title regex and,
#   after a tab, an optional option-line regex. The title and the option
#   must each be their own line (the rest of the line has no letters), within
#   16 lines of each other. A line above a trailing idle prompt is the
#   transcript, not the dialog: on 2026-10-04 a mention of the title in an
#   agent's own text matched, and Escape interrupted that turn. The default
#   entry is the offer "Teach auto mode about your environment?" with the
#   picker lines "Not now" and "Don't show again" (Claude Code 2.1.287).
#   Append a line to recognise another. The offer and the
#   command are turned off by skillOverrides "auto-mode-setup" = "off"
#   (Claude Code docs, auto-mode-config, section "Turn off
#   /auto-mode-setup", read 2026-10-04,
#   https://code.claude.com/docs/en/auto-mode-config). disableBundledSkills
#   does not turn this command off. That page documents no environment
#   variable for the offer.
#   The second entry is the offer "We recommend compacting earlier" (SPL-5427,
#   Claude Code 2.1.311; c-001@sat 2026-11-13 ~08:57Z, n=1), options "Keep
#   auto (1m tokens)" and "Autocompact at < 400k > tokens", footer "esc not
#   now". Escape answers it "not now": the window stays as it is, and after
#   maxAsks (2) Escapes it is not offered again for that login and model.
#   Enter is never safe: the option order is random per login
#   ("autocompact-offer-order"), so the cursor may sit on 400k. No settings
#   key turns it off (2.1.311 bundle, read 2026-11-13): it is skipped only
#   when the window comes from CLAUDE_CODE_AUTO_COMPACT_WINDOW or a
#   non-user settings file, either of which pins the window.
#   An option line of a listed modal is never the trailing idle prompt:
#   claude draws "❯ Keep auto (1m tokens)" unnumbered, like a composer.
# - a MODAL screen (LEASE_BLOCK_RE: trust, onboarding, login picker) blocks
#   every key, so it is a stall on sight; Escape is not sent (it can
#   choose "No, exit");
# - a BANNER (LEASE_STALL_RE: usage limit, /login, invalid key) is only a
#   hint: claude leaves it under the prompt after it resumes (a false positive
#   at 04:09Z, the master working under it). It counts only while a turn is in
#   progress (the spinner "<verb>… (12s · ↓ 214 tokens)") whose text has not
#   changed for LEASE_STALL_FROZEN s: a working turn's timer moves every
#   second; at 03:54Z it read "(12s" 26 min into the stall. Idle under the
#   banner (a "<verb>ed for 16s" line, no spinner) is able ...
# - ... UNLESS the banner's reset time still lies ahead (owner t1 865b7a05):
#   on 2026-10-03 every seat of the satellite sat idle on "Usage limit
#   reached · resets 10:50am" from ~05:5xZ to 07:50Z, each poke answered by
#   the banner and no spinner, so both roles stayed there ~30 min until a human
#   moved the ranks. An idle seat whose reset has not passed is a stall on
#   sight (spl_lease_limit_until); a reset already passed is the stale banner.
# - ... and a banner with NO reset time is a stall with no spinner too (spec
#   093 FR-000): on 2026-10-05 a seat's login expired and it answered every
#   poke with "Login expired · Please run /login" for ~6 h, idle, no spinner,
#   no reset, so it stayed able. The tie-breaker against a stale banner is the
#   transcript's last assistant entry (spl_lease_last_turn): a real reply
#   after the banner = able; an isApiErrorMessage one, or none readable = stall.
# Prints the matched text when stalled, nothing otherwise. Fails OPEN: no
# pane found (no tmux, an agent outside tmux) keeps the process-only rule, so
# a missing tmux never drops a master.
LEASE_BLOCK_RE_DEFAULT='select login method|do you trust the files|choose the text style'
# "You've hit your session limit · resets 8:20pm (Europe/Helsinki)" is claude's
# wording since 2026-10-10 (every seat of one box at ~15:09Z): the watchdog's
# WD_STALL_RE alternative, so both read the same banner.
LEASE_STALL_RE_DEFAULT='usage limit reached|limit reached[[:space:]]*·|limit resets|(you[^[:space:]]* )?hit your ([a-z]+ )?limit|please run /login|invalid api key|oauth token (has )?expired'

# One entry per line from the modal list. Blank lines and '#' lines are
# skipped. An entry is a title regex, then an optional tab and an option-line
# regex. Unset LEASE_MODAL_RES uses the here-doc; set it (even to empty) to
# replace the list.
spl_lease_modal_res() {
  local src line
  if [[ -n "${LEASE_MODAL_RES+x}" ]]; then
    src="$LEASE_MODAL_RES"
  else
    src="$(cat <<'EOF'
teach auto mode about your environment	not now|don't show again
we recommend compacting earlier	keep auto \([^)]*\)|autocompact at .* tokens
EOF
)"
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "${line:0:1}" == "#" ]] && continue
    printf '%s\n' "$line"
  done <<<"$src"
}

# 0 when <line> contains <re> and the rest of the line has no letters:
# a dialog line, not a sentence that mentions the same words. Prints the match.
# Bash's own ERE, case-folded: the watchdog's S7 calls it per screen line and
# per regex, and a grep + sed + subshell each time made a third of the
# watchdog's forks (SPL-7550). The same match as `grep -oiE -m1`, except that
# grep -o skips an empty match and looks on: that case still asks grep.
spl_lease_modal_line() {
  local re="$1" line="$2" shown="" rest hit=0 nc=0
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  if [[ "$line" =~ $re ]]; then hit=1; shown="${BASH_REMATCH[0]}"; fi
  (( nc )) || shopt -u nocasematch
  if (( hit )) && [[ -z "$shown" ]]; then
    shown="$(grep -oiE -m1 -- "$re" <<<"$line" | sed -n 1p)" || true
  fi
  [[ -n "$shown" ]] || return 1
  rest="${line/"$shown"/}"
  if [[ "$rest" =~ [[:alpha:]] ]]; then
    return 1
  fi
  printf '%s\n' "$shown"
  return 0
}

# 0 when <line> is a composer prompt. A numbered option cursor ("1. Yes")
# is not the composer. The glyph is matched as text, so the locale cannot
# split it into bytes.
spl_lease_modal_composer() {
  local s="$1" trim rest num='^[0-9]+[.)]([[:space:]]|$)'
  trim="${s#"${s%%[![:space:]]*}"}"
  trim="${trim%"${trim##*[![:space:]]}"}"
  rest=""
  case "$trim" in
    $'\u276f'|$'\u203a'|'>') ;;
    $'\u276f'\ *) rest="${trim#$'\u276f' }" ;;
    $'\u203a'\ *) rest="${trim#$'\u203a' }" ;;
    '> '*) rest="${trim#'> '}" ;;
    *) return 1 ;;
  esac
  [[ -n "$rest" && "$rest" =~ $num ]] && return 1
  return 0
}

# Index of a trailing idle prompt, or -1. It counts only in the last 8
# non-blank lines: that is the composer at the bottom of an idle pane.
spl_lease_modal_floor() {
  local -a lines=("$@")
  local i n=${#lines[@]} nb=0 s
  for ((i = n - 1; i >= 0; i--)); do
    s="${lines[i]}"
    [[ "$s" =~ [^[:space:]] ]] || continue
    nb=$((nb + 1))
    if spl_lease_modal_composer "$s"; then
      if (( nb <= 8 )); then
        printf '%s\n' "$i"
        return 0
      fi
      break
    fi
    if (( nb >= 8 )); then
      break
    fi
  done
  printf '%s\n' "-1"
  return 0
}

# 0 when an option line of <opt> sits within 16 lines of <idx>, and below
# a trailing idle prompt (<floor>).
spl_lease_modal_near() {
  local opt="$1" idx="$2" floor="$3"
  shift 3
  local -a lines=("$@")
  local j lo hi n=${#lines[@]}
  lo=$((idx - 16))
  (( lo < 0 )) && lo=0
  if (( floor >= 0 && lo <= floor )); then
    lo=$((floor + 1))
  fi
  hi=$((idx + 16))
  (( hi >= n )) && hi=$((n - 1))
  (( lo > hi )) && return 1
  for ((j = lo; j <= hi; j++)); do
    spl_lease_modal_line "$opt" "${lines[j]}" >/dev/null && return 0
  done
  return 1
}

# The first dismissable-modal match in <text>; nothing when none match.
# A transcript mention of the title is not a match.
spl_lease_modal_hit() {
  local text="$1" entry title opt floor i n shown res
  local -a lines=() bare=()
  mapfile -t lines <<<"$text"
  n=${#lines[@]}
  res="$(spl_lease_modal_res)"
  bare=("${lines[@]}")
  while IFS= read -r entry; do
    [[ "$entry" == *$'\t'* ]] || continue
    for ((i = 0; i < n; i++)); do
      spl_lease_modal_line "${entry#*$'\t'}" "${bare[i]}" >/dev/null && bare[i]=""
    done
  done <<<"$res"
  floor="$(spl_lease_modal_floor "${bare[@]}")"
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    title="${entry%%$'\t'*}"
    opt=""
    [[ "$entry" == *$'\t'* ]] && opt="${entry#*$'\t'}"
    for ((i = 0; i < n; i++)); do
      if (( floor >= 0 && i <= floor )); then
        continue
      fi
      if ! shown="$(spl_lease_modal_line "$title" "${lines[i]}")"; then
        continue
      fi
      if [[ -n "$opt" ]] && ! spl_lease_modal_near "$opt" "$i" "$floor" "${lines[@]}"; then
        continue
      fi
      printf '%s\n' "$shown"
      return 0
    done
  done <<<"$res"
  return 0
}

# Escape once on a dismissable modal, then re-read. A pane that still matches
# stays marked so a later tick does not press again, and the orchestrator is
# told once. A cleared pane drops the mark. LEASE_KEYS_CMD "<pid>" replaces
# tmux in tests, so a test never presses a live pane.
spl_lease_dismiss_modal() {
  local id="$1" pid="$2" pause="${LEASE_MODAL_WAIT:-3}"
  [[ "$pause" =~ ^[0-9]+$ ]] || pause=3
  (
    flock -w "$((pause + 5))" 9 || exit 0
    local foot hit hit2 marker="$LEASE_DIR/modal.$pid"
    foot="$(spl_lease_pane_text "$pid" 2>/dev/null)" || { rm -f "$marker"; exit 0; }
    hit="$(spl_lease_modal_hit "$foot")"
    if [[ -z "$hit" ]]; then rm -f "$marker"; exit 0; fi
    if [[ -f "$marker" ]] && [[ "$(cat "$marker" 2>/dev/null)" == "$hit" ]]; then exit 0; fi
    spl_lease_send_esc "$pid"
    printf '%s\n' "$hit" > "$marker"
    sleep "$pause"
    foot="$(spl_lease_pane_text "$pid" 2>/dev/null)" || exit 0
    hit2="$(spl_lease_modal_hit "$foot")"
    if [[ -z "$hit2" ]]; then rm -f "$marker"; exit 0; fi
    printf '%s\n' "$hit2" > "$marker"
    spl_lease_log "MODAL $id pid=$pid still blocked after one Esc: $hit2"
    [[ -n "${LEASE_ORCH:-}" ]] || exit 0
    spl_lease_tell "$LEASE_ORCH" "DISPATCH LEASE: $id pid=$pid is blocked by a modal ($hit2). Escape was sent once (cancel, nothing chosen) and the dialog is still there, so the seat is not able and the lease can fail over."
  ) 9>"$LEASE_DIR/modal.lock"
}

# spl_lease_footer TEXT: the rows of a pane the CLI wrote, never the seat's
# own text (SPL-3736, the lease side of SPL-3483 / spec 060 FR-009). Those
# are the rows below the last input rule (a "───" row), plus the last turn
# above the input box when it is the CLI's answer to a prompt: a "❯" row
# followed by "⎿" rows and no "●" reply (the t1 865b7a05 idle-at-the-limit
# banner). The rest of the transcript and the prompt line are the seat's: a
# reply that quotes "Usage limit reached · resets 10:50am" is no stall. A
# screen with no rule (a full-screen login or trust screen) is all footer.
spl_lease_footer() {
  local text="$1" rules top last
  rules="$(grep -nE '^[[:space:]]*(─){3}' <<<"$text" | cut -d: -f1)" || rules=""
  [[ -n "$rules" ]] || { printf '%s\n' "$text"; return 0; }
  last="$(tail -n 1 <<<"$rules")"; top="$(tail -n 2 <<<"$rules" | sed -n 1p)"
  (( top < last )) || top="$last"
  head -n "$((top - 1))" <<<"$text" | awk '
    /^[[:space:]]*❯/ { turn = ""; cli = 1; seen = 1; next }
    /^[[:space:]]*●/ { cli = 0 }
    seen { turn = turn $0 "\n" }
    END { if (seen && cli) printf "%s", turn }'
  tail -n "+$((last + 1))" <<<"$text"
}

spl_lease_stall() {
  local pid="$1" text rows foot hit spin f st="" sat=0 now until
  text="$(spl_lease_pane_text "$pid" 2>/dev/null)" || return 0
  hit="$(spl_lease_modal_hit "$text")"
  [[ -n "$hit" ]] && { printf '%s\n' "$hit"; return 0; }
  rows="$(grep -v '^[[:space:]]*$' <<<"$text" | tail -n "${LEASE_PANE_TAIL:-12}")"
  foot="$(spl_lease_footer "$text" | grep -v '^[[:space:]]*$' | tail -n "${LEASE_PANE_TAIL:-12}")"
  hit="$(grep -oiE -m1 -- "${LEASE_BLOCK_RE:-$LEASE_BLOCK_RE_DEFAULT}" <<<"$foot" | sed -n 1p)"
  [[ -n "$hit" ]] && { echo "$hit"; return 0; }
  hit="$(grep -oiE -m1 -- "${LEASE_STALL_RE:-$LEASE_STALL_RE_DEFAULT}" <<<"$foot" | sed -n 1p)"
  f="$LEASE_DIR/spin.$pid"
  # the spinner's "(...)" only: its glyph and verb cycle while frozen; it
  # sits above the input box, so it is read from the whole tail
  spin="$(grep -oE -- '…[[:space:]]*\([0-9][^)]*\)' <<<"$rows" | tail -1 | grep -oE '\(.*\)')" || true
  if [[ -n "$hit" && -z "$spin" ]]; then
    rm -f "$f"; until="$(spl_lease_limit_until "$foot")"
    [[ -n "$until" ]] && { echo "$hit, resets in $(( (until - $(spl_lease_now) + 59) / 60 )) min"; return 0; }
    # a reset time already passed: the stale usage-limit banner, able as before
    grep -iE -- 'limit|continuing automatically' <<<"$foot" |
      grep -iE -- '(resets|automatically)([[:space:]]+at)?[[:space:]]+[^·[:space:]]' >/dev/null && return 0
    # no reset time (spec 093 FR-000: the 2026-10-05 login screen): a stall,
    # unless the transcript's last turn is a good one (a stale banner)
    [[ "$(spl_lease_last_turn "$pid")" == ok ]] && return 0
    echo "$hit, no spinner"
    return 0
  fi
  [[ -n "$hit" && -n "$spin" ]] || { rm -f "$f"; return 0; }
  now="$(spl_lease_now)"
  [[ -f "$f" ]] && IFS=$'\t' read -r sat st < "$f"
  # unchanged since <sat>: keep the first sighting's time (the able check
  # runs several times per tick, so "same as last call" is no proof)
  [[ "$st" == "$spin" && "$sat" =~ ^[0-9]+$ ]] || { printf '%s\t%s\n' "$now" "$spin" > "$f"; return 0; }
  (( now - sat >= ${LEASE_STALL_FROZEN:-45} )) && echo "$hit, turn frozen $((now - sat))s at $spin"
  return 0
}

# The epoch the usage limit in <footer> resets at, when that is still ahead;
# nothing for a reset already passed (a stale banner) or one it cannot read.
# The CLI prints the reset in the agent's local time ("resets 10:50am",
# "resets at 7pm (Europe/Helsinki)", "resets Oct 6, 10am", "Continuing
# automatically at 7:20am"); the zone is the one in parentheses, else
# LEASE_LIMIT_TZ, else this box's. A time with no date is today's, else
# tomorrow's, and counts only within LEASE_LIMIT_WINDOW s (5 h 5 min, the
# session window): 10:50am read at 10:51 is the passed one, not tomorrow's.
spl_lease_limit_until() {
  local s tz now t win="${LEASE_LIMIT_WINDOW:-18300}"
  local -a dt=(date)
  s="$(grep -iE -- 'limit|continuing automatically' <<<"$1" |
    grep -oiE -- '(resets|automatically)([[:space:]]+at)?[[:space:]]+[^·]+' | sed -n 1p)"
  s="$(sed -E 's/^[A-Za-z]+([[:space:]]+at)?[[:space:]]+//' <<<"$s")"
  tz="$(grep -oE '\([A-Za-z_]+(/[A-Za-z_+-]+)*\)' <<<"$s" | tr -d '()')"
  s="$(sed -E 's/\([^)]*\)//g; s/,/ /g; s/[[:space:]]+at[[:space:]]+/ /g; s/[[:space:]]+/ /g; s/^ //; s/ $//' <<<"$s")"
  [[ -n "$s" ]] || return 0
  tz="${tz:-${LEASE_LIMIT_TZ:-}}"
  [[ -n "$tz" ]] && dt=(env TZ="$tz" date)
  now="$(spl_lease_now)"
  if grep -qiE '^[0-9]{1,2}(:[0-9]{2})? ?([ap]m)?$' <<<"$s"; then
    t="$("${dt[@]}" -d "$("${dt[@]}" -d "@$now" +%F) $s" +%s 2>/dev/null)" || return 0
    (( t <= now )) && t=$((t + 86400))
    (( t - now <= win )) && echo "$t"
  else
    t="$("${dt[@]}" -d "$s" +%s 2>/dev/null)" || return 0
    (( t > now )) && echo "$t"
  fi
  return 0
}

# tmux for this lease. LEASE_TMUX_SOCKET keeps it off the shared config.
spl_lease_tmux() {
  if [[ -n "${LEASE_TMUX_SOCKET:-}" ]]; then
    tmux -S "$LEASE_TMUX_SOCKET" "$@"
  else
    tmux "$@"
  fi
}

# The pane id whose pane_pid is <pid> or one of its ancestors. Non-zero = none.
spl_lease_pane_id() {
  local root="${LEASE_PROC_ROOT:-/proc}" panes pane="" p="$1" stat i
  command -v tmux >/dev/null || return 1
  panes="$(spl_lease_tmux list-panes -a -F '#{pane_pid} #{pane_id}' 2>/dev/null)" || return 1
  for ((i = 0; i < 8; i++)); do
    pane="$(awk -v p="$p" '$1 == p {print $2; exit}' <<<"$panes")"
    [[ -n "$pane" ]] && { printf '%s\n' "$pane"; return 0; }
    # /proc/<pid>/stat: "pid (comm) state ppid ..."; comm may hold spaces
    stat=""; { read -r stat < "$root/$p/stat"; } 2>/dev/null
    stat="${stat##*) }"; read -r _ p _ <<<"$stat"
    [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )) || return 1
  done
  return 1
}

# The visible screen of the tmux pane that runs <pid>: the pane whose
# pane_pid is <pid> or one of its ancestors (two panes may carry an agent's
# name; only the one it runs in counts). LEASE_PANE_CMD (called with the pid)
# replaces it in the tests. Non-zero = no pane.
spl_lease_pane_text() {
  local pane
  # shellcheck disable=SC2086 # a command line, split on purpose
  [[ -n "${LEASE_PANE_CMD:-}" ]] && { $LEASE_PANE_CMD "$1"; return; }
  pane="$(spl_lease_pane_id "$1")" || return 1
  spl_lease_tmux capture-pane -p -t "$pane" 2>/dev/null
}

# Escape to the pane of <pid>. LEASE_KEYS_CMD "<pid>" replaces tmux in tests.
# A stubbed screen (LEASE_PANE_CMD) with no keys command presses nothing, so
# a test cannot hit a live pane.
spl_lease_send_esc() {
  local pid="$1" pane
  if [[ -n "${LEASE_KEYS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LEASE_KEYS_CMD "$pid"
    return 0
  fi
  [[ -n "${LEASE_PANE_CMD:-}" ]] && return 0
  pane="$(spl_lease_pane_id "$pid" 2>/dev/null)" || return 0
  [[ -n "$pane" ]] || return 0
  spl_lease_tmux send-keys -t "$pane" Escape
}

# The pid of <id> when it is live AND able to act (spl_lease_stall); empty
# otherwise. A dismissable modal is Escape once, then re-checked, before
# that verdict. Why not is left in $LEASE_DIR/able.<id> for the loggers.
# Spec 093 P1 (section 9): the watchdog's verdict $LEASE_DIR/wd.<id>
# ("HIT <code> <epoch>" or "OK <epoch>") is read too; a HIT at most
# WD_FRESH s (default 90) old is "wd <code>"; an older one, an OK or no file
# changes nothing. With "fleet" (spl_fleet_try) a live able seat is also
# tested for stuck (spl_fleet_stuck), and a change of the verdict is logged.
spl_lease_agent_able() {
  local id="$1" pid why
  pid="$(spl_lease_agent_pid "$id")"
  if [[ -z "$pid" ]]; then why="no live process"
  else why="$(spl_lease_agent_why "$id" "$pid" dismiss)"
    [[ -z "$why" && "${2:-}" == fleet ]] && why="$(spl_fleet_stuck "$id" "$pid")" && [[ -n "$why" ]] && why="stuck pid=$pid: $why"
  fi
  if [[ "${2:-}" == fleet ]]; then spl_lease_able_write "$id" "${why:-able}"
  else printf '%s\n' "${why:-able}" > "$LEASE_DIR/able.$id" 2>/dev/null
  fi
  [[ -z "$why" ]] && echo "$pid"
  return 0
}

# spl_lease_able_write <id> <why>: able.<id> holds the latest verdict, each
# tick overwrites it; a change of verdict, its digits aside (a growing age is
# no change), is logged once (SPL-3069: on 2026-10-23 the why of the 13:32Z
# and 13:35Z not-able ticks was gone a tick later). A first "able" is no news.
spl_lease_able_write() {
  local f="$LEASE_DIR/able.$1" old=""
  read -r old 2>/dev/null < "$f" || true
  printf '%s\n' "$2" > "$f" 2>/dev/null
  [[ "${old//[0-9]/}" == "${2//[0-9]/}" || ( -z "$old" && "$2" == able ) ]] ||
    spl_lease_log "ABLE $1: $2 (was: ${old:-unknown})"
}

# Why the live <pid> of <id> cannot act; nothing when it can: a rotation
# hold, a fresh watchdog HIT, else its pane (spl_lease_stall). With "dismiss"
# a dismissable modal is Escaped once first (the lease); without it no key is
# ever pressed (the agent run report).
spl_lease_agent_why() {
  local id="$1" pid="$2" dismiss="${3:-}" why wd=() wd_age=-1
  read -r -a wd 2>/dev/null < "$LEASE_DIR/wd.$id" || true
  [[ "${wd[0]:-}" == HIT && "${wd[2]:-}" =~ ^[0-9]+$ ]] && wd_age=$(( $(spl_lease_now) - wd[2] ))
  if why="$(spl_lease_held "$id")" && [[ -n "$why" ]]; then :
  elif (( wd_age >= 0 && wd_age <= ${WD_FRESH:-90} )); then why="wd ${wd[1]:-?}: HIT ${wd_age}s ago"
  else
    [[ "$dismiss" == dismiss ]] && spl_lease_dismiss_modal "$id" "$pid"
    why="$(spl_lease_stall "$pid")"
    [[ -n "$why" ]] && why="stalled pid=$pid: $why"
  fi
  printf '%s' "$why"
}

# The agent run report (t1 bc1a43e1, fix A): which agents on this machine
# really run, so the hub stops showing an agent green just because its box's
# desk socket is up. One line per SPOOL_AGENT_ID that has a live process
# (spl_lease_live_ids, any agent kind): "<id> TAB run", or "<id> TAB stop TAB
# <why>" when its claude process cannot act (spl_lease_agent_why, the lease's
# own test, never pressing a key). An id with no line has no process. Written
# whole (tmp + mv) to $LEASE_DIR/agent-run.tsv; every desk sidecar reads it
# through SPOOL_FLEET_ROOT (hubclient/agent_run.go) and sends it on its hello
# and announce; a report older than 5 min is ignored there.
#
# Each report also appends "<epoch> <id> run|stop" per line to the UTC day
# log agent-run-<day>.log beside it (spec 123 4.3, do_spl_cost_agent_hours_read).
spl_lease_agent_run_report() {
  local out="$LEASE_DIR/agent-run.tsv" id pid why now
  now="$(spl_lease_now)"
  {
    echo "# agent-run v1 $now"
    while IFS= read -r id; do
      [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
      pid="$(spl_lease_agent_pid "$id")"
      why=""
      [[ -n "$pid" ]] && why="$(spl_lease_agent_why "$id" "$pid")"
      if [[ -z "$why" ]]; then printf '%s\trun\n' "$id"; else printf '%s\tstop\t%s\n' "$id" "${why//$'\t'/ }"; fi
    done < <(spl_lease_live_ids)
  } > "$out.$$" && mv -f "$out.$$" "$out" &&
    awk -v ts="$now" '!/^#/ {print ts, $1, $2}' "$out" >> "$LEASE_DIR/agent-run-$(date -u -d "@$now" +%F).log"
}

# The report on every watch / fleet tick, in its own process (one at a time,
# a slow pane read never delays the lease) with the loop's lock fds closed.
# LEASE_AGENT_RUN=0 turns it off (the tests' default, under SPOOL_TEST=1).
spl_lease_agent_run_tick() {
  local on="${LEASE_AGENT_RUN:-1}"
  [[ "${SPOOL_TEST:-0}" == 1 ]] && on="${LEASE_AGENT_RUN:-0}"
  [[ "$on" == 1 ]] || return 0
  ( ( flock -n 9 || exit 0; spl_lease_agent_run_report ) 9>"$LEASE_DIR/agent-run.lock" 7>&- 8>&- & ) 2>/dev/null
  return 0
}

# "held: rotation ..." while <dir>/rotate.hold ("<id> <epoch> [rid] [pid]") names <id> and is younger than
# ROTATE_HOLD_MAX s (default 1800): do_spl_dispatch_rotate is replacing that
# session by a fresh one, so every process of the id is off the lease and the
# failover acts (SPEC-spool-fleet-roles.md 4.4). An older hold is ignored,
# logged once: a crashed rotation never keeps a master off for good. A hold
# whose rotation is provably dead (spl_lease_hold_dead) is removed at once
# (20261008T1815Z-master: a reboot mid-rotation held c-002 for 30 min).
spl_lease_held() {
  local f="$LEASE_DIR/rotate.hold" hid ht hpid age line="" dead
  [[ -s "$f" ]] || return 0
  read -r line < "$f" 2>/dev/null || true
  read -r hid ht _ hpid _ <<< "$line"
  [[ "$hid" == "$1" && "$ht" =~ ^[0-9]+$ ]] || return 0
  if dead="$(spl_lease_hold_dead "$ht" "${hpid:-}")"; then
    [[ "$(cat "$f" 2>/dev/null)" == "$line" ]] && rm -f "$f" "$f.stale" &&
      spl_lease_log "WARN rotate.hold on $1 removed: $dead"
    return 0
  fi
  age=$(( $(spl_lease_now) - ht ))
  if (( age > ${ROTATE_HOLD_MAX:-1800} )); then
    [[ -f "$f.stale" ]] || { touch "$f.stale"; spl_lease_log "WARN rotate.hold on $1 is ${age}s old - ignored"; }
    return 0
  fi
  rm -f "$f.stale"
  echo "held: rotation since ${age}s"
}

# 0 + why when the rotation behind a hold written at <epoch> by <pid> cannot
# still run: the box booted after it (<proc>/stat btime), or <pid> (a real
# process: /proc, never the fake LEASE_PROC_ROOT) is gone. An old 3-field
# hold has no pid, so only the boot test applies to it.
spl_lease_hold_dead() {
  local ht="$1" pid="$2" bt
  bt="$(awk '$1 == "btime" {print $2}' "${LEASE_PROC_ROOT:-/proc}/stat" 2>/dev/null)"
  [[ "$bt" =~ ^[0-9]+$ ]] && (( bt > ht )) && { echo "the box booted after it (btime $bt > $ht)"; return 0; }
  [[ "$pid" =~ ^[0-9]+$ && ! -d "/proc/$pid" ]] && { echo "its rotation pid $pid is gone"; return 0; }
  return 1
}

# One renew tick. The bound pid lives in renew.<id>.pid so a rebind, a loss or
# a stall is logged once, not every tick. A stalled master is not renewed.
spl_lease_renew_tick() {
  local id="$LEASE_MASTER" state="$LEASE_DIR/renew.$LEASE_MASTER.pid" pid last="" why st
  [[ -f "$state" ]] && last="$(cat "$state")"
  pid="$(spl_lease_agent_able "$id")"
  if [[ -n "$pid" ]]; then
    spl_lease_locked spl_lease_write "$id"
    [[ "$pid" != "$last" ]] && { echo "$pid" > "$state"; spl_lease_log "renew bind $id pid=$pid"; }
  else
    why="$(cat "$LEASE_DIR/able.$id" 2>/dev/null)"
    st=gone; [[ "$why" == stalled* ]] && st=stalled; [[ "$why" == held* ]] && st=held
    if [[ "$st" != "$last" ]]; then
      echo "$st" > "$state"; spl_lease_log "renew stop $id (${why:-no live process})"
    fi
  fi
  return 0
}

# Runs "$@" holding the lease lock, so the watcher's read-then-refresh of the
# failover's lease can never overwrite a master renewal that lands between.
spl_lease_locked() {
  ( flock -w 10 9 || exit 1; "$@" ) 9> "$LEASE_DIR/lease.lock"
}

# One watch tick. Markers: lease.failover (the failover holds it, a handback
# is due when the master renews) and lease.nofailover (the master is silent and
# the failover has no live process either; logged once).
spl_lease_watch_tick() {
  local m="$LEASE_MASTER" f="$LEASE_FAILOVER" age fpid
  spl_lease_asks_tick
  spl_lease_agent_run_tick
  spl_lease_read
  age="$(spl_lease_local_age)"
  # a fresh lease ends a "nobody dispatches" episode, so the next one is logged
  (( age <= LEASE_STALE )) && rm -f "$LEASE_FILE.nofailover"
  if [[ "$LH" == "$m" ]]; then
    if [[ -f "$LEASE_FILE.failover" ]]; then
      rm -f "$LEASE_FILE.failover"; spl_lease_log "handback to $m"
      spl_lease_tell "$f" "DISPATCH LEASE: STANDBY - master $m is back and holds the lease. Finish the message in hand, then stop dispatching."
      spl_lease_tell "$LEASE_ORCH" "DISPATCH LEASE: master $m is back; $f is standby."
    fi
  fi
  if [[ "$LH" != "$f" && "$age" -gt "$LEASE_STALE" ]]; then
    fpid="$(spl_lease_agent_able "$f")"
    if [[ -n "$fpid" ]]; then
      spl_lease_locked spl_lease_promote "$m" "$f" "$age" || return 0
      rm -f "$LEASE_FILE.nofailover"
    elif [[ ! -f "$LEASE_FILE.nofailover" ]]; then
      touch "$LEASE_FILE.nofailover"
      spl_lease_log "NO-FAILOVER: $LH silent ${age}s and $f is not able to act ($(cat "$LEASE_DIR/able.$f" 2>/dev/null))"
      spl_lease_tell "$LEASE_ORCH" "DISPATCH LEASE: nobody dispatches - master $m silent ${age}s and failover $f is not able to act ($(cat "$LEASE_DIR/able.$f" 2>/dev/null))."
    fi
  elif [[ "$LH" == "$f" ]]; then
    # keep it fresh while the failover lives; a dead failover lets it go stale
    [[ -n "$(spl_lease_agent_able "$f")" ]] && spl_lease_locked spl_lease_refresh "$f"
  fi
  return 0
}

# Under the lock: re-read, and promote only if the lease is still stale.
spl_lease_promote() {
  local m="$1" f="$2" age
  spl_lease_read
  age="$(spl_lease_local_age)"
  [[ "$LH" != "$f" && "$age" -gt "$LEASE_STALE" ]] || return 1
  spl_lease_write "$f"; touch "$LEASE_FILE.failover"
  spl_lease_log "FAILOVER: $LH silent ${age}s -> $f active"
  spl_lease_tell "$f" "DISPATCH LEASE: you are now ACTIVE (master $m silent ${age}s). Dispatch, including $m's unread inbox (spool recv --as $m), until told STANDBY."
  spl_lease_tell "$LEASE_ORCH" "DISPATCH LEASE: failover $f took over; master $m silent ${age}s."
}

# Under the lock: refresh only while the failover still holds it.
spl_lease_refresh() {
  spl_lease_read
  [[ "$LH" == "$1" ]] && spl_lease_write "$1"
  return 0
}

spl_lease_show() {
  spl_lease_read
  local age=$(( $(spl_lease_now) - LT ))
  [[ "$LH" == none ]] && age=-1
  echo "$LH $age"
}

# The loop holds <verb>.run with flock for its whole life: that lock IS the
# "is it running" answer ensure reads, so a stale pid file cannot lie and a
# second copy exits at once. <verb>.ver records the code it runs, so ensure
# can replace a loop whose code trunk has since changed.
spl_lease_loop() {
  local verb="$1"
  exec 8> "$LEASE_DIR/$verb.run"
  # -w, not -n: a "is it running?" probe (spl_lease_running) holds the lock
  # for an instant, and a loop starting in that instant must not give up
  flock -w 2 8 || { do_log "INFO a $verb loop already runs - nothing to do"; return 0; }
  echo "$$" > "$LEASE_DIR/$verb.pid"
  spl_lease_code_ver > "$LEASE_DIR/$verb.ver"
  spl_lease_log "$verb start master=$LEASE_MASTER${LEASE_FAILOVER:+ failover=$LEASE_FAILOVER} pid=$$"
  [[ "$verb" == fleet ]] && spl_fleet_keeper_start "$$"
  while :; do
    # SPL-4566: a loop a test started ends with that test
    spl_test_owner_gone && { spl_lease_log "$verb stop: its test is gone (SPL_TEST_OWNER=$SPL_TEST_OWNER)"; break; }
    "spl_lease_${verb}_tick"
    [[ -n "${LEASE_TICKS:-}" ]] && { LEASE_TICKS=$((LEASE_TICKS - 1)); (( LEASE_TICKS > 0 )) || break; }
    sleep "$(spl_lease_pause "$verb")"
  done
}

# Seconds to the next tick: LEASE_PERIOD, but LEASE_UNREACHABLE_RETRY (default
# 10, never above LEASE_PERIOD) while a fleet role's last hub call failed (its
# fleet.<role>.unreachable marker, cleared by the first good tick). A box back
# online renews within seconds, not a full period: a box on 2026-10-09 came back at
# 14:30:20Z, renewed at 14:31:28Z, and the standby had taken over at 14:30:50Z.
spl_lease_pause() {
  local retry="${LEASE_UNREACHABLE_RETRY:-10}"
  [[ "$retry" =~ ^[1-9][0-9]*$ ]] || retry=10
  (( retry > LEASE_PERIOD )) && retry="$LEASE_PERIOD"
  if [[ "$1" == fleet ]] && compgen -G "$LEASE_DIR/fleet.*.unreachable" >/dev/null; then echo "$retry"; else echo "$LEASE_PERIOD"; fi
}

# This file and the box health rule, as the loops run them; their hash is the code version. It also
# hashes lease.conf and this machine's desk box id: a loop reads them once at
# its start, so a changed priority, fleet or box name (the box-desk -> <box>
# rename of spec 058) makes ensure replace it on the next tick, with no manual
# restart and no loop left acting on the old settings.
SPL_LEASE_SRC="${BASH_SOURCE[0]}"
spl_lease_code_ver() {
  { cat "$SPL_LEASE_SRC" "$SPL_BOX_HEALTH_SRC"; cat "${LEASE_CONF:-/dev/null}" 2>/dev/null; spl_desk_box_default; } | sha1sum | cut -c1-12
}

# 0 when a <verb> loop holds its run lock.
spl_lease_running() {
  [[ -f "$LEASE_DIR/$1.run" ]] || return 1
  ! flock -n "$LEASE_DIR/$1.run" true
}

# Refuse to start loops from a tree whose lease code is not trunk's: a stale
# checkout would otherwise run old code for as long as nobody looks (the desk
# cron's checkout ran 27 commits behind for ~18 h on 2026-09-30). A tree that
# is not a git checkout, or has no LEASE_TRUNK_REF, is not judged.
# LEASE_ALLOW_STALE=1 overrides, for a deliberate test of unmerged code.
spl_lease_trunk_check() {
  local ref="${LEASE_TRUNK_REF:-origin/master}" dir rel mine theirs
  [[ "${LEASE_ALLOW_STALE:-0}" == 1 ]] && return 0
  dir="$(cd "$(dirname "$SPL_LEASE_SRC")" && pwd)"
  git -C "$dir" rev-parse --verify -q "$ref" >/dev/null 2>&1 || return 0
  rel="$(git -C "$dir" ls-files --full-name -- "$(basename "$SPL_LEASE_SRC")" 2>/dev/null)"
  [[ -n "$rel" ]] || return 0
  mine="$(git hash-object "$SPL_LEASE_SRC")"
  theirs="$(git -C "$dir" rev-parse -q --verify "$ref:$rel" 2>/dev/null)"
  [[ "$mine" == "$theirs" ]] && return 0
  do_log "FATAL $SPL_LEASE_SRC is not $ref's version - this tree is stale or edited; update it (or LEASE_ALLOW_STALE=1 for a deliberate test)"
  spl_lease_log "REFUSED ensure from a stale tree ($SPL_LEASE_SRC != $ref)"
  return 1
}

# Start "$@" fully detached: its own session, stdin/stdout/stderr to the log,
# and EVERY other inherited fd closed. Without the closing, a caller that
# pipes this action (`... | grep`) never sees EOF: run.sh's output tee holds
# the pipe and the loop holds the tee's input through a process-substitution fd.
spl_lease_detach() {
  local out="$1"; shift
  (
    for fd in /proc/$BASHPID/fd/*; do
      fd="${fd##*/}"
      [[ "$fd" =~ ^[0-9]+$ ]] && (( fd > 2 )) && eval "exec $fd>&-" 2>/dev/null
    done
    exec setsid nohup "$@" >> "$out" 2>&1 < /dev/null
  ) >> "$out" 2>&1 < /dev/null &
}

spl_lease_ensure() {
  [[ -f "$LEASE_CONF" ]] || { do_log "INFO no $LEASE_CONF - this box runs no dispatch lease"; return 0; }
  spl_lease_ensure_as_owner && return "$SPL_LEASE_OWNER_RC"
  spl_lease_ids master failover orch || return 1
  spl_lease_trunk_check || return 1
  local verb out ver verbs=(renew watch)
  ver="$(spl_lease_code_ver)"
  if [[ -n "${LEASE_FLEET:-}" ]]; then
    spl_fleet_ids || return 1
    # fleet mode owns the local lease files: the local-only loops would
    # overwrite the mirror with a holder the fleet never chose
    for verb in renew watch; do
      spl_lease_running "$verb" && { spl_lease_log "ensure stops $verb (fleet mode)"; spl_lease_stop_one "$verb" || return 1; }
    done
    verbs=(fleet)
  elif spl_lease_running fleet; then
    spl_lease_conf_lost_fleet && return 1
    spl_lease_log "ensure stops fleet (no LEASE_FLEET)"; spl_lease_stop_one fleet || return 1
  fi
  for verb in "${verbs[@]}"; do
    if spl_lease_running "$verb"; then
      # a loop that took its lock a moment ago writes its version just after
      [[ "$(cat "$LEASE_DIR/$verb.ver" 2>/dev/null)" == "$ver" ]] || sleep 1
      if [[ "$(cat "$LEASE_DIR/$verb.ver" 2>/dev/null)" == "$ver" ]]; then
        do_log "INFO lease $verb loop running (pid $(cat "$LEASE_DIR/$verb.pid" 2>/dev/null))"
        continue
      fi
      # an old loop: replace it. The lease survives a few seconds without a
      # renewal or a watcher, so this leaves no gap.
      spl_lease_log "ensure replaces $verb (code $(cat "$LEASE_DIR/$verb.ver" 2>/dev/null || echo unknown) -> $ver)"
      spl_lease_stop_one "$verb" || return 1
    fi
    out="$LEASE_DIR/$verb.out"
    LEASE_CMD="$verb" LEASE_MASTER="$LEASE_MASTER" LEASE_FAILOVER="$LEASE_FAILOVER" LEASE_ORCH="$LEASE_ORCH" \
      LEASE_FLEET="${LEASE_FLEET:-}" LEASE_MACHINE="${LEASE_MACHINE:-}" LEASE_PRIORITY="${LEASE_PRIORITY:-}" \
      LEASE_PRIORITY_ORCH="${LEASE_PRIORITY_ORCH:-}" LEASE_PRIORITY_DISPATCH="${LEASE_PRIORITY_DISPATCH:-}" \
      LEASE_ENV="${LEASE_ENV:-}" LEASE_TENANT="${LEASE_TENANT:-}" LEASE_DESK_BOX="${LEASE_DESK_BOX:-}" \
      spl_lease_detach "$out" "${LEASE_RUN:-$PROJ_PATH/run}" -a do_spl_dispatch_lease
    do_log "INFO lease $verb loop started (log $out)"
    spl_lease_log "ensure started $verb"
  done
  return 0
}

# spl_lease_ensure_as_owner: 0 when the fleet loop's lock belongs to another
# user and this ensure ran as that user (its rc in SPL_LEASE_OWNER_RC); 1 when
# it runs here. Step 4 of spec 069 8.4 moves the reconcile cron, the caller of
# ensure, to the desk user, while the loop stays the box user's. Run as the desk
# user, ensure cannot signal that loop: a new code version ends in "did not stop"
# on every tick and the old loop runs on, and a boot would seat the loop under an
# untried user. So the loop's owner decides (SPL-4985). SPL_LEASE_OWNER_HOPPED:
# one hop, never a loop. Under SPOOL_TEST=1 only a test's SPL_DESK_AS_CMD hops.
spl_lease_ensure_as_owner() {
  local u; local -a as=()
  spl_lease_conf # the real caller passes only LEASE_CMD: LEASE_FLEET is in lease.conf
  [[ -z "${SPL_LEASE_OWNER_HOPPED:-}" && -n "${LEASE_FLEET:-}" ]] || return 1
  [[ "${SPOOL_TEST:-}" != 1 || -n "${SPL_DESK_AS_CMD:-}" ]] || return 1
  u="$(stat -c %U "$LEASE_DIR/fleet.run" 2>/dev/null)"
  [[ -n "$u" && "$u" != UNKNOWN && "$u" != "$(id -un)" ]] || return 1
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  do_log "INFO the fleet loop is $u's: this ensure runs as $u"
  SPL_LEASE_OWNER_RC=0
  timeout -k 1 "${LEASE_OWNER_TIMEOUT:-120}" "${as[@]}" "$u" -- env HOME="$(getent passwd "$u" | cut -d: -f6)" SPOOL_ROOT="${SPOOL_ROOT:-}" \
    LEASE_CMD=ensure SPL_LEASE_OWNER_HOPPED="$(id -un)" "${LEASE_RUN:-$PROJ_PATH/run}" -a do_spl_dispatch_lease 7>&- 8>&- || SPL_LEASE_OWNER_RC=$?
  return 0
}

# 0 (and a loud refusal) when lease.conf has no LEASE_FLEET but its newest
# backup has: a writer cut the file without leaving a backup (every action
# writes through spl_lease_conf_write, which leaves one), as on 2026-10-13
# (SPL-1713: three lines, then the file gone). Leaving fleet mode on such a
# file would turn the fleet loop off; ensure keeps it and says what to restore.
# A deliberate exit from fleet mode drops LEASE_FLEET by hand: then remove the
# newer backups too, or stop the loop with LEASE_CMD=stop.
spl_lease_conf_lost_fleet() {
  local bak
  bak="$(ls -t "$LEASE_CONF".bak-* 2>/dev/null | sed -n 1p)"
  [[ -n "$bak" ]] && grep -qE '^LEASE_FLEET=' "$bak" 2>/dev/null || return 1
  spl_lease_log "ensure REFUSED: $LEASE_CONF has no LEASE_FLEET but its newest backup $bak has; the fleet loop keeps running"
  do_log "FATAL $LEASE_CONF lost LEASE_FLEET (its newest backup $bak has it) and no action rewrote it with a backup: restore it from $bak, then LEASE_CMD=ensure. The fleet loop keeps running."
  return 0
}

# Stop one loop by its pid file (never by a command-line pattern: `pkill -f`
# also matches the shell that runs it) and wait for its lock to free.
spl_lease_stop_one() {
  local verb="$1" pid i
  spl_lease_running "$verb" || return 0
  pid="$(cat "$LEASE_DIR/$verb.pid" 2>/dev/null)"
  [[ "$pid" =~ ^[0-9]+$ ]] || { do_log "FATAL $verb runs but $LEASE_DIR/$verb.pid holds no pid"; return 1; }
  kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null
  for i in $(seq 1 50); do spl_lease_running "$verb" || break; sleep 0.1; done
  spl_lease_running "$verb" && { do_log "FATAL $verb loop pid $pid did not stop"; return 1; }
  spl_lease_log "stop $verb pid=$pid"
}

spl_lease_stop() {
  spl_lease_stop_one renew && spl_lease_stop_one watch && spl_lease_stop_one fleet
}

# ---- fleet mode (CLE-77911, owner decision "a", t1 5fe56859) ------------------
# ONE orchestrator and ONE master dispatcher act at a time across every
# machine of a fleet. The lease row lives on the hub (rdb 0094, `spool lease`:
# read, or compare-and-set on gen); the hub's clock ages it, so the machines'
# clocks never have to agree. The priority rule lives HERE, not in the hub.

# The fleet-mode settings; LEASE_MACHINE defaults to the box tag.
spl_fleet_ids() {
  spl_lease_conf
  # the machine = its desk box id, the <box> of <ID>@<box> (fleet naming, t1 2efb3e78)
  LEASE_MACHINE="${LEASE_MACHINE:-$(spl_desk_box_default)}"
  local k
  for k in LEASE_FLEET LEASE_MACHINE; do
    [[ "${!k:-}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL $k is not set (env or $LEASE_CONF)"; return 1; }
  done
  for k in LEASE_PRIORITY LEASE_PRIORITY_ORCH LEASE_PRIORITY_DISPATCH; do
    # the per-role rankings are optional: unset = LEASE_PRIORITY
    [[ "$k" != LEASE_PRIORITY && -z "${!k:-}" ]] && continue
    [[ "${!k:-}" =~ ^[a-z0-9][a-z0-9-]*(,[a-z0-9][a-z0-9-]*)*$ ]] ||
      { do_log "FATAL $k must list the machines, preferred first (e.g. pc,sat)"; return 1; }
    [[ ",${!k}," == *",$LEASE_MACHINE,"* ]] ||
      { do_log "FATAL this machine ($LEASE_MACHINE) is not in $k (${!k})"; return 1; }
  done
  [[ -z "${LEASE_INTERMITTENT:-}" || "$LEASE_INTERMITTENT" =~ ^[a-z0-9][a-z0-9-]*(,[a-z0-9][a-z0-9-]*)*$ ]] ||
    { do_log "FATAL LEASE_INTERMITTENT must list boxes, comma-separated"; return 1; }
  [[ -z "${LEASE_FALLBACK_BOXES:-}" || "$LEASE_FALLBACK_BOXES" =~ ^[a-z0-9][a-z0-9-]*(,[a-z0-9][a-z0-9-]*)*$ ]] ||
    { do_log "FATAL LEASE_FALLBACK_BOXES must list boxes, comma-separated"; return 1; }
  [[ "${LEASE_HOLDDOWN:-300}" =~ ^[0-9]+$ ]] || { do_log "FATAL LEASE_HOLDDOWN must be seconds, got: '$LEASE_HOLDDOWN'"; return 1; }
}

# Resolve how this machine calls the hub. LEASE_HUB_CMD (tests) replaces the
# whole call: it gets `lease <args>` and prints the hub's answer.
spl_fleet_hub_init() {
  [[ -n "${LEASE_HUB_CMD:-}" ]] && return 0
  [[ "${LEASE_TENANT:-}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL LEASE_TENANT is not set (env or $LEASE_CONF)"; return 1; }
  [[ "${LEASE_ENV:-}" =~ ^(dev|prd|self)$ ]] || { do_log "FATAL LEASE_ENV must be dev, prd or self"; return 1; }
  LEASE_DESK_BOX="${LEASE_DESK_BOX:-$(spl_desk_box_default)}"
  ENV="$LEASE_ENV" do_spl_desk_cnf || return 1
  spl_host_spool || return 1
  local LD LB; local -a LAS=()
  spl_fleet_desk_at "$LEASE_TENANT" || { [[ $? -eq 2 ]] && do_log "FATAL $(spl_fleet_locate_cut "$LEASE_TENANT")"; return 1; }
  spl_fleet_hop test -s "$LD/pinned" ||
    { do_log "FATAL $LEASE_DESK_BOX is not pinned in $LEASE_TENANT ($LD): seat a desk there first (do_spl_desk_up)"; return 1; }
}

# ---- a lease desk under its desk user (spec 069 section 8.3.1, SPL-4942) --------
# The loop runs as the box user; a moved desk is 0700 under the desk user, its
# key 0600, and nothing loosens them. The hub calls sign with that key, so no
# status file could serve them: the gate and the calls hop to the owner, the
# way do_spl_desk_move and spl_desk_moved_to read that root. A desk that has
# not moved costs no sudo.
# spl_fleet_desk_at <tenant>: sets LD (the desk dir), LB (the spool binary) and
# LAS (the hop, empty for this user's own desk; the caller declares all three).
# The owner's copy wins over a stub under this user (spl_desk_moved_to: a
# pinned desk there, none here); LB is the owner's too, this user's .local may
# be closed to it. Non-zero: the desk is under a root nobody here can reach;
# 2: the locate was cut, so nothing is known and no stub here may stand in for
# the desk (its key is not the pinned one, SPL-4699; SPL-5119).
# The loop is one thread and holds both roles, so every hop has a limit (R7 W1):
# the locate and spl_fleet_hop here, the calls their own timeout. -k because a
# plain timeout waits as long as a sudo that ignores TERM (2026-11-07, n=1: 32 s
# on a limit of 2). Cut = the desk reads as not reachable for that call.
# The desks are LEASE_ENV's (spl_fleet_env), never the starter's ENV (SPL-5390).
spl_fleet_desk_at() {
  local t="$1" e mv u r h rc
  LD="" LB="${SPL_SPOOL:-}" LAS=()
  # pinned here = this user's desk, first of spl_desk_roots: no fork, this runs per dial
  LD="${SPL_STATE_DIR:-}/desk/$t/$LEASE_DESK_BOX"
  [[ -n "${SPL_STATE_DIR:-}" && -s "$LD/pinned" ]] && return 0
  e="$(spl_fleet_env)"
  mv="$(SPL_DESK_AS_CMD="timeout -k 1 ${LEASE_HOP_TIMEOUT:-5} ${SPL_DESK_AS_CMD:-sudo -n -u}" spl_desk_moved_to "$t" "$LEASE_DESK_BOX" "$e")"; rc=$?
  if (( rc == 0 )); then
    u="${mv%%$'\t'*}"
    r="$(SPOOL_DESK_USER="$u" spl_desk_state_root "$e")" || return 1
    h="$(getent passwd "$u" 2>/dev/null | cut -d: -f6)"
    LD="$r/desk/$t/$LEASE_DESK_BOX" LB="$r/bin/spool"
    read -r -a LAS <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
    LAS+=("$u" -- env "HOME=$h")
    return 0
  fi
  (( rc != 2 )) || { LD=""; return 2; }
  LD="$(spl_desk_dir "$t" "$LEASE_DESK_BOX" "$e")" || [[ $? -eq 1 ]]
}

# spl_fleet_env: the env whose desks the lease reads: LEASE_ENV, else the desk
# resolvers' own default (spl_desk_env). Why (SPL-5390): both desk-reconcile
# crons (ENV=dev and ENV=prd) run the lease ensure, so the prd loop can inherit
# ENV=dev; spl_desk_env reads ENV first, and on sat (11-09 10:12Z start, prd
# t1/sat moved 11-10 05:39Z) every locate searched the dev roots, missed the
# moved desk and signed with the box user's stub: "no private key for sat", ~10 h.
spl_fleet_env() {
  if [[ -n "${LEASE_ENV:-}" ]]; then printf '%s' "$LEASE_ENV"; else spl_desk_env; fi
}

# spl_fleet_locate_cut <tenant>: what a cut locate (spl_fleet_desk_at rc 2) says.
spl_fleet_locate_cut() {
  echo "the hop to its owner was cut locating $LEASE_DESK_BOX of $1 (no answer in ${LEASE_HOP_TIMEOUT:-5} s)"
}

# spl_fleet_hop <cmd...>: a short read through the caller's LAS, under the hop's
# limit; no hop (this user's own desk) = the command itself, no extra fork.
spl_fleet_hop() {
  (( ${#LAS[@]} )) || { "$@"; return; }
  timeout -k 1 "${LEASE_HOP_TIMEOUT:-5}" "${LAS[@]}" "$@"
}

# spl_fleet_action_as: LAS for a ./run action that goes through LEASE_TENANT's
# desk; empty when the loop knows no desk (the tests' stub hub) or cannot reach
# it. A cut locate leaves it empty too: the action starts as the caller, and
# what it posts or reads locates the desk again on its own.
spl_fleet_action_as() {
  LAS=()
  [[ -n "${SPL_STATE_DIR:-}" && -n "${LEASE_TENANT:-}" && -n "${LEASE_DESK_BOX:-}" ]] || return 0
  spl_fleet_desk_at "$LEASE_TENANT" 2>/dev/null || LAS=()
  return 0
}

# ---- one hung dial is not "unreachable" (SPL-2246, 2026-10-16) ----------------
# 17:14-18:40Z sat logged HUB-UNREACHABLE 21 times, every one "failed to send
# handshake request ... terminated signal received": the /v1/ws upgrade got no
# answer and the 30 s timeout killed the call, while the next dial (fleet-show
# 2.1 s, a curl upgrade 0.03 s) was answered. A fresh dial is a new request, so
# a try now gets LEASE_HUB_TIMEOUT (12 s; a good one takes ~1 s), and a "hub
# unreachable" or timed-out try is retried LEASE_HUB_TRIES - 1 more times after
# LEASE_HUB_RETRY_SLEEP (2 s): 26 s worst case, under the old 30 s. A retried
# compare-and-set is safe: had the lost try landed, the retry's --if-gen loses
# and its answer names this holder. Every try is one line in <LEASE_DIR>/dial.log.

# The call goes to LEASE_TENANT, or to LEASE_AT_TENANT (the copies below)
# through this machine's desk pinned THERE; the stub gets it as LEASE_HUB_TENANT.
spl_fleet_hub() {
  local tries="${LEASE_HUB_TRIES:-2}" n=1 out rc t0
  [[ "$tries" =~ ^[1-9]$ ]] || tries=2
  while :; do
    t0="$(date +%s%N)"
    out="$(spl_fleet_hub_once "$@" 2>&1)"; rc=$?
    spl_fleet_dial_log "$t0" "$rc" "$n" "$out" "$@"
    if (( rc != 0 && n < tries )) && [[ $rc == 124 || "$out" == *"hub unreachable"* ]]; then
      n=$((n + 1)); sleep "${LEASE_HUB_RETRY_SLEEP:-2}"; continue
    fi
    [[ -n "$out" ]] && printf '%s\n' "$out"
    return "$rc"
  done
}

spl_fleet_hub_once() {
  local t="${LEASE_AT_TENANT:-${LEASE_TENANT:-}}"
  if [[ -n "${LEASE_HUB_CMD:-}" ]]; then LEASE_HUB_TENANT="${LEASE_AT_TENANT:-}" "$LEASE_HUB_CMD" lease "$@"; return; fi
  local LD LB; local -a LAS=()
  spl_fleet_desk_at "$t" || { [[ $? -eq 2 ]] && spl_fleet_locate_cut "$t"; return 1; }
  # spl_desk_spool's environment, under a timeout: a hung dial must not stall the tick
  timeout -k 1 "${LEASE_HUB_TIMEOUT:-12}" "${LAS[@]}" env SPOOL_ROOT="$LD/spool" SPOOL_KEYS_DIR="$LD/keys" SPOOL_BOX_ID="$LEASE_DESK_BOX" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$t" "$LB" lease "$@"
}

# spl_fleet_dial_log <start ns> <rc> <try> <output> <args...>: one line per try
# (start, ms, rc, try, tenant, the call, the error); past 2 MB it keeps the
# newest 5000 lines. No LEASE_DIR (a caller outside the loop), no log.
spl_fleet_dial_log() {
  [[ -n "${LEASE_DIR:-}" && -d "$LEASE_DIR" ]] || return 0
  local t0="$1" rc="$2" n="$3" out="$4" f="$LEASE_DIR/dial.log" ms err=ok; shift 4
  ms=$(( ($(date +%s%N) - t0) / 1000000 ))
  (( rc == 0 )) || err="$(tr '\n' ' ' <<<"$out" | cut -c1-240)"
  printf '%s ms=%s rc=%s try=%s tenant=%s %s :: %s\n' "$(date -u -d "@$((t0 / 1000000000))" +%FT%TZ)" "$ms" "$rc" "$n" \
    "${LEASE_AT_TENANT:-${LEASE_TENANT:-}}" "$*" "$err" >>"$f" 2>/dev/null || return 0
  if (( $(stat -c %s "$f" 2>/dev/null || echo 0) > 2097152 )); then
    tail -n 5000 "$f" >"$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f"
  fi
  return 0
}

# ---- the lease in every served tenant (spec 059 S5 gap, c-043) ----------------
# The hub routes a role's channel post (S5) from the lease rows of the post's
# OWN tenant, and the lease lived in LEASE_TENANT only, so every other tenant
# fanned a post out to every dispatcher box (prd 2026-10-02: csitea 4/4 posts
# to both boxes). The lease stays fleet-wide - ONE decision, made in
# LEASE_TENANT - and the machine that holds it copies the holder into the same
# (fleet, role) row of every other tenant it serves, right after each won
# write. Only the holder copies, so a dead holder's copies go stale with it
# (180 s) and the hub fans out as before; the next holder overwrites them. The
# hub needs no cross-tenant read: each copy is written by this machine's own
# desk key pinned in that tenant.

# The tenants copied to: LEASE_MIRROR_TENANTS (space-separated; set = exact
# list), else every tenant where this machine's desk box is pinned, minus
# LEASE_TENANT and the test workspaces. A tenant pinned under two roots is
# copied once.
spl_fleet_mirror_tenants() {
  if [[ -n "${LEASE_MIRROR_TENANTS+x}" ]]; then echo "$LEASE_MIRROR_TENANTS"; return 0; fi
  [[ -n "${SPL_STATE_DIR:-}" && -n "${LEASE_DESK_BOX:-}" ]] || return 0
  local p t seen=" "
  while IFS= read -r -u 9 p; do
    t="${p%/"$LEASE_DESK_BOX"/pinned}"; t="${t##*/}"
    [[ "$t" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$t" != "${LEASE_TENANT:-}" && "$seen" != *" $t "* ]] || continue
    spl_test_workspace "$t" && continue
    seen+="$t "; printf '%s ' "$t"
  done 9< <(spl_fleet_mirror_pins)
}

# spl_fleet_mirror_pins: every non-empty pin of this desk box, one path per
# line. spl_desk_glob walks the roots this user can enter; a root closed to it
# (a moved desk, 0700 under the desk user, SPL-5120) is listed through its
# owner, one hop per root under the hop's limit. No sudo rule or a cut hop: that
# root lists nothing, this pass copies the rest, and the log says so once until
# the root lists again: its tenants are in no list a COPY-FAILED could name.
spl_fleet_mirror_pins() {
  local p u r mark rc e
  local -a as=()
  e="$(spl_fleet_env)"
  while IFS= read -r p; do [[ -s "$p" ]] && printf '%s\n' "$p"; done < <(spl_desk_glob "*/$LEASE_DESK_BOX/pinned" "$e")
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  while IFS=$'\t' read -r u r; do
    [[ -n "$r" ]] && ! spl_desk_root_enterable "$r/desk" || continue
    mark="mirror-root.${r//[^A-Za-z0-9]/_}"; rc=0
    timeout -k 1 "${LEASE_HOP_TIMEOUT:-5}" "${as[@]}" "$u" -- find "$r/desk" -mindepth 3 -maxdepth 3 -type f -size +0 \
      -path "*/$LEASE_DESK_BOX/pinned" 2>/dev/null || rc=$?
    if (( rc != 0 )); then
      spl_fleet_once "$mark" "COPY-ROOT-UNREAD $r: the hop to $u failed (rc $rc), its tenants get no copy"
    elif [[ -f "$LEASE_DIR/fleet.$mark" ]]; then
      rm -f "$LEASE_DIR/fleet.$mark"; spl_lease_log "COPY-ROOT $r: listed again"
    fi
  done < <(spl_desk_roots "$e")
  return 0
}

# spl_fleet_mirror_bg <role> <holder>: the copies of one won write, off the loop
# thread (SPL-5120): 2 dials per tenant through the hop are 258..540 ms each, 10
# tenants and 2 roles about 11..22 s a tick, and a slow tenant must not delay
# the role's own write (LEASE_STALE 180). The own write is already done here. One
# pass per role at a time (flock): a pass still running skips the next one, which
# the next won write makes up. The loop's lock fds are closed, so a pass outliving
# the loop cannot hold "is it running". LEASE_MIRROR_WAIT=1 keeps it in front.
spl_fleet_mirror_bg() {
  local role="$1" holder="$2"
  if [[ "${LEASE_MIRROR_WAIT:-0}" == 1 ]]; then spl_fleet_mirror_out "$role" "$holder"; return 0; fi
  ( ( flock -n 9 || { spl_lease_log "COPY-SKIPPED $role: the previous pass still runs"; exit 0; }; spl_fleet_mirror_out "$role" "$holder" ) 9>"$LEASE_DIR/fleet.$role.mirror.lock" 7>&- 8>&- & ) 2>/dev/null
  return 0
}

# spl_fleet_mirror_out <role> <holder>: write <holder> into every copy (read
# its gen, then compare-and-set). A failure is logged once per tenant until it
# clears and costs only that tenant its copy: a pass is off the loop thread, so
# a hung tenant spends its own limit (LEASE_MIRROR_TIMEOUT, 10 s) and the ones
# after it are still served.
spl_fleet_mirror_out() {
  local role="$1" holder="$2" t out FH FG FA FW
  for t in $(spl_fleet_mirror_tenants); do
    if out="$(LEASE_AT_TENANT="$t" LEASE_HUB_TIMEOUT="${LEASE_MIRROR_TIMEOUT:-10}" LEASE_HUB_TRIES=1 spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" 2>&1)" &&
       spl_fleet_read "$out" &&
       out="$(LEASE_AT_TENANT="$t" LEASE_HUB_TIMEOUT="${LEASE_MIRROR_TIMEOUT:-10}" LEASE_HUB_TRIES=1 spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" --holder "$holder" --if-gen "$FG" 2>&1)" &&
       spl_fleet_read "$out" && [[ "$FW" == true ]]; then
      [[ -f "$LEASE_DIR/fleet.$role.copy.$t" ]] && { rm -f "$LEASE_DIR/fleet.$role.copy.$t"; spl_lease_log "COPY $role in $t: written again ($holder)"; }
      continue
    fi
    spl_fleet_once "$role.copy.$t" "COPY-FAILED $role in $t: $(tr '\n' ' ' <<<"$out" | cut -c1-200)"
  done
  return 0
}

# spl_fleet_read <json>: sets FH (holder), FG (gen), FA (age_s), FW (won), FB
# (the box whose session wrote the row: not the holder's box after a hand-off).
spl_fleet_read() {
  local line
  # "|", not @tsv: a tab is IFS whitespace, so an empty holder would collapse
  line="$(jq -r '[.holder // "", .gen // 0, .age_s // -1, .won // false, .box // ""] | map(tostring) | join("|")' <<<"$1" 2>/dev/null)" || return 1
  IFS='|' read -r FH FG FA FW FB <<<"$line"
  [[ "$FG" =~ ^[0-9]+$ && "$FA" =~ ^-?[0-9]+$ ]]
}

# 0 when FA is a silence to act on: 0..LEASE_AGE_MAX (1 day) s. Below 0 is no
# row; past a day is no data (SPL-2654: an epoch-sized age, 2026-10-20).
spl_fleet_age_known() { [[ "$FA" =~ ^[0-9]+$ ]] && (( FA <= ${LEASE_AGE_MAX:-86400} )); }

# spl_fleet_age_write <role> <now>: <dir>/fleet.<role>.age "<holder> <FA> <now>"
# for the asks tick; an age it cannot be is written as "-", no data, and an
# AGE-UNKNOWN line is logged once (SPL-2654).
spl_fleet_age_write() {
  local fa=-
  if spl_fleet_age_known; then fa="$FA"; rm -f "$LEASE_DIR/fleet.$1.age-unknown"
  elif (( FG > 0 )); then spl_fleet_once "$1.age-unknown" "AGE-UNKNOWN $1: the hub answers ${FH:-none} silent ${FA}s (over ${LEASE_AGE_MAX:-86400}s or below 0): no data"; fi
  printf '%s %s %s\n' "${FH:-none}" "$fa" "$2" > "$LEASE_DIR/fleet.$1.age" 2>/dev/null || true
}

# spl_fleet_rank <machine> <role>: its 0-based rank in the role's ranking
# (LEASE_PRIORITY_ORCH / LEASE_PRIORITY_DISPATCH, else LEASE_PRIORITY);
# unknown = last.
spl_fleet_rank() {
  local i=0 m k="LEASE_PRIORITY_${2^^}" p="LEASE_PIN_BOX_${2^^}"
  # a pinned box (spl_fleet_pin) ranks before every other box of the role
  if [[ -n "${2:-}" && -n "${!p:-}" ]]; then [[ "$1" == "${!p}" ]] && { echo 0; return; }; i=1; fi
  [[ -n "${2:-}" && -n "${!k:-}" ]] || k=LEASE_PRIORITY
  IFS=, read -ra _ms <<<"${!k}"
  for m in "${_ms[@]}"; do [[ "$m" == "$1" ]] && { echo "$i"; return; }; i=$((i + 1)); done
  echo "$i"
}

# ---- a role pinned to a box (SPL-2643, do_spl_role_move) ----------------------
# Owner HUM-10 (csitea 1be68c11, msg f1fd503c): "move the orchestrator to the
# sat box". The ranking lives in each machine's lease.conf, so a move written
# there on one box ping-pongs with the boxes that still rank another first.
# The pin is one more hub lease row, (fleet, "pin-<role>"), holder
# "<seat>@<box>", written by do_spl_role_move: every box reads the same row,
# so every box ranks the pinned box first for that role (spl_fleet_rank), and
# the role moves by the usual handback (LEASE_HOLDDOWN, then one LEASE_PERIOD
# before the new seat is told ACTIVE). An intermittent box that is pinned
# hands back too. Nothing else changes: a pinned box whose seat cannot act
# goes stale and the role fails over as before; the pin brings it back once
# the seat is able again. The pin ends when its row is older than
# LEASE_PIN_TTL on the hub's clock (default 86400 s, 0 = never; env or
# lease.conf) or when do_spl_role_move writes it to box "none" (TO_BOX=none).
# Read every LEASE_PIN_READ s (60), cached in <dir>/fleet.<role>.pin as
# "<read epoch> <holder|-> <age at read>"; a failed read keeps the last one.
# Off with LEASE_PIN=0, and under the LEASE_HUB_CMD stub unless LEASE_PIN=1.

spl_fleet_pin_on() {
  [[ "${LEASE_PIN:-}" != 0 ]] && [[ -z "${LEASE_HUB_CMD:-}" || "${LEASE_PIN:-}" == 1 ]]
}

# spl_fleet_pin <role>: sets LEASE_PIN_BOX_<ROLE> to the box the role is
# pinned to, empty for none; a change (an expiry too) is logged once.
spl_fleet_pin() {
  local role="$1" f="$LEASE_DIR/fleet.$1.pin" now at=0 h=- a=-1 prev out ttl="${LEASE_PIN_TTL:-86400}" box=""
  local FH FG FA FW FB
  spl_fleet_pin_on || { printf -v "LEASE_PIN_BOX_${role^^}" '%s' ""; return 0; }
  now="$(spl_lease_now)"
  [[ -s "$f" ]] && read -r at h a < "$f"
  [[ "$at" =~ ^[0-9]+$ && "$a" =~ ^-?[0-9]+$ && -n "$h" ]] || { at=0 h=- a=-1; }
  if (( now - at >= ${LEASE_PIN_READ:-60} )) &&
     out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "pin-$role" 2>&1)" && spl_fleet_read "$out"; then
    at="$now" h="${FH:--}" a="$FA"
    (( FG == 0 )) && h=- a=-1
    printf '%s %s %s\n' "$at" "$h" "$a" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
  fi
  [[ "$h" == *@* && "${h##*@}" != none ]] && (( a >= 0 )) && { [[ "$ttl" == 0 ]] || (( a + now - at < ttl )); } &&
    box="${h##*@}"
  prev="$(cat "$LEASE_DIR/fleet.$role.pin-box" 2>/dev/null)"
  if [[ "$box" != "$prev" ]]; then
    echo "$box" > "$LEASE_DIR/fleet.$role.pin-box"
    spl_lease_log "PIN $role: ${prev:-none} -> ${box:-none} (row $h, LEASE_PIN_TTL ${ttl}s)"
  fi
  printf -v "LEASE_PIN_BOX_${role^^}" '%s' "$box"
  return 0
}

# ---- the beat-health demotion (t1 3cfc236e, the 2026-10-11 lesson) ----------
# On 2026-10-11 one box's uplink degraded for 3.5 h (beats 60 -> 1..23 per
# 10 min) and dispatch was moved off it by hand. Now a box the hub's beats call
# degraded or recovering (lib/bash/funcs/spl-box-health.func.sh) ranks after
# every healthy box for both roles; a recovering box gets its configured rank
# back only after hold_min (30) of healthy beats. Why 30 min: that night the
# beats never held a healthy 10-min window between 01:50 and 05:20Z, and a role
# handback costs a dispatcher change, so one flap inside half an hour moves
# nothing twice. Every box reads the same hub beats (judged on the hub's
# clock), so the boxes agree; LEASE_PRIORITY_* stays the base order, no file
# is rewritten. The read is cached in <dir>/fleet.health (LEASE_HEALTH_TTL,
# 60 s); a failed read keeps the last good one while it is younger than the
# hold-down, else no box is demoted (the configured order, as before).

# spl_fleet_health_get: prints the verdicts object ({} = none judged).
spl_fleet_health_get() {
  local f="$LEASE_DIR/fleet.health" now at=0 v out ttl="${LEASE_HEALTH_TTL:-60}"
  [[ "${LEASE_HEALTH:-1}" == 0 ]] && { echo '{}'; return 0; }
  [[ -n "${LEASE_HUB_CMD:-}" && -z "${LEASE_BEATS_CMD:-}" ]] && { echo '{}'; return 0; }
  now="$(spl_lease_now)"
  [[ -s "$f" ]] && read -r at v < "$f"
  [[ "$at" =~ ^[0-9]+$ ]] || at=0
  # a read in this same second is reused (TTL 0 included): one tick reads the beats once
  (( now - at < ttl || now == at )) && [[ -n "${v:-}" ]] && { echo "$v"; return 0; }
  spl_box_health_cnf
  if out="$(spl_box_health_verdicts "$(spl_fleet_beats --since "$(spl_box_health_since)" 2>&1)")"; then
    printf '%s %s\n' "$now" "$out" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
    rm -f "$LEASE_DIR/fleet.health.unread"
    echo "$out"; return 0
  fi
  spl_fleet_once health.unread "HEALTH-UNREAD: the hub's box beats did not read: the last good read is kept for the hold-down, then the configured order"
  if [[ -n "${v:-}" ]] && (( now - at <= BH_HOLD_S )); then echo "$v"; else echo '{}'; fi
}

# spl_fleet_beats ARGS: `spool box-beat list ARGS` through the lease desk.
spl_fleet_beats() {
  # shellcheck disable=SC2086 # a command line, split on purpose
  if [[ -n "${LEASE_BEATS_CMD:-}" ]]; then $LEASE_BEATS_CMD box-beat list "$@"; return; fi
  local LD LB; local -a LAS=()
  spl_fleet_desk_at "$LEASE_TENANT" || return 1
  timeout -k 1 "${LEASE_HUB_TIMEOUT:-30}" "${LAS[@]}" env SPOOL_ROOT="$LD/spool" SPOOL_KEYS_DIR="$LD/keys" SPOOL_BOX_ID="$LEASE_DESK_BOX" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$LEASE_TENANT" "$LB" box-beat list "$@"
}

# spl_fleet_eff_rank <machine> <role> <verdicts>: the configured rank, plus
# 1000 while the machine is degraded or recovering (after every healthy box,
# the demoted ones still in their configured order).
spl_fleet_eff_rank() {
  local r st
  r="$(spl_fleet_rank "$1" "$2")"
  st="$(jq -r --arg b "$1" '.[$b].state // "unknown"' <<<"$3" 2>/dev/null)"
  [[ "$st" == degraded || "$st" == recovering ]] && r=$((r + 1000))
  echo "$r"
}

# spl_fleet_outranks <me> <holder> <role>: 0 when me ranks before the holder.
# A demotion that decides it (the configured order says otherwise) is logged
# once per holder until it clears.
spl_fleet_outranks() {
  local me="$1" hm="$2" role="$3" v rm rh
  v="$(spl_fleet_health_get)"
  rm="$(spl_fleet_eff_rank "$me" "$role" "$v")" rh="$(spl_fleet_eff_rank "$hm" "$role" "$v")"
  if (( rm < rh )) && (( $(spl_fleet_rank "$me" "$role") >= $(spl_fleet_rank "$hm" "$role") )); then
    spl_fleet_once "$role.demoted.$hm" "DEMOTED $role: $hm ranks last ($(jq -r --arg b "$hm" '"\(.[$b].state): \(.[$b].why)"' <<<"$v")): $me ranks before it"
  else
    rm -f "$LEASE_DIR/fleet.$role.demoted.$hm"
  fi
  (( rm < rh ))
}

# ---- the bench alert (t1 3cfc236e, HUM-10 "yes", msg 0c2817c5) ----------------
# One line in the lease tenant's #alerts per CHANGE of a box's bench state:
# benched = degraded or recovering (no new lanes, last for the roles), back =
# healthy again after the hold-down. Every box records every box's state in
# <dir>/fleet.bench on every tick, from the same hub beats on the hub's clock,
# so every box sees the same change; only ONE box posts it, the first box of
# the orch order (LEASE_PRIORITY_ORCH, else LEASE_PRIORITY) that is healthy
# and is not the box itself (the box alone in the fleet only for itself). Not
# the orch holder: the demotion moves the orch role in the very tick of the
# change, and the old and the new holder would both post it. A box seen for
# the first time (a new state file, a box not judged before) is recorded, not
# posted. LEASE_ALERT=0 turns it off; LEASE_ALERT_CMD (tests) replaces the
# post (the text on stdin); with the LEASE_HUB_CMD stub and no LEASE_ALERT_CMD
# it is only logged. The real post is do_spl_desk_post from LEASE_ORCH's desk,
# in the background like the owner DM.
# A benched line that never landed (the post failed, or no healthy box could
# post it: both boxes down, 2026-10-11 16:12Z) is not sent again. The one back
# line names that time: "back after N healthy min (benched since <UTC>; the
# benched alert could not be delivered)". Re-sending the bench line at
# recovery would be a second post for a state that has already ended, and it
# can land twice when the first post was only slow. The record is
# <dir>/fleet.bench.sent.<box> (SPL-5687: "<UTC> <st> <msg> <esc> <author>",
# then the bench line; see "one post per bench episode" below). Since SPL-5687
# a bench is posted only after the debounce and the back edits that post.
# The benched line names the verdict and its why (spl_box_health_verdicts):
# "Box <box> benched (recovering: healthy for 1260s < hold 1800s; 61 of 60 ...)"
# explains a box that beats fine now but had a bad window inside the hold.
# ONE verdict per box (SPL-4200): <dir>/fleet.bench.v holds the verdicts the
# bench judged (after the stall view: a box a hub stall explains reads
# healthy there, with its .stall mark), each with .bench, the value
# fleet.bench records for it. It held the raw read before, so in a stall the
# two files told two stories; the raw read, the "nothing changed" cache, is
# <dir>/fleet.bench.raw now. A tick the stall holds writes neither file.

# spl_fleet_bench_tick: record every judged box's bench state, act on the
# changes and the timers this machine owns. One jq: line 1 the new state, then
# one tab-separated row (kind, box, poster, line) per change (benched, back)
# and per box still benched (still: the debounce and the escalation timers,
# SPL-5687). The poster of <box>: the first box of the orch order, then
# the other judged boxes, that is healthy and is not <box>; else <box> itself
# when healthy (alone in the fleet); else nobody.
spl_fleet_bench_tick() {
  [[ "${LEASE_ALERT:-1}" == 0 ]] && return 0
  local v f="$LEASE_DIR/fleet.bench" old='{}' out new k="LEASE_PRIORITY_ORCH"
  local line kind box who raw
  v="$(spl_fleet_health_get)"
  [[ "$v" == '{}' || -z "$v" ]] && return 0
  # the same verdicts as the last tick judged (the cached read) and no timer due: nothing can have changed
  [[ -s "$f.raw" && "$(<"$f.raw")" == "$v" ]] && ! spl_fleet_bench_due && return 0
  [[ -n "${BH_BEAT_S:-}" ]] || spl_box_health_cnf
  # a hub stall: every box alert held (rc 1), the boxes it explains count healthy
  raw="$v"; v="$(spl_fleet_stall_view "$raw")" || return 0
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  [[ -s "$f" ]] && old="$(<"$f")"
  out="$(jq -rn --argjson v "$v" --arg old "$old" --arg prio "${!k}" \
    --argjson e "$(( BH_WINDOW_S / BH_BEAT_S ))" --argjson w "$(( BH_WINDOW_S / 60 ))" --argjson h "$(( BH_HOLD_S / 60 ))" '
    ($old | try fromjson catch {} | if type == "object" then . else {} end) as $old
    | ($old + ($v | map_values(if .state == "healthy" then "ok" else "benched" end))) as $new
    | (($prio | split(",") | map(select(. != ""))) + ($v | keys)) as $order
    | def poster($b): [$order[] | select(. != $b and $v[.].state == "healthy")][0]
        // (if $v[$b].state == "healthy" then $b else null end);
    ($new | tojson),
    ($v | keys[] as $b | select($old[$b] != null and ($old[$b] != $new[$b] or $new[$b] == "benched"))
      | (poster($b) // "-") as $who
      | if $new[$b] == "benched" then
          $v[$b] | "\(if $old[$b] == "benched" then "still" else "benched" end)\t\($b)\t\($who)\tBox \($b) benched (\(.state // "benched")\(if .why == null then "" else ": \(.why)" end); \(.n) of \($e) heartbeats in \($w) min, last \(if .age == null then "none" else "\(.age) s ago" end)) (no new lanes, last for the roles)"
        else "back\t\($b)\t\($who)\tBox \($b) back after \($h) healthy min" end)')" || return 0
  printf '%s\n' "$raw" > "$f.raw"
  { IFS= read -r new; printf '%s\n' "$new" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
    jq -c --argjson b "$new" 'with_entries(.value.bench = $b[.key])' <<<"$v" > "$f.v.tmp.$$" && mv -f "$f.v.tmp.$$" "$f.v"
    while IFS=$'\t' read -r kind box who line; do
      [[ -n "${kind:-}" ]] && spl_fleet_bench_change "$kind" "$box" "$who" "$line"
    done; } <<<"$out"
  return 0
}

# ---- the common-mode gate (SPL-3196, alerts fix round row 05) ----------------
# Triage B1 (csi-spl-doc/doc/md/alerts-fix-round-plan.md 2.4): one hub stall
# stops every box's beats at once. Every box goes recovering, no healthy box is
# left to post, each bench is recorded as not delivered and comes back as "the
# benched alert could not be delivered", and a seatless holder raises
# NO-LOCAL-AGENT: one hub fault read as a failure of every box, posted through
# the hub that caused it. The GCP policies already page a hub stall. A stall
# episode starts when
#  - the watchdog's <dir>/wd/held marker exists (the hub answers, its beat path
#    fails), or spl_wd_hub_reachable fails (asked only while a box is not
#    healthy, and only where the watchdog is loaded and has a hub to ask), or
#  - every judged box (2 or more) is degraded or recovering and their last
#    beat gaps (> max_gap_s) start within max_gap_s of each other and overlap,
#    measured on one more beats read per episode.
# Its record is <dir>/fleet.hub-stall, "<start> <end> <src> <posted>" (epochs;
# src l = a live signal, b = the beats). A box whose last bad time (degraded:
# its last beat; recovering: the end of its bad window, from its why) lies in
# start..end widened by max_gap_s is explained by the stall: while one is still
# silent every box alert is held; one that beats again counts as healthy. When
# no box is silent any more the stall posts its one line, "Hub stall
# <start>..<end>: box alerts held", from one box (the first of the orch order
# that beats, else the first judged; a live-signal stall from this box). The
# record goes when no box is explained any more. One box degraded alone is
# benched as before.

spl_fleet_utc() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# spl_fleet_hub_stalled: 0 while this box sees the hub stall live.
spl_fleet_hub_stalled() {
  [[ -e "$LEASE_DIR/wd/held" ]] && return 0
  declare -F spl_wd_hub_reachable >/dev/null || return 1
  [[ -n "${WD_HUB_PROBE_CMD:-}" || ( -n "${SPL_HUB_URL:-}" && -z "${LEASE_HUB_CMD:-}" ) ]] || return 1
  ! spl_wd_hub_reachable
}

# spl_fleet_stall_gaps VERDICTS NOW: "<start> <end>", the window that every
# judged box's last beat gap (an open one ends at NOW) shares; rc != 0 = none.
spl_fleet_stall_gaps() {
  local b
  b="$(spl_fleet_beats --since "$(spl_box_health_since)" 2>/dev/null)" || return 1
  TZ=UTC jq -er --argjson v "$1" --argjson now "$2" --argjson gap "$BH_MAX_GAP_S" '
    def epoch: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | (try fromdateiso8601 catch null); # TZ=UTC jq
    [(.rows // [])[] | select(type == "object" and (.box | type) == "string")
      | {box, t: (.beat_at | tostring | epoch)} | select(.t != null)]
    | (group_by(.box) | map({key: .[0].box, value: (map(.t) | sort)}) | from_entries) as $ts
    | [$v | keys[] | ($ts[.] // []) as $t
        | if ($t | length) == 0 then null
          elif $now - $t[-1] > $gap then [$t[-1], $now]
          else ([range(1; $t | length) | select($t[.] - $t[. - 1] > $gap) | [$t[. - 1], $t[.]]] | last) end] as $g
    | select(($g | length) >= 2 and all($g[]; . != null))
    | ([$g[][0]] | max) as $s | ([$g[][1]] | min) as $e
    | select($s < $e and $s - ([$g[][0]] | min) <= $gap) | "\($s) \($e)"' <<<"$b"
}

# spl_fleet_stall_marks VERDICTS NOW START END: the verdicts, each box the stall
# explains marked .stall = "silent" (degraded since it) or "beats" (recovering from it).
spl_fleet_stall_marks() {
  jq -c --argjson now "$2" --argjson lo "$(( $3 - BH_MAX_GAP_S ))" --argjson hi "$(( $4 + BH_MAX_GAP_S ))" 'map_values(
    (if .state == "degraded" then (if .age == null then null else $now - .age end)
     elif .state == "recovering" then ((.why // "") | (capture("healthy for (?<x>[0-9]+)s").x // null)
       | if . == null then null else $now - tonumber end)
     else null end) as $lb
    | if $lb != null and $lb >= $lo and $lb <= $hi then . + {stall: (if .state == "degraded" then "silent" else "beats" end)} else . end)' <<<"$1"
}

# spl_fleet_stall_line MARKS START END SRC: the stall's one line, from one box.
spl_fleet_stall_line() {
  local k=LEASE_PRIORITY_ORCH who="$LEASE_MACHINE"
  [[ "${LEASE_ALERT:-1}" == 0 ]] && return 0
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  [[ "$4" == l ]] || who="$(jq -r --arg p "${!k:-}" '. as $v | (($p | split(",") | map(select(. != "" and $v[.] != null))) + keys) as $o
    | ([$o[] | select($v[.].state == "healthy" or $v[.].stall == "beats")][0]) // $o[0]' <<<"$1")"
  [[ "$who" == "$LEASE_MACHINE" ]] || return 0
  spl_fleet_alert_post "Hub stall $(spl_fleet_utc "$2")..$(spl_fleet_utc "$3"): box alerts held" hub-stall || true
}

# spl_fleet_stall_write START END SRC POSTED: the episode record.
spl_fleet_stall_write() {
  local f="$LEASE_DIR/fleet.hub-stall"
  printf '%s %s %s %s\n' "$@" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
}

# spl_fleet_stall_view VERDICTS: the verdicts the box alerts judge, every box
# the stall explains counted healthy; rc 1 = a stall holds every box alert now.
spl_fleet_stall_view() {
  local v="$1" f="$LEASE_DIR/fleet.hub-stall" now s="" e="" src="" posted=0 w m
  [[ -n "${BH_MAX_GAP_S:-}" ]] || spl_box_health_cnf
  now="$(spl_lease_now)"
  [[ -s "$f" ]] && read -r s e src posted < "$f"
  if jq -e 'any(.[]; .state != "healthy")' >/dev/null 2>&1 <<<"$v" && spl_fleet_hub_stalled; then
    [[ -n "$s" ]] || { s="$now" src=l posted=0; spl_lease_log "HUB-STALL from $(spl_fleet_utc "$now"), live (wd/held or the hub probe): box alerts held"; }
    spl_fleet_stall_write "$s" "$now" "$src" "$posted"; return 1
  fi
  if [[ -z "$s" ]] && jq -e 'length >= 2 and all(.[]; .state != "healthy")' >/dev/null 2>&1 <<<"$v" &&
      w="$(spl_fleet_stall_gaps "$v" "$now")"; then
    read -r s e <<<"$w"; src=b posted=0
    spl_lease_log "HUB-STALL $(spl_fleet_utc "$s")..$(spl_fleet_utc "$e"): every box's beats stopped together; box alerts held"
  fi
  [[ -n "$s" ]] || { echo "$v"; return 0; }
  m="$(spl_fleet_stall_marks "$v" "$now" "$s" "$e")" || { echo "$v"; return 0; }
  if jq -e 'any(.[]; .stall == "silent")' >/dev/null <<<"$m"; then spl_fleet_stall_write "$s" "$e" "$src" "$posted"; return 1; fi
  [[ "$posted" == 1 ]] || { spl_fleet_stall_line "$m" "$s" "$e" "$src"; posted=1; }
  if ! jq -e 'any(.[]; .stall != null)' >/dev/null <<<"$m"; then
    rm -f "$f"; spl_lease_log "HUB-STALL over: $(spl_fleet_utc "$s")..$(spl_fleet_utc "$e"), every box judged on its own beats again"
    echo "$v"; return 0
  fi
  spl_fleet_stall_write "$s" "$e" "$src" "$posted"
  jq -c 'map_values(if .stall != null then .state = "healthy" else . end)' <<<"$m"
}

# ---- one post per bench episode (SPL-5687, alerts panel task 7) --------------
# A bench is posted only when the box is still benched LEASE_ALERT_DEBOUNCE_S
# (300) after it started: a bench that ends sooner (the 40 s blips) posts
# nothing. The back edits the bench post in place (do_spl_desk_edit, as the
# asks alert clears its one post): "Box <box> benched <since>..<now> (<dur>),
# back after 30 healthy min. Was: <bench line>". A box still benched
# LEASE_ALERT_ESCALATE_S (3600, 0 = never) after it started gets ONE more post,
# so a long outage is not a single quiet line.
# The record: <dir>/fleet.bench.sent.<box>, line 1 "<since UTC> <st> <msg>
# <esc> <author>", line 2 the bench line. st: p = in the debounce, 1 = the bench
# post landed (msg = its id, - unknown; author = the desk agent that posted it,
# the only one that may edit it), 0 = it did not land or no box could post it,
# n = another box posts it. esc 1 = the escalation is done.
# LEASE_ALERT_CMD (tests) gets LEASE_ALERT_OP=post|edit and LEASE_ALERT_MSG;
# a post may print the msg id.

# spl_fleet_bench_rec_read BOX: set the caller's since st msg esc by text; rc 1 = none.
spl_fleet_bench_rec_read() {
  local f="$LEASE_DIR/fleet.bench.sent.$1"
  since="" st="" msg="" esc="" by="" text=""
  [[ -s "$f" ]] || return 1
  { read -r since st msg esc by; IFS= read -r text; } <"$f" || true
  [[ -n "$since" ]] || return 1
  st="${st:-0}" msg="${msg:--}" esc="${esc:-0}" by="${by:--}"
}

# spl_fleet_bench_rec_write BOX SINCE ST MSG ESC AUTHOR TEXT
spl_fleet_bench_rec_write() {
  local f="$LEASE_DIR/fleet.bench.sent.$1"
  printf '%s %s %s %s %s\n%s\n' "$2" "$3" "$4" "$5" "$6" "$7" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
}

# spl_fleet_bench_sent_ok BOX SINCE [MSG]: the post landed, for this episode only.
spl_fleet_bench_sent_ok() {
  local since st msg esc by text id="${3:-}"
  spl_fleet_bench_rec_read "$1" || return 0
  [[ "$since" == "$2" ]] || return 0
  [[ "$id" =~ ^[A-Za-z0-9._:-]+$ ]] || id=-
  spl_fleet_bench_rec_write "$1" "$since" 1 "$id" "$esc" "${LEASE_ORCH:--}" "$text"
}

spl_fleet_bench_sent_clear() { rm -f "$LEASE_DIR/fleet.bench.sent.$1"; }

# spl_fleet_dur SECONDS: "3 h 50 min" / "12 min".
spl_fleet_dur() {
  local m=$(( $1 / 60 ))
  if (( m >= 60 )); then printf '%d h %d min' $(( m / 60 )) $(( m % 60 )); else printf '%d min' "$m"; fi
}

# spl_fleet_bench_due: 0 when a record's debounce or escalation is due now.
spl_fleet_bench_due() {
  local r since st msg esc by e now x="${LEASE_ALERT_ESCALATE_S:-3600}"
  now="$(spl_lease_now)"
  for r in "$LEASE_DIR"/fleet.bench.sent.*; do
    [[ -s "$r" && "$r" != *.tmp.* ]] || continue
    read -r since st msg esc by < "$r" || continue
    e="$(date -u -d "$since" +%s 2>/dev/null)" || continue
    [[ "$st" == p ]] && (( now - e >= ${LEASE_ALERT_DEBOUNCE_S:-300} )) && return 0
    [[ "$st" == [01] && "${esc:-0}" == 0 ]] && (( x > 0 && now - e >= x )) && return 0
  done
  return 1
}

# spl_fleet_bench_post BOX WHO SINCE LINE: the debounce is over, the box is
# still benched: the poster posts it; the others record who does.
spl_fleet_bench_post() {
  local box="$1" who="$2" since="$3" line="$4"
  if [[ "$who" == "-" ]]; then spl_fleet_bench_rec_write "$box" "$since" 0 - 0 - "$line"; return 0; fi
  [[ "$who" == "$LEASE_MACHINE" ]] || { spl_fleet_bench_rec_write "$box" "$since" n - 0 - "$line"; return 0; }
  spl_fleet_bench_rec_write "$box" "$since" 0 - 0 - "$line"
  spl_fleet_alert_post "$line" box-benched "$box" "$since" || true
}

# spl_fleet_bench_timer BOX WHO LINE: a box still benched: post it once the
# debounce is over, escalate once at LEASE_ALERT_ESCALATE_S.
spl_fleet_bench_timer() {
  local box="$1" who="$2" line="$3" since st msg esc by text e now x="${LEASE_ALERT_ESCALATE_S:-3600}"
  spl_fleet_bench_rec_read "$box" || return 0
  now="$(spl_lease_now)"; e="$(date -u -d "$since" +%s 2>/dev/null)" || return 0
  if [[ "$st" == p ]]; then
    (( now - e >= ${LEASE_ALERT_DEBOUNCE_S:-300} )) && spl_fleet_bench_post "$box" "$who" "$since" "$line"
    return 0
  fi
  [[ "$st" == [01] && "$esc" == 0 ]] && (( x > 0 && now - e >= x )) || return 0
  spl_fleet_bench_rec_write "$box" "$since" "$st" "$msg" 1 "$by" "$text"
  [[ "$who" == "$LEASE_MACHINE" ]] || return 0
  spl_fleet_alert_post "Box $box still benched after $(spl_fleet_dur $(( now - e ))) (since $since): ${line#"Box $box benched "}" box-benched || true
}

# spl_fleet_bench_back BOX WHO LINE: the episode ends. In the debounce: no
# post. The bench post landed with its id: edit it. Else the back line, naming
# the bench time when that post never landed.
spl_fleet_bench_back() {
  local box="$1" who="$2" line="$3" since st msg esc by text now
  if ! spl_fleet_bench_rec_read "$box"; then
    [[ "$who" == "$LEASE_MACHINE" ]] && { spl_fleet_alert_post "$line" box-back || true; }
    return 0
  fi
  spl_fleet_bench_sent_clear "$box"
  if [[ "$st" == p ]]; then
    spl_lease_log "BENCH-BLIP $box benched since $since, back within the ${LEASE_ALERT_DEBOUNCE_S:-300} s debounce: no post"
    return 0
  fi
  [[ "$who" == "$LEASE_MACHINE" ]] || return 0
  if [[ "$st" == 0 ]]; then
    spl_fleet_alert_post "$line (benched since $since; the benched alert could not be delivered)" box-back || true
  elif [[ "$st" == 1 && "$msg" != - ]]; then
    now="$(spl_lease_now)"
    spl_fleet_alert_edit "$msg" "$by" "Box $box benched $since..$(spl_fleet_utc "$now") ($(spl_fleet_dur $(( now - $(date -u -d "$since" +%s) )))), ${line#"Box $box "}. Was: $text" "$line"
  else
    spl_fleet_alert_post "$line" box-back || true
  fi
}

# spl_fleet_bench_change KIND BOX WHO LINE: KIND benched starts the episode
# (every box records it, in the debounce), still runs its timers, back ends it.
spl_fleet_bench_change() {
  local kind="$1" box="$2" who="$3" line="$4"
  case "$kind" in
    benched)
      spl_fleet_bench_rec_write "$box" "$(spl_fleet_utc "$(spl_lease_now)")" p - 0 - "$line"
      spl_fleet_bench_timer "$box" "$who" "$line" ;;
    still) spl_fleet_bench_timer "$box" "$who" "$line" ;;
    back) spl_fleet_bench_back "$box" "$who" "$line" ;;
  esac
  return 0
}

# spl_fleet_alert_edit MSG AUTHOR TEXT FALLBACK: edit post MSG in place (its
# author edits it); an edit that fails posts FALLBACK, a back line, instead.
spl_fleet_alert_edit() {
  local msg="$1" by="$2" text="$3" fb="$4"
  [[ "$by" != - ]] || by="${LEASE_ORCH:-}"
  if [[ -n "${LEASE_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    if LEASE_ALERT_OP=edit LEASE_ALERT_MSG="$msg" $LEASE_ALERT_CMD <<<"$text" >/dev/null 2>&1; then
      spl_lease_log "ALERT #alerts edit $msg: $text"; return 0
    fi
    spl_lease_log "WARN #alerts edit of $msg failed (LEASE_ALERT_CMD): posting the back line"
    spl_fleet_alert_post "$fb" box-back; return
  fi
  if [[ -n "${LEASE_HUB_CMD:-}" ]]; then
    spl_lease_log "ALERT #alerts edit $msg (not edited, stub hub): $text"; return 0
  fi
  spl_lease_log "ALERT #alerts edit $msg: $text"
  (
    local LD LB; local -a LAS=(); spl_fleet_action_as
    local -a E=(env ENV="$LEASE_ENV" TENANT_ID="$LEASE_TENANT" DESK_BOX="$LEASE_DESK_BOX" DRY_RUN=0)
    timeout -k 1 "${LEASE_OWNER_TIMEOUT:-120}" "${LAS[@]}" "${E[@]}" DESK_AGENT="$by" MSG_ID="$msg" DESK_BODY="$text" \
        "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" -a do_spl_desk_edit </dev/null >>"$LEASE_DIR/alert-post.out" 2>&1 7>&- 8>&- ||
      timeout -k 1 "${LEASE_OWNER_TIMEOUT:-120}" "${LAS[@]}" "${E[@]}" DESK_AGENT="$LEASE_ORCH" DESK_CHANNEL=alerts DESK_ALERT_KIND=box-back DESK_KIND=note \
        DESK_BODY="$fb" "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" -a do_spl_desk_post </dev/null >>"$LEASE_DIR/alert-post.out" 2>&1 7>&- 8>&-
  ) 2>/dev/null &
  return 2
}

# spl_fleet_alert_post TEXT ALERT_KIND [BOX SINCE]: one post in LEASE_TENANT's #alerts.
# Returns 0 when delivered, 1 when the attempt failed, 2 when the real post
# is still in flight. With BOX/SINCE a post that lands marks that episode's
# bench delivered (if it is still current) with the post's msg id.
spl_fleet_alert_post() {
  local text="$1" kind="${2:-}" box="${3:-}" since="${4:-}" out
  if [[ -n "${LEASE_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    if out="$(LEASE_ALERT_OP=post LEASE_ALERT_MSG='' $LEASE_ALERT_CMD <<<"$text" 2>/dev/null)"; then
      spl_lease_log "ALERT #alerts: $text"
      [[ -n "$box" && -n "$since" ]] && spl_fleet_bench_sent_ok "$box" "$since" "$(tail -1 <<<"$out")"
      return 0
    fi
    spl_lease_log "WARN #alerts post failed (LEASE_ALERT_CMD)"
    return 1
  fi
  if [[ -n "${LEASE_HUB_CMD:-}" ]]; then
    spl_lease_log "ALERT #alerts (not posted, stub hub): $1"
    [[ -n "$box" && -n "$since" ]] && spl_fleet_bench_sent_ok "$box" "$since"
    return 0
  fi
  spl_lease_log "ALERT #alerts: $text"
  (
    local LD LB; local -a LAS=(); spl_fleet_action_as
    if out="$(timeout -k 1 "${LEASE_OWNER_TIMEOUT:-120}" "${LAS[@]}" env ENV="$LEASE_ENV" TENANT_ID="$LEASE_TENANT" DESK_BOX="$LEASE_DESK_BOX" DESK_AGENT="$LEASE_ORCH" DESK_CHANNEL=alerts \
        DESK_ALERT_KIND="$kind" DESK_KIND=note DESK_BODY="$text" DRY_RUN=0 "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" \
        -a do_spl_desk_post </dev/null 2>>"$LEASE_DIR/alert-post.out" 7>&- 8>&-)"; then
      printf '%s\n' "$out" >>"$LEASE_DIR/alert-post.out"
      [[ -n "$box" && -n "$since" ]] && spl_fleet_bench_sent_ok "$box" "$since" \
        "$(grep '^{' <<<"$out" | tail -1 | jq -r '.send.msg_id // .msg_id // empty' 2>/dev/null)"
    else
      printf '%s\n' "$out" >>"$LEASE_DIR/alert-post.out"
    fi
  ) 2>/dev/null &
  return 2
}

# This machine's live candidate for a role (empty = none): the local order
# (spl_fleet_role_agents).
spl_fleet_candidate() {
  local id desk
  # the dispatcher is the seat that posts: no desk that can post, no candidate (spec 092 FR-002)
  if [[ "$1" == dispatch ]] && ! desk="$(spl_fleet_desk_able)"; then
    for id in $(spl_fleet_role_agents dispatch); do spl_lease_able_write "$id" "$desk"; done
    return 0
  fi
  for id in $(spl_fleet_role_agents "$1"); do
    spl_fleet_box_refuses "$1" "$id" && continue
    # a tick, not a failover start check: the old session still runs there (SPL-3980)
    spl_fleet_try "$id" && { spl_fleet_shared_flag "$id" >/dev/null; return 0; }
  done
  return 0
}

# spl_fleet_try <id>: prints <id> when it is live, able and not stuck;
# non-zero otherwise, the why left in able.<id>.
spl_fleet_try() {
  [[ -n "$(spl_lease_agent_able "$1" fleet)" ]] || return 1
  echo "$1"
}

# spl_fleet_shared_dir <seat>: SPL-3980. "<id> pid <pid>" for each other
# letter of <seat> whose spool entry resolves to <seat>'s dir and that a live
# process carries: a second session in one dir (2026-10-27: a claude c-001
# ran in g-001's dir after a failover). Two sessions then read one inbox and
# the lease cannot tell their activity apart. One /proc walk, then a pid
# lookup only for the ids it found.
spl_fleet_shared_dir() {
  local seat="${1%@*}" r="${SPOOL_ROOT:-/var/spool-hub}" own id pid live out=""
  [[ "$seat" =~ ^${SPL_ROLE_SEAT_RX}$ ]] || return 0
  own="$(readlink -f "$r/$seat" 2>/dev/null)" || return 0
  live=" $(spl_lease_live_ids | tr '\n' ' ')"
  for id in $(spl_role_seat_ids "$seat"); do
    [[ "$id" != "$seat" && "$live" == *" $id "* ]] || continue
    # no entry of its own: the spool resolves it to the live seat (SPL-4031)
    [[ ! -e "$r/$id" && ! -L "$r/$id" ]] || [[ -L "$r/$id" && "$(readlink -f "$r/$id")" == "$own" ]] || continue
    pid="$(spl_lease_agent_pid "$id")"
    [[ -n "$pid" ]] && out+="${out:+, }$id pid $pid"
  done
  [[ -n "$out" ]] && echo "$out"
  return 0
}

# spl_fleet_shared_flag <seat>: a shared dir (spl_fleet_shared_dir) logged
# and told to the seat, once per set of pids. A flag, not a refusal: the seat
# that owns the dir stays the candidate (a refusal would fail the role over
# and end the wrong process); the stray session is the orchestrator's to end.
spl_fleet_shared_flag() {
  local seat="$1" why mark
  why="$(spl_fleet_shared_dir "$seat")"
  [[ -n "$why" ]] || return 0
  mark="shared.$seat.$(tr -c 'a-z0-9-' _ <<<"$why")"
  [[ -f "$LEASE_DIR/fleet.$mark" ]] && return 0
  spl_fleet_once "$mark" "SHARED-DIR $seat: another live session runs in its spool dir ($why)"
  spl_lease_tell "$seat" "SHARED-DIR $seat@$LEASE_MACHINE: another live session runs in this seat's spool dir ($why). Two sessions read one inbox and the lease cannot tell their activity apart. End the stray session by its own pid, or switch the seat to its id (role-seat-switch.sh --apply --desk-envs \"dev prd\" $seat <id>) and end the other; the lease keeps $seat as the candidate (SPL-3980)."
}

# ---- the vendor fallback (SPL-2521, SPL-2544; owner HUM-10 t1 b3e90079) -------
# 2026-10-19: "there was login on the claude and ... grok should have been able
# to take over the orchestration, but it did not". The candidates were the
# claude ids of lease.conf only (LEASE_ORCH; LEASE_MASTER, LEASE_FAILOVER), so
# a box whose claude seats could not act had no candidate at all, and grok
# came in only through the hourly rotation (spl_rotate_role_vendor). Owner,
# msg dfe76b16: "if the leading orchestrator is having logi isseus or whatever
# error the backup orchestrator should kick - in , and the order is claude ->
# grok -> agy". Now:
# - the role's seat SWITCHES VENDOR IN PLACE (SPL-2544): one seat, one real
#   spool dir, one inbox (role-seat-switch.sh, SPL-1685). SPL-2521/2532 ran
#   separate standby seats g-001, a-001, ... instead; on the boxes those ids
#   are links to the claude seats' dirs, so a standby start wrote over a
#   claude seat's prompt (2026-10-19 09:5xZ) and, refused since SPL-2541,
#   none could start. Now no second process: when no seat of the role on
#   this machine can act (the able + stuck test) and the holder is silent
#   past the next vendor's wait (below), the lease launches
#   do_spl_role_failover, which starts that vendor IN the seat under the
#   rotation's lock (spl-role-failover.func.sh). LEASE_ORCH_FALLBACK /
#   LEASE_DISPATCH_FALLBACK list the vendors (default LEASE_VENDOR_ORDER);
# - a holder's vendor (its id letter) ranks before the machine rank
#   (LEASE_VENDOR_ORDER, default claude,grok,agy): an able claude seat on any
#   box takes the role back from a grok or agy holder (the handback, with its
#   LEASE_HOLDDOWN), and a seat of a worse vendor never takes it from a better one;
# - a seat switches to the next vendor (and a worse-vendor seat takes a role)
#   only when the holder has been silent LEASE_STALE + LEASE_FALLBACK_WAIT
#   (60 s) per step down the order: grok at 240 s, agy at 300 s. So an able
#   claude seat on another box, which takes at LEASE_STALE, comes first. A
#   machine holding a role with a better vendor than its best able seat stops
#   renewing and waits the same way (FALLBACK-WAIT, logged once).
# From the last renewal of a seat that cannot act to the switch: LEASE_STALE
# + LEASE_FALLBACK_WAIT + one LEASE_PERIOD = 300 s (defaults); the new
# vendor's start (do_spl_role_failover: ROTATE_START_WAIT, the start check,
# ROLE_FAILOVER_SETTLE) and one more tick follow.

# spl_fleet_fallback <role>: the vendors the role's seat may switch to, in
# order, space-separated: LEASE_<ROLE>_FALLBACK, else LEASE_VENDOR_ORDER; an id
# in the list (the SPL-2521 form, g-001) reads as its letter's vendor; "none"
# = no switch.
spl_fleet_fallback() {
  local k="LEASE_${1^^}_FALLBACK" v x out=" "
  v="${!k:-${LEASE_VENDOR_ORDER:-claude,grok,agy,claude2}}"
  [[ "$v" == none ]] && return 0
  for x in ${v//,/ }; do
    [[ "$x" =~ ^[a-z]-[0-9]+$|^(CLE|GRK|AGY|QWN)-[0-9]+$ ]] && x="$(spl_fleet_vendor "$x")"
    [[ "$x" =~ ^(claude|grok|agy|mistral|qwen|claude2)$ && "$out" != *" $x "* ]] && out+="$x "
  done
  out="${out# }"; echo "${out% }"
}

# spl_fleet_switch_next <role> <seat>: the first vendor of spl_fleet_fallback
# ranked after <seat>'s vendor as it runs now (spl_fleet_seat_vendor,
# LEASE_VENDOR_ORDER); nothing = none left.
spl_fleet_switch_next() {
  local st v
  st="$(spl_fleet_vtier "$(spl_fleet_seat_vendor "$2")")"
  for v in $(spl_fleet_fallback "$1"); do
    spl_fleet_vendor_box_ok "$1" "$v" || continue
    (( $(spl_fleet_vtier "$v") > st )) && { echo "$v"; return 0; }
  done
  return 0
}

# spl_fleet_vendor_id <vendor>: a probe id in its letter (claude -> c-0, ...;
# claude2, claude under the second login, runs a claude id too).
spl_fleet_vendor_id() {
  case "$1" in claude|claude2) echo c-0 ;; grok) echo g-0 ;; agy) echo a-0 ;; mistral) echo m-0 ;; qwen) echo q-0 ;; *) echo x-0 ;; esac
}

# ---- the second claude login (SPL-2943; owner HUM-10 t1 678d29e2) ---------
# On 2026-10-22 10:23..11:01Z claude and grok sat on the weekly limit on every
# box and no seat could act for 38 min. The last vendor step, after grok and
# agy, is claude2: claude under a SECOND account, run by the same agent user
# from its own config folder (CLAUDE_CONFIG_DIR; owner poll 0e7422ba: no new
# OS user). The folder is ONE setting, CLAUDE2_CONFIG_DIR (default
# <agent home>/.claude-2); the step stays dormant until that folder holds a
# login (spl_role_failover_guard). Which login a claude seat runs is read from
# its live process: a non-empty CLAUDE_CONFIG_DIR in its environ = claude2
# (no launcher sets it for the main login).

# spl_fleet_vtier <vendor>: its 0-based place in LEASE_VENDOR_ORDER (default
# claude,grok,agy,claude2); a vendor not listed comes after all of them.
spl_fleet_vtier() {
  local i=0 m
  local -a vs
  IFS=, read -ra vs <<<"${LEASE_VENDOR_ORDER:-claude,grok,agy,claude2}"
  for m in "${vs[@]}"; do [[ "$m" == "$1" ]] && { echo "$i"; return; }; i=$((i + 1)); done
  echo "$i"
}

# spl_fleet_seat_vendor <seat>: the vendor the seat runs now: its letter's,
# claude2 for a claude process whose environ carries CLAUDE_CONFIG_DIR.
spl_fleet_seat_vendor() {
  local v pid root="${LEASE_PROC_ROOT:-/proc}" cfg=""
  v="$(spl_fleet_vendor "${1%@*}")"
  [[ "$v" == claude ]] || { echo "$v"; return 0; }
  pid="$(spl_lease_agent_pid "${1%@*}")"
  if [[ -n "$pid" && -r "$root/$pid/environ" ]]; then
    cfg="$(tr '\0' '\n' < "$root/$pid/environ" 2>/dev/null | sed -n 's/^CLAUDE_CONFIG_DIR=//p' | sed -n 1p)"
  elif [[ -n "$pid" ]] && declare -F spool_proc_env_get >/dev/null; then
    cfg="$(spool_proc_env_get "$root" CLAUDE_CONFIG_DIR "$pid" 2>/dev/null | awk '{print $2; exit}')"
  fi
  if [[ -n "$cfg" ]]; then echo claude2; else echo claude; fi
}

# spl_fleet_role_seat <role>: the seat a switch moves, as it runs now
# (spl_fleet_seat_id): orch LEASE_ORCH, dispatch LEASE_MASTER.
spl_fleet_role_seat() {
  case "$1" in orch) spl_fleet_seat_id "$LEASE_ORCH" ;; dispatch) spl_fleet_seat_id "$LEASE_MASTER" ;; esac
}

# spl_fleet_switch_tick <role>: no seat of the role can act on this machine.
# Past the next vendor's wait (the holder silent > LEASE_STALE + its tier x
# LEASE_FALLBACK_WAIT; a role never held is a setup, not a stall), launch the
# in-place switch. The silence counts from this machine's last failed hub call
# at the latest (fleet.<role>.hub-down, spl_fleet_unreachable; SPL-2865): while
# the hub is down nobody renews, so on 2026-10-22 09:54Z the first read after
# the store_unavailable outage found the holder "silent 331s" and switched a
# live seat. The rest: launch the
# in-place switch of the role's seat (do_spl_role_failover), at most once per
# LEASE_SWITCH_RETRY s per seat. A dispatch desk that cannot post is no
# vendor's fault: no switch.
spl_fleet_switch_tick() {
  local role="$1" seat next wait f at="" was="" now
  spl_fleet_switch_on || return 0
  (( FG > 0 )) || return 0
  [[ "$role" != dispatch ]] || spl_fleet_desk_able >/dev/null || return 0
  seat="$(spl_fleet_role_seat "$role")"
  [[ "$seat" =~ ^${SPL_ROLE_SEAT_RX}$ ]] || return 0
  # a seat with no process here has nothing to switch (SPL-3345): its restore brings it back
  if [[ -z "$(spl_lease_agent_pid "$seat")" && -z "$(spl_lease_held "$seat")" ]]; then
    spl_fleet_once "$role.switch-dead" "SWITCH-DEAD $role: $seat has no live process on $LEASE_MACHINE: no in-place switch of a seat that is not there (the seat's restore brings it back)"
    return 0
  fi
  rm -f "$LEASE_DIR/fleet.$role.switch-dead"
  next="$(spl_fleet_switch_next "$role" "$seat")"
  if [[ -z "$next" ]]; then
    spl_fleet_once "$role.switch-none" "SWITCH $role: $seat ($(spl_fleet_vendor "$seat")) cannot act and no vendor is left after it (fallback: '$(spl_fleet_fallback "$role")')"
    return 0
  fi
  wait=$(( LEASE_STALE + $(spl_fleet_vtier "$next") * ${LEASE_FALLBACK_WAIT:-60} ))
  spl_fleet_age_known && (( FA > wait )) || return 0
  now="$(spl_lease_now)"; f="$LEASE_DIR/fleet.$role.switch"
  local sil="$FA" down=""
  read -r down _ < "$LEASE_DIR/fleet.$role.hub-down" 2>/dev/null || down=""
  [[ "$down" =~ ^[0-9]+$ ]] && (( now - down < sil )) && sil=$(( now - down ))
  if (( sil <= wait )); then
    spl_fleet_once "$role.switch-hubwait" "SWITCH-WAIT $role: ${FH:-the holder} silent ${FA}s, but the hub was unreachable from here $((now - down))s ago: no renewal could land; $seat switches only past ${wait}s of silence with the hub up"
    return 0
  fi
  rm -f "$LEASE_DIR/fleet.$role.switch-hubwait"
  [[ -s "$f" ]] && read -r at was _ < "$f"
  [[ "$at" =~ ^[0-9]+$ && "$was" == "$seat" ]] && (( now - at < $(spl_fleet_switch_retry "$role" "$seat" "$next" "$at" "$now") )) && return 0
  echo "$now $seat $next" > "$f"
  spl_lease_log "SWITCH $role: $seat ($(spl_fleet_seat_vendor "$seat")) cannot act ($(cat "$LEASE_DIR/able.$seat" 2>/dev/null | tr '\n' ' ' | cut -c1-160)) and ${FH:-the holder} is silent ${sil}s > ${wait}s: $seat switches to $next in place (do_spl_role_failover)"
  spl_fleet_switch_start "$role" "$seat" "$sil" "$next"
}

# spl_fleet_switch_retry <role> <seat> <next> <last launch> <now>: the s
# between two launches for the same seat. A launch that left the seat as it
# was did not take; while the seat sits on a vendor limit with a known reset
# (spl_fleet_seat_limit) another try every LEASE_SWITCH_RETRY is the
# 2026-10-25 loop (20 launches 11:06-11:49Z, every vendor skipped), so it says
# so once (SWITCH-LIMIT) and waits LEASE_SWITCH_LIMIT_RETRY (900) s instead.
spl_fleet_switch_retry() {
  local lim
  if lim="$(spl_fleet_seat_limit "$2" "$5")"; then
    spl_fleet_once "$1.switch-limit" "SWITCH-LIMIT $1: $2 ($(spl_fleet_seat_vendor "$2")) sits on a vendor limit until $(spl_fleet_utc "$lim"); the in-place switch to $3 launched $(( $5 - $4 ))s ago did not take (role-failover.out): the next try in ${LEASE_SWITCH_LIMIT_RETRY:-900}s, not every ${LEASE_SWITCH_RETRY:-120}s"
    echo "${LEASE_SWITCH_LIMIT_RETRY:-900}"; return 0
  fi
  rm -f "$LEASE_DIR/fleet.$1.switch-limit"
  echo "${LEASE_SWITCH_RETRY:-120}"
}

# 0 when this loop may launch a switch: LEASE_ROLE_SWITCH (default 1); a
# sandbox (SPOOL_TEST=1, a fake LEASE_PROC_ROOT) only with a LEASE_SWITCH_RUN stub.
spl_fleet_switch_on() {
  [[ "${LEASE_ROLE_SWITCH:-1}" == 1 ]] || return 1
  [[ -n "${LEASE_SWITCH_RUN:-}" ]] && return 0
  [[ "${SPOOL_TEST:-0}" != 1 && -z "${LEASE_PROC_ROOT:-}" ]]
}

# spl_fleet_switch_start <role> <seat> <silent> <next>: do_spl_role_failover in its
# own process (a start waits minutes; the lease tick never does), the lease's
# ids dropped from its env so it reads lease.conf as it is now.
spl_fleet_switch_start() {
  local -a cmd=(env -u LEASE_ORCH -u LEASE_MASTER -u LEASE_FAILOVER SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
    ROLE_FAILOVER_ROLE="$1" ROLE_FAILOVER_SEAT="$2" ROLE_FAILOVER_SILENT="$3" ROLE_FAILOVER_NEXT="${4:-}" DRY_RUN=0
    timeout "${LEASE_SWITCH_TIMEOUT:-1800}" "${LEASE_SWITCH_RUN:-$PROJ_PATH/run}" -a do_spl_role_failover)
  if [[ "${LEASE_SWITCH_SYNC:-0}" == 1 ]]; then
    "${cmd[@]}" >>"$LEASE_DIR/role-failover.out" 2>&1 7>&- 8>&- </dev/null || true
    return 0
  fi
  ( "${cmd[@]}" >>"$LEASE_DIR/role-failover.out" 2>&1 7>&- 8>&- </dev/null & ) 2>/dev/null
  return 0
}

# spl_fleet_vendor <id>: the vendor its letter names (c- and the legacy CLE- claude).
spl_fleet_vendor() {
  case "$1" in c-*|CLE-*) echo claude ;; g-*) echo grok ;; a-*) echo agy ;; m-*) echo mistral ;; q-*) echo qwen ;; *) echo unknown ;; esac
}

# ---- grok holds the dispatch role only on its boxes (SPL-3519) ----------------
# Owner HUM-10, t1 99ffa592 (fix B, answer msg ce2045be): the grade
# (csi-spl-doc/doc/md/grok-dispatch-grade-2026-10-25.md section 5) found all
# 14 grok misses (no reply in 30 min) under a grok holder on the pc box, 0 of
# 92 on sat. cnf env.box.lease.grok_dispatch_boxes lists the boxes where a
# seat running grok may hold the dispatch role: on any other box it is no
# candidate (able.<id> says why) and the in-place switch skips grok. Unset =
# every box (a fleet that names no list); [] = no box. The orch role and the
# other vendors are untouched. Read from SPL_CNF (the merged cnf of
# LEASE_ENV, spl_fleet_hub_init), only when a grok seat is in question.

# spl_fleet_grok_boxes: the list, comma-separated; "*" when the key is unset
# or there is no cnf; "" for [] and for a value that is not a list of names.
spl_fleet_grok_boxes() {
  local cnf="${SPL_CNF:-}" v
  [[ -n "$cnf" && -r "$cnf" ]] && command -v yq >/dev/null || { echo '*'; return 0; }
  v="$(yq -o=json -I=0 '.env.box.lease.grok_dispatch_boxes' "$cnf" 2>/dev/null)" || v='"bad"'
  jq -r 'if . == null then "*" elif type == "array" and all(.[]; type == "string" and test("^[a-z0-9][a-z0-9-]*$")) then join(",") else "" end' <<<"${v:-null}" 2>/dev/null
}

# spl_fleet_vendor_box_ok <role> <vendor>: 0 unless <vendor> is grok, <role>
# is dispatch and LEASE_MACHINE is not on spl_fleet_grok_boxes.
spl_fleet_vendor_box_ok() {
  [[ "$1" == dispatch && "$2" == grok ]] || return 0
  local b
  b="$(spl_fleet_grok_boxes)"
  [[ "$b" == '*' || ",$b," == *",${LEASE_MACHINE:-},"* ]]
}

# spl_fleet_box_refuses <role> <id>: 0 (and able.<id> says why) when the seat
# <id> runs a vendor this box may not hold <role> with.
spl_fleet_box_refuses() {
  local v
  v="$(spl_fleet_vendor "${2%@*}")"
  spl_fleet_vendor_box_ok "$1" "$v" && return 1
  spl_lease_able_write "$2" "box: $v holds $1 only on [$(spl_fleet_grok_boxes)], not on ${LEASE_MACHINE:-} (cnf env.box.lease.grok_dispatch_boxes)"
  return 0
}

# spl_fleet_tier <id-or-holder>: its vendor's 0-based place in
# LEASE_VENDOR_ORDER; a vendor not listed comes after all of them.
spl_fleet_tier() {
  spl_fleet_vtier "$(spl_fleet_vendor "${1%@*}")"
}

# Can this box's desk post (spec 092 FR-002)? 0 = yes; else prints why. On
# 2026-10-05 a box back from a power cut took dispatch 51 s before its desk
# sidecar was up. Able = the LEASE_TENANT desk's `spool hub-run` sidecar lives
# AND its current session's last word is `hub session up`: the last session
# line of hub-run.log, stamped no earlier than the pid file (an `up` of the
# sidecar before a restart is not this session's). The gate is off with
# LEASE_DESK_GATE=0 or when no desk dir is known (the tests' stub hub). A moved
# desk is read through the hop to its owner (spl_fleet_desk_at, SPL-4942); under
# a root with no way in (spl_desk_dir rc 3) it is not able: it fails closed,
# never "no desk dir known" (SPL-4536), and so does a hop that stops working or
# hangs (spl_fleet_hop: each read has a limit; a read lost on the hop = not
# able, and an mtime read lost there too, it cannot be taken for an unstamped
# line; a log read that printed some lines and then failed or was cut is judged
# by its rc, never by those lines, SPL-5119). The pid's cmdline is world-readable:
# no hop.
spl_fleet_desk_able() {
  [[ "${LEASE_DESK_GATE:-1}" == 0 ]] && return 0
  local d="${LEASE_DESK_DIR:-}" h pid line ts at started rc LD LB; local -a LAS=()
  if [[ -z "$d" && -n "${SPL_STATE_DIR:-}" && -n "${LEASE_TENANT:-}" && -n "${LEASE_DESK_BOX:-}" ]]; then
    spl_fleet_desk_at "$LEASE_TENANT"; rc=$?
    (( rc != 2 )) || { echo "desk: $(spl_fleet_locate_cut "$LEASE_TENANT")"; return 1; }
    (( rc == 0 )) || { echo "desk: $LEASE_DESK_BOX of $LEASE_TENANT is under a desk root this user cannot read"; return 1; }
    d="$LD"
  fi
  [[ -n "$d" ]] || return 0
  h="$d/spool/.hub"
  pid="$(spl_fleet_hop cat "$h/hub-run.pid" 2>/dev/null)"; rc=$?
  [[ "$pid" =~ ^[0-9]+$ ]] && tr '\0' ' ' <"${LEASE_PROC_ROOT:-/proc}/$pid/cmdline" 2>/dev/null | grep ' hub-run' >/dev/null ||
    { echo "desk: no hub-run sidecar in $d${LAS:+, or the hop to its owner failed (rc=$rc)}"; return 1; }
  line="$(spl_fleet_hop tail -n "${LEASE_DESK_LOG_TAIL:-5000}" "$h/hub-run.log" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' |
    grep -aE 'hub session (up|down)|so the session reconnects' | tail -1; exit "${PIPESTATUS[0]}")"; rc=$?
  if (( rc )); then
    if (( ${#LAS[@]} )); then echo "desk: the hop to its owner failed reading the session log (rc=$rc)"
    else echo "desk: session not up (the log read failed, rc=$rc)"; fi
    return 1
  fi
  [[ "$line" == *"hub session up"* ]] || { echo "desk: session not up (last: ${line:-none})"; return 1; }
  ts="$(grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:?[0-9]{2})' <<<"$line" | sed -n 1p)"
  started="$(spl_fleet_hop stat -c %Y "$h/hub-run.pid" 2>/dev/null)"
  [[ -z "$started" && -n "${LAS:-}" ]] && { echo "desk: the hop to its owner failed reading the sidecar's start"; return 1; }
  # an unstamped line cannot be dated: the order check above stands alone
  [[ -n "$ts" && -n "$started" ]] && at="$(date -d "$ts" +%s 2>/dev/null)" && (( at < started )) &&
    { echo "desk: sidecar pid=$pid (re)started, no session up since"; return 1; }
  return 0
}

# spl_fleet_seat_id <id>: the id that runs <id>'s role seat now. A role seat
# has ONE real spool dir (role-seat-switch.sh, SPL-1685). <id> with no entry
# of its own = the one sibling letter of the seat whose dir is live (SPL-4031:
# the switch links no letters any more; the spool's liveRoleSeat reads it the
# same way); two live dirs = <id>. <id> a link to a sibling letter (a box
# switched before SPL-4031) = that letter. Anything else is <id> itself. So
# the lease follows an in-place switch at its next tick, before lease.conf
# (read once per loop) catches up.
spl_fleet_seat_id() {
  local id="$1" r="${SPOOL_ROOT:-/var/spool-hub}" t l alt live="" real=""
  [[ "$id" =~ ^${SPL_ROLE_SEAT_RX}$ ]] || { echo "$id"; return 0; }
  if [[ -L "$r/$id" ]]; then
    t="$(readlink "$r/$id")"; t="${t##*/}"
    [[ "$t" =~ ^${SPL_ROLE_SEAT_RX}$ && "${t#*-}" == "${id#*-}" && -d "$r/$t" && ! -L "$r/$t" ]] && { echo "$t"; return 0; }
    echo "$id"; return 0
  fi
  [[ -e "$r/$id" ]] && { echo "$id"; return 0; }
  for l in a c g m q; do
    alt="$l-${id#*-}"
    [[ "$alt" != "$id" && -d "$r/$alt" ]] || continue
    t="$(readlink -f "$r/$alt")"
    if [[ -z "$real" ]]; then live="$alt"; real="$t"
    elif [[ "$t" != "$real" ]]; then echo "$id"; return 0
    elif [[ "${t##*/}" == "$alt" ]]; then live="$alt"
    fi
  done
  echo "${live:-$id}"
}

# Is <box> listed in LEASE_INTERMITTENT (a box that loses power routinely)?
spl_fleet_intermittent() { [[ ",${LEASE_INTERMITTENT:-}," == *",$1,"* ]]; }

# ---- a last-rank fallback box (SPL-7873) --------------------------------------
# Owner HUM-10 (t1 1ae1ecaf, msg 1928a0bf): a third box runs the lease loop ONLY
# as the final fallback, after the boxes ranked before it. The vendor tier
# outranks the box rank (SPL-2521), so without this an able claude seat there
# took a role from a grok holder on the first box after LEASE_HOLDDOWN, and a
# stale role before a higher box's worse vendor. A box listed in
# LEASE_FALLBACK_BOXES (lease.conf or env; no box name in code):
#  - takes nothing from a holder on a box outside the list that renews it,
#    whatever the vendor tiers (LAST-RANK, logged once);
#  - takes a stale role only past every vendor step of every other box,
#    LEASE_STALE + (vendors + 1 + its tier) x LEASE_FALLBACK_WAIT
#    (LEASE_PERIOD when that is 0), so a higher box's seat, its in-place
#    switch included, takes it first (LAST-RANK-WAIT, logged once);
#  - holding a role, hands it to any box outside the list whose seat is able
#    for LEASE_HOLDDOWN, whatever the vendor tiers (the usual handback).
# Among the listed boxes the rules are as before.
# A listed box that a role is pinned to (do_spl_role_move) is no last-rank box
# for THAT role while the pin holds (SPL-9617): the move goes there and stays.

# spl_fleet_last_rank <box> <role>: 0 when <box> is listed in
# LEASE_FALLBACK_BOXES and <role> is not pinned to it (spl_fleet_pin).
spl_fleet_last_rank() {
  local p="LEASE_PIN_BOX_${2^^}"
  [[ -n "$1" && "$1" != "${!p:-}" && ",${LEASE_FALLBACK_BOXES:-}," == *",$1,"* ]]
}

# spl_fleet_last_rank_wait <cand tier>: the holder's silence a last-rank box
# waits before it takes a stale role.
spl_fleet_last_rank_wait() {
  local step="${LEASE_FALLBACK_WAIT:-60}" vs
  IFS=, read -ra vs <<<"${LEASE_VENDOR_ORDER:-claude,grok,agy,claude2}"
  (( step > 0 )) || step="${LEASE_PERIOD:-60}"
  echo $(( LEASE_STALE + (${#vs[@]} + 1 + $1) * step ))
}

# Take-over condition 2 (owner, 27f01e16, 2026-10-02): an orchestrator (and,
# since t1 865b7a05, a dispatch seat) that is alive and able but STUCK - idle while a message waits. On 2026-10-02
# 16:37Z-18:27Z a stray character in its input box stopped every poke: 93
# unread, and nothing failed over because the lease follows the process.
# Stuck = the oldest inbox message that arrived AFTER the agent's last activity
# is older than LEASE_UNREAD_MAX s (600; 0 = off) and no turn is in progress.
# - last activity: the newest mtime of a transcript (*.jsonl) in the agent's
#   project dir (<HOME>/.claude/projects/<cwd, non-alphanumerics as ->), which
#   grows with every prompt, tool call and tool result;
# - a turn in progress: the spinner "…(12s · ↓ 214 tokens)" in the pane footer,
#   or grok's "[stop]" at the end of its spinner line (SPL-1696); a long tool
#   call writes nothing to the transcript but shows the spinner (a frozen
#   spinner is spl_lease_stall's case, not this one);
# - a message read and handled earlier is older than the last activity, so an
#   inbox nobody archives never counts against an agent that is working;
# - only a message that rang the pane counts (SPL-7518): one with a `poke` row
#   for its msg id in <id>/lifetime/poke-ledger.tsv (or .1), or any poke row
#   written after it arrived (a --poke-only ring of the watchdog or the peer
#   poll names no id). An unpoked one (a --no-poke alert) waits for the next
#   `spool recv` by design.
# Prints why when stuck. Fails OPEN: no transcript or no pane = not stuck.
# The stuck orchestrator is no candidate, so its machine stops renewing and the
# standby machine takes over by rule 1 (silent > LEASE_STALE).
spl_fleet_stuck() {
  local id="$1" pid="$2" max="${LEASE_UNREAD_MAX:-600}" act text now oldest
  [[ "$max" =~ ^[0-9]+$ ]] && (( max > 0 )) || return 0
  act="$(spl_lease_activity "$pid" 2>/dev/null)"
  [[ "$act" =~ ^[0-9]+$ ]] || return 0
  oldest="$(spl_fleet_poked_unread "$id" "$act" | sort -n | sed -n 1p)"
  oldest="${oldest%.*}"
  [[ "$oldest" =~ ^[0-9]+$ ]] || return 0
  now="$(spl_lease_now)"
  (( now - oldest > max )) || return 0
  text="$(spl_lease_pane_text "$pid" 2>/dev/null)" || return 0
  grep -v '^[[:space:]]*$' <<<"$text" | tail -n "${LEASE_PANE_TAIL:-12}" |
    grep -E -- '…[[:space:]]*\([0-9][^)]*\)|….*\[stop\][[:space:]]*$' >/dev/null && return 0
  echo "oldest unread $((now - oldest))s > ${max}s, idle $((now - act))s"
}

# The mtimes of <id>'s inbox messages newer than <act> that rang its pane: a
# `poke` row of the ledger (event ts_ms to msg_id ..., spool_ledger_row, any
# rc) names its id (the file name ends in the id's first 8 hex) or was written
# after it arrived. An unreadable ledger rings nothing, so the judge fails
# open. The ledger (up to 2 MiB) is read only when such a message exists.
spl_fleet_poked_unread() {
  local d="${SPOOL_ROOT:-/var/spool-hub}/$1" files
  files="$(find "$d/inbox" -maxdepth 1 -type f -name '*.json' -newermt "@$2" -printf 'F %T@ %f\n' 2>/dev/null)"
  [[ -n "$files" ]] || return 0
  { cat "$d/lifetime/poke-ledger.tsv.1" "$d/lifetime/poke-ledger.tsv" 2>/dev/null |
      awk -F'\t' '$1 == "poke" { printf "P %s %.3f\n", (length($4) >= 8 ? substr($4, 1, 8) : "-"), $2 / 1000 }'
    printf '%s\n' "$files"
  } | awk '$1 == "P" { p[$2] = 1; if ($3 + 0 > last) last = $3 + 0; next }
      { f = $0; sub(/^F [^ ]+ /, "", f); sub(/\.json$/, "", f); n = split(f, a, "-")
        if ((a[n] in p) || last >= $2 + 0) print $2 }'
}

# The epoch of <pid>'s last ACTIVITY: the newest transcript entry that proves
# the model produced something (a reply that is not an API error, or a tool
# result). A prompt (a poke), an attachment, a queue or system entry and an
# isApiErrorMessage reply are not activity (spec 093 FR-000: on 2026-10-05
# every poke wrote its prompt and its "Login expired" reply, so a dead login
# looked active). With no such entry in the last LEASE_TRANSCRIPT_TAIL lines,
# the oldest entry there (the activity is older still); empty when unknown.
# LEASE_ACTIVITY_CMD (called with the pid) replaces it in the tests.
spl_lease_activity() {
  local pid="$1"
  # shellcheck disable=SC2086 # a command line, split on purpose
  [[ -n "${LEASE_ACTIVITY_CMD:-}" ]] && { $LEASE_ACTIVITY_CMD "$pid"; return; }
  spl_lease_transcript_tail "$pid" | TZ=UTC jq -Rrn '
    def ts: (.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null); # TZ=UTC jq
    [inputs | fromjson? // empty | select(type == "object")] as $e
    | ([$e[] | select((.type == "assistant" and .isApiErrorMessage != true)
        or (.type == "user" and (.message.content | type) == "array"
            and any(.message.content[]; type == "object" and .type == "tool_result")))
        | ts | select(. != null)] | max) as $m
    | if $m != null then $m else ([$e[] | ts | select(. != null)] | min // empty) end
    | floor' 2>/dev/null
}

# "ok" when <pid>'s last assistant entry is a real reply, "error" when it is
# an isApiErrorMessage one (Login expired, usage limit), empty when unknown.
# A grok session's entries (.grok, SPL-1696) carry no API error, so they stay
# unknown here: a banner over a grok pane is judged as before.
spl_lease_last_turn() {
  spl_lease_transcript_tail "$1" | jq -Rrn '
    [inputs | fromjson? // empty | select(type == "object" and .type == "assistant" and .grok == null and .agy == null)] | last
    | if . == null then empty elif .isApiErrorMessage == true then "error" else "ok" end' 2>/dev/null
}

# The last LEASE_TRANSCRIPT_TAIL (400) lines of <pid>'s transcript: the
# session file named by <HOME>/.claude/sessions/<pid>.json, else the newest
# *.jsonl of its project dir (<HOME>/.claude/projects/<cwd, non-alphanumerics
# as ->), which agents sharing a cwd also write. A grok pid (comm grok,
# SPL-1696) reads its own session instead, never a claude transcript of its
# cwd: <HOME>/.grok/sessions/<cwd, url-encoded>/<sid>/updates.jsonl, sid from
# <HOME>/.grok/active_sessions.json by pid, else the cwd's newest session.
# Its lines come out in the claude shape the readers know: a message, thought
# or tool call is an "assistant" entry, a finished tool call a "user"
# tool_result, a prompt a "user" text, the rest "system". Read through the
# owner when it is another user's. An agy pid (comm agy, SPL-7732) reads its
# conversation's brain log instead: <HOME>/.gemini/antigravity-cli/brain/<conv>/
# .system_generated/logs/transcript.jsonl (else brain/<conv>/transcript.jsonl),
# conv from its `--conversation <id>` (a restore), else the cwd's row of
# cache/last_conversations.json. A MODEL step (a reply, a tool call, a tool's
# output) is an "assistant" entry, with isApiErrorMessage when its status is
# ERROR or CANCELED (a failed or canceled call is no progress, SPL-7825), a
# USER_INPUT (a poke) a "user" text,
# the rest "system"; each carries `agy` (its step type), so the last-turn
# readers leave it unknown, as grok's. LEASE_TRANSCRIPT_CMD (called with the
# pid) replaces it in the tests.
spl_lease_transcript_tail() {
  local pid="$1" root="${LEASE_PROC_ROOT:-/proc}" n="${LEASE_TRANSCRIPT_TAIL:-400}" home cwd comm
  # shellcheck disable=SC2086 # a command line, split on purpose
  [[ -n "${LEASE_TRANSCRIPT_CMD:-}" ]] && { $LEASE_TRANSCRIPT_CMD "$pid"; return 0; }
  [[ "$n" =~ ^[0-9]+$ ]] || n=400
  declare -F spool_proc_environ >/dev/null || return 0
  home="$(spool_proc_environ "$root" "$pid" 2>/dev/null | tr '\0' '\n' | sed -n 's/^HOME=//p' | sed -n 1p)"
  cwd="$(readlink "$root/$pid/cwd" 2>/dev/null)"
  [[ -z "$cwd" ]] && cwd="$(spool_proc_as_owner "$root" "$pid" readlink "$root/$pid/cwd")"
  [[ -n "$home" && -n "$cwd" ]] || return 0
  comm="$(cat "$root/$pid/comm" 2>/dev/null)"
  local conv=""
  if [[ "$comm" == agy ]]; then
    conv="$(tr '\0' '\n' < "$root/$pid/cmdline" 2>/dev/null | sed -n '/^--conversation$/{n;p;q}')"
    [[ "$conv" =~ ^[A-Za-z0-9_-]+$ ]] || conv=""
  fi
  # shellcheck disable=SC2016 # expanded by the inner shell
  local -a q=(bash -c '
    if [ "$5" = agy ]; then
      g="$1/.gemini/antigravity-cli" c="$6" f=""
      [ -n "$c" ] || c="$(jq -r --arg w "$2" ".[\$w] // empty" "$g/cache/last_conversations.json" 2>/dev/null)"
      case "$c" in ""|*/*|.*) exit 0 ;; esac
      for f in "$g/brain/$c/.system_generated/logs/transcript.jsonl" "$g/brain/$c/transcript.jsonl" ""; do
        [ -f "$f" ] && break
      done
      [ -n "$f" ] || exit 0
      tail -n "$4" "$f" | jq -Rc "
        fromjson? // empty | select(type == \"object\" and (.created_at | type) == \"string\")
        | {timestamp: .created_at, agy: (.type // \"\")} + (
            if .source == \"MODEL\" then {type: \"assistant\"} + (if .status == \"ERROR\" or .status == \"CANCELED\" then {isApiErrorMessage: true} else {} end)
            elif .type == \"USER_INPUT\" then {type: \"user\", message: {content: \"\"}}
            else {type: \"system\"} end)" 2>/dev/null
      exit 0
    fi
    if [ "$5" = grok ]; then
      g="$1/.grok" cwd="$2" sid="" f=""
      if [ -r "$g/active_sessions.json" ]; then
        sid="$(jq -r --argjson p "$3" "[.[]? | select(.pid == \$p)] | last | .session_id // empty" "$g/active_sessions.json" 2>/dev/null)"
        c="$(jq -r --argjson p "$3" "[.[]? | select(.pid == \$p)] | last | .cwd // empty" "$g/active_sessions.json" 2>/dev/null)"
        [ -n "$c" ] && cwd="$c"
      fi
      d="$g/sessions/$(jq -rn --arg c "$cwd" "\$c | @uri")"
      [ -n "$sid" ] && [ -f "$d/$sid/updates.jsonl" ] && f="$d/$sid/updates.jsonl"
      [ -n "$f" ] || f="$(find "$d" -mindepth 2 -maxdepth 2 -name updates.jsonl -printf "%T@ %p\n" 2>/dev/null | sort -n | tail -1 | cut -d" " -f2-)"
      [ -n "$f" ] || exit 0
      tail -n "$4" "$f" | jq -Rc "
        fromjson? // empty | select(type == \"object\" and (.timestamp | type) == \"number\")
        | (.timestamp | floor | todateiso8601) as \$t | (.params.update // {}) as \$u | (\$u.sessionUpdate // \"\") as \$k
        | {timestamp: \$t, grok: \$k} + (
            if \$k == \"agent_message_chunk\" or \$k == \"agent_thought_chunk\" or \$k == \"tool_call\" then {type: \"assistant\"}
            elif \$k == \"tool_call_update\" and (\$u.status == \"completed\" or \$u.status == \"failed\") then
              {type: \"user\", message: {content: [{type: \"tool_result\", tool_use_id: (\$u.toolCallId // \"\")}]}}
            elif \$k == \"user_message_chunk\" then {type: \"user\", message: {content: \"\"}}
            else {type: \"system\"} end)" 2>/dev/null
      exit 0
    fi
    s="$1/.claude/sessions/$3.json" sid="" cwd="$2" f=""
    if [ -r "$s" ]; then
      sid="$(jq -r ".sessionId // empty" "$s" 2>/dev/null)"
      c="$(jq -r ".cwd // empty" "$s" 2>/dev/null)"; [ -n "$c" ] && cwd="$c"
    fi
    d="$1/.claude/projects/$(printf "%s" "$cwd" | sed "s/[^A-Za-z0-9]/-/g")"
    [ -n "$sid" ] && [ -f "$d/$sid.jsonl" ] && f="$d/$sid.jsonl"
    [ -n "$f" ] || f="$(find "$d" -maxdepth 1 -name "*.jsonl" -printf "%T@ %p\n" 2>/dev/null | sort -n | tail -1 | cut -d" " -f2-)"
    [ -n "$f" ] && tail -n "$4" "$f"' _ "$home" "$cwd" "$pid" "$n" "$comm" "$conv")
  # the agent user's projects and sessions are its own (0700): nothing read
  # directly is read through the owner
  local out
  out="$("${q[@]}" 2>/dev/null)"
  [[ -n "$out" ]] || out="$(spool_proc_as_owner "$root" "$pid" "${q[@]}")"
  [[ -n "$out" ]] && printf '%s\n' "$out"
  return 0
}

# ONE notice per orchestrator take-over (27f01e16), posted by the new
# holder's desk as a new topic of the fleet's ops channel (do_spl_fleet_notice,
# cnf env.fleet_notices.channel), never a DM to the owner (SPL-2584, t1
# 4b49e47d msg 6c089b4a; how-to-post.md rule 18). LEASE_OWNER_CMD replaces the
# post (the text on stdin). In the background: a slow hub must not stall the
# tick.
spl_fleet_owner_dm() {
  local who="$1" text="$2"
  if [[ -n "${LEASE_OWNER_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LEASE_OWNER_CMD <<<"$text" >/dev/null 2>&1 || spl_lease_log "WARN ops notice failed (LEASE_OWNER_CMD)"
    spl_lease_log "OPS-NOTICE orch take-over: $who"; return 0
  fi
  local LD LB; local -a LAS=(); spl_fleet_action_as
  ( timeout -k 1 "${LEASE_OWNER_TIMEOUT:-120}" "${LAS[@]}" env ENV="${LEASE_ENV:-}" TENANT_ID="${LEASE_TENANT:-}" DESK_BOX="${LEASE_DESK_BOX:-}" DESK_AGENT="${who%@*}" \
      DESK_ALERT_KIND=orch-failover DESK_KIND=note DESK_BODY="$text" DRY_RUN=0 \
      "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" -a do_spl_fleet_notice \
      >>"$LEASE_DIR/owner-dm.out" 2>&1 7>&- 8>&- & ) 2>/dev/null
  spl_lease_log "OPS-NOTICE orch take-over: $who -> the ops channel"
}

# Why each local agent of a role is not a candidate: "<id>: <why>; ...".
spl_fleet_why() {
  local id out=""
  for id in $(spl_fleet_role_agents "$1"); do out+="${out:+; }$id: $(cat "$LEASE_DIR/able.$id" 2>/dev/null)"; done
  echo "$out"
}

# The local agents of a role, in order (who hears ACTIVE / STANDBY): its own
# ids, each as its seat runs it now (spl_fleet_seat_id: c-001 switched in
# place to grok is g-001). No separate fallback seats (SPL-2544).
spl_fleet_role_agents() {
  case "$1" in
    orch) spl_fleet_seat_id "$LEASE_ORCH" ;;
    dispatch) echo "$(spl_fleet_seat_id "$LEASE_MASTER") $(spl_fleet_seat_id "$LEASE_FAILOVER")" ;;
  esac
}

spl_fleet_mirror_file() { [[ "$1" == dispatch ]] && echo "$LEASE_FILE" || echo "$LEASE_FILE.$1"; }

# One role's tick: read, decide, compare-and-set, mirror, tell.
spl_fleet_role_tick() {
  local role="$1" me="$LEASE_MACHINE" cand out hm want="" handback=false ok now since sincef hold="${LEASE_HOLDDOWN:-300}"
  local ct=0 ht=0 wait
  ok="$LEASE_DIR/fleet.$role.ok"
  now="$(spl_lease_now)"
  spl_fleet_pin "$role"
  local pinv="LEASE_PIN_BOX_${role^^}"
  cand="$(spl_fleet_candidate "$role")"
  [[ -n "$cand" ]] && ct="$(spl_fleet_tier "$cand")"
  # the hold-down clock (spec 092): "<first> <last> <tier>", the first and the
  # last tick of this unbroken run with a candidate of that vendor tier. A gap
  # over LEASE_STALE (the box was off: the file outlives a power cut) breaks the
  # run like a tick with none; so does a change of tier (SPL-2521: a claude seat
  # able again starts its own hold-down).
  local last="" stier=""; since=""
  sincef="$LEASE_DIR/fleet.$role.able-since"
  [[ -s "$sincef" ]] && read -r since last stier < "$sincef"
  [[ "$since" =~ ^[0-9]+$ && "$last" =~ ^[0-9]+$ ]] && (( now - last <= LEASE_STALE )) &&
    [[ -z "$stier" || "$stier" == "$ct" ]] || since="$now"
  if [[ -z "$cand" ]]; then rm -f "$sincef"; else echo "$since $now $ct" > "$sincef"; rm -f "$LEASE_DIR/fleet.$role."{dead-since,handed,away-alert,away-ticks,away-hold}; fi
  spl_fleet_role_hub
}

# The hub half of a role's tick: read, decide, compare-and-set, mirror, tell.
# It runs on spl_fleet_role_tick's locals (role me cand now since hold ct ht ...).
spl_fleet_role_hub() {
  if ! out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" 2>&1)" || ! spl_fleet_read "$out"; then
    spl_fleet_unreachable "$role" "$now" "$out"; return 0
  fi
  hm=""; [[ "$FH" == *@* ]] && hm="${FH##*@}"
  # the hub's silence of the holder, for the asks tick's no-orchestrator alert
  spl_fleet_age_write "$role" "$now"
  [[ -n "$FH" ]] && ht="$(spl_fleet_tier "$FH")"
  wait=$(( LEASE_STALE + ct * ${LEASE_FALLBACK_WAIT:-60} ))
  # SPL-7873: lr = this box is last-rank and the holder's is not; up = the reverse
  local lr=false up=false
  if spl_fleet_last_rank "$me" "$role"; then spl_fleet_last_rank "$hm" "$role" || { lr=true; wait="$(spl_fleet_last_rank_wait "$ct")"; }; else spl_fleet_last_rank "$hm" "$role" && up=true; fi
  if [[ -z "$cand" ]]; then
    spl_fleet_nocand "$role" "$hm" "$now"; want="$FWANT"
  elif (( FG == 0 )) || { [[ "$hm" == "$me" ]] && (( ct <= ht )); }; then
    want="$(spl_fleet_seat_move "$role" "$cand" "$ct" "$ht")"
  elif [[ "$hm" == "$me" ]] || (( FA > LEASE_STALE )); then
    # stale, or ours with only a worse vendor left (SPL-2521): a fallback
    # seat waits LEASE_FALLBACK_WAIT per vendor step, a claude seat does not
    if (( FA > wait )); then
      want="$cand@$me"
    elif [[ "$lr" == true ]]; then
      spl_fleet_once "$role.fallback-wait" "LAST-RANK-WAIT $role: $FH silent ${FA}s; $me is a last-rank box (LEASE_FALLBACK_BOXES): its $cand takes $role at ${wait}s unless a seat on a higher box does first"
    else
      spl_fleet_once "$role.fallback-wait" "FALLBACK-WAIT $role: $FH silent ${FA}s and this machine's best able seat is $cand ($(spl_fleet_vendor "$cand")): it takes $role at ${wait}s unless an able seat of a better vendor on any box does first ($(spl_fleet_why "$role"))"
    fi
  elif [[ "$lr" == true ]]; then
    spl_fleet_once "$role.last-rank" "LAST-RANK $role: $me is a last-rank box (LEASE_FALLBACK_BOXES): $FH renews it, so $me takes nothing"
  elif [[ "$up" == true ]] || (( ct < ht )) || { (( ct == ht )) && spl_fleet_outranks "$me" "$hm" "$role"; }; then
    # the handback (spec 092 FR-001): a returning box takes nothing back until
    # proven healthy; a better vendor (SPL-2521) outranks any machine rank
    if (( ct >= ht )) && spl_fleet_intermittent "$me" && [[ "$me" != "${!pinv:-}" ]]; then
      spl_fleet_once "$role.hold-int" "HOLD $role: $me is intermittent (LEASE_INTERMITTENT): it takes $role only when $FH goes stale"
    elif (( now - since < hold )); then
      spl_fleet_once "$role.hold" "HOLD $role: $me able $((now - since))s < LEASE_HOLDDOWN ${hold}s: $FH keeps it"
    else
      want="$cand@$me" handback=true
    fi
  fi
  [[ -n "$want" || -z "$cand" ]] && rm -f "$LEASE_DIR/fleet.$role.hold" "$LEASE_DIR/fleet.$role.hold-int" "$LEASE_DIR/fleet.$role.fallback-wait" "$LEASE_DIR/fleet.$role.last-rank"
  [[ "$hm" == "$me" ]] || rm -f "$LEASE_DIR/fleet.$role.nolocal" "$LEASE_DIR/fleet.$role.nolocal-limit"
  [[ "$hm" == "$me" && -z "$cand" ]] || rm -f "$LEASE_DIR/fleet.$role.nolocal-alert" "$LEASE_DIR/fleet.$role.nolocal-ticks" "$LEASE_DIR/fleet.$role.nolocal-hold" "$LEASE_DIR/fleet.$role.handoff-none"
  local won=false
  if [[ -n "$want" ]]; then
    local before="$FH" age="$FA" by="$FB" why
    why="$(spl_fleet_cas_reason "$before" "$want" "$handback" "$ct" "$ht" "$age")"
    if out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" --holder "$want" --if-gen "$FG" ${why:+--reason "$why"} 2>&1)" && spl_fleet_read "$out"; then
      [[ "$FW" == true ]] && { echo "$now" > "$ok"; echo "$FG" > "$ok.gen"; won=true; }
      [[ "$FW" == true && -n "$before" && "${before##*@}" != "$me" ]] &&
        spl_lease_log "FLEET $role: $me takes over from $before (silent ${age}s, rank $(spl_fleet_rank "${before##*@}" "$role") -> $(spl_fleet_rank "$me" "$role"))"
      [[ "$FW" == true && -n "$before" && "$before" != "$want" ]] && (( ct != ht )) &&
        spl_lease_log "VENDOR $role: $before ($(spl_fleet_vendor "${before%@*}")) -> $want ($(spl_fleet_vendor "$cand")), silent ${age}s"
      # a failover (not a priority handback) of the orchestrator: tell the owner
      # once; a switch to a fallback vendor on the same machine is one too
      [[ "$FW" == true && "$role" == orch && -n "$before" ]] && { [[ "${before##*@}" != "$me" ]] || (( ct != ht )); } && (( age > LEASE_STALE )) &&
        spl_fleet_owner_dm "$want" "$(spl_fleet_takeover_text "$want" "$before" "$age" "$by")"
    else
      spl_fleet_unreachable "$role" "$now" "$out"; return 0
    fi
  fi
  rm -f "$LEASE_DIR/fleet.$role.unreachable"
  [[ "$won" == true && "$handback" == true ]] && spl_fleet_handback_start "$role" "$want" "$before" "$now"
  # the mirror's epoch is this read's, not the tick's start: the seat checks
  # before it took up to 94 s on sat (SPL-5339) and would age a fresher keep
  spl_fleet_apply "$role" "$(spl_fleet_shown "$role" "$now")" "$(spl_lease_now)"
  # the holder (this machine, just written) copies it into every served tenant
  [[ "$won" == true ]] && { spl_fleet_mirror_bg "$role" "$FH"; rm -f "$LEASE_DIR/fleet.$role.keeping"; }
  spl_fleet_keep_mark "$role" "$cand" "$now"
  return 0
}

# ---- why a role moved (SPL-5683) ---------------------------------------------
# Until 2026-11-16 the cas named no reason, so the hub wrote no system_events
# lease.<reason> row (spec 162 3.3; 0 rows on prd), and every orchestrator
# take-over notice read "its process is gone, stalled, or it sat idle with an
# unread message older than 10 min" whatever the cause: a 2..5 min watchdog
# S1 wait included (alerts panel 64ca0e0c, task 5.6).

# spl_fleet_cas_reason <before> <want> <handback> <want tier> <holder tier>
# <silent s>: the lease_reason of a cas that moves the role (wire.LeaseReasons),
# empty for a renewal. A move away from a seat of this box names that seat's
# state: a rotation hold (rotation), a limit (limit), another vendor (vendor),
# else a seat move; a move away from another box is a failover once the row
# was stale, else a vendor or rank move.
spl_fleet_cas_reason() {
  local before="$1" want="$2" st=""
  [[ -z "$before" ]] && { echo claim; return 0; }
  [[ "$before" == "$want" ]] && return 0
  [[ "$3" == true ]] && { echo handback; return 0; }
  if [[ "${before##*@}" == "$LEASE_MACHINE" ]]; then
    st="$(spl_fleet_seat_gone "${before%@*}")" || st="$(cat "$LEASE_DIR/able.${before%@*}" 2>/dev/null)"
    if [[ "$st" == "held: rotation"* ]]; then echo rotation
    elif [[ "$st" == "wd S2:"* || "$st" == *"limit"* ]]; then echo limit
    elif (( $4 != $5 )); then echo vendor
    else echo seat_move; fi
    return 0
  fi
  if (( $6 > LEASE_STALE )); then echo failover
  elif (( $4 != $5 )); then echo vendor
  else echo claim; fi
}

# spl_fleet_takeover_cause <before> <silent s>: what this box knows of why
# <before> lost the role: the seat's own verdict when it ran here (able.<id>:
# "wd S1: HIT 40s ago", "no live process", "held: rotation since 30s", ...),
# else the silence it read on the hub row: the cause is on that box.
spl_fleet_takeover_cause() {
  local id="${1%@*}" st
  if [[ "${1##*@}" == "$LEASE_MACHINE" ]]; then
    st="$(spl_fleet_seat_gone "$id")" || st="$(cat "$LEASE_DIR/able.$id" 2>/dev/null)"
    echo "$id on this box cannot act (${st:-no verdict recorded})"
  else
    echo "its box ${1##*@} renewed the row for none of the last ${2}s (LEASE_STALE ${LEASE_STALE}s); the cause is in that box's dispatch/lease.log"
  fi
}

# spl_fleet_takeover_text <want> <before> <silent s> <writer box>: the notice.
# A row another box wrote for <before> was handed over (the two hand-offs, or
# do_spl_box_leave) and never renewed since: the notice names the box that
# handed it over, not the box that never had it (SPL-9974, 2026-12-29: the
# notice blamed a box that was off for 2 h, the row was written by another).
spl_fleet_takeover_text() {
  if [[ -n "$4" && "${2##*@}" != "$4" && "${2##*@}" != "$LEASE_MACHINE" ]]; then
    echo "Orchestrator failover: $1 took over, nobody renewed the role for ${3}s: $4 handed it over because no orch seat on $4 could act (a usage limit or a dead seat; the HANDOFF line in $4's dispatch/lease.log says which) or $4 was leaving the fleet, and the box it was handed to never took it up. $1 acts for the fleet now and hands back when a box ranked before it is able again."
  else
    echo "Orchestrator failover: $1 took over from $2, silent ${3}s: $(spl_fleet_takeover_cause "$2" "$3"). $1 acts for the fleet now and hands back when $2 is able again."
  fi
}

# ---- a same-box seat move waits out a blip (SPL-3069) ------------------------
# 2026-10-23 13:32:34Z-13:36:42Z on sat, no rotation: dispatch went c-002 ->
# c-003 -> c-002 -> c-003 -> c-002, each move telling one seat ACTIVE and the
# other STANDBY. Each move away followed a watchdog S5 HIT on c-002 (wd.log
# 13:31:45Z and 13:34:15Z, "the same call with the same result 5 times", OK
# again 90 s and 60 s later): a fresh HIT is not able (spl_lease_agent_why),
# the next able seat of the role took the row on that tick, and c-002's next
# able tick took it back. Now a move between two seats of this box at the
# same vendor tier is made only once it was wanted LEASE_SEAT_HOLD (2) ticks
# in a row, the move back too; until then the holder keeps the row
# (SEAT-HOLD, logged once). A holder that cannot act for good moves at once
# (spl_fleet_seat_gone): no live process, a rotation hold, a watchdog S2
# (limit) HIT, a stalled pane, a stuck unread. A vendor switch (another tier)
# and a cross-box move keep their own rules.
# The count is fresh for 2 x LEASE_STALE (SPL-6236), the age at which the
# keeper judges the loop hung (LEASE_KEEP_MAX), not for LEASE_STALE: sat
# 2026-11-22 05:55-06:03Z (load 93-104) ticked 228 s and 190 s apart, each
# over 180 s, so the count restarted every tick, the lease stayed on the
# failover and the master rotation's RELEASE failed (ticks measured up to
# 246 s under load, SPL-5339).

# spl_fleet_seat_gone <id>: 0 + why when <id> cannot act for good: no live
# process, a rotation hold, or a verdict in able.<id> (this tick's, when <id>
# was tried) other than "able" or a fresh watchdog HIT that is no S2 limit: a
# stalled pane (a limit, a lost login) or an unread over LEASE_UNREAD_MAX
# lasts. Files only, no pane read.
spl_fleet_seat_gone() {
  local why=""
  [[ -n "$(spl_lease_agent_pid "$1")" ]] || { echo "no live process"; return 0; }
  why="$(spl_lease_held "$1")"
  [[ -n "$why" ]] && { echo "$why"; return 0; }
  read -r why 2>/dev/null < "$LEASE_DIR/able.$1" || true
  [[ -z "$why" || "$why" == able ]] && return 1
  [[ "$why" == "wd "* && "$why" != "wd S2:"* ]] && return 1
  echo "$why"
}

# spl_fleet_seat_move <role> <cand> <cand tier> <holder tier>: the holder to
# write on a tick that may write <cand>@<this box>: that, or FH (the holder
# keeps it) while a same-box move between seats of one tier waits.
spl_fleet_seat_move() {
  local role="$1" me="$LEASE_MACHINE" f="$LEASE_DIR/fleet.$1.seat-move" from="" to="" n=0 at=0 now
  local hold="${LEASE_SEAT_HOLD:-2}" fresh=$((2 * LEASE_STALE))
  now="$(spl_lease_now)"
  if (( FG == 0 || $3 != $4 )) || [[ "${FH##*@}" != "$me" || "$FH" == "$2@$me" ]] ||
    [[ " $(spl_fleet_role_agents "$role") " != *" ${FH%@*} "* ]] || spl_fleet_seat_gone "${FH%@*}" >/dev/null; then
    rm -f "$f"; echo "$2@$me"; return 0
  fi
  [[ -s "$f" ]] && read -r from to n at < "$f"
  [[ "$from $to" == "$FH $2@$me" && "$n" =~ ^[0-9]+$ && "$at" =~ ^[0-9]+$ ]] && (( now - at <= fresh )) || n=0
  n=$((n + 1))
  (( n >= hold )) && { rm -f "$f"; echo "$2@$me"; return 0; }
  echo "$FH $2@$me $n $now" > "$f"
  (( n == 1 )) && rm -f "$LEASE_DIR/fleet.$role.seat-hold"
  spl_fleet_once "$role.seat-hold" "SEAT-HOLD $role: $FH keeps it, $2 takes it only if wanted $hold ticks in a row (LEASE_SEAT_HOLD; $(spl_fleet_why "$role"))"
  echo "$FH"
}

# ---- a far-off limit hands the role over at once (SPL-2892) ------------------
# 2026-10-22 10:23:39Z: the orch seat's claude hit its weekly limit (reset 2
# days away), grok was on its limit and agy is barred from the role by the
# data rule, so the holder box had no vendor left and retried its in-place
# switch every 2 min. Another box took the role only once the row went stale
# AND one of its seats was able (11:01:51Z, 38 min). A limit with a known
# reset is final, so waiting LEASE_STALE for the row to age buys nothing:
# when every seat of the role on the holder box sits on a watchdog S2
# kind=limit verdict (able.<id> "wd S2: HIT", <wd dir>/<id>.limit) that resets
# more than LEASE_STALE from now, the holder box writes the hub row over to
# the role's seat on the next box of the role's ranking (LEASE_ORCH /
# LEASE_MASTER: ids 001-003 exist on every box) that spl_fleet_next_box finds
# alive (SPL-9974; none: HANDOFF-NONE, the row stays). That box's able seat renews
# it on its next tick, as its own row; a box whose seat cannot act lets it go
# stale as before. ONE hop only: a box hands off only a row its own last write
# made (fleet.<role>.ok), never one handed to it, so two limited boxes never
# ping-pong. A shorter limit, a stall or a dead process keep the stale path.
# LEASE_HANDOFF=0 turns it off.

# spl_fleet_nocand <role> <holder box> <now>: no seat of the role can act
# here. Sets FWANT to the holder to write (a handoff), else empty after the
# NO-LOCAL-AGENT line (a role held here) and the in-place vendor switch.
spl_fleet_nocand() {
  local dead=""
  FWANT=""
  dead="$(spl_fleet_seat_dead "$1" "$3")"
  spl_fleet_handed_renewed "$1" "$2"
  [[ "$2" == "$LEASE_MACHINE" ]] && FWANT="$(spl_fleet_handoff "$1" "$3")" && return 0
  [[ "$2" == "$LEASE_MACHINE" && -n "$dead" ]] && FWANT="$(spl_fleet_dead_handoff "$1" "$3" "$dead")" && return 0
  FWANT=""
  if [[ "$2" == "$LEASE_MACHINE" ]]; then spl_fleet_nolocal "$1" "$3"; else spl_fleet_nolocal_away "$1" "$2" "$3"; fi
  spl_fleet_switch_tick "$1"
}

# ---- a dead holder seat hands the role to the next box (SPL-3345) ------------
# 2026-10-25 11:01:45Z: sat's c-001 sat on its claude session limit and the
# HANDOFF above wrote the orch row to c-001@pc, a seat with no process, no
# window and no agents record on pc. pc had no candidate, so it never
# renewed the row and only re-launched the in-place switch of a seat it did
# not have; the hub named the dead seat for 45 min (c-001's call, msg
# aee024ef) and the owner was sent to restore it on the wrong box. Now a box
# that holds a role while no seat of the role has a live process here (none
# under a rotation hold, for LEASE_DEAD_WAIT s, default 60) writes the row to
# the role's seat on the next box of the role's ranking (the first healthy
# one by the hub's beats, else the next ranked; never one known to have no
# able seat, SPL-7377) at once, and it launches no
# in-place switch of a dead seat (SWITCH-DEAD): the seat's restore brings it
# back, a switch has nothing to switch. One dead hand-off per role per
# LEASE_DEAD_HANDOFF_EVERY s (600), so two boxes with dead seats pass the row
# that often at most. LEASE_HANDOFF=0 turns it off with the limit handoff.

# spl_fleet_seat_dead <role> <now>: prints "for <n>s" and returns 0 once no
# seat of <role> has had a live process on this box (and none was under a
# rotation hold) for LEASE_DEAD_WAIT s; the clock is fleet.<role>.dead-since
# ("<first> <last>"), broken by a gap over LEASE_STALE (the box was off).
spl_fleet_seat_dead() {
  local role="$1" now="$2" f="$LEASE_DIR/fleet.$1.dead-since" id since="" last=""
  for id in $(spl_fleet_role_agents "$role"); do
    [[ -z "$(spl_lease_agent_pid "$id")" && -z "$(spl_lease_held "$id")" ]] || { rm -f "$f"; return 1; }
  done
  read -r since last < "$f" 2>/dev/null || true
  [[ "$since" =~ ^[0-9]+$ && "$last" =~ ^[0-9]+$ ]] && (( now - last <= LEASE_STALE )) || since="$now"
  echo "$since $now" > "$f"
  (( now - since >= ${LEASE_DEAD_WAIT:-60} )) || return 1
  echo "for $((now - since))s"
}

# spl_fleet_next_box <role>: prints the box a hand-off goes to, the first
# other box of the ranking that beats healthy and may have an able seat
# (spl_fleet_fresh_other); with no verdicts, the next ranked one not known
# seatless; rc 1 when there is none.
spl_fleet_next_box() {
  local role="$1" m ros rc=0 k="LEASE_PRIORITY_${1^^}"
  spl_fleet_fresh_other "$role" || rc=$?
  (( rc == 2 )) || return "$rc"
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  ros="$(spl_fleet_roster)" || ros=""
  IFS=, read -ra _ranked <<<"${!k:-}"
  for m in "${_ranked[@]}"; do [[ -n "$m" && "$m" != "$LEASE_MACHINE" ]] && ! spl_fleet_seatless "$role" "$m" "$ros" && { echo "$m"; return 0; }; done
  return 1
}

# spl_fleet_dead_handoff <role> <now> <dead for>: prints the new holder and
# returns 0 when this machine hands its dead seat's <role> over; 1 when not.
spl_fleet_dead_handoff() {
  local role="$1" now="$2" last="" box seat f="$LEASE_DIR/fleet.$1.dead-handoff"
  [[ "${LEASE_HANDOFF:-1}" == 1 ]] || return 1
  read -r last < "$f" 2>/dev/null || true
  [[ "$last" =~ ^[0-9]+$ ]] && (( now - last < ${LEASE_DEAD_HANDOFF_EVERY:-600} )) && return 1
  # no box to go to: the NO-LOCAL alert says so (spl_fleet_nolocal)
  box="$(spl_fleet_next_box "$role")" || return 1
  case "$role" in orch) seat="$LEASE_ORCH" ;; dispatch) seat="$LEASE_MASTER" ;; *) return 1 ;; esac
  echo "$now" > "$f"
  spl_fleet_handed_note "$role" "$box"
  spl_lease_log "HANDOFF-DEAD $role: $(spl_fleet_role_seat "$role") has no live process on $LEASE_MACHINE $3 (no rotation hold) and no seat of $role here can act: the hub row goes to $seat@$box, the next box of the ranking, now"
  echo "$seat@$box"
}

# spl_fleet_limit_read <id> <now>: the reset epoch of <wd dir>/<id>.limit;
# rc 1 when there is none, or when the box's login probe has said ok since
# the watchdog wrote it (spl_lc_login_ok_after): a stale stamp is no limit
# (SPL-5617, sat 2026-11-13/14 07:2xZ: NO-LOCAL-AGENT orch on an old stamp).
spl_fleet_limit_read() {
  local f="${WD_STATE_DIR:-$LEASE_DIR/wd}/$1.limit" r="" t
  read -r r < "$f" 2>/dev/null || return 1
  [[ "$r" =~ ^[0-9]+$ ]] || return 1
  declare -F spl_lc_login_ok_after >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-agent-login-check.func.sh"
  t="$(stat -c %Y "$f" 2>/dev/null)" || return 1
  spl_lc_login_ok_after "$t" "$2" && return 1
  echo "$r"
}

# spl_fleet_seat_limit <id> <now>: prints the reset epoch while <id> sits on a
# watchdog S2 kind=limit verdict (able.<id> "wd S2: HIT", <wd dir>/<id>.limit)
# that resets after <now>; rc 1 otherwise.
spl_fleet_seat_limit() {
  local why="" r=""
  read -r why < "$LEASE_DIR/able.$1" 2>/dev/null || true
  [[ "$why" == "wd S2: HIT"* ]] || return 1
  r="$(spl_fleet_limit_read "$1" "$2")" || return 1
  (( r > $2 )) || return 1
  echo "$r"
}

# spl_fleet_role_limit <role> <now>: the earliest reset while EVERY seat of
# <role> here sits on a vendor limit (spl_fleet_seat_limit); rc 1 otherwise.
spl_fleet_role_limit() {
  local id r until=""
  for id in $(spl_fleet_role_agents "$1"); do
    r="$(spl_fleet_seat_limit "$id" "$2")" || return 1
    [[ -z "$until" ]] || (( r < until )) && until="$r"
  done
  [[ -n "$until" ]] && echo "$until"
}

# spl_fleet_handoff <role> <now>: prints the new holder and returns 0 when
# this machine hands <role> over; 1 when it does not.
spl_fleet_handoff() {
  local role="$1" now="$2" id why r until="" won="" box seat
  [[ "${LEASE_HANDOFF:-1}" == 1 ]] || return 1
  read -r won < "$LEASE_DIR/fleet.$role.ok" 2>/dev/null || return 1
  [[ "$won" =~ ^[0-9]+$ ]] && spl_fleet_age_known && (( now - FA - won <= LEASE_PERIOD / 2 )) || return 1
  # the row must be the very write of ours (SPL-3345): a dead-seat hand-back
  # can land inside the same half period, with a newer gen
  read -r r < "$LEASE_DIR/fleet.$role.ok.gen" 2>/dev/null && [[ "$r" =~ ^[0-9]+$ ]] && (( r != FG )) && return 1
  for id in $(spl_fleet_role_agents "$role"); do
    why="$(cat "$LEASE_DIR/able.$id" 2>/dev/null)"
    [[ "$why" == "wd S2: HIT"* ]] || return 1
    r="$(spl_fleet_limit_read "$id" "$now")" || return 1
    (( r - now > LEASE_STALE )) || return 1
    [[ -z "$until" ]] || (( r < until )) && until="$r"
  done
  [[ -n "$until" ]] || return 1
  if ! box="$(spl_fleet_next_box "$role")"; then
    spl_fleet_once "$role.handoff-none" "HANDOFF-NONE $role: no seat of $role here can act until $(spl_fleet_utc "$until") (watchdog S2 kind=limit) and no other box can take it ($(spl_fleet_others "$role" "$(spl_fleet_health_get)")): $LEASE_MACHINE keeps the row until it goes stale"
    return 1
  fi
  case "$role" in orch) seat="$LEASE_ORCH" ;; dispatch) seat="$LEASE_MASTER" ;; *) return 1 ;; esac
  spl_fleet_handed_note "$role" "$box"
  spl_lease_log "HANDOFF $role: $(spl_fleet_role_seat "$role") cannot act until $(date -u -d "@$until" +%FT%TZ) (watchdog S2 kind=limit) and no seat of $role here can: the hub row goes to $seat@$box now, not after LEASE_STALE"
  echo "$seat@$box"
}

# ---- a rank handback names ONE holder (2026-10-11, two holders for 54 s) ------
# Every box reads the hub row once per tick. A handback takes the row from a
# holder that is alive and renewing (07:59:55Z: "silent 19s"), and that box
# sees it only on its next read, up to one LEASE_PERIOD later (sat: 54 s).
# Mirrored at once, the claimant told its seat ACTIVE while the old seat was
# still ACTIVE. Now the claimant keeps naming the old holder locally for one
# LEASE_PERIOD after its win (fleet.<role>.handback = "<epoch> <old> <new>"),
# by which time the old box has read the row and stood its seat down; then it
# names itself and tells its seat ACTIVE. The hub row (the post routing) moves
# at once. A take-over from a stale or absent holder waits for nobody.
# The wait ends on a tick that cannot read the hub too (SPL-2246,
# 2026-10-16 19:15-19:18Z: every dial after the win hung, the claimant kept
# naming the old box while the old box read the claimant from the hub, both
# seats STANDBY): see spl_fleet_unreachable.

# spl_fleet_handback_start <role> <new> <old> <now>: start the wait, log it once.
spl_fleet_handback_start() {
  echo "$4 $3 $2" > "$LEASE_DIR/fleet.$1.handback"
  spl_lease_log "HANDBACK $1: $2 holds it on the hub; this machine names $3 until ${3##*@} has read it (one LEASE_PERIOD, ${LEASE_PERIOD}s), then tells its seat ACTIVE"
}

# spl_fleet_shown <role> <now>: the holder this machine mirrors, FH unless a
# handback of ours is still inside its wait. A row no longer ours ends it.
spl_fleet_shown() {
  local f="$LEASE_DIR/fleet.$1.handback" at="" old="" new=""
  [[ -s "$f" ]] && read -r at old new < "$f"
  if [[ "$at" =~ ^[0-9]+$ && -n "$old" && "${FH##*@}" == "$LEASE_MACHINE" ]] && (( $2 - at < LEASE_PERIOD )); then
    echo "$old"; return 0
  fi
  rm -f "$f"
  echo "$FH"
}

# A hub call failed. Holding on past LEASE_STALE without a renewal means the
# other machine may already act: demote locally rather than act twice.
# A handback of ours past its wait ends here too: inside LEASE_STALE of our
# last won write the hub row is still ours, so this machine names itself.
spl_fleet_unreachable() {
  local role="$1" now="$2" last=0 mine hb="$LEASE_DIR/fleet.$1.handback" at="" old="" new=""
  spl_fleet_once "$role.unreachable" "HUB-UNREACHABLE $role: $(tr '\n' ' ' <<<"$3" | cut -c1-200)"
  # the holder's silence counts from here at the most (spl_fleet_switch_tick)
  echo "$now" > "$LEASE_DIR/fleet.$role.hub-down" 2>/dev/null || true
  [[ -f "$LEASE_DIR/fleet.$role.ok" ]] && last="$(cat "$LEASE_DIR/fleet.$role.ok")"
  [[ -s "$hb" ]] && read -r at old new < "$hb"
  if [[ "$at" =~ ^[0-9]+$ && "$new" == *@"$LEASE_MACHINE" ]] && (( now - at >= LEASE_PERIOD && now - last <= LEASE_STALE )); then
    rm -f "$hb"; spl_fleet_apply "$role" "$new" "$now"
  fi
  mine="$(cat "$LEASE_DIR/fleet.$role.holder" 2>/dev/null)"
  [[ "${mine##*@}" == "$LEASE_MACHINE" ]] && (( now - last > LEASE_STALE )) &&
    spl_fleet_apply "$role" "none@unreachable" "$now"
  return 0
}

# Log a condition once until it clears (the marker is removed by the caller).
spl_fleet_once() {
  [[ -f "$LEASE_DIR/fleet.$1" ]] && return 0
  touch "$LEASE_DIR/fleet.$1"; spl_lease_log "$2"
}

# ---- NO-LOCAL-AGENT with nowhere to fall (sat-alone plan row 10) -------------
# This machine holds <role> and no local seat can act. The lease log line
# alone was the whole signal: on 2026-10-18 01:35:46Z sat's weekly reboot left
# dispatch with no seat, and the role fell to the PC box. With the PC box off
# (the owner's absence windows) a stale lease has no other box to go to, so
# nobody dispatches until a seat is restarted by hand. Now, when no OTHER box
# of the role's ranking is healthy by the hub's beats (spl_fleet_health_get;
# degraded, recovering, or with no beat at all), ONE alert per episode: a post
# in #alerts (spl_fleet_alert_post) and a spool note to the orch holder
# (<dir>/fleet.orch.age, else LEASE_ORCH). The marker fleet.<role>.nolocal-alert
# clears when a local candidate is back or the role leaves this machine. No
# verdicts at all (LEASE_HEALTH=0, an unread beats list) = no judgement: the
# log line only, as before.

# ---- a box that beats is not a box that can act (SPL-7377) --------------------
# 2026-12-06 (SPL-7895): the orch seats of two boxes were dead, both boxes beat
# healthy, so each HANDOFF-DEAD judged the other able: the row went back and
# forth 10 times, every write made it fresh again, and no alert came. "Can
# take the role" is now a healthy box that is not known to have no able seat:
# - the fleet roster (the lease desk's .hub/roster.json, the hub pushes it on
#   every announce) names no seat of the role on it, any vendor letter: a box
#   leaves a seat out once its own run report has called it dead or stuck for
#   cnf env.box.agent_drop_after_minutes (60). An old or unread roster says
#   nothing;
# - or, inside that hour, the hub row itself says so: this box handed the role
#   to it and it came back with no renewal by it (fleet.<role>.handed, "<box>
#   <gen of the hand-off>"). An able seat here, or a renewal there, ends it.
# A box skipped by mistake loses nothing: its able seat takes the silent row
# itself after LEASE_STALE.

# spl_fleet_roster: prints the roster, {<box>: [<agent id>, ...]}; rc 1 when it
# is not known (no desk, unread, or older than LEASE_ROSTER_MAX_AGE).
spl_fleet_roster() {
  local LD LB f at out; local -a LAS=()
  if [[ -n "${LEASE_ROSTER_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($LEASE_ROSTER_CMD 2>/dev/null)" || return 1
  else
    [[ -z "${LEASE_HUB_CMD:-}" && -n "${LEASE_TENANT:-}" && -n "${LEASE_DESK_BOX:-}" ]] || return 1
    spl_fleet_desk_at "$LEASE_TENANT" 2>/dev/null || return 1
    f="$LD/spool/.hub/roster.json"
    at="$(spl_fleet_hop stat -c %Y "$f" 2>/dev/null)"
    [[ "$at" =~ ^[0-9]+$ ]] && (( $(spl_lease_now) - at <= ${LEASE_ROSTER_MAX_AGE:-900} )) || return 1
    out="$(spl_fleet_hop cat "$f" 2>/dev/null)" || return 1
  fi
  jq -ce 'select(type == "object" and length > 0)' 2>/dev/null <<<"$out"
}

# spl_fleet_seatless <role> <box> <roster|"">: 0 when <box> is known to have no
# able seat of <role>; 1 when it may have one.
spl_fleet_seatless() {
  local b g ids="$LEASE_ORCH"
  while read -r b g; do
    [[ "$b" == "$2" && "$g" =~ ^[0-9]+$ ]] && (( FG > g )) && return 0
  done < <(cat "$LEASE_DIR/fleet.$1.handed" 2>/dev/null)
  [[ -n "$3" ]] || return 1
  [[ "$1" == dispatch ]] && ids="$LEASE_MASTER $LEASE_FAILOVER"
  [[ "$(jq -r --arg b "$2" --arg ids "$ids" 'def num: sub("^[^-]*-"; "");
    ($ids | split(" ") | map(num)) as $n | [(.[$b] // [])[] | num] | any(. as $x | $n | index($x) != null)' <<<"$3" 2>/dev/null)" == false ]]
}

# spl_fleet_handed_note <role> <box>: the row goes to <box> with the next gen.
spl_fleet_handed_note() {
  local f="$LEASE_DIR/fleet.$1.handed"
  { grep -v "^$2 " "$f" 2>/dev/null; echo "$2 $((FG + 1))"; } > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
}

# spl_fleet_handed_renewed <role> <holder box>: a box that renewed the row it
# was handed has an able seat: forget the hand-off.
spl_fleet_handed_renewed() {
  local f="$LEASE_DIR/fleet.$1.handed"
  [[ -s "$f" && -n "$2" ]] || return 0
  awk -v b="$2" -v g="$FG" '!($1 == b && g + 0 > $2 + 0)' "$f" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
}

# spl_fleet_silent_long: 0 when the row went unrenewed for so long that every
# able seat of every vendor on any box has had its turn (LEASE_SILENT_ALERT):
# nobody can take it, whatever the roster still says.
spl_fleet_silent_long() {
  local vs
  IFS=, read -ra vs <<<"${LEASE_VENDOR_ORDER:-claude,grok,agy,claude2}"
  spl_fleet_age_known && (( FA > ${LEASE_SILENT_ALERT:-$((LEASE_STALE + 2 * ${#vs[@]} * ${LEASE_FALLBACK_WAIT:-60} + 2 * ${LEASE_PERIOD:-60}))} ))
}

# spl_fleet_others <role> <verdicts> [<box to leave out>]: "<box>: <state>, ..."
# for the alert, the other ranked boxes and why each cannot take the role.
spl_fleet_others() {
  local k="LEASE_PRIORITY_${1^^}" m st ros out=""
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  ros="$(spl_fleet_roster)" || ros=""
  IFS=, read -ra _ranked <<<"${!k:-}"
  for m in "${_ranked[@]}"; do
    [[ -n "$m" && "$m" != "$LEASE_MACHINE" && "$m" != "${3:-}" ]] || continue
    st="$(jq -r --arg b "$m" '.[$b].state // "no beats"' <<<"$2" 2>/dev/null)"
    if [[ "$st" == healthy ]]; then
      if spl_fleet_seatless "$1" "$m" "$ros"; then st+=", no able $1 seat"; else st+=", did not take it"; fi
    fi
    out+="${out:+, }$m: $st"
  done
  echo "${out:-no other box ranked}"
}

# spl_fleet_fresh_other <role> [<box to leave out>]: prints the first OTHER box
# of the role's ranking whose beat verdict is healthy and that may have an able
# seat (spl_fleet_seatless); rc 1 when there is none, rc 2 when
# the beats judged nobody (no verdicts: unknown) or a hub stall holds the box
# alerts (spl_fleet_stall_view: a box it explains counts healthy).
spl_fleet_fresh_other() {
  local role="$1" v k="LEASE_PRIORITY_${1^^}" m ros
  v="$(spl_fleet_health_get)"
  [[ -n "$v" && "$v" != '{}' ]] || return 2
  # a hub stall judges nobody (SPL-3196): no NO-LOCAL alert while it holds
  v="$(spl_fleet_stall_view "$v")" || return 2
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  ros="$(spl_fleet_roster)" || ros=""
  IFS=, read -ra _ranked <<<"${!k}"
  for m in "${_ranked[@]}"; do
    [[ -n "$m" && "$m" != "$LEASE_MACHINE" && "$m" != "${2:-}" ]] || continue
    [[ "$(jq -r --arg b "$m" '.[$b].state // "none"' <<<"$v" 2>/dev/null)" == healthy ]] &&
      ! spl_fleet_seatless "$role" "$m" "$ros" && { echo "$m"; return 0; }
  done
  return 1
}

# ---- a busy tick holds the NO-LOCAL alert (SPL-5640) -------------------------
# 2026-11-14 07:22Z sat posted "NO-LOCAL-AGENT orch on sat ... Nobody acts as
# orch" (owner: "Why ?!", msg 43a2229f): c-001 was working through a
# 39-message backlog, one message sat unread over 2 min, the watchdog's S1 hit
# was fresh, and one tick judged the seat not able. Now, while a seat of the
# role still has a live process here (or is under a rotation hold), the alert
# waits until no seat has been able for LEASE_NOLOCAL_TICKS consecutive ticks
# (default 3; 1 = the old first-tick alert). The count is
# fleet.<role>.nolocal-ticks ("<n> <last>"); an able tick or the role leaving
# this machine clears it, a gap over LEASE_STALE (the box was off) restarts
# it. No seat with a process at all is no busy tick: the alert as before. The
# NO-LOCAL-AGENT log line is not held.

# spl_fleet_nolocal_hold <role> <now> [nolocal|away]: rc 0 holds the alert this
# tick; the last names the counter (a role held here, or on another box).
spl_fleet_nolocal_hold() {
  local role="$1" now="$2" f="$LEASE_DIR/fleet.$1.${3:-nolocal}-ticks" n="" last="" id live=false want="${LEASE_NOLOCAL_TICKS:-3}"
  for id in $(spl_fleet_role_agents "$role"); do
    [[ -n "$(spl_lease_agent_pid "$id")" || -n "$(spl_lease_held "$id")" ]] && { live=true; break; }
  done
  $live || { rm -f "$f"; return 1; }
  read -r n last < "$f" 2>/dev/null || true
  [[ "$n" =~ ^[0-9]+$ && "$last" =~ ^[0-9]+$ ]] && (( now - last <= LEASE_STALE )) || n=0
  n=$((n + 1)); echo "$n $now" > "$f"
  [[ "$want" =~ ^[0-9]+$ ]] || want=3
  (( n < want )) || return 1
  spl_fleet_once "$role.${3:-nolocal}-hold" "NO-LOCAL-HOLD $role: a seat of $role here still runs; the alert waits for $want ticks with no seat able (LEASE_NOLOCAL_TICKS)"
  return 0
}

# spl_fleet_nolocal <role> [now]: the NO-LOCAL-AGENT line (once), and the
# alert when no other box can take the role (after the busy hold above).
spl_fleet_nolocal() {
  local role="$1" now="${2:-}" me="$LEASE_MACHINE" rc=0 others text lim limtxt="" until
  [[ -n "$now" ]] || now="$(spl_lease_now)"
  # every seat on a vendor limit (SPL-3345): the line names the reset, once
  # (also when the limit is read only after the first line)
  if lim="$(spl_fleet_role_limit "$role" "$now")"; then
    limtxt="; every seat of $role here sits on a vendor limit until $(spl_fleet_utc "$lim")"
    [[ -f "$LEASE_DIR/fleet.$role.nolocal" ]] &&
      spl_fleet_once "$role.nolocal-limit" "NO-LOCAL-AGENT $role: $FH$limtxt, no vendor switch took"
    touch "$LEASE_DIR/fleet.$role.nolocal-limit"
  fi
  spl_fleet_once "$role.nolocal" "NO-LOCAL-AGENT $role: this machine holds it ($FH) but has no live candidate able to act ($(spl_fleet_why "$role"))$limtxt; it goes stale in ${LEASE_STALE}s"
  [[ -f "$LEASE_DIR/fleet.$role.nolocal-alert" ]] && return 0
  spl_fleet_nolocal_hold "$role" "$now" && return 0
  spl_fleet_fresh_other "$role" >/dev/null || rc=$?
  (( rc == 1 )) || { (( rc == 0 )) && spl_fleet_silent_long; } || return 0
  others="$(spl_fleet_others "$role" "$(spl_fleet_health_get)")"
  touch "$LEASE_DIR/fleet.$role.nolocal-alert"
  text="NO-LOCAL-AGENT $role on $me: it holds $role ($FH) with no seat able to act ($(spl_fleet_why "$role")), and no other box can take it ($others). Nobody acts as $role until a $role seat on $me is restarted."
  [[ -n "$lim" && -n "$limtxt" ]] && until="$(spl_fleet_utc "$lim")" &&
    text="NO-LOCAL-AGENT $role on $me: it holds $role ($FH) with no seat able to act ($(spl_fleet_why "$role"))$limtxt, and no other box can take it ($others). Nobody acts as $role until $until, when that limit resets, unless a seat of another vendor takes it first."
  spl_lease_log "NO-LOCAL-ALERT $role: no other fresh box ($others)"
  spl_fleet_nolocal_say "$text"
}

# spl_fleet_nolocal_say <text>: the #alerts post and the orch holder's note.
spl_fleet_nolocal_say() {
  local text="$1" to="" me="$LEASE_MACHINE"
  spl_fleet_alert_post "$text" no-local-agent || true
  [[ -r "$LEASE_DIR/fleet.orch.age" ]] && read -r to _ < "$LEASE_DIR/fleet.orch.age"
  [[ "$to" == *@* && "$to" != none* ]] || to="$LEASE_ORCH"
  [[ "${to##*@}" == "$me" ]] && to="${to%@*}"
  spl_lease_tell "$to" "FLEET LEASE ALERT: $text"
  return 0
}

# spl_fleet_nolocal_away <role> <holder box> <now>: the same alert for a role
# another box holds (SPL-7377). A box that is off cannot say that it has no
# able seat, so nobody did. Now, when the row is silent past LEASE_STALE, the
# holder's box is not healthy by the beats, no seat here can act (the caller's
# case) and no third box can take it, the first healthy box of the ranking
# says it, once until the row is renewed or a seat here is able. A holder's box
# that beats healthy raises its own (spl_fleet_nolocal): two boxes never both.
spl_fleet_nolocal_away() {
  local role="$1" hm="$2" now="$3" f="$LEASE_DIR/fleet.$1.away-alert" v m first="" rc=0 k="LEASE_PRIORITY_${1^^}" others
  (( FG > 0 )) && spl_fleet_age_known || return 0
  (( FA > LEASE_STALE )) || { rm -f "$LEASE_DIR/fleet.$role."{away-alert,away-ticks,away-hold}; return 0; }
  [[ ! -f "$f" ]] || return 0
  v="$(spl_fleet_health_get)"
  [[ -n "$v" && "$v" != '{}' ]] && v="$(spl_fleet_stall_view "$v")" || return 0
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  IFS=, read -ra _ranked <<<"${!k:-}"
  for m in "$hm" "${_ranked[@]}"; do
    [[ "$(jq -r --arg b "$m" '.[$b].state // "none"' <<<"$v" 2>/dev/null)" == healthy ]] && { first="$m"; break; }
  done
  [[ "$first" == "$LEASE_MACHINE" ]] || return 0
  spl_fleet_nolocal_hold "$role" "$now" away && return 0
  spl_fleet_fresh_other "$role" "$hm" >/dev/null || rc=$?
  (( rc == 1 )) || { (( rc == 0 )) && spl_fleet_silent_long; } || return 0
  others="$(spl_fleet_others "$role" "$v" "$hm")"
  touch "$f"
  spl_lease_log "NO-LOCAL-ALERT $role: ${FH:-nobody} silent ${FA}s, no able seat here and no other box can take it ($others)"
  spl_fleet_nolocal_say "NO-LOCAL-AGENT $role on $LEASE_MACHINE: ${FH:-nobody} holds $role and has not renewed it for $((FA / 60)) min, its box is $(jq -r --arg b "$hm" '.[$b].state // "sending no beats"' <<<"$v"), no seat here can act ($(spl_fleet_why "$role")), and no other box can take it ($others). Nobody acts as $role until a $role seat is restarted on one of these boxes."
}

# spl_fleet_standby_text <role> <holder>: what the seat that lost <role> is told.
# The orch lease decides the cluster role only: an orchestrator that loses it to
# another box goes on running and filling its own box (SPEC-spool-fleet-roles.md
# section 1.5, SPL-9373). When the new holder is a seat of this box, that seat
# runs the box, and the old one stands by in full, as a dispatcher does.
spl_fleet_standby_text() {
  local role="$1" holder="$2"
  if [[ "$role" == orch && "${holder##*@}" != "$LEASE_MACHINE" ]]; then
    printf '%s' "FLEET LEASE orch: STANDBY for the cluster role only - $holder holds it now. Finish the message in hand. You still run your own box: keep its seats running and fill it to the max of its load band (do_spl_box_pick). Leave to the holder: other boxes and their seats, the network, the infra, the role's asks, and every post in the channels (runbook-orchestrator.md section 4)."
    return 0
  fi
  printf '%s' "FLEET LEASE $role: STANDBY - $holder holds it now. Finish the message in hand, then do not route, spawn or post; read and stay ready."
}

# Mirror the holder locally and tell the agents a change moves.
spl_fleet_apply() {
  local role="$1" holder="$2" now="$3" prev id
  # always <ID>@<box>: ids 001-003 exist on EVERY box, a bare id cannot tell them apart
  spl_fleet_mirror_put "$role" "$holder" "$now"
  prev="$(cat "$LEASE_DIR/fleet.$role.holder" 2>/dev/null)"
  [[ "$prev" == "$holder" ]] && return 0
  echo "$holder" > "$LEASE_DIR/fleet.$role.holder"
  spl_lease_log "FLEET $role: ${prev:-none} -> $holder"
  for id in $(spl_fleet_role_agents "$role"); do
    if [[ "$holder" == "$id@$LEASE_MACHINE" ]]; then
      # the asks to the orchestrator are the orchestrator's alone: a
      # dispatcher must never ack or close them (CLE-002 refused, msg ee1b0942)
      local asks=""
      [[ "$role" == orch ]] && asks=" and every open ask to the orchestrator (do_spl_orch_inbox: ack, then close each)"
      spl_lease_tell "$id" "FLEET LEASE $role: you are now ACTIVE (fleet $LEASE_FLEET, was ${prev:-none}). Act for the whole fleet until told STANDBY; pick up what the previous holder left unanswered (do_spl_unanswered_sweep)$asks."
    elif [[ "$prev" == "$id@$LEASE_MACHINE" ]]; then
      spl_lease_tell "$id" "$(spl_fleet_standby_text "$role" "$holder")"
    fi
  done
  [[ "$role" == dispatch && "$holder" != "$LEASE_ORCH@$LEASE_MACHINE" ]] &&
    spl_lease_tell "$LEASE_ORCH" "FLEET LEASE dispatch: ${prev:-none} -> $holder."
  return 0
}

# ---- the keeper: a slow tick does not age the holder's row (SPL-5339) --------
# 2026-11-11 on sat (load5 121..136), 198 ticks in dial.log: LEASE_PERIOD is
# 60 s but one tick took 124 s (p50), 184 s (p90), 246 s (max). The time is
# the seat checks (spl_fleet_candidate, /proc + pane + transcript under that
# load): pin-<role> to the role's read 19 s / 26 s (p50), 94 s (max); the hub
# calls are 1.6 s (p50) and the tenant copies already run off the thread
# (SPL-5120). So the t1 dispatch row was renewed every 120 s (p50) and over
# LEASE_STALE in 21 of 181 ticks: dispatch-check showed "lease: GAP stale"
# while c-002@sat held it, and the <pc box> took the role from a live holder
# ("<pc box> takes over from c-002@sat (silent 213s)", 20:00:36Z): 25 times
# 00:36-20:00Z (orch 15, dispatch 10), each "silent 181s".."234s", each back
# by a handback minutes later.
# Now a keeper process beside the loop renews the row the loop LAST JUDGED its
# own, between ticks: the tick writes <dir>/fleet.<role>.keep-holder
# ("<holder> <epoch>") when the hub names <cand>@<this box> after its write,
# <cand> being the seat this very tick found able, and removes it otherwise
# (no seat, a move, a hold, another box). Every LEASE_KEEP_EVERY s (30) the
# keeper, for a row whose last own write (fleet.<role>.ok) is LEASE_KEEP_AFTER
# s (1.5 x LEASE_PERIOD: a healthy tick never reaches it) old or more, reads
# the row and, only while the hub still names that holder, compare-and-sets
# the SAME holder on that gen. On a win it refreshes fleet.<role>.ok and the
# local mirror, the mirror only while it still names that holder (a handback
# wait keeps its old name), and copies to the tenants. It never names a holder the hub does not; any change of holder
# stays the tick's. A tick whose last judgement is older than LEASE_KEEP_MAX s
# (2 x LEASE_STALE) is not kept: a hung loop still lets the row go stale, at
# worst LEASE_KEEP_MAX + LEASE_STALE (540 s) after its last judgement. A
# race with the tick is settled by --if-gen: one of the two writes loses and
# the next tick reads the row again. One KEEP line per episode in lease.log.
# LEASE_KEEP=0 turns it off; off under SPOOL_TEST=1 or the LEASE_HUB_CMD stub
# unless LEASE_KEEP=1.

# spl_fleet_mirror_put <role> <holder> <epoch> [<only while it names>]: the
# local mirror, one writer at a time (the tick and the keeper).
spl_fleet_mirror_put() {
  local f cur=""
  f="$(spl_fleet_mirror_file "$1")"
  ( flock -w 5 9 || true
    if [[ -n "${4:-}" ]]; then read -r cur _ 2>/dev/null < "$f"; [[ "$cur" == "$4" ]] || exit 0; fi
    printf '%s %s\n' "$2" "$3" > "$f.tmp.$BASHPID" && mv -f "$f.tmp.$BASHPID" "$f" ) 9>"$LEASE_DIR/fleet.$1.put.lock"
}

# spl_fleet_keep_mark <role> <cand> <now>: what the keeper may renew after
# this tick (see above).
spl_fleet_keep_mark() {
  local f="$LEASE_DIR/fleet.$1.keep-holder"
  if [[ -n "$2" && "$FH" == "$2@$LEASE_MACHINE" ]]; then
    printf '%s %s\n' "$FH" "$3" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
  else
    rm -f "$f"
  fi
}

# spl_fleet_keep_role <role>: one keeper pass for one role.
spl_fleet_keep_role() {
  local role="$1" h="" at="" last="" now out FH FG FA FW
  now="$(spl_lease_now)"
  read -r h at 2>/dev/null < "$LEASE_DIR/fleet.$role.keep-holder" || return 0
  [[ "$h" == *@"$LEASE_MACHINE" && "$at" =~ ^[0-9]+$ ]] && (( now - at <= ${LEASE_KEEP_MAX:-$((2 * LEASE_STALE))} )) || return 0
  read -r last 2>/dev/null < "$LEASE_DIR/fleet.$role.ok" || true
  [[ "$last" =~ ^[0-9]+$ ]] || last="$at"
  (( now - last >= ${LEASE_KEEP_AFTER:-$((LEASE_PERIOD * 3 / 2))} )) || return 0
  out="$(LEASE_HUB_TRIES=1 spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" 2>&1)" && spl_fleet_read "$out" || return 0
  [[ "$FH" == "$h" ]] || return 0
  out="$(LEASE_HUB_TRIES=1 spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" --holder "$h" --if-gen "$FG" 2>&1)" &&
    spl_fleet_read "$out" && [[ "$FW" == true && "$FH" == "$h" ]] || return 0
  now="$(spl_lease_now)"
  echo "$now" > "$LEASE_DIR/fleet.$role.ok"; echo "$FG" > "$LEASE_DIR/fleet.$role.ok.gen"
  spl_fleet_mirror_put "$role" "$h" "$now" "$h"
  spl_fleet_once "$role.keeping" "KEEP $role: no tick renewed $h for $((now - last))s, the keeper renews it (LEASE_KEEP_EVERY ${LEASE_KEEP_EVERY:-30}s)"
  spl_fleet_mirror_bg "$role" "$h"
}

spl_fleet_keep_tick() {
  spl_fleet_keep_role orch
  spl_fleet_keep_role dispatch
  return 0
}

# spl_fleet_keeper_start <loop pid>: the keeper process; it ends with the loop.
spl_fleet_keeper_start() {
  local on="${LEASE_KEEP:-1}" every="${LEASE_KEEP_EVERY:-30}"
  [[ "${SPOOL_TEST:-0}" == 1 || -n "${LEASE_HUB_CMD:-}" ]] && on="${LEASE_KEEP:-0}"
  [[ "$on" == 1 ]] || return 0
  [[ "$every" =~ ^[1-9][0-9]*$ ]] || every=30
  # the loop is checked after the sleep: a crashed loop gets no pass (R7 N1)
  ( while sleep "$every" && kill -0 "$1" 2>/dev/null && ! spl_test_owner_gone; do
      spl_fleet_keep_tick
    done ) 7>&- 8>&- 9>&- &
  return 0
}

spl_lease_fleet_tick() {
  spl_fleet_role_tick orch
  spl_fleet_role_tick dispatch
  spl_fleet_bench_tick
  spl_lease_bench_page_tick
  spl_lease_asks_tick
  spl_lease_agent_run_tick
  return 0
}

# The bench page (SPL-8042, do_spl_bench_page): a box benched 15+ min pages
# the owner, hourly while it stays benched, one line when it is back. Its own
# process like the asks timer, started only while a bench or page record
# exists, so a quiet fleet forks nothing. LEASE_BENCH_PAGE=0 turns it off (the
# tests' default, under SPOOL_TEST=1).
spl_lease_bench_page_tick() {
  local on="${LEASE_BENCH_PAGE:-1}" r
  [[ "${SPOOL_TEST:-0}" == 1 ]] && on="${LEASE_BENCH_PAGE:-0}"
  [[ "$on" == 1 ]] || return 0
  for r in "$LEASE_DIR"/fleet.bench.sent.* "$LEASE_DIR"/fleet.bench.page.*; do
    [[ -e "$r" ]] && break
  done
  [[ -e "${r:-}" ]] || return 0
  local LD LB; local -a LAS=(); spl_fleet_action_as
  ( timeout -k 1 "${LEASE_BENCH_PAGE_TIMEOUT:-300}" "${LAS[@]}" env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" BENCH_PAGE_DIR="$LEASE_DIR" DRY_RUN=0 \
      "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" -a do_spl_bench_page >>"$LEASE_DIR/bench-page.out" 2>&1 7>&- 8>&- & ) 2>/dev/null
  return 0
}

# The asks timer (CLE-77929, SPEC-spool-fleet-roles.md 4.3): every machine
# pushes its journal asks to the hub, and the orch holder's machine re-raises
# what nobody acked (do_spl_asks_tick). Its own process, so it runs the
# current code and can never stall or kill the lease; it serialises itself.
# LEASE_ASKS=0 turns it off (the tests' default, under SPOOL_TEST=1).
spl_lease_asks_tick() {
  local on="${LEASE_ASKS:-1}"
  [[ "${SPOOL_TEST:-0}" == 1 ]] && on="${LEASE_ASKS:-0}"
  [[ "$on" == 1 ]] || return 0
  local LD LB; local -a LAS=(); spl_fleet_action_as
  ( timeout -k 1 "${LEASE_ASKS_TIMEOUT:-120}" "${LAS[@]}" env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" "${LEASE_ASKS_RUN:-$PROJ_PATH/run}" \
      -a do_spl_asks_tick >>"$LEASE_DIR/asks.out" 2>&1 7>&- 8>&- & ) 2>/dev/null
  return 0
}

# fleet-show: one line per role, "<role> <holder> <age-seconds> <gen>", from the hub.
spl_fleet_show() {
  local role out
  for role in orch dispatch; do
    out="$(spl_fleet_hub --fleet "$LEASE_FLEET" --role "$role" 2>&1)" && spl_fleet_read "$out" ||
      { echo "$role ERROR $(tr '\n' ' ' <<<"$out" | cut -c1-200)"; continue; }
    echo "$role ${FH:-none} $FA $FG"
  done
}
