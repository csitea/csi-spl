#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 179 row B4 (5.2 rows 4-5): a paused discussion gets no new
#          lane and loses none of its queued ones. The hub is the stub of
#          spl-spawn-queue-fixture.inc.sh (`spool ask`, rdb 0180 positions); the pause
#          read (`spool lane --paused --topic`, row B2) is a stub that answers
#          paused for the topics in PAUSED (8-hex prefixes).
#   1. enqueue: an ask whose topic (dispatch-<topic8>), ASK_DISCUSSION or
#      SPAWN_PLACE brief Topic: line is paused is refused, one FATAL line
#      naming who paused it and since when, nothing queued (CONTROL: a live
#      topic queues); SPAWN_ALLOW_PAUSED_HOLD=1 queues it; a failed read
#      queues as before with one WARN
#   2. placer: a queued row of a paused topic is HELD, never declined: it
#      stays queued, nothing is launched for it, its .place.wait line names
#      the pause, and the live row behind it is placed in the same tick; one
#      pause read per topic per tick; the queue view prints its WAIT line,
#      and a row the placer has not judged yet gets one from the view's read;
#      a hub that does not answer ends the tick's reads at the first failure;
#      a topic read as paused before that failure stays held
#      RED CONTROL: spl_spawn_place_paused_hold dropped -> the paused row is
#      launched and the first check of case 2 fails
#   3. resume: the next tick places the held rows in their queue order, one
#      per tick, and their WAIT lines are gone
#   4. a row paused between the tick's hold read and its launch is re-read
#      in spl_spawn_place_take: held, not launched
#   5. work groups: no waiting row of a paused topic is fed (the group's
#      topic, or the row's brief); the rows behind it take the free slots
#   6. p24-02 (perf round 24 row 02, SPL-7100): the placer's hold pass over 40
#      rows and 41 topics makes at most 1 pause read (one --topics call) and
#      holds the same asks as the per-topic reads (RED CONTROL: 41 reads)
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
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-live"; chmod +x "$T/bin/archived-live"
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
# the epic read (do_spl_issue_status): every epic of the briefs is wip
cat >"$T/bin/istatus" <<'STUB'
#!/usr/bin/env bash
printf 'issue-status\t%s\twip\n' "$1"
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
    "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/archived-live" "SPAWN_PLACE_PAUSED_CMD=$T/bin/paused" "PAUSED_LOG=$T/paused.log" \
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
PA=aaaaaaaa-1790-4000-8000-000000000179   # the paused discussion
for s in p1 p2 p3 p4 p5 live1 viabrief; do brief "$s"; done
brief viabrief "Topic: $PA"
P1=17940001-0000-4000-8000-000000000001 P2=17940002-0000-4000-8000-000000000002 P3=17940003-0000-4000-8000-000000000003
P5=17940005-0000-4000-8000-000000000005 E1=17940041-0000-4000-8000-000000000041
L1=17940011-0000-4000-8000-000000000011
VB=17940021-0000-4000-8000-000000000021 FR=17940031-0000-4000-8000-000000000031

# 1. enqueue ---------------------------------------------------------------------
put "$P1" dispatch-aaaaaaaa "SPAWN REQUEST p1"
out="$(enq "$P1" p1 PAUSED=aaaaaaaa 2>&1)"; rc=$?
if (( rc != 0 )) && [[ "$(state "$P1")" == open ]] &&
   grep -q "^FATAL ask ${P1:0:8} not queued: its topic aaaaaaaa paused by HUM-10 since 2026-11-30T08:00:00Z: a paused discussion gets no new lane; resume it first (spec 179)" <<<"$out"; then
  pass "1 an ask on a paused dispatch-<topic8> topic is refused (rc $rc): one FATAL line names who paused it and since when, nothing queued"
