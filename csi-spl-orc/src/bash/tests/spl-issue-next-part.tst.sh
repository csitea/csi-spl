#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_next_part (spec 157 section 4.17, SPL-9829) names a wip
# issue whose part landed and whose next part nobody queued, to the holder only.
#   1. of 7 wip issues only SPL-1 is seen: SPL-2 has a live lane, SPL-3 a queued
#      ask, SPL-4 a waiting review commit, SPL-5 no commit, SPL-6 is an epic,
#      SPL-7 a seat. SPL-1's own review branch, landed under another sha, does
#      not hide it. Red control: the judge without the landed filter hides it
#   2. first seen: no note; 1 h: none; 2 h: one note with SPL-1 alone; the next
#      run: none; 24 h after the note: one more
#   3. a lane in between, or a gap between runs over the 2 h, restarts the clock
#   4. the lane map LOCAL-ONLY, the ask book or the issues unread, or a failed
#      fetch: rc 1, one FATAL line, no note, the state as it was. Control: the
#      same moment with all read sends the note
#   5. DRY_RUN=1 sends nothing and writes no state; a failed send keeps the state
#   6. another box's holder: nothing
#   7. the cron script refuses a worktree and takes DRY_RUN from lease.conf
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
RUN="$PROJ_ROOT/src/bash/run"
T0="$(date +%s)"; H=3600

mkdir -p "$T/spool/dispatch"
echo "c-003@box-a 1793464017" >"$T/spool/dispatch/lease"
printf 'LEASE_ORCH=c-001\nLEASE_ENV=dev\nLEASE_TENANT=t1\n' >"$T/spool/dispatch/lease.conf"

# --- the fixture: a bare origin, and a clone the action reads ---
g() { git -c user.name='FirstName LastName' -c user.email=dev@example.com -C "$T/work" "$@"; }
ci() { GIT_AUTHOR_DATE="@$((T0 - $1 * H)) +0000" GIT_COMMITTER_DATE="@$((T0 - $1 * H)) +0000" g commit -q --allow-empty -m "$2"; }
git init -q --bare "$T/origin.git"; git init -q -b master "$T/work"; g remote add origin "$T/origin.git"
ci 9 'feat: base'; g push -q origin master
g checkout -q -b r1 && ci 6 'feat(orc, SPL-1): part 1 of 2' && g push -q origin r1:review/c-1
g checkout -q -b r4 master && ci 5 'feat(orc, SPL-4): part 2 waits for its review' && g push -q origin r4:review/c-4
g checkout -q master && ci 5 'feat(orc, SPL-1): part 1 of 2'
for k in 2 3 4 6 7; do ci 5 "feat(orc, SPL-$k): part 1"; done
g push -q origin master
git clone -q "$T/origin.git" "$T/clone"

i() { printf '{"key":"SPL-%s","status":"wip","kind":"%s","title":"%s"}' "$1" "${3:-issue}" "$2"; }
echo "{\"issues\":[$(i 1 'ten parts'),$(i 2 'has a lane'),$(i 3 'has an ask'),$(i 4 'has a review'),$(i 5 'no commit'),$(i 6 'an epic' epic),$(i 7 'Seat brief: a seat')]}" >"$T/issues.json"
echo '{"hub":"ok","lanes":[{"state":"live","issue_key":"SPL-2"}]}' >"$T/lanes.json"
echo '{"hub":"ok","lanes":[{"state":"live","issue_key":"SPL-2"},{"state":"live","issue_key":"SPL-1"}]}' >"$T/lanes1.json"
echo '{"hub":"unreachable","lanes":[]}' >"$T/lanes-local.json"
echo '{"hub":"ok","asks":[{"state":"queued","summary":"SPL-3 part 2"},{"state":"done","summary":"SPL-1 part 1"}]}' >"$T/asks.json"
printf '#!/bin/sh\n[ ! -e "%s/send-fails" ] || exit 1\nprintf "%%s\\n" "$@" >>"%s/sent"\necho NOTE >>"%s/notes"\n' "$T" "$T" "$T" >"$T/send.sh"

