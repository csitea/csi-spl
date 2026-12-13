#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_box_no_sleep (SPL-7849). /etc is a temp root
# (NO_SLEEP_ROOT); systemctl, busctl, gsettings, dconf, sudo and
# dbus-run-session are stubs on PATH: no real unit, key or file is touched.
#   1. refusals: NO_SLEEP_CMD=x, DRY_RUN=2 -> rc 2, no call, no file
#   2. DRY_RUN=1 (default): the plan names every layer, changes nothing
#   3. DRY_RUN=0: 4 targets masked, the drop-in (5 keys = ignore), the greeter
#      keyfile, lock and profiles, one dconf update, desktop key -> nothing,
#      no logind reload or restart unless NO_SLEEP_LOGIND_RELOAD=1
#   4. a second run changes nothing
#   5. show: every layer OK -> rc 0
#   6. CONTROL: a greeter reading 'suspend' turns show RED (rc 1); so do an
#      unmasked target and a logind key that is not ignore
#   7. NO_SLEEP_LOGIND_RELOAD=1 reloads logind once (SIGHUP), never restarts
#   8. undo: unmask, the files removed, dconf update, desktop key restored;
#      a file that is not this action's is left alone
#   9. ./run -a do_box_no_sleep runs end-to-end (dry run)
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-no-sleep.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

BIN="$T/bin"; R="$T/root"; ST="$T/st"; CALLS="$T/calls.log"
mkdir -p "$BIN" "$R/etc" "$ST/masked"
export CALLS ST
DROPIN="$R/etc/systemd/logind.conf.d/60-csi-spl-no-sleep.conf"
GKEY="$R/etc/dconf/db/gdm.d/90-csi-spl-no-sleep"
GLOCK="$R/etc/dconf/db/gdm.d/locks/90-csi-spl-no-sleep"
GPROF="$R/etc/dconf/profile/gdm"

# systemctl: is-enabled / mask / unmask on a dir of masked units; logs all.
cat >"$BIN/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "systemctl $*" >>"$CALLS"
case "$1" in
  is-enabled) [[ -e "$ST/masked/$2" ]] && echo masked || echo static ;;
  mask) shift; for u in "$@"; do touch "$ST/masked/$u"; done ;;
  unmask) shift; for u in "$@"; do rm -f "$ST/masked/$u"; done ;;
esac
STUB
# busctl: a logind property reads LOGIND_VAL (default ignore).
cat >"$BIN/busctl" <<'STUB'
#!/usr/bin/env bash
echo "s \"${LOGIND_VAL:-ignore}\""
STUB
# gsettings: the greeter's key (DCONF_PROFILE=gdm) reads GS_GDM, else the user store.
cat >"$BIN/gsettings" <<'STUB'
#!/usr/bin/env bash
echo "gsettings DCONF_PROFILE=${DCONF_PROFILE:-} $*" >>"$CALLS"
if [[ "${DCONF_PROFILE:-}" == gdm ]]; then
  [[ "$3" == sleep-inactive-ac-type ]] && echo "${GS_GDM:-'nothing'}" || echo 0; exit 0
fi
case "$1" in
  get) cat "$ST/user-ac" ;;
  set) echo "'$4'" >"$ST/user-ac" ;;
