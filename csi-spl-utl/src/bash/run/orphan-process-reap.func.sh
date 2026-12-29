#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Reliability round row 06 (rel-06, SPL-2445, Refs: SPL-2364):
# @description Orphaned process & detached worker advisory.
# @description
# @description USER CONTEXT:
# @description   Run this action as the box user ($SPOOL_BOX_USER), not the agent
# @description   user ($SPOOL_AGENT_USER). Lane runner processes run as the box
# @description   user; when invoked as the agent user, /proc/<pid>/environ is
# @description   unreadable (EACCES) for other users' processes, preventing
# @description   positive AGENT_ID provenance inspection.
# @description   Example: cd csi-spl-utl && ./run -a do_fleet_orphan_process_reap
# @description   The agent user's own processes are as unreadable to the box user
# @description   (SPL-9487), so their cwd, and their AGENT_ID / SPOOL_AGENT_ID /
# @description   SPOOL_TEST, are read by three read-only calls as that user
# @description   (sudo -n -u $SPOOL_AGENT_USER ls / grep, all pids per call). With
# @description   no sudo right, no such user or root, the run goes on without
# @description   them. A process read this way is listed only when its environ,
# @description   its cmdline, its start time and the id's retire time are known.
# @description   A cwd that still cannot be read is counted, by owner uid, in one
# @description   WARN line (on stderr under --json), and "0 found" then says so.
# @description
# @description Identifies detached runner processes using positive provenance:
# @description   1. Process environment contains AGENT_ID (or SPOOL_AGENT_ID, the
# @description      variable the lane launcher exports, SPL-7124) that is present in
# @description      registry.retired.tsv AND NOT currently active in registry.tsv
# @description      or live tmux window (agent ID reuse guard), and the process
# @description      did not start after that id's latest retire (a reused id's
# @description      spawn has no registry row yet, SPL-5060), OR
# @description   2. Process working directory (/proc/<pid>/cwd) points to a
# @description      removed worktree (<worktree root>/* (deleted)), OR
# @description   2b. It points into the kept worktree <worktree root>/<id>/... of a
# @description      retired, not active id (the disk guard keeps it 24 h), and the
# @description      process did not start after that id's latest retire (SPL-7124), OR
# @description   2c. It points under a /tmp or /var/tmp clone (ORPHAN_TMP_ROOTS)
# @description      whose top dir name carries a retired, not active id
# @description      (r7-c-004-review, m-200-e2e) and no active id, removed or
# @description      not; an id in its environ must be that retired one (an
# @description      environ that cannot be read is not flagged), and it did
# @description      not start after that id's latest retire (SPL-7680), AND
# @description   An environ whose AGENT_ID or SPOOL_AGENT_ID names an active
# @description   id keeps the pid out of every provenance (SPL-7680), AND
# @description   A non-test-fixture process belonging to a live seat — its
# @description   tmux pane (or an ancestor's) is in a live seat window, its
# @description   cmdline (or an ancestor's) names a live agent's spool dir
# @description   (<spool_root>/<live id>/...), or it is a notice strip
# @description   (spool-notice-pane.sh or tail) for a live seat's
# @description   notices.log — is never an orphan, whatever its cwd (SPL-7818), AND
# @description   3. Process is NOT on the explicit never-list:
# @description      - tmux (server daemon and client panes, matched on comm/argv0)
# @description      - systemd (system and user daemons, sd-pam)
# @description      - do_spl_watchdog (box watchdog daemon)
# @description      - runner listeners (GitHub Actions Runner.Listener / Runner.Worker)
# @description   4. Process is NOT in the owner's UI browser tree (SPL-8455): its own
# @description      command line, or one of its parents', holds --user-data-dir (or
# @description      chrome_crashpad_handler's --database) under */.local/mcp-bot/cr-*,
# @description      the profile a lane leaves open for the owner on purpose (its
# @description      --remote-debugging-port runs in that profile). Such a tree is
# @description      never listed or killed; one `SPARED owner-ui` line names it.
# @description      Its crashpad handler is spared too (SPL-8509 W1), whether rule 5
# @description      is on or off: Chromium starts it with the default --database and
# @description      it re-parents to pid 1, so the link is the browser's own
# @description      --crashpad-handler-pid=<n>; the handler's --monitor-self twin
# @description      (same --database, same start tick) goes with it.
# @description      Not spared (W1): a cr-profile / cr-profile-<id|pid<n>> dir, the
# @description      per-agent headless MCP browser of mcp-start-chrome.sh, and any
# @description      tree with a --headless argv token on its chain (the owner's
# @description      browser is headed).
# @description      DISPLAY / WAYLAND_DISPLAY is NOT the test: a tmux server started
# @description      from a desktop terminal hands them to every pane, so it would
# @description      spare every real orphan, while the profile path is set only by
# @description      the browser that the owner sees.
# @description   5. Process is NOT run by the owner's UI user (SPL-8509): box.env
# @description      SPOOL_UI_USER (or ORPHAN_UI_USER), resolved to its uid. One
# @description      `SPARED owner-ui user=<u> uid=<n> pids=<list>` line names them;
# @description      they are never listed or killed. The rule is OFF, with one INFO
# @description      line, when that user is also the box user (SPOOL_BOX_USER) or
# @description      the agent user (SPOOL_AGENT_USER), because lane runners run as
# @description      those (rule 4 still spares the browser), when it is root, or
# @description      when it does not resolve to a uid.
# @description
# @description REPORT-ONLY BY DEFAULT; KILL IS OPT-IN (SPL-7680):
# @description   Without ORPHAN_PROCESS_KILL=1 it never signals any process.
# @description   With it, DRY_RUN=1 lists `PLAN kill -TERM <pid>`; DRY_RUN=0
# @description   sends SIGTERM to each orphan by its own pid, after re-reading
# @description   the pid's start time (a pid reused since the scan, or one with
# @description   no start time, is skipped). A root process (Uid 0) or one whose
# @description   uid cannot be read is never signalled. The real kill runs
# @description   only on /proc.
# @description
# @description ALERTING:
# @description   DRY_RUN=1 (default) logs findings and prints the PLAN note.
# @description   DRY_RUN=0 sends one throttled spool note to orchestrator via
# @description   spool-send.sh (or ORPHAN_PROCESS_SEND_CMD when set).
# @description   Throttled by ORPHAN_PROCESS_STATE_DIR/alert.stamp (default 30 min).
# @description   Exit 0 when 0 orphans found; exit 1 when orphans detected;
# @description   exit 2 on usage / configuration error.
# @description
# @description TEST FIXTURES (SPL-8466):
# @description   An orphan whose parent chain (up to 64 steps) holds a tmux server
# @description   on a TEST socket (its `-S` path matches ORPHAN_TEST_TMUX_SOCKS:
# @description   the spawn-agents t_tmux socket under a pre-push gate's /tmp/ppf.*
# @description   dir or a test's mktemp dir), or whose own environ holds
# @description   SPOOL_TEST=1 (the test sandbox), is a leaked test fixture, not a
# @description   lane runner: its provenance starts with test-fixture:, its report
# @description   line and JSON say kind=test-fixture, and the note counts it apart
# @description   from the runners, so nobody sends a lane after it (one box, 2026-12-18:
# @description   the 5 orphans of retired c-584 were test fixtures).
# @param ORPHAN_PROC_DIR (optional) - procfs root, default /proc
# @param ORPHAN_ACTIVE_REGISTRY (optional) - default $SPOOL_ROOT/registry.tsv
# @param ORPHAN_RETIRED_REGISTRY (optional) - default $SPOOL_ROOT/registry.retired.tsv
# @param ORPHAN_SPOOL_ROOT (optional) - spool root for live-seat arg check, default SPOOL_ROOT, else /var/spool-hub
# @param ORPHAN_WT_ROOT (optional) - worktree root, default SPOOL_WT_ROOT, else SPL_WT_ROOT (<main checkout>-wt, spl_run_paths)
# @param ORPHAN_TMP_ROOTS (optional) - space list of clone roots, default "/tmp /var/tmp"
# @param ORPHAN_PROCESS_KILL (optional) - 1 signals the orphans (SIGTERM by pid) under DRY_RUN=0; default 0
# @param ORPHAN_PROCESS_KILL_CMD (optional) - kill override for tests, default kill -TERM (only with ORPHAN_PROC_DIR=/proc)
# @param ORPHAN_UI_USER (optional) - the owner's UI user (name or uid), default box.env SPOOL_UI_USER; empty: no user rule
# @param ORPHAN_PROCESS_STATE_DIR (optional) - default <SPL_STATE_DIR or
# @param   $HOME/.local/state/csi-spl>/orphan-process
# @param ORPHAN_PROCESS_THROTTLE_S (optional) - default 1800
# @param ORPHAN_PROCESS_SEND_CMD (optional) - sender override for tests
# @param ORPHAN_PROCESS_SEND_TIMEOUT (optional) - default 20
# @param ORPHAN_PROCESS_ALERT_TO / _FROM / _TASK (optional) - alert routing
# @param SPOOL_AGENT_USER (optional) - the agent user (name or uid), default box.env; its processes are read as that user through sudo -n
# @param DRY_RUN (optional) - 1 (default) plans the alert (and the kill); 0 sends it (and kills with ORPHAN_PROCESS_KILL=1)
# @param ORPHAN_TEST_TMUX_SOCKS (optional) - space list of globs for a test tmux socket, default "*/ppf.*/*tmux.sock */tmp.*/tmux.sock"
# @example cd csi-spl-utl && ./run -a do_fleet_orphan_process_reap
# @example cd csi-spl-utl && ./run -a do_orphan_process_reap
# @example DRY_RUN=0 cd csi-spl-utl && ./run -a do_fleet_orphan_process_reap
# @example cd csi-spl-utl && ORPHAN_PROCESS_KILL=1 ./run -a do_fleet_orphan_process_reap
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
declare -F spl_box_name >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh"
declare -F spl_run_paths >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh"
# spl_box_key: a box.env key, the env var of that name first (SPOOL_UI_USER, SPL-8509)
declare -F spl_box_key >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh"

