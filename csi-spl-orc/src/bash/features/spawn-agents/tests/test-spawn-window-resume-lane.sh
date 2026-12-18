#!/usr/bin/env bash
# test-spawn-window-resume-lane.sh — spec 150 3.4.1 step 4, row B16c, case
# C414b: a brief with `Resume-Lane: <id>` is the resume ask of a lane a
# priority 1 ask paused; spawn-window.sh runs do_spl_lane_resume first.
#   1. it restored the lane (rc 0): "<id> <pane>" is the output, exit 0, no
#      new id claimed, no new window
#   2. rc 3 (not restorable here): a fresh lane on the brief (handover Mode B)
#   3. any other rc: REFUSED, exit 1, nothing spawned
#   4. CONTROL a brief with no Resume-Lane: line never calls it
#   5. a dry run plans it (DRY_RUN=1 passed on) and spawns as a dry run does
# RED control: drop sw_resume_lane from spawn-window.sh and case 1 fails.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_tmux
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK_CMD \
  SPAWN_ORC_RUN SPAWN_ISSUE SPAWN_ISSUE_CREATE SPAWN_ISSUE_CMD SPAWN_REUSE_ID SPAWN_LANE_TOPIC REPORT_TO SPAWN_RESUME_CMD
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPAWN_START_CHECK=0
SW="$T_SCRIPTS/spawn-window.sh"
mkdir -p "$T_TMP/plain"
printf '# Lane brief: resume lane c-905\n\nResume-Lane: c-905\nKind: tests\n\n## Do\nit.\n' >"$T_TMP/resume.md"
printf '# Brief\nKind: tests\n\n## Do\nit.\n' >"$T_TMP/plain.md"
cat >"$T_TMP/resume.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s %s %s\n' "$RESUME_LANE" "$RESUME_BRIEF" "$DRY_RUN" >>"$T_TMP/resume.calls"
[ "${STUB_RC:-0}" != 0 ] || printf 'c-905 %%77\n'
[ "${STUB_RC:-0}" != 3 ] || printf 'resume-mode\tc-905\tB\n'
[ "$DRY_RUN" != 1 ] || printf 'resume-mode\tc-905\tA\n'
exit "${STUB_RC:-0}"
STUB
chmod +x "$T_TMP/resume.sh"
export T_TMP SPAWN_RESUME_CMD="$T_TMP/resume.sh"
sw() {  # ID BRIEF [ENV...] -> stdout in $T_TMP/o, stderr in $T_TMP/e, rc in $RC
  local id="$1" brief="$2"; shift 2
  env "$@" bash "$SW" claude "$id" "$T_TMP/plain" "$brief" resume-proof >"$T_TMP/o" 2>"$T_TMP/e"; RC=$?
}
wins() { tmux -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' 2>/dev/null | grep -c "$1"; }

sw c-411 "$T_TMP/resume.md"
eq "1 restored: exit 0" 0 "$RC"
eq "1 ... its '<id> <pane>' line is the output" "c-905 %77" "$(cat "$T_TMP/o")"
eq "1 ... do_spl_lane_resume got the id, the brief and DRY_RUN=0" "c-905 $T_TMP/resume.md 0" "$(cat "$T_TMP/resume.calls")"
check "1 ... no new id claimed (no spool dir for c-411)" test ! -e "$SPOOL_ROOT/c-411"
eq "1 ... and no window for c-411" 0 "$(wins c-411)"

rm -f "$T_TMP/resume.calls"
sw c-412 "$T_TMP/resume.md" STUB_RC=3
eq "2 not restorable here (rc 3): the fresh lane starts, exit 0" 0 "$RC"
has "2 ... as c-412" "c-412 %" "$(cat "$T_TMP/o")"
has "2 ... and says Mode B" "Resume-Lane: c-905 not restored here: a fresh lane on its brief (handover Mode B)" "$(cat "$T_TMP/e")"

sw c-413 "$T_TMP/resume.md" STUB_RC=1
eq "3 any other rc: exit 1" 1 "$RC"
has "3 ... REFUSED" "spawn-window: REFUSED Resume-Lane: c-905: do_spl_lane_resume exit 1" "$(cat "$T_TMP/e")"
check "3 ... and nothing claimed" test ! -e "$SPOOL_ROOT/c-413"

rm -f "$T_TMP/resume.calls"
sw c-414 "$T_TMP/plain.md"
eq "4 CONTROL no Resume-Lane: line: a plain spawn, exit 0" 0 "$RC"
check "4 ... the resume is never called" test ! -e "$T_TMP/resume.calls"

sw c-415 "$T_TMP/resume.md" SPAWN_DRY_RUN=1
eq "5 dry run: exit 0" 0 "$RC"
has "5 ... plans the restore" "PLAN resume      Resume-Lane: c-905: restore in its worktree" "$(cat "$T_TMP/o")"
eq "5 ... with DRY_RUN=1" "c-905 $T_TMP/resume.md 1" "$(cat "$T_TMP/resume.calls")"

t_done
