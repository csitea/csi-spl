#!/usr/bin/env bash
# home-review-scratch-sweep.sh - remove the review and mutation scratch dirs
# that reviewer seats leave in a box user's home (SPL-7105, rows C1 + C2 of
# the box disk table of 2026-12-03: 141 dirs, 43 GB at the top of one home,
# 12.6 GB more in ~/tmp, ~/.cache and ~/scratch). A seat clones or adds a
# worktree in $HOME instead of /tmp, /var/tmp or the lane worktree root, so
# no other sweep ever looks there.
#
# A dir directly under one of HOME_SCRATCH_ROOTS goes only when ALL hold:
#   - name: it matches HOME_SCRATCH_RE (rv, rev, review, r7, rNN-NN, mut,
#     crc, scratch, tmp-r7, tmp-review, or an agent id such as c-123 / g416
#     at its start), is a real dir (not a symlink), and every file in it is
#     the running user's (a run never touches another user's files);
#   - owner: no agent id in its name is a live lane (lane-map.sh --json
#     --all, the hub answered) or a registry.tsv row; an unread lane map
#     keeps everything;
#   - idle: nothing in it changed in the last HOME_SCRATCH_AGE_H hours (a
#     .git dir's own mtime and .git/index do not count: a git status that
#     refreshes an index changes them);
#   - unheld: no process has its cwd or an open file under it (/proc, read
#     with sudo -n; a scan that reads nothing removes nothing);
#   - cache: a name ending in -gocache or -gotmp is a Go cache: no git check;
#   - git: every git repo in it (a clone or a linked worktree) reads, is
#     clean (no tracked change, no untracked file; ignored files go), has no
#     stash and is not locked, and every commit of its HEAD (a clone: also
#     every local branch and tag) is on a branch origin has NOW (one `git
#     ls-remote origin` of HOME_SCRATCH_REPO per run) or has a patch-id twin
#     on origin's master of the last HOME_SCRATCH_TWIN_DAYS days;
#   - no git at all: kept as no-git, unless HOME_SCRATCH_NOGIT=1.
# A dir that goes: each linked worktree in it through `git worktree remove`
# (no --force) of its own repo, then the rest with rm -rf --one-file-system,
# after a fresh /proc scan. Anything else: one KEEP line with the reason. By
# hand only: no cron and no sweep step runs it.
#
#   DRY_RUN=1 (default) | 0
#   HOME_SCRATCH_ROOTS     dirs to scan one level deep (default: $HOME
#                          $HOME/tmp $HOME/.cache $HOME/scratch)
#   HOME_SCRATCH_RE        the name ERE (default below)
#   HOME_SCRATCH_AGE_H     idle hours (default 24)
#   HOME_SCRATCH_TWIN_DAYS days of origin's master read for patch-id twins (30)
#   HOME_SCRATCH_NOGIT     1 also removes a dir that holds no git repo (0)
#   HOME_SCRATCH_REPO      a checkout of the repo (default: the one holding this file)
#   HOME_SCRATCH_SUDO      1 (default) | 0: read /proc with sudo -n
#   HOME_SCRATCH_LANES     (tests) a file holding lane-map.sh --json output
#   SPOOL_ROOT             its registry.tsv (default /var/spool-hub)
#
# Lines: PLAN remove|REMOVE <MB>MB <path> kind=<cache|nogit|git:<n>> proof=<p> wt=<linked worktrees>;
#        KEEP <reason> <MB|->MB <path>; DONE would-remove|removed=<n> (<MB> MB) kept=<n>.
# Exit: 0 done; 1 a removal failed; 2 usage or a refusal (nothing removed).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

self_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
dry="${DRY_RUN:-1}"
use_sudo="${HOME_SCRATCH_SUDO:-1}"
nogit="${HOME_SCRATCH_NOGIT:-0}"
age_h="${HOME_SCRATCH_AGE_H:-24}"
twin_d="${HOME_SCRATCH_TWIN_DAYS:-30}"
repo="${HOME_SCRATCH_REPO:-$self_dir}"
roots="${HOME_SCRATCH_ROOTS:-$HOME $HOME/tmp $HOME/.cache $HOME/scratch}"
# W5 (R7 a-092): each root canonical (readlink -f), so /proc paths, which are
# resolved, and find's output match; a root itself is never a candidate
root_list=()
declare -A is_root=()
read -ra root_words <<<"$roots"
for w in "${root_words[@]}"; do
  [[ -d "$w" && ! -L "${w%/}" ]] || continue
  w="$(readlink -f -- "$w")" || continue
  [[ -n "${is_root[$w]:-}" ]] && continue
  is_root["$w"]=1; root_list+=("$w")
