#!/usr/bin/env bash
# test-pre-push-rebased.sh (SPL-9517) -- the pre-push hook REFUSES a branch
# push that does not hold origin/master (owner t1 91e93445 msg eede29f4). Real
# `git push` into a bare temp remote with the hook as core.hooksPath; the
# fixture tree carries pre-push-rebased.inc.sh and pre-push-own-branch.inc.sh at
# their spool path (the hook sources them from the pushing tree) and no csi-spl-iac/run, so the gate itself
# fail-opens and only this part decides.
#   1. a branch 1 commit behind master             -> REFUSED, one line, remote unchanged
#   2. the same after git rebase origin/master     -> passes
#   3. a branch level with master                  -> passes
#   4. a delete and a tag push (both behind)       -> pass
#   5. wip/* behind master                         -> passes (the watchdog's backup)
#   6. a sha already on master to a new branch     -> passes
#   7. SPL_PREPUSH_OVERRIDE=1 on a behind branch   -> still REFUSED
#   8. the fetch fails                             -> REFUSED (fail closed)
#   9. SPL_PREPUSH_BEHIND_GO=<owner msg id>        -> passes, printed and logged; also on 8
#  10. SPL_PREPUSH_BEHIND_GO=<not an id>           -> REFUSED
#  11. CONTROL: the hook without the part lets case 1 through
#  12. a rewrite from a lane worktree (named c-901), owner msg 1e08fba6:
#      its own review/c-901-* with --force-with-lease=<b>:<sha> -> passes,
#      logged; a wrong expected sha -> git refuses (stale info); another
#      lane's review/c-902-*, a branch no lane owns, master by full ref ->
#      REFUSED; the same rewrite from a tree that is not a lane's -> not asked
# PPR_HOOK=<path> runs the cases against another hook (origin/master's, for the red).
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_PREPUSH_BEHIND_GO SPL_PREPUSH_OVERRIDE SPL_PREPUSH_BEHIND_TIMEOUT 2>/dev/null || true
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="${PPR_HOOK:-$(cd "$HERE/../hooks" && pwd)/pre-push}"
LIB="$(cd "$HERE/../lib" && pwd)/pre-push-rebased.inc.sh"
REL="csi-spl-orc/src/bash/features/spawn-agents/lib/pre-push-rebased.inc.sh"

