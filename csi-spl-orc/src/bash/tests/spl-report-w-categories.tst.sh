#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_report_w_categories (spec 208 section 2.3, SPL-9254) counts
#          the W findings of the R7 verdicts by category, on a fixture spool.
#     1. exact counts and ranking of the top 5, share, samples; a tie keeps
#        the table's order; a sixth category is not printed
#     2. a copy of a message (same msg_id in an inbox, an archive and a
#        retired agent's outbox) and the same verdict under another msg_id
#        count once
#     3. what no pattern matches is uncategorized and shown
#     4. no finding: a closed W, a W quoted in a brief, a PASS's closed W or
#        red-control label, a message outside the window. A PASS's open W is
#        one, and so is a W that only the read: part names
#     5. broken files (not JSON, not UTF-8, no body, unreadable) are skipped
#        and counted; the rest is still read
#     6. a task text for each top-5 category with none, and only for those;
#        do_spl_brief_header_check accepts it
#     7. refusals: bad window, bad top, no root, a bad table (rc not 0)
#     8. the real table loads and each by: is a file of the tree
#     9. the weekly do_report_delivery_throughput ends with the report; no
#        spool root -> n/a
#    10. read only: the fixture is byte-identical after the runs
#    RED CONTROLS (in the test): a copy of the parser without the msg_id and
#    verdict dedup, without the closed check, or with a guess for what matches
#    nothing gives other counts than the expected ones.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
RUN="$PROJ_ROOT/src/bash/run"
FUNC="$RUN/spl-report-w-categories.func.sh"
[[ -f "$FUNC" ]] || { fail "0. no action $FUNC"; exit 1; }
python3 -c 'import yaml' 2>/dev/null || { fail "0. python3 with PyYAML is required"; exit 1; }
S="$T/spool"
SHA=0123456789abcdef0123456789abcdef0123456  # a digit before it makes each sha
mkdir -p "$S"/c-001/{inbox,archive} "$S"/g-101/outbox "$S"/a-102/outbox "$S/.retired/a-103.20261220T000000Z/outbox"
echo 'SPOOL_BOX_TAG=boxa' >"$S/box.env"

# msg <file under the root> <msg_id> <ts> <body>: one v:1 message file
msg() { jq -cn --arg i "$2" --arg t "$3" --arg b "$4" '{v:1,msg_id:$i,task_id:"t",ts:$t,from:"x",to:"y",kind:"result",body:$b,files:[]}' >"$S/$1"; }
D=2026-12-22T10:00:00Z
# 3 race, 2 lost, 1 leak, 1 nothing matches, 1 closed
msg g-101/outbox/m1.json m1 $D "review: g-101@boxb grok FAIL 1$SHA ran: x | read: y | log: z

W1 a.go:5: a race between two writers. Fix: hold it, or the row is lost.
**W2** b.go:7: the row is lost after a restart
| W3 | c.go:1: a second race |
W4 closed: the first race is gone
W5: d.go:2 the button is blue
N1 a note about a leak"
cp "$S/g-101/outbox/m1.json" "$S/c-001/inbox/m1-copy.json"
cp "$S/g-101/outbox/m1.json" "$S/c-001/archive/m1.json"
cp "$S/g-101/outbox/m1.json" "$S/.retired/a-103.20261220T000000Z/outbox/m1.json"
# the same verdict, sent to a second reader under its own msg_id
msg c-001/inbox/m2.json m2 2026-12-22T10:05:00Z "from_agent: g-101@boxb
review: g-101@boxb grok FAIL 1$SHA ran: x | read: y | log: z
W1 a.go:5: a race between two writers"
msg a-102/outbox/m3.json m3 $D "review: a-102 agy FAIL 2$SHA ran: x | read: y | log: z
W1. e.go:3
  another race here
## TAKEOVER BRIEF
- W1: e.go:3 the leak
W2: f.go:4 a work item is lost
W3: g.go:4 a leak to a guest
W4: h.go:4 slow page
W5: i.go:4 typo in the name
W6: j.go:4 an odd colour"
# only the read: part names the finding; W2 there is closed
msg a-102/outbox/m4.json m4 $D "review: a-102@boxa agy FAIL 3$SHA ran: x | read: 3 PASS; W1 k.go:9 slow page; W2 fixed | log: z"
# a PASS: W1 closed, W2 a control's label, W3 open
msg a-102/outbox/m5.json m5 $D "review: a-102@boxa agy PASS 4$SHA ran: x | read: W1 closed; W2 plants: race -> FAIL; W3 l.go:1 the leak is still open | log: z
W1 closed: the race"
# no verdict: a brief that quotes one; outside the window: one second early, and at UNTIL
msg c-001/inbox/m6.json m6 $D "# Lane brief
review: g-101@boxb grok FAIL 5$SHA ran: x | read: y | log: z
W1 a race"
msg c-001/inbox/m7.json m7 2026-12-16T23:59:59Z "review: g-101@boxb grok FAIL 6$SHA ran: x
W1 a race"
msg c-001/inbox/m8.json m8 2026-12-24T00:00:00Z "review: g-101@boxb grok FAIL 7$SHA ran: x
W1 a race"
# broken files
printf '{"v":1,' >"$S/c-001/inbox/b1.json"
printf '{"v":1,"msg_id":"b2","ts":"%s","body":"caf\xe9"}' "$D" >"$S/c-001/inbox/b2.json"
printf '[1]' >"$S/c-001/inbox/b3.json"
ln -s "$T/gone" "$S/c-001/inbox/b4.json"

