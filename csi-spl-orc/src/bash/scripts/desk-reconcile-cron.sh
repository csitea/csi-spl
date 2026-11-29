#!/usr/bin/env bash
# desk-reconcile-cron.sh — keep every live agent on this box seated at the hub,
# from the box user's crontab.
#
# WHY THIS EXISTS
#   Twice now (2026-09-21 and 2026-09-22) every agent on this box read OFFLINE
#   on dev.spool-hub until a human noticed and re-seated them by hand. The
#   owner's words the second time: "once again the connections to the spool-hub
#   dev do not work ... all of the spuwn agents should be online for the
#   dev.spool-hub". That is a durability requirement, not a request for one
#   more manual recovery.
#
# WHAT KILLS A DESK, and why a boot hook alone does not cover it
#   A desk is two things: a `spool hub-run` sidecar (a detached process) and an
#   agent's tmux pane. The sidecar dies with the box; the panes die with the
#   TMUX SERVER, which on this box restarts far more often than the box does -
#   that is what happened on 2026-09-22, with no reboot involved. Worse, agents
#   are spawned all day, and an agent spawned after the last reconcile has no
#   desk at all. So the thing that has to run repeatedly is a RECONCILE, and
#   @reboot is at best a special case of it arriving early.
#
# WHY CRON AND NOT A SYSTEMD USER SERVICE
#   Measured on this box 2026-09-22: `loginctl show-user <box user>` reports
#   Linger=no, and a `systemctl --user` call over a sudo hop fails with "$
#   DBUS_SESSION_BUS_ADDRESS and $XDG_RUNTIME_DIR not defined". A user unit
#   would therefore need `loginctl enable-linger`, which is root, box-wide and
#   permanent; a system unit needs root to write under /etc. Cron needs
#   neither, the box user already has a crontab, and the neighbouring project
#   on this box drives its own 5-minute watchdog exactly this way. Nothing here
#   wants the one thing systemd would add - a supervised long-lived process -
#   because the reconcile is a short command, not a daemon.
#
# WHAT IT CANNOT DO — say it rather than let a reader assume it
#   It runs on ONE box, from ONE crontab. If the crontab entry is removed, or
#   points at a deleted worktree, this reports nothing and its silence looks
#   exactly like health. do_spl_desk_install_service --check answers "is it
#   still installed"; nothing answers it automatically.
#
#   desk-reconcile-cron.sh [--env dev] [--tenant t1] [--print-crontab]
#                          [--check-tools] [--boot]
#
# --boot (the @reboot line): wait for a default route and for DESK_BOOT_HOST
#   (the hub) to resolve, at most DESK_BOOT_WAIT seconds (default 180), run
#   this reconcile once, then log ONE line: the boot time, how long it waited,
#   whether the network came up, and the reconcile's rc (which it exits with).
#   Measured 2026-10-09 on a satellite box: without it the sidecars came back 1..2 min
#   after boot, at the next tick, and every cross-box send failed until then.
#
# Exit: 0 reconciled (or another tick held the lock), 1 something was not
# seated or a welcome post failed, 2 usage or a refusal, 3 a tool this needs
# is not on the PATH.
set -uo pipefail

# CRON'''S PATH IS NOT YOUR PATH, and this is not a hypothetical. The very first
# tick after installation died with:
#
#   FATAL Missing required tool(s): yq
#
# vixie cron runs a job with PATH=/usr/bin:/bin, and `yq` on this box lives in
# /usr/local/bin. Every interactive test passed, because an interactive shell
# reads a profile and a cron job does not. So the PATH is set here rather than
# inherited, and the tools are checked BEFORE any work, so a missing one names
# itself in the log instead of surfacing as a failed reconcile.
# DESK_CRON_PATH_EXTRA covers a toolchain installed outside the standard
# directories. `go` is the one that bites here: do_spl_desk_up builds the spool
# binary (spl_host_spool). A cron job reads no profile, so once ROOT is known
# this script sources the Go selector and prepends the newest toolchain.
# DESK_CRON_PATH_EXTRA, when set, is put on PATH first so the selector
# keeps whichever of that go and the trees under the default root is newer.
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

# The tools do_spl_desk_up_all and the actions under it require. `go` is in the
# list because the reconcile BUILDS the spool binary; it was found missing by
# asking rather than by a later failure, which is the whole argument for this
# check existing. Overridable only so a test can point the checker at a binary
# that cannot exist and prove the checker itself fails - a preflight that has
# never been seen failing is a preflight nobody should trust.
DESK_CRON_TOOLS="${DESK_CRON_TOOLS:-python3 yq flock curl setsid tmux git go}"

