#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7310: a spawn-queue row queued on one box whose brief is only
#          on that box was never placed. The holder's box holds it ("it was
#          queued on <box> ... it is placed from <box>", SPL-3470), and the
#          other box's placer returned at once for not holding the orch role:
#          9 rows waited 10-18 h on 2026-12-04. Now the box that does not hold
#          the role places the rows queued from it whose brief is there (the
#          home placer, spl_spawn_place_home_by). Two fake boxes, box-a (holds
#          the orch role) and box-b, each with its own spool root and brief
#          dir, share one hub stub; its ack refuses a row another holder
#          acked (ask_held), as the hub's askGate does.
#   1. the deadlock row (queued on box-b, brief only on box-b): box-a holds
#      it, box-b places it, closed "placed: <ID>@box-b" by c-001@box-b;
#      further ticks on both boxes launch it no second time (placed once)
#      RED CONTROL: origin/master before SPL-7310: box-b places nothing
#      (PLACE_PROJ_ROOT=<an orc tree at that sha> runs this file against it)
#   2. a row queued on box-b whose brief is on both boxes: the holder places
#      it, box-b's tick after launches nothing (placed once)
#   3. the race: box-b read the row queued, box-a acked it first: box-b's ack
#      is refused (ask_held), nothing launched, the row stays box-a's
#   4. box-b leaves alone: a row in line under SPAWN_PLACE_HOME_MIN (the
#      holder's first minutes), a row queued from box-a, a row acked by the
#      holder; SPAWN_PLACE_HOME=0 places nothing (the old behaviour)
#   5. box-b's home tick runs no holder-only step: no holds map sent, no
#      supply note (CONTROL: the holder's tick sends its holds map)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v python3 >/dev/null || { echo "FAIL: python3 is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin" "$T/hub" "$T/box-a/briefs" "$T/box-b/briefs"
export SPOOL_TEST=1
export WORK_WINDOW_FORCE=open
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"

# The hub stub (spl-spawn-place-archived-brief.tst.sh's, trimmed), plus the
# ack's compare-and-set: an acked row another holder acked -> ask_held (409).
# RACE_ACK_BY: that holder acks a queued row just before this ack lands.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]
assert a[0] == "ask"; op = a[1]; kv = {}; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
rows = json.load(open(path)) if os.path.exists(path) else []
now = time.time() + float(os.environ.get("HUB_SKEW", "0"))
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t)) if t else ""
OPEN = ("open", "acked", "queued")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
def rank(r): return RANK.get(r.get("class", ""), 5)
def positions():
    for role in set(r["role"] for r in rows):
        q = sorted([r for r in rows if r["role"] == role and r["state"] == "queued"], key=lambda r: (rank(r), r["q"], r["ask_id"]))
        for n, r in enumerate(q): r["position"], r["queue_len"] = n + 1, len(q)
    for r in rows:
        if r["state"] != "queued": r["position"], r["queue_len"] = 0, 0
def out(r):
    o = dict(r); o["priority"] = 3; o["age_s"] = int(now - r["c"]); o["quiet_s"] = int(now - r["u"])
    o["created_at"], o["updated_at"], o["enqueued_at"] = iso(r["c"]), iso(r["u"]), iso(r.get("q"))
    for k in ("c", "u", "q"): o.pop(k, None)
    for k in ("acked_by", "closed_by", "reason", "enqueued_at", "placement", "position", "queue_len"):
        if o.get(k) in ("", 0): o.pop(k, None)
    return o
def save(): json.dump(rows, open(path, "w"))
def answer(sel, created=False):
    positions(); print(json.dumps({"fleet": kv["fleet"], "created": created, "asks": [out(r) for r in sel]})); sys.exit(0)
if op == "list":
    sel = [r for r in rows if (kv.get("all") or r["state"] in OPEN) and kv.get("role", "") in ("", r["role"])]
    sel.sort(key=lambda r: (r["state"] not in OPEN, r["c"]))
    answer(sel)
