#!/usr/bin/env bash
# prune-go-build-cache-cron.sh - prune Go build caches from the box user's
# crontab, every 5 min. Installed by do_setup_go_cache_prune_cron as ONE line
# tagged `# <org>-<app>:go-cache-prune`, the same way as the box-stats line.
#
# The action decides, per cache. GO_CACHE_GATE=1 prunes every cache on the
# hourly tick (minute 0), and on any other tick each cache whose OWN
# filesystem is at or over GO_CACHE_PRUNE_AT_PCT (default 85). The default
# users include the CI runner user (GH_RUNNER_USER) when it exists, so a
# runner cache on / is pruned even when the agents' caches sit on another
# filesystem. cron.out gets one CACHE line per cache and a WARN for any user
# whose cache cannot be read, after one timestamped START line per run.
#
# After the prune, whatever its result, the same tick builds the two programs
# of this checkout that git does not carry, when their sources changed
# (do_spl_box_programs_build, SPL-9839): this line runs from the checkout that
# git alone moves, and a long build here delays only the next prune. Its lines
# go to the same cron.out; it never changes the exit code.
#
#   prune-go-build-cache-cron.sh
#
# Exit: 0 pruned or nothing to do, 1 the prune failed, 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/go/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

SELF="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ORC="$(cd "$SELF/../../.." && pwd)"
case "$ORC" in
  *-wt/*)
    [ "${GO_CACHE_CRON_ALLOW_WORKTREE:-0}" = 1 ] ||
      { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

# shellcheck source=../../../lib/bash/funcs/spl-run-paths.func.sh
declare -F spl_run_paths >/dev/null || source "$ORC/lib/bash/funcs/spl-run-paths.func.sh"
[ -n "${GO_CACHE_LOG_DIR:-}" ] || { spl_run_paths && [ -n "${SPL_VAR_APP_DIR:-}" ]; } ||
  { say "FATAL cannot derive the go cache prune lock dir (no tree for spl_run_paths): set GO_CACHE_LOG_DIR"; exit 2; }
lockdir="${GO_CACHE_LOG_DIR:-$SPL_VAR_APP_DIR/go-cache-prune}"
mkdir -p "$lockdir" 2>/dev/null || true

say "START go build cache prune pid=$$"
( cd "$ORC" && DRY_RUN=0 GO_CACHE_GATE=1 GO_CACHE_LOCK_FILE="$lockdir/prune.lock" ./run -a do_prune_go_build_cache )
rc=$?
( cd "$ORC" && DRY_RUN=0 ./run -a do_spl_box_programs_build ) || say "WARN the build of the checkout's programs could not run"
[ "$rc" = 0 ] || { say "FAIL go build cache prune rc=$rc"; exit 1; }
