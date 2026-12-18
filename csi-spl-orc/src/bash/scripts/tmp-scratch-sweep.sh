#!/usr/bin/env bash
# tmp-scratch-sweep.sh — remove the Claude Code scratch dirs of DEAD sessions
# from the shared /tmp tmpfs, so agent leftovers cannot fill it under the CI
# runners that share it (workflow 10 run 37031322430: "no space left on
# device"; /tmp/claude-<uid> held 15 GB of 24 GB used, 2026-10-02).
#
# Claude Code keeps one dir per session, in one of two layouts:
#   - <root>/<project-slug>/<session-uuid>/ (scratchpad, tasks; up to 2.1.3xx)
#   - <root>/s/<id>/ (2.1.346 on, SPL-8370): <id> is 12 digits, the first 8
#     bytes of sha256(<session-uuid>) read big-endian, mod 10^12, zero-padded
#     (s_ids below). Measured on a box running 2.1.346, 2026-12-18: 61 of 156
#     s/ dirs are named so by a transcript ~/.claude/projects/*/<uuid>.jsonl;
#     the other 95 match no transcript (sessions that keep none); none
#     contradicts it.
# A session dir is removed only when ALL hold:
#   - its name is a session uuid (or s/<12 digits>), it is a real dir (no
#     symlink) owned by us;
#   - no live session claims it: a pid in <sessions>/*.json that still runs
#     with that sessionId, or a running process of ours whose command line
#     names the uuid (a --resume); an s/<id> dir is that of a live uuid when
#     <id> is the uuid's s_ids name;
#   - no running process we can read has its cwd, an open file or a command
#     line argument under it;
#   - nothing under it changed in the last SCRATCH_SWEEP_AGE_H hours.
# A sessions dir that cannot be read decides nothing (exit 2). A project dir
# left empty by the sweep is removed too (never <root>/s). Nothing else under
# the root, and nothing outside it, is ever touched.
#
# The age is 2 h, not 24 (sat, 2026-10-31 23:07Z: /tmp had 3658 inodes free
# of 1048576 at 54% bytes used; every lane rotates about hourly and leaves a
# dead dir of up to 100k inodes, and a day of them filled the tmpfs).
#
# Inode guard: when the root's free inodes are below SCRATCH_INODE_MIN_FREE_PCT
# percent after the age pass, the dead dirs (same claim check) idle at least
# SCRATCH_PRESSURE_AGE_M minutes go too, oldest first, until the free inodes
# (projected: those freed by each dir, du --inodes) reach the threshold.
# A dir whose du --inodes fails or prints no number stops that pass (one
# PRESSURE WARN line): a count of 0 would plan every candidate. A df row
# whose inode total or IFree is not a number reads as "0 0": no guard.
#
# Installed by do_tmp_scratch_sweep_install_cron as ONE line tagged
# `# csi-spl:tmp-scratch-sweep`; one PLAN|REMOVE / KEEP line per session dir.
#
# The scratch is the AGENT user's (SPL-4463): /tmp/claude-<uid> is mode 0700,
# so a sweep run as anyone else reads nothing. The agent user is
# SPOOL_AGENT_USER, else the SPOOL_AGENT_USER= line of the box config
# (SPOOL_BOX_ENV, default $SPOOL_ROOT/box.env), else the running user. Run as
# another user, the sweep runs itself again as the agent user (sudo -n -u,
# its root and sessions resolved from the agent user's uid and home), or
# refuses when it cannot.
#
#   DRY_RUN=1 (default) | 0
#   SPOOL_AGENT_USER            the user whose scratch is swept (above)
#   SCRATCH_ROOT                default /tmp/claude-<agent uid>
#   SCRATCH_SESSIONS            default <agent home>/.claude/sessions
#   SCRATCH_SUDO                default "sudo -n" (tests pass a fake)
#   SCRATCH_SWEEP_AGE_H         default 2
#   SCRATCH_INODE_MIN_FREE_PCT  default 10 (0 = no inode guard)
#   SCRATCH_PRESSURE_AGE_M      default 30
#   SCRATCH_DF                  default df (tests pass a fake)
#   SCRATCH_DU                  default du (tests pass a fake)
#
# Exit: 0 done; 2 usage or a refusal (nothing removed).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

dry="${DRY_RUN:-1}"
box_env="${SPOOL_BOX_ENV-${SPOOL_ROOT:-/var/spool-hub}/box.env}"
agent="${SPOOL_AGENT_USER:-}"
[[ -n "$agent" || -z "$box_env" || ! -r "$box_env" ]] \
  || agent="$(sed -n 's/^SPOOL_AGENT_USER=//p' "$box_env" | tail -1 | tr -d "\"'\r")"
