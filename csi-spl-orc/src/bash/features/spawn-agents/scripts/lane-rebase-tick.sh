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
#   2. per lane whose branch holds commits not on origin/<trunk> and is
#      behind it, or whose own upstream branch (not the trunk) holds commits
#      it lacks:
#      - its agent is ALIVE (SPL-9520; owner HUM-10, t1 91e93445: "REBASING
#        MUST HAPPEN EVERY 5 MIN UNTILL THE FEATURE BRANH IS MERGED"; a
#        waiting agent acts only when woken): replayed in a throwaway worktree
#        as below, then its own folder moved by live_move, only when every
#        check holds right before the replay and again under the lane's
#        index.lock, which the tick takes as git does, so the agent's own git
#        refuses meanwhile: nothing uncommitted, staged or untracked outside
#        the gitignore; no index.lock, rebase, merge, cherry-pick, revert or
#        bisect; no gate or self-check (busy marker, pidfile), push worker,
#        gate slot (slot-*.who of its id) or tool process in its folder (git,
#        go, pnpm, npm, make, node from a shell, ./run, a shell the agent
#        started); its agent idle for env.box.lane_rebase_idle_s (120) s,
#        read from its claude transcript's mtime, else from its pane's text
#        unchanged across ticks. Any check unreadable: skip (fail closed).
#        The files move by `read-tree -m -u OLD NEW` (git checkout's own
#        two-tree merge: a changed or untracked file in the way refuses it,
#        nothing written), the branch by `update-ref <ref> NEW OLD` (refused
#        when it moved: the files go back), the index renamed in as git
#        does; only when `git cherry NEW OLD` shows every commit kept. A
#        conflict: one `BLOCKED BY rebase conflict with <sha> IN <id>,
#        BECAUSE <files>` line to the agent and the dispatch holder, once per
#        HEAD and files. SPL-8296 had stopped every write here after seven
#        review rounds lost a change (the tick edited the live folder: an
#        abort or reset over an edit made meanwhile); those writes are gone:
#        the replay never runs in the folder, and the one write is a move git
#        itself checks, under the lock.
#        Alive: the registry pane of its id, or of
#        another id on the same folder, is in tmux (every lane when tmux
#        lists no pane), or a process other than the tick's has the folder
#        (or a folder under it) as its cwd or the id as its SPOOL_AGENT_ID
#        (under this SPOOL_ROOT), read as the tick's user, the folder's
#        owner and the box's agent user (box.env SPOOL_AGENT_USER; each
#        sees only its own processes, R7 r9 N1: a tick run as the owner
#        sees no agent's; one unreadable: one PERM line). A pane lost in a tmux restart leaves
#        its agent running (R7 r8 W2). The pane of a lane its work window
#        closed (lifetime/work-window-held) runs a sleep and does not count;
#        a process of that lane does (SPL-10339). SPL-8296: seven review rounds found a
#        change of the agent's lost while the tick rebased, aborted or reset
#        in a live agent's tree (holder ruling, send-back r8), so it writes
#        there no more.
#      - its agent is gone: replayed in a throwaway worktree of the same
#        repository (detached at its HEAD, hooks off; under
#        LANE_REBASE_TMPDIR, named lane-rebase.<tick pid>.*, removed with
#        its own entry whatever happens, TERM included, never by a
#        repository-wide `worktree prune`, which drops the worktrees of
#        other users; the folders of a tick that is gone are removed by the
#        next tick), under the committer of its HEAD: `git rebase --fork-point @{u}` (pull --rebase without its
#        fetch) when that upstream is ahead, then `git rebase
#        origin/<trunk>`. Never -i (no keyboard; the same result for a
#        linear branch), never -X, never --autostash, never a merge commit,
#        never a push. A conflict: the throwaway worktree is dropped, the
#        lane's folder is never touched, one CONFLICT line and one
#        REBASE-CONFLICT note to the lane per HEAD. Else the lane is moved to
#        the replayed commit by `git reset --keep` (git refuses it over any
#        local change), and only when its folder is fully clean (nothing
#        staged, unstaged or untracked), no ignored file stands where the
#        new commit writes, its owner may write every directory the move
#        changes, and its agent is still gone (read again right before the
#        move); else one SKIP or PERM line and nothing written. A replay
#        that failed (CONFLICT, PERM, an ignored file in the way) is not run
#        again for the same HEAD, trunk and upstream: the next ticks repeat
#        its line, marked remembered (state <ID>/lifetime/rebase-failed);
#        a PERM of the agent's last read is not a failed replay and is not
#        remembered (move_lane rc 5, SPL-8475). A commit
#        made on the branch between that check and the move is put back on
#        it (the move's own entry in HEAD's reflog names the commit it moved
#        from). No step ever aborts or resets a change in the lane's folder.
#        Not covered: a change made in the instant between the last check
#        and git's own (`reset --keep` drops a change that is only staged
#        and a symlink where the new commit has a directory); there is no
#        live agent in such a folder to make one.
#      Skipped too, one SKIP line: its pre-push gate or its
#      do_spl_review_ready self-check runs (SPL-8458: the busy marker both
#      write in the lane's git dir, csi-spl-iac lib/bash/funcs/
#      tree-busy.func.sh, pid and start time alive; a dead one is removed,
#      never blocks; and for a gate of older code the pidfile of
#      check-pre-push.func.sh, "<pid> <pgid> <start> <tree>", the pgid blank
#      when ps gave none), its push worker
#      holds its lock (spl-push-master.func.sh), a rebase, merge,
#      cherry-pick, revert or index.lock is there, HEAD is detached, or
#      anything is uncommitted. Every git step that writes (the fetch, the
#      throwaway worktree and its rebases, the move, the overlap's
#      merge-tree) runs as the OS user that owns the worktree: directly when
#      the tick runs as that user, else `sudo -n -u <owner>` (SPL-8296: the
#      cron ran as another user, could not write the lanes and read every
#      lane as CONFLICT). A step refused by a permission (sudo, an
#      unwritable directory) is one PERM line, never a CONFLICT and no note.
#   3. the overlap, for each lane whose agent is alive: each origin/review/*
#      and origin/wip/* branch of another
#      LIVE lane, changed since the lane's last tick and committed in the last
#      LANE_OVERLAP_MAX_DAYS (3) days, that conflicts with the lane: `git
#      merge-tree --write-tree HEAD <ref>` exits 1 (hunks, not file names: two
#      lanes adding keys to the shared cnf files is no overlap; c-128's
#      measure 19:3xZ, ~60 branches by file name, one live lane). Each makes
#      one line `OVERLAP <branch> <owner lane> <conflicting file,...>`, sent to
#      the lane as one note per tick. The lane's own branches (its id or its
#      branch slug in the name) are left out. The owner lane is `<id>@<box>`
#      from the fleet lane map (lane-map.sh, any box; this box's live lanes
#      when the hub is silent), never the bare id (SPL-8450: one box's
#      c-040 branch was read as the other box's c-040; a reused id got the old lane's
#      branches): the live lane holding the issue key in the branch's commit
#      subjects (`fix(orc, SPL-12): ...`), whatever its id, and of several
#      lanes holding it (a shared key) the one of the id in its name; else
#      the one live lane of that id, with no key known when the branch
#      has one; the lane itself is left
#      out (a takeover of another id's branch). No such lane, the id
#      live on two boxes with no key, or the key diss or done on the hub (one
#      do_spl_issue_status read per key per tick, in the tick's shell, only
#      for a branch that conflicts; there is no cached read between ticks):
#      no line. A shared key none of whose lanes is the branch's id, or a key
#      no live lane holds while the id's one live lane holds another, is no
#      guess: one `<lane> OWNER? <branch> <files>: <why>` line in the tick's
#      log, no note (SPL-8450 R7 W1, N1).
#   4. the lanes are the registry's (last row per id) and the worktree rows
#      of workdirs.tsv with no registry row (SPL-9520: agent-id-retire.sh
#      moves a closed lane there, so a READY lander that exited was never
#      ticked): rebased as a gone agent's, no note; one closed more than
#      LANE_REBASE_RETIRED_DAYS (3) days ago is named, not rebased.
# Then one `BEHIND <id> <branch> behind=<n> why=<unsafe|conflict|perm|gone|
# retired>: <line>` per branch still behind origin/<trunk>.
# Last line: lanes= rebased= skipped= conflicts= overlaps= median_behind=
# max_behind= (behind before this tick's rebases) perms= live_rebased= (of
# rebased, the lanes whose agent is alive).
#
# Usage: lane-rebase-tick.sh [--dry-run]   (--dry-run: every lane now, report
#        only: no fetch, no rebase, no note, no state written)
# Env: SPOOL_ROOT, SPOOL_TMUX_SOCKET, LANE_REBASE_EVERY_MIN (else the cnf),
#      LANE_REBASE_BRANCH (master), LANE_OVERLAP_MAX_DAYS (3),
#      LANE_REBASE_CNF_DIR (csi-spl-cnf/csi-spl), LANE_REBASE_ENV (box.env
#      SPOOL_FLEET_ENV, else prd), LANE_REBASE_FROM (the orchestrator id),
#      LANE_REBASE_SEND (the sender, default spool-send.sh), LANE_REBASE_NOW
#      (epoch seconds; tests), LANE_REBASE_LIVE_IDS (the live lanes,
#      space-separated `<id>[@<box>][:<issue key>]`, a bare id this box's,
#      instead of the lane map; tests), LI_HUB_STATUS_CMD (the issue status
#      read, lane-issue.inc.sh; tests), LANE_REBASE_PANES
#      (the tmux pane ids alive, space-separated, instead of tmux; tests),
#      LANE_REBASE_TMPDIR (where the throwaway worktrees go, /var/tmp),
#      LANE_REBASE_IDLE_S (else the cnf), LANE_REBASE_RETIRED_DAYS (3),
#      LANE_REBASE_HOLDER (the dispatch holder, else the lease), tests only:
#      LANE_REBASE_GATE_SLOT_DIR, LANE_REBASE_TRANSCRIPT_HOMES,
#      LANE_REBASE_CAPTURE (the pane text reader).
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve
# shellcheck source=../../../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh
. "$_here/../../../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh"

