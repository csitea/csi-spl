#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8520 (the hub half of SPL-8503): a queued row carries its issue
#          key and its brief, and a placer on ANOTHER box reads the brief from
#          the hub. Measured on deb before (origin/master c5e3c97a0, n=47):
#          every queued row had writer_box=sat, an empty issue_key and its
#          brief only in sat's briefs dir, so every placer not on sat was
#          blind to it. Two fake boxes share one hub stub (the cross-box
#          test's, spl-spawn-place-cross-box.tst.sh) whose queue op stores
#          --issue and blobs --brief as `spool ask queue` does; its read door
#          (SPAWN_BRIEF_FETCH_CMD) serves a blob an ask names.
#   1. box-b queues a row whose brief is only on box-b: the hub row carries
#      issue_key SPL-8520 and brief_sha = the sha256 of the brief
#   2. RED CONTROL: box-a (the holder) with the fetch off (SPAWN_BRIEF_FETCH=0,
#      the behaviour before) holds it, "it was queued on box-b", launches nothing
#   3. box-a with the fetch: the brief lands in box-a's briefs dir, byte for
#      byte (then the launch's Ask-Topic: line), mode 0660, and box-a
#      launches the row
#   4. a blob whose bytes do not hash to the row's brief_sha is refused: one
#      WARN line, no file written, the row held as before
#   5. a brief already here is never overwritten by the fetch; one that names
#      no issue gains the row's key (SPL-8780)
#   6. a hub or desk binary without --issue/--brief: the enqueue WARNs and
#      queues the row without them (never a lost row)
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
export WORK_WINDOW_FORCE=open
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"

# The hub stub (spl-spawn-place-archived-brief.tst.sh's, trimmed), plus the
# ack's compare-and-set: an acked row another holder acked -> ask_held (409).
# RACE_ACK_BY: that holder acks a queued row just before this ack lands.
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
def save(): json.dump(rows, open(path, "w"))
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
        print("hub refused: ask_closed (409): already %s by %s: %s" % (r["state"], r["closed_by"], r["reason"]), file=sys.stderr); sys.exit(1)
    if op == "ack":
        race = os.environ.get("RACE_ACK_BY", "")
        if race and r["state"] == "queued": r["state"], r["acked_by"] = "acked", race; save()
        if r["state"] == "acked" and r["acked_by"] != kv["by"]:
            print("hub refused: ask_held (409): acked by %s" % r["acked_by"], file=sys.stderr); sys.exit(1)
        r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "queue":
        if (kv.get("issue") or kv.get("brief")) and os.environ.get("HUB_OLD"):
            print("flag provided but not defined: -brief", file=sys.stderr); sys.exit(1)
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
# MID_TICK: a command line run once the tick has read the queue (case 6)
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${MID_TICK:-}" ] || eval "$MID_TICK" >/dev/null\necho 12\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
printf '#!/usr/bin/env bash\necho "pick=box-a reason=below its low mark"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf '#!/usr/bin/env bash\nprintf "issue-status\\t%%s\\twip\\n" "$1"\n' >"$T/bin/istatus"; chmod +x "$T/bin/istatus"
# the hub's file read door: any box reads a blob an ask names (SPL-8520)
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncat "$HUB_DIR/blobs/$1"\n' >"$T/bin/fetch"; chmod +x "$T/bin/fetch"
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
    "LI_HUB_STATUS_CMD=$T/bin/istatus" "SPAWN_GROUP_DIR=$T/groups" "HOLDS_LOG=$T/holds.log" "SPAWN_BRIEF_FETCH_CMD=$T/bin/fetch"
}
on() {  # BOX ACTION [env...]
  local b="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$b")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place spl-spawn-brief-fetch; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    [[ -z "${SHARE_JSON:-}" ]] || spl_spawn_share() { printf "%s" "$SHARE_JSON"; }
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
brief() {  # BOX SLUG
  # an R7 seat brief (claim-seat-reviewer) asks for the review: first line, or the enqueue refuses it (SPL-8443)
  # shellcheck disable=SC2016 # the backticks are the brief's literal text
  printf 'Issue: SPL-8520\nKind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: 7c0de153-0000-4000-8000-000000007310\nbrief\n%s\n' \
    'ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<session log>`' >"$T/$1/briefs/$2.md"
}
# queue ID with SLUG from BOX, AGO seconds ago (the hub's enqueued_at)
queue() {  # BOX ID SLUG AGO
  HUB_DIR="$T/hub" SPOOL_DESK_BOX="$1" HUB_SKEW="-$4" "$T/bin/hub" ask put --fleet main --id "$2" --kind task --role orch \
    --from "c-002@$1" --topic dispatch-7c0de153 --summary "SPAWN REQUEST $3" >/dev/null
  on "$1" do_spl_spawn_enqueue ASK_ID="$2" SPAWN_CLASS=bug SPAWN_PLACE="claude:$3" HUB_SKEW="-$4" "${@:5}" >"$T/enq.out" 2>&1
}
tick() {  # BOX [env...]
  local b="$1"; shift
  rm -f "${T:?}/${b:?}/spool/asks/.place.last"
  on "$b" do_spl_spawn_place "$@"
}
launches() { grep -c " $1\$" "$T/launch.log" 2>/dev/null; }

