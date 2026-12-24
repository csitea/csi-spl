#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_false_w and do_spl_report_reviewer_false_w (spec 208
#          section 3.4, SPL-9255) on a fixture spool.
#     1. grok 2 of 10 -> ALERT and one task text; claude 1 of 10 -> OK;
#        agy 2 of 5 -> too few to judge, no rate
#     2. exactly 15% (3 of 20) is OK: only above it is an alert
#     3. a copy of a review in another folder, and the same verdict under
#        another msg_id, count once; two rulings on one finding count once
#     4. a finding the author fixed (the next round's PASS closes it) is not wrong
#     5. the default window is 14 days; a ruling outside it is in no rate; a
#        broken row is counted; no ruling at all -> the NOTE
#     6. record: the row, a second record of it is kept, refusals write nothing
#     7. two records at once: one row (flock)
#     8. do_spl_brief_header_check accepts the task text; the report writes nothing
#    RED CONTROLS (in the test): a copy of the code with the limit, the minimum,
#    the ruling dedup or the lock broken gives another result.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
RUN="$PROJ_ROOT/src/bash/run"
for f in spl-review-false-w.func.sh spl-report-reviewer-false-w.func.sh spl-review-false-w.py spl-report-w-categories.py; do
  [[ -f "$RUN/$f" ]] || { fail "0. no $RUN/$f"; exit 1; }
