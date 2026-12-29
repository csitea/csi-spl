#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for rel-13: the daily box OS check (SPL-7330, spec 071).
# Tests do_box_os_daily_check against a fake csi-spl-iac and csi-spl-orc
# (their ./run prints canned check output) and temp state dirs; the live box
# is never read and nothing is applied.
#   1. drift rc 0 + 6 seat passes -> OK, exit 0, no note planned
#   2. drift lines + a seat fail -> DRIFT, exit 1, one finding line each
#   3. DRY_RUN=1 -> the note is planned, not sent, no stamp
#   4. DRY_RUN=0 -> one note to the orchestrator on task box-os-check, stamp
#   5. the same findings again -> throttled, no second note
#   6. other findings -> a new note
#   7. the same findings after the throttle -> a note again
#   8. OK with DRY_RUN=0 -> the stamp is removed
#   9. drift rc 1 (no BOX_CLASS) -> ERROR naming the reason, exit 1
#  10. a seat check with fewer than 6 rows -> ERROR (not measured)
#  11. a failed send -> no stamp, so the next run sends again
#  12. read only: the two checks are the only actions run, each once, and
#      no apply action is run
#  13. red control: a drift line the fake prints is not dropped
#  14. SPL-8481: a shallow tree -> DRIFT, a `WARN shallow <path>` line, exit 1;
#      a full one -> OK; red control: the shallow fixture reads shallow
#  15. SPL-8481: a path git cannot read -> ERROR (not measured)
#  16. SPL-8481: the default trees: the shared checkout, its -desk-cron
#      sibling and the crontab's self-updating checkouts, each once, in both
#      line forms: the new `cd <dir> && d="$(git rev-parse ...)" && flock`
#      (SPL-8698) and the old `cd <dir> && flock`
#  17. SPL-9839: a failure mark of do_spl_box_programs_build -> DRIFT, one
#      `WARN program <why>` line, exit 1; red control: no mark -> OK
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-os-daily-check.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# a fake module: ./run -a <action> logs the action and prints $T/<action>.out, exits $T/<action>.rc
for m in iac orc; do
  mkdir -p "$T/$m"
  cat >"$T/$m/run" <<'EOF'
#!/bin/bash
echo "$2 BOXES=${BOX_SEAT_CHECK_BOXES:-} PROJ_PATH=${PROJ_PATH:-unset}" >>"$FAKE_LOG"
cat "$FAKE_DIR/$2.out" 2>/dev/null
exit "$(cat "$FAKE_DIR/$2.rc" 2>/dev/null || echo 0)"
EOF
  chmod +x "$T/$m/run"
done
cat >"$T/send" <<'EOF'
#!/bin/bash
echo "SEND $*" >>"$SEND_LOG"
exit "${SEND_RC:-0}"
EOF
chmod +x "$T/send"

seat_rows() { # <hidepid verdict> <ptrace verdict>
  printf 'box=local check=hidepid verdict=%s detail=hidepid=%s\n' "$1" "$([[ $1 == pass ]] && echo 2 || echo unset)"
  printf 'box=local check=ptrace verdict=%s detail=ptrace_scope=%s\n' "$2" "$([[ $2 == pass ]] && echo 2 || echo 0)"
  printf 'box=local check=%s verdict=pass detail=x\n' suid_dumpable core_pattern swap tmpfs
}
set_drift() { printf '%s\n' "$2" >"$T/do_box_os_drift.out"; echo "$1" >"$T/do_box_os_drift.rc"; }
set_seat() { seat_rows "$1" "$2" >"$T/do_spl_box_seat_check.out"; echo "$3" >"$T/do_spl_box_seat_check.rc"; }

# git fixtures (SPL-8481): a full repo, and a --depth 1 clone of it
gq() { git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=master -c protocol.file.allow=always "$@"; }
gq init -q "$T/full" && gq -C "$T/full" commit -q --allow-empty -m c1 && gq -C "$T/full" commit -q --allow-empty -m c2
gq clone -q --depth 1 "file://$T/full" "$T/shallow" 2>/dev/null

