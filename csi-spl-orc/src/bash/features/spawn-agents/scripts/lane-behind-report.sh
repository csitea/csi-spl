#!/usr/bin/env bash
# lane-behind-report.sh — how far each live worker lane on THIS machine is
# behind origin/<trunk>, against the rebase-often rule (seed INTEGRATION (3b),
# REBASE_OFTEN in spawn-core.inc.sh; owner HUM-10, t1 feb11733, SPL-8224): a
# lane whose branch holds work not on the trunk rebases every 5 minutes (owner
# msg fe763590; was hourly or at 10 behind). One line per lane with
# unlanded work, most behind first:
#   <ID> ahead=<n> behind=<n> behind_min=<m|-> <DUE|ok>
#   ahead       commits on the lane's HEAD not on origin/<trunk> (its work)
#   behind      commits on origin/<trunk> not on its HEAD
#   behind_min  minutes since the oldest of those was committed: how long the
#               lane has been behind ("-" when behind is 0)
#   DUE         behind >= LANE_BEHIND_MAX (10), or behind > 0 and
#               behind_min >= LANE_BEHIND_MIN (5)
# then one summary line, the measurement the rule is judged by:
#   lanes=<n> due=<n> median_behind=<m> max_behind=<x>
# A lane is live as in lane-age-report.sh (its latest registry.tsv row, the
# rundir exists, its pane too when tmux answers); role seats are left out, as
# is a lane with no unlanded commit (nothing to rebase).
# --nudge: each DUE lane gets one spool note "REBASE-DUE: ..." from
# LANE_BEHIND_FROM (the orchestrator id), at most once per
# LANE_BEHIND_NUDGE_EVERY minutes (60), stamped in <ID>/lifetime/rebase-due.
# One --nudge run at a time (flock on $SPOOL_ROOT/.lane-behind-nudge.lock).
# It never rebases a lane itself: the lane does, and a conflict is the lane's.
# LANE_BEHIND_FETCH=1 fetches origin <trunk> once per repository first;
# otherwise the refs on disk are used (a lane's FETCH keeps them fresh).
#
# Usage: lane-behind-report.sh [--nudge]
# Env: SPOOL_ROOT, SPOOL_TMUX_SOCKET, LANE_BEHIND_MAX (10), LANE_BEHIND_MIN
#      (5), LANE_BEHIND_BRANCH (master), LANE_BEHIND_FETCH (0),
#      LANE_BEHIND_NUDGE_EVERY (60), LANE_BEHIND_FROM (the orchestrator id),
#      LANE_BEHIND_NOW (epoch seconds, default now; for tests),
#      LANE_BEHIND_SEND (the sender, default spool-send.sh; for tests).
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve

R="$SPOOL_ROOT"
max="${LANE_BEHIND_MAX:-10}"; min="${LANE_BEHIND_MIN:-5}"; every="${LANE_BEHIND_NUDGE_EVERY:-60}"
now="${LANE_BEHIND_NOW:-$(date +%s)}"; br="${LANE_BEHIND_BRANCH:-master}"
nudge=0
case "${1:-}" in --nudge) nudge=1 ;; "") ;; *) echo "usage: lane-behind-report.sh [--nudge]" >&2; exit 64 ;; esac
for v in "$max" "$min" "$every" "$now"; do
  [[ "$v" =~ ^[0-9]+$ ]] ||
    { echo "lane-behind-report.sh: LANE_BEHIND_MAX, _MIN, _NUDGE_EVERY and _NOW must be integers" >&2; exit 64; }
