#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: N concurrent spl_host_spool callers build the host spool binary ONCE
#          (SPL-8327). One api commit landing made every concurrent ./run action
#          rebuild it: 8 go builds in one second, load 54 on 16 cores.
#   1. N callers, a binary older than the tree -> 1 go build, and every caller
#      returns 0 with the NEW binary (CONTROL: the previous function: N builds)
#   2. the same with no binary at all
#   3. the lock held past the wait -> 0 builds: the old binary is kept, with a
#      WARN on stderr; no binary, or SPL_SPOOL_REBUILD=1 -> FATAL
#   3b. a real build holds the lock past the wait (SPL-8343): box deploy says
#      STALE, never OK, for the old binary (CONTROL: the build ended -> OK);
#      it still prints its changed / nothing-changed summary and writes the
#      reason to BOX_DEPLOY_STALE_FILE (SPL-8352; CONTROL: empty when current)
#   4. no flock on the host -> it builds without the lock; its PATH is built
#      from the system dirs, not the caller's PATH (SPL-9347)
#   5. the build does not inherit the lock: a process it leaves behind does not
#      block the next caller
# The real build.sh runs against a stub go that counts its builds.
# SPL_CNF_LIB=<file> runs the cases on another tree's lib (the red control),
# SPL_BOX_DEPLOY_LIB=<file> on another tree's spl-box-deploy.func.sh.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (want '$2', got '$3')"; fi; }
T=$(mktemp -d)
bg=""
cleanup() { [[ -n "$bg" ]] && kill "$bg" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
export APP=/nonexistent/caller-app
unset TREE_APP SPL_SPOOL_REBUILD SPL_SPOOL_BUILD_WAIT GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX
g() { git -c user.name=t -c user.email=t@example.com -C "$@"; }
N=8

# The app tree: the real build.sh and its two helpers, a one-file module.
A="$T/app" S="$T/state"
B="$S/bin/spool"
M="$A/csi-spl-api/src/go/spool-hub-api"
mkdir -p "$A/csi-spl-api/src/bash" "$M" "$A/csi-spl-orc" "$T/stub" "$T/noflock"
cp "$APP_ROOT"/csi-spl-api/src/bash/{build,use-go-toolchain,warm-go-mod-cache}.sh "$A/csi-spl-api/src/bash/"
echo 'package main' >"$M/main.go"
echo 0.0.1 >"$A/.version"
g "$A" init -q && g "$A" add -A && g "$A" commit -qm one

# The stub go. `go build` logs itself, then holds until all T_N callers have
# arrived: each is at the lock (the stub flock logs it) or in a build of its
# own. So every caller has read "build" before the first build ends, with no
# sleep. GOVERSION is newer than any toolchain on the box, so build.sh keeps it.
cat >"$T/stub/go" <<'EOS'
#!/usr/bin/env bash
case "$1" in
  env) [[ "$2" == GOVERSION ]] && echo go9.9.9 || echo /nonexistent; exit 0 ;;
  version) c="$(sed -n 's/^# commit=//p' "$3" 2>/dev/null)"
    [[ -n "$c" ]] && printf '\tbuild\t-ldflags="-X main.commit=%s"\n' "$c"; exit 0 ;;
  build) ;;
  *) exit 0 ;;
esac
echo build >>"$T_LOG/builds"
for (( i = 0; i < 600; i++ )); do
  at=$(wc -l <"$T_LOG/flocks"); in=$(wc -l <"$T_LOG/builds")
  (( at >= T_N || in >= T_N )) && break
  sleep 0.05
done
if [[ -n "${T_HOLD:-}" ]]; then
  for (( i = 0; i < 1200; i++ )); do [[ -e "$T_HOLD" ]] && break; sleep 0.05; done
fi
if [[ -n "${T_STRAY:-}" ]]; then sleep 300 >/dev/null 2>&1 & echo $! >"$T_STRAY"; fi
while (( $# )); do
  case "$1" in -o) out="$2"; shift ;; *main.commit=*) c="${1#*main.commit=}"; c="${c%% *}" ;; esac
  shift
done
printf '#!/bin/sh\n# commit=%s\n' "$c" >"$out" && chmod +x "$out"
EOS
cat >"$T/stub/flock" <<EOS
#!/usr/bin/env bash
echo flock >>"\$T_LOG/flocks"
exec "$(command -v flock)" "\$@"
EOS
chmod +x "$T/stub/go" "$T/stub/flock"

