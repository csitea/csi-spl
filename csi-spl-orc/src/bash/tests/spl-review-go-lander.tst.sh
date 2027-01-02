#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_review_go_lander (SPL-8655, spec 206 section 2.17): a GO that
#          do_spl_review_go sent queues exactly ONE lander row, never a second.
#          A sandbox: its own SPOOL_ROOT and briefs dir, a bare origin with a
#          review branch, the sender, do_spl_ask_put and do_spl_spawn_enqueue
#          stubbed (they log their env). No network, no hub, no live spool.
#     1. COUNT a PASS + GO with no lander row -> exactly 1 lander row: one
#        brief <holder>-spl<n>-land-<sha8>.md (issue, branch, head sha,
#        patch-id, review msg, GO line, the author brief's Epic / Spec /
#        Class / Priority), 1 ask put, 1 enqueue (claude:<slug>, the author's
#        class), 1 LANDER row, 1 note to the holder
#     2. COUNT a rerun (a second GO of the same sha) -> 0 new rows
#     3. COUNT a live lander: a LANDER row of the same issue on a sha not on
#        master -> 0; a hand-written lander brief of the issue naming the
#        sha -> 0, naming a sha already on master -> 1 (that lander is done)
#     4. COUNT the sha already on origin/master -> 0; the same patch
#        rebased and landed under another sha -> 0; the same patch-id on a
#        second branch with a LANDER row -> 0
#     5. a dry run -> PLAN LANDER, nothing written or queued
#     6. no Class: line -> 0 rows, one hold note, action=lander-failed;
#        a failed enqueue -> no LANDER row, one hold note
#     7. REVIEW_GO_LANDER=0 -> nothing at all
#     9. the brief's step-1 duplicate check, run as written: an issue with
#        earlier commits on master and a new head -> 0; the head cherry-picked
#        onto master -> 1; the head itself an ancestor of master -> 1 (SPL-8899)
#    10. the lander's discussion (SPL-8939): an author brief with no
#        Discussion: + a reviewer brief `Ask-Topic: <uuid>` + review task
#        <uuid> -> the lander brief's `Discussion: <uuid>`, ASK_DISCUSSION
#        set, and the placer's links rule (spl_spawn_place_no_links) does not
#        refuse it; no reviewer brief -> the task uuid; control: an author
#        brief WITH Discussion: keeps it; none anywhere -> one WARN hold
#        naming the `Discussion: <uuid>` line to add, nothing queued
#    11. the author exited (do_spl_review_go's send rc 8 or 14, SPL-9069):
#        the brief says the GO was not delivered and carries it; control: a
#        delivered GO keeps the "sent GO" line
#    12. no wait for a RELEASE (SPL-9780, it ends SPL-9461's LAND FREEZE): the
#        brief has no LAND FREEZE line and no WAIT for the RELEASE; PREPARED
#        goes on at once to the one push to master, side by side; every stop
#        stays: a head on master, a rebase conflict, another patch-id, a red
#        test, the BLOCKED BY line, no force-push, no override
#    13. what counts as a lander brief (SPL-9514): its heading or slug says
#        LAND and it names a head, never a -reviewer brief; a review or author
#        brief of a land-train change (SPL-9450) does not stop the lander
#    14. the branch step 2 names, with a real id filled in, is read by the real
#        dga_who (the pre-push hook's) as that id, no AGENT_ID set (SPL-9654);
#        the head pushed for comparison goes to review/<your-id>-spl<n>-land
#    15. the name of a lander brief (SPL-9482): <x>-spl<n>-land.md,
#        <x>-spl<n>-land-<sha 8>.md and hand-<box>-<x>-spl<n>-land-<sha 8>.md
#        stop the lander; -lander-*, -landing or a -reviewer brief never
#        do, whatever its heading
#    16. a dead lander holds nothing back (SPL-10046): a LANDER row, or a
#        lander brief, whose ask is closed and whose lane is not live -> 1;
#        its ask waiting or its lane live -> 0; the hub or the lane map
#        unread, or an ask nobody knows -> 0, why=lander-state-unread
#    17. a lander the hub parked (SPL-9351, its discussion is archived): the
#        holder is told PARKED, the hub's reason and what to do, never "LANDER
#        queued"; its LANDER row is written, so a rerun queues no second one;
#        control: a queued lander is told as queued, whatever the shell holds
#    18. a lander holds back only the same change (SPL-10392): a live lander
#        of another review task and other files -> 1 (a row or a brief);
#        the same task, a task that cannot be read, another task on the
#        same branch, patch-id or files, or whose sha is no commit -> 0
#    19. COUNT one check reads master's patch-ids once, whatever the number of
#        earlier landings, and asks each landed sha once (SPL-10397); its cache
#        file is gone after it; no or a bad cache file -> the same answer
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
LANDER="${REVIEW_GO_LANDER_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-go-lander.func.sh}"
GOF="$PROJ_ROOT/src/bash/run/spl-review-go.func.sh"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)

"${G[@]}" init -q --bare "$T/origin.git"
"${G[@]}" clone -q "$T/origin.git" "$T/repo" 2>/dev/null
seq 1 20 >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" add a.txt && "${G[@]}" -C "$T/repo" commit -qm base
"${G[@]}" -C "$T/repo" push -q origin HEAD:master
# branch_of <name> <file> <subject>: one commit off origin/master on origin/review/<name>; prints its sha
branch_of() {
  "${G[@]}" -C "$T/repo" checkout -q -B "$1" origin/master
  echo "$1" >"$T/repo/$2" && "${G[@]}" -C "$T/repo" add "$2" && "${G[@]}" -C "$T/repo" commit -qm "$3"
  "${G[@]}" -C "$T/repo" push -q origin "HEAD:refs/heads/review/$1"
  "${G[@]}" -C "$T/repo" rev-parse HEAD
}
S1=$(branch_of c-222-feat b.txt "feat(orc, SPL-77): b")
"${G[@]}" -C "$T/repo" checkout -q master
AB="$T/author-brief.md"
printf '# Lane brief: feat b\n\nIssue: SPL-77\nEpic: SPL-2398\nSpec: csi-spl-doc/specs/206-delivery-throughput\nClass: feature\nKind: simple_coding\nPriority: 2\nTopic: t-1\nDiscussion: b3bde931-773e-4a19-ad66-6b8a1306e7e7\n' >"$AB"

