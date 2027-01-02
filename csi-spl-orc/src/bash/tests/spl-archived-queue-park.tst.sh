#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_archived_queue_park (SPL-7085; owner HUM-10, t1 304a24f5,
# msg 0020748f: an archived issue "MUST be removed both from the queue and from
# the live status having lanes ... if un-archived, it would go at the back of
# the queue, based on it's prio"). Hermetic: the hub (`spool ask`), the topic
# archive read, the issue status read, the tmux read, the desks and the sender
# are stubs; the spool root is a temp dir.
#   1. PARK: a queued row of an archived topic, and one whose brief's Issue:
#      key is archived, are declined "... parked (SPL-7085)" and journaled
#      parked; the sender is told. CONTROLS: a live row stays queued; a row
#      whose topic read fails stays queued (one WARN); a dry run parks
#      nothing; a box that does not hold the orch role parks nothing.
#   2. RESTORE: the topic put back -> the row is queued again as a new ask,
#      LAST of its priority band (behind the live row that was behind it);
#      the journal line is restored and names it. The issue still archived ->
#      its row stays parked; a failed read restores nothing; a re-run
#      restores nothing twice. The key put back -> restored too.
#   3. LANES: a live lane whose open lane issue is archived is closed, its
#      unsaved work first on wip/<id>-<key> (SPL-9613); one left open is named.
#      CONTROLS: a live issue, a role seat, an ended issue, a seat on 2
#      workspaces' desks, a standing seat, a landed issue, a young archive are
#      not closed; the same seat on one desk IS (red control of the workspace rule).
#      A standing seat is left alone by the
#      one rule, spl_seat_standing: lifetime/standing alone, a "# Seat brief"
#      title, the marker in the body; the rule not loaded: no lane is read.
#      RACE: an issue put back, re-keyed, ended, re-archived or unreadable
#      once the work is saved: not closed, the wip branch stays.
#      ONE READ (part 4b): the lanes come from one hub call, $T/lanes.json (no
#      such file: a CLI that does not know it, so the cases above read per lane).
#   4. The placer's head decline of an archived topic journals the row
#      parked too, so a put-back restores it.
#   5. do_spl_archived_followup's row query skips a parked row.
#   6. W1: the placer parks a head row whose brief's Issue: key is archived
#      (its topic live), journal line before the decline; also when only
#      do_spl_spawn_place's own files are loaded (no spl_park_load).
#   7. W2: a failed issue read parks nothing (one WARN); a row whose topic is
#      put back while its other binding (the key) cannot be read stays parked;
#      a row parked by its key, that key unreadable, stays parked (one WARN).
#   8. W3: a row the placer parked first is not re-journaled nor turned
#      failed by the park pass (one parked line per ask, under the lock).
#   9. W5: a restored row keeps its flag (urgent; bypass and its owner
#      message) and lands at the back of ITS priority band: behind the
#      earlier rows of its band, ahead of the next band.
#  10. W4: archived-seats-free-cron.sh runs do_spl_archived_queue_park and
#      exits 1 when it fails.
#  11. SPL-7212: a key is read in ITS workspace. The same number answers done
#      + archived in t1 and todo in csitea (the hub reads by number in the
#      workspace it is asked): a CSI- row whose brief names `Workspace:
#      csitea` is not parked, nor one that names no workspace, nor one whose
#      workspace has no map row (one WARN each, never a t1 read); an SPL- row
#      archived in t1 still parks. RESTORE: a row parked by issue:CSI-n
#      (today's code) comes back once read in csitea; with no Workspace: line
#      it stays parked. The placer and the lanes pass read the same way.
#  12. SPL-7234: a row whose own topic is live but whose brief's Topic: /
#      Discussion: / Ask-Topic: hub uuid is archived is parked by that topic
#      (the placer's spl_spawn_place_archive_topics, SPL-7213); a spool task
#      id on a brief line is not read. RED CONTROL: origin/master before
#      SPL-7234 reads the row's own topic only and keeps it queued.
#  13. SPL-10315: a parked row whose issue is done (own) or diss (shared) is
#      not restored, its line ends finished; CONTROLS: todo, shared open.
#  14. SPL-10288: the cost, the topic and issue reads started per run.
#  15. SPL-10428: 6 queued and 5 parked rows with nothing new start ONE topic
#      and ONE issue read; a change is still acted on in the same run, as is
#      one the first read did not show. A restore refused as the hub knows no
#      discussion of it is not tried again each run, but at once when its brief
#      changes, and after an hour; any other failure is tried each run.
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
mkdir -p "$T/bin" "$T/hub" "$T/briefs" "$T/state"
export SPOOL_TEST=1
: >"$T/no-push.txt"; export WIP_NO_PUSH_FILE="$T/no-push.txt" # SPL-7844: this box's no-push list, empty

# The hub stub: `spool ask` put, list, decline, queue (positions: priority,
# then class, then time in line), as spl-spawn-queue-fixture.inc.sh's.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]
if a[0] == "lane":
    arch = os.environ["ARCH_DIR"]; open(arch + "/reads.log", "a").write(" ".join(a) + "\n")
    k = next((i for i, x in enumerate(a) if x in ("--topic", "--topics")), 0)
    if k:
        gone = open(arch + "/archived.txt").read().split(); t = [{"topic": x, **({"topic_archived_at": "2026-12-02T17:10:00Z"} if x in gone else {})} for x in a[k + 1].split(",")]
        print(json.dumps({"topics": t} if a[k] == "--topics" else {"lanes": [], **t[0]})); sys.exit(0)
    if os.path.exists(arch + "/lanes.json"): print(open(arch + "/lanes.json").read()); sys.exit(0)
    print("flag provided but not defined: -archived-issues\nUsage of lane:", file=sys.stderr); sys.exit(2)
assert a[0] == "ask"; op = a[1]; kv = {}; i = 2
while i < len(a):
    if a[i] == "--all": kv["all"] = True; i += 1
    else: kv[a[i][2:]] = a[i + 1]; i += 2
path = os.path.join(os.environ["HUB_DIR"], kv["fleet"] + ".json")
rows = json.load(open(path)) if os.path.exists(path) else []
now = time.time()
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t)) if t else ""
OPEN = ("open", "acked", "queued")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
# a discussion's priority: $HUB_DIR/prio.tsv rows "<discussion>\t<1..5>", else 3
PRIO = dict(l.rstrip("\n").split("\t") for l in open(os.path.join(os.environ["HUB_DIR"], "prio.tsv")) if "\t" in l) \
    if os.path.exists(os.path.join(os.environ["HUB_DIR"], "prio.tsv")) else {}
prio = lambda r: int(PRIO.get(r.get("discussion", ""), 3))
def positions():
    q = sorted([r for r in rows if r["state"] == "queued"], key=lambda r: (prio(r), RANK.get(r.get("class", ""), 5), r["q"], r["seq"]))
    for n, r in enumerate(q): r["position"], r["queue_len"] = n + 1, len(q)
    for r in rows:
        if r["state"] != "queued": r["position"], r["queue_len"] = 0, 0
def out(r):
    o = dict(r); o["priority"] = prio(r); o["age_s"] = int(now - r["c"])
    o["created_at"], o["enqueued_at"] = iso(r["c"]), iso(r.get("q"))
    for k in ("c", "q", "seq"): o.pop(k, None)
    return o
def save(): json.dump(rows, open(path, "w"))
def answer(sel, created=False):
    positions(); print(json.dumps({"fleet": kv["fleet"], "created": created, "asks": [out(r) for r in sel]})); sys.exit(0)
if op == "list":
    answer([r for r in rows if kv.get("all") or r["state"] in OPEN])
if op == "put":
    for r in rows:
        if r["ask_id"] == kv["id"]:
            if kv.get("discussion") and not r.get("discussion"): r["discussion"] = kv["discussion"]; save()  # fills NULL, never overwrites (spec 150 B10b)
            answer([r])
    r = {"ask_id": kv["id"], "role": kv.get("role") or "orch", "kind": kv["kind"], "from": kv["from"], "topic": kv.get("topic", ""),
         "summary": kv.get("summary", ""), "discussion": kv.get("discussion", ""), "state": "open", "closed_by": "", "reason": "",
         "placement": "", "c": now, "seq": len(rows)}
    rows.append(r); save(); answer([r], True)
for r in rows:
    if r["ask_id"] != kv["id"]: continue
    if r["state"] not in OPEN:
        print("hub refused: ask_closed (409): already %s" % r["state"], file=sys.stderr); sys.exit(1)
    if op == "decline":
        if os.environ.get("HUB_DECLINE_FAIL"): print("hub refused: internal (500)", file=sys.stderr); sys.exit(1)
        r["state"], r["closed_by"], r["reason"] = "declined", kv["by"], kv.get("reason", "")
    elif op == "queue":
        if kv.get("class"): r["class"] = kv["class"]
        r["state"] = "queued"; r.setdefault("q", now)
        if kv.get("placement"): r["placement"] = kv["placement"]
        if kv.get("flag"): r["flag"], r["flag_msg"] = kv["flag"], kv.get("flag-msg", "")
        if os.environ.get("HUB_PARKS"):  # SPL-9351: its discussion is archived, said in this answer only
            r["state"] = "paused"; save(); o = out(r); o["parked"] = os.environ["HUB_PARKS"]
            print(json.dumps({"fleet": kv["fleet"], "created": False, "asks": [o]})); sys.exit(0)
    elif op in ("ack", "done"): r["state"] = {"ack": "acked", "done": "done"}[op]
    else: print("hub refused: bad_frame (400): ask_op", file=sys.stderr); sys.exit(1)
    save(); answer([r])
