#!/bin/bash
#------------------------------------------------------------------------------
# @description Land a lane's commits on master WITHOUT holding one tool call for
# @description the whole pre-push hook (SPL-1578). Three lanes were killed by the
# @description watchdog's 15-min cap on a single call, each time the foreground
# @description `git push`: the hook ran for minutes, master moved meanwhile, the
# @description push was refused, rebase, hook again. PUSH_CMD=start (default)
# @description checks the tree, detaches one worker (setsid, its own log) and
# @description returns at once; PUSH_CMD=status prints the verdict, for short polls.
# @description The worker loops: FETCH (git-fetch-fresh.sh, --force on a retry)
# @description -> `git -c user.name -c user.email rebase origin/<branch>` (origin/master
# @description when <branch> is not on origin yet: the push creates it, SPL-4317; a review/* <branch>
# @description already on origin is never rebased onto, that re-picked every new master commit onto
# @description the review ref, SPL-8526: the rebase goes onto origin/master, so the head holds master as
# @description the pre-push hook asks, SPL-9517; a review tip HEAD no longer holds is pushed over with
# @description --force-with-lease=<ref>:<tip> only on the lane's OWN branch and only when HEAD holds every
# @description commit of that tip by patch, owner msg 1e08fba6; else REFUSED) -> the
# @description identity check (%ae and %ce, --no-mailmap) -> the R7 review-line
# @description check (a round row `<type>(rNN-NN-...`, or bNN-NN / pNN-NN for a bug / perf round, needs a `review: ... PASS
# @description <40-hex sha> ... | log: <id>[@<box>]:<path>` body line (a commit carries the box-free form, SPL-5634) whose sha
# @description resolves after fetching `review/rNN-NN`, and that do_spl_review_line_check's
# @description syntax path (REVIEW_LINE_SYNTAX=1) passes, so `ran:` names a test, SPL-4066;
# @description rounds-rulebook.md 2.7.4; skipped only when <branch> is review/*, where the R7
# @description review happens, so no line can exist yet: master and any other branch keep it,
# @description c-090 msg c51c7243, SPL-4570) -> `git push <remote>
# @description <sha>:<branch>`, the sha it logged, never HEAD (a lane rotation switched
# @description c-462's tree mid-push: HEAD was origin's head, read PUSHED; SPL-2574);
# @description a push refused because the branch moved is retried
# @description up to PUSH_RETRIES times; a retry of a master push keeps the earlier gate PASS (no new gate, at most
# @description PUSH_CARRY_MAX times) when the rebase is clean, the range's patch-id is unchanged and no commit new on
# @description master touches a path of the range, else gates again and the status file says why (`carried=` / `no-carry:`, SPL-9020). It ends by writing ONE status file:
# @description `PUSHED <sha>` only when <sha> is on <remote>/<branch> after a fresh
# @description fetch (+ `landed_rc=` of `git-fetch-fresh.sh --landed`), else GAVE-UP;
# @description a HEAD that moved during the push is logged whatever the verdict;
# @description `REFUSED <reason>` (+ the tail of the push/hook output),
# @description `GAVE-UP <reason>` (a git that died with no refusal in its output names its exit code and whether the hook passed, SPL-5114)
# @description or `NOTHING-TO-PUSH <sha>`: 0 commits ahead of
# @description origin/<branch> after the rebase, so nothing landed (SPL-2312).
# @description Each PUSHED also appends `<iso time> <base>..<sha>` to the
# @description append-only <state>/pushes.log (<base> = the sha that push's
# @description range was rebased onto; spec 157 Rule 2, read by do_spl_accepted_close).
# @description A PUSHED to master by a lane (AGENT_ID) whose range closes the lane's issue (<SPOOL_ROOT>/<id>/lifetime/issue;
# @description a fix|feat|perf|refactor subject with the key in its scope, or Closes: <key>; issue-close-landed.py --keys)
# @description then writes that lane's phase landed on the fleet lane map (do_spl_lane_phase, rdb 0400, spec 206 F4,
# @description SPL-8319): its change is on master and it only waits for its ACCEPTED, so the box pick no longer counts
# @description it; the state stays live. A push that closes nothing (the first piece of a lane) writes nothing. The
# @description lane's next push, any branch, writes build first: it works again (a send-back, a CI red), so it counts
# @description again. The worker releases its lock before the landed write. Never fails the push.
# @description A lane's AGENT_ID must push from that lane's own worktree (spawn's
# @description <main>-wt/<AGENT_ID>, or a linked worktree on branch <AGENT_ID>-*):
# @description any other tree, the main checkout included, is a FATAL at start
# @description (m-181 pushed the main checkout, origin's own head, and read LANDED).
# @description A lane whose brief (<SPOOL_ROOT>/<AGENT_ID>/lifetime/brief.md) allows one review branch
# @description only (the panel seat form "to the branch `review/<x>` only") and that pushes with PUSH_BRANCH
# @description unset or master is a FATAL at start too, naming PUSH_BRANCH=review/<x>: nothing pushed, no
# @description status file (m-551 b86bcc246, m-642 56d672462..685cef6c8 landed a seat's head on master,
# @description SPL-6157). A planner's or a row lane's brief names a review/ branch too and still lands on master.
# @description An origin url or pushurl with embedded credentials (`https://<user>[:<token>]@...`) is a FATAL at start
# @description too, naming the repo and the `git -C <repo> remote set-url` fix, the userinfo masked; it never rewrites the URL (SPL-3766). It never forces, never sets SPL_PREPUSH_OVERRIDE
# @description (it unsets it, and AGENT_ID: the hook sees a hand push's env) and never edits a file; a rebase conflict is aborted.
# @description Its push is MARKED (SPL-2211: a one-push token while the worker holds the lock):
# @description the pre-push hook refuses a lane's unmarked hand push to master before the gate.
# @description The why: csi-spl-doc/doc/md/lane-integration-rules.md section 3.3.
# @description The land slot (SPL-7602, do_spl_land_slot) is OFF by default since 2026-12-14 (owner, SPL-7958:
# @description git is the lock): a push to master never waits for a turn and never reads refs/land-slot/*; a push
# @description refused by a moved master is fetched, rebased and pushed again. LAND_SLOT=1 turns it back on: it
# @description waits before each try while another lane holds it, claims it after LAND_SLOT_AFTER (2) refusals
# @description and releases it at its verdict. spec 016 land-slot-2026-12-10.md.
# @description The land lock (SPL-8236): with cnf env.prepush.land_concurrency 1 on <remote>/master (LAND_CONCURRENCY
# @description wins), a push to master claims the same slot at its first try, before its fetch, rebase and gate,
# @description waits until its place in its box's line is free (FIFO per box, cnf env.prepush.land_concurrency_by_box
# @description lands of one box at a time, 1 for a box not listed; boxes side by side, SPL-8302) and keeps it to its verdict;
# @description a place that ended at its cap before the push landed is replaced by a new one at the back (SPL-10176).
# @description Before each push it runs the deploy-gate itself, with the hook's env (SPL-7697): the gate-slot wait
# @description happens with no connection open (GitHub closed an idle one at ~311 s, git died 141 after a green
# @description gate) and the hook finds the tree passed; a red gate, or a HEAD that is no longer the sha after
# @description the gate, is REFUSED before the push; the gate's output goes to the log; wip/* skips it.
# @description The land train (spec 206 F3 row R11, SPL-8286): with LAND_TRAIN 1 (env, else cnf
# @description env.land_train.enqueue on <remote>/master, else 0) a push to master whose HEAD has a GO (a
# @description `GO <HEAD sha>` message in the lane's inbox or archive, or PUSH_GO) never pushes itself: start
# @description enqueues HEAD on the land queue (do_spl_land_queue, its checks (a)..(d)) and writes
# @description `QUEUED <sha>`; no worker, no rebase, no gate (the train does all three). A HEAD with no GO
# @description but the same patch (git patch-id --verbatim) as an unlanded GO'd sha (the seed rebased it onto a
# @description moved master) enqueues that GO'd sha. Any other HEAD while a GO'd sha of the lane has not landed
# @description (a new commit, a rebase next to a line master changed, a dedent) is REFUSED: it needs a delta GO
# @description (SPL-8354). A refused enqueue is REFUSED, never a push. status then reads the queue: queued -> exit 3
# @description with its place in line;
# @description released with its own refs/land-queue/<seq>-done `why: landed-<top12>`, that top on
# @description <remote>/master -> `PUSHED <top>`; any other release -> REFUSED (the train sent it back). No GO
# @description for HEAD or its patch and none open, another branch, or LAND_TRAIN 0: today's push. csi-spl-doc/doc/md/runbook-orchestrator.md section 3.2.
# @description status exit: 0 PUSHED, 1 REFUSED / GAVE-UP / DIED, 3 RUNNING or QUEUED, 4 none, 5 NOTHING-TO-PUSH.
# @param PUSH_CMD (optional) - start (default) or status
# @param PUSH_WORKTREE (optional) - the lane's checkout; default the current dir; held to the AGENT_ID worktree rule too
# @param PUSH_STATE_DIR (optional) - default <SPOOL_ROOT>/<AGENT_ID>/lifetime/push-master when that lifetime dir exists, else <git-dir>/spl-push-master
# @param AGENT_ID (optional) - the lane id: picks the default state dir; a lane id must push from its own worktree; its lifetime brief.md may allow a review branch only
# @param PUSH_REMOTE (optional) - default origin
# @param PUSH_BRANCH (optional) - default master; a review/* branch skips the R7 review-line check, and when it is already on origin it is never rebased onto (SPL-8526): the head is rebased onto origin/master (SPL-9517) and pushed on top of it, or, when it no longer holds its tip, with --force-with-lease=<ref>:<tip> on the lane's own branch only (owner msg 1e08fba6), else REFUSED (a new review/ name); unset or master is refused when the AGENT_ID's brief says "to the branch `review/<x>` only"
# @param PUSH_RETRIES (optional) - pushes refused because the branch moved, retried; default 4
# @param PUSH_CARRY_MAX (optional) - after a refusal by a moved master, at most this many tries per run push the rebased sha on the earlier gate PASS (same patch, master's new commits share no path with the range, SPL-9020); default 3
# @param PUSH_GIT_NAME, PUSH_GIT_EMAIL (optional) - the identity for the rebase and the check; default HEAD's author
# @param PUSH_PHASE_CMD (optional) - the phase writer, run as `<cmd> <agent> landed|build`; default ./run -a do_spl_lane_phase of this orc (LANE_PHASE_OFF=1 writes nothing)
# @param LAND_CONCURRENCY (optional) - 1 = the land lock, 0 = off; default cnf env.prepush.land_concurrency of <remote>/master, else 0
# @param LAND_TRAIN (optional) - 1 = a GO'd push to master enqueues for the land train, 0 = it pushes itself; default cnf env.land_train.enqueue of <remote>/master, else 0
# @param PUSH_GO (optional) - the GO message id (a uuid) for HEAD; default the newest `GO <HEAD sha>` in <SPOOL_ROOT>/<AGENT_ID>/{inbox,archive}
# @example AGENT_ID=c-050 ./run -a do_spl_push_master
# @example AGENT_ID=c-050 PUSH_CMD=status ./run -a do_spl_push_master
#------------------------------------------------------------------------------

