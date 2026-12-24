#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_report_delivery_throughput (spec 206 row R00) prints every
#          measure of spec 206 section 2 from a fixture of each source, read
#          only.
#   1. F1 gate log: runs per lane (distinct HEAD, tier, hour; lane= beats
#      tree=), runs per ref=, the slot wait; a line outside the window out
#   2. F2 automation.log: GO records and holds by rc; dedup and old lines out
#   3. the lane stages joined per key: ask -> placed -> PASS -> GO -> landed
#      -> ACCEPTED; a duplicate msg_id once, a message naming 3 keys out, the
#      task id's key when the body names none
#   4. RED control: SPL-2's GO precedes its PASS: pass_go must not count it
#      (out_of_order=1); a planted copy of the action without the order check
#      counts it, and this test's own expectation then FAILS
#   5. F6 seats (distinct reviewers per key, a relayed line once), F7 issue
#      lines (15 min), F5 red hours of wf 10 (episodes, over 1 h)
#   6. the messages read from a spool root's */outbox when DT_MSGS is unset
#   7. a missing source prints n/a (no source: VAR), never a zero
#   8. refusals: bad SINCE, SINCE not before UNTIL, bad DT_LOOKBACK_DAYS
#   9. read only: the fixtures are byte-identical after the runs
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/report-delivery-throughput.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: no jq"; exit 1; }