# reset: a fresh spool root (automation.log, briefs, call and send logs)
reset() { rm -rf "$T/s" && mkdir -p "$T/s/dispatch/briefs" && : >"$T/s/dispatch/automation.log"; }
# run <sha> <branch> [VAR=value]...: the lander of one GO; output in $T/out
run() {
  local sha="$1" br="$2"; shift 2
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/s" REVIEW_GO_REPO="$T/repo" REVIEW_GO_SEND="$T/send.sh" \
    SEND_LOG="$T/s/sent.log" CALLS="$T/s/calls" LEASE_MACHINE=boxa REVIEW_GO_FROM=c-001 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    spl_role_seat() { echo c-001; }
    do_spl_ask_put() { echo "put ask=$ASK_ID kind=$ASK_KIND from=$ASK_FROM topic=$ASK_TOPIC disc=$ASK_DISCUSSION" >>"$CALLS"; }
    do_spl_spawn_enqueue() { echo "enqueue ask=$ASK_ID place=$SPAWN_PLACE class=$SPAWN_CLASS" >>"$CALLS"; [[ -z "${PARKED:-}" ]] || SPAWN_ENQUEUE_PARKED="$PARKED"; [[ -z "${FAIL_ENQUEUE:-}" ]]; }
    source "$0" && source "$1" || exit 97
    spl_asks_init() { :; }
    spl_asks_hub_list() { cat "$SPOOL_ROOT/asks.json" 2>/dev/null; }
    _spl_review_go_lanes() { cat "$SPOOL_ROOT/lanes.json" 2>/dev/null; }
    spl_review_go_lander c-003 09000000-0000-4000-8000-000000000009 "${TASK_ID:-dispatch-x}" c-222 boxa a-111 "$2" "$3" "$4" "$SPOOL_ROOT/dispatch/automation.log" "${DRY:-0}" "${RB:-}"' \
    "$GOF" "$LANDER" "$sha" "$br" "$AB" >"$T/out" 2>&1
}
printf '#!/usr/bin/env bash\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"
count() { local n; n=$(grep -c -- "${2:-.}" "$1" 2>/dev/null); echo "${n:-0}"; }
rows() { count "$T/s/dispatch/automation.log" '^LANDER '; }
enq() { count "$T/s/calls" '^enqueue '; }
briefs() { find "$T/s/dispatch/briefs" -name '*-land-*.md' | wc -l; }

# --- 1. a PASS + GO with no lander row: exactly one ----------------------------
reset
run "$S1" review/c-222-feat; rc=$?
BF="$T/s/dispatch/briefs/c003-spl77-land-${S1:0:8}.md"
PID=$("${G[@]}" -C "$T/repo" diff "$("${G[@]}" -C "$T/repo" merge-base origin/master "$S1")" "$S1" | git patch-id --stable | awk '{print $1}')
if (( rc == 0 )) && [[ $(rows) == 1 && $(enq) == 1 && $(count "$T/s/calls" '^put ') == 1 && $(briefs) == 1 ]] &&
  grep -q "^enqueue ask=.* place=claude:c003-spl77-land-${S1:0:8} class=feature$" "$T/s/calls" &&
  grep -q "^put .* topic=dispatch-x-land disc=b3bde931-773e-4a19-ad66-6b8a1306e7e7$" "$T/s/calls" &&
  grep -q "^LANDER [^ ]* 09000000-0000-4000-8000-000000000009 dispatch-x c-222 $S1 SPL-77 $PID c003-spl77-land-${S1:0:8} " "$T/s/dispatch/automation.log" &&
  grep -qx 'Issue: SPL-77' "$BF" && grep -qx 'Class: feature' "$BF" && grep -qx 'Priority: 2' "$BF" &&
  grep -qx 'Epic: SPL-2398' "$BF" && grep -qx 'Task: dispatch-x-land' "$BF" && grep -q "head \`$S1\`" "$BF" &&
  grep -q "Patch-id (stable) $PID" "$BF" && grep -q "GO $S1" "$BF" && grep -q 'review/c-222-feat' "$BF" &&
  [[ $(count "$T/s/sent.log" '--to c-003 --kind note --task review-go --body LANDER queued') == 1 ]]; then
  pass "1. COUNT: a PASS + GO with no lander row -> exactly 1 lander row (brief, put, enqueue, LANDER row, note)"
else fail "1. rc=$rc rows=$(rows) enq=$(enq) briefs=$(briefs) calls=$(cat "$T/s/calls" 2>/dev/null) out=$(cat "$T/out")"; fi

# --- 2. a rerun: 0 new -----------------------------------------------------------
run "$S1" review/c-222-feat; rc=$?
if (( rc == 0 )) && [[ $(rows) == 1 && $(enq) == 1 && $(briefs) == 1 ]] &&
  grep -q "action=lander-skip sha=$S1 why=lander-row-sha" "$T/s/dispatch/automation.log"; then
  pass "2. COUNT: a rerun (second GO of the sha) -> 0 new lander rows"
else fail "2. rc=$rc rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi

# --- 3. a live lander: 0 ---------------------------------------------------------
S2=$(branch_of c-222-feat-r2 c.txt "feat(orc, SPL-77): c")
"${G[@]}" -C "$T/repo" checkout -q master
echo "[{\"ask_id\": \"x\", \"placement\": \"claude:c003-spl77-land-${S1:0:8}\", \"state\": \"queued\"}]" >"$T/s/asks.json"
echo '{"lanes": []}' >"$T/s/lanes.json"
run "$S2" review/c-222-feat-r2
if [[ $(rows) == 1 && $(enq) == 1 ]] && grep -q "action=lander-skip sha=$S2 why=live-lander-row:${S1:0:12}" "$T/s/dispatch/automation.log"; then
  pass "3. COUNT: a live LANDER row of the same issue (sha not on master) -> 0 new"
