#!/usr/bin/env bash
# The notice pane is a RIGHT-HAND strip because of what a HEIGHT change does to
# a pane that is already painting (CLE-3447, owner 2026-09-22). That is a claim
# about tmux, not about this code, so it is measured rather than asserted -
# scripts/spool-strip-resize-proof.sh does the measuring on a PRIVATE tmux
# server and exits non-zero if tmux ever stops behaving the way the comments in
# lib/spool-poke-queue.inc.sh say it does.
#
# This wrapper is what puts that measurement in the suite. A proof script nobody
# runs is a paragraph; run by the suite it is a gate, and the day tmux changes
# its alternate-screen resize behaviour the reason for the -h split stops being
# true SILENTLY unless something checks.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"

W="$(mktemp -d)"
TAGS=()
tag_reap() {  # <tag> - stop only processes started with this test's unique tag
  local f p
  for f in /proc/[0-9]*/environ; do
    grep -qzxF -- "STRIP_PROOF_TAG=$1" "$f" 2>/dev/null || continue
    p="${f#/proc/}"; p="${p%/environ}"
    # fail-open: process may have exited between /proc read and kill
    [ "$p" != "$$" ] && kill -KILL "$p" 2>/dev/null || true
  done
}
w_cleanup() {
  local t
  for t in "${TAGS[@]}"; do tag_reap "$t"; done
  rm -rf "$W"
}
trap w_cleanup EXIT

inkish_running() {  # <tag>
  local f p
  for f in /proc/[0-9]*/environ; do
    # fail-open: proc entry may vanish while walking /proc
    grep -qzxF -- "STRIP_PROOF_TAG=$1" "$f" 2>/dev/null || continue
    p="${f#/proc/}"; p="${p%/environ}"
    # fail-open: cmdline may vanish while walking /proc
    grep -qzaF -- 'inkish.sh' "/proc/$p/cmdline" 2>/dev/null && return 0
  done
  return 1
}

PROOF="$T_SCRIPTS/spool-strip-resize-proof.sh"
check "the resize proof exists and is executable" test -x "$PROOF"

tag1="strip-proof-$$-$RANDOM-1"; TAGS+=("$tag1")
out="$(env STRIP_PROOF_TAG="$tag1" TMPDIR="$W" bash "$PROOF" 2>&1)"; rc=$?
eq "the measurement comes out the way the code assumes" 0 "$rc"

# The two facts the -h split rests on. Asserting the SENTENCES rather than
# re-deriving the numbers here keeps one place that knows how to measure this.
has "a bottom bar MOVES what is already drawn" \
  "as assumed: a bottom bar MOVES what is already drawn" "$out"
has "a right strip does NOT move it" \
  "as assumed: a right strip leaves every drawn row where it was" "$out"

# And the cost that makes it "better, not free": the second subject, shaped like
# a real agent CLI, loses its transcript line ENDS to a width change. A reader
# who takes "we moved it to the right" as "the distortion is gone" is the person
# this line is for.
has "the proof also measures what a WIDTH change costs" \
  "the transcript ABOVE it loses whatever sat past" "$out"
has "…and says where the complete fix is" "spawn-window.sh splits the strip BEFORE" "$out"

# The transcript row is the number that matters, in both directions.
has "the height case reports the top row MOVING" "top transcript row: TX-0" "$out"
has "the width case reports it unmoved" "top transcript row: TX-001" "$out"
check "no inkish/script/tmux process left after normal run" wait_event 5 env_idle "STRIP_PROOF_TAG=$tag1"

# Proof timeout (no-winch mutant hits wait_winch timeout and exits 1).
tag2="strip-proof-$$-$RANDOM-2"; TAGS+=("$tag2")
mkdir -p "$W/t2"
env STRIP_PROOF_TAG="$tag2" STRIP_PROOF_MUTANT=no-winch STRIP_PROOF_WAIT_S=1 TMPDIR="$W/t2" bash "$PROOF" >/dev/null 2>&1; rc_to=$?
check "proof timeout (no-winch) exits non-zero" test "$rc_to" -ne 0
check "no inkish/script/tmux process left after proof timeout" wait_event 5 env_idle "STRIP_PROOF_TAG=$tag2"

# Cut mid-proof with SIGTERM while inkish.sh is running inside script(1).
tag3="strip-proof-$$-$RANDOM-3"; TAGS+=("$tag3")
mkdir -p "$W/t3"
env STRIP_PROOF_TAG="$tag3" STRIP_PROOF_MUTANT=no-winch STRIP_PROOF_WAIT_S=30 TMPDIR="$W/t3" bash "$PROOF" >/dev/null 2>&1 &
p3=$!
check "mid-proof SIGTERM: inkish.sh started" wait_event 15 inkish_running "$tag3"
# fail-open: proof may have exited just before signal; env_idle asserts 0 leftovers
kill -TERM "$p3" 2>/dev/null || true
wait "$p3" 2>/dev/null || true
check "no inkish/script/tmux process left after mid-proof SIGTERM" wait_event 5 env_idle "STRIP_PROOF_TAG=$tag3"

# Cut mid-proof with SIGKILL (bypasses EXIT/signal traps): watcher ends panes.
tag4="strip-proof-$$-$RANDOM-4"; TAGS+=("$tag4")
mkdir -p "$W/t4"
env STRIP_PROOF_TAG="$tag4" STRIP_PROOF_MUTANT=no-winch STRIP_PROOF_WAIT_S=30 TMPDIR="$W/t4" bash "$PROOF" >/dev/null 2>&1 &
p4=$!
check "mid-proof SIGKILL: inkish.sh started" wait_event 15 inkish_running "$tag4"
# fail-open: wait returns 137 on SIGKILL; env_idle below checks the actual outcome
kill -KILL "$p4" 2>/dev/null || true
wait "$p4" 2>/dev/null || true
check "no inkish/script/tmux process left after mid-proof SIGKILL" wait_event 10 env_idle "STRIP_PROOF_TAG=$tag4"

# Failure path: missing tmux-server-reap library fails fast with rc 2.
err_missing="$(STRIP_PROOF_REAP_LIB="$W/no-such-reap.inc.sh" bash "$PROOF" 2>&1 >/dev/null)"; rc_m=$?
eq "missing reap lib fails fast with rc 2" 2 "$rc_m"
has "missing reap lib names the missing path" "missing $W/no-such-reap.inc.sh" "$err_missing"

t_done
