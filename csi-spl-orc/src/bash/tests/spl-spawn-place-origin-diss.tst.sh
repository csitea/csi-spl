#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8128: the placer reads the brief's `Origin-Issue:` key on the
#          hub, as it reads its epic (SPL-2508). An alert lane enqueued 19:05Z
#          was placed 23:15Z, 41 min after the owner dismissed (diss) its
#          alert issue SPL-8092. The harness is spl-spawn-place-archived-
#          brief.tst.sh's (hub stub, launcher stub); the issue read
#          (LI_HUB_STATUS_CMD) answers $T/status.<KEY>, else wip.
#   1. a row whose Origin-Issue is diss is not launched: handed to the holder
#      once, the blocker names the brief, the key and its status
#      RED CONTROL: origin/master before SPL-8128 launches it
#   2. a done Origin-Issue: the same
#      RED CONTROL: origin/master before SPL-8128 launches it
#   3. CONTROL: an open (wip) Origin-Issue is placed
#   4. CONTROL: a brief with no Origin-Issue: line is placed, and a heading's
#      "review of <KEY>" of a diss key is no origin here
#   5. a hub that does not answer for the origin places as before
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
mkdir -p "$T/bin" "$T/hub" "$T/briefs"
export SPOOL_TEST=1
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"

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
OPEN = ("open", "acked", "queued")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
def rank(r): return 1 if r.get("flag") and r.get("class") != "ci" else RANK.get(r.get("class", ""), 5)
# rdb 0241 + spec 150 B9: the discussion's priority (HUB_PRIOS, {uuid: 1..5}), 3 without one, ranks first
def prio(r): return json.loads(os.environ.get("HUB_PRIOS") or "{}").get(r.get("discussion") or "", 3)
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
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": ${LANES:-[]}}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncat "$BURN_JSON" 2>/dev/null\n' >"$T/bin/burn"; chmod +x "$T/bin/burn"; mkdir -p "$T/burn"
# the launcher stub: one line per launch, prints "<ID> <PANE>"
cat >"$T/bin/launch" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$LAUNCH_LOG"
echo "${LAUNCH_ID:-c-281} %42"
STUB
chmod +x "$T/bin/launch"
# the archive read (`spool lane --archived --topic <t>`): archived for a topic
# one of ARCHIVED's prefixes starts (or that starts one of them);
# ARCHIVED_FAIL=1 = a hub that does not answer; every read is logged
cat >"$T/bin/archived" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$ARCH_LOG"
[ "${ARCHIVED_FAIL:-0}" = 1 ] && { echo "hub: 503"; exit 1; }
for p in ${ARCHIVED:-}; do
  case "$1" in "$p"*) ;; *) case "$p" in "$1"*) ;; *) continue ;; esac ;; esac
  echo "{\"fleet\":\"main\",\"lanes\":[],\"topic\":\"$1\",\"topic_archived_at\":\"2026-11-26T18:51:56Z\"}"
  exit 0
done
echo '{"fleet":"main","lanes":[]}'
STUB
chmod +x "$T/bin/archived"
# the pause read (spec 179 row B2, `spool lane --paused --topic <t>`): paused
# for a topic one of PAUSED's prefixes starts (or that starts one of them),
# PAUSED_FAIL=1 = an older binary's flag error, PAUSED_FAIL_ON=<prefix> = a
# hub that does not answer for that topic; every read is logged
cat >"$T/bin/paused" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$PAUSED_LOG"
[ "${PAUSED_FAIL:-0}" = 1 ] && { echo "flag provided but not defined: -paused"; exit 2; }
case "$1" in "${PAUSED_FAIL_ON:-@none}"*) echo "hub: 503"; exit 1 ;; esac
for p in ${PAUSED:-}; do
  case "$1" in "$p"*) ;; *) case "$p" in "$1"*) ;; *) continue ;; esac ;; esac
  echo "{\"fleet\":\"main\",\"lanes\":[],\"topic\":\"$1\",\"topic_paused_at\":\"2026-11-30T08:00:00Z\",\"topic_paused_by\":\"HUM-10\",\"topic_pause_reason\":\"no need to stand by\"}"
  exit 0
done
echo '{"fleet":"main","lanes":[]}'
STUB
chmod +x "$T/bin/paused"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "${WINDOWS:-12}"\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
printf '#!/usr/bin/env bash\necho "pick=box-desk reason=below its low mark"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
# the issue read (do_spl_issue_status): $T/status.<KEY> ("silent" = a hub
# that does not answer), else wip; every read is logged
cat >"$T/bin/istatus" <<STUB
#!/usr/bin/env bash
echo "\$1" >>"$T/istatus.log"
st=\$(cat "$T/status.\$1" 2>/dev/null || echo wip)
[ "\$st" = silent ] && { echo "hub: 503"; exit 0; }
printf 'issue-status\t%s\t%s\n' "\$1" "\$st"
STUB
chmod +x "$T/bin/istatus"
mkdir -p "$T/pc/spool/c-001/inbox" "$T/pc/spool/dispatch"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/pc/spool/dispatch/lease.conf"

