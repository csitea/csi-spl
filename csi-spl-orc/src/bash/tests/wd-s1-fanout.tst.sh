#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8281. On 2026-12-16 19:22Z one owner-order broadcast went to
#          69 lanes as kind=task (one send per lane: the same sender, task id
#          and body), and the box watchdog's S1 took over 11 lanes of one box
#          for it, 19:26-19:30Z ("unread 241-418 s"), lanes that were paused
#          or waiting, not stuck (n=11). S1 now skips a fan-out copy: the
#          gather (spl_wd_fanout, spl-wd-fanout.func.sh) lists an inbox job
#          whose sender, name slug, kind, task_id, body and files are in the
#          inbox or archive of WD_S1_FANOUT_MIN (5) or more agents of the
#          box, stamped within WD_S1_FANOUT_WINDOW s. The tick level
#          (a real do_spl_watchdog tick) is case 15 of wd-situations.tst.sh.
#   1. the key: <from> <slug> from msg.Filename names; a slug that ends in
#      "-" (32-char cut); an .age.json or a hand-made name gives none
#   2. the count: distinct agents, inbox and archive, <id>@<box> = <id>;
#      a copy with another task_id or another sender is not counted
#   3. the gather's fanout file: 5 copies listed; controls: alone, 4 copies,
#      a copy not yet waiting (60 s), a note, WD_S1_FANOUT_MIN=0
#   4. the cache: one scan per message for WD_S1_FANOUT_TTL s, then a recount
#   5. s1.sh: the broadcast copy alone is no HIT; control: a task to the lane
#      alone beside it still hits, and names that task
#   6. R7 W1: one sender, one slug (a fixed 32-char opening), one long-lived
#      task_id, 5 different one-lane bodies on 5 agents: not a broadcast,
#      the last one (c-960 alone, 1800 s unread) still hits
#   7. R7 W2: each new verdict deletes the expired ones: 51 stale cache files
#      leave 1 file (the new verdict); a fresh one is kept
#   8. R7 r6 W1: a kind=task to c-970 alone beside 4 kind=note copies of the
#      same text is not a broadcast: S1 still hits (age=1800)
#   9. R7 r6 W1: 5 tasks, one body, 5 different files: 1 copy each
#  10. R7 r6 N1: one body sent singly on 5 different days: 1 copy; control:
#      5 sends 480 s apart at most (inside the 900 s window): 5
#  11. R7 r7 W1: 5 recipients of one broadcast, one tick: ONE scan, each 5;
#      after the TTL one rescan; a recipient stamped 1200 s later shares the
#      cached scan yet counts only the copies within 900 s of its own stamp
#  12. R7 r7 N1: 5 messages equal but for accepts (or ref_task_id): 1 copy
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="$PROJ_ROOT/src/bash/features/watchdog/situations"
# shellcheck source=../run/spl-wd-fanout.func.sh
source "$PROJ_ROOT/src/bash/run/spl-wd-fanout.func.sh"
T0=1800000000
S="$T/spool"; export SPOOL_ROOT="$S"
TASK=0ed4ee43-b483-5346-8872-04324ae7d2a4
NAME=20270115T075610Z--c-001@box2--owner-order-rebase-every-5-min
# put <dir> <frag> [task] [name] [body] [extra json]: one copy, 250 s old
put() {
  local f="$S/$1/${4:-$NAME}-$2.json" from="c-001@box2"
  [[ -n "${4:-}" ]] && from="$(sed -E 's/^[0-9T]+Z--//; s/--.*//' <<<"$4")"
  mkdir -p "$S/$1"
  jq -n --arg to "${1%%/*}" --arg t "${3:-$TASK}" --arg fr "$from" --arg b "${5:-OWNER ORDER: rebase every 5 min}" --argjson x "${6:-null}" '{v: 1, kind: "task", from: $fr, to: $to, task_id: $t, body: $b} + ($x // {})' > "$f"
  touch -d "@$((T0 - 250))" "$f"
}
gather() {  # gather <id>: <ctx>/inbox as spl_wd_inbox writes it, then the fanout file
  C="$T/ctx/$1"; rm -rf "$C"; mkdir -p "$C"; echo "$T0" > "$C/now"
  find "$S/$1/inbox" -maxdepth 1 -name '*.json' -printf '%T@ %f\n' 2>/dev/null | sed 's/\.[0-9]* / /' |
    while read -r t f; do echo "$t $f $(jq -r '"\(.kind) \(.from)"' "$S/$1/inbox/$f")"; done > "$C/inbox"
  spl_wd_fanout "$1" "$C" "$T0"
}

