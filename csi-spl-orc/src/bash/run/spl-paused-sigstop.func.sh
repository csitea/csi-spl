#!/bin/bash
#------------------------------------------------------------------------------
# @description The Pause click suspends the agents of the discussion at once
# @description (spec 179 3.3.2 step 0, SPL-7186; owner HUM-10: "it did not
# @description pause the agent", "could not we do a simple Ctrl + Z send to the
# @description process", "the click of the pause agents would trigger a non-ai
# @description call which will identify the process id of the agent"). No
# @description model in the path: every PAUSED_SIGSTOP_EVERY seconds it reads
# @description the hub's paused lanes of THIS box (`spool lane --paused --box`,
# @description lane_op paused, the read do_spl_paused_seats_free makes once a
# @description minute) and, for each lane that action would free or drain
# @description (spl_paused_seat_verdict: no role seat, no workspace-wide seat,
# @description bound to the paused topic, spawned before the pause, a window
# @description here), sends SIGSTOP to the process group of the lane's vendor
# @description CLI (the pid whose environ carries SPOOL_AGENT_ID=<id>, never a
# @description pattern) and to the groups of its descendants (a tool command
# @description runs in a session of its own). A push or pre-push in flight
# @description (spl_paused_seat_gate) is never frozen: then only the CLI's own
# @description group stops. The window stays. One record per lane,
# @description <spool root>/<id>/lifetime/paused-sigstop (state, pid, its start
# @description time, the groups, the stop time, topic, paused_at), so one pause
# @description stops a lane once. SIGCONT comes from spl_paused_sigcont: the
# @description B5 drain of do_spl_paused_seats_free (the lane saves and exits on
# @description its PAUSED note) and the Resume of the topic (the lane carries
# @description on). A pid that died is left to the existing restart path.
# @description A CLI under `su --pty` (the su-dash seat) is never stopped
# @description (SPL-7529): the stop does not hold or freezes su and sudo, and
# @description leaves a terminal cooked, so a later Ctrl-C kills the seat; its
# @description record says `skipped` and the lane drains on its PAUSED note.
# @description The standing run is paused-seats-free-cron.sh, which starts it
# @description each minute with PAUSED_SIGSTOP_FOR=55. Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param PAUSED_SIGSTOP_EVERY (optional) - seconds between two hub reads, default 5 (1..60)
# @param PAUSED_SIGSTOP_FOR (optional) - seconds to keep polling, default 0 = one pass (0..3600)
# @param LANE_FLEET / LANE_BOX / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @param PAUSED_SIGSTOP_KILL_CMD (optional, tests) - replaces the signal: gets `<STOP|CONT> <pgid> <pid>`
# @param PAUSED_SIGSTOP_PIDS_CMD (optional, tests) - replaces the agent pid lookup: gets `<id>`, prints pids
# @param LEASE_PROC_ROOT (optional, tests) - the /proc to read, default /proc
# @param PAUSED_SEATS_STATE_DIR (optional) - the per-lane lock files, as do_spl_paused_seats_free
# @param LANE_HUB_CMD / LANE_PANES_CMD / ARCHIVED_SEATS_DESKS_CMD / PAUSED_SEATS_BUSY_CMD (optional, tests) - as do_spl_paused_seats_free
# @example ./run -a do_spl_paused_sigstop
# @example DRY_RUN=0 PAUSED_SIGSTOP_FOR=55 ./run -a do_spl_paused_sigstop
#------------------------------------------------------------------------------
do_spl_paused_sigstop() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 every="${PAUSED_SIGSTOP_EVERY:-5}" span="${PAUSED_SIGSTOP_FOR:-0}" end
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if [[ ! "$every" =~ ^[1-9][0-9]?$ ]] || (( every > 60 )); then
    do_log "FATAL PAUSED_SIGSTOP_EVERY must be 1..60 seconds, got $every"; return 1
  fi
  if [[ ! "$span" =~ ^(0|[1-9][0-9]{0,3})$ ]] || (( span > 3600 )); then
    do_log "FATAL PAUSED_SIGSTOP_FOR must be 0..3600 seconds, got $span"; return 1
  fi
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LEASE_FLEET unset): no lane map, nothing to stop"; return 0; }
  end=$(( $(date +%s) + span ))
  while :; do
    spl_paused_sigstop_pass "$root" "$dry"
    (( $(date +%s) + every <= end )) || break
    sleep "$every"
  done
}

