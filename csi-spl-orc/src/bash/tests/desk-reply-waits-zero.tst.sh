#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7621, the redo of 7de804e037 (SPL-7617) after a-276's R7 FAIL:
#          do_spl_desk_reply refuses a post that offers an archive poll of its
#          topic or says it is resolved / nothing waits on the person when
#          the topic's card print (stubbed through DESK_WAITS_CMD) reads a
#          non-zero count, and refuses nothing else. The spool is stubbed,
#          DRY_RUN=0, ENV=prd, TENANT_ID=t1, the lease.conf says t1 / prd.
#   1. M1..M6 (a-276's must-refuse probes, N2 "@HUM-10 **Resolved**" among
#      them) with 1 queued ask -> each refused, one FATAL naming the count
#   2. P1..P14 (a-276's ordinary probes: a backticked sha or quoted subject
#      before "resolved", "Resolved the merge conflict", "Resolved? No", an
#      "Archive them" poll, a fenced block, a '...' citation, a conditional,
#      a negation, a blockquote, a card table row) with 1 queued ask -> sent
#   3. W1: csitea, ENV=dev, no lease.conf, a print with no Waits line (off
#      the lease box), a failed print and a "?" count -> sent with one WARN
#   4. all four 0 -> sent; several non-zero counts -> all named
#   5. W4: the print runs with CARD_FETCH=0 and the waits-only flag
#   6. N1: a matcher error (rc 2) is a FATAL, not "no claim"
#   7. a dry run with a full DESK_TASK checks it too
# Red control: with the spl_desk_waits_zero calls cut from
# spl-desk-reply.func.sh every refusal case fails (the post is sent); with
# 7de804e037's matcher, 9 of P1..P14 are refused and M5 is sent; outputs in
# the commit body.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
# only the files do_spl_desk_reply reaches (perf p15-01): 47 posts
export IN_ORC_RUN="spl-desk-reply spl-desk-up spl-desk-waits-zero spl-desk-live-proof spl-take spl-post-time spl-fleet-notice spl-desk-running-ask spl-desk-post spl-desk-poll-check spl-desk-issue-link-check spl-desk-planned-ask spl-desk-placed-check"
TOPIC=8ed88c16-1111-4222-8333-444455556666
mkdir -p "$T/state/dev/desk/t1/box-desk/spool/CLE-00" "$T/state/dev/desk/csitea/box-desk/spool/CLE-00"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"
echo pub >"$T/state/dev/desk/csitea/box-desk/pinned"
printf 'LEASE_ENV=prd\nLEASE_TENANT=t1\n' >"$T/lease.conf"

# The card print stub: prints a card whose Waits line is $T/waits (or an
# off-lease INFO line when that file is missing), exits $T/card-rc (default
# 0), and logs its args and CARD_FETCH in $T/card-calls.
cat >"$T/card" <<'STUB'
#!/usr/bin/env bash
echo "$* CARD_FETCH=${CARD_FETCH:-unset}" >>"$CARD_DIR/card-calls"
printf '## %s\n' "${*: -1}"
if [ -f "$CARD_DIR/waits" ]; then printf '\n**Waits**: %s.\n' "$(cat "$CARD_DIR/waits")"
else echo "2026-12-10T00:00:00Z INFO the dispatch lease is held on box-a, this box is box-b: the cards are kept there"; fi
exit "$(cat "$CARD_DIR/card-rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$T/card"
waits() { printf '%s open issues, %s live lanes, %s queued asks, %s open forms' "$@" >"$T/waits"; }

