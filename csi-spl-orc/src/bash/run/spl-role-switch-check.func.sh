#!/bin/bash
#------------------------------------------------------------------------------
# @description Would the switch of a role seat to another vendor work here, now
# @description (SPL-10486)? Plans role-seat-switch.sh (nothing moves) for seats
# @description 001..003 (Claude to grok, any other back to Claude) as the user of the
# @description fleet lease loop, which starts the real switch. Run every 5 min by
# @description fleet-stopped-alarm-cron.sh, which alerts. Exit 1 = one would fail.
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_role_switch_check
#------------------------------------------------------------------------------
do_spl_role_switch_check() {
  local r="${SPOOL_ROOT:-/var/spool-hub}" u n l old new out bad=0
  local sw="$PROJ_PATH/src/bash/features/spawn-agents/scripts/role-seat-switch.sh"
  local -a as=()
  [[ -e "$r/dispatch/fleet.run" ]] || { do_log "INFO no fleet lease loop on this box: no role seat is switched here"; return 0; }
  u="$(stat -c %U "$r/dispatch/fleet.run")"
  if [[ "$u" != "$(id -un)" ]]; then
    read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
    as+=("$u" env HOME="$(getent passwd "$u" | cut -d: -f6)" SPOOL_ROOT="$r")
  fi
  for n in 001 002 003; do
    old=""
    for l in c g a m q; do
      [[ -d "$r/$l-$n" && ! -L "$r/$l-$n" ]] && { old="$l-$n"; break; }
    done
    [[ -n "$old" ]] || continue
    new="c-$n"; [[ "$old" != c-* ]] || new="g-$n"
    if out="$("${as[@]}" bash "$sw" --desk-envs "${ROTATE_SWITCH_DESK_ENVS-dev prd}" "$old" "$new" 2>&1 </dev/null)"; then
      do_log "OK the switch $old -> $new would work (as $u)"
    else
      do_log "FAIL the switch $old -> $new would fail (as $u): $(grep '^FAIL' <<<"$out" || tail -n 3 <<<"$out")"; bad=1
    fi
  done
  return "$bad"
}
