#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 2646-3025 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 9. the cron line -----------------------------------------------------
#          The preamble (fake hub, placer sandbox) and the helper
#          definitions of the sections before it are copied from
#          spl-spawn-queue.tst.sh; the cases themselves are unchanged.
# SPL-10288: the seat rows of cases 40 to 42 are put in line by one process
#          (line_up), not by the real enqueue; case 43 compares the files the
#          two leave and counts the processes of a row in line and of a tick.
#          SEAT_Q_REAL=1 runs every case on the real enqueue.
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
#!/usr/bin/env -S python3 -I -S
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
if op == "line":  # line_up: the row put before, its journal file, the seat's bypass line and the sender's note
    r = [r for r in rows if r["ask_id"] == kv["id"]][0]; assert r["state"] == "open", "not an open ask"
    root, go, who = os.environ["SPOOL_ROOT"], "994f2257-8ad1-4010-88c8-4f0a16230937", "c-001@box-desk"
    r.update({"class": kv["class"], "placement": kv["placement"], "state": "queued", "q": now, "u": now, "discussion": r["discussion"] or "7c0de153-0000-4000-8000-000000003170"})
    asks = os.path.join(root, "asks"); os.makedirs(asks, exist_ok=True)
    if kv["placement"].endswith("-reviewer"):  # the standing GO: feature + bypass
        r.update({"class": "feature", "flag": "bypass", "flag_msg": go, "flag_by": who, "flag_at": iso(now)})
        open(os.path.join(asks, "bypass.tsv"), "a").write("\t".join((iso(now), r["ask_id"], go, who, r["summary"] + " ")) + "\n")
    save(); positions()
    j = {k: r[k] for k in ("ask_id", "role", "kind", "from", "topic", "summary", "discussion", "state", "acked_by", "closed_by", "reason", "raised_n")}
    j.update(to="", deadline_at="", source_msg_ids=[], raised_at="", escalated_at="", created_at=iso(r["c"]), updated_at=iso(now), synced=True)
    json.dump(j, open(os.path.join(asks, r["ask_id"] + ".json"), "w"))
    open(os.environ["SEND_LOG"], "a").write("c-001 %s note %s queued, position %d of %d, placed when the box has room (ask %s; the queue: `./run -a do_spl_spawn_queue`) \n" %
        (r["from"].replace("@box-desk", ""), r["topic"], r["position"], r["queue_len"], r["ask_id"][:8])); sys.exit(0)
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
# SPAWN_PLACE_LOAD_CMD: no lane map, as the real one (a whole ./run) answers here with no tenant;
# LANE_MIX_INSTANCE: no instance settings, as the hub stub has none to give.
menv() {
  local m="$1" box=box-desk; [[ "$m" == sat ]] && box=sat
  printf '%s\n' "SPOOL_ROOT=$T/$m/spool" "SPOOL_BOX_ENV=$T/$m/spool/box.env" "SPOOL_DESK_BOX=$box" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "ASKS_OWNER_CMD=$T/bin/owner" "OWNER_LOG=$T/owner.log" "ASKS_MAX_RAISES=4" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_PLACE_LOAD_CMD=true" "LANE_MIX_INSTANCE=0" "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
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
    spl_box_stats_sample() { return 1; }  # no sample of the real box at each launch: no case reads one
    sleep() { if [[ "$*" == 0.2 ]]; then command sleep 0.02; else command sleep "$@"; fi; }  # the poll on the launcher stub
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
C1=f4f4f4f4-0000-4000-8000-000000000004
mkdir -p "$T/pc/spool/c-398/lifetime"; printf '# a brief\nClass: refactor\n' >"$T/pc/spool/c-398/lifetime/brief.md"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/big-asks.json" >"$T/bin/bighub"; chmod +x "$T/bin/bighub"
mkdir -p "$T/sharetmp"
H1=e1e1e1e1-0000-4000-8000-000000000001; L1=e2e2e2e2-0000-4000-8000-000000000002
K1=e4e4e4e4-0000-4000-8000-000000000004; L3=e5e5e5e5-0000-4000-8000-000000000005
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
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
DF="$T/pc/spool/asks/.place.dark"
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx16.md"
printf '# R7 reviewer of SPL-5304\nAuthor: o-208@sat (codex)\nAlso names c-989.\n' >"$T/briefs/cx-reviewer.md"
mkdir -p "$T/tmux12h"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "c-100 fix x" "boxa: o-805 codex seat" "o-806" "g-012 y" "AGY-3 z" "x-123 not an agent" "bash"\n' >"$T/tmux12h/tmux"
chmod +x "$T/tmux12h/tmux"
U1=b7b7b7b7-0000-4000-8000-000000000001
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/x.vue\n%s\n' "$ES" >"$T/briefs/ui-hover.md"
printf 'Class: bug. Kind: specs_and_docs. Rewrite csi-spl-doc/doc/md/x.md\n%s\n' "$ES" >"$T/briefs/docs-x.md"
printf 'Kind: specs_and_docs\nR7 review of a claude row; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-review.md"
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on-13.yaml"
printf 'Kind: complex_coding\nSplit csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-code.md"
D1=bcbcbcbc-0000-4000-8000-000000000001; D2=bdbdbdbd-0000-4000-8000-000000000002
printf 'Kind: specs_and_docs\nData: secret\nR7 review; files csi-spl-wui/src/utils/search.mjs\n%s\n' "$ES" >"$T/briefs/ui-data.md"
printf 'Kind: specs_and_docs\nYou review. Data rule: claude, grok or mistral review it, never agy or qwen.\n5. `git grep -n "in:" -- csi-spl-wui/src/utils/search.mjs`\n%s\n' "$ES" >"$T/briefs/ui-data-prose.md"
printf 'Kind: secret\nThe cross-vendor R7 reviewer of c-709@box-desk, review only.\n%s\n' "$ES" >"$T/briefs/sec-x-reviewer.md"
printf 'Kind: secret\nRotate the unlock key handling in csi-spl-api.\n%s\n' "$ES" >"$T/briefs/sec-code.md"
printf 'Kind: secret\nAuthor: m-709@box-desk\nR7 review of m-709@box-desk; files csi-spl-wui/src/utils/key.mjs; asks go to c-001.\n%s\n' "$ES" >"$T/briefs/sec-ui-reviewer.md"
printf 'Kind: secret\nAuthor: g-709@box-desk\nR7 review of g-709 (prior seat c-711); files csi-spl-wui/src/utils/key.mjs\n%s\n' "$ES" >"$T/briefs/sec-grok-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-715@box-desk\nR7 review of c-715; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-docs-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the plan of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/r99-plan-panel-seat.md"
printf 'Kind: specs_and_docs\nAuthor: m-718@box-desk\nRead-only panel seat on the plan of m-718; it names csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/r98-plan-panel-seat.md"
WD13="$T/pc/spool/dispatch/wd"
mkdir -p "$WD13/ctx.3/a-860"
printf '# Lane brief: the cross-vendor R7 reviewer of row B8\nKind: specs_and_docs\nfiles csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-r7.md"
printf 'Kind: specs_and_docs\nRewrite the help text in csi-spl-wui/src/pages/help.vue\n%s\n' "$ES" >"$T/briefs/ui-help.md"
AR="$T/pc/spool/dispatch/agent-run.tsv"
agyout() { on pc 'spl_spawn_place_agy_out' 2>&1; }
runrep() { { echo "# agent-run v1 ${2:-$(date +%s)}"; for i in $1; do printf '%s\trun\n' "$i"; done; } >"$AR"; }
mkdir -p "$WD13/ctx.3/a-338"
mkdir -p "$WD13/ctx.1/a-665"
mkdir -p "$T/pc/spool/dispatch/vendor-probe"; touch -d '1 hour ago' "$WD13/ctx.1/a-665/out.s2"
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
AGH="$T/agyhome13b2b"; mkdir -p "$AGH/.gemini/antigravity-cli/log"
AGA="$(printf '%s' fixture@example.com | sha256sum | cut -c1-8)"
agyq() { on pc 'spl_spawn_place_agy_out' SPOOL_AGY_FALLBACK_CNF="${1:-$T/agyfb.yaml}" SPOOL_AGENT_HOME="$AGH" SPOOL_AGY_QUOTA_CMD=false SPOOL_AGY_MODELS_CMD=false 2>&1; }
quota() { printf 'gemini-weekly\t%s\t%s\ngemini-5h\t0.900000\t-\n3p-weekly\t%s\t2026-12-06T09:30:19Z\n3p-5h\t1.000000\t-\n' "$1" "$2" "${3:-0.000000}" >"$VP/agy-quota.tsv"; echo "$AGA" >"$VP/agy-quota.tsv.account"; }
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.3/a-679"
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-665"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
printf '#!/usr/bin/env bash\ncat -- "$AGYQ_OUT"\n' >"$T/bin/agyq"; chmod +x "$T/bin/agyq"
agyread() {  # WEEKLY 5H [CMD]: one fresh read through the lib, its cache dropped first
  printf 'gemini-weekly\t%s\t-\ngemini-5h\t%s\t-\n3p-weekly\t0.000000\t-\n3p-5h\t0.000000\t-\n' "$1" "$2" >"$T/agyq.out"
  rm -f "$VP/agy-quota.tsv"
  on pc 'source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh"; spool_agy_quota >/dev/null' \
    SPOOL_AGY_FALLBACK_CNF="$T/agyfb.yaml" SPOOL_AGY_PROBE_DIR="$VP" SPOOL_AGY_QUOTA_CMD="${3:-$T/bin/agyq}" AGYQ_OUT="$T/agyq.out" >/dev/null 2>&1
}
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-701" "$WD13/ctx.3/a-701"
until_in() { local u; u="$(sed -nE 's/^agy is out of quota until ([0-9TZ:-]+) .*/\1/p' <<<"$1")"; [[ -n "$u" ]] || return 1; u="$(date -u -d "$u" +%s)" || return 1; (( u - $(date +%s) >= $2 - 120 && u - $(date +%s) <= $2 + 120 )); }
banner() { printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in %s.\n' "$2" >"$WD13/ctx.3/$1/pane"; }
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: false\n        cache_s: 300\n' >"$T/agyfb-off.yaml"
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
WDB="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDB"
mkdir -p "$WDM"; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-target.md\n%s\n' "$ES" >"$T/briefs/agy-target.md"
agyp() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["a-958","c-394"]')" "$@" 2>&1; }
agyc() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["c-394"]')" "$@" 2>&1; }
WDH="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDH"
loadc() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":["a-958"],"clis":%s,"src":"box"}]}' "$1"; }
C1=bbbb0051-0000-4000-8000-000000000051
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-box.md\n%s\n' "$ES" >"$T/briefs/agy-box.md"
agyb() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" "$@" 2>&1; }
newc() { HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$C1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1; C1="bbbb00$1-0000-4000-8000-0000000000$1"; put "$C1" c-002@box-desk dispatch-placer-agy-box "SPAWN REQUEST agy box $1"; on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-box >/dev/null 2>&1; rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; }
WDC="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDC"
mkdir -p "$WDM"; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
printf '#!/usr/bin/env bash\necho x >>"$LOAD_COUNT"\nprintf "%%s\\n" "${LOAD_JSON:-}"\n' >"$T/bin/loadn"; chmod +x "$T/bin/loadn"
printf 'Kind: simple_coding\nFix a line\n%s\n' "$ES" >"$T/briefs/no-agy.md"
D1=bbbb0061-0000-4000-8000-000000000061
D2=bbbb0062-0000-4000-8000-000000000062
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/w4.vue\n%s\n' "$ES" >"$T/briefs/w4-hover.md"
D3=bbbb0063-0000-4000-8000-000000000063
mkdir -p "$WDC"; printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDC/pane"
clis5078() { env -u SPOOL_VENDOR_CLIS_CMD HOME="$T/agyhome" SPOOL_AGENT_USER=x SPOOL_AGY_AUTH_MARKER=.agy-login AGY_BIN=true bash -c '
  source "'"$PROJ_ROOT"'/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  spool_resolve_bins() { :; }; spool_agent_exec() { bash -c "$1"; }; AGY_BIN=true
  spool_vendor_clis' 2>/dev/null; }
mkdir -p "$T/agyhome"; rm -f "$T/agyhome/.agy-login"
Q3=bbbb0003-0000-4000-8000-000000000003
mkdir -p "$WD13/ctx.3/a-860"
printf 'Kind: specs_and_docs\nRewrite csi-spl-doc/doc/md/agy-direct.md\n%s\n' "$ES" >"$T/briefs/agy-direct.md"
printf 'dead0000-0000-4000-8000-000000000000\t1\twaiting: claude weekly\n' >>"$T/pc/spool/asks/.place.wait"
printf '%s\t1\tagy is out of quota until x\nbbbb0009-0000-4000-8000-000000000009\t1\tpinned to sat: overflow\n' "$Q3" >"$T/wait-keep.tsv"
printf 'brief written on sat\n%s\n' "$ES" >"$T/briefs/away-brief.md"
printf 'brief written here\n%s\n' "$ES" >"$T/briefs/here-brief.md"
printf 'brief written here, then lost\n%s\n' "$ES" >"$T/briefs/lost-brief.md"
H1=c1c1c1c1-0000-4000-8000-000000000001; H2=c2c2c2c2-0000-4000-8000-000000000002; H3=c3c3c3c3-0000-4000-8000-000000000003
C1=e5e5e5e5-0000-4000-8000-000000000001
printf 'Class: refactor. Kind: complex_coding (claude). Split the store.\n%s\n' "$ES" >"$T/briefs/code-x.md"
printf 'Fix the store.\n%s\n' "$ES" >"$T/briefs/nokind-x.md"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on.yaml"
cat >"$T/bin/istatus" <<'STUB'
#!/usr/bin/env bash
st="$(awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$EPICS")"
case "$st" in
  "") exit 1 ;;
  gone) echo "FATAL spool issue get as c-002: spool: hub refused: not_found (no such issue)"; exit 1 ;;
  *) printf 'issue-status\t%s\t%s\n' "$1" "$st" ;;
