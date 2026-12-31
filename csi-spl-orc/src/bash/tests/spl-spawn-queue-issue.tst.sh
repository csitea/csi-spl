#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8780 (owner HUM-10, t1 2d3c710f msg 03e81620: "a lane should
#          not start without an issue , which should be at least spec creation
#          issue"): no queued row without an issue. do_spl_spawn_enqueue files
#          the issue of a brief that names none, at once; the placer reuses it;
#          do_spl_spawn_queue_issue_backfill does it for the rows queued
#          before. The filing itself (LANE_ISSUE_OP=enqueue) is
#          spl-lane-issue.tst.sh's; here a stub (SPAWN_Q_ISSUE_CMD) counts it.
#   1. a brief with an Issue: key keeps it, nothing filed
#   2. a brief with only epic + spec: ONE issue filed, its key in the brief
#      and on the hub row; the filer gets the dispatcher, the placement and
#      the discussion
#   3. the filing refused: the enqueue refuses the row in one FATAL line, no
#      hub row, the brief byte for byte as it was (the After: line too)
#   4. the same ask queued again files no second issue, keeps its key; so
#      does a brief written again without it; a specs_and_docs brief whose
#      issue the enqueue filed is not marked Issue-Role: shared (R7 W2: RED
#      with the guard of spl_spawn_q_enqueue_shared deleted)
#   5. the hub refuses the queue op after the filing: the retry reuses the key
#   6. the hub refuses the brief blob: the row still carries its key
#   7. DRY_RUN=1 says it would file, writes nothing (no lock file either)
#   8. two enqueues of one brief at once file one issue (RED CONTROL: the lock
#      stubbed out files two)
#   9. a placed row with no brief here and no key on it is refused
#  10. the placer launches a keyed row whose brief lost the key with that key
#      in the brief, and files nothing
#  11. the back-fill: the dry run lists each row with no issue and writes
#      nothing; DRY_RUN=0 files each once, records it, keeps the place in line;
#      again: nothing left; a refused filing is one CANNOT line and exit 1
#  12. a work group's row passes its issue: nothing filed
#  13. SPL-8780 R7 W1: a row whose issue the enqueue filed, declined before
#      placement (do_spl_ask_close ASK_STATE=declined), ends that issue: the
#      drop (LANE_ISSUE_OP=drop) gets its brief, placement and reason (RED on
#      origin/master before it: nothing ended); the hub's copy of the brief
#      when there is none here; CONTROLS: a row whose brief brought its key,
#      and a park (spl_park_decline), end nothing; a work group's decline
#      ends it too
#  14. the card of an issue (spl_spawn_q_issue_card) is its description plus
#      its set fields (SPL-9355, spec 135 14.5); a failed get is no card
#  15. an ask id already closed (SPL-10311): the hub's refusal, nothing filed
# The idle filler's read of issue_key: spl-spawn-fill.tst.sh case 14.
#   PLACE_PROJ_ROOT=<csi-spl-orc of another tree> runs it on that code.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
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
export SPOOL_TEST=1
export WORK_WINDOW_FORCE=open WAIT_EVENT_INC="$TEST_DIR/wait-event.inc.sh"
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"

