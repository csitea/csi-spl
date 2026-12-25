#!/usr/bin/env bash
# test-spawn-ask-claim.sh — SPL-7233: one spawn request never starts two seats.
# On 2026-12-03 a hand placement on one box and a request served there from
# another (spawn-remote --serve) took no claim on the ask between them, and
# both started a seat: c-483/c-484, then c-517/c-518 (c-518 retired 3 s later).
# spawn-window.sh now claims the ask at the hub first (do_spl_spawn_claim, the
# hub's ack) and refuses when another placer holds it or already placed it.
# The real spawn-window and the real ./run action run here; the hub is a stub
# with the hub's ack gate (store.askGate: an ack by another holder of an acked
# ask is ask_held, any op on a closed ask is ask_closed).
#   1. two placers, one ask, found by its slug: the first starts its seat, the
#      second is REFUSED (exit 16) with one line naming the first placer, and
#      starts nothing (RED before SPL-7233: both started)
#   2. the second placer with the ask id (the far box's serve): refused the same way
#   3. once placed (done "placed: <ID>@<box>"), a late placer by slug or by id
#      is refused, naming the seat (the lane map and queue lag minutes)
#   4. CONTROL two different asks both place, each claimed by its placer
#   5. CONTROL no ask carries the slug (an ad hoc spawn) and no fleet: placed, no claim
#   6. a claim from the queue whose spawn does not start goes back in line;
#      the ask the placer held before (the placer's own ack) is left acked
#   7. a hand-<box>- pin matches both ways: the placer's slug is a pin of a
#      bare ask slug, or a pin of another box (R7 W1: only the hub side was read)
#   8. the refusal reads the spool CLI's "hub refused: <token> (<detail>)":
#      no stray ")", the state and the first placer kept (R7 W2); cases 1-3
#      read it too
#   9. a refusal on the far box (spawn-remote exit 16) is exit 16 here: no
#      exit 8, no start here instead, so no caller retries it (R7 W3)
#  10. SPL-7619: a seat that closed releases its claim: an ask placed to a
#      seat retired since (this box's record) or whose hub lane row is done
#      since lets its re-seat start, by slug and by id (RED before: refused,
#      a-620@sat 2026-12-10); a seat still live, a row done BEFORE the
#      placement, or a hub that does not answer still refuses
#  11. SPL-8310: PRIO-01 first: a hand placement (by slug or ask id) of a
#      priority 5 ask is REFUSED (exit 16) while a priority 1 row is queued,
#      naming it (RED before: started); CONTROLS: the priority 1 ask starts,
#      the priority 5 ask starts once none is queued, an ask the placer
#      already acked is not judged again; a priority 1 row acked off the
#      queue and not placed yet still refuses it (R7 c-221 W5)
#  12. SPL-8402: the only priority 1 row is held on its After: key (its hub
#      hold reason): a priority 5 hand placement starts (RED on e9edcd80e0:
#      refused, 2026-12-18); CONTROL: a second priority 1 row that can start
#      still refuses the far box's serve, naming only that row
#  13. SPL-9543: a claim from the queue whose seat starts closes its ask
#      "placed: <ID>@<box>" itself (RED before: it stayed acked, and the
#      placer's "one at a time" held the whole queue, 2026-12-25); CONTROLS:
#      an ask the placer acked before is left for the placer to close; a
#      close the hub does not take is one WARN, the seat still started (exit 0)
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_tmux
unset LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK_CMD SPAWN_ASK_ID SPAWN_ASK_BY \
  SPAWN_ORC_RUN SPAWN_ISSUE SPAWN_ISSUE_CREATE SPAWN_ISSUE_CMD SPAWN_REUSE_ID SPAWN_LANE_TOPIC SPAWN_ASK_CLAIM SPAWN_ASK_CLAIM_CMD REPORT_TO
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPAWN_START_CHECK=0 SPAWN_BOX=local SPAWN_HUB_DNS_CMD="echo uplink-dns ok stub"
SW="$T_SCRIPTS/spawn-window.sh"
mkdir -p "$T_TMP/work" "$T_TMP/hub" "$SPOOL_ROOT/dispatch"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$SPOOL_ROOT/dispatch/lease.conf"
printf '# Brief\n\n## Task\nDo it.\n' >"$T_TMP/brief.md"
export ASKS_HUB_CMD="$T_TMP/hub.py" HUB_FILE="$T_TMP/hub/main.json" SPOOL_DESK_BOX=box-a

