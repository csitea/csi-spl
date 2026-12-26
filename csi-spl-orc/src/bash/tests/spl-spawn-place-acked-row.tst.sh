#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9543: a queue row whose lane already runs never holds the whole
#          spawn queue. On 2026-12-25 (about 08:22Z-08:29Z) two rows claimed
#          by hand on one box (spawn-window's claim, then the start there,
#          a-029 and a-024) stayed acked: the placer's "one at a time" held
#          143 queued rows, 30 at priority 1, while the boxes had room. The
#          harness (the hub stub, the box env, the tick) is
#          spl-spawn-place-cross-box.tst.sh's; one box, box-a, holds the role.
#          The lane map is a stub (SPAWN_PLACE_MAP_CMD: $MAP_JSON, or nothing).
#   1. an acked row whose lane runs (a live lane on branch <ID>-<slug>) is
#      closed "placed: <ID>@<box>" at the tick, and the queued row behind it
#      is launched in the same tick (RED on 13acbb8d3b: one at a time, nothing
#      launched); a tick after launches the closed row no second time
#   2. an acked row with no lane, quiet past SPAWN_PLACE_CLAIM_MIN (10), the
#      map read with the hub's answer: back in line, one INFO line naming it,
#      who acked it and when, and the line moves (RED: one at a time)
#   3. a start in progress (acked 1 min ago, no lane yet) holds only itself
#      (SPL-9542): it is not launched, the row behind it is; the line names who
#      acked it and how long ago (RED before SPL-9542: nothing launched)
#   4. CONTROL the map cannot be read (no output, or hub not "ok"): an acked
#      row past the claim limit stays acked, never put back nor launched: no
#      second start of a lane that may run (SPL-7908, SPL-8624)
#   5. SPL-9351 a row past the claim limit the hub refuses for a missing link
#      (ask_unlinked): declined with the reason at that tick, not tried again
#      (RED: acked for ever, refused at every tick)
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
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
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
    o = dict(r); o["priority"] = r.get("priority", int(os.environ.get("HUB_PRIO_DEFAULT", "3"))); o["age_s"] = int(now - r["c"]); o["quiet_s"] = int(now - r["u"])
    o["created_at"], o["updated_at"], o["enqueued_at"] = iso(r["c"]), iso(r["u"]), iso(r.get("q"))
    for k in ("c", "u", "q"): o.pop(k, None)
    for k in ("acked_by", "closed_by", "reason", "enqueued_at", "placement", "position", "queue_len", "hold_reason"):
        if o.get(k) in ("", 0): o.pop(k, None)
    return o
def save(): json.dump(rows, open(path, "w"))
def answer(sel, created=False):
    positions(); print(json.dumps({"fleet": kv["fleet"], "created": created, "asks": [out(r) for r in sel]})); sys.exit(0)
if op == "list":
    if os.path.exists(os.path.join(os.environ["HUB_DIR"], "down")): print("hub down", file=sys.stderr); sys.exit(1)
    sel = [r for r in rows if (kv.get("all") or r["state"] in OPEN) and kv.get("role", "") in ("", r["role"])]
    sel.sort(key=lambda r: (r["state"] not in OPEN, r["c"]))
    answer(sel)
if op == "put":
    for r in rows:
        if r["ask_id"] == kv["id"]:
            if kv.get("discussion") and not r.get("discussion"): r["discussion"] = kv["discussion"]; save()  # fills NULL, never overwrites (spec 150 B10b)
            answer([r])
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"], "topic": kv.get("topic", ""),
         "summary": kv.get("summary", ""), "discussion": kv.get("discussion", ""), "state": "open", "acked_by": "", "closed_by": "", "reason": "",
         "raised_n": 0, "placement": "", "writer_box": os.environ.get("SPOOL_DESK_BOX", "box-desk"), "c": now, "u": now}
    rows.append(r); save(); answer([r], True)
