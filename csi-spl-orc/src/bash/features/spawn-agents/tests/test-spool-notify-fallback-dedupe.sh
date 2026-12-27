#!/usr/bin/env bash
# spool-notify.sh at the dispatch holder: ONE held note per owner post
# (SPL-7185). Each seat an owner post falls back to holds the line and sends
# the holder a "[fallback line held from <seat>'s prompt, SPL-7141, topic T,
# msg M] ..." note (SPL-7141), from whatever box it runs on. The holder's
# notifier drops a note whose post it has seen, and one whose topic was acked
# no-reply (do_spl_unanswered_ack) after the post; a drop is one line in
# fallback-dedupe.log and the note moves to archive/.
#
# Why: 2026-12-03 one post in csitea #issues reached the holder as 3 notes,
# from seats on 2 boxes, another as 2, both after the holder had acked their
# topics no-reply.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$(dirname "${BASH_SOURCE[0]}")/../../../tests/wait-event.inc.sh"
t_sandbox
SN="$T_SCRIPTS/spool-notify.sh"

TA="aaaaaaaa-1111-4111-8111-111111111111"   # an owner topic, not acked
TC="cccccccc-3333-4333-8333-333333333333"   # an owner topic the holder acked

export SPOOL_BOX_ID=tbox
D="$SPOOL_ROOT/dispatch"
mkdir -p "$D"
printf -v NOW '%(%s)T' -1
printf 'c-602@tbox %s\n' "$NOW" >"$D/lease"

