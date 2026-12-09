#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_push_master (SPL-1578) on a temp bare origin, the pre-push
# hook stubbed by a script whose mode a file selects.
#   1. a clean push -> PUSHED <sha>, landed_rc=0, tries=1
#   2. start returns within 10 s while the hook holds (until the test
#      releases it, 20 s cap); status says RUNNING (exit 3) meanwhile, then
#      PUSHED
#   3. a race: origin moves while the hook runs -> rebase + retry -> PUSHED,
#      both commits on origin; control: the same race with PUSH_RETRIES=1
#      -> GAVE-UP (the retry is what lands it)
#   4. a red hook -> REFUSED with the hook's tail, origin unchanged
#   5. SPL_PREPUSH_OVERRIDE=1 in the caller's env never reaches the hook
#   6. refusals at start: a dirty tracked tree; a wrong committer identity is
#      refused by the worker before any push
#   7. AGENT_ID in the caller's env never reaches the hook (SPL-1583): a hook
#      that fails when it is set -> PUSHED; control: the same hook fails when
#      AGENT_ID is exported to it
#   8. the R7 review-line gate (round 10 row 10, round 11 row 04): a
#      `refactor(r99-01-x)` commit whose review line is missing, has a 39-char
#      sha, a 40-char sha that does not resolve, or no `| log:` -> REFUSED round
#      row <sha> review line: <reason>, not on origin; the full line, its sha
#      only on origin's review/r99-01 (fetched) -> PUSHED; a `chore(r99-01-x)`
#      and a `docs(...)` commit with no line -> PUSHED. The gate agrees with
#      the retro checker (SPL-4066): a `ran:` that names its tests only as a
#      brace token `check-pre-push-{a,b}.tst.sh` plus a `$t` loop (c-585's
#      r36-02 line) -> REFUSED `checker: ran: names no test ...`, and
#      do_spl_review_line_check REVIEW_LINE_SYNTAX=1 refuses it too (exit 1)
#      while it passes the line the gate lands (exit 0)
#   9. the lane closes while its push runs (m-595, SPL-2264): the hook moves
#      the state dir away as agent-id-retire does, then is red -> the moved dir
#      reads REFUSED, not RUNNING; the same with a green hook -> PUSHED there.
#      The hook waits 2 s before its mv, so the poll runs first: a status read
#      mkdir -p's its state dir, and a poll of the target before the mv nested
#      the moved dir inside it (TIMEOUT, CI run 39896056302)
#  10. AGENT_ID names a lane, the tree is not its worktree (m-181, SPL-2312):
#      the main checkout, another lane's worktree, PUSH_WORKTREE at the main
#      checkout, and an id with no worktree at all -> exit 1, a FATAL naming
#      both paths and `cd <worktree>/csi-spl-orc`, no status file; control:
#      the same start from the lane's own worktree is not refused (case 7)
#  11. the lane's own worktree, 0 commits ahead of origin -> NOTHING-TO-PUSH
#      <sha>, status exit 5, never PUSHED / landed_rc
#  12. HEAD moves after the sha is logged (c-462, SPL-2574): a `git` wrapper
#      switches the tree to origin's head right before the push -> the logged
#      sha itself is pushed: PUSHED <sha>, on origin, the log says `HEAD moved
#      during the push`; a push that exits 0 but lands nothing -> GAVE-UP
#      naming the sha, never PUSHED
#  13. origin's URL carries embedded credentials (2026-10-26: an empty token
#      in `https://x-access-token:@github.com/...` broke every push of a box):
#      `https://x-access-token:@...`, `https://user:tok@...`, a bare-user
#      `https://user@...` and the same in pushurl -> start exits 1, names the
#      repo, says `origin URL carries embedded credentials`, never prints the
#      userinfo, prints `git -C <repo> remote set-url origin <url without
#      userinfo>` (`--push` for a pushurl), no status file, nothing pushed,
#      the URL not rewritten;
#      control: `git@github.com:x/y.git` and `ssh://git@github.com/x/y.git`
#      push. url.<temp origin>.insteadOf maps each URL onto the temp origin:
#      no network, and without the guard the creds URL lands (the red)
#  14. PUSH_BRANCH names a branch that is not on origin yet (the first push of
#      a review/ ref, c-954 msg 3d6597dd, SPL-4317): origin master moved first
#      -> the worker fetches master, rebases onto origin/master and pushes the
#      new ref with no force: PUSHED <sha>, tries=1, the sha on the new ref with
#      origin master below it, master itself unchanged; the red before the fix
#      was `GAVE-UP the fetch of origin/<branch> failed`. Then a second commit
#      to the same, now existing, branch -> PUSHED on today's path
#  15. the new-branch check asks for the exact ref (SPL-4378, R7 c-662 W1-W3):
#      origin holds only `other/<branch>` -> <branch> still counts as new:
#      PUSHED on a created ref, master unchanged (the red: `ls-remote --heads
#      origin <branch>` matched the suffix, GAVE-UP); an unreachable origin
#      (ls-remote rc 128, not 2) -> no switch to master, `GAVE-UP the fetch of
#      origin/<branch> failed` (not origin/master); a new branch whose
#      fetch of master fails (a stub PUSH_FETCH_SCRIPT) -> the GAVE-UP names
#      origin/master, the ref actually fetched (the red named origin/<branch>)
#  16. the worker's stderr reaches <state>/log (SPL-4437): a fetch stub's line
#      on fd 2 is in the log, and case 14's first push logs `<branch> is not on
#      origin yet`, so its second push's `! grep` checks something; the red:
#      the fd-closing loop's `2>/dev/null` left the worker's fd 2 on /dev/null
#  17. no PUSH_* knob in the caller's env (BRANCH, REMOTE, RETRIES, GIT_EMAIL;
#      run adds WORKTREE, STATE_DIR) reaches the hook (SPL-4437): a hook that
#      fails when one is set -> PUSHED
#      on review/c-999-s17; the red: a review/ push sent the orc tests the hook
#      runs to review/<x> on their temp origins (12 FAILs)
#  18. the R7 review-line check skips a review/ target only (SPL-4570, c-090
#      msg c51c7243): a round row with no review line, PUSH_BRANCH=review/<x>
#      -> PUSHED on that ref, master unchanged (the red: `REFUSED round row
#      <sha> review line: none ...`, so round authors pushed review/ by hand);
#      the same commit to master and to a non-review branch -> still REFUSED
#      with the same reason, neither ref moved
#  19. git dies after the hook and no output shows a refusal (c-723 msg
#      e2cd80e9, c-727, SPL-5114), a `git` wrapper exits 41: after the gate's
#      PASS line, either wording -> GAVE-UP naming rc 41 and `the hook passed`;
#      with no hook line at all -> `the hook's verdict is not in the output`.
#      One push each, nothing on origin, never `said no` (the red: every one
#      read REFUSED ... the hook or a rule said no). Controls: a
#      `pre-push: REFUSED` line, and a `[remote rejected]` after the gate's
#      PASS -> still REFUSED ... said no
#      The last verdict line wins, a failing test's text can hold either (c-404
#      W1): PASS text, then the gate's REFUSED -> REFUSED; REFUSED text, then
#      the gate's PASS -> GAVE-UP, `the hook passed`; a quoted `[rejected]`
#      that is not git's own status line -> GAVE-UP
#  20. a reviewer on a box the sweep bans (SPL-5634, c-228's g-247 line in
#      95eba2875). Red control: that line verbatim (box shorthand, OS user and
#      /home/<user>/ path assembled at run time, so this file carries none)
#      fails do_check_commit_msg_hygiene (csi-spl-iac). The same review in the
#      box-free form (`review: g-247 grok ...| log: g-247:~/...`, its sha
#      the temp repo's review/r99-01 head) passes that sweep and the R7 gate:
#      PUSHED; the old `<id>@<box>` form stays accepted (case 8)
#  21. a panel seat's brief allows its review branch only (SPL-6157, b32-01
#      rc01; m-551 b86bcc246, m-642 56d672462..685cef6c8 landed seat heads on
#      master): c-999's <SPOOL_ROOT>/c-999/lifetime/brief.md says "to the
#      branch `review/<x>` only", PUSH_BRANCH unset and =master -> start exits
#      1, `FATAL PUSH: c-999's brief allows review/<x> only: PUSH_BRANCH=...`,
#      no status file, master unmoved, the sha not on origin (the red: PUSHED
#      on master). Controls: the same brief with PUSH_BRANCH=review/<x> ->
#      PUSHED on that ref, master unmoved; a planner brief ("never master
#      before the GO") and a row lane brief ("never master ... You LAND only
#      after the R7 PASS") with PUSH_BRANCH unset -> PUSHED on master
#  22. the fast path (SPL-7579): a gate that PASSED lost the push to a master
#      move; a stub hook plays the gate (a PRE_PUSH_PLAN line, then its PASS)
#      and moves master once, recording the carry it reads through the tree's
#      own _spl_push_master_carry. (i) master moved on paths disjoint from the
#      lane's -> the next push carries the gated parts: PUSHED, tries=2,
#      fast_tries=1, the log says `fast path: YES`; (ii) master moved on the
#      lane's own file (clean rebase) -> no carry, the full re-gate:
#      fast_tries=0, `overlap on shared.txt`; (iii) the gate's last verdict
#      was REFUSED -> no anchor, no carry; PUSH_FAST_RETRIES=0 -> no carry;
#      (iv) the guards hold: a wrong identity on the retried tree -> REFUSED
#      WRONG-IDENTITY, no second push; a carry file on an unmarked push (no
#      worker lock) reads empty. Red before the fix: no fast_tries line, every
#      carry empty. (v) W1 g-022's probe B: a forged mark (token + held lock)
#      with a planted carry file reads no carry and no run id; the push's env
#      carry is read; (i) also checks one run id on both pushes. (vi) N3: 4
#      moves in a row -> 1 full + 3 fast tries, then the 5th re-gates in full
#  23. _spl_push_master_fast_ok after a clean rebase (W2, W3): CONTROL a
#      product-only master move -> YES; the lane's path with other bytes ->
#      NO (patch-ids); master changed a workflow, cnf, an orc test, a lint
#      config or a manifest -> NO (what the gate reads)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# A lane running this suite exports its own AGENT_ID: cases 1-9 run with none.
# Nor a caller's PUSH_* knobs: each case names the ones it wants (case 17).
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT

B="$T/origin.git" L="$T/lane" O="$T/other" S="$T/state"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
printf 'base\n' >"$L/base.txt"
git -C "$L" add base.txt && git -C "$L" "${G[@]}" commit -qm base && git -C "$L" push -q origin HEAD:master
git -C "$L" switch -q -c lane-branch
git "${G[@]}" clone -q "$B" "$O"
# Their own identity: a runner has no global one, and the hook's pull --rebase
# in the other clone needs a committer (CI red e3145e1d3, run 38330391482).
for r in "$L" "$O"; do git -C "$r" config user.name lane; git -C "$r" config user.email "$EM"; done
mkdir -p "$T/hooks"
# The stub hook: $T/hook.mode = ok | sleep | race | red | race-always.
cat >"$T/hooks/pre-push" <<EOF
#!/bin/bash
echo "override=\${SPL_PREPUSH_OVERRIDE:-unset}" >>"$T/hook.calls"
echo "agent=\${AGENT_ID:-unset}" >>"$T/hook.calls"
mode="\$(cat "$T/hook.mode" 2>/dev/null || echo ok)"
case "\$mode" in
  sleep) for _ in \$(seq 1 200); do [ -e "$T/hook.release" ] && break; sleep 0.1; done ;;
  race|race-always)
    [ "\$mode" = race ] && echo ok >"$T/hook.mode"
    n=\$(date +%s%N)
    echo "\$n" >"$O/o-\$n.txt"
    git -C "$O" add "o-\$n.txt" && git -C "$O" ${G[*]} commit -qm "other \$n" && git -C "$O" pull -q --rebase origin master 2>/dev/null
    git -C "$O" push -q origin HEAD:master || { echo "STUB: the other push failed"; exit 1; } ;;
  red) echo "deploy-gate FAILED: lint-shellcheck GATE-RED-MARKER"; echo "pre-push: REFUSED -- the deploy-gate failed above."; exit 1 ;;
  retire-red|retire-ok)
    sleep 2; mv "$S" "\$(cat "$T/retire.to")"
    [ "\$mode" = retire-red ] && { echo "deploy-gate FAILED: RETIRE-RED-MARKER"; echo "pre-push: REFUSED -- the deploy-gate failed above."; exit 1; } ;;
  agent-red) [ -n "\${AGENT_ID:-}" ] && { echo "STUB: AGENT_ID=\$AGENT_ID reached the hook"; exit 1; } ;;
  knob-red) env | grep -E '^PUSH_(REMOTE|BRANCH|RETRIES|CMD|WORKTREE|STATE_DIR|GIT_NAME|GIT_EMAIL|FETCH_SCRIPT)=' && { echo "STUB: a PUSH_* knob reached the hook"; exit 1; } ;;
esac
exit 0
EOF
chmod +x "$T/hooks/pre-push"
git -C "$L" config core.hooksPath "$T/hooks"

commit() { printf '%s\n' "$1" >"$L/$1.txt"; git -C "$L" add "$1.txt" && git -C "$L" "${G[@]}" commit -qm "$1"; }
# SPOOL_ROOT: the checker's registry lookup (case 8) reads a temp one, never the box's.
run() { SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$S" FETCH_FRESH_MAX_AGE=0 SPOOL_ROOT="$T/spool" "$@" 2>&1; }
# verdict - polls status (each call short) until it is not RUNNING; prints it.
verdict() {
  local out rc
  for _ in $(seq 1 60); do
    out="$(run PUSH_CMD=status)"; rc=$?
    [ "$rc" -ne 3 ] && { printf '%s\n' "$out"; return "$rc"; }
    sleep 0.5
  done
  printf 'TIMEOUT\n%s\n' "$out"; return 9
}
on_origin() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }

# 1
echo ok >"$T/hook.mode"; commit one
out="$(run)"; rc=$?
v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$rc" -eq 0 ] && [ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && grep -qx 'landed_rc=0' <<<"$v" && grep -qx 'tries=1' <<<"$v" && on_origin "$sha" \
  && pass "1. a clean push -> PUSHED <sha>, landed_rc=0, tries=1" || fail "1. clean push (rc $rc/$vrc: $out | $v)"

# 2
# The hook holds until $T/hook.release (20 s cap), written only after start
# returned: a start that waits for the hook takes >= 20 s, a loaded box's
# start (4 s seen at load 38, c-567 v14) stays far under the 10 s budget, and
# the suite never waits the cap out.
echo sleep >"$T/hook.mode"; rm -f "$T/hook.release"; commit two
t0=$(date +%s); out="$(run)"; rc=$?; dt=$(( $(date +%s) - t0 ))
mid="$(run PUSH_CMD=status)"; mrc=$?
[ "$rc" -eq 0 ] && [ "$dt" -le 10 ] && pass "2. start returned in ${dt} s (budget 10) while the hook holds up to 20 s" || fail "2. start took ${dt} s, budget 10 (rc $rc: $out)"
[ "$mrc" -eq 3 ] && grep -qx RUNNING <<<"$mid" && pass "2. status meanwhile: RUNNING, exit 3" || fail "2. mid status (rc $mrc: $mid)"
out="$(run)"; rc=$?
[ "$rc" -eq 3 ] && grep -q 'already running' <<<"$out" && pass "2. a second start while one runs -> exit 3, no second worker" || fail "2. second start (rc $rc: $out)"
touch "$T/hook.release"
v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $(git -C "$L" rev-parse HEAD)" <<<"$v" && pass "2. then PUSHED" || fail "2. verdict (rc $vrc: $v)"