do_spl_push_master() {
  # spec 165 3.3 (SPL-4344): a watcher seat is read-only, read from the chain
  declare -F spl_watcher_refuse >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_watcher_refuse do_spl_push_master || return 1
  local cmd="${PUSH_CMD:-start}" wt state
  wt="$(git -C "${PUSH_WORKTREE:-$PWD}" rev-parse --show-toplevel 2>/dev/null)" ||
    { echo "FATAL PUSH: ${PUSH_WORKTREE:-$PWD} is not a git checkout"; return 1; }
  state="$(_spl_push_master_state_dir "$wt")" || return 1
  case "$cmd" in
    start) _spl_push_master_start "$wt" "$state" ;;
    status) local rc=0; _spl_push_master_status "$state" "$wt" || rc=$?; _spl_push_master_cb_send; return "$rc" ;;
    *) echo "FATAL PUSH: PUSH_CMD must be start or status, got '$cmd'"; return 1 ;;
  esac
}

# _spl_push_master_cb_send - the lane's status call sends the circuit breaker's
# kept failure summary: the detached worker cannot prove the lane (SPL-9253).
_spl_push_master_cb_send() {
  [[ -n "${AGENT_ID:-}" ]] || return 0
  # shellcheck source=/dev/null
  declare -F spl_cb_send_kept >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-circuit-breaker.func.sh" 2>/dev/null || return 0
  spl_cb_send_kept "$AGENT_ID"
}

# _spl_push_master_state_dir <worktree> - prints (and creates) the state dir.
_spl_push_master_state_dir() {
  local wt="$1" d="${PUSH_STATE_DIR:-}" life
  if [[ -z "$d" ]]; then
    life="${SPOOL_ROOT:-/var/spool-hub}/${AGENT_ID:-}/lifetime"
    if [[ "${AGENT_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ && -d "$life" ]]; then
      d="$life/push-master"
    else
      d="$(git -C "$wt" rev-parse --absolute-git-dir)/spl-push-master"
    fi
  fi
  mkdir -p "$d" || { echo "FATAL PUSH: cannot create the state dir $d" >&2; return 1; }
  echo "$d"
}

# _spl_push_master_start <worktree> <state> - refuses fast, else detaches the
# worker and returns at once.
_spl_push_master_start() {
  local wt="$1" state="$2" self name email
  _spl_push_master_own_tree "$wt" || return 1
  _spl_push_master_brief_only || return 1
  _spl_push_master_url_creds "$wt" || return 1
  [[ "${PUSH_RETRIES:-4}" =~ ^[1-9][0-9]?$ ]] || { echo "FATAL PUSH: PUSH_RETRIES must be 1..99"; return 1; }
  if ! flock -n "$state/lock" true 2>/dev/null; then
    echo "PUSH: a push is already running for $wt"; _spl_push_master_status "$state"; return 3
  fi
  if ! git -C "$wt" diff --quiet || ! git -C "$wt" diff --cached --quiet; then
    echo "FATAL PUSH: uncommitted tracked changes in $wt: commit them (explicit pathspecs) or set them aside first"; return 1
  fi
  git -C "$wt" symbolic-ref -q HEAD >/dev/null || { echo "FATAL PUSH: detached HEAD in $wt"; return 1; }
  if _spl_push_master_train_on "$wt"; then
    local trc=0
    _spl_push_master_train_start "$wt" "$state" || trc=$?
    (( trc == 9 )) || return "$trc"
  fi
  name="${PUSH_GIT_NAME:-$(git -C "$wt" log -1 --no-mailmap --format=%an)}"
  email="${PUSH_GIT_EMAIL:-$(git -C "$wt" log -1 --no-mailmap --format=%ae)}"
  self="$(readlink -f "${BASH_SOURCE[0]}")"
  printf 'RUNNING\nsince=%s\n' "$(date -u +%FT%TZ)" >"$state/status.tmp" && mv -f "$state/status.tmp" "$state/status"
  : >"$state/log"
  # The worker closes every inherited fd above 2: a lock fd of the caller held
  # open by a detached child blocks the caller's next run (and tmux servers).
  # No redirect on that loop: bash saves fd 2 to a high fd for a `2>/dev/null`,
  # the loop closed that copy and fd 2 stayed on /dev/null, so no stderr line
  # ever reached the log (SPL-4437). Closing a closed fd prints nothing.
  PUSH_WT="$wt" PUSH_STATE="$state" PUSH_NAME="$name" PUSH_EMAIL="$email" PUSH_PHASE_AGENT="${AGENT_ID:-}" PUSH_LANE="$(_spl_push_master_slot_lib && _spl_land_slot_me)" \
    PUSH_FETCH="${PUSH_FETCH_SCRIPT:-$(dirname "$self")/../features/spawn-agents/scripts/git-fetch-fresh.sh}" \
    setsid -f bash -c '
      for fd in /proc/$$/fd/*; do fd="${fd##*/}"; [[ "$fd" -gt 2 ]] && eval "exec $fd>&-"; done
      source "$1" && _spl_push_master_worker' _ "$self" </dev/null >>"$state/log" 2>&1
  echo "PUSH: started for $(git -C "$wt" rev-parse --short HEAD) in $wt"
  echo "PUSH: poll with PUSH_CMD=status (state $state)"
}

# _spl_push_master_brief_only - 0 unless PUSH_BRANCH is unset or master and the
# lane's brief, <SPOOL_ROOT>/<AGENT_ID>/lifetime/brief.md (the one the spawn
# keeps and a rotation restarts from), allows one review branch only: the panel
# seat form "to the branch `review/<x>` only". Then a FATAL naming that branch.
# Only that form counts: a planner ("never master before the GO") and a row lane
# ("never master ... You LAND only after the R7 PASS") name a review/ branch too
# and land on master after the GO. No AGENT_ID, lifetime dir or brief: 0.
_spl_push_master_brief_only() {
  local brief only
  [[ "${PUSH_BRANCH:-master}" == master && "${AGENT_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || return 0
  brief="${SPOOL_ROOT:-/var/spool-hub}/$AGENT_ID/lifetime/brief.md"
  [[ -f "$brief" ]] || return 0
  only="$(grep -m1 -oE 'to the branch `review/[^`]+` only' "$brief")" || return 0
  only="${only#to the branch \`}"; only="${only%\` only}"
  echo "FATAL PUSH: $AGENT_ID's brief allows $only only: PUSH_BRANCH=$only ./run -a do_spl_push_master"
  return 1
}

# _spl_push_master_url_creds <worktree> - 0 unless the push remote's url or
# pushurl carries userinfo (`scheme://<user>[:<token>]@host`): FATAL naming the
# repo, the URL with its userinfo masked, and the set-url fix. It never prints
# the userinfo and never rewrites the URL. On 2026-10-26 a box's origin became
# `https://x-access-token:@github.com/...` (empty token): it no longer matched
# the box's `pushInsteadOf https://github.com/`, so every lane's push went
# over https with no password and failed. An ssh URL with a bare user
# (`git@host:...`, `ssh://git@host/...`) is not a credential and passes.
_spl_push_master_url_creds() {
  local wt="$1" remote="${PUSH_REMOTE:-origin}" key u scheme rest auth ui bad=0 flag
  for key in url pushurl; do
    while IFS= read -r u; do
      [[ "$u" =~ ^([A-Za-z][A-Za-z0-9+.-]*)://(.*)$ ]] || continue
      scheme="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[2]}"
      auth="${rest%%/*}"
      [[ "$auth" == *@* ]] || continue
      ui="${auth%@*}"
      [[ "$scheme" =~ ^(ssh|git\+ssh|ssh\+git)$ && "$ui" != *:* ]] && continue
      flag=""; [[ "$key" == pushurl ]] && flag="--push "
      echo "FATAL PUSH: $wt: $remote URL carries embedded credentials (remote.$remote.$key = $scheme://***@${rest#*"$ui"@}); a push over it fails or leaks the token. Fix it, then push again:"
      echo "  git -C $wt remote set-url $flag$remote $scheme://${rest#*"$ui"@}"
      bad=1
    done < <(git -C "$wt" config --get-all "remote.$remote.$key" 2>/dev/null)
  done
  return "$bad"
}

# _spl_push_master_status <state> [worktree] - prints the status file; the exit
# code is the verdict (0 PUSHED, 1 REFUSED/GAVE-UP/DIED, 3 RUNNING or QUEUED,
# 4 none, 5 NOTHING-TO-PUSH: 0 commits ahead, nothing landed). A QUEUED status
# reads the land queue through <worktree> (_spl_push_master_train_status).
_spl_push_master_status() {
  local state="$1" first
  [[ -f "$state/status" ]] || { echo "NONE: no push started (state $state)"; return 4; }
  first="$(sed -n 1p "$state/status")"
  if [[ "$first" == QUEUED* ]]; then
    [[ -n "${2:-}" ]] && { _spl_push_master_train_status "$state" "$2"; return $?; }
    cat "$state/status"; return 3
  fi
  if [[ "$first" == RUNNING ]] && flock -n "$state/lock" true 2>/dev/null; then
    # The worker holds the lock for its whole life; a just-started one may not
    # have taken it yet, so look once more before calling it dead.
    sleep 2
    first="$(sed -n 1p "$state/status")"
    if [[ "$first" == RUNNING ]] && flock -n "$state/lock" true 2>/dev/null; then
      echo "DIED: the push worker is gone without a verdict; its log tail:"
      tail -n 20 "$state/log" 2>/dev/null; return 1
    fi
  fi
  cat "$state/status"
  case "$first" in
    PUSHED*) return 0 ;;
    NOTHING-TO-PUSH*) return 5 ;;
    RUNNING) echo "log: $(tail -n 1 "$state/log" 2>/dev/null)"; return 3 ;;
    *) return 1 ;;
  esac
}

# _spl_push_master_own_tree <toplevel> - 0 unless AGENT_ID names a lane and
# <toplevel> is not that lane's own worktree: a linked worktree named after
# the id (spawn-core makes <main>-wt/<id>) or on a branch <id>-* (spawn's
# branch). m-181 pushed from the main checkout, already on origin/master: the
# push was origin's own head and read LANDED, its 3 commits on no ref (SPL-2312).
_spl_push_master_own_tree() {
  local wt="$1" id="${AGENT_ID:-}" want br
  [[ "$id" =~ ^([acgmq]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)$ ]] || return 0
  [[ "$(_spl_push_master_lane_tree "$wt")" == "$id" ]] && return 0
  br="$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)"
  [[ "$br" == "$id"-* && "$(git -C "$wt" rev-parse --absolute-git-dir)" != \
     "$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)" ]] && return 0
  want="$(_spl_push_master_lane_wt "$wt" "$id")"
  echo "FATAL PUSH: AGENT_ID=$id pushes only from its own worktree $want, not from $wt. Fix: cd $want/csi-spl-orc and start the push there"
  return 1
}

# _spl_push_master_lane_wt <tree> <id> - prints the lane's worktree: the
# `git worktree list` entry named <id>, else the one on a branch <id>-*, else
# where spawn-core would make it, <main checkout>-wt/<id>.
_spl_push_master_lane_wt() {
  local line p="" hit="" cd
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) p="${line#worktree }"; [[ "${p##*/}" == "$2" ]] && { echo "$p"; return 0; } ;;
      "branch refs/heads/$2-"*) [[ -n "$hit" ]] || hit="$p" ;;
    esac
  done < <(git -C "$1" worktree list --porcelain 2>/dev/null)
  [[ -n "$hit" ]] && { echo "$hit"; return 0; }
  cd="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  echo "$(dirname "$cd")-wt/$2"
}