# The hub stub: list (--all), ack, done, queue on one JSON file, with the
# hub's gate (csi-spl-api .../store/fleet_ask.go askGate, UpdateFleetAsk).
cat >"$T_TMP/hub.py" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]; op = a[1]; kv = {}; i = 2
if a[0] == "lane":
    lf = os.environ.get("LANE_FILE", "")
    if os.environ.get("LANE_DOWN"): print("hub down", file=sys.stderr); sys.exit(1)
    print(open(lf).read() if lf and os.path.exists(lf) else '{"fleet":"main","lanes":[]}'); sys.exit(0)
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
p = os.environ["HUB_FILE"]; rows = json.load(open(p)) if os.path.exists(p) else []
OPEN = ("open", "acked", "queued", "paused")
now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
def answer(sel): print(json.dumps({"fleet": "main", "asks": sel})); sys.exit(0)
# the spool CLI's HubError (csi-spl-api .../hubclient/hubclient.go): "hub refused: <token> (<detail>)"
def refuse(code, st, msg): print("hub refused: %s (%s)" % (code, msg), file=sys.stderr); sys.exit(1)
if op == "list": answer([r for r in rows if kv.get("all") or r["state"] in OPEN])
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if r["state"] not in OPEN: refuse("ask_closed", 409, "already %s by %s: %s" % (r["state"], r["closed_by"], r["reason"]))
    if op == "ack":
        if r["state"] == "acked" and r["acked_by"] != kv["by"]: refuse("ask_held", 409, "held by " + r["acked_by"])
        r["state"], r["acked_by"] = "acked", kv["by"]
    elif op == "done": r["state"], r["closed_by"], r["reason"] = "done", kv["by"], kv.get("reason", "")
    elif op == "queue": r["state"] = "queued"
    else: refuse("bad_frame", 400, "ask_op")
    r["updated_at"] = now; json.dump(rows, open(p, "w")); answer([r])
