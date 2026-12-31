#!/usr/bin/env bash
# agent-id-reap.sh — the dead-agent reaper (specs/061 §3.6): an agent dead for
# longer than SPOOL_ID_REAP_H hours (default 6) is retired by agent-id-retire.sh,
# exactly as /exit-clean retires it, so a crashed or killed agent does not hold
# its number for ever. Run from cron (do_spl_agent_id_reap_install_cron) and by
# hand with ./run -a do_spl_agent_id_reap.
#
# The candidates are every id this machine holds: a spool dir, a registry.tsv
# row, an identity record (agents/<ID>.json). Role ids (001-003) never are,
# nor the desk ids (SPL_DESK_AGENT_IDS: the responder and the ops desk, which
# have no tmux window by design).
#
#   alive   a tmux window carries the id, or its identity record proves a live
#           process (ai_alive_fast). Alive drops the id's dead-since stamp.
#   dead    neither. Dead since: the record's updated_at when the record says
#           alive=false (the pass that flipped it), else the first tick of THIS
#           reaper that saw it dead ($SPOOL_ROOT/.reap/dead-since.tsv).
#   reaped  dead for SPOOL_ID_REAP_H hours or more: agent-id-retire.sh <ID>
#           (with --apply only under --apply / DRY_RUN=0).
#   skipped an id the watchdog holds out (<spool root>/dispatch/wd/<ID>.heldout:
#           its restarts wait for the admin, spec 102 6.1), one its work window
#           closed (<spool root>/<ID>[@<box>]/lifetime/work-window-held, spec
#           166 B10: restored at the open edge, SPL-7739), one a human holds
#           (<spool root>/<ID>/.human-hold, do_spl_wd_hold, until its epoch), or
#           whose id lock (spec 102 4.2) another actor holds. An owner Pause
#           (spec 179) needs no skip: it retires the seat itself and resumes
#           with a new spawn from dispatch/paused-lanes.tsv. The reaper holds each id lock
#           it retires under until it exits; a retire is one rotate.log line
#           (run id <ts>-reap-<ID>).
#
# A seat that died together with its window (SPL-7919): an id found dead with an
# open registry row, no lifetime/done, its work dir there and no hold is one note
# to the dispatch lease holder at the first tick that sees it, not after 6 h.
# .reap/vanished-told.tsv (id, the row's start) keeps the next ticks silent; a
# note not sent leaves no mark, an id seen alive or started again loses it.
#
# Never on a blind view: when tmux cannot be asked, nothing is decided. When
# the previous tick is older than SPOOL_ID_REAP_GAP_MIN (default 60) minutes -
# the box was off, or cron was - every reaper stamp is dropped and the clock
# starts again, so a reboot whose restore is still running reaps nobody.
# The dry run retires nothing; it keeps only the reaper's own clock
# ($SPOOL_ROOT/.reap/), so a dry-run cron reports the same REAP lines a live
# one would act on.
#
# --minted (SPL-3263): only the ids spool-mcp minted for a session the spool
# did not start (a <ID>/minted file), retired as soon as that session is gone,
# no dead-for-hours clock: no tmux window carries the id, no registry.tsv row
# names it, its identity record proves no live process, and no pid the minted
# file records (ppid = the CLI, pid = spool-mcp's box half) still runs. A file
# that records no pid, or a /proc that hides pid 1 (hidepid), decides nothing.
# No id lock: no lane actor (watchdog, restore) acts on an id with no window
# and no registry row. The reaper's clock and stamps are not touched. Each
# mint of spool-mcp starts it (--apply) in the background.
#
# The hub lane row (SPL-4650). A close the retire could not make is queued in
# .reap/lane-close.tsv; every tick retries REAP_LANE_RETRY_MAX of it, and one that fails again
# alerts the dispatch lease holder (at most once per REAP_ALERT_GAP_S), so a
# retired id's row cannot stay live unseen. An id with no hub row on this box has
# nothing to close and just leaves the queue (SPL-4987); one whose close read no
# row of it on this box is one INFO line, queued nowhere and told nobody (SPL-5340). --close-lanes puts ids on that queue
# by hand and drains it: rows an old reap left live. A reaped seat whose live row
# names an owner topic, or whose row the hub would not show, is one note to the
# holder naming the topic. It keeps no seat alive. lib/reap-lane-close.inc.sh.
#
# PATH: cron gives /usr/bin:/bin, and the lane action needs yq from /usr/local/bin.
# With that PATH every reap on one box logged the row as not closed, 208 of 208 by
# 2026-11-02, so the script sets it, as the other cron lines do on their own line.
#
# Usage:
#   agent-id-reap.sh [--minted] [--apply]   # without --apply (and DRY_RUN unset/1): PLAN only
#   agent-id-reap.sh --close-lanes <ID,...> [--apply]
#
# Env: SPOOL_ROOT, SPOOL_TMUX_SOCKET, SPOOL_NOW (the clock), SPOOL_ID_REAP_H,
# SPOOL_ID_REAP_GAP_MIN, DRY_RUN=0|1 (0 = --apply), RETIRE_LANE (passed on;
# --minted defaults it to 0: a minted id has no hub lane row), AI_PROC_ROOT,
# REAP_ALERT_GAP_S (default 3600), REAP_LANE_RETRY_MAX (closes tried a tick,
# default 20; the ones that fail go to the back of the queue), REAP_SEND_CMD and
# REAP_TOPIC_KIND_CMD (tests).
# One line per decision on stdout: PLAN|REAP / KEEP / SKIP, each with its reason.
# A live process with no window is a KEEP and one WARN naming its pid and the
# close command (SPL-8341): the reaper ends no process.
# Exit 0 done (a refused retire is a SKIP line, not a failure), 1 tmux could
# not be asked or another reap holds the lock, 2 usage.
set -uo pipefail
_missing=""
for _d in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin "${HOME:-}/.local/bin"; do
  case ":$PATH:" in *":$_d:"*) ;; *) _missing+="$_d:" ;; esac
