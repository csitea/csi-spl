#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 987-1123 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 12. SPL-2088: a hand-pinned slug, the pinned box's load, the gap slot 
#          The preamble (fake hub, placer sandbox) and the helper
#          definitions of the sections before it are copied from
#          spl-spawn-queue.tst.sh; the cases themselves are unchanged.
#          SPL-9234, added after the split: SPAWN_BOX the slug does not pin
#          (another box, the head of a dashed pinned id, no pin, no
#          SPAWN_PLACE) is refused at enqueue: one FATAL line naming both
#          boxes and hand-<box>-<slug>, nothing queued, the brief unchanged
#          (RED on origin/master fa841e1e1e: SPAWN_BOX was never read, each
#          queued OK); CONTROLS: SPAWN_BOX equal to the dashed pin and
#          SPAWN_BOX=local on this box's pin queue; unset is case P4.
#          SPL-10169 (spec 157 4.25): a brief with "Box-only: <box>" is refused
#          at enqueue without the hand pin to that box, and with it starts no
#          launch in a whole tick while that box has no BOX line (both RED on
#          origin/master 5f75277999); its BOX line back, it starts there once.
#          SPL-10170 (spec 157 4.25): that row waits because its box is off: one
#          note to the owner in the row's own discussion, still one after five
#          more ticks and a lease move (RED on origin/master b060a0fde8: 0
#          notes); none inside the grace, for a cordoned box, a box without the
#          lease, an After: hold, a taken or withdrawn row, no discussion.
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
if a[0] == "lane" and os.path.exists(os.environ.get("LANE_ROWS", "")): print(open(os.environ["LANE_ROWS"]).read()); sys.exit(0)  # SPL-10170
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
    "SPOOL_AGENT_HOME=$T/agent-home" "SPAWN_ISSUE=SPL-1" \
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
LANES="$(jq -c '. + [{agent_id: "c-311", agent_box: "box-desk", state: "live"}]' <<<"$LANES")"
mkdir -p "$T/pc/spool/c-398/lifetime"; printf '# a brief\nClass: refactor\n' >"$T/pc/spool/c-398/lifetime/brief.md"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/big-asks.json" >"$T/bin/bighub"; chmod +x "$T/bin/bighub"
mkdir -p "$T/sharetmp"
# 12. SPL-2088: a hand-pinned slug, the pinned box's load, the gap slot -----------
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
P1=d1d1d1d1-0000-4000-8000-000000000001; P2=d2d2d2d2-0000-4000-8000-000000000002; P3=d3d3d3d3-0000-4000-8000-000000000003
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
put "$P1" c-002@box-desk dispatch-88982c94-p "SPAWN REQUEST hand-pinned to sat"
on pc do_spl_spawn_enqueue ASK_ID="$P1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-sat-qto-gap >/dev/null 2>&1
SAT_FULL="BOX sat  load5 28.8  cpus 16  180%  full  band 50..85 (box)"
SAT_HIGH="BOX sat  load5 17.99  cpus 16  112%  full  band 50..85 (box)"
SAT_BUSY="BOX sat  load5 12.0  cpus 16  75%  under  band 50..85 (box)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$P1")")" == queued && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "pinned to sat: box sat at 180% is past its overflow mark (170%" <<<"$out" &&
  pass "hand-sat- slug, sat past its overflow mark: HOLD, nothing launched, no gap slot burned" || fail "pin hold: $out | $(hubrow "$P1")"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_HIGH" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$P1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "pinned to sat: box sat at 112% is at or over its high mark (85%)" <<<"$out" &&
  pass "hand-sat- slug, sat at 112 %, over its high mark 85 % but under its overflow mark: HOLD, nothing launched (SPL-9736)" || fail "pin high hold: $out | $(hubrow "$P1")"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-501 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P1")")" == "placed: c-501@box-desk" && -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat$" "$T/launch.log" &&
  pass "hand-sat-qto-gap: the brief of qto-gap is found and launched with SPAWN_BOX=sat (control: sat under its high mark)" ||
  fail "pin launch: $out | $(hubrow "$P1") | $(cat "$T/launch.log")"
