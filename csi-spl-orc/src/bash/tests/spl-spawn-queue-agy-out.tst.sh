#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 1473-1915 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 13b. SPL-3018: the agy swap target out of quota. Its record on this bo
#          The preamble (fake hub, placer sandbox) and the helper
#          definitions of the sections before it are copied from
#          spl-spawn-queue.tst.sh; the cases themselves are unchanged.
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
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/hub" "$T/briefs" "$T/agent-home"
export SPOOL_TEST=1
# spec 166 rows B9 and B10: the placer runs at the wall clock here; the
# work windows are pinned open (their own test: spl-work-windows.tst.sh)
export WORK_WINDOW_FORCE=open
# The specs repo the enqueue's epic+spec check reads (LI_SPEC_REPO): spec 135
# on origin/master. No issue without an epic and a git spec (owner HUM-10, t1
# 7a98c2d1 msg 5863d0d6): a placed brief names both.
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"
# Every placed brief names its discussion too (spec 153 3.20, SPL-4797): case 16c.
# Every R7 seat brief (slug -reviewer) asks for the review: first line (SPL-8443): case 48.
# shellcheck disable=SC2016 # the backticks are the brief's literal text
RL='ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<your session log path>`'
ES=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\nTopic: 7c0de153-0000-4000-8000-000000003170\n'"$RL"

# The hub stub: rdb 0097 + 0099 + 0180 rows in one JSON file, epoch times.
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
OPEN = ("open", "acked", "queued", "paused")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
def rank(r): return 1 if r.get("flag") and r.get("class") != "ci" else RANK.get(r.get("class", ""), 5)
# rdb 0241 + spec 150 B9: the discussion's priority (HUB_PRIOS, {uuid: 1..5}), 3 without one, ranks first
# HUB_PRIO_DEFAULT: the priority of an ask with none (3); the band-pick cases run at 4 (spec 150 B15b, Q6 = A)
def prio(r): return json.loads(os.environ.get("HUB_PRIOS") or "{}").get(r.get("discussion") or "", int(os.environ.get("HUB_PRIO_DEFAULT") or 3))
def positions():
    for role in set(r["role"] for r in rows):
        q = sorted([r for r in rows if r["role"] == role and r["state"] == "queued"], key=lambda r: (prio(r), rank(r), r["q"], r["ask_id"]))
        for n, r in enumerate(q): r["position"], r["queue_len"] = n + 1, len(q)
    for r in rows:
        if r["state"] != "queued": r["position"], r["queue_len"] = 0, 0
def out(r):
    o = dict(r); o["priority"] = prio(r); o["age_s"] = int(now - r["c"]); o["quiet_s"] = int(now - max(r["u"], r.get("r") or 0))
    o["created_at"], o["updated_at"], o["raised_at"], o["escalated_at"], o["enqueued_at"] = iso(r["c"]), iso(r["u"]), iso(r.get("r")), iso(r.get("e")), iso(r.get("q"))
    for k in ("c", "u", "r", "e", "q"): o.pop(k, None)
    for k in ("acked_by", "closed_by", "reason", "raised_at", "escalated_at", "enqueued_at", "placement", "position", "queue_len"):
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
        if r["ask_id"] == kv["id"]:
            if kv.get("discussion") and not r.get("discussion"): r["discussion"] = kv["discussion"]; save()  # fills NULL, never overwrites (spec 150 B10b)
            answer([r])
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"], "topic": kv.get("topic", ""),
         "summary": kv.get("summary", ""), "discussion": kv.get("discussion", ""), "state": "open", "acked_by": "", "closed_by": "", "reason": "", "raised_n": 0,
         "placement": "", "writer_box": os.environ.get("SPOOL_DESK_BOX", "box-desk"), "c": now, "u": now}
    rows.append(r); save(); answer([r], True)
if op == "holds":  # spec 153 3.22.8 (row Q3): the whole map; a row of the line it leaves out is cleared
    if os.environ.get("HOLDS_LOG"): open(os.environ["HOLDS_LOG"], "a").write(kv["holds"] + "\n")
    if os.environ.get("HOLDS_FAIL"): print("hub refused: bad_frame (400): ask_op must be put, list, ...", file=sys.stderr); sys.exit(1)
    m = json.loads(kv["holds"])
    for r in rows:
        if r["role"] == "orch" and (r["state"] == "queued" or (r["state"] == "acked" and r.get("q"))): r["hold_reason"] = m.get(r["ask_id"], "")
    save(); answer([])
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if r["state"] not in OPEN:
        print("hub refused: ask_closed (409): already %s by %s: %s" % (r["state"], r["closed_by"], r["reason"]), file=sys.stderr); sys.exit(1)
    if op == "ack": r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "raise": r["raised_n"] += 1; r["r"] = now
    elif op == "escalate": r["e"] = now
    elif op == "release":
        if r["state"] == "acked": r["state"] = "open"
    elif op == "queue":
        if not (kv.get("class") or r.get("class")):
            print("hub refused: bad_frame (400): a queued ask needs class ci, refactor, bug or feature", file=sys.stderr); sys.exit(1)
        if kv.get("class"): r["class"] = kv["class"]
        if kv.get("flag"): r["flag"], r["flag_msg"], r["flag_by"], r["flag_at"] = kv["flag"], kv.get("flag-msg", ""), kv["by"], iso(now)
        r["state"], r["u"] = "queued", now
        r.setdefault("q", now)
        if kv.get("placement"): r["placement"] = kv["placement"]
    elif op == "category":
        if kv.get("category") and kv["category"] not in ("coding", "coding/hard", "review", "review/r7"):
            print("hub refused: unknown_category (400): no category %s" % kv["category"], file=sys.stderr); sys.exit(1)
        r["work_kind"], r["category_path"] = kv.get("work-kind", ""), kv.get("category", "")
    else:
        print("hub refused: bad_frame (400): ask_op", file=sys.stderr); sys.exit(1)
    r["writer_box"] = os.environ.get("SPOOL_DESK_BOX", "box-desk")
    save(); answer([r])
print("hub refused: unknown_ask (404): no such ask in this fleet", file=sys.stderr); sys.exit(1)
STUB
chmod +x "$T/bin/hub"

# spool-send.sh stub: one line per message "<from> <to> <kind> <task> <body>".
cat >"$T/bin/send" <<'STUB'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2;; --to) to="$2"; shift 2;; --kind) kind="$2"; shift 2;;
  --task) task="$2"; shift 2;; --body) body="$2"; shift 2;; --no-ask) shift;; *) shift 2;; esac; done
printf '%s %s %s %s %s\n' "$from" "$to" "$kind" "$task" "$(tr '\n' ' ' <<<"$body")" >>"$SEND_LOG"
STUB
chmod +x "$T/bin/send"
cat >"$T/bin/owner" <<'STUB'
#!/usr/bin/env bash
cat >>"$OWNER_LOG"
STUB
chmod +x "$T/bin/owner"
# the lane map stub: {lanes: $LANES} (an array of {agent_id, agent_box, state})
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": ${LANES:-[]}}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
# the hub's token burn stub (GET /v1/operator/fleet-tokens): $BURN_JSON, or nothing
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncat "$BURN_JSON" 2>/dev/null\n' >"$T/bin/burn"; chmod +x "$T/bin/burn"; mkdir -p "$T/burn"
# the launcher stub: prints "<ID> <PANE>" (LAUNCH_ID), or exits LAUNCH_RC;
# the slug LAUNCH_HOLD_SLUG alone gets spawn-window's HOLD (exit 10), and so
# does a launch as a vendor of LAUNCH_HOLD_VENDORS, with that vendor's weekly reason,
# and the slugs of LAUNCH_DARK_SLUG their pinned box's silence (exit 8, remote exit 5),
# the slugs of LAUNCH_NOCLI_SLUG its REFUSED for a missing vendor CLI (exit 13)
cat >"$T/bin/launch" <<'STUB'
#!/usr/bin/env bash
echo "$*${SPAWN_BOX:+ SPAWN_BOX=$SPAWN_BOX}" >>"$LAUNCH_LOG"
echo "$5 SPAWN_LANE_TOPIC=${SPAWN_LANE_TOPIC-<unset>}" >>"$LAUNCH_LOG.env"
echo "$5 BOX_PICK_REVIEW_SEAT=${BOX_PICK_REVIEW_SEAT-<unset>}" >>"$LAUNCH_LOG.seat"
echo "$5 BOX_PICK_OVERFLOW=${BOX_PICK_OVERFLOW-<unset>}" >>"$LAUNCH_LOG.ovf"
echo "$5 SPAWN_ASK_ID=${SPAWN_ASK_ID-<unset>}" >>"$LAUNCH_LOG.ask"
echo "spawn-window: c-001 asked for $2" >&2
[ -z "${LAUNCH_ERR:-}" ] || echo "$LAUNCH_ERR" >&2
if [ -n "${LAUNCH_HOLD_SLUG:-}" ] && [ "$5" = "$LAUNCH_HOLD_SLUG" ]; then
  echo "spawn-window: HOLD auto: waiting: grok weekly >= 90% on box-a: queue the lane, spawn nothing." >&2; exit 10