# _spl_push_master_follow - re-points PUSH_STATE (and the worker's `out`) at
# where the state dir is NOW. A lane that closes while its push runs has its
# whole spool dir moved to <SPOOL_ROOT>/.retired/<id>.<ts>/ (agent-id-retire):
# the old path was gone, so the verdict was never written and the status read
# RUNNING for good (m-595, SPL-2264). The worker holds fd 8 on the dir; its
# /proc link names the dir's current path.
_spl_push_master_follow() {
  local now
  [[ "$PUSH_STATE" -ef "/proc/$BASHPID/fd/8" ]] && return 0
  now="$(readlink "/proc/$BASHPID/fd/8" 2>/dev/null)" && [[ -d "$now" ]] || return 0
  echo "$(date -u +%TZ) the state dir moved: $PUSH_STATE -> $now"
  PUSH_STATE="$now"
  [[ -n "${out:-}" ]] && out="$now/push.out"
  return 0
}

# _spl_push_master_end <verdict lines> [detail file] - writes the ONE status
# file, in the state dir where it is now (_spl_push_master_follow).
_spl_push_master_end() {
  _spl_push_master_follow
  _spl_push_master_slot_release "$1"
  [[ -z "${2:-}" || -e "$2" ]] || set -- "$1" "$PUSH_STATE/${2##*/}"
  {
    echo "$1"
    [[ -n "${PUSH_CARRY_NOTE:-}" ]] && printf '%s\n' "$PUSH_CARRY_NOTE"
    echo "finished=$(date -u +%FT%TZ)"
    if [[ -n "${2:-}" && -s "$2" ]]; then echo "--- tail ---"; tail -n 30 "$2"; fi
  } >"$PUSH_STATE/status.tmp" && mv -f "$PUSH_STATE/status.tmp" "$PUSH_STATE/status"
  echo "$(date -u +%TZ) END $(head -n 1 <<<"$1")"
}

# _spl_push_master_record <base> <sha> - appends `<iso time> <base>..<sha>`
# to <state>/pushes.log, append-only, once per landed push: <base> is the sha
# the range was rebased onto, read before the gate (SPL-9319), so the range is
# exactly what this push put on trunk. The status file keeps only the last push, and a lane
# pushes every commit at once: an unreviewed commit of push 1 hid behind a
# reviewed push 2 (spec 157 Rule 2 check 3, Z1). do_spl_accepted_close reads
# every range of the lane's lifetime.
_spl_push_master_record() {
  echo "$(date -u +%FT%TZ) $1..$2" >>"$PUSH_STATE/pushes.log" ||
    echo "$(date -u +%TZ) WARN could not append $1..$2 to $PUSH_STATE/pushes.log"
}

# _spl_push_master_moved <push output file> - 0 when the push was refused only
# because the branch moved (retry), 1 otherwise (_spl_push_master_failed says why).
# Git's own [rejected] lines, and the pre-push hook's own non-fast-forward
# refusal: when the moved remote sha is not in this clone git hands the ref
# to the hook, the hook fetches it, refuses ("would drop N commit(s)") and git
# prints no [rejected] (SPL-9399). Only that cause, and only when it is the
# last pre-push line (a test's text in a red gate is followed by the gate's
# own refusal); the hook's delete and cannot-be-resolved refusals, and every
# other refusal, stay REFUSED.
_spl_push_master_moved() {
  grep -qE '\[rejected\].*\((fetch first|non-fast-forward)\)|\[remote rejected\].*(cannot lock ref|incorrect old value|failed to update ref|but expected)' "$1" && return 0
  local last re='^pre-push: REFUSED -- (non-fast-forward push to [^ ]+ \(would drop [0-9]+ commit|behind origin/master: [^ ]+ \([0-9a-f]+\) is [0-9]+ commit)'
  last="$(grep -E '^pre-push: ' "$1" | tail -n 1)"
  [[ "$last" =~ $re ]]
}

# _spl_push_master_last_line <ERE> <push output file> - prints the number of the
# last line matching <ERE>, 0 for none.
_spl_push_master_last_line() {
  awk -v re="$1" '$0 ~ re { n = NR } END { print n + 0 }' "$2"
}

# _spl_push_master_failed <sha> <git rc> <push output file> - prints the verdict
# of a push that failed and not because the branch moved. REFUSED only when the
# output shows a refusal: every other failure read as one, though `git push`
# had died after a green hook (c-723, c-727, SPL-5114). A failing test's text
# reaches the output and can hold either verdict of the gate (full run or
# cached tree), so the last one wins; only git's own status line is a
# [rejected], and it outranks both.
_spl_push_master_failed() {
  local passed refused hook="the hook's verdict is not in the output"
  passed="$(_spl_push_master_last_line 'pre-push: (all parts PASSED|PASS -- this exact tree)' "$3")"
  refused="$(_spl_push_master_last_line '^pre-push: REFUSED' "$3")"
  (( passed > 0 )) && hook="the hook passed"
  if grep -qE '^ ! \[(remote )?rejected\]' "$3" || (( refused > passed )); then
    echo "REFUSED push of $1 (the hook or a rule said no)"; return 0
  fi
  echo "GAVE-UP push of $1: git exited $2 with no hook or rule refusal in its output; $hook"
}

# _spl_push_master_unreviewed <range> [remote] - prints `<short sha> review line:
# <reason>`, one line per round row in <range> (subject
# `test|refactor|ci|fix|feat|perf(<r|b|p>NN-NN-...`: a refactor, bug or perf
# round) whose R7 review line is void.
_spl_push_master_unreviewed() {
  local h why
  for h in $(git rev-list --reverse "$1"); do
    [[ "$(git log -1 --format=%s "$h")" =~ ^(test|refactor|ci|fix|feat|perf)\(([rbp][0-9]+-[0-9]{2})- ]] || continue
    why="$(_spl_push_master_review_why "$(git log -1 --format=%b "$h")" "${BASH_REMATCH[2]}" "${2:-origin}")"
    [[ -z "$why" ]] || echo "$(git rev-parse --short "$h") review line: $why"
  done
}

# _spl_push_master_review_why <body> <round row, e.g. rNN-NN> <remote> - prints why the body's
# review line is void, nothing when it is checkable: the plan section 1 format
# `review: <id>[@<box>] <vendor> PASS <40-hex sha> ran: ... | read: ... | log:
# <id>[@<box>]:<path>` (the box-free `<id>` and a `~/` path in a commit
# message, which the commit-message sweep reads, SPL-5634), its sha a commit here after fetching `review/<rNN-NN>`,
# and then whatever the retro checker's syntax path refuses (SPL-4066).
_spl_push_master_review_why() {
  local line sha
  line="$(grep -m 1 -E '^review: \S+ \S+ PASS ' <<<"$1")" ||
    { echo "none of the form 'review: <id>[@<box>] <vendor> PASS <sha> ...'"; return 0; }
  sha="$(awk '{print $5}' <<<"$line")"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "sha '$sha' is not 40 hex"; return 0; }
  git fetch -q "$3" "+refs/heads/review/$2:refs/remotes/$3/review/$2" >/dev/null 2>&1
  git rev-parse --verify -q "$sha^{commit}" >/dev/null || { echo "sha $sha does not resolve (fetched review/$2)"; return 0; }
  grep -qE '\| log: [^[:space:]@:]+(@[^[:space:]:]+)?:\S+' <<<"$line" || { echo "no '| log: <id>[@<box>]:<path>'"; return 0; }
  _spl_push_master_review_syntax "$line"
}

# _spl_push_master_review_syntax <line> - prints `checker: <why>` when
# do_spl_review_line_check's syntax path (REVIEW_LINE_SYNTAX=1, the check
# that needs no log) refuses the line, nothing when it passes. It calls the
# checker's own function, never a copy of its regexes: c-585's r36-02 line
# named its tests as `check-pre-push-{...}.tst.sh`, the checker said `MISSING
# ran: names no test` (exit 3) and this gate would have landed it (SPL-4066).
# The sha is read in this checkout (the worker's cwd).
_spl_push_master_review_syntax() {
  local f="${BASH_SOURCE[0]%/*}/spl-review-line-check.func.sh" out
  if ! declare -F _spl_review_line_syntax >/dev/null; then
    # shellcheck source=/dev/null
    source "$f" 2>/dev/null || { echo "checker: cannot read $f"; return 0; }
  fi
  out="$(REVIEW_LINE_REPO="$(git rev-parse --show-toplevel)" _spl_review_line_syntax "$1" 2>&1)" && return 0
  out="$(grep -m 1 '^SYNTAX FAIL ' <<<"$out")"
  echo "checker: ${out#SYNTAX FAIL }"
}

# The marker of the worker's own push (SPL-2211): the pre-push hook refuses a
# lane's hand `git push` to master within a second, before the gate, unless the
# push carries SPL_PUSH_MASTER_TOKEN equal to <state>/push.token while the
# worker holds <state>/lock. The marker never skips the gate itself.

# _spl_push_master_lane_tree <toplevel> - prints the agent id when <toplevel>
# is a LANE: a linked worktree named after an agent id (c-775, m-259-x,
# CLE-3337). Nothing for the main checkout, a human's tree or a reconcile tmp.
_spl_push_master_lane_tree() {
  local base="${1##*/}" id gd cd
  [[ "$base" =~ ^([acgmq]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)([._-].*)?$ ]] || return 1
  id="${BASH_REMATCH[1]}"
  gd="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  cd="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [[ -n "$gd" && -n "$cd" && "$gd" != "$cd" ]] || return 1
  echo "$id"
}

# _spl_push_master_marked - 0 when this push is the worker's own (see above).
_spl_push_master_marked() {
  local tok="${SPL_PUSH_MASTER_TOKEN:-}" st="${SPL_PUSH_MASTER_STATE:-}"
  [[ -n "$tok" && -n "$st" && -r "$st/push.token" ]] || return 1
  [[ "$(cat "$st/push.token" 2>/dev/null)" == "$tok" ]] || return 1
  ! flock -n "$st/lock" true 2>/dev/null
}

# _spl_push_master_git_push <remote> <branch> <out> [<sha>] - the worker's one
# push of <sha>, never HEAD (a branch switch after the sha was logged pushed
# origin's own head, SPL-2574), marked for the hook; the token lives only as
# long as the push. <sha> defaults to HEAD only for callers that test the hook.
# The destination is a full refname: git refuses a sha pushed to a short name
# that is not on the remote yet ("not a full refname", SPL-4317).
# [<lease>] is <ref>:<expected sha>, set by _spl_push_master_lease only: the
# one force form, own review/ branch only (owner msg 1e08fba6, SPL-9517).
# A push to master is the land turn: SPL_GATE_SLOT_PRIO=land puts the hook's
# gate-slot tickets ahead of every pre-gate waiting on the box (SPL-7731,
# csi-spl-iac/lib/bash/funcs/gate-slot.func.sh); any other branch clears it.
# The worker's own gate before the push (_spl_push_master_pregate_run) carries
# the same mark under its own token. Both hand the lane id to the gate slot as
# SPL_GATE_SLOT_AGENT (_SPL_PUSH_GATE_AGENT, set by the worker), so a gate that
# waits for a slot writes wait-gate on the lane map, while AGENT_ID stays unset
# for the hook's orc tests (SPL-1583; R7 a-052 W2, SPL-8958).
_spl_push_master_git_push() {
  local tok rc prio=""
  [[ "${2#refs/heads/}" == master ]] && prio=land
  tok="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  printf '%s\n' "$tok" >"$PUSH_STATE/push.token"
  # The land-slot knobs stay with the worker: the hook's orc tests never see them (R7 N1).
  env -u LAND_SLOT -u LAND_SLOT_AFTER -u LAND_SLOT_CAP_S -u LAND_SLOT_CAP_MIN -u LAND_SLOT_POLL_S \
    -u LAND_SLOT_WAIT_MAX_S -u LAND_SLOT_FETCH_FAILS -u LAND_SLOT_NOW -u PUSH_LANE -u LAND_CONCURRENCY -u PUSH_LAND_CONC -u LAND_SLOT_BOX_CAPS \
    SPL_GATE_SLOT_PRIO="$prio" SPL_GATE_SLOT_AGENT="${_SPL_PUSH_GATE_AGENT:-}" SPL_PUSH_MASTER_TOKEN="$tok" SPL_PUSH_MASTER_STATE="$PUSH_STATE" git push ${5:+"--force-with-lease=$5"} "$1" "${4:-HEAD}:refs/heads/${2#refs/heads/}" >"$3" 2>&1; rc=$?
  rm -f "$PUSH_STATE/push.token" "$PUSH_STATE/carry"
  return "$rc"
}