# 3 control first: a race on every try with one try allowed -> GAVE-UP
echo race-always >"$T/hook.mode"; commit three-c
run PUSH_RETRIES=1 >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q '^GAVE-UP .*moved during each of 1 pushes' <<<"$v" && ! on_origin "$(git -C "$L" rev-parse HEAD)" \
  && pass "3. control: the race with PUSH_RETRIES=1 -> GAVE-UP, not on origin" || fail "3. control (rc $vrc: $v)"
echo race >"$T/hook.mode"; commit three
run >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && grep -qx 'tries=2' <<<"$v" && on_origin "$sha" \
  && [ "$(git --git-dir="$B" log --format=%s master | grep -c '^other ')" -ge 2 ] \
  && pass "3. a race: origin moved during the hook -> rebase + retry -> PUSHED on try 2, the other commits kept" \
  || fail "3. race (rc $vrc: $v | log: $(tail -n 8 "$S/log"))"

# 4
echo red >"$T/hook.mode"; commit four; before="$(git --git-dir="$B" rev-parse master)"
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q '^REFUSED push of ' <<<"$v" && grep -q 'GATE-RED-MARKER' <<<"$v" && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] \
  && pass "4. a red hook -> REFUSED with the hook's tail, origin unchanged" || fail "4. red hook (rc $vrc: $v)"

# 5
echo ok >"$T/hook.mode"; : >"$T/hook.calls"
run SPL_PREPUSH_OVERRIDE=1 >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx 'override=unset' "$T/hook.calls" && ! grep -q 'override=1' "$T/hook.calls" \
  && pass "5. SPL_PREPUSH_OVERRIDE=1 in the caller's env never reaches the hook" || fail "5. override ($(cat "$T/hook.calls") | $v)"

# 6
printf 'dirty\n' >>"$L/base.txt"
out="$(run)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'uncommitted tracked changes' <<<"$out" && pass "6. a dirty tracked tree is refused at start" || fail "6. dirty (rc $rc: $out)"
git -C "$L" checkout -q -- base.txt
commit six; git -C "$L" -c user.name=x -c user.email=wrong@example.com commit -q --amend --no-edit --reset-author
run PUSH_GIT_EMAIL=$EM >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q '^REFUSED WRONG-IDENTITY-DO-NOT-PUSH' <<<"$v" && ! on_origin "$(git -C "$L" rev-parse HEAD)" \
  && pass "6. a wrong identity -> REFUSED before any push" || fail "6. identity (rc $vrc: $v)"

# 7 control first: the stub is red when AGENT_ID reaches it. A lane id pushes
# from its own worktree (case 10): c-999's is a linked worktree named c-999.
git -C "$L" -c user.name=lane -c "user.email=$EM" commit -q --amend --no-edit --reset-author
W7="$T/lane-wt/c-999"
git -C "$L" worktree add -q -b c-999-t7 "$W7" HEAD 2>/dev/null
echo agent-red >"$T/hook.mode"; : >"$T/hook.calls"
out="$(AGENT_ID=c-999 "$T/hooks/pre-push" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'AGENT_ID=c-999 reached' <<<"$out" \
  && pass "7. control: the agent-red stub fails when AGENT_ID reaches it" || fail "7. control (rc $rc: $out)"
: >"$T/hook.calls"
run AGENT_ID=c-999 PUSH_WORKTREE="$W7" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $(git -C "$W7" rev-parse HEAD)" <<<"$v" && grep -qx 'agent=unset' "$T/hook.calls" \
  && pass "7. AGENT_ID=c-999 in the caller's env never reaches the hook -> PUSHED" || fail "7. AGENT_ID ($(cat "$T/hook.calls") | $v)"

# 8 red controls first: a round row whose review line is void is refused
echo ok >"$T/hook.mode"
rcommit() { printf '%s\n' "$1" >"$L/$1.txt"; git -C "$L" add "$1.txt" && git -C "$L" "${G[@]}" commit -qm "$2" ${3:+-m "$3"}; }
# The reviewed sha lives only on origin's review/r99-01: the gate must fetch it.
git -C "$O" switch -q -c review-r99 && commit_o() { printf 'r\n' >"$O/rev.txt"; git -C "$O" add rev.txt && git -C "$O" "${G[@]}" commit -qm reviewed; }
commit_o && git -C "$O" push -q origin HEAD:refs/heads/review/r99-01 && RS="$(git -C "$O" rev-parse HEAD)"; git -C "$O" switch -q master
TAIL='ran: bash spl-push-master.tst.sh | read: diff | log: m-999@sat:/x/journal.jsonl'
BRACE="ran: bash check-pre-push-{a,b}.tst.sh; for t in x; do bash \$t; done | read: diff | log: m-999@sat:/x/journal.jsonl"
red8() {
  git -C "$L" "${G[@]}" commit -q --amend -m 'refactor(r99-01-x): a round row' -m "$2"
  run >/dev/null; v="$(verdict)"; vrc=$?
  short="$(git -C "$L" rev-parse --short HEAD)"
  [ "$vrc" -eq 1 ] && grep -qxF "REFUSED round row $short review line: $3" <<<"$v" && ! on_origin "$(git -C "$L" rev-parse HEAD)" \
    && pass "8. red control: $1 -> REFUSED round row $short review line: $3" || fail "8. red control $1 (rc $vrc: $v)"
}
rcommit eight 'refactor(r99-01-x): a round row'
red8 'no PASS line' 'review: m-999 mistral FAIL 0123456 no box, no PASS' "none of the form 'review: <id>[@<box>] <vendor> PASS <sha> ...'"
red8 'a 39-char sha' "review: m-999@sat mistral PASS ${RS:0:39} $TAIL" "sha '${RS:0:39}' is not 40 hex"
red8 'an unresolvable 40-char sha' "review: m-999@sat mistral PASS $(printf 'f%.0s' $(seq 40)) $TAIL" "sha $(printf 'f%.0s' $(seq 40)) does not resolve (fetched review/r99-01)"
red8 'no log:' "review: m-999@sat mistral PASS $RS ran: tests | read: diff" "no '| log: <id>[@<box>]:<path>'"
red8 'a brace-token ran: (c-585, SPL-4066)' "review: m-999@sat mistral PASS $RS $BRACE" \
  'checker: ran: names no test (*.tst.sh, test-*.sh, *.test.mjs, *_test.go, go test, pnpm run)'
# The checker itself, on the same two lines: the gate refuses what it refuses.
chk8() { SNIPPET='do_spl_review_line_check' in_orc REVIEW_LINE="review: m-999@sat mistral PASS $RS $1" REVIEW_LINE_SYNTAX=1 \
  REVIEW_LINE_BOX=other REVIEW_LINE_REPO="$L" SPOOL_ROOT="$T/spool" 2>&1; }
out="$(chk8 "$BRACE")"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^SYNTAX FAIL ran: names no test' <<<"$out" \
  && pass "8. the checker (REVIEW_LINE_SYNTAX=1) refuses the brace-token line too" || fail "8. checker brace (rc $rc: $out)"
out="$(chk8 "$TAIL")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SYNTAX OK' <<<"$out" \
  && pass "8. the checker passes the line the gate lands" || fail "8. checker full line (rc $rc: $out)"
git -C "$L" "${G[@]}" commit -q --amend -m 'refactor(r99-01-x): a round row' -m "review: m-999@sat mistral PASS $RS $TAIL"
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $(git -C "$L" rev-parse HEAD)" <<<"$v" \
  && pass "8. the same row with the full line, its sha fetched from review/r99-01 -> PUSHED" || fail "8. with line (rc $vrc: $v)"
rcommit eight-c 'chore(r99-01-x): not a round row type'
rcommit eight-d 'docs(doc): not a round row'
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $(git -C "$L" rev-parse HEAD)" <<<"$v" \
  && pass "8. a chore(r99-01-x) and a docs(...) commit with no line -> PUSHED" || fail "8. chore/docs (rc $vrc: $v)"