F="$T/fx"; mkdir -p "$F/asks" "$F/root/c-9/outbox" "$F/root/asks"
cat >"$F/pre-push.log" <<'EOF'
2026-12-08T10:01:00Z u1 PART orc PASS 60s tree=/wt/a HEAD=h1 tier=fast slot-wait=1800s
2026-12-08T10:02:00Z u1 PART iac PASS 30s tree=/wt/a HEAD=h1 tier=fast
2026-12-08T11:01:00Z u1 PART orc PASS 60s tree=/wt/a HEAD=h1 tier=fast
2026-12-08T11:05:00Z u1 PART orc FAIL 60s tree=/wt/a HEAD=h2 tier=full slot-wait=1800s
2026-12-08T12:00:00Z u1 PART orc PASS 60s tree=/wt/b HEAD=h3 tier=fast ref=review lane=c-9
2026-12-01T12:00:00Z u1 PART orc PASS 60s tree=/wt/old HEAD=h9 tier=fast slot-wait=9000s
2026-12-08T12:00:00Z u1 TREE PASS-tree tree=/wt/b HEAD=h3
EOF
cat >"$F/automation.log" <<'EOF'
PASS 2026-12-08T13:00:00Z m1 dispatch-spl1 c-1 g-1 aaaaaaa
PASS 2026-12-09T13:00:00Z m2 dispatch-spl3 c-3 g-3 bbbbbbb
PASS 2026-12-01T13:00:00Z m0 dispatch-spl0 c-0 g-0 ccccccc
2026-12-08T13:00:00Z review-go m3 action=refused rc=1 task=t holder=c-3 note_rc=0 why=FAIL
2026-12-08T14:00:00Z review-go m4 action=refused rc=1 task=t holder=c-3 note_rc=0 why=FAIL
2026-12-08T15:00:00Z review-go m5 action=refused rc=6 task=t holder=c-3 note_rc=0 why=other box
2026-12-08T16:00:00Z review-go m6 action=dedup author=c-1 sha=aaaaaaa
2026-12-01T15:00:00Z review-go m7 action=refused rc=2 task=t holder=c-3 note_rc=0 why=old
EOF
cat >"$F/msgs.jsonl" <<'EOF'
{"msg_id":"a1","ts":"2026-12-08T12:00:00Z","from":"g-1","task_id":"dispatch-spl1","body":"review: g-1@box1 grok PASS 1234567abc ran: x | read: ok | log: g-1@box1:~/l"}
{"msg_id":"a2","ts":"2026-12-08T12:30:00Z","from":"c-3","task_id":"dispatch-spl1","body":"fwd SPL-1 review: g-1@box1 grok PASS 1234567abc ran: x"}
{"msg_id":"a3","ts":"2026-12-08T13:00:00Z","from":"c-3","task_id":"dispatch-spl1","body":"GO 1234567abc SPL-1: land on SLOT"}
{"msg_id":"a3","ts":"2026-12-08T13:00:00Z","from":"c-3","task_id":"dispatch-spl1","body":"GO 1234567abc SPL-1: land on SLOT"}
{"msg_id":"a4","ts":"2026-12-08T16:00:00Z","from":"c-3","task_id":"dispatch-spl1","body":"ACCEPTED SPL-1 live"}
{"msg_id":"b1","ts":"2026-12-08T11:00:00Z","from":"c-3","task_id":"dispatch-spl2","body":"GO 2222222 SPL-2 (an old round)"}
{"msg_id":"b2","ts":"2026-12-08T12:00:00Z","from":"a-2","task_id":"dispatch-spl2","body":"review: a-2@box1 agy FAIL 2222222 W1 ran: x"}
{"msg_id":"b3","ts":"2026-12-08T12:10:00Z","from":"g-3","task_id":"dispatch-spl2","body":"review: g-3 grok PASS 2222222 ran: x"}
{"msg_id":"x1","ts":"2026-12-08T12:00:00Z","from":"c-1","task_id":"t","body":"GO 3333333 SPL-5 SPL-6 SPL-7"}
{"msg_id":"x2","ts":"2026-12-08T12:00:00Z","from":"c-1","task_id":"dispatch-spl8","body":"GO 4444444"}
{"msg_id":"x3","ts":"2026-11-01T12:00:00Z","from":"c-1","task_id":"dispatch-spl1","body":"GO 5555555 SPL-1 (before the lookback)"}
EOF
cat >"$F/asks/q1.json" <<'EOF'
{"ask_id":"q1","topic":"dispatch-spl1","summary":"QUEUE claude:c003-spl1 (SPL-1)","state":"done","reason":"placed: c-1@box1","created_at":"2026-12-08T10:00:00Z","updated_at":"2026-12-08T11:00:00Z"}
EOF
cat >"$F/asks/q2.json" <<'EOF'
{"ask_id":"q2","topic":"dispatch-spl2","summary":"QUEUE claude:c003-spl2","state":"queued","reason":"","created_at":"2026-12-08T10:00:00Z","updated_at":"2026-12-08T10:00:00Z"}
EOF
cp "$F/asks/"*.json "$F/root/asks/"
printf '%s\t%s\t%s\n' \
  "$(date -u -d 2026-12-08T15:00:00Z +%s)" "feat(orc, SPL-1): the change" "" \
  "$(date -u -d 2026-12-08T15:30:00Z +%s)" "test(orc, SPL-2): a test only" "" \
  "$(date -u -d 2026-12-08T15:40:00Z +%s)" "docs(doc): a doc" "SPL-9" >"$F/git.tsv"
printf '%s\t%s\t%s\n' "2026-12-08T13:05:00Z" "SPL-1" "GO 1234567abc" "2026-12-08T18:00:00Z" "SPL-2" "late line" >"$F/ilines.tsv"
cat >"$F/runs.json" <<'EOF'
[{"updatedAt":"2026-12-07T05:00:00Z","status":"completed","conclusion":"success"},
 {"updatedAt":"2026-12-07T10:00:00Z","status":"completed","conclusion":"failure"},
 {"updatedAt":"2026-12-07T10:30:00Z","status":"completed","conclusion":"failure"},
 {"updatedAt":"2026-12-07T11:00:00Z","status":"completed","conclusion":"cancelled"},
 {"updatedAt":"2026-12-07T12:00:00Z","status":"completed","conclusion":"success"},
 {"updatedAt":"2026-12-07T20:00:00Z","status":"completed","conclusion":"failure"},
 {"updatedAt":"2026-12-07T20:30:00Z","status":"completed","conclusion":"success"},
 {"updatedAt":"2026-12-13T23:00:00Z","status":"in_progress","conclusion":""}]
