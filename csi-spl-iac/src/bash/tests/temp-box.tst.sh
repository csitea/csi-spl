#!/usr/bin/env bash
# pre-push-tier: slow -- terraform init + test of one step (provider download)
# test-timeout: 480 -- one provider download, as workspace-vms-step.tst.sh
#------------------------------------------------------------------------------
# Purpose: SPL-10415, the temporary work box: step 063-gcp-vm-temp-box and
#          do_temp_box. Offline: a mocked provider and stubs, no GCP.
#   1. its own state; it reads no remote state and imports or moves nothing;
#      its own region beats the shared one, in its render only, and its zone
#      lies in that region. RED CONTROL: a zone of another region is caught
#   2. the plan (terraform test, mocked) makes the box: the cnf size, the stop
#      time, no public address, tcp/22 only, a blank data disk
#   3. that plan's text names no resource of 060 (each name in 060's render).
#      RED CONTROL: the same plan with 060's subnet range is caught
#   4. refused: sat's name, tag or label, an image that is no Debian release,
#      an end time that has passed
#   5. 060's playbook runs with roles 10 and 11 skipped, and its role list is
#      the one that decision was made on (a new role fails here: decide again)
#   6. do_temp_box: dry by default; apply, extend and remove need a go id; a
#      plan that names sat, replaces the machine or has no verdict is refused;
#      remove reads back and fails on a leftover or an unreadable list;
#      check exits 3 on an agent and trusts only an answer from this box
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
STEP=063-gcp-vm-temp-box SAT=060-gcp-vm-satellite
SD="$PROJ_ROOT/src/terraform/$STEP" CNF="$APP_ROOT/csi-spl-cnf/csi-spl"
fails=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ok() { local label=$1; shift; if "$@"; then pass "$label"; else fail "$label"; fi; }
no() { ! "$@"; }
done_() { ((fails == 0)) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }; echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1; }
[[ -f "$SD/03-vm.tf" ]] || { fail "$STEP is missing"; done_; }

