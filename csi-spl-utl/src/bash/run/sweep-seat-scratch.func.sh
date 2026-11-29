#!/usr/bin/env bash
# sweep-seat-scratch.func.sh - remove the per-seat scratch and Go caches that
# lanes left directly under the scratch root (default /mnt/data/tmp).
#
# Tracked by SPL-6812 (spec 102, epic SPL-2402). Lanes put GOCACHE, GOTMPDIR
# and review scratch there as <root>/<agent-id>-<what> (g-453-gocache,
# g388-s76-cache-base, c168-r7); no sweep removed them (2026-11-29: 42 GB of
# a 197 GB disk, 69 dirs of non-live agents, 18.05 GB, removed by hand).
#
# A direct child of the root is REMOVED (rm -rf --one-file-system, as root,
# DRY_RUN=0 only) when ALL of these hold, checked in this order:
#   1. its name starts with an agent id, [acgmoqu]-?NNN (g388-x is g-388);
#      a child with no id (node-v22.23.5-linux-x64) is never touched;
#   2. it is a directory, not a symlink (never followed);
#   3. it is on the root's filesystem, and no mount has it, or a path under
#      it, as its target (findmnt; a findmnt that fails keeps the dir);
#   4. that id is live on no box: registry.tsv, this box's tmux windows and
#      the fleet lane map (the hub answering); a source that does not answer
#      refuses the whole run, nothing removed;
#   5. nothing under it was modified within SEAT_SCRATCH_AGE_H hours;
#   6. no process holds a file under it: lsof +D when lsof is installed, else
#      the same facts read from /proc (every process's cwd, root, open fds and
#      mapped files).
# Checks 2, 3 and 6 run again just before the rm.
# DRY_RUN=1 (default) prints a PLAN line per dir with its size and idle age,
# a KEEP line per kept agent dir with its reason, then one summary line.
#
# Exit: 0 nothing failed, whether or not a dir was (or would be) removed (the
# summary says how many); 1 a removal failed; 2 a bad setting, no root, no
# lsof, no findmnt, no sudo, SEAT_SCRATCH_SUDO=0 as non-root without the test
# flag SEAT_SCRATCH_OWN_PROCS=1, or a live-id source did not answer (nothing
# removed).
#------------------------------------------------------------------------------
# @description Remove the per-seat scratch and Go cache dirs (<agent-id>-*) under /mnt/data/tmp of agents live on no box: idle 24 h, unheld, same filesystem.
# @param DRY_RUN (optional) - 1 (default) plans only; 0 removes
# @param SEAT_SCRATCH_ROOT (optional) - the scratch root, default /mnt/data/tmp
# @param SEAT_SCRATCH_AGE_H (optional) - idle hours before removal, default 24
# @param SEAT_SCRATCH_SUDO (optional) - 1 (default) find, du, lsof and rm as root; 0 as this user (tests, needs SEAT_SCRATCH_OWN_PROCS=1 unless root)
# @param SEAT_SCRATCH_OWN_PROCS (optional) - tests: 1 lets SEAT_SCRATCH_SUDO=0 run as non-root, whose open-file check sees only this user's processes
# @param SEAT_SCRATCH_LIVE_IDS (optional) - tests: the live ids, space separated; unset = registry + tmux + lane map
# @param SEAT_SCRATCH_LSOF (optional) - the lsof command, or proc for the /proc scan; default lsof when installed, else proc
# @param SEAT_SCRATCH_TMUX (optional) - the tmux command, default tmux
# @param SEAT_SCRATCH_STAT (optional) - the stat command, default stat (tests: a fake device)
# @param SEAT_SCRATCH_FINDMNT (optional) - the findmnt command, default findmnt (tests: fake mounts)
# @param SEAT_SCRATCH_LANE_MAP (optional) - default the orc lane-map.sh
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example cd csi-spl-utl && ./run -a do_sweep_seat_scratch
# @example cd csi-spl-utl && DRY_RUN=0 ./run -a do_sweep_seat_scratch
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