esac
STUB
chmod +x "$T/bin/istatus"
printf 'SPL-7\tgone\nSPL-8\twip\nSPL-9\tdone\n' >"$T/epics.tsv"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-7\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/tokens-tab.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-9\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/done-epic.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/open-epic.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-6\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/no-answer.md"
EH=(LI_HUB_STATUS_CMD="$T/bin/istatus" EPICS="$T/epics.tsv")
printf 'SPL-7\tgone\nSPL-8\tgone\nSPL-9\tdone\n' >"$T/epics.tsv"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
q16c() {  # ASK_ID ASK_TOPIC SLUG [ENV...]: the only queued row
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "$2" "SPAWN REQUEST links"
  on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$3" "${@:4}" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
}
printf 'Topic: 7c0de153-0000-4000-8000-000000004797\n' >>"$T/briefs/no-disc.md"
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
printf 'Kind: complex_coding\nReport on task dispatch-1a2b3c4d.\n' >"$T/briefs/no-disc.md"
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
cat >"$T/bin/istatus2" <<'STUB'
#!/usr/bin/env bash
row="$(awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 }' "$EPICS")"
[[ -n "$row" ]] || exit 1
printf 'issue-status\t%s\t%s\n' "$1" "${row%$'\t'}"
STUB
chmod +x "$T/bin/istatus2"
EH2=(LI_HUB_STATUS_CMD="$T/bin/istatus2" EPICS="$T/epics.tsv" DESK_CALLS="$T/desk.log")
DESK='spl_lane_issue_desk() { echo "desk $*" >>"$DESK_CALLS"; }
spl_desk_issue_run() { echo "$1 $2 $3 ${4:-} ${5:-} ${6:-}" >>"$DESK_CALLS"; [[ "$1" != "${DESK_FAIL:-none}" ]] || { echo "FATAL spool issue $1: hub refused" >&2; return 1; }; }
'
placeq() {  # ASK_ID EPIC_ROW: queue the open-epic brief while SPL-8 is open, then set SPL-8 to EPIC_ROW
  # rows an earlier case left queued or with the holder would be placed first
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "dispatch-c002sat-${1:7:1}" "SPAWN REQUEST reopen"
  printf 'SPL-8\twip\n' >"$T/epics.tsv"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic >/dev/null 2>&1
  printf 'SPL-8\t%s\n' "$2" >"$T/epics.tsv"
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; : >"$T/desk.log"
}
enq() {  # ASK_ID EPIC_ROW [VAR=..]: enqueue the open-epic brief while SPL-8 is EPIC_ROW
  local a="$1" st="$2"; shift 2
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$a" c-002@box-desk "dispatch-c002sat-${a:7:1}" "SPAWN REQUEST build row"
  printf 'SPL-8\t%s\n' "$st" >"$T/epics.tsv"; : >"$T/desk.log"
  on pc "${DESK}do_spl_spawn_enqueue" "${EH2[@]}" "$@" ASK_ID="$a" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic 2>&1
}
printf 'Kind: complex_coding\nCategory: coding/hard\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-hard.md"
printf 'No kind, no category.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-none.md"
printf 'Kind: tests\nCategory: coding/no_such_node\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-bad.md"
catq() {  # ASK_ID SLUG LAUNCH_ID: queue SLUG's brief alone, place it
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "dispatch-c002sat-${1:7:1}" "SPAWN REQUEST $2"
  printf 'SPL-8\twip\n' >"$T/epics.tsv"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$2" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  on pc do_spl_spawn_place "${EH2[@]}" LAUNCH_ID="$3" 2>&1
}
printf 'Class: bug\n%s\n' "$ES" >"$T/briefs/seat4-reviewer.md"
U1=37620001-0000-4000-8000-000000000001; put "$U1" c-002@box-desk "dispatch-enqueue-review-bypass" "SPAWN REQUEST ${U1:0:8}"
K1=88930001-0000-4000-8000-000000000001; K2=88930002-0000-4000-8000-000000000002; K3=88930003-0000-4000-8000-000000000003
D1=15050001-0000-4000-8000-000000000001; D5=15050005-0000-4000-8000-000000000005
qpos() { grep -E "^[0-9]+/[0-9]+ +$2 +$3 +${1:0:8} " <<<"$out" | cut -d/ -f1; }
K1=b10b0001-0000-4000-8000-000000000001; K2=b10b0002-0000-4000-8000-000000000002; K3=b10b0003-0000-4000-8000-000000000003
kdisc() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | "\(.discussion // "")/\(.state)"' "$T/hub/main.json"; }
QP=7c0de125-0000-4000-8000-000000000125
printf 'env:\n  box:\n    prio_helpers: {1: 3, 2: 2, 3: 1, 4: 0, 5: 0}\n' >"$T/prio-helpers.yaml"
printf '#!/usr/bin/env bash\n[ "$1" = SPL-9125 ] || exit 1\necho "${PARENT_PRIO:-}"\n' >"$T/bin/prio"; chmod +x "$T/bin/prio"
QL="[{\"agent_id\": \"c-125\", \"agent_box\": \"box-desk\", \"state\": \"live\", \"topic\": \"$QP\", \"issue_key\": \"SPL-9125\", \"branch\": \"c-125-c002-q9-parent\"}]"
qhelp() {  # N PRIO [env...] -> the enqueue's output; rc its rc
  local n="$1" p="$2"; shift 2
  on pc do_spl_spawn_enqueue ASK_ID="c125000$n" SPAWN_CLASS=feature SPAWN_PLACE="claude:q9-help-$n" SPAWN_PARENT_LANE=c-125 \
    SPAWN_PARENT_PRIO_CMD="$T/bin/prio" PARENT_PRIO="$p" SPAWN_PLACE_CNF="$T/prio-helpers.yaml" LANES="$QL" "$@" 2>&1
}
qst() { jq -r --arg i "c125000$1-0000-4000-8000-00000000000$1" '.[] | select(.ask_id == $i) | "\(.state)/\(.discussion // "")"' "$T/hub/main.json"; }
plines() { grep -ciE '^Parent-Lane: *c-125 *$' "$T/briefs/q9-help-$1.md"; }
tst() { jq -r --arg i "c595000$1-0000-4000-8000-00000000000$1" '.[] | select(.ask_id == $i) | .state' "$T/hub/main.json"; }
tlines() { grep -ciE '^Takeover-Of: ' "$T/briefs/tko-$1.md"; }
tko() {  # N [env...]
  local n="$1"; shift
  on pc do_spl_spawn_enqueue ASK_ID="c595000$n" SPAWN_CLASS=bug SPAWN_PLACE="claude:tko-$n" "$@" 2>&1
}
printf 'Takeover-Of: c-596\n' >>"$T/briefs/tko-2.md"
# no case reads the hourly supply check: done for this run (it reads the whole share in every tick)
mkdir -p "$T/pc/spool/asks"; touch -d '+1 day' "$T/pc/spool/asks/.share.refactor.last" "$T/pc/spool/asks/.share.bug.last"
# 9. the cron line ----------------------------------------------------------------------
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc"; printf '#!/bin/sh\n' >"$SRC/csi-spl-orc/run"; chmod +x "$SRC/csi-spl-orc/run"
printf '5 * * * * x # csi-spl:orch-rotate\n' >"$T/crontab"
cron() {
  # shellcheck disable=SC2016 # the action runs in the child shell
  env PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" SPAWN_PLACE_CRON_LOG_DIR="$T/cronlog" \
    PROJ_PATH="$PROJ_ROOT" SPL_ORG_APP=csi-spl "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-spawn-place-install-cron.func.sh"
    do_spl_spawn_place_install_cron'
}
# no override: the log dir derives from SPL_VAR_APP_DIR (r75-01)
cron SPAWN_PLACE_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" DRY_RUN=1 >"$T/o" 2>&1; rc=$?
(( rc == 0 )) && grep -qF "flock -n $T/var/spawn-place/spawn-place.lock " "$T/o" && grep -qF ">> $T/var/spawn-place/cron.out 2>&1" "$T/o" && [[ ! -e "$T/var" ]] &&
  pass "cron: no override: the lock and cron.out sit under \$SPL_VAR_APP_DIR/spawn-place, a dry run creates nothing" || fail "cron derived log dir rc=$rc $(cat "$T/o")"
