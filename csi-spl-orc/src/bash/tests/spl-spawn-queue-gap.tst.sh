#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lines 601-827 of spl-spawn-queue.tst.sh before its split (SPL-9086,
#          so no file costs over ~120 s), from: 5. the gap -----------------------------------------------------------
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
A1=a1a1a1a1-0000-4000-8000-000000000001
A2=a2a2a2a2-0000-4000-8000-000000000002
A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004
OWNER_TOPIC=c9beaa77-1111-4222-8333-444455556666

[[ -s "$T/hub/main.json" ]] || echo "[]" >"$T/hub/main.json"
# helper definitions copied from the sections before this part
# 1. enqueue --------------------------------------------------------------------
put "$A1" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST hub-pg-split"
put "$A2" c-002@sat dispatch-c9beaa77-x "SPAWN REQUEST gmail checkboxes"
out="$(on pc do_spl_spawn_enqueue ASK_ID="${A1:0:8}" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split 2>&1)"
r="$(hubrow "$A1")"
if [[ "$(jq -r .state <<<"$r")" == queued && "$(jq -r .placement <<<"$r")" == claude:hub-pg-split ]] &&
   grep -q "^c-001 c-002 note dispatch-c9beaa77 queued, position 1 of 1, placed when the box has room" "$T/send.log"; then
  pass "enqueue: queued with its placement; the sender is told 'position 1 of 1' on dispatch-<topic8>, never the owner topic"
else fail "enqueue: $out | $r | $(sends)"; fi
echo "brief text, no spec, no epic" >"$T/briefs/no-spec.md"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$A2" SPAWN_CLASS=bug SPAWN_PLACE=claude:no-spec 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A2")")" == open ]] &&
   grep -q "FATAL ask not queued: no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6): no spec folder named" <<<"$out"; then
  pass "enqueue: a placed brief with no spec and no epic is not queued, one FATAL line says what to add (control: hub-pg-split's brief names both and queued above)"
else fail "no-spec enqueue: $out | $(hubrow "$A2")"; fi
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$A2" SPAWN_CLASS=bug >/dev/null 2>&1
if grep -q "^c-001 c-002@sat note dispatch-c9beaa77-x queued, position 2 of 2," "$T/send.log"; then
  pass "enqueue: the second request is position 2 of 2, told on its own task, another box's sender as <ID>@<box>"
else fail "second enqueue: $(sends)"; fi
[[ "$(jq -r .state "$T/pc/spool/asks/$A1.json" 2>/dev/null)" == queued ]] &&
  pass "enqueue: the journal mirrors the queued row" || fail "journal: $(cat "$T/pc/spool/asks/$A1.json" 2>&1)"
if ! on pc do_spl_spawn_enqueue ASK_ID="$A2" SPAWN_CLASS=bug SPAWN_PLACE='claude:x;rm' >/dev/null 2>&1; then
  pass "enqueue: a placement that is not <vendor>:<slug> is refused"
else fail "a bad placement was taken"; fi