# --- 1. state -------------------------------------------------------------------
ok "1. its own state prefix" grep -qx "prefix = \"terraform/$STEP\"" "$CNF/prd/tf/$STEP.backend-config.tfvars"
ok "1. no remote state, import or moved block" no grep -nE '^(import|moved|removed) |terraform_remote_state' "$SD"/*.tf
ok "1. dev renders the prd-only stub" grep -qx '# prd-only-step' "$CNF/dev/tf/$STEP.vars.tfvars"

# the place: the step's region key, its zone, and the shared region elsewhere
tfvar() { sed -nE "s/^$2 *= \"(.*)\"\$/\1/p" "$CNF/prd/tf/$1.vars.tfvars"; }
in_region() { [[ -n "$1" && "$2" =~ ^"$1"-[a-z]$ ]]; }
own=$(yq -r ".env.steps.\"$STEP\".gcp_region // \"\"" "$CNF/prd.env.yaml") shared=$(yq -r .env.gcp.gcp_region "$CNF/prd.env.yaml")
region=$(tfvar "$STEP" gcp_region) zone=$(tfvar "$STEP" gcp_zone)
ok "1. the step's own region ($own) is rendered, once, and is not the shared one" eval '[[ -n "$own" && "$own" != "$shared" && "$region" == "$own" ]]'
ok "1. 060 keeps the shared region" test "$(tfvar "$SAT" gcp_region)" = "$shared"
ok "1. the zone $zone lies in the region $region" in_region "$region" "$zone"
ok "1. RED CONTROL: the zone is not in the shared region" no in_region "$shared" "$zone"

# --- 2..4. the plan ---------------------------------------------------------------
TF="${TF_BIN:-}"
[[ -x "$TF" ]] || TF=$(ls "$HOME"/.local/share/csi-spl/bin/terraform-* 2>/dev/null | sort -V | tail -1)
[[ -x "$TF" ]] || TF=$(command -v terraform 2>/dev/null || true)
[[ -n "$TF" && -x "$TF" ]] || { [[ "${SPL_TF_ALLOW_SKIP:-0}" == 1 ]] && { echo "PARTIAL: no terraform"; exit $((fails > 0)); }; fail "no terraform"; done_; }
cp -r "$SD" "$T/step"; mkdir -p "$T/step/tests"; echo "ssh-ed25519 AAAA test" >"$T/k.pub"
refuse() { printf 'run "%s" {\n  command = plan\n  variables {\n    %s\n  }\n  expect_failures = [%s]\n}\n' "$1" "$2" "$3"; }
{
  cat <<'HCL'
mock_provider "google" {}
mock_provider "google" { alias = "billing" }
mock_provider "local" {}

run "the_box" {
  command = plan
  assert {
    condition     = google_compute_instance.temp.machine_type == var.machine_type && google_compute_disk.data.type == var.disk_type && google_compute_instance.temp.hostname == "sat2.csi-spl-all.internal"
    error_message = "not the cnf size or disk type, or the host name is not sat2"
  }
  assert {
    condition     = google_compute_instance.temp.scheduling[0].termination_time == var.end_time && google_compute_instance.temp.scheduling[0].instance_termination_action == "STOP"
    error_message = "the machine does not stop itself at end_time"
  }
  assert {
    condition     = length(google_compute_instance.temp.network_interface[0].access_config) == 0 && one(google_compute_firewall.ssh_iap.allow).ports == tolist(["22"])
    error_message = "a public address, or a port that is not 22"
  }
  assert {
    condition     = google_compute_disk.data.size == 200 && google_compute_disk.data.image == null && google_compute_disk.data.snapshot == null
    error_message = "the data disk is not a blank 200 GB one"
  }
}
HCL
  refuse sat_name 'vm_name = "csi-spl-all-satellite"' var.vm_name
  refuse sat_tag 'box_tag = "sat"' var.box_tag
  refuse sat_label 'box_label = "satellite"' var.box_label
  refuse copied_image 'boot_disk_image = "projects/csi-spl-all/global/images/sat-copy"' var.boot_disk_image
  refuse past_end 'end_time = "2026-01-01T00:00:00Z"' google_compute_instance.temp
} >"$T/step/tests/box.tftest.hcl"
mkdir -p "$T/cache"
for _ in 1 2 3; do TF_PLUGIN_CACHE_DIR="$T/cache" "$TF" -chdir="$T/step" init -backend=false -input=false -no-color >"$T/init.log" 2>&1 && break; done
# the committed end_time passes one day, so the plan gets one two days ahead
tf_plan() { # <log> [-var ...]
  local log=$1; shift
  "$TF" -chdir="$T/step" test -verbose -no-color -var-file="$CNF/prd/tf/$STEP.vars.tfvars" -var "ssh_public_key_file=$T/k.pub" \
    -var billing_account_id=AAAAAA-BBBBBB-CCCCCC -var "end_time=$(date -u -d '+2 days' +%FT%TZ)" -var "proj_path=$T" "$@" >"$log" 2>&1
}
if tf_plan "$T/plan.log"; then pass "2. + 4. the box plans as meant; sat's name, tag, label, a copied image and a past end are refused"
else fail "2. + 4. plan runs"; grep -E 'run "|Error|Failure|not ' "$T/plan.log" "$T/init.log" | sed -n 1,20p; fi
# 060's own names: every value of its render that identifies a resource
mapfile -t sat_names < <(sed -nE 's/^(vm_name|data_disk_name|vm_hostname|subnet_cidr) = "(.*)"$/\2/p' "$CNF/prd/tf/$SAT.vars.tfvars")
names_sat() { local n; for n in "${sat_names[@]}"; do grep -nF "$n" "$1" && return 0; done; grep -nE 'google_[a-z_]+\.satellite\b' "$1"; }
ok "3. 060's render gives 4 names, and the plan text holds this box" eval '(( ${#sat_names[@]} == 4 )) && grep -q "csi-spl-all-temp-box-vpc" "$T/plan.log"'
ok "3. the plan names no resource of 060" no names_sat "$T/plan.log"
tf_plan "$T/red.log" -var subnet_cidr=10.80.0.0/24
ok "3. RED CONTROL: a plan with 060's range is caught" eval 'names_sat "$T/red.log" >/dev/null'

# --- 5. the playbook ----------------------------------------------------------------
ok "5. roles 10 and 11 are skipped" grep -q -- '--skip-tags 10_rotation_cron,11_boot_restore' "$SD/07-ansible.tf"
ok "5. 060's role list is the one decided on" test "$(sed -nE 's/^ *- \{ role: ([0-9a-z_]+), tags: \[([0-9a-z_]+).*/\1=\2/p' "$PROJ_ROOT/src/terraform/$SAT/box-playbook.yaml" | tr '\n' ' ')" \
  = "01_data_disk=01_data_disk 02_os_binaries=02_os_binaries 03_timezone=03_timezone 04_ssh_hardening=04_ssh_hardening 05_users=05_users 06_secrets=06_secrets 08_spool_harness=08_spool_harness 09_agent_tools=09_agent_tools 10_rotation_cron=10_rotation_cron 11_boot_restore=11_boot_restore "