print("hub refused: unknown_ask (404): no such ask in this fleet", file=sys.stderr); sys.exit(1)
STUB
chmod +x "$T/bin/hub"
# the topic archive read: a topic listed in $T/archived.txt is archived, one in
# $T/unreadable.txt answers no JSON. Like the hub's, it answers the topic's full
# id in .topic (an 8 hex id gets one), which the restore's enqueue resolves the
# brief's Topic: line with (SPL-9039, spl_spawn_q_discussion_of).
cat >"$T/bin/archived" <<'STUB'
#!/usr/bin/env bash
echo topic >>"$ARCH_DIR/starts"
grep -qx "$1" "$ARCH_DIR/unreadable.txt" 2>/dev/null && { echo "dial tcp: i/o timeout"; exit 1; }
full="$1"; [[ "$1" =~ ^[0-9a-f]{8}$ ]] && full="$1-0000-4000-8000-000000009080"
case "$1" in d[0-9]d[0-9]d[0-9]d[0-9]) full="$1-0000-4000-8000-000000007085" ;; esac  # the W5 rows' own discussions, as the hub names them (SPL-9316)
if grep -qx "$1" "$ARCH_DIR/archived.txt" 2>/dev/null; then echo '{"lanes":[],"topic":"'"$full"'","topic_archived_at":"2026-12-02T17:10:00Z"}'; else echo '{"lanes":[],"topic":"'"$full"'"}'; fi
STUB
chmod +x "$T/bin/archived"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/live"; chmod +x "$T/bin/live"
# do_spl_issue_status: $T/issues.tsv rows "<key>\t<status>[\tarchived]"; none = not_found.
# Asked in a workspace (TENANT_ID, li_hub_read's map row), $T/issues.<tenant>.tsv;
# TENANT_ID is logged to $T/ws.log.
cat >"$T/bin/istatus" <<'STUB'
#!/usr/bin/env bash
echo issue >>"$ARCH_DIR/starts"
grep -qx "$1" "$ARCH_DIR/badkeys.txt" 2>/dev/null && { echo "dial tcp: i/o timeout"; exit 0; }
printf '%s %s\n' "$1" "${TENANT_ID:-lease}" >>"$ARCH_DIR/ws.log"
f="$ARCH_DIR/issues.tsv"; [ -n "${TENANT_ID:-}" ] && f="$ARCH_DIR/issues.$TENANT_ID.tsv"
row="$(awk -F'\t' -v k="$1" '$1 == k' "$f" 2>/dev/null)"
[ -n "$row" ] || { echo "hub refused: not_found (404): no such issue"; exit 0; }
printf 'issue-status\t%s\n' "$row"
for k in ${ISSUE_STATUS_MORE:-}; do awk -F'\t' -v k="$k" '$1 == k { print "issue-status\t" $0 }' "$f"; done
STUB
chmod +x "$T/bin/istatus"
cat >"$T/bin/send" <<'STUB'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2;; --to) to="$2"; shift 2;; --kind) kind="$2"; shift 2;;
  --task) task="$2"; shift 2;; --body) body="$2"; shift 2;; --no-ask) shift;; *) shift 2;; esac; done
printf '%s %s %s %s %s\n' "$from" "$to" "$kind" "$task" "$(tr '\n' ' ' <<<"$body")" >>"$SEND_LOG"
STUB
chmod +x "$T/bin/send"
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/usr/bin/env bash\ncat "$ARCH_DIR/panes.txt"\n' >"$T/bin/panes"; chmod +x "$T/bin/panes"
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/usr/bin/env bash\nawk -v i="$1" '"'"'$1 == i { print $2 }'"'"' "$ARCH_DIR/desks.txt"\n' >"$T/bin/desks"; chmod +x "$T/bin/desks"

# the close logs its lane and takes its window away; $T/close.fail fails it
cat >"$T/bin/close" <<'STUB'
#!/usr/bin/env bash
echo "close $*" >>"$ARCH_DIR/close.log"
[ ! -e "$ARCH_DIR/close.fail" ] || exit 1
grep -v " $2\$" "$ARCH_DIR/panes.txt" >"$ARCH_DIR/panes.tmp"; mv "$ARCH_DIR/panes.tmp" "$ARCH_DIR/panes.txt"
STUB
chmod +x "$T/bin/close"

for m in pc sat; do
  mkdir -p "$T/$m/spool/dispatch"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/$m/spool/dispatch/lease.conf"
done
on() {  # <machine> <code> [env...]
  local m="$1" a="$2" box=box-desk; shift 2
  [[ "$m" == sat ]] && box=sat
  echo run >>"$T/starts"
  # shellcheck disable=SC2016 # the code runs in the child shell
  env SPOOL_ROOT="$T/$m/spool" SPOOL_BOX_ENV="$T/$m/spool/box.env" SPOOL_DESK_BOX="$box" ASKS_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 ASKS_HOLDER=c-001@box-desk SPAWN_QUEUE_SEND="$T/bin/send" ASKS_SEND="$T/bin/send" \
    ARCHIVED_PARK_SEND="$T/bin/send" SEND_LOG="$T/send.log" SPAWN_PLACE_BRIEF_DIR="$T/briefs" ARCH_DIR="$T" \
    SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" SPAWN_PLACE_PAUSED_CMD="$T/bin/live" LI_HUB_STATUS_CMD="$T/bin/istatus" \
    LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" ARCHIVED_PARK_STATE_DIR="$T/state/$m" \
    ARCHIVED_SEATS_CLOSE_CMD="$T/bin/close" ARCHIVED_SEATS_SAVE_USER="$(id -un)" ARCHIVED_SEATS_STATE_DIR="$T/state/seats" \
    ARCHIVED_PARK_FROM=c-001 SPOOL_AGENT_ID= WORK_WINDOW_FORCE=open SPOOL_WORKSPACE_REPOS_MAP="$T/ws-map.tsv" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source <(awk '"'"'/^spl_dry_run\(\) \{/,/^}/'"'"' "'"$PROJ_ROOT"'/lib/bash/funcs/spl-cloud-cnf.func.sh")
    source "'"$PROJ_ROOT"'/src/bash/run/spl-archived-queue-park.func.sh"
    if [[ -n "${PARK_BARE:-}" ]]; then
      for f in spl-lane-map spl-asks-open spl-spawn-queue spl-spawn-place; do source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh" || exit 9; done
    else
      spl_park_load || exit 9
    fi
    '"$a"
}
park() { on "$1" do_spl_archived_queue_park "${@:2}"; }
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
jline() { jq -c --arg i "$1" 'select(.ask_id == $i)' "$T/pc/spool/asks/.parked.jsonl" 2>/dev/null | tail -1; }
put() {  # ID TOPIC SLUG KEY [CLASS] [DISCUSSION] [FLAG] [FLAG_MSG]
  printf 'Issue: %s\nTopic: %s\nbrief %s\n' "$4" "$2" "$3" >"$T/briefs/$3.md"
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic "dispatch-$2" \
    ${6:+--discussion "$6"} --summary "SPAWN REQUEST $3" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$1" --by c-001@box-desk --class "${5:-feature}" --placement "claude:$3" \
    ${7:+--flag "$7"} ${8:+--flag-msg "$8"} >/dev/null
}
# No row, no journal line and no live lane left of the cases before: every run
# reads each of them again, about 60 process starts a row (SPL-10288, case 14)
fresh() { rm -f "$T/hub/main.json" "$T"/pc/spool/asks/.parked.jsonl*; : >"$T/panes.txt"; }
pos() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main | jq -r --arg i "$1" '.asks[] | select(.ask_id == $i) | .position'; }
drop() { on pc 'spl_asks_init && spl_spawn_place_drop_archived c-001@box-desk "$(spl_spawn_q_rows | jq -c ".[] | select(.ask_id == \"'"$1"'\")")"; echo "rc=$?"' "${@:2}" 2>&1; }
A1=a1a1a1a1-0000-4000-8000-000000007085 A2=a2a2a2a2-0000-4000-8000-000000007085
A3=a3a3a3a3-0000-4000-8000-000000007085 A4=a4a4a4a4-0000-4000-8000-000000007085
put "$A1" aaaaaaaa row-a SPL-60
put "$A2" bbbbbbbb row-b SPL-50
put "$A3" cccccccc row-c SPL-51
put "$A4" dddddddd row-d SPL-52
echo aaaaaaaa >"$T/archived.txt"; echo dddddddd >"$T/unreadable.txt"
printf 'SPL-50\twip\tarchived\nSPL-51\twip\nSPL-52\twip\nSPL-60\twip\n' >"$T/issues.tsv"
: >"$T/panes.txt"