if op == "holds":
    if os.environ.get("HOLDS_LOG"): open(os.environ["HOLDS_LOG"], "a").write(os.environ.get("SPOOL_DESK_BOX", "") + " " + kv["holds"] + "\n")
    # the whole map: a row of the line it leaves out is cleared (fleet_ask_holds.go)
    h = json.loads(kv["holds"])
    for r in rows:
        if r["state"] == "queued" or (r["state"] == "acked" and r.get("q")): r["hold_reason"] = h.get(r["ask_id"], "")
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
        # ACK_CLOSE: a hand close lands right after this ack (case 14)
        if os.environ.get("ACK_CLOSE"): r["state"], r["closed_by"], r["reason"] = "done", kv["by"], os.environ["ACK_CLOSE"]
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "queue" and os.path.exists(os.path.join(os.environ["HUB_DIR"], "unlinked")):
        print("hub refused: ask_unlinked (409): a queue row needs an issue (issue_key)", file=sys.stderr); sys.exit(1)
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
# the archive and pause reads (SPL-9316): an 8-hex discussion id answers its live topic
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/live"; chmod +x "$T/bin/live"
# MID_TICK: a command line run once the tick has read the queue (case 6)
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${MID_TICK:-}" ] || eval "$MID_TICK" >/dev/null\necho 12\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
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
    [[ -z "${SHARE_JSON:-}" ]] || spl_spawn_share() { printf "%s" "$SHARE_JSON"; }
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
brief() {  # BOX SLUG
  # an R7 seat brief (claim-seat-reviewer) asks for the review: first line, or the enqueue refuses it (SPL-8443)
  # shellcheck disable=SC2016 # the backticks are the brief's literal text
  printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: 7c0de153-0000-4000-8000-000000007310\nbrief\n%s\n' \
    'ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<session log>`' >"$T/$1/briefs/$2.md"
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
# the lane map stub: $MAP_JSON, or nothing (an unread map)
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${MAP_JSON:-}" ] || printf "%%s\\n" "$MAP_JSON"\n' >"$T/bin/map"; chmod +x "$T/bin/map"
map() {  # [ID BRANCH]... -> a map the hub answered, those lanes live on box-a
  local l="" 
  while (( $# >= 2 )); do l+="${l:+,}{\"agent_id\":\"$1\",\"agent_box\":\"box-a\",\"branch\":\"$2\",\"state\":\"live\"}"; shift 2; done
  printf '{"fleet":"main","hub":"ok","lanes":[%s]}' "$l"
}
# ID acked by BY, AGO seconds ago (a hand claim: spawn-window's ack)
ack() { HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a HUB_SKEW="-$3" "$T/bin/hub" ask ack --fleet main --id "$1" --by "$2" --reason "" >/dev/null; }
done_() { HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$1" --by c-001@box-a --reason test >/dev/null 2>&1 || :; }
atick() { tick box-a SPAWN_PLACE_MAP_CMD="$T/bin/map" "$@"; }
K1=95430001-0000-4000-8000-000000000001 Q1=95430002-0000-4000-8000-000000000002
K2=95430003-0000-4000-8000-000000000003 Q2=95430004-0000-4000-8000-000000000004
K3=95430005-0000-4000-8000-000000000005 Q3=95430006-0000-4000-8000-000000000006
K4=95430007-0000-4000-8000-000000000007

# 1. the lane runs: closed, the line moves -------------------------------------
brief box-a claimed-live; brief box-a behind-one
queue box-a "$K1" claimed-live 3600; queue box-a "$Q1" behind-one 1800
ack "$K1" c-001@box-a 120
: >"$T/launch.log"
out="$(atick LAUNCH_ID=c-951 MAP_JSON="$(map a-029 a-029-claimed-live)" 2>&1)"
if [[ "$(field "$K1" state)" == "done" && "$(field "$K1" reason)" == "placed: a-029@box-a" ]] &&
   grep -q "INFO ask ${K1:0:8} (acked by c-001@box-a 2 min ago): its lane a-029@box-a runs: closed as placed" <<<"$out"; then
  pass "1 an acked row whose lane runs is closed 'placed: a-029@box-a' by the tick"
else fail "1 close: $out | $(hubrow "$K1")"; fi
[[ "$(launches behind-one)" == 1 && "$(field "$Q1" reason)" == "placed: c-951@box-a" ]] && ! grep -q "one at a time" <<<"$out" &&
  pass "1 the queued row behind it is launched in the same tick (RED before: one at a time)" ||
  fail "1 behind: $out | $(hubrow "$Q1") | $(cat "$T/launch.log")"
atick LAUNCH_ID=c-952 MAP_JSON="$(map a-029 a-029-claimed-live)" >/dev/null 2>&1
[[ "$(launches claimed-live)" == 0 ]] && pass "1 a tick after launches the closed row no second time" ||
  fail "1 relaunched: $(cat "$T/launch.log")"

# 2. no lane past the claim limit: back in line ---------------------------------
brief box-a claimed-dead; brief box-a behind-two
queue box-a "$K2" claimed-dead 3600; queue box-a "$Q2" behind-two 1800
ack "$K2" c-001@box-a 660
: >"$T/launch.log"
out="$(atick LAUNCH_ID=c-953 MAP_JSON="$(map a-031 a-031-something-else)" 2>&1)"
if grep -q "INFO ask ${K2:0:8} (claimed-dead) was acked by c-001@box-a 11 min ago and no lane runs it: back in line at its place after SPAWN_PLACE_CLAIM_MIN 10 min (SPL-9543)" <<<"$out" &&
   [[ -s "$T/launch.log" ]] && ! grep -q "one at a time" <<<"$out"; then
  pass "2 an acked row with no lane past SPAWN_PLACE_CLAIM_MIN goes back in line, named, and the line moves"
else fail "2 back: $out | $(hubrow "$K2") | $(cat "$T/launch.log")"; fi
done_ "$K2"; done_ "$Q2"

# 3. a start in progress holds only itself -------------------------------------------
brief box-a claimed-starting; brief box-a behind-three
queue box-a "$K3" claimed-starting 3600; queue box-a "$Q3" behind-three 1800
ack "$K3" c-001@box-a 60
: >"$T/launch.log"
out="$(atick LAUNCH_ID=c-954 MAP_JSON="$(map)" 2>&1)"
[[ "$(field "$K3" state)" == acked && "$(launches claimed-starting)" == 0 && "$(launches behind-three)" == 1 ]] &&
  pass "3 a start in progress (acked 1 min ago, no lane yet) is not started twice, and the row behind it starts (SPL-9542)" ||
  fail "3 in progress: $out | $(hubrow "$K3") | $(cat "$T/launch.log")"
grep -q "INFO placing ${K3:0:8} (acked by c-001@box-a 1 min ago): each holds only itself" <<<"$out" &&
  pass "3 the line names who acked the row and how long ago" || fail "3 line: $out"
done_ "$K3"

# 4. CONTROL the map cannot be read: keep holding ---------------------------------
brief box-a claimed-unknown
queue box-a "$K4" claimed-unknown 3600
ack "$K4" c-001@box-a 660
: >"$T/launch.log"
out="$(atick LAUNCH_ID=c-955 MAP_JSON= 2>&1)"
out2="$(atick LAUNCH_ID=c-956 MAP_JSON='{"fleet":"main","hub":"down","lanes":[]}' 2>&1)"
[[ "$(field "$K4" state)" == acked && "$(field "$K4" acked_by)" == c-001@box-a && ! -s "$T/launch.log" ]] &&
  grep -q "holds only itself" <<<"$out" && grep -q "holds only itself" <<<"$out2" && ! grep -q "back in line" <<<"$out$out2" &&
  pass "4 CONTROL an unread map (no output, hub not ok): the row past the limit stays acked, nothing launched" ||
  fail "4 unknown: $out | $out2 | $(hubrow "$K4") | $(cat "$T/launch.log")"
done_ "$K4"; done_ "$Q3"

# 5. the hub refuses the row for a missing link: one end, no loop ------------------
K5=95430008-0000-4000-8000-000000000008
brief box-a claimed-unlinked
queue box-a "$K5" claimed-unlinked 3600
ack "$K5" c-001@box-a 660
touch "$T/hub/unlinked"
out="$(atick LAUNCH_ID=c-957 MAP_JSON="$(map)" 2>&1)"
out2="$(atick LAUNCH_ID=c-958 MAP_JSON="$(map)" 2>&1)"
rm -f "$T/hub/unlinked"
[[ "$(field "$K5" state)" == declined && "$(field "$K5" reason)" == *"without a live discussion and an issue"* ]] &&
  grep -q "WARN ask ${K5:0:8} names no live discussion or no issue: declined" <<<"$out" && ! grep -q "${K5:0:8}" <<<"$out2" &&
  pass "5 a row the hub refuses as ask_unlinked is declined with the reason, once; the next tick does not name it" ||
  fail "5 unlinked: $out | $out2 | $(hubrow "$K5")"

echo "-- spl-spawn-place-acked-row.tst.sh: $fails failed"
(( fails == 0 ))