R="$SPOOL_ROOT"
dry=0
case "${1:-}" in --dry-run) dry=1 ;; "") ;; *) echo "usage: lane-rebase-tick.sh [--dry-run]" >&2; exit 64 ;; esac
now="${LANE_REBASE_NOW:-$(date +%s)}"; br="${LANE_REBASE_BRANCH:-master}"; days="${LANE_OVERLAP_MAX_DAYS:-3}"

# cnf_box KEY DEFAULT: env.box.<KEY> of <env>.env.yaml over all.env.yaml, else DEFAULT.
cnf_box() {
  local dir="${LANE_REBASE_CNF_DIR:-$_here/../../../../../../csi-spl-cnf/csi-spl}" envn v="" one
  envn="${LANE_REBASE_ENV:-${SPOOL_FLEET_ENV:-prd}}"
  if command -v yq >/dev/null 2>&1 && [ -r "$dir/all.env.yaml" ]; then
    one="$dir/$envn.env.yaml"; [ -r "$one" ] || one=""
    # shellcheck disable=SC2016 # yq's own $i
    v="$(yq ea -r '. as $i ireduce ({}; . * $i) | .env.box.'"$1"' // ""' "$dir/all.env.yaml" ${one:+"$one"} 2>/dev/null || true)"
  fi
  echo "${v:-$2}"
}
every="${LANE_REBASE_EVERY_MIN:-$(cnf_box lane_rebase_every_min 5)}"
# SPL-9520: a live agent's lane is written only when its agent made no tool
# call for idle_s seconds (cnf env.box.lane_rebase_idle_s, 120)
idle_s="${LANE_REBASE_IDLE_S:-$(cnf_box lane_rebase_idle_s 120)}"
# a retired lane (workdirs.tsv) is rebased up to this many days after it closed
rdays="${LANE_REBASE_RETIRED_DAYS:-3}"
for v in "$every" "$days" "$now" "$idle_s" "$rdays"; do
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "lane-rebase-tick.sh: the cadence, the idle seconds, LANE_OVERLAP_MAX_DAYS, LANE_REBASE_RETIRED_DAYS and LANE_REBASE_NOW must be integers" >&2; exit 64; }
done
[ "$every" -ge 1 ] || { echo "lane-rebase-tick.sh: lane_rebase_every_min must be 1 or more" >&2; exit 64; }
[[ "$br" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "lane-rebase-tick.sh: bad LANE_REBASE_BRANCH '$br'" >&2; exit 64; }
[ -r "$R/registry.tsv" ] || { echo "lane-rebase-tick.sh: no $R/registry.tsv" >&2; exit 1; }
# the overlap needs `git merge-tree --write-tree` (git 2.38): without it every
# overlap would go unseen without a word, so an older git runs no tick.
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

# as_user USER CMD...: CMD as USER, directly when that is the tick's user.
as_user() {
  local u="$1"; shift
  if [ "$u" = "$me" ]; then "$@"; else sudo -n -u "$u" "$@"; fi
}

# as_owner DIR CMD...: CMD as the OS user that owns DIR (SPL-8296).
as_owner() {
  local o; o="$(stat -c %U "$1")" || return 1
  shift
  as_user "$o" "$@"
}

# where the throwaway worktrees go, resolved: git records a worktree by its
# real path
tmpbase="$(realpath -m "${LANE_REBASE_TMPDIR:-/var/tmp}")"

is_role_seat() {
  spl_is_role_seat "$1" && return 0
  grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$R/dispatch/lease.conf" 2>/dev/null
}

# panes_now -> the tmux pane ids alive, one per line.
panes_now() {
  if [ -n "${LANE_REBASE_PANES+x}" ]; then tr ' ' '\n' <<<"$LANE_REBASE_PANES"; return 0; fi
  spool_tmux_argv
  "${SPOOL_TM[@]}" list-panes -a -F '#{pane_id}' 2>/dev/null || true
}

# procs_of DIR ID ROOT SELF -> the pids, other than SELF and its children,
# whose cwd is DIR or under it, or whose environment names ID as
# SPOOL_AGENT_ID under the spool root ROOT (or none). The user that runs it
# reads only its own processes; self-contained, so the owner runs it too.
# A process that ended (or was between two programs) before it was judged has
# no environment left to read: it says nothing about its root, so everything
# is read again (its child may live on); after 3 reads it counts (SPL-9808: a
# real seat's process of the same id, another root, read as alive).
procs_of() {
  local d="$1" id="$2" root="$3" self="$4" e p q s n out v
  for n in 1 2 3; do
    out="$({ find /proc -mindepth 2 -maxdepth 2 -name cwd -printf '%h\t%l\n' 2>/dev/null |
        awk -F'\t' -v d="$d" '$2 == d || index($2, d "/") == 1 { print $1 }'
      grep -s -a -z -l -x -- "SPOOL_AGENT_ID=$id" /proc/[0-9]*/environ 2>/dev/null | while IFS= read -r e; do
        # one read, so the root is this same process's, never half of it
        v=(); { mapfile -d '' -t v <"$e"; } 2>/dev/null
        s=""; for q in "${v[@]}"; do case "$q" in SPOOL_ROOT=*) s="$q"; [ "$q" != "SPOOL_ROOT=$root" ] || break ;; esac; done
        [ -z "$s" ] || [ "$s" = "SPOOL_ROOT=$root" ] || continue
        printf '%s\n' "${e%/environ}"
      done; } | while IFS= read -r p; do
      p="${p#/proc/}"; q="$p"
      while [[ "$q" =~ ^[0-9]+$ ]] && [ "$q" -gt 1 ]; do
        [ "$q" != "$self" ] || continue 2
        s="$(cat "/proc/$q/stat" 2>/dev/null)" || break
        read -r _ q _ <<<"${s##*) }"
      done
      if grep -s -q -a . "/proc/$p/environ" 2>/dev/null; then echo "$p"; else echo "$p unread"; fi
    done)"
    [[ "$out" == *unread* ]] || break
  done
  [ -z "$out" ] || printf '%s\n' "$out"
}

