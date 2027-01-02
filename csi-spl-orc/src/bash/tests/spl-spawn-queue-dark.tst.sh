#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 1124-1329 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 12d. SPL-5143: a pinned box that never answers (spawn-window exit 8 on
#          The preamble (fake hub, placer sandbox) and the helper
#          definitions of the sections before it are copied from
#          spl-spawn-queue.tst.sh; the cases themselves are unchanged.
#          0. SPL-10288: a plain or a pinned row gets in line with one process
#          (line_up), not the real enqueue: every file the two leave is
#          compared, and the processes of a row and the side jobs of a tick
#          are counted (RED: the real enqueue in line_up; a side job back).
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
if op == "line":  # line_up: the row put before, the sender's note and a journal file of each row that has none
    r = [r for r in rows if r["ask_id"] == kv["id"]][0]; assert r["state"] == "open", "not an open ask"
    r.update({"class": kv["class"], "placement": kv["placement"], "state": "queued", "q": now, "u": now, "discussion": r["discussion"] or "7c0de153-0000-4000-8000-000000003170"})
    save(); positions()
    asks = os.path.join(os.environ["SPOOL_ROOT"], "asks"); os.makedirs(asks, exist_ok=True)
    for x in rows:
        f = os.path.join(asks, x["ask_id"] + ".json")
        if x is not r and os.path.exists(f): continue
        j = {k: x[k] for k in ("ask_id", "role", "kind", "from", "topic", "summary", "discussion", "state", "acked_by", "closed_by", "reason", "raised_n")}
        j.update(to="", deadline_at="", source_msg_ids=[], raised_at=iso(x.get("r")), escalated_at=iso(x.get("e")), created_at=iso(x["c"]), updated_at=iso(x["u"]), synced=True)
        json.dump(j, open(f, "w"))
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
printf '#!/usr/bin/env bash\necho lanes >>"${SHIM_LOG:-/dev/null}"\necho "{\\"lanes\\": ${LANES:-[]}}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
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
# line_up: the put ask ID in line as the real enqueue on pc leaves it (case 0), by one process.
# For a plain or a pinned row: the brief is valid and names topic ...3170. A review seat takes the real enqueue.
line_up() {  # ID CLASS PLACEMENT
  HUB_DIR="$T/hub" SPOOL_ROOT="$T/pc/spool" SEND_LOG="$T/send.log" "$T/bin/hub" ask line --fleet main --id "$1" --class "$2" --placement "$3"
}
real_up() { on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS="$2" SPAWN_PLACE="$3" >/dev/null 2>&1; }

[[ -s "$T/hub/main.json" ]] || echo "[]" >"$T/hub/main.json"
# helper definitions copied from the sections before this part
printf '%s\n' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' >"$T/briefs/no-topic.md"
printf '%s\n' "$ES" >"$T/briefs/with-topic.md"
N1=b1b1b1b1-0000-4000-8000-000000005325; N2=b2b2b2b2-0000-4000-8000-000000005325
N3=b3b3b3b3-0000-4000-8000-000000005325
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
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
printf 'brief text\n%s\n' "$ES" >"$T/briefs/grok-head.md"
# 0. SPL-10288: line_up leaves what the real enqueue leaves, and what it costs -----
shims="$T/shims"; mkdir -p "$shims"
for c in jq yq git python3 grep sed awk cat date dirname sleep spool tmux; do
  real="$(command -v "$c")" || real=false  # no spool or tmux on a CI runner: counted all the same
  printf '#!/bin/sh\necho "%s $1" >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$shims/$c"; chmod +x "$shims/$c"