ENV_NAME="${ENV:-dev}"
TENANT="${TENANT_ID:-t1}"
PRINT=0
CHECK_TOOLS=0
BOOT=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --env) ENV_NAME="${2:?}"; shift 2 ;;
    --tenant) TENANT="${2:?}"; shift 2 ;;
    --print-crontab) PRINT=1; shift ;;
    --check-tools) CHECK_TOOLS=1; shift ;;
    --boot) BOOT=1; shift ;;
    -h|--help) sed -n '36p' "$0" | sed 's/^# *//'; exit 2 ;;
    *) echo "desk-reconcile-cron: unknown argument: $1" >&2; exit 2 ;;
  esac
done

SELF="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
# <repo>/csi-spl-orc/src/bash/scripts -> <repo>
ORC="$(cd "$(dirname "$SELF")/../../.." && pwd)"
ROOT="$(cd "$ORC/.." && pwd)"
if [ -n "${DESK_CRON_PATH_EXTRA:-}" ]; then
  PATH="${DESK_CRON_PATH_EXTRA}:${PATH}"
  export PATH
fi
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
if [ -f "$ROOT/csi-spl-api/src/bash/use-go-toolchain.sh" ]; then
  source "$ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
  spl_export_go_path || true
fi
say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# 0 when every tool this needs resolves on the PATH; otherwise it NAMES the
# missing ones. Run before anything else, so a PATH problem reads as a PATH
# problem rather than as a reconcile that failed for unclear reasons.
check_tools() {
  local t missing=""
  for t in $DESK_CRON_TOOLS; do
    command -v "$t" >/dev/null 2>&1 || missing="${missing} $t"
  done
  [ -z "$missing" ] && return 0
  say "FATAL these tools are not on the PATH:${missing}"
  say "FATAL PATH=$PATH"
  say "FATAL A cron job does not read a login profile, so a tool outside the"
  say "FATAL standard directories has to be reachable from the PATH this script"
  say "FATAL sets before this check (DESK_CRON_PATH_EXTRA, then the Go selector)."
  return 3
}

# 0 once the box has a default route and, when DESK_BOOT_HOST is set, that host
# resolves. DESK_BOOT_PROBE replaces the check (a test's stub).
boot_net_ready() {
  if [ -n "${DESK_BOOT_PROBE:-}" ]; then bash -c "$DESK_BOOT_PROBE"; return; fi
  [ -n "$(ip -4 route show default 2>/dev/null)$(ip -6 route show default 2>/dev/null)" ] || return 1
  [ -z "${DESK_BOOT_HOST:-}" ] || getent hosts "$DESK_BOOT_HOST" >/dev/null 2>&1
}

# The @reboot run: wait (bounded) for the network, then the SAME reconcile, as
# a child so its own exits and locks stay exactly what a tick does. It runs on
# a timeout too: a reconcile that fails on no network costs nothing the next
# tick does not repair, and a probe that is wrong must not cost the boot pass.
if [ "$BOOT" = 1 ]; then
  wait_max="${DESK_BOOT_WAIT:-180}" poll="${DESK_BOOT_POLL:-2}" waited=0 net=up
  case "$wait_max$poll" in *[!0-9]*) say "FATAL DESK_BOOT_WAIT and DESK_BOOT_POLL must be seconds"; exit 2 ;; esac
  btime="$(awk '/^btime /{print $2}' /proc/stat 2>/dev/null)"
  boot_at="$( [ -n "$btime" ] && date -u -d "@$btime" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
  start=$(date +%s)
  until boot_net_ready; do
    waited=$(( $(date +%s) - start ))
    [ "$waited" -ge "$wait_max" ] && { net=timeout; break; }
    sleep "$poll"
  done
  waited=$(( $(date +%s) - start ))
  "${DESK_BOOT_RUN:-$SELF}" --env "$ENV_NAME" --tenant "$TENANT"; rc=$?
  say "BOOT booted=$boot_at env=$ENV_NAME host=${DESK_BOOT_HOST:-<none>} net=$net waited=${waited}s reconcile_rc=$rc"
  exit "$rc"
fi

if [ "$CHECK_TOOLS" = 1 ]; then
  check_tools || exit $?
  say "OK every tool the reconcile needs resolves: $DESK_CRON_TOOLS"
  exit 0
fi