EOF
jq . "$F/msgs.jsonl" >/dev/null || fail "fixture JSON"
while IFS= read -r l; do id="$(jq -r .msg_id <<<"$l")"; printf '%s\n' "$l" >"$F/root/c-9/outbox/$id-$RANDOM.json"; done <"$F/msgs.jsonl"

W="SINCE=2026-12-07 UNTIL=2026-12-14"
SRC="DT_GATE_LOG=$F/pre-push.log DT_REVIEW_LOG=$F/automation.log DT_MSGS=$F/msgs.jsonl DT_ASKS=$F/asks DT_GIT_LOG=$F/git.tsv DT_CI_RUNS=$F/runs.json DT_ISSUE_LINES=$F/ilines.tsv"
report() {  # [func file] env...
  local fn="$FUNC"; [[ "${1:-}" == *.func.sh ]] && { fn="$1"; shift; }
  env -u SINCE -u UNTIL -u DT_MSGS -u DT_ASKS -u DT_GIT_LOG -u DT_CI_RUNS -u DT_ISSUE_LINES \
    -u DT_GATE_LOG -u DT_REVIEW_LOG -u DT_LOOKBACK_DAYS SPOOL_ROOT="$T/none" PROJ_PATH="$PROJ_ROOT" FN="$fn" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/require-bin.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-orch-load-report.func.sh"
    source "$FN"
    do_report_delivery_throughput' >"$T/out" 2>"$T/err" </dev/null
}
has() { grep -qxF "$1" "$T/out"; }
expect() { has "$2" && pass "$1" || fail "$1: want '$2', got: $(cat "$T/out" "$T/err")"; }

bash -n "$FUNC" && pass "0. action parses" || fail "0. action syntax"
before="$(cd "$F" && find . -type f -exec md5sum {} + | sort)"

# shellcheck disable=SC2086  # $W / $SRC are word lists of VAR=value
report $W $SRC; rc=$?
[[ $rc -eq 0 ]] && pass "1. rc 0" || fail "1. rc=$rc $(cat "$T/err")"
expect "1. window line" "DELIVERY_THROUGHPUT window=2026-12-07T00:00:00Z..2026-12-14T00:00:00Z lookback_days=14"
expect "1. F1 runs per lane" "F1 gate runs_per_lane n=2 median=2.00 p90=3.00 mean=2.00 runs=4"
expect "1. F1 runs per ref" "F1 gate ref review=1 master=0 other=0 unset=3"
expect "1. F1 slot wait" "F1 gate slot_wait_h=1.00"
expect "2. F2 GO and holds by rc" "F2 review_go go=2 holds=3 rc1=2 rc6=1"
expect "3. ask -> placed" "F4 stage ask_placed n=1 median_h=1.00 p90_h=1.00 mean_h=1.00 out_of_order=0"
expect "3. placed -> PASS" "ALL stage placed_pass n=1 median_h=1.00 p90_h=1.00 mean_h=1.00 out_of_order=0"
expect "4. PASS -> GO: SPL-2's GO before its PASS is out of order, not a duration" \
  "F2 stage pass_go n=1 median_h=1.00 p90_h=1.00 mean_h=1.00 out_of_order=1"
expect "3. GO -> landed (a test subject never lands)" \
  "F3 stage go_landed n=1 median_h=2.00 p90_h=2.00 mean_h=2.00 out_of_order=0"
expect "3. landed -> ACCEPTED" "ALL stage landed_accepted n=1 median_h=1.00 p90_h=1.00 mean_h=1.00 out_of_order=0"
expect "3. placed -> landed" "ALL stage placed_landed n=1 median_h=4.00 p90_h=4.00 mean_h=4.00 out_of_order=0"
expect "5. F6 seats: SPL-2 two reviewers, SPL-1's relayed line once" "F6 seats keys=2 keys_2plus=1 share=50.0% extra_seats=1"
expect "5. F7 issue lines: 4 instructions (3-key msg out), 1 with a line in 15 min" \
  "F7 issue_lines instructions=4 with_line=1 share=25.0%"
