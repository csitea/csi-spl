#!/usr/bin/env bash
# gcp-vm-reset-cron.sh - csi-spl-iac do_gcp_vm_reset_if_benched DRY_RUN=0
# every 5 min (SPL-8043, owner t1 382888cb poll answer ca44ba1d item 3): a GCP
# VM box benched >= bench_min whose ssh probe fails is reset, at most once per
# cooldown_min, as the VM project's SA; each reset is one #alerts note
# (do_spl_alerts_note). Installed by do_install_box_crons as the row
# gcp-vm-reset of cnf/box-crons/box-crons.manifest
# (`# csi-spl:box-cron:gcp-vm-reset`), role home (the box that holds the VM
# project's key). A cron job reads no profile: the PATH is set here.
#
# The switch is cnf env.box.vm_reset.enabled (prd.env.yaml), default false:
# off = one SKIP line, exit 0. VM_RESET_CNF and VM_RESET_CRON_RUN stand in for
# the cnf and the iac ./run in the test (gcp-vm-reset-cron.tst.sh).
#
# Exit: 0 ran (or SKIP, or another run held the lock), 1 the action failed,
# 2 a refusal (no cnf, no ./run, a worktree).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
OA="$(basename "$ORC")"; OA="${OA%-orc}"
IAC="$ORC/../$OA-iac"
CNF="${VM_RESET_CNF:-$ORC/../$OA-cnf/$OA/prd.env.yaml}"
case "$ORC" in
  *-wt/*) [ "${VM_RESET_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[[ -r "$CNF" ]] || { say "FATAL no cnf at $CNF"; exit 2; }
on="$(yq -r '.env.box.vm_reset.enabled // false' "$CNF")"
[[ "$on" == true ]] || { say "SKIP gcp-vm-reset is off (cnf env.box.vm_reset.enabled: $on)"; exit 0; }
run="${VM_RESET_CRON_RUN:-$IAC/run}"
[[ -x "${run%% *}" ]] || { say "FATAL $run not found or not executable"; exit 2; }

lock="${VM_RESET_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/gcp-vm-reset.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another gcp-vm-reset run holds $lock"; exit 0; }
say "START gcp-vm-reset"
# shellcheck disable=SC2086 # a command line, split on purpose
( cd "$IAC" || exit 2
  DRY_RUN=0 VM_RESET_ALERT_CMD="${VM_RESET_ALERT_CMD:-env DRY_RUN=0 DESK_ALERT_KIND=box-reset $ORC/run -a do_spl_alerts_note}" \
    timeout "${VM_RESET_CRON_TIMEOUT_S:-600}" $run -a do_gcp_vm_reset_if_benched ); rc=$?
say "STOP gcp-vm-reset rc=$rc"
[ "$rc" = 0 ] || exit 1