STATE="$T/state"; STAMP="$STATE/last-alert.stamp"
export FAKE_DIR="$T" FAKE_LOG="$T/fake.log" SEND_LOG="$T/send.log"
run_check() { # [VAR=val ...]
  env BOX_OS_CHECK_IAC="$T/iac" BOX_OS_CHECK_ORC="$T/orc" BOX_OS_CHECK_STATE_DIR="$STATE" \
    BOX_OS_CHECK_SEND_CMD="$T/send" BOX_OS_CHECK_ALERT_FROM=c-001 SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=testbox \
    BOX_OS_CHECK_GIT_TREES="$T/full" BOX_OS_CHECK_PROGRAMS_DIR="$T/programs" PROJ_PATH="$UTL_ROOT" "$@" bash -c 'source "$1"; do_box_os_daily_check' _ "$FUNC_SH" 2>&1
}
sends() { [[ -f "$SEND_LOG" ]] && grep -c '^SEND ' "$SEND_LOG" || echo 0; }

OKD=$'ok file /etc/x (a.conf)\nok sysctl k.v want=1 have=1'
DRIFT1=$'ok file /etc/x (a.conf)\ndrift sysctl kernel.yama.ptrace_scope want=2 have=0\nmissing file /etc/sysctl.d/60-spl-hardening.conf (sysctl-hardening.conf)'

# 1
set_drift 0 "$OKD"; set_seat pass pass 0
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 0 ]] && grep -q 'box-os OK drift=0 seat_fail=0 errors=0' <<<"$out" && ! grep -q PLAN <<<"$out" \
  && pass "1. clean baseline + 6 passes -> OK, exit 0, no note" || fail "1. OK (rc $rc: $out)"

# 2 + 3
set_drift 3 "$DRIFT1"; set_seat fail pass 1
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os DRIFT drift=2 seat_fail=1 errors=0' <<<"$out" \
  && grep -qx 'drift sysctl kernel.yama.ptrace_scope want=2 have=0' <<<"$out" \
  && grep -qx 'missing file /etc/sysctl.d/60-spl-hardening.conf (sysctl-hardening.conf)' <<<"$out" \
  && grep -qx 'seat hidepid hidepid=unset' <<<"$out" && ! grep -q '^ok ' <<<"$out" \
  && pass "2. drift + seat fail -> DRIFT, exit 1, one line per finding" || fail "2. DRIFT (rc $rc: $out)"
grep -q 'PLAN note to orchestrator on task box-os-check' <<<"$out" && [[ "$(sends)" == 0 && ! -f "$STAMP" ]] \
  && pass "3. DRY_RUN=1 plans the note, sends none, no stamp" || fail "3. dry run (sends $(sends): $out)"

# 4
out="$(run_check DRY_RUN=0)"; rc=$?
[[ "$rc" == 1 && "$(sends)" == 1 && -f "$STAMP" ]] && grep -q -- '--from c-001 --to orchestrator --kind note --task box-os-check --no-poke' "$SEND_LOG" \
  && grep -q 'box-os DRIFT on testbox: 3 finding(s)' "$SEND_LOG" && grep -q 'do_box_os_apply (dry run)' "$SEND_LOG" \
  && pass "4. DRY_RUN=0 sends one note to the orchestrator and stamps it" || fail "4. send (rc $rc, sends $(sends): $out)"

# 5
out="$(run_check DRY_RUN=0)"
[[ "$(sends)" == 1 ]] && grep -q 'throttled' <<<"$out" && pass "5. the same findings again -> throttled" || fail "5. throttle (sends $(sends): $out)"

# 6
set_seat fail fail 1
out="$(run_check DRY_RUN=0)"
[[ "$(sends)" == 2 ]] && grep -q 'seat ptrace ptrace_scope=0' "$SEND_LOG" && pass "6. other findings -> a new note" || fail "6. new set (sends $(sends): $out)"

# 7
read -r sum at <"$STAMP"
out="$(run_check DRY_RUN=0 BOX_OS_CHECK_NOW=$((at + 604800)))"
[[ "$(sends)" == 3 ]] && pass "7. the same findings after the 7-day throttle -> a note again" || fail "7. after throttle (sends $(sends): $out)"

