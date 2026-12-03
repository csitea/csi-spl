#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a spool build leaves no <spool>.build.<pid> tmp behind (SPL-7109).
#          spl_host_spool removed its tmp only when the build FAILED; a build
#          killed mid-way left it, 71 MB each: 24 on one box, 1.6 GB.
#   1. a tmp of a DEAD pid goes at the next build; a LIVE pid's tmp (a
#      parallel build) stays (CONTROL: the previous function kept both)
#   2. a build interrupted by TERM, and by HUP, leaves no tmp and keeps the
#      old binary (CONTROL: the previous function left the tmp)
#   3. the caller's own traps survive a build
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (want '$2', got '$3')"; fi; }
T=$(mktemp -d)
live=""
cleanup() { [[ -n "$live" ]] && kill "$live" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
export APP=/nonexistent/caller-app
unset TREE_APP SPL_SPOOL_REBUILD GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX

# A throwaway app tree. The stub build.sh writes its "binary" to $1 and, when
# T_HANG is set, records its pid, then hangs: the build a signal interrupts.
A="$T/app"
mkdir -p "$A/csi-spl-api/src/bash" "$A/csi-spl-api/src/go/spool-hub-api" "$A/csi-spl-orc"
cat >"$A/csi-spl-api/src/bash/build.sh" <<'EOS'
#!/usr/bin/env bash
echo build >>"$T_BUILDS"
printf '#!/bin/sh\necho %s\n' "${T_MARK:-new}" >"$1" && chmod +x "$1"
[[ -n "${T_HANG:-}" ]] || exit 0
echo $$ >"$T_HANG"
exec sleep 60
EOS
echo 'package main' >"$A/csi-spl-api/src/go/spool-hub-api/main.go"
echo 0.0.1 >"$A/.version"
git -c user.name=t -c user.email=t@example.com -C "$A" init -q
git -c user.name=t -c user.email=t@example.com -C "$A" add -A
git -c user.name=t -c user.email=t@example.com -C "$A" commit -qm one
S="$T/state"
B="$S/bin/spool"
: >"$T/builds"

# Runs a snippet with LIB (the orc funcs file under test) sourced; every call
# rebuilds (SPL_SPOOL_REBUILD=1), so the reap and the tmp are on every path.
LIB="$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh"
in_orc() {
  env PROJ_PATH="$A/csi-spl-orc" APP_PATH="$A" SPL_ORG_APP=csi-spl SPL_STATE_DIR="$S" \
    SPL_SPOOL_REBUILD=1 T_BUILDS="$T/builds" LIB="$LIB" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$LIB"
    '"$1"
}
tmps() { compgen -G "$B.build.*" | sort | tr '\n' ' '; }
names() { printf "$B.build.%s\n" "$@" | sort | tr '\n' ' '; }
# CONTROL: the funcs file with spl_host_spool as it was before SPL-7109.
OLD="$T/old-lib.sh"
cat "$LIB" - >"$OLD" <<'EOS'
spl_host_spool() {
  local build="$APP_PATH/$SPL_ORG_APP-api/src/bash/build.sh" tmp
  SPL_SPOOL="$SPL_STATE_DIR/bin/spool"
  mkdir -p "$SPL_STATE_DIR/bin" || return 1
  tmp="$SPL_SPOOL.build.$$"
  bash "$build" "$tmp" >/dev/null && mv -f "$tmp" "$SPL_SPOOL" ||
    { rm -f "$tmp"; do_log "FATAL spool build failed ($build)"; return 1; }
}
EOS

in_orc 'spl_host_spool' >/dev/null
eq "0 a first build leaves only the binary" "" "$(tmps)"

# --- 1. a dead pid's tmp goes, a live pid's tmp stays ------------------------------
sleep 300 & live=$!
true & dead=$!; wait "$dead"
wait_event 5 pid_gone "$dead" || fail "1 fixture: pid $dead still alive"
stale() { : >"$B.build.$dead"; : >"$B.build.$live"; : >"$B.build.notapid"; }
stale
LIB="$OLD" in_orc 'spl_host_spool' >/dev/null
eq "1 CONTROL the previous function keeps the dead pid's tmp" "$(names "$dead" "$live" notapid)" "$(tmps)"
in_orc 'spl_host_spool' >/dev/null
eq "1 the next build removes the dead pid's tmp, keeps the live one's" "$(names "$live" notapid)" "$(tmps)"
eq "1 …and still builds" "#!/bin/sh echo new" "$(tr '\n' ' ' <"$B" | sed 's/ $//')"
kill "$live"; wait "$live" 2>/dev/null; live=""
in_orc 'spl_host_spool' >/dev/null
eq "1 once that pid is gone, its tmp goes too" "$(names notapid)" "$(tmps)"
rm -f "$B.build.notapid"

# --- 2. an interrupted build leaves no tmp ---------------------------------------
# The build subshell is the tmp's pid: signal it, then end the hung stub so the
# subshell's trap runs (bash runs a trap once its foreground child returns).
interrupt() { # <sig> <lib> -> rc of the interrupted call
  local sig="$1" pid stub rc
  rm -f "$T/stub.pid"
  printf '#!/bin/sh\necho old\n' >"$B"
  LIB="$2" T_HANG="$T/stub.pid" T_MARK=half in_orc 'spl_host_spool' >/dev/null 2>&1 & pid=$!
  wait_event 20 test -s "$T/stub.pid" || { fail "2 $sig: the stub build never started"; return 1; }
  stub="$(cat "$T/stub.pid")"
  local tmp; tmp="$(tmps)"; tmp="${tmp%% *}"
  kill "-$sig" "${tmp##*.build.}" 2>/dev/null
  kill "-$sig" "$stub"
  wait "$pid"; rc=$?
  echo "$rc"
}
rc="$(interrupt TERM "$OLD")"
[[ -n "$(tmps)" ]] && pass "2 CONTROL the previous function leaves the tmp of a killed build" || fail "2 CONTROL no tmp left (rc $rc)"
rm -f "$B".build.*
for sig in TERM HUP; do
  rc="$(interrupt "$sig" "$LIB")"
  [[ "$rc" -ne 0 ]] && pass "2 $sig: the interrupted call fails (rc $rc)" || fail "2 $sig: rc 0"
  eq "2 $sig: no tmp is left" "" "$(tmps)"
  eq "2 $sig: the old binary is kept" "#!/bin/sh echo old" "$(tr '\n' ' ' <"$B" | sed 's/ $//')"
done

# --- 3. the caller's traps survive ---------------------------------------------
out="$(in_orc 'trap "echo caller-exit" EXIT; spl_host_spool >/dev/null; trap -p EXIT')"
grep -q "caller-exit" <<<"$out" && pass "3 the caller's EXIT trap survives a build" || fail "3 caller trap: $out"

echo "--- $fails failure(s)"
[[ "$fails" -eq 0 ]]
