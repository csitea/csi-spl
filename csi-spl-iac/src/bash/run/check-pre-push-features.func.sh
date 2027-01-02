#!/bin/bash
#------------------------------------------------------------------------------
# @description The pre-push part `orc-features` (spec 133 F1, CI-refactor round
# @description 3): the csi-spl-orc feature tests (features/*/tests/test-*.sh,
# @description wf 10 job orc-features) of the features a push touches. Before
# @description it no local gate ran them: a change under features/ made the orc
# @description map fall back to `full`, which the fast tier leaves to CI, so a
# @description feature red was first seen on trunk (22 red job rows in 125 red
# @description wf 10 runs, 2026-10-08T23:51Z..10-12T08:29Z).
# @description THE MAP (change -> feature), read from the tree:
# @description   a file under features/<f>/            <f> (when it has tests/),
# @description                                          a .md too (test input:
# @description                                          assets, templates), but
# @description                                          <f>/README.md, <f>/doc/**
# @description   a file directly under features/        every feature (the runner,
# @description                                          ci-skip.txt, ci-serial.txt)
# @description   any other csi-spl-orc file (not .md)   the features whose
# @description                                          tests/test-*.sh name its
# @description                                          basename or its stem
# @description                                          (5+ characters)
# @description The FULL tier runs every feature. The run is wf 10's own:
# @description features/run-ci-tests.sh <features>, with a short TMPDIR (tmux
# @description sockets) and the caller's lane-only env dropped, under
# @description PRE_PUSH_FEATURES_TIMEOUT. Measured 2026-10-12 on the first box
# @description (16 cpus, load 15.7, n=1): spawn-agents, 80 files, 85 s.
# @param PRE_PUSH_FEATURES (optional) - 0 = never select the part, default 1
# @description A part that runs out of time names every file still running
# @description (FAILED: <feature>/<file> (still running at the timeout)).
# @param PRE_PUSH_FEATURES_TIMEOUT (optional) - seconds for the part, default cnf row orc_features_<tier>
# @description One orc-features run per box at a time (SPL-8572): the part
# @description waits for the box's orc-features lock (gate-slot dir) and runs
# @description its tests under nice -n 19 and ionice -c3.
# @param PRE_PUSH_FEATURES_LOCK (optional) - 0 = no box lock, default 1
# @param PRE_PUSH_FEATURES_LOCK_WAIT_MAX (optional) - seconds to wait for the lock, default SPL_GATE_SLOT_WAIT_MAX, else 3600; past it the part FAILs as SLOT-BUSY
# @example FEATURES_CHANGED="csi-spl-orc/src/bash/run/spl-lane-map.func.sh" ./run -a do_check_pre_push_features
# @example FEATURES_RANGE=origin/master..HEAD ./run -a do_check_pre_push_features
#------------------------------------------------------------------------------

# do_check_pre_push_features - print the features a change selects, one per
# line. The change: FEATURES_CHANGED (paths, space or newline separated) or
# the files of FEATURES_RANGE (a git range), in PRE_PUSH_TREE (default the
# checkout). Exit 0 also when a path selects nothing; non-zero only on a
# real failure (an undiffable FEATURES_RANGE, a feature test grep cannot read).
do_check_pre_push_features() {
  local tree="${PRE_PUSH_TREE:-$(git rev-parse --show-toplevel 2>/dev/null)}" changed
  if [[ -n "${FEATURES_RANGE:-}" ]]; then
    changed="$(git -C "$tree" diff --name-only "$FEATURES_RANGE" 2>/dev/null)" \
      || { do_log "FATAL orc-features: cannot diff $FEATURES_RANGE"; return 1; }
  else
    changed="$(tr ' ' '\n' <<<"${FEATURES_CHANGED:-}")"
  fi
  _ppf_select "$tree" "$changed"
}