else fail "1 paused topic: rc $rc | $out | $(hubrow "$P1")"; fi
put "$VB" dispatch-bbbbbbbb "SPAWN REQUEST via its brief"
out="$(enq "$VB" viabrief PAUSED=aaaaaaaa 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(state "$VB")" == open ]] && grep -q "^FATAL ask ${VB:0:8} not queued: its topic aaaaaaaa paused by HUM-10" <<<"$out" &&
  pass "1 an ask on a live topic whose SPAWN_PLACE brief's Topic: line is paused is refused" || fail "1 via brief: rc $rc | $out"
out="$(enq "$P1" p1 PAUSED=aaaaaaaa SPAWN_ALLOW_PAUSED_HOLD=1 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(state "$P1")" == queued ]] && grep -q "queued anyway (SPAWN_ALLOW_PAUSED_HOLD=1), the placer holds it" <<<"$out" &&
  pass "1 SPAWN_ALLOW_PAUSED_HOLD=1 queues an ask of a paused topic, one INFO line" || fail "1 allow hold: rc $rc | $out"
put "$L1" dispatch-bbbbbbbb "SPAWN REQUEST l1"
out="$(enq "$L1" live1 PAUSED=aaaaaaaa ASK_DISCUSSION="$PA" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(state "$L1")" == open ]] && grep -q "^FATAL ask ${L1:0:8} not queued: its topic aaaaaaaa paused" <<<"$out" &&
  pass "1 an ask whose ASK_DISCUSSION is paused is refused" || fail "1 ASK_DISCUSSION: rc $rc | $out"
out="$(enq "$L1" live1 PAUSED=aaaaaaaa 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(state "$L1")" == queued ]] && ! grep -q 'paused' <<<"$out" &&
  pass "1 CONTROL: the same ask on its live topic queues, no pause line" || fail "1 live control: rc $rc | $out | $(hubrow "$L1")"
put "$FR" dispatch-cccccccc "SPAWN REQUEST failed read"
out="$(enq "$FR" p4 PAUSED_FAIL=1 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(state "$FR")" == queued ]] && grep -q "WARN the pause state of topic cccccccc could not be read: queued as before, no other topic read this pass. flag provided but not defined: -paused" <<<"$out" &&
  pass "1 a failed pause read queues as before, one WARN" || fail "1 failed read: rc $rc | $out"
HUB_DIR="$T/hub" "$T/bin/hub" ask decline --fleet main --id "$FR" --by c-001@box-desk --reason test >/dev/null

# 2. placer: held, never declined; the live row behind it is placed ---------------
# P1 (paused, queued first: SPAWN_ALLOW_PAUSED_HOLD) is ahead of L1 (live) in
# line; P5, the same paused topic, behind them.
put "$P5" dispatch-aaaaaaaa "SPAWN REQUEST p5"
enq "$P5" p5 PAUSED=aaaaaaaa SPAWN_ALLOW_PAUSED_HOLD=1 >/dev/null 2>&1
: >"$T/launch.log"; : >"$T/paused.log"
out="$(tick PAUSED=aaaaaaaa LAUNCH_ID=c-801 2>&1)"
if [[ "$(state "$P1")" == queued && "$(state "$P5")" == queued ]] && ! grep -qE ' p[15]( |$)' "$T/launch.log"; then
  pass "2 the queued rows of a paused topic stay queued, never declined, and are not launched"
else fail "2 paused row placed: $out | $(hubrow "$P1") | $(hubrow "$P5") | $(cat "$T/launch.log")"; fi
grep -q ' live1' "$T/launch.log" && [[ "$(jq -r .reason <<<"$(hubrow "$L1")")" == "placed: c-801@box-desk" ]] &&
  pass "2 the live row behind it is placed in the same tick" || fail "2 live row: $out | $(hubrow "$L1") | $(cat "$T/launch.log")"
grep -qP "^$P1\t[0-9]+\ttopic aaaaaaaa paused by HUM-10 since 2026-11-30T08:00:00Z$" <<<"$(waits)" &&
  grep -q "INFO hold: ask ${P1:0:8}: topic aaaaaaaa paused by HUM-10 since 2026-11-30T08:00:00Z; it stays queued, never declined" <<<"$out" &&
  pass "2 its .place.wait line and one INFO line name the pause" || fail "2 wait line: $(waits) | $out"