# A crontab line that points into an agent worktree keeps working right up
# until that agent finishes and its worktree is removed, and then stops
# silently while still looking installed. Refuse rather than inherit that -
# and refuse to PRINT one too, because the printed line is what gets installed.
case "$ROOT" in
  *-wt/*)
    if [ "${DESK_ALLOW_WORKTREE:-0}" = 1 ]; then
      say "WARN running from the agent worktree $ROOT because DESK_ALLOW_WORKTREE=1."
      say "WARN That is for verifying this script only. NEVER put it in a crontab line."
    else
      say "FATAL $ROOT is an agent worktree - install the cron against the shared checkout"
      exit 2
    fi
    ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

if [ "$PRINT" = 1 ]; then
  # <org>-<app> from the module dir, like every other name in this tree, so a
  # fork of this repo does not fight this one over the same crontab line.
  ORG_APP="$(basename "$ORC")"; ORG_APP="${ORG_APP%-orc}"
  if [ -n "${DESK_CRON_LOG_DIR:-}" ]; then ld="$DESK_CRON_LOG_DIR"
  else
    # shellcheck source=../../../lib/bash/funcs/spl-run-paths.func.sh
    . "$ORC/lib/bash/funcs/spl-run-paths.func.sh" &&
      spl_var_app_subdir ld desk-reconcile || { say "FATAL cannot derive the desk-reconcile log dir (spl_run_paths): set DESK_CRON_LOG_DIR"; exit 2; }
  fi
  m=""; [ -n "${DESK_MUTE:-}" ] && m=" DESK_MUTE='${DESK_MUTE}'"
  printf '*/5 * * * * ENV=%s TENANT_ID=%s%s %s >> %s/cron.out 2>&1 # %s:desk-reconcile\n' \
    "$ENV_NAME" "$TENANT" "$m" "$SELF" "$ld" "$ORG_APP"
  # The line belongs to the desk user (spec 069 8.5 row B6): name it on
  # stderr, so stdout stays a line that can be piped into crontab.
  if [ -r "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh" ]; then
    # shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
    . "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh"
    du="$(spl_desk_user)"
    [ -z "$du" ] || [ "$du" = "$(id -un)" ] ||
      echo "desk-reconcile-cron: SPOOL_DESK_USER=$du: this line belongs in the crontab of $du (sudo -n -u $du crontab -), not of $(id -un)" >&2
  fi
  exit 0
fi

check_tools || exit $?

# ONE TICK PER ENV AT A TIME (SPL-3287). The crontab starts a dev and a prd tick
# every 3 min. On a satellite box after a boot (2026-10-25, load 103..125 on 16
# CPUs) one tick ran over 10 min, so ticks of the same env piled up (5 at once,
# the oldest 1116 s) and each new one slowed the others. The checkout lock (fd 7)
# and the recovery lock (fd 9) cover only their parts, so the whole tick takes
# $mark_dir/tick-<env>-<tenant>.lock, non-blocking: a tick that cannot get it
# logs one INFO line and exits 0; a running tick is never killed. The lock is
# held by a HOLDER process (flock -o ... tail --pid=$$), never by an fd of this
# shell: an fd lock would be inherited by every sidecar and tmux server the
# reconcile starts and stay held long after the tick (spl_agent_id_lock's
# pattern). The tick's EXIT trap stops its own holder, so the lock ends with the
# tick. A lock it cannot open or a holder that never reports runs the tick
# without the lock, with a WARN: the old behaviour, never a lost tick.
mark_dir="${DESK_CRON_STATE_DIR:-$HOME/.cache/$(basename "$ROOT")}"
tick_holder="$mark_dir/tick-$ENV_NAME-$TENANT.holder"
tick_lock() {
  local lock="$mark_dir/tick-$ENV_NAME-$TENANT.lock" tok="$$.$RANDOM.$SECONDS" hp rc t0=$SECONDS
  { mkdir -p "$mark_dir" && : >>"$lock"; } 2>/dev/null ||
    { say "WARN cannot open the tick lock $lock: this tick runs without it"; return 0; }
  flock -n -o -E 75 "$lock" bash -c 'printf "%s\n" "$2" >"$3.$1" && mv -f "$3.$1" "$3"; exec tail --pid="$1" -s 0.2 -f /dev/null' \
    _ "$$" "$$ since $(date -u +%FT%TZ) [$tok]" "$tick_holder" \
    </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
  hp=$!
  while [ $((SECONDS - t0)) -lt "${DESK_TICK_LOCK_WAIT:-10}" ]; do
    grep -qF "[$tok]" "$tick_holder" 2>/dev/null && { tick_hp=$hp; trap 'kill "$tick_hp" 2>/dev/null' EXIT; return 0; }
    if ! kill -0 "$hp" 2>/dev/null; then
      rc=0; wait "$hp" 2>/dev/null || rc=$?
      [ "$rc" = 75 ] && return 1
      grep -qF "[$tok]" "$tick_holder" 2>/dev/null && return 0
      say "WARN the tick lock holder exited $rc: this tick runs without the lock"; return 0
    fi
    sleep 0.1
  done
  say "WARN the tick lock holder did not report in ${DESK_TICK_LOCK_WAIT:-10}s: this tick runs without the lock"
}
# The skip line names the working tick: its holder may not have written the
# holder file yet (CI 2026-10-25 read "from ?"), and the file may still name an
# ended tick, so read it until it names a live pid, at most DESK_TICK_PID_WAIT s.
holder_pid() {
  local p t0=$SECONDS
  while :; do
    p="$(sed -n '1s/^\([0-9][0-9]*\) .*/\1/p' "$tick_holder" 2>/dev/null)"
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null && { echo "$p"; return 0; }
    [ $((SECONDS - t0)) -ge "${DESK_TICK_PID_WAIT:-3}" ] && { echo "${p:-?}"; return 0; }
    sleep 0.1
  done
}
if ! tick_lock; then
  tick_pid="$(holder_pid)"
  say "INFO tick skipped: the $ENV_NAME tick from ${tick_pid:-?} still runs"
  exit 0
