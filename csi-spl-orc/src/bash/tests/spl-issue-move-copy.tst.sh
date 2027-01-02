#!/usr/bin/env bash
# Purpose: do_spl_issue_move DRY_RUN=0, part 3 of SPL-10083: the copy is made
# exactly once and loses nothing. The hub is a fake (files per workspace, its
# done gate). FAKE_FAIL=<op>:<n> refuses the nth call; FAKE_LOSE=<op>:<n> does
# it and loses the answer: the journal is as after a stop. Invented issues only.
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-issue-move spl-issue-move-read spl-issue-move-copy"
fails=0
S="$T/spool" H="$T/hub" J="$T/spool/dispatch/issue-moves.tsv"
A=0a1b2c3d-0000-4000-8000-00000000abcd
mkdir -p "$S/dispatch"
printf '%s\n' LEASE_MASTER=c-002 LEASE_ENV=dev LEASE_TENANT=t1 >"$S/dispatch/lease.conf"
printf 'acme\tdev\tacme-site\t%s/wsrepo\t-\thttps://site.example.com\tc-900\tbox-a\n' "$T" >"$S/workspace-repos.tsv"

cat >"$T/fake-hub.py" <<'EOF_PY'
import glob, json, os, sys, time
hub, tenant, op, a = os.environ["H"], sys.argv[1], sys.argv[2], sys.argv[3:]
o = {k[2:]: v for k, v in zip(a[::2], a[1::2])}
d = hub + "/" + tenant + "/"
with open(hub + "/calls.log", "a") as f: f.write("%s %s\n" % (tenant, op))
def die(why): print("FATAL spool issue %s: %s" % (op, why)); sys.exit(1)
def nth(var):
    fop, _, n = os.environ.get(var, "").partition(":")
    return fop == op and open(hub + "/calls.log").read().split("\n").count("acme " + op) == int(n)
if nth("FAKE_FAIL"): die("unavailable")
if os.environ.get("FAKE_HOLD") == op:
    open(hub + "/held", "w").close()
    while not os.path.exists(hub + "/release"): time.sleep(0.05)  # fixture: a slow hub
def save(i): json.dump(i, open(d + i["key"] + ".json", "w"))
if op == "list":
    rows = [{"key": "ACME-%d" % n, "description": ""} for n in range(900, 300, -1)]
    rows += [json.load(open(p)) for p in glob.glob(d + "*.json")]
    st = o.get("status", "non-archived").split(",")
    rows = [r for r in rows if ("archived" if r.get("archived") else "non-archived") in st]
    n = int(o.get("limit", len(rows)))
    res = {"issues": rows[:n], "next_cursor": "c" if n < len(rows) else ""}
elif op == "create":
    if os.environ.get("FAKE_NO_ASSIGNEE") and "assignee" in o: die("bad_assignee")
    i = {k.replace("-", "_"): v for k, v in o.items()}
    i.update(key="ACME-%d" % (len(glob.glob(d + "*.json")) + 1), description=open(o["description-file"]).read())
    i["task_id"] = "task-" + i["key"]
    save(i); res = {"issue": i}
else:
    p = d + o["ref"] + ".json"
    if not os.path.exists(p): die("not_found")
    res = {"issue": json.load(open(p))}
    if op == "comment":
        m = {"msg_id": "m", "from": "c-900", "ts": "2026-12-30T10:00:00Z", "body": open(o["body-file"]).read()}
        with open(hub + "/posts/task-" + o["ref"], "a") as f: f.write(json.dumps(m) + "\n")
    if op == "update":
        dod = ["dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy"]
        if o["status"] == "done" and not all(res["issue"].get(x) for x in dod): die("dod_incomplete")
        res["issue"]["status"] = o["status"]; save(res["issue"])
if nth("FAKE_LOSE"): die("connection reset by peer")
print(json.dumps({"result": res}))
EOF_PY

STUBS='spl_desk_box_default() { echo box-a; }
sim_hub() { local t="SIM_${1}_TENANT"; shift; python3 "$FAKE" "${!t}" "$@"; }
sim_tail() { local f="$H/posts/$2"
  if [[ "${3:-}" == --agent-count ]]; then echo "{\"agents\":${COUNT:-$(grep -cvE "\"from\": ?\"HUM-" "$f")}}"; return 0; fi
  if [[ "$1" == TO && "$2" == "${PROBE_HIT:-}" ]]; then echo "{}"; elif [[ -f "$f" ]]; then cat "$f"; fi; }
