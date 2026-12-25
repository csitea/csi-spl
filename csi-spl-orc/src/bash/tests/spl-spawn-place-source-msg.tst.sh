#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 195 section 5.3 (G8, row T9, SPL-7648): the spawn placer writes
#          one `Source-Msg: <uuid>` line per source message id on the ask row
#          next to `Ask-Topic:` in the placed brief.
#   1. a queued ask with two source_msg_ids writes both `Source-Msg:` lines
#      right after `Ask-Topic:` in order
#      RED CONTROL: dropping spl_spawn_place_source_msgs leaves no Source-Msg:
#   2. duplicate / uppercase source_msg_ids and an existing hand-written
#      Source-Msg: are preserved without duplication (idempotent across retries)
#   3. CONTROL: a queued ask with no source_msg_ids leaves the brief with no
#      Source-Msg: line (binds by topic, as today)
#   4. an ask with source_msg_ids and no Ask-Topic still writes Source-Msg:
#   5. an unwritable brief logs one WARN and still launches
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v python3 >/dev/null || { echo "FAIL: python3 is required"; exit 1; }
T=$(mktemp -d)
trap 'chmod -R u+w "$T" 2>/dev/null || true; rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/hub" "$T/briefs" "$T/burn" "$T/groups" "$T/pc/spool/c-001/inbox" "$T/pc/spool/dispatch"
export SPOOL_TEST=1
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/pc/spool/dispatch/lease.conf"

git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/195-message-revoke" && echo '# Spec 195' >"$T/specs/csi-spl-doc/specs/195-message-revoke/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"

cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]
assert a[0] == "ask"; op = a[1]; kv = {}; sms = []; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    elif a[i] == "--source-msg": sms.append(a[i + 1]); i += 2
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
rows = json.load(open(path)) if os.path.exists(path) else []
now = time.time()
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t)) if t else ""
OPEN = ("open", "acked", "queued")
def out(r):
    o = dict(r); o["priority"] = 3; o["age_s"] = int(now - r["c"]); o["quiet_s"] = int(now - r["u"])
    o["created_at"], o["updated_at"], o["enqueued_at"] = iso(r["c"]), iso(r["u"]), iso(r.get("q"))
    for k in ("c", "u", "q"): o.pop(k, None)
    if not o.get("source_msg_ids"): o.pop("source_msg_ids", None)
    return o
def save(): json.dump(rows, open(path, "w"))
def answer(sel, created=False):
    q = [r for r in rows if r["state"] == "queued"]
    for n, r in enumerate(q): r["position"], r["queue_len"] = n + 1, len(q)
    print(json.dumps({"fleet": kv["fleet"], "created": created, "asks": [out(r) for r in sel]})); sys.exit(0)
if op == "list":
    sel = [r for r in rows if (kv.get("all") or r["state"] in OPEN)]
    answer(sel)
if op == "put":
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"],
         "topic": kv.get("topic", ""), "summary": kv.get("summary", ""), "discussion": kv.get("discussion", ""),
         "source_msg_ids": sms, "state": "open", "acked_by": "", "closed_by": "", "reason": "", "raised_n": 0,
         "placement": "", "writer_box": "box-desk", "c": now, "u": now}
    rows.append(r); save(); answer([r], True)
if op == "holds":
    save(); answer([])
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if op == "ack": r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
    elif op in ("done", "decline"): r["state"], r["closed_by"], r["reason"], r["u"] = ("done" if op == "done" else "declined"), kv["by"], kv.get("reason", ""), now
    elif op == "queue":
        r["state"], r["class"], r["placement"], r["u"] = "queued", kv.get("class", r.get("class", "feature")), kv.get("placement", r.get("placement", "")), now
        r.setdefault("q", now)
    elif op == "category": pass
    save(); answer([r])
sys.exit(1)
STUB
chmod +x "$T/bin/hub"

