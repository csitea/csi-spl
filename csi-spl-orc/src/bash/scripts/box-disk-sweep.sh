#!/usr/bin/env bash
# box-disk-sweep.sh - free this box's disk of data that is safe to remove,
# one step after the other (owner, HUM-10 t1 a5aeaef8, 2026-10-08: "remove
# data from the sandbox on a scheduled basis every 4th hour via cron").
# Each step is its own action with its own guards; this only runs them in
# order and prints the free space before and after:
#   sessions   spl-session-prune.sh   old transcripts of dead, unrestorable sessions
#   tmp        tmp-stale-sweep.sh     idle go-build / tmp.X / Test* / *-gocache in /tmp,
#                                     and dead lanes' <agent-id>-* dirs (unheld, 24 h)
#   worktrees  wt-dead-sweep.sh       clean, landed worktrees of agents that are gone
#   workdirs   csi-spl-utl do_sweep_workdirs  the finished lanes' worktrees, /tmp
#                                       scratch and /var/tmp leftovers the retire
#                                       listed in $SPOOL_ROOT/workdirs.tsv: older
#                                       than 24 h (6 h at <= 8% free, oldest first),
#                                       unheld, a worktree clean (SPL-2110)
#   seatscratch csi-spl-utl do_sweep_seat_scratch  the <agent-id>-* scratch and Go
#                                       cache dirs under /mnt/data/tmp of agents live
#                                       on no box, idle 24 h, unheld (SPL-6812);
#                                       OFF unless BOX_SWEEP_SEAT_SCRATCH=1
#   go         do_prune_go_build_cache  Go build-cache entries older than a day, each
#                                       cache cut to the level's cap, and the idle
#                                       go-build-<lane> caches of lanes not live
#   docker     prune-docker-images.sh   unused images + build cache older than BOX_SWEEP_DOCKER_UNTIL,
#                                       then the build cache down to its cap
#   journal    journal-sweep.sh         systemd journal down to BOX_SWEEP_JOURNAL_MAX (default 500M)
#   runners    runner-sweep.sh          idle runners only: _work/_temp files and _diag/*.log older
#                                       than BOX_SWEEP_RUNNER_AGE days (default 2); never
#                                       _work/<repo>, .runner or .credentials*
#   runlogs    run-log-sweep.sh         the ./run action logs ($HOME/var/log/<proj>/*.log)
#                                       older than 72 h (24 h low, 6 h crit), oldest
#                                       first, never one a process holds open (SPL-2649:
#                                       sat's held 8.8 GB, nothing pruned them); live
#                                       under DRY_RUN=0 since the orchestrator's first
#                                       live run (2026-10-21T21:54Z, sat: 61800 logs,
#                                       2420 MB, kept_open=0; SPL-2804);
#                                       BOX_SWEEP_RUNLOG_APPLY=0 keeps it a plan;
#                                       each agent user's own $HOME/var/log too, removed
#                                       AS that user (sudo -n -u; SPL-7110: sat's agent
#                                       user held 12.3 GB, 9.6 GB of it over 72 h)
#   vartmp     tmp-stale-sweep.sh       TMP_STALE_ANY=1 on /var/tmp and /var/tmp/claude (the ROOT disk): any
#                                       idle lane leftover, a live lane's name kept;
#                                       low / crit level only, idle 72 h / 24 h
#   logs       log-sweep.sh             forced rsyslog rotation when a log is over
#                                       BOX_SWEEP_LOG_MAX (256M), apt-get clean;
#                                       low / crit level only
#   homescratch csi-spl-utl do_sweep_home_review_scratch  old review copies of the
#                                       repo in the home of each runlogs user but root,
#                                       AS that user, in a clean environment, with that
#                                       action's own KEEP rules; once a day under the
#                                       gate; one HOME-SCRATCH line per user (SPL-10161);
#                                       OFF unless BOX_SWEEP_HOME_SCRATCH=1
# (2026-10-15: sat's / reached 88%, growing 1.5..3 GB a day: /var/tmp 6.9 GB
# of lane leftovers and /var/log/auth.log* 2.0 GB, neither swept before.)
# A failing step is a FAIL line and the next step still runs. One sweep at a
# time (flock); a second one started meanwhile skips.
#
# PRESSURE: the lowest free % of BOX_SWEEP_MOUNTS picks the level, and the
# level the limits (2026-10-09: /mnt/data filled at 1.5..4 GB/h while the
# fixed 72h / 1440 min limits found ~0 to remove, and the disk hit 100%):
#   level   free %                 docker until   go cache age   go cap   gate
#   normal  >= LOW (15)            72h            1440 min       8 GB     every 4 h
#   low     <  LOW                 12h            360 min        3 GB     every tick
#   crit    <  CRIT (7)            2h             60 min         1 GB     every tick
# The go cap is per user cache, oldest files first (2026-10-19: sat's two
# agent users' caches held 8.2 + 3.8 GB, every byte under 6 h old, so the
# age limit freed 0 MB at 93% and the 8 GB cap was never reached).
# The go step WAITS up to BOX_SWEEP_GO_LOCK_WAIT_S for the go-cache-prune
# lock, and a lock still held after it is a FAIL step (2026-10-19 23:45Z:
# the every-5-min go-cache-prune cron held it, the step stopped at once
# with an INFO line, logged STEP-OK and freed 0 of a planned 5.9 GB).
# The busy-CI wait and the in-use image pins of the docker step still apply.
# At EVERY level the build cache is then cut to BOX_SWEEP_BUILDER_CAP_PCT
# (10) % of the docker disk's size, whatever its age (2026-10-11: sat's
# 25 GB of cache was nearly all under 12 h old, the low-level prune freed
# 0 B and /mnt/data reached 93%; the main box held 144 GB on an 889G disk).
# A crit sweep that leaves the disk under CRIT sends ONE note to the
# orchestrator (task disk-sweep-<box>), again only after free went back up.
#
# FAST DROP (SPL-5837, 2026-11-17): a lane's ad hoc docker container wrote
# 468 GB in 90 min; / fell 35 -> 27 -> 18 -> 7 -> 0% free on four ticks, the
# normal gate skipped the first two, and the low sweep that started at 7%
# spent 10 min in the sessions step (94 MB) before the disk was full. Nobody
# knew the writer until the container ended. So, on every tick, before the
# gate:
#   - the free % is recorded ($lock.last-free); when it fell by
#     BOX_SWEEP_DROP_PCT (5) or more since a record younger than
#     BOX_SWEEP_DROP_WINDOW_MIN (35), the level is at least low, and crit when
#     one more such drop would take it under CRIT;
#   - disk-top-writers.sh names the cgroups (docker:<container>, a service,
#     user.slice) that wrote over 1 GB since the last tick; at low / crit
#     each is a TOP-WRITER line, and a fast drop sends ONE note to the
#     orchestrator naming them (again only after a tick without a fast drop);
#   - at low / crit the sessions step runs last: it is slow and frees little.
#
# Installed by do_box_disk_sweep_install_cron as ONE line in the box user's
# crontab, every 15 minutes with BOX_SWEEP_GATE=1, tagged
# `# csi-spl:box-disk-sweep`: a normal-level tick runs only when the last
# normal run is BOX_SWEEP_EVERY_MIN (240) old; a low / crit tick always runs.
# A skipped tick still runs the workdirs step with WORKDIR_SWEEP_PRESS_ONLY=1:
# it does nothing unless the lane worktrees' disk is over cnf
# env.box.workdir_sweep.press_used_pct (SPL-9907: / rose 8% between two sweeps).
#
#   DRY_RUN=1 (default) | 0           passed to every step
#   BOX_SWEEP_STEPS        default "sessions tmp worktrees workdirs seatscratch go docker journal runners runlogs vartmp logs homescratch"
#   BOX_SWEEP_SEAT_SCRATCH default 0: the seatscratch step is skipped; 1 runs it with DRY_RUN
#   BOX_SWEEP_HOME_SCRATCH default 0: the homescratch step is skipped; 1 runs it with DRY_RUN,
#                          under BOX_SWEEP_GATE=1 at most once in 1440 min, counted from its
#                          last start, a failed one too ($lock.home-scratch.<DRY_RUN>)
#   BOX_SWEEP_JOURNAL_MAX  default 500M (journalctl --vacuum-size)
#   BOX_SWEEP_RUNNER_ROOT  default /srv/gh-runner
#   BOX_SWEEP_RUNNER_AGE   default 2 (days); idle runners only
#   BOX_SWEEP_RUNLOG_ROOTS default "$HOME/var/log" (run-log-sweep.sh's RUN_LOG_SWEEP_ROOTS),
#                          the running user's roots
#   BOX_SWEEP_RUNLOG_USERS default the running user, SPOOL_AGENT_USER (env, else the
#                          box config) and the SPOOL_ROOT_GROUP (spool-agents) members
#                          but system accounts (uid under UID_MIN) and names with no
#                          passwd entry: one SKIP line names those (SPL-10233);
#                          each other user's <home>/var/log is swept as that user
#                          (sudo -n -u). Under SPOOL_TEST=1 the default is the running user only
#   BOX_SWEEP_SUDO         the run-as prefix (tests), default "sudo -n"
#   BOX_SWEEP_GETENT       the passwd / group lookup (tests), default getent
#   BOX_SWEEP_LOGIN_DEFS   where UID_MIN is read (tests), default /etc/login.defs; else 1000
#   BOX_SWEEP_RUNLOG_AGE_H default 72; BOX_SWEEP_LOW_RUNLOG_AGE_H / _CRIT_RUNLOG_AGE_H 24 / 6
#   BOX_SWEEP_RUNLOG_APPLY default 1: the runlogs step gets DRY_RUN; 0 = it only plans (off switch)
#   BOX_SWEEP_DOCKER_UNTIL default 72h (the session age, AGE_DAYS=3)
#   BOX_SWEEP_GO_AGE_MIN   default 1440
#   BOX_SWEEP_VARTMP_ROOT  default "/var/tmp /var/tmp/claude": each root that exists
#                          (2026-11-17: 563 idle lane dirs, 20.7 GB, sat in /var/tmp/claude,
#                          one level below what the step read; SPL-5837)
#   BOX_SWEEP_LOW_VARTMP_AGE_H / _CRIT_VARTMP_AGE_H      default 72 / 24
#   BOX_SWEEP_LOG_MAX      default 256M (log-sweep.sh's LOG_SWEEP_MAX)
#   BOX_SWEEP_LOW_FREE_PCT / _CRIT_FREE_PCT              default 15 / 7
#   BOX_SWEEP_LOW_DOCKER_UNTIL / _CRIT_DOCKER_UNTIL      default 12h / 2h
#   BOX_SWEEP_LOW_GO_AGE_MIN / _CRIT_GO_AGE_MIN          default 360 / 60
#   BOX_SWEEP_GO_CAP_GB    default 8 (the go step's GO_CACHE_CAP_GB; 0 = no cap)
#   BOX_SWEEP_LOW_GO_CAP_GB / _CRIT_GO_CAP_GB            default 3 / 1
#   BOX_SWEEP_GO_LOCK_WAIT_S default 300 (the go step's GO_CACHE_LOCK_WAIT)
#   BOX_SWEEP_BUILDER_CAP_PCT default 10 (0 = no cap), the docker step's
#                          PRUNE_BUILDER_CAP_PCT
#   BOX_SWEEP_DROP_PCT     default 5 (0 = off): a fall of free % per tick that escalates
#   BOX_SWEEP_DROP_WINDOW_MIN default 35: how old the last record may be
#   BOX_SWEEP_PREV_FREE_PCT  the last tick's free % (tests: a planted value)
#   BOX_SWEEP_WRITERS      the top-writers command (tests), default disk-top-writers.sh
#   BOX_SWEEP_GATE         1: skip a normal-level tick younger than
#                          BOX_SWEEP_EVERY_MIN (240); default 0 (always run)
#   BOX_SWEEP_FREE_PCT     the measured free % (tests: a planted value)
#   BOX_SWEEP_SEND         the note sender (tests), default spool-send.sh
#   BOX_SWEEP_NOTE=0       no note
#   BOX_SWEEP_LOCK         default <log dir or /tmp>/box-disk-sweep.lock
#   BOX_SWEEP_MOUNTS       default "/ /mnt/data /tmp" (those that exist)
#   BOX_SWEEP_SCRIPTS      the step scripts' dir (tests), default this dir
#   BOX_SWEEP_ORC          the orc dir for ./run (tests), default ../..
#   BOX_SWEEP_UTL          the utl dir for ./run (tests), default <orc>/../csi-spl-utl
#
# Exit: 0 every step ran clean; 1 a step failed; 2 usage.
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
# spl_box_name: the box name from the config, never the hostname (SPL-4201)
declare -F spl_box_name >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-desk-box.func.sh"
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/go/bin${PATH:+:$PATH}"
export PATH

