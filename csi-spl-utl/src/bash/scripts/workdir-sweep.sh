#!/usr/bin/env bash
# workdir-sweep.sh - the disk guard's half of the deferred lane cleanup: remove
# the finished lanes' working directories listed in the box's table
# ($SPOOL_ROOT/workdirs.tsv, written by workdir-register.sh from the retire)
# once they are old enough. Owner HUM-10, t1 37349c9b msg ec060ebc
# (2026-10-16): lanes keep their work after the push, "something might happen
# after the push, and the work needs to be fixed"; the guard deletes
# "working directories older than 24 hours".
#
# A row's directory is removed only when ALL hold:
#   - its finished_at is older than WORKDIR_SWEEP_AGE_H (24) hours, or, at
#     the CRITICAL disk level (the lowest free % of the mounts at or under
#     WORKDIR_SWEEP_CRIT_FREE_PCT, 8), WORKDIR_SWEEP_CRIT_AGE_H (6) hours;
#   - no process has its cwd or an open fd under it (every process's /proc,
#     read via sudo -n; a scan that cannot read them all removes nothing);
#   - worktree: it is a LINKED worktree still on the row's branch and clean
#     (git status empty). It goes through `git worktree remove` (never
#     --force, never rm -rf), as its owner; then `git branch -d` (a merged
#     branch only: an unmerged one stays, with its commits);
#   - scratch: a real dir <WORKDIR_SWEEP_TMP>/claude-<uid>/<name>;
#     var-tmp: a top-level entry of WORKDIR_SWEEP_VARTMP_ROOT; either is
#     removed as its owner (sudo -n -u, after chmod -R u+rwX: a 0644 subdir
#     gets its x bit back), never one owned by root. When the owner's rm
#     leaves it (a subtree of another agent user, an owner uid with no user),
#     root may remove that same path (sudo -n, rm --one-file-system): only
#     when WORKDIR_SWEEP_ROOT_RM=1 (off by default) and WORKDIR_SWEEP_SUDO=1,
#     the path is its own realpath (no symlink on the way) and no entry in
#     the tree is root's. Off, such a tree stays a WARN, as before.
# A worktree row on a disk that is over WORKDIR_SWEEP_PRESS_USED_PCT % used
# (df's Use% of the mount that holds it) goes sooner, after
# WORKDIR_SWEEP_PRESS_AGE_H hours (SPL-9907). Before the normal limit it must
# also have no commit that is on no remote branch, no tmux window on this box
# and no role or desk id. Scratch and var-tmp rows keep the normal limit.
# A row whose agent a priority 1 ask paused ($SPOOL_ROOT/<agent>/lifetime/
# paused.json, spec 150 3.4.1, row B16b) is KEEP paused, at any age or disk.
# Otherwise the row stays and one KEEP line says why. A removed or vanished
# directory's row is dropped; so is a worktree now on another branch (a new
# lane holds it). Rows go oldest first. A path this user cannot see (another
# user's 0700 /tmp/claude-<uid>, SPL-4463) is asked of root (sudo -n); when
# neither can tell, it is KEEP unknown, never gone.
#
# Untabled worktrees (SPL-2856; WORKDIR_SWEEP_ORPHANS=1, off by default): a
# dir <wt root>/<agent id> with no table row (a lane retired before the table
# existed, or whose record named no worktree) is swept as an "orphan-worktree"
# row on its current branch, aged from its last activity (the newest of the
# dir's and its git HEAD's mtime and the time IN its last reflog entry: a
# reflog expire or a git status rewrites the HEAD log and the index files
# without any work), under every rule above, and
# also KEPT when it is a role id (001-003, any letter, legacy CLE-001 too), a
# desk id (SPL_DESK_AGENT_IDS), named by a tmux window on THIS box (ids repeat
# across boxes: the box-local dir and the local tmux decide, never the bare
# id), or holds commits on no remote branch (unpushed). A name that is not an
# agent id is not listed. Nothing is dropped from the table for it.
#
#   DRY_RUN=1 (default) | 0
#   WORKDIR_TABLE              default $SPOOL_ROOT/workdirs.tsv
#   WORKDIR_SWEEP_AGE_H        default 24
#   WORKDIR_SWEEP_CRIT_AGE_H   default 6
#   WORKDIR_SWEEP_CRIT_FREE_PCT default 8 (the critical level: free % <= it)
#   WORKDIR_SWEEP_FREE_PCT     the measured free % (the box sweep passes its
#                              own; tests plant one); default: measured over
#                              WORKDIR_SWEEP_MOUNTS ("/ /mnt/data /tmp")
#   WORKDIR_SWEEP_PRESS_USED_PCT / _PRESS_AGE_H  no default (the action reads
#                              both from cnf); either one unset: off
#   WORKDIR_SWEEP_PRESS_ONLY   1: do nothing unless a worktree's disk is over it
#   WORKDIR_SWEEP_USED_PCT     the used % of every worktree's disk (tests)
#   WORKDIR_SWEEP_TMP          default /tmp
#   WORKDIR_SWEEP_VARTMP_ROOT  default /var/tmp
#   WORKDIR_SWEEP_SUDO         1 (default) | 0: only this user's processes and dirs
#   WORKDIR_REGISTER           the table writer (default the orc's workdir-register.sh)
#   WORKDIR_SWEEP_ORPHANS      0 (default) | 1: also sweep the untabled worktrees
#   WORKDIR_SWEEP_ROOT_RM      0 (default) | 1: root removes a candidate tree its
#                              owner's rm left (needs WORKDIR_SWEEP_SUDO=1)
#   WORKDIR_SWEEP_WT_ROOT      the lane roots, colon separated; default the
#                              spawner's rule (spl_wt_roots, SPL-8353): this
#                              box's cnf env.box.lane_wt_root_by_box root,
#                              then "<main checkout>-wt"
#   WORKDIR_SWEEP_WINDOWS      a file of window names (tests); default the box
#                              user's tmux (WORKDIR_SWEEP_TMUX_SOCKET)
#   SPOOL_NOW                  the clock (tests)
#
# One PLAN|REMOVE / KEEP / DROP line per row, an ALERT line at the critical
# level, a DONE line. Exit 0 done; 2 usage or a refusal (nothing removed).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