# 1. PARK ----------------------------------------------------------------------
out="$(park pc DRY_RUN=1 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/pc/spool/asks/.parked.jsonl" ]] && grep -q "WOULD park ask ${A1:0:8} (topic:aaaaaaaa)" <<<"$out" &&
  pass "dry run: names the row it would park, parks nothing" || fail "dry run: $out | $(hubrow "$A1")"
out="$(park sat DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued ]] && grep -q "the orch role is held on c-001@box-desk" <<<"$out" &&
  pass "CONTROL: a box that does not hold the orch role parks nothing" || fail "other box: $out | $(hubrow "$A1")"
out="$(park pc DRY_RUN=0 2>&1)"
r="$(hubrow "$A1")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "discussion archived: topic aaaaaaaa was archived at 2026-12-02T17:10:00Z"*"parked (SPL-7085)"* ]] &&
  [[ "$(jq -r '.state + " " + .bind' <<<"$(jline "$A1")")" == "parked topic:aaaaaaaa" ]] &&
  pass "PARK: a row of an archived topic leaves the queue at once, journaled parked" || fail "park topic: $out | $r | $(jline "$A1")"
r="$(hubrow "$A2")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "issue archived: SPL-50 is archived on the hub"*"parked (SPL-7085)"* ]] &&
  [[ "$(jq -r '.state + " " + .bind + " " + .placement + " " + .class' <<<"$(jline "$A2")")" == "parked issue:SPL-50 claude:row-b feature" ]] &&
  pass "PARK: a row whose brief's Issue: key is archived leaves the queue, journaled with its placement and class" || fail "park issue: $out | $r | $(jline "$A2")"
[[ "$(jq -r .state <<<"$(hubrow "$A3")")" == queued && -z "$(jline "$A3")" ]] &&
  pass "CONTROL: a live row stays queued" || fail "live row: $(hubrow "$A3")"
[[ "$(jq -r .state <<<"$(hubrow "$A4")")" == queued && -z "$(jline "$A4")" ]] && grep -q "archive state of topic dddddddd could not be read: not parked" <<<"$out" &&
  pass "CONTROL: a failed topic read parks nothing, one WARN" || fail "failed read: $out | $(hubrow "$A4")"
grep -q "c-001 c-002 note dispatch-aaaaaaaa parked, out of the queue: discussion archived" "$T/send.log" &&
  pass "PARK: the sender is told on its task" || fail "told: $(cat "$T/send.log")"

# 2. RESTORE -------------------------------------------------------------------
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(grep -c '"state":"parked"' "$T/pc/spool/asks/.parked.jsonl")" == 2 ]] && grep -q "OK 0 parked row(s) restored" <<<"$out" &&
  pass "CONTROL: a re-run while archived restores and parks nothing more" || fail "re-run: $out | $(cat "$T/pc/spool/asks/.parked.jsonl")"
: >"$T/archived.txt"
echo aaaaaaaa >"$T/unreadable.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A1")")" == parked ]] && pass "CONTROL: a failed read restores nothing" || fail "failed restore read: $out | $(jline "$A1")"
: >"$T/unreadable.txt"
out="$(park pc DRY_RUN=0 2>&1)"
new="$(jq -r .new_ask <<<"$(jline "$A1")")"
r="$(hubrow "$new")"
p3="$(jq -r .position <<<"$(HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main | jq -c --arg i "$A3" '.asks[] | select(.ask_id == $i)')")"
pn="$(jq -r .position <<<"$(HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main | jq -c --arg i "$new" '.asks[] | select(.ask_id == $i)')")"
[[ "$(jq -r .state <<<"$(jline "$A1")")" == restored && "$new" != "$A1" && "$(jq -r '.state + " " + .placement + " " + .class + " " + .topic' <<<"$r")" == "queued claude:row-a feature dispatch-aaaaaaaa" ]] &&
  (( pn > p3 )) && pass "RESTORE: the topic put back -> a new ask, queued with its placement and class, behind the row that was behind it (position $pn > $p3)" ||
  fail "restore: $out | $(jline "$A1") | $r | $pn vs $p3"
[[ "$(jq -r .state <<<"$(jline "$A2")")" == parked ]] && pass "CONTROL: a row whose key is still archived stays parked" || fail "still archived: $(jline "$A2")"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -c '[.[] | select(.topic == "dispatch-aaaaaaaa" and .state == "queued")] | length' "$T/hub/main.json")" == 1 ]] &&
  pass "CONTROL: a re-run restores it no second time" || fail "double restore: $out"
printf 'SPL-50\twip\nSPL-51\twip\nSPL-52\twip\nSPL-60\twip\n' >"$T/issues.tsv"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A2")")" == restored && "$(jq -r .state <<<"$(hubrow "$(jq -r .new_ask <<<"$(jline "$A2")")")")" == queued ]] &&
  pass "RESTORE: the issue put back -> its row is queued again" || fail "restore issue: $out | $(jline "$A2")"

# 3. LANES ---------------------------------------------------------------------
fresh
R="$T/pc/spool"
# a 300 s wait in the runs below, so a slow runner cannot age c-809's archive past it; the RED CONTROL runs on the default 30 s
OLD="$(date -u -d '-10 min' +%Y-%m-%dT%H:%M:%SZ)" YOUNG="$(date -u -d '-1 min' +%Y-%m-%dT%H:%M:%SZ)"
lane() { mkdir -p "$R/$1/lifetime"; echo "$2" >"$R/$1/lifetime/issue"; echo "0 $1" >>"$T/panes.txt"; [[ -z "${3:-}" ]] || printf '%b\n' "$3" >"$R/$1/lifetime/brief.md"; }
closed() { grep -c "^close --agent $1 --retire$" "$T/close.log"; }
: >"$T/panes.txt"; : >"$T/close.log"; : >"$T/send.log"
lane c-801 SPL-70; lane c-802 SPL-71; lane c-001 SPL-70; lane c-803 SPL-70; lane c-804 SPL-70; touch "$R/c-804/lifetime/issue-end"; lane c-805 SPL-72
# SPL-7106: c-806 landed (done, archived by its epic's auto-close), waits for its ACCEPTED; c-807's was dropped (diss) and archived
lane c-806 SPL-73; lane c-807 SPL-74
lane c-808 SPL-70; echo '# Seat brief: #alerts (standing seat, runs here)' >"$R/c-808/lifetime/brief.md"
lane c-809 SPL-75; lane c-810 SPL-76
{ printf 'SPL-%s\t%s\tarchived\t%s\n' 70 wip "$OLD" 72 onhold "$OLD" 73 "done" "$OLD" 74 diss "$OLD" 75 wip "$YOUNG"
  printf 'SPL-71\twip\nSPL-76\twip\tarchived\n'; } >"$T/issues.tsv"
printf 'c-803 t1/box-desk\nc-803 t2/box-desk\nc-805 t1/box-desk\n' >"$T/desks.txt"
out="$(park pc DRY_RUN=1 ARCHIVED_PARK_SETTLE_SEC=300 2>&1)"
[[ ! -s "$T/close.log" && ! -s "$T/send.log" ]] && grep -q "WOULD close c-801 (issue SPL-70, archived $OLD)" <<<"$out" &&
  pass "LANES dry run: names the lane it would close, closes and sends nothing" || fail "lanes dry: $out"
out="$(park pc DRY_RUN=0 ARCHIVED_PARK_SETTLE_SEC=300 2>&1)"
for id in c-801 c-805 c-807; do [[ "$(closed "$id")" == 1 ]] && pass "LANES: $id, its issue archived 10 min ago, is closed and retired" || fail "$id closed $(closed "$id")x: $out"; done
for id in c-802:live-issue c-001:role-seat c-803:two-workspaces c-804:ended-issue c-806:landed c-808:standing-seat c-809:young-archive; do [[ "$(closed "${id%:*}")" == 0 ]] && pass "LANES CONTROL: ${id%:*} (${id#*:}) is not closed" || fail "LANES CONTROL: $id was closed: $out"; done
grep -q "c-806: its issue SPL-73 is done and archived by its landing, it waits for its ACCEPTED: not closed" <<<"$out" &&
  grep -q "c-803: its issue SPL-70 is archived, but it answers a whole workspace or is a standing seat" <<<"$out" &&
  grep -q "c-808: its issue SPL-70 is archived, but it answers a whole workspace or is a standing seat" <<<"$out" &&
  grep -q "c-809: its issue SPL-75 was archived at $YOUNG, under 300 s ago" <<<"$out" &&
  pass "LANES: each lane left alone says why" || fail "why lines: $out"
b="$(grep ' orchestrator blocker archived-issue-lanes ' "$T/send.log")"
[[ "$(grep -c . <<<"$b")" == 1 && "$(closed c-810)" == 0 ]] && grep -q -- '- c-810, issue SPL-76: the hub gives no time of the archive' <<<"$b" &&
  ! grep -qE -- '- c-(80[1-9]|001),' <<<"$b" && grep -q 'tmux-close-window.sh --agent <id> --retire' <<<"$b" &&
  pass "LANES: no archive time -> not closed, the only lane in ONE blocker, with the reason" || fail "lanes blocker: $out | $(cat "$T/send.log")"
