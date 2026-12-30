#!/usr/bin/env bash
# Purpose: home-review-scratch-sweep.sh on a throwaway home in a mktemp dir (a
# bare origin, a main clone, real git, no network), the lane map a fixture:
#   - the refusals: a bad DRY_RUN, a bad HOME_SCRATCH_AGE_H, a repo that is
#     no checkout, an origin ls-remote cannot read
#   - planned: a clone on an origin review branch (on-origin), a clone whose
#     one unpushed commit has a patch-id twin on origin's master
#     (patch-equal:1), a clone of the main repo whose copied branch and tag
#     hold a commit only the main repo has, a linked worktree of the main repo, a Go cache with a
#     read-only dir, a clone under the second root (~/tmp); a dir with no git
#     repo only with HOME_SCRATCH_NOGIT=1
#   - KEEP: unpushed, dirty (an untracked file), stash, locked, in-use (a
#     process cwd), live-owner (an id in the name is a live lane, or a
#     registry.tsv row, written g502 or c-501), recent (a fresh .git/index
#     alone is no activity), no-git; owner-unknown
#     for all when the hub did not answer; a name that is no scratch: no line
#   - the dry run removes nothing and leaves every mtime old; DRY_RUN=0
#     removes the planned dirs (the worktree through git worktree remove)
#     and keeps every kept one
#   - R7 a-092 W1..W6: adjacent ids (c060-a092) and o/u ids are live-owner;
#     loose files beside a clean clone keep the wrapper dir; an unreadable
#     subdir keeps the dir; a symlinked .git is kept, a relative gitdir: is
#     a linked worktree; roots with a trailing slash or under a symlinked
#     ancestor are canonical; a read-only ignored dir in a linked worktree
#     is removed whole
#   - SPL-7248 F1..F6: a container (rv-box) keeps its line and each child is
#     judged (F1); a clean host of a dirty linked worktree, a lender of
#     alternates and a host of a worktree outside the link roots are KEEP
#     host-of (F2); a tpl-gen sub-clone is checked against its own origin
#     (F3); a snapshot repo whose files equal an origin commit and a
#     deletion-only clone and worktree are planned, a differing snapshot is
#     kept (F4); a worktree whose admin dir is gone is planned when its files
#     equal an origin commit, else kept (F5); MB counts an inode hard-linked
#     from outside 0 times and one linked twice inside once (F6)
#   - SPL-7288 (R7 N1 of SPL-7248): the link roots default to the scan roots
#     plus the temp dirs and the lane worktree root: a lender whose borrower
#     sits under a temp dir, or under the lane worktree root, outside the scan
#     roots is KEEP host-of; an explicit HOME_SCRATCH_LINK_ROOTS still wins
#     (the probe's narrow list plans the lender); a missing root is skipped;
#     a root nested in another is walked once, unless it is on another
#     device (W1, R7 c-849: -xdev never enters that mount)
#   - SPL-10161: the lane worktree roots cannot be known (a bad or unreadable
#     box.env, a missing or broken paths library, no root dir): exit 2, one
#     REFUSE line on stderr, the copy a lane borrows from still there; no
#     box.env is fine; a borrower in a dir this user cannot read is found
#     through sudo; an unread registry.tsv or packed-refs keeps the dir
#   - red controls: with each keep check cut from a copy of the script, the
#     dir it guarded is planned (W6: the worktree removal fails half way)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/home-review-scratch-sweep.sh"
T="$(mktemp -d)"
trap 'kill "${hp:-}" "${hp2:-}" "${hp3:-}" ${cpids[*]:-} 2>/dev/null; chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
bash -n "$SCRIPT" || { echo "FAIL bash -n"; exit 1; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
# SPL-10231: no auto maintenance. git 2.5x leaves one running, detached, after
# each commit and fetch; its worktree prune can drop the admin dir of a
# `git worktree add` that is half way (2 of 12000 adds lost on git 2.56.1), and
# q hid the error: the fixture had no review-wt. A git that fails is noted
printf '[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n' >"$T/gitconfig"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
q() { local e; e="$(git -C "$@" 2>&1)" || { echo "git -C $*: $e" >>"$T/git.err"; return 1; }; }
commit() { echo "$3" >"$1/$2"; q "$1" add "$2"; q "$1" commit -m "$2 $3"; }
clone() { q "$T" clone -q "$T/origin.git" "$1"; [[ -n "${2:-}" ]] && q "$1" switch "$2"; return 0; }

# SPL-10231: the sweeps below run side by side on one home, and each reads the
# cwd and fds of every process: the git of one inside rv-snap made it "in-use"
# for another. run marks each sweep (SWEEP_OF_TEST, inherited by all it starts)
# and hands it this find, which leaves marked processes out of the /proc scan
# (one with no environ is ending or in an exec; the holders above have one).
# The script is not touched; any other process still counts
export SWEEP_TEST_DIR="${T##*/}"
find() {
  [[ "$1" == /proc && -z "${SWEEP_SEES_ALL:-}" ]] || { command find "$@"; return; }
  local at to
  command find "${@:1:$#-1}" '%p %l\n' | while read -r at to; do
    if [[ "$to" == *"/$SWEEP_TEST_DIR/"* ]]; then
      at="${at#/proc/}"; at="$(tr '\0' '\n' 2>/dev/null <"/proc/${at%%/*}/environ")"
      [[ -n "$at" && $'\n'"$at" != *$'\n'SWEEP_OF_TEST=* ]] || continue
    fi
    printf '%s\n' "$to"
  done
}
export -f find

git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/main" 2>/dev/null
M="$T/main" H="$T/home"; mkdir -p "$H/tmp" "$H/scratch"
commit "$M" base 1; q "$M" push origin master
q "$M" switch -c review/a; commit "$M" ra 1; q "$M" push origin review/a; q "$M" switch master; q "$M" fetch origin

clone "$H/rv-c100" review/a
clone "$H/rev-patch"; commit "$H/rev-patch" pp 1
commit "$M" other 1; q "$M" fetch "$H/rev-patch" HEAD; q "$M" cherry-pick FETCH_HEAD; q "$M" push origin master; q "$M" fetch origin
q "$M" worktree add --detach "$H/review-wt" origin/review/a
mkdir -p "$H/g-600-gocache/mod/x@v1"; echo c >"$H/g-600-gocache/mod/x@v1/f"; chmod 555 "$H/g-600-gocache/mod/x@v1"
clone "$H/tmp/g-700-review" review/a
clone "$H/scratch/rv-s1" review/a
clone "$H/rv-unpushed"; commit "$H/rv-unpushed" pu 1
clone "$H/rv-dirty"; echo x >"$H/rv-dirty/untracked"
clone "$H/rv-stash"; echo y >>"$H/rv-stash/base"; q "$H/rv-stash" stash
q "$M" worktree add --detach "$H/rv-locked" origin/review/a; q "$M" worktree lock "$H/rv-locked"
clone "$H/c-501-review" review/a
clone "$H/g502-rev" review/a
clone "$H/rv-held" review/a
clone "$H/tmp/rv-held2" review/a
clone "$H/rv-recent" review/a
mkdir -p "$H/rv-nogit"; echo log >"$H/rv-nogit/run.log"
clone "$H/go" review/a
q "$M" switch -c lane-x; commit "$M" lx 1; q "$M" tag t-local; q "$M" switch master
git clone -q "$M" "$H/rv-from-main" 2>/dev/null
# R7 a-092 W1..W6
clone "$H/c060-a092-review" review/a
clone "$H/rv-o123" review/a
mkdir -p "$H/rv-wrap"; clone "$H/rv-wrap/clean" review/a; echo notes >"$H/rv-wrap/notes.md"
mkdir -p "$H/rv-unread"; clone "$H/rv-unread/clean" review/a; mkdir -p "$H/rv-unread/hidden"; echo s >"$H/rv-unread/hidden/secret"
clone "$H/rv-symgit" review/a; mv "$H/rv-symgit/.git" "$T/extgit"; ln -s "$T/extgit" "$H/rv-symgit/.git"
q "$M" worktree add --detach "$H/rv-relwt" origin/review/a; echo "gitdir: ../../main/.git/worktrees/rv-relwt" >"$H/rv-relwt/.git"
echo 'ro/' >>"$M/.git/info/exclude"
q "$M" worktree add --detach "$H/review-ro" origin/review/a; mkdir -p "$H/review-ro/ro"; echo r >"$H/review-ro/ro/f"
# SPL-7248 F1..F6
mkdir -p "$H/rv-box"; clone "$H/rv-box/clean" review/a; clone "$H/rv-box/dirty" review/a; echo d >"$H/rv-box/dirty/untracked"
mkdir -p "$H/rv-box/logs"; echo l >"$H/rv-box/logs/run.log"
clone "$H/review-host" review/a; q "$H/review-host" worktree add --detach "$H/rv-guest" origin/review/a; echo g >"$H/rv-guest/untracked"
clone "$H/rev-lender" review/a; git clone -q --reference "$H/rev-lender" "$T/origin.git" "$H/rv-borrower" 2>/dev/null; q "$H/rv-borrower" switch review/a
clone "$H/review-host2" review/a; q "$H/review-host2" worktree add --detach "$T/elsewhere-wt" origin/review/a
git init -q --bare -b master "$T/tplgen.git"; git clone -q "$T/tplgen.git" "$T/tplgen-w" 2>/dev/null; commit "$T/tplgen-w" tg 1; q "$T/tplgen-w" push origin master
for d in r7-sub r7-sub2; do
  clone "$H/$d" review/a; echo 'tpl-gen/' >>"$H/$d/.git/info/exclude"; git clone -q "$T/tplgen.git" "$H/$d/tpl-gen" 2>/dev/null
  q "$H/$d/tpl-gen" config remote.origin.url https://example.com/tpl-gen; q "$H/$d/tpl-gen" config "url.$T/tplgen.git.insteadOf" https://example.com/tpl-gen
done
commit "$H/r7-sub2/tpl-gen" local 1
for d in rv-snap rv-snap-diff; do mkdir -p "$H/$d"; git -C "$M" archive origin/review/a | tar -x -C "$H/$d"; done
echo changed >>"$H/rv-snap-diff/base"; for d in rv-snap rv-snap-diff; do git init -q "$H/$d"; q "$H/$d" add -A; done
clone "$H/rv-del" review/a; rm "$H/rv-del/ra"
q "$M" worktree add --detach "$H/review-wtdel" origin/review/a; rm "$H/review-wtdel/ra"
for d in rv-brokenwt rv-brokenwt2; do q "$M" worktree add --detach "$H/$d" origin/review/a; done
echo x >>"$H/rv-brokenwt2/base"; rm -rf "$M/.git/worktrees/rv-brokenwt" "$M/.git/worktrees/rv-brokenwt2"
clone "$H/rv-hl" review/a; head -c 4194304 /dev/urandom >"$H/rv-hl/.git/big1"; ln "$H/rv-hl/.git/big1" "$H/rv-hl/.git/big2"
head -c 3145728 /dev/urandom >"$T/extbig"; ln "$T/extbig" "$H/rv-hl/.git/big3"
ln -s "$H" "$T/homelink"
# SPL-7288: borrowers outside the scan roots, under a temp dir and the lane worktree root
# (--shared: no objects of their own, every object read through the alternates)
mkdir -p "$T/systmp" "$T/wt"
clone "$H/rev-lender-tmp" review/a; git clone -q --shared "$H/rev-lender-tmp" "$T/systmp/borrower" 2>/dev/null
clone "$H/rev-lender-wt" review/a; git clone -q --shared "$H/rev-lender-wt" "$T/wt/lane-x" 2>/dev/null
[[ ! -s "$T/git.err" ]] && pass "0. every git of the fixture worked" || fail "0. the fixture is not whole ($(cat "$T/git.err"))"
find "$H" -exec touch -h -d '3 days ago' {} +
chmod 000 "$H/rv-unread/hidden"; chmod 555 "$H/review-ro/ro"
touch "$H/rv-recent/base" "$H/rv-c100/.git/index" "$H/rv-c100/.git"
mkdir -p "$T/spool"; printf 'g-502\tgrok\t%%9\t/x\t20261001T000000Z\n' >"$T/spool/registry.tsv"
echo '{"hub":"ok","lanes":[{"agent_id":"c-501","state":"live"},{"agent_id":"c-100","state":"done"},{"agent_id":"a-092","state":"live"},{"agent_id":"o-123","state":"live"}]}' >"$T/lanes.json"
echo '{"hub":"down","lanes":[]}' >"$T/lanes-down.json"
# the in-use holders live as long as this test (tail --pid=$$ ends with it, even
# on a SIGKILL; the EXIT trap kills them first), never a wall-clock budget: a
# 300 s holder ended before step 6 on a loaded box (SPL-7448). Wait on the
# event, every cwd set and tail started, not a nap
(cd "$H/rv-held" && exec tail --pid=$$ -f /dev/null) & hp=$!
(cd "$H/tmp/rv-held2" && exec tail --pid=$$ -f /dev/null) & hp2=$!
# hp3 stands for the git of another sweep of this test inside rv-snap (SPL-10231)
(cd "$H/rv-snap" && SWEEP_OF_TEST=1 exec tail --pid=$$ -f /dev/null) & hp3=$!
for _ in $(seq 600); do
  [[ "$(readlink "/proc/$hp/cwd")" == "$(readlink -f "$H/rv-held")" && "$(readlink "/proc/$hp2/cwd")" == "$(readlink -f "$H/tmp/rv-held2")" &&
    "$(readlink "/proc/$hp3/cwd")" == "$(readlink -f "$H/rv-snap")" ]] && tr '\0' '\n' <"/proc/$hp3/environ" | grep -x SWEEP_OF_TEST=1 >/dev/null &&
    [[ "$(cat "/proc/$hp/comm" "/proc/$hp2/comm")" == tail$'\n'tail ]] && break
  sleep 0.1
done

# the link-root default's temp dirs and lane worktree root are the sandbox's (never the box's /tmp)
run() { env SWEEP_OF_TEST=1 HOME_SCRATCH_SUDO=0 HOME_SCRATCH_REPO="$M" HOME_SCRATCH_ROOTS="$H $H/tmp $H/scratch" HOME_SCRATCH_LANES="${LANES:-$T/lanes.json}" \
  HOME_SCRATCH_TMP_ROOTS="$T/systmp $T/nope" SPL_WT_ROOT="$T/wt" SPOOL_ROOT="$T/spool" "$@" bash "${S:-$SCRIPT}" >"${OUT:-$T/out}" 2>&1; }
# a control copy sits in a tree of its own, so it finds the paths library
C="$T/ctree/csi-spl-utl/src/bash/scripts"; mkdir -p "$C"; ln -s "$(cd "$HERE/../../../.." && pwd)/csi-spl-orc" "$T/ctree/csi-spl-orc"
has() { grep -qE -- "$1" "${OUT:-$T/out}"; }
# SPL-7637: the dry runs that need no other run first go in the background,
# each to its own output ($T/out.<tag>); CONTROL_JOBS (default 4) at once.
cn=0 cpids=()
declare -A bgpid
[[ "${CONTROL_JOBS:-4}" =~ ^[1-9][0-9]*$ ]] || { echo "CONTROL_JOBS must be a positive integer (got '${CONTROL_JOBS}')" >&2; exit 2; }
# control_slot: return once fewer than CONTROL_JOBS controls run (wait -n on
# the event of one ending, never a nap; the in-use holders never end)
control_slot() {
  local p live
  while :; do
    live=0; for p in "${cpids[@]}"; do kill -0 "$p" 2>/dev/null && live=$((live + 1)); done
    (( live < ${CONTROL_JOBS:-4} )) && return 0
    wait -n
  done
}
# bg_run <tag> [VAR=value...]: one dry run in the background into $T/out.<tag>;
# $T/rc.<tag> appears only once it has ended
bg_run() {
  local tag="$1"; shift
  control_slot
  ( OUT="$T/out.$tag" run "$@"; echo $? >"$T/rc.$tag" ) &
  cpids+=("$!"); bgpid[$tag]=$!
}
# bg_wait <tag>: wait for that run IN THIS SHELL (a wait inside $(...) is a
# subshell's, which cannot wait for this shell's child and returns at once:
# R7 a-365 W1 on SPL-7637), set o to its output file; fail if it has not ended
bg_wait() {
  wait "${bgpid[$1]}" 2>/dev/null; o="$T/out.$1"
  [[ -f "$T/rc.$1" ]] || { fail "4. $1: its output was read before its dry run ended"; return 1; }
}

run DRY_RUN=2; [[ $? == 2 ]] && has REFUSE && pass "1. a bad DRY_RUN is refused" || fail "1. DRY_RUN=2 ($(cat "$T/out"))"
run HOME_SCRATCH_AGE_H=0; [[ $? == 2 ]] && has REFUSE && pass "1. a bad HOME_SCRATCH_AGE_H is refused" || fail "1. AGE_H=0 ($(cat "$T/out"))"
mkdir -p "$T/nogit"; run HOME_SCRATCH_REPO="$T/nogit"
[[ $? == 2 ]] && has REFUSE && pass "1. a repo that is no checkout is refused" || fail "1. no checkout ($(cat "$T/out"))"
git clone -q "$T/origin.git" "$T/broken" 2>/dev/null; q "$T/broken" remote set-url origin "$T/nope.git"
run HOME_SCRATCH_REPO="$T/broken"
[[ $? == 2 ]] && has "REFUSE cannot read origin's branches" && pass "1. an origin that cannot be read is refused" || fail "1. ls-remote ($(cat "$T/out"))"

bg_run sees-all SWEEP_SEES_ALL=1
bg_run nogit HOME_SCRATCH_NOGIT=1
bg_run link-roots HOME_SCRATCH_LINK_ROOTS="$H"
bg_run w5-slash HOME_SCRATCH_ROOTS="$H/ $H/scratch/"
bg_run w5-symlink HOME_SCRATCH_ROOTS="$T/homelink/tmp"
LANES="$T/lanes-down.json" bg_run hub-down
run; rc=$?
[[ $rc == 0 ]] && pass "2. dry run exits 0" || fail "2. dry run rc=$rc ($(tail -3 "$T/out"))"
for e in "rv-from-main kind=git:1 proof=on-origin wt=0" "rv-c100 kind=git:1 proof=on-origin wt=0" "rev-patch kind=git:1 proof=patch-equal:1 wt=0" \
  "review-wt kind=git:1 proof=on-origin wt=1" "g-600-gocache kind=cache proof=- wt=0" "tmp/g-700-review kind=git:1 proof=on-origin wt=0" \
  "scratch/rv-s1 kind=git:1 proof=on-origin wt=0" "rv-relwt kind=git:1 proof=on-origin wt=1" "review-ro kind=git:1 proof=on-origin wt=1" \
  "rv-wrap/clean kind=git:1 proof=on-origin wt=0" "rv-box/clean kind=git:1 proof=on-origin wt=0" "rv-borrower kind=git:1 proof=on-origin wt=0" \
  "r7-sub kind=git:2 proof=own-origin wt=0" "rv-snap kind=git:1 proof=tree-equal:[0-9a-f]{12} wt=0" "rv-del kind=git:1 proof=deleted:1 wt=0" \
  "review-wtdel kind=git:1 proof=deleted:1 wt=1" "rv-brokenwt kind=git:1 proof=tree-equal:[0-9a-f]{12} wt=0"; do
  has "PLAN remove [0-9]+MB $H/$e$" && pass "2. planned: $e" || fail "2. $e ($(grep "${e%% *}" "$T/out"))"
done
for e in "unpushed [0-9a-f]{12} [0-9]+MB $H/rv-unpushed" "dirty [0-9]+MB $H/rv-dirty" "stash [0-9]+MB $H/rv-stash" \
  "locked [0-9]+MB $H/rv-locked" "in-use [0-9]+MB $H/rv-held" "live-owner c-501 [0-9]+MB $H/c-501-review" \
  "live-owner g-502 [0-9]+MB $H/g502-rev" "recent [0-9]+MB $H/rv-recent" "no-git [0-9]+MB $H/rv-nogit" \
  "live-owner a-092 [0-9]+MB $H/c060-a092-review" "live-owner o-123 [0-9]+MB $H/rv-o123" "loose-files [0-9]+MB $H/rv-wrap" \
  "git-symlink [0-9]+MB $H/rv-symgit" "loose-files [0-9]+MB $H/rv-box" "dirty [0-9]+MB $H/rv-box/dirty" "no-git [0-9]+MB $H/rv-box/logs" \
  "host-of:$H/rv-guest [0-9]+MB $H/review-host" "dirty [0-9]+MB $H/rv-guest" "host-of:$H/rv-borrower [0-9]+MB $H/rev-lender" \
  "host-of:$T/elsewhere-wt [0-9]+MB $H/review-host2" "unpushed [0-9a-f]{12} own-origin:tpl-gen [0-9]+MB $H/r7-sub2" \
  "snapshot-differs [0-9]+MB $H/rv-snap-diff" "git-broken-differs [0-9]+MB $H/rv-brokenwt2" \
  "host-of:$T/systmp/borrower [0-9]+MB $H/rev-lender-tmp" "host-of:$T/wt/lane-x [0-9]+MB $H/rev-lender-wt"; do
  has "KEEP $e$" && pass "3. KEEP ${e%% *}" || fail "3. KEEP $e ($(grep "${e##* }" "$T/out"))"
done
grep -v ' START ' "$T/out" | grep -E " $H/scratch( |$)" >/dev/null && fail "3. a root (~/scratch) got a line of its own" || pass "3. a root (~/scratch) is scanned, never a candidate itself"
has " START .* link_roots=$T/wt $H $T/systmp age_h=" && pass "3. SPL-7288 link roots, shortest first: the lane worktree root, the scan roots (nested ones walked once), the temp dirs; a missing one skipped" || fail "3. link roots ($(grep START "$T/out"))"
has " $H/go( |$)" && fail "3. a dir whose name is no scratch got a line" || pass "3. a dir whose name is no scratch gets no line"
if [[ "$(id -u)" != 0 ]]; then
  has "KEEP unreadable [0-9]*MB $H/rv-unread$" && pass "3. KEEP unreadable (W3: a dir find cannot read)" || fail "3. unreadable ($(grep rv-unread "$T/out"))"
fi
has "PLAN remove [45]MB $H/rv-hl " && pass "2. F6 MB: an inode linked from outside counts 0, one linked twice inside once" || fail "2. F6 ($(grep rv-hl "$T/out"))"
has "DONE would-remove=19 " && pass "2. the dry run counts 19" || fail "2. count ($(tail -1 "$T/out"))"
[[ -d "$H/rv-c100" && -d "$H/review-wt" ]] && pass "2. the dry run removed nothing" || fail "2. the dry run removed something"
run; has "KEEP recent [0-9]+MB $H/rv-c100$" && fail "2. the dry run left a fresh mtime in rv-c100" || pass "2. a second dry run still plans rv-c100 (no mtime left behind)"

bg_wait sees-all && { OUT="$o" has "KEEP in-use [0-9]+MB $H/rv-snap$" && pass "5. control: a sweep that sees the test's other sweeps keeps rv-snap as in-use" || fail "5. control sees-all ($(grep rv-snap "$o"))"; }
bg_wait nogit && { OUT="$o" has "PLAN remove [0-9]+MB $H/rv-nogit kind=nogit proof=- wt=0$" && pass "4. HOME_SCRATCH_NOGIT=1 plans a dir with no git repo" || fail "4. nogit ($(grep rv-nogit "$o"))"; }
# SPL-7288: an explicit HOME_SCRATCH_LINK_ROOTS wins over the default (c-014's probe: the borrower is not seen)
bg_wait link-roots && { OUT="$o" has "PLAN remove [0-9]+MB $H/rev-lender-tmp kind=git:1 proof=on-origin wt=0$" && OUT="$o" has " START .* link_roots=$H age_h=" &&
  pass "4. SPL-7288 an explicit HOME_SCRATCH_LINK_ROOTS wins: the home alone does not see the temp-dir borrower" || fail "4. link roots override ($(grep -E 'START|rev-lender-tmp' "$o"))"; }
# W1 (R7 c-849 of SPL-7288): a link root nested under another but on its own
# device (a mount the outer -xdev find never enters) stays a find start; the
# control puts back 7b190cb3a's dedup (any nested root dropped). Needs a real
# mount: /dev/shm under /dev; skipped (no PASS) where they share a device
if [[ -d /dev/shm && "$(stat -c %d /dev)" != "$(stat -c %d /dev/shm)" ]]; then
  run HOME_SCRATCH_LINK_ROOTS="$H /dev /dev/shm"
  has " START .* link_roots=/dev /dev/shm $H age_h=" && pass "4. W1 a nested link root on another device (/dev/shm under /dev) stays a find start" || fail "4. W1 nested mount root dropped ($(grep START "$T/out"))"
  sed -E 's/\[\[ "\$\(stat -c %d -- "\$w"\)" == "\$\(stat -c %d -- "\$l"\)" \]\] && continue 2/continue 2/' "$SCRIPT" >"$C/ctl.sh"
  if cmp -s "$SCRIPT" "$C/ctl.sh"; then fail "5. control w1-nested-mount: pattern matched nothing"
  else S="$C/ctl.sh" run HOME_SCRATCH_LINK_ROOTS="$H /dev /dev/shm"
    has " START .* link_roots=/dev $H age_h=" && pass "5. control: without the W1 device check, /dev/shm is dropped: link_roots=/dev $H" || fail "5. control w1-nested-mount ($(grep START "$T/out"))"; fi
else echo "SKIP 4. W1 nested mount root: /dev/shm shares /dev's device on this box"; fi
# W5: roots with a trailing slash, and under a symlinked ancestor, are canonical
# a DONE line first: an empty or cut output must not pass the "no line" check
bg_wait w5-slash && { OUT="$o" has "DONE would-remove=" && ! grep -v ' START ' "$o" | grep -E " $H/scratch( |$)" >/dev/null &&
  pass "4. W5 a root with a trailing slash is never a candidate" || fail "4. W5 trailing slash ($(grep -E "DONE| $H/scratch( |$)" "$o"))"; }
bg_wait w5-symlink && { OUT="$o" has "KEEP in-use [0-9]+MB $H/tmp/rv-held2$" && pass "4. W5 a root under a symlink: paths are canonical, the held dir is in-use" || fail "4. W5 symlinked root ($(grep rv-held2 "$o"))"; }
bg_wait hub-down && { OUT="$o" has "DONE would-remove=0 " && OUT="$o" has "KEEP owner-unknown [0-9]+MB $H/rv-c100$" && pass "4. hub silent: every dir is kept (owner-unknown)" || fail "4. hub down ($(grep -E 'rv-c100|DONE' "$o"))"; }
# W1 red control (R7 a-365, SPL-7637): a slow background run read through the
# old form, a wait inside $(...), is read before it ends; bg_wait waits for it
( sleep 2; echo "DONE slow" >"$T/out.slow"; echo 0 >"$T/rc.slow" ) & bgpid[slow]=$!
o="$(wait "${bgpid[slow]}" 2>/dev/null; echo "$T/out.slow")"
[[ -f "$T/rc.slow" ]] && fail "5. control bg-subshell-wait: the wait inside \$(...) waited (the control proves nothing)" ||
  pass "5. control: a wait inside \$(...) returns before a slow run ends, its output not there yet"
bg_wait slow && { OUT="$o" has "DONE slow" && pass "4. W1 bg_wait waits in this shell for a slow run, its output complete" || fail "4. W1 bg_wait read the slow run early"; }

# SPL-10161: a home whose one copy is borrowed from under the box's own lane
# root ($T/main-wt); every run is live (DRY_RUN=0) on that planted home
B="$T/home-b" BE="$T/box.env"; mkdir -p "$B" "$T/main-wt" "$M/csi-spl-cnf/csi-spl"; echo 'env:' >"$M/csi-spl-cnf/csi-spl/all.env.yaml"
lender() { [[ -d "$B/rv-lender" ]] || { clone "$B/rv-lender" review/a; find "$B" -exec touch -h -d '3 days ago' {} +; }; }
lender; git clone -q --shared "$B/rv-lender" "$T/main-wt/lane-y" 2>/dev/null
# planted anew when a case before it lost it, so each case is red on its own
runb() { lender; run DRY_RUN=0 HOME_SCRATCH_ROOTS="$B" APP_PATH="$M" SPL_WT_ROOT= SPL_WT_ROOTS= SPOOL_BOX_ENV="$BE" "$@"; }
# refused <label> <ERE of the reason> [VAR=value...]
refused() {
  local label="$1" why="$2" rc; shift 2; runb "$@"; rc=$?
  [[ $rc == 2 && -d "$B/rv-lender/.git" && "$(grep -c . "$T/out")" == 1 ]] && has "REFUSE .*$why.*: nothing removed$" && pass "7. $label: refused, the borrowed copy is still there" || fail "7. $label (rc $rc: $(cat "$T/out"))"
}
runb; [[ $? == 0 ]] && has "KEEP host-of:$T/main-wt/lane-y " && pass "7. no box.env: works, the lane's borrower is seen" || fail "7. no box.env ($(cat "$T/out"))"
echo 'SPL_WT_ROOT=relative/bad' >"$BE"; refused "a bad SPL_WT_ROOT in box.env" "must be an absolute path, got 'relative/bad'"
runb HOME_SCRATCH_LINK_ROOTS="$T/main-wt"; [[ $? == 0 ]] && has "KEEP host-of:$T/main-wt/lane-y " && pass "7. ...the caller's own HOME_SCRATCH_LINK_ROOTS works as before" || fail "7. own link roots ($(cat "$T/out"))"
echo "SPL_WT_ROOT=$T/unmounted" >"$BE"; runb; [[ $? == 0 ]] && has "WARN the lane worktree root $T/unmounted is no dir" && has "KEEP host-of:$T/main-wt/lane-y " && pass "7. one missing worktree root is a WARN, the others are searched" || fail "7. one missing root ($(cat "$T/out"))"
: >"$BE"; mv "$T/main-wt" "$T/main-gone"; runb; rc=$?
[[ $rc == 2 && -d "$B/rv-lender/.git" ]] && has "REFUSE no lane worktree root is a dir" && pass "7. no worktree root there at all: refused, the copy is still there" || fail "7. no root dir (rc $rc: $(cat "$T/out"))"
mv "$T/main-gone" "$T/main-wt"
: >"$BE"; if [[ "$(id -u)" != 0 ]]; then chmod 000 "$BE"; refused "a box.env this user cannot read" "cannot read $BE"; fi; rm -f "$BE"
N="$T/nolib/csi-spl-utl/src/bash/scripts" NF="$T/nolib/csi-spl-orc/lib/bash/funcs"; mkdir -p "$N" "$NF"; cp "$SCRIPT" "$N/s.sh"
for f in spl-run-paths spl-cloud-cnf spl-desk-box; do
  cp "$HERE/../../../../csi-spl-orc/lib/bash/funcs/"{spl-run-paths,spl-cloud-cnf,spl-desk-box}.func.sh "$NF/"; rm "$NF/$f.func.sh"
  S="$N/s.sh" refused "no $f library" "cannot read the paths library .*$f"
done
# a borrower in another user's 0700 dir: read through sudo -n; a box without it refuses
q "$T/main-wt/lane-y" status; mkdir "$T/main-wt/shut"; mv "$T/main-wt/lane-y" "$T/main-wt/shut/"; chmod 000 "$T/main-wt/shut"
runb HOME_SCRATCH_SUDO=1; rc=$?
if sudo -n true 2>/dev/null; then [[ $rc == 0 ]] && has "KEEP host-of:$T/main-wt/shut/lane-y "; else [[ $rc == 2 ]] && has "REFUSE no sudo -n"; fi \
  && [[ -d "$B/rv-lender/.git" ]] && pass "7. a borrower in a dir this user cannot read keeps the copy" || fail "7. unread borrower (rc $rc: $(cat "$T/out"))"
if [[ "$(id -u)" != 0 ]]; then
  lender; run HOME_SCRATCH_ROOTS="$B" HOME_SCRATCH_LINK_ROOTS="$T/main-wt"; has "WARN 1 dirs under the link roots could not be read" && pass "7. without sudo that dir is a WARN" || fail "7. unread WARN ($(cat "$T/out"))"
  mkdir "$T/spool2"; : >"$T/spool2/registry.tsv"; chmod 000 "$T/spool2/registry.tsv"
  run HOME_SCRATCH_ROOTS="$B" SPOOL_ROOT="$T/spool2"; has "KEEP owner-unknown [0-9]+MB $B/rv-lender$" && pass "7. a registry.tsv that cannot be read keeps every dir" || fail "7. registry ($(cat "$T/out"))"
fi
chmod 755 "$T/main-wt/shut"
clone "$B/rv-refs" review/a; q "$B/rv-refs" pack-refs --all; echo garbage >>"$B/rv-refs/.git/packed-refs"; find "$B/rv-refs" -exec touch -h -d '3 days ago' {} +
run HOME_SCRATCH_ROOTS="$B"; has "KEEP git-unreadable [0-9]+MB $B/rv-refs$" && pass "7. a clone whose refs cannot be read is kept, not taken for a snapshot" || fail "7. broken refs ($(cat "$T/out"))"

# control <label> <sed -E script> <dir> [ERE]: with that check cut from a
# copy of the script, the guarded dir is planned (or shows the ERE).
# SPL-7637: each control is a dry run on its own copy and its own output, so
# CONTROL_JOBS (default 4) of them run at once; one at a time they took 182 s
# of this file's 270 s at load1 ~30 on 16 cores (n=1). controls_wait prints
# their verdicts in order and counts the failures; the real run waits for it.
control() {
  local want="${4:-PLAN remove [0-9]+MB $H/$3 }" i=$((++cn))
  sed -E "$2" "$SCRIPT" >"$C/ctl.$i.sh"
  if cmp -s "$SCRIPT" "$C/ctl.$i.sh"; then echo "FAIL 5. control $1: pattern matched nothing" >"$T/res.$i"; return; fi
  control_slot
  # shellcheck disable=SC2086 # CTL_ENV is a list of VAR=value words
  ( OUT="$T/out.$i"; S="$C/ctl.$i.sh" run ${CTL_ENV:-}
    if has "$want"; then echo "PASS 5. control: without the $1 check, $3: $want"
    else echo "FAIL 5. control $1 ($(grep "$3" "$OUT"))"; fi >"$T/res.$i.tmp"; mv "$T/res.$i.tmp" "$T/res.$i" ) &
  cpids+=("$!")
}
controls_wait() {
  local i
  (( ${#cpids[@]} )) && wait "${cpids[@]}"
  for ((i = 1; i <= cn; i++)); do
    if [[ ! -f "$T/res.$i" ]]; then fail "5. control #$i left no verdict"
    elif grep -q '^PASS ' "$T/res.$i"; then cat "$T/res.$i"
    else cat "$T/res.$i"; fails=$((fails + 1)); fi
  done
}
control unpushed 's/\[\[ -n "\$pid" && -n "\$\{twin\[\$pid\]:-\}" \]\] \|\|/true ||/' rv-unpushed
control dirty '/why="dirty\$at"/d' rv-dirty
control stash '/why="stash\$at"/d' rv-stash
control locked '/why="locked\$at"/d' rv-locked
control in-use '/why="in-use"; return; \}$/d' rv-held
control live-owner '/why="live-owner /d' c-501-review
control recent '/why="recent"/d' rv-recent
control main-ref 's/\[\[ -z "\$ref" \|\| -n "\$\{main_ref\[\$ref \$s\]:-\}" \]\] \|\| //' rv-from-main "KEEP unpushed [0-9a-f]{12} [0-9]+MB $H/rv-from-main$"
control root-skip '/is_root\[\$p\]:-\}" \]\] && continue/d' scratch "PLAN remove [0-9]+MB $H/scratch kind=git:1"
control w1-adjacent 's/\(\?<!\[a-z0-9\]\)\[acgmoqu\]-\?\[0-9\]\{3\}\(\?!\[0-9\]\)/(^|[^a-z0-9])[acgmoqu]-?[0-9]{3}([^0-9]|$)/' c060-a092-review
control w1-letters 's/\[acgmoqu\]-\?\[0-9\]\{3\}\(\?!/[acgmq]-?[0-9]{3}(?!/' rv-o123
control w2-loose '/why="loose-files"/d' rv-wrap
[[ "$(id -u)" != 0 ]] && control w3-unreadable 's/\{ why="unreadable"; return; \}/true/' rv-unread
control w4-symlink '/why="git-symlink/d' rv-symgit
control w4-realpath '/gd="\$\(realpath -m/d' rv-relwt "PLAN remove [0-9]+MB $H/rv-relwt kind=git:1 proof=on-origin wt=0$"
CTL_ENV="HOME_SCRATCH_ROOTS=$T/homelink/tmp" control w5-canonical 's/w="\$\(readlink -f -- "\$w"\)" \|\| continue/:/' homelink/tmp/rv-held2 "PLAN remove [0-9]+MB $T/homelink/tmp/rv-held2 "
control no-git 's/\[\[ "\$nogit" == 1 \]\] \|\| why="no-git"/true/' rv-nogit
# SPL-7248: each new check cut; a keep check's dir is planned, a new proof's dir is kept as before
control f2-links '/\[\[ -n "\$w" \]\] && \{ why="host-of:\$w"; return 0; \}/d' rev-lender
# SPL-7288: the link-root default cut back to the scan roots (81ffc9aba): the lenders are planned
control link-default-tmp 's/ \$\{HOME_SCRATCH_TMP_ROOTS:-.*\} \$wt"$/ $wt"/' rev-lender-tmp
control link-default-wt 's/ \$wt"$/"/' rev-lender-wt
control f2-admin 's/^      why="host-of:\$w"; return 0$/      :/' review-host2
control f3-own-origin 's/if foreign_url "\$url"; then/if false; then/' r7-sub "KEEP unpushed [0-9a-f]{12}:tpl-gen [0-9]+MB $H/r7-sub$"
control f4-snapshot 's/if ! g "\$r" rev-parse -q --verify HEAD/if false \&\& ! g "$r" rev-parse -q --verify HEAD/' rv-snap "KEEP dirty [0-9]+MB $H/rv-snap$"
control f4-snap-differs 's/tree_proof "\$r" \|\| why="snapshot-differs\$at"/true/' rv-snap-diff
control f4-deleted 's/grep -qvE .\^\( D\|D \) . <<<"\$st" && /true \&\& /' rv-del "KEEP dirty [0-9]+MB $H/rv-del$"
control f4-deleted-only 's/grep -qvE .\^\( D\|D \) . <<<"\$st" && /false \&\& /' rv-dirty
control f5-differs 's/tree_proof "\$r" \|\| why="git-broken-differs\$at"/true/' rv-brokenwt2
control f6-freed 's/mb="\$\(freed_mb "\$p"\)"/mb="$(du -sm -- "$p" | cut -f1)"/' rv-hl "PLAN remove [6-9]MB $H/rv-hl "

controls_wait
# after controls_wait (R7 a-365 N1): at most CONTROL_JOBS sweeps share $H at once
sed -E 's/^      while IFS= read -r -d .. c; do settle "\$c" 1; done.*/      :/' "$SCRIPT" >"$C/ctl.sh"
if cmp -s "$SCRIPT" "$C/ctl.sh"; then fail "5. control f1-container: pattern matched nothing"
else S="$C/ctl.sh" run; has "KEEP loose-files [0-9]+MB $H/rv-box$" && ! has "$H/rv-box/" && pass "5. control: without the F1 descent, rv-box is kept whole, rv-box/clean gets no line" || fail "5. control f1-container ($(grep rv-box "$T/out"))"; fi
run DRY_RUN=0; rc=$?
[[ $rc == 0 ]] && pass "6. real run exits 0" || fail "6. real run rc=$rc ($(tail -3 "$T/out"))"
left=""; for d in rv-relwt review-ro scratch/rv-s1 rv-from-main rv-c100 rev-patch review-wt g-600-gocache tmp/g-700-review \
  rv-wrap/clean rv-box/clean rv-borrower r7-sub rv-snap rv-del review-wtdel rv-brokenwt rv-hl; do [[ -e "$H/$d" ]] && left+=" $d"; done
[[ "$(id -u)" != 0 && -e "$H/rv-unread/clean" ]] && left+=" rv-unread/clean"
[[ -z "$left" ]] && has "REMOVE [0-9]+MB $H/review-wt " && pass "6. the 19 planned dirs are removed" || fail "6. not removed, still there:${left:- none}; review-wt: $(grep -E " $H/review-wt( |$)" "$T/out" || echo no line)$(for d in $left; do grep -E " $H/$d( |$)" "$T/out"; done)"
git -C "$H/rv-guest" status --porcelain >/dev/null 2>&1 && [[ -f "$H/rv-guest/untracked" ]] && pass "6. F2 the kept host's dirty worktree still reads" || fail "6. F2 rv-guest orphaned"
git -C "$T/systmp/borrower" fsck --connectivity-only >/dev/null 2>&1 && git -C "$T/wt/lane-x" fsck --connectivity-only >/dev/null 2>&1 && pass "6. SPL-7288 the temp-dir and worktree-root borrowers still read their objects" || fail "6. SPL-7288 a borrower lost its objects"
git -C "$H/rev-lender" status >/dev/null 2>&1 && pass "6. F2 the lender is still there" || fail "6. F2 rev-lender gone"
for d in review-wt rv-relwt review-ro review-wtdel; do
  grep -qF "$H/$d" <<<"$(git -C "$M" worktree list --porcelain)" && fail "6. git still lists $d" || pass "6. git no longer lists $d (git worktree remove; W4 relative gitdir, W6 read-only ignored dir)"
done
for d in c060-a092-review rv-o123 rv-wrap rv-unread rv-symgit rv-unpushed rv-dirty rv-stash rv-locked rv-held c-501-review g502-rev rv-recent rv-nogit go \
  rv-box rv-box/dirty rv-box/logs review-host rv-guest rev-lender review-host2 r7-sub2 rv-snap-diff rv-brokenwt2 rev-lender-tmp rev-lender-wt; do
  [[ -d "$H/$d" ]] || fail "6. kept dir $d was removed"
done
[[ -f "$H/rv-dirty/untracked" && -f "$H/rv-nogit/run.log" && -f "$H/rv-wrap/notes.md" ]] && pass "6. every kept dir is still there" || fail "6. a kept file is lost"
has "DONE removed=19 " && pass "6. the real run counts 19" || fail "6. count ($(tail -1 "$T/out"))"

# W6 red control: with drop()'s chmod before git worktree remove cut, a
# read-only ignored dir makes the removal fail half way
q "$M" worktree add --detach "$H/review-ro2" origin/review/a; mkdir -p "$H/review-ro2/ro"; echo r >"$H/review-ro2/ro/f"
find "$H/review-ro2" -exec touch -h -d '3 days ago' {} +; chmod 555 "$H/review-ro2/ro"
sed -E '/^  chmod -R u\+w -- "\$p" 2>\/dev\/null$/d' "$SCRIPT" >"$C/ctl.sh"
if cmp -s "$SCRIPT" "$C/ctl.sh"; then fail "5. control w6-chmod: pattern matched nothing"
else
  S="$C/ctl.sh" run DRY_RUN=0
  has "WARN could not remove $H/review-ro2" && pass "5. control: without the chmod first, review-ro2 is left half removed (W6)" || fail "5. control w6-chmod ($(grep review-ro2 "$T/out"))"
fi

# F4 red control: without --force for a deletion-only worktree, git worktree remove refuses it
q "$M" worktree add --detach "$H/review-wtdel2" origin/review/a; rm "$H/review-wtdel2/ra"
find "$H/review-wtdel2" -exec touch -h -d '3 days ago' {} +
sed -E '/^    \(\( linked \)\) && wt_force\["\$r"\]=1$/d' "$SCRIPT" >"$C/ctl.sh"
if cmp -s "$SCRIPT" "$C/ctl.sh"; then fail "5. control f4-force: pattern matched nothing"
else
  S="$C/ctl.sh" run DRY_RUN=0
  has "WARN could not remove $H/review-wtdel2" && pass "5. control: without --force, the deletion-only worktree review-wtdel2 is not removed" || fail "5. control f4-force ($(grep review-wtdel2 "$T/out"))"
fi

echo "home-review-scratch-sweep: ${fails} failure(s)"
[[ "$fails" -eq 0 ]]
