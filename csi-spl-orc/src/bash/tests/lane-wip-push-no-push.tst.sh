#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7844, no automatic backup push sends a no-push repo away. On
# 2026-12-13 a restart tried `git push origin wip/...` in one and failed only
# for lack of a lease. The repo here is a placeholder (example-frw) on a bare
# remote whose upload-pack and receive-pack log every contact.
#   1. a cnf glob on the repo dir name: SKIP, one line, rc 0, no contact
#   2. the box-local list file, a glob on the remote URL: same
#   3. control: a normal repo still pushes, and the log sees it
#   4. fail closed: no cnf, no list in it, an unreadable or a missing file
#   5. the restart and rotation step, the watchdog fence, the task-cap sha read
#   6. the shipped cnf parses
#   7. one pattern matches every form a remote can have, and no other repo
#   8. the other backup pushers refuse; preempt and pause never call it saved
#   9. review round 1: W1 a query, #fragment, doubled slash or blanks; W2 every
#      remote resolved (insteadOf, pushInsteadOf, an opaque alias); W3 a
#      pattern that matched under part 1 still matches. Red on part 2: 13.
# Red on master: 1, 2, 4, 5, 6, 7 and 8 (the push is tried).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset WIP_NO_PUSH_FILE # the cnf names the file here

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
printf 'env: {box: {wip_push: {no_push_repos: "example-frw"}}}\n' >"$T/scalar.yaml"
cnf '' "$T/absent.txt"; bad=""
for c in "$T/scalar.yaml" "$C"; do
  out="$(run ID=c-903 WIP_WORKTREE="$T/wt-plain-repo" DRY_RUN=0 WIP_NO_PUSH_CNF="$c")"; rc=$?
  [ "$rc" -eq 1 ] && grep -q '^FATAL WIP c-903: .*nothing pushed (SPL-7844)' <<<"$out" && [ ! -s "$CL" ] || bad+=" ${c##*/}: rc $rc: $out"
done
[ -z "$bad" ] && pass "4. a no_push_repos that is no list, a missing list file: FATAL, rc 1, no contact" || fail "4.$bad"
out="$(SNIPPET='spl_lane_wip_no_push_match "$PROJ_PATH"; echo "rc=$?"' IN_ORC_RUN=spl-lane-wip-push in_orc WIP_NO_PUSH_CNF="$C" 2>&1)"
[ "$out" = rc=1 ] && pass "4. a missing list file: this code's own repo is still backed up" || fail "4. own repo ($out)"
cnf '' "$F"

# 5. the restart / rotation step (spl_ars_wip), the watchdog fence, the sha read
step() { SNIPPET='spl_peer_rlog() { shift; echo "$*"; }; spl_ars_wip "$ID" r1' IN_ORC_RUN="spl-lane-wip-push spl-agent-restart" in_orc SPOOL_ROOT="$R" WIP_NO_PUSH_CNF="$C" ID="$1" ARS_WT="$2" 2>&1; }
fence() { SNIPPET='spl_wd_fence_wip "$ID"' IN_ORC_RUN=spl-watchdog in_orc SPOOL_ROOT="$R" WIP_NO_PUSH_CNF="$C" WIP_WORKTREE="$2" ID="$1" WD_DIR="$T" ROTATE_RUN="$PROJ_ROOT/run" 2>&1; }
: >"$CL"; rm -f "$R"/c-90[23]/lifetime/wip.last
out="$(step c-902 "$T/wt-example-frw")"; o2="$(fence c-902 "$T/wt-example-frw")"; rc=$?
grep -q '^RS-WIP OK SKIP WIP c-902: .*no-push' <<<"$out" && [ "$rc" -eq 0 ] && grep -q 'SKIP WIP c-902: .*no-push' "$T/fence.c-902.out" && [ ! -s "$CL" ] \
  && pass "5. restart, rotation and fence: a no-push repo is skipped, no contact" || fail "5. skip ($out; fence rc $rc $o2 $(tail -3 "$T/fence.c-902.out"); $(cat "$CL"))"
out="$(step c-903 "$T/wt-plain-repo")"; echo three >>"$T/wt-plain-repo/f.txt"; o2="$(fence c-903 "$T/wt-plain-repo")"; rc=$?
grep -q '^RS-WIP OK OK WIP c-903' <<<"$out" && [ "$rc" -eq 0 ] && grep -q 'OK WIP c-903' "$T/fence.c-903.out" && [ "$(grep -c '^receive ' "$CL")" -eq 2 ] \
  && pass "5. control: both still push a normal repo" || fail "5. push ($out; fence rc $rc $o2 $(tail -3 "$T/fence.c-903.out"); $(cat "$CL"))"
