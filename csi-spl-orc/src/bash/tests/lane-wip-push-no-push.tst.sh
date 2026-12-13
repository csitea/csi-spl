#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7844, a lane's wip push never pushes a no-push repo. On
# 2026-12-13 a watchdog restart ran do_spl_lane_wip_push in the worktree of a
# repo that is never pushed from a box and tried `git push origin wip/...`;
# it failed only for lack of a lease. The repo here is a placeholder
# (example-frw), on a throwaway bare remote whose upload-pack and
# receive-pack are wrappers that log every contact.
#   1. a repo whose dir name matches a cnf no_push_repos glob: SKIP, one log
#      line, rc 0, no wip ref, the remote never contacted (no ls-remote, no
#      push); DRY_RUN=1 says SKIP too
#   2. the box-local list (no_push_repos_file; comments, blanks, a glob on the
#      remote URL): same SKIP; the cnf key itself is read (WIP_NO_PUSH_FILE
#      unset)
#   3. control: a repo that matches no pattern still pushes its wip ref, and
#      the contact log proves the wrappers see a push
#   4. fail closed: an unreadable cnf or list file refuses (rc 1, FATAL),
#      nothing pushed, no contact
#   5. the restart's spl_ars_wip_sha: nothing and no contact for a no-push
#      repo; the sha for a normal one
#   6. the shipped cnf parses and its file token expands
# Red on master (before SPL-7844): 1, 2, 4 and 5 fail (the push is tried).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

G=(-c user.name=wip-test -c user.email=wip-test@example.com -c init.defaultBranch=master)
R="$T/spool" CL="$T/contact.log"
mkdir -p "$R"
for k in upload receive; do
  printf '#!/bin/sh\necho "%s $*" >>"%s"\nexec git-%s-pack "$@"\n' "$k" "$CL" "$k" >"$T/$k-pack"
  chmod +x "$T/$k-pack"
done

# mkrepo NAME BRANCH: a repo $T/NAME with a bare remote $T/NAME.git, a lane
# worktree $T/wt-NAME on BRANCH with a dirty edit; origin's upload-pack and
# receive-pack log every contact to $CL.
mkrepo() {
  local n="$1" b="$2"
  git "${G[@]}" init -q --bare "$T/$n.git"
  git "${G[@]}" init -q "$T/$n"
  printf 'one\n' >"$T/$n/f.txt"
  git -C "$T/$n" "${G[@]}" add f.txt && git -C "$T/$n" "${G[@]}" commit -qm base
  git -C "$T/$n" remote add origin "$T/$n.git"
  git -C "$T/$n" push -q origin master
  git -C "$T/$n" config remote.origin.uploadpack "$T/upload-pack"
  git -C "$T/$n" config remote.origin.receivepack "$T/receive-pack"
  git -C "$T/$n" worktree add -q -b "$b" "$T/wt-$n"
  git -C "$T/wt-$n" config user.name wip-test && git -C "$T/wt-$n" config user.email wip-test@example.com
  printf 'two\n' >>"$T/wt-$n/f.txt"
}
mkrepo example-frw c-902-s1-t1
mkrepo plain-repo c-903-s1-t1
: >"$CL"

C="$T/cnf.yaml" F="$T/no-push.txt"
cnf() { printf 'env:\n  box:\n    wip_push:\n      no_push_repos: [%s]\n      no_push_repos_file: %s\n' "$1" "$2" >"$C"; }
run() { SNIPPET='do_spl_lane_wip_push' IN_ORC_RUN=spl-lane-wip-push in_orc SPOOL_ROOT="$R" WIP_NO_PUSH_CNF="$C" "$@" 2>&1; }
wipref() { git --git-dir="$T/$1.git" rev-parse -q --verify "refs/heads/wip/$2" 2>/dev/null; }

# 1. the cnf glob on the repo dir name
cnf '"example-*"' "$T/absent.txt"
out="$(run ID=c-902 WIP_WORKTREE="$T/wt-example-frw" DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q "^SKIP WIP c-902: repo 'example-frw' matches a no-push pattern: nothing pushed (SPL-7844)" <<<"$out" \
  && [ "$(grep -c 'WIP c-902' <<<"$out")" -eq 1 ] && pass "1. cnf glob on the repo dir name: SKIP, one log line, rc 0" || fail "1. skip (rc $rc: $out)"