done
counted() { : >"$T/$1.n"; SHIM_LOG="$T/$1.n" PATH="$shims:$PATH" "${@:2}"; }  # NAME CMD...: its processes, one per line in NAME.n
left0() {  # every file under the hub, the spool root and the briefs, and the notes; the times as T, no journal.log and no empty .issue.lock
  (cd "$T" && find hub pc briefs send.log -type f ! -name journal.log ! -name .issue.lock | sort | while read -r f; do
    echo "== $f"; if [[ "$f" == *.json ]]; then jq -S . "$f"; else cat "$f"; fi; done) |
    sed -E 's/[0-9]{10}(\.[0-9]+)?/T/g; s/20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z/T/g'
}
for d in hub pc briefs; do cp -a "$T/$d" "$T/$d.0"; done
clean0() { local d; for d in hub pc briefs; do rm -rf "${T:?}/$d"; cp -a "$T/$d.0" "$T/$d"; done; : >"$T/send.log"; }
Z1=c0c0c0c0-0000-4000-8000-000000010288
for z in claude:c0-plain claude:hand-sat-c0-pinned; do
  for how in real_up line_up; do
    clean0; sl="${z#*:}"; printf 'brief text\n%s\n' "$ES" >"$T/briefs/${sl#hand-sat-}.md"
    put "$Z1" c-002@box-desk dispatch-c0 "SPAWN REQUEST $sl"
    counted "$how" "$how" "$Z1" bug "$z"; left0 >"$T/$how.left"
  done
  if diff "$T/real_up.left" "$T/line_up.left" >"$T/left.diff" && grep -q '"state": "queued"' "$T/real_up.left"; then pass "0. $z: line_up leaves the files the real enqueue leaves"
  else fail "0. $z: line_up is not the real enqueue: $(cat "$T/left.diff")"; fi
done
n="$(grep -c . "$T/line_up.n")" r="$(grep -c . "$T/real_up.n")"
(( n <= 2 && r > 50 )) && pass "0. a row in line costs $n process(es) (CONTROL the real enqueue: $r)" || fail "0. a row in line costs $n processes, want at most 2 (the real enqueue: $r)"
clean0
# no case here is about the supply check: its hourly run is done (it reads the whole share)
mkdir -p "$T/pc/spool/asks"; touch -d '+1 day' "$T/pc/spool/asks/.share.refactor.last" "$T/pc/spool/asks/.share.bug.last"

# 12d. SPL-5143: a pinned box that never answers (spawn-window exit 8 on
# spawn-remote exit 5) HOLDS like a full box: no gap slot, the next row in the
# same tick, the pinned row queued, one log line a tick, no blocker. Before,
# each failure re-armed the gap and the row was picked first again: 4 h with
# nothing placed, 2026-11-07. CONTROL: another exit 8 (the box refused) is a
# failure, the holder told; it started nothing, so it burns no gap (SPL-9542).
D1=9c9c9c9c-0000-4000-8000-000000000001; D2=9d9d9d9d-0000-4000-8000-000000000002
D3=9e9e9e9e-0000-4000-8000-000000000003; D4=9f9f9f9f-0000-4000-8000-000000000004
D5=90909090-0000-4000-8000-000000000005; D6=91919191-0000-4000-8000-000000000006
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-pin.md"
printf '# Review of a lane\n%s\n' "$ES" >"$T/briefs/dark-seat-reviewer.md"
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-behind.md"
dark_row() {  # ID SLUG
  put "$1" c-002@box-desk "dispatch-5143-${1:0:4}" "SPAWN REQUEST $2"
  if [[ "$2" == *-reviewer ]]; then real_up "$1" bug "claude:$2"; else line_up "$1" bug "claude:$2"; fi
}
dark_tick() {  # [env...]: a tick once the 10 min gap has passed
  [[ ! -e "$T/pc/spool/asks/.place.last" ]] || touch -d "@$(( $(date +%s) - 11 * 60 ))" "$T/pc/spool/asks/.place.last"
  on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 SPAWN_PLACE_DARK_RETRY_MIN=0 LAUNCH_DARK_SLUG=dark-pin "$@" 2>&1
}
dark_placed() { local i n=0; for i in "$@"; do [[ "$(jq -r .reason <<<"$(hubrow "$i")")" == placed:* ]] && n=$((n + 1)); done; echo "$n"; }
dark_row "$D1" hand-sat-dark-pin; dark_row "$D2" dark-behind; dark_row "$D3" dark-behind; dark_row "$D4" dark-behind
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.agent"; : >"$T/launch.log"; : >"$T/send.log"
lines=0
for n in 1 2 3; do
  out="$(counted tick dark_tick LAUNCH_ID=c-50$n)"
  lines=$(( lines + $(grep -c "ask ${D1:0:8}: no reply from sat" <<<"$out") ))
done
[[ "$(grep -c ' dark-pin SPAWN_BOX=sat$' "$T/launch.log")" == 3 && "$(dark_placed "$D2" "$D3" "$D4")" == 3 ]] &&
  pass "12d. three silent launches of a pinned row: the three rows behind it are placed" ||
  fail "12d. placed $(dark_placed "$D2" "$D3" "$D4") of 3 behind it: $(cat "$T/launch.log")"