# alive ID RUNDIR -> rc 0 its agent may be alive (read now: the registry, the
# tmux panes, the processes of the tick's user, the folder's owner and the
# box's agent user), 1 gone, 2 some user's processes could not be read (why,
# on stdout). The pane of an id its work window closed says nothing: only its
# processes do (SPL-10339).
alive() {
  local id="$1" d="$2" panes pane pid o u out
  panes="$(panes_now)"
  [ -n "$panes" ] || return 0
  while IFS=$'\t' read -r pid pane; do
    [ -z "$pane" ] || ! grep -qxF -- "$pane" <<<"$panes" || spool_window_held "$pid" >/dev/null || return 0
  done < <(awk -F'\t' -v id="$id" -v d="$d" 'NF >= 5 { pane[$1] = $3; dir[$1] = $4 }
             END { for (i in pane) if (i == id || dir[i] == d) print i "\t" pane[i] }' "$R/registry.tsv")
  [ -z "$(procs_of "$d" "$id" "$R" "$$")" ] || return 0
  o="$(stat -c %U "$d")" || { echo "its folder's owner is unknown"; return 2; }
  for u in $(printf '%s\n' "$o" "${SPOOL_AGENT_USER:-}" | awk -v me="$me" 'NF && $0 != me && !s[$0]++'); do
    # shellcheck disable=SC2016 # that user's shell expands them
    if ! out="$(as_user "$u" bash -c "$(declare -f procs_of)"'; procs_of "$@" && echo ok' _ "$d" "$id" "$R" "$$" 2>&1)" ||
       [ "$(tail -1 <<<"$out")" != ok ]; then
      echo "its processes could not be read as $u: $(head -1 <<<"$out")"; return 2
    fi
    [ "$out" = ok ] || return 0
  done
  return 1
}

# lane_rows -> "<ID>\t<vendor>\t<rundir>\t<src>" per worker lane: the last
# registry row of each id (src reg), then each worktree row of workdirs.tsv
# whose id has no registry row (SPL-9520: agent-id-retire.sh drops a lane's
# registry row when its window closes and lists its folder there for the
# 24 h disk sweep, so a READY lander that exited at once was never ticked):
# src retired, or retired-old when it closed more than rdays days ago.
lane_rows() {
  local reg id d fin t
  reg="$(awk -F'\t' 'NF >= 5 { row[$1] = $1 "\t" $2 "\t" $4 } END { for (i in row) print row[i] }' "$R/registry.tsv")"
  [ -z "$reg" ] || awk -F'\t' '{ print $0 "\treg" }' <<<"$reg"
  [ -r "$R/workdirs.tsv" ] || return 0
  awk -F'\t' '$1 !~ /^#/ && $2 == "worktree" && $3 != "" { row[$1] = $3 "\t" $6 } END { for (d in row) print d "\t" row[d] }' "$R/workdirs.tsv" |
  while IFS=$'\t' read -r d id fin; do
    awk -F'\t' -v i="$id" -v d="$d" '$1 == i || $3 == d { f = 1 } END { exit !f }' <<<"$reg" && continue
    t="$(date -d "$fin" +%s 2>/dev/null || echo 0)"
    if [ $(((now - t) / 86400)) -lt "$rdays" ]; then printf '%s\t-\t%s\tretired\n' "$id" "$d"
    else printf '%s\t-\t%s\tretired-old\n' "$id" "$d"; fi
  done
}

# live_lanes -> "<ID>\t<rundir>\t<alive>\t<vendor>\t<src>" per worker lane
# with a folder (lane-age-report.sh's test); alive 1 alive, 0 gone, 2 unknown
# (alive()).
live_lanes() {
  local id rundir rc vendor src
  lane_rows |
  while IFS=$'\t' read -r id vendor rundir src; do
    is_role_seat "$id" && continue
    [ -d "$rundir" ] || continue
    git -C "$rundir" rev-parse --verify -q "origin/$br" >/dev/null 2>&1 || continue
    rc=0; alive "$id" "$rundir" >/dev/null || rc=$?
    case "$rc" in 0) rc=1 ;; 1) rc=0 ;; esac
    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$rundir" "$rc" "$vendor" "$src"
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
  # a retired lane's id has no agent to read a note (SPL-9520)
  [ -z "${quiet_to:-}" ] || [ "$1" != "$quiet_to" ] || return 0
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

# pp_start LINE -> the start time in a pidfile line: the gate writes
# "<pid> <pgid> <start> <tree>", the pgid blank when ps gave none, so the
# start is the last field before the tree (the first " /"). SPL-8458: read
# as "<pid> <start>", the pgid was taken for the start time and every running
# gate for a gone one (c-676's gate rebased under it). rc 1 when none.
pp_start() {
  local f
  read -r -a f <<<"${1%% /*}"
  [ "${#f[@]}" -ge 2 ] && echo "${f[-1]}"
}

# busy_why RUNDIR ID [locked] -> why a rebase must wait this tick; rc 1 =
# free. locked: the tick holds the lane's index.lock itself (SPL-9520), so
# that one is not a git run of the lane's. Any read that fails is a reason.
busy_why() {
  local d="$1" id="$2" gd pid start cur lk line st
  gd="$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null)" || { echo "no git dir"; return 0; }
  # the busy marker of a gate or a review-ready self-check (SPL-8458)
  tree_busy_why "$d" && return 0
  while read -r line; do
    pid="${line%% *}"; start="$(pp_start "$line")" || start=""
    [[ "$pid" =~ ^[0-9]+$ ]] && [ -r "/proc/$pid/stat" ] || continue
    cur="$(cat "/proc/$pid/stat" 2>/dev/null || true)"; cur="${cur##*) }"; cur="$(awk '{ print $20 }' <<<"$cur")"
    if [ -z "$start" ] || [ "$start" = "$cur" ]; then echo "its check runs (pre-push pid $pid)"; return 0; fi
  done <<<"$(pp_pid "$d")"
  # spl-push-master.func.sh: its worker holds <state>/lock for its whole life.
  for lk in "$R/$id/lifetime/push-master/lock" "$gd/spl-push-master/lock"; do
    if [ -e "$lk" ] && ! flock -n "$lk" true 2>/dev/null; then echo "its land push runs"; return 0; fi
  done
  for lk in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG index.lock; do
    [ "$lk.${3:-}" != index.lock.locked ] || continue
    [ ! -e "$gd/$lk" ] || { echo "$lk in progress"; return 0; }
  done
  git -C "$d" symbolic-ref -q HEAD >/dev/null || { echo "detached HEAD"; return 0; }
  st="$(git -C "$d" status --porcelain --untracked-files=all 2>/dev/null)" || { echo "its git status could not be read"; return 0; }
  [ -z "$st" ] || { echo "uncommitted changes"; return 0; }
  return 1
}

# gate_slot_why ID RUNDIR -> "its gate slot is held (...)" when a live
# holder of a box gate slot (csi-spl-iac lib/bash/funcs/gate-slot.func.sh:
# slot-<i>.who and orc-features.lock.who, "<pid> <start> <user> <agent>
# <since> <label>") names ID or RUNDIR; rc 1 when none.
gate_slot_why() {
  local id="$1" d="$2" f pid st _u ag _s lab cur
  for f in "${LANE_REBASE_GATE_SLOT_DIR:-${SPL_GATE_SLOT_DIR:-/var/tmp/csi-spl-gate-slots}}"/*.who; do
    [ -r "$f" ] || continue
    read -r pid st _u ag _s lab <"$f" 2>/dev/null || continue
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || continue
    cur="$(cat "/proc/$pid/stat" 2>/dev/null)" || continue
    cur="$(awk '{ print $20 }' <<<"${cur##*) }")"
    [ "$cur" = "$st" ] || continue
    if [ "$ag" = "$id" ] || [[ " $lab " == *" $id "* || " $lab " == *" $d "* ]]; then
      echo "its gate slot is held (${f##*/}, pid $pid)"; return 0
    fi
  done
  return 1
}

# tool_procs DIR SELF -> "<pid> <what>" per process, other than SELF and its
# children, with its cwd in DIR that is a tool run: git, go, pnpm, npm, npx,
# make or cargo; node started by a shell; a ./run action; a shell started
# by something that is no shell, sudo, su, tmux or login (a tool call of the
# agent: claude, agy, grok and the others run each command in one). The
# agent itself and its long-lived servers are not. Self-contained: run as
# each user, who reads only its own processes' cwd.
tool_procs() {
  local d="$1" self="$2" p q s c pc a
  find /proc -mindepth 2 -maxdepth 2 -name cwd -printf '%h\t%l\n' 2>/dev/null |
    awk -F'\t' -v d="$d" '$2 == d || index($2, d "/") == 1 { print $1 }' |
  while IFS= read -r p; do
    p="${p#/proc/}"; q="$p"
    while [[ "$q" =~ ^[0-9]+$ ]] && [ "$q" -gt 1 ]; do
      [ "$q" != "$self" ] || continue 2
      s="$(cat "/proc/$q/stat" 2>/dev/null)" || break
      read -r _ q _ <<<"${s##*) }"
    done
    c="$(cat "/proc/$p/comm" 2>/dev/null)" || continue
    s="$(cat "/proc/$p/stat" 2>/dev/null)" || continue
    read -r _ q _ <<<"${s##*) }"
    pc="$(cat "/proc/$q/comm" 2>/dev/null || echo '?')"
    a=" $(tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null) "
    case "$c" in
      git|go|pnpm|npm|npx|make|cargo) echo "$p $c"; continue ;;
      node) case "$pc" in bash|sh|dash|zsh) echo "$p node"; continue ;; esac ;;
      bash|sh|dash|zsh)
        case "$pc" in bash|sh|dash|zsh|sudo|su|login|sshd|cron|systemd|init|tmux*) ;; *) echo "$p a tool call of $pc"; continue ;; esac ;;
    esac
    [[ "$a" != *" ./run "* && "$a" != *"/run -a "* ]] || echo "$p ./run"
  done
}

# tools_why RUNDIR -> "a tool runs in it (...)" when tool_procs finds one,
# read as the tick's user, the folder's owner and the box's agent user; one
# of them unreadable is a reason too (fail closed); rc 1 when none.
tools_why() {
  local d="$1" o u out
  out="$(tool_procs "$d" "$$")"
  [ -z "$out" ] || { echo "a tool runs in it ($(head -1 <<<"$out"))"; return 0; }
  o="$(stat -c %U "$d")" || { echo "its folder's owner is unknown"; return 0; }
  for u in $(printf '%s\n' "$o" "${SPOOL_AGENT_USER:-}" | awk -v me="$me" 'NF && $0 != me && !s[$0]++'); do
    # shellcheck disable=SC2016 # that user's shell expands them
    if ! out="$(as_user "$u" bash -c "$(declare -f tool_procs)"'; tool_procs "$@" && echo ok' _ "$d" "$$" 2>&1)" ||
       [ "$(tail -1 <<<"$out")" != ok ]; then
      echo "its processes could not be read as $u: $(head -1 <<<"$out")"; return 0
    fi
    [ "$out" = ok ] || { echo "a tool runs in it ($(head -1 <<<"$out"), as $u)"; return 0; }
  done
  return 1
}