# post <body> [kind] [dry] [VAR=val...] -> rc in $rc, stdout in $T/o, stderr
# in $T/e, the sent body (if any) in $T/sent
post() {
  local b="$1" k="${2:-note}" dr="${3:-0}"; shift 3 2>/dev/null || shift $#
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
do_spl_desk_reply' in_orc ENV=prd TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=CLE-00 DESK_TO=HUM-1 DESK_TASK="$TOPIC" \
    DESK_BODY="$b" DESK_KIND="$k" DRY_RUN="$dr" SENT_BODY="$T/sent" DESK_WAITS_CMD="$T/card --print --waits-only --topic" \
    DESK_WAITS_LEASE_CONF="$T/lease.conf" CARD_DIR="$T" "$@" >"$T/o" 2>"$T/e"
  rc=$?
}
refused() { (( rc != 0 )) && [[ ! -e "$T/sent" ]] && [[ "$(grep -c 'FATAL.*SPL-7621' "$T/e")" == 1 ]]; }
sent() { (( rc == 0 )) && [[ -f "$T/sent" ]] && ! grep -q 'FATAL' "$T/e"; }
warned() { [[ "$(grep -c 'WARN.*SPL-7621' "$T/e")" == 1 ]]; }
why() { echo "rc $rc, sent '$(cat "$T/sent" 2>/dev/null)', card '$(cat "$T/card-calls" 2>/dev/null)', out: $(cat "$T/o") err: $(cat "$T/e")"; }
CHK=$'\nchecked: topic-status-card.sh --print --topic'
F='```'

# --- 1. must refuse (a-276's M1..M6) ------------------------------------------------
waits 0 0 1 0
M=("SPL-7186 is done; nothing waits on you here.$CHK"
  "All three issues are done.$CHK"$'\n'"${F}poll"$'\nArchive this topic?\n(A) Archive\n(B) Keep\n'"$F"
  "Nothing else is waiting for you.$CHK"
  "This topic is now resolved.$CHK"
  "@HUM-10 **Resolved**: everything landed.$CHK"
  "What next?$CHK"$'\n'"${F}poll"$'\nWhat next?\n(A) Archive this topic\n(B) Keep it open\n'"$F")
n=0
for b in "${M[@]}"; do
  n=$((n + 1)); post "$b"
  refused && grep -q '1 queued asks' "$T/e" && pass "M$n is refused, the count named: '$(tr '\n' ' ' <<<"${b:0:30}")'" || fail "M$n was not refused: '$b': $(why)"
done
post "${M[0]}"
! grep -q 'open issues\|live lanes\|open forms' "$T/e" && pass "the FATAL names only the non-zero count" || fail "the FATAL names a zero count: $(why)"

# --- 2. ordinary posts (a-276's P1..P14), each sent -----------------------------
P=("\`7de804e037\` resolved the parser bug; SPL-7618 is still in progress."
  "\"Fix X\" resolved the crash; 2 asks are still queued."
  "Resolved the merge conflict in SPL-1234; pushing now, SPL-1235 still wip."
  "Resolved? No, SPL-1234 is still open and 1 ask is queued."
  $'What should we do with the old backup buckets?\n'"${F}poll"$'\nWhat should we do with the old backup buckets?\n(A) Archive them to Coldline\n(B) Delete them\n'"$F"
  $'The sweep wrote:\n'"$F"$'\nSPL-7186 is done; nothing waits on you here.\n'"$F"$'\nThat was wrong: 1 ask is queued.'
  "Do not say 'nothing waits on you' while an ask is queued."
  "Once SPL-7618 lands, this topic is resolved. Right now 1 ask is queued."
  "The bug is resolved in SPL-7186; the topic is not resolved, one ask is queued."
  "The rule: say \"nothing waits on you\" or \`this topic is resolved\` only when Waits reads 0."
  $'> nothing waits on you\nThat was wrong: an ask is still queued.'
  $'Keep it open?\n'"${F}poll"$'\nKeep it open?\n(A) Keep\n(B) Close the lane\n'"$F"
  $'**Status card**: edited in place as the work moves, no need to ask.\n\n| issue | what | state | lane | queue | landed | dev | prd |\n|---|---|---|---|---|---|---|---|\n| SPL-7617 | desk reply refuses "nothing waits on you | wip | - | - | - | - | - |'
  "It is not true that nothing waits on you; 1 ask is queued.")