cat >"$T/table.yaml" <<'EOF_Y'
task: {epic: SPL-1, spec: csi-spl-doc/specs/001-x, topic: 11111111-2222-3333-4444-555555555555}
categories:
  - {id: typo, title: a typo, enforced: gate, by: x.sh, patterns: ['\btypo\b']}
  - {id: leak, title: a leak, enforced: brief-rule, by: x.md, patterns: ['\bleak\b']}
  - {id: lost, title: work is lost, enforced: none, patterns: ['\blost\b']}
  - {id: race, title: two writers, enforced: none, patterns: ['\brace\b']}
  - {id: slow, title: too slow, enforced: gate, by: y.sh, patterns: ['\bslow\b']}
  - {id: colour, title: a colour, enforced: none, patterns: ['\bodd colour\b']}
EOF_Y

# w [func file] [VAR=value]...: the action in a fresh bash; stdout in $T/out
w() {
  local fn="$FUNC"; [[ "${1:-}" == *.func.sh ]] && { fn="$1"; shift; }
  env -u W_CATEGORIES_TOP SPOOL_ROOT="$S" SINCE=2026-12-17 UNTIL=2026-12-24 W_CATEGORIES_FILE="$T/table.yaml" PROJ_PATH="$PROJ_ROOT" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/require-bin.func.sh"
    source "$0"
    eval "${RUN_ME:-do_spl_report_w_categories}"' "$fn" >"$T/out" 2>"$T/err" </dev/null
}
expect() { grep -qxF -- "$2" "$T/out" && pass "$1" || fail "$1: want '$2', got: $(sed '/^TASK /,$d' "$T/out") $(cat "$T/err")"; }
sums() { (cd "$S" && find . -type f -exec md5sum {} + | sort); }
before="$(sums)"

w; rc=$?
cp "$T/out" "$T/good"
[[ $rc -eq 0 ]] && pass "1. rc 0" || fail "1. rc=$rc $(cat "$T/err")"
expect "1. window" "W_CATEGORIES window=2026-12-17T00:00:00Z..2026-12-24T00:00:00Z"
expect "2+4+5. counts: 6 messages, 3 copies, 4 broken files, 4 verdicts, 12 findings" \
  "W_CATEGORIES messages=6 copies=3 files_skipped=4 verdicts=4 fail=3 fail_without_w=0 findings=12"
expect "5. the boxes" "boxes read: boxa; reviewers' boxes: boxa=2 boxb=1 unnamed=1"
expect "1. rank 1" "W1 race count=3 share=25.0% enforced=none by=- samples=m1,m3"
expect "1. rank 2, a tie in the table's order" "W2 leak count=2 share=16.7% enforced=brief-rule by=x.md samples=m3,m5"
expect "1. rank 3" "W3 lost count=2 share=16.7% enforced=none by=- samples=m1,m3"
expect "1. rank 4: a finding of a read: part" "W4 slow count=2 share=16.7% enforced=gate by=y.sh samples=m3,m4"
expect "1. rank 5" "W5 typo count=1 share=8.3% enforced=gate by=x.sh samples=m3"
grep -q '^W6 \|colour count' "$T/out" && fail "1. a sixth category is printed" || pass "1. top 5 only"
expect "3. uncategorized count" "W- uncategorized count=1 share=8.3%"
expect "3. uncategorized is shown" "   m1 d.go:2 the button is blue"

# --- 6. the task texts ----------------------------------------------------------
[[ "$(grep '^TASK ' "$T/out" | tr '\n' ' ')" == "TASK w-category-race TASK w-category-lost " ]] &&
  pass "6. a task text for race and lost, the top-5 ones with none" || fail "6. tasks: $(grep '^TASK ' "$T/out")"
sed -n '/^TASK w-category-race/,/^END TASK/{//d;p}' "$T/out" >"$T/brief.md"
source "$RUN/spl-brief-header-check.func.sh"
do_log() { echo "$*"; }
PROJ_PATH="$PROJ_ROOT" BRIEF_FILE="$T/brief.md" do_spl_brief_header_check >"$T/hdr" 2>&1 &&
  pass "6. do_spl_brief_header_check accepts the text" || fail "6. header check: $(cat "$T/hdr")"
w W_CATEGORIES_TOP=6
grep -q '^W6 colour count=1 ' "$T/out" && pass "6. W_CATEGORIES_TOP=6 prints the sixth" || fail "6. top 6: $(cat "$T/out")"

