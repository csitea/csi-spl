#!/bin/bash
#------------------------------------------------------------------------------
# @description Publish this box's BOX-0 row (cordon=) at once, so every other
# @description box's placer reads a cordon set or lifted here now, not at the
# @description next box-stats tick. It is spl_box_cordon_publish (SPL-8586),
# @description the same call do_spl_box_cordon makes after an on or off, as an
# @description action: the CPU guard (cpu-guard-cron.sh) runs it when it sets
# @description its own cordon (SHED) and when it lifts it (UNDO) (SPL-8684).
# @description Best effort, always exit 0, one line that says published or not
# @description and why; no fleet here (LANE_FLEET / lease.conf) -> no line.
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_box_cordon_publish
#------------------------------------------------------------------------------

do_spl_box_cordon_publish() {
  declare -F spl_box_cordon_publish >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh" || return 0
  spl_box_cordon_publish
}
