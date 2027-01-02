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
#   7. NO_SLEEP_LOGIND_RELOAD=1 reloads logind once (SIGHUP), never restarts;
#      a logind with CanReload=no (systemd < 254) is not reloaded, the run goes on
#   8. undo: unmask, the files removed, dconf update, desktop key restored;
#      a file that is not this action's is left alone
#   9. ./run -a do_box_no_sleep runs end-to-end (dry run)
#  10. NO_SLEEP_CRITICAL=hybrid: sleep + hybrid-sleep unmasked, the others
#      masked, the polkit rule (root only); show OK; CONTROL: a masked
#      hybrid-sleep, no rule or UPower not HybridSleep is RED; back to off
#      masks them again and removes the rule; NO_SLEEP_CRITICAL=x refused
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
PKRULE="$R/etc/polkit-1/rules.d/60-csi-spl-no-sleep.rules"
UDEVRULE="$R/etc/udev/rules.d/60-csi-spl-no-sleep.rules"
mkdir -p "$R/etc/UPower"; printf '[UPower]\nCriticalPowerAction=HybridSleep\n' >"$R/etc/UPower/UPower.conf"

# systemctl: is-enabled / mask / unmask on a dir of masked units; logs all.
cat >"$BIN/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "systemctl $*" >>"$CALLS"
case "$1" in
  is-enabled) [[ -e "$ST/masked/$2" ]] && echo masked || echo static ;;
  show) echo "${CAN_RELOAD:-yes}" ;;
  mask) shift; for u in "$@"; do touch "$ST/masked/$u"; done ;;
  unmask) shift; for u in "$@"; do rm -f "$ST/masked/$u"; done ;;
esac
STUB
# busctl: a logind property reads LOGIND_LID (for HandleLidSwitch) or LOGIND_VAL (default ignore).
cat >"$BIN/busctl" <<'STUB'
#!/usr/bin/env bash
[[ "${5:-}" == HandleLidSwitch && -n "${LOGIND_LID:-}" ]] && { echo "s \"$LOGIND_LID\""; exit 0; }
echo "s \"${LOGIND_VAL:-ignore}\""
STUB
# gsettings: the greeter's keys (DCONF_PROFILE=gdm) read GS_GDM/GS_GDM_BAT, else the user store.
cat >"$BIN/gsettings" <<'STUB'
#!/usr/bin/env bash
echo "gsettings DCONF_PROFILE=${DCONF_PROFILE:-} $*" >>"$CALLS"
if [[ "${DCONF_PROFILE:-}" == gdm ]]; then
  [[ "$3" == *ac-type ]] && echo "${GS_GDM:-'nothing'}" || { [[ "$3" == *battery-type ]] && echo "${GS_GDM_BAT:-'nothing'}" || echo 0; }; exit 0
fi
f="$ST/user-ac"; [[ "${3:-}" == *battery* ]] && f="$ST/user-bat"
case "$1" in
  get) cat "$f" ;;
  set) echo "'$4'" >"$f" ;;
esac
STUB
cat >"$BIN/dconf" <<'STUB'
#!/usr/bin/env bash
echo "dconf $*" >>"$CALLS"
STUB
cat >"$BIN/udevadm" <<'STUB'
#!/usr/bin/env bash
echo "udevadm $*" >>"$CALLS"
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
    unset DRY_RUN NO_SLEEP_CMD NO_SLEEP_LOGIND_RELOAD NO_SLEEP_CRITICAL NO_SLEEP_LID_BATTERY
    for kv in "$@"; do export "${kv?}"; done
    # shellcheck source=/dev/null
    source "$FUNC_SH" || exit 127
    do_box_no_sleep
  ) >"$T/o" 2>&1
}
calls() { grep -c -- "$1" "$CALLS" 2>/dev/null || true; }
reset_calls() { : >"$CALLS"; }
echo "'suspend'" >"$ST/user-ac"; echo "'suspend'" >"$ST/user-bat"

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
for u in sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target; do
  [[ -e "$ST/masked/$u" ]] && pass "3. $u masked" || fail "3. $u not masked"
