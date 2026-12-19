#!/usr/bin/env bash
# test-spawn-window-seat.sh — SPL-8490: a lane the hub refused as its issue's
# assignee at the issue step (lifetime/issue-assignee-pending: its box's desk
# did not announce it) is seated in the desk once its window is up, on every
# spawn path. The far box of a spawn-remote request runs this same
# spawn-window.sh (spawn-remote.sh --serve, LANE_ISSUE_ASKED_BY set), which is
# the path that left c-371, c-349 and c-366 off one box's roster (2026-12-18).
# The hub is stubbed: the issue step writes the pending file as the real
# placement does on bad_assignee, and the seat step (SPAWN_SEAT_CMD) puts the
# lane in a roster file and clears the pending file, as do_spl_desk_up's seat
# and its assign do.
#   1. a spawn-remote placement with a pending assignee: the lane is in the
#      roster, the pending file is gone, stdout is still "<ID> <PANE>", one
#      "seat" line on stderr
#   2. nothing pending: the seat step is not run
#   3. the seat step fails: the spawn still exits 0, one WARN line names the
#      reason and the command
#   4. a dry run prints the PLAN seat line and runs nothing
#   5. CONTROL: a copy of spawn-window.sh without the seat step leaves the lane
#      off the roster with its key pending (the red on master)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_tmux
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK_CMD \
  SPAWN_ORC_RUN SPAWN_ISSUE SPAWN_ISSUE_CREATE SPAWN_ISSUE_CMD SPAWN_REUSE_ID SPAWN_LANE_TOPIC REPORT_TO SPAWN_SEAT_CMD
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPAWN_START_CHECK=0 SPAWN_MODEL_WATCH=0
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'

R="$T_TMP/repo"
git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$R"
git -C "$R" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$R" remote add origin "$T_TMP/origin.git"
printf '# Brief: fix the gadget\n\nIssue: SPL-77\n\n## Task\nDo it.\n' >"$T_TMP/key.md"
ROSTER="$T_TMP/roster"; : >"$ROSTER"

# The issue step: the key placed, the hub refused the lane as assignee.
cat >"$T_TMP/issue-cmd" <<EOF
#!/bin/sh
mkdir -p "\$SPOOL_ROOT/\$AGENT_ID/lifetime"
echo SPL-77 >"\$SPOOL_ROOT/\$AGENT_ID/lifetime/issue"
[ "\${NO_PENDING:-0}" = 1 ] || printf 'SPL-77\tt1\tdev\tc-002\n' >"\$SPOOL_ROOT/\$AGENT_ID/lifetime/issue-assignee-pending"
echo "WARN the hub's roster does not announce \$AGENT_ID"
EOF
# The seat step: the desk seats the lane (roster) and its assign clears the key.
cat >"$T_TMP/seat-cmd" <<EOF
#!/bin/sh
echo "\$AGENT_ID \$LANE_ISSUE_OP" >>"$T_TMP/seat.calls"
[ "\${SEAT_FAIL:-0}" = 1 ] && { echo "[INFO] FATAL no live hub-run sidecar for box-a"; exit 1; }
echo "\$AGENT_ID" >>"$ROSTER"
rm -f "\$SPOOL_ROOT/\$AGENT_ID/lifetime/issue-assignee-pending"
echo "[INFO] OK \$AGENT_ID is seated on box-a in t1 (dev): its pending assignee of SPL-77 is settled (above)"
EOF
chmod +x "$T_TMP/issue-cmd" "$T_TMP/seat-cmd"

sw() {  # SCRIPTS ID [ENV...] -> stdout in $T_TMP/o, stderr in $T_TMP/e, rc in $RC
  local d="$1" id="$2"; shift 2
  : >"$T_TMP/seat.calls"
  env SPAWN_ISSUE_CMD="$T_TMP/issue-cmd" SPAWN_SEAT_CMD="$T_TMP/seat-cmd" LANE_ISSUE_ASKED_BY=c-001@box-b "$@" \
    bash "$d/spawn-window.sh" claude "$id" "$R" "$T_TMP/key.md" gadget >"$T_TMP/o" 2>"$T_TMP/e"; RC=$?
}
pend() { echo "$SPOOL_ROOT/$1/lifetime/issue-assignee-pending"; }