done
[[ "$br" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "lane-behind-report.sh: bad LANE_BEHIND_BRANCH '$br'" >&2; exit 64; }
[ -r "$R/registry.tsv" ] || { echo "lane-behind-report.sh: no $R/registry.tsv" >&2; exit 1; }

is_role_seat() {  # ID
  spl_is_role_seat "$1" && return 0
  grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$R/dispatch/lease.conf" 2>/dev/null
}

# live_lanes -> "<ID>\t<rundir>" per live worker lane (lane-age-report.sh's test).
live_lanes() {
  local panes id pane rundir
  spool_tmux_argv
  panes="$("${SPOOL_TM[@]}" list-panes -a -F '#{pane_id}' 2>/dev/null || true)"
  awk -F'\t' 'NF >= 5 { row[$1] = $0 } END { for (i in row) print row[i] }' "$R/registry.tsv" |
  while IFS=$'\t' read -r id _ pane rundir _; do
    is_role_seat "$id" && continue
    [ -d "$rundir" ] || continue
    [ -z "$panes" ] || grep -qxF -- "$pane" <<<"$panes" || continue
    git -C "$rundir" rev-parse --verify -q "origin/$br" >/dev/null 2>&1 || continue
    printf '%s\t%s\n' "$id" "$rundir"
  done
}

# fetch_once LANES: one `git fetch origin <trunk>` per repository (common dir).
fetch_once() {
  local id rundir cd seen=" "
  while IFS=$'\t' read -r id rundir; do
    cd="$(git -C "$rundir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    [[ -n "$cd" && "$seen" != *" $cd "* ]] || continue
    seen+="$cd "
    git -C "$rundir" fetch -q origin "$br" 2>/dev/null || echo "WARN fetch failed in $rundir ($id)" >&2
  done <<<"$1"
}

# measure RUNDIR -> "<ahead> <behind> <behind_min|->"
measure() {
  local d="$1" a b old
  a="$(git -C "$d" rev-list --count "origin/$br..HEAD" 2>/dev/null)" || return 1
  b="$(git -C "$d" rev-list --count "HEAD..origin/$br" 2>/dev/null)" || return 1
  if [ "$b" -eq 0 ]; then echo "$a 0 -"; return; fi
  old="$(git -C "$d" log --format=%ct "HEAD..origin/$br" | awk 'NR == 1 || $1 < m { m = $1 } END { print m }')"
  echo "$a $b $(((now - old) / 60))"
}

# send_nudge ID AHEAD BEHIND BMIN: one note per LANE_BEHIND_NUDGE_EVERY minutes.
send_nudge() {
  local id="$1" stamp="$R/$1/lifetime/rebase-due" last body
  last="$(cat "$stamp" 2>/dev/null || true)"
  [[ "$last" =~ ^[0-9]+$ ]] && [ $(((now - last) / 60)) -lt "$every" ] && { echo "HELD $id nudged $(((now - last) / 60)) min ago"; return 0; }
  body="REBASE-DUE: your branch is $3 commits behind origin/$br (behind for $4 min) and holds $2 unlanded. Commit first (never git stash), then git fetch --all -p, git pull --rebase and rebase onto origin/$br now (every 5 min), plain rebase with your commit identity, never -i; no gate and no push for it; a conflict: stop, git rebase --abort, post BLOCKED BY rebase conflict with <sha / lane> IN <your topic>, BECAUSE <files> and send the same line to the orchestrator (seed INTEGRATION (3b), owner HUM-10 t1 feb11733, SPL-8224)."
  local send=(bash "$_here/spool-send.sh")
  [ -z "${LANE_BEHIND_SEND:-}" ] || send=("$LANE_BEHIND_SEND")
  # spool-send.sh exits 5, 6 and 7 AFTER delivering (no live window, unsent
  # text at the prompt, agent exited): the note is in the inbox, so it counts
  # and is stamped, or the next run sends it again (R7 c-233 W1). 9>&-: a
  # child the sender detaches must not keep the nudge lock.
  local rc=0
  "${send[@]}" --from "${LANE_BEHIND_FROM:-${SPOOL_ORCHESTRATOR_ID:-$(spl_role_seat 1)}}" \
    --to "$id" --kind note --no-ask --body "$body" >/dev/null 2>&1 9>&- || rc=$?
  case "$rc" in
    0|5|6|7) mkdir -p "$R/$id/lifetime" && echo "$now" >"$stamp"; echo "NUDGED $id" ;;
    *) echo "WARN nudge to $id failed (rc $rc)" >&2 ;;
  esac
}

lanes="$(live_lanes)"
[ "${LANE_BEHIND_FETCH:-0}" = 1 ] && [ -n "$lanes" ] && fetch_once "$lanes"
rows=""
while IFS=$'\t' read -r id rundir; do
  [ -n "$id" ] || continue
  m="$(measure "$rundir")" || continue
  read -r a b bm <<<"$m"
  [ "$a" -gt 0 ] || continue
  st=ok
  if [ "$b" -ge "$max" ] || { [ "$b" -gt 0 ] && [ "$bm" -ge "$min" ]; }; then st=DUE; fi
  rows+="$id ahead=$a behind=$b behind_min=$bm $st"$'\n'
done <<<"$lanes"
# Most behind first: the count as a numeric key in front, then dropped (no
# `sort -t=`: a sort that parses -t=X as -t with "=X" read it as an empty
# separator and exited 2 on the CI runner).
rows="$(printf '%s' "$rows" | awk 'NF { split($3, x, "="); print x[2] "\t" $0 }' | sort -k1,1nr -k2,2 | cut -f2-)"
[ -z "$rows" ] || printf '%s\n' "$rows"
# The summary: the median and max of behind over the lanes listed.
bs="$(printf '%s\n' "$rows" | awk 'NF { split($3, x, "="); print x[2] + 0 }' | sort -n)"
n="$(printf '%s' "$bs" | grep -c . || true)"
due="$(printf '%s\n' "$rows" | awk '$5 == "DUE"' | grep -c . || true)"
printf '%s\n' "$bs" | awk -v n="$n" -v d="$due" '
  NF { b[++i] = $1 }
  END { med = n ? (n % 2 ? b[(n + 1) / 2] : int((b[n / 2] + b[n / 2 + 1]) / 2)) : 0
        printf "lanes=%d due=%d median_behind=%d max_behind=%d\n", n, d, med, n ? b[n] : 0 }'
[ "$nudge" = 1 ] || exit 0
# One nudge run at a time per spool root: two runs that read the same stamps
# before either wrote one would both send (R7 c-215 N1).
exec 9>"$R/.lane-behind-nudge.lock"
flock -w 120 9 || { echo "WARN $R/.lane-behind-nudge.lock stayed locked; no nudge sent" >&2; exit 0; }
while read -r id a b bm st; do
  [ "$st" = DUE ] || continue
  send_nudge "$id" "${a#ahead=}" "${b#behind=}" "${bm#behind_min=}"
done <<<"$rows"
