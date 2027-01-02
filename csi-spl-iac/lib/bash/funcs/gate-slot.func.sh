#!/usr/bin/env bash
# Box-wide gate slots (SPL-7125): at most N heavy test-gate runs at once on a
# box, the rest queue. Measured before it (pre-push.log of both box users,
# 2026-11-27..12-04, n=1676 heavy parts on 282 trees): 3 or more heavy parts
# ran at once in 33% of the busy minutes, peak 11; the orc part's median went
# 158 s alone -> 540 s beside two others, wui 101 s -> 175 s. Runs that share
# the CPU all finish late; queued ones finish one after another.
#
# A slot is a file slot-<i> in SPL_GATE_SLOT_DIR, held by an flock on an fd of
# this shell. The kernel frees it when the holder dies. A child that inherited
# the fd (a test's daemon left running) keeps the lock past its holder, so the
# holder records itself in slot-<i>.who (pid, start time, user, agent, since,
# label) and writes "released" there when done: a locked slot whose .who names
# a dead or released holder is reclaimed by putting a fresh, already locked
# file at its path (the orphan keeps the old inode). Every take, reclaim and
# release runs under one guard flock, so two waiters never take one slot.
#
# Queue order (SPL-7338): a waiter takes a ticket, q-<seq> in the slot dir
# (its pid, start time, label), and only the oldest live ticket may take a
# free slot, so a later arrival never passes an earlier one. Before it, every
# poller raced for the guard and one waited 3294 s while three later runs got
# slots. A ticket whose waiter is gone (pid or start time differ) is dropped
# by the next waiter that reads the line, so a dead waiter never blocks it.
#
# Land turn first (SPL-7731): the lane holding the land SLOT queued its
# orc-features part 11th of 12 behind pre-gates of lanes that land later, and
# nothing landed for 2.5 h (c-001 msg 575af304, n=1). So a land waiter's
# ticket is q-<seq>-land and goes ahead of every other waiting ticket; land
# tickets keep arrival order among themselves, the others stay FIFO behind
# them. A land waiter is the pre-push hook of a do_spl_push_master push to
# master: that worker sets SPL_GATE_SLOT_PRIO=land, and the mark counts only
# with its live push token (SPL_PUSH_MASTER_TOKEN = the worker's push.token),
# so a hand pre-gate that sets the variable still queues FIFO. A slot already
# held is never taken back. A tree on the box
# with the lib before it reads q-<seq>-land as an ordinary ticket.
#
# Priority 1 next (SPL-9481): on one box, 2026-12-24 (n=1 reading), a priority
# 1 rewrite was 4th of 9 waiters behind less urgent checks. So the order is
# land, priority 1, the rest, arrival order inside each. A priority 1 waiter's
# ticket is q-<seq>-p1. The priority is the first "Priority:" line of the
# brief the spawn recorded for the lane this lib's worktree is named for
# (_gs_is_p1), never a variable; no lane tree, no brief or no such line =
# ordinary. The land reserve below counts it as any non-land waiter. A tree
# with the lib before it reads q-<seq>-p1 as an ordinary ticket.
#
# Ageing (SPL-9481): so that priority 1 work never starves the rest, an
# ordinary waiter that has waited A seconds (_gs_age_sec, default 1800; 0 =
# off) renames its own ticket to q-<seq>-p1: it keeps its arrival number, so
# it goes ahead of every priority 1 ticket that joined after it. The class is
# in the ticket's name only, so all waiters read one order: two that worked
# out an age each on their own could each wait for the other.
#
# Past land turns (SPL-8277): land turns arrive back to back, so a check got no
# freed slot inside its wait cap: on one box, 2026-12-16 (n=10), checks of 4
# lanes failed SLOT-BUSY after 3600 s. So a non-land waiter past a second cut
# (gate_slot_land_age_sec, default 1800; 0 = off) renames its ticket to
# q-<seq>-aged-p1: it goes ahead of every land turn that joined after it and
# of every other non-land ticket. The reserve still holds against it, and
# while it does, a land waiter does not count it ahead. A tree with the lib
# before it reads the ticket as a priority 1 one.
#
# Land slot reserve (SPL-8230): land-first orders the WAITING line only, and
# a slot already held is never taken back, so N held review checks still
# blocked every land: on one box all 3 slots were held by review runs, each a
# full suite, and 56 lanes with PASS and GO sat behind them (owner HUM-10, t1
# feb11733, msg db0598f2). So a non-land waiter takes a slot only while, after
# it, non-land holders are at most N - R (R = gate_slot_land_reserve, default
# 1): R slots stay free or held by a land turn. A land waiter takes any free
# slot. N <= R (a 1-slot box) keeps the old behaviour, or reviews could never
# run there. The non-land head of the line then waits like any busy wait.
#
# The reserve is lent (SPL-9526): on one box, 2026-12-25 12:00Z..19:30Z
# (pre-push.log + review-ready logs, n=11 non-land waits), the waiters stood
# about 2.2 h in all, up to 47 min each, with 1 of 2 slots kept and empty,
# while 21 land runs came to the box. So while no landing on this box is
# released (_gs_land_released: no live push worker), a non-land waiter may
# take ONE kept place: non-land holders up to N - R + 1. A landing released
# after the loan waits for that run, as for any held slot. With a live push
# worker, or when that cannot be read, the reserve holds as before.
#
# Re-entrant: a holder exports SPL_GATE_SLOT_HELD, and a run started under it
# (the orc part runs orc's run-all-tests.sh) takes no second slot.
# Off: SPL_GATE_SLOTS=0, or CI (GITHUB_ACTIONS=true), or no flock / no slot
# dir (a WARN): a gate is never blocked by its own throttle. A run that waited
# SPL_GATE_SLOT_WAIT_MAX seconds goes ahead without a slot, with a WARN, and
# exports SPL_GATE_SLOT_HELD=capped so the suite it starts does not queue
# again inside the part's own timeout (SPL-7338); its release unsets it.
# That unslotted run broke the cap (SPL-7428): on one box, 2026-12-07..12-10
# (n=1154 heavy parts), 3 or more heavy parts ran at once in 4.1 h, and 95%
# of that time (473 of 496 30-s samples) held a part that had waited the
# 3600 s and gone on without a slot. So a caller may set
# SPL_GATE_SLOT_ON_MAX=refuse: at the cap it takes no slot, runs nothing,
# drops its ticket and returns 3 (do_check_pre_push does, its parts FAIL as
# SLOT-BUSY). The default stays run, for a direct run-all-tests.sh.
#
# A land turn is never refused while it moves up (SPL-8110): on one box,
# 2026-12-15 (n=1 reading of the slot dir), 2 slots and 13 tickets, 11 of
# them land turns; one was refused at place 3 of 14 after the 3600 s and its
# lane's next push joined at the back, another was refused 3 times. So a land
# waiter's SPL_GATE_SLOT_WAIT_MAX counts from its last step up the line (a
# ticket ahead of it took a slot or was dropped), not from its arrival: it
# keeps its place while the line moves, and is still refused when nothing
# moves for the cap (a stuck holder). Every other waiter counts from arrival.
#
# A test never queues in the box's real slots (SPL-7635): measured before it
# (c-001, 2026-12-09, n=1), a run of check-pre-push-scope.tst.sh took 79 min,
# its stub part waiting in the real queue behind a land gate; 9 iac test files
# reach the slot code through do_check_pre_push and none set SPL_GATE_SLOTS.
# So when the slot dir is the box's real one (SPL_GATE_SLOT_DIR unset or equal
# to SPL_GATE_SLOT_REAL_DIR) and this process or an ancestor is a test script
# (*.tst.sh, test-*.sh, _gs_in_test), the run goes on without a slot. A test
# that points SPL_GATE_SLOT_DIR at its own dir still queues there. Guard:
# tests/gate-slot-test-sandbox.tst.sh.
#
# The lane map shows the wait (SPL-8958): on one box, 2026-12-22 04:15Z (n=1,
# csi-spl-doc/specs/206-delivery-throughput), 4 lanes whose review-ready gate
# had queued 7..52 min for a slot or the orc-features lock read build on the
# fleet lane map. So a waiter that takes a ticket starts a keeper
# (_gs_phase wait, _gs_phase_keep): a process in its own session that writes
# the lane's phase wait-gate with orc's do_spl_lane_phase and saves the phase
# it replaced. When the gate starts (a slot, the lock, the cap or a refusal:
# _gs_phase back), or its process is gone (TERM, KILL), the keeper puts the
# saved phase back, only while the row still reads wait-gate. Two gates of
# one lane on a box share one wait: the first writes it, the last one out
# puts it back (phase-<agent>.d in the slot dir). The gate never waits for a
# write: each is bounded by SPL_GATE_SLOT_PHASE_TIMEOUT (default 20 s) inside
# the keeper, and a hub that does not answer, an old spool binary or a phase
# the hub refuses only leave the phase unwritten. The agent is
# SPL_GATE_SLOT_AGENT (do_spl_push_master's worker: it unsets AGENT_ID for
# the hook), else SPOOL_AGENT_ID, else AGENT_ID. Off: SPL_GATE_SLOT_PHASE=0,
# no agent id, or a test (_gs_in_test) without its own writer
# (SPL_GATE_SLOT_PHASE_CMD): a test never writes a real lane.
#
# Callers: gate_slot_acquire <label>; ...; gate_slot_release. After the take
# GATE_SLOT_WAITED holds the seconds spent waiting.

