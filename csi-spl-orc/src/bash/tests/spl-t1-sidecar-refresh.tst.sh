#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_t1_sidecar_refresh (SPL-8112), hermetic. systemctl, the
# root hop and the refresh step are stubs that log every call to STUB_LOG;
# no real systemctl, sudo or install.sh runs. A throwaway HOME, a throwaway
# repo as trunk, fake binaries carrying "# commit=", a fake /proc.
#   1. no such unit: one REFUSE line, rc 2, nothing else called
#   2. the dry run: the plan (refresh with DRY_RUN=1, check, keep the real
#      file as .bak, link, restart, prove), and no restart, no file touched
#   3. the unit's user: another user, no User= (root), a failing show:
#      refused before the refresh
#   4. the refreshed copy is not trunk: nothing linked, no restart (W1)
#   5. a live run: the real file is kept as .bak, linked to the tools copy,
#      the unit restarted through the hop, its NEW MainPID proven OK; a
#      second run finds the link
#   6. an existing .bak is never overwritten
#   7. a failing ln: the previous file is put back, no restart (W2)
#   8. a bin that is already a link elsewhere: its old target is printed,
#      and put back when the restart fails
#   9. the MainPID did not change after the restart: FAIL
#  10. a bad DRY_RUN / unit name: refused
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX
export IN_ORC_RUN="spl-t1-sidecar-refresh spl-hub-run-build-check"

A="$T/app"; mkdir -p "$A"
g() { git -c user.name=t -c user.email=t@example.com -C "$A" "$@"; }
g init -q
for c in old new; do echo "$c" >"$A/f"; g add f; g commit -qm "$c"; done
TRUNK="$(g rev-parse HEAD)"; OLD="$(g rev-parse HEAD~1)"
H="$T/home"; BIN="$H/.local/bin/spool"; TOOLS="$H/.local/share/spool-agent/tools/bin/spool"
mkb() { mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\n# commit=%s\n' "$2" >"$1"; chmod +x "$1"; }
printf '#!/bin/sh\nsed -n "s/^# commit=//p" "$1"\n' >"$T/binrev"
# systemctl stub: units in STUB_UNITS exist; User=STUB_USER (STUB_SHOW_FAIL=1:
# show fails); MainPID is STUB_PID_OLD until a restart touched $T/restarted,
# then STUB_PID; STUB_RESTART_FAIL=1 fails the restart
cat >"$T/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >>"$STUB_LOG"
u="${*: -1}"
case "$1" in
  cat) [[ " $STUB_UNITS " == *" $u "* ]] ;;
  show)
    [[ "$3" == User ]] && { [[ "${STUB_SHOW_FAIL:-0}" == 1 ]] && exit 1; echo "$STUB_USER"; }
    if [[ "$3" == MainPID ]]; then if [[ -e "$STUB_MARK" ]]; then echo "$STUB_PID"; else echo "$STUB_PID_OLD"; fi; fi
    exit 0 ;;
  restart) [[ "${STUB_RESTART_FAIL:-0}" == 1 ]] && exit 1; touch "$STUB_MARK" ;;
  *) exit 1 ;;
esac
EOF
printf '#!/bin/sh\necho "hop $*" >>"$STUB_LOG"\nexec "$@"\n' >"$T/hop"
printf '#!/bin/sh\necho "refresh DRY_RUN=$DRY_RUN" >>"$STUB_LOG"\n[ "$DRY_RUN" = 0 ] && [ -n "$STUB_NEW" ] && { mkdir -p "$(dirname "$STUB_TOOLS")"; printf "#!/bin/sh\\n# commit=%%s\\n" "$STUB_NEW" >"$STUB_TOOLS"; chmod +x "$STUB_TOOLS"; }\nexit 0\n' >"$T/refresh"
mkdir -p "$T/lnfail"; printf '#!/bin/sh\necho "ln $*" >>"$STUB_LOG"\nexit 1\n' >"$T/lnfail/ln"
chmod +x "$T/binrev" "$T/systemctl" "$T/hop" "$T/refresh" "$T/lnfail/ln"
P="$T/proc"
for p in 4100 4242; do
  mkdir -p "$P/$p"; printf 'spool\n' >"$P/$p/comm"; printf 'spool\0hub-run\0' >"$P/$p/cmdline"; printf 'SPOOL_TENANT=t1\0' >"$P/$p/environ"