grep -qx "qto-gap SPAWN_LANE_TOPIC=7c0de153-0000-4000-8000-000000003170" "$T/launch.log.env" &&
  pass "C6c twin: an ask topic dispatch-88982c94-p (an alias) is no topic: SPAWN_LANE_TOPIC is the discussion the enqueue put on the row (SPL-9316)" || fail "C6c twin: $(cat "$T/launch.log.env" 2>&1)"
put "$P2" c-002@box-desk dispatch-88982c94 "SPAWN REQUEST sathand"
on pc do_spl_spawn_enqueue ASK_ID="$P2" SPAWN_CLASS=bug SPAWN_PLACE=claude:sathand-qto-gap >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-502 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P2")")" == "placed: c-502@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat$" "$T/launch.log" &&
  pass "sathand-qto-gap: same brief, SPAWN_BOX=sat" || fail "sathand: $out | $(cat "$T/launch.log")"
grep -qx "qto-gap SPAWN_LANE_TOPIC=88982c94" "$T/launch.log.env" &&
  pass "spec 153 3.12: an ask topic dispatch-88982c94 launches with its 8 hex for the hub to resolve" || fail "3.12 ask topic: $(cat "$T/launch.log.env" 2>&1)"
put "$P3" c-002@box-desk dispatch-88982c94-r "SPAWN REQUEST needs judgement"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$P3" SPAWN_CLASS=bug >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$P3")")" == acked && ! -e "$T/pc/spool/asks/.place.last" ]] && grep -q "place ask ${P3:0:8} now" "$T/send.log" &&
  pass "a hand-off to the holder burns no SPAWN_PLACE_GAP_MIN slot (control: the launch above touched .place.last)" ||
  fail "hand-off slot: $out | $(ls -la "$T/pc/spool/asks/")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$P3" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null
P4=d4d4d4d4-0000-4000-8000-000000007944; P5=d5d5d5d5-0000-4000-8000-000000007944
put "$P4" c-002@box-desk dispatch-7944-a "SPAWN REQUEST pinned to a dashed box id"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$P4" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-lab-deb-box-qto-gap 2>&1)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out+="$(on pc do_spl_spawn_place LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P4")")" == "placed: c-503@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=lab-deb-box$" "$T/launch.log" &&
  pass "SPL-7944: hand-lab-deb-box-qto-gap: the brief of qto-gap, launched with SPAWN_BOX=lab-deb-box (the whole box id)" ||
  fail "dashed pin: $out | $(hubrow "$P4") | $(cat "$T/launch.log")"
put "$P5" c-002@box-desk dispatch-7944-b "SPAWN REQUEST pinned to no known box"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$P5" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-nobox-qto-gap PICK_BOXES="BOX sat  load5 1.0" 2>&1)"; rc=$?  # a BOX line: with none the pin passes unchecked (R7 W1)
[[ $rc != 0 && "$(jq -r .state <<<"$(hubrow "$P5")")" != queued ]] &&
  grep -q "FATAL SPAWN_PLACE=claude:hand-nobox-qto-gap refused: its hand pin hand-nobox-qto-gap names no known box (known: lab-deb-box " <<<"$out" &&
  pass "SPL-7944: a pin to no known box (hand-nobox-) is refused at enqueue, one line naming the known boxes, nothing queued" ||
  fail "unknown pin: rc=$rc $out | $(hubrow "$P5")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$P5" --by c-001@box-desk --reason "refused: no known box" >/dev/null 2>&1