# transcript_mtime RUNDIR -> the newest mtime (epoch) of the claude
# transcripts of the folder (<home>/.claude/projects/<the path, each
# character not a letter or digit as '-'>/*.jsonl) under the home of the
# tick's user, the folder's owner and the box's agent user (or
# LANE_REBASE_TRANSCRIPT_HOMES, read as the tick's user; tests); rc 1 none.
transcript_mtime() {
  local d="$1" slug u h best
  slug="${d//[^A-Za-z0-9]/-}"
  best="$(if [ -n "${LANE_REBASE_TRANSCRIPT_HOMES+x}" ]; then
      for h in $LANE_REBASE_TRANSCRIPT_HOMES; do
        find "$h/.claude/projects/$slug" -maxdepth 1 -name '*.jsonl' -printf '%T@\n' 2>/dev/null
      done
    else
      for u in $(printf '%s\n' "$me" "$(stat -c %U "$d" 2>/dev/null)" "${SPOOL_AGENT_USER:-}" | awk 'NF && !s[$0]++'); do
        h="$(getent passwd "$u" | cut -d: -f6)"; [ -n "$h" ] || continue
        as_user "$u" find "$h/.claude/projects/$slug" -maxdepth 1 -name '*.jsonl' -printf '%T@\n' 2>/dev/null
      done
    fi | cut -d. -f1 | grep -E '^[0-9]+$' | sort -n | tail -1)"
  [ -n "$best" ] && echo "$best"
}

# pane_still_s ID -> how many seconds the text of ID's registry pane has
# not changed (a digest per tick, state <ID>/lifetime/rebase-pane); 0 when
# it changed since the last tick; rc 1 when the pane is not alive or its
# text cannot be read. LANE_REBASE_CAPTURE: the reader (tests).
pane_still_s() {
  local id="$1" pane txt sum f="$R/$1/lifetime/rebase-pane" old="" since=""
  pane="$(awk -F'\t' -v id="$id" 'NF >= 5 && $1 == id { p = $3 } END { print p }' "$R/registry.tsv")"
  [ -n "$pane" ] && grep -qxF -- "$pane" <<<"$(panes_now)" || return 1
  if [ -n "${LANE_REBASE_CAPTURE:-}" ]; then txt="$("$LANE_REBASE_CAPTURE" "$pane" 2>/dev/null)" || return 1
  else spool_tmux_argv; txt="$("${SPOOL_TM[@]}" capture-pane -p -t "$pane" 2>/dev/null)" || return 1; fi
  sum="$(printf '%s' "$txt" | md5sum | cut -c1-32)"
  [ ! -r "$f" ] || read -r old since <"$f" || true
  if [ "$old" = "$sum" ] && [[ "$since" =~ ^[0-9]+$ ]]; then echo $((now - since)); return 0; fi
  [ "$dry" = 1 ] || { mkdir -p "${f%/*}" && echo "$sum $now" >"$f"; } || return 1
  echo 0
}

# idle_why ID RUNDIR VENDOR -> why the agent is not idle: its last tool call
# under idle_s seconds ago, read from its transcript (claude), else from its
# pane's text; neither readable is a reason (fail closed); rc 1 when idle.
idle_why() {
  local id="$1" d="$2" t="" age src
  [ "$3" != claude ] || t="$(transcript_mtime "$d")" || t=""
  if [ -n "$t" ]; then age=$((now - t)); src="its transcript"
  elif age="$(pane_still_s "$id")"; then src="its pane"
  else echo "its idle state is unreadable (no transcript, no pane text)"; return 0; fi
  [ "$age" -ge "$idle_s" ] && return 1
  echo "it is not idle ($src changed ${age}s ago, under ${idle_s}s)"; return 0
}

# live_unsafe RUNDIR ID VENDOR [locked] -> the first check that forbids a
# write in a live agent's folder (SPL-9520), rc 0; rc 1 when every check
# holds: busy_why (nothing uncommitted, staged or untracked outside the
# gitignore; no git operation in progress; no gate, self-check or push
# worker), a gate slot, a tool process, the agent idle.
live_unsafe() {
  local d="$1" id="$2" why
  why="$(busy_why "$d" "$id" "${4:-}")" && { echo "$why"; return 0; }
  why="$(gate_slot_why "$id" "$d")" && { echo "$why"; return 0; }
  why="$(tools_why "$d")" && { echo "$why"; return 0; }
  why="$(idle_why "$id" "$d" "$3")" && { echo "$why"; return 0; }
  return 1
}

PERMS='^sudo: |permission denied|operation not permitted|insufficient permission|read-only file system'
# `reset --keep` refused over a local change, before it wrote anything
KEPT='not uptodate\. Cannot merge|would be overwritten by|would be removed by|would be lost'

# in_way RUNDIR NEW -> the first path where moving the folder to NEW would
# overwrite or remove a file git does not track (an ignored one: the folder
# is clean): one NEW adds that is there, or holds such a file, or a parent of
# it that is a file or a symlink git does not track (SPL-8296 R7 r5 W2, r6
# W2). Names NUL-ended (git quotes a non-ASCII one, R7 r6 W1), pathspecs
# :(literal) (a name that starts with ':', R7 r7 N1). rc 1 when none.
in_way() {
  local d="$1" p q
  while IFS= read -r -d '' p; do
    [ -n "$p" ] || continue
    q="$p"
    while :; do
      if [ "$q" = "$p" ] || [ -L "$d/$q" ] || { [ -e "$d/$q" ] && [ ! -d "$d/$q" ]; }; then
        [ -z "$(git -C "$d" ls-files -o -- ":(literal)$q" 2>/dev/null)" ] || { printf '%s\n' "$q"; return 0; }
      fi
      [[ "$q" == */* ]] || break
      q="${q%/*}"
    done
  done < <(comm -z -23 <(git -C "$d" ls-tree -r -z --name-only "$2" 2>/dev/null | sort -z) \
                      <(git -C "$d" ls-files -z 2>/dev/null | sort -zu))
  return 1
}

# unwritable RUNDIR NEW -> the first directory the move to NEW changes that
# the owner may not write (the nearest one there for each changed path), so
# a move never fails part way on it; rc 1 when none.
unwritable() {
  local d="$1" p q
  local -A dirs=()
  while IFS= read -r -d '' p; do
    q="$(dirname -- "$p")"
    while [ "$q" != . ] && [ ! -d "$d/$q" ]; do q="$(dirname -- "$q")"; done
    dirs["$d/$q"]=1
  done < <(git -C "$d" diff --no-renames --name-only -z HEAD "$2" 2>/dev/null)
  [ "${#dirs[@]}" -gt 0 ] || return 1
  # shellcheck disable=SC2016 # the owner's shell expands them
  as_owner "$d" bash -c 'for x; do [ -w "$x" ] || { printf "%s\n" "$x"; exit 0; }; done; exit 1' _ "${!dirs[@]}"
}

# moved_from RUNDIR NONCE -> the commit HEAD moved from in the move whose
# reflog action is NONCE; rc 1 when HEAD's reflog has no such entry.
moved_from() {
  local l
  l="$(grep -F -- "$(printf '\t')$2: " "$(git -C "$1" rev-parse --path-format=absolute --git-path logs/HEAD)" 2>/dev/null | tail -1)" || return 1
  [ -n "$l" ] && echo "${l%% *}"
}

# move_lane ID RUNDIR OLD REF NEW BEHIND: the folder from OLD to NEW by `git
# reset --keep`, only when it is fully clean, nothing ignored is in the way
# and the owner may write it; rc 0 moved, 2 skipped, 4 PERM, 5 PERM of the
# last read of its agent (alive() rc 2: not a failed replay, never remembered).
move_lane() {
  local id="$1" d="$2" old="$3" ref="$4" new="$5" x why err from nonce="lane-rebase-tick-$$-$now-$1"
  local k=(as_owner "$d" env LC_ALL=C GIT_REFLOG_ACTION="$nonce" git -C "$d" -c core.logAllRefUpdates=always -c core.hooksPath=/dev/null)
  if x="$(in_way "$d" "$new")"; then echo "SKIP $id an ignored file is in the way at $x (not moved, nothing written)"; return 2; fi
  if x="$(unwritable "$d" "$new")"; then
    echo "PERM $id move to the rebased commit as $(stat -c %U "$d"): $x is not writable (not moved, nothing written)"; return 4
  fi
  # the last checks, right before the move: its agent still gone (the
  # registry, the panes and the processes read again, R7 r8 W3); `reset --keep` drops a change
  # that is only staged, and replaces a symlink where the new commit has a
  # directory; nothing may be uncommitted
  x=0; why="$(alive "$id" "$d")" || x=$?
  [ "$x" != 0 ] || { echo "SKIP $id its agent is alive again (not moved, nothing written)"; return 2; }
  [ "$x" != 2 ] || { echo "PERM $id $why (its agent may be alive: not moved, nothing written)"; return 5; }
  if why="$(tree_busy_why "$d")"; then echo "SKIP $id $why, started while the tick ran (not moved, nothing written)"; return 2; fi
  if [ -n "$(git -C "$d" status --porcelain --untracked-files=all 2>/dev/null)" ] || ! git -C "$d" diff --cached --quiet HEAD -- 2>/dev/null; then
    echo "SKIP $id its folder changed while the tick ran (not moved, nothing written)"; return 2
  fi
  [ "$(git -C "$d" symbolic-ref -q HEAD)" = "$ref" ] || { echo "SKIP $id its HEAD left the branch while the tick ran (not moved, nothing written)"; return 2; }
  if ! err="$("${k[@]}" reset -q --keep "$new" 2>&1)"; then
    # git checks every path before it writes one: a refusal wrote nothing
    if [ "$(git -C "$d" rev-parse HEAD)" = "$old" ] && grep -qiE "$KEPT" <<<"$err"; then
      echo "SKIP $id its folder changed while the tick ran (git refused the move, nothing written)"; return 2
    fi
    if [ "$(git -C "$d" rev-parse HEAD)" = "$old" ] && [ -z "$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
      if grep -qiE "$PERMS" <<<"$err"; then echo "PERM $id move as $(stat -c %U "$d"): $(grep -iE -m1 "$PERMS" <<<"$err") (not moved, nothing written)"; return 4; fi
      echo "SKIP $id git refused the move: $(head -1 <<<"$err") (nothing written)"; return 2
    fi
    echo "SKIP $id the move failed part way and nothing was reset: HEAD $(git -C "$d" rev-parse --short=10 HEAD) (was ${old:0:10}), TREE DIFFERS from before: $(head -1 <<<"$err")"
    send_note "$id" "REBASE-STOPPED: the box's move of your folder to the rebased ${new:0:10} failed part way ($(head -1 <<<"$err")). Nothing was reset: your branch was at ${old:0:10}. Check git status before you go on (SPL-8296)." || true
    return 2
  fi
  from="$(moved_from "$d" "$nonce")" || from=""
  if [ "$from" = "$old" ]; then echo "REBASED $id ${old:0:10}..${new:0:10} behind=$6"; return 0; fi
  if [ -n "$from" ] && err="$("${k[@]}" reset -q --keep "$from" 2>&1)"; then
    # a commit made between the check and the move: back on the branch (R7 r7 W4)
    echo "SKIP $id a commit made while the tick ran is kept (moved back to ${from:0:10}, not rebased)"; return 2
  fi
  echo "SKIP $id HEAD moved while the tick ran and could not be checked: HEAD ${new:0:10} (was ${old:0:10}${from:+, moved from ${from:0:10}})"
  send_note "$id" "REBASE-STOPPED: the box moved your branch to the rebased ${new:0:10} (from ${old:0:10}), but it could not prove no commit of yours was made meanwhile${from:+ (HEAD moved from ${from:0:10})}. Check 'git reflog' and keep any commit of yours (SPL-8296)." || true
  return 2
}

# tw_entries COMMONDIR BASE [GITDIR]: the worktree entries of the
# repository at COMMONDIR, each alone: the one whose gitdir is GITDIR, else
# every one under BASE/lane-rebase.<pid>.* whose tick (that pid) is gone.
# Never a repository-wide `worktree prune`: run as a lane's owner it drops
# every worktree that user cannot see, another user's live one too (R7 r8
# W4). Self-contained: run as the lane's owner.
tw_entries() {
  local e g p
  for e in "$1"/worktrees/*/gitdir; do
    [ -r "$e" ] || continue
    g="$(cat "$e")"
    if [ -n "${3:-}" ]; then [ "$g" = "$3" ] || continue
    else
      case "$g" in "$2"/lane-rebase.*.*/wt/.git) ;; *) continue ;; esac
      p="${g#"$2"/lane-rebase.}"; p="${p%%.*}"
      [[ "$p" =~ ^[0-9]+$ ]] && ! grep -qa lane-rebase-tick "/proc/$p/cmdline" 2>/dev/null || continue
    fi
    rm -rf "${e%/gitdir}"
  done
}