self_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
dry="${DRY_RUN:-1}"
steps="${BOX_SWEEP_STEPS:-sessions tmp worktrees workdirs seatscratch go docker journal runners runlogs vartmp logs homescratch}"
until="${BOX_SWEEP_DOCKER_UNTIL:-72h}"
scripts="${BOX_SWEEP_SCRIPTS:-$self_dir}"
orc="${BOX_SWEEP_ORC:-$(cd "$self_dir/../../.." && pwd)}"
utl="${BOX_SWEEP_UTL:-$orc/../csi-spl-utl}"
lock="${BOX_SWEEP_LOCK:-${TMPDIR:-/tmp}/box-disk-sweep.$(id -un).lock}"
go_age="${BOX_SWEEP_GO_AGE_MIN:-1440}" go_cap="${BOX_SWEEP_GO_CAP_GB:-8}"
go_wait="${BOX_SWEEP_GO_LOCK_WAIT_S:-300}"
cap_pct="${BOX_SWEEP_BUILDER_CAP_PCT:-10}"
low_pct="${BOX_SWEEP_LOW_FREE_PCT:-15}" crit_pct="${BOX_SWEEP_CRIT_FREE_PCT:-7}"
gate="${BOX_SWEEP_GATE:-0}" every="${BOX_SWEEP_EVERY_MIN:-240}"
drop_pct="${BOX_SWEEP_DROP_PCT:-5}" drop_win="${BOX_SWEEP_DROP_WINDOW_MIN:-35}"
send="${BOX_SWEEP_SEND:-$orc/src/bash/features/spawn-agents/scripts/spool-send.sh}"
journal_max="${BOX_SWEEP_JOURNAL_MAX:-500M}"
runner_root="${BOX_SWEEP_RUNNER_ROOT:-/srv/gh-runner}"
runner_age="${BOX_SWEEP_RUNNER_AGE:-2}"
runlog_roots="${BOX_SWEEP_RUNLOG_ROOTS:-$HOME/var/log}" runlog_age="${BOX_SWEEP_RUNLOG_AGE_H:-72}"
runlog_dry=1; [[ "${BOX_SWEEP_RUNLOG_APPLY:-1}" == 1 ]] && runlog_dry="$dry"
read -ra sudo_cmd <<<"${BOX_SWEEP_SUDO:-sudo -n}"
read -ra getent_cmd <<<"${BOX_SWEEP_GETENT:-getent}"
vartmp_root="${BOX_SWEEP_VARTMP_ROOT:-/var/tmp /var/tmp/claude}" vartmp_age=""
log_max="${BOX_SWEEP_LOG_MAX:-256M}"
export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
df_line() {
  local m
  for m in ${BOX_SWEEP_MOUNTS:-/ /mnt/data /tmp}; do
    [[ -d "$m" ]] && df -P -B1M "$m" | awk -v m="$m" 'NR==2 { printf "%s=%sMB-free/%s ", m, $4, $5 }'
  done
}

