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
#  22. a lane's PUSHED on master that closes its issue writes its phase
#      landed (spec 206 F4, SPL-8319): c-999's lifetime/issue is SPL-9001.
#      A docs(x, SPL-9001) push (a piece, closes nothing) calls the
#      PUSH_PHASE_CMD stub never, the log says the lane builds on (R7 W1: it
#      wrote landed at every push). A feat(x, SPL-9001) push and a chore push
#      with `Closes: SPL-9001` call it once with `c-999 landed`; a push that
#      closes another key does not. The lane's next push (a review/ branch,
#      a send-back) calls `c-999 build` first and no landed (it counts
#      again; the red: no build call). A review/ push and a push with no
#      AGENT_ID never write landed; a stub that fails leaves PUSHED as it is.
#      The lock is free while a slow landed writer still runs (R7 N2; the
#      red: the worker held it to its exit, a next push got rc 3).
#  23. a review/ ref is never rebased onto (SPL-8526, c-452 / c-462 / c-486):
#      a lane pushes review/<x> = R (one commit on master M1), master moves
#      to M3, the lane rebases locally onto M3 (head H) and pushes the same
#      PUSH_BRANCH again. With no lane id (no AGENT_ID, the tree is not named
#      for a lane) or another lane's AGENT_ID -> REFUSED, not its own branch;
#      the ref stays R, the local branch stays H. The red before SPL-8526:
#      PUSHED, the ref = R + M2..M3 re-picked. AGENT_ID=c-999 (its own
#      review/c-999-s23) -> PUSHED H itself with --force-with-lease=<ref>:R
#      (owner msg 1e08fba6, SPL-9517; the red on origin/master: REFUSED).
#      A new name -> PUSHED H itself; a next commit to that ref (an
#      ancestor) -> PUSHED, one commit on H, master unchanged. A lane that
#      did not rebase, master moved: the worker rebases onto origin/master
#      (never onto the ref) and leases its own ref -> PUSHED, holds master.
#      A tip commit HEAD lacks (pushed by someone else) -> REFUSED, would drop.
#  24. master moves between the worker's rebase and its push (SPL-9517): the
#      hook here moves master once, then runs the REAL ppr_behind_check. The
#      land worker (master) and a review/ branch: the refusal is read as a
#      moved master -> rebased, PUSHED on try 2, the other commit kept.
#      The fetch of master failing in the hook is no race -> REFUSED at try 1.
#  25. the land lock's place ended at its cap while the gate ran (SPL-10176;
#      c-701, c-714): master moved, the push is refused, another lane is in
#      line -> the retry releases the ended place as capped, takes ONE new one
#      at the back, says both numbers in one line, waits behind that lane and
#      lands. The red on origin/master: it waits with no live place of its own.
#      A place given to the lane by hand meanwhile is used, none is claimed;
#      a push that succeeds after the cap claims none; two tries inside the cap
#      keep the one place. On its own: the remote silent -> 1 for an ended
#      place, nothing claimed, 0 for one that holds; the 3rd new place of a run
#      raises the tries no more.
#  26. the cost, in processes, never seconds (SPL-10288): a status call sources
#      only the run files it needs, and none it needs is missing. Red control:
#      every run file sourced.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# A lane running this suite exports its own AGENT_ID: cases 1-9 run with none.
# Nor a caller's PUSH_* knobs: each case names the ones it wants (case 17).
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT
# Only the run files a start, a status and the two checkers call: all of them
# cost about 1.2 s per call, two calls per case (SPL-10288; case 26 counts it).
export IN_ORC_RUN="spl-push-master spl-land-slot spl-review-line-check"
# A function none of them has is named in $T/missing (case 26).
command_not_found_handle() { [[ "$1" != @(_spl|spl|spool|do|ppr)_* ]] || echo "$1" >>"$MISSING26"; echo "$1: command not found" >&2; return 127; }
export MISSING26="$T/missing"; export -f command_not_found_handle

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
# settled <state> - its status file has a verdict (any first line but RUNNING)
settled() { local l; read -r l 2>/dev/null <"$1/status" && [ "$l" != RUNNING ]; }
gone() { wait_event 60 env_idle "PUSH_STATE=$S"; }
# verdict - waits for the worker's verdict, then for its exit (KEEP=1: not): it
# holds its lock up to 0.2 s past the verdict, and a next start meanwhile is
# refused. Then one status call; prints it.
verdict() {
  local out rc
  wait_event 90 settled "$S"; [ -n "${KEEP:-}" ] || gone
  out="$(run PUSH_CMD=status)"; rc=$?
  [ "$rc" -ne 3 ] || { out="TIMEOUT"$'\n'"$out"; rc=9; }
  printf '%s\n' "$out"; return "$rc"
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
  'checker: ran: names no test (*.tst.sh, test-*.sh, *.test.mjs, *_test.go, go test, pnpm run, test_*.py, python3 -m unittest <test_*>)'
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
verdict_in() { S="$1" verdict; }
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

# 22 PUSHED on master that closes the lane's issue -> the lane's phase is landed
P22="$T/phase22.sh"
printf '#!/usr/bin/env bash\n[ -e "%s/phase22.slow" ] && for _ in $(seq 300); do [ -e "%s/phase22.slow" ] || break; sleep 0.1; done\necho "$*" >>"%s/phase22.calls"\n[ -e "%s/phase22.fail" ] && exit 7\nexit 0\n' "$T" "$T" "$T" "$T" >"$P22"; chmod +x "$P22"
printf 'SPL-9001\n' >"$SP21/issue"
c22() {  # <name> <subject> [body] - c-999's planner brief; a commit with that message in its worktree
  printf '# brief\n\n%s\n' "$PLAN21" >"$SP21/brief.md"
  printf '%s\n' "$1" >"$W7/$1.txt"; git -C "$W7" add "$1.txt" && git -C "$W7" "${G[@]}" commit -qm "$2" ${3:+-m "$3"}
  sha="$(git -C "$W7" rev-parse HEAD)"; : >"$T/phase22.calls"
}
push22() { run AGENT_ID=c-999 PUSH_WORKTREE="$W7" PUSH_PHASE_CMD="$P22" "$@" >/dev/null; v="$(verdict)"; vrc=$?; }
rm -f "$S/phase-landed"
c22 piece22 'docs(x, SPL-9001): the first piece'; push22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ ! -s "$T/phase22.calls" ] && [ ! -e "$S/phase-landed" ] \
  && grep -q 'phase: c-999 not landed: .* closes no issue key SPL-9001; the lane builds on' "$S/log" \
  && pass "22. a piece of the lane (docs(x, SPL-9001)) on master -> PUSHED, no phase written, the lane builds on" \
  || fail "22. piece wrote a phase (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 other22 'feat(x, SPL-9002): another issue'; push22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ ! -s "$T/phase22.calls" ] \
  && pass "22. a push that closes another key (SPL-9002) -> no phase written" \
  || fail "22. other key (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 close22 'feat(x, SPL-9001): the lane closes'; push22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(cat "$T/phase22.calls")" = "c-999 landed" ] && [ -e "$S/phase-landed" ] \
  && pass "22. a lane's PUSHED on master that closes SPL-9001 -> its phase writer called once: c-999 landed" \
  || fail "22. landed not written (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 rev22 'fix(x, SPL-9001): a send-back fix'; push22 PUSH_BRANCH=review/c-999-s22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(cat "$T/phase22.calls")" = "c-999 build" ] && [ ! -e "$S/phase-landed" ] \
  && grep -q 'phase: c-999 -> build (it pushes again after a landed write)' "$S/log" \
  && pass "22. the lane pushes again after a landed write (review/ send-back) -> c-999 build first, no landed: it counts again" \
  || fail "22. send-back did not count again (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 rev22b 'fix(x, SPL-9001): a second review push'; push22 PUSH_BRANCH=review/c-999-s22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ ! -s "$T/phase22.calls" ] \
  && pass "22. a review/ push with no landed write before -> PUSHED, no phase written" || fail "22. review (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 trailer22 'chore(x): the last piece' 'Closes: SPL-9001'; push22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(cat "$T/phase22.calls")" = "c-999 landed" ] \
  && pass "22. a chore push with Closes: SPL-9001 -> c-999 landed" \
  || fail "22. Closes: trailer (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
rm -f "$S/phase-landed"
c22 hand22 'feat(x, SPL-9001): by hand'; run PUSH_WORKTREE="$W7" PUSH_PHASE_CMD="$P22" >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ ! -s "$T/phase22.calls" ] \
  && pass "22. a push with no AGENT_ID -> PUSHED, no phase written" || fail "22. hand (rc $vrc: $v | calls: $(cat "$T/phase22.calls"))"