# SPL-5325: the placer's links check runs at the enqueue. A placed brief with
# no Topic: line, on an ask whose topic is a dispatch-<word> task, is refused
# at once with the placer's line; before, it queued and was refused only at the
# head (88af5bd4, 0135f355, 7cf29924 on 2026-11-11). CONTROLS: the same brief on
# a hub uuid or a dispatch-<topic8> ask, and a brief with a Topic: line on the
# dispatch-<word> ask, all queue. Each is closed again: the later cases count
# the queue.
printf '%s\n' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' >"$T/briefs/no-topic.md"
printf '%s\n' "$ES" >"$T/briefs/with-topic.md"
N1=b1b1b1b1-0000-4000-8000-000000005325; N2=b2b2b2b2-0000-4000-8000-000000005325
N3=b3b3b3b3-0000-4000-8000-000000005325; N4=b4b4b4b4-0000-4000-8000-000000005325
put "$N1" c-002@box-desk dispatch-prepush "SPAWN REQUEST prepush sig"
put "$N2" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST no-topic on a hub topic"
put "$N3" c-002@box-desk dispatch-c9beaa77 "SPAWN REQUEST no-topic on dispatch-<topic8>"
put "$N4" c-002@box-desk dispatch-prepush "SPAWN REQUEST with-topic on dispatch-<word>"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_PLACE=claude:no-topic 2>&1)"; rc=$?
if (( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$N1")")" == open ]] &&
   grep -q "FATAL ask not queued: lane refused, no discussion: the ask's topic 'dispatch-prepush' names no hub topic and brief $T/briefs/no-topic.md names none (add a 'Topic: <uuid>' line" <<<"$out"; then
  pass "SPL-5325: a brief with no Topic: on a dispatch-<word> ask is refused at the enqueue (rc $rc, no queue row), the placer's line"
else fail "SPL-5325 refuse: rc $rc | $out | $(hubrow "$N1")"; fi
for c in "$N2 no-topic hub-uuid" "$N3 no-topic dispatch-<topic8>" "$N4 with-topic Topic:-line"; do
  read -r n b what <<<"$c"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$n" SPAWN_CLASS=bug SPAWN_PLACE="claude:$b" 2>&1)"; rc=$?
  if (( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$n")")" == queued ]]; then
    pass "SPL-5325 control: $what ask is queued"
  else fail "SPL-5325 control $what: rc $rc | $out | $(hubrow "$n")"; fi
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$n" --by c-001@box-desk --reason test >/dev/null
done
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$N1" --by c-001@box-desk --reason test >/dev/null
: >"$T/send.log"

# SPL-8125: the acting agent is the caller's PROVEN id before LEASE_ORCH. A
# seat 3 action run as `sudo -u <user> ./run` has no ASK_BY and no
# SPOOL_AGENT_ID; it took LEASE_ORCH (c-001) and sent "queued, position" as
# seat 1, which spool-send.sh refuses since SPL-7850. The caller is read from
# a FAKE /proc (SPOOL_FROM_GUARD_PROC, the seam of send_caller_proof) and a
# tmux stub that names the pane's window. CONTROL: a cron job proves no id
# and keeps the fallback (c-001).
P8=$T/proc8125
mkp() {  # PID PPID COMM [CGROUP]
  mkdir -p "$P8/$1"; printf '%s\n' "$3" >"$P8/$1/comm"; printf 'Name:\t%s\nPPid:\t%s\n' "$3" "$2" >"$P8/$1/status"
  [[ -z "${4:-}" ]] || printf '%s\n' "$4" >"$P8/$1/cgroup"
}
mkp 99 1 'tmux: server'; mkp 4100 99 claude; mkp 4101 4100 sudo; mkp 4102 4101 bash
mkp 300 1 cron '0::/system.slice/cron.service'; mkp 301 300 sh '0::/system.slice/cron.service'; mkp 302 301 bash '0::/system.slice/cron.service'
mkdir -p "$T/tmux8125"
printf '#!/usr/bin/env bash\nprintf "4100\\tc-003@box-desk\\n"\n' >"$T/tmux8125/tmux"; chmod +x "$T/tmux8125/tmux"
S1=c1c1c1c1-0000-4000-8000-000000008125; S2=c2c2c2c2-0000-4000-8000-000000008125
put "$S1" c-002@box-desk dispatch-c9beaa77-s3 "SPAWN REQUEST seat 3 enqueue"
put "$S2" c-002@box-desk dispatch-c9beaa77-cr "SPAWN REQUEST cron enqueue"
: >"$T/send.log"
for c in "$S1 4102 c-003 seat-3 s3" "$S2 302 c-001 cron cr"; do
  read -r n pid want what tk <<<"$c"
  out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$n" SPAWN_CLASS=bug SPOOL_FROM_GUARD_PROC="$P8" SPOOL_FROM_GUARD_PID="$pid" \
    PATH="$T/tmux8125:$PATH" 2>&1)"; rc=$?
  if (( rc == 0 )) && grep -q "^$want c-002 note dispatch-c9beaa77-$tk queued, position" "$T/send.log"; then
    pass "SPL-8125: a $what caller with no ASK_BY and no SPOOL_AGENT_ID sends its 'queued, position' note as $want"
  else fail "SPL-8125 $what: rc $rc | $out | $(sends)"; fi
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$n" --by c-001@box-desk --reason test >/dev/null
done
: >"$T/send.log"

# 2. the asks tick never raises a queued ask (CONTROL: an open one) ---------------
put "$A3" c-002@box-desk dispatch-c9beaa77-y "an ordinary blocker"
: >"$T/send.log"
on pc do_spl_asks_tick HUB_SKEW=$((5 * 3600)) ASKS_RERAISE_MIN=15 ASKS_OWNER_MIN=60 >/dev/null 2>&1
on pc do_spl_asks_tick HUB_SKEW=$((6 * 3600)) ASKS_RERAISE_MIN=15 ASKS_OWNER_MIN=60 >/dev/null 2>&1
r1="$(hubrow "$A1")"; r3="$(hubrow "$A3")"
if [[ "$(jq -r .state <<<"$r1")" == queued && "$(jq -r .raised_n <<<"$r1")" == 0 && "$(jq -r '.e // ""' <<<"$r1")" == "" ]] &&
   ! grep -q "$A1\|${A1:0:8}" "$T/send.log" "$T/owner.log" 2>/dev/null; then
  pass "a queued ask 6 h old (past ASKS_OWNER_MIN and the re-raise time): 0 raises, 0 owner reminders, still queued"
else fail "the tick touched a queued ask: $r1 | $(sends) | $(cat "$T/owner.log" 2>/dev/null)"; fi
if (( $(jq -r .raised_n <<<"$r3") > 0 )) || [[ "$(jq -r '.e // ""' <<<"$r3")" != "" ]]; then
  pass "control: the same tick raised or escalated the open ask (raised_n $(jq -r .raised_n <<<"$r3"))"
else fail "control: the open ask was not raised either - the tick did not run: $r3"; fi
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$A3" --by c-001@box-desk --reason test >/dev/null

# 3. no room ---------------------------------------------------------------------
: >"$T/send.log"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place WINDOWS=40 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] && grep -q "hold: agent windows 40 >= the ceiling 40" <<<"$out"; then
  pass "ceiling full (40 windows): the head stays queued, nothing launched, the hold says why"
else fail "ceiling: $out | $(hubrow "$A1")"; fi
# 49d. SPL-8402 gap 4: the room hold writes "no room: <why>" to the head's .place.wait line,
# and the holds map carries it to the hub (RED on eb228b838: no line, hold_reason "")
grep -q "^$A1	[0-9]*	no room: agent windows 40 >= the ceiling 40$" "$T/pc/spool/asks/.place.wait" 2>/dev/null &&
  [[ "$(jq -r '.hold_reason // ""' <<<"$(hubrow "$A1")")" == "no room: agent windows 40 >= the ceiling 40" ]] &&
  pass "49d. gap 4: the room hold's why is the head's WAIT line and its hub hold_reason" ||
  fail "49d. gap 4 room line: $(cat "$T/pc/spool/asks/.place.wait" 2>&1) | $(hubrow "$A1")"
out="$(on pc do_spl_spawn_place PICK='hold reason=every box past its overflow mark' 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] && grep -q "load target says hold" <<<"$out" &&
  pass "the fleet load target says hold: the head stays queued" || fail "load hold: $out"
[[ "$(grep -c "^$A1	" "$T/pc/spool/asks/.place.wait" 2>/dev/null)" == 1 ]] &&
  grep -q "^$A1	[0-9]*	no room: the fleet load target says hold reason=every box past its overflow mark$" "$T/pc/spool/asks/.place.wait" &&
  pass "49d. gap 4: the next room hold replaces the line, one line per ask" || fail "49d. gap 4 load line: $(cat "$T/pc/spool/asks/.place.wait" 2>&1)"
out="$(on sat do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] &&
  pass "a machine that does not hold the orch role places nothing" || fail "non-holder: $out"

# 4. the ceiling frees: the head is placed ----------------------------------------
out="$(on pc do_spl_spawn_place WINDOWS=39 2>&1)"
r1="$(hubrow "$A1")"
if [[ "$(jq -r .state <<<"$r1")" == "done" && "$(jq -r .reason <<<"$r1")" == "placed: c-281@box-desk" ]] &&
   grep -q "^claude auto $T $T/briefs/hub-pg-split.md hub-pg-split$" "$T/launch.log" &&
   grep -q "^c-001 c-002 note dispatch-c9beaa77 placed: c-281@box-desk" "$T/send.log"; then
  pass "room (39/40): the head is launched with its brief, closed 'placed: c-281@box-desk', its sender told"
else fail "place: $out | $r1 | $(cat "$T/launch.log") | $(sends)"; fi
# spec 153 C6c: an ask whose topic is a full uuid launches with
# SPAWN_LANE_TOPIC=<uuid> (the twin, a dispatch-<topic8> alias, is the
# hand-sat-qto-gap launch below); master set none. Spec 153 3.12: a
# dispatch-<topic8> ask sets its 8 hex, which the hub resolves (the sathand-
# launch below); RED on 06c1fa804: it set none
grep -qx "hub-pg-split SPAWN_LANE_TOPIC=$OWNER_TOPIC" "$T/launch.log.env" &&
  pass "C6c: the ask's full-uuid topic is SPAWN_LANE_TOPIC in the launch env" || fail "C6c: $(cat "$T/launch.log.env" 2>&1)"
r2="$(listrow "$A2")"
[[ "$(jq -r .position <<<"$r2")" == 1 && "$(jq -r .queue_len <<<"$r2")" == 1 ]] &&
  pass "the next request moves up: position 1 of 1" || fail "shift: $r2"
! grep -q "	no room: " "$T/pc/spool/asks/.place.wait" 2>/dev/null &&
  pass "49d. gap 4: with room the tick drops every \"no room: \" line" || fail "49d. gap 4 room left: $(cat "$T/pc/spool/asks/.place.wait")"

# 5. the gap ---------------------------------------------------------------------
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A2")")" == queued ]] && grep -q "last placement started under 3 min ago (the floor)" <<<"$out" &&
  [[ "$(cat "$T/pc/spool/asks/.place.agent")" == c-281@box-desk ]] &&
  pass "the gap: under the 3 min floor the next placement waits; the launch named its lane in .place.agent" || fail "gap: $out"
