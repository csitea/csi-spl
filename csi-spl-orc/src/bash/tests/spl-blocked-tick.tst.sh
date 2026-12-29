#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_blocked_tick (spec 157 section 4.20, SPL-9994): one note for
# each BLOCKED report open for 4 h, to the agent it waits for. Fixed clock.
#   1. 5 h old: one note; a second run: none; 1 h old: none; RED CONTROL
#   2. who gets it; 3. cleared, repeated, too old, broadcast; 4. off, dry run,
#   a failed send, an unread source; 5. the cron script
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
NOW=1798500000; S="$T/spool"; B="$S/c-001"; ST="$T/state/s.json"
mkdir -p "$S/dispatch" "$B/inbox" "$B/archive"
echo "c-003@box-b 1" >"$S/dispatch/lease"; echo LEASE_ORCH=c-001 >"$S/dispatch/lease.conf"
l() { printf '{"agent_id":"%s","agent_box":"%s","issue_key":"%s","state":"live"}' "$@"; }
echo "{\"hub\":\"ok\",\"lanes\":[$(l c-010 box-a SPL-1),$(l c-011 box-a SPL-2),$(l c-012 box-b SPL-3),$(l c-003 box-b '')]}" >"$T/lanes"
echo '{"hub":"unreachable","lanes":[]}' >"$T/local"
printf '#!/bin/sh\n[ ! -e "%s/rc" ] || exit "$(cat "%s/rc")"\necho "$4 $*" | tr "\\n" " " >>"%s/sent"; echo >>"%s/sent"\n' "$T" "$T" "$T" "$T" >"$T/send.sh"
printf 'env: { box: { blocked_tick_enabled: true } }\n' >"$T/on.yaml"; printf 'env: { box: { blocked_tick_enabled: false } }\n' >"$T/off.yaml"
# msg <hours ago> <from> <task> <kind> <body> [dir] [to]
msg() {
  local n; n="m$(find "$B" -name '*.json' | wc -l)"
  jq -n --arg i "$n" --arg ts "$(date -u -d "@$((NOW - $1 * 3600))" +%FT%TZ)" --arg f "$2" --arg t "$3" --arg k "$4" --arg b "$5" --arg to "${7:-c-001}" \
    '{v:1,msg_id:$i,task_id:$t,ts:$ts,from:$f,to:$to,kind:$k,body:$b}' >"$B/${6:-inbox}/$n.json"
}
run() { env SPOOL_ROOT="$S" SPOOL_BOX_TAG=box-a PROJ_PATH="$PROJ_ROOT" BLOCKED_TICK_STATE="$ST" BLOCKED_TICK_NOW=$NOW BLOCKED_TICK_SEND="$T/send.sh" \
  BLOCKED_TICK_CNF="$T/on.yaml" DRY_RUN=0 LANES="$T/lanes" DIR="$PROJ_ROOT/src/bash/run" "$@" bash -c 'do_log() { echo "$*"; }
    spl_dry_run() { [[ "$DRY_RUN" == 1 ]]; }; source "$DIR/spl-blocked-tick.func.sh"; spl_reflection_lanes_read() { cat "$LANES"; }
    do_spl_blocked_tick' >"$T/out" 2>&1; }
reset() { rm -f "${T:?}/state/s.json" "${T:?}/sent" "${T:?}/rc"; find "${B:?}" -name '*.json' -delete; }
sent() { cat "$T/sent" 2>/dev/null | wc -l; }
to() { cut -d' ' -f1 "$T/sent" 2>/dev/null | sort | paste -sd' '; }
is() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want '$3', got '$2': $(cat "$T/out")"; fi; }

reset; msg 5 c-010 t1 note 'BLOCKED BY c-011 IN SPL-1, BECAUSE its part is not landed'; msg 1 c-010 t2 note 'BLOCKED BY c-012@box-b IN SPL-1, BECAUSE x'
run; is "1. a line 5 h old gives one note, a line 1 h old none" "$(to)" "c-011"
grep -q 'BLOCKED BY c-011 IN SPL-1, BECAUSE its part is not landed' "$T/sent" && pass "1. the note carries the line" || fail "1. note: $(cat "$T/sent")"
run; is "1. a second run gives none" "$(sent)" 1
rm -f "${ST:?}"; run; is "1. RED CONTROL: without the state the second run sends again" "$(sent)" 2

w() { reset; msg 5 c-010 a "${2:-note}" "$1"; run; to; }
is "2. an issue: the lane that holds it, on its box" "$(w 'BLOCKED BY SPL-3 not on master IN SPL-1, BECAUSE x')" "c-012@box-b"
is "2. no owner found: the dispatch holder" "$(w '**BLOCKED BY** the box load **IN** SPL-1, **BECAUSE** x')" "c-003@box-b"
is "2. an agent that has ended: the dispatch holder" "$(w 'BLOCKED BY c-099 IN SPL-1, BECAUSE x')" "c-003@box-b"
is "2. a blocker with no such line: the dispatch holder" "$(w 'no key on this box' blocker)" "c-003@box-b"
reset; msg 5 c-010 e note 'BLOCKED BY HUM-10 and c-011 IN SPL-1, BECAUSE x'; msg 5 c-098 f note 'BLOCKED BY c-011 IN SPL-9, BECAUSE x'; run
[[ "$(to)" == "c-003@box-b c-003@box-b" ]] && grep -q 'waits for a human' "$T/sent" && grep -q 'c-098@box-a has ended' "$T/sent" &&
  pass "2. a human is waited for, the reporter has ended: the dispatch holder, told why" || fail "2. human, ended: $(cat "$T/sent" "$T/out")"

X='BLOCKED BY c-011 IN SPL-1, BECAUSE x'
c() { reset; msg 9 c-010 t note "$X" archive; msg 6 "$1" t "$2" "$3"; run; sent; }
is "3. cleared by the reporter's words" "$(c c-010 note 'The block is cleared, going on')" 0
is "3. cleared by the reporter's result" "$(c c-010 result 'READY')" 0
is "3. cleared by another's RESOLVED" "$(c c-011 note 'RESOLVED: landed')" 0
is "3. not cleared by 'until it is resolved' or 'is not resolved'" "$(c c-010 note 'I wait until it is resolved. It is not resolved')" 1
is "3. reported twice, one note" "$(c c-010 blocker "$X")" 1
jq '.[] -= 21600' "$ST" >"$T/s" && cp "$T/s" "$ST"; msg 5 c-010 t note 'RESOLVED'; msg 4 c-010 t note "$X"
run; is "3. cleared after its note and reported again: a second note" "$(sent)" 2
reset; msg 80 c-010 t note "$X"; msg 5 c-010 u blocker "$X" inbox ALL-0; run; is "3. over 72 h old, or a broadcast: none" "$(sent)" 0

reset; msg 5 c-010 t note "$X"
run BLOCKED_TICK_CNF="$T/off.yaml"; rc=$?
[[ $rc == 0 && "$(sent)" == 0 ]] && grep -q 'off in the cnf' "$T/out" && pass "4. off: nothing sent, one line says why" || fail "4. off rc=$rc: $(cat "$T/out")"
run DRY_RUN=1 BLOCKED_TICK_CNF="$T/off.yaml"
[[ "$(sent)" == 0 && ! -e "$ST" ]] && grep -q '^- 5 h, to c-011, due' "$T/out" && pass "4. the dry run lists it, sends and writes nothing" || fail "4. dry: $(cat "$T/out")"
for v in "LANES=$T/local" "LANES=$T/none" "BLOCKED_TICK_CNF=$T/none" "SPOOL_ROOT=$T/none"; do
  run "$v"; rc=$?; [[ $rc == 1 && "$(sent)" == 0 ]] && grep -q FATAL "$T/out" && pass "4. ${v%%=*} ${v##*/}: rc 1, FATAL, no note" || fail "4. $v rc=$rc: $(cat "$T/out")"
done
echo 13 >"$T/rc"; run; rc=$?; [[ $rc == 1 && ! -e "$ST" ]] && grep -q 'WARN.*rc 13' "$T/out" && pass "4. a refused send: rc 1, WARN, not marked as told" || fail "4. refused rc=$rc: $(cat "$T/out")"
echo 5 >"$T/rc"; run; rm -f "${T:?}/rc"; run; is "4. rc 5 is delivered: told once, not again" "$(sent)" 0
echo '{broken' >"$ST"; run; rc=$?; [[ $rc == 1 && "$(sent)" == 0 ]] && pass "4. a broken state file: rc 1, no note" || fail "4. state rc=$rc: $(cat "$T/out")"

mkdir -p "$T/x-wt/o/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/blocked-tick-cron.sh" "$T/x-wt/o/src/bash/scripts/"
printf '#!/bin/sh\necho "OK blocked-tick $2 DRY_RUN=$DRY_RUN"; exit 1\n' >"$T/x-wt/o/run"; chmod +x "$T/x-wt/o/run"
bash "$T/x-wt/o/src/bash/scripts/blocked-tick-cron.sh" >"$T/out"; is "5. the cron script refuses a worktree" "$?" 2
BLOCKED_TICK_ALLOW_WORKTREE=1 bash "$T/x-wt/o/src/bash/scripts/blocked-tick-cron.sh" >"$T/out"; rc=$?
[[ $rc == 1 ]] && grep -q 'do_spl_blocked_tick DRY_RUN=0' "$T/out" && grep -q 'WARN.*rc=1' "$T/out" && pass "5. it runs live and passes a failure on" || fail "5. rc=$rc: $(cat "$T/out")"

echo "---"
[[ $fails == 0 ]] && echo "spl-blocked-tick: all passed" || echo "spl-blocked-tick: $fails FAILED"
exit $((fails > 0))
