#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_t1_sidecar_refresh (SPL-8112), hermetic. systemctl, the
# root hop and the refresh step are stubs that log every call to STUB_LOG;
# no real systemctl, sudo or install.sh runs. A throwaway HOME, a throwaway
# repo as trunk, fake binaries carrying "# commit=", a fake /proc.
#   1. no such unit: one REFUSE line, rc 2, nothing else called
#   2. the dry run: the plan (refresh with DRY_RUN=1, keep the real file as
#      .bak, link, restart, prove), and no restart, no file touched
#   3. the unit runs as another user: refused before the refresh
#   4. a live run whose binary does not carry trunk: NO restart (control of 5)
#   5. a live run: the real file is kept as .bak, linked to the tools copy,
#      the unit restarted through the hop, its MainPID proven OK
#   6. a bad DRY_RUN / unit name: refused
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
# systemctl stub: units in STUB_UNITS exist; User=STUB_USER; MainPID=STUB_PID
cat >"$T/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >>"$STUB_LOG"
u="${*: -1}"
case "$1" in
  cat) [[ " $STUB_UNITS " == *" $u "* ]] ;;
  show) [[ "$3" == User ]] && echo "$STUB_USER"; [[ "$3" == MainPID ]] && echo "$STUB_PID"; exit 0 ;;
  restart) exit 0 ;;
  *) exit 1 ;;
esac
EOF
printf '#!/bin/sh\necho "hop $*" >>"$STUB_LOG"\nexec "$@"\n' >"$T/hop"
printf '#!/bin/sh\necho "refresh DRY_RUN=$DRY_RUN" >>"$STUB_LOG"\n[ "$DRY_RUN" = 0 ] && [ -n "$STUB_NEW" ] && { mkdir -p "$(dirname "$STUB_TOOLS")"; printf "#!/bin/sh\\n# commit=%%s\\n" "$STUB_NEW" >"$STUB_TOOLS"; chmod +x "$STUB_TOOLS"; }\nexit 0\n' >"$T/refresh"
chmod +x "$T/binrev" "$T/systemctl" "$T/hop" "$T/refresh"
P="$T/proc"; mkdir -p "$P/4242"
printf 'spool\n' >"$P/4242/comm"; printf 'spool\0hub-run\0' >"$P/4242/cmdline"; printf 'SPOOL_TENANT=t1\0' >"$P/4242/environ"
run() {
  : >"$T/calls.log"
  SNIPPET='do_spl_t1_sidecar_refresh' in_orc APP_PATH="$A" HOME="$H" USER=tester SPOOL_REFRESH_TRUNK=HEAD \
    SPOOL_INSTALL_PREFIX="$H/.local" SPL_T1_SIDECAR_SYSTEMCTL="$T/systemctl" SPL_T1_SIDECAR_SUDO="$T/hop" \
    SPL_T1_SIDECAR_REFRESH="$T/refresh" HUB_RUN_BINREV="$T/binrev" HUB_RUN_PROC="$P" SPL_T1_SIDECAR_WAIT=2 \
    STUB_UNITS="spool-t1-hub.service" STUB_USER=tester STUB_PID=4242 STUB_TOOLS="$TOOLS" STUB_NEW="$TRUNK" "$@" 2>&1
}
restarted() { grep -q 'restart' "$T/calls.log"; }

# 1. no such unit
mkb "$BIN" "$OLD"
out="$(run STUB_UNITS=other.service)"; rc=$?
[[ "$rc" -eq 2 ]] && grep -qx "REFUSE no systemd unit spool-t1-hub.service on this box: no t1 sidecar to refresh" <<<"$out" \
  && [[ "$(wc -l <<<"$out")" -eq 1 ]] && pass "1. no unit: one REFUSE line, rc 2" || fail "1. no unit (rc $rc: $out)"
! grep -q refresh "$T/calls.log" && ! restarted && pass "1. ...and neither refresh nor restart ran" || fail "1. calls ($(cat "$T/calls.log"))"