cron DRY_RUN=0 >"$T/o" 2>&1; rc=$?
line="$(grep '# csi-spl:spawn-place$' "$T/crontab")"
# shellcheck disable=SC2016 # $HOME stays literal in the cron line
want='PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin'
[[ $rc -eq 0 && "$line" == "* * * * * cd $SRC/csi-spl-orc && $want flock -n $T/cronlog/spawn-place.lock ./run -a do_spl_spawn_place >> $T/cronlog/cron.out 2>&1 # csi-spl:spawn-place" ]] &&
  grep -q 'orch-rotate' "$T/crontab" &&
  pass "cron: one line, PATH has /usr/local/bin (yq), flock -n, other lines kept" || fail "cron install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
cron DRY_RUN=0 >/dev/null 2>&1
[[ "$(grep -c '# csi-spl:spawn-place$' "$T/crontab")" == 1 ]] && pass "cron: a second install is a no-op" || fail "cron lines: $(cat "$T/crontab")"
cron SPAWN_PLACE_CRON_ACTION=check >"$T/o" 2>&1 && grep -q 'OK the spawn placer is installed' "$T/o" && ! grep -q 'other settings' "$T/o" &&
  pass "cron: check says installed" || fail "cron check: $(cat "$T/o")"
cron DRY_RUN=0 SPAWN_PLACE_CRON_ACTION=remove >/dev/null 2>&1
! grep -q 'spawn-place' "$T/crontab" && grep -q 'orch-rotate' "$T/crontab" && pass "cron: remove takes only its line" || fail "cron remove: $(cat "$T/crontab")"

# SPL-4955 (owner HUM-10, msg 51465f86; t1 2e46fcb6: archived 11-01, row 1bd6c305
# placed 11-06 as c-702): a row whose topic is archived is not placed; the next
# row is placed in the same tick. RED CONTROL: without spl_spawn_place_drop_archived
# H1 launches and the first check fails.
H1=71111111-0000-4000-8000-000000000001 H2=72222222-0000-4000-8000-000000000002 H3=73333333-0000-4000-8000-000000000003 H4=74444444-0000-4000-8000-000000000004
printf '#!/usr/bin/env bash\nif [ "${1%%%%-*}" = aaaaaaaa ]; then echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-01T08:59:43Z\\"}"; elif [ "${#1}" = 8 ]; then echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}"; else echo "{\\"lanes\\":[]}"; fi\n' >"$T/bin/archived"; chmod +x "$T/bin/archived"
printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nbrief\n' | tee "$T/briefs/arch-a.md" "$T/briefs/arch-b.md" "$T/briefs/arch-c.md" "$T/briefs/arch-d.md" >/dev/null
archq() {  # ASK_ID TOPIC SLUG
  put "$1" c-002@box-desk "$2" "SPAWN REQUEST $3"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$3" >>"$T/enq.log" 2>&1
}
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
archq "$H1" dispatch-aaaaaaaa arch-a
archq "$H2" dispatch-bbbbbbbb arch-b
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" LAUNCH_ID=c-731 2>&1)"
r="$(hubrow "$H1")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "discussion archived: topic aaaaaaaa-0000-4000-8000-000000000000 was archived at 2026-11-01T08:59:43Z"* ]] && ! grep -q arch-a "$T/launch.log" &&
  pass "SPL-4955 a row of an archived topic is declined with the reason, not launched" || fail "SPL-4955 archived row: $(tail -3 "$T/enq.log") | $out | $r | $(cat "$T/launch.log")"
grep -q "arch-b" "$T/launch.log" && [[ "$(jq -r .reason <<<"$(hubrow "$H2")")" == "placed: c-731@box-desk" ]] &&
  pass "SPL-4955 CONTROL: the live row behind it is placed in the same tick" || fail "SPL-4955 live row: $out | $(hubrow "$H2") | $(cat "$T/launch.log")"
grep -q "c-001 c-002 note .*not placed: discussion archived" "$T/send.log" && grep -q "c-001 c-001 note spawn-queue .*ask ${H1:0:8} not placed" "$T/send.log" &&
  pass "SPL-4955 its sender and the holder are told" || fail "SPL-4955 told: $(sends)"
grep -qxE 'Ask-Topic: bbbbbbbb(-0000-4000-8000-000000000000)?' "$T/briefs/arch-b.md" && pass "SPL-4955 a launch writes the row's topic as the brief's Ask-Topic line" || fail "SPL-4955 Ask-Topic: $(cat "$T/briefs/arch-b.md")"
# a failed read places as before, one WARN
printf '#!/usr/bin/env bash\necho "flag provided but not defined: -topic"; exit 2\n' >"$T/bin/archived-old"; chmod +x "$T/bin/archived-old"
archq "$H3" dispatch-aaaaaaaa arch-c
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" LAUNCH_ID=c-732 2>&1)"
grep -q arch-c "$T/launch.log" && grep -q "the archive state of topic aaaaaaaa-0000-4000-8000-000000000000 could not be read" <<<"$out" &&
  pass "SPL-4955 a failed read places as before, one WARN" || fail "SPL-4955 failed read: $out | $(cat "$T/launch.log")"
# N1: an older binary or hub ignores --topic and answers the fleet's lanes, no stamp
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[{\\"agent\\":\\"c-9\\"}]}"\n' >"$T/bin/archived-older"; chmod +x "$T/bin/archived-older"
archq "$H4" dispatch-aaaaaaaa arch-d
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-older" LAUNCH_ID=c-733 2>&1)"
grep -q arch-d "$T/launch.log" && grep -q "too old to read the archive state of topic aaaaaaaa" <<<"$out" &&
  pass "SPL-4955 lanes with no stamp prove old code: placed as before, one WARN" || fail "SPL-4955 old code: $out | $(cat "$T/launch.log")"
