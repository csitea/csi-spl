#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the login-check state dir a watchdog code snapshot reads, for each
# shape of its starter.src (SPL-9185). login-check runs from the box checkout
# <base>/<org>/<app> and writes its probe in <var>/<org>/<app>/
# agent-login-check (spl_run_paths). On deb the watchdog's starter.src was
# ~/.spool/src-desk-cron, a worktree of a PRIVATE clone (~/.spool/src), so the
# snapshot derived <home>/../var/.spool/src/agent-login-check, a dir nobody
# writes: every login screen went to the human ("login-check has not run on
# this box"). A fixture box: the box checkout (with this tree's orc code), a
# watchdog snapshot of the same code at <wd>/code/<sha>/, login-check's side
# run from the box checkout (spl_claude_login_state_dir + the publish its
# tick does), then the snapshot's side:
#   1. starter.src = the box checkout -> the live dir
#   2. starter.src = a worktree of the box checkout -> the live dir
#   3. starter.src = a worktree of a private clone -> the live dir (RED on
#      master: the derived <home>/../var/.spool/src dir), and its live probe
#      heals a limit-stamped seat (spl_lc_login_ok_after) with no stderr
#   4. login-check's side: the note <wd>/login-state.dir holds its dir; not
#      rewritten when unchanged; no wd dir = no note; a relative dir = none
#   5. controls: a derived dir that exists wins over the note; no note, a
#      note naming no dir or a '..' path = the derived dir, as before;
#      LOGIN_STATE_DIR still wins
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SHA=0123456789abcdef0123456789abcdef01234567
ORC="$(basename "$PROJ_ROOT")"
MAIN="$T/opt/org/app"; LIVE="$T/var/org/app/agent-login-check"
SPOOL="$T/spool"; WD="$SPOOL/dispatch/wd"; SNAP="$WD/code/$SHA"
CLONE="$T/hm/u/.spool/src"; CDESK="$T/hm/u/.spool/src-desk-cron"
CDERIVED="$T/hm/var/.spool/src/agent-login-check"
NOTE="$WD/login-state.dir"

# copy_code TOP: this tree's orc lib and run dir under TOP
copy_code() { mkdir -p "$1/$ORC/src/bash"; cp -a "$PROJ_ROOT/lib" "$1/$ORC/"; cp -a "$PROJ_ROOT/src/bash/run" "$1/$ORC/src/bash/"; }
# worktree MAIN WT: WT is a git worktree of MAIN (its .git file)
worktree() { mkdir -p "$1/.git/worktrees/${2##*/}" "$2"; echo "gitdir: $1/.git/worktrees/${2##*/}" >"$2/.git"; }
mkdir -p "$MAIN/.git" "$CLONE/.git" "$WD"
copy_code "$MAIN"; copy_code "$SNAP"; echo "$SHA" >"$SNAP/.sha"
worktree "$MAIN" "$T/opt/org/app-desk-cron"
worktree "$CLONE" "$CDESK"
STAMP="$WD/c-985.limit"; : >"$STAMP"; ST="$(stat -c %Y "$STAMP")"

# in_tree TOP SNIPPET [VAR=val...]: SNIPPET in a fresh bash, PROJ_PATH and
# APP_PATH set as run.sh sets them for TOP's ./run, nothing else derived
in_tree() {
  local top="$1" snip="$2"; shift 2
  env -u SPL_VAR_APP_DIR -u SPL_ORG_DIR -u SPL_WT_ROOT -u SPL_DESK_DIR -u LOGIN_STATE_DIR \
    -u DESK_CRON_SRC -u SPL_RUN_PATHS_TOP -u WD_STATE_DIR -u LEASE_DIR SPOOL_ROOT="$SPOOL" \
    PROJ_PATH="$top/$ORC" APP_PATH="$top" "$@" \
    bash -c "set -uo pipefail; source '$top/$ORC/src/bash/run/spl-agent-login-check.func.sh'; $snip"
}
# login-check's tick, its state-dir part: derive, create, publish
lc_side() { in_tree "$MAIN" 'd="$(_lc_state_dir)" && mkdir -p "$d" && _lc_state_publish "$d" && echo "$d"'; }
snap_dir() { in_tree "$SNAP" '_lc_state_dir' "$@" 2>&1; }