# spl_paused_sigstop_pass ROOT DRY: one hub read; every lane of a paused
# topic that the B5 action would free or drain, not stopped yet for this
# pause, is stopped; every stopped lane whose topic is live again continues.
spl_paused_sigstop_pass() {
  local root="$1" dry="$2" json live row v id topic at
  json="$(spl_lane_hub --fleet "$LANE_FLEET" --paused --box "$LANE_BOX" 2>&1)"
  if ! jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$json"; then
    do_log "WARN the hub did not answer the paused-lanes read of $LANE_BOX: nothing stopped or continued. $(head -c 200 <<<"$json")"
    return 1
  fi
  live="$(spl_lane_live_here)"
  if [[ "$live" != null ]]; then
    while IFS= read -r row; do
      [[ -n "$row" ]] || continue
      IFS=$'\t' read -r id topic at < <(jq -r '[.agent_id, .topic, (.topic_paused_at // "")] | @tsv' <<<"$row")
      spl_paused_sigstop_seen "$root" "$id" "$topic" "$at" && continue
      v="$(spl_paused_seat_verdict "$root" "$row" "$live")"
      [[ "$v" == skip* ]] && continue
      spl_paused_sigstop_locked "$id" spl_paused_sigstop_lane "$root" "$row" "$dry"
    done < <(jq -c '.lanes[]' <<<"$json")
  fi
  spl_paused_sigcont_live "$root" "$dry" "$json"
}

# spl_paused_sigstop_seen ROOT ID TOPIC AT: 0 when ID's record is of this
# pause (same topic and paused_at), whatever its state: one pause stops a
# lane once, and a lane the drain continued is never stopped again.
spl_paused_sigstop_seen() {
  local f="$1/$2/lifetime/paused-sigstop" t a
  [[ -r "$f" ]] || return 1
  IFS=$'\t' read -r _ _ _ _ _ t a _ <"$f"
  [[ "$t" == "$3" && "$a" == "$4" ]]
}

# spl_paused_sigstop_locked ID FUNC ARGS..: FUNC under ID's lock, so the
# watcher's stop and the minute action's continue never interleave.
spl_paused_sigstop_locked() {
  local id="$1" d fd rc=0
  shift
  d="${PAUSED_SEATS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/paused-seats-free}"
  mkdir -p "$d" 2>/dev/null
  exec {fd}>>"$d/sigstop.$id.lock" || { "$@"; return; }
  flock -w 20 "$fd" || { do_log "WARN $id: its sigstop lock is held: tried again next pass"; exec {fd}>&-; return 1; }
  "$@" || rc=$?
  exec {fd}>&-
  return "$rc"
}

