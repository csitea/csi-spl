#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9384 - every way the placer starts a seat passes the check of a
#          box's never_workspaces, on the workspace of the row's discussion.
#          No brief here names a workspace; the hub (a stub) says ws-x, and
#          box-b never runs ws-x. The launcher is the real spawn-window.sh.
#     1. a row pinned to box-b, and the second reviewer seat of a pair: held
#     2. a review seat that falls over to the next vendor, its box box-b: the
#        relaunch is held too
#     3. a standing reviewer seat takes a round without the launcher: none is
#        handed a round some box refuses, or an unknown one; the pair's second
#        seat is still queued. CONTROL a t1 round, or no list: as before
#     4. a start in flight to box-b with no answer, then box-b refuses its
#        workspace: the next run does not start it there again
#     A start on another box is in flight (SPL-9542): each launch waits for its
#     launcher and lands it, as the placer's next run does, so no start of one
#     case runs into the next.
#     (spawn-remote: spawn-agents/tests/test-spawn-remote.sh 18d; the pick and
#     the start-here fallback: test-spawn-window-never-ws.sh)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-spawn-place"
fails=0
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1: no [$2] in [$3]"; fi; }
UX=2405a5ac-0f15-457a-85ae-afc6b969cd64 UT=11111111-0f15-457a-85ae-afc6b969cd64 UQ=22222222-0f15-457a-85ae-afc6b969cd64
SW="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh"
mkdir -p "$T/spool/dispatch" "$T/asks" "$T/wd"
printf 'LEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"
echo "c-001@box-a 1" >"$T/spool/dispatch/lease.orch"
cat >"$T/topicws" <<STUB
#!/usr/bin/env bash
echo "\$1" >>"$T/hub.calls"
case "\$1" in $UX) echo ws-x ;; $UT) echo t1 ;; *) exit 3 ;; esac
STUB
# grok is out for the week, every other vendor goes to the real launcher
cat >"$T/launch" <<STUB
#!/usr/bin/env bash
echo "\$1 box=\${SPAWN_BOX:-}" >>"$T/launch.log"
[ "\$1" != grok ] || { echo "spawn-window: HOLD auto: waiting: grok weekly 97% >= 90%. Queue it; nothing was spawned." >&2; exit 10; }
# as the placer's own launch line: the launcher acts as the lease holder's seat
exec env -u TMUX_PANE -u TMUX SPOOL_AGENT_ID=c-001 bash "$SW" "\$@"
STUB
printf '#!/usr/bin/env bash\necho "$*" >>"%s/remote.calls"\n[ ! -s "%s/remote.rc" ] || exit "$(cat "%s/remote.rc")"\necho "c-200@$2 %%9"\n' "$T" "$T" "$T" >"$T/remote"
chmod +x "$T/topicws" "$T/launch" "$T/remote"
export SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy" SPOOL_TMUX_SOCKET="$T/tmux.sock"
cnf() { printf 'env:\n  box:\n    pick:\n      per_box: %s\n' "$1" >"$T/cnf.yaml"; }
b() { printf '# R7 review of one change\n\nDiscussion: %s\nIssue: SPL-1\n' "$2" >"$T/$1.md"; }
b x "$UX"; b t "$UT"; b q "$UQ"
STUBS='spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_ask_topic() { :; }; spool_asks_dir() { echo "$ASKS"; }
  spl_spawn_place_wait() { echo "WAIT $2"; }; spl_spawn_place_dark_clear() { :; }; spl_spawn_placed_close() { echo "PLACED $3"; }
  spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }; spl_spawn_place_gap_arm() { :; }; spl_spawn_q_op() { :; }
  spl_spawn_place_review_any() { return 0; }; spl_spawn_place_review_pick() { echo claude; }; spl_spawn_place_slug() { echo "$1"; }'
launch() {  # BRIEF VENDOR SLUG BOX
  rm -f "$T/launch.log" "$T/remote.calls" "$T/hub.calls"
  SNIPPET="$STUBS"'
    spl_spawn_place_launch c-001@box-a "$ROW" "$V" "$SLUG" "$BRIEF_F" "$BOX"
    source "$WE"; F="$ASKS/.place.flight/58585858-0000-4000-8000-000000000016"
    if [ -d "$F" ]; then wait_event 30 test -s "$F/rc"; spl_spawn_place_flight_collect; fi' WE="$TEST_DIR/wait-event.inc.sh" \
    in_orc ASKS_BOX=box-a ROW='{"ask_id":"58585858-0000-4000-8000-000000000016","placement":"'"$2:$3"'"}' BRIEF_F="$T/$1.md" V="$2" SLUG="$3" BOX="$4" \
    ASKS="$T/asks" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a SPAWN_ASK_CLAIM=0 SPAWN_PLACE_WORKDIR="$T/wd" BOX_PICK_CNF="$T/cnf.yaml" SPL_TOPIC_WS_CMD="$T/topicws" \
    SPAWN_PLACE_MAP_CMD="echo {}" SPAWN_REMOTE_CMD="$T/remote" SPAWN_PLACE_LAUNCH_CMD="$T/launch" 2>&1
}
held() { [[ "$2" == *"WAIT workspace ws-x never runs on box-b (its never_workspaces; SPL-8884)"* && ! -e "$T/remote.calls" ]] && pass "$1" || fail "$1: remote=[$(cat "$T/remote.calls" 2>/dev/null)] out=[$2]"; }

