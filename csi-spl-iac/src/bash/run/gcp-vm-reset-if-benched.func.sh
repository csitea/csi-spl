#!/bin/bash
#------------------------------------------------------------------------------
# @description SPL-8043 (t1 382888cb, owner poll answer ca44ba1d item 3):
# @description reset a GCP VM box that stays benched. On 2026-12-14 23:53Z sat
# @description froze (journald wedged), was benched at 23:55Z and stayed down
# @description 10 h until a hand reset (gcloud compute instances reset) brought
# @description it back in 1 min. Per benched box (spl_box_benched, the one
# @description bench detection, csi-spl-orc/lib/bash/funcs/spl-box-bench.func.sh)
# @description it resets the VM only when ALL hold:
# @description   1. the box is a GCP VM: a key of cnf env.box.vm_reset.boxes
# @description      (prd.env.yaml); every other box (a PC) is never touched
# @description   2. benched for bench_min minutes or more (cnf, default 20)
# @description   3. no reset of it from this machine in cooldown_min (default
# @description      60): the stamp <state dir>/<box>.reset
# @description   4. its ssh probe fails (ssh <ssh_dest> true, BatchMode, with
# @description      ssh_timeout_s): a box that answers is busy, not frozen
# @description No reset without its stamp (SPL-8108): the stamp is first written
# @description to <box>.reset.next, before gcloud is asked. A write that fails
# @description (full disk, wrong owner) is one FATAL line, rc 1 and no reset.
# @description A reset that worked renames it to <box>.reset; a refused one
# @description removes it, so <box>.reset still means "a reset was done" and an
# @description earlier stamp is kept. A .next left behind (the run was killed, or
# @description the rename failed) counts for the cooldown: the reset may be done.
# @description The reset runs as the VM project's SA (do_gcp_pin_account with
# @description PROJ_ID = the box's step gcp_project, its key in a throwaway
# @description CLOUDSDK_CONFIG), never the owner account, never
# @description ~/.config/gcloud. Each reset (or failed reset) is one log line
# @description and one alert: VM_RESET_ALERT_CMD gets the text on stdin. A
# @description reset refused for a missing permission names the role
# @description (roles/compute.instanceAdmin.v1, compute.instances.reset); the
# @description IAM change itself is the owner's.
# @description Dry run unless DRY_RUN=0, and while cnf env.box.vm_reset.enabled
# @description is not true a DRY_RUN=0 run is a dry run too (the switch).
# @param DRY_RUN (optional) - 1 (default) prints the reset, 0 resets
# @param VM_RESET_BOX (optional) - judge only this box, default every benched box
# @param VM_RESET_LEASE_DIR (optional) - the lease dir the bench tick writes,
# @param   default ${SPOOL_ROOT:-/var/spool-hub}/dispatch
# @param VM_RESET_STATE_DIR (optional) - the stamps, default
# @param   ${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/vm-reset
# @param VM_RESET_ALERT_CMD (optional) - a command line that gets each alert on stdin
# @param VM_RESET_NOW (optional, tests) - the epoch taken as now
# @param SATELLITE_CNF_FILE (optional) - the cnf yaml, default this tree's prd.env.yaml
# @example ./run -a do_gcp_vm_reset_if_benched
# @example DRY_RUN=0 VM_RESET_BOX=sat ./run -a do_gcp_vm_reset_if_benched
#------------------------------------------------------------------------------
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-box-bench.func.sh
declare -F spl_box_benched >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-box-bench.func.sh"
do_gcp_vm_reset_if_benched() {
  local dry="${DRY_RUN:-1}" only="${VM_RESET_BOX:-}" cnf now box since benched
  local dir="${VM_RESET_LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}"
  local state="${VM_RESET_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/vm-reset}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  [[ -z "$only" || "$only" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { do_log "FATAL VM_RESET_BOX must be a box id, got: '$only'"; return 2; }
  do_require_bin yq jq ssh timeout || return 1
  now="${VM_RESET_NOW:-$(date -u +%s)}"
  cnf="$(_satellite_cnf_file)"
  [[ -f "$cnf" ]] || { do_log "FATAL no cnf at $cnf"; return 1; }
  _vm_reset_cnf "$cnf" || return 1
  if [[ "$dry" == 0 && "$VR_ENABLED" != true ]]; then
    do_log "INFO env.box.vm_reset.enabled is not true in $cnf: dry run only"
    dry=1
  fi
  [[ -d "$dir" ]] || { do_log "OK no lease dir $dir: no bench state, nothing to judge"; return 0; }
  local rc=0 n=0
  while read -r box since benched; do
    [[ -n "$box" && -n "$since" ]] || continue
    [[ -z "$only" || "$box" == "$only" ]] || continue
    n=$(( n + 1 ))
    _vm_reset_judge "$cnf" "$box" "$benched" "$now" "$state" "$dry" || rc=1
  done < <(spl_box_benched "$dir" "$now")
  ((n > 0)) || do_log "OK no benched box${only:+ named $only}: nothing to reset"
  return "$rc"
}