agent="${agent:-$(id -un)}"
root="${SCRATCH_ROOT:-/tmp/claude-$(id -u "$agent" 2>/dev/null)}"
sessions="${SCRATCH_SESSIONS:-$(getent passwd "$agent" | cut -d: -f6)/.claude/sessions}"
age_h="${SCRATCH_SWEEP_AGE_H:-2}"
min_pct="${SCRATCH_INODE_MIN_FREE_PCT:-10}"
p_age_m="${SCRATCH_PRESSURE_AGE_M:-30}"
df_cmd="${SCRATCH_DF:-df}"
du_cmd="${SCRATCH_DU:-du}"
uuid_ere='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
refuse() { say "REFUSE $*: nothing removed"; exit 2; }
used() { "$df_cmd" -P "$root" | awk 'NR==2{print $5}'; }
# "<inodes> <free>" of the root's filesystem; "0 0" when it reports none or
# either field is not a number (a numeric total with IFree "-" is no count).
inodes() {
  "$df_cmd" -iP "$root" 2>/dev/null \
    | awk 'NR==2 && $2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ {print $2, $4; f=1} END{if(!f) print 0, 0}'
}
# inode_count <dir>: the inodes under <dir>; fails when du fails or prints no number.
inode_count() {
  local out
  out="$("$du_cmd" -s --inodes -- "$1" 2>/dev/null)" || return 1
  out="${out%%[[:space:]]*}"
  [[ "$out" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$out"
}

[[ "$dry" == 0 || "$dry" == 1 ]] || refuse "DRY_RUN must be 0 or 1, got '$dry'"
id -u "$agent" >/dev/null 2>&1 || refuse "no such agent user '$agent'"
if [[ "$agent" != "$(id -un)" && -z "${SCRATCH_AS_AGENT:-}" ]]; then
  # Run again as the agent user, once (SCRATCH_AS_AGENT), every knob set here
  # passed on resolved.
  args=(SCRATCH_AS_AGENT=1 SPOOL_AGENT_USER="$agent" HOME="$(getent passwd "$agent" | cut -d: -f6)" DRY_RUN="$dry"
        SCRATCH_ROOT="$root" SCRATCH_SESSIONS="$sessions")
  for v in SCRATCH_SWEEP_AGE_H SCRATCH_INODE_MIN_FREE_PCT SCRATCH_PRESSURE_AGE_M SCRATCH_DF SCRATCH_DU; do
    [[ -n "${!v:-}" ]] && args+=("$v=${!v}")
  done
  ${SCRATCH_SUDO:-sudo -n} -u "$agent" -- env "${args[@]}" bash "$(readlink -f "${BASH_SOURCE[0]}")" && exit 0
  rc=$?; (( rc == 2 )) && exit 2
  refuse "cannot run as the agent user $agent (sudo -n -u $agent: rc $rc)"
fi
[[ "$age_h" =~ ^[0-9]+$ ]] && (( age_h >= 1 )) || refuse "SCRATCH_SWEEP_AGE_H must be a whole number >= 1, got '$age_h'"
[[ "$min_pct" =~ ^[0-9]+$ ]] && (( min_pct <= 50 )) || refuse "SCRATCH_INODE_MIN_FREE_PCT must be 0..50, got '$min_pct'"
[[ "$p_age_m" =~ ^[0-9]+$ ]] && (( p_age_m >= 10 )) || refuse "SCRATCH_PRESSURE_AGE_M must be a whole number >= 10, got '$p_age_m'"
[[ -d "$root" && ! -L "$root" ]] || { say "OK no scratch root $root: nothing to sweep"; exit 0; }
[[ -O "$root" ]] || refuse "$root is not owned by $(id -un)"
[[ -d "$sessions" && -r "$sessions" && -x "$sessions" ]] || refuse "cannot read the live sessions in $sessions"

# s_ids UUID...: the s/<id> name of each session uuid, one per line.
s_ids() {
  python3 -c 'import hashlib, sys
for u in sys.argv[1:]:
    print(str(int.from_bytes(hashlib.sha256(u.encode()).digest()[:8], "big") % 10**12).zfill(12))' "$@"
}
# hold_path <path>: marks the session dir under the root that <path> is in.
declare -A held=()
hold_path() {
  local rel
  [[ "$1" == "$root/"* ]] || return 0
  rel="${1#"$root/"}"
  [[ "$rel" =~ ^(s/[0-9]{12}|[^/]+/${uuid_ere})(/|$) ]] && held["${BASH_REMATCH[1]}"]=1
  return 0
}

# The live session ids: a registry entry whose pid still runs, plus any uuid
# on the command line of a running process of ours.
declare -A live=() live_s=()
for f in "$sessions"/*.json; do
  [[ -f "$f" ]] || continue
  read -r pid sid < <(python3 -c 'import json,sys
try:
    d = json.load(open(sys.argv[1])); print(int(d["pid"]), d["sessionId"])
except Exception:
    print(0, "-")' "$f")
  [[ "$pid" != 0 && -d "/proc/$pid" ]] && live["$sid"]=1
done
for c in /proc/[0-9]*/cmdline; do
  [[ -O "$c" ]] || continue
  while IFS= read -r arg; do
    hold_path "$arg"
    while [[ "$arg" =~ ($uuid_ere) ]]; do
      live["${BASH_REMATCH[1]}"]=1; arg="${arg#*"${BASH_REMATCH[1]}"}"
    done
  done < <(tr '\0' '\n' <"$c" 2>/dev/null)
done
(( ${#live[@]} == 0 )) || while IFS= read -r s; do live_s["$s"]=1; done < <(s_ids "${!live[@]}")
# The cwd and open files of every process we can read (another user's are not
# readable: its dirs are not ours either).
while IFS= read -r l; do hold_path "$l"; done \
  < <(find /proc -mindepth 2 -maxdepth 3 \( -path '/proc/[0-9]*/cwd' -o -path '/proc/[0-9]*/fd/*' \) -printf '%l\n' 2>/dev/null | sort -u)

# remove_dir <dir> <why> [<inodes>]: PLAN in a dry run, else REMOVE (and an
# emptied project dir); counts it. Returns 1 when the removal failed.
n_rm=0 kb_rm=0 n_keep=0 in_rm=0
remove_dir() {
  local d="$1" why="$2" kb in="${3:-}"
  kb="$("$du_cmd" -sk -- "$d" 2>/dev/null | cut -f1)"; kb="${kb:-0}"
  [[ -n "$in" ]] || in="$(inode_count "$d")" || in=0
  if [[ "$dry" == 1 ]]; then
    say "PLAN remove ${kb}KB $d${why}"
  else
    rm -rf -- "$d" && say "REMOVE ${kb}KB $d${why}" || { say "WARN could not remove $d"; return 1; }
    [[ "${d%/*}" == "$root/s" ]] || { rmdir -- "${d%/*}" 2>/dev/null && say "REMOVE empty ${d%/*}"; }
  fi
  n_rm=$((n_rm + 1)); kb_rm=$((kb_rm + kb)); in_rm=$((in_rm + in))
}

read -r i_total i_free < <(inodes)  # before the sweep: freed inodes are added
say "START root=$root dry_run=$dry age_h=$age_h live_sessions=${#live[@]} used=$(used)"
recent=()  # dead dirs kept for age only: the inode guard's candidates
while IFS= read -r -d '' d; do
  sid="${d##*/}" rel="${d#"$root/"}"
  if [[ "$rel" =~ ^s/[0-9]{12}$ ]]; then is_live="${live_s[$sid]:-}"
  elif [[ "$sid" =~ ^${uuid_ere}$ ]]; then is_live="${live[$sid]:-}"
  else continue; fi
  [[ -O "$d" ]] || { say "KEEP not-ours $d"; n_keep=$((n_keep + 1)); continue; }
  if [[ -n "$is_live" ]]; then say "KEEP live $d"; n_keep=$((n_keep + 1)); continue; fi
  if [[ -n "${held[$rel]:-}" ]]; then say "KEEP in-use $d"; n_keep=$((n_keep + 1)); continue; fi
  if [[ -n "$(find "$d" -newermt "-${age_h} hours" -print -quit 2>/dev/null)" ]]; then
    say "KEEP recent $d"; n_keep=$((n_keep + 1)); recent+=("$d"); continue
  fi
  remove_dir "$d" "" || continue
done < <(find "$root" -mindepth 2 -maxdepth 2 -type d -print0)

want=$(( i_total * min_pct / 100 ))
if (( min_pct > 0 && i_total > 0 && i_free + in_rm < want )); then
  say "PRESSURE ifree=$((i_free + in_rm)) of $i_total want=$want: dead dirs idle >= ${p_age_m}m go, oldest first"
  # "<newest mtime> <dir>" of each candidate idle long enough, oldest first.
  p_stop=0
  while IFS= read -r line; do
    d="${line#* }"
    (( i_free + in_rm >= want )) && break
    if ! d_in="$(inode_count "$d")"; then
      say "PRESSURE WARN cannot count the inodes of $d: no more removal by pressure"; p_stop=1; break
    fi
    remove_dir "$d" " (inode pressure)" "$d_in" && n_keep=$((n_keep - 1))
  done < <(for d in "${recent[@]}"; do
      [[ -n "$(find "$d" -newermt "-${p_age_m} minutes" -print -quit 2>/dev/null)" ]] && continue
      printf '%s %s\n' "$(find "$d" -printf '%T@\n' 2>/dev/null | sort -n | tail -1)" "$d"
    done | sort -n)
  if (( p_stop )); then :
  elif (( i_free + in_rm >= want )); then say "PRESSURE OK ifree=$((i_free + in_rm)) >= $want"
  else say "PRESSURE WARN ifree=$((i_free + in_rm)) < $want: no more dead dirs idle >= ${p_age_m}m"; fi
fi
say "DONE $([[ "$dry" == 1 ]] && echo would-remove || echo removed)=$n_rm ($((kb_rm / 1024)) MB, $in_rm inodes) kept=$n_keep used=$(used) ifree~$(( i_free + in_rm ))/$i_total"