done
# the default sits in its own quoted word: a } in {1,2} would end ${..:-..} early
default_re='^(rv|rev|review|reviews|r7|r[0-9]{1,2}-[0-9]{2}|tmp-r7|tmp-review|scratch|mut|crc|[acgmoqu]-?[0-9]{3})([-._].*)?$'
name_re="${HOME_SCRATCH_RE:-$default_re}"
spool="${SPOOL_ROOT:-/var/spool-hub}"
lane_map="$self_dir/../../../../csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh"
me="$(id -un)"
n_rm=0 mb_rm=0 n_keep=0 fail=0 lanes_ok=1 why="" kind="" proof=""
declare -A live_id=() live_sha=() twin=() main_ref=()
wts=()

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
refuse() { say "REFUSE $*: nothing removed"; exit 2; }
as_root() { if [[ "$use_sudo" == 1 && "$(id -u)" != 0 ]]; then sudo -n -- "$@"; else "$@"; fi; }
# GIT_OPTIONAL_LOCKS=0: git status never rewrites an index, so a read leaves no mtime behind
g() { GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 timeout 120 git -c safe.directory='*' -C "$@"; }

[[ "$dry" == 0 || "$dry" == 1 ]] || refuse "DRY_RUN must be 0 or 1, got '$dry'"
[[ "$use_sudo" == 0 || "$use_sudo" == 1 ]] || refuse "HOME_SCRATCH_SUDO must be 0 or 1, got '$use_sudo'"
[[ "$nogit" == 0 || "$nogit" == 1 ]] || refuse "HOME_SCRATCH_NOGIT must be 0 or 1, got '$nogit'"
[[ "$age_h" =~ ^[0-9]+$ && "$age_h" -ge 1 ]] || refuse "HOME_SCRATCH_AGE_H must be a whole number >= 1, got '$age_h'"
[[ "$twin_d" =~ ^[0-9]+$ && "$twin_d" -ge 1 ]] || refuse "HOME_SCRATCH_TWIN_DAYS must be a whole number >= 1, got '$twin_d'"
main="$(g "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ||
  refuse "HOME_SCRATCH_REPO $repo is no git checkout"
main="${main%/.git}"
[[ "$use_sudo" == 0 || "$(id -u)" == 0 ]] || sudo -n true 2>/dev/null || refuse "no sudo -n: cannot read every process's cwd and fds"

held="$(mktemp)" found="$(mktemp)"; trap 'rm -f "$held" "$found"' EXIT
scan_held() {
  as_root find /proc -mindepth 2 -maxdepth 3 \( -path '/proc/[0-9]*/cwd' -o -path '/proc/[0-9]*/fd/*' \) \
    -printf '%l\n' 2>/dev/null | sort -u >"$held"
  [[ -s "$held" ]]
}
is_held() { grep -qxF -e "$1" "$held" || grep -qF -e "$1/" "$held"; }
scan_held || refuse "the /proc scan read nothing"

# origin's branches now (ls-remote), kept when the object is in the main repo
heads="$(g "$main" ls-remote origin 'refs/heads/*' 2>/dev/null)" || refuse "cannot read origin's branches (git ls-remote origin)"
master_sha=""
while read -r sha typ; do [[ "$typ" == commit ]] && live_sha["$sha"]=1; done < <(awk '{ print $1 }' <<<"$heads" | sort -u |
  g "$main" cat-file --batch-check='%(objectname) %(objecttype)')
while read -r sha name; do
  [[ "$name" == refs/heads/master && -n "${live_sha[$sha]:-}" ]] && master_sha="$sha"
done <<<"$heads"
[[ -n "$master_sha" ]] || refuse "origin's master is not in the ls-remote snapshot, or not fetched here"
# the main repo's own branches and tags: a clone of it copies them, and the
# clone's copy is not the only one; main_ref[<refname> <sha>]=1
while read -r ref; do main_ref["$ref"]=1; done < <(g "$main" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags)
# patch-ids of origin's master, last twin_d days: twin[<patch-id>]=1
while read -r pid _; do [[ -n "$pid" ]] && twin["$pid"]=1; done < <(g "$main" log -p --no-merges \
  --since="$twin_d days ago" "$master_sha" 2>/dev/null | git patch-id --stable)

load_live() {
  local json k v ok=0
  if [[ -n "${HOME_SCRATCH_LANES:-}" ]]; then json="$(cat -- "$HOME_SCRATCH_LANES")" || return 1
  else json="$(bash "$lane_map" --json --all 2>/dev/null)" || return 1; fi
  while read -r k v; do case "$k" in id) live_id["$v"]=1 ;; ok) ok=1 ;; esac; done < <(python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
if d.get("hub") != "ok" or not isinstance(d.get("lanes"), list):
    sys.exit(0)
for l in d["lanes"]:
    if l.get("state", "live") == "live":
        print("id", l.get("agent_id") or "-")
print("ok", 1)' <<<"$json" 2>/dev/null)
  (( ok )) || return 1
  if [[ -r "$spool/registry.tsv" ]]; then
    local id; while IFS=$'\t' read -r id _; do [[ -n "$id" ]] && live_id["${id%%@*}"]=1; done <"$spool/registry.tsv"
  fi
  return 0
}