if op == "put":
    for r in rows:
        if r["ask_id"] == kv["id"]: answer([r])
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"], "topic": kv.get("topic", ""),
         "summary": kv.get("summary", ""), "discussion": kv.get("discussion", ""), "state": "open", "acked_by": "", "closed_by": "", "reason": "",
         "raised_n": 0, "placement": "", "writer_box": os.environ.get("SPOOL_DESK_BOX", "box-desk"), "c": now, "u": now}
    rows.append(r); save(); answer([r], True)
if op == "holds":
    if os.environ.get("HOLDS_LOG"): open(os.environ["HOLDS_LOG"], "a").write(os.environ.get("SPOOL_DESK_BOX", "") + " " + kv["holds"] + "\n")
    save(); answer([])
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if r["state"] not in OPEN:
        print("hub refused: ask_closed (409): already %s by %s: %s" % (r["state"], r["closed_by"], r["reason"]), file=sys.stderr); sys.exit(1)
    if op == "ack":
        race = os.environ.get("RACE_ACK_BY", "")
        if race and r["state"] == "queued": r["state"], r["acked_by"] = "acked", race; save()
        if r["state"] == "acked" and r["acked_by"] != kv["by"]:
            print("hub refused: ask_held (409): acked by %s" % r["acked_by"], file=sys.stderr); sys.exit(1)
        r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "queue":
        if kv.get("class"): r["class"] = kv["class"]
        r["state"], r["u"] = "queued", now
        r.setdefault("q", now)
        if kv.get("placement"): r["placement"] = kv["placement"]
    elif op == "category":
        r["work_kind"], r["category_path"] = kv.get("work-kind", ""), kv.get("category", "")
    else:
        print("hub refused: bad_frame (400): ask_op", file=sys.stderr); sys.exit(1)
    r["writer_box"] = os.environ.get("SPOOL_DESK_BOX", "box-desk")
    save(); answer([r])
print("hub refused: unknown_ask (404): no such ask in this fleet", file=sys.stderr); sys.exit(1)
STUB
chmod +x "$T/bin/hub"
cat >"$T/bin/send" <<'STUB'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2;; --to) to="$2"; shift 2;; --kind) kind="$2"; shift 2;;
  --task) task="$2"; shift 2;; --body) body="$2"; shift 2;; --no-ask) shift;; *) shift 2;; esac; done
printf '%s %s %s %s %s\n' "$from" "$to" "$kind" "$task" "$(tr '\n' ' ' <<<"$body")" >>"$SEND_LOG"
STUB
chmod +x "$T/bin/send"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": ${LANES:-[]}}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
# the launcher stub: "<box> <args>" per launch, prints "<ID> <PANE>"
cat >"$T/bin/launch" <<'STUB'
#!/usr/bin/env bash
echo "$SPOOL_DESK_BOX $*" >>"$LAUNCH_LOG"
echo "${LAUNCH_ID:-c-281} %42"
STUB
chmod +x "$T/bin/launch"
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[]}"\n' >"$T/bin/live"; chmod +x "$T/bin/live"
printf '#!/usr/bin/env bash\necho 12\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
printf '#!/usr/bin/env bash\necho "pick=box-a reason=below its low mark"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf '#!/usr/bin/env bash\nprintf "issue-status\\t%%s\\twip\\n" "$1"\n' >"$T/bin/istatus"; chmod +x "$T/bin/istatus"
for b in box-a box-b; do
  mkdir -p "$T/$b/spool/c-001/inbox" "$T/$b/spool/dispatch"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/$b/spool/dispatch/lease.conf"
done

menv() {  # BOX
  printf '%s\n' "SPOOL_ROOT=$T/$1/spool" "SPOOL_BOX_ENV=$T/$1/spool/box.env" "SPOOL_DESK_BOX=$1" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-a" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/$1/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-a" "SPAWN_SHARE_SUPPLY_MIN=0" \
    "SPAWN_SHARE_BANDS={\"refactor\": [20, 30], \"bug\": [20, 30], \"feature\": [40, 100]}" "RHYTHM_NOW=2026-01-15T12:00Z" \
    "TOKEN_BURN_STATE_DIR=$T/burn" "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/live" "SPAWN_PLACE_PAUSED_CMD=$T/bin/live" \
    "LI_HUB_STATUS_CMD=$T/bin/istatus" "SPAWN_GROUP_DIR=$T/groups" "HOLDS_LOG=$T/holds.log"
}
on() {  # BOX ACTION [env...]
  local b="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$b")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