# SPL-9234: SPAWN_BOX must be the box the slug pins (spl_spawn_place_pin_r)
B9234="$(sha256sum <"$T/briefs/qto-gap.md")"; n9234=0
for c in "sat|claude:hand-lab-deb-box-qto-gap|pins lab-deb-box;|claude:hand-sat-qto-gap" \
         "lab|claude:hand-lab-deb-box-qto-gap|pins lab-deb-box;|claude:hand-lab-qto-gap" \
         "sat|claude:qto-gap|pins none;|claude:hand-sat-qto-gap" \
         "local|claude:hand-sat-qto-gap|pins sat;|claude:hand-box-desk-qto-gap" \
         "sat||no SPAWN_PLACE slug pins it|<vendor>:hand-sat-<slug>"; do
  IFS='|' read -r want place why fix <<<"$c"; n9234=$((n9234 + 1))
  Q="e${n9234}e${n9234}e${n9234}e${n9234}-0000-4000-8000-000000009234"
  put "$Q" c-002@box-desk "dispatch-9234-$n9234" "SPAWN REQUEST with SPAWN_BOX=$want"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$Q" SPAWN_CLASS=bug SPAWN_BOX="$want" ${place:+SPAWN_PLACE="$place"} 2>&1)"; rc=$?
  [[ $rc != 0 && "$(jq -r .state <<<"$(hubrow "$Q")")" == open && "$(grep -c FATAL <<<"$out")" == 1 && "$(sha256sum <"$T/briefs/qto-gap.md")" == "$B9234" ]] &&
    grep -F "FATAL ask ${Q:0:8} not queued: SPAWN_BOX=" <<<"$out" | grep -F "$why" | grep -F "$fix" >/dev/null &&
    pass "SPL-9234: SPAWN_BOX=$want with SPAWN_PLACE=${place:-unset} is refused at enqueue: one FATAL line ($why, $fix), nothing queued, the brief unchanged" ||
    fail "SPL-9234 refusal $want ${place:-unset}: rc=$rc $out | $(hubrow "$Q")"
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$Q" --by c-001@box-desk --reason "refused: SPAWN_BOX" >/dev/null 2>&1
done
for c in "lab-deb-box|claude:hand-lab-deb-box-qto-gap" "local|claude:hand-box-desk-qto-gap"; do
  IFS='|' read -r want place <<<"$c"; n9234=$((n9234 + 1))
  Q="e${n9234}e${n9234}e${n9234}e${n9234}-0000-4000-8000-000000009234"
  put "$Q" c-002@box-desk "dispatch-9234-$n9234" "SPAWN REQUEST with SPAWN_BOX=$want"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$Q" SPAWN_CLASS=bug SPAWN_BOX="$want" SPAWN_PLACE="$place" 2>&1)"; rc=$?
  [[ $rc == 0 && "$(jq -r .state <<<"$(hubrow "$Q")")" == queued ]] && ! grep -q FATAL <<<"$out" &&
    pass "SPL-9234: CONTROL SPAWN_BOX=$want with its own pin $place is queued as before" ||
    fail "SPL-9234 match $want $place: rc=$rc $out | $(hubrow "$Q")"
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$Q" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null 2>&1
done

# SPL-10169: a brief that names its only box
BO=f1f1f1f1-0000-4000-8000-000000010169
put "$BO" c-002@box-desk dispatch-10169 "SPAWN REQUEST for one box only"
bonly() { printf 'brief text\n%s\n%s\n' "$1" "$ES" >"$T/briefs/bo.md"; out="$(on pc do_spl_spawn_enqueue ASK_ID="$BO" SPAWN_CLASS=bug SPAWN_PLACE="$2" 2>&1)"; rc=$?; }  # LINES PLACEMENT
for c in "Box-only: sat|claude:bo|pins none: queue it as SPAWN_PLACE=claude:hand-sat-bo" "Box-only: sat|claude:hand-box-b-bo|pins box-b: queue it as SPAWN_PLACE=claude:hand-sat-bo" \
         $'Box-only: sat\nBox-only: box-b|claude:hand-sat-bo|pins sat: keep one line'; do
  IFS='|' read -r -d '' line place why <<<"$c"; why="${why%$'\n'}"
  bonly "$line" "$place"
  [[ $rc != 0 && "$(jq -r .state <<<"$(hubrow "$BO")")" == open && "$(grep -c FATAL <<<"$out")" == 1 ]] && grep -qF "$why" <<<"$out" &&
    pass "SPL-10169: '${line//$'\n'/ + }' with $place is refused at enqueue ($why)" || fail "SPL-10169 refusal '$line' $place: rc=$rc $out"
