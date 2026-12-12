#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F7 row R15 (SPL-7816). A state-changing instruction to a
# lane (first word GO, SEND-BACK, HOLD, ACCEPTED, DECLINE, QUEUED, LANDED)
# becomes ONE line on the lane's issue:
#   `<from> -> <lane>: <WORD> <sha12> — <why, first line> (msg <id8>)`.
# The red controls of the row:
#   R1 a body with a key-shaped secret is never written to the issue: the
#      line reads "instruction withheld: see msg <id8>" (S3), also when the
#      hygiene sweep hits or cannot run (fail closed);
#   R2 a failed or hung comment never blocks or fails the send: spool-send.sh
#      returns 0 while the comment's process is still blocked (fail-open, in
#      the background).
# Also: only the first line is read; a role seat, a human, the sender itself
# and any other first word get no line; SPOOL_SEND_ISSUE_LINE=0 turns it off;
# the key comes from lifetime/issue, else the lane map; no key, no comment.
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

# ---- the line ----------------------------------------------------------------
GO_BODY=$'GO (c-003@box-a) for SPL-7707 at 02cb4db53b1f2e: R7 PASS by a-063@box-b (msg a3da8030)\nthe second line is never read'
out="$(line c-003@box-a c-006@box-b "$ID" "$GO_BODY")"
eq "a GO is one line: from, lane, word, sha12, why, msg id8" \
  "c-003 -> c-006: GO 02cb4db53b1f — (c-003) for SPL-7707 at 02cb4db53b1f2e: R7 PASS by a-063 (msg a3da8030) (msg 3f2a1b4c)" "$out"
hasnt "…the second line is not in it" "second line" "$out"
out="$(line c-002 c-489 "$ID" "SEND-BACK SPL-7348: R7 = FAIL on cd70ce644149 (msg 4c965a60)")"
has "SEND-BACK keeps its word and its sha" "c-002 -> c-489: SEND-BACK cd70ce644149 — SPL-7348" "$out"
eq "**ACCEPTED** (emphasis) reads ACCEPTED" "c-003 -> a-063: ACCEPTED — your review is accepted. (msg 3f2a1b4c)" \
  "$(line c-003 a-063 "$ID" "**ACCEPTED**: your review is accepted.")"
has "DECLINED reads DECLINE" "c-003 -> c-123: DECLINE — dup of c-120" "$(line c-003 c-123 "$ID" "DECLINED, dup of c-120")"
for w in HOLD QUEUED LANDED; do
  has "$w is a state word" "-> c-123: $w" "$(line c-003 c-123 "$ID" "$w: wait for the slot")"
done
line c-003 c-123 "$ID" "hello, GO later" >/dev/null; eq "another first word: no line (rc 1)" 1 "$?"
line c-003 c-123 "$ID" "GOOD work" >/dev/null; eq "GOOD is not GO: no line" 1 "$?"
line c-003 c-002 "$ID" "GO now" >/dev/null; eq "to a role seat: no line" 1 "$?"
line c-003 HUM-10 "$ID" "GO now" >/dev/null; eq "to a human: no line" 1 "$?"
line c-123 c-123 "$ID" "GO now" >/dev/null; eq "to itself: no line" 1 "$?"

# ---- R1: a key-shaped secret is never written (S3) ---------------------------
WH="c-003 -> c-123: GO — instruction withheld: see msg 3f2a1b4c"
aws="AKIA$(printf 'Q%.0s' {1..16})"
pem="-----BEGIN $(echo RSA PRIVATE) KEY-----"
gh="ghp_$(printf 'a1B%.0s' {1..12})"
slack="xoxb-$(printf '1%.0s' {1..12})-abc"
jwt="eyJ$(printf 'h%.0s' {1..12}).eyJ$(printf 'p%.0s' {1..12}).sig"
mixed="Zq9$(printf 'Ab3%.0s' {1..11})"
kv="pass""word=$(printf 'x%.0s' {1..10})"
for s in "$aws" "$pem" "$gh" "$slack" "$jwt" "$mixed" "$kv"; do
  out="$(line c-003 c-123 "$ID" "GO 02cb4db53b1f: the key is $s")"
  eq "a secret (${s:0:4}…) in the first line: withheld" "$WH" "$out"
  hasnt "…the secret is not in the line" "$s" "$out"
done
home="/""home/someone/x"
eq "a hygiene hit (a personal home dir): withheld" "$WH" "$(line c-003 c-123 "$ID" "GO see $home")"
eq "no workflow to read the sweep from: withheld (fail closed)" "$WH" \
  "$(SPL_LANE_INSTR_WORKFLOW="$T_TMP/none.yml" line c-003 c-123 "$ID" "GO all clean")"

# ---- the key -----------------------------------------------------------------
mkdir -p "$SPOOL_ROOT/c-123/lifetime" "$SPOOL_ROOT/c-124/lifetime"
echo SPL-7816 >"$SPOOL_ROOT/c-123/lifetime/issue"
printf '#!/bin/sh\ncat "%s"\n' "$T_TMP/map.json" >"$T_TMP/map.sh"
printf '{"lanes":[{"agent_id":"c-200","agent_box":"box-b","state":"live","issue_key":"SPL-42"},{"agent_id":"c-124","agent_box":"box-c","state":"done","issue_key":"SPL-9"}]}\n' >"$T_TMP/map.json"
export SPL_LANE_INSTR_MAP_CMD="sh $T_TMP/map.sh"
eq "a local lane: the key in its lifetime/issue" SPL-7816 "$(spl_lane_instr_key "$SPOOL_ROOT" c-123)"
eq "a lane of another box: the lane map's issue_key" SPL-42 "$(spl_lane_instr_key "$SPOOL_ROOT" c-200 box-b)"
eq "…on the box named only" "" "$(spl_lane_instr_key "$SPOOL_ROOT" c-200 box-c)"
eq "a done row of the map: no key" "" "$(spl_lane_instr_key "$SPOOL_ROOT" c-124)"