done
export PATH="$_missing$PATH"

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
spool_env_resolve
# shellcheck source=../lib/agent-identity.inc.sh
. "$_here/../lib/agent-identity.inc.sh"
# shellcheck source=../lib/spool-fleet.inc.sh
. "$_here/../lib/spool-fleet.inc.sh"
# shellcheck source=../lib/reap-lane-close.inc.sh
. "$_here/../lib/reap-lane-close.inc.sh"
# shellcheck source=../../../run/spl-rotate-lib.func.sh
declare -F spl_agent_id_lock >/dev/null || . "$_here/../../../run/spl-rotate-lib.func.sh"
# shellcheck source=../../../../../lib/bash/funcs/spl-desk-agents.func.sh
. "$_here/../../../../../lib/bash/funcs/spl-desk-agents.func.sh"
# shellcheck source=../../../../../lib/bash/funcs/spl-desk-box.func.sh
. "$_here/../../../../../lib/bash/funcs/spl-desk-box.func.sh"

APPLY=0 MINTED=0 CLOSE_LANES=""
[ "${DRY_RUN:-1}" = 0 ] && APPLY=1
while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --minted) MINTED=1; shift ;;
    --close-lanes) CLOSE_LANES="${2:-}"; [ -n "$CLOSE_LANES" ] || { echo "agent-id-reap: --close-lanes needs <ID,...>" >&2; exit 2; }; shift 2 ;;
    -h|--help) sed -n '/^# Usage:/,/^# Exit/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
    *) echo "agent-id-reap: unknown argument: $1" >&2; exit 2 ;;
  esac
done
REAP_H="${SPOOL_ID_REAP_H:-6}"
GAP_MIN="${SPOOL_ID_REAP_GAP_MIN:-60}"
[[ "$REAP_H" =~ ^[0-9]+$ ]] && [ "$REAP_H" -ge 1 ] || { echo "agent-id-reap: SPOOL_ID_REAP_H must be whole hours >= 1, got '$REAP_H'" >&2; exit 2; }
[[ "$GAP_MIN" =~ ^[0-9]+$ ]] && [ "$GAP_MIN" -ge 1 ] || { echo "agent-id-reap: SPOOL_ID_REAP_GAP_MIN must be minutes >= 1, got '$GAP_MIN'" >&2; exit 2; }

