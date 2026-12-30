#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F7 row R15 (SPL-7816). A state-changing instruction to a
# lane (first word GO, SEND-BACK, HOLD, ACCEPTED, DECLINE, QUEUED, LANDED)
# sent as kind task becomes ONE line on the lane's own issue:
#   `<from> -> <lane>: <WORD> <sha12> — <allowlisted tokens> (msg <id8>)`.
# The red controls of the row:
#   R1 a body with a key-shaped secret is never written to the issue: a body
#      that trips the secret scan or the hygiene sweep (or a scan that cannot
#      run) writes NO line at all (S3);
#   R2 a failed or hung comment never blocks or fails the send: spool-send.sh
#      returns 0 while the comment's process is still blocked (fail-open, in
#      the background).
# The R7 send-back of 95daffac4b (g-425, c-003 msg d02f0609), one RED each:
#   W1 only kind task, only a lane on its own issue: no line for a note or a
#      result, a dispatch-ci / secret / relay-channel task, a brief with Issue-Role:
#      shared, secret-class work or the relay channel, an unreadable brief;
#   W2 a user:pass@ URL, Authorization Basic, a phone (+ and local), any
#      e-mail address and a 40-hex run trip the scan;
#   W3 the WHOLE body is scanned, nothing is cut first (a token after char
#      190, or on a later line, trips it) and the line is built from an
#      allowlist of tokens, never free text;
#   N2 a resend of the same msg id writes one line.
# The follow-ups of that review (SPL-7857), one RED each:
#   F-N3 a card number, an IBAN (spaced or not), a phone with an area code in
#      brackets and a hex run of 17 or more trip the scan, no fragment is left
#      (and, from its own review: 00, tel: and / phones, 6-10 and 6-6-4 cards,
#      any run of blanks; a patch-id that opens like an IBAN stays clean);
#   F-N1 a task id naming ci or a channel, and a brief with a Channel: line,
#      get no line;
#   F-N4 a * in the body never lists the files of the current directory;
#   F-N5 a run killed in the middle of its comment leaves the msg id free.
# Also: a role seat, a human, the sender itself and any other first word get
# no line; SPOOL_SEND_ISSUE_LINE=0 turns it off; the key comes from
# lifetime/issue, else the lane map; no key, no comment.
# Hermetic: own SPOOL_ROOT, no hub (do_spl_issue_comment and the desk are
# stubbed), no poke. The fake secrets are assembled at run time, so no
# scanner reads a key-shaped literal in this file.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC="$(cd "$TEST_DIR/../../.." && pwd)"
. "$TEST_DIR/../features/spawn-agents/tests/lib.inc.sh"
# shellcheck source=wait-event.inc.sh
. "$TEST_DIR/wait-event.inc.sh"
t_sandbox
FN="$ORC/src/bash/run/spl-lane-instr-line.func.sh"
ID=3f2a1b4c-5d6e-4f70-8a9b-0c1d2e3f4a5b
# shellcheck source=../run/spl-lane-instr-line.func.sh
. "$FN"
line() { spl_lane_instr_line "$@" 2>/dev/null; }
env_idle_not() { ! env_idle "$1"; }

# ---- the line: allowlisted tokens only -----------------------------------------
GO_BODY=$'GO (c-003@box-a) for SPL-7707 at 02cb4db53b1f2e: R7 PASS by a-063@box-b (msg a3da8030)\nthe second line is never copied'
out="$(line c-003@box-a c-006@box-b "$ID" "$GO_BODY")"
eq "a GO is one line: from, lane, word, sha12, the allowlisted tokens, msg id8" \
  "c-003 -> c-006: GO 02cb4db53b1f — c-003 SPL-7707 R7 PASS a-063 a3da8030 (msg 3f2a1b4c)" "$out"
hasnt "…the second line is not in it" "second line" "$out"
hasnt "RED W3: free text is never copied" "for" "$out"
out="$(line c-002 c-489 "$ID" "SEND-BACK SPL-7348: R7 = FAIL on cd70ce644149 (msg 4c965a60)")"
eq "SEND-BACK keeps its word, its sha and the key" "c-002 -> c-489: SEND-BACK cd70ce644149 — SPL-7348 R7 FAIL 4c965a60 (msg 3f2a1b4c)" "$out"
eq "**ACCEPTED** (emphasis) reads ACCEPTED, prose dropped" "c-003 -> a-063: ACCEPTED (msg 3f2a1b4c)" \
  "$(line c-003 a-063 "$ID" "**ACCEPTED**: your review is accepted.")"