n=0
for b in "${P[@]}"; do
  n=$((n + 1)); k=note; [[ $n == 4 || $n == 5 ]] && k=blocker
  post "$b$CHK" "$k"
  sent && [[ ! -e "$T/card-calls" ]] && pass "P$n is sent, no card print: '$(tr '\n' ' ' <<<"${b:0:30}")'" || fail "P$n was not sent unchecked: '$b': $(why)"
done

# --- 2b. a-312's R7 of 0f4f4989b7 (msg 20a5ee29), verbatim: 11 ordinary, sent --
# (W2 a leading `KEY` / "title", W3 a fence info string with a dash)
O=("\`SPL-7617\` resolved — \`SPL-7618\` is still queued at 2/4."
  "\`7de804e037\` resolved: now verifying \`SPL-7618\` on dev."
  "\"Fix X\" resolved - 1 ask is still queued."
  $'`SPL-7617` resolved.\nSPL-7618 is still wip.'
  "${F}shell-session"$'\n$ echo "nothing waits on you"\nnothing waits on you\n'"$F"$'\n1 ask is still queued.'
  "Status update: SPL-7617 landed, 1 open issue remains; once SPL-7621 lands, nothing waits on you."
  "Wait — is this topic resolved, or does SPL-7621 still have a queued ask?"
  "We have not resolved the lock collision yet; nothing is ready to archive."
  "After the review passes, we can archive this topic; right now c-228 is still working."
  "SPL-7617 was resolved in afdce0d49e; SPL-7621 is still in progress."
  $'Can we archive the old logs?\n'"${F}poll"$'\nArchive the old logs?\n(A) Archive\n(B) Keep\n'"$F")
n=0
for b in "${O[@]}"; do
  n=$((n + 1)); k=note; [[ $n == 7 || $n == 11 ]] && k=blocker
  post "$b$CHK" "$k"
  sent && [[ ! -e "$T/card-calls" ]] && pass "N_ORD$n is sent, no card print: '$(tr '\n' ' ' <<<"${b:0:30}")'" || fail "N_ORD$n was not sent unchecked: '$b': $(why)"
done

# --- 2c. a-312's 9 adversarial bodies, verbatim: each refused -----------------------
# (W3 fence inversion, W4 poll.mjs forms, N2 the conditional tail and "Resolved.")
A=("${F}poll"$'\nArchive this topic?\n\n(A) Archive\n(B) Keep\n'"$F"
  "${F}poll"$'\nArchive this topic?\n(A) Archive (recommended)\n(B) Keep\n'"$F"
  "${F}poll"$'\nAll issues on this topic are done.\nWhat next?\n(A) Archive\n(B) Keep\n'"$F"
  "${F}shell-session"$'\n$ ./run -a do_check\n'"$F"$'\nNothing waits on you.'
  "Nothing waits on you, if you need anything else just reply."
  "This topic is now resolved after SPL-7186 landed."
  "@HUM-10 **Resolved.** Everything landed on dev and prd."
  "@HUM-10, @HUM-2: **Resolved**: everything landed."
  "${F}poll"$'\nWhat next?\n* (A) Archive this topic\n* (B) Keep\n'"$F")
n=0
for b in "${A[@]}"; do
  n=$((n + 1)); post "$b$CHK"
  refused && grep -q '1 queued asks' "$T/e" && pass "ADV$n is refused: '$(tr '\n' ' ' <<<"${b:0:30}")'" || fail "ADV$n was not refused: '$b': $(why)"
done
# a conditional right after the phrase still skips it (N2 keeps P8's sense)
post "Nothing waits on you once SPL-7618 lands; 1 ask is queued now.$CHK"
sent && [[ ! -e "$T/card-calls" ]] && pass "a conditional right after the phrase is no claim" || fail "a trailing 'once' was claimed: $(why)"

