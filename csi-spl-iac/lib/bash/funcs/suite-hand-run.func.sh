#!/usr/bin/env bash
# A whole test suite started by hand runs at the lowest priority, one test
# file at a time (SPL-8968). The gate limits its own suite runs (gate slots,
# SPL-7125; one orc-features run per box under nice 19 + ionice -c3,
# SPL-8572), but a lane that starts csi-spl-api, -iac or -orc
# run-all-tests.sh by hand skipped all of it: on 2026-12-22 (n=2 in one hour)
# a hand api suite took one box to load5 20.08 and a STOP, and a hand orc run
# at nice 0, 6 files at once, held 23 of another box's 32 cores (load5 43).
#
# suite_hand_run_guard <script> [arg...], called by each runner before it
# takes its gate slot. A hand run (no gate, not CI) is re-executed at once,
# same pid, as `nice -n 19 ionice -c3 bash <script> <args>`, with one line
# that says so and names the gate action. The re-executed run finds itself by
# SPL_SUITE_CALLER=hand:<its pid> and sets SUITE_HAND_RUN=1 (a shell variable,
# not exported): the runner then runs one file at a time unless the caller set
# its jobs variable. A suite a test starts inside it has another pid and
# keeps its defaults (it already inherits nice 19).
# Left as they were: the gate's own runs (do_check_pre_push exports
# SPL_SUITE_CALLER=gate; a gate slot exports SPL_GATE_SLOT_HELD) and CI
# (GITHUB_ACTIONS=true). No ionice on the box: nice alone, said in the line.
# SPL_SUITE_IONICE names the ionice binary (a test points it at a stub).
# shellcheck disable=SC2034 # SUITE_HAND_RUN is read by the runner that sourced this file
suite_hand_run_guard() {  # <script> [arg...]; re-execs a hand run, else returns 0
  local self="$1" io="${SPL_SUITE_IONICE:-ionice}"
  shift
  SUITE_HAND_RUN=0
  [[ "${GITHUB_ACTIONS:-}" == true || -n "${SPL_GATE_SLOT_HELD:-}" ]] && return 0
  case "${SPL_SUITE_CALLER:-}" in
    "hand:$$") SUITE_HAND_RUN=1; return 0 ;;
    ?*) return 0 ;;
  esac
  local -a nicev=(nice -n 19)
  local note=""
  if command -v "$io" >/dev/null 2>&1; then nicev+=("$io" -c3); else note=" (no $io on this box: nice alone)"; fi
  echo "suite: started by hand, not by the gate -- re-run under ${nicev[*]}$note, one test file at a time (SPL-8968); the gate runs it for you: cd csi-spl-iac && ./run -a do_check_pre_push"
  SPL_SUITE_CALLER="hand:$$" exec "${nicev[@]}" bash "$self" "$@"
}