# 9 the state dir moves while the hook runs
retire9() {
  local mode="$1" to="$T/retired-$1/lifetime/push-master"
  mkdir -p "${to%/*}"; echo "$to" >"$T/retire.to"; echo "$mode" >"$T/hook.mode"; mkdir -p "$S"
  commit "nine-$mode"; sha="$(git -C "$L" rev-parse HEAD)"
  run >/dev/null; v="$(verdict_in "$to")"; vrc=$?
}
# verdict_in <dir> - verdict() for the dir the hook moves the state to. It
# reads status only once <dir>/status exists: the status read creates <dir>,
# and the hook's mv would then nest the state dir inside it.
verdict_in() {
  local out="no status file in $1" rc
  for _ in $(seq 1 60); do
    if [ -f "$1/status" ]; then
      out="$(SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$1" PUSH_CMD=status 2>&1)"; rc=$?
      [ "$rc" -ne 3 ] && { printf '%s\n' "$out"; return "$rc"; }
    fi
    sleep 0.5
  done
  printf 'TIMEOUT\n%s\n' "$out"; return 9
}
retire9 retire-red
[ "$vrc" -eq 1 ] && grep -q "^REFUSED push of $sha" <<<"$v" && grep -q 'RETIRE-RED-MARKER' <<<"$v" && [ ! -e "$S" ] \
  && grep -q 'the state dir moved' "$T/retired-retire-red/lifetime/push-master/log" \
  && pass "9. the lane's dir moved away during a red push -> REFUSED written where it is now, not RUNNING" || fail "9. retire red (rc $vrc: $v)"
retire9 retire-ok
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_origin "$sha" && [ ! -e "$T/retired-retire-ok/lifetime/push-master/${S##*/}" ] \
  && pass "9. ...and a green push from a moved dir -> PUSHED written there, not nested" || fail "9. retire ok (rc $vrc: $v)"

# 10 a lane id outside its own worktree is refused at start, nothing written
W10="$T/lane-wt/c-998"
git -C "$L" worktree add -q -b c-998-t10 "$W10" HEAD 2>/dev/null
echo ok >"$T/hook.mode"; before="$(git --git-dir="$B" rev-parse master)"
refuse10() {
  local s10="$T/state10-$1" out rc
  out="$(SNIPPET='do_spl_push_master' in_orc PUSH_STATE_DIR="$s10" FETCH_FRESH_MAX_AGE=0 AGENT_ID="$2" PUSH_WORKTREE="$3" 2>&1)"; rc=$?
  [ "$rc" -eq 1 ] && grep -qF "FATAL PUSH: AGENT_ID=$2 pushes only from its own worktree $4, not from $3. Fix: cd $4/csi-spl-orc" <<<"$out" \
    && [ ! -e "$s10/status" ] && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] \
    && pass "10. $1 -> exit 1, FATAL names $4 and $3, no status file" || fail "10. $1 (rc $rc: $out)"
}
refuse10 'the main checkout' c-999 "$L" "$W7"
refuse10 "another lane's worktree" c-999 "$W10" "$W7"
refuse10 'an id with no worktree' c-997 "$L" "$L-wt/c-997"
out="$(cd "$L" && SNIPPET='do_spl_push_master' in_orc PUSH_STATE_DIR="$T/state10-pwd" AGENT_ID=c-999 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -qF "not from $L." <<<"$out" && pass "10. no PUSH_WORKTREE, cwd the main checkout -> refused" || fail "10. cwd (rc $rc: $out)"

# 11 the lane's own worktree, nothing ahead of origin: never PUSHED
run AGENT_ID=c-999 PUSH_WORKTREE="$W7" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 5 ] && grep -qx "NOTHING-TO-PUSH $(git -C "$W7" rev-parse HEAD)" <<<"$v" && ! grep -qE '^PUSHED|landed_rc' <<<"$v" \
  && pass "11. own worktree, 0 commits ahead -> NOTHING-TO-PUSH, exit 5, not PUSHED" || fail "11. nothing ahead (rc $vrc: $v)"

# 12 HEAD moves between the logged sha and the push: a git wrapper on PATH
# runs before the real git's push (switch: the tree goes to origin's head, as
# a lane rotation did; noop: the push prints up-to-date and pushes nothing).
REAL_GIT="$(command -v git)"; mkdir -p "$T/gitwrap"
cat >"$T/gitwrap/git" <<EOF
#!/bin/bash
if [ "\$1" = push ]; then
  case "\$(cat "$T/git.mode" 2>/dev/null)" in
    switch) "$REAL_GIT" checkout -q -B "moved-\$\$" origin/master ;;
    noop) echo "Everything up-to-date"; exit 0 ;;
    dead-*) echo x >>"$T/git.pushes" ;;&
    dead-green) echo "2026-11-08 INFO pre-push: all parts PASSED -- safe to push" >&2; exit 41 ;;
    dead-cached) echo "2026-11-08 INFO pre-push: PASS -- this exact tree (abc) already passed every part above (key k); nothing re-run" >&2; exit 41 ;;
    dead-silent) exit 41 ;;
    dead-refused) echo "pre-push: REFUSED -- the deploy-gate failed above." >&2; exit 1 ;;
    dead-nested) printf '%s\n' "2026-11-08 INFO pre-push: all parts PASSED -- safe to push" "FATAL pre-push: 1 part(s) FAILED" "pre-push: REFUSED -- the deploy-gate failed above." >&2; exit 1 ;;
    dead-late-pass) printf '%s\n' "pre-push: REFUSED -- quoted by a failing test" "2026-11-08 INFO pre-push: all parts PASSED -- safe to push" >&2; exit 41 ;;
    dead-quoted) printf '%s\n' "a test said: [rejected] x -> master (quoted)" "2026-11-08 INFO pre-push: all parts PASSED -- safe to push" >&2; exit 41 ;;
    dead-remote) echo "2026-11-08 INFO pre-push: all parts PASSED -- safe to push" >&2; echo " ! [remote rejected] x -> master (push declined due to repository rule violations)" >&2; exit 1 ;;
  esac
fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$T/gitwrap/git"
echo ok >"$T/hook.mode"; echo switch >"$T/git.mode"
commit twelve; sha="$(git -C "$L" rev-parse HEAD)"
run PATH="$T/gitwrap:$PATH" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_origin "$sha" && grep -q "HEAD moved during the push: $sha -> " "$S/log" \
  && pass "12. HEAD switched to origin's head before the push -> the logged sha is pushed and on origin, the log says HEAD moved" \
  || fail "12. switch (rc $vrc: $v | on origin: $(on_origin "$sha" && echo yes || echo no) | log: $(tail -n 6 "$S/log"))"
git -C "$L" switch -q lane-branch; echo noop >"$T/git.mode"
commit twelve-b; sha="$(git -C "$L" rev-parse HEAD)"
run PATH="$T/gitwrap:$PATH" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q "^GAVE-UP .*$sha is not on origin/master" <<<"$v" && ! on_origin "$sha" \
  && pass "12. a push that exits 0 but lands nothing -> GAVE-UP naming the sha, not PUSHED" || fail "12. noop (rc $vrc: $v)"