: >"$T/send.log"
out="$(park pc DRY_RUN=0 ARCHIVED_PARK_SETTLE_SEC=300 2>&1)"
[[ ! -s "$T/send.log" ]] && grep -q "all named before: none sent" <<<"$out" && pass "LANES: a re-run names it no more" || fail "lanes dedupe: $out | $(cat "$T/send.log")"
printf 'c-803 t1/box-desk\n' >"$T/desks.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(closed c-803)" == 1 && "$(closed c-809)" == 1 ]] && pass "RED CONTROL: the same seat on one desk, and the same archive past the default 30 s wait, ARE closed" ||
  fail "red control: c-803 $(closed c-803)x c-809 $(closed c-809)x: $out"
out="$(park pc DRY_RUN=0 ARCHIVED_PARK_SETTLE_SEC=x 2>&1)"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FATAL ARCHIVED_PARK_SETTLE_SEC must be' <<<"$out" && pass "LANES: a bad wait is refused, not read as 0" || fail "bad wait rc $rc: $out"
# SPL-9613: a standing seat by each marker of spl_seat_standing; c-834's brief only names one, it is a lane
fresh
lane c-831 SPL-70; touch "$R/c-831/lifetime/standing"
lane c-832 SPL-70 '# Seat brief: the alerts reader'
lane c-833 SPL-70 '# Brief: alerts\n\nYou are a STANDING seat, stay up.'
lane c-834 SPL-70 '# Lane brief: fix the standing alerts seat'
: >"$T/send.log"
out="$(on pc 'source() { return 1; }; do_spl_archived_queue_park' DRY_RUN=0 2>&1)"; rc=$?
[[ $rc -ne 0 && ! -s "$T/send.log" && "$(closed c-834)" == 0 ]] && grep -q 'WARN the standing-seat rule could not be loaded: no lane is read' <<<"$out" &&
  pass "STANDING: the rule not loaded -> no lane is read, the run fails" || fail "standing load rc $rc: $out | $(cat "$T/send.log")"
out="$(park pc DRY_RUN=0 2>&1)"
for id in c-831:lifetime/standing c-832:seat-brief-title c-833:marker-in-body; do
  [[ "$(closed "${id%:*}")" == 0 ]] && ! grep -q -- "- ${id%:*}, issue" "$T/send.log" && grep -q "${id%:*}: its issue SPL-70 is archived, but it answers a whole workspace or is a standing seat: never closed for it" <<<"$out" &&
    pass "STANDING: ${id%:*} (${id#*:}) is left alone" || fail "STANDING $id: $out | $(cat "$T/send.log")"
done
[[ "$(closed c-834)" == 1 ]] && pass "STANDING CONTROL: a lane whose title only names a standing seat is closed" || fail "c-834: $out"
# unsaved work: c-821 is saved, then closed; c-822 holds a planted secret
fresh
gr() { git -C "$1" -c user.name=t -c user.email=t@example.com "${@:2}"; }
git init -q --bare -b master "$T/origin.git"; git clone -q "$T/origin.git" "$T/repo" 2>/dev/null
: >"$T/repo/.gitleaks.toml"; gr "$T/repo" add .gitleaks.toml; gr "$T/repo" commit -qm base; gr "$T/repo" push -q origin HEAD:master
cat >"$T/bin/gitleaks" <<'STUB'
#!/usr/bin/env bash
[ "$SEC_SCAN_PHASE" = control ] && { echo "leaks found: 1"; exit 1; }
while [ $# -gt 0 ]; do case "$1" in --source) d="$2"; shift ;; --log-opts=*) o="${1#*=}" ;; esac; shift; done
[ ! -e "$ARCH_DIR/during.${d##*/}" ] || bash "$ARCH_DIR/during.${d##*/}"
# shellcheck disable=SC2086 # a git log range, split on purpose
git -C "$d" log -p $o | grep -c PLANTED-SECRET >/dev/null && { echo "leaks found: 1"; exit 1; }
exit 0
STUB
chmod +x "$T/bin/gitleaks"
wt() { gr "$T/repo" worktree add -q -b "$1-br" "$T/wt/$1" master; printf '%s\tclaude\t%%1\t%s\t20261226T000000Z\n' "$1" "$T/wt/$1" >>"$R/registry.tsv"; }
for id in c-821 c-822; do lane "$id" SPL-70; wt "$id"; done
echo work >"$T/wt/c-821/w.txt"; echo PLANTED-SECRET >"$T/wt/c-822/w.txt"
: >"$T/send.log"
out="$(park pc DRY_RUN=0 SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" 2>&1)"
[[ "$(closed c-821)" == 1 && "$(git --git-dir="$T/origin.git" show wip/c-821-SPL-70:w.txt 2>&1)" == work ]] &&
  pass "LANES: unsaved work is on wip/c-821-SPL-70 of origin and the lane is closed" || fail "save: $out"
[[ "$(closed c-822)" == 0 ]] && ! git --git-dir="$T/origin.git" rev-parse -q --verify wip/c-822-SPL-70 >/dev/null &&
  grep -q -- '- c-822, issue SPL-70: unfinished work in .*not saved: the secret scan found something' "$T/send.log" &&
  pass "LANES: a planted secret keeps the lane open, nothing pushed, named with the reason" || fail "secret: $out | $(cat "$T/send.log")"
lane c-824 SPL-70; touch "$T/close.fail"; : >"$T/send.log"
out="$(park pc DRY_RUN=0 SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" 2>&1)"; rm "$T/close.fail"
grep -q -- '- c-824, issue SPL-70: tmux-close-window.sh --agent c-824 --retire failed' "$T/send.log" &&
  pass "LANES: a failed close is named" || fail "failed close: $out | $(cat "$T/send.log")"
# the issue changes while the lane's work is saved (the scan stub runs during.<id>): saved, not closed
fresh
race() { lane "$1" "$2"; wt "$1"; echo work >"$T/wt/$1/w.txt"; printf '%s\twip\tarchived\t%s\n' "$2" "$OLD" >>"$T/issues.tsv"; echo "$3" >"$T/during.$1"; }
race c-841 SPL-77 'sed -i "s/^SPL-77.*/SPL-77\twip/" "$ARCH_DIR/issues.tsv"'
race c-842 SPL-78 'echo SPL-70 >"$SPOOL_ROOT/c-842/lifetime/issue"'
race c-843 SPL-79 'echo SPL-79 >>"$ARCH_DIR/badkeys.txt"'
race c-844 SPL-80 'touch "$SPOOL_ROOT/c-844/lifetime/issue-end"'
race c-845 SPL-81 'sed -i "/^SPL-81/s/archived.*/archived\t2026-12-26T00:00:00Z/" "$ARCH_DIR/issues.tsv"'
: >"$T/send.log"
out="$(park pc DRY_RUN=0 SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" 2>&1)"
for id in c-841:SPL-77:put-back c-842:SPL-78:other-key c-843:SPL-79:read-fails c-844:SPL-80:ended c-845:SPL-81:other-stamp; do
  IFS=: read -r l k why <<<"$id"
  [[ "$(closed "$l")" == 0 && -n "$(git --git-dir="$T/origin.git" for-each-ref "refs/heads/wip/$l-*")" ]] && grep -q "INFO $l: its issue $k no longer reads archived at $OLD right before the close: not closed" <<<"$out" &&
    ! grep -q -- "- $l, issue" "$T/send.log" && pass "RACE: $l ($why during the save) is saved, not closed" || fail "RACE $id closed $(closed "$l")x: $out"