# _vm_reset_cnf FILE: set VR_ENABLED VR_BENCH_S VR_COOLDOWN_S VR_SSH_S from
# env.box.vm_reset, refusing a value that is not a positive integer.
_vm_reset_cnf() {
  local f="$1" k v
  VR_ENABLED="$(yq -r '.env.box.vm_reset.enabled // false' "$f" 2>/dev/null)"
  for k in bench_min:20 cooldown_min:60 ssh_timeout_s:20; do
    v="$(yq -r ".env.box.vm_reset.${k%%:*} // ${k#*:}" "$f" 2>/dev/null)"
    [[ "$v" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL env.box.vm_reset.${k%%:*} must be a positive integer, got: '$v'"; return 1; }
    case "$k" in
      bench_min*) VR_BENCH_S=$(( v * 60 )) ;;
      cooldown_min*) VR_COOLDOWN_S=$(( v * 60 )) ;;
      *) VR_SSH_S="$v" ;;
    esac
  done
}

# _vm_reset_judge CNF BOX BENCHED_S NOW STATE DRY: the four conditions, then the reset.
_vm_reset_judge() {
  local cnf="$1" box="$2" benched="$3" now="$4" state="$5" dry="$6" step dest last=0 f at stamp=""
  step="$(yq -r ".env.box.vm_reset.boxes.\"$box\".step // \"\"" "$cnf" 2>/dev/null)"
  if [[ -z "$step" ]]; then
    do_log "SKIP $box benched ${benched}s: not a GCP VM (no env.box.vm_reset.boxes.$box)"
    return 0
  fi
  if (( benched < VR_BENCH_S )); then
    do_log "SKIP $box benched ${benched}s < bench_min $(( VR_BENCH_S / 60 )) min"
    return 0
  fi
  for f in "$state/$box.reset" "$state/$box.reset.next"; do
    at=0
    [[ -f "$f" && -s "$f" ]] && read -r at _ <"$f"
    [[ "$at" =~ ^[0-9]+$ ]] && (( at > last )) && { last="$at"; stamp="$f"; }
  done
  if (( now - last < VR_COOLDOWN_S )); then
    do_log "SKIP $box reset $(( now - last ))s ago (stamp $stamp) < cooldown_min $(( VR_COOLDOWN_S / 60 )) min"
    return 0
  fi
  dest="$(yq -r ".env.box.vm_reset.boxes.\"$box\".ssh_dest // \"\"" "$cnf" 2>/dev/null)"
  [[ "$dest" =~ ^[A-Za-z0-9@._-]+$ ]] || { do_log "FATAL env.box.vm_reset.boxes.$box.ssh_dest must be an ssh destination, got: '$dest'"; return 1; }
  if timeout "$(( VR_SSH_S + 5 ))" ssh -o BatchMode=yes -o ConnectTimeout="$VR_SSH_S" "$dest" true </dev/null >/dev/null 2>&1; then
    do_log "SKIP $box benched ${benched}s but answers ssh $dest: busy, not frozen"
    return 0
  fi
  do_log "INFO $box benched ${benched}s (>= $(( VR_BENCH_S / 60 )) min), ssh $dest failed, no reset in $(( VR_COOLDOWN_S / 60 )) min: reset"
  _vm_reset_run "$cnf" "$box" "$step" "$benched" "$now" "$state" "$dry"
}

