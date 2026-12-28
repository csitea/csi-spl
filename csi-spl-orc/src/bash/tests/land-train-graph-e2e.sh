#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land train on LangGraph, whole (SPL-9156): do_spl_land_train on a
# temp origin, the real graph (delivery_graph.land_train), its checkpoints in a
# real Postgres. Run by lib/python/delivery-graph/tests/test_land_train_e2e.py
# (`make do-delivery-graph-test`, the wf 10 job delivery-graph), which has both;
# the orc suite has no LangGraph, so this is no *.tst.sh.
#   env: LAND_TRAIN_GRAPH_CMD, LAND_TRAIN_GRAPH_DSN (the checkpointer is set up)
#   1. three lanes, the middle one red; the pass is killed (SIGKILL, its whole
#      process group) inside its second gate. The next pass resumes the run:
#      the stack is not built again, no finished gate runs again, the culprit is
#      sent back once, the other two land and are released
#   2. two passes on one run id at the same time (two state dirs, so the box's
#      own lock does not part them): the second is a SKIP, the gate runs once
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
graph_cmd="${LAND_TRAIN_GRAPH_CMD:?}" graph_dsn="${LAND_TRAIN_GRAPH_DSN:?}"
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# shellcheck source=land-train-fixture.inc.sh
source "$TEST_DIR/land-train-fixture.inc.sh"

# the fixture's gate, that waits inside its call number <$T/hold> until $T/go
mv "$T/gate.sh" "$T/gate-now.sh"
cat >"$T/gate.sh" <<GATE
#!/bin/bash
echo "\$(git -C "\$1" rev-parse HEAD^{tree})" >>"$T/begun.log"
if [[ "\$(wc -l <"$T/begun.log")" == "\$(cat "$T/hold")" ]]; then
  : >"$T/inside"
  while [[ ! -e "$T/go" ]]; do sleep 0.1; done
fi
exec bash "$T/gate-now.sh" "\$@"
GATE
graph() {  # [VAR=value]... -> one pass on the graph
  printf 'c-003 %s\n' "$(date +%s)" >"$SPOOL_ROOT/dispatch/lease"
  train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )) LAND_TRAIN_LANGGRAPH=dev \
    LAND_TRAIN_GRAPH_CMD="$graph_cmd" LAND_TRAIN_GRAPH_DSN="$graph_dsn" "$@"
}
held() {  # <log> [VAR=value]... -> a pass in its own process group, inside the held gate; its pid in PASS_PID
  local log="$1"; shift
  export -f graph train in_orc; export T TEST_DIR PROJ_ROOT APP_ROOT graph_cmd graph_dsn
  rm -f "$T/inside" "$T/go"; : >"$T/begun.log"
  setsid bash -c 'graph "$@"' _ "$@" >"$log" 2>&1 &
  PASS_PID=$!
  wait_event 60 test -e "$T/inside" || { fail "setup: the pass never reached the held gate"; cat "$log"; exit 1; }
}
lane() { local w; w="$(lanewt "$1")"; LANE="$(commit "$w" "$2" "$2")"; enqueue "$w" "$1" "$LANE"; }

# 1. killed inside the second gate
lane c-301 a.txt; A="$LANE"; lane c-302 red-b.txt; lane c-303 c.txt; C="$LANE"
echo 2 >"$T/hold"; held "$T/pass1.log"
run1="$(cut -d' ' -f1 "$T/lt/graph-run")"
kill -9 -- "-$PASS_PID"; wait "$PASS_PID" 2>/dev/null
[[ "$(grep -c 'stacked 00000' "$T/pass1.log")" == 3 && "$(wc -l <"$T/gate.log")" == 1 ]] && pass "1. setup: killed in the second gate" || { fail "1. setup"; cat "$T/pass1.log" "$T/gate.log"; }
echo 0 >"$T/hold"
# the killed pass still holds the land slot: this one waits for it no longer than 1 s
out="$(graph LAND_SLOT_WAIT_MAX_S=1)"
has "1. the next pass resumes the run" "resumes the run $run1 (checkpoints: dev)" "$out"
has "1. it lands" "LANDED LAND-TRAIN: " "$out"
on_master "$A" && on_master "$C" && released 000001 && released 000003 && pass "1. the two green lanes landed and are released" || { fail "1. a green lane is missing"; printf '%s\n' "$out"; }
[[ "$(grep -c -- '--to c-302 --kind reject' "$T/send.log")" == 1 && "$(wc -l <"$T/send.log")" == 1 ]] && released 000002 && pass "1. the culprit, and only it, was sent back, once" || { fail "1. send-backs"; cat "$T/send.log"; }
# one stack before the kill, one after the send-back (2 entries): not a third
[[ "$(grep -c 'stacked 00000' <<<"$out")" == 2 ]] && pass "1. the stack was not built again" || { fail "1. stacked again"; grep stacked <<<"$out"; }
[[ -z "$(sort "$T/gate.log" | uniq -d)" ]] && pass "1. no finished gate ran again" || { fail "1. a gate ran twice"; cat "$T/gate.log"; }
grep -qx "GATE $(git -C "$T/train" rev-parse "$(master)^{tree}") PASS" "$T/gate.log" && pass "1. the pushed tree is a gated one" || fail "1. the pushed tree had no gate"
[[ "$(git -C "$T/train" worktree list | wc -l)" == 1 && -z "$(ls -A "$T/tmp")" ]] && pass "1. the killed pass's scratch worktree is gone too" || fail "1. left: $(ls -A "$T/tmp")"

# 2. two passes on one run id
lane c-304 d.txt; D="$LANE"; : >"$T/gate.log"
echo 1 >"$T/hold"; held "$T/pass2.log"
mkdir -p "$T/lt2"; cp "$T/lt/graph-run" "$T/lt2/"
out="$(graph LAND_TRAIN_STATE="$T/lt2" LAND_SLOT_WAIT_MAX_S=1)"
has "2. the second pass leaves" "SKIP LAND-TRAIN: another process holds the run $(cut -d' ' -f1 "$T/lt/graph-run")" "$out"
[[ "$(wc -l <"$T/begun.log")" == 1 ]] && pass "2. it ran no gate" || fail "2. gates begun: $(wc -l <"$T/begun.log")"
: >"$T/go"; wait "$PASS_PID"
on_master "$D" && released 000004 && [[ "$(wc -l <"$T/gate.log")" == 1 ]] && pass "2. the first pass goes on and lands: one gate" || { fail "2. the first pass"; cat "$T/pass2.log"; }

echo "---"
echo "land-train-graph-e2e: $fails failure(s)"
exit $((fails > 0))