# _spl_push_master_head_moved <sha> - 0 (and logs it) when HEAD is no longer
# <sha>: the tree was switched while the push ran (c-462, SPL-2574).
_spl_push_master_head_moved() {
  local head
  head="$(git rev-parse HEAD 2>/dev/null)"
  [[ "$head" == "$1" ]] && return 1
  echo "$(date -u +%TZ) HEAD moved during the push: $1 -> ${head:-unknown}"
}

# _spl_push_master_fetch <remote> <branch> [--force] - fetches the ref the
# rebase goes onto and prints it: <remote>/<branch>, or <remote>/master when
# <branch> is not on <remote> yet (`ls-remote --exit-code` rc 2: the first push
# of a review/ ref always gave up on that fetch, c-954 msg 3d6597dd, SPL-4317).
# The push then creates <branch>, with no force. Master never asks ls-remote.
# The full refs/heads/<branch>: a bare pattern also matches other/<branch>
# (SPL-4378). Any other ls-remote failure keeps <branch>. It prints the ref it
# fetched even when the fetch fails, so a GAVE-UP names that ref.
_spl_push_master_fetch() {
  local remote="$1" branch="$2"; shift 2
  if [[ "$branch" != master ]]; then
    git ls-remote --exit-code "$remote" "refs/heads/$branch" >/dev/null 2>&1
    (( $? == 2 )) && { echo "$(date -u +%TZ) $branch is not on $remote yet: rebase onto $remote/master" >&2; branch=master; }
  fi
  echo "$remote/$branch"
  bash "$PUSH_FETCH" -C "$PUSH_WT" --remote "$remote" --branch "$branch" "$@" >&2
}