done
bonly "Box-only: Sat (the key is there)" claude:hand-sat-bo
[[ $rc == 0 && "$(jq -r .state <<<"$(hubrow "$BO")")" == queued ]] && pass "SPL-10169: CONTROL with its own pin it is queued, capitals or not" || fail "SPL-10169 match: rc=$rc $out"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=BOX box-b  load5 1.0  cpus 16  6%  under  band 50..85 (box)" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$BO")")" == queued && ! -s "$T/launch.log" ]] && grep -q "pinned to sat: no reply from sat" <<<"$out" &&
  pass "SPL-10169: sat has no BOX line: a whole tick starts no launch, the row waits" || fail "SPL-10169 dark: $out | $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-509 2>&1; on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$BO")")" == placed:\ c-509@* && "$(cat "$T/launch.log")" == *"bo SPAWN_BOX=sat" && "$(wc -l <"$T/launch.log")" == 1 ]] &&
  pass "SPL-10169: sat is back: the row starts there once" || fail "SPL-10169 back: $out | $(cat "$T/launch.log")"

# SPL-10170: one note to the owner when the only box of a row is off ------------------
N1=f2f2f2f2-0000-4000-8000-000000010170; N2=f3f3f3f3-0000-4000-8000-000000010170; D2=7c0de153-0000-4000-8000-000000010170
NB="BOX box-b  load5 1.0  cpus 16  6%  under  band 50..85 (box)"
printf 'env:\n  owner: {quiet_hours: {human: HUM-7}}\n  box: {box_off_notice: {grace_min: 20}}\n' >"$T/off.yaml"
cat >"$T/bin/boxoff" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
do_log() { echo "$*"; }
for f in spl-lane-map spl-asks-open spl-asks-tick spl-spawn-queue spl-spawn-place spl-box-off-notice; do source "$PROJ_PATH/src/bash/run/$f.func.sh"; done
SPAWN_PLACE_CNF="$OFF_CNF" DRY_RUN=0 do_spl_box_off_notice
STUB
cat >"$T/bin/reply" <<'STUB'
#!/usr/bin/env bash
echo "$TENANT_ID $DESK_TASK $DESK_TO $DESK_AGENT $DESK_KIND $(tr '\n' ' ' <<<"$DESK_BODY")" >>"$NOTES.try"
[[ ! -s "$NOTES.rc" ]] || exit "$(<"$NOTES.rc")"
tail -1 "$NOTES.try" >>"$NOTES"
STUB
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho csitea\n' >"$T/bin/topicws"; chmod +x "$T/bin/boxoff" "$T/bin/reply" "$T/bin/topicws"
seen() { jq -n --arg t "$(iso "$1")" '{lanes: [{agent_id: "BOX-0", agent_box: "sat", state: "live", updated_at: $t}]}' >"$T/lanes.json"; }  # MIN_AGO
OE=("SPAWN_BOX_OFF_CMD=$T/bin/boxoff" "BOX_OFF_REPLY_CMD=$T/bin/reply" "SPL_TOPIC_WS_CMD=$T/bin/topicws" "OFF_CNF=$T/off.yaml" "NOTES=$T/notes" "LANE_ROWS=$T/lanes.json")
offtick() {  # MACHINE N [env...]: N whole ticks, sat has no BOX line
  local m="$1" n="$2"; shift 2
  while (( n-- > 0 )); do on "$m" do_spl_spawn_place "PICK_BOXES=$NB" "${OE[@]}" "$@" 2>&1; done
}
offnote() { on pc "$T/bin/boxoff" "${OE[@]}" "$@" 2>&1; }  # [env...]: the notice alone, no tick before it rewrites a hold reason
offwhy() {  # ID...: the hub's reason of each row says its only box is off
  local i
  for i in "$@"; do [[ "$(listrow "$i" | jq -r .hold_reason)" == "pinned to sat: no reply from sat: "*'"Box-only: sat"'* ]] || return 1; done
}
hubset() { jq -c --arg i "$1" --arg k "$2" --arg v "$3" 'map(if .ask_id == $i then .[$k] = $v else . end)' "$T/hub/main.json" >"$T/m.json" && mv "$T/m.json" "$T/hub/main.json"; }  # ID KEY VALUE
notes() { cat "$T/notes" 2>/dev/null | wc -l; }
offrow() {  # ID SLUG LINES
  printf '# Lane brief: read the %s page (SPL-77)\nIssue: SPL-77\nBox-only: sat\n%s\n' "$2" "$3" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug "SPAWN_PLACE=claude:hand-sat-$2" 2>&1 | grep FATAL
}
offrow "$N1" off1 "$ES"; seen 10; : >"$T/launch.log"
out="$(offtick pc 3)"
[[ "$(listrow "$N1" | jq -r .hold_reason)" == "pinned to sat: no reply from sat"* && "$(notes)" == 0 ]] &&
  pass "SPL-10170: sat silent for 10 min, inside the grace of 20: no note" || fail "SPL-10170 grace: $(notes) | $out"
