#!/usr/bin/env bash
# Purpose: lane-tree-owner.sh (SPL-7955) on a throwaway repo in a mktemp dir:
#   - refused: a bad DRY_RUN, no checkout, an unknown owner
#   - the caller as owner: every lane tree is OK, nothing planned
#   - another owner (root: every fixture file is foreign to it): the two lane
#     trees are PLANned with their gitdirs; SKIPped: a plain dir, a symlink to
#     a lane, another repo's worktree, a lane whose gitdir names another tree
#   - the dry run calls no chown; DRY_RUN=0 calls exactly one
#     `chown -R -h <owner> -- <tree> <gitdir>` per planned tree (a stub that
#     does not chown, so the recount says FAIL and the exit is 1)
#   - LANE_OWNER_SKIP: a named tree is left alone, chowned by no call
#   - red control: with the gitdir back-reference check deleted from a copy,
#     the tree whose gitdir names another tree is planned
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/lane-tree-owner.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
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
# c-3's .git now names c-4's gitdir, which names $T/elsewhere back
printf 'gitdir: %s\n' "$M/.git/worktrees/elsewhere" > "$W/c-3/.git"
common="$(readlink -f "$M/.git")"
me="$(id -un)"

mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/chown.log"\n' "$T" > "$T/bin/stub"; chmod +x "$T/bin/stub"
run() {  # [ENV=VAL...] ; prints output and RC=<rc>
  local out rc
  out="$(env LANE_OWNER_REPO="$M" LANE_OWNER_SUDO="$T/bin/stub" "$@" bash "${CTL:-$SCRIPT}" 2>&1)"; rc=$?
  printf '%s\nRC=%s\n' "$out" "$rc"
}

# --- refusals ----------------------------------------------------------------
out="$(run DRY_RUN=2)"; has "bad DRY_RUN refused" "RC=2" "$out"
out="$(env LANE_OWNER_REPO="$T/plain" bash "$SCRIPT" 2>&1; echo "RC=$?")"; has "no checkout refused" "is not a git checkout" "$out"
out="$(run LANE_OWNER_USER=no-such-user-spl7955)"; has "unknown owner refused" "no OS user 'no-such-user-spl7955'" "$out"

# --- the caller owns it all: nothing to do -----------------------------------
out="$(run LANE_OWNER_USER="$me")"
has "own: c-1 one owner" "OK    c-1 one owner ($me)" "$out"
has "own: c-2 one owner" "OK    c-2 one owner ($me)" "$out"
has "own: summary" "one-owner=2 planned=0 fixed=0 failed=0 skipped=4 dry_run=1" "$out"

# --- another owner, dry run ----------------------------------------------------
: > "$T/chown.log"
out="$(run LANE_OWNER_USER=root)"
has "dry: c-1 planned with its gitdir" "PLAN  c-1 chown -R -h root:" "$out"
has "dry: ... names both paths" "in $W/c-1 and $common/worktrees/c-1" "$out"
has "dry: c-2 planned" "PLAN  c-2 chown -R -h root:" "$out"
has "dry: a plain dir is skipped" "SKIP  plain no .git file" "$out"
has "dry: a symlink is skipped" "SKIP  link a symlink" "$out"
has "dry: another repo's worktree is skipped" "SKIP  foreign-repo its gitdir" "$out"
has "dry: a gitdir naming another tree is skipped" "SKIP  c-3 its gitdir names another tree" "$out"
has "dry: summary" "trees=6 one-owner=0 planned=2 fixed=0 failed=0 skipped=4 dry_run=1" "$out"
has "dry: exit 0" "RC=0" "$out"
eq "dry: no chown called" "" "$(cat "$T/chown.log")"

# --- another owner, DRY_RUN=0 (the stub chowns nothing) -----------------------
: > "$T/chown.log"
out="$(run LANE_OWNER_USER=root DRY_RUN=0)"
want="chown -R -h root -- $W/c-1 $common/worktrees/c-1
chown -R -h root -- $W/c-2 $common/worktrees/c-2"
eq "apply: one chown per planned tree, nothing else" "$want" "$(cat "$T/chown.log")"
has "apply: the recount sees the stub did nothing" "FAIL  c-1" "$out"
has "apply: exit 1" "RC=1" "$out"

# --- a named tree is left alone ----------------------------------------------
: > "$T/chown.log"
out="$(run LANE_OWNER_USER=root DRY_RUN=0 LANE_OWNER_SKIP=x,c-2)"
has "skip list: c-2 is skipped" "SKIP  c-2 named in LANE_OWNER_SKIP" "$out"
eq "skip list: only c-1 is chowned" "chown -R -h root -- $W/c-1 $common/worktrees/c-1" "$(cat "$T/chown.log")"

# --- red control: no back-reference check ------------------------------------
CTL="$T/ctl.sh"
sed '/back="\$(readlink/,/names another tree/d' "$SCRIPT" > "$CTL"
hasnt "control: the copy has no back-reference check" "names another tree" "$(cat "$CTL")"
out="$(run LANE_OWNER_USER=root)"
has "control: c-3 is planned without it" "PLAN  c-3" "$out"
unset CTL

echo "lane-tree-owner.tst.sh: $([ "$fails" -eq 0 ] && echo ALL PASS || echo "$fails FAILED")"
[ "$fails" -eq 0 ]
