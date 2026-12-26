#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (csi-spl-orc/src/bash/run/spl-review-go.func.sh,
#          spec 157 Rule 1, row B4, SPL-4101) sends GO <sha> to the author
#          only for a verified cross-vendor review PASS. This part: the
#          review seats: retired, re-placed, on another box, hand-placed, a
#          second seat, the two halves of a split review, and the branch the
#          reviewed sha sits on.
#          The sandbox and the helpers are in spl-review-go.inc.sh (SPL-9478:
#          one 4000-line file, now parts that run side by side; a case keeps
#          its number). It runs for real, so a change of these picks this part
#          too: do_spl_review_line_check, do_spl_lane_map, test-lib.inc.sh.
#    14. a retired reviewer: its brief is dispatch/briefs/<title of its newest
#        retired identity record>.md, the author in prose (one author, the
#        sha or task named), the author brief from its Author brief: line
#        (dispatch/briefs only) -> GO; RED CONTROLS two authors, no sha/task
#        -> rc 3, an Author brief: elsewhere -> rc 7; RED CONTROL (b23-01) a
#        line-start Author: line wins over another lane's author in the prose
#        -> GO, and the rc 3 reason reads it too; two Author: lines -> rc 3
#    16. a second review seat (spec 155 B5: grok R7 + agy strings, SPL-4251):
#        RED CONTROL the grok PASS while another placed brief names the same
#        author and sha -> rc 10, no GO, WAIT in automation.log; the agy PASS
#        then -> one GO, one PASS line; both in one tick -> one GO; controls:
#        a sibling brief of another sha or another author holds nothing
#    17. a re-placed seat (SPL-4316, m-874 -> g-636): RED CONTROL the sibling
#        seat retired with no review line for the sha -> GO (was rc 10 WAIT
#        forever); controls: a sibling placed but not yet spawned, live, or
#        retired with its PASS or FAIL in the holder's spool still holds (rc
#        10); the retired seat's PASS in one tick -> one GO
#    18. a seat placed on another box (SPL-4427), the lane map read through a
#        hub stub: RED CONTROLS a reviewer on boxb with no records here -> its
#        brief by the lane row's branch slug, or (rotated) its scope -> GO;
#        the same id here as another seat -> not judged on it (rc 3, or GO
#        on boxb's own brief); an author on boxb -> its lane map brief, not
#        the same id's here; a scope matching two different briefs -> rc 7;
#        no brief anywhere -> rc 3 / rc 7 naming the boxes; the real line
#        (log on boxb) -> [6]
#        RED CONTROL (R7 c-972 N1) a rotated author whose current lane brief
#        names neither the review branch nor the sha -> rc 7, nor when it
#        names only the shared task (W1); controls: it names the branch,
#        the sha -> GO
#        RED CONTROL (SPL-5793) an author on boxb whose one lane row is
#        c-222-<slug> of the reviewer brief's Issue: its own
#        dispatch/briefs/<slug>.md, untied -> GO; an `Author's brief:` line,
#        backticked or not -> GO; RED CONTROL (R7 c-996 W1) ONE row of a new
#        lane of another issue -> rc 7; controls: no issue key, no Issue:
#        line, a rotated branch, the row on boxc -> rc 7
#    19. the desk pinned under another user than the cron's (SPL-4563, sat:
#        the agent user runs the cron, the box user holds the t1 pin): RED
#        CONTROL the lane map read as the pin's user (sudo stub) -> GO; no
#        pin under any user -> rc 3 / rc 7 saying "lane map unreadable" with
#        the init's FATAL, not "names no copy"; the pin user's hub read
#        failing -> rc 3 naming that user
#    20. a delta re-review (SPL-5128): RED CONTROLS a brief with one author and
#        a PASS on a sha and task it does not name -> rc 3 saying so and
#        naming the author, not "author not assigned"; the sha only outside
#        the table -> "in no author row"; control: no author -> the old reason
#    21. the prose branch (SPL-5612): RED CONTROLS a brief naming
#        `origin/wip/<x>`, only `origin/<branch>`, or Branch `origin/review/<x>`
#        at the reviewed sha -> GO; a brief naming no branch (with or without
#        an author box) -> rc 5 on branch 'none', never the task id as the
#        branch; control: `origin/master` is never the review branch
#    22. a hand-placed retired reviewer (SPL-5645, g-257: title
#        `c002-spl5612-review-go-grok-reviewer`, brief
#        `hand-sat-c002-spl5612-review-go-grok-reviewer.md`): RED CONTROL its
#        only brief is hand-<box>-<title>.md -> found, GO; controls: two
#        hand-*-<title>.md -> no guess (rc 3 on <title>.md); a longer
#        hand-<box>-<x>-<title>.md is not the title's
#    23. a reviewed sha off the row's branch (SPL-5670): RED CONTROLS the branch
#        not on origin, the sha on the local branch of that name or in the
#        HEAD of a worktree named for the author -> GO saying 'found locally
#        only'; the sha the tip of `<branch>-r2` / `<branch>-n2` while the
#        branch points elsewhere, or of the author's <author>-* -> GO naming
#        that ref; controls: a box commit on no branch or worktree, a
#        local-only sha while the branch is on origin, a sha on no origin ref,
#        only on a tag, another lane's branch or <branch>y, a failed ls-remote
#        -> rc 5; a sha nowhere -> rc 8. Every GO here leaves a PASS record
#        that holds the bare msg id: the stub do_log writes the globals the
#        real one does (msg, action, type_of_msg, rest_of_msg), so a msg id
#        kept in one of them is caught (b27-01: GO re-sent every minute).
#        (b) RED CONTROL (b27-01) the branch not on origin, the sha on
#        origin's master -> GO saying 'on origin/master', never 'found
#        locally only'; the next cron tick sends nothing
#    25. one review seat named with and without hand-<box>- (SPL-5670): RED
#        CONTROL the only seat (title <slug>, brief hand-sat-<slug>.md) ->
#        GO, no WAIT; controls: a real second seat that has not answered ->
#        rc 10 for it alone; a hand-sat-<slug> sibling logged WAIT as <slug>
#        has answered -> GO
#    32. a seat whose title is no slug (SPL-6505, a-565: a human /rename
#        "review human-order actor"), a lifetime brief: RED CONTROL its own
#        dispatch/briefs/<slug>.md, the slug of its worktree branch
#        <id>-<slug>, is not a sibling -> GO (was rc 10, WAIT on itself);
#        controls: a real second seat still waits (rc 10, WAIT names it,
#        not the reviewer); a record with no worktree takes the Placement
#        slug of its lifetime brief -> GO (SPL-8981), without that line too
#        it keeps today's rc 10
#    51. a sibling seat never placed (SPL-8024): no identity record, no
#        lane branch, its spawn ask(s) on the hub (placement
#        <vendor>:[hand-<box>-]<slug>) declined or dead -> rc 0, one GO
#        (was rc 10, WAIT); controls (rc 10): an open queue row, a declined
#        ask re-queued, an ask open / acked / paused, one placed (done), no
#        ask for the slug (a hand placement), the hub unread
#    56. two seats, one change (SPL-8408): the reviewer's brief has a
#        `Review-Half:` line. RED CONTROL PASS + the other seat's FAIL on
#        the sha (its brief on another box, so no sibling) -> rc 10, no GO,
#        a WAIT naming the FAIL (master: GO); PASS + none from a live
#        second seat -> rc 10; the other seat's newest line PASS (an older
#        FAIL) -> GO; the FAIL seat's later PASS on the sha -> GO; controls:
#        a one-seat brief (no Review-Half:) with another seat's FAIL -> GO,
#        today's rule; a FAIL on another sha holds nothing
#    56c. a re-placed half (SPL-8918): the CODE brief's Review-Pair: names the
#        first TESTS slug (its seat silent), the TESTS half re-placed under a
#        new slug: RED CONTROL the CODE PASS after the re-placed seat's PASS
#        -> GO (master: rc 10 on the old slug); the re-placed seat's PASS
#        waits for the CODE seat only; controls: no re-placed seat, or one
#        with no PASS yet -> rc 10; a FAIL from any seat still holds
#    56b. the pair TOGETHER ran every selected e2e file (SPL-8794), on a WUI
#        sha: RED CONTROL the CODE half leaving the file to the TESTS seat,
#        after that seat's verified PASS that ran it -> GO (master: rc 8);
#        CODE first -> rc 10 and an E2E-HALF row (master: rc 8), the TESTS
#        PASS then GOes; two CODE halves never prove each other -> rc 10;
#        a TESTS half or a ONE-seat review missing the file -> rc 8
#    58. a land brief is no review seat (SPL-8617): RED CONTROL the grok
#        PASS while a live LAND brief names the author and sha (written
#        before the PASS, it carries the GO condition) -> GO (was rc 10,
#        WAIT on the lander); control: a real second seat (-reviewer) with
#        that land brief still waits at rc 10, for the seat alone.
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"

