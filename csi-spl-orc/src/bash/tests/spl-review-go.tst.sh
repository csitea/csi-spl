#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (csi-spl-orc/src/bash/run/spl-review-go.func.sh,
#          spec 157 Rule 1, row B4, SPL-4101) sends GO <sha> to the author
#          only for a verified cross-vendor review PASS. This part: the
#          verdict, vendor, assignment, branch, log and line checks, the GO
#          itself, the cron scan, the lease, the install cron, the duplicate
#          copy, the N notes and the owner's sign-off on a high change.
#          run() pins REVIEW_GO_LANDER=0: the lander of a GO (SPL-8655) is counted in
#          spl-review-go-lander.tst.sh. The other parts: -brief, -seats,
#          -land, -verify.
#          The sandbox and the helpers are in spl-review-go.inc.sh (SPL-9478:
#          one 4000-line file, now parts that run side by side; a case keeps
#          its number). It runs for real, so a change of these picks this part
#          too: do_spl_review_line_check, do_spl_dispatch_lease,
#          spl-review-verdict, spl-risk-tier, test-lib.inc.sh.
#     1. RED CONTROL a FAIL verdict -> rc 1, no GO, one hold note, refused
#     2. RED CONTROL reviewer and author share the vendor -> rc 2, no GO
#     3. RED CONTROL the reviewer's brief does not assign the author -> rc 3
#     4. RED CONTROL the author brief names owner-go keywords (APPLY,
#        do-provision, ENV=prd) with no Owner-go line -> rc 4; an Owner-go
#        id that is no HUM message -> rc 4; one that is -> GO
#     5. RED CONTROL the branch moved past the reviewed sha -> rc 5
#     6. RED CONTROL the reviewer's log is on another box -> rc 6
#     7. the author brief is not on this box -> rc 7
#     8. a docs-only line (no test in ran:), a test not in the log -> rc 8
#     9. GREEN a valid PASS -> rc 0, GO <sha> to the author on the row's
#        task from the holder, the PASS line in automation.log; a failed send
#        (rc 1) logs nothing, queues no lander and is retried. RED CONTROL
#        (SPL-9069) the sender's exit 14 (author retired on this machine) and
#        exit 8 (author not live on its box): 3 cron ticks -> one GO try, the
#        PASS recorded, one lander carrying the GO, one WARN, no hold, no retry
#    10. the cron scan: the holder's spool, once per message, only from the
#        reviewer the line names, only within REVIEW_GO_MAX_AGE (a wider
#        window reads the older copy, deduplicated as in case 33)
#    11. the lease held elsewhere, stale, none -> nothing; never written
#    12. the dry run prints PLAN, sends and logs nothing
#    13. the install cron: dry run, one exact line, idempotent, check, remove;
#        RED CONTROL the installed line run as cron runs it, SPOOL_ROOT unset,
#        under run.sh's set -u: on the default spool root, no unbound
#        variable (both live ticks died on line 96, SPL-4316)
#    15. RED CONTROL a PASS header whose read: says FAIL (g-161's `grok PASS
#        ... read: JUDGMENT FAIL W1`, msg 95d5ed90) -> rc 1, no GO; control: a
#        red control's FAIL count in read: -> GO (SPL-4251)
#        a count labelled R<n> or control right before a W<n> label -> GO; bare
#        and labelled FAIL W<n> and a count with no such label stay held
#        (SPL-5148)
#        SPL-9450: cases 1, 9 and 15 check the VERDICT row of each verdict in
#        dispatch/verdicts.log (FAIL header / read / open-w, PASS pass)
#        planted red controls' `-> FAIL 3,19` / `-> 0 failed` results and
#        their `W<n> plants:` labels -> GO; a JUDGMENT FAIL W1, a FAIL W2 or an
#        open W2 beside them stay held (SPL-8943)
#    33. one PASS under two msg ids (b48-01, a result and a note across a
#        lease handoff): RED CONTROLS both copies in one tick -> one GO, no
#        hold, one PASS row, one action=dedup line, `1 GO(s) sent`; the next
#        tick sends and writes nothing; a third copy by REVIEW_GO_MSG -> rc 0,
#        no GO; a fourth copy on a dry run -> PLAN SKIP, no PLAN GO, the log
#        unchanged; control: a PASS on a new sha for the same author -> GO
#    38. an agy seat that fell back to a claude-* model (spec 184 section
#        10, SPL-6757; owner HUM-10, t1 6a27166d, msg d3d760e2 "ANY") reviews
#        a claude author: its line names the model's vendor (claude), its
#        record says so -> GO; check [2] reads the id letter (a- vs c-), so a
#        plain claude seat on that row is still refused (case 2)
#    64. an N<n> note never holds a land (spec 208 Part 5, SPL-8345): a PASS
#        whose read: names open N1, N2 -> rc 0, the one GO, both notes open
#        in dispatch/n-notes-queue.tsv (task, reviewer, sha, clause); the
#        same message again adds no row; a closed N3 is not queued; the dry
#        run prints PLAN N-NOTE and writes no queue. RED CONTROL the hook cut
#        from the action (REVIEW_GO_FUNC) -> no row; an N1 made blocking ->
#        rc 13
#    70. the owner's sign-off on a high change (spec 208 section 3.3,
#        SPL-9257): medium -> GO; RED CONTROLS high with no sign-off id ->
#        held rc 19, no GO, the holder told once, a second run adds nothing;
#        REVIEW_GO_SIGNOFF = a HUM-10 message on the task -> the held one
#        GOes; an id that is no human's message -> held; the author brief's
#        Owner-go: id -> GO; REVIEW_GO_SIGNOFF with no REVIEW_GO_MSG -> FATAL
#    70b. (W2) a stale origin/master: a high commit landed on master and the
#        reviewed medium head is rebased onto it -> medium, GO; also when only
#        the head is not here yet; origin master fetched once per run; a
#        failed fetch -> held as unread, the fetch named
#    70c. (W3) an unread tier (no yq; no table; the fetch) is held, the reason
#        said, the holder told once; the cause gone, the next cron run sends
#        the GO with no sign-off; read as high then -> the sign-off hold
#    70d. (W4) a fenced Owner-go: line, an owner message of another task that
#        names neither the issue key nor the sha (a longer key, SPL-12 for
#        SPL-1, is another issue) -> held, the line says why, from the brief
#        and from REVIEW_GO_SIGNOFF; the change's Discussion:, Task:, issue
#        key or sha -> GO
#    70e. (W5) two PASSes on one high sha: one hold note, a second run none,
#        a valid sign-off exactly one GO
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"