# The slot count, first usable one wins (SPL-7913: two full suites plus other
# heavy work crowded one box, load5 24.31 on 25 CPUs, and an SPL_GATE_SLOTS set
# by hand is lost through sudo, so a box's own count is read from a file too):
#   1. SPL_GATE_SLOTS, for one run; 0 = off
#   2. SPOOL_BOX_GATE_SLOTS in the box's box.env: the per-box place, a box id is
#      estate data this public repo may not name (as SPOOL_BOX_CPU_HIGH_PCT)
#   3. cnf env.prepush.gate_slots_by_box.<box>, <box> = spl_box_name
#   4. computed from the box's CPUs and RAM when cnf env.prepush.gate_slots_auto
#      is true (SPL-8236, _gs_auto)
#   5. cnf env.prepush.gate_slots, 6. 2
# A set value that does not fit is refused with a WARN on stderr and the next
# one is read: 1 needs a whole number (0 included), 2 and 3 a whole number 1..99.
gate_slot_count() {
  local n="${SPL_GATE_SLOTS:-}" cnf here box
  if [[ -n "$n" ]]; then
    [[ "$n" =~ ^[0-9]+$ ]] && { echo "$n"; return 0; }
    _gs_bad SPL_GATE_SLOTS "$n"
  fi
  n="$(_gs_box_env_row)"
  _gs_own_ok "box.env SPOOL_BOX_GATE_SLOTS" "$n" && { echo "$n"; return 0; }
  here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"
  cnf="${SPL_GATE_SLOT_CNF:-$here/csi-spl-cnf/csi-spl/all.env.yaml}"
  box="$(_gs_box "$here")"
  n="$(_gs_cnf_row "$cnf" "$box")"
  _gs_own_ok "cnf gate_slots_by_box.$box" "$n" && { echo "$n"; return 0; }
  n="$(_gs_auto "$cnf")"
  [[ -n "$n" ]] && { echo "$n"; return 0; }
  n="$(awk '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); next }
    p && /^    gate_slots:[ ]*[0-9]+[ ]*(#.*)?$/ { print $2; exit }
  ' "$cnf" 2>/dev/null)"
  [[ "$n" =~ ^[0-9]+$ ]] || n=2
  echo "$n"
}

# _gs_phase <wait|back> <dir>: the lane's phase while its gate waits (the
# header's SPL-8958 paragraph); rc 0 at once. wait starts the keeper and
# keeps its end file in the caller's _GS_PHASE_END; back creates that file.
_gs_phase() {
  local agent="${SPL_GATE_SLOT_AGENT:-${SPOOL_AGENT_ID:-${AGENT_ID:-}}}" cmd="${SPL_GATE_SLOT_PHASE_CMD:-}" me="$BASHPID" here d
  if [[ "$1" == back ]]; then
    [[ -z "${_GS_PHASE_END:-}" ]] || : >"$_GS_PHASE_END" 2>/dev/null
    _GS_PHASE_END=""; return 0
  fi
  [[ "${SPL_GATE_SLOT_PHASE:-1}" == 0 ]] && return 0
  [[ "$agent" =~ ^[a-z]-[0-9]{3,}$ ]] || return 0
  here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || return 0
  if [[ -z "$cmd" ]]; then
    _gs_in_test && return 0
    [[ -x "$here/../../../../csi-spl-orc/run" ]] || return 0
    cmd="$here/../../../../csi-spl-orc/run -a do_spl_lane_phase"
  fi
  command -v setsid >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1 || return 0
  d="$2/phase-$agent.d"
  [[ -d "$d" ]] || mkdir -m 0777 "$d" 2>/dev/null || [[ -d "$d" ]] || return 0
  rm -f "$d/$me.end"
  setsid -f bash -c '. "$1"; shift; _gs_phase_keep "$@"' _ "$here/gate-slot.func.sh" "$d" "$agent" "$me" "$(_gs_starttime "$me")" "$cmd" \
    </dev/null >/dev/null 2>&1 || return 0
  _GS_PHASE_END="$d/$me.end"
  echo "gate-slot: lane $agent reads wait-gate while it waits (keeper in the background)"
}

# _gs_phase_keep <lane dir> <agent> <gate pid> <its start time> <writer>: the
# keeper. It closes every fd it inherited (a slot's lock dies with its
# holder), joins the lane's waiters under <lane dir>/.lock (the first one
# writes wait-gate, saved phase in prev), waits for <pid>.end or the gate's
# end, and the last waiter out puts prev back with LANE_PHASE_IF=wait-gate.
_gs_phase_keep() {
  local d="$1" agent="$2" pid="$3" st="$4" cmd="$5" fd l prev
  for fd in /proc/"$BASHPID"/fd/*; do fd="${fd##*/}"; (( fd > 2 )) && exec {fd}>&-; done 2>/dev/null
  umask 0
  exec {l}>>"$d/.lock" || return 0
  flock "$l"
  if [[ ! -e "$d/$pid.end" ]]; then
    (( $(_gs_phase_members "$d") > 0 )) || { rm -f "$d/prev"; _gs_phase_write "$cmd" "$agent" wait-gate "" "$d/prev"; }
    echo "$st" >"$d/$pid.m"
  fi
  flock -u "$l"
  while [[ ! -e "$d/$pid.end" && "$(_gs_starttime "$pid")" == "$st" ]]; do sleep "${SPL_GATE_SLOT_POLL:-3}"; done
  flock "$l"
  rm -f "$d/$pid.m" "$d/$pid.end"
  (( $(_gs_phase_members "$d") > 0 )) && return 0
  prev="$(head -1 "$d/prev" 2>/dev/null)"; rm -f "$d/prev"
  [[ "$prev" =~ ^[a-z-]+$ && "$prev" != wait-gate ]] && _gs_phase_write "$cmd" "$agent" "$prev" wait-gate ""
  return 0
}

