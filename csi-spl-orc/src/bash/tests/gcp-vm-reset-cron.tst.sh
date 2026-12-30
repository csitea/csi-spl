#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the cron wiring of the GCP VM auto-reset (SPL-8043), offline:
#          gcp-vm-reset-cron.sh against a fixture cnf and a stub iac ./run,
#          and do_spl_alerts_note against stubs.
#   1. cnf env.box.vm_reset.enabled false (the default): one SKIP line,
#      exit 0, the iac action is not run.
#   2. enabled true: the iac action runs ONCE, do_gcp_vm_reset_if_benched with
#      DRY_RUN=0 and VM_RESET_ALERT_CMD = do_spl_alerts_note DRY_RUN=0, kind box-reset.
#   3. the action fails: exit 1. A worktree checkout is refused (exit 2)
#      unless VM_RESET_ALLOW_WORKTREE=1.
#   4. the manifest row gcp-vm-reset: every 5 min, this script, desk, home.
#   5. do_spl_alerts_note: dry run by default (prints, no post); DRY_RUN=0
#      with no hub desk logs the text and exits 1; with a hub desk it posts
#      the text in #alerts, kind note, as LEASE_ORCH; no text = exit 2.
#   6. CONTROL: a copy of the script without the switch check runs the action
#      with enabled false (case 1 fails without the guard).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SCRIPT="$ORC/src/bash/scripts/gcp-vm-reset-cron.sh"
CALLS="$T/calls.log"
printf '#!/usr/bin/env bash\necho "run DRY_RUN=$DRY_RUN ALERT=$VM_RESET_ALERT_CMD $*" >>"%s"\nexit ${STUB_RC:-0}\n' "$CALLS" >"$T/run"
chmod +x "$T/run"
printf 'env:\n  box:\n    vm_reset:\n      enabled: %s\n' false >"$T/off.yaml"
printf 'env:\n  box:\n    vm_reset:\n      enabled: %s\n' true >"$T/on.yaml"
export VM_RESET_CRON_RUN="$T/run" VM_RESET_LOCK="$T/lock" VM_RESET_ALLOW_WORKTREE=1
run() { : >"$CALLS"; out=$(env "$@" bash "${S:-$SCRIPT}" 2>&1); rc=$?; }

# 1
run VM_RESET_CNF="$T/off.yaml"
[[ $rc == 0 && ! -s "$CALLS" && "$out" == *"SKIP gcp-vm-reset is off (cnf env.box.vm_reset.enabled: false)"* ]] \
  && pass "1. switch off: SKIP, the action is not run" || fail "1. off (rc=$rc, out=$out, calls=$(cat "$CALLS"))"

# 2
run VM_RESET_CNF="$T/on.yaml"
[[ $rc == 0 && "$(wc -l <"$CALLS")" == 1 ]] \
  && grep -qx "run DRY_RUN=0 ALERT=env DRY_RUN=0 DESK_ALERT_KIND=box-reset $ORC/run -a do_spl_alerts_note -a do_gcp_vm_reset_if_benched" "$CALLS" \
  && pass "2. switch on: the action runs once, DRY_RUN=0, alerts through do_spl_alerts_note" || fail "2. on (rc=$rc, out=$out, calls=$(cat "$CALLS"))"

# 3
run VM_RESET_CNF="$T/on.yaml" STUB_RC=1
[[ $rc == 1 ]] && pass "3. a failed action: exit 1" || fail "3. failed action (rc=$rc)"
run VM_RESET_CNF="$T/on.yaml" VM_RESET_ALLOW_WORKTREE=0
if [[ "$ORC" == *-wt/* ]]; then
  [[ $rc == 2 && ! -s "$CALLS" ]] && pass "3. a worktree checkout is refused" || fail "3. worktree (rc=$rc, out=$out)"
else
  [[ $rc == 0 ]] && pass "3. the shared checkout runs (no worktree to refuse here)" || fail "3. shared checkout (rc=$rc, out=$out)"
fi

# 4
row=$(grep -E '^gcp-vm-reset ' "$ORC/cnf/box-crons/box-crons.manifest" | tr -s ' ')
[[ "$row" == "gcp-vm-reset | 3-59/5 * * * * | src/bash/scripts/gcp-vm-reset-cron.sh | gcp-vm-reset/cron.log | | desk | home" && -x "$SCRIPT" ]] \
  && pass "4. the manifest row: every 5 min, desk, home; the script is executable" || fail "4. manifest row: '$row'"

# 5
do_log() { echo "$*"; }
LANE_MODE=""
# shellcheck disable=SC2034 # read by do_spl_alerts_note
spl_lane_init() { LANE_MODE="${STUB_MODE:-local}" LANE_ENV=prd LANE_TENANT=t1 LANE_DESK_BOX=box-desk LEASE_ORCH=c-001; }
do_spl_desk_post() { echo "post $ENV $TENANT_ID $DESK_BOX $DESK_AGENT $DESK_CHANNEL $DESK_KIND $DRY_RUN [$DESK_BODY]" >>"$CALLS"; }
# shellcheck disable=SC1091
source "$ORC/src/bash/run/spl-alerts-note.func.sh"
: >"$CALLS"; out=$(unset DRY_RUN; echo "Box x reset" | do_spl_alerts_note 2>&1); rc=$?
[[ $rc == 0 && ! -s "$CALLS" && "$out" == *"DRY_RUN would post in #alerts: Box x reset"* ]] \
  && pass "5. do_spl_alerts_note: dry run by default" || fail "5. dry (rc=$rc, out=$out)"
: >"$CALLS"; out=$(echo "Box x reset" | DRY_RUN=0 do_spl_alerts_note 2>&1); rc=$?
[[ $rc == 1 && ! -s "$CALLS" && "$out" == *"not posted"* ]] \
  && pass "5. no hub desk: logged, not posted, exit 1" || fail "5. local (rc=$rc, out=$out)"
: >"$CALLS"; out=$(echo "Box x reset" | STUB_MODE=hub DRY_RUN=0 do_spl_alerts_note 2>&1); rc=$?
[[ $rc == 0 ]] && grep -qx 'post prd t1 box-desk c-001 alerts note 0 \[Box x reset\]' "$CALLS" \
  && pass "5. a hub desk: one #alerts note as LEASE_ORCH" || fail "5. hub (rc=$rc, out=$out, calls=$(cat "$CALLS"))"
out=$(DRY_RUN=0 do_spl_alerts_note </dev/null 2>&1); rc=$?
[[ $rc == 2 ]] && pass "5. no text: refused" || fail "5. no text (rc=$rc, out=$out)"

# 6. CONTROL: without the switch check the action runs while it is off
mkdir -p "$T/x-orc/src/bash/scripts" "$T/x-iac"
grep -v 'SKIP gcp-vm-reset is off' "$SCRIPT" >"$T/x-orc/src/bash/scripts/noswitch.sh"
S="$T/x-orc/src/bash/scripts/noswitch.sh" run VM_RESET_CNF="$T/off.yaml"
[[ -s "$CALLS" ]] && pass "6. CONTROL: without the switch check the action runs (case 1 guards it)" \
  || fail "6. CONTROL did not run the action (rc=$rc, out=$out)"

echo "---"
[[ $fails == 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $((fails > 0))
