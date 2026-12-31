#!/usr/bin/env bash
# spawn-window.sh NEVER A WORKSPACE (SPL-8884, owner rule c-001 ruling
# f90ad39b: no csitea row runs on one named box; a-769, c-774 and c-800 were
# placed there on 2026-12-21 and closed at once). Box OTHER never runs
# workspace ws-x (its never_workspaces, cnf or private overlay); the brief's
# Topic: line names ws-x. A stubbed pick names OTHER, the only box with room.
#   1. RED control: the ws-x brief went to OTHER on the old code; now HOLD,
#      exit 10, no remote call, the reason names ws-x and OTHER
#   2. the pick is told the brief's workspaces (BOX_PICK_WORKSPACES=ws-x)
#   3. a SPAWN_BOX pin on OTHER holds too; this box (no pick) holds too
#   4. CONTROL a brief of another workspace, or none, still goes to OTHER
#   5. the private overlay's box_pick item works like the cnf
#   6. limits that do not read hold a ws-x brief (fail closed), not a plain one
#   7. R7 W1: THIS box refuses ws-x, the pick names OTHER, and the spawn there
#      does not start (spawn-remote exit 3, 4 or 5): HOLD exit 10 naming this
#      box, no "starting here instead", no local start; CONTROL a
#      never_workspaces without ws-x, or a t1 brief, still falls back here
#      (an empty list does not read: {bad}, held since SPL-9042)
#   8. a respawn (SPAWN_REUSE_ID=1) keeps its box, even one that refuses
#      ws-x: not held (the bypass in sw_ws_check)
# SPL-9384: the workspace is read from the row's discussion on the hub as
# well (SPL_TOPIC_WS_CMD stands in for spool-topic-kind.sh --workspaces).
#   9. RED control: a brief with a Discussion: line and no workspace word,
#      whose discussion is ws-x on the hub, went to OTHER on the old code
#  10. unknown (hub silent, no discussion): not on OTHER, the pick is told
#      "?", one line says why; on a box with no list it starts as before
#  11. no box has a list, or the pinned box has none: no hub call
#  12. the answer travels to the far box (SPAWN_LANE_WORKSPACES), which then
#      asks no hub; the far box judges it by its own list
#  13. a role seat and an od pool seat work for no discussion: not asked
#  14. SPL-10081, through the real spool-topic-kind.sh on a fake desk that sees
#      no row of any topic: RED control: the hub names an allowed workspace and
#      the lane was held; now it starts. Held still: the refused workspace, one
#      of two refused, no answer, an answer without the names or about another
#      topic, a brief that only claims t1; the HOLD line names the discussion
#      and who was asked. The brief's and the row's discussion are both judged
# SPL-9042: a box whose limits do not read ({bad}) and a hand pin (SPAWN_BOX).
#  15. RED control: a pin to it of a brief that names a workspace (ws-x, t1,
#      unknown) started there; now one HOLD line, exit 10. CONTROL a brief with
#      no workspace starts, as when no limits read; only the other box bad, or
#      no entry: starts; a respawn and a role seat are not held
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK SPAWN_BOX_PICK_CMD SPAWN_ORC_RUN SPAWN_PICK_HOP_CMD BOX_PICK_WORKSPACES BOX_PICK_CNF SPAWN_REUSE_ID SPAWN_LANE_TOPIC SPAWN_LANE_WORKSPACES
SW="$T_SCRIPTS/spawn-window.sh"
HERE_BOX=box-a OTHER=box-b
export SPOOL_DESK_BOX="$HERE_BOX" SPL_PRIVATE_CNF="$T_TMP/no-overlay.yaml" SPL_PRIVATE_WARN=0
mkdir -p "$SPOOL_ROOT/dispatch" "$T_TMP/bin" "$T_TMP/wd"
printf '%s\n' LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 LEASE_ORCH=c-001 LEASE_FLEET=main \
  "LEASE_PRIORITY=$HERE_BOX,$OTHER" > "$SPOOL_ROOT/dispatch/lease.conf"
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
cat > "$T_TMP/bin/pick" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\${BOX_PICK_WORKSPACES:-}" > "$T_TMP/pick.ws"
printf '%s\n' "\$PICK_OUT"
STUB
cat > "$T_TMP/bin/remote" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$T_TMP/remote.calls"
echo "\${SPAWN_LANE_WORKSPACES-<unset>}" > "$T_TMP/remote.ws"
[ "\${REMOTE_RC:-0}" = 0 ] || { echo "spawn-remote: no reply" >&2; exit "\$REMOTE_RC"; }
echo "c-200@\$2 %9"
STUB
# the hub's answer per discussion: "<uuid> <workspace>" lines in topics.map
cat > "$T_TMP/bin/topicws" <<STUB
#!/usr/bin/env bash
echo "\$1" >> "$T_TMP/hub.calls"
w="\$(sed -n "s/^\$1 //p" "$T_TMP/topics.map")"
[ -n "\$w" ] || exit 3
printf '%s\n' "\$w"
STUB
chmod +x "$T_TMP/bin/"*
export SPL_TOPIC_WS_CMD="$T_TMP/bin/topicws"
export SPAWN_BOX_PICK_CMD="$T_TMP/bin/pick" SPAWN_REMOTE_CMD="$T_TMP/bin/remote" BOX_PICK_CNF="$T_TMP/cnf.yaml"
export PICK_OUT="pick=$OTHER reason=$OTHER is the first box in order below its low mark (3% < 50%)"
cnf() {  # [per_box flow map]
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [%s, %s]\n' "$HERE_BOX" "$OTHER" > "$T_TMP/cnf.yaml"
  [ -z "${1:-}" ] || printf '    pick:\n      per_box: %s\n' "$1" >> "$T_TMP/cnf.yaml"
}
U=2405a5ac-0f15-457a-85ae-afc6b969cd64 UT=11111111-0f15-457a-85ae-afc6b969cd64 UQ=22222222-0f15-457a-85ae-afc6b969cd64
printf '%s\n' "$U ws-x" "$UT t1" > "$T_TMP/topics.map"
brief() {  # FILE WORKSPACE-WORD
  local U="$U"; [ "$2" = ws-x ] || U="$UT"
  printf '%s\n' "# Lane brief: fix one thing" "Topic: $U ($2, the owner's; context only, you post in NO topic)" \
    "Discussion: $U" "Issue: SPL-1" > "$1"
}
brief "$T_TMP/ws.md" ws-x; brief "$T_TMP/t1.md" t1
printf '%s\n' "# Lane brief" "Issue: SPL-1" > "$T_TMP/none.md"
for i in "x $U" "t $UT" "q $UQ"; do printf '%s\n' "# Lane brief" "Issue: SPL-1" "Discussion: ${i#* }" > "$T_TMP/d-${i%% *}.md"; done
spawn() {  # BRIEF -> OUT, RC
  rm -f "$T_TMP/remote.calls" "$T_TMP/pick.ws" "$T_TMP/hub.calls" "$T_TMP/remote.ws"
  OUT="$(bash "$SW" claude auto "$T_TMP/wd" "$1" 2>&1)"; RC=$?
}
went_there() { [ "$RC" = 0 ] && grep -q -- "--box $OTHER claude auto" "$T_TMP/remote.calls" 2>/dev/null; }
held() {  # BOX
  [ "$RC" = 10 ] && [[ "$OUT" == *"HOLD auto: workspace ws-x never runs on $1 (its never_workspaces; SPL-8884). Queue it; nothing was spawned."* ]] && [ ! -e "$T_TMP/remote.calls" ]
}