# The hub stub (spl-spawn-brief-fetch.tst.sh's): --issue is stored, --brief blobbed.
# HUB_NO_BLOB: a queue op with --brief is refused. HUB_QUEUE_FAIL: every queue op is.
# SPL-9694: case 8 runs two callers at once, so one call holds an exclusive lock
# from its read to its exit and save() renames a whole file into place. The lock
# covers ONE hub call, never an enqueue: the red control of case 8 still races.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import fcntl, json, os, sys, time
a = sys.argv[1:]
assert a[0] == "ask"; op = a[1]; kv = {}; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
lk = open(path + ".lock", "w"); fcntl.flock(lk, fcntl.LOCK_EX)  # held until this process exits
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
def save():
    with open(path + ".tmp", "w") as f: json.dump(rows, f)
    os.replace(path + ".tmp", path)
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
        print("spool: hub refused: ask_closed (already %s by %s: %s)" % (r["state"], r["closed_by"], r["reason"]), file=sys.stderr); sys.exit(1)
    if op == "ack":
        if r["state"] == "acked" and r["acked_by"] != kv["by"]:
            print("hub refused: ask_held (409): acked by %s" % r["acked_by"], file=sys.stderr); sys.exit(1)
        r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "queue":
        if os.environ.get("HUB_QUEUE_FAIL") or (kv.get("brief") and os.environ.get("HUB_NO_BLOB")):
            print("hub refused: blob_refused (400): no", file=sys.stderr); sys.exit(1)
        if kv.get("issue"): r["issue_key"] = kv["issue"]
        if kv.get("brief"):  # SPL-8520: the CLI blobs the file and uploads it; the row names its sha256
            import hashlib
            data = open(kv["brief"], "rb").read(); sha = hashlib.sha256(data).hexdigest()
            os.makedirs(os.path.join(os.environ["HUB_DIR"], "blobs"), exist_ok=True)
            open(os.path.join(os.environ["HUB_DIR"], "blobs", sha), "wb").write(data); r["brief_sha"] = sha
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
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/live"; chmod +x "$T/bin/live"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho 12\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
printf '#!/usr/bin/env bash\necho "pick=box-a reason=below its low mark"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf '#!/usr/bin/env bash\nprintf "issue-status\\t%%s\\twip\\n" "$1"\n' >"$T/bin/istatus"; chmod +x "$T/bin/istatus"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncat "$HUB_DIR/blobs/$1"\n' >"$T/bin/fetch"; chmod +x "$T/bin/fetch"
# the filer stub: do_spl_lane_issue LANE_ISSUE_OP=enqueue. One line per call in
# $FILE_LOG; the next key SPL-9001, SPL-9002, ...; FILE_FAIL refuses.
# FILE_WAIT_CALLS=n: no key before n calls are in the log (60 s is a cap, not
# the wait), so n enqueues overlap here however slow the box is.
cat >"$T/bin/file-issue" <<'STUB'
#!/usr/bin/env bash
echo "call $AGENT_ID $LANE_ISSUE_PLACEMENT ${LANE_ISSUE_TOPIC:-none}" >>"$FILE_LOG"
[ -z "${FILE_SLEEP:-}" ] || sleep "$FILE_SLEEP"
source "$WAIT_EVENT_INC"; calls() { [ "$(grep -c '^call' "$FILE_LOG")" -ge "$1" ]; }
[ -z "${FILE_WAIT_CALLS:-}" ] || wait_event 60 calls "$FILE_WAIT_CALLS"
[ -z "${FILE_FAIL:-}" ] || { echo "FATAL spool issue create: hub refused: bad_epic"; echo "ERROR failed at line 1"; exit 1; }
n=$(( 9000 + $(grep -c '^call' "$FILE_LOG") ))
echo "INFO filing"; printf 'issue-filed\tSPL-%s\t%s\n' "$n" "${LANE_ISSUE_TOPIC:-}"
STUB
chmod +x "$T/bin/file-issue"
# the drop stub: do_spl_lane_issue LANE_ISSUE_OP=drop. One line per call in
# $DROP_LOG: "<by> <placement> <key of the brief> <reason>".
cat >"$T/bin/drop-issue" <<'STUB'
#!/usr/bin/env bash
echo "$AGENT_ID $LANE_ISSUE_PLACEMENT $(sed -n 's/^Issue: //p' "$BRIEF" | head -1) $LANE_ISSUE_REASON" >>"$DROP_LOG"
echo "OK $(sed -n 's/^Issue: //p' "$BRIEF" | head -1) -> diss"
STUB
chmod +x "$T/bin/drop-issue"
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
    "LI_HUB_STATUS_CMD=$T/bin/istatus" "SPAWN_GROUP_DIR=$T/groups" "HOLDS_LOG=$T/holds.log" "SPAWN_BRIEF_FETCH_CMD=$T/bin/fetch" \
    "SPAWN_Q_ISSUE_CMD=$T/bin/file-issue" "FILE_LOG=$T/file.log" "SPAWN_Q_ISSUE_DROP_CMD=$T/bin/drop-issue" "DROP_LOG=$T/drop.log"
}
on() {  # BOX ACTION [env...]
  local b="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$b")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-ask-close spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place spl-spawn-brief-fetch spl-spawn-queue-issue spl-spawn-queue-issue-backfill; do
      [[ ! -e "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh" ]] || source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    [[ -z "${SHARE_JSON:-}" ]] || spl_spawn_share() { printf "%s" "$SHARE_JSON"; }
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
filed() { grep -c '^call' "$T/file.log" 2>/dev/null; }
D=7c0de153-0000-4000-8000-000000008780
brief() {  # BOX SLUG [first line]
  printf '%s# Lane brief: %s\n\nKind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: %s\nbrief\n' \
    "${3:+$3$'\n'}" "$2" "$D" >"$T/$1/briefs/$2.md"
}
ask() {  # ID SLUG: the hub's ask of the request
  HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a HUB_SKEW="${3:-0}" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch \
    --from c-002@box-a --topic dispatch-7c0de153 --summary "SPAWN REQUEST $2" >/dev/null
}
enq() {  # ID SLUG [env...]
  on box-a do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" "${@:3}" >"$T/enq.out" 2>&1
}
id() { printf '8780%04d-0000-4000-8000-000000000001' "$1"; }
B="$T/box-a/briefs"
: >"$T/file.log"