# --- 14. a retired reviewer, a prose brief, an author on another box ------------------------------------------
reset14
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 14000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "14. GREEN: retired reviewer (dispatch/briefs/<title>.md), prose author, author brief from its Author brief: line" ||
  fail "14. green rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset14; printf '{"id":"g-111","title":"other-slug","v":1}\n' >"$S/agents/retired/g-111.20261027T100000Z.json"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; (( $? == 0 && $(gos) == 1 )) && pass "14. the newest retired record of the id is read" || fail "14. newest: $(tail -3 "$T/out")"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude), with author c-333@boxa. Branch \`review/c002-x\` at \`$SHA\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: a prose brief naming two authors" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
# b23-01: a line-start `Author:` line names the author; another lane's author in the prose is context
# lined <sha in the brief>: the Author: line, then prose naming two other authors
lined() { printf 'Review only.\nAuthor: c-222@boxa (claude)\nAuthor brief: %s\nBranch `review/c002-x` at `%s`. The T082 lane (author c-414@boxa) touched the same file; never the author c-333.' "$S/dispatch/briefs/c002-x.md" "$1"; }
reset14; pbrief c002-x-grok-reviewer "$(lined "$SHA")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  pass "14. b23-01 RED CONTROL: an Author: c-222 line wins over the prose 'author c-414' and 'author c-333' -> GO c-222" ||
  fail "14. b23-01 rc=$rc sent=$(cat "$T/s/sent.log" 2>/dev/null) out=$(tail -3 "$T/out")"
reset14; pbrief c002-x-grok-reviewer "$(lined 0123456789abcdef)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; refused "14. b23-01: the hold reason reads the Author: line too (no sha, no task)" $? 3 "are not in $S/dispatch/briefs/c002-x-grok-reviewer.md; its author is c-222"
reset14; pbrief c002-x-grok-reviewer "$(printf '\nAuthor: c-222@boxa\nAuthor: c-333@boxa\nBranch `review/c002-x` at `%s`.' "$SHA")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000010)
run REVIEW_GO_MSG="$f"; refused "14. b23-01 control: two Author: lines with two ids stay not one author" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`, task 0f0f0f0f."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: a prose brief naming neither the sha nor the task (an id reused for another seat)" $? 3 "are not in $S/dispatch/briefs/c002-x-grok-reviewer.md; its author is c-222"
reset14; rm -f "$S/agents/retired/"*.json
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "14. a retired reviewer with no identity record" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset14; mkdir -p "$T/elsewhere" && echo 'Do: it.' >"$T/elsewhere/c002-x.md"
pbrief c002-x-grok-reviewer "$(prose | sed "s|$S/dispatch/briefs/c002-x.md|$T/elsewhere/c002-x.md|")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: an Author brief: outside dispatch/briefs is not read" $? 7 "author c-222 has no brief on this box"
reset14; pbrief c002-x "Do: then ENV=prd ./run -a do_x."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "14. the owner-go scan reads the Author brief: copy" $? 4 "owner-go keyword 'ENV=prd'"

# --- 16. a second review seat for the same author and sha ----------------------------------------------------------
reset16; live a-333 c002-x-agy-strings
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 )) && [[ $(gos) == 0 && $(holds) == 1 && $(waits) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qE "^WAIT [^ ]+ 16000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA c002-x-grok-reviewer$" "$LOG" &&
  grep -q 'c002-x-agy-strings' "$T/s/sent.log"; then
  pass "16. RED CONTROL: the grok PASS waits for the live agy seat of the same author and sha (rc 10, no GO, WAIT logged, holder told)"
else fail "16. wait rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_MSG="$f"; [[ $(gos) == 0 && $(holds) == 1 ]] && pass "16. the waiting message is not checked again" || fail "16. rechecked holds=$(holds)"
f=$(msg 20261028T115930Z a-333@boxa "$(line a-333 agy PASS)" 16000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  [[ $(count "$LOG" '^PASS ') == 1 ]] && grep -qE "^PASS [^ ]+ 16000000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA$" "$LOG"; then
  pass "16. the agy PASS then sends the one GO and the one PASS line"
else fail "16. second rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
reset16
msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 16000000-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000004 >/dev/null
run; run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && grep -q "^PASS .* 16000000-0000-4000-8000-000000000004 " "$LOG" &&
  pass "16. both PASS in one tick (agy first): one WAIT, one GO, the next tick nothing" || fail "16. one tick gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
reset16; live a-333 c002-x-agy-strings
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000005 >/dev/null
run DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q '^PLAN WAIT msg 16000000-0000-4000-8000-000000000005 (rc 10): .*c002-x-agy-strings' "$T/out" && [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]] &&
  pass "16. the dry run prints PLAN WAIT, sends and logs nothing" || fail "16. dry rc=$rc out=$(tail -3 "$T/out")"
for other in "another sha|Author c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`." \
             "another author|Author c-444@boxa (claude). Branch \`review/c002-y\` at \`${SHA:0:12}\`."; do
  reset16; pbrief c002-x-agy-strings "${other#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000006)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && pass "16. control: a brief of ${other%%|*} holds nothing" || fail "16. ${other%%|*} rc=$rc out=$(tail -3 "$T/out")"
done

# --- 17. a re-placed seat: the sibling retired with no review line -----------------------------------------
reset17
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 17000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  grep -q 'review seat c002-x-mistral-reviewer (m-874) retired with no review line' "$T/out"; then
  pass "17. RED CONTROL: a sibling seat retired with no review line (re-placed) holds nothing: rc 0, one GO"
else fail "17. re-placed rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
for held in "placed, not yet spawned|rm -f $S/agents/retired/m-874.*.json" \
            "live again under the same slug|live m-875 c002-x-mistral-reviewer" \
            "retired, its PASS in the holder's spool|msg 20261028T115800Z m-874@boxa \"\$(line m-874 mistral PASS)\" 17000000-0000-4000-8000-000000000010 result archive" \
            "retired, its FAIL in the holder's spool|msg 20261028T115800Z m-874@boxa \"\$(line m-874 mistral FAIL)\" 17000000-0000-4000-8000-000000000011 result archive"; do
  reset17; eval "${held#*|}" >/dev/null
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-mistral-reviewer' "$T/s/sent.log" &&
    pass "17. control: a sibling seat ${held%%|*} still holds the GO (rc 10)" || fail "17. ${held%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done
reset17
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115930Z m-874@boxa "$(line m-874 mistral PASS)" 17000000-0000-4000-8000-000000000004 >/dev/null
rlog m-874 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && grep -q "^PASS .* 17000000-0000-4000-8000-000000000004 " "$LOG" &&
  pass "17. the retired seat's PASS in the same tick (grok first): one WAIT, one GO" || fail "17. one tick rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
# SPL-6810 (c-110@sat, a-916): a claude or agy record's title is "" (the session name is the bare id), so
# the seat is found by its lane branch <id>-<slug>, made by the spawn for every vendor; a record older than
# the branch is an earlier lane of the id (this one still spawning)
# reset17e <id> <kind> <branch slug> [gen]: the sibling seat c002-x-sib-reviewer placed on <id>, retired, title ""
reset17e() {
  local br
  reset16; rm -f "$S/dispatch/briefs/c002-x-agy-strings.md"
  while read -r br; do "${G[@]}" -C "$T/repo" branch -qD "$br"; done < <("${G[@]}" -C "$T/repo" for-each-ref --format='%(refname:short)' 'refs/heads/[ac]-44*')
  "${G[@]}" -C "$T/repo" branch -q "$1-$3" master
  retire "$1" "${4:-$(date -u +%Y%m%dT%H%M%SZ)}" "" && sed -i "s/\"title\"/\"kind\":\"$2\",\"title\"/" "$S/agents/retired/$1".*.json
  pbrief c002-x-sib-reviewer "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`."
}
for seat in "c-444 claude c002-x-sib-reviewer" "a-445 agy c002-x-sib-reviewer" "c-446 claude hand-boxa-c002-x-sib-reviewer-2"; do
  read -r sid skind sbr <<<"$seat"; reset17e "$sid" "$skind" "$sbr"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000020)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -q "review seat c002-x-sib-reviewer ($sid) retired with no review line" "$T/out" &&
    pass "17. RED CONTROL (SPL-6810): a retired $skind seat with title \"\", its branch $sid-$sbr -> gone, one GO" ||
    fail "17. SPL-6810 $skind $sbr rc=$rc gos=$(gos) waits=$(waits) out=$(tail -3 "$T/out")"