cnf "{$OTHER: {never_workspaces: [ws-x]}}"
# 1.
spawn "$T_TMP/ws.md"
if held "$OTHER"; then ok "1. a ws-x brief, $OTHER the only box with room: HOLD (exit 10), no remote call"
else nok "1. rc=$RC remote=$(cat "$T_TMP/remote.calls" 2>/dev/null) out=$OUT"; fi
# 2.
[ "$(cat "$T_TMP/pick.ws" 2>/dev/null)" = ws-x ] && ok "2. the pick got BOX_PICK_WORKSPACES=ws-x" || nok "2. pick saw '$(cat "$T_TMP/pick.ws" 2>/dev/null)'"
# 3.
rm -f "$T_TMP/remote.calls"; OUT="$(SPAWN_BOX="$OTHER" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
held "$OTHER" && ok "3a. a SPAWN_BOX pin on $OTHER holds too" || nok "3a. rc=$RC out=$OUT"
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
export PICK_OUT="pick=$HERE_BOX reason=$HERE_BOX is the first box in order below its low mark (3% < 50%)"
spawn "$T_TMP/ws.md"
held "$HERE_BOX" && ok "3b. this box, picked, holds too" || nok "3b. rc=$RC out=$OUT"
export PICK_OUT="pick=$OTHER reason=$OTHER is the first box in order below its low mark (3% < 50%)"
cnf "{$OTHER: {never_workspaces: [ws-x]}}"
# 4.
spawn "$T_TMP/t1.md"; went_there && ok "4a. CONTROL a t1 brief still goes to $OTHER" || nok "4a. rc=$RC out=$OUT"
[ -z "$(cat "$T_TMP/pick.ws" 2>/dev/null)" ] || [ "$(cat "$T_TMP/pick.ws")" = t1 ] && ok "4b. its pick got t1 only" || nok "4b. $(cat "$T_TMP/pick.ws")"
cnf; spawn "$T_TMP/none.md"; went_there && ok "4c. CONTROL a brief naming no workspace goes to $OTHER, which has no list" || nok "4c. rc=$RC out=$OUT"
OUT="$(SPAWN_REUSE_ID=1 bash -c '. "'"$T_SCRIPTS"'/../../../../../lib/bash/funcs/spl-box-limits.func.sh"; spl_brief_workspaces "'"$T_TMP/ws.md"'"')"
[ "$OUT" = ws-x ] && ok "4d. the brief reads ws-x (the lib alone)" || nok "4d. $OUT"
# 5.
cnf; printf 'box_pick:\n  - %s never_workspaces=ws-q,ws-x\n' "$OTHER" > "$T_TMP/ov.yaml"
rm -f "$T_TMP/remote.calls"; OUT="$(SPL_PRIVATE_CNF="$T_TMP/ov.yaml" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
held "$OTHER" && ok "5. the private overlay's box_pick item holds it like the cnf" || nok "5. rc=$RC out=$OUT"
# 6.
cnf '[not-a-map]'
spawn "$T_TMP/ws.md"
[ "$RC" = 10 ] && [[ "$OUT" == *"HOLD auto: the per-box limits do not read"* ]] && [ ! -e "$T_TMP/remote.calls" ] &&
  ok "6a. limits that do not read hold a ws-x brief (fail closed)" || nok "6a. rc=$RC out=$OUT"