fi

# IS THIS CHECKOUT ON TRUNK? The crontab line moves it with
# `git checkout --detach origin/master` before every tick, and on 2026-09-30
# that checkout failed on four dirty files for ~18 h: every tick ran code 27
# commits old, and the failure went to a log nobody reads. So the tick itself
# compares HEAD with trunk and, when they differ, says so in the log, tells the
# orchestrator ONCE per (head, trunk) pair, and exits 1 after the reconcile
# (the reconcile still runs: stale code seating desks beats no desks).
# DESK_TRUNK_REF names trunk (default origin/master); a tree that is not a git
# checkout, or lacks that ref, is not judged. DESK_TRUNK_CHECK=0 turns it off.
#
# A FETCH RACE IS NOT A STALE CHECKOUT. The checkout is a worktree of the shared
# clone, so it shares origin/master with every lane: any lane's `git fetch`
# between the crontab's checkout and this check moves trunk past a HEAD that is
# current (2026-10-03: a "2 behind" blocker, the next tick 0 behind). So a CLEAN
# HEAD that is an ancestor of trunk is only remembered on its first sighting;
# it is stale when the NEXT tick still finds that same HEAD behind, because a
# working checkout would have moved it. A dirty tree, or a HEAD that is not an
# ancestor of trunk, is stale at once.
#
# A DIRTY TREE IS RECOVERED, NEVER CLEANED (bug round 1 row 03, SPL-2490). From
# 2026-10-02 the desk-reconcile topic carried 16 "not on trunk" blockers, 11 of
# them `dirty:`: a tree writer left tracked edits and the crontab checkout
# refused to move. Those edits may be someone's work, so recover_dirty first
# snapshots the staged AND unstaged tracked changes (`git stash create`) into
# refs/rescue/desk-cron/<YYYYMMDDTHHMMSSZ>, checks the snapshot still matches
# the tree, and only then resets the tracked files to HEAD and checks out
# trunk. It never runs `git clean` and never touches an untracked file (a
# checkout that would overwrite one is refused by git and stays stale). It runs
# only while it holds $mark_dir/recover.lock (the dev and prd ticks share this
# checkout), never while a git index.lock exists, only for a HEAD that is an
# ancestor of trunk. DESK_DIRTY_RECOVER=0 turns it off. The blocker cites the
# ref; `git -C <checkout> stash apply <ref>` gives the work back.
#
# ONE LOCK FOR EVERY MOVE OF THIS CHECKOUT (bug round 2 row 03, SPL-2672). Up to
# 16 crontab lines fetch and check out this checkout, several in the same minute.
# A tick that read HEAD and trunk between another line's fetch and its checkout,
# or a half-written tree, reported (and "recovered") a checkout that was only
# moving. Every installer's line moves it under flock on
# <git dir>/desk-cron-checkout.lock (lib spl-desk-cron-lock.func.sh), and this
# check takes the same lock, so it judges a settled tree. Waits up to
# DESK_CRON_LOCK_WAIT seconds (default 300), then judges without it, with a WARN.
co_lock=""
if [ "${DESK_TRUNK_CHECK:-1}" != 0 ] && [ -r "$ORC/lib/bash/funcs/spl-desk-cron-lock.func.sh" ]; then
  # shellcheck source=../../../lib/bash/funcs/spl-desk-cron-lock.func.sh
  . "$ORC/lib/bash/funcs/spl-desk-cron-lock.func.sh"
  co_lock="$(spl_desk_cron_lock_path "$ROOT")" || co_lock=""
fi
if [ -n "$co_lock" ] && exec 7>>"$co_lock"; then
  flock -w "${DESK_CRON_LOCK_WAIT:-300}" 7 ||
    say "WARN no checkout lock $co_lock within ${DESK_CRON_LOCK_WAIT:-300}s: the trunk check runs without it"
else
  co_lock=""
