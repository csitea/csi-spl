#!/usr/bin/env bash
# Who is calling: the agent id read from a process chain, and whether an id is
# a role seat. Used by spool-send.sh (send_from_guard, SPL-3654, SPL-7850:
# send_caller_proof) and by do_spl_sender_audit (SPL-5136: send_chain_caller).
# The why is above send_from_guard. Needs spool-env.inc.sh sourced first.
_spool_caller_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# A role seat (001-003, or an id lease.conf names) takes every topic by design.
send_role_seat() {  # ID
  spl_is_role_seat "$1" && return 0
  grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null
}

# A role seat's id the seat has LEFT (SPL-9721): a vendor failover or its end
# moved the seat to another letter of the same number. 0 only on proof: lease.conf
# does not name ID, ID has no dir of its own, and another letter's id has one.
send_role_seat_left() {  # ID
  local d
  ! grep -qxE "LEASE_(MASTER|FAILOVER|ORCH)=$1" "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null || return 1
  [ ! -d "$SPOOL_ROOT/$1" ] || [ -L "$SPOOL_ROOT/$1" ] || return 1
  for d in "$SPOOL_ROOT"/[a-z]"${1#?}"; do [ -d "$d" ] && [ ! -L "$d" ] && return 0; done
  return 1
}

# The caller's pids, itself first, up to (not into) the tmux server or pid 1.
# Builtins only (no cat / awk per pid): every send walks it (SPL-7850).
send_caller_chain() {  # ROOT PID
  local root="$1" pid="$2" n=0 comm k v ppid
  while [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] && [ "$n" -lt 64 ]; do
    { read -r comm 2>/dev/null <"$root/$pid/comm"; } 2>/dev/null || break
    case "$comm" in tmux*) break ;; esac
    echo "$pid"
    ppid=""
    { while read -r k v; do [ "$k" = PPid: ] && { ppid="$v"; break; }; done 2>/dev/null <"$root/$pid/status"; } 2>/dev/null
    pid="$ppid"
    n=$((n + 1))
  done
}

# The agent id of the outermost pid of CHAIN whose environ carries one. A
# root-owned hop (sudo, su) holds a copy of its parent's environ: skipped, so
# no read needs root.
send_caller_env_id() {  # ROOT CHAIN
  local root="$1" p v id="" own=()
  local -A by=()
  for p in $2; do [ "$(stat -c %u "$root/$p" 2>/dev/null)" = 0 ] || own+=("$p"); done
  [ "${#own[@]}" -gt 0 ] || return 0
  declare -F spool_proc_env_get >/dev/null || . "$_spool_caller_dir/proc-owner.inc.sh"
  while read -r p v; do
    [ -n "${by[$p]:-}" ] || by[$p]="$(_spool_bare_agent_id "$v")"
  done < <(spool_proc_env_get "$root" SPOOL_AGENT_ID "${own[@]}" 2>/dev/null
           spool_proc_env_get "$root" MCP_BOT_AGENT_ID "${own[@]}" 2>/dev/null)
  for p in "${own[@]}"; do [ -n "${by[$p]:-}" ] && id="${by[$p]}"; done
  printf '%s' "$id"
}

# The agent id the window of the first tmux pane in CHAIN is named for.
send_caller_pane_id() {  # CHAIN
  local p pid w
  local -A win=()
  spool_tmux_argv
  while IFS=$'\t' read -r pid w; do
    [ -n "$pid" ] && win[$pid]="$w"
  done < <(timeout 5 "${SPOOL_TM[@]}" list-panes -a -F '#{pane_pid}	#{window_name}' 2>/dev/null)
  for p in $1; do
    [ -n "${win[$p]+x}" ] && { spool_id_of_window "${win[$p]}"; return 0; }
  done
  return 0
}

# "<id> <how>" of the agent running CHAIN, or nothing.
send_chain_caller() {  # ROOT CHAIN
  local id
  id="$(send_caller_env_id "$1" "$2")"
  [ -n "$id" ] && { echo "$id environ"; return 0; }
  id="$(send_caller_pane_id "$2")"
  [ -n "$id" ] && echo "$id pane"
  return 0
}