# free_pct - "<lowest free %> <its mount>" over BOX_SWEEP_MOUNTS
free_pct() {
  if [[ -n "${BOX_SWEEP_FREE_PCT:-}" ]]; then echo "$BOX_SWEEP_FREE_PCT planted"; return; fi
  local m
  for m in ${BOX_SWEEP_MOUNTS:-/ /mnt/data /tmp}; do
    [[ -d "$m" ]] && df -P "$m" | awk -v m="$m" 'NR==2 && $2 > 0 { printf "%d %s\n", 100 * $4 / $2, m }'
  done | sort -n | sed -n 1p
}

# prev_free - the free % the last tick recorded, if it is under drop_win min old
prev_free() {
  if [[ -n "${BOX_SWEEP_PREV_FREE_PCT:-}" ]]; then echo "$BOX_SWEEP_PREV_FREE_PCT"; return; fi
  [[ -n "$(find "$lock.last-free" -mmin -"$drop_win" 2>/dev/null)" ]] && head -c 8 "$lock.last-free" 2>/dev/null
}

# runlog_users_load - sets runlog_users, the users whose ./run logs and home
# scratch are swept, and runlog_left_out, the group members that are not: a system
# account (sat: polkitd, home "/") or a name with no passwd entry (SPL-10233).
# A lookup that fails in another way keeps the member, so its step reports it
runlog_users_load() {
  runlog_users=() runlog_left_out=""
  # shellcheck disable=SC2206 # space-separated user names
  if [[ -n "${BOX_SWEEP_RUNLOG_USERS+x}" ]]; then runlog_users=($BOX_SWEEP_RUNLOG_USERS); return; fi
  runlog_users=("$(id -un)")
  [[ "${SPOOL_TEST:-0}" == 1 ]] && return
  local au="${SPOOL_AGENT_USER:-}" min m uid r
  [[ -n "$au" ]] || au="$(SPOOL_AGENT_USER=; _spool_box_env_load; printf '%s' "${SPOOL_AGENT_USER:-}")"
  [[ -n "$au" ]] && runlog_users+=("$au")
  min="$(awk '$1 == "UID_MIN" { v = $2 } END { print v }' "${BOX_SWEEP_LOGIN_DEFS:-/etc/login.defs}" 2>/dev/null)"
  [[ "$min" =~ ^[1-9][0-9]*$ ]] || min=1000
  while read -r m; do
    [[ -n "$m" && " ${runlog_users[*]} " != *" $m "* ]] || continue
    uid="$("${getent_cmd[@]}" passwd "$m" 2>/dev/null </dev/null)"; r=$?
    uid="$(awk -F: 'NR==1 { print $3 }' <<<"$uid")"
    if [[ "$r" == 2 ]]; then runlog_left_out+=", $m (no passwd entry)"
    elif [[ "$uid" =~ ^[0-9]+$ ]] && (( uid < min )); then runlog_left_out+=", $m (system account, uid $uid under $min)"
    else runlog_users+=("$m"); fi
  done < <("${getent_cmd[@]}" group "${SPOOL_ROOT_GROUP:-spool-agents}" 2>/dev/null | awk -F: 'NR==1 { gsub(",", "\n", $4); print $4 }')
  runlog_left_out="${runlog_left_out#, }"
}

