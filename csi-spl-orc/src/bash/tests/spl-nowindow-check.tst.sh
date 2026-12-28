#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the two-hour no-window check of a box (SPL-9847, spec 058 section
#          12, slice 1). A fake /proc, stubbed tmux panes, a stubbed close and
#          save; no tmux server, no real process, nothing stopped.
#   1. an agent without a window is named; one in a window is not; one whose
#      window was renamed but runs under its pane is not; a rotation (two
#      processes, one in a window) is not; role seats, desk services and a
#      process with no id are not
#   2. a dry run stops nothing, NOWIN_MODE=enforce included
#   3. a process gone at the second look is not named, and not closed
#   4. enforce: the existing close, once, with --agent <id> --retire
#   5. unpushed work stops the close: the close's rc 6 saves the work, asks
#      again, and a second refusal leaves the agent KEPT (rc 1)
#   6. saved, then closed; a save that fails is never followed by a close
#   7. tmux not read: nothing decided (rc 2); the timer line is in code
# RED CONTROL: on master the file under test does not exist.
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d) || exit 1
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/spool"

# the close: logs its argv, its rc is the next line of close.rc (0 when none)
cat >"$T/close" <<'STUB'
#!/usr/bin/env bash
echo "close $*" >>"$CALLS"
rc="$(sed -n 1p "$CLOSE_RC" 2>/dev/null)"; sed -i 1d "$CLOSE_RC" 2>/dev/null
exit "${rc:-0}"
STUB
cat >"$T/save" <<'STUB'
#!/usr/bin/env bash
echo "save ID=$ID DRY_RUN=$DRY_RUN $*" >>"$CALLS"
exit "${SAVE_RC:-0}"
STUB
# the pane pids: on the second look GONE_PID's process ends
cat >"$T/panepids" <<'STUB'
#!/usr/bin/env bash
n=$(( $(cat "$LOOKS" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$LOOKS"
[[ "$n" -ge 2 && -n "${GONE_PID:-}" ]] && rm -rf "${LANE_PROC_ROOT:?}/$GONE_PID"
cat "$PANEPIDS"
STUB
chmod +x "$T/close" "$T/save" "$T/panepids"

# proc PID PPID ARGV...: a fake process; the window list and pane pids are
# panes/panepids.txt ("<pane pid> <window name>")
P="$T/proc"
world() { rm -rf "$P" "$T/looks"; mkdir -p "$P/1"; : >"$P/1/cmdline"; : >"$T/panepids.txt"; : >"$T/calls"; : >"$T/close.rc"; }
proc() { local pid="$1" ppid="$2"; shift 2; mkdir -p "$P/$pid"; printf 'PPid:\t%s\n' "$ppid" >"$P/$pid/status"
  printf 'X=1\0' >"$P/$pid/environ"; printf '%s\0' "$@" >"$P/$pid/cmdline"; }
pane() { echo "$1 $2" >>"$T/panepids.txt"; }
check() {
  env SPOOL_ROOT="$T/spool" SPOOL_TEST=1 LANE_BOX=box-a LANE_FLEET=main LANE_ENV=prd LEASE_ENV=prd \
    LANE_PANES_CMD="awk {print\"0\",\$2} $T/panepids.txt" LANE_PANE_PIDS_CMD="$T/panepids" PANEPIDS="$T/panepids.txt" \
    LOOKS="$T/looks" LANE_PROC_ROOT="$P" CALLS="$T/calls" CLOSE_RC="$T/close.rc" \
    NOWIN_CLOSE_CMD="$T/close" NOWIN_SAVE_CMD="$T/save" NOWIN_LOOK_GAP_S=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    PROJ_PATH="'"$PROJ_ROOT"'"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-nowindow-check.func.sh" || exit 9
    do_spl_nowindow_check' >"$T/out" 2>"$T/err"
  echo $?
}
has() { grep -qE "$1" "$T/out"; }
calls() { grep -c "^$1" "$T/calls" 2>/dev/null || true; }

# 1. who is named
world
pane 500 "c-101 lane title"; proc 501 500 claude --name c-101@box-a
proc 502 1 claude --name c-102@box-a
pane 600 "build"; proc 601 600 bash; proc 602 601 claude --name c-103@box-a
pane 700 "c-104"; proc 701 700 claude --name c-104@box-a; proc 702 1 claude --name c-104@box-a
proc 801 1 claude --name c-002@box-a
proc 802 1 claude --name c-684@box-a
proc 803 1 claude
rc="$(check)"
[[ "$rc" == 0 ]] && has '^PLAN c-102 pid 502 runs with no tmux window' && [[ "$(grep -c '^PLAN' "$T/out")" == 1 ]] &&
  pass "1. only the agent with no window is named (window, renamed window, rotation, role seat, desk service, no id: not)" ||
  fail "1. rc=$rc $(cat "$T/out" "$T/err")"

# 2. a dry run stops nothing
world; proc 502 1 claude --name c-102@box-a
rc="$(check NOWIN_MODE=enforce DRY_RUN=1)"
[[ "$rc" == 0 ]] && has '^PLAN c-102' && [[ ! -s "$T/calls" ]] &&
  pass "2. a dry run with NOWIN_MODE=enforce names the agent and calls no close and no save" || fail "2. rc=$rc $(cat "$T/out" "$T/calls")"
rc="$(check DRY_RUN=0)"
[[ "$rc" == 0 ]] && has '^PLAN c-102' && [[ ! -s "$T/calls" ]] &&
  pass "2. DRY_RUN=0 without NOWIN_MODE=enforce reports only" || fail "2b. rc=$rc $(cat "$T/out" "$T/calls")"

# 3. gone at the second look
world; proc 502 1 claude --name c-102@box-a
rc="$(check NOWIN_MODE=enforce DRY_RUN=0 GONE_PID=502)"
[[ "$rc" == 0 ]] && has '^GONE c-102 pid 502' && ! has '^(PLAN|CLOSED|KEPT)' && [[ ! -s "$T/calls" ]] &&
  pass "3. a process gone at the second look is not named and not closed" || fail "3. rc=$rc $(cat "$T/out" "$T/calls" "$T/err")"

# 4. enforce: the existing close, once
world; proc 502 1 claude --name c-102@box-a
rc="$(check NOWIN_MODE=enforce DRY_RUN=0)"
[[ "$rc" == 0 ]] && has '^CLOSED c-102 pid 502' && [[ "$(cat "$T/calls")" == "close --agent c-102 --retire" ]] &&
  pass "4. enforce closes with tmux-close-window.sh --agent c-102 --retire, once" || fail "4. rc=$rc $(cat "$T/out" "$T/calls")"

# 5. unpushed work stops the close
world; proc 502 1 claude --name c-102@box-a; printf '6\n6\n' >"$T/close.rc"
rc="$(check NOWIN_MODE=enforce DRY_RUN=0)"
[[ "$rc" == 1 ]] && has '^KEPT c-102 pid 502: work saved on wip/handover/c-102, but the close still refused \(rc 6\)' && ! has '^CLOSED' &&
  [[ "$(calls close)" == 2 && "$(calls 'save ID=c-102 DRY_RUN=0')" == 1 ]] &&
  pass "5. unpushed work (close rc 6): saved, asked again, still refused = KEPT, rc 1" || fail "5. rc=$rc $(cat "$T/out" "$T/calls")"

# 6. saved then closed; a failed save is not followed by a close
world; proc 502 1 claude --name c-102@box-a; printf '6\n0\n' >"$T/close.rc"
rc="$(check NOWIN_MODE=enforce DRY_RUN=0)"
[[ "$rc" == 0 ]] && has '^CLOSED c-102 pid 502: .*saved on wip/handover/c-102 first' && [[ "$(calls close)" == 2 ]] &&
  pass "6. saved, then the close passes: CLOSED" || fail "6. rc=$rc $(cat "$T/out" "$T/calls")"
world; proc 502 1 claude --name c-102@box-a; printf '6\n0\n' >"$T/close.rc"
rc="$(check NOWIN_MODE=enforce DRY_RUN=0 SAVE_RC=3)"
[[ "$rc" == 1 ]] && has '^KEPT c-102 pid 502: no tmux window and unpushed work that could not be saved \(rc 3\)' && [[ "$(calls close)" == 1 ]] &&
  pass "6. a save that fails: KEPT, no second close" || fail "6b. rc=$rc $(cat "$T/out" "$T/calls")"
world; proc 502 1 claude --name c-102@box-a; printf '3\n' >"$T/close.rc"
rc="$(check NOWIN_MODE=enforce DRY_RUN=0)"
[[ "$rc" == 1 ]] && has '^KEPT c-102 pid 502: no tmux window, but the close refused \(rc 3\)' && [[ "$(calls save)" == 0 ]] &&
  pass "6. another refusal of the close: KEPT, nothing saved" || fail "6c. rc=$rc $(cat "$T/out" "$T/calls")"

# 7. tmux not read; the timer line
world; proc 502 1 claude --name c-102@box-a
rc="$(check LANE_PANE_PIDS_CMD=false NOWIN_MODE=enforce DRY_RUN=0)"
[[ "$rc" == 2 ]] && has '^SKIP' && [[ ! -s "$T/calls" ]] && pass "7. tmux not read: SKIP, rc 2, nothing called" || fail "7. rc=$rc $(cat "$T/out")"
rc="$(check NOWIN_CMD=cron-line)"
line="$(cat "$T/out")"
[[ "$rc" == 0 && "$line" == "23 */2 * * * cd $PROJ_ROOT && "*"env DRY_RUN=1 ./run -a do_spl_nowindow_check >> $T/spool/.nowindow/check.log 2>&1 # csi-spl:nowindow-check" ]] &&
  pass "7. the timer line: every two hours, dry run, tagged" || fail "7b. rc=$rc '$line'"
world
rc="$(check)"
[[ "$rc" == 0 ]] && has '^OK every agent process' && pass "7. no agent process: OK" || fail "7c. rc=$rc $(cat "$T/out" "$T/err")"

echo "RESULT: $fails failure(s)"
(( fails == 0 ))