# _vm_reset_run CNF BOX STEP BENCHED_S NOW STATE DRY: gcloud compute instances
# reset as the VM project's SA; the stamp, the log line and the alert.
_vm_reset_run() {
  local cnf="$1" box="$2" step="$3" benched="$4" now="$5" state="$6" dry="$7" vm zone proj out rc k v next bad=0
  for k in vm_name gcp_zone gcp_project; do
    v="$(yq -r ".env.steps.\"$step\".$k // \"\"" "$cnf" 2>/dev/null)"
    [[ "$v" =~ ^[a-z][a-z0-9-]*$ ]] || { do_log "FATAL steps.$step.$k must be a GCP name, got: '$v'"; return 1; }
    case "$k" in vm_name) vm="$v" ;; gcp_zone) zone="$v" ;; *) proj="$v" ;; esac
  done
  if [[ "$dry" == 1 ]]; then
    do_log "OK DRY_RUN would run: gcloud compute instances reset $vm --zone=$zone --project=$proj --account=<the $proj SA> --quiet"
    return 0
  fi
  mkdir -p "$state" || { do_log "FATAL cannot create $state"; return 1; }
  next="$state/$box.reset.next"
  if ! { printf '%s %s\n' "$now" "$(date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ)" >"$next"; } 2>/dev/null; then
    rm -f "$next" 2>/dev/null
    do_log "FATAL cannot write the stamp $next: $box is not reset"
    return 1
  fi
  out="$( unset ACCOUNT GCP_ACCOUNT; export PROJ_ID="$proj"
    do_gcp_pin_account >/dev/null 2>&1 || exit 3
    gcloud compute instances reset "$vm" --zone="$zone" --project="$proj" --account="$GCP_ACCOUNT" --quiet 2>&1 )"
  rc=$?
  if (( rc == 0 )); then
    mv -fT "$next" "$state/$box.reset" 2>/dev/null \
      || { do_log "FATAL $box was reset but $next cannot be renamed to $state/$box.reset"; bad=1; }
    _vm_reset_alert "Box $box: GCP VM $proj/$zone/$vm reset after $(( benched / 60 )) min benched and a failed ssh probe (SPL-8043; next reset no sooner than $(( VR_COOLDOWN_S / 60 )) min)"
    return "$bad"
  fi
  rm -f "$next"
  if (( rc == 3 )); then
    _vm_reset_alert "Box $box: GCP VM $proj/$zone/$vm NOT reset: no service account key for $proj on this machine (do_gcp_pin_account)"
  elif grep -qiE 'compute\.instances\.reset|permission|forbidden|403' <<<"$out"; then
    _vm_reset_alert "Box $box: GCP VM $proj/$zone/$vm NOT reset: the $proj SA lacks compute.instances.reset; it needs roles/compute.instanceAdmin.v1 on $proj (an IAM change: the owner's go)"
  else
    _vm_reset_alert "Box $box: GCP VM $proj/$zone/$vm NOT reset: gcloud failed: $(tail -1 <<<"$out")"
  fi
  return 1
}

# _vm_reset_alert TEXT: one log line, and VM_RESET_ALERT_CMD gets TEXT on stdin.
_vm_reset_alert() {
  do_log "ALERT $1"
  [[ -n "${VM_RESET_ALERT_CMD:-}" ]] || return 0
  # shellcheck disable=SC2086 # a command line, split on purpose
  $VM_RESET_ALERT_CMD <<<"$1" >/dev/null 2>&1 || do_log "WARN the alert command failed: $VM_RESET_ALERT_CMD"
}
