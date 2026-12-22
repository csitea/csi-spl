#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_n_notes_queue, the cleanup queue of the N<n> notes of an R7
#          PASS (spec 208 Part 5, SPL-8345), on its own SPOOL_ROOT.
#     1. add: one open row (id <sha12>-N<n>, task, reviewer, sha, ref, the
#        text with tabs and newlines as spaces); the same id again adds none;
#        a bad sha or ref -> rc 1, nothing written
#     2. list: open by default, N_NOTES_STATE=all|taken|done; a bad state rc 1
#     3. take: the oldest open row to taken by N_NOTES_BY, printed; a second
#        take gets the next; none open -> rc 1; no N_NOTES_BY -> rc 1
#     4. done: N_NOTES_ID to done; an unknown id -> rc 1, the file unchanged
#     5. flock: 20 adds in parallel -> 20 rows, none lost or torn
#     6. spl_n_notes_enqueue: open N1, N2 and N5-N6 of a read: part queued,
#        a closed N3, an N4 inside free text and a W1 not; rc 0 always (a
#        queue it cannot write is a WARN, never a hold); the dry run writes
#        nothing. RED CONTROL N_NOTES_FUNC points the test at a copy whose
#        enqueue adds nothing -> case 6 fails.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FUNC="${N_NOTES_FUNC:-$PROJ_ROOT/src/bash/run/spl-n-notes-queue.func.sh}"
S="$T/spool"
Q="$S/dispatch/n-notes-queue.tsv"
SHA=0123456789abcdef0123456789abcdef01234567
SHA2=fedcba9876543210fedcba9876543210fedcba98

# q [VAR=value]...: the action in a fresh bash; stdout+stderr in $T/out, rc returned
q() {
  env SPOOL_ROOT="$S" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$0" || exit 97
    eval "${RUN_PRE:-do_spl_n_notes_queue}"' "$FUNC" >"$T/out" 2>&1
}
add() { q N_NOTES_CMD=add N_NOTES_TASK=t-1 N_NOTES_REVIEWER=g-111@boxa N_NOTES_SHA="${2:-$SHA}" N_NOTES_REF="$1" N_NOTES_TEXT="${3:-note $1}"; }
rows() { local n; n=$(/usr/bin/grep -c "${1:-.}" "$Q" 2>/dev/null); echo "${n:-0}"; }

# --- 1. add ---------------------------------------------------------------------------
add N1 "$SHA" $'N1 tidy\tthe\nlog'; rc=$?
(( rc == 0 )) && [[ $(rows) == 1 ]] && /usr/bin/grep -qxE "${SHA:0:12}-N1	open	20[0-9-]+T[0-9:]+Z	t-1	g-111@boxa	$SHA	N1	-	N1 tidy the log" "$Q" &&
  pass "1. add: one open row, tab and newline in the text are spaces" || fail "1. add rc=$rc q=$(cat "$Q" 2>/dev/null) out=$(cat "$T/out")"
add N1 "$SHA" "other text"; rc=$?
(( rc == 0 )) && [[ $(rows) == 1 ]] && pass "1. the same id again: rc 0, no second row" || fail "1. again rc=$rc rows=$(rows)"
add N1 abc; r1=$?; add W1; r2=$?
(( r1 == 1 && r2 == 1 )) && [[ $(rows) == 1 ]] && pass "1. a bad sha or a W ref: rc 1, nothing written" || fail "1. bad r1=$r1 r2=$r2 rows=$(rows)"

# --- 2. list ---------------------------------------------------------------------------
add N2; add N1 "$SHA2"
q N_NOTES_CMD=list; rc=$?
(( rc == 0 )) && [[ $(wc -l <"$T/out") == 3 ]] && pass "2. list: the 3 open rows" || fail "2. list rc=$rc out=$(cat "$T/out")"
q N_NOTES_CMD=list N_NOTES_STATE=done; rc=$?
(( rc == 0 )) && [[ ! -s "$T/out" ]] && pass "2. list done: none" || fail "2. done rc=$rc out=$(cat "$T/out")"
q N_NOTES_CMD=list N_NOTES_STATE=bogus; (( $? == 1 )) && pass "2. a bad state: rc 1" || fail "2. bad state out=$(cat "$T/out")"

# --- 3. take ---------------------------------------------------------------------------
q N_NOTES_CMD=take N_NOTES_BY=c-900; rc=$?
(( rc == 0 )) && /usr/bin/grep -q "^${SHA:0:12}-N1	taken	.*	c-900	" "$T/out" && [[ $(rows '	taken	') == 1 ]] &&
  pass "3. take: the oldest open row, taken by c-900, printed" || fail "3. take rc=$rc out=$(cat "$T/out") q=$(cat "$Q")"
