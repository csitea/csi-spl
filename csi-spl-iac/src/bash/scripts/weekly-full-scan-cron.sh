#!/usr/bin/env bash
# weekly-full-scan-cron.sh -- the box cron of the weekly full scan (owner
# 2026-10-01: "use 1, but make it friday at 17:00"; moved to Friday 21:00
# Europe/Helsinki, the night, by spec 166 row B7). It runs
# do_check_weekly_full_scan (every scanner, whole scope, csi-spl + csi-web) and
# posts the short summary to #spool-hub-ops as the seated CI ops desk, only so
# the result is visible: no triage, no issues. A skipped week is an alarm: its
# blocker goes to cnf env.ops_alarms.channel (#alerts, SPL-4700), not --channel.
#
# Every machine carries the cron line, ONE scans and posts (SPL-9627): the box
# of the dispatch lease holder, read once before the scan. Another box says so
# in one OK line and leaves <date>.other-box in the report folder, so a later
# run here does not call that week missed. It posts as c-685 on box-ci where
# that desk is, else as the lease holder on the box's own desk.
#
#   weekly-full-scan-cron.sh [--tenant t1] [--agent c-685] [--box box-ci]
#                            [--channel spool-hub-ops]
#
# DRY_RUN=1 (the default) prints the scan plan and what it would post; the
# crontab line sets DRY_RUN=0. Exit: 0 ok (or another run holds the lock, or
# another box scans), 1 no readable lease, or the scan or the post failed,
# 2 usage, 3 a required tool is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ROOT="$(cd "$HERE/../../../.." && pwd)"          # .../csi-spl-iac -> repo root
# SPL_OPS_AGENT, the CI ops desk's id: its one home.
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh
. "$ROOT/csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh"
# spl_ops_alarm_channel: the missed-week blocker's channel (SPL-4700).
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-ops-alarm-channel.func.sh
. "$ROOT/csi-spl-orc/lib/bash/funcs/spl-ops-alarm-channel.func.sh"
# spl_box_key, spl_desk_dir; spl_desk_box_default; spl_desk_moved_to
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh
. "$ROOT/csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh"
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh
. "$ROOT/csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh"
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-desk-moved.func.sh
. "$ROOT/csi-spl-orc/lib/bash/funcs/spl-desk-moved.func.sh"

agent_arg="" box_arg=""
TENANT="t1" AGENT="$SPL_OPS_AGENT" BOX="box-ci" CHANNEL="spool-hub-ops"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --tenant)  TENANT="${2:?}"; shift 2 ;;
    --agent)   AGENT="${2:?}" agent_arg=1; shift 2 ;;
    --box)     BOX="${2:?}" box_arg=1; shift 2 ;;
    --channel) CHANNEL="${2:?}"; shift 2 ;;
    *) echo "weekly-full-scan-cron: unknown arg $1" >&2; exit 2 ;;
  esac
done

# cron runs with PATH=/usr/bin:/bin; the scanners live in /usr/local/bin and
# ~/.local/bin (do_install_lint_tools).
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin"
# gh reads GH_TOKEN from the box's one GitHub credential file (SPL-5366); a
# scan goes on without it, only its gh steps then report the missing token
. "$HERE/../../../lib/bash/funcs/gh-box-token.func.sh"
gh_box_token_export || echo "weekly-full-scan-cron: WARN no GitHub token for gh: put $(gh_box_token_var) in $(gh_box_token_file)" >&2
DRY_RUN="${DRY_RUN:-1}"

for t in git python3 flock; do
  command -v "$t" >/dev/null 2>&1 || { echo "weekly-full-scan-cron: FATAL missing $t" >&2; exit 3; }
done

dir="${WEEKLY_SCAN_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/weekly-scan}"
mkdir -p "$dir" || exit 1
exec 9>"$dir/.lock"
flock -n 9 || { echo "weekly-full-scan-cron: another scan holds the lock"; exit 0; }