# home_is_root <home> - true for "/" in any spelling, a symlink to it, or no home:
# its var/log is the system's /var/log, so nobody's sweep runs there
home_is_root() { [[ "$(realpath -m -- "${1:-/}")" == / ]]; }

# runlogs_step - run-log-sweep.sh over the running user's roots, then over each
# other user's <home>/var/log AS that user: a file only its owner may remove,
# and a log is held open by that user's own processes (SPL-7110)
runlogs_step() {
  local me u home r rc=0 envs
  me="$(id -un)"
  envs=(DRY_RUN="$runlog_dry" RUN_LOG_SWEEP_AGE_H="$runlog_age")
  while read -r u; do
    [[ -n "$u" ]] || continue
    if [[ "$u" == "$me" ]]; then
      if [[ -z "${BOX_SWEEP_RUNLOG_ROOTS:-}" ]] && home_is_root "$HOME"; then say "SKIP runlogs user=$u: its home is /"; continue; fi
      say "INFO runlogs user=$u roots='$runlog_roots'"
      env "${envs[@]}" RUN_LOG_SWEEP_ROOTS="$runlog_roots" bash "$scripts/run-log-sweep.sh" || rc=1
      continue
    fi
    home="$("${getent_cmd[@]}" passwd "$u" 2>/dev/null | awk -F: 'NR==1 { print $6 }')"
    [[ -n "$home" ]] || { say "WARN runlogs user=$u: no such user, skipped"; rc=1; continue; }
    if home_is_root "$home"; then say "SKIP runlogs user=$u: its home is /"; continue; fi
    [[ -d "$home/var/log" ]] || { say "INFO runlogs user=$u: no $home/var/log"; continue; }
    say "INFO runlogs user=$u roots='$home/var/log' (as $u)"
    "${sudo_cmd[@]}" -u "$u" -H env "${envs[@]}" RUN_LOG_SWEEP_ROOTS="$home/var/log" bash "$scripts/run-log-sweep.sh" </dev/null \
      || { r=$?; say "WARN runlogs user=$u: rc=$r (no sudo -n to $u, or a failed removal)"; rc=1; }
  done < <(printf '%s\n' "${runlog_users[@]}" | awk 'NF && !seen[$0]++')
  return "$rc"
}