# 1. the spawn-remote placement path
sw "$T_SCRIPTS" c-401
eq "1 a spawn-remote placement with a pending assignee exits 0" 0 "$RC"
check "1 ... the lane is in the roster" grep -qx c-401 "$ROSTER"
check "1 ... its pending assignee is gone" test ! -e "$(pend c-401)"
eq "1 ... the seat step ran once, as LANE_ISSUE_OP=seat for the lane" "c-401 seat" "$(cat "$T_TMP/seat.calls")"
check "1 ... stdout is still the one '<ID> <PANE>' line" grep -qxE 'c-401 %[0-9]+' "$T_TMP/o"
has "1 ... one seat line on stderr with the action's OK" "spawn-window: seat c-401: OK c-401 is seated on box-a in t1 (dev)" "$(cat "$T_TMP/e")"

# 2. nothing pending: no seat
sw "$T_SCRIPTS" c-402 NO_PENDING=1
eq "2 nothing pending: exits 0" 0 "$RC"
eq "2 ... the seat step is not run" "" "$(cat "$T_TMP/seat.calls")"
hasnt "2 ... and no seat line" "seat c-402" "$(cat "$T_TMP/e")"

# 3. the seat fails: the spawn does not
sw "$T_SCRIPTS" c-403 SEAT_FAIL=1
eq "3 a failed seat: the spawn still exits 0" 0 "$RC"
check "3 ... stdout is still the '<ID> <PANE>' line" grep -qxE 'c-403 %[0-9]+' "$T_TMP/o"
has "3 ... one WARN names the reason" "spawn-window: WARN seat c-403: exit 1: FATAL no live hub-run sidecar for box-a" "$(cat "$T_TMP/e")"
has "3 ... and the command" "AGENT_ID=c-403 LANE_ISSUE_OP=seat DRY_RUN=0 ./run -a do_spl_lane_issue" "$(cat "$T_TMP/e")"
check "3 ... the key stays pending" test -s "$(pend c-403)"

# 4. a dry run plans it
sw "$T_SCRIPTS" c-404 SPAWN_DRY_RUN=1
eq "4 dry run exits 0" 0 "$RC"
has "4 ... the PLAN seat line" "PLAN seat       a pending issue assignee: LANE_ISSUE_OP=seat AGENT_ID=c-404" "$(cat "$T_TMP/o")"
eq "4 ... and runs nothing" "" "$(cat "$T_TMP/seat.calls")"

# 5. CONTROL: no seat step -> the lane is off the roster (the bug)
# The copy sits in a mirror of the orc tree (symlinks, spawn-agents copied),
# so the paths spawn-window.sh reaches above itself (../../../run) resolve.
ORC="$(cd "$T_FEAT/../../../.." && pwd)" M="$T_TMP/ctl/orc"
mkdir -p "$M/src/bash/features"
for f in "$ORC"/* "$ORC"/.[!.]*; do [ -e "$f" ] && [ "${f##*/}" != src ] && ln -s "$f" "$M/${f##*/}"; done
for f in "$ORC"/src/*; do [ "${f##*/}" != bash ] && ln -s "$f" "$M/src/${f##*/}"; done
for f in "$ORC"/src/bash/*; do [ "${f##*/}" != features ] && ln -s "$f" "$M/src/bash/${f##*/}"; done
for f in "$ORC"/src/bash/features/*; do [ "${f##*/}" != spawn-agents ] && ln -s "$f" "$M/src/bash/features/${f##*/}"; done
CTL="$M/src/bash/features/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i 's/^sw_seat "\$@"$/:/; s/^  sw_seat "\$@"$/  :/' "$CTL/scripts/spawn-window.sh"
check "5 control: the copy calls no seat step" sh -c "! grep -qE '^ *sw_seat \"' '$CTL/scripts/spawn-window.sh'"
sw "$CTL/scripts" c-405
eq "5 CONTROL without the seat step: the spawn exits 0" 0 "$RC"
check "5 CONTROL ... the lane is NOT in the roster" sh -c "! grep -qx c-405 '$ROSTER'"
check "5 CONTROL ... its key stays pending with the placeholder" test -s "$(pend c-405)"

t_done