# <lane dir> -> the count of its live waiters; a waiter whose gate is gone is dropped
_gs_phase_members() {
  local m n=0
  for m in "$1"/*.m; do
    [[ -e "$m" ]] || continue
    m="${m##*/}"; m="${m%.m}"
    if [[ "$(_gs_starttime "$m")" == "$(head -1 "$1/$m.m" 2>/dev/null)" ]]; then n=$((n + 1)); else rm -f "$1/$m.m"; fi
  done
  echo "$n"
}

# <writer> <agent> <phase> <if phase> <save file>: one bounded write, never fails
_gs_phase_write() {
  local t="${SPL_GATE_SLOT_PHASE_TIMEOUT:-20}"
  # shellcheck disable=SC2086 # the writer is a command line: its words are meant
  LANE_AGENT="$2" LANE_PHASE="$3" LANE_PHASE_IF="$4" LANE_PHASE_SAVE="$5" LANE_TIMEOUT="$t" LANE_HUB_BUDGET="$t" \
    timeout -k 2 "$t" $1 >/dev/null 2>&1 || true
}

_gs_bad() { echo "gate-slot: WARN $1 is '$2', not a whole number of slots -- ignored" >&2; }

# <cnf> <key> -> the value of env.prepush.<key> (a scalar row), comment and
# quotes stripped; empty when the file or the row is missing
_gs_cnf_key() {
  awk -v key="$2" '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); next }
    p && index($0, "    " key ":") == 1 {
      v = substr($0, length(key) + 6); sub(/(^|[ \t])#.*$/, "", v); gsub(/["\047 \t\r]/, "", v)
      print v; exit
    }
  ' "$1" 2>/dev/null
}

# The computed count (SPL-8236, owner HUM-10 t1 feb11733: "codify this and put
# it into some kind of setting"). On 2026-12-16 one box ran 6 land gates on 3
# slots and landed nothing in 1 h 40 min; one full orc check used 3.6..6 CPUs
# and up to 19 GB RSS (n=3, topic 483cbf59). So, when cnf gate_slots_auto is
# true: max(1, min(cpus / cpus_per_check, MemAvailable GB / ram_gb_per_check)),
# never above gate_slots_max. cpus = nproc (SPL_GATE_SLOT_NPROC wins), RAM =
# MemAvailable of /proc/meminfo (SPL_GATE_SLOT_MEMINFO wins). Read at each
# count, and a waiter counts at each poll (SPL-8648), so a box short of RAM
# gives fewer slots at once and a waiter never takes one the box no longer
# has. Empty (the next
# source is read) when off, or with a WARN when an input is missing or bad.
# <cnf>
_gs_auto() {
  local on cpc rpc max cpus kb c r n
  on="$(_gs_cnf_key "$1" gate_slots_auto)"
  [[ "$on" == true ]] || return 0
  cpc="$(_gs_cnf_key "$1" cpus_per_check)"; rpc="$(_gs_cnf_key "$1" ram_gb_per_check)"
  max="$(_gs_cnf_key "$1" gate_slots_max)"
  cpus="${SPL_GATE_SLOT_NPROC:-$(nproc 2>/dev/null)}"
  kb="$(awk '$1 == "MemAvailable:" { print $2; exit }' "${SPL_GATE_SLOT_MEMINFO:-/proc/meminfo}" 2>/dev/null)"
  for n in "cpus_per_check=$cpc" "ram_gb_per_check=$rpc" "nproc=$cpus" "MemAvailable=$kb"; do
    [[ "${n#*=}" =~ ^[1-9][0-9]*$ ]] && continue
    echo "gate-slot: WARN gate_slots_auto: ${n%%=*} is '${n#*=}', not a whole number above 0 -- the computed count is not applied" >&2
    return 0
  done
  c=$((cpus / cpc)); r=$((kb / (rpc * 1048576)))
  n=$(( c < r ? c : r )); (( n >= 1 )) || n=1
  [[ "$max" =~ ^[1-9][0-9]?$ ]] && (( n > max )) && n="$max"
  (( n > 99 )) && n=99
  echo "$n"
}
# <source> <value> -> rc 0 for 1..99; a WARN when it is set and is not
_gs_own_ok() {
  [[ "$2" =~ ^[1-9][0-9]?$ ]] && return 0
  [[ -z "$2" ]] || _gs_bad "$1" "$2"
  return 1
}

# SPOOL_BOX_GATE_SLOTS of the box config, the file spl_box_name reads; the live
# one is never read under SPOOL_TEST=1. The last line of the key wins.
_gs_box_env_row() {
  local f="${SPOOL_BOX_ENV:-}" k v n=""
  if [[ -z "$f" ]]; then
    [[ "${SPOOL_TEST:-}" == 1 ]] && return 0
    f="${SPOOL_LIVE_ROOT:-/var/spool-hub}/box.env"
  fi
  [[ -e "$f" ]] || return 0
  [[ -r "$f" ]] || { echo "gate-slot: WARN cannot read $f -- the box's own slot count is not applied" >&2; return 0; }
  while IFS='=' read -r k v || [[ -n "$k" ]]; do
    [[ "${k#export }" == SPOOL_BOX_GATE_SLOTS ]] || continue
    v="${v%$'\r'}"; v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; n="${v%\'}"
  done <"$f"
  printf '%s' "$n"
}

# <app root> -> this box's id, read in a subshell so the caller keeps its own
# functions; empty when the lib is not on the tree
_gs_box() { (. "$1/csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh" && spl_box_name) 2>/dev/null; }

# <cnf> <box> -> the box's value of env.prepush.gate_slots_by_box, block rows
# or one {a: 1, b: 2} line; empty when the file, the map or the row is missing
_gs_cnf_row() {
  [[ -n "$2" && -r "$1" ]] || return 0
  awk -v box="$2" '
    function row(s,  k, v) {
      sub(/(^|[ \t])#.*$/, "", s); gsub(/["\047 \t\r]/, "", s)
      k = s; sub(/:.*/, "", k); v = s; sub(/^[^:]*:/, "", v)
      if (k == box && v != "") { print v; exit }
    }
    /^[ \t]*(#.*)?$/ { next }
    /^[^ ]/ { e = ($0 ~ /^env:/); p = 0; m = 0; next }
    /^  [^ ]/ { p = (e && $0 ~ /^  prepush:/); m = 0; next }
    !p { next }
    /^    [^ ]/ {
      m = ($0 ~ /^    gate_slots_by_box:/)
      if (m && match($0, /[{][^}]*[}]/)) {
        c = split(substr($0, RSTART + 1, RLENGTH - 2), kv, ",")
        for (i = 1; i <= c; i++) row(kv[i])
        m = 0
      }
      next
    }
    m { row($0) }
  ' "$1" 2>/dev/null
}

_gs_starttime() {  # <pid> -> /proc stat field 22, empty when the pid is gone
  local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  s="${s##*) }"; awk '{ print $20 }' <<<"$s"
}

# <who-line> -> rc 0 when its holder still runs (same pid AND start time)
_gs_holder_live() {
  local pid st _
  read -r pid st _ <<<"$1"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "$(_gs_starttime "$pid")" == "$st" ]]
}