# homescratch_step - do_sweep_home_review_scratch once per runlogs user, AS that
# user. It deletes in homes with nobody watching, so it starts with env -i: only
# the names below exist for it, each set here (HOME from passwd), and no variable
# of the caller, known or new, can loosen a KEEP rule or hide a worktree root.
# The spool root and the SPL_WT_ROOTS are then the box's own. /mnt/data/tmp is
# one more place searched for a borrower: it can only keep more (SPL-10161)
homescratch_step() {
  local me u name uid home out r rc=0 as
  me="$(id -un)"
  touch "$lock.home-scratch.$dry" 2>/dev/null || say "WARN homescratch: cannot write $lock.home-scratch.$dry, the next tick runs it again"
  while read -r u; do
    IFS=: read -r name _ uid _ _ home _ <<<"$("${getent_cmd[@]}" passwd "$u" 2>/dev/null)"
    if [[ "$u" == root || "$uid" == 0 ]]; then say "SKIP homescratch user=$u: never as root"; continue; fi
    [[ "$name" == "$u" && "$uid" =~ ^[0-9]+$ && -n "$home" ]] || { say "WARN homescratch user=$u: no such user or no home, skipped"; rc=1; continue; }
    if home_is_root "$home"; then say "SKIP homescratch user=$u: its home is /"; continue; fi
    [[ -d "$home" ]] || { say "INFO homescratch user=$u: no $home"; continue; }
    as=(); [[ "$u" == "$me" ]] || as=("${sudo_cmd[@]}" -u "$u" -H)
    out="$(cd "$utl" && "${as[@]}" env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 \
      HOME="$home" USER="$u" LOGNAME="$u" DRY_RUN="$dry" HOME_SCRATCH_NOGIT=0 HOME_SCRATCH_TMP_ROOTS="/tmp /var/tmp /mnt/data/tmp" \
      ./run -a do_sweep_home_review_scratch </dev/null 2>&1 9>&-)"; r=$?
    grep -E ' (PLAN|REMOVE|WARN|REFUSE) ' <<<"$out"
    say "HOME-SCRATCH user=$u rc=$r $(awk '
      / KEEP / { sub(/.* KEEP /, ""); sub(/[: ].*/, ""); if (!n[$0]++) k[++c] = $0 }
      / REFUSE / { sub(/.* REFUSE /, ""); refused = $0 }
      / DONE (would-remove|removed)=/ { sub(/.* DONE /, ""); done = $0 }
      END { for (i = 1; i <= c; i++) s = s (i > 1 ? "," : "") k[i] ":" n[k[i]]
            print (refused ? "refused: " refused : done ? done : "no DONE line (no sudo -n to that user?)") " kept_why=" (s ? s : "-") }' <<<"$out")"
    (( r == 0 )) || rc=1
  done < <(printf '%s\n' "${runlog_users[@]}" | awk 'NF && !seen[$0]++')
  return "$rc"
}

