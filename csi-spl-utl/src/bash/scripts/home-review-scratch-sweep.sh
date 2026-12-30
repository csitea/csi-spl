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
#   - host (SPL-7248 F2): nothing outside it points into it: no linked
#     worktree's .git file and no objects/info/alternates line found under
#     HOME_SCRATCH_LINK_ROOTS (one find per link root per run; by default
#     the scan roots, /tmp, /var/tmp and the lane worktree root, SPL-7288; a
#     borrower outside every link root is not seen), and no worktrees/<name>
#     admin dir of a repo in it records a worktree that exists outside it;
#     else KEEP host-of:<that worktree or borrowing repo>;
#   - git: every git repo in it (a clone or a linked worktree) reads, is
#     clean (no tracked change, no untracked file; ignored files go; F4: a
#     change that only deletes tracked files counts as clean, deleted:<n>),
#     has no stash and is not locked, and every commit of its HEAD (a clone:
#     also every local branch and tag) is on a branch origin has NOW (one
#     `git ls-remote origin` of HOME_SCRATCH_REPO per run) or has a patch-id
#     twin on origin's master of the last HOME_SCRATCH_TWIN_DAYS days. F3: a
#     repo whose origin is the network URL of another repo (a tpl-gen
#     sub-clone; a local-path origin never is) is checked
#     against ITS origin (one ls-remote per URL), with no twin rule;
#   - F4/F5: a snapshot repo (git init + git add, no commit) and a linked
#     worktree whose admin dir is gone go only when their files (ignored ones
#     left out) make exactly the tree of a commit on an origin branch tip or
#     on origin's master of the last HOME_SCRATCH_TWIN_DAYS days
#     (tree-equal:<sha>); the tree is computed in a throwaway index and
#     object dir, so no repo is written; else KEEP snapshot-differs or
#     git-broken-differs;
#   - no git at all: kept as no-git, unless HOME_SCRATCH_NOGIT=1.
# F1: a kept dir with no .git of its own that holds repos below it (a
# container such as rv/ or rev/) gets its KEEP line, then each of its child
# dirs is judged on its own (no name rule for a child; its ids still count),
# one level deep. A kept owner-unknown or live-owner container is not opened.
# A dir that goes: each linked worktree in it through `git worktree remove`
# of its own repo (--force only for one whose only change is deletions),
# then the rest with rm -rf --one-file-system, after a fresh /proc scan.
# Anything else: one KEEP line with the reason. It runs by hand, or about
# once a day from box-disk-sweep.sh's homescratch step (SPL-10161).
# F6: <MB> on a line is what removing the dir frees, not du: an inode counts
# once, and only when all its hard links are inside the dir (a clone's
# objects hard-linked with the main repo count 0).
#
#   DRY_RUN=1 (default) | 0
#   HOME_SCRATCH_ROOTS     dirs to scan one level deep (default: $HOME
#                          $HOME/tmp $HOME/.cache $HOME/scratch)
#   HOME_SCRATCH_RE        the name ERE (default below)
#   HOME_SCRATCH_AGE_H     idle hours (default 24)
#   HOME_SCRATCH_TWIN_DAYS days of origin's master read for patch-id twins (30)
#   HOME_SCRATCH_NOGIT     1 also removes a dir that holds no git repo (0)
#   HOME_SCRATCH_REPO      a checkout of the repo (default: the one holding this file)
#   HOME_SCRATCH_LINK_ROOTS dirs searched for .git files and alternates that
#                          point into a candidate (default: HOME_SCRATCH_ROOTS,
#                          HOME_SCRATCH_TMP_ROOTS and the lane worktree roots
#                          SPL_WT_ROOTS; a missing one is skipped; none of the
#                          SPL_WT_ROOTS known or there refuses the run, exit 2)
#   HOME_SCRATCH_TMP_ROOTS the temp dirs of that default (/tmp /var/tmp)
#   HOME_SCRATCH_SUDO      1 (default) | 0: read /proc with sudo -n
#   HOME_SCRATCH_LANES     (tests) a file holding lane-map.sh --json output
#   SPOOL_ROOT             its registry.tsv (default /var/spool-hub)
#
# Lines: PLAN remove|REMOVE <MB>MB <path> kind=<cache|nogit|git:<n>> proof=<p> wt=<linked worktrees>;
#        KEEP <reason> <MB|->MB <path>; DONE would-remove|removed=<n> (<MB> MB) kept=<n>.
# Exit: 0 done; 1 a removal failed; 2 usage or a refusal (nothing removed).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
refuse() { say "REFUSE $*: nothing removed" >&2; exit 2; }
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
# the link-root default (SPL-7288, R7 N1 of SPL-7248): the scan roots plus the temp
# dirs (HOME_SCRATCH_TMP_ROOTS) and the lane worktree roots (SPL_WT_ROOTS,
# spl_run_paths: this box's cnf lane root and <main checkout>-wt), where a lane puts a clone that borrows
# objects (--reference) or a linked worktree. Git keeps no back-pointer for
# alternates: a borrower outside every link root is still not seen.
# SPL-10161: lane_roots prints those roots; rc 1 with the reason in their place
# when they cannot be known, and the run is refused: a borrower there would not
# be seen. A box with no box.env is fine, one that cannot be read is not.
lane_roots() {
  local f m err funcs="$self_dir/../../../../csi-spl-orc/lib/bash/funcs"
  for f in spl-run-paths spl-cloud-cnf spl-desk-box; do
    [[ -r "$funcs/$f.func.sh" ]] || { echo "cannot read the paths library $funcs/$f.func.sh"; return 1; }
  done
  # shellcheck source=/dev/null
  source "$funcs/spl-run-paths.func.sh" || { echo "cannot load the paths library"; return 1; }
  err="$(spl_run_paths 2>&1)" || { echo "the lane worktree roots are unknown: ${err//$'\n'/; }"; return 1; }
  [[ -z "$err" ]] || say "WARN ${err//$'\n'/; }" >&2
  spl_run_paths 2>/dev/null
  m="$(spl_code_root "$(spl_main_checkout)" 2>/dev/null)"
  for f in "${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env}" "$m/csi-spl-cnf/csi-spl/all.env.yaml"; do
    [[ ! -e "$f" || -r "$f" ]] || { echo "the lane worktree roots are unknown: cannot read $f"; return 1; }
  done
  m=0
  for f in ${SPL_WT_ROOTS//:/ }; do
    if [[ -d "$f" ]]; then m=1; else say "WARN the lane worktree root $f is no dir, skipped" >&2; fi
  done
  (( m )) || { echo "no lane worktree root is a dir: '${SPL_WT_ROOTS:-}'"; return 1; }
  echo "${SPL_WT_ROOTS//:/ }"
}
# its own assignment: an exit inside a here-string's $(...) ends only that subshell
link_words="${HOME_SCRATCH_LINK_ROOTS:-}"
if [[ -z "$link_words" ]]; then
  wt="$(lane_roots)" || refuse "$wt"
  link_words="${root_list[*]} ${HOME_SCRATCH_TMP_ROOTS:-/tmp /var/tmp} $wt"
fi
# link roots canonical, shortest first; one that does not exist is skipped,
# and one under another link root on the same device (that root's -xdev find
# already walks it); a nested root on another device (its own mount, which
# -xdev never enters) stays a find start of its own (W1, R7 c-849)
link_roots=()
read -ra root_words <<<"$link_words"
while IFS= read -r w; do
  for l in "${link_roots[@]}"; do
    [[ "$w" == "$l" ]] && continue 2
    [[ "$w" == "$l"/* || "$l" == / ]] && [[ "$(stat -c %d -- "$w")" == "$(stat -c %d -- "$l")" ]] && continue 2
  done
  link_roots+=("$w")
done < <(for w in "${root_words[@]}"; do
  [[ -d "$w" ]] && w="$(readlink -f -- "$w")" && printf '%d %s\n' "${#w}" "$w"; done | sort -n -k1,1 | cut -d' ' -f2-)
# the default sits in its own quoted word: a } in {1,2} would end ${..:-..} early
default_re='^(rv|rev|review|reviews|r7|r[0-9]{1,2}-[0-9]{2}|tmp-r7|tmp-review|scratch|mut|crc|[acgmoqu]-?[0-9]{3})([-._].*)?$'
name_re="${HOME_SCRATCH_RE:-$default_re}"
spool="${SPOOL_ROOT:-/var/spool-hub}"
lane_map="$self_dir/../../../../csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh"
me="$(id -un)"
n_rm=0 mb_rm=0 n_keep=0 fail=0 lanes_ok=1 why="" kind="" proof="" trees_loaded=0
declare -A live_id=() live_sha=() twin=() main_ref=() tree_at=() wt_force=()
wts=()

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
main_gd="$main" main="${main%/.git}"
main_url="$(g "$main" config --get remote.origin.url 2>/dev/null)"
[[ "$use_sudo" == 0 || "$(id -u)" == 0 ]] || sudo -n true 2>/dev/null || refuse "no sudo -n: cannot read every process's cwd and fds"

tmpd="$(mktemp -d)" || refuse "no temp dir"
trap 'rm -rf "$tmpd"' EXIT
held="$tmpd/held" found="$tmpd/found" links="$tmpd/links"
scan_held() {
  as_root find /proc -mindepth 2 -maxdepth 3 \( -path '/proc/[0-9]*/cwd' -o -path '/proc/[0-9]*/fd/*' \) \
    -printf '%l\n' 2>/dev/null | sort -u >"$held"
  (( PIPESTATUS[1] == 0 )) && [[ -s "$held" ]]  # find's own rc is 1 whenever a process ended meanwhile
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
  if [[ -e "$spool/registry.tsv" ]]; then
    [[ -r "$spool/registry.tsv" ]] || return 1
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
  (( ${#have[@]} + ${#miss[@]} == $(grep -c '' <<<"$all") )) || return 1  # cat-file died: not "all pushed"
  ((${#miss[@]})) && printf '%s\n' "${miss[@]}"
  ((${#have[@]})) || return 0
  { printf '%s\n' "${have[@]}"; for s in "${!live_sha[@]}"; do echo "^$s"; done; } | g "$main" rev-list --stdin || return 1
}

# foreign_url <url> (F3): rc 0 when it is a network URL (scheme://, not
# file://, or host:path) of another repo than the main repo's origin. A
# local-path origin (a clone of the main checkout or of another scratch
# clone) is never foreign: those are checked against the main repo's origin.
foreign_url() {
  local u="$1" a b
  [[ -n "$u" && "$u" != file://* ]] || return 1
  [[ "$u" =~ ^[a-zA-Z][a-zA-Z0-9+.-]*:// || "$u" =~ ^[^/:]+:[^/] ]] || return 1
  a="$(norm_url "$u")" b="$(norm_url "$main_url")"
  [[ "$a" != "$b" ]]
}
norm_url() {
  local u="${1%/}"
  u="${u%.git}" u="${u#*://}" u="${u#*@}"
  printf '%s' "${u/://}"
}

# unpushed_ext <repo> <is-linked> <url> (F3): like unpushed, for a repo whose
# origin is another URL: its commits on no branch of ITS origin now (one
# ls-remote per URL per run, kept in the run's temp dir); no twin rule
unpushed_ext() {
  local r="$1" linked="$2" f ref s own refs=(HEAD)
  f="$tmpd/ls-$(printf '%s' "$3" | md5sum | cut -c1-16)"
  [[ -f "$f" ]] || g "$r" ls-remote origin 'refs/heads/*' >"$f" 2>/dev/null || { rm -f "$f"; return 1; }
  if [[ "$linked" == 0 ]]; then
    own="$(g "$r" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags)" || return 1
    while read -r ref s; do [[ -n "$s" ]] && refs+=("$s"); done <<<"$own"
  fi
  awk '{ print $1 }' "$f" | sort -u | g "$r" cat-file --batch-check='%(objectname) %(objecttype)' |
    awk '$2 == "commit" { print "^" $1 }' | g "$r" rev-list --stdin "${refs[@]}"
}

# tree_of <dir>: the tree id its files make (ignored files and nested repos
# left out), computed in a throwaway index and object dir: no repo is written.
# No alternates: git freshens (touches) an object it finds in one, and a
# clone hard-linked with the main repo would then read as recent. Blobs are
# hashed only (--info-only), so --missing-ok writes the trees alone.
tree_of() {
  local d="$1" tmp t rc
  tmp="$(mktemp -d "$tmpd/tree.XXXXXX")" || return 1
  mkdir "$tmp/obj"
  t="$(cd "$d" && GIT_DIR="$main_gd" GIT_WORK_TREE="$d" GIT_INDEX_FILE="$tmp/index" GIT_OBJECT_DIRECTORY="$tmp/obj" \
    GIT_OPTIONAL_LOCKS=0 bash -c 'set -o pipefail
      git -c safe.directory="*" ls-files -z -o --exclude-standard | { grep -zv "/\$" || true; } |
        git -c safe.directory="*" update-index -z --add --info-only --stdin &&
      git -c safe.directory="*" write-tree --missing-ok' 2>/dev/null)"; rc=$?
  rm -rf "$tmp"
  (( rc == 0 )) && [[ -n "$t" ]] && echo "$t"
}

# load_trees: tree_at[<tree>]=<commit> for every origin branch tip and origin's
# master of the last twin_d days; read once, on the first snapshot or broken worktree
load_trees() {
  (( trees_loaded )) && return 0
  trees_loaded=1
  local t c
  while read -r t c; do [[ -n "${tree_at[$t]:-}" ]] || tree_at["$t"]="$c"; done < <({ printf '%s\n' "${!live_sha[@]}"
    g "$main" rev-list --since="$twin_d days ago" "$master_sha"; } | g "$main" log --no-walk=unsorted --stdin --format='%T %H' 2>/dev/null)
}

# tree_proof <dir> (F4, F5): rc 0 and proof tree-equal:<sha> when its files
# make exactly the tree of such a commit
tree_proof() {
  local t c
  t="$(tree_of "$1")" || return 1
  load_trees
  c="${tree_at[$t]:-}"
  [[ -n "$c" ]] || return 1
  proof="${proof:+$proof,}tree-equal:${c:0:12}"
}

# read_any <file>: its text, through as_root when another user keeps it from us
read_any() { if [[ -r "$1" ]]; then cat -- "$1"; else as_root cat -- "$1"; fi 2>/dev/null </dev/null; }

# load_links (F2): one line "<target>\t<from>" per pointer found under the
# link roots: a .git file (target: its gitdir; from: its worktree) and each
# objects/info/alternates line (target: the lent objects dir; from: the borrower).
# Searched as_root: a borrower may sit in another user's 0700 dir. A search or a
# write that breaks off refuses the run; a dir still unread is a WARN (SPL-10161)
load_links() {
  local f l d from text n bad=0
  # one find per link root, -xdev; node_modules and an objects dir's fan-out
  # and pack dirs pruned (not objects/ whole: objects/info/alternates is the target);
  # find's rc 1 is an unread or vanished dir, more is a find that died
  for d in "${link_roots[@]}"; do
    as_root find "$d" -xdev \( -name node_modules -o -path '*/objects/[0-9a-f][0-9a-f]' -o -path '*/objects/pack' \) -prune \
      -o \( -name .git -type f -o -path '*/objects/info/alternates' -type f \) -print0 2>>"$links.err" || (( $? == 1 )) || exit 3
  done | sort -zu >"$links.at" || refuse "the search for borrowers under the link roots failed"
  grep -q '^sudo:' "$links.err" 2>/dev/null && refuse "sudo failed in the search for borrowers"
  n="$(grep -c 'Permission denied' "$links.err" 2>/dev/null)"
  (( ${n:-0} == 0 )) || say "WARN $n dirs under the link roots could not be read: a borrower in one is not seen"
  while IFS= read -r -d '' f; do
    text="$(read_any "$f")" || { as_root test ! -e "$f" || bad=1; continue; }
    if [[ "${f##*/}" == .git ]]; then
      l="$(sed -n 's/^gitdir: //p' <<<"$text")"
      [[ -n "$l" ]] || continue
      [[ "$l" == /* ]] || l="${f%/.git}/$l"
      printf '%s\t%s\n' "$(realpath -m -- "$l")" "${f%/.git}" || bad=1
    else
      d="${f%/info/alternates}" from="${f%/objects/info/alternates}"
      from="${from%/.git}"
      while IFS= read -r l; do
        [[ -n "$l" && "$l" != \#* ]] || continue
        [[ "$l" == /* ]] || l="$d/$l"
        printf '%s\t%s\n' "$(realpath -m -- "$l")" "$from" || bad=1
      done <<<"$text"
    fi
  done <"$links.at" >"$links" || bad=1
  (( bad == 0 )) || refuse "a borrower's pointer file could not be read or noted"
}

# host_why <path> [repo...] (F2): rc 0 and why=host-of:<path> when something
# outside it points into it: a pointer of load_links, or a worktrees/<name>
# admin dir of one of its repos whose recorded worktree exists outside it
host_why() {
  local p="$1" a w r
  shift
  w="$(awk -F'\t' -v p="$p" '($1 == p || index($1, p "/") == 1) && $2 != p && index($2, p "/") != 1 { print $2; exit }' "$links")" || { why="links-unread"; return 0; }
  [[ -n "$w" ]] && { why="host-of:$w"; return 0; }
  for r in "$@"; do
    for a in "$r"/.git/worktrees/*/gitdir; do
      [[ -f "$a" ]] || continue
      w="$(head -n 1 -- "$a")" && [[ -n "$w" ]] || { why="unreadable"; return 0; }
      [[ "$w" == /* ]] || w="${a%/gitdir}/$w"
      w="$(realpath -m -- "${w%/.git}")"
      [[ "$w" == "$p" || "$w" == "$p"/* ]] && continue
      [[ -e "$w/.git" ]] || as_root test -e "$w/.git" || continue  # another user's 0700 dir hides it from us
      why="host-of:$w"; return 0
    done
  done
  return 1
}

# repo_gitfile <repo> <scratch dir> <at>: a repo whose .git is a file; sets
# why, or linked=1 (caller's local) for a linked worktree of a repo outside
repo_gitfile() {
  local r="$1" top="$2" at="$3" gd
  gd="$(sed -n 's/^gitdir: //p' "$r/.git")"
  [[ -n "$gd" ]] || { why="git-broken$at"; return; }
  [[ "$gd" == /* ]] || gd="$r/$gd"
  gd="$(realpath -m -- "$gd")"
  if [[ "$gd" == */worktrees/* && "$gd" != "$top"/* ]]; then linked=1
  elif [[ "$gd" != "$top"/* ]]; then why="git-external$at"; return; fi
  # F5: its admin dir is gone, git cannot read it: only its files count
  [[ -d "$gd" ]] || { tree_proof "$r" || why="git-broken-differs$at"; broken=1; return; }
  [[ -e "$gd/locked" ]] && why="locked$at"
}

# repo_why <repo> <scratch dir>: sets why (empty when the repo may go) and
# appends a linked worktree to wts
repo_why() {
  local r="$1" top="$2" linked=0 broken=0 refs st list sha pid n=0 at="" url
  why=""
  [[ "$r" == "$top" ]] || at=":${r#"$top"/}"
  # W4 (R7 a-092): a symlinked .git points anywhere; a gitdir is compared canonical
  [[ -L "$r/.git" ]] && { why="git-symlink$at"; return; }
  if [[ -f "$r/.git" ]]; then
    repo_gitfile "$r" "$top" "$at"
    [[ -n "$why" || "$broken" == 1 ]] && return
  fi
  # F4: a snapshot (git init + git add, no commit, no ref): only its files count
  # refs that cannot be read are not "no refs"
  refs="$(g "$r" for-each-ref --count=1 2>/dev/null)" || { why="git-unreadable$at"; return; }
  if ! g "$r" rev-parse -q --verify HEAD >/dev/null 2>&1 && [[ -z "$refs" ]]; then
    tree_proof "$r" || why="snapshot-differs$at"
    return
  fi
  st="$(g "$r" status --porcelain 2>/dev/null)" || { why="git-unreadable$at"; return; }
  # F4: only deleted tracked files: HEAD holds them all, and HEAD is checked below
  if [[ -n "$st" ]]; then
    grep -qvE '^( D|D ) ' <<<"$st" && { why="dirty$at"; return; }
    proof="${proof:+$proof,}deleted:$(grep -c '' <<<"$st")"
    (( linked )) && wt_force["$r"]=1
  fi
  if [[ "$linked" == 0 ]]; then
    g "$r" rev-parse -q --verify refs/stash >/dev/null 2>&1
    case $? in 0) why="stash$at"; return ;; 1) ;; *) why="git-unreadable$at"; return ;; esac
  fi
  url="$(g "$r" config --get remote.origin.url 2>/dev/null)"
  if foreign_url "$url"; then
    list="$(unpushed_ext "$r" "$linked" "$url")" || { why="origin-unreadable$at"; return; }
    [[ -z "$list" ]] || { why="unpushed ${list:0:12} own-origin$at"; return; }
    proof="${proof:+$proof,}own-origin"
  else
    list="$(unpushed "$r" "$linked")" || { why="git-unreadable$at"; return; }
    for sha in $list; do
      n=$((n + 1)); (( n > 200 )) && { why="unpushed-many$at"; return; }
      pid="$(g "$r" show --no-color --format= "$sha" 2>/dev/null | git patch-id --stable | cut -d' ' -f1)"
      [[ -n "$pid" && -n "${twin[$pid]:-}" ]] || { why="unpushed ${sha:0:12}$at"; return; }
    done
    (( n )) && proof="${proof:+$proof,}patch-equal:$n"
  fi
  (( linked )) && wts+=("$r")
}

# dir_gate <path> <child>: the checks before git (name, owner, idle,
# unheld, host); sets why. A child of a container (F1) skips the name rule.
dir_gate() {
  local p="$1" b="${1##*/}" id out rc
  [[ -L "$p" || ! -d "$p" ]] && { why="not-a-dir"; return; }
  [[ "$2" == 1 || "$b" =~ $name_re ]] || { why="name"; return; }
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
  host_why "$p"
}

# dir_why <path> [child]: sets why (the KEEP reason, empty when it may go), kind and proof
dir_why() {
  local p="$1" b="${1##*/}" r out rc repos=() prune=()
  why="" kind="" proof="" wts=() wt_force=()
  dir_gate "$p" "${2:-0}"
  [[ -n "$why" ]] && return
  if [[ "$b" =~ -go(cache|tmp)$ ]]; then kind="cache" proof="-"; return; fi
  find "$p" -xdev -name .git -prune -print0 >"$found" 2>/dev/null || { why="unreadable"; return; }
  while IFS= read -r -d '' r; do repos+=("${r%/.git}"); done <"$found"
  if (( ${#repos[@]} == 0 )); then
    kind="nogit" proof="-"; [[ "$nogit" == 1 ]] || why="no-git"; return
  fi
  kind="git:${#repos[@]}"
  host_why "$p" "${repos[@]}" && return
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

# container <path> (F1): a kept dir that is no repo itself, holds repos below
# it and was not kept for its name's owner: its children (a not-ours
# container is opened too: the other user's child keeps its own not-ours) are judged one by one
container() {
  [[ ! -e "$1/.git" ]] || return 1
  case "$why" in owner-unknown|live-owner*|not-a-dir|name) return 1 ;; esac
  [[ -n "$(find "$1" -xdev -mindepth 2 -name .git -print -quit 2>/dev/null)" ]]
}

# freed_mb <path> (F6): the MB removing it frees: a dir's own blocks, and a
# file's blocks once per inode, only when all its hard links are inside it
freed_mb() {
  find "$1" -xdev -printf '%y %D:%i %n %b\n' 2>/dev/null | awk '
    $1 == "d" { s += $4; next }
    { c[$2]++; n[$2] = $3; b[$2] = $4 }
    END { for (k in c) if (c[k] >= n[k]) s += b[k]; printf "%d\n", int((s * 512 + 1048575) / 1048576) }'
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
    g "${c%/.git}" worktree remove ${wt_force[$w]:+--force} "$w" >/dev/null 2>&1 || return 1
  done < <(for w in "${wts[@]}"; do printf '%d %s\n' "${#w}" "$w"; done | sort -rn | cut -d' ' -f2-)
  rm -rf --one-file-system -- "$p" && [[ ! -e "$p" ]]
}

# settle <path> [child]: one PLAN|REMOVE / KEEP line; a kept container (F1)
# then settles each child dir
settle() {
  local p="$1" child="${2:-0}" mb c
  dir_why "$p" "$child"
  case "$why" in name|not-a-dir) return ;; not-ours) mb="-" ;; *) mb="$(freed_mb "$p")"; mb="${mb:-0}" ;; esac
  if [[ -n "$why" ]]; then
    say "KEEP $why ${mb}MB $p"; n_keep=$((n_keep + 1))
    if [[ "$child" == 0 ]] && container "$p"; then
      while IFS= read -r -d '' c; do settle "$c" 1; done < <(find "$p" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
    fi
    return
  fi
  if [[ "$dry" == 1 ]]; then say "PLAN remove ${mb}MB $p kind=$kind proof=$proof wt=${#wts[@]}"
  elif ! scan_held || is_held "$p"; then say "KEEP in-use ${mb}MB $p (held when its turn came)"; n_keep=$((n_keep + 1)); return
  elif drop "$p"; then say "REMOVE ${mb}MB $p kind=$kind proof=$proof wt=${#wts[@]}"
  else say "WARN could not remove $p"; fail=1; return; fi
  n_rm=$((n_rm + 1)); mb_rm=$((mb_rm + mb))
}

load_live || { lanes_ok=0; say "WARN the lane map is unread: every dir is kept"; }
load_links
say "START user=$me roots=${root_list[*]} link_roots=${link_roots[*]} age_h=$age_h nogit=$nogit dry_run=$dry"
for root in "${root_list[@]}"; do
  while IFS= read -r -d '' p; do
    [[ -n "${is_root[$p]:-}" ]] && continue  # a root (~/scratch under $HOME) is scanned, never removed whole
    settle "$p"
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
done
say "DONE $([[ "$dry" == 1 ]] && echo would-remove || echo removed)=$n_rm (${mb_rm} MB) kept=$n_keep dry_run=$dry"
exit "$fail"