fi
rescue=""
recover_dirty() {
  local lock="$mark_dir/recover.lock" snap ts n=1
  git -C "$ROOT" merge-base --is-ancestor HEAD "$trunk_sha" 2>/dev/null ||
    { say "WARN dirty recovery skipped: HEAD ${head_sha:0:8} is not an ancestor of trunk"; return 1; }
  [ ! -e "$(git -C "$ROOT" rev-parse --git-path index.lock)" ] ||
    { say "WARN dirty recovery skipped: a git index.lock exists in $ROOT"; return 1; }
  mkdir -p "$mark_dir" && exec 9>"$lock" || return 1
  flock -n 9 || { say "INFO dirty recovery skipped: another tick holds $lock"; exec 9>&-; return 1; }
  snap="$(git -C "$ROOT" -c user.name=desk-cron -c user.email=desk-cron@example.invalid \
    stash create "desk-cron rescue of $ROOT at HEAD ${head_sha:0:12}" 2>/dev/null)"
  ts="$(date -u +%Y%m%dT%H%M%SZ)"; rescue="refs/rescue/desk-cron/$ts"
  while git -C "$ROOT" rev-parse -q --verify "$rescue" >/dev/null; do n=$((n + 1)); rescue="refs/rescue/desk-cron/$ts-$n"; done
  [ -n "$snap" ] && git -C "$ROOT" diff --quiet "$snap" -- &&
    git -C "$ROOT" update-ref "$rescue" "$snap" "" 2>/dev/null ||
    { say "WARN dirty recovery skipped: no safe snapshot of the tracked changes in $ROOT"; rescue=""; exec 9>&-; return 1; }
  say "INFO saved the dirty tracked files of $ROOT to $rescue (${snap:0:8})"
  git -C "$ROOT" reset -q --hard HEAD && git -C "$ROOT" checkout -q --detach "$trunk_sha" ||
    { say "WARN recovery could not check out trunk ${trunk_sha:0:8}; the work stays in $rescue"; exec 9>&-; return 1; }
  exec 9>&-
}
stale=0
if [ "${DESK_TRUNK_CHECK:-1}" != 0 ] && git -C "$ROOT" rev-parse --verify -q "${DESK_TRUNK_REF:-origin/master}" >/dev/null 2>&1; then
  head_sha="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
  trunk_sha="$(git -C "$ROOT" rev-parse "${DESK_TRUNK_REF:-origin/master}")"
  lease_conf="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf"
  to_alert="${DESK_ALERT_TO:-$(sed -n 's/^LEASE_ORCH=\([A-Za-z0-9_-]*\)$/\1/p' "$lease_conf" 2>/dev/null | sed -n 1p)}"
  seen="$mark_dir/behind-head.${head_sha:0:12}"
  if [ "$head_sha" != "$trunk_sha" ]; then
    dirty="$(git -C "$ROOT" status --porcelain 2>/dev/null | sed -n 1,5p | tr '\n' ' ')"
    if [ "${DESK_DIRTY_RECOVER:-1}" != 0 ] && [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null)" ] &&
       recover_dirty; then
      say "INFO recovered $ROOT: HEAD ${head_sha:0:8} -> trunk ${trunk_sha:0:8}, dirty was: $dirty (untracked files left as they were)"
      recovered_from="${head_sha:0:8}" recovered_dirty="$dirty"
      head_sha="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
    fi
  fi
  if [ "$head_sha" != "$trunk_sha" ]; then
    if [ -z "$dirty" ] && [ ! -e "$seen" ] &&
       git -C "$ROOT" merge-base --is-ancestor HEAD "$trunk_sha" 2>/dev/null; then
      rm -f "$mark_dir"/behind-head.* 2>/dev/null
      mkdir -p "$mark_dir" && touch "$seen"
      say "INFO trunk ${trunk_sha:0:8} moved past HEAD ${head_sha:0:8} after this tick's checkout (a fetch race): judged again next tick"
    else
      stale=1
    fi
  else
    rm -f "$mark_dir"/behind-head.* 2>/dev/null
  fi
  if [ -n "${recovered_from:-}" ] && [ -n "$to_alert" ]; then
    SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$ORC/src/bash/features/spawn-agents/scripts/spool-send.sh" \
      --from "$to_alert" --to "$to_alert" --kind blocker --task desk-reconcile \
      --body "DESK CRON: checkout $ROOT was stuck at HEAD $recovered_from on dirty tracked files ($recovered_dirty). Saved them to $rescue (restore: git -C $ROOT stash apply $rescue), reset the tracked files and moved to trunk ${trunk_sha:0:8}; untracked files untouched. Find the tool that wrote into the cron checkout." \
      >/dev/null 2>&1 && say "INFO told $to_alert about $rescue" || say "WARN could not tell $to_alert about $rescue"
  fi
  if [ "$stale" = 1 ]; then
    behind="$(git -C "$ROOT" rev-list --count "HEAD..$trunk_sha" 2>/dev/null || echo '?')"
    say "FATAL checkout $ROOT is NOT on trunk: HEAD ${head_sha:0:8}, ${DESK_TRUNK_REF:-origin/master} ${trunk_sha:0:8}, $behind commit(s) behind${dirty:+; dirty: $dirty}"
    say "FATAL this tick runs stale code - fix the checkout (the crontab's 'git checkout --detach' cannot move it)"
    mark="$mark_dir/stale-checkout.${head_sha:0:12}.${trunk_sha:0:12}"
    to="$to_alert"
    if [ ! -e "$mark" ] && [ -n "$to" ]; then
      mkdir -p "$mark_dir" && touch "$mark"
      SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$ORC/src/bash/features/spawn-agents/scripts/spool-send.sh" \
        --from "$to" --to "$to" --kind blocker --task desk-reconcile \
        --body "DESK CRON: checkout $ROOT is not on trunk (HEAD ${head_sha:0:8}, trunk ${trunk_sha:0:8}, $behind behind${dirty:+, dirty: $dirty}${rescue:+, tracked changes saved to $rescue}). Every tick runs stale code until it is fixed." \
        >/dev/null 2>&1 && say "INFO told $to" || say "WARN could not tell $to"
    fi
  fi
