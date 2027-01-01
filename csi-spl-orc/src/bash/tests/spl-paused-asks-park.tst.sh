#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_paused_asks_park (spec 179 5.2 row 9; SPL-7075, CSI-144).
# Hermetic: the hub (`spool ask` list and pause) and the topic pause read are
# stubs; the spool root is a temp dir. The list file has the shape of the
# rows declined by hand on 2026-12-03 (ask, topic, slug, prio per line).
#   1. A dry run parks nothing and names the two asks it would park.
#   2. DRY_RUN=0: the declined and the queued ask of a paused topic turn
#      paused; CONTROLS: an ask of a live topic stays declined, a done ask
#      stays done, an unreadable topic parks nothing (rc 1), an ask the hub
#      does not hold is named (rc 1).
#   3. A re-run parks nothing twice (already paused).
#   4. No PAUSED_ASKS_FILE: FATAL, rc 1, nothing read.
#   5. SPL-7183: the file's last line has no newline: its ask is parked all
#      the same. RED CONTROL: drop `|| [[ -n "$line" ]]` from the read loop
#      of spl_paused_asks_first_per_line and the last ask stays queued.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v python3 >/dev/null || { echo "FAIL: python3 is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/hub" "$T/spool/dispatch"
export SPOOL_TEST=1
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"

cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
assert a[0] == "ask"; op = a[1]; kv = {}; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
rows = json.load(open(path))
if op == "list":
    print(json.dumps({"fleet": kv["fleet"], "asks": rows})); sys.exit(0)
if op == "pause":
    for r in rows:
        if r["ask_id"] != kv["id"]: continue
        if r["state"] not in ("queued", "declined", "paused"):
            print("hub refused: ask_closed (409): already %s" % r["state"], file=sys.stderr); sys.exit(1)
        r["state"], r["reason"], r["closed_by"] = "paused", "", ""
        r["hold_reason"] = "" if kv.get("reason") == "topic paused" else "paused by hand"  # store askPauseMark
        json.dump(rows, open(path, "w")); print(json.dumps({"fleet": kv["fleet"], "asks": [r]})); sys.exit(0)
print("hub refused: unknown_ask (404)", file=sys.stderr); sys.exit(1)
STUB
# the topic pause read: paused.txt lists paused topics, a topic "f..." fails
cat >"$T/bin/paused" <<'STUB'
#!/usr/bin/env bash
case "$1" in f*) echo "hub down"; exit 1 ;; esac
if grep -qx "$1" "$PARK_DIR/paused.txt"; then echo '{"lanes":[],"topic_paused_at":"2026-12-03T07:50:00Z","topic_paused_by":"HUM-10"}'
else echo '{"lanes":[]}'; fi
STUB
chmod +x "$T/bin/hub" "$T/bin/paused"

TP=11111111-1111-4111-8111-111111111111 TL=22222222-2222-4222-8222-222222222222 TF=ffffffff-3333-4333-8333-333333333333
A1=a1a1a1a1-0000-4000-8000-000000000001 A2=a2a2a2a2-0000-4000-8000-000000000002 A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004 A5=a5a5a5a5-0000-4000-8000-000000000005 A6=a6a6a6a6-0000-4000-8000-000000000006
printf '%s\n' "$TP" >"$T/paused.txt"
row() { jq -n -c --arg i "$1" --arg s "$2" --arg d "$3" '{ask_id: $i, role: "orch", state: $s, discussion: $d, topic: ("dispatch-" + $d[0:8]), reason: "topic paused", closed_by: "c-001@box-desk"}'; }
{ row "$A1" declined "$TP"; row "$A2" queued "$TP"; row "$A3" declined "$TL"; row "$A4" "done" "$TP"; row "$A5" declined "$TF"; } | jq -s . >"$T/hub/main.json"
cat >"$T/list.txt" <<LIST
# ask	topic	slug	prio
$A1	$TP	c002-p-one	1
$A2	$TP	c002-p-two	3
$A3	$TL	c002-live	2
$A4	$TP	c002-done	2
$A5	$TF	c002-fail	2
$A6	$TP	c002-gone	2
LIST