got="$(lc_side 2>&1)"
[[ "$got" == "$LIVE" && -d "$LIVE" ]] && pass "0 login-check from the box checkout writes $LIVE" || fail "0 login-check side: got '$got'"

# 1..3: each starter.src shape lands on the dir login-check writes
for shape in "1 the box checkout:$MAIN" "2 a worktree of the box checkout:$T/opt/org/app-desk-cron" "3 a private clone's worktree:$CDESK"; do
  echo "${shape#*:}" >"$WD/starter.src"
  got="$(snap_dir)"
  [[ "$got" == "$LIVE" ]] && pass "${shape%%:*} as starter.src -> $LIVE" || fail "${shape%%:*}: got '$got', want '$LIVE'"
done

# 3. ...and the private-clone shape heals from the live probe, silently
echo "$CDESK" >"$WD/starter.src"
echo "$(( ST + 30 )) ok probe" >"$LIVE/probe"
err="$(in_tree "$SNAP" "spl_lc_login_ok_after $ST \$(( $ST + 60 ))" 2>&1 >/dev/null)"; rc=$?
(( rc == 0 )) && [[ -z "$err" ]] && pass "3 private clone: the live probe ok after the stamp heals, no stderr" || fail "3 heal: rc $rc, stderr '$err'"

# 4. login-check's side: the note
[[ "$(cat "$NOTE" 2>/dev/null)" == "$LIVE" ]] && pass "4 the note holds login-check's dir" || fail "4 note: '$(cat "$NOTE" 2>/dev/null)'"
ino="$(stat -c %i "$NOTE")"; lc_side >/dev/null 2>&1
[[ "$(stat -c %i "$NOTE")" == "$ino" ]] && pass "4 unchanged: not rewritten" || fail "4 the note was rewritten"
in_tree "$MAIN" '_lc_state_publish relative/dir' >/dev/null 2>&1
[[ "$(cat "$NOTE")" == "$LIVE" ]] && pass "4 a relative dir is not published" || fail "4 relative: '$(cat "$NOTE")'"
mkdir -p "$T/spool-nowd/dispatch"
in_tree "$MAIN" "_lc_state_publish '$LIVE'" SPOOL_ROOT="$T/spool-nowd" >/dev/null 2>&1
[[ ! -e "$T/spool-nowd/dispatch/wd" ]] && pass "4 no watchdog dir: no note, no dir made" || fail "4 no wd: $(ls -R "$T/spool-nowd")"
ls "$WD"/login-state.dir.tmp.* >/dev/null 2>&1 && fail "4 a temp file left" || pass "4 no temp file left"

# 5. controls
OTHER="$T/var/other/agent-login-check"; mkdir -p "$OTHER"
echo "$OTHER" >"$NOTE"; echo "$T/opt/org/app-desk-cron" >"$WD/starter.src"
got="$(snap_dir)"
[[ "$got" == "$LIVE" ]] && pass "5 a derived dir that exists wins over the note" || fail "5 derived vs note: got '$got'"
echo "$CDESK" >"$WD/starter.src"
rm -f "$NOTE"; got="$(snap_dir)"
[[ "$got" == "$CDERIVED" ]] && pass "5 no note: the derived dir, as before" || fail "5 no note: got '$got'"
echo "$T/var/none/agent-login-check" >"$NOTE"; got="$(snap_dir)"
[[ "$got" == "$CDERIVED" ]] && pass "5 a note naming no dir is ignored" || fail "5 no dir: got '$got'"
echo "$T/var/org/app/../app/agent-login-check" >"$NOTE"; got="$(snap_dir)"
[[ "$got" == "$CDERIVED" ]] && pass "5 a note with '..' is ignored" || fail "5 dotdot: got '$got'"
echo "$LIVE" >"$NOTE"; got="$(snap_dir LOGIN_STATE_DIR="$T/x/y")"
[[ "$got" == "$T/x/y" ]] && pass "5 LOGIN_STATE_DIR still wins" || fail "5 LOGIN_STATE_DIR: got '$got'"

if (( fails == 0 )); then echo "ALL PASS"; else echo "$fails FAILED"; exit 1; fi
