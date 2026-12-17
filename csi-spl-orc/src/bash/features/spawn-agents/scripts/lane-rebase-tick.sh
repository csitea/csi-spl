#!/usr/bin/env bash
# lane-rebase-tick.sh — keeps every working lane on THIS machine close to
# origin/<trunk> and tells it which in-flight branches of other lanes change
# its files (SPL-8237; owner HUM-10, t1 e30beab4, 18:4xZ "rebasing must be
# done probably each 5 min", 18:5xZ "git fetch --all -p ; git pull --all ; git
# rebase -i master", so a lane SEES the other boxes' in-flight branches).
# Called every minute by the box cron row lane-rebase; one tick runs every
# EVERY minutes (cnf env.box.lane_rebase_every_min, default 5), the minutes
# between exit 0 with no line. One tick:
#   1. per repository: `git fetch --all --prune` (every remote branch, the
#      deleted ones pruned)
#   2. per live lane whose branch holds commits not on origin/<trunk> and is
#      behind it, or whose own upstream branch (not the trunk) holds commits
#      it lacks, in its own worktree, under the committer of its HEAD: `git
#      rebase --fork-point @{u}` (pull --rebase without its fetch) when that
#      upstream is ahead, then `git rebase origin/<trunk>`. Never -i (no keyboard; the same result for a linear
#      branch), never -X, never --autostash, never a merge commit, never a
#      push. Skipped this tick, one SKIP line: its pre-push gate runs (the
#      pidfile of check-pre-push.func.sh, pid and start time alive), its push
#      worker holds its lock (spl-push-master.func.sh), a rebase, merge,
#      cherry-pick, revert or index.lock is there, HEAD is detached, or
#      tracked files are uncommitted. A conflict: `git rebase --abort` (the
#      branch is back where it was), one CONFLICT line and one REBASE-CONFLICT
#      note to the lane per HEAD. Every git step that writes (the fetch, the
#      rebases, their abort, the overlap's merge-tree) runs as the OS
#      user that owns the worktree: directly when the tick runs as that user,
#      else `sudo -n -u <owner>` (SPL-8296: the cron ran as another user,
#      could not write the lanes and read every lane as CONFLICT). A step
#      refused by a permission (sudo, an unwritable file) is one PERM line,
#      never a CONFLICT and no note. The lane's agent works on while the
#      tick runs: a step git refuses over a local change it made meanwhile
#      wrote nothing and is one SKIP line, the tree left as it is. A rebase
#      that stopped part way over such a change is never aborted (the abort
#      is a hard reset): `rebase --quit` and a plain checkout of the branch,
#      one SKIP line, the change kept (HEAD left detached and a note to the
#      lane when that checkout refuses); aborted only when the stopped pick's
#      index and tree are exactly what it wrote (pick_only, modes included, no
#      ignored file overwritten; git 2.38 or later, else no tick), never
#      ended when HEAD holds a commit the agent made meanwhile, or its reflog
#      cannot show (tick_head: one SKIP line and a note). A rebase the
#      agent started itself after the tick looked (not from the HEAD it saw
#      onto its target) is never ended: one SKIP line. After any
#      other failed step HEAD and the tracked tree are put back as they were
#      (a checkout that fails part way leaves no rebase to abort), but only
#      when every changed path holds what the step writes there (the trunk's
#      or the upstream's version, or is gone where they lack it); any other
#      change is the agent's: nothing is reset, the line says TREE DIFFERS
#   3. the overlap: each origin/review/* and origin/wip/* branch of another
#      LIVE lane (its id in the name and live in the fleet lane map,
#      lane-map.sh, any box; this box's live lanes when the hub is silent),
#      changed since the lane's last tick and committed in the last
#      LANE_OVERLAP_MAX_DAYS (3) days, that conflicts with the lane: `git
#      merge-tree --write-tree HEAD <ref>` exits 1 (hunks, not file names: two
#      lanes adding keys to the shared cnf files is no overlap; c-128's
#      measure 19:3xZ, ~60 branches by file name, one live lane). Each makes
#      one line `OVERLAP <branch> <owner lane> <conflicting file,...>`, sent to
#      the lane as one note per tick. The lane's own branches (its id or its
#      branch slug in the name) are left out.
# Last line: lanes= rebased= skipped= conflicts= overlaps= median_behind=
# max_behind= (behind before this tick's rebases) perms=.
#
# Usage: lane-rebase-tick.sh [--dry-run]   (--dry-run: every lane now, report
#        only: no fetch, no rebase, no note, no state written)
# Env: SPOOL_ROOT, SPOOL_TMUX_SOCKET, LANE_REBASE_EVERY_MIN (else the cnf),
#      LANE_REBASE_BRANCH (master), LANE_OVERLAP_MAX_DAYS (3),
#      LANE_REBASE_CNF_DIR (csi-spl-cnf/csi-spl), LANE_REBASE_ENV (box.env
#      SPOOL_FLEET_ENV, else prd), LANE_REBASE_FROM (the orchestrator id),
#      LANE_REBASE_SEND (the sender, default spool-send.sh), LANE_REBASE_NOW
#      (epoch seconds; tests), LANE_REBASE_LIVE_IDS (the live lane ids,
#      space-separated, instead of the lane map; tests).
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve

R="$SPOOL_ROOT"
dry=0
case "${1:-}" in --dry-run) dry=1 ;; "") ;; *) echo "usage: lane-rebase-tick.sh [--dry-run]" >&2; exit 64 ;; esac
now="${LANE_REBASE_NOW:-$(date +%s)}"; br="${LANE_REBASE_BRANCH:-master}"; days="${LANE_OVERLAP_MAX_DAYS:-3}"

# cnf_every: env.box.lane_rebase_every_min of <env>.env.yaml over all.env.yaml, else 5.
cnf_every() {
  local dir="${LANE_REBASE_CNF_DIR:-$_here/../../../../../../csi-spl-cnf/csi-spl}" envn v="" one
  envn="${LANE_REBASE_ENV:-${SPOOL_FLEET_ENV:-prd}}"
  if command -v yq >/dev/null 2>&1 && [ -r "$dir/all.env.yaml" ]; then
    one="$dir/$envn.env.yaml"; [ -r "$one" ] || one=""
    # shellcheck disable=SC2016 # yq's own $i
    v="$(yq ea -r '. as $i ireduce ({}; . * $i) | .env.box.lane_rebase_every_min // ""' "$dir/all.env.yaml" ${one:+"$one"} 2>/dev/null || true)"
  fi
  echo "${v:-5}"
}
every="${LANE_REBASE_EVERY_MIN:-$(cnf_every)}"
for v in "$every" "$days" "$now"; do
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "lane-rebase-tick.sh: the cadence, LANE_OVERLAP_MAX_DAYS and LANE_REBASE_NOW must be integers" >&2; exit 64; }
done
[ "$every" -ge 1 ] || { echo "lane-rebase-tick.sh: lane_rebase_every_min must be 1 or more" >&2; exit 64; }
[[ "$br" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "lane-rebase-tick.sh: bad LANE_REBASE_BRANCH '$br'" >&2; exit 64; }
[ -r "$R/registry.tsv" ] || { echo "lane-rebase-tick.sh: no $R/registry.tsv" >&2; exit 1; }
# pick_only needs `git merge-tree --write-tree` (git 2.38): without it every
# real conflict would be left stopped, so an older git runs no tick (R7 r5 W1).
IFS=. read -r v1 v2 _ <<<"$(git version | awk '{ print $3 }')"
[[ "$v1" =~ ^[0-9]+$ && "$v2" =~ ^[0-9]+$ ]] && { [ "$v1" -gt 2 ] || { [ "$v1" = 2 ] && [ "$v2" -ge 38 ]; }; } ||
  { echo "lane-rebase-tick.sh: $(git version) is older than 2.38 (no merge-tree --write-tree): no lane rebased" >&2; exit 1; }

# The cadence: the cron calls every minute; a tick runs once per EVERY minutes
# (30 s slack for a late cron start).
tick="$R/.lane-rebase/last-tick"
if [ "$dry" = 0 ]; then
  last="$(cat "$tick" 2>/dev/null || echo 0)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $((now - last)) -ge $((every * 60 - 30)) ] || exit 0
  mkdir -p "${tick%/*}" && echo "$now" >"$tick"
fi

me="$(id -un)"
# The tick's reads (status, diff) never refresh a lane's index as the tick's user.
# git's messages are matched below: English, whatever the box's locale.
export GIT_OPTIONAL_LOCKS=0 LC_ALL=C

# as_owner DIR CMD...: CMD as the OS user that owns DIR (SPL-8296).
as_owner() {
  local o; o="$(stat -c %U "$1")" || return 1
  shift
  if [ "$o" = "$me" ]; then "$@"; else sudo -n -u "$o" "$@"; fi
}

is_role_seat() {
  spl_is_role_seat "$1" && return 0
  grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$R/dispatch/lease.conf" 2>/dev/null
}

# live_lanes -> "<ID>\t<rundir>" per live worker lane (lane-age-report.sh's test).
live_lanes() {
  local panes id pane rundir
  spool_tmux_argv
  panes="$("${SPOOL_TM[@]}" list-panes -a -F '#{pane_id}' 2>/dev/null || true)"
  awk -F'\t' 'NF >= 5 { row[$1] = $0 } END { for (i in row) print row[i] }' "$R/registry.tsv" |
  while IFS=$'\t' read -r id _ pane rundir _; do
    is_role_seat "$id" && continue
    [ -d "$rundir" ] || continue
    [ -z "$panes" ] || grep -qxF -- "$pane" <<<"$panes" || continue
    git -C "$rundir" rev-parse --verify -q "origin/$br" >/dev/null 2>&1 || continue
    printf '%s\t%s\n' "$id" "$rundir"
  done | sort
}

# fetch_repos LANES: `git fetch --all --prune` once per repository.
fetch_repos() {
  local id rundir cd seen=" "
  while IFS=$'\t' read -r id rundir; do
    [ -n "$id" ] || continue
    cd="$(git -C "$rundir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    [[ -n "$cd" && "$seen" != *" $cd "* ]] || continue
    seen+="$cd "
    as_owner "$rundir" env GIT_TERMINAL_PROMPT=0 git -C "$rundir" fetch -q --all --prune 2>/dev/null ||
      echo "WARN fetch --all failed in $rundir ($id, as $(stat -c %U "$rundir"))" >&2
  done <<<"$1"
}

# behind RUNDIR -> "<ahead> <behind> <upstream-ahead>"
behind() {
  local d="$1" a b up=0 u
  a="$(git -C "$d" rev-list --count "origin/$br..HEAD" 2>/dev/null)" || return 1
  b="$(git -C "$d" rev-list --count "HEAD..origin/$br" 2>/dev/null)" || return 1
  u="$(git -C "$d" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
  if [ -n "$u" ] && [ "$u" != "origin/$br" ]; then
    up="$(git -C "$d" cherry HEAD "$u" 2>/dev/null | grep -c '^+' || true)"
  fi
  echo "$a $b $up"
}

# send_note ID BODY: one spool note to the lane from the orchestrator id.
send_note() {
  [ "$dry" = 0 ] || return 0
  local send=(bash "$_here/spool-send.sh")
  [ -z "${LANE_REBASE_SEND:-}" ] || send=("$LANE_REBASE_SEND")
  "${send[@]}" --from "${LANE_REBASE_FROM:-${SPOOL_ORCHESTRATOR_ID:-$(spl_role_seat 1)}}" \
    --to "$1" --kind note --no-ask --body "$2" >/dev/null 2>&1 && return 0
  # 5, 6 and 7 are exits AFTER delivery (spool-send.sh header): the note is
  # in the inbox, so it counts, or the next tick sends it again.
  case "$?" in 5|6|7) return 0 ;; esac
  echo "WARN note to $1 failed" >&2; return 1
}