done
: >"$T/badkeys.txt"; : >"$T/panes.txt"
# N1, N2: no wait closes a new archive at once; a hub clock ahead of the box waits
lane c-835 SPL-82; lane c-836 SPL-83
printf 'SPL-82\twip\tarchived\t%s\nSPL-83\twip\tarchived\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(date -u -d '+10 min' +%Y-%m-%dT%H:%M:%SZ)" >>"$T/issues.tsv"
out="$(park pc DRY_RUN=0 ARCHIVED_PARK_SETTLE_SEC=0 2>&1)"
[[ "$(closed c-835)$(closed c-836)" == 10 ]] && pass "LANES: a wait of 0 closes at once, but not an archive stamped ahead of this box's clock" || fail "wait 0: $out"
: >"$T/panes.txt"
# ONE READ: c-851 goes; c-852 landed; c-853 young; the hub names another key for c-854; c-855 holds a secret; c-859 has no window
hl() { printf '{"agent_id":"%s","issue_key":"%s","issue_status":"%s","issue_archived_at":"%s"}\n' "$@"; }
hub() { jq -sc '{fleet: "main", lanes: .}' >"$T/lanes.json"; }
tickpass() { park pc DRY_RUN=0 ARCHIVED_PARK_ONLY=lanes ARCHIVED_PARK_SETTLE_SEC=300 SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" "$@" 2>&1; }
lane c-851 SPL-90; lane c-852 SPL-91; lane c-853 SPL-92; lane c-854 SPL-93; lane c-855 SPL-94; wt c-855; echo PLANTED-SECRET >"$T/wt/c-855/w.txt"
for k in 90 93 94; do printf 'SPL-%s\twip\tarchived\t%s\n' "$k" "${OLD%Z}.015015Z"; done >>"$T/issues.tsv" # the issue read answers fractions
{ hl c-851 SPL-90 wip "$OLD"; hl c-852 SPL-91 "done" "$OLD"; hl c-853 SPL-92 wip "$YOUNG"; hl c-854 SPL-95 wip "$OLD"; hl c-855 SPL-94 wip "$OLD"; hl c-859 SPL-90 wip "$OLD"; } | hub
: >"$T/reads.log"; : >"$T/ws.log"; : >"$T/send.log"
out="$(tickpass DRY_RUN=1)"
[[ "$(cat "$T/reads.log")" == "lane --fleet main --archived-issues --box box-desk" && ! -s "$T/ws.log" && "$(closed c-851)" == 0 ]] && grep -q "WOULD close c-851" <<<"$out" && ! grep -q "queued row" <<<"$out" &&
  pass "ONE READ: a pass over 5 lanes makes 1 hub call, and the queue passes do not run" || fail "one read: $(cat "$T/reads.log" "$T/ws.log") | $out"
exec 7>>"$T/pc/spool/asks/.lanes.box-desk.lock"; flock -n 7; out="$(tickpass)"; exec 7>&-
[[ "$(closed c-851)" == 0 ]] && grep -q "another lanes pass runs on box-desk" <<<"$out" && pass "ONE READ: a second pass at the same time closes nothing" || fail "lock: $out"
out="$(tickpass)"
[[ "$(closed c-851)$(closed c-852)$(closed c-853)$(closed c-854)$(closed c-855)$(closed c-859)" == 100000 && "$(cat "$T/ws.log")" == "SPL-90 lease" ]] &&
  pass "ONE READ: only the lane whose archive held is closed, its issue read once more right before" || fail "list close: $out | $(cat "$T/ws.log")"
[[ "$(grep -c . "$T/send.log")" == 1 ]] && grep -q -- "- c-854, issue SPL-95: the hub's lane row names SPL-95, its own lifetime/issue names SPL-93" "$T/send.log" && grep -q -- '- c-855, issue SPL-94: .*not saved' "$T/send.log" &&
  pass "ONE READ: another key and a failed save keep the lane open, both named in one blocker" || fail "list named: $out | $(cat "$T/send.log")"
{ hl c-854 SPL-95 wip "$OLD"; hl c-855 SPL-94 wip "$OLD"; } | hub # SPL-92 is put back inside the wait
out="$(tickpass ARCHIVED_PARK_SETTLE_SEC=0)"
[[ "$(grep -c . "$T/send.log")$(closed c-853)$(closed c-855)" == 100 ]] && pass "ONE READ: the next tick names them no more; an issue put back inside the wait closes nothing" || fail "list again: $out | $(cat "$T/send.log")"
: >"$T/panes.txt"; lane c-856 SPL-90; echo "dial tcp: i/o timeout" >"$T/lanes.json"
out="$(tickpass)"; rc=$?; out+="$(park pc DRY_RUN=0 2>&1)"
[[ $rc -ne 0 && "$(closed c-856)" == 0 && "$(grep -c "WARN the hub did not answer the archived-issues read" <<<"$out")" == 2 ]] && pass "ONE READ: a failed read closes nothing, on the tick and in the 5-minute job" || fail "failed read rc $rc: $out"
echo "hub refused: bad_frame (400): lane_op must be put, list, archived or paused" >"$T/lanes.json"
out="$(tickpass)"; rc=$?
[[ $rc -eq 0 && "$(closed c-856)" == 0 ]] && grep -q "does not know the archived-issues read" <<<"$out" && pass "FALLBACK: on the tick a hub that does not know the read closes nothing, no failure" || fail "old hub rc $rc: $out"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(closed c-856)" == 1 ]] && pass "FALLBACK: the 5-minute job then reads each lane's issue and closes it" || fail "fallback: $out"
rm "$T/lanes.json"; : >"$T/panes.txt"

# 4. the placer's head decline journals the row parked ------------------------
fresh
A5=a5a5a5a5-0000-4000-8000-000000007085
put "$A5" eeeeeeee row-e SPL-71
echo eeeeeeee >"$T/archived.txt"
out="$(drop "$A5")"
[[ "$(jq -r .state <<<"$(hubrow "$A5")")" == declined && "$(jq -r '.state + " " + .bind' <<<"$(jline "$A5")")" == "parked topic:eeeeeeee" ]] &&
  pass "PLACER: its head decline of an archived topic is journaled parked" || fail "placer journal: $out | $(hubrow "$A5") | $(jline "$A5")"
: >"$T/archived.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A5")")" == restored ]] && pass "PLACER: a put-back restores the row it declined" || fail "placer restore: $out | $(jline "$A5")"

# 5. do_spl_archived_followup skips a parked row ------------------------------
grep -q "f.reason LIKE 'discussion archived%' AND f.reason NOT LIKE '%parked (SPL-7085)%'" "$PROJ_ROOT/src/bash/run/spl-archived-followup.func.sh" &&
  pass "FOLLOWUP: its row query leaves a parked row to the put-back" || fail "followup query carries parked rows"

# 6. W1: the placer parks an archived-ISSUE head row ---------------------------
fresh
printf 'SPL-90\twip\tarchived\nSPL-91\twip\nSPL-92\twip\n' >"$T/issues.tsv"
: >"$T/archived.txt"; : >"$T/unreadable.txt"
A6=a6a6a6a6-0000-4000-8000-000000007085
put "$A6" ffffffff row-f SPL-90
out="$(drop "$A6")"
r="$(hubrow "$A6")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "issue archived: SPL-90"*"parked (SPL-7085)"* ]] &&
  [[ "$(jq -r '.state + " " + .bind' <<<"$(jline "$A6")")" == "parked issue:SPL-90" ]] && grep -q 'rc=0' <<<"$out" &&
  pass "W1 PLACER: a head row whose Issue: key is archived (topic live) is not placed, journaled parked" || fail "W1 placer issue: $out | $r | $(jline "$A6")"
A6s=a6c6a6c6-0000-4000-8000-000000007085
put "$A6s" ffffffff row-fs SPL-90
out="$(drop "$A6s" PARK_BARE=1)"
[[ "$(jq -r .state <<<"$(hubrow "$A6s")")" == declined && "$(jq -r '.state + " " + .bind' <<<"$(jline "$A6s")")" == "parked issue:SPL-90" ]] &&
  grep -q 'rc=0' <<<"$out" && ! grep -q 'command not found' <<<"$out" &&
  pass "W1 PLACER standalone (do_spl_spawn_place's files only, no spl_park_load): the archived-issue row is parked" ||
  fail "W1 placer standalone: $out | $(hubrow "$A6s") | $(jline "$A6s")"
A6b=a6b6a6b6-0000-4000-8000-000000007085
put "$A6b" ffffffff row-fb SPL-90
chmod a-w "$T/pc/spool/asks/.parked.jsonl"
out="$(drop "$A6b")"
chmod u+w "$T/pc/spool/asks/.parked.jsonl"
[[ "$(jq -r .state <<<"$(hubrow "$A6b")")" == queued && -z "$(jline "$A6b")" ]] && grep -q 'rc=0' <<<"$out" &&
  pass "W1 PLACER: a journal that takes no line declines nothing and places nothing this tick (journal before decline)" ||
  fail "W1 journal first: $out | $(hubrow "$A6b")"

# 7. W2: failed issue reads ----------------------------------------------------
fresh
A7=a7a7a7a7-0000-4000-8000-000000007085
put "$A7" 77777777 row-7 SPL-91
echo SPL-91 >"$T/badkeys.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A7")")" == queued && -z "$(jline "$A7")" ]] && grep -q "ask ${A7:0:8}: the hub state of its issue SPL-91 could not be read: not parked" <<<"$out" &&
  pass "W2: a failed issue read parks nothing, one WARN" || fail "W2 issue read WARN: $out | $(hubrow "$A7")"
out="$(drop "$A7")"
[[ "$(jq -r .state <<<"$(hubrow "$A7")")" == queued ]] && grep -q 'rc=1' <<<"$out" && pass "W2 PLACER: a failed issue read declines nothing" || fail "W2 placer read: $out"
: >"$T/badkeys.txt"
fresh
A8=a8a8a8a8-0000-4000-8000-000000007085
put "$A8" 88888888 row-8 SPL-92
echo 88888888 >"$T/archived.txt"
park pc DRY_RUN=0 >/dev/null 2>&1
[[ "$(jq -r '.state + " " + .bind' <<<"$(jline "$A8")")" == "parked topic:88888888" ]] || fail "W2 setup: $(jline "$A8")"
: >"$T/archived.txt"; echo SPL-92 >"$T/badkeys.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A8")")" == parked ]] && grep -q "ask ${A8:0:8}: topic:88888888 is back, but its other binding could not be read: stays parked" <<<"$out" &&
  pass "W2 RESTORE: the topic put back but its key unreadable -> stays parked" || fail "W2 secondary read: $out | $(jline "$A8")"
: >"$T/badkeys.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A8")")" == restored ]] && pass "W2 RESTORE: once the key reads live it is restored" || fail "W2 restore after: $out | $(jline "$A8")"

