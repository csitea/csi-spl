#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F12 (SPL-8329): standing reviewer seats and two parallel
#          reviewers on high-risk paths. A sandbox: its own SPOOL_ROOT
#          (dispatch dir, the holder's inbox), a bare origin with review/
#          branches, a stub sender that logs each send. The REAL placer
#          helpers (spl_spawn_place_authors), review-go's standing brief
#          lookup and accepted-close's reviewer path are sourced; their hub
#          calls (spl_spawn_placed_close, spl_review_notify_placed, the sends)
#          are stubs. No network, no hub, no live spool.
#   1. OFF: both switches off (env, and cnf keys absent): take returns 1,
#      writes no file and sends nothing; review-go's lookup and
#      accepted-close's reviewer path act as before (ACCEPTED to the reviewer)
#   2. a free standing seat of the row's vendor takes the review: one task
#      message, one busy row, the ask closed `placed: <seat>`
#   3. the seat busy, a new author: rc 1 (a fresh single-use seat launches)
#   4. sticky: a re-review of the first author goes to the same busy seat,
#      named a delta review with the earlier round
#   5. the vendor rule: a seat whose id letter is the author's is never taken
#   6. done / release move the rows; a released author is not sticky
#   7. high-risk: two seats get the two briefs (the -p2 copy), both carry
#      `Pair:` with the sha; one seat: the pair's second is queued; a
#      low-risk change gets one seat
#   8. the merged send-back: one FAIL of two sends each author one message
#      with both lines, once; two PASS send nothing
#   9. review-go finds a standing seat's per-round brief by the sha
#  10. accepted-close: a standing reviewer gets RELEASED (not ACCEPTED) and
#      its rows are freed; a single-use reviewer still gets ACCEPTED
#  11. a seat launched from a review-standing slug joins the conf; its own
#      row is never handed to a standing seat
#  13. the issue-scope rule (owner HUM-10 msgs 534dfb1e, 9678eb75) is the
#      first thing a standing seat reads: at the top of its rendered prompt,
#      at the start of each REVIEW hand-off, and before the Pair: line
#  12. re-review scope (owner msg 0ef12839, spec 206 F12 b): after a PASS,
#      do_spl_review_ready checks only <last PASS commit>..HEAD and runs its
#      gate with PRE_PUSH_SLOT_PARTS empty (no gate slot); after a rebase
#      the last commit's rebased copy (patch-id) is the base; switch off, no
#      earlier PASS, an amended last commit or nothing new: the whole change
#      and the slots, as before
#   REVIEW_STANDING_FUNC points the test at another copy of the library: the
#   red controls run it against a mutant (see the commit that added it).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID REVIEW_STANDING REVIEW_PAIR
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
FUNC="${REVIEW_STANDING_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-standing.func.sh}"
RUN="$PROJ_ROOT/src/bash/run"
export PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" APP_PATH="$T/nocnf" ASKS_BOX=boxa
export REVIEW_STANDING_REPO="$T/repo" REVIEW_STANDING_CNF="$T/none.yaml" SPAWN_QUEUE_SEND="$T/send.sh" SEND_LOG="$T/sends.log"
do_log() { echo "$*" >&2; }
# shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
# shellcheck source=../run/spl-spawn-place.func.sh
source "$RUN/spl-spawn-place.func.sh"
# shellcheck source=../run/spl-review-go.func.sh
source "$RUN/spl-review-go.func.sh"
# shellcheck source=../run/spl-accepted-close.func.sh
source "$RUN/spl-accepted-close.func.sh"
# shellcheck source=../run/spl-review-ready.func.sh
source "${REVIEW_READY_FUNC:-$RUN/spl-review-ready.func.sh}"
# shellcheck source=../run/spl-review-standing.func.sh
source "$FUNC"
# the hub side of a placement: logged, not sent
spl_spawn_placed_close() { echo "CLOSE $1 $2 $3" >>"$T/hub.log"; }
spl_review_notify_placed() { echo "NOTIFY $1 $2 $3" >>"$T/hub.log"; }
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"
B="$T/briefs"; D="$SPOOL_ROOT/dispatch"
echo 'c-907@boxb claude' >"$T/far.conf"
ROW='{"ask_id":"11111111-2222-5333-a444-555555555555","class":"feature","topic":"dispatch-feb11733"}'