'
run() { SNIPPET="${STUBS}do_spl_issue_move" in_orc SPOOL_ROOT="$S" H="$H" FAKE="$T/fake-hub.py" TO_TENANT=acme TO_EPIC=ACME-1 ISSUE_KEY=SPL-2 DRY_RUN=0 "$@" >"${O:-$T/o}" 2>&1; rc=$?; }
reset() {
  rm -rf "$H" "$J"; mkdir -p "$H/t1" "$H/acme" "$H/posts"
  echo '{"key":"ACME-1","kind":"epic","status":"wip"}' >"$H/acme/ACME-1.json"
  jq -nc --arg d "See /t/$A. Child text." '{key:"SPL-2",title:"Sample child",status:"done",kind:"issue",epic:"SPL-1",task_id:"task-2",priority:2,assignee:"c-277",labels:["refactor"],created_by:"c-003",attr_type:"Chore",attr_scope:"to be defined",dod_ac:"ac met",dod_review:"PASS r7",dod_go:"go msg",dod_checks:"green",dod_trace:"sha x",dod_deploy:"n/a (docs only)",description:$d}' >"$H/t1/SPL-2.json"
  printf '%s\n' '{"msg_id":"b2","from":"c-233","ts":"2026-12-02T10:00:00Z","body":"second","files":["x.png"]}' '{"msg_id":"b1","from":"c-002","ts":"2026-12-02T09:00:00Z","body":"first"}' \
    '{"msg_id":"b3","from":"HUM-10","ts":"2026-12-02T11:00:00Z","body":"third"}' >"$H/posts/task-2"
  cp "$H/t1/SPL-2.json" "$T/old.json"; cp "$H/posts/task-2" "$T/old.posts"
}
acme() { jq -r "$1" "$H/acme/ACME-2.json" 2>/dev/null; }
creates() { [[ "$(grep -c '^acme create$' "$H/calls.log")" == "$1" && "$(find "$H/acme" -name '*.json' | wc -l)" == 2 ]]; }
heads() { jq -r '.body | split("\n") | .[0] + .[2]' "$H/posts/task-ACME-2" | paste -sd'|'; }
ALL='**c-002** at 2026-12-02T09:00:00Z (comment 1, copied from SPL-2):first|**c-233** at 2026-12-02T10:00:00Z (comment 2, copied from SPL-2; its 1 file(s) stay there):second|**HUM-10** at 2026-12-02T11:00:00Z (comment 3, copied from SPL-2):third'
whole() { [[ "$(acme .status)" == "done" && "$(heads)" == "$ALL" ]]; }
untouched() { cmp -s "$T/old.json" "$H/t1/SPL-2.json" && cmp -s "$T/old.posts" "$H/posts/task-2" && ! grep -qvE '^(t1 get|acme .*)$' "$H/calls.log"; }

# 1. The whole copy; the old issue is not touched.
reset; run
[[ $rc -eq 0 ]] && creates 1 && whole && untouched && grep -qx 'SPL-2 -> ACME-2' "$T/o" && grep -q 'SPL-2 itself is not touched' "$T/o" && grep -q '^INFO not checked: posts tagged with a key in other discussions; .*they stay in t1' "$T/o" &&
  pass "1. one create, every comment in order with its author, status done; the old issue untouched, the output says what was not checked" || fail "1. (rc=$rc): $(cat "$T/o") / $(heads)"
[[ "$(acme '[.dod_ac,.dod_review,.dod_go,.dod_checks,.dod_trace,.dod_deploy]|join("|")')" == "ac met|PASS r7|go msg|green|sha x|n/a (docs only)" ]] &&
  [[ "$(acme '[.title,.priority,.type,.epic,.assignee,.labels,.scope]|map(tostring)|join("|")')" == "Sample child|2|Chore|ACME-1|c-277|refactor|null" ]] &&
  pass "1. the six Definition of Done values and the fields are the same; an unset one is not sent" || fail "1. fields: $(acme .)"
[[ "$(acme .description)" == "Moved from workspace t1 as SPL-2. There: assignee c-277; created_by c-003; epic SPL-1; "*"status done; "*"See /t/$A. Child text." ]] &&
  pass "1. the description names what the copy does not carry, then the old text" || fail "1. desc: $(acme .description)"
[[ "$(cut -f5 "$J" | paste -sd' ')" == "creating created comment comment comment copied" ]] && pass "1. a journal row per step" || fail "1. journal: $(cat "$J")"
n=$(grep -cv ' get$' "$H/calls.log"); run
[[ $rc -eq 0 && "$(grep -cv ' get$' "$H/calls.log")" == "$n" ]] && grep -qx 'SPL-2 -> ACME-2 (copied already)' "$T/o" && pass "1. run again: nothing written" || fail "1. again (rc=$rc): $(cat "$T/o")"
rm "$J"; : >"$H/calls.log"; run
[[ $rc -ne 0 ]] && ! grep -qE '^acme (create|comment|update)$' "$H/calls.log" && grep -q 'has a copy in acme already, ACME-2' "$T/o" && pass "1. no journal row of the copy: refused, nothing written" || fail "1. no journal (rc=$rc): $(cat "$T/o")"

# 2. A stop at every step, the hub's answer lost or the call refused: the rerun ends with one whole copy.
for f in LOSE=create:1 LOSE=comment:1 LOSE=comment:3 LOSE=update:1 FAIL=comment:2 FAIL=update:1; do
  reset; run "FAKE_$f"; rc1=$rc; run
  [[ $rc1 -ne 0 && $rc -eq 0 ]] && creates 1 && whole && untouched && pass "2. stop at $f, run again: one create, each comment once" || fail "2. $f (rc1=$rc1 rc=$rc): $(cat "$T/o") / $(heads)"