n="$(grep -c '^aaaaaaaa-0000-4000-8000-000000000000$' "$T/paused.log")"
(( n == 1 )) && pass "2 one pause read of the topic of the two held rows in the tick ($n)" || fail "2 reads of aaaaaaaa: $n | $(cat "$T/paused.log")"
out="$(on do_spl_spawn_queue PAUSED=aaaaaaaa SPAWN_QUEUE_SHARE=0 2>&1)"
grep -q "^WAIT ${P1:0:8} topic aaaaaaaa paused by HUM-10 since 2026-11-30T08:00:00Z (as of " <<<"$out" && [[ "$(grep -c "^WAIT ${P1:0:8}" <<<"$out")" == 1 ]] &&
  pass "2 do_spl_spawn_queue prints ONE WAIT line naming the pause" || fail "2 queue view: $out"
put "$P2" dispatch-aaaaaaaa "SPAWN REQUEST p2"
enq "$P2" p2 PAUSED=aaaaaaaa SPAWN_ALLOW_PAUSED_HOLD=1 >/dev/null 2>&1
out="$(on do_spl_spawn_queue PAUSED=aaaaaaaa SPAWN_QUEUE_SHARE=0 2>&1)"
grep -q "^WAIT ${P2:0:8} topic aaaaaaaa paused by HUM-10 since 2026-11-30T08:00:00Z: held at its place" <<<"$out" &&
  pass "2 a row the placer has not judged yet gets its WAIT line from the queue view's read" || fail "2 view read: $out"
out="$(on do_spl_spawn_queue PAUSED= SPAWN_QUEUE_SHARE=0 2>&1)"
! grep -q "^WAIT ${P2:0:8}" <<<"$out" && pass "2 CONTROL: a live topic gets no WAIT line from the view" || fail "2 view control: $out"
: >"$T/paused.log"
put "$E1" dispatch-eeeeeeee "SPAWN REQUEST another topic"
enq "$E1" p4 >/dev/null 2>&1
: >"$T/paused.log"
out="$(tick PAUSED_FAIL=1 LAUNCH_ID=c-809 2>&1)"
# the hold pass reads aaaaaaaa once and stops; the take re-reads the head's topic afresh
[[ "$(paste -sd' ' "$T/paused.log")" == "aaaaaaaa-0000-4000-8000-000000000000 aaaaaaaa-0000-4000-8000-000000000000" && "$(grep -c 'could not be read: placed as before, no other topic read this pass' <<<"$out")" == 2 ]] &&
  pass "2 a hub that does not answer: the hold pass stops at its first failed read (topic eeeeeeee of the row behind is never read), the take re-reads only the head, every topic counts as live" ||
  fail "2 failed reads: $(cat "$T/paused.log") | $out"
: >"$T/paused.log"
# a topic read as paused before the pass's first failed read stays paused
# (the failure ends only the reads of topics not yet read)
out="$(on 'spl_spawn_paused_reset; for t in aaaaaaaa bbbbbbbb aaaaaaaa cccccccc; do spl_spawn_paused_why placed "$t" && echo "HELD $t" || echo "LIVE $t"; done' PAUSED=aaaaaaaa PAUSED_FAIL_ON=bbbbbbbb 2>&1)"
[[ "$(grep -E '^(HELD|LIVE) ' <<<"$out" | paste -sd' ')" == "HELD aaaaaaaa LIVE bbbbbbbb HELD aaaaaaaa LIVE cccccccc" &&
   "$(grep -c '^WARN ' <<<"$out")" == 1 && "$(paste -sd' ' "$T/paused.log")" == "aaaaaaaa bbbbbbbb" ]] &&
  pass "2 a failed read mid-pass: the topic already read as paused stays HELD, the unread one counts as live unread, one WARN" ||
  fail "2 mixed paused/failed: $out | $(cat "$T/paused.log")"
