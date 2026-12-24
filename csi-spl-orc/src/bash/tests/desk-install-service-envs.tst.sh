#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_install_service keeps ONE line per env and never touches
#          another env's line. 2026-10-01: a dev install matched the tag
#          `<org>-<app>:desk-reconcile` as a PREFIX, deleted the prd line
#          (`...:desk-reconcile-prd`) and wrote a line without the self-update
#          step - prd stopped reconciling for 7 minutes. `crontab` is a stub
#          over a file; a scratch git repo stands in for the shared checkout.
#   1. the target state (*/3 dev, 1-59/3 prd, self-updating checkout) is a
#      fixed point: installing dev and prd over it changes nothing
#   2. a dev install over the old */5 pair rewrites ONLY the dev line; the prd
#      line and an unrelated line are byte-identical
#   3. a prd install writes the -prd tag, offset 1, the PROBE_* env and
#      cron-prd.out, and leaves the dev line alone
#   4. the dry run prints the before/after diff and writes nothing
#   5. check reads the .sh the line runs, not the `cd <dir>` of the prefix
#   6. remove on dev leaves the prd line
#   7. no self-updating checkout yet: the dry run plans a detached worktree;
#      an explicit DESK_CRON_SRC gets no self-update prefix
#   8. DESK_CRON_LOG_DIR unset: the log dir is spl_var_app_subdir's
#      <SPL_VAR_APP_DIR>/desk-reconcile (check only: it writes nothing)
#   9. DESK_FLEET_SEAT (spec 158 S3): set, the line and its @reboot twin carry
#      it after DESK_MUTE; unset, both are byte-identical to the case 1 lines;
#      a value other than 0 or 1 is FATAL and writes nothing
#  10. isolation: with SPOOL_DESK_USER in the box config the lines go through the
#      sudo stub, and no case above called sudo at all (2026-12-24: this test read
#      the box's own box.env and wrote its desk user's real crontab, SPL-8957)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
# a short fixed root: a CI runner's TMPDIR pushes the fixture's @reboot line over
# cron's 1000 chars, and the guard (spl_cron_lines_fit) refuses it (SPL-8957)
T=$(mktemp -d /tmp/tmp.XXXXXXXXXX)
trap 'rm -rf "$T"' EXIT

OA="$(basename "$PROJ_ROOT" | sed 's/-orc$//')"
R="$T/repo" C="$T/repo-desk-cron" L="$T/log" CT="$T/crontab.txt"
git init -q "$R" && git -C "$R" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
mkdir -p "$C/$OA-orc/src/bash/scripts" "$T/stub"
SCRIPT="$C/$OA-orc/src/bash/scripts/desk-reconcile-cron.sh"
printf '#!/bin/sh\nexit 0\n' >"$SCRIPT"; chmod +x "$SCRIPT"
cat >"$T/stub/crontab" <<'EOF'
#!/bin/sh
F="${STUB_CRONTAB:?}"
case "${1:-}" in
  -l) [ -s "$F" ] && cat "$F"; exit 0 ;;
  "") exit 2 ;;
  -)  cat >"$F"; exit 0 ;;
  *)  cat "$1" >"$F"; exit 0 ;;
esac
EOF
# sudo -n -u <user> crontab ...: logged, and run on that user's own stub file
cat >"$T/stub/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >>"${STUB_SUDO_LOG:?}"
[ "$1 $2 $4" = "-n -u crontab" ] || exit 97
u="$3"; shift 4
STUB_CRONTAB="$STUB_CRONTAB.$u" exec "$(dirname "$0")/crontab" "$@"
EOF
chmod +x "$T/stub/crontab" "$T/stub/sudo"
: >"$T/no-box.env"

# SPOOL_BOX_ENV: never the box's own config. With its SPOOL_DESK_USER the action
# runs the real `sudo -u <user> crontab`, past the stub (SPL-8957)
svc() {
  env SPOOL_TEST=1 SPOOL_BOX_ENV="$T/no-box.env" SPOOL_DESK_USER= STUB_SUDO_LOG="$T/sudo.log" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$R" SPL_ORG_APP="$OA" STUB_CRONTAB="$CT" PATH="$T/stub:$PATH" \
    TENANT_ID=t1 DESK_CRON_LOG_DIR="$L" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { :; }
    do_spl_desk_install_service' 2>&1
}

