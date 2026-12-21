#!/usr/bin/env bash
# cost-check-poke-cron.sh - every Monday 05:00Z, poke the seat that runs the
# weekly cost check C1 (SPL-8833). Owner HUM-10, csitea #laskut 76bdacd9, poll
# 3e70858b, answer 4a9dbf8a: "Build the weekly check C1 (CSI-165) ... First run
# Monday 21.12." The seat runs it (doc fc2f4260) but may not schedule its own
# wake-up; c-001 (d7fdd853): one box-cron row, not a hand crontab line.
#
# Triggered by the box-crons.manifest row `cost-check-poke` (role finance),
# installed by do_install_box_crons and tagged `# csi-spl:box-cron:cost-check-poke`.
# Cron reads the box clock, so the row fires on Monday at 05:00, 06:00 and 07:00
# box time (a box offset of UTC+0..+2) and only the run whose UTC hour is 05
# sends, as
#   spool-send.sh --from <role seat 1> --to <seat>@<this box's SPOOL_BOX_TAG>
#     --kind task --task <task> --body <body>
# and nothing else: no vendor CLI, no agent start. A cron job may send as role
# seat 1 (spool-send.sh send_from_guard: a box job).
# A cron job reads no profile: the PATH is set here.
#
# Env: COST_CHECK_POKE_NOW (epoch s, tests), COST_CHECK_POKE_FROM (default
# spl_role_seat 1), COST_CHECK_POKE_SEND_BIN (default the checkout's
# spool-send.sh), SPOOL_ROOT (default /var/spool-hub), SPOOL_BOX_ENV (default
# $SPOOL_ROOT/box.env), COST_CHECK_POKE_ALLOW_WORKTREE=1 (tests).
#
# Exit: 0 sent (spool-send.sh 5, 6 and 7 are delivered, only the pane poke
# skipped) or not the UTC hour, 1 the send failed, 2 a refusal (worktree, no
# box tag; nothing sent).
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

SEAT=c-077
TASK=dd708965-794a-582e-a45b-ac995f5364b8
BODY="run C1 for last week per doc fc2f4260"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${COST_CHECK_POKE_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac

NOW="${COST_CHECK_POKE_NOW:-$EPOCHSECONDS}"
[[ "$NOW" =~ ^[0-9]+$ ]] || { say "FATAL COST_CHECK_POKE_NOW must be whole seconds"; exit 2; }
SEND="${COST_CHECK_POKE_SEND_BIN:-$ORC/src/bash/features/spawn-agents/scripts/spool-send.sh}"
export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"

read -r dow hour < <(date -u -d "@$NOW" '+%u %H')
[ "$dow $hour" = "1 05" ] || { say "OK not Monday 05Z (UTC day $dow hour $hour): nothing sent"; exit 0; }

# spl_box_key: the box.env reader (quotes, inline comments; SPOOL_BOX_ENV)
declare -F spl_box_key >/dev/null || source "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh"
here="$(SPOOL_BOX_ENV="$BOX_ENV" spl_box_key SPOOL_BOX_TAG)"
[ -n "$here" ] || { say "FATAL no SPOOL_BOX_TAG in $BOX_ENV: nothing sent"; exit 2; }
from="${COST_CHECK_POKE_FROM:-$(spl_role_seat 1)}"
out="$(bash "$SEND" --from "$from" --to "$SEAT@$here" --kind task --task "$TASK" --body "$BODY" 2>&1)"
send_rc=$?
case "$send_rc" in
  0 | 5 | 6 | 7) say "SENT --from $from --to $SEAT@$here --task $TASK (send rc $send_rc): $BODY" ;;
  *) say "FAIL --to $SEAT@$here: spool-send.sh rc $send_rc (${out:0:300})"; exit 1 ;;
esac