# pp_pid RUNDIR -> check-pre-push.func.sh _pp_pidfile: "<pid> <start>" keyed by
# the tree it gates, under the cache of the user that runs the gate: one line
# from the tick's user's cache, one from the owner's (its ~/.cache, 0700, read
# as that owner) when the owner is another user (SPL-8296).
pp_pid() {
  local d="$1" o f home
  f="csi-spl/pre-push.$(printf '%s' "$d" | sha1sum | cut -c1-12).pid"
  cat "${XDG_CACHE_HOME:-$HOME/.cache}/$f" 2>/dev/null && echo
  o="$(stat -c %U "$d")" || return 0
  [ "$o" != "$me" ] || return 0
  home="$(getent passwd "$o" | cut -d: -f6)"
  [ -z "$home" ] || as_owner "$d" cat "$home/.cache/$f" 2>/dev/null || true
}

# busy_why RUNDIR ID -> why a rebase must wait this tick; rc 1 = free.
busy_why() {
  local d="$1" id="$2" gd pid start cur lk
  gd="$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null)" || { echo "no git dir"; return 0; }
  while read -r pid start _; do
    [[ "$pid" =~ ^[0-9]+$ ]] && [ -r "/proc/$pid/stat" ] || continue
    cur="$(cat "/proc/$pid/stat" 2>/dev/null || true)"; cur="${cur##*) }"; cur="$(awk '{ print $20 }' <<<"$cur")"
    if [ -z "$start" ] || [ "$start" = "$cur" ]; then echo "its check runs (pre-push pid $pid)"; return 0; fi
  done <<<"$(pp_pid "$d")"
  # spl-push-master.func.sh: its worker holds <state>/lock for its whole life.
  for lk in "$R/$id/lifetime/push-master/lock" "$gd/spl-push-master/lock"; do
    if [ -e "$lk" ] && ! flock -n "$lk" true 2>/dev/null; then echo "its land push runs"; return 0; fi
  done
  for lk in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD index.lock; do
    [ ! -e "$gd/$lk" ] || { echo "$lk in progress"; return 0; }
  done
  git -C "$d" symbolic-ref -q HEAD >/dev/null || { echo "detached HEAD"; return 0; }
  [ -z "$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null)" ] || { echo "uncommitted changes"; return 0; }
  return 1
}

