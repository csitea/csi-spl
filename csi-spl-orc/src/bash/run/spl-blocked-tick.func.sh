#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_blocked_tick - list the open BLOCKED reports, their age and
# @description who should clear each (SPL-9994, spec 157 section 4.20, part 1).
# @description It reads this box's orchestrator seat (inbox and archive) for
# @description `BLOCKED BY <X> IN <..>, BECAUSE <..>` lines and messages of kind
# @description blocker. For whom: the live agent X names, else the live lane that
# @description holds the issue X names, else the dispatch holder (also when X is a
# @description human or the reporter has ended). It sends and writes nothing. The
# @description judge: src/bash/scripts/blocked-tick.py. A source that cannot be
# @description read: one FATAL line, rc 1, no list.
# @param BLOCKED_TICK_HOURS (optional) - mark reports this old, 1..72, default 4
# @param BLOCKED_TICK_NOW (optional, tests) - the moment judged, epoch seconds
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_blocked_tick
# @example BLOCKED_TICK_HOURS=1 ./run -a do_spl_blocked_tick
#------------------------------------------------------------------------------

declare -F spl_reflection_lanes_read >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-reflection-gather.func.sh"
declare -F spl_owner_digest_box >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-owner-digest-post.func.sh"

do_spl_blocked_tick() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" h="${BLOCKED_TICK_HOURS:-4}" holder seat box rows
  [[ "$h" =~ ^[1-9][0-9]?$ ]] && ((h <= 72)) || { do_log "FATAL blocked-tick: BLOCKED_TICK_HOURS must be 1..72, got: '$h'"; return 1; }
  read -r holder _ <"$root/dispatch/lease" 2>/dev/null || holder=""
  seat="$(spl_owner_digest_lease_conf "$root" LEASE_ORCH c-001)"; box="$(spl_owner_digest_box "$root")"
  [[ -n "$holder" && -n "$box" && -r "$root/$seat/inbox" ]] ||
    { do_log "FATAL blocked-tick: no dispatch holder ('$holder'), box tag ('$box') or readable inbox of $seat: no list"; return 1; }
  export ENV="${ENV:-$(spl_owner_digest_lease_conf "$root" LEASE_ENV prd)}" TENANT_ID="${TENANT_ID:-$(spl_owner_digest_lease_conf "$root" LEASE_TENANT "")}"
  rows="$(spl_reflection_lanes_read | python3 "$PROJ_PATH/src/bash/scripts/blocked-tick.py" \
    "$root/$seat" "$box" "$holder" "${BLOCKED_TICK_NOW:-$(date +%s)}" "$h" 72)" ||
    { do_log "FATAL blocked-tick: the messages or the lane map were not read: no list"; return 1; }
  [[ -z "$rows" ]] || printf '%s\n' "$rows"
  echo "OK blocked-tick: $(grep -c . <<<"$rows") open report(s), $(grep -c '^- OVER ' <<<"$rows") over $h h; nothing sent"
}
