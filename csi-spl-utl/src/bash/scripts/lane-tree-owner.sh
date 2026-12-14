#!/usr/bin/env bash
# lane-tree-owner.sh (SPL-7955): one tree, one owner, the layout of the
# working box (dispatch holder c-002 msg a1d3624b, owner msg 177fbe1b). Every
# lane worktree under LANE_OWNER_WT_ROOT and its gitdir
# (<common .git>/worktrees/<id>) have the layout: owner the box user or the
# agent user (owner msgs c205d4cb, 714b125e: both own files), group the box
# user's group, group-writable (g+rwX), every dir setgid (g+s); the agent user
# is in that group. A file off it is chowned to the main checkout's
# owner:group; a file of either owner with the right group is left as it is. Only a linked worktree of
# THIS repo: its .git file names a gitdir under this repo's common dir that
# names it back. Never the main checkout, the common .git, a symlink or
# anything outside the root. A regular file with more than one hard link
# (node_modules linked into a shared package store) is KEPT: its owner is the
# store's, and a chown would reach outside the lane tree.
# Rule: csi-spl-doc/doc/md/one-tree-one-owner.md.
#
# Env: DRY_RUN (1 default | 0), LANE_OWNER_REPO (a checkout, required),
#      LANE_OWNER_WT_ROOT (default <main checkout>-wt), LANE_OWNER_USER and
#      LANE_OWNER_GROUP (default the main checkout's owner and group),
#      LANE_OWNER_ALSO (the second allowed owner, default the caller),
#      LANE_OWNER_SKIP (comma list of tree names left alone),
#      LANE_OWNER_SUDO (default "sudo -n", "" as root)
# Out: one OK | PLAN | FIXED | FAIL | SKIP line per tree, then a summary.
# Exit: 0 done, 1 a tree still off the layout after the fix, 2 refused.
set -uo pipefail

refuse() { echo "lane-tree-owner REFUSED: $*" >&2; exit 2; }
dry="${DRY_RUN:-1}"
case "$dry" in 0|1) ;; *) refuse "DRY_RUN must be 0 or 1, got '$dry'" ;; esac
repo="${LANE_OWNER_REPO:?LANE_OWNER_REPO must be set}"
common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ||
  refuse "$repo is not a git checkout"
common="$(readlink -f "$common")"
main="$(dirname "$common")"
root="${LANE_OWNER_WT_ROOT:-${main}-wt}"
[ -d "$root" ] || refuse "no worktree root $root"
root="$(readlink -f "$root")"
owner="${LANE_OWNER_USER:-$(stat -c %U "$main")}"
group="${LANE_OWNER_GROUP:-$(stat -c %G "$main")}"
also="${LANE_OWNER_ALSO-$(id -un)}"; [ -n "$also" ] || also="$owner"
getent passwd "$owner" >/dev/null 2>&1 || refuse "no OS user '$owner'"
getent passwd "$also" >/dev/null 2>&1 || refuse "no OS user '$also'"
getent group "$group" >/dev/null 2>&1 || refuse "no OS group '$group'"
if [ -n "${LANE_OWNER_SUDO+x}" ]; then sudo_pfx="$LANE_OWNER_SUDO"
elif [ "$(id -u)" = 0 ]; then sudo_pfx=""
else sudo_pfx="sudo -n"; fi

# The files the repair may touch in D G: dirs, symlinks, single-link files.
own_set() { find "$1" "$2" -xdev \( -type d -o -type l -o -links 1 \) "${@:3}" 2>/dev/null; }
count() { own_set "$@" -printf 'x\n' | wc -l; }
# off_owner: the find test for a file whose owner or group is off the layout
off_owner=( \( ! -group "$group" -o \( ! -user "$owner" ! -user "$also" \) \) )
# off D G: "<owner/group off> <not g+w> <dirs not g+s> <kept hard links>"
off() {
  printf '%s %s %s %s' \
    "$(count "$1" "$2" "${off_owner[@]}")" \
    "$(count "$1" "$2" ! -type l ! -perm -g+w)" \
    "$(find "$1" "$2" -xdev -type d ! -perm -g+s -printf 'x\n' 2>/dev/null | wc -l)" \
    "$(find "$1" "$2" -xdev -type f -links +1 -printf 'x\n' 2>/dev/null | wc -l)"
}