else fail "3. live row rows=$(rows) enq=$(enq) log=$(cat "$T/s/dispatch/automation.log") out=$(cat "$T/out")"; fi
reset
printf '# Lane brief: LAND SPL-77\n\n- Branch `review/c-222-feat`, head `%s`\n' "$S1" >"$T/s/dispatch/briefs/c002-spl77-land.md"
run "$S1" review/c-222-feat
if [[ $(rows) == 0 && $(enq) == 0 ]] && grep -q "why=lander-brief:c002-spl77-land.md" "$T/s/dispatch/automation.log"; then
  pass "3. COUNT: a hand-written lander brief naming the sha -> 0"
else fail "3. hand brief rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi
BASE=$("${G[@]}" -C "$T/repo" rev-parse origin/master)
printf '# Lane brief: LAND SPL-77 (earlier round)\n\n- head `%s`\n' "$BASE" >"$T/s/dispatch/briefs/c002-spl77-land.md"
run "$S1" review/c-222-feat
[[ $(rows) == 1 && $(enq) == 1 ]] && pass "3. control: a lander brief of the issue whose sha is on master (done) -> 1" ||
  fail "3. done brief rows=$(rows) enq=$(enq) out=$(cat "$T/out")"

# --- 4. already landed, or the same patch elsewhere: 0 ---------------------------
reset
S3=$(branch_of c-222-landed d.txt "feat(orc, SPL-78): d")
"${G[@]}" -C "$T/repo" push -q origin "$S3:refs/heads/master" && "${G[@]}" -C "$T/repo" fetch -q origin
"${G[@]}" -C "$T/repo" checkout -q master
run "$S3" review/c-222-landed
if [[ $(rows) == 0 && $(enq) == 0 ]] && grep -q "sha=$S3 why=on-master" "$T/s/dispatch/automation.log"; then
  pass "4. COUNT: the sha already on origin/master -> 0"
else fail "4. on master rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi
# the same change as S1, landed under another sha (rebased onto the new master)
"${G[@]}" -C "$T/repo" checkout -q -B relanded origin/master
"${G[@]}" -C "$T/repo" cherry-pick "$S1" >/dev/null && "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/master && "${G[@]}" -C "$T/repo" fetch -q origin
"${G[@]}" -C "$T/repo" checkout -q master
run "$S1" review/c-222-feat
if [[ $(rows) == 0 && $(enq) == 0 ]] && grep -q "sha=$S1 why=on-master" "$T/s/dispatch/automation.log"; then
  pass "4. COUNT: the same patch landed under another sha -> 0"
else fail "4. relanded rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi
# the same patch-id on a second branch, its first lander queued: 0
reset
S4=$(branch_of c-222-p e.txt "feat(orc, SPL-79): e")
"${G[@]}" -C "$T/repo" checkout -q -B c-333-p origin/master
"${G[@]}" -C "$T/repo" cherry-pick "$S4" >/dev/null && "${G[@]}" -C "$T/repo" commit -q --amend -m "feat(orc, SPL-80): e again" &&
  "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/c-333-p
S5=$("${G[@]}" -C "$T/repo" rev-parse HEAD); "${G[@]}" -C "$T/repo" checkout -q master
sed 's/SPL-77/SPL-79/' "$AB" >"$T/ab79" && cp "$AB" "$T/ab77" && cp "$T/ab79" "$AB"
run "$S4" review/c-222-p
sed 's/SPL-79/SPL-80/' "$T/ab77" | sed 's/SPL-77/SPL-80/' >"$AB"
run "$S5" review/c-333-p
cp "$T/ab77" "$AB"
if [[ "$S4" != "$S5" && $(rows) == 1 && $(enq) == 1 ]] && grep -q "sha=$S5 why=lander-row-patch-id" "$T/s/dispatch/automation.log"; then
  pass "4. COUNT: the same patch-id on a second branch (another issue key) -> 0 new"
else fail "4. patch-id rows=$(rows) enq=$(enq) log=$(cat "$T/s/dispatch/automation.log") out=$(cat "$T/out")"; fi

# --- 5. dry run --------------------------------------------------------------------
reset
S6=$(branch_of c-222-dry f.txt "feat(orc, SPL-77): f"); "${G[@]}" -C "$T/repo" checkout -q master
run "$S6" review/c-222-dry DRY=1
if [[ $(rows) == 0 && $(enq) == 0 && $(briefs) == 0 && ! -s "$T/s/dispatch/automation.log" && ! -e "$T/s/sent.log" ]] &&
  grep -q "^PLAN LANDER SPL-77 ${S6:0:12} " "$T/out"; then
  pass "5. a dry run -> PLAN LANDER, nothing written or queued"
else fail "5. dry rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi

# --- 6. holds --------------------------------------------------------------------
reset
grep -v '^Class:' "$T/ab77" >"$AB"
run "$S6" review/c-222-dry
cp "$T/ab77" "$AB"
if [[ $(rows) == 0 && $(enq) == 0 && $(count "$T/s/sent.log" 'LANDER HOLD') == 1 ]] && grep -q 'action=lander-failed' "$T/s/dispatch/automation.log"; then
  pass "6. no Class: line -> 0 rows, one hold note, lander-failed"
else fail "6. no class rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi
reset
run "$S6" review/c-222-dry FAIL_ENQUEUE=1
if [[ $(rows) == 0 && $(enq) == 1 && $(count "$T/s/sent.log" 'LANDER HOLD') == 1 ]] && grep -q 'action=lander-failed' "$T/s/dispatch/automation.log"; then
  pass "6. a failed enqueue -> no LANDER row, one hold note"
else fail "6. enqueue fail rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi

# --- 7. off ----------------------------------------------------------------------
reset
run "$S6" review/c-222-dry REVIEW_GO_LANDER=0
if [[ $(rows) == 0 && $(enq) == 0 && $(briefs) == 0 && ! -s "$T/s/dispatch/automation.log" && ! -e "$T/s/sent.log" ]]; then
  pass "7. REVIEW_GO_LANDER=0 -> nothing"
