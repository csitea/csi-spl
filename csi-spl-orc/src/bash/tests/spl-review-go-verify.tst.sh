#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (csi-spl-orc/src/bash/run/spl-review-go.func.sh,
#          spec 157 Rule 1, row B4, SPL-4101) sends GO <sha> to the author
#          only for a verified cross-vendor review PASS. This part: the
#          review-verified note of the other box, held messages checked
#          again, and the review that lies with another dispatch seat.
#          The sandbox and the helpers are in spl-review-go.inc.sh (SPL-9478:
#          one 4000-line file, now parts that run side by side; a case keeps
#          its number). It runs for real, so a change of these picks this part
#          too: do_spl_review_line_check, do_spl_lane_map,
#          do_spl_review_verify (its note), spl-dispatch-lease, test-lib.inc.sh.
#    53. the review-verified note of the other box (spec 206 F2, row R06,
#        SPL-7833; run() pins REVIEW_GO_REMOTE_VERIFY=0 for cases 1-52, which
#        test the holds as before; case 53 runs the default): GREEN rc 6 /
#        rc 7 / cross-box rc 3 accepted from role seat 1 of box B (c-001@B,
#        g-001@B); RED CONTROLS a forged line=ok from another agent of B
#        (c-513@boxb), seat 2 of B, a bare c-001, and seat 1 of another box
#        naming B in its text -> waits, then held, never GO; a note for
#        another msg or sha; line=rc1 -> rc 8; the carried brief: ENV=prd ->
#        rc 4, a test it names missing from ran: -> rc 12, a text that is not
#        the hashed one or author-brief=none -> rc 7; no note yet -> nothing
#        logged, the next tick checks again, past REVIEW_GO_VERIFY_WAIT -> the
#        hold as before; REVIEW_GO_REMOTE_VERIFY=0 -> rc 6 at once; rc 13:
#        RED CONTROL a PASS whose read: names an open W1, W 1 or w1 -> held;
#        (also W  1, W<TAB>1, W<NBSP>1, W1 isn't closed, W1 open, W2 closed);
#        W1-W3 closed, W1-W4 folded, w1 closed, W1 W2 N1 resolved -> GO;
#        a W1 inside free text (`3 fail (the W1 cases)`, SPL-8492) -> GO
#    57. cross-box reviewer's own slug (SPL-8592): a reviewer on another box
#        (no local lifetime brief, identity or worktree) whose PASS is for a
#        one-seat brief in dispatch/briefs/: RED CONTROL (rc 10 naming its
#        own slug on origin/master) via asks journal, hub asks, lane map
#        (<id>@<box> <id>-<slug>), standing table, or review-<slug> task ->
#        GO; local identity of the same id is never read for another box;
#        controls: a real two-seat pair (Review-Pair: / Review-Half:) still
#        waits at rc 10 for the other seat (and catches its FAIL), and the
#        WAIT line carries the cross-box reviewer's own slug so the second
#        seat's PASS sends the one GO.
#    62. a held message is checked again until its condition clears
#        (SPL-8755; SPL-8655's GO went by hand): RED CONTROLS rc 6 held past
#        REVIEW_GO_VERIFY_WAIT, then the review-verified note -> the next
#        tick sends the one GO; rc 10 (WAIT), then the awaited seat retires
#        with no line -> the one GO; the SPL-8655 pair (CODE rc 6, TESTS rc
#        10), then CODE's note -> one GO, TESTS deduplicated; a re-check
#        that still holds sends no second note and logs no second line;
#        controls: rc 8, rc 6 under REVIEW_GO_REMOTE_VERIFY=0 and a FAIL
#        stay seen
#    65. the review-verified note went to the previous lease holder
#        (SPL-8919): RED CONTROL rc 6 with the note in the archive of the
#        other dispatch seat (LEASE_MASTER c-003) -> GO; role seat 3 of
#        another vendor (g-003) and a LEASE_MASTER c-004 -> GO; controls
#        the note only in a non-dispatch agent's spool (c-513), no note at
#        all, a forged sender in the old holder's archive -> held rc 6
#    66. a reviewer whose title is no slug (SPL-8981, a-398@sat, title `R7
#        SPL-8919`): RED CONTROLS its spool dir retired, the brief only in
#        .retired/<id>.<gen>/lifetime/brief.md -> GO (was rc 3 on the gone
#        lifetime path; DRY_RUN=1 plans it); its dir live -> GO (was rc 10
#        on its own slug read as another seat); controls: no brief anywhere -> rc 3; a retired
#        brief of another slug, of a slug whose dispatch brief names another
#        author, of a slug that is not the seat's title -> rc 3; a live dir
#        with a slug title -> GO as before
#    67. a cross-box PASS whose author retired on a third box (SPL-8969,
#        SPL-8931: reviewer on boxb verified by c-001@boxb, author c-222@boxc
#        with no brief here, the holder on boxa): RED CONTROL the reviewer's
#        placed brief here (dispatch/briefs/<slug>.md, slug from the asks
#        journal) names the author brief on its `Author brief:` line and that
#        file's sha256 is the note's author-brief= -> PLAN GO (DRY_RUN=1; rc
#        7 before the fix) and one GO; controls: a sha256 mismatch, no
#        Author brief: line, author-brief=none, the row naming another
#        author box -> rc 7; a local reviewer with the same line -> GO
#        (today's path, no note)
#    69. the note names another copy of the verdict (SPL-9193; SPL-9085,
#        SPL-9319): RED CONTROLS the note of copy A with the sha256 of the
#        same review line, the message copy B -> GO (was the rc 6 / rc 3
#        wait); copy A's rc1 -> rc 8, also a rc1 note of this very msg under
#        a newer ok of copy A; controls: a review line of another sha,
#        verdict, reviewer or test, a sender that is not role seat 1 -> waits
#    67. the review lies with the other dispatch seat (SPL-9349): RED
#        CONTROLS the PASS with one seat, its note with the other, the lease
#        moved -> one GO, from the holder; one GO also when both mailboxes
#        hold the PASS (one id, two ids, cross-box) or the lease moves
#        between ticks; a FAIL in either mailbox (the pair's, a retired
#        sibling's) -> no GO; the two halves in two mailboxes -> one GO; the
#        note wait counts from the PASS over a move; controls: 61 min old, a
#        non-dispatch agent's mailbox, the lease on another box, an
#        Owner-go id sent by an agent
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"