c22 fail22 'fix(x, SPL-9001): a fix'; : >"$T/phase22.fail"; push22
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$(cat "$T/phase22.calls")" = "c-999 landed" ] && [ ! -e "$S/phase-landed" ] \
  && grep -q 'landed not written (rc 7); the push stands' "$S/log" \
  && pass "22. a failing phase writer -> PUSHED stands, the log says so, no marker" || fail "22. writer fails (rc $vrc: calls=$(cat "$T/phase22.calls") log=$(tail -3 "$S/log"))"
rm -f "$T/phase22.fail"
# the writer runs until phase22.slow is gone (30 s cap): the lock must come free before that
c22 slow22 'fix(x, SPL-9001): a slow writer'; : >"$T/phase22.slow"; KEEP=1 push22
flock -w 10 "$S/lock" true; lrc=$?; [ ! -s "$T/phase22.calls" ] || lrc="$lrc, the writer had ended"
rm -f "$T/phase22.slow"; gone
[ "$vrc" -eq 0 ] && [ "$lrc" = 0 ] && [ "$(cat "$T/phase22.calls")" = "c-999 landed" ] \
  && pass "22. the lock is free while a slow landed writer runs: the lane's next push is not refused" \
  || fail "22. lock held by the landed writer (vrc $vrc, flock rc $lrc, calls: $(cat "$T/phase22.calls"))"