# as_owner_entries RUNDIR [GITDIR]: tw_entries for RUNDIR's repository, as
# its owner.
as_owner_entries() {
  local cd
  cd="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  # shellcheck disable=SC2016 # the owner's shell expands them
  as_owner "$1" bash -c "$(declare -f tw_entries)"'; tw_entries "$@"' _ "$cd" "$tmpbase" ${2:+"$2"} 2>/dev/null || true
}

# The throwaway worktree being replayed and its lane: drop_tw removes it
# whatever happens, on TERM too (the trap below, R7 r8 W5).
tw=""; tw_lane=""
drop_tw() {
  [ -n "$tw" ] || return 0
  local t="$tw" d="$tw_lane"
  tw=""
  as_owner "$d" git -C "$d" worktree remove -f -f "$t/wt" >/dev/null 2>&1 || true
  as_owner "$d" rm -rf "$t" 2>/dev/null || true
  as_owner_entries "$d" "$t/wt/.git"
}

# sweep_tw LANES: what a tick that is gone left (R7 r8 W5): its throwaway
# folders and their entries in each lane's repository.
sweep_tw() {
  local f p id rundir cd seen=" "
  for f in "$tmpbase"/lane-rebase.*.*; do
    [ -d "$f" ] || continue
    p="${f#"$tmpbase"/lane-rebase.}"; p="${p%%.*}"
    [[ "$p" =~ ^[0-9]+$ ]] && ! grep -qa lane-rebase-tick "/proc/$p/cmdline" 2>/dev/null || continue
    as_owner "$f" rm -rf "$f" 2>/dev/null || echo "WARN could not remove $f (as $(stat -c %U "$f"))" >&2
  done
  while IFS=$'\t' read -r id rundir; do
    [ -n "$id" ] || continue
    cd="$(git -C "$rundir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    [[ -n "$cd" && "$seen" != *" $cd "* ]] || continue
    seen+="$cd "
    as_owner_entries "$rundir"
  done <<<"$1"
}

# conflict_note ID OLD STEP BEHIND: one REBASE-CONFLICT note per HEAD.
conflict_note() {
  local stamp="$R/$1/lifetime/rebase-conflict"
  [ "$(cat "$stamp" 2>/dev/null)" != "$2" ] || return 0
  send_note "$1" "REBASE-CONFLICT: the box's $3 ($4 behind origin/$br) hit a conflict, in a throwaway worktree; your branch and folder are unchanged at ${2:0:10}. Stop, do not resolve it: post BLOCKED BY rebase conflict with origin/$br IN <your topic>, BECAUSE <files> and send the same line to the orchestrator (owner msg 4fd9909e, SPL-8237)." &&
    mkdir -p "$R/$1/lifetime" && echo "$2" >"$stamp"
}

# remember ID KEY RC STEP LINE: a replay that failed, not run again for KEY
# (its HEAD, trunk and upstream; R7 r8 N1: each is a full tree).
remember() {
  mkdir -p "$R/$1/lifetime" && printf '%s\n%s\n%s\n%s\n' "$2" "$3" "$4" "$5" >"$R/$1/lifetime/rebase-failed" || true
}

# recalled ID KEY OLD BEHIND: a failed replay remembered for KEY, its line
# printed again; rc its rc, 1 when none. A live lane's BLOCKED line went out
# with the first one (live_conflict, once per HEAD and files).
recalled() {
  local f="$R/$1/lifetime/rebase-failed" rc
  [ "$(sed -n 1p "$f" 2>/dev/null)" = "$2" ] && rc="$(sed -n 2p "$f")" && [[ "$rc" =~ ^[234]$ ]] || return 1
  echo "$(sed -n 4p "$f") (remembered: this HEAD failed on this trunk before, not replayed)"
  [ "$rc" != 3 ] || [ "$lmode" = live ] || conflict_note "$1" "$3" "$(sed -n 3p "$f")" "$4" || true
  return "$rc"
}

# replay_failed ID RUNDIR STEP ERR KEY OLD BEHIND: the line of a replay
# that failed at STEP; rc 2 skipped, 3 conflict, 4 PERM.
replay_failed() {
  local id="$1" step="$3" err="$4" line
  if grep -qiE "$PERMS" <<<"$err"; then
    line="PERM $id $step as $(stat -c %U "$2"): $(grep -iE -m1 "$PERMS" <<<"$err") (the lane's folder untouched)"
    echo "$line"; remember "$id" "$5" 4 "$step" "$line"; return 4
  fi
  if [[ "$step" != "rebase onto"* ]] || [ "$err" = "its upstream is gone" ]; then
    echo "SKIP $id $step: $(head -1 <<<"$err") (the lane's folder untouched)"; return 2
  fi
  line="CONFLICT $id $step aborted in a throwaway worktree, HEAD ${6:0:10} untouched"
  echo "$line"; remember "$id" "$5" 3 "$step" "$line"
  [ "$lmode" = live ] || conflict_note "$id" "$6" "$step" "$7" || true
  return 3
}