# --- RED CONTROLS: a planted parser must not give the expected report -------------
# plant <name> <sed script>: the run of a copy of the action with a broken parser
plant() {
  local d="$T/$1/run"
  mkdir -p "$d"; ln -s "$PROJ_ROOT/src/bash/features" "$T/$1/features"
  cp "$FUNC" "$RUN/spl-orch-load-report.func.sh" "$d/"
  sed "$2" "$RUN/spl-report-w-categories.py" >"$d/spl-report-w-categories.py"
  cmp -s "$RUN/spl-report-w-categories.py" "$d/spl-report-w-categories.py" && { fail "control $1: the plant did not apply"; return; }
  w "$d/spl-report-w-categories.func.sh"
  [[ -s "$T/out" && ! -s "$T/err" ]] || { fail "control $1: the planted copy did not run: $(cat "$T/err")"; return; }
  cmp -s "$T/good" "$T/out" && fail "control $1: the report is the same" || pass "control $1: the report differs"
}
plant msg-id 's/if msg\["msg_id"\] in seen:/if False:/; s/seen\[msg\["msg_id"\]\] = /seen[path] = /'
plant verdict 's/(who.lower(), sha\[:7\].lower(), result.upper())/msg["msg_id"]/; s/key\[2\] == "FAIL"/True/'
plant closed 's/ and not SHUT.match(hit.group(2))//'
plant guess 's/^    best, at = NONE,/    best, at = cats[0]["id"],/'
plant fix-text 's/^    end = END.search(text, 1)/    end = None; text = " ".join(reversed(text.split()))/'

# --- 7. refusals ------------------------------------------------------------------
refuse() { local n="$1" want="$2"; shift 2; w "$@"; [[ $? -ne 0 ]] && grep -q -- "$want" "$T/err" && pass "7. $n refused" || fail "7. $n: $(cat "$T/out" "$T/err")"; }
refuse "SINCE after UNTIL" 'must be before UNTIL' SINCE=2026-12-25
refuse "a bad SINCE" 'not a date' SINCE=yesterday
refuse "W_CATEGORIES_TOP=0" 'must be 1..99' W_CATEGORIES_TOP=0
refuse "a missing root" 'cannot read the spool root' SPOOL_ROOT="$T/none"
refuse "a missing table" 'cannot read the category table' W_CATEGORIES_FILE="$T/none.yaml"
sed 's/enforced: brief-rule, by: x.md/enforced: brief-rule/' "$T/table.yaml" >"$T/noby.yaml"
refuse "a brief-rule with no by:" 'leak: by:' W_CATEGORIES_FILE="$T/noby.yaml"
sed 's/enforced: none/enforced: maybe/' "$T/table.yaml" >"$T/maybe.yaml"
refuse "an unknown enforced:" 'enforced must be one of' W_CATEGORIES_FILE="$T/maybe.yaml"
sed "s/'.brace.b'/'('/" "$T/table.yaml" >"$T/rx.yaml"
refuse "a pattern that does not compile" 'FATAL' W_CATEGORIES_FILE="$T/rx.yaml"
printf 'categories: [\n' >"$T/bad.yaml"
refuse "a file that is not yaml" 'not valid yaml' W_CATEGORIES_FILE="$T/bad.yaml"

# --- 8. the real table --------------------------------------------------------------
w W_CATEGORIES_FILE= && pass "8. the real table loads by default" || fail "8. real table: $(cat "$T/err")"
real="$APP_ROOT/csi-spl-cnf/csi-spl/w-categories.yaml"
n=0
while IFS= read -r p; do
  n=$((n + 1)); [[ -f "$APP_ROOT/$p" ]] || fail "8. by: names no file: $p"
done < <(sed -n 's/^    by: //p' "$real")
(( n > 0 )) && pass "8. $n by: paths read" || fail "8. no by: path in $real"

# --- 9. the weekly report -----------------------------------------------------------
weekly="SINCE=2026-12-17 UNTIL=2026-12-24 DT_GATE_LOG=$T/no DT_REVIEW_LOG=$T/no DT_ASKS=$T/no DT_GIT_LOG=$T/no DT_CI_RUNS=$T/no"
# shellcheck disable=SC2086  # $weekly is a word list of VAR=value
w "$RUN/report-delivery-throughput.func.sh" $weekly RUN_ME=do_report_delivery_throughput
sed -n '/^W_CATEGORIES window/,$p' "$T/out" | cmp -s - "$T/good" && pass "9. the weekly report ends with it" || fail "9. weekly: $(cat "$T/out" "$T/err")"
# shellcheck disable=SC2086
w "$RUN/report-delivery-throughput.func.sh" $weekly SPOOL_ROOT="$T/none" RUN_ME=do_report_delivery_throughput
expect "9. no spool root" "W_CATEGORIES n/a (no source: SPOOL_ROOT)"

[[ "$(sums)" == "$before" ]] && pass "10. read only" || fail "10. the fixture changed"
echo "$fails failure(s)"
exit $((fails > 0))