rm -f "$S/phase-landed"

# 23 a review/ ref the local head left (rebased onto a moved master) is never rebased onto;
# its own lane leases it (owner msg 1e08fba6, SPL-9517). The lane is a linked worktree named c-999.
C23="$T/clone23" R23=review/c-999-s23 S23="$T/state23" L23="$T/wt23/c-999" N23="$T/wt23/plain23"
git "${G[@]}" clone -q "$B" "$C23" 2>/dev/null
git -C "$C23" config user.name lane; git -C "$C23" config user.email "$EM"; git -C "$C23" config core.hooksPath "$T/hooks"
mkdir -p "$T/wt23"; git -C "$C23" worktree add -q -b c-999-s23 "$L23" origin/master 2>/dev/null
echo ok >"$T/hook.mode"
run23() { run PUSH_WORKTREE="${W23:-$L23}" PUSH_STATE_DIR="$S23" "$@" >"$T/run23.out"; v="$(verdict23)"; vrc=$?; }
verdict23() { S="$S23" verdict; }
c23() { printf '%s\n' "$2" >"$1/$2.txt"; git -C "$1" add "$2.txt" && git -C "$1" "${G[@]}" commit -qm "$2"; }
m23() { git -C "$O" switch -q master && git -C "$O" pull -q --rebase origin master 2>/dev/null; c23 "$O" "$1" && git -C "$O" push -q origin HEAD:master; }
c23 "$L23" r23
run23 PUSH_BRANCH="$R23"; r23="$(git -C "$L23" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23" 2>/dev/null)" = "$r23" ] \
  && pass "23. the first push of $R23 -> PUSHED R" || fail "23. first push (rc $vrc: $v)"
