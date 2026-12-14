#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the dispatcher who asked for a spawn reaches the issue note of a
#          lane another box starts (SPL-7922). The placer launches as the orch
#          holder, so the ask's own sender has to travel beside it. The other
#          legs: spawn-agents/tests/test-spawn-remote.sh 18c (the request
#          crosses the boxes), spl-lane-issue.tst.sh (the note's text).
#     1. spl_spawn_place_asker: the ask row's sender as <id>@<box>; a bare id
#        gets the box the row was queued on, else this box; none: nothing
#     2. the placer's launch hands it over as SPAWN_ASKED_BY
#     3. spawn-window's issue step hands LANE_ISSUE_ASKED_BY over the desk
#        user hop (sudo drops the caller's env); a local spawn hands nothing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-spawn-place"
fails=0
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

# ---- 1. the asker of a row
asker() { SNIPPET='spl_spawn_place_asker "$ROW"' in_orc ASKS_BOX=box-a ROW="$1" 2>&1; }
eq "1. a qualified sender goes as it is" c-003@box-b "$(asker '{"from":"c-003@box-b","writer_box":"box-c"}')"
eq "1. a bare sender gets the box the row was queued on" c-003@box-b "$(asker '{"from":"c-003","writer_box":"box-b"}')"
eq "1. a bare sender of a row with no writer_box: this box" c-003@box-a "$(asker '{"from":"c-003"}')"
eq "1. no sender: nothing" "" "$(asker '{"writer_box":"box-b"}')"
eq "1. an empty sender: nothing" "" "$(asker '{"from":""}')"

# ---- 2. the placer's launch
printf '#!/usr/bin/env bash\necho "asked=${SPAWN_ASKED_BY-<unset>} ask=${SPAWN_ASK_ID-<unset>}" >>"$LAUNCH_LOG"\necho "c-281 %%42"\n' >"$T/launch"
chmod +x "$T/launch"; printf '# Brief\n' >"$T/b.md"; mkdir -p "$T/asks"
ID=58585858-0000-4000-8000-000000000016
launch() {  # ROW
  rm -f "$T/launch.log"
  SNIPPET='spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_ask_topic() { :; }; spool_asks_dir() { echo "$ASKS"; }
    spl_spawn_place_wait() { :; }; spl_spawn_place_dark_clear() { :; }; spl_spawn_placed_close() { :; }
    spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }
    spl_spawn_place_launch c-001@box-a "$ROW" claude a-slug "$BRIEF_F" box-c' \
    in_orc ASKS_BOX=box-a ROW="$1" BRIEF_F="$T/b.md" ASKS="$T/asks" LAUNCH_LOG="$T/launch.log" SPAWN_PLACE_LAUNCH_CMD="$T/launch" >"$T/o" 2>&1
  cat "$T/launch.log" 2>/dev/null || cat "$T/o"
}
eq "2. the launch carries the ask's sender, not the orch holder" "asked=c-003@box-b ask=$ID" "$(launch '{"ask_id":"'$ID'","from":"c-003@box-b"}')"
eq "2. a row with no sender still launches" "asked= ask=$ID" "$(launch '{"ask_id":"'$ID'"}')"
n=$(awk '/^spl_spawn_place_launch\(\)/,/^}/' "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" | grep -c 'SPAWN_ASKED_BY="\$(spl_spawn_place_asker "\$2")"')
eq "2. both launch lines (the seam and spawn-window.sh) carry it" 2 "$n"

# ---- 3. spawn-window's issue step, over the desk user hop
# sw_issue itself, with a hop that clears the environment as sudo does.
SW="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh"
mkdir -p "$T/lib" "$T/scripts" "$T/spool/c-050/lifetime"
cat >"$T/lib/lane-issue.inc.sh" <<'STUB'
li_key_from_brief() { echo SPL-9; }; li_key_of_agent() { echo SPL-9; }
li_desk_where() { echo "prd t1 box-a"; }; li_desk_elsewhere() { return 1; }
li_desk_hop() { local -n _h="$1"; _h=(env -i "PATH=$PATH"); }
STUB
printf 'echo "asked=${LANE_ISSUE_ASKED_BY-<unset>} id=$AGENT_ID"\n' >"$T/run"
git init -q "$T/repo" && git -C "$T/repo" remote add origin "$T/none.git"
issue() {  # [VAR=value]...
  env -u LANE_ISSUE_ASKED_BY -u SPAWN_ISSUE -u SPAWN_ISSUE_CMD -u SPAWN_REUSE_ID -u SPAWN_LANE_TOPIC "$@" \
    FN="$(awk '/^sw_issue\(\)/,/^}/' "$SW" | sed 's/^  key="\$(li_key_of_agent/  echo "$out"\n&/')" \
    HERE="$T/scripts" SPOOL_ROOT="$T/spool" TITLE=c-050 DRY=0 SPAWN_ORC_RUN="$T/run" \
    bash -c 'eval "$FN"; sw_issue "$0" "$1"' "$T/repo" "$T/b.md" 2>/dev/null
}
eq "3. a spawn another box asked for: the issue step gets the asker" "asked=c-003@box-b id=c-050" "$(issue LANE_ISSUE_ASKED_BY=c-003@box-b)"
eq "3. CONTROL a local spawn hands an empty one, also when the placer named the sender" "asked= id=c-050" "$(issue SPAWN_ASKED_BY=c-003@box-a)"

echo "spl-spawn-asked-by: $fails failure(s)"
exit "$fails"
