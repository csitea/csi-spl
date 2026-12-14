#!/usr/bin/env bash
# Purpose: lane-tree-owner.sh (SPL-7955) on a throwaway repo in a mktemp dir:
#   - refused: a bad DRY_RUN, no checkout, an unknown owner or group
#   - SKIP: a plain dir, a symlink to a lane, another repo's worktree, a lane
#     whose gitdir names another tree, a name in LANE_OWNER_SKIP
#   - this user as owner, its group: a lane with a g-w file and a dir without
#     g+s is PLANned (counts), the dry run changes nothing; DRY_RUN=0 FIXES it
#     (g+w, g+s), a clean lane is OK
#   - a file hard-linked into a "store" outside the tree is kept: its mode
#     and the store's are unchanged after the fix
#   - two allowed owners: a file of the second owner with the group is OK;
#     a file in another group is the one file chowned
#   - another owner (root) through a stub sudo that changes nothing: one
#     chown per planned tree with both paths, the recount says FAIL, exit 1
#   - red controls (copies of the script): without the back-reference check
#     the tree whose gitdir names another tree is planned; without the
#     hard-link guard the store file is made g+w; without the second owner
#     its files are planned
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/lane-tree-owner.sh"
T="$(mktemp -d)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1 (missing '$2')"; printf '%s\n' "$3" | sed 's/^/    /' ;; esac; }
hasnt() { case "$3" in *"$2"*) fail "$1 (unexpected '$2')" ;; *) pass "$1" ;; esac; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (want '$2', got '$3')"; fi; }
bash -n "$SCRIPT" || { echo "FAIL bash -n"; exit 1; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
q() { git -C "$@" >/dev/null 2>&1; }
me="$(id -un)"; grp="$(id -gn)"
og="$(id -Gn | tr ' ' '\n' | grep -vx "$grp" | head -n 1)"  # sigpipe-ok: id output is a few words

M="$T/main"; W="$T/main-wt"
git init -q -b master "$M"; q "$M" commit --allow-empty -m base
mkdir -p "$W"
q "$M" worktree add -b c-1-a "$W/c-1" master
q "$M" worktree add -b c-2-b "$W/c-2" master
mkdir "$W/plain"; ln -s "$W/c-1" "$W/link"
git init -q -b master "$T/other"; q "$T/other" commit --allow-empty -m o
q "$T/other" worktree add -b x "$W/foreign-repo" master
q "$M" worktree add -b c-3-c "$W/c-3" master
q "$M" worktree add -b c-4-d "$T/elsewhere" master
printf 'gitdir: %s\n' "$M/.git/worktrees/elsewhere" > "$W/c-3/.git"
common="$(readlink -f "$M/.git")"
# every lane starts on the layout: g+rwX, dirs g+s
for d in c-1 c-2; do chmod -R g+rwX "$W/$d" "$common/worktrees/$d"; find "$W/$d" "$common/worktrees/$d" -type d -exec chmod g+s {} +; done
# c-1 drifts: a g-w file, a dir without g+s, a file hard-linked into a store
echo x > "$W/c-1/agent-edit.txt"; chmod 644 "$W/c-1/agent-edit.txt"
mkdir "$W/c-1/newdir"; chmod 755 "$W/c-1/newdir"; chmod g-s "$W/c-1/newdir"
mkdir -p "$T/store"; echo s > "$T/store/pkg"; chmod 444 "$T/store/pkg"; ln "$T/store/pkg" "$W/c-1/linked"

mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/sudo.log"\n' "$T" > "$T/bin/stub"; chmod +x "$T/bin/stub"
run() {  # [ENV=VAL...]
  local out rc
  out="$(env LANE_OWNER_REPO="$M" LANE_OWNER_SUDO="" LANE_OWNER_USER="$me" LANE_OWNER_GROUP="$grp" "$@" bash "${CTL:-$SCRIPT}" 2>&1)"; rc=$?
  printf '%s\nRC=%s\n' "$out" "$rc"
}
mode() { stat -c %a "$1"; }

# --- refusals ----------------------------------------------------------------
out="$(run DRY_RUN=2)"; has "bad DRY_RUN refused" "RC=2" "$out"
out="$(env LANE_OWNER_REPO="$T/plain" bash "$SCRIPT" 2>&1)"; has "no checkout refused" "is not a git checkout" "$out"
out="$(run LANE_OWNER_USER=no-such-user-spl7955)"; has "unknown owner refused" "no OS user 'no-such-user-spl7955'" "$out"
out="$(run LANE_OWNER_GROUP=no-such-group-spl7955)"; has "unknown group refused" "no OS group 'no-such-group-spl7955'" "$out"

# --- dry run -----------------------------------------------------------------
out="$(run)"
has "dry: c-1 planned: 1 g-w file + 1 g-w dir, 1 dir without g+s, 1 kept" "PLAN  c-1 chown -h ${me}:${grp} 0, chmod g+rwX 2, g+s 1 dirs; kept 1 hard-linked; in $W/c-1 and $common/worktrees/c-1" "$out"
has "dry: c-2 is on the layout" "OK    c-2 ${me}|${me}:${grp} g+w setgid" "$out"
has "dry: a plain dir is skipped" "SKIP  plain no .git file" "$out"
has "dry: a symlink is skipped" "SKIP  link a symlink" "$out"
has "dry: another repo's worktree is skipped" "SKIP  foreign-repo its gitdir" "$out"
has "dry: a gitdir naming another tree is skipped" "SKIP  c-3 its gitdir names another tree" "$out"
has "dry: summary" "trees=6 ok=1 planned=1 fixed=0 failed=0 skipped=4 dry_run=1" "$out"
eq "dry: the file is unchanged" 644 "$(mode "$W/c-1/agent-edit.txt")"

# --- skip list -----------------------------------------------------------------
out="$(run LANE_OWNER_SKIP=x,c-1)"; has "skip list: c-1 is skipped" "SKIP  c-1 named in LANE_OWNER_SKIP" "$out"

# --- two allowed owners (owner msgs c205d4cb, 714b125e) ------------------------
out="$(run LANE_OWNER_USER=root LANE_OWNER_ALSO="$me" LANE_OWNER_SKIP=c-1)"
has "two owners: files of the second owner with the group are OK" "OK    c-2 root|${me}:${grp}" "$out"
out="$(run LANE_OWNER_ALSO=no-such-user-spl7955)"; has "unknown second owner refused" "no OS user 'no-such-user-spl7955'" "$out"
if [ -n "$og" ]; then
  : > "$T/sudo.log"
  echo y > "$W/c-2/other-group.txt"; chgrp "$og" "$W/c-2/other-group.txt"; chmod 664 "$W/c-2/other-group.txt"
  out="$(run LANE_OWNER_USER=root LANE_OWNER_ALSO="$me" LANE_OWNER_SUDO="$T/bin/stub" DRY_RUN=0 LANE_OWNER_SKIP=c-1)"
  eq "group off: only that one file is chowned" "chown -h root:${grp} -- $W/c-2/other-group.txt" "$(grep '^chown' "$T/sudo.log")"
  CTL="$T/ctl3.sh"; sed 's/ ! -user "\$also"//' "$SCRIPT" > "$CTL"
  hasnt "control 3: the copy allows one owner only" '! -user "$also"' "$(cat "$CTL")"
  out="$(run LANE_OWNER_USER=root LANE_OWNER_ALSO="$me" LANE_OWNER_SKIP=c-1)"
  has "control 3: without it the second owner's files are planned" "PLAN  c-2 chown -h root:${grp}" "$out"
  unset CTL; rm -f "$W/c-2/other-group.txt"
else
  fail "fixture: this user has no second group for the group-off case"
fi

# --- another owner through a stub sudo ----------------------------------------
: > "$T/sudo.log"
out="$(run LANE_OWNER_USER=root LANE_OWNER_ALSO=root LANE_OWNER_SUDO="$T/bin/stub" DRY_RUN=0 LANE_OWNER_SKIP=c-1)"
has "stub: c-2 chowned to root with both paths" "chown -h root:${grp} -- $W/c-2" "$(cat "$T/sudo.log")"
has "stub: ... its gitdir too" "$common/worktrees/c-2" "$(grep '^chown' "$T/sudo.log")"
has "stub: the recount says FAIL" "FAIL  c-2 still off" "$out"
has "stub: exit 1" "RC=1" "$out"

# --- the repair -----------------------------------------------------------------
out="$(run DRY_RUN=0)"
has "fix: c-1 FIXED" "FIXED c-1" "$out"
has "fix: exit 0" "RC=0" "$out"
eq "fix: the file is g+w" 664 "$(mode "$W/c-1/agent-edit.txt")"
eq "fix: the dir is g+s" 2775 "$(mode "$W/c-1/newdir")"
eq "fix: the hard-linked store file is untouched" 444 "$(mode "$T/store/pkg")"
out="$(run)"; has "fix: a second dry run plans nothing" "planned=0" "$out"

# --- red controls -----------------------------------------------------------------
CTL="$T/ctl1.sh"; sed '/back="\$(readlink/,/names another tree/d' "$SCRIPT" > "$CTL"
hasnt "control 1: the copy has no back-reference check" "names another tree" "$(cat "$CTL")"
out="$(run)"; has "control 1: c-3 is planned without it" "PLAN  c-3 chown" "$out"
CTL="$T/ctl2.sh"; sed 's/ -o -links 1 \\)/ -o -type f \\)/' "$SCRIPT" > "$CTL"
hasnt "control 2: the copy has no hard-link guard" "-links 1" "$(cat "$CTL")"
run DRY_RUN=0 >/dev/null
eq "control 2: the store file is made g+w without it" 464 "$(mode "$T/store/pkg")"
unset CTL

echo "lane-tree-owner.tst.sh: $([ "$fails" -eq 0 ] && echo ALL PASS || echo "$fails FAILED")"
[ "$fails" -eq 0 ]
