#!/usr/bin/env bash
# paused-seats-free-cron.sh - the standing run of do_spl_paused_seats_free
# (spec 179 3.3.2 and 4.2 step 3, row B5; owner HUM-10: "Pause all agents on
# this discussion. No need to stand by"): the lanes of THIS box whose
# discussion is paused end at a safe point (issue onhold, window closed, id
# retired) or get one PAUSED note; the ones a Resume made live again are
# re-enqueued as fresh lanes. Each run first starts, in the background, the
# Pause click's SIGSTOP watcher for the next 55 s (do_spl_paused_sigstop,
# PAUSED_SIGSTOP_FOR=55, a hub read every PAUSED_SIGSTOP_EVERY=5 s, spec 179
# 3.3.2 step 0, SPL-7186): a paused lane's agent is suspended within seconds,
# not at its next breakpoint. Its own lock (PAUSED_SIGSTOP_LOCK) keeps one
# watcher; PAUSED_SIGSTOP_WATCH=0 turns it off. Every minute from the box user's crontab;
# installed by do_install_box_crons as the row paused-seats-free of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:paused-seats-free`), on
# every box. A cron job reads no profile: the PATH is set here.
#
# Exit: 0 ran (or another run held the lock), 1 the action failed, 2 a refusal
# (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${PAUSED_SEATS_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

lock="${PAUSED_SEATS_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-seats-free.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another paused-seats-free run holds $lock"; exit 0; }
if [ "${PAUSED_SIGSTOP_WATCH:-1}" = 1 ]; then
  slock="${PAUSED_SIGSTOP_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-sigstop.lock}"
  slog="${PAUSED_SIGSTOP_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-sigstop.log}"
  mkdir -p "$(dirname "$slock")" "$(dirname "$slog")"
  (
    exec 9>&- 8>"$slock" </dev/null >>"$slog" 2>&1
    flock -n 8 || exit 0
    cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${PAUSED_SEATS_DRY_RUN:-0}" \
      PAUSED_SIGSTOP_FOR="${PAUSED_SIGSTOP_FOR:-55}" timeout 120 ./run -a do_spl_paused_sigstop 8>&-
  ) &
  say "INFO the SIGSTOP watcher runs in the background (pid $!, log $slog)"
fi
say "START paused-seats-free"
( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${PAUSED_SEATS_DRY_RUN:-0}" timeout 900 ./run -a do_spl_paused_seats_free 9>&- ); rc=$?
say "STOP paused-seats-free rc=$rc"
[ "$rc" = 0 ] || exit 1