expect "5. F5 red: 2 episodes, 1 over 1 h, 2.5 h" "F5 red episodes=2 over_1h=1 red_h=2.50"
cp "$T/out" "$T/out.file"

# --- 4. RED control: the order check removed must change pass_go ------------------
sed 's/if (B\[k\] >= A\[k\]) printf/printf/; s/; else print "X" }/ }/' "$FUNC" >"$T/planted.func.sh"
cmp -s "$FUNC" "$T/planted.func.sh" && fail "4. control: the plant did not apply"
# shellcheck disable=SC2086
report "$T/planted.func.sh" $W $SRC
if has "F2 stage pass_go n=1 median_h=1.00 p90_h=1.00 mean_h=1.00 out_of_order=1"; then
  fail "4. control: a stage joined out of order is counted, yet case 4 still passes"
elif grep -q '^F2 stage pass_go n=2 .* out_of_order=0$' "$T/out"; then
  pass "4. control: the planted copy counts SPL-2 out of order ($(grep 'pass_go' "$T/out")); case 4 catches it"
else fail "4. control: the planted copy did not run: $(cat "$T/out" "$T/err")"; fi

# --- 6. messages from the spool root's outboxes ------------------------------------
# shellcheck disable=SC2086
report $W ${SRC//DT_MSGS=$F\/msgs.jsonl/} SPOOL_ROOT="$F/root"
# (the measures; the W_CATEGORIES part reads SPOOL_ROOT only, never DT_MSGS)
diff <(sed '/^DELIVERY/d; /^W_CATEGORIES/,$d' "$T/out.file") <(sed '/^DELIVERY/d; /^W_CATEGORIES/,$d' "$T/out") >/dev/null \
  && pass "6. */outbox read gives the same report" || fail "6. outbox read differs: $(diff "$T/out.file" "$T/out")"

# --- 7. missing sources ----------------------------------------------------------
report $W DT_GATE_LOG="$T/no" DT_REVIEW_LOG="$T/no" DT_ASKS="$T/no" DT_GIT_LOG="$T/no" DT_CI_RUNS="$T/no"
expect "7. no gate log" "F1 gate n/a (no source: DT_GATE_LOG)"
expect "7. no review log" "F2 review_go n/a (no source: DT_REVIEW_LOG)"
expect "7. no asks" "F4 stage ask_placed n/a (no source: DT_ASKS)"
expect "7. no messages" "F2 stage pass_go n/a (no source: DT_MSGS)"
expect "7. no git" "F3 stage go_landed n/a (no source: DT_MSGS)"
expect "7. no seats" "F6 seats n/a (no source: DT_MSGS)"
expect "7. no CI runs" "F5 red n/a (no source: DT_CI_RUNS)"
# shellcheck disable=SC2086
report $W DT_MSGS="$F/msgs.jsonl" DT_ASKS="$F/asks" DT_GIT_LOG="$T/no"
expect "7. no git, messages present" "F3 stage go_landed n/a (no source: DT_GIT_LOG)"
expect "7. no issue lines" "F7 issue_lines n/a (no source: DT_ISSUE_LINES)"

# --- 8. refusals -----------------------------------------------------------------
report SINCE=yesterday; [[ $? -ne 0 ]] && grep -q 'not a date' "$T/err" && pass "8. bad SINCE refused" || fail "8. bad SINCE"
report SINCE=2026-12-14 UNTIL=2026-12-07; [[ $? -ne 0 ]] && grep -q 'must be before' "$T/err" && pass "8. SINCE after UNTIL refused" || fail "8. order"
report $W DT_LOOKBACK_DAYS=x; [[ $? -ne 0 ]] && grep -q 'day count' "$T/err" && pass "8. bad lookback refused" || fail "8. lookback"

# --- 9. read only ----------------------------------------------------------------
after="$(cd "$F" && find . -type f -exec md5sum {} + | sort)"
[[ "$before" == "$after" ]] && pass "9. fixtures unchanged" || fail "9. a fixture changed"

echo "report-delivery-throughput: $fails failure(s)"
[[ $fails -eq 0 ]]