B1=85200001-0000-4000-8000-000000000001 B2=85200002-0000-4000-8000-000000000002
B3=85200003-0000-4000-8000-000000000003 B4=85200004-0000-4000-8000-000000000004

# 1. the row queued on box-b carries its issue key and brief sha --------------
brief box-b far-row
queue box-b "$B1" far-row 3600
want="$(sha256sum "$T/box-b/briefs/far-row.md" | cut -d' ' -f1)"
[[ "$(field "$B1" state)" == queued && "$(field "$B1" writer_box)" == box-b && "$(field "$B1" issue_key)" == SPL-8520 &&
  "$(field "$B1" brief_sha)" == "$want" ]] &&
  pass "1. the queued row carries issue_key SPL-8520 and brief_sha ${want:0:12} (the brief's sha256)" ||
  fail "1. row: $(hubrow "$B1") $(cat "$T/enq.out")"

# 2. RED CONTROL: the fetch off, the holder is blind to it ---------------------
: >"$T/launch.log"
out="$(tick box-a LAUNCH_ID=c-901 SPAWN_BRIEF_FETCH=0 2>&1)"
[[ ! -e "$T/box-a/briefs/far-row.md" && "$(launches far-row)" == 0 ]] && grep -q "far-row.md is not under .*it was queued on box-b" <<<"$out" &&
  pass "2. RED CONTROL: the fetch off, box-a holds the row (queued on box-b) and launches nothing" ||
  fail "2. control: launches=$(launches far-row) $(grep -i far-row <<<"$out" | sed -n 1,3p)"

# 3. the fetch: the brief comes from the hub and box-a places the row --------
out="$(tick box-a LAUNCH_ID=c-902 2>&1)"
f="$T/box-a/briefs/far-row.md"
# the launch then appends its Ask-Topic: line (spl_spawn_place_take), so the brief is the file's head
head -c "$(stat -c %s "$T/box-b/briefs/far-row.md")" "$f" | cmp -s - "$T/box-b/briefs/far-row.md" && [[ "$(stat -c %a "$f")" == 660 ]] &&
  grep -q "ask ${B1:0:8}: its brief far-row.md came from the hub (blob ${want:0:12}, queued on box-b)" <<<"$out" &&
  pass "3. the brief came from the hub into box-a's briefs dir, byte for byte, mode 0660" ||
  fail "3. fetch: $(ls -l "$T/box-a/briefs" 2>&1) $(grep -i 'far-row\|brief' <<<"$out" | sed -n 1,5p)"
[[ "$(launches far-row)" == 1 ]] && grep -q "^box-a .*far-row" "$T/launch.log" &&
  pass "3. box-a, not the box that queued it, launches the row" || fail "3. launch: $(cat "$T/launch.log") $(tail -5 <<<"$out")"

# 4. a blob that is not the row's brief is refused ---------------------------
brief box-b bent-row
queue box-b "$B2" bent-row 3600
sha="$(field "$B2" brief_sha)"
echo "tampered" >"$T/hub/blobs/$sha"
out="$(tick box-a LAUNCH_ID=c-903 2>&1)"
[[ ! -e "$T/box-a/briefs/bent-row.md" && "$(launches bent-row)" == 0 ]] && ! compgen -G "$T/box-a/briefs/*.fetch.*" >/dev/null &&
  grep -q "WARN ask ${B2:0:8}: its brief bent-row.md is not here and the hub blob ${sha:0:12} did not come: the bytes hash to" <<<"$out" &&
  pass "4. a blob whose bytes are not the brief_sha is refused: one WARN, no file, nothing launched" ||
  fail "4. tampered: $(ls "$T/box-a/briefs") launches=$(launches bent-row) $(grep -i bent <<<"$out" | sed -n 1,3p)"

# 5. a brief already here is never overwritten -------------------------------
HUB_DIR="$T/hub" "$T/bin/hub" ask decline --fleet main --id "$B2" --by c-001@box-a --reason test >/dev/null 2>&1
brief box-b near-row
queue box-b "$B3" near-row 3600
echo "box-a's own copy" >"$T/box-a/briefs/near-row.md"
out="$(tick box-a LAUNCH_ID=c-904 2>&1)"
# (SPL-8780: the placer adds the row's Issue: key to a copy that names none, so the row launches)
[[ "$(head -2 "$T/box-a/briefs/near-row.md")" == "box-a's own copy"$'\nIssue: SPL-8520' ]] && ! grep -q "near-row.md came from the hub" <<<"$out" &&
  pass "5. a brief already in box-a's briefs dir is kept; it only gains the row's Issue: key" || fail "5. overwrite: $(cat "$T/box-a/briefs/near-row.md")"

# 6. an old hub or desk binary: queued without the two fields ---------------
brief box-b old-row
queue box-b "$B4" old-row 3600 HUB_OLD=1
[[ "$(field "$B4" state)" == queued && -z "$(field "$B4" brief_sha)" ]] &&
  grep -q "WARN ask ${B4:0:8}: the hub did not take its issue key and brief blob: queued without them" "$T/enq.out" &&
  pass "6. a hub without --issue/--brief: one WARN, the row is queued without them" ||
  fail "6. old hub: $(hubrow "$B4") $(cat "$T/enq.out")"

echo "spl-spawn-brief-fetch: $fails failure(s)"
(( fails == 0 ))
