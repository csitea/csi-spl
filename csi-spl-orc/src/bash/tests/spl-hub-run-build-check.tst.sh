#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_hub_run_build_check (SPL-8112), its verdict logic on a fake
# /proc and fake shas: no real process, no real binary. A throwaway repo holds
# old <- fix <- new; each fake binary carries its commit on a "# commit=" line,
# read back by a HUB_RUN_BINREV stub.
#   1. a mixed box: OK (past the fix), OK (the fix itself), OLD, UNREADABLE
#      (no commit), UNREADABLE (a commit this checkout does not know); a spool
#      that is not hub-run and a non-spool process whose args say hub-run are
#      not counted, nor a spool whose message body holds " hub-run" (only an
#      argument that is exactly hub-run counts); the summary line; rc 1
#   2. every hub-run OK -> rc 0 (control of 1)
#   3. HUB_RUN_PIDS limits the check to those pids
#   4. no hub-run process -> rc 1, "nothing proven"
#   5. a SHA the checkout cannot resolve -> FATAL, rc 1
#   6. a gone pid in HUB_RUN_PIDS -> UNREADABLE
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX
export IN_ORC_RUN="spl-hub-run-build-check"

A="$T/app"; mkdir -p "$A"
g() { git -c user.name=t -c user.email=t@example.com -C "$A" "$@"; }
g init -q
for c in old fix new; do echo "$c" >"$A/f"; g add f; g commit -qm "$c"; done
NEW="$(g rev-parse HEAD)"; FIX="$(g rev-parse HEAD~1)"; OLD="$(g rev-parse HEAD~2)"
STRANGER=1111111111111111111111111111111111111111
printf '#!/bin/sh\nsed -n "s/^# commit=//p" "$1"\n' >"$T/binrev"; chmod +x "$T/binrev"

# mkp <proc> <pid> <comm> <cmdline, | for NUL> <tenant|-> <commit|->
mkp() {
  local d="$1/$2"; mkdir -p "$d"
  printf '%s\n' "$3" >"$d/comm"
  printf '%s' "$4" | tr '|' '\0' >"$d/cmdline"
  if [[ "$5" == - ]]; then printf 'HOME=/x\0' >"$d/environ"; else printf 'HOME=/x\0SPOOL_TENANT=%s\0PATH=/bin\0' "$5" >"$d/environ"; fi
  if [[ "$6" == - ]]; then printf '#!/bin/sh\n' >"$d/exe"; else printf '#!/bin/sh\n# commit=%s\n' "$6" >"$d/exe"; fi
}
check() {
  SNIPPET='do_spl_hub_run_build_check' in_orc APP_PATH="$A" HUB_RUN_BINREV="$T/binrev" "$@" 2>&1
}

# 1. a mixed box
P="$T/proc1"
mkp "$P" 101 spool 'spool|hub-run|' t1 "$NEW"
mkp "$P" 102 spool 'spool|hub-run|' t2 "$FIX"
mkp "$P" 103 spool 'spool|hub-run|' t3 "$OLD"
mkp "$P" 104 spool '/usr/bin/spool|hub-run|' - -
mkp "$P" 105 spool 'spool|hub-run|' t5 "$STRANGER"
mkp "$P" 106 spool 'spool|recv|--as|c-1|' t6 "$OLD"
mkp "$P" 107 bash 'bash|-c|spool hub-run' t7 "$OLD"
mkp "$P" 108 spool 'spool|send|--body|x hub-run y|' t8 "$OLD"
out="$(check SHA="$FIX" HUB_RUN_PROC="$P")"; rc=$?
grep -qx "OK pid=101 workspace=t1 sha=$NEW" <<<"$out" && pass "1. a build past the fix is OK" || fail "1. past ($out)"
grep -qx "OK pid=102 workspace=t2 sha=$FIX" <<<"$out" && pass "1. the fix itself is OK" || fail "1. equal ($out)"
grep -qx "OLD pid=103 workspace=t3 sha=$OLD" <<<"$out" && pass "1. a build before the fix is OLD" || fail "1. old ($out)"
grep -qx "UNREADABLE pid=104 workspace=? sha=none" <<<"$out" && pass "1. no commit, no tenant: UNREADABLE workspace=?" || fail "1. none ($out)"
grep -qx "UNREADABLE pid=105 workspace=t5 sha=$STRANGER" <<<"$out" && pass "1. a commit the checkout does not know: UNREADABLE" || fail "1. stranger ($out)"
! grep -qE 'pid=10[678] ' <<<"$out" && pass "1. a spool that is not hub-run, a bash naming hub-run and a body holding ' hub-run' are not counted" || fail "1. filter ($out)"
grep -qx "n=5 ok=2 old=1 unreadable=2" <<<"$out" && pass "1. the summary line" || fail "1. summary ($out)"
[[ "$rc" -eq 1 ]] && pass "1. not all OK: rc 1" || fail "1. rc $rc"