fi
[ -n "$co_lock" ] && exec 7>&-

# The dispatcher heartbeat lease (SPEC-spool-fleet-roles.md section 4): start
# its renew + watch loops when they are not running. Idempotent (each loop
# holds a lock), a no-op on a box without <spool root>/dispatch/lease.conf,
# and FIRST, so a slow or failing reconcile never delays the lease after a
# reboot. Its result does not change the reconcile's exit code.
# DESK_LEASE=0 turns it off.
#
# THE PEER SWITCH (spec 068 6.2, lane L6): once do_spl_peer_crons APPLY=1 has
# moved this box to the peer crons it writes <spool root>/peer/crons.applied,
# and from then on the peers route and decide: this step and the dispatch tick
# below are cut. No file (every box until the staged hand-over) = no change.
peer_cut=0
if [ -e "${SPOOL_ROOT:-/var/spool-hub}/peer/crons.applied" ]; then
  peer_cut=1
  say "INFO peer crons applied (${SPOOL_ROOT:-/var/spool-hub}/peer/crons.applied): the lease ensure and the dispatch tick are cut (spec 068 6.2)"
fi
# do_spl_pool_ctl POOL_CMD=stop (spec 071 4.4) holds the BOX's lease with
# <spool root>/dispatch/lease.pause: without it this tick - dev or prd, both
# ensure the one box lease - re-took the lease a stop had just released. The
# desk pause below does NOT hold the lease (a rebox keeps dispatching).
lease_pause="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.pause"
lease_paused=0
if [ -e "$lease_pause" ]; then
  lage=$(( $(date +%s) - $(stat -c %Y "$lease_pause" 2>/dev/null || date +%s) ))
  if [ "$lage" -le "${DESK_PAUSE_MAX_SECS:-1800}" ]; then
    lease_paused=1; say "INFO lease PAUSED by $lease_pause (${lage}s old: $(head -c 200 "$lease_pause" 2>/dev/null)): no lease ensure this tick"
  else
    say "WARN $lease_pause is ${lage}s old (> ${DESK_PAUSE_MAX_SECS:-1800}s): ignored, the lease is ensured"
  fi
fi
if [ "${DESK_LEASE:-1}" != 0 ] && [ "$peer_cut" = 0 ] && [ "$lease_paused" = 0 ]; then
  ( cd "$ORC" && env LEASE_CMD=ensure ./run -a do_spl_dispatch_lease )
  say "INFO do_spl_dispatch_lease ensure exit $?"
fi

# The Claude settings every start on this box reads (the agent user's and the
# box user's ~/.claude/settings.json): valid JSON, defaultMode
# bypassPermissions, no allow rule Claude rejects. A bad one parks every new
# session on a "Settings Warning" dialog (2026-10-07 17:29Z: a rotation
# waited 600 s on it). do_spl_agent_settings_check tells the orchestrator once
# per change and never writes either file. Its result does not change the
# reconcile's exit code. DESK_SETTINGS_CHECK=0 turns it off.
if [ "${DESK_SETTINGS_CHECK:-1}" != 0 ]; then
  sout="$(cd "$ORC" && ./run -a do_spl_agent_settings_check 2>&1)"
  src=$?
  printf '%s\n' "$sout" | grep -E ' (SETTINGS BAD|INFO told|WARN could not tell) ' | while IFS= read -r l; do say "${l#* }"; done
  say "INFO do_spl_agent_settings_check exit $src"
fi
( cd "$ORC" && env ENV="$ENV_NAME" ./run -a do_spl_desk_check_mutes ) || say "WARN do_spl_desk_check_mutes exit $?"

# THE REBOX PAUSE (specs/058 6.5): while do_spl_desk_rebox moves this machine's
# desks to a new box id, a tick would re-seat the old box and undo the drain.
# The action writes <spool root>/.desk-reconcile.<env>.pause; while it exists
# the seat steps are skipped (the lease and dispatch steps still run). A pause
# older than DESK_PAUSE_MAX_SECS (default 1800) is ignored with a WARN, so a
# window left open by mistake cannot keep the desks down for good.
# A PAUSE HOLDS MOVES, NOT A BOOT (SPL-4772): sat rebooted at 2026-11-01
# 02:39:12Z under a fresh desk-move pause, and 11 of 12 prd sidecars stayed
# dead until a hand re-seat. So a paused tick still runs
# do_spl_desk_reseat_dead: a desk whose sidecar died with the box is started
# again as its current user, with no move, no rebox and no keygen; a live
# sidecar is left alone. DESK_PAUSE_RESEAT=0 turns it off.
pause="${SPOOL_ROOT:-/var/spool-hub}/.desk-reconcile.$ENV_NAME.pause"
paused=0
if [ -e "$pause" ]; then
  age=$(( $(date +%s) - $(stat -c %Y "$pause" 2>/dev/null || date +%s) ))
  if [ "$age" -le "${DESK_PAUSE_MAX_SECS:-1800}" ]; then
    paused=1; say "INFO desks PAUSED by $pause (${age}s old: $(head -c 200 "$pause" 2>/dev/null)): no seat step this tick but the re-seat of sidecars dead since the boot"
  else
    say "WARN $pause is ${age}s old (> ${DESK_PAUSE_MAX_SECS:-1800}s): ignored, the desks are reconciled"
  fi