# ---- the caller's PROVEN identity (SPL-7850) --------------------------------
# SPL-3654 trusted any agent id in the chain and a chain with none, so a
# detached process, the env it set, or a cron-less shell sent as any seat.
# The proof (spool-send.sh send_from_guard):
#   - the chain reaches a tmux pane (every agent's does: its CLI runs in its
#     window): the id is that window's, a rotation's "-NNNNZ-retiring" suffix
#     dropped. The environ is not read: a process in a window is that
#     window's, whatever it exports, and the sudo hop to read another user's
#     environ cost 0.35 s a send (measured on sat, 2026-12-13, n=3).
#     The window `gc@<box>` is the box GC.
#   - it reaches no pane: a box job only, its own process in the cron unit's
#     cgroup (cron.service / crond.service: cron-no-stack.sh detaches every
#     job, so the cron parent is gone by then; the cgroup stays). A box with
#     no systemd cgroup: a cron process in the chain.
#   - anything else (a detached process, a human's shell outside tmux, a
#     tmux window that names no agent) proves nothing.
# Prints "<id> pane", "job <how>", "gc window" or "- <why>"; nothing only
# when the seam has no fake /proc. MODE "seam" (the caller's choice, for a
# sandbox root under SPOOL_TEST=1 only) reads SPOOL_FROM_GUARD_PROC from
# SPOOL_FROM_GUARD_PID; anything else reads the real /proc from $$.
send_caller_proof() {  # [MODE]
  local root=/proc pid=$$ chain last k v top="" comm="" env
  if [ "${1:-real}" = seam ]; then root="${SPOOL_FROM_GUARD_PROC:-}"; pid="${SPOOL_FROM_GUARD_PID:-$$}"; fi
  [ -n "$root" ] || return 0
  chain="$(send_caller_chain "$root" "$pid")"
  [ -n "$chain" ] || { echo "- no-process"; return 0; }
  last="${chain##*$'\n'}"
  { while read -r k v; do [ "$k" = PPid: ] && { top="$v"; break; }; done 2>/dev/null <"$root/$last/status"; } 2>/dev/null
  { read -r comm 2>/dev/null <"$root/${top:-0}/comm"; } 2>/dev/null
  if [[ "$comm" == tmux* ]]; then
    send_pane_proof "$last"
  elif send_box_job "$root" "$pid" "$chain"; then
    echo "job ${SEND_JOB_HOW:-cron}"
  else
    env="$(send_caller_env_id "$root" "$chain")"
    echo "- detached from any agent's window${env:+ (its environ says ${env})}, and no cron job"
  fi
}

# "<id> pane" from the window of pane PANE_PID.
send_pane_proof() {  # PANE_PID
  local w="" wid
  spool_tmux_argv
  w="$(timeout 5 "${SPOOL_TM[@]}" list-panes -a -F '#{pane_pid}	#{window_name}' 2>/dev/null |
       awk -F'\t' -v p="$1" '$1 == p { print $2; exit }')"
  [ -n "$w" ] || { echo "- tmux, in no pane of its own"; return 0; }
  [[ "$w" =~ ^(.*)-[0-9]{4}Z-retiring$ ]] && w="${BASH_REMATCH[1]}"
  wid="$(spool_id_of_window "$w")"
  [ -n "$wid" ] && { echo "$wid pane"; return 0; }
  [[ "$w" =~ ^gc@[a-z0-9][a-z0-9-]*$ ]] && { echo "gc window"; return 0; }
  echo "- its tmux window '${w}' names no agent"
}

# 0 when PID is a box job: in the system cron unit's cgroup, or (no systemd cgroup)
# a cron process in CHAIN. Sets SEND_JOB_HOW.
send_box_job() {  # ROOT PID CHAIN
  local cg="" l p comm
  { while IFS= read -r l; do cg+="$l"$'\n'; done 2>/dev/null <"$1/$2/cgroup"; } 2>/dev/null
  if [[ "$cg" == *.slice* || "$cg" == *.service* || "$cg" == *.scope* ]]; then
    SEND_JOB_HOW=cgroup
    # the SYSTEM cron unit only: a whole line ending in :/system.slice/cron.service.
    # `systemd-run --user --unit=cron.service` lands in
    # .../user@<uid>.service/app.slice/cron.service, which any lane can start (R7 W1).
    [[ $'\n'"$cg" =~ $'\n'[0-9]+:[^:$'\n']*:/system\.slice/(cron|crond)\.service$'\n' ]]
    return
  fi
  SEND_JOB_HOW=cron-parent
  for p in $3; do
    comm=""
    { read -r comm 2>/dev/null <"$1/$p/comm"; } 2>/dev/null
    [[ "$comm" =~ ^(cron|crond|CRON)$ ]] && return 0
  done
  return 1
}