# replay ID RUNDIR OLD REF UP-AHEAD KEY: the lane's commits replayed in a
# throwaway worktree (its upstream, then the trunk) as the worktree's owner,
# under the committer of its HEAD; the lane's folder is never written here.
# Sets r_new (the replayed commit), else r_step, r_err and r_files (the
# conflicted paths, comma-separated). rc 0 replayed, 1 failed at r_step, 4
# PERM (its line printed and remembered).
replay() {
  local id="$1" d="$2" old="$3" ref="$4" up="$5" key="$6" cn ce u line
  r_new=""; r_step=""; r_err=""; r_files=""
  cn="$(git -C "$d" log -1 --format=%cn)"; ce="$(git -C "$d" log -1 --format=%ce)"
  if ! tw="$(as_owner "$d" mktemp -d "$tmpbase/lane-rebase.$$.XXXXXXXXXX" 2>&1)"; then
    line="PERM $id throwaway worktree as $(stat -c %U "$d"): $(head -1 <<<"$tw") (nothing written)"; tw=""
    echo "$line"; remember "$id" "$key" 4 "throwaway worktree" "$line"; return 4
  fi
  tw_lane="$d"
  local g=(as_owner "$d" env LC_ALL=C GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 git -C "$tw/wt" -c core.hooksPath=/dev/null -c user.name="$cn" -c user.email="$ce")
  if ! r_err="$(as_owner "$d" env LC_ALL=C git -C "$d" -c core.hooksPath=/dev/null worktree add -q --detach "$tw/wt" "$old" 2>&1)"; then
    r_step="throwaway worktree"
  elif [ "$up" -gt 0 ]; then
    # the upstream as `pull --rebase` replays it, without its fetch (done above)
    if ! u="$(git -C "$d" rev-parse --symbolic-full-name "${ref#refs/heads/}@{u}" 2>/dev/null)"; then
      r_err="its upstream is gone"; r_step="rebase onto its upstream"
    else
      r_err="$("${g[@]}" rebase -q --no-autostash --fork-point "$u" 2>&1 >/dev/null)" || r_step="rebase onto its upstream"
    fi
  fi
  [ -n "$r_step" ] || r_err="$("${g[@]}" rebase -q --no-autostash "origin/$br" 2>&1 >/dev/null)" || r_step="rebase onto origin/$br"
  if [[ "$r_step" == "rebase onto"* ]]; then
    r_files="$("${g[@]}" diff --name-only --diff-filter=U 2>/dev/null | sort -u | paste -sd, -)"
    "${g[@]}" rebase --abort >/dev/null 2>&1 || true
  fi
  # read as the owner: the throwaway folder is the owner's, mode 0700 (R7 r8 W1)
  if [ -z "$r_step" ] && { ! r_new="$("${g[@]}" rev-parse --verify -q HEAD 2>&1)" || [ -z "$r_new" ]; }; then
    r_err="${r_new:-no commit}"; r_step="read of the rebased commit"; r_new=""
  fi
  # the throwaway worktree goes, whatever happened in it
  drop_tw
  [ -z "$r_step" ]
}

# rebase_lane ID RUNDIR BEHIND UP-AHEAD: a lane whose agent is gone, replayed
# (replay) and moved by move_lane. rc 0 rebased, 2 skipped, 3 conflict, 4
# refused by a permission (PERM).
rebase_lane() {
  local id="$1" d="$2" why old ref key rc=0 line
  if why="$(busy_why "$d" "$id")"; then echo "SKIP $id $why"; return 2; fi
  if [ "$dry" = 1 ]; then echo "WOULD-REBASE $id behind=$3 upstream_ahead=$4"; return 0; fi
  old="$(git -C "$d" rev-parse HEAD)"; ref="$(git -C "$d" symbolic-ref -q HEAD)"
  key="$old $(git -C "$d" rev-parse -q --verify "origin/$br") $(git -C "$d" rev-parse -q --verify "${ref#refs/heads/}@{u}" 2>/dev/null || true)"
  recalled "$id" "$key" "$old" "$3" || { rc=$?; [ "$rc" = 1 ] || return "$rc"; rc=0; }
  replay "$id" "$d" "$old" "$ref" "$4" "$key" || {
    rc=$?; [ "$rc" = 4 ] && return 4
    replay_failed "$id" "$d" "$r_step" "$r_err" "$key" "$old" "$3"; return
  }
  line="$(move_lane "$id" "$d" "$old" "$ref" "$r_new" "$3")" || rc=$?
  echo "$line"
  case "$rc" in
    5) rc=4 ;;
    4) remember "$id" "$key" 4 move "$line" ;;
    2) [[ "$line" != "SKIP $id an ignored file is in the way"* ]] || remember "$id" "$key" 2 move "$line" ;;
  esac
  return "$rc"
}

# holder_id -> `<id>@<box>` of the dispatch lease holder now
# (LANE_REBASE_HOLDER, else do_spl_dispatch_lease LEASE_CMD=show), read once
# per tick; `orchestrator` when it cannot be read.
holder=""
holder_id() {
  if [ -z "$holder" ]; then
    holder="${LANE_REBASE_HOLDER:-$(cd "$_here/../../../../.." && SPOOL_ROOT="$R" LEASE_CMD=show timeout 60 ./run -a do_spl_dispatch_lease 2>/dev/null | awk 'NF { l = $1 } END { print l }')}"
    [[ "$holder" =~ ^[a-z]-[0-9]{3}(@[A-Za-z0-9._-]+)?$ ]] || holder=orchestrator
  fi
  echo "$holder"
}