# SPL-5671 (c-001@sat msg d327a69e: asks db9ba132, 8b754281, 75457836, e1de40f2,
# 34ba5041 queued on archived topics, each dropped at the head and re-raised by
# hand): the enqueue reads the archive state the placer reads and refuses an
# archived topic or ASK_DISCUSSION; the queue view marks a queued row of one.
# RED CONTROL: on origin/master's func files (no spl_spawn_q_enqueue_archived,
# no spl_spawn_q_archived) J1 and J3 queue and the queue view marks nothing.
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf '#!/usr/bin/env bash\ncase "$1" in aaaaaaaa*) echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-15T16:22:00Z\\"}";; ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-j"; chmod +x "$T/bin/archived-j"
J1=56710001-0000-4000-8000-000000000001 J2=56710002-0000-4000-8000-000000000002 J3=56710003-0000-4000-8000-000000000003
J4=56710004-0000-4000-8000-000000000004 J5=56710005-0000-4000-8000-000000000005 JD=aaaaaaaa-0000-4000-8000-000000005671
put "$J1" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST on an archived topic"
put "$J2" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST on a live topic"
put "$J3" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST for an archived discussion"
put "$J4" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST, the read fails"
put "$J5" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST, the read is too old"
: >"$T/send.log"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J1" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
if (( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J1")")" == open ]] && ! grep -q "$J1\|${J1:0:8}" "$T/send.log" &&
   grep -q "^FATAL ask ${J1:0:8} not queued: its topic aaaaaaaa was archived at 2026-11-15T16:22:00Z, so the placer would decline it (SPL-4955): re-raise the request on a live task" <<<"$out"; then
  pass "SPL-5671 an ask whose topic is archived is not queued (rc $rc): one FATAL line names the topic, its archived-at and the fix; its sender is told nothing"
else fail "SPL-5671 archived topic: rc $rc | $out | $(hubrow "$J1") | $(sends)"; fi
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J2" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J2")")" == queued ]] && ! grep -q 'WARN\|FATAL' <<<"$out" &&
  pass "SPL-5671 CONTROL: an ask on a live topic is queued, no WARN" || fail "SPL-5671 live topic: rc $rc | $out | $(hubrow "$J2")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J3" SPAWN_CLASS=bug ASK_DISCUSSION="$JD" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
r="$(hubrow "$J3")"
(( rc != 0 )) && [[ "$(jq -r .state <<<"$r")" == open && "$(jq -r '.discussion // ""' <<<"$r")" == "" ]] &&
  grep -q "^FATAL ask ${J3:0:8} not queued: its topic $JD was archived at" <<<"$out" &&
  pass "SPL-5671 an archived ASK_DISCUSSION on a live task is refused before the discussion is written" || fail "SPL-5671 ASK_DISCUSSION: rc $rc | $out | $r"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J4" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J4")")" == open ]] && grep -q "not queued: the hub did not answer whether aaaaaaaa is a discussion: nothing was queued, run it again (SPL-9316)" <<<"$out" &&
  [[ "$(grep -c "^WARN ask ${J4:0:8}: the archive state of topic aaaaaaaa could not be read: queued as before. flag provided but not defined: -topic$" <<<"$out")" == 1 ]] &&
  pass "SPL-5671 a failed read: one WARN, and no discussion is known, so the ask is refused, run it again (SPL-9316)" || fail "SPL-5671 failed read: rc $rc | $out | $(hubrow "$J4")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J5" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-older" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J5")")" == open ]] && grep -q "not queued: the hub did not answer whether aaaaaaaa is a discussion: nothing was queued, run it again (SPL-9316)" <<<"$out" &&
  [[ "$(grep -c "^WARN ask ${J5:0:8}: the spool binary or hub is too old to read the archive state of topic aaaaaaaa: queued as before$" <<<"$out")" == 1 ]] &&
  pass "SPL-5671 a binary or hub too old for the read: one WARN, and no discussion is known, so the ask is refused, run it again (SPL-9316)" || fail "SPL-5671 too old: rc $rc | $out | $(hubrow "$J5")"
# run again while the topic is live: both queue
for j in "$J4" "$J5"; do on pc do_spl_spawn_enqueue ASK_ID="$j" SPAWN_CLASS=bug >/dev/null 2>&1; done
# the queue view: J4 and J5 (aaaaaaaa, archived since) are marked, J2 (bbbbbbbb) is not; one read per topic
printf '#!/usr/bin/env bash\necho "$1" >>"%s"\nexec "%s" "$1"\n' "$T/archived-j.calls" "$T/bin/archived-j" >"$T/bin/archived-jc"; chmod +x "$T/bin/archived-jc"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-jc" 2>&1)"
if grep -q "^WARN ask ${J4:0:8} (position [0-9]*/3): its topic aaaaaaaa-0000-4000-8000-000000000000 was archived at 2026-11-15T16:22:00Z, the placer will decline it: re-raise it on a live task" <<<"$out" &&
   grep -q "^WARN ask ${J5:0:8} (position [0-9]*/3): its topic aaaaaaaa-0000-4000-8000-000000000000 was archived" <<<"$out" &&
   ! grep -q "WARN ask ${J2:0:8}" <<<"$out" && [[ "$(sort -u "$T/archived-j.calls" | wc -l)" == "$(wc -l <"$T/archived-j.calls")" ]]; then
  pass "SPL-5671 the queue view marks each queued row of an archived topic, not the live one; one read per topic"
else fail "SPL-5671 queue marks: $out | calls $(tr '\n' ' ' <"$T/archived-j.calls" 2>/dev/null)"; fi
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"
[[ "$(grep -c 'archive state of 3 queued ask(s) could not be read, so none of them is marked: flag provided but not defined: -topic' <<<"$out")" == 1 ]] &&
  ! grep -q 'was archived' <<<"$out" && grep -q "${J2:0:8}" <<<"$out" &&
  pass "SPL-5671 a failed read marks nothing in the queue view, one WARN says so" || fail "SPL-5671 queue failed read: $out"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"
! grep -q 'was archived\|archive state' <<<"$out" && pass "SPL-5671 SPAWN_QUEUE_ARCHIVED=0 skips the read" || fail "SPL-5671 skip: $out"
# SPL-7234: the enqueue reads the placer's topics (spl_spawn_place_archive_topics,
# SPL-7213): an ask on a live task whose SPAWN_PLACE brief's Topic: uuid is
# archived is refused; a spool task id on a brief line is not read.
# RED CONTROL: origin/master before SPL-7234 queues J6.
J6=56710006-0000-4000-8000-000000000006 J7=56710007-0000-4000-8000-000000000007
printf '%s\nTopic: %s\n' "$ES" "$JD" >"$T/briefs/arch-brief-topic.md"
printf '%s\nAsk-Topic: dispatch-aaaaaaaa\n' "$ES" >"$T/briefs/arch-brief-task.md"
put "$J6" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST, its brief names an archived topic"
put "$J7" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST, its brief names a task id"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J6" SPAWN_CLASS=bug SPAWN_PLACE=claude:arch-brief-topic SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J6")")" == open ]] &&
  grep -q "^FATAL ask ${J6:0:8} not queued: its topic $JD was archived at 2026-11-15T16:22:00Z, so the placer would decline it (SPL-4955)" <<<"$out" &&
  pass "SPL-7234 an ask whose SPAWN_PLACE brief's Topic: uuid is archived is not queued, one FATAL line names it" || fail "SPL-7234 brief topic: rc $rc | $out | $(hubrow "$J6")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J7" SPAWN_CLASS=bug SPAWN_PLACE=claude:arch-brief-task SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J7")")" == queued ]] && ! grep -q 'archived' <<<"$out" &&
  pass "SPL-7234 CONTROL: Ask-Topic: dispatch-<t8> on the brief is a task id, not read: queued" || fail "SPL-7234 task id: rc $rc | $out | $(hubrow "$J7")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# SPL-9039 (spec 153 3.21): a brief whose Topic:/Discussion: is a spool task
# uuid (version 5) ran UNMAPPED: the hub refused its lane row (c-370, c-372 on
# 2026-12-22). The enqueue resolves the lane's discussion through the hub's
# lane-topic read (the archive read's .topic): the brief's lines, then
# ASK_DISCUSSION, then its issue's discussions; it writes the one it found as
# the brief's first Discussion: line, or refuses with ONE FATAL line.
# RED CONTROL: on origin/master d84b2273f D1 queues and D2-D4 write no line.
D1=90390001-0000-4000-8000-000000000001 D2=90390002-0000-4000-8000-000000000002 D3=90390003-0000-4000-8000-000000000003
D4=90390004-0000-4000-8000-000000000004 D5=90390005-0000-4000-8000-000000000005 D6=90390006-0000-4000-8000-000000000006
DV5=3c40ab10-1135-5e7b-bb89-a925a9cd25f4 DOK=7c0de153-9039-4000-8000-000000009039 DR5=5d5d5d5d-1135-5e7b-bb89-a925a9cd9039
printf '#!/usr/bin/env bash\ncase "$1" in %s) echo "{\\"lanes\\":[],\\"topic\\":\\"%s\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' \
  "$DR5" "$DR5" >"$T/bin/archived-d"; chmod +x "$T/bin/archived-d"