spawn "$T_TMP/none.md"; went_there && ok "6b. CONTROL a brief naming no workspace is not judged" || nok "6b. rc=$RC out=$OUT"
# 7.
fell_back() {  # the fallback ran: asked OTHER, then went on to the local start
  [[ "$OUT" == *"did not start (spawn-remote exit $1"*"starting here instead"* ]] && [ -e "$T_TMP/remote.calls" ]
}
held_here() {  # REMOTE-RC
  [ "$RC" = 10 ] && [[ "$OUT" == *"HOLD auto: workspace ws-x never runs on $HERE_BOX (its never_workspaces; SPL-8884)"* ]] &&
    [[ "$OUT" != *"starting here instead"* ]] && grep -q -- "--box $OTHER claude auto" "$T_TMP/remote.calls" 2>/dev/null
}
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
for r in 5 4 3; do
  REMOTE_RC=$r spawn "$T_TMP/ws.md"
  held_here "$r" && ok "7a. this box refuses ws-x, the spawn on $OTHER did not start (exit $r): HOLD exit 10, no local start" ||
    nok "7a. exit $r: rc=$RC out=$OUT"
done
REMOTE_RC=5 spawn "$T_TMP/t1.md"
fell_back 5 && ok "7b. CONTROL a t1 brief still falls back here" || nok "7b. rc=$RC out=$OUT"
cnf "{$HERE_BOX: {never_workspaces: [ws-q]}}"
REMOTE_RC=5 spawn "$T_TMP/ws.md"
fell_back 5 && ok "7c. CONTROL a never_workspaces without ws-x still falls back here" || nok "7c. rc=$RC out=$OUT"
# 8.
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
rm -f "$T_TMP/remote.calls"; OUT="$(SPAWN_REUSE_ID=1 bash "$SW" claude c-200 "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
[ "$RC" != 10 ] && [[ "$OUT" != *"never runs on"* ]] && [[ "$OUT" == *"no tmux session"* ]] && [ ! -e "$T_TMP/remote.calls" ] &&
  ok "8. a respawn (SPAWN_REUSE_ID=1) of a ws-x brief keeps this box, which refuses ws-x: not held, goes on to the local start" ||
  nok "8. rc=$RC out=$OUT"