m23 m23-2; m23 m23-3; m23="$(git --git-dir="$B" rev-parse master)"
git -C "$L23" fetch -q origin && git -C "$L23" "${G[@]}" rebase -q origin/master; h23="$(git -C "$L23" rev-parse HEAD)"
# not a lane tree, no AGENT_ID: the owner of the push cannot be read
git -C "$C23" worktree add -q -b plain23 "$N23" "$h23" 2>/dev/null
W23="$N23" run23 PUSH_BRANCH="$R23"
[ "$vrc" -eq 1 ] && grep -q "^REFUSED origin/$R23 .* is not an ancestor of HEAD .* is not this lane.s own branch" <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23")" = "$r23" ] && [ "$(git -C "$N23" rev-parse HEAD)" = "$h23" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m23" ] \
  && pass "23. the same review/ ref after a local rebase, from no lane tree -> REFUSED not its own branch, ref and local branch unchanged, nothing re-picked" \
  || fail "23. no lane id (rc $vrc: $(head -n 2 <<<"$v" | tr '\n' ' ') | run: $(tr '\n' ' ' <"$T/run23.out") | ref $(git --git-dir="$B" rev-list --count "$r23..refs/heads/$R23") commits past R)"
# another lane's review/ ref
git -C "$C23" push -q --no-verify origin "$r23:refs/heads/review/c-998-s23"
run23 PUSH_BRANCH=review/c-998-s23
[ "$vrc" -eq 1 ] && grep -q "^REFUSED origin/review/c-998-s23 .* is not c-999.s own branch" <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-998-s23)" = "$r23" ] \
  && pass "23. another lane's review/ ref (review/c-998-s23) from c-999 -> REFUSED, ref unchanged" \
  || fail "23. other lane (rc $vrc: $(head -n 2 <<<"$v" | tr '\n' ' '))"
# its own: leased, H itself, nothing re-picked
run23 PUSH_BRANCH="$R23" AGENT_ID=c-999
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $h23" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23")" = "$h23" ] \
  && [ "$(git -C "$L23" rev-parse HEAD)" = "$h23" ] && [ "$(git --git-dir="$B" rev-parse master)" = "$m23" ] \
  && grep -q -- "--force-with-lease=refs/heads/$R23:$r23 (owner msg 1e08fba6" "$S23/log" \
  && pass "23. its own review/ ref (AGENT_ID=c-999) -> PUSHED H itself with --force-with-lease=<ref>:R, nothing re-picked" \
  || fail "23. own lease (rc $vrc: $(head -n 2 <<<"$v" | tr '\n' ' ') | ref $(git --git-dir="$B" rev-parse --short "refs/heads/$R23") want $(git -C "$L23" rev-parse --short "$h23") | log: $(tail -n 4 "$S23/log" | tr '\n' ' '))"
run23 PUSH_BRANCH="$R23-r2"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $h23" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23-r2")" = "$h23" ] \
  && pass "23. a new review/ name -> PUSHED the rebased head itself" || fail "23. new name (rc $vrc: $v)"
c23 "$L23" r23b
run23 PUSH_BRANCH="$R23-r2"; s23="$(git -C "$L23" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $s23" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "$s23^")" = "$h23" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m23" ] && ! grep -q -- --force-with-lease "$S23/log" \
  && pass "23. a next commit on a review/ ref it builds on -> PUSHED, one commit on it, no lease, master unchanged" \
  || fail "23. ancestor push (rc $vrc: $v)"
# a lane that did not rebase: master moves, the lane commits on its old base
m23 m23-4; m23b="$(git --git-dir="$B" rev-parse master)"
c23 "$L23" r23c
run23 PUSH_BRANCH="$R23-r2"; t23="$(git -C "$L23" rev-parse HEAD)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $t23" <<<"$v" && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23-r2")" = "$t23" ] \
  && git --git-dir="$B" merge-base --is-ancestor "$m23b" "$t23" && [ "$(git --git-dir="$B" rev-list --count "$m23b..$t23")" = 3 ] \
  && grep -q -- "--force-with-lease=refs/heads/$R23-r2:$s23" "$S23/log" \
  && pass "23. its own ref, lane not rebased, master moved -> rebased onto origin/master (never the ref), leased: PUSHED, holds master, its 3 commits on top" \
  || fail "23. not-rebased own ref (rc $vrc: $v | log: $(tail -n 4 "$S23/log" | tr '\n' ' '))"
# the tip holds a commit HEAD lacks: the lease would drop it
O23="$T/other23"; git "${G[@]}" clone -q "$B" "$O23" 2>/dev/null
git -C "$O23" switch -q "$R23-r2" && c23 "$O23" x23 && git -C "$O23" push -q --no-verify origin "HEAD:refs/heads/$R23-r2"
x23="$(git -C "$O23" rev-parse HEAD)"
m23 m23-5; c23 "$L23" r23d
run23 PUSH_BRANCH="$R23-r2"
[ "$vrc" -eq 1 ] && grep -q "^REFUSED a force-with-lease of $R23-r2 would drop 1 commit(s) of its tip ${x23:0:10}" <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse "refs/heads/$R23-r2")" = "$x23" ] \
  && pass "23. its own ref whose tip holds a commit HEAD lacks -> REFUSED, would drop it, ref unchanged" \
  || fail "23. drop check (rc $vrc: $v)"