# --- 53. the review-verified note of the other box (spec 206 F2, row R06, SPL-7833) -----------------------
# rc 6: the reviewer's log on boxb
M=50000000-0000-4000-8000-000000000001
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f"; waited "53. rc 6 with no note yet, 1 min old" $?
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. rc 6 with no note past REVIEW_GO_VERIFY_WAIT -> the hold as before" $? 6 "no review-verified note for this msg and sha from role seat 1 of boxb"
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY=0; refused "53. REVIEW_GO_REMOTE_VERIFY=0 (the undo): rc 6 at once" $? 6 "log is on box boxb: run the check there"
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 6: line=ok from c-001@boxb (role seat 1 of the reviewer's box)" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z g-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 6: seat 1 of boxb under another vendor letter (g-001@boxb)" $? $M
for bad in c-513@boxb c-001@boxc c-001 c-002@boxb; do
  reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
  vnote 20261028T120100Z "$bad" $M ok "review-verified on boxb by role seat 1 c-001@boxb" "author=c-222@boxa branch=review/c002-x"
  run50 REVIEW_GO_MSG="$f"; waited "53. RED CONTROL a forged line=ok from $bad (not role seat 1 of boxb) is ignored" $?
  run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL ... and after the wait it is held, never GO ($bad)" $? 6 "no review-verified note"
done
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb 50000000-0000-4000-8000-0000000000ff ok
vnote 20261028T120100Z c-001@boxb $M ok "" 0123456789abcdef0123456789abcdef01234567
run50 REVIEW_GO_MSG="$f"; waited "53. RED CONTROL a note for another msg, or for another sha, is not this one's" $?
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb $M rc1
run50 REVIEW_GO_MSG="$f"; refused "53. line=rc1 from boxb -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
# rc 7: the author on boxb
M=50000000-0000-4000-8000-000000000002
reset7() { reset; rbrief g-111 "c-222@boxb (claude), SPL-1" "${SHA:0:12}"; rm -rf "${S:?}/c-222"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M); }
reset7; run50 REVIEW_GO_MSG="$f"; waited "53. rc 7 with no note yet" $?
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix. Tests green."
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 7: the author brief from c-001@boxb, its hash checks (line=rc2 there: the log is here)" $? $M
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 $'Do: a small orc fix.\nThen ENV=prd ./run -a do_x.'
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL the carried brief names ENV=prd -> rc 4 (owner-go on the carried text)" $? 4 "owner-go keyword 'ENV=prd'"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix. Run bash csi-spl-orc/src/bash/tests/bar.tst.sh."
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL C4 reads the carried brief: bar.tst.sh not in ran: -> rc 12" $? 12 "bar.tst.sh"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix."
p=$(grep -l 'review-verified' "$S/c-002/inbox/"*.json) &&
  python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); m["body"]=m["body"].replace("small","ENV=prd"); json.dump(m,open(sys.argv[1],"w"))' "$p"
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL a carried text that is not the hashed brief -> rc 7" $? 7 "carries mismatch author brief"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2
run50 REVIEW_GO_MSG="$f"; refused "53. author-brief=none -> rc 7" $? 7 "carries none author brief"
reset7; vnote 20261028T120100Z c-222@boxb $M rc2 "Do: a small orc fix."
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL the author itself on boxb is not role seat 1 -> rc 7 after the wait" $? 7 "no review-verified note"
# cross-box rc 3: the reviewer on boxb, no brief for it here
M=50000000-0000-4000-8000-000000000003
reset3() { reset; rm -rf "${S:?}/g-111" "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxb "$(xline)" $M); }
reset3; run50 REVIEW_GO_MSG="$f"; waited "53. cross-box rc 3 with no note yet" $?
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN cross-box rc 3 (and rc 6): the author row and line=ok from c-001@boxb" $? $M
reset3; vnote 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; refused "53. a note with no author= -> rc 3" $? 3 "names no author=<id>@<box>"
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=g-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; refused "53. the note's author is still checked: same vendor -> rc 2" $? 2 "shares the vendor of author g-222"
reset3; vnote 20261028T120100Z c-001@boxa $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL seat 1 of this box (boxa) for a boxb reviewer -> rc 3" $? 3 "no review-verified note"
# the note is for the review message's own task: task= in its header, else its spool task_id
# is the review task or review-verify (the verifier's task, no task= written yet)
reset3; TASK=other-task vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note on another task, no task= -> rc 3" $? 3 "no review-verified note"
reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN the verifier's note on task review-verify, no task=" $? $M
reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note whose task= names another task -> rc 3" $? 3 "no review-verified note"
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL task= beats a matching spool task_id -> rc 3" $? 3 "no review-verified note"
RT=$TASK; reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$RT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on task review-verify whose task= names the review task" $? $M
RV_UUID=c0214d07-fc22-5ff7-bf61-571ddd64586a
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on relayed review-verify uuid5 task_id, no task=" $? $M
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note on relayed review-verify uuid5 whose task= names another task -> rc 3" $? 3 "no review-verified note"
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$RT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on relayed review-verify uuid5 whose task= names the review task" $? $M
NT="review-c-123"
NT_UUID="$(python3 -c 'import sys,uuid; print(uuid.uuid5(uuid.NAMESPACE_URL,"spool-task:"+sys.argv[1]))' "$NT")"
OLD_TASK="$TASK"
TASK="$NT_UUID"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a named review task relayed to uuid5 matched by note task=<local name>" $? $M
TASK="$NT"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT_UUID"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN reverse case: local named review task matched by note task=<relayed uuid5>" $? $M
TASK="$NT"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN local named review task matched by note task=<local name>" $? $M
TASK="$NT_UUID"; reset3; TASK="$NT" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN relayed named review task matched by note spool task_id=<local name> without task=" $? $M
TASK="$NT_UUID"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-name"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL relayed named review task whose task= names another name -> rc 3" $? 3 "no review-verified note"
# SPL-8493: the SPL-8395 row 2 fields (sat's c-003 held rc 6 VERIFY-WAIT on 2026-12-18): the review
# on its own uuid task, the reviewer's log on boxb; boxb's role seat 1 answers on the relayed
# review-verify uuid5 task_id with no task= (the note as the sender wrote it then), and with
# task=<the review task> (as it writes it since 2d3c7a33e); the note in the holder's archive/
M=50000000-0000-4000-8000-000000008493
TASK=403ec93e-0000-4000-8000-000000008493
vrc6() { TASK="$RV_UUID" msg 20261028T120100Z c-001@boxb "review-verified: $M $SHA line=ok author-brief=none$1" "5$(printf '%07d' "$RANDOM")-0000-4000-8000-000000008493" note archive >/dev/null; }
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f"; waited "53. SPL-8493 rc 6 on a uuid review task, no note yet" $?
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 ""
run50 REVIEW_GO_MSG="$f"; goed "53. SPL-8493 RED CONTROL rc 6: an archived note on the relayed review-verify uuid5, no task= -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 " author=c-222@boxa branch=review/c002-x task=$TASK"
run50 REVIEW_GO_MSG="$f"; goed "53. SPL-8493 rc 6: the note as the sender writes it now (task=<review task>) -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 " task=665f4b9c-787d-5511-bf62-54f5ec000000"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. SPL-8493 control rc 6: task= names another review task -> held" $? 6 "no review-verified note"
TASK="$OLD_TASK"
# the cron scan: a waiting message is checked again; the note arrives -> one GO
M=50000000-0000-4000-8000-000000000004
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50; [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "53. cron tick 1: waits, the message not marked seen" || fail "53. tick 1: gos=$(gos) log=$(cat "$LOG")"
vnote 20261028T120300Z c-001@boxb $M ok
run50; run50; [[ $(gos) == 1 && $(count "$LOG" "^PASS .* $M ") == 1 ]] && pass "53. ticks 2-3: the note arrived -> one GO" || fail "53. ticks: gos=$(gos) log=$(cat "$LOG")"
reset; run50 REVIEW_GO_VERIFY_WAIT=60; (( $? == 1 )) && grep -q 'FATAL REVIEW_GO_VERIFY_WAIT' "$T/out" && pass "53. a wait not below REVIEW_GO_MAX_AGE is refused" || fail "53. wait 60: $(tail -2 "$T/out")"
# rc 13: an open W in a PASS
M=50000000-0000-4000-8000-000000000005
r13 "RED CONTROL an open W1 with a file:line" 'W1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "W1..W5 blocking" '33/33 PASS; W1..W5 blocking' 13
r13 "W1 not fixed" 'W1 not fixed; 3 PASS' 13
r13 "W1 fixed. W2 a race" 'W1 fixed. W2 a race in x.sh' 13
r13 "RED CONTROL a space between W and the digits" 'W 1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "RED CONTROL the lower-case form" 'w1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "w1 and W 2 closed" 'w1 closed; W 2 fixed; 5 PASS' 0
r13 "RED CONTROL two spaces between W and the digits" 'W  1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
# a tab in the line: _spl_review_go_scan drops any review line holding a tab
# (since SPL-4101), so it never reaches a GO, before and after R06: rc 1
reset; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s#| read: 1 PASS 0 failures |#| read: W\t1 x.sh:12 drops the lock; 5 PASS |#")" $M)
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 ]] && grep -q "holds no review line" "$T/out" &&
  pass "53. rc 13: a tab between W and the digits: the scan drops the line, no GO (rc 1)" || fail "53. tab line rc=$rc gos=$(gos) out=$(cat "$T/out")"
