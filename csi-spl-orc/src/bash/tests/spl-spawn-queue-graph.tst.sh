#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_spawn_queue_graph (SPL-9596, spec 150 3.4.3) on a stub hub,
#          briefs, lanes and issues from files, a git repo of its own.
#   1. the order inside a priority, RUNNING NOW, a count for a lower priority
#   2. a chain of three, a fork, an After: that names a slug, a done After:
#   3. a circle, a missing brief, an issue on hold, a room hold
#   4. every line at most 72 wide and plain ASCII, a long chain cut and resumed
#   5. an empty queue; a read that fails: one FATAL line, no graph
#   6. RED CONTROLS: the action with one part broken fails the case it breaks
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 WORK_WINDOW_FORCE=open SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
mkdir -p "$T/spool/asks" "$T/briefs"
g() { git -C "$T/repo" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
git init -q -b master "$T/repo" && g commit -q --allow-empty -m 'feat(orc, SPL-90): landed' && g update-ref refs/remotes/origin/master HEAD

# row <n> <prio> [After: target | -] [hub fields JSON]: queued row n, issue SPL-<n>, slug s<n>, its brief
pos=0
row() {
  pos=$((pos + 1))
  [[ "${3:-}" == - ]] || printf '# Lane brief: job %s\n%s\n' "$1" "${3:+After: $3}" >"$T/briefs/s$1.md"
  jq -n -c --arg n "$1" --argjson p "$2" --argjson pos "$pos" --argjson x "${4:-{\}}" '{ask_id: "0000\($n)-0000-4000-8000-000000000000", state: "queued", role: "orch",
    position: $pos, priority: $p, class: "feature", issue_key: "SPL-\($n)", placement: "claude:s\($n)", enqueued_at: "2026-12-01T00:00:00Z"} + $x'
}
{ row 12 2; row 11 2; row 21 2 SPL-12; row 22 2 SPL-21; row 23 2 SPL-22; row 24 2 s21; row 31 2 SPL-90; row 41 2 SPL-42; row 42 2 SPL-41
  row 51 2 -; row 52 2; row 53 2 '' '{"hold_reason":"no room: every box is past its load mark (ask 1234abcd)"}'
  row 61 3; for n in 71 72 73 74 75 76 77 78 79; do row "$n" 4 "SPL-$((n - 1))"; done; } | jq -s -c '{asks: .}' >"$T/asks"
echo '{"asks":[]}' >"$T/none"
echo '{"hub":"ok","lanes":[{"agent_id":"c-100","agent_box":"box-a","state":"live","issue_key":"SPL-70","scope":"Lane brief: x"},
  {"agent_id":"c-001","agent_box":"box-a","state":"live","issue_key":"unknown","scope":"role c-001"},{"agent_id":"c-101","agent_box":"box-b","state":"done","issue_key":"SPL-9"}]}' | jq -c . >"$T/lanes"
jq -n -c '{result: {issues: [range(1; 91) | {key: "SPL-\(.)", priority: 1, status: (if . == 52 then "onhold" else "todo" end), title: "Títle — of a job that is far too long to fit on one line of a phone \(.)"}]}}' >"$T/issues"
printf '#!/bin/bash\ncase " $* " in *" ask list "*) cat "$HUB_ASKS" ;; *) echo "{\\"lanes\\":[]}" ;; esac\n' >"$T/hub"; chmod +x "$T/hub"