# 2. control: every hub-run OK
P="$T/proc2"
mkp "$P" 201 spool 'spool|hub-run|' t1 "$NEW"
mkp "$P" 202 spool 'spool|hub-run|' t2 "$FIX"
mkp "$P" 203 spool 'spool|recv|' t3 "$OLD"
out="$(check SHA="$FIX" HUB_RUN_PROC="$P")"; rc=$?
[[ "$rc" -eq 0 ]] && grep -qx "n=2 ok=2 old=0 unreadable=0" <<<"$out" && pass "2. every hub-run OK: rc 0" || fail "2. all ok (rc $rc: $out)"
out="$(check SHA="$NEW" HUB_RUN_PROC="$P")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -qx "OLD pid=202 workspace=t2 sha=$FIX" <<<"$out" && pass "2. control: a later SHA turns the fix build OLD" || fail "2. control (rc $rc: $out)"

# 3. HUB_RUN_PIDS
out="$(check SHA="$FIX" HUB_RUN_PROC="$T/proc1" HUB_RUN_PIDS="101 103")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -qx "n=2 ok=1 old=1 unreadable=0" <<<"$out" && ! grep -q 'pid=102' <<<"$out" \
  && pass "3. HUB_RUN_PIDS checks only those pids" || fail "3. pids (rc $rc: $out)"
out="$(check SHA="$FIX" HUB_RUN_PROC="$T/proc1" HUB_RUN_PIDS="101 x")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "FATAL bad pid in HUB_RUN_PIDS: 'x'" <<<"$out" && pass "3. a bad pid is refused" || fail "3. bad pid (rc $rc: $out)"

# 4. no hub-run at all
P="$T/proc4"; mkp "$P" 401 spool 'spool|recv|' t1 "$NEW"
out="$(check SHA="$FIX" HUB_RUN_PROC="$P")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -qx "n=0 ok=0 old=0 unreadable=0" <<<"$out" && grep -q 'nothing proven' <<<"$out" \
  && pass "4. no hub-run: rc 1, nothing proven" || fail "4. none (rc $rc: $out)"

# 5. an unknown SHA
out="$(check SHA=deadbeefnope HUB_RUN_PROC="$T/proc2")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -q "FATAL SHA 'deadbeefnope' is not a commit" <<<"$out" && ! grep -q '^OK ' <<<"$out" \
  && pass "5. an unknown SHA is FATAL before any verdict" || fail "5. sha (rc $rc: $out)"

# 6. a gone pid
out="$(check SHA="$FIX" HUB_RUN_PROC="$T/proc2" HUB_RUN_PIDS="999")"; rc=$?
[[ "$rc" -eq 1 ]] && grep -qx "UNREADABLE pid=999 workspace=? sha=none" <<<"$out" && pass "6. a gone pid is UNREADABLE" || fail "6. gone (rc $rc: $out)"

echo "fails=$fails"
[[ "$fails" -eq 0 ]]