else fail "7. off rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi

# --- 8. the wiring ---------------------------------------------------------------
BODY=$(bash -c 'source "$1" && declare -f _spl_review_go_one' _ "${REVIEW_GO_FUNC:-$GOF}" 2>/dev/null)
if grep -A3 '_spl_review_go_send "$holder"' <<<"$BODY" | grep '|| return $?' >/dev/null &&
  grep -A3 '_spl_review_go_send "$holder"' <<<"$BODY" | grep 'spl_review_go_lander "$holder" "$mid"' >/dev/null; then
  pass "8. _spl_review_go_one calls the lander after a GO send that returned 0"
else fail "8. no lander call after the GO send in _spl_review_go_one"; fi

# --- 9. the brief's duplicate check (SPL-8899) -------------------------------------
# master already holds SPL-77 (the cherry-picked S1 of 4); a NEW head of the issue
dup_check() { sed -nE '/^1\. /s/.*`([^`]*)` must print 0.*/\1/p' "$1"; }
reset
S7=$(branch_of c-222-next g.txt "fix(orc, SPL-77): g"); "${G[@]}" -C "$T/repo" checkout -q master
run "$S7" review/c-222-next
BF="$T/s/dispatch/briefs/c003-spl77-land-${S7:0:8}.md"
CHK=$(dup_check "$BF")
N=$(cd "$T/repo" && bash -c "$CHK" 2>&1)
if [[ -n "$CHK" && "$N" == 0 ]]; then
  pass "9. the brief's duplicate check: an issue with earlier commits on master, a new head -> 0 (go on)"
else fail "9. new head: check=[$CHK] printed=[$N] brief=$(cat "$BF" 2>/dev/null)"; fi
"${G[@]}" -C "$T/repo" checkout -q -B picked origin/master
"${G[@]}" -C "$T/repo" cherry-pick "$S7" >/dev/null && "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/master && "${G[@]}" -C "$T/repo" fetch -q origin
"${G[@]}" -C "$T/repo" checkout -q master
N=$(cd "$T/repo" && bash -c "$CHK" 2>&1)
[[ -n "$CHK" && "$N" == 1 ]] && pass "9. control: the same head cherry-picked onto master -> 1 (STOP)" ||
  fail "9. picked: check=[$CHK] printed=[$N]"
"${G[@]}" -C "$T/repo" push -q origin "$S7:refs/heads/ff" && "${G[@]}" -C "$T/repo" fetch -q origin
N=$(cd "$T/repo" && bash -c "${CHK//origin\/master/origin/ff}" 2>&1)
[[ -n "$CHK" && "$N" == 1 ]] && pass "9. control: the head itself on master (an ancestor) -> 1 (STOP)" ||
  fail "9. ancestor: printed=[$N]"

# --- 10. the lander's discussion (SPL-8939) ---------------------------------------
U=4388468f-3cf0-563b-a5b7-3a6bf3b7310a TK=0e942bd4-2ec8-5793-b291-66ab151ae70c RB="$T/reviewer-brief.md"
printf '# Lane brief: R7 review of SPL-77\n\nIssue: SPL-77\nAsk-Topic: %s\n' "$U" >"$RB"
# no_links <task> <brief>: the placer's links rule on the lander's ask row; prints its refusal, empty = placed
no_links() {
  local row; row=$(jq -nc --arg t "$1-land" --arg d "$(sed -nE 's/^put .* disc=([^ ]*)$/\1/p' "$T/s/calls")" '{topic: $t, discussion: $d}')
  PROJ_PATH="$PROJ_ROOT" bash -c 'do_log() { :; }; source "$0" && spl_spawn_place_no_links "$1" "$2"' \
    "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" "$row" "$2" 2>/dev/null
}
grep -v '^Discussion:' "$T/ab77" >"$AB"
reset
run "$S6" review/c-222-dry TASK_ID="$TK" RB="$RB"
BF="$T/s/dispatch/briefs/c003-spl77-land-${S6:0:8}.md" NL=$(no_links "$TK" "$BF")
if [[ $(rows) == 1 && $(enq) == 1 && -z "$NL" ]] && grep -qx "Discussion: $U" "$BF" && grep -q "^put .* topic=$TK-land disc=$U$" "$T/s/calls"; then
  pass "10. no author Discussion: + reviewer Ask-Topic: + uuid task -> lander Discussion: <Ask-Topic uuid>, not refused for no discussion"
else fail "10. ask-topic rows=$(rows) enq=$(enq) no_links=[$NL] calls=$(cat "$T/s/calls" 2>/dev/null) brief=$(grep -i discussion "$BF" 2>/dev/null) out=$(cat "$T/out")"; fi
reset
run "$S6" review/c-222-dry TASK_ID="$TK"
NL=$(no_links "$TK" "$BF")
if [[ $(rows) == 1 && $(enq) == 1 && -z "$NL" ]] && grep -qx "Discussion: $TK" "$BF" && grep -q "^put .* disc=$TK$" "$T/s/calls"; then
  pass "10. no author Discussion:, no reviewer brief -> the review task uuid"
else fail "10. task rows=$(rows) enq=$(enq) no_links=[$NL] calls=$(cat "$T/s/calls" 2>/dev/null) out=$(cat "$T/out")"; fi
cp "$T/ab77" "$AB"
reset
run "$S6" review/c-222-dry TASK_ID="$TK" RB="$RB"
if [[ $(rows) == 1 && $(enq) == 1 ]] && grep -qx 'Discussion: b3bde931-773e-4a19-ad66-6b8a1306e7e7' "$BF" &&
  grep -q '^put .* disc=b3bde931-773e-4a19-ad66-6b8a1306e7e7$' "$T/s/calls"; then
  pass "10. control: an author brief WITH Discussion: keeps it"