# _spl_push_master_onto <remote> <branch> [--force] - sets the caller's
# `onto` (the ref the rebase goes onto, _fetch above) and `review_tip`; 1 =
# the status file is written, nothing rebased or pushed. A review/<x> ref
# already on <remote> is never rebased onto (SPL-8526: that re-picked every
# new master commit onto the review ref, c-452, c-462, c-473, c-486): its tip
# goes to `review_tip` and the rebase goes onto <remote>/master, so the pushed
# head holds master, as the pre-push hook asks (SPL-9517). The worker then
# pushes on top of that tip, or rewrites it with a lease, own branch only
# (_spl_push_master_lease). Master and a review/ ref not on <remote> yet: as before.
_spl_push_master_onto() {
  local remote="$1" branch="$2"; shift 2
  review_tip=""
  if ! onto="$(_spl_push_master_fetch "$remote" "$branch" "$@")"; then
    _spl_push_master_end "GAVE-UP the fetch of ${onto:-$remote/$branch} failed"; return 1
  fi
  [[ "$branch" == review/* && "$onto" == "$remote/$branch" ]] || return 0
  review_tip="$(git rev-parse --verify -q "$onto^{commit}")" || { _spl_push_master_end "GAVE-UP $onto does not resolve after its fetch"; return 1; }
  if ! onto="$(_spl_push_master_fetch "$remote" master "$@")"; then
    _spl_push_master_end "GAVE-UP the fetch of ${onto:-$remote/master} failed"; return 1
  fi
}

# _spl_push_master_lease <branch> <review tip> <base> <lane> - sets the
# caller's `lease` when the rebased HEAD no longer holds the review/ ref's
# tip: only the lane's OWN branch (owner HUM-10 msg 1e08fba6, SPL-9517: "But
# if yhey have to they should be able to do that into their own feature
# branches"), the lane read from the worktree's name, else the AGENT_ID the
# push started with; and only when no commit of that tip past <base> is
# missing from HEAD by patch (git cherry), so the rewrite drops nothing.
# 1 = REFUSED, the status file written, nothing pushed.
_spl_push_master_lease() {
  local branch="$1" tip="$2" base="$3" id lost lib
  lease=""
  git merge-base --is-ancestor "$tip" HEAD 2>/dev/null && return 0
  lib="$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/pre-push-own-branch.inc.sh"
  # shellcheck source=/dev/null
  [[ -r "$lib" ]] && . "$lib"
  id="$(declare -F ppr_lane_id >/dev/null && ppr_lane_id "$PUSH_WT")" || id="$4"
  if ! declare -F ppr_own_branch >/dev/null || ! ppr_own_branch "$branch" "$id"; then
    _spl_push_master_end "REFUSED origin/$branch (${tip:0:10}) is not an ancestor of HEAD ($(git rev-parse --short HEAD)) and $branch is not ${id:-this lane}'s own branch: a lane rewrites only its own feature branch, with a lease (owner msg 1e08fba6, SPL-9517)
Push this head to a new PUSH_BRANCH (e.g. $branch-r2), or ask the dispatch holder."
    return 1
  fi
  lost="$(git cherry HEAD "$tip" "$base" 2>/dev/null | awk '$1 == "+" { print substr($2, 1, 10) }')"
  if [[ -n "$lost" ]]; then
    _spl_push_master_end "REFUSED a force-with-lease of $branch would drop $(wc -l <<<"$lost") commit(s) of its tip ${tip:0:10} that HEAD does not hold: $(tr '\n' ' ' <<<"$lost")
Rebase those onto HEAD first, or push this head to a new PUSH_BRANCH (e.g. $branch-r2)."
    return 1
  fi
  lease="refs/heads/$branch:$tip"
  echo "$(date -u +%TZ) $branch is $id's own branch and HEAD holds every commit of its tip ${tip:0:10}: --force-with-lease=$lease (owner msg 1e08fba6, SPL-9517)"
}

# _spl_push_master_pregate_run <branch> <out> - runs the deploy-gate on this tree
# BEFORE `git push` opens its connection (SPL-7697). The hook ran it inside
# the push: a gate that waited > 300 s for a box gate slot held the SSH
# connection idle, GitHub closed it at ~311 s and git died 141 after a green
# gate (a-611, n=2). This run takes the slot and writes the gate's
# tree-pass record with the hook's own env (hooks/pre-push _pp_gate: the same
# PRE_PUSH_* names and paths), so the hook's run finds this exact tree passed
# and returns at once. 0 = passed or not asked (a wip/* ref, which the hook
# never gates; a tree without csi-spl-iac/run, which the hook lets through);
# 1 = the gate failed, nothing is pushed. The ref it gates (spec 206 F1 R02,
# SPL-7831), as the hook's _pp_gate reads it from its ref lines: review/<x>
# -> PRE_PUSH_REF=review (only the cheap parts, no gate slot), master or
# main (bare or refs/heads/, exact lowercase) -> PRE_PUSH_REF=master, tier
# auto and the land priority, else other and tier fast. SPL_PREPUSH_TIER set
# by hand wins, except that a land on master is never gated LOWER than auto:
# there only full raises it, any other value is ignored and logged (R7 g-525
# W1, SPL-7831).
_spl_push_master_pregate_run() {
  local dir="${SPL_PREPUSH_LOG_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl}"
  [[ "$1" != wip/* && -x "$PUSH_WT/csi-spl-iac/run" ]] || { : >"$2"; return 0; }
  local ref=other tier="${SPL_PREPUSH_TIER:-fast}" prio=""
  case "${1#refs/heads/}" in
    master|main) ref=master tier=auto prio=land
      case "${SPL_PREPUSH_TIER:-auto}" in
        auto) ;; full) tier=full ;;
        *) echo "$(date -u +%TZ) SPL_PREPUSH_TIER=$SPL_PREPUSH_TIER ignored on a land on master: never lower than auto (SPL-7831)" ;;
      esac ;;
    review/?*) ref=review ;;
  esac
  # SPL_CB_AGENT: the worker's lane id (AGENT_ID is unset, SPL-1583) for the
  # gate's circuit breaker only (spec 208 part 6, SPL-9253)
  echo "$(date -u +%TZ) pre-push gate on $(git rev-parse --short HEAD) before the push (SPL-7697)"
  mkdir -p "$dir" 2>/dev/null
  # The land turn (SPL-7731): this gate's slot tickets go ahead of every other
  # pre-gate on the box; the mark counts only with a live worker token.
  local tok rc=0
  tok="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  printf '%s\n' "$tok" >"$PUSH_STATE/push.token"
  ( cd "$PUSH_WT/csi-spl-iac" && SPL_CB_AGENT="${lane:-}" SPL_GATE_SLOT_PRIO="$prio" SPL_GATE_SLOT_AGENT="${_SPL_PUSH_GATE_AGENT:-}" SPL_PUSH_MASTER_TOKEN="$tok" SPL_PUSH_MASTER_STATE="$PUSH_STATE" env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_OBJECT_DIRECTORY \
      -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_QUARANTINE_PATH -u GIT_COMMON_DIR -u GIT_PREFIX \
      PRE_PUSH_ONLY="" PRE_PUSH_MODE="${SPL_PREPUSH_MODE:-fast}" PRE_PUSH_TIER="$tier" PRE_PUSH_REF="$ref" \
      PRE_PUSH_LOG="$dir/pre-push.log" PRE_PUSH_CACHE="$dir/pre-push.parts.green" \
      PRE_PUSH_PASS="$dir/pre-push.tree.pass" PRE_PUSH_SKIP_PASSED=1 ./run -a do_check_pre_push ) </dev/null >"$2" 2>&1 || rc=$?
  rm -f "$PUSH_STATE/push.token"
  return "$rc"
}

# _spl_push_master_pregate <branch> <sha> - the worker's step before the push
# (R7 a-885 W1-W3): runs the gate (_run above) into $out, follows a state dir
# moved meanwhile (agent-id-retire, SPL-2264), copies the gate's output into
# the worker log, green or red, and refuses when the gate failed or HEAD is no
# longer <sha>: the gate and the hook read HEAD, the push sends <sha>, so a
# tree switched during a minutes-long slot wait would land an ungated sha.
# 0 = push <sha>; 1 = the status file is written, nothing pushed.
_spl_push_master_pregate() {
  local rc=0
  _spl_push_master_follow
  _spl_push_master_pregate_run "$1" "$out" || rc=$?
  _spl_push_master_follow
  [[ -s "$out" ]] && cat "$out"
  local fb fs; read -r fb fs 2>/dev/null <"$PUSH_STATE/followed"
  if (( rc != 0 )) && [[ "$fb" == conflict ]]; then
    _spl_push_master_end "REFUSED rebase onto ${fs:0:12} conflicts, met by the gate between two test files (aborted; resolve by hand, SPL-10281)" "$out"; return 1
  fi
  if (( rc != 0 )); then
    _spl_push_master_end "REFUSED the pre-push gate failed on $2, before the push (SPL-7697)" "$out"; return 1
  fi
  _spl_push_master_head_moved "$2" || return 0
  if [[ -n "$fs" && "$fs" == "$(git rev-parse HEAD)" ]]; then
    echo "$(date -u +%TZ) the gate followed master onto ${fb:0:12} between two test files and passed: $fs is pushed (SPL-10281)"; return 0
  fi
  _spl_push_master_end "REFUSED HEAD moved during the pre-push gate: $2 is not the tree it passed; nothing pushed (SPL-7697)" "$out"; return 1
}

# The carried gate pass (SPL-9020, spec 206 section 4f): a push to master
# refused non-fast-forward after a PASSed gate cost a whole new gated run
# (~45 min) per refusal; SPL-8956 took 6 refusals over 2 push runs, every
# gate PASS. On the next try the worker carries that pass onto the rebased
# sha, with no new gate, only when (a) the rebase was clean (a conflict
# still ends REFUSED), (b) the rebased range is the same patch (git patch-id
# --verbatim of the whole range, before and after) and (c) no commit new on
# master since the gated base touches a path of the range; at most
# PUSH_CARRY_MAX (3) carries per turn. Any miss: the gate runs as before and
# the status file says why. The hook honours a carry only for the worker's
# own marked push of exactly that sha (_spl_push_master_carried).

# _spl_push_master_carry_why <old base> <old sha> <new base> <new sha> -
# prints why the pass of <old base>..<old sha> does NOT carry onto
# <new base>..<new sha>; nothing (exit 0) when it does.
_spl_push_master_carry_why() {
  local p1 p2 shared
  git merge-base --is-ancestor "$1" "$3" 2>/dev/null ||
    { echo "the gated base ${1:0:12} is not an ancestor of ${3:0:12}"; return 1; }
  p1="$(git diff "$1" "$2" 2>/dev/null | git patch-id --verbatim | awk '{ print $1; exit }')"
  p2="$(git diff "$3" "$4" 2>/dev/null | git patch-id --verbatim | awk '{ print $1; exit }')"
  [[ -n "$p1" && "$p1" == "$p2" ]] ||
    { echo "the rebased range is another patch (patch-id ${p1:0:12} -> ${p2:0:12})"; return 1; }
  shared="$(comm -12 <(git diff --name-only --no-renames "$1" "$2" | sort -u) \
    <({ git log --no-merges --format= --name-only --no-renames "$1..$3"; git diff --name-only --no-renames "$1" "$3"; } | sed '/^$/d' | sort -u))"
  [[ -z "$shared" ]] ||
    { echo "master's new commits ${1:0:12}..${3:0:12} touch a path of the range: $(head -n 3 <<<"$shared" | paste -sd, -)"; return 1; }
}

# _spl_push_master_gate_or_carry <branch> <sha> <base sha> - the gate before the
# push (_spl_push_master_pregate), or, after a moved-master refusal of a
# gated sha (PUSH_CARRY_FROM="<base> <sha>"), that pass carried onto <sha>
# when _carry_why says nothing and fewer than PUSH_CARRY_MAX carries ran.
# A carry writes <state>/carry (<sha>) for the hook; the push removes it.
_spl_push_master_gate_or_carry() {
  local from_base from_sha new_base="$3" why max="${PUSH_CARRY_MAX:-3}"
  rm -f "$PUSH_STATE/carry" "$PUSH_STATE/followed"
  read -r from_base from_sha <<<"${PUSH_CARRY_FROM:-}"
  PUSH_CARRY_FROM=""
  if [[ -n "$from_sha" && "${1#refs/heads/}" =~ ^(master|main)$ ]]; then
    if (( ${PUSH_CARRIES:-0} >= max )); then why="$max carries this turn already (PUSH_CARRY_MAX)"
    else why="$(_spl_push_master_carry_why "$from_base" "$from_sha" "$new_base" "$2")" && why=""; fi
    if [[ -z "$why" ]]; then
      PUSH_CARRIES=$(( ${PUSH_CARRIES:-0} + 1 ))
      printf '%s\n' "$2" >"$PUSH_STATE/carry"
      echo "$(date -u +%TZ) carry $PUSH_CARRIES/$max: the gate pass of ${from_sha:0:12} carried onto $2 (rebased onto $new_base; same patch, master's new commits share no path with the range); no new gate (SPL-9020)"
      PUSH_CARRY_NOTE="carried=$PUSH_CARRIES last onto=$new_base"
      return 0
    fi
    echo "$(date -u +%TZ) no carry onto $new_base: $why; a new gated run (SPL-9020)"
    PUSH_CARRY_NOTE="no-carry: $why (onto $new_base)"
  fi
  _spl_push_master_pregate "$1" "$2"
}

# _spl_push_master_followed <sha> <base> -> "<sha> <base>" to push: the gate's
# own rebase when it followed master (SPL-10281, <state>/followed "<base>
# <head>", head = HEAD), else the two given
_spl_push_master_followed() {
  local fb fs
  read -r fb fs 2>/dev/null <"$PUSH_STATE/followed"
  if [[ "$fb" != conflict && -n "$fs" && "$fs" == "$(git rev-parse HEAD 2>/dev/null)" ]]; then echo "$fs $fb"; else echo "$1 $2"; fi
}

# _spl_push_master_held_gate <remote> <branch> <sha> <base> - the gate (or its
# carry) between the two reads of the land hold (SPL-9916, spl-land-hold.func.sh):
# a land on master waits before its gate, and again before its push, for one
# that started its gate earlier on the same files. 3 = it waited: fetch and
# rebase again (a gated sha keeps its pass if it may be carried); 1 = ended.
_spl_push_master_held_gate() {
  local lib; lib="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-land-hold.func.sh"
  # shellcheck source=/dev/null
  [[ "$2" == master ]] && source "$lib" || { _spl_push_master_gate_or_carry "$2" "$3" "$4"; return; }
  _spl_land_hold "$1" "$4" "$3" start || return 3
  _spl_push_master_gate_or_carry "$2" "$3" "$4" || return 1
  local fs fb; read -r fs fb <<<"$(_spl_push_master_followed "$3" "$4")"; set -- "$1" "$2" "$fs" "$fb"
  _spl_land_hold "$1" "$4" "$3" push || { PUSH_CARRY_FROM="$4 $3"; return 3; }
}

# _spl_push_master_carried <refs> - for the pre-push hook: 0 when this push
# is the worker's own marked push (_spl_push_master_marked) of the sha its
# <state>/carry names, HEAD is that sha, and every master or main ref line
# of <refs> (git's stdin) pushes exactly it. Anything else: the gate runs.
_spl_push_master_carried() {
  local c head l r n=0
  _spl_push_master_marked || return 1
  c="$(head -n 1 "${SPL_PUSH_MASTER_STATE:-/nonexistent}/carry" 2>/dev/null)"
  [[ "$c" =~ ^[0-9a-f]{40}$ ]] || return 1
  head="$(git rev-parse -q --verify HEAD 2>/dev/null)"
  [[ "$head" == "$c" ]] || return 1
  while read -r _ l r _; do
    [[ "$r" =~ ^refs/heads/(master|main)$ ]] || continue
    [[ "$l" == "$c" ]] || return 1
    n=$((n + 1))
  done <<<"$1"
  (( n > 0 ))
}

# _spl_push_master_hold - the worker's <state>/lock, held by a HOLDER process
# (flock -o ... tail --pid=<worker>), never by an fd of the worker (SPL-8514):
# an fd lock is inherited by the rebase, the hook, the gate and whatever they
# leave behind; a gate's leaked test stubs held it for 10 min and the lane's
# next push read "a push is already running". The holder ends within 0.2 s of
# the worker, so a killed worker still frees it (spl_agent_id_lock's pattern).
# 0 = held: PUSH_HOLDER is the holder's tail, PUSH_HOLDER_FLOCK its flock (a
# child of the worker); 1 = another worker holds it.
_spl_push_master_hold() {
  local fd got="" me="$BASHPID"
  exec {fd}< <(flock -n -o "$PUSH_STATE/lock" bash -c 'echo "held $$"; exec tail --pid="$1" -s 0.2 -f /dev/null >/dev/null' \
    _ "$me" </dev/null 2>/dev/null 8<&- 9>&-)
  PUSH_HOLDER_FLOCK=$!
  read -r -t 30 got PUSH_HOLDER <&"$fd"
  exec {fd}<&-
  [[ "$got" == held && "$PUSH_HOLDER" =~ ^[0-9]+$ ]]
}

# _spl_push_master_unhold - ends the holder; the lock is free once its flock
# has exited, which the worker waits for.
_spl_push_master_unhold() {
  [[ "${PUSH_HOLDER:-}" =~ ^[0-9]+$ ]] || return 0
  kill "$PUSH_HOLDER" 2>/dev/null
  wait "$PUSH_HOLDER_FLOCK" 2>/dev/null
  PUSH_HOLDER="" PUSH_HOLDER_FLOCK=""
}

# The worker. `base` is the sha of $onto, read once per try before the rebase;
# the rebase, the checks, the carry and the record all use it, never $onto
# again: the worktrees of a box share their refs, so another lane's fetch moves
# $onto during a long gate, and a base read after it named a range nobody gated
# ("another patch", a second full gate for nothing, SPL-9319).
_spl_push_master_worker() {
  local remote="${PUSH_REMOTE:-origin}" branch="${PUSH_BRANCH:-master}" max="${PUSH_RETRIES:-4}"
  local try=0 out="$PUSH_STATE/push.out" sha base bad landed_rc moved onto review_tip lease rc lane="${PUSH_PHASE_AGENT:-}" phase_cmd="${PUSH_PHASE_CMD:-_spl_push_master_phase_run}"
  local -a G=(-c "user.name=$PUSH_NAME" -c "user.email=$PUSH_EMAIL") force
  # The hook must see the env of a hand push: no override, and no AGENT_ID
  # (SPL-1583: the lane's id leaked into the orc tests the hook runs). The
  # caller already picked the state dir from AGENT_ID. Nor the PUSH_* knobs,
  # read above or by the caller: a PUSH_BRANCH=review/<x> push sent the orc
  # tests in the hook to review/<x> on their temp origins (12 FAILs), and a
  # PUSH_GIT_EMAIL reached their identity check (29 FAILs, SPL-4437).
  unset SPL_PREPUSH_OVERRIDE AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES \
    PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT PUSH_PHASE_AGENT PUSH_PHASE_CMD \
    PUSH_CARRY_FROM PUSH_CARRIES PUSH_CARRY_NOTE
  _SPL_PUSH_GATE_AGENT="$lane"  # not exported: the gate slot only (SPL-8958 W2)
  _spl_push_master_hold || { echo "another worker holds the lock"; return 0; }
  exec 8<"$PUSH_STATE"; _spl_push_master_recount "$lane" "$phase_cmd"
  cd "$PUSH_WT" || { _spl_push_master_end "REFUSED cannot enter $PUSH_WT"; return 1; }
  while (( try < max )); do
    try=$((try + 1)); force=(); (( try > 1 )) && force=(--force); _spl_push_master_follow
    if ! _spl_push_master_slot_wait "$remote" "$branch"; then
      _spl_push_master_end "GAVE-UP the land slot: refs/land-slot/* unreadable on $remote; nothing pushed (it fails closed, SPL-7602)"; return 1
    fi
    echo "$(date -u +%TZ) try $try/$max: fetch"
    _spl_push_master_onto "$remote" "$branch" "${force[@]}" || return 1
    base="$(git rev-parse "$onto")"
    echo "$(date -u +%TZ) try $try/$max: rebase onto $onto ($base)"
    if ! git "${G[@]}" rebase "$base" >"$out" 2>&1; then
      git rebase --abort >/dev/null 2>&1
      _spl_push_master_end "REFUSED rebase onto $onto conflicts (aborted; resolve by hand)" "$out"; return 1
    fi
    bad="$(git log --no-mailmap --format='%h %ae %ce' "$base..HEAD" | awk -v e="$PUSH_EMAIL" '$2 != e || $3 != e')"
    if [[ -n "$bad" ]]; then
      printf '%s\n' "$bad" >"$out"
      _spl_push_master_end "REFUSED WRONG-IDENTITY-DO-NOT-PUSH (want $PUSH_EMAIL as author and committer)" "$out"; return 1
    fi
    # A review/ branch is where the R7 review happens: no line can exist yet (SPL-4570).
    bad=""; [[ "$branch" == review/* ]] || bad="$(_spl_push_master_unreviewed "$base..HEAD" "$remote")"
    if [[ -n "$bad" ]]; then
      printf '%s\n' "$bad" >"$out"
      _spl_push_master_end "REFUSED round row $(head -n 1 <<<"$bad")" "$out"; return 1
    fi
    lease=""; [[ -z "$review_tip" ]] || _spl_push_master_lease "$branch" "$review_tip" "$base" "$lane" || return 1
    sha="$(git rev-parse HEAD)"
    if [[ "$(git rev-list --count "$base..HEAD")" == 0 ]]; then
      _spl_push_master_end "NOTHING-TO-PUSH $sha
0 commits ahead of $onto after the rebase: nothing landed (SPL-2312). Are your commits on this branch, in this worktree?"; return 0
    fi
    rc=0; _spl_push_master_held_gate "$remote" "$branch" "$sha" "$base" || rc=$?
    (( rc == 3 )) && { max=$((max + 1)); continue; }; (( rc == 0 )) || return 1; read -r sha base <<<"$(_spl_push_master_followed "$sha" "$base")"
    echo "$(date -u +%TZ) try $try/$max: push $sha -> $remote $branch"
    rc=0; _spl_push_master_git_push "$remote" "$branch" "$out" "$sha" "$lease" || rc=$?
    if (( rc == 0 )); then
      _spl_push_master_follow
      cat "$out"
      moved=""; _spl_push_master_head_moved "$sha" && moved=" (HEAD moved during the push)"
      bash "$PUSH_FETCH" -C "$PUSH_WT" --remote "$remote" --branch "$branch" --landed; landed_rc=$?
      if ! git merge-base --is-ancestor "$sha" "$remote/$branch" 2>/dev/null; then
        _spl_push_master_end "GAVE-UP the push exited 0 but $sha is not on $remote/$branch after a fresh fetch$moved
landed_rc=$landed_rc" "$out"; return 1
      fi
      _spl_push_master_record "$base" "$sha"
      _spl_push_master_end "PUSHED $sha
landed_rc=$landed_rc
tries=$try"
      _spl_push_master_landed_phase "$branch" "$lane" "$phase_cmd" "$base..$sha"; return 0
    fi
    _spl_push_master_follow
    cat "$out"
    _spl_push_master_head_moved "$sha"
    _spl_push_master_moved "$out" || { _spl_push_master_end "$(_spl_push_master_failed "$sha" "$rc" "$out")" "$out"; return 1; }
    echo "$(date -u +%TZ) try $try/$max: $remote/$branch moved during the push; rebase and retry"
    PUSH_CARRY_FROM="$base $sha"
    _spl_push_master_slot_moved "$remote" "$branch" "$sha" && max=$((max + PUSH_SLOT_AFTER)); _spl_push_master_lock_retries "$remote" "$try"
  done
  _spl_push_master_end "GAVE-UP $remote/$branch moved during each of $max pushes" "$out"; return 1
}

# _spl_push_master_landed_phase <branch> <agent> <cmd> <range> - after a
# PUSHED to master whose range closes the lane's issue, the lane's phase on
# the fleet lane map is landed (spec 206 F4, SPL-8319): its change is on
# master, it waits for its ACCEPTED, and the box pick does not count it. A
# range that closes nothing is a piece of a lane that builds on: it writes
# nothing, so the lane keeps counting (R7 W1, c-182). Only a lane id (not a
# hand push, not a review/* branch); after the status file, so a poll never
# waits on the hub, and with the lock released, so the lane's next push
# starts at once (R7 N2). The phase-landed marker in the state dir tells
# the lane's next push to write build first (_spl_push_master_recount).
_spl_push_master_landed_phase() {
  [[ "$1" == master && "$2" =~ ^[a-z]-[0-9]{3,}$ ]] || return 0
  _spl_push_master_unhold; exec 8<&-
  local rc=0 key
  key="$(sed -n 1p "${SPOOL_ROOT:-/var/spool-hub}/$2/lifetime/issue" 2>/dev/null)"
  if ! _spl_push_master_closes "$4" "$key"; then
    echo "$(date -u +%TZ) phase: $2 not landed: $4 closes no issue key ${key:-(none in its lifetime/issue)}; the lane builds on"
    return 0
  fi
  echo "$(date -u +%TZ) phase: $2 -> landed ($4 closes $key)"
  "$3" "$2" landed || rc=$?
  if (( rc == 0 )); then : >"$PUSH_STATE/phase-landed"
  else echo "$(date -u +%TZ) phase: $2 landed not written (rc $rc); the push stands"; fi
  return 0
}

# _spl_push_master_closes <range> <key> - 0 when a commit of RANGE closes KEY
# by the landed-fix rule, parsed in one place: issue-close-landed.py --keys.
_spl_push_master_closes() {
  [[ "$2" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || return 1
  local -a shas
  mapfile -t shas < <(git rev-list "$1" 2>/dev/null)
  (( ${#shas[@]} > 0 )) || return 1
  python3 "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../scripts/issue-close-landed.py" --keys . "${shas[@]}" 2>/dev/null |
    grep -xF "$2" >/dev/null
}

# _spl_push_master_recount <agent> <cmd> - the worker's first step: a lane
# whose earlier push wrote landed pushes again, so it works again (a
# send-back, a CI red fix): its phase is build, and the box pick counts it
# until its next closing land (R7 W1). Any branch; a failed write never
# stops the push. Between the land and this push it stays uncounted.
_spl_push_master_recount() {
  [[ "$1" =~ ^[a-z]-[0-9]{3,}$ && -e "$PUSH_STATE/phase-landed" ]] || return 0
  local rc=0
  rm -f "$PUSH_STATE/phase-landed"
  echo "$(date -u +%TZ) phase: $1 -> build (it pushes again after a landed write)"
  "$2" "$1" build || rc=$?
  (( rc == 0 )) || echo "$(date -u +%TZ) phase: $1 build not written (rc $rc); the push goes on"
  return 0
}

# _spl_push_master_phase_run <agent> <phase> - do_spl_lane_phase through this
# orc's ./run: the worker is a bare bash that sourced this file only, so the
# writer's own helpers (do_log, the desk cnf) load there.
_spl_push_master_phase_run() {
  LANE_AGENT="$1" LANE_PHASE="$2" LANE_TIMEOUT="${LANE_PHASE_TIMEOUT:-15}" \
    "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../run" -a do_spl_lane_phase
}

# The land slot (SPL-7602, csi-spl-doc/specs/016-spool-testability/land-slot-2026-12-10.md),
# OFF unless LAND_SLOT=1 (owner order 2026-12-14, SPL-7958: git is the lock).
# On, a push to master waits before each try while another lane holds the slot,
# claims it after LAND_SLOT_AFTER (2) refusals by a moved master, and releases
# it at its verdict; any other branch never waits.

# _spl_push_master_slot_lib - sources do_spl_land_slot's helpers once.
_spl_push_master_slot_lib() {
  declare -F _spl_land_slot_wait >/dev/null && return 0
  # shellcheck source=/dev/null
  source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-land-slot.func.sh"
}

# _spl_push_master_slot_on <branch> - 0 when the slot applies to this push.
_spl_push_master_slot_on() {
  [[ "$1" == master && "${LAND_SLOT:-0}" == 1 && -n "${PUSH_LANE:-}" ]] && _spl_push_master_slot_lib
}

# _spl_push_master_slot_wait <remote> <branch> - waits while another lane holds
# the slot; with the land lock on, first takes this run's place in line.
_spl_push_master_slot_wait() {
  if _spl_push_master_lock_on "$1" "$2"; then
    PUSH_SLOT_REMOTE="$1"
    _spl_push_master_lock_claim "$1" || return 1
  else
    _spl_push_master_slot_on "$2" || return 0
    PUSH_SLOT_REMOTE="$1"
  fi
  _spl_land_slot_wait "$PUSH_WT" "$1" "$PUSH_LANE"
}

# The land lock (SPL-8236, owner HUM-10 t1 feb11733, poll e8c4a026 A: one land
# at a time, fleet-wide). On 2026-12-16 one box ran 6 land pushes at once on 3
# gate slots and landed none in 1 h 40 min: each gate ran ~6x slower, and only
# the first push wins, so the others had checked an old master. With cnf
# env.prepush.land_concurrency 1 every push to master takes its place in the
# land slot's line (refs/land-slot/<NNNNNN> on origin, do_spl_land_slot) at its
# first try, BEFORE its fetch, rebase and gate, waits until every claim ahead
# of it ended, and keeps the claim to its verdict (_spl_push_master_end
# releases it). A dead holder's claim ends at its cap (LAND_SLOT_CAP_MIN, 60).
# The git ref, not a hub lease: every box already shares origin, the claim,
# FIFO order, cap and release exist and are tested (spl-land-slot.tst.sh),
# and a land needs origin anyway; a hub lease would add a hub dependency.
# The value is read from <remote>/master's cnf, so every box follows the one
# on master; LAND_CONCURRENCY wins, for one run. 0 = off (git is the lock,
# SPL-7958); 2 or more is not supported: a WARN, read as 1.
# Per box since SPL-8302 (owner HUM-10 t1 feb11733, msgs eb8d2b60, 7f795690:
# "parallel landing, BUT based on the capacity of the boxes"): one line was
# 1.8 landings/h against 3.50 before it, the median wait 230 min (msg
# 8791e088). The claims of each box (its hashed tag) form their own line, cnf
# env.prepush.land_concurrency_by_box.<box> lands at a time (1 for a box not
# listed, _spl_land_slot_box_caps), and the lines of different boxes run side
# by side.

# _spl_push_master_land_conc <remote> - the land concurrency (see above).
_spl_push_master_land_conc() {
  local n="${LAND_CONCURRENCY:-}"
  if [[ -z "$n" ]]; then
    n="$(git show "$1/master:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null | awk '
      /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
      e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); next }
      p && /^    land_concurrency:[ ]*[0-9]+[ ]*(#.*)?$/ { print $2; exit }')"
    [[ -n "$n" ]] || n=0
  fi
  [[ "$n" =~ ^[0-9]+$ ]] || { echo "$(date -u +%TZ) WARN land_concurrency '$n' is not a whole number: off" >&2; n=0; }
  (( n > 1 )) && { echo "$(date -u +%TZ) WARN land_concurrency $n: only 1 is supported, read as 1" >&2; n=1; }
  echo "$n"
}

# _spl_push_master_lock_on <remote> <branch> - 0 when this push takes the land lock.
_spl_push_master_lock_on() {
  [[ "$2" == master && -n "${PUSH_LANE:-}" ]] || return 1
  [[ -n "${PUSH_LAND_CONC:-}" ]] || PUSH_LAND_CONC="$(_spl_push_master_land_conc "$1")"
  [[ "$PUSH_LAND_CONC" == 1 ]] && _spl_push_master_slot_lib || return 1
  LAND_SLOT_BOX_CAPS="$(LAND_CONCURRENCY=1 _spl_land_slot_box_caps "$PUSH_WT" "$1")"
}

# _spl_push_master_lock_claim <remote> - this run's claim: kept across tries
# while it holds, a live claim of this lane (an earlier run that died, or one
# given by hand) is reused, else a new one at the back of the line. A kept
# claim that ended (its cap ran out during the gate) is released as capped and
# replaced the same way, once per try: the retry waited with no place, behind
# everybody (SPL-10176). 1 = no claim could be made (fails closed); a silent
# remote does not end a claim that holds, the wait after this asks it again.
_spl_push_master_lock_claim() {
  local old="${PUSH_SLOT_SEQ:-}" live n i got=0
  for i in 1 2 3; do _spl_land_slot_fetch "$PUSH_WT" "$1" && { got=1; break; }; sleep "$i"; done
  live="$(_spl_land_slot_mine "$PUSH_WT" "$PUSH_LANE" "$(_spl_land_slot_now)")"
  [[ -n "$old" && "$live" == "$old" ]] && return 0
  (( got )) || return 1
  if [[ -n "$old" ]] && ! git -C "$PUSH_WT" rev-parse -q --verify "refs/land-slot/$old-done" >/dev/null; then
    _spl_push_master_slot_release capped
  fi
  PUSH_SLOT_SEQ="$live"
  if [[ -z "$live" ]]; then
    PUSH_SLOT_SEQ="$(_spl_land_slot_claim "$PUSH_WT" "$1" "$PUSH_LANE" "$(git rev-parse HEAD)")" || { PUSH_SLOT_SEQ=""; return 1; }
    [[ -z "$old" ]] || PUSH_SLOT_ANEW=$(( ${PUSH_SLOT_ANEW:-0} + 1 ))
  fi
  if [[ -n "$old" ]]; then
    local how=anew; [[ -z "$live" ]] || how="with this lane's other place,"
    echo "$(date -u +%TZ) land lock: land slot $old has ended before the push landed; in line $how as land slot $PUSH_SLOT_SEQ (SPL-10176)"
    return 0
  fi
  n="$(tr ' ' '\n' <<<"$LAND_SLOT_BOX_CAPS" | awk -F= -v b="${PUSH_LANE##*@}" '$1 == b { print $2 }')"
  echo "$(date -u +%TZ) land lock (land_concurrency 1, SPL-8236; ${n:-1} of this box at a time, SPL-8302): in line as land slot $PUSH_SLOT_SEQ"
}

# _spl_push_master_lock_retries <remote> <try> - after a refusal by a moved
# master under the land lock (SPL-8302, R7 c-734 W2): N lands of a box gate on
# one base and only one push wins each round, so the last of them needs N
# tries; PUSH_RETRIES alone (4) gave up the 5th after a PASS gate. While this
# lane's claim holds, it raises the worker's max (bash dynamic scope) to
# <try> + 1 + the other claims holding now, every line: each of them may land
# before it once more. Bounded by the claim's cap (LAND_SLOT_CAP_MIN): once
# the claim ended, no more tries are added, nor from this run's 3rd new place
# on (_spl_push_master_lock_claim). Off the lock: nothing changes.
_spl_push_master_lock_retries() {
  [[ "${PUSH_LAND_CONC:-}" == 1 && -n "${PUSH_SLOT_SEQ:-}" ]] && (( ${PUSH_SLOT_ANEW:-0} <= 2 )) || return 0
  _spl_land_slot_fetch "$PUSH_WT" "$1" || return 0
  local others want
  others="$(_spl_land_slot_rows "$PUSH_WT" | _spl_land_slot_schedule "$(_spl_land_slot_now)" | awk -v s="$PUSH_SLOT_SEQ" '
    $5 != "holder" { next } $1 == s { mine = 1; next } { n++ } END { if (mine) print n + 0 }')"
  [[ -n "$others" ]] || return 0
  want=$(( $2 + 1 + others ))
  (( want > max )) || return 0
  echo "$(date -u +%TZ) land lock: $others other claim(s) hold now; tries $max -> $want while land slot $PUSH_SLOT_SEQ holds (SPL-8302)"
  max="$want"
}

# _spl_push_master_slot_moved <remote> <branch> <sha> - counts a refusal by a
# moved master; at LAND_SLOT_AFTER of them, with no live claim of this lane,
# claims the slot and returns 0 (the caller grants PUSH_SLOT_AFTER more tries).
# A claim that reached its cap is released and claimed anew at the back, at
# most twice per run.
_spl_push_master_slot_moved() {
  PUSH_SLOT_AFTER="${LAND_SLOT_AFTER:-2}"; [[ "$PUSH_SLOT_AFTER" =~ ^[1-9][0-9]?$ ]] || PUSH_SLOT_AFTER=2
  PUSH_SLOT_MOVED=$(( ${PUSH_SLOT_MOVED:-0} + 1 ))
  _spl_push_master_slot_on "$2" || return 1
  (( PUSH_SLOT_MOVED >= PUSH_SLOT_AFTER && ${PUSH_SLOT_CLAIMS:-0} < 2 )) || return 1
  _spl_land_slot_fetch "$PUSH_WT" "$1"
  [[ -z "$(_spl_land_slot_mine "$PUSH_WT" "$PUSH_LANE" "$(_spl_land_slot_now)")" ]] || return 1
  [[ -n "${PUSH_SLOT_SEQ:-}" ]] && _spl_push_master_slot_release "capped"
  PUSH_SLOT_SEQ="$(_spl_land_slot_claim "$PUSH_WT" "$1" "$PUSH_LANE" "$3")" || { PUSH_SLOT_SEQ=""; return 1; }
  PUSH_SLOT_REMOTE="$1" PUSH_SLOT_CLAIMS=$(( ${PUSH_SLOT_CLAIMS:-0} + 1 ))
  echo "$(date -u +%TZ) claimed the land slot $PUSH_SLOT_SEQ after $PUSH_SLOT_MOVED refusals by a moved master"
}

# _spl_push_master_slot_release <verdict> - releases this run's claim, or a
# live claim given to this lane by hand (do_spl_land_slot LAND_SLOT_CMD=claim).
_spl_push_master_slot_release() {
  local seq="${PUSH_SLOT_SEQ:-}" why
  [[ -n "${PUSH_SLOT_REMOTE:-}" ]] || return 0
  if [[ -z "$seq" ]]; then
    _spl_land_slot_fetch "$PUSH_WT" "$PUSH_SLOT_REMOTE"
    seq="$(_spl_land_slot_mine "$PUSH_WT" "$PUSH_LANE" "$(_spl_land_slot_now)")"
  fi
  [[ -n "$seq" ]] || return 0
  why="$(awk '{print tolower($1); exit}' <<<"$1")"
  _spl_land_slot_release "$PUSH_WT" "$PUSH_SLOT_REMOTE" "$seq" "${why:-end}" | sed "s/^/$(date -u +%TZ) /"
  PUSH_SLOT_SEQ=""
}

# The land train (spec 206 F3 row R11, SPL-8286; the train itself is row R10,
# do_spl_land_train). Before it, a GO started the dispatcher's hand land turn
# (GO -> READY -> "SLOT is yours" -> LANDED) and each lane gated and pushed on
# its own; a land changed master under every other lane's gate. With
# LAND_TRAIN 1 a GO'd lane's push to master puts its GO'd head in the land
# queue instead, and the train lands it with others under one gate. The GO'd
# sha itself is queued: no rebase here, as the queue checks that the entry's
# sha is the GO's. A lane with no GO for HEAD pushes as before.

# _spl_push_master_cnf <remote> <section> <key> - prints the whole number at
# env.<section>.<key> of <remote>/master's all.env.yaml, nothing when absent.
_spl_push_master_cnf() {
  git show "$1/master:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null | awk -v s="  $2:" -v k="    $3:" '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = (index($0, s) == 1); next }
    p && index($0, k) == 1 { v = substr($0, length(k) + 1); sub(/#.*/, "", v); gsub(/ /, "", v); if (v ~ /^[0-9]+$/) print v; exit }'
}