# --- 6. the action --------------------------------------------------------------------
stub make 'echo "make $*" >>"$LOG"; [[ "$*" == *do-tf-plan* ]] && cat "$PLAN"; exit "${MAKE_RC:-0}"'
stub gcloud 'echo "gcloud $*" >>"$LOG"; case "$*" in *"billing projects"*) echo billingAccounts/AAAAAA-BBBBBB-CCCCCC ;; *"${LEFT:-none} list"*) echo csi-spl-all-temp-box-x ;; *" list "*) exit "${LIST_RC:-0}" ;; esac'
# the tf-runner as do_satellite_playbook names it; any other name is no container
stub docker '[[ "$3" == con-csi-csi-spl-tf-runner ]] || exit 1; echo "docker $*" >>"$LOG"; case "$4" in bash) [[ "$5" == -c ]] && printf /m ;; ansible) printf "%b" "${PROBE:-}" ;; esac; exit 0'
act() { # <cmd> [VAR=value]... -> rc, output in $T/out, calls in $T/log
  local cmd=$1; shift; : >"$T/log"
  env -u DRY_RUN -u TEMP_BOX_GO -u GCP_BILLING_ACCOUNT_ID PATH="$T/bin:$PATH" LOG="$T/log" PLAN="$T/plan" HOME="$T/home" TEMP_BOX_CMD="$cmd" \
    SATELLITE_CNF_FILE="$CNF/prd.env.yaml" APP_PATH="$APP_ROOT" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }; do_gcp_pin_account() { GCP_ACCOUNT=sa@test; }; do_resolve_oap() { ORG=csi APP=spl; }
    source "$1/lib/bash/funcs/satellite.func.sh"; source "$1/lib/bash/funcs/temp-box-setup.func.sh"; source "$1/src/bash/run/temp-box.func.sh"; do_temp_box' _ "$PROJ_ROOT" >"$T/out" 2>&1
  rc=$?
}
called() { grep -qE "$1" "$T/log"; }
GO=(DRY_RUN=0 TEMP_BOX_GO=0123abcd)
echo "Plan: 13 to add, 0 to change, 0 to destroy." >"$T/plan"
act plan; ok "6. plan runs the plan target for this step only" eval '((rc == 0)) && called "do-tf-plan ENV=prd STEP='$STEP'"'
ok "6. the billing account id is never printed" no grep -q 'AAAAAA-BBBBBB' "$T/out"
for c in provision extend remove; do
  act "$c" END=x; ok "6. $c is dry by default" no called 'do-provision|do-deprovision|instances'
  act "$c" DRY_RUN=0; ok "6. $c without a go id is refused, nothing called" eval '((rc == 1)) && [[ ! -s "$T/log" ]]'
done
act provision "${GO[@]}"; ok "6. provision with a go applies" eval '((rc == 0)) && called "do-provision ENV=prd STEP='$STEP'"'
printf '  # google_compute_instance.temp must be replaced\nPlan: 1 to add, 0 to change, 1 to destroy.\n' >"$T/plan"
act provision "${GO[@]}"; ok "6. an apply that replaces the machine is refused" eval '((rc == 1)) && ! called do-provision'
printf '  # google_compute_disk.data will be destroyed\n  - name = "csi-spl-all-satellite-data"\nPlan: 0 to add, 0 to change, 1 to destroy.\n' >"$T/plan"
act remove "${GO[@]}"; ok "6. a removal that names the satellite is refused" eval '((rc == 1)) && ! called do-deprovision'
: >"$T/plan"; act remove "${GO[@]}"; ok "6. a plan with no verdict is refused" eval '((rc == 1)) && ! called do-deprovision'
printf '  # google_compute_disk.data will be destroyed\nPlan: 0 to add, 0 to change, 13 to destroy.\n' >"$T/plan"
act remove "${GO[@]}"; ok "6. remove destroys this step, then lists what is left" eval '((rc == 0)) && called "do-deprovision ENV=prd STEP='$STEP'" && called "addresses list" && grep -q "^OK nothing billed is left" "$T/out"'
act remove "${GO[@]}" LEFT=disks; ok "6. a disk left behind fails the removal" eval '((rc != 0)) && grep -q "FAIL still there, disks" "$T/out"'
act remove "${GO[@]}" LIST_RC=1; ok "6. a list that fails is not proof" eval '((rc != 0)) && ! grep -q "^OK nothing" "$T/out"'
far=$(date -u -d '+2 days' +%FT%TZ); sed -E "s/(end_time: ).*/\1\"$far\"/" "$CNF/prd.env.yaml" >"$T/cnf.yaml"
act extend "${GO[@]}" SATELLITE_CNF_FILE="$T/cnf.yaml"
ok "6. extend stops, sets the new end, starts, this machine only" eval '((rc == 0)) && [[ "$(grep -oE "instances (stop|set-scheduling|start) csi-spl-all-temp-box|termination-time=$far" "$T/log" | wc -l)" == 4 ]]'
act keygen; ok "6. keygen mints the pair, private half 0600" test "$(stat -c %a "$T/home/.ssh/.csi/debian@csi-spl-all-temp-box")" = 600
act playbook; ok "6. playbook runs this step's own script in the tf-runner" eval '((rc == 0)) && called "bash /m/csi-spl-iac/src/bash/scripts/run-ansible-csi-spl-prd-$STEP.sh"'
act check PROBE='PROBED sat2\n'; ok "6. check passes on a quiet box" test "$rc" = 0
act check PROBE='FOUND process u /x/claude\nPROBED sat2\n'; ok "6. check exits 3 on an agent" test "$rc" = 3
act check PROBE='PROBED sat\n'; ok "6. an answer from another host is no proof" test "$rc" = 1
act bogus; ok "6. an unknown command is refused" test "$rc" = 1
done_
