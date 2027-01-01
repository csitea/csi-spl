#!/usr/bin/env bash
# scheduled-prompts.sh — sends the prompts of cnf/box-crons/scheduled-prompts.list
# (the fields are explained there) to the running agents of THIS box, of every
# vendor (SPL-9915; owner HUM-10, t1 b6081470, msg db71d01b). The box cron row
# `scheduled-prompts` runs it every minute; `lane-behind-report.sh --nudge`,
# the older cron line, runs it too, and the lock and stamps below are shared,
# so a box that has both lines asks once.
#
# Per prompt and agent, in this order:
#   not due   less than `every` minutes (30 s slack for a late cron) since the
#             last ask, or since the agent was registered: a starting agent is
#             first asked one interval after its start
#   not running: no folder, no live pane, a pane back at its shell, a window
#             renamed ...-retiring (the agent is leaving), or a lane its work
#             window closed (lifetime/work-window-held: the pane runs a sleep)
#   not in the audience (role seat; unlanded: a review seat, no branch, a
#             rebase in progress, no commit missing on origin/master; a
#             commit that landed under another sha is not missing)
#   LATER     its last test before landing runs: the busy marker that the
#             pre-push gate and do_spl_review_ready hold (tree-busy.func.sh),
#             or the lock of its push worker. No stamp, so the first run after
#             the test, a minute later at most, asks
#   UNREAD    the last ask of the same prompt is still in its inbox: no second
#             copy; the line shows how many asks that one copy stands for. A
#             paused (suspended) agent therefore finds one copy, not fifty
#   ASKED     one spool note through spool-send.sh, from the orchestrator id,
#             on the task prompt-<name>; at most PROMPTS_WAKE_MAX (8) sends a
#             run, the rest a minute later (17 seats woken at once took a box
#             to load 47, SPL-9519; 8 a minute is the 40-agent ceiling in 5)
# It never fetches (the lane-rebase cron row does, every 5 min), never rebases
# and never needs the hub: a note to an agent of this box is a local file.
#
# The last line: prompt=<names sent> asked= unread= failed= (and later=, bad=).
# A broken list line, or a run in which every send failed, is one note to the
# orchestrator per new problem. Stamp: <ID>/lifetime/prompt-<name>, "<epoch of
# the last ask> <asks the unread copy stands for>".
#
# Usage: scheduled-prompts.sh [--dry-run]    (--dry-run: says WOULD, no note, no stamp)
# Env: SPOOL_ROOT, SPOOL_TMUX_SOCKET, PROMPTS_LIST, PROMPTS_NOW (epoch, tests),
#      PROMPTS_FROM (the orchestrator id), PROMPTS_WAKE_MAX (8),
#      BOX_CRONS_ROLES (else box.env's).
# Exit: 0 ran (or another run holds the lock), 1 every send failed, 2 no
#       readable list or registry, 64 usage.
set -uo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
_orc="$(cd "$_here/../../../../.." && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve
# shellcheck source=../lib/review-seat.inc.sh
. "$_here/../lib/review-seat.inc.sh"
# shellcheck source=../../../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh
. "$_orc/../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh"
# shellcheck source=../../../../../lib/bash/funcs/spl-box-config.func.sh
. "$_orc/lib/bash/funcs/spl-box-config.func.sh"
# shellcheck source=../lib/scheduled-prompts.inc.sh
. "$_here/../lib/scheduled-prompts.inc.sh"

R="$SPOOL_ROOT"; S="$R/.scheduled-prompts"
LIST="${PROMPTS_LIST:-$_orc/cnf/box-crons/scheduled-prompts.list}"
now="${PROMPTS_NOW:-$(date +%s)}"; wake="${PROMPTS_WAKE_MAX:-8}"
from="${PROMPTS_FROM:-${SPOOL_ORCHESTRATOR_ID:-$(spl_role_seat 1)}}"
dry=0; asked=0; unread=0; failed=0; later=0; bad=0; sent_names=""; problems=""
say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }

send() {  # TO TASK BODY; spool-send.sh exits 5, 6, 7 AFTER delivering
  local rc=0
  bash "$_here/spool-send.sh" --from "$from" --to "$1" --kind note --no-ask --task "$2" --body "$3" >/dev/null 2>&1 9>&- || rc=$?
  case "$rc" in 0|5|6|7) return 0 ;; *) return "$rc" ;; esac
}