printf '#!/usr/bin/env bash\necho "$*" >>"$SEND_LOG"\n' >"$T/bin/send"; chmod +x "$T/bin/send"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": []}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
printf '#!/usr/bin/env bash\n:\n' >"$T/bin/burn"; chmod +x "$T/bin/burn"
cat >"$T/bin/launch" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$LAUNCH_LOG"
echo "${LAUNCH_ID:-a-901} %42"
STUB
chmod +x "$T/bin/launch"
printf '#!/usr/bin/env bash\necho "{\"fleet\":\"main\",\"lanes\":[]}"\n' >"$T/bin/archived"; chmod +x "$T/bin/archived"
printf '#!/usr/bin/env bash\necho "{\"fleet\":\"main\",\"lanes\":[]}"\n' >"$T/bin/paused"; chmod +x "$T/bin/paused"
printf '#!/usr/bin/env bash\necho "12"\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
printf '#!/usr/bin/env bash\necho "pick=box-desk reason=below its low mark"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf '#!/usr/bin/env bash\nprintf "issue-status\\t%%s\\twip\\n" "$1"\n' >"$T/bin/istatus"; chmod +x "$T/bin/istatus"

run_place() {
  env SPOOL_ROOT="$T/pc/spool" SPOOL_BOX_ENV="$T/pc/spool/box.env" SPOOL_DESK_BOX=box-desk \
    ASKS_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 \
    ASKS_HOLDER=c-001@box-desk SPAWN_QUEUE_SEND="$T/bin/send" ASKS_SEND="$T/bin/send" SEND_LOG="$T/send.log" \
    SPAWN_PLACE_WINDOWS_CMD="$T/bin/windows" SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_LAUNCH_CMD="$T/bin/launch" \
    LAUNCH_LOG="$T/launch.log" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_WORKDIR="$T" SPAWN_PLACE_GAP_MIN=0 \
    SPOOL_AGENT_ID= SPAWN_SHARE_LANES_CMD="$T/bin/lanes" SPAWN_SHARE_DISPATCH=c-002@box-desk \
    SPAWN_SHARE_BANDS='{"refactor": [20, 30], "bug": [20, 30], "feature": [40, 100]}' RHYTHM_NOW=2026-01-15T12:00Z \
    TOKEN_BURN_STATE_DIR="$T/burn" SPAWN_PLACE_BURN_CMD="$T/bin/burn" BURN_JSON="$T/burn.json" \
    SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" SPAWN_PLACE_PAUSED_CMD="$T/bin/paused" \
    LI_HUB_STATUS_CMD="$T/bin/istatus" SPAWN_GROUP_DIR="$T/groups" REFACTOR_HOLD_FORCE=0 \
    SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" bash -c '
      set -uo pipefail
      rm -f "'"$T"'/pc/spool/asks/.place.last"
      do_log() { echo "$*"; }
      for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
        source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
      done
      do_spl_spawn_place
    '
}

TOPIC=8bdf63d0-a656-4841-9fbf-db81c926f4af
M0=00000000-0000-4000-8000-000000000000
M1=11111111-1111-4111-8111-111111111111
M2=22222222-2222-4222-8222-222222222222
A1=aaaaaaaa-1111-4111-8111-111111111111
A2=aaaaaaaa-2222-4222-8222-222222222222
A3=aaaaaaaa-3333-4333-8333-333333333333
A4=aaaaaaaa-4444-4444-8444-444444444444

mk_brief() {
  cat >"$T/briefs/$1.md" <<BEOF
# Brief: $1
Epic: SPL-21
Spec: csi-spl-doc/specs/195-message-revoke
Class: feature
${2:-}
BEOF
}

# 1. ask with two source_msg_ids -> written right after Ask-Topic: in order
mk_brief s195-one
HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$A1" --kind task --from c-003@box-desk --topic "$TOPIC" \
  --summary "place one" --source-msg "$M1" --source-msg "$M2" >/dev/null
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A1" --by c-001@box-desk --class feature --placement claude:s195-one >/dev/null
out="$(run_place 2>&1)"
tail3="$(tail -n 3 "$T/briefs/s195-one.md")"
want=$'Ask-Topic: '"$TOPIC"$'\nSource-Msg: '"$M1"$'\nSource-Msg: '"$M2"
if [[ "$tail3" == "$want" ]]; then
  pass "1. placed brief carries both Source-Msg: lines right after Ask-Topic: in order"
