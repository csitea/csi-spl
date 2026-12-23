#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 1330-1472 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 13. SPL-2263 (owner HUM-10, t1 b61851fb): a mistral placement whose br
#          The preamble (fake hub, placer sandbox) and the helper
#          definitions of the sections before it are copied from
#          spl-spawn-queue.tst.sh; the cases themselves are unchanged.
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
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[]}"\n' >"$T/bin/archived-live"; chmod +x "$T/bin/archived-live"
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
A1=a1a1a1a1-0000-4000-8000-000000000001
A2=a2a2a2a2-0000-4000-8000-000000000002
A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004
OWNER_TOPIC=c9beaa77-1111-4222-8333-444455556666

[[ -s "$T/hub/main.json" ]] || echo "[]" >"$T/hub/main.json"
# helper definitions copied from the sections before this part
printf '%s\n' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' >"$T/briefs/no-topic.md"
printf '%s\n' "$ES" >"$T/briefs/with-topic.md"
N1=b1b1b1b1-0000-4000-8000-000000005325; N2=b2b2b2b2-0000-4000-8000-000000005325
N3=b3b3b3b3-0000-4000-8000-000000005325; N4=b4b4b4b4-0000-4000-8000-000000005325
P8=$T/proc8125
mkp() {  # PID PPID COMM [CGROUP]
  mkdir -p "$P8/$1"; printf '%s\n' "$3" >"$P8/$1/comm"; printf 'Name:\t%s\nPPid:\t%s\n' "$3" "$2" >"$P8/$1/status"
  [[ -z "${4:-}" ]] || printf '%s\n' "$4" >"$P8/$1/cgroup"
}
mkdir -p "$T/tmux8125"
printf '#!/usr/bin/env bash\nprintf "4100\\tc-003@box-desk\\n"\n' >"$T/tmux8125/tmux"; chmod +x "$T/tmux8125/tmux"
S1=c1c1c1c1-0000-4000-8000-000000008125; S2=c2c2c2c2-0000-4000-8000-000000008125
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
AT7096=$(( $(date +%s) - 12000 ))
BYPASS_MSG=8cb6cc7d-7628-4ac3-be00-86e427bb3487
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
F1=f1f1f1f1-0000-4000-8000-000000000001; R1=f2f2f2f2-0000-4000-8000-000000000002; B1=f3f3f3f3-0000-4000-8000-000000000003
LANES="$(jq -c '. + [{agent_id: "c-311", agent_box: "box-desk", state: "live"}]' <<<"$LANES")"
C1=f4f4f4f4-0000-4000-8000-000000000004; X1=f5f5f5f5-0000-4000-8000-000000000005
mkdir -p "$T/pc/spool/c-398/lifetime"; printf '# a brief\nClass: refactor\n' >"$T/pc/spool/c-398/lifetime/brief.md"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/big-asks.json" >"$T/bin/bighub"; chmod +x "$T/bin/bighub"
mkdir -p "$T/sharetmp"
H1=e1e1e1e1-0000-4000-8000-000000000001; L1=e2e2e2e2-0000-4000-8000-000000000002
L2=e3e3e3e3-0000-4000-8000-000000000003; K1=e4e4e4e4-0000-4000-8000-000000000004; L3=e5e5e5e5-0000-4000-8000-000000000005
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
P1=d1d1d1d1-0000-4000-8000-000000000001; P2=d2d2d2d2-0000-4000-8000-000000000002; P3=d3d3d3d3-0000-4000-8000-000000000003
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
SAT_FULL="BOX sat  load5 28.8  cpus 16  180%  full  band 50..85 (box)"
SAT_BUSY="BOX sat  load5 17.99  cpus 16  112%  full  band 50..85 (box)"
P4=d4d4d4d4-0000-4000-8000-000000007944; P5=d5d5d5d5-0000-4000-8000-000000007944
W1=d4d4d4d4-0000-4000-8000-000000000004; W2=d5d5d5d5-0000-4000-8000-000000000005
W3=d6d6d6d6-0000-4000-8000-000000000006; W4=d7d7d7d7-0000-4000-8000-000000000007
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
G1=9a9a9a9a-0000-4000-8000-000000000001; G2=9b9b9b9b-0000-4000-8000-000000000002
printf 'brief text\n%s\n' "$ES" >"$T/briefs/grok-head.md"
D1=9c9c9c9c-0000-4000-8000-000000000001; D2=9d9d9d9d-0000-4000-8000-000000000002
D3=9e9e9e9e-0000-4000-8000-000000000003; D4=9f9f9f9f-0000-4000-8000-000000000004
D5=90909090-0000-4000-8000-000000000005; D6=91919191-0000-4000-8000-000000000006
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
E0=e0e0e0e0-0000-4000-8000-00000000000; E1=e8e8e8e8-0000-4000-8000-00000000000; E7=e7e7e7e7-0000-4000-8000-00000000000
DF="$T/pc/spool/asks/.place.dark"
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
N1=5f5f5f5f-0000-4000-8000-000000000001; N2=5e5e5e5e-0000-4000-8000-000000000002; N3=5d5d5d5d-0000-4000-8000-000000000003
O1=5c5c5c5c-0000-4000-8000-000000000001; O2=5b5b5b5b-0000-4000-8000-000000000002; O3=5a5a5a5a-0000-4000-8000-000000000003; O4=59595959-0000-4000-8000-000000000004
O16=58585858-0000-4000-8000-000000000016
printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx16.md"
printf '# R7 reviewer of SPL-5304\nAuthor: o-208@sat (codex)\nAlso names c-989.\n' >"$T/briefs/cx-reviewer.md"
mkdir -p "$T/tmux12h"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "c-100 fix x" "boxa: o-805 codex seat" "o-806" "g-012 y" "AGY-3 z" "x-123 not an agent" "bash"\n' >"$T/tmux12h/tmux"
chmod +x "$T/tmux12h/tmux"
# 13. SPL-2263 (owner HUM-10, t1 b61851fb): a mistral placement whose brief
# names csi-spl-wui/ launches claude while mistral_ui_allowed is not true
# (APP_PATH=$T has no cnf: the default false); SPL-2942: agy for a
# specs_and_docs or i18n kind. CONTROL: a docs brief keeps mistral.
U1=b7b7b7b7-0000-4000-8000-000000000001; U2=b8b8b8b8-0000-4000-8000-000000000002
U3=b9b9b9b9-0000-4000-8000-000000000003; U4=babababa-0000-4000-8000-000000000004
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/x.vue\n%s\n' "$ES" >"$T/briefs/ui-hover.md"
printf 'Class: bug. Kind: specs_and_docs. Rewrite csi-spl-doc/doc/md/x.md\n%s\n' "$ES" >"$T/briefs/docs-x.md"
put "$U1" c-002@box-desk dispatch-b61851fb-u "SPAWN REQUEST ui hover"
on pc do_spl_spawn_enqueue ASK_ID="$U1" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-hover >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U1")")" == "placed: c-503@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-hover.md ui-hover$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as agy: mistral takes no UI work until do_spl_vendor_ui_retest passes" <<<"$out" &&
  pass "a mistral placement with a Kind: i18n WUI brief launches agy" || fail "ui placement: $out | $(cat "$T/launch.log")"