# 8
set_drift 0 "$OKD"; set_seat pass pass 0
out="$(run_check DRY_RUN=0)"; rc=$?
[[ "$rc" == 0 && ! -f "$STAMP" && "$(sends)" == 3 ]] && pass "8. OK with DRY_RUN=0 removes the stamp" || fail "8. clear (rc $rc: $out)"

# 9
set_drift 1 'ERROR: BOX_CLASS must be set (env or <box config>)'
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os ERROR drift=0 seat_fail=0 errors=1' <<<"$out" \
  && grep -qx 'error do_box_os_drift rc=1: ERROR: BOX_CLASS must be set (env or <box config>)' <<<"$out" \
  && pass "9. drift rc 1 -> ERROR naming the reason" || fail "9. error (rc $rc: $out)"

# 10
set_drift 0 "$OKD"; printf 'box=local check=reach verdict=fail detail=unreachable\nFAIL 1 of 1 box(es)\n' >"$T/do_spl_box_seat_check.out"
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os ERROR' <<<"$out" && grep -q '^error do_spl_box_seat_check rc=0: FAIL 1 of 1' <<<"$out" \
  && pass "10. a seat check with fewer than 6 rows -> ERROR, not measured" || fail "10. seat incomplete (rc $rc: $out)"

# 11
rm -f "$STAMP"; set_seat fail pass 1
out="$(SEND_RC=1 run_check DRY_RUN=0)"
[[ ! -f "$STAMP" ]] && grep -q 'failed' <<<"$out" && pass "11. a failed send leaves no stamp" || fail "11. failed send ($out)"

# 12
: >"$FAKE_LOG"; run_check DRY_RUN=1 >/dev/null
[[ "$(cut -d' ' -f1 "$FAKE_LOG" | sort | tr '\n' ' ')" == "do_box_os_drift do_spl_box_seat_check " ]] \
  && grep -q '^do_spl_box_seat_check BOXES=local PROJ_PATH=unset$' "$FAKE_LOG" \
  && pass "12. read only: the two checks once each (seat on this box only), no apply" || fail "12. actions ($(cat "$FAKE_LOG"))"

# 13 red control: the finding filter must keep a drift line
set_drift 3 'drift mode ${BOX_OS_GATE_DIR} want=2770 have=0755 x:y'; set_seat pass pass 0
out="$(run_check DRY_RUN=1)"
grep -qx 'drift mode ${BOX_OS_GATE_DIR} want=2770 have=0755 x:y' <<<"$out" && grep -q 'box-os DRIFT drift=1' <<<"$out" \
  && pass "13. red control: a mode drift line (a token path) is reported as written" || fail "13. mode drift ($out)"

# 14. a shallow tree is a WARN finding naming the path; a full one is OK
rm -f "$STAMP"; set_drift 0 "$OKD"; set_seat pass pass 0
[[ "$(git -C "$T/shallow" rev-parse --is-shallow-repository)" == true && "$(git -C "$T/full" rev-parse --is-shallow-repository)" == false ]] \
  && pass "14. control: the --depth 1 fixture reads shallow, its origin full" || fail "14. control: the fixtures"
out="$(run_check DRY_RUN=1 BOX_OS_CHECK_GIT_TREES="$T/full $T/shallow")"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os DRIFT drift=0 seat_fail=0 errors=0 shallow=1' <<<"$out" \
  && grep -q "^WARN shallow $T/shallow: a shallow clone" <<<"$out" && grep -q "git -C $T/shallow fetch --unshallow origin" <<<"$out" \
  && ! grep -q "WARN shallow $T/full" <<<"$out" && grep -q 'PLAN note to orchestrator' <<<"$out" \
  && pass "14. a shallow tree -> DRIFT, one WARN line naming it, the note planned" || fail "14. shallow (rc $rc: $out)"