seen 30; echo 1 >"$T/notes.rc"; out="$(offtick pc 1)"; rm -f "$T/notes.rc"
[[ "$(notes)" == 0 && "$(wc -l <"$T/notes.try")" == 1 ]] && grep -q "was not sent (rc 1): tried again next tick" <<<"$out" &&
  pass "SPL-10170: a send that fails stops no tick and leaves the note to do" || fail "SPL-10170 failed send: $(cat "$T/notes.try") | $out"
out="$(offtick pc 1)"
[[ "$(notes)" == 1 ]] && grep -q "^csitea 7c0de153-0000-4000-8000-000000003170 HUM-7 c-002 note @HUM-7 .*\"read the off1 page\" (SPL-77).* sat, last heard from at $(jq -r '.lanes[0].updated_at' "$T/lanes.json") .*starts by itself" "$T/notes" &&
  pass "SPL-10170: past the grace, one note in the row's own discussion and workspace: the owner, the job, the machine, since when" || fail "SPL-10170 note: $(cat "$T/notes" 2>&1) | $out"
out="$(offtick pc 5)"
[[ "$(notes)" == 1 ]] && pass "SPL-10170: five more ticks: still one" || fail "SPL-10170 repeat: $(cat "$T/notes")"
out="$(offtick sat 2 SPAWN_SHARE_DISPATCH=c-003@sat)"
[[ "$(notes)" == 1 ]] && grep -q "told before, from another box" <<<"$out" &&
  pass "SPL-10170: the lease moved to a box with no ledger: the hub's marker keeps it at one" || fail "SPL-10170 lease move: $(cat "$T/notes") | $out"
offrow "$N2" off2 "${ES/7c0de153-0000-4000-8000-000000003170/$D2}"
sed -i '/^# /d; /^Issue:/d' "$T/briefs/off2.md"; offtick pc 3 >/dev/null
[[ "$(notes)" == 2 && "$(tail -1 "$T/notes")" == "csitea $D2 "*"- The job: off2 - The machine"* ]] && pass "SPL-10170: a second row on the same box has its own note, in its own discussion; no title or key: its queue name" || fail "SPL-10170 two rows: $(cat "$T/notes")"
seen 25; offtick pc 2 >/dev/null
[[ "$(notes)" == 4 ]] && pass "SPL-10170: the box was back and went off again: a new outage, one new note per row" || fail "SPL-10170 new outage: $(cat "$T/notes")"
# guards, each on an outage not told yet while the hub's reason says "no reply from" (a cordon writes its own);
# CONTROL after each: the guard lifted, the same rows get their note, so nothing else kept it back
seen 40; printf 'until=%s at=x by=c-001 min=60\n' "$(( $(date +%s) + 3600 ))" >"$CD/sat"
out="$(offtick pc 3)"; rm -f "$CD/sat"
[[ "$(listrow "$N1" | jq -r .hold_reason)" == *CORDONED* && "$(notes)" == 4 ]] && pass "SPL-10170: GUARD a cordoned box: no note" || fail "SPL-10170 cordon: $(notes) | $out"
out="$(offtick pc 2)"
[[ "$(notes)" == 6 ]] && pass "SPL-10170: CONTROL the cordon gone, the box still off: one note per row" || fail "SPL-10170 cordon lifted: $(notes) | $out"
seen 45; offwhy "$N1" "$N2"; rc=$?; out="$(offtick pc 1 SPAWN_SHARE_DISPATCH=c-003@sat)"
[[ $rc == 0 && "$(notes)" == 6 ]] && ! grep -q "dispatch lease is not held here" <<<"$out" &&
  pass "SPL-10170: GUARD a tick on a box without the lease: no note, the notice is not even started" || fail "SPL-10170 no lease, tick: rc=$rc $(notes) | $out"