# 1.
cnf '{box-b: {never_workspaces: [ws-x]}}'
held "1a. a row pinned to box-b, its discussion in ws-x: held with the reason, no start" "$(launch x claude hand-box-b-a-slug box-b)"
held "1b. the second reviewer seat of a pair: held too" "$(launch x claude a-slug-p2-reviewer box-b)"
placed() { [[ "$2" == *"is in flight to box-b"*"PLACED c-200@box-b"* ]] && pass "$1" || fail "$1: no [in flight to box-b ... PLACED c-200@box-b] in [$2]"; }
placed "1c. CONTROL the same second seat of a t1 discussion: in flight to box-b, then placed there" "$(launch t claude a-slug-p2-reviewer box-b)"
# 2.
held "2a. a fall-over of a review seat (grok out -> claude) to box-b is held" "$(launch x grok a-slug-reviewer box-b)"
eq "2b. ... after the relaunch, not before" "grok box=box-b|claude box=box-b" "$(paste -sd'|' "$T/launch.log")"
placed "2c. CONTROL a t1 fall-over: in flight to box-b, then placed there" "$(launch t grok a-slug-reviewer box-b)"
# 4.
echo 5 >"$T/remote.rc"
has "4a. CONTROL a t1 start in flight to box-b that gets no answer: it stays queued" "no reply from box-b since" "$(launch t claude hand-box-b-a-slug box-b)"
rm -f "$T/remote.rc"; cnf '{box-b: {never_workspaces: [t1]}}'
out4="$(launch t claude hand-box-b-a-slug box-b)"
[[ "$out4" == *"WAIT workspace t1 never runs on box-b"* && ! -e "$T/remote.calls" ]] && pass "4b. ... box-b now refuses t1: not started there again" || fail "4b. remote=[$(cat "$T/remote.calls" 2>/dev/null)] out=[$out4]"
cnf '{box-b: {never_workspaces: [ws-x]}}'

# 3.
standing() {  # BRIEF
  rm -f "$T/hub.calls"
  SNIPPET='source "$PROJ_PATH/src/bash/run/spl-review-standing.func.sh"
    spl_review_standing_sweep() { :; }; spl_review_standing_authors() { echo c-300; }; spl_review_standing_sha() { echo abc; }
    spl_review_high_risk() { return 0; }; spl_review_pair_briefs() { echo "$BRIEF_F"; }; spl_review_standing_pick() { echo "a-400@box-b agy"; }
    spl_review_pair_enqueue() { echo "PAIR $4"; }; spl_review_standing_hand() { echo "HANDED $2"; }
    spl_spawn_placed_close() { :; }; spl_review_notify_placed() { :; }
    spl_spawn_place_standing c-001@box-a "{\"ask_id\":\"58585858\"}" agy a-reviewer "$BRIEF_F"; echo "rc=$?"' \
    in_orc BRIEF_F="$T/$1.md" SPOOL_ROOT="$T/spool" BOX_PICK_CNF="$T/cnf.yaml" SPL_TOPIC_WS_CMD="$T/topicws" REVIEW_STANDING=on REVIEW_PAIR=on 2>/dev/null | grep -E '^(PAIR|HANDED|rc=)' | paste -sd' '
}
eq "3a. a ws-x round goes to no standing seat, its pair seat is queued, the row launches" "PAIR a-p2-reviewer rc=1" "$(standing x)"
eq "3b. an unknown one too" "PAIR a-p2-reviewer rc=1" "$(standing q)"
has "3c. CONTROL a t1 round is handed to the standing seat" "HANDED a-400@box-b" "$(standing t)"
cnf '{}'
has "3d. CONTROL no box has a list: handed as before" "HANDED a-400@box-b" "$(standing x)"
[[ ! -e "$T/hub.calls" ]] && pass "3e. ... with no hub call" || fail "3e. $(cat "$T/hub.calls")"

echo "spl-spawn-never-ws-paths: $fails failure(s)"
[[ "$fails" -eq 0 ]]