PRE="$(bash -c 'source "$1" && spl_desk_cron_update_pre "$2" master' _ "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-lock.func.sh" "$C")"
PD="\$HOME/.local/share/$OA/cloud/prd/m3-e2e/e2e"
DEV3="*/3 * * * * ${PRE}ENV=dev TENANT_ID=t1 DESK_MUTE=c-010 $SCRIPT >> $L/cron.out 2>&1 # $OA:desk-reconcile"
PRD3="1-59/3 * * * * ${PRE}ENV=prd TENANT_ID=t1 DESK_MUTE=c-010 PROBE_EMAIL=\$(cat $PD/human-email) PROBE_PW_FILE=$PD/pw-human $SCRIPT >> $L/cron-prd.out 2>&1 # $OA:desk-reconcile-prd"
OTHER="0 4 * * * /usr/bin/true # someone-elses-job"
# the @reboot twins (desk-reconcile-boot.tst.sh covers them)
# the boot gate every @reboot line starts with (boot-cron-gate.tst.sh covers it)
gate() { bash -c 'do_log() { echo "$*"; }; source "$1"; shift; spl_cron_boot_gate "$@"' _ "$PROJ_ROOT/src/bash/run/spl-desk-install-service.func.sh" "$@"; }
DEVB="@reboot $(gate $L/cron.out $SCRIPT $OA:desk-reconcile@boot)ENV=dev TENANT_ID=t1 DESK_MUTE=c-010 $SCRIPT --boot >> $L/cron.out 2>&1 # $OA:desk-reconcile@boot"
PRDB="@reboot $(gate $L/cron-prd.out $SCRIPT $OA:desk-reconcile-prd@boot)ENV=prd TENANT_ID=t1 DESK_MUTE=c-010 PROBE_EMAIL=\$(cat $PD/human-email) PROBE_PW_FILE=$PD/pw-human $SCRIPT --boot >> $L/cron-prd.out 2>&1 # $OA:desk-reconcile-prd@boot"

# --- 1. the target state is a fixed point ---------------------------------------------
printf '%s\n%s\n%s\n%s\n%s\n' "$OTHER" "$DEV3" "$DEVB" "$PRD3" "$PRDB" >"$CT"; cp "$CT" "$T/target"
svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 DRY_RUN=0 >"$T/o"
svc ENV=prd DESK_CRON_EVERY=3 DESK_MUTE=c-010 DRY_RUN=0 >>"$T/o"
sort "$CT" >"$T/a"; sort "$T/target" >"$T/b"
cmp -s "$T/a" "$T/b" && pass "1. the */3 dev + 1-59/3 prd target state is reproduced exactly" ||
  fail "1. drift: $(diff "$T/b" "$T/a") $(cat "$T/o")"

# --- 2. a dev install leaves the prd line alone --------------------------------------
DEV5="${DEV3/\*\/3 /*/5 }"; PRD5="${PRD3/1-59\/3 /2-59/5 }"
printf '%s\n%s\n%s\n' "$DEV5" "$PRD5" "$OTHER" >"$CT"
svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 DRY_RUN=0 >"$T/o"
grep -qxF "$PRD5" "$CT" && grep -qxF "$OTHER" "$CT" &&
  pass "2. a dev install keeps the prd line and the unrelated line byte-identical" || fail "2. crontab: $(cat "$CT")"