# 1. a brief that names its issue ---------------------------------------------
brief box-a keyed "Issue: SPL-77"; ask "$(id 1)" keyed; cp "$B/keyed.md" "$T/before"
enq "$(id 1)" keyed; rc=$?
[[ $rc == 0 && "$(field "$(id 1)" issue_key)" == SPL-77 && "$(filed)" == 0 ]] && cmp -s "$T/before" "$B/keyed.md" &&
  pass "1. a brief with an Issue: key keeps it: SPL-77 on the row, nothing filed" || fail "1. rc=$rc filed=$(filed) $(hubrow "$(id 1)") $(cat "$T/enq.out")"

# 2. a brief with only epic + spec ---------------------------------------------
brief box-a fresh; ask "$(id 2)" fresh
enq "$(id 2)" fresh; rc=$?
[[ $rc == 0 && "$(field "$(id 2)" state)" == queued && "$(field "$(id 2)" issue_key)" == SPL-9001 && "$(filed)" == 1 ]] &&
  pass "2. no key: one issue filed at the enqueue, SPL-9001 on the queued row" || fail "2. rc=$rc filed=$(filed) $(hubrow "$(id 2)") $(cat "$T/enq.out")"
[[ "$(tail -2 "$B/fresh.md")" == $'Issue: SPL-9001\nIssue-Filed: at the enqueue, topic '"$D" ]] &&
  pass "2. ... the brief carries the key and says it was filed at the enqueue" || fail "2. brief: $(cat "$B/fresh.md")"
[[ "$(cat "$T/file.log")" == "call c-00"[0-9]" claude:fresh $D" ]] &&
  pass "2. ... filed as the dispatcher, for that placement, on the brief's discussion" || fail "2. call: $(cat "$T/file.log")"
grep -qx 'Issue: SPL-9001' "$T/hub/blobs/$(field "$(id 2)" brief_sha)" 2>/dev/null &&
  pass "2. ... the hub's copy of the brief names the key too" || fail "2. blob: $(hubrow "$(id 2)")"

# 3. a refused filing ------------------------------------------------------------
brief box-a refused; ask "$(id 3)" refused; cp "$B/refused.md" "$T/before"
enq "$(id 3)" refused FILE_FAIL=1 SPAWN_AFTER=SPL-5; rc=$?
[[ $rc != 0 && "$(field "$(id 3)" state)" == open ]] && [[ "$(grep -c FATAL "$T/enq.out")" == 1 ]] &&
  grep -q 'FATAL ask not queued: no queued row without an issue .*bad_epic' "$T/enq.out" &&
  pass "3. the filing refused: the row is refused in one FATAL line that says why, not queued" || fail "3. rc=$rc $(hubrow "$(id 3)") $(cat "$T/enq.out")"
cmp -s "$T/before" "$B/refused.md" && pass "3. ... and its brief is as it was, nothing half-written" || fail "3. brief: $(diff "$T/before" "$B/refused.md")"