orphan_process_ms() { local t="${EPOCHREALTIME/[.,]/}"; printf '%s' "$((10#$t / 1000))"; }

orphan_process_json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

orphan_process_is_never_listed() {
  local comm="$1" cmdline="$2"
  local argv0="${cmdline%% *}"
  local base_argv0="${argv0##*/}"

  # 1. tmux server and client processes (match comm or argv0 basename, not full cmdline)
  if [[ "$comm" == tmux* || "$base_argv0" == tmux* ]]; then
    return 0
  fi

  # 2. systemd system and user daemons
  if [[ "$comm" == systemd* || "$comm" == "(sd-pam)" || "$base_argv0" == systemd* || "$base_argv0" == "(sd-pam)" ]]; then
    return 0
  fi

  # 3. do_spl_watchdog daemon
  if [[ "$comm" == *spl-watchdog* || "$cmdline" =~ (^|[[:space:]/])do_spl_watchdog([[:space:]]|$) || "$cmdline" == *spl-watchdog* ]]; then
    return 0
  fi

  # 4. GitHub Actions runner listeners and workers
  if [[ "$comm" == Runner.* || "$base_argv0" == Runner.* || "$cmdline" == *runsvc.sh* || "$cmdline" == *actions-runner* ]]; then
    return 0
  fi

  return 1
}

# orphan_process_owner_ui_profile <cmdline>: the mcp-bot cr-* profile dir its
# --user-data-dir (or crashpad's --database) names, else nothing and false.
# The flag is a whole argv token; the path must hold /.local/mcp-bot/cr-<name>.
# cr-profile and cr-profile-<id|pid<n>> are the per-agent headless MCP browsers
# of mcp-start-chrome.sh, never the owner's UI: not spared (SPL-8455 W1).
orphan_process_owner_ui_profile() {
  [[ "$1" =~ (^|[[:space:]])--(user-data-dir|database)[=[:space:]]([^[:space:]]*/\.local/mcp-bot/cr-[^/[:space:]]+) ]] || return 1
  local prof="${BASH_REMATCH[3]}"
  [[ "${prof##*/}" =~ ^cr-profile(-|$) ]] && return 1
  printf '%s' "$prof"
}

# orphan_process_is_headless <cmdline>: true when a --headless argv token is on it.
orphan_process_is_headless() {
  [[ "$1" =~ (^|[[:space:]])--headless(=[^[:space:]]*)?([[:space:]]|$) ]]
}

# orphan_process_owner_ui_root <proc dir> <pid>: "<root pid> <profile>" when the
# pid or a parent (up to 64 steps) runs in an owner UI profile; the root is the
# topmost such process, so a browser and its children make one tree (SPL-8455).
# The owner's UI browser is headed: a --headless one on the chain spares nothing.
orphan_process_owner_ui_root() {
  local proc_dir="$1" cur="$2" root="" prof="" p cmd stat_content _st ppid steps=0 headless=0
  while [[ "$cur" =~ ^[0-9]+$ ]] && ((cur > 1 && steps < 64)); do
    steps=$((steps + 1))
    cmd=""
    [[ -r "$proc_dir/$cur/cmdline" ]] && cmd="$(tr '\0' ' ' <"$proc_dir/$cur/cmdline" 2>/dev/null)"
    if p="$(orphan_process_owner_ui_profile "$cmd")"; then
      root="$cur"; prof="$p"
      orphan_process_is_headless "$cmd" && headless=1
    fi
    [[ -r "$proc_dir/$cur/stat" ]] || break
    stat_content="$(<"$proc_dir/$cur/stat")" 2>/dev/null || break
    read -r _st ppid _ <<<"${stat_content##*)}"
    [[ "$ppid" != "$cur" ]] || break
    cur="$ppid"
  done
  [[ -n "$root" && "$headless" == 0 ]] || return 1
  printf '%s %s' "$root" "$prof"
}

# orphan_process_crashpad_db <cmdline>: the --database dir of a crashpad handler
# (it holds spaces: up to the next " --" token), else nothing and false.
orphan_process_crashpad_db() {
  [[ "$1" =~ (^|[[:space:]])--database=(.*) ]] || return 1
  local db="${BASH_REMATCH[2]}"
  printf '%s' "${db%% --*}"
}

# orphan_process_ui_crashpad_build <proc dir>: once per run, fills ui_crashpad
# (handler pid -> profile) with each pid an owner UI browser process names by
# --crashpad-handler-pid=<n>, and ui_crashpad_twin ("<database>|<start ticks>"
# -> that handler pid) for its --monitor-self twin (SPL-8509 W1). Chromium
# starts its crashpad handler with the default --database, not the profile, and
# the handler re-parents to pid 1, so neither its argv nor its parents name the
# cr-* profile; the browser's own processes name its pid.
orphan_process_ui_crashpad_build() {
  local f cmd prof hp hcmd db st
  ((ui_crashpad_built)) && return 0
  ui_crashpad_built=1
  while IFS= read -r f; do
    cmd="$(tr '\0' ' ' <"$f" 2>/dev/null)" || continue
    [[ "$cmd" =~ (^|[[:space:]])--crashpad-handler-pid=([0-9]+) ]] || continue
    hp="${BASH_REMATCH[2]}"
    [[ -z "${ui_crashpad[$hp]:-}" ]] || continue
    prof="$(orphan_process_owner_ui_profile "$cmd")" || continue
    orphan_process_is_headless "$cmd" && continue
    ui_crashpad["$hp"]="$prof"
    hcmd=""
    [[ -r "$1/$hp/cmdline" ]] && hcmd="$(tr '\0' ' ' <"$1/$hp/cmdline" 2>/dev/null)"
    db="$(orphan_process_crashpad_db "$hcmd")" || continue
    st="$(orphan_process_start_ticks "$1" "$hp")"
    [[ -n "$st" ]] && ui_crashpad_twin["$db|$st"]="$hp"
  done < <(grep -s -a -l -e '--crashpad-handler-pid=' "$1"/[0-9]*/cmdline 2>/dev/null)
  return 0
}

# orphan_process_owner_ui_crashpad <proc dir> <pid>: "<root pid> <profile>" when
# the pid is the crashpad handler of an owner UI browser, or that handler's
# self-monitor twin: a chrome_crashpad_handler with the same --database and the
# same start tick (the root is then the handler the browser names). Reads the
# maps of orphan_process_ui_crashpad_build, which the caller runs first.
orphan_process_owner_ui_crashpad() {
  local cmd argv0 db st hp
  if [[ -n "${ui_crashpad[$2]:-}" ]]; then
    printf '%s %s' "$2" "${ui_crashpad[$2]}"; return 0
  fi
  [[ -r "$1/$2/cmdline" ]] || return 1
  cmd="$(tr '\0' ' ' <"$1/$2/cmdline" 2>/dev/null)"
  argv0="${cmd%% *}"
  [[ "${argv0##*/}" == chrome_crashpad_handler ]] || return 1
  db="$(orphan_process_crashpad_db "$cmd")" || return 1
  st="$(orphan_process_start_ticks "$1" "$2")"
  [[ -n "$st" ]] || return 1
  hp="${ui_crashpad_twin[$db|$st]:-}"
  [[ -n "$hp" ]] || return 1
  printf '%s %s' "$hp" "${ui_crashpad[$hp]}"
}

