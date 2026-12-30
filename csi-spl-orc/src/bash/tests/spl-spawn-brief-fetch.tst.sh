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
# SPL-9386: a box whose never_workspaces lists a row's workspace fetches none
# of its brief (box-a refuses ws-x; the hub's answer per discussion is a stub):
#   7. RED CONTROL (on 64395faef8 the brief lands on box-a): two ticks read no
#      byte of the blob, leave no file, launch nothing, log one line with no
#      slug and no BRIEF-MISSING, ask the workspace once; the row behind it
#      launches in the same tick; box-b's home placer places the refused row
#   8. workspace unknown (the hub is silent, or the row has no topic id):
#      refused too, asked again only after SPAWN_BRIEF_WS_RETRY_MIN, fetched
#      once the hub names an allowed one
#   9. a box with no list: fetched as before, the workspace read 0 times;
#      limits that do not read: refused, also with 0 reads
#  10. at most SPAWN_BRIEF_WS_MAX workspace reads a tick, none past
#      SPAWN_BRIEF_WS_BUDGET seconds
#  11. PRIO-01: a refused priority 1 row that waits on SPL-77 keeps that hold
#      on the hub, its prerequisite launches, the unrelated row holds; a
#      refused prerequisite is still exempt by its issue_key
#  12. a refused row box-a itself queued holds, it is not handed off (a
#      declined ask cannot be queued again)
#  13. the other readers of the blob (spl_spawn_q_issue_reuse, _drop, the
#      back-fill) read no byte of a refused row's brief (CONTROL: with no list
#      each one reads it)
# SPL-9986: do_spl_spawn_brief_fetch, the every-minute run of the cron brief-fetch:
#  14. a local file with an old checksum on a box that did not write the row is
#      replaced by the blob (RED on 651e3f8a6d: no such action, the file stays),
#      the old text kept as .old; a missing one is fetched; a second run and a
#      file that only gained the placer's key lines change nothing
#  15. CONTROLS, the file stays: a blob with a wrong hash; the box that wrote
#      it (one line names it); an acked row; the placer holds its lock
#  16. the holder's note: from the second run on, once per row; again after a
#      failed send; a row with no blob is named by its writer's box only; a row
#      pinned to a box that may not hold it
#  17. two rows, one slug: the newest row's brief, and it stays
#  18. off by default, the hub down, a bad cnf: one line each, nothing written;
#      DRY_RUN=1 lists; the cron script refuses a worktree and is silent when off
#  19. a brief edited after its enqueue and copied to box-a by hand: the hub's
#      copy wins there (the edit kept as .old), the writer's box keeps the edit
#      and names it; queued again, the edit reaches box-a (RED as 14)
# SPL-10077, an alert's row (8392c44b) that one box could not start held 35 others there:
#  20. the row do_spl_alert_issue_tick queues (its own spl_ai_lane, the real
#      enqueue): its brief is on the hub, and box-a, which refuses an unknown
#      workspace, fetches it, because the row names the alert's own topic, as its
#      brief does (RED on c9b464b3b6: the row named ALERT_ISSUE_DISCUSSION, whose
#      workspace box-a cannot read)
#  21. a priority 3 row whose brief box-a refuses holds no priority 4 row there
#      (RED on c9b464b3b6). CONTROLS, the priority 4 row waits: the refused row is
#      priority 1; its workspace is not read yet; its brief is on box-a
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
printf '#!/usr/bin/env bash\necho "$1" >>"$HUB_DIR/fetch.log"\ncat "$HUB_DIR/blobs/$1"\n' >"$T/bin/fetch"; chmod +x "$T/bin/fetch"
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
    # the workspaces of a discussion on the hub (SPL-9386): "<uuid> <workspace>" lines
    [[ -z "${WS_MAP:-}" ]] || { declare -F spl_box_limits >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
      spl_topic_workspaces() { echo "$1" >>"$WS_MAP.calls"; local w; w="$(sed -n "s/^$1 //p" "$WS_MAP")"; [[ -n "$w" ]] && echo "$w"; }; }
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
brief() {  # BOX SLUG
  # an R7 seat brief (claim-seat-reviewer) asks for the review: first line, or the enqueue refuses it (SPL-8443)
  # shellcheck disable=SC2016 # the backticks are the brief's literal text
  printf 'Issue: SPL-8520\nKind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: 7c0de153-0000-4000-8000-000000007310\nbrief %s\n%s\n' \
    "$2" 'ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<session log>`' >"$T/$1/briefs/$2.md"
}
# queue ID with SLUG from BOX, AGO seconds ago (the hub's enqueued_at)
queue() {  # BOX ID SLUG AGO
  HUB_DIR="$T/hub" SPOOL_DESK_BOX="$1" HUB_SKEW="-$4" "$T/bin/hub" ask put --fleet main --id "$2" --kind task --role orch \
    --from "c-002@$1" --topic dispatch-7c0de153 ${DISC:+--discussion "$DISC"} --summary "SPAWN REQUEST $3" >/dev/null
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

# SPL-9386 --------------------------------------------------------------------
echo '[]' >"$T/hub/main.json"
export WS_MAP="$T/ws.map" SPL_PRIVATE_CNF="$T/no-overlay.yaml"
DX=0a000000-0000-4000-8000-00000000000a DA=0b000000-0000-4000-8000-00000000000b DQ=0c000000-0000-4000-8000-00000000000c
printf '%s\n' "$DX ws-x" "$DA ws-a" >"$WS_MAP"
lim() { printf 'env:\n  box:\n    pick:\n      per_box: %s\n' "$1" >"$T/$2"; }
lim '{box-a: {never_workspaces: [ws-x]}}' list.yaml; lim '{box-b: {never_workspaces: [ws-x]}}' other.yaml
lim '{box-a: {never_workspaces: 7}}' bad.yaml
export BOX_PICK_CNF="$T/list.yaml"
n() { if [[ -e "$1" ]]; then wc -l <"$1" | tr -d ' '; else echo 0; fi; }
reset() { rm -f "$WS_MAP.calls" "$T/hub/fetch.log" "$T/launch.log" "$T/box-a/spool/asks/.place."*; echo '[]' >"$T/hub/main.json"; rm -f "$T"/box-?/briefs/*; }
row() { brief "$1" "$3"; DISC="$4" queue "$1" "$2" "$3" 3600; }  # BOX ID SLUG DISCUSSION
setf() { jq -c --arg i "$1" --argjson v "$2" 'map(if .ask_id == $i then . + $v else . end)' "$T/hub/main.json" >"$T/m" && mv "$T/m" "$T/hub/main.json"; }
id() { printf '9386%04d-0000-4000-8000-000000000000' "$1"; }

# 7.
reset; row box-b "$(id 1)" secret-row "$DX"; row box-b "$(id 2)" open-row "$DA"
o1="$(tick box-a 2>&1)"; o2="$(tick box-a 2>&1)"
sha="$(field "$(id 1)" brief_sha)"
[[ -z "$(find "$T/box-a/briefs" -name '*secret-row*')" ]] && ! grep -q "$sha" "$T/hub/fetch.log" &&
  pass "7. a row of a refused workspace: no file, no temp file, no byte read from the hub" ||
  fail "7. $(ls "$T/box-a/briefs") fetch.log: $(cat "$T/hub/fetch.log")"
[[ "$(grep -c "INFO ask 93860001: its brief is not fetched to box-a: its workspace never runs on box-a" <<<"$o1"$'\n'"$o2")" == 1 ]] &&
  pass "7. one log line with the ask id and the reason, once over two ticks" || fail "7. log: $o1 -- $o2"
! grep -q "secret-row" <<<"$o1$o2" && ! grep -q "secret-row" "$T/box-a/spool/asks/.place.wait" &&
  pass "7. no line of the ticks names the slug, no WARN of a missing brief" || fail "7. slug: $(grep secret-row <<<"$o1$o2")"
q="$(on box-a do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 2>&1)"
[[ "$q" != *BRIEF-MISSING* ]] && grep -q "^WAIT 93860001 its brief is kept off box-a: " <<<"$q" &&
  pass "7. the queue view: a WAIT line with the reason, no BRIEF-MISSING" || fail "7. view: $q"
[[ "$(launches secret-row)" == 0 && "$(launches open-row)" == 1 ]] && pass "7. the row behind it launches: the queue does not stall" ||
  fail "7. launches: $(cat "$T/launch.log")"
[[ "$(grep -c "$DX" "$WS_MAP.calls")" == 1 ]] && pass "7. its workspace is read once, not once a tick" || fail "7. calls: $(cat "$WS_MAP.calls")"
tick box-b LAUNCH_ID=c-905 >/dev/null 2>&1
grep -q "^box-b .*secret-row" "$T/launch.log" && pass "7. box-b's placer places it" || fail "7. box-b: $(cat "$T/launch.log")"

# 8.
reset; row box-b "$(id 3)" quiet-row "$DQ"; row box-b "$(id 4)" topicless-row ""
setf "$(id 4)" '{"discussion": ""}'  # the enqueue puts its brief's discussion on the row (SPL-9316): a row queued before that has none
o1="$(tick box-a 2>&1)"; o2="$(tick box-a 2>&1)"
[[ -z "$(ls "$T/box-a/briefs")" && "$(n "$T/hub/fetch.log")" == 0 && "$(grep -c "a lane whose workspace is unknown never runs on box-a" <<<"$o1$o2")" == 2 ]] &&
  pass "8. workspace unknown, or no topic id: refused, one line per row" || fail "8. $(ls "$T/box-a/briefs") $o1 -- $o2"
echo "$DQ ws-a" >>"$WS_MAP"
[[ "$(n "$WS_MAP.calls")" == 1 ]] && pass "8. an unknown one is not asked again within the retry time" || fail "8. calls $(cat "$WS_MAP.calls")"
tick box-a SPAWN_BRIEF_WS_RETRY_MIN=0 >/dev/null 2>&1
[[ -s "$T/box-a/briefs/quiet-row.md" && ! -e "$T/box-a/briefs/topicless-row.md" ]] &&
  pass "8. the hub names an allowed workspace later: fetched then" || fail "8. retry: $(ls "$T/box-a/briefs")"

# 9.
reset; row box-b "$(id 5)" plain-row "$DX"
tick box-a BOX_PICK_CNF="$T/other.yaml" >/dev/null 2>&1
[[ -s "$T/box-a/briefs/plain-row.md" && "$(n "$WS_MAP.calls")" == 0 && ! -e "$T/box-a/spool/asks/.place.brief-skip" ]] &&
  pass "9. box-a has no list (box-b has): fetched as before, 0 workspace reads" || fail "9. $(ls "$T/box-a/briefs") calls=$(n "$WS_MAP.calls")"
reset; row box-b "$(id 6)" bad-row "$DA"
o1="$(tick box-a BOX_PICK_CNF="$T/bad.yaml" 2>&1)"
[[ -z "$(ls "$T/box-a/briefs")" && "$(n "$WS_MAP.calls")" == 0 ]] && grep -q "the limits of box-a do not read" <<<"$o1" &&
  pass "9. limits that do not read are no permission: refused, 0 workspace reads" || fail "9. bad: $(ls "$T/box-a/briefs") $o1"

# 10.
reset
for i in 11 12 13; do printf '0d%06d-0000-4000-8000-000000000000 ws-x\n' "$i" >>"$WS_MAP"; row box-b "$(id "$i")" "cap-$i" "$(printf '0d%06d-0000-4000-8000-000000000000' "$i")"; done
tick box-a SPAWN_BRIEF_WS_MAX=2 >/dev/null 2>&1; c1="$(n "$WS_MAP.calls")"
tick box-a SPAWN_BRIEF_WS_MAX=2 >/dev/null 2>&1; c2="$(n "$WS_MAP.calls")"
[[ "$c1 $c2" == "2 3" && -z "$(ls "$T/box-a/briefs")" ]] && pass "10. 3 rows, 2 reads a tick: 2 then 1, none fetched meanwhile" || fail "10. calls $c1 then $c2"
reset; row box-b "$(id 14)" cap-0 "$DX"
tick box-a SPAWN_BRIEF_WS_BUDGET=0 >/dev/null 2>&1
[[ "$(n "$WS_MAP.calls")" == 0 && -z "$(ls "$T/box-a/briefs")" ]] && pass "10. the time budget spent: no read begun, the row stays refused" || fail "10. budget: $(n "$WS_MAP.calls")"

# 11.
reset; row box-b "$(id 21)" p1-row "$DX"; row box-a "$(id 22)" pre-row "$DA"; row box-a "$(id 23)" low-row "$DA"
sed -i 's/SPL-8520/SPL-77/' "$T/box-a/briefs/pre-row.md"
setf "$(id 21)" '{"priority": 1, "hold_reason": "held: waiting on SPL-77 (SPL-77): not landed"}'; setf "$(id 22)" '{"issue_key": "SPL-77"}'
row box-b "$(id 24)" p1-anchor "$DX"; setf "$(id 24)" '{"priority": 1}'  # one that can start, so the gate holds low-row
o1="$(tick box-a 2>&1)"
[[ "$(launches pre-row)" == 1 && "$(launches low-row)" == 0 && "$(launches p1-row)" == 0 ]] &&
  pass "11. PRIO-01: the refused row's prerequisite launches, the unrelated row holds" || fail "11. $(cat "$T/launch.log") $o1"
[[ "$(field "$(id 21)" hold_reason)" == "on box-b: held: waiting on SPL-77 (SPL-77): not landed"*"its brief is kept off box-a: "* ]] &&
  pass "11. the refused row's After: hold stays on the hub" || fail "11. hold: $(field "$(id 21)" hold_reason)"
reset; row box-a "$(id 25)" p1-here "$DA"; echo "After: SPL-78" >>"$T/box-a/briefs/p1-here.md"; setf "$(id 25)" '{"priority": 1}'
row box-b "$(id 26)" pre-far "$DX"; setf "$(id 26)" '{"issue_key": "SPL-78"}'; row box-b "$(id 27)" low-far "$DX"
# It counts as priority 1 itself (SPL-9674), so the gate lets it through and holds low-far; where it does not (own: the
# rows at their own priority), the exemption does.
# shellcheck disable=SC2016 # expanded in the child shell
o1="$(on box-a 'spl_asks_init >/dev/null; r="$(spl_spawn_q_rows)"; spl_spawn_brief_fetch "$r" 2>/dev/null
  at() { jq -c --arg i "$1" ".[] | select(.ask_id == \$i)" <<<"$2"; }
  gate() { spl_spawn_q_p1_r "$1"; for i in "$PRE" "$LOW"; do if spl_spawn_q_p1_holds "$(at "$i" "$1")"; then printf "held "; else printf "free "; fi; done; }
  echo "counted=$(jq -r "\"\(.priority) \(.counts_by)\"" <<<"$(at "$PRE" "$r")") gate=$(gate "$r")"
  own="$(jq -c "map(if .counts_by then .priority = .row_priority | del(.counts_by, .row_priority) else . end)" <<<"$r")"
  spl_spawn_q_p1_r "$own"; echo "ex=$SPL_SPAWN_P1_EXEMPT"' PRE="$(id 26)" LOW="$(id 27)" 2>&1)"
[[ "$o1" == *"counted=1 $(id 25) gate=free held "* ]] && pass "11. a refused prerequisite counts as priority 1 by its issue_key: not held, an unrelated row is" ||
  fail "11. counted: $o1"
[[ "$o1" == *"ex=$(id 26)" && ! -e "$T/box-a/briefs/pre-far.md" ]] && pass "11. a refused prerequisite is exempt by its issue_key" || fail "11. exempt: $o1"

# 12.
reset; row box-a "$(id 31)" own-row "$DX"; rm -f "$T/box-a/briefs/own-row.md"
: >"$T/send.log"; o1="$(tick box-a 2>&1)"
[[ "$(field "$(id 31)" state)" == queued && ! -s "$T/box-a/spool/asks/.place.handed" && -z "$(ls "$T/box-a/briefs")" ]] && ! grep -q own-row "$T/send.log" &&
  pass "12. a refused row box-a queued itself stays queued, handed to nobody" || fail "12. $(hubrow "$(id 31)") $(cat "$T/send.log") $o1"

# 13.
reset; row box-b "$(id 41)" drop-row "$DX"; r="$(hubrow "$(id 41)")"
echo "no key" >"$T/keyless.md"
readers() {  # CNF -> the blob reads of each caller
  local a out=""
  # shellcheck disable=SC2016 # expanded in the child shell
  for a in 'spl_spawn_q_issue_reuse "$ROW" "$KEYLESS"' 'spl_spawn_q_issue_drop "$ROW" c-001@box-a test' 'spl_spawn_q_backfill_row "$ROW" c-001@box-a 1 "$BF"'; do
    rm -f "$T/hub/fetch.log"; echo "no key" >"$T/keyless.md"; mkdir -p "$T/bf"
    on box-a 'spl_asks_init >/dev/null; source "$PROJ_PATH/src/bash/run/spl-spawn-queue-issue.func.sh"; source "$PROJ_PATH/src/bash/run/spl-spawn-queue-issue-backfill.func.sh"; spl_spawn_q_issue_load; '"$a" \
      ROW="$r" KEYLESS="$T/keyless.md" BF="$T/bf" BOX_PICK_CNF="$T/$1" >"$T/readers.out" 2>&1
    out+="$(n "$T/hub/fetch.log") "
  done
  echo "${out% }"
}
c1="$(readers other.yaml)"; c2="$(readers list.yaml)"
[[ "$c1" == "1 1 1" ]] && pass "13. CONTROL: with no list each other reader reads the blob" || fail "13. control: $c1 $(cat "$T/readers.out")"
[[ "$c2" == "0 0 0" ]] && pass "13. refused: none of them reads it" || fail "13. refused: $c2 $(cat "$T/readers.out")"

# SPL-9986 --------------------------------------------------------------------
printf 'env:\n  box:\n    brief_fetch: {boxes: [box-a]}\n' >"$T/on.yaml"; printf 'env:\n  box:\n    brief_fetch: {boxes: 7}\n' >"$T/bad-on.yaml"; printf 'env:\n  box:\n    brief_fetch: {boxes: [all]}\n' >"$T/all.yaml"
export BOX_PICK_CNF="$T/other.yaml"
bf() { local b="$1"; shift; on "$b" do_spl_spawn_brief_fetch BRIEF_FETCH_CNF="$T/on.yaml" DRY_RUN=0 "$@" 2>&1; }
A="$T/box-a/briefs" B="$T/box-b/briefs"
notes() { grep -c ' note brief-fetch ' "$T/send.log"; }

# 14.
reset; : >"$T/send.log"; row box-b "$(id 51)" old-sum "$DA"; row box-b "$(id 52)" not-here "$DA"
echo "an old text" >"$A/old-sum.md"; o1="$(bf box-a)"
cmp -s "$A/old-sum.md" "$B/old-sum.md" && [[ "$(stat -c %a "$A/old-sum.md")" == 660 && "$(cat "$A/old-sum.md.old")" == "an old text" ]] &&
  pass "14. a local file with an old checksum is replaced by the blob, mode 0660, the old text kept" || fail "14. $(ls -la "$A") $o1"
cmp -s "$A/not-here.md" "$B/not-here.md" && pass "14. a missing one is fetched" || fail "14. missing: $o1"
printf '\nAsk-Topic: %s\n' "$DA" >>"$A/old-sum.md"; rm -f "$T/hub/fetch.log"; bf box-a >/dev/null; o2="$(bf box-a)"
[[ "$(tail -1 "$A/old-sum.md")" == "Ask-Topic: $DA" && "$(n "$T/hub/fetch.log")" == 0 && -z "$o2" && "$(notes)" == 0 ]] &&
  pass "14. run again: nothing read, written or sent, the placer's key line stays" || fail "14. again: $(n "$T/hub/fetch.log") reads, $(notes) notes, $o2"
# SPL-10083: the Workspace: line the enqueue adds for a topic of another
# workspace is a placer's line too. RED without it: the brief is replaced.
printf 'Workspace: acme\nIssue: SPL-9\n' >>"$A/old-sum.md"; rm -f "$T/hub/fetch.log"; o2="$(bf box-a)"
[[ "$(tail -2 "$A/old-sum.md")" == $'Workspace: acme\nIssue: SPL-9' && "$(n "$T/hub/fetch.log")" == 0 && -z "$o2" ]] &&
  pass "14. SPL-10083: a Workspace: line among the placer's lines: kept, nothing read" || fail "14. workspace line: $(n "$T/hub/fetch.log") reads, $o2 / $(tail -3 "$A/old-sum.md")"

# 15.
reset; : >"$T/send.log"; for i in 1 2 3 4; do row box-b "$(id "6$i")" "keep-$i" "$DA"; echo mine >"$A/keep-$i.md"; done
echo tampered >"$T/hub/blobs/$(field "$(id 61)" brief_sha)"; setf "$(id 62)" '{"writer_box": "box-a"}'; setf "$(id 63)" '{"state": "acked", "acked_by": "c-001@box-a"}'
exec 8>>"$T/box-a/spool/asks/.place.lock"; flock 8; o1="$(bf box-a BRIEF_FETCH_LOCK_S=0)"; o2="$(cat "$A"/keep-?.md | sort -u)"; flock -u 8
[[ "$o2" == mine ]] && pass "15. a wrong hash, the writer's own box, an acked row, the placer's lock: each file stays" || fail "15. $(head -1 "$A"/keep-?.md) $o1"
o1="$(bf box-a)"; cmp -s "$A/keep-4.md" "$B/keep-4.md" && [[ "$(cat "$A/keep-1.md" "$A/keep-2.md" "$A/keep-3.md" | sort -u)" == mine && -z "$(find "$A" -name '.*.new*')" ]] &&
  pass "15. the lock free again: that one is replaced, no temp file is left" || fail "15. after: $(ls -A "$A") $o1"
[[ "$(notes)" == 1 && "$(grep -o 'WARN ask' "$T/send.log" | wc -l)" == 2 ]] && grep -q "^c-001 c-002 note brief-fetch .*keep-1.md .*the bytes hash to.*keep-2.md on box-a, the box that wrote it, .*kept" "$T/send.log" &&
  pass "15. the wrong hash and the writer's file: a line each, in one note to the holder" || fail "15. note: $(cat "$T/send.log")"

# 16.
bf box-a >/dev/null; [[ "$(notes)" == 1 ]] && pass "16. a third run sends nothing again" || fail "16. again: $(cat "$T/send.log")"
reset; : >"$T/send.log"; rm -f "$T"/box-?/spool/asks/.brief-fetch.told; row box-a "$(id 71)" no-blob "$DA"; setf "$(id 71)" '{"brief_sha": ""}'
row box-b "$(id 72)" far-no-blob "$DA"; setf "$(id 72)" '{"brief_sha": ""}'; row box-b "$(id 73)" hand-box-a-kept-off "$DX"
bf box-a BOX_PICK_CNF="$T/list.yaml" >/dev/null; a="$(notes)"; o1="$(bf box-a BOX_PICK_CNF="$T/list.yaml" SPAWN_QUEUE_SEND=/bin/false SPAWN_SHARE_DISPATCH=none@box-a)"; b="$(notes)"
bf box-a BOX_PICK_CNF="$T/list.yaml" >/dev/null
[[ "$a$b$(notes)" == 001 && "$o1" == *"did not reach the dispatch holder"* ]] && pass "16. not on the first run; a send that failed is tried again, then sent once" || fail "16. $a $b $(notes): $o1"
grep -q " no-blob.md is not on the hub" "$T/send.log" && grep -q "pinned to box-a, which may not hold its brief" "$T/send.log" && ! grep -q far-no-blob "$T/send.log" &&
  pass "16. no blob: named by its writer's box; a pin to a box that may not hold it is named" || fail "16. lines: $(cat "$T/send.log")"

# 17.
reset; row box-b "$(id 81)" twin "$DA"; echo "newer text" >>"$B/twin.md"; DISC="$DA" queue box-b "$(id 82)" twin 60
bf box-a >/dev/null; a="$(tail -1 "$A/twin.md")"; echo old >"$A/twin.md"; bf box-a >/dev/null
[[ "$(tail -1 "$A/twin.md")" == "newer text" ]] && pass "17. two rows with one slug: the newest row's brief (first run: ${a:0:20})" || fail "17. $a / $(cat "$A/twin.md")"

# 18.
reset; row box-b "$(id 91)" off-row "$DA"; echo old >"$A/off-row.md"
o1="$(bf box-a BRIEF_FETCH_CNF="$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")"; o2="$(bf box-a BRIEF_FETCH_CNF="$T/bad-on.yaml")"
touch "$T/hub/down"; o3="$(bf box-a)"; rm -f "$T/hub/down"; o4="$(bf box-a DRY_RUN=1)"
[[ "$o1" == "INFO brief-fetch: off on box-a"* && "$o2" == "FATAL brief-fetch: env.box.brief_fetch.boxes"* && "$o3" == *"brief-fetch: the hub did not answer"* &&
  "$o4" == "WOULD REPLACE 93860091 off-row.md"* && "$(cat "$A/off-row.md")" == old ]] && pass "18. off as shipped, a bad cnf, the hub down, a dry run: one line each, nothing written" || fail "18. $o1 | $o2 | $o3 | $o4"
C="$T/x-wt/orc"; mkdir -p "$C/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/brief-fetch-cron.sh" "$C/src/bash/scripts/"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/bin/sh\necho "${SAY:-INFO brief-fetch: off on x}"\n' >"$C/run"; chmod +x "$C/run"
o1="$(bash "$C/src/bash/scripts/brief-fetch-cron.sh")"; a=$?; o2="$(BRIEF_FETCH_ALLOW_WORKTREE=1 bash "$C/src/bash/scripts/brief-fetch-cron.sh")"
o3="$(BRIEF_FETCH_ALLOW_WORKTREE=1 SAY="WARN ask x" bash "$C/src/bash/scripts/brief-fetch-cron.sh")"
[[ "$a" == 2 && "$o1" == *FATAL* && -z "$o2" && "$o3" == *"WARN ask x" ]] && pass "18. the cron script refuses a worktree, is silent when off, passes a WARN on" || fail "18. cron: $a $o1 | $o2 | $o3"

# 19.
reset; : >"$T/send.log"; row box-b "$(id 92)" edited "$DA"; cp "$B/edited.md" "$T/queued.md"
echo "an edit after the enqueue" >>"$B/edited.md"; cp "$B/edited.md" "$A/edited.md"; cp "$B/edited.md" "$T/edit.md"
bf box-a >/dev/null; for i in 1 2; do bf box-b BRIEF_FETCH_CNF="$T/all.yaml" >/dev/null; done
cmp -s "$A/edited.md" "$T/queued.md" && cmp -s "$A/edited.md.old" "$T/edit.md" && cmp -s "$B/edited.md" "$T/edit.md" && [[ "$(notes)" == 1 ]] &&
  grep -q "edited.md on box-b, the box that wrote it, .*queue the same ask again" "$T/send.log" &&
  pass "19. edited after the enqueue: the hub's copy wins on box-a, box-b keeps the edit and names it" || fail "19. $(tail -1 "$A/edited.md") / $(tail -1 "$B/edited.md") / $(cat "$T/send.log")"
DISC="$DA" queue box-b "$(id 92)" edited 0; bf box-a >/dev/null
cmp -s "$A/edited.md" "$B/edited.md" && [[ "$(tail -1 "$A/edited.md")" == "an edit after the enqueue" ]] && pass "19. the same ask queued again: the edit reaches box-a" || fail "19. again: $(tail -1 "$A/edited.md") $(cat "$T/enq.out")"

# SPL-10077 -------------------------------------------------------------------
# 20.
DN=0e000000-0000-4000-8000-00000000000e  # the hub names no workspace for it
export BOX_PICK_CNF="$T/list.yaml"
reset; mkdir -p "$T/box-b/spool/dispatch"
# shellcheck disable=SC2016 # expanded in the child shell
on box-b 'source "$PROJ_PATH/src/bash/run/spl-ask-put.func.sh"; source "$PROJ_PATH/src/bash/run/spl-alert-issue-tick.func.sh"
  spl_ai_run() { ( while [[ "$1" != -- ]]; do export "$1"; shift; done; "$2" ); }
  root="$SPOOL_ROOT" now="$(date +%s)" AI_HOLDER=c-001@box-b
  spl_ai_lane "$(jq -nc --arg t "$TOPIC" "{hash: \"22621a33\", topic: \$t, text: \"an alert\", src: \"alerts\", fp: \"alerts|x\", refs: []}")" SPL-77' \
  TOPIC="$DA" ALERT_ISSUE_DISCUSSION="$DN" ALERT_ISSUE_BRIEF_DIR="$B" ALERT_ISSUE_EPIC=SPL-8 ALERT_ISSUE_SPEC=csi-spl-doc/specs/135-work-process >"$T/enq.out" 2>&1
r="$(jq -c '.[0]' "$T/hub/main.json")"; slug="$(jq -r '.placement | sub("^claude:"; "")' <<<"$r")"; sha="$(jq -r '.brief_sha // "none"' <<<"$r")"
[[ "$slug" == alert-22621a33-* && "$sha" == "$(sha256sum <"$B/$slug.md" | cut -d' ' -f1)" ]] &&
  pass "20. the alert's row names its brief on the hub (brief_sha ${sha:0:12})" || fail "20. row: $r $(cat "$T/enq.out")"
o1="$(tick box-a 2>&1)"
[[ -s "$A/$slug.md" && "$(launches "$slug")" == 1 ]] && pass "20. box-a, which refuses an unknown workspace, fetches that brief and starts the lane" ||
  fail "20. box-a: $(ls "$A") discussion=$(jq -r .discussion <<<"$r") $(grep -i 'brief' <<<"$o1" | sed -n 1,3p)"

# 21.
low() {  # PRIORITY-OF-THE-FAR-ROW DISCUSSION [env...]: does low-row (priority 4) start on box-a?
  reset; : >"$T/launch.log"; row box-b "$(id 101)" far-row "$2"; row box-a "$(id 102)" low-row "$DA"
  setf "$(id 101)" "{\"priority\": $1}"; setf "$(id 102)" '{"priority": 4}'
  o1="$(tick box-a "${@:3}" 2>&1)"; launches low-row
}
[[ "$(low 3 "$DN")" == 1 ]] && pass "21. a priority 3 row whose brief box-a refuses holds no priority 4 row there" || fail "21. refused: $(low 3 "$DN") $(tick box-a 2>&1 | grep barrier)"
[[ "$(low 1 "$DN")" == 0 ]] && pass "21. CONTROL: at priority 1 it still holds it" || fail "21. priority 1: it started"
[[ "$(low 3 "$DN" SPAWN_BRIEF_WS_BUDGET=0)" == 0 ]] && pass "21. CONTROL: its workspace not read yet, it still holds it" || fail "21. not read yet: it started"
[[ "$(low 3 "$DA")" == 0 && "$(launches far-row)" == 1 ]] && pass "21. CONTROL: its brief comes to box-a: it starts first" || fail "21. fetched: $(cat "$T/launch.log")"

echo "spl-spawn-brief-fetch: $fails failure(s)"
(( fails == 0 ))