# gitdir_of D: the gitdir a lane tree D names, when it is one of this repo's
# linked worktrees that names D back; else a reason on stdout, return 1.
gitdir_of() {
  local d="$1" g back
  [ -L "$d" ] && { echo "a symlink"; return 1; }
  [ -f "$d/.git" ] || { echo "no .git file (not a linked worktree)"; return 1; }
  g="$(sed -n '1s/^gitdir: //p' "$d/.git")"
  [ -n "$g" ] && [ -d "$g" ] || { echo "its gitdir '${g}' is missing"; return 1; }
  g="$(readlink -f "$g")"
  case "$g" in "$common"/worktrees/*) ;; *) echo "its gitdir $g is not under $common/worktrees"; return 1 ;; esac
  back="$(readlink -f "$(dirname "$(head -n 1 "$g/gitdir" 2>/dev/null)")" 2>/dev/null)"
  [ "$back" = "$(readlink -f "$d")" ] || { echo "its gitdir names another tree (${back:-none})"; return 1; }
  printf '%s' "$g"
}

# fix D G: chown -h owner:group what is off, chmod g+rwX (not symlinks), g+s on dirs.
fix() {
  # shellcheck disable=SC2086 # sudo_pfx is a word list by design ("sudo -n")
  own_set "$1" "$2" "${off_owner[@]}" -print0 | xargs -0 -r $sudo_pfx chown -h "${owner}:${group}" --
  # shellcheck disable=SC2086
  own_set "$1" "$2" ! -type l -print0 | xargs -0 -r $sudo_pfx chmod g+rwX --
  # shellcheck disable=SC2086
  find "$1" "$2" -xdev -type d -print0 | xargs -0 -r $sudo_pfx chmod g+s --
}

n=0; ok=0; plan=0; fixed=0; failed=0; skipped=0
for d in "$root"/*/; do
  d="${d%/}"; [ -e "$d" ] || continue
  name="${d##*/}"; n=$((n + 1))
  case ",${LANE_OWNER_SKIP:-}," in *",$name,"*) echo "SKIP  $name named in LANE_OWNER_SKIP"; skipped=$((skipped + 1)); continue ;; esac
  [ "$(readlink -f "$d")" = "$main" ] && { echo "SKIP  $name the main checkout"; skipped=$((skipped + 1)); continue; }
  g="$(gitdir_of "$d")" || { echo "SKIP  $name $g"; skipped=$((skipped + 1)); continue; }
  read -r o w s k <<<"$(off "$d" "$g")"
  if [ "$o" -eq 0 ] && [ "$w" -eq 0 ] && [ "$s" -eq 0 ]; then
    echo "OK    $name ${owner}|${also}:${group} g+w setgid (kept $k hard-linked)"; ok=$((ok + 1)); continue
  fi
  what="chown -h ${owner}:${group} $o, chmod g+rwX $w, g+s $s dirs; kept $k hard-linked; in $d and $g"
  if [ "$dry" = 1 ]; then echo "PLAN  $name $what"; plan=$((plan + 1)); continue; fi
  fix "$d" "$g"
  read -r o2 w2 s2 _ <<<"$(off "$d" "$g")"
  if [ "$o2" -eq 0 ] && [ "$w2" -eq 0 ] && [ "$s2" -eq 0 ]; then echo "FIXED $name $what"; fixed=$((fixed + 1))
  else echo "FAIL  $name still off: owner/group $o2, g+w $w2, g+s $s2"; failed=$((failed + 1)); fi
done
echo "lane-tree-owner: root=$root owner=${owner}|${also}:${group} trees=$n ok=$ok planned=$plan fixed=$fixed failed=$failed skipped=$skipped dry_run=$dry"
[ "$failed" -eq 0 ]