printf 'Kind: specs_and_docs\nR7 review of a claude row; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-review.md"
# The review-seat cases below predate the review rule (owner HUM-10, t1
# 91992830, 2026-11-24): they run with mistral_review_allowed true, the
# branch they test; section 42 checks the rule itself. ui-review (a -review
# slug, a review seat since that rule) is queued with it true and placed
# under the rule: its heir is agy still.
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
put "$U3" c-002@box-desk dispatch-b61851fb-w "SPAWN REQUEST ui review"
on pc do_spl_spawn_enqueue ASK_ID="$U3" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-review SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-507 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U3")")" == "placed: a-507@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-review.md ui-review$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as agy: mistral sits on no review (review seat ui-review" <<<"$out" &&
  pass "SPL-2942: a mistral placement with a Kind: specs_and_docs WUI brief launches agy, not claude" || fail "ui review placement: $out | $(cat "$T/launch.log")"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on-13.yaml"
printf 'Kind: complex_coding\nSplit csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-code.md"
put "$U4" c-002@box-desk dispatch-b61851fb-x "SPAWN REQUEST ui code"
on pc do_spl_spawn_enqueue ASK_ID="$U4" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-code SPAWN_PLACE_CNF="$T/coding-on-13.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-508 SPAWN_PLACE_CNF="$T/coding-on-13.yaml" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U4")")" == "placed: c-508@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/ui-code.md ui-code$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as claude: mistral takes no UI work" <<<"$out" &&
  pass "SPL-2942 control: a Kind: complex_coding WUI brief still launches claude" || fail "ui code placement: $out | $(cat "$T/launch.log")"
put "$U2" c-002@box-desk dispatch-b61851fb-v "SPAWN REQUEST docs"
on pc do_spl_spawn_enqueue ASK_ID="$U2" SPAWN_CLASS=bug SPAWN_PLACE=mistral:docs-x >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=m-504 2>&1)"
grep -q "^mistral auto $T $T/briefs/docs-x.md docs-x$" "$T/launch.log" &&
  pass "control: a mistral placement with a docs brief stays mistral" || fail "docs placement: $out | $(cat "$T/launch.log")"