fresh
A7k=a7c7a7c7-0000-4000-8000-000000007085
printf 'SPL-93\twip\tarchived\n' >>"$T/issues.tsv"
put "$A7k" 7c7c7c7c row-7k SPL-93
park pc DRY_RUN=0 >/dev/null 2>&1
[[ "$(jq -r '.state + " " + .bind' <<<"$(jline "$A7k")")" == "parked issue:SPL-93" ]] || fail "N2 setup: $(jline "$A7k")"
echo SPL-93 >"$T/badkeys.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A7k")")" == parked ]] && grep -q "ask ${A7k:0:8}: the hub state of issue:SPL-93 could not be read: stays parked" <<<"$out" &&
  pass "N2 RESTORE: a row parked by its key, the key unreadable, stays parked with one WARN" || fail "N2 primary read: $out | $(jline "$A7k")"
: >"$T/badkeys.txt"

# 8. W3: the placer parked it first --------------------------------------------
fresh
A9=a9a9a9a9-0000-4000-8000-000000007085
put "$A9" 99999999 row-9 SPL-91
echo 99999999 >"$T/archived.txt"
stale="$(HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main | jq -c --arg i "$A9" '.asks[] | select(.ask_id == $i)')"
drop "$A9" >/dev/null
out="$(on pc 'spl_asks_init && spl_park_one c-001@box-desk '"'$stale'"' "why" "topic:99999999"; echo "rc=$?"' 2>&1)"
[[ "$(jq -c --arg i "$A9" 'select(.ask_id == $i)' "$T/pc/spool/asks/.parked.jsonl" | grep -c .)" == 1 && "$(jq -r .state <<<"$(jline "$A9")")" == parked ]] &&
  grep -q "ask ${A9:0:8} was parked by the placer meanwhile" <<<"$out" && grep -q 'rc=0' <<<"$out" &&
  pass "W3: a park of a row the placer parked first adds no line and turns none failed" || fail "W3 race: $out | $(grep "$A9" "$T/pc/spool/asks/.parked.jsonl")"
: >"$T/archived.txt"
park pc DRY_RUN=0 >/dev/null 2>&1

# 9. W5: flag kept, back of its own band ---------------------------------------
fresh
# a row's own discussion is its topic for the archive read: the parked rows
# each have one (DX in band 2, DU and DB in band 3)
D2=d2d2d2d2-0000-4000-8000-000000007085 D3=d3d3d3d3-0000-4000-8000-000000007085
DX=d5d5d5d5-0000-4000-8000-000000007085 DU=d6d6d6d6-0000-4000-8000-000000007085 DB=d7d7d7d7-0000-4000-8000-000000007085
printf '%s\t2\n%s\t3\n%s\t2\n%s\t3\n%s\t3\n' "$D2" "$D3" "$DX" "$DU" "$DB" >"$T/hub/prio.tsv"
GO=0b0b0b0b-0000-4000-8000-000000007085
B1=b1b1b1b1-0000-4000-8000-000000007085 B2=b2b2b2b2-0000-4000-8000-000000007085
BU=b3b3b3b3-0000-4000-8000-000000007085 BB=b4b4b4b4-0000-4000-8000-000000007085
BX=b5b5b5b5-0000-4000-8000-000000007085
put "$BX" 11111111 row-x SPL-91 feature "$DX"
put "$BU" 22222222 row-u SPL-91 bug "$DU" urgent
put "$BB" 33333333 row-bb SPL-91 feature "$DB" bypass "$GO"
put "$B1" 44444444 row-1 SPL-91 feature "$D2"
put "$B2" 55555555 row-2 SPL-91 feature "$D3"
printf '%s\n' "$DX" "$DU" "$DB" >"$T/archived.txt"
park pc DRY_RUN=0 >/dev/null 2>&1
[[ "$(jq -r '.flag + " " + .flag_msg' <<<"$(jline "$BB")")" == "bypass $GO" && "$(jq -r .flag <<<"$(jline "$BU")")" == urgent ]] ||
  fail "W5 journal flag: $(jline "$BB") | $(jline "$BU")"
: >"$T/archived.txt"
out="$(park pc DRY_RUN=0 2>&1)"
nx="$(jq -r .new_ask <<<"$(jline "$BX")")" nu="$(jq -r .new_ask <<<"$(jline "$BU")")" nb="$(jq -r .new_ask <<<"$(jline "$BB")")"
[[ "$(jq -r '.flag' <<<"$(hubrow "$nu")")" == urgent && "$(jq -r '.flag + " " + .flag_msg' <<<"$(hubrow "$nb")")" == "bypass $GO" ]] &&
  pass "W5: a restored row keeps its flag (urgent; bypass and its owner message)" || fail "W5 flag: $out | $(hubrow "$nu") | $(hubrow "$nb")"
px="$(pos "$nx")" p1="$(pos "$B1")" p2="$(pos "$B2")"
[[ -n "$px" && -n "$p1" && -n "$p2" ]] && (( px > p1 && px < p2 )) &&
  pass "W5: a restored priority-2 row is the last of band 2 ($p1 < $px) and ahead of band 3 ($px < $p2)" || fail "W5 band: $out | x=$px b1=$p1 b2=$p2"

# 10. W4: the cron runs the park and fails with it -----------------------------
mkdir -p "$T/orc/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/scripts/archived-seats-free-cron.sh" "$T/orc/src/bash/scripts/"
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/usr/bin/env bash
echo "$2" >>"$CRON_LOG"
[ "$2" = "${CRON_FAIL:-}" ] && exit 1
exit 0
' >"$T/orc/run"; chmod +x "$T/orc/run"
cron() { env CRON_LOG="$T/cron.log" ARCHIVED_SEATS_LOCK="$T/cron.lock" "$@" bash "$T/orc/src/bash/scripts/archived-seats-free-cron.sh" >/dev/null 2>&1; }
: >"$T/cron.log"; cron; rc=$?
[[ "$rc" == 0 ]] && grep -qx do_spl_archived_queue_park "$T/cron.log" && pass "W4 CRON: it runs do_spl_archived_queue_park" || fail "W4 cron run: rc=$rc $(cat "$T/cron.log")"
: >"$T/cron.log"; cron CRON_FAIL=do_spl_archived_queue_park; rc=$?
[[ "$rc" == 1 ]] && pass "W4 CRON: a failed park fails the cron (exit 1)" || fail "W4 cron fail: rc=$rc"

# 11. SPL-7212: a key is read in its workspace ----------------------------------
fresh
printf 'csitea\tprd\tcsitea-web\t%s/clone\t-\thttps://example.com\tc-002\tbox-desk\n' "$T" >"$T/ws-map.tsv"
: >"$T/archived.txt"; : >"$T/unreadable.txt"; : >"$T/badkeys.txt"; : >"$T/send.log"
# t1 answers by number: its own 152 and 148 are done + archived; csitea's are live
printf 'CSI-152\tdone\tarchived\nCSI-148\tdone\tarchived\nCSI-147\tdone\tarchived\nSPL-160\twip\tarchived\n' >"$T/issues.tsv"
printf 'CSI-152\ttodo\nCSI-148\tonhold\n' >"$T/issues.csitea.tsv"
putws() {  # ID TOPIC SLUG KEY WORKSPACE
  put "$1" "$2" "$3" "$4"
  [[ -n "$5" ]] && printf 'Workspace: %s\n' "$5" >>"$T/briefs/$3.md"
  return 0
}
C1=c1c1c1c1-0000-4000-8000-000000007212 C2=c2c2c2c2-0000-4000-8000-000000007212
C3=c3c3c3c3-0000-4000-8000-000000007212 C4=c4c4c4c4-0000-4000-8000-000000007212
putws "$C1" c1111111 row-csi152 CSI-152 csitea
putws "$C2" c2222222 row-csi148 CSI-148 ""
putws "$C3" c3333333 row-ghost CSI-147 ghost
putws "$C4" c4444444 row-spl160 SPL-160 ""
: >"$T/ws.log"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$C1")")" == queued && -z "$(jline "$C1")" ]] && grep -qx 'CSI-152 csitea' "$T/ws.log" && ! grep -qx 'CSI-152 lease' "$T/ws.log" &&
  pass "SPL-7212 PARK: a CSI- row of Workspace: csitea is read in csitea (todo) and stays queued, though t1's 152 is archived" ||
  fail "SPL-7212 csitea row: $out | $(hubrow "$C1") | $(cat "$T/ws.log")"
[[ "$(jq -r .state <<<"$(hubrow "$C2")")" == queued && -z "$(jline "$C2")" ]] && ! grep -q '^CSI-148 ' "$T/ws.log" &&
  grep -q "WARN issue CSI-148: not the fleet's prefix (SPL) and no Workspace: names its workspace" <<<"$out" &&
  pass "SPL-7212 PARK: a CSI- row with no Workspace: line is not read in t1 and not parked (one WARN)" || fail "SPL-7212 no ws: $out | $(hubrow "$C2")"
[[ "$(jq -r .state <<<"$(hubrow "$C3")")" == queued && -z "$(jline "$C3")" ]] && ! grep -q '^CSI-147 ' "$T/ws.log" &&
  grep -q "WARN issue CSI-147: its workspace ghost has no valid row in $T/ws-map.tsv" <<<"$out" &&
  pass "SPL-7212 PARK: a workspace with no map row here is a failed read, not parked (one WARN)" || fail "SPL-7212 ghost: $out | $(hubrow "$C3")"