# live_conflict ID RUNDIR OLD FILES STEP: a live lane's replay conflicted
# (aborted in the throwaway worktree): its HEAD must still be OLD, and its
# agent and the dispatch holder get one line each, once per HEAD and files
# (state <ID>/lifetime/rebase-blocked): BLOCKED BY rebase conflict with
# <sha> IN <lane>, BECAUSE <files> (owner msg 4fd9909e). <sha>: the newest
# commit of the target that changes one of the files.
live_conflict() {
  local id="$1" d="$2" old="$3" files="$4" stamp="$R/$1/lifetime/rebase-blocked" to sha line ok=1 h
  [ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" = "$old" ] ||
    echo "WARN $id HEAD is no longer ${old:0:10} after the aborted replay (the tick never wrote its folder: its agent moved it)" >&2
  [ "$(cat "$stamp" 2>/dev/null)" != "$old $files" ] || return 0
  to="origin/$br"
  [[ "$5" != *upstream* ]] || to="$(git -C "$d" rev-parse --abbrev-ref '@{u}' 2>/dev/null || echo "origin/$br")"
  sha="$(git -C "$d" log -1 --format=%h "HEAD..$to" -- ${files:+$(tr ',' ' ' <<<"$files")} 2>/dev/null)"
  line="BLOCKED BY rebase conflict with ${sha:-$to} IN $id ($(git -C "$d" symbolic-ref -q --short HEAD)), BECAUSE ${files:-the replay stopped (no conflicted path read)}"
  echo "$id $line"
  h="$(holder_id)"
  send_note "$id" "$line" || ok=0
  [ "$h" = "$id" ] || send_note "$h" "$line" || ok=0
  [ "$ok" = 0 ] || { mkdir -p "${stamp%/*}" && echo "$old $files" >"$stamp"; }
}

# The lane's index.lock and the index the tick writes under it (live_move):
# drop_lock removes both whatever happens, on TERM too (the trap below).
held_lk=""; held_ti=""; held_d=""
held_commit=0
drop_lock() {
  [ -z "$held_ti" ] || as_owner "$held_d" rm -f "$held_ti" "$held_ti.lock" 2>/dev/null || true
  if [ -n "$held_lk" ] && [ "$held_commit" = 1 ]; then
    # the new index is in index.lock already, the branch moved: finish it
    as_owner "$held_d" mv -f "$held_lk" "${held_lk%.lock}" 2>/dev/null || as_owner "$held_d" rm -f "$held_lk" 2>/dev/null || true
  elif [ -n "$held_lk" ]; then as_owner "$held_d" rm -f "$held_lk" 2>/dev/null || true; fi
  held_lk=""; held_ti=""; held_commit=0
  return 0
}

# lm_say LINE: live_move's line, printed and kept in lm_line (it runs in the
# tick's own shell, never in $(...), so its lock goes with the EXIT trap).
lm_line=""
lm_say() { lm_line="$1"; echo "$1"; }

# live_move ID RUNDIR OLD REF NEW BEHIND VENDOR: a live agent's folder moved
# from OLD to the replayed NEW (SPL-9520), only under the lock its own git
# takes for every index write, <git dir>/index.lock, taken by O_EXCL like
# git's: while the tick holds it the agent's git add, commit, checkout,
# reset, rebase or merge refuses ("index.lock: File exists") and writes
# nothing. Every check of live_unsafe is read again under it. The files move
# by git's own two-tree `read-tree -m -u OLD NEW` (what git checkout runs:
# every path is checked before one is written; a file the agent changed or
# an untracked one in the way refuses it) on a copy of the index, the branch
# by `update-ref <ref> NEW OLD` (refused when the branch moved meanwhile:
# the files go back by the reverse read-tree), and the new index is put in
# place as git puts its own, renamed over index.lock, then over index. Never
# a reset, stash, checkout or push; nothing but the lane's own branch. rc 0
# moved, 2 skipped, 4 PERM.
live_move() {
  local id="$1" d="$2" old="$3" ref="$4" new="$5" x why err gd lk ti back
  if x="$(in_way "$d" "$new")"; then lm_say "SKIP $id an ignored file is in the way at $x (not moved, nothing written)"; return 2; fi
  if x="$(unwritable "$d" "$new")"; then
    lm_say "PERM $id move to the rebased commit as $(stat -c %U "$d"): $x is not writable (not moved, nothing written)"; return 4
  fi
  # no commit of the branch is lost: each one is in NEW by its patch id
  if ! x="$(git -C "$d" cherry "$new" "$old" 2>/dev/null)" || grep -q '^+' <<<"$x"; then
    lm_say "SKIP $id the replay does not hold every commit of the branch (git cherry): not moved, nothing written"; return 2
  fi
  gd="$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null)" || { lm_say "SKIP $id no git dir (not moved)"; return 2; }
  lk="$gd/index.lock"; ti="$gd/lane-rebase-index.$$"; held_d="$d"
  # shellcheck disable=SC2016 # the owner's shell expands it
  if ! as_owner "$d" bash -c 'set -o noclobber; : >"$1"' _ "$lk" 2>/dev/null; then
    lm_say "SKIP $id its index.lock is held: its git runs (not moved, nothing written)"; return 2
  fi
  held_lk="$lk"
  if why="$(live_unsafe "$d" "$id" "$7" locked)"; then
    drop_lock; lm_say "SKIP $id $why, read again under its index.lock (not moved, nothing written)"; return 2
  fi
  if [ "$(git -C "$d" rev-parse HEAD)" != "$old" ] || [ "$(git -C "$d" symbolic-ref -q HEAD)" != "$ref" ]; then
    drop_lock; lm_say "SKIP $id its HEAD moved while the tick ran (not moved, nothing written)"; return 2
  fi
  if ! err="$(as_owner "$d" cp "$gd/index" "$ti" 2>&1)"; then
    drop_lock; lm_say "PERM $id copy of its index as $(stat -c %U "$d"): $(head -1 <<<"$err") (not moved, nothing written)"; return 4
  fi
  held_ti="$ti"
  local k=(as_owner "$d" env LC_ALL=C GIT_INDEX_FILE="$ti" git -C "$d" -c core.hooksPath=/dev/null)
  if ! err="$("${k[@]}" read-tree -m -u "$old" "$new" 2>&1)"; then
    drop_lock
    if grep -qiE "$KEPT|untracked working tree file|not uptodate" <<<"$err"; then
      lm_say "SKIP $id its folder changed while the tick ran (git refused the move: $(head -1 <<<"$err"); nothing written)"; return 2
    fi
    lm_say "SKIP $id the move failed: $(head -1 <<<"$err"); its branch and index are at ${old:0:10}, check its files"
    send_note "$id" "REBASE-STOPPED: the box's move of your folder to the rebased ${new:0:10} failed ($(head -1 <<<"$err")). Your branch and index are unchanged at ${old:0:10}; run git status before you go on (SPL-9520)." || true
    return 2
  fi
  if ! err="$(as_owner "$d" env LC_ALL=C git -C "$d" update-ref -m "lane-rebase-tick: rebased onto origin/$br (SPL-9520)" "$ref" "$new" "$old" 2>&1)"; then
    # its branch moved (a ref write takes no index.lock): the files go back
    if back="$("${k[@]}" read-tree -m -u "$new" "$old" 2>&1)"; then x="its files are back at ${old:0:10}"
    else
      x="its files could NOT be put back ($(head -1 <<<"$back"))"
      send_note "$id" "REBASE-STOPPED: your branch moved while the box rebased your folder; the box could not put the files of ${old:0:10} back ($(head -1 <<<"$back")). Run git status and keep any change of yours (SPL-9520)." || true
    fi
    drop_lock; lm_say "SKIP $id its branch moved while the tick ran ($(head -1 <<<"$err")); $x (not moved)"; return 2
  fi
  if ! err="$(as_owner "$d" mv -f "$ti" "$lk" 2>&1)"; then
    drop_lock
    lm_say "SKIP $id moved to ${new:0:10} but its index could not be written ($(head -1 <<<"$err")): its index is ${old:0:10}'s"
    send_note "$id" "REBASE-STOPPED: the box moved your branch to the rebased ${new:0:10} (from ${old:0:10}) and its files, but could not write the index. Run 'git reset -q' (it keeps every file) and check git status (SPL-9520)." || true
    return 2
  fi
  held_ti=""; held_commit=1
  if ! err="$(as_owner "$d" mv -f "$lk" "$gd/index" 2>&1)"; then
    held_commit=0; drop_lock
    lm_say "SKIP $id moved to ${new:0:10} but its index could not be put in place ($(head -1 <<<"$err")): its index is ${old:0:10}'s"
    send_note "$id" "REBASE-STOPPED: the box moved your branch to the rebased ${new:0:10} (from ${old:0:10}) and its files, but could not put the index in place. Run 'git reset -q' (it keeps every file) and check git status (SPL-9520)." || true
    return 2
  fi
  held_lk=""; held_commit=0
  lm_say "REBASED $id ${old:0:10}..${new:0:10} behind=$6 (its agent is alive; moved under its index.lock)"
}

# live_rebase ID RUNDIR BEHIND UP-AHEAD VENDOR: a lane whose agent is alive
# (SPL-9520; before it the tick wrote none, SPL-8296): replayed and moved
# only when live_unsafe finds nothing, before the replay and again under the
# lock (live_move). A conflict: aborted in the throwaway worktree, one
# BLOCKED line (live_conflict). rc as rebase_lane.
live_rebase() {
  local id="$1" d="$2" why old ref key rc=0
  if why="$(live_unsafe "$d" "$id" "$5")"; then echo "SKIP $id its agent is alive and its folder may not be written now: $why"; return 2; fi
  if [ "$dry" = 1 ]; then echo "WOULD-REBASE $id behind=$3 upstream_ahead=$4 (its agent is alive)"; return 0; fi
  old="$(git -C "$d" rev-parse HEAD)"; ref="$(git -C "$d" symbolic-ref -q HEAD)"
  key="$old $(git -C "$d" rev-parse -q --verify "origin/$br") $(git -C "$d" rev-parse -q --verify "${ref#refs/heads/}@{u}" 2>/dev/null || true)"
  recalled "$id" "$key" "$old" "$3" || { rc=$?; [ "$rc" = 1 ] || return "$rc"; rc=0; }
  replay "$id" "$d" "$old" "$ref" "$4" "$key" || {
    rc=$?; [ "$rc" = 4 ] && return 4
    rc=0; replay_failed "$id" "$d" "$r_step" "$r_err" "$key" "$old" "$3" || rc=$?
    [ "$rc" != 3 ] || live_conflict "$id" "$d" "$old" "$r_files" "$r_step"
    return "$rc"
  }
  live_move "$id" "$d" "$old" "$ref" "$r_new" "$3" "$5" || rc=$?
  case "$rc" in
    4) remember "$id" "$key" 4 move "$lm_line" ;;
    2) [[ "$lm_line" != "SKIP $id an ignored file is in the way"* ]] || remember "$id" "$key" 2 move "$lm_line" ;;
  esac
  return "$rc"
}

# live_ids LANES -> the live lanes of the fleet (lane map) and of this box
# (the lanes whose agent is alive), one `<id>@<box> <issue key or ->` line
# each (SPL-8450: the box and the key, never the bare id).
live_ids() {
  local m id k t
  if [ -n "${LANE_REBASE_LIVE_IDS+x}" ]; then
    for t in $LANE_REBASE_LIVE_IDS; do
      k="${t#*:}"; [ "$k" != "$t" ] || k=-; id="${t%%:*}"
      [[ "$id" == *@* ]] || id="$(spool_decorate "$id")"
      echo "$id $k"
    done | sort -u
    return 0
  fi
  m="$(LANE_CHECK_TIMEOUT=60 timeout 90 bash "$_here/lane-map.sh" list --json 2>/dev/null |
       jq -r '.lanes[]? | select(.state == "live") |
              "\(.agent_id)\(if (.agent_box // "") == "" then "" else "@" + .agent_box end) \(.issue_key // "-")"' 2>/dev/null || true)"
  while read -r id; do
    [ -n "$id" ] || continue
    k="$(grep -m1 -oE '^[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*$' "$R/$id/lifetime/issue" 2>/dev/null || true)"
    m+=$'\n'"$(spool_decorate "$id") ${k:--}"
  done < <(awk -F'\t' '$3 == 1 { print $1 }' <<<"$1")
  printf '%s\n' "$m" | awk 'NF == 2' | sort -u
}

# branch_key DIR SHA -> the issue key in the scope of the branch's newest
# commit subject that has one (`fix(orc, SPL-12): ...`), or nothing.
branch_key() {
  git -C "$1" log --format=%s "origin/$br..$2" 2>/dev/null |
    sed -nE 's/^[a-z]+\(([^)]*)\)!?:.*/\1/p' | grep -m1 -oE '[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*' || true
}