# 4. the same ask again ------------------------------------------------------------
: >"$T/file.log"; cp "$B/fresh.md" "$T/before"
enq "$(id 2)" fresh; rc=$?
[[ $rc == 0 && "$(field "$(id 2)" issue_key)" == SPL-9001 && "$(filed)" == 0 ]] && cmp -s "$T/before" "$B/fresh.md" &&
  pass "4. queued again: no second issue, the same key, the brief unchanged" || fail "4. rc=$rc filed=$(filed) $(cat "$B/fresh.md") $(cat "$T/enq.out")"
brief box-a fresh
enq "$(id 2)" fresh; rc=$?
[[ $rc == 0 && "$(filed)" == 0 && "$(field "$(id 2)" issue_key)" == SPL-9001 ]] && cmp -s "$T/before" "$B/fresh.md" &&
  pass "4. ... its brief written again without the key: the row's key goes back into it, nothing filed" || fail "4b. rc=$rc filed=$(filed) $(cat "$B/fresh.md") $(cat "$T/enq.out")"
# R7 W2: a specs_and_docs brief reaches the Issue-Role guard; the key its own
# enqueue filed is the row's own issue, never marked shared (the card stub
# answers, so without the guard it would be)
printf '#!/usr/bin/env bash\necho "- scope: another lane"\n' >"$T/bin/card"; chmod +x "$T/bin/card"
: >"$T/file.log"; brief box-a docs; sed -i 's/^Kind: simple_coding/Kind: specs_and_docs/' "$B/docs.md"; ask "$(id 4)" docs
enq "$(id 4)" docs LI_HUB_CARD_CMD="$T/bin/card"; rc=$?
enq "$(id 4)" docs LI_HUB_CARD_CMD="$T/bin/card"; rc2=$?
[[ $rc == 0 && $rc2 == 0 && "$(filed)" == 1 ]] && grep -q '^Issue-Filed: at the enqueue' "$B/docs.md" && ! grep -q '^Issue-Role' "$B/docs.md" &&
  pass "4. ... a specs_and_docs brief, its issue filed at its enqueue and queued twice: no Issue-Role: shared line" || fail "4c. rc=$rc/$rc2 filed=$(filed) $(cat "$B/docs.md") $(cat "$T/enq.out")"

# 5. the queue op fails after the filing ----------------------------------------------
: >"$T/file.log"; brief box-a late; ask "$(id 5)" late
enq "$(id 5)" late HUB_QUEUE_FAIL=1; rc=$?; first="$(filed)"
enq "$(id 5)" late; rc2=$?
[[ $rc != 0 && $first == 1 && $rc2 == 0 && "$(filed)" == 1 && "$(field "$(id 5)" issue_key)" == SPL-9001 ]] &&
  pass "5. the hub refused the queue op after the filing: the retry reuses the key" || fail "5. rc=$rc/$rc2 filed=$first/$(filed) $(cat "$T/enq.out")"

# 6. the hub refuses the blob ------------------------------------------------------------
brief box-a noblob; ask "$(id 6)" noblob
enq "$(id 6)" noblob HUB_NO_BLOB=1; rc=$?
[[ $rc == 0 && "$(field "$(id 6)" state)" == queued && "$(field "$(id 6)" issue_key)" == SPL-9002 && -z "$(field "$(id 6)" brief_sha)" ]] &&
  pass "6. the hub refuses the brief blob: the row is queued with its key" || fail "6. rc=$rc $(hubrow "$(id 6)") $(cat "$T/enq.out")"

# 7. a dry run ----------------------------------------------------------------------------
: >"$T/file.log"; brief box-a dry; ask "$(id 7)" dry; rm -f "$B/.issue.lock"; cp "$B/dry.md" "$T/before"
enq "$(id 7)" dry DRY_RUN=1; rc=$?
[[ $rc == 0 && "$(filed)" == 0 && "$(field "$(id 7)" state)" == open && ! -e "$B/.issue.lock" ]] && cmp -s "$T/before" "$B/dry.md" &&
  grep -q 'DRY_RUN would file the issue of claude:dry (todo): Lane brief: dry' "$T/enq.out" &&
  pass "7. DRY_RUN=1 says what it would file and writes nothing" || fail "7. rc=$rc filed=$(filed) $(cat "$T/enq.out")"

