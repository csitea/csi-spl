#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: claude-account-moves-cron.sh (SPL-8389, SPL-8473), the cron row
#          claude-account-moves, on a copy of the script in a fixture orc
#          tree whose ./run is a stub (logs its cwd, DRY_RUN, argv and PATH,
#          prints one action line, one noise line and one FATAL line, exits
#          FAKE_RC, or sleeps past the timeout with FAKE_SLEEP).
#   1. a tick runs ./run -a do_spl_claude_account_moves in its orc dir with
#      DRY_RUN=cnf and the system PATH first, keeps only the action's lines
#      and the FATAL lines, each stamped with the UTC time, exit 0
#   2. CLAUDE_MOVES_CRON_DRY_RUN=1 makes the tick a plan (DRY_RUN=1)
#   3. the action fails (1, a refusal 2): exit 1 and the log names the exit
#   4. the action outlasts CLAUDE_MOVES_CRON_TIMEOUT: exit 1, the log says
#      124 timed out
#   5. refusals, exit 2, the stub never runs: an agent worktree (unless
#      CLAUDE_MOVES_ALLOW_WORKTREE=1), no executable ./run
# Red control (by hand, recorded in the commit): cases 3 and 4 fail on the
# script before SPL-8473 (no exit line, a fixed 120 s timeout).
# No crontab, no .claude.json, no ./run of the real tree is touched.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
SRC="$PROJ_ROOT/src/bash/scripts/claude-account-moves-cron.sh"
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z '

# tree <dir>: a fixture orc tree at <dir> with the script and the stub ./run
tree() {
  mkdir -p "$1/src/bash/scripts"
  cp "$SRC" "$1/src/bash/scripts/claude-account-moves-cron.sh"
  cat >"$1/run" <<SH
#!/usr/bin/env bash
printf 'cwd=%s\ndry=%s\nargv=%s\npath=%s\n' "\$PWD" "\${DRY_RUN:-}" "\$*" "\$PATH" >"$T/run.log"
[[ -n "\${FAKE_SLEEP:-}" ]] && exec sleep 5
echo "claude-account-moves@box1: user=u1 add=0 wrote=0"
echo "noise: a line the cron log does not keep"
echo "FATAL a fatal line"
exit "\${FAKE_RC:-0}"
SH
  chmod +x "$1/run" "$1/src/bash/scripts/claude-account-moves-cron.sh"
}
# tick <name> <tree> [ENV=VAL ...]: one cron tick; output $T/<name>.out, rc $T/<name>.rc
tick() {
  local n="$1" d="$2"; shift 2
  rm -f "$T/run.log"
  env -u CLAUDE_MOVES_ALLOW_WORKTREE -u CLAUDE_MOVES_CRON_DRY_RUN -u CLAUDE_MOVES_CRON_TIMEOUT "$@" \
    bash "$d/src/bash/scripts/claude-account-moves-cron.sh" >"$T/$n.out" 2>&1 </dev/null
  echo $? >"$T/$n.rc"
}
ORC="$T/orc"; tree "$ORC"
case "$ORC" in *-wt/*) echo "SKIP: the temp dir $T is under an agent worktree path"; exit 0 ;; esac

# 1. a clean tick
tick ok "$ORC"
[[ "$(cat "$T/ok.rc")" == 0 ]] && grep -qx "cwd=$ORC" "$T/run.log" && grep -qx 'dry=cnf' "$T/run.log" &&
  grep -qx 'argv=-a do_spl_claude_account_moves' "$T/run.log" && grep -q '^path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' "$T/run.log" &&
  pass "1. a tick runs ./run -a do_spl_claude_account_moves in its orc dir, DRY_RUN=cnf, the system PATH first, exit 0" ||
  fail "1. clean tick: rc=$(cat "$T/ok.rc") $(cat "$T/run.log" 2>/dev/null)"
[[ "$(grep -c . "$T/ok.out")" == 2 ]] && [[ "$(grep -cE "$TS" "$T/ok.out")" == 2 ]] &&
  grep -qE "${TS}claude-account-moves@box1: user=u1" "$T/ok.out" && grep -qE "${TS}FATAL a fatal line" "$T/ok.out" && ! grep -q noise "$T/ok.out" &&
  pass "1. the log keeps the action's line and the FATAL line, each stamped with the UTC time, and drops the rest" ||
  fail "1. log filter: $(cat "$T/ok.out")"

# 2. a plan anyway
tick plan "$ORC" CLAUDE_MOVES_CRON_DRY_RUN=1
[[ "$(cat "$T/plan.rc")" == 0 ]] && grep -qx 'dry=1' "$T/run.log" &&
  pass "2. CLAUDE_MOVES_CRON_DRY_RUN=1: DRY_RUN=1" || fail "2. plan: $(cat "$T/run.log" 2>/dev/null)"

# 3. the action fails
for r in 1 2; do
  tick "fail$r" "$ORC" FAKE_RC=$r
  [[ "$(cat "$T/fail$r.rc")" == 1 ]] && grep -qE "${TS}claude-account-moves: FATAL do_spl_claude_account_moves exit $r\$" <<<"$(tail -n 1 "$T/fail$r.out")" &&
    pass "3. the action exits $r: the tick exits 1 and its log names exit $r" || fail "3. action exit $r: rc=$(cat "$T/fail$r.rc") $(cat "$T/fail$r.out")"
done

# 4. the timeout
tick slow "$ORC" FAKE_SLEEP=1 CLAUDE_MOVES_CRON_TIMEOUT=1
[[ "$(cat "$T/slow.rc")" == 1 ]] && grep -qE "${TS}claude-account-moves: FATAL do_spl_claude_account_moves exit 124 \(timed out after 1 s\)" "$T/slow.out" &&
  pass "4. CLAUDE_MOVES_CRON_TIMEOUT ran out: exit 1, the log says 124 timed out" || fail "4. timeout: rc=$(cat "$T/slow.rc") $(cat "$T/slow.out")"

# 5. refusals
WT="$T/csi-spl-wt/c-1/csi-spl-orc"; tree "$WT"
tick wt "$WT"
[[ "$(cat "$T/wt.rc")" == 2 ]] && grep -qE "${TS}FATAL .* is in an agent worktree" "$T/wt.out" && [[ ! -e "$T/run.log" ]] &&
  pass "5. an agent worktree: exit 2, the stub never runs" || fail "5. worktree: rc=$(cat "$T/wt.rc") $(cat "$T/wt.out")"
tick wtok "$WT" CLAUDE_MOVES_ALLOW_WORKTREE=1
[[ "$(cat "$T/wtok.rc")" == 0 ]] && grep -qx "cwd=$WT" "$T/run.log" &&
  pass "5. CLAUDE_MOVES_ALLOW_WORKTREE=1 runs it from a worktree" || fail "5. worktree allowed: rc=$(cat "$T/wtok.rc") $(cat "$T/wtok.out")"
chmod -x "$ORC/run"; tick norun "$ORC"
[[ "$(cat "$T/norun.rc")" == 2 ]] && grep -qE "${TS}FATAL .*/run not found or not executable" "$T/norun.out" && [[ ! -e "$T/run.log" ]] &&
  pass "5. no executable ./run: exit 2" || fail "5. no run: rc=$(cat "$T/norun.rc") $(cat "$T/norun.out")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