# name_ids <name>: every agent id in a name, as c-123 (g416 -> g-416); the
# lookarounds consume no delimiter, so adjacent ids (c060-a092) both count
name_ids() {
  grep -oiP '(?<![a-z0-9])[acgmoqu]-?[0-9]{3}(?![0-9])' <<<"$1" |
    sed -E 's/^([a-zA-Z])-?/\L\1-/' | sort -u
}

# unpushed <repo> <is-linked>: prints the commits of HEAD (a clone: every
# branch and tag too, but not one the main repo holds at the same sha) on no
# branch origin has now; rc 1 when unreadable
unpushed() {
  local r="$1" linked="$2" s typ ref own have=() miss=() all refs=()
  if [[ "$linked" == 1 ]]; then refs=(HEAD)
  else
    g "$r" symbolic-ref -q HEAD >/dev/null 2>&1 || refs=(HEAD)
    own="$(g "$r" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags)" || return 1
    while read -r ref s; do
      [[ -z "$ref" || -n "${main_ref[$ref $s]:-}" ]] || refs+=("$s")
    done <<<"$own"
    ((${#refs[@]})) || return 0
  fi
  all="$(for s in "${!live_sha[@]}"; do echo "$s"; done | g "$r" cat-file --batch-check='%(objectname) %(objecttype)' |
    awk '$2 == "commit" { print "^" $1 }' | g "$r" rev-list --stdin "${refs[@]}")" || return 1
  [[ -z "$all" ]] && return 0
  while read -r s typ; do
    if [[ "$typ" == commit ]]; then have+=("$s"); else miss+=("$s"); fi
  done < <(g "$main" cat-file --batch-check='%(objectname) %(objecttype)' <<<"$all")
  ((${#miss[@]})) && printf '%s\n' "${miss[@]}"
  ((${#have[@]})) || return 0
  { printf '%s\n' "${have[@]}"; for s in "${!live_sha[@]}"; do echo "^$s"; done; } | g "$main" rev-list --stdin || return 1
}

# repo_why <repo> <scratch dir>: sets why (empty when the repo may go) and
# appends a linked worktree to wts
repo_why() {
  local r="$1" top="$2" gd linked=0 st list sha pid n=0 at=""
  why=""
  [[ "$r" == "$top" ]] || at=":${r#"$top"/}"
  # W4 (R7 a-092): a symlinked .git points anywhere; a gitdir is compared canonical
  [[ -L "$r/.git" ]] && { why="git-symlink$at"; return; }
  if [[ -f "$r/.git" ]]; then
    gd="$(sed -n 's/^gitdir: //p' "$r/.git")"
    [[ -n "$gd" ]] || { why="git-broken$at"; return; }
    [[ "$gd" == /* ]] || gd="$r/$gd"
    gd="$(realpath -m -- "$gd")"
    if [[ "$gd" == */worktrees/* && "$gd" != "$top"/* ]]; then linked=1
    elif [[ "$gd" != "$top"/* ]]; then why="git-external$at"; return; fi
    [[ -d "$gd" ]] || { why="git-broken$at"; return; }
    [[ -e "$gd/locked" ]] && { why="locked$at"; return; }
  fi
  st="$(g "$r" status --porcelain 2>/dev/null)" || { why="git-unreadable$at"; return; }
  [[ -z "$st" ]] || { why="dirty$at"; return; }
  [[ "$linked" == 0 ]] && g "$r" rev-parse -q --verify refs/stash >/dev/null 2>&1 && { why="stash$at"; return; }
  list="$(unpushed "$r" "$linked")" || { why="git-unreadable$at"; return; }
  for sha in $list; do
    n=$((n + 1)); (( n > 200 )) && { why="unpushed-many$at"; return; }
    pid="$(g "$r" show --no-color --format= "$sha" 2>/dev/null | git patch-id --stable | cut -d' ' -f1)"
    [[ -n "$pid" && -n "${twin[$pid]:-}" ]] || { why="unpushed ${sha:0:12}$at"; return; }
  done
  (( n )) && proof="${proof:+$proof,}patch-equal:$n"
  (( linked )) && wts+=("$r")
}

# dir_why <path>: sets why (the KEEP reason, empty when it may go), kind and proof
dir_why() {
  local p="$1" b="${1##*/}" id r out rc repos=() prune=()
  why="" kind="" proof="" wts=()
  [[ -L "$p" || ! -d "$p" ]] && { why="not-a-dir"; return; }
  [[ "$b" =~ $name_re ]] || { why="name"; return; }
  # W3 (R7 a-092): a find that hits an unreadable dir exits non-zero; what it
  # could not read may hold anything, so the dir is kept
  out="$(find "$p" -xdev ! -user "$me" -print -quit 2>/dev/null)"; rc=$?
  [[ -n "$out" ]] && { why="not-ours"; return; }
  (( rc == 0 )) || { why="unreadable"; return; }
  (( lanes_ok )) || { why="owner-unknown"; return; }
  for id in $(name_ids "$b"); do [[ -n "${live_id[$id]:-}" ]] && { why="live-owner $id"; return; }; done
  # a .git dir's own mtime and its index change on a mere git status (index refresh): no activity
  out="$(find "$p" -xdev ! \( -path '*/.git' -o -path '*/.git/index' \) -mmin "-$((age_h * 60))" -print -quit 2>/dev/null)"; rc=$?
  [[ -n "$out" ]] && { why="recent"; return; }
  (( rc == 0 )) || { why="unreadable"; return; }
  is_held "$p" && { why="in-use"; return; }
  if [[ "$b" =~ -go(cache|tmp)$ ]]; then kind="cache" proof="-"; return; fi
  find "$p" -xdev -name .git -prune -print0 >"$found" 2>/dev/null || { why="unreadable"; return; }
  while IFS= read -r -d '' r; do repos+=("${r%/.git}"); done <"$found"
  if (( ${#repos[@]} == 0 )); then
    kind="nogit" proof="-"; [[ "$nogit" == 1 ]] || why="no-git"; return
  fi
  kind="git:${#repos[@]}"
  # W2 (R7 a-092): a dir that is no repo itself keeps any file outside its
  # repos (notes beside a clean clone), unless HOME_SCRATCH_NOGIT=1
  if [[ ! -e "$p/.git" && "$nogit" != 1 ]]; then
    for r in "${repos[@]}"; do prune+=(-path "$r" -o); done
    out="$(find "$p" -xdev \( "${prune[@]:0:${#prune[@]}-1}" \) -prune -o ! -type d -print -quit 2>/dev/null)"; rc=$?
    [[ -n "$out" ]] && { why="loose-files"; return; }
    (( rc == 0 )) || { why="unreadable"; return; }
  fi
  for r in "${repos[@]}"; do repo_why "$r" "$p"; [[ -n "$why" ]] && return; done
  proof="${proof:-on-origin}"
}

# drop <path>: everything made writable first (W6, R7 a-092: a read-only
# ignored dir made git worktree remove fail after it dropped its admin dir),
# then linked worktrees deepest first through git worktree remove, then the rest
drop() {
  local p="$1" w c
  [[ -n "$p" && "$p" == /*/* ]] || return 1
  chmod -R u+w -- "$p" 2>/dev/null
  while IFS= read -r w; do
    [[ -n "$w" ]] || continue
    c="$(g "$w" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
    g "${c%/.git}" worktree remove "$w" >/dev/null 2>&1 || return 1
  done < <(for w in "${wts[@]}"; do printf '%d %s\n' "${#w}" "$w"; done | sort -rn | cut -d' ' -f2-)
  rm -rf --one-file-system -- "$p" && [[ ! -e "$p" ]]
}

settle() {
  local p="$1" mb
  dir_why "$p"
  case "$why" in name|not-a-dir) return ;; not-ours) mb="-" ;; *) mb="$(du -sm -- "$p" 2>/dev/null | cut -f1)"; mb="${mb:-0}" ;; esac
  if [[ -n "$why" ]]; then say "KEEP $why ${mb}MB $p"; n_keep=$((n_keep + 1)); return; fi
  if [[ "$dry" == 1 ]]; then say "PLAN remove ${mb}MB $p kind=$kind proof=$proof wt=${#wts[@]}"
  elif ! scan_held || is_held "$p"; then say "KEEP in-use ${mb}MB $p (held when its turn came)"; n_keep=$((n_keep + 1)); return
  elif drop "$p"; then say "REMOVE ${mb}MB $p kind=$kind proof=$proof wt=${#wts[@]}"
  else say "WARN could not remove $p"; fail=1; return; fi
  n_rm=$((n_rm + 1)); mb_rm=$((mb_rm + mb))
}

load_live || { lanes_ok=0; say "WARN the lane map is unread: every dir is kept"; }
say "START user=$me roots=${root_list[*]} age_h=$age_h nogit=$nogit dry_run=$dry"
for root in "${root_list[@]}"; do
  while IFS= read -r -d '' p; do
    [[ -n "${is_root[$p]:-}" ]] && continue  # a root (~/scratch under $HOME) is scanned, never removed whole
    settle "$p"
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
done
say "DONE $([[ "$dry" == 1 ]] && echo would-remove || echo removed)=$n_rm (${mb_rm} MB) kept=$n_keep dry_run=$dry"
exit "$fail"