else
  fail "1. brief tail was: [$tail3], want: [$want]; out: $out"
fi

# 2. dedupe + uppercase + hand-written Source-Msg preserved, idempotent on repeat
mk_brief s195-two "Source-Msg: $M0"
rm -f "$T/hub/main.json"
HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$A2" --kind task --from c-003@box-desk --topic "$TOPIC" \
  --summary "place two" --source-msg "${M1^^}" --source-msg "$M0" --source-msg "$M1" >/dev/null
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A2" --by c-001@box-desk --class feature --placement claude:s195-two >/dev/null
out="$(run_place 2>&1)"
c0="$(grep -c "^Source-Msg: $M0\$" "$T/briefs/s195-two.md")"
c1="$(grep -c "^Source-Msg: $M1\$" "$T/briefs/s195-two.md")"
if [[ "$c0" == 1 && "$c1" == 1 ]]; then
  pass "2. existing Source-Msg preserved, uppercase lowercased, duplicates skipped"
else
  fail "2. counts m0=$c0 m1=$c1; brief: $(cat "$T/briefs/s195-two.md")"
fi

# 3. CONTROL: ask with no source_msg_ids writes no Source-Msg: line
mk_brief s195-none
rm -f "$T/hub/main.json"
HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$A3" --kind task --from c-003@box-desk --topic "$TOPIC" \
  --summary "place none" >/dev/null
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A3" --by c-001@box-desk --class feature --placement claude:s195-none >/dev/null
out="$(run_place 2>&1)"
if grep -q "^Ask-Topic: $TOPIC\$" "$T/briefs/s195-none.md" && ! grep -qi 'Source-Msg:' "$T/briefs/s195-none.md"; then
  pass "3. CONTROL: ask without source_msg_ids writes Ask-Topic: only and no Source-Msg: line"
else
  fail "3. unexpected brief: $(cat "$T/briefs/s195-none.md")"
fi

# 4. ask with source_msg_ids and no Ask-Topic (brief carries its own Topic:) still writes Source-Msg:
mk_brief s195-notopic "Topic: $TOPIC"
rm -f "$T/hub/main.json"
HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$A4" --kind task --from c-003@box-desk --topic "dispatch-custom" \
  --summary "place no topic" --source-msg "$M2" >/dev/null
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A4" --by c-001@box-desk --class feature --placement claude:s195-notopic >/dev/null
out="$(run_place 2>&1)"
if ! grep -q '^Ask-Topic:' "$T/briefs/s195-notopic.md" && grep -qx "Source-Msg: $M2" "$T/briefs/s195-notopic.md"; then
  pass "4. ask with source_msg_ids and no hub topic still writes Source-Msg: cleanly"
else
  fail "4. brief: $(cat "$T/briefs/s195-notopic.md")"
fi

# 5. unwritable brief warns once and still returns 0
mk_brief s195-ro
chmod 0444 "$T/briefs/s195-ro.md"
ro_out="$(PROJ_PATH="$PROJ_ROOT" M1="$M1" bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
  spl_spawn_place_source_msgs "'"$T/briefs/s195-ro.md"'" "{\"source_msg_ids\":[\"$M1\"]}"
' 2>&1)"; ro_rc=$?
chmod 0644 "$T/briefs/s195-ro.md"
if (( ro_rc == 0 )) && [[ "$ro_out" == *"WARN brief $T/briefs/s195-ro.md takes no Source-Msg line"* ]]; then
  pass "5. unwritable brief logs one WARN and stays non-fatal"
else
  fail "5. ro rc=$ro_rc out=$ro_out"
fi

echo
if (( fails > 0 )); then echo "spl-spawn-place-source-msg.tst.sh: $fails FAILED"; exit 1; fi
echo "spl-spawn-place-source-msg.tst.sh: all passed"