else fail "10. control rows=$(rows) enq=$(enq) calls=$(cat "$T/s/calls" 2>/dev/null) out=$(cat "$T/out")"; fi
grep -v '^Discussion:' "$T/ab77" >"$AB"
printf '# Lane brief: R7 review of SPL-77\n\nIssue: SPL-77\n' >"$RB"
reset
run "$S6" review/c-222-dry RB="$RB"
cp "$T/ab77" "$AB"
if [[ $(rows) == 0 && $(enq) == 0 && $(briefs) == 0 && $(count "$T/out" '^WARN ') == 1 && $(count "$T/s/sent.log" 'LANDER HOLD') == 1 ]] &&
  grep -q "^WARN .*add a 'Discussion: <uuid>' line .* to the author brief $AB" "$T/out" && ! grep -q FATAL "$T/out" &&
  grep -q 'action=lander-failed why=no discussion' "$T/s/dispatch/automation.log"; then
  pass "10. no discussion anywhere -> one WARN naming the author brief and the Discussion: line, nothing queued"
else fail "10. none rows=$(rows) enq=$(enq) briefs=$(briefs) out=$(cat "$T/out")"; fi

# --- 11. the GO carried by the lander (SPL-9069): the author exited -------------
reset
run "$S6" review/c-222-dry _spl_review_go_gone=8; rc=$?
BF="$T/s/dispatch/briefs/c003-spl77-land-${S6:0:8}.md"
if (( rc == 0 )) && [[ $(rows) == 1 && $(enq) == 1 ]] &&
  grep -qF "\`GO $S6\` was not delivered to c-222 (spool-send rc 8: the author exited), so THIS brief carries the GO" "$BF" &&
  ! grep -q 'and sent `GO' "$BF"; then
  pass "11. an exited author (send rc 8) -> one lander whose brief carries the GO"
else fail "11. gone rc=$rc rows=$(rows) enq=$(enq) brief=$(grep '^- R7:' "$BF" 2>/dev/null) out=$(cat "$T/out")"; fi
reset
run "$S6" review/c-222-dry; rc=$?
grep -qF "and sent \`GO $S6\` to c-222, who has exited." "$BF" && ! grep -q 'THIS brief carries the GO' "$BF" &&
  pass "11. control: a delivered GO keeps the 'sent GO' line" || fail "11. control brief=$(grep '^- R7:' "$BF" 2>/dev/null)"

# --- 12. the lander lands without a RELEASE (SPL-9780) ---------------------------
if [[ "$(sed -n 1p "$BF")" == '# Lane brief: LAND SPL-77 '* ]] && ! grep -q 'LAND FREEZE' "$BF" &&
  ! grep -qi 'WAIT for the RELEASE' "$BF" && ! grep -q 'RELEASE message' "$BF"; then
  pass "12. the brief has no LAND FREEZE line and no WAIT for the RELEASE"
else fail "12. freeze/release text: $(grep -nE 'LAND FREEZE|RELEASE' "$BF" | cut -c1-120)"; fi
PREP=$(grep -nE '^5\. .*`PREPARED SPL-77 <new head>.*go on at once' "$BF" | cut -d: -f1)
PUSH=$(grep -n 'PUSH_BRANCH=master' "$BF" | cut -d: -f1)
if [[ "$PREP" =~ ^[0-9]+$ && "$PUSH" =~ ^[0-9]+$ ]] && (( PREP < PUSH )) &&
  grep -qE '^6\. Land: FETCH, rebase again if master moved, re-check the patch-id.*rerun the tests of step 4 when master changed a file they read.*PUSH_BRANCH=master.*never wait for another change or its CI' "$BF" &&
  grep -q 'land side by side' "$BF"; then
  pass "12. PREPARED goes on at once; step 6 fetches, rebases, re-checks, reruns and pushes master, side by side"
else fail "12. prepared line=[$PREP] push line=[$PUSH]: $(sed -n "${PUSH:-1}p" "$BF" | cut -c1-120)"; fi
miss12=""
grep -qE '^1\. .*on-master.*STOP' "$BF" || miss12+=" head-on-master"
grep -qE '^2\. .*conflict.*STOP.*BLOCKED BY rebase conflict' "$BF" || miss12+=" rebase-conflict"
grep -qE '^3\. .*patch-id --stable.*WAIT' "$BF" || miss12+=" patch-id"
grep -qE '^6\. .*red: STOP' "$BF" || miss12+=" red-test"
grep -q 'BLOCKED BY <test>' "$BF" || miss12+=" blocked-by"
grep -qi 'never SPL_PREPUSH_OVERRIDE' "$BF" || miss12+=" no-override"
grep -qE '^Change any patch.*force-push' "$BF" || miss12+=" no-force-push"
[[ -z "$miss12" ]] && pass "12. every stop stays: head on master, conflict, patch-id, red test, BLOCKED BY, no override, no force-push" ||
  fail "12. stops missing:$miss12"

# --- 13. what counts as a lander brief (SPL-9514) ---------------------------------
# SPL-9450, 2026-12-25: a review brief named *-land-train-any-box-reviewer.md kept a GO'd change without its lander
OTHER=0123456789abcdef0123456789abcdef01234567
# brief13 <file> <heading> <want landers> <case>: a brief of the issue naming the GO'd sha
brief13() {
  reset; printf '%s\n\nhead %s\n' "$2" "${5-$S6}" >"$T/s/dispatch/briefs/$1"
  run "$S6" review/c-222-dry
  [[ $(rows) == "$3" && $(enq) == "$3" ]] && pass "${SEC:-13}. $4 -> $3" || fail "${SEC:-13}. $4: rows=$(rows) enq=$(enq) log=$(cat "$T/s/dispatch/automation.log")"
}
brief13 c003-spl77-land-train-any-box-reviewer.md '# Lane brief: R7 of SPL-77 (PRIO-01): the land train' 1 "RED CONTROL: SPL-9450's review brief is no lander brief"
brief13 c003-spl77-land-train-any-box.md '# Lane brief: the land train takes changes of every box' 1 "RED CONTROL: the author brief of a land-train change is no lander brief"
brief13 c003-spl77-land-reviewer.md '# Lane brief: LAND SPL-77 review' 1 "a -reviewer brief never is one, whatever its heading"
brief13 c003-spl77-land.md '# Lane brief: LAND SPL-77' 1 "a LAND brief that names no head is none" ''
brief13 c003-spl77-land-train.md '# Lane brief: LAND SPL-77 (hand lander)' 0 "control: a heading that says LAND, naming the head"
brief13 hand-boxa-c003-spl77-land-01234567.md '# Lane brief: bring it to master' 0 "control: a slug that says -land-<sha 8>, another head not on master" "$OTHER"