sha() { SNIPPET='spl_ars_wip_sha' IN_ORC_RUN="spl-lane-wip-push spl-agent-restart" in_orc ARS_WT="$1" WIP_NO_PUSH_CNF="$C" 2>&1; }
: >"$CL"
s5="$(sha "$T/wt-example-frw")"
[ -z "$s5" ] && [ ! -s "$CL" ] && pass "5. spl_ars_wip_sha: nothing for a no-push repo, no ls-remote" || fail "5. sha read ($s5; $(cat "$CL"))"
s5="$(sha "$T/wt-plain-repo")"
[ "$s5" = "$(wipref plain-repo c-903-s1-t1 | cut -c1-12)" ] && grep -q '^upload ' "$CL" \
  && pass "5. control: the sha of a normal repo's wip ref" || fail "5. normal sha ('$s5')"

# 6. the shipped cnf
out="$(SNIPPET='spl_lane_wip_no_push_patterns; echo "rc=$?"' IN_ORC_RUN=spl-lane-wip-push in_orc 2>&1)"
grep -qxE 'rc=[03]' <<<"$out" && ! grep -q FATAL <<<"$out" \
  && pass "6. the shipped cnf parses, its file token expands" || fail "6. shipped cnf ($out)"

# 7. every form of the remote, whichever form the list names (the dir is `work`)
git "${G[@]}" init -q "$T/work"
match() { # PATTERN: each `remote.<name>.<key>=<url>` line of stdin -> its rc
  printf '%s\n' "$1" >"$F"
  SNIPPET='while IFS="=" read -r k u; do git -C "$W" config "$k" "$u"; rc=0; spl_lane_wip_no_push_match "$W" || rc=$?; echo "$rc $k $u"; git -C "$W" config --unset "$k"; git -C "$W" config remote.origin.url /srv/mirror; done' \
    IN_ORC_RUN=spl-lane-wip-push in_orc W="$T/work" WIP_NO_PUSH_CNF="$C" 2>&1
}
H=h.example.com bad=""
for p in example-frw 'o/example-*' "*/example-frw.git" "git@$H:o/example-frw.git" "https://$H/o/example-frw"; do
  out="$(printf 'remote.origin.%s\n' "url=https://$H/o/example-frw.git" "url=https://$H/o/Example-FRW/" "url=git@$H:o/example-frw.git" \
    "url=$H:o/example-frw" "url=ssh://git@$H:22/o/example-frw" "pushurl=https://u@$H:8443/o/example-frw.git" | match "$p")"
  [ "$(grep -c '^0 ' <<<"$out")" -eq 6 ] || bad+=" [$p: $out]"
done
[ -z "$bad" ] && pass "7. 5 spellings of the pattern match 6 forms of the remote, a push-only URL too" || fail "7.$bad"
out="$(printf 'remote.origin.url=%s\n' "https://$H/o/example-frw2.git" "https://$H/o/my-example-frw" "https://$H/example-frw/other" | match example-frw)"
[ "$(grep -c '^1 ' <<<"$out")" -eq 3 ] && pass "7. a longer name or the owner part is no match" || fail "7. over-match ($out)"

# 9. round 1 of the review (W1, W2, W3): each form is its own line
n9=0
one() { # NAME PATTERN SETUP: in a fresh repo $W after SETUP, rc 0 expected
  local o; n9=$((n9 + 1)); printf '%s\n' "$2" >"$F"; git "${G[@]}" init -q "$T/w9-$n9"
  o="$(SNIPPET="git -C \"\$W\" config remote.origin.url /srv/mirror; $3"'; rc=0; spl_lane_wip_no_push_match "$W" || rc=$?; echo "rc=$rc"' \
    IN_ORC_RUN=spl-lane-wip-push in_orc W="$T/w9-$n9" WIP_NO_PUSH_CNF="$C" 2>&1)"
  [ "$o" = rc=0 ] && pass "9. $1" || fail "9. $1 (pattern '$2': $o)"
}
o_url() { printf 'git -C "$W" config remote.origin.url %q' "$1"; }
for u in "https://$H/o/example-frw.git?foo=1" "https://$H/o//example-frw.git" " ssh://git@$H:22/o/example-frw.git" \
  "https://$H/o/example-frw.git " "https://$H/o/example-frw.git#top"; do
  one "W1: the remote '$u' is recognised" "https://$H/o/example-frw" "$(o_url "$u")"