# 8. two enqueues at once --------------------------------------------------------------------
both() {  # SLUG IDn [env...]: two asks of one brief, queued together
  : >"$T/file.log"; brief box-a "$1"; ask "$(id "$2")" "$1"; ask "$(id $(($2 + 1)))" "$1"
  on box-a "${EXTRA:-}do_spl_spawn_enqueue" ASK_ID="$(id "$2")" SPAWN_CLASS=bug SPAWN_PLACE="claude:$1" "${@:3}" >"$T/w1" 2>&1 &
  local p=$!
  on box-a "${EXTRA:-}do_spl_spawn_enqueue" ASK_ID="$(id $(($2 + 1)))" SPAWN_CLASS=bug SPAWN_PLACE="claude:$1" "${@:3}" >"$T/w2" 2>&1
  wait "$p"
}
both twin 80 FILE_SLEEP=2
[[ "$(filed)" == 1 && "$(grep -c '^Issue: ' "$B/twin.md")" == 1 ]] &&
  pass "8. two enqueues of one brief at once: one issue, one Issue: line" || fail "8. filed=$(filed) $(cat "$B/twin.md" "$T/w1" "$T/w2")"
EXTRA='spl_spawn_q_issue_locked() { "$@"; }; ' both twin-nolock 82 FILE_WAIT_CALLS=2  # SPL-9694: the overlap itself, not 2 s for it
[[ "$(filed)" == 2 ]] && pass "8. RED CONTROL: without the lock the same two file two" || fail "8. control: filed=$(filed) $(cat "$T/w1" "$T/w2")"

# 9. no brief here ------------------------------------------------------------------------------
: >"$T/file.log"; ask "$(id 9)" nowhere
enq "$(id 9)" nowhere; rc=$?
[[ $rc != 0 && "$(field "$(id 9)" state)" == open && "$(filed)" == 0 ]] && grep -q 'FATAL ask not queued: no queued row without an issue .*no brief nowhere.md on this box' "$T/enq.out" &&
  pass "9. a placed row with no brief here and no key is refused" || fail "9. rc=$rc $(cat "$T/enq.out")"

# 10. the placer ------------------------------------------------------------------------------------
echo '[]' >"$T/hub/main.json"; : >"$T/file.log"; : >"$T/launch.log"
brief box-a placed; ask "$(id 10)" placed; enq "$(id 10)" placed; brief box-a placed
rm -f "$T/box-a/spool/asks/.place.last"; out="$(on box-a do_spl_spawn_place 2>&1)"
[[ "$(filed)" == 1 && "$(grep -c ' placed$' "$T/launch.log")" == 1 ]] && grep -qx 'Issue: SPL-9001' "$B/placed.md" && grep -q '^Issue-Filed: at the enqueue' "$B/placed.md" &&
  pass "10. the placer writes the row's key into a brief that lost it, launches it, files none" || fail "10. filed=$(filed) $(cat "$B/placed.md" "$T/launch.log") $(tail -4 <<<"$out")"

# 11. the back-fill ----------------------------------------------------------------------------------
echo '[]' >"$T/hub/main.json"; : >"$T/file.log"
old() {  # IDn SLUG AGO: a row queued before SPL-8780, no issue_key
  brief box-a "$2"; ask "$(id "$1")" "$2" "-$3"
  HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a HUB_SKEW="-$3" "$T/bin/hub" ask queue --fleet main --id "$(id "$1")" --by c-001@box-a --class bug --placement "claude:$2" --brief "$B/$2.md" >/dev/null
}
old 11 old-a 900; old 12 old-b 800; old 13 old-keyed 700; echo 'Issue: SPL-66' >>"$B/old-keyed.md"; old 14 old-far 600; rm -f "$B/old-far.md"
cp "$T/hub/main.json" "$T/before"; ls -A "$B" >"$T/ls"
out="$(on box-a do_spl_spawn_queue_issue_backfill 2>&1)"; rc=$?
[[ $rc == 0 && "$(filed)" == 0 && "$(grep -c '^WOULD FILE' <<<"$out")" == 3 ]] && grep -q "^WOULD RECORD 87800013 claude:old-keyed -> SPL-66" <<<"$out" &&
  grep -q '^WOULD FILE 87800011 claude:old-a -> a new issue (todo) under SPL-8, csi-spl-doc/specs/135-work-process: Lane brief: old-a' <<<"$out" &&
  cmp -s "$T/before" "$T/hub/main.json" && ls -A "$B" | cmp -s - "$T/ls" &&
  pass "11. back-fill dry run: one line per row with no issue (one brief read from the hub), nothing written" || fail "11. dry rc=$rc filed=$(filed) $out"
order() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main | jq -c '[.asks | sort_by(.position)[] | select(.state == "queued") | .placement]'; }
was="$(order)"
out="$(cd "$PROJ_ROOT" && DRY_RUN=maybe ./run -a do_spl_spawn_queue_issue_backfill 2>&1)"
grep -q "FATAL DRY_RUN must be 1 (print only, the default) or 0, got 'maybe'" <<<"$out" &&
  pass "11. ./run finds the back-fill action, and a bad DRY_RUN is refused" || fail "11. ./run: $(tail -3 <<<"$out")"
out="$(on box-a do_spl_spawn_queue_issue_backfill DRY_RUN=0 2>&1)"; rc=$?
[[ $rc == 0 && "$(filed)" == 3 && "$(grep -c '^FILED' <<<"$out")" == 3 && "$(jq '[.[] | select((.issue_key // "") == "")] | length' "$T/hub/main.json")" == 0 ]] &&
  [[ "$(field "$(id 13)" issue_key)" == SPL-66 && "$(order)" == "$was" ]] && grep -q '^Issue: SPL-' "$B/old-far.md" &&
  pass "11. DRY_RUN=0: each row filed once and recorded, the line's order unchanged" || fail "11. live rc=$rc filed=$(filed) order=$(order) was=$was $out"
out="$(on box-a do_spl_spawn_queue_issue_backfill DRY_RUN=0 2>&1)"; rc=$?
[[ $rc == 0 && "$(filed)" == 3 ]] && grep -q 'OK 0 row(s) got their issue, 0 did not' <<<"$out" &&
  pass "11. run again: nothing left, nothing filed" || fail "11. again rc=$rc filed=$(filed) $out"
old 15 old-bad 500; cp "$B/old-bad.md" "$T/before"
out="$(on box-a do_spl_spawn_queue_issue_backfill DRY_RUN=0 FILE_FAIL=1 2>&1)"; rc=$?
[[ $rc != 0 && -z "$(field "$(id 15)" issue_key)" ]] && grep -q '^CANNOT 87800015 claude:old-bad: .*bad_epic' <<<"$out" && cmp -s "$T/before" "$B/old-bad.md" &&
  pass "11. a refused filing: one CANNOT line with the reason, exit 1, the brief as it was" || fail "11. refused rc=$rc $out"

# 12. a work group's row ---------------------------------------------------------------------------------
: >"$T/file.log"; brief box-a grouped; ask "$(id 16)" grouped
enq "$(id 16)" grouped SPAWN_Q_ROW_KEY=SPL-55; rc=$?
[[ $rc == 0 && "$(filed)" == 0 && "$(field "$(id 16)" issue_key)" == SPL-55 ]] && ! grep -q '^Issue-Filed' "$B/grouped.md" &&
  pass "12. a work group's row brings its own issue: nothing filed" || fail "12. rc=$rc filed=$(filed) $(hubrow "$(id 16)") $(cat "$T/enq.out")"

# 13. a declined row ends its enqueue-filed issue (R7 W1) -------------------------------------------------
echo '[]' >"$T/hub/main.json"; : >"$T/file.log"; : >"$T/drop.log"
decl() { on box-a do_spl_ask_close ASK_ID="$1" ASK_STATE=declined ASK_REASON="$2" ASK_BY=c-002@box-a >"$T/decl.out" 2>&1; }
brief box-a dropped; ask "$(id 17)" dropped; enq "$(id 17)" dropped; key="$(field "$(id 17)" issue_key)"
decl "$(id 17)" 'duplicate of 39451306'; rc=$?
[[ $rc == 0 && "$(filed)" == 1 && "$key" == SPL-9001 && "$(field "$(id 17)" state)" == declined ]] &&
  [[ "$(cat "$T/drop.log")" == "c-002 claude:dropped SPL-9001 duplicate of 39451306" ]] &&
  pass "13. a row whose issue was filed at its enqueue, declined before placement: SPL-9001 is ended with the reason" ||
  fail "13. rc=$rc key=$key drop=$(cat "$T/drop.log") $(hubrow "$(id 17)") $(cat "$T/decl.out" "$T/enq.out")"