# tick_wrote RUNDIR PATH TARGET...: PATH holds what a checkout of one of the
# TARGETs writes there: its mode and blob, or no file where the target has
# none (SPL-8296 R7 r6 W3: a mode change is the agent's).
tick_wrote() {
  local d="$1" p="$2" t w
  shift 2
  w="$(wt_obj "$d" "$p")"
  for t in "$@"; do
    [ "$w" != "$(tree_obj "$d" "$t" "$p")" ] || return 0
  done
  return 1
}

# restore_tree RUNDIR OLD-HEAD OLD-BRANCH OLD-STATUS UP-AHEAD: after a failed
# step, put HEAD and the tracked tree back as they were, but only when the
# tree was clean before and every path that now differs from the old HEAD
# holds what the step writes there (tick_wrote: the trunk, and the upstream
# when it was pulled). Any other change is the lane agent's, made while the
# tick ran, and nothing is reset. Prints "" when HEAD and the tree are as they
# were, else ", tree restored" or ", TREE DIFFERS from before[ (...)]".
restore_tree() {
  local d="$1" old="$2" ref="$3" st="$4" up="$5" p other="" t=("origin/$br")
  same() {
    [ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" = "$old" ] &&
      [ "$(git -C "$d" symbolic-ref -q HEAD 2>/dev/null)" = "$ref" ] &&
      [ "$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null)" = "$st" ]
  }
  same && return 0
  [ "$up" -eq 0 ] || t+=("${ref#refs/heads/}@{u}")
  while IFS= read -r -d '' p; do
    [ -z "$p" ] || tick_wrote "$d" "$p" "${t[@]}" || other+="${other:+,}$p"
  done < <(git -C "$d" diff --no-renames --name-only -z "$old" 2>/dev/null)
  if [ -z "$st" ] && [ -z "$other" ] && [ "$(git -C "$d" rev-parse -q --verify "$ref" 2>/dev/null)" = "$old" ]; then
    as_owner "$d" git -C "$d" checkout -q -f "${ref#refs/heads/}" >/dev/null 2>&1 || true
    as_owner "$d" git -C "$d" reset -q --hard "$old" >/dev/null 2>&1 || true
  fi
  if same; then echo ", tree restored"
  elif [ -n "$other" ]; then echo ", TREE DIFFERS from before (changed meanwhile, not reset: $other)"
  else echo ", TREE DIFFERS from before"; fi
}

REFUSED='You have unstaged changes|Your index contains uncommitted changes|would be overwritten by'
# git refused before it started a rebase: whatever rebase is stopped is not the step's
NOSTART='already a rebase-(merge|apply) directory'
PERMS='^sudo: |permission denied|operation not permitted|insufficient permission|read-only file system'

# stopped RUNDIR: a rebase stopped part way.
stopped() {
  local gd
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]
}

# ours RUNDIR OLD-HEAD ONTO: the stopped rebase is the tick's step, from
# OLD-HEAD onto ONTO; any other one the agent started (SPL-8296 R7 r4 W1).
ours() {
  local gd x
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  for x in rebase-merge rebase-apply; do
    [ -d "$gd/$x" ] || continue
    [ "$(cat "$gd/$x/orig-head" 2>/dev/null)" = "$2" ] && [ "$(cat "$gd/$x/onto" 2>/dev/null)" = "$3" ]
    return
  done
  return 1
}

# unmark FILE: its conflict markers without their labels.
unmark() { sed -E 's/^(<{7}|>{7}|\|{7}) .*/\1/' "$1"; }

# wt_obj RUNDIR PATH -> "<mode> <blob>" of PATH in the tree as git stages it
# (the owner's x bit, a symlink's target); "" when there is none.
wt_obj() {
  local f="$1/$2"
  if [ -L "$f" ]; then printf '120000 %s\n' "$(printf '%s' "$(readlink -- "$f")" | git -C "$1" hash-object --stdin)"
  elif [ -f "$f" ]; then
    printf '%s %s\n' "$(( 0$(stat -c %a -- "$f") & 0100 ? 100755 : 100644 ))" "$(git -C "$1" hash-object -- "$2" 2>/dev/null)"
  elif [ -e "$f" ]; then echo other; fi
}

# tree_obj RUNDIR TREE-ISH PATH -> "<mode> <blob>" of PATH there, "" when absent.
tree_obj() { git -C "$1" ls-tree "$2" -- "$3" 2>/dev/null | awk '{ print $1, $3 }'; }