# note <text> - a spool note to the orchestrator; a failed send is a WARN
note() {
  [[ "${BOX_SWEEP_NOTE:-1}" == 0 || "$dry" == 1 ]] && { say "PLAN note to orchestrator: $1"; return 0; }
  local box; box="$(spl_box_name)"
  if bash "$send" --from "${LEASE_ORCH:-$(spl_role_seat 1)}" --to orchestrator --kind note --task "disk-sweep-$box" \
      --body "box disk sweep on $box ($(id -un)): $1" >/dev/null 2>&1 7>&- 8>&- 9>&-; then
    say "INFO note sent to the orchestrator (task disk-sweep-$box)"; return 0
  fi
  say "WARN the note to the orchestrator was NOT delivered: $1"; return 1
}

[[ "$dry" == 0 || "$dry" == 1 ]] || { say "FAIL DRY_RUN must be 0 or 1, got '$dry'"; exit 2; }
for v in "$cap_pct" "$low_pct" "$crit_pct" "$every" "$drop_pct" "$drop_win" "$go_age" "${BOX_SWEEP_LOW_GO_AGE_MIN:-360}" "${BOX_SWEEP_CRIT_GO_AGE_MIN:-60}" "$runner_age" \
    "$go_cap" "$go_wait" "${BOX_SWEEP_LOW_GO_CAP_GB:-3}" "${BOX_SWEEP_CRIT_GO_CAP_GB:-1}" \
    "${BOX_SWEEP_LOW_VARTMP_AGE_H:-72}" "${BOX_SWEEP_CRIT_VARTMP_AGE_H:-24}" \
    "$runlog_age" "${BOX_SWEEP_LOW_RUNLOG_AGE_H:-24}" "${BOX_SWEEP_CRIT_RUNLOG_AGE_H:-6}"; do
  [[ "$v" =~ ^[0-9]+$ ]] || { say "FAIL the free %, age and interval limits must be whole numbers, got '$v'"; exit 2; }
done
[[ "$journal_max" =~ ^[0-9]+[KMGT]?$ ]] || { say "FAIL BOX_SWEEP_JOURNAL_MAX must be a size like 500M, got '$journal_max'"; exit 2; }
[[ "$gate" == 0 || "$gate" == 1 ]] || { say "FAIL BOX_SWEEP_GATE must be 0 or 1, got '$gate'"; exit 2; }
seat_scratch="${BOX_SWEEP_SEAT_SCRATCH:-0}"
[[ "$seat_scratch" == 0 || "$seat_scratch" == 1 ]] || { say "FAIL BOX_SWEEP_SEAT_SCRATCH must be 0 or 1, got '$seat_scratch'"; exit 2; }
home_scratch="${BOX_SWEEP_HOME_SCRATCH:-0}"
[[ "$home_scratch" == 0 || "$home_scratch" == 1 ]] || { say "FAIL BOX_SWEEP_HOME_SCRATCH must be 0 or 1, got '$home_scratch'"; exit 2; }
for s in $steps; do
  case "$s" in sessions|tmp|worktrees|workdirs|seatscratch|go|docker|journal|runners|runlogs|vartmp|logs|homescratch) ;; *) say "FAIL unknown step '$s'"; exit 2 ;; esac
done
exec 9>>"$lock" || { say "FAIL cannot open the lock $lock"; exit 2; }
flock -n 9 || { say "SKIP another box disk sweep holds $lock"; exit 0; }

read -r fpct fmount <<<"$(free_pct)"
if ! [[ "$fpct" =~ ^[0-9]+$ ]]; then
  say "WARN cannot measure the free space of '${BOX_SWEEP_MOUNTS:-/ /mnt/data /tmp}': the normal level runs"
  fpct=100 fmount=unmeasured
fi
level=normal
if (( fpct < crit_pct )); then
  level=crit until="${BOX_SWEEP_CRIT_DOCKER_UNTIL:-2h}" go_age="${BOX_SWEEP_CRIT_GO_AGE_MIN:-60}" vartmp_age="${BOX_SWEEP_CRIT_VARTMP_AGE_H:-24}"
  go_cap="${BOX_SWEEP_CRIT_GO_CAP_GB:-1}" runlog_age="${BOX_SWEEP_CRIT_RUNLOG_AGE_H:-6}"