# 1. the key
[[ "$(spl_wd_fanout_key "/x/$NAME-a0000001.json")" == "c-001@box2 owner-order-rebase-every-5-min" ]] &&
  pass "1 the key: from with @box, slug" || fail "1 key: $(spl_wd_fanout_key "/x/$NAME-a0000001.json")"
[[ "$(spl_wd_fanout_key 20261216T192208Z--c-001@bx2--owner-order-hum-10-bx2-terminal--9560cae6.json)" == "c-001@bx2 owner-order-hum-10-bx2-terminal-" ]] &&
  pass "1 the key of a slug cut on a dash (the 2026-12-16 file name)" || fail "1 cut slug: $(spl_wd_fanout_key 20261216T192208Z--c-001@bx2--owner-order-hum-10-bx2-terminal--9560cae6.json)"
[[ -z "$(spl_wd_fanout_key 20261216T192208Z--c-001--a1b2c3d4.age.json)$(spl_wd_fanout_key m1.json)" ]] &&
  pass "1 an .age.json or a hand-made name has no key" || fail "1 no key"

# 2. the count
put c-940/inbox a0000001; put c-941/inbox a0000002; put c-942/archive a0000003
put c-943/inbox a0000004; put c-943@box1/archive a0000005
put c-945/inbox a0000006 11111111-1111-5111-8111-111111111111
put c-946/inbox a0000007 "$TASK" 20270115T075610Z--c-002--owner-order-rebase-every-5-min
n="$(spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" "$T0")"
[[ "$n" == 4 ]] && pass "2 4 agents: inbox + archive, c-943 and c-943@box1 once, another task id or sender not counted" || fail "2 count: $n"

# 3. the gather's fanout file
put c-944/archive a0000008
gather c-940
[[ "$(cat "$C/fanout")" == "$NAME-a0000001.json 5" ]] && pass "3 5 agents hold it: listed in fanout" || fail "3 fanout: $(cat "$C/fanout")"
WD_S1_FANOUT_MIN=6 gather c-940
[[ ! -s "$C/fanout" ]] && pass "3 control: WD_S1_FANOUT_MIN=6, 5 agents: not listed" || fail "3 min 6: $(cat "$C/fanout")"
WD_S1_FANOUT_MIN=0 gather c-940
[[ ! -s "$C/fanout" ]] && pass "3 control: WD_S1_FANOUT_MIN=0 turns the skip off" || fail "3 off: $(cat "$C/fanout")"
put c-950/inbox b0000001 "$TASK" 20270115T075610Z--c-002--go-c-950-r7-pass
gather c-950
[[ ! -s "$C/fanout" ]] && pass "3 control: a task to c-950 alone: not listed" || fail "3 alone: $(cat "$C/fanout")"
touch -d "@$((T0 - 60))" "$S/c-940/inbox/$NAME-a0000001.json"; gather c-940
[[ ! -s "$C/fanout" ]] && pass "3 a copy waiting 60 s only is not looked at" || fail "3 young: $(cat "$C/fanout")"
touch -d "@$((T0 - 250))" "$S/c-940/inbox/$NAME-a0000001.json"
jq '.kind = "note"' "$S/c-940/inbox/$NAME-a0000001.json" > "$T/n.json" && cp "$T/n.json" "$S/c-940/inbox/$NAME-a0000001.json"
touch -d "@$((T0 - 250))" "$S/c-940/inbox/$NAME-a0000001.json"; gather c-940
[[ ! -s "$C/fanout" ]] && pass "3 a note is not looked at (S1 skips it already)" || fail "3 note: $(cat "$C/fanout")"
jq '.kind = "task"' "$S/c-940/inbox/$NAME-a0000001.json" > "$T/n.json" && cp "$T/n.json" "$S/c-940/inbox/$NAME-a0000001.json"
touch -d "@$((T0 - 250))" "$S/c-940/inbox/$NAME-a0000001.json"

