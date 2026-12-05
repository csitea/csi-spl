#!/usr/bin/env bash
# rel-box-os-cron.sh - reliability round row 13 (SPL-7330, spec 071) from the box
# crontab: manifest row rel-box-os, `# csi-spl:box-cron:rel-box-os`. The daily,
# read-only box OS check (do_box_os_drift + do_spl_box_seat_check); the row's
# action and how it runs: reliability-check-cron.sh.
exec /bin/bash "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/reliability-check-cron.sh" box-os