done
printf '#!/bin/sh\n# commit=%s\n' "$OLD" >"$P/4100/exe"; printf '#!/bin/sh\n# commit=%s\n' "$TRUNK" >"$P/4242/exe"
run() {
  : >"$T/calls.log"; rm -f "$T/restarted"
  SNIPPET='do_spl_t1_sidecar_refresh' in_orc APP_PATH="$A" HOME="$H" USER=tester SPOOL_REFRESH_TRUNK=HEAD \
    SPOOL_INSTALL_PREFIX="$H/.local" SPL_T1_SIDECAR_SYSTEMCTL="$T/systemctl" SPL_T1_SIDECAR_SUDO="$T/hop" \
    SPL_T1_SIDECAR_REFRESH="$T/refresh" HUB_RUN_BINREV="$T/binrev" HUB_RUN_PROC="$P" SPL_T1_SIDECAR_WAIT=2 \
    STUB_UNITS="spool-t1-hub.service" STUB_USER=tester STUB_PID_OLD=4100 STUB_PID=4242 STUB_MARK="$T/restarted" \
    STUB_TOOLS="$TOOLS" STUB_NEW="$TRUNK" "$@" 2>&1
}
restarted() { grep -q 'restart' "$T/calls.log"; }
fresh() { rm -rf "$H/.local"; mkb "$BIN" "$OLD"; cp "$BIN" "$T/old.bin"; }
is_old_file() { [[ -f "$BIN" && ! -L "$BIN" ]] && cmp -s "$BIN" "$T/old.bin"; }

# 1. no such unit
fresh
out="$(run STUB_UNITS=other.service)"; rc=$?
[[ "$rc" -eq 2 ]] && grep -qx "REFUSE no systemd unit spool-t1-hub.service on this box: no t1 sidecar to refresh" <<<"$out" \
  && [[ "$(wc -l <<<"$out")" -eq 1 ]] && pass "1. no unit: one REFUSE line, rc 2" || fail "1. no unit (rc $rc: $out)"
! grep -q refresh "$T/calls.log" && ! restarted && pass "1. ...and neither refresh nor restart ran" || fail "1. calls ($(cat "$T/calls.log"))"

# 2. the dry run
out="$(run)"; rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'OK DRY_RUN nothing was restarted' <<<"$out" && grep -qx 'refresh DRY_RUN=1' "$T/calls.log" \
  && pass "2. the dry run: rc 0, the refresh ran with DRY_RUN=1" || fail "2. dry (rc $rc: $out / $(cat "$T/calls.log"))"
grep -q "STEP 2 PLAN check $TOOLS carries $TRUNK" <<<"$out" && grep -q "STEP 3 PLAN keep the real file $BIN as $BIN.bak" <<<"$out" \
  && grep -q "STEP 3 PLAN link $BIN -> $TOOLS" <<<"$out" && grep -q "STEP 4 PLAN $T/hop $T/systemctl restart spool-t1-hub.service" <<<"$out" \
  && grep -q "STEP 5 PLAN SHA=$TRUNK do_spl_hub_run_build_check on the new MainPID" <<<"$out" \
  && pass "2. ...prints the plan: check, keep, link, restart, prove" || fail "2. plan ($out)"
! restarted && is_old_file && [[ ! -e "$BIN.bak" ]] && pass "2. ...restarts nothing and touches no file" || fail "2. touched ($(cat "$T/calls.log"))"

# 3. the unit's user
out="$(run STUB_USER=someone)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "runs as 'someone', this is 'tester'" <<<"$out" && ! grep -q refresh "$T/calls.log" \
  && pass "3. another user: refused before the refresh" || fail "3. user (rc $rc: $out)"
out="$(run STUB_USER=)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "runs as 'root', this is 'tester'" <<<"$out" && ! grep -q refresh "$T/calls.log" \
  && pass "3. no User= is root: refused for another caller" || fail "3. root (rc $rc: $out)"
out="$(run STUB_SHOW_FAIL=1)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "cannot read the User of spool-t1-hub.service" <<<"$out" && ! grep -q refresh "$T/calls.log" \
  && pass "3. a failing show: refused before the refresh" || fail "3. show (rc $rc: $out)"

# 4. W1: the refreshed copy is not trunk -> nothing linked, no restart
fresh
out="$(run DRY_RUN=0 STUB_NEW="$OLD")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "$TOOLS carries '$OLD', want $TRUNK: nothing linked" <<<"$out" && ! restarted \
  && is_old_file && [[ ! -e "$BIN.bak" ]] && pass "4. W1: a copy that is not trunk: nothing linked, no .bak, no restart" \
  || fail "4. W1 (rc $rc: $out / $(ls -la "$H/.local/bin"))"

