#!/usr/bin/env bash
#------------------------------------------------------------------------------
# do_spl_lane_save_wip (SPL-9613): a lane's unsaved work goes to
# wip/<id>-<name> on origin and is proven there; what must not or cannot leave
# is refused with nothing pushed. Real git on scratch repos, gitleaks stubbed.
# RED CONTROL: each case names the line of the action whose loss turns it red.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
mkdir -p "$T/bin" "$T/lying" "$T/hooks"
O="$T/origin.git" W="$T/lane" REF=refs/heads/wip/c-770-SPL-9002
git init -q --bare -b master "$O"
git clone -q "$O" "$W" 2>/dev/null
gr() { git -C "$W" -c user.name=t -c user.email=t@example.com "$@"; }
: >"$W/.gitleaks.toml" # do_sec_scan refuses a tree without its config
printf 'ignored.txt\n' >"$W/.gitignore"
gr add . && gr commit -q -m base && gr push -q origin HEAD:master && gr fetch -q origin
# gitleaks: do_sec_scan's control finds a leak; a scan finds PLANTED-SECRET in
# the commits of its range
cat >"$T/bin/gitleaks" <<'EOS'
#!/usr/bin/env bash
[ "$SEC_SCAN_PHASE" = control ] && { echo "leaks found: 1"; exit 1; }
while [ $# -gt 0 ]; do case "$1" in --source) d="$2"; shift ;; --log-opts=*) o="${1#*=}" ;; esac; shift; done
# shellcheck disable=SC2086 # a git log range, split on purpose
git -C "$d" log -p $o | grep -c PLANTED-SECRET >/dev/null && { echo "leaks found: 1"; exit 1; }
exit 0
EOS
# a git whose ls-remote answers nothing: the push "worked", the remote shows no sha
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = ls-remote ] && exit 0; done\nexec %s "$@"\n' "$(command -v git)" >"$T/lying/git"
printf '#!/bin/sh\nexit 1\n' >"$T/hooks/pre-push"
chmod +x "$T/bin/gitleaks" "$T/lying/git" "$T/hooks/pre-push"

