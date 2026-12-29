#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_blocked_tick - a BLOCKED report open for 4 hours gets one
# @description note to the agent it waits for (SPL-9994, spec 157 section 4.20).
# @description It reads this box's orchestrator seat (inbox and archive) for
# @description `BLOCKED BY <X> IN <..>, BECAUSE <..>` lines and messages of kind
# @description blocker, and sends each report one note, ever: to the live agent
# @description X names, else the live lane that holds the issue X names, else the
# @description dispatch holder (also when X is a human or the reporter has ended).
# @description The judge: src/bash/scripts/blocked-tick.py. No model, no post.
# @description Off (cnf env.box.blocked_tick_enabled false): a live run sends
# @description nothing and says so. A lane map or state that cannot be read, or a
# @description refused send: one FATAL or WARN line, rc 1, the next run tries again.
# @param BLOCKED_TICK_HOURS (optional) - how old a report must be, 1..72, default 4
# @param BLOCKED_TICK_STATE (optional) - the state file, default $XDG_STATE_HOME/csi-spl/blocked-tick.json
# @param BLOCKED_TICK_CNF (optional, tests) - the cnf read, default the checkout's all.env.yaml
# @param BLOCKED_TICK_NOW (optional, tests) - the moment judged, epoch seconds
# @param BLOCKED_TICK_SEND (optional, tests) - the spool-send.sh to use
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) lists every open report, switch on or off; 0 sends
# @example ./run -a do_spl_blocked_tick
# @example DRY_RUN=0 ./run -a do_spl_blocked_tick
#------------------------------------------------------------------------------

declare -F spl_reflection_lanes_read >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-reflection-gather.func.sh"
declare -F spl_owner_digest_box >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-owner-digest-post.func.sh"

do_spl_blocked_tick() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 h="${BLOCKED_TICK_HOURS:-4}" on holder seat box rows oa fd
  local state="${BLOCKED_TICK_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/blocked-tick.json}"
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "$h" =~ ^[1-9][0-9]?$ ]] && ((h <= 72)) || { do_log "FATAL blocked-tick: BLOCKED_TICK_HOURS must be 1..72, got: '$h'"; return 1; }
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  on="$(yq '.env.box.blocked_tick_enabled' "${BLOCKED_TICK_CNF:-$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml}" 2>/dev/null)"
  [[ "$on" == true || "$on" == false ]] || { do_log "FATAL blocked-tick: cnf env.box.blocked_tick_enabled must be true or false, got: '$on'"; return 1; }
  if [[ $dry == 0 && $on == false ]]; then echo "OK blocked-tick: off in the cnf (env.box.blocked_tick_enabled): nothing sent"; return 0; fi
  read -r holder _ <"$root/dispatch/lease" 2>/dev/null || holder=""
  seat="$(spl_owner_digest_lease_conf "$root" LEASE_ORCH c-001)"; box="$(spl_owner_digest_box "$root")"
  [[ -n "$holder" && -n "$box" && -r "$root/$seat/inbox" ]] ||
    { do_log "FATAL blocked-tick: no dispatch holder ('$holder'), box tag ('$box') or readable inbox of $seat: nothing sent"; return 1; }
  mkdir -p "$(dirname "$state")" && exec {fd}>>"$state.lock" || { do_log "FATAL blocked-tick: cannot write next to $state"; return 1; }
  flock -n "$fd" || { exec {fd}>&-; echo "OK blocked-tick: another run holds $state.lock: nothing sent"; return 0; }
  export ENV="${ENV:-$(spl_owner_digest_lease_conf "$root" LEASE_ENV prd)}" TENANT_ID="${TENANT_ID:-$(spl_owner_digest_lease_conf "$root" LEASE_TENANT "")}"
  if rows="$(spl_reflection_lanes_read | python3 "$PROJ_PATH/src/bash/scripts/blocked-tick.py" \
    "$root/$seat" "$state" "$box" "$holder" "${BLOCKED_TICK_NOW:-$(date +%s)}" "$h" 72)"; then
    spl_blocked_tick_send "$root" "$seat" "$state" "$dry" "$rows"
  else do_log "FATAL blocked-tick: the messages, the state or the lane map were not read: nothing sent"; false; fi
  local rc=$?; exec {fd}>&-; return $rc
}

# spl_blocked_tick_send <root> <seat> <state> <dry> <rows>: each due note, its key
# kept right after it was delivered (spool-send: 0, 5, 6 and 7 are delivered).
spl_blocked_tick_send() {
  local row key to n=0 rc=0 src now="${BLOCKED_TICK_NOW:-$(date +%s)}"
  local send="${BLOCKED_TICK_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    key="$(jq -r .key <<<"$row")"; to="$(jq -r .to <<<"$row")"
    if [[ "$4" == 1 ]]; then jq -r '"- \(.h) h, to \(.to), \(if .send then "due" else "not due or told" end): \(.body | split("\n")[0])"' <<<"$row"; continue; fi
    [[ "$(jq -r .send <<<"$row")" == true ]] || continue
    SPOOL_ROOT="$1" bash "$send" --from "$2" --to "$to" --kind note --task blocked-tick --body "$(jq -r .body <<<"$row")" </dev/null >/dev/null 2>&1; src=$?
    case $src in 0 | 5 | 6 | 7) ;; *) do_log "WARN blocked-tick: the note to $to was not sent (rc $src); the next run tries again: $key"; rc=1; continue ;; esac
    { [[ ! -s "$3" ]] && echo '{}' || cat "$3"; } | jq --arg k "$key" --argjson t "$now" 'with_entries(select(.value > $t - 2592000)) | .[$k] = $t' >"$3.new" &&
      mv "$3.new" "$3" || { do_log "FATAL blocked-tick: $3 was not written after the note to $to: stopped"; return 1; }
    n=$((n + 1))
  done <<<"$5"
  echo "OK blocked-tick DRY_RUN=$4: $(grep -c . <<<"$5") open report(s), $n note(s) sent"
  return $rc
}