# orphan_process_ui_uid_resolve: sets ui_uid / ui_user (the caller's locals) to
# the owner's UI user (ORPHAN_UI_USER, else box.env SPOOL_UI_USER) when rule 5
# may apply; leaves them empty, with one INFO line, when it may not (SPL-8509).
orphan_process_ui_uid_resolve() {
  local u="${ORPHAN_UI_USER-$(spl_box_key SPOOL_UI_USER)}" uid other ouid
  ui_uid=""; ui_user=""
  [[ -n "$u" ]] || return 0
  if [[ "$u" =~ ^[0-9]+$ ]]; then uid="$u"; else uid="$(id -u -- "$u" 2>/dev/null)"; fi
  if [[ ! "$uid" =~ ^[0-9]+$ || "$uid" == 0 ]]; then
    do_log "INFO owner-ui user rule off: '$u' is root or has no uid"; return 0
  fi
  for other in "$(spl_box_key SPOOL_BOX_USER)" "$(spl_box_key SPOOL_AGENT_USER)"; do
    [[ -n "$other" ]] || continue
    if [[ "$other" =~ ^[0-9]+$ ]]; then ouid="$other"; else ouid="$(id -u -- "$other" 2>/dev/null)"; fi
    if [[ "$other" == "$u" || "$ouid" == "$uid" ]]; then
      do_log "INFO owner-ui user rule off: '$u' is also the box or agent user, whose lane runners it would hide (the browser rule still applies)"
      return 0
    fi
  done
  ui_uid="$uid"; ui_user="$u"
}

# orphan_process_spare_owner_ui <proc dir> <pid>: true, and the pid recorded in
# spared_profile / spared_pids or spared_user_pids, when it is in an owner UI
# browser tree or is that browser's crashpad handler (rule 4, SPL-8455; SPL-8509
# W1: whether rule 5 is on or off), or runs as the owner's UI user (rule 5).
orphan_process_spare_owner_ui() {
  local ui_root ui_pid
  orphan_process_ui_crashpad_build "$1"
  if ui_root="$(orphan_process_owner_ui_root "$1" "$2")" ||
    ui_root="$(orphan_process_owner_ui_crashpad "$1" "$2")"; then
    ui_pid="${ui_root%% *}"
    spared_profile["$ui_pid"]="${ui_root#* }"
    spared_pids["$ui_pid"]+="${spared_pids[$ui_pid]:+,}$2"
    return 0
  fi
  [[ -n "$ui_uid" && "$(orphan_process_uid "$1" "$2")" == "$ui_uid" ]] || return 1
  spared_user_pids+="${spared_user_pids:+,}$2"
}

orphan_process_stamp() {
  local sdir="${ORPHAN_PROCESS_STATE_DIR:-${SPL_STATE_DIR:-$HOME/.local/state/csi-spl}/orphan-process}"
  echo "$sdir/alert.stamp"
}

orphan_process_clear() {
  local stamp; stamp="$(orphan_process_stamp)"
  [[ "$1" == 0 && -f "$stamp" ]] && rm -f "$stamp"
  return 0
}

# orphan_process_test_fixture <proc dir> <pid>: true, printing the evidence
# (tmux:<socket> or SPOOL_TEST=1), when the pid is a leaked TEST fixture
# (SPL-8466): it or a parent (up to 64 steps) is a tmux server whose `-S`
# socket matches ORPHAN_TEST_TMUX_SOCKS, or its own environ holds SPOOL_TEST=1.
orphan_process_test_fixture() {
  local proc_dir="$1" cur="$2" steps=0 comm cmd sock g stat_content _st ppid
  local -a globs
  read -ra globs <<<"${ORPHAN_TEST_TMUX_SOCKS:-*/ppf.*/*tmux.sock */tmp.*/tmux.sock}"
  while [[ "$cur" =~ ^[0-9]+$ ]] && ((cur > 1 && steps < 64)); do
    steps=$((steps + 1))
    comm=""
    [[ -r "$proc_dir/$cur/comm" ]] && comm="$(<"$proc_dir/$cur/comm")" 2>/dev/null
    if [[ "$comm" == tmux* && -r "$proc_dir/$cur/cmdline" ]]; then
      cmd="$(tr '\0' ' ' <"$proc_dir/$cur/cmdline" 2>/dev/null)"
      if [[ "$cmd" =~ (^|[[:space:]])-S[[:space:]]+([^[:space:]]+) ]]; then
        sock="${BASH_REMATCH[2]}"
        for g in "${globs[@]}"; do
          # shellcheck disable=SC2053  # g is a glob on purpose
          [[ "$sock" == $g ]] && { printf 'tmux:%s' "$sock"; return 0; }
        done
      fi
    fi
    [[ -r "$proc_dir/$cur/stat" ]] || break
    stat_content="$(<"$proc_dir/$cur/stat")" 2>/dev/null || break
    read -r _st ppid _ <<<"${stat_content##*)}"
    [[ "$ppid" != "$cur" ]] || break
    cur="$ppid"
  done
  [[ -n "${agent_env_test[$2]:-}" ]] || grep -qszx 'SPOOL_TEST=1' "$proc_dir/$2/environ" 2>/dev/null || return 1
  printf 'SPOOL_TEST=1'
}

