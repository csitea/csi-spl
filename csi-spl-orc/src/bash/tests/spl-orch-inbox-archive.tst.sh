#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the orchestrator's inbox is cleaned by a timer (SPL-9997, spec 157
# section 4.22). do_spl_orch_inbox through ./run on a sandbox spool root, a
# stub hub and a fixed clock.
# 1-3 what goes, what stays, the count line; 4-5 the cron form's switch and
# box rule; 6 an archive that takes no file, or has one of that name, a broken
# message file; 7 the manifest row and the cnf.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
NOW=1798545600 # 2026-12-29T12:00:00Z
IN="$T/spool/c-001/inbox" AR="$T/spool/c-001/archive"
mkdir -p "$T/spool/dispatch" "$T/spool/asks"

printf '#!/bin/sh\ncat "%s/asks.json"\n' "$T" >"$T/hub"; chmod +x "$T/hub"
jq -n '{asks: [["ask-done", "done"], ["ask-open", "open"]] | map({ask_id: .[0], state: .[1], kind: "task", role: "orch", from: "c-009@box-a",
  topic: "t", summary: "s", created_at: "2026-12-29T01:00:00Z"})}' >"$T/asks.json"
msg() { # <id> <hh:mm> <kind> <from> <task> <body>
  jq -n --arg i "$1" --arg t "2026-12-29T$2:00Z" --arg k "$3" --arg f "$4" --arg s "$5" --arg b "$6" \
    '{v: 1, msg_id: $i, ts: $t, kind: $k, from: $f, to: "c-001", task_id: $s, body: $b}' >"$IN/$1.json"
}
seed() {
  rm -rf "$IN" "$AR"; mkdir -p "$IN"
  local p='Scheduled prompt (box cron'
  msg prompt-old 08:13 task c-001 orch-2h "$p orch-prompt-tick, every 2 h): doc"
  msg prompt-new 10:13 task c-001 orch-2h "$p orch-prompt-tick, every 2 h): doc"
  msg prompt-other 07:00 task c-001 other "$p other-row, daily): doc"
  msg ask-open 06:13 task c-001 orch-2h "$p orch-prompt-tick, every 2 h): doc"
  msg ask-done 09:00 task c-009 t "a closed ask"
  msg task-untracked 02:00 task c-009 t "do this"
  msg blocker 02:00 blocker c-009 t "BLOCKED BY x"
  msg human 02:00 msg HUM-10 t "a human post"
  msg note-old 10:59 note c-009 t "fyi"
  msg note-young 11:30 note c-009 t "fyi"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"
  echo "c-001@box-a $((NOW - 30))" >"$T/spool/dispatch/lease.orch"
  cnf true
}
cnf() { printf 'env: {box: {orch_inbox_archive: {enabled: %s}}}\n' "$1" >"$T/cnf.yaml"; }
inbox() {
  (cd "$PROJ_ROOT" && env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a SPOOL_AGENT_ID='' SPOOL_ORCHESTRATOR_ID=c-001 \
    SPOOL_FLEET_RELAY=0 ASKS_HUB_CMD="$T/hub" ORCH_INBOX_NOW="$NOW" ORCH_INBOX_CNF="$T/cnf.yaml" \
    ORCH_INBOX_ARCHIVE=1 "$@" ./run -a do_spl_orch_inbox 2>&1)
}
has() { local d="$1" f; shift; for f in "$@"; do [ -f "$d/$f.json" ] || return 1; done; }
count() { find "$1" -name '*.json' 2>/dev/null | wc -l; }

seed; out="$(inbox)"; rc=$?
[ "$rc" = 0 ] && has "$AR" prompt-old && has "$IN" prompt-new prompt-other &&
  pass "1. the older scheduled prompt is archived, the newer and the other cron's stay" || fail "1. (rc=$rc, inbox: $(ls "$IN")): $out"
has "$IN" human && pass "2. a human's old post stays" || fail "2. the human's post left the inbox"
has "$IN" blocker task-untracked ask-open note-young && has "$AR" note-old ask-done &&
  pass "2. a blocker, an untracked task, an open ask, a young note stay; an old note, a closed ask go" || fail "2. inbox: $(ls "$IN")"
[ "$(count "$AR")/$(count "$IN")" = 3/7 ] &&
  grep -q 'OK archived 3 handled message(s): 1 FYI, 1 closed ask(s), 1 older scheduled prompt(s); 7 left' <<<"$out" &&
  pass "3. nothing is deleted, one line has the counts" || fail "3. $(count "$AR") + $(count "$IN"): $out"
out="$(inbox)"; grep -q 'OK archived 0 .*; 7 left' <<<"$out" && pass "3. a second run moves nothing" || fail "3. second run: $out"

seed; msg question 02:00 question c-009 t "which one?"; msg ask-done 09:00 question c-009 t "a closed ask"; out="$(inbox)"
has "$IN" question && has "$AR" ask-done note-old && pass "3. an old question stays, one whose ask is closed goes" || fail "3. question: $out"