# --- 1. RED CONTROL: FAIL verdict ----------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 01000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; refused "1. RED CONTROL: a FAIL verdict escalates" $? 1 "REVIEW FAIL from g-111@boxa"
grep -qE "^VERDICT [^ ]+ 01000000-0000-4000-8000-000000000001 [^ ]+ g-111@boxa FAIL $SHA header$" "$S/dispatch/verdicts.log" && pass "1. SPL-9450: its VERDICT row says FAIL (header)" || fail "1. SPL-9450: its VERDICT row says FAIL (header): $(cat "$S/dispatch/verdicts.log" 2>&1)"
grep -q 'REJECT' "$T/s/sent.log" && fail "1. a REJECT was sent" || pass "1. no automated REJECT or send-back"

# --- 2. RED CONTROL: same vendor ------------------------------------------------------
reset
rbrief c-333 "c-222@boxa (claude)" "${SHA:0:12}"; rlog c-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
f=$(msg 20261028T115900Z c-333@boxa "$(line c-333 claude PASS)" 02000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "2. RED CONTROL: same vendor (claude reviews claude) refused" $? 2 "shares the vendor of author c-222"

# --- 3. RED CONTROL: unassigned reviewer ----------------------------------------------
reset
rbrief g-111 "c-999@boxa" "0123456789ab" 99999999-0000-4000-8000-000000000000
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 03000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "3. RED CONTROL: a brief whose row is neither the sha nor the task refused" $? 3 "are not in $S/g-111/lifetime/brief.md; its author is c-999"
reset
rm -rf "$S/g-111/lifetime"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 03000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "3. an unplaced reviewer (no lifetime brief) refused" $? 3 "unplaced reviewer"

# --- 4. RED CONTROL: owner-go keywords --------------------------------------------------
reset
abrief c-222 "terraform step 030-cloud-run-hub APPLY, dev then prd: make do-provision ENV=prd"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "4. RED CONTROL: an APPLY / do-provision / ENV=prd brief with no Owner-go line refused" $? 4 "owner-go keyword 'APPLY'"
reset
abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "4. an Owner-go id that is no HUM message here refused" $? 4 "is no HUM-<n> message"
reset
abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
msg 20261028T110000Z HUM-10 "go for the IAM change" 4b8ef139-0000-4000-8000-000000000000 note archive >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "4. control: an Owner-go id that is a HUM-10 message lets the GO through" || fail "4. owner-go ok rc=$rc out=$(tail -3 "$T/out")"
for kw in 'DRY_RUN=0' 'PROBE_PRD_GO' 'billing' 'service account key' '/etc/hosts' 'do-tf-apply'; do
  reset; abrief c-222 "run it with $kw here"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000007)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 4 )) && [[ $(gos) == 0 ]] || fail "4. keyword '$kw' not refused (rc $rc)"
done
pass "4. each keyword (DRY_RUN=0, PROBE_PRD_GO, billing, service account key, /etc/, do-tf-apply) refused alone"
reset; abrief c-222 "deployed dev AND prd; cite the issue key; appliance names stay"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && pass "4. bare prd, key and 'appliance' are no owner-go keywords" || fail "4. false positive rc=$rc out=$(tail -2 "$T/out")"

# --- 5. RED CONTROL: branch moved ---------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 05000000-0000-4000-8000-000000000005)
echo c >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam more && "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/c002-x
run REVIEW_GO_MSG="$f"; refused "5. RED CONTROL: the branch moved past the reviewed sha refused" $? 5 "branch 'review/c002-x' on origin is"
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 6. RED CONTROL: remote log --------------------------------------------------------------
reset
rm -rf "$T/s/logs"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/@boxa /@boxb /')" 06000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "6. RED CONTROL: a log on box boxb refused (never fetched)" $? 6 "log is on box"

# --- 7. the author brief is not here -----------------------------------------------------------
reset
rm -rf "$S/c-222"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 07000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "7. an author brief not on this box refused (not verified)" $? 7 "has no brief on this box"

# --- 8. the review line check ---------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'git diff --stat; do_check_dist_hygiene')" 08000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; refused "8. a docs-only line (no test in ran:) refused" $? 8 "ran: names no test"
reset
rlog g-111 "git status"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 08000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; refused "8. a test ran: names but the log never ran refused" $? 8 "MISSING foo.tst.sh"

# --- 9. GREEN ------------------------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)"$'\n\nW1 none.' 09000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"; then
  pass "9. GREEN: GO <sha> to c-222@boxa on the row's task, from the holder"
else fail "9. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; fi
if [[ $(count "$LOG") == 1 ]] && grep -qE "^PASS 20[0-9-]+T[0-9:]+Z 09000000-0000-4000-8000-000000000009 $TASK c-222 g-111 $SHA$" "$LOG"; then
  pass "9. automation.log: PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>"