out="$(offnote SPAWN_SHARE_DISPATCH=c-003@sat)"
offwhy "$N1" "$N2" && [[ "$(notes)" == 6 ]] && grep -q "dispatch lease is not held here (c-003@sat)" <<<"$out" &&
  pass "SPL-10170: GUARD the notice itself on a box without the lease: no note" || fail "SPL-10170 no lease, notice: $(notes) | $out"
out="$(offtick pc 1)"
[[ "$(notes)" == 8 ]] && pass "SPL-10170: CONTROL the lease is here again: one note per row" || fail "SPL-10170 lease back: $(notes) | $out"
seen 50; for i in off1 off2; do sed -i '1a After: not-landed-yet' "$T/briefs/$i.md"; done
offwhy "$N1" "$N2"; rc=$?; out="$(offnote)"
[[ $rc == 0 && "$(notes)" == 8 ]] && pass "SPL-10170: GUARD a row its After: line holds: no note" || fail "SPL-10170 after: rc=$rc $(notes) | $out"
sed -i '/^After:/d' "$T/briefs/off1.md" "$T/briefs/off2.md"; out="$(offnote)"
[[ "$(notes)" == 10 ]] && pass "SPL-10170: CONTROL the After: line gone: one note per row" || fail "SPL-10170 after lifted: $(notes) | $out"
seen 55; offwhy "$N2"; rc=$?; hubset "$N2" state acked; out="$(offnote)"
[[ $rc == 0 && "$(notes)" == 11 && "$(tail -1 "$T/notes")" != "csitea $D2 "* ]] && pass "SPL-10170: GUARD a row a placer has taken: no note, the other row has its own" || fail "SPL-10170 taken: rc=$rc $(cat "$T/notes") | $out"
HUB_DIR="$T/hub" "$T/bin/hub" ask decline --fleet main --id "$N2" --by c-001@box-desk --reason withdrawn >/dev/null; out="$(offnote)"
[[ "$(hubrow "$N2" | jq -r .state)" == declined && "$(notes)" == 11 ]] && pass "SPL-10170: GUARD a withdrawn row: no note" || fail "SPL-10170 withdrawn: $(cat "$T/notes") | $out"
hubset "$N2" state queued; out="$(offnote)"
[[ "$(notes)" == 12 && "$(tail -1 "$T/notes")" == "csitea $D2 "* ]] && pass "SPL-10170: CONTROL the same row queued again: its note" || fail "SPL-10170 queued again: $(cat "$T/notes") | $out"
hubset "$N2" state declined; seen 60; offwhy "$N1"; rc=$?
cp "$T/briefs/off1.md" "$T/off1.keep"; sed -i '/^Topic:/d' "$T/briefs/off1.md"; hubset "$N1" discussion ""
out="$(offtick pc 3)"
[[ $rc == 0 && "$(notes)" == 12 && "$(grep -c "no discussion, nothing sent" <<<"$out")" == 1 ]] && pass "SPL-10170: GUARD a row with no discussion: logged once, nothing sent" || fail "SPL-10170 no discussion: rc=$rc $(notes) | $out"
mv "$T/off1.keep" "$T/briefs/off1.md"; seen 65; out="$(offnote)"
[[ "$(notes)" == 13 ]] && pass "SPL-10170: CONTROL its discussion is back, a new outage: its note" || fail "SPL-10170 discussion back: $(notes) | $out"
[[ ! -s "$T/launch.log" ]] && pass "SPL-10170: no tick of the outage started the row" || fail "SPL-10170 launch: $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-510 2>&1; on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$N1")")" == placed:\ c-510@* && "$(wc -l <"$T/launch.log")" == 1 ]] && pass "SPL-10170: sat is back: the row starts once" || fail "SPL-10170 back: $out | $(cat "$T/launch.log")"