quiet() { # <name> <rc> <line> [env]...
  local name="$1" want="$2" line="$3"; shift 3
  out="$(inbox ORCH_INBOX_CRON=1 "$@")"; rc=$?
  [ "$rc" = "$want" ] && [ "$(count "$IN")" = 10 ] && [ "$(grep -c 'orch-inbox:' <<<"$out")" = 1 ] && grep -q "$line" <<<"$out" &&
    pass "4. $name: nothing moves, one line says why" || fail "4. $name (rc=$rc, $(count "$IN") left): $out"
}
seed; cnf false; quiet "off in the cnf" 0 'INFO orch-inbox: off in the cnf'
cnf null; quiet "no switch in the cnf" 1 'FATAL orch-inbox: .* must be true or false'
cnf true; quiet "another box" 0 'the orchestrator is c-001@box-a, not on box-b' SPOOL_DESK_BOX=box-b
echo "c-001@box-a $((NOW - 181))" >"$T/spool/dispatch/lease.orch"; quiet "a stale lease" 0 'older than 180s'
echo "none@unreachable $NOW" >"$T/spool/dispatch/lease.orch"; quiet "nobody holds the role" 0 'names no orchestrator'
rm "$T/spool/dispatch/lease.orch"; quiet "no lease" 0 'names no orchestrator'

seed; sed -i 's/c-001/c-002/' "$T/spool/dispatch/lease.conf"; out="$(inbox ORCH_INBOX_CRON=1)"; rc=$?
[ "$rc" = 0 ] && [ "$(count "$AR")" = 3 ] && pass "5. on, on the holder's box: the lease holder's inbox is cleaned" || fail "5. (rc=$rc): $out"

seed; mkdir -p "$T/bin"; printf '#!/bin/sh\necho "mv: No space left on device" >&2; exit 1\n' >"$T/bin/mv"; chmod +x "$T/bin/mv"
out="$(inbox PATH="$T/bin:$PATH")"; rc=$?
[ "$rc" != 0 ] && [ "$(count "$IN")" = 10 ] && grep -q 'WARN orch-inbox: .*No space left' <<<"$out" && grep -q 'FATAL orch-inbox: 3 handled message(s) could not be moved' <<<"$out" &&
  pass "6. an archive that takes no file: a failed run, the messages stay" || fail "6. (rc=$rc): $out"

printf '#!/bin/sh\nexit 0\n' >"$T/bin/mv"; out="$(inbox PATH="$T/bin:$PATH")"; rc=$?
[ "$rc" != 0 ] && [ "$(count "$IN")" = 10 ] && grep -q 'OK archived 0 ' <<<"$out" && grep -q 'FATAL orch-inbox: 3 handled' <<<"$out" &&
  pass "6. a mv that answers 0 and moves nothing is a failed move" || fail "6. mv answers 0 (rc=$rc): $out"

seed; mkdir -p "$AR"; echo first >"$AR/note-old.json"; out="$(inbox)"; rc=$?
[ "$rc" != 0 ] && [ "$(cat "$AR/note-old.json")" = first ] && has "$IN" note-old && has "$AR" ask-done prompt-old &&
  grep -q 'OK archived 2 handled message(s): 0 FYI' <<<"$out" && [ "$(grep -c 'WARN orch-inbox: note-old.json is already in archive/' <<<"$out")" = 1 ] &&
  pass "6. a file of that name in archive/ is not written over: the message stays, a WARN names it, the run fails" || fail "6. same name (rc=$rc): $out"

broken() { # <name> <content>
  seed; printf '%s' "$2" >"$IN/broken.json"; out="$(inbox)"
  [ -f "$IN/broken.json" ] && has "$IN" prompt-new prompt-other ask-open task-untracked blocker human note-young &&
    [ $(($(count "$IN") + $(count "$AR"))) = 11 ] && grep -qE 'WARN orch-inbox: only [0-9]+ of 11 messages .*: broken\.json$' <<<"$out" &&
    pass "6. $1 stays, a WARN names it, nothing else moves by mistake" || fail "6. $1: $out"
}
broken "a broken message file" '{broken'
broken "an empty message file" ''

grep -qE '^orch-inbox-archive +\| 27 \* \* \* \* +\| src/bash/scripts/orch-inbox-archive-cron.sh +\| orch-inbox-archive/cron.log +\| +\| desk$' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  [ -x "$PROJ_ROOT/src/bash/scripts/orch-inbox-archive-cron.sh" ] && pass "7. the manifest row runs the cron script hourly" || fail "7. manifest row"
[ "$(yq -r '.env.box.orch_inbox_archive.enabled' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" = false ] && pass "7. the cnf ships it off" || fail "7. cnf"

[ "$fails" -eq 0 ] && { echo "OK spl-orch-inbox-archive"; exit 0; }
echo "FAILED: $fails"; exit 1