brief() {  # BOX SLUG
  printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: 7c0de153-0000-4000-8000-000000007310\nbrief\n' >"$T/$1/briefs/$2.md"
}
# queue ID with SLUG from BOX, AGO seconds ago (the hub's enqueued_at)
queue() {  # BOX ID SLUG AGO
  HUB_DIR="$T/hub" SPOOL_DESK_BOX="$1" HUB_SKEW="-$4" "$T/bin/hub" ask put --fleet main --id "$2" --kind task --role orch \
    --from "c-002@$1" --topic dispatch-7c0de153 --summary "SPAWN REQUEST $3" >/dev/null
  on "$1" do_spl_spawn_enqueue ASK_ID="$2" SPAWN_CLASS=bug SPAWN_PLACE="claude:$3" HUB_SKEW="-$4" >/dev/null 2>&1
}
tick() {  # BOX [env...]
  local b="$1"; shift
  rm -f "${T:?}/${b:?}/spool/asks/.place.last"
  on "$b" do_spl_spawn_place "$@"
}
launches() { grep -c " $1\$" "$T/launch.log" 2>/dev/null; }
D1=73100001-0000-4000-8000-000000000001 E1=73100002-0000-4000-8000-000000000002
R1=73100003-0000-4000-8000-000000000003 F1=73100004-0000-4000-8000-000000000004
A1=73100005-0000-4000-8000-000000000005 H1=73100006-0000-4000-8000-000000000006

# 1. the deadlock row -----------------------------------------------------------
brief box-b deadlock-row
queue box-b "$D1" deadlock-row 3600
[[ "$(field "$D1" state)" == queued && "$(field "$D1" writer_box)" == box-b ]] || fail "1 setup: $(hubrow "$D1")"
: >"$T/launch.log"; : >"$T/send.log"
out_a="$(tick box-a LAUNCH_ID=c-901 2>&1)"
[[ "$(field "$D1" state)" == queued && "$(launches deadlock-row)" == 0 ]] &&
  grep -q "INFO hold: ask ${D1:0:8}: its brief deadlock-row.md is not under $T/box-a/briefs on box-a: it was queued on box-b" <<<"$out_a" &&
  pass "1 the holder's box holds the deadlock row: queued on box-b, its brief only there" ||
  fail "1 holder: $out_a | $(hubrow "$D1")"
out_b="$(tick box-b LAUNCH_ID=c-902 2>&1)"
if [[ "$(field "$D1" state)" == "done" && "$(field "$D1" reason)" == "placed: c-902@box-b" && "$(field "$D1" closed_by)" == c-001@box-b ]] &&
   grep -q "^box-b claude auto $T $T/box-b/briefs/deadlock-row.md deadlock-row$" "$T/launch.log"; then
  pass "1 box-b, which does not hold the orch role, places the row it queued: closed 'placed: c-902@box-b' by c-001@box-b"
else fail "1 home placer: $out_b | $(hubrow "$D1") | $(cat "$T/launch.log")"; fi
tick box-a LAUNCH_ID=c-903 >/dev/null 2>&1; tick box-b LAUNCH_ID=c-904 >/dev/null 2>&1
[[ "$(launches deadlock-row)" == 1 ]] && pass "1 later ticks on both boxes launch it no second time: placed once" ||
  fail "1 placed $(launches deadlock-row) times: $(cat "$T/launch.log")"

# 2. the brief on both boxes -----------------------------------------------------
brief box-a both-row; brief box-b both-row
queue box-b "$E1" both-row 3600
: >"$T/launch.log"
out_a="$(tick box-a LAUNCH_ID=c-905 2>&1)"
out_b="$(tick box-b LAUNCH_ID=c-906 2>&1)"
[[ "$(field "$E1" reason)" == "placed: c-905@box-a" && "$(launches both-row)" == 1 ]] && grep -q "^box-a " "$T/launch.log" &&
  pass "2 a row whose brief is on both boxes is placed once, by the holder; box-b's tick after launches nothing" ||
  fail "2 both: $out_a | $out_b | $(hubrow "$E1") | $(cat "$T/launch.log")"