[[ "$(jq -r .state <<<"$(hubrow "$C4")")" == declined && "$(jq -r '.state + " " + .bind' <<<"$(jline "$C4")")" == "parked issue:SPL-160" ]] &&
  grep -qx 'SPL-160 lease' "$T/ws.log" &&
  pass "SPL-7212 CONTROL: an SPL- row archived in t1 (the lease's read) still parks" || fail "SPL-7212 spl row: $out | $(hubrow "$C4")"
out="$(drop "$C1")"
[[ "$(jq -r .state <<<"$(hubrow "$C1")")" == queued ]] && grep -q 'rc=1' <<<"$out" &&
  pass "SPL-7212 PLACER: its head check reads CSI-152 in csitea and declines nothing" || fail "SPL-7212 placer: $out | $(hubrow "$C1")"
# a row today's code parked by issue:CSI-n (the a21d9f16 case), with and without Workspace:
fresh
C5=c5c5c5c5-0000-4000-8000-000000007212 C6=c6c6c6c6-0000-4000-8000-000000007212
putws "$C5" c5555555 row-csi152b CSI-152 csitea
putws "$C6" c6666666 row-csi148b CSI-148 ""
for c in "$C5" "$C6"; do
  k=CSI-152; [[ "$c" == "$C6" ]] && k=CSI-148
  HUB_DIR="$T/hub" "$T/bin/hub" ask decline --fleet main --id "$c" --by c-001@box-desk --reason "issue archived: $k parked (SPL-7085)" >/dev/null
  jq -c --arg b "issue:$k" '{ask_id, from, kind: (.kind // "task"), role: (.role // "orch"), topic: (.topic // ""), discussion: (.discussion // ""),
    summary: (.summary // ""), placement: (.placement // ""), class: (.class // "feature"), flag: "", flag_msg: "", priority: 3,
    bind: $b, why: "issue archived", parked_at: "2026-12-03T13:22:46Z", state: "parked"}' <<<"$(hubrow "$c")" >>"$T/pc/spool/asks/.parked.jsonl"
done
out="$(park pc DRY_RUN=1 2>&1)"
grep -q "WOULD restore ask ${C5:0:8} (issue:CSI-152)" <<<"$out" && ! grep -q "WOULD restore ask ${C6:0:8}" <<<"$out" &&
  pass "SPL-7212 RESTORE dry run: the CSI-152 row of Workspace: csitea would come back; the one with no workspace would not" || fail "SPL-7212 restore dry: $out"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$C5")")" == restored && "$(jq -r .state <<<"$(hubrow "$(jq -r .new_ask <<<"$(jline "$C5")")")")" == queued ]] &&
  pass "SPL-7212 RESTORE: a row parked by a workspace key read in t1 comes back by itself" || fail "SPL-7212 restore: $out | $(jline "$C5")"
[[ "$(jq -r .state <<<"$(jline "$C6")")" == parked ]] && grep -q "ask ${C6:0:8}: the hub state of issue:CSI-148 could not be read: stays parked" <<<"$out" &&
  pass "SPL-7212 RESTORE: with no workspace to read it in, it stays parked (one WARN), never restored by a t1 read" || fail "SPL-7212 no-ws restore: $out | $(jline "$C6")"
# lanes: a csitea lane's issue reads in csitea; the same lane with no issue-tenant reads nothing
R="$T/pc/spool"; fresh
mkdir -p "$R/c-811/lifetime" "$R/c-812/lifetime"
echo CSI-152 >"$R/c-811/lifetime/issue"; printf 'csitea\tprd\n' >"$R/c-811/lifetime/issue-tenant"
echo CSI-148 >"$R/c-812/lifetime/issue"
printf '0 c-811\n0 c-812\n' >"$T/panes.txt"; : >"$T/desks.txt"; : >"$T/send.log"; : >"$T/ws.log"
out="$(park pc DRY_RUN=0 2>&1)"
! grep -qE -- '- c-81[12],' "$T/send.log" && [[ "$(closed c-811)$(closed c-812)" == 00 ]] && grep -qx 'CSI-152 csitea' "$T/ws.log" && grep -q "c-812: the hub state of its issue CSI-148 could not be read: not closed" <<<"$out" &&
  pass "SPL-7212 LANES: a csitea lane's key is read in csitea and it is not closed; one with no workspace is not read in t1" || fail "SPL-7212 lanes: $out | $(cat "$T/send.log") | $(cat "$T/ws.log")"

# 12. SPL-7234: the brief's hub topics are read too ------------------------------
fresh
ARCB=e1e1e1e1-d2e7-4e9a-85b1-9b765c75ca9d
: >"$T/archived.txt"; : >"$T/unreadable.txt"; : >"$T/send.log"; : >"$T/panes.txt"
printf 'SPL-180\twip\nSPL-181\twip\n' >>"$T/issues.tsv"
D1=d1d1d1d1-0000-4000-8000-000000007234 D2=d2d2d2d2-0000-4000-8000-000000007234
put "$D1" e2e2e2e2 row-brief-disc SPL-180
printf 'Discussion: %s\n' "$ARCB" >>"$T/briefs/row-brief-disc.md"
put "$D2" e3e3e3e3 row-brief-task SPL-181
printf 'Ask-Topic: dispatch-e1e1e1e1\n' >>"$T/briefs/row-brief-task.md"
printf '%s\ne1e1e1e1\n' "$ARCB" >"$T/archived.txt"
out="$(park pc DRY_RUN=0 2>&1)"
r="$(hubrow "$D1")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "discussion archived: topic $ARCB was archived at 2026-12-02T17:10:00Z"*"parked (SPL-7085)"* ]] &&
  [[ "$(jq -r '.state + " " + .bind' <<<"$(jline "$D1")")" == "parked topic:$ARCB" ]] &&
  pass "SPL-7234 PARK: a row whose brief's Discussion: uuid is archived is parked by that topic" || fail "SPL-7234 brief topic: $out | $r | $(jline "$D1")"
[[ "$(jq -r .state <<<"$(hubrow "$D2")")" == queued && -z "$(jline "$D2")" ]] &&
  pass "SPL-7234 CONTROL: a spool task id on a brief line (Ask-Topic: dispatch-<t8>) is not read: stays queued" || fail "SPL-7234 task id: $out | $(hubrow "$D2")"
: >"$T/archived.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$D1")")" == restored ]] &&
  pass "SPL-7234 RESTORE: the brief's topic put back -> the row is queued again" || fail "SPL-7234 restore: $out | $(jline "$D1")"

# 13. SPL-10315: a finished job is not restored --------------------------------
fresh
: >"$T/archived.txt"; : >"$T/unreadable.txt"; : >"$T/panes.txt"
F1=f1f1f1f1-0000-4000-8000-000000010315 F2=f2f2f2f2-0000-4000-8000-000000010315
F3=f3f3f3f3-0000-4000-8000-000000010315 F4=f4f4f4f4-0000-4000-8000-000000010315
put "$F1" f1f1f1f1 row-fin-done SPL-200; put "$F2" f2f2f2f2 row-fin-todo SPL-201
put "$F3" f3f3f3f3 row-fin-shared SPL-202; put "$F4" f4f4f4f4 row-fin-shared-open SPL-203
printf 'Issue-Role: shared\n' | tee -a "$T/briefs/row-fin-shared.md" >>"$T/briefs/row-fin-shared-open.md"
printf 'SPL-%s\twip\n' 200 201 202 203 >>"$T/issues.tsv"
printf 'f1f1f1f1\nf2f2f2f2\nf3f3f3f3\nf4f4f4f4\n' >"$T/archived.txt"
park pc DRY_RUN=0 >/dev/null 2>&1
[[ "$(jq -r .state <<<"$(jline "$F1")")$(jq -r .state <<<"$(jline "$F2")")" == parkedparked ]] || fail "SPL-10315 setup: $(jline "$F1") $(jline "$F2")"
sed -i -e 's/^SPL-200\twip$/SPL-200\tdone/' -e 's/^SPL-201\twip$/SPL-201\ttodo/' -e 's/^SPL-202\twip$/SPL-202\tdiss/' "$T/issues.tsv"
: >"$T/archived.txt"; : >"$T/send.log"
out="$(park pc DRY_RUN=1 2>&1)"
grep -q "WOULD end ask ${F1:0:8}: its own issue SPL-200 is done" <<<"$out" && grep -q "WOULD restore ask ${F2:0:8}" <<<"$out" && ! grep -q "WOULD restore ask ${F1:0:8}" <<<"$out" &&
  [[ "$(jq -r .state <<<"$(jline "$F1")")" == parked && ! -s "$T/send.log" ]] &&
  pass "SPL-10315 dry run: names the row it would end, writes and tells nothing" || fail "SPL-10315 dry: $out | $(jline "$F1")"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r '.state + " " + .issue + " " + .issue_state' <<<"$(jline "$F1")")" == "finished SPL-200 done" ]] &&
  [[ "$(jq -c '[.[] | select(.topic == "dispatch-f1f1f1f1" and .state == "queued")] | length' "$T/hub/main.json")" == 0 ]] &&
  grep -q "INFO ask ${F1:0:8} ended, not restored: its own issue SPL-200 is done on the hub" <<<"$out" &&
  pass "SPL-10315 RED: a row whose own issue is done is not restored; its line ends finished with the key and state" || fail "SPL-10315 done: $out | $(jline "$F1")"