# owner_of ID KEY -> `<id>@<box>` of the live lane that owns a branch: the one
# holding KEY, and of several (a shared key, Issue-Role: shared) the one of
# ID; else the one live lane of ID, with no key known when KEY is given (a
# lane map row of an older spawn, `unknown`); rc 1 for none. rc 2 and why on
# stdout when it cannot say and must not guess (SPL-8450 R7 W1, N1): KEY held
# by several lanes, none (or more than one) of them of ID; KEY held by none
# while ID's one live lane holds another key.
owner_of() {
  local o="" h="" n
  [ -z "$2" ] || h="$(awk -v k="$2" '$2 == k { print $1 }' <<<"$live" | sort -u)"
  n="$(grep -c . <<<"$h" || true)"
  if [ "$n" = 1 ]; then o="$h"
  elif [ "$n" -gt 1 ]; then
    o="$(awk -v i="$1" '{ x = $1; sub(/@.*/, "", x) } x == i' <<<"$h")"
    [ "$(grep -c . <<<"$o" || true)" = 1 ] && { echo "$o"; return 0; }
    echo "its key $2 is held by $(paste -sd, - <<<"$h"), not one of them $1 (no guess)"; return 2
  fi
  if [ -z "$o" ]; then
    o="$(awk -v i="$1" -v k="$2" '{ x = $1; sub(/@.*/, "", x) }
           x == i && (k == "" || $2 == "-" || $2 == "unknown") { print $1 }' <<<"$live" | sort -u)"
    [ "$(grep -c . <<<"$o" || true)" = 1 ] || o=""
  fi
  [ -n "$o" ] && { echo "$o"; return 0; }
  [ -n "$2" ] || return 1
  o="$(awk -v i="$1" '{ x = $1; sub(/@.*/, "", x) } x == i { print $1 " on " $2 }' <<<"$live")"
  [ "$(grep -c . <<<"$o" || true)" = 1 ] || return 1
  echo "its key $2 is held by no live lane; $1 is $o (a reused id or a second issue: no guess)"; return 2
}

# key_ended KEY: rc 0 when the hub says KEY is diss or done (one read per key
# per tick, lane-issue.inc.sh li_hub_status; the cache is this shell's, as
# overlap runs in it, never in a subshell per lane: SPL-8450 R7 W2); an
# unread status is not ended. The library is sourced in the read's subshell
# only, so it sets nothing of the tick's.
declare -A key_st=()
key_ended() {
  if [ -z "${key_st[$1]+x}" ]; then
    # shellcheck source=../lib/lane-issue.inc.sh
    key_st[$1]="$(. "$_here/../lib/lane-issue.inc.sh" || exit 0; li_hub_status "$1" 2>/dev/null || true)"
  fi
  case "${key_st[$1]}" in diss|done) return 0 ;; esac
  return 1
}

# overlap ID RUNDIR: ol = the OVERLAP lines for the other lanes' review/wip
# branches changed since this lane's last tick (state:
# <ID>/lifetime/overlap.seen), ol_skip = an OWNER? line per conflicting
# branch whose owner owner_of cannot name (the tick's log, not the note).
# Run in the tick's shell (never `$(overlap)`): key_ended's cache is per tick.
overlap() {
  local id="$1" d="$2" seen="$R/$1/lifetime/overlap.seen" mine slug ref sha ct name own key files cur="" k mt why
  ol=""; ol_skip=""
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
    key="$(branch_key "$d" "$sha")"
    why=""; own="$(owner_of "${BASH_REMATCH[1]}" "$key")" || { [ "$?" = 2 ] || continue; why="$own"; own=""; }
    # a branch of the lane's own issue (a takeover of another id's branch)
    [ "$own" != "$(spool_decorate "$id")" ] || continue
    # rc 0 merges clean, 1 conflicts (its conflicted paths after the tree id)
    mt="$(as_owner "$d" git -C "$d" merge-tree --write-tree --name-only HEAD "$sha" 2>/dev/null)" && continue
    [ "$?" = 1 ] || continue
    files="$(awk 'NR > 1 && !NF { exit } NR > 1' <<<"$mt" | sort -u | comm -12 - <(printf '%s\n' "$mine") | paste -sd, -)"
    [ -n "$files" ] || continue
    [ -z "$key" ] || ! key_ended "$key" || continue
    if [ -n "$why" ]; then ol_skip+="OWNER? $name $files: $why"$'\n'; continue; fi
    ol+="OVERLAP $name $own $files"$'\n'
  done < <(git -C "$d" for-each-ref --format='%(refname) %(objectname) %(committerdate:unix)' \
             refs/remotes/origin/review refs/remotes/origin/wip 2>/dev/null)
  [ "$dry" = 1 ] || { mkdir -p "${seen%/*}" && printf '%s' "$cur" >"$seen"; }
}

lt="$(mktemp)"
trap 'drop_tw; drop_lock; rm -f "$lt"' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
lanes="$(live_lanes)"
[ "$dry" = 1 ] || { fetch_repos "$(cut -f1,2 <<<"$lanes")"; sweep_tw "$(cut -f1,2 <<<"$lanes")"; }
live="$(live_ids "$lanes")"
n=0; reb=0; lreb=0; skp=0; cfl=0; prm=0; ovl=0; bs=""; rep=""
while IFS=$'\t' read -r id rundir alive vendor src; do
  [ -n "$id" ] || continue
  m="$(behind "$rundir")" || continue
  read -r a b up <<<"$m"
  [ "$a" -gt 0 ] || continue
  n=$((n + 1)); bs+="$b"$'\n'
  quiet_to=""; [ "$src" = reg ] || quiet_to="$id"
  lmode=gone; [ "$alive" != 1 ] || lmode=live
  if [ "$b" -gt 0 ] || [ "$up" -gt 0 ]; then
    rc=0
    # the steps run in this shell (their lock and throwaway worktree go with
    # the EXIT trap); their lines through a file, for the report below
    if [ "$src" = retired-old ]; then
      echo "SKIP $id retired more than $rdays days ago (workdirs.tsv; LANE_REBASE_RETIRED_DAYS): not rebased" >"$lt"; rc=2
    elif [ "$alive" = 1 ]; then live_rebase "$id" "$rundir" "$b" "$up" "$vendor" >"$lt" || rc=$?
    elif [ "$alive" = 2 ]; then
      echo "PERM $id $(alive "$id" "$rundir" || true) (its agent may be alive: not rebased, nothing written)" >"$lt"; rc=4
    else rebase_lane "$id" "$rundir" "$b" "$up" >"$lt" || rc=$?
    fi
    cat "$lt"
    case "$rc" in
      0) reb=$((reb + 1)); [ "$lmode" != live ] || [ "$dry" = 1 ] || lreb=$((lreb + 1)) ;;
      2) skp=$((skp + 1)) ;; 4) prm=$((prm + 1)) ;; *) cfl=$((cfl + 1)) ;;
    esac
    # step 7 (SPL-9520): one line per branch still behind the trunk
    if [ "$b" -gt 0 ] && { [ "$rc" != 0 ] || [ "$dry" = 1 ]; }; then
      why="$(grep -m1 -E "^(SKIP|PERM|CONFLICT|WOULD-REBASE) $id " "$lt" | sed "s/^[A-Z-]* $id //")"
      case "$rc.$src.$lmode" in
        0.*) k="dry-run" ;; 3.*) k=conflict ;; 4.*) k=perm ;; *".retired-old."*) k=retired ;;
        *.live) k=unsafe ;; *) k=gone ;;
      esac
      [ "$src" != retired ] || k="$k, retired"
      rep+="BEHIND $id $(git -C "$rundir" symbolic-ref -q --short HEAD || echo '(detached)') behind=$b why=$k: $why"$'\n'
    fi
  fi
  [ "$alive" = 1 ] || continue
  overlap "$id" "$rundir" || true
  [ -z "$ol_skip" ] || printf '%s' "$ol_skip" | sed "s/^/$id /"
  [ -n "$ol" ] || continue
  ol="${ol%$'\n'}"
  printf '%s\n' "$ol" | sed "s/^/$id /"
  ovl=$((ovl + $(grep -c . <<<"$ol")))
  send_note "$id" "Other lanes' in-flight branches change files your branch changes (SPL-8237); compare scopes and talk to that lane before you go on:"$'\n'"$ol" || true
done <<<"$lanes"
printf '%s' "$rep"
printf '%s' "$bs" | sort -n | awk -v n="$n" -v r="$reb" -v s="$skp" -v c="$cfl" -v o="$ovl" -v p="$prm" -v l="$lreb" '
  NF { b[++i] = $1 }
  END { med = n ? (n % 2 ? b[(n + 1) / 2] : int((b[n / 2] + b[n / 2 + 1]) / 2)) : 0
        printf "lanes=%d rebased=%d skipped=%d conflicts=%d overlaps=%d median_behind=%d max_behind=%d perms=%d live_rebased=%d\n", n, r, s, c, o, med, n ? b[n] : 0, p, l }'