fi
if [[ " ${LAUNCH_HOLD_VENDORS:-} " == *" $1 "* ]]; then  # SPL-8301: that vendor at its weekly mark on every box
  echo "spawn-window: HOLD auto: waiting: $1 weekly >= 90% on box-a [box-a $1 weekly 100% hub read 3m ago]: queue the lane, spawn nothing." >&2; exit 10
fi
if [[ " ${LAUNCH_DARK_SLUG:-} " == *" $5 "* ]]; then
  echo "spawn-remote: no reply from $SPAWN_BOX within 300s (task t1); it may still come" >&2
  echo "spawn-window: the spawn on SPAWN_BOX=$SPAWN_BOX did not start (spawn-remote exit 5)" >&2; exit 8
fi
if [[ " ${LAUNCH_NOCLI_SLUG:-} " == *" $5 "* ]]; then
  echo "spawn-window: REFUSED auto ($1) on ${SPAWN_BOX:-box-desk}: ${NOCLI_WHY:-the lane would start here and this box has no $1 CLI for the agent user} (measured there: grok,mistral); nothing was spawned" >&2; exit 13
fi
[ "${LAUNCH_RC:-0}" = 0 ] || exit "$LAUNCH_RC"
echo "${LAUNCH_ID:-c-281} %42"
STUB
chmod +x "$T/bin/launch"
# the archive read (SPL-4955, SPL-5671) and the pause read (spec 179): every topic live unless a case says otherwise
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-live"; chmod +x "$T/bin/archived-live"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "${WINDOWS:-12}"\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${PICK_BOXES:-}" ] || echo "$PICK_BOXES"\necho "pick=${PICK:-box-desk reason=below its low mark}"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf 'brief text\n%s\n' "$ES" >"$T/briefs/hub-pg-split.md"

for m in pc sat; do
  mkdir -p "$T/$m/spool/c-001/inbox" "$T/$m/spool/dispatch"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/$m/spool/dispatch/lease.conf"
done

# SPOOL_AGENT_HOME: an agent home with no agy login. The fallback lib drops a
# cached reading taken under another account than the agent user's newest agy
# log names (SPL-7759), so without the pin a box with agy signed in threw
# 13b2b's fixtures away and read agy out (SPL-7923).
menv() {
  local m="$1" box=box-desk; [[ "$m" == sat ]] && box=sat
  printf '%s\n' "SPOOL_ROOT=$T/$m/spool" "SPOOL_BOX_ENV=$T/$m/spool/box.env" "SPOOL_DESK_BOX=$box" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "ASKS_OWNER_CMD=$T/bin/owner" "OWNER_LOG=$T/owner.log" "ASKS_MAX_RAISES=4" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
    "SPAWN_SHARE_BANDS={\"refactor\": [20, 30], \"bug\": [20, 30], \"feature\": [40, 100]}" "RHYTHM_NOW=2026-01-15T12:00Z" \
    "TOKEN_BURN_STATE_DIR=$T/burn" "SPAWN_PLACE_BURN_CMD=$T/bin/burn" "BURN_JSON=$T/burn.json" \
    "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/archived-live" "SPAWN_PLACE_PAUSED_CMD=$T/bin/archived-live" \
    "SPOOL_AGENT_HOME=$T/agent-home" \
    "SPAWN_PLACE_BOXES=sat,box-b,lab-deb-box,bx1,bx2,bx3,bx4,bx5"  # the boxes a hand pin may name (SPL-7944): lease.conf here lists none
}
on() {  # <machine> <action> [env...]
  local m="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$m")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    # DO_LOG_REAL=1: the run'"'"'s own do_log, which sets the GLOBAL msg (SPL-3762)
    [[ "${DO_LOG_REAL:-0}" != 1 ]] || source <(awk '"'"'/^(_do_log[a-z_]*|do_log)\(\) \{/,/^}/'"'"' "'"$PROJ_ROOT"'/run")
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
listrow() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -c --arg i "$1" '.asks[] | select(.ask_id == $i)'; }
put() {  # ID FROM TOPIC SUMMARY
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from "$2" --topic "$3" --summary "$4" >/dev/null
}
sends() { cat "$T/send.log" 2>/dev/null; }

[[ -s "$T/hub/main.json" ]] || echo "[]" >"$T/hub/main.json"
# helper definitions copied from the sections before this part
printf '%s\n' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' >"$T/briefs/no-topic.md"
printf '%s\n' "$ES" >"$T/briefs/with-topic.md"
P8=$T/proc8125
mkp() {  # PID PPID COMM [CGROUP]
  mkdir -p "$P8/$1"; printf '%s\n' "$3" >"$P8/$1/comm"; printf 'Name:\t%s\nPPid:\t%s\n' "$3" "$2" >"$P8/$1/status"
  [[ -z "${4:-}" ]] || printf '%s\n' "$4" >"$P8/$1/cgroup"
}
mkdir -p "$T/tmux8125"
printf '#!/usr/bin/env bash\nprintf "4100\\tc-003@box-desk\\n"\n' >"$T/tmux8125/tmux"; chmod +x "$T/tmux8125/tmux"
GQ="$T/pc/spool/asks"; HB="$T/pc/spool/c-281"; mkdir -p "$HB"
gap() {  # MIN_AGO_LAUNCH [env...]: the room verdict, launch MIN_AGO_LAUNCH ago
  local ago="$1"; shift
  touch -d "@$(( $(date +%s) - ago * 60 ))" "$GQ/.place.last"
  # shellcheck disable=SC2016 # expanded in the child shell
  on pc 'spl_asks_init >/dev/null 2>&1; if why="$(spl_spawn_place_no_room)"; then echo "hold: $why"; else echo room; fi' SPAWN_PLACE_GAP_MIN=10 "$@" 2>&1
}
iso() { date -u -d "@$(( $(date +%s) - $1 * 60 ))" +%Y-%m-%dT%H:%M:%SZ; }
burn() { printf '%s\tagy\tgemini\t%s\t%s\t0\t0\t0\t%s\t0\n' "$1" "$(( ($(date +%s) - $2 * 60) / 60 * 60 ))" "$3" "$4" >"$T/burn/buckets.tsv"; }
hubburn() { jq -n --arg a "$1" --arg b "$2" --argjson m "$3" --arg t "$(iso "$4")" '{by_agent: [{agent_id: $a, box: $b, vendor: "agy", is_metered: $m, last_active: $t}]}' >"$T/burn.json"; }
mkdir -p "$T/pc/spool/a-394"; printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$T/pc/spool/a-394/heartbeat.json"
gapcount() {  # prints "<held minutes> <first free minute>" over minutes 0..11
  local m held=0 free=-1 o
  for m in 0 1 2 3 4 5 6 7 8 9 10 11; do
    o="$(gap "$m")"
    if [[ "$o" == hold:* ]]; then held=$((held + 1)); elif (( free < 0 )); then free=$m; fi
  done
  echo "$held $free"
}
mkdir -p "$HB"; printf '{"progress_ts": "%s"}\n' "$(iso 0)" >"$HB/heartbeat.json"
CD="$T/pc/spool/dispatch/cordon"; mkdir -p "$CD"
cordon() {  # BOX MIN AT: written AT seconds after "now" (the launch at minute 0)
  printf 'until=%s at=%s by=c-001 min=%s\n' "$(( $(date +%s) + $2 * 60 ))" "$(date -u -d "@$(( $(date +%s) + $3 ))" +%FT%TZ)" "$2" >"$CD/$1"
}
W7096="$T/pc/spool/asks/.place.wait"; cp "$W7096" "$W7096.keep"
placed() {
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic t --summary "lane $3" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$1" --by c-001@box-desk --class "$2" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$1" --by c-001@box-desk --reason "placed: $3@box-desk" >/dev/null
}
# the classed lanes of the old section 6 (placed in the hub, then exported), as before the split
n=0
# placed ID CLASS AGENT: a lane placed from the queue with that class
placed() {
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic t --summary "lane $3" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$1" --by c-001@box-desk --class "$2" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$1" --by c-001@box-desk --reason "placed: $3@box-desk" >/dev/null
}
lane_ids=()
for c in refactor refactor refactor bug feature feature feature feature feature feature; do
  n=$((n + 1)); id="$(printf 'b%07d-0000-4000-8000-%012d' "$n" "$n")"; placed "$id" "$c" "c-3$(printf %02d "$n")"
  lane_ids+=("c-3$(printf %02d "$n")")