ST="$T/state.tsv"
# run <seconds after T0> [VAR=value]...: one run; the state's mtime is its moment.
run() {
  local at=$((T0 + $1)) rc; shift
  env SPOOL_ROOT="$T/spool" SPOOL_BOX_TAG=box-a PROJ_PATH="$PROJ_ROOT" REFLECTION_REPO="$T/clone" NEXT_PART_STATE="$ST" \
    NEXT_PART_NOW="$at" NEXT_PART_SEND="$T/send.sh" DRY_RUN=0 LANES="$T/lanes.json" ASKS="$T/asks.json" ISSUES="$T/issues.json" DIR="$RUN" "$@" \
    bash -c 'do_log() { echo "$*"; }; spl_dry_run() { [[ "${DRY_RUN:-1}" == 1 ]]; }
      source "$DIR/spl-issue-next-part.func.sh"
      spl_reflection_wip_read() { cat "$ISSUES"; }
      spl_reflection_lanes_read() { cat "$LANES"; }
      spl_reflection_asks_read() { cat "$ASKS"; }
      do_spl_issue_next_part' >"$T/out" 2>&1
  rc=$?
  [[ ! -e "$ST" ]] || touch -d "@$at" "$ST"
  return $rc
}
reset() { rm -f "$ST" "$T/sent" "$T/notes" "$T/send-fails"; }
notes() { cat "$T/notes" 2>/dev/null | wc -l; }
keys() { grep -oE '^- SPL-[0-9]+' "$1" 2>/dev/null | tr '\n' ' '; }

# --- 1. who is seen ---
reset; run 0 DRY_RUN=1; rc=$?
[[ $rc == 0 && "$(keys "$T/out")" == "- SPL-1 " ]] && pass "1. only SPL-1 is seen: a lane, an ask, a waiting review, no commit, an epic and a seat are left out" || fail "1. rc=$rc: $(cat "$T/out")"
mkdir -p "$T/old" && cp "$RUN"/*.func.sh "$T/old/"
sed -i 's/ if head(s) not in landed\]/]/' "$T/old/spl-reflection-gather.func.sh"
run 0 DRY_RUN=1 DIR="$T/old"
! cmp -s "$RUN/spl-reflection-gather.func.sh" "$T/old/spl-reflection-gather.func.sh" && grep -q '^OK next-part' "$T/out" && [[ -z "$(keys "$T/out")" ]] &&
  pass "1. red control: without the landed filter SPL-1's own landed review branch hides it" || fail "1. red control: $(cat "$T/out")"

# --- 2. the 2 hours, one note, once in 24 h ---
reset; run 0; a="$(notes)"; run $((1 * H)); b="$(notes)"; run $((2 * H)); c="$(notes)"
[[ "$a$b$c" == 001 && "$(keys "$T/sent")" == "- SPL-1 " ]] && pass "2. no note at 0 h and 1 h, one at 2 h, with SPL-1 alone" || fail "2. notes $a $b $c: $(cat "$T/sent" "$T/out" 2>/dev/null)"
[[ "$(grep -A1 -xF -- --to "$T/sent")" == $'--to\nc-003@box-a' && "$(grep -A1 -xF -- --kind "$T/sent")" == $'--kind\nnote' ]] &&
  pass "2. it is a spool note to the dispatch lease holder" || fail "2. to: $(cat "$T/sent")"
for ((h = 3; h <= 25; h++)); do run $((h * H)); done; a="$(notes)"; run $((26 * H))
[[ "$a" == 1 && "$(notes)" == 2 ]] && pass "2. no second note for 24 h, then one more" || fail "2. day: $a then $(notes)"

# --- 3. what restarts the clock ---
reset; run 0; run $H LANES="$T/lanes1.json"; run $((2 * H)); a="$(notes)"; run $((4 * H))
[[ "$a" == 0 && "$(notes)" == 1 ]] && pass "3. a live lane at 1 h restarts the clock: none at 2 h, one at 4 h" || fail "3. lane: $a, $(notes)"
reset; run 0; run $((5 * H))
[[ "$(notes)" == 0 ]] && pass "3. a 5 h gap between two runs is not 2 h observed: no note" || fail "3. gap: $(cat "$T/out")"

# --- 4. a source that cannot be read ---
: >"$T/empty"
for v in "LANES=$T/lanes-local.json" "LANES=$T/empty" "ASKS=$T/empty" "ISSUES=$T/empty" "REFLECTION_REPO=$T/none"; do
  reset; run 0; run $H; cp "$ST" "$T/before"
  run $((2 * H)) "$v"; rc=$?
  [[ $rc == 1 && "$(grep -c FATAL "$T/out")" == 1 && "$(notes)" == 0 ]] && cmp -s "$ST" "$T/before" &&
    pass "4. ${v##*/} (${v%%=*}): rc 1, one FATAL line, no note, the state as it was" || fail "4. $v rc=$rc: $(cat "$T/out")"