# the reader itself, called directly: every whitespace run between W and the
# digits reads W1 (RED on 670ffbe41b: two spaces, tab, no-break space)
ow() { bash -c 'source "$0" && _spl_review_go_open_w "$1"' "$FUNC" "review: g-111@boxa grok PASS abc ran: x | read: $1 | log: y"; }
for v in 'W  1 x' $'W\t1 x' $'W\xc2\xa01 x' $'w \t 1 x'; do
  got=$(ow "$v"); rc=$?
  (( rc == 0 )) && [[ "$got" == W1 ]] && pass "53. rc 13 reader: $(printf %q "$v") reads an open W1" || fail "53. reader $(printf %q "$v") rc=$rc got=$got"
done
r13 "RED CONTROL a no-break space between W and the digits" $'W 1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "RED CONTROL a negated close: isn't closed" "W1 isn't closed; 5 PASS" 13
r13 "RED CONTROL a negated close: cannot be closed" 'W1 cannot be closed; 5 PASS' 13
r13 "RED CONTROL a comma splits clauses: W1 open, W2 closed" 'W1 open, W2 closed; 5 PASS' 13
r13 "RED CONTROL the close word follows another ref: W1 open, W2 and N1 closed" 'W1 open, W2 and N1 closed; 5 PASS' 13
r13 "W1, W2 and N1-N4 verified fixed" 'W1, W2 and N1-N4 verified fixed; 5 PASS' 0
r13 "W1 W2 N1 resolved" 'W1 W2 N1 resolved; 5 PASS' 0
r13 "W1 at a file:line fixed" 'W1 csi-spl-orc/x.sh:43 fixed; 5 PASS' 0
r13 "a code-span W1 stays held" '`W1` csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "W1-W3 closed" '0 W, 0 N; W1-W3 and N1-N3 closed on the delta; 9 PASS' 0
r13 "W1 and W2 closed in one clause" 'W1 closed (a) and W2 closed (b); unit 18/18' 0
r13 "W1-W4 folded" 'W1-W4 folded cleanly; hygiene rc 0' 0
r13 "no W at all" '5 PASS, 0 failures' 0
# SPL-8492: a W<n> inside free text of read: (a red-control count) is no
# finding; only a W<n> where a finding line starts is (RED on 60a28ae19)
r13 "RED CONTROL SPL-8492 a W1 inside a test-count phrase GOs" 'section 53 alone 0 fail head, 4 fail with origin/master funcs, 3 fail (the W1 cases) with b674dce8 funcs' 0
r13 "SPL-8492 an open W1 after a count still holds" 'section 53 alone 0 fail head, W1 csi-spl-orc/x.sh:12 drops the lock' 13
r13 "SPL-8492 an open bold W1 after a label still holds" 'blocking: **W1** x.sh:12 drops the lock; 5 PASS' 13

