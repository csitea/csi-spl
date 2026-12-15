#!/usr/bin/env bash
# lane-mem-scope.sh: start one lane's CLI in its own memory-limited systemd
# scope (SPL-8044, spec 071 section 11). The launch line of a spawn or a
# restore runs it AS THE AGENT USER, after the user hop, right before the
# harness; the values come from lib/lane-mem.inc.sh (spool_lane_mem_prefix).
#
# Usage: lane-mem-scope.sh ID HIGH MAX SWAP FLEET -- CMD [ARG...]
#
#   1. the limit needs the agent user's own systemd manager with the memory
#      controller delegated to it. The user hop (`su -`) opens a logind
#      session, so a scope made by the box user before it would be left at
#      once; the agent user's manager is the one place the lane stays in.
#   2. the parent slice spl-lanes.slice (all lanes of this agent user) gets
#      MemoryMax=FLEET, so the lanes together leave the rest of the box to
#      sshd, journald and tmux. It is set after the probe scope, which
#      starts the slice; a refusal is a WARN and the lane keeps its own limit.
#   3. CMD runs as `systemd-run --user --scope --slice=spl-lanes.slice
#      --unit=spl-lane-<ID>-<pid> -p MemoryHigh=HIGH -p MemoryMax=MAX
#      -p MemorySwapMax=SWAP`. A scope runs CMD in this very process (exec),
#      so the tty, the pane and its resize signals are the same as without.
#
# Where 1 is missing (no systemd-run, no user manager, as with sudo -u -i,
# no memory controller delegated) or a probe scope is refused: a WARN on
# stderr and in <spool root>/<ID>/lifetime/journal.log, and CMD runs with no
# limit. A lane that does not start is worse than a lane with no limit.
#
# Env: LANE_MEM_CGROUP_ROOT (/sys/fs/cgroup).
# Test: tests/test-lane-mem.sh
set -uo pipefail
{ [ "$#" -ge 7 ] && [ "$6" = -- ]; } || { echo "usage: lane-mem-scope.sh ID HIGH MAX SWAP FLEET -- CMD [ARG...]" >&2; exit 2; }
ID="$1" HIGH="$2" MAX="$3" SWAP="$4" FLEET="$5"
shift 6
SLICE=spl-lanes.slice

warn() {  # WHY CMD...
  local j="${SPOOL_ROOT:-/var/spool-hub}/${ID}/lifetime/journal.log" line
  line="lane-mem-scope: WARN ${ID}: $1 -- the lane runs with NO memory limit (SPL-8044)"
  echo "$line" >&2
  [ -w "${j%/*}" ] && printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$line" >>"$j" 2>/dev/null
  shift
  exec "$@"
}

{ command -v systemd-run >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1; } ||
  warn "no systemd-run" "$@"
timeout 5 systemctl --user show -P Version >/dev/null 2>&1 ||
  warn "no systemd user manager for $(id -un) (XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-unset})" "$@"
uid="$(id -u)"
ctl="${LANE_MEM_CGROUP_ROOT:-/sys/fs/cgroup}/user.slice/user-${uid}.slice/user@${uid}.service/cgroup.controllers"
grep -qw memory "$ctl" 2>/dev/null ||
  warn "the memory controller is not delegated to user@${uid}.service (${ctl})" "$@"

run=(systemd-run --user --scope --quiet --collect "--slice=${SLICE}"
     -p "MemoryHigh=${HIGH}" -p "MemoryMax=${MAX}" -p "MemorySwapMax=${SWAP}")
timeout 10 "${run[@]}" -- true >/dev/null 2>&1 ||
  warn "systemd-run refused a probe scope (${run[*]})" "$@"
timeout 5 systemctl --user set-property --runtime "$SLICE" "MemoryMax=${FLEET}" >/dev/null 2>&1 ||
  echo "lane-mem-scope: WARN ${ID}: ${SLICE} MemoryMax=${FLEET} not set; the lane keeps its own limit" >&2
run+=("--unit=spl-lane-${ID}-$$" --)
exec "${run[@]}" "$@"