done
for held in "live (its record title \"\")|printf '{\"id\":\"c-444\",\"kind\":\"claude\",\"title\":\"\",\"v\":1}\n' >$S/agents/c-444.json" \
            "whose only record is older than its branch (still spawning)|rm -f $S/agents/retired/c-444.*.json && retire c-444 20261028T090000Z ''" \
            "retired, its PASS in the holder's spool|msg 20261028T115800Z c-444@boxa \"\$(line c-444 claude PASS)\" 17000000-0000-4000-8000-000000000021 result archive" \
            "with no branch of its slug|${G[*]} -C $T/repo branch -qD c-444-c002-x-sib-reviewer"; do
  reset17e c-444 claude c002-x-sib-reviewer; eval "${held#*|}" >/dev/null
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000022)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-sib-reviewer' "$T/s/sent.log" &&
    pass "17. control (SPL-6810): a title-\"\" seat ${held%%|*} still holds the GO (rc 10)" || fail "17. SPL-6810 ${held%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 18. a seat placed on another box (SPL-4427) ----------------------------------------------------------
# reset18: the reviewer g-111 runs on boxb: no lifetime dir, no identity record here
reset18() {
  reset; rm -rf "${S:?}/g-111"; : >"$T/s/lanes.json"
  dbrief c002-x-grok-reviewer "c-222@boxa (claude)" "Seat brief: R7 review of the c002-x orc fix"
}
run18() { run LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub.sh" LANES_JSON="$T/s/lanes.json" "$@"; }
# go18 <case> <msg id> <rc>: a GO to c-222@<box> and its PASS line
go18() {
  (( $3 == 0 )) && grep -qxF "SEND --from c-002 --to c-222@${4:-boxa} --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
    grep -qE "^PASS [^ ]+ $2 $TASK c-222 g-111 $SHA$" "$LOG" && pass "$1" ||
    fail "$1: rc=$3 sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
}
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000001)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: a reviewer on boxb (no lifetime dir, no identity record here): its brief from the lane map's branch slug -> GO" 18000000-0000-4000-8000-000000000001 $?
reset18; lanes "g-111@boxb|g-111-rotate|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000002)
run18 REVIEW_GO_MSG="$f"; go18 "18. a rotated reviewer (branch g-111-rotate): its brief by the lane row's scope = the brief's heading -> GO" 18000000-0000-4000-8000-000000000002 $?
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS "" boxb | sed 's/@boxa /@boxb /')" 18000000-0000-4000-8000-000000000003)
run18 REVIEW_GO_MSG="$f"; refused "18. the real cross-box line (log on boxb): [3] and [7] pass, the hold is [6]" $? 6 "log is on box boxb"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "18. no fleet (no lane map): a reviewer on boxb holds, both boxes named" $? 3 "reviewer g-111@boxb runs on box boxb: no brief for it on this box boxa"
reset18; lanes "g-111@boxc|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000005)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: a brief nowhere (the lane row is g-111@boxc's) holds, both boxes named" $? 3 "brief on another box, not judged"
reset; lanes
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000006)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: g-111 here is another seat (its brief assigns c-222): g-111@boxb is not judged on it" $? 3 "reviewer g-111@boxb runs on box boxb"
reset18; rbrief g-111 "c-333@boxa (claude)" 0123456789ab 0f0f0f0f-0000-4000-8000-000000000000
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000007)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: g-111 here is another seat (one id, two seats on two boxes): g-111@boxb's own brief -> GO" 18000000-0000-4000-8000-000000000007 $?
# the author on boxb: c-222 here is another seat whose brief needs an owner go
reset18; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
abrief c-222 "Do: then ENV=prd ./run -a do_x."; printf '# Lane brief: the c002-x orc fix\n\nDo: a small orc fix.\n' >"$S/dispatch/briefs/c002-x.md"
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-c002-x|Lane brief: the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000008)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: the author on boxb: its brief from the lane map, not c-222's here (ENV=prd) -> GO" 18000000-0000-4000-8000-000000000008 $? boxb
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-rotate|Lane brief: the c002-x orc fix"
cp "$S/dispatch/briefs/c002-x.md" "$S/dispatch/briefs/c002-x-2.md"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000009)
run18 REVIEW_GO_MSG="$f"; go18 "18. the author by its scope: two copies of one brief (a re-placement) count as one" 18000000-0000-4000-8000-000000000009 $? boxb
printf '# Lane brief: the c002-x orc fix\n\nDo: then ENV=prd ./run -a do_x.\n' >"$S/dispatch/briefs/c002-x-2.md"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000a)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: the author's scope matches two different briefs: none is read" $? 7 "author box boxb"
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000b)
run18 REVIEW_GO_MSG="$f"; refused "18. the author on boxb with no brief here holds, its box named" $? 7 "author c-222 has no brief on this box boxa (author box boxb"
# the author re-tasked or rotated (R7 c-972 N1): its current lane brief must be tied to the reviewed work
# reset18n1 <text>: the author c-222 on boxb, rotated (branch c-222-rotate), its current lane's brief holds <text>
reset18n1() {
  reset18; rm -rf "${S:?}/c-222"; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
  printf '# Lane brief: a later c-222 task\n\n%s\n' "$1" >"$S/dispatch/briefs/c222-later.md"
  lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
}
reset18n1 "Do: another fix."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000c)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (N1): a rotated author whose lane brief names neither the branch, the sha nor the task holds" $? 7 "author box boxb"
reset18n1 "Do: another fix, after review/c002-x."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000d)
run18 REVIEW_GO_MSG="$f"; go18 "18. control (N1): the rotated author's lane brief names the review branch -> GO" 18000000-0000-4000-8000-00000000000d $? boxb
reset18n1 "Do: another fix on top of ${SHA:0:9}."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000e)
run18 REVIEW_GO_MSG="$f"; go18 "18. control (N1): the rotated author's lane brief names the sha -> GO" 18000000-0000-4000-8000-00000000000e $? boxb
reset18n1 "Do: another fix in topic $TASK."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000f)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (R7 c-972 W1): the rotated author's new brief names only the shared task holds" $? 7 "author box boxb"
# the author's OWN placement brief on another box (SPL-5793, b11-01): the lane map's one row of c-222@boxb is
# branch c-222-<slug> of the reviewer brief's issue, dispatch/briefs/<slug>.md names neither the review branch
# nor the sha (d3a83a98's shape). The hub keeps ONE row per id@box (rdb 0102, an upsert), so a re-tasked seat
# is one row of its new lane and its new issue (R7 c-996 W1).
# reset18own <rows...>: the reviewer brief says `Author: c-222@boxb (claude)`, `Issue: SPL-9001` and no
# Author brief: line
reset18own() {
  reset18; rm -rf "${S:?}/c-222"; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
  printf '\nIssue: SPL-9001\n' >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
  printf '# Lane brief: the shared client fold\n\nDo: fold the pairs.\n' >"$S/dispatch/briefs/hand-boxb-c002-fold.md"
  printf '# Lane brief: a later c-222 task\n\nDo: another fix.\n' >"$S/dispatch/briefs/c222-later.md"
  lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "$@"
}
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000010)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793): the author on boxb, its own lane's placement brief (untied, same issue) -> GO" 18000000-0000-4000-8000-000000000010 $? boxb
reset18own "c-222@boxb|c-222-c222-later|Lane brief: a later c-222 task|SPL-9002"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000011)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (SPL-5793, R7 c-996 W1): a re-tasked author (ONE row of c-222@boxb, a new lane of another issue, untied) holds" $? 7 "author box boxb"
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000015)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, W1): the own lane row with no issue key holds" $? 7 "author box boxb"
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
sed -i '/^Issue: /d' "$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000016)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, W1): a reviewer brief with no Issue: line holds" $? 7 "Author's brief: line in"
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000012)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, N1): a rotated author (branch c-222-rotate, its scope brief untied) holds" $? 7 "author box boxb"
reset18own "c-222@boxc|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000013)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793): the own lane of c-222 on another box (boxc) is not boxb's" $? 7 "author box boxb"
# d3a83a98's reviewer brief spells the line `Author's brief: <path>` (77 briefs in dispatch/briefs on 2026-11-17)
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
printf "Author's brief: %s.\n" "$S/dispatch/briefs/hand-boxb-c002-fold.md" >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000014)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793): a rotated author named by an Author's brief: line -> GO" 18000000-0000-4000-8000-000000000014 $? boxb
# 43 reviewer briefs on one box backtick the path: `` Author's brief: `/var/...` `` (R7 c-996 N1)
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
printf "Author's brief: \`%s\`.\n" "$S/dispatch/briefs/hand-boxb-c002-fold.md" >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000017)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793, R7 c-996 N1): a backticked Author's brief: path -> GO" 18000000-0000-4000-8000-000000000017 $? boxb

