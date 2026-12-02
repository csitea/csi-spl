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
#   3. LANES: a live lane whose open lane issue is archived is named in ONE
#      blocker to the orchestrator, never closed; a re-run names it no more.
#      CONTROLS: a live issue, a role seat, an ended issue and a seat on 2
#      workspaces' desks are not named; the same seat on one desk IS (red
#      control of the workspace rule).
#   4. The placer's head decline of an archived topic journals the row
#      parked too, so a put-back restores it.
#   5. do_spl_archived_followup's row query skips a parked row.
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

# The hub stub: `spool ask` put, list, decline, queue (positions: priority,
# then class, then time in line), as spl-spawn-queue.tst.sh's.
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
now = time.time()
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t)) if t else ""
OPEN = ("open", "acked", "queued")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
def positions():
    q = sorted([r for r in rows if r["state"] == "queued"], key=lambda r: (3, RANK.get(r.get("class", ""), 5), r["q"], r["seq"]))
    for n, r in enumerate(q): r["position"], r["queue_len"] = n + 1, len(q)
    for r in rows:
        if r["state"] != "queued": r["position"], r["queue_len"] = 0, 0
def out(r):
    o = dict(r); o["priority"] = 3; o["age_s"] = int(now - r["c"])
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
        if r["ask_id"] == kv["id"]: answer([r])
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
    elif op in ("ack", "done"): r["state"] = {"ack": "acked", "done": "done"}[op]
    else: print("hub refused: bad_frame (400): ask_op", file=sys.stderr); sys.exit(1)
    save(); answer([r])
print("hub refused: unknown_ask (404): no such ask in this fleet", file=sys.stderr); sys.exit(1)
STUB
chmod +x "$T/bin/hub"
# the topic archive read: a topic listed in $T/archived.txt is archived, one in
# $T/unreadable.txt answers no JSON
cat >"$T/bin/archived" <<'STUB'
#!/usr/bin/env bash
grep -qx "$1" "$ARCH_DIR/unreadable.txt" 2>/dev/null && { echo "dial tcp: i/o timeout"; exit 1; }
if grep -qx "$1" "$ARCH_DIR/archived.txt" 2>/dev/null; then echo '{"lanes":[],"topic_archived_at":"2026-12-02T17:10:00Z"}'; else echo '{"lanes":[]}'; fi
STUB
chmod +x "$T/bin/archived"
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[]}"\n' >"$T/bin/live"; chmod +x "$T/bin/live"
# do_spl_issue_status: $T/issues.tsv rows "<key>\t<status>[\tarchived]"; none = not_found
cat >"$T/bin/istatus" <<'STUB'
#!/usr/bin/env bash
row="$(awk -F'\t' -v k="$1" '$1 == k' "$ARCH_DIR/issues.tsv" 2>/dev/null)"
[ -n "$row" ] || { echo "hub refused: not_found (404): no such issue"; exit 0; }
printf 'issue-status\t%s\n' "$row"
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

for m in pc sat; do
  mkdir -p "$T/$m/spool/dispatch"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/$m/spool/dispatch/lease.conf"