: >"$T/drop.log"; brief box-a far; ask "$(id 18)" far; enq "$(id 18)" far; rm -f "$B/far.md"
decl "$(id 18)" 'not needed'; rc=$?
[[ $rc == 0 && "$(cat "$T/drop.log")" == "c-002 claude:far SPL-9002 not needed" ]] &&
  pass "13. ... no brief here: the hub's copy of the brief names the key, it is ended" || fail "13b. rc=$rc drop=$(cat "$T/drop.log") $(cat "$T/decl.out")"
: >"$T/drop.log"; brief box-a brought "Issue: SPL-77"; ask "$(id 19)" brought; enq "$(id 19)" brought
decl "$(id 19)" 'not needed'; rc=$?
[[ $rc == 0 && ! -s "$T/drop.log" && "$(field "$(id 19)" state)" == declined ]] &&
  pass "13. CONTROL: a row whose brief brought its key (SPL-77): declined, nothing ended" || fail "13c. rc=$rc drop=$(cat "$T/drop.log")"
: >"$T/drop.log"; brief box-a parked; ask "$(id 20)" parked; enq "$(id 20)" parked
on box-a 'source "$PROJ_PATH/src/bash/run/spl-archived-queue-park.func.sh"; spl_asks_init || exit 9; spl_park_decline c-001@box-a "$(spl_asks_load; jq -c --arg i "$ROW" ".[] | select(.ask_id == \$i)" <<<"$ASKS_ROWS")" "topic archived" topic' ROW="$(id 20)" >"$T/park.out" 2>&1; rc=$?
[[ $rc == 0 && ! -s "$T/drop.log" && "$(field "$(id 20)" state)" == declined ]] &&
  pass "13. CONTROL: a park (spl_park_decline) declines the row and ends nothing: a restore queues it again" || fail "13d. rc=$rc drop=$(cat "$T/drop.log") $(cat "$T/park.out")"
: >"$T/drop.log"; brief box-a grp; ask "$(id 21)" grp; enq "$(id 21)" grp
on box-a 'source "$PROJ_PATH/src/bash/run/spl-spawn-group-put.func.sh"; spl_asks_init || exit 9; spl_spawn_group_drop_issue "$(spl_spawn_q_op decline "$ROW" c-001@box-a "work group SPL-8: done")" c-001@box-a "work group SPL-8: done"' ROW="$(id 21)" >"$T/grp.out" 2>&1
[[ "$(cat "$T/drop.log")" == "c-001 claude:grp SPL-9004 work group SPL-8: done" ]] &&
  pass "13. a work group's decline (the hub's answer row) ends the row's enqueue-filed issue too" || fail "13e. drop=$(cat "$T/drop.log") $(cat "$T/grp.out")"

# 14. the card carries the fields (SPL-9355) ----------------------------------------------
card14() {  # ISSUE-JSON -> the card, the hub's issue get stubbed
  # shellcheck disable=SC2016 # expanded in the child shell
  env -u LI_HUB_CARD_CMD PROJ_PATH="$PROJ_ROOT" J="$1" bash -c 'do_log() { :; }
    source "$PROJ_PATH/src/bash/run/spl-spawn-enqueue.func.sh"
    spl_spawn_q_issue_get() { [[ -n "$J" ]] && printf "%s\n" "$J"; }
    spl_spawn_q_issue_card SPL-1'
}
got="$(card14 '{"key":"SPL-1","description":"- scope: the topic","attr_anchor":"epic SPL-2","dod_ac":"to be defined"}')"
[[ "$got" == "- scope: the topic"*$'\nTraceability anchor: epic SPL-2' && "$got" != *"to be defined"* ]] &&
  [[ "$(card14 '{"key":"SPL-1","description":"","attr_context":"why"}')" == *"Context / Why: why" ]] &&
  ! card14 '{"key":"SPL-1","description":""}' >/dev/null && ! card14 '' >/dev/null &&
  pass "14. the card is the description plus the set fields; no text or a failed get is no card" || fail "14. card: $got"