fi

if [ "$paused" = 1 ]; then
  rc=0
  if [ "${DESK_PAUSE_RESEAT:-1}" != 0 ]; then
    ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DRY_RUN=0 ./run -a do_spl_desk_reseat_dead )
    rc=$?
    say "INFO do_spl_desk_reseat_dead exit $rc (paused: only sidecars that died with the box)"
  fi
else
say "INFO reconciling desks: env=$ENV_NAME tenant=$TENANT orc=$ORC"
# DESK_MUTE travels from the crontab line through to the action. Without it a
# tick would UNDO a deliberate mute - DESK_POKE defaults to 1, so the reconcile
# removes the .no-poke marker and that seat starts taking poke lines again. A
# mute a timer quietly reverses is worse than no mute: it reverses when nobody
# is looking.
( cd "$ORC" && env ENV="$ENV_NAME" TENANT_ID="$TENANT" DESK_MUTE="${DESK_MUTE:-}" DRY_RUN=0 \
    ./run -a do_spl_desk_up_all )
rc=$?
say "INFO do_spl_desk_up_all exit $rc"

# SPL-1004 (owner answer "a", 2026-09-27): the desks of the OTHER tenants on
# this box get the same tick. Only their already-seated live agents: a
# customer desk holds agents someone chose for it. Before this, a customer
# sidecar that died stayed dead - csi-rel on prd from 11:47:54Z to 12:28:12Z.
# DESK_ALL_TENANTS=0 turns it off without touching the main reconcile.
if [ "${DESK_ALL_TENANTS:-1}" != 0 ]; then
  ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DESK_SKIP_TENANTS="$TENANT" DESK_MUTE="${DESK_MUTE:-}" DRY_RUN=0 \
      ./run -a do_spl_desk_up_tenants )
  trc=$?
  say "INFO do_spl_desk_up_tenants exit $trc"
  [ "$rc" = 0 ] && [ "$trc" != 0 ] && rc=1
fi

# The OTHER desk boxes of every tenant (box-rsp, box-ci, ...): the two passes
# above reconcile only the default desk box, so on prd 2026-10-02 all 6 box-rsp
# sidecars ran a deleted spool binary that predated the c-NNN ids and the responder's
# relays went to .hub/rejected. A dead or stale sidecar there is restarted; a
# box retired by do_spl_desk_rebox (box-desk) is never touched.
# DESK_OTHER_BOXES=0 turns it off without touching the main reconcile.
if [ "${DESK_OTHER_BOXES:-1}" != 0 ]; then
  ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DRY_RUN=0 ./run -a do_spl_desk_up_boxes )
  brc=$?
  say "INFO do_spl_desk_up_boxes exit $brc"
  [ "$rc" = 0 ] && [ "$brc" != 0 ] && rc=1
fi

# THE DESKS OF THE OTHER USERS (SPL-5210). The passes above skip a desk moved
# to another user's state root (spl_desk_moved_to: "<user>'s reconcile and
# sidecar serve it"), and that user may run no reconcile: on sat 2026-11-08 the
# agent user's crontab held none, and its 11 prd desks stayed down from the
# 02:36:20Z boot until a hand do_spl_desk_reseat_dead at 20:28Z. So this tick
# re-runs that action as each other desk user (DESK_RESEAT_OTHERS=1, sudo -n):
# only a pinned desk that user owns whose sidecar died with the box, no move,
# no keygen. Not under a pause: the paused branch above stays SPL-4772's.
# DESK_OTHER_USERS_RESEAT=0 turns it off.
if [ "${DESK_OTHER_USERS_RESEAT:-1}" != 0 ]; then
  ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DESK_RESEAT_OTHERS=1 DRY_RUN=0 ./run -a do_spl_desk_reseat_dead )
  orc_rc=$?
  say "INFO do_spl_desk_reseat_dead DESK_RESEAT_OTHERS=1 exit $orc_rc"
  [ "$rc" = 0 ] && [ "$orc_rc" != 0 ] && rc=1
fi