else fail "9. log=$(cat "$LOG" 2>/dev/null)"; fi
grep -qE "^VERDICT [^ ]+ 09000000-0000-4000-8000-000000000009 [^ ]+ g-111@boxa PASS $SHA pass$" "$S/dispatch/verdicts.log" && pass "9. SPL-9450: its VERDICT row says PASS" || fail "9. SPL-9450: its VERDICT row says PASS: $(cat "$S/dispatch/verdicts.log" 2>&1)"
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "9. the same message again sends no second GO" || fail "9. resent rc=$rc gos=$(gos)"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 09000000-0000-4000-8000-00000000000a)
run REVIEW_GO_MSG="$f" SEND_RC=1; rc=$?
(( rc == 9 )) && [[ ! -s "$LOG" ]] && pass "9. a failed GO send logs nothing (the next run tries again)" || fail "9. send fail rc=$rc log=$(cat "$LOG")"
# SPL-9069: the author exited after its READY (owner 67117faf): spool-send
# exits 14 (retired on this machine) or 8 (the box guard: the id is not live on
# its box). The PASS is recorded and the lander queued as on a delivered GO
# (the lander stubbed: it records the sha and the rc it carries), one WARN
# names the rc; never tried again (was: rc 9, no PASS, no lander, b20-01).
lander9() { count "$T/lander9" "^LANDER $SHA gone=$1\$"; }
for src in 8 14; do
  reset; : >"$T/lander9"
  id="b2000000-0000-4000-8000-$(printf %012d "$src")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; rc=$?
  for _ in 1 2; do run SEND_RC=$src REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; done
  if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 && $(lander9 "$src") == 1 && $(count "$LOG") == 1 ]] &&
    grep -qE "^PASS 20[0-9-]+T[0-9:]+Z $id $TASK c-222 g-111 $SHA$" "$LOG"; then
    pass "9. SPL-9069: an exited author (send rc $src) -> rc 0, the PASS recorded, one lander carrying the GO, no hold, no retry in 3 ticks"
  else fail "9. SPL-9069: send rc $src -> rc=$rc gos=$(gos) holds=$(holds) landers=$(count "$T/lander9") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
  reset; : >"$T/lander9"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src
  [[ $(count "$T/out" "^WARN msg $id: GO to c-222@boxa not delivered (spool-send rc $src): author exited: GO carried by the lander$") == 1 ]] &&
    pass "9. SPL-9069: send rc $src logs one WARN naming the rc and 'author exited: GO carried by the lander'" ||
    fail "9. SPL-9069: rc $src WARN out=$(tail -3 "$T/out")"
done
reset; : >"$T/lander9"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" b2000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f" SEND_RC=1 REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander9'; }"; rc=$?
run SEND_RC=1 REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander9'; }"
(( rc == 9 )) && [[ $(gos) == 2 && $(holds) == 0 && ! -s "$LOG" && ! -s "$T/lander9" ]] &&
  pass "9. control: a transient send failure (rc 1) -> rc 9, retried, no PASS, no lander" ||
  fail "9. control: rc 1 -> rc=$rc $(gos) sends, $(holds) hold note(s), log $(count "$LOG"), landers $(count "$T/lander9")"
reset; : >"$T/lander9"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" b2000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f" REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(lander9 '') == 1 ]] && ! grep -q 'author exited' "$T/out" &&
  pass "9. control: a delivered GO (rc 0) -> one lander, no gone rc, no 'author exited' WARN" ||
  fail "9. control: rc 0 -> rc=$rc gos=$(gos) landers=$(cat "$T/lander9") out=$(tail -3 "$T/out")"
# b21-01: spool-send.sh exits 5, 6 and 7 AFTER it delivered the message (no
# live window, the pane holds typed text, the agent exited: its header). The
# GO is recorded once with a WARN naming the rc, never sent again.
for src in 5 6 7; do
  reset
  id="b2100000-0000-4000-8000-00000000000$src"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  for _ in 1 2 3; do run SEND_RC=$src; done
  if [[ $(gos) == 1 && $(holds) == 0 && $(count "$LOG") == 1 ]] &&
    grep -qE "^PASS 20[0-9-]+T[0-9:]+Z $id $TASK c-222 g-111 $SHA$" "$LOG"; then
    pass "9. b21-01: send rc $src (delivered, pane not rung): one GO, the PASS recorded, no resend"
  else fail "9. b21-01: send rc $src (delivered) -> $(gos) GO(s) in 3 ticks; automation.log PASS lines: $(count "$LOG" '^PASS '); $(grep -c 'tries again' "$T/out") 'tries again' in the last tick"; fi
  reset
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src; rc=$?
  (( rc == 0 )) && grep -q "delivered but its pane was not rung (spool-send rc $src)" "$T/out" &&
    pass "9. b21-01: send rc $src returns 0 and WARNs with the rc" || fail "9. b21-01: rc $src -> rc=$rc out=$(tail -2 "$T/out")"
done

# --- 10. the cron scan -----------------------------------------------------------------------------
reset
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 10000001-0000-4000-8000-000000000001 result archive >/dev/null
msg 20261028T115900Z c-002 "fwd: $(line g-111 grok PASS)"$'\n'"$(line g-111 grok PASS)" 10000002-0000-4000-8000-000000000002 >/dev/null
msg 20261028T100000Z g-111@boxa "$(line g-111 grok PASS)" 10000003-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 10000004-0000-4000-8000-000000000004 task >/dev/null
run; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -q "^PASS .* 10000001-0000-4000-8000-000000000001 " "$LOG" && [[ $(count "$LOG") == 1 ]]; then
  pass "10. one GO: a relayed copy, an hour-old message and a kind task message are not read"