done
reset; run FAKE_LOSE=create:1; jq -c '.archived=true' "$H/acme/ACME-2.json" >"$T/x" && mv "$T/x" "$H/acme/ACME-2.json"; run
creates 1 && pass "2. the copy was archived meanwhile: still found" || fail "2. archived: $(cat "$T/o")"
reset; run FAKE_LOSE=create:1; run FAKE_FAIL=list:2
[[ $rc -ne 0 ]] && creates 1 && grep -q 'cannot be ruled out; nothing created' "$T/o" && pass "2. the list cannot be read: no create" || fail "2. list (rc=$rc): $(cat "$T/o")"

# 3. The first run's probe finds topic A, the rerun's finds nothing: one create, the topic from the journal.
reset; run FAKE_LOSE=create:1 PROBE_HIT="$A"; run
[[ $rc -eq 0 && "$(acme .discussions)" == "$A" && "$(cut -f5,8 "$J" | sed -n '1p;2p' | paste -sd' ')" == "creating	$A created	$A" ]] && creates 1 && pass "3. probe A, then nothing: one create, topic A kept" || fail "3. (rc=$rc): $(cat "$T/o" "$J")"
reset; run FAKE_FAIL=create:1 PROBE_HIT="$A"; run
[[ $rc -eq 0 && "$(acme .discussions)" == "$A" ]] && creates 2 && whole && pass "3. the create had failed: the rerun's create uses the recorded topic" || fail "3. recorded (rc=$rc): $(acme .discussions)"

# 4. Two runs at once: one create, the second refused before it reads.
reset; run FAKE_HOLD=create & bg=$!
wait_event 30 test -e "$H/held"; cp "$H/calls.log" "$T/before"
O="$T/o2" run; rc2=$rc
cmp -s "$T/before" "$H/calls.log"; same=$?; touch "$H/release"; wait "$bg"
[[ $rc2 -ne 0 && $same -eq 0 && "$(wc -l <"$T/o2")" == 1 ]] && creates 1 && whole && grep -q '^FATAL refused: another do_spl_issue_move' "$T/o2" && pass "4. two runs at once: one create, the second refused in one line, nothing read" || fail "4. (rc2=$rc2 same=$same): $(cat "$T/o2")"

# 5. A comment over the room is cut at exactly the room.
reset; long="$(python3 -c 'print("".join(chr(97 + i * 7 % 26) for i in range(19600)) + "TAIL")')"
jq -nc --arg b "$long" '{msg_id:"b9",from:"c-002",ts:"2026-12-02T12:00:00Z",body:$b}' >>"$H/posts/task-2"; run
head='**c-002** at 2026-12-02T12:00:00Z (comment 4, copied from SPL-2):'; room=$((19500 - ${#head} - 2))
body="$(tail -1 "$H/posts/task-ACME-2" | jq -r .body)"
[[ $rc -eq 0 && ${#body} -lt 20000 && "$body" == "$head"$'\n\n'"${long:0:room}"$'\n\n[cut: the full text is on SPL-2]' ]] && pass "5. cut at exactly $room characters, with the cut line, ${#body} in all" || fail "5. (rc=$rc, ${#body}): ${body:0:80} ... ${body: -80}"

# 6. A read that is not complete is not copied. People the target does not know; what part 4 copies.
reset; run FAKE_NO_ASSIGNEE=1
[[ $rc -eq 0 && "$(acme .assignee)" == null && "$(acme .description)" == *"assignee c-277;"* ]] && whole && pass "6. an unknown assignee: copied without, named in the description" || fail "6. (rc=$rc): $(cat "$T/o")"
reset; run COUNT=3
[[ $rc -ne 0 && ! -e "$J" ]] && grep -q 'the hub holds 3 agent post(s)' "$T/o" && ! grep -q '^acme' <(grep -v ' get$' "$H/calls.log") && pass "6. a comment this box does not hold: refused, nothing written" || fail "6. count (rc=$rc): $(cat "$T/o")"
reset; run TO_EPIC=
[[ $rc -ne 0 ]] && grep -q 'SPL-2 hangs under SPL-1 in t1: name its epic' "$T/o" && ! grep -q '^acme create' "$H/calls.log" && pass "6. an epic and no TO_EPIC: refused" || fail "6. no TO_EPIC (rc=$rc): $(cat "$T/o")"
reset; sed -i 's/"kind":"issue"/"kind":"feature"/' "$H/t1/SPL-2.json"; run
[[ $rc -ne 0 ]] && grep -q 'an epic or a feature, which part 4' "$T/o" && ! grep -q '^acme create' "$H/calls.log" && pass "6. a feature: refused" || fail "6. feature (rc=$rc): $(cat "$T/o")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
