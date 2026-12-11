#!/usr/bin/env bash
# agent-model-audit-cron.sh — run do_spl_agent_model_audit once a day from
# the box user's crontab (spec 184 section 11, SPL-7759): ONE #alerts line
# when an agent CLI's login changed account, or a seat ran a model the cnf
# does not name. Installed by do_install_box_crons as the manifest row
# agent-model-audit (cnf/box-crons/box-crons.manifest), tagged
# `# csi-spl:box-cron:agent-model-audit`. Every box runs it for itself.
#
#   agent-model-audit-cron.sh [--check-tools]
#
# Exit: 0 ran (or another run held the lock), 1 the action failed, 2 usage or
# a refusal, 3 a tool this needs is not on the PATH.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
MODEL_AUDIT_TOOLS="${MODEL_AUDIT_TOOLS:-jq yq python3 flock}"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

check_tools() {
  local t missing=""
  for t in $MODEL_AUDIT_TOOLS; do
    command -v "$t" >/dev/null 2>&1 || missing="${missing} $t"
  done
  [ -z "$missing" ] && return 0
  say "FATAL these tools are not on the PATH:${missing} (PATH=$PATH)"
  return 3
}

CHECK_TOOLS=0
case "${1:-}" in
  --check-tools) CHECK_TOOLS=1 ;;
  "") ;;
  *) echo "agent-model-audit-cron: unknown argument: $1" >&2; exit 2 ;;
esac

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
check_tools || exit $?
if [ "$CHECK_TOOLS" = 1 ]; then say "OK every tool the run needs resolves: $MODEL_AUDIT_TOOLS"; exit 0; fi
case "$ORC" in
  *-wt/*)
    [ "${MODEL_AUDIT_ALLOW_WORKTREE:-0}" = 1 ] ||
      { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

lock="${MODEL_AUDIT_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/agent-model-audit.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another agent-model-audit run holds $lock"; exit 0; }
say "START agent-model-audit"
( cd "$ORC" && DRY_RUN=0 ./run -a do_spl_agent_model_audit ); rc=$?
say "STOP agent-model-audit rc=$rc"
[ "$rc" = 0 ] || exit 1
