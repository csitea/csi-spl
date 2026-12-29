# shellcheck shell=bash
# nowindow-alert.inc.sh - agent programs of any vendor that run in no window of
# this box's tmux server: one alert each to the orchestrator, one note when it
# is gone (SPL-9999, spec 058 section 12.8; owner rule SPL-8335). Sourced by
# do_spl_nowindow_check for NOWIN_CMD=alert and show. It stops nothing.
#
# Outside = no parent of the process is a tmux pane. Not its agent id: what an
# agent starts detached inherits the id of the agent, which has a window. A
# program under another vendor program (an MCP server, a sub-agent) belongs to
# that one. A test's stand-in (SPOOL_TEST=1 AND a program file below /tmp or
# /var/tmp, one sign is not enough) is named in the log only, for its first hour;
# so is the login check's probe (SPL_LOGIN_PROBE=1 and no agent id, SPL-10042).
#
# State: $SPOOL_ROOT/.nowindow/alerts.tsv, "<pid>:<start ticks> <who told:
# alert|watchdog> <facts>", tab-separated; a row leaves it when the process does.

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/nowindow-procs.inc.sh" || return 1

# "<pid>:<start ticks><TAB><facts>" per program outside tmux; 1 when the panes
# or the processes cannot be read (no pane at all proves nothing either).
nwa_look() {
  local root="${LANE_PROC_ROOT:-/proc}"
  local panes procs pid cli name file id up btime hz age signs stand=""
  local -a st=() pids=()
  local -A at=() known=() cliof=() idof=() tmp=() fake=()
  panes="$(nwc_panes)" && [[ -n "$panes" ]] || return 1
  procs="$(nwa_procs "$root")" || return 1
  while read -r pid _; do at[$pid]=1 known[$pid]=1; done <<<"$panes"
  while read -r pid cli name file; do
    [[ -n "$pid" ]] || continue
    # shellcheck disable=SC2034  # known is read through the nameref of nwc_under_pane
    pids+=("$pid") known[$pid]=1 cliof[$pid]="$cli"
    ! spl_is_agent_id "${name%%@*}" 2>/dev/null || idof[$pid]="${name%%@*}"
    [[ "$file" != /tmp/* && "$file" != /var/tmp/* ]] || tmp[$pid]=1
  done <<<"$procs"
  (( ${#pids[@]} )) || return 0
  while read -r pid id; do [[ -n "${idof[$pid]:-}" ]] || idof[$pid]="$id"; done < <(spool_proc_env_get "$root" SPOOL_AGENT_ID "${pids[@]}")
  while read -r pid id; do [[ "$id" != 1 || -z "${tmp[$pid]:-}" ]] || fake[$pid]="a test"; done < <(spool_proc_env_get "$root" SPOOL_TEST "${pids[@]}")
  while read -r pid id; do [[ "$id" != 1 || -n "${idof[$pid]:-}" ]] || fake[$pid]="the login probe"; done < <(spool_proc_env_get "$root" SPL_LOGIN_PROBE "${pids[@]}")
  btime="$(awk '$1 == "btime" { print $2 }' "$root/stat")" hz="$(getconf CLK_TCK)"
  age="$(cut -d. -f1 "$root/uptime" 2>/dev/null)"
  for pid in "${pids[@]}"; do
    up="$(awk '/^PPid:/ { print $2; exit }' "$root/$pid/status" 2>/dev/null)"
    [[ -n "$up" && -z "${at[$pid]:-}" ]] && ! nwc_under_pane "$root" "$up" known || continue
    read -r -a st < <(sed 's/^.*) //' "$root/$pid/stat" 2>/dev/null)
    [[ "${st[19]:-}" =~ ^[0-9]+$ ]] || continue  # it ended meanwhile
    signs=""
    if [[ -n "${fake[$pid]:-}" ]]; then  # an age that cannot be read excuses nothing
      if [[ "$age" =~ ^[0-9]+$ ]] && (( age - st[19] / hz <= 3600 )); then stand+=" $pid"; continue; fi
      signs=", carries the signs of ${fake[$pid]} but has run for more than 60 minutes"
    fi
    cli="${cliof[$pid]}"
    case "$cli" in antigravity) cli=agy ;; vibe | vibe-rs | Vibe-CLI) cli=mistral ;; esac
    id="${idof[$pid]:-}"
    printf '%s:%s\tpid %s, %s, %s, user %s, started %s%s%s\n' "$pid" "${st[19]}" "$pid" "$cli" "${id:+agent id }${id:-no agent id}" \
      "$(stat -c %U "$root/$pid" 2>/dev/null)" "$(date -u -d "@$(( btime + st[19] / hz ))" +%FT%TZ)" \
      "$(! grep -qE 'docker|containerd|kubepods|libpod|lxc' "$root/$pid/cgroup" 2>/dev/null || echo ', in a container')" "$signs"
  done
  [[ -z "$stand" ]] || echo "INFO stand-ins of a test or login probes, not alerted: pid$stand" >&2
}

nwa_show() {
  local out
  out="$(nwa_look)" || { echo "SKIP tmux or the process table could not be read: nothing is known"; return 2; }
  if [[ -n "$out" ]]; then cut -f2- <<<"$out"; else echo "OK every agent program on this box runs in a tmux window"; fi
}

# One note to the orchestrator; spool-send's codes below 10 = delivered.
nwa_send() {  # BODY
  local from rc=0
  local -a send
  read -r -a send <<<"${NOWIN_SEND_CMD:-bash $PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  from="$(spl_role_seat 1)"  # lease.conf first, then the role vendor
  "${send[@]}" --from "$from" --to orchestrator --kind note --task "nowindow-$NWA_BOX" --body "$1" </dev/null >/dev/null || rc=$?
  (( rc < 10 )) || { echo "WARN not sent (rc $rc), the next run tries again: $1"; return 1; }
  echo "SENT $1"
}

# The run of the timer: DRY (1 = say WOULD, send and record nothing), GAP (s).
nwa_alert() {  # DRY GAP
  local dry="$1" gap="$2" cnf on now again rc=0 key by facts id NWA_BOX
  local state="${SPOOL_ROOT:-/var/spool-hub}/.nowindow/alerts.tsv"
  cnf="${NOWIN_CNF:-$PROJ_PATH/../csi-spl-cnf/csi-spl/all.env.yaml}"
  on="$(yq -r '.env.box.nowindow_alert.enabled // false' "$cnf")" || { echo "FATAL the switch could not be read from $cnf"; return 1; }
  [[ "$on" == true ]] || { echo "SKIP the alert is off (cnf env.box.nowindow_alert.enabled: $on)"; return 0; }
  # shellcheck source=/dev/null
  declare -F spl_box_name >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-desk-box.func.sh" || return 1
  NWA_BOX="$(spl_box_name)"
  now="$(nwa_look)" || { echo "SKIP tmux or the process table could not be read: nothing decided"; return 2; }
  if [[ -n "$now" ]]; then
    sleep "$gap"  # a restart, a probe of a second: gone by then
    again="$(nwa_look)" || { echo "SKIP tmux or the process table could not be read at the second look: nothing decided"; return 2; }
    now="$(grep -xF -- "$now" <<<"$again" || true)"
  fi
  [[ "$dry" == 1 ]] || { mkdir -p "${state%/*}" && touch "$state"; } || { echo "FATAL $state cannot be written"; return 1; }
  while IFS=$'\t' read -r key facts; do
    [[ -n "$key" ]] || continue
    if grep -q "^$key"$'\t' "$state" 2>/dev/null; then echo "OPEN $facts: told already"; continue; fi
    if [[ "$dry" == 1 ]]; then echo "WOULD alert: $facts"; continue; fi
    id="${facts#*, agent id }"; id="${id%%,*}" by=alert
    if [[ -e "${WD_STATE_DIR:-${LEASE_DIR:-${state%/*/*}/dispatch}/wd}/$id.ep.S10.report" ]]; then
      by=watchdog; echo "TOLD by the watchdog (S10): $facts"
    else
      nwa_send "OUTSIDE TMUX on $NWA_BOX: $facts. No agent runs where the admins cannot see it (SPL-8335). Nothing was stopped. If the id has a window of its own, that agent started this process: ask it. To end it: tmux-close-window.sh --agent <id> --retire, or with no id do_spl_idless_process_close." || { rc=1; continue; }
    fi
    printf '%s\t%s\t%s\n' "$key" "$by" "$facts" >>"$state"
  done <<<"$now"
  [[ "$dry" == 1 || ! -s "$state" ]] || nwa_close_gone "$state" "$now" || rc=1
  [[ -n "$now" ]] || echo "OK every agent program on this box runs in a tmux window"
  return "$rc"
}

# Each row of STATE that is not in NOW: one note, then the row goes.
nwa_close_gone() {  # STATE NOW
  local rows key by facts rc=0
  rows="$(cat "$1")"
  while IFS=$'\t' read -r key by facts; do
    ! grep -q "^$key"$'\t' <<<"$2" || continue
    [[ "$by" == watchdog ]] || nwa_send "CLOSED on $NWA_BOX: $facts. It has ended or runs in a window now." || { rc=1; continue; }
    grep -v "^$key"$'\t' "$1" >"$1.tmp" || true  # rc 1: it was the last row
    mv -f "$1.tmp" "$1" || rc=1
  done <<<"$rows"
  return "$rc"
}
