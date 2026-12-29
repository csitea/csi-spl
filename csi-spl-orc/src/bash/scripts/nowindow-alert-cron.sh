#!/usr/bin/env bash
# nowindow-alert-cron.sh - do_spl_nowindow_check with NOWIN_CMD=alert, every
# 5 min (spec 058 section 12.8, SPL-9999): an agent program outside tmux is
# told to the orchestrator. The box-crons row nowindow-alert; its cron-no-stack
# wrapper keeps one run at a time. A cron job reads no profile.
# Off (cnf env.box.nowindow_alert.enabled, or no such key) = ends here: no
# process is read, nothing is sent. The log gets one line per change of state
# (off, on, failed), kept in $SPOOL_ROOT/.nowindow/timer.state, and what the
# action sent. A failed run is one note to the orchestrator until a run works.
# Exit: 0 ran or off, 1 the action failed (the next tick retries), 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
GAP_S=90 LIMIT_S=240  # the gap between the two looks fits the limit, the limit the 5 minutes

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${NOWIN_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
state="$SPOOL_ROOT/.nowindow/timer.state"
was="$(cat "$state" 2>/dev/null)"

turn() {  # STATE TEXT - one log line when the state changes
  [ "$was" != "$1" ] || return 0
  say "$2"
  { mkdir -p "${state%/*}" && printf '%s\n' "$1" >"$state"; } || { say "FATAL $state cannot be written"; exit 2; }
}

tell() {  # BODY - one note to the orchestrator; spool-send's codes below 10 = delivered
  local from box rc=0
  local -a send
  read -r -a send <<<"${NOWIN_SEND_CMD:-bash $ORC/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  # shellcheck source=/dev/null
  from="$(source "$ORC/src/bash/features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1; spl_role_seat 1)"
  # shellcheck source=/dev/null
  box="$(source "$ORC/lib/bash/funcs/spl-desk-box.func.sh"; spl_box_name)"
  "${send[@]}" --from "$from" --to orchestrator --kind note --task "nowindow-$box" --body "On $box $1" </dev/null >/dev/null 2>&1 || rc=$?
  [ "$rc" -lt 10 ]
}

# a cnf that cannot be read goes on to the action, which fails and says so
if on="$(yq -r '.env.box.nowindow_alert.enabled // false' "${NOWIN_CNF:-$ORC/../csi-spl-cnf/csi-spl/all.env.yaml}" 2>/dev/null)" && [ "$on" != true ]; then
  turn off "OFF cnf env.box.nowindow_alert.enabled is $on: nothing is looked at"
  exit 0
fi

cd "$ORC" || exit 2
out="$(env NOWIN_CMD=alert DRY_RUN=0 NOWIN_LOOK_GAP_S="$GAP_S" timeout -k 10 "$LIMIT_S" nice -n 10 ./run -a do_spl_nowindow_check 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in "SENT "* | "TOLD "* | "WARN "* | "INFO stand-ins "*) say "$line" ;; esac
done <<<"$out"
if [ "$rc" = 0 ]; then turn on "ON every agent program outside tmux is told to the orchestrator"; exit 0; fi

why="$(grep -m1 -E '^(SKIP|FATAL|WARN) ' <<<"$out")"
[ "$rc" != 124 ] || why="no end within $LIMIT_S s"
if [ "$was" != failed ]; then
  tell "the look for agent programs outside tmux failed (rc $rc): ${why:-no reason given}. Until it works again nobody is told of one; this is not \"all outside\". It is tried every 5 minutes; this note comes once per failure." ||
    { say "WARN the look failed (rc $rc): ${why:-no reason given}; the note was not sent, the next run tries again"; exit 1; }
fi
turn failed "FAILED rc $rc: ${why:-no reason given}; the orchestrator is told once"
exit 1