grep -qxF "$DEV3" "$CT" && [[ "$(grep -c "# $OA:desk-reconcile\$" "$CT")" == 1 ]] &&
  pass "2. ...and rewrites only the dev line, self-update step included" || fail "2. dev line: $(cat "$CT")"

# --- 3. prd install ---------------------------------------------------------------------------
svc ENV=prd DESK_CRON_EVERY=3 DESK_MUTE=c-010 DRY_RUN=0 >"$T/o"
grep -qxF "$PRD3" "$CT" && grep -qxF "$DEV3" "$CT" && [[ "$(wc -l <"$CT")" == 5 ]] &&
  pass "3. a prd install writes the -prd line (offset, PROBE_*, cron-prd.out) and keeps dev" || fail "3. crontab: $(cat "$CT")"

# --- 4. dry run: a diff, no write -----------------------------------------------------------
cp "$CT" "$T/before"
out="$(svc ENV=dev DESK_CRON_EVERY=7 DESK_MUTE=c-010)"
cmp -s "$CT" "$T/before" && [[ "$out" == *"crontab diff (before -> after)"* && "$out" == *"-$DEV3"* && "$out" == *"+*/7 * * * * cd $C"* ]] &&
  pass "4. the dry run shows the before/after diff and writes nothing" || fail "4. out: $out"
out="$(svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010)"
[[ "$out" == *"(no change)"* ]] && pass "4. ...and says so when nothing would change" || fail "4. no-change: $out"

# --- 5. check reads the script, not the cd -----------------------------------------------
out="$(svc ENV=prd DESK_CRON_EVERY=3 DESK_MUTE=c-010 DESK_SERVICE_ACTION=check)"; rc=$?
[[ $rc -eq 0 && "$out" == *'"matches": true'* ]] && pass "5. check passes on the installed prd line" || fail "5. rc=$rc $out"
chmod -x "$SCRIPT"
svc ENV=prd DESK_SERVICE_ACTION=check >/dev/null; rc=$?
chmod +x "$SCRIPT"
[[ $rc -ne 0 ]] && pass "5. a non-executable script fails check (the cd dir is not mistaken for it)" || fail "5. check passed on a dead script"

# --- 6. remove dev keeps prd -----------------------------------------------------------------
svc ENV=dev DESK_SERVICE_ACTION=remove DRY_RUN=0 >/dev/null
! grep -qxF "$DEV3" "$CT" && grep -qxF "$PRD3" "$CT" && grep -qxF "$OTHER" "$CT" &&
  pass "6. removing dev leaves prd and the unrelated line" || fail "6. crontab: $(cat "$CT")"

# --- 7. source defaults ------------------------------------------------------------------------
mv "$C" "$T/away"
out="$(svc ENV=dev DESK_CRON_EVERY=3)"; rc=$?
mv "$T/away" "$C"
[[ $rc -eq 0 && "$out" == *"git worktree add --detach $C origin/master"* ]] &&
  pass "7. a missing self-updating checkout is planned as a detached worktree" || fail "7. rc=$rc $out"
out="$(svc ENV=dev DESK_CRON_EVERY=3 DESK_CRON_SRC="$C")"
[[ "$out" == *"+*/3 * * * * ENV=dev"* ]] && pass "7. an explicit DESK_CRON_SRC gets no self-update prefix" || fail "7. explicit: $out"
out="$(svc ENV=dev DESK_CRON_EVERY=3 DESK_CRON_SRC="$C" DESK_CRON_SELF_UPDATE=1)"
[[ "$out" == *"+*/3 * * * * ${PRE}ENV=dev"* ]] && pass "7. ...unless DESK_CRON_SELF_UPDATE=1" || fail "7. forced: $out"

# --- 8. the default log dir comes from spl_run_paths ----------------------------------------
out="$(svc ENV=dev SPL_VAR_APP_DIR="$T/var" DESK_SERVICE_ACTION=check env -u DESK_CRON_LOG_DIR)"
[[ "$out" == *"\"log_dir\": \"$T/var/desk-reconcile\""* ]] &&
  pass "8. DESK_CRON_LOG_DIR unset: check reports <SPL_VAR_APP_DIR>/desk-reconcile" || fail "8. log_dir: $out"
[[ ! -e "$T/var" ]] && pass "8. ...and check creates no dir" || fail "8. check created $T/var"

# --- 9. DESK_FLEET_SEAT is baked like DESK_MUTE ---------------------------------------------
printf '%s\n%s\n%s\n' "$OTHER" "$DEV3" "$DEVB" >"$CT"
svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 DESK_FLEET_SEAT=1 DRY_RUN=0 >"$T/o"
grep -qxF "${DEV3/DESK_MUTE=c-010 /DESK_MUTE=c-010 DESK_FLEET_SEAT=1 }" "$CT" &&
  grep -qxF "${DEVB/DESK_MUTE=c-010 /DESK_MUTE=c-010 DESK_FLEET_SEAT=1 }" "$CT" && [[ "$(wc -l <"$CT")" == 3 ]] &&
  pass "9. DESK_FLEET_SEAT=1 is baked into the dev line and its @reboot twin" || fail "9. set: $(cat "$CT") $(cat "$T/o")"
svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 DRY_RUN=0 env -u DESK_FLEET_SEAT >"$T/o"
grep -qxF "$DEV3" "$CT" && grep -qxF "$DEVB" "$CT" && ! grep -q DESK_FLEET_SEAT "$CT" &&
  pass "9. DESK_FLEET_SEAT unset: both lines are byte-identical to the lines without it" || fail "9. unset: $(cat "$CT")"
cp "$CT" "$T/before"
out="$(svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 DESK_FLEET_SEAT=yes DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 && "$out" == *"FATAL DESK_FLEET_SEAT must be 0 or 1, got: 'yes'"* ]] && cmp -s "$CT" "$T/before" &&
  pass "9. DESK_FLEET_SEAT=yes is FATAL and leaves the crontab alone" || fail "9. bad value: rc=$rc $out"

# --- 10. isolation: a desk user in the box config reaches only the stubs ---------------------
[[ ! -e "$T/sudo.log" ]] && pass "10. no case above called sudo" || fail "10. sudo: $(cat "$T/sudo.log")"
printf 'SPOOL_DESK_USER=desk-b\n' >"$T/desk-box.env"; printf '%s\n' "$OTHER" >"$CT"
svc ENV=dev DESK_CRON_EVERY=3 DESK_MUTE=c-010 SPOOL_BOX_ENV="$T/desk-box.env" DRY_RUN=0 >"$T/o"
grep -q '^sudo -n -u desk-b crontab ' "$T/sudo.log" 2>/dev/null && grep -qxF "$DEV3" "$CT.desk-b" 2>/dev/null &&
  [[ "$(cat "$CT")" == "$OTHER" ]] &&
  pass "10. SPOOL_DESK_USER in the box config: the sudo stub gets the lines, the caller's crontab none" ||
  fail "10. desk user: $(cat "$T/sudo.log" 2>/dev/null) $(cat "$T/o")"

echo "desk-install-service-envs: $fails failure(s)"
[[ $fails -eq 0 ]]