# 4. the cache: one scan per message for WD_S1_FANOUT_TTL s
export WD_DIR="$T/wd"
[[ "$(spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" "$T0")" == 5 ]] || fail "4 first count"
rm -rf "$S/c-941" "$S/c-942" "$S/c-943"
[[ "$(spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" $((T0 + 299)))" == 5 ]] && pass "4 within 300 s the cached verdict is read (copies gone, still 5)" || fail "4 cache"
[[ "$(spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" $((T0 + 300)))" == 3 ]] && pass "4 at 300 s it counts again (3: c-940, c-943@box1, c-944)" || fail "4 recount: $(spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" $((T0 + 300)))"
unset WD_DIR

# 5. s1.sh on the gathered context, progress 3600 s old
for d in c-941/inbox c-942/archive c-943/inbox; do put "$d" "c00000${#d}"; done
gather c-940
jq -n --arg p "$(date -u -d "@$((T0 - 3600))" +%FT%TZ)" '{v: 1, id: "c-940", pid: 4242, state: "idle", ts: $p, progress_ts: $p, tool: null, tool_since: null, api_error: null, calls: []}' > "$C/heartbeat"
out="$(WD_CTX="$C" bash "$SIT/s1.sh" c-940 4242 %9)"
[[ -z "$out" ]] && pass "5 S1: the broadcast copy alone, 250 s unread: no HIT" || fail "5 broadcast: $out"
mv "$C/fanout" "$C/fanout.x"
out="$(WD_CTX="$C" bash "$SIT/s1.sh" c-940 4242 %9)"
[[ "$out" == "HIT S1 age=250 "* ]] && pass "5 control: the same context without the fanout file hits (the old S1)" || fail "5 old: $out"
mv "$C/fanout.x" "$C/fanout"
echo "$((T0 - 200)) 20270115T075650Z--c-002--go-c-940-r7-pass-b0000002.json task c-002" >> "$C/inbox"
out="$(WD_CTX="$C" bash "$SIT/s1.sh" c-940 4242 %9)"
[[ "$out" == "HIT S1 age=200 "*"go-c-940-r7-pass"* ]] && pass "5 control: a task to c-940 alone beside it still hits, on that task" || fail "5 alone: $out"

# 6. R7 W1: same from, slug and task_id, 5 different bodies on 5 agents
W1T=e4901049-0000-5000-8000-000000000001
W1N=20270115T075610Z--c-002@sat--c-002-sat-dispatch-holder-owner-
for i in 1 2 3 4; do put "c-96$i/archive" "d000000$i" "$W1T" "$W1N" "c-002@sat (dispatch holder): owner order for c-96$i only, part $i"; done
put c-960/inbox d0000000 "$W1T" "$W1N" "c-002@sat (dispatch holder): owner order for c-960 only: land R7 PASS"
touch -d "@$((T0 - 1800))" "$S/c-960/inbox/$W1N-d0000000.json"
n="$(spl_wd_fanout_n "$S/c-960/inbox/$W1N-d0000000.json" "$T0")"
[[ "$n" == 1 ]] && pass "6 W1: 5 agents, same from/slug/task_id, 5 bodies: 1 copy of this message" || fail "6 W1 count: $n"
gather c-960
[[ ! -s "$C/fanout" ]] && pass "6 W1: not listed in fanout" || fail "6 W1 fanout: $(cat "$C/fanout")"
jq -n --arg p "$(date -u -d "@$((T0 - 3600))" +%FT%TZ)" '{v: 1, id: "c-960", pid: 4243, state: "idle", ts: $p, progress_ts: $p, tool: null, tool_since: null, api_error: null, calls: []}' > "$C/heartbeat"
out="$(WD_CTX="$C" bash "$SIT/s1.sh" c-960 4243 %9)"
[[ "$out" == "HIT S1 age=1800 "* ]] && pass "6 W1: S1 still hits the lane's own task (age=1800)" || fail "6 W1 S1: $out"
for i in 1 2 3 4; do put "c-96$i/inbox" "e000000$i" "$W1T" "$W1N" "c-002@sat (dispatch holder): owner order for c-960 only: land R7 PASS"; done
n="$(spl_wd_fanout_n "$S/c-960/inbox/$W1N-d0000000.json" "$T0")"
[[ "$n" == 5 ]] && pass "6 control: the same body on 5 agents is a broadcast (5)" || fail "6 control: $n"

# 7. R7 W2: the cache deletes expired verdicts when it writes one
export WD_DIR="$T/wd2"; mkdir -p "$WD_DIR/fanout"
for i in $(seq 1 51); do echo "$((T0 - 864000)) 5" > "$WD_DIR/fanout/stale$i"; done
echo "$((T0 + 864000 - 10)) 5" > "$WD_DIR/fanout/fresh"
spl_wd_fanout_n "$S/c-940/inbox/$NAME-a0000001.json" $((T0 + 864000)) >/dev/null
k="$(find "$WD_DIR/fanout" -type f | wc -l)"
[[ "$k" == 2 && -f "$WD_DIR/fanout/fresh" ]] && pass "7 W2: 51 expired verdicts deleted; the fresh one and the new one remain (2)" || fail "7 W2: $k files: $(ls "$WD_DIR/fanout")"
unset WD_DIR

# 8. R7 r6 W1: a real task to one lane, 4 FYI notes of the same text
W8T=f1000000-0000-5000-8000-000000000008
W8N=20270115T075610Z--c-002@sat--please-land-r7-pass-now
for i in 1 2 3 4; do put "c-97$i/archive" "f000000$i" "$W8T" "$W8N" "please land R7 PASS now" '{"kind":"note"}'; done
put c-970/inbox f0000000 "$W8T" "$W8N" "please land R7 PASS now"
touch -d "@$((T0 - 1800))" "$S/c-970/inbox/$W8N-f0000000.json"
n="$(spl_wd_fanout_n "$S/c-970/inbox/$W8N-f0000000.json" "$T0")"
[[ "$n" == 1 ]] && pass "8 W1: a task beside 4 notes of the same text: 1 copy" || fail "8 W1 count: $n"
gather c-970
jq -n --arg p "$(date -u -d "@$((T0 - 3600))" +%FT%TZ)" '{v: 1, id: "c-970", pid: 4244, state: "idle", ts: $p, progress_ts: $p, tool: null, tool_since: null, api_error: null, calls: []}' > "$C/heartbeat"
out="$(WD_CTX="$C" bash "$SIT/s1.sh" c-970 4244 %9)"
[[ "$out" == "HIT S1 age=1800 "* ]] && pass "8 W1: S1 hits the lane's own task (age=1800)" || fail "8 W1 S1: $out"

# 9. R7 r6 W1: one body, 5 different attachments
W9T=f1000000-0000-5000-8000-000000000009
W9N=20270115T075610Z--c-002@sat--review-the-attached-file
for i in 0 1 2 3 4; do put "c-98$i/inbox" "a900000$i" "$W9T" "$W9N" "review the attached file" "{\"files\":[{\"name\":\"f$i.md\"}]}"; done
n="$(spl_wd_fanout_n "$S/c-980/inbox/$W9N-a9000000.json" "$T0")"
[[ "$n" == 1 ]] && pass "9 W1: one body, 5 different files: 1 copy" || fail "9 W1 files: $n"

# 10. R7 r6 N1: one body sent singly on 5 days; control: 5 sends within the window
W10T=f1000000-0000-5000-8000-000000000010
for i in 0 1 2 3 4; do put "c-99$i/inbox" "b100000$i" "$W10T" "2027011${i}T075610Z--c-002@sat--daily-check-in" "daily check in"; done
n="$(spl_wd_fanout_n "$S/c-990/inbox/20270110T075610Z--c-002@sat--daily-check-in-b1000000.json" "$T0")"
[[ "$n" == 1 ]] && pass "10 N1: one body on 5 different days: 1 copy" || fail "10 N1 days: $n"
W10U=f1000000-0000-5000-8000-000000000011
for i in 0 1 2 3 4; do put "c-99$i/inbox" "c100000$i" "$W10U" "20270115T07$((50 + i * 2))10Z--c-002@sat--wave-check-in" "wave check in"; done
n="$(spl_wd_fanout_n "$S/c-994/inbox/20270115T075810Z--c-002@sat--wave-check-in-c1000004.json" "$T0")"
[[ "$n" == 5 ]] && pass "10 control: 5 sends 480 s apart at most: 5" || fail "10 control window: $n"

# 11. R7 r7 W1: the scan is shared by every recipient of one message
eval "real_$(declare -f spl_wd_fanout_copies)"
spl_wd_fanout_copies() { echo x >> "$T/scans"; real_spl_wd_fanout_copies "$@"; }
export WD_DIR="$T/wd11"; : > "$T/scans"
W11T=f1000000-0000-5000-8000-000000000012
W11N=20270115T075610Z--c-001@box2--broadcast-wave
for i in 0 1 2 3 4; do put "c-93$i/inbox" "a110000$i" "$W11T" "$W11N" "OWNER ORDER: wave"; done
ok=1; for i in 0 1 2 3 4; do [[ "$(spl_wd_fanout_n "$S/c-93$i/inbox/$W11N-a110000$i.json" "$T0")" == 5 ]] || ok=0; done
k="$(wc -l < "$T/scans")"
[[ "$ok" == 1 && "$k" == 1 ]] && pass "11 W1: 5 recipients, one tick: 1 scan, each counts 5" || fail "11 W1: ok=$ok scans=$k"
for i in 0 1 2 3 4; do spl_wd_fanout_n "$S/c-93$i/inbox/$W11N-a110000$i.json" $((T0 + 300)) >/dev/null; done
k="$(wc -l < "$T/scans")"
[[ "$k" == 2 ]] && pass "11 W1: after the 300 s TTL, 5 recipients: 1 rescan (2 in all)" || fail "11 W1 ttl: scans=$k"
L11=20270115T081610Z--c-001@box2--broadcast-wave
put c-935/inbox a1100005 "$W11T" "$L11" "OWNER ORDER: wave"
n="$(spl_wd_fanout_n "$S/c-935/inbox/$L11-a1100005.json" $((T0 + 300)))"; k="$(wc -l < "$T/scans")"
[[ "$n" == 1 && "$k" == 2 ]] && pass "11 W1: a copy stamped 1200 s later shares the scan (2 scans) but counts 1 (900 s window)" || fail "11 W1 window: n=$n scans=$k"
unset WD_DIR; eval "$(declare -f real_spl_wd_fanout_copies | sed '1s/^real_//')"

# 12. R7 r7 N1: accepts and ref_task_id are part of the message
W12T=f1000000-0000-5000-8000-000000000013
W12N=20270115T075610Z--c-002@sat--send-your-result
for i in 0 1 2 3 4; do put "c-92$i/inbox" "a120000$i" "$W12T" "$W12N" "send your result" "{\"accepts\":\"result-$i\"}"; done
n="$(spl_wd_fanout_n "$S/c-920/inbox/$W12N-a1200000.json" "$T0")"
[[ "$n" == 1 ]] && pass "12 N1: 5 messages equal but for accepts: 1 copy" || fail "12 N1 accepts: $n"
W12U=f1000000-0000-5000-8000-000000000014
for i in 0 1 2 3 4; do put "c-92$i/inbox" "b120000$i" "$W12U" "$W12N" "send your result" "{\"ref_task_id\":\"ref-$i\"}"; done
n="$(spl_wd_fanout_n "$S/c-920/inbox/$W12N-b1200000.json" "$T0")"
[[ "$n" == 1 ]] && pass "12 N1: 5 messages equal but for ref_task_id: 1 copy" || fail "12 N1 ref: $n"
for i in 0 1 2 3 4; do put "c-92$i/inbox" "c120000$i" "$W12U" "$W12N" "send your result" '{"accepts":"result"}'; done
n="$(spl_wd_fanout_n "$S/c-920/inbox/$W12N-c1200000.json" "$T0")"
[[ "$n" == 5 ]] && pass "12 control: 5 messages with the same accepts: 5" || fail "12 control: $n"

echo "wd-s1-fanout: $fails failure(s)"
exit $(( fails > 0 ))