# spl_paused_sigstop_lane ROOT ROW DRY: SIGSTOP the lane's agent, record
# it first (no record, no stop: an unrecorded stop would never continue).
spl_paused_sigstop_lane() {
  local root="$1" row="$2" dry="$3" id topic at pid st groups g f only=""
  IFS=$'\t' read -r id topic at < <(jq -r '[.agent_id, .topic, (.topic_paused_at // "")] | @tsv' <<<"$row")
  spl_paused_sigstop_seen "$root" "$id" "$topic" "$at" && return 0
  # the minute run sent its PAUSED note already: the lane drains, never stopped (R7 W2)
  if spl_paused_seen noted "$id"$'\t'"$topic"$'\t'"$at"; then do_log "INFO $id: its PAUSED note is out: it drains, not stopped"; return 0; fi
  pid="$(spl_paused_sigstop_pid "$id")"
  [[ -n "$pid" ]] || { do_log "WARN $id: no agent process carries SPOOL_AGENT_ID=$id here: nothing to stop"; return 0; }
  st="$(spl_paused_proc_field "$pid" 20)"
  spl_paused_sigstop_skip_su_pty "$root" "$id" "$pid" "$st" "$topic" "$at" "$dry" && return 0
  # the busy read itself (R7 W1): a lane with a worktree that is dirty or
  # unpushed gets a git-count verdict, never the push or pre-push it runs
  spl_paused_seat_gate "$(spl_paused_seat_busy "$root" "$id" "$(spl_archived_seat_worktree "$root" "$id")")" && only=1
  groups="$(spl_paused_sigstop_groups "$pid" "$only")"
  [[ -n "$st" && -n "$groups" ]] || { do_log "WARN $id: pid $pid has no readable stat: nothing stopped"; return 0; }
  if ((dry)); then do_log "WOULD SIGSTOP $id (topic ${topic:0:8}, paused $at): pid $pid, group(s) $groups"; return 0; fi
  f="$root/$id/lifetime/paused-sigstop"
  if ! spl_paused_sigstop_write "$f" stopped "$pid" "$st" "$groups" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$topic" "$at" \
    "${only:+gate in flight: CLI group only}"; then
    do_log "WARN $id: its record $f was not written: not stopped"; return 0
  fi
  for g in ${groups//,/ }; do spl_paused_signal STOP "$g" "$pid" || do_log "WARN $id: SIGSTOP of group $g failed"; done
  do_log "STOPPED $id (topic ${topic:0:8}, paused $at): pid $pid, group(s) $groups${only:+ (a push or pre-push runs: its group not frozen)}"
}

# spl_paused_sigstop_skip_su_pty ROOT ID PID ST TOPIC AT DRY: 0 when PID runs
# under `su --pty` and so is never stopped (SPL-7529), its record `skipped`;
# the lane drains on its PAUSED note instead. Measured on throwaway
# sudo -> su --pty chains: a SIGSTOP of the CLI's group makes su stop itself;
# then either sudo's monitor continues su within ~1 ms and su continues the
# CLI (not paused at all, its group siblings such as its MCP servers stay
# frozen, su's own terminal left cooked: isig icanon echo), or, sudo run by a
# non-interactive bash as on a seat, sudo stops its parent's group too, the
# pane's terminal is left cooked and su, sudo and that bash stay stopped
# after the SIGCONT. Either way a poke's Enter never reaches the CLI and a
# Ctrl-C becomes a SIGINT that kills the seat.
spl_paused_sigstop_skip_su_pty() {
  local root="$1" id="$2" pid="$3" st="$4" topic="$5" at="$6" dry="$7" su
  su="$(spl_paused_su_pty_ancestor "$pid")"
  [[ -n "$su" ]] || return 1
  if ((dry)); then do_log "WOULD SKIP $id: pid $pid runs under su --pty (pid $su): never SIGSTOPped, it drains on its PAUSED note"; return 0; fi
  spl_paused_sigstop_write "$root/$id/lifetime/paused-sigstop" skipped "$pid" "$st" - "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$topic" "$at" "su --pty pid $su: a SIGSTOP would not hold and would leave its tty cooked" ||
    do_log "WARN $id: its skipped record was not written"
  do_log "SKIPPED $id (topic ${topic:0:8}, paused $at): pid $pid runs under su --pty (pid $su): not stopped, it drains on its PAUSED note"
}

# spl_paused_su_pty_ancestor PID -> the pid of the nearest ancestor of PID
# that is `su` with --pty (or -P), nothing when none (16 levels at most).
spl_paused_su_pty_ancestor() {
  local p="$1" root="${LEASE_PROC_ROOT:-/proc}" i a x
  for ((i = 0; i < 16; i++)); do
    p="$(spl_paused_proc_field "$p" 2)"
    [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )) || return 0
    mapfile -d '' -t a 2>/dev/null <"$root/$p/cmdline" || continue
    [[ "${a[0]:-}" == su || "${a[0]:-}" == */su ]] || continue
    for x in "${a[@]:1}"; do [[ "$x" == --pty || "$x" == -P ]] && { echo "$p"; return 0; }; done
  done
}