park() {
  env SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_DESK_BOX=box-desk ASKS_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 SPOOL_AGENT_ID= PARK_DIR="$T" SPAWN_PLACE_PAUSED_CMD="$T/bin/paused" \
    PROJ_PATH="$PROJ_ROOT" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source <(awk '"'"'/^spl_dry_run\(\) \{/,/^}/'"'"' "'"$PROJ_ROOT"'/lib/bash/funcs/spl-cloud-cnf.func.sh")
    source "'"$PROJ_ROOT"'/src/bash/run/spl-paused-asks-park.func.sh"
    do_spl_paused_asks_park'
}
st() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | .state' "$T/hub/main.json"; }

# 1. dry run
out="$(park PAUSED_ASKS_FILE="$T/list.txt" 2>&1)"
if [[ "$(st "$A1")" == declined && "$(st "$A2")" == queued ]] && grep -q "DRY ask ${A1:0:8} (declined" <<<"$out" &&
  grep -q "DRY ask ${A2:0:8} (queued" <<<"$out" && grep -q "2 ask(s) would be parked" <<<"$out"; then
  pass "1. a dry run parks nothing and names the 2 asks it would park"
else
  fail "1. dry run: $out"
fi

# 2. the real run
out="$(park PAUSED_ASKS_FILE="$T/list.txt" DRY_RUN=0 2>&1)"; rc=$?
[[ "$(st "$A1")" == paused && "$(st "$A2")" == paused ]] &&
  pass "2a. the declined and the queued ask of the paused topic are paused" || fail "2a. A1=$(st "$A1") A2=$(st "$A2"): $out"
[[ "$(jq -r --arg i "$A2" '.[] | select(.ask_id == $i) | .hold_reason' "$T/hub/main.json")" == "" ]] &&
  pass "2a2. a park is no hand pause: the topic's resume queues it again (SPL-9351)" || fail "2a2. $(cat "$T/hub/main.json")"
[[ "$(st "$A3")" == declined ]] && grep -q "topic ${TL:0:8} is live: not parked" <<<"$out" &&
  pass "2b. CONTROL: the ask of a live topic stays declined" || fail "2b. A3=$(st "$A3"): $out"
[[ "$(st "$A4")" == "done" ]] && grep -q "ask ${A4:0:8} is done: not parked" <<<"$out" &&
  pass "2c. CONTROL: a done ask stays done" || fail "2c. A4=$(st "$A4"): $out"
[[ "$(st "$A5")" == declined ]] && grep -q "pause read failed" <<<"$out" &&
  pass "2d. CONTROL: an unreadable topic parks nothing" || fail "2d. A5=$(st "$A5"): $out"
grep -q "ask ${A6:0:8}: not on the hub" <<<"$out" && [[ $rc -eq 1 ]] && grep -q "2 ask(s) parked" <<<"$out" &&
  pass "2e. an ask the hub does not hold is named, rc 1, 2 parked" || fail "2e. rc=$rc: $out"

# 3. re-run
out="$(park PAUSED_ASKS_FILE="$T/list.txt" DRY_RUN=0 2>&1)"
grep -q "ask ${A1:0:8} is already paused" <<<"$out" && grep -q "0 ask(s) parked" <<<"$out" &&
  pass "3. a re-run parks nothing twice" || fail "3. re-run: $out"

# 4. no file
out="$(park PAUSED_ASKS_FILE="$T/nope.txt" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && grep -q "FATAL PAUSED_ASKS_FILE" <<<"$out" &&
  pass "4. no list file: FATAL rc 1" || fail "4. rc=$rc: $out"

# 5. the last line without its newline
A7=a7a7a7a7-0000-4000-8000-000000000007
jq --argjson r "$(row "$A7" queued "$TP")" '. + [$r]' "$T/hub/main.json" >"$T/hub/next.json" && mv "$T/hub/next.json" "$T/hub/main.json"
printf '# ask\ttopic\n%s\t%s\n%s\t%s' "$A1" "$TP" "$A7" "$TP" >"$T/nonl.txt"
out="$(park PAUSED_ASKS_FILE="$T/nonl.txt" DRY_RUN=0 2>&1)"
[[ "$(tail -c 1 "$T/nonl.txt" | od -An -c | tr -d ' ')" != '\n' && "$(st "$A7")" == paused ]] && grep -q "1 ask(s) parked" <<<"$out" &&
  pass "5. the last line without a newline is read: its ask is parked" || fail "5. A7=$(st "$A7"): $out"

echo "--- $fails failure(s)"
[[ $fails -eq 0 ]]