q N_NOTES_CMD=take N_NOTES_BY=c-901; rc=$?
(( rc == 0 )) && /usr/bin/grep -q "^${SHA:0:12}-N2	taken	.*	c-901	" "$T/out" && pass "3. a second take: the next open row" ||
  fail "3. take 2 rc=$rc out=$(cat "$T/out")"
q N_NOTES_CMD=take N_NOTES_BY=c-902; q N_NOTES_CMD=take N_NOTES_BY=c-903; rc=$?
(( rc == 1 )) && [[ $(rows '	taken	') == 3 ]] && pass "3. none open: rc 1" || fail "3. none open rc=$rc q=$(cat "$Q")"
q N_NOTES_CMD=take; (( $? == 1 )) && pass "3. take with no N_NOTES_BY: rc 1" || fail "3. no by out=$(cat "$T/out")"

# --- 4. done ---------------------------------------------------------------------------
q N_NOTES_CMD=done N_NOTES_ID="${SHA:0:12}-N2"; rc=$?
(( rc == 0 )) && /usr/bin/grep -q "^${SHA:0:12}-N2	done	" "$Q" && [[ $(rows) == 3 ]] && pass "4. done: the row is done" || fail "4. done rc=$rc q=$(cat "$Q")"
cp "$Q" "$T/before"
q N_NOTES_CMD=done N_NOTES_ID=nope-N9; rc=$?
(( rc == 1 )) && cmp -s "$Q" "$T/before" && pass "4. an unknown id: rc 1, the file unchanged" || fail "4. unknown rc=$rc"

# --- 5. flock --------------------------------------------------------------------------
rm -f "$Q"
for i in $(seq 1 20); do
  env SPOOL_ROOT="$S" N_NOTES_CMD=add N_NOTES_TASK=t N_NOTES_REVIEWER=r@b N_NOTES_SHA="$SHA" N_NOTES_REF="N$i" N_NOTES_TEXT="note $i" \
    bash -c 'do_log() { :; }; source "$0"; do_spl_n_notes_queue' "$FUNC" &
done
wait
[[ $(rows) == 20 && $(cut -f1 "$Q" | sort -u | wc -l) == 20 && $(awk -F'\t' 'NF != 9' "$Q" | wc -l) == 0 ]] &&
  pass "5. 20 adds in parallel: 20 whole rows" || fail "5. rows=$(rows) q=$(cat "$Q")"

# --- 6. spl_n_notes_enqueue ------------------------------------------------------------
rm -f "$Q"
L="review: g-111@boxa grok PASS $SHA ran: bash x.tst.sh | read: 1 PASS 0 failures; W1 closed, N1 rename the helper; N2 the comment is stale; N3 fixed; 3 fail (the N4 cases) with x; N5-N6 docs wording | log: g-111@boxa:/x"
q RUN_PRE="spl_n_notes_enqueue '$L' t-6 g-111@boxa $SHA 0"; rc=$?
(( rc == 0 )) && [[ $(rows) == 4 ]] && [[ "$(cut -f7 "$Q" | paste -sd' ')" == "N1 N2 N5 N6" ]] &&
  /usr/bin/grep -q "	t-6	g-111@boxa	$SHA	N1	-	W1 closed, N1 rename the helper$" "$Q" &&
  pass "6. enqueue: N1 N2 N5 N6 open; the closed N3, the free-text N4 and W1 not" || fail "6. enqueue rc=$rc q=$(cat "$Q" 2>/dev/null) out=$(cat "$T/out")"
q RUN_PRE="spl_n_notes_enqueue '$L' t-6 g-111@boxa $SHA 0"; rc=$?
(( rc == 0 )) && [[ $(rows) == 4 ]] && pass "6. the same line again: no new row" || fail "6. again rc=$rc rows=$(rows)"
rm -f "$Q"
q RUN_PRE="spl_n_notes_enqueue '$L' t-6 g-111@boxa $SHA 1"; rc=$?
(( rc == 0 )) && [[ ! -e "$Q" ]] && [[ $(/usr/bin/grep -c '^PLAN N-NOTE ' "$T/out") == 4 ]] &&
  pass "6. the dry run: 4 PLAN N-NOTE lines, no queue" || fail "6. dry rc=$rc out=$(cat "$T/out")"
mkdir -p "$S/dispatch" && chmod a-w "$S/dispatch"
if [[ -w "$S/dispatch" ]]; then pass "6. (skipped: the dir stays writable for this user)"
else
  q RUN_PRE="spl_n_notes_enqueue '$L' t-6 g-111@boxa $SHA 0"; rc=$?
  (( rc == 0 )) && /usr/bin/grep -q 'WARN the n-notes queue did not take N1' "$T/out" &&
    pass "6. a queue it cannot write: rc 0 with a WARN, never a hold" || fail "6. unwritable rc=$rc out=$(cat "$T/out")"
fi
chmod u+w "$S/dispatch"

echo "spl-n-notes-queue: ${fails} failure(s)"
[ "$fails" -eq 0 ]