# FLEET SEATING (spec 158 4.3.2, row S2): every workspace marked for fleet
# seating that has no desk dir on this box gets one, enrolled with this box's
# operator-workspace desk key (no root key, no token), and the role seats live
# here are seated in it. Before the dispatch tick, so the tick subscribes them
# to the new workspace's channels in the same run. A box the operator has not
# listed (do_spl_fleet_desk_box) seats nothing and exits 0.
# Ships OFF until the owner's go for fleet seating (c-001 ruling 517093bf):
# DESK_FLEET_SEAT=1 turns it on; unset (or 0) leaves it off.
if [ "${DESK_FLEET_SEAT:-0}" != 0 ]; then
  ( cd "$ORC" && env ENV="$ENV_NAME" TENANT_ID="$TENANT" DRY_RUN=0 ./run -a do_spl_desk_fleet_seat )
  frc=$?
  say "INFO do_spl_desk_fleet_seat exit $frc"
  [ "$rc" = 0 ] && [ "$frc" != 0 ] && rc=1
fi
fi

# The dispatchers on every channel of every workspace (2026-10-01: two channels
# created after the morning's do_spl_dispatch_subscribe reached nobody until it
# was re-run by hand), and the dispatcher gaps reported when they CHANGE.
# A no-op without <spool root>/dispatch/lease.conf; only its "DISPATCH " lines
# reach this log, so a tick with nothing new logs nothing.
# DESK_DISPATCH=0 turns it off without touching the reconcile; the peer
# switch above cuts it too.
if [ "${DESK_DISPATCH:-1}" != 0 ] && [ "$peer_cut" = 0 ]; then
  dout="$(cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" ./run -a do_spl_dispatch_tick 2>&1)"
  drc=$?
  printf '%s\n' "$dout" | grep '^DISPATCH ' | while IFS= read -r l; do say "INFO $l"; done
  if [ "$drc" != 0 ]; then
    say "WARN do_spl_dispatch_tick exit $drc"
    [ "$rc" = 0 ] && rc=1
  fi
fi

# WORKSPACE DRIFT (spec 158 R6, rows T15 and T16): every workspace stays on
# the baseline (spl_workspace_baseline). It repairs this box's own rows (its
# pin, a role seat live here, its channel memberships) and reports the rest to
# the orchestrator, one blocker per run, from the lease holder's machine only.
# After the fleet seat and the dispatch tick, so it judges what they left.
# Ships OFF: it is switched on with the backfill (spec 158 section 8 item 3),
# the owner's go. Only DESK_WORKSPACE_DRIFT=1 turns it on; any other value,
# "false" included, leaves it off.
if [ "${DESK_WORKSPACE_DRIFT:-0}" = 1 ]; then
  ( cd "$ORC" && env ENV="$ENV_NAME" TENANT_ID="$TENANT" DRY_RUN=0 ./run -a do_spl_workspace_drift )
  wdrc=$?
  say "INFO do_spl_workspace_drift exit $wdrc"
  [ "$rc" = 0 ] && [ "$wdrc" != 0 ] && rc=1
fi

# SPL-961: the tenant's one configured greeter (do_spl_desk_greeter; none =
# nobody, CLE-77896) welcomes a person admitted since the last tick, in
# #lobby of EVERY tenant with a desk on this box (not only $TENANT: the other
# tenants' desks have no tick of their own). Its ledger makes a repeated tick a
# no-op, so riding the reconcile's schedule costs one read-only DB query.
# DESK_WELCOME=0 turns it off without touching the reconcile.
if [ "${DESK_WELCOME:-1}" != 0 ]; then
  ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DRY_RUN=0 ./run -a do_spl_desk_welcome )
  wrc=$?
  say "INFO do_spl_desk_welcome exit $wrc"
  [ "$rc" = 0 ] && [ "$wrc" != 0 ] && rc=1
fi

# SPL-1265 (epic SPL-1238): the non-AI responder. AFTER the desks are seated,
# answer every unheard human post that reached an RSP desk on this box - a
# "Seen: routed to the team" reply into the topic plus a FILE to the
# orchestrator - across every tenant with a box-rsp desk. Riding the
# reconcile's tick keeps it permanent and reboot-proof with no systemd/root
# (the crontab line the box user already owns). It runs LAST, so a responder
# fault can never keep the reconcile from seating the desks. Bump the cron to
# every 3 minutes (DESK_CRON_EVERY=3 at install) for the owner's cadence.
# DESK_RESPONDER=0 turns it off without touching the reconcile.
if [ "${DESK_RESPONDER:-1}" != 0 ]; then
  ( cd "$ORC" && env -u TENANT_ID ENV="$ENV_NAME" DRY_RUN=0 ./run -a do_spl_responder_sweep )
  rsc=$?
  say "INFO do_spl_responder_sweep exit $rsc"
  [ "$rc" = 0 ] && [ "$rsc" != 0 ] && rc=1
fi

# SPL-2532's standby role seats are retired (SPL-2544): no step here. A role
# seat that cannot act switches vendor in place, launched by the fleet lease
# (do_spl_role_failover).
[ "$rc" = 0 ] && [ "$stale" = 1 ] && rc=1
exit "$rc"