fails=0
pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1 ${2:+:: $2}"; fails=$((fails + 1)); }
eq()   { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }
has()  { grep -qE -- "$2" "$3" && pass "$1" || fail "$1" "no /$2/ in: $(cat "$3")"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
export SPL_PREPUSH_LOG_DIR="$ROOT/log"
NEW="$ROOT/hooks-new"; OLD="$ROOT/hooks-old"; mkdir -p "$NEW" "$OLD"
install -m 0755 "$HOOK" "$NEW/pre-push"
sed '/^# Rebased on master (SPL-9517/,/^fi$/d' "$HOOK" >"$OLD/pre-push"; chmod +x "$OLD/pre-push"
grep -q ppr_behind_check "$OLD/pre-push" && fail "control hook still calls the part" || pass "control hook has no part"

git init -q --bare "$ROOT/remote.git"
A="$ROOT/a"; git clone -q "$ROOT/remote.git" "$A" 2>/dev/null
git -C "$A" checkout -q -b master
mkdir -p "$A/$(dirname "$REL")"; cp "$LIB" "$A/$REL"; cp "${LIB%/*}/pre-push-own-branch.inc.sh" "$A/${REL%/*}/"; git -C "$A" add "${REL%/*}"
c() { git -C "$1" commit -q --allow-empty -m "$2"; }
c "$A" c1; git -C "$A" push -q origin master 2>/dev/null
push() {  # <hooksdir> [env...] -- <push args...>
  local hd="$1"; shift; local e=(); while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
  env "${e[@]}" git -C "$A" -c core.hooksPath="$hd" push -q origin "$@" 2>"$ROOT/err"
}
rtip() { git -C "$ROOT/remote.git" rev-parse -q --verify "$1" 2>/dev/null; }

# a feature branch off c1, then master moves on by one commit (landed elsewhere)
git -C "$A" checkout -q -b review/c-901-x; c "$A" f1
B="$ROOT/b"; git clone -q "$ROOT/remote.git" "$B" 2>/dev/null; c "$B" m2; git -C "$B" push -q origin master 2>/dev/null

# 1. behind by 1 (A has not fetched m2: the hook's own fetch must find it)
push "$NEW" -- review/c-901-x; eq "1. a branch 1 commit behind master -> refused" 1 "$(( $? != 0 ))"
has "1. ... one line: how far behind and the command" 'REFUSED -- behind origin/master: review/c-901-x \([0-9a-f]{12}\) is 1 commit\(s\) behind origin/master .*git fetch origin && git rebase origin/master.*--force-with-lease=review/c-901-x:<the sha origin has>' "$ROOT/err"
eq "1. ... exactly one pre-push line" 1 "$(grep -c '^pre-push:' "$ROOT/err")"
eq "1. ... remote has no such branch" "" "$(rtip review/c-901-x)"
has "1. ... logged" 'REFUSE behind-master refs/heads/review/c-901-x .* behind=1' "$SPL_PREPUSH_LOG_DIR/pre-push.log"

# 2. after the rebase
git -C "$A" fetch -q origin; git -C "$A" rebase -q origin/master 2>/dev/null
push "$NEW" -- review/c-901-x; eq "2. after git rebase origin/master -> exit 0" 0 "$?"
eq "2. ... remote moved" "$(git -C "$A" rev-parse HEAD)" "$(rtip review/c-901-x)"

# 3. level with master
git -C "$A" checkout -q -b c-901-level origin/master
push "$NEW" -- c-901-level; eq "3. a branch level with master -> exit 0" 0 "$?"

# master moves again; review/c-901-x on the remote is now behind
c "$B" m3; git -C "$B" push -q origin master 2>/dev/null
git -C "$A" checkout -q review/c-901-x; c "$A" f2
# 4. delete and tag
push "$NEW" -- --delete c-901-level; eq "4. a delete push -> exit 0" 0 "$?"
eq "4. ... deleted" "" "$(rtip c-901-level)"
git -C "$A" tag t1 HEAD
push "$NEW" -- refs/tags/t1; eq "4. a tag push of a behind sha -> exit 0" 0 "$?"
has "4. ... both named in the log" 'PASS behind-master refs/tags/t1 -- tag' "$SPL_PREPUSH_LOG_DIR/pre-push.log"

# 5. wip
push "$NEW" -- HEAD:refs/heads/wip/c-901-x; eq "5. wip/* behind master -> exit 0" 0 "$?"

# 6. a sha already on master
push "$NEW" -- "$(git -C "$A" rev-parse origin/master~1):refs/heads/c-901-old"; eq "6. a sha already on master -> exit 0" 0 "$?"

# 7. the override does not skip it
push "$NEW" SPL_PREPUSH_OVERRIDE=1 -- review/c-901-x; eq "7. SPL_PREPUSH_OVERRIDE=1 behind -> still refused" 1 "$(( $? != 0 ))"
has "7. ... by this part" 'behind origin/master: review/c-901-x' "$ROOT/err"

# 8. the fetch fails: a timeout on PATH that fails every call
mkdir -p "$ROOT/bin"; printf '#!/bin/sh\nexit 124\n' >"$ROOT/bin/timeout"; chmod +x "$ROOT/bin/timeout"
push "$NEW" PATH="$ROOT/bin:$PATH" -- review/c-901-x; eq "8. the fetch fails -> refused" 1 "$(( $? != 0 ))"
has "8. ... fail closed, said" 'cannot tell, the fetch of origin master failed \(fail closed\)' "$ROOT/err"

# 9. the owner's go
GO=eede29f4-ee23-4fc0-93ee-f34621088415
push "$NEW" SPL_PREPUSH_BEHIND_GO=$GO -- review/c-901-x; eq "9. SPL_PREPUSH_BEHIND_GO=<msg id> behind -> exit 0" 0 "$?"
has "9. ... printed" "PASS -- review/c-901-x: [0-9]+ commit\\(s\\) behind origin/master; pushed on the owner's go $GO" "$ROOT/err"
has "9. ... logged" "OWNER-GO behind-master refs/heads/review/c-901-x .* go=$GO" "$SPL_PREPUSH_LOG_DIR/pre-push.log"
c "$A" f3
push "$NEW" PATH="$ROOT/bin:$PATH" SPL_PREPUSH_BEHIND_GO=eede29f4 -- review/c-901-x; eq "9. ... also on a failed fetch -> exit 0" 0 "$?"
has "9. ... said" 'the fetch of origin master failed; pushed on the owner.s go eede29f4' "$ROOT/err"

# 10. not a message id
c "$A" f4
push "$NEW" SPL_PREPUSH_BEHIND_GO=yes -- review/c-901-x; eq "10. SPL_PREPUSH_BEHIND_GO=yes -> refused" 1 "$(( $? != 0 ))"
has "10. ... said" "SPL_PREPUSH_BEHIND_GO='yes' is not an owner message id" "$ROOT/err"

# 11. CONTROL: without the part, case 1's shape goes through
git -C "$A" checkout -q -b c-901-ctl origin/master~2; c "$A" g1
push "$OLD" -- c-901-ctl; eq "11. CONTROL: the hook without the part lets a behind branch through" 0 "$?"
push "$NEW" -- HEAD:refs/heads/c-901-ctl2; eq "11. ... and with it the same sha is refused" 1 "$(( $? != 0 ))"

# 12. rewrites from a lane worktree
W="$ROOT/wt/c-901"; mkdir -p "$ROOT/wt"
git -C "$A" fetch -q origin
git -C "$A" worktree add -q -b c-901-lane "$W" origin/master 2>/dev/null
wpush() { local e=(); while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
  env "${e[@]}" git -C "$W" -c core.hooksPath="$NEW" push -q origin "$@" 2>"$ROOT/err"; }
c "$W" w1; wpush -- HEAD:refs/heads/review/c-901-w HEAD:refs/heads/review/c-902-w HEAD:refs/heads/feat-w
old="$(rtip review/c-901-w)"
git -C "$W" reset -q --hard origin/master; c "$W" w1-rewritten
wpush -- "--force-with-lease=review/c-901-w:$old" HEAD:refs/heads/review/c-901-w; eq "12. its own review/c-901-w, lease with sha -> exit 0" 0 "$?"
eq "12. ... rewritten" "$(git -C "$W" rev-parse HEAD)" "$(rtip review/c-901-w)"
has "12. ... logged as its own" "PASS rewrite refs/heads/review/c-901-w .* c-901's own branch" "$SPL_PREPUSH_LOG_DIR/pre-push.log"
c "$W" w2
wpush -- "--force-with-lease=review/c-901-w:$old" HEAD~2:refs/heads/review/c-901-w; eq "12. a wrong expected sha -> refused by git" 1 "$(( $? != 0 ))"
has "12. ... stale info" 'stale info' "$ROOT/err"
for b in review/c-902-w feat-w; do
  before="$(rtip "$b")"
  wpush -- "--force-with-lease=$b:$before" HEAD:refs/heads/$b; eq "12. $b (not c-901's) rewritten -> refused" 1 "$(( $? != 0 ))"
  has "12. ... by the hook" "REFUSED -- this push rewrites $b .* is not c-901's own branch" "$ROOT/err"
  eq "12. ... remote unchanged" "$before" "$(rtip "$b")"
done
before="$(rtip master)"
git -C "$W" fetch -q origin; wpush -- "--force-with-lease=refs/heads/master:$before" "$before~1:refs/heads/master"; eq "12. master by full ref, leased -> refused" 1 "$(( $? != 0 ))"
eq "12. ... master unchanged" "$before" "$(rtip master)"
git -C "$A" checkout -q -B c-ctl12 "$(git -C "$W" rev-parse HEAD)"
push "$NEW" -- --force HEAD:refs/heads/feat-w; eq "12. the same rewrite from a tree that is no lane's -> not asked, exit 0" 0 "$?"

echo "-- test-pre-push-rebased.sh: $fails failed"
[ "$fails" -eq 0 ]
