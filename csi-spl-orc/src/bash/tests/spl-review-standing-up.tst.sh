#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8367 (spec 206 F12, SPL-8329): the live paths of
#          do_spl_review_standing that put an ask on the hub, run the way a
#          box runs them: a fresh shell with `set -u`, NO LANE_* in the env,
#          the fleet only in the dispatch lease.conf. The hub (`spool ask`)
#          and the sender are stubs.
#   1. `up` with DRY_RUN=0 writes the seat's brief, puts its ask on the hub
#      and queues it as <vendor>:hand-<box>-review-standing (on the code
#      before the fix it died on LANE_FLEET, then on LANE_DESK_DIR)
#   2. a replay of `up` adds no second ask (the ask id is stable)
#   3. the pair's second seat (spl_review_pair_enqueue, the placer's path)
#      in a shell with no LANE_* puts and queues its own ask
#   4. a box with no fleet hub settings: `up` writes no brief and puts no ask
#      (the brief used to be written before the hub call failed)
#   REVIEW_STANDING_FUNC points the test at another copy of the library: the
#   red control runs it against the code before SPL-8367.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v python3 >/dev/null || { echo "FAIL: python3 is required"; exit 1; }
FUNC="${REVIEW_STANDING_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-standing.func.sh}"
mkdir -p "$T/bin" "$T/hub" "$T/briefs" "$T/spool/dispatch"
# The specs repo the enqueue's epic+spec check reads (LI_SPEC_REPO): the
# standing brief names spec 206.
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/206-delivery-throughput" && echo '# Spec 206' >"$T/specs/csi-spl-doc/specs/206-delivery-throughput/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null

# The hub stub: `spool ask` list / put / queue over one JSON file per fleet.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]; assert a[0] == "ask"; op = a[1]; kv = {}; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
rows = json.load(open(path)) if os.path.exists(path) else []
now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
OPEN = ("open", "acked", "queued")
def answer(sel):
    q = [r for r in rows if r["state"] == "queued"]
    for r in rows: r["position"], r["queue_len"] = (q.index(r) + 1, len(q)) if r in q else (0, 0)
    print(json.dumps({"fleet": kv["fleet"], "asks": sel})); sys.exit(0)
if op == "list":
    answer([r for r in rows if kv.get("all") or r["state"] in OPEN])
if op == "put":
    for r in rows:
        if r["ask_id"] == kv["id"]: answer([r])
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"], "topic": kv.get("topic", ""),
         "summary": kv.get("summary", ""), "state": "open", "raised_n": 0, "created_at": now, "updated_at": now}
    rows.append(r); json.dump(rows, open(path, "w")); answer([r])
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if r["state"] not in OPEN: print("hub refused: ask_closed (409)", file=sys.stderr); sys.exit(1)
    if op == "queue":
        r.update(state="queued", enqueued_at=now, **{k: kv[k] for k in ("class", "placement") if kv.get(k)})
    else: print("hub refused: bad_frame (400)", file=sys.stderr); sys.exit(1)
    json.dump(rows, open(path, "w")); answer([r])
print("hub refused: unknown_ask (404)", file=sys.stderr); sys.exit(1)
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$SEND_LOG"\n' >"$T/bin/send"
chmod +x "$T/bin/hub" "$T/bin/send"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"
TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658

# act <shell code> [env...]: the code in a fresh `set -u` shell with the
# libraries ./run would load, and no LANE_* in its env.
act() {
  local code="$1"; shift
  # shellcheck disable=SC2016 # the code runs in the child shell
  env -u LANE_FLEET -u LANE_MODE -u LANE_ENV -u LANE_TENANT -u LANE_DESK_BOX -u LANE_DESK_DIR -u LANE_BOX \
    SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk ASKS_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" SPOOL_ORCHESTRATOR_ID=c-001 \
    SPOOL_FLEET_RELAY=0 ASKS_HOLDER=c-001@box-desk SPAWN_QUEUE_SEND="$T/bin/send" SEND_LOG="$T/send.log" SPOOL_AGENT_ID= \
    SPAWN_SHARE_DISPATCH=c-002@box-desk SPAWN_PLACE_BRIEF_DIR="$T/briefs" LI_SPEC_REPO="$T/specs" \
    REVIEW_STANDING_CNF="$T/none.yaml" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" FUNC="$FUNC" CODE="$code" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-place; do
      source "$PROJ_PATH/src/bash/run/$f.func.sh"
    done
    source "$FUNC"
    eval "$CODE"' 2>&1
}
asks() { jq -c "[.[] | select($1)] | length" "$T/hub/main.json" 2>/dev/null || echo 0; }
UP='REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX=boxa REVIEW_STANDING_TOPIC='"$TOPIC"' DRY_RUN=0 AGENT_ID=c-001 do_spl_review_standing'

# 1. up, live -------------------------------------------------------------------
out="$(act "$UP")"; rc=$?
q='.placement == "claude:hand-boxa-review-standing" and .state == "queued" and .topic == "'"$TOPIC"'"'
(( rc == 0 )) && [[ "$(asks "$q")" == 1 && -s "$T/briefs/hand-boxa-review-standing.md" ]] && ! grep -q 'unbound variable' <<<"$out" &&
  pass "up, DRY_RUN=0, no LANE_* in env: the brief written, one ask put and queued as claude:hand-boxa-review-standing" ||
  fail "up live (rc $rc, asks $(asks "$q")): $out"

# 2. replay ---------------------------------------------------------------------
act "$UP" >/dev/null
[[ "$(asks '.placement == "claude:hand-boxa-review-standing"')" == 1 ]] &&
  pass "a replay of up adds no second ask (stable ask id)" || fail "replay: $(cat "$T/hub/main.json")"

# 3. the pair's second seat ------------------------------------------------------
ROW='{"ask_id":"11111111-2222-5333-a444-555555555555","class":"feature","topic":"'"$TOPIC"'"}'
printf '# R7 pair seat\n\nKind: code_review\nEpic: SPL-2398\nSpec: csi-spl-doc/specs/206-delivery-throughput\nTopic: %s\n' "$TOPIC" >"$T/briefs/c003-x-p2-reviewer.md"
out="$(act "spl_review_pair_enqueue c-001@box-desk '$ROW' claude c003-x-p2-reviewer $(printf 'a%.0s' {1..40})")"; rc=$?
(( rc == 0 )) && [[ "$(asks '.placement == "claude:c003-x-p2-reviewer" and .state == "queued"')" == 1 ]] && ! grep -q 'unbound variable' <<<"$out" &&
  pass "the pair's second seat, no LANE_* in env: its ask put and queued" || fail "pair enqueue (rc $rc): $out"

# 4. no fleet hub settings -------------------------------------------------------
mkdir -p "$T/nofleet/dispatch" && printf 'LEASE_ORCH=c-001\n' >"$T/nofleet/dispatch/lease.conf"
n0="$(asks 'true')"
out="$(act "$UP" SPOOL_ROOT="$T/nofleet" SPAWN_PLACE_BRIEF_DIR="$T/nofleet/briefs")"; rc=$?
(( rc != 0 )) && [[ ! -e "$T/nofleet/briefs/hand-boxa-review-standing.md" && "$(asks 'true')" == "$n0" ]] &&
  pass "no fleet hub here: up refuses, writes no brief, puts no ask" || fail "no fleet (rc $rc): $out"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "OK: all passed"