done
one "W1: a pattern with blanks around it matches" "  o/example-frw.git  " "$(o_url "https://$H/o/example-frw.git")"
one "W2: another remote's insteadOf alias is resolved" example-frw \
  "git -C \"\$W\" remote add other alias:safe; git -C \"\$W\" config url.https://$H/o/example-frw.git.insteadOf alias:safe"
one "W2: an opaque alias (alias:) of another remote is resolved" example-frw \
  "git -C \"\$W\" remote add other alias:; git -C \"\$W\" config url.git@$H:o/example-frw.git.insteadOf alias:"
one "W2: another remote's pushInsteadOf alias is resolved" example-frw \
  "git -C \"\$W\" remote add other push:safe; git -C \"\$W\" config url.ssh://git@$H/o/example-frw.pushInsteadOf push:safe"
for pu in "*/example-frw.git*|https://$H:8443/o/example-frw.git" "*$H:8443*|https://$H:8443/o/example-frw.git" \
  "https://$H:*/o/example-frw|https://$H:8443/o/example-frw" "*://$H/o/example-frw*|https://$H/o/example-frw.git" \
  "*://$H/o/example-frw|https://$H/o/example-frw"; do
  one "W3: '${pu%%|*}' still matches '${pu#*|}', as in part 1" "${pu%%|*}" "$(o_url "${pu#*|}")"
done
out="$(printf 'remote.origin.url=%s\n' "https://$H/o/csi-spl.git" "https://$H/o/example-frw-two.git?x=1" "https://$H/other/example-frw2" | match 'o/example-frw')"
[ "$(grep -c '^1 ' <<<"$out")" -eq 3 ] && pass "9. control: csi-spl, a longer name with a query, another repo are no match" || fail "9. over-match ($out)"

# 8. the other pushers and the callers that close a lane once its work is saved
printf 'example-frw\n' >"$F"; : >"$CL"; bad=""
for a in do_spl_lane_save_wip do_spl_lane_handover_wip; do
  out="$(SNIPPET=$a in_orc SPOOL_ROOT="$R" WIP_NO_PUSH_CNF="$C" ID=c-902 SAVE_NAME=SPL-1 SAVE_WORKTREE="$T/wt-example-frw" WIP_WORKTREE="$T/wt-example-frw" DRY_RUN=0 2>&1)"; rc=$?
  [ "$rc" -eq 1 ] && grep -q "FATAL .*no-push pattern (SPL-7844)" <<<"$out" && [ ! -s "$CL" ] || bad+=" [$a rc $rc: $out]"
done
[ -z "$bad" ] && pass "8. save-wip and handover-wip refuse, no contact" || fail "8.$bad"
out="$(SNIPPET='spl_lane_preempt_send() { echo "SENT $*"; }; spl_lane_preempt_pause ask12345 c-902 "{}"; echo "rc=$? $PREEMPT_WHY"' in_orc SPOOL_ROOT="$R" WIP_NO_PUSH_CNF="$C" WIP_WORKTREE="$T/wt-example-frw" 2>&1)"
grep -q "^rc=1 its work cannot go to a wip ref: .*SPL-7844" <<<"$out" && ! grep -q SENT <<<"$out" && pass "8. preempt takes no such lane" || fail "8. preempt ($out)"
run ID=c-902 WIP_WORKTREE="$T/wt-example-frw" DRY_RUN=0 >"$T/skip.out"; printf '#!/bin/sh\ncat "%s"\n' "$T/skip.out" >"$T/run.sh"; chmod +x "$T/run.sh"
out="$(SNIPPET='spl_archived_seat_worktree() { echo "$W"; }; spl_paused_seat_wip "$SPOOL_ROOT" c-902; echo "rc=$?"' in_orc W="$T/wt-example-frw" SPOOL_ROOT="$R" PAUSED_SEATS_RUN="$T/run.sh" 2>&1)"
[ "$out" = rc=1 ] && pass "8. a paused seat gets no wip ref for a skipped push" || fail "8. paused ($out)"

echo "lane-wip-push-no-push: ${fails} failure(s)"
[ "$fails" -eq 0 ]