# 13 an origin URL with embedded credentials is refused at start, never rewritten
git -C "$L" switch -q lane-branch 2>/dev/null; rm -f "$T/git.mode"; echo ok >"$T/hook.mode"
creds13() {
  local url="$1" clean="$2" secret="$3" key="${4:-url}" s13="$T/state13-$RANDOM" out rc before c
  git -C "$L" config "url.$B.insteadOf" "$url"
  git -C "$L" config "remote.origin.$key" "$url"
  commit "thirteen-$RANDOM"; c="$(git -C "$L" rev-parse HEAD)"; before="$(git --git-dir="$B" rev-parse master)"
  out="$(SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$s13" FETCH_FRESH_MAX_AGE=0 GIT_TERMINAL_PROMPT=0 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then S="$s13" verdict >/dev/null; fi
  [ "$rc" -eq 1 ] && grep -qF "FATAL PUSH: $L: origin URL carries embedded credentials" <<<"$out" \
    && grep -qxF "  git -C $L remote set-url $([ "$key" = pushurl ] && echo "--push ")origin $clean" <<<"$out" && ! grep -qF -- "$secret" <<<"$out" \
    && [ ! -e "$s13/status" ] && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] && ! on_origin "$c" \
    && [ "$(git -C "$L" config --get "remote.origin.$key")" = "$url" ] \
    && pass "13. origin $key $5 -> exit 1, names the repo and the set-url fix, token masked, nothing pushed, URL kept" \
    || fail "13. $key $5 (rc $rc: $out | on origin: $(on_origin "$c" && echo yes || echo no))"
  git -C "$L" config --unset "url.$B.insteadOf"
  if [ "$key" = url ]; then git -C "$L" remote set-url origin "$B"; else git -C "$L" config --unset remote.origin.pushurl; fi
  git -C "$L" reset -q --hard "$(git --git-dir="$B" rev-parse master)"
}
creds13 'https://x-access-token:@github.com/x/y.git' 'https://github.com/x/y.git' 'x-access-token' url 'https://x-access-token:@... (empty token)'
creds13 'https://user:tok-SECRET13@github.com/x/y.git' 'https://github.com/x/y.git' 'tok-SECRET13' url 'https://user:tok@...'
creds13 'https://user13@github.com/x/y.git' 'https://github.com/x/y.git' 'user13' url 'https://user@... (no password)'
creds13 'https://user:tok-SECRET13@github.com/x/y.git' 'https://github.com/x/y.git' 'tok-SECRET13' pushurl 'https://user:tok@...'
ssh13() {
  local url="$1" out rc c
  git -C "$L" config "url.$B.insteadOf" "$url"; git -C "$L" remote set-url origin "$url"
  commit "thirteen-ssh-$RANDOM"; c="$(git -C "$L" rev-parse HEAD)"
  out="$(run GIT_TERMINAL_PROMPT=0)"; rc=$?; v="$(verdict)"; vrc=$?
  [ "$rc" -eq 0 ] && [ "$vrc" -eq 0 ] && grep -qx "PUSHED $c" <<<"$v" && on_origin "$c" \
    && pass "13. control: origin $url (ssh, no credential) -> PUSHED" || fail "13. control $url (rc $rc/$vrc: $out | $v)"
  git -C "$L" config --unset "url.$B.insteadOf"; git -C "$L" remote set-url origin "$B"
}
ssh13 'git@github.com:x/y.git'
ssh13 'ssh://git@github.com/x/y.git'

# 14 a PUSH_BRANCH that is not on origin yet: fetch master, rebase onto it, push the new ref
NB=review/c-999-s14-new
echo ok >"$T/hook.mode"; git -C "$L" switch -q lane-branch
git -C "$O" switch -q master && git -C "$O" pull -q --rebase origin master 2>/dev/null
printf '14\n' >"$O/o-14.txt"; git -C "$O" add o-14.txt && git -C "$O" "${G[@]}" commit -qm 'other 14' && git -C "$O" push -q origin HEAD:master
m14="$(git --git-dir="$B" rev-parse master)"
commit fourteen
run PUSH_BRANCH="$NB" >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && grep -qx 'tries=1' <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse "refs/heads/$NB" 2>/dev/null)" = "$sha" ] \
  && git --git-dir="$B" merge-base --is-ancestor "$m14" "$sha" && [ "$(git --git-dir="$B" rev-parse master)" = "$m14" ] \
  && grep -q "$NB is not on origin yet: rebase onto origin/master" "$S/log" \
  && pass "14. a PUSH_BRANCH not on origin -> rebased onto origin/master, the new ref pushed: PUSHED, master unchanged, the log says not on origin yet" \
  || fail "14. new branch (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"
commit fourteen-b
run PUSH_BRANCH="$NB" >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "refs/heads/$NB")" = "$sha" ] \
  && ! grep -q "not on origin yet" "$S/log" && [ "$(git --git-dir="$B" rev-parse master)" = "$m14" ] \
  && pass "14. the same branch, now on origin -> today's path: PUSHED on it, master unchanged" \
  || fail "14. existing branch (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"

# 15 the new-branch check asks for refs/heads/<branch>, not a suffix
NB=review/c-999-s15
git -C "$O" push -q origin "HEAD:refs/heads/other/$NB"
commit fifteen
run PUSH_BRANCH="$NB" >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "refs/heads/$NB" 2>/dev/null)" = "$sha" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m14" ] \
  && pass "15. origin holds only other/$NB -> $NB counts as new: PUSHED on the created ref" \
  || fail "15. suffix ref (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"
NB=review/c-999-s15-gone
git -C "$L" remote set-url origin "$T/gone.git"
commit fifteen-b
run PUSH_BRANCH="$NB" >/dev/null; v="$(verdict)"; vrc=$?
git -C "$L" remote set-url origin "$B"
[ "$vrc" -eq 1 ] && grep -qx "GAVE-UP the fetch of origin/$NB failed" <<<"$v" \
  && pass "15. an unreachable origin -> no switch to master, GAVE-UP names origin/$NB" \
  || fail "15. unreachable (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"
NB=review/c-999-s15-nomaster
printf '#!/bin/bash\n[[ " $* " == *" --branch master "* ]] && { echo "STUB: master fetch failed"; exit 1; }\nexit 0\n' >"$T/fetch-stub.sh"
run PUSH_BRANCH="$NB" PUSH_FETCH_SCRIPT="$T/fetch-stub.sh" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -qx "GAVE-UP the fetch of origin/master failed" <<<"$v" \
  && pass "15. a new branch whose master fetch fails -> GAVE-UP names origin/master, the ref fetched" \
  || fail "15. master fetch (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"

# 16 the worker's stderr lands in <state>/log (SPL-4437)
printf '#!/bin/bash\necho "STDERR-MARKER-16 $$" >&2\nexec bash "%s" "$@"\n' \
  "$TEST_DIR/../features/spawn-agents/scripts/git-fetch-fresh.sh" >"$T/fetch-stderr.sh"
git -C "$L" switch -q lane-branch && git -C "$L" reset -q --hard "$(git --git-dir="$B" rev-parse master)"
commit sixteen
run PUSH_FETCH_SCRIPT="$T/fetch-stderr.sh" >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && grep -q '^STDERR-MARKER-16 ' "$S/log" \
  && pass "16. the worker's stderr (a fetch stub's fd 2) lands in <state>/log" \
  || fail "16. worker stderr (rc $vrc: $v | log: $(tail -n 6 "$S/log"))"

# 17 the caller's PUSH_* knobs never reach the hook
echo knob-red >"$T/hook.mode"; commit seventeen
run PUSH_BRANCH=review/c-999-s17 PUSH_REMOTE=origin PUSH_RETRIES=2 PUSH_GIT_EMAIL="$EM" >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-s17 2>/dev/null)" = "$sha" ] \
  && pass "17. the caller's PUSH_* knobs never reach the hook -> PUSHED" \
  || fail "17. knobs reached the hook (rc $vrc: $v)"
echo ok >"$T/hook.mode"

# 18 a review/ target skips only the review-line check; master and any other branch keep it
git -C "$L" reset -q --hard "$(git --git-dir="$B" rev-parse master)"
rcommit eighteen 'refactor(r99-02-x): a round row with no review line'
sha="$(git -C "$L" rev-parse HEAD)" short="$(git -C "$L" rev-parse --short HEAD)" m18="$(git --git-dir="$B" rev-parse master)"
run PUSH_BRANCH=review/c-999-s18 >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-s18 2>/dev/null)" = "$sha" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m18" ] \
  && pass "18. a round row with no review line to review/c-999-s18 -> PUSHED, master unchanged" \
  || fail "18. review/ target (rc $vrc: $v)"
NOLINE="REFUSED round row $short review line: none of the form 'review: <id>[@<box>] <vendor> PASS <sha> ...'"
for tgt in master feat-s18; do
  run PUSH_BRANCH="$tgt" >/dev/null; v="$(verdict)"; vrc=$?
  [ "$vrc" -eq 1 ] && grep -qxF "$NOLINE" <<<"$v" && [ "$(git --git-dir="$B" rev-parse master)" = "$m18" ] \
    && { [ "$tgt" = master ] || ! git --git-dir="$B" rev-parse -q --verify "refs/heads/$tgt" >/dev/null; } \
    && pass "18. the same commit to $tgt -> still REFUSED, review line: none" || fail "18. $tgt target (rc $vrc: $v)"
