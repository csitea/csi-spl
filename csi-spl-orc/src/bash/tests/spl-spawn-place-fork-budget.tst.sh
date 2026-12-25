#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fork cost of one do_spl_spawn_place tick per queued row
# (SPL-7555; c-543's SPL-7426 finding: one placer run cost ~2300 forks on sat,
# 3639..3718 fork events per tick there with ftrace, n=4). Counting shims for
# the commands the per-row passes used to exec sit first on PATH. One tick
# runs every hold pass (no room: the window ceiling is full) over a queue of
# 2 rows, then of 12; each row's brief carries a Topic: line, every other
# one an After: line on a key that has not landed. The extra execs for the
# 10 extra rows may be only:
#   1. no tail, sed, cut, awk or dirname per row: the brief lookup
#      (spl_spawn_place_brief_r), the After: read (spl_spawn_after_of_r) and
#      the topics of the pause read (spl_spawn_place_topics_r) are builtins,
#      and lane-issue.inc.sh is sourced once in the tick's shell, not once
#      per $(spl_spawn_after_state)
#   2. at most 1 jq per row (the pause read's one jq per row)
#   3. control: the shims count (a `tail` run under them is seen), and the
#      12-row tick holds the 6 After: rows (the passes ran)
# RED on the tree before SPL-7555: per extra row ~3 tail, ~3 sed, ~1 awk and
# ~4 jq, and per held row the lib's dirname.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }

shims="$T/shims"; mkdir -p "$shims"
CMDS=(tail sed cut awk dirname jq)
for b in "${CMDS[@]}"; do
  real="$(command -v "$b")" || { fail "no $b on PATH"; continue; }
  printf '#!/bin/sh\necho %s >>"$FORK_SHIM_LOG"\nexec %s "$@"\n' "$b" "$real" >"$shims/$b"
  chmod +x "$shims/$b"
done
# count LOG NAME: the lines of LOG that are NAME
count() { local n=0 l; while IFS= read -r l; do [[ "$l" == "$2" ]] && n=$((n + 1)); done <"$1"; echo "$n"; }

# 3. control first: a shim that does not count makes every 0 below a lie
: >"$T/ctl.log"
FORK_SHIM_LOG="$T/ctl.log" PATH="$shims:$PATH" tail -1 </dev/null >/dev/null
[[ "$(count "$T/ctl.log" tail)" == 1 ]] && pass "3 control: a tail run under the shims is counted" ||
  fail "3 control: the tail shim counted nothing: the check is blind"

# origin/master the After: keys are read on: one commit, no key landed
git init -q --bare "$T/app.git"
git clone -q "$T/app.git" "$T/app" 2>/dev/null
git -C "$T/app" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m "chore: init" &&
  git -C "$T/app" push -q origin HEAD:master 2>/dev/null && git -C "$T/app" fetch -q origin 2>/dev/null