# spl_paused_sigcont ROOT ID WHY DRY [TOPIC AT]: a lane this pause stopped
# continues (WHY: drain, it saves and exits on its PAUSED note; resume, it
# carries on). Its pid gone (or reused): the record says so, the restart path
# takes it. With TOPIC and AT (the drain) and no record of that pause yet, a
# `released` record is written, so a watcher pass that comes later never
# stops a lane already released to its drain or close (R7 W2). A failed
# SIGCONT of the CLI's own group keeps `stopped` and returns 1: the next pass
# tries again (R7 W3).
spl_paused_sigcont() {
  local root="$1" id="$2" why="$3" dry="${4:-0}" ptopic="${5:-}" pat="${6:-}" f state pid st groups ts topic at g now own rc=0
  f="$root/$id/lifetime/paused-sigstop"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  state="$(cut -f1 "$f" 2>/dev/null)"
  if [[ -n "$ptopic" && "$state" != stopped ]] && ! spl_paused_sigstop_seen "$root" "$id" "$ptopic" "$pat"; then
    ((dry)) || spl_paused_sigstop_write "$f" released - - - "$now" "$ptopic" "$pat" "$why before any stop" ||
      do_log "WARN $id: its released record $f was not written"
    return 0
  fi
  [[ -r "$f" ]] || return 0
  IFS=$'\t' read -r state pid st groups ts topic at _ <"$f"
  [[ "$state" == stopped ]] || return 0
  if ((dry)); then do_log "WOULD SIGCONT $id ($why): pid $pid, group(s) $groups"; return 0; fi
  if [[ "$(spl_paused_proc_field "$pid" 20)" != "$st" ]]; then
    spl_paused_sigstop_write "$f" gone "$pid" "$st" "$groups" "$ts" "$topic" "$at" "pid gone at $now $why"
    do_log "INFO $id: its stopped pid $pid is gone: nothing to continue, the restart path takes it"; return 0
  fi
  own="$(spl_paused_proc_field "$pid" 3)"
  groups="$(spl_paused_sigstop_union "$groups" "$(spl_paused_sigstop_groups "$pid" "")")"
  for g in ${groups//,/ }; do
    spl_paused_signal CONT "$g" "$pid" && continue
    do_log "WARN $id: SIGCONT of group $g failed"
    [[ "$g" != "$own" ]] || rc=1
  done
  if ((rc)); then do_log "WARN $id: its own group $own did not continue: kept stopped, the next pass tries again"; return 1; fi
  spl_paused_sigstop_write "$f" cont "$pid" "$st" "$groups" "$ts" "$topic" "$at" "$why at $now"
  do_log "CONTINUED $id ($why): pid $pid, group(s) $groups"
}

# spl_paused_sigstop_write FILE FIELDS..: the one-line record, atomically
# (a temp file, then mv), so a reader outside the lock never sees half (R7 N2).
spl_paused_sigstop_write() {
  local f="$1"
  shift
  { (IFS=$'\t'; printf '%s\n' "$*") >"$f.tmp" && mv "$f.tmp" "$f"; } 2>/dev/null
}

# spl_paused_sigcont_live ROOT DRY JSON: every stopped lane whose topic is in
# no row of JSON (the paused read) and that the hub reads as live again
# continues (a Resume before the drain). No pause answer: it waits.
spl_paused_sigcont_live() {
  local root="$1" dry="$2" json="$3" f id state topic rc
  for f in "$root"/*/lifetime/paused-sigstop; do
    [[ -r "$f" ]] || continue
    IFS=$'\t' read -r state _ _ _ _ topic _ _ <"$f"
    [[ "$state" == stopped ]] || continue
    id="${f%/lifetime/paused-sigstop}" && id="${id##*/}"
    jq -e --arg t "$topic" 'any(.lanes[]?; .topic == $t)' >/dev/null 2>&1 <<<"$json" && continue
    rc=0; spl_topic_paused "$topic" >/dev/null || rc=$?
    ((rc == 1)) || continue
    spl_paused_sigstop_locked "$id" spl_paused_sigcont "$root" "$id" resume "$dry"
  done
}