done

# 19 git exits non-zero after the hook; only an output that shows a refusal says so
git -C "$L" reset -q --hard "$(git --git-dir="$B" rev-parse master)"
echo ok >"$T/hook.mode"; commit nineteen
sha="$(git -C "$L" rev-parse HEAD)"
PASSED="GAVE-UP push of $sha: git exited 41 with no hook or rule refusal in its output; the hook passed"
UNSEEN="GAVE-UP push of $sha: git exited 41 with no hook or rule refusal in its output; the hook's verdict is not in the output"
SAIDNO="REFUSED push of $sha (the hook or a rule said no)"
check19() {  # <git.mode> <exact first status line>
  echo "$1" >"$T/git.mode"; : >"$T/git.pushes"
  run PATH="$T/gitwrap:$PATH" >/dev/null; v="$(verdict)"; vrc=$?
  [ "$vrc" -eq 1 ] && [ "$(head -n 1 <<<"$v")" = "$2" ] && [ "$(wc -l <"$T/git.pushes")" -eq 1 ] && ! on_origin "$sha" \
    && pass "19. $1 -> $2" || fail "19. $1 (rc $vrc, pushes $(wc -l <"$T/git.pushes"): $v)"
}
check19 dead-green "$PASSED"
check19 dead-cached "$PASSED"
check19 dead-silent "$UNSEEN"
check19 dead-refused "$SAIDNO"
check19 dead-remote "$SAIDNO"
check19 dead-nested "$SAIDNO"
check19 dead-late-pass "$PASSED"
check19 dead-quoted "$PASSED"
echo ok >"$T/git.mode"

# 20 a reviewer on a box the sweep bans: the box-free line passes the sweep and the gate
IAC="$APP_ROOT/csi-spl-iac/src/bash/run"
msg_hyg() {  # <range> -> rc of do_check_commit_msg_hygiene over $L, output in $T/hyg.out
  env HYGIENE_TREE="$L" HYGIENE_MSG_RANGES="$1" HYGIENE_WORKFLOW="$APP_ROOT/.github/workflows/10_ci-quality.yml" APP_PATH="$L" bash -c '
    do_log() { echo "$*"; }
    source "'"$IAC"'/check-dist-hygiene.func.sh"; source "'"$IAC"'/check-commit-msg-hygiene.func.sh"
    do_check_commit_msg_hygiene' >"$T/hyg.out" 2>&1
}
git -C "$L" reset -q --hard "$(git --git-dir="$B" rev-parse master)"
echo ok >"$T/hook.mode"
BX="t""nk" AU="ai""-usr"
RAN20='node --test tests/unit/card-move-steps.test.mjs ; pnpm run typecheck ; node tests/unit/cleancode.test.mjs ; pnpm run generate ; ./run -a do_check_dist_hygiene ; bash ../csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh node src/node/test/run-e2e-tests.mjs tests/e2e/mobile-messages.test.mjs tests/e2e/issues-mobile.test.mjs tests/e2e/ui-micro-animations.test.mjs tests/e2e/topic-unread-live.test.mjs tests/e2e/card-header-menu-row.test.mjs tests/e2e/msg-edit-empty.test.mjs'
READ20='card-move-steps 5 pass rc 0; red land(true) removed useCardMove.ts:98 only (E) card-move-steps.test.mjs:140 rc 1 restored n=1; red pickerOpen.value=false removed useCardMove.ts:91 only (D) card-move-steps.test.mjs:132 rc 1 restored n=1; red endDrag() removed in onDrop only (E) card-move-steps.test.mjs:141 dragging stayed true rc 1 restored n=1; typecheck rc 0; cleancode rc 0 NOTE WIDE useCardMove left; hygiene clean rc 0; generate rc 0; e2e mobile-messages 39/39 issues-mobile 54/54 ui-micro-animations 55/55 topic-unread-live 28/28 card-header-menu-row 136/136 msg-edit-empty 12/12 runner 6 files passed rc 0'
LOG20='.grok/sessions/%2Fopt%2Fcsi%2Fcsi-spl-wt%2Fg-247/01a1e0ab-b51c-71f3-909e-d75d6a7ffd23'
OLD20="review: g-247@$BX grok PASS b2315c1017e4d324621a25e14d6f0f2036c5597a ran: $RAN20 | read: $READ20 | log: g-247@$BX:/ho""me/$AU/$LOG20"
NEW20="review: g-247 grok PASS $RS ran: $RAN20 | read: $READ20 | log: g-247:~/$LOG20"
base20="$(git -C "$L" rev-parse HEAD)"
rcommit twenty 'refactor(r99-01-x): a round row reviewed on a banned box' "$OLD20"
msg_hyg "$base20..HEAD"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'literal OS user / box / AD id' "$T/hyg.out" && grep -q 'personal home directory' "$T/hyg.out" \
  && pass "20. red control: g-247's line verbatim fails the commit-message sweep (box, user, home)" \
  || fail "20. red control: the verbatim line (rc $rc: $(cat "$T/hyg.out"))"
git -C "$L" "${G[@]}" commit -q --amend -m 'refactor(r99-01-x): a round row reviewed on a banned box' -m "$NEW20"
msg_hyg "$base20..HEAD"; rc=$?
[ "$rc" -eq 0 ] && pass "20. the box-free line passes the commit-message sweep" || fail "20. box-free sweep (rc $rc: $(cat "$T/hyg.out"))"
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $(git -C "$L" rev-parse HEAD)" <<<"$v" \
  && pass "20. the box-free line passes the R7 gate -> PUSHED" || fail "20. box-free gate (rc $vrc: $v)"

# 21 a panel seat's brief allows review/<x> only: master is refused at start
SP21="$T/spool/c-999/lifetime"; mkdir -p "$SP21"
SEAT21='Commit it and push it to the branch `review/c-999-s21-seat` only, never to master: the editor folds it into the plan.'
ROW21='5. Push `review/c-999-s21-row` (never master). You LAND only after the R7 PASS and the holder'"'"'s GO, with `do_spl_push_master`.'
PLAN21='Push the plan to `review/c-999-s21-plan` (`PUSH_BRANCH=review/c-999-s21-plan`; never master before the GO).'
FATAL21="FATAL PUSH: c-999's brief allows review/c-999-s21-seat only: PUSH_BRANCH=review/c-999-s21-seat ./run -a do_spl_push_master"
echo ok >"$T/hook.mode"
git -C "$W7" fetch -q origin && git -C "$W7" reset -q --hard origin/master
c21() {  # <name> <brief line> - c-999's brief says it; a new commit in its worktree
  printf '# brief\n\n%s\n' "$2" >"$SP21/brief.md"
  printf '%s\n' "$1" >"$W7/$1.txt"; git -C "$W7" add "$1.txt" && git -C "$W7" "${G[@]}" commit -qm "docs(x): $1"
  m21="$(git --git-dir="$B" rev-parse master)" sha="$(git -C "$W7" rev-parse HEAD)"
}
c21 seat21 "$SEAT21"
for br in '' master; do
  rm -f "$S/status"
  out="$(run AGENT_ID=c-999 PUSH_WORKTREE="$W7" ${br:+PUSH_BRANCH=$br})"; rc=$?
  [ "$rc" -eq 1 ] && grep -qxF "$FATAL21" <<<"$out" && [ ! -e "$S/status" ] \
    && [ "$(git --git-dir="$B" rev-parse master)" = "$m21" ] && ! git --git-dir="$B" cat-file -e "$sha^{commit}" 2>/dev/null \
    && pass "21. seat brief, PUSH_BRANCH=${br:-unset} -> exit 1, FATAL names review/c-999-s21-seat, no status, master unmoved" \
    || fail "21. seat ${br:-unset} (rc $rc: $out)"
done
run AGENT_ID=c-999 PUSH_WORKTREE="$W7" PUSH_BRANCH=review/c-999-s21-seat >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-s21-seat 2>/dev/null)" = "$sha" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m21" ] \
  && pass "21. control: the seat brief with PUSH_BRANCH=review/c-999-s21-seat -> PUSHED there, master unmoved" \
  || fail "21. seatrev (rc $vrc: $v)"