done
# 10 classed lanes (refactor 30%, bug 10%, feature 60%) + 2 placed before the class existed
LANES="$(printf '%s\n' "${lane_ids[@]}" c-398 c-399 | jq -R -s -c '[split("\n")[] | select(length > 0) | {agent_id: ., agent_box: "box-desk", state: "live"}]')"
export LANES
B1=f3f3f3f3-0000-4000-8000-000000000003
LANES="$(jq -c '. + [{agent_id: "c-311", agent_box: "box-desk", state: "live"}]' <<<"$LANES")"
mkdir -p "$T/pc/spool/c-398/lifetime"; printf '# a brief\nClass: refactor\n' >"$T/pc/spool/c-398/lifetime/brief.md"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/big-asks.json" >"$T/bin/bighub"; chmod +x "$T/bin/bighub"
mkdir -p "$T/sharetmp"
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/grok-head.md"
D6=91919191-0000-4000-8000-000000000006
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-pin.md"
printf '# Review of a lane\n%s\n' "$ES" >"$T/briefs/dark-seat-reviewer.md"
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-behind.md"
dark_row() {  # ID SLUG
  put "$1" c-002@box-desk "dispatch-5143-${1:0:4}" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
}
dark_tick() {  # [env...]: a tick once the 10 min gap has passed
  [[ ! -e "$T/pc/spool/asks/.place.last" ]] || touch -d "@$(( $(date +%s) - 11 * 60 ))" "$T/pc/spool/asks/.place.last"
  on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 SPAWN_PLACE_DARK_RETRY_MIN=0 LAUNCH_DARK_SLUG=dark-pin "$@" 2>&1
}
dark_placed() { local i n=0; for i in "$@"; do [[ "$(jq -r .reason <<<"$(hubrow "$i")")" == placed:* ]] && n=$((n + 1)); done; echo "$n"; }
printf '2026-01-15T12:00Z\t%s\t%s\tc-001@box-desk\n' "$D6" "$(sed -n 's/^SPL_SPAWN_REVIEW_SEAT_GO=//p' "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh")" >>"$T/pc/spool/asks/bypass.tsv"
DF="$T/pc/spool/asks/.place.dark"
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx16.md"
printf '# R7 reviewer of SPL-5304\nAuthor: o-208@sat (codex)\nAlso names c-989.\n' >"$T/briefs/cx-reviewer.md"
mkdir -p "$T/tmux12h"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "c-100 fix x" "boxa: o-805 codex seat" "o-806" "g-012 y" "AGY-3 z" "x-123 not an agent" "bash"\n' >"$T/tmux12h/tmux"
chmod +x "$T/tmux12h/tmux"
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/x.vue\n%s\n' "$ES" >"$T/briefs/ui-hover.md"
printf 'Class: bug. Kind: specs_and_docs. Rewrite csi-spl-doc/doc/md/x.md\n%s\n' "$ES" >"$T/briefs/docs-x.md"
printf 'Kind: specs_and_docs\nR7 review of a claude row; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-review.md"
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on-13.yaml"
printf 'Kind: complex_coding\nSplit csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-code.md"
printf 'Kind: specs_and_docs\nData: secret\nR7 review; files csi-spl-wui/src/utils/search.mjs\n%s\n' "$ES" >"$T/briefs/ui-data.md"
printf 'Kind: specs_and_docs\nYou review. Data rule: claude, grok or mistral review it, never agy or qwen.\n5. `git grep -n "in:" -- csi-spl-wui/src/utils/search.mjs`\n%s\n' "$ES" >"$T/briefs/ui-data-prose.md"
printf 'Kind: secret\nThe cross-vendor R7 reviewer of c-709@box-desk, review only.\n%s\n' "$ES" >"$T/briefs/sec-x-reviewer.md"
printf 'Kind: secret\nRotate the unlock key handling in csi-spl-api.\n%s\n' "$ES" >"$T/briefs/sec-code.md"
printf 'Kind: secret\nAuthor: m-709@box-desk\nR7 review of m-709@box-desk; files csi-spl-wui/src/utils/key.mjs; asks go to c-001.\n%s\n' "$ES" >"$T/briefs/sec-ui-reviewer.md"
printf 'Kind: secret\nAuthor: g-709@box-desk\nR7 review of g-709 (prior seat c-711); files csi-spl-wui/src/utils/key.mjs\n%s\n' "$ES" >"$T/briefs/sec-grok-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-715@box-desk\nR7 review of c-715; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-docs-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the plan of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/r99-plan-panel-seat.md"
printf 'Kind: specs_and_docs\nAuthor: m-718@box-desk\nRead-only panel seat on the plan of m-718; it names csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/r98-plan-panel-seat.md"
# 13b. SPL-3018: the agy swap target out of quota. Its record on this box is
# agy's banner in the watchdog's pane capture (ctx*/a-*/pane, reset = the
# capture's mtime + "Resets in"), or lane-mix's S2 kind=limit verdict on an
# a- lane. A review row (Kind: review, or "review" in the brief's name or
# first heading) HOLDS, queued, one INFO line with the reset, and blocks no
# other row; a non-review docs row launches claude; a stale banner = agy in.
# The review row is one by its heading only (ui-b8): a slug ending -r7 is a
# review seat (SPL-9118), and the enqueue refuses mistral on it.
Q1=bbbb0001-0000-4000-8000-000000000001; Q2=bbbb0002-0000-4000-8000-000000000002
WD13="$T/pc/spool/dispatch/wd"
mkdir -p "$WD13/ctx.3/a-860"
printf '> Read and follow your seed\n\n⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\nError ID: x-1\n' >"$WD13/ctx.3/a-860/pane"
printf '# Lane brief: the cross-vendor R7 reviewer of row B8\nKind: specs_and_docs\nfiles csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" | tee "$T/briefs/ui-r7.md" >"$T/briefs/ui-b8.md"
printf 'Kind: specs_and_docs\nRewrite the help text in csi-spl-wui/src/pages/help.vue\n%s\n' "$ES" >"$T/briefs/ui-help.md"
put "$Q1" c-002@box-desk dispatch-placer-agy-quota "SPAWN REQUEST ui r7"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$Q1" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-r7 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$Q1")")" == open ]] &&
  grep -q "FATAL SPAWN_PLACE=mistral:ui-r7 refused: mistral sits on no review (review seat ui-r7" <<<"$out" &&
  pass "SPL-9118: a mistral placement on a -r7 slug is refused at the enqueue, not queued" || fail "mistral on -r7: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$Q1" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-b8 2>&1)" || fail "enqueue of the review row mistral:ui-b8: $out"
