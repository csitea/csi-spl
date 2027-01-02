#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7310: a spawn-queue row queued on one box whose brief is only
#          on that box was never placed. The holder's box holds it ("it was
#          queued on <box> ... it is placed from <box>", SPL-3470), and the
#          other box's placer returned at once for not holding the orch role:
#          9 rows waited 10-18 h on 2026-12-04. Now the box that does not hold
#          the role places the rows queued from it whose brief is there (the
#          home placer, spl_spawn_place_home_by). Two fake boxes, box-a (holds
#          the orch role) and box-b, each with its own spool root and brief
#          dir, share one hub stub; its ack refuses a row another holder
#          acked (ask_held), as the hub's askGate does.
#   1. the deadlock row (queued on box-b, brief only on box-b): box-a holds
#      it, box-b places it, closed "placed: <ID>@box-b" by c-001@box-b;
#      further ticks on both boxes launch it no second time (placed once)
#      RED CONTROL: origin/master before SPL-7310: box-b places nothing
#      (PLACE_PROJ_ROOT=<an orc tree at that sha> runs this file against it)
#   2. a row queued on box-b whose brief is on both boxes: the holder places
#      it, box-b's tick after launches nothing (placed once)
#   3. the race: box-b read the row queued, box-a acked it first: box-b's ack
#      is refused (ask_held), nothing launched, the row stays box-a's
#   4. box-b leaves alone: a row in line under SPAWN_PLACE_HOME_MIN (the
#      holder's first minutes), a row queued from box-a, a row acked by the
#      holder; SPAWN_PLACE_HOME=0 places nothing (the old behaviour)
#   5. box-b's home tick runs no holder-only step: no holds map sent (with
#      no priority 1 row of its own, case 7), no supply note (CONTROL: the
#      holder's tick sends its holds map)
#   6. SPL-7908: a hand placement claims the ask AS THE SAME id as the placer
#      (c-001@box-a), after the tick read the queue: the hub takes the
#      placer's ack too, and both started a seat (ask 69e0998c, 2026-12-13:
#      a-729 by hand, a-730 by the placer). The placer reads the ask again
#      right before its ack: claimed (acked) -> not placed by the head path,
#      the band pick or the review-seat pick, and the tick ends; placed (done)
#      meanwhile -> skipped, the next row goes in the same tick; a hub that
#      does not answer that read -> nothing placed (CONTROLS: the same rows
#      unclaimed are placed by the same pick paths)
#   7. SPL-8310 R7 c-239 W1: a priority 1 row queued on box-b, its brief
#      (After: SPL-77) only there, its prerequisite (Issue: SPL-77) and an
#      unrelated row queued on box-a. box-b's home tick holds the row on its
#      After: line and sends the hub that reason; the holder then places the
#      prerequisite and holds the unrelated row (RED on cb9d9a4fcf: the
#      holder read no target and held both, a fleet-wide deadlock); box-b
#      sends the same reason no second time
#   8. SPL-8310 R7 c-267 W1: the After: chain across boxes: a priority 1 row
#      (After: p8-mid) and p8-mid (After: p8-last), both queued on box-b with
#      their briefs only there, p8-last queued on box-a. box-b sends the hub
#      the hold of p8-mid too, so the holder follows the chain and places
#      p8-last (RED on b84a7488c0: only the priority 1 row's hold was sent,
#      the holder held p8-last behind it, nothing was placed)
#      Since SPL-8402 cases 7 and 8 run beside a priority 1 row that can
#      start (p1-anchor, queued on box-b a minute ago: held on another box,
#      never on its After:), as the held one alone holds no row (case 9)
#   9. SPL-8402: a priority 1 row held on its After: key on box-b, its brief
#      only there, is the only priority 1 row: the holder places the lower
#      row on box-a (RED on e9edcd80e0: held, 2026-12-18 50 of 53 rows); the
#      key lands: box-b's next pass takes its "held: waiting on" reason off
#      the hub (RED: it stayed for good), and the holder holds the next lower
#      row again behind the priority 1 row, which can start now
#  10. SPL-8402 R7 c-366 W1: case 9 with box-b's .place.p1sent gone before
#      the key lands (the first tick after a deploy, a lost file): box-b
#      still reads the hub and takes the reason off, the holder holds the next
#      lower row (RED on a2bed7f721: the reason stayed, p9-low2 launched)
#  11. the same with an empty .place.p1sent (a row that came to box-b's
#      placer later, a writer_box change): a fresh empty file keeps box-b
#      quiet (CONTROL: the reason stays); one older than
#      SPAWN_PLACE_P1_RECHECK_MIN makes box-b read the hub and drop it
#  12. SPL-8402 R7 c-839 W1: EVERY priority 1 row is stuck (held on its
#      After: p12-pre on box-b, its brief only there), its prerequisite
#      p12-pre is priority 4 and a priority 2 row is queued behind it, both
#      on box-a: the prerequisite keeps its exemption from the priority
#      barrier (2 here), so the holder places it ahead of the priority 2 row
#      (RED on 4017356815: spl_spawn_q_p1_r returned 1 before it read the
#      prerequisites, the barrier held p12-pre and p12-two launched)
#  8b. SPL-8402 R7 c-429 W1: case 8 with EVERY priority 1 row stuck (no
#      anchor): p8b-mid and p8b-last priority 4, a priority 2 row p8b-two on
#      box-a; box-b still sends p8b-mid's hold (the exemption read whatever
#      spl_spawn_q_p1_r returns), so the holder's first launch is p8b-last
#      (RED under m1, home_p1_send's "spl_spawn_q_p1_r ... && ex=": p8b-two)
#  13. SPL-8402 R7 c-428 W1: case 9's set-up, SPL-83 not landed; box-b's
#      pass with the priority 1 row's After: line in .place.wait overwritten
#      by an agy-quota hold (one line per ask, an earlier hold of the tick
#      wins): the "held: waiting on" reason stays on the hub (RED on
#      54ee74be17: dropped, as if SPL-83 had landed); CONTROL: SPL-83 lands,
#      the same pass takes it off
#  14. SPL-8624: ask 865e7630 was placed twice on 2026-12-19 (c-294@sat by
#      spawn-remote, its "ok" reply at 16:40Z, then c-118@box2 by the box2
#      placer, whose close found the ask done, ask_closed). (a) a head closed
#      on the hub right after the placer's ack is NOT launched (RED on
#      fcbd131d60: launched); (b) a placing row (acked by the holder) whose
#      spawn-reply "ok" is in the holder's spool is closed "placed: <seat>"
#      at the tick, nothing launched (RED: it stayed placing); (c) a queued
#      head with such a reply is closed the same way, never launched again
#      (RED: launched a second seat); CONTROL: an open head, no reply, and a
#      reply that is not "ok" or names another request: launched
#      14d. SPL-10403: a file that is not whole JSON costs only itself, one
#      WARN names it: cut first, in the middle, last, beside a zero-byte
#      file, and among 60 more files (more than one xargs batch before);
#      still one jq start (RED on 79c46625ad: cut first and in the middle
#      lose the pair); CONTROL: whole files only, the same lines, no WARN
#  15. SPL-8809: a home placer starts lanes only on its own box (any other
#      box refuses it, spawn-window exit 8; ask e6e8a601 bounced every 10 min
#      on 2026-12-20). The launcher stub refuses box-b's launch on another
#      box as the serve does. (a) an agy row, agy out on a third box, the box
#      pick names box-a: box-b launches it with SPAWN_BOX=box-b (RED on
#      2ca0f8b8b4: SPAWN_BOX=box-a, exit 8, the retry blocker sent); (b) box-b
#      past its overflow mark or CORDONED: nothing launched, no ack, the row
#      queued, two ticks (RED: launched on box-a twice); (c) a row pinned to box-a:
#      held on box-b with its reason, never launched there, and the row behind
#      it goes in the same tick; box-a, the holder, places it; (d) a logged
#      review seat with box-b past the seats' mark never falls over to box-a;
#      (e) CONTROL: the holder still launches the agy row of (a), queued on
#      box-a, on the picked box-b, and a row pinned to box-b there
#      (f) SPL-9730: box-b over its high mark, box-a under its band: a plain
#      author row holds on box-b; a ci, a land, a takeover and a LAND-brief row
#      do not, at the pin hold and at the last look (RED on 190a720f1f45)
#  17. SPL-9867: case 16's lost race made certain: the other box acks a row
#      right before this box's ack (ask_held). (a) the first row: this box, the
#      holder or the home placer, starts the next rows in the same round, never
#      the lost one (RED on 88b96ad69a: nothing started); (b) every row lost:
#      the round ends, at most SPAWN_PLACE_HOLD_TRIES acks; (c) the lost row is
#      the only one: the round ends; (d) CONTROL: another refusal of the ack,
#      or no answer, ends the round as before
#  18. SPL-9989: a box whose own run is on (env.box.intake any_row) starts any row
#      it may run, once; the holder starts nothing there; off = as before
#  19. SPL-7786: a row queued again with another SPAWN_PLACE while a tick runs
#      (ask cb545c0a, 2026-12-12: agy -> claude at 02:16:38Z, seated as agy at
#      02:17:36Z). (a) after the tick's read: the old vendor is not started, the
#      row behind it goes, the next tick starts the new vendor (RED on
#      8cec2358e1: agy started); (b) between the last read and the ack: put back
#      in line at its place, the next tick starts the new vendor (RED: agy
#      started); (c) CONTROL queued again with the same placement: started in
#      the same tick; (d) CONTROL a review seat the tick itself moves off a
#      vendor that is out (grok -> agy) starts in the same tick (RED with the
#      _hp of spl_spawn_place_review_vendor taken out: never started)
#      (e) the read before the ack and (f) the read after it keep the fields of
#      a row apart whose acked_by is null, "" or set and whose placement is null,
#      "" or holds spaces (RED on 709cdf1344: with acked_by "" the placement was
#      read as the holder, so a queued row never started)
#  22. SPL-10222: every box in or over its band, none under its low mark: a plain
#      author row starts on no box at or over its high mark, by an own run, a home
#      placer, the holder or the last look; ci, land and takeover rows as before; a
#      priority 1 row waits and asks for a pause (RED on e390b6ae2f: started)
#  20. SPL-10080: the orch holder's box over its high mark, box-b, whose own run is
#      on, under its band. (a) a plain author row does not start on the holder's
#      box, the wait line names both loads, box-b's own run starts it, once (RED
#      on c9b464b3b6: started on box-a); (b) a ci, a land, a takeover and a
#      LAND-brief row start there; (c) CONTROL box-b in its band, held by another
#      rule or with no BOX line, no line for the holder's box, or that box under
#      its high mark: it starts there; (d) box-b may not take the row (its brief's
#      Box: line, a workspace box-b never runs, agy out there): it starts there;
#      (e) box-b did not take it in 30 min: it starts there
#  21. SPL-10179: with env.box.intake reasons on, each round writes one ROUND line
#      and, for each row it did not start, the reason the placer decided by
#  23. SPL-10382: an agy row whose brief has a `Workspace:` line goes only to the
#      box that hosts it, in that workspace's home, and waits with the reason when
#      that cannot be (RED on a5d91a3f58: it started on another box, on our sign-in)
#  0. SPL-10288: a row is put in line by one process (line_up), as the real
#      do_spl_spawn_enqueue leaves it: the hub row, the journal file and the brief
#      are compared with one real enqueue; that and a launching tick are counted in
#      processes (RED on a9879bb119's set-up: the real enqueue in front of each case)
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
# RACE_ACK_BY: that holder acks a queued row just before this ack lands, with
# RACE_ACK_ID only the row of that id. ACK_SAY_ID: the ack of that row fails
# with the words ACK_SAY.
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
if op == "line":  # line_up: the row and its journal file, as do_spl_spawn_enqueue leaves them
    assert all(r["ask_id"] != kv["id"] for r in rows), "row already there"
    box, slug = os.environ["SPOOL_DESK_BOX"], kv["placement"].split(":", 1)[1]
    r = {"ask_id": kv["id"], "role": "orch", "kind": "task", "from": "c-002@" + box, "topic": "dispatch-7c0de153", "summary": "SPAWN REQUEST " + slug,
         "discussion": "7c0de153-0000-4000-8000-000000007310", "state": "queued", "acked_by": "", "closed_by": "", "reason": "", "raised_n": 0,
         "placement": kv["placement"], "writer_box": box, "c": now, "u": now, "class": kv["class"], "q": now}
    rows.append(r); save()
    j = {k: r[k] for k in ("ask_id", "role", "kind", "from", "topic", "summary", "discussion", "state", "acked_by", "closed_by", "reason", "raised_n")}
    j.update(to="", deadline_at="", source_msg_ids=[], raised_at="", escalated_at="", created_at=iso(now), updated_at=iso(now), synced=True)
    os.makedirs(kv["journal"], exist_ok=True); json.dump(j, open(os.path.join(kv["journal"], kv["id"] + ".json"), "w")); sys.exit(0)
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
        if r["ask_id"].startswith(os.environ.get("ACK_SAY_ID", "-")): print(os.environ["ACK_SAY"], file=sys.stderr); sys.exit(1)
        if race and r["state"] == "queued" and r["ask_id"].startswith(os.environ.get("RACE_ACK_ID", "")): r["state"], r["acked_by"] = "acked", race; save()
        if r["state"] == "acked" and r["acked_by"] != kv["by"]:
            print("hub refused: ask_held (409): acked by %s" % r["acked_by"], file=sys.stderr); sys.exit(1)
        # RACE_PLACE: the row is queued again with that placement right before this ack (case 19)
        if os.environ.get("RACE_PLACE"): r["placement"] = os.environ["RACE_PLACE"]
        r["state"], r["acked_by"], r["u"] = "acked", kv["by"], now
        # ACK_CLOSE: a hand close lands right after this ack (case 14)
        if os.environ.get("ACK_CLOSE"): r["state"], r["closed_by"], r["reason"] = "done", kv["by"], os.environ["ACK_CLOSE"]
    elif op in ("done", "decline", "dead"):
        r["state"], r["closed_by"], r["reason"], r["u"] = {"done": "done", "decline": "declined", "dead": "dead"}[op], kv["by"], kv.get("reason", ""), now
    elif op == "queue":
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
    "LI_HUB_STATUS_CMD=$T/bin/istatus" "SPAWN_GROUP_DIR=$T/groups" "HOLDS_LOG=$T/holds.log"
}
on() {  # BOX ACTION [env...]
  local b="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$b")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    spl_box_stats_sample() { return 1; }  # no sample of the real box at each launch: no case reads one
    [[ -z "${SHARE_JSON:-}" ]] || spl_spawn_share() { printf "%s" "$SHARE_JSON"; }
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
field() { jq -r ".$2 // \"\"" <<<"$(hubrow "$1")"; }
brief() {  # BOX SLUG
  # an R7 seat brief (claim-seat-reviewer) asks for the review: first line, or the enqueue refuses it (SPL-8443)
  # shellcheck disable=SC2016 # the backticks are the brief's literal text
  printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nTopic: 7c0de153-0000-4000-8000-000000007310\nbrief\n%s\n' \
    'ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<session log>`' >"$T/$1/briefs/$2.md"
}
# line_up: a row in line, class CLASS (bug), queued AGO seconds ago. The real enqueue
# costs ~450 processes and no case here is about it, so one process writes what it
# leaves (case 0 compares). A review seat, whose class and vendor the enqueue may
# change, and REAL_ENQUEUE=1 go through the real action.
line_up() {  # BOX ID VENDOR SLUG AGO [env...]
  local b="$1" id="$2" place="$3:$4" slug="$4"; local -x HUB_DIR="$T/hub" SPOOL_DESK_BOX="$1" HUB_SKEW="-$5"; shift 5
  if [[ -z "${REAL_ENQUEUE:-}" && "$slug" != *-reviewer ]]; then
    "$T/bin/hub" ask line --fleet main --id "$id" --placement "$place" --class "${CLASS:-bug}" --journal "$T/$b/spool/asks"; return
  fi
  "$T/bin/hub" ask put --fleet main --id "$id" --kind task --role orch --from "c-002@$b" --topic dispatch-7c0de153 --summary "SPAWN REQUEST $slug" >/dev/null
  on "$b" do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS="${CLASS:-bug}" SPAWN_PLACE="$place" "$@" >/dev/null 2>&1
}
queue() { line_up "$1" "$2" claude "$3" "$4"; }  # BOX ID SLUG AGO
tick() {  # BOX [env...]
  local b="$1"; shift
  rm -f "${T:?}/${b:?}/spool/asks/.place.last"
  on "$b" do_spl_spawn_place "$@"
}
launches() { grep -c " $1\$" "$T/launch.log" 2>/dev/null; }
D1=73100001-0000-4000-8000-000000000001 E1=73100002-0000-4000-8000-000000000002
R1=73100003-0000-4000-8000-000000000003 F1=73100004-0000-4000-8000-000000000004
A1=73100005-0000-4000-8000-000000000005 H1=73100006-0000-4000-8000-000000000006

# 0. SPL-10288: the set-up's cost, and that it is the real one's equal ------------
shims="$T/shims"; mkdir -p "$shims"
for c in jq yq git python3 grep sed awk cat date dirname spool tmux; do
  real="$(command -v "$c")" || real=false  # no spool or tmux on a CI runner: counted all the same
  printf '#!/bin/sh\necho %s >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$shims/$c"; chmod +x "$shims/$c"
done
counted() { : >"$T/$1.n"; SHIM_LOG="$T/$1.n" PATH="$shims:$PATH" "${@:2}"; }  # NAME CMD...: its processes, one per line in NAME.n
left0() {  # the row, its journal file (no times) and its brief
  hubrow "$D1" | jq -S 'del(.c, .u, .q)'; jq -S 'del(.created_at, .updated_at)' "$T/box-b/spool/asks/$D1.json"; cat "$T/box-b/briefs/cost-row.md"
}
brief box-b cost-row
REAL_ENQUEUE=1 counted real queue box-b "$D1" cost-row 3600; want="$(left0)"
echo '[]' >"$T/hub/main.json"; rm -rf "$T/box-b/spool/asks"
counted fast queue box-b "$D1" cost-row 3600; got="$(left0)"
[[ "$got" == "$want" && "$got" == *'"state": "queued"'*'"state": "queued"'* ]] && pass "0 a row in line is the row, the journal file and the brief the real enqueue leaves" ||
  fail "0 not the real enqueue's: $(diff <(echo "$want") <(echo "$got"))"
n="$(grep -c . "$T/fast.n")" r="$(grep -c . "$T/real.n")"
(( n <= 3 && r > 50 )) && pass "0 it costs $n process(es) (CONTROL the real enqueue: $r)" || fail "0 a row in line costs $n processes, want at most 3 (the real enqueue: $r)"
: >"$T/launch.log"; counted tick tick box-b >/dev/null 2>&1
[[ "$(launches cost-row)" == 1 && "$(grep -c jq "$T/tick.n")" -gt 0 ]] && ! grep -qE 'spool|tmux' "$T/tick.n" &&
  pass "0 a tick that launches takes no sample of the real box (spool, tmux)" || fail "0 tick: $(sort "$T/tick.n" | uniq -c | paste -sd' ') | $(cat "$T/launch.log")"
echo '[]' >"$T/hub/main.json"; rm -rf "$T/box-b/spool/asks" "$T/holds.log"; : >"$T/send.log"

# 1. the deadlock row -----------------------------------------------------------
brief box-b deadlock-row
queue box-b "$D1" deadlock-row 3600
[[ "$(field "$D1" state)" == queued && "$(field "$D1" writer_box)" == box-b ]] || fail "1 setup: $(hubrow "$D1")"
: >"$T/launch.log"; : >"$T/send.log"
out_a="$(tick box-a LAUNCH_ID=c-901 2>&1)"
[[ "$(field "$D1" state)" == queued && "$(launches deadlock-row)" == 0 ]] &&
  grep -q "INFO hold: ask ${D1:0:8}: its brief deadlock-row.md is not under $T/box-a/briefs on box-a: it was queued on box-b" <<<"$out_a" &&
  pass "1 the holder's box holds the deadlock row: queued on box-b, its brief only there" ||
  fail "1 holder: $out_a | $(hubrow "$D1")"
out_b="$(tick box-b LAUNCH_ID=c-902 2>&1)"
if [[ "$(field "$D1" state)" == "done" && "$(field "$D1" reason)" == "placed: c-902@box-b" && "$(field "$D1" closed_by)" == c-001@box-b ]] &&
   grep -q "^box-b claude auto $T $T/box-b/briefs/deadlock-row.md deadlock-row$" "$T/launch.log"; then
  pass "1 box-b, which does not hold the orch role, places the row it queued: closed 'placed: c-902@box-b' by c-001@box-b"
else fail "1 home placer: $out_b | $(hubrow "$D1") | $(cat "$T/launch.log")"; fi
tick box-a LAUNCH_ID=c-903 >/dev/null 2>&1; tick box-b LAUNCH_ID=c-904 >/dev/null 2>&1
[[ "$(launches deadlock-row)" == 1 ]] && pass "1 later ticks on both boxes launch it no second time: placed once" ||
  fail "1 placed $(launches deadlock-row) times: $(cat "$T/launch.log")"

# 2. the brief on both boxes -----------------------------------------------------
brief box-a both-row; brief box-b both-row
queue box-b "$E1" both-row 3600
: >"$T/launch.log"
out_a="$(tick box-a LAUNCH_ID=c-905 2>&1)"
out_b="$(tick box-b LAUNCH_ID=c-906 2>&1)"
[[ "$(field "$E1" reason)" == "placed: c-905@box-a" && "$(launches both-row)" == 1 ]] && grep -q "^box-a " "$T/launch.log" &&
  pass "2 a row whose brief is on both boxes is placed once, by the holder; box-b's tick after launches nothing" ||
  fail "2 both: $out_a | $out_b | $(hubrow "$E1") | $(cat "$T/launch.log")"

# 3. the race: the holder acks between box-b's read and box-b's ack ---------------
brief box-b race-row
queue box-b "$R1" race-row 3600
: >"$T/launch.log"
out_b="$(tick box-b LAUNCH_ID=c-907 RACE_ACK_BY=c-001@box-a 2>&1)"
[[ "$(field "$R1" state)" == acked && "$(field "$R1" acked_by)" == c-001@box-a && "$(launches race-row)" == 0 ]] &&
  grep -q "WARN the hub did not take the ack of ask ${R1:0:8}: hub refused: ask_held" <<<"$out_b" &&
  pass "3 the holder acked first: box-b's ack is refused (ask_held), nothing launched, the row stays the holder's" ||
  fail "3 race: $out_b | $(hubrow "$R1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R1" --by c-001@box-a --reason test >/dev/null

# 4. what box-b leaves alone -----------------------------------------------------
brief box-b fresh-row; brief box-b from-a-row
queue box-b "$F1" fresh-row 60
queue box-a "$A1" from-a-row 3600
: >"$T/launch.log"
out_b="$(tick box-b LAUNCH_ID=c-908 2>&1)"
[[ "$(field "$F1" state)" == queued && "$(launches fresh-row)" == 0 ]] &&
  pass "4 a row in line 1 min (under SPAWN_PLACE_HOME_MIN, 10): the holder's first, box-b leaves it" || fail "4 fresh: $out_b | $(hubrow "$F1")"
[[ "$(field "$A1" state)" == queued && "$(launches from-a-row)" == 0 ]] &&
  pass "4 a row queued from box-a, its brief on box-b too: not box-b's, left to the holder" || fail "4 from-a: $out_b | $(hubrow "$A1")"
out_b="$(tick box-b LAUNCH_ID=c-909 SPAWN_PLACE_HOME_MIN=0 SPAWN_PLACE_HOME=0 2>&1)"
[[ "$(field "$F1" state)" == queued && ! -s "$T/launch.log" ]] && grep -q "INFO the orch role is held on box-a (c-001@box-a): its machine places$" <<<"$out_b" &&
  pass "4 SPAWN_PLACE_HOME=0: box-b places nothing, as before" || fail "4 off: $out_b | $(hubrow "$F1")"
brief box-b held-row
queue box-b "$H1" held-row 3600
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a "$T/bin/hub" ask ack --fleet main --id "$H1" --by c-001@box-a >/dev/null
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-b "$T/bin/hub" ask category --fleet main --id "$H1" --by c-001@box-a >/dev/null
out_b="$(tick box-b LAUNCH_ID=c-910 SPAWN_PLACE_HOME_MIN=0 2>&1)"
[[ "$(field "$H1" acked_by)" == c-001@box-a && "$(launches held-row)" == 0 ]] && grep -q "^box-b .* fresh-row$" "$T/launch.log" &&
  pass "4 a row the holder acked is not box-b's; with SPAWN_PLACE_HOME_MIN=0 the fresh row is placed by box-b" ||
  fail "4 held/min0: $out_b | $(hubrow "$H1") | $(hubrow "$F1") | $(cat "$T/launch.log")"

# 5. no holder-only step on box-b ------------------------------------------------
grep -q "^box-a {.*\"$D1\":\"its brief deadlock-row.md is not under" "$T/holds.log" 2>/dev/null &&
  pass "5 control: the holder's tick sends its holds map (the deadlock row held on box-a)" || fail "5 control: $(cat "$T/holds.log" 2>&1)"
! grep -q "^box-b " "$T/holds.log" && ! grep -q "note spawn-share" "$T/send.log" &&
  pass "5 box-b's home ticks send no holds map and no supply note" || fail "5 home steps: $(cat "$T/send.log") | $(cat "$T/holds.log" 2>&1)"

# 6. SPL-7908: claimed by hand, as the placer's own id, after the tick's read -----
# Each case starts with an empty queue. hand ID OP: the hand placement's hub op.
hand() { printf '%s ask %s --fleet main --id %s --by c-001@box-a --reason "placed: a-729@box-b"' "$T/bin/hub" "$2" "$1"; }
fresh() { echo '[]' >"$T/hub/main.json"; : >"$T/launch.log"; rm -f "$T/hub/down"; }
for s in claim-one claim-two claim-seat-reviewer; do brief box-a "$s"; done
C1=73100007-0000-4000-8000-000000000007 C2=73100008-0000-4000-8000-000000000008
# the live share with refactor over its band and bug under: the band pick takes
# the bug row (claim-two), behind the refactor head (claim-one)
HEAD_SHARE='{"known":10,"unknown":0,"lanes":[],"bypasses":[],"h24":{"by":{}},"by":{"refactor":{"n":9,"pct":90,"lo":20,"hi":30},"bug":{"n":0,"pct":0,"lo":20,"hi":30},"feature":{"n":1,"pct":10,"lo":0,"hi":100}}}'
# the band pick runs at priority 4: a priority 3 head is taken in queue order,
# no band jump (spec 150 3.4.1 row B15b, owner poll 42eb27c6 Q6 = A)
band() { tick box-a HUB_PRIO_DEFAULT=4 LAUNCH_ID=a-730 SHARE_JSON="$HEAD_SHARE" "$@"; }

# the head path: one row, priority path off, the share unread -> the queue's order
for how in claimed unclaimed; do
  fresh; queue box-a "$C1" claim-one 3600
  mid=""; [[ "$how" == claimed ]] && mid="$(hand "$C1" ack)"
  out="$(tick box-a LAUNCH_ID=a-730 SPAWN_SHARE_LANES_CMD=false MID_TICK="$mid" 2>&1)"
  if [[ "$how" == claimed ]]; then
    [[ "$(launches claim-one)" == 0 && "$(field "$C1" state)" == acked ]] && grep -q "INFO ask ${C1:0:8} is claimed by c-001@box-a since this tick read the queue: not placed" <<<"$out" &&
      pass "6 head path: a row claimed by hand under the placer's own id is not placed, its claim stays" || fail "6 head claimed: $out | $(hubrow "$C1")"
  else
    [[ "$(launches claim-one)" == 1 && "$(field "$C1" reason)" == "placed: a-730@box-a" ]] &&
      pass "6 CONTROL head path: the same row unclaimed is placed" || fail "6 head control: $out | $(hubrow "$C1")"
  fi
done

# the band pick: claim-two (bug) stands behind claim-one (refactor) in the line
two() {
  fresh; queue box-a "$C2" claim-two 3600
  CLASS=refactor line_up box-a "$C1" claude claim-one 0
}
two; out="$(band 2>&1)"
[[ "$(launches claim-two)" == 1 && "$(launches claim-one)" == 0 ]] && grep -q "INFO band pick: ask ${C2:0:8} (bug at 0%, queue position 2)" <<<"$out" &&
  pass "6 CONTROL band pick: the unclaimed bug row is placed ahead of the refactor head" || fail "6 band control: $out | $(cat "$T/launch.log")"
two; out="$(band MID_TICK="$(hand "$C2" ack)" 2>&1)"
[[ "$(launches claim-two)" == 0 && "$(launches claim-one)" == 1 && "$(field "$C2" state)" == acked ]] && grep -q "INFO band pick: ask ${C2:0:8} (bug at 0%, queue position 2)" <<<"$out" &&
  pass "6 band pick: the picked row claimed by hand is not placed, the next row goes this tick (SPL-9542)" || fail "6 band claimed: $out | $(cat "$T/launch.log")"
two; out="$(band MID_TICK="$(hand "$C2" ack); $(hand "$C2" "done")" 2>&1)"
[[ "$(launches claim-two)" == 0 && "$(launches claim-one)" == 1 && "$(field "$C2" reason)" == "placed: a-729@box-b" ]] &&
  grep -q "INFO ask ${C2:0:8} left the queue since this tick read it: not placed" <<<"$out" &&
  pass "6 band pick: the picked row placed by hand meanwhile is skipped, the next unclaimed row goes this tick" || fail "6 band done: $out | $(cat "$T/launch.log")"

# the review-seat pick (a logged seat)
for how in claimed unclaimed; do
  fresh; queue box-a "$C1" claim-seat-reviewer 3600
  mid=""; [[ "$how" == claimed ]] && mid="$(hand "$C1" ack)"
  out="$(tick box-a LAUNCH_ID=a-730 MID_TICK="$mid" 2>&1)"
  n=1; [[ "$how" == claimed ]] && n=0
  [[ "$(launches claim-seat-reviewer)" == "$n" ]] && grep -q "INFO review-seat pick: ask ${C1:0:8}" <<<"$out" &&
    pass "6 review-seat pick, the row $how: launched $n times" || fail "6 seat $how: $out | $(cat "$T/launch.log")"
done

# the hub does not answer the read before the ack
fresh; queue box-a "$C1" claim-one 3600
out="$(tick box-a LAUNCH_ID=a-730 MID_TICK="touch $T/hub/down" 2>&1)"; rm -f "$T/hub/down"
[[ "$(launches claim-one)" == 0 && "$(field "$C1" state)" == queued ]] && grep -q "WARN the hub did not answer the read of ask ${C1:0:8} before its launch: nothing placed" <<<"$out" &&
  pass "6 the hub does not answer the read before the ack: nothing placed, the row stays queued" || fail "6 hub down: $out | $(hubrow "$C1")"

# 7. SPL-8310 W1: the priority 1 row's After: hold crosses from its home box --
P1=83100701-0000-4000-8000-000000000001 PR=83100702-0000-4000-8000-000000000002 OT=83100703-0000-4000-8000-000000000003
fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait"
brief box-b p1-far; echo 'After: SPL-77' >>"$T/box-b/briefs/p1-far.md"
brief box-a p1-pre; echo 'Issue: SPL-77' >>"$T/box-a/briefs/p1-pre.md"
brief box-a p1-other
AN=83100709-0000-4000-8000-000000000009
brief box-b p1-anchor
queue box-a "$OT" p1-other 3700; queue box-a "$PR" p1-pre 3600; queue box-b "$P1" p1-far 3500; queue box-b "$AN" p1-anchor 60
jq --arg p "$P1" --arg a "$AN" 'map(if .ask_id == $p or .ask_id == $a then .priority = 1 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
AFT=(SPAWN_AFTER_FETCH=0 "SPAWN_AFTER_GIT_DIR=$T/specs")
out_b="$(tick box-b LAUNCH_ID=c-911 "${AFT[@]}" 2>&1)"
[[ ! -s "$T/launch.log" && "$(field "$P1" hold_reason)" == "held: waiting on SPL-77: not landed on origin/master; priority 1: does not hold the queue (SPL-8402)" ]] &&
  grep -qF "\"$P1\":\"held: waiting on SPL-77: not landed on origin/master; priority 1: does not hold the queue (SPL-8402)\"" "$T/holds.log" &&
  pass "7 box-b holds its priority 1 row on its After: line and sends the hub that reason" ||
  fail "7 home send: $out_b | $(hubrow "$P1") | $(cat "$T/holds.log")"
out_a="$(tick box-a LAUNCH_ID=c-912 "${AFT[@]}" 2>&1)"
[[ "$(launches p1-pre)" == 1 && "$(launches p1-other)" == 0 && "$(launches p1-far)" == 0 ]] &&
  [[ "$(field "$P1" hold_reason)" == "on box-b: held: waiting on SPL-77: not landed on origin/master; priority 1: does not hold the queue (SPL-8402); its brief p1-far.md is not under"* ]] &&
  pass "7 the holder places the prerequisite (Issue: SPL-77), holds the unrelated row and keeps box-b's reason at the head of its own" ||
  fail "7 holder: $out_a | $(cat "$T/launch.log") | $(hubrow "$P1")"
n="$(grep -c '^box-b ' "$T/holds.log")"
tick box-b LAUNCH_ID=c-913 "${AFT[@]}" >/dev/null 2>&1
[[ "$(grep -c '^box-b ' "$T/holds.log")" == "$n" ]] &&
  pass "7 box-b's next tick sends nothing: the hub's reason already carries its hold" || fail "7 resend: $(cat "$T/holds.log")"

# 8. SPL-8310 R7 c-267 W1: the After: chain crosses boxes -----------------------
Q1=83100801-0000-4000-8000-000000000001 QM=83100802-0000-4000-8000-000000000002 QL=83100803-0000-4000-8000-000000000003
fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait"
brief box-b p8-far; echo 'After: p8-mid' >>"$T/box-b/briefs/p8-far.md"
brief box-b p8-mid; echo 'After: p8-last' >>"$T/box-b/briefs/p8-mid.md"
brief box-a p8-last
brief box-b p1-anchor
queue box-a "$QL" p8-last 3700; queue box-b "$QM" p8-mid 3600; queue box-b "$Q1" p8-far 3500; queue box-b "$AN" p1-anchor 60
jq --arg p "$Q1" --arg a "$AN" 'map(if .ask_id == $p or .ask_id == $a then .priority = 1 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
for r in 1 2; do
  tick box-b LAUNCH_ID=c-92$r "${AFT[@]}" >/dev/null 2>&1
  out_a="$(tick box-a LAUNCH_ID=c-93$r "${AFT[@]}" 2>&1)"
done
[[ "$(field "$QM" hold_reason)" == *"held: waiting on p8-last"* ]] &&
  pass "8 box-b sends the hub the After: hold of the priority 1 row's prerequisite too" ||
  fail "8 chain send: $(hubrow "$QM") | $(cat "$T/holds.log")"
[[ "$(launches p8-last)" == 1 && "$(launches p8-mid)" == 0 && "$(launches p8-far)" == 0 ]] &&
  pass "8 the holder follows the chain across boxes and places its last link" ||
  fail "8 holder: $out_a | $(cat "$T/launch.log") | $(hubrow "$QL")"

# 8b. SPL-8402 R7 c-429 W1: case 8 with EVERY priority 1 row stuck (no anchor) --
Q1=84020801-0000-4000-8000-000000000001 QM=84020802-0000-4000-8000-000000000002
QL=84020803-0000-4000-8000-000000000003 QT=84020804-0000-4000-8000-000000000004
fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.p1sent"
brief box-b p8b-far; echo 'After: p8b-mid' >>"$T/box-b/briefs/p8b-far.md"
brief box-b p8b-mid; echo 'After: p8b-last' >>"$T/box-b/briefs/p8b-mid.md"
brief box-a p8b-last; brief box-a p8b-two
queue box-a "$QL" p8b-last 3700; queue box-a "$QT" p8b-two 3650; queue box-b "$QM" p8b-mid 3600; queue box-b "$Q1" p8b-far 3500
jq --arg p "$Q1" --arg m "$QM" --arg l "$QL" --arg t "$QT" \
  'map(if .ask_id == $p then .priority = 1 elif .ask_id == $m or .ask_id == $l then .priority = 4 elif .ask_id == $t then .priority = 2 else . end)' \
  "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
tick box-b LAUNCH_ID=c-925 "${AFT[@]}" >/dev/null 2>&1
out_a="$(tick box-a LAUNCH_ID=c-935 "${AFT[@]}" 2>&1)"
[[ "$(field "$QM" hold_reason)" == *"held: waiting on p8b-last"* && "$(head -1 "$T/launch.log")" == *" p8b-last" && "$(launches p8b-two)" == 0 ]] &&
  pass "8b every priority 1 row stuck: box-b still sends its prerequisite's hold, the holder's first launch is the chain's last link" ||
  fail "8b stuck chain: $out_a | $(cat "$T/launch.log") | $(hubrow "$QM") | $(cat "$T/holds.log")"

# 9. SPL-8402: a priority 1 row held on its After: holds no row, until it lands -------
P9=83100901-0000-4000-8000-000000000001 O9=83100902-0000-4000-8000-000000000002 O9B=83100903-0000-4000-8000-000000000003
fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.p1sent"
brief box-b p9-far; echo 'After: SPL-78' >>"$T/box-b/briefs/p9-far.md"
brief box-a p9-low; brief box-a p9-low2
queue box-a "$O9" p9-low 3700; queue box-a "$O9B" p9-low2 3650; queue box-b "$P9" p9-far 3500
jq --arg p "$P9" 'map(if .ask_id == $p then .priority = 1 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
tick box-b LAUNCH_ID=c-941 "${AFT[@]}" >/dev/null 2>&1
out_a="$(tick box-a LAUNCH_ID=c-942 "${AFT[@]}" 2>&1)"
[[ "$(launches p9-low)" == 1 && "$(launches p9-far)" == 0 ]] &&
  grep -q "INFO PRIO-01 first (SPL-8402): priority-1 row(s) that cannot start hold no row: ${P9:0:8} (claude:p9-far): held on SPL-78" <<<"$out_a" &&
  pass "9 the holder places a lower row past the only priority 1 row, held on its After: key on box-b" ||
  fail "9 stuck p1: $out_a | $(cat "$T/launch.log") | $(hubrow "$P9")"
git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m 'fix(orc, SPL-78): landed' &&
  git -C "$T/specs" push -q origin master 2>/dev/null
# box-b's pass without its launch (a tick would place the row at once): the After: hold, then the send
on box-b 'spl_asks_init; rows="$(spl_spawn_q_rows)"; spl_spawn_place_after_hold "$(spl_spawn_place_mark "$(spl_spawn_place_home_rows c-001@box-b "$rows")")" >/dev/null; spl_spawn_place_home_p1_send c-001@box-b' "${AFT[@]}" >/dev/null 2>&1
[[ "$(field "$P9" hold_reason)" != *"held: waiting on"* ]] && [[ "$(tail -1 "$T/holds.log")" == "box-b "* ]] &&
  pass "9 SPL-78 landed: box-b takes its \"held: waiting on\" reason off the hub" ||
  fail "9 drop: $(hubrow "$P9") | $(cat "$T/holds.log")"
out_a="$(tick box-a LAUNCH_ID=c-943 "${AFT[@]}" 2>&1)"
[[ "$(launches p9-low2)" == 0 && "$(field "$O9B" state)" == queued ]] &&
  grep -q "INFO PRIO-01 first (SPL-8310): 1 row(s) below priority 1 hold (${O9B:0:8})" <<<"$out_a" &&
  pass "9 the priority 1 row can start now: the holder holds the next lower row again" ||
  fail "9 holds again: $out_a | $(cat "$T/launch.log")"

# 10-11. SPL-8402 R7 c-366 W1: the drop does not depend on .place.p1sent ------------
# p1case N KEY SENT: case 9's rows under ids 8402NN.., held on KEY; SENT (rm|empty)
# is done to box-b's .place.p1sent right before KEY lands; SENT unlanded: KEY
# does not land
p1case() {  # N KEY SENT
  P9="84020${1}1-0000-4000-8000-000000000001"; O9="84020${1}2-0000-4000-8000-000000000002"; O9B="84020${1}3-0000-4000-8000-000000000003"
  fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.p1sent"
  brief box-b "p$1-far"; echo "After: $2" >>"$T/box-b/briefs/p$1-far.md"
  brief box-a "p$1-low"; brief box-a "p$1-low2"
  queue box-a "$O9" "p$1-low" 3700; queue box-a "$O9B" "p$1-low2" 3650; queue box-b "$P9" "p$1-far" 3500
  jq --arg p "$P9" 'map(if .ask_id == $p then .priority = 1 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  tick box-b LAUNCH_ID=c-951 "${AFT[@]}" >/dev/null 2>&1
  tick box-a LAUNCH_ID=c-952 "${AFT[@]}" >/dev/null 2>&1
  [[ "$(launches "p$1-low")" == 1 && "$(field "$P9" hold_reason)" == *"held: waiting on $2"* ]] ||
    fail "$1 setup: the lower row is placed and the priority 1 row's reason is on the hub: $(cat "$T/launch.log") | $(hubrow "$P9")"
  case "$3" in rm) rm -f "$T/box-b/spool/asks/.place.p1sent" ;; empty) : >"$T/box-b/spool/asks/.place.p1sent" ;; unlanded) return 0 ;; esac
  git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m "fix(orc, $2): landed" &&
    git -C "$T/specs" push -q origin master 2>/dev/null
}
# box-b's pass without its launch (as in case 9)
p1home() { on box-b 'spl_asks_init; rows="$(spl_spawn_q_rows)"; spl_spawn_place_after_hold "$(spl_spawn_place_mark "$(spl_spawn_place_home_rows c-001@box-b "$rows")")" >/dev/null; spl_spawn_place_home_p1_send c-001@box-b' "${AFT[@]}" >/dev/null 2>&1; }
# box-b's pass, then a holder tick, 3 times (the reviewer's run)
p1pass() {  # N
  local n="$1" r
  for r in 1 2 3; do
    p1home
    out_a="$(tick box-a LAUNCH_ID="c-96$r" "${AFT[@]}" 2>&1)"
  done
  [[ "$(field "$P9" hold_reason)" != *"held: waiting on"* && "$(launches "p$n-low2")" == 0 && "$(field "$O9B" state)" == queued ]] &&
    grep -q "INFO PRIO-01 first (SPL-8310): 1 row(s) below priority 1 hold (${O9B:0:8})" <<<"$out_a"
}
p1case 10 SPL-80 rm
p1pass 10 &&
  pass "10 .place.p1sent lost before the key lands: box-b still takes the reason off the hub, the holder holds the next lower row" ||
  fail "10 lost file: $out_a | $(hubrow "$P9") | $(cat "$T/launch.log") | $(cat "$T/holds.log")"
p1case 11 SPL-81 empty
p1home
[[ "$(field "$P9" hold_reason)" == *"held: waiting on SPL-81"* ]] &&
  pass "11 CONTROL: a fresh empty .place.p1sent keeps box-b quiet, the reason stays" ||
  fail "11 control: $(hubrow "$P9") | $(cat "$T/holds.log")"
touch -d '-20 minutes' "$T/box-b/spool/asks/.place.p1sent"
p1pass 11 &&
  pass "11 an empty .place.p1sent older than SPAWN_PLACE_P1_RECHECK_MIN: box-b reads the hub and takes the reason off" ||
  fail "11 recheck: $out_a | $(hubrow "$P9") | $(cat "$T/launch.log") | $(cat "$T/holds.log")"

# 12. SPL-8402 R7 c-839 W1: every priority 1 row stuck, its priority 4 prerequisite still exempt --
P12=84021201-0000-4000-8000-000000000001 PP12=84021202-0000-4000-8000-000000000002 TW12=84021203-0000-4000-8000-000000000003
fresh; : >"$T/holds.log"; rm -f "$T/box-a/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.wait" "$T/box-b/spool/asks/.place.p1sent"
brief box-b p12-far; echo 'After: p12-pre' >>"$T/box-b/briefs/p12-far.md"
brief box-a p12-pre; brief box-a p12-two
queue box-a "$PP12" p12-pre 3700; queue box-a "$TW12" p12-two 3650; queue box-b "$P12" p12-far 3500
jq --arg p "$P12" --arg r "$PP12" --arg t "$TW12" 'map(if .ask_id == $p then .priority = 1 elif .ask_id == $r then .priority = 4 elif .ask_id == $t then .priority = 2 else . end)' \
  "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
tick box-b LAUNCH_ID=c-971 "${AFT[@]}" >/dev/null 2>&1
[[ "$(field "$P12" hold_reason)" == *"held: waiting on p12-pre"* && "$(launches p12-far)" == 0 ]] ||
  fail "12 setup: box-b holds its priority 1 row on p12-pre and sends the hub that reason: $(hubrow "$P12") | $(cat "$T/launch.log")"
out_a="$(tick box-a LAUNCH_ID=c-972 "${AFT[@]}" 2>&1)"
[[ "$(launches p12-pre)" == 1 && "$(launches p12-two)" == 0 && "$(field "$TW12" state)" == queued ]] &&
  grep -q "INFO PRIO-01 first (SPL-8402): priority-1 row(s) that cannot start hold no row: ${P12:0:8} (claude:p12-far): held on p12-pre" <<<"$out_a" &&
  pass "12 every priority 1 row stuck: its priority 4 prerequisite keeps its exemption and is placed ahead of the priority 2 row" ||
  fail "12 stuck p1 prerequisite: $out_a | $(cat "$T/launch.log") | $(hubrow "$PP12")"

# 13. SPL-8402 R7 c-428 W1: an earlier hold overwrites the After: line in .place.wait --
# box-b's pass as in case 9, then an agy-quota hold of the same row in .place.wait
p13home() {
  on box-b 'spl_asks_init; rows="$(spl_spawn_q_rows)"; spl_spawn_place_after_hold "$(spl_spawn_place_mark "$(spl_spawn_place_home_rows c-001@box-b "$rows")")" >/dev/null
    spl_spawn_place_wait "$P9" "agy is out of quota until 18:00Z"; spl_spawn_place_home_p1_send c-001@box-b' "${AFT[@]}" P9="$P9" >/dev/null 2>&1
}
p1case 13 SPL-83 unlanded
p13home
[[ "$(field "$P9" hold_reason)" == *"held: waiting on SPL-83"* ]] &&
  pass "13 the After: line overwritten by an agy-quota hold, SPL-83 not landed: box-b keeps the \"held: waiting on\" reason on the hub" ||
  fail "13 keep: $(hubrow "$P9") | $(cat "$T/holds.log")"
git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m 'fix(orc, SPL-83): landed' &&
  git -C "$T/specs" push -q origin master 2>/dev/null
p13home
[[ "$(field "$P9" hold_reason)" != *"held: waiting on"* ]] &&
  pass "13 CONTROL: SPL-83 landed, the same overwritten line: box-b takes the reason off" ||
  fail "13 control: $(hubrow "$P9") | $(cat "$T/holds.log")"

# 14. SPL-8624: the closed head, the spawn-reply of a placing or queued row ------
brief box-a reply-row
S1=73100014-0000-4000-8000-000000000014
spool_msg() {  # DIR MSG_ID BODY: a v:1 spool file as spool-send writes it
  mkdir -p "$1" && jq -n --arg m "$2" --arg b "$3" '{v: 1, msg_id: $m, from: "c-001@box-a", body: $b}' >"$1/$(date -u +%Y%m%dT%H%M%SZ)--$2.json"
}
req_reply() {  # ASK STATUS REQUEST_REF: the holder's request for ASK and box-b's reply
  rm -rf "${T:?}/box-a/spool/c-001/outbox" "${T:?}/box-a/spool/c-001/archive"
  spool_msg "$T/box-a/spool/c-001/outbox" 865e7630-0000-4000-8000-0000000000a1 \
    "$(printf 'spawn-request v1\nkind: claude\nslug: reply-row\nask: %s\n---\n# brief\nask: 00000000-0000-4000-8000-000000000000' "$1")"
  spool_msg "$T/box-a/spool/c-001/archive" 865e7630-0000-4000-8000-0000000000b2 \
    "$(printf 'spawn-reply v1\nstatus: %s\nagent: c-294@box-b\npane: %%16127\nrequest: %s' "$2" "$3")"
}
REQ=865e7630-0000-4000-8000-0000000000a1
fresh; queue box-a "$S1" reply-row 3600; rm -rf "${T:?}/box-a/spool/c-001/outbox" "${T:?}/box-a/spool/c-001/archive"
out="$(tick box-a LAUNCH_ID=c-118 SPAWN_SHARE_LANES_CMD=false ACK_CLOSE="placed: c-294@box-b" 2>&1)"
[[ "$(launches reply-row)" == 0 && "$(field "$S1" reason)" == "placed: c-294@box-b" ]] &&
  grep -q "INFO ask ${S1:0:8} is no longer this placer's since its ack (closed, acked by -): not launched (SPL-8624)" <<<"$out" &&
  pass "14a a head closed on the hub right after the placer's ack is not launched" || fail "14a closed head: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"
fresh; queue box-a "$S1" reply-row 3600; req_reply "$S1" ok "$REQ"
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a "$T/bin/hub" ask ack --fleet main --id "$S1" --by c-001@box-a >/dev/null
out="$(tick box-a LAUNCH_ID=c-118 SPAWN_SHARE_LANES_CMD=false 2>&1)"
[[ "$(launches reply-row)" == 0 && "$(field "$S1" state)" == "done" && "$(field "$S1" reason)" == "placed: c-294@box-b" ]] &&
  grep -q "INFO ask ${S1:0:8}: a spawn-reply says c-294@box-b runs it: closed as placed (SPL-8624)" <<<"$out" &&
  pass "14b a placing row whose box answered ok is closed 'placed: c-294@box-b' by the tick, nothing launched" ||
  fail "14b placing + reply: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"
fresh; queue box-a "$S1" reply-row 3600; req_reply "$S1" ok "$REQ"
out="$(tick box-a LAUNCH_ID=c-118 SPAWN_SHARE_LANES_CMD=false 2>&1)"
[[ "$(launches reply-row)" == 0 && "$(field "$S1" reason)" == "placed: c-294@box-b" ]] &&
  pass "14c a queued head whose box answered ok (a late reply) is closed as placed, never launched a second time" ||
  fail "14c queued + reply: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"
for how in none failed other; do
  fresh; queue box-a "$S1" reply-row 3600
  case "$how" in
    none) rm -rf "${T:?}/box-a/spool/c-001/outbox" "${T:?}/box-a/spool/c-001/archive" ;;
    failed) req_reply "$S1" failed "$REQ" ;;
    other) req_reply "$S1" ok 865e7630-0000-4000-8000-0000000000ff ;;
  esac
  out="$(tick box-a LAUNCH_ID=c-118 SPAWN_SHARE_LANES_CMD=false 2>&1)"
  [[ "$(launches reply-row)" == 1 && "$(field "$S1" reason)" == "placed: c-118@box-a" ]] &&
    pass "14 CONTROL an open head, reply $how: launched and closed 'placed: c-118@box-a'" ||
    fail "14 control $how: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"
done

# 14d. SPL-10403: one file that is not whole JSON costs only itself ----------------
SP14="$T/box-a/spool/c-001"
put14() {  # DIR NAME KIND: a cut request, a whole request (no newline at its end) or an ok reply
  mkdir -p "$SP14/$1"
  case "$3" in
    cut) printf '{"v": 1, "msg_id": "cut", "body": "spawn-request v1\\nask: ' >"$SP14/$1/$2.json" ;;
    req) jq -cj --arg b "$(printf 'spawn-request v1\nask: %s\n---\n# brief' "$S1")" '{v: 1, msg_id: $m, body: $b}' --arg m "$REQ" <<<null >"$SP14/$1/$2.json" ;;
    rep) jq -n --arg b "$(printf 'spawn-reply v1\nstatus: ok\nagent: c-294@box-b\nrequest: %s' "$REQ")" '{v: 1, msg_id: "rep", body: $b}' >"$SP14/$1/$2.json" ;;
  esac
}
replied14() {  # LABEL: the function's lines, its WARN lines in $T/warn14, its jq starts in $T/jq14.n
  out="$(counted jq14 on box-a 'spl_spawn_place_replied c-001@box-a' 2>"$T/warn14")"
  warns="$(grep -c "WARN .*/cut.json is not whole JSON" "$T/warn14")" jqs="$(grep -c '^jq$' "$T/jq14.n")"
  [[ "$out" == "$S1"$'\t'c-294@box-b && "$warns" == 1 && "$jqs" == 1 ]] && pass "14d $1: the pair is found, one WARN names the cut file, one jq" ||
    fail "14d $1: out=[$out] warns=$warns jq=$jqs $(cat "$T/warn14")"
}
for at in first middle last; do
  rm -rf "${SP14:?}/inbox" "$SP14/outbox" "$SP14/archive"
  case "$at" in
    first) put14 inbox cut cut; put14 outbox r1 req; put14 archive r2 rep ;;
    middle) put14 inbox r1 req; put14 outbox cut cut; put14 archive r2 rep ;;
    last) put14 inbox r1 req; put14 outbox r2 rep; put14 archive cut cut ;;
  esac
  : >"$SP14/inbox/empty.json"
  replied14 "cut $at, a zero-byte file beside it"
done
rm -rf "${SP14:?}/inbox" "$SP14/outbox" "$SP14/archive"; put14 outbox cut cut; put14 inbox r1 req; put14 archive r2 rep
for i in $(seq 10 69); do jq -n --arg b "spawn-request v1"$'\n'"ask: 73100014-0000-4000-8000-0000000000$i" '{v: 1, msg_id: "f\($b[-2:])", body: $b}' >"$SP14/inbox/f$i.json"; done
replied14 "the cut file, the request among 60 more in the inbox, its reply in the archive (two batches of 50 before)"
rm -rf "${SP14:?}/inbox" "$SP14/outbox" "$SP14/archive"; put14 inbox r1 req; put14 outbox r2 rep
S2=73100014-0000-4000-8000-000000000015 REQ2=865e7630-0000-4000-8000-0000000000a2
mkdir -p "$SP14/archive"; sed "s/$REQ/$REQ2/; s/$S1/$S2/" "$SP14/inbox/r1.json" >"$SP14/archive/r4.json"; sed "s/$REQ/$REQ2/; s/c-294/c-295/" "$SP14/outbox/r2.json" >"$SP14/inbox/r5.json"
out="$(on box-a 'spl_spawn_place_replied c-001@box-a' 2>"$T/warn14" | sort)"
[[ "$out" == "$S1"$'\t'c-294@box-b$'\n'"$S2"$'\t'c-295@box-b && ! -s "$T/warn14" ]] &&
  pass "14d CONTROL whole files only: the same line as before, no WARN" || fail "14d control: out=[$out] $(cat "$T/warn14")"

# 15. SPL-8809: a home placer starts lanes only on its own box --------------------
# The launcher: "<placer box> <SPAWN_BOX or -> <slug>" per launch; a launch by
# box-b on another box is refused as spawn-window reports the serve's refusal.
cat >"$T/bin/launch15" <<'STUB'
#!/usr/bin/env bash
echo "$SPOOL_DESK_BOX ${SPAWN_BOX:--} ${*: -1}" >>"$LAUNCH_LOG"
if [[ "$SPOOL_DESK_BOX" == box-b && -n "${SPAWN_BOX:-}" && "$SPAWN_BOX" != box-b ]]; then
  echo "spawn-window: the spawn on SPAWN_BOX=$SPAWN_BOX did not start (spawn-remote exit 4)" >&2; exit 8
fi
echo "a-281${SPAWN_BOX:+@$SPAWN_BOX} %42"
STUB
# the pick PICK15 names, box-b's BOX line B15 (default: room), box-a with room
cat >"$T/bin/pick15" <<'STUB'
#!/usr/bin/env bash
echo "BOX box-a  10%  band 50..75  lanes 1/40"
[[ -z "${SPAWN_PLACE_PICK_FRESH:-}" || -z "${L15:-}" ]] || B15="$L15"  # L15: box-b's line at the last look only
echo "BOX box-b  ${B15:-10%  band 50..75  lanes 1/40}"
echo "pick=${PICK15:-box-a} reason=below its low mark"
STUB
printf '#!/usr/bin/env bash\necho '"'"'{"load":[{"box":"box-a","live":true,"clis":["claude","agy"]},{"box":"box-b","live":true,"clis":["claude","agy"]},{"box":"box-c","live":true,"clis":["claude"]}]}'"'"'\n' >"$T/bin/load15"
chmod +x "$T/bin/launch15" "$T/bin/pick15" "$T/bin/load15"
ENV15=(SPAWN_PLACE_LAUNCH_CMD="$T/bin/launch15" SPAWN_PLACE_PICK_CMD="$T/bin/pick15" SPAWN_PLACE_LOAD_CMD="$T/bin/load15" "SPAWN_PLACE_BOXES=box-a box-b box-c" LANE_MIX_INSTANCE=0)
G1=73100015-0000-4000-8000-000000000001 G2=73100015-0000-4000-8000-000000000002
fresh15() { echo '[]' >"$T/hub/main.json"; : >"$T/launch.log"; : >"$T/send.log"; rm -f "$T"/box-?/spool/asks/.place.*; }
queue15() {  # BOX ID VENDOR SLUG
  brief "$1" "$4"
  line_up "$1" "$2" "$3" "$4" 3600 "${ENV15[@]}"
  [[ "$(field "$2" state)" == queued ]] || fail "15 setup: $4 is not queued: $(hubrow "$2")"
}
waits15() { grep -F "$2" "$T/$1/spool/asks/.place.wait" 2>/dev/null; }
blocks15() { grep -c " blocker " "$T/send.log"; }

fresh15; queue15 box-b "$G1" agy agy-row
out="$(tick box-b "${ENV15[@]}" 2>&1)"
[[ "$(cat "$T/launch.log")" == "box-b box-b agy-row" && "$(field "$G1" reason)" == "placed: a-281@box-b" && "$(blocks15)" == 0 ]] &&
  pass "15a an agy row, the box pick names box-a: the home placer launches it on box-b, its own box" ||
  fail "15a home agy: $out | $(hubrow "$G1") | $(cat "$T/launch.log" "$T/send.log")"

for b15 in "400%  band 50..75  lanes 1/40" "10%  band 50..75  CORDONED until 12:00Z"; do
  fresh15; queue15 box-b "$G1" agy agy-row
  tick box-b "${ENV15[@]}" B15="$b15" >/dev/null 2>&1
  out="$(tick box-b "${ENV15[@]}" B15="$b15" 2>&1)"
  [[ ! -s "$T/launch.log" && "$(blocks15)" == 0 && "$(field "$G1" state)" == queued && "$(field "$G1" acked_by)" == "" ]] &&
    [[ -n "$(waits15 box-b "pinned to box-b: box box-b ")" ]] &&
    pass "15b box-b has no room (${b15%%  lanes*}): two ticks launch nothing, the row stays queued, no blocker" ||
    fail "15b no room ($b15): $out | $(hubrow "$G1") | $(cat "$T/launch.log" "$T/send.log")"
done

# SPL-9730: over its high mark (not its overflow mark), box-a under its band
over15() { fresh15; queue15 box-b "$G1" claude "$1"; shift; out="$(tick box-b "${ENV15[@]}" B15="130%  band 70..80  lanes 1/40" "$@" 2>&1)"; }
over15 over-row
[[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-b "box box-b is at 130% of its cores, over its high mark 80%, while box-a is under its band (10% < 50%): the orch holder starts it there")" ]] &&
  pass "15f the home box at 130 %, over its high mark, box-a under its band: no author lane here, the wait line says why" || fail "15f over: $out | $(cat "$T/launch.log")"
brief box-a over-row; out="$(tick box-a "${ENV15[@]}" 2>&1)"
[[ "$(field "$G1" reason)" == "placed: a-281"* && "$(cat "$T/launch.log")" == "box-a "*" over-row" && "$(cat "$T/launch.log")" != *" box-b "* ]] && pass "15f the holder, with the brief, starts it" || fail "15f holder: $out | $(cat "$T/launch.log")"
over15 hand-box-b-own-row; [[ ! -s "$T/launch.log" && -n "$(waits15 box-b "pinned to box-b: box box-b at 130% is at or over its high mark (80%)")" ]] &&
  pass "15f a row hand-pinned to that box waits there too, at its high mark (SPL-9736; it started there before)" || fail "15f pinned: $out | $(cat "$T/launch.log")"
sed -i 's/^echo "BOX box-a  10%  band 50..75/echo "BOX box-a  ${A15:-10%}  band 50..75/' "$T/bin/pick15"
for a15 in 60% "10%  HW THROTTLE (cpu pressure 20 > 15): not picked"; do  # SPL-10222: it started here until then
  over15 over-row "A15=$a15"; [[ ! -s "$T/launch.log" && -n "$(waits15 box-b "no room: box box-b is at 130% of its cores, over its high mark 80% (a home placer")" ]] && pass "15f no other box takes it (box-a $a15): it waits all the same" || fail "15f no other: $out"
done

# Only a plain author row is held: a ci, a land, a takeover and a LAND-brief row
# start here. hold: over its mark when the tick reads the boxes (the pin hold);
# look: only at the last look before the launch.
kind15() {  # AT CLASS SLUG [HEADING]
  local at=(B15="$O15"); [[ "$1" == hold ]] || at=(L15="$O15")
  fresh15; queue15 box-b "$G1" claude "$3"
  jq --arg c "$2" '.[0].class = $c' "$T/hub/main.json" >"$T/hub/new.json" && mv "$T/hub/new.json" "$T/hub/main.json"
  [[ -z "${4:-}" ]] || sed -i "1s/.*/# $4/" "$T/box-b/briefs/$3.md"
  out="$(tick box-b "${ENV15[@]}" "${at[@]}" 2>&1)"
}
O15="130%  band 70..80  lanes 1/40"
for at15 in hold look; do
  for k15 in "ci|ci-red-row|" "bug|some-fix-land-fe236be4|" "bug|some-fix-takeover-r1|" "bug|headed-row|Lane brief: LAND the fix"; do
    IFS='|' read -r c15 s15 h15 <<<"$k15"
    kind15 "$at15" "$c15" "$s15" "$h15"
    [[ "$(cat "$T/launch.log")" == "box-b box-b $s15" ]] && pass "15f $at15: the $c15 row $s15 is not held, it starts here" || fail "15f $at15 $s15: $out | $(cat "$T/launch.log")"
  done
  kind15 "$at15" bug plain-row
  [[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-b "over its high mark 80%, while box-a is under its band")" ]] &&
    pass "15f $at15: CONTROL a plain author row is still held" || fail "15f $at15 plain: $out | $(cat "$T/launch.log")"
done
O15="10%  band 70..80  CORDONED until 12:00Z" kind15 hold ci ci-red-row
[[ ! -s "$T/launch.log" && -n "$(waits15 box-b "is CORDONED")" ]] && pass "15f CONTROL a cordon still holds a ci row" || fail "15f ci cordon: $out | $(cat "$T/launch.log")"

fresh15; queue15 box-b "$G1" claude hand-box-a-pin-row; queue15 box-b "$G2" claude next-row
out="$(tick box-b "${ENV15[@]}" 2>&1)"
[[ "$(cat "$T/launch.log")" == "box-b box-b next-row" && "$(field "$G1" state)" == queued && "$(blocks15)" == 0 ]] &&
  [[ -n "$(waits15 box-b "home placer: it is pinned to box-a")" ]] &&
  pass "15c a row pinned to box-a holds on the home placer, the row behind it goes in the same tick" ||
  fail "15c pinned: $out | $(hubrow "$G1") | $(cat "$T/launch.log" "$T/send.log")"
brief box-a hand-box-a-pin-row; : >"$T/launch.log"
out="$(tick box-a "${ENV15[@]}" 2>&1)"
[[ "$(cat "$T/launch.log")" == "box-a box-a pin-row" && "$(field "$G1" state)" == "done" ]] &&
  pass "15c the holder, with the brief, places that row on box-a" || fail "15c holder: $out | $(hubrow "$G1") | $(cat "$T/launch.log")"

fall="$(on box-b 'spl_asks_init; SPAWN_PLACE_ONLY_BOX=$ONLY15; spl_spawn_place_pin_fallover claude box-b 200 some-row' "${ENV15[@]}" ONLY15=box-b 2>/dev/null)"
ctl="$(on box-b 'spl_asks_init; SPAWN_PLACE_ONLY_BOX=$ONLY15; spl_spawn_place_pin_fallover claude box-b 200 some-row' "${ENV15[@]}" ONLY15= 2>/dev/null)"
[[ -z "$fall" && "$ctl" == box-a ]] && pass "15d a review seat never falls over from a home placer's box (CONTROL: the holder's falls over to box-a)" ||
  fail "15d fall-over: home '$fall' holder '$ctl'"

fresh15; queue15 box-a "$G1" agy agy-row
out="$(tick box-a "${ENV15[@]}" PICK15=box-b 2>&1)"
[[ "$(cat "$T/launch.log")" == "box-a box-b agy-row" && "$(field "$G1" reason)" == "placed: a-281@box-b" ]] &&
  pass "15e CONTROL the holder still launches an agy row on the picked box-b" || fail "15e agy: $out | $(hubrow "$G1") | $(cat "$T/launch.log")"
fresh15; queue15 box-a "$G2" claude hand-box-b-far-row
out="$(tick box-a "${ENV15[@]}" 2>&1)"
[[ "$(cat "$T/launch.log")" == "box-a box-b far-row" && "$(field "$G2" state)" == "done" ]] &&
  pass "15e CONTROL the holder still launches a row pinned to box-b there" || fail "15e pin: $out | $(hubrow "$G2") | $(cat "$T/launch.log")"

# 16. SPL-9542: two placers fill at once from one queue: no row starts twice ------
echo '[]' >"$T/hub/main.json"; : >"$T/launch.log"
rm -f "$T"/box-?/spool/asks/.place.{wait,last,agent,starts,filled}
printf '#!/usr/bin/env bash\nexec flock "%s/hub.lock" "%s/bin/hub" "$@"\n' "$T" "$T" >"$T/bin/hub-locked"; chmod +x "$T/bin/hub-locked"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "BOX $SPOOL_DESK_BOX  load5 1  cpus 25  0%%  x  band 70..85 (box)  idle 90%% mem 40 GB"\necho "pick=$SPOOL_DESK_BOX reason=idle"\n' >"$T/bin/pick16"; chmod +x "$T/bin/pick16"
for i in 1 2 3 4 5; do for b in box-a box-b; do brief "$b" "two-$i"; done; queue box-b "9542160$i-0000-4000-8000-000000000001" "two-$i" 3600; done
E16=(ASKS_HUB_CMD="$T/bin/hub-locked" SPAWN_PLACE_PICK_CMD="$T/bin/pick16" SPAWN_PLACE_HOME_MIN=0)
tick box-a LAUNCH_ID=c-961 "${E16[@]}" >"$T/16a" 2>&1 & tick box-b LAUNCH_ID=c-962 "${E16[@]}" >"$T/16b" 2>&1 & wait
n="$(awk '{ print $NF }' "$T/launch.log" | sort | uniq -c | awk '{ print $1 }' | sort -u)"
[[ "$n" == 1 && "$(grep -c '^box-a ' "$T/launch.log")" -gt 0 && "$(grep -c '^box-b ' "$T/launch.log")" -gt 0 && "$(grep -c . "$T/launch.log")" -gt 2 ]] &&
  pass "16 two placers fill at once from the same five rows: both start lanes, no row twice" || fail "16: $(cat "$T/launch.log") | $(tail -5 "$T/16a") | $(tail -5 "$T/16b")"

# 17. SPL-9867: a lost race costs one row, not the round -------------------------
race17() {  # BOX ROWS [env...]: one round of BOX on ROWS rows, no start left over from an earlier case
  local b="$1" i n="$2" x; shift 2
  echo '[]' >"$T/hub/main.json"; : >"$T/launch.log"
  rm -f "$T"/box-?/spool/asks/.place.{wait,last,agent,starts,filled} "$T"/box-?/spool/asks/*.json
  for ((i = 1; i <= n; i++)); do for x in box-a box-b; do brief "$x" "race-$i"; done; queue box-b "9867170$i-0000-4000-8000-000000000001" "race-$i" 3600; done
  out="$(tick "$b" LAUNCH_ID=c-971 "${E16[@]}" "$@" 2>&1)"
  got="$(awk '{ print $NF }' "$T/launch.log" | paste -sd' ')"
}
lost17() { grep -c "another placer took it first: skipped, the next row goes (SPL-9867)" <<<"$out"; }
for b in box-a box-b; do
  o=box-b; [[ "$b" == box-a ]] || o=box-a
  race17 "$b" 5 RACE_ACK_BY="c-001@$o" RACE_ACK_ID=98671701
  [[ "$got" == "race-2 race-3 race-4" && "$(lost17)" == 1 && "$(field 98671701-0000-4000-8000-000000000001 acked_by)" == "c-001@$o" ]] &&
    grep -q "WARN the hub did not take the ack of ask 98671701: hub refused: ask_held" <<<"$out" &&
    pass "17a $b loses the first row to $o: it starts the next three in the same round, never the lost one" || fail "17a $b: started '$got' | $out"
  race17 "$b" 5 RACE_ACK_BY="c-001@$o" SPAWN_PLACE_HOLD_TRIES=3
  [[ -z "$got" && "$(lost17)" == 3 ]] && pass "17b $b loses every row to $o: nothing started, the round ends after SPAWN_PLACE_HOLD_TRIES (3) acks" || fail "17b $b: started '$got' | $out"
done
race17 box-b 1 RACE_ACK_BY=c-001@box-a
[[ -z "$got" && "$(lost17)" == 1 ]] && pass "17c the lost row is the only one: nothing started, the round ends" || fail "17c: started '$got' | $out"
for say in "hub refused: bad_frame (400): ask_op" "hub refused: ask_closed (409): already done by c-001@box-a: placed: c-972@box-a" "dial tcp: i/o timeout"; do
  race17 box-b 3 ACK_SAY_ID=98671701 ACK_SAY="$say"
  [[ -z "$got" && "$(lost17)" == 0 ]] && grep -qF "$say" <<<"$out" && pass "17d CONTROL the ack fails with '${say%%(*}': the round ends as before" || fail "17d $say: started '$got' | $out"
done

# 18. SPL-9989 (spec 157 4.19.10 J2): a box whose own run is on (any_row) takes
#     any row it may run, whoever queued it; the holder starts nothing there --------
cat >"$T/bin/pick18" <<'STUB'
#!/usr/bin/env bash
for b in box-a box-b; do
  m=""; [[ " ${BOX_PICK_OWN_RUNS:-} " != *" $b "* ]] || m="  OWN RUN takes its rows itself: not picked"
  echo "BOX $b  load5 1  cpus 25  4%  x  band 70..85 (box)$m"
done
[[ " ${BOX_PICK_OWN_RUNS:-} " == *" box-b "* ]] && echo "pick=box-a reason=x" || echo "pick=box-b reason=x"
STUB
chmod +x "$T/bin/pick18"
cnf18() { printf 'env: {box: {intake: {per_box: {%s}}}}\n' "$1" >"$T/cnf18.yaml"; }
E18=("${ENV15[@]}" ASKS_HUB_CMD="$T/bin/hub-locked" SPAWN_PLACE_PICK_CMD="$T/bin/pick18" SPAWN_PLACE_CNF="$T/cnf18.yaml" BOX_PICK_CNF="$T/cnf18.yaml" SPL_PRIVATE_CNF="$T/none.yaml")
one18() { rm -rf "$T"/box-?/spool/asks/.place.* "$T"/box-?/spool/asks/*.json; fresh15; queue15 box-a "$G1" "${2:-claude}" "$1"; brief box-b "$1"; }
got18() { cat "$T/launch.log"; }
cnf18 'box-b: {any_row: true}'
one18 a-row; out="$(tick box-b "${E18[@]}" 2>&1; tick box-b "${E18[@]}" 2>&1; tick box-a "${E18[@]}" 2>&1)"
[[ "$(got18)" == "box-b box-b a-row" && "$(field "$G1" reason)" == "placed: a-281@box-b" ]] &&
  pass "18a a row queued on box-a, the holder there: box-b's own run starts it, once" || fail "18a: $out | $(got18)"
one18 a-row agy; out="$(tick box-a "${E18[@]}" 2>&1)"; [[ "$(got18)" == "box-a "* && "$(got18)" != *" box-b "* ]] &&
  pass "18b the holder starts nothing on box-b, though the plain pick names it" || fail "18b: $out | $(got18)"
one18 hand-box-b-far-row; out="$(tick box-a "${E18[@]}" 2>&1)"
[[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-a "own run: it is pinned to box-b")" ]] && pass "18c the holder leaves a row pinned to box-b in line, and says why" || fail "18c: $out | $(got18)"
out="$(tick box-b "${E18[@]}" 2>&1)"; [[ "$(got18)" == "box-b box-b far-row" ]] && pass "18c box-b's own run starts it" || fail "18c own: $out | $(got18)"
one18 a-row; out="$(on box-b 'spl_asks_holder() { :; }; do_spl_spawn_place' "${E18[@]}" 2>&1)"
[[ "$(got18)" == "box-b box-b a-row" ]] && pass "18d nobody holds the orch role: box-b's own run starts the row" || fail "18d: $out | $(got18)"
one18 hand-box-a-pin-row; out="$(tick box-b "${E18[@]}" 2>&1)"
[[ ! -s "$T/launch.log" && -n "$(waits15 box-b "home placer: it is pinned to box-a")" ]] && pass "18e a row pinned to box-a stays off box-b" || fail "18e: $out | $(got18)"
one18 a-row; rm "$T/box-b/briefs/a-row.md"; out="$(tick box-b "${E18[@]}" 2>&1)"
[[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued ]] && pass "18f its brief is not on box-b yet: not started there, it stays queued" || fail "18f: $out | $(got18)"
one18 a-row; touch "$T/hub/down"; out="$(tick box-b "${E18[@]}" 2>&1)"; rm "$T/hub/down"
[[ ! -s "$T/launch.log" ]] && pass "18g the hub is silent: nothing starts" || fail "18g: $out | $(got18)"
cnf18 ''; printf 'box_pick:\n  - box-b any_row=true\n' >"$T/ov18.yaml"; one18 a-row; out="$(tick box-b "${E18[@]}" SPL_PRIVATE_CNF="$T/ov18.yaml" 2>&1)"
[[ "$(got18)" == "box-b box-b a-row" ]] && pass "18j the switch in the private overlay's box_pick item counts too" || fail "18j: $out | $(got18)"
for c18 in true false; do  # 18k SPL-9990: the switch order_here, a priority 1 row whose brief is on box-a only
  cnf18 "box-b: {any_row: true, order_here: $c18}"; one18 a-row; rm "$T/box-b/briefs/a-row.md"; queue15 box-a "$G2" claude low-row; brief box-b low-row
  jq -c --arg i "$G1" 'map(.priority = (if .ask_id == $i then 1 else 3 end))' "$T/hub/main.json" >"$T/h18" && mv "$T/h18" "$T/hub/main.json"
  out="$(tick box-b "${E18[@]}" 2>&1)"; want="box-b box-b low-row"; [[ "$c18" == true ]] || want=""
  [[ "$(got18)" == "$want" ]] && pass "18k order_here $c18: box-b starts '${want##* }' past a priority 1 row it cannot start" || fail "18k $c18: $out | $(got18)"
done
cnf18 'box-a: {any_row: true}, box-b: {any_row: true}'; one18 a-row
tick box-a "${E18[@]}" >"$T/18a" 2>&1 & tick box-b "${E18[@]}" >"$T/18b" 2>&1 & wait
[[ "$(grep -c . "$T/launch.log")" == 1 && "$(field "$G1" state)" == "done" ]] && pass "18h both boxes at once: one start" || fail "18h: $(got18) | $(tail -4 "$T/18a") | $(tail -4 "$T/18b")"
for c18 in '' 'box-b: {any_row: yes-please}'; do
  cnf18 "$c18"; one18 a-row; out="$(tick box-b "${E18[@]}" 2>&1)"; [[ ! -s "$T/launch.log" ]] || fail "18i ($c18) box-b: $out | $(got18)"
  one18 hand-box-b-far-row; out="$(tick box-a "${E18[@]}" 2>&1)"
  [[ "$(got18)" == "box-a box-b far-row" ]] && pass "18i switch off ('$c18'): box-b starts nothing, the holder starts box-b's row there, as before" || fail "18i ($c18) holder: $out | $(got18)"
done

# 19. SPL-7786: queued again with another vendor while the tick runs -------------
V1=73100019-0000-4000-8000-000000000019 V2=7310001a-0000-4000-8000-00000000001a
brief box-a vendor-row; brief box-a vendor-next
again() { printf '%s ask queue --fleet main --id %s --by c-003@box-a --placement %s:vendor-row' "$T/bin/hub" "$V1" "$1"; }
agy19() { fresh; queue box-a "$V1" vendor-row 3600; HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a bash -c "$(again agy)" >/dev/null; }
tick19() { tick box-a LAUNCH_ID=c-919 SPAWN_SHARE_LANES_CMD=false "$@"; }
vendors() { awk '{ print $2 ":" $NF }' "$T/launch.log" | paste -sd' '; }
agy19; queue box-a "$V2" vendor-next 1800
[[ "$(field "$V1" placement)" == agy:vendor-row ]] || fail "19 set-up: $(hubrow "$V1")"
out="$(tick19 MID_TICK="$(again claude)" 2>&1)"
[[ "$(vendors)" == "claude:vendor-next" && "$(field "$V1" state)" == queued ]] &&
  grep -q "INFO ask ${V1:0:8} was queued again as claude:vendor-row since this tick read it as agy:vendor-row: not started, the next tick judges it (SPL-7786)" <<<"$out" &&
  pass "19a queued again agy -> claude after the tick's read: agy is not started, the row behind it goes" || fail "19a: $(vendors) | $out | $(hubrow "$V1")"
out="$(tick19 2>&1)"
[[ "$(vendors)" == "claude:vendor-next claude:vendor-row" && "$(field "$V1" reason)" == "placed: c-919@box-a" ]] &&
  pass "19a the next tick starts the new vendor, once" || fail "19a next: $(vendors) | $out | $(hubrow "$V1")"
agy19; q19="$(field "$V1" q)"
out="$(tick19 RACE_PLACE=claude:vendor-row 2>&1)"
[[ -z "$(vendors)" && "$(field "$V1" state)" == queued && "$(field "$V1" q)" == "$q19" && "$(field "$V1" placement)" == claude:vendor-row ]] &&
  grep -q "INFO ask ${V1:0:8} was queued again as claude:vendor-row since this tick read it as agy:vendor-row: put back in line" <<<"$out" &&
  pass "19b queued again right before the ack: agy is not started, the row is back in line at its place" || fail "19b: $(vendors) | $out | $(hubrow "$V1")"
out="$(tick19 2>&1)"
[[ "$(vendors)" == "claude:vendor-row" ]] && pass "19b the next tick starts the new vendor" || fail "19b next: $(vendors) | $out | $(hubrow "$V1")"
agy19; out="$(tick19 MID_TICK="$(again agy)" 2>&1)"
[[ "$(vendors)" == "agy:vendor-row" ]] && pass "19c CONTROL queued again with the same placement: started in the same tick" || fail "19c: $(vendors) | $out | $(hubrow "$V1")"
cat >"$T/bin/pick19" <<'STUB'
#!/usr/bin/env bash
k="${BOX_PICK_KIND:-}"; w="  $k weekly 10%"; [[ "$k" != grok ]] || w="  grok weekly 100% >= 90%: not picked"
echo "BOX box-a  load5 1.0  cpus 16  6%  under  band 70..90 (box)${k:+$w}"
echo "pick=box-a reason=box-a is under its band"
STUB
chmod +x "$T/bin/pick19"; brief box-a c919-reviewer
fresh; queue box-a "$V2" hand-box-a-c919-reviewer 1800
HUB_DIR="$T/hub" SPOOL_DESK_BOX=box-a "$T/bin/hub" ask queue --fleet main --id "$V2" --by c-003@box-a --placement grok:hand-box-a-c919-reviewer >/dev/null
out="$(tick19 SPAWN_PLACE_PICK_CMD="$T/bin/pick19" 2>&1)"
grep -q "review seat placed as grok, goes on as agy" <<<"$out" && [[ "$(vendors)" == "agy:c919-reviewer" ]] &&
  pass "19d CONTROL a review seat the tick itself moved grok -> agy starts in the same tick" || fail "19d: $(vendors) | $out | $(hubrow "$V2")"

# (e), (f): the two reads alone, on a hub answer that carries acked_by as it is
# (the hub stub above drops an empty one). read19 ROW CALL -> "<rc> | <log>"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\nprintf "{\\"asks\\":[%%s]}\\n" "$ROW19"\n' >"$T/bin/hub19"; chmod +x "$T/bin/hub19"
read19() { local o rc=0; o="$(on box-a "$2" LANE_FLEET=main ASKS_HUB_CMD="$T/bin/hub19" ROW19="$1" 2>&1)" || rc=$?; echo "$rc | $o"; }
row19() { printf '{"ask_id":"%s","state":"%s","acked_by":%s,"placement":%s}' "$V1" "$1" "$2" "$3"; }
want19() {  # NAME ROW CALL RC LOG_PART
  local got; got="$(read19 "$2" "$3")"
  if [[ "$got" == "$4 | "* && "$got" == *"$5"* && ( -n "$5" || "$got" == "$4 | " ) ]]; then pass "$1"; else fail "$1: $got"; fi
}
before() { printf 'spl_spawn_place_unclaimed %s "%s"' "$V1" "$1"; }
after() { printf 'spl_spawn_place_still_ours c-001@box-a %s "%s"' "$V1" "$1"; }
for by in '""' null '"c-009@box-b"'; do
  want19 "19e queued, acked_by $by, same placement: started" "$(row19 queued "$by" '"agy:vendor-row"')" "$(before agy:vendor-row)" 0 ""
done
want19 '19e queued, acked_by "", another placement: not started, the log names both' "$(row19 queued '""' '"claude:vendor-row"')" "$(before agy:vendor-row)" 10 "queued again as claude:vendor-row since this tick read it as agy:vendor-row"
want19 '19e queued, acked_by "", a placement with spaces: started' "$(row19 queued '""' '"agy:a  b "')" "$(before 'agy:a  b ')" 0 ""
for p in '""' null; do
  want19 "19e queued, acked_by \"\", placement $p, read as none: started" "$(row19 queued '""' "$p")" "$(before '')" 0 ""
done
want19 '19e the row is not in the list: not started' '' "$(before agy:vendor-row)" 10 "left the queue since this tick read it: not placed (closed"
want19 '19f back in line since the ack, acked_by "": not launched, the placement is not named as its holder' "$(row19 queued '""' '"agy:vendor-row"')" "$(after agy:vendor-row)" 10 "(queued, acked by -)"
want19 '19f acked, acked_by "": not launched, the placement is not named as its holder' "$(row19 acked '""' '"agy:vendor-row"')" "$(after agy:vendor-row)" 10 "(acked, acked by -)"
want19 '19f acked by this placer, a placement with spaces: launched' "$(row19 acked '"c-001@box-a"' '"agy:a  b "')" "$(after 'agy:a  b ')" 0 ""
for p in '""' null; do
  want19 "19f acked by this placer, placement $p, read as none: launched" "$(row19 acked '"c-001@box-a"' "$p")" "$(after '')" 0 ""
done
want19 '19f the row is not in the list: not launched' '' "$(after agy:vendor-row)" 10 "(closed, acked by -)"

# 20. SPL-10080: the holder's box over its high mark, an own-run box under its band ---
cat >"$T/bin/pick20" <<'STUB'
#!/usr/bin/env bash
echo "BOX box-a  ${A20:-load5 13.8  cpus 16  86%  full  band 70..80 (box)}"
m=""; [[ " ${BOX_PICK_OWN_RUNS:-} " != *" box-b "* ]] || m="  OWN RUN takes its rows itself: not picked"
echo "BOX box-b  ${B20:-load5 14.8  cpus 25  59%  under  band 70..85 (box)}$m  idle 60% mem 57 GB"
[[ -n "$m" ]] && echo "pick=box-a reason=box-a has the most free CPU" || echo "pick=box-b reason=box-b has the most free CPU"
STUB
chmod +x "$T/bin/pick20"
E20=("${E18[@]}" SPAWN_PLACE_PICK_CMD="$T/bin/pick20")
one20() {  # SLUG [VENDOR] [CLASS] [HEADING]: one row queued on box-a, its brief on both boxes
  cnf18 'box-b: {any_row: true}'; one18 "$1" "${2:-claude}"
  jq --arg c "${3:-bug}" '.[0].class = $c' "$T/hub/main.json" >"$T/hub/new.json" && mv "$T/hub/new.json" "$T/hub/main.json"
  [[ -z "${4:-}" ]] || sed -i "1s/.*/$4/" "$T/box-a/briefs/$1.md"
}
here20() { [[ "$(got18)" == "box-a "*" $2" ]] && pass "20$1" || fail "20$1: $out | $(got18)"; }
over20() {  # SPL-10222: until then each of these started on the holder's box, at 86 %
  [[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-a "no room: box box-a at 86% is at or over its high mark (80%), and ")" ]] && pass "20$1: it waits, never on the holder's box over its mark" || fail "20$1: $out | $(got18)"
}
one20 a-row; out="$(tick box-a "${E20[@]}" 2>&1)"
[[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-a "own run: box box-a is at 86% of its cores, over its high mark 80%, while box-b is under its band (59% < 70%): its own run starts it there")" ]] &&
  pass "20a the holder's box at 86 % (70..80), box-b at 59 % (70..85): no author lane on the holder's box, the wait line names both" || fail "20a: $out | $(got18)"
out="$(tick box-b "${E20[@]}" 2>&1; tick box-a "${E20[@]}" 2>&1)"
[[ "$(got18)" == "box-b box-b a-row" && "$(field "$G1" reason)" == "placed: a-281@box-b" ]] && pass "20a box-b's own run starts it, once" || fail "20a own: $out | $(got18)"
for k20 in "ci-red-row|ci|" "some-fix-land-fe236be4|bug|" "some-fix-takeover-r1|bug|" "headed-row|bug|# Lane brief: LAND the fix"; do
  IFS='|' read -r s20 c20 h20 <<<"$k20"
  one20 "$s20" claude "$c20" "$h20"; out="$(tick box-a "${E20[@]}" 2>&1)"; here20 "b the $c20 row $s20 starts on the holder's box, as before" "$s20"
done
for b20 in "72%  in band  band 70..85 (box)" "59%  under  band 70..85 (box)  CORDONED (until 2026-01-15T13:00:00Z)" "59%  under  band 70..85 (box)  DEGRADED (3 beats)" \
  "59%  under  band 70..85 (box)  lanes 9/9 (cap 9/box), AT LANE CAP: not picked" "no load sample"; do
  one20 a-row; out="$(tick box-a "${E20[@]}" B20="$b20" 2>&1)"; over20 "c box-b '$b20'"
done
for a20 in "79%  in band  band 70..80 (box)" "no load sample"; do
  one20 a-row; out="$(tick box-a "${E20[@]}" A20="$a20" 2>&1)"; here20 "c CONTROL the holder's box '$a20': it starts there" a-row
done
one20 a-row claude bug "Box: box-a ONLY"; out="$(tick box-a "${E20[@]}" 2>&1)"; over20 "d its brief says Box: box-a ONLY"
one20 a-row claude bug "Workspace: ws-one"; printf 'env: {box: {pick: {per_box: {box-b: {never_workspaces: [ws-one]}}}, intake: {per_box: {box-b: {any_row: true}}}}}\n' >"$T/cnf18.yaml"
out="$(tick box-a "${E20[@]}" 2>&1)"; over20 "d box-b never runs its workspace"
sed 's/{"box":"box-b","live":true,"clis":\["claude","agy"\]}/{"box":"box-b","live":true,"clis":["claude"]}/' "$T/bin/load15" >"$T/bin/load20"; chmod +x "$T/bin/load20"
one20 a-row agy; out="$(tick box-a "${E20[@]}" SPAWN_PLACE_LOAD_CMD="$T/bin/load20" 2>&1)"; over20 "d an agy row, no agy on box-b"
one20 a-row agy; out="$(tick box-a "${E20[@]}" 2>&1)"; [[ ! -s "$T/launch.log" ]] && pass "20d CONTROL an agy row, agy in on box-b: it waits for box-b" || fail "20d agy: $out | $(got18)"
for m20 in 29 31; do
  one20 a-row; printf '%s\t%s\n' "$G1" "$(( $(date +%s) - m20 * 60 ))" >"$T/box-a/spool/asks/.place.own"; out="$(tick box-a "${E20[@]}" 2>&1)"
  if (( m20 > 30 )); then over20 "e box-b did not take it in 30 min"
  else [[ ! -s "$T/launch.log" ]] && pass "20e CONTROL after $m20 min it still waits, the clock is not set back" || fail "20e $m20: $out | $(got18)"; fi
done

# 21. SPL-10179 (spec 157 4.19.10 J4): the round's line and the reason of each row --
cat >"$T/bin/pick21" <<'STUB'
#!/usr/bin/env bash
echo "BOX box-a  load5 1  cpus 25  4%  x  band 70..85 (box)"
echo "BOX box-b  load5 ${LOAD21:-1}  cpus 25  $(( ${LOAD21:-1} * 4 ))%  x  band 70..85 (box)"
echo "pick=${PICK21:-box-b} reason=x"
STUB
chmod +x "$T/bin/pick21"
L21="$T/box-b/spool/dispatch/intake-rounds.tsv"
E21=("${E18[@]}" "${AFT[@]}" SPAWN_PLACE_PICK_CMD="$T/bin/pick21" SPOOL_VENDOR_CLIS_CMD="echo claude")
id21() { printf '73100020-0000-4000-8000-%012d' "$1"; }
round21() { rm -f "$L21"*; out="$(tick box-b "${E21[@]}" "$@" 2>&1)"; }
col21() { awk -F'\t' -v k="$1" -v c="$2" '$2 == k { print $c }' "$L21" 2>/dev/null; }
why21() { awk -F'\t' -v i="$(id21 "$1")" '$4 == i { print $7 }' "$L21" 2>/dev/null; }
has21() { if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1: '$2' has no '$3' | $(cat "$L21" 2>/dev/null) | $out"; fi; }  # NAME GOT PART
four21() {
  rm -rf "$T"/box-?/spool/asks/.place.* "$T"/box-?/spool/asks/*.json; fresh15
  queue15 box-a "$(id21 1)" claude after-row; brief box-b after-row; echo 'After: SPL-77' >>"$T/box-b/briefs/after-row.md"
  queue15 box-a "$(id21 2)" claude hand-box-a-pin-row; brief box-b hand-box-a-pin-row
  queue15 box-a "$(id21 3)" agy agy-row; brief box-b agy-row
  queue15 box-a "$(id21 4)" claude room-row; brief box-b room-row
}
cnf18 'box-b: {any_row: true, reasons: true}'
four21; round21 SPAWN_PLACE_WINDOWS_CMD="echo 40"
has21 "21a a row on its After: line" "$(why21 1)" "waiting on SPL-77: not landed"
has21 "21a a row pinned to box-a" "$(why21 2)" "it is pinned to box-a"
has21 "21a a row whose vendor is out here" "$(why21 3)" "agy program or its login is missing on box-b"
has21 "21a a row with no room" "$(why21 4)" "no room: agent windows 40 >= the ceiling 40"
[[ "$(col21 ROW 7 | sort -u | grep -c .)" == 4 && "$(grep -c . "$L21")" == 5 && -z "$(grep none-seen "$L21")" && ! -s "$T/launch.log" ]] &&
  pass "21a four rows, four reasons, one line of the round, no agent session" || fail "21a lines: $(cat "$L21") | $out"
[[ "$(col21 ROUND 1)" =~ ^20[0-9-]+T[0-9:]+Z$ && "$(col21 ROUND 1)" == "$(col21 ROW 1 | sort -u)" ]] && has21 "21a ... it names what ended the round" "$(col21 ROUND 12)" "no room: agent windows 40" && has21 "21a load, marks, coming, room, started, waiting" "$(awk -F'\t' -v OFS='|' '$2 == "ROUND" { print $4, $5, $6, $7, $8, $9, $10, $11 }' "$L21")" "4.0|70|85|0|4.0|yes|0|4" || fail "21a time"
four21; round21
[[ "$(got18)" == "box-b box-b room-row" && -z "$(why21 4)" && "$(col21 ROW 4 | grep -c .)" == 3 && "$(col21 ROUND 10)" == 1 ]] && pass "21b room: the row that started has no reason, the other three have" || fail "21b: $(got18) | $(cat "$L21") | $out"
four21; round21 LOAD21=24
[[ "$(col21 ROW 7 | grep -c "over its high mark 85%")" == 3 && "$(why21 2)" == *"pinned to box-a"* && "$(col21 ROUND 9)" == "no: not under its low mark"* ]] &&
  pass "21c over its high mark: the load is what says no first, also to the row on its After: line" || fail "21c: $(cat "$L21") | $out"
fresh15; queue15 box-a "$(id21 1)" claude r1; for n in $(seq 1 60); do brief box-b "r$n"; done
jq -c '.[0] as $r | [range(1; 61) | . as $n | $r + {ask_id: ($r.ask_id[0:33] + ($n + 100 | tostring)), placement: "claude:r\($n)"}]' "$T/hub/main.json" >"$T/h21" && mv "$T/h21" "$T/hub/main.json"
round21 SPAWN_PLACE_FILL_STARTS_PER_TICK=2 LANE_MIX_INSTANCE=0
[[ "$(col21 ROUND 10)" == 2 && "$(col21 ROUND 11)" == 58 && "$(col21 ROW 7 | sort | uniq -c)" == *"58 the round ended before its turn: it made 2 start(s), the most of one round" ]] &&
  pass "21d 60 rows, 2 of them start: 58 reasons" || fail "21d: $(col21 ROUND 10) | $(col21 ROW 7 | sort | uniq -c) | $(tail -5 <<<"$out")"
fresh15; round21; [[ "$(grep -c . "$L21")" == 1 && "$(col21 ROUND 11)" == 0 ]] && pass "21e no row: the round's line alone" || fail "21e: $(cat "$L21") | $out"
four21; touch "$T/hub/down"; round21; rm "$T/hub/down"
[[ "$(col21 ROUND 11)|$(col21 ROUND 12)" == "?|the hub did not answer" && "$(grep -c . "$L21")" == 1 ]] && pass "21f the hub is silent: the line says so" || fail "21f: $(cat "$L21") | $out"
round21 SPAWN_PLACE_REASONS_LOG=/dev/full; grep -q "WARN the round's line and reasons could not be written" <<<"$out" && [[ "$(got18)" == *room-row* ]] &&
  pass "21g a full disk: one WARN, the start goes on" || fail "21g: $(got18) | $out"
four21; tick box-b "${E21[@]}" LOAD21=24 >"$T/21a" 2>&1 & tick box-b "${E21[@]}" LOAD21=24 >"$T/21b" 2>&1 & wait
awk -F'\t' '($2 == "ROUND" && NF == 12) || ($2 == "ROW" && NF == 7) { next } { exit 1 }' "$L21" && pass "21h two runs at once: every line is whole" || fail "21h: $(cat "$L21")"
round21 LOAD21=24; out="$(tick box-b "${E21[@]}" LOAD21=24 SPAWN_PLACE_REASONS_MAX_KB=1 2>&1)"
[[ "$(col21 ROUND 1 | grep -c .)" == 1 && "$(grep -c ROUND "$L21.1")" == 1 ]] && pass "21i over its size the log is turned over" || fail "21i: $(wc -c "$L21"*)"
cnf18 'box-b: {any_row: true}'; four21; round21 LOAD21=24
[[ ! -e "$L21" && ! -e "$T/box-b/spool/asks/.place.run/reasons" ]] && pass "21j switch off: nothing is written" || fail "21j: $(cat "$L21")"

# 22. SPL-10222: every box busy, none under its low mark -------------------------
cat >"$T/bin/pick22" <<'STUB'
#!/usr/bin/env bash
b=("box-a ${A22:-85} ${AB22:-70..80}" "box-b ${B22:-89} 70..85" "box-c ${C22:-89} ${CB22:-70..85}") pick=""
[[ -z "${SPAWN_PLACE_PICK_FRESH:-}" || -z "${L22:-}" ]] || b[1]="box-b $L22 70..85"
for l in "${b[@]}"; do
  read -r n p r <<<"$l"; echo "BOX $n  load5 $p  cpus 100  $p%  x  band $r (box)  idle 40% mem 57 GB"
  [[ "${BOX_PICK_HIGH:-}" == 1 ]] && (( p >= ${r#*..} )) || pick="${pick:-$n}"
done
[[ -z "${BOX_PICK_HIGH:-}" ]] || echo "high" >>"$HIGH_LOG"
echo "pick=${pick:-hold} reason=x"
STUB
printf '#!/usr/bin/env bash\necho "HIGH=${BOX_PICK_HIGH:-}" >>"$HIGH_LOG.launch"\nexec "%s" "$@"\n' "$T/bin/launch15" >"$T/bin/launch22"
chmod +x "$T/bin/pick22" "$T/bin/launch22"
E22=("${E18[@]}" SPAWN_PLACE_PICK_CMD="$T/bin/pick22" SPAWN_PLACE_LAUNCH_CMD="$T/bin/launch22" HIGH_LOG="$T/high" SPAWN_PLACE_RUN_DIR=)
run22() {  # BOX CNF SLUG [env...]: one row, one tick of BOX
  local b="$1" c="$2" s="$3"; shift 3; rm -f "$T"/high*; cnf18 "$c"; one18 "$s"; out="$(tick "$b" "${E22[@]}" "$@" 2>&1)"
}
held22() { [[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && "$(waits15 "$2" "$3" | grep -c .)" == 1 ]] && pass "22$1" || fail "22$1: $out | $(got18) | $(waits15 "$2" "")"; }  # NAME BOX LINE
went22() { [[ "$(got18)" == "$2" ]] && pass "22$1" || fail "22$1: $out | $(got18)"; }  # NAME LAUNCH
N22="no room: box box-b is at 89% of its cores, over its high mark 85%"
run22 box-b 'box-b: {any_row: true}' a-row; held22 "a own run, box-b at 89 % (70..85), no box under its band: no author lane there" box-b "$N22"
cnf18 ''; one18 a-row; jq -c '.[0].writer_box = "box-b"' "$T/hub/main.json" >"$T/h22" && mv "$T/h22" "$T/hub/main.json"
out="$(tick box-b "${E22[@]}" 2>&1)"; held22 "a the same for a home placer" box-b "$N22"
run22 box-b 'box-b: {any_row: true}' a-row B22=85; held22 "b exactly at the high mark: it waits" box-b "over its high mark 85%"
run22 box-b 'box-b: {any_row: true}' a-row B22=84; went22 "b CONTROL under it: it starts" "box-b box-b a-row"
run22 box-b 'box-b: {any_row: true}' a-row B22=84 L22=86; held22 "b over it at the last look: it waits" box-b "over its high mark 85%"
run22 box-a '' a-row; held22 "c the holder, every box over its mark: nothing starts" box-a "no room: box box-a at 85% is at or over its high mark (80%), and no box that takes the row is under its own"
for s22 in some-fix-land-fe236be4 some-fix-takeover-r1; do run22 box-a '' "$s22"; went22 "c CONTROL $s22 starts, the launcher picks as before" "box-a - $s22"; done
run22 box-a '' a-row CB22=70..90; went22 "d box-c at 89 % of 70..90: it starts, the box left to the launcher's pick" "box-a - a-row"
[[ "$(cat "$T/high.launch")" == HIGH=1 ]] && pass "22d ... which is asked for a box under its high mark only" || fail "22d: $(cat "$T/high.launch")"
run22 box-a '' a-row; queue15 box-a "$G2" claude some-fix-land-fe236be4; tick box-a "${E22[@]}" >/dev/null 2>&1; went22 "e a landing behind the held row starts" "box-a - some-fix-land-fe236be4"
p22() { rm -f "$T"/high*; cnf18 "$1"; one18 a-row; queue15 box-a "$G2" claude some-reviewer; sed -i '1s/.*/# Lane brief: review the fix/' "$T/box-a/briefs/some-reviewer.md"
  jq -c --arg i "$G1" 'map(if .ask_id == $i then .priority = 1 else .priority = 3 | .flag = "bypass" | .flag_msg = "994f2257-8ad1-4010-88c8-4f0a16230937" end)' "$T/hub/main.json" >"$T/h22" && mv "$T/h22" "$T/hub/main.json"; out="$(tick box-a "${E22[@]}" 2>&1)"; }
p22 ''; held22 "f a priority 1 author row waits too" box-a "no room: box box-a at 85%"
grep -q "waits on a capacity hold (pinned to box-a: box box-a at 85% is at or over its high mark (80%)): pausing" <<<"$out" && pass "22f ... and asks for the pause (SPL-9736)" || fail "22f pause: $out"
out="$(tick box-a "${E22[@]}" 2>&1)"; went22 "f the next tick starts a review seat past it (SPL-9429)" "box-a - some-reviewer"

# 23. SPL-10382: an agy lane of a hosted workspace -------------------------------
printf '#!/usr/bin/env bash\necho "$LOAD23"\n' >"$T/bin/load23"
printf '#!/usr/bin/env bash\necho "$SPOOL_DESK_BOX ${SPAWN_BOX:--} $1 $3 $5" >>"$LAUNCH_LOG"\necho "a-281${SPAWN_BOX:+@$SPAWN_BOX} %%42"\n' >"$T/bin/launch23"
chmod +x "$T/bin/load23" "$T/bin/launch23"
H23="$(printf %s ws-x | sha256sum | cut -c1-12)" HOME23="$T/fleet/ws-x/ws-x"
map23() {  # A B [LIVE_B]: what each box says it hosts (JSON, "-" = no hosts entry)
  jq -nc --arg a "$1" --arg b "$2" --argjson up "${3:-true}" '{hub: "ok", load: [{box: "box-a", live: true, clis: ["claude", "agy"]}, {box: "box-b", live: $up, clis: ["claude", "agy"]}],
    hosts: [["box-a", $a], ["box-b", $b] | select(.[1] != "-") | {box: .[0], age_s: 1200, ws: (.[1] | fromjson), unread: false}]}'
}
E23=("${ENV15[@]}" SPAWN_PLACE_LOAD_CMD="$T/bin/load23" SPAWN_PLACE_LAUNCH_CMD="$T/bin/launch23" SPL_FLEET_WS_BASE="$T/fleet" "SPAWN_PLACE_BOXES=box-a box-b")
run23() {  # VENDOR SLUG WORKSPACE MAP [env...]: one row on box-a, the holder; its tick
  local v="$1" s="$2" w="$3"; export LOAD23="$4"; shift 4; fresh15; queue15 box-a "$G1" "$v" "$s"
  [[ -z "$w" ]] || sed -i "1i Workspace: $w" "$T/box-a/briefs/$s.md"
  [[ "$s" != *-reviewer ]] || sed -i '1i # Lane brief: review the fix' "$T/box-a/briefs/$s.md"
  out="$(tick box-a "${E23[@]}" "$@" 2>&1)"
}
went23() { [[ "$(cat "$T/launch.log")" == "$2" ]] && pass "23$1" || fail "23$1: $out | $(cat "$T/launch.log") | $(waits15 box-a "")"; }  # NAME LAUNCH
held23() {  # NAME LINE
  [[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-a "workspace agy: $2")" && "$out$(cat "$T/box-a/spool/asks/.place.wait")" != *ws-x* ]] &&
    pass "23$1" || fail "23$1: $out | $(cat "$T/launch.log") | $(waits15 box-a "")"
}
Y="{\"$H23\":\"y\"}" N="{\"$H23\":\"n\"}" Q="{\"$H23\":\"?\"}"
run23 agy a-row ws-x "$(map23 '{}' "$Y")"; went23 "a box-b hosts it and has its sign-in, the pick says box-a: box-b, in its home" "box-a box-b agy $HOME23 a-row"
[[ "$(field "$G1" reason)" == "placed: a-281@box-b" ]] && pass "23a ... closed as placed there" || fail "23a close: $(hubrow "$G1")"
run23 agy a-row ws-x "$(map23 '{}' "$Y" | jq -c '.load[].clis = ["claude"]')"; went23 "a OUR agy is in on no box: its own sign-in counts, it starts" "box-a box-b agy $HOME23 a-row"
run23 agy a-row ws-x "$(map23 '{}' "$N")"; held23 "b no agy sign-in there: held" "its workspace has no agy sign-in on box-b"
run23 agy a-row ws-x "$(map23 '{}' "$Q")"; held23 "b its sign-in could not be read: held" "box-b hosts its workspace and could not read"
run23 agy a-row ws-x "$(map23 "$Y" "$Y")"; held23 "b two boxes claim it: held" "box-a and box-b both say they host its workspace"
run23 agy a-row ws-x "$(map23 '{}' "$Y" false)"; held23 "b the hosting box is silent: held" "box-b hosts its workspace and is away, its last load row is 20 min old"
run23 agy a-row ws-x "$(map23 '{}' null)"; held23 "b no claim, box-b's row does not say: held" "no box says it hosts its workspace, and box-b did not say"
run23 agy a-row ws-x "$(map23 '{}' -)"; held23 "b ... nor has it a row at all: held" "no box says it hosts its workspace, and box-b did not say"
run23 agy a-row ws-x ""; held23 "b no lane map: held" "the lane map did not say which box hosts its workspace"
run23 agy hand-box-a-a-row ws-x "$(map23 '{}' "$Y")"; held23 "b pinned by hand to another box: held" "it is pinned to box-a, and box-b hosts its workspace"
run23 agy a-row ws-x "$(map23 '{}' "$Y")" B15="10%  band 50..75  CORDONED until 12:00Z"
[[ ! -s "$T/launch.log" && -n "$(waits15 box-a "pinned to box-b: box box-b is CORDONED")" ]] && pass "23c the hosting box is cordoned: held, no other box" || fail "23c: $out | $(cat "$T/launch.log") | $(waits15 box-a "")"
run23 agy a-row-reviewer ws-x "$(map23 '{}' "$Y")" B15="400%  band 50..75  lanes 1/40"
[[ ! -s "$T/launch.log" && -n "$(waits15 box-a "no fall-over: that box hosts its workspace")" ]] && pass "23c a review seat, the hosting box full: no fall-over to another" || fail "23c review: $out | $(cat "$T/launch.log")"
run23 agy a-row-reviewer ws-x "$(map23 '{}' "$Y")"; went23 "c CONTROL with room it starts there" "box-a box-b agy $HOME23 a-row-reviewer"
run23 agy a-row ws-x "$(map23 '{}' "$N")"; jq -c '.[0].priority = 1' "$T/hub/main.json" >"$T/h23" && mv "$T/h23" "$T/hub/main.json"
queue15 box-a "$G2" claude b-row; out="$(tick box-a "${E23[@]}" 2>&1)"; went23 "d held, a priority 1 row: the priority 3 row behind it starts" "box-a - claude $T b-row"
look23() { on box-a 'spl_asks_init; spl_spawn_place_ws_launch c-001@box-a "$G1" '"$1"' "$SPAWN_PLACE_BRIEF_DIR/a-row.md" "$B23"; echo "rc=$? $REPLY"' "${E23[@]}" G1="$G1" B23="$2" 2>&1 | tail -1; }  # VENDOR BOX
run23 agy a-row ws-x "$(map23 '{}' "$Y")" SPAWN_PLACE_WINDOWS_CMD=false
[[ "$(look23 agy box-b)|$(look23 claude box-a)" == "rc=0 $HOME23|rc=0 " && "$(look23 agy box-a)|$(look23 agy "")" == "rc=1 |rc=1 " ]] && [[ -n "$(waits15 box-a "workspace agy: box-b hosts its workspace, and this start names no box")" ]] &&
  pass "23d the last check before a launch: agy on the hosting box only, a seat that fell over to agy too" || fail "23d last check: $(look23 agy box-b)|$(look23 agy box-a)|$(look23 agy "")|$(look23 claude box-a) | $(waits15 box-a "")"
fresh15; queue15 box-b "$G1" agy a-row; sed -i '1i Workspace: ws-x' "$T/box-b/briefs/a-row.md"
LOAD23="$(map23 "$Y" '{}')" tick box-b "${E23[@]}" >/dev/null 2>&1; [[ ! -s "$T/launch.log" && -n "$(waits15 box-b "workspace agy: box-a hosts its workspace: it starts there, not on box-b")" ]] && pass "23d box-b's own run never starts box-a's row" || fail "23d own run: $(cat "$T/launch.log") | $(waits15 box-b "")"
LOAD23="$(map23 '{}' "$Y")" tick box-b "${E23[@]}" >/dev/null 2>&1; went23 "d ... and starts its own" "box-b box-b agy $HOME23 a-row"
run23 agy a-row ws-x "$(map23 '{}' '{}')"; went23 "e CONTROL no box hosts it: our own workspace, placed as before" "box-a - agy $T a-row"
run23 agy a-row "" "$(map23 '{}' null)"; went23 "e CONTROL no Workspace line: placed as before" "box-a - agy $T a-row"
run23 claude a-row ws-x "$(map23 '{}' "$Y")"; went23 "e CONTROL another vendor: placed as before" "box-a - claude $T a-row"
# 23f. a Workspace: line that does not read is no reason to start on our sign-in
bad23() {  # NAME: held with the one line, the value nowhere in the logs; a start by hand refused alike
  [[ ! -s "$T/launch.log" && "$(field "$G1" state)" == queued && -n "$(waits15 box-a "workspace agy: its Workspace: line cannot be read")" &&
     "$out$(cat "$T/box-a/spool/asks/.place.wait")" != *[Ss]ome-[Nn]ame* && "$(look23 agy box-a)" == "rc=1 " ]] &&
    pass "23f$1" || fail "23f$1: $out | $(cat "$T/launch.log") | $(waits15 box-a "") | $(look23 agy box-a)"
}
M23="$(map23 '{}' '{}')"
run23 agy a-row Some-Name "$M23" SPAWN_PLACE_WINDOWS_CMD=false; bad23 " capitals: held"
run23 agy a-row '"some-name"' "$M23" SPAWN_PLACE_WINDOWS_CMD=false; bad23 " quotes: held"
run23 agy a-row 'ws-x\nWorkspace: some-name' "$M23" SPAWN_PLACE_WINDOWS_CMD=false; bad23 " two different lines: held"
run23 agy a-row 'ws-x\nWorkspace: ws-x' "$M23"; went23 "f CONTROL the same line twice: placed as before" "box-a - agy $T a-row"
run23 claude a-row Some-Name "$M23"; went23 "f CONTROL another vendor: placed as before" "box-a - claude $T a-row"
run23 agy a-row t1 "$M23"; went23 "f CONTROL t1: placed as before" "box-a - agy $T a-row"
fresh15; queue15 box-a "$G1" agy a-row; sed -i '1i the Workspace: Some-Name in a text line\n```\nWorkspace: Some-Name\n```\n  **Workspace:** `ws-x`' "$T/box-a/briefs/a-row.md"
out="$(LOAD23="$M23" tick box-a "${E23[@]}" 2>&1)"; went23 "f CONTROL the word in a text line or a code block, stars round the slug: placed as before" "box-a - agy $T a-row"

echo "spl-spawn-place-cross-box: $fails failure(s)"
(( fails == 0 ))