eq "DECLINED reads DECLINE" "c-003 -> c-123: DECLINE — c-120 (msg 3f2a1b4c)" "$(line c-003 c-123 "$ID" "DECLINED, dup of c-120")"
for w in HOLD QUEUED LANDED; do
  has "$w is a state word" "-> c-123: $w" "$(line c-003 c-123 "$ID" "$w: wait for the slot")"
done
line c-003 c-123 "$ID" "hello, GO later" >/dev/null; eq "another first word: no line (rc 1)" 1 "$?"
line c-003 c-123 "$ID" "GOOD work" >/dev/null; eq "GOOD is not GO: no line" 1 "$?"
line c-003 c-002 "$ID" "GO now" >/dev/null; eq "to a role seat: no line" 1 "$?"
line c-003 HUM-10 "$ID" "GO now" >/dev/null; eq "to a human: no line" 1 "$?"
line c-123 c-123 "$ID" "GO now" >/dev/null; eq "to itself: no line" 1 "$?"

# ---- R1 + W2 + W3: the whole body is scanned; a hit = no line (S3) -------------
aws="AKIA$(printf 'Q%.0s' {1..16})"
pem="-----BEGIN $(echo RSA PRIVATE) KEY-----"
gh="ghp_$(printf 'a1B%.0s' {1..12})"
slack="xoxb-$(printf '1%.0s' {1..12})-abc"
jwt="eyJ$(printf 'h%.0s' {1..12}).eyJ$(printf 'p%.0s' {1..12}).sig"
mixed="Zq9$(printf 'Ab3%.0s' {1..11})"
kv="pass""word=$(printf 'x%.0s' {1..10})"
dsn="postgres://app:$(printf 'p%.0s' {1..8})@db.internal/x"
basic="Authorization: Ba""sic $(printf 'dXNl%.0s' {1..4})"
phone_i="+358 40 $(printf '1%.0s' {1..3}) 4567"
phone_l="040 $(printf '2%.0s' {1..3}) 4567"
mail="someone@""example.org"
hex40="$(printf 'ab%.0s' {1..20})"
for s in "$aws" "$pem" "$gh" "$slack" "$jwt" "$mixed" "$kv" "$dsn" "$basic" "$phone_i" "$phone_l" "$mail" "$hex40"; do
  spl_lane_instr_clean "GO 02cb4db53b1f: the value is $s"; eq "a secret / personal value (${s:0:5}…) in the first line: scan trips" 1 "$?"
  spl_lane_instr_clean $'GO 02cb4db53b1f\nsecond line '"$s"; eq "…and on a later line" 1 "$?"
done
pad="$(printf 'x %.0s' {1..95})"
spl_lane_instr_clean "GO 02cb4db53b1f $pad $aws"; eq "RED W3: a key after char 190: the whole line is scanned, trips" 1 "$?"
spl_lane_instr_clean "GO 02cb4db53b1f 50/50 at 2026-12-12T23:13:09Z c-344@sat: R7 PASS"; eq "a plain GO with a time and an agent@box: clean" 0 "$?"
home="/""home/someone/x"
spl_lane_instr_clean "GO see $home"; eq "a hygiene hit (a personal home dir): trips" 1 "$?"
SPL_LANE_INSTR_WORKFLOW="$T_TMP/none.yml" spl_lane_instr_clean "GO all clean"; eq "no workflow to read the sweep from: trips (fail closed)" 1 "$?"