DH=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\n'"$RL"
dbrief() { printf '# Lane brief: %s\n\n%s\n%s\n' "$1" "$DH" "$2" >"$T/briefs/$1.md"; }
dput() { put "$1" c-002@box-desk "$DV5" "SPAWN REQUEST $2"; }  # the ask on the spool task, as c-370's and c-372's
dline() { grep -m1 '^Discussion:' "$T/briefs/$1.md"; }
dbrief d-v5 "Topic: $DV5 (spool task, context only)"; dput "$D1" "v5 topic, nothing else"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D1" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v5 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D1")")" == open ]] && [[ "$(grep -c '^FATAL' <<<"$out")" == 1 ]] &&
  grep -q "^FATAL ask ${D1:0:8} not queued: brief $T/briefs/d-v5.md names $DV5 on its Topic: line, which is no hub discussion" <<<"$out" &&
  [[ -z "$(dline d-v5)" ]] &&
  pass "SPL-9039 a brief whose Topic: is a spool task uuid, with no ASK_DISCUSSION and no issue, is not queued: ONE FATAL line names the brief and the line" ||
  fail "SPL-9039 D1: rc $rc | $out | $(hubrow "$D1")"
dbrief d-v5-ask "Topic: $DV5"; dput "$D2" "v5 topic, ASK_DISCUSSION"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D2" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v5-ask ASK_DISCUSSION="$DOK" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
got="$(on pc '. "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"; li_discussion_named_in_brief "'"$T/briefs/d-v5-ask.md"'"' 2>&1)"
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D2")")" == queued && "$(dline d-v5-ask)" == "Discussion: $DOK" && "$got" == "$DOK" ]] &&
  [[ "$(sed -n 3p "$T/briefs/d-v5-ask.md")" == "Discussion: $DOK" ]] &&
  pass "SPL-9039 the v5 Topic: falls to ASK_DISCUSSION: queued, 'Discussion: <it>' written under the heading, the spawn's lane read (li_discussion_named_in_brief) now reads it" ||
  fail "SPL-9039 D2: rc $rc | $out | $(hubrow "$D2") | read '$got' | $(cat "$T/briefs/d-v5-ask.md")"
dbrief d-resolved "Topic: $DR5"; dput "$D3" "v5 topic the hub resolves (a dispatch-<topic8> relay hash)"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D3" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-resolved SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D3")")" == queued && "$(dline d-resolved)" == "Discussion: $DR5" ]] &&
  pass "SPL-9039 a version-5 Topic: the hub resolves is queued, the id it resolved to written as its Discussion: line" ||
  fail "SPL-9039 D3: rc $rc | $out | $(cat "$T/briefs/d-resolved.md")"
dbrief d-v4 "Topic: $DOK"; cp "$T/briefs/d-v4.md" "$T/d-v4.before"; dput "$D4" "v4 topic"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D4" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v4 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D4")")" == queued ]] && cmp -s "$T/briefs/d-v4.md" "$T/d-v4.before" &&
  ! grep -q 'SPL-9039' <<<"$out" &&
  pass "SPL-9039 CONTROL: a Topic: uuid of another version is taken as the hub takes it: queued, no SPL-9039 line, the brief unchanged" ||
  fail "SPL-9039 D4: rc $rc | $out | $(cat "$T/briefs/d-v4.md")"
dbrief d-unread "Topic: $DV5"; dput "$D5" "v5 topic, the hub does not answer"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D5" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-unread SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D5")")" == open ]] && grep -q "not queued: the hub did not answer whether $DV5 is a discussion: nothing was queued, run it again (SPL-9316)" <<<"$out" &&
  [[ "$(grep -c "^WARN ask ${D5:0:8}: the hub did not answer whether $DV5 is a discussion: queued as before (SPL-9039)$" <<<"$out")" == 1 ]] &&
  pass "SPL-9039 a read the hub did not answer: one WARN, and with no other discussion named the ask is refused, run it again (SPL-9316)" || fail "SPL-9039 D5: rc $rc | $out"
dbrief d-dry "Topic: $DV5"; cp "$T/briefs/d-dry.md" "$T/d-dry.before"; dput "$D6" "v5 topic, dry run"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D6" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-dry ASK_DISCUSSION="$DOK" DRY_RUN=1 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && cmp -s "$T/briefs/d-dry.md" "$T/d-dry.before" && grep -q "^DRY_RUN would write 'Discussion: $DOK' into $T/briefs/d-dry.md" <<<"$out" &&
  pass "SPL-9039 DRY_RUN=1 names the Discussion: line it would write and leaves the brief alone" || fail "SPL-9039 D6: rc $rc | $out"
# the issue's discussions, last: the v5 one it links is skipped, the default one left out, the live one taken
printf '#!/usr/bin/env bash\necho "{\\"key\\":\\"$1\\",\\"default_discussion\\":\\"%s\\",\\"discussions\\":[{\\"task_id\\":\\"%s\\"},{\\"task_id\\":\\"%s\\"},{\\"task_id\\":\\"%s\\"}]}"\n' \
  "$DOK" "$DV5" "$DOK" "$DR5" >"$T/bin/issue-d"; chmod +x "$T/bin/issue-d"
printf '%s\n' "$DH" "Issue: SPL-77" "Topic: $DV5" >"$T/briefs/d-issue.md"
out="$(on pc '. "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"; spl_spawn_q_enqueue_discussion '"$D1"' "'"$T/briefs/d-issue.md"'"' SPAWN_DISCUSSION_ISSUE_CMD="$T/bin/issue-d" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(dline d-issue)" == "Discussion: $DR5" && "$(head -1 "$T/briefs/d-issue.md")" == "Discussion: $DR5" ]] &&
  pass "SPL-9039 the issue's discussions: its spool task uuid skipped, the default one left out, the one the hub takes written on top of a brief with no heading" ||
  fail "SPL-9039 issue: rc $rc | $out | $(cat "$T/briefs/d-issue.md")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# 40. SPL-4966 (spec 146, what-broke-20261106 section 7 item 3). A logged review
# seat's launch carries the review-seat mark, any other row's does not; a seat
# a hold stops 30 min alarms once, through both channels: the blocker names the
# seat and the hold, the #alerts post neither.
AS="$T/asks-seat.log"; printf '#!/usr/bin/env bash\ncat >>"%s"; echo seat-alert-1\n' "$AS" >"$T/bin/alert"; chmod +x "$T/bin/alert"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/alert-no"; printf '#!/usr/bin/env bash\nexit 11\n' >"$T/bin/send-no"; chmod +x "$T/bin/alert-no" "$T/bin/send-no"
Q40="$T/pc/spool/asks"
seat_clear() {  # no other queued row in the way, no alarm or wait state
  jq 'map(if .state == "queued" or .state == "acked" then .state = "done" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
  rm -f "$Q40/.place.seat-alarm" "$Q40/.place.seat-alarm.last" "$Q40/.place.seat-held" "$Q40/.place.wait" "$Q40/.place.last" "$AS" "$T/send.log" "$T/launch.log.seat"
  N40=$((N40 + 1))  # the stub takes an ask id once: each case its own
  K1="$(printf '40%06d-0000-4000-8000-000000000001' "$N40")"; K2="$(printf '40%06d-0000-4000-8000-000000000002' "$N40")"; K3="$(printf '40%06d-0000-4000-8000-000000000003' "$N40")"
}
heldfor() { printf '%s\t%s\t%s\n' "$1" "$(( $(date +%s) - $2 * 60 ))" "$(date +%s)" >>"$Q40/.place.seat-held"; }  # ASK MIN (SPL-10058)
# line_up: the put ask ID in line as the real enqueue on pc leaves it (case 43), by one process
line_up() {  # ID CLASS PLACEMENT
  HUB_DIR="$T/hub" SPOOL_ROOT="$T/pc/spool" SEND_LOG="$T/send.log" "$T/bin/hub" ask line --fleet main --id "$1" --class "$2" --placement "$3"
}
seat_q() {  # ASK SLUG MIN_IN_LINE [HEADING]: queue SLUG as enqueue does, MIN minutes ago, held since
  heldfor "$1" "$3"
  printf '# Lane brief: %s\nClass: bug\nKind: tests\nWorkspace: t1\n%s\n' "${4:-R7 reviewer, review only}" "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  if [[ -n "${SEAT_Q_REAL:-}" ]]; then on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
  else line_up "$1" bug "claude:$2"; fi
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $3 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
tick40() { on pc do_spl_spawn_place ASKS_ALERT_CMD="$T/bin/alert" LANES='[]' "$@" 2>&1; }
alarms() { grep -c 'review seat(s) held' "$T/send.log" 2>/dev/null; }
posts() { cat "$AS" 2>/dev/null | grep -c 'review seat(s) held'; }
N40=0
HOLD_CLASSES='silent box|vendor CLI missing|brief on another box|agy quota|weekly quota|window ceiling|box cordoned|disk|box health|CPU overflow|CI cap|other'

seat_clear; seat_q "$K1" k1-reviewer 0
tick40 LAUNCH_ID=c-541 >/dev/null
grep -q '^k1-reviewer BOX_PICK_REVIEW_SEAT=1$' "$T/launch.log.seat" && pass "40a. a logged review seat launches on the review-seat mark" || fail "40a. $(cat "$T/launch.log.seat")"
seat_clear; seat_q "$K1" k1-parser-reviewer 0 "fix the parser, commit and push"
out="$(tick40 LAUNCH_ID=c-541)"
grep -q '^k1-parser-reviewer BOX_PICK_REVIEW_SEAT=0$' "$T/launch.log.seat" && grep -q "first heading does not say review" <<<"$out" &&
  pass "40a. a coding lane named -reviewer is logged, and launches on the weekly mark" || fail "40a. forge: $(cat "$T/launch.log.seat") $out"
seat_clear; seat_q "$K2" k2-plain-fix 0
tick40 LAUNCH_ID=c-542 >/dev/null
grep -q '^k2-plain-fix BOX_PICK_REVIEW_SEAT=0$' "$T/launch.log.seat" && pass "40a. CONTROL any other row launches on the weekly mark" || fail "40a. control: $(cat "$T/launch.log.seat")"

seat_clear; seat_q "$K1" k1-reviewer 31
printf 'Issue: SPL-9001\nAuthor: c-982@box-a (claude)\n' >>"$T/briefs/k1-reviewer.md"
out="$(tick40 LAUNCH_HOLD_SLUG=k1-reviewer)"
[[ "$(alarms)" == 0 ]] && grep -q 'back in line' <<<"$out" && pass "40b. first HOLD of a seat 31 min in line: no hold was known at the check, nothing yet" || fail "40b. first: $(sends) | $out"
heldfor "$K1" 31  # the tick above could start it, which ended the hold
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "c-001 c-002 note spawn-queue .*ask ${K1:0:8} (claude:k1-reviewer), 3[0-9] min in line, held 3[0-9] min: waiting: grok weekly >= 90% on box-a" "$T/send.log" &&
  grep -q "^- ask ${K1:0:8}, 3[0-9] min in line, held 3[0-9] min by: weekly quota; reviews: SPL-9001 \"R7 reviewer, review only\"; seat: claude; author: c-982@box-a$" "$AS" &&
  grep -q "waiting: grok weekly >= 90% on box-a; reviews: SPL-9001 \"R7 reviewer, review only\"; seat: claude; author: c-982@box-a" "$T/send.log" &&
  pass "40c. the next tick: one note to the dispatch holder naming the hold, and one #alerts post; both name the issue, the thing, the seat's vendor and the author (SPL-6219)" || fail "40c. $(sends) | $(cat "$AS" 2>/dev/null)"
rm -f "$Q40/.place.seat-alarm.last"
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && pass "40d. the same seat, still held, past the alarm gap: no second alarm" || fail "40d. $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 29
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null; tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 0 && "$(posts)" == 0 ]] && pass "40e. CONTROL held but 29 min in line: no alarm" || fail "40e. $(sends)"
seat_clear; seat_q "$K2" k2-plain-fix 45
tick40 LAUNCH_HOLD_SLUG=k2-plain-fix >/dev/null; tick40 LAUNCH_HOLD_SLUG=k2-plain-fix >/dev/null
[[ "$(alarms)" == 0 ]] && pass "40e. CONTROL a row that is no logged seat, held 45 min: no alarm" || fail "40e. plain: $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick40 WINDOWS=40)"
[[ "$(alarms)" == 1 ]] && grep -q 'agent windows 40 >= the ceiling 40' "$T/send.log" && pass "40f. no launcher line, the window ceiling holds it: the alarm names the ceiling" || fail "40f. $(sends) | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
touch "$Q40/.place.last"
out="$(tick40 SPAWN_PLACE_GAP_MIN=10)"
[[ "$(alarms)" == 0 ]] && grep -q 'hold: the last placement started' <<<"$out" && pass "40g. CONTROL only the gap between launches holds it: a pace, no alarm" || fail "40g. $(sends) | $out"