done
run $((2 * H)); [[ "$(notes)" == 1 ]] && pass "4. control: the same moment with every source read sends the note" || fail "4. control: $(cat "$T/out")"

# --- 5. dry run, failed send ---
reset; run 0; run $H; cp "$ST" "$T/before"; run $((2 * H)) DRY_RUN=1
[[ "$(notes)" == 0 ]] && cmp -s "$ST" "$T/before" && grep -q 'SPL-1: .* seen so for 120 min' "$T/out" && pass "5. DRY_RUN=1 lists SPL-1, sends nothing, writes no state" || fail "5. dry: $(cat "$T/out")"
touch "$T/send-fails"; run $((2 * H)); rc=$?; rm -f "$T/send-fails"
[[ $rc == 1 ]] && cmp -s "$ST" "$T/before" && run $((2 * H)) && [[ "$(notes)" == 1 ]] && pass "5. a failed send: rc 1, the state kept, the next run sends it" || fail "5. send rc=$rc: $(cat "$T/out")"

# --- 6. the holder's box only ---
reset; run 0 SPOOL_BOX_TAG=box-b; rc=$?
[[ $rc == 0 && ! -e "$ST" ]] && grep -q 'not on this box' "$T/out" && pass "6. the holder is on another box: nothing" || fail "6. rc=$rc: $(cat "$T/out")"

# --- 7. the cron script ---
mkdir -p "$T/x-wt/orc/src/bash/scripts" && cp "$PROJ_ROOT/src/bash/scripts/issue-next-part-cron.sh" "$T/x-wt/orc/src/bash/scripts/"
printf '#!/bin/sh\necho "OK next-part ran $2 DRY_RUN=$DRY_RUN"\n' >"$T/x-wt/orc/run"; chmod +x "$T/x-wt/orc/run"
cron() { env SPOOL_ROOT="$T/spool" "$@" bash "$T/x-wt/orc/src/bash/scripts/issue-next-part-cron.sh"; }
got="$(cron A=1)"; rc=$?
[[ $rc == 2 ]] && grep -q FATAL <<<"$got" && pass "7. the cron script refuses a worktree" || fail "7. rc=$rc: $got"
got="$(cron NEXT_PART_ALLOW_WORKTREE=1)"; echo NEXT_PART_DRY_RUN=0 >>"$T/spool/dispatch/lease.conf"; got+="$(cron NEXT_PART_ALLOW_WORKTREE=1)"
[[ "$got" == *"do_spl_issue_next_part DRY_RUN=1"*"do_spl_issue_next_part DRY_RUN=0"* ]] && pass "7. DRY_RUN=1 by default, 0 with NEXT_PART_DRY_RUN=0 in lease.conf" || fail "7. dry: $got"

echo "---"
[[ $fails == 0 ]] && echo "spl-issue-next-part: all passed" || echo "spl-issue-next-part: $fails FAILED"
exit $((fails > 0))