# --- 19. the desk pinned under another user than the cron's (SPL-4563) ----------------------------------
# spl_lane_init refuses as it does for the cron user on sat; the sudo stub: `test` is true for $PIN_USERS,
# the lane map read prints $LANES_JSON with hub $SUDO_HUB; every call logged
# shellcheck disable=SC2016 # the init runs in the action's shell
INIT19='spl_lane_init() { LANE_MODE=hub LANE_FLEET=main LANE_ENV=prd LANE_TENANT=t1 LANE_DESK_BOX=boxa LANE_BOX=boxa
  do_log "FATAL boxa is not pinned in t1 (/x/desk/t1/boxa): seat a desk there first (do_spl_desk_up)"; return 1; }'
cat >"$T/sudo.sh" <<'EOF_SUDO'
#!/bin/bash
[[ "$1" == -u ]] || exit 9
u="$2"; shift 2; echo "SUDO $u $*" >>"$SUDO_LOG"
if [[ "$1" == test ]]; then [[ " $PIN_USERS " == *" $u "* && "$3" == */desk/t1/boxa/pinned ]]; exit; fi
echo "INFO a log line"; jq -c --arg h "$SUDO_HUB" '{fleet: "main", hub: $h, lanes: .lanes}' "$LANES_JSON"
EOF_SUDO
chmod +x "$T/sudo.sh"; printf 'SPOOL_AGENT_USER=nobody\n' >"$T/box.env"
run19() {
  : >"$T/s/sudo.log"
  run RUN_PRE="$INIT19" REVIEW_GO_SUDO="$T/sudo.sh" SUDO_LOG="$T/s/sudo.log" SPOOL_BOX_ENV="$T/box.env" SPOOL_BOX_USER=nobody \
    LANES_JSON="$T/s/lanes.json" "$@"
}
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000001)
run19 PIN_USERS=nobody SUDO_HUB=ok REVIEW_GO_MSG="$f"; rc=$?
go18 "19. RED CONTROL: the t1 pin under another user: the lane map read as that user -> GO" 19000000-0000-4000-8000-000000000001 $rc
grep -q '^SUDO nobody env HOME=.* LANE_TENANT=t1 LANE_DESK_BOX=boxa .*LANE_FORMAT=json LANE_ALL=1 bash .*/run -a do_spl_lane_map$' "$T/s/sudo.log" &&
  pass "19. the read runs do_spl_lane_map (json, all rows) as the pin's user" || fail "19. sudo calls: $(cat "$T/s/sudo.log")"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000002)
run19 PIN_USERS= SUDO_HUB=ok REVIEW_GO_MSG="$f"
refused "19. RED CONTROL: no pin under any user: the hold says the lane map is unreadable and why" $? 3 \
  "no brief for it on this box boxa, and the lane map unreadable: FATAL boxa is not pinned in t1 (/x/desk/t1/boxa): seat a desk there first (do_spl_desk_up) (no pin under nobody either): not judged"
! grep -q 'names no dispatch/briefs copy' "$LOG" && ! grep -q 'do_spl_lane_map' "$T/s/sudo.log" &&
  pass "19. no pin: not 'names no copy', no lane map read" || fail "19. no pin: log=$(cat "$LOG") sudo=$(cat "$T/s/sudo.log")"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000003)
run19 PIN_USERS=nobody SUDO_HUB=unreachable REVIEW_GO_MSG="$f"
refused "19. the pin user's hub read fails: lane map unreadable, read as that user" $? 3 "lane map unreadable: .*read as nobody, who holds the pin: hub unreachable: not judged"
reset; rbrief g-111 "c-222@boxb (claude)" "${SHA:0:12}"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000004)
run19 PIN_USERS= SUDO_HUB=ok REVIEW_GO_MSG="$f"
refused "19. RED CONTROL: the author on boxb, no pin: rc 7 says the lane map is unreadable" $? 7 \
  "author c-222 has no brief on this box boxa (author box boxb), and the lane map unreadable: FATAL boxa is not pinned in t1"