seat_clear; seat_q "$K1" k1-reviewer 61; seat_q "$K3" k3-reviewer 63
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && grep -q 'SPAWN QUEUE: 2 review seat(s) held' "$T/send.log" && pass "40h. two seats due in one tick: one alarm naming both" || fail "40h. $(sends)"
seat_clear; seat_q "$K1" k1-reviewer 61
tick40 WINDOWS=40 >/dev/null
seat_q "$K3" k3-reviewer 63
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && pass "40i. a seat due inside the alarm gap waits for the next alarm" || fail "40i. $(sends)"
touch -d '31 minutes ago' "$Q40/.place.seat-alarm.last"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 2 ]] && grep -q "SPAWN QUEUE: 1 review seat(s) held.*ask ${K3:0:8}" "$T/send.log" && pass "40i. past the gap: it alarms, alone" || fail "40i. next: $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 61
tick40 WINDOWS=40 SPAWN_QUEUE_SEND="$T/bin/send-no" ASKS_ALERT_CMD="$T/bin/alert-no" >/dev/null
[[ ! -s "$Q40/.place.seat-alarm" ]] && pass "40j. neither channel took it: not recorded" || fail "40j. $(cat "$Q40/.place.seat-alarm")"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && pass "40j. ... and the next tick retries it" || fail "40j. retry: $(sends)"
seat_clear; seat_q "$K1" k1-reviewer 61
tick40 WINDOWS=40 SPAWN_QUEUE_SEND="$T/bin/send-no" >/dev/null
[[ "$(posts)" == 1 && -s "$Q40/.place.seat-alarm" ]] && pass "40k. the blocker failed, #alerts took it: fired, recorded" || fail "40k. $(cat "$AS" 2>/dev/null)"
seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick40 WINDOWS=40 ASKS_ALERT_CMD="$T/bin/alert-no")"
[[ "$(alarms)" == 1 ]] && grep -q 'WARN the review-seat alarm did not post in #alerts' <<<"$out" && pass "40k. #alerts failed, the blocker went: fired, with a WARN" || fail "40k. alert: $(sends) | $out"
# A customer-style slug, and a hold line that names it, its brief path and a box:
# the blocker has them, the post has none. The post's seat lines are an allow-list:
# a ban list only finds what it guessed.
seat_clear; seat_q "$K1" acme-corp-portal-reviewer 61
printf '%s\t%s\t%s\n' "$K1" "$(date +%s)" "the launcher says acme-corp-portal-reviewer.md under /briefs/acme is held on box-acme" >"$Q40/.place.wait"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "(claude:acme-corp-portal-reviewer), 6[0-9] min in line, held 6[0-9] min: the launcher says acme-corp-portal-reviewer.md under /briefs/acme" "$T/send.log" &&
  pass "40l. a customer-style slug and a hold line naming it reach the blocker" || fail "40l. blocker: $(sends)"
if grep -qiE 'acme|box-|/briefs' "$AS"; then fail "40l. the #alerts post carries the slug or the hold: $(cat "$AS")"
elif [[ "$(grep '^- ' "$AS" | grep -cvE "^- ask ${K1:0:8}, [0-9]+ min in line, held [0-9]+ min by: ($HOLD_CLASSES); reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$")" != 0 || "$(grep -c '^- ' "$AS")" != 1 ]]; then fail "40l. a seat line of the post is more than id8, minutes, a hold class and the brief's issue, heading, vendor, author: $(cat "$AS")"
else pass "40l. ... and not the #alerts post: its seat line is id8, minutes, a class of the fixed list and what the seat is"; fi
# 40m. SPL-6219 (owner HUM-10, msgs b8f1b546 and c97d462d): each seat line of the
# #alerts post says what the seat reviews: the brief's Issue: key and heading, the
# seat's vendor, the author lane when an Author: line names one. A brief this box
# cannot read says so. RED on origin/master f074057b5: its line ends at the hold class.
seat_clear; seat_q "$K1" k1-reviewer 61 "R7 reviewer for SPL-6213 (a signalled pre-push run ends INTERRUPTED), grok, code review only"
printf 'Issue: SPL-6213\nIssue-Role: shared\nAuthor: c-982@box-b (claude)\n' >>"$T/briefs/k1-reviewer.md"
seat_q "$K3" k3-reviewer 63 "R7 reviewer, no author line"
printf 'Issue: SPL-6214\n' >>"$T/briefs/k3-reviewer.md"
tick40 WINDOWS=40 >/dev/null
L1="- ask ${K1:0:8}, N min in line, held N min by: window ceiling; reviews: SPL-6213 \"R7 reviewer for SPL-6213 (a signalled pre-push run ends INTERRUPTED), grok, code review only\"; seat: claude; author: c-982@box-b"
L3="- ask ${K3:0:8}, N min in line, held N min by: window ceiling; reviews: SPL-6214 \"R7 reviewer, no author line\"; seat: claude"
seatlines() { sed -E 's/^(- ask [0-9a-f]{8}), 6[0-9] min in line, held 6[0-9] min/\1, N min in line, held N min/' "$AS" 2>/dev/null; }
[[ "$(posts)" == 1 ]] && grep -qxF -e "$L1" <(seatlines) && grep -qxF -e "$L3" <(seatlines) &&
  pass "40m. PROOF the #alerts seat lines name the issue key, the brief's heading, the seat's vendor and the author (none when no Author: line)" ||
  fail "40m. post: $(cat "$AS" 2>/dev/null)"
seat_clear; seat_q "$K1" k1-reviewer 61
rm -f "$T/briefs/k1-reviewer.md"
tick40 WINDOWS=40 >/dev/null
[[ "$(posts)" == 1 ]] && grep -qxF -e "- ask ${K1:0:8}, N min in line, held N min by: window ceiling; reviews: brief not on this box; seat: claude" <(seatlines) &&
  pass "40m. a brief not on this box: the line says so, never an empty field" || fail "40m. no brief: $(cat "$AS" 2>/dev/null)"