# clobbers RUNDIR OLD-HEAD: a checkout of OLD-HEAD (the abort, or the branch)
# would overwrite a file in the tree that the index lacks. An ignored one is
# overwritten without a word, and the step removed it, so it is the agent's
# unless it holds that very blob (SPL-8296 R7 r5 W2), and so is one that
# stands where OLD-HEAD has a directory (a parent of the path, R7 r6 W2).
# Names are read NUL-ended: git quotes a non-ASCII one (R7 r6 W1).
clobbers() {
  local d="$1" x q
  while IFS= read -r -d '' x; do
    [ -n "$x" ] || continue
    q="$x"
    while [[ "$q" == */* ]]; do
      q="${q%/*}"
      if [ -L "$d/$q" ] || { [ -e "$d/$q" ] && [ ! -d "$d/$q" ]; }; then
        git -C "$d" ls-files --error-unmatch -- ":(literal)$q" >/dev/null 2>&1 || return 0
      fi
    done
    [ -e "$d/$x" ] || [ -L "$d/$x" ] || continue
    [ "$(wt_obj "$d" "$x")" = "$(tree_obj "$d" "$2" "$x")" ] || return 0
  done < <(comm -z -23 <(git -C "$d" ls-tree -r -z --name-only "$2" 2>/dev/null | sort -z) <(git -C "$d" ls-files -z 2>/dev/null | sort -zu))
  return 1
}

# tick_head RUNDIR ONTO: HEAD's reflog since the step's `rebase (start)` onto
# ONTO holds only its picks, no commit the agent made on the detached HEAD
# during the replay or after the stop (SPL-8296 R7 r5 W3). rc 1 it holds
# another entry, 2 it has no `rebase (start)` (no reflog: expired, deleted or
# core.logAllRefUpdates=false), so it could not be checked (R7 r6 N1).
tick_head() {
  local h s
  while read -r h s; do
    case "$s" in
      "rebase (start):"*) [ "$h" = "$2" ]; return ;;
      "rebase (pick):"*) ;;
      *) return 1 ;;
    esac
  done < <(git -C "$1" reflog show --format='%H %gs' HEAD 2>/dev/null)
  return 2
}

# pick_only RUNDIR OLD-HEAD: the stopped pick's index and tree hold exactly
# what the pick wrote, recomputed apart (a merge-tree of REBASE_HEAD onto HEAD
# over REBASE_HEAD^, conflict labels aside), file modes included, and the
# abort back to OLD-HEAD overwrites no file the index lacks: no change of the
# agent's, staged or not, would be lost by `rebase --abort` (SPL-8296 R7 r4
# W2, r5 W2). rc 1 when that is not proven, 2 when git could not recompute it.
pick_only() {
  local d="$1" p e x em im b o t
  p="$(git -C "$d" rev-parse -q --verify REBASE_HEAD)" || return 2
  ! git -C "$d" rev-parse -q --verify "$p^2" >/dev/null || return 1
  b="$(git -C "$d" rev-parse -q --verify "$p^")" || return 2
  # two commits on the pick's parent, so a plain merge-tree takes it as their
  # base: git before 2.40 has no --merge-base (SPL-8296 R7 r5 W1)
  local c=(as_owner "$d" env GIT_AUTHOR_NAME=lane-rebase-tick GIT_AUTHOR_EMAIL=tick@localhost
           GIT_COMMITTER_NAME=lane-rebase-tick GIT_COMMITTER_EMAIL=tick@localhost git -C "$d")
  o="$("${c[@]}" commit-tree -p "$b" -m ours "HEAD^{tree}" 2>/dev/null)" &&
    t="$("${c[@]}" commit-tree -p "$b" -m theirs "$p^{tree}" 2>/dev/null)" || return 2
  e="$("${c[@]}" merge-tree --write-tree "$o" "$t" 2>/dev/null)"
  [ "$?" -le 1 ] && e="$(head -1 <<<"$e")" && [[ "$e" =~ ^[0-9a-f]{40,64}$ ]] || return 2
  while IFS= read -r -d '' x; do
    [ -n "$x" ] || continue
    em="$(tree_obj "$d" "$e" "$x")"
    if [ -n "$(git -C "$d" ls-files -u -- "$x" 2>/dev/null)" ]; then
      if [ -n "$em" ]; then
        [ -f "$d/$x" ] && [ ! -L "$d/$x" ] && [ "$(wt_obj "$d" "$x" | cut -d' ' -f1)" = "${em%% *}" ] &&
          cmp -s <(unmark "$d/$x") <(git -C "$d" cat-file blob "${em#* }" | unmark /dev/stdin) || return 1
      else
        [ -z "$(wt_obj "$d" "$x")" ] || return 1
      fi
    else
      im="$(git -C "$d" ls-files -s -- "$x" 2>/dev/null | awk '{ print $1, $2 }')"
      [ "$im" = "$em" ] && [ "$(wt_obj "$d" "$x")" = "$im" ] || return 1
    fi
  done < <({ git -C "$d" diff --no-renames --name-only -z HEAD; git -C "$d" diff --no-renames --cached --name-only -z HEAD
             git -C "$d" diff --no-renames --name-only -z HEAD "$e"; git -C "$d" ls-files -u -z | cut -z -f2; } 2>/dev/null | sort -zu)
  ! clobbers "$d" "$2"
}

# undo_stopped ID RUNDIR OLD-HEAD OLD-BRANCH STEP [nocheck]: the tick's rebase
# stopped over a change the agent made while it ran (SPL-8296 W1), or on a
# pick git could not check (nocheck, R7 r5 W1). No reset: `rebase --quit`
# drops the rebase and keeps HEAD and the tree, then a plain checkout of the
# branch (its ref never moved) carries the change, or refuses and writes
# nothing; not tried when it would overwrite an ignored file (clobbers).
# Not done: HEAD stays detached, one note to the lane.
undo_stopped() {
  local id="$1" d="$2" old="$3" b="${4#refs/heads/}" step="$5" at co="git checkout"
  local why="its tree changed while the tick ran" cause="stopped over a change you made while it ran"
  if [ "${6:-}" = nocheck ]; then
    why="its stopped pick could not be checked (git merge-tree failed)"
    cause="stopped on a conflict, and this box's git could not prove that an abort keeps every change of yours"
  fi
  as_owner "$d" git -C "$d" rebase --quit >/dev/null 2>&1 || true
  if ! clobbers "$d" "$old" && as_owner "$d" git -C "$d" checkout -q "$b" >/dev/null 2>&1 &&
     [ "$(git -C "$d" rev-parse HEAD)" = "$old" ]; then
    echo "SKIP $id $why ($step stopped, undone without a reset: HEAD ${old:0:10}, the change kept)"
    return 0
  fi
  at="$(git -C "$d" rev-parse --short=10 HEAD)"
  # a conflicted index refuses a plain checkout (R7 r3 N1)
  [ -z "$(git -C "$d" ls-files -u 2>/dev/null)" ] || co="git checkout -f"
  echo "SKIP $id $why ($step stopped, the change kept, HEAD DETACHED at $at, $b still at ${old:0:10})"
  send_note "$id" "REBASE-STOPPED: the box's $step $cause. Nothing was reset: your change is in the tree, HEAD is detached at $at and your branch $b is still at ${old:0:10}. Save the change, then '$co $b' (SPL-8296)." || true
}

# leave_stopped ID RUNDIR OLD-HEAD OLD-BRANCH STEP [nocheck]: HEAD holds a
# commit the step did not make, or its reflog cannot show (tick_head):
# nothing is ended or reset (R7 r5 W3, r6 N1).
leave_stopped() {
  local id="$1" d="$2" old="$3" b="${4#refs/heads/}" step="$5" at why what keep="Keep that commit"
  at="$(git -C "$d" rev-parse --short=10 HEAD)"
  why="HEAD holds a commit made while the tick ran"; what="HEAD $at holds a commit made while it ran, not by the box"
  if [ "${6:-}" = nocheck ]; then
    why="HEAD could not be checked for a commit made while the tick ran (no reflog of the step)"
    what="HEAD $at could not be checked for a commit made while it ran (HEAD has no reflog of the step)"
    keep="If HEAD holds a commit of yours, keep it"
  fi
  echo "SKIP $id $why ($step stopped, left as it is: HEAD DETACHED at $at, $b still at ${old:0:10})"
  send_note "$id" "REBASE-STOPPED: the box's $step stopped, and $what. Nothing was ended or reset: the rebase is still stopped and your branch $b is still at ${old:0:10}. $keep ('git branch <name> $at'), then 'git rebase --abort' (SPL-8296)." || true
}

# rebase_lane ID RUNDIR BEHIND UP-AHEAD: rebase onto its upstream, then onto
# the trunk, as the worktree's owner; rc 0 rebased, 2 skipped, 3 conflict,
# 4 refused by a permission (PERM).
rebase_lane() {
  local id="$1" d="$2" why old orig ref st cn ce stamp step="" err="" tree o u onto po th up="$4"
  if why="$(busy_why "$d" "$id")"; then echo "SKIP $id $why"; return 2; fi
  if [ "$dry" = 1 ]; then echo "WOULD-REBASE $id behind=$3 upstream_ahead=$4"; return 0; fi
  old="$(git -C "$d" rev-parse HEAD)"; ref="$(git -C "$d" symbolic-ref -q HEAD)"
  st="$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null)"
  cn="$(git -C "$d" log -1 --format=%cn)"; ce="$(git -C "$d" log -1 --format=%ce)"
  orig="$old"
  local g=(as_owner "$d" env LC_ALL=C GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 git -C "$d" -c user.name="$cn" -c user.email="$ce")
  # free: no rebase stopped, HEAD still on the branch (the agent may have
  # started its own since busy_why looked)
  free() { ! stopped "$d" && [ "$(git -C "$d" symbolic-ref -q HEAD)" = "$ref" ]; }
  if [ "$up" -gt 0 ]; then
    # the upstream as `pull --rebase` replays it, without its fetch (done
    # above): a plain rebase refuses only over a rebase already there (R7 r4 W1)
    u="$(git -C "$d" rev-parse --symbolic-full-name "${ref#refs/heads/}@{u}" 2>/dev/null)" &&
      onto="$(git -C "$d" rev-parse -q --verify "$u^{commit}")" || { echo "SKIP $id its upstream is gone (nothing written)"; return 2; }
    free || { echo "SKIP $id its own rebase started while the tick ran (nothing written)"; return 2; }
    if err="$("${g[@]}" rebase -q --no-autostash --fork-point "$u" 2>&1 >/dev/null)"; then
      # the trunk step starts from the pulled branch (R7 r4 N1)
      old="$(git -C "$d" rev-parse HEAD)"; up=0
    else step="rebase onto its upstream"; fi
  fi
  if [ -z "$step" ]; then
    onto="$(git -C "$d" rev-parse -q --verify "origin/$br^{commit}")"
    free || { echo "SKIP $id its own rebase started while the tick ran (nothing written)"; return 2; }
    err="$("${g[@]}" rebase -q --no-autostash "origin/$br" 2>&1 >/dev/null)" || step="rebase onto origin/$br"
  fi
  if [ -z "$step" ]; then
    echo "REBASED $id ${orig:0:10}..$(git -C "$d" rev-parse --short=10 HEAD) behind=$3"; return 0
  fi
  # git refused to start a rebase, or the rebase stopped now is not the step's:
  # the agent's own, started after the step was checked for one (SPL-8296 R7
  # r2 W2, r3 W1, r4 W1). Never ended by the tick.
  if grep -qiE "$NOSTART" <<<"$err" || { stopped "$d" && ! ours "$d" "$old" "$onto"; }; then
    if stopped "$d"; then echo "SKIP $id its own rebase started while the tick ran ($step refused, nothing written)"
    else echo "SKIP $id its tree changed while the tick ran ($step refused, nothing written)"; fi
    return 2
  fi
  if stopped "$d"; then
    th=0; tick_head "$d" "$onto" || th=$?
    [ "$th" = 0 ] || { leave_stopped "$id" "$d" "$old" "$ref" "$step" "$([ "$th" = 2 ] && echo nocheck)"; return 2; }
    # `rebase --abort` is a hard reset: only over the tick's own conflict or
    # permission stop, never over a change the agent made while it ran.
    po=1
    if ! grep -qiE "$REFUSED" <<<"$err" && grep -qiE "$PERMS|^CONFLICT \(|could not apply" <<<"$err"; then
      po=0; pick_only "$d" "$old" || po=$?
    fi
    if [ "$po" = 0 ]; then
      # a refused abort (an untracked file in its way) leaves it stopped (R7 r3 N2)
      if ! "${g[@]}" rebase --abort >/dev/null 2>&1 && stopped "$d"; then
        undo_stopped "$id" "$d" "$old" "$ref" "$step"; return 2
      fi
    else
      undo_stopped "$id" "$d" "$old" "$ref" "$step" "$([ "$po" = 2 ] && echo nocheck)"; return 2
    fi
  elif grep -qiE "$REFUSED" <<<"$err"; then
    # git refused over a local change the agent made meanwhile: it wrote nothing.
    echo "SKIP $id its tree changed while the tick ran ($step refused, nothing written)"; return 2
  fi
  tree="$(restore_tree "$d" "$old" "$ref" "$st" "$up")"
  if grep -qiE "$PERMS" <<<"$err"; then
    o="$(stat -c %U "$d")"
    echo "PERM $id $step as $o: $(grep -iE -m1 "$PERMS" <<<"$err"); HEAD $(git -C "$d" rev-parse --short=10 HEAD) (was ${old:0:10})$tree"
    return 4
  fi
  echo "CONFLICT $id $step aborted, HEAD $(git -C "$d" rev-parse --short=10 HEAD) (was ${old:0:10})$tree"
  stamp="$R/$id/lifetime/rebase-conflict"
  [ "$(cat "$stamp" 2>/dev/null)" != "$old" ] || return 3
  send_note "$id" "REBASE-CONFLICT: the box's $step ($3 behind origin/$br) hit a conflict and was aborted; your branch is unchanged at ${old:0:10}. Stop, do not resolve it: post BLOCKED BY rebase conflict with origin/$br IN <your topic>, BECAUSE <files> and send the same line to the orchestrator (owner msg 4fd9909e, SPL-8237)." &&
    mkdir -p "$R/$id/lifetime" && echo "$old" >"$stamp"
  return 3
}

# live_ids LANES -> the live lane ids of the fleet (lane map) and of this box.
live_ids() {
  if [ -n "${LANE_REBASE_LIVE_IDS+x}" ]; then echo " $LANE_REBASE_LIVE_IDS "; return 0; fi
  local m
  m="$(LANE_CHECK_TIMEOUT=60 timeout 90 bash "$_here/lane-map.sh" list 2>/dev/null |
       awk '$2 == "live" { sub(/@.*/, "", $1); print $1 }' || true)"
  echo " $(printf '%s\n%s\n' "$m" "$(cut -f1 <<<"$1")" | sort -u | paste -sd' ' -) "
}