# ---- F-N3 (SPL-7857): card, IBAN, phone and long hex shapes --------------------
# the published test card and example IBANs, joined at run time; never a real one
c4="41""11" c1="11""11"
card="$c4$c1$c1$c1"
amex="37""82 822463 10005"
ib_fi="FI""21 1234 5600 0007 85" ib_gb="GB""29 NWBK 6016 1331 9268 19"
ib_de="DE""89 3704 0044 0532 0130 00" ib_no="NO""93 8601 1117 947" ib_kz="KZ""86 125K ZT50 0410 0100"
hex39="$(printf 'ab%.0s' {1..19})c"
for s in "$card" "$c4 $c1 $c1 $c1" "$c4-$c1-$c1-$c1" "$c4$c1 $c1$c1" "$c4$c1$c1 $c1" "$amex" "${amex// /}" \
  "$c4 $c1"$'\n'"$c1 $c1" "$ib_fi" "${ib_fi// /}" "${ib_fi// /-}" "${ib_fi,,}" "$ib_gb" "${ib_gb// /}" "$ib_de" "${ib_de// /}" \
  "$(tr -d ' ' <<<"${ib_de,,}")" "$ib_no" "$ib_kz" "${ib_kz// /}" "+1 (415) 555-1212" "+1 415 555 1212" "+1-(415)-555-1212" \
  "+358 (0)40 111 4567" "(415) 555-1212" "415 555 1212" "$hex39" "${hex39:0:32}" "${hex39:0:17}" "${hex39^^}"; do
  spl_lane_instr_clean "GO 02cb4db53b1f: $s"; eq "RED F-N3: ${s//$'\n'/\\n}: scan trips" 1 "$?"
done
# the R7 FAIL of 486fd2cbcc (W1 to W3): the shapes it let through, each one RED
# there; the whole number is in the first line, where a piece would be written
c6="$c4""11" c10="$c1$c1""11"
for s in "00358 40 1234567" "0044 20 7946 0958" "00 358 40 1234567" "tel:0401234567" "tel:040 1234567" "tel.0401234567" \
  "040 / 123 4567" "040/123456" "+49 211/123456" "+358 40 / 123 4567"; do
  spl_lane_instr_clean "GO $s"; eq "RED W1 (r1): the phone $s: scan trips" 1 "$?"
done
for s in "$c6 $c10" "$c6 111111 $c1" "$c4 111111 111111" "$c4    $c1    $c1    $c1" "$c4 $c1"$'\r\n'"  $c1 $c1" "$c4"$'\t\t \t\t'"$c1 $c1 $c1"; do
  printf -v q '%q' "$s"
  spl_lane_instr_clean "GO $s"; eq "RED W2 (r1): the card $q: scan trips" 1 "$?"
done
pid16="fc0648f82aad""8805"
for s in "$pid16" "${pid16:0:15}" "ab12c12345""67890f"; do
  spl_lane_instr_clean "ACCEPTED 02cb4db53b1f, patch-id $s"; eq "RED W3 (r1): the patch-id $s opens like an IBAN: clean" 0 "$?"
done
ib_be="BE""68 5390 0754 7034"
for s in "$ib_be" "${ib_be// /}" "$(tr -d ' ' <<<"${ib_be,,}")" "${pid16^^}"; do
  spl_lane_instr_clean "GO $s"; eq "W3: $s, an IBAN of 16 characters (or its upper-case shape), still trips" 1 "$?"
done
for s in "GO 2026-12-30 04:05:06 PASS 50/50" "GO 01/02/2026 PASS" "GO 01/02/26 12:30 50/50" "HOLD until 00:05:12, 10.0.0.1 and 192.168.01.12" \
  "GO +256 -106 50/50" "GO 157/157 2026-12-30" "GO runs 49101490528 49101490529" "GO  02cb4db53b1f    50/50   PASS"; do
  spl_lane_instr_clean "$s"; eq "a time, a date, an IP, a diff or a run id stays clean: $s" 0 "$?"
done
for s in "GO 02cb4db53b1f: R7 PASS 50/50, 112/112, run 49101490528" "SEND-BACK de12cd34ef56 PASS SPL-7857 W1 N3" \
  "GO 02cb4db53b1f (msg 5749eb85-1234-4306-8643-496150152273)" "ACCEPTED 2026-12-29T21:40:20Z PR12 PASS, +256 -106" \
  "QUEUED SPL-7857, 8429cb3f, 12 of 40" "LANDED 02cb4db53b1f, patch-id ${hex39:0:16} unchanged"; do
  spl_lane_instr_clean "$s"; eq "an everyday instruction stays clean: $s" 0 "$?"