put "$Q2" c-002@box-desk dispatch-placer-agy-quota "SPAWN REQUEST ui help"
on pc do_spl_spawn_enqueue ASK_ID="$Q2" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-help >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-511 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q1")")" == queued ]] && ! grep -q "ui-b8" "$T/launch.log" &&
  grep -q "INFO hold: ask ${Q1:0:8}: a review row stays cross-vendor (SPL-2942), and agy is out of quota until 20[0-9-]*T[0-9:]*Z (a-860 banner" <<<"$out" &&
  grep -q "^${Q1}"$'\t'".*agy is out of quota until" "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3018: agy out + a review row: held, queued, not launched, the reset named" || fail "agy out review: $out | $(cat "$T/launch.log")"
[[ "$(jq -r .reason <<<"$(hubrow "$Q2")")" == "placed: c-511@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/ui-help.md ui-help$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as claude: .*agy is out of quota until" <<<"$out" &&
  pass "SPL-3018: agy out + a non-review docs row: claude, and the held review row blocks it not" || fail "agy out docs: $out | $(cat "$T/launch.log")"
rm -rf "$WD13/ctx.3"; mkdir -p "$WD13/ctx.1/a-861"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-861/out.s2"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-512 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${Q1:0:8}: .*agy is out of quota until .*(a-861 S2 kind=limit" <<<"$out" &&
  pass "SPL-3018: lane-mix's S2 kind=limit verdict on an a- lane holds it too" || fail "agy verdict: $out | $(cat "$T/launch.log")"
rm -rf "$WD13/ctx.1"; mkdir -p "$WD13/ctx.3/a-860"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WD13/ctx.3/a-860/pane"
touch -d '14 hours ago' "$WD13/ctx.3/a-860/pane"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-513 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$Q1")")" == "placed: a-513@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-b8.md ui-b8$" "$T/launch.log" && ! grep -q "^${Q1}"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3018 control: a banner past its reset = agy in: the review row launches agy" || fail "agy in: $out | $(cat "$T/launch.log")"
rm -rf "$WD13"

# 13b2. SPL-3846: agy_out reads only live lanes. A box on 2026-10-27 held every
# agy row until 10-30T22:5xZ on dead a-338/a-665 captures ("Resets in 91h")
# and a 90-min-old S2, while agy answered on both boxes. Live = an id in a
# fresh agent-run.tsv; an answered probe (dispatch/vendor-probe/agy.ok) drops
# any record not newer than it.
AR="$T/pc/spool/dispatch/agent-run.tsv"
agyout() { on pc 'spl_spawn_place_agy_out' 2>&1; }
runrep() { { echo "# agent-run v1 ${2:-$(date +%s)}"; for i in $1; do printf '%s\trun\n' "$i"; done; } >"$AR"; }
mkdir -p "$WD13/ctx.3/a-338"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 91h.\n' >"$WD13/ctx.3/a-338/pane"
runrep "c-001 a-900"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: the banner of a dead a- id (not in a fresh agent-run.tsv) holds nothing" || fail "dead banner: $out"
runrep "c-001 a-338"
out="$(agyout)"
grep -q "agy is out of quota until 20[0-9-]*T[0-9:]*Z (a-338 banner, Resets in 91h" <<<"$out" &&
  pass "SPL-3846 control: the same banner on a live id still holds" || fail "live banner: $out"
runrep "c-001 a-900" "$(( $(date +%s) - 900 ))"
out="$(agyout)"
[[ -n "$out" ]] && pass "SPL-3846 control: a stale agent-run.tsv = liveness unknown, the banner holds as before" || fail "stale report: $out"
# SPL-4965: the watchdog rewrites its capture each pass, so the mtime is no read
# time: "until" rolled forward for as long as a static banner stayed on screen.
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 1h0m0s.\n' >"$WD13/ctx.3/a-338/pane"
touch -d '3 hours ago' "$WD13/ctx.3/a-338/pane"; rm -f "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"; runrep "c-001 a-338"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-4965: a 1 h banner read 3 h ago holds nothing" || fail "old banner: $out"
touch "$WD13/ctx.3/a-338/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-4965 RED CONTROL: the same banner recaptured now does not roll until forward (FAILs before: until = mtime + 1 h)" || fail "rolled: $out"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h0m0s.\n' >"$WD13/ctx.3/a-338/pane"
out="$(agyout)"
grep -qE "agy is out of quota until 20[0-9-]*T[0-9:]*Z \(a-338 banner, Resets in 2h0m0s, read 0m ago\)" <<<"$out" &&
  pass "SPL-4965 control: a real limit, a NEW banner, holds, and the line says how old the read is" || fail "new banner: $out"
sed -i "s/^\(Resets in 2h0m0s\t\).*/\1$(( $(date +%s) - 1800 ))/" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"; touch "$WD13/ctx.3/a-338/pane"
out="$(agyout)"
grep -q "read 30m ago)" <<<"$out" && pass "SPL-4965 control: inside its own reset the banner still holds, its age from the first sighting" || fail "aged banner: $out"
rm -rf "$WD13/ctx.3"; agyout >/dev/null
[[ ! -s "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv" ]] && pass "SPL-4965: a record gone from the watchdog dir is forgotten" || fail "forget: $(cat "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv")"
mkdir -p "$WD13/ctx.1/a-665"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-665/out.s2"
runrep "c-001"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: the S2 kind=limit of a dead a- id holds nothing" || fail "dead S2: $out"
runrep "c-001 a-665"
out="$(agyout)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-3846 control: the S2 of a live id holds" || fail "live S2: $out"
mkdir -p "$T/pc/spool/dispatch/vendor-probe"; touch -d '1 hour ago' "$WD13/ctx.1/a-665/out.s2"
touch "$T/pc/spool/dispatch/vendor-probe/agy.ok"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: an agy probe that answered after the S2 drops it" || fail "probe S2: $out"
touch -d '2 hours ago' "$T/pc/spool/dispatch/vendor-probe/agy.ok"
out="$(agyout)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-3846 control: a probe older than the S2 drops nothing" || fail "old probe: $out"
rm -rf "$WD13" "$AR" "$T/pc/spool/dispatch/vendor-probe"

# 13b2b. SPL-6891: agy's cached quota probe holds too. On 2026-11-30 a-614 and
# a-902 stopped at once on "Individual quota reached"; each was closed, which
# dropped the only live record, while agy-quota.tsv (the fallback lib's
# reading) still said gemini-weekly 0.000000 until 12-03. The probe is read
# from its file only, and nothing is re-probed. The fallback lib's own rule
# wins: a listed model with room = agy is in. SPL-7619: a 0 holds until its
# reset whatever the file's age (a-202 12-09, a-620 12-10: the reading was
# past cache_s, sat's agy read in, the fall-over placed both into it).
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
sed 's/enabled: true/enabled: false/' "$T/agyfb.yaml" >"$T/agyfb-off.yaml"
# SPL-8032: the readings carry the fixture account (SPL-7759 reuses a cached
# reading only under the account it was read under), whoever runs the suite:
# agy's account comes from a fixture home, never the runner's own agy login,
# and a cache miss reads nothing live.
AGH="$T/agyhome13b2b"; mkdir -p "$AGH/.gemini/antigravity-cli/log"
echo 'applyAuthResult: email=fixture@example.com' >"$AGH/.gemini/antigravity-cli/log/cli-20261201_000000.log"
AGA="$(printf '%s' fixture@example.com | sha256sum | cut -c1-8)"
printf 'claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n' >"$VP/agy-models.tsv"; echo "$AGA" >"$VP/agy-models.tsv.account"
agyq() { on pc 'spl_spawn_place_agy_out' SPOOL_AGY_FALLBACK_CNF="${1:-$T/agyfb.yaml}" SPOOL_AGENT_HOME="$AGH" SPOOL_AGY_QUOTA_CMD=false SPOOL_AGY_MODELS_CMD=false 2>&1; }
quota() { printf 'gemini-weekly\t%s\t%s\ngemini-5h\t0.900000\t-\n3p-weekly\t%s\t2026-12-06T09:30:19Z\n3p-5h\t1.000000\t-\n' "$1" "$2" "${3:-0.000000}" >"$VP/agy-quota.tsv"; echo "$AGA" >"$VP/agy-quota.tsv.account"; }
RS="$(date -u -d '+3 hours' +%FT%TZ)"
quota 0.000000 "$RS"
out="$(agyq)"
grep -qF "agy is out of quota until $RS (quota probe gemini-weekly 0.000000 until $RS, read 0m ago)" <<<"$out" &&
  pass "SPL-6891 RED CONTROL: probe gemini-weekly 0 + a reset ahead, no live lane: agy out, the source named (FAILs before: nothing)" || fail "probe out: $out"
quota 0.000000 "$(date -u -d '-1 hour' +%FT%TZ)"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: probe 0 with its reset past: agy in" || fail "probe past: $out"
quota 0.000000 "$RS"; touch -d '10 minutes ago' "$VP/agy-quota.tsv"
out="$(agyq)"; m="$(stat -c %Y "$VP/agy-quota.tsv")"
grep -qF "agy is out of quota until $RS (quota probe gemini-weekly 0.000000 until $RS, read 10m ago)" <<<"$out" && [[ "$m" -lt "$(( $(date +%s) - 500 ))" ]] &&
  pass "SPL-7619 RED CONTROL: a probe older than cache_s with gemini-weekly 0 and its reset ahead still holds agy out, and is not re-probed (FAILs before: nothing, agy in)" || fail "probe stale: $out (mtime $m)"
quota 0.000000 "$RS" 0.500000; touch -d '10 minutes ago' "$VP/agy-quota.tsv" "$VP/agy-models.tsv"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-7619: the same stale reading whose 3p pool has room: the launch switches, agy in" || fail "probe stale fallback: $out"
touch "$VP/agy-models.tsv"
quota 0.000000 "$RS" 0.500000
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: fallback on and claude-sonnet-5-5-high's 3p pool has room: the launch switches, agy in" || fail "probe fallback: $out"
echo deadbeef >"$VP/agy-quota.tsv.account"
out="$(agyq)"
grep -qF "(quota probe gemini-weekly 0.000000 until $RS" <<<"$out" &&
  pass "SPL-8032 control: the same reading cached under another account is not reused (SPL-7759): no fallback, agy out" || fail "probe other account: $out"
echo "$AGA" >"$VP/agy-quota.tsv.account"
out="$(agyq "$T/agyfb-off.yaml")"
grep -qF "(quota probe gemini-weekly 0.000000 until $RS" <<<"$out" && pass "SPL-6891 control: the same reading with the fallback switched off: agy out" || fail "probe fb off: $out"
quota 0.000000 "$RS"; touch -d '1 minute ago' "$VP/agy-quota.tsv"; touch "$VP/agy.ok"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: an agy probe that answered after the reading drops it" || fail "probe agy.ok: $out"
rm -rf "$VP" "$AGH" "$T/agyfb.yaml" "$T/agyfb-off.yaml"

# 13b2b1. SPL-8126: a probe with no Gemini bucket proves nothing, so a closed
# lane's banner holds. On 2026-12-15 one box's agy-quota.tsv read one line,
# "gemini-weekly 0.063371 2026-12-22T13:53:08Z" (no gemini-5h), a-679 and
# a-681 stopped at their seed on "Individual quota reached, Resets in 160h"
# and were closed at 21:16Z: the live-only rule (SPL-3846) dropped both
# banners, the probe hold needs a 0, and nothing held agy on that box.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.3/a-679"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 160h.\n' >"$WD13/ctx.3/a-679/pane"
printf 'gemini-weekly\t0.063371\t%s\n' "$(date -u -d '+160 hours' +%FT%TZ)" >"$VP/agy-quota.tsv"
runrep "c-001 a-900"
out="$(agyout)"
grep -qE "^agy is out of quota until 20[0-9-]*T[0-9:]*Z \(a-679 banner, Resets in 160h, a closed lane, and the quota probe reads no gemini-5h bucket, read 0m ago\)$" <<<"$out" &&
  pass "SPL-8126 RED CONTROL: a closed lane's banner 'Resets in 160h' + a probe with no gemini-5h bucket: agy out, the source named (FAILs before: nothing, agy in)" || fail "no-bucket probe + closed banner: $out"
printf 'gemini-weekly\t0.063371\t-\ngemini-5h\t0.900000\t-\n' >"$VP/agy-quota.tsv"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: the same closed banner + a probe with both Gemini buckets: nothing held (SPL-3846 stands)" || fail "full probe + closed banner: $out"
printf '3p-weekly\t1.000000\t-\n3p-5h\t1.000000\t-\n' >"$VP/agy-quota.tsv"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
grep -qF "a closed lane, and the quota probe reads no gemini-weekly / gemini-5h bucket" <<<"$out" &&
  pass "SPL-8126: a probe with only the 3p pool: the closed banner holds, both missing buckets named" || fail "3p-only probe: $out"
rm -f "$VP/agy-quota.tsv" "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: no probe file at all: the closed banner holds nothing (SPL-3846 stands)" || fail "no probe + closed banner: $out"
printf 'gemini-weekly\t0.063371\t-\n' >"$VP/agy-quota.tsv"; touch -d '1 minute ago' "$VP/agy-quota.tsv"; touch "$VP/agy.ok"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: agy.ok newer than the no-bucket probe and the banner: nothing held" || fail "agy.ok after: $out"
rm -f "$VP/agy.ok" "$VP/agy-limit-seen.tsv"; touch "$VP/agy-quota.tsv"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 1h0m0s.\n' >"$WD13/ctx.3/a-679/pane"; touch -d '2 hours ago' "$WD13/ctx.3/a-679/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: a closed banner past its reset + a no-bucket probe: nothing held" || fail "past closed banner: $out"
rm -rf "$WD13" "$AR" "$VP"

# 13b2b2. SPL-7769: the fallback lib's fresh quota read writes agy.ok. On
# 2026-12-11 agy's login was renewed at 20:43Z and agy-quota-read.py answered
# gemini-weekly 1.000 at 20:46Z, while a-449's old banner, judged S2
# kind=limit since 20:35Z, refused every agy restart until 02:35Z: the placer
# drops a record not newer than agy.ok, but nothing wrote agy.ok.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-665"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
printf '#!/usr/bin/env bash\ncat -- "$AGYQ_OUT"\n' >"$T/bin/agyq"; chmod +x "$T/bin/agyq"
agyread() {  # WEEKLY 5H [CMD]: one fresh read through the lib, its cache dropped first
  printf 'gemini-weekly\t%s\t-\ngemini-5h\t%s\t-\n3p-weekly\t%s\t-\n3p-5h\t%s\t-\n' "$1" "$2" "${AGYQ_3P:-0.000000}" "${AGYQ_3P:-0.000000}" >"$T/agyq.out"
  [[ "${AGYQ_KEEP:-0}" == 1 ]] || rm -f "$VP/agy-quota.tsv"
  on pc 'source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh"; spool_agy_quota >/dev/null' \
    SPOOL_AGY_FALLBACK_CNF="$T/agyfb.yaml" SPOOL_AGY_PROBE_DIR="$VP" SPOOL_AGY_QUOTA_CMD="${3:-$T/bin/agyq}" AGYQ_OUT="$T/agyq.out" \
    SPAWN_DRY_RUN="${AGYQ_DRY:-0}" >/dev/null 2>&1
}
runrep "c-001 a-665"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-665/out.s2"; touch -d '1 hour ago' "$WD13/ctx.1/a-665/out.s2"
out="$(agyq)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-7769 control: a stale S2 on a live a- lane, no probe yet: agy out" || fail "stale S2 before: $out"
agyread 0.000000 0.000000
[[ ! -e "$VP/agy.ok" ]] && grep -q "(a-665 S2 kind=limit" <<<"$(agyq)" &&
  pass "SPL-7769: a read with every bucket at 0 writes no agy.ok, the S2 still holds" || fail "zero read: $(ls "$VP")"
agyread 1.000000 0.000000
[[ ! -e "$VP/agy.ok" ]] && pass "SPL-7769: gemini-weekly 1 but gemini-5h 0 writes no agy.ok (it would drop that reading)" || fail "half read: $(ls "$VP")"
agyread 1.000000 1.000000 false
[[ ! -e "$VP/agy.ok" ]] && grep -q "(a-665 S2 kind=limit" <<<"$(agyq)" &&
  pass "SPL-7769: a failed read writes no agy.ok, the S2 still holds" || fail "failed read: $(ls "$VP")"
agyread 1.000000 1.000000
out="$(agyq)"
[[ -e "$VP/agy.ok" && -z "$out" ]] &&
  pass "SPL-7769 RED CONTROL: a stale S2, then a read with Gemini at 1: agy.ok written, the S2 dropped, agy in (FAILs before: no writer, out for 6 h)" || fail "good read: $out | $(ls "$VP")"
touch -d '2 minutes ago' "$VP/agy.ok"
rm -rf "$WD13/ctx.1/a-665"; agyq >/dev/null; mkdir -p "$WD13/ctx.1/a-666"; runrep "c-001 a-666"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-666/out.s2"
out="$(agyq)"
grep -q "(a-666 S2 kind=limit" <<<"$out" && pass "SPL-7769 control: a limit first seen after the good read still holds" || fail "new S2 after ok: $out"
# SPL-7803 (R7 N2 of SPL-7769): the reads that must NOT write agy.ok.
rm -f "$VP/agy.ok"
AGYQ_DRY=1 agyread 1.000000 1.000000
[[ ! -e "$VP/agy.ok" && ! -e "$VP/agy-quota.tsv" ]] &&
  pass "SPL-7803: SPAWN_DRY_RUN=1 with no cached read: no agy.ok, no quota file" || fail "dry run: $(ls "$VP")"
AGYQ_3P=1.000000 agyread 0.000000 0.000000
[[ ! -e "$VP/agy.ok" ]] && pass "SPL-7803: only the 3p pool (Claude/GPT) at 1, Gemini at 0: no agy.ok" || fail "3p only: $(ls "$VP")"
agyread 0.030000 0.500000
[[ ! -e "$VP/agy.ok" ]] && pass "SPL-7803: gemini-weekly 0.03, above 0 but below weekly_min 0.05: no agy.ok" || fail "below weekly mark: $(ls "$VP")"
agyread 0.500000 0.030000
[[ ! -e "$VP/agy.ok" ]] && pass "SPL-7803: gemini-5h 0.03, below five_hour_min 0.05: no agy.ok" || fail "below 5h mark: $(ls "$VP")"
agyread 1.000000 1.000000
rm -f "$VP/agy.ok"
AGYQ_KEEP=1 agyread 1.000000 1.000000 false
[[ ! -e "$VP/agy.ok" && -s "$VP/agy-quota.tsv" ]] &&
  pass "SPL-7803: a cache hit (fresh cached Gemini 1, the command would fail) writes no agy.ok: only a fresh read does" || fail "cache hit: $(ls "$VP")"
# SPL-7803 (R7 N3): agy.ok says "ready" only when the quota file it vouches
# for was written. Plant: the probe dir is unwritable (as root, whom mode bits
# do not stop: the account file's path is a directory); agy.ok exists from an
# earlier read, so only its mtime can tell.
rm -f "$VP/agy-quota.tsv" "$VP/agy-quota.tsv.account"; touch -d '2 hours ago' "$VP/agy.ok"
if [[ "$(id -u)" == 0 ]]; then mkdir -p "$VP/agy-quota.tsv.account"; else chmod 555 "$VP"; fi
agyread 1.000000 1.000000
okage=$(( $(date +%s) - $(stat -c %Y "$VP/agy.ok") ))
chmod 755 "$VP"; rm -rf "$VP/agy-quota.tsv.account"
(( okage > 3600 )) &&
  pass "SPL-7803 RED CONTROL: the quota file write fails: agy.ok is not touched (FAILs before: touched, 'ready' with no quota file)" || fail "write failed, agy.ok age ${okage}s: $(ls "$VP")"
touch -d '2 hours ago' "$VP/agy.ok"
agyread 1.000000 1.000000
okage=$(( $(date +%s) - $(stat -c %Y "$VP/agy.ok") ))
(( okage < 60 )) && [[ -s "$VP/agy-quota.tsv" && -e "$VP/agy-quota.tsv.account" ]] &&
  pass "SPL-7803 control: the same read with a writable dir writes the quota file and touches agy.ok" || fail "good write, agy.ok age ${okage}s: $(ls "$VP")"
rm -rf "$WD13" "$AR" "$VP" "$T/agyfb.yaml" "$T/agyq.out" "$T/bin/agyq"

# 13b2c. SPL-7241: the S2 verdict's 6 h window is the fallback when no reset is
# known. On 2026-12-03 agy's banner and its quota probe both said ~22:44Z, and
# the S2 window held every agy row until 04:3xZ; each new a- lane's verdict
# restarted the 6 h (22:06Z "until 04:01Z (a-430 S2)", 22:3xZ "until 04:34Z
# (a-438 S2)"). An exact reset bounds the hold; the verdict's first sighting is
# the box's, not the lane's.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-701" "$WD13/ctx.3/a-701"
until_in() { local u; u="$(sed -nE 's/^agy is out of quota until ([0-9TZ:-]+) .*/\1/p' <<<"$1")"; [[ -n "$u" ]] || return 1; u="$(date -u -d "$u" +%s)" || return 1; (( u - $(date +%s) >= $2 - 120 && u - $(date +%s) <= $2 + 120 )); }
banner() { printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in %s.\n' "$2" >"$WD13/ctx.3/$1/pane"; }
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-701/out.s2"
banner a-701 13m
out="$(agyout)"
until_in "$out" 780 && grep -q "(a-701 banner, Resets in 13m" <<<"$out" &&
  pass "SPL-7241 RED CONTROL: S2 + a banner 'Resets in 13m': until now+13m, not now+6h (FAILs before: the S2 window wins)" || fail "S2 + banner: $out"
touch -d '1 hour ago' "$WD13/ctx.3/a-701/pane" "$WD13/ctx.1/a-701/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-7241: S2 + a banner, both first seen 1 h ago, the reset past: agy in (it came back at the reset)" || fail "S2 + past banner: $out"
# R7 W1 (c-720@sat C1b/C1): a verdict first seen AFTER the banner's reset is a
# new limit; the stale banner must not make agy "in".
touch "$WD13/ctx.1/a-701/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-701 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL (R7 W1 C1b): a fresh S2 + a banner whose reset passed before it: the S2 window holds (FAILs before: agy in)" || fail "fresh S2 + stale banner: $out"
rm -rf "$WD13/ctx.1/a-701"; mkdir -p "$WD13/ctx.1/a-702"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-702/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-702 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL (R7 W1 C1): a fresh S2 on a-702 + a stale banner on a-701: the S2 window holds (FAILs before: agy in)" || fail "fresh S2 a-702 + stale banner a-701: $out"
rm -rf "$WD13/ctx.3" "$WD13/ctx.1/a-702"; mkdir -p "$WD13/ctx.1/a-701"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-701/out.s2"
rm -f "$VP/agy-limit-seen.tsv"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: false\n        cache_s: 300\n' >"$T/agyfb-off.yaml"
quota 0.000000 "$(date -u -d '+20 minutes' +%FT%TZ)"
out="$(agyq "$T/agyfb-off.yaml")"
until_in "$out" 1200 && grep -q "(quota probe gemini-weekly 0.000000" <<<"$out" &&
  pass "SPL-7241: S2 + a quota probe naming a reset in 20 min: until that reset" || fail "S2 + probe: $out"
rm -f "$VP/agy-quota.tsv" "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-701 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 control: the S2 verdict alone holds 6 h, as before (SPL-3846 / SPL-4965)" || fail "S2 alone: $out"
sed -i "s/^\(agy S2\t\).*/\1$(( $(date +%s) - 1800 ))/" "$VP/agy-limit-seen.tsv"
rm -rf "$WD13/ctx.1/a-701"; mkdir -p "$WD13/ctx.1/a-702"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-702/out.s2"
out="$(agyout)"
until_in "$out" 19800 && grep -q "(a-702 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL: the verdict moves from a-701 (t0 = 30 min ago) to a-702: until t0+6h, not t0+6h30m (FAILs before: a new key per lane)" || fail "S2 moved: $out"
rm -rf "$WD13/ctx.1"; mkdir -p "$WD13/ctx.3/a-701"; rm -f "$VP/agy-limit-seen.tsv"
banner a-701 10m; touch -d '1 hour ago' "$WD13/ctx.3/a-701/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-7241 control: a banner past its reset and no S2: agy in" || fail "past banner alone: $out"
rm -rf "$WD13" "$VP" "$T/agyfb-off.yaml"

# 13b3. SPL-3998: a limit on the OTHER box holds too. On 2026-10-28 00:40Z the
# main box's watchdog sent its S2 kind=limit blockers for a-958 and a-960;
# sat's agy_out printed nothing and sat launched a-963 there 5 min later. The
# record here is that blocker, relayed into the orchestrator's inbox and
# archived by its ack; the lane is live when the lane map's load lists it in
# that box's busy_ids (its BOX-0 row, src box).
WDM="$T/pc/spool/c-001/archive"; mkdir -p "$WDM" "$T/pc/spool/dispatch/vendor-probe"
wdmsg() {  # ID BOX RESET-EPOCH TS-EPOCH
  jq -n --arg b "WATCHDOG (093 S2 kind=limit): $1 is on its usage limit until $(date -u -d "@$3" +%FT%TZ): pane: Individual quota reached, Resets in 155h41m53s.. Harness agy, OS user <HARNESS_USER>, box $2, pane %1389. No restart: a restart hits the same limit." \
    --arg ts "$(date -u -d "@$4" +%FT%TZ)" '{v: 1, msg_id: "330da055-6a5e-48a2-b6da-6b6414f73e1a", from: "c-001@\($b | capture("box (?<x>[a-z-]+),").x)", to: "c-001", kind: "blocker", task_id: "wd-x", ts: $ts, body: $b, files: []}' \
    >"$WDM/$(date -u -d "@$4" +%Y%m%dT%H%M%SZ)--c-001@$2--watchdog-093-s2-kind-limit-$1-330da055.json"
}
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${LOAD_JSON:-}"\n' >"$T/bin/load"; chmod +x "$T/bin/load"
load() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":%s,"src":"%s"}]}' "$1" "${2:-box}"; }
agyr() { on pc 'spl_asks_init; spl_spawn_place_agy_all_out' SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$1" 2>&1; }
NOW=$(date +%s)
wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
out="$(agyr "$(load '["a-958","c-394"]')")"
[[ -z "$out" ]] && pass "SPL-5078: the other box's limit blocker alone is not out everywhere: this box is in" || fail "remote only: $out"
WDB="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDB"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDB/pane"
out="$(agyr "$(load '["a-958"]')")"
grep -q "^agy is out of quota until .*(a-860 banner.*; agy on sat is at its quota limit until $(date -u -d "@$(( NOW + 155 * 3600 ))" +%FT%TZ) (a-958@sat S2 kind=limit" <<<"$out" &&
  pass "SPL-3998/SPL-5078: both boxes out: out everywhere, each box's why named" || fail "both out: $out"
out="$(agyr "$(load '["c-394"]')")"
grep -q "agy on sat is at its quota limit until .*blocker 330da055, sent [0-9]*m ago by a closed lane)" <<<"$out" &&
  pass "SPL-7232: this box out, the other box's only blocker from a lane closed but sent 1 min ago: out everywhere (FAILs before: nothing)" || fail "fresh dead lane: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 7 * 3600 ))
out="$(agyr "$(load '["c-394"]')")"
[[ -z "$out" ]] && pass "SPL-5078: this box out, the other box's only blocker from a dead lane, 7 h old: that box is in, not out everywhere" || fail "dead lane: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
out="$(agyr "$(load '["c-394"]' rows)")"
grep -q "agy on sat is at its quota limit until" <<<"$out" && pass "SPL-5078 control: rows only = liveness unknown: the blocker counts, out everywhere" || fail "rows only: $out"
out="$(agyr "")"
grep -q "agy on sat is at its quota limit until" <<<"$out" && pass "SPL-5078 control: no lane map = liveness unknown: the blocker counts, out everywhere" || fail "no load: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW - 60 )) $(( NOW - 600 ))
out="$(agyr "$(load '["a-958"]')")"
[[ -z "$out" ]] && pass "SPL-5078 control: this box out, the other box's blocker past its reset: the other box is in" || fail "remote past: $out"
# SPL-10400: a file is judged by itself. A cut-off file that sorts before the
# good ones used to end the one jq that read them all: no record, sat read in.
# As on a live box, no file ends in a newline.
recs() { rm -f "$T/jq.n"; on pc 'jq() { echo x >>"$JQ_N"; command jq "$@"; }; grep() { rm -f "${VANISH:-}"; command grep "$@"; }; spl_asks_init; : >"$JQ_N"; spl_spawn_place_agy_recs 0 "$NOW13"' NOW13="$NOW" JQ_N="$T/jq.n" "$@" 2>"$T/recs.err"; }
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 7200 )) $(( NOW - 60 )); wdmsg a-960 sat $(( NOW + 7200 )) $(( NOW - 50 ))
for f in "$WDM"/*; do printf '%s' "$(jq -c '.body += "\nline two: box x,"' "$f")" >"$f.c" && mv "$f.c" "$f"; done
good="$(recs)"; for G1 in "$WDM"/*; do break; done; G1=${G1##*/}; K=--c-001@sat--watchdog-093-s2-kind-limit-a-9
[[ "$(cut -f1,2 <<<"$good")" == $'a-958\tsat\na-960\tsat' && ! -s "$T/recs.err" ]] &&
  pass "SPL-10400 control: two good files, a newline in each body: two records, no WARN" || fail "good files: $good | $(cat "$T/recs.err")"