# SDLC row 06: the gap ends at the floor once the placed lane's heartbeat
# progress_ts moved past the launch; else it holds to SPAWN_PLACE_GAP_MIN
GQ="$T/pc/spool/asks"; HB="$T/pc/spool/c-281"; mkdir -p "$HB"
gap() {  # MIN_AGO_LAUNCH [env...]: the room verdict, launch MIN_AGO_LAUNCH ago
  local ago="$1"; shift
  touch -d "@$(( $(date +%s) - ago * 60 ))" "$GQ/.place.last"
  # shellcheck disable=SC2016 # expanded in the child shell
  on pc 'spl_asks_init >/dev/null 2>&1; if why="$(spl_spawn_place_no_room)"; then echo "hold: $why"; else echo room; fi' SPAWN_PLACE_GAP_MIN=10 "$@" 2>&1
}
iso() { date -u -d "@$(( $(date +%s) - $1 * 60 ))" +%Y-%m-%dT%H:%M:%SZ; }
rm -f "$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and c-281@box-desk has no heartbeat or token-burn progress since" ]] &&
  pass "4 min after the launch, no heartbeat.json: holds to the ceiling" || fail "no heartbeat: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == room ]] && pass "4 min after the launch, progress_ts 1 min ago: the gap ends past the 3 min floor" || fail "heartbeat moved: $out"