fresh() {
  rm -rf "$SPOOL_ROOT" "$T/repo" "$T/origin.git" "$B" && mkdir -p "$D/briefs" "$SPOOL_ROOT/c-002/inbox" && B="$D/briefs"
  : >"$SEND_LOG"; : >"$T/hub.log"
  local g=(-c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
  git "${g[@]}" init -q --bare "$T/origin.git" && git "${g[@]}" clone -q "$T/origin.git" "$T/repo" 2>/dev/null
  echo base >"$T/repo/README" && git -C "$T/repo" add README && git -C "$T/repo" "${g[@]}" commit -qm base && git -C "$T/repo" push -q origin HEAD:master
  mkdir -p "$T/repo/csi-spl-rdb" "$T/repo/csi-spl-doc"
  git -C "$T/repo" switch -q -c hr && echo x >"$T/repo/csi-spl-rdb/0999_x.sql" && git -C "$T/repo" add . && git -C "$T/repo" "${g[@]}" commit -qm hr && git -C "$T/repo" push -q origin HEAD:refs/heads/review/a-300-hr
  git -C "$T/repo" switch -q master && git -C "$T/repo" switch -q -c lo && echo y >"$T/repo/csi-spl-doc/y.md" && git -C "$T/repo" add . && git -C "$T/repo" "${g[@]}" commit -qm lo && git -C "$T/repo" push -q origin HEAD:refs/heads/review/a-301-lo
  git -C "$T/repo" fetch -q origin
  HR="$(git -C "$T/repo" rev-parse origin/review/a-300-hr)"; LO="$(git -C "$T/repo" rev-parse origin/review/a-301-lo)"
}
# brief <slug> <author> <branch>: an R7 brief as a dispatcher writes it
brief() { printf '# R7 review of %s\n\nAuthor: %s@boxa\n\nBranch `review/%s`, head.\n' "$1" "$2" "$3" >"$B/$1.md"; echo "$B/$1.md"; }
seats() { printf '%s\n' "$@" >"$D/review-standing.conf"; }
take() { spl_review_standing_take c-002@boxa "$ROW" "$1" "$2" "$3"; }

# --- 1. OFF ---------------------------------------------------------------
fresh
f="$(brief c003-lo-reviewer a-301 a-301-lo)"; seats 'c-900@boxa claude'
# a trace on the first thing take reads: off must return before it
eval "$(declare -f spl_spawn_place_authors | sed '1s/^spl_spawn_place_authors/_t_authors/')"
spl_spawn_place_authors() { echo "AUTHORS $*" >>"$T/hub.log"; _t_authors "$@"; }
REVIEW_STANDING='' REVIEW_PAIR='' take claude c003-lo-reviewer "$f"; rc=$?
before="$(find "$SPOOL_ROOT" -type f | sort | xargs md5sum)"
REVIEW_STANDING=off REVIEW_PAIR=off take claude c003-lo-reviewer "$f"; rc2=$?
after="$(find "$SPOOL_ROOT" -type f | sort | xargs md5sum)"
if (( rc == 1 && rc2 == 1 )) && [[ ! -s "$SEND_LOG" && ! -s "$T/hub.log" && "$before" == "$after" && ! -e "$D/review-standing.tsv" && ! -e "$D/review-pairs.tsv" ]]; then
  pass "1 off (cnf keys absent, and env off): take rc 1 before it reads the brief, no file written, nothing sent"
else fail "1 off: rc=$rc/$rc2 sends=$(wc -l <"$SEND_LOG") hub=$(wc -l <"$T/hub.log")"; fi
rm -f "$D/review-standing.conf"
eval "$(declare -f _t_authors | sed '1s/^_t_authors/spl_spawn_place_authors/')"
_spl_review_go_standing_brief c-900@boxa "$LO" t; rc=$?
(( rc == 1 )) && pass "1 off: review-go's standing lookup is a no-op without the table (rc 1)" || fail "1 off: standing lookup rc $rc"
_spl_accepted_close_send() { echo "ACC $*" >>"$T/acc.log"; }
: >"$T/acc.log"; ACC_LANDED=abc ACC_RANGES=r _spl_accepted_close_accept c-002 "$T/auto.log" 0 m1 tk a-301 c-900 "$LO" >/dev/null
grep -q '^ACC c-002 c-900 result tk ACCEPTED' "$T/acc.log" && ! grep -q RELEASED "$T/acc.log" &&
  pass "1 off: accepted-close sends the reviewer ACCEPTED as before" || fail "1 off: accepted-close: $(cat "$T/acc.log")"

# --- 2..6. one standing seat ----------------------------------------------
fresh; export REVIEW_STANDING=on REVIEW_PAIR=off
seats 'c-900@boxa claude' 'g-901@boxa grok'
f="$(brief c003-lo-reviewer a-301 a-301-lo)"
take claude c003-lo-reviewer "$f"; rc=$?
if (( rc == 0 )) && grep -q "^SEND --from c-002 --to c-900@boxa --kind task --task review-c003-lo-reviewer --body REVIEW c003-lo-reviewer .*Head: $LO" "$SEND_LOG" &&
   grep -q '^CLOSE 11111111-2222-5333-a444-555555555555 c-002@boxa c-900@boxa$' "$T/hub.log" &&
   [[ "$(awk -F'\t' '$7 == "busy" { print $2, $3, $5 }' "$D/review-standing.tsv")" == "c-900@boxa a-301 c003-lo-reviewer" ]]; then
  pass "2 a free claude standing seat takes the claude review: one task message, one busy row, the ask closed"
else fail "2 take: rc=$rc $(cat "$SEND_LOG" "$T/hub.log")"; fi
grep -q "^SEND .*--body REVIEW c003-lo-reviewer (standing reviewer seat, spec 206 F12): FIRST RULE: review only within the issue's scope .* never a FAIL\. Your brief" "$SEND_LOG" &&
  pass "13 the REVIEW hand-off opens with the issue-scope rule" || fail "13 hand-off: $(cat "$SEND_LOG")"
f2="$(brief c003-other-reviewer a-302 a-301-lo)"; : >"$SEND_LOG"
take claude c003-other-reviewer "$f2"; rc=$?
(( rc == 1 )) && [[ ! -s "$SEND_LOG" ]] && pass "3 the seat is busy, a new author: rc 1, a fresh seat launches" || fail "3 busy: rc=$rc"
f3="$(brief c003-lo-r2-reviewer a-301 a-301-lo)"
take claude c003-lo-r2-reviewer "$f3"; rc=$?
(( rc == 0 )) && grep -q 'to c-900@boxa .*You reviewed these authors before: c003-lo-reviewer (.*This is a delta review' "$SEND_LOG" &&
  pass "4 sticky: the re-review of a-301 goes to its busy seat c-900, as a delta review" || fail "4 sticky: rc=$rc $(cat "$SEND_LOG")"
f4="$(brief c003-cl-reviewer c-310 a-301-lo)"; : >"$SEND_LOG"
REVIEW_STANDING_TSV="$T/none.tsv" take claude c003-cl-reviewer "$f4"; rc=$?
(( rc == 1 )) && [[ ! -s "$SEND_LOG" ]] && pass "5 a claude author never gets a free claude standing seat" || fail "5 vendor: rc=$rc"
f5="$(brief c003-far-reviewer a-303 a-301-lo)"; : >"$SEND_LOG"
REVIEW_STANDING_CONF="$T/far.conf" REVIEW_STANDING_TSV="$T/none.tsv" take claude c003-far-reviewer "$f5" <<<"" ; rc=$?
(( rc == 1 )) && [[ ! -s "$SEND_LOG" ]] && pass "5 a free seat on another box is never handed this box's brief" || fail "5 far box: rc=$rc"
DRY_RUN=0 REVIEW_STANDING_CMD="done" REVIEW_STANDING_SEAT=c-900@boxa REVIEW_STANDING_SLUG=c003-lo-reviewer do_spl_review_standing 2>/dev/null
DRY_RUN=0 REVIEW_STANDING_CMD="done" REVIEW_STANDING_SEAT=c-900@boxa REVIEW_STANDING_SLUG=c003-lo-r2-reviewer do_spl_review_standing 2>/dev/null
st1="$(cut -f7 "$D/review-standing.tsv" | sort -u | paste -sd,)"
spl_review_standing_busy c-900@boxa; b=$?
DRY_RUN=0 REVIEW_STANDING_CMD=release REVIEW_STANDING_AUTHOR=a-301 do_spl_review_standing 2>/dev/null
st2="$(cut -f7 "$D/review-standing.tsv" | sort -u | paste -sd,)"
if [[ "$st1" == verdict && "$b" == 1 && "$st2" == released && -z "$(spl_review_standing_sticky a-301)" ]] && take claude c003-other-reviewer "$f2"; then
  pass "6 done -> verdict (seat free), release -> released (not sticky), the freed seat takes the next author"
else fail "6 states: $st1 busy=$b $st2"; fi

# --- 7. high-risk pair ------------------------------------------------------
fresh; export REVIEW_STANDING=on REVIEW_PAIR=on
seats 'c-900@boxa claude' 'c-902@boxa claude'
f="$(brief c003-hr-reviewer a-300 a-300-hr)"
take claude c003-hr-reviewer "$f"; rc=$?
p2="$B/c003-hr-p2-reviewer.md"
if (( rc == 0 )) && [[ -s "$p2" ]] && grep -q "^Pair: c003-hr-reviewer + c003-hr-p2-reviewer on $HR$" "$f" && grep -q "^Pair: .* on $HR$" "$p2" &&
   grep -q "to c-900@boxa .*task review-c003-hr-reviewer " "$SEND_LOG" && grep -q "to c-902@boxa .*task review-c003-hr-p2-reviewer .*$p2" "$SEND_LOG" &&
   [[ "$(grep -l "${HR:0:7}" "$B"/*.md | wc -l)" == 2 ]]; then
  pass "7 high-risk (rdb): two standing seats get the two briefs, both carry Pair: with the sha (review-go's sibling WAIT needs both PASS)"
else fail "7 pair: rc=$rc $(cat "$SEND_LOG")"; fi
rl() { grep -n -m1 "$1" "$2" | cut -d: -f1; }
for x in "$f" "$p2"; do
  [[ -n "$(rl 'FIRST RULE: review only within the issue' "$x")" && "$(rl 'FIRST RULE' "$x")" -lt "$(rl '^Pair: ' "$x")" ]] &&
    pass "13 the Pair section of ${x##*/} states the issue-scope rule before its Pair: line" || fail "13 pair rule: ${x##*/}"
done
fresh; seats 'c-900@boxa claude'
f="$(brief c003-hr-reviewer a-300 a-300-hr)"
printf '#!/bin/sh\necho "ENQ $ASK_ID $SPAWN_CLASS $SPAWN_PLACE $ASK_BY" >>"%s"\n' "$T/enq.log" >"$T/enq.sh"; chmod +x "$T/enq.sh"; : >"$T/enq.log"
REVIEW_PAIR_ENQUEUE_CMD="$T/enq.sh" take claude c003-hr-reviewer "$f"; rc=$?
(( rc == 0 )) && grep -qE '^ENQ [0-9a-f-]{36} feature claude:c003-hr-p2-reviewer c-002@boxa$' "$T/enq.log" && [[ "$(grep -c -- '--to' "$SEND_LOG")" == 1 ]] &&
  pass "7 one standing seat: it takes the first, the pair's second is queued as an overflow row" || fail "7 overflow: rc=$rc $(cat "$T/enq.log")"
: >"$T/enq.log"; rm -f "$D/review-standing.conf"
REVIEW_PAIR_ENQUEUE_CMD="$T/enq.sh" take claude c003-hr-reviewer "$f"; rc=$?
(( rc == 1 )) && grep -q 'claude:c003-hr-p2-reviewer' "$T/enq.log" &&
  pass "7 no standing seat: the first launches as before (rc 1), the second is queued" || fail "7 none: rc=$rc"
fresh; seats 'c-900@boxa claude' 'c-902@boxa claude'
f="$(brief c003-lo-reviewer a-301 a-301-lo)"
take claude c003-lo-reviewer "$f"; rc=$?
(( rc == 0 )) && [[ ! -e "$B/c003-lo-p2-reviewer.md" && "$(grep -c -- '--to' "$SEND_LOG")" == 1 ]] && ! grep -q '^Pair:' "$f" &&
  pass "7 a low-risk change (docs) gets one seat, no pair" || fail "7 low: rc=$rc"

# --- 8. merged send-back -----------------------------------------------------
fresh
printf '%s\tc-500\t%s\tc003-hr-reviewer\tc003-hr-p2-reviewer\topen\n' "$(date +%s)" "$HR" >"$D/review-pairs.tsv"
msg() { jq -n --arg f "$1" --arg b "$2" --arg t "$3" '{v:1,from:$f,body:$b,ts:$t}' >"$SPOOL_ROOT/c-002/inbox/$4.json"; }
msg a-610@boxa "review: a-610@boxa agy PASS $HR ran: x | read: ok | log: l" 2026-12-17T10:00:00Z m1
DRY_RUN=0 spl_review_pair_merge c-002@boxa 2>/dev/null
[[ ! -s "$SEND_LOG" ]] && pass "8 one verdict of two: nothing sent yet" || fail "8 early send"
msg g-611@boxa "review: g-611@boxa grok FAIL $HR ran: y | read: W1 open | log: l" 2026-12-17T10:05:00Z m2
DRY_RUN=0 spl_review_pair_merge c-002@boxa 2>/dev/null; DRY_RUN=0 spl_review_pair_merge c-002@boxa 2>/dev/null
if [[ "$(grep -c -- '--to c-500' "$SEND_LOG")" == 1 ]] && grep -q "SEND-BACK $HR" "$SEND_LOG" && grep -q 'a-610@boxa agy PASS' "$SEND_LOG" && grep -q 'g-611@boxa grok FAIL' "$SEND_LOG" &&
   [[ "$(cut -f6 "$D/review-pairs.tsv")" == merged ]]; then
  pass "8 one FAIL of two: the author gets ONE send-back with both lines, once"
else fail "8 merge: $(cat "$SEND_LOG")"; fi
fresh
printf '%s\tc-500\t%s\tc003-hr-reviewer\tc003-hr-p2-reviewer\topen\n' "$(date +%s)" "$HR" >"$D/review-pairs.tsv"
msg a-610@boxa "review: a-610@boxa agy PASS $HR ran: x" 2026-12-17T10:00:00Z m1
msg g-611@boxa "review: g-611@boxa grok PASS $HR ran: y" 2026-12-17T10:05:00Z m2
DRY_RUN=0 spl_review_pair_merge c-002@boxa 2>/dev/null
[[ ! -s "$SEND_LOG" && "$(cut -f6 "$D/review-pairs.tsv")" == passed ]] && pass "8 two PASS: no send-back (the GO is review-go's)" || fail "8 pass: $(cat "$SEND_LOG")"

# --- 9. review-go lookup ------------------------------------------------------
fresh; export REVIEW_STANDING=on REVIEW_PAIR=off; seats 'c-900@boxa claude'
f="$(brief c003-lo-reviewer a-301 a-301-lo)"; printf 'head %s\n' "$LO" >>"$f"
take claude c003-lo-reviewer "$f" >/dev/null 2>&1
_spl_review_go_row() { grep -q "${2:0:7}" "$1" && printf 'a-301\tboxa\n'; }
got="$(_spl_review_go_standing_brief c-900@boxa "$LO" t)"
[[ "$got" == "$f" ]] && pass "9 review-go: a standing seat's per-round brief is found by the sha" || fail "9 lookup: '$got'"
got="$(_spl_review_go_standing_brief c-900@boxa 0000000000000000000000000000000000000000 t)"; rc=$?
(( rc == 1 )) && pass "9 review-go: another sha finds no standing brief (rc 1, the old lookup runs)" || fail "9 other sha: rc $rc '$got'"

# --- 10. accepted-close --------------------------------------------------------
: >"$T/acc.log"; ACC_LANDED=abc ACC_RANGES=r _spl_accepted_close_accept c-002 "$T/auto.log" 0 m1 tk a-301 c-900@boxa "$LO" >/dev/null
if grep -q '^ACC c-002 c-900@boxa note tk RELEASED a-301' "$T/acc.log" && ! grep -q '^ACC c-002 c-900@boxa result' "$T/acc.log" &&
   grep -q '^ACC c-002 a-301 result tk ACCEPTED' "$T/acc.log" && [[ "$(cut -f7 "$D/review-standing.tsv" | sort -u)" == released ]]; then
  pass "10 accepted-close: the author gets ACCEPTED, the standing reviewer RELEASED (no exit), its rows released"
else fail "10 release: $(cat "$T/acc.log")"; fi
: >"$T/acc.log"; ACC_LANDED=abc ACC_RANGES=r _spl_accepted_close_accept c-002 "$T/auto.log" 0 m1 tk a-301 g-777@boxa "$LO" >/dev/null
grep -q '^ACC c-002 g-777@boxa result tk ACCEPTED' "$T/acc.log" && pass "10 a single-use reviewer still gets ACCEPTED (SPL-8240)" || fail "10 single-use: $(cat "$T/acc.log")"

# --- 11. provisioning ------------------------------------------------------------
fresh; rm -f "$D/review-standing.conf"
DRY_RUN=0 spl_spawn_after_standing hand-boxa-review-standing c-905@boxa 2>/dev/null
spl_spawn_after_launched c003-x-reviewer c-906@boxa "" 2>/dev/null
[[ "$(cat "$D/review-standing.conf" 2>/dev/null)" == "c-905@boxa claude" ]] &&
  pass "11 a seat launched from hand-<box>-review-standing joins the conf; another slug does not" || fail "11 conf: $(cat "$D/review-standing.conf" 2>/dev/null)"
export REVIEW_STANDING=on REVIEW_PAIR=on; seats 'c-905@boxa claude'
f="$(brief hand-boxa-review-standing a-301 a-301-lo)"; : >"$SEND_LOG"
take claude hand-boxa-review-standing "$f"; rc=$?
(( rc == 1 )) && [[ ! -s "$SEND_LOG" ]] && pass "11 the standing seat's own row launches, never handed" || fail "11 own row: rc=$rc"
out="$(REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX=boxa REVIEW_STANDING_TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658 AGENT_ID=c-002 do_spl_review_standing 2>&1)"
[[ "$out" == *"PLAN would write"*"hand-boxa-review-standing.md and queue claude:hand-boxa-review-standing from c-002"* ]] &&
  pass "11 up is a dry run by default: PLAN, nothing written" || fail "11 up: $out"
DRY_RUN=0 REVIEW_PAIR_ENQUEUE_CMD=true REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX=boxa REVIEW_STANDING_TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658 AGENT_ID=c-002 do_spl_review_standing >/dev/null 2>&1
up="$(ls "$SPOOL_ROOT"/dispatch/briefs/hand-boxa-review-standing.md 2>/dev/null)"
if [[ -s "$up" ]] && ! grep -q '<SCOPE-RULE>' "$up" && [[ -n "$(rl 'FIRST RULE: review only within the issue' "$up")" ]] &&
   (( $(rl 'FIRST RULE' "$up") < $(rl '^## ' "$up") )); then
  pass "13 the rendered standing prompt states the issue-scope rule before its first section"
else fail "13 prompt: $(head -15 "$up" 2>/dev/null)"; fi

# --- 12. re-review scope -----------------------------------------------------
R="$T/rr"; RB="$T/rr.git"
rr_g=(-c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
git "${rr_g[@]}" init -q --bare "$RB" && git "${rr_g[@]}" clone -q "$RB" "$R" 2>/dev/null
mkdir -p "$R/csi-spl-iac" && echo base >"$R/csi-spl-iac/README" && git -C "$R" add . && git -C "$R" "${rr_g[@]}" commit -qm base && git -C "$R" push -q origin HEAD:master
git -C "$R" switch -q -c lane
rr_c() { echo "$2" >"$R/$1" && git -C "$R" add "$1" && git -C "$R" "${rr_g[@]}" commit -qm "$1 $2"; }
rr_c a.txt one; rr_c b.txt two
# the stub gate: one line per call, the base it diffed from and the slot knob
printf '#!/bin/sh\necho "base=$PRE_PUSH_BASE slot=${PRE_PUSH_SLOT_PARTS-UNSET}" >>"%s"\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts="\n' "$T/rr.calls" >"$T/rr-gate.sh"
chmod +x "$T/rr-gate.sh"
rr() {  # one review-ready run; its line on stdout
  : >"$T/rr.calls"
  ( unset AGENT_ID; REVIEW_READY_TREE="$R" REVIEW_READY_BASE=origin/master REVIEW_READY_GATE="$T/rr-gate.sh" \
    REVIEW_READY_BRIEF=/nonexistent REVIEW_READY_LOG="$T/rr.log" REVIEW_READY_LAST="$T/rr.last" do_spl_review_ready 2>/dev/null ) | grep '^self-check:'
}
export REVIEW_READY_FIX_ONLY=on; rm -f "$T/rr.last"
line="$(rr)"; first="$(git -C "$R" rev-parse HEAD)"
[[ "$(cat "$T/rr.calls")" == "base=origin/master slot=UNSET" && "$line" == "self-check: $first PASS"* && "$(cat "$T/rr.last")" == "$first $R" ]] &&
  pass "12 first review: the whole change from origin/master, slots as before; the PASS sha is kept" || fail "12 first: $(cat "$T/rr.calls") | $line"
rr_c b.txt fixed
line="$(rr)"
[[ "$(cat "$T/rr.calls")" == "base=$first slot=" && "$line" == *"re-review: the fix only, ${first:0:12}.."* ]] &&
  pass "12 re-review: the gate diffs from the last PASS commit and takes no gate slot; read: says so" || fail "12 rereview: $(cat "$T/rr.calls") | $line"
echo "$first $R" >"$T/rr.last"
git -C "$R" switch -q master && rr_c m.txt moved && git -C "$R" push -q origin HEAD:master && git -C "$R" switch -q lane
git -C "$R" "${rr_g[@]}" rebase -q master 2>/dev/null; git -C "$R" fetch -q origin
copy="$(git -C "$R" rev-parse HEAD~1)"
rr >/dev/null
[[ "$copy" != "$first" && "$(cat "$T/rr.calls")" == "base=$copy slot=" ]] &&
  pass "12 after a rebase: the base is the last PASS commit's rebased copy (patch-id)" || fail "12 rebase: copy=${copy:0:12} first=${first:0:12} $(cat "$T/rr.calls")"
echo "$first $R" >"$T/rr.last"
REVIEW_READY_FIX_ONLY=off rr >/dev/null
[[ "$(cat "$T/rr.calls")" == "base=origin/master slot=UNSET" ]] && pass "12 switch off: the whole change, slots as before" || fail "12 off: $(cat "$T/rr.calls")"
echo "$(git -C "$R" rev-parse HEAD~1) $R" >"$T/rr.last"; git -C "$R" "${rr_g[@]}" commit -q --amend -m "b.txt amended" --allow-empty
git -C "$R" reset -q --soft HEAD~1; git -C "$R" "${rr_g[@]}" commit -q --amend -m "a+b squashed"
rr >/dev/null
[[ "$(cat "$T/rr.calls")" == "base=origin/master slot=UNSET" ]] && pass "12 the last PASS commit amended away (no patch-id match): the whole change" || fail "12 amended: $(cat "$T/rr.calls")"
echo "$(git -C "$R" rev-parse HEAD) $R" >"$T/rr.last"
rr >/dev/null
[[ "$(cat "$T/rr.calls")" == "base=origin/master slot=UNSET" ]] && pass "12 nothing new since the last PASS: the whole change" || fail "12 same: $(cat "$T/rr.calls")"
echo "$(git -C "$R" rev-parse HEAD) $T/other-tree" >"$T/rr.last"; rr_c c.txt three
rr >/dev/null
[[ "$(cat "$T/rr.calls")" == "base=origin/master slot=UNSET" ]] && pass "12 a record of another tree (a test fixture): never used, the whole change" || fail "12 other tree: $(cat "$T/rr.calls")"
unset REVIEW_READY_FIX_ONLY

echo "spl-review-standing: $fails failure(s)"
exit $(( fails > 0 ))