# --- 57. cross-box reviewer's own slug: its own brief is never its sibling (SPL-8592) --------------------
# a-333@boxb reviewed $SHA for c-222@boxa; boxa holds dispatch/briefs/a003-spl8475-agy-reviewer.md,
# no $S/a-333, no local identity for boxb's a-333, no local worktree.
cat >"$T/hub57.sh" <<'HUB57'
#!/bin/sh
if [ "$1" = ask ]; then cat "$ASKS_JSON"; exit 0; fi
st=""; while [ $# -gt 0 ]; do [ "$1" = --state ] && st="$2"; shift; done
jq -c --arg st "$st" '{lanes: [.lanes[] | select($st == "" or .state == $st)]}' "$LANES_JSON"
HUB57
chmod +x "$T/hub57.sh"
M57=57000000-0000-4000-8000-000000000001
# reset57 [extra-brief-lines] [task-id]: cross-box reviewer a-333@boxb verified via review-verified note
reset57() {
  reset; rm -rf "${S:?}/a-333" "$S/agents"
  dbrief a003-spl8475-agy-reviewer "c-222@boxa (claude)" "Seat brief: R7 review of spl8475"
  [[ -z "${1:-}" ]] || printf '%s\n' "$1" >>"$S/dispatch/briefs/a003-spl8475-agy-reviewer.md"
  : >"$T/s/lanes.json"
  printf '{"asks":[]}\n' >"$T/s/asks.json"
  local t="${2:-$TASK}"
  f=$(TASK="$t" msg 20261028T115900Z a-333@boxb "$(line a-333 agy PASS "" boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M57)
  TASK="$t" vnote 20261028T120100Z c-001@boxb $M57 ok - "author=c-222@boxa branch=review/c002-x"
}
ask57() {
  mkdir -p "$S/asks"
  jq -cn --arg id "$1" --arg r "$2" --arg p "$3" --arg u "$4" \
    '{ask_id:$id,state:"done",reason:$r,placement:$p,updated_at:$u}' >"$S/asks/$1.json"
}

# 1. Local asks journal placement record (no hub/lane-map needed) + local id collision control
reset57
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
live a-333 c002-other-local
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ $M57 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "57. RED CONTROL: cross-box one-seat PASS (placed via asks journal, ignoring local a-333 title) -> GO, no rc 10" ||
  fail "57. asks journal rc=$rc gos=$(gos) waits=$(waits) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# 2. Stale ask vs newer matching ask for reused cross-box id
reset57
ask57 57000000-0000-4000-8000-0000000000a0 "placed: a-333@boxb" "agy:c002-stale-other" "2026-10-28T10:00:00Z"
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. newer matching ask wins over older ask for reused cross-box id -> GO" ||
  fail "57. stale ask rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 3. Hub asks book (no local asks journal, no lane row)
reset57
printf '{"asks":[{"ask_id":"57000000-0000-4000-8000-0000000000a2","state":"done","reason":"placed: a-333@boxb","placement":"agy:a003-spl8475-agy-reviewer","updated_at":"2026-10-28T11:50:00Z"}]}\n' >"$T/s/asks.json"
run50 LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub57.sh" ASKS_HUB_CMD="$T/hub57.sh" \
  LANES_JSON="$T/s/lanes.json" ASKS_JSON="$T/s/asks.json" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box one-seat PASS (placed via hub asks book) -> GO" ||
  fail "57. hub asks rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 4. Lane map branch <id>-hand-<box>-<slug> when brief file has bare <slug>.md (review-verified rc 3 -> brief="")
reset57
lanes "a-333@boxb|a-333-hand-boxb-a003-spl8475-agy-reviewer|unrelated scope"
run50 LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub57.sh" ASKS_HUB_CMD="$T/hub57.sh" \
  LANES_JSON="$T/s/lanes.json" ASKS_JSON="$T/s/asks.json" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box lane map branch a-333-hand-boxb-<slug> with bare <slug>.md brief -> GO" ||
  fail "57. lane hand branch rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 5. Standing seat table (review-standing.tsv) when brief was resolved via review-verified (brief="")
reset57
printf '1730116000\ta-333@boxb\tc-222\t%s\ta003-spl8475-agy-reviewer\t%s/none.md\tbusy\tc-002@boxa\n' "${SHA:0:12}" "$T/s" >"$S/dispatch/review-standing.tsv"
run50 REVIEW_STANDING_TSV="$S/dispatch/review-standing.tsv" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box standing seat in review-standing.tsv -> GO" ||
  fail "57. standing tsv rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 6. Review message task_id review-<slug> (no asks, no lane map, no standing tsv)
reset57 "" "review-a003-spl8475-agy-reviewer"
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box message on task review-<slug> -> GO" ||
  fail "57. task review-slug rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 7. Real two-seat pair (Review-Pair: / Review-Half:) still waits at rc 10 for the other seat, and logs its own slug on WAIT
reset57 $'Review-Half: CODE\nReview-Pair: a003-spl8475-grok-r7'
dbrief a003-spl8475-grok-r7 "c-222@boxa (claude)" "Seat brief: R7 tests of spl8475"
printf 'Review-Half: TESTS\nReview-Pair: a003-spl8475-agy-reviewer\n' >>"$S/dispatch/briefs/a003-spl8475-grok-r7.md"
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
live g-111 a003-spl8475-grok-r7
run50 REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ $M57 $TASK c-222 a-333 $SHA a003-spl8475-agy-reviewer$" "$LOG" &&
  grep -qE 'other review seat\(s\): a003-spl8475-grok-r7[.;]' "$T/s/sent.log" &&
  ! grep -q 'seat(s):.*a003-spl8475-agy-reviewer' "$T/s/sent.log"; then
  pass "57. two-seat pair: cross-box seat waits rc 10 for the other seat only, WAIT records its own slug"
else fail "57. pair wait rc=$rc gos=$(gos) waits=$(waits) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
# Second seat's PASS sees the WAIT line and sends the one GO
rbrief g-111 "c-222@boxa (claude)" "${SHA:0:12}"
rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
M57_2=57000000-0000-4000-8000-000000000002
f2=$(msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" $M57_2)
run50 REVIEW_GO_MSG="$f2"; rc=$?
(( rc == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ $M57_2 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "57. two-seat pair: second seat's PASS matches cross-box WAIT -> GO" ||
  fail "57. pair second rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# 8. Two-seat cross-box PASS resolved via review-verified (brief="") still catches other seat's FAIL
reset57 $'Review-Half: CODE\nReview-Pair: a003-spl8475-grok-r7'
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
msg 20261028T115000Z g-111@boxb "$(line g-111 grok FAIL | sed 's/^review: g-111@boxa/review: g-111@boxb/')" 57000000-0000-4000-8000-0000000000f1 result archive >/dev/null
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'FAIL from g-111@boxb on this sha' "$T/s/sent.log" &&
  pass "57. two-seat pair: cross-box seat resolved via review-verified still holds on other seat's FAIL" ||
  fail "57. pair fail rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 62. a held message is checked again until its condition clears (SPL-8755) ------------------------------
# sixtytwo <case> <rc> <gos> <holds> [extra test]: the tick's rc 0, the GO count and the holder's note count
sixtytwo() {
  if (( $2 == 0 )) && [[ $(gos) == "$3" && $(holds) == "$4" ]] && eval "${5:-true}"; then pass "$1"
  else fail "$1: rc=$2 gos=$(gos) (want $3) holds=$(holds) (want $4) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
# (a) rc 6: the review-verified note of boxb arrives after the hold (SPL-8655 CODE msg 0cf30b87)
M=62000000-0000-4000-8000-000000000001
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. rc 6 held past the verify wait, a later tick still held: the holder told once, one refused line" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=6 ") == 1 ]]'
vnote 20261028T122000Z c-001@boxb $M ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. RED CONTROL the note arrives after the rc 6 hold -> the next tick sends the one GO, the tick after it nothing" $? 1 1 \
  '[[ $(count "$LOG" "^PASS ") == 1 ]] && grep -qE "^PASS [^ ]+ $M $TASK c-222 g-111 $SHA$" "$LOG"'
# (b) rc 10: the seat it waits for retires with no review line (re-placed, case 17) after the WAIT
M=62000000-0000-4000-8000-000000000002
reset16; live a-333 c002-x-agy-strings
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M >/dev/null
run; run
sixtytwo "62. rc 10 WAIT, a later tick still waits: one WAIT line, the holder told once" $? 0 1 '[[ $(waits) == 1 ]]'
rm -f "$S/agents/a-333.json"
run; run
sixtytwo "62. RED CONTROL the awaited seat retires with no line after the WAIT -> the next tick sends the one GO" $? 1 1 \
  'grep -qE "^PASS [^ ]+ $M $TASK c-222 g-111 $SHA$" "$LOG" && [[ $(waits) == 1 ]]'
# (c) the SPL-8655 pair: CODE held rc 6 (its log on boxb), TESTS then rc 10 waiting for CODE; the note comes
M1=62000000-0000-4000-8000-000000000003 M2=62000000-0000-4000-8000-000000000004
reset16; live a-333 c002-x-agy-strings
msg 20261028T115800Z a-333@boxa "$(line a-333 agy PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M1 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M2 >/dev/null
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. the pair: CODE held rc 6, TESTS rc 10, a later tick: no GO, each told once" $? 0 2 \
  '[[ $(count "$LOG" "review-go $M1 action=refused rc=6 ") == 1 && $(waits) == 1 ]]'
vnote 20261028T122000Z c-001@boxb $M1 ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. RED CONTROL the pair: CODE's note arrives -> one GO, one PASS row, TESTS deduplicated" $? 1 2 \
  '[[ $(count "$LOG" "^PASS ") == 1 && $(count "$LOG" "review-go $M2 action=dedup ") == 1 ]]'
# (d) controls: a final verdict stays seen
M=62000000-0000-4000-8000-000000000005
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
vnote 20261028T120100Z c-001@boxb $M rc1
run50 REVIEW_GO_NOW=$LATE; vnote 20261028T122000Z c-001@boxb $M ok; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. control: rc 8 (line=rc1 from boxb) is final: a later line=ok note sends no GO" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=8 ") == 1 ]]'
M=62000000-0000-4000-8000-000000000006
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50 REVIEW_GO_REMOTE_VERIFY=0; vnote 20261028T120100Z c-001@boxb $M ok; run50
sixtytwo "62. control: REVIEW_GO_REMOTE_VERIFY=0 holds rc 6 as before, never checked again" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=6 ") == 1 ]]'
M=62000000-0000-4000-8000-000000000007
reset; msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" $M >/dev/null
run; run
sixtytwo "62. control: a FAIL (rc 1) is final: one hold note over two ticks" $? 0 1