R="$SPOOL_ROOT"
NOW=""; spl_now_var NOW
now_s="$(date -u -d "$NOW" +%s)"
say() { printf '%s %s\n' "$NOW" "$*"; }
mode="dry run"; VERB=PLAN
[ "$APPLY" = 1 ] && { mode=apply; VERB=REAP; }

mkdir -p "$R/.reap" 2>/dev/null || { echo "agent-id-reap: cannot create $R/.reap" >&2; exit 1; }
exec 8>>"$R/.reap/lock"
flock -n 8 || { say "SKIP another reap holds $R/.reap/lock"; exit 1; }

# ---- the view: every window name, or nothing is decided ----------------------
spool_tmux_argv
if ! wins="$("${SPOOL_TM[@]}" list-windows -a -F '#{window_name}' 2>/dev/null)"; then
  say "SKIP tmux on ${SPOOL_TMUX_SOCKET} could not be asked: nothing decided, no stamp written"
  exit 1
fi
# The allocator's and agent-id-retire.sh's loose token scan.
has_window() { grep -qE "(^|[^A-Za-z0-9])$1([^0-9]|\$)" <<<"$wins"; }

# ---- --minted: the ids of spool-mcp sessions that have ended ---------------------
has_reg_row() {  # ID
  [ -r "$R/registry.tsv" ] && awk -F'\t' -v id="$1" '{ k = $1; sub(/^.*: /, "", k); sub(/@.*/, "", k) } k == id { f = 1 } END { exit !f }' "$R/registry.tsv"
}
reap_minted() {
  local proc="${AI_PROC_ROOT:-/proc}" f id pids p live n=0 out rc args=()
  [ "$APPLY" = 1 ] && args=(--apply)
  [ -d "$proc/1" ] || { say "SKIP $proc shows no pid 1 (hidepid?): a live session cannot be told from a dead one, nothing decided"; exit 1; }
  export RETIRE_LANE="${RETIRE_LANE:-0}"
  say "START reap minted (${mode}): ids spool-mcp minted whose session is gone"
  for f in "$R"/*/minted; do
    [ -f "$f" ] || continue
    id="${f%/minted}"; id="${id##*/}"; id="${id%%@*}"
    [[ "$id" =~ ^${SPOOL_AGENT_ID_RX}$ ]] || continue
    case "${id#*-}" in 1|01|001|2|02|002|3|03|003) continue ;; esac
    case " $SPL_DESK_AGENT_IDS " in *" $id "*) continue ;; esac
    if has_window "$id"; then say "KEEP ${id}: minted, but a tmux window carries it"; continue; fi
    if has_reg_row "$id"; then say "KEEP ${id}: minted, but a registry.tsv row names it"; continue; fi
    if ai_alive_fast "$id" >/dev/null 2>&1; then say "KEEP ${id}: minted, its record proves a live process"; continue; fi
    pids="$(grep -oE '(^|[^a-z])p?pid [0-9]+' "$f" | grep -oE '[0-9]+$' | tr '\n' ' ')"
    [ -n "$pids" ] || { say "KEEP ${id}: its minted file records no pid ($f)"; continue; }
    live=""; for p in $pids; do [ -d "$proc/$p" ] && live="$p"; done
    if [ -n "$live" ]; then say "KEEP ${id}: minted, its session's pid ${live} runs"; continue; fi
    out="$(bash "$_here/agent-id-retire.sh" "${args[@]}" "$id" 2>&1)"; rc=$?
    if [ "$rc" = 0 ]; then
      say "${VERB} ${id}: minted, no pid of its session (${pids% }) runs"
      printf '%s\n' "$out" | sed "s/^/${NOW}   /"
      n=$((n + 1))
    else
      say "SKIP ${id}: minted and ended, but agent-id-retire refused (rc ${rc}): $(printf '%s' "$out" | tail -1)"
    fi
  done
  say "STOP reap minted (${mode}): ${n} $([ "$APPLY" = 1 ] && echo retired || echo 'would be retired')"
}
[ "$MINTED" = 1 ] && { reap_minted; exit 0; }