head -c 90 "$WDM/$G1" >"$WDM/00000000T000000Z${K}01-cut.json"
out="$(recs)"
[[ "$out" == "$good" && "$(grep -c '^WARN ' "$T/recs.err")" == 1 ]] && grep -q "a-901-cut.json" "$T/recs.err" &&
  pass "SPL-10400 RED CONTROL: a cut-off file that sorts first costs only its own record, one WARN names it (FAILs before: no record)" || fail "cut file first: $out | $(cat "$T/recs.err")"
[[ "$(wc -l <"$T/jq.n")" == 1 ]] && pass "SPL-10400: three files, one jq start" || fail "jq starts: $(wc -l <"$T/jq.n")"
: >"$WDM/00000000T000000Z${K}02-zero.json"; printf ' \n' >"$WDM/00000000T000000Z${K}03-blank.json"
printf '7' >"$WDM/00000000T000000Z${K}05-number.json"
{ sed 's/a-958/a-906/' "$WDM/$G1"; echo; sed 's/a-958/a-907/' "$WDM/$G1"; } >"$WDM/00000000T000000Z${K}06-two.json"
# the vanishing file: there at the glob, gone when grep reads it
cp "$WDM/$G1" "$WDM/00000000T000000Z${K}08-van.json"; out="$(recs VANISH="$WDM/00000000T000000Z${K}08-van.json")"
[[ "$(cut -f1 <<<"$out" | xargs)" == "a-906 a-907 a-958 a-960" && "$(grep -c '^WARN ' "$T/recs.err")" == 3 ]] &&
  grep -q "a-902-zero.json" "$T/recs.err" && grep -q "a-903-blank.json" "$T/recs.err" &&
  pass "SPL-10400: zero bytes and blank: a WARN each; a number, a gone file: nothing; two values: both records" || fail "odd files: $out | $(cat "$T/recs.err")"
