#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8451. do_spl_push_master PUSH_BRANCH=review/<x> rebases onto
# origin/review/<x> when that ref exists. When the old review head is behind
# master and the lane HEAD is already rebased on master, that rebase replays
# the master commits between them as NEW shas on top of the old review head
# and pushes them (n=1: c-976 SPL-8277 pushed 1 lane commit + 5 duplicated
# master commits). A temp bare origin: master M1..M3, review/x at an old head
# L on M1; the lane holds L' on M3. The pre-push hook is a stub that passes.
#   1. PUSH_BRANCH=review/c-999-x -> REFUSED before the rebase, naming the
#      master commits it would replay and review/c-999-x-r2; origin's
#      review/c-999-x unchanged, so `origin/master..origin/review/c-999-x`
#      lists only the lane commit, never a master commit with a new sha (the
#      RED on master: PUSHED, that range held L + M2' + M3' + L')
#   2. PUSH_BRANCH=review/c-999-x-r2 (not on origin) -> PUSHED, onto master:
#      `origin/master..origin/review/c-999-x-r2` is exactly the lane commit
#   3. control, today's path kept: a lane stacked on the review head (not on
#      master) adds a commit -> PUSHED, a fast-forward of review/c-999-y, no
#      master commit in the range
#   4. a refused -r2 names the next free suffix: review/c-999-z-r2 already on
#      origin and stale -> REFUSED names review/c-999-z-r3
#   5. failure path: origin unreachable for the master fetch (a fetch stub
#      plays the review ref's fetch) -> the check reads the local
#      origin/master, logs the failed fetch and still REFUSES; nothing pushed
#   6. control: review/c-999-v = M2 (its lane commit landed), HEAD = M3 +
#      Lv: the review head is an ancestor of HEAD -> PUSHED, a fast-forward,
#      M3 keeps its sha, the range is Lv
#   7. the review head an ancestor of HEAD through a merge of master -> the
#      rebase would linearise the merge and copy M2, M3: REFUSED
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT

B="$T/origin.git" L="$T/lane" S="$T/state"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
git -C "$L" config user.name lane; git -C "$L" config user.email "$EM"
mkdir -p "$T/hooks"; printf '#!/bin/bash\nexit 0\n' >"$T/hooks/pre-push"; chmod +x "$T/hooks/pre-push"
git -C "$L" config core.hooksPath "$T/hooks"

commit() { printf '%s\n' "$1" >"$L/$1.txt"; git -C "$L" add "$1.txt" && git -C "$L" "${G[@]}" commit -qm "$1"; }
run() { SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$S" FETCH_FRESH_MAX_AGE=0 SPOOL_ROOT="$T/spool" \
  LAND_SLOT=0 "$@" 2>&1; }
verdict() {
  local out rc
  for _ in $(seq 1 120); do
    out="$(run PUSH_CMD=status)"; rc=$?
    [ "$rc" -ne 3 ] && { printf '%s\n' "$out"; return "$rc"; }
    sleep 0.5
  done
  printf 'TIMEOUT\n%s\n' "$out"; return 9
}
# range <branch> - the subjects of origin/master..<branch> on origin, one line
range() { git --git-dir="$B" log --format=%s "master..refs/heads/$1" | tr '\n' ' ' | sed 's/ $//'; }

commit M1; git -C "$L" push -q origin HEAD:master; m1="$(git -C "$L" rev-parse HEAD)"
# review/<x> at an old head on M1, carrying the lane commit L
stale() {  # <branch> <subject> - <branch> on origin = M1 + one lane commit
  git -C "$L" switch -q --detach "$m1"; commit "$2"; git -C "$L" push -q origin "HEAD:refs/heads/$1"
}
stale review/c-999-x Lx
stale review/c-999-y Ly
stale review/c-999-z Lz
stale review/c-999-z-r2 Lz
# master moves on: M2, M3
git -C "$L" switch -q --detach "$m1"; commit M2; commit M3; git -C "$L" push -q origin HEAD:master
m3="$(git -C "$L" rev-parse HEAD)"
git -C "$L" fetch -q origin

# 1. the lane: Lx' rebased on M3 (same patch as Lx, new sha)
git -C "$L" switch -q -c lane-x "$m3"; commit Lx; sha="$(git -C "$L" rev-parse HEAD)"
before="$(git --git-dir="$B" rev-parse refs/heads/review/c-999-x)"
run PUSH_BRANCH=review/c-999-x >/dev/null; v="$(verdict)"; vrc=$?
r="$(range review/c-999-x)"
[ "$r" = "Lx" ] && pass "1. origin/master..origin/review/c-999-x lists only the lane commit: $r" \
  || fail "1. origin/master..origin/review/c-999-x = '$r' (want 'Lx'; verdict rc $vrc: $v)"
[ "$vrc" -eq 1 ] && grep -q '^REFUSED review/c-999-x is behind master: a rebase onto origin/review/c-999-x would replay 2 master commit(s) as new shas' <<<"$v" \
  && grep -q 'PUSH_BRANCH=review/c-999-x-r2' <<<"$v" && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-x)" = "$before" ] \
  && [ "$(git -C "$L" rev-parse HEAD)" = "$sha" ] \
  && pass "1. a lane rebased on master, review/c-999-x stale -> REFUSED names 2 master commits and review/c-999-x-r2; origin and HEAD unchanged" \
  || fail "1. stale review head (rc $vrc: $v | log: $(tail -n 4 "$S/log" 2>/dev/null | tr '\n' ' '))"