save() { SNIPPET=do_spl_lane_save_wip in_orc ID=c-770 SAVE_NAME=SPL-9002 SAVE_WORKTREE="$W" DRY_RUN=0 SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" "$@" 2>&1; }
tip() { git --git-dir="$O" rev-parse -q --verify "$REF"; }
show() { git --git-dir="$O" show "$REF" "$@"; }
# refused CASE WHY [VAR=..]: exit not 0, the reason named, the ref not moved
refused() {
  local n="$1" why="$2" was out rc; shift 2
  was="$(tip)"; out="$(save "$@")"; rc=$?
  [[ $rc -ne 0 && "$out" == *"FATAL SAVE-WIP c-770: "*"$why"* && "$(tip)" == "$was" ]] &&
    pass "$n refused, nothing pushed: $why" || fail "$n rc $rc, tip '$was' -> '$(tip)': $out"
}

echo changed >>"$W/.gitleaks.toml"; echo new >"$W/new.txt"; echo no >"$W/ignored.txt"
before="$(git -C "$W" status --porcelain) $(git -C "$W" rev-parse HEAD)"
out="$(save DRY_RUN=1)"; rc=$?
[[ $rc -eq 0 && -z "$(tip)" && "$out" == *"PLAN SAVE-WIP c-770"* ]] && pass "1 a dry run names the ref and pushes nothing" || fail "1 rc $rc: $out"

# first refusals, while the ref does not exist yet
echo PLANTED-SECRET >"$W/key.txt"; refused 2a "the secret scan found something"; rm "$W/key.txt"
refused 2b "could not run" SEC_SCAN_GITLEAKS_BIN="$T/none"
echo s >"$W/STATE-c-770.md"; refused 2c "untracked STATE-c-770.md"; rm "$W/STATE-c-770.md"
echo p >"$W/Shot.PNG"; refused 2d "untracked Shot.PNG"; rm "$W/Shot.PNG"
refused 2e "untracked new.txt" WIP_UNTRACKED_MAX_BYTES=2
touch "$W/.git/MERGE_HEAD"; refused 2f "mid-rebase or mid-merge"; rm "$W/.git/MERGE_HEAD"
gr config core.hooksPath "$T/hooks"; refused 2g "the push to origin $REF failed"; gr config --unset core.hooksPath
refused 2k "must be a byte count" WIP_UNTRACKED_MAX_BYTES=1x
refused 2h "bad id or name" SAVE_NAME=../master
refused 2i "no readable git worktree" SAVE_WORKTREE="$T/none"
refused 2j "did not answer" SAVE_REMOTE=nowhere

out="$(save)"; rc=$?
files="$(show --format='%an <%ae> %cn <%ce>' --name-only 2>&1 | paste -sd' ')"
[[ $rc -eq 0 && "$out" == *"OK SAVE-WIP c-770"* && "$files" == "t <t@example.com> t <t@example.com>  .gitleaks.toml new.txt" ]] &&
  pass "3 changed and untracked files saved, the trunk's identity, no ignored file" || fail "3 rc $rc, '$files': $out"
[[ "$(git -C "$W" status --porcelain) $(git -C "$W" rev-parse HEAD)" == "$before" ]] && pass "4 the lane's index, HEAD and files are untouched" || fail "4 worktree changed"
sha="$(tip)"; out="$(save)"; rc=$?
[[ $rc -eq 0 && -n "$sha" && "$(tip)" == "$sha" ]] && pass "5 the same work again: no new commit" || fail "5 rc $rc: $out"
echo more >>"$W/new.txt"; out="$(save)"; rc=$?
[[ $rc -eq 0 && "$(git --git-dir="$O" rev-parse "$REF^")" == "$sha" ]] && pass "6 more work: a commit on top, no force" || fail "6 rc $rc: $out"

# a clean tree with an unpushed commit: HEAD itself is pushed, under a CLAUDE.md identity
printf -- '- Commits: `A B <a.b@example.com>`, as author\n' >"$W/CLAUDE.md"
gr add . && gr commit -q -m "not pushed"; REF=refs/heads/wip/c-770-SPL-9003
out="$(save SAVE_NAME=SPL-9003)"; rc=$?
[[ $rc -eq 0 && "$(tip)" == "$(git -C "$W" rev-parse HEAD)" ]] && pass "7 an unpushed commit goes as it is" || fail "7 rc $rc: $out"
echo x >"$W/x.txt"; out="$(save SAVE_NAME=SPL-9003)"
[[ "$(show -s --format=%ae)" == a.b@example.com ]] && pass "8 the identity of CLAUDE.md's Commits line wins" || fail "8: $out"
out="$(save SAVE_NAME=SPL-9004 PATH="$T/lying:$PATH")"; rc=$?
[[ $rc -ne 0 && "$out" == *"does not show"* ]] && pass "9 a push the remote does not show is no OK" || fail "9 rc $rc: $out"
gr commit -q --amend -m amended; was="$(tip)"; out="$(save SAVE_NAME=SPL-9003)"; rc=$?
[[ $rc -ne 0 && "$out" != *"OK SAVE-WIP"* && "$(tip)" == "$was" ]] && pass "10 amended HEAD is refused, no force" || fail "10 rc $rc: $out"
REF=refs/heads/wip/c-770-SPL-9005; echo PLANTED-SECRET >"$W/s.txt"; gr add s.txt && gr commit -q -m sec
gr push -q origin HEAD:refs/heads/feature && git --git-dir="$O" update-ref -d refs/heads/feature
out="$(save SAVE_NAME=SPL-9005)"; rc=$?
[[ $rc -ne 0 && "$out" != *"OK SAVE-WIP"* && -z "$(tip)" && -n "$(git -C "$W" rev-parse -q --verify refs/remotes/origin/feature)" ]] && pass "11 deleted remote branch is scanned, local refs kept" || fail "11 rc $rc: $out"
gr checkout -q --detach origin/master && gr clean -qfd; REF=refs/heads/wip/c-770-SPL-9006
out="$(save SAVE_NAME=SPL-9006)"; rc=$?
[[ $rc -eq 0 && "$(tip)" == "$(git -C "$W" rev-parse origin/master)" ]] && pass "12 a lane whose commits are all on the remote: nothing to scan, saved" || fail "12 rc $rc: $out"

echo "spl-lane-save-wip: $fails failure(s)"
[[ $fails -eq 0 ]]