esac
STUB
cat >"$BIN/dconf" <<'STUB'
#!/usr/bin/env bash
echo "dconf $*" >>"$CALLS"
STUB
# sudo: drop -n and -u <user>, log the user, run the rest.
cat >"$BIN/sudo" <<'STUB'
#!/usr/bin/env bash
while [[ "${1:-}" == -* ]]; do [[ "$1" == -u ]] && { echo "sudo -u $2" >>"$CALLS"; shift; }; shift; done
exec "$@"
STUB
cat >"$BIN/dbus-run-session" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == -- ]] && shift
exec "$@"
STUB
chmod +x "$BIN"/*

run_bns() {
  (
    export PATH="$BIN:$PATH" NO_SLEEP_ROOT="$R" NO_SLEEP_STATE_DIR="$ST/state"
    unset DRY_RUN NO_SLEEP_CMD NO_SLEEP_LOGIND_RELOAD
    for kv in "$@"; do export "${kv?}"; done
    # shellcheck source=/dev/null
    source "$FUNC_SH" || exit 127
    do_box_no_sleep
  ) >"$T/o" 2>&1
}
calls() { grep -c -- "$1" "$CALLS" 2>/dev/null || true; }
reset_calls() { : >"$CALLS"; }
echo "'suspend'" >"$ST/user-ac"

# --- 1. refusals ----------------------------------------------------------------------------
for bad in NO_SLEEP_CMD=x DRY_RUN=2; do
  reset_calls
  run_bns "$bad"; rc=$?
  [[ $rc -eq 2 && ! -e "$R/etc/systemd" && "$(calls systemctl)" == 0 ]] && pass "1. refuses $bad, touches nothing" ||
    fail "1. $bad: rc=$rc $(cat "$T/o") $(cat "$CALLS")"
done

# --- 2. DRY_RUN default ---------------------------------------------------------------------
reset_calls
run_bns; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target' "$T/o" &&
  grep -q "PLAN write $DROPIN" "$T/o" && grep -q "PLAN write $GKEY" "$T/o" && grep -q 'PLAN dconf update' "$T/o" &&
  grep -q 'PLAN gsettings set .* sleep-inactive-ac-type nothing' "$T/o" &&
  pass "2. dry run plans every layer" || fail "2. dry run plan: rc=$rc $(cat "$T/o")"
[[ ! -e "$R/etc/systemd" && ! -e "$R/etc/dconf" && -z "$(ls "$ST/masked")" && "$(calls 'systemctl mask')" == 0 &&
  "$(calls dconf)" == 0 && "$(cat "$ST/user-ac")" == "'suspend'" ]] &&
  pass "2. dry run changes nothing" || fail "2. dry run changed: $(cat "$CALLS")"

# --- 3. apply -------------------------------------------------------------------------------
reset_calls
run_bns DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && pass "3. DRY_RUN=0 exits 0" || fail "3. apply rc=$rc $(cat "$T/o")"
for u in sleep.target suspend.target hibernate.target hybrid-sleep.target; do
  [[ -e "$ST/masked/$u" ]] && pass "3. $u masked" || fail "3. $u not masked"
done
for line in '[Login]' HandleLidSwitch=ignore HandleLidSwitchExternalPower=ignore HandleLidSwitchDocked=ignore \
  HandleSuspendKey=ignore IdleAction=ignore; do
  grep -qxF "$line" "$DROPIN" 2>/dev/null && pass "3. drop-in has $line" || fail "3. drop-in lacks $line"
done
grep -qxF "sleep-inactive-ac-type='nothing'" "$GKEY" 2>/dev/null && grep -qx '/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-type' "$GLOCK" 2>/dev/null &&
  grep -qx 'system-db:gdm' "$GPROF" 2>/dev/null && grep -qx 'system-db:gdm' "$R/etc/dconf/profile/Debian-gdm" 2>/dev/null &&
  pass "3. greeter keyfile, lock and both profiles written" || fail "3. greeter files: $(ls -R "$R/etc/dconf" 2>&1)"
[[ "$(calls 'dconf update')" == 1 ]] && pass "3. dconf update once" || fail "3. dconf calls: $(cat "$CALLS")"
[[ "$(cat "$ST/user-ac")" == "'nothing'" && "$(cat "$ST/state/box-no-sleep.user-ac-type")" == "'suspend'" ]] &&
  pass "3. desktop key -> nothing, old value kept" || fail "3. desktop key: $(cat "$ST/user-ac")"
[[ "$(calls 'systemd-logind')" == 0 ]] && grep -q 'NOTE logind reads the drop-in' "$T/o" &&
  pass "3. no logind reload without NO_SLEEP_LOGIND_RELOAD=1, says so" || fail "3. logind: $(cat "$CALLS")"
grep -q -- '--network\|nmcli\|NetworkManager' "$CALLS" && fail "3. network touched" || pass "3. network untouched"
SUM="$(cat "$DROPIN" "$GKEY" "$GLOCK" "$GPROF" | sha256sum)"

# --- 4. idempotent --------------------------------------------------------------------------
reset_calls
run_bns DRY_RUN=0; rc=$?
[[ $rc -eq 0 && "$(calls 'systemctl mask')" == 0 && "$(calls dconf)" == 0 && "$(calls 'gsettings DCONF_PROFILE= set')" == 0 &&
  "$(cat "$DROPIN" "$GKEY" "$GLOCK" "$GPROF" | sha256sum)" == "$SUM" ]] &&
  pass "4. second run changes nothing" || fail "4. second run: rc=$rc $(cat "$CALLS")"

# --- 5. show green --------------------------------------------------------------------------
reset_calls
run_bns NO_SLEEP_CMD=show; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK every layer keeps the box awake' "$T/o" && grep -q "OK  greeter Debian-gdm sleep-inactive-ac-type='nothing'" "$T/o" &&
  pass "5. show: every layer OK, rc 0" || fail "5. show: rc=$rc $(cat "$T/o")"
grep -q 'sudo -u Debian-gdm' "$CALLS" && grep -q 'gsettings DCONF_PROFILE=gdm get' "$CALLS" &&
  pass "5. show reads the greeter as Debian-gdm under the gdm profile" || fail "5. greeter read: $(cat "$CALLS")"

# --- 6. CONTROL: red ------------------------------------------------------------------------
run_bns NO_SLEEP_CMD=show "GS_GDM='suspend'"; rc=$?
[[ $rc -eq 1 ]] && grep -q "RED greeter Debian-gdm sleep-inactive-ac-type='suspend'" "$T/o" &&
  pass "6. CONTROL: a greeter reading suspend turns show RED" || fail "6. greeter control: rc=$rc $(cat "$T/o")"
rm -f "$ST/masked/suspend.target"
run_bns NO_SLEEP_CMD=show; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED target suspend.target' "$T/o" && pass "6. CONTROL: an unmasked target is RED" || fail "6. target control: rc=$rc $(cat "$T/o")"
touch "$ST/masked/suspend.target"
run_bns NO_SLEEP_CMD=show LOGIND_VAL=suspend; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED logind live HandleLidSwitch=suspend' "$T/o" && pass "6. CONTROL: a live lid=suspend is RED" || fail "6. logind control: rc=$rc $(cat "$T/o")"

# --- 7. reload on request -------------------------------------------------------------------
rm -f "$DROPIN"; reset_calls
run_bns DRY_RUN=0 NO_SLEEP_LOGIND_RELOAD=1; rc=$?
[[ $rc -eq 0 && "$(calls 'systemctl reload systemd-logind')" == 1 ]] && pass "7. NO_SLEEP_LOGIND_RELOAD=1 reloads logind once" ||
  fail "7. reload: rc=$rc $(cat "$CALLS")"
grep -qE 'systemctl (restart|stop|kill)' "$CALLS" && fail "7. logind restarted" || pass "7. logind never restarted"

# --- 8. undo --------------------------------------------------------------------------------
printf 'user-db:user\n' >"$R/etc/dconf/profile/Debian-gdm"
reset_calls
run_bns NO_SLEEP_CMD=undo; rc=$?
[[ $rc -eq 0 && -e "$DROPIN" && -e "$ST/masked/sleep.target" ]] && grep -q 'PLAN systemctl unmask' "$T/o" &&
  pass "8. undo dry run plans, changes nothing" || fail "8. undo dry: rc=$rc $(cat "$T/o")"
reset_calls
run_bns NO_SLEEP_CMD=undo DRY_RUN=0; rc=$?
[[ $rc -eq 0 && -z "$(ls "$ST/masked")" && ! -e "$DROPIN" && ! -e "$GKEY" && ! -e "$GLOCK" && ! -e "$GPROF" ]] &&
  pass "8. undo unmasks and removes the files" || fail "8. undo: rc=$rc $(cat "$T/o") $(ls "$ST/masked")"
[[ "$(cat "$R/etc/dconf/profile/Debian-gdm")" == 'user-db:user' ]] && grep -q 'is not this action' "$T/o" &&
  pass "8. a profile that is not ours is left alone" || fail "8. foreign profile: $(cat "$T/o")"
[[ "$(calls 'dconf update')" == 1 && "$(cat "$ST/user-ac")" == "'suspend'" && ! -e "$ST/state/box-no-sleep.user-ac-type" ]] &&
  pass "8. dconf update, desktop key restored" || fail "8. undo dconf/key: $(cat "$CALLS") $(cat "$ST/user-ac")"

# --- 9. ./run harness -----------------------------------------------------------------------
out_run=$(cd "$UTL_ROOT" && PATH="$BIN:$PATH" NO_SLEEP_ROOT="$R" NO_SLEEP_STATE_DIR="$ST/state" DRY_RUN=1 ./run -a do_box_no_sleep 2>&1); rc_run=$?
[[ $rc_run -eq 0 ]] && grep -q 'DRY_RUN=1: nothing changed' <<<"$out_run" && pass "9. ./run -a do_box_no_sleep runs end-to-end" ||
  fail "9. ./run: rc=$rc_run $out_run"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