elif (( fpct < low_pct )); then
  level=low until="${BOX_SWEEP_LOW_DOCKER_UNTIL:-12h}" go_age="${BOX_SWEEP_LOW_GO_AGE_MIN:-360}" vartmp_age="${BOX_SWEEP_LOW_VARTMP_AGE_H:-72}"
  go_cap="${BOX_SWEEP_LOW_GO_CAP_GB:-3}" runlog_age="${BOX_SWEEP_LOW_RUNLOG_AGE_H:-24}"
fi
# a fast fall escalates the level, whatever the free % (SPL-5837)
read -r ppct _ <<<"$(prev_free)"
drop=0 drop_noted="$lock.drop-noted"
[[ "$ppct" =~ ^[0-9]+$ && "$fmount" != unmeasured ]] && drop=$(( ppct - fpct ))
[[ "$dry" == 0 && "$fmount" != unmeasured && -z "${BOX_SWEEP_FREE_PCT:-}" ]] && echo "$fpct" >"$lock.last-free" 2>/dev/null
if (( drop_pct > 0 && drop >= drop_pct )); then
  if (( fpct - drop < crit_pct )) && [[ "$level" != crit ]]; then
    level=crit until="${BOX_SWEEP_CRIT_DOCKER_UNTIL:-2h}" go_age="${BOX_SWEEP_CRIT_GO_AGE_MIN:-60}" vartmp_age="${BOX_SWEEP_CRIT_VARTMP_AGE_H:-24}"
    go_cap="${BOX_SWEEP_CRIT_GO_CAP_GB:-1}" runlog_age="${BOX_SWEEP_CRIT_RUNLOG_AGE_H:-6}"
  elif [[ "$level" == normal ]]; then
    level=low until="${BOX_SWEEP_LOW_DOCKER_UNTIL:-12h}" go_age="${BOX_SWEEP_LOW_GO_AGE_MIN:-360}" vartmp_age="${BOX_SWEEP_LOW_VARTMP_AGE_H:-72}"
    go_cap="${BOX_SWEEP_LOW_GO_CAP_GB:-3}" runlog_age="${BOX_SWEEP_LOW_RUNLOG_AGE_H:-24}"
  fi
  say "ESCALATE free fell ${drop}% in one tick (${ppct}% -> ${fpct}%, $fmount): level $level"
fi
read -ra wcmd <<<"${BOX_SWEEP_WRITERS:-bash $scripts/disk-top-writers.sh}"
writers="$("${wcmd[@]}" "$lock.writers" 2>/dev/null)"
if [[ "$level" != normal && -n "$writers" ]]; then
  while read -r mb who; do say "TOP-WRITER ${mb} MB since the last tick: $who"; done <<<"$writers"
fi
if (( drop_pct > 0 && drop >= drop_pct )); then
  if [[ ! -e "$drop_noted" ]]; then
    note "FAST DROP $fmount free fell ${drop}% in one tick (${ppct}% -> ${fpct}%), level $level. Top writers since the last tick (MB): $(tr '\n' ';' <<<"${writers:-none over 1 GB}")" \
      && [[ "$dry" == 0 ]] && touch "$drop_noted" 2>/dev/null
  fi
else
  rm -f "$drop_noted" 2>/dev/null
fi
# the sessions step is slow and frees little: under pressure it runs last
if [[ "$level" != normal && " $steps " == *" sessions "* ]]; then
  steps="$(sed -E 's/(^| )sessions( |$)/ /' <<<"$steps") sessions"; steps="${steps# }"
fi
stamp="$lock.last-normal" noted="$lock.crit-noted"
if [[ "$gate" == 1 && "$level" == normal && -f "$stamp" ]] && [[ -n "$(find "$stamp" -mmin -"$every" 2>/dev/null)" ]]; then
  say "SKIP level=normal free=${fpct}% ($fmount): the last normal sweep is under ${every} min old"
  [[ " $steps " == *" workdirs "* ]] || exit 0
  ( cd "$utl" && DRY_RUN="$dry" WORKDIR_SWEEP_PRESS_ONLY=1 WORKDIR_SWEEP_FREE_PCT="$fpct" ./run -a do_sweep_workdirs ) \
    || { say "FAIL step workdirs rc=$?"; exit 1; }
  exit 0
fi
(( fpct >= crit_pct )) && rm -f "$noted" 2>/dev/null