# SPL-3627 (ask c581963b): a data-rule brief (a "Data: secret" line, or the
# prose "Data rule:" the c003 reviewer brief carried) swapped to claude, never
# agy or qwen. Since SPL-7604 (owner HUM-10, t1 bc110159, msgs 6bc5e849,
# b846aec4) agy takes secret work too, so it swaps like any specs_and_docs
# WUI review: to agy, never qwen. The SPL-2942 case above (no marker) is the
# same path.
D1=bcbcbcbc-0000-4000-8000-000000000001; D2=bdbdbdbd-0000-4000-8000-000000000002
printf 'Kind: specs_and_docs\nData: secret\nR7 review; files csi-spl-wui/src/utils/search.mjs\n%s\n' "$ES" >"$T/briefs/ui-data.md"
printf 'Kind: specs_and_docs\nYou review. Data rule: claude, grok or mistral review it, never agy or qwen.\n5. `git grep -n "in:" -- csi-spl-wui/src/utils/search.mjs`\n%s\n' "$ES" >"$T/briefs/ui-data-prose.md"
for d in "$D1 ui-data c-509" "$D2 ui-data-prose c-510"; do
  read -r did dslug dlid <<<"$d"
  put "$did" c-002@box-desk "dispatch-placer-vendor-$dslug" "SPAWN REQUEST $dslug"
  on pc do_spl_spawn_enqueue ASK_ID="$did" SPAWN_CLASS=bug SPAWN_PLACE="mistral:$dslug" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$dlid" 2>&1)"
  grep -q "^agy auto $T $T/briefs/$dslug.md $dslug$" "$T/launch.log" && ! grep -qE '^(claude|qwen) ' "$T/launch.log" &&
    grep -q "placed as mistral, launched as agy: mistral takes no UI work" <<<"$out" && ! grep -q "never agy" <<<"$out" &&
    pass "SPL-7604: a mistral data-rule brief ($dslug, specs_and_docs, names csi-spl-wui/) launches agy, never qwen" ||
    fail "data rule $dslug: $out | $(cat "$T/launch.log")"
done
# SPL-3776 (ask 47d75020): a mistral review seat (slug ending -reviewer) on a
# Kind: secret brief writes no code: it stays mistral, never claude for a
# claude author. CONTROL: a mistral coding row on a secret brief still swaps,
# to claude, never agy. A review seat's swap onto its author's vendor is
# refused: handed back to the holder, nothing launched; an Author: line names
# the author, else every lane id the brief names (role seats 001-003 aside).
# SPL-3954 (owner HUM-10, t1 1be0e370, msg 594d77e1: "Mistral may review
# them, read-only"): the UI rule never swaps a review seat either, so a
# mistral -reviewer seat whose brief names csi-spl-wui/ stays mistral; a
# mistral review seat on a mistral author is refused. The ui-code and
# ui-hover rows of 13 are the control: a mistral build row on WUI still swaps.
# SPL-6028: a panel seat (slug ending -panel-seat, Kind: specs_and_docs) is
# read-only too: a mistral one whose brief quotes a csi-spl-wui/src/ path
# stays mistral (it swapped to agy before); on a mistral author it is refused.
# SPL-6071: the -panel-seat-<vendor>[-<suffix>] form is a panel seat too
# (-panel-seat-mistral, -panel-seat-mistral-2 stay mistral; they swapped to
# agy before); CONTROL: a coding lane whose slug merely holds the words
# (-orc-panel-seat-no-ui-swap, Kind: simple_coding) still swaps to claude.
# SPL-6093: the -panel-seat-<digits> form is a panel seat too (-panel-seat-3,
# -panel-seat-12 stay mistral; they swapped to agy before); CONTROL: a coding
# lane -orc-panel-seat-3-no-ui-swap (Kind: simple_coding) still swaps to claude.
R1=c3c3c3c3-0000-4000-8000-000000000001; R2=c4c4c4c4-0000-4000-8000-000000000002
R3=c5c5c5c5-0000-4000-8000-000000000003; R4=c6c6c6c6-0000-4000-8000-000000000004
printf 'Kind: secret\nThe cross-vendor R7 reviewer of c-709@box-desk, review only.\n%s\n' "$ES" >"$T/briefs/sec-x-reviewer.md"
printf 'Kind: secret\nRotate the unlock key handling in csi-spl-api.\n%s\n' "$ES" >"$T/briefs/sec-code.md"
R5=c7c7c7c7-0000-4000-8000-000000000005
printf 'Kind: secret\nAuthor: m-709@box-desk\nR7 review of m-709@box-desk; files csi-spl-wui/src/utils/key.mjs; asks go to c-001.\n%s\n' "$ES" >"$T/briefs/sec-ui-reviewer.md"
printf 'Kind: secret\nAuthor: g-709@box-desk\nR7 review of g-709 (prior seat c-711); files csi-spl-wui/src/utils/key.mjs\n%s\n' "$ES" >"$T/briefs/sec-grok-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-715@box-desk\nR7 review of c-715; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-docs-reviewer.md"
R6=c8c8c8c8-0000-4000-8000-000000000006; R7=c9c9c9c9-0000-4000-8000-000000000007
printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the plan of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/r99-plan-panel-seat.md"
printf 'Kind: specs_and_docs\nAuthor: m-718@box-desk\nRead-only panel seat on the plan of m-718; it names csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/r98-plan-panel-seat.md"
R8=cacacaca-0000-4000-8000-000000000008; R9=cbcbcbcb-0000-4000-8000-000000000009; R10=cccccccc-0000-4000-8000-000000000010
for s6071 in r97-spec-panel-seat-mistral r96-spec-panel-seat-mistral-2; do
  printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the spec of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6071.md"
