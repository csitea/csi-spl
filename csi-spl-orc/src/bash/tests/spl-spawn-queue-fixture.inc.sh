#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared fixture of spl-spawn-queue.tst.sh and spl-spawn-queue-holds.tst.sh, its
# second half (SPL-10288): the hub, send, launch and pick stubs, `on` (one action
# of a machine in the sandbox), line_up, and the helpers cases of both files call.
# Source it after set -uo pipefail, with TEST_DIR set. Not a test itself.
#------------------------------------------------------------------------------
# shellcheck disable=SC2034  # read by the two tests
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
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
        if os.environ.get("HUB_UNLINKED"): print("hub refused: ask_unlinked (409): not queued: the hub holds no discussion %s: name a live one" % r["discussion"], file=sys.stderr); sys.exit(1)
        if os.environ.get("HUB_ARCHIVED") and r["discussion"] == os.environ["HUB_ARCHIVED"]:  # parked, said in this answer only
            r["state"] = "paused"; save(); positions(); o = out(r)
            o["parked"] = "its discussion %s is archived: parked until it is unarchived" % r["discussion"]
            print(json.dumps({"fleet": kv["fleet"], "created": False, "asks": [o]})); sys.exit(0)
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
# SPAWN_PLACE_LOAD_CMD: no lane map, as the real one (a whole ./run) answers here with no tenant.
menv() {
  local m="$1" box=box-desk; [[ "$m" == sat ]] && box=sat
  printf '%s\n' "SPOOL_ROOT=$T/$m/spool" "SPOOL_BOX_ENV=$T/$m/spool/box.env" "SPOOL_DESK_BOX=$box" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "ASKS_OWNER_CMD=$T/bin/owner" "OWNER_LOG=$T/owner.log" "ASKS_MAX_RAISES=4" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_PLACE_LOAD_CMD=true" "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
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
# line_up: the put ask ID in line as the real enqueue on pc leaves it (case 0), by one process.
# For the cases about the placer: the brief is valid, names topic ...3170, and its vendor stays.
line_up() {  # ID CLASS PLACEMENT
  HUB_DIR="$T/hub" SPOOL_ROOT="$T/pc/spool" SEND_LOG="$T/send.log" "$T/bin/hub" ask line --fleet main --id "$1" --class "$2" --placement "$3"
}
A1=a1a1a1a1-0000-4000-8000-000000000001
A2=a2a2a2a2-0000-4000-8000-000000000002
A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004
OWNER_TOPIC=c9beaa77-1111-4222-8333-444455556666

# what both halves call, moved here as it was
shims="$T/shims"; mkdir -p "$shims"
for c in jq yq git python3 grep sed awk cat date dirname spool tmux; do
  real="$(command -v "$c")" || real=false  # no spool or tmux on a CI runner: counted all the same
  printf '#!/bin/sh\necho %s >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$shims/$c"; chmod +x "$shims/$c"
done
counted() { : >"$T/$1.n"; SHIM_LOG="$T/$1.n" PATH="$shims:$PATH" "${@:2}"; }  # NAME CMD...: its processes, one per line in NAME.n
Z1=c0c0c0c0-0000-4000-8000-000000010288
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
WDM="$T/pc/spool/c-001/archive"; mkdir -p "$WDM" "$T/pc/spool/dispatch/vendor-probe"
wdmsg() {  # ID BOX RESET-EPOCH TS-EPOCH
  jq -n --arg b "WATCHDOG (093 S2 kind=limit): $1 is on its usage limit until $(date -u -d "@$3" +%FT%TZ): pane: Individual quota reached, Resets in 155h41m53s.. Harness agy, OS user <HARNESS_USER>, box $2, pane %1389. No restart: a restart hits the same limit." \
    --arg ts "$(date -u -d "@$4" +%FT%TZ)" '{v: 1, msg_id: "330da055-6a5e-48a2-b6da-6b6414f73e1a", from: "c-001@\($b | capture("box (?<x>[a-z-]+),").x)", to: "c-001", kind: "blocker", task_id: "wd-x", ts: $ts, body: $b, files: []}' \
    >"$WDM/$(date -u -d "@$4" +%Y%m%dT%H%M%SZ)--c-001@$2--watchdog-093-s2-kind-limit-$1-330da055.json"
}
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${LOAD_JSON:-}"\n' >"$T/bin/load"; chmod +x "$T/bin/load"
load() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":%s,"src":"%s"}]}' "$1" "${2:-box}"; }
AS="$T/asks-seat.log"; printf '#!/usr/bin/env bash\ncat >>"%s"; echo seat-alert-1\n' "$AS" >"$T/bin/alert"; chmod +x "$T/bin/alert"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/alert-no"; printf '#!/usr/bin/env bash\nexit 11\n' >"$T/bin/send-no"; chmod +x "$T/bin/alert-no" "$T/bin/send-no"
Q40="$T/pc/spool/asks"
seat_clear() {  # no other queued row in the way, no alarm or wait state
  jq 'map(if .state == "queued" or .state == "acked" then .state = "done" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
  rm -f "$Q40/.place.seat-alarm" "$Q40/.place.seat-alarm.last" "$Q40/.place.seat-held" "$Q40/.place.wait" "$Q40/.place.last" "$AS" "$T/send.log" "$T/launch.log.seat"
  N40=$((N40 + 1))  # the stub takes an ask id once: each case its own
  K1="$(printf '40%06d-0000-4000-8000-000000000001' "$N40")"; K2="$(printf '40%06d-0000-4000-8000-000000000002' "$N40")"; K3="$(printf '40%06d-0000-4000-8000-000000000003' "$N40")"
}
tick40() { on pc do_spl_spawn_place ASKS_ALERT_CMD="$T/bin/alert" LANES='[]' "$@" 2>&1; }
N40=0
cat >"$T/bin/pick-fall" <<'STUB'
#!/usr/bin/env bash
o="${BOX_PICK_OVERFLOW:-200}" k="${BOX_PICK_KIND:-}" nc=""
[ "$k" != agy ] || [ "${TNK_AGY:-1}" = 1 ] || nc="  no agy CLI"
echo "BOX sat  load5 47.4  cpus 16  ${SAT_PCT:-296}%  full  band 50..90 (box)${SAT_FLAG:-}"
echo "BOX box-b  load5 37.9  cpus 16  237%  full  band 50..90 (box)$nc"
if [ -z "$nc" ] && [ $((237 * 100)) -lt $((90 * o)) ]; then echo "pick=box-b reason=box-b is the least past its band"
else echo "pick=hold reason=no box with a sample is below its overflow mark (${o}% of its high): queue the lane, spawn nothing"; fi
STUB
chmod +x "$T/bin/pick-fall"
fall_q() {  # ASK VENDOR SLUG MIN HEADING: brief SLUG, queued pinned as VENDOR:hand-sat-SLUG, MIN minutes ago, held since (SPL-10058)
  printf '%s\t%s\t%s\n' "$1" "$(( $(date +%s) - $4 * 60 ))" "$(date +%s)" >>"$Q40/.place.seat-held"
  printf '# Lane brief: %s\nClass: bug\n%s\n' "$5" "$ES" >"$T/briefs/$3.md"
  put "$1" c-002@box-desk "dispatch-$3" "SPAWN REQUEST hand-sat-$3"
  line_up "$1" bug "$2:hand-sat-$3"
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $4 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
tick41h() { : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-fall" SPAWN_PLACE_SEAT_OVERFLOW=300 SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON='{"hub":"ok","load":[]}' "$@"; }
classed_lanes() {  # ten lanes placed with a class, and two placed before the class existed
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
}
supply_done() { mkdir -p "$T/pc/spool/asks"; touch -d '+1 day' "$T/pc/spool/asks/.share.refactor.last" "$T/pc/spool/asks/.share.bug.last"; }