# 15. an ask id already closed (SPL-10311) ----------------------------------------------------
# The night's review enqueues one id every 15 min from a brief written again
# without its key: a closed row files nothing. SPL-10311: 3 issues before.
tick15() {  # ID SLUG [env...]: 3 ticks -> "<rcs> <issues filed> <briefs changed>"
  local n rcs="" diff=0
  : >"$T/file.log"; : >"$T/tick.out"
  for n in 1 2 3; do
    brief box-a "$2"; cp "$B/$2.md" "$T/before"
    enq "$@"; rcs+="$?"; cat "$T/enq.out" >>"$T/tick.out"
    cmp -s "$T/before" "$B/$2.md" || diff=$((diff + 1))
  done
  echo "$rcs $(filed) $diff"
}
shut() { HUB_DIR="$T/hub" "$T/bin/hub" ask "$1" --fleet main --id "$2" --by c-009@box-b --reason 'not tonight' >/dev/null; }
n=30
for how in "done done" "decline declined" "dead dead"; do
  ask "$(id $n)" "night-$n"; shut "${how% *}" "$(id $n)"
  got="$(tick15 "$(id $n)" "night-$n")"
  [[ "$got" == "333 0 0" && "$(field "$(id $n)" state)" == "${how#* }" ]] &&
    [[ "$(grep -c "^WARN ask 8780$(printf %04d $n): spool: hub refused: ask_closed (already ${how#* } by c-009@box-b: not tonight)$" "$T/tick.out")" == 3 ]] &&
    pass "15. a ${how#* } ask, 3 ticks: rc 3 and the hub's own line each, no issue, the brief as it was" || fail "15. ${how#* }: $got $(cat "$T/tick.out")"
  n=$((n + 1))
done
got="$(tick15 "$(id 30)" night-30 DRY_RUN=1)"
[[ "$got" == "333 0 0" ]] && ! grep -q 'would' "$T/tick.out" && pass "15. ... DRY_RUN=1 refuses it the same, files nothing" || fail "15. dry: $got $(cat "$T/tick.out")"
ask "$(id 33)" night-30; : >"$T/file.log"; brief box-a night-30; enq "$(id 33)" night-30; rc=$?
[[ $rc == 0 && "$(filed)" == 1 && "$(field "$(id 33)" state)" == queued ]] &&
  pass "15. CONTROL: the same slug under a new ask id is queued, its issue filed" || fail "15. new id: rc=$rc filed=$(filed) $(cat "$T/enq.out")"
HUB_DIR="$T/hub" "$T/bin/hub" ask ack --fleet main --id "$(id 33)" --by c-001@box-a >/dev/null
got="$(tick15 "$(id 33)" night-30)"
[[ "${got#* }" == "0 3" ]] && grep -qx "Issue: $(field "$(id 33)" issue_key)" "$B/night-30.md" &&
  pass "15. CONTROL: a row placed and running: its key goes back into the brief, nothing filed" || fail "15. placed: $got $(cat "$T/tick.out")"
# the hub goes silent after the enqueue's first reads: refused, nothing filed
ask "$(id 34)" night-34; : >"$T/file.log"; brief box-a night-34; cp "$B/night-34.md" "$T/before"
on box-a 'spl_spawn_q_enqueue_after() { touch "$HUB_DIR/down"; }; do_spl_spawn_enqueue' ASK_ID="$(id 34)" SPAWN_CLASS=bug SPAWN_PLACE=claude:night-34 >"$T/enq.out" 2>&1; rc=$?
rm -f "$T/hub/down"
[[ $rc == 1 && "$(filed)" == 0 ]] && grep -q 'FATAL ask not queued: the hub did not answer' "$T/enq.out" && cmp -s "$T/before" "$B/night-34.md" &&
  pass "15. a hub that does not answer the read: refused, nothing filed, the brief as it was" || fail "15. down: rc=$rc filed=$(filed) $(cat "$T/enq.out")"

echo "spl-spawn-queue-issue: $fails failure(s)"
(( fails == 0 ))