# 2. the dry run
out="$(run)"; rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'OK DRY_RUN nothing was restarted' <<<"$out" && grep -qx 'refresh DRY_RUN=1' "$T/calls.log" \
  && pass "2. the dry run: rc 0, the refresh ran with DRY_RUN=1" || fail "2. dry (rc $rc: $out / $(cat "$T/calls.log"))"
grep -q "STEP 2 PLAN keep the real file $BIN as $BIN.bak" <<<"$out" && grep -q "STEP 2 PLAN link $BIN -> $TOOLS" <<<"$out" \
  && grep -q "STEP 4 PLAN $T/hop $T/systemctl restart spool-t1-hub.service" <<<"$out" && grep -q "STEP 5 PLAN SHA=$TRUNK" <<<"$out" \
  && pass "2. ...prints the plan: keep, link, restart, prove" || fail "2. plan ($out)"
! restarted && [[ -f "$BIN" && ! -L "$BIN" && ! -e "$BIN.bak" ]] && pass "2. ...restarts nothing and touches no file" || fail "2. touched ($(cat "$T/calls.log"))"

# 3. another user
out="$(run STUB_USER=someone)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "runs as 'someone', this is 'tester'" <<<"$out" && ! grep -q refresh "$T/calls.log" \
  && pass "3. the unit's user differs: refused before the refresh" || fail "3. user (rc $rc: $out)"

# 4. control: the refreshed binary is not trunk -> no restart
rm -f "$TOOLS"
out="$(run DRY_RUN=0 STUB_NEW="$OLD")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "carries '$OLD', want $TRUNK: spool-t1-hub.service not restarted" <<<"$out" && ! restarted \
  && pass "4. control: a binary that is not trunk: no restart" || fail "4. control (rc $rc: $out / $(cat "$T/calls.log"))"

# 5. a live run
rm -f "$TOOLS" "$BIN" "$BIN.bak"; mkb "$BIN" "$OLD"; cp "$BIN" "$T/old.bin"
printf '#!/bin/sh\n# commit=%s\n' "$TRUNK" >"$P/4242/exe"
out="$(run DRY_RUN=0)"; rc=$?
[[ "$rc" -eq 0 ]] && [[ -L "$BIN" && "$(readlink "$BIN")" == "$TOOLS" ]] && cmp -s "$BIN.bak" "$T/old.bin" \
  && pass "5. the real file is kept as .bak and linked to the tools copy" || fail "5. link (rc $rc: $out)"
grep -qx "hop $T/systemctl restart -- spool-t1-hub.service" "$T/calls.log" && pass "5. ...the unit is restarted through the root hop" || fail "5. restart ($(cat "$T/calls.log"))"
grep -qx "OK pid=4242 workspace=t1 sha=$TRUNK" <<<"$out" && grep -qx "n=1 ok=1 old=0 unreadable=0" <<<"$out" \
  && grep -q "OK spool-t1-hub.service restarted, pid 4242 runs $TRUNK" <<<"$out" && pass "5. ...and its MainPID is proven OK" || fail "5. proof ($out)"
out="$(run DRY_RUN=0)"; rc=$?
[[ "$rc" -eq 0 ]] && grep -q "STEP 2 OK $BIN -> $TOOLS" <<<"$out" && cmp -s "$BIN.bak" "$T/old.bin" \
  && pass "5. a second run finds the link and keeps the .bak" || fail "5. second (rc $rc: $out)"

# 6. bad input
out="$(run DRY_RUN=2)"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "DRY_RUN must be 0 or 1" <<<"$out" && pass "6. a bad DRY_RUN is refused" || fail "6. dry (rc $rc: $out)"
out="$(run SPL_T1_SIDECAR_UNIT='x;y')"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "must be a <name>.service" <<<"$out" && ! grep -q . "$T/calls.log" \
  && pass "6. a bad unit name is refused before systemctl" || fail "6. unit (rc $rc: $out)"

echo "fails=$fails"
[[ "$fails" -eq 0 ]]