else fail "10. rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
run; [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "10. the next tick sends nothing again" || fail "10. retick gos=$(gos)"
# the older message is the same PASS (author, sha): read, then deduplicated, no second GO (b48-01)
run REVIEW_GO_MAX_AGE=180; [[ $(gos) == 1 && $(count "$LOG" '^[^ ]* review-go 10000003-0000-4000-8000-000000000003 action=dedup ') == 1 ]] &&
  pass "10. control: a wider window reads the older message (a duplicate PASS: dedup, no second GO)" || fail "10. window gos=$(gos) log=$(cat "$LOG")"
# spec 033 K.3 (T024): a kind that routes as a note (SPOOL_NOTE_KINDS) is read like a note
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 10000005-0000-4000-8000-000000000005 docs >/dev/null
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -q "^PASS .* 10000005-0000-4000-8000-000000000005 " "$LOG" &&
  pass "10. a review line in a docs message is read: one GO" || fail "10. docs rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 10000005-0000-4000-8000-000000000005 >/dev/null
run; run; [[ $(holds) == 1 && $(gos) == 0 ]] && pass "10. a refusal is told to the holder once, not every tick" || fail "10. holds=$(holds)"
run REVIEW_GO_MAX_AGE=x; (( $? == 1 )) && grep -q 'FATAL REVIEW_GO_MAX_AGE' "$T/out" && pass "10. a bad REVIEW_GO_MAX_AGE is refused" || fail "10. bad max"

# --- 11. the lease -----------------------------------------------------------------------------------
for lease in "c-002@sat 5" "c-002@boxa 999" "none 0"; do
  # shellcheck disable=SC2086 # holder and age, split on purpose
  reset $lease
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 11000000-0000-4000-8000-000000000001 >/dev/null
  [[ "$lease" == none* ]] && rm -f "$S/dispatch/lease"
  run; rc=$?
  if (( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -qE 'another machine|no live dispatch lease holder' "$T/out"; then
    pass "11. lease '$lease': nothing sent on this machine"
  else fail "11. lease '$lease' rc=$rc out=$(tail -3 "$T/out")"; fi
done
reset
cp -p "$S/dispatch/lease" "$T/lease.before"
run; cmp -s "$T/lease.before" "$S/dispatch/lease" && [[ ! -e "$S/dispatch/lease.log" ]] &&
  pass "11. the lease is read, never written" || fail "11. the lease changed"

# --- 12. dry run ----------------------------------------------------------------------------------------
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 12000000-0000-4000-8000-000000000001 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 12000002-0000-4000-8000-000000000002 >/dev/null
run DRY_RUN=1; rc=$?
if (( rc == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxa on task $TASK" "$T/out" && grep -q '^PLAN HOLD msg 12000002-0000-4000-8000-000000000002 (rc 1)' "$T/out" &&
  [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]]; then
  pass "12. the dry run prints PLAN GO and PLAN HOLD, sends and logs nothing"
else fail "12. rc=$rc out=$(tail -4 "$T/out")"; fi

# --- 13. the install cron ---------------------------------------------------------------------------------
mkdir -p "$T/bin"
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc"
# the shared checkout's ./run: run.sh's set -u, the action under test, the
# lease and the spool read stubbed (it never reads the live root it defaults to)
cat >"$SRC/csi-spl-orc/run" <<'EOF'
#!/bin/bash
set -u -o pipefail
do_log() { echo "$*"; }
do_require_bin() { return 0; }
for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
source "$STUB_FUNC"
spl_lease_init() { LEASE_DIR="$STUB_DIR"; LEASE_STALE=180; }
spl_lease_conf() { :; }
_spl_review_go_holder() { echo c-002; }
_spl_review_go_scan() { echo "SCAN $2" >>"$STUB_DIR/scan.log"; }
"$2"
EOF
chmod +x "$SRC/csi-spl-orc/run"
printf '*/3 * * * * other job # csi-spl:desk-reconcile\n* * * * * x # csi-spl:review-go-not-this\n' >"$T/crontab"
cron() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PATH="$T/bin:$PATH" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" \
    REVIEW_GO_CRON_LOG_DIR="$T/log" "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_review_go_install_cron' >"$T/o" 2>&1
}
before="$(md5sum <"$T/crontab")"
cron; rc=$?
[[ $rc -eq 0 && "$(md5sum <"$T/crontab")" == "$before" ]] && grep -q 'do_spl_review_go >> .*/cron.out 2>&1 # csi-spl:review-go$' "$T/o" &&
  pass "13. dry run: the diff, nothing written" || fail "13. dry rc=$rc $(cat "$T/o")"

# --- 13a. no override: the log dir derives from SPL_VAR_APP_DIR (r75-01) ----------
cron REVIEW_GO_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -qF "flock -n $T/var/review-go/review-go.cron.lock " "$T/o" && grep -qF ">> $T/var/review-go/cron.out 2>&1" "$T/o" && [[ ! -e "$T/var" ]] &&
  pass "13a. no override: the lock and cron.out sit under \$SPL_VAR_APP_DIR/review-go, a dry run creates nothing" || fail "13a. derived log dir rc=$rc $(cat "$T/o")"
cron REVIEW_GO_CRON_ACTION=check && fail "13. check passed with no line" || pass "13. check fails while not installed"
cron DRY_RUN=0; rc=$?
# shellcheck disable=SC2016 # $HOME stays literal in the line
want="* * * * * cd $SRC/csi-spl-orc && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:\$HOME/.local/bin flock -n $T/log/review-go.cron.lock env DRY_RUN=0 ./run -a do_spl_review_go >> $T/log/cron.out 2>&1 # csi-spl:review-go"
[[ $rc -eq 0 ]] && grep -qxF "$want" "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'review-go-not-this$' "$T/crontab" &&
  pass "13. DRY_RUN=0: one exact every-minute line, the other lines kept" || fail "13. install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
mkdir -p "$T/stub"
# shellcheck disable=SC2016 # the line is run by a fresh shell, as cron does
env -u SPOOL_ROOT PROJ_PATH="$PROJ_ROOT" STUB_FUNC="$FUNC" STUB_DIR="$T/stub" bash -c "$(grep '# csi-spl:review-go$' "$T/crontab" | cut -d' ' -f6-)"; rc=$?
if (( rc == 0 )) && grep -qxF 'SCAN /var/spool-hub/c-002' "$T/stub/scan.log" && ! grep -q 'unbound variable' "$T/log/cron.out"; then
  pass "13. RED CONTROL: the installed line, SPOOL_ROOT unset, set -u: reads the default spool root"
else fail "13. installed line rc=$rc scan=$(cat "$T/stub/scan.log" 2>/dev/null) out=$(tail -3 "$T/log/cron.out" 2>/dev/null)"; fi
cp "$T/crontab" "$T/ct.1"; cron DRY_RUN=0
cmp -s "$T/crontab" "$T/ct.1" && [[ $(grep -c '# csi-spl:review-go$' "$T/crontab") == 1 ]] && pass "13. a second install changes nothing" || fail "13. idempotent: $(cat "$T/crontab")"
cron REVIEW_GO_CRON_ACTION=check && grep -q 'OK the review GO is installed' "$T/o" && pass "13. check passes once installed" || fail "13. check: $(cat "$T/o")"
cron DRY_RUN=0 REVIEW_GO_CRON_ACTION=remove
! grep -q '# csi-spl:review-go$' "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'review-go-not-this$' "$T/crontab" &&
  pass "13. remove takes only its line" || fail "13. remove: $(cat "$T/crontab")"
cron REVIEW_GO_CRON_ACTION=bogus; rc=$?
(( rc == 1 )) && grep -q 'FATAL REVIEW_GO_CRON_ACTION' "$T/o" && pass "13. a bad action is refused" || fail "13. bad action rc=$rc"

# --- 15. a PASS header whose read: says FAIL -------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; JUDGMENT FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a PASS header whose read: says JUDGMENT FAIL W1" $? 1 "read: says FAIL"
grep -qE "^VERDICT [^ ]+ 15000000-0000-4000-8000-000000000001 [^ ]+ g-111@boxa FAIL $SHA read$" "$S/dispatch/verdicts.log" && pass "15. SPL-9450 (review r2 W1): its VERDICT row says FAIL (read)" || fail "15. SPL-9450 (review r2 W1): its VERDICT row says FAIL (read): $(cat "$S/dispatch/verdicts.log" 2>&1)"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, red control 2 FAIL, restored 9 PASS/')" 15000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. control: a red control's FAIL count in read: still GOes" || fail "15. red-control count rc=$rc out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, R1 14 FAILED, R2 8 FAILED, R3 2 FAILED; W1 of 3ff77bed closed: page and clear hop/')" 15000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. a red control's FAIL count right before a W<n> label still GOes" || fail "15. count before W<n> rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a bare FAIL W1 at a clause start" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; R1 FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a label R1 is no count, R1 FAIL W1 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, red control 2 FAILED; W1 of 3ff77bed closed/')" 15000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. a count labelled control right before a W<n> label still GOes" || fail "15. control count before W<n> rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
i=0
for shape in '3 FAILED: W1 a.sh:3 drops the lock' '1 FAIL W1 a.sh:3 drops the lock' 'JUDGMENT: 3 FAILED, W1 open' 'case 3 FAIL W1' '#4 FAIL W1' 'R-1 FAIL W1' 'R 1 FAIL W1' '| 3 FAILED | W1 |'; do
  i=$((i + 1)); reset
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s/read: 1 PASS 0 failures/read: 9 PASS; $shape/")" "15000000-0000-4000-8000-00000000001$i")
  run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a count with no red-control label is held: $shape" $? 1 "read: says FAIL"
done
# SPL-8943: c-854's SPL-8843 PASS (msg 733ee894) reported its planted red controls as
# `W1 plants: ... -> FAIL 3,19` and `-> 0 failed; W3 plants:`; c-003 had to GO by hand
plants='head usage 0 failed; origin/master tree 23 failed (no usage op, rc 2) both runs; W1 plants: 401 same-bytes cat-back -> FAIL 3,19; 401 cp -p+mv (inode only, mtime kept) -> FAIL 3,19; 200 same-bytes cat-back -> FAIL 1,3,19; previous test file (a60ea5a2b) vs the 401 plants -> 0 failed, so the new bytes+inode+mtime snap is what catches them; W2 plants: 403 jq expiresAt rewrite -> FAIL 19; 403 touch only -> FAIL 19; previous tests vs both -> 0 failed; W3 plants: no token -> request sent anyway -> FAIL 4b (grew 1), 5; unreadable -> other FATAL line -> FAIL 4b only; head green after each plant removed. Module suites on head 04e389a4f in a git worktree: agy-login-forms 32/0, spl-agent-cred-sync 62/0, spl-agent-login-check 74/0, spl-agent-login-proof 16/0, spl-agent-login-usage 24/0, spl-agent-login2-sync 31/0, spl-auth-replica-heal 5/0, spl-auth-replica-newest 19/0, spl-auth-replica 67/0, spl-laptop-box-login 11/0, ws-login-copy 35/0 (pass/fail). My error, reported: first run of spl-auth-replica and -newest from a git-archive export (no .git) was red 6 and 9 on head AND on origin/master alike; in git worktrees (origin/master 0300b45cb and head) both 0 failed. No WUI change, no e2e selected. Live usage endpoint not called; no token printed. NOT RUN CODE review of agent-login-cred.sh/func/spec: CODE half, c003-spl8843-r3-reviewer. N1: snap() covers the 5 known files only; a plant that writes a NEW sibling (cp -p $LC_FILE $LC_FILE.bak-cred-x on 401) stays green (0 failed); a dir listing in snap() would catch it; not a W, the code writes no such file. N2 (the known one, agent-login-cred.sh:498): a mode-000 login says "login has no access token", the wrong cause, and case 4b now pins that exact text, so a later message fix must change the test too; fails closed (rc 1, no request, no token out), so it should NOT block; file it as its own small fix. N3: case 4b counts as PASS when run as root (skip printed as pass); as non-root here it really ran.'
pline() { local l; l="$(line g-111 grok PASS)"; echo "${l/read: 1 PASS 0 failures/read: $1}"; }
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants")" 15000000-0000-4000-8000-000000000021)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. planted red controls' -> FAIL results and W<n> plants: labels in read: still GO (SPL-8943)" || fail "15. plants rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; JUDGMENT FAIL W1 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000022)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and a JUDGMENT FAIL W1 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; FAIL W2 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000023)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and a bare FAIL W2 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; W2 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000024)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and an open W2 finding is held" $? 13 "open blocking finding(s) in read: (W2)"
grep -qE "^VERDICT [^ ]+ 15000000-0000-4000-8000-000000000024 [^ ]+ g-111@boxa FAIL $SHA open-w$" "$S/dispatch/verdicts.log" && pass "15. SPL-9450: an open W finding's VERDICT row says FAIL (open-w)" || fail "15. open-w VERDICT: $(cat "$S/dispatch/verdicts.log" 2>&1)"

# --- 33. one PASS under two msg ids sends one GO (b48-01) -----------------------------------------------
# a reviewer sent its PASS to the old holder as a result and to the new one as a note: two GOs, two PASS rows
reset
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000001 result >/dev/null
msg 20261028T115810Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000002 note >/dev/null
run; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 && $(count "$LOG" '^PASS ') == 1 && $(count "$LOG" " action=dedup author=c-222 sha=$SHA$") == 1 )) &&
  grep -q '1 GO(s) sent' "$T/out" &&
  pass "33. RED CONTROL: two copies of one PASS in one tick -> one GO, no hold, one PASS row, one dedup line" ||
  fail "33. one tick rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