# overlap ID RUNDIR -> OVERLAP lines for the other lanes' review/wip branches
# changed since this lane's last tick (state: <ID>/lifetime/overlap.seen).
overlap() {
  local id="$1" d="$2" seen="$R/$1/lifetime/overlap.seen" mine slug ref sha ct name own files cur="" k mt
  local -A was=()
  if [ -r "$seen" ]; then
    while read -r k sha; do [ -z "$k" ] || was["$k"]="$sha"; done <"$seen"
  fi
  mine="$(git -C "$d" diff --name-only "origin/$br...HEAD" 2>/dev/null | sort -u)"
  slug="$(git -C "$d" symbolic-ref -q --short HEAD 2>/dev/null || true)"; slug="${slug#"$id"-}"
  while read -r ref sha ct; do
    [ -n "$ref" ] || continue
    name="${ref#refs/remotes/origin/}"
    cur+="$name $sha"$'\n'
    [ $(((now - ct) / 86400)) -lt "$days" ] || continue
    [[ ! "/$name/" =~ [^a-z0-9]"$id"[^0-9] ]] || continue
    [ -z "$slug" ] || [[ "$name" != *"/$slug" && "$name" != *"-$slug" ]] || continue
    [ "${was[$name]:-}" != "$sha" ] || continue
    [ -n "$mine" ] || continue
    [[ "/$name" =~ [^a-z]([acgmoqu]-[0-9]{3})([^0-9]|$) ]] || continue
    own="${BASH_REMATCH[1]}"
    [[ "$live" == *" $own "* ]] || continue
    # rc 0 merges clean, 1 conflicts (its conflicted paths after the tree id)
    mt="$(as_owner "$d" git -C "$d" merge-tree --write-tree --name-only HEAD "$sha" 2>/dev/null)" && continue
    [ "$?" = 1 ] || continue
    files="$(awk 'NR > 1 && !NF { exit } NR > 1' <<<"$mt" | sort -u | comm -12 - <(printf '%s\n' "$mine") | paste -sd, -)"
    [ -n "$files" ] || continue
    echo "OVERLAP $name $own $files"
  done < <(git -C "$d" for-each-ref --format='%(refname) %(objectname) %(committerdate:unix)' \
             refs/remotes/origin/review refs/remotes/origin/wip 2>/dev/null)
  [ "$dry" = 1 ] || { mkdir -p "${seen%/*}" && printf '%s' "$cur" >"$seen"; }
}