# 2. the named -r2 branch is new: onto master, exactly the lane commit
run PUSH_BRANCH=review/c-999-x-r2 >/dev/null; v="$(verdict)"; vrc=$?
r="$(range review/c-999-x-r2)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$r" = "Lx" ] \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$m3" ] \
  && pass "2. PUSH_BRANCH=review/c-999-x-r2 -> PUSHED $sha; origin/master..review/c-999-x-r2 = Lx; master unchanged" \
  || fail "2. -r2 (rc $vrc: $v | range '$r')"

# 3. control: a lane stacked on the review head (not rebased on master) -> today's fast-forward
git -C "$L" switch -q -c lane-y origin/review/c-999-y; commit Ly2; sha="$(git -C "$L" rev-parse HEAD)"
old="$(git --git-dir="$B" rev-parse refs/heads/review/c-999-y)"
run PUSH_BRANCH=review/c-999-y >/dev/null; v="$(verdict)"; vrc=$?
r="$(range review/c-999-y)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$r" = "Ly2 Ly" ] \
  && git --git-dir="$B" merge-base --is-ancestor "$old" "$sha" \
  && pass "3. control: a lane stacked on review/c-999-y -> PUSHED, a fast-forward, range = Ly2 Ly" \
  || fail "3. stacked (rc $vrc: $v | range '$r')"

# 4. the next free suffix: review/c-999-z-r2 is taken -> the refusal names -r3
git -C "$L" switch -q -c lane-z "$m3"; commit Lz
run PUSH_BRANCH=review/c-999-z-r2 >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q '^REFUSED review/c-999-z-r2 is behind master' <<<"$v" && grep -q 'PUSH_BRANCH=review/c-999-z-r3' <<<"$v" \
  && pass "4. review/c-999-z-r2 stale -> REFUSED names review/c-999-z-r3" \
  || fail "4. next suffix (rc $vrc: $v)"

# 5. the master fetch fails: the local ref still catches the copy
git -C "$L" switch -q lane-x
printf '#!/bin/bash\nexit 0\n' >"$T/fetch-ok.sh"
git -C "$L" remote set-url origin "$T/gone.git"
run PUSH_BRANCH=review/c-999-x PUSH_FETCH_SCRIPT="$T/fetch-ok.sh" >/dev/null; v="$(verdict)"; vrc=$?
git -C "$L" remote set-url origin "$B"
[ "$vrc" -eq 1 ] && grep -q '^REFUSED review/c-999-x is behind master' <<<"$v" \
  && grep -q 'fetch of origin/master failed: the stale-review check reads the local ref' "$S/log" \
  && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-x)" = "$before" ] \
  && pass "5. the master fetch fails -> logged, the local origin/master still REFUSES, origin unchanged" \
  || fail "5. fetch fails (rc $vrc: $v | log: $(tail -n 4 "$S/log" 2>/dev/null | tr '\n' ' '))"

# 6. control: review/c-999-v = M2 (its lane commit landed on master), HEAD = M3 + Lv:
#    the review head is an ancestor of HEAD, no merge -> a fast-forward, M3 not copied
git -C "$L" fetch -q origin; m2="$(git -C "$L" rev-parse origin/master~1)"
git -C "$L" push -q origin "$m2:refs/heads/review/c-999-v"
git -C "$L" switch -q -c lane-v "$m3"; commit Lv; sha="$(git -C "$L" rev-parse HEAD)"
run PUSH_BRANCH=review/c-999-v >/dev/null; v="$(verdict)"; vrc=$?
r="$(range review/c-999-v)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ "$r" = "Lv" ] \
  && pass "6. control: the review head (M2) an ancestor of HEAD, no merge -> PUSHED, a fast-forward, range = Lv" \
  || fail "6. ancestor (rc $vrc: $v | range '$r')"

# 7. the review head an ancestor of HEAD through a merge of master -> the rebase would copy M2, M3
git -C "$L" switch -q -c lane-w origin/review/c-999-y
git -C "$L" "${G[@]}" merge -q --no-edit origin/master
before="$(git --git-dir="$B" rev-parse refs/heads/review/c-999-y)"
run PUSH_BRANCH=review/c-999-y >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q '^REFUSED review/c-999-y is behind master: .* would replay 2 master commit(s)' <<<"$v" \
  && [ "$(git --git-dir="$B" rev-parse refs/heads/review/c-999-y)" = "$before" ] \
  && pass "7. master merged into a lane on review/c-999-y -> REFUSED (the rebase would linearise it), origin unchanged" \
  || fail "7. merge (rc $vrc: $v | log: $(tail -n 4 "$S/log" 2>/dev/null | tr '\n' ' '))"

echo "spl-push-master-review-stale: $fails failure(s)"
[ "$fails" -eq 0 ]