for c in "plan21|$PLAN21" "row21|$ROW21"; do
  c21 "${c%%|*}" "${c#*|}"
  run AGENT_ID=c-999 PUSH_WORKTREE="$W7" >/dev/null; v="$(verdict)"; vrc=$?
  [ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_origin "$sha" \
    && pass "21. control: a ${c%%|*} brief that names a review/ branch, PUSH_BRANCH unset -> PUSHED on master" \
    || fail "21. ${c%%|*} (rc $vrc: $v)"
done

# 22 the fast path (SPL-7579)
FPW="$T/lane-wt/fp"; FPS="$T/fp-state"
cat >"$T/fp-hook.sh" <<'FPEOF'
#!/bin/bash
mode="$1"; T=@T@; O=@O@; FPW=@FPW@
# git exports GIT_DIR to a linked worktree's hook: the clone $O must not see it
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX GIT_QUARANTINE_PATH
. @ORC@/src/bash/run/spl-push-master.func.sh
echo "carry=$(_spl_push_master_carry 2>/dev/null)" >>"$T/fp.carry"
echo "run=$(_spl_push_master_run_id 2>/dev/null)" >>"$T/fp.run"
n=$(( $(cat "$T/fp.n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$T/fp.n"
echo "PRE_PUSH_PLAN mode=fast tier=fast parts=hygiene stale-tree orc orc-features"
# a part's own test prints a gate plan of its own after the real one (the anchor takes the first)
echo "PRE_PUSH_PLAN mode=fast tier=fast parts=nested-test-plan"
if [ "$mode" = fp-fail ] && [ "$n" = 1 ]; then echo "pre-push: REFUSED -- the deploy-gate failed above."
else echo "INFO pre-push: all parts PASSED -- safe to push"; fi
if [ "$mode" = fp-spend ]; then [ "$n" -le 4 ] || exit 0; else [ "$n" = 1 ] || exit 0; fi
git -C "$O" pull -q --rebase origin master 2>/dev/null
if [ "$mode" = fp-overlap ]; then sed -i '5s/.*/master-5/' "$O/shared.txt"; git -C "$O" add shared.txt
else f="csi-spl-doc/o-fp-$(date +%s%N).txt"; mkdir -p "$O/csi-spl-doc"; echo x >"$O/$f"; git -C "$O" add "$f"; fi
git -C "$O" -c user.name=lane -c user.email=lane@example.com commit -qm "other fp $mode"
git -C "$O" push -q origin HEAD:master || { echo "STUB: the other push failed"; exit 1; }
[ "$mode" = fp-guard ] && git -C "$FPW" -c user.name=x -c user.email=wrong@example.com commit -q --amend --no-edit --reset-author
exit 0
FPEOF
sed -i "s|@T@|$T|; s|@O@|$O|; s|@FPW@|$FPW|; s|@ORC@|$(cd "$TEST_DIR/../../.." && pwd)|" "$T/fp-hook.sh"; chmod +x "$T/fp-hook.sh"
sed -i 's|^esac$|  fp-*) exec "'"$T"'/fp-hook.sh" "$mode" ;;\nesac|' "$T/hooks/pre-push"
git -C "$O" switch -q master; git -C "$O" pull -q --rebase origin master 2>/dev/null
# the gate's own files: the worker asks the rebased tree's gate what it reads (_pp_gate_reads)
IAC_RUN="$(cd "$TEST_DIR/../../../../csi-spl-iac/src/bash/run" && pwd)"
mkdir -p "$O/csi-spl-iac/src/bash/run"; cp "$IAC_RUN"/check-pre-push*.func.sh "$IAC_RUN/check-release-note.func.sh" "$O/csi-spl-iac/src/bash/run/"
printf 'l1\nl2\nl3\nl4\nl5\n' >"$O/shared.txt"; git -C "$O" add shared.txt csi-spl-iac && git -C "$O" "${G[@]}" commit -qm shared && git -C "$O" push -q origin HEAD:master
git -C "$L" fetch -q origin && git -C "$L" worktree add -q -b fp-lane "$FPW" origin/master 2>/dev/null
fp() {  # <mode> <commit name> [env...] - one fast-path push from $FPW; sets v vrc sha
  local mode="$1" name="$2"; shift 2
  git -C "$FPW" fetch -q origin && git -C "$FPW" reset -q --hard origin/master
  if [ "$name" = shared ]; then sed -i '1s/.*/lane-1/' "$FPW/shared.txt"; git -C "$FPW" add shared.txt
  else printf '%s\n' "$name" >"$FPW/$name.txt"; git -C "$FPW" add "$name.txt"; fi
  git -C "$FPW" "${G[@]}" commit -qm "docs(x): $name"
  echo "$mode" >"$T/hook.mode"; rm -f "$T/fp.n" "$T/fp.carry" "$T/fp.run" "$FPS/status"
  sha="$(git -C "$FPW" rev-parse HEAD)"
  run PUSH_WORKTREE="$FPW" PUSH_STATE_DIR="$FPS" PUSH_GIT_EMAIL="$EM" "$@" >/dev/null
  v="$(PUSH_STATE_DIR="$FPS" run PUSH_WORKTREE="$FPW" PUSH_STATE_DIR="$FPS" PUSH_CMD=status)"; vrc=$?
  for _ in $(seq 1 60); do [ "$vrc" -ne 3 ] && break; sleep 0.5; v="$(run PUSH_WORKTREE="$FPW" PUSH_STATE_DIR="$FPS" PUSH_CMD=status)"; vrc=$?; done
}
carry2() { sed -n 2p "$T/fp.carry" 2>/dev/null; }
head_on() { git --git-dir="$B" merge-base --is-ancestor "$(git -C "$FPW" rev-parse HEAD)" master 2>/dev/null; }
# (i)
fp fp-disjoint fp1
[ "$vrc" -eq 0 ] && grep -q '^PUSHED ' <<<"$v" && grep -qx 'tries=2' <<<"$v" && grep -qx 'fast_tries=1' <<<"$v" && head_on \
  && [ "$(sed -n 1p "$T/fp.carry")" = "carry=" ] && [ "$(carry2)" = "carry=hygiene stale-tree orc orc-features" ] \
  && grep -q 'fast path: YES, disjoint: lane fp1.txt' "$FPS/log" \
  && [ "$(sort -u "$T/fp.run" | wc -l)" = 1 ] && grep -qxE 'run=[0-9a-f]{32}' "$T/fp.run" \
  && pass "22. (i) master moved on disjoint paths after a PASS -> the retry carries the gated parts, PUSHED, fast_tries=1" \
  || fail "22. (i) disjoint (rc $vrc: $v | log: $(tail -n 12 "$FPS/log") | carry: $(cat "$T/fp.carry" 2>/dev/null) | run: $(cat "$T/fp.run" 2>/dev/null) | $(grep 'fast path' "$FPS/log"))"
# (ii)
fp fp-overlap shared
[ "$vrc" -eq 0 ] && grep -q '^PUSHED ' <<<"$v" && grep -qx 'tries=2' <<<"$v" && grep -qx 'fast_tries=0' <<<"$v" && head_on \
  && [ "$(carry2)" = "carry=" ] && grep -q 'fast path: NO, overlap on shared.txt' "$FPS/log" \
  && pass "22. (ii) master moved on the lane's own file -> no carry, the full re-gate, PUSHED, fast_tries=0" \
  || fail "22. (ii) overlap (rc $vrc: $v | carry: $(cat "$T/fp.carry" 2>/dev/null) | $(grep 'fast path' "$FPS/log"))"
# (iii)
fp fp-fail fp3
[ "$vrc" -eq 0 ] && grep -qx 'fast_tries=0' <<<"$v" && [ "$(carry2)" = "carry=" ] && ! grep -q 'fast path: anchor' "$FPS/log" \
  && pass "22. (iii) the gate's last verdict was REFUSED -> no anchor, the retry carries nothing" \
  || fail "22. (iii) fail (rc $vrc: $v | carry: $(cat "$T/fp.carry" 2>/dev/null))"
fp fp-disjoint fp3b PUSH_FAST_RETRIES=0
[ "$vrc" -eq 0 ] && grep -qx 'fast_tries=0' <<<"$v" && [ "$(carry2)" = "carry=" ] && grep -q 'fast path: NO, 0 of 0 fast tries spent' "$FPS/log" \
  && pass "22. (iii) PUSH_FAST_RETRIES=0 -> the full re-gate, no carry" \
  || fail "22. (iii) budget 0 (rc $vrc: $v | carry: $(cat "$T/fp.carry" 2>/dev/null))"
# (iv)
fp fp-guard fp4
[ "$vrc" -eq 1 ] && grep -q '^REFUSED WRONG-IDENTITY-DO-NOT-PUSH' <<<"$v" && [ "$(cat "$T/fp.n")" = 1 ] && ! head_on \
  && pass "22. (iv) a wrong identity on the retried tree -> REFUSED before a carried push" \
  || fail "22. (iv) guard (rc $vrc: $v | hook calls $(cat "$T/fp.n" 2>/dev/null))"
mkdir -p "$T/fp-unmarked"; echo tok >"$T/fp-unmarked/push.token"; echo 'parts=orc orc-features' >"$T/fp-unmarked/carry"
got="$(SPL_PUSH_MASTER_TOKEN=tok SPL_PUSH_MASTER_STATE="$T/fp-unmarked" bash -c '. "$1"; _spl_push_master_carry' _ "$TEST_DIR/../run/spl-push-master.func.sh")"
[ -z "$got" ] && pass "22. (iv) a carry file on an unmarked push (no worker lock) reads empty" || fail "22. (iv) unmarked carry read '$got'"
# (v) W1, g-022's probe B: a forged mark (token + the held lock) with a planted
# carry file and no carry in the push's env reads NO carry; the env's does
mkdir -p "$T/fp-forged"; echo tok >"$T/fp-forged/push.token"; echo 'parts=api iac iac-cross orc orc-features wui wui-e2e lint-gosec' >"$T/fp-forged/carry"
forged() { flock "$T/fp-forged/lock" env SPL_PUSH_MASTER_TOKEN=tok SPL_PUSH_MASTER_STATE="$T/fp-forged" "$@" \
  bash -c '. "$1"; echo "$(_spl_push_master_carry)|$(_spl_push_master_run_id)"' _ "$TEST_DIR/../run/spl-push-master.func.sh" 2>/dev/null; }
got="$(forged)"
[ "$got" = "|" ] && pass "22. (v) W1 a forged mark + a planted carry file -> no carry, no run id (the gate runs every part)" \
  || fail "22. (v) W1 forged mark read '$got'"
got="$(forged SPL_PUSH_MASTER_CARRY='orc x;y' SPL_PUSH_MASTER_RUN=ab12zz)"
[ "$got" = "orc xy|ab12" ] && pass "22. (v) the marked push's own env carry and run id are read (sanitized); the gate verifies them (check-pre-push-carry.tst.sh 6)" \
  || fail "22. (v) env carry read '$got'"
# (vi) N3: master moves during 4 pushes in a row: 1 full + 3 fast tries, then
# the budget is spent and the 5th try re-gates in full (no carry)
fp fp-spend fp6
[ "$vrc" -eq 0 ] && grep -qx 'tries=5' <<<"$v" && grep -qx 'fast_tries=3' <<<"$v" && head_on \
  && [ "$(cut -c1-6 "$T/fp.carry" | paste -sd' ' -)" = "carry= carry= carry= carry= carry=" ] \
  && [ "$(grep -c '^carry=hygiene stale-tree orc orc-features$' "$T/fp.carry")" = 3 ] && [ "$(sed -n 5p "$T/fp.carry")" = "carry=" ] \
  && grep -q 'fast path: NO, 3 of 3 fast tries spent: full re-gate' "$FPS/log" \
  && pass "22. (vi) N3 three fast tries spent -> the 5th try is a full re-gate, PUSHED, fast_tries=3" \
  || fail "22. (vi) N3 spend (rc $vrc: $v | carry: $(cat "$T/fp.carry" 2>/dev/null | paste -sd'|' -) | $(grep 'fast path' "$FPS/log" | tail -n 4))"
git -C "$O" pull -q --rebase origin master 2>/dev/null

# 23 _spl_push_master_fast_ok after a clean rebase (SPL-7579, g-022 W2 W3):
# the anchor gated csi-spl-orc/src/bash/run/lane.func.sh; master then moved
U="$T/fastok"; mkdir -p "$U/csi-spl-iac/src/bash/run" "$U/csi-spl-orc/src/bash/run"
git -C "$U" "${G[@]}" init -q
cp "$IAC_RUN"/check-pre-push*.func.sh "$IAC_RUN/check-release-note.func.sh" "$U/csi-spl-iac/src/bash/run/"
printf 'a1\na2\na3\na4\na5\n' >"$U/csi-spl-orc/src/bash/run/lane.func.sh"
git -C "$U" add -A && git -C "$U" "${G[@]}" commit -qm seed && git -C "$U" branch -q base0
fastok() {  # <master path> [bytes] - rc of fast_ok after master adds <path> and the lane rebases on it; log in $T/fastok.log
  local mp="$1" bytes="${2:-lane-1}" a pids
  git -C "$U" checkout -q -B lane base0; sed -i "1s/.*/lane-1/" "$U/csi-spl-orc/src/bash/run/lane.func.sh"
  git -C "$U" "${G[@]}" commit -qam "lane"; a="$(git -C "$U" rev-parse HEAD)"
  pids="$(cd "$U" && bash -c '. "$1"; _spl_push_master_patch_ids "$2"' _ "$TEST_DIR/../run/spl-push-master.func.sh" "base0..$a" 2>/dev/null)"
  [ "$bytes" = lane-1 ] || { sed -i "1s/.*/$bytes/" "$U/csi-spl-orc/src/bash/run/lane.func.sh"; git -C "$U" "${G[@]}" commit -q --amend -am "lane"; }
  git -C "$U" checkout -q -B m base0; mkdir -p "$U/$(dirname "$mp")"; echo m >>"$U/$mp"
  git -C "$U" add -A && git -C "$U" "${G[@]}" commit -qm "master moved"
  git -C "$U" checkout -q lane && git -C "$U" "${G[@]}" rebase -q m || return 9
  (cd "$U" && bash -c '. "$1"; _spl_push_master_fast_ok base0 "$2" m "$3" "hygiene orc orc-features"' _ "$TEST_DIR/../run/spl-push-master.func.sh" "$a" "$pids") >"$T/fastok.log" 2>&1
}
fastok csi-spl-doc/doc/md/x.md; rc=$?
[ "$rc" -eq 0 ] && grep -q 'fast path: YES' "$T/fastok.log" && pass "23. CONTROL master moved on a product file only -> fast path YES" \
  || fail "23. control (rc $rc: $(cat "$T/fastok.log"))"
fastok csi-spl-doc/doc/md/x.md lane-1-other-bytes; rc=$?
[ "$rc" -eq 1 ] && grep -q "fast path: NO, the lane's patch-ids after the rebase differ" "$T/fastok.log" \
  && pass "23. W2 the same path names with other bytes after a clean rebase -> full re-gate" \
  || fail "23. W2 (rc $rc: $(cat "$T/fastok.log"))"
for mp in .github/workflows/10_ci-quality.yml csi-spl-cnf/csi-spl/dev.env.yaml csi-spl-orc/src/bash/tests/spl-push-master.tst.sh csi-spl-iac/.shellcheckrc csi-spl-wui/package.json; do
  fastok "$mp"; rc=$?
  [ "$rc" -eq 1 ] && grep -q "fast path: NO, master changed what the gate reads ($mp)" "$T/fastok.log" \
    && pass "23. W3 master changed $mp -> full re-gate" || fail "23. W3 $mp (rc $rc: $(cat "$T/fastok.log"))"
done

echo "spl-push-master: $fails failure(s)"
[ "$fails" -eq 0 ]