n=$(wc -l <"$LOG")
run; rc=$?
(( rc == 0 && $(gos) == 1 && $(wc -l <"$LOG") == n )) && grep -q '0 GO(s) sent' "$T/out" &&
  pass "33. the next tick sends nothing and writes nothing" ||
  fail "33. second tick rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
f=$(msg 20261028T115820Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000003 note)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 && $(count "$LOG" '^PASS ') == 1 )) &&
  pass "33. RED CONTROL: a third copy by REVIEW_GO_MSG -> rc 0, no GO, no hold" ||
  fail "33. REVIEW_GO_MSG copy rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
f=$(msg 20261028T115825Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000004 note)
n=$(wc -l <"$LOG")
run DRY_RUN=1 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(wc -l <"$LOG") == n )) && ! grep -q '^PLAN GO ' "$T/out" &&
  grep -q '^PLAN SKIP msg 33000000-0000-4000-8000-000000000004 (duplicate PASS for c-222 ' "$T/out" &&
  pass "33. RED CONTROL: a dry run on a fourth copy -> PLAN SKIP, no PLAN GO, the log unchanged" ||
  fail "33. dry run rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
echo d >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam sha2 && "${G[@]}" -C "$T/repo" push -q -f origin HEAD:refs/heads/review/c002-x
SHA2=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
rbrief g-111 "c-222@boxa (claude), SPL-1" "${SHA2:0:12}"
f=$(msg 20261028T115830Z g-111@boxa "$(SHA=$SHA2 line g-111 grok PASS)" 33000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 2 && $(count "$LOG" '^PASS ') == 2 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA2" "$T/s/sent.log" &&
  pass "33. control: a PASS on a new sha for the same author -> GO" ||
  fail "33. new sha rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 38. an agy fallback review seat on a claude-* model, claude author (SPL-6757) ---------------------
reset
rbrief a-444 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-444 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
printf '{"at":"%s","model":"claude-sonnet-5-5-high","effective_vendor":"claude","review":true,"why":"a review seat (owner d3d760e2): x"}\n' "$NOW" \
  >"$S/a-444/lifetime/agy-fallback.json"
f=$(msg 20261028T115900Z a-444@boxa "$(line a-444 claude PASS)" 38000000-0000-4000-8000-000000000038)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"; then
  pass "38. an agy fallback seat's claude-model PASS on a claude author's row: GO (owner d3d760e2)"
else fail "38. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; fi

# --- 64. an N<n> note never holds a land; it goes to the cleanup queue (spec 208 Part 5, SPL-8345) ---
NQ="$S/dispatch/n-notes-queue.tsv"
nline() { line g-111 grok PASS | sed 's/ | read: 1 PASS 0 failures | / | read: 1 PASS 0 failures; N1 rename the helper; N2 the comment at foo.sh:12 is stale; N3 closed | /'; }
reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
goed "64. a PASS with open N1, N2 in read:" $rc 64000000-0000-4000-8000-000000000001
if [[ $(count "$NQ") == 2 ]] && grep -qxF "${SHA:0:12}-N1	open	$(awk -F'\t' 'NR == 1 { print $3 }' "$NQ")	$TASK	g-111@boxa	$SHA	N1	-	N1 rename the helper" "$NQ" &&
  grep -q "^${SHA:0:12}-N2	open	.*	N2	-	N2 the comment at foo.sh:12 is stale$" "$NQ" && ! grep -q -- '-N3	' "$NQ"; then
  pass "64. N1, N2 open in n-notes-queue.tsv (task, reviewer, sha, clause); the closed N3 is not queued"
else fail "64. queue=$(cat "$NQ" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$NQ") == 2 ]] && pass "64. the same message again: no second GO, no second row" ||
  fail "64. again rc=$rc gos=$(gos) rows=$(count "$NQ")"
reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ ! -e "$NQ" && $(gos) == 0 ]] && grep -q "^PLAN N-NOTE N1 ${SHA:0:12} g-111@boxa: N1 rename the helper$" "$T/out" &&
  pass "64. the dry run prints PLAN N-NOTE, writes no queue" || fail "64. dry rc=$rc queue=$(cat "$NQ" 2>/dev/null) out=$(tail -3 "$T/out")"
# mutant <out> <from> <to>: a copy of the action with one text replaced (it must be there)
mutant() { python3 -c 'import sys; s=open(sys.argv[1]).read(); assert sys.argv[3] in s; open(sys.argv[2],"w").write(s.replace(sys.argv[3],sys.argv[4]))' "$FUNC" "$@"; }
mutant "$T/nohook.func.sh" 'spl_n_notes_enqueue "$line"' ': "$line"'
mutant "$T/nblock.func.sh" 'W = re.compile(r"\bw ?([0-9]+)\b")' 'W = re.compile(r"\b[wn] ?([0-9]+)\b")'
FUNC0="$FUNC"; FUNC="$T/nohook.func.sh"; reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?; FUNC="$FUNC0"
(( rc == 0 )) && [[ ! -s "$NQ" ]] && pass "64. RED CONTROL the hook cut: GO, but no row (the queue assertion above sees it)" ||
  fail "64. RED CONTROL no hook rc=$rc rows=$(count "$NQ")"
FUNC0="$FUNC"; FUNC="$T/nblock.func.sh"; reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?; FUNC="$FUNC0"
(( rc == 13 && $(gos) == 0 )) && pass "64. RED CONTROL an N1 made blocking: rc 13, no GO (the GO assertion above sees it)" ||
  fail "64. RED CONTROL N blocks rc=$rc gos=$(gos)"