_gs_who_write() {  # <slot file> <line>: atomic, any user may replace it
  local tmp; tmp="$(mktemp "$1.who.XXXXXX" 2>/dev/null)" || return 1
  printf '%s\n' "$2" >"$tmp"; chmod 0666 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$1.who"
}

_gs_new_file() {  # <path>: an empty mode-0666 file, to be put there by rename
  local tmp; tmp="$(mktemp "$1.new.XXXXXX" 2>/dev/null)" || return 1
  chmod 0666 "$tmp" 2>/dev/null || true; echo "$tmp"
}

# <slot file> <fd>: record this shell as the holder; sets the caller's state
_gs_take() {
  # $BASHPID read here, not inside $(...): there it is the subshell's own pid
  local me="$BASHPID" who
  who="$me $(_gs_starttime "$me") ${USER:-$(id -un 2>/dev/null)} ${SPOOL_AGENT_ID:-${AGENT_ID:--}} $(date +%s) $_GS_LABEL"
  _gs_who_write "$1" "$who" || true
  GATE_SLOT_FD="$2" GATE_SLOT_FILE="$1"
  export SPL_GATE_SLOT_HELD="$1"
}

# <argv word>... -> rc 0 when that process runs a test script: argv[0]'s
# basename is *.tst.sh or test-*.sh, or argv[0] is a shell and its SCRIPT
# operand (the first word after the options) is. A shell's -c string and
# the positional args of any script are never read: a bash -c string that
# names a test, or a wrapper script given a test file as its argument, is
# not a test (R7 a-334, W1); the test such a string starts runs as its own
# child and is matched there.
_gs_argv_test() {
  local i=1 a
  case "${1##*/}" in *.tst.sh | test-*.sh) return 0 ;; esac
  case "${1##*/}" in sh | bash | dash | ksh | zsh | -sh | -bash | -dash | -ksh | -zsh) ;; *) return 1 ;; esac
  while (( ++i <= $# )); do
    a="${!i}"
    case "$a" in
      --) i=$((i + 1)); break ;;
      --rcfile | --init-file) i=$((i + 1)) ;;
      --*) ;;
      -c | -[!-]*c* | +[!+]*c*) return 1 ;;
      -o | +o | -[!-]*o | +[!+]*o | -O | +O | -[!-]*O | +[!+]*O) i=$((i + 1)) ;;
      [-+]*) ;;
      *) break ;;
    esac
  done
  (( i <= $# )) || return 1
  a="${!i}"
  case "${a##*/}" in *.tst.sh | test-*.sh) return 0 ;; esac
  return 1
}