menv() {
  printf '%s\n' "SPOOL_ROOT=$T/pc/spool" "SPOOL_BOX_ENV=$T/pc/spool/box.env" "SPOOL_DESK_BOX=box-desk" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
    "SPAWN_SHARE_BANDS={\"refactor\": [20, 30], \"bug\": [20, 30], \"feature\": [40, 100]}" "RHYTHM_NOW=2026-01-15T12:00Z" \
    "TOKEN_BURN_STATE_DIR=$T/burn" "SPAWN_PLACE_BURN_CMD=$T/bin/burn" "BURN_JSON=$T/burn.json" \
    "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/archived" "ARCH_LOG=$T/arch.log" "SPAWN_PLACE_PAUSED_CMD=$T/bin/paused" "PAUSED_LOG=$T/paused.log" \
    "LI_HUB_STATUS_CMD=$T/bin/istatus" "SPAWN_GROUP_DIR=$T/groups"
}
on() {  # <action> [env...]
  local a="$1"; shift
  local -a e; mapfile -t e < <(menv)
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
state() { jq -r '.state' <<<"$(hubrow "$1")"; }
put() {  # ID TOPIC SUMMARY
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic "$2" --summary "$3" >/dev/null
}
brief() {  # SLUG [EXTRA LINE]
  printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\n%s\nbrief\n' "${2:-}" >"$T/briefs/$1.md"
}
enq() {  # ID SLUG [env...]
  local id="$1" slug="$2"; shift 2
  on do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=feature SPAWN_PLACE="claude:$slug" "$@"
}
tick() {  # [env...]
  rm -f "$T/pc/spool/asks/.place.last"
  on do_spl_spawn_place "$@"
}
waits() { cat "$T/pc/spool/asks/.place.wait" 2>/dev/null; }
hand() { grep -c "^c-001 c-001 blocker spawn-queue \*\*SPAWN QUEUE: place ask ${1:0:8} now\*\*" "$T/send.log" 2>/dev/null; }
placed() { [[ "$(jq -r .reason <<<"$(hubrow "$1")")" == "placed: $2@box-desk" ]]; }
one() {  # ID SLUG LAUNCH_ID: queue one row, run one tick
  put "$1" "dispatch-$2" "SPAWN REQUEST $2"
  enq "$1" "$2" >/dev/null 2>&1
  [[ "$(state "$1")" == queued ]] || fail "$2 setup: $(hubrow "$1")"
  : >"$T/launch.log"; : >"$T/send.log"
  out="$(tick LAUNCH_ID="$3" 2>&1)"
}
LIV=8ed88c16-d090-4a68-b035-b612350e3c4e   # a live topic
brief odiss "$(printf 'Origin-Issue: SPL-91\nTopic: %s' "$LIV")"
brief odone "$(printf '**Origin-Issue:** SPL-92\nTopic: %s' "$LIV")"
brief oopen "$(printf 'Origin-Issue: SPL-93\nTopic: %s' "$LIV")"
printf '# Brief: R7 review of SPL-91\nKind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: %s\nbrief\n' "$LIV" >"$T/briefs/nooriginreview.md"
brief osilent "$(printf 'Origin-Issue: SPL-94\nTopic: %s' "$LIV")"
echo diss >"$T/status.SPL-91"; echo "done" >"$T/status.SPL-92"; echo silent >"$T/status.SPL-94"
D1=81280001-0000-4000-8000-000000000001 D2=81280002-0000-4000-8000-000000000002
O1=81280003-0000-4000-8000-000000000003 N1=81280004-0000-4000-8000-000000000004
S1=81280005-0000-4000-8000-000000000005

# 1. a diss origin: handed, not launched --------------------------------------------
one "$D1" odiss c-811
[[ ! -s "$T/launch.log" && "$(hand "$D1")" == 1 ]] && ! placed "$D1" c-811 &&
  grep -qF "It needs you: brief $T/briefs/odiss.md names Origin-Issue SPL-91, but SPL-91 is diss on the hub" "$T/send.log" &&
  pass "1 a diss Origin-Issue: not launched, handed to the holder once with the key and its status" ||
  fail "1 diss origin: $out | $(hubrow "$D1") | $(cat "$T/launch.log") | $(cat "$T/send.log")"

# 2. a done origin (bold line): the same --------------------------------------------
one "$D2" odone c-812
[[ ! -s "$T/launch.log" && "$(hand "$D2")" == 1 ]] && ! placed "$D2" c-812 &&
  grep -qF "names Origin-Issue SPL-92, but SPL-92 is done on the hub" "$T/send.log" &&
  pass "2 a done **Origin-Issue:** not launched, handed to the holder once" ||
  fail "2 done origin: $out | $(hubrow "$D2") | $(cat "$T/launch.log") | $(cat "$T/send.log")"

# 3. CONTROL: an open origin is placed ------------------------------------------------
one "$O1" oopen c-813
placed "$O1" c-813 && grep -q ' oopen$' "$T/launch.log" && grep -q '^SPL-93$' "$T/istatus.log" &&
  pass "3 CONTROL: an open (wip) Origin-Issue is read and placed" || fail "3 open origin: $out | $(hubrow "$O1") | $(cat "$T/launch.log")"

# 4. CONTROL: no Origin-Issue: line (a heading "review of" a diss key) is placed -------
one "$N1" nooriginreview c-814
placed "$N1" c-814 && grep -q ' nooriginreview$' "$T/launch.log" &&
  pass "4 CONTROL: no Origin-Issue: line is placed; a heading's 'review of SPL-91' (diss) is no origin here" ||
  fail "4 no origin: $out | $(hubrow "$N1") | $(cat "$T/launch.log")"

# 5. a hub that does not answer places as before -------------------------------------
one "$S1" osilent c-815
placed "$S1" c-815 && grep -q ' osilent$' "$T/launch.log" &&
  pass "5 a hub that does not answer for the origin places as before" || fail "5 silent hub: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"

echo "spl-spawn-place-origin-diss: $fails failure(s)"
(( fails == 0 ))