# --- 70. the owner's sign-off on a high change (SPL-9257) -------------------------------------------------------
HI="RISK_TIERS_CNF=$T/tiers.yaml" M=70000000-0000-4000-8000-0000000000 OK70=4b8ef139-0000-4000-8000-000000000070
printf 'high:\n  - "a.txt"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers.yaml"
# pass70 <nn> [file-ts]: the PASS of g-111 as message ${M}<nn>; its file in $f
pass70() { f=$(msg "${2:-20261028T115900Z}" g-111@boxa "$(line g-111 grok PASS)" "$M$1"); }
# owner70 <task> <text> [from]: the message $OK70, of HUM-10, on that task, in the holder's archive
owner70() {
  local TASK="$1"
  rm -f "$S/c-002/archive/"*4b8ef139*; msg 20261028T110000Z "${3:-HUM-10}" "$2" $OK70 note archive >/dev/null
}
# go70 / held70 <case> <rc> [grep in the output]: one GO, no hold; or rc 19 and no GO
go70() { if (( $2 == 0 )) && [[ $(gos) == 1 ]] && grep -q -- "${3:-.}" "$T/out"; then pass "$1"; else fail "$1: rc=$2 gos=$(gos) out=$(tail -3 "$T/out")"; fi; }
held70() { if (( $2 == 19 )) && [[ $(gos) == 0 ]] && grep -q -- "${3:-.}" "$T/out"; then pass "$1"; else fail "$1: rc=$2 gos=$(gos) out=$(tail -3 "$T/out")"; fi; }
reset; pass70 01; run REVIEW_GO_MSG="$f"; go70 "70. medium: one GO, no sign-off asked" $? "${SHA:0:12} is risk tier medium$"
reset; pass70 03
run REVIEW_GO_MSG="$f" "$HI"; refused "70. RED CONTROL: high with no sign-off id" $? 19 "is risk tier high and has no sign-off of the owner"
run "$HI"
[[ $(gos) == 0 && $(holds) == 1 && $(count "$LOG" 'rc=19') == 1 ]] && pass "70. the next run: still held, no second note" ||
  fail "70. next run: gos=$(gos) holds=$(holds) log=$(cat "$LOG")"
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70. RED CONTROL: a sign-off id that is no message here: held" $? "its sign-off $OK70 is no HUM-<n> message"
owner70 $TASK go c-001
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70. RED CONTROL: an agent's message is no sign-off: held" $?
owner70 $TASK go
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; go70 "70. the owner's message id: the held review GOes, once" $?
grep -qE "^PASS [^ ]+ ${M}03 " "$LOG" || fail "70. sign-off: no PASS row"
reset; abrief c-222 $'A small fix.\nOwner-go: '$OK70; owner70 $TASK go; pass70 04
run REVIEW_GO_MSG="$f" "$HI"; go70 "70. the author brief's Owner-go: id signs off" $?
reset; run REVIEW_GO_SIGNOFF=$OK70; rc=$?
(( rc == 1 )) && grep -q "FATAL REVIEW_GO_SIGNOFF" "$T/out" && pass "70. REVIEW_GO_SIGNOFF with no REVIEW_GO_MSG: FATAL" || fail "70. no msg: rc=$rc"

# --- 70b. W2: a stale origin/master -----------------------------------------------------------------------------
# A high commit (h.sql) lands on master from another clone; the medium change (m.txt) is rebased onto it. This
# box's clone still has the old origin/master. have: the head is here; gone: neither is.
printf 'high:\n  - "h.sql"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers70b.yaml"
B70="RISK_TIERS_CNF=$T/tiers70b.yaml" SHA0=$SHA
OLDM=$("${G[@]}" -C "$T/repo" rev-parse refs/remotes/origin/master)
"${G[@]}" clone -q "$T/origin.git" "$T/other" 2>/dev/null
echo x >"$T/other/h.sql"; "${G[@]}" -C "$T/other" add h.sql; "${G[@]}" -C "$T/other" commit -qm high
"${G[@]}" -C "$T/other" push -q origin HEAD:master
echo m >"$T/other/m.txt"; "${G[@]}" -C "$T/other" add m.txt; "${G[@]}" -C "$T/other" commit -qm medium
"${G[@]}" -C "$T/other" push -q -f origin HEAD:refs/heads/review/c002-x
SHA=$("${G[@]}" -C "$T/other" rev-parse HEAD)
stale70() { "${G[@]}" -C "$T/repo" update-ref refs/remotes/origin/master "$OLDM"; }
git -C "$T/repo" cat-file -e "$SHA" 2>/dev/null && fail "70b. fixture: the head is here already"
# (the line check itself needs the head; it is done on the reviewer's box when the log is there)
reset; stale70; pass70 11; run REVIEW_GO_MSG="$f" "$B70" RUN_PRE='do_spl_review_line_check() { echo "OK DOCS-ONLY "; }'
go70 "70b. RED CONTROL: a stale origin/master, the head not here: medium, GO" $? "is risk tier medium$"
git -C "$T/repo" cat-file -e "$SHA" 2>/dev/null || "${G[@]}" -C "$T/repo" fetch -q origin "$SHA"
reset; stale70; pass70 12; run REVIEW_GO_MSG="$f" "$B70"
go70 "70b. RED CONTROL: a stale origin/master, the head here: medium, GO" $? "is risk tier medium$"
# the fetches of one run over two reviews (the second a duplicate PASS from another seat, held too), from a git shim
mkdir -p "$T/shim"; printf '#!/bin/bash\n[[ " $* " == *" fetch "*"heads/master:"* ]] && echo F >>"%s"\n[[ -n "${GIT_FETCH_RC:-}" && " $* " == *" fetch "* ]] && { echo "fatal: no route to https://u:sekret@h.example" >&2; exit "$GIT_FETCH_RC"; }\nexec %s "$@"\n' "$T/fetches" "$(command -v git)" >"$T/shim/git"; chmod +x "$T/shim/git"
printf 'high:\n  - "m.txt"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers70f.yaml"
reset; : >"$T/fetches"; rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
pass70 13 20261028T115800Z; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}14 >/dev/null
run RISK_TIERS_CNF="$T/tiers70f.yaml" PATH="$T/shim:$PATH"
[[ $(count "$T/out" 'is risk tier high$') == 2 && $(count "$T/fetches") == 1 ]] && pass "70b. two tiers read in one run: one fetch of origin master" ||
  fail "70b. fetches=$(count "$T/fetches") tiers=$(count "$T/out" 'is risk tier') out=$(tail -4 "$T/out")"
