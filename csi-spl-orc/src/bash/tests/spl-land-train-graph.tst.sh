#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the host side of the land train on LangGraph (SPL-9156, spec 157
# section 4.17): spl-land-train-graph.func.sh on a temp origin. A bash script
# plays the graph: it asks for the steps a case names. The graph itself is
# lib/python/delivery-graph/tests/test_land_train.py, both together on a real
# Postgres is land-train-graph-e2e.sh (run by that module's tests).
#   1. the switch: off by default and with cnf none, the bash train lands and
#      no graph starts; the cnf's dev starts it; a bad value is FATAL
#   2. take, stack, gate, push, release land two lanes: one gate, each range
#      recorded, entries and land slot released, scratch worktree and run file
#      gone; the DSN reaches the graph on stdin, never on its command line
#   3. LOCKED: SKIP, rc 0, nothing touched, the start is not counted
#   4. RED: a push of a stack no gate passed is refused
#   5. RED: a graph that dies after the push: the next pass gets the same run
#      id, `push` says landed without a second push, `release` finishes it;
#      nobody is sent back
#   6. RED: a resumed run whose entry got a FAIL verdict meanwhile is not pushed
#   7. a stack whose commits are gone is `gone`, no lane is sent back; a
#      send-back asked twice is sent once, a released entry is not stacked
#   8. a graph that dies in each start: GAVE-UP, rc 1, the slot released; after
#      LAND_TRAIN_GRAPH_STARTS starts a new run id; the switch off drops the run
#   9. an unknown step and a graph that cannot start are GAVE-UP, not a hang
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# shellcheck source=land-train-fixture.inc.sh
source "$TEST_DIR/land-train-fixture.inc.sh"

# the player: `<cmd> <run id> <tries>`; ask <step> <args> puts the answer in A
cat >"$T/player.sh" <<PLAYER
#!/bin/bash
IFS= read -r dsn; echo "\$dsn" >"$T/dsn.log"; echo "\$*" >>"$T/runs.log"
ask() {
  local l; echo "STEP \$*"; A=()
  while IFS= read -r l; do [[ "\$l" == END ]] && { echo "\$1: \${A[*]}" >>"$T/answers.log"; return 0; }; A+=("\$l"); done
  echo "\$1: unanswered" >>"$T/answers.log"; exit 1
}
build() { ask take; ask stack "\${A[@]}"; S=("\${A[@]}"); base="\${S[0]}"; read -r _ _ _ _ top tree <<<"\${S[-1]}"; riders=(); for r in "\${S[@]:1}"; do riders+=("\${r% *}"); done; }
source "$T/play"
PLAYER
LAND='ask push "$tree" "$base" "${riders[@]}"; ask release "$top" $(printf "%s\n" "${riders[@]}" | cut -d" " -f1); echo "DONE landed"'
play() { printf '%s\n' "$1" >"$T/play"; }
late() { echo "LAND_TRAIN_NOW=$(( $(date +%s) + 301 ))"; }
graph() {  # [VAR=value]... -> one pass with the graph on: out, grc
  : >"$T/answers.log"; lease c-003
  out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)" LAND_TRAIN_LANGGRAPH=dev \
    LAND_TRAIN_GRAPH_CMD="bash $T/player.sh" LAND_TRAIN_GRAPH_DSN=dsn-secret "$@")"; grc=$?
}
answered() { grep -qE -- "$2" "$T/answers.log" && pass "$1" || { fail "$1"; cat "$T/answers.log"; }; }
# a lease older than 180 s is stale: written again for each lane and each pass
lane() { local w; lease c-003; w="$(lanewt "$1")"; LANE="$(commit "$w" "$2" "$2")"; enqueue "$w" "$1" "$LANE"; }
sent() { grep -c . "$T/send.log"; }
starts() { cut -d' ' -f2 "$T/lt/graph-run" 2>/dev/null; }
tidy() {  # <case>: nothing of the pass is left
  [[ "$(git -C "$T/train" worktree list | wc -l)" == 1 && -z "$(ls -A "$T/tmp")" ]] && pass "$1 the scratch worktree is gone" || fail "$1 left: $(git -C "$T/train" worktree list; ls -A "$T/tmp")"
  local open; open="$(git -C "$T/train" ls-remote "$B" 'refs/land-slot/*' | awk -F/ '{ s = $3; d = sub(/-done$/, "", s); n[s] += d ? -1 : 1 } END { for (k in n) if (n[k]) print k }')"
  [[ -z "$open" ]] && pass "$1 the land slot is released" || fail "$1 the land slot $open is held"
}