# --- 3. W1: out of the card's scope, or the print cannot tell -> WARN, sent -------
post "${M[0]}" note 0 TENANT_ID=csitea
sent && warned && [[ ! -e "$T/card-calls" ]] && pass "csitea: sent with one WARN, no print" || fail "csitea was not sent unchecked: $(why)"
post "${M[0]}" note 0 ENV=dev
sent && warned && [[ ! -e "$T/card-calls" ]] && pass "ENV=dev: sent with one WARN, no print" || fail "ENV=dev was not sent unchecked: $(why)"
post "${M[0]}" note 0 DESK_WAITS_LEASE_CONF="$T/none.conf"
sent && warned && pass "no lease.conf: sent with one WARN" || fail "no lease.conf was not sent unchecked: $(why)"
rm -f "$T/waits"
post "${M[0]}"
sent && warned && grep -q 'held on box-a' "$T/e" && pass "off the lease box (no Waits line): sent, the WARN quotes the print" ||
  fail "off the lease box was not sent: $(why)"
waits 0 0 1 0; echo 1 >"$T/card-rc"
post "${M[0]}"
sent && warned && pass "a failed print: sent with one WARN" || fail "a failed print was not sent: $(why)"
rm -f "$T/card-rc"
waits 0 0 0 '?'
post "${M[3]}"
sent && warned && grep -q '? open forms' "$T/e" && pass "a '?' count alone: sent, the WARN names it" || fail "a '?' count alone was not sent: $(why)"
waits 0 0 1 '?'
post "${M[3]}"
refused && grep -q '1 queued asks' "$T/e" && pass "a '?' count beside a real one: refused on the real one" || fail "'?' + 1 queued was not refused: $(why)"

# --- 4. all 0; several counts ----------------------------------------------------
waits 0 0 0 0
n=0
for b in "${M[@]}"; do
  n=$((n + 1)); post "$b"
  sent && [[ -s "$T/card-calls" ]] && ! warned && pass "M$n with all 0 is sent after the print" || fail "M$n with all 0 was not sent: $(why)"
done
waits 2 1 0 0
post "${M[2]}"
refused && grep -q '2 open issues, 1 live lanes' "$T/e" && pass "several non-zero counts are all named" || fail "several counts were not named: $(why)"

# --- 5. W4: the fast, read-only print ----------------------------------------------
grep -qx -- "--print --waits-only --topic $TOPIC CARD_FETCH=0" "$T/card-calls" &&
  pass "the print ran for DESK_TASK's topic, waits-only, CARD_FETCH=0" || fail "the print args: $(why)"
grep -q 'timeout -k 5 60 ' "$PROJ_ROOT/src/bash/run/spl-desk-waits-zero.func.sh" &&
  grep -q 'topic-status-card.sh --print --waits-only --topic}' "$PROJ_ROOT/src/bash/run/spl-desk-waits-zero.func.sh" &&
  pass "the default print is waits-only under timeout -k 5 60" || fail "the default print is not waits-only under timeout -k 5 60"

# --- 6. N1: a matcher error is a FATAL ----------------------------------------------
SNIPPET='spl_desk_waits_claim() { return 2; }
spl_desk_waits_zero "Nothing waits on you." "'"$TOPIC"'" t1 prd' in_orc IN_ORC_RUN=spl-desk-waits-zero >"$T/o" 2>"$T/e"; rc=$?
(( rc == 1 )) && grep -q 'FATAL.*check failed (rc 2)' "$T/e" && pass "a matcher error (rc 2) is a FATAL" || fail "a matcher error passed: $(why)"

# --- 7. dry run ------------------------------------------------------------------------
waits 0 0 1 0
post "Nothing waits on you.$CHK" note 1
(( rc != 0 )) && grep -q 'FATAL.*SPL-7621' "$T/e" && pass "a dry run with a full DESK_TASK is refused too" || fail "the dry run was not refused: $(why)"
waits 0 0 0 0
post "Nothing waits on you.$CHK" note 1
(( rc == 0 )) && grep -q 'DRY_RUN' "$T/o" && pass "a dry run with all 0 passes" || fail "the all-0 dry run failed: $(why)"

echo "desk-reply-waits-zero: $fails failure(s)"
((fails == 0))
