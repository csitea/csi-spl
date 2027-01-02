# shellcheck shell=bash
# first_inputs: the cases on which scripts/model-audit.py (seat_of) and
# lib/model-guard.inc.sh (_mg_seeded) must agree (SPL-10389), one per line:
# SEAT TAB FIRST-INPUT TAB NAME; SEAT - = no lane's. Sourced by
# agent-model-audit.tst.sh and test-model-guard.sh. The restart seed is made
# by spl_lane_restart_seed, never copied.
first_inputs() {
  local run r b
  run="$(dirname "${BASH_SOURCE[0]}")/../../../../../run/spl-lane-restart.func.sh"
  # shellcheck source=/dev/null
  r="$(. "$run"; LANE_DISTIL=/h/hold/t-1/c-900.md spl_lane_restart_seed)"
  # shellcheck source=/dev/null
  b="$(. "$run"; LANE_DISTIL="/h/hold dir/t-1/c-900.md" spl_lane_restart_seed)"
  [ -n "$r" ] && [ -n "$b" ] || return 1
  printf '%s\t%s\t%s\n' \
    c-900 "Read and follow your seed: /s/c-900/lifetime/prompt.txt" "a spawn seed" \
    c-900 "Read and follow your restore note: /s/c-900/lifetime/kick.txt" "a restore note" \
    c-900 "$r" "a restart seed" \
    c-900 "$b" "a restart seed with a blank in its path" \
    c-900 "$b; ${r/c-900/c-901}" "two restart seeds on one line, the first wins" \
    c-900 "$b, see /s/c-901/lifetime/prompt.txt" "a blank path, then another lane's lifetime path" \
    - "${r/c-900.md/c-90.md}" "a restart seed of c-90, no seat id" \
    - "c-900 was told: $r" "a restart seed quoted later in a text" \
    - "Look at /h/hold/t-1/c-900.md and say what it holds" "a text that names a hold file"
}