# ---- the hub lane rows: off under SPOOL_TEST like the retire's own step -------
lane="${RETIRE_LANE:-}"
[ -n "$lane" ] || { lane=1; [ "${SPOOL_TEST:-}" = 1 ] && lane=0; }
if [ -n "$CLOSE_LANES" ]; then
  say "START lane-close (${mode}): ${CLOSE_LANES}"
  for id in ${CLOSE_LANES//,/ }; do
    spl_is_agent_id "$id" && ! spl_is_role_seat "$id" || { say "SKIP ${id}: not an ordinary agent id"; continue; }
    if [ "$APPLY" = 1 ]; then
      rlc_add "$id" "queued by --close-lanes"
    elif has_window "$id" || has_reg_row "$id" || ai_alive_fast "$id" >/dev/null 2>&1; then
      say "KEEP ${id}: the id is in use, its row is a live lane's"
    else
      say "PLAN lane-close ${id}: lane-map.sh done"
    fi
  done
  [ "$APPLY" = 1 ] && rlc_drain
  left=0; [ -r "$(rlc_queue)" ] && left="$(wc -l <"$(rlc_queue)")"
  say "STOP lane-close (${mode}): ${left} still queued"
  exit 0
fi

# ---- the reaper's own clock: a gap drops every stamp ----------------------------
STAMPS="$R/.reap/dead-since.tsv"; TICK="$R/.reap/last-tick"
last=""; [ -r "$TICK" ] && last="$(cat "$TICK")"
declare -A seen=()
if [[ "$last" =~ ^[0-9]+$ ]] && [ $((now_s - last)) -gt $((GAP_MIN * 60)) ]; then
  say "INFO the previous tick was $(( (now_s - last) / 60 )) min ago (> ${GAP_MIN}): every dead-since stamp starts again"
elif [ -r "$STAMPS" ]; then
  while IFS=$'\t' read -r k v; do [ -n "$k" ] && seen[$k]="$v"; done <"$STAMPS"
fi

# reap_hold_why ID: why a deliberate hold keeps a dead id (SPL-7739), else
# nothing. The work window's record, or a priority 1 pause (lifetime/
# paused.json, spec 150 3.4.1: the pause keeps the spool dir, never retires
# the id), under the plain dir or <ID>@<box>; a human hold whose epoch is still ahead (an expired or garbage one is none).
reap_hold_why() {
  local f h
  for f in "$R/$1/lifetime/work-window-held" "$R/$1"@*/lifetime/work-window-held; do
    [ -f "$f" ] && { printf 'its work window holds it (%s): restored at the open edge' "$f"; return 0; }
  done
  for f in "$R/$1/lifetime/paused.json" "$R/$1"@*/lifetime/paused.json; do
    [ -f "$f" ] && { printf 'a priority 1 ask paused it (%s): its resume restores it' "$f"; return 0; }
  done
  h="$(cat "$R/$1/.human-hold" 2>/dev/null)"
  [[ "$h" =~ ^[0-9]+$ ]] && [ "$h" -gt "$now_s" ] && printf 'a human holds it until %s (%s)' "$(date -u -d "@$h" +%FT%TZ)" "$R/$1/.human-hold"
  return 0
}

# vanished_done ID START: /exit-clean's mark, not older than the row's start (an
# older one is a former life's, as in the watchdog's S3).
vanished_done() {
  local f t0
  t0="$(date -u -d "${2:0:8} ${2:9:2}:${2:11:2}:${2:13:2}" +%s 2>/dev/null)" || t0=0
  for f in "$R/$1/lifetime/done" "$R/$1"@*/lifetime/done; do
    [ -f "$f" ] && [ "$(stat -c %Y "$f")" -ge "$t0" ] && return 0
  done
  return 1
}

# vanished_body ID WORKDIR START: the note. The start keeps the text of a second
# death apart from the first (the hub drops a repeated text for 24 h).
vanished_body() {
  local br n work issue
  br="$(git -c safe.directory='*' -C "$2" symbolic-ref -q --short HEAD 2>/dev/null)"
  n="$(git -c safe.directory='*' -C "$2" rev-list --count HEAD --not --remotes 2>/dev/null)"
  case "$n" in
    '') work="whether it holds commits that are on no remote could not be read" ;;
    0) work="no commit of it is missing on the remotes" ;;
    *) work="${n} commit(s) of it are on NO remote" ;;
  esac
  issue="$(head -n 1 "$R/$1/lifetime/issue" 2>/dev/null)"
  printf '%s' "Seat $1@$(spl_desk_box_default) died together with its window: its registry row (started $3) is open, it wrote no done mark and nothing holds it. Slug ${br#"$1-"}, issue ${issue:-unknown}, work dir $2, branch ${br:-unknown}: ${work}. Nothing restarts it; its id is retired after ${REAP_H} h dead. Restore it or place its work again."
}

