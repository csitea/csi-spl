#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_move moves issues from one workspace to another with
# their history (SPL-10083; owner HUM-10, csitea msg b69140b3: "move them all
# here"). The hub is a fake (fake-hub.py below: issues, comments, lists and
# refusals per workspace), so the test proves what is written where: the epic
# first, the child under the new epic, every comment in order with its author
# and time, the status, the old issue's moved note, diss and archive; a second
# run makes no copy; a stop mid-move resumes; a dry run writes nothing; a
# target with no box-map row, an unread source and an unmoved epic refuse.
# Round 1 findings (cases 11-16): the Definition of Done goes along, two runs
# at once make one copy, a create whose answer was lost is not made twice,
# TO_EPIC is read first, a box that misses posts refuses, a TERM leaves no
# issue text behind.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-issue-move spl-issue-move-steps spl-issue-move-read spl-issue-move-guard spl-lane-issue-topic-ws spl-lane-issue"
fails=0

S="$T/spool" H="$T/hub"
mkdir -p "$S/dispatch" "$H"
printf '%s\n' LEASE_MASTER=c-002 LEASE_ENV=dev LEASE_TENANT=t1 >"$S/dispatch/lease.conf"
printf 'acme\tdev\tacme-site\t%s/wsrepo\t-\thttps://site.example.com\tc-900\tbox-a\n' "$T" >"$S/workspace-repos.tsv"

cat >"$T/fake-hub.py" <<'EOF_PY'
import json, os, sys, glob
hub = os.environ["FAKE_HUB"]; tenant, op, args = sys.argv[1], sys.argv[2], sys.argv[3:]
pre = {"t1": "SPL", "acme": "ACME"}[tenant]
opts = {}
i = 0
while i < len(args):
    opts[args[i].lstrip("-")] = args[i + 1] if i + 1 < len(args) else ""; i += 2
d = os.path.join(hub, tenant); os.makedirs(d, exist_ok=True)
open(os.path.join(hub, "calls.log"), "a").write("%s %s %s\n" % (tenant, op, json.dumps(opts, sort_keys=True)))
fail = os.environ.get("FAKE_FAIL", "")
if fail:
    fop, fn = fail.split(":"); cnt = os.path.join(hub, "count." + fop)
    n = int(open(cnt).read()) + 1 if os.path.exists(cnt) else 1
    if op == fop:
        open(cnt, "w").write(str(n))
        if n == int(fn): print("FATAL spool issue %s: hub refused: unavailable" % op); sys.exit(1)
hold = os.environ.get("FAKE_HOLD", "")
if hold == op and not os.path.exists(os.path.join(hub, "held")):
    import time
    open(os.path.join(hub, "held"), "w").write("1")
    while not os.path.exists(os.path.join(hub, "release")): time.sleep(0.05)  # fixture: a slow hub
if os.environ.get("FAKE_DOWN") == tenant: print("FATAL spool issue %s: dial tcp: connection refused" % op); sys.exit(1)
def load(k):
    p = os.path.join(d, k + ".json")
    return json.load(open(p)) if os.path.exists(p) else None
def save(i): json.dump(i, open(os.path.join(d, i["key"] + ".json"), "w"))
def out(r): print(json.dumps({"op": op, "result": r}))
if op == "get":
    i = load(opts["ref"])
    if not i: print("FATAL not_found"); sys.exit(1)
    out({"issue": i})
elif op == "create":
    keys = [int(os.path.basename(p)[len(pre) + 1:-5]) for p in glob.glob(os.path.join(d, pre + "-*.json"))]
    k = "%s-%d" % (pre, max(keys + [0]) + 1)
    if os.environ.get("FAKE_NO_ASSIGNEE") and "assignee" in opts: print("FATAL hub refused: bad_assignee"); sys.exit(1)
    i = {"key": k, "title": opts.get("title"), "status": opts.get("status", "todo"), "priority": int(opts.get("priority", 3)),
         "kind": opts.get("kind", "issue"), "epic": opts.get("epic", ""), "assignee": opts.get("assignee", ""),
         "labels": [x for x in opts.get("labels", "").split(",") if x], "description": open(opts["description-file"]).read(),
         "discussions": [{"task_id": opts.get("discussions")}], "task_id": "task-%s-%s" % (tenant, k),
         "attrs": {"Context / Why": opts.get("context", "")}, "attr_type": opts.get("type", "")}
    i.update({k2.replace("-", "_"): v for k2, v in opts.items() if k2.startswith("dod-")})
    save(i)
    if os.environ.get("FAKE_LOSE") == "create" and not os.path.exists(os.path.join(hub, "lost")):
        open(os.path.join(hub, "lost"), "w").write("1"); print("FATAL spool issue create: read: connection reset by peer"); sys.exit(1)
    out({"key": k})