[[ "$(jq -r .state <<<"$(hubrow "$D1")")" == queued && "$(jq -r .position <<<"$(listrow "$D1")")" == 1 && "$lines" == 3 ]] &&
  grep -q "^$D1"$'\t'".*no reply from sat" "$T/pc/spool/asks/.place.wait" &&
  pass "12d. the pinned row stays queued at position 1, one log line a tick, its reason in .place.wait" ||
  fail "12d. pinned row: $(hubrow "$D1") lines=$lines"
! grep -q "${D1:0:8}" "$T/send.log" && pass "12d. a dark box sends the holder no failure blocker per tick" || fail "12d. blocker: $(sends)"
# SPL-10288: a tick runs none of the side jobs no case here looks at
side="$(grep -xE 'lanes|spool .*|sleep 0\.2' "$T/tick.n" | sort | uniq -c | tr '\n' ';')" n="$(grep -c . "$T/tick.n")"
[[ -z "$side" ]] && (( n > 100 )) && pass "0. a tick reads no live share, takes no sample of the real box and polls its launcher stub without the 0.2 s wait" ||
  fail "0. side jobs in a tick of $n processes: $side"
dark_row "$D5" dark-behind; dark_row "$D6" hand-sat-dark-seat-reviewer
printf '2026-01-15T12:00Z\t%s\t%s\tc-001@box-desk\n' "$D6" "$(sed -n 's/^SPL_SPAWN_REVIEW_SEAT_GO=//p' "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh")" >>"$T/pc/spool/asks/bypass.tsv"
out="$(dark_tick "LAUNCH_DARK_SLUG=dark-pin dark-seat-reviewer" LAUNCH_ID=c-504)"
# the seat is a feature + bypass on the hub (SPL-5638): taken as the flagged head, held first
grep -q "hold: ask ${D6:0:8}: no reply from sat" <<<"$out" && ! grep -q "band pick: ask ${D6:0:8}" <<<"$out" &&
  [[ "$(jq -r '"\(.state) \(.class) \(.flag)"' <<<"$(hubrow "$D6")")" == "queued feature bypass" && "$(dark_placed "$D5")" == 1 ]] &&
  pass "12d. a review seat taken ahead of the bands, its box silent: the next row is placed in the same tick" ||
  fail "12d. seat pick: $out | $(hubrow "$D5")"
sed -i "/$D6/d" "$T/pc/spool/asks/bypass.tsv"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D6" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=8 "LAUNCH_ERR=spawn-window: the spawn on SPAWN_BOX=sat did not start (spawn-remote exit 4)")"
[[ ! -e "$T/pc/spool/asks/.place.last" ]] && grep -q "the launch of claude:dark-pin failed (exit 8)" <<<"$out" && grep -q "ask ${D1:0:8} (claude:dark-pin) failed" "$T/send.log" &&
  pass "12d. CONTROL: a box that refused (remote exit 4) still fails, the holder told; nothing was started, so no gap (SPL-9542)" ||
  fail "12d. control: $out | $(sends)"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

# 12e. SPL-5143, R7 W1/W2/N1: a box that gave no reply is tried once per
# SPAWN_PLACE_DARK_RETRY_MIN and its rows leave the line meanwhile, so they
# use none of a tick's SPAWN_PLACE_HOLD_TRIES. A row dark for
# SPAWN_PLACE_DARK_ALARM_MIN gets one blocker; its wait line keeps the start.
rm -f "$T/pc/spool/asks/.place.dark"
E0=e0e0e0e0-0000-4000-8000-00000000000; E1=e8e8e8e8-0000-4000-8000-00000000000; E7=e7e7e7e7-0000-4000-8000-00000000000
DF="$T/pc/spool/asks/.place.dark"
for n in 1 2 3 4 5 6; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/dk$n.md"; done
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
dk_clean
for n in 1 2 3 4 5; do dark_row "${E0}$n" "hand-sat-dk$n"; done; dark_row "${E0}6" dk6
out="$(dk_tick LAUNCH_ID=c-510)"
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=sat$' "$T/launch.log")" == 1 && "$(dark_placed "${E0}6")" == 1 ]] &&
  pass "12e. five rows on one silent box: one launch tried, the row behind them placed in the same tick" ||
  fail "12e. one box: placed $(dark_placed "${E0}6"): $(cat "$T/launch.log")"