ask() {  # NAME EVERY AUDIENCE TEXT ID RUNDIR REGISTERED
  local name="$1" id="$5" d="$6" text="$4" f="$R/$5/lifetime/prompt-$1" last=0 n=0 why rc=0
  [[ "$3" == *+seats ]] || ! is_seat "$id" || return 0
  read -r last n 2>/dev/null <"$f" || true
  [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [[ "$n" =~ ^[0-9]+$ ]] || n=0
  [ "$last" -ge "$7" ] || { last="$7"; n=0; }
  [ $((now - last)) -ge $(($2 * 60 - 30)) ] && running "$id" "$d" || return 0
  if [[ "$3" == unlanded* ]]; then ! spl_is_review_seat "$id" "$d" && text="$(fill "$d" "$text")" || return 0; fi
  if why="$(testing "$id" "$d")"; then later=$((later + 1)); say "LATER $id $name: $why"; return 0; fi
  if grep -rqsE --include='*.json' "\"task_id\": ?\"prompt-$name\"" "$R/$id/inbox"; then
    n=$((n + 1)); unread=$((unread + 1)); say "UNREAD $id $name: its unread copy stands for $n asks"
  elif [ "$asked" -ge "$wake" ]; then return 0
  elif [ "$dry" = 1 ]; then say "WOULD ask $id $name: $text"; return 0
  else
    send "$id" "prompt-$name" "$text" || rc=$?
    if [ "$rc" != 0 ]; then failed=$((failed + 1)); say "FAILED $id $name: spool-send.sh rc $rc"; return 0; fi
    n=1; asked=$((asked + 1)); say "ASKED $id $name"
    [[ ",$sent_names," == *",$name,"* ]] || sent_names+="${sent_names:+,}$name"
  fi
  [ "$dry" = 1 ] || { mkdir -p "${f%/*}" && echo "$now $n" >"$f"; } || say "WARN cannot write $f: $id is asked again next run"
}

# report: one note to the orchestrator per new set of problems.
report() {
  if [ -z "$problems" ]; then rm -f "$S/reported"; return 0; fi
  [ "$(cat "$S/reported" 2>/dev/null)" != "$problems" ] || return 0
  if send orchestrator scheduled-prompts "scheduled-prompts on ${SPOOL_BOX_TAG:-this box}: $problems"; then
    printf '%s\n' "$problems" >"$S/reported"
  else say "WARN the orchestrator could not be told: $problems"; fi
}

case "${1:-}" in --dry-run) dry=1 ;; "") ;; *) echo "usage: scheduled-prompts.sh [--dry-run]" >&2; exit 64 ;; esac
[[ "$now" =~ ^[0-9]+$ && "$wake" =~ ^[1-9][0-9]*$ ]] || { echo "scheduled-prompts.sh: PROMPTS_NOW and PROMPTS_WAKE_MAX must be integers" >&2; exit 64; }
mkdir -p "$S" && exec 9>>"$S/lock" || { say "FATAL cannot open $S/lock"; exit 2; }
flock -n 9 || { say "OK another run holds $S/lock"; exit 0; }
[ -r "$R/registry.tsv" ] || { say "FATAL no $R/registry.tsv"; exit 2; }
if [ ! -r "$LIST" ]; then problems="no readable list $LIST"; say "FATAL $problems"; [ "$dry" = 1 ] || report; exit 2; fi

# the latest registry row per id: "<ID> <epoch registered> <rundir>"
agents="$(awk -F'\t' 'NF >= 5 { row[$1] = $5 "\t" $4 } END { for (i in row) print i "\t" row[i] }' "$R/registry.tsv" | sort |
  while IFS=$'\t' read -r id ts d; do
    ts="$(sed -E 's/^(....)(..)(..)T(..)(..)(..)Z$/\1-\2-\3T\4:\5:\6Z/' <<<"$ts")"
    [ -d "$d" ] && printf '%s\t%s\t%s\n' "$id" "$(date -u -d "$ts" +%s 2>/dev/null || echo 0)" "$d"
  done)"
names=""; ln=0
while IFS= read -r line || [ -n "$line" ]; do
  ln=$((ln + 1))
  [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
  IFS='|' read -r p_name p_every p_aud p_box p_text <<<"$line"
  p_name="$(trim "$p_name")" p_every="$(trim "$p_every")" p_aud="$(trim "$p_aud")" p_box="$(trim "$p_box")" p_text="$(trim "$p_text")"
  if why="$(line_why "$p_name" "$p_every" "$p_aud" "$p_box" "$p_text")"; then
    bad=$((bad + 1)); say "BAD line $ln skipped: $why"; problems+="${problems:+; }list line $ln skipped: $why"; continue
  fi
  names+=" $p_name"
  here "$p_box" || continue
  while IFS=$'\t' read -r id reg d; do
    [ -z "$id" ] || ask "$p_name" "$p_every" "$p_aud" "$p_text" "$id" "$d" "$reg" </dev/null
  done <<<"$agents"
done <"$LIST"

rc=0
if [ "$failed" -gt 0 ] && [ "$asked" = 0 ]; then rc=1; problems+="${problems:+; }every send failed"; fi
[ "$dry" = 1 ] || report
say "prompt=${sent_names:--} asked=$asked unread=$unread failed=$failed later=$later bad=$bad"
exit "$rc"
