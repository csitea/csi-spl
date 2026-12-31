#!/usr/bin/env bash
# cron-zone-gate.sh - run a crontab job at an hour or day of a NAMED zone
# (spec 207 rule 5, SPL-7992). Debian's cron reads the box clock and has no
# CRON_TZ, so the installers write an hour/day job as an hourly tick (its
# minute field, `* * * *`) through this gate:
#
#   cron-zone-gate.sh <zone> '<min hour dom mon dow>' <command> [args...]
#
# The job runs only when the hour, day, month and weekday now in <zone> match
# the schedule, whatever the box's zone; else exit 0, no output. The minute is
# the tick's, never checked here: a loaded box starts a job late, and a box at
# a half-hour offset still runs it once, in the right hour. As cron does, a day
# of month and a weekday that are both restricted match when either does.
# In a zone with summer time do not schedule in the changing hour (03 in
# Europe/Helsinki): it is missing once and comes twice once a year.
#
# The job gets CRON_ZONE_GATE_TZ=<zone>, never TZ: its own zone is unchanged.
# Env: CRON_ZONE_GATE_NOW (epoch s, tests).
# Exit: <command>'s code, 0 when it is not the time, 2 a refusal (usage, an
# unknown zone, a schedule it cannot read; nothing run).
set -uo pipefail

die() { printf '%s FATAL cron-zone-gate: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; exit 2; }

# in_field <field> <value> <min> <max>: true when the cron field (*, a, a-b,
# */n, a-b/n, lists) holds the value; every part is read, a bad one refused
in_field() {
  local rest="$1," v="$2" part lo hi step hit=1
  while [[ -n "$rest" ]]; do
    part="${rest%%,*}" rest="${rest#*,}"
    [[ "$part" =~ ^(\*|([0-9]{1,2})(-([0-9]{1,2}))?)(/([0-9]{1,2}))?$ ]] || die "cannot read the field '$1' of '$sched'"
    lo="${BASH_REMATCH[2]:-$3}" hi="${BASH_REMATCH[4]:-${BASH_REMATCH[2]:-$4}}" step="${BASH_REMATCH[6]:-1}"
    lo=$((10#$lo)) hi=$((10#$hi)) step=$((10#$step))
    ((lo >= $3 && hi <= $4 && lo <= hi && step > 0)) || die "the field '$1' of '$sched' is out of range"
    ((v >= lo && v <= hi && (v - lo) % step == 0)) && hit=0
  done
  return "$hit"
}

(($# >= 3)) || die "usage: cron-zone-gate.sh <zone> '<min hour dom mon dow>' <command> [args...]"
zone="$1" sched="$2"; shift 2
# an unknown zone would be read as UTC without a word
[[ "$zone" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$ && -f "/usr/share/zoneinfo/$zone" ]] || die "unknown time zone '$zone'"
read -r _ hour dom mon dow extra <<<"$sched"
[[ -n "${dow:-}" && -z "$extra" ]] || die "the schedule must be five cron fields, got: '$sched'"

TZ="$zone" printf -v now '%(%H %d %m %w)T' "${CRON_ZONE_GATE_NOW:--1}"
read -r h d m w <<<"$now"
h=$((10#$h)) d=$((10#$d)) m=$((10#$m))
# read every field before the verdict, so a bad one is refused at any hour
in_field "$hour" "$h" 0 23; h_ok=$?
in_field "$mon" "$m" 1 12; m_ok=$?
in_field "$dom" "$d" 1 31; d_ok=$?
in_field "$dow" "$w" 0 7; w_ok=$?
((w == 0)) && in_field "$dow" 7 0 7 && w_ok=0
if [[ "$dom" != \** && "$dow" != \** ]]; then day_ok=$((d_ok && w_ok)); else day_ok=$((d_ok || w_ok)); fi
((h_ok == 0 && m_ok == 0 && day_ok == 0)) || exit 0
export CRON_ZONE_GATE_TZ="$zone"
exec "$@"