[[ "$(jq -r .state <<<"$(hubrow "${E0}1")")" == queued && "$(jq -r .state <<<"$(hubrow "${E0}5")")" == queued ]] &&
  pass "12e. the rows pinned to the silent box stay queued" || fail "12e. rows: $(hubrow "${E0}1")"
: >"$T/launch.log"; dark_row "${E1}1" dk6
out="$(dk_tick LAUNCH_ID=c-511)"
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=' "$T/launch.log")" == 0 && "$(dark_placed "${E1}1")" == 1 && "$(grep -c "ask ${E0:0:8}" <<<"$out")" -ge 1 ]] &&
  grep -q "^${E0}1"$'\t'".*no reply from sat since " "$T/pc/spool/asks/.place.wait" &&
  pass "12e. inside the retry window the silent box costs no launch, the wait line carries its start" ||
  fail "12e. window: $out | $(cat "$T/launch.log")"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 3 * 3600 ))" '{ $3 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
: >"$T/send.log"; dark_row "${E1}2" dk6; dk_tick LAUNCH_ID=c-512 >/dev/null
first="$(grep -c "${E0:0:8}" "$T/send.log")"
dark_row "${E1}3" dk6; dk_tick LAUNCH_ID=c-513 >/dev/null
[[ "$first" -ge 1 && "$(grep -c "${E0:0:8}" "$T/send.log")" == "$first" ]] && grep -q 'no reply' "$T/send.log" &&
  pass "12e. a row dark past the alarm mark tells the holder once, not per tick" ||
  fail "12e. alarm: first=$first $(sends)"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 31 * 60 ))" '{ $4 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
: >"$T/launch.log"; dark_row "${E1}4" dk6; dk_tick LAUNCH_ID=c-514 >/dev/null
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=sat$' "$T/launch.log")" == 1 && "$(dark_placed "${E1}4")" == 1 ]] &&
  pass "12e. the retry window over: one row of the box is tried again, one only" ||
  fail "12e. retry: $(cat "$T/launch.log")"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 31 * 60 ))" '{ $4 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 LAUNCH_DARK_SLUG= LAUNCH_ID=c-515 >/dev/null
[[ "$(grep -c $'\tsat\t' "$DF")" == 0 ]] && pass "12e. a launch that starts on the box clears its dark state" || fail "12e. clear: $(cat "$DF")"
dk_clean
for n in 1 2 3 4 5; do dark_row "${E7}$n" "hand-bx$n-dk$n"; done; dark_row "${E7}6" dk6
dk_tick LAUNCH_ID=c-516 >/dev/null; dk_tick LAUNCH_ID=c-517 >/dev/null
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=' "$T/launch.log")" == 5 && "$(dark_placed "${E7}6")" == 1 ]] &&
  pass "12e. five silent boxes: five tries once, the next tick places the row behind them" ||
  fail "12e. five boxes: $(cat "$T/launch.log")"
dk_clean
# N1: the placer matches spawn-window's own line, so the real text is pinned
grep -qF 'did not start (spawn-remote exit ${rc})" >&2; exit 8' "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" &&
  grep -qF "'did not start (spawn-remote exit 5)\$'" "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" &&
  pass "12e. spawn-window's pinned exit 8 line is the text the placer matches" ||
  fail "12e. the launcher's line and the placer's match differ"

# 12f. SPL-5397 (a-494, 2026-11-10 16:30Z: an agy review seat started on
# a box without agy): spawn-window's REFUSED for a vendor CLI the box lacks
# (exit 13) HOLDS like its HOLD: the row stays queued, the reason in
# .place.wait, no blocker, no gap slot, the next row placed in the same tick;
# a pinned slug the same. CONTROL: another exit 13 (no REFUSED line) still
# fails as before, the holder told.
N1=5f5f5f5f-0000-4000-8000-000000000001; N2=5e5e5e5e-0000-4000-8000-000000000002; N3=5d5d5d5d-0000-4000-8000-000000000003
for n in 1 2; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/nc$n.md"; done
dk_clean
dark_row "$N1" nc1; dark_row "$N2" hand-sat-nc2; dark_row "$N3" dk6; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= "LAUNCH_NOCLI_SLUG=nc1 nc2" LAUNCH_ID=c-520)"
out="$out"$'\n'"$(dark_tick LAUNCH_DARK_SLUG= "LAUNCH_NOCLI_SLUG=nc1 nc2" LAUNCH_ID=c-521)"
[[ "$(jq -r .state <<<"$(hubrow "$N1")")" == queued && "$(jq -r .state <<<"$(hubrow "$N2")")" == queued && "$(dark_placed "$N3")" == 1 ]] &&
  grep -q "hold: ask ${N1:0:8}: no box to start claude on: the lane would start here and this box has no claude CLI for the agent user (measured there: grok,mistral); it stays queued" <<<"$out" &&
  pass "12f. the launcher refuses for a missing CLI: the row stays queued, held, the row behind it placed in the same tick" ||
  fail "12f. no-CLI refusal: $out | $(hubrow "$N1") | $(hubrow "$N3")"