# 24 master moves between the rebase and the push: the real behind-master part refuses, the worker rebases
C24="$T/clone24" S24="$T/state24"
git "${G[@]}" clone -q "$B" "$C24" 2>/dev/null
git -C "$C24" config user.name lane; git -C "$C24" config user.email "$EM"; git -C "$C24" config core.hooksPath "$T/hooks24"
mkdir -p "$T/hooks24"
cat >"$T/hooks24/pre-push" <<EOF
#!/bin/bash
refs="\$(cat)"
if [ -e "$T/race24" ]; then
  rm -f "$T/race24"
  git -C "$O" pull -q --rebase origin master 2>/dev/null
  git -C "$O" ${G[*]} commit -q --allow-empty -m "race24 \$(date +%s%N)"
  git -C "$O" push -q --no-verify origin HEAD:master || { echo "STUB: the other push failed"; exit 1; }
fi
[ -e "$T/offline24" ] && timeout() { return 124; }
. "$PROJ_ROOT/src/bash/features/spawn-agents/lib/pre-push-rebased.inc.sh"
ppr_behind_check "\$1" : <<<"\$refs"
EOF
chmod +x "$T/hooks24/pre-push"
run24() { S23="$S24" W23="$C24" run23 "$@"; }
for b24 in master review/c-999-s24; do
  c23 "$C24" "r24-${b24##*/}"; touch "$T/race24"
  run24 PUSH_BRANCH="$b24"; h24="$(git -C "$C24" rev-parse HEAD)"; m24="$(git --git-dir="$B" log --format=%H --grep='^race24 ' -n 1 master)"
  [ "$vrc" -eq 0 ] && grep -qx "PUSHED $h24" <<<"$v" && grep -qx 'tries=2' <<<"$v" && [ -n "$m24" ] \
    && [ "$(git --git-dir="$B" rev-parse "refs/heads/$b24")" = "$h24" ] && git --git-dir="$B" merge-base --is-ancestor "$m24" "$h24" \
    && grep -q 'REFUSED -- behind origin/master: ' "$S24/log" \
    && pass "24. $b24: master moved after the rebase -> the hook's behind-master refusal is retried: PUSHED on try 2, the other commit kept" \
    || fail "24. $b24 race (rc $vrc: $v | log: $(tail -n 8 "$S24/log" | tr '\n' ' '))"
done
c23 "$C24" r24-off; touch "$T/offline24"; before="$(git --git-dir="$B" rev-parse master)"
run24 PUSH_BRANCH=master; rm -f "$T/offline24"
[ "$vrc" -eq 1 ] && grep -q '^REFUSED push of ' <<<"$v" && grep -q 'cannot tell, the fetch of origin master failed' <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] \
  && pass "24. the hook's fetch fails -> REFUSED, not taken for a moved master, origin unchanged" || fail "24. offline (rc $vrc: $v)"