out="$(gap 2)"
[[ "$out" == "hold: the last placement started under 3 min ago (the floor), its lane c-281@box-desk" ]] &&
  pass "2 min after the launch, progress_ts moved: the floor still holds (SPL-8608: the line names the placed lane)" || fail "floor: $out"
out="$(gap 4 PICK='hold reason=every box past its overflow mark')"
[[ "$out" == "hold: the fleet load target says hold reason=every box past its overflow mark" ]] &&
  pass "progress_ts moved but the load target says hold: it holds" || fail "load guard: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 6)" >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "progress_ts older than the launch: holds to the ceiling" || fail "old heartbeat: $out"
echo 'not json' >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "an unreadable heartbeat.json: holds to the ceiling" || fail "unreadable: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$HB/heartbeat.json"
touch -d "@$(( $(date +%s) - 300 ))" "$GQ/.place.agent"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] &&
  pass "a .place.agent older than the launch (the launch failed): holds to the ceiling" || fail "stale agent: $out"
rm -f "$HB/heartbeat.json"
# SPL-3574: an agy lane writes no heartbeat.json, and a lane on another box
# has none here; both show progress by token burn. Here: a metered bucket of
# the collector's buckets.tsv (id vendor model minute in out cr cw met dirty);
# another box: the hub's fleet-tokens by_agent row of <box, id>.
burn() { printf '%s\tagy\tgemini\t%s\t%s\t0\t0\t0\t%s\t0\n' "$1" "$(( ($(date +%s) - $2 * 60) / 60 * 60 ))" "$3" "$4" >"$T/burn/buckets.tsv"; }
echo a-295@box-desk >"$GQ/.place.agent"
burn a-295 1 0 0
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and a-295@box-desk has no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: an agy lane here whose pane is only alive (an unmetered sample): holds to the ceiling" || fail "agy unmetered: $out"
burn a-295 1 1200 1
out="$(gap 4)"
[[ "$out" == room ]] && pass "SPL-3574: an agy lane here, no heartbeat.json, metered token burn 1 min ago: the gap ends past the floor" || fail "agy burn: $out"
burn a-295 6 1200 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: token burn only before the launch: holds" || fail "agy old burn: $out"
burn a-296 1 1200 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: another lane's token burn: holds" || fail "agy other id: $out"
rm -f "$T/burn/buckets.tsv"
echo a-394@sat >"$GQ/.place.agent"
hubburn() { jq -n --arg a "$1" --arg b "$2" --argjson m "$3" --arg t "$(iso "$4")" '{by_agent: [{agent_id: $a, box: $b, vendor: "agy", is_metered: $m, last_active: $t}]}' >"$T/burn.json"; }
rm -f "$T/burn.json"
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and a-394@sat has no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: a lane on another box, the hub has no token burn of it: holds to the ceiling" || fail "remote none: $out"
hubburn a-394 sat true 1
out="$(gap 4)"
[[ "$out" == room ]] && pass "SPL-3574: a lane on another box with metered token burn on the hub 1 min ago: the gap ends past the floor" || fail "remote burn: $out"
mkdir -p "$T/pc/spool/a-394"; printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$T/pc/spool/a-394/heartbeat.json"
hubburn a-394 sat false 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: a remote lane's pane only alive on the hub (unmetered), a same-id heartbeat here ignored: holds" || fail "remote unmetered: $out"
rm -rf "$T/pc/spool/a-394"
hubburn a-394 box-desk true 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: the same id burning on another box: holds" || fail "remote other box: $out"
hubburn a-394 sat true 6
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: the remote lane's last metered minute is before the launch: holds" || fail "remote old: $out"
# SPL-8608: a remote grok lane counts its tokens only when a turn ends
# (usage.json), and a first turn ran past the 10 min cap (g-544, deb box,
# 2026-12-19: 20:40:19Z -> 20:50:29Z), so its box sends an unmetered grok
# sample for each minute with a model answer. Counting style, one tick a
# minute after the launch (minutes 0..11): the held minutes, then the first
# free one. RED on origin/master: the grok lane with answers held 10 minutes.
gapcount() {  # prints "<held minutes> <first free minute>" over minutes 0..11
  local m held=0 free=-1 o
  for m in 0 1 2 3 4 5 6 7 8 9 10 11; do
    o="$(gap "$m")"
    if [[ "$o" == hold:* ]]; then held=$((held + 1)); elif (( free < 0 )); then free=$m; fi
  done
  echo "$held $free"
}
echo g-394@sat >"$GQ/.place.agent"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "g-394", box: "sat", vendor: "grok", is_metered: false, last_active: $t}]}' >"$T/burn.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8608: a remote grok lane whose box sent its model answers (unmetered grok rows): held 3 minutes, free at the 3 min floor" ||
  fail "SPL-8608 remote grok answers: held/free $out"
