#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_gcp_vm_reset_if_benched (SPL-8043), offline: a fixture lease dir
#          (fleet.bench + fleet.bench.sent.<box>, as spl_fleet_bench_tick
#          writes them), a fixture cnf, a stub ssh (exit STUB_SSH_RC) and a
#          stub gcloud that logs its calls; do_gcp_pin_account is stubbed to
#          the per-env SA (no key, no network).
#   1. benched 10 min (< bench_min 20): no reset, no ssh probe.
#   2. benched 30 min + ssh fails, DRY_RUN=0, enabled: ONE gcloud compute
#      instances reset, with --account = the SA, the stamp written, one alert.
#   3. the same again within cooldown_min 60: no reset.
#   4. 61 min after the stamp: a reset again.
#   5. benched 30 min but ssh answers: no reset.
#   6. a benched box not in env.box.vm_reset.boxes (a PC): no reset, no ssh.
#   7. DRY_RUN unset (default 1): prints the command only, no gcloud reset,
#      no stamp. DRY_RUN=0 with enabled false: the same (the switch).
#   8. gcloud refuses for a missing permission: no stamp, the alert names
#      roles/compute.instanceAdmin.v1.
#   9. a bad DRY_RUN is refused (rc 2) before anything; the real prd cnf
#      lists sat as the only GCP VM and ships the switch on (owner go 35c69c1f).
#  10. CONTROL: a copy of the action without the ssh probe resets the box
#      that answers ssh (case 5 fails without the guard).
#  11. the stamp cannot be written (SPL-8108: a read-only state dir, one that
#      cannot be made), two ticks: no reset, one FATAL line and rc 1 each.
#  12. a disk full only at the write (/dev/full): the same, and the stamp of
#      an earlier reset is kept.
#  13. gcloud refuses, or no service account key: the earlier stamp is kept,
#      no cooldown starts, the next tick asks again.
#  14. the rename to the stamp fails after a reset that worked: FATAL, rc 1,
#      and the next tick is in the cooldown all the same.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_PATH=$(cd "$TEST_DIR/../../.." && pwd)
export PROJ_PATH
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CALLS="$T/calls.log"; ALERTS="$T/alerts.log"
mkdir -p "$T/bin" "$T/lease"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub ssh "echo \"ssh \$*\" >>'$CALLS'; exit \${STUB_SSH_RC:-255}"
stub gcloud "echo \"gcloud \$*\" >>'$CALLS'; [[ -n \"\${STUB_GCLOUD_ERR:-}\" ]] && { echo \"\$STUB_GCLOUD_ERR\" >&2; exit 1; }; exit 0"
stub alert "cat >>'$ALERTS'"
export PATH="$T/bin:$PATH"

cat >"$T/cnf.yaml" <<'EOF'
env:
  box:
    vm_reset:
      enabled: true
      bench_min: 20
      cooldown_min: 60
      ssh_timeout_s: 5
      boxes:
        vmbox: {step: 060-test-vm, ssh_dest: vmbox-ssh}
  steps:
    060-test-vm:
      vm_name: test-vm
      gcp_zone: europe-north1-a
      gcp_project: test-all
EOF
NOW=1800000000
utc() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
# bench BOX MINUTES: the box benched since NOW - MINUTES
bench() {
  printf '{"%s":"benched","pcbox":"%s"}\n' "$1" "$( [[ $1 == pcbox ]] && echo benched || echo ok)" >"$T/lease/fleet.bench"
  rm -f "$T/lease"/fleet.bench.sent.*
  printf '%s 1 - 0 c-001\nBox %s benched (degraded)\n' "$(utc $(( NOW - $2 * 60 )))" "$1" >"$T/lease/fleet.bench.sent.$1"
}

do_log() { echo "$*"; }
do_require_bin() { return 0; }
do_gcp_pin_account() { [[ -z "${STUB_NO_KEY:-}" ]] || return 1; export GCP_ACCOUNT="sa@test-all.iam.gserviceaccount.com"; }
# shellcheck disable=SC1091
source "$PROJ_PATH/lib/bash/funcs/satellite.func.sh"
# shellcheck disable=SC1091
source "$PROJ_PATH/src/bash/run/gcp-vm-reset-if-benched.func.sh"
export SATELLITE_CNF_FILE="$T/cnf.yaml" VM_RESET_LEASE_DIR="$T/lease" VM_RESET_STATE_DIR="$T/state" \
  VM_RESET_ALERT_CMD="alert" VM_RESET_NOW="$NOW"