orphan_process_alert() {
  local orphan_count="$1" orphan_summary="$2" dry="$3"
  local stamp prev_count=0 prev_time=0 now box body from
  local to="${ORPHAN_PROCESS_ALERT_TO:-orchestrator}" task="${ORPHAN_PROCESS_ALERT_TASK:-orphan-process}"
  local throttle="${ORPHAN_PROCESS_THROTTLE_S:-1800}" send_tmo="${ORPHAN_PROCESS_SEND_TIMEOUT:-20}"
  local -a send

  box="${DEV_BOX:-$(spl_box_name)}"
  from="${ORPHAN_PROCESS_ALERT_FROM:-${SPOOL_AGENT_ID:-orphan-process-advisory@$box}}"
  stamp="$(orphan_process_stamp)"
  now="${EPOCHSECONDS:-$(date +%s)}"

  if [[ -f "$stamp" ]]; then
    read -r prev_count prev_time <"$stamp" 2>/dev/null || true
  fi
  [[ "$prev_count" =~ ^[0-9]+$ ]] || prev_count=0
  [[ "$prev_time" =~ ^[0-9]+$ ]] || prev_time=0

  if ((prev_count == orphan_count && now - prev_time < throttle)); then
    do_log "INFO orphan-process advisory throttled by $stamp"
    return 0
  fi

  # Leaked test fixtures are counted apart: not a lane's work (SPL-8466)
  local fx="${orphan_fixture_n:-0}" what="$orphan_count orphaned runner process(es) detected"
  ((fx > 0)) && what="$((orphan_count - fx)) orphaned runner process(es) and $fx leaked test-fixture process(es) detected (test-fixture: a test's private tmux server or its SPOOL_TEST=1 processes, not a lane runner; no lane to send, stop each by its own tmux server)"
  body="orphan-process ADVISORY on $box: $what: $orphan_summary. ${ORPHAN_PROCESS_KILL_NOTE:-Advisory only (no ORPHAN_PROCESS_KILL=1): termination left to lane lifecycle and harness exit traps.}"

  if [[ "$dry" != 0 ]]; then
    do_log "INFO PLAN note to $to on task $task: $body"
    return 0
  fi

  read -ra send <<<"${ORPHAN_PROCESS_SEND_CMD:-}"
  if ! ((${#send[@]})); then
    send=(bash "${PROJ_PATH:-.}/../csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh")
    [[ -f "${send[1]}" ]] || { do_log "WARN no spool-send.sh at ${send[1]}: alert not sent"; return 0; }
  fi

  if timeout -k 2 "$send_tmo" "${send[@]}" --from "$from" --to "$to" --kind note --task "$task" \
    --no-poke --body "$body" >/dev/null 2>&1; then
    { mkdir -p "$(dirname "$stamp")" && echo "$orphan_count $now" >"$stamp"; } 2>/dev/null ||
      do_log "WARN cannot write $stamp: the next run alerts again"
    do_log "INFO orphan-process advisory note sent to $to"
  else
    do_log "WARN orphan-process: the note to $to failed"
  fi
  return 0
}

# Extract an agent id from a tmux window name, matching spool_id_of_window_var
# so "<id>-<hhmm>Z-retiring" is never treated as a live seat window.
orphan_process_window_agent_id() {
  local n="${1:-}" pre
  case "$n" in
    *": "*) pre="${n%%: *}"
            [[ "$pre" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && n="${n#*: }" ;;
  esac
  n="${n%% *}"
  n="${n%%@*}"
  [[ "$n" =~ ^([acgmoqu]-[0-9]+|[A-Z]{2,4}-[0-9]+)$ ]] || return 1
  printf '%s' "$n"
}

# Discover live agent IDs and live seat tmux pane PIDs from the box tmux server.
# Fills the caller's active_agents and live_tmux_pane_pids sets.
orphan_process_tmux_active() {
  local active_tsv="$1" tmux_sock="${SPOOL_TMUX_SOCKET:-}" w_name p_pid p_dead p_notice p_win w_id
  if [[ -z "$tmux_sock" && -f "$active_tsv" ]]; then
    local reg_uid
    reg_uid="$(stat -c %u "$active_tsv" 2>/dev/null || true)"
    [[ -n "$reg_uid" && -S "/tmp/tmux-$reg_uid/default" ]] && tmux_sock="/tmp/tmux-$reg_uid/default"
  fi
  local -a tmux_cmd=()
  if [[ -n "$tmux_sock" ]]; then
    tmux_cmd=(tmux -S "$tmux_sock")
  elif command -v tmux &>/dev/null; then
    tmux_cmd=(tmux)
  fi
  ((${#tmux_cmd[@]})) || return 0
  while IFS= read -r w_name; do
    [[ -z "$w_name" ]] && continue
    if [[ "$w_name" =~ (^|[^a-zA-Z0-9_-])([acgmoqu]-[0-9]+) ]]; then
      active_agents["${BASH_REMATCH[2]}"]=1
    fi
  done < <("${tmux_cmd[@]}" list-windows -a -F '#{window_name}' 2>/dev/null || true)
  while IFS=$'\t' read -r p_pid p_dead p_notice p_win; do
    p_notice="${p_notice#=}"; p_win="${p_win#=}"
    [[ "$p_pid" =~ ^[0-9]+$ && "$p_dead" != 1 ]] || continue
    if [[ -n "$p_notice" && -n "${active_agents[$p_notice]:-}" ]]; then
      live_tmux_pane_pids["$p_pid"]=1; continue
    fi
    w_id="$(orphan_process_window_agent_id "$p_win" || true)"
    [[ -n "$w_id" && -n "${active_agents[$w_id]:-}" ]] && live_tmux_pane_pids["$p_pid"]=1
  done < <("${tmux_cmd[@]}" list-panes -a -F $'#{pane_pid}\t#{pane_dead}\t=#{@spool_notices}\t=#{window_name}' 2>/dev/null || true)
}

# 1. Discover currently active agent IDs from registry.tsv and live tmux windows
# Fills the caller's active_agents and live_tmux_pane_pids sets.
orphan_process_active_ids() {
  local active_tsv="$1"
  if [[ -f "$active_tsv" ]]; then
    local a_row_id
    while IFS=$'\t' read -r a_row_id _rest; do
      [[ -z "$a_row_id" || "$a_row_id" == \#* ]] && continue
      a_row_id="${a_row_id%@*}"
      # an "@box" row cleans to an empty id: bash refuses an empty key (SPL-7262)
      [[ -n "$a_row_id" ]] || continue
      active_agents["$a_row_id"]=1
    done < "$active_tsv"
  fi
  orphan_process_tmux_active "$active_tsv"
}

# 2. Load retired agent IDs into hash set (excluding currently active lanes)
# Fills the caller's retired_agents map: id -> its latest retired-utc (column 6),
# 0 when no row has one; reads active_agents. awk cuts the columns because read
# would collapse the empty pane and worktree columns of a synthesized row.
orphan_process_retired_ids() {
  local retired_tsv="$1"
  if [[ -f "$retired_tsv" ]]; then
    local r_id r_ts
    while IFS=$'\t' read -r r_id r_ts; do
      [[ -z "$r_id" || "$r_id" == \#* ]] && continue
      r_id="${r_id%@*}"
      [[ -n "$r_id" ]] || continue
      # If this agent ID is currently active (reused id with live row/window), it is NOT retired
      [[ -n "${active_agents[$r_id]:-}" ]] && continue
      [[ "$r_ts" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || r_ts=0
      if [[ "$r_ts" > "${retired_agents[$r_id]:-}" ]]; then
        retired_agents["$r_id"]="$r_ts"
      fi
    done < <(awk -F'\t' '{print $1 "\t" $6}' "$retired_tsv")
  fi
}

# orphan_process_start_ticks <proc dir> <pid>: the pid's starttime (stat field
# 22) in clock ticks, empty when unknown.
orphan_process_start_ticks() {
  local stat_content
  local -a stat_fields
  [[ -r "$1/$2/stat" ]] || return 0
  stat_content="$(<"$1/$2/stat")" 2>/dev/null || return 0
  # After the comm's closing paren the state is field 3, so starttime (22) is index 19
  read -ra stat_fields <<<"${stat_content##*)}"
  [[ "${stat_fields[19]:-}" =~ ^[0-9]+$ ]] && printf '%s' "${stat_fields[19]}"
  return 0
}

# True when the pid started after the retire: it cannot be that retired lane's
# process, it is a new spawn of the reused id that has no registry row yet.
# Unknown start or retire time -> false, so the process stays flagged; true for
# a pid read as the agent user, which fails closed (SPL-9487).
# Reads proc_dir, boot_s, clk_tck, agent_read; caches in the caller's retired_epoch.
orphan_process_started_after_retire() {
  local pid="$1" r_ts="$2" start_ticks unknown=1
  [[ -n "${agent_read[$pid]:-}" ]] && unknown=0
  [[ "$boot_s" =~ ^[0-9]+$ && "$r_ts" != 0 ]] || return "$unknown"
  start_ticks="$(orphan_process_start_ticks "$proc_dir" "$pid")"
  [[ -n "$start_ticks" ]] || return "$unknown"
  if [[ -z "${retired_epoch[$r_ts]:-}" ]]; then
    retired_epoch["$r_ts"]="$(date -u -d "${r_ts:0:4}-${r_ts:4:2}-${r_ts:6:2}T${r_ts:9:2}:${r_ts:11:2}:${r_ts:13:2}Z" +%s 2>/dev/null)" || return "$unknown"
  fi
  ((boot_s + start_ticks / clk_tck > retired_epoch[$r_ts]))
}

# Provenance 1: Process environ contains AGENT_ID or SPOOL_AGENT_ID (the lane
# launcher exports only the latter, SPL-7124) in registry.retired.tsv (and not active)
# Reads the p_dirs, boot_s, clk_tck of orphan_process_dirs; fills candidate_provenance / candidate_agent,
# and active_env_pids: a pid whose environ names an active id, which no provenance may flag (SPL-7680).
orphan_process_environ_candidates() {
  local env_line p_file p_pid a_id a_clean
  while IFS= read -r env_line; do
    [[ -z "$env_line" ]] && continue
    p_file="${env_line%%:*}"
    a_id="${env_line#*AGENT_ID=}"
    a_id="${a_id%%$'\r'*}"
    a_id="${a_id%%$'\n'*}"
    p_pid="${p_file%/environ}"
    p_pid="${p_pid##*/}"
    [[ "$p_pid" =~ ^[0-9]+$ ]] || continue
    a_clean="${a_id%@*}"
    # AGENT_ID= with no value, or only "@box": no id, and no empty key (SPL-7262)
    [[ -n "$a_clean" ]] || continue
    # An active id in either variable protects the pid from every provenance
    if [[ -n "${active_agents[$a_clean]:-}" ]]; then
      active_env_pids["$p_pid"]=1
      continue
    fi
    # One id per pid: AGENT_ID and SPOOL_AGENT_ID name the same lane
    [[ -n "${candidate_agent[$p_pid]:-}" ]] && continue

    if [[ -n "${retired_agents[$a_clean]:-}" ]]; then
      orphan_process_started_after_retire "$p_pid" "${retired_agents[$a_clean]}" && continue
      candidate_provenance["$p_pid"]="retired-agent:$a_id"
      candidate_agent["$p_pid"]="$a_id"
    fi
  done < <(
    grep -s -z -H -E '^(SPOOL_)?AGENT_ID=' "${p_dirs[@]/%//environ}" 2>/dev/null | tr '\0' '\n' | grep -E ':(SPOOL_)?AGENT_ID='
    ((${#agent_env_lines[@]})) && printf '%s\n' "${agent_env_lines[@]}"
  )
}

# Provenance 2b: cwd in the kept worktree <wt_root>/<id>/... of a retired id (SPL-7124).
# The disk guard keeps a retired lane's worktree 24 h, so a server it left
# behind has a cwd that is not (deleted). Reads active_agents, retired_agents;
# fills candidate_cwd / candidate_agent / candidate_provenance.
orphan_process_retired_wt_candidate() {
  local c_pid="$1" c_path="$2" wt_root="$3" w_id
  [[ "$c_path" == "$wt_root"/* ]] || return 0
  w_id="${c_path#"$wt_root"/}"
  w_id="${w_id%%/*}"
  [[ -n "$w_id" ]] || return 0
  [[ -n "${retired_agents[$w_id]:-}" && -z "${active_agents[$w_id]:-}" ]] || return 0
  orphan_process_started_after_retire "$c_pid" "${retired_agents[$w_id]}" && return 0
  candidate_cwd["$c_pid"]="$c_path"
  [[ -n "${candidate_agent[$c_pid]:-}" ]] || candidate_agent["$c_pid"]="$w_id"
  if [[ -n "${candidate_provenance[$c_pid]:-}" ]]; then
    candidate_provenance["$c_pid"]+=",retired-worktree:$c_path"
  else
    candidate_provenance["$c_pid"]="retired-worktree:$c_path"
  fi
}

# Provenance 2c: cwd under a /tmp or /var/tmp clone named by a retired id
# (SPL-7680): r7-* review trees and *-e2e clones are no worktree, so neither 2
# nor 2b sees a runner left in one. The clone's top dir name must carry a
# retired, not active id and no active id; an id in the environ must be that
# retired one, so a live seat working in such a clone is never flagged, and an
# environ that cannot be read fails closed: not flagged.
# Reads tmp_roots, active_agents, retired_agents, proc_dir; fills candidate_*.
orphan_process_tmp_clone_candidate() {
  local c_pid="$1" c_path="$2" c_target="$3" root top="" rest t_id hit="" env_raw e_id
  for root in "${tmp_roots[@]}"; do
    root="${root%/}"
    [[ -n "$root" && "$c_path" == "$root"/?* ]] || continue
    top="${c_path#"$root"/}"; top="${top%%/*}"
    break
  done
  [[ -n "$top" ]] || return 0
  rest="$top"
  # A token is a whole id: no letter or digit on either side. The cut keeps the
  # matched text's end, so the next match never gets a boundary the name lacks.
  while [[ "$rest" =~ (^|[^a-zA-Z0-9])([acgmoqu]-[0-9]{3,})([^a-zA-Z0-9]|$) ]]; do
    t_id="${BASH_REMATCH[2]}"
    [[ -n "${active_agents[$t_id]:-}" ]] && return 0
    [[ -z "$hit" && -n "${retired_agents[$t_id]:-}" ]] && hit="$t_id"
    rest="${rest#*"${BASH_REMATCH[1]}$t_id"}"
  done
  [[ -n "$hit" ]] || return 0
  if [[ -n "${agent_read[$c_pid]:-}" ]]; then
    env_raw="${agent_env_ids[$c_pid]:-}"  # the filter drops a pid whose environ was not read
  else
    [[ -r "$proc_dir/$c_pid/environ" ]] || return 0
    env_raw="$(tr '\0' '\n' <"$proc_dir/$c_pid/environ" 2>/dev/null)" || return 0
  fi
  while IFS= read -r e_id; do
    [[ "$e_id" =~ ^(SPOOL_)?AGENT_ID=([^@]*) ]] || continue
    [[ -z "${BASH_REMATCH[2]}" || "${BASH_REMATCH[2]}" == "$hit" ]] || return 0
  done <<<"$env_raw"
  orphan_process_started_after_retire "$c_pid" "${retired_agents[$hit]}" && return 0
  candidate_cwd["$c_pid"]="$c_target"
  [[ -n "${candidate_agent[$c_pid]:-}" ]] || candidate_agent["$c_pid"]="$hit"
  if [[ -n "${candidate_provenance[$c_pid]:-}" ]]; then
    candidate_provenance["$c_pid"]+=",retired-tmp-clone:$c_target"
  else
    candidate_provenance["$c_pid"]="retired-tmp-clone:$c_target"
  fi
}

# Provenance 2: Process working directory points to a removed worktree ((deleted)),
# or (2b) into a retired id's kept worktree, or (2c) into a retired id's tmp clone.
# Reads the cwd_lines of orphan_process_cwd_read; fills candidate_cwd / candidate_provenance.
orphan_process_cwd_candidates() {
  local wt_root="$1"
  local cwd_line c_target link_path c_pid c_clean path_agent
  for cwd_line in "${cwd_lines[@]}"; do
    [[ "$cwd_line" == *" -> "* ]] || continue
    c_target="${cwd_line##*-> }"
    c_target="${c_target#\'}"; c_target="${c_target%\'}"
    c_target="${c_target#\"}"; c_target="${c_target%\"}"
    c_clean="${c_target% (deleted)}"
    link_path="${cwd_line% -> *}"
    link_path="${link_path##* }"
    c_pid="${link_path%/cwd}"
    c_pid="${c_pid##*/}"
    [[ "$c_pid" =~ ^[0-9]+$ ]] || continue
    orphan_process_tmp_clone_candidate "$c_pid" "$c_clean" "$c_target"

    if [[ "$cwd_line" != *" (deleted)"* ]]; then
      orphan_process_retired_wt_candidate "$c_pid" "$c_target" "$wt_root"
      continue
    fi

    # Must point to a worktree path (<wt_root>/* or */csi-spl-wt/* or */wt/[acgmq]-[0-9]*)
    if [[ "$c_clean" != "$wt_root"/* && "$c_clean" != */csi-spl-wt/* && ! "$c_clean" =~ /wt/([acgmq]-[0-9]+|[^/]+) ]]; then
      continue
    fi

    # If the worktree path belongs to an active agent, do not flag
    path_agent=""
    if [[ "$c_clean" =~ /([acgmq]-[0-9]+) ]]; then
      path_agent="${BASH_REMATCH[1]}"
    fi
    if [[ -n "$path_agent" && -n "${active_agents[$path_agent]:-}" ]]; then
      continue
    fi

    candidate_cwd["$c_pid"]="$c_target"
    if [[ -n "${candidate_provenance[$c_pid]:-}" ]]; then
      candidate_provenance["$c_pid"]+=",deleted-worktree:$c_target"
    else
      candidate_provenance["$c_pid"]="deleted-worktree:$c_target"
    fi
  done
}

# orphan_process_cwd_read <proc dir>: fills cwd_lines with the `ls -l` line of
# each pid's cwd link, and cwd_unread (pid -> owner uid, 0 when the real or the
# effective uid is 0) with each pid whose link could not be read: ls prints it
# with no " -> ". A pid that ended meanwhile has no status and is not counted.
orphan_process_cwd_read() {
  local line
  local -a st_files=()
  mapfile -t cwd_lines < <(ls -l "${p_dirs[@]/%//cwd}" 2>/dev/null)
  for line in "${cwd_lines[@]}"; do
    [[ "$line" != *" -> "* && "$line" =~ /([0-9]+)/cwd$ ]] && st_files+=("$1/${BASH_REMATCH[1]}/status")
  done
  ((${#st_files[@]})) || return 0
  while IFS= read -r line; do
    [[ "$line" =~ /([0-9]+)/status:Uid:[[:space:]]+([0-9]+)[[:space:]]+([0-9]+) ]] || continue
    cwd_unread["${BASH_REMATCH[1]}"]="${BASH_REMATCH[2]}"
    [[ "${BASH_REMATCH[3]}" == 0 ]] && cwd_unread["${BASH_REMATCH[1]}"]=0
  done < <(grep -s -H -m1 '^Uid:' "${st_files[@]}" 2>/dev/null)
  return 0
}

# orphan_process_agent_read <proc dir>: the cwd links of SPOOL_AGENT_USER's
# processes that orphan_process_cwd_read could not read, read as that user in
# one call (SPL-9487). Adds them to cwd_lines and agent_read and drops them from
# cwd_unread; then reads their environ. Nothing when the user is unset, root,
# unknown or the caller, or when sudo is refused.
orphan_process_agent_read() {
  local u uid pid line
  local -a dirs=() lines=() as
  u="$(spl_box_key SPOOL_AGENT_USER)"
  [[ -n "$u" ]] || return 0
  if [[ "$u" =~ ^[0-9]+$ ]]; then uid="$u" u="#$u"; else uid="$(id -u -- "$u" 2>/dev/null)"; fi
  [[ "$uid" =~ ^[0-9]+$ && "$uid" != 0 && "$uid" != "$(id -u)" ]] || return 0
  for pid in "${!cwd_unread[@]}"; do
    [[ "${cwd_unread[$pid]}" == "$uid" ]] && dirs+=("$1/$pid")
  done
  ((${#dirs[@]})) || return 0
  as=(timeout -k 2 20 sudo -n -u "$u")
  mapfile -t lines < <("${as[@]}" ls -l "${dirs[@]/%//cwd}" 2>/dev/null </dev/null)
  dirs=()
  for line in "${lines[@]}"; do
    [[ "${line% -> *}" =~ /([0-9]+)/cwd$ && "$line" == *" -> "* ]] || continue
    pid="${BASH_REMATCH[1]}"
    [[ "${cwd_unread[$pid]:-}" == "$uid" ]] || continue
    unset "cwd_unread[$pid]"
    agent_read["$pid"]=1; cwd_lines+=("$line"); dirs+=("$1/$pid")
  done
  ((${#dirs[@]})) || return 0
  orphan_process_agent_environ
}

# The environ of the agent_read pids, as the same user: only the id variables
# and SPOOL_TEST=1 are asked for. Reads as, dirs of orphan_process_agent_read;
# fills agent_env_lines (for provenance 1), agent_env_ids (for 2c),
# agent_env_test, and agent_env_ok: the environ could be read, asked after the
# values, so a pid with no id in the maps has none, not an unread one.
orphan_process_agent_environ() {
  local rec pid rx=$'^[^:]*/([0-9]+)/environ:((SPOOL_)?AGENT_ID=[^\n]*|SPOOL_TEST=1$)'
  while IFS= read -r -d '' rec; do
    [[ "$rec" =~ $rx ]] || continue
    pid="${BASH_REMATCH[1]}"
    if [[ "${BASH_REMATCH[2]}" == SPOOL_TEST=1 ]]; then agent_env_test["$pid"]=1; continue; fi
    agent_env_ids["$pid"]+="${BASH_REMATCH[2]}"$'\n'
    agent_env_lines+=("${BASH_REMATCH[0]}")
  done < <("${as[@]}" grep -s -z -H -E '^((SPOOL_)?AGENT_ID=|SPOOL_TEST=1$)' "${dirs[@]/%//environ}" 2>/dev/null </dev/null)
  while IFS= read -r rec; do
    [[ "$rec" =~ /([0-9]+)/environ:[0-9]+$ ]] && agent_env_ok["${BASH_REMATCH[1]}"]=1
  done < <("${as[@]}" grep -s -z -c -H '' "${dirs[@]/%//environ}" 2>/dev/null </dev/null)
  return 0
}

# One WARN line: how many processes have a cwd nobody could read, by owner uid
# (SPL-9487), on stderr under --json. Reads cwd_unread.
orphan_process_unread_report() {
  local pid uid line=""
  local -A by_uid=()
  ((${#cwd_unread[@]})) || return 0
  for pid in "${!cwd_unread[@]}"; do
    uid="${cwd_unread[$pid]}"
    by_uid["$uid"]=$((${by_uid[$uid]:-0} + 1))
  done
  while IFS= read -r uid; do
    line+="${line:+, }uid $uid: ${by_uid[$uid]}"
  done < <(printf '%s\n' "${!by_uid[@]}" | sort -n)
  line="WARN orphan-process could not read the cwd of ${#cwd_unread[@]} process(es), not checked by cwd: $line"
  if (($1)); then do_log "$line" >&2; else do_log "$line"; fi
}

# 3. Gather process directories
# Sets the caller's scanned_pids; the two provenance scans fill the candidate_* maps.
orphan_process_dirs() {
  local proc_dir="$1" wt_root="$2"
  shopt -s nullglob
  local p_dirs=("$proc_dir"/[0-9]*)
  shopt -u nullglob
  scanned_pids=${#p_dirs[@]}
  # Start-time state of orphan_process_started_after_retire, shared by both scans
  local boot_s clk_tck
  local -A retired_epoch=()
  local -a tmp_roots cwd_lines=() agent_env_lines=()
  local -A agent_env_ids=()
  read -ra tmp_roots <<<"${ORPHAN_TMP_ROOTS:-/tmp /var/tmp}"
  boot_s="$(awk '$1 == "btime" { print $2; exit }' "$proc_dir/stat" 2>/dev/null)"
  clk_tck="$(getconf CLK_TCK 2>/dev/null)"
  [[ "$clk_tck" =~ ^[1-9][0-9]*$ ]] || clk_tck=100

  if ((scanned_pids > 0)); then
    orphan_process_cwd_read "$proc_dir"
    orphan_process_agent_read "$proc_dir"
    orphan_process_environ_candidates
    orphan_process_cwd_candidates "$wt_root"
  fi
  # The start time is read with the provenance, so the kill's recheck spans the whole run
  local c_pid
  for c_pid in "${!candidate_provenance[@]}"; do
    orphan_start["$c_pid"]="$(orphan_process_start_ticks "$proc_dir" "$c_pid")"
  done
}

# True when comm/cmdline matches a live seat's spool dir (<spool_root>/<live id>/...)
# or notice strip (spool-notice-pane.sh or tail of .../<live id>/.pokes/notices.log).
# Regexes match inside a cmdline because arguments follow flags or paths.
orphan_process_cmdline_live_seat() {
  local comm="$1" cmd="$2" root="$3" rest id
  local argv0="${cmd%% *}"
  local q_pre=$'(^|[[:space:]=:\'"`])' q_post=$'(/|[[:space:]\'"`]|$)'
  local id_rx='([acgmoqu]-[0-9]+|[A-Z]{2,4}-[0-9]+)'
  if [[ -n "$root" ]]; then
    rest="$cmd"
    while [[ "$rest" =~ $q_pre"$root"/$id_rx$q_post ]]; do
      id="${BASH_REMATCH[2]}"
      [[ -n "${active_agents[$id]:-}" ]] && return 0
      rest="${rest#*"$root/$id"}"
    done
  fi
  if [[ "$cmd" =~ (^|[[:space:]/])spool-notice-pane\.sh([[:space:]]|$) ]] ||
     [[ "$comm" == tail || "${argv0##*/}" == tail ]]; then
    rest="$cmd"
    while [[ "$rest" =~ /$id_rx/\.pokes/notices\.log([[:space:]\'\"]|$) ]]; do
      id="${BASH_REMATCH[1]}"
      [[ -n "${active_agents[$id]:-}" ]] && return 0
      rest="${rest#*"/$id/.pokes/notices.log"}"
    done
  fi
  return 1
}

# True when pid (not a leaked test fixture) belongs to a live seat via its
# tmux pane or cmdline (walking up to 64 parent steps).
orphan_process_is_live_seat() {
  local proc_dir="$1" pid="$2" cur="$2" steps=0 comm cmd stat_content _st ppid
  orphan_process_test_fixture "$proc_dir" "$pid" >/dev/null && return 1
  while [[ "$cur" =~ ^[0-9]+$ ]] && ((cur > 1 && steps < 64)); do
    steps=$((steps + 1))
    [[ -n "${live_tmux_pane_pids[$cur]:-}" ]] && return 0
    comm="" cmd=""
    [[ -r "$proc_dir/$cur/comm" ]] && comm="$(<"$proc_dir/$cur/comm")" 2>/dev/null || true
    [[ -r "$proc_dir/$cur/cmdline" ]] && cmd="$(tr '\0' ' ' <"$proc_dir/$cur/cmdline" 2>/dev/null)" || true
    if [[ -n "$cmd" ]] && orphan_process_cmdline_live_seat "$comm" "$cmd" "$spool_root"; then
      return 0
    fi
    [[ -r "$proc_dir/$cur/stat" ]] || break
    stat_content="$(<"$proc_dir/$cur/stat")" 2>/dev/null || break
    read -r _st ppid _ <<<"${stat_content##*)}"
    [[ "$ppid" != "$cur" ]] || break
    cur="$ppid"
  done
  return 1
}

# 4. Filter candidates through active agent preservation, never-list, and self protection
# Reads candidate_*; fills orphan_pids and the orphan_* maps.
orphan_process_filter() {
  local proc_dir="$1"
  local cand_pid p_comm p_cmdline stat_content post_comm _state p_ppid
  for cand_pid in "${!candidate_provenance[@]}"; do
    # Self-protection
    [[ "$cand_pid" == "$$" || "$cand_pid" == "${BASHPID:-$$}" ]] && continue
    # Its own environ names an active seat: never an orphan, whatever its cwd (SPL-7680)
    [[ -n "${active_env_pids[$cand_pid]:-}" ]] && continue
    # Read as the agent user: every fact the spare rules need must be readable (SPL-9487)
    if [[ -n "${agent_read[$cand_pid]:-}" ]]; then
      [[ -n "${agent_env_ok[$cand_pid]:-}" && -r "$proc_dir/$cand_pid/cmdline" && -n "${orphan_start[$cand_pid]:-}" ]] || continue
    fi

    p_comm=""
    if [[ -r "$proc_dir/$cand_pid/comm" ]]; then
      p_comm="$(<"$proc_dir/$cand_pid/comm")" 2>/dev/null || true
    fi

    p_cmdline=""
    if [[ -r "$proc_dir/$cand_pid/cmdline" ]]; then
      p_cmdline="$(tr '\0' ' ' < "$proc_dir/$cand_pid/cmdline" 2>/dev/null || true)"
    fi

    p_ppid=1
    if [[ -r "$proc_dir/$cand_pid/stat" ]]; then
      stat_content="$(<"$proc_dir/$cand_pid/stat")" 2>/dev/null || true
      if [[ -n "$stat_content" ]]; then
        [[ -z "$p_comm" ]] && { p_comm="${stat_content#*(}"; p_comm="${p_comm%)*}"; }
        post_comm="${stat_content##*)}"
        read -r _state p_ppid _rest <<< "$post_comm"
      fi
    fi
    [[ -z "$p_comm" ]] && p_comm="unknown"
    [[ "$p_ppid" =~ ^[0-9]+$ ]] || p_ppid=1

    # Check explicit never-list: tmux, systemd, do_spl_watchdog, runner listeners
    if orphan_process_is_never_listed "$p_comm" "$p_cmdline"; then
      continue
    fi

    # The owner's UI: its browser tree (SPL-8455) or its user (SPL-8509), never listed
    orphan_process_spare_owner_ui "$proc_dir" "$cand_pid" && continue

    # Live seat notice strips, spool-dir args, and live tmux panes (SPL-7818)
    orphan_process_is_live_seat "$proc_dir" "$cand_pid" && continue

    # Fallback to extract agent ID from cwd path if environ lacked AGENT_ID
    if [[ -z "${candidate_agent[$cand_pid]:-}" ]]; then
      local raw_cwd="${candidate_cwd[$cand_pid]:-}"
      if [[ "$raw_cwd" =~ /(csi-spl-wt|wt)/([^/ ]+) ]]; then
        candidate_agent["$cand_pid"]="${BASH_REMATCH[2]}"
      fi
    fi

    # Extra active agent protection: if candidate agent is active, skip
    local check_agent="${candidate_agent[$cand_pid]:-}"
    check_agent="${check_agent%@*}"
    if [[ -n "$check_agent" && -n "${active_agents[$check_agent]:-}" ]]; then
      continue
    fi

    orphan_pids+=("$cand_pid")
    orphan_comm["$cand_pid"]="$p_comm"
    orphan_cmdline["$cand_pid"]="${p_cmdline:0:80}"
    orphan_ppid["$cand_pid"]="$p_ppid"
    orphan_prov["$cand_pid"]="${candidate_provenance[$cand_pid]}"
    local fx_why
    if fx_why="$(orphan_process_test_fixture "$proc_dir" "$cand_pid")"; then
      orphan_prov["$cand_pid"]="test-fixture:$fx_why,${orphan_prov[$cand_pid]}"
      orphan_fixture_n=$((orphan_fixture_n + 1))
    fi
  done
}

# Opt-in kill (SPL-7680): ORPHAN_PROCESS_KILL=1 signals each orphan by its own
# pid, never a pattern. DRY_RUN=1 lists; DRY_RUN=0 re-reads the start time
# first, so a pid that ended or was reused since the scan is skipped. A fixture
# procfs never reaches the real kill. A root process, or one whose Uid cannot be
# read, is never signalled. Sets ORPHAN_PROCESS_KILL_NOTE for the alert.
# orphan_process_uid <proc dir> <pid>: the real uid from status, 0 when the real
# or the effective uid is 0 (a setuid-root process), empty when unknown.
orphan_process_uid() {
  local line
  [[ -r "$1/$2/status" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" =~ ^Uid:[[:space:]]+([0-9]+)[[:space:]]+([0-9]+) ]] || continue
    [[ "${BASH_REMATCH[2]}" == 0 ]] && { printf '0'; return 0; }
    printf '%s' "${BASH_REMATCH[1]}"; return 0
  done <"$1/$2/status" 2>/dev/null
  return 0
}

orphan_process_kill() {
  local dry="$1" proc_dir="$2" opid now_start uid sent=0
  local -a kill_cmd
  [[ "${ORPHAN_PROCESS_KILL:-0}" == 1 ]] || return 0
  read -ra kill_cmd <<<"${ORPHAN_PROCESS_KILL_CMD:-}"
  if ! ((${#kill_cmd[@]})); then
    [[ "$proc_dir" == /proc ]] || { do_log "WARN ORPHAN_PROCESS_KILL refused: ORPHAN_PROC_DIR=$proc_dir is not /proc"; return 0; }
    kill_cmd=(kill -TERM)
  fi
  for opid in "${orphan_pids[@]}"; do
    if [[ "$dry" != 0 ]]; then
      do_log "INFO PLAN kill -TERM $opid (${orphan_comm[$opid]}, ${orphan_prov[$opid]})"
      continue
    fi
    uid="$(orphan_process_uid "$proc_dir" "$opid")"
    if [[ ! "$uid" =~ ^[0-9]+$ || "$uid" == 0 ]]; then
      do_log "WARN skip kill pid=$opid: uid '${uid:-unknown}' (root or unreadable)"
      continue
    fi
    now_start="$(orphan_process_start_ticks "$proc_dir" "$opid")"
    if [[ -z "$now_start" || "$now_start" != "${orphan_start[$opid]:-}" ]]; then
      do_log "WARN skip kill pid=$opid: no start time, or it changed since the scan"
      continue
    fi
    if "${kill_cmd[@]}" "$opid" 2>/dev/null; then
      sent=$((sent + 1)); do_log "INFO SIGTERM sent to orphan pid=$opid"
    else
      do_log "WARN kill -TERM $opid failed"
    fi
  done
  if [[ "$dry" != 0 ]]; then
    ORPHAN_PROCESS_KILL_NOTE="Opt-in kill (ORPHAN_PROCESS_KILL=1) under DRY_RUN=1: would SIGTERM ${#orphan_pids[@]} by pid."
    return 0
  fi
  ORPHAN_PROCESS_KILL_NOTE="Opt-in kill (ORPHAN_PROCESS_KILL=1): SIGTERM sent to $sent of ${#orphan_pids[@]} by pid."
  do_log "INFO orphan-process: SIGTERM sent to $sent of ${#orphan_pids[@]} orphan(s)"
}

# --json: print the orphans as one JSON array (reads orphan_pids and the maps)
orphan_process_json() {
  local -a json_items=()
  local opid e_agent e_comm e_prov e_cwd e_cmd e_kind
  for opid in "${orphan_pids[@]}"; do
    e_agent="$(orphan_process_json_escape "${candidate_agent[$opid]:-}")"
    e_comm="$(orphan_process_json_escape "${orphan_comm[$opid]}")"
    e_prov="$(orphan_process_json_escape "${orphan_prov[$opid]}")"
    e_cwd="$(orphan_process_json_escape "${candidate_cwd[$opid]:-}")"
    e_cmd="$(orphan_process_json_escape "${orphan_cmdline[$opid]}")"
    e_kind=runner; [[ "${orphan_prov[$opid]}" == test-fixture:* ]] && e_kind=test-fixture
    json_items+=("{\"pid\":$opid,\"ppid\":${orphan_ppid[$opid]},\"kind\":\"$e_kind\",\"agent_id\":\"$e_agent\",\"comm\":\"$e_comm\",\"provenance\":\"$e_prov\",\"cwd\":\"$e_cwd\",\"cmdline\":\"$e_cmd\"}")
  done
  printf '[%s]\n' "$(IFS=,; echo "${json_items[*]}")"
}

# Report detected orphans
orphan_process_report() {
  local orphan_count="$1" scanned_pids="$2" ms="$3"
  local opid kind
  for opid in "${orphan_pids[@]}"; do
    kind=runner; [[ "${orphan_prov[$opid]}" == test-fixture:* ]] && kind=test-fixture
    do_log "WARN orphan pid=$opid ppid=${orphan_ppid[$opid]} kind=$kind agent=${candidate_agent[$opid]:--} comm=${orphan_comm[$opid]} provenance=${orphan_prov[$opid]} cwd=${candidate_cwd[$opid]:--} cmdline=${orphan_cmdline[$opid]}"
  done

  do_log "WARN orphan-process ADVISORY: $orphan_count orphan process(es) detected (scanned $scanned_pids pids in ${ms} ms)"
}

# Build concise summary for advisory note (up to 5 pids), then alert
orphan_process_summary_alert() {
  local orphan_count="$1" dry="$2"
  local opid summary_str="" count_in_summary=0
  for opid in "${orphan_pids[@]}"; do
    ((count_in_summary++))
    if ((count_in_summary <= 5)); then
      [[ -n "$summary_str" ]] && summary_str+=", "
      summary_str+="pid $opid (${orphan_comm[$opid]}, ${orphan_prov[$opid]})"
    fi
  done
  if ((orphan_count > 5)); then
    summary_str+=" and $((orphan_count - 5)) more"
  fi

  orphan_process_alert "$orphan_count" "$summary_str" "$dry"
}

# One SPARED line per owner UI tree (SPL-8455), one for the UI user (SPL-8509); on stderr under --json, so the
# JSON array stays the only stdout. Reads spared_profile / spared_pids.
orphan_process_spared() {
  local root line
  for root in "${!spared_profile[@]}"; do
    line="INFO SPARED owner-ui tree root=$root profile=${spared_profile[$root]} pids=${spared_pids[$root]}"
    if (($1)); then do_log "$line" >&2; else do_log "$line"; fi
  done
  [[ -n "$spared_user_pids" ]] || return 0
  line="INFO SPARED owner-ui user=$ui_user uid=$ui_uid pids=$spared_user_pids"
  if (($1)); then do_log "$line" >&2; else do_log "$line"; fi
  return 0
}

# Print the result (--json, the OK line, or the report + alert).
# Exit 0 when 0 orphans found, 1 when orphans detected.
orphan_process_emit() {
  local json_mode="$1" dry="$2" scanned_pids="$3" ms="$4" proc_dir="$5"
  local orphan_count=${#orphan_pids[@]}

  orphan_process_spared "$json_mode"
  orphan_process_unread_report "$json_mode"
  if ((json_mode)); then
    orphan_process_json
    if ((orphan_count == 0)); then return 0; else return 1; fi
  fi

  if ((orphan_count == 0)); then
    if ((${#cwd_unread[@]})); then
      do_log "INFO orphan-process: 0 orphan processes found, but the cwd of ${#cwd_unread[@]} of $scanned_pids pids could not be read (${ms} ms)"
    else
      do_log "INFO orphan-process OK: 0 orphan processes found (scanned $scanned_pids pids in ${ms} ms)"
    fi
    orphan_process_clear "$dry"
    return 0
  fi

  orphan_process_report "$orphan_count" "$scanned_pids" "$ms"
  orphan_process_kill "$dry" "$proc_dir"
  orphan_process_summary_alert "$orphan_count" "$dry"
  return 1
}

do_fleet_orphan_process_reap() {
  local proc_dir="${ORPHAN_PROC_DIR:-/proc}"
  local active_tsv="${ORPHAN_ACTIVE_REGISTRY:-${SPOOL_ROOT:-/var/spool-hub}/registry.tsv}"
  local retired_tsv="${ORPHAN_RETIRED_REGISTRY:-${SPOOL_ROOT:-/var/spool-hub}/registry.retired.tsv}"
  local spool_root="${ORPHAN_SPOOL_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}"
  spool_root="${spool_root%/}"
  spl_run_paths >/dev/null 2>&1 || true
  local wt_root="${ORPHAN_WT_ROOT:-${SPOOL_WT_ROOT:-${SPL_WT_ROOT:-}}}"
  [[ -n "$wt_root" ]] || { echo "FATAL orphan-process-reap: no worktree root (set ORPHAN_WT_ROOT; no APP_PATH to derive it)"; return 1; }
  local dry="${DRY_RUN:-1}"
  local t0 ms scanned_pids=0
  local json_mode=0
  local orphan_fixture_n=0  # leaked test fixtures among the orphans (step 4, SPL-8466)

  for arg in "$@"; do
    case "$arg" in
      --json) json_mode=1 ;;
    esac
  done

  [[ -d "$proc_dir" ]] || { do_log "FATAL ORPHAN_PROC_DIR '$proc_dir' is not a directory"; return 2; }

  t0="$(orphan_process_ms)"

  # Shared state, filled by the orphan_process_* steps through bash dynamic scope:
  #   active_agents, retired_agents     agent id sets (steps 1, 2)
  #   candidate_provenance / _agent / _cwd   per-pid candidates (step 3, read by 4)
  #   active_env_pids                   pids whose environ names an active id (step 3)
  #   cwd_unread                        pid -> owner uid of each cwd nobody could read (step 3, SPL-9487)
  #   agent_read / agent_env_ok / _test   pids whose cwd, environ, SPOOL_TEST=1 the agent user read (step 3)
  #   orphan_pids, orphan_comm / _cmdline / _ppid / _prov / _start   the kept orphans (step 4)
  #   spared_profile / spared_pids      owner UI trees left alone (step 4, SPL-8455)
  #   ui_uid / ui_user, spared_user_pids   the owner's UI user and its pids left alone (step 4, SPL-8509)
  #   ui_crashpad / ui_crashpad_twin    owner UI crashpad handlers, built on first use (step 4, SPL-8509 W1)
  #   scanned_pids                      the pid count (step 3)
  local -A active_agents=() retired_agents=() live_tmux_pane_pids=()
  local -A candidate_provenance=() candidate_agent=() candidate_cwd=() active_env_pids=()
  local -A cwd_unread=() agent_read=() agent_env_ok=() agent_env_test=()
  local -a orphan_pids=()
  local -A orphan_comm=() orphan_cmdline=() orphan_ppid=() orphan_prov=() orphan_start=()
  local -A spared_profile=() spared_pids=()
  local ui_uid="" ui_user="" spared_user_pids=""
  local -A ui_crashpad=() ui_crashpad_twin=()
  local ui_crashpad_built=0
  orphan_process_ui_uid_resolve

  orphan_process_active_ids "$active_tsv"
  orphan_process_retired_ids "$retired_tsv"
  orphan_process_dirs "$proc_dir" "$wt_root"
  orphan_process_filter "$proc_dir"

  ms=$(($(orphan_process_ms) - t0))
  local ORPHAN_PROCESS_KILL_NOTE=""
  orphan_process_emit "$json_mode" "$dry" "$scanned_pids" "$ms" "$proc_dir"
}

# do_orphan_process_reap - the filename's own action name (same guard)
do_orphan_process_reap() { do_fleet_orphan_process_reap "$@"; }

# The file name gives do_orphan_process_reap; the plan's action name is
# do_fleet_orphan_process_reap, registered here when run.sh sources the file.
if declare -p _func_to_file &>/dev/null; then
  _func_to_file["do_fleet_orphan_process_reap"]="${BASH_SOURCE[0]}"
fi