done
for line in '[Login]' HandleLidSwitch=ignore HandleLidSwitchExternalPower=ignore HandleLidSwitchDocked=ignore \
  HandleSuspendKey=ignore HandleHibernateKey=ignore IdleAction=ignore; do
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
rm -f "$DROPIN"; reset_calls
run_bns DRY_RUN=0 NO_SLEEP_LOGIND_RELOAD=1 CAN_RELOAD=no; rc=$?
[[ $rc -eq 0 && "$(calls 'systemctl reload')" == 0 && -e "$DROPIN" ]] && grep -q 'NOTE this systemd-logind cannot reload' "$T/o" &&
  pass "7. CanReload=no: no reload, says so, exits 0" || fail "7. CanReload=no: rc=$rc $(cat "$T/o") $(cat "$CALLS")"
grep -qE 'systemctl (restart|stop|kill)' "$CALLS" && fail "7. CanReload=no: logind restarted or signalled" ||
  pass "7. CanReload=no: logind never restarted or signalled"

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

[[ ! -e "$PKRULE" ]] && pass "8. no polkit rule after undo" || fail "8. polkit rule left"

# --- 10. NO_SLEEP_CRITICAL=hybrid -----------------------------------------------------------
run_bns NO_SLEEP_CRITICAL=x; rc=$?
[[ $rc -eq 2 ]] && pass "10. refuses NO_SLEEP_CRITICAL=x" || fail "10. CRITICAL=x rc=$rc"
run_bns DRY_RUN=0 >/dev/null; reset_calls
run_bns DRY_RUN=0 NO_SLEEP_CRITICAL=hybrid; rc=$?
[[ $rc -eq 0 && ! -e "$ST/masked/sleep.target" && ! -e "$ST/masked/hybrid-sleep.target" && -e "$ST/masked/suspend.target" &&
  -e "$ST/masked/hibernate.target" && -e "$ST/masked/suspend-then-hibernate.target" ]] &&
  pass "10. hybrid: sleep + hybrid-sleep unmasked, suspend/hibernate/suspend-then-hibernate masked" || fail "10. hybrid targets: rc=$rc $(ls "$ST/masked") $(cat "$T/o")"
grep -qF 'org.freedesktop.login1.hibernate' "$PKRULE" 2>/dev/null && grep -qF 'subject.user !== "root"' "$PKRULE" &&
  grep -qF 'polkit.Result.NO' "$PKRULE" && pass "10. polkit rule refuses hibernate/hybrid sleep to all but root" || fail "10. polkit rule: $(cat "$PKRULE" 2>&1)"
run_bns NO_SLEEP_CMD=show NO_SLEEP_CRITICAL=hybrid; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK  upower CriticalPowerAction=HybridSleep' "$T/o" && grep -q 'OK  target hybrid-sleep.target=static (want open)' "$T/o" &&
  pass "10. hybrid show: every layer OK" || fail "10. hybrid show: rc=$rc $(cat "$T/o")"
run_bns NO_SLEEP_CMD=show; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED target sleep.target=static (want masked)' "$T/o" && pass "10. CONTROL: off-mode show is RED on the open targets" || fail "10. off show: rc=$rc"
touch "$ST/masked/hybrid-sleep.target"
run_bns NO_SLEEP_CMD=show NO_SLEEP_CRITICAL=hybrid; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED target hybrid-sleep.target=masked (want open)' "$T/o" && pass "10. CONTROL: a masked hybrid-sleep is RED in hybrid mode" || fail "10. masked hybrid: rc=$rc $(cat "$T/o")"
rm -f "$ST/masked/hybrid-sleep.target"
printf '[UPower]\nCriticalPowerAction=PowerOff\n' >"$R/etc/UPower/UPower.conf"
run_bns NO_SLEEP_CMD=show NO_SLEEP_CRITICAL=hybrid; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED upower CriticalPowerAction=PowerOff' "$T/o" && pass "10. CONTROL: UPower not HybridSleep is RED" || fail "10. upower: rc=$rc $(cat "$T/o")"
printf '[UPower]\nCriticalPowerAction=HybridSleep\n' >"$R/etc/UPower/UPower.conf"
mv "$PKRULE" "$T/rule.bak"
run_bns NO_SLEEP_CMD=show NO_SLEEP_CRITICAL=hybrid; rc=$?
[[ $rc -eq 1 ]] && grep -q 'RED polkit rule' "$T/o" && pass "10. CONTROL: no polkit rule is RED" || fail "10. no rule: rc=$rc $(cat "$T/o")"
mv "$T/rule.bak" "$PKRULE"
run_bns DRY_RUN=0; rc=$?
[[ $rc -eq 0 && -e "$ST/masked/sleep.target" && -e "$ST/masked/hybrid-sleep.target" && ! -e "$PKRULE" ]] &&
  pass "10. back to off: masked again, rule removed" || fail "10. back to off: rc=$rc $(cat "$T/o")"