[[ "$(jq -r .state <<<"$(jline "$F2")")" == restored && "$(jq -r .state <<<"$(hubrow "$(jq -r .new_ask <<<"$(jline "$F2")")")")" == queued ]] &&
  pass "SPL-10315 CONTROL: its issue todo, the row is restored as before" || fail "SPL-10315 todo: $out | $(jline "$F2")"
[[ "$(jq -r '.state + " " + .issue_state' <<<"$(jline "$F3")")" == "finished diss" && "$(jq -r .state <<<"$(jline "$F4")")" == restored ]] &&
  pass "SPL-10315: a shared issue diss ends its row; a shared issue still open restores it" || fail "SPL-10315 shared: $out | $(jline "$F3") | $(jline "$F4")"
park pc DRY_RUN=0 >/dev/null 2>&1
[[ "$(grep -c "dispatch-f1f1f1f1 not put back in the queue: its issue SPL-200 is done" "$T/send.log")" == 1 && "$(jq -r .state <<<"$(jline "$F1")")" == finished ]] &&
  pass "SPL-10315: its sender is told once; a re-run asks and tells nothing again" || fail "SPL-10315 told: $(cat "$T/send.log")"

# SPL-9351: the hub parks the restore's new ask (its discussion is archived) -----
AP=abababab-0000-4000-8000-000000009351 W="its discussion is archived: parked until it is unarchived"; fresh
put "$AP" abababab row-p SPL-51; echo abababab >"$T/archived.txt"; park pc DRY_RUN=0 >/dev/null 2>&1; : >"$T/archived.txt"
[[ "$(jq -r .state <<<"$(jline "$AP")")" == parked ]] || fail "SPL-9351 fixture: $(jline "$AP")"
out="$(park pc DRY_RUN=0 HUB_PARKS="$W" 2>&1)"; new="$(jq -r .new_ask <<<"$(jline "$AP")")"
[[ "$(jq -r .state <<<"$(jline "$AP")")" == restored && "$(jq -r .state <<<"$(hubrow "$new")")" == paused ]] &&
  grep -qF "PARKED ask ${AP:0:8}, not back in the queue: its restore ${new:0:8} is held by the hub: $W. " <<<"$out" &&
  grep -q "OK 0 parked row(s) restored" <<<"$out" && ! grep -q "RESTORED ask" <<<"$out" &&
  pass "SPL-9351: a restore the hub parks is told as PARKED, its line ends with the new ask" || fail "SPL-9351: $out | $(jline "$AP")"
n="$(jq length "$T/hub/main.json")"; : >"$T/send.log"; out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq length "$T/hub/main.json")" == "$n" && "$(jq -r .state <<<"$(hubrow "$new")")" == paused && ! -s "$T/send.log" ]] &&
  pass "SPL-9351: the next run enqueues it no second time" || fail "SPL-9351 re-run: $out"

# 14. SPL-10288: the cost, counted in processes: a run reads its own case's rows
# and lanes, not the leftovers of the cases before it (19 a run before, now 5)
runs="$(grep -c run "$T/starts")" reads="$(grep -cv run "$T/starts")"
(( reads > 0 && reads <= 8 * runs )) && pass "COST: $runs runs start $reads topic and issue reads (at most 8 a run)" ||
  fail "COST: $runs runs start $reads topic and issue reads (at most 8 a run): are rows or lanes of earlier cases left in the queue (fresh)?"

# 15. SPL-10428: nothing new costs one topic and one issue read, whatever the rows
fresh; : >"$T/archived.txt"; : >"$T/unreadable.txt"; : >"$T/badkeys.txt"; rm -f "$T/lanes.json"
U() { printf 'e%d%d%d%d%d%d%d-0000-5000-8000-000000010428' "$1" "$1" "$1" "$1" "$1" "$1" "$1"; }
for i in 1 2 3 4 5 6 7 8 9; do put "$(U $i)" "$(U $i)" "row-cost-$i" "SPL-30$i" feature "$(U $i)"; printf 'SPL-30%s\twip\n' "$i" >>"$T/issues.tsv"; done
bulk() { : >"$T/starts"; : >"$T/reads.log"; out="$(park pc DRY_RUN=0 SPAWN_PLACE_ARCHIVED_CMD='' 2>&1)"; }
st() { jq -r .state <<<"$(hubrow "$(U "$1")")"; }
# 7, 8 parked by topic, 9 by issue
U 7 >"$T/archived.txt"; echo >>"$T/archived.txt"; U 8 >>"$T/archived.txt"; echo >>"$T/archived.txt"
sed -i 's/^SPL-309\twip$/SPL-309\twip\tarchived/' "$T/issues.tsv"
bulk
[[ "$(st 7)$(st 8)$(st 9)$(st 1)" == declineddeclineddeclinedqueued ]] || fail "SPL-10428 setup: $out"
bulk; ni="$(grep -c issue "$T/starts")" nt="$(grep -c -- --topic "$T/reads.log")"
(( ni == 1 && nt == 1 )) && grep -q 'OK 0 queued row(s) parked' <<<"$out" && grep -q 'OK 0 parked row(s) restored' <<<"$out" &&
  pass "SPL-10428 COST: 6 queued and 3 parked rows, nothing new: 1 issue read and 1 topic read" || fail "SPL-10428 cost: $ni issue and $nt topic reads (1 and 1): $out"
U 1 >"$T/archived.txt"; echo >>"$T/archived.txt"; U 8 >>"$T/archived.txt"; echo >>"$T/archived.txt"
sed -i -e 's/^SPL-302\twip$/SPL-302\twip\tarchived/' -e 's/^SPL-309\twip\tarchived$/SPL-309\twip/' "$T/issues.tsv"
bulk
[[ "$(st 1)$(st 2)$(st 3)" == declineddeclinedqueued ]] &&
  pass "SPL-10428: a topic and an issue archived since the last run: both rows parked in the next one" || fail "SPL-10428 park: $(st 1) $(st 2) $(st 3): $out"
[[ "$(for i in 7 8 9; do jq -r .state <<<"$(jline "$(U $i)")"; done | xargs)" == "restored parked restored" ]] &&
  pass "SPL-10428: a topic and an issue put back: both rows restored in that run, the third stays parked" || fail "SPL-10428 restore: $out"

jline "$(U 1)" | sed -e "s/$(U 1)/$(U 3)/g" -e 's/row-cost-1/row-cost-3/g' >"$T/line"; cat "$T/line" >>"$T/pc/spool/asks/.parked.jsonl"
bulk
[[ "$(jq -r .state <<<"$(jline "$(U 3)")") $(st 3)" == "in_line queued" ]] &&
  pass "SPL-10428: a live row both parked and still in line (a crash) turns in_line" || fail "SPL-10428 in_line: $(jline "$(U 3)"): $out"

fresh; R="$(U 7)"; put "$R" "$R" row-cost-7 SPL-307 feature "$R"; echo "$R" >"$T/archived.txt"; bulk; : >"$T/archived.txt"
M="$T/pc/spool/asks/.parked.jsonl.refused.$R"; touch -d '2 hours ago' "$T/briefs/row-cost-7.md"
tries() {  # WHY: one run with an enqueue that fails so; prints the enqueues started
  : >"$T/tries"
  on pc 'do_spl_spawn_enqueue() { echo try >>"$ARCH_DIR/tries"; [[ -z "${EDIT:-}" ]] || { sleep 1.1; touch "$EDIT"; }; echo "FATAL ask x not queued: $WHY"; return 1; }; do_spl_archived_queue_park' DRY_RUN=0 WHY="$1" EDIT="${2:-}" >"$T/o" 2>&1
  wc -l <"$T/tries"
}
N="no live discussion: no hub discussion: y (Discussion:)"
got="$(tries "the hub did not answer") $(tries "$N") $(tries "$N")"
[[ "$got" == "1 1 0" && "$(jq -r .state <<<"$(jline "$R")")" == parked ]] && grep -q "ask ${R:0:8}: its restore was refused" "$T/o" &&
  pass "SPL-10428: a restore refused for no known discussion is not run again each time, one that failed otherwise is" || fail "SPL-10428 refused: $got: $(cat "$T/o")"
touch "$T/briefs/row-cost-7.md"; touch -d '1 minute ago' "$M"; got="$(tries "$N")"
touch -d '2 hours ago' "$T/briefs/row-cost-7.md"; touch -d '61 minutes ago' "$M"; got+=" $(tries "$N")"
touch -d 'tomorrow' "$M"; got+=" $(tries "$N" "$T/briefs/row-cost-7.md") $(tries "$N")"
[[ "$got" == "1 1 1 1" ]] && pass "SPL-10428: it is tried at once when its brief changed (also during the refused try), after an hour, and when the mark's time is not valid" || fail "SPL-10428 mark: $got"

echo "---"
if (( fails )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