out="$(gap 2)"
[[ "$out" == "hold: the last placement started under 3 min ago (the floor), its lane g-394@sat" ]] &&
  pass "SPL-8608: the floor still holds a remote grok lane with answers, and names it" || fail "SPL-8608 floor: $out"
rm -f "$T/burn.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: a remote grok lane with no row on the hub: held the full 10 minutes" ||
  fail "SPL-8608 remote grok none: held/free $out"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "a-394", box: "sat", vendor: "agy", is_metered: false, last_active: $t}]}' >"$T/burn.json"
echo a-394@sat >"$GQ/.place.agent"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: a remote agy lane whose pane is only alive (unmetered agy row): still held the full 10 minutes" ||
  fail "SPL-8608 remote agy alive: held/free $out"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "g-394", box: "box-desk", vendor: "grok", is_metered: false, last_active: $t}]}' >"$T/burn.json"
echo g-394@sat >"$GQ/.place.agent"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: the same grok id answering on another box: held the full 10 minutes" ||
  fail "SPL-8608 remote grok other box: held/free $out"
rm -f "$T/burn.json"; echo c-281@box-desk >"$GQ/.place.agent"
mkdir -p "$HB"; printf '{"progress_ts": "%s"}\n' "$(iso 0)" >"$HB/heartbeat.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8608: a local lane is unchanged: its heartbeat frees the gap at the 3 min floor" || fail "SPL-8608 local: held/free $out"
rm -f "$HB/heartbeat.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608: a local lane with no heartbeat is unchanged: held the full 10 minutes" || fail "SPL-8608 local none: held/free $out"
# SPL-8828: the owner's wait between spawns on a box (SPL-8696, poll
# 7e32770e: 2 min) is the cordon the orch sets on that box after each spawn
# there (<spool root>/dispatch/cordon/<box>, min=2). The 3 min floor held
# every remote placement past it: the far box measured 4 to 8 min between spawns.
# A cordon on the placed lane's box written since the launch, shorter than
# the floor, is the floor. RED on origin/master: "3 3".
CD="$T/pc/spool/dispatch/cordon"; mkdir -p "$CD"
cordon() {  # BOX MIN AT: written AT seconds after "now" (the launch at minute 0)
  printf 'until=%s at=%s by=c-001 min=%s\n' "$(( $(date +%s) + $2 * 60 ))" "$(date -u -d "@$(( $(date +%s) + $3 ))" +%FT%TZ)" "$2" >"$CD/$1"
}
echo c-394@sat >"$GQ/.place.agent"
jq -n --arg t "$(iso 0)" '{by_agent: [{agent_id: "c-394", box: "sat", vendor: "claude", is_metered: true, last_active: $t}]}' >"$T/burn.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a remote lane with progress, no cordon on its box: free at the 3 min floor" || fail "SPL-8828 no cordon: held/free $out"
cordon sat 2 0
out="$(gapcount)"
[[ "$out" == "2 2" ]] && pass "SPL-8828: its box cordoned 2 min at the launch (the owner's wait between spawns): free at 2 min, not the 3 min floor" ||
  fail "SPL-8828 2 min cordon: held/free $out"