# --- 11. NO_SLEEP_LID_BATTERY=suspend -------------------------------------------------------
run_bns NO_SLEEP_LID_BATTERY=x; [[ $? -eq 2 ]] && pass "11. refuses NO_SLEEP_LID_BATTERY=x" || fail "11. LID=x"
[[ ! -e "$UDEVRULE" && ! -e "$ST/state/box-no-sleep.user-battery-type" ]] && pass "11. off mode leaves lid files absent" || fail "11. off lid files"
run_bns NO_SLEEP_LID_BATTERY=suspend; [[ $? -eq 0 ]] && grep -q 'PLAN systemctl unmask sleep.target suspend.target' "$T/o" &&
  grep -q 'PLAN udevadm control --reload-rules' "$T/o" && pass "11. dry run plans lid-battery mode" || fail "11. dry"
reset_calls; run_bns DRY_RUN=0 NO_SLEEP_LID_BATTERY=suspend; rc=$?
[[ $rc -eq 0 && ! -e "$ST/masked/sleep.target" && ! -e "$ST/masked/suspend.target" && -e "$ST/masked/hibernate.target" &&
  -e "$ST/masked/hybrid-sleep.target" && -e "$ST/masked/suspend-then-hibernate.target" ]] && pass "11. sleep+suspend open, others masked" || fail "11. targets: $rc"
grep -qxF 'HandleLidSwitch=suspend' "$DROPIN" && grep -qxF 'HandleLidSwitchExternalPower=ignore' "$DROPIN" &&
  grep -qxF 'HandleLidSwitchDocked=ignore' "$DROPIN" && grep -qxF 'IdleAction=ignore' "$DROPIN" && pass "11. drop-in suspends on battery lid only" || fail "11. drop-in"
grep -qF 'org.freedesktop.login1.suspend' "$PKRULE" && ! grep -qF 'login1.hibernate' "$PKRULE" && grep -qF 'subject.user !== "root"' "$PKRULE" &&
  pass "11. polkit blocks non-root login1 suspend" || fail "11. polkit"
grep -qF 'SUBSYSTEM=="power_supply"' "$UDEVRULE" && grep -qF 'Manager LidClosed' "$UDEVRULE" && [[ "$(calls 'udevadm control --reload-rules')" == 1 ]] &&
  pass "11. udev rule wakes logind + reloads once" || fail "11. udev"
grep -qxF "sleep-inactive-battery-type='nothing'" "$GKEY" && grep -qx '/org/gnome/settings-daemon/plugins/power/sleep-inactive-battery-type' "$GLOCK" &&
  [[ "$(cat "$ST/user-bat")" == "'nothing'" && "$(cat "$ST/state/box-no-sleep.user-battery-type")" == "'suspend'" ]] &&
  pass "11. greeter and desktop battery idle disabled" || fail "11. battery idle"
reset_calls; run_bns DRY_RUN=0 NO_SLEEP_LID_BATTERY=suspend
[[ $? -eq 0 && "$(calls 'systemctl mask')" == 0 && "$(calls 'systemctl unmask')" == 0 && "$(calls dconf)" == 0 && "$(calls udevadm)" == 0 && "$(calls 'set ')" == 0 ]] &&
  pass "11. second run changes nothing" || fail "11. idempotent"