self_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
dry="${DRY_RUN:-1}"
table="${WORKDIR_TABLE:-${SPOOL_ROOT:-/var/spool-hub}/workdirs.tsv}"
age_h="${WORKDIR_SWEEP_AGE_H:-24}" crit_age_h="${WORKDIR_SWEEP_CRIT_AGE_H:-6}"
crit_pct="${WORKDIR_SWEEP_CRIT_FREE_PCT:-8}"
tmp_root="${WORKDIR_SWEEP_TMP:-/tmp}" vartmp_root="${WORKDIR_SWEEP_VARTMP_ROOT:-/var/tmp}"
use_sudo="${WORKDIR_SWEEP_SUDO:-1}"
register="${WORKDIR_REGISTER:-$self_dir/../../../../csi-spl-orc/src/bash/features/spawn-agents/scripts/workdir-register.sh}"
orphans="${WORKDIR_SWEEP_ORPHANS:-0}"
case "$orphans" in true) orphans=1 ;; false|'') orphans=0 ;; esac
root_rm="${WORKDIR_SWEEP_ROOT_RM:-0}"
case "$root_rm" in true) root_rm=1 ;; false|'') root_rm=0 ;; esac

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
refuse() { say "REFUSE $*: nothing removed"; exit 2; }
as_root() { if [[ "$use_sudo" == 1 && "$(id -u)" != 0 ]]; then sudo -n -- "$@"; else "$@"; fi; }
# as_owner <owner> <cmd...>: run as the dir's owner (git and rm alike)
as_owner() { if [[ "$1" == "$(id -un)" ]]; then shift; "$@"; else local o="$1"; shift; sudo -n -u "$o" -- "$@"; fi; }
g() { as_owner "$1" env GIT_TERMINAL_PROMPT=0 timeout 60 git -c safe.directory='*' -C "$2" "${@:3}"; }
# seen <path>: y it exists, n it is gone, empty when nobody can tell: its
# parent is not searchable by this user (another user's 0700 scratch root)
# and root cannot be asked. Never "gone" for a path we cannot see.
seen() {
  if [[ -e "$1" || -L "$1" ]]; then echo y; return; fi
  if [[ -d "${1%/*}" && -x "${1%/*}" ]]; then echo n; return; fi
  [[ "$use_sudo" == 1 ]] || return 0
  as_root sh -c '{ [ -e "$1" ] || [ -L "$1" ]; } && echo y || echo n' _ "$1" 2>/dev/null
}