out="$(gap 1)"
[[ "$out" == "hold: the last placement started under 2 min ago (the floor) of the cordon on sat, its lane c-394@sat" ]] &&
  pass "SPL-8828: the floor line names the cordon it follows" || fail "SPL-8828 floor line: $out"
cordon sat 2 -$(( 20 * 60 ))
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a cordon written long before the launch (an old one): the 3 min floor" || fail "SPL-8828 old cordon: held/free $out"
cordon sat 5 0
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a cordon longer than the floor does not lengthen the gap (the cordon holds its box itself)" || fail "SPL-8828 long cordon: held/free $out"
rm -f "$CD/sat"; cordon box-desk 2 0
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a 2 min cordon on another box than the placed lane's: the 3 min floor" || fail "SPL-8828 other box: held/free $out"
rm -f "$CD/box-desk"; cordon sat 2 0; rm -f "$T/burn.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8828 CONTROL: 2 min cordon, the lane shows no progress: still held to the 10 min cap" || fail "SPL-8828 cap: held/free $out"
rm -rf "$CD"; echo c-281@box-desk >"$GQ/.place.agent"
out="$(gap 11)"
[[ "$out" == room ]] && pass "11 min after the launch, no heartbeat: the ceiling ends the gap" || fail "ceiling: $out"
rm -rf "$HB"