# 3. the race: the holder acks between box-b's read and box-b's ack ---------------
brief box-b race-row
queue box-b "$R1" race-row 3600
: >"$T/launch.log"
out_b="$(tick box-b LAUNCH_ID=c-907 RACE_ACK_BY=c-001@box-a 2>&1)"
[[ "$(field "$R1" state)" == acked && "$(field "$R1" acked_by)" == c-001@box-a && "$(launches race-row)" == 0 ]] &&
  grep -q "WARN the hub did not take the ack of ask ${R1:0:8}: hub refused: ask_held" <<<"$out_b" &&
  pass "3 the holder acked first: box-b's ack is refused (ask_held), nothing launched, the row stays the holder's" ||
  fail "3 race: $out_b | $(hubrow "$R1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R1" --by c-001@box-a --reason test >/dev/null

# 4. what box-b leaves alone -----------------------------------------------------
brief box-b fresh-row; brief box-b from-a-row
queue box-b "$F1" fresh-row 60
queue box-a "$A1" from-a-row 3600
: >"$T/launch.log"
out_b="$(tick box-b LAUNCH_ID=c-908 2>&1)"
[[ "$(field "$F1" state)" == queued && "$(launches fresh-row)" == 0 ]] &&
  pass "4 a row in line 1 min (under SPAWN_PLACE_HOME_MIN, 10): the holder's first, box-b leaves it" || fail "4 fresh: $out_b | $(hubrow "$F1")"
[[ "$(field "$A1" state)" == queued && "$(launches from-a-row)" == 0 ]] &&
  pass "4 a row queued from box-a, its brief on box-b too: not box-b's, left to the holder" || fail "4 from-a: $out_b | $(hubrow "$A1")"
out_b="$(tick box-b LAUNCH_ID=c-909 SPAWN_PLACE_HOME_MIN=0 SPAWN_PLACE_HOME=0 2>&1)"
[[ "$(field "$F1" state)" == queued && ! -s "$T/launch.log" ]] && grep -q "INFO the orch role is held on box-a (c-001@box-a): its machine places$" <<<"$out_b" &&
  pass "4 SPAWN_PLACE_HOME=0: box-b places nothing, as before" || fail "4 off: $out_b | $(hubrow "$F1")"
brief box-b held-row
queue box-b "$H1" held-row 3600
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a "$T/bin/hub" ask ack --fleet main --id "$H1" --by c-001@box-a >/dev/null
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-b "$T/bin/hub" ask category --fleet main --id "$H1" --by c-001@box-a >/dev/null
out_b="$(tick box-b LAUNCH_ID=c-910 SPAWN_PLACE_HOME_MIN=0 2>&1)"
[[ "$(field "$H1" acked_by)" == c-001@box-a && "$(launches held-row)" == 0 ]] && grep -q "^box-b .* fresh-row$" "$T/launch.log" &&
  pass "4 a row the holder acked is not box-b's; with SPAWN_PLACE_HOME_MIN=0 the fresh row is placed by box-b" ||
  fail "4 held/min0: $out_b | $(hubrow "$H1") | $(hubrow "$F1") | $(cat "$T/launch.log")"

# 5. no holder-only step on box-b ------------------------------------------------
grep -q "^box-a {.*\"$D1\":\"its brief deadlock-row.md is not under" "$T/holds.log" 2>/dev/null &&
  pass "5 control: the holder's tick sends its holds map (the deadlock row held on box-a)" || fail "5 control: $(cat "$T/holds.log" 2>&1)"
! grep -q "^box-b " "$T/holds.log" && ! grep -q "note spawn-share" "$T/send.log" &&
  pass "5 box-b's home ticks send no holds map and no supply note" || fail "5 home steps: $(cat "$T/send.log") | $(cat "$T/holds.log" 2>&1)"

echo "spl-spawn-place-cross-box: $fails failure(s)"
(( fails == 0 ))