# the hub: `ask list` answers HUB_ROWS; nothing else is asked of it while
# the ceiling is full
cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
[[ "$1 $2" == "ask list" ]] && { cat "$HUB_ROWS"; exit 0; }
echo "hub refused: bad_frame (400): unexpected $*" >&2; exit 1
STUB
printf '#!/usr/bin/env bash\necho 40\n' >"$T/windows"
printf '#!/usr/bin/env bash\necho "pick=box-desk reason=below its low mark"\n' >"$T/pick"
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": [], \\"topics\\": []}"\n' >"$T/lanes"
printf '#!/usr/bin/env bash\necho "issue-status\t$1\twip"\n' >"$T/issue"
# the hub's batch pause / archive read (spl_spawn_topics_state): every topic asked, none paused
cat >"$T/lanehub" <<'STUB'
#!/usr/bin/env bash
while (( $# )); do [[ "$1" == --topics ]] && { t="$2"; break; }; shift; done
jq -cn --arg t "${t:-}" '{lanes: [], topics: [$t | split(",")[] | select(length > 0) | {topic: .}]}'
STUB
printf '#!/usr/bin/env bash\n:\n' >"$T/send"
chmod +x "$T/lanehub" "$T/hub" "$T/windows" "$T/pick" "$T/lanes" "$T/issue" "$T/send"
mkdir -p "$T/spool/c-001/inbox" "$T/spool/dispatch" "$T/briefs"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"

# rows N: a hub answer of N queued rows, row i placed as claude:row-<i>, its
# brief with a Topic: line, an After: SPL-9001 line on every odd row
rows() {
  local i id
  for (( i = 1; i <= $1; i++ )); do
    printf -v id '%08x-0000-4000-8000-%012d' "$i" "$i"
    printf '# Lane brief: row %s\nIssue: SPL-%s\nTopic: 7c0de153-0000-4000-8000-%012d\n' "$i" "$((8000 + i))" "$i" >"$T/briefs/row-$i.md"
    (( i % 2 == 0 )) || printf 'After: SPL-9001\n' >>"$T/briefs/row-$i.md"
    jq -cn --arg id "$id" --arg p "claude:row-$i" --argjson n "$i" --argjson m "$1" \
      '{ask_id: $id, state: "queued", role: "orch", kind: "task", class: "feature", placement: $p, position: $n,
        queue_len: $m, writer_box: "box-desk", topic: "dispatch-7c0de153", enqueued_at: "2026-01-15T11:00:00Z"}'
  done | jq -s -c '{fleet: "main", asks: .}' >"$T/rows.json"
}

# tick N: one placer tick over N rows under the shims; its exec log in $T/tick-N.log
tick() {
  rm -rf "$T/spool/asks"; rows "$1"; : >"$T/tick-$1.log"
  # a steady tick: the 15-min read of dead prerequisites is not due
  mkdir -p "$T/spool/asks" && touch "$T/spool/asks/.place.after-alarm.check"
  # shellcheck disable=SC2016 # the action runs in the child shell
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk ASKS_HUB_CMD="$T/hub" HUB_ROWS="$T/rows.json" \
    SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 ASKS_HOLDER=c-001@box-desk SPAWN_QUEUE_SEND="$T/send" \
    ASKS_SEND="$T/send" SPAWN_PLACE_WINDOWS_CMD="$T/windows" SPAWN_PLACE_PICK_CMD="$T/pick" \
    SPAWN_PLACE_LAUNCH_CMD=false SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_WORKDIR="$T" SPOOL_AGENT_ID= \
    SPAWN_SHARE_LANES_CMD="$T/lanes" SPAWN_SHARE_DISPATCH=c-002@box-desk SPAWN_AFTER_LANES_CMD="$T/lanes" \
    SPAWN_SHARE_BANDS='{"refactor": [0, 100], "bug": [0, 100], "feature": [0, 100]}' RHYTHM_NOW=2026-01-15T12:00Z \
    TOKEN_BURN_STATE_DIR="$T/burn" SPAWN_PLACE_BURN_CMD=true LANE_HUB_CMD="$T/lanehub" \
    SPAWN_PLACE_LOAD_CMD="$T/lanes" SPAWN_AFTER_GIT_DIR="$T/app" \
    SPAWN_AFTER_FETCH=0 SPAWN_AFTER_ALARM_MIN=0 LI_HUB_STATUS_CMD="$T/issue" SPAWN_QUEUE_SHARE=0 \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" \
    FORK_SHIM_LOG="$T/tick-$1.log" PATH="$shims:$PATH" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    do_spl_spawn_place' >"$T/tick-$1.out" 2>&1
}

tick 2; tick 12
held="$(grep -c 'INFO hold: ask .* is waiting on SPL-9001' "$T/tick-12.out")"
[[ "$held" == 6 ]] && pass "3 control: the 12-row tick holds its 6 After: rows" ||
  { fail "3 control: the 12-row tick held $held After: rows, want 6: the passes did not run"; sed 's/^/    /' "$T/tick-12.out" | tail -20; }
extra=""
for b in tail sed cut awk dirname; do
  d=$(( $(count "$T/tick-12.log" "$b") - $(count "$T/tick-2.log" "$b") ))
  (( d <= 0 )) || extra+="$b +$d "
done
[[ -z "$extra" ]] && pass "1 no tail, sed, cut, awk or dirname per queued row" ||
  fail "1 10 more queued rows cost ${extra% } execs, want none (the per-row brief, After: and topic reads)"
j2="$(count "$T/tick-2.log" jq)" j12="$(count "$T/tick-12.log" jq)"
(( j12 - j2 <= 10 )) && pass "2 at most one jq per queued row ($j2 -> $j12 for 2 -> 12 rows)" ||
  fail "2 jq $j2 -> $j12 for 2 -> 12 rows: $(( (j12 - j2) / 10 )) per row, want at most 1"

[[ $fails -eq 0 ]] && echo "PASS: all spl-spawn-place-fork-budget.tst.sh assertions" || echo "FAIL: $fails spl-spawn-place-fork-budget.tst.sh assertion(s)"
exit $((fails > 0))