# rc 0 when this shell or one of its ancestors runs a test script
# (_gs_argv_test on its /proc cmdline). Builtins only, /proc is
# world-readable; no /proc (not Linux) reads as no test.
_gs_in_test() {
  local p="$BASHPID" k v hops=0 argv=()
  while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 && hops++ < 64 )); do
    mapfile -d '' -t argv 2>/dev/null <"/proc/$p/cmdline" || return 1
    (( ${#argv[@]} )) && _gs_argv_test "${argv[@]}" && return 0
    k="" v=""
    while IFS=$' \t' read -r k v; do [[ "$k" == PPid: ]] && break; done 2>/dev/null <"/proc/$p/status"
    [[ "$k" == PPid: ]] || return 1
    p="$v"
  done
  return 1
}

# The land slot reserve R (see "Land slot reserve" above), first usable wins:
# SPL_GATE_SLOT_LAND_RESERVE, cnf env.prepush.gate_slot_land_reserve, 1.
# 0 = off (the old behaviour).
_gs_land_reserve() {
  local r="${SPL_GATE_SLOT_LAND_RESERVE:-}" here cnf
  if [[ -n "$r" ]]; then
    [[ "$r" =~ ^[0-9]+$ ]] && { echo "$r"; return 0; }
    echo "gate-slot: WARN SPL_GATE_SLOT_LAND_RESERVE is '$r', not a whole number -- ignored" >&2
  fi
  here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"
  cnf="${SPL_GATE_SLOT_CNF:-$here/csi-spl-cnf/csi-spl/all.env.yaml}"
  r="$(awk '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); next }
    p && /^    gate_slot_land_reserve:[ ]*[0-9]+[ ]*(#.*)?$/ { print $2; exit }
  ' "$cnf" 2>/dev/null)"
  [[ "$r" =~ ^[0-9]+$ ]] || r=1
  echo "$r"
}

# <dir> -> rc 0 when it is the box's real slot dir, by its literal path: there
# no variable of a lane may move its place in the line
_gs_real_dir() { [[ "${1%/}" == /var/tmp/csi-spl-gate-slots || "$1" -ef /var/tmp/csi-spl-gate-slots ]]; }

# <dir> -> the root of the lanes' records (<root>/<id>/lifetime/brief.md): the
# live spool root on the real slot dir, else only what a test names
_gs_lane_root() {
  if _gs_real_dir "$1"; then echo /var/spool-hub; else echo "${SPL_GATE_SLOT_LANE_ROOT:-}"; fi
}

# <dir> -> rc 0 when this lib's worktree is a lane's (its dir is the lane id)
# and the first "Priority:" line of that lane's brief says 1 or PRIO-01
_gs_is_p1() {
  local id root line rx='^Priority:[[:space:]]*(PRIO-0?)?1[.,;]?([[:space:]]|$)'
  id="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"; id="${id##*/}"
  [[ "$id" =~ ^[a-z]-[0-9]{3}$ ]] || return 1
  root="$(_gs_lane_root "$1")"
  [[ -n "$root" && -r "$root/$id/lifetime/brief.md" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == Priority:* ]] || continue
    [[ "$line" =~ $rx ]]; return
  done <"$root/$id/lifetime/brief.md"
  return 1
}

# <dir> [land] -> the age cut in seconds (see "Ageing" above; land: "Past land
# turns"), first usable wins: SPL_GATE_SLOT_AGE_SEC (never on the real slot
# dir), cnf env.prepush.gate_slot_age_sec, 1800. 0 = off. With land:
# SPL_GATE_SLOT_LAND_AGE_SEC and gate_slot_land_age_sec.
_gs_age_sec() {
  local a here v=SPL_GATE_SLOT_AGE_SEC k=gate_slot_age_sec
  [[ "${2:-}" == land ]] && v=SPL_GATE_SLOT_LAND_AGE_SEC k=gate_slot_land_age_sec
  a="${!v:-}"
  if [[ -n "$a" ]] && ! _gs_real_dir "$1"; then
    [[ "$a" =~ ^[0-9]{1,9}$ ]] && { echo "$((10#$a))"; return 0; }
    echo "gate-slot: WARN $v is '$a', not a whole number of seconds -- ignored" >&2
  fi
  here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"
  a="$(_gs_cnf_key "${SPL_GATE_SLOT_CNF:-$here/csi-spl-cnf/csi-spl/all.env.yaml}" "$k")"
  [[ "$a" =~ ^[0-9]{1,9}$ ]] || a=1800
  echo "$((10#$a))"
}

# <dir> -> the highest slot number with a .who on disk, 0 when none. A count
# that fell while a run held a slot leaves that slot above it (SPL-8648).
_gs_top() {
  local f i top=0
  for f in "$1"/slot-[0-9]*.who; do
    i="${f##*/slot-}"; i="${i%.who}"
    [[ "$i" =~ ^[0-9]+$ ]] && (( i > top )) && top="$i"
  done
  echo "$top"
}

# <dir> -> "<live> <live non-land>": the holders that still run, in every slot
# on disk, also one above the count, which still uses the box
_gs_live() {
  local i who live=0 nl=0 top
  top="$(_gs_top "$1")"
  for ((i = 1; i <= top; i++)); do
    who="$(cat "$1/slot-$i.who" 2>/dev/null)"
    _gs_holder_live "$who" || continue
    live=$((live + 1))
    [[ "$who" == *"[land turn]" ]] || nl=$((nl + 1))
  done
  echo "$live $nl"
}

# <dir> -> rc 0 when a landing on this box is released, or that cannot be read
# (see "The reserve is lent" above): a live push worker, i.e. a push-master
# lock (<lane root>/<id>/lifetime/push-master/lock, also one moved to
# .retired/ today or yesterday, UTC) that a process holds in /proc/locks. It
# never takes that lock: a start that found it taken would refuse its push.
# "Cannot be read" is also a folder on the way (.retired, a lane's own folder,
# its lifetime or push-master) this user cannot enter: the gate runs as more
# than one OS user. One that is not there, or goes away meanwhile, is skipped;
# so is an unreadable folder of the root that is not named for a lane.
_gs_land_released() {
  local root locks d p dev ino rx='^([a-z]-[0-9]{3}([.].*)?|lifetime|push-master)$'
  root="$(_gs_lane_root "$1")"
  [[ -n "$root" && -d "$root" && -r "$root" && -x "$root" ]] || return 0
  p="$root/.retired"
  [[ ! -d "$p" || ( -r "$p" && -x "$p" ) ]] || return 0
  locks="$(cat /proc/locks 2>/dev/null)" || return 0
  local -a ds=("$root"/* "$p"/*."$(date -u +%Y%m%d)"T*Z "$p"/*."$(date -u -d yesterday +%Y%m%d 2>/dev/null)"T*Z)
  for d in "${ds[@]}"; do
    for p in "$d" "$d/lifetime" "$d/lifetime/push-master"; do
      [[ -d "$p" ]] || continue 2
      [[ -x "$p" ]] && continue
      [[ "${p##*/}" =~ $rx && -d "$p" ]] && return 0
      continue 2
    done
    p+=/lock
    [[ -e "$p" ]] || continue
    if ! read -r dev ino < <(stat -L -c '%Hd:%Ld %i' "$p" 2>/dev/null) || [[ -z "$ino" ]]; then
      [[ -e "$p" ]] && return 0
      continue
    fi
    printf -v dev '%02x:%02x' "${dev%%:*}" "${dev##*:}"
    [[ "$locks" == *" $dev:$ino "* ]] && return 0
  done
  return 1
}

# <dir> <n> <land 0|1> -> rc 0 when a non-land waiter must leave the slot to
# the land turns: N > R and the live non-land holders are already N - R, and
# either the one place is already lent (more than N - R) or a landing is released
_gs_reserve_full() {
  (( $3 )) && return 1
  local r nl _
  r="$(_gs_land_reserve)"
  (( r > 0 && $2 > r )) || return 1
  read -r _ nl <<<"$(_gs_live "$1")"
  (( nl >= $2 - r )) || return 1
  (( nl > $2 - r )) || _gs_land_released "$1"
}

# <dir> <n> <land 0|1> -> the head of the wait line: all <n> slots busy, or
# how many are and that the free one is kept for land turns (SPL-8648)
_gs_busy() {
  local live _
  read -r live _ <<<"$(_gs_live "$1")"
  if (( live >= $2 )); then
    echo "all $2 gate slots of this box are busy"
  elif _gs_reserve_full "$1" "$2" "$3"; then
    echo "$live of $2 gate slots of this box are busy, $(_gs_land_reserve) kept for land turns"
  else
    echo "$live of $2 gate slots of this box are busy"
  fi
}

# One pass over the slots, under the guard. rc 0 when one is taken. Reads the
# caller's land (gate_slot_acquire's local, 0 when unset) for the reserve.
_gs_try() {  # <dir> <n>
  local i f fd tmp who live _
  # a live holder above the count still takes one of the <n> (SPL-8648)
  read -r live _ <<<"$(_gs_live "$1")"
  (( live < $2 )) || return 1
  _gs_reserve_full "$1" "$2" "${land:-0}" && return 1
  for ((i = 1; i <= $2; i++)); do
    f="$1/slot-$i"
    if [[ ! -e "$f" ]]; then tmp="$(_gs_new_file "$f")" && mv -n "$tmp" "$f"; rm -f "${tmp:-}"; fi
    exec {fd}<"$f" 2>/dev/null || continue
    if flock -n "$fd" && [[ "/dev/fd/$fd" -ef "$f" ]]; then _gs_take "$f" "$fd"; return 0; fi
    exec {fd}<&-
  done
  for ((i = 1; i <= $2; i++)); do
    f="$1/slot-$i"; who="$(cat "$f.who" 2>/dev/null)"
    _gs_holder_live "$who" && continue
    tmp="$(_gs_new_file "$f")" || continue
    exec {fd}<"$tmp" 2>/dev/null || { rm -f "$tmp"; continue; }
    flock -n "$fd" || { exec {fd}<&-; rm -f "$tmp"; continue; }
    mv -f "$tmp" "$f"
    echo "gate-slot: reclaimed slot $i from a dead or released holder (${who:-no record}): a process it started still held the lock"
    _gs_take "$f" "$fd"; return 0
  done
  return 1
}

# rc 0 when this waiter is the land turn (see "Land turn first" above)
_gs_is_land() {
  [[ "${SPL_GATE_SLOT_PRIO:-}" == land ]] || return 1
  local tok="${SPL_PUSH_MASTER_TOKEN:-}" st="${SPL_PUSH_MASTER_STATE:-}"
  [[ -n "$tok" && -n "$st" && "$(cat "$st/push.token" 2>/dev/null)" == "$tok" ]]
}

_gs_holders() {  # <dir> <n> -> one "slot <i>: <agent> ... held <s>s" line each, above <n> too
  local i pid st user agent since label now top; now="$(date +%s)"
  top="$(_gs_top "$1")"; (( top > $2 )) || top="$2"
  for ((i = 1; i <= top; i++)); do
    read -r pid st user agent since label <"$1/slot-$i.who" 2>/dev/null || continue
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || continue
    echo "  slot $i: $agent ($user) pid $pid, ${label:-?}, held $((now - since))s"
  done
}

# The waiting line, under the guard. Each ticket q-<seq> holds the who-line
# of its waiter; seq comes from .seq, so the names sort in arrival order.
# A land waiter's ticket is q-<seq>-land, a priority 1 waiter's q-<seq>-p1.
_gs_q_join() {  # <dir> <waiter pid> <land 0|1> [<p1 0|1>] -> the ticket path on stdout
  local seq tmp tk me="$2" sfx=""
  (( ${4:-0} )) && sfx=-p1
  (( ${3:-0} )) && sfx=-land
  seq="$(cat "$1/.seq" 2>/dev/null)"; [[ "$seq" =~ ^[0-9]+$ ]] || seq=0
  seq=$((seq + 1))
  tmp="$(_gs_new_file "$1/.seq")" || return 1
  echo "$seq" >"$tmp"; mv -f "$tmp" "$1/.seq"
  tmp="$(_gs_new_file "$1/q")" || return 1
  echo "$me $(_gs_starttime "$me") ${SPOOL_AGENT_ID:-${AGENT_ID:--}} $_GS_LABEL" >"$tmp"
  tk="$1/q-$(printf '%012d' "$seq")$sfx"
  mv -f "$tmp" "$tk" && echo "$tk"
}
# <dir> <my ticket or ""> <land 0|1> [<p1 0|1>] [<n>] -> "<ahead> <total>": the
# live tickets served before mine (every one of a higher class, and the older
# ones of my own; land 2, priority 1 1, the rest 0) and all live ones; drops
# the dead ones (their waiter is gone). An aged ticket (3) and a land one go
# by arrival, but no land waiter waits for an aged ticket the reserve keeps out
_gs_q_place() {
  local f ahead=0 total=0 mine=0 me=0 c kept=""
  (( ${4:-0} )) && me=1
  [[ "$2" == *-aged-p1 ]] && me=3
  (( ${3:-0} )) && me=2
  for f in "$1"/q-[0-9]*; do
    [[ -e "$f" ]] || continue
    if [[ "$f" != "$2" ]] && ! _gs_holder_live "$(cat "$f" 2>/dev/null)"; then rm -f "$f"; continue; fi
    total=$((total + 1))
    if [[ "$f" == "$2" ]]; then mine=1; continue; fi
    case "$f" in *-land) c=2 ;; *-aged-p1) c=3 ;; *-p1) c=1 ;; *) c=0 ;; esac
    if (( me == 2 && c == 3 && !mine )); then
      [[ -n "$kept" ]] || { kept=0; _gs_reserve_full "$1" "${5:-0}" 0 && kept=1; }
      (( kept )) && continue
    fi
    (( me >= 2 && c >= 2 )) && c="$me"
    if (( c > me || (c == me && !mine) )); then ahead=$((ahead + 1)); fi
  done
  echo "$ahead $total"
}