run_bns NO_SLEEP_CMD=show NO_SLEEP_LID_BATTERY=suspend LOGIND_LID=suspend
[[ $? -eq 0 ]] && grep -q 'OK  logind live HandleLidSwitch=suspend' "$T/o" && grep -q "OK  udev rule $UDEVRULE" "$T/o" &&
  pass "11. lid-battery show OK" || fail "11. show: $(cat "$T/o")"
for bad_env in "LOGIND_LID=ignore" "GS_GDM_BAT='suspend'"; do
  run_bns NO_SLEEP_CMD=show NO_SLEEP_LID_BATTERY=suspend LOGIND_LID=suspend "$bad_env"; [[ $? -eq 1 ]] && pass "11. CONTROL: $bad_env is RED" || fail "11. $bad_env"
done
mv "$UDEVRULE" "$T/udev.bak"; run_bns NO_SLEEP_CMD=show NO_SLEEP_LID_BATTERY=suspend LOGIND_LID=suspend
[[ $? -eq 1 ]] && grep -q "RED udev rule $UDEVRULE" "$T/o" && pass "11. CONTROL: missing udev rule is RED" || fail "11. no udev"
mv "$UDEVRULE" "$UDEVRULE" 2>/dev/null || mv "$T/udev.bak" "$UDEVRULE"
run_bns DRY_RUN=0 NO_SLEEP_CRITICAL=hybrid NO_SLEEP_LID_BATTERY=suspend && [[ ! -e "$ST/masked/hybrid-sleep.target" && ! -e "$ST/masked/suspend.target" ]] &&
  grep -qF 'login1.hibernate' "$PKRULE" && grep -qF 'login1.suspend' "$PKRULE" &&
  run_bns NO_SLEEP_CMD=show NO_SLEEP_CRITICAL=hybrid NO_SLEEP_LID_BATTERY=suspend LOGIND_LID=suspend && pass "11. combined hybrid + lid-battery OK" || fail "11. combined"
rm -f "$DROPIN"; reset_calls; run_bns DRY_RUN=0 NO_SLEEP_LID_BATTERY=suspend NO_SLEEP_LOGIND_RELOAD=1 CAN_RELOAD=no
[[ $? -eq 0 && "$(calls 'systemctl reload')" == 0 ]] && grep -q 'NOTE this systemd-logind cannot reload' "$T/o" && pass "11. CanReload=no in lid-battery mode" || fail "11. CanReload=no"
NO_GS_BIN="$T/nogs"; mkdir -p "$NO_GS_BIN"; for c in "$BIN"/*; do [[ "${c##*/}" == gsettings ]] || ln -sf "$c" "$NO_GS_BIN/"; done
for c in mkdir dirname cat tee rm id sed grep touch bash env ls; do ln -sf "$(command -v "$c")" "$NO_GS_BIN/"; done
( export PATH="$NO_GS_BIN" NO_SLEEP_ROOT="$R" NO_SLEEP_STATE_DIR="$ST/state" DRY_RUN=0 NO_SLEEP_LID_BATTERY=suspend; source "$FUNC_SH" && do_box_no_sleep ) >/dev/null 2>&1 && pass "11. no gsettings exits 0" || fail "11. no gsettings"
run_bns NO_SLEEP_CMD=undo DRY_RUN=0; [[ $? -eq 0 && ! -e "$DROPIN" && ! -e "$PKRULE" && ! -e "$UDEVRULE" && -z "$(ls "$ST/masked")" && "$(cat "$ST/user-ac")" == "'suspend'" && "$(cat "$ST/user-bat")" == "'suspend'" ]] &&
  pass "11. undo cleans all lid-battery files and restores both keys" || fail "11. undo"

# --- 9. ./run harness -----------------------------------------------------------------------
out_run=$(cd "$UTL_ROOT" && PATH="$BIN:$PATH" NO_SLEEP_ROOT="$R" NO_SLEEP_STATE_DIR="$ST/state" DRY_RUN=1 ./run -a do_box_no_sleep 2>&1); rc_run=$?
[[ $rc_run -eq 0 ]] && grep -q 'DRY_RUN=1: nothing changed' <<<"$out_run" && pass "9. ./run -a do_box_no_sleep runs end-to-end" ||
  fail "9. ./run: rc=$rc_run $out_run"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