# _spl_push_master_train_on <worktree> - 0 when this start goes to the land
# train: a lane id, branch master, LAND_TRAIN (else the cnf) is 1.
_spl_push_master_train_on() {
  local on="${LAND_TRAIN:-}"
  [[ "${PUSH_BRANCH:-master}" == master && "${AGENT_ID:-}" =~ ^[a-z]-[0-9]{3}$ ]] || return 1
  [[ -n "$on" ]] || on="$(cd "$1" && _spl_push_master_cnf "${PUSH_REMOTE:-origin}" land_train enqueue)"
  [[ "$on" == 1 ]]
}

# _spl_push_master_train_go <sha> - prints the GO message id for <sha>:
# PUSH_GO, else the newest message (by ts) in the lane's inbox or archive
# whose body is `GO <sha>`. 1 when there is none. Who sent it is the queue's
# check (a): only the lease holder's GO, in its outbox, enqueues.
_spl_push_master_train_go() {
  local d="${SPOOL_ROOT:-/var/spool-hub}/$AGENT_ID"
  if [[ -n "${PUSH_GO:-}" ]]; then echo "$PUSH_GO"; return 0; fi
  { grep -rlsF --include="*.json" "\"GO $1" "$d/inbox" "$d/archive" || :; } | python3 -c '
import json, re, sys
rx = re.compile(r"^GO " + sys.argv[1] + r"($|[^0-9a-f])")
best = None
for f in sys.stdin.read().splitlines():
    try:
        m = json.load(open(f))
    except Exception:
        continue
    if rx.match(str(m.get("body") or "")) and re.fullmatch(r"[0-9a-f-]{36}", str(m.get("msg_id") or "")):
        k = (str(m.get("ts") or ""), f)
        if best is None or k > best[0]:
            best = (k, m["msg_id"])
if best is None:
    sys.exit(1)
print(best[1])' "$1"
}