[ -z "$(wipref example-frw c-902-s1-t1)" ] && [ ! -s "$CL" ] \
  && pass "1. no wip ref, the remote never contacted" || fail "1. pushed or contacted ($(cat "$CL"))"
out="$(run ID=c-902 WIP_WORKTREE="$T/wt-example-frw" DRY_RUN=1)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP WIP c-902: .*no-push' <<<"$out" && ! grep -q '^PLAN' <<<"$out" \
  && pass "1. DRY_RUN=1 says SKIP, plans no push" || fail "1. dry run (rc $rc: $out)"

# 2. the box-local list file from the cnf key, a glob on the remote URL
printf '# box-local no-push repos\n\n  *nothing-here*\n*/example-frw.git\n' >"$F"
cnf '' "$F"
out="$(run ID=c-902 WIP_WORKTREE="$T/wt-example-frw" DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP WIP c-902: .*no-push' <<<"$out" && [ -z "$(wipref example-frw c-902-s1-t1)" ] && [ ! -s "$CL" ] \
  && pass "2. the box-local list (cnf no_push_repos_file, a URL glob): SKIP, nothing pushed, no contact" || fail "2. file list (rc $rc: $out; $(cat "$CL"))"

# 3. control: a repo no pattern matches still pushes
out="$(run ID=c-903 WIP_WORKTREE="$T/wt-plain-repo" DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^OK WIP c-903' <<<"$out" && [ -n "$(wipref plain-repo c-903-s1-t1)" ] && grep -q '^receive ' "$CL" \
  && pass "3. control: a normal repo pushes its wip ref, the contact log sees it" || fail "3. normal push (rc $rc: $out; $(cat "$CL"))"
: >"$CL"

# 4. fail closed
out="$(run ID=c-903 WIP_WORKTREE="$T/wt-plain-repo" DRY_RUN=0 WIP_NO_PUSH_CNF="$T/missing.yaml")"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^FATAL WIP c-903: cannot read the no-push repo list' <<<"$out" && [ ! -s "$CL" ] \
  && pass "4. a missing cnf: FATAL, rc 1, no contact" || fail "4. missing cnf (rc $rc: $out)"
cnf '' "$F"; chmod 000 "$F"
if [ -r "$F" ]; then pass "4. (unreadable file case skipped: running as root)"
else
  out="$(run ID=c-903 WIP_WORKTREE="$T/wt-plain-repo" DRY_RUN=0)"; rc=$?
  [ "$rc" -eq 1 ] && grep -q 'FATAL' <<<"$out" && [ ! -s "$CL" ] \
    && pass "4. an unreadable list file: FATAL, rc 1, no contact" || fail "4. unreadable file (rc $rc: $out)"
fi
chmod 644 "$F"

# 5. the restart's wip sha read
sha() { SNIPPET='spl_ars_wip_sha' IN_ORC_RUN="spl-lane-wip-push spl-agent-restart" in_orc ARS_WT="$1" WIP_NO_PUSH_CNF="$C" 2>&1; }
: >"$CL"
s5="$(sha "$T/wt-example-frw")"
[ -z "$s5" ] && [ ! -s "$CL" ] && pass "5. spl_ars_wip_sha: nothing for a no-push repo, no ls-remote" || fail "5. sha read ($s5; $(cat "$CL"))"
s5="$(sha "$T/wt-plain-repo")"
[ "$s5" = "$(wipref plain-repo c-903-s1-t1 | cut -c1-12)" ] && grep -q '^upload ' "$CL" \
  && pass "5. control: the sha of a normal repo's wip ref" || fail "5. normal sha ('$s5')"

# 6. the shipped cnf
out="$(SNIPPET='spl_lane_wip_no_push_patterns; echo "rc=$?"' IN_ORC_RUN=spl-lane-wip-push in_orc 2>&1)"
grep -qx 'rc=0' <<<"$out" && ! grep -q FATAL <<<"$out" \
  && pass "6. the shipped cnf parses, its file token expands" || fail "6. shipped cnf ($out)"

echo "lane-wip-push-no-push: ${fails} failure(s)"
[ "$fails" -eq 0 ]