say "START box=$(spl_box_name) user=$(id -un) dry_run=$dry level=$level free=${fpct}% ($fmount) docker_until=$until builder_cap_pct=$cap_pct go_age_min=$go_age go_cap_gb=$go_cap vartmp_age_h=${vartmp_age:-off} runlog_age_h=$runlog_age steps='$steps' $(df_line)"
if [[ " $steps " == *" runlogs "* || " $steps " == *" homescratch "* ]]; then
  runlog_users_load
  [[ -z "$runlog_left_out" ]] || say "SKIP users of group ${SPOOL_ROOT_GROUP:-spool-agents}: $runlog_left_out"
fi
rc=0
for s in $steps; do
  # the root-disk steps are driven by free space, never by age alone
  if [[ "$level" == normal && ( "$s" == vartmp || "$s" == logs ) ]]; then say "SKIP step $s: level normal (low / crit only)"; continue; fi
  if [[ "$s" == seatscratch && "$seat_scratch" != 1 ]]; then say "SKIP step seatscratch: off (BOX_SWEEP_SEAT_SCRATCH=1 turns it on)"; continue; fi
  if [[ "$s" == homescratch && "$home_scratch" != 1 ]]; then say "SKIP step homescratch: off (BOX_SWEEP_HOME_SCRATCH=1 turns it on)"; continue; fi
  if [[ "$s" == homescratch && "$gate" == 1 && -n "$(find "$lock.home-scratch.$dry" -mmin -1440 2>/dev/null)" ]]; then say "SKIP step homescratch: its last start is under a day old"; continue; fi
  say "STEP $s"
  case "$s" in
    sessions)  DRY_RUN="$dry" AGE_DAYS="${AGE_DAYS:-3}" PROJ_PATH="$orc" bash "$scripts/spl-session-prune.sh" ;;
    tmp)       DRY_RUN="$dry" bash "$scripts/tmp-stale-sweep.sh" ;;
    worktrees) DRY_RUN="$dry" bash "$scripts/wt-dead-sweep.sh" ;;
    workdirs)  ( cd "$utl" && DRY_RUN="$dry" WORKDIR_SWEEP_FREE_PCT="$fpct" ./run -a do_sweep_workdirs ) ;;
    seatscratch) ( cd "$utl" && DRY_RUN="$dry" ./run -a do_sweep_seat_scratch ) ;;
    go)        ( cd "$orc" && DRY_RUN="$dry" GO_CACHE_MAX_AGE_MIN="$go_age" GO_CACHE_CAP_GB="$go_cap" GO_CACHE_LOCK_WAIT="$go_wait" ./run -a do_prune_go_build_cache ) ;;
    docker)    DRY_RUN="$dry" PRUNE_UNTIL="$until" PRUNE_BUILDER_CAP_PCT="$cap_pct" bash "$scripts/prune-docker-images.sh" ;;
    journal)   DRY_RUN="$dry" BOX_SWEEP_JOURNAL_MAX="$journal_max" bash "$scripts/journal-sweep.sh" ;;
    runners)   DRY_RUN="$dry" BOX_SWEEP_RUNNER_ROOT="$runner_root" BOX_SWEEP_RUNNER_AGE="$runner_age" bash "$scripts/runner-sweep.sh" ;;
    runlogs)   runlogs_step ;;
    vartmp)    vr=0
               for r in $vartmp_root; do
                 [[ -d "$r" ]] || { say "INFO vartmp: no $r"; continue; }
                 DRY_RUN="$dry" TMP_STALE_ROOT="$r" TMP_STALE_ANY=1 TMP_STALE_AGE_H="$vartmp_age" bash "$scripts/tmp-stale-sweep.sh" || vr=1
               done
               (( vr == 0 )) ;;
    logs)      DRY_RUN="$dry" LOG_SWEEP_MAX="$log_max" bash "$scripts/log-sweep.sh" ;;
    homescratch) homescratch_step ;;
  esac
  r=$?
  if [[ "$r" == 0 ]]; then say "STEP-OK $s $(df_line)"; else say "FAIL step $s rc=$r"; rc=1; fi
done
[[ "$level" == normal && "$dry" == 0 ]] && touch "$stamp" 2>/dev/null
read -r apct amount <<<"$(free_pct)"
if [[ "$level" == crit && "$apct" =~ ^[0-9]+$ ]] && (( apct < crit_pct )); then
  say "FAIL level=crit: still ${apct}% free ($amount) after the sweep, under ${crit_pct}%"
  if [[ ! -e "$noted" ]]; then
    note "CRITICAL $amount is still at ${apct}% free after a crit sweep (docker until=$until, go cache age ${go_age} min, go cap ${go_cap} GB, lane workdirs at the 6 h limit): the disk fills soon, free it by hand" \
      && [[ "$dry" == 0 ]] && touch "$noted" 2>/dev/null
  fi
  rc=1
fi
say "DONE rc=$rc level=$level $(df_line)"
exit "$rc"