refuse("unknown_ask", 404, "no such ask in this fleet")
STUB
chmod +x "$T_TMP/hub.py"
# SPL-9543: a close "placed:" the hub does not take (the seam of do_spl_spawn_placed)
printf '#!/usr/bin/env bash\necho "hub refused: ask_closed (stub)"\nexit 1\n' >"$T_TMP/close-refused"; chmod +x "$T_TMP/close-refused"
A1=11111111-1111-4111-8111-111111111111 A2=22222222-2222-4222-8222-222222222222
A3=33333333-3333-4333-8333-333333333333 A4=44444444-4444-4444-8444-444444444444
row() {  # ID PLACEMENT STATE [ACKED_BY]
  printf '{"ask_id":"%s","role":"orch","kind":"task","from":"c-002@box-a","topic":"dispatch-x","summary":"s","state":"%s","acked_by":"%s","closed_by":"","reason":"","placement":"%s","class":"bug","updated_at":"%s"}' \
    "$1" "$3" "${4:-}" "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
hub_reset() { printf '[%s]\n' "$(IFS=,; echo "$*")" >"$HUB_FILE"; }
hub() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | "\(.state) \(.acked_by) \(.closed_by)"' "$HUB_FILE"; }
sw() {  # ID SLUG [ENV...] -> stdout+stderr in $T_TMP/o, rc in $RC
  local id="$1" slug="$2"; shift 2
  env LANE_FLEET=main "$@" bash "$SW" claude "$id" "$T_TMP/work" "$T_TMP/brief.md" ${slug:+"$slug"} >"$T_TMP/o" 2>&1; RC=$?
}
started() { grep -qE "^$1 %[0-9]+$" "$T_TMP/o"; }
no_seat() { ! grep -qE "^$1 %" "$T_TMP/o" && ! test -d "$SPOOL_ROOT/$1"; }

# ---- 1. two placers, one ask, by its slug -----------------------------------------
hub_reset "$(row "$A1" claude:hand-box-a-dup-seat queued)"
# its close "placed:" not taken (SPL-9543, case 13): the claim still holds, as while a start runs
sw c-301 hand-box-a-dup-seat SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a SPAWN_ASK_PLACED_CMD="$T_TMP/close-refused"
eq "1. the first placer: exit 0" 0 "$RC"
check "1. ... its seat c-301 started" started c-301
eq "1. ... the ask is held by the first placer" "acked c-001@box-a " "$(hub "$A1")"
sw c-302 hand-box-a-dup-seat SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b
eq "1. the second placer of the same ask: exit 16" 16 "$RC"
check "1. ... no second seat started" no_seat c-302
eq "1. ... one REFUSED line, naming the first placer" \
  "spawn-window: REFUSED hand-box-a-dup-seat: ask 11111111 is already being placed by c-001@box-a: not starting a second seat (hub claim, SPL-7233); nothing was spawned" \
  "$(grep 'REFUSED' "$T_TMP/o")"
eq "1. ... and the ask stays the first placer's" "acked c-001@box-a " "$(hub "$A1")"

# ---- 2. the second placer names the ask (the far box's serve) ---------------------
sw c-303 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A1"
eq "2. the serve's placer with the ask id: exit 16" 16 "$RC"
has "2. ... naming the first placer" "ask 11111111 is already being placed by c-001@box-a" "$(cat "$T_TMP/o")"
check "2. ... no seat started" no_seat c-303

# ---- 3. a late placer after the ask was placed ------------------------------------
"$T_TMP/hub.py" ask "done" --fleet main --id "$A1" --by c-001@box-a --reason "placed: c-301@box-a" >/dev/null
sw c-304 hand-box-a-dup-seat SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b
eq "3. a late placer by slug: exit 16" 16 "$RC"
has "3. ... naming the seat" "ask 11111111 was already placed: c-301@box-a (closed by c-001@box-a at" "$(cat "$T_TMP/o")"
sw c-305 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A1"
eq "3. a late placer by id: exit 16" 16 "$RC"
has "3. ... naming the seat" "ask 11111111 is already done by c-001@box-a: placed: c-301@box-a" "$(cat "$T_TMP/o")"
jq '.[0].updated_at = "2026-01-01T00:00:00Z"' "$HUB_FILE" >"$HUB_FILE.new" && mv "$HUB_FILE.new" "$HUB_FILE"
sw c-306 hand-box-a-dup-seat SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b
eq "3. CONTROL placed before SPAWN_CLAIM_RECENT_MIN (60): the slug is free again (a re-seat), exit 0" 0 "$RC"

# ---- 4. CONTROL two different asks both place -------------------------------------
hub_reset "$(row "$A2" claude:seat-two queued)" "$(row "$A3" claude:seat-three queued)"
sw c-311 seat-two SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "4. CONTROL ask two: exit 0" 0 "$RC"
check "4. ... c-311 started" started c-311
sw c-312 seat-three SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b
eq "4. CONTROL ask three, another placer: exit 0" 0 "$RC"
check "4. ... c-312 started" started c-312
eq "4. ... each ask claimed by its own placer, closed placed by it (SPL-9543)" "done c-001@box-a c-001@box-a|done c-001@box-b c-001@box-b" "$(hub "$A2")|$(hub "$A3")"

# ---- 5. CONTROL nothing to claim --------------------------------------------------
sw c-321 ad-hoc-slug SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "5. CONTROL no ask carries the slug: exit 0, placed" 0 "$RC"
check "5. ... c-321 started" started c-321
rm -f "$SPOOL_ROOT/dispatch/lease.conf"
sw c-322 seat-two SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b LANE_FLEET=
eq "5. CONTROL no fleet: no claim, placed" 0 "$RC"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$SPOOL_ROOT/dispatch/lease.conf"

# ---- 6. a spawn that does not start gives the claim back --------------------------
hub_reset "$(row "$A4" claude:seat-four queued)" "$(row "$A2" claude:seat-two acked c-001@box-a)"
sw c-301 seat-four SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "6. the id is taken (c-301): exit 3" 3 "$RC"
eq "6. ... the ask it took from the queue is back in line" "queued c-001@box-a " "$(hub "$A4")"
has "6. ... and says so" "ask 44444444 is back in line" "$(cat "$T_TMP/o")"
sw c-301 seat-two SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "6. CONTROL an ask this placer held before the spawn (the placer's ack): exit 3" 3 "$RC"
eq "6. ... stays acked: the placer puts it back itself" "acked c-001@box-a " "$(hub "$A2")"

# ---- 7. a hand-<box>- pin matches both ways (R7 W1) -------------------------------
hub_reset "$(row "$A1" claude:plain-slug acked c-001@box-b)" "$(row "$A2" claude:hand-boxb-pinned acked c-001@box-b)"
sw c-331 hand-boxa-plain-slug SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "7. the placer pins a bare ask slug (hand-boxa-plain-slug): exit 16" 16 "$RC"
has "7. ... naming the first placer" "ask 11111111 is already being placed by c-001@box-b: not starting" "$(cat "$T_TMP/o")"
check "7. ... no seat started" no_seat c-331
sw c-332 hand-boxa-pinned SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "7. the ask is pinned to another box (hand-boxb-pinned): exit 16" 16 "$RC"
has "7. ... naming the first placer" "ask 22222222 is already being placed by c-001@box-b: not starting" "$(cat "$T_TMP/o")"
sw c-333 plain SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "7. CONTROL a slug that is only a part of the bare one (plain): nothing to claim, exit 0" 0 "$RC"

# ---- 8. the hub's refusal detail, read whole (R7 W2) ------------------------------
hub_reset "$(row "$A3" claude:seat-gone declined)"
jq '.[0].closed_by = "c-002@box-a" | .[0].reason = "superseded"' "$HUB_FILE" >"$HUB_FILE.new" && mv "$HUB_FILE.new" "$HUB_FILE"
sw c-341 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A3"
eq "8. a declined ask: exit 16" 16 "$RC"
eq "8. ... one REFUSED line with the state, the closer and the reason, no stray )" \
  "spawn-window: REFUSED c-341: ask 33333333 is already declined by c-002@box-a: superseded: not starting a second seat (hub claim, SPL-7233); nothing was spawned" \
  "$(grep 'REFUSED' "$T_TMP/o")"

# ---- 9. a refusal on the far box is a refusal here (R7 W3) ------------------------
cat >"$T_TMP/remote16" <<'EOF'
#!/usr/bin/env bash
echo "spawn-remote: refused by box-b: spawn-window rc=16: spawn-window: REFUSED x: ask 11111111 is already being placed by c-001@box-b: not starting a second seat (hub claim, SPL-7233); nothing was spawned" >&2
exit 16
EOF
chmod +x "$T_TMP/remote16"
hub_reset "$(row "$A4" claude:seat-four queued)"
sw c-351 seat-four SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a SPAWN_BOX=box-b SPAWN_REMOTE_CMD="$T_TMP/remote16"
eq "9. SPAWN_BOX=box-b, its spawn-window refused (spawn-remote exit 16): exit 16, not 8" 16 "$RC"
check "9. ... no seat here" no_seat c-351
has "9. ... one REFUSED line" "spawn-window: REFUSED seat-four: the spawn on box-b was refused there" "$(cat "$T_TMP/o")"
eq "9. ... the ask this placer took from the queue is back in line" "queued c-001@box-a " "$(hub "$A4")"
hub_reset "$(row "$A4" claude:seat-four queued)"
sw auto seat-four SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a SPAWN_BOX= SPAWN_BOX_PICK=1 \
  SPAWN_BOX_PICK_CMD="echo pick=box-b reason=stub" SPAWN_REMOTE_CMD="$T_TMP/remote16"
eq "9. a picked box refused it: exit 16" 16 "$RC"
check "9. ... and it is not started here instead" bash -c '! grep -qE "^[a-z]-[0-9]+ %" "$1" && ! grep -q "starting here instead" "$1"' _ "$T_TMP/o"

# ---- 10. a seat that closed releases its claim (SPL-7619) --------------------------
# 2026-12-10: a-620@sat died on agy's quota at once; c-001 closed and retired it
# 5 min after its placement, and its re-seat was refused twice by its ask.
export LANE_FILE="$T_TMP/hub/lanes.json"
placed() {  # ASK SLUG SEAT [UPDATED_AT]
  hub_reset "$(row "$1" "agy:$2" "done")"
  jq --arg r "placed: $3" --arg u "${4:-$(date -u -d '-10 minutes' +%FT%TZ)}" '.[0].closed_by = "c-001@box-a" | .[0].reason = $r | .[0].updated_at = $u' \
    "$HUB_FILE" >"$HUB_FILE.new" && mv "$HUB_FILE.new" "$HUB_FILE"
}
lanes() { printf '{"fleet":"main","lanes":[%s]}\n' "$(IFS=,; echo "$*")" >"$LANE_FILE"; }
lane() { printf '{"agent_id":"%s","agent_box":"%s","state":"%s","updated_at":"%s"}' "$1" "$2" "$3" "$4"; }
NOW5="$(date -u -d '-5 minutes' +%FT%TZ)"
placed "$A1" seat-dead a-620@box-b; lanes "$(lane a-620 box-b live "$NOW5")"
sw c-361 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. CONTROL the placed seat is live (hub lane row live): still refused, exit 16" 16 "$RC"
check "10. ... no seat" no_seat c-361
lanes "$(lane a-620 box-b "done" "$NOW5")"
sw c-362 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. RED CONTROL its hub lane row is done since the placement: the re-seat by slug starts, exit 0 (FAILs before: 16)" 0 "$RC"
check "10. ... c-362 started" started c-362
has "10. ... saying why" "spawn-window: ask 11111111 placed a-620@box-b, which closed since (its hub lane row is done since $NOW5)" "$(cat "$T_TMP/o")"
placed "$A1" seat-dead a-620@box-b; lanes "$(lane a-620 box-b "done" "$NOW5")"
sw c-363 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A1"
eq "10. RED CONTROL ... and by its ask id (the far box's serve): exit 0 (FAILs before: 16, ask_closed)" 0 "$RC"
check "10. ... c-363 started" started c-363
lanes "$(lane a-620 box-b "done" "$(date -u -d '-1 hour' +%FT%TZ)")"
sw c-364 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. CONTROL a done row from BEFORE the placement (an older seat of that id): refused, exit 16" 16 "$RC"
lanes "$(lane a-620 box-b "done" "$NOW5")"
LANE_DOWN=1 sw c-365 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. CONTROL the hub does not answer the lane read: refused, exit 16" 16 "$RC"
lanes
placed "$A1" seat-dead a-621@box-a
sw c-366 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. CONTROL a seat of this box with no retire record and no hub row: refused, exit 16" 16 "$RC"
printf 'a-621\tagy\t%%9\t/x/a-621\t%s\t%s\tc-001\n' "$(date -u -d '-20 minutes' +%Y%m%dT%H%M%SZ)" "$(date -u -d '-5 minutes' +%Y%m%dT%H%M%SZ)" >>"$SPOOL_ROOT/registry.retired.tsv"
sw c-367 seat-dead SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "10. RED CONTROL this box retired the seat since its placement: the re-seat starts, exit 0 (FAILs before: 16)" 0 "$RC"
has "10. ... saying why" "which closed since (retired at" "$(cat "$T_TMP/o")"
unset LANE_FILE

# ---- 11. PRIO-01 first (SPL-8310): a hand placement below priority 1 waits --------
# Owner HUM-10 2026-12-17: "DO NOT ENTER INTO THE QUEUE live anything which is
# not 1 IF THERE ARE PRIO-01 Not started". A priority 1 row queued (on any box,
# held or not) refuses the claim of a priority 5 ask that no placer holds yet.
prio() { jq -c --argjson p "$2" '. + {priority: $p}' <<<"$1"; }
hub_reset "$(prio "$(row "$A1" claude:seat-p1 queued)" 1)" "$(prio "$(row "$A2" claude:seat-p5 queued)" 5)"
sw c-371 seat-p5 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "11. RED CONTROL a hand placement of the priority 5 ask while a priority 1 row is queued: exit 16 (FAILs before: 0)" 16 "$RC"
check "11. ... no seat started" no_seat c-371
eq "11. ... one REFUSED line naming the priority 1 row" \
  "spawn-window: REFUSED seat-p5: ask 22222222 is priority 5: PRIO-01 first, priority-1 row(s) not started: 11111111 (claude:seat-p1) (SPL-8310) (hub claim, SPL-7233); nothing was spawned" \
  "$(grep 'REFUSED' "$T_TMP/o")"
eq "11. ... the ask stays queued, unclaimed" "queued  " "$(hub "$A2")"
sw c-372 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A2"
eq "11. ... by its ask id (the far box's serve) too: exit 16" 16 "$RC"
sw c-373 seat-p1 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "11. CONTROL the priority 1 ask itself: exit 0" 0 "$RC"
check "11. ... c-373 started" started c-373
sw c-374 seat-p5 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "11. CONTROL no priority 1 row queued any more (the one placing is started): the priority 5 ask starts, exit 0" 0 "$RC"
check "11. ... c-374 started" started c-374
hub_reset "$(prio "$(row "$A1" claude:seat-p1 queued)" 1)" "$(prio "$(row "$A2" claude:seat-p5 acked c-001@box-a)" 5)"
sw c-375 seat-p5 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "11. CONTROL an ask the placer already acked (it passed the placer's own gate): exit 0" 0 "$RC"
# R7 c-221 W5: a priority 1 row acked off the queue (handed to a placer, not placed yet) is not started either
hub_reset "$(jq -c '. + {enqueued_at: "2026-12-17T10:00:00Z"}' <<<"$(prio "$(row "$A1" claude:seat-p1 acked c-003@box-b)" 1)")" "$(prio "$(row "$A2" claude:seat-p5 queued)" 5)"
sw c-376 seat-p5 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "11. RED CONTROL a priority 1 row acked off the queue, not placed yet: the priority 5 hand placement is refused, exit 16 (FAILs on 195135a9d0: 0)" 16 "$RC"
check "11. ... no seat started" no_seat c-376

# ---- 12. SPL-8402: a priority 1 row that cannot start holds no claim ------------
# 2026-12-18: the only priority 1 rows were held on their After: keys, so no
# hand placement or far box's serve below priority 1 could start anywhere.
# Its brief is on another box: the hub reason its box sent says it is held.
HELD='{"hold_reason": "on sat: held: waiting on SPL-8374: not landed on origin/master; priority 1: does not hold the queue (SPL-8402)"}'
hub_reset "$(jq -c --argjson h "$HELD" '. + $h + {enqueued_at: "2026-12-18T07:00:00Z"}' <<<"$(prio "$(row "$A1" claude:seat-p1 queued)" 1)")" "$(prio "$(row "$A2" claude:seat-p5 queued)" 5)"
sw c-377 seat-p5 SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "12. RED CONTROL the only priority 1 row is held on its After: key: the priority 5 hand placement starts, exit 0 (FAILs on e9edcd80e0: 16)" 0 "$RC"
check "12. ... c-377 started" started c-377
hub_reset "$(jq -c --argjson h "$HELD" '. + $h + {enqueued_at: "2026-12-18T07:00:00Z"}' <<<"$(prio "$(row "$A1" claude:seat-p1 queued)" 1)")" \
  "$(jq -c '. + {enqueued_at: "2026-12-18T07:01:00Z"}' <<<"$(prio "$(row "$A3" claude:seat-p1b queued)" 1)")" "$(prio "$(row "$A2" claude:seat-p5 queued)" 5)"
sw c-378 "" SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-b SPAWN_ASK_ID="$A2"
eq "12. CONTROL a second priority 1 row that can start: the far box's serve of the priority 5 ask is refused, exit 16" 16 "$RC"
has "12. ... naming only the row that can start" "PRIO-01 first, priority-1 row(s) not started: 33333333 (claude:seat-p1b) (SPL-8310)" "$(cat "$T_TMP/o")"


# ---- 13. SPL-9543: the claim from the queue closes its own ask once its seat starts ----
hub_reset "$(row "$A1" claude:seat-self-close queued)" "$(row "$A2" claude:seat-placer-held acked c-001@box-a)" \
  "$(row "$A3" claude:seat-close-refused queued)"
sw c-391 seat-self-close SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "13. a claim from the queue: exit 0" 0 "$RC"
check "13. ... c-391 started" started c-391
eq "13. ... its ask is closed placed by its claimer" "done c-001@box-a c-001@box-a" "$(hub "$A1")"
eq "13. ... as placed: c-391@box-a" "placed: c-391@box-a" "$(jq -r --arg i "$A1" '.[] | select(.ask_id == $i) | .reason' "$HUB_FILE")"
has "13. ... and says so" "spawn-window: ask 11111111 closed placed: c-391@box-a (SPL-9543)" "$(cat "$T_TMP/o")"
sw c-392 seat-placer-held SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a
eq "13. CONTROL an ask the placer acked before the spawn: exit 0" 0 "$RC"
eq "13. ... left acked: the placer closes it with the seat it reads" "acked c-001@box-a " "$(hub "$A2")"
sw c-393 seat-close-refused SPOOL_AGENT_ID=c-001 SPAWN_ASK_BY=c-001@box-a SPAWN_ASK_PLACED_CMD="$T_TMP/close-refused"
eq "13. CONTROL a close the hub does not take: the seat still started, exit 0" 0 "$RC"
check "13. ... c-393 started" started c-393
has "13. ... one WARN, the placer closes it when it sees the lane" "spawn-window: WARN ask 33333333 was not closed placed: c-393@box-a" "$(cat "$T_TMP/o")"

t_done