done
eq "RED F-N3: a hex run of 16 or more is dropped from the line, not cut" "c-003 -> c-123: GO (msg 3f2a1b4c)" \
  "$(line c-003 c-123 "$ID" "GO $hex39")"
eq "RED F-N3: …a 16-hex value too" "c-003 -> c-123: GO (msg 3f2a1b4c)" "$(line c-003 c-123 "$ID" "GO ${hex39:0:16}")"

# ---- F-N4: the line's tokens are split, never globbed --------------------------
mkdir -p "$T_TMP/glob" && : >"$T_TMP/glob/SPL-99" && : >"$T_TMP/glob/PASS"
eq "RED F-N4: a * lists no file name of the current directory" "c-003 -> c-123: GO — SPL-1 R7 (msg 3f2a1b4c)" \
  "$(cd "$T_TMP/glob" && line c-003 c-123 "$ID" "GO SPL-1 * ? SPL-[0-9]* R7")"

# ---- W1: the gate (kind, task) and the lane's brief ---------------------------
spl_lane_instr_gate c-003 c-123 "$ID" task t1 "GO 02cb4db53b1f"; eq "kind task, a state word to a lane: passes" 0 "$?"
for k in note result msg blocker; do
  spl_lane_instr_gate c-003 c-123 "$ID" "$k" t1 "GO 02cb4db53b1f"; eq "RED W1: kind $k: no line" 1 "$?"
done
rw="n""ea"  # the retired relay word (SPL-1910), never a literal here
for t in dispatch-ci-gate lane-secret-rotate "$rw-sweep" "dispatch-$rw"; do
  spl_lane_instr_gate c-003 c-123 "$ID" task "$t" "GO 02cb4db53b1f"; eq "RED W1: task $t: no line" 1 "$?"
done
for t in ci-red-fix fix-ci channel-42 owner-channel spool_channel CI-red; do
  spl_lane_instr_gate c-003 c-123 "$ID" task "$t" "GO 02cb4db53b1f"; eq "RED F-N1: task $t: no line" 1 "$?"
done
for t in dispatch-x circuit-7 special-ci2x channeling "$ID"; do
  spl_lane_instr_gate c-003 c-123 "$ID" task "$t" "GO 02cb4db53b1f"; eq "task $t names neither ci nor a channel: passes" 0 "$?"
done
mkdir -p "$SPOOL_ROOT"/{c-301,c-302,c-303,c-304,c-305,c-306,c-307}/lifetime
for n in 306 307; do echo SPL-1 >"$SPOOL_ROOT/c-$n/lifetime/issue"; done
printf 'Issue: SPL-1\nChannel: spool-hub\n' >"$SPOOL_ROOT/c-306/lifetime/brief.md"
printf 'Issue: SPL-1\nChannel: none\n' >"$SPOOL_ROOT/c-307/lifetime/brief.md"
printf 'Issue: SPL-1\nKind: complex_coding\nIssue-Role: owner\n' >"$SPOOL_ROOT/c-301/lifetime/brief.md"
printf 'Issue: SPL-1\nIssue-Role: shared\n' >"$SPOOL_ROOT/c-302/lifetime/brief.md"
printf 'Issue: SPL-1\nKind: secret\n' >"$SPOOL_ROOT/c-303/lifetime/brief.md"
printf 'Issue: SPL-1\nTopic: #%s a1b2c3d4\n' "$rw" >"$SPOOL_ROOT/c-304/lifetime/brief.md"
printf 'Issue: SPL-1\nKind: orchestration\n' >"$SPOOL_ROOT/c-305/lifetime/brief.md"
spl_lane_instr_lane_skip "$SPOOL_ROOT" c-301 >/dev/null; eq "a lane on its own issue: not skipped" 1 "$?"
eq "RED W1: Issue-Role: shared" "Issue-Role: shared" "$(spl_lane_instr_lane_skip "$SPOOL_ROOT" c-302)"
eq "RED W1: Kind: secret" "secret-class work" "$(spl_lane_instr_lane_skip "$SPOOL_ROOT" c-303)"
eq "RED W1: a relay-channel topic" "relay / owner channel" "$(spl_lane_instr_lane_skip "$SPOOL_ROOT" c-304)"
eq "RED W1: Kind: orchestration" "secret-class work" "$(spl_lane_instr_lane_skip "$SPOOL_ROOT" c-305)"
eq "RED W1: no readable brief (fail closed)" "no readable brief" "$(spl_lane_instr_lane_skip "$SPOOL_ROOT" c-399)"