jq '(.[] | select(.ask_id == "'"$P1"'" or .ask_id == "'"$P5"'")) |= (.state = "queued" | del(.acked_by))' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
HUB_DIR="$T/hub" "$T/bin/hub" ask decline --fleet main --id "$E1" --by c-001@box-desk --reason test >/dev/null

# 3. resume: the held rows are placed in their queue order, one per tick ----------
: >"$T/launch.log"
out1="$(tick PAUSED= LAUNCH_ID=c-802 2>&1)"
out2="$(tick PAUSED= LAUNCH_ID=c-803 2>&1)"
out3="$(tick PAUSED= LAUNCH_ID=c-805 2>&1)"
if [[ "$(jq -r .reason <<<"$(hubrow "$P1")")" == "placed: c-802@box-desk" && "$(jq -r .reason <<<"$(hubrow "$P5")")" == "placed: c-803@box-desk" &&
      "$(jq -r .reason <<<"$(hubrow "$P2")")" == "placed: c-805@box-desk" ]] &&
   [[ "$(awk '{ print $5 }' "$T/launch.log" | paste -sd' ')" == "p1 p5 p2" ]]; then
  pass "3 the resume lifts the hold: P1, P5, then P2 placed in their queue order"
else fail "3 resume: $out1 | $out2 | $out3 | $(hubrow "$P1") | $(hubrow "$P5") | $(hubrow "$P2") | $(cat "$T/launch.log")"; fi
! grep -q "paused by" <<<"$(waits)" && pass "3 the WAIT lines of the placed rows are gone" || fail "3 waits: $(waits)"

# 4. paused between the hold read and the launch: the take re-reads ----------------
put "$P3" dispatch-dddddddd "SPAWN REQUEST p3"
enq "$P3" p3 >/dev/null 2>&1
: >"$T/launch.log"
out="$(on 'spl_asks_init; spl_spawn_place_take c-001@box-desk "$(spl_spawn_q_rows | jq -c --arg i "$P3" ".[] | select(.ask_id == \$i)")"; echo "rc=$?"' P3="$P3" PAUSED=dddddddd 2>&1)"
grep -q '^rc=10$' <<<"$out" && [[ "$(state "$P3")" == queued ]] && [[ ! -s "$T/launch.log" ]] &&
  pass "4 a row paused after the tick's read is held at the take (HOLD, rc 10), not launched" || fail "4 take: $out | $(hubrow "$P3")"
tick PAUSED= LAUNCH_ID=c-804 >/dev/null 2>&1
[[ "$(jq -r .reason <<<"$(hubrow "$P3")")" == "placed: c-804@box-desk" ]] && pass "4 CONTROL: live again, it is placed" || fail "4 control: $(hubrow "$P3")"

# 5. work groups ---------------------------------------------------------------------
ST='{"epic":"SPL-8","width":3,"topic":"dispatch-aaaaaaaa","free":2,"rows":[
 {"seq":1,"place":"claude:p4","ask_id":"g1","state":"waiting"},
 {"seq":2,"place":"claude:live2","ask_id":"g2","state":"waiting"}]}'
out="$(on 'spl_spawn_group_paused "$ST"' ST="$ST" PAUSED=aaaaaaaa 2>&1)"
[[ "$(tail -1 <<<"$out")" == '["g1","g2"]' ]] && grep -q "INFO work group SPL-8: 2 waiting row(s) not fed, their topic aaaaaaaa paused by HUM-10" <<<"$out" &&
  pass "5 a group whose topic is paused feeds none of its waiting rows" || fail "5 group topic: $out"
