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
#      box, no "starting here instead", no local start; CONTROL an empty
#      never_workspaces, or a t1 brief, still falls back here
#   8. a respawn (SPAWN_REUSE_ID=1) keeps its box, even one that refuses
#      ws-x: not held (the bypass in sw_ws_check)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK SPAWN_BOX_PICK_CMD SPAWN_ORC_RUN SPAWN_PICK_HOP_CMD BOX_PICK_WORKSPACES BOX_PICK_CNF SPAWN_REUSE_ID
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
[ "\${REMOTE_RC:-0}" = 0 ] || { echo "spawn-remote: no reply" >&2; exit "\$REMOTE_RC"; }
echo "c-200@\$2 %9"
STUB
chmod +x "$T_TMP/bin/"*
export SPAWN_BOX_PICK_CMD="$T_TMP/bin/pick" SPAWN_REMOTE_CMD="$T_TMP/bin/remote" BOX_PICK_CNF="$T_TMP/cnf.yaml"
export PICK_OUT="pick=$OTHER reason=$OTHER is the first box in order below its low mark (3% < 50%)"
cnf() {  # [per_box flow map]
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [%s, %s]\n' "$HERE_BOX" "$OTHER" > "$T_TMP/cnf.yaml"
  [ -z "${1:-}" ] || printf '    pick:\n      per_box: %s\n' "$1" >> "$T_TMP/cnf.yaml"
}
U=2405a5ac-0f15-457a-85ae-afc6b969cd64
brief() {  # FILE WORKSPACE-WORD
  printf '%s\n' "# Lane brief: fix one thing" "Topic: $U ($2, the owner's; context only, you post in NO topic)" \
    "Discussion: $U" "Issue: SPL-1" > "$1"
}
brief "$T_TMP/ws.md" ws-x; brief "$T_TMP/t1.md" t1
printf '%s\n' "# Lane brief" "Issue: SPL-1" > "$T_TMP/none.md"
spawn() {  # BRIEF -> OUT, RC
  rm -f "$T_TMP/remote.calls" "$T_TMP/pick.ws"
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
spawn "$T_TMP/none.md"; went_there && ok "4c. CONTROL a brief naming no workspace goes to $OTHER" || nok "4c. rc=$RC out=$OUT"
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
cnf "{$HERE_BOX: {never_workspaces: []}}"
REMOTE_RC=5 spawn "$T_TMP/ws.md"
fell_back 5 && ok "7c. CONTROL an empty never_workspaces still falls back here" || nok "7c. rc=$RC out=$OUT"
# 8.
cnf "{$HERE_BOX: {never_workspaces: [ws-x]}}"
rm -f "$T_TMP/remote.calls"; OUT="$(SPAWN_REUSE_ID=1 bash "$SW" claude c-200 "$T_TMP/wd" "$T_TMP/ws.md" 2>&1)"; RC=$?
[ "$RC" != 10 ] && [[ "$OUT" != *"never runs on"* ]] && [[ "$OUT" == *"no tmux session"* ]] && [ ! -e "$T_TMP/remote.calls" ] &&
  ok "8. a respawn (SPAWN_REUSE_ID=1) of a ws-x brief keeps this box, which refuses ws-x: not held, goes on to the local start" ||
  nok "8. rc=$RC out=$OUT"
t_done