# The steps below read and set the locals of do_sweep_seat_scratch by bash
# dynamic scope: dry, root, root_dev, age_h, now, sudo_on, lsof, stat_c, fm_c,
# live (map), the n_* counters, total, failed.

# _sss_root CMD...: CMD as root when SEAT_SCRATCH_SUDO=1 and not root.
_sss_root() {
  if [[ "$sudo_on" == 1 && "$(id -u)" != 0 ]]; then sudo -n -- "$@"; else "$@"; fi
}

# _sss_id NAME: the normalised agent id NAME starts with, or nothing.
_sss_id() {
  [[ "${1,,}" =~ ^([acgmoqu])-?([0-9]{3})([^0-9]|$) ]] && printf '%s-%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

# _sss_add_live WORD...: each word's agent id (after any "<tag>: ") is live.
_sss_add_live() {
  local w x
  for w in "$@"; do x="$(_sss_id "${w##*: }")"; [[ -n "$x" ]] && live["$x"]=1; done
  return 0
}

# _sss_lane_map_ids: the live ids of the fleet lane map; fails unless the hub
# answered.
_sss_lane_map_ids() {
  local lm
  lm="$(timeout 120 bash "${SEAT_SCRATCH_LANE_MAP:-$PROJ_PATH/../csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh}" list --all --json 2>/dev/null)" || return 1
  python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
if d.get("hub") != "ok": sys.exit(3)
out = [l.get("agent_id", "") for l in d.get("lanes") or [] if l.get("state") == "live"]
for b in d.get("load") or []: out += (b.get("busy_ids") or []) + (b.get("seat_ids") or [])
print(" ".join(out))' <<<"$lm" 2>/dev/null
}

# _sss_live: fill live from the test list, or from every source; 2 when one
# of them does not answer.
_sss_live() {
  local reg="${SPOOL_ROOT:-/var/spool-hub}/registry.tsv" wins ids
  local -a tm
  if [[ -n "${SEAT_SCRATCH_LIVE_IDS+set}" ]]; then
    # shellcheck disable=SC2086  # one word per id
    _sss_add_live $SEAT_SCRATCH_LIVE_IDS
    return 0
  fi
  [[ -r "$reg" ]] || { do_log "FATAL cannot read $reg: no live-agent guard, nothing removed"; return 2; }
  # shellcheck disable=SC2046  # one word per registry row
  _sss_add_live $(cut -f1 "$reg" | sed 's/@.*//')
  read -ra tm <<<"${SEAT_SCRATCH_TMUX:-tmux}"
  wins="$("${tm[@]}" -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(stat -c %u "$reg")/default}" list-windows -a -F '#{window_name}' 2>/dev/null)" \
    || { do_log "FATAL cannot list this box's tmux windows: no live-agent guard, nothing removed"; return 2; }
  # shellcheck disable=SC2046  # one word per window name part
  _sss_add_live $(tr -c 'A-Za-z0-9-\n' ' ' <<<"$wins")
  ids="$(_sss_lane_map_ids)" || { do_log "FATAL the fleet lane map or the hub did not answer: other boxes unread, nothing removed"; return 2; }
  # shellcheck disable=SC2086  # one word per id
  _sss_add_live $ids
}

# _sss_human <bytes>: 1234567890 -> 1.23 GB.
_sss_human() {
  awk -v b="$1" 'BEGIN { if (b >= 1e9) printf "%.2f GB\n", b / 1e9; else if (b >= 1e6) printf "%.1f MB\n", b / 1e6; else printf "%d B\n", b }'
}

# _sss_held DIR: true when a process holds a file under DIR: lsof +D, or
# with SEAT_SCRATCH_LSOF=proc the cwd, root, fd and map_files links in /proc.
# find exits 1 when a pid ends during the walk (or a /proc dir is unreadable):
# under ./run's pipefail that status would mask awk's match, so the verdict is
# awk's alone ("|| true" on find).
_sss_held() {
  if [[ "${lsof[0]}" != proc ]]; then
    [[ -n "$(_sss_root "${lsof[@]}" -w +D "$1" 2>/dev/null | sed 1d)" ]]
    return
  fi
  { _sss_root find /proc -mindepth 2 -maxdepth 3 \( -path '/proc/[0-9]*/cwd' -o -path '/proc/[0-9]*/root' \
    -o -path '/proc/[0-9]*/fd/*' -o -path '/proc/[0-9]*/map_files/*' \) -printf '%l\n' 2>/dev/null || true; } \
    | awk -v d="$1" '$0 == d || index($0, d "/") == 1 { f = 1 } END { exit !f }'
}

# _sss_newest DIR: the epoch of the newest mtime under DIR (DIR included).
_sss_newest() {
  _sss_root find "$1" -xdev -printf '%T@\n' 2>/dev/null | awk '{ t = int($1); if (t > m) m = t } END { print m + 0 }'
}

# _sss_fs DIR: nothing when DIR is a directory (not a symlink) on the root's
# filesystem that no mount targets, itself or under it; else the KEEP reason.
# findmnt -r writes \xHH for a space and the like: decoded before comparing.
_sss_fs() {
  local p="$1" m t
  if [[ -L "$p" ]]; then echo symlink; return; fi
  if [[ ! -d "$p" ]]; then echo not-a-dir; return; fi
  if [[ "$("${stat_c[@]}" -c %d -- "$p" 2>/dev/null)" != "$root_dev" ]]; then echo other-fs; return; fi
  m="$("${fm_c[@]}" -rn -o TARGET 2>/dev/null)" || { echo "mount-unknown, findmnt failed"; return; }
  while IFS= read -r t; do
    printf -v t '%b' "$t"
    if [[ "$t" == "$p" ]]; then echo mount-on; return; fi
    if [[ "$t" == "$p"/* ]]; then echo mount-under; return; fi
  done <<<"$m"
}

# _sss_judge PATH NAME: "KEEP <reason>" or "GO <newest epoch>".
_sss_judge() {
  local p="$1" id newest fs
  id="$(_sss_id "$2")"
  if [[ -z "$id" ]]; then echo "KEEP no-agent-id"; return; fi
  fs="$(_sss_fs "$p")"
  if [[ -n "$fs" ]]; then echo "KEEP $fs"; return; fi
  if [[ -n "${live[$id]:-}" ]]; then echo "KEEP live-id $id"; return; fi
  newest="$(_sss_newest "$p")"
  if (( newest > now - age_h * 3600 )); then echo "KEEP recent, modified $(( (now - newest) / 60 )) min ago"; return; fi
  if _sss_held "$p"; then echo "KEEP open-file"; return; fi
  echo "GO $newest"
}

# _sss_one PATH NAME: keep, plan or remove one child; counts it.
_sss_one() {
  local p="$1" verdict why bytes idle verb=PLAN out fs
  verdict="$(_sss_judge "$p" "$2")"
  why="${verdict#* }"
  if [[ "$verdict" == KEEP* ]]; then
    case "$why" in
      no-agent-id) n_noid=$((n_noid + 1)); return 0 ;;
      live-id*) n_live=$((n_live + 1)) ;;
      recent*) n_recent=$((n_recent + 1)) ;;
      open-file) n_open=$((n_open + 1)) ;;
      *) n_other=$((n_other + 1)) ;;
    esac
    do_log "INFO KEEP $p: $why"
    return 0
  fi
  bytes="$(_sss_root du -sxB1 -- "$p" 2>/dev/null | cut -f1)"
  idle=$(( (now - why) / 3600 ))
  if [[ "$dry" == 0 ]]; then
    verb=DO
    fs="$(_sss_fs "$p")"
    if [[ -n "$fs" ]]; then do_log "INFO KEEP $p: $fs (at the rm)"; n_other=$((n_other + 1)); return 0; fi
    if _sss_held "$p"; then do_log "INFO KEEP $p: open-file (at the rm)"; n_open=$((n_open + 1)); return 0; fi
    if ! out="$(_sss_root rm -rf --one-file-system -- "$p" 2>&1)" || [[ -e "$p" ]]; then
      do_log "WARN cannot remove $p: ${out:0:200}"
      failed=$((failed + 1))
      return 0
    fi
  fi
  do_log "INFO $verb remove $p ($(_sss_human "${bytes:-0}"), idle ${idle} h)"
  n_done=$((n_done + 1)) total=$((total + ${bytes:-0}))
}

# _sss_settings: validate the settings, the root and the tools; 2 on a fault.
_sss_settings() {
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 2; }
  [[ "$age_h" =~ ^[0-9]+$ ]] && ((age_h >= 1)) || { do_log "FATAL SEAT_SCRATCH_AGE_H must be a whole number >= 1, got '$age_h'"; return 2; }
  [[ "$sudo_on" == 0 || "$sudo_on" == 1 ]] || { do_log "FATAL SEAT_SCRATCH_SUDO must be 0 or 1, got '$sudo_on'"; return 2; }
  [[ -d "$root" && ! -L "$root" ]] || { do_log "FATAL no scratch root dir $root"; return 2; }
  root="$(readlink -f "$root")"
  [[ "$root" != / ]] || { do_log "FATAL the scratch root cannot be /"; return 2; }
  [[ "${lsof[0]}" == proc ]] || command -v "${lsof[0]}" >/dev/null || { do_log "FATAL no ${lsof[0]}: cannot prove no open file, nothing removed"; return 2; }
  command -v "${fm_c[0]}" >/dev/null || { do_log "FATAL no ${fm_c[0]}: cannot prove no mount on a dir, nothing removed"; return 2; }
  if [[ "$sudo_on" == 0 && "$(id -u)" != 0 && "${SEAT_SCRATCH_OWN_PROCS:-0}" != 1 ]]; then
    do_log "FATAL SEAT_SCRATCH_SUDO=0 as $(id -un): the open-file check would miss other users' processes, nothing removed (tests: SEAT_SCRATCH_OWN_PROCS=1)"
    return 2
  fi
  if [[ "$sudo_on" == 1 && "$(id -u)" != 0 ]] && ! sudo -n true 2>/dev/null; then
    do_log "FATAL no sudo -n: cannot read every process's open files, nothing removed"
    return 2
  fi
  root_dev="$("${stat_c[@]}" -c %d -- "$root" 2>/dev/null)" && [[ -n "$root_dev" ]] || { do_log "FATAL cannot stat $root"; return 2; }
}

do_sweep_seat_scratch() {
  local dry="${DRY_RUN:-1}" root="${SEAT_SCRATCH_ROOT:-/mnt/data/tmp}" age_h="${SEAT_SCRATCH_AGE_H:-24}"
  local sudo_on="${SEAT_SCRATCH_SUDO:-1}" now root_dev="" p
  local -a lsof stat_c fm_c
  read -ra lsof <<<"${SEAT_SCRATCH_LSOF:-$(command -v lsof >/dev/null && echo lsof || echo proc)}"
  read -ra stat_c <<<"${SEAT_SCRATCH_STAT:-stat}"
  read -ra fm_c <<<"${SEAT_SCRATCH_FINDMNT:-findmnt}"
  _sss_settings || return 2
  now="$(date +%s)"
  local -A live=()
  _sss_live || return 2
  local n_done=0 n_noid=0 n_live=0 n_recent=0 n_open=0 n_other=0 total=0 failed=0
  do_log "INFO START sweep-seat-scratch root=$root dry_run=$dry age_h=$age_h live_ids=${#live[@]} open_check=${lsof[0]##*/}$([[ "$sudo_on" == 0 && "$(id -u)" != 0 ]] && echo ",own-processes-only")"
  while IFS= read -r -d '' p; do
    _sss_one "$p" "${p##*/}"
  done < <(find "$root" -mindepth 1 -maxdepth 1 -print0 2>/dev/null | sort -z)
  do_log "INFO sweep-seat-scratch: $([[ "$dry" == 0 ]] && echo removed || echo would remove) $n_done dir(s) of agents live on no box idle over ${age_h} h, total $(_sss_human "$total"); kept $n_live live, $n_recent recent, $n_open open, $n_other other (symlink, not a dir, other fs, mount), $n_noid with no agent id; failed $failed"
  ((failed > 0)) && return 1
  return 0
}