# held FROM POST-MSGID TOPIC: one held note to the holder, as spool-send.sh
# from FROM's notifier writes it, then the holder's notifier on it. Each note
# has its own id (a fresh temp file's hash: held runs in $(...) and in &).
held() {
  local id
  id="$(mktemp "$T_TMP/note.XXXXXXXX" | md5sum)"; id="${id:0:8}-0000-4000-8000-000000000000"
  local body="[fallback line held from $1's prompt, SPL-7141, topic $3, msg $2, tenant t1] unanswered post in #issues (no member agent online): look at $2"
  mkdir -p "$SPOOL_ROOT/c-602/inbox"
  printf '{"body":"x","from":"%s","kind":"note","msg_id":"%s","task_id":"","to":"c-602","v":1}' \
    "$1" "$id" >"$SPOOL_ROOT/c-602/inbox/20260101T000000Z--$1--held-note--${id:0:8}.json"
  bash "$SN" --to c-602 --from "$1" --kind note --msg-id "$id" --body "$body"
}
# The notes the holder got: the ones still in its inbox after its notifier.
inbox() { find "$SPOOL_ROOT/c-602/inbox" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
reset() { rm -rf "$SPOOL_ROOT/c-602/inbox" "$SPOOL_ROOT/c-602/archive"; }

# 1. One post held by 3 seats (2 boxes) -> 1 note to the holder.
M1="a1111111-0000-4000-8000-000000000001"
out1="$(held c-001 "$M1" "$TA")"; out2="$(held c-002 "$M1" "$TA")"; out3="$(held c-001 "$M1" "$TA")"
eq "one post held by 3 seats: the holder keeps 1 note" 1 "$(inbox)"
hasnt "...the first is not dropped" "dropped" "$out1"
has "...the 2nd is dropped as a repeat" "fallback note dropped (repeat)" "$out2"
has "...the 3rd too" "fallback note dropped (repeat)" "$out3"
eq "...the 2 repeats are archived, not lost" 2 "$(find "$SPOOL_ROOT/c-602/archive" -name '*.json' | wc -l | tr -d ' ')"
eq "...and logged, one line each" 2 "$(grep -c "msg $M1" "$D/fallback-dedupe.log")"
has "...the log line names why and the post" "c-602 dropped repeat note " "$(head -1 "$D/fallback-dedupe.log")"

# 2. The topic was acked no-reply after the post -> 0 notes.
reset
M2="a2222222-0000-4000-8000-000000000002"
printf 'csitea\tcsitea\tissues\t%s\t%s\t%s\tHUM-10\tALL-0\thuman\topen\tlive\t-\tbody\t%s\t%s\t3\n' \
  "$TC" "$M2" $((NOW - 600)) $((NOW - 600)) "$M2" >"$D/unanswered.rows"
printf '%s\t%s\tc-602\tannouncement, no reply\n' $((NOW - 60)) "${TC:0:8}" >"$D/unanswered.acks"
out="$(held c-001 "$M2" "$TC")"; held c-002 "$M2" "$TC" >/dev/null
eq "a post of a topic acked after it: 0 notes to the holder" 0 "$(inbox)"
has "...dropped as acked" "fallback note dropped (acked)" "$out"

# 3. A NEW post in the same acked topic -> 1 note again.
M3="a3333333-0000-4000-8000-000000000003"
held c-001 "$M3" "$TC" >/dev/null; held c-002 "$M3" "$TC" >/dev/null
eq "a new post in the acked topic (after the ack): 1 note again" 1 "$(inbox)"
# ...also when the sweep already saw it, after the ack.
M4="a4444444-0000-4000-8000-000000000004"
printf 'csitea\tcsitea\tissues\t%s\t%s\t%s\tHUM-10\tALL-0\thuman\topen\tlive\t-\tbody\t%s\t%s\t3\n' \
  "$TC" "$M4" $((NOW - 10)) $((NOW - 10)) "$M4" >>"$D/unanswered.rows"
held c-001 "$M4" "$TC" >/dev/null
eq "...and one the sweep read after the ack: 1 more" 2 "$(inbox)"

# 4. Copies arriving at once: still 1 (the seen claim is tested and made
#    under one lock).
reset
M5="a5555555-0000-4000-8000-000000000005"
for s in c-001 c-002 c-003 c-004; do held "$s" "$M5" "$TA" >/dev/null & done
wait
eq "4 copies of one post arriving at once: 1 note" 1 "$(inbox)"
# SPL-7273: the same under a mkdir that exits 0 when it loses the race, as
# uutils mkdir does (Ubuntu 26.04's default, the CI runner: this case was
# red there, 2 notes, on 9d33d6f15). The claim's exit code named 2 winners.
# The shim waits, so every copy is inside its claim before one creates.
reset
_real_mkdir="$(command -v mkdir)"
mkdir -p "$T_TMP/lax-bin"
printf '#!/bin/sh\nsleep 0.3\nexec "%s" -p "$@"\n' "$_real_mkdir" >"$T_TMP/lax-bin/mkdir"
chmod +x "$T_TMP/lax-bin/mkdir"
M5b="a5555555-0000-4000-8000-00000000005b"
for s in c-001 c-002 c-003 c-004; do PATH="$T_TMP/lax-bin:$PATH" held "$s" "$M5b" "$TA" >/dev/null & done
wait
eq "...also under a mkdir that exits 0 on a lost race (uutils): 1 note" 1 "$(inbox)"

# 5. The holder was typed the post's fallback line itself: a held note of it
#    is a repeat.
reset
M6="a6666666-0000-4000-8000-000000000006"
bash "$SN" --to c-602 --from HUM-10 --kind task --task "$TA" --msg-id "$M6" \
  --body "unanswered post in #issues (no member agent online): typed to the holder" >/dev/null
out="$(held c-001 "$M6" "$TA")"
has "a post typed to the holder directly: its held note is dropped" "fallback note dropped (repeat)" "$out"
eq "...0 notes" 0 "$(inbox)"

# 6. A claim older than 7 days is pruned by the next new one.
mkdir -p "$D/fallback-seen/old-post" && touch -d '10 days ago' "$D/fallback-seen/old-post"
held c-001 "a9999999-0000-4000-8000-000000000009" "$TA" >/dev/null
check "a seen claim older than 7 days is pruned" test ! -d "$D/fallback-seen/old-post"
check "...a fresh one stays" test -d "$D/fallback-seen/a9999999-0000-4000-8000-000000000009"

# 7. The drop log stamps UTC with its Z, whatever the box zone (SPL-7981,
# spec 207 T04): under TZ=Europe/Helsinki the stamp is within 2 s of date -u.
# Red before the fix: the local hour (UTC+2) under a literal Z.
reset; : >"$D/fallback-dedupe.log"
M7="a7777777-0000-4000-8000-000000000007"
TZ=Europe/Helsinki held c-001 "$M7" "$TA" >/dev/null
TZ=Europe/Helsinki held c-002 "$M7" "$TA" >/dev/null
ts="$(grep -m1 "msg $M7" "$D/fallback-dedupe.log" | cut -d' ' -f1)"
has "under TZ=Europe/Helsinki the drop log stamp ends in Z" "Z" "${ts: -1}"
got="$(TZ=UTC date -d "${ts%Z}" +%s 2>/dev/null || echo 0)"; now="$(date -u +%s)"
check "...and is UTC: within 2 s of date -u (stamp $ts)" test "$(( now - got ))" -ge 0 -a "$(( now - got ))" -le 2

# 8. CONTROLS.
reset
mkdir -p "$SPOOL_ROOT/c-602/inbox"
out="$(bash "$SN" --to c-602 --from HUM-10 --kind task --msg-id "f0000007-0000-4000-8000-000000000000" \
  --body "[fallback line held from c-001's prompt, SPL-7141, topic $TA, msg $M1] a human's words")"
hasnt "CONTROL: a human's post shaped like a held note is never dropped" "dropped" "$out"
M8="a8888888-0000-4000-8000-000000000008"
for s in c-001 c-002 c-001; do SPOOL_FALLBACK_DEDUPE=0 held "$s" "$M8" "$TA" >/dev/null; done
eq "RED CONTROL: the dedupe off (SPOOL_FALLBACK_DEDUPE=0): 3 notes for one post" 3 "$(inbox)"
for s in c-001 c-002 c-001; do SPOOL_FALLBACK_DEDUPE=0 held "$s" "$M2" "$TC" >/dev/null; done
eq "RED CONTROL: ...and the acked topic's post reaches the holder 3 times" 6 "$(inbox)"

t_done
