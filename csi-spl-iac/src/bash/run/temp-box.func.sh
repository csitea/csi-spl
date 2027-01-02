#!/bin/bash
#------------------------------------------------------------------------------
# @description The temporary work box (step 063-gcp-vm-temp-box, SPL-10415):
# @description every step there and back, for that box only, never for sat (060).
# @description TEMP_BOX_CMD:
# @description   plan       terraform plan (changes nothing); the default
# @description   keygen     mint its ssh key pair on this box (local; kept if there)
# @description   provision  apply; refused when the plan replaces or destroys a cloud resource
# @description   playbook   run the box setup again (idempotent)
# @description   check      no agent, timer or desk on the box: exit 3 names what is there
# @description   extend     move the stop to cnf end_time in place: stop, set, start
# @description   remove     destroy the machine, its disks, address and network, then
# @description              read back that nothing billed is left
# @description provision, extend and remove are a human's: they print what they
# @description would do unless DRY_RUN=0 AND TEMP_BOX_GO=<msg id of the go>.
# @description Terraform runs through make / the tf-runner only; the billing
# @description account id is read from the project's billing link and never printed.
# @param TEMP_BOX_CMD (optional) - one of the above, default plan
# @param DRY_RUN (optional) - 1 (default) prints only; 0 with TEMP_BOX_GO acts
# @param TEMP_BOX_GO (optional) - the go's message id (8+ hex); needed with DRY_RUN=0
# @param TF_RUNNER (optional) - default con-<org>-<org>-<app>-tf-runner
# @example TEMP_BOX_CMD=plan ./run -a do_temp_box
# @example TEMP_BOX_CMD=remove DRY_RUN=0 TEMP_BOX_GO=<msg id> ./run -a do_temp_box
#------------------------------------------------------------------------------
do_temp_box() {
  local cmd="${TEMP_BOX_CMD:-plan}" dry="${DRY_RUN:-1}" step=063-gcp-vm-temp-box vm zone proj end
  case "$cmd" in plan|keygen|provision|playbook|check|extend|remove) ;;
    *) do_log "FATAL TEMP_BOX_CMD '$cmd' is not plan, keygen, provision, playbook, check, extend or remove"; return 1 ;;
  esac
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  vm=$(do_satellite_cnf vm_name "$step") && zone=$(do_satellite_cnf gcp_zone "$step") \
    && proj=$(do_satellite_cnf gcp_project "$step") && end=$(do_satellite_cnf end_time "$step") || return 1
  [[ "$vm" != "$(do_satellite_cnf vm_name)" ]] || { do_log "FATAL steps.$step.vm_name is the satellite's"; return 1; }
  if [[ "$cmd" == provision || "$cmd" == extend || "$cmd" == remove ]] && [[ "$dry" == 0 ]]; then
    [[ "${TEMP_BOX_GO:-}" =~ ^[0-9a-f]{8}[0-9a-f-]*$ ]] \
      || { do_log "FATAL REFUSED: $cmd needs a human's go: TEMP_BOX_GO=<its message id, 8+ hex>"; return 1; }
    do_log "INFO $cmd of $vm on the go $TEMP_BOX_GO"
  fi
  "_temp_box_$cmd"
}

_temp_box_pin() {
  unset ACCOUNT GCP_ACCOUNT
  export PROJ_ID="$proj"
  do_gcp_pin_account
}

# _temp_box_make <target>: the make target for this step, output to stdout
# without colours and with the billing account id masked.
_temp_box_make() {
  local bill="${GCP_BILLING_ACCOUNT_ID:-}" rc line
  if [[ -z "$bill" ]]; then
    bill=$(gcloud billing projects describe "$proj" --account="$GCP_ACCOUNT" --format='value(billingAccountName)' 2>/dev/null)
    bill="${bill#billingAccounts/}"
  fi
  [[ "$bill" =~ ^[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}$ ]] \
    || { do_log "FATAL no billing account: set GCP_BILLING_ACCOUNT_ID, or let $GCP_ACCOUNT read the billing link of $proj. Nothing ran"; return 1; }
  GCP_BILLING_ACCOUNT_ID="$bill" make --no-print-directory -C "$APP_PATH/csi-spl-orc" "$1" ENV=prd STEP="$step" 2>&1 \
    | while IFS= read -r line; do printf '%s\n' "${line//"$bill"/XXXXXX-XXXXXX-XXXXXX}"; done | sed -u 's/\x1b\[[0-9;]*m//g'
  rc=${PIPESTATUS[0]}
  return "$rc"
}