LIB="${SPL_CNF_LIB:-$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh}"
DEPLOY_LIB="${SPL_BOX_DEPLOY_LIB:-$PROJ_ROOT/src/bash/run/spl-box-deploy.func.sh}"
# CONTROL: the funcs file with the build step of before SPL-8327.
OLD="$T/old-lib.sh"
cat "$LIB" - >"$OLD" <<'EOS'
spl_host_spool() {
  local build="$APP_PATH/$SPL_ORG_APP-api/src/bash/build.sh" verdict
  SPL_SPOOL="$SPL_STATE_DIR/bin/spool"
  verdict="$(spl_host_spool_verdict "$SPL_SPOOL")"
  case "${verdict%% *}" in keep | refuse) return 0 ;; esac
  mkdir -p "$SPL_STATE_DIR/bin" || return 1
  ( tmp="$SPL_SPOOL.build.$BASHPID"
    bash "$build" "$tmp" >/dev/null && mv -f "$tmp" "$SPL_SPOOL" ) || return 1
  printf '%s %s\n' "$(git -C "$APP_PATH" rev-parse HEAD)" clean >"$SPL_SPOOL.src"
}
EOS

# call <lib> <callers the build waits for> -> one spl_host_spool call; prints
# the commit of the binary the caller is left with.
call() {
  env PATH="${T_PATH:-$T/stub:$PATH}" PROJ_PATH="$A/csi-spl-orc" APP_PATH="$A" SPL_ORG_APP=csi-spl \
    SPL_STATE_DIR="$S" T_LOG="$T" T_N="$2" LIB="$1" "$BASH" -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$LIB"
    spl_host_spool || exit 1
    sed -n "s/^# commit=//p" "$SPL_SPOOL"'
}
# deploy -> do_spl_box_deploy install, DRY_RUN=0, with the real binary step and
# the real spl_host_spool; its other steps (prerequisites, crons, pool) stubbed.
deploy() {
  env PATH="$T/stub:$PATH" PROJ_PATH="$A/csi-spl-orc" APP_PATH="$A" SPL_ORG_APP=csi-spl ENV=dev USER=tester \
    SPL_STATE_DIR="$S" SPOOL_ROOT="$T/spool" T_LOG="$T" T_N=0 LIB="$LIB" DEPLOY_LIB="$DEPLOY_LIB" \
    BOX_DEPLOY_CMD=install DRY_RUN=0 BOX_DEPLOY_CRONTAB=true "$BASH" -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$LIB"; source "$DEPLOY_LIB"
    spl_require_cloud_env() { :; }; spl_desk_box_default() { echo box; }
    box_deploy_prereqs() { :; }; box_deploy_run_installers() { :; }
    box_deploy_keep_lines() { :; }; box_deploy_pool() { :; }
    do_spl_box_deploy'
}
reset() { : >"$T/builds"; : >"$T/flocks"; }
builds() { wc -l <"$T/builds" | tr -d ' '; }
commit() { echo "// $1" >>"$M/main.go"; g "$A" commit -qam "$1"; HEAD="$(git -C "$A" rev-parse HEAD)"; }
storm() { # <lib>: N callers at once; GOT = how many returned 0 with HEAD's binary
  local i pids=() ok=0
  reset
  for (( i = 0; i < N; i++ )); do call "$1" "$N" >"$T/out.$i" 2>&1 & pids+=($!); done
  for (( i = 0; i < N; i++ )); do
    wait "${pids[i]}" && [[ "$(cat "$T/out.$i")" == "$HEAD" ]] && ok=$((ok + 1))
  done
  GOT=$ok
}

# --- 1. an outdated binary ------------------------------------------------------
commit first
reset; call "$LIB" 0 >/dev/null
eq "1 fixture: the first call builds" 1 "$(builds)"
commit two
storm "$OLD"
eq "1 CONTROL the previous function: $N callers, $N go builds" "$N" "$(builds)"
commit three
storm "$LIB"
eq "1 $N callers, one go build" 1 "$(builds)"
eq "1 …and every caller gets the new binary, with nothing else printed" "$N" "$GOT"
eq "1 …stamped clean from HEAD" "$HEAD clean" "$(cat "$B.src")"
eq "1 …no build tmp is left" "" "$(compgen -G "$B.build.*")"

# --- 2. no binary yet -------------------------------------------------------------
rm -f "$B" "$B.src"
storm "$LIB"
eq "2 no binary: $N callers, one go build" 1 "$(builds)"
eq "2 …and every caller gets it" "$N" "$GOT"