[[ "$dry" == 0 || "$dry" == 1 ]] || refuse "DRY_RUN must be 0 or 1, got '$dry'"
[[ "$use_sudo" == 0 || "$use_sudo" == 1 ]] || refuse "WORKDIR_SWEEP_SUDO must be 0 or 1, got '$use_sudo'"
[[ "$orphans" == 0 || "$orphans" == 1 ]] || refuse "WORKDIR_SWEEP_ORPHANS must be 0 or 1, got '$orphans'"
[[ "$root_rm" == 0 || "$root_rm" == 1 ]] || refuse "WORKDIR_SWEEP_ROOT_RM must be 0 or 1, got '$root_rm'"
for v in "$age_h" "$crit_age_h" "$crit_pct"; do
  [[ "$v" =~ ^[0-9]+$ ]] && (( v >= 1 )) || refuse "the age and free % limits must be whole numbers >= 1, got '$v'"
done
(( crit_age_h <= age_h )) || refuse "WORKDIR_SWEEP_CRIT_AGE_H ($crit_age_h) must not exceed WORKDIR_SWEEP_AGE_H ($age_h)"
press_pct="${WORKDIR_SWEEP_PRESS_USED_PCT:-}" press_age_h="${WORKDIR_SWEEP_PRESS_AGE_H:-}"
for v in "$press_pct" "$press_age_h"; do
  [[ -z "$v" ]] || { [[ "$v" =~ ^[0-9]+$ ]] && (( v >= 1 )); } || refuse "the over-the-limit used % and age must be whole numbers >= 1, got '$v'"
done
[[ -f "$register" ]] || refuse "no table writer $register"
[[ -e "$table" || "$orphans" == 1 ]] || { say "OK no table $table: nothing to sweep"; exit 0; }
[[ -e "$table" ]] || table=/dev/null
[[ -r "$table" ]] || refuse "cannot read the table $table"