# 40n. SPL-10206: #alerts is read from outside, so the title of a private job (a
# secret one, one of another workspace) stays out of the post; the blocker to the
# dispatch holder keeps it. RED on origin/master 8b4b4b6a3e: both titles posted.
seat_clear
seat_q "$K1" k1-reviewer 61 "R7 reviewer, the made-up walrus ledger"
sed -i 's/^Kind: .*/Kind: SECRET/' "$T/briefs/k1-reviewer.md"; printf 'Issue: SPL-6215\nAuthor: c-982@box-b (claude)\n' >>"$T/briefs/k1-reviewer.md"
seat_q "$K2" k2-reviewer 62 "R7 reviewer, the made-up ostrich contract"
sed -i 's/^Workspace: .*/Channel: acme #orders/' "$T/briefs/k2-reviewer.md"; printf 'Issue: SPL-6216\n' >>"$T/briefs/k2-reviewer.md"
seat_q "$K3" k3-reviewer 63 "R7 reviewer, an ordinary title"
printf 'Issue: SPL-6217\n' >>"$T/briefs/k3-reviewer.md"
tick40 WINDOWS=40 >/dev/null
[[ "$(posts)" == 1 ]] && ! grep -qE 'walrus|ostrich|acme|c-982' "$AS" &&
  grep -qxF -e "- ask ${K1:0:8}, N min in line, held N min by: window ceiling; reviews: SPL-6215, a private job; seat: claude" <(seatlines) &&
  grep -qxF -e "- ask ${K2:0:8}, N min in line, held N min by: window ceiling; reviews: SPL-6216, a private job; seat: claude" <(seatlines) &&
  pass "40n. a secret job and one of another workspace: the #alerts post has the issue key, 'a private job' and the vendor, no title" || fail "40n. post: $(cat "$AS" 2>/dev/null)"
grep -qxF -e "- ask ${K3:0:8}, N min in line, held N min by: window ceiling; reviews: SPL-6217 \"R7 reviewer, an ordinary title\"; seat: claude" <(seatlines) &&
  pass "40n. CONTROL an ordinary t1 job in the same post still shows its title" || fail "40n. control: $(cat "$AS" 2>/dev/null)"
grep -q 'walrus' "$T/send.log" && grep -q 'ostrich' "$T/send.log" && pass "40n. the blocker to the dispatch holder keeps both titles" || fail "40n. blocker: $(sends)"
# ... and which header lines make a brief private: "<private|shown>|<lines>"
judge() { printf '%s\0' "$1" "$2" "$3" "$4" >>"$T/judge.in"; }  # WANT BRIEF SETUP LABEL: one line of judge_all
judge_all() {  # every judge line so far, each in its own subshell of one shell (a fresh shell costs 0.15 s)
  local want got lab n=0
  # shellcheck disable=SC2016 # expanded in the child shell
  on pc 'while IFS= read -rd "" w && IFS= read -rd "" b && IFS= read -rd "" s && IFS= read -rd "" l; do
    got="$( (eval "$s"; spl_spawn_place_brief_private "$b" && echo private || echo shown) 2>&1 </dev/null | tail -1)"
    printf "%s\0" "$w" "$got" "$l"; done <"$JUDGE_IN"' JUDGE_IN="$T/judge.in" >"$T/judge.out" 2>/dev/null
  while IFS= read -rd "" want && IFS= read -rd "" got && IFS= read -rd "" lab; do
    n=$((n + 1)); [[ "$got" == "$want" ]] && pass "40n. $want: $lab" || fail "40n. want $want, got $got: $lab"
  done <"$T/judge.out"
  [[ "$n" == "$1" ]] || fail "40n. $n of $1 briefs were judged"
}
n=0
U=7c0de153-0000-4000-8000-000000003170
while IFS='|' read -r want lines; do
  n=$((n + 1)); printf '# Lane brief: x\n%b\n' "$lines" >"$T/priv$n.md"
  judge "$want" "$T/priv$n.md" "" "$lines"
done <<EOF
shown|Kind: tests\nTopic: $U (t1; context only)\nDiscussion: $U\nIssue: SPL-1\nEpic: SPL-2
shown|Kind: tests\nTopic: $U (owner HUM-10, t1)\nIssue: new
private|Topic: $U (t1; context only)\nIssue: SPL-1
private|Kind: tests\nTopic: $U\nIssue: SPL-1
private|KIND: Secret\nTopic: $U (t1; context only)
private|Kind: tests\nData: secret\nTopic: $U (t1; context only)
private|Kind: tests\nTopic: $U (acme; context only)
private|Kind: tests\nTopic: $U (t1; context only)\nDiscussion: acme $U
private|Kind: tests\nTopic: $U (t1; context only)\nWorkspace: Acme
private|Kind: tests\nTopic: $U (t1; context only)\nIssue: ACME-7
private|Kind: tests\nTopic: $U (t1; context only)\nEpic: acme SPL-7
private|Kind: tests\nTopic: $U (t1; context only) and $U (acme; the order)
EOF
judge private "$T/none.md" "" "a brief that cannot be read"
# ... and a helper or a grep that fails never reads as public (the review of round 1):
# "<private|shown>|<what runs before the call>", on a brief that is shown when all works
printf '# Lane brief: x\nKind: tests\nWorkspace: t1\nTopic: %s (t1; context only)\nDiscussion: %s\nIssue: SPL-1\nEpic: SPL-2\n' "$U" "$U" >"$T/priv.md"
printf '# Lane brief: x\nKind: tests\nWorkspace: t1\nIssue: SPL-1\n' >"$T/noepic.md"; : >"$T/empty.md"
judgef() { judge "$1" "$T/$2.md" "$3" "$2.md, $3"; }  # WANT BRIEF SETUP
judgef shown priv "set -o pipefail"; judgef shown priv "set +o pipefail"; judgef shown noepic "set -o pipefail"; judgef private empty "set -o pipefail"
for h in spl_spawn_place_data_rule spl_brief_workspaces; do
  judgef private priv "$h() { return 1; }"; judgef private priv "$h() { echo t1; return 1; }"
done
judgef private priv "unset -f spl_spawn_place_data_rule"
judgef private priv "unset -f spl_brief_workspaces; source() { return 0; }"
judgef private priv "unset -f spl_brief_workspaces; PROJ_PATH=$T/none"
# each grep of the function in turn ends with rc 2, found by a part of its pattern
while IFS= read -r rx; do
  judgef private priv "RX='$rx'; "'grep() { [[ "${FUNCNAME[1]}" != spl_spawn_place_@(brief_private|grep) || "$*" != *"$RX"* ]] || return 2; command grep "$@"; }'
done <<'EOF'
Kind[
]*secret
(Channel|Workspace)
]*t1(
}(Issue|Epic)
\b[A-Z]
^SPL-
(Topic|
[a-z0-9-]+[[:space:]]+
[[:space:]]+\((owner
EOF
judge_all 34
seat_clear

# 41. SPL-5686 (alerts panel task 5.5, owner poll 80d656c5): 19 review-seat
# alarms in 42 h were seats held by the CPU overflow hold ("no box below 200 %
# of its high"). A logged review seat now places under its own overflow mark
# (SPAWN_PLACE_SEAT_OVERFLOW / cnf env.box.fleet_load.review_seat_overflow_pct),
# its launch carries that mark; every other row still holds; the #alerts line
# names the hold class. The pick stub holds below PICK_ROOM_AT.
PL="$T/pick-ovf.log"
cat >"$T/bin/pick-ovf" <<'STUB'
#!/usr/bin/env bash
o="${BOX_PICK_OVERFLOW:-200}"
echo "BOX_PICK_OVERFLOW=$o BOX_PICK_REVIEW_SEAT=${BOX_PICK_REVIEW_SEAT:-0}" >>"$PICK_LOG"
if [ "$o" -ge "${PICK_ROOM_AT:-100000}" ]; then echo "pick=box-desk reason=every box is at or above its high mark; box-desk is the least past its band"
else echo "pick=hold reason=no box with a sample is below its overflow mark (${o}% of its high): queue the lane, spawn nothing"; fi
STUB
chmod +x "$T/bin/pick-ovf"
tick41() { rm -f "$PL" "$T/launch.log.ovf"; : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-ovf" PICK_LOG="$PL" PICK_ROOM_AT=300 "$@"; }

seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-561)"
grep -q 'k1-reviewer$' "$T/launch.log" && grep -q '^k1-reviewer BOX_PICK_OVERFLOW=300$' "$T/launch.log.ovf" &&
  [[ "$(alarms)" == 0 && "$(posts)" == 0 ]] && grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} launches on the review seats' overflow mark 300%" <<<"$out" &&
  pass "41a. PROOF a logged review seat 61 min in line under the CPU overflow hold: placed on its own mark 300%, the launch carries it, 0 review-seat alarms" ||
  fail "41a. alarms=$(alarms) posts=$(posts) launch=$(cat "$T/launch.log") ovf=$(cat "$T/launch.log.ovf" 2>/dev/null) | $out"
seat_clear; seat_q "$K2" k2-plain-fix 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-562)"
[[ ! -s "$T/launch.log" ]] && grep -q 'INFO hold: the fleet load target says hold reason=no box with a sample is below its overflow mark (200%' <<<"$out" &&
  pass "41b. CONTROL a row that is no logged seat, same hold: still held at the overflow mark" || fail "41b. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 61; seat_q "$K2" k2-plain-fix 40
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-563)"
[[ "$(grep -c . "$T/launch.log")" == 1 ]] && grep -q 'k1-reviewer$' "$T/launch.log" && [[ "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
  pass "41b. the seat behind a plain row is taken past the hold, the plain row stays queued" || fail "41b. behind: $(cat "$T/launch.log") | $(hubrow "$K2") | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 PICK_ROOM_AT=400)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "^- ask ${K1:0:8}, 6[0-9] min in line, held 6[0-9] min by: CPU overflow; reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$" "$AS" &&
  grep -q "ask ${K1:0:8} (claude:k1-reviewer), 6[0-9] min in line, held 6[0-9] min: the fleet load target says hold" "$T/send.log" &&
  pass "41c. every box past the seats' own mark too: held, one alarm, its #alerts line names the hold class CPU overflow" || fail "41c. $(sends) | $(cat "$AS" 2>/dev/null) | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick41 LAUNCH_ID=c-564)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 ]] && ! grep -q 'BOX_PICK_OVERFLOW=300' "$PL" &&
  pass "41d. CONTROL no seat mark set (no cnf, no env): held as before, the pick never re-run" || fail "41d. $(cat "$T/launch.log") | $(cat "$PL") | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=150)"
[[ ! -s "$T/launch.log" ]] && grep -q "WARN the review seats' overflow mark '150' is not a whole % above the overflow mark 200: no pass" <<<"$out" &&
  pass "41d. a seat mark not above the overflow mark: no pass, one WARN" || fail "41d. low: $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-parser-reviewer 31 "fix the parser, commit and push"
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300)"
[[ ! -s "$T/launch.log" ]] && pass "41e. a coding lane named -reviewer (no review heading): held at the overflow mark" || fail "41e. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
printf 'env:\n  box:\n    fleet_load:\n      review_seat_overflow_pct: 300\n' >"$T/cnf41.yaml"
out="$(tick41 SPAWN_PLACE_CNF="$T/cnf41.yaml" LAUNCH_ID=c-565)"
grep -q 'k1-reviewer$' "$T/launch.log" && grep -q '^k1-reviewer BOX_PICK_OVERFLOW=300$' "$T/launch.log.ovf" &&
  pass "41f. the mark read from cnf env.box.fleet_load.review_seat_overflow_pct" || fail "41f. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 61
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 WINDOWS=40)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 ]] && grep -q "min by: window ceiling; reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$" "$AS" &&
  pass "41g. CONTROL the window ceiling still holds a seat; its #alerts line says window ceiling" || fail "41g. $(cat "$T/launch.log") | $(cat "$AS" 2>/dev/null) | $out"