out="$(run_check DRY_RUN=1 BOX_OS_CHECK_GIT_TREES="$T/full")"; rc=$?
[[ "$rc" == 0 ]] && grep -q 'box-os OK drift=0 seat_fail=0 errors=0 shallow=0' <<<"$out" && ! grep -q WARN <<<"$out" \
  && pass "14. a full tree -> OK, exit 0" || fail "14. full (rc $rc: $out)"

# 15. a path git cannot read is an error, never a silent pass
out="$(run_check DRY_RUN=1 BOX_OS_CHECK_GIT_TREES="$T/nope")"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os ERROR' <<<"$out" && grep -qx "error shallow check: git cannot read $T/nope" <<<"$out" \
  && pass "15. an unreadable tree -> ERROR naming it" || fail "15. unreadable (rc $rc: $out)"

# 16. the default trees, each once (a stub crontab; the shared checkout is the fixture's)
mkdir -p "$T/bin" "$T/full-desk-cron"
{
  echo '#!/bin/sh'
  echo "echo '*/5 * * * * cd $T/dcnew && d=\"\$(git rev-parse --absolute-git-dir)\" && flock -w 300 \"\$d/desk-cron-checkout.lock\" bash -c x \"\$d\"; y # csi-spl:n'"
  echo "echo '*/5 * * * * cd $T/dc && flock -w 300 \"\$(git rev-parse --absolute-git-dir)/desk-cron-checkout.lock\" sh -c x; y # csi-spl:a'"
  echo "echo '*/5 * * * * cd $T/full-desk-cron && flock -w 300 \"\$(git rev-parse --absolute-git-dir)/desk-cron-checkout.lock\" sh -c x; y # csi-spl:b'"
  echo "echo '# */5 * * * * cd $T/commented && flock -w 300 \"x/desk-cron-checkout.lock\" # csi-spl:c'"
  echo "echo '* * * * * cd $T/other && ./run -a x # csi-spl:d'"
} >"$T/bin/crontab"
chmod +x "$T/bin/crontab"
got="$(env -u BOX_OS_CHECK_GIT_TREES PATH="$T/bin:$PATH" bash -c 'source "$1"; box_os_check_git_trees "$2"' _ "$FUNC_SH" "$T/full")"
want="$(printf '%s\n' "$T/full" "$T/full-desk-cron" "$T/dcnew" "$T/dc")"
[[ "$got" == "$want" ]] && pass "16. default: shared checkout, its -desk-cron, the crontab trees, each once" || fail "16. default trees: [$got]"
grep -qx "$T/dcnew" <<<"$got" && pass "16. a new-form line (cd && d=... && flock) is among the trees" || fail "16. new-form tree $T/dcnew missing: [$got]"
grep -qx "$T/dc" <<<"$got" && pass "16. an old-form line (cd && flock) is among the trees" || fail "16. old-form tree $T/dc missing: [$got]"
got="$(BOX_OS_CHECK_GIT_TREES='' PATH="$T/bin:$PATH" bash -c 'source "$1"; box_os_check_git_trees "$2"' _ "$FUNC_SH" "$T/full")"
[[ -z "$got" ]] && pass "16. set empty: no tree" || fail "16. empty: [$got]"

# 17. SPL-9839: a program build that failed is a finding until it works again
rm -f "$STAMP"; set_drift 0 "$OKD"; set_seat pass pass 0; mkdir -p "$T/programs"
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 0 ]] && grep -q 'box-os OK .* build_fail=0$' <<<"$out" \
  && pass "17. red control: no failure mark -> OK, build_fail=0" || fail "17. no mark (rc $rc: $out)"
printf '%s\n' 1700000000 'ab cd' 'the build of spool failed in /x' >"$T/programs/spool.x.failed"
out="$(run_check DRY_RUN=1)"; rc=$?
[[ "$rc" == 1 ]] && grep -q 'box-os DRIFT .* build_fail=1$' <<<"$out" \
  && [[ "$(grep -cx 'WARN program the build of spool failed in /x' <<<"$out")" == 1 ]] \
  && pass "17. a failure mark -> DRIFT, one WARN program line" || fail "17. mark (rc $rc: $out)"
echo "box-os-daily-check: ${fails} failure(s)"
[[ "$fails" -eq 0 ]]