# tell_vanished ID: the one note about a seat that died with its window. A
# restart in progress (its id lock is held) or a box booted since the last tick
# (its restore runs) waits for the next tick.
tell_vanished() {
  local id="$1" wd start body w up
  IFS=$'\t' read -r wd start < <(awk -F'\t' -v id="$id" '{ k = $1; sub(/^.*: /, "", k); sub(/@.*/, "", k) } k == id { r = $4 "\t" $5 } END { print r }' "$R/registry.tsv" 2>/dev/null)
  [ -n "$wd" ] && [ -d "$wd" ] || return 0
  [ "${told[$id]:-}" != "$start" ] || return 0
  ! vanished_done "$id" "$start" && [ ! -e "$HELD/$id.heldout" ] && [ -z "$(reap_hold_why "$id")" ] || return 0
  up="$(spl_rotate_uptime)"
  [[ "$last" =~ ^[0-9]+$ ]] && [ $((now_s - ${up:-0})) -gt "$last" ] && return 0
  if [ -e "$R/$id/lifetime/restart.lock" ]; then
    flock -n -E 4 "$R/$id/lifetime/restart.lock" true 2>/dev/null
    [ "$?" != 4 ] || return 0
  fi
  # a spawn since this tick read the windows has its row and its window by now
  w="$("${SPOOL_TM[@]}" list-windows -a -F '#{window_name}' 2>/dev/null)" || return 0
  wins="$w"; has_window "$id" && return 0
  body="$(vanished_body "$id" "$wd" "$start")"
  if [ "$APPLY" != 1 ]; then say "PLAN tell $(rlc_holder): ${body}"; return 0; fi
  if rlc_tell dispatch-reap-live "$body"; then
    say "TOLD $(rlc_holder): ${id} died with its window"
    told[$id]="$start"; printf '%s\t%s\n' "$id" "$start" >>"$TOLD"
  else
    say "WARN the note that ${id} died with its window was not sent; retried next tick"
  fi
}

# ---- the candidates ----------------------------------------------------------
declare -A cand=()
for p in "$R"/*; do
  [ -d "$p" ] || continue
  n="${p##*/}"; n="${n%%@*}"
  [[ "$n" =~ ^${SPOOL_AGENT_ID_RX}$ ]] && cand[$n]=1
done
if [ -r "$R/registry.tsv" ]; then
  while IFS= read -r n; do
    [[ "$n" =~ ^${SPOOL_AGENT_ID_RX}$ ]] && cand[$n]=1
  done < <(awk -F'\t' '{ k = $1; sub(/^.*: /, "", k); sub(/@.*/, "", k); print k }' "$R/registry.tsv")
fi
for p in "$(ai_dir)"/*.json; do
  [ -e "$p" ] || continue
  n="${p##*/}"; n="${n%.json}"
  [[ "$n" =~ ^${SPOOL_AGENT_ID_RX}$ ]] && cand[$n]=1
done