grep -qE "^$N1"$'\t'"[0-9]+"$'\t'"no box to start claude on: the lane would start here" "$T/pc/spool/asks/.place.wait" &&
  grep -qE "^$N2"$'\t'"[0-9]+"$'\t'"no box to start claude on: the lane would start here" "$T/pc/spool/asks/.place.wait" &&
  [[ "$(jq -r .state <<<"$(hubrow "$N2")")" == queued ]] &&
  grep -q ' nc2 SPAWN_BOX=sat$' "$T/launch.log" &&
  pass "12f. its reason is in .place.wait; a slug pinned to such a box holds the same way" ||
  fail "12f. wait: $(cat "$T/pc/spool/asks/.place.wait") | $(cat "$T/launch.log")"
! grep -q "failed" "$T/send.log" && ! grep -q "failed (exit 13)" <<<"$out" &&
  pass "12f. no failure blocker to the holder, no 'failed' line" || fail "12f. blocker: $(sends)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=13 "LAUNCH_ERR=spawn-window: some other exit 13")"
grep -q "the launch of claude:nc1 failed (exit 13)" <<<"$out" && grep -q "ask ${N1:0:8} (claude:nc1) failed" "$T/send.log" &&
  pass "12f. CONTROL: an exit 13 without the REFUSED line still fails, the holder told" || fail "12f. control: $out | $(sends)"
dk_clean
grep -qF 'echo "spawn-window: REFUSED ${TITLE} (${KIND}) on $1: $2 (measured there: ${SW_CLIS:-none}); nothing was spawned" >&2' \
  "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" &&
  grep -qF "s/^spawn-window: REFUSED [^:]*: //p" "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" &&
  pass "12f. spawn-window's REFUSED line is the text the placer matches" ||
  fail "12f. the launcher's REFUSED line and the placer's match differ"

# 12g. SPL-5470 (ask 2d10de53, 2026-11-13 06:23Z: its box answered o-805@<box>, the
# placer logged "failed (exit 0)" and re-queued it): a codex seat id closes the
# ask as placed. A launch that exits 0 with no id the placer can read is held,
# acked, with one WARN and one blocker naming its output: no "failed" line, no
# retry past SPAWN_PLACE_LOCK_MIN, the row behind it placed; do_spl_spawn_placed
# closes it. CONTROL: a non-zero exit with no id still fails and re-queues.
O1=5c5c5c5c-0000-4000-8000-000000000001; O2=5b5b5b5b-0000-4000-8000-000000000002; O3=5a5a5a5a-0000-4000-8000-000000000003; O4=59595959-0000-4000-8000-000000000004
for n in 1 2 3; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx$n.md"; done
dk_clean
dark_row "$O1" cx1
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=o-805@sat)"
[[ "$(jq -r .reason <<<"$(hubrow "$O1")")" == "placed: o-805@sat" ]] && ! grep -q "failed (exit 0)" <<<"$out" && ! grep -q "(claude:cx1) failed" "$T/send.log" &&
  pass "12g. the launcher prints a codex seat (o-805@sat), exit 0: the ask closes placed by o-805@sat, no failure blocker" ||
  fail "12g. codex id: $out | $(hubrow "$O1") | $(sends)"
dk_clean
dark_row "$O2" cx2; dark_row "$O3" cx3
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=started)"
[[ "$(jq -r .state <<<"$(hubrow "$O2")")" == acked ]] && ! grep -q "failed (exit 0)" <<<"$out" &&
  grep -q "WARN ask ${O2:0:8}: the launch of claude:cx2 exited 0 but printed no agent id; held, not retried, until it is recorded. Output: .*started %42" <<<"$out" &&
  grep -q "ask ${O2:0:8} (claude:cx2) exited 0 with no agent id read.*ASK_ID=${O2:0:8} PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed" "$T/send.log" &&
  pass "12g. exit 0 and no id read: the ask stays acked, one WARN with the output, one blocker with the record command" ||
  fail "12g. unread: $out | $(hubrow "$O2") | $(sends)"