# 1. the switch
play 'echo "DONE empty"'
lane c-201 a.txt; A1="$LANE"; lane c-202 b.txt
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_GRAPH_CMD="bash $T/player.sh")"
has "1. no switch: the bash train lands" "LANDED LAND-TRAIN: " "$out"
on_master "$A1" && [[ ! -e "$T/runs.log" ]] && pass "1. no switch: no graph starts" || fail "1. a graph started"
lane c-203 c.txt
printf 'env:\n  land_train:\n    langgraph: none\n' >"$T/none.yaml"; sed 's/none/dev/' "$T/none.yaml" >"$T/dev.yaml"; sed 's/none/yes/' "$T/none.yaml" >"$T/bad.yaml"
cnf() { lease c-003; train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)" LAND_TRAIN_GRAPH_CMD="bash $T/player.sh" SPL_CNF="$T/$1.yaml"; }
has "1. a bad cnf value is FATAL" "FATAL LAND-TRAIN: LAND_TRAIN_LANGGRAPH (or cnf env.land_train.langgraph) must be none, dev or prd" "$(cnf bad)"
has "1. cnf dev starts the graph" "(checkpoints: dev)" "$(cnf dev)"
[[ "$(wc -l <"$T/runs.log")" == 1 ]] && pass "1. it was started once" || fail "1. runs: $(cat "$T/runs.log")"
has "1. cnf none: the bash train lands" "LANDED LAND-TRAIN: " "$(cnf none)"
[[ "$(wc -l <"$T/runs.log")" == 1 ]] && pass "1. cnf none starts no graph" || fail "1. cnf none started a graph"
[[ "$(yq '.env.land_train.langgraph' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" =~ ^(none|dev)$ ]] && pass "1. the committed cnf names the switch" || fail "1. the cnf has no env.land_train.langgraph"

# 2. a whole train
: >"$T/gate.log"; : >"$T/send.log"; : >"$T/runs.log"; M0="$(master)"
lane c-204 d.txt; D="$LANE"; lane c-205 e.txt; E="$LANE"
play "build; ask gate \"\$top\"; $LAND"; graph
has "2. the train lands" "LANDED LAND-TRAIN: $(master) on origin/master, 2 lanes: 000004 000005" "$out"
on_master "$D" && on_master "$E" && [[ "$grc" == 0 && "$(wc -l <"$T/gate.log")" == 1 ]] && pass "2. both patches on master, one gate, rc 0" || fail "2. rc $grc, gates: $(cat "$T/gate.log")"
released 000004 && released 000005 && pass "2. both entries released" || fail "2. an entry is queued"
r1="$(awk '{print $2}' "$SR/c-204/lifetime/push-master/pushes.log")"; r2="$(awk '{print $2}' "$SR/c-205/lifetime/push-master/pushes.log")"
[[ "$r1" == "$M0.."* && "$r2" == "${r1##*..}..$(master)" ]] && pass "2. each lane's own range is recorded" || fail "2. ranges '$r1' '$r2'"
[[ "$(cat "$T/dsn.log")" == dsn-secret ]] && grep -qxE 'land-train-box-[0-9a-f]{8}-[0-9]{8}t[0-9]{6}z-[0-9]+ 3' "$T/runs.log" && pass "2. the DSN on stdin, not in argv" || fail "2. argv: $(cat "$T/runs.log")"
[[ ! -e "$T/lt/graph-run" && ! -e "$T/lt/landing" ]] && pass "2. the run file and the journal are gone" || fail "2. left: $(ls "$T/lt")"
tidy "2."

# 3. another process holds the run
lane c-206 f.txt; F="$LANE"; M3="$(master)"
play 'echo LOCKED'; graph
has "3. LOCKED is a SKIP" "SKIP LAND-TRAIN: another process holds the run" "$out"
[[ "$grc" == 0 && "$(starts)" == 0 && "$(master)" == "$M3" && ! -s "$T/answers.log" ]] && pass "3. rc 0, no step, the start is not counted" || fail "3. rc $grc, starts $(starts)"

# 4. RED: an ungated push
play 'build; ask push 0000 "$base" "${riders[@]}"; echo "DONE ${A[0]}"'; graph
answered "4. a stack no gate passed is refused" '^push: refused$'
[[ "$(master)" == "$M3" && "$grc" == 1 ]] && ! released 000006 && pass "4. nothing pushed, the entry stays queued, rc 1" || fail "4. rc $grc, master $(master)"