done
on() {  # <machine> <code> [env...]
  local m="$1" a="$2" box=box-desk; shift 2
  [[ "$m" == sat ]] && box=sat
  # shellcheck disable=SC2016 # the code runs in the child shell
  env SPOOL_ROOT="$T/$m/spool" SPOOL_BOX_ENV="$T/$m/spool/box.env" SPOOL_DESK_BOX="$box" ASKS_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 ASKS_HOLDER=c-001@box-desk SPAWN_QUEUE_SEND="$T/bin/send" ASKS_SEND="$T/bin/send" \
    ARCHIVED_PARK_SEND="$T/bin/send" SEND_LOG="$T/send.log" SPAWN_PLACE_BRIEF_DIR="$T/briefs" ARCH_DIR="$T" \
    SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" SPAWN_PLACE_PAUSED_CMD="$T/bin/live" LI_HUB_STATUS_CMD="$T/bin/istatus" \
    LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" ARCHIVED_PARK_STATE_DIR="$T/state/$m" \
    ARCHIVED_PARK_FROM=c-001 SPOOL_AGENT_ID= REFACTOR_HOLD_FORCE=open \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source <(awk '"'"'/^spl_dry_run\(\) \{/,/^}/'"'"' "'"$PROJ_ROOT"'/lib/bash/funcs/spl-cloud-cnf.func.sh")
    source "'"$PROJ_ROOT"'/src/bash/run/spl-archived-queue-park.func.sh"
    spl_park_load || exit 9
    '"$a"
}
park() { on "$1" do_spl_archived_queue_park "${@:2}"; }
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
jline() { jq -c --arg i "$1" 'select(.ask_id == $i)' "$T/pc/spool/asks/.parked.jsonl" 2>/dev/null | tail -1; }
put() {  # ID TOPIC SLUG KEY
  printf 'Issue: %s\nTopic: %s\nbrief %s\n' "$4" "$2" "$3" >"$T/briefs/$3.md"
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic "dispatch-$2" --summary "SPAWN REQUEST $3" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$1" --by c-001@box-desk --class feature --placement "claude:$3" >/dev/null
}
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
R="$T/pc/spool"
for id in c-801 c-802 c-001 c-803 c-804 c-805; do mkdir -p "$R/$id/lifetime"; done
echo SPL-70 >"$R/c-801/lifetime/issue"; echo SPL-71 >"$R/c-802/lifetime/issue"; echo SPL-70 >"$R/c-001/lifetime/issue"
echo SPL-70 >"$R/c-803/lifetime/issue"; echo SPL-70 >"$R/c-804/lifetime/issue"; touch "$R/c-804/lifetime/issue-end"
echo SPL-72 >"$R/c-805/lifetime/issue"
printf 'SPL-70\twip\tarchived\nSPL-71\twip\nSPL-72\tonhold\tarchived\n' >"$T/issues.tsv"
printf '0 c-801\n0 c-802\n0 c-001\n0 c-803\n0 c-804\n0 c-805\n' >"$T/panes.txt"
printf 'c-803 t1/box-desk\nc-803 t2/box-desk\nc-805 t1/box-desk\n' >"$T/desks.txt"
: >"$T/send.log"
out="$(park pc DRY_RUN=0 2>&1)"
b="$(grep ' orchestrator blocker archived-issue-lanes ' "$T/send.log")"
[[ "$(grep -c . <<<"$b")" == 1 ]] && grep -q -- '- c-801, issue SPL-70' <<<"$b" && grep -q -- '- c-805, issue SPL-72' <<<"$b" &&
  pass "LANES: the live lanes on an archived issue are named in ONE blocker to the orchestrator" || fail "lanes blocker: $out | $(cat "$T/send.log")"
! grep -qE -- '- (c-802|c-001|c-803|c-804),' <<<"$b" &&
  pass "CONTROL: a live issue, a role seat, a seat on 2 workspaces and an ended issue are not named" || fail "lanes named too much: $b"
grep -q "c-803: its issue SPL-70 is archived, but it answers a whole workspace" <<<"$out" &&
  pass "LANES: a workspace-wide seat says why it is never named" || fail "ws line: $out"
grep -q 'tmux-close-window.sh --agent <id> --retire' <<<"$b" && pass "LANES: the blocker names the close path; the code closes none" || fail "close path: $b"
: >"$T/send.log"
out="$(park pc DRY_RUN=0 2>&1)"
[[ ! -s "$T/send.log" ]] && grep -q "all named before: none sent" <<<"$out" && pass "LANES: a re-run names them no more" || fail "lanes dedupe: $out | $(cat "$T/send.log")"
printf 'c-803 t1/box-desk\nc-805 t1/box-desk\n' >"$T/desks.txt"
out="$(park pc DRY_RUN=0 2>&1)"
grep -q -- '- c-803, issue SPL-70' "$T/send.log" && pass "RED CONTROL: the same seat on one desk of this box IS named (the workspace rule is what skipped it)" ||
  fail "ws red control: $out | $(cat "$T/send.log")"

# 4. the placer's head decline journals the row parked ------------------------
A5=a5a5a5a5-0000-4000-8000-000000007085
put "$A5" eeeeeeee row-e SPL-71
echo eeeeeeee >"$T/archived.txt"
out="$(on pc 'spl_asks_init && spl_spawn_place_drop_archived c-001@box-desk "$(spl_spawn_q_rows | jq -c ".[] | select(.ask_id == \"'"$A5"'\")")"' 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A5")")" == declined && "$(jq -r '.state + " " + .bind' <<<"$(jline "$A5")")" == "parked topic:eeeeeeee" ]] &&
  pass "PLACER: its head decline of an archived topic is journaled parked" || fail "placer journal: $out | $(hubrow "$A5") | $(jline "$A5")"
: >"$T/archived.txt"
out="$(park pc DRY_RUN=0 2>&1)"
[[ "$(jq -r .state <<<"$(jline "$A5")")" == restored ]] && pass "PLACER: a put-back restores the row it declined" || fail "placer restore: $out | $(jline "$A5")"

# 5. do_spl_archived_followup skips a parked row ------------------------------
grep -q "f.reason LIKE 'discussion archived%' AND f.reason NOT LIKE '%parked (SPL-7085)%'" "$PROJ_ROOT/src/bash/run/spl-archived-followup.func.sh" &&
  pass "FOLLOWUP: its row query leaves a parked row to the put-back" || fail "followup query carries parked rows"

echo "---"
if (( fails )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