reset; pass70 15
run REVIEW_GO_MSG="$f" "$B70" PATH="$T/shim:$PATH" GIT_FETCH_RC=128
refused "70b. RED CONTROL: the fetch of origin master failed: held as unread" $? 19 "is risk tier unread: the fetch of origin master failed (rc 128)"
grep -q sekret "$LOG" "$T/s/sent.log" && fail "70b. the fetch error put a credential in the hold" || pass "70b. the hold carries no credential of the remote's url"
run "$B70"; go70 "70b. the fetch works again: the next cron run GOes, no sign-off" $?
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA0:refs/heads/review/c002-x"; SHA=$SHA0

# --- 70c. W3: an unread tier says why and recovers by itself ---------------------------------------------------
NOYQ='yq() { return 127; }'
reset; pass70 21; run REVIEW_GO_MSG="$f" RUN_PRE="$NOYQ"
refused "70c. RED CONTROL: no yq: held, the reason said" $? 19 "is risk tier unread: .*yq is not installed"
run RUN_PRE="$NOYQ"
[[ $(gos) == 0 && $(holds) == 1 && $(count "$LOG" 'rc=19') == 1 ]] && pass "70c. still no yq: checked again, not told again" || fail "70c. again: gos=$(gos) holds=$(holds) log=$(cat "$LOG")"
run; go70 "70c. RED CONTROL: yq is back: the next cron run sends the GO, no sign-off" $?
[[ $(holds) == 1 ]] || fail "70c. recovered: holds=$(holds)"
reset; pass70 22; run REVIEW_GO_MSG="$f" RISK_TIERS_CNF="$T/none.yaml"
refused "70c. RED CONTROL: a table that cannot be read: held" $? 19 "is risk tier unread: .*none.yaml"
run REVIEW_GO_MSG="$f"; go70 "70c. the table is back: REVIEW_GO_MSG by hand GOes, no sign-off" $?
reset; pass70 23; run REVIEW_GO_MSG="$f" RUN_PRE="$NOYQ"; run "$HI"; run "$HI"
[[ $(gos) == 0 && $(holds) == 2 && $(count "$LOG" 'is risk tier high and has no sign-off') == 1 ]] &&
  pass "70c. unread, then read as high: held for the sign-off, told once more, not on the next run" || fail "70c. high after: gos=$(gos) holds=$(holds) log=$(cat "$LOG")"

# --- 70d. W4: which owner message counts ------------------------------------------------------------------------
OTHER=99999999-0000-4000-8000-000000000070 DISC=5749eb85-0000-4000-8000-000000000070
HDR=$'Issue: SPL-1\nTask: dispatch-x\nDiscussion: '$DISC$'\n'
reset; abrief c-222 "$HDR"$'The form:\n```\nOwner-go: '$OK70$'\n```'; owner70 $TASK go; pass70 31
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. RED CONTROL: an Owner-go: line inside a fence" $? 19 "has no sign-off of the owner"
reset; abrief c-222 "$HDR"$'~~~~\n```\n~~~\nOwner-go: '$OK70$'\n~~~~'; owner70 $TASK go; pass70 31
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. a longer fence holds shorter ones: still inside" $? 19 "has no sign-off of the owner"
reset; abrief c-222 "$HDR"$'```\nx\n```\nOwner-go: '$OK70; owner70 $OTHER "apply it on prd, SPL-12"; pass70 32
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. RED CONTROL: Owner-go: names an owner message of another task" $? 19 "its sign-off $OK70 is an owner message of another task"
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70d. RED CONTROL: REVIEW_GO_SIGNOFF passes the same check" $? "its sign-off $OK70 is an owner message of another task"
n=40
for c in "the change's Discussion:|$DISC|go" "the change's Task:|dispatch-x|go" "its issue key|$OTHER|SPL-1: go" "its sha|$OTHER|go for ${SHA:0:9}"; do
  IFS='|' read -r what t70 text <<<"$c"; n=$((n + 1))
  reset; abrief c-222 "$HDR"; owner70 "$t70" "$text"; pass70 $n
  run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; go70 "70d. an owner message on/with $what signs off" $?
done

# --- 70e. W5: two seats, one held change ------------------------------------------------------------------------
# F12 pair: both briefs in dispatch/briefs carry the Pair: section
reset16; live a-333 c002-x-agy-strings
for b in c002-x-grok-reviewer c002-x-agy-strings; do printf '\nPair: c002-x-grok-reviewer + c002-x-agy-strings on %s\n' "$SHA" >>"$S/dispatch/briefs/$b.md"; done
pass70 51 20261028T115800Z; f2=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}52)
run "$HI"; run "$HI"
n19() { count "$T/s/sent.log" 'rc 19'; }
[[ $(gos) == 0 && $(n19) == 1 ]] && pass "70e. two Pair: PASSes on a high sha: one hold note after two runs" ||
  fail "70e. pair: gos=$(gos) rc-19 notes=$(n19) log=$(cat "$LOG")"
owner70 $TASK go; run REVIEW_GO_MSG="$f2" "$HI" REVIEW_GO_SIGNOFF=$OK70; run "$HI"; run "$HI"
[[ $(gos) == 1 && $(n19) == 1 ]] && pass "70e. the sign-off releases exactly one GO" || fail "70e. release: gos=$(gos) notes=$(n19) out=$(tail -3 "$T/out") log=$(cat "$LOG")"
# two independent PASSes that each reach the check in one run
reset; rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
pass70 53 20261028T115800Z; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}54 >/dev/null
run "$HI"; n=$(n19); run "$HI"
[[ $(gos) == 0 && $n == 1 && $(n19) == 1 && $(count "$LOG" 'rc=19') == 2 ]] && pass "70e. RED CONTROL: two PASSes in one run: one hold note, both messages logged; the next run none" ||
  fail "70e. two in one run: gos=$(gos) notes=$n then $(n19) log=$(cat "$LOG")"
owner70 $TASK go; run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; run "$HI"
[[ $(gos) == 1 ]] && pass "70e. and one GO on the sign-off" || fail "70e. one GO: gos=$(gos)"

parts_end spl-review-go