# 42. SPL-9930 (spec 157 4.2a) through the whole tick: a review seat behind a
# priority 1 row that can start raises nothing, and a priority 1 row pinned to a
# cordoned box raises one alarm that names it. The rest: case 10 of
# spl-spawn-place-pin-p1.tst.sh. RED on origin/master c8d6619b14: 42a alarms as
# "other", 42b sends nothing.
P42='{"42000000-0000-4000-8000-000000000001":1,"42000000-0000-4000-8000-000000000002":2}'
prio42() { jq --arg i "$1" --arg d "42000000-0000-4000-8000-00000000000$2" --arg s "${3:-queued}" 'map(if .ask_id == $i then .discussion = $d | .state = $s | (if $s == "acked" then .acked_by = "c-001@box-desk" | .u = now else . end) else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"; }
seat_clear; seat_q "$K1" k1-reviewer 40; seat_q "$K2" k2-p1-fix 5 "the priority 1 fix"
prio42 "$K1" 2; prio42 "$K2" 1 acked
tick40 HUB_PRIOS="$P42" >/dev/null; out="$(tick40 HUB_PRIOS="$P42")"
grep -q "^$K1"$'\t'".*PRIO-01 first: " "$Q40/.place.wait" && [[ "$(sends | grep -c 'SPAWN QUEUE: ')" == 0 && "$(posts)" == 0 ]] &&
  pass "42a. a priority 2 seat 40 min in line behind a priority 1 row that is being placed: held, no alarm" || fail "42a. $(sends) | $(cat "$Q40/.place.wait") | $out"
seat_clear; seat_q "$K2" hand-box-a-k2-p1-fix 16 "the priority 1 fix"; prio42 "$K2" 1
printf '#!/usr/bin/env bash\necho "BOX box-a  load5 1  cpus 10  10%%  x  band 85..90 (box)  CORDONED (until 2030-01-15T23:00:00Z)"; echo "pick=box-desk reason=room"\n' >"$T/bin/pick-cord"; chmod +x "$T/bin/pick-cord"
tick42() { tick40 HUB_PRIOS="$P42" SPAWN_PLACE_BOXES="box-a box-desk" SPAWN_PLACE_PICK_CMD="$T/bin/pick-cord"; }
tick42 >/dev/null; out="$(tick42)"; tick42 >/dev/null
[[ "$(sends | grep -c 'priority 1 row(s) cannot start')" == 1 && "$(grep -c 'priority 1 row(s) cannot start' "$AS")" == 1 ]] &&
  grep -q "ask ${K2:0:8} (claude:hand-box-a-k2-p1-fix), 1[0-9] min in line, cannot start: box cordoned: pinned to box-a: box box-a is CORDONED" "$T/send.log" &&
  pass "42b. a priority 1 row pinned to a cordoned box, no seat behind it: one alarm in 3 ticks, it names the row and the cordon" || fail "42b. $(sends) | $(cat "$AS" "$Q40/.place.wait" 2>/dev/null) | $out"
# 42c. SPL-10206: the same alarm for a secret priority 1 row shows no title in #alerts
seat_clear; seat_q "$K2" hand-box-a-k2-p1-fix 16 "the made-up walrus ledger"; prio42 "$K2" 1
sed -i 's/^Kind: .*/Kind: secret/' "$T/briefs/hand-box-a-k2-p1-fix.md"
tick42 >/dev/null; out="$(tick42)"
grep -q "^- ask ${K2:0:8}, 1[0-9] min in line, cannot start: box cordoned; row: no Issue: line, a private job; seat: claude$" "$AS" && ! grep -q walrus "$AS" && grep -q walrus "$T/send.log" &&
  pass "42c. a secret priority 1 row that cannot start: no title in the #alerts post, the blocker keeps it" || fail "42c. $(cat "$AS" 2>/dev/null) | $(sends) | $out"
seat_clear
# 43. SPL-10288: line_up leaves what the real enqueue leaves, and what a row in line and a tick cost
mkdir -p "$T/shims"
for c in jq yq git python3 grep sed awk cat date dirname spool tmux; do
  real="$(command -v "$c")" || real=false  # no spool or tmux on a CI runner: counted all the same
  printf '#!/bin/sh\necho %s >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$T/shims/$c"; chmod +x "$T/shims/$c"
done
counted() { : >"$T/$1.n"; SHIM_LOG="$T/$1.n" PATH="$T/shims:$PATH" "${@:2}"; }  # NAME CMD...: its processes, one per line in NAME.n
left43() {  # every file under the hub, the spool root and the briefs, and the notes; the times as T, no journal.log and no empty .issue.lock
  (cd "$T" && find hub pc briefs send.log -type f ! -name journal.log ! -name .issue.lock | sort | while read -r f; do
    echo "== $f"; if [[ "$f" == *.json ]]; then jq -S . "$f"; else cat "$f"; fi; done) |
    sed -E 's/[0-9]{10}(\.[0-9]+)?/T/g; s/20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z/T/g'
}
echo '[]' >"$T/hub/main.json"; rm -f "$Q40"/*-*-*.json "$Q40/bypass.tsv"; rm -rf "$T/0"; mkdir "$T/0"; cp -a "$T/hub" "$T/pc" "$T/briefs" "$T/0/"
for z in k43-reviewer hand-box-a-k43-p1-fix; do
  for how in real line; do
    rm -rf "$T/hub" "$T/pc" "$T/briefs"; cp -a "$T/0/." "$T/"; : >"$T/send.log"
    SEAT_Q_REAL="$([[ "$how" == line ]] || echo 1)" counted "$how" seat_q "$K1" "$z" 31; left43 >"$T/$how.left"
  done
  if diff "$T/real.left" "$T/line.left" >"$T/left.diff" && grep -q '"state": "queued"' "$T/real.left"; then pass "43. $z: line_up leaves the files the real enqueue leaves"
  else fail "43. $z: line_up is not the real enqueue: $(cat "$T/left.diff")"; fi
done
n="$(grep -c . "$T/line.n")" r="$(grep -c . "$T/real.n")"
(( n <= 12 && r > 60 )) && pass "43. a seat row in line costs $n processes (CONTROL the real enqueue: $r)" || fail "43. a seat row in line costs $n processes, want at most 12 (the real enqueue: $r)"
rm -f "$Q40/.place.last"; : >"$T/launch.log"
# shellcheck disable=SC2016 # expanded in the child shell
counted tick on pc 'eval "share_0() $(declare -f spl_spawn_share | tail -n +2)"; spl_spawn_share() { echo "share ${FUNCNAME[1]}" >>"$SHIM_LOG"; share_0; }; do_spl_spawn_place' LAUNCH_ID=c-571 LANES='[]' >/dev/null 2>&1
if [[ "$(grep -c k43-p1-fix "$T/launch.log")" == 1 ]] && ! grep -qE 'spool|tmux|share spl_spawn_place_supply' "$T/tick.n"; then
  pass "43. a tick that launches does no hourly supply check and takes no sample of the real box"
else fail "43. tick: $(sort "$T/tick.n" | uniq -c | paste -sd' ') | $(cat "$T/launch.log")"; fi
echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