# spl_paused_sigstop_pid ID -> the lane's vendor CLI pid (the lowest pid whose
# environ carries SPOOL_AGENT_ID=ID, any vendor kind), nothing when none.
spl_paused_sigstop_pid() {
  if [[ -n "${PAUSED_SIGSTOP_PIDS_CMD:-}" ]]; then $PAUSED_SIGSTOP_PIDS_CMD "$1" 2>/dev/null | sed -n 1p; return 0; fi
  ROTATE_CLI_KINDS="${ROTATE_CLI_KINDS:-claude grok mistral agy qwen codex}" spl_rotate_pids "$1" 2>/dev/null | sed -n 1p
}

# spl_paused_proc_field PID N -> field N of /proc/PID/stat counted after the
# `(comm)` (1 state, 2 ppid, 3 pgrp, 20 starttime), nothing when unreadable.
spl_paused_proc_field() {
  local s
  [[ "$1" =~ ^[0-9]+$ ]] || return 0
  { read -r s <"${LEASE_PROC_ROOT:-/proc}/$1/stat"; } 2>/dev/null || return 0
  s="${s##*) }"
  awk -v n="$2" '{ print $n }' <<<"$s"
}

# spl_paused_sigstop_groups PID ONLY -> the comma list of process groups to
# signal: PID's own, then (ONLY empty) each descendant's. Never 0, 1 or the
# caller's own group.
spl_paused_sigstop_groups() {
  local pid="$1" only="$2" root="${LEASE_PROC_ROOT:-/proc}" mine out
  mine="$(spl_paused_pgid_self)"
  out="$(spl_paused_proc_field "$pid" 3)"
  [[ -n "$only" ]] || out+=$'\n'"$(spl_paused_descendant_groups "$root" "$pid")"
  awk -v m="$mine" 'NF && $1 ~ /^[0-9]+$/ && $1 > 1 && $1 != m && !s[$1]++' <<<"$out" | paste -sd,
}

# spl_paused_pgid_self -> this shell's process group (from the real /proc).
spl_paused_pgid_self() {
  local s
  { read -r s <"/proc/$$/stat"; } 2>/dev/null || return 0
  s="${s##*) }"
  awk '{ print $3 }' <<<"$s"
}

# spl_paused_descendant_groups ROOT PID -> the process group of every
# descendant of PID (the ppid chain of ROOT/<n>/stat), one per line. One awk,
# no fork per process (R7 N3).
spl_paused_descendant_groups() {
  local root="$1" pid="$2" d s n pp pg
  for d in "$root"/[0-9]*/stat; do
    { read -r s <"$d"; } 2>/dev/null || continue
    n="${d%/stat}" && n="${n##*/}"
    read -r _ pp pg _ <<<"${s##*) }"
    printf '%s %s %s\n' "$n" "$pp" "$pg"
  done | awk -v p="$pid" '{ par[$1] = $2; grp[$1] = $3 }
    END { for (c in par) { x = c; for (i = 0; i < 64 && x in par; i++) { x = par[x]; if (x == p) { print grp[c]; break } } } }'
}

# spl_paused_sigstop_union A B -> the comma lists A and B, each group once.
spl_paused_sigstop_union() {
  tr ',' '\n' <<<"$1,$2" | awk 'NF && !s[$1]++' | paste -sd,
}

# spl_paused_signal STOP|CONT PGID PID: the signal to the whole group, as the
# owner of PID (the box user may not signal the agent user's processes). No
# owner read (PID gone): no signal, rc 1 (R7 N1).
spl_paused_signal() {
  local sig="$1" g="$2" pid="$3" u
  [[ "$g" =~ ^[0-9]+$ ]] && (( g > 1 )) || return 1
  if [[ -n "${PAUSED_SIGSTOP_KILL_CMD:-}" ]]; then $PAUSED_SIGSTOP_KILL_CMD "$sig" "$g" "$pid"; return; fi
  u="$(stat -c %U "${LEASE_PROC_ROOT:-/proc}/$pid" 2>/dev/null)"
  [[ -n "$u" ]] || return 1
  if [[ "$u" == "$(id -un)" ]]; then kill -s "$sig" -- "-$g" 2>/dev/null; return; fi
  sudo -n -u "$u" kill -s "$sig" -- "-$g" </dev/null 2>/dev/null
}