run() { : >"$CALLS"; : >"$ALERTS"; out=$(env "$@" bash -c 'do_gcp_vm_reset_if_benched' 2>&1); rc=$?; }
export -f do_log do_require_bin do_gcp_pin_account _satellite_cnf_file do_gcp_vm_reset_if_benched \
  _vm_reset_cnf _vm_reset_judge _vm_reset_run _vm_reset_alert spl_box_benched
resets() { grep -c '^gcloud compute instances reset' "$CALLS"; }

# 1
bench vmbox 10; run DRY_RUN=0
[[ $rc == 0 && $(resets) == 0 && ! -s "$CALLS" && "$out" == *"SKIP vmbox benched 600s < bench_min 20 min"* ]] \
  && pass "1. benched 10 min: no reset, no probe" || fail "1. benched short (rc=$rc, out=$out, calls=$(cat "$CALLS"))"

# 2
bench vmbox 30; run DRY_RUN=0
[[ $rc == 0 && $(resets) == 1 ]] \
  && grep -qx 'gcloud compute instances reset test-vm --zone=europe-north1-a --project=test-all --account=sa@test-all.iam.gserviceaccount.com --quiet' "$CALLS" \
  && grep -q '^ssh -o BatchMode=yes -o ConnectTimeout=5 vmbox-ssh true$' "$CALLS" \
  && [[ "$(cut -d' ' -f1 "$T/state/vmbox.reset")" == "$NOW" && "$(wc -l <"$ALERTS")" == 1 ]] && grep -q 'reset after 30 min benched' "$ALERTS" \
  && pass "2. benched 30 min + ssh fails: one reset as the SA, stamp, one alert" || fail "2. reset (rc=$rc, out=$out, calls=$(cat "$CALLS"), alerts=$(cat "$ALERTS"))"

# 3
run DRY_RUN=0 VM_RESET_NOW=$(( NOW + 59 * 60 ))
[[ $rc == 0 && $(resets) == 0 && "$out" == *"< cooldown_min 60 min"* && ! -s "$ALERTS" ]] \
  && pass "3. within 60 min of the last reset: none" || fail "3. cooldown (rc=$rc, out=$out)"

# 4
run DRY_RUN=0 VM_RESET_NOW=$(( NOW + 61 * 60 ))
[[ $rc == 0 && $(resets) == 1 ]] && pass "4. 61 min after the stamp: a reset again" || fail "4. after cooldown (rc=$rc, out=$out)"

# 5
rm -rf "$T/state"; bench vmbox 30; run DRY_RUN=0 STUB_SSH_RC=0
[[ $rc == 0 && $(resets) == 0 && "$out" == *"answers ssh vmbox-ssh"* && ! -e "$T/state/vmbox.reset" ]] \
  && pass "5. ssh answers: no reset" || fail "5. ssh ok (rc=$rc, out=$out)"

# 6
bench pcbox 300; run DRY_RUN=0
[[ $rc == 0 && ! -s "$CALLS" && "$out" == *"SKIP pcbox benched 18000s: not a GCP VM"* ]] \
  && pass "6. a box not listed (a PC): no reset, no probe" || fail "6. non-GCP (rc=$rc, out=$out)"

# 7
bench vmbox 30; run
[[ $rc == 0 && $(resets) == 0 && "$out" == *"DRY_RUN would run: gcloud compute instances reset test-vm --zone=europe-north1-a --project=test-all"* && ! -e "$T/state" && ! -s "$ALERTS" ]] \
  && pass "7. DRY_RUN default: prints the command only" || fail "7. dry run (rc=$rc, out=$out, calls=$(cat "$CALLS"))"
sed 's/enabled: true/enabled: false/' "$T/cnf.yaml" >"$T/off.yaml"
run DRY_RUN=0 SATELLITE_CNF_FILE="$T/off.yaml"
[[ $rc == 0 && $(resets) == 0 && "$out" == *"enabled is not true"* && "$out" == *"DRY_RUN would run"* ]] \
  && pass "7. enabled false: DRY_RUN=0 is a dry run" || fail "7. switch off (rc=$rc, out=$out)"

# 8
run DRY_RUN=0 STUB_GCLOUD_ERR="ERROR: Required 'compute.instances.reset' permission for 'projects/test-all/zones/europe-north1-a/instances/test-vm'"
[[ $rc == 1 && $(resets) == 1 && ! -e "$T/state/vmbox.reset" ]] && grep -q 'NOT reset: the test-all SA lacks compute.instances.reset; it needs roles/compute.instanceAdmin.v1' "$ALERTS" \
  && pass "8. a missing permission: no stamp, the alert names the role" || fail "8. permission (rc=$rc, out=$out, alerts=$(cat "$ALERTS"))"