done
for s6093 in r95-orc-panel-seat-no-ui-swap r92-orc-panel-seat-3-no-ui-swap; do
  printf 'Kind: simple_coding\nFix the panel seat swap in csi-spl-orc. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6093.md"
done
R11=cdcdcdcd-0000-4000-8000-000000000011; R12=cececece-0000-4000-8000-000000000012; R13=cfcfcfcf-0000-4000-8000-000000000013
for s6093 in r94-spec-panel-seat-3 r93-monitoring-panel-seat-12; do
  printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the spec of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6093.md"
done
for r in "$R1 sec-x-reviewer m-511 mistral" "$R2 sec-code c-512 claude" "$R4 sec-grok-reviewer m-514 mistral" "$R5 ui-docs-reviewer m-515 mistral" "$R6 r99-plan-panel-seat m-516 mistral" \
  "$R8 r97-spec-panel-seat-mistral m-523 mistral" "$R9 r96-spec-panel-seat-mistral-2 m-524 mistral" "$R10 r95-orc-panel-seat-no-ui-swap c-525 claude" \
  "$R11 r94-spec-panel-seat-3 m-526 mistral" "$R12 r93-monitoring-panel-seat-12 m-527 mistral" "$R13 r92-orc-panel-seat-3-no-ui-swap c-528 claude"; do
  read -r rid rslug rlid rto <<<"$r"
  put "$rid" c-002@box-desk "dispatch-spl3776-$rslug" "SPAWN REQUEST $rslug"
  on pc do_spl_spawn_enqueue ASK_ID="$rid" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE="mistral:$rslug" SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$rlid" SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
  [[ "$(jq -r .reason <<<"$(hubrow "$rid")")" == "placed: $rlid@box-desk" ]] &&
    grep -q "^$rto auto $T $T/briefs/$rslug.md $rslug$" "$T/launch.log" && ! grep -qE '^(agy|qwen) ' "$T/launch.log" &&
    pass "SPL-3776/SPL-3954: mistral:$rslug launches $rto, never agy or qwen" ||
    fail "SPL-3776 $rslug: want $rto: $out | $(cat "$T/launch.log")"
done
put "$R3" c-002@box-desk dispatch-spl3776-sec-ui-reviewer "SPAWN REQUEST sec-ui-reviewer"
on pc do_spl_spawn_enqueue ASK_ID="$R3" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE=mistral:sec-ui-reviewer SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-513 SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$R3")")" == acked && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "place ask ${R3:0:8} now.*review seat on mistral would review its author's vendor (mistral: m-709)" "$T/send.log" &&
  grep -q "WARN ask ${R3:0:8}: placed as mistral, its swap is refused: .*review seat on mistral" <<<"$out" &&
  pass "SPL-3776: a mistral review seat on a mistral author is handed back, nothing launched" ||
  fail "SPL-3776 refusal: $out | launch: $(cat "$T/launch.log") | $(sends) | $(hubrow "$R3")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R3" --by c-001@box-desk --reason "placed: g-513@box-desk" >/dev/null
put "$R7" c-002@box-desk dispatch-spl6028-r98-plan-panel-seat "SPAWN REQUEST r98-plan-panel-seat"
on pc do_spl_spawn_enqueue ASK_ID="$R7" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE=mistral:r98-plan-panel-seat SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=m-519 SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$R7")")" == acked && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "place ask ${R7:0:8} now.*review seat on mistral would review its author's vendor (mistral: m-718)" "$T/send.log" &&
  pass "SPL-6028: a mistral panel seat on a mistral author is handed back, nothing launched" ||
  fail "SPL-6028 refusal: $out | launch: $(cat "$T/launch.log") | $(sends) | $(hubrow "$R7")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R7" --by c-001@box-desk --reason "placed: c-519@box-desk" >/dev/null

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