# --- 20. the hold says why: the brief has an author, the PASS is on another sha (SPL-5128) --------------------
# the delta re-review of msgs f1872749, f5b74f0e: the brief names the first sha, the PASS is on a later one
# nonamed <where> <brief>: the true reason
nonamed() { printf 'reviewed sha %s and task %s are %s %s; its author is c-222' "${SHA:0:12}" "$TASK" "$1" "$2"; }
# hold20 <case> <rc> <reason>: refused on that reason, and not on the old one
hold20() {
  refused "$1" "$2" 3 "$3"
  grep -q 'author not assigned' "$LOG" && fail "$1: still says author not assigned: $(cat "$LOG")" || pass "$1: not 'author not assigned'"
}
reset14; pbrief c002-x-grok-reviewer "Author: c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; hold20 "20. RED CONTROL: Author: line, PASS on a sha and task the brief does not name" $? \
  "$(nonamed 'not in' "$S/dispatch/briefs/c002-x-grok-reviewer.md")"
reset; rbrief g-111 "c-222@boxa (claude)" "0123456789ab" 99999999-0000-4000-8000-000000000000
echo "An earlier delta was ${SHA:0:12}." >>"$S/g-111/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; hold20 "20. RED CONTROL: the table's one author, the sha only in the text: no row, and it says so" $? \
  "$(nonamed 'in no author row of' "$S/g-111/lifetime/brief.md")"
reset14; pbrief c002-x-grok-reviewer "Branch \`review/c002-x\` at \`0123456789abcdef\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "20. control: a brief with no author keeps the old reason" $? 3 \
  "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"