# 9
run DRY_RUN=yes
[[ $rc == 2 && ! -s "$CALLS" ]] && pass "9. a bad DRY_RUN is refused" || fail "9. bad DRY_RUN (rc=$rc, out=$out)"
PRD="$PROJ_PATH/../csi-spl-cnf/csi-spl/prd.env.yaml"
[[ "$(yq -r '.env.box.vm_reset.boxes | keys | join(",")' "$PRD")" == sat \
  && "$(yq -r '.env.box.vm_reset.enabled' "$PRD")" == true \
  && "$(yq -r '.env.box.vm_reset.boxes.sat.step as $s | .env.steps[$s].vm_name' "$PRD")" == csi-spl-all-satellite ]] \
  && pass "9. the prd cnf: sat is the only GCP VM, its step names the VM, the switch is on (owner go 35c69c1f, SPL-9639)" || fail "9. prd cnf"

# 10. CONTROL: without the ssh guard the box that answers ssh is reset
sed 's/if timeout "\$(( VR_SSH_S + 5 ))" ssh .*then$/if false; then/' "$PROJ_PATH/src/bash/run/gcp-vm-reset-if-benched.func.sh" >"$T/noguard.sh"
if grep -q '^  if false; then$' "$T/noguard.sh"; then
  rm -rf "$T/state"; bench vmbox 30; : >"$CALLS"
  out=$(STUB_SSH_RC=0 DRY_RUN=0 bash -c "source '$T/noguard.sh'; do_gcp_vm_reset_if_benched" 2>&1)
  [[ $(resets) == 1 ]] && pass "10. CONTROL: without the ssh probe the busy box is reset (case 5 guards it)" \
    || fail "10. CONTROL did not reset (out=$out)"
else
  fail "10. CONTROL: the ssh probe line was not found to remove"
fi

# 11. SPL-8108: no reset whose stamp cannot be kept
bench vmbox 30
rm -rf "$T/state"; mkdir "$T/state"; chmod 555 "$T/state"
for tick in "1 $NOW $T/state" "2 $(( NOW + 300 )) $T/state" "3 $NOW $T/cnf.yaml/state"; do
  read -r i at dir <<<"$tick"
  run DRY_RUN=0 VM_RESET_NOW="$at" VM_RESET_STATE_DIR="$dir"
  [[ $rc == 1 && $(resets) == 0 && "$(grep -c '^FATAL' <<<"$out")" == 1 ]] \
    && pass "11. run $i, the stamp cannot be written: no reset, one FATAL" || fail "11. run $i (rc=$rc, resets=$(resets), out=$out)"
done
chmod 755 "$T/state"

# 12
old="$(( NOW - 7200 )) earlier"
echo "$old" >"$T/state/vmbox.reset"; ln -s /dev/full "$T/state/vmbox.reset.next"
run DRY_RUN=0
[[ $rc == 1 && $(resets) == 0 && "$(grep -c '^FATAL' <<<"$out")" == 1 && "$(cat "$T/state/vmbox.reset")" == "$old" ]] \
  && pass "12. the disk is full at the write: no reset, the earlier stamp is kept" || fail "12. full disk (rc=$rc, resets=$(resets), out=$out)"

# 13
rm -f "$T/state/vmbox.reset.next"
for want in 1 1 0; do # gcloud refuses twice (the second tick asks again), then no key
  if [[ $want == 1 ]]; then run DRY_RUN=0 STUB_GCLOUD_ERR="ERROR: backend error"; else run DRY_RUN=0 STUB_NO_KEY=1; fi
  [[ $rc == 1 && $(resets) == "$want" && "$(wc -l <"$ALERTS")" == 1 && "$(ls "$T/state")" == vmbox.reset && "$(cat "$T/state/vmbox.reset")" == "$old" ]] \
    && pass "13. refused (gcloud asked $want times): no cooldown, the earlier stamp is kept" || fail "13. refused (rc=$rc, out=$out, state=$(ls "$T/state"))"
done

# 14
rm -f "$T/state/vmbox.reset"; mkdir "$T/state/vmbox.reset"
run DRY_RUN=0
[[ $rc == 1 && $(resets) == 1 && "$(grep -c '^FATAL' <<<"$out")" == 1 && "$(wc -l <"$ALERTS")" == 1 ]] \
  && pass "14. the rename fails after the reset: FATAL" || fail "14. rename (rc=$rc, out=$out)"
run DRY_RUN=0 VM_RESET_NOW=$(( NOW + 300 ))
[[ $rc == 0 && $(resets) == 0 && "$out" == *"< cooldown_min 60 min"* ]] \
  && pass "14. the next tick is in the cooldown" || fail "14. next tick (rc=$rc, resets=$(resets), out=$out)"

echo "---"
[[ $fails == 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $((fails > 0))