# _spl_push_master_patch <worktree> <sha> <remote> - the verbatim patch id of
# <sha>'s commits not on <remote>/master (merge-base..sha); nothing on error.
# Verbatim, not --stable: a whitespace-only change after the GO (a dedent) is
# another patch, so it never rides on the GO (SPL-8286 R7 r2 N1).
_spl_push_master_patch() {
  local b
  b="$(git -C "$1" merge-base "$2" "$3/master" 2>/dev/null)" || return 1
  git -C "$1" diff "$b" "$2" 2>/dev/null | git patch-id --verbatim | awk '{ print $1; exit }'
}

# _spl_push_master_train_gos - prints `<sha> <go id>` per `GO <sha>` message
# in the lane's inbox or archive, newest (by ts) first.
_spl_push_master_train_gos() {
  local d="${SPOOL_ROOT:-/var/spool-hub}/$AGENT_ID"
  { grep -rlsE --include="*.json" '"GO [0-9a-f]{40}' "$d/inbox" "$d/archive" || :; } | python3 -c '
import json, re, sys
rows = []
for f in sys.stdin.read().splitlines():
    try:
        m = json.load(open(f))
    except Exception:
        continue
    g = re.match(r"^GO ([0-9a-f]{40})($|[^0-9a-f])", str(m.get("body") or ""))
    if g and re.fullmatch(r"[0-9a-f-]{36}", str(m.get("msg_id") or "")):
        rows.append((str(m.get("ts") or ""), g.group(1), m["msg_id"]))
for ts, s, i in sorted(rows, reverse=True):
    print(s, i)'
}

# _spl_push_master_train_go_same <worktree> <head> - prints `<sha> <go id>`
# for the newest GO in the lane's inbox or archive whose sha is not <head>, is
# a commit here, is not on <remote>/master and carries <head>'s patch (the
# GO'd head before a rebase onto a moved master, SPL-8286 R7 W2). 1 if none.
_spl_push_master_train_go_same() {
  local wt="$1" head="$2" remote="${PUSH_REMOTE:-origin}" want s id
  git -C "$wt" fetch -q "$remote" master 2>/dev/null
  want="$(_spl_push_master_patch "$wt" "$head" "$remote")"; [[ -n "$want" ]] || return 1
  while read -r s id; do
    [[ "$s" != "$head" ]] && git -C "$wt" cat-file -e "$s^{commit}" 2>/dev/null || continue
    git -C "$wt" merge-base --is-ancestor "$s" "$remote/master" 2>/dev/null && continue
    [[ "$(_spl_push_master_patch "$wt" "$s" "$remote")" == "$want" ]] && { echo "$s $id"; return 0; }
  done < <(_spl_push_master_train_gos)
  return 1
}