# 9.
hub_calls() { [ -e "$T_TMP/hub.calls" ] && wc -l < "$T_TMP/hub.calls" | tr -d ' ' || echo 0; }
cnf "{$OTHER: {never_workspaces: [ws-x]}}"
spawn "$T_TMP/d-x.md"
held "$OTHER" && ok "9a. a brief with no workspace word, its discussion in ws-x on the hub: HOLD, no remote call" ||
  nok "9a. rc=$RC remote=$(cat "$T_TMP/remote.calls" 2>/dev/null) out=$OUT"
eq "9b. the pick was told ws-x" ws-x "$(cat "$T_TMP/pick.ws" 2>/dev/null)"
spawn "$T_TMP/d-t.md"
went_there && ok "9c. CONTROL a discussion in t1 goes to $OTHER" || nok "9c. rc=$RC out=$OUT"
OUT="$(SPAWN_LANE_TOPIC="$U" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/none.md" 2>&1)"; RC=$?
[ "$RC" = 10 ] && [[ "$OUT" == *"workspace ws-x never runs on $OTHER"* ]] && ok "9d. the row's own discussion (SPAWN_LANE_TOPIC) counts when the brief names none" || nok "9d. rc=$RC out=$OUT"
spawn "$T_TMP/d-x.md"; OUT="$(SPAWN_BOX="$OTHER" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/d-x.md" 2>&1)"; RC=$?
held "$OTHER" && ok "9e. a SPAWN_BOX pin (a second reviewer seat, a fall-over's box) on $OTHER holds too" || nok "9e. rc=$RC out=$OUT"
# 10.
held_unknown() {  # BOX
  [ "$RC" = 10 ] && [[ "$OUT" == *"HOLD auto: a lane whose workspace is unknown never runs on $1 (its never_workspaces; SPL-9384). Queue it; nothing was spawned."* ]] && [ ! -e "$T_TMP/remote.calls" ]
}
spawn "$T_TMP/d-q.md"
held_unknown "$OTHER" && ok "10a. the hub names no workspace for the discussion: not on $OTHER" || nok "10a. rc=$RC out=$OUT"
eq "10b. the pick was told the workspace is unknown" "?" "$(cat "$T_TMP/pick.ws" 2>/dev/null)"
eq "10c. one line gives the reason" 1 "$(grep -c "workspace unknown: the hub names none for discussion $UQ" <<<"$OUT")"
spawn "$T_TMP/none.md"
held_unknown "$OTHER" && [[ "$OUT" == *"workspace unknown: no discussion"* ]] && ok "10d. no discussion at all: not on $OTHER, the reason says so" || nok "10d. rc=$RC out=$OUT"
PICK_WAS="$PICK_OUT"; export PICK_OUT="pick=$OTHER reason=x"; cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
spawn "$T_TMP/d-q.md"; went_there && ok "10e. unknown, and $OTHER has no list: it goes there" || nok "10e. rc=$RC out=$OUT"
export PICK_OUT="$PICK_WAS"
# 11.
cnf; spawn "$T_TMP/d-x.md"; went_there && [ "$(hub_calls)" = 0 ] && ok "11a. no box has a list: as before, no hub call" || nok "11a. rc=$RC calls=$(hub_calls) out=$OUT"
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"; rm -f "$T_TMP/hub.calls" "$T_TMP/remote.calls"
OUT="$(SPAWN_BOX="$OTHER" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/d-x.md" 2>&1)"; RC=$?
went_there && [ "$(hub_calls)" = 0 ] && ok "11b. pinned to $OTHER, which has no list: no hub call" || nok "11b. rc=$RC calls=$(hub_calls) out=$OUT"
# 12.
cnf "{$OTHER: {never_workspaces: [ws-x]}}"; spawn "$T_TMP/d-t.md"
eq "12a. the far box is handed the answer" t1 "$(cat "$T_TMP/remote.ws" 2>/dev/null)"
eq "12b. one hub call, not one per check" 1 "$(hub_calls)"
far() {  # WORKSPACES: this box serves another box's request (the orch lease is held there)
  rm -f "$T_TMP/hub.calls" "$T_TMP/remote.calls"; echo "c-001@$OTHER 1" > "$SPOOL_ROOT/dispatch/lease.orch"
  OUT="$(env ${1:+SPAWN_LANE_WORKSPACES="$1"} bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/d-q.md" 2>&1)"; RC=$?
  echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
}
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
far t1; [ "$RC" != 10 ] && [[ "$OUT" == *"no tmux session"* ]] && [ "$(hub_calls)" = 0 ] && ok "12c. serving a request that says t1: starts here, no hub call" || nok "12c. rc=$RC calls=$(hub_calls) out=$OUT"
far ws-x; held "$HERE_BOX" && ok "12d. serving one that says ws-x: HOLD" || nok "12d. rc=$RC out=$OUT"
far ""; held_unknown "$HERE_BOX" && [ "$(hub_calls)" = 1 ] && ok "12e. serving one that says nothing: this box asks the hub itself, unknown holds" || nok "12e. rc=$RC calls=$(hub_calls) out=$OUT"
# 13.
rm -f "$T_TMP/hub.calls"
OUT="$(bash "$SW" claude c-001 "$T_TMP/wd" "$T_TMP/none.md" 2>&1)"; RC=$?
[ "$RC" != 10 ] && [ "$(hub_calls)" = 0 ] && ok "13a. a role seat is not judged as unknown" || nok "13a. rc=$RC out=$OUT"
OUT="$(SPAWN_BOX_PICK=0 SPAWN_PLACE_MAP_CMD="echo" bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/none.md" od-c-1 2>&1)"; RC=$?
[ "$RC" != 10 ] && ok "13b. an od pool seat is not judged as unknown" || nok "13b. rc=$RC out=$OUT"
# 14.
st="$T_TMP/state"; mkdir -p "$st/prd/desk/t1/$HERE_BOX/spool/.hub"
cat > "$T_TMP/bin/spool" <<'STUB'
#!/usr/bin/env bash
[ "$1" = lane ] || exit 0   # hub-tail: the hub answers, no row this box may see
echo "$*" >> "${0%/bin/spool}/lane.calls"
t="$6"; w="$(sed -n "s/^$t //p" "${0%/bin/spool}/hub.map")"
[ "$w" != silent ] || exit 1
case "$w" in
  other) t=00000000-0000-4000-8000-000000000000 w='"t1"' ;;
  old) printf '{"fleet":"main","lanes":[],"topic":"%s"}\n' "$t"; exit 0 ;;
