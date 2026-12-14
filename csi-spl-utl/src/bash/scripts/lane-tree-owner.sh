#!/usr/bin/env bash
# lane-tree-owner.sh (SPL-7955): one tree, one owner. Every lane worktree
# under LANE_OWNER_WT_ROOT and its gitdir (<common .git>/worktrees/<id>) get
# the one owner LANE_OWNER_USER (default: the caller, the agent user). Only a
# linked worktree of THIS repo is touched: its .git file must name a gitdir
# under this repo's common dir, and that gitdir must name the tree back. Never
# the main checkout, the common .git, a symlink, or anything outside the root.
# Rule: csi-spl-doc/doc/md/one-tree-one-owner.md.
#
# Env: DRY_RUN (1 default | 0), LANE_OWNER_REPO (a checkout, required),
#      LANE_OWNER_WT_ROOT (default <main checkout>-wt), LANE_OWNER_USER
#      (default the caller), LANE_OWNER_SUDO (default "sudo -n", "" as root),
#      LANE_OWNER_SKIP (comma list of tree names left alone, e.g. a lane that
#      asked not to be touched)
# Out: one OK | PLAN | FIXED | FAIL | SKIP line per tree, then a summary.
# Exit: 0 done, 1 a chown left a foreign file, 2 refused.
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
owner="${LANE_OWNER_USER:-$(id -un)}"
getent passwd "$owner" >/dev/null 2>&1 || refuse "no OS user '$owner'"
if [ -n "${LANE_OWNER_SUDO+x}" ]; then sudo_pfx="$LANE_OWNER_SUDO"
elif [ "$(id -u)" = 0 ]; then sudo_pfx=""
else sudo_pfx="sudo -n"; fi

# owners D G: "user:count,..." over the tree and its gitdir
owners() { find "$1" "$2" -xdev -printf '%u\n' 2>/dev/null | sort | uniq -c | awk '{printf "%s%s:%s", (NR>1?",":""), $2, $1}'; }
# foreign D G: how many files there are not the owner's
foreign() { find "$1" "$2" -xdev ! -user "$owner" -printf 'x\n' 2>/dev/null | wc -l; }

# gitdir_of D: the gitdir a lane tree D names, when it is one of this repo's
# linked worktrees that names D back; else empty and a reason on stdout.
gitdir_of() {
  local d="$1" g back
  [ -L "$d" ] && { echo "SKIP-WHY a symlink"; return 1; }
  [ -f "$d/.git" ] || { echo "SKIP-WHY no .git file (not a linked worktree)"; return 1; }
  g="$(sed -n '1s/^gitdir: //p' "$d/.git")"
  [ -n "$g" ] && [ -d "$g" ] || { echo "SKIP-WHY its gitdir '${g}' is missing"; return 1; }
  g="$(readlink -f "$g")"
  case "$g" in "$common"/worktrees/*) ;; *) echo "SKIP-WHY its gitdir $g is not under $common/worktrees"; return 1 ;; esac
  back="$(readlink -f "$(dirname "$(head -n 1 "$g/gitdir" 2>/dev/null)")" 2>/dev/null)"
  [ "$back" = "$(readlink -f "$d")" ] || { echo "SKIP-WHY its gitdir names another tree (${back:-none})"; return 1; }
  printf '%s' "$g"
}

n=0; ok=0; plan=0; fixed=0; failed=0; skipped=0
for d in "$root"/*/; do
  d="${d%/}"; [ -e "$d" ] || continue
  name="${d##*/}"; n=$((n + 1))
  case ",${LANE_OWNER_SKIP:-}," in *",$name,"*) echo "SKIP  $name named in LANE_OWNER_SKIP"; skipped=$((skipped + 1)); continue ;; esac
  [ "$(readlink -f "$d")" = "$main" ] && { echo "SKIP  $name the main checkout"; skipped=$((skipped + 1)); continue; }
  g="$(gitdir_of "$d")" || { echo "SKIP  $name ${g#SKIP-WHY }"; skipped=$((skipped + 1)); continue; }
  f="$(foreign "$d" "$g")"
  if [ "$f" -eq 0 ]; then echo "OK    $name one owner ($owner)"; ok=$((ok + 1)); continue; fi
  was="$(owners "$d" "$g")"
  if [ "$dry" = 1 ]; then
    echo "PLAN  $name chown -R -h $owner: $f foreign files (owners $was) in $d and $g"
    plan=$((plan + 1)); continue
  fi
  # shellcheck disable=SC2086 # sudo_pfx is a word list by design ("sudo -n")
  $sudo_pfx chown -R -h "$owner" -- "$d" "$g" 2>/dev/null
  left="$(foreign "$d" "$g")"
  if [ "$left" -eq 0 ]; then echo "FIXED $name $f files to $owner (was $was)"; fixed=$((fixed + 1))
  else echo "FAIL  $name $left files still not $owner's (was $was)"; failed=$((failed + 1)); fi
done
echo "lane-tree-owner: root=$root owner=$owner trees=$n one-owner=$ok planned=$plan fixed=$fixed failed=$failed skipped=$skipped dry_run=$dry"
[ "$failed" -eq 0 ]