ST2="$(jq -c '.topic = "spawn-queue" | .rows[0].place = "claude:viabrief"' <<<"$ST")"
out="$(on 'spl_spawn_group_paused "$ST"' ST="$ST2" PAUSED=aaaaaaaa 2>&1)"
[[ "$(tail -1 <<<"$out")" == '["g1"]' ]] && pass "5 a row whose brief's discussion is paused is held, the row behind it is fed" || fail "5 row brief: $out"
brief viabold "**Topic:** $PA"; brief viatask "Task: dispatch-aaaaaaaa"
for b in viabold viatask; do
  ST3="$(jq -c --arg b "claude:$b" '.topic = "spawn-queue" | .rows[0].place = $b' <<<"$ST")"
  out="$(on 'spl_spawn_group_paused "$ST"' ST="$ST3" PAUSED=aaaaaaaa 2>&1)"
  [[ "$(tail -1 <<<"$out")" == '["g1"]' ]] && pass "5 a brief's $b line (bold **Topic:** / Task: dispatch-<t8>) is read: held" || fail "5 $b: $out"
done
: >"$T/paused.log"
out="$(on 'spl_spawn_paused_reset; spl_spawn_group_paused "$ST" >/dev/null; spl_spawn_group_paused "$ST" >/dev/null; echo "$SPL_SPAWN_GROUP_HELD"' ST="$ST" PAUSED=aaaaaaaa 2>&1)"
[[ "$(tail -1 <<<"$out")" == '["g1","g2"]' && "$(grep -c '^aaaaaaaa$' "$T/paused.log")" == 1 ]] &&
  pass "5 two groups of one paused topic in one tick: one pause read, the held ids kept in SPL_SPAWN_GROUP_HELD" ||
  fail "5 memo across groups: $out | $(cat "$T/paused.log")"
out="$(on 'spl_spawn_group_paused "$ST"' ST="$ST" PAUSED= 2>&1)"
[[ "$(tail -1 <<<"$out")" == '[]' ]] && pass "5 CONTROL: resumed, every waiting row is fed" || fail "5 control: $out"

# p24-02 (SPL-7100) fixture: `spool lane --archived|--paused --topic <id>` and
# `--topics a,b,...` in one stub (th-route sends `ask` to the hub stub, `lane`
# here; ASKS_HUB_CMD is the run's LANE_HUB_CMD), one log line per call:
# "<kind> topic" or "<kind> topics". TH_ARCH / TH_PAUSED: the prefixes read
# as archived / paused; TH_NOTOPICS=1 an older hub (no topics key);
# TH_OLDBIN=1 an older binary (refuses --topics, rc 1); TH_DOWN=1 a hub that
# does not answer (rc 1, every read).
cat >"$T/bin/topics-hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
kind = "archived" if "--archived" in a else "paused"
many = "--topics" in a
open(os.environ["TH_LOG"], "a").write("%s %s\n" % (kind, "topics" if many else "topic"))
if os.environ.get("TH_DOWN"): print("hub: 503", file=sys.stderr); sys.exit(1)
if many and os.environ.get("TH_OLDBIN"): print("flag provided but not defined: -topics", file=sys.stderr); sys.exit(1)
def st(t):
    hit = lambda ps: any(t.startswith(p) or p.startswith(t) for p in ps.split())
    o = {"topic": t, "full": t if len(t) == 36 else ""}
    if kind == "archived" and hit(os.environ.get("TH_ARCH", "")): o["topic_archived_at"] = "2026-11-15T16:22:00Z"
    if kind == "paused" and hit(os.environ.get("TH_PAUSED", "")):
        o.update(topic_paused_at="2026-11-30T08:00:00Z", topic_paused_by="HUM-10", topic_pause_reason="no need\tto stand by")
    return o
if many:
    if os.environ.get("TH_NOTOPICS"): print(json.dumps({"fleet": "main", "lanes": []})); sys.exit(0)
    print(json.dumps({"fleet": "main", "lanes": [], "topics": [st(t) for t in a[a.index("--topics") + 1].split(",")]})); sys.exit(0)