esac
printf '{"fleet":"main","lanes":[],"topic":"%s","topic_workspaces":[%s]}\n' "$t" "$w"
STUB
chmod +x "$T_TMP/bin/spool"
env SPOOL_ROOT=/x SPOOL_KEYS_DIR=/x SPOOL_PINS_DIR=/x SPOOL_BOX_ID="$HERE_BOX" SPOOL_HUB_URL=http://127.0.0.1:9 SPOOL_TENANT=t1 \
  bash -c 'exec -a "spool hub-run" sleep 120' & side=$!
sleep 0.2; echo "$side" > "$st/prd/desk/t1/$HERE_BOX/spool/.hub/hub-run.pid"
cnf "{$OTHER: {never_workspaces: [ws-x]}}"
hub() {  # ANSWER FOR $UQ, BRIEF, [row's discussion]
  printf '%s\n' "$UQ $1" "$U \"ws-x\"" > "$T_TMP/hub.map"; rm -f "$T_TMP/remote.calls" "$T_TMP/lane.calls"
  OUT="$(env -u SPL_TOPIC_WS_CMD SPOOL_FLEET_ENV=prd SPOOL_FLEET_TENANT=t1 SPOOL_FLEET_STATE_ROOT="$st" SPOOL_FLEET_BIN="$T_TMP/bin/spool" \
    ${3:+SPAWN_LANE_TOPIC="$3"} bash "$SW" claude auto "$T_TMP/wd" "$2" 2>&1)"; RC=$?
}
hub '"t1"' "$T_TMP/d-q.md"
went_there && ok "14a. no desk sees the discussion, the hub says t1: started on $OTHER" || nok "14a. rc=$RC out=$OUT"
eq "14b. one read of the hub, for this topic" "lane --fleet main --archived --topic $UQ" "$(cat "$T_TMP/lane.calls" 2>/dev/null)"
hub '"ws-x"' "$T_TMP/d-q.md"; held "$OTHER" && ok "14c. the hub says ws-x: held" || nok "14c. rc=$RC out=$OUT"
hub '"t1","ws-x"' "$T_TMP/d-q.md"; held "$OTHER" && ok "14d. in two workspaces, one refused: held" || nok "14d. rc=$RC out=$OUT"
printf '%s\n' "# Lane brief" "Issue: SPL-1" "Workspace: t1" "Discussion: $UQ (t1, claimed)" > "$T_TMP/claim.md"
for a in silent '' old other '"T1 x"'; do
  hub "$a" "$T_TMP/claim.md"
  held_unknown "$OTHER" && ok "14e. the hub's answer is [$a], the brief claims t1: held" || nok "14e. [$a] rc=$RC out=$OUT"