# --- 15. the name of a lander brief (SPL-9482) -------------------------------------
# 2026-12-24T22:45Z: c002-spl9461-lander-release-line-reviewer.md (a REVIEW brief) skipped SPL-9461's lander
SEC=15
brief13 c002-spl77-lander-x-reviewer.md '# Lane brief: R7 of SPL-77: the lander' 1 "the case of 12-24: a review brief whose word after the key starts with land is none"
brief13 c002-spl77-lander-release-line.md '# Lane brief: LAND SPL-77 release line' 1 "RED CONTROL: -lander- after the key is no lander brief, whatever its heading"
brief13 c002-spl77-landing.md '# Lane brief: LAND SPL-77' 1 "RED CONTROL: -landing after the key is no lander brief"
brief13 c002-spl77-land.md '# Lane brief: LAND SPL-77' 0 "control: <x>-spl<n>-land.md naming the head"
brief13 "c003-spl77-land-${S6:0:8}.md" '# Lane brief: bring it to master' 0 "control: <x>-spl<n>-land-<sha 8>.md"
brief13 "hand-boxa-c003-spl77-land-${S6:0:8}.md" '# Lane brief: bring it to master' 0 "control: hand-<box>-<x>-spl<n>-land-<sha 8>.md"
SEC=13

# --- 14. the branch the brief names proves who pushes (SPL-9654) -------------------
# do_spl_push_master unsets AGENT_ID, so the hook's dga_who reads the seat id from the local branch name
reset
run "$S6" review/c-222-dry
BF="$T/s/dispatch/briefs/c003-spl77-land-${S6:0:8}.md"
LB=$(sed -nE '/^2\. /s/^2\. Make [^`]*`([^`]*)`.*/\1/p' "$BF"); LB="${LB//<your-id>/c-149}"
WHO=$("${G[@]}" -C "$T/repo" checkout -q -B "${LB:-none}" "$S6" && env -u AGENT_ID -u SPOOL_AGENT_ID USER=boxuser bash -c 'source "$1" && dga_who "$2"' _ \
  "$PROJ_ROOT/src/bash/features/spawn-agents/lib/dev-guide-ack.inc.sh" "$T/repo")
"${G[@]}" -C "$T/repo" checkout -q master
[[ -n "$LB" && "$WHO" == c-149 ]] && pass "14. the local branch of step 2 ($LB) is read by dga_who as c-149" ||
  fail "14. branch=[$LB] dga_who=[$WHO], want c-149"
grep -E '^3\. ' "$BF" | grep -F 'PUSH_BRANCH=review/<your-id>-spl77-land' >/dev/null &&
  pass "14. step 3 pushes the head for comparison to review/<your-id>-spl77-land" || fail "14. step 3: $(grep -E '^3\. ' "$BF")"

# --- 16. a dead lander holds nothing back (SPL-10046) ------------------------------
# dfe38a78a885 (SPL-9355): its lander ended without landing it, its row stopped 21 later landings of the issue
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ) OLD=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ) PAST=$(date -u -d '9 days ago' +%Y-%m-%dT%H:%M:%SZ)
SL=c003-spl77-land-${S2:0:8} AK=10000000-0000-4000-8000-000000000001
ask() { jq -nc --arg s "$1" --arg r "${2:-}" --arg u "${3:-$OLD}" --arg p "claude:${4:-$SL}" --arg a "${5:-$AK}" '{ask_id: $a, state: $s, reason: $r, updated_at: $u, placement: $p}'; }
lane() { jq -nc --arg s "$1" --arg b "${2:-c-706-$SL}" --arg k "${3:-SPL-77}" '{agent_id: "c-706", agent_box: "sat", state: $s, branch: $b, issue_key: $k}'; }
# the rows are of the GO'd change's own task (round 2 of one change), the 6th arg another (SPL-10392)
lrow() { echo "LANDER ${1:-$OLD} m ${6:-dispatch-x} c-222 ${2:-$S2} SPL-77 ${3:-feed} ${4:-$SL} ${5:-$AK}" >>"$T/s/dispatch/automation.log"; }
# c16 <asks|-> <lanes|-> <queued 0|1> <why, when 0> <case>: the GO of S6 beside what reset + lrow left; `-` = unread
c16() {
  local n0 q w; n0=$(rows)
  [[ "$1" == - ]] || jq -sc . <<<"$1" >"$T/s/asks.json"
  [[ "$2" == - ]] || jq -sc '{lanes: .}' <<<"$2" >"$T/s/lanes.json"
  run "$S6" review/c-222-dry
  q=$(( $(rows) - n0 )) w=$(sed -n "s/.*action=lander-skip sha=$S6 why=//p" "$T/s/dispatch/automation.log")
  [[ "$q" == "$3" && "$(enq)" == "$3" && "$w" == "$4" ]] && pass "${SEC:-16}. $5 -> $3" ||
    fail "${SEC:-16}. $5: queued=$q enq=$(enq) why=[$w], want $3 [$4]; out=$(cat "$T/out")"
}
SEC=16 LIVE="live-lander-row:${S2:0:12}" UNREAD="lander-state-unread:${S2:0:12}" PL="placed: c-706@sat"
reset; lrow; c16 "$(ask declined)" "" 1 "" "RED CONTROL: the old lander's ask was declined"
reset; lrow; c16 "$(ask 'done' "$PL")" "$(lane 'done')" 1 "" "RED CONTROL: the old lander was placed and its lane ended"
reset; lrow; c16 "$(ask 'done' "$PL")" "$(lane live c-706-c002-spl90-x SPL-90)" 1 "" "its id serves another issue now"
reset; lrow "$PAST"; c16 "" "" 1 "" "a row older than the week the hub keeps closed asks"
for st in open queued acked paused needs_owner; do reset; lrow; c16 "$(ask $st)" "" 0 "$LIVE" "control: its ask is $st"; done
reset; lrow; c16 "$(ask 'done' "$PL")" "$(lane live)" 0 "$LIVE" "control: its lane is live"
reset; lrow; c16 "$(ask 'done' "$PL")" "$(lane live c-706-spl77-land)" 0 "$LIVE" "control: its lane is live on the branch step 2 names"
reset; lrow; c16 "$(ask declined)" "$(lane live c-900-hand-boxa-"$SL")" 0 "$LIVE" "control: declined, then started by hand: its lane is live"
reset; lrow; c16 "$(ask 'done' "$PL" "$NOW")" "" 0 "$UNREAD" "placed just now, its lane not in the map yet"
reset; lrow; c16 "" "" 0 "$UNREAD" "an ask nobody knows"
reset; lrow; c16 - "$(lane 'done')" 0 "$UNREAD" "the hub does not answer"
reset; lrow; c16 "$(ask declined)" - 0 "$UNREAD" "the lane map does not answer"
reset; lrow "$OLD" "${S2/%????/0000}" beef c003-spl77-land-dead0000 a2; lrow
c16 "$(ask declined '' "$OLD" c003-spl77-land-dead0000 a2; ask queued)" "" 0 "$LIVE" "two old rows, one dead and one live"
reset; lrow; printf '# Lane brief: LAND SPL-77\n\nhead %s\n' "$S2" >"$T/s/dispatch/briefs/$SL.md"
c16 "$(ask declined)" "" 1 "" "RED CONTROL: the dead lander's brief does not stop it either"
hand16() { reset; printf '# Lane brief: LAND SPL-77\n\nhead %s\n' "$S2" >"$T/s/dispatch/briefs/hand-boxa-$SL.md"; }
hand16; c16 "$(ask queued)" "" 0 "lander-brief:hand-boxa-$SL.md:task-unread" "control: a hand-written lander brief (no Task: line) whose ask waits"
hand16; c16 "" "$(lane 'done')" 1 "" "a hand-placed lander (no ask) whose lane ended"
hand16; c16 "" "" 0 "lander-state-unread:hand-boxa-$SL.md:task-unread" "a hand-written lander brief nobody queued yet"