date="$(date -u +%F)"
echo "== weekly full scan $(date -u +%Y-%m-%dT%H:%M:%SZ) DRY_RUN=$DRY_RUN"
# The lease as spl_icl_holder_tick reads it; "none" (nobody holds it) is no holder.
read -r holder _ 2>/dev/null <"${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease" || holder=""
tag="$(spl_box_key SPOOL_BOX_TAG)"
hbox="${holder#*@}"; [[ "$holder" == *@* ]] || hbox="$tag"
if [[ ! "$holder" =~ ^[A-Za-z][A-Za-z0-9-]*(@[a-z0-9][a-z0-9-]*)?$ || "$holder" == none* || -z "$tag" ]]; then
  echo "weekly-full-scan-cron: no readable dispatch lease (holder '$holder', this box '$tag'): this box does not scan"
  [ "$DRY_RUN" != 0 ] || exit 1
  holder=""
elif [ "$hbox" != "$tag" ]; then
  echo "OK weekly-full-scan-cron: the dispatch lease holder $holder is not on this box ($tag); its box scans"
  [ "$DRY_RUN" != 0 ] || { : >"$dir/$date.other-box"; exit; }
fi

# The poster: the hub of the fleet, and the desk AGENT/BOX when it is on this
# machine (here, or moved to another user's root), else the holder's.
hub_env="$(spl_box_key SPOOL_FLEET_ENV)"; hub_env="${hub_env:-prd}"
has_desk() (
  # shellcheck disable=SC2034  # read by the sourced spl_desk_* functions
  PROJ_PATH="$ROOT/csi-spl-orc"; do_log() { :; }
  spl_desk_dir "$TENANT" "$BOX" "$hub_env" || spl_desk_moved_to "$TENANT" "$BOX" "$hub_env"
) >/dev/null 2>&1
if [ -n "$holder" ] && ! has_desk; then
  [ -n "$agent_arg" ] || AGENT="${holder%%@*}"
  [ -n "$box_arg" ] || BOX="$(spl_desk_box_default)"
fi

# WEEKLY_SCAN_CMD replaces the scan (tests); it runs in csi-spl-iac.
( cd "$ROOT/csi-spl-iac" && export DRY_RUN WEEKLY_SCAN_DIR="$dir" WEEKLY_SCAN_DATE="$date" \
    && eval "${WEEKLY_SCAN_CMD:-./run -a do_check_weekly_full_scan}" ) || { echo "weekly-full-scan-cron: the scan failed"; exit 1; }

summary="$dir/$date.summary.txt"
missed="$dir/$date.missed.txt"
post() {  # <channel> <kind> <body> [alert kind]
  ( cd "$ROOT/csi-spl-orc" && ENV="$hub_env" TENANT_ID="$TENANT" DESK_AGENT="$AGENT" DESK_BOX="$BOX" DESK_CHANNEL="$1" \
      DESK_ALERT_KIND="${4:-}" DESK_KIND="$2" DESK_BODY="$3" DRY_RUN=0 ./run -a do_spl_desk_post )
}
alarm_channel=""
[ -s "$missed" ] && alarm_channel="$(spl_ops_alarm_channel)"
if [ "$DRY_RUN" != 0 ]; then
  [ -s "$missed" ] && echo "DRY_RUN would post a blocker to #${alarm_channel:-?}: $(<"$missed")"
  echo "DRY_RUN would post $summary to #$CHANNEL of $TENANT as $AGENT on $BOX"
  exit 0
fi
# a skipped week first, as its own one-line blocker, in the ops alarm channel
[ -s "$missed" ] && { { [ -n "$alarm_channel" ] && post "$alarm_channel" blocker "$(<"$missed")" weekly-scan-missed; } \
  || echo "weekly-full-scan-cron: the missed-week alert failed"; }
[ -s "$summary" ] || { echo "weekly-full-scan-cron: no summary at $summary"; exit 1; }
post "$CHANNEL" note "$(<"$summary")" \
  || { echo "weekly-full-scan-cron: the post failed (the report is still at ${summary%.summary.txt}.md)"; exit 1; }
echo "== posted $summary"
