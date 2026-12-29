#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_blocked_tick (spec 157 section 4.20, SPL-9994, part 1) lists
# the open BLOCKED reports and who should clear each. Fixed clock.
#   1. 5 h old: OVER 4 h; 1 h old: open; 2. for whom; 3. cleared, repeated, too
#   old, broadcast, with a RED CONTROL; 4. an unread source: FATAL, no list
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
NOW=1798500000; S="$T/spool"; B="$S/c-001"
mkdir -p "$S/dispatch" "$B/inbox" "$B/archive" "$T/old/src/bash/scripts"
echo "c-003@box-b 1" >"$S/dispatch/lease"; echo LEASE_ORCH=c-001 >"$S/dispatch/lease.conf"
l() { printf '{"agent_id":"%s","agent_box":"%s","issue_key":"%s","state":"live"}' "$@"; }
echo "{\"hub\":\"ok\",\"lanes\":[$(l c-010 box-a SPL-1),$(l c-011 box-a SPL-2),$(l c-012 box-b SPL-3),$(l c-003 box-b '')]}" >"$T/lanes"
echo '{"hub":"unreachable","lanes":[]}' >"$T/local"
# msg <hours ago> <from> <task> <kind> <body> [dir] [to]
msg() {
  local n; n="m$(find "$B" -name '*.json' | wc -l)"
  jq -n --arg i "$n" --arg ts "$(date -u -d "@$((NOW - $1 * 3600))" +%FT%TZ)" --arg f "$2" --arg t "$3" --arg k "$4" --arg b "$5" --arg to "${7:-c-001}" \
    '{v:1,msg_id:$i,task_id:$t,ts:$ts,from:$f,to:$to,kind:$k,body:$b}' >"$B/${6:-inbox}/$n.json"
}
run() { env SPOOL_ROOT="$S" SPOOL_BOX_TAG=box-a PROJ_PATH="$PROJ_ROOT" BLOCKED_TICK_NOW=$NOW LANES="$T/lanes" DIR="$PROJ_ROOT/src/bash/run" "$@" bash -c '
    do_log() { echo "$*"; }; source "$DIR/spl-blocked-tick.func.sh"; spl_reflection_lanes_read() { cat "$LANES"; }
    do_spl_blocked_tick' >"$T/out" 2>&1; }
reset() { find "${B:?}" -name '*.json' -delete; }
is() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want '$3', got '$2': $(cat "$T/out")"; fi; }

msg 1 c-010 t2 note 'BLOCKED BY c-012@box-b IN SPL-1, BECAUSE x'; msg 5 c-010 t1 note 'BLOCKED BY c-011 IN SPL-1, BECAUSE its part is not landed'; run
is "1. 5 h old is OVER 4 h and first, 1 h old is open" "$(cat "$T/out")" "- OVER 4 h: 5 h, for c-011@box-a (the report names it): c-010 on task t1: BLOCKED BY c-011 IN SPL-1, BECAUSE its part is not landed
- open: 1 h, for c-012@box-b (the report names it): c-010 on task t2: BLOCKED BY c-012@box-b IN SPL-1, BECAUSE x
OK blocked-tick: 2 open report(s), 1 over 4 h; nothing sent"

w() { reset; msg 5 "${3:-c-010}" a "${2:-note}" "$1"; run; sed -n 's/^- .*, for \([^ ]*\) (\([^)]*\)).*/\1 \2/p' "$T/out"; }
is "2. an issue: the lane that holds it" "$(w 'BLOCKED BY SPL-3 not on master IN SPL-1, BECAUSE x')" "c-012@box-b it holds SPL-3"
is "2. no owner found: the dispatch holder" "$(w '**BLOCKED BY** the box load **IN** SPL-1, **BECAUSE** x')" "c-003@box-b no live owner found: name one"
is "2. an agent that has ended: the dispatch holder" "$(w 'BLOCKED BY c-099 IN SPL-1, BECAUSE x')" "c-003@box-b no live owner found: name one"
is "2. a blocker with no such line: the dispatch holder" "$(w 'no key on this box' blocker)" "c-003@box-b no live owner found: name one"
is "2. a human is waited for: the dispatch holder" "$(w 'BLOCKED BY HUM-10 and c-011 IN SPL-1, BECAUSE x')" "c-003@box-b it waits for a human: put it in the next question to them"
is "2. the reporter has ended: the dispatch holder" "$(w 'BLOCKED BY c-011 IN SPL-9, BECAUSE x' note c-098)" "c-003@box-b c-098@box-a has ended: queue its work again or end its issue"

X='BLOCKED BY c-011 IN SPL-1, BECAUSE x'
count() { sed -n 's/^OK blocked-tick: \([0-9]*\) open.*/\1/p' "$T/out"; }
c() { reset; msg 9 c-010 t note "$X" archive; msg 6 "$1" t "$2" "$3"; run "${@:4}"; count; }
is "3. cleared by the reporter's words" "$(c c-010 note 'The block is cleared, going on')" 0
is "3. cleared by the reporter's result" "$(c c-010 result 'READY')" 0
is "3. cleared by another's RESOLVED" "$(c c-011 note 'RESOLVED: landed')" 0
is "3. not cleared by 'until it is resolved' or 'is not resolved'" "$(c c-010 note 'I wait until it is resolved. It is not resolved')" 1
is "3. reported twice: one report" "$(c c-010 blocker "$X")" 1
sed 's/^\( *\)del out\[key\]$/\1pass/' "$PROJ_ROOT/src/bash/scripts/blocked-tick.py" >"$T/old/src/bash/scripts/blocked-tick.py"
is "3. RED CONTROL: without the clearing a cleared report stays" "$(c c-011 note 'RESOLVED: landed' PROJ_PATH="$T/old")" 1
msg 5 c-010 t note "$X"; run; grep -q '^- OVER 4 h: 5 h' "$T/out" && pass "3. cleared and reported again: counts anew" || fail "3. anew: $(cat "$T/out")"
reset; msg 80 c-010 t note "$X"; msg 5 c-010 u blocker "$X" inbox ALL-0; run; is "3. over 72 h old, or a broadcast: none" "$(count)" 0

reset; msg 5 c-010 t note "$X"
for v in "LANES=$T/local" "LANES=$T/none" "SPOOL_ROOT=$T/none" BLOCKED_TICK_HOURS=0; do
  run "$v"; rc=$?; [[ $rc == 1 ]] && grep -q FATAL "$T/out" && ! grep -q '^- ' "$T/out" && pass "4. ${v%%=*} ${v##*[/=]}: rc 1, FATAL, no list" || fail "4. $v rc=$rc: $(cat "$T/out")"
done
echo '{broken' >"$B/inbox/bad.json"; run; [[ "$(count)" == 1 ]] && grep -q 'WARN.*1 message file' "$T/out" && pass "4. an unreadable message: a WARN, the rest is listed" || fail "4. bad: $(cat "$T/out")"

echo "---"
[[ $fails == 0 ]] && echo "spl-blocked-tick: all passed" || echo "spl-blocked-tick: $fails FAILED"
exit $((fails > 0))