# 5. a live run
fresh
out="$(run DRY_RUN=0)"; rc=$?
[[ "$rc" -eq 0 ]] && [[ -L "$BIN" && "$(readlink "$BIN")" == "$TOOLS" ]] && cmp -s "$BIN.bak" "$T/old.bin" \
  && pass "5. the real file is kept as .bak and linked to the tools copy" || fail "5. link (rc $rc: $out)"
grep -qx "hop $T/systemctl restart -- spool-t1-hub.service" "$T/calls.log" && grep -q "MainPID before: 4100" <<<"$out" \
  && pass "5. ...the unit is restarted through the root hop" || fail "5. restart ($(cat "$T/calls.log"))"
grep -qx "OK pid=4242 workspace=t1 sha=$TRUNK" <<<"$out" && grep -qx "n=1 ok=1 old=0 unreadable=0" <<<"$out" \
  && grep -q "OK spool-t1-hub.service restarted, pid 4242 runs $TRUNK" <<<"$out" && pass "5. ...and its new MainPID is proven OK" || fail "5. proof ($out)"
out="$(run DRY_RUN=0)"; rc=$?
[[ "$rc" -eq 0 ]] && grep -q "STEP 3 OK $BIN -> $TOOLS" <<<"$out" && cmp -s "$BIN.bak" "$T/old.bin" \
  && pass "5. a second run finds the link and keeps the .bak" || fail "5. second (rc $rc: $out)"

# 6. N2: an existing .bak is never overwritten
fresh; echo keep-me >"$BIN.bak"
out="$(run DRY_RUN=0)"; rc=$?
nb="$(compgen -G "$BIN.bak.*")"
[[ "$rc" -eq 0 && "$(cat "$BIN.bak")" == keep-me ]] && [[ -n "$nb" ]] && cmp -s "$nb" "$T/old.bin" \
  && pass "6. an existing .bak is kept; the file goes to a new .bak.<UTC> name" || fail "6. bak (rc $rc: $out / $(ls "$H/.local/bin"))"

# 7. W2: ln fails -> the previous file is put back
fresh
out="$(run DRY_RUN=0 PATH="$T/lnfail:$PATH")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "cannot link $BIN -> $TOOLS: put back" <<<"$out" && grep -q "RESTORED $BIN from $BIN.bak" <<<"$out" \
  && is_old_file && [[ ! -e "$BIN.bak" ]] && ! restarted && pass "7. W2: a failed ln puts the file back, no restart" \
  || fail "7. W2 (rc $rc: $out / $(ls -la "$H/.local/bin"))"

# 8. a bin already linked elsewhere: printed, and put back on a failed restart
fresh; rm -f "$BIN"; mkb "$T/elsewhere/spool" "$OLD"; ln -s "$T/elsewhere/spool" "$BIN"
out="$(run DRY_RUN=0 STUB_RESTART_FAIL=1)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "the link $BIN -> $T/elsewhere/spool is replaced" <<<"$out" \
  && grep -q "RESTORED $BIN -> $T/elsewhere/spool" <<<"$out" && [[ "$(readlink "$BIN")" == "$T/elsewhere/spool" ]] \
  && grep -q "restart spool-t1-hub.service failed: $BIN put back" <<<"$out" \
  && pass "8. a replaced link is printed and put back when the restart fails" || fail "8. link (rc $rc: $out)"

# 9. N4: the MainPID did not change
fresh
out="$(run DRY_RUN=0 STUB_PID=4100)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "has no new hub-run MainPID after 2 s (before: 4100)" <<<"$out" && ! grep -q '^OK pid=' <<<"$out" \
  && pass "9. N4: the same MainPID after the restart is a FAIL" || fail "9. pid (rc $rc: $out)"

# 10. bad input
out="$(run DRY_RUN=2)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "DRY_RUN must be 0 or 1" <<<"$out" && pass "10. a bad DRY_RUN is refused" || fail "10. dry (rc $rc: $out)"
out="$(run SPL_T1_SIDECAR_UNIT='x;y')"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "must be a <name>.service" <<<"$out" && ! grep -q . "$T/calls.log" \
  && pass "10. a bad unit name is refused before systemctl" || fail "10. unit (rc $rc: $out)"

echo "fails=$fails"
[[ "$fails" -eq 0 ]]