# Under the guard: an ordinary waiter past the age cut raises its own ticket
# (see "Ageing" above), any non-land one past the land age cut too ("Past land
# turns"). Reads the caller's land, age, lage and moved (its arrival: only a
# land waiter's moves on), reads and sets its tk and p1.
_gs_q_age() {
  local waited=$(( ${EPOCHREALTIME//[!0-9]/} - moved )) to="${tk%-p1}-aged-p1"
  (( land )) || [[ -z "$tk" || "$tk" == *-aged-p1 ]] && return 0
  if (( lage > 0 && waited >= lage * 1000000 )); then
    mv -f "$tk" "$to" 2>/dev/null && tk="$to" p1=1
    return 0
  fi
  (( p1 || age == 0 || waited < age * 1000000 )) && return 0
  mv -f "$tk" "$tk-p1" 2>/dev/null && tk="$tk-p1" p1=1
  return 0
}

# One poll under the guard: rc 0 when this waiter took a slot. Only the head
# of the line (no live ticket ahead) tries; a newcomer with nobody waiting
# tries before it takes a ticket, so a free box costs no ticket.
_gs_poll() {  # <dir> <n>; reads the caller's land, reads and sets its tk, p1, place
  _gs_q_age
  place="$(_gs_q_place "$1" "$tk" "$land" "$p1" "$2")"
  if [[ "${place%% *}" == 0 ]] && _gs_try "$1" "$2"; then
    [[ -n "$tk" ]] && rm -f "$tk"; return 0
  fi
  if [[ -z "$tk" ]]; then
    # $BASHPID read out here: inside $(...), even as an argument, it is the
    # subshell's, which is gone at once
    local me="$BASHPID"
    tk="$(_gs_q_join "$1" "$me" "$land" "$p1")" || tk=""
    place="$(_gs_q_place "$1" "$tk" "$land" "$p1" "$2")"
  fi
  return 1
}

gate_slot_acquire() {  # <label>
  GATE_SLOT_FD="" GATE_SLOT_FILE="" GATE_SLOT_WAITED=0
  local _GS_LABEL="${1:-gate}" n dir real g t t0="$SECONDS" said=-1 max tk="" place="0 0" land=0
  local moved="${EPOCHREALTIME//[!0-9]/}" now best=-1 c line last="" p1=0 age lage mark="" phased="" _GS_PHASE_END=""
  # a short pre-push part skipped its slot (SPL-7705): its own suite takes
  # none, and the marker ends here, so a run that suite starts queues again
  [[ "${SPL_GATE_SLOT_HELD:-}" == skip ]] && { unset SPL_GATE_SLOT_HELD; return 0; }
  [[ -n "${SPL_GATE_SLOT_HELD:-}" ]] && return 0
  [[ "${GITHUB_ACTIONS:-}" == true ]] && return 0
  n="$(gate_slot_count)"; [[ "$n" -gt 0 ]] || return 0
  command -v flock >/dev/null 2>&1 || { echo "gate-slot: WARN no flock -- running without a slot"; return 0; }
  real="${SPL_GATE_SLOT_REAL_DIR:-/var/tmp/csi-spl-gate-slots}"
  dir="${SPL_GATE_SLOT_DIR:-$real}"
  [[ "${dir%/}" == "${real%/}" || "$dir" -ef "$real" ]] && _gs_in_test && return 0
  [[ -d "$dir" ]] || { mkdir -p "${dir%/*}" 2>/dev/null; mkdir -m 0777 "$dir" 2>/dev/null; } || true
  if [[ ! -e "$dir/.guard" ]]; then t="$(_gs_new_file "$dir/.guard")" && mv -n "$t" "$dir/.guard"; rm -f "${t:-}"; fi
  exec {g}<"$dir/.guard" 2>/dev/null || { echo "gate-slot: WARN cannot open $dir/.guard -- running without a slot"; return 0; }
  max="${SPL_GATE_SLOT_WAIT_MAX:-3600}"
  if _gs_is_land; then land=1 _GS_LABEL+=" [land turn]"
  elif _gs_is_p1 "$dir"; then p1=1 mark=" [priority 1]"; fi
  age="$(_gs_age_sec "$dir")" lage="$(_gs_age_sec "$dir" land)"
  while :; do
    # the count of this poll, not of the arrival (SPL-8648)
    c="$(gate_slot_count 2>/dev/null)"; [[ "$c" =~ ^[1-9][0-9]*$ ]] && n="$c"
    flock "$g"
    if _gs_poll "$dir" "$n"; then exec {g}<&-; break; fi
    # a land waiter's cap counts from its last step up the line (SPL-8110),
    # on the microsecond clock (EPOCHREALTIME, SPL-8853): on whole $SECONDS
    # the cap fired as soon as the clock crossed its Nth second boundary,
    # up to ~1 s early (the SPL-8743 pattern of _ppf_lock_take)
    now="${EPOCHREALTIME//[!0-9]/}"
    if (( land )) && (( best < 0 || ${place%% *} < best )); then best="${place%% *}" moved="$now"; fi
    if (( now - moved >= max * 1000000 )); then
      [[ -n "$tk" ]] && rm -f "$tk"
      exec {g}<&-
      GATE_SLOT_WAITED=$((SECONDS - t0))
      _gs_phase back "$dir"
      if [[ "${SPL_GATE_SLOT_ON_MAX:-run}" == refuse ]]; then
        echo "gate-slot: REFUSED $_GS_LABEL waited ${GATE_SLOT_WAITED}s ($(( (now - moved) / 1000000 ))s without moving up) for one of $n gate slots (SPL_GATE_SLOT_WAIT_MAX) -- not run; re-run it when a slot is free. Holders:"
        _gs_holders "$dir" "$n"
        return 3
      fi
      echo "gate-slot: WARN waited $((SECONDS - t0))s for one of $n gate slots (SPL_GATE_SLOT_WAIT_MAX) -- running without a slot"
      GATE_SLOT_WAITED=$((SECONDS - t0)) _GS_CAPPED=1
      export SPL_GATE_SLOT_HELD=capped
      return 0
    fi
    flock -u "$g"
    [[ -n "$tk" && -z "$phased" ]] && { _gs_phase wait "$dir"; phased=1; }
    line="$(_gs_busy "$dir" "$n" "$land")"
    if (( said < 0 || SECONDS - said >= 60 )) || [[ "$line" != "$last" ]]; then
      echo "gate-slot: $line -- $_GS_LABEL$mark waits ($((SECONDS - t0))s so far, place $((${place%% *} + 1)) of ${place##* } in line):"
      _gs_holders "$dir" "$n"; said="$SECONDS" last="$line"
    fi
    sleep "${SPL_GATE_SLOT_POLL:-3}"
  done
  GATE_SLOT_WAITED=$((SECONDS - t0))
  _gs_phase back "$dir"
  (( GATE_SLOT_WAITED > 0 )) && echo "gate-slot: $_GS_LABEL got ${GATE_SLOT_FILE##*/} after ${GATE_SLOT_WAITED}s"
  return 0
}

# Frees the slot this shell holds (a no-op when it holds none): marks the
# .who released first, so a child still holding the fd cannot pin the slot.
gate_slot_release() {
  if [[ -z "${GATE_SLOT_FD:-}" ]]; then
    # a capped run held no slot; drop its marker so the next part queues
    [[ -n "${_GS_CAPPED:-}" ]] && { unset SPL_GATE_SLOT_HELD; _GS_CAPPED=""; }
    return 0
  fi
  local g
  if exec {g}<"${GATE_SLOT_FILE%/*}/.guard" 2>/dev/null; then
    flock "$g"
    _gs_who_write "$GATE_SLOT_FILE" "0 0 released" || true
    exec {g}<&-
  fi
  exec {GATE_SLOT_FD}<&-
  GATE_SLOT_FD="" GATE_SLOT_FILE=""
  unset SPL_GATE_SLOT_HELD
  return 0
}

# <slot file> <label>: the held slot's .who names <label> from now on, with
# its holder, its since and its land mark kept. A gate run that holds one slot
# across its parts (SPL-9019) names the part it runs, so a waiter's holder
# line reads that part, not the run's first one.
gate_slot_relabel() {
  local pid st user agent since old g
  read -r pid st user agent since old <"$1.who" 2>/dev/null || return 0
  [[ "$pid" == "$BASHPID" ]] || return 0
  [[ "$old" == *"[land turn]" && "$2" != *"[land turn]" ]] && set -- "$1" "$2 [land turn]"
  exec {g}<"${1%/*}/.guard" 2>/dev/null || return 0
  flock "$g"
  _gs_who_write "$1" "$pid $st $user $agent $since $2" || true
  exec {g}<&-
  return 0
}