# pressed[<path>]=<used %>: the listed worktrees whose disk is over press_pct
declare -A pressed=()
press_max=0
if [[ -n "$press_pct" && -n "$press_age_h" ]]; then
  mapfile -t wt_rows < <(awk -F'\t' '$2 == "worktree" { print $1 }' "$table")
  while [[ ${#wt_rows[@]} -gt 0 ]] && read -r u p; do
    u="${WORKDIR_SWEEP_USED_PCT:-${u%\%}}"
    [[ "$u" =~ ^[0-9]+$ ]] && (( u > press_pct )) || continue
    pressed["$p"]="$u"; (( u <= press_max )) || press_max="$u"
  done < <(df --output=pcent,file -- "${wt_rows[@]}" 2>/dev/null | sed 1d)
fi
[[ "${WORKDIR_SWEEP_PRESS_ONLY:-0}" != 1 || ${#pressed[@]} -gt 0 ]] || exit 0

# free_pct - "<lowest free %> <its mount>"
free_pct() {
  if [[ -n "${WORKDIR_SWEEP_FREE_PCT:-}" ]]; then echo "$WORKDIR_SWEEP_FREE_PCT planted"; return; fi
  local m
  for m in ${WORKDIR_SWEEP_MOUNTS:-/ /mnt/data /tmp}; do
    [[ -d "$m" ]] && df -P "$m" | awk -v m="$m" 'NR==2 && $2 > 0 { printf "%d %s\n", 100 * $4 / $2, m }'
  done | sort -n | sed -n 1p
}
read -r fpct fmount <<<"$(free_pct)"
[[ "$fpct" =~ ^[0-9]+$ ]] || { say "WARN cannot measure the free space: the normal ${age_h} h limit holds"; fpct=100 fmount=unmeasured; }
level=normal limit_h="$age_h"
if (( fpct <= crit_pct )); then
  level=crit limit_h="$crit_age_h"
fi

[[ "$use_sudo" == 0 || "$(id -u)" == 0 ]] || sudo -n true 2>/dev/null || refuse "no sudo -n: cannot read every process's cwd and fds"
held="$(mktemp)" orph="$(mktemp)" wins="$(mktemp)"; trap 'rm -f "$held" "$orph" "$wins"' EXIT
as_root find /proc -mindepth 2 -maxdepth 3 \( -path '/proc/[0-9]*/cwd' -o -path '/proc/[0-9]*/fd/*' \) \
  -printf '%l\n' 2>/dev/null | sort -u >"$held"
is_held() { grep -qxF -e "$1" "$held" || grep -qF -e "$1/" "$held"; }

now="$(date -u -d "${SPOOL_NOW:-now}" +%s)"

# ---- untabled worktrees (WORKDIR_SWEEP_ORPHANS=1) ----------------------------
id_rx='^([acgmq]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)$'
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh
desk_ids="$( . "$self_dir/../../../../csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh" 2>/dev/null; echo "${SPL_DESK_AGENT_IDS:-}")"
# windows_list: the window names of this box's tmux; rc 1 when it cannot be read
windows_list() {
  [[ -n "${WORKDIR_SWEEP_WINDOWS:-}" ]] && { cat -- "$WORKDIR_SWEEP_WINDOWS"; return; }
  local u sock
  u="$(stat -c %U "${SPOOL_ROOT:-/var/spool-hub}" 2>/dev/null)"
  case "$u" in ''|root|UNKNOWN) u="$(id -un)" ;; esac
  sock="${WORKDIR_SWEEP_TMUX_SOCKET:-/tmp/tmux-$(id -u "$u")/default}"
  [[ -S "$sock" ]] || return 0
  as_owner "$u" tmux -u -S "$sock" list-windows -a -F '#{window_name}'
}
# orphan_why <id>: empty when an untabled (or early) dir of that id may be swept
orphan_why() {
  case "${1#*-}" in 1|01|001|2|02|002|3|03|003) echo "role-id (roles are rotated, never swept)"; return ;; esac
  case " $desk_ids " in *" $1 "*) echo "desk-id"; return ;; esac
  grep -qE "(^|[^A-Za-z0-9])$1([^0-9]|\$)" "$wins" && echo "live-window (a tmux window on this box carries $1)"
}
# last_active <path> <owner>: epoch of the newest of the dir's and its git
# HEAD's mtime and the time recorded in its last reflog entry
last_active() {
  local gd rl; gd="$(g "$2" "$1" rev-parse --absolute-git-dir 2>/dev/null)"
  rl="$(g "$2" "$1" reflog -1 --date=unix --format=%gd 2>/dev/null)"; rl="${rl//[^0-9]/}"
  { stat -c %Y -- "$1" ${gd:+"$gd/HEAD"} 2>/dev/null; [[ -z "$rl" ]] || echo "$rl"; } | sort -n | tail -1
}
[[ -z "$press_age_h" ]] || (( press_age_h < limit_h )) || pressed=()
wins_ok=1
[[ "$orphans" != 1 && ${#pressed[@]} == 0 ]] || windows_list >"$wins" 2>/dev/null || wins_ok=0
if [[ "$wins_ok" == 0 && ${#pressed[@]} -gt 0 ]]; then
  say "WARN cannot read this box's tmux windows: the ${limit_h} h limit holds for every worktree"; pressed=()
fi
n_orph=0
if [[ "$orphans" == 1 ]]; then
  wt_roots="${WORKDIR_SWEEP_WT_ROOT:-}"
  if [[ -z "$wt_roots" ]]; then
    main="$(git -c safe.directory='*' -C "$self_dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    main="${main%/.git}"
    if [[ -n "$main" ]]; then
      # shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh
      source "$self_dir/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh" 2>/dev/null &&
        wt_roots="$(spl_wt_roots "$main" | paste -sd:)"
      wt_roots="${wt_roots:-${main}-wt}"
    fi
  fi
  if [[ "$wins_ok" == 0 ]]; then say "WARN orphans: cannot read this box's tmux windows: untabled worktrees not swept"
  else
    IFS=: read -r -a wt_root_list <<<"$wt_roots"
    [[ ${#wt_root_list[@]} -gt 0 ]] || wt_root_list=("")
    for wt_root in "${wt_root_list[@]}"; do
      if [[ -z "$wt_root" || ! -d "$wt_root" ]]; then say "WARN orphans: no worktree root '${wt_root}': untabled worktrees not swept there"; continue; fi
      n_skip=0 n_here=0
      for d in "${wt_root%/}"/*; do
        [[ -e "$d" || -L "$d" ]] || continue
        id="${d##*/}"
        [[ "$id" =~ $id_rx ]] || { n_skip=$((n_skip + 1)); continue; }
        awk -F'\t' -v p="$d" '$1 == p { f = 1 } END { exit !f }' "$table" && continue
        o="$(stat -c %U -- "$d" 2>/dev/null)" br="" t=""
        [[ -L "$d" || -z "$o" || "$o" == root ]] || { br="$(g "$o" "$d" symbolic-ref -q --short HEAD 2>/dev/null)"; t="$(last_active "$d" "$o")"; }
        t="$(date -u -d "@${t:-$(stat -c %Y -- "$d" 2>/dev/null || echo 0)}" +%Y-%m-%dT%H:%M:%SZ)"
        printf '%s\x1f%s\x1fworktree\x1f%s\x1f-\x1f%s\x1f%s\x1fo\n' "$t" "$d" "$id" "$br" "$t" >>"$orph"
        n_orph=$((n_orph + 1)) n_here=$((n_here + 1))
      done
      say "INFO orphans: root=$wt_root untabled=$n_here not-an-agent-id=$n_skip"
    done
  fi
fi

say "START table=$table dry_run=$dry level=$level free=${fpct}% ($fmount) limit_h=$limit_h rows=$(awk '!/^#/ && NF' "$table" | wc -l) orphans=$n_orph"
[[ "$level" == crit ]] && say "ALERT critical disk: ${fpct}% free ($fmount) <= ${crit_pct}%: lane workdirs older than ${crit_age_h} h (not ${age_h} h) are removed, oldest first"
[[ ${#pressed[@]} == 0 ]] || say "ALERT disk over ${press_pct}% used (${press_max}%): finished worktrees older than ${press_age_h} h (not ${limit_h} h) are removed, oldest first"

drop() { [[ "$dry" == 1 ]] && { say "PLAN drop-row $2 $1"; return; }; bash "$register" drop "$1" && say "DROP $2 $1"; }

# worktree_why <path> <owner> <branch> [o]: empty when it may go, else the
# reason; "o" (an untabled or an early one) also keeps commits on no remote branch
worktree_why() {
  local p="$1" o="$2" br="$3" gd cd cur un
  gd="$(g "$o" "$p" rev-parse --absolute-git-dir 2>/dev/null)" || { echo "not-a-git-worktree"; return; }
  cd="$(g "$o" "$p" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  [[ -n "$cd" && "$gd" != "$cd" ]] || { echo "main-checkout (never removed)"; return; }
  [[ "$(g "$o" "$p" rev-parse --show-toplevel 2>/dev/null)" == "$p" ]] || { echo "not-the-worktree-top"; return; }
  cur="$(g "$o" "$p" symbolic-ref -q --short HEAD 2>/dev/null)"
  [[ -z "$br" || "$cur" == "$br" ]] || { echo "reused (now on ${cur:-a detached HEAD}, listed on $br)"; return; }
  [[ -z "$(g "$o" "$p" status --porcelain --untracked-files=all 2>/dev/null)" ]] || { echo "dirty (git status not empty; branch ${cur:-?} not removed)"; return; }
  [[ "${4:-}" == o ]] || return 0
  un="$(g "$o" "$p" rev-list -n 1 HEAD --not --remotes 2>/dev/null)" || { echo "unpushed-unknown (git cannot tell if HEAD is on a remote branch)"; return; }
  [[ -z "$un" ]] || echo "unpushed (HEAD has commits on no remote branch)"
}

n_rm=0 kb_rm=0 n_keep=0
# Fields joined by \x1f, not a tab: a tab is IFS white space, so read would
# fold an empty branch and shift finished_at into its place.
while IFS=$'\x1f' read -r -u 3 p kind agent box br at src; do
  [[ -n "$p" ]] || continue
  kind_l="$kind"
  if [[ "$src" == o ]]; then
    kind_l="orphan-worktree"
    why="$(orphan_why "$agent")"
    [[ -z "$why" ]] || { say "KEEP $why $kind_l $p ($agent)"; n_keep=$((n_keep + 1)); continue; }
  fi
  # spec 150 3.4.1 (row B16b, Q7 = A): a lane a priority 1 ask paused keeps
  # every dir until it resumes (its paused.json goes then), at any age and disk
  if [[ "$agent" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ && -e "${SPOOL_ROOT:-/var/spool-hub}/$agent/lifetime/paused.json" ]]; then
    say "KEEP paused (${SPOOL_ROOT:-/var/spool-hub}/$agent/lifetime/paused.json) $kind_l $p ($agent)"; n_keep=$((n_keep + 1)); continue
  fi
  t="$(date -u -d "$at" +%s 2>/dev/null)" || { say "KEEP bad-finished-at '$at' $p"; n_keep=$((n_keep + 1)); continue; }
  age=$(( (now - t) / 3600 ))
  case "$(seen "$p")" in
    n) drop "$p" "gone"; continue ;;
    y) ;;
    *) say "KEEP unknown (cannot see it as $(id -un), not gone) $kind_l $p ($agent)"; n_keep=$((n_keep + 1)); continue ;;
  esac
  row_h="$limit_h" strict="$src"
  if [[ "$src" == t && "$kind" == worktree && -n "${pressed[$p]:-}" ]]; then
    row_h="$press_age_h"; (( now - t >= limit_h * 3600 )) || strict=o
  fi
  if (( now - t < row_h * 3600 )); then say "KEEP fresh ${age}h<${row_h}h $kind_l $p ($agent)"; n_keep=$((n_keep + 1)); continue; fi
  why="" owner="$(stat -c %U -- "$p" 2>/dev/null || as_root stat -c %U -- "$p" 2>/dev/null)" || why="unreadable"
  if [[ -z "$why" ]]; then
    if [[ -L "$p" ]] || as_root test -L "$p"; then why="symlink"
    elif [[ "$owner" == root ]]; then why="root-owned"
    elif [[ "$use_sudo" == 0 && "$owner" != "$(id -un)" ]]; then why="not-ours (owner $owner)"
    elif is_held "$p"; then why="in-use (a process has its cwd or an open file under it)"
    else
      case "$kind" in
        worktree) [[ "$strict" != o || "$src" == o ]] || why="$(orphan_why "$agent")"
                  [[ -n "$why" ]] || why="$(worktree_why "$p" "$owner" "$br" "$strict")"
                  [[ "$why" == reused* ]] && { drop "$p" "$why"; continue; } ;;
        scratch)  [[ "${p%/*}" =~ ^"${tmp_root%/}"/claude-[0-9]+$ ]] && as_root test -d "$p" || why="not-a-scratch-dir (not ${tmp_root%/}/claude-<uid>/<name>)" ;;
        var-tmp)  [[ "${p%/*}" == "${vartmp_root%/}" && "${p##*/}" != .* ]] || why="not-a-var-tmp-entry (not a top-level entry of ${vartmp_root%/})" ;;
        *)        why="unknown-kind '$kind'" ;;
      esac
    fi
  fi
  if [[ -n "$why" ]]; then say "KEEP $why $kind_l $p ($agent, ${age}h)"; n_keep=$((n_keep + 1)); continue; fi
  kb="$(as_root du -sk -- "$p" 2>/dev/null | cut -f1)"; kb="${kb:-0}"
  if [[ "$dry" == 1 ]]; then
    say "PLAN remove ${kb}KB $kind_l $p ($agent, ${age}h)${br:+ branch $br}"
  else
    if [[ "$kind" == worktree ]]; then
      cd_="$(g "$owner" "$p" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
      g "$owner" "${cd_%/.git}" worktree remove "$p" >/dev/null 2>&1 || { say "KEEP git-worktree-remove-refused worktree $p ($agent)"; n_keep=$((n_keep + 1)); continue; }
      [[ -z "$br" ]] || g "$owner" "${cd_%/.git}" branch -d "$br" >/dev/null 2>&1 || say "INFO branch $br kept: git branch -d refused (not merged)"
    else
      as_owner "$owner" chmod -R u+rwX -- "$p" 2>/dev/null; as_owner "$owner" rm -rf -- "$p" 2>/dev/null
      if [[ "$(seen "$p")" != n && "$root_rm" == 1 && "$use_sudo" == 1 ]] && ! as_root test -L "$p" \
         && [[ "$(as_root realpath -e -- "$p" 2>/dev/null)" == "$p" ]] \
         && ru="$(as_root find "$p" -xdev -uid 0 -print -quit 2>/dev/null)" && [[ -z "$ru" ]]; then
        as_root rm -rf --one-file-system -- "$p" 2>/dev/null \
          && say "INFO $p: the owner's rm left files it cannot remove (owner $owner): removed as root"
      fi
      [[ "$(seen "$p")" != n ]] && { say "WARN could not remove $p (owner $owner)"; n_keep=$((n_keep + 1)); continue; }
    fi
    say "REMOVE ${kb}KB $kind_l $p ($agent, ${age}h)${br:+ branch $br}"
    [[ "$src" == o ]] || bash "$register" drop "$p" || say "WARN the row of $p was not dropped"
  fi
  n_rm=$((n_rm + 1)); kb_rm=$((kb_rm + kb))
done 3< <({ awk -F'\t' -v OFS='\x1f' '!/^#/ && NF { print $6, $1, $2, $3, $4, $5, $6, "t" }' "$table"; cat "$orph"; } | sort -t$'\x1f' -k1,1 | cut -d$'\x1f' -f2-)
say "DONE level=$level $([[ "$dry" == 1 ]] && echo would-remove || echo removed)=$n_rm ($((kb_rm / 1024)) MB) kept=$n_keep"