elif op == "comment":
    body = opts.get("body") if "body" in opts else open(opts["body-file"]).read()
    i = load(opts["ref"])
    if not i: print("FATAL not_found"); sys.exit(1)
    with open(os.path.join(d, opts["ref"] + ".comments"), "a") as f: f.write(json.dumps({"msg_id": "m%d" % os.getpid(), "from": "desk", "ts": "2026-12-30T10:00:00Z", "body": body}) + "\n")
    out({"msg_id": "m"})
elif op == "update":
    i = load(opts["ref"])
    dod = ["dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy"]
    if opts.get("status") == "done" and "Definition of Done:" in i.get("description", "") and not all(i.get(x) for x in dod):
        print("FATAL hub refused: dod_incomplete"); sys.exit(1)
    i["status"] = opts.get("status", i["status"]); save(i); out({"issue": i})
elif op == "archive":
    i = load(opts["ref"]); i["archived"] = True; save(i); out({"issue": i})
elif op == "list":
    st = opts.get("status", "").split(",")
    rows = [json.load(open(p)) for p in glob.glob(os.path.join(d, "*.json"))]
    out({"issues": [r for r in rows if ("epic" not in opts or r.get("epic") == opts["epic"]) and r.get("status") in st and not r.get("archived")
                    and ("discussion" not in opts or opts["discussion"] in [x.get("task_id") for x in r.get("discussions", [])])]})
EOF_PY

