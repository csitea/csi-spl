#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7617 (runbook-dispatcher.md section 3, "a status question") -
#          do_spl_desk_reply refuses a post that offers an archive poll or
#          says its topic is resolved / nothing waits on the person unless the
#          topic's card print (topic-status-card.sh --print --topic, stubbed
#          through DESK_WAITS_CMD) reads Waits 0 0 0 0. On 2026-12-09 a status
#          sweep told 4 topics "nothing waits on you" while a queued ask, a
#          live lane, an open poll or a held issue still waited there. The
#          spool is stubbed, DRY_RUN=0.
#   1. "nothing waits on you" with 1 queued ask -> refused, one FATAL naming
#      "1 queued asks", nothing sent
#   2. an archive poll with 1 open form -> refused, names "1 open forms"
#   3. "the topic is resolved" with a "?" count -> refused; a print that
#      fails or prints no Waits line -> refused
#   4. each claim with all four counts 0 -> sent, the print ran for the topic
#   5. an ordinary reply, a quoted claim ("...", `...`, "> ") and a "Keep"
#      only poll -> sent, the print never ran
#   6. a dry run with a full DESK_TASK checks it too
# Red control: with the two spl_desk_waits_zero calls cut from
# spl-desk-reply.func.sh, every case 1..3 and 6 refusal fails (the post is
# sent); outputs in the commit body.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
TOPIC=8ed88c16-1111-4222-8333-444455556666
mkdir -p "$T/state/dev/desk/t1/box-desk/spool/CLE-00"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"

# The card print stub: prints a card whose Waits line is $T/waits (or
# nothing when that file is missing), exits $T/card-rc (default 0), and logs
# the topic it was asked for in $T/card-calls.
cat >"$T/card" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$CARD_DIR/card-calls"
printf '## %s\n| SPL-1 | done |\n' "${*: -1}"
[ -f "$CARD_DIR/waits" ] && printf '\n**Waits**: %s.\n' "$(cat "$CARD_DIR/waits")"
exit "$(cat "$CARD_DIR/card-rc" 2>/dev/null || echo 0)"
EOF
chmod +x "$T/card"
waits() { printf '%s open issues, %s live lanes, %s queued asks, %s open forms' "$@" >"$T/waits"; }

# post <body> [dry] -> rc in $rc, stdout in $T/o, stderr in $T/e, the sent
# body (if any) in $T/sent
post() {
  rm -f "$T/sent" "$T/card-calls"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_lease_gate() { :; }
spl_desk_second_seat_gate() { :; }
spl_desk_human_gate() { :; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local a; for a in "$@"; do [[ "${prev:-}" == --body ]] && printf "%s" "$a" >"$SENT_BODY"; prev="$a"; done
  echo "{\"msg_id\":\"m1\"}"
}
do_spl_desk_reply' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=CLE-00 DESK_TO=HUM-1 DESK_TASK="$TOPIC" \
    DESK_BODY="$1" DESK_KIND=note DRY_RUN="${2:-0}" SENT_BODY="$T/sent" DESK_WAITS_CMD="$T/card --print --topic" \
    CARD_DIR="$T" >"$T/o" 2>"$T/e"
  rc=$?
}
refused() { (( rc != 0 )) && [[ ! -e "$T/sent" ]] && [[ "$(grep -c 'FATAL.*SPL-7617' "$T/e")" == 1 ]]; }
sent() { (( rc == 0 )) && [[ -f "$T/sent" ]]; }
why() { echo "rc $rc, sent '$(cat "$T/sent" 2>/dev/null)', card '$(cat "$T/card-calls" 2>/dev/null)', out: $(cat "$T/o") err: $(cat "$T/e")"; }
CHK=$'\nchecked: topic-status-card.sh --print --topic'
POLL=$'Archive this topic?\n```poll\nArchive this topic?\n(A) Archive\n(B) Keep\n```'

