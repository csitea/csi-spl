#!/bin/bash
#------------------------------------------------------------------------------
# @description Whether systemd-logind can be reloaded (SIGHUP) on this box:
# @description `systemctl show systemd-logind -p CanReload` = yes. systemd < 254
# @description (e.g. Debian 12) answers no, and `systemctl reload systemd-logind`
# @description then fails. A caller that cannot reload never restarts logind
# @description instead (a restart can end the graphical session): it says so
# @description and goes on, and logind reads its drop-in on its next start.
# @description One check for do_box_sleep_policy (orc, SPL-7953) and
# @description do_box_no_sleep (utl, SPL-7849), which sources this file.
# @return 0 CanReload=yes; 1 no, or not readable
# @example spl_logind_can_reload || echo "NOTE logind cannot reload"
#------------------------------------------------------------------------------
spl_logind_can_reload() {
  [[ "$(systemctl show systemd-logind -p CanReload --value 2>/dev/null)" == yes ]]
}