# --- 18. a lander holds back only the same change (SPL-10392) ----------------------
# 2027-01-02T00:05:24Z: 7f1a13dbcf (SPL-10288) got no lander while 7e09ffb4fe landed: other files, other review task
SEC=18 ST=$(branch_of c-444-take f.txt "feat(orc, SPL-77): f, taken over"); "${G[@]}" -C "$T/repo" checkout -q master
P6=$("${G[@]}" -C "$T/repo" diff "$("${G[@]}" -C "$T/repo" merge-base origin/master "$S6")" "$S6" | git patch-id --stable | awk '{print $1}')
reset; lrow "$OLD" "$S2" feed "$SL" "$AK" dispatch-y; c16 "$(ask queued)" "" 1 "" "RED CONTROL: another change of the issue (another task, other files), its lander live"
reset; lrow; c16 "$(ask queued)" "" 0 "$LIVE" "control: the same change in round 2 (same task)"
reset; lrow "$OLD" "$S2" feed "$SL" "$AK" -; c16 "$(ask queued)" "" 0 "$LIVE:task-unread" "control: a row whose task cannot be read"
reset; lrow "$OLD" "$ST" feed "c003-spl77-land-${ST:0:8}" "$AK" dispatch-y
c16 "$(ask queued '' "$OLD" "c003-spl77-land-${ST:0:8}")" "" 0 "live-lander-row:${ST:0:12}:same-files" "control: a takeover under a new task (same files, new patch)"
reset; lrow "$OLD" "$S2" feed "$SL" "$AK" dispatch-y; printf -- '- Branch `review/c-222-dry`, head `%s`\n' "$S2" >"$T/s/dispatch/briefs/$SL.md"
c16 "$(ask queued)" "" 0 "$LIVE:same-branch" "control: another task on the same branch"
reset; lrow "$OLD" "$OTHER" feed "$SL" "$AK" dispatch-y; c16 "$(ask queued)" "" 0 "live-lander-row:${OTHER:0:12}:files-unread" "control: another task, its sha no commit here"
reset; lrow "$OLD" "$S2" feed "$SL" "$AK" dispatch-y; c16 "$(ask queued)" - 1 "" "another change: its state is not read, an unread lane map holds nothing"
brief18() { reset; printf '# Lane brief: LAND SPL-77\n\nTask: %s-land\n- Branch `review/c-222-feat-r2`, head `%s`: 1 commit(s). Patch-id (stable) %s.\n' "$1" "$S2" "${2:-feed}" >"$T/s/dispatch/briefs/$SL.md"; }
brief18 dispatch-y; c16 "$(ask queued)" "" 1 "" "RED CONTROL: a lander brief of another task, other files, its ask waiting"
brief18 dispatch-x; c16 "$(ask queued)" "" 0 "lander-brief:$SL.md" "control: a lander brief of the same task"
brief18 dispatch-y "$P6"; c16 "$(ask queued)" "" 0 "lander-brief:$SL.md:same-patch-id" "control: a lander brief of another task with the same patch-id"
SEC=16

# --- 17. a lander the hub parked (SPL-9351) ----------------------------------------
reset
WHY="its discussion b3bde931-773e-4a19-ad66-6b8a1306e7e7 is archived: parked until it is unarchived"
run "$S6" review/c-222-dry PARKED="$WHY"; rc=$?
if (( rc == 0 )) && [[ $(count "$T/s/sent.log" "LANDER PARKED, not queued, for SPL-77 ${S6:0:12} .*$WHY") == 1 ]] &&
  grep -q "unarchive discussion b3bde931-773e-4a19-ad66-6b8a1306e7e7, .* queue the lander by hand as a new ask on a live discussion" "$T/s/sent.log" &&
  ! grep -qE 'LANDER queued|Nothing to hand-queue' "$T/s/sent.log" && ! grep -q "^OK msg" "$T/out" && grep -q "^WARN msg .* PARKED for SPL-77" "$T/out"; then
  pass "17. a parked lander: the holder is told PARKED, why and what to do, never queued"