# _temp_box_plan_file <target> <file>: run a plan target, keep and print it;
# refused when it failed, printed no verdict, or names the satellite.
_temp_box_plan_file() {
  _temp_box_make "$1" | tee "$2"
  [[ "${PIPESTATUS[0]}" == 0 ]] || { do_log "FATAL $1 of $step failed"; return 1; }
  grep -qE '^(Plan: [0-9]+ to add|No changes\.)' "$2" || { do_log "FATAL $1 printed no plan line"; return 1; }
  ! grep -qF "$(do_satellite_cnf vm_name)" "$2" || { do_log "FATAL REFUSED: the plan of $step names the satellite (060)"; return 1; }
}

_temp_box_plan() {
  local f rc=0
  _temp_box_pin && f=$(mktemp) || return 1
  _temp_box_plan_file do-tf-plan "$f" || rc=1
  rm -f "$f"
  return "$rc"
}

_temp_box_provision() {
  local f rc=0
  _temp_box_pin && f=$(mktemp) || return 1
  if ! _temp_box_plan_file do-tf-plan "$f"; then rc=1
  elif grep -E '^ *# google_.*(must be replaced|will be destroyed)' "$f"; then
    do_log "FATAL REFUSED: this apply would replace or destroy the lines above. A moved end date: TEMP_BOX_CMD=extend first"; rc=1
  fi
  rm -f "$f"
  ((rc == 0)) || return 1
  [[ "$dry" == 0 ]] || { do_log "INFO DRY_RUN would apply the plan above, then run the playbook"; return 0; }
  _temp_box_make do-provision
}

_temp_box_extend() {
  local g=(--zone="$zone" --project="$proj")
  (($(date -d "$end" +%s) > $(date +%s))) || { do_log "FATAL cnf end_time $end has passed: set a later one first"; return 1; }
  [[ "$dry" == 0 ]] || { do_log "INFO DRY_RUN would stop $vm (running agents end), set its stop to $end, start it"; return 0; }
  _temp_box_pin || return 1
  gcloud compute instances stop "$vm" "${g[@]}" --account="$GCP_ACCOUNT" --quiet \
    && gcloud compute instances set-scheduling "$vm" "${g[@]}" --account="$GCP_ACCOUNT" \
      --termination-time="$end" --instance-termination-action=STOP \
    && gcloud compute instances start "$vm" "${g[@]}" --account="$GCP_ACCOUNT" \
    || { do_log "FATAL extend stopped half way: read $vm's state, then run it again"; return 1; }
  do_log "OK $vm runs until $end"
}

# _temp_box_left: what of this box still bills; a list that fails is no proof
_temp_box_left() {
  local kind out left=0
  for kind in instances disks addresses routers snapshots images; do
    out=$(gcloud compute "$kind" list --project="$proj" --account="$GCP_ACCOUNT" --filter="name~^$vm OR labels.box=$(do_satellite_cnf box_label "$step")" --format='value(name)') \
      || { do_log "FATAL cannot list $kind of $proj: not proven that nothing is left"; return 1; }
    [[ -z "$out" ]] || { do_log "FAIL still there, $kind: ${out//$'\n'/ }"; left=1; }
  done
  ((left == 0)) && do_log "OK nothing billed is left of $vm: no machine, disk, address, router, snapshot or image"
}

_temp_box_remove() {
  local f rc=0 none=0
  _temp_box_pin && f=$(mktemp) || return 1
  _temp_box_plan_file do-tf-plan-destroy "$f" || rc=1
  grep -q '^No changes\.' "$f" && none=1
  rm -f "$f"
  ((rc == 0)) || return 1
  [[ "$dry" == 0 ]] || { do_log "INFO DRY_RUN would destroy exactly the plan above (all of step $step)"; return 0; }
  ((none)) || _temp_box_make do-deprovision || { do_log "FATAL the destroy failed; what is left:"; _temp_box_left; return 1; }
  _temp_box_left
}