# ---- the key -----------------------------------------------------------------
mkdir -p "$SPOOL_ROOT/c-123/lifetime" "$SPOOL_ROOT/c-124/lifetime" "$SPOOL_ROOT/c-777/lifetime"
echo SPL-7816 >"$SPOOL_ROOT/c-123/lifetime/issue"
printf 'Issue: SPL-7816\nKind: complex_coding\nIssue-Role: owner\n' >"$SPOOL_ROOT/c-123/lifetime/brief.md"
printf 'Kind: complex_coding\n' >"$SPOOL_ROOT/c-777/lifetime/brief.md"
printf '#!/bin/sh\ncat "%s"\n' "$T_TMP/map.json" >"$T_TMP/map.sh"
printf '{"lanes":[{"agent_id":"c-200","agent_box":"box-b","state":"live","issue_key":"SPL-42"},{"agent_id":"c-124","agent_box":"box-c","state":"done","issue_key":"SPL-9"}]}\n' >"$T_TMP/map.json"
export SPL_LANE_INSTR_MAP_CMD="sh $T_TMP/map.sh"
eq "a local lane: the key in its lifetime/issue" SPL-7816 "$(spl_lane_instr_key "$SPOOL_ROOT" c-123)"
eq "a lane of another box: the lane map's issue_key" SPL-42 "$(spl_lane_instr_key "$SPOOL_ROOT" c-200 box-b)"
eq "…on the box named only" "" "$(spl_lane_instr_key "$SPOOL_ROOT" c-200 box-c)"
eq "a done row of the map: no key" "" "$(spl_lane_instr_key "$SPOOL_ROOT" c-124)"

# ---- the action: one comment, on the lane's issue, scrubbed -----------------
act() {  # BODY [TO] [KIND] [MSG_ID]: do_spl_lane_instr_line with the desk stubbed; prints the comment calls
  : >"$T_TMP/comments"
  ( PROJ_PATH="$ORC"; export PROJ_PATH
    do_log() { :; }; spl_dry_run() { return 1; }; spl_desk_box_default() { echo box-desk; }
    spl_desk_action_hop_to() { return 1; }
    # shellcheck source=../run/spl-lane-instr-line.func.sh
    . "$FN"
    spl_lane_issue_life() { echo "$1/$2/lifetime"; }; spl_lane_issue_ws() { :; }
    spl_lane_issue_where() { export ENV=dev TENANT_ID=t1; }; spl_lane_issue_desk() { DESK_AGENT=c-002; }
    do_spl_issue_comment() {
      [[ -z "${COMMENT_KILL:-}" ]] || kill -s "$COMMENT_KILL" "$BASHPID"
      [[ -z "${COMMENT_LEFT:-}" ]] || { tail -f /dev/null >/dev/null 2>&1 & echo "$!" >"$COMMENT_LEFT"; }
      [[ -z "${COMMENT_NEST:-}" ]] || ( COMMENT_NEST="" do_spl_lane_instr_line )
      printf '%s|%s|%s\n' "$ISSUE_REF" "$DESK_AGENT" "$ISSUE_BODY" >>"$T_TMP/comments"
      return "${COMMENT_RC:-0}"; }
    LANE_INSTR_FROM=c-003 LANE_INSTR_TO="${2:-c-123}" LANE_INSTR_MSG_ID="${4:-$ID}" LANE_INSTR_BODY="$1" \
      LANE_INSTR_KIND="${3:-task}" DRY_RUN=0 do_spl_lane_instr_line )
  cat "$T_TMP/comments"
}
eq "a GO: one comment on SPL-7816 as the desk" "SPL-7816|c-002|c-003 -> c-123: GO 02cb4db53b1f — R7 PASS (msg 3f2a1b4c)" \
  "$(act "GO 02cb4db53b1f: R7 PASS")"