# 5. RED: killed after the push
play "build; ask gate \"\$top\"; ask push \"\$tree\" \"\$base\" \"\${riders[@]}\"; declare -p top tree base riders >$T/kept; exit 1"; graph
on_master "$F" && ! released 000006 && [[ "$grc" == 1 && "$(starts)" == 1 ]] && pass "5. setup: pushed, not released, the run is kept" || { fail "5. setup rc $grc starts $(starts)"; tail -n 5 <<<"$out"; }
run5="$(cut -d' ' -f1 "$T/lt/graph-run")"; M5="$(master)"
play "source $T/kept; $LAND"; graph
[[ "$(tail -n 1 "$T/runs.log")" == "$run5 3" ]] && pass "5. the next pass resumes the same run" || fail "5. runs: $(cat "$T/runs.log")"
answered "5. the push step sees the landed push" '^push: landed$'
released 000006 && [[ "$(master)" == "$M5" && "$grc" == 0 && "$(sent)" == 0 && "$(grep -c . "$SR/c-206/lifetime/push-master/pushes.log")" == 1 ]] &&
  pass "5. released, recorded once, not pushed again, nobody sent back" || { fail "5. rc $grc"; tail -n 5 <<<"$out"; }

# 6. RED: a FAIL verdict between the gate and the resumed push
lane c-207 g.txt; G7="$LANE"
play "build; ask gate \"\$top\"; declare -p top tree base riders >$T/kept; exit 1"; graph
echo "VERDICT $(date -u +%FT%TZ) $(uuid 777) t-x g-900 FAIL $G7 header" >>"$SR/dispatch/verdicts.log"
play "source $T/kept; ask push \"\$tree\" \"\$base\" \"\${riders[@]}\"; echo \"DONE \${A[0]}\""; graph
answered "6. the push asks for a new train" '^push: moved$'
has "6. it says why" "000007 changed since its gate" "$out"
on_master "$G7" && fail "6. pushed" || pass "6. a change with a FAIL is not pushed"
rm -f "$SR/dispatch/verdicts.log"

# 7. gone, a send-back asked twice, a released entry
play 'ask gate 1234567890123456789012345678901234567890; build; e="${riders[0]% *}"; ask sendback $e "$base" "$top"; ask sendback $e "$base" "$top"; ask stack "$e"; echo "DONE empty"'; graph
answered "7. a stack that is not here is gone" '^gate: gone$'
[[ "$(sent)" == 1 ]] && grep -q -- '--to c-207 --kind reject' "$T/send.log" && pass "7. the send-back is sent once" || fail "7. sends: $(cat "$T/send.log")"
[[ "$(tail -n 1 "$T/answers.log")" == "stack: $(master)" ]] && pass "7. a released entry is not stacked" || fail "7. $(tail -n 1 "$T/answers.log")"
tidy "7."

# 8. a graph that dies in each start
lane c-208 h.txt; H="$LANE"; : >"$T/runs.log"
play 'ask take; echo "STEP gate"; exit 1'
for i in 1 2 3; do graph LAND_TRAIN_GRAPH_STARTS=2; [[ "$grc" == 1 && "$out" == *"stopped before its end"* ]] || fail "8. start $i: rc $grc $(tail -n 2 <<<"$out")"; done
[[ "$(cut -d' ' -f1 "$T/runs.log" | uniq -c | awk '{ print $1 }' | paste -sd' ')" == "2 1" ]] && pass "8. 2 starts of one run, then a new one" || fail "8. runs: $(cat "$T/runs.log")"
tidy "8."
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
on_master "$H" && [[ ! -e "$T/lt/graph-run" ]] && pass "8. the switch off: the bash train lands it and drops the run" || fail "8. off: $(tail -n 3 <<<"$out")"

# 9. a wrong step, no graph
lane c-209 i.txt
play 'ask reboot now; echo "DONE landed"'; graph
[[ "$grc" == 1 ]] && has "9. an unknown step is refused" "the graph asked for the step 'reboot'" "$out"
play 'ask gate; echo "DONE landed"'; graph
[[ "$grc" == 1 ]] && has "9. a step without its arguments is refused" "the step 'gate' with 0 arguments" "$out"
graph LAND_TRAIN_GRAPH_CMD="$T/no-such-program"
[[ "$grc" == 1 ]] && has "9. a graph that cannot start" "the next pass resumes it" "$out"
tidy "9."

echo "---"
echo "spl-land-train-graph: $fails failure(s)"
exit $((fails > 0))