# 6. no placement: handed to the holder, one at a time, the lock, placed by hand ------
: >"$T/send.log"
put "$A4" c-002@box-desk dispatch-c9beaa77-z "SPAWN REQUEST perf5"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$A4" SPAWN_CLASS=bug >/dev/null 2>&1
: >"$T/send.log"
out="$(on pc do_spl_spawn_place 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A2")")" == acked ]] &&
   grep -q "^c-001 c-001 blocker spawn-queue \*\*SPAWN QUEUE: place ask ${A2:0:8} now\*\*.*no placement was recorded.*PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed" "$T/send.log"; then
  pass "no placement: ONE blocker to the holder with the close command; the ask is placing"
else fail "hand: $out | $(sends)"; fi
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A4")")" == queued && "$(grep -c . "$T/send.log")" == 1 ]] && grep -q "ask ${A2:0:8} is with the holder" <<<"$out" &&
  pass "one at a time: while one is placing the next stays queued" || fail "one at a time: $out | $(sends)"
out="$(on pc do_spl_spawn_place HUB_SKEW=$((31 * 60)) 2>&1)"
r2="$(hubrow "$A2")"
if grep -q "not placed within 30 min: back in line" <<<"$out" && [[ "$(jq -r .state <<<"$r2")" == acked ]] &&
   [[ "$(grep -c "place ask ${A2:0:8} now" "$T/send.log")" == 2 ]]; then
  pass "SPAWN_PLACE_LOCK_MIN: a stalled placement goes back at position 1 and is handed again before the one behind it"
else fail "lock: $out | $r2 | $(sends)"; fi
: >"$T/send.log"
out="$(on pc do_spl_spawn_placed ASK_ID="${A2:0:8}" PLACED_AS=c-282@sat 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$A2")")" == "placed: c-282@sat" ]] && grep -q "^c-001 c-002@sat note dispatch-c9beaa77-x placed: c-282@sat" "$T/send.log" &&
  pass "do_spl_spawn_placed: done 'placed: c-282@sat', the sender told" || fail "placed: $out | $(sends)"
on pc do_spl_spawn_placed ASK_ID="${A2:0:8}" PLACED_AS=x >/dev/null 2>&1 && fail "a bad PLACED_AS was taken" ||
  pass "do_spl_spawn_placed refuses a PLACED_AS that is not <ID>@<box>"