eq "RED R1: a key-shaped secret in the body: no comment at all" "" "$(act "GO 02cb4db53b1f: token $aws" c-123 task "$(uuidgen 2>/dev/null || echo 11111111-r1)")"
for s in "$dsn" "$basic" "$phone_i" "$phone_l" "$mail" "$hex40"; do
  eq "RED W2: ${s:0:5}… in the body: no comment" "" "$(act $'GO 02cb4db53b1f\n'"$s" c-123 task 22222222-w2)"
done
eq "RED W3: a key after char 190: no comment" "" "$(act "GO 02cb4db53b1f $pad $aws" c-123 task 33333333-w3)"
has "…logged withheld" $'c-123\t22222222\t-\twithheld' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"
eq "RED W1: kind note with a state word: no comment" "" "$(act "GO 02cb4db53b1f" c-123 note 44444444-n1)"
eq "RED W1: kind result with a state word: no comment" "" "$(act "GO 02cb4db53b1f" c-123 result 44444445-n1)"
eq "RED W1: a lane whose brief says Issue-Role: shared: no comment" "" "$(act "GO 02cb4db53b1f" c-302 task 55555555-w1)"
eq "RED F-N1: a brief with Channel: spool-hub: no comment" "" "$(act "GO 02cb4db53b1f" c-306 task 55555556-ch)"
has "…logged with its reason" $'c-306\t55555556\t-\tskip:a channel' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"
eq "Channel: none is no channel: one comment" "SPL-1|c-002|c-003 -> c-307: GO 02cb4db53b1f (msg 55555557)" \
  "$(act "GO 02cb4db53b1f" c-307 task 55555557-ch)"
spl_lane_instr_lane_skip "$SPOOL_ROOT" c-306 >/dev/null; eq "…and the end post (section 7, same skip) is not affected" 1 "$?"
eq "RED N2: the same msg id again: no second comment" "" "$(act "GO 02cb4db53b1f: R7 PASS")"
has "…logged dup" $'c-123\t3f2a1b4c\tSPL-7816\tdup' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"
eq "a failed comment frees the msg id: a resend tries again" "SPL-7816|c-002|c-003 -> c-123: HOLD (msg 66666666)" \
  "$(COMMENT_RC=1 act "HOLD" c-123 task 66666666-f1 >/dev/null; act "HOLD" c-123 task 66666666-f1)"
for sig in KILL TERM; do
  COMMENT_KILL=$sig act "HOLD" c-123 task "88888888-$sig" >/dev/null 2>&1
  eq "RED F-N5: a run ended by SIG$sig in its comment frees the msg id: a resend writes" \
    "SPL-7816|c-002|c-003 -> c-123: HOLD (msg 88888888)" "$(act "HOLD" c-123 task "88888888-$sig")"
  eq "…and only one resend writes" "" "$(act "HOLD" c-123 task "88888888-$sig")"
done
# two runs of one msg id at once: the second finds the claim held by the first
two="$(COMMENT_NEST=1 act "HOLD" c-123 task 99999999-tw)"
eq "a second run while the first still comments writes nothing" 1 "$(grep -c '99999999' <<<"$two")"
# a process the comment leaves behind (an ssh master) must not keep the claim
COMMENT_LEFT="$T_TMP/left.pid" COMMENT_RC=1 act "HOLD" c-123 task bbbbbbbb-bg >/dev/null
check "a failed comment left a process running" kill -0 "$(cat "$T_TMP/left.pid")"
eq "RED F-N5: …and it does not hold the msg id: a resend writes" "SPL-7816|c-002|c-003 -> c-123: HOLD (msg bbbbbbbb)" \
  "$(act "HOLD" c-123 task bbbbbbbb-bg)"
kill "$(cat "$T_TMP/left.pid")"
mkdir -p "$SPOOL_ROOT/lane-instr-line.d/aaaaaaaa-old"
eq "a claim dir of the old code still counts as written" "" "$(act "HOLD" c-123 task aaaaaaaa-old)"
eq "a note (no state word): no comment" "" "$(act "thanks, all good")"
eq "a lane with no key: no comment" "" "$(act "GO 02cb4db53b1f" c-777 task 77777777-nk)"
has "…logged nokey" $'c-777\t77777777\t-\tnokey' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"
has "a sent comment is logged ok" $'c-123\t3f2a1b4c\tSPL-7816\tok' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"