done
S="$T/spool"
TSV="$S/dispatch/false-w.tsv"
SHA=0123456789abcdef0123456789abcdef0123456  # a digit before it makes each sha
mkdir -p "$S"/c-001/{inbox,archive} "$S"/g-101/outbox "$S/.retired/a-103.20261220T000000Z/outbox"
D=2026-12-20T10:00:00Z
id() { printf '%08d-0000-4000-8000-000000000000' "$1"; }
# msg <file under the root> <n of the msg_id> <ts> <body>
msg() { jq -cn --arg i "$(id "$2")" --arg t "$3" --arg b "$4" '{v:1,msg_id:$i,task_id:"t",ts:$t,from:"x",to:"y",kind:"result",body:$b,files:[]}' >"$S/$1"; }
# fail_msg <file> <n> <ts> <reviewer> <vendor> <sha digit> <findings>
fail_msg() { msg "$1" "$2" "$3" "review: $4@boxb $5 FAIL $6$SHA ran: x | read: y | log: z
$(for ((i = 1; i <= $7; i++)); do echo "W$i a.go:$i: defect $i"; done)"; }
fail_msg g-101/outbox/m1.json 1 $D g-101 grok 1 10
cp "$S/g-101/outbox/m1.json" "$S/c-001/inbox/m1.json"
cp "$S/g-101/outbox/m1.json" "$S/c-001/archive/m1.json"
cp "$S/g-101/outbox/m1.json" "$S/.retired/a-103.20261220T000000Z/outbox/m1.json"
fail_msg c-001/inbox/m2.json 2 $D g-101 grok 1 10   # the same verdict, sent again
fail_msg c-001/inbox/m3.json 3 $D c-102 claude 2 10
msg c-001/inbox/m4.json 4 2026-12-21T10:00:00Z "review: c-105@boxb claude PASS 3$SHA ran: x | read: W1-W10 fixed | log: z"
fail_msg c-001/inbox/m5.json 5 $D a-103 agy 4 5
fail_msg c-001/inbox/m6.json 6 2026-12-01T10:00:00Z g-104 grok 5 9   # before the window
msg c-001/inbox/m7.json 7 $D "a note, no verdict"

# act <run dir> <action> [VAR=value]...: the action in a fresh bash; $T/out, $T/err
act() {
  local d="$1" fn="$2"; shift 2
  env -u SINCE SPOOL_ROOT="$S" UNTIL=2026-12-24 PROJ_PATH="$PROJ_ROOT" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/require-bin.func.sh"
    source "$0/spl-review-false-w.func.sh"; source "$0/spl-report-reviewer-false-w.func.sh"
    "$1"' "$d" "$fn" >"${OUT:-$T/out}" 2>"${OUT:-$T/err}.e" </dev/null
}
rep() { act "$RUN" do_spl_report_reviewer_false_w "$@"; }
# rec <n of the msg_id> <ref> <vendor> [VAR=value]...
rec() { local n="$1" r="$2" v="$3"; shift 3; act "$RUN" do_spl_review_false_w FALSE_W_MSG="$(id "$n")" FALSE_W_REF="$r" FALSE_W_VENDOR="$v" FALSE_W_BY=c-002@boxa FALSE_W_REASON="not in the diff" "$@"; }
expect() { grep -qxF -- "$2" "$T/out" && pass "$1" || fail "$1: want '$2', got: $(cat "$T/out" "$T/err.e")"; }
expect_row() { [[ "$(cut -f2-6,8 "$TSV")" == "$2" ]] && pass "$1" || fail "$1: $(cat "$TSV")"; }

# --- 5, 6: no ruling, then the records ------------------------------------------
rep
grep -q '^NOTE no ruling is recorded' "$T/out" && pass "5. no ruling: the NOTE" || fail "5. no NOTE: $(cat "$T/out" "$T/err.e")"
expect "4. ten fixed findings, no ruling: none is wrong" "claude findings=10 overruled=0 rate=0.0% OK"
rec 1 W3 grok FALSE_W_REASON=$'  not in\n the\tdiff ' && expect_row "6. one row, the reason on one line" "$(id 1)"$'\tW3\tgrok\tg-101\t1012345\tnot in the diff' || fail "6. record rc: $(cat "$T/err.e")"
cp "$TSV" "$T/one"
rec 1 W3 grok && grep -q '^KEPT ' "$T/out" && cmp -s "$TSV" "$T/one" && pass "6. a second record is kept as it is" || fail "6. twice: $(cat "$T/out" "$TSV")"
refuse() { local n="$1" want="$2"; shift 2; rec "$@"; [[ $? -ne 0 ]] && grep -q -- "$want" "$T/err.e" && cmp -s "$TSV" "$T/one" && pass "6. $n refused" || fail "6. $n: $(cat "$T/out" "$T/err.e")"; }
refuse "a W the review does not have" 'no open finding W11' 1 W11 grok
refuse "a finding the PASS closed" 'no open finding W1' 4 W1 claude
refuse "another vendor" 'is a grok review, not claude' 1 W4 claude
refuse "a message that is no verdict" 'is no review verdict' 7 W1 grok
refuse "a message not on this box" 'no message' 99 W1 grok
refuse "an N note" 'must be W<n>' 1 N1 grok
refuse "no reason" 'FALSE_W_REASON' 1 W4 grok FALSE_W_REASON=" "
refuse "no ruler" 'FALSE_W_BY' 1 W4 grok FALSE_W_BY=someone
refuse "a short msg_id" 'full message uuid' 1 W4 grok FALSE_W_MSG=00000001

# --- 1, 3, 5: the report -----------------------------------------------------------
rec 2 W3 grok; rec 1 W5 grok; rec 3 W1 claude; rec 5 W1 agy; rec 5 W2 agy; rec 6 W1 grok
echo "a broken row" >>"$TSV"
before="$(cd "$S" && find . -type f -exec md5sum {} + | sort)"
rep; rc=$?
cp "$T/out" "$T/good"
[[ $rc -eq 0 ]] && pass "1. rc 0" || fail "1. rc=$rc $(cat "$T/err.e")"
expect "5. the default window is 14 days" "REVIEWER_FALSE_W window=2026-12-10T00:00:00Z..2026-12-24T00:00:00Z"
expect "3+5. copies, the verdict sent twice, a ruling outside, a broken row" \
  "REVIEWER_FALSE_W messages=6 copies=3 files_skipped=0 verdicts=4 findings=25 overruled=5 rulings_outside=1 rulings_broken=1"
expect "1+3. 2 of 10, one ruled on twice" "grok findings=10 overruled=2 rate=20.0% ALERT tighten-prompt"
expect "1. 1 of 10" "claude findings=10 overruled=1 rate=10.0% OK"
expect "1. under 10 findings: no rate" "agy findings=5 overruled=2 too few to judge"
[[ "$(grep '^TASK ' "$T/out")" == "TASK tighten-review-prompt-grok" ]] && pass "1. one task text, for grok" || fail "1. tasks: $(cat "$T/out")"
expect "1. the task lists the ruling" "- $(id 1) W5: not in the diff"

# --- 8. the task text, read only ----------------------------------------------------
sed -n '/^TASK /,/^END TASK/{//d;p}' "$T/out" >"$T/brief.md"
(source "$RUN/spl-brief-header-check.func.sh"; do_log() { echo "$*"; }
  PROJ_PATH="$PROJ_ROOT" BRIEF_FILE="$T/brief.md" do_spl_brief_header_check) >"$T/hdr" 2>&1 &&
  pass "8. do_spl_brief_header_check accepts the text" || fail "8. header check: $(cat "$T/hdr")"
[[ "$(cd "$S" && find . -type f -exec md5sum {} + | sort)" == "$before" ]] && pass "8. the report writes nothing" || fail "8. the spool changed"
rep SINCE=2026-12-25; [[ $? -ne 0 ]] && grep -q 'must be before UNTIL' "$T/err.e" && pass "8. SINCE after UNTIL refused" || fail "8. window: $(cat "$T/err.e")"

# --- RED CONTROLS --------------------------------------------------------------------
# plant <name> <sed script> [file]: a copy of the code, the script applied to
# <file> (default spl-review-false-w.py), in $P
plant() {
  local f="${3:-spl-review-false-w.py}"
  P="$T/plant-$1/run"
  mkdir -p "$P"; ln -s "$PROJ_ROOT/src/bash/features" "$T/plant-$1/features"
  cp "$RUN"/spl-{review-false-w.func.sh,report-reviewer-false-w.func.sh,review-false-w.py,orch-load-report.func.sh,report-w-categories.py} "$P/"
  sed "$2" "$RUN/$f" >"$P/$f"
  cmp -s "$RUN/$f" "$P/$f" && fail "control $1: the plant did not apply"
}
# control <name> <sed script> <line only the plant prints> [file]
control() { plant "$1" "$2" "${4:-}"; act "$P" do_spl_report_reviewer_false_w; expect "control $1" "$3"; }
control limit 's/^MAX_PERCENT = 15/MAX_PERCENT = 5/' "claude findings=10 overruled=1 rate=10.0% ALERT tighten-prompt"
control minimum 's/^MIN_FINDINGS = 10/MIN_FINDINGS = 1/' "agy findings=5 overruled=2 rate=40.0% ALERT tighten-prompt"
control ruling-dedup 's/elif (head\[0\], ref) not in ruled:/else:/' "grok findings=10 overruled=3 rate=30.0% ALERT tighten-prompt"
control copies 's/if msg\["msg_id"\] in seen:/if False:/; s/seen\[msg\["msg_id"\]\] = /seen[path] = /' \
  "REVIEWER_FALSE_W messages=9 copies=0 files_skipped=0 verdicts=4 findings=25 overruled=5 rulings_outside=1 rulings_broken=1" spl-report-w-categories.py
# loose <name> <sed script> <n> <ref> <vendor>: without its check, record takes a bad ruling
loose() {
  cp "$TSV" "$T/keep"; plant "$1" "$2"
  act "$P" do_spl_review_false_w FALSE_W_MSG="$(id "$3")" FALSE_W_REF="$4" FALSE_W_VENDOR="$5" FALSE_W_BY=c-002 FALSE_W_REASON=x
  [[ "$(wc -l <"$TSV")" -gt "$(wc -l <"$T/keep")" ]] && pass "control $1: the bad ruling is recorded" || fail "control $1: $(cat "$T/out" "$T/err.e")"
  cp "$T/keep" "$TSV"
}
loose open-check 's/if ref not in found:/if False:/' 4 W1 claude
loose vendor-check 's/if vendor != wrote:/if False:/' 1 W4 claude

# --- 2. exactly 15% ---------------------------------------------------------------------
fail_msg c-001/inbox/m8.json 8 $D c-108 claude 8 10
rec 3 W2 claude; rec 8 W1 claude
rep; expect "2. 3 of 20 is OK" "claude findings=20 overruled=3 rate=15.0% OK"
control at-limit 's/ > MAX_PERCENT/ >= MAX_PERCENT/' "claude findings=20 overruled=3 rate=15.0% ALERT tighten-prompt"

# --- 7. two records at once ----------------------------------------------------------------
# both: two records of one finding by the code in $1; both have read the file
# before either writes only when no lock stops the second (a barrier in the code).
both() {
  : >"$TSV"; rm -rf "$T/gate"; mkdir "$T/gate"
  for k in 1 2; do
    OUT="$T/both$k" act "$1" do_spl_review_false_w GATE="$T/gate" FALSE_W_MSG="$(id 1)" FALSE_W_REF=W7 FALSE_W_VENDOR=grok FALSE_W_BY=c-002 FALSE_W_REASON=x &
  done
  wait
  wc -l <"$TSV"
}
# the barrier: after the read, say so and wait up to 2 s for the other writer
gate='s/^        now = time.strftime.*/        g = os.environ["GATE"]; open(f"{g}\/{os.getpid()}", "w").close(); end = time.time() + 2\n        while len(os.listdir(g)) < 2 and time.time() < end: time.sleep(0.02)\n&/'
plant barrier "$gate"
n="$(both "$P")"; [[ "$n" == 1 ]] && pass "7. two records at once: one row" || fail "7. $n rows: $(cat "$TSV" "$T"/both*)"
plant no-lock "$gate; s/^        fcntl.flock.*/        pass/"
n="$(both "$P")"; [[ "$n" == 2 ]] && pass "control no-lock: two rows" || fail "control no-lock: $n rows"
echo "$fails failure(s)"
exit $((fails > 0))