# _ppf_all <tree> - every feature with a tests/ dir.
_ppf_all() {
  local d
  for d in "$1"/csi-spl-orc/src/bash/features/*/tests; do
    [[ -d "$d" ]] && basename "$(dirname "$d")"
  done
}

# _ppf_select <tree> <changed-list> - the features (see do_check_pre_push_features).
# A path no test names is no error, also the LAST one (under pipefail a bare
# grep made the action exit 1, SPL-5651); a test grep cannot read (grep rc 2)
# is: the selection may miss a feature, so it says so and returns 1, with
# or without pipefail (grep's and the group's rc, read from PIPESTATUS).
_ppf_select() {
  local tree="$1" feat="$1/csi-spl-orc/src/bash/features" f rel b stem bad=0
  [[ -d "$feat" ]] || return 0
  local -a tests=("$feat"/*/tests/test-*.sh)
  [[ -e "${tests[0]}" ]] || tests=()
  { while IFS= read -r f; do
    [[ "$f" == csi-spl-orc/* ]] || continue
    rel="${f#csi-spl-orc/src/bash/features/}"
    if [[ "$f" == *.md ]]; then _ppf_md_input "$feat" "$f" "$rel"; continue; fi
    if [[ "$rel" != "$f" && "$rel" != */* ]]; then _ppf_all "$tree"; continue; fi
    [[ "$rel" != "$f" && -d "$feat/${rel%%/*}/tests" ]] && echo "${rel%%/*}"
    (( ${#tests[@]} )) || continue
    b="${f##*/}"; stem="${b%.func.sh}"; stem="${stem%.inc.sh}"; stem="${stem%.sh}"
    local -a pats=(-e "$b"); (( ${#stem} >= 5 )) && pats+=(-e "$stem")
    grep -lwF "${pats[@]}" "${tests[@]}" 2>/dev/null | sed 's|.*/features/\([^/]*\)/tests/.*|\1|'
    (( PIPESTATUS[0] < 2 )) || { echo "ERROR orc-features: cannot read every feature test for $f" >&2; bad=1; }
  done <<<"$2"; (( bad == 0 )); } | sort -u
  return "${PIPESTATUS[0]}"
}

# _ppf_md_input <features-dir> <path> <rel> - a .md under features/<f>/ is
# test input of <f> (assets/claude/claude-md/*.md is rendered into a pinned
# fixture by spool-install's test-claude-config.sh; a *.tpl.md brief, a
# prompt): it selects <f>, like any file there. Only the feature's own docs
# select nothing: <f>/README.md and <f>/doc/**. Before (SPL-8650) every .md
# selected nothing, so 0dabc0563 changed a claude-md asset without its
# fixture, the gate ran only spawn-agents and master was red 4.5 h.
# A .md outside features/<f>/ still selects nothing.
_ppf_md_input() {
  local feat="$1" f="$2" rel="$3" in
  [[ "$rel" != "$f" && "$rel" == */* ]] || return 0
  in="${rel#*/}"
  [[ "$in" == README.md || "$in" == doc/* ]] && return 0
  [[ -d "$feat/${rel%%/*}/tests" ]] && echo "${rel%%/*}"
  return 0
}

# _ppf_parts <changed-list> <tree> - do_check_pre_push's `parts` gets
# orc-features when the change maps to a feature (every feature on the FULL
# tier); _PPF_FEATS holds them for the part and its trunk re-check. A feature
# test the selection cannot read fails closed: the part runs every feature
# (the full tier's set), so no test is skipped and the unreadable one goes
# red in the run (SPL-5669; before, the plan dropped _ppf_select's rc 1).
_ppf_parts() {
  parts="${parts/ orc-features/}"
  [[ "${PRE_PUSH_FEATURES:-1}" == 0 ]] && return 0
  if [[ "${_PP_TIER:-fast}" == full ]]; then _PPF_FEATS="$(_ppf_all "$2")"
  elif ! _PPF_FEATS="$(_ppf_select "$2" "$1")"; then
    echo "ERROR orc-features: a feature test is unreadable, the part runs every feature" >&2
    _PPF_FEATS="$(_ppf_all "$2")"
  fi
  [[ -n "$_PPF_FEATS" ]] && parts+=" orc-features"
  return 0
}

# _pp_test_env_drop - add `-u <var>` to the caller's envv (bash scoping) for
# every lane-only var of the gate's caller, so no test the gate runs (the orc
# part, orc-features) reads it (SPL-8504; CI has none of them). Before, only
# SPOOL_* was dropped, and REVIEW_READY_* / PRE_PUSH_* reached every test:
#   SPOOL_*            the agent's spool (an inherited SPOOL_BOX_TAG reddened
#                      orch-rotate)
#   REVIEW_READY_*     do_spl_review_ready (spl-review-ready.func.sh); read by
#                      test-spawn-remote.sh, spl-review-ready.tst.sh,
#                      spl-review-standing.tst.sh, spl-lane-phase.tst.sh
#   PRE_PUSH_*         the gate's own switches, already read by this shell
#                      (_PP_TIER, the parts, the budgets); a test that runs a
#                      gate (test-pre-push-hook.sh, spl-push-master-pregate.tst.sh)
#                      took the caller's PRE_PUSH_CACHE / _PASS / _TIER / _REF
#   PUSH_*             do_spl_push_master (PUSH_BRANCH, PUSH_CMD, PUSH_STATE_DIR);
#                      read by spl-push-master*.tst.sh, spl-land-slot.tst.sh
#   SPL_PUSH_MASTER_*  the push worker's land token and state dir, and
#   SPL_GATE_SLOT_PRIO its land turn (spl-push-master.func.sh); read by the
#                      pre-push hook (test-pre-push-lane-push.sh) and gate-slot
#   SPL_GATE_SLOT_AGENT the lane id the push worker hands its gate's slot
#                      (SPL-8958); gate-slot takes it over SPOOL_AGENT_ID, so a
#                      test that writes a lane phase named the lander
# Kept: SPL_GATE_SLOT_HELD (the suite must not queue for a second slot under
# the one the gate holds), PATH, HOME, TMPDIR and the ORC_TEST_* the part
# itself adds after the drops.
_PP_TEST_ENV_DROP_RX='^(SPOOL_|REVIEW_READY_|PRE_PUSH_|PUSH_|SPL_PUSH_MASTER_)|^SPL_GATE_SLOT_(PRIO|AGENT)$'
_pp_test_env_drop() {
  local v
  for v in $(compgen -e); do [[ "$v" =~ $_PP_TEST_ENV_DROP_RX ]] && envv+=(-u "$v"); done
  return 0
}

# _pp_part_orc_features <tree> - run the selected features that exist in
# <tree> (a feature new in the push is absent on trunk: the re-check then
# runs nothing and passes, so the push's red stays its own). Each failing
# file is also printed as `FAILED: <feature>/<file>`, so the signature
# names it even when the test printed no FAIL line.
_pp_part_orc_features() {
  local tree="$1" f feats="" tmp rc=0
  for f in $_PPF_FEATS; do [[ -d "$tree/csi-spl-orc/src/bash/features/$f/tests" ]] && feats+=" $f"; done
  [[ -n "$feats" ]] || { echo "orc-features: no selected feature in this tree"; return 0; }
  echo "orc-features: runs${feats}"
  local -a envv=(env)
  _pp_test_env_drop
  # a tmux socket path over 107 bytes fails to bind: a short TMPDIR, not the agent's
  tmp="$(mktemp -d /tmp/ppf.XXXXXX)" || return 1
  local -a nicev=()
  _ppf_nice_argv
  # shellcheck disable=SC2086 # feats: one word each
  ( cd "$tree" || exit 1
    # the box lock stays with the gate shell: no test inherits its fd (SPL-8572)
    [[ -n "${_PPF_LOCK_FD:-}" ]] && exec {_PPF_LOCK_FD}<&-
    # shellcheck source=/dev/null
    source csi-spl-api/src/bash/use-go-toolchain.sh 2>/dev/null && spl_export_go_path 2>/dev/null
    timeout -k 10 "$(_pp_budget _pp_part_orc_features)" "${nicev[@]}" "${envv[@]}" TMPDIR="$tmp" \
      bash csi-spl-orc/src/bash/features/run-ci-tests.sh $feats ) >"$tmp.out" 2>&1 || rc=$?
  cat "$tmp.out"
  awk '$2 ~ /^FAIL\(rc=/ { print "FAILED: " $1 }
    $1 == "UNFINISHED" { print "FAILED: " $2 " (still running at the timeout)" }' "$tmp.out"
  # A TERM before the runner set its trap (wf 10 38693664604), or one that
  # killed it before it named a file, leaves no UNFINISHED line; name the
  # runner, so a timed-out part never names nothing.
  [[ "$rc" -eq 124 ]] && ! grep -q '^UNFINISHED ' "$tmp.out" &&
    echo "FAILED: run-ci-tests.sh (stopped before it named a file:${feats})"
  _ppf_reap_tmux "$tmp"
  rm -rf "$tmp" "$tmp.out"
  return "$rc"
}

# The reaper, from this checkout (the tree under test may predate it).
_PPF_REAP_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-reap.inc.sh"

# _ppf_reap_tmux <dir> - stop every tmux server on a socket under <dir>, with
# its panes and their children, by pid (SPL-7947). A feature test that died
# before its EXIT trap (SIGKILL) leaves its private server running: the
# server has its own session, outside the runner's process group. c-511's
# gate left one (a CLE-4441 test server and its notice strip) for ~2 h.
_ppf_reap_tmux() {
  local -a socks
  mapfile -t socks < <(find "$1" -type s 2>/dev/null)
  (( ${#socks[@]} )) || return 0
  # shellcheck source=../../../../csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-reap.inc.sh disable=SC1091
  if ! . "$_PPF_REAP_LIB" 2>/dev/null; then
    echo "WARN orc-features: cannot read $_PPF_REAP_LIB; tmux sockets left under $1: ${socks[*]}"
    return 0
  fi
  tmux_server_reap "${socks[@]}" | sed 's/^/orc-features: /'
  return 0
}

# _ppf_nice_argv - the caller's nicev (bash scoping): the part's tests run
# under `nice -n 19` and `ionice -c3` (idle I/O class), so a feature run never
# starves the box's other work (SPL-8572: on one box 6 gate STOPs at
# load5 >= 20 in one day, each with two orc-features runs at once). No
# ionice on the box: nice alone, said in one line. _PPF_IONICE names the
# binary (a test points it at a missing one).
_ppf_nice_argv() {
  local io="${_PPF_IONICE:-ionice}"
  nicev=(nice -n 19)
  if command -v "$io" >/dev/null 2>&1; then nicev+=("$io" -c3)
  else echo "orc-features: no $io on this box -- the tests run under nice 19 only"; fi
  return 0
}

# ONE orc-features run per box (SPL-8572). The gate slots cap heavy parts at
# N, but two orc-features parts in two slots were enough to push one box past
# load5 20 (6 STOPs in one day, both slots on orc-features each time). So the
# part also takes a box-wide lock: orc-features.lock in the gate-slot dir
# (SPL_GATE_SLOT_DIR, default SPL_GATE_SLOT_REAL_DIR, default
# /var/tmp/csi-spl-gate-slots), an flock held by the gate shell, never by the
# tests (the part's subshell closes the fd). The holder records itself in
# orc-features.lock.who (pid, start time, user, agent, since, tree) and writes
# "released" there when done. A waiter prints "waiting for orc-features held
# by pid N" once a minute and waits up to PRE_PUSH_FEATURES_LOCK_WAIT_MAX
# (default SPL_GATE_SLOT_WAIT_MAX, default 3600 s), then is refused (rc 3,
# the part FAILs as SLOT-BUSY). It never kills the holder: a lock whose .who
# names a gone or released holder (a leaked child keeps the fd) is taken over
# by putting a fresh, already locked file at its path. Take and take-over run
# under orc-features.guard, so two waiters never both take it.
# The waiters keep a line (SPL-8635): on one box a land turn waited 4404 s
# while four later feature gates took the lock first (n=1), as every poller
# raced for the guard. So the lock uses the gate slots' line (gate-slot's
# _gs_q_join / _gs_q_place, SPL-7338 and SPL-7731) in its own dir
# orc-features.q: first come, first served, a land turn (_gs_is_land) ahead
# of every plain gate, only the head of the line tries the lock, and a land
# waiter's wait max counts from its last step up the line (SPL-8110), on the
# microsecond clock (EPOCHREALTIME, SPL-8743): on whole $SECONDS a cap of 4 s
# refused after 3207..4034 ms (n=15), and the line test's 2.5 s steps went red
# on CI (wf 10 run 50661780650). Off:
# PRE_PUSH_FEATURES_LOCK=0, CI (GITHUB_ACTIONS=true), no flock, an unusable
# dir (a WARN), a run under a holder (SPL_PPF_LOCK_HELD), and a test on the
# box's real dir (gate-slot's _gs_in_test rule).
# While it waits in line, its lane's phase reads wait-gate on the fleet lane
# map, and its saved phase is put back when it takes the lock or is refused
# (gate-slot's _gs_phase, SPL-8958).
_PPF_GS_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/lib/bash/funcs/gate-slot.func.sh"
_PPF_LOCK_FD="" _PPF_LOCK_FILE="" _PPF_LOCK_WAITED=0

# _ppf_lock_take <tree> - rc 0: held, or the lock is off; rc 3: refused.
_ppf_lock_take() {
  _PPF_LOCK_FD="" _PPF_LOCK_WAITED=0
  [[ "${PRE_PUSH_FEATURES_LOCK:-1}" == 0 || "${GITHUB_ACTIONS:-}" == true ]] && return 0
  [[ -n "${SPL_PPF_LOCK_HELD:-}" ]] && return 0
  command -v flock >/dev/null 2>&1 || { echo "orc-features: WARN no flock -- runs without the box lock"; return 0; }
  # shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh disable=SC1091
  declare -F _gs_q_place >/dev/null || . "$_PPF_GS_LIB" 2>/dev/null ||
    { echo "orc-features: WARN cannot read $_PPF_GS_LIB -- runs without the box lock"; return 0; }
  local real="${SPL_GATE_SLOT_REAL_DIR:-/var/tmp/csi-spl-gate-slots}" dir g t t0="$SECONDS" said=-1 max
  local tk="" place="0 0" land=0 moved="${EPOCHREALTIME//[!0-9]/}" now best=-1 _GS_LABEL="${1##*/}" phased="" _GS_PHASE_END=""
  dir="${SPL_GATE_SLOT_DIR:-$real}"
  [[ "${dir%/}" == "${real%/}" || "$dir" -ef "$real" ]] && _gs_in_test && return 0
  [[ -d "$dir" ]] || { mkdir -p "${dir%/*}" 2>/dev/null; mkdir -m 0777 "$dir" 2>/dev/null; } || true
  [[ -d "$dir/orc-features.q" ]] || mkdir -m 0777 "$dir/orc-features.q" 2>/dev/null || true
  if [[ ! -e "$dir/orc-features.guard" ]]; then
    t="$(_gs_new_file "$dir/orc-features.guard")" && mv -n "$t" "$dir/orc-features.guard"; rm -f "${t:-}"
  fi
  exec {g}<"$dir/orc-features.guard" 2>/dev/null ||
    { echo "orc-features: WARN cannot open $dir/orc-features.guard -- runs without the box lock"; return 0; }
  max="${PRE_PUSH_FEATURES_LOCK_WAIT_MAX:-${SPL_GATE_SLOT_WAIT_MAX:-3600}}"
  if _gs_is_land; then land=1 _GS_LABEL+=" [land turn]"; fi
  while :; do
    flock "$g"
    if _ppf_lock_poll "$dir"; then exec {g}<&-; break; fi
    # a land waiter's cap counts from its last step up the line (SPL-8110)
    now="${EPOCHREALTIME//[!0-9]/}"
    if (( land )) && (( best < 0 || ${place%% *} < best )); then best="${place%% *}" moved="$now"; fi
    if (( now - moved >= max * 1000000 )); then
      [[ -n "$tk" ]] && rm -f "$tk"
      exec {g}<&-
      _PPF_LOCK_WAITED=$((SECONDS - t0))
      [[ -n "$phased" ]] && { ! declare -F _gs_phase >/dev/null || _gs_phase back "$dir"; }
      echo "orc-features: REFUSED waited ${_PPF_LOCK_WAITED}s for orc-features held by $(_ppf_lock_holder "$dir/orc-features.lock") (PRE_PUSH_FEATURES_LOCK_WAIT_MAX, $(( (now - moved) / 1000000 ))s without moving up in line, one orc-features run per box) -- not run"
      return 3
    fi
    flock -u "$g"
    [[ -n "$tk" && -z "$phased" ]] && { ! declare -F _gs_phase >/dev/null || _gs_phase wait "$dir"; phased=1; }
    if (( said < 0 || SECONDS - said >= 60 )); then
      echo "orc-features: waiting for orc-features held by $(_ppf_lock_holder "$dir/orc-features.lock") -- one per box, $_GS_LABEL at place $((${place%% *} + 1)) of ${place##* } in line, $((SECONDS - t0))s so far"
      said="$SECONDS"
    fi
    sleep "${SPL_GATE_SLOT_POLL:-3}"
  done
  _PPF_LOCK_WAITED=$((SECONDS - t0))
  [[ -n "$phased" ]] && { ! declare -F _gs_phase >/dev/null || _gs_phase back "$dir"; }
  (( _PPF_LOCK_WAITED > 0 )) && echo "orc-features: got the box's orc-features lock after ${_PPF_LOCK_WAITED}s ($_GS_LABEL)"
  return 0
}

# _ppf_lock_poll <dir> - one poll under the guard: rc 0 when this waiter took
# the lock. As gate-slot's _gs_poll: only the head of the line tries; a
# newcomer with nobody ahead tries before it takes a ticket. Reads the
# caller's land and _GS_LABEL, reads and sets its tk and place.
_ppf_lock_poll() {
  local q="$1/orc-features.q" me
  place="$(_gs_q_place "$q" "$tk" "$land")"
  if [[ "${place%% *}" == 0 ]] && _ppf_lock_try "$1/orc-features.lock" "$_GS_LABEL"; then
    [[ -n "$tk" ]] && rm -f "$tk"; return 0
  fi
  if [[ -z "$tk" ]]; then
    # $BASHPID read out here: inside $(...) it is the subshell's, gone at once
    me="$BASHPID"
    tk="$(_gs_q_join "$q" "$me" "$land")" || tk=""
    place="$(_gs_q_place "$q" "$tk" "$land")"
  fi
  return 1
}

# _ppf_lock_holder <lock> - "pid N (<agent>, <user>, <s>s)" from its .who
_ppf_lock_holder() {
  local pid user agent since _
  read -r pid _ user agent since _ <"$1.who" 2>/dev/null
  [[ "${since:-}" =~ ^[0-9]+$ ]] || { echo "pid ${pid:-?}"; return 0; }
  echo "pid $pid ($agent, $user, held $(( $(date +%s) - since ))s)"
}

# _ppf_lock_try <lock> <label> - under the guard: take it, or take it over
# from a gone holder; sets _PPF_LOCK_FD/_FILE on rc 0.
_ppf_lock_try() {
  local fd t who
  if [[ ! -e "$1" ]]; then t="$(_gs_new_file "$1")" && mv -n "$t" "$1"; rm -f "${t:-}"; fi
  exec {fd}<"$1" 2>/dev/null || return 1
  if flock -n "$fd"; then _ppf_lock_mine "$1" "$fd" "$2"; return 0; fi
  exec {fd}<&-
  who="$(cat "$1.who" 2>/dev/null)"
  _gs_holder_live "$who" && return 1
  t="$(_gs_new_file "$1")" || return 1
  exec {fd}<"$t" 2>/dev/null || { rm -f "$t"; return 1; }
  if ! { flock -n "$fd" && mv -f "$t" "$1"; }; then exec {fd}<&-; rm -f "$t"; return 1; fi
  echo "orc-features: took over the box's orc-features lock: its holder is gone (${who:-no record}), a leftover process kept the old file"
  _ppf_lock_mine "$1" "$fd" "$2"
}

_ppf_lock_mine() {  # <lock> <fd> <label>
  local me="$BASHPID"
  _gs_who_write "$1" "$me $(_gs_starttime "$me") ${USER:-$(id -un 2>/dev/null)} ${SPOOL_AGENT_ID:-${AGENT_ID:--}} $(date +%s) $3" || true
  _PPF_LOCK_FD="$2" _PPF_LOCK_FILE="$1"
  export SPL_PPF_LOCK_HELD="$me"
}

# _ppf_lock_drop - free the lock this shell holds (a no-op when none): marks
# the .who released first, so a leftover child cannot pin it.
_ppf_lock_drop() {
  [[ -n "${_PPF_LOCK_FD:-}" ]] || return 0
  local g
  if exec {g}<"${_PPF_LOCK_FILE%/*}/orc-features.guard" 2>/dev/null; then
    flock "$g"; _gs_who_write "$_PPF_LOCK_FILE" "0 0 released" || true; exec {g}<&-
  fi
  exec {_PPF_LOCK_FD}<&-
  _PPF_LOCK_FD="" _PPF_LOCK_FILE=""
  unset SPL_PPF_LOCK_HELD
  return 0
}