# ---- R2: spool-send.sh, fail-open in the background --------------------------
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
printf 'c-123\tclaude\t%%0\t/x\t20260101T000000Z\n' >>"$SPOOL_ROOT/registry.tsv"
mkdir -p "$SPOOL_ROOT/c-123/inbox"
mkfifo "$T_TMP/gate"
# the test holds the gate open read-write: releasing it never blocks, even
# when no comment process is left to read it (a red run must not hang)
exec 7<>"$T_TMP/gate"
cat >"$T_TMP/post.sh" <<'EOF'
#!/bin/bash
printf '%s|%s|%s|%s|%s|%s|%s\n' "${SEND_TAG:-}" "$LANE_INSTR_FROM" "$LANE_INSTR_TO" "$LANE_INSTR_KIND" "$LANE_INSTR_TASK" "${LANE_INSTR_BODY//$'\n'/\~}" "$DRY_RUN" >>"$POST_LOG"
[ "${POST_HANG:-0}" = 1 ] && read -r _ <"$POST_GATE"
exit "${POST_RC:-0}"
EOF
export POST_LOG="$T_TMP/post.log" POST_GATE="$T_TMP/gate" SPL_LANE_INSTR_CMD="bash $T_TMP/post.sh"
: >"$POST_LOG"
send() { bash "$SS" --from c-003 --to c-123 --kind "${2:-task}" --task "${3:-dispatch-x}" --no-ask --body "$1" --no-poke >/dev/null 2>&1; }
SEND_TAG=s1 POST_HANG=1 send "$GO_BODY"; rc=$?
eq "RED R2: a hung comment: the send returns, exit 0" 0 "$rc"
wait_event 20 grep -q '^s1|' "$POST_LOG"
has "…the comment ran with kind, task and the WHOLE body (to scan), DRY_RUN=0" "s1|c-003|c-123|task|dispatch-x|GO (c-003@box-a) for SPL-7707" "$(cat "$POST_LOG")"
has "…the later lines too" "~the second line is never copied|0" "$(cat "$POST_LOG")"
check "…and was still blocked when the send had returned" env_idle_not SEND_TAG=s1
echo go >&7
wait_event 20 env_idle SEND_TAG=s1
eq "…delivered all the same" 1 "$(find "$SPOOL_ROOT/c-123/inbox" -name '*.json' | wc -l)"
SEND_TAG=s2 POST_RC=1 send "HOLD: wait"; rc=$?
eq "RED R2: a failed comment (rc 1): the send still exits 0" 0 "$rc"
wait_event 20 env_idle SEND_TAG=s2
has "…the comment was tried" "s2|c-003|c-123|task|dispatch-x|HOLD: wait" "$(cat "$POST_LOG")"
SEND_TAG=s3 SPOOL_SEND_ISSUE_LINE=0 send "GO 02cb4db53b1f"
SEND_TAG=s4 send "thanks, noted"
SEND_TAG=s5 bash "$SS" --from c-003 --to c-002 --kind task --no-ask --body "GO 02cb4db53b1f" --no-poke >/dev/null 2>&1
SEND_TAG=s6 send "GO 02cb4db53b1f" note
SEND_TAG=s7 send "GO 02cb4db53b1f" task dispatch-ci-gate
wait_event 20 env_idle SEND_TAG=s3; wait_event 20 env_idle SEND_TAG=s4; wait_event 20 env_idle SEND_TAG=s5
wait_event 20 env_idle SEND_TAG=s6; wait_event 20 env_idle SEND_TAG=s7
hasnt "SPOOL_SEND_ISSUE_LINE=0: no comment" "s3|" "$(cat "$POST_LOG")"
hasnt "a note with no state word: no comment" "s4|" "$(cat "$POST_LOG")"
hasnt "a GO to a role seat: no comment" "s5|" "$(cat "$POST_LOG")"
hasnt "RED W1: a GO sent as kind note: no comment launched" "s6|" "$(cat "$POST_LOG")"
hasnt "RED W1: a GO on a dispatch-ci task: no comment launched" "s7|" "$(cat "$POST_LOG")"

t_done