else fail "17. parked: rc=$rc sent=$(cat "$T/s/sent.log") out=$(cat "$T/out")"; fi
run "$S6" review/c-222-dry
if [[ $(rows) == 1 && $(enq) == 1 ]] && grep -q "action=lander-skip sha=$S6 why=lander-row-sha" "$T/s/dispatch/automation.log"; then
  pass "17. COUNT: a parked lander has its LANDER row: a rerun of the sha -> 0 new"
else fail "17. rerun rows=$(rows) enq=$(enq) out=$(cat "$T/out")"; fi
reset
run "$S6" review/c-222-dry SPAWN_ENQUEUE_PARKED=stale
[[ $(count "$T/s/sent.log" 'LANDER queued for SPL-77') == 1 && $(count "$T/s/sent.log" PARKED) == 0 ]] &&
  pass "17. control: a queued lander is told as queued, a stale SPAWN_ENQUEUE_PARKED is not read" || fail "17. control: $(cat "$T/s/sent.log")"

# --- 19. one read of master for one check (SPL-10397) --------------------------------
mkdir -p "$T/bin" "$T/tmp"
printf '#!/usr/bin/env bash\n[[ " $* " != *" log -p "* ]] || echo "$*" >>"$GIT_LOG"\nexec %q "$@"\n' "$(command -v git)" >"$T/bin/git"
printf '#!/usr/bin/env bash\n[[ "$MK" != none ]] || exit 1\n[[ "$MK" != nodir ]] || { echo "$TMPDIR/no/x"; exit; }\n[[ "$MK" != sealed ]] || { echo /dev/fd/9; exit; }\nf=$(%q "$@") && echo "${MK_TEXT:-}" >"$f" && echo "$f"\n' "$(command -v mktemp)" >"$T/bin/mktemp"
chmod +x "$T/bin/git" "$T/bin/mktemp"
# landed19 <n>: n earlier landings of the issue, each a row and a brief, S1's change (on master) under n other shas
landed19() {
  local i s; reset; : >"$T/git.log"; echo '[]' >"$T/s/asks.json"; echo '{"lanes": []}' >"$T/s/lanes.json"
  for ((i = 1; i <= $1; i++)); do
    s=$("${G[@]}" -C "$T/repo" commit-tree "$S1^{tree}" -p "$S1^" -m "round $i") && lrow "$OLD" "$s" feed "c003-spl77-land-${s:0:8}"
    printf '# Lane brief: LAND SPL-77\n\nhead %s\n' "$s" >"$T/s/dispatch/briefs/c003-spl77-land-${s:0:8}.md"
  done
}
# c19 <master reads> <shas asked> <new rows> <why> <case> [VAR=value]...
c19() {
  local m a n0 q w c="$5" want="$1 $2 $3 [$4] 0"; shift 5; n0=$(rows)
  run "${SHA19:-$S6}" review/c-222-dry PATH="$T/bin:$PATH" TMPDIR="$T/tmp" GIT_LOG="$T/git.log" MK=ok "$@"
  m=$(count "$T/git.log" origin/master) a=$(count "$T/git.log" first-parent) q=$(( $(rows) - n0 )) w=$(sed -n 's/.*action=lander-skip .* why=//p' "$T/s/dispatch/automation.log")
  [[ "$m $a $q [$w] $(find "$T/tmp" -type f | wc -l)" == "$want" ]] && pass "19. $c" || fail "19. $c: got $m $a $q [$w] $(find "$T/tmp" -type f | wc -l), want $want; out=$(cat "$T/out")"
}
landed19 0; c19 1 1 1 "" "COUNT: no earlier landing -> 1 read of master, queued"
landed19 1; c19 1 2 1 "" "COUNT: 1 earlier landing -> 1 read of master, queued"
landed19 50; c19 1 51 1 "" "COUNT: 50 earlier landings, a row and a brief each -> 1 read of master, each sha asked once, queued"
landed19 1; lrow; ask queued | jq -s . >"$T/s/asks.json"; c19 1 3 0 "$LIVE" "control: one landed, one waiting -> held back, the cache file gone"
landed19 1; c19 2 2 1 "" "no cache file (mktemp fails) -> queued as before" MK=none
SHA19="$S1"; landed19 0; c19 2 2 0 on-master "control: a cache that cannot be written never hides a landed sha" MK=nodir
landed19 0; c19 1 1 0 on-master "a broken cache file is read as absent" MK_TEXT='{'
# sealed: runs the check with fd 9 a sealed memory file of this text: read by all, written by nobody, root included (mode 444 does not stop root)
sealed='import fcntl, os, sys; f = os.memfd_create("c", os.MFD_ALLOW_SEALING); os.write(f, sys.argv[1].encode()); fcntl.fcntl(f, 1033, 14); os.dup2(f, 9); os.execvp(sys.argv[2], sys.argv[2:])'
for x in '{}' '[]'; do
  landed19 0; c19 2 2 0 on-master "a cache of $x that cannot be written holds no master: a landed sha is still found" MK=sealed python3 -c "$sealed" "$x"
done
SHA19=$(branch_of c-555-late g.txt "feat(orc, SPL-77): g"); "${G[@]}" -C "$T/repo" checkout -q master
landed19 0; c19 1 1 0 "" "a dry run before the landing: not on master" DRY=1
"${G[@]}" -C "$T/repo" checkout -q -B late19 origin/master && "${G[@]}" -C "$T/repo" commit -q --allow-empty -m other && "${G[@]}" -C "$T/repo" cherry-pick "$SHA19" >/dev/null &&
  "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/master
c19 2 2 0 on-master "the next check, landed and fetched in between, reads master anew"

echo "spl-review-go-lander: ${fails} failure(s)"
[ "$fails" -eq 0 ]