done
[[ "$OUT" == *"HOLD auto: "*"Why unknown: the hub names none for discussion $UQ (asked: this box's desks, then the hub's workspace read)."* ]] &&
  ok "14f. the HOLD line names the discussion and who was asked" || nok "14f. $OUT"
hub '"t1"' "$T_TMP/d-q.md" "$U"; held "$OTHER" && ok "14g. the brief's discussion is t1, the row's is ws-x: held" || nok "14g. rc=$RC out=$OUT"
cnf; hub '"t1"' "$T_TMP/d-q.md"
went_there && [ ! -e "$T_TMP/lane.calls" ] && ok "14h. no box has a list: no read" || nok "14h. rc=$RC out=$OUT"
kill "$side" 2>/dev/null
# 15.
held_bad() {  # BOX WORKSPACES
  [ "$RC" = 10 ] && [ "$(grep -c 'HOLD' <<<"$OUT")" = 1 ] && [ ! -e "$T_TMP/remote.calls" ] &&
    [[ "$OUT" == *"HOLD auto: the limits of box $1 do not read (max_lanes is not a whole number), so it cannot be cleared for workspace $2 (SPL-9042). Queue it; nothing was spawned."* ]]
}
pin() {  # BOX BRIEF [VAR=VALUE ...]
  rm -f "$T_TMP/remote.calls"; OUT="$(env SPAWN_BOX="$1" "${@:3}" bash "$SW" claude auto "$T_TMP/wd" "$2" 2>&1)"; RC=$?
}
cnf "{$OTHER: {max_lanes: x}}"
pin "$OTHER" "$T_TMP/ws.md"
held_bad "$OTHER" ws-x && ok "15a. RED control: a pin to $OTHER, whose limits do not read, holds a ws-x brief" || nok "15a. rc=$RC out=$OUT"
pin "$OTHER" "$T_TMP/t1.md"; held_bad "$OTHER" t1 && ok "15b. and a t1 brief" || nok "15b. rc=$RC out=$OUT"
pin "$OTHER" "$T_TMP/none.md" SPAWN_LANE_WORKSPACES='?'; held_bad "$OTHER" '?' && ok "15c. and an unknown workspace" || nok "15c. rc=$RC out=$OUT"
pin "$OTHER" "$T_TMP/none.md"; went_there && ok "15d. CONTROL a brief naming no workspace starts, as when no limits read" || nok "15d. rc=$RC out=$OUT"
cnf "{$HERE_BOX: {max_lanes: x}, $OTHER: {never_workspaces: [ws-q]}}"
pin "$OTHER" "$T_TMP/ws.md"; went_there && ok "15e. CONTROL only the other box is bad: $OTHER judges by its own list" || nok "15e. rc=$RC out=$OUT"
cnf "{$HERE_BOX: {max_lanes: x}}"
pin "$OTHER" "$T_TMP/ws.md"; went_there && ok "15f. CONTROL $OTHER has no entry: it starts" || nok "15f. rc=$RC out=$OUT"
cnf "{$HERE_BOX: {max_lanes: x}}"
rm -f "$T_TMP/remote.calls"; OUT="$(SPAWN_REUSE_ID=1 bash "$SW" claude c-200 "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
[ "$RC" != 10 ] && [[ "$OUT" == *"no tmux session"* ]] && ok "15g. a respawn on this box, whose limits do not read, is not held" || nok "15g. rc=$RC out=$OUT"
OUT="$(bash "$SW" claude c-001 "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
[ "$RC" != 10 ] && ok "15h. a role seat is not held" || nok "15h. rc=$RC out=$OUT"
t_done