# 12b. SPL-4009: a row pinned to a full box blocks nothing -----------------------
# The head pinned to sat past its overflow mark leaves this tick's line: the
# unpinned row behind it is placed in the same tick, the pinned one stays
# queued with its WAIT line. CONTROLS: (a) every row pinned to the full box
# -> nothing launched, each gets its hold line; (b) sat with room -> the
# pinned head is placed first, as before.
W1=d4d4d4d4-0000-4000-8000-000000000004; W2=d5d5d5d5-0000-4000-8000-000000000005
W3=d6d6d6d6-0000-4000-8000-000000000006; W4=d7d7d7d7-0000-4000-8000-000000000007
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
put "$W1" c-002@box-desk dispatch-88982c94-s "SPAWN REQUEST pinned to sat, at the head"
put "$W2" c-002@box-desk dispatch-88982c94-t "SPAWN REQUEST unpinned, behind it"
on pc do_spl_spawn_enqueue ASK_ID="$W1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-sat-qto-gap >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$W2" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$W1")")" == queued && "$(jq -r .reason <<<"$(hubrow "$W2")")" == "placed: c-503@box-desk" ]] &&
  grep -qx "claude auto $T $T/briefs/qto-gap.md qto-gap" "$T/launch.log" &&
  grep -q "ask ${W1:0:8} is pinned to sat: box sat at 180% is past its overflow mark" <<<"$out" &&
  [[ "$(pinwait "$W1")" == "pinned to sat: box sat at 180% is past its overflow mark"* ]] &&
  pass "12b. the head pinned to a full sat blocks nothing: the unpinned row behind it is placed, the pinned one stays queued with its WAIT line (SPL-4009)" ||
  fail "12b. pinned head blocks: $out | $(hubrow "$W1") | $(hubrow "$W2") | $(cat "$T/launch.log")"
put "$W3" c-002@box-desk dispatch-88982c94-u "SPAWN REQUEST pinned to sat too"
on pc do_spl_spawn_enqueue ASK_ID="$W3" SPAWN_CLASS=bug SPAWN_PLACE=claude:sathand-qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.wait"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$W1")")" == queued && "$(jq -r .state <<<"$(hubrow "$W3")")" == queued && ! -s "$T/launch.log" ]] &&
  [[ "$(pinwait "$W1")" == "pinned to sat:"* && "$(pinwait "$W3")" == "pinned to sat:"* ]] &&
  grep -q "the spawn queue is empty" <<<"$out" && [[ ! -e "$T/pc/spool/asks/.place.last" ]] &&
  pass "12b. control (a): every queued row pinned to the full sat: nothing launched, each gets its hold line" ||
  fail "12b. control (a): $out | $(cat "$T/launch.log") | $(cat "$T/pc/spool/asks/.place.wait" 2>&1)"
put "$W4" c-002@box-desk dispatch-88982c94-v "SPAWN REQUEST unpinned, behind two pinned"
on pc do_spl_spawn_enqueue ASK_ID="$W4" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-504 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$W1")")" == "placed: c-504@box-desk" && "$(jq -r .state <<<"$(hubrow "$W4")")" == queued ]] &&
  grep -qx "claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat" "$T/launch.log" && [[ -z "$(pinwait "$W1")" ]] &&
  pass "12b. control (b): sat with room: the pinned head is placed first, as before, its WAIT line gone" ||
  fail "12b. control (b): $out | $(hubrow "$W1") | $(cat "$T/launch.log")"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