# _spl_push_master_train_go_open <worktree> - prints `<sha> <go id>` for the
# newest GO in the lane's inbox or archive whose sha is a commit here and has
# not landed: not on <remote>/master, and no commit there since their merge
# base is its tip as a rebase leaves it (the same author, author date and
# subject: the train's and the seed's rebase keep all three). A HEAD with
# neither a GO nor a GO'd patch while one is open is a changed GO'd head (a
# new commit, a rebase next to a line master changed, a dedent): it needs a
# delta GO (SPL-8354). 1 if none is open.
_spl_push_master_train_go_open() {
  local wt="$1" remote="${PUSH_REMOTE:-origin}" s id b k
  while read -r s id; do
    git -C "$wt" cat-file -e "$s^{commit}" 2>/dev/null || continue
    git -C "$wt" merge-base --is-ancestor "$s" "$remote/master" 2>/dev/null && continue
    b="$(git -C "$wt" merge-base "$s" "$remote/master" 2>/dev/null)" || continue
    k="$(git -C "$wt" log -1 --no-mailmap --format='%ae %at %s' "$s")"
    git -C "$wt" log --no-mailmap --format='%ae %at %s' "$b..$remote/master" 2>/dev/null | grep -Fx -- "$k" >/dev/null && continue
    echo "$s $id"; return 0
  done < <(_spl_push_master_train_gos)
  return 1
}

# _spl_push_master_queue_lib - sources do_spl_land_queue once.
_spl_push_master_queue_lib() {
  declare -F do_spl_land_queue >/dev/null && return 0
  # shellcheck source=/dev/null
  source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-land-queue.func.sh"
}

# _spl_push_master_train_start <worktree> <state> - enqueues HEAD when it has
# a GO and writes `QUEUED <sha>`; 0 queued, 1 refused or failed (never a
# push), 9 = no GO for HEAD: the caller pushes as before.
_spl_push_master_train_start() {
  local wt="$1" state="$2" sha go out rc seq
  sha="$(git -C "$wt" rev-parse HEAD)"
  if ! go="$(_spl_push_master_train_go "$sha")"; then
    # The seed rebases before every push: a GO'd sha rebased onto a moved
    # master has a new sha and the same patch. Its GO'd sha is queued.
    if ! go="$(_spl_push_master_train_go_same "$wt" "$sha")"; then
      go="$(_spl_push_master_train_go_open "$wt")" || {
        echo "PUSH: LAND_TRAIN on, but no GO ${sha:0:12} for $AGENT_ID: it pushes itself"; return 9; }
      out="REFUSED HEAD ${sha:0:12} is not the GO'd ${go:0:12} (GO ${go#* }) and not its patch (git patch-id --verbatim): it needs a delta GO; nothing pushed, nothing queued"
      printf '%s\nfinished=%s\n' "$out" "$(date -u +%FT%TZ)" >"$state/status.tmp" && mv -f "$state/status.tmp" "$state/status"
      echo "$out"; return 1
    fi
    echo "PUSH: no GO for HEAD ${sha:0:12}, but GO ${go#* } is for ${go:0:12}, the same patch (git patch-id): the GO'd ${go:0:12} is queued, not HEAD"
    sha="${go%% *}"; go="${go#* }"
  fi
  out="$(cd "$wt" && unset SPL_PREPUSH_OVERRIDE LAND_QUEUE_SEQ && _spl_push_master_queue_lib &&
    LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$go" LAND_QUEUE_SHA="$sha" LAND_QUEUE_LANE="$AGENT_ID" \
      LAND_QUEUE_REMOTE="${PUSH_REMOTE:-origin}" DRY_RUN=0 do_spl_land_queue 2>&1)"; rc=$?
  seq="$(sed -nE 's/.*(as land queue entry|is queued already as) ([0-9]{6}).*/\2/p' <<<"$out")"; seq="${seq%%$'\n'*}"
  if (( rc == 0 )) && [[ -n "$seq" ]]; then
    printf 'QUEUED %s\nentry=%s\ngo=%s\nsince=%s\n' "$sha" "$seq" "$go" "$(date -u +%FT%TZ)" >"$state/status.tmp" &&
      mv -f "$state/status.tmp" "$state/status"
    printf '%s\n' "$out" >"$state/log"
    echo "PUSH: GO'd: ${sha:0:12} queued as land queue entry $seq; the land train lands it (spec 206 F3). Poll PUSH_CMD=status"
    return 0
  fi
  if (( rc == 2 )); then out="REFUSED the land queue refused ${sha:0:12} (GO $go); nothing pushed: a GO'd sha lands only by the train (LAND_TRAIN=0 pushes it as before)
$out"
  else out="GAVE-UP the enqueue of ${sha:0:12} (GO $go) failed (rc $rc); nothing pushed
$out"
  fi
  printf '%s\nfinished=%s\n' "$out" "$(date -u +%FT%TZ)" >"$state/status.tmp" && mv -f "$state/status.tmp" "$state/status"
  echo "$out"; return 1
}

# _spl_push_master_train_range <worktree> <state> <seq> <sha> <train top> -
# prints the landed range of this entry: from the lane's pushes.log, else
# (the train ran on another box and could not write it, SPL-9450) from the
# `range:` of the entry's release, checked the same way, and recorded in
# pushes.log for its other readers. 1 when neither has it.
_spl_push_master_train_range() {
  local r
  _spl_push_master_train_own "$1" "$2/pushes.log" "$4" "$5" && return 0
  r="$(cd "$1" && _spl_land_queue_field "$1" "refs/land-queue/$3-done" range)"
  r="$(_spl_push_master_train_own "$1" <(echo "- $r") "$4" "$5")" || return 1
  echo "$(date -u +%FT%TZ) $r" >>"$2/pushes.log" || return 1
  echo "$r"
}

# _spl_push_master_train_own <worktree> <pushes.log> <sha> <train top> - prints
# `<base>..<top>`, the range the train landed for the queued <sha>: the newest
# line of the lane's pushes.log whose top is on <train top> and is <sha> as
# the train's rebase leaves it (the same author, author date and message; a
# rebase keeps all three). One train lands several lanes and a lane can ride
# twice in one train, so the train's top is never this entry's (R7 r2 W1).
# 1 when no line is this entry's.
_spl_push_master_train_own() {
  local wt="$1" log="$2" sha="$3" ttop="$4" want r t
  want="$(git -C "$wt" log -1 --no-mailmap --format='%an%x1f%ae%x1f%ad%x1f%B' "$sha" 2>/dev/null)" && [[ -n "$want" ]] || return 1
  [[ -r "$log" ]] || return 1
  while read -r _ r; do
    [[ "$r" =~ ^[0-9a-f]{40}[.][.]([0-9a-f]{40})$ ]] || continue
    t="${BASH_REMATCH[1]}"
    git -C "$wt" merge-base --is-ancestor "$t" "$ttop" 2>/dev/null || continue
    [[ "$(git -C "$wt" log -1 --no-mailmap --format='%an%x1f%ae%x1f%ad%x1f%B' "$t" 2>/dev/null)" == "$want" ]] && { echo "$r"; return 0; }
  done < <(tac "$log")
  return 1
}

# _spl_push_master_train_status <state> <worktree> - a QUEUED push read from
# the land queue: queued -> 3 and its place in line. Released: its own
# <seq>-done's `why:` is the verdict. `landed-<top12>` with that train top on
# <remote>/master -> PUSHED <this entry's own top>, range= its own range from
# the lane's pushes.log or the release, 0. `landed-*` with the top not confirmed (a failed
# fetch, a stale <remote>/master, no range yet) -> stays QUEUED, 3:
# never REFUSED for a land it could not see (R7 r2 W2). Any other `why:`
# (sent-back, hand) -> REFUSED, 1.
_spl_push_master_train_status() {
  local state="$1" wt="$2" remote="${PUSH_REMOTE:-origin}" sha seq rows st top own why
  sha="$(sed -n '1s/^QUEUED //p' "$state/status")"; seq="$(sed -n 's/^entry=//p' "$state/status")"
  rows="$(cd "$wt" && _spl_push_master_queue_lib && _spl_land_queue_libs && _spl_land_queue_fetch "$wt" "$remote" && _spl_land_queue_rows "$wt")" ||
    { cat "$state/status"; echo "land queue: cannot read refs/land-queue/* on $remote now"; return 3; }
  st="$(awk -v s="$seq" '$1 == s { print $6 }' <<<"$rows")"
  case "$st" in
    queued)
      cat "$state/status"
      echo "land queue: entry $seq queued, $(awk -v s="$seq" '$6 == "queued" && $1 <= s' <<<"$rows" | wc -l) of $(awk '$6 == "queued"' <<<"$rows" | wc -l) in line; the land train lands it"
      return 3 ;;
    released)
      # This entry's own release says what became of it (`why: landed-<top12>`
      # or `sent-back`), never the lane's newest pushes.log line: that may be
      # another entry of the same lane, landed while this one was sent back.
      why="$(cd "$wt" && _spl_land_queue_field "$wt" "refs/land-queue/$seq-done" why)"
      if [[ "$why" =~ ^landed-([0-9a-f]{12})$ ]]; then
        local t12="${BASH_REMATCH[1]}"
        git -C "$wt" fetch -q "$remote" master 2>/dev/null || echo "land queue: WARN git fetch $remote master failed: $remote/master may be stale"
        top="$(git -C "$wt" rev-parse -q --verify "$t12^{commit}" 2>/dev/null)"
        if ! [[ "$top" =~ ^[0-9a-f]{40}$ ]] || ! git -C "$wt" merge-base --is-ancestor "$top" "$remote/master" 2>/dev/null; then
          cat "$state/status"
          echo "land queue: entry $seq released ($why), but $t12 is not on $remote/master here yet (a failed fetch?): still QUEUED, poll again"
          return 3
        fi
        if ! own="$(_spl_push_master_train_range "$wt" "$state" "$seq" "$sha" "$top")"; then
          cat "$state/status"
          echo "land queue: entry $seq released ($why), but neither $state/pushes.log nor its release has the landed range of ${sha:0:12} yet: still QUEUED, poll again"
          return 3
        fi
        printf 'PUSHED %s\nby=land-train entry %s\nqueued=%s\ntrain=%s\nrange=%s\nfinished=%s\n' "${own#*..}" "$seq" "$sha" "$top" "$own" "$(date -u +%FT%TZ)" >"$state/status.tmp"
        mv -f "$state/status.tmp" "$state/status"; cat "$state/status"; return 0
      fi
      printf 'REFUSED land queue entry %s released (%s), not landed: the land train sent %s back (a reject on its GO task in your inbox): rebase onto %s/master, ask for a delta GO\nqueued=%s\nfinished=%s\n' \
        "$seq" "${why:-no why}" "${sha:0:12}" "$remote" "$sha" "$(date -u +%FT%TZ)" >"$state/status.tmp"
      mv -f "$state/status.tmp" "$state/status"; cat "$state/status"; return 1 ;;
    *) cat "$state/status"; echo "REFUSED land queue entry $seq is ${st:-not on $remote}: no train will land it"; return 1 ;;
  esac
}