# ---- the action: one comment, on the lane's issue, scrubbed -----------------
act() {  # BODY [TO]: do_spl_lane_instr_line with the desk stubbed; prints the comment calls
  : >"$T_TMP/comments"
  ( PROJ_PATH="$ORC"; export PROJ_PATH
    do_log() { :; }; spl_dry_run() { return 1; }; spl_desk_box_default() { echo box-desk; }
    spl_desk_action_hop_to() { return 1; }
    # shellcheck source=../run/spl-lane-instr-line.func.sh
    . "$FN"
    spl_lane_issue_life() { echo "$1/$2/lifetime"; }; spl_lane_issue_ws() { :; }
    spl_lane_issue_where() { export ENV=dev TENANT_ID=t1; }; spl_lane_issue_desk() { DESK_AGENT=c-002; }
    do_spl_issue_comment() { printf '%s|%s|%s\n' "$ISSUE_REF" "$DESK_AGENT" "$ISSUE_BODY" >>"$T_TMP/comments"; return "${COMMENT_RC:-0}"; }
    LANE_INSTR_FROM=c-003 LANE_INSTR_TO="${2:-c-123}" LANE_INSTR_MSG_ID="$ID" LANE_INSTR_BODY="$1" DRY_RUN=0 do_spl_lane_instr_line )
  cat "$T_TMP/comments"
}
eq "a GO: one comment on SPL-7816 as the desk" "SPL-7816|c-002|c-003 -> c-123: GO 02cb4db53b1f — R7 PASS (msg 3f2a1b4c)" \
  "$(act "GO 02cb4db53b1f: R7 PASS")"
out="$(act "GO 02cb4db53b1f: token $aws")"
eq "RED R1: a key-shaped secret in the body: the comment says withheld" "SPL-7816|c-002|$WH" "$out"
hasnt "…and never carries the secret" "$aws" "$out"
eq "a note (no state word): no comment" "" "$(act "thanks, all good")"
eq "a lane with no key: no comment" "" "$(act "GO 02cb4db53b1f" c-777)"
has "…logged nokey" $'c-777\t3f2a1b4c\t-\tnokey' "$(cat "$SPOOL_ROOT/lane-instr-line.log")"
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
printf '%s|%s|%s|%s|%s\n' "${SEND_TAG:-}" "$LANE_INSTR_FROM" "$LANE_INSTR_TO" "$LANE_INSTR_BODY" "$DRY_RUN" >>"$POST_LOG"
[ "${POST_HANG:-0}" = 1 ] && read -r _ <"$POST_GATE"
exit "${POST_RC:-0}"
EOF
export POST_LOG="$T_TMP/post.log" POST_GATE="$T_TMP/gate" SPL_LANE_INSTR_CMD="bash $T_TMP/post.sh"
: >"$POST_LOG"
send() { bash "$SS" --from c-003 --to c-123 --kind note --body "$1" --no-poke >/dev/null 2>&1; }
SEND_TAG=s1 POST_HANG=1 send "$GO_BODY"; rc=$?
eq "RED R2: a hung comment: the send returns, exit 0" 0 "$rc"
wait_event 20 grep -q '^s1|' "$POST_LOG"
has "…the comment ran with the first line only, DRY_RUN=0" "s1|c-003|c-123|GO (c-003@box-a) for SPL-7707" "$(cat "$POST_LOG")"
hasnt "…not the second line" "second line" "$(cat "$POST_LOG")"
check "…and was still blocked when the send had returned" env_idle_not SEND_TAG=s1
echo go >&7
wait_event 20 env_idle SEND_TAG=s1
eq "…delivered all the same" 1 "$(find "$SPOOL_ROOT/c-123/inbox" -name '*.json' | wc -l)"
SEND_TAG=s2 POST_RC=1 send "HOLD: wait"; rc=$?
eq "RED R2: a failed comment (rc 1): the send still exits 0" 0 "$rc"
wait_event 20 env_idle SEND_TAG=s2
has "…the comment was tried" "s2|c-003|c-123|HOLD: wait" "$(cat "$POST_LOG")"
SEND_TAG=s3 SPOOL_SEND_ISSUE_LINE=0 send "GO 02cb4db53b1f"
SEND_TAG=s4 send "thanks, noted"
SEND_TAG=s5 bash "$SS" --from c-003 --to c-002 --kind note --body "GO 02cb4db53b1f" --no-poke >/dev/null 2>&1
wait_event 20 env_idle SEND_TAG=s3; wait_event 20 env_idle SEND_TAG=s4; wait_event 20 env_idle SEND_TAG=s5
hasnt "SPOOL_SEND_ISSUE_LINE=0: no comment" "s3|" "$(cat "$POST_LOG")"
hasnt "a note with no state word: no comment" "s4|" "$(cat "$POST_LOG")"
hasnt "a GO to a role seat: no comment" "s5|" "$(cat "$POST_LOG")"

t_done