# --- 1. a queued ask ------------------------------------------------------------
waits 0 0 1 0
post "SPL-7186 is done; nothing waits on you here.$CHK"
refused && pass "nothing waits on you + 1 queued ask is refused" || fail "1 queued ask was not refused: $(why)"
grep -q '1 queued asks' "$T/e" && ! grep -q 'open issues\|live lanes\|open forms' "$T/e" &&
  pass "the FATAL names only the non-zero count" || fail "the FATAL does not name the count alone: $(why)"
grep -qx -- "--print --topic $TOPIC" "$T/card-calls" && pass "the print ran for DESK_TASK's topic" ||
  fail "the print did not run for $TOPIC: $(why)"

# --- 2. an open form ------------------------------------------------------------
waits 0 0 0 1
post "All three issues are done.$CHK"$'\n'"$POLL"
refused && grep -q '1 open forms' "$T/e" && pass "an archive poll + 1 open form is refused" || fail "1 open form was not refused: $(why)"
waits 2 1 0 0
post "Nothing else is waiting for you.$CHK"
refused && grep -q '2 open issues, 1 live lanes' "$T/e" && pass "several non-zero counts are all named" ||
  fail "several counts were not named: $(why)"

# --- 3. "?" and a failed print --------------------------------------------------
waits 0 0 0 '?'
post "This topic is now resolved.$CHK"
refused && grep -q '? open forms' "$T/e" && pass "a '?' count is refused" || fail "a '?' count was not refused: $(why)"
waits 0 0 0 0
echo 1 >"$T/card-rc"
post "**Resolved**: SPL-7186 landed and is live.$CHK"
refused && grep -q 'failed (rc 1)' "$T/e" && pass "a failed print is refused" || fail "a failed print was not refused: $(why)"
rm -f "$T/card-rc" "$T/waits"
post "Nothing waits here.$CHK"
refused && grep -q 'no Waits line' "$T/e" && pass "a print with no Waits line is refused" || fail "no Waits line was not refused: $(why)"

# --- 4. all 0 -------------------------------------------------------------------
waits 0 0 0 0
for b in "SPL-7186 is done; nothing waits on you here.$CHK" "All three issues are done.$CHK"$'\n'"$POLL" \
  "This topic is now resolved.$CHK" "**Resolved**: SPL-7186 is done.$CHK"; do
  post "$b"
  sent && [[ -s "$T/card-calls" ]] && pass "all 0 is sent: '${b:0:30}'" || fail "all 0 was not sent: '$b': $(why)"
done

# --- 5. no claim ----------------------------------------------------------------
waits 0 0 1 0
for b in "The lane c-904 is building the fix; I post its result here." \
  'Not resolved: never tell the owner "resolved" or "nothing waits on you" for this topic.' \
  "The rule: say \`nothing waits on you\` only when Waits reads 0." \
  $'> nothing waits on you\nThat was wrong: an ask is still queued.' \
  "The bug is resolved in SPL-7186; the topic is not resolved, one ask is queued." \
  $'Keep it open?\n```poll\nKeep it open?\n(A) Keep\n(B) Close the lane\n```'; do
  post "$b"
  sent && [[ ! -e "$T/card-calls" ]] && pass "no claim is sent unchecked: '${b:0:30}'" || fail "no claim was not sent unchecked: '$b': $(why)"
done

# --- 6. dry run -----------------------------------------------------------------
post "Nothing waits on you.$CHK" 1
(( rc != 0 )) && grep -q 'FATAL.*SPL-7617' "$T/e" && pass "a dry run with a full DESK_TASK is refused too" ||
  fail "the dry run was not refused: $(why)"
waits 0 0 0 0
post "Nothing waits on you.$CHK" 1
(( rc == 0 )) && grep -q 'DRY_RUN' "$T/o" && pass "a dry run with all 0 passes" || fail "the all-0 dry run failed: $(why)"

echo "desk-reply-waits-zero: $fails failure(s)"
((fails == 0))