lanes="$(live_lanes)"
[ "$dry" = 1 ] || fetch_repos "$lanes"
live="$(live_ids "$lanes")"
n=0; reb=0; skp=0; cfl=0; prm=0; ovl=0; bs=""
while IFS=$'\t' read -r id rundir; do
  [ -n "$id" ] || continue
  m="$(behind "$rundir")" || continue
  read -r a b up <<<"$m"
  [ "$a" -gt 0 ] || continue
  n=$((n + 1)); bs+="$b"$'\n'
  if [ "$b" -gt 0 ] || [ "$up" -gt 0 ]; then
    rc=0; rebase_lane "$id" "$rundir" "$b" "$up" || rc=$?
    case "$rc" in 0) reb=$((reb + 1)) ;; 2) skp=$((skp + 1)) ;; 4) prm=$((prm + 1)) ;; *) cfl=$((cfl + 1)) ;; esac
  fi
  ol="$(overlap "$id" "$rundir")"
  [ -n "$ol" ] || continue
  printf '%s\n' "$ol" | sed "s/^/$id /"
  ovl=$((ovl + $(grep -c . <<<"$ol")))
  send_note "$id" "Other lanes' in-flight branches change files your branch changes (SPL-8237); compare scopes and talk to that lane before you go on:"$'\n'"$ol" || true
done <<<"$lanes"
printf '%s' "$bs" | sort -n | awk -v n="$n" -v r="$reb" -v s="$skp" -v c="$cfl" -v o="$ovl" -v p="$prm" '
  NF { b[++i] = $1 }
  END { med = n ? (n % 2 ? b[(n + 1) / 2] : int((b[n / 2] + b[n / 2 + 1]) / 2)) : 0
        printf "lanes=%d rebased=%d skipped=%d conflicts=%d overlaps=%d median_behind=%d max_behind=%d perms=%d\n", n, r, s, c, o, med, n ? b[n] : 0, p }'