: >"$T/launch.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=c-530 HUB_SKEW=$((31 * 60)))"
[[ "$(jq -r .state <<<"$(hubrow "$O2")")" == acked && "$(dark_placed "$O3")" == 1 ]] && ! grep -q " cx2$" "$T/launch.log" &&
  ! grep -q "ask ${O2:0:8} was not placed within" <<<"$out" &&
  pass "12g. past SPAWN_PLACE_LOCK_MIN it is not put back in line or launched again; the row behind it is placed" ||
  fail "12g. no retry: $out | $(hubrow "$O2") | $(cat "$T/launch.log")"
on pc do_spl_spawn_placed ASK_ID="${O2:0:8}" PLACED_AS=o-806@sat >/dev/null 2>&1
[[ "$(jq -r .reason <<<"$(hubrow "$O2")")" == "placed: o-806@sat" ]] &&
  pass "12g. do_spl_spawn_placed records the held ask" || fail "12g. record: $(hubrow "$O2")"
dk_clean
dark_row "$O4" cx1
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=3)"
[[ "$(jq -r .state <<<"$(hubrow "$O4")")" == queued ]] && grep -q "the launch of claude:cx1 failed (exit 3): back in line" <<<"$out" &&
  pass "12g. CONTROL: a non-zero exit with no id still fails and goes back in line" || fail "12g. control: $out | $(hubrow "$O4")"
dk_clean
# SPL-7233: the placer hands the launcher the ask it holds (SPAWN_ASK_ID, the
# hub claim of spawn-window.sh), and a launcher refusal because another placer
# holds or placed it (exit 16) is not put back in line and sends no blocker.
# CONTROL: the exit 3 above went back in line.
O16=58585858-0000-4000-8000-000000000016
printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx16.md"
dark_row "$O16" cx16
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=16 "LAUNCH_ERR=spawn-window: REFUSED cx16: ask ${O16:0:8} is already being placed by c-001@sat: not starting a second seat (hub claim, SPL-7233); nothing was spawned")"
[[ "$(jq -r .state <<<"$(hubrow "$O16")")" == acked ]] && grep -qxF "cx16 SPAWN_ASK_ID=$O16" "$T/launch.log.ask" &&
  grep -q "ask ${O16:0:8}: not launched, ask ${O16:0:8} is already being placed by c-001@sat" <<<"$out" && ! grep -q "launch of claude:cx16 failed" <<<"$out" &&
  pass "12g. SPL-7233: the launcher gets SPAWN_ASK_ID; its exit 16 (another placer) is not put back in line" ||
  fail "12g. SPL-7233: $out | $(hubrow "$O16") | $(cat "$T/launch.log.ask" 2>/dev/null)"
dk_clean
printf '# R7 reviewer of SPL-5304\nAuthor: o-208@sat (codex)\nAlso names c-989.\n' >"$T/briefs/cx-reviewer.md"
out="$(on pc "spl_spawn_place_authors '$T/briefs/cx-reviewer.md'" 2>&1)"
[[ "$out" == "codex"$'\t'"o-208" ]] &&
  pass "12g. a review brief with 'Author: o-208@sat': its author is the codex lane o-208, from the Author: line alone" ||
  fail "12g. authors: [$out]"

# 12h. SPL-5576: the 40-window ceiling count (spl_spawn_place_windows) counts a
# codex window (o-NNN), tagged or not. CONTROL: a non-agent letter (x-123) and a
# plain shell window are not counted.
mkdir -p "$T/tmux12h"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "c-100 fix x" "boxa: o-805 codex seat" "o-806" "g-012 y" "AGY-3 z" "x-123 not an agent" "bash"\n' >"$T/tmux12h/tmux"
chmod +x "$T/tmux12h/tmux"
out="$(on pc spl_spawn_place_windows SPAWN_PLACE_WINDOWS_CMD= PATH="$T/tmux12h:$PATH" 2>&1)"
[[ "$out" == 5 ]] && pass "12h. the ceiling count reads 5 windows: c-100, both codex o-805 (tagged) and o-806, g-012, AGY-3; not x-123 or bash" ||
  fail "12h. window count: [$out], want 5"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