# seed ISSUE-JSON [COMMENT-JSON...]: one t1 issue and its comments (its discussion's posts).
seed() {
  local k; k="$(jq -r .key <<<"$1")"; mkdir -p "$H/t1"
  jq -c --arg t "task-t1-$k" '. + {task_id: $t}' <<<"$1" >"$H/t1/$k.json"; : >"$H/t1/$k.comments"; shift
  local c; for c in "$@"; do printf '%s\n' "$c" >>"$H/t1/$k.comments"; done
}
reset_hub() {
  rm -rf "$H" "$S/dispatch/issue-moves.tsv"; mkdir -p "$H"
  seed '{"key":"SPL-1","title":"Sample epic","status":"wip","priority":2,"kind":"epic","epic":"","assignee":"c-277","labels":["epic"],"description":"The epic text.","created_at":"2026-12-01T08:00:00Z","created_by":"c-003","attrs":{"Context / Why":"why the epic"}}' \
    '{"msg_id":"a1","from":"c-003","ts":"2026-12-01T08:01:00Z","body":"epic note"}'
  seed '{"key":"SPL-2","title":"Sample child","status":"done","priority":2,"kind":"issue","epic":"SPL-1","assignee":"c-277","reviewer":"c-261@box-a","labels":["refactor"],"description":"Child text.","created_at":"2026-12-02T08:00:00Z","created_by":"c-003","attrs":{"Context / Why":"why","Scope & Non-Goals":"scope","Acceptance Criteria":"ac","Traceability anchor":"anchor"},"attr_type":"Chore"}' \
    '{"msg_id":"b1","from":"c-002","ts":"2026-12-02T09:00:00Z","body":"Lane placed, status wip."}' \
    '{"msg_id":"b3","from":"HUM-10","ts":"2026-12-02T11:00:00Z","body":"third, by a human"}' \
    '{"msg_id":"b2","from":"c-233","ts":"2026-12-02T10:00:00Z","body":"second, with a file","files":["x.png"]}'
  seed '{"key":"SPL-3","title":"Lone open issue","status":"wip","priority":3,"kind":"issue","epic":"","assignee":"c-500","labels":[],"description":"Alone."}'
}
STUBS='spl_desk_box_default() { echo box-a; }
do_spl_desk_cnf() { return 0; }
sim_hub() { local s="$1" t; shift; t="SIM_${s}_TENANT"; if [[ -n "${FAKE_PIDF:-}" ]]; then echo "$$" >"$FAKE_PIDF"; fi; python3 "$FAKE_PY" "${!t}" "$@"; }
sim_agent_count() { local k="${2##*-t1-}" n=0; [[ -s "$FAKE_HUB/t1/$k.comments" ]] && n="$(jq -s "[.[] | select(.from | test(\"^(HUM-|GST-|RSP-)\") | not)] | length" "$FAKE_HUB/t1/$k.comments")"; echo $((n + ${FAKE_HUB_EXTRA:-0})); }
sim_tail() { local t="SIM_${1}_TENANT" k; k="${2##*-t1-}"; [[ "${!t}" == t1 && -f "$FAKE_HUB/t1/$k.comments" ]] && cat "$FAKE_HUB/t1/$k.comments"; return 0; }
spl_lane_issue_topic_probe() { [[ "$4" == "${PROBE_HIT:-none}" ]]; }
'
run() {  # VAR=value... -> $T/o, rc
  SNIPPET="${STUBS}do_spl_issue_move" in_orc SPOOL_ROOT="$S" FAKE_HUB="$H" FAKE_PY="$T/fake-hub.py" TO_TENANT=acme TO_DISCUSSION=8fb04ca9-e5d5-4000-af23-c92177d8e4a6 "$@" >"$T/o" 2>&1; rc=$?
}
acme() { jq -r "$2" "$H/acme/$1.json" 2>/dev/null; }
t1() { jq -r "$2" "$H/t1/$1.json" 2>/dev/null; }
creates() { grep -c '^acme create ' "$H/calls.log" 2>/dev/null || true; }

# 1. A dry run reads, prints one plan line per key, writes nothing.
reset_hub; run ISSUE_KEY=SPL-2,SPL-1
[[ $rc -eq 0 && ! -d "$H/acme" && ! -e "$S/dispatch/issue-moves.tsv" ]] && grep -qP '^SPL-1\twip\t1 comments\tepic -\tSample epic$' "$T/o" &&
  grep -qP '^SPL-2\tdone\t3 comments\tepic <new key of SPL-1>\tSample child$' "$T/o" &&
  pass "1. dry run: one line per key (status, comment count, epic, title), nothing written" || fail "1. dry (rc=$rc): $(cat "$T/o")"

run ISSUE_KEY=SPL-2
[[ $rc -eq 0 && ! -d "$H/acme" ]] && grep -qP '^SPL-2\tdone\t3 comments\tepic SPL-1 NOT MOVED: refused on DRY_RUN=0\tSample child$' "$T/o" &&
  pass "1. dry run, its epic not in the list: the line says it would be refused, the run goes on" || fail "1. dry unmoved epic (rc=$rc): $(cat "$T/o")"

# 2. A child whose epic is not moved: refused, nothing written.
reset_hub; run ISSUE_KEY=SPL-2 DRY_RUN=0
[[ $rc -ne 0 && "$(creates)" == 0 ]] && grep -q 'FATAL refused: SPL-2 is under epic SPL-1, which is not moved to acme yet' "$T/o" &&
  pass "2. a child of an unmoved epic is refused, nothing created" || fail "2. (rc=$rc): $(cat "$T/o")"

# 3. The epic first (even listed last), the child under its new key.
reset_hub; run ISSUE_KEY=SPL-2,SPL-1 DRY_RUN=0
[[ $rc -eq 0 && "$(acme ACME-1 .title)|$(acme ACME-1 .kind)" == "Sample epic|epic" && "$(acme ACME-2 .epic)" == ACME-1 ]] &&
  grep -qx 'SPL-1 -> ACME-1' "$T/o" && grep -qx 'SPL-2 -> ACME-2' "$T/o" &&
  pass "3. the epic moves first, the child is linked to the new epic, one '<old> -> <new>' line each" || fail "3. (rc=$rc): $(cat "$T/o")"
[[ "$(acme ACME-2 .title)|$(acme ACME-2 .priority)|$(acme ACME-2 '.labels|join(",")')|$(acme ACME-2 .assignee)|$(acme ACME-2 .status)|$(acme ACME-2 .attr_type)" == "Sample child|2|refactor|c-277|done|Chore" ]] &&
  pass "3. title, priority, labels, assignee, status and type carried" || fail "3. fields: $(cat "$H/acme/ACME-2.json")"
d="$(acme ACME-2 .description)"
[[ "$d" == "Moved from workspace t1 as SPL-2 on "*"Created 2026-12-02T08:00:00Z by c-003; assignee c-277; reviewer c-261@box-a; status there done; epic there SPL-1. Its 3 comments follow"* && "$d" == *"Child text."* ]] &&
  pass "3. the description says where it came from, its creator, time, reviewer, then the old text" || fail "3. desc: $d"
c="$(jq -r .body "$H/acme/ACME-2.comments" | grep -E '^\*\*' | paste -sd'|')"
[[ "$c" == "**c-002** at 2026-12-02T09:00:00Z (comment 1, copied from SPL-2):|**c-233** at 2026-12-02T10:00:00Z (comment 2, copied from SPL-2):|**HUM-10** at 2026-12-02T11:00:00Z (comment 3, copied from SPL-2):" ]] &&
  grep -q '(1 file(s) attached there, on SPL-2)' <<<"$(jq -r .body "$H/acme/ACME-2.comments")" &&
  pass "3. every comment in time order, each with its author and time, a file named" || fail "3. comments: $c"
[[ "$(jq -r .body "$H/t1/SPL-2.comments" | grep -c 'Moved to workspace acme as ACME-2')" == 1 && "$(t1 SPL-2 .status)|$(t1 SPL-2 .archived)" == "done|true" ]] &&
  pass "3. the old done child: the moved note, still done, archived" || fail "3. old: $(cat "$H/t1/SPL-2.json")"
[[ "$(t1 SPL-1 .status)|$(t1 SPL-1 .archived)" == "diss|true" && "$(acme ACME-1 .status)" == wip ]] && grep -q 'Moved to workspace acme as ACME-1' "$H/t1/SPL-1.comments" &&
  pass "3. the old epic, no open child left: the moved note, diss, archived; the new epic wip" || fail "3. epic: $(cat "$H/t1/SPL-1.json")"
[[ "$(grep -m1 -n 'Moved to workspace' "$H/calls.log" | cut -d: -f1)" -lt "$(grep -m1 -n '^t1 update .*SPL-2\|^t1 update .*SPL-1' "$H/calls.log" | cut -d: -f1)" ]] &&
  pass "3. the moved note goes before the old issue's status change (SPL-3064)" || fail "3. order: $(cat "$H/calls.log")"
! grep -qE '^t1 (delete)' "$H/calls.log" && pass "3. nothing is deleted" || fail "3. delete call"

# 4. Run twice: no second copy.
run ISSUE_KEY=SPL-1,SPL-2 DRY_RUN=0
[[ $rc -eq 0 && "$(creates)" == 2 ]] && grep -qx 'SPL-2 -> ACME-2 (moved already)' "$T/o" &&
  pass "4. a second run creates nothing and names the earlier move" || fail "4. (rc=$rc): $(cat "$T/o")"
rm -f "$S/dispatch/issue-moves.tsv"; run ISSUE_KEY=SPL-2 DRY_RUN=0
[[ $rc -eq 0 && "$(creates)" == 2 ]] && grep -qx 'SPL-2 -> ACME-2 (moved already)' "$T/o" &&
  pass "4. no journal (another box): the old issue's moved note is found, no copy" || fail "4. marker (rc=$rc): $(cat "$T/o")"

# 5. An open issue with no comments and no epic; the assignee refused there.
run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_NO_ASSIGNEE=1
[[ $rc -eq 0 && "$(acme ACME-3 .title)|$(acme ACME-3 .status)|$(acme ACME-3 .epic)" == "Lone open issue|wip|" && ! -s "$H/acme/ACME-3.comments" ]] &&
  [[ "$(t1 SPL-3 .status)|$(t1 SPL-3 .archived)" == "diss|true" ]] &&
  pass "5. no comments, no epic: moved; the old open one diss and archived" || fail "5. (rc=$rc): $(cat "$T/o")"
[[ "$(acme ACME-3 .assignee)" == "" && "$(acme ACME-3 .description)" == *"assignee (c-500) were refused here, so the move left them out."* ]] && grep -q 'WARN SPL-3: acme refused its labels or assignee' "$T/o" &&
  pass "5. an assignee the target refuses: created without it, the description and one WARN say so" || fail "5. assignee: $(acme ACME-3 .description) / $(cat "$T/o")"

# 6. Stopped mid-comments: says what was done; the next run resumes, no copy.
reset_hub; run ISSUE_KEY=SPL-1,SPL-2 DRY_RUN=0 FAKE_FAIL=comment:3
[[ $rc -ne 0 ]] && grep -q 'FATAL SPL-2 -> ACME-2: comment 2 of 3 was refused .*done: the create and 1 comment(s). Run again to resume' "$T/o" &&
  pass "6. a refusal mid-move: one FATAL line says what was done" || fail "6. (rc=$rc): $(cat "$T/o")"
rm -f "$H"/count.*; run ISSUE_KEY=SPL-1,SPL-2 DRY_RUN=0
[[ $rc -eq 0 && "$(creates)" == 2 && "$(grep -c . "$H/acme/ACME-2.comments")" == 3 && "$(acme ACME-2 .status)" == "done" ]] &&
  [[ "$(jq -r .body "$H/acme/ACME-2.comments" | grep -E '^\*\*' | cut -c1-12 | paste -sd'|')" == "**c-002** at|**c-233** at|**HUM-10** a" ]] &&
  pass "6. the next run resumes: the 2 missing comments in order, no second create" || fail "6. resume (rc=$rc): $(cat "$T/o")"

# 7. An epic moved alone while an open child stays: the note, left open.
reset_hub; jq -c '.status="wip"' "$H/t1/SPL-2.json" >"$H/x" && mv "$H/x" "$H/t1/SPL-2.json"
run ISSUE_KEY=SPL-1 DRY_RUN=0
[[ $rc -eq 0 && "$(t1 SPL-1 .status)|$(t1 SPL-1 .archived)" == "wip|null" ]] && grep -q 'Moved to workspace acme as ACME-1' "$H/t1/SPL-1.comments" &&
  grep -q 'WARN SPL-1 stays open in t1 with the moved note: open children are still there (SPL-2)' "$T/o" &&
  pass "7. an epic with a child still in t1: moved, the old one keeps its note and stays open" || fail "7. (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=SPL-2 DRY_RUN=0
run ISSUE_KEY=SPL-1 DRY_RUN=0
[[ "$(acme ACME-2 .epic)" == ACME-1 && "$(t1 SPL-1 .archived)" == true && "$(creates)" == 2 ]] &&
  pass "7. its child moved later goes under the new epic; the epic run again closes the old one" || fail "7. later: $(cat "$T/o")"

# 8. Refusals before any write.
reset_hub; run ISSUE_KEY=SPL-3 TO_TENANT=zed DRY_RUN=0
[[ $rc -ne 0 && ! -s "$H/calls.log" ]] && grep -q 'FATAL refused, nothing moved: workspace zed has no row in the box map' "$T/o" &&
  pass "8. a target with no box-map row: refused, the hub not asked" || fail "8. no row (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_DOWN=t1
[[ $rc -ne 0 && "$(creates)" == 0 ]] && grep -q 'FATAL refused, nothing moved from here on: SPL-3 could not be read in t1' "$T/o" &&
  pass "8. the hub down: refused before any write" || fail "8. down (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY='SPL-3;rm' DRY_RUN=0
[[ $rc -ne 0 && "$(creates)" == 0 ]] && grep -q 'FATAL ISSUE_KEY must be issue keys' "$T/o" && pass "8. a bad key: refused" || fail "8. bad key: $(cat "$T/o")"

# 9. No TO_DISCUSSION: a topic the old issue names that the target reads, else its backlog.
reset_hub; jq -c '.description="See /t/0a1b2c3d-0000-4000-8000-00000000abcd and /t/5ea2e615-ca23-451f-9fea-e1b87c369476."' "$H/t1/SPL-3.json" >"$H/x" && mv "$H/x" "$H/t1/SPL-3.json"
SNIPPET="${STUBS}do_spl_issue_move" in_orc SPOOL_ROOT="$S" FAKE_HUB="$H" FAKE_PY="$T/fake-hub.py" TO_TENANT=acme ISSUE_KEY=SPL-3 PROBE_HIT=5ea2e615-ca23-451f-9fea-e1b87c369476 DRY_RUN=0 >"$T/o" 2>&1
[[ "$(acme ACME-1 '.discussions[0].task_id')" == 5ea2e615-ca23-451f-9fea-e1b87c369476 ]] &&
  pass "9. it links the first topic it names that the target workspace reads" || fail "9. topic: $(cat "$T/o") / $(acme ACME-1 .discussions)"

# acme_epic KEY STATUS KIND: a target epic (or not) in acme.
acme_epic() { mkdir -p "$H/acme"; printf '{"key":"%s","title":"Target","status":"%s","kind":"%s","epic":"","description":""}\n' "$1" "$2" "$3" >"$H/acme/$1.json"; }
writes() { grep -cE '^(t1|acme) (create|comment|update|archive) ' "$H/calls.log" 2>/dev/null || true; }

# 10. TO_EPIC: the child hangs under the given target epic, its old epic stays.
reset_hub; acme_epic ACME-77 wip epic; run ISSUE_KEY=SPL-2 TO_EPIC=ACME-77 DRY_RUN=1
[[ $rc -eq 0 ]] && grep -qP '^SPL-2\tdone\t3 comments\tepic ACME-77\tSample child$' "$T/o" &&
  pass "10. TO_EPIC dry run: the line names the target epic" || fail "10. dry (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=SPL-2 TO_EPIC=ACME-77 DRY_RUN=0
[[ $rc -eq 0 && "$(acme ACME-78 .epic)" == ACME-77 && "$(creates)" == 1 && "$(t1 SPL-1 .status)" == wip ]] &&
  grep -q 'epic there SPL-1' "$H/acme/ACME-78.json" && grep -qx 'SPL-2 -> ACME-78' "$T/o" &&
  pass "10. TO_EPIC: moved under ACME-77, the old epic named in the text and left as it was" || fail "10. (rc=$rc): $(cat "$T/o") / $(acme ACME-78 .epic)"
reset_hub; run ISSUE_KEY=SPL-2 TO_EPIC='x;rm' DRY_RUN=0
[[ $rc -ne 0 && ! -s "$H/calls.log" ]] && grep -q 'FATAL refused, nothing moved: TO_EPIC must be an issue key' "$T/o" &&
  pass "10. a bad TO_EPIC: refused before the hub is asked" || fail "10. bad (rc=$rc): $(cat "$T/o")"

# 11. A done issue with the Definition of Done ends done there with the same
# six values (round 1 CODE W1). RED before: the create carried none, the hub
# refused the move to done (dod_incomplete).
reset_hub
seed '{"key":"SPL-4","title":"Gated done","status":"done","priority":2,"kind":"issue","epic":"","assignee":"c-500","labels":[],"description":"Text.\n\nDefinition of Done:\n- AC verified: e1","dod_ac":"ac ok","dod_review":"PASS r7","dod_go":"go msg","dod_checks":"green","dod_trace":"sha x","dod_deploy":"n/a (docs only)"}'
run ISSUE_KEY=SPL-4 DRY_RUN=0
[[ $rc -eq 0 && "$(acme ACME-1 .status)" == "done" && "$(acme ACME-1 '[.dod_ac,.dod_review,.dod_go,.dod_checks,.dod_trace,.dod_deploy]|join("|")')" == "ac ok|PASS r7|go msg|green|sha x|n/a (docs only)" ]] &&
  pass "11. a done issue with its Definition of Done: done there, the six values carried" || fail "11. (rc=$rc): $(cat "$T/o") / $(cat "$H/acme/ACME-1.json" 2>/dev/null)"

# 12. Two runs at once: one create (CODE W2 / TESTS W1). RED before: no lock,
# the second run created a second copy.
reset_hub
run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_HOLD=create & apid=$!
wait_event 30 test -e "$H/held"
run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_HOLD=create; rc2=$rc; cp "$T/o" "$T/o2"
touch "$H/release"; wait "$apid"
[[ $rc2 -ne 0 && "$(creates)" == 1 && "$(grep -c . "$T/o2")" == 1 ]] && grep -q 'FATAL refused, nothing moved: another do_spl_issue_move with DRY_RUN=0 holds' "$T/o2" &&
  ! grep -q "t1 get" <(sed -n '2,$p' "$H/calls.log" | grep -v '^acme') &&
  pass "12. two runs at once: exactly 1 create, the second refused in one line before it reads" || fail "12. (rc2=$rc2, creates $(creates)): $(cat "$T/o2") / $(cat "$H/calls.log")"

# 13. Stopped between the create and its journal row (its answer lost): the
# rerun finds the copy, no second create. RED before: a second create.
reset_hub; run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_LOSE=create
rc1=$rc; run ISSUE_KEY=SPL-3 DRY_RUN=0
[[ $rc1 -ne 0 && $rc -eq 0 && "$(creates)" == 1 && "$(t1 SPL-3 .status)" == diss ]] && grep -qx 'SPL-3 -> ACME-1' "$T/o" && grep -q 'ACME-1 is the copy a stopped run created' "$T/o" &&
  pass "13. a create whose answer was lost: the rerun finds ACME-1, no second create" || fail "13. (rc1=$rc1 rc=$rc creates $(creates)): $(cat "$T/o")"

# 14. TO_EPIC unknown, closed or no epic: refused before any write (CODE W3).
for c in "none|ACME-99" "done|ACME-77" "issue|ACME-77"; do
  reset_hub
  case "${c%%|*}" in "done") acme_epic ACME-77 "done" epic ;; "issue") acme_epic ACME-77 wip issue ;; esac
  run ISSUE_KEY=SPL-2 TO_EPIC="${c#*|}" DRY_RUN=0
  [[ $rc -ne 0 && "$(writes)" == 0 ]] && grep -q "FATAL refused, nothing moved: TO_EPIC ${c#*|}" "$T/o" &&
    pass "14. TO_EPIC ${c%%|*}: refused in one line, nothing written" || fail "14. ${c%%|*} (rc=$rc): $(cat "$T/o")"
done

# 15. The hub holds a post the FROM desk's box does not: refused before any
# write (CODE W5). RED before: moved with 0 of its 1 comment.
reset_hub; run ISSUE_KEY=SPL-3 DRY_RUN=0 FAKE_HUB_EXTRA=1
[[ $rc -ne 0 && "$(writes)" == 0 ]] && grep -q 'FATAL refused, nothing of SPL-3 written: the hub holds 1 agent comment(s) of its discussion task-t1-SPL-3, the t1 desk of box box-a reads 0' "$T/o" &&
  pass "15. a comment the desk's box does not hold: refused, nothing written" || fail "15. (rc=$rc): $(cat "$T/o")"

# 16. A TERM mid-run leaves no issue text behind (CODE W7). RED before: the
# temp dir stayed.
reset_hub; mkdir -p "$T/tmpd"
run ISSUE_KEY=SPL-3 TMPDIR="$T/tmpd" FAKE_HOLD=get FAKE_PIDF="$T/pid" & apid=$!
wait_event 30 test -e "$H/held"; mpid="$(cat "$T/pid")"
[[ -n "$(ls -A "$T/tmpd")" ]] && kill -TERM "$mpid"; touch "$H/release"
wait_event 30 pid_gone "$mpid"; wait "$apid"
[[ -n "$mpid" && -z "$(ls -A "$T/tmpd")" ]] && pass "16. a TERM: the temp dir with the issue text is gone" || fail "16. left: $(ls -A "$T/tmpd") (pid $mpid)"

echo "spl-issue-move: $fails failure(s)"
[[ $fails -eq 0 ]]
