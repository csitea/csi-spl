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
# @description   a file under features/<f>/            <f> (when it has tests/)
# @description   a file directly under features/        every feature (the runner,
# @description                                          ci-skip.txt, ci-serial.txt)
# @description   any other csi-spl-orc file (not .md)   the features whose
# @description                                          tests/test-*.sh name its
# @description                                          basename or its stem
# @description                                          (5+ characters)
# @description The FULL tier runs every feature. The run is wf 10's own:
# @description features/run-ci-tests.sh <features>, with a short TMPDIR (tmux
# @description sockets) and the caller's lane-only env dropped, under
# @description PRE_PUSH_FEATURES_TIMEOUT, at nice 19 and the idle I/O class
# @description (ionice -c 3, where ionice is on the box; SPL-8545), at most one
# @description run of the part per box (_pp_part_slot_take, check-pre-push.func.sh).
# @description Measured 2026-10-12 on the first box
# @description (16 cpus, load 15.7, n=1): spawn-agents, 80 files, 85 s.
# @param PRE_PUSH_FEATURES (optional) - 0 = never select the part, default 1
# @description A part that runs out of time names every file still running
# @description (FAILED: <feature>/<file> (still running at the timeout)).
# @param PRE_PUSH_FEATURES_TIMEOUT (optional) - seconds for the part, default cnf row orc_features_<tier>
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
    [[ "$f" == csi-spl-orc/* && "$f" != *.md ]] || continue
    rel="${f#csi-spl-orc/src/bash/features/}"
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
# Kept: SPL_GATE_SLOT_HELD and SPL_GATE_PART_SLOT_HELD (the suite must not
# queue for a second slot under the one the gate holds), PATH, HOME, TMPDIR and the ORC_TEST_* the part
# itself adds after the drops.
_PP_TEST_ENV_DROP_RX='^(SPOOL_|REVIEW_READY_|PRE_PUSH_|PUSH_|SPL_PUSH_MASTER_)|^SPL_GATE_SLOT_PRIO$'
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
  local -a envv=(env) low=()
  _pp_test_env_drop
  _ppf_low_prio
  # a tmux socket path over 107 bytes fails to bind: a short TMPDIR, not the agent's
  tmp="$(mktemp -d /tmp/ppf.XXXXXX)" || return 1
  # shellcheck disable=SC2086 # feats: one word each
  ( cd "$tree" || exit 1
    # shellcheck source=/dev/null
    source csi-spl-api/src/bash/use-go-toolchain.sh 2>/dev/null && spl_export_go_path 2>/dev/null
    timeout -k 10 "$(_pp_budget _pp_part_orc_features)" "${envv[@]}" TMPDIR="$tmp" \
      "${low[@]}" bash csi-spl-orc/src/bash/features/run-ci-tests.sh $feats ) >"$tmp.out" 2>&1 || rc=$?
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

# _ppf_low_prio - add to the caller's low (bash scoping) the prefix that runs
# the part's fixtures at the box's lowest priority (SPL-8545: two parts'
# thousands of short fixtures at full priority drove a 25-cpu box over its
# load STOP, n=2): nice -n 19, and ionice -c 3 (idle I/O) where ionice is on
# the box and the kernel takes the idle class from this user. Without it the
# part says so and runs under nice alone; without nice, at its own priority.
_ppf_low_prio() {
  if command -v nice >/dev/null 2>&1; then low+=(nice -n 19)
  else echo "orc-features: WARN no nice on this box -- the fixtures run at the gate's own priority"; fi
  if command -v ionice >/dev/null 2>&1 && ionice -c 3 true 2>/dev/null; then low+=(ionice -c 3)
  else echo "orc-features: no usable ionice on this box -- the fixtures keep the gate's I/O class"; fi
  return 0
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
  # shellcheck source=../../../../csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-reap.inc.sh
  if ! . "$_PPF_REAP_LIB" 2>/dev/null; then
    echo "WARN orc-features: cannot read $_PPF_REAP_LIB; tmux sockets left under $1: ${socks[*]}"
    return 0
  fi
  tmux_server_reap "${socks[@]}" | sed 's/^/orc-features: /'
  return 0
}