# graph [VAR=value]...: the action (file $ACTION) on the stubs; sets out, rc
ACTION="$ROOT/src/bash/run/spl-spawn-queue-graph.func.sh"
graph() {
  out="$(env SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_AFTER_GIT_DIR="$T/repo" ASKS_HUB_CMD="$T/hub" HUB_ASKS="$T/asks" ASKS_FLEET=main ASKS_ENV=dev \
    ASKS_TENANT=t1 ASKS_DESK_BOX=box-a SPAWN_AFTER_LANES_CMD="cat $T/lanes" SPAWN_FILL_ISSUES_CMD="cat $T/issues" PROJ_PATH="$ROOT" APP_PATH="$ROOT/.." "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*" >&2; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-{asks-open,lane-map,spawn-queue}.func.sh "$1"; do source "$f"; done
    do_log() { echo "$*" >&2; }; do_spl_spawn_queue_graph' _ "$ACTION" 2>"$T/err")"; rc=$?
}
has() { grep -qxF -- "$1" <<<"$out"; }
order() { [[ "$(grep -oE '^ +[0-9]+\. SPL-[0-9]+' <<<"$out" | tr -s ' ' | tr -d '\n')" == " 1. SPL-12 2. SPL-11 3. SPL-31 4. SPL-53" ]]; }
fork() { has ' SPL-12 > SPL-21 -+-> SPL-22 > SPL-23' && has '                  +-> SPL-24'; }
circle() { has ' waits in a circle: SPL-41 > SPL-42 > SPL-41'; }
nobrief() { has ' SPL-51  brief not on this box'; }
narrow() { [[ -n "$out" ]] && ! LC_ALL=C grep -qE '^.{73}|[^ -~]' <<<"$out"; }
nograph() { (( rc == 1 )) && [[ -z "$out" ]] && (( $(grep -c . "$T/err") == 1 )) && grep -qF "FATAL the hub did not answer ($1)" "$T/err"; }
check() { local n="$1"; shift; if "$@"; then pass "$n"; else fail "$n (rc $rc): $out $(tail -3 "$T/err")"; fi; }

graph
check "1. the start order is the queue's, a done After: starts" order
check "1. RUNNING NOW: the live lane, no role seat, no done lane" test "$(sed -n '/^RUNNING/,/^P2/p' <<<"$out" | grep -c '^ P')" = 1
check "1. a lower priority is a count behind the higher one" has 'P3  1 CAN START, after the P2 that can start, in this order'
check "2. a chain of three and its fork, one follower by slug" fork
check "3. a circle ends" circle
check "3. a missing brief is no free job" nobrief
check "3. an issue on hold says so" has ' SPL-52  its issue is on hold'
check "3. a room hold keeps its place, in plain words" has ' SPL-53: no room now, CPU overflow'
check "4. 72 wide, ASCII" narrow
check "4. a long chain is cut" grep -qE '^ SPL-70 > .* > \.\.\.$' <<<"$out"
check "4. and resumed to its end" grep -qE '^ SPL-7[1-8] > .*SPL-79$' <<<"$out"
graph GRAPH_FULL=1; check "1. GRAPH_FULL=1 lists the lower priority" grep -qE '^ +1\. SPL-61 ' <<<"$out"
graph HUB_ASKS="$T/none"; check "5. an empty queue" has 'The queue is empty.'
graph HUB_ASKS="$T/gone"; check "5. the queue read fails" nograph "the queue"
graph SPAWN_AFTER_LANES_CMD=false; check "5. the lane map read fails" nograph "the lane map"
graph SPAWN_FILL_ISSUES_CMD=false; check "5. the issues read fails" nograph "the issues"

# red <what> <case> <sed script>: the broken copy must run and fail the case
red() {
  local real="$ACTION"
  sed "$3" "$real" >"$T/red.func.sh"; ACTION="$T/red.func.sh"; graph; ACTION="$real"
  if cmp -s "$real" "$T/red.func.sh"; then fail "6. RED CONTROL $1: nothing was planted"
  elif $2; then fail "6. RED CONTROL $1: not seen"; else pass "6. RED CONTROL: $1"; fi
}
red "no sort" order 's/| sort_by(.rank) as \$Q/| reverse as $Q/'
red "a done After: still waits" order "s/== free\\$'.t'\\*/== never/"
red "only the first follower" fork 's/ and (\$O\[.id\] | not)) | .id\];/ and ($O[.id] | not)) | .id][:1];/'
red "no circle check" circle 's/then .\[\$i\] = true//; s/(\[\]; .\[\$i\] = true)/XX/; s/({}; .\[\$i\] = true)/({}; .)/'
red "a missing brief is free" nobrief 's/why="brief not on this box"/:/'
red "no width cut" narrow 's/length < 72/length < 720/; s/cut(72)/cut(720)/g'
echo "spl-spawn-queue-graph: $fails failure(s)"
((fails == 0))