# --- 21. the prose branch: origin/<branch>, wip/..., none (SPL-5612) ---------------------------------------
# g-831's PASS 12fe2be4 held rc 5 on the TASK id: the brief named `origin/wip/<x>`, no prose regex matched, the
# empty branch field collapsed under IFS tab and the task was read as the branch; msg 998dca8c the same with
# `origin/<x>`; PASS fd236740 asked origin for refs/heads/origin/review/<x>.
# go21 <case> <msg id> <rc>: one GO to c-222 and the PASS record
go21() {
  (( $3 == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^PASS [^ ]+ $2 $TASK c-222 g-111 $SHA$" "$LOG" &&
    pass "$1" || fail "$1: rc=$3 sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
}
"${G[@]}" -C "$T/repo" push -q origin "$SHA:refs/heads/wip/c-222-x" "$SHA:refs/heads/c-222-plain"
ab21="Author brief: $S/dispatch/briefs/c002-x.md;"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Review \`origin/wip/c-222-x\` at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: a brief naming \`origin/wip/<x>\` at its tip passes [5] -> GO" 21000000-0000-4000-8000-000000000001 $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Head \`origin/c-222-plain\` = \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: a brief naming only \`origin/<branch>\` (msg 998dca8c) -> GO" 21000000-0000-4000-8000-000000000002 $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Branch \`origin/review/c002-x\` at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: Branch \`origin/review/<x>\` resolves to review/<x> (PASS fd236740) -> GO" 21000000-0000-4000-8000-000000000003 $?
# nobranch21 <case> <rc>: rc 5 naming no branch, never the task id as one
nobranch21() {
  refused "$1" "$2" 5 "branch 'none' on origin is missing"
  grep -q "branch '$TASK'" "$LOG" && fail "$1: the task id read as the branch: $(cat "$LOG")" || pass "$1: the task id is not read as the branch"
}
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude) at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; nobranch21 "21. RED CONTROL: a brief naming no branch holds on the missing branch" $?
reset14; pbrief c002-x-grok-reviewer "Author c-222 (claude) at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; nobranch21 "21. no author box and no branch: neither empty field takes the task" $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude) at \`$SHA\`, rebased on \`origin/master\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; nobranch21 "21. control: \`origin/master\` is never read as the review branch" $?

# --- 22. a hand-placed retired reviewer: hand-<box>-<title>.md ------------------------------------------------
reset22() { reset14; rm -f "$S/dispatch/briefs/c002-x-grok-reviewer.md"; pbrief hand-sat-c002-x-grok-reviewer "$(prose)"; }
reset22
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 22000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "22. RED CONTROL: a retired reviewer whose only brief is hand-sat-<title>.md -> found, [3] passes, GO" ||
  fail "22. hand brief rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset22; pbrief hand-boxb-c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "22. two hand-*-<title>.md: no guess, today's <title>.md path" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
reset22; rm -f "$S/dispatch/briefs/hand-sat-c002-x-grok-reviewer.md"; pbrief hand-sat-y-c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "22. hand-<box>-<x>-<title>.md is another slug's brief" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"

# --- 23. a reviewed sha off the row's branch: local only, another origin ref (SPL-5670) ----------------------
# (a) SPL-5649: the reviewed 381da2e8c was a commit of the box's repo on a branch never pushed. (c) SPL-5651 /
# SPL-5646: the author pushed the reviewed fix on a new ref (`<branch>-r2`, `<branch>-n2`).
# c23 <branch> <message>: a commit on top of $SHA under refs/heads/<branch> of the clone, HEAD unmoved; its sha
c23() {
  local s; s=$("${G[@]}" -C "$T/repo" commit-tree "$SHA^{tree}" -p "$SHA" -m "$2")
  "${G[@]}" -C "$T/repo" update-ref "refs/heads/$1" "$s"; echo "$s"
}
# brief23 <branch> <sha>: g-111's brief, its row on <branch> at <sha>
brief23() {
  printf '# Lane brief: review\n\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| c-222@boxa (claude) | %s | %s | origin/master | %s |\n' \
    "$1" "${2:0:12}" "$TASK" >"$S/g-111/lifetime/brief.md"
}
# run23 <case> <branch> <sha> <msg id>: g-111's PASS on <sha>, the row on <branch>; rc in $rc
run23() {
  reset; brief23 "$2" "$3"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s/$SHA/$3/")" "$4")
  run REVIEW_GO_MSG="$f"; rc=$?
}
# go23 <case> <sha> <msg id> <where>: one GO <sha> to c-222 that says <where>, the PASS record
go23() {
  (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -q -- "--body GO $2 (the reviewed sha .*$4" "$T/s/sent.log" &&
    grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $2$" "$LOG" && pass "$1" ||
    fail "$1: rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
}
LSHA=$(c23 c-346-local-only "local only")
run23 "23a" c-346-local-only "$LSHA" 23000000-0000-4000-8000-000000000001
go23 "23a. RED CONTROL: the row's branch is not on origin, the sha is on the local branch of that name -> GO, 'found locally only'" "$LSHA" 23000000-0000-4000-8000-000000000001 "found locally only"
WSHA=$("${G[@]}" -C "$T/repo" commit-tree "$SHA^{tree}" -p "$SHA" -m "worktree only")
"${G[@]}" -C "$T/repo" worktree add -q --detach "$T/wt/c-222" "$WSHA" 2>/dev/null
run23 "23a" c-222-never-pushed "$WSHA" 23000000-0000-4000-8000-000000000002
go23 "23a. the sha in the HEAD of a worktree named for the author (branch nowhere) -> GO, 'found locally only'" "$WSHA" 23000000-0000-4000-8000-000000000002 "worktree $T/wt/c-222 only"
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/c-222"
DSHA=$(c23 c-346-dropped "dangling"); "${G[@]}" -C "$T/repo" update-ref -d refs/heads/c-346-dropped
run23 "23a" c-346-dropped "$DSHA" 23000000-0000-4000-8000-000000000003
refused "23a. RED CONTROL: a commit of the box on no origin ref, no local branch, no worktree -> rc 5" $rc 5 "branch 'c-346-dropped' on origin is missing, not the reviewed ${DSHA:0:12}"
run23 "23a" c-346-dropped 0123456789abcdef0123456789abcdef01234567 23000000-0000-4000-8000-000000000004
refused "23a. a sha absent from origin and from this box is held (the line check, rc 8)" $rc 8 "is no commit in"
run23 "23a" review/c002-x "$LSHA" 23000000-0000-4000-8000-000000000005
refused "23a. RED CONTROL: the row's branch on origin points elsewhere, the sha only local -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${LSHA:0:12}"
for sfx in r2 n2; do
  RSHA=$(c23 "c002-x-$sfx" "re-pushed $sfx"); "${G[@]}" -C "$T/repo" push -q origin "$RSHA:refs/heads/review/c002-x-$sfx"
  "${G[@]}" -C "$T/repo" update-ref -d "refs/heads/c002-x-$sfx"
  run23 "23c" review/c002-x "$RSHA" "23000000-0000-4000-8000-0000000000c${sfx:1}"
  go23 "23c. RED CONTROL: the row's branch on origin points elsewhere, the sha is the tip of review/c002-x-$sfx -> GO naming that ref" \
    "$RSHA" "23000000-0000-4000-8000-0000000000c${sfx:1}" "origin ref refs/heads/review/c002-x-$sfx"
done
"${G[@]}" -C "$T/repo" push -q origin ":refs/heads/review/c002-x-r2" ":refs/heads/review/c002-x-n2"
run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000c9
refused "23c. RED CONTROL: the reviewed sha on no origin ref at all -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${RSHA:0:12}"
# W1 (g-416, d9f99d24): only a related branch carries it, never a tag or another lane's branch
RSHA=$(c23 c-222-retry "author re-push"); "${G[@]}" -C "$T/repo" push -q origin "$RSHA:refs/heads/c-222-retry"
run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000ca
go23 "23c. RED CONTROL: the sha is the tip of the author's c-222-retry -> GO naming that ref" \
  "$RSHA" 23000000-0000-4000-8000-0000000000ca "origin ref refs/heads/c-222-retry"
"${G[@]}" -C "$T/repo" push -q origin ":refs/heads/c-222-retry"
for ref in refs/tags/hold-me refs/heads/other-lane refs/heads/review/c002-xy; do
  "${G[@]}" -C "$T/repo" push -q origin "$RSHA:$ref"
  run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000cb
  refused "23c. RED CONTROL: the sha only on the unrelated $ref -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${RSHA:0:12}"
  "${G[@]}" -C "$T/repo" push -q origin ":$ref"
done
# (b) b27-01: the sha landed on origin's master, the row's branch deleted there; a local branch and an author
# worktree still hold it (the live case: c-247's worktree) -> 'on origin/master', and one GO only
OMASTER=$("${G[@]}" -C "$T/repo" ls-remote origin refs/heads/master | awk '{print $1}')
BSHA=$(c23 c-222-landed "landed on master"); "${G[@]}" -C "$T/repo" push -q origin "$BSHA:refs/heads/master"
"${G[@]}" -C "$T/repo" worktree add -q --detach "$T/wt/c-222" "$BSHA" 2>/dev/null
run23 "23b" review/c002-landed "$BSHA" 23000000-0000-4000-8000-0000000000b1
go23 "23b. RED CONTROL: the row's branch is not on origin, the sha is on origin's master -> GO, 'on origin/master'" \
  "$BSHA" 23000000-0000-4000-8000-0000000000b1 "on origin/master (it landed"
if grep -q 'found locally only' "$T/s/sent.log" "$LOG" "$T/out"; then
  fail "23b. a landed sha is called 'found locally only': $(grep -h 'found locally only' "$T/s/sent.log" "$T/out")"
else pass "23b. a landed sha is never called 'found locally only'"; fi
run
if [[ $(gos) == 1 && $(count "$LOG" '^PASS ') == 1 ]]; then pass "23b. RED CONTROL: the next cron tick sends nothing again"
else fail "23b. retick gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/c-222"
"${G[@]}" -C "$T/repo" push -q -f origin "$OMASTER:refs/heads/master"; "${G[@]}" -C "$T/repo" update-ref -d refs/heads/c-222-landed
# W3 (g-416): origin unreadable while the row's branch there points elsewhere: no local-only GO
XSHA=$(c23 review/c002-w3 "local tip of the row's branch"); "${G[@]}" -C "$T/repo" push -q origin "$SHA:refs/heads/review/c002-w3"
OURL=$("${G[@]}" -C "$T/repo" remote get-url origin)
"${G[@]}" -C "$T/repo" remote set-url origin "$T/no-such-origin.git"
run23 "23a" review/c002-w3 "$XSHA" 23000000-0000-4000-8000-0000000000a6
"${G[@]}" -C "$T/repo" remote set-url origin "$OURL"
refused "23a. RED CONTROL: git ls-remote origin fails -> rc 5 saying so, never 'found locally only'" $rc 5 "git ls-remote origin failed"

# --- 25. one review seat, named with and without hand-<box>- (SPL-5670) ----------------------------------------
# SPL-5606/5607/5657/5658: g-374, g-376, g-386, g-388 logged `WAIT ... c002-spl5606-ci50-02-grok-reviewer` (the
# window title) and waited for `hand-sat-c002-spl5606-ci50-02-grok-reviewer`, their own placed brief
reset25() { reset; mkdir -p "$S/dispatch/briefs"; live g-111 c002-x-grok-reviewer; pbrief hand-sat-c002-x-grok-reviewer "$(prose)"; }
reset25
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 0 ]] && grep -qE "^PASS [^ ]+ 25000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "25. RED CONTROL: the only seat (title c002-x-grok-reviewer, brief hand-sat-c002-x-grok-reviewer.md) -> GO, no WAIT" ||
  fail "25. one seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset25; live a-333 c002-x-agy-strings
pbrief c002-x-agy-strings "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'review seat(s): c002-x-agy-strings\.' "$T/s/sent.log" &&
  pass "25. RED CONTROL: a real second seat that has not answered still WAITs rc 10, for it alone" ||
  fail "25. second seat rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset25; live a-333 c002-x-agy-strings
pbrief hand-sat-c002-x-agy-strings "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
echo "WAIT 2026-10-28T11:58:00Z 25000000-0000-4000-8000-0000000000aa $TASK c-222 a-333 $SHA c002-x-agy-strings" >>"$LOG"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "25. a hand-sat-<slug> seat whose PASS is logged WAIT under <slug> has answered -> GO" ||
  fail "25. hand sibling WAIT rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# --- 32. a seat whose title is no slug: its own slug from its worktree branch (SPL-6505) ----------------
# a-565 on sat: title "review human-order actor", branch a-565-c002-r99-01-orc-human-order-actor-agy-reviewer,
# its lifetime brief the placed brief plus the owner orders the spawn appends (so no byte match either)
reset32() {
  reset; rm -rf "${S:?}/g-111"; mkdir -p "$S/agents" "$S/dispatch/briefs" "$S/a-333/lifetime"
  "${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/a-333" 2>/dev/null
  "${G[@]}" -C "$T/repo" branch -qD a-333-c002-x-agy-reviewer 2>/dev/null
  "${G[@]}" -C "$T/repo" worktree add -q -b a-333-c002-x-agy-reviewer "$T/wt/a-333" "$SHA" 2>/dev/null
  printf '{"id":"a-333","title":"review x actor","worktree":"%s","v":1}\n' "${1-$T/wt/a-333}" >"$S/agents/a-333.json"
  pbrief c002-x-agy-reviewer "$(prose)"
  { cat "$S/dispatch/briefs/c002-x-agy-reviewer.md"; printf '\n## Owner orders on these paths\n\n- none\n'; } >"$S/a-333/lifetime/brief.md"
  rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
}
reset32
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 32000000-0000-4000-8000-000000000001 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "32. RED CONTROL: a seat titled 'review x actor' on branch a-333-c002-x-agy-reviewer is not its own sibling -> GO" ||
  fail "32. own seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset32; live g-111 c002-x-grok-reviewer; pbrief c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ 32000000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA c002-x-agy-reviewer$" "$LOG" &&
  grep -q 'other review seat(s): c002-x-grok-reviewer\.' "$T/s/sent.log" && ! grep -q 'seat(s):.*c002-x-agy-reviewer' "$T/s/sent.log" &&
  pass "32. control: a real second seat still waits (rc 10), the WAIT names it, the reviewer's own slug on the line" ||
  fail "32. second seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log")"
reset32 ""
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && pass "32. a record with no worktree: the Placement slug of its lifetime brief is its own (SPL-8981) -> GO" ||
  fail "32. no worktree rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset32 ""; sed -i 's/Placement slug `c002-x-agy-reviewer`\. //' "$S/a-333/lifetime/brief.md"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && pass "32. control: no worktree and no Placement slug line keeps today's path (rc 10)" ||
  fail "32. no worktree, no slug line rc=$rc out=$(tail -3 "$T/out")"
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/a-333" 2>/dev/null

# --- 51. a sibling seat never placed: its spawn ask declined, no record (SPL-8024) ----------------------------
# SPL-7994 g-222 PASS ae538087 and SPL-8012 g-226 PASS c313a8f5 each WAITed rc 10 on an agy seat whose ask
# (e19dfcc5, f53033e7) was declined when the R7 moved to grok: no identity record, no lane branch, the
# brief left in dispatch/briefs. The hub stub answers `ask list` with $ASKS_JSON and logs its args.
cat >"$T/asks.sh" <<'HUB'
#!/bin/sh
echo "$*" >>"$ASKS_LOG"
[ "$1" = ask ] && [ "$2" = list ] && [ -z "${ASKS_STUB_FAIL:-}" ] || exit 1
cat "$ASKS_JSON"
HUB
chmod +x "$T/asks.sh"
run51() { run ASKS_FLEET=main LANE_BOX=boxa ASKS_HUB_CMD="$T/asks.sh" ASKS_JSON="$T/s/asks.json" ASKS_LOG="$T/s/asks.log" "$@"; }
# reset51 <state>:<placement>...: reset17 without m-874's record (the seat never spawned), one ask per arg
reset51() {
  local a n=0 rows=()
  reset17; rm -f "$S/agents/retired/m-874."*.json
  for a in "$@"; do
    n=$((n + 1)); rows+=("{\"ask_id\":\"5100000$n-0000-4000-8000-000000000000\",\"state\":\"${a%%:*}\",\"placement\":\"${a#*:}\"}")
  done
  local IFS=,; printf '{"asks":[%s]}\n' "${rows[*]}" >"$T/s/asks.json"
}
for gone in "declined:agy:hand-boxa-c002-x-mistral-reviewer|declined" "dead:mistral:c002-x-mistral-reviewer|dead" \
            "declined:agy:c002-x-mistral-reviewer declined:grok:c002-x-mistral-reviewer|declined"; do
  read -r -a a51 <<<"${gone%%|*}"; reset51 "${a51[@]}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 51000000-0000-4000-8000-000000000001)
  run51 REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 51000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
    grep -q "review seat c002-x-mistral-reviewer was never placed (ask 51000001 ${gone#*|}, no identity record)" "$T/out" &&
    grep -q '^ask list --fleet main --role orch --all$' "$T/s/asks.log" &&
    pass "51. RED CONTROL: a sibling seat with no record whose ask(s) ${gone%%|*} -> never placed, rc 0, one GO" ||
    fail "51. unplaced ${gone%%|*} rc=$rc gos=$(gos) waits=$(waits) out=$(tail -3 "$T/out")"
done
for held in "an open queue row|queued:agy:c002-x-mistral-reviewer" \
            "a declined ask re-queued|declined:agy:c002-x-mistral-reviewer queued:grok:c002-x-mistral-reviewer" \
            "an ask open, acked or paused|open:agy:c002-x-mistral-reviewer acked:agy:c002-x-mistral-reviewer paused:agy:c002-x-mistral-reviewer" \
            "a declined ask and one placed (done)|declined:agy:c002-x-mistral-reviewer done:grok:c002-x-mistral-reviewer" \
            "no ask for its slug (a hand placement)|declined:agy:c002-x-other-reviewer declined:agy:c002-x-mistral-reviewer-2" \
            "the hub unread|declined:agy:c002-x-mistral-reviewer|ASKS_STUB_FAIL=1"; do
  IFS='|' read -r h51 a51s e51 <<<"$held"; read -r -a a51 <<<"$a51s"; reset51 "${a51[@]}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 51000000-0000-4000-8000-000000000002)
  run51 REVIEW_GO_MSG="$f" ${e51:+"$e51"}; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-mistral-reviewer' "$T/s/sent.log" &&
    pass "51. control: a sibling seat with no record and $h51 still holds the GO (rc 10)" || fail "51. $h51 rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 56. two seats, one change: a FAIL from either holds the GO (SPL-8408) ------------------------------------
reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f1
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 )) && [[ $(gos) == 0 && $(holds) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qE "^WAIT [^ ]+ 56000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA " "$LOG" &&
  grep -q 'FAIL from a-333@boxb on this sha: a FAIL from either seat' "$T/s/sent.log"; then
  pass "56. RED CONTROL: a two-seat PASS while the other seat's FAIL stands -> rc 10, no GO, WAIT naming the FAIL"
else fail "56. PASS+FAIL rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
reset16; live a-333 c002-x-agy-strings; printf 'Review-Half: TESTS\nReview-Pair: c002-x-agy-strings\n' >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && pass "56. PASS + none from the live second seat -> rc 10, no GO" ||
  fail "56. PASS+none rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; half g-111 TESTS c002-x-code-r7
other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f2; other 20261028T115500Z PASS 56000000-0000-4000-8000-0000000000f3; paired 56000000-0000-4000-8000-0000000000f3
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 1 )) && pass "56. PASS + PASS (the other seat's newest line, after its FAIL, verified) -> GO" ||
  fail "56. PASS+PASS rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f4
f=$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"
mv "$f" "$S/c-002/archive/"
rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; half a-333 CODE c002-x-grok-r7; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 1 )) && grep -qE "^PASS [^ ]+ 56000000-0000-4000-8000-000000000005 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "56. the FAIL seat's later PASS on the sha, the other seat's WAIT logged -> the one GO" ||
  fail "56. later PASS rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
for c in "a one-seat brief (no Review-Half:), today's rule|reset; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f6" \
         "a FAIL on another sha|reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f7 0123456789abcdef0123456789abcdef01234567; paired 56000000-0000-4000-8000-0000000000f8"; do
  eval "${c#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000006)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "56. control: ${c%%|*} with another seat's FAIL -> GO" || fail "56. ${c%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 56c. a re-placed half: its PASS counts for that half (SPL-8918) ------------------------------------------
# The SPL-8827 case: the CODE brief's Review-Pair: names the first TESTS slug, whose seat (c-555) never answers;
# the TESTS half was re-placed as c003-x-r2b-grok-tests-reviewer (g-111). All three seats are live, read by title.
# split56c <slug> <HALF> <pair slug>: a placed half in dispatch/briefs (prose row, as a hand placement writes it)
split56c() { pbrief "$1" "$(prose)"; printf 'Review-Half: %s\nReview-Pair: %s\n' "$2" "$3" >>"$S/dispatch/briefs/$1.md"; }
# reset56c [no-replacement]: CODE a-333 + the first TESTS seat c-555 (+ the re-placed TESTS seat g-111)
reset56c() {
  reset; rm -rf "${S:?}/g-111" "${S:?}/c-222"; mkdir -p "$S/dispatch/briefs"
  pbrief c002-x "Do: a small orc fix. Tests green."
  split56c hand-sat-c003-x-r2-reviewer CODE hand-sat-c003-x-r2-tests-reviewer; live a-333 c003-x-r2-reviewer
  split56c hand-sat-c003-x-r2-tests-reviewer TESTS hand-sat-c003-x-r2-reviewer; live c-555 c003-x-r2-tests-reviewer
  rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  [[ -n "${1:-}" ]] && return 0
  split56c c003-x-r2b-grok-tests-reviewer TESTS hand-sat-c003-x-r2-reviewer; live g-111 c003-x-r2b-grok-tests-reviewer
}
reset56c
f=$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 56c00000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ 56c00000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA c003-x-r2b-grok-tests-reviewer$" "$LOG" &&
  grep -q 'hand-sat-c003-x-r2-reviewer' "$T/s/sent.log" && ! grep -q 'r2-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. the re-placed TESTS seat's PASS waits for the CODE seat only, not for the half it replaced" ||
  fail "56c. tests first rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
mv "$f" "$S/c-002/archive/"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ 56c00000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "56c. RED CONTROL: the CODE PASS after the re-placed TESTS seat's PASS -> the one GO (was rc 10 on the old Review-Pair: slug)" ||
  fail "56c. code second rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset56c no-replacement
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'hand-sat-c003-x-r2-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. control: the TESTS half truly missing (no re-placed seat) -> rc 10, no GO" ||
  fail "56c. missing half rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset56c
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'hand-sat-c003-x-r2-tests-reviewer' "$T/s/sent.log" && grep -q 'c003-x-r2b-grok-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. control: the re-placed TESTS seat with no PASS yet covers nothing -> rc 10, both TESTS seats waited for" ||
  fail "56c. no tests pass rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset56c
msg 20261028T115700Z g-444@boxb "$(line g-444 grok FAIL | sed 's/^review: g-444@boxa/review: g-444@boxb/')" 56c00000-0000-4000-8000-0000000000f1 result archive >/dev/null
printf 'WAIT 2026-10-28T11:58:00Z 56c00000-0000-4000-8000-0000000000f9 %s c-222 g-111 %s c003-x-r2b-grok-tests-reviewer\n' "$TASK" "$SHA" >>"$LOG"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'FAIL from g-444@boxb on this sha' "$T/s/sent.log" &&
  pass "56c. control: a re-placed half covered, another seat's FAIL on the sha still holds -> rc 10" ||
  fail "56c. fail holds rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 56b. the pair together ran every selected e2e file (SPL-8794) ------------------------------------------
W56="$T/w56"; "${G[@]}" clone -q "$T/origin.git" "$W56" 2>/dev/null
mkdir -p "$W56/csi-spl-wui/src/components" "$W56/csi-spl-wui/tests/e2e"
printf '<template><div data-testid="foo-pane-root"/></template>\n' >"$W56/csi-spl-wui/src/components/FooPane.vue"
printf "await page.waitForSelector('[data-testid=\"foo-pane-root\"]')\n" >"$W56/csi-spl-wui/tests/e2e/foo-pane.test.mjs"
"${G[@]}" -C "$W56" add csi-spl-wui; "${G[@]}" -C "$W56" commit -qm wui
"${G[@]}" -C "$W56" push -q origin HEAD:refs/heads/review/w56
SHA0="$SHA"; SHA="$("${G[@]}" -C "$W56" rev-parse HEAD)"
E56="node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs" U56="bash csi-spl-orc/src/bash/tests/foo.tst.sh"
# seat56 <id> <HALF or -> <pair slug> <command>: a placed seat of the WUI sha and its log
seat56() {
  rbrief "$1" "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; sed -i 's#review/c002-x#review/w56#' "$S/$1/lifetime/brief.md"
  [[ "$2" == - ]] || half "$1" "$2" "$3"
  rlog "$1" "$4"
}
code56() { line "$1" "$2" PASS "$U56" | sed 's#0 failures |#0 failures; NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half, c003-x-tests-r7 |#'; }
go56() { f=$(msg "$1" "$2@boxa" "$3" "$4"); run REVIEW_GO_MSG="$f" REVIEW_GO_REPO="$W56"; rc=$?; }
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"; seat56 a-333 TESTS c003-x-r7 "$E56"
go56 20261028T115800Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000001
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q "^E2E-HALF [^ ]* 56b00000-0000-4000-8000-000000000001 $SHA$" "$LOG" &&
  grep -q 'no verified PASS that ran them is in' "$T/s/sent.log" &&
  pass "56b. RED CONTROL: the CODE half first, nobody ran the e2e yet -> rc 10, no GO (was rc 8)" ||
  fail "56b. code first rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
go56 20261028T115900Z a-333 "$(line a-333 agy PASS "$E56")" 56b00000-0000-4000-8000-000000000002
(( rc == 0 && $(gos) == 1 )) && pass "56b. then the TESTS half's PASS that ran the file -> the one GO" ||
  fail "56b. tests second rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"
printf 'WAIT 2026-10-28T11:58:00Z 56b00000-0000-4000-8000-000000000003 %s c-222 a-333 %s c003-x-tests-r7\n' "$TASK" "$SHA" >>"$LOG"
go56 20261028T115900Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000004
(( rc == 0 && $(gos) == 1 )) && pass "56b. RED CONTROL: the CODE half after the TESTS seat's verified PASS -> GO (was rc 8)" ||
  fail "56b. code second rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"; seat56 a-333 CODE c003-x-tests-r7 "$U56"
go56 20261028T115800Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000005
go56 20261028T115900Z a-333 "$(code56 a-333 agy)" 56b00000-0000-4000-8000-000000000006
(( rc == 10 && $(gos) == 0 && $(waits) == 2 )) && pass "56b. RED CONTROL: two halves that both left the file out never prove each other -> rc 10, no GO" ||
  fail "56b. two code rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
for c in "a TESTS half|TESTS" "a ONE-seat review|-"; do
  reset; seat56 g-111 "${c#*|}" c003-x-r7 "$U56"
  go56 20261028T115900Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000007
  (( rc == 8 && $(gos) == 0 )) && pass "56b. control: ${c%%|*} missing the e2e file -> rc 8, no GO" ||
    fail "56b. ${c%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done
SHA="$SHA0"

# --- 58. a land brief naming the reviewed sha is no review seat (SPL-8617) ---------------------------------
# lbrief <slug>: a LAND brief that names the author and the sha (the holder's GO condition)
# shellcheck disable=SC2016 # the backticks are markdown, not an expansion
lbrief() { printf '# Lane brief: LAND SPL-1 (a small orc fix), grok R7 PASS + line ok\n\nAuthor c-222@boxa (claude). Branch `review/c002-x` at `%s`. Land it once the GO is sent.\n' "${SHA:0:12}" >"$S/dispatch/briefs/$1.md"; }
reset14; lbrief c003-x-land; live c-555 c003-x-land
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 58000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "58. RED CONTROL: a live LAND brief naming the author and sha is no review seat -> GO, no rc 10" ||
  fail "58. land brief rc=$rc gos=$(gos) waits=$(waits) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset14; lbrief c003-x-land; live c-555 c003-x-land
pbrief c002-x-agy-reviewer "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`."; live a-333 c002-x-agy-reviewer
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'other review seat(s): c002-x-agy-reviewer\.' "$T/s/sent.log" &&
  ! grep -q 'c003-x-land' "$T/s/sent.log" &&
  pass "58. control: a real second seat still waits at rc 10 for the seat alone, never the land brief" ||
  fail "58. pair rc=$rc gos=$(gos) waits=$(waits) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

parts_end spl-review-go-seats