TOLD="$R/.reap/vanished-told.tsv"
declare -A keep=() told=()
[ -r "$TOLD" ] && while IFS=$'\t' read -r k v; do [ -n "$k" ] && told[$k]="$v"; done <"$TOLD"
nreap=0
HELD="${WD_STATE_DIR:-$R/dispatch/wd}"
say "START reap (${mode}): ${#cand[@]} id(s), reaped after ${REAP_H} h dead"
for id in $(printf '%s\n' "${!cand[@]}" | sort); do
  case "${id#*-}" in 1|01|001|2|02|002|3|03|003) continue ;; esac
  case " $SPL_DESK_AGENT_IDS " in *" $id "*) continue ;; esac
  has_window "$id" && continue
  if ai_alive_fast "$id" >/dev/null 2>&1; then
    say "KEEP ${id}: no window, but its record proves a live process"
    say "WARN ${id}: runs with no tmux window (pid ${AI_REC[pid]:-?}, start ${AI_REC[proc_start]:-?}); an agent runs only in a tmux window (SPL-8341): tmux-close-window.sh --agent ${id} --retire ends it"
    continue
  fi
  since=""; src=""
  if ai_load "$id" 2>/dev/null && [ "${AI_REC[alive]:-}" = false ] && [ -n "${AI_REC[updated_at]:-}" ]; then
    since="$(date -u -d "${AI_REC[updated_at]}" +%s 2>/dev/null)"
    src="its record went alive=false at ${AI_REC[updated_at]}"
  fi
  if [ -z "$since" ]; then
    since="${seen[$id]:-$now_s}"
    src="first seen dead by the reaper at $(date -u -d "@$since" +%Y-%m-%dT%H:%M:%SZ)"
  fi
  keep[$id]="$since"
  tell_vanished "$id"
  age=$((now_s - since))
  if [ "$age" -lt $((REAP_H * 3600)) ]; then
    say "KEEP ${id}: dead $((age / 60)) min (< ${REAP_H} h; ${src})"
    continue
  fi
  if [ -e "$HELD/$id.heldout" ]; then
    say "SKIP ${id}: dead $((age / 3600)) h, but the watchdog holds it out ($HELD/$id.heldout)"
    continue
  fi
  hold="$(reap_hold_why "$id")"
  if [ -n "$hold" ]; then
    say "SKIP ${id}: dead $((age / 3600)) h, but ${hold}"
    continue
  fi
  # the id lock: a dry run takes it only where a lifetime dir exists (any
  # holder made one), so it creates no spool dir for an id that has none
  rid="$(date -u -d "$NOW" +%Y%m%dT%H%M%SZ)-reap-$id"
  if { [ "$APPLY" = 1 ] || [ -d "$R/$id/lifetime" ]; } && ! spl_agent_id_lock "$id" do_spl_agent_id_reap "$rid"; then
    say "SKIP ${id}: dead $((age / 3600)) h, but ${SPL_ID_LOCK_WHY}"
    continue
  fi
  args=(); [ "$APPLY" = 1 ] && args=(--apply)
  RLC_TOPIC=""; [ "$lane" = 1 ] && rlc_seat_topic "$id"
  out="$(bash "$_here/agent-id-retire.sh" "${args[@]}" "$id" 2>&1)"; rc=$?
  if [ "$rc" = 0 ]; then
    say "${VERB} ${id}: dead $((age / 3600)) h (>= ${REAP_H} h; ${src})"
    printf '%s\n' "$out" | sed "s/^/${NOW}   /"
    nreap=$((nreap + 1))
    [ "$APPLY" = 1 ] && echo "$(date -u +%FT%TZ) $rid DONE OK retired by the reaper: dead $((age / 3600)) h (${src})" 2>/dev/null >>"$R/dispatch/rotate.log"
    [ "$APPLY" = 1 ] && unset "keep[$id]"
    [ "$lane" = 1 ] && { rlc_said_no_row "$id" "$out" && RLC_TOPIC=""; rlc_seat_reaped "$id" "$RLC_TOPIC"; }
  else
    say "SKIP ${id}: dead $((age / 3600)) h, but agent-id-retire refused (rc ${rc}): $(printf '%s' "$out" | tail -1)"
  fi
done

[ "$lane" = 1 ] && { rlc_drain; rlc_tell_retry; }

# The stamps: the ids still dead and held, written whole under the lock.
for id in "${!keep[@]}"; do printf '%s\t%s\n' "$id" "${keep[$id]}"; done | sort >"$STAMPS.tmp" && mv "$STAMPS.tmp" "$STAMPS"
# The marks of ids no longer dead go, so their next death is told.
if [ "$APPLY" = 1 ] && [ -e "$TOLD" ]; then
  for id in "${!told[@]}"; do [ -n "${keep[$id]:-}" ] && printf '%s\t%s\n' "$id" "${told[$id]}"; done | sort >"$TOLD.tmp" && mv "$TOLD.tmp" "$TOLD"
fi
printf '%s\n' "$now_s" >"$TICK"
say "STOP reap (${mode}): ${nreap} $([ "$APPLY" = 1 ] && echo retired || echo 'would be retired')"
exit 0