# 7. the launcher's HOLD --------------------------------------------------------------
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A4" --by c-001@box-desk --placement claude:hub-pg-split >/dev/null
out="$(on pc do_spl_spawn_place LAUNCH_RC=10 "LAUNCH_ERR=spawn-window: HOLD auto: waiting: claude weekly >= 90% on box-a, box-b: queue the lane, spawn nothing. Queue it; nothing was spawned." 2>&1)"
r4="$(listrow "$A4")"
[[ "$(jq -r .state <<<"$r4")" == queued && "$(jq -r .position <<<"$r4")" == 1 ]] &&
  grep -q "launcher says HOLD (waiting: claude weekly >= 90% on box-a, box-b): back in line" <<<"$out" &&
  pass "spawn-window HOLD (exit 10): back in line at position 1, its reason logged" || fail "launcher hold: $out | $r4"

# 8. the queue view --------------------------------------------------------------------
out="$(on pc do_spl_spawn_queue 2>&1)"
grep -qE "^1/1 +3 +bug +${A4:0:8} +c-002@box-desk .*claude:hub-pg-split .*SPAWN REQUEST perf5" <<<"$out" &&
  pass "do_spl_spawn_queue: POS, PRIO, CLASS, ask, sender, placement and summary" || fail "queue view: $out"
grep -qE "^WAIT ${A4:0:8} waiting: claude weekly >= 90% on box-a, box-b \(as of [0-9]{2}:[0-9]{2}Z, held 0m ago\)$" <<<"$out" &&
  pass "do_spl_spawn_queue: the held ask shows why it waits and when that was read (SPL-2035, SPL-7096)" || fail "queue wait: $out"
# SPL-7096: a line written 200 min ago ("usage read 4m ago" then) is STALE
# with its read time and the file's age, never a live reading; the fresh one
# above reads as before. CONTROL: SPAWN_QUEUE_WAIT_STALE_MIN=300 -> not stale.
W7096="$T/pc/spool/asks/.place.wait"; cp "$W7096" "$W7096.keep"
AT7096=$(( $(date +%s) - 12000 ))
printf '%s\t%s\t%s\n' "$A4" "$AT7096" "no box to start claude on: [box-a 100% usage read 4m ago]" >"$W7096"
touch -d "@$AT7096" "$W7096"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 2>&1)"
grep -qxF "WAIT ${A4:0:8} STALE no box to start claude on: [box-a 100% usage read 4m ago] (as of $(date -u -d "@$AT7096" +%H:%MZ), 200m ago, past the 15m mark: not a live reading; .place.wait written 200m ago)" <<<"$out" &&
  pass "SPL-7096: a WAIT line held 200 min ago prints STALE with its read time and the file's age" || fail "stale wait: $out"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_WAIT_STALE_MIN=300 2>&1)"
grep -qE "^WAIT ${A4:0:8} no box to start claude on: .* \(as of [0-9]{2}:[0-9]{2}Z, held 200m ago\)$" <<<"$out" && ! grep -q STALE <<<"$out" &&
  pass "SPL-7096 control: under SPAWN_QUEUE_WAIT_STALE_MIN the same line is not stale" || fail "stale control: $out"
mv -f "$W7096.keep" "$W7096"
[[ "$(on pc do_spl_spawn_queue SPAWN_QUEUE_FORMAT=json 2>/dev/null | jq -r '.queue[0].position')" == 1 ]] &&
  pass "do_spl_spawn_queue json" || fail "queue json"
# SPL-7709: a row whose brief says `Blocker: <why>` shows <class>+blocker;
# CONTROL: the same row without the line shows its class alone (above)
cp "$T/briefs/hub-pg-split.md" "$T/briefs/hub-pg-split.md.keep"
sed '1a Blocker: SPL-7641 lane cap holds every lane' "$T/briefs/hub-pg-split.md.keep" >"$T/briefs/hub-pg-split.md"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 2>&1)"
grep -qE "^1/1 +3 +bug\+blocker +${A4:0:8} " <<<"$out" &&
  pass "SPL-7709: do_spl_spawn_queue shows a Blocker: row as bug+blocker" || fail "queue blocker: $out"
mv -f "$T/briefs/hub-pg-split.md.keep" "$T/briefs/hub-pg-split.md"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