# 12c. SPL-4265: a launcher HOLD (spawn-window exit 10) of the head burns no
# gap slot and blocks nothing: the next row the placer can launch is placed
# in the same tick, the held head keeps position 1. Before, .place.last was
# touched before the launch, the HOLD left it armed with no .place.agent, and
# the gap held the whole queue SPAWN_PLACE_GAP_MIN behind the same head (15
# HOLD lines and 40 rows unplaced on sat, 2026-10-29). CONTROLS: a hold with
# nothing launchable behind it leaves .place.last as it was (absent, or its
# old time); a real launch still arms the gap.
G1=9a9a9a9a-0000-4000-8000-000000000001; G2=9b9b9b9b-0000-4000-8000-000000000002
printf 'brief text\n%s\n' "$ES" >"$T/briefs/grok-head.md"
put "$G1" c-002@box-desk dispatch-88982c94-w "SPAWN REQUEST a held grok head"
put "$G2" c-002@box-desk dispatch-88982c94-x "SPAWN REQUEST a claude row behind it"
on pc do_spl_spawn_enqueue ASK_ID="$G1" SPAWN_CLASS=bug SPAWN_PLACE=claude:grok-head >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$G2" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.agent"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head LAUNCH_ID=c-505 2>&1)"
g1="$(listrow "$G1")"
[[ "$(jq -r .state <<<"$g1")" == queued && "$(jq -r .position <<<"$g1")" == 1 && "$(jq -r .reason <<<"$(hubrow "$G2")")" == "placed: c-505@box-desk" ]] &&
  grep -q "ask ${G1:0:8}: the launcher says HOLD (waiting: grok weekly >= 90% on box-a): back in line at position 1" <<<"$out" &&
  [[ "$(sed -n 2p "$T/launch.log")" == "claude auto $T $T/briefs/qto-gap.md qto-gap" && "$(cat "$T/pc/spool/asks/.place.agent" 2>/dev/null)" == c-505@box-desk ]] &&
  pass "12c. a launcher HOLD of the head blocks nothing: the row behind it is placed in the same tick, the held head keeps position 1 (SPL-4265)" ||
  fail "12c. held head blocks the queue: $out | $g1 | $(hubrow "$G2") | $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
grep -q "hold: the last placement started under 3 min ago (the floor)" <<<"$out" && [[ "$(jq -r .state <<<"$(hubrow "$G1")")" == queued ]] &&
  pass "12c. control: the real launch of the row behind armed the gap" || fail "12c. gap after the launch: $out"
for i in $(qids); do [[ "$i" == "$G1" ]] || HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
[[ ! -e "$T/pc/spool/asks/.place.last" && "$(jq -r .state <<<"$(hubrow "$G1")")" == queued && "$(grep -c . "$T/launch.log")" == 1 ]] &&
  pass "12c. a HOLD with nothing launchable behind it burns no gap slot: .place.last stays absent" ||
  fail "12c. the hold burned the gap: $out | $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
! grep -q "hold: the last placement" <<<"$out" && grep -q "ask ${G1:0:8}: the launcher says HOLD" <<<"$out" &&
  pass "12c. the next tick tries the held head again, no gap hold (before: 'no heartbeat' for SPAWN_PLACE_GAP_MIN)" ||
  fail "12c. next tick: $out"
old_t=$(( $(date +%s) - 20 * 60 )); touch -d "@$old_t" "$T/pc/spool/asks/.place.last"
on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head >/dev/null 2>&1
[[ "$(stat -c %Y "$T/pc/spool/asks/.place.last")" == "$old_t" ]] &&
  pass "12c. a HOLD keeps an older .place.last at its time (the last real launch)" ||
  fail "12c. .place.last moved: $(stat -c %Y "$T/pc/spool/asks/.place.last") != $old_t"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