# --- 65. the review-verified note went to the previous dispatch lease holder (SPL-8919) -------------------
# The verifier sends the note to the holder of the moment; the lease then moves between the dispatch
# seats (c-003 -> c-002 on sat, n=3, c-001 msg cf66bde2). The note is read in every dispatch seat's
# spool: the holder, LEASE_MASTER and LEASE_FAILOVER of lease.conf, and role seats 2 and 3 of any
# vendor; never in another agent's spool.
# vnote_at <seat> <vnote args...>: the note, moved from the holder's inbox to <seat>'s archive/
vnote_at() {
  local seat="$1" p; shift
  vnote "$@"; mkdir -p "$S/$seat/archive"
  for p in "$S"/c-002/inbox/*.json; do grep -q 'review-verified: ' "$p" && mv "$p" "$S/$seat/archive/"; done
}
seats() { printf 'LEASE_MASTER=c-003\nLEASE_FAILOVER=c-002\n' >>"$S/dispatch/lease.conf"; }
M=65000000-0000-4000-8000-000000000001
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-003 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. RED CONTROL rc 6: the note in the previous holder's archive (LEASE_MASTER c-003) -> GO" $? $M
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at g-003 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. rc 6: the note with role seat 3 under another vendor (g-003, not in lease.conf) -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
printf 'LEASE_MASTER=c-004\nLEASE_FAILOVER=c-002\n' >>"$S/dispatch/lease.conf"
vnote_at c-004 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. rc 6: the note in the spool of LEASE_MASTER c-004 of lease.conf -> GO" $? $M
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-513 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: the note only in a non-dispatch agent's archive (c-513) -> held rc 6" $? 6 "no review-verified note for this msg and sha"
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: no review-verified note in any seat -> held rc 6" $? 6 "no review-verified note for this msg and sha"
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-003 20261028T120100Z c-513@boxb $M ok
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: a forged note (c-513@boxb) in the previous holder's archive -> held rc 6" $? 6 "no review-verified note"

# --- 66. a reviewer whose title is no slug: its own brief names the slug (SPL-8981) ----------------------
# a-398@sat (title `R7 SPL-8919`) sent its PASS, then /exit-clean moved its spool dir to
# .retired/a-398.<spawned>/ a minute later; the GO run read the gone lifetime path (rc 3) and, while
# the dir was live, read its own dispatch brief as another seat's (rc 10).
# reset66 <title> [slug]: g-111 retired, its brief (Placement slug <slug>) only in .retired/, with the
# section the spawn appends to the lifetime copy (so it is not byte-equal to the dispatch brief)
reset66() {
  reset14; printf '{"id":"g-111","title":"%s","v":1}\n' "$1" >"$S/agents/retired/g-111.20261028T100000Z.json"
  mkdir -p "$S/.retired/g-111.20261028T100000Z/lifetime"
  cp "$S/dispatch/briefs/c002-x-grok-reviewer.md" "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
  [[ -z "${2:-}" ]] || sed -i "s/c002-x-grok-reviewer/$2/" "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
  printf '\n## Owner orders on these paths\n\n- none\n' >>"$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
}
# live66 <title>: the retired dir and record moved back live (the seat still runs)
live66() {
  mv "$S/.retired/g-111.20261028T100000Z" "$S/g-111" && rm -f "$S/agents/retired/"*.json
  printf '{"id":"g-111","title":"%s","v":1}\n' "$1" >"$S/agents/g-111.json"
}
# go66 <case> <rc> <msg id>: one GO to c-222, its PASS line, no WAIT
go66() {
  if (( $2 == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $SHA$" "$LOG" && ! grep -q WAIT "$LOG"; then
    pass "$1: one GO, no WAIT"
  else fail "$1: rc=$2 gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
M=66000000-0000-4000-8000-0000000000
reset66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}01)
run REVIEW_GO_MSG="$f"; go66 "66. RED CONTROL the spool dir retired, the brief only in .retired/ (title 'R7 SPL-1')" $? ${M}01
reset66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}08)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxa on task $TASK" "$T/out" && [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]] &&
  pass "66. the same, DRY_RUN=1: GO planned, nothing sent or logged" || fail "66. dry run rc=$rc out=$(tail -3 "$T/out")"
reset66 "R7 SPL-1"; live66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}02)
run REVIEW_GO_MSG="$f"; go66 "66. RED CONTROL the dir live, title 'R7 SPL-1': its own dispatch brief is not another seat" $? ${M}02
reset66 "R7 SPL-1"; rm -f "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}03)
run REVIEW_GO_MSG="$f"; refused "66. control: no brief anywhere" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 "R7 SPL-1" c002-y-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}04)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief of another slug (no dispatch brief of it)" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 "R7 SPL-1" c002-y-grok-reviewer; pbrief c002-y-grok-reviewer "$(prose | sed 's/c-222@boxa/c-333@boxa/')"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}05)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief whose slug's dispatch brief names another author" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 c002-z-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}06)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief whose slug is not the seat's title" $? 3 "author not assigned in $S/dispatch/briefs/c002-z-grok-reviewer.md"
reset66 c002-x-grok-reviewer; live66 c002-x-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}07)
run REVIEW_GO_MSG="$f"; go66 "66. control: a live dir with a slug title -> GO as before" $? ${M}07

# --- 67. a cross-box PASS whose author retired on a third box (SPL-8969) ---------------------------------
# a-333@boxb reviewed $SHA for c-222@boxc (retired, no $S/c-222 here); boxa holds the reviewer's placed
# brief dispatch/briefs/c003-spl8969-r7.md (its slug from the asks journal) and the author's
# dispatch/briefs/c003-spl8969-author.md; c-001@boxb's note carries author-brief=<sha256 of that file>.
M67=67000000-0000-4000-8000-000000000001
AB67="Do: a small orc fix. Tests green."
# reset67 [line|-|none] [author cell] [author brief text]: the fixture above (- the default Author brief: line, none: no line)
reset67() {
  reset; rm -rf "${S:?}/a-333" "$S/agents" "$S/c-222" "$S/asks"
  dbrief c003-spl8969-r7 "${2:-c-222@boxc (claude)}" "Seat brief: R7 review of spl8969"
  local l="${1:--}"
  [[ "$l" == - ]] && l="Author brief: \`$S/dispatch/briefs/c003-spl8969-author.md\`"
  [[ "$l" == none ]] || printf '%s\n' "$l" >>"$S/dispatch/briefs/c003-spl8969-r7.md"
  printf '%s\n' "${3:-$AB67}" >"$S/dispatch/briefs/c003-spl8969-author.md"
  : >"$T/s/lanes.json"
  ask57 67000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:c003-spl8969-r7" "2026-10-28T11:50:00Z"
  f=$(msg 20261028T115900Z a-333@boxb "$(line a-333 agy PASS "" boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M67)
  vnote 20261028T120100Z c-001@boxb $M67 ok "$AB67" "author=c-222@boxc branch=review/c002-x"
}
reset67
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE DRY_RUN=1; rc=$?
(( rc == 0 && $(gos) == 0 && $(holds) == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxc on task $TASK" "$T/out" && ! grep -q '^PLAN HOLD' "$T/out" &&
  pass "67. RED CONTROL: cross-box reviewer, author retired on boxc, the reviewer brief's Author brief: hashes to the note's author-brief= -> PLAN GO (dry run)" ||
  fail "67. dry rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset67
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 )) && grep -qE "^PASS [^ ]+ $M67 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "67. the same, sent -> one GO, one PASS row" || fail "67. go rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset67 - "" "Do: a small orc fix. Tests green. Then more."
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the named file's sha256 is not the note's author-brief= -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67 none
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the reviewer brief has no Author brief: line -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67; rm -f "$S"/c-002/inbox/*review-5*.json
vnote 20261028T120100Z c-001@boxb $M67 ok - "author=c-222@boxc branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the note's author-brief=none -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67 - "c-222@boxd (claude)"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the reviewer brief's row names another author box -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67; rm -rf "${S:?}/c-222"; rbrief g-111 "c-222@boxc (claude), SPL-1" "${SHA:0:12}"
printf 'Author brief: %s\n' "$S/dispatch/briefs/c003-spl8969-author.md" >>"$S/g-111/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 67000000-0000-4000-8000-000000000002)
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 )) && grep -qE "^PASS [^ ]+ 67000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "67. control: a local reviewer whose brief names the Author brief: -> GO, no note needed (today's path)" ||
  fail "67. local rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# --- 69. the note names another copy of the verdict (SPL-9193) -------------------------------------------
# A reviewer sends one verdict to several seats, one msg_id each; the verifier notes one copy (A) and
# logs the rest dup-of, while review-go here received copy B (SPL-9085 01cffce3, SPL-9319 6d42e5eb).
# cnote <file-ts> <msg id> <line state> <review line>: the note of copy <msg id>, with its second line
cnote() {
  msg "$1" c-001@boxb "review-verified: $2 $SHA line=$3 author-brief=none author=c-222@boxa branch=review/c002-x task=$TASK
review-line-sha256: $(printf '%s' "$4" | sha256sum | cut -d' ' -f1)" "6$(printf '%07d' "$RANDOM")-0000-4000-8000-000000000069" note >/dev/null
}
A=69000000-0000-4000-8000-00000000000a M=69000000-0000-4000-8000-00000000000b
reset69() { reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); }
reset69; cnote 20261028T120100Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; goed "69. RED CONTROL rc 6: the note names copy A, the message is copy B, one review line" $? $M
reset3; cnote 20261028T120100Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; goed "69. cross-box rc 3 (and rc 6): copy A's note carries author= and line=ok to copy B" $? $M
reset69; cnote 20261028T120100Z $A rc1 "$(xline)"
run50 REVIEW_GO_MSG="$f"; refused "69. copy A's line=rc1 is carried over, never upgraded -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
reset69; cnote 20261028T120100Z $M rc1 "$(xline)"; cnote 20261028T120130Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; refused "69. a note for this very msg (rc1) goes before a newer ok of copy A -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
for c in "another sha:s/ $SHA / 0123456789abcdef0123456789abcdef01234567 /" "another verdict:s/ PASS / FAIL /" "another reviewer:s/g-111/g-112/g" "another test in ran:s/foo.tst.sh/bar.tst.sh/"; do
  reset69; cnote 20261028T120100Z $A ok "$(xline | sed "${c##*:}")"
  run50 REVIEW_GO_MSG="$f"; waited "69. control: copy A's review line has ${c%%:*}" $?
done
reset69; cnote 20261028T120100Z $A ok "$(xline)"
p=$(grep -l 'review-line-sha256' "$S/c-002/inbox/"*.json) && sed -i 's/c-001@boxb/c-513@boxb/' "$p"
run50 REVIEW_GO_MSG="$f"; waited "69. control: copy A's note from an agent that is not role seat 1 of boxb" $?

# --- 67. the review lies with the other dispatch seat (SPL-9349) ------------------------------------------
# The lease moves between c-003 and c-002; the tick read only the holder's mailbox, so a PASS that waited
# for its review-verified note when the lease moved was never read again (sat, n=2: SPL-9339 PASS cc0366ca,
# SPL-8944 lost 33 h). Now each tick reads every dispatch seat's mailbox; only the holder sends.
C3=../c-003/inbox
reset67b() { reset "$@"; seats; mkdir -p "$S/c-003/inbox" "$S/c-003/archive"; }
# lease_to <seat[@box]>: the dispatch lease moves
lease_to() { printf '%s %s\n' "$1" "$(( $(date +%s) - 5 ))" >"$S/dispatch/lease"; }
# notes: every hold / wait note, whoever the holder is (holds() counts c-002's only)
notes() { count "$T/s/sent.log" ' --kind note --task review-go '; }
# went <case> <rc> <gos> <notes> [extra test]
went() {
  if (( $2 == 0 )) && [[ $(gos) == "$3" && $(notes) == "$4" ]] && eval "${5:-true}"; then pass "$1"
  else fail "$1: rc=$2 gos=$(gos) (want $3) notes=$(notes) (want $4) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
ONE='[[ $(count "$LOG" "^PASS ") == 1 ]]'
M=67000000-0000-4000-8000-0000000000
# (a) SPL-9339: the PASS with c-003, a tick waits for the note, the lease moves, the note reaches c-002
reset67b c-003@boxa; rm -rf "$T/s/logs"
msg 20261028T115900Z g-111@boxa "$(xline)" ${M}01 result $C3 >/dev/null
run50; went "67. the PASS with holder c-003, no note yet: waits, nothing sent or logged" $? 0 0 '[[ ! -s "$LOG" ]]'
lease_to c-002@boxa; vnote 20261028T120100Z c-001@boxb ${M}01 ok
run50; went "67. RED CONTROL the lease moved to c-002, the PASS in c-003's mailbox, its note in c-002's -> one GO, from the holder c-002" $? 1 0 \
  "$ONE"' && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"'
lease_to c-003@boxa; run50; lease_to c-002@boxa; run50
went "67. the lease moves back and again: no second GO" $? 1 0 "$ONE"
# (b) SPL-8944: the PASS (and its note) with c-002, the lease with c-003
reset67b c-003@boxa; rm -rf "$T/s/logs"
msg 20261028T115900Z g-111@boxa "$(xline)" ${M}02 result archive >/dev/null; vnote_at c-003 20261028T120100Z c-001@boxb ${M}02 ok
run50; went "67. RED CONTROL the PASS in c-002's archive, its note in c-003's, holder c-003 -> one GO from c-003" $? 1 0 \
  "$ONE"' && grep -q "^SEND --from c-003 --to c-222@boxa " "$T/s/sent.log"'
# (c) one GO per sha: the same message in both mailboxes; two copies under two ids
reset67b; for d in inbox $C3; do msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}03 result $d >/dev/null; done
run DRY_RUN=1; went "67. the same message in both mailboxes, dry run: one PLAN GO" $? 0 0 '[[ $(count "$T/out" "^PLAN GO ") == 1 ]]'
run; lease_to c-003@boxa; run
went "67. the same message in both mailboxes, the lease moved between two ticks -> one GO" $? 1 0 "$ONE"
reset67b; msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}04 result $C3 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}05 >/dev/null
run; lease_to c-003@boxa; run
went "67. one PASS sent to both seats under two ids -> one GO, one dedup, no hold" $? 1 0 "$ONE"' && [[ $(count "$LOG" "action=dedup") == 1 ]]'
# the reviewer on boxb (no brief here): only the copy the note names GOes, the other is a duplicate, no hold
reset67b; rm -rf "${S:?}/g-111" "$T/s/logs"
msg 20261028T115800Z g-111@boxb "$(xline)" ${M}06 result $C3 >/dev/null; msg 20261028T115900Z g-111@boxb "$(xline)" ${M}07 >/dev/null
vnote 20261028T120100Z c-001@boxb ${M}07 ok "" "author=c-222@boxa branch=review/c002-x task=$TASK"
run50; run50 REVIEW_GO_NOW=$LATE
went "67. a cross-box PASS sent to both seats, the note names one copy -> one GO, the other copy a dedup, never a hold" $? 1 0 \
  "$ONE"' && [[ $(count "$LOG" "review-go ${M}06 action=dedup author=c-222 ") == 1 ]]'
# (d) a FAIL in either mailbox stops the GO
for d in "$C3|inbox" "inbox|$C3"; do
  reset67b; half g-111 TESTS c002-x-code-r7; paired ${M}08
  msg 20261028T115000Z a-333@boxb "$(line a-333 agy FAIL | sed 's/^review: a-333@boxa/review: a-333@boxb/')" ${M}08 result "${d%|*}" >/dev/null
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}09 result "${d#*|}" >/dev/null
  run; run; went "67. RED CONTROL two seats, the FAIL in ${d%|*}, the PASS in ${d#*|} -> no GO, the WAIT names the FAIL" $? 0 2 \
    '! grep -q "^PASS " "$LOG" && grep -q "FAIL from a-333@boxb on this sha" "$T/s/sent.log"'
done
reset17; seats; mkdir -p "$S/c-003/archive"
msg 20261028T100000Z m-874@boxa "$(line m-874 mistral FAIL)" ${M}10 result ../c-003/archive >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}11 >/dev/null
run; went "67. RED CONTROL a retired sibling seat's FAIL (2 h old) in the other mailbox still holds the GO" $? 0 1 '[[ $(waits) == 1 ]]'
# (e) the two-seat rule over two mailboxes, the lease moving between the halves
reset67b c-003@boxa; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}12 result $C3 >/dev/null
run; went "67. the CODE half's PASS with c-003: WAIT, no GO" $? 0 1 '[[ $(waits) == 1 ]]'
lease_to c-002@boxa; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}13 >/dev/null
run; run; went "67. the TESTS half's PASS with c-002 after the move -> the one GO" $? 1 1 "$ONE"
reset67b; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}14 result $C3 >/dev/null; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}15 >/dev/null
run; run; went "67. RED CONTROL both halves in one tick, one in each mailbox -> one GO" $? 1 1 "$ONE"
# (f) the wait for a note counts from the PASS (11:59, 20 min): the move at 12:10 does not restart it
reset67b c-003@boxa; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" ${M}16 result $C3 >/dev/null
run50 REVIEW_GO_NOW=2026-10-28T12:10:00Z; lease_to c-002@boxa; run50 REVIEW_GO_NOW=2026-10-28T12:18:00Z
went "67. 19 min after the PASS, the lease moved at 11 min: still waits" $? 0 0 '[[ ! -s "$LOG" ]] && grep -q "(19 of 20 min)" "$T/out"'
run50 REVIEW_GO_NOW=2026-10-28T12:19:00Z; run50 REVIEW_GO_NOW=2026-10-28T12:20:00Z
went "67. RED CONTROL 20 min after the PASS: held rc 6, the holder c-002 told once" $? 0 1 \
  '[[ $(holds) == 1 && $(count "$LOG" "review-go ${M}16 action=refused rc=6 ") == 1 ]]'
# (g) controls: the age limit, a non-dispatch agent's mailbox, the lease on another box
reset67b; msg 20261028T105900Z g-111@boxa "$(line g-111 grok PASS)" ${M}17 result $C3 >/dev/null
run; went "67. control: a PASS 61 min old in the other mailbox is not read" $? 0 0 '[[ ! -s "$LOG" ]]'
reset67b; mkdir -p "$S/c-513/inbox"; msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}18 result ../c-513/inbox >/dev/null
run; went "67. control: a PASS in a non-dispatch agent's mailbox (c-513) is not read" $? 0 0 '[[ ! -s "$LOG" ]]'
reset67b c-002@boxb; msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}19 result $C3 >/dev/null
run; went "67. control: the lease held on another box: nothing sent here" $? 0 0 '[[ ! -s "$LOG" ]]'
# (h) the owner's go with the other seat; the same words from an agent are none
for w in "HUM-10|1|0|RED CONTROL an Owner-go message in the other mailbox lets the GO through" "c-513|0|1|control: an Owner-go id sent by an agent (c-513) is no owner go"; do
  IFS='|' read -r who g h what <<<"$w"
  reset67b; abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
  msg 20261028T110000Z "$who" "go for the IAM change" 4b8ef139-0000-4000-8000-000000000000 note $C3 >/dev/null
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}20 >/dev/null
  run; went "67. $what" $? "$g" "$h"
done

parts_end spl-review-go-verify