# --- 3. the lock is held past the wait --------------------------------------------
old="$HEAD"
commit four
exec 8>>"$B.lock"; flock 8
export SPL_SPOOL_BUILD_WAIT=0
reset; out="$(call "$LIB" 0 2>"$T/err")"; rc=$?
eq "3 the wait ran out: the call succeeds on the old binary" "0 $old" "$rc $out"
eq "3 …builds nothing" 0 "$(builds)"
grep -q '^WARN another build of .* using the old binary' "$T/err" && pass "3 …and WARNs on stderr" || fail "3 no WARN: $(cat "$T/err")"
out="$(SPL_SPOOL_REBUILD=1 call "$LIB" 0 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == "FATAL another build"* ]] && pass "3 SPL_SPOOL_REBUILD=1 is not answered with the old binary" || fail "3 REBUILD rc=$rc $out"
mv "$B" "$T/kept"
out="$(call "$LIB" 0 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == "FATAL another build"* ]] && pass "3 no binary at all: FATAL" || fail "3 no binary rc=$rc $out"
mv "$T/kept" "$B"
unset SPL_SPOOL_BUILD_WAIT
exec 8>&-

# --- 3b. a build that outlasts the wait: what box deploy reports --------------------
reset
T_HOLD="$T/release" call "$LIB" 0 >"$T/holder" 2>&1 & bg=$!
wait_event 60 test -s "$T/builds" || fail "3b fixture: the holding build did not start"
out="$(BOX_DEPLOY_STALE_FILE="$T/stale" SPL_SPOOL_BUILD_WAIT=1 deploy 2>&1)"; rc=$?
eq "3b fixture: the deploy ran through and the old binary is still there" "0 $old" "$rc $(sed -n 's/^# commit=//p' "$B")"
grep -q '^OK' <<<"$out" && fail "3b OK for a binary known to be old: $(grep '^OK' <<<"$out")" || pass "3b no OK line for the old binary"
grep -q "^STALE binary: $B " <<<"$out" && pass "3b …it says STALE binary" || fail "3b no STALE line: $out"
grep -q '^WARN box deploy install done .* STALE' <<<"$out" && pass "3b …and the last line says so too" || fail "3b last line: $out"
grep -qE '^(DONE changed|SAME nothing changed): ' <<<"$out" && pass "3b …and prints the changed / nothing-changed summary" || fail "3b no summary: $out"
[[ -s "$T/stale" ]] && pass "3b …and writes the reason to BOX_DEPLOY_STALE_FILE ($(cat "$T/stale"))" || fail "3b BOX_DEPLOY_STALE_FILE is empty"
touch "$T/release"; wait "$bg"; bg=""
eq "3b fixture: the holding build then installed the new binary" "$HEAD" "$(cat "$T/holder")"
out="$(BOX_DEPLOY_STALE_FILE="$T/stale" SPL_SPOOL_STALE=inherited deploy 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx "OK binary: $B" <<<"$out" && grep -q '^OK box deploy install done' <<<"$out" && ! grep -q STALE <<<"$out" &&
  pass "3b CONTROL the build ended: OK binary, no STALE" || fail "3b CONTROL rc=$rc $out"
[[ -f "$T/stale" && ! -s "$T/stale" ]] && pass "3b CONTROL BOX_DEPLOY_STALE_FILE is empty" || fail "3b CONTROL marker: $(cat "$T/stale" 2>&1)"
commit four-b

# --- 4. no flock on the host --------------------------------------------------------
# The tools come from the system dirs, never from the caller's PATH: a wrapper
# first on it (an agent's rm guard) linked here finds no real rm (SPL-9347).
for c in "$T/stub/go" $(for x in awk bash cat cut date dirname env git grep hostname id mkdir mv printf rm sed sha256sum sleep wc chmod; do PATH=/usr/local/bin:/usr/bin:/bin type -P "$x"; done); do
  [[ "$c" == /* ]] && ln -sf "$c" "$T/noflock/"
done
reset; out="$(T_PATH="$T/noflock" call "$LIB" 0 2>&1)"; rc=$?
eq "4 no flock: it still builds" "0 $HEAD 1" "$rc $out $(builds)"

# --- 5. a stray process of the build does not hold the lock ---------------------------
commit five
reset; T_STRAY="$T/stray" call "$LIB" 0 >/dev/null 2>&1
bg="$(cat "$T/stray" 2>/dev/null)"
[[ -n "$bg" ]] && ! pid_gone "$bg" && pass "5 fixture: the stray is alive" || fail "5 fixture: no stray"
flock -n "$B.lock" true && pass "5 the lock is free again" || fail "5 the stray holds the lock"

echo "--- $fails failure(s)"
[[ "$fails" -eq 0 ]]