# 25 the place in the land line ended at its cap while the gate ran
C25="$T/clone25"
git "${G[@]}" clone -q "$B" "$C25" 2>/dev/null
git -C "$C25" config user.name lane; git -C "$C25" config user.email "$EM"; git -C "$C25" config core.hooksPath "$T/hooks25"
mkdir -p "$T/hooks25"
# holds the first push to master until $T/release25 (90 s cap); a land-slot ref goes through
cat >"$T/hooks25/pre-push" <<EOF
#!/bin/bash
grep -q ' refs/heads/' || exit 0
[ -e "$T/held25" ] && exit 0
touch "$T/held25"
for _ in \$(seq 1 900); do [ -e "$T/release25" ] && break; sleep 0.1; done
exit 0
EOF
chmod +x "$T/hooks25/pre-push"
me25="unknown@box-$(printf tb | sha256sum | cut -c1-8)"
slot25() { SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$O" SPOOL_BOX_TAG=tb LAND_CONCURRENCY=1 DRY_RUN=0 "$@" >/dev/null 2>&1; }
msg25() { git --git-dir="$B" log -1 --format=%B "refs/land-slot/$1" 2>/dev/null; }
why25() { grep -qx "why: $2" <<<"$(msg25 "$1")"; }
mine25() { local r; for r in $(git --git-dir="$B" for-each-ref --format='%(refname:lstrip=2)' refs/land-slot/ | grep -v -e '-done$'); do grep -qx "agent: $me25" <<<"$(msg25 "$r")" && echo "$r"; done; }
capped25() { local m; m="$(msg25 "$1")"; [ "$(date +%s)" -gt $(( $(sed -n 's/^at: //p' <<<"$m") + $(sed -n 's/^cap: //p' <<<"$m") )) ]; }
# start25 <name> [VAR=..] - a new commit, its push held in the hook; n25 = its place
start25() {
  S23="$T/state25-$1"; rm -f "$T/held25" "$T/release25"; c23 "$C25" "s25-$1"
  run PUSH_WORKTREE="$C25" PUSH_STATE_DIR="$S23" SPOOL_BOX_TAG=tb LAND_CONCURRENCY=1 LAND_SLOT_POLL_S=1 "${@:2}" >/dev/null
  wait_event 60 test -e "$T/held25"; n25="$(mine25 | tail -n 1)"
}
end25() { touch "$T/release25"; v="$(verdict23)"; vrc=$?; h25="$(git -C "$C25" rev-parse HEAD)"; log25="$(cat "$S23/log")"; }
landed25() { [ "$vrc" -eq 0 ] && grep -qx "PUSHED $h25" <<<"$v" && grep -qx "tries=$1" <<<"$v"; }

start25 cap LAND_SLOT_CAP_S=3; first25="$n25"
m23 m25-cap; slot25 LAND_SLOT_CMD=claim LAND_SLOT_AGENT=c-998@tb; g25="$(printf '%06d' $((10#$first25 + 1)))"
wait_event 30 capped25 "$first25"; touch "$T/release25"
wait_event 60 grep -q "waiting for the land slot $g25" "$S23/log"
new25="$(mine25 | tail -n 1)"
[ "$new25" != "$first25" ] && [[ "$new25" > "$g25" ]] && ! msg25 "$new25-done" >/dev/null && [ "$(mine25 | wc -l)" -eq 2 ] \
  && pass "25. the capped lane waits with one live place of its own ($new25), behind $g25" || fail "25. no new place (mine: $(mine25 | tr '\n' ' ') | $(tail -n 5 "$S23/log"))"
why25 "$first25-done" capped && grep -q "land slot $first25 has ended.*in line anew as land slot $new25" "$S23/log" \
  && pass "25. the ended place is released as capped, one line names both numbers" || fail "25. release: $(tail -n 5 "$S23/log")"
slot25 LAND_SLOT_CMD=release LAND_SLOT_SEQ="$g25"; end25
landed25 2 && why25 "$new25-done" pushed && [ "$(mine25 | wc -l)" -eq 2 ] \
  && pass "25. then it lands on try 2 and releases the new place" || fail "25. land (rc $vrc: $v | $log25)"

start25 hand LAND_SLOT_CAP_S=3; first25="$n25"; m23 m25-hand
wait_event 30 capped25 "$first25"; slot25 LAND_SLOT_CMD=claim LAND_SLOT_AGENT="$me25"; hand25="$(mine25 | tail -n 1)"; k25="$(mine25 | wc -l)"
end25
landed25 2 && [ "$hand25" != "$first25" ] && [ "$(mine25 | wc -l)" -eq "$k25" ] && why25 "$hand25-done" pushed \
  && pass "25. a place given by hand meanwhile is used, none is claimed" || fail "25. hand (rc $vrc: $v | $log25)"

start25 late LAND_SLOT_CAP_S=3; k25="$(mine25 | wc -l)"
wait_event 30 capped25 "$n25"; end25
landed25 1 && [ "$(mine25 | wc -l)" -eq "$k25" ] && ! grep -q 'in line anew' <<<"$log25" \
  && pass "25. the cap ends during the gate, the push succeeds: no new place" || fail "25. late (rc $vrc: $v | $log25)"

start25 twice; k25="$(mine25 | wc -l)"; m23 m25-twice; end25
landed25 2 && [ "$(mine25 | wc -l)" -eq "$k25" ] && ! grep -q 'in line anew' <<<"$log25" \
  && pass "25. two tries inside the cap: the one place is kept" || fail "25. twice (rc $vrc: $v | $log25)"

# fn25 <claim's age in s> <remote> <snippet> - a live or ended place (cap 60 s) of the lane, then the function on its own
fn25() {
  SNIPPET='cd "$PUSH_WT" || exit 9; _spl_push_master_slot_lib; PUSH_LANE="$(_spl_land_slot_me)" PUSH_LAND_CONC=1 max=4
    LAND_SLOT_BOX_CAPS=per-box; PUSH_SLOT_REMOTE=origin
    PUSH_SLOT_SEQ="$(LAND_SLOT_NOW=$(( $(date +%s) - AGE )) _spl_land_slot_claim "$PUSH_WT" origin "$PUSH_LANE" x)"; '"$3" \
    in_orc PUSH_WT="$O" SPOOL_BOX_TAG="fn$RANDOM" LAND_SLOT_CAP_S=60 AGE="$1" RM25="$2" 2>&1
}
claims25() { git --git-dir="$B" for-each-ref refs/land-slot/ | grep -cv -e '-done$'; }
k25="$(claims25)"  # the 1+2+3 s back-off between the three fetches is not waited
o1="$(fn25 100 "$T/none.git" 'sleep() { :; }; _spl_push_master_lock_claim "$RM25" >/dev/null; echo "rc=$?"')"
o2="$(fn25 0 "$T/none.git" 'sleep() { :; }; _spl_push_master_lock_claim "$RM25" >/dev/null; echo "rc=$?"')"
[ "$(tail -n 1 <<<"$o1")" = rc=1 ] && [ "$(tail -n 1 <<<"$o2")" = rc=0 ] && [ "$(claims25)" -eq $((k25 + 2)) ] \
  && pass "25. the remote silent: 1 for an ended place, 0 for one that holds, nothing claimed" || fail "25. silent remote ($o1 | $o2)"
o1="$(fn25 0 origin 'PUSH_SLOT_ANEW=2; _spl_push_master_lock_retries "$RM25" 9 >/dev/null; echo "max=$max"')"
o2="$(fn25 0 origin 'PUSH_SLOT_ANEW=3; _spl_push_master_lock_retries "$RM25" 9 >/dev/null; echo "max=$max"')"
[ "$(tail -n 1 <<<"$o1" | cut -d= -f2)" -ge 10 ] && [ "$(tail -n 1 <<<"$o2")" = max=4 ] \
  && pass "25. the tries grow with at most 2 new places of a run" || fail "25. bound ($o1 | $o2)"

# 26 the cost, counted in processes, never seconds (SPL-10288)
mkdir -p "$T/shim26"
printf '#!/bin/sh\necho x >>%q\nexec %q "$@"\n' "$T/dirname26" "$(command -v dirname)" >"$T/shim26/dirname"; chmod +x "$T/shim26/dirname"
cost26() { : >"$T/dirname26"; run PATH="$T/shim26:$PATH" PUSH_CMD=status "$@" >/dev/null; rc=$?; n26="$(wc -l <"$T/dirname26")"; }
cost26
[ "$rc" -eq 0 ] && [ "$n26" -le 10 ] && pass "26. a status call starts $n26 dirname (<= 10)" || fail "26. a status call starts $n26 dirname, over 10 (rc $rc): are all run files sourced again?"
cost26 IN_ORC_RUN=
[ "$rc" -eq 0 ] && [ "$n26" -gt 10 ] && pass "26. red control: every run file sourced -> $n26 dirname" || fail "26. red control (rc $rc): $n26 dirname"
[ ! -s "$MISSING26" ] && pass "26. no function is missing from the run files of IN_ORC_RUN" || fail "26. add to IN_ORC_RUN the run file of: $(sort -u "$MISSING26" | xargs)"

echo "spl-push-master: $fails failure(s)"
[ "$fails" -eq 0 ]