o = st(a[a.index("--topic") + 1]); o.pop("full"); o.update(fleet="main", lanes=[])
print(json.dumps(o))
STUB
chmod +x "$T/bin/topics-hub"
# the tests' one-topic hooks over the same stub: today's per-topic path
printf '#!/usr/bin/env bash\nexec "%s" lane --fleet main --archived --topic "$1"\n' "$T/bin/topics-hub" >"$T/bin/th-arch"
printf '#!/usr/bin/env bash\nexec "%s" lane --fleet main --paused --topic "$1"\n' "$T/bin/topics-hub" >"$T/bin/th-paused"
printf '#!/usr/bin/env bash\ncase "$1" in lane) exec "%s" "$@" ;; *) exec "%s" "$@" ;; esac\n' "$T/bin/topics-hub" "$T/bin/hub" >"$T/bin/th-route"
chmod +x "$T/bin/th-arch" "$T/bin/th-paused" "$T/bin/th-route"
# 40 queued rows over 41 topics: row 0 on dispatch-71000000 (an 8-hex id,
# paused), row 1 on a full id whose brief's Topic: line names a second one
# (paused), row 5's topic archived, the rest live.
P24_RD=71000000-0000-4000-8000-000000000000
p24_rows() {
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: %s\nbrief\n' "$P24_RD" >"$T/briefs/p24two.md"
  python3 - "$T/hub/main.json" <<'PY'
import json, sys, time
p = sys.argv[1]; rows = json.load(open(p)); now = time.time()
for i in range(40):
    topic = "dispatch-71000000" if i == 0 else "7100%04x-0000-4000-8000-%012x" % (i, i)
    rows.append({"ask_id": "71%06x-0000-4000-8000-000000007100" % i, "role": "orch", "kind": "task", "from": "c-002@box-desk",
                 "topic": topic, "summary": "SPAWN REQUEST p24 %d" % i, "discussion": "", "state": "queued", "class": "feature",
                 "acked_by": "", "closed_by": "", "reason": "", "raised_n": 0, "placement": "claude:p24two" if i == 1 else "",
                 "writer_box": "box-desk", "c": now - 100 + i, "u": now - 100 + i, "q": now - 100 + i})
json.dump(rows, open(p, "w"))
PY
  rm -f "$T/pc/spool/asks/.place.wait"
}
P24_ENV=("TH_ARCH=71000005" "TH_PAUSED=71000000 $P24_RD")
# 6. p24-02 (perf round 24 row 02, SPL-7100): the placer's hold pass reads the
# pause state of every queued row's topics in ONE `spool lane --paused
# --topics` call, and holds the same asks as today's per-topic reads (the
# one-topic hook over the same stub). RED CONTROL: on the code before p24-02
# the pass makes 41 pause reads on this fixture.
p24_hold() {  # [env...]: the held asks, one per line; the calls in $T/th.log
  : >"$T/th.log"
  on 'spl_asks_init; spl_spawn_place_paused_hold "$(spl_spawn_q_rows)" >/dev/null' TH_LOG="$T/th.log" ASKS_HUB_CMD="$T/bin/th-route" "${P24_ENV[@]}" "$@" 2>&1 |
    sed -nE 's/^INFO hold: ask ([0-9a-f]{8}): .*/\1/p'
}
p24_rows
ref="$(p24_hold SPAWN_PLACE_PAUSED_CMD="$T/bin/th-paused")"
nref="$(grep -c . "$T/th.log")"
got="$(p24_hold SPAWN_PLACE_PAUSED_CMD=)"
n="$(grep -c . "$T/th.log")"
[[ "$got" == "$ref" && "$(paste -sd' ' <<<"$got")" == "71000000 71000001" ]] && (( n <= 1 && nref == 41 )) &&
  [[ "$(cat "$T/th.log")" == "paused topics" ]] &&
  pass "6 p24-02 spl_spawn_place_paused_hold over 40 rows and 41 topics makes $n pause read(s) (per topic: $nref) and holds the same 2 asks" ||
  fail "6 p24-02 hold: calls $n ($(sort "$T/th.log" | uniq -c | tr '\n' ' ')) ref $nref | got: $got | ref: $ref"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

echo "spl-spawn-paused: $fails failure(s)"
(( fails == 0 ))