rm -f "$WDM"/*-330da055.json "$WDM"/*-90[3-8]-*
out="$(recs; echo "rc $?")"
[[ "$out" == "rc 0" && "$(grep -c '^WARN ' "$T/recs.err")" == 2 ]] && pass "SPL-10400: every file broken: no record, a WARN each, rc 0" || fail "all broken: $out | $(cat "$T/recs.err")"
rm -rf "$WDM" "$T/pc/spool/dispatch/vendor-probe" "$T/pc/spool/dispatch/wd/ctx.3"

# 13b4. SPL-4020: the agy row's TARGET box. On 2026-10-28 08:10Z sat's placer
# launched ask 0224b02b as a-097 onto the main box, whose agy seats had all
# shown "Individual quota reached" (reset 11-03) and been closed: the
# SPL-3998 hold reads live lanes only, so nothing held, and the box pick took
# the main box. Here the pick names sat, sat's blocker is for a live a-958: a
# closed lane's blocker no longer counts (SPL-5078, 13b3).
B1=bbbb0041-0000-4000-8000-000000000041; B2=bbbb0042-0000-4000-8000-000000000042
mkdir -p "$WDM"; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
RESET13=$(date -u -d "@$(( NOW + 155 * 3600 ))" +%FT%TZ)
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-target.md\n%s\n' "$ES" >"$T/briefs/agy-target.md"
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
DESK_FULL="BOX box-desk  load5 28.8  cpus 16  180%  full  band 50..85 (box)"
agyp() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["a-958","c-394"]')" "$@" 2>&1; }
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL")"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 (a-958@sat S2 kind=limit, its watchdog's blocker 330da055), and box box-desk at 180% is past its overflow mark" <<<"$out" &&
  [[ "$(grep "^$B1"$'\t' "$T/pc/spool/asks/.place.wait" | cut -f3)" == "agy on sat is at its quota limit until $RESET13 "* ]] &&
  pass "13b4. SPL-4020: the pick names sat, sat's agy on its limit (lane live), this box full: HOLD, queued, the reset in .place.wait" ||
  fail "13b4. target out, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
out="$(agyp "PICK=sat reason=below its low mark" LAUNCH_ID=a-541)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-541@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  grep -q "INFO ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 .*: it launches on box-desk" <<<"$out" &&
  ! grep -q "^$B1"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "13b4. SPL-4020: the pick names sat, sat's agy on its limit, this box has room: launched on this box (SPAWN_BOX=box-desk), not on sat" ||
  fail "13b4. target out, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
put "$B2" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy pinned to sat"
on pc do_spl_spawn_enqueue ASK_ID="$B2" SPAWN_CLASS=bug SPAWN_PLACE=agy:hand-sat-agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=box-desk reason=below its low mark")"
[[ "$(jq -r .state <<<"$(hubrow "$B2")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B2:0:8}: agy on sat is at its quota limit until $RESET13 .*, and the row is pinned there" <<<"$out" &&
  pass "13b4. SPL-4020: a row pinned to sat while sat's agy is on its limit: HOLD, not launched there" ||
  fail "13b4. pinned out: $out | $(hubrow "$B2") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B2" --by c-001@box-desk --reason "placed: a-599@sat" >/dev/null
B1=bbbb0043-0000-4000-8000-000000000043
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target 2"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-542)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-542@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  pass "13b4. control: the pick names this box (agy in): launched there, the box judged is its SPAWN_BOX" ||
  fail "13b4. control target in: $out | $(cat "$T/launch.log")"
# SPL-5208 (R7 W3 on SPL-5078): sat's blocker is from a CLOSED lane (a-958 not
# in sat's busy_ids). It holds no box (W1), but the login it measured may still
# be on its limit, so a row the pick sends to sat still goes to a box with no
# blocker when one is in and has room (SPL-4020, the a-097 case).
agyc() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["c-394"]')" "$@" 2>&1; }
# SPL-7232: on 2026-12-03 the main box's agy was out until 12-09, but every
# agy lane started there stopped at once on the limit and closed, so each
# blocker came from a closed lane, the box read steer, and sat's placer kept
# starting agy there (a-501, a-504, a-508, a-466, then a-598 .. a-695). A
# closed lane's blocker sent within LANE_MIX_LIMIT_FRESH counts as live: the
# pick names sat, this box full -> HOLD; pinned to sat -> HOLD; this box in
# with room -> launched here. RED before the fix: the first two launch on sat.
B1=bbbb0048-0000-4000-8000-000000000048
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target fresh closed full"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL" LAUNCH_ID=a-547)"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 (a-958@sat S2 kind=limit, its watchdog's blocker 330da055, sent [0-9]*m ago by a closed lane), and box box-desk at 180% is past its overflow mark" <<<"$out" &&
  pass "13b4. SPL-7232: the pick names sat, sat's blocker from a lane closed 1 min ago, this box full: HOLD, not launched on sat" ||
  fail "13b4. fresh closed blocker, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B1" --by c-001@box-desk --reason "next case" >/dev/null
B1=bbbb0049-0000-4000-8000-000000000049
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy pinned to sat fresh closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:hand-sat-agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-548)"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 .*sent [0-9]*m ago by a closed lane), and the row is pinned there" <<<"$out" &&
  pass "13b4. SPL-7232: a row pinned to sat, sat's blocker from a lane closed 1 min ago: HOLD, not launched there" ||
  fail "13b4. fresh closed blocker, pinned: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B1" --by c-001@box-desk --reason "next case" >/dev/null
B1=bbbb004a-0000-4000-8000-00000000004a
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target fresh closed free"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" LAUNCH_ID=a-549)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-549@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  pass "13b4. SPL-7232 control: sat's fresh closed blocker, this box in with room: launched on this box" ||
  fail "13b4. fresh closed blocker, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
# SPL-5208's own cases: the closed lane's blocker is 7 h old (past
# LANE_MIX_LIMIT_FRESH), so it only steers.
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 7 * 3600 ))
B1=bbbb0045-0000-4000-8000-000000000045
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" LAUNCH_ID=a-544)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-544@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  grep -q "INFO ask ${B1:0:8}: agy on sat .*a closed lane's blocker.*: it launches on box-desk" <<<"$out" &&
  pass "13b4. SPL-5208: the pick names sat, sat's blocker from a closed lane, this box in with room: launched on this box, not on sat" ||
  fail "13b4. closed blocker, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
B1=bbbb0046-0000-4000-8000-000000000046
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target closed full"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL" LAUNCH_ID=a-545)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-545@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=sat" "$T/launch.log" &&
  ! grep -q "INFO hold: ask ${B1:0:8}" <<<"$out" &&
  pass "13b4. SPL-5208 (W1 kept): sat's blocker from a closed lane, this box full: not held, launched on sat" ||
  fail "13b4. closed blocker, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
WDH="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDH"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDH/pane"
B1=bbbb0047-0000-4000-8000-000000000047
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy every box out closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-546)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-546@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=sat" "$T/launch.log" &&
  ! grep -q "INFO hold: ask ${B1:0:8}" <<<"$out" &&
  pass "13b4. SPL-5208 (W1 kept): this box out, sat only on a closed lane's blocker: not held, launched on sat" ||
  fail "13b4. every box out, closed only: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
rm -rf "$T/pc/spool/dispatch/wd/ctx.3" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"
rm -f "$WDM"/*
B1=bbbb0044-0000-4000-8000-000000000044
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target 3"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=sat reason=below its low mark" LAUNCH_ID=a-543)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-543@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target" "$T/launch.log" &&
  pass "13b4. control: no blocker on any box: launched as before, no SPAWN_BOX (spawn-window picks)" ||
  fail "13b4. control no blocker: $out | $(cat "$T/launch.log")"
rm -rf "$WDM"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
