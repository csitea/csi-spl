#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spawn requests wait in a DB queue with a position and a placer
#          takes the head when there is room (owner HUM-10, t1 c9beaa77 msg
#          ca668844; rdb 0180). The hub is a stub with the contract of
#          `spool ask` plus ask_op queue (positions per role: priority, then
#          class, then enqueued_at).
#   1. enqueue: the sender is told "queued, position N of M" on its task (an
#      owner topic uuid becomes dispatch-<topic8>); a second request is 2 of 2
#  1b. SPL-5325: a placed brief with no Topic: on a dispatch-<word> ask is
#      refused at the enqueue with the placer's links line (CONTROLS: a hub
#      uuid, a dispatch-<topic8> ask, a Topic: line all queue)
#  1c. SPL-8125: with no ASK_BY and no SPOOL_AGENT_ID the reply is sent as the
#      caller's proven id (a seat 3 pane, fake /proc); a cron job keeps the
#      LEASE_ORCH fallback (CONTROL)
#   2. the asks tick past ASKS_OWNER_MIN and the re-raise time: a queued ask
#      is never re-raised, escalated or dead-lettered (CONTROL: the same ask
#      left open IS raised and told to the owner)
#   3. ceiling full (40 windows) -> stays queued; the load target says hold
#      -> stays queued; a machine that does not hold the orch role places
#      nothing
#   4. the ceiling frees -> the head is launched (placement + brief), closed
#      "placed: <ID>@<box>", its sender told; the next one moves to 1 of 1
#   5. the gap: a second placement waits the 3 min floor; past it, it waits
#      until the placed lane's heartbeat progress_ts moved past the launch,
#      at most SPAWN_PLACE_GAP_MIN (10); no, an old or unreadable heartbeat
#      or a failed launch holds to it; the load target holds regardless.
#      SPL-3574: an agy lane (no heartbeat.json) with a metered token-burn
#      bucket here, or a lane on another box with a metered by_agent row on
#      the hub, past the launch ends it too (CONTROLS: an unmetered sample,
#      burn before the launch, another id or box hold to the ceiling)
#   6. no placement -> ONE blocker to the holder, the ask is placing; the
#      next tick places nothing else (one at a time); past
#      SPAWN_PLACE_LOCK_MIN it goes back to position 1; do_spl_spawn_placed
#      closes it and tells the sender
#   7. the launcher's HOLD (exit 10) puts it back at position 1
#   8. do_spl_spawn_queue lists POS, PRIO, sender and summary
#      (SPL-8996: a row the hub says After: rows wait on shows "<p> blocks: <n>")
#      (SPL-7709: a row whose brief says Blocker: shows <class>+blocker)
#  SPL-4955: a row of an archived topic is declined, not placed (near the end)
#  SPL-5671: the enqueue refuses an ask whose topic or ASK_DISCUSSION is
#      archived (FATAL, no queue row), queues a live one, and queues on a
#      failed or too-old read with one WARN; do_spl_spawn_queue marks a queued
#      row of an archived topic, not a live one, and a failed read marks
#      nothing with one WARN (after SPL-4955)
#  21. spec 150 row B10b: ASK_DISCUSSION at enqueue fills the row's discussion
#      while NULL, never overwrites; a bad id is refused
#  10. SPL-1817 (rdb 0195, owner t1 3209f8b8 msg 8cb6cc7d): an enqueue with
#      no class, a bad one, an urgent feature or a bypass of a bug is refused;
#      the queue orders by class; the placer takes the class furthest under
#      its band of the live lanes (CONTROL: the queue's own head is another
#      row), a ci head or a bypass as it is; unknown lanes are left out; the
#      supply blocker goes to the dispatch holder once per gap (CONTROL: none
#      while a row of that class is queued); do_spl_spawn_share lists the
#      shares, verdicts and the bypass
#  11. SPL-2042: a queue of [handed ask, launchable ask] places the
#      launchable one in the next tick; a stalled hand-off back at position
#      1 waits behind a launchable ask; a launch in flight keeps one at a time
#  12. SPL-2088: a hand-pinned slug (hand-<box>-<slug>, <box>hand-<slug>)
#      finds the brief of <slug> and launches with SPAWN_BOX=<box>; the
#      pinned box past its overflow mark HOLDs it (CONTROL: under it, it
#      launches); a hand-off touches no .place.last (CONTROL: a launch does);
#      SPL-7944: a dashed box id pins whole (hand-lab-deb-box-<slug> launches
#      with SPAWN_BOX=lab-deb-box, its brief found), and a pin that names no
#      known box is refused at enqueue, nothing queued (RED before: box "lab")
#  12b. SPL-4009: a head pinned to a full box blocks nothing: the unpinned
#      row behind it is placed in the same tick (CONTROLS: every row pinned
#      to the full box -> nothing launched, each holds; the box with room ->
#      the pinned head is placed first)
#  13. SPL-2263: a mistral placement whose brief names csi-spl-wui/ launches
#      claude, agy when its "Kind:" is specs_and_docs or i18n (SPL-2942, an R7
#      review of a claude author stays cross-vendor) (CONTROL: a docs brief
#      naming no csi-spl-wui/ stays mistral); SPL-3627: a brief under the
#      data rule ("Data: secret", or the prose "Data rule:") launches
#      agy like any docs brief since SPL-7604, never qwen
#  13b. SPL-3018: the agy swap target out of quota (agy's banner in the
#      watchdog's pane capture, or an S2 kind=limit verdict on an a- lane): a
#      review row holds, queued, and blocks no other row; a non-review docs
#      row launches claude (CONTROL: a banner past its reset launches agy)
#  13b2. SPL-3846: with a fresh agent-run.tsv, the banner and the S2 of a
#      dead a- id hold nothing (CONTROL: a live id's still hold; no fresh
#      report = liveness unknown, they hold); an answered agy probe newer
#      than the S2 drops it (CONTROL: a probe older than it does not)
#  13b3. SPL-3998/SPL-5078: the other box's watchdog blocker (S2 kind=limit
#      on a live a- lane there) puts that box out, and a row waits only with
#      every box out (CONTROLS: the other box alone is not out everywhere; a
#      dead remote lane or a blocker past its reset leaves that box in; no
#      lane map or rows only = unknown, the blocker counts)
#  13b4. SPL-4020: an agy row is judged against the box it launches on: the
#      pick names sat, sat's watchdog blocker (its lane live there, SPL-5078)
#      -> launched on this box (SPAWN_BOX), and HOLDS with the
#      reset when this box is full or the row is pinned to sat (CONTROLS: the
#      pick names this box -> launched here; no blocker -> as before, no
#      SPAWN_BOX). SPL-5208: sat's blocker from a CLOSED lane still steers a
#      row to this box when it is in with room; this box full, or this box
#      out too -> not held, launched on sat (SPL-5078 W1), once that
#      blocker is older than LANE_MIX_LIMIT_FRESH; a FRESH one from a closed
#      lane counts as live (SPL-7232): this box full or the row pinned to sat
#      -> HOLD; a row placed as mistral and swapped to agy runs the lane map
#      too (R7 W4)
#  13c. SPL-3024: a row placed directly as agy:<slug> holds while agy is out
#      of quota, review or not (CONTROL: agy in quota launches it as agy)
#      SPL-3138: agy back but the row not launched (ceiling full): its agy
#      WAIT line is gone, a line of an ask no longer queued is pruned
#      (CONTROL: a non-agy reason is kept)
#  13d. SPL-3470: a placed row queued on another box (writer_box sat) whose
#      brief is not here HOLDS: queued, never acked or handed to the holder,
#      .place.wait names sat, and a launchable row behind it is placed in the
#      same tick; the brief copied here -> it launches and its WAIT line is
#      gone (CONTROL: the same missing brief on a row queued from this box is
#      handed to the holder, as before)
#  14. SPL-2429: a human sender (HUM-<n>@box) has no spool inbox: its
#      "queued" and "placed" notes go to the dispatch lease holder, naming
#      the human, the full topic and the lane; nothing is sent to the HUM id;
#      no lease = one WARN (CONTROL: an agent sender is still told itself)
#  15. owner HUM-10 msg 91bf8278 (mistral does docs and reviews only): a
#      mistral placement of a coding kind (SPAWN_KIND, else the brief's
#      "Kind:", none counting as coding) is refused at enqueue, and a row
#      queued anyway launches claude (CONTROL: mistral_coding_allowed true
#      queues it and launches mistral)
#  16. SPL-2508: a brief whose epic is done, diss or archived on the hub (the
#      hub answers not_found for an archived one) is not queued, one FATAL
#      line names the brief, the epic and the fix (CONTROL: an open epic and a
#      hub that does not answer queue it); a row queued while its epic was
#      open whose epic closed since is handed to the holder with the reason,
#      not launched (CONTROL: an open epic launches)
#  18. spec 143 4.4 (SPL-2790): a launched row's brief "Kind:" and
#      "Category:" are recorded on the hub's request before the launch; a
#      brief with neither sends no category op and places as before
#      (CONTROL); a path the hub refuses is one WARN line and the row is
#      still placed
#  19. SPL-3349: the owner's review-seat GO (msg 994f2257) takes a review
#      seat (a placement slug ending in -reviewer) of class bug: queued
#      as feature + bypass on the hub (SPL-5638), in the local bypass log, listed by
#      do_spl_spawn_share; the GO on a non-seat or with no placement, and
#      another owner id on a seat, are still refused; bug OVER its band and
#      feature UNDER, the bypassed seat is placed before the feature (CONTROL:
#      a non-seat bug queued without the GO waits, the feature is placed)
#      SPL-3762: a -reviewer placement queued with no SPAWN_BYPASS gets the
#      standing GO at enqueue (logged, one INFO line) and is placed first;
#      SPAWN_URGENT on a seat and a non-reviewer slug are unchanged
#      SPL-5638: a bug or refactor seat queued with no SPAWN_BYPASS goes to
#      the hub as feature + bypass, one INFO line names the class change
#      (RED CONTROL: the old unflagged queue of the seat); a feature seat
#      logs its bypass as before (CONTROL)
#      SPL-8893 (19g, trunk red goes first, owner form 53e2a77c): a review
#      seat queued SPAWN_CLASS=ci stays ci, no bypass, position 1 ahead of a
#      feature + bypass seat (RED CONTROL: before, feature + bypass at its
#      place); a bug seat is still feature + bypass (CONTROL)
#  22. spec 153 3.22.9 C125 (row Q9): SPAWN_PARENT_LANE at the allowance of
#      cnf env.box.prio_helpers is refused with a named reason; one under is
#      queued with the parent's discussion and a Parent-Lane: line; a lane
#      raised from 4 to 1 may then queue 3; a placed helper's live lane still
#      counts; every failed read refuses (RED CONTROL: before Q9 no check, the
#      helper at the allowance is queued; CONTROL: no SPAWN_PARENT_LANE queues)
# 22b. SPL-8307: SPAWN_TAKEOVER_OF=c-595@box-desk writes `Takeover-Of:
#      c-595@box-desk` into the takeover brief once (a re-queue adds no
#      second line); the dry run writes nothing; a bad id, no SPAWN_PLACE or a
#      brief naming another lane is refused, nothing queued (RED CONTROL:
#      before SPL-8307 no line was written; CONTROL: no SPAWN_TAKEOVER_OF
#      writes none)
#  20. spec 150 C405: do_spl_spawn_queue prints PRIO, the hub's discussion
#      priority 1..5 (3 without one), next to POS; the json view carries it
#      (RED CONTROL: the column dropped)
#  23. spec 153 3.22.4 + 3.22.8 (row Q3, C103 + the holds send): on the C103
#      golden (csi-spl-api .../hub/testdata/fleet-queue-c103.json, pinned to
#      GET /v1/operator/fleet-queue by TestFleetQueueMatchesTheQueue)
#      spl_spawn_q_rows lists the route's ask ids, order and count (RED
#      CONTROL: a planted class filter on the route's side differs); the
#      placer sends the .place.wait map as ONE ask holds, again only when it
#      changed, {} when it emptied; a refused send WARNs once per map and is
#      retried; a full tick ends with the send (CONTROL: before Q3 no holds
#      call at all)
#  p24-02 (perf round 24 row 02, SPL-7100): the queue view reads every queued
#      row's topic states in one --topics call per kind (at most 2 over 40
#      rows and 41 topics), with the lines of the per-topic hooks; an older
#      hub or binary falls back to the per-topic reads (81, pinned); a hub
#      that does not answer costs one call per kind (RED CONTROL: 81 calls)
#   9. do_spl_spawn_place_install_cron writes ONE line whose PATH has
#      /usr/local/bin (yq lives there; cron's own PATH is /usr/bin:/bin) and
#      runs under flock -n; idempotent; remove takes only its line
#  42. owner HUM-10 t1 91992830 (mistral sits on no review): a mistral
#      placement of any review shape is refused at enqueue, and a review row
#      queued before launches agy, or grok for an agy author or a secret-class
#      brief (CONTROL: mistral_review_allowed true queues every shape)
# 42c. SPL-8301: a review seat whose vendor is out goes to the next vendor of
#      agy -> grok -> claude (CONTROL: a coding row holds)
#  43. SPL-6521: a logged review seat pinned to a box (hand-<box>-) is judged
#      at the seats' own overflow mark: at 247% of a 90% high it places,
#      with the fleet pick holding too (CONTROLS: at 310% it holds; a
#      non-review pinned row, a -reviewer slug with no review heading and a
#      seat with no mark set hold at 180%)
#  44. SPL-6539: a pinned claude or grok row holds on its vendor's weekly
#      mark and on DISK (plain claude 94% >= 90%, seat 96% >= 95%, grok
#      unknown past its mark, DISK 88% >= 85%; one pick per (vendor, seat));
#      CONTROLS: a seat at 94% and a clean box place on sat
#  45. SPL-7202 (spec 039 section Reviewer): an R7 seat (slug -reviewer or
#      -r7) sets its brief's Issue: key's reviewer to the slug at the
#      enqueue and to <ID>@<box> once placed (do_spl_spawn_placed and the
#      placer); the hub's bad_reviewer for the slug leaves it, the ask is
#      queued anyway. CONTROLS: a plain slug and a -panel-seat write nothing,
#      a seat with no Issue: line writes nothing and still queues; 45f a
#      language -review seat writes nothing; 45g the live write is bounded
#      (rc 124 on every one of 40 quick timeouts, its children gone), a call
#      in time keeps its output and rc, and so under the caller's set -e
#      45h SPL-8780 R7 W3: an R7 seat whose Issue: key its own enqueue filed
#      (Issue-Filed:) writes no reviewer, queued or placed
#  46. SPL-8031: a row pinned to a CORDONED, DEGRADED or RECOVERING box with
#      a dashed id holds for every vendor, agy included; once the cordon is
#      gone it launches, and a failed launch (exit 8, back in line) leaves no
#      stale CORDONED hold line in .place.wait (RED CONTROL: 46b on 6f3492568)
#  47. SPL-8310: PRIO-01 first and alone: a priority 1 row held on another box
#      holds every lower row, nothing launched (RED on 4fb4cedfe); a priority
#      1 row goes before a ci row; CONTROL: none -> the lower row places; an
#      After: prerequisite of a priority 1 brief is not held; 47e-i (R7 c-221
#      W1-W5): by issue key, through a chain, named by the hub hold reason of
#      a far brief, across hand pins; an acked unplaced priority 1 row holds
#      (since SPL-8402 behind a priority 1 row that can start, 8310ff01);
#      47m-r SPL-8402: priority 1 rows held on unlanded After: keys (the
#      2026-12-18 queue) hold no row (RED on e9edcd80e0: 50 of 53 held);
#      CONTROL: one that can start holds them; landed -> they hold again; a
#      far brief's hub hold reason; the WAIT line says it does not hold
#  48. SPL-8443: an R7 seat (slug -reviewer, a hand pin too) whose brief does
#      not ask for the `review: <you>@<box> ... ran: ... | log:` first line
#      is refused at the enqueue, one FATAL line, nothing queued; CONTROLS: a
#      seat brief with the line and a lander brief without it queue;
#      SPAWN_HEADER_CHECK=off skips the read
#  49. SPL-8525: DRY_RUN=1 of the enqueue lists the hub and writes nothing
#      (no queue op, no discussion, no After:/Issue-Role: line, no note),
#      one DRY_RUN line; DRY_RUN=yes is refused; CONTROL: unset queues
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
mkdir -p "$T/bin" "$T/hub" "$T/briefs" "$T/agent-home"
export SPOOL_TEST=1
# spec 166 rows B9 and B10: the placer runs at the wall clock here; the
# work windows are pinned open (their own test: spl-work-windows.tst.sh)
export WORK_WINDOW_FORCE=open
# The specs repo the enqueue's epic+spec check reads (LI_SPEC_REPO): spec 135
# on origin/master. No issue without an epic and a git spec (owner HUM-10, t1
# 7a98c2d1 msg 5863d0d6): a placed brief names both.
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
export LI_SPEC_REPO="$T/specs"
# Every placed brief names its discussion too (spec 153 3.20, SPL-4797): case 16c.
# Every R7 seat brief (slug -reviewer) asks for the review: first line (SPL-8443): case 48.
# shellcheck disable=SC2016 # the backticks are the brief's literal text
RL='ONE first line `review: <you>@<box> claude PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<your session log path>`'
ES=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\nTopic: 7c0de153-0000-4000-8000-000000003170\n'"$RL"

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
OPEN = ("open", "acked", "queued", "paused")
RANK = {"ci": 0, "refactor": 2, "bug": 3, "feature": 4}
def rank(r): return 1 if r.get("flag") and r.get("class") != "ci" else RANK.get(r.get("class", ""), 5)
# rdb 0241 + spec 150 B9: the discussion's priority (HUB_PRIOS, {uuid: 1..5}), 3 without one, ranks first
# HUB_PRIO_DEFAULT: the priority of an ask with none (3); the band-pick cases run at 4 (spec 150 B15b, Q6 = A)
def prio(r): return json.loads(os.environ.get("HUB_PRIOS") or "{}").get(r.get("discussion") or "", int(os.environ.get("HUB_PRIO_DEFAULT") or 3))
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
cat >"$T/bin/owner" <<'STUB'
#!/usr/bin/env bash
cat >>"$OWNER_LOG"
STUB
chmod +x "$T/bin/owner"
# the lane map stub: {lanes: $LANES} (an array of {agent_id, agent_box, state})
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "{\\"lanes\\": ${LANES:-[]}}"\n' >"$T/bin/lanes"; chmod +x "$T/bin/lanes"
# the hub's token burn stub (GET /v1/operator/fleet-tokens): $BURN_JSON, or nothing
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncat "$BURN_JSON" 2>/dev/null\n' >"$T/bin/burn"; chmod +x "$T/bin/burn"; mkdir -p "$T/burn"
# the launcher stub: prints "<ID> <PANE>" (LAUNCH_ID), or exits LAUNCH_RC;
# the slug LAUNCH_HOLD_SLUG alone gets spawn-window's HOLD (exit 10), and so
# does a launch as a vendor of LAUNCH_HOLD_VENDORS, with that vendor's weekly reason,
# and the slugs of LAUNCH_DARK_SLUG their pinned box's silence (exit 8, remote exit 5),
# the slugs of LAUNCH_NOCLI_SLUG its REFUSED for a missing vendor CLI (exit 13)
cat >"$T/bin/launch" <<'STUB'
#!/usr/bin/env bash
echo "$*${SPAWN_BOX:+ SPAWN_BOX=$SPAWN_BOX}" >>"$LAUNCH_LOG"
echo "$5 SPAWN_LANE_TOPIC=${SPAWN_LANE_TOPIC-<unset>}" >>"$LAUNCH_LOG.env"
echo "$5 BOX_PICK_REVIEW_SEAT=${BOX_PICK_REVIEW_SEAT-<unset>}" >>"$LAUNCH_LOG.seat"
echo "$5 BOX_PICK_OVERFLOW=${BOX_PICK_OVERFLOW-<unset>}" >>"$LAUNCH_LOG.ovf"
echo "$5 SPAWN_ASK_ID=${SPAWN_ASK_ID-<unset>}" >>"$LAUNCH_LOG.ask"
echo "spawn-window: c-001 asked for $2" >&2
[ -z "${LAUNCH_ERR:-}" ] || echo "$LAUNCH_ERR" >&2
if [ -n "${LAUNCH_HOLD_SLUG:-}" ] && [ "$5" = "$LAUNCH_HOLD_SLUG" ]; then
  echo "spawn-window: HOLD auto: waiting: grok weekly >= 90% on box-a: queue the lane, spawn nothing." >&2; exit 10
fi
if [[ " ${LAUNCH_HOLD_VENDORS:-} " == *" $1 "* ]]; then  # SPL-8301: that vendor at its weekly mark on every box
  echo "spawn-window: HOLD auto: waiting: $1 weekly >= 90% on box-a [box-a $1 weekly 100% hub read 3m ago]: queue the lane, spawn nothing." >&2; exit 10
fi
if [[ " ${LAUNCH_DARK_SLUG:-} " == *" $5 "* ]]; then
  echo "spawn-remote: no reply from $SPAWN_BOX within 300s (task t1); it may still come" >&2
  echo "spawn-window: the spawn on SPAWN_BOX=$SPAWN_BOX did not start (spawn-remote exit 5)" >&2; exit 8
fi
if [[ " ${LAUNCH_NOCLI_SLUG:-} " == *" $5 "* ]]; then
  echo "spawn-window: REFUSED auto ($1) on ${SPAWN_BOX:-box-desk}: ${NOCLI_WHY:-the lane would start here and this box has no $1 CLI for the agent user} (measured there: grok,mistral); nothing was spawned" >&2; exit 13
fi
[ "${LAUNCH_RC:-0}" = 0 ] || exit "$LAUNCH_RC"
echo "${LAUNCH_ID:-c-281} %42"
STUB
chmod +x "$T/bin/launch"
# the archive read (SPL-4955, SPL-5671) and the pause read (spec 179): every topic live unless a case says otherwise
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[]}"\n' >"$T/bin/archived-live"; chmod +x "$T/bin/archived-live"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "${WINDOWS:-12}"\n' >"$T/bin/windows"; chmod +x "$T/bin/windows"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${PICK_BOXES:-}" ] || echo "$PICK_BOXES"\necho "pick=${PICK:-box-desk reason=below its low mark}"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
printf 'brief text\n%s\n' "$ES" >"$T/briefs/hub-pg-split.md"

for m in pc sat; do
  mkdir -p "$T/$m/spool/c-001/inbox" "$T/$m/spool/dispatch"
  printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/$m/spool/dispatch/lease.conf"
done

# SPOOL_AGENT_HOME: an agent home with no agy login. The fallback lib drops a
# cached reading taken under another account than the agent user's newest agy
# log names (SPL-7759), so without the pin a box with agy signed in threw
# 13b2b's fixtures away and read agy out (SPL-7923).
menv() {
  local m="$1" box=box-desk; [[ "$m" == sat ]] && box=sat
  printf '%s\n' "SPOOL_ROOT=$T/$m/spool" "SPOOL_BOX_ENV=$T/$m/spool/box.env" "SPOOL_DESK_BOX=$box" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "ASKS_OWNER_CMD=$T/bin/owner" "OWNER_LOG=$T/owner.log" "ASKS_MAX_RAISES=4" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
    "SPAWN_SHARE_BANDS={\"refactor\": [20, 30], \"bug\": [20, 30], \"feature\": [40, 100]}" "RHYTHM_NOW=2026-01-15T12:00Z" \
    "TOKEN_BURN_STATE_DIR=$T/burn" "SPAWN_PLACE_BURN_CMD=$T/bin/burn" "BURN_JSON=$T/burn.json" \
    "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/archived-live" "SPAWN_PLACE_PAUSED_CMD=$T/bin/archived-live" \
    "SPOOL_AGENT_HOME=$T/agent-home" \
    "SPAWN_PLACE_BOXES=sat,box-b,lab-deb-box,bx1,bx2,bx3,bx4,bx5"  # the boxes a hand pin may name (SPL-7944): lease.conf here lists none
}
on() {  # <machine> <action> [env...]
  local m="$1" a="$2"; shift 2
  local -a e; mapfile -t e < <(menv "$m")
  # shellcheck disable=SC2016 # the action runs in the child shell
  env "${e[@]}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    # DO_LOG_REAL=1: the run'"'"'s own do_log, which sets the GLOBAL msg (SPL-3762)
    [[ "${DO_LOG_REAL:-0}" != 1 ]] || source <(awk '"'"'/^(_do_log[a-z_]*|do_log)\(\) \{/,/^}/'"'"' "'"$PROJ_ROOT"'/run")
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-asks-tick spl-spawn-queue spl-spawn-share spl-spawn-enqueue spl-spawn-placed spl-spawn-place; do
      source "'"$PROJ_ROOT"'/src/bash/run/$f.func.sh"
    done
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
listrow() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -c --arg i "$1" '.asks[] | select(.ask_id == $i)'; }
put() {  # ID FROM TOPIC SUMMARY
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from "$2" --topic "$3" --summary "$4" >/dev/null
}
sends() { cat "$T/send.log" 2>/dev/null; }
A1=a1a1a1a1-0000-4000-8000-000000000001
A2=a2a2a2a2-0000-4000-8000-000000000002
A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004
OWNER_TOPIC=c9beaa77-1111-4222-8333-444455556666

# 1. enqueue --------------------------------------------------------------------
put "$A1" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST hub-pg-split"
put "$A2" c-002@sat dispatch-c9beaa77-x "SPAWN REQUEST gmail checkboxes"
out="$(on pc do_spl_spawn_enqueue ASK_ID="${A1:0:8}" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split 2>&1)"
r="$(hubrow "$A1")"
if [[ "$(jq -r .state <<<"$r")" == queued && "$(jq -r .placement <<<"$r")" == claude:hub-pg-split ]] &&
   grep -q "^c-001 c-002 note dispatch-c9beaa77 queued, position 1 of 1, placed when the box has room" "$T/send.log"; then
  pass "enqueue: queued with its placement; the sender is told 'position 1 of 1' on dispatch-<topic8>, never the owner topic"
else fail "enqueue: $out | $r | $(sends)"; fi
echo "brief text, no spec, no epic" >"$T/briefs/no-spec.md"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$A2" SPAWN_CLASS=bug SPAWN_PLACE=claude:no-spec 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A2")")" == open ]] &&
   grep -q "FATAL ask not queued: no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6): no spec folder named" <<<"$out"; then
  pass "enqueue: a placed brief with no spec and no epic is not queued, one FATAL line says what to add (control: hub-pg-split's brief names both and queued above)"
else fail "no-spec enqueue: $out | $(hubrow "$A2")"; fi
on pc do_spl_spawn_enqueue ASK_ID="$A2" SPAWN_CLASS=bug >/dev/null 2>&1
if grep -q "^c-001 c-002@sat note dispatch-c9beaa77-x queued, position 2 of 2," "$T/send.log"; then
  pass "enqueue: the second request is position 2 of 2, told on its own task, another box's sender as <ID>@<box>"
else fail "second enqueue: $(sends)"; fi
[[ "$(jq -r .state "$T/pc/spool/asks/$A1.json" 2>/dev/null)" == queued ]] &&
  pass "enqueue: the journal mirrors the queued row" || fail "journal: $(cat "$T/pc/spool/asks/$A1.json" 2>&1)"
if ! on pc do_spl_spawn_enqueue ASK_ID="$A2" SPAWN_CLASS=bug SPAWN_PLACE='claude:x;rm' >/dev/null 2>&1; then
  pass "enqueue: a placement that is not <vendor>:<slug> is refused"
else fail "a bad placement was taken"; fi

# SPL-5325: the placer's links check runs at the enqueue. A placed brief with
# no Topic: line, on an ask whose topic is a dispatch-<word> task, is refused
# at once with the placer's line; before, it queued and was refused only at the
# head (88af5bd4, 0135f355, 7cf29924 on 2026-11-11). CONTROLS: the same brief on
# a hub uuid or a dispatch-<topic8> ask, and a brief with a Topic: line on the
# dispatch-<word> ask, all queue. Each is closed again: the later cases count
# the queue.
printf '%s\n' 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1' >"$T/briefs/no-topic.md"
printf '%s\n' "$ES" >"$T/briefs/with-topic.md"
N1=b1b1b1b1-0000-4000-8000-000000005325; N2=b2b2b2b2-0000-4000-8000-000000005325
N3=b3b3b3b3-0000-4000-8000-000000005325; N4=b4b4b4b4-0000-4000-8000-000000005325
put "$N1" c-002@box-desk dispatch-prepush "SPAWN REQUEST prepush sig"
put "$N2" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST no-topic on a hub topic"
put "$N3" c-002@box-desk dispatch-c9beaa77 "SPAWN REQUEST no-topic on dispatch-<topic8>"
put "$N4" c-002@box-desk dispatch-prepush "SPAWN REQUEST with-topic on dispatch-<word>"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_PLACE=claude:no-topic 2>&1)"; rc=$?
if (( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$N1")")" == open ]] &&
   grep -q "FATAL ask not queued: lane refused, no discussion: the ask's topic 'dispatch-prepush' names no hub topic and brief $T/briefs/no-topic.md names none (add a 'Topic: <uuid>' line" <<<"$out"; then
  pass "SPL-5325: a brief with no Topic: on a dispatch-<word> ask is refused at the enqueue (rc $rc, no queue row), the placer's line"
else fail "SPL-5325 refuse: rc $rc | $out | $(hubrow "$N1")"; fi
for c in "$N2 no-topic hub-uuid" "$N3 no-topic dispatch-<topic8>" "$N4 with-topic Topic:-line"; do
  read -r n b what <<<"$c"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$n" SPAWN_CLASS=bug SPAWN_PLACE="claude:$b" 2>&1)"; rc=$?
  if (( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$n")")" == queued ]]; then
    pass "SPL-5325 control: $what ask is queued"
  else fail "SPL-5325 control $what: rc $rc | $out | $(hubrow "$n")"; fi
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$n" --by c-001@box-desk --reason test >/dev/null
done
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$N1" --by c-001@box-desk --reason test >/dev/null
: >"$T/send.log"

# SPL-8125: the acting agent is the caller's PROVEN id before LEASE_ORCH. A
# seat 3 action run as `sudo -u <user> ./run` has no ASK_BY and no
# SPOOL_AGENT_ID; it took LEASE_ORCH (c-001) and sent "queued, position" as
# seat 1, which spool-send.sh refuses since SPL-7850. The caller is read from
# a FAKE /proc (SPOOL_FROM_GUARD_PROC, the seam of send_caller_proof) and a
# tmux stub that names the pane's window. CONTROL: a cron job proves no id
# and keeps the fallback (c-001).
P8=$T/proc8125
mkp() {  # PID PPID COMM [CGROUP]
  mkdir -p "$P8/$1"; printf '%s\n' "$3" >"$P8/$1/comm"; printf 'Name:\t%s\nPPid:\t%s\n' "$3" "$2" >"$P8/$1/status"
  [[ -z "${4:-}" ]] || printf '%s\n' "$4" >"$P8/$1/cgroup"
}
mkp 99 1 'tmux: server'; mkp 4100 99 claude; mkp 4101 4100 sudo; mkp 4102 4101 bash
mkp 300 1 cron '0::/system.slice/cron.service'; mkp 301 300 sh '0::/system.slice/cron.service'; mkp 302 301 bash '0::/system.slice/cron.service'
mkdir -p "$T/tmux8125"
printf '#!/usr/bin/env bash\nprintf "4100\\tc-003@box-desk\\n"\n' >"$T/tmux8125/tmux"; chmod +x "$T/tmux8125/tmux"
S1=c1c1c1c1-0000-4000-8000-000000008125; S2=c2c2c2c2-0000-4000-8000-000000008125
put "$S1" c-002@box-desk dispatch-c9beaa77-s3 "SPAWN REQUEST seat 3 enqueue"
put "$S2" c-002@box-desk dispatch-c9beaa77-cr "SPAWN REQUEST cron enqueue"
: >"$T/send.log"
for c in "$S1 4102 c-003 seat-3 s3" "$S2 302 c-001 cron cr"; do
  read -r n pid want what tk <<<"$c"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$n" SPAWN_CLASS=bug SPOOL_FROM_GUARD_PROC="$P8" SPOOL_FROM_GUARD_PID="$pid" \
    PATH="$T/tmux8125:$PATH" 2>&1)"; rc=$?
  if (( rc == 0 )) && grep -q "^$want c-002 note dispatch-c9beaa77-$tk queued, position" "$T/send.log"; then
    pass "SPL-8125: a $what caller with no ASK_BY and no SPOOL_AGENT_ID sends its 'queued, position' note as $want"
  else fail "SPL-8125 $what: rc $rc | $out | $(sends)"; fi
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$n" --by c-001@box-desk --reason test >/dev/null
done
: >"$T/send.log"

# 2. the asks tick never raises a queued ask (CONTROL: an open one) ---------------
put "$A3" c-002@box-desk dispatch-c9beaa77-y "an ordinary blocker"
: >"$T/send.log"
on pc do_spl_asks_tick HUB_SKEW=$((5 * 3600)) ASKS_RERAISE_MIN=15 ASKS_OWNER_MIN=60 >/dev/null 2>&1
on pc do_spl_asks_tick HUB_SKEW=$((6 * 3600)) ASKS_RERAISE_MIN=15 ASKS_OWNER_MIN=60 >/dev/null 2>&1
r1="$(hubrow "$A1")"; r3="$(hubrow "$A3")"
if [[ "$(jq -r .state <<<"$r1")" == queued && "$(jq -r .raised_n <<<"$r1")" == 0 && "$(jq -r '.e // ""' <<<"$r1")" == "" ]] &&
   ! grep -q "$A1\|${A1:0:8}" "$T/send.log" "$T/owner.log" 2>/dev/null; then
  pass "a queued ask 6 h old (past ASKS_OWNER_MIN and the re-raise time): 0 raises, 0 owner reminders, still queued"
else fail "the tick touched a queued ask: $r1 | $(sends) | $(cat "$T/owner.log" 2>/dev/null)"; fi
if (( $(jq -r .raised_n <<<"$r3") > 0 )) || [[ "$(jq -r '.e // ""' <<<"$r3")" != "" ]]; then
  pass "control: the same tick raised or escalated the open ask (raised_n $(jq -r .raised_n <<<"$r3"))"
else fail "control: the open ask was not raised either - the tick did not run: $r3"; fi
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$A3" --by c-001@box-desk --reason test >/dev/null

# 3. no room ---------------------------------------------------------------------
: >"$T/send.log"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place WINDOWS=40 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] && grep -q "hold: agent windows 40 >= the ceiling 40" <<<"$out"; then
  pass "ceiling full (40 windows): the head stays queued, nothing launched, the hold says why"
else fail "ceiling: $out | $(hubrow "$A1")"; fi
# 49d. SPL-8402 gap 4: the room hold writes "no room: <why>" to the head's .place.wait line,
# and the holds map carries it to the hub (RED on eb228b838: no line, hold_reason "")
grep -q "^$A1	[0-9]*	no room: agent windows 40 >= the ceiling 40$" "$T/pc/spool/asks/.place.wait" 2>/dev/null &&
  [[ "$(jq -r '.hold_reason // ""' <<<"$(hubrow "$A1")")" == "no room: agent windows 40 >= the ceiling 40" ]] &&
  pass "49d. gap 4: the room hold's why is the head's WAIT line and its hub hold_reason" ||
  fail "49d. gap 4 room line: $(cat "$T/pc/spool/asks/.place.wait" 2>&1) | $(hubrow "$A1")"
out="$(on pc do_spl_spawn_place PICK='hold reason=every box past its overflow mark' 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] && grep -q "load target says hold" <<<"$out" &&
  pass "the fleet load target says hold: the head stays queued" || fail "load hold: $out"
[[ "$(grep -c "^$A1	" "$T/pc/spool/asks/.place.wait" 2>/dev/null)" == 1 ]] &&
  grep -q "^$A1	[0-9]*	no room: the fleet load target says hold reason=every box past its overflow mark$" "$T/pc/spool/asks/.place.wait" &&
  pass "49d. gap 4: the next room hold replaces the line, one line per ask" || fail "49d. gap 4 load line: $(cat "$T/pc/spool/asks/.place.wait" 2>&1)"
out="$(on sat do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A1")")" == queued && ! -s "$T/launch.log" ]] &&
  pass "a machine that does not hold the orch role places nothing" || fail "non-holder: $out"

# 4. the ceiling frees: the head is placed ----------------------------------------
out="$(on pc do_spl_spawn_place WINDOWS=39 2>&1)"
r1="$(hubrow "$A1")"
if [[ "$(jq -r .state <<<"$r1")" == "done" && "$(jq -r .reason <<<"$r1")" == "placed: c-281@box-desk" ]] &&
   grep -q "^claude auto $T $T/briefs/hub-pg-split.md hub-pg-split$" "$T/launch.log" &&
   grep -q "^c-001 c-002 note dispatch-c9beaa77 placed: c-281@box-desk" "$T/send.log"; then
  pass "room (39/40): the head is launched with its brief, closed 'placed: c-281@box-desk', its sender told"
else fail "place: $out | $r1 | $(cat "$T/launch.log") | $(sends)"; fi
# spec 153 C6c: an ask whose topic is a full uuid launches with
# SPAWN_LANE_TOPIC=<uuid> (the twin, a dispatch-<topic8> alias, is the
# hand-sat-qto-gap launch below); master set none. Spec 153 3.12: a
# dispatch-<topic8> ask sets its 8 hex, which the hub resolves (the sathand-
# launch below); RED on 06c1fa804: it set none
grep -qx "hub-pg-split SPAWN_LANE_TOPIC=$OWNER_TOPIC" "$T/launch.log.env" &&
  pass "C6c: the ask's full-uuid topic is SPAWN_LANE_TOPIC in the launch env" || fail "C6c: $(cat "$T/launch.log.env" 2>&1)"
r2="$(listrow "$A2")"
[[ "$(jq -r .position <<<"$r2")" == 1 && "$(jq -r .queue_len <<<"$r2")" == 1 ]] &&
  pass "the next request moves up: position 1 of 1" || fail "shift: $r2"
! grep -q "	no room: " "$T/pc/spool/asks/.place.wait" 2>/dev/null &&
  pass "49d. gap 4: with room the tick drops every \"no room: \" line" || fail "49d. gap 4 room left: $(cat "$T/pc/spool/asks/.place.wait")"

# 5. the gap ---------------------------------------------------------------------
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A2")")" == queued ]] && grep -q "last placement started under 3 min ago (the floor)" <<<"$out" &&
  [[ "$(cat "$T/pc/spool/asks/.place.agent")" == c-281@box-desk ]] &&
  pass "the gap: under the 3 min floor the next placement waits; the launch named its lane in .place.agent" || fail "gap: $out"
# SDLC row 06: the gap ends at the floor once the placed lane's heartbeat
# progress_ts moved past the launch; else it holds to SPAWN_PLACE_GAP_MIN
GQ="$T/pc/spool/asks"; HB="$T/pc/spool/c-281"; mkdir -p "$HB"
gap() {  # MIN_AGO_LAUNCH [env...]: the room verdict, launch MIN_AGO_LAUNCH ago
  local ago="$1"; shift
  touch -d "@$(( $(date +%s) - ago * 60 ))" "$GQ/.place.last"
  # shellcheck disable=SC2016 # expanded in the child shell
  on pc 'spl_asks_init >/dev/null 2>&1; if why="$(spl_spawn_place_no_room)"; then echo "hold: $why"; else echo room; fi' SPAWN_PLACE_GAP_MIN=10 "$@" 2>&1
}
iso() { date -u -d "@$(( $(date +%s) - $1 * 60 ))" +%Y-%m-%dT%H:%M:%SZ; }
rm -f "$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and c-281@box-desk has no heartbeat or token-burn progress since" ]] &&
  pass "4 min after the launch, no heartbeat.json: holds to the ceiling" || fail "no heartbeat: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == room ]] && pass "4 min after the launch, progress_ts 1 min ago: the gap ends past the 3 min floor" || fail "heartbeat moved: $out"
out="$(gap 2)"
[[ "$out" == "hold: the last placement started under 3 min ago (the floor), its lane c-281@box-desk" ]] &&
  pass "2 min after the launch, progress_ts moved: the floor still holds (SPL-8608: the line names the placed lane)" || fail "floor: $out"
out="$(gap 4 PICK='hold reason=every box past its overflow mark')"
[[ "$out" == "hold: the fleet load target says hold reason=every box past its overflow mark" ]] &&
  pass "progress_ts moved but the load target says hold: it holds" || fail "load guard: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 6)" >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "progress_ts older than the launch: holds to the ceiling" || fail "old heartbeat: $out"
echo 'not json' >"$HB/heartbeat.json"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "an unreadable heartbeat.json: holds to the ceiling" || fail "unreadable: $out"
printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$HB/heartbeat.json"
touch -d "@$(( $(date +%s) - 300 ))" "$GQ/.place.agent"
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] &&
  pass "a .place.agent older than the launch (the launch failed): holds to the ceiling" || fail "stale agent: $out"
rm -f "$HB/heartbeat.json"
# SPL-3574: an agy lane writes no heartbeat.json, and a lane on another box
# has none here; both show progress by token burn. Here: a metered bucket of
# the collector's buckets.tsv (id vendor model minute in out cr cw met dirty);
# another box: the hub's fleet-tokens by_agent row of <box, id>.
burn() { printf '%s\tagy\tgemini\t%s\t%s\t0\t0\t0\t%s\t0\n' "$1" "$(( ($(date +%s) - $2 * 60) / 60 * 60 ))" "$3" "$4" >"$T/burn/buckets.tsv"; }
echo a-295@box-desk >"$GQ/.place.agent"
burn a-295 1 0 0
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and a-295@box-desk has no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: an agy lane here whose pane is only alive (an unmetered sample): holds to the ceiling" || fail "agy unmetered: $out"
burn a-295 1 1200 1
out="$(gap 4)"
[[ "$out" == room ]] && pass "SPL-3574: an agy lane here, no heartbeat.json, metered token burn 1 min ago: the gap ends past the floor" || fail "agy burn: $out"
burn a-295 6 1200 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: token burn only before the launch: holds" || fail "agy old burn: $out"
burn a-296 1 1200 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: another lane's token burn: holds" || fail "agy other id: $out"
rm -f "$T/burn/buckets.tsv"
echo a-394@sat >"$GQ/.place.agent"
hubburn() { jq -n --arg a "$1" --arg b "$2" --argjson m "$3" --arg t "$(iso "$4")" '{by_agent: [{agent_id: $a, box: $b, vendor: "agy", is_metered: $m, last_active: $t}]}' >"$T/burn.json"; }
rm -f "$T/burn.json"
out="$(gap 4)"
[[ "$out" == "hold: the last placement started under 10 min ago and a-394@sat has no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: a lane on another box, the hub has no token burn of it: holds to the ceiling" || fail "remote none: $out"
hubburn a-394 sat true 1
out="$(gap 4)"
[[ "$out" == room ]] && pass "SPL-3574: a lane on another box with metered token burn on the hub 1 min ago: the gap ends past the floor" || fail "remote burn: $out"
mkdir -p "$T/pc/spool/a-394"; printf '{"progress_ts": "%s"}\n' "$(iso 1)" >"$T/pc/spool/a-394/heartbeat.json"
hubburn a-394 sat false 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] &&
  pass "SPL-3574 CONTROL: a remote lane's pane only alive on the hub (unmetered), a same-id heartbeat here ignored: holds" || fail "remote unmetered: $out"
rm -rf "$T/pc/spool/a-394"
hubburn a-394 box-desk true 1
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: the same id burning on another box: holds" || fail "remote other box: $out"
hubburn a-394 sat true 6
out="$(gap 4)"
[[ "$out" == hold:*"no heartbeat or token-burn progress since" ]] && pass "SPL-3574 CONTROL: the remote lane's last metered minute is before the launch: holds" || fail "remote old: $out"
# SPL-8608: a remote grok lane counts its tokens only when a turn ends
# (usage.json), and a first turn ran past the 10 min cap (g-544, deb box,
# 2026-12-19: 20:40:19Z -> 20:50:29Z), so its box sends an unmetered grok
# sample for each minute with a model answer. Counting style, one tick a
# minute after the launch (minutes 0..11): the held minutes, then the first
# free one. RED on origin/master: the grok lane with answers held 10 minutes.
gapcount() {  # prints "<held minutes> <first free minute>" over minutes 0..11
  local m held=0 free=-1 o
  for m in 0 1 2 3 4 5 6 7 8 9 10 11; do
    o="$(gap "$m")"
    if [[ "$o" == hold:* ]]; then held=$((held + 1)); elif (( free < 0 )); then free=$m; fi
  done
  echo "$held $free"
}
echo g-394@sat >"$GQ/.place.agent"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "g-394", box: "sat", vendor: "grok", is_metered: false, last_active: $t}]}' >"$T/burn.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8608: a remote grok lane whose box sent its model answers (unmetered grok rows): held 3 minutes, free at the 3 min floor" ||
  fail "SPL-8608 remote grok answers: held/free $out"
out="$(gap 2)"
[[ "$out" == "hold: the last placement started under 3 min ago (the floor), its lane g-394@sat" ]] &&
  pass "SPL-8608: the floor still holds a remote grok lane with answers, and names it" || fail "SPL-8608 floor: $out"
rm -f "$T/burn.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: a remote grok lane with no row on the hub: held the full 10 minutes" ||
  fail "SPL-8608 remote grok none: held/free $out"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "a-394", box: "sat", vendor: "agy", is_metered: false, last_active: $t}]}' >"$T/burn.json"
echo a-394@sat >"$GQ/.place.agent"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: a remote agy lane whose pane is only alive (unmetered agy row): still held the full 10 minutes" ||
  fail "SPL-8608 remote agy alive: held/free $out"
jq -n --arg t "$(iso 1)" '{by_agent: [{agent_id: "g-394", box: "box-desk", vendor: "grok", is_metered: false, last_active: $t}]}' >"$T/burn.json"
echo g-394@sat >"$GQ/.place.agent"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608 CONTROL: the same grok id answering on another box: held the full 10 minutes" ||
  fail "SPL-8608 remote grok other box: held/free $out"
rm -f "$T/burn.json"; echo c-281@box-desk >"$GQ/.place.agent"
mkdir -p "$HB"; printf '{"progress_ts": "%s"}\n' "$(iso 0)" >"$HB/heartbeat.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8608: a local lane is unchanged: its heartbeat frees the gap at the 3 min floor" || fail "SPL-8608 local: held/free $out"
rm -f "$HB/heartbeat.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8608: a local lane with no heartbeat is unchanged: held the full 10 minutes" || fail "SPL-8608 local none: held/free $out"
# SPL-8828: the owner's wait between spawns on a box (SPL-8696, poll
# 7e32770e: 2 min) is the cordon the orch sets on that box after each spawn
# there (<spool root>/dispatch/cordon/<box>, min=2). The 3 min floor held
# every remote placement past it: the far box measured 4 to 8 min between spawns.
# A cordon on the placed lane's box written since the launch, shorter than
# the floor, is the floor. RED on origin/master: "3 3".
CD="$T/pc/spool/dispatch/cordon"; mkdir -p "$CD"
cordon() {  # BOX MIN AT: written AT seconds after "now" (the launch at minute 0)
  printf 'until=%s at=%s by=c-001 min=%s\n' "$(( $(date +%s) + $2 * 60 ))" "$(date -u -d "@$(( $(date +%s) + $3 ))" +%FT%TZ)" "$2" >"$CD/$1"
}
echo c-394@sat >"$GQ/.place.agent"
jq -n --arg t "$(iso 0)" '{by_agent: [{agent_id: "c-394", box: "sat", vendor: "claude", is_metered: true, last_active: $t}]}' >"$T/burn.json"
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a remote lane with progress, no cordon on its box: free at the 3 min floor" || fail "SPL-8828 no cordon: held/free $out"
cordon sat 2 0
out="$(gapcount)"
[[ "$out" == "2 2" ]] && pass "SPL-8828: its box cordoned 2 min at the launch (the owner's wait between spawns): free at 2 min, not the 3 min floor" ||
  fail "SPL-8828 2 min cordon: held/free $out"
out="$(gap 1)"
[[ "$out" == "hold: the last placement started under 2 min ago (the floor) of the cordon on sat, its lane c-394@sat" ]] &&
  pass "SPL-8828: the floor line names the cordon it follows" || fail "SPL-8828 floor line: $out"
cordon sat 2 -$(( 20 * 60 ))
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a cordon written long before the launch (an old one): the 3 min floor" || fail "SPL-8828 old cordon: held/free $out"
cordon sat 5 0
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a cordon longer than the floor does not lengthen the gap (the cordon holds its box itself)" || fail "SPL-8828 long cordon: held/free $out"
rm -f "$CD/sat"; cordon box-desk 2 0
out="$(gapcount)"
[[ "$out" == "3 3" ]] && pass "SPL-8828 CONTROL: a 2 min cordon on another box than the placed lane's: the 3 min floor" || fail "SPL-8828 other box: held/free $out"
rm -f "$CD/box-desk"; cordon sat 2 0; rm -f "$T/burn.json"
out="$(gapcount)"
[[ "$out" == "10 10" ]] && pass "SPL-8828 CONTROL: 2 min cordon, the lane shows no progress: still held to the 10 min cap" || fail "SPL-8828 cap: held/free $out"
rm -rf "$CD"; echo c-281@box-desk >"$GQ/.place.agent"
out="$(gap 11)"
[[ "$out" == room ]] && pass "11 min after the launch, no heartbeat: the ceiling ends the gap" || fail "ceiling: $out"
rm -rf "$HB"

# 6. no placement: handed to the holder, one at a time, the lock, placed by hand ------
: >"$T/send.log"
put "$A4" c-002@box-desk dispatch-c9beaa77-z "SPAWN REQUEST perf5"
on pc do_spl_spawn_enqueue ASK_ID="$A4" SPAWN_CLASS=bug >/dev/null 2>&1
: >"$T/send.log"
out="$(on pc do_spl_spawn_place 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$A2")")" == acked ]] &&
   grep -q "^c-001 c-001 blocker spawn-queue \*\*SPAWN QUEUE: place ask ${A2:0:8} now\*\*.*no placement was recorded.*PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed" "$T/send.log"; then
  pass "no placement: ONE blocker to the holder with the close command; the ask is placing"
else fail "hand: $out | $(sends)"; fi
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$A4")")" == queued && "$(grep -c . "$T/send.log")" == 1 ]] && grep -q "ask ${A2:0:8} is with the holder" <<<"$out" &&
  pass "one at a time: while one is placing the next stays queued" || fail "one at a time: $out | $(sends)"
out="$(on pc do_spl_spawn_place HUB_SKEW=$((31 * 60)) 2>&1)"
r2="$(hubrow "$A2")"
if grep -q "not placed within 30 min: back in line" <<<"$out" && [[ "$(jq -r .state <<<"$r2")" == acked ]] &&
   [[ "$(grep -c "place ask ${A2:0:8} now" "$T/send.log")" == 2 ]]; then
  pass "SPAWN_PLACE_LOCK_MIN: a stalled placement goes back at position 1 and is handed again before the one behind it"
else fail "lock: $out | $r2 | $(sends)"; fi
: >"$T/send.log"
out="$(on pc do_spl_spawn_placed ASK_ID="${A2:0:8}" PLACED_AS=c-282@sat 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$A2")")" == "placed: c-282@sat" ]] && grep -q "^c-001 c-002@sat note dispatch-c9beaa77-x placed: c-282@sat" "$T/send.log" &&
  pass "do_spl_spawn_placed: done 'placed: c-282@sat', the sender told" || fail "placed: $out | $(sends)"
on pc do_spl_spawn_placed ASK_ID="${A2:0:8}" PLACED_AS=x >/dev/null 2>&1 && fail "a bad PLACED_AS was taken" ||
  pass "do_spl_spawn_placed refuses a PLACED_AS that is not <ID>@<box>"

# 7. the launcher's HOLD --------------------------------------------------------------
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$A4" --by c-001@box-desk --placement claude:hub-pg-split >/dev/null
out="$(on pc do_spl_spawn_place LAUNCH_RC=10 "LAUNCH_ERR=spawn-window: HOLD auto: waiting: claude weekly >= 90% on box-a, box-b: queue the lane, spawn nothing. Queue it; nothing was spawned." 2>&1)"
r4="$(listrow "$A4")"
[[ "$(jq -r .state <<<"$r4")" == queued && "$(jq -r .position <<<"$r4")" == 1 ]] &&
  grep -q "launcher says HOLD (waiting: claude weekly >= 90% on box-a, box-b): back in line" <<<"$out" &&
  pass "spawn-window HOLD (exit 10): back in line at position 1, its reason logged" || fail "launcher hold: $out | $r4"

# 8. the queue view --------------------------------------------------------------------
out="$(on pc do_spl_spawn_queue 2>&1)"
grep -qE "^1/1 +3 +bug +${A4:0:8} +c-002@box-desk .*claude:hub-pg-split .*SPAWN REQUEST perf5" <<<"$out" &&
  pass "do_spl_spawn_queue: POS, PRIO, CLASS, ask, sender, placement and summary" || fail "queue view: $out"
grep -qE "^WAIT ${A4:0:8} waiting: claude weekly >= 90% on box-a, box-b \(as of [0-9]{2}:[0-9]{2}Z, held 0m ago\)$" <<<"$out" &&
  pass "do_spl_spawn_queue: the held ask shows why it waits and when that was read (SPL-2035, SPL-7096)" || fail "queue wait: $out"
# SPL-7096: a line written 200 min ago ("usage read 4m ago" then) is STALE
# with its read time and the file's age, never a live reading; the fresh one
# above reads as before. CONTROL: SPAWN_QUEUE_WAIT_STALE_MIN=300 -> not stale.
W7096="$T/pc/spool/asks/.place.wait"; cp "$W7096" "$W7096.keep"
AT7096=$(( $(date +%s) - 12000 ))
printf '%s\t%s\t%s\n' "$A4" "$AT7096" "no box to start claude on: [box-a 100% usage read 4m ago]" >"$W7096"
touch -d "@$AT7096" "$W7096"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 2>&1)"
grep -qxF "WAIT ${A4:0:8} STALE no box to start claude on: [box-a 100% usage read 4m ago] (as of $(date -u -d "@$AT7096" +%H:%MZ), 200m ago, past the 15m mark: not a live reading; .place.wait written 200m ago)" <<<"$out" &&
  pass "SPL-7096: a WAIT line held 200 min ago prints STALE with its read time and the file's age" || fail "stale wait: $out"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_WAIT_STALE_MIN=300 2>&1)"
grep -qE "^WAIT ${A4:0:8} no box to start claude on: .* \(as of [0-9]{2}:[0-9]{2}Z, held 200m ago\)$" <<<"$out" && ! grep -q STALE <<<"$out" &&
  pass "SPL-7096 control: under SPAWN_QUEUE_WAIT_STALE_MIN the same line is not stale" || fail "stale control: $out"
mv -f "$W7096.keep" "$W7096"
[[ "$(on pc do_spl_spawn_queue SPAWN_QUEUE_FORMAT=json 2>/dev/null | jq -r '.queue[0].position')" == 1 ]] &&
  pass "do_spl_spawn_queue json" || fail "queue json"
# SPL-7709: a row whose brief says `Blocker: <why>` shows <class>+blocker;
# CONTROL: the same row without the line shows its class alone (above)
cp "$T/briefs/hub-pg-split.md" "$T/briefs/hub-pg-split.md.keep"
sed '1a Blocker: SPL-7641 lane cap holds every lane' "$T/briefs/hub-pg-split.md.keep" >"$T/briefs/hub-pg-split.md"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 2>&1)"
grep -qE "^1/1 +3 +bug\+blocker +${A4:0:8} " <<<"$out" &&
  pass "SPL-7709: do_spl_spawn_queue shows a Blocker: row as bug+blocker" || fail "queue blocker: $out"
mv -f "$T/briefs/hub-pg-split.md.keep" "$T/briefs/hub-pg-split.md"

# 10. SPL-1817: classes, bands, supply, the share report ---------------------------
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$A4" --by c-001@box-desk --reason "placed: c-283@box-desk" >/dev/null
BYPASS_MSG=8cb6cc7d-7628-4ac3-be00-86e427bb3487
n=0
# placed ID CLASS AGENT: a lane placed from the queue with that class
placed() {
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from c-002@box-desk --topic t --summary "lane $3" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$1" --by c-001@box-desk --class "$2" >/dev/null
  HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$1" --by c-001@box-desk --reason "placed: $3@box-desk" >/dev/null
}
lane_ids=()
for c in refactor refactor refactor bug feature feature feature feature feature feature; do
  n=$((n + 1)); id="$(printf 'b%07d-0000-4000-8000-%012d' "$n" "$n")"; placed "$id" "$c" "c-3$(printf %02d "$n")"
  lane_ids+=("c-3$(printf %02d "$n")")
done
# 10 classed lanes (refactor 30%, bug 10%, feature 60%) + 2 placed before the class existed
LANES="$(printf '%s\n' "${lane_ids[@]}" c-398 c-399 | jq -R -s -c '[split("\n")[] | select(length > 0) | {agent_id: ., agent_box: "box-desk", state: "live"}]')"
export LANES
F1=f1f1f1f1-0000-4000-8000-000000000001; R1=f2f2f2f2-0000-4000-8000-000000000002; B1=f3f3f3f3-0000-4000-8000-000000000003
put "$F1" c-002@box-desk dispatch-3209f8b8-f "SPAWN REQUEST a feature"
put "$R1" c-002@box-desk dispatch-3209f8b8-r "SPAWN REQUEST a refactor"
put "$B1" c-002@box-desk dispatch-3209f8b8-b "SPAWN REQUEST a bug"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$F1" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$F1")")" == open ]] && grep -q "FATAL SPAWN_CLASS must be ci, refactor, bug or feature" <<<"$out" &&
  pass "enqueue with no SPAWN_CLASS: refused with the four values, the ask stays open" || fail "no class: $out | $(hubrow "$F1")"
on pc do_spl_spawn_enqueue ASK_ID="$F1" SPAWN_CLASS=chore >/dev/null 2>&1 && fail "class chore taken" || pass "enqueue: SPAWN_CLASS=chore refused"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_BYPASS=$BYPASS_MSG >/dev/null 2>&1 && fail "a bypass on a bug was taken" ||
  pass "enqueue: SPAWN_BYPASS on a bug refused"
on pc do_spl_spawn_enqueue ASK_ID="$F1" SPAWN_CLASS=feature SPAWN_BYPASS=8cb6cc7d >/dev/null 2>&1 && fail "a short bypass id was taken" ||
  pass "enqueue: SPAWN_BYPASS must be a full owner msg id"
on pc do_spl_spawn_enqueue ASK_ID="$F1" SPAWN_CLASS=feature SPAWN_URGENT=1 >/dev/null 2>&1 && fail "an urgent feature was taken" ||
  pass "enqueue: SPAWN_URGENT on a feature refused"
on pc do_spl_spawn_enqueue ASK_ID="$F1" SPAWN_CLASS=feature >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$R1" SPAWN_CLASS=refactor >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug >/dev/null 2>&1
[[ "$(jq -r .position <<<"$(listrow "$R1")") $(jq -r .position <<<"$(listrow "$B1")") $(jq -r .position <<<"$(listrow "$F1")")" == "1 2 3" ]] &&
  pass "the queue orders by class: refactor 1, bug 2, the older feature 3" || fail "class order: $(listrow "$R1") $(listrow "$B1") $(listrow "$F1")"
: >"$T/send.log"
# spec 150 B15b (Q6 = A): the bands pick only within priority 4 or 5, so these rows are 4
export HUB_PRIO_DEFAULT=4
out="$(on pc do_spl_spawn_place SPAWN_SHARE_SUPPLY_MIN=60 2>&1)"
if [[ "$(jq -r .state <<<"$(hubrow "$B1")")" == acked && "$(jq -r .state <<<"$(hubrow "$R1")")" == queued ]] &&
   grep -q "band pick: ask ${B1:0:8} (bug at 10%, queue position 2)" <<<"$out" && grep -q "SPAWN QUEUE: place ask ${B1:0:8} now" "$T/send.log"; then
  pass "bands: bug at 10% (< 20%) is taken before the queue's head, refactor at 30% (control: position 1 is the refactor)"
else fail "band pick: $out | $(sends)"; fi
grep -q "of 10 known live lanes (2 unknown, left out)" <<<"$out" && pass "lanes placed before the class existed are unknown, left out of the denominator" ||
  fail "unknown lanes: $out"
grep -q "SPAWN SHARE" "$T/send.log" && fail "a supply blocker while bug is queued and refactor is in band: $(sends)" ||
  pass "supply control: no blocker while the class under its band has a queued row"
on pc do_spl_spawn_placed ASK_ID="$B1" PLACED_AS=c-311@box-desk >/dev/null 2>&1
# bug now 2 of 11: refactor 27%, bug 18%, feature 54%: still bug-short, nothing of it queued
LANES="$(jq -c '. + [{agent_id: "c-311", agent_box: "box-desk", state: "live"}]' <<<"$LANES")"
: >"$T/send.log"
out="$(on pc do_spl_spawn_place WINDOWS=40 SPAWN_SHARE_SUPPLY_MIN=60 2>&1)"
if grep -q "^c-001 c-002 note spawn-share \*\*SPAWN SHARE: bug share 18% < 20% (2 of 11 live lanes with a class) and no bug row is queued" "$T/send.log" &&
   [[ "$(grep -c "SPAWN SHARE" "$T/send.log")" == 1 ]]; then
  pass "supply: bug under its band with none queued -> ONE blocker to the dispatch holder (refactor in band: none)"
else fail "supply: $out | $(sends)"; fi
on pc do_spl_spawn_place WINDOWS=40 SPAWN_SHARE_SUPPLY_MIN=60 >/dev/null 2>&1
[[ "$(grep -c "SPAWN SHARE" "$T/send.log")" == 1 ]] && pass "supply: no second blocker within SPAWN_SHARE_SUPPLY_MIN" || fail "supply repeat: $(sends)"
# spec 166 B2: the supply blocker keeps the owner's 24 h floor (20%) at any
# phase, never the phase band (by day bug 15%, at night 30%); no band pin here
for ph in "day 2026-01-15T12:00Z" "night 2026-01-15T22:00Z"; do
  rm -f "$T/pc/spool/asks/.share.bug.last" "$T/pc/spool/asks/.share.refactor.last"; : >"$T/send.log"
  out="$(on pc do_spl_spawn_place WINDOWS=40 SPAWN_SHARE_SUPPLY_MIN=60 SPAWN_SHARE_BANDS= RHYTHM_NOW="${ph#* }" 2>&1)"
  if grep -q "^c-001 c-002 note spawn-share \*\*SPAWN SHARE: bug share 18% < 20% (2 of 11 live lanes with a class)" "$T/send.log" &&
     [[ "$(grep -c "SPAWN SHARE" "$T/send.log")" == 1 ]]; then
    pass "supply by ${ph%% *}: bug 18% under the owner's 20% -> ONE blocker naming 20%, not the ${ph%% *} band"
  else fail "supply by ${ph%% *}: $out | $(sends)"; fi
done
# a CI-red fix and an owner bypass are taken as they are, ci first
C1=f4f4f4f4-0000-4000-8000-000000000004; X1=f5f5f5f5-0000-4000-8000-000000000005
put "$C1" c-002@box-desk dispatch-3209f8b8-c "SPAWN REQUEST trunk is red"
put "$X1" c-002@box-desk dispatch-3209f8b8-x "SPAWN REQUEST the owner's fast feature"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$X1" SPAWN_CLASS=feature SPAWN_BYPASS=$BYPASS_MSG 2>&1)"
grep -q "BYPASS on owner msg 8cb6cc7d: recorded" <<<"$out" && [[ "$(jq -r .flag_msg <<<"$(hubrow "$X1")")" == "$BYPASS_MSG" ]] &&
  grep -q "$X1"$'\t'"$BYPASS_MSG"$'\t'"c-001@box-desk" "$T/pc/spool/asks/bypass.tsv" &&
  pass "bypass: on the hub row and in the local bypass log (ask, owner msg, who)" || fail "bypass record: $out | $(hubrow "$X1")"
on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=ci >/dev/null 2>&1
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$C1")")" == acked && "$(jq -r .state <<<"$(hubrow "$R1")")" == queued ]] && ! grep -q "band pick" <<<"$out" &&
  pass "a ci head is taken as it is, before the bands" || fail "ci: $out"
on pc do_spl_spawn_placed ASK_ID="$C1" PLACED_AS=c-312@box-desk >/dev/null 2>&1
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$X1")")" == acked && "$(jq -r .state <<<"$(hubrow "$R1")")" == queued ]] &&
  pass "an owner bypass feature is taken outside the bands (feature over its share, refactor queued)" || fail "bypass place: $out"
unset HUB_PRIO_DEFAULT
on pc do_spl_spawn_placed ASK_ID="$X1" PLACED_AS=c-313@box-desk >/dev/null 2>&1
out="$(on pc do_spl_spawn_share 2>&1)"
if grep -qE "^\| refactor \| 3 \| 27% \| 20-30% \| ok \|" <<<"$out" && grep -qE "^\| bug \| 2 \| 18% \| 20-30% \| UNDER \|" <<<"$out" &&
   grep -qE "^\| 8cb6cc7d \| ${X1:0:8} \| c-313@box-desk \| c-001@box-desk \|" <<<"$out" && grep -q "2 placed before the class existed" <<<"$out"; then
  pass "do_spl_spawn_share: live lanes by class with %, the band verdict, the unknown count and the bypass (owner msg, ask, lane, who)"
else fail "share report: $out"; fi
[[ "$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>/dev/null | jq -r '.by.feature.n, .known' | tr '\n' ' ')" == "6 11 " ]] &&
  pass "do_spl_spawn_share json" || fail "share json: $(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>&1)"
mkdir -p "$T/pc/spool/c-398/lifetime"; printf '# a brief\nClass: refactor\n' >"$T/pc/spool/c-398/lifetime/brief.md"
[[ "$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>/dev/null | jq -r '.by.refactor.n, .unknown' | tr '\n' ' ')" == "4 1 " ]] &&
  pass "a lane's brief 'Class:' line classes it (a standing seat)" || fail "brief class: $(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>&1)"
# SPL-1854: the hub's asks list over ARG_MAX (779 KB on sat) went to jq as one
# argument: "Argument list too long". Same rows plus closed ones of 1 KB each,
# ARG_MAX of them (2 MB here, 4 MB on the CI runners: it follows the stack limit).
want="$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>/dev/null)"
HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch --all |
  jq -c --arg pad "$(printf '%01000d' 0)" --argjson n "$(( $(getconf ARG_MAX) / 1000 + 1 ))" \
    '.asks += [range($n) | {ask_id: "dead-\(.)", state: "dead", summary: $pad}]' >"$T/big-asks.json"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/big-asks.json" >"$T/bin/bighub"; chmod +x "$T/bin/bighub"
mkdir -p "$T/sharetmp"
got="$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json ASKS_HUB_CMD="$T/bin/bighub" TMPDIR="$T/sharetmp" 2>&1)"
[[ "$(stat -c %s "$T/big-asks.json")" -gt "$(getconf ARG_MAX)" && -n "$want" && "$got" == "$want" ]] &&
  pass "an asks list over ARG_MAX: the same share, read from a file (SPL-1854)" ||
  fail "big asks ($(stat -c %s "$T/big-asks.json") bytes, ARG_MAX $(getconf ARG_MAX)): $(head -c 300 <<<"$got")"
[[ -z "$(ls -A "$T/sharetmp")" ]] && pass "the share leaves no temp dir" || fail "temp left: $(ls -A "$T/sharetmp")"
on pc do_spl_spawn_share ASKS_HUB_CMD=false TMPDIR="$T/sharetmp" >/dev/null 2>&1 && fail "a dead hub gave a share" ||
  { [[ -z "$(ls -A "$T/sharetmp")" ]] && pass "a dead hub: no share and no temp dir left" || fail "temp left on a hub error: $(ls -A "$T/sharetmp")"; }

# 11. SPL-2042: a hand-off blocks only the asks that need the holder --------------
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R1" --by c-001@box-desk --reason "placed: c-314@box-desk" >/dev/null
H1=e1e1e1e1-0000-4000-8000-000000000001; L1=e2e2e2e2-0000-4000-8000-000000000002
L2=e3e3e3e3-0000-4000-8000-000000000003; K1=e4e4e4e4-0000-4000-8000-000000000004; L3=e5e5e5e5-0000-4000-8000-000000000005
put "$H1" c-002@box-desk dispatch-88982c94-h "SPAWN REQUEST needs judgement"
put "$L1" c-002@box-desk dispatch-88982c94-l "SPAWN REQUEST has a brief"
on pc do_spl_spawn_enqueue ASK_ID="$H1" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$L1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split >/dev/null 2>&1
: >"$T/send.log"; : >"$T/launch.log"
on pc do_spl_spawn_place >/dev/null 2>&1
[[ "$(jq -r .state <<<"$(hubrow "$H1")")" == acked && "$(jq -r .state <<<"$(hubrow "$L1")")" == queued ]] &&
  grep -q "place ask ${H1:0:8} now" "$T/send.log" &&
  pass "queue [no placement, launchable]: the head is handed to the holder" || fail "hand H1: $(hubrow "$H1") | $(sends)"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-401 2>&1)"
if [[ "$(jq -r .reason <<<"$(hubrow "$L1")")" == "placed: c-401@box-desk" && "$(jq -r .state <<<"$(hubrow "$H1")")" == acked ]] &&
   grep -q "ask ${H1:0:8} is with the holder" <<<"$out" && ! grep -q "one at a time" <<<"$out"; then
  pass "a hand-off blocks nothing the placer launches itself: the launchable ask is placed in the next tick (SPL-2042)"
else fail "handed blocks the line: $out | $(hubrow "$L1")"; fi
put "$L2" c-002@box-desk dispatch-88982c94-m "SPAWN REQUEST has a brief too"
on pc do_spl_spawn_enqueue ASK_ID="$L2" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split >/dev/null 2>&1
out="$(on pc do_spl_spawn_place HUB_SKEW=$((31 * 60)) LAUNCH_ID=c-402 2>&1)"
r1="$(listrow "$H1")"
if grep -q "${H1:0:8} was not placed within 30 min: back in line" <<<"$out" && [[ "$(jq -r .position <<<"$r1")" == 1 ]] &&
   [[ "$(jq -r .reason <<<"$(hubrow "$L2")")" == "placed: c-402@box-desk" && "$(grep -c "place ask ${H1:0:8} now" "$T/send.log")" == 1 ]]; then
  pass "a stalled hand-off back at position 1 waits behind the ask the placer launches (control: it is the queue's head)"
else fail "handed back in front: $out | $r1 | $(hubrow "$L2") | $(sends)"; fi
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$H1")")" == acked && "$(grep -c "place ask ${H1:0:8} now" "$T/send.log")" == 2 ]] &&
  pass "with no launchable ask left, the stalled hand-off is handed again" || fail "re-hand: $out | $(sends)"
put "$K1" c-002@box-desk dispatch-88982c94-k "SPAWN REQUEST a launch in flight"
put "$L3" c-002@box-desk dispatch-88982c94-n "SPAWN REQUEST next with a brief"
on pc do_spl_spawn_enqueue ASK_ID="$K1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$L3" SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split >/dev/null 2>&1
HUB_DIR="$T/hub" "$T/bin/hub" ask ack --fleet main --id "$K1" --by c-001@box-desk >/dev/null
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$L3")")" == queued && ! -s "$T/launch.log" ]] && grep -q "one at a time" <<<"$out" &&
  pass "an ask the placer launches itself still placing: one at a time holds" || fail "launch in flight: $out | $(hubrow "$L3")"
for i in "$H1" "$K1" "$L3"; do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
on pc do_spl_spawn_place >/dev/null 2>&1
grep -q "^${F1}$" "$T/pc/spool/asks/.place.handed" && ! grep -q "^${H1}$" "$T/pc/spool/asks/.place.handed" &&
  pass "the hand-off record is pruned once its ask left the line (control: a handed ask still queued stays)" ||
  fail "stale hand-off record: $(cat "$T/pc/spool/asks/.place.handed")"

# 12. SPL-2088: a hand-pinned slug, the pinned box's load, the gap slot -----------
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
P1=d1d1d1d1-0000-4000-8000-000000000001; P2=d2d2d2d2-0000-4000-8000-000000000002; P3=d3d3d3d3-0000-4000-8000-000000000003
printf 'brief text\n%s\n' "$ES" >"$T/briefs/qto-gap.md"
put "$P1" c-002@box-desk dispatch-88982c94-p "SPAWN REQUEST hand-pinned to sat"
on pc do_spl_spawn_enqueue ASK_ID="$P1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-sat-qto-gap >/dev/null 2>&1
SAT_FULL="BOX sat  load5 28.8  cpus 16  180%  full  band 50..85 (box)"
SAT_BUSY="BOX sat  load5 17.99  cpus 16  112%  full  band 50..85 (box)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$P1")")" == queued && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "pinned to sat: box sat at 180% is past its overflow mark (170%" <<<"$out" &&
  pass "hand-sat- slug, sat past its overflow mark: HOLD, nothing launched, no gap slot burned" || fail "pin hold: $out | $(hubrow "$P1")"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-501 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P1")")" == "placed: c-501@box-desk" && -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat$" "$T/launch.log" &&
  pass "hand-sat-qto-gap: the brief of qto-gap is found and launched with SPAWN_BOX=sat (control: sat under its overflow mark)" ||
  fail "pin launch: $out | $(hubrow "$P1") | $(cat "$T/launch.log")"
grep -qx "qto-gap SPAWN_LANE_TOPIC=<unset>" "$T/launch.log.env" &&
  pass "C6c twin: an ask topic dispatch-88982c94-p (an alias) sets no SPAWN_LANE_TOPIC" || fail "C6c twin: $(cat "$T/launch.log.env" 2>&1)"
put "$P2" c-002@box-desk dispatch-88982c94 "SPAWN REQUEST sathand"
on pc do_spl_spawn_enqueue ASK_ID="$P2" SPAWN_CLASS=bug SPAWN_PLACE=claude:sathand-qto-gap >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-502 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P2")")" == "placed: c-502@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat$" "$T/launch.log" &&
  pass "sathand-qto-gap: same brief, SPAWN_BOX=sat" || fail "sathand: $out | $(cat "$T/launch.log")"
grep -qx "qto-gap SPAWN_LANE_TOPIC=88982c94" "$T/launch.log.env" &&
  pass "spec 153 3.12: an ask topic dispatch-88982c94 launches with its 8 hex for the hub to resolve" || fail "3.12 ask topic: $(cat "$T/launch.log.env" 2>&1)"
put "$P3" c-002@box-desk dispatch-88982c94-r "SPAWN REQUEST needs judgement"
on pc do_spl_spawn_enqueue ASK_ID="$P3" SPAWN_CLASS=bug >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$P3")")" == acked && ! -e "$T/pc/spool/asks/.place.last" ]] && grep -q "place ask ${P3:0:8} now" "$T/send.log" &&
  pass "a hand-off to the holder burns no SPAWN_PLACE_GAP_MIN slot (control: the launch above touched .place.last)" ||
  fail "hand-off slot: $out | $(ls -la "$T/pc/spool/asks/")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$P3" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null
P4=d4d4d4d4-0000-4000-8000-000000007944; P5=d5d5d5d5-0000-4000-8000-000000007944
put "$P4" c-002@box-desk dispatch-7944-a "SPAWN REQUEST pinned to a dashed box id"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$P4" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-lab-deb-box-qto-gap 2>&1)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out+="$(on pc do_spl_spawn_place LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$P4")")" == "placed: c-503@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=lab-deb-box$" "$T/launch.log" &&
  pass "SPL-7944: hand-lab-deb-box-qto-gap: the brief of qto-gap, launched with SPAWN_BOX=lab-deb-box (the whole box id)" ||
  fail "dashed pin: $out | $(hubrow "$P4") | $(cat "$T/launch.log")"
put "$P5" c-002@box-desk dispatch-7944-b "SPAWN REQUEST pinned to no known box"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$P5" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-nobox-qto-gap PICK_BOXES="BOX sat  load5 1.0" 2>&1)"; rc=$?  # a BOX line: with none the pin passes unchecked (R7 W1)
[[ $rc != 0 && "$(jq -r .state <<<"$(hubrow "$P5")")" != queued ]] &&
  grep -q "FATAL SPAWN_PLACE=claude:hand-nobox-qto-gap refused: its hand pin hand-nobox-qto-gap names no known box (known: lab-deb-box " <<<"$out" &&
  pass "SPL-7944: a pin to no known box (hand-nobox-) is refused at enqueue, one line naming the known boxes, nothing queued" ||
  fail "unknown pin: rc=$rc $out | $(hubrow "$P5")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$P5" --by c-001@box-desk --reason "refused: no known box" >/dev/null 2>&1

# 12b. SPL-4009: a row pinned to a full box blocks nothing -----------------------
# The head pinned to sat past its overflow mark leaves this tick's line: the
# unpinned row behind it is placed in the same tick, the pinned one stays
# queued with its WAIT line. CONTROLS: (a) every row pinned to the full box
# -> nothing launched, each gets its hold line; (b) sat with room -> the
# pinned head is placed first, as before.
W1=d4d4d4d4-0000-4000-8000-000000000004; W2=d5d5d5d5-0000-4000-8000-000000000005
W3=d6d6d6d6-0000-4000-8000-000000000006; W4=d7d7d7d7-0000-4000-8000-000000000007
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
put "$W1" c-002@box-desk dispatch-88982c94-s "SPAWN REQUEST pinned to sat, at the head"
put "$W2" c-002@box-desk dispatch-88982c94-t "SPAWN REQUEST unpinned, behind it"
on pc do_spl_spawn_enqueue ASK_ID="$W1" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-sat-qto-gap >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$W2" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$W1")")" == queued && "$(jq -r .reason <<<"$(hubrow "$W2")")" == "placed: c-503@box-desk" ]] &&
  grep -qx "claude auto $T $T/briefs/qto-gap.md qto-gap" "$T/launch.log" &&
  grep -q "ask ${W1:0:8} is pinned to sat: box sat at 180% is past its overflow mark" <<<"$out" &&
  [[ "$(pinwait "$W1")" == "pinned to sat: box sat at 180% is past its overflow mark"* ]] &&
  pass "12b. the head pinned to a full sat blocks nothing: the unpinned row behind it is placed, the pinned one stays queued with its WAIT line (SPL-4009)" ||
  fail "12b. pinned head blocks: $out | $(hubrow "$W1") | $(hubrow "$W2") | $(cat "$T/launch.log")"
put "$W3" c-002@box-desk dispatch-88982c94-u "SPAWN REQUEST pinned to sat too"
on pc do_spl_spawn_enqueue ASK_ID="$W3" SPAWN_CLASS=bug SPAWN_PLACE=claude:sathand-qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.wait"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_FULL" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$W1")")" == queued && "$(jq -r .state <<<"$(hubrow "$W3")")" == queued && ! -s "$T/launch.log" ]] &&
  [[ "$(pinwait "$W1")" == "pinned to sat:"* && "$(pinwait "$W3")" == "pinned to sat:"* ]] &&
  grep -q "the spawn queue is empty" <<<"$out" && [[ ! -e "$T/pc/spool/asks/.place.last" ]] &&
  pass "12b. control (a): every queued row pinned to the full sat: nothing launched, each gets its hold line" ||
  fail "12b. control (a): $out | $(cat "$T/launch.log") | $(cat "$T/pc/spool/asks/.place.wait" 2>&1)"
put "$W4" c-002@box-desk dispatch-88982c94-v "SPAWN REQUEST unpinned, behind two pinned"
on pc do_spl_spawn_enqueue ASK_ID="$W4" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place "PICK_BOXES=$SAT_BUSY" LAUNCH_ID=c-504 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$W1")")" == "placed: c-504@box-desk" && "$(jq -r .state <<<"$(hubrow "$W4")")" == queued ]] &&
  grep -qx "claude auto $T $T/briefs/qto-gap.md qto-gap SPAWN_BOX=sat" "$T/launch.log" && [[ -z "$(pinwait "$W1")" ]] &&
  pass "12b. control (b): sat with room: the pinned head is placed first, as before, its WAIT line gone" ||
  fail "12b. control (b): $out | $(hubrow "$W1") | $(cat "$T/launch.log")"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

# 12c. SPL-4265: a launcher HOLD (spawn-window exit 10) of the head burns no
# gap slot and blocks nothing: the next row the placer can launch is placed
# in the same tick, the held head keeps position 1. Before, .place.last was
# touched before the launch, the HOLD left it armed with no .place.agent, and
# the gap held the whole queue SPAWN_PLACE_GAP_MIN behind the same head (15
# HOLD lines and 40 rows unplaced on sat, 2026-10-29). CONTROLS: a hold with
# nothing launchable behind it leaves .place.last as it was (absent, or its
# old time); a real launch still arms the gap.
G1=9a9a9a9a-0000-4000-8000-000000000001; G2=9b9b9b9b-0000-4000-8000-000000000002
printf 'brief text\n%s\n' "$ES" >"$T/briefs/grok-head.md"
put "$G1" c-002@box-desk dispatch-88982c94-w "SPAWN REQUEST a held grok head"
put "$G2" c-002@box-desk dispatch-88982c94-x "SPAWN REQUEST a claude row behind it"
on pc do_spl_spawn_enqueue ASK_ID="$G1" SPAWN_CLASS=bug SPAWN_PLACE=claude:grok-head >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$G2" SPAWN_CLASS=bug SPAWN_PLACE=claude:qto-gap >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.agent"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head LAUNCH_ID=c-505 2>&1)"
g1="$(listrow "$G1")"
[[ "$(jq -r .state <<<"$g1")" == queued && "$(jq -r .position <<<"$g1")" == 1 && "$(jq -r .reason <<<"$(hubrow "$G2")")" == "placed: c-505@box-desk" ]] &&
  grep -q "ask ${G1:0:8}: the launcher says HOLD (waiting: grok weekly >= 90% on box-a): back in line at position 1" <<<"$out" &&
  [[ "$(sed -n 2p "$T/launch.log")" == "claude auto $T $T/briefs/qto-gap.md qto-gap" && "$(cat "$T/pc/spool/asks/.place.agent" 2>/dev/null)" == c-505@box-desk ]] &&
  pass "12c. a launcher HOLD of the head blocks nothing: the row behind it is placed in the same tick, the held head keeps position 1 (SPL-4265)" ||
  fail "12c. held head blocks the queue: $out | $g1 | $(hubrow "$G2") | $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
grep -q "hold: the last placement started under 3 min ago (the floor)" <<<"$out" && [[ "$(jq -r .state <<<"$(hubrow "$G1")")" == queued ]] &&
  pass "12c. control: the real launch of the row behind armed the gap" || fail "12c. gap after the launch: $out"
for i in $(qids); do [[ "$i" == "$G1" ]] || HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
[[ ! -e "$T/pc/spool/asks/.place.last" && "$(jq -r .state <<<"$(hubrow "$G1")")" == queued && "$(grep -c . "$T/launch.log")" == 1 ]] &&
  pass "12c. a HOLD with nothing launchable behind it burns no gap slot: .place.last stays absent" ||
  fail "12c. the hold burned the gap: $out | $(cat "$T/launch.log")"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head 2>&1)"
! grep -q "hold: the last placement" <<<"$out" && grep -q "ask ${G1:0:8}: the launcher says HOLD" <<<"$out" &&
  pass "12c. the next tick tries the held head again, no gap hold (before: 'no heartbeat' for SPAWN_PLACE_GAP_MIN)" ||
  fail "12c. next tick: $out"
old_t=$(( $(date +%s) - 20 * 60 )); touch -d "@$old_t" "$T/pc/spool/asks/.place.last"
on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 LAUNCH_HOLD_SLUG=grok-head >/dev/null 2>&1
[[ "$(stat -c %Y "$T/pc/spool/asks/.place.last")" == "$old_t" ]] &&
  pass "12c. a HOLD keeps an older .place.last at its time (the last real launch)" ||
  fail "12c. .place.last moved: $(stat -c %Y "$T/pc/spool/asks/.place.last") != $old_t"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

# 12d. SPL-5143: a pinned box that never answers (spawn-window exit 8 on
# spawn-remote exit 5) HOLDS like a full box: no gap slot, the next row in the
# same tick, the pinned row queued, one log line a tick, no blocker. Before,
# each failure re-armed the gap and the row was picked first again: 4 h with
# nothing placed, 2026-11-07. CONTROL: another exit 8 (the box refused) still
# fails as before, gap armed and the holder told.
D1=9c9c9c9c-0000-4000-8000-000000000001; D2=9d9d9d9d-0000-4000-8000-000000000002
D3=9e9e9e9e-0000-4000-8000-000000000003; D4=9f9f9f9f-0000-4000-8000-000000000004
D5=90909090-0000-4000-8000-000000000005; D6=91919191-0000-4000-8000-000000000006
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-pin.md"
printf '# Review of a lane\n%s\n' "$ES" >"$T/briefs/dark-seat-reviewer.md"
printf 'brief text\n%s\n' "$ES" >"$T/briefs/dark-behind.md"
dark_row() {  # ID SLUG
  put "$1" c-002@box-desk "dispatch-5143-${1:0:4}" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
}
dark_tick() {  # [env...]: a tick once the 10 min gap has passed
  [[ ! -e "$T/pc/spool/asks/.place.last" ]] || touch -d "@$(( $(date +%s) - 11 * 60 ))" "$T/pc/spool/asks/.place.last"
  on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 SPAWN_PLACE_DARK_RETRY_MIN=0 LAUNCH_DARK_SLUG=dark-pin "$@" 2>&1
}
dark_placed() { local i n=0; for i in "$@"; do [[ "$(jq -r .reason <<<"$(hubrow "$i")")" == placed:* ]] && n=$((n + 1)); done; echo "$n"; }
dark_row "$D1" hand-sat-dark-pin; dark_row "$D2" dark-behind; dark_row "$D3" dark-behind; dark_row "$D4" dark-behind
rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.agent"; : >"$T/launch.log"; : >"$T/send.log"
lines=0
for n in 1 2 3; do
  out="$(dark_tick LAUNCH_ID=c-50$n)"
  lines=$(( lines + $(grep -c "ask ${D1:0:8}: no reply from sat" <<<"$out") ))
done
[[ "$(grep -c ' dark-pin SPAWN_BOX=sat$' "$T/launch.log")" == 3 && "$(dark_placed "$D2" "$D3" "$D4")" == 3 ]] &&
  pass "12d. three silent launches of a pinned row: the three rows behind it are placed" ||
  fail "12d. placed $(dark_placed "$D2" "$D3" "$D4") of 3 behind it: $(cat "$T/launch.log")"
[[ "$(jq -r .state <<<"$(hubrow "$D1")")" == queued && "$(jq -r .position <<<"$(listrow "$D1")")" == 1 && "$lines" == 3 ]] &&
  grep -q "^$D1"$'\t'".*no reply from sat" "$T/pc/spool/asks/.place.wait" &&
  pass "12d. the pinned row stays queued at position 1, one log line a tick, its reason in .place.wait" ||
  fail "12d. pinned row: $(hubrow "$D1") lines=$lines"
! grep -q "${D1:0:8}" "$T/send.log" && pass "12d. a dark box sends the holder no failure blocker per tick" || fail "12d. blocker: $(sends)"
dark_row "$D5" dark-behind; dark_row "$D6" hand-sat-dark-seat-reviewer
printf '2026-01-15T12:00Z\t%s\t%s\tc-001@box-desk\n' "$D6" "$(sed -n 's/^SPL_SPAWN_REVIEW_SEAT_GO=//p' "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh")" >>"$T/pc/spool/asks/bypass.tsv"
out="$(dark_tick "LAUNCH_DARK_SLUG=dark-pin dark-seat-reviewer" LAUNCH_ID=c-504)"
# the seat is a feature + bypass on the hub (SPL-5638): taken as the flagged head, held first
grep -q "hold: ask ${D6:0:8}: no reply from sat" <<<"$out" && ! grep -q "band pick: ask ${D6:0:8}" <<<"$out" &&
  [[ "$(jq -r '"\(.state) \(.class) \(.flag)"' <<<"$(hubrow "$D6")")" == "queued feature bypass" && "$(dark_placed "$D5")" == 1 ]] &&
  pass "12d. a review seat taken ahead of the bands, its box silent: the next row is placed in the same tick" ||
  fail "12d. seat pick: $out | $(hubrow "$D5")"
sed -i "/$D6/d" "$T/pc/spool/asks/bypass.tsv"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D6" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=8 "LAUNCH_ERR=spawn-window: the spawn on SPAWN_BOX=sat did not start (spawn-remote exit 4)")"
[[ -e "$T/pc/spool/asks/.place.last" ]] && grep -q "the launch of claude:dark-pin failed (exit 8)" <<<"$out" && grep -q "ask ${D1:0:8} (claude:dark-pin) failed" "$T/send.log" &&
  pass "12d. CONTROL: a box that refused (remote exit 4) still fails: gap armed, the holder told" ||
  fail "12d. control: $out | $(sends)"
for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done

# 12e. SPL-5143, R7 W1/W2/N1: a box that gave no reply is tried once per
# SPAWN_PLACE_DARK_RETRY_MIN and its rows leave the line meanwhile, so they
# use none of a tick's SPAWN_PLACE_HOLD_TRIES. A row dark for
# SPAWN_PLACE_DARK_ALARM_MIN gets one blocker; its wait line keeps the start.
rm -f "$T/pc/spool/asks/.place.dark"
E0=e0e0e0e0-0000-4000-8000-00000000000; E1=e8e8e8e8-0000-4000-8000-00000000000; E7=e7e7e7e7-0000-4000-8000-00000000000
DF="$T/pc/spool/asks/.place.dark"
for n in 1 2 3 4 5 6; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/dk$n.md"; done
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
dk_clean
for n in 1 2 3 4 5; do dark_row "${E0}$n" "hand-sat-dk$n"; done; dark_row "${E0}6" dk6
out="$(dk_tick LAUNCH_ID=c-510)"
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=sat$' "$T/launch.log")" == 1 && "$(dark_placed "${E0}6")" == 1 ]] &&
  pass "12e. five rows on one silent box: one launch tried, the row behind them placed in the same tick" ||
  fail "12e. one box: placed $(dark_placed "${E0}6"): $(cat "$T/launch.log")"
[[ "$(jq -r .state <<<"$(hubrow "${E0}1")")" == queued && "$(jq -r .state <<<"$(hubrow "${E0}5")")" == queued ]] &&
  pass "12e. the rows pinned to the silent box stay queued" || fail "12e. rows: $(hubrow "${E0}1")"
: >"$T/launch.log"; dark_row "${E1}1" dk6
out="$(dk_tick LAUNCH_ID=c-511)"
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=' "$T/launch.log")" == 0 && "$(dark_placed "${E1}1")" == 1 && "$(grep -c "ask ${E0:0:8}" <<<"$out")" -ge 1 ]] &&
  grep -q "^${E0}1"$'\t'".*no reply from sat since " "$T/pc/spool/asks/.place.wait" &&
  pass "12e. inside the retry window the silent box costs no launch, the wait line carries its start" ||
  fail "12e. window: $out | $(cat "$T/launch.log")"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 3 * 3600 ))" '{ $3 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
: >"$T/send.log"; dark_row "${E1}2" dk6; dk_tick LAUNCH_ID=c-512 >/dev/null
first="$(grep -c "${E0:0:8}" "$T/send.log")"
dark_row "${E1}3" dk6; dk_tick LAUNCH_ID=c-513 >/dev/null
[[ "$first" -ge 1 && "$(grep -c "${E0:0:8}" "$T/send.log")" == "$first" ]] && grep -q 'no reply' "$T/send.log" &&
  pass "12e. a row dark past the alarm mark tells the holder once, not per tick" ||
  fail "12e. alarm: first=$first $(sends)"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 31 * 60 ))" '{ $4 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
: >"$T/launch.log"; dark_row "${E1}4" dk6; dk_tick LAUNCH_ID=c-514 >/dev/null
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=sat$' "$T/launch.log")" == 1 && "$(dark_placed "${E1}4")" == 1 ]] &&
  pass "12e. the retry window over: one row of the box is tried again, one only" ||
  fail "12e. retry: $(cat "$T/launch.log")"
awk -F'\t' -v OFS='\t' -v o="$(( $(date +%s) - 31 * 60 ))" '{ $4 = o; print }' "$DF" >"$DF.t" && mv "$DF.t" "$DF"
dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 LAUNCH_DARK_SLUG= LAUNCH_ID=c-515 >/dev/null
[[ "$(grep -c $'\tsat\t' "$DF")" == 0 ]] && pass "12e. a launch that starts on the box clears its dark state" || fail "12e. clear: $(cat "$DF")"
dk_clean
for n in 1 2 3 4 5; do dark_row "${E7}$n" "hand-bx$n-dk$n"; done; dark_row "${E7}6" dk6
dk_tick LAUNCH_ID=c-516 >/dev/null; dk_tick LAUNCH_ID=c-517 >/dev/null
[[ "$(grep -c ' dk[1-5] SPAWN_BOX=' "$T/launch.log")" == 5 && "$(dark_placed "${E7}6")" == 1 ]] &&
  pass "12e. five silent boxes: five tries once, the next tick places the row behind them" ||
  fail "12e. five boxes: $(cat "$T/launch.log")"
dk_clean
# N1: the placer matches spawn-window's own line, so the real text is pinned
grep -qF 'did not start (spawn-remote exit ${rc})" >&2; exit 8' "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" &&
  grep -qF "'did not start (spawn-remote exit 5)\$'" "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" &&
  pass "12e. spawn-window's pinned exit 8 line is the text the placer matches" ||
  fail "12e. the launcher's line and the placer's match differ"

# 12f. SPL-5397 (a-494, 2026-11-10 16:30Z: an agy review seat started on
# a box without agy): spawn-window's REFUSED for a vendor CLI the box lacks
# (exit 13) HOLDS like its HOLD: the row stays queued, the reason in
# .place.wait, no blocker, no gap slot, the next row placed in the same tick;
# a pinned slug the same. CONTROL: another exit 13 (no REFUSED line) still
# fails as before, the holder told.
N1=5f5f5f5f-0000-4000-8000-000000000001; N2=5e5e5e5e-0000-4000-8000-000000000002; N3=5d5d5d5d-0000-4000-8000-000000000003
for n in 1 2; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/nc$n.md"; done
dk_clean
dark_row "$N1" nc1; dark_row "$N2" hand-sat-nc2; dark_row "$N3" dk6; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= "LAUNCH_NOCLI_SLUG=nc1 nc2" LAUNCH_ID=c-520)"
out="$out"$'\n'"$(dark_tick LAUNCH_DARK_SLUG= "LAUNCH_NOCLI_SLUG=nc1 nc2" LAUNCH_ID=c-521)"
[[ "$(jq -r .state <<<"$(hubrow "$N1")")" == queued && "$(jq -r .state <<<"$(hubrow "$N2")")" == queued && "$(dark_placed "$N3")" == 1 ]] &&
  grep -q "hold: ask ${N1:0:8}: no box to start claude on: the lane would start here and this box has no claude CLI for the agent user (measured there: grok,mistral); it stays queued" <<<"$out" &&
  pass "12f. the launcher refuses for a missing CLI: the row stays queued, held, the row behind it placed in the same tick" ||
  fail "12f. no-CLI refusal: $out | $(hubrow "$N1") | $(hubrow "$N3")"
grep -qE "^$N1"$'\t'"[0-9]+"$'\t'"no box to start claude on: the lane would start here" "$T/pc/spool/asks/.place.wait" &&
  grep -qE "^$N2"$'\t'"[0-9]+"$'\t'"no box to start claude on: the lane would start here" "$T/pc/spool/asks/.place.wait" &&
  [[ "$(jq -r .state <<<"$(hubrow "$N2")")" == queued ]] &&
  grep -q ' nc2 SPAWN_BOX=sat$' "$T/launch.log" &&
  pass "12f. its reason is in .place.wait; a slug pinned to such a box holds the same way" ||
  fail "12f. wait: $(cat "$T/pc/spool/asks/.place.wait") | $(cat "$T/launch.log")"
! grep -q "failed" "$T/send.log" && ! grep -q "failed (exit 13)" <<<"$out" &&
  pass "12f. no failure blocker to the holder, no 'failed' line" || fail "12f. blocker: $(sends)"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/send.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=13 "LAUNCH_ERR=spawn-window: some other exit 13")"
grep -q "the launch of claude:nc1 failed (exit 13)" <<<"$out" && grep -q "ask ${N1:0:8} (claude:nc1) failed" "$T/send.log" &&
  pass "12f. CONTROL: an exit 13 without the REFUSED line still fails, the holder told" || fail "12f. control: $out | $(sends)"
dk_clean
grep -qF 'echo "spawn-window: REFUSED ${TITLE} (${KIND}) on $1: $2 (measured there: ${SW_CLIS:-none}); nothing was spawned" >&2' \
  "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" &&
  grep -qF "s/^spawn-window: REFUSED [^:]*: //p" "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" &&
  pass "12f. spawn-window's REFUSED line is the text the placer matches" ||
  fail "12f. the launcher's REFUSED line and the placer's match differ"

# 12g. SPL-5470 (ask 2d10de53, 2026-11-13 06:23Z: its box answered o-805@<box>, the
# placer logged "failed (exit 0)" and re-queued it): a codex seat id closes the
# ask as placed. A launch that exits 0 with no id the placer can read is held,
# acked, with one WARN and one blocker naming its output: no "failed" line, no
# retry past SPAWN_PLACE_LOCK_MIN, the row behind it placed; do_spl_spawn_placed
# closes it. CONTROL: a non-zero exit with no id still fails and re-queues.
O1=5c5c5c5c-0000-4000-8000-000000000001; O2=5b5b5b5b-0000-4000-8000-000000000002; O3=5a5a5a5a-0000-4000-8000-000000000003; O4=59595959-0000-4000-8000-000000000004
for n in 1 2 3; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx$n.md"; done
dk_clean
dark_row "$O1" cx1
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=o-805@sat)"
[[ "$(jq -r .reason <<<"$(hubrow "$O1")")" == "placed: o-805@sat" ]] && ! grep -q "failed (exit 0)" <<<"$out" && ! grep -q "(claude:cx1) failed" "$T/send.log" &&
  pass "12g. the launcher prints a codex seat (o-805@sat), exit 0: the ask closes placed by o-805@sat, no failure blocker" ||
  fail "12g. codex id: $out | $(hubrow "$O1") | $(sends)"
dk_clean
dark_row "$O2" cx2; dark_row "$O3" cx3
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=started)"
[[ "$(jq -r .state <<<"$(hubrow "$O2")")" == acked ]] && ! grep -q "failed (exit 0)" <<<"$out" &&
  grep -q "WARN ask ${O2:0:8}: the launch of claude:cx2 exited 0 but printed no agent id; held, not retried, until it is recorded. Output: .*started %42" <<<"$out" &&
  grep -q "ask ${O2:0:8} (claude:cx2) exited 0 with no agent id read.*ASK_ID=${O2:0:8} PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed" "$T/send.log" &&
  pass "12g. exit 0 and no id read: the ask stays acked, one WARN with the output, one blocker with the record command" ||
  fail "12g. unread: $out | $(hubrow "$O2") | $(sends)"
: >"$T/launch.log"
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_ID=c-530 HUB_SKEW=$((31 * 60)))"
[[ "$(jq -r .state <<<"$(hubrow "$O2")")" == acked && "$(dark_placed "$O3")" == 1 ]] && ! grep -q " cx2$" "$T/launch.log" &&
  ! grep -q "ask ${O2:0:8} was not placed within" <<<"$out" &&
  pass "12g. past SPAWN_PLACE_LOCK_MIN it is not put back in line or launched again; the row behind it is placed" ||
  fail "12g. no retry: $out | $(hubrow "$O2") | $(cat "$T/launch.log")"
on pc do_spl_spawn_placed ASK_ID="${O2:0:8}" PLACED_AS=o-806@sat >/dev/null 2>&1
[[ "$(jq -r .reason <<<"$(hubrow "$O2")")" == "placed: o-806@sat" ]] &&
  pass "12g. do_spl_spawn_placed records the held ask" || fail "12g. record: $(hubrow "$O2")"
dk_clean
dark_row "$O4" cx1
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=3)"
[[ "$(jq -r .state <<<"$(hubrow "$O4")")" == queued ]] && grep -q "the launch of claude:cx1 failed (exit 3): back in line" <<<"$out" &&
  pass "12g. CONTROL: a non-zero exit with no id still fails and goes back in line" || fail "12g. control: $out | $(hubrow "$O4")"
dk_clean
# SPL-7233: the placer hands the launcher the ask it holds (SPAWN_ASK_ID, the
# hub claim of spawn-window.sh), and a launcher refusal because another placer
# holds or placed it (exit 16) is not put back in line and sends no blocker.
# CONTROL: the exit 3 above went back in line.
O16=58585858-0000-4000-8000-000000000016
printf 'brief text\n%s\n' "$ES" >"$T/briefs/cx16.md"
dark_row "$O16" cx16
out="$(dark_tick LAUNCH_DARK_SLUG= LAUNCH_RC=16 "LAUNCH_ERR=spawn-window: REFUSED cx16: ask ${O16:0:8} is already being placed by c-001@sat: not starting a second seat (hub claim, SPL-7233); nothing was spawned")"
[[ "$(jq -r .state <<<"$(hubrow "$O16")")" == acked ]] && grep -qxF "cx16 SPAWN_ASK_ID=$O16" "$T/launch.log.ask" &&
  grep -q "ask ${O16:0:8}: not launched, ask ${O16:0:8} is already being placed by c-001@sat" <<<"$out" && ! grep -q "launch of claude:cx16 failed" <<<"$out" &&
  pass "12g. SPL-7233: the launcher gets SPAWN_ASK_ID; its exit 16 (another placer) is not put back in line" ||
  fail "12g. SPL-7233: $out | $(hubrow "$O16") | $(cat "$T/launch.log.ask" 2>/dev/null)"
dk_clean
printf '# R7 reviewer of SPL-5304\nAuthor: o-208@sat (codex)\nAlso names c-989.\n' >"$T/briefs/cx-reviewer.md"
out="$(on pc "spl_spawn_place_authors '$T/briefs/cx-reviewer.md'" 2>&1)"
[[ "$out" == "codex"$'\t'"o-208" ]] &&
  pass "12g. a review brief with 'Author: o-208@sat': its author is the codex lane o-208, from the Author: line alone" ||
  fail "12g. authors: [$out]"

# 12h. SPL-5576: the 40-window ceiling count (spl_spawn_place_windows) counts a
# codex window (o-NNN), tagged or not. CONTROL: a non-agent letter (x-123) and a
# plain shell window are not counted.
mkdir -p "$T/tmux12h"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "c-100 fix x" "boxa: o-805 codex seat" "o-806" "g-012 y" "AGY-3 z" "x-123 not an agent" "bash"\n' >"$T/tmux12h/tmux"
chmod +x "$T/tmux12h/tmux"
out="$(on pc spl_spawn_place_windows SPAWN_PLACE_WINDOWS_CMD= PATH="$T/tmux12h:$PATH" 2>&1)"
[[ "$out" == 5 ]] && pass "12h. the ceiling count reads 5 windows: c-100, both codex o-805 (tagged) and o-806, g-012, AGY-3; not x-123 or bash" ||
  fail "12h. window count: [$out], want 5"

# 13. SPL-2263 (owner HUM-10, t1 b61851fb): a mistral placement whose brief
# names csi-spl-wui/ launches claude while mistral_ui_allowed is not true
# (APP_PATH=$T has no cnf: the default false); SPL-2942: agy for a
# specs_and_docs or i18n kind. CONTROL: a docs brief keeps mistral.
U1=b7b7b7b7-0000-4000-8000-000000000001; U2=b8b8b8b8-0000-4000-8000-000000000002
U3=b9b9b9b9-0000-4000-8000-000000000003; U4=babababa-0000-4000-8000-000000000004
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/x.vue\n%s\n' "$ES" >"$T/briefs/ui-hover.md"
printf 'Class: bug. Kind: specs_and_docs. Rewrite csi-spl-doc/doc/md/x.md\n%s\n' "$ES" >"$T/briefs/docs-x.md"
put "$U1" c-002@box-desk dispatch-b61851fb-u "SPAWN REQUEST ui hover"
on pc do_spl_spawn_enqueue ASK_ID="$U1" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-hover >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-503 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U1")")" == "placed: c-503@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-hover.md ui-hover$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as agy: mistral takes no UI work until do_spl_vendor_ui_retest passes" <<<"$out" &&
  pass "a mistral placement with a Kind: i18n WUI brief launches agy" || fail "ui placement: $out | $(cat "$T/launch.log")"
printf 'Kind: specs_and_docs\nR7 review of a claude row; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-review.md"
# The review-seat cases below predate the review rule (owner HUM-10, t1
# 91992830, 2026-11-24): they run with mistral_review_allowed true, the
# branch they test; section 42 checks the rule itself. ui-review (a -review
# slug, a review seat since that rule) is queued with it true and placed
# under the rule: its heir is agy still.
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
put "$U3" c-002@box-desk dispatch-b61851fb-w "SPAWN REQUEST ui review"
on pc do_spl_spawn_enqueue ASK_ID="$U3" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-review SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-507 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U3")")" == "placed: a-507@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-review.md ui-review$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as agy: mistral sits on no review (review seat ui-review" <<<"$out" &&
  pass "SPL-2942: a mistral placement with a Kind: specs_and_docs WUI brief launches agy, not claude" || fail "ui review placement: $out | $(cat "$T/launch.log")"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on-13.yaml"
printf 'Kind: complex_coding\nSplit csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-code.md"
put "$U4" c-002@box-desk dispatch-b61851fb-x "SPAWN REQUEST ui code"
on pc do_spl_spawn_enqueue ASK_ID="$U4" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-code SPAWN_PLACE_CNF="$T/coding-on-13.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-508 SPAWN_PLACE_CNF="$T/coding-on-13.yaml" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$U4")")" == "placed: c-508@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/ui-code.md ui-code$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as claude: mistral takes no UI work" <<<"$out" &&
  pass "SPL-2942 control: a Kind: complex_coding WUI brief still launches claude" || fail "ui code placement: $out | $(cat "$T/launch.log")"
put "$U2" c-002@box-desk dispatch-b61851fb-v "SPAWN REQUEST docs"
on pc do_spl_spawn_enqueue ASK_ID="$U2" SPAWN_CLASS=bug SPAWN_PLACE=mistral:docs-x >/dev/null 2>&1
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=m-504 2>&1)"
grep -q "^mistral auto $T $T/briefs/docs-x.md docs-x$" "$T/launch.log" &&
  pass "control: a mistral placement with a docs brief stays mistral" || fail "docs placement: $out | $(cat "$T/launch.log")"
# SPL-3627 (ask c581963b): a data-rule brief (a "Data: secret" line, or the
# prose "Data rule:" the c003 reviewer brief carried) swapped to claude, never
# agy or qwen. Since SPL-7604 (owner HUM-10, t1 bc110159, msgs 6bc5e849,
# b846aec4) agy takes secret work too, so it swaps like any specs_and_docs
# WUI review: to agy, never qwen. The SPL-2942 case above (no marker) is the
# same path.
D1=bcbcbcbc-0000-4000-8000-000000000001; D2=bdbdbdbd-0000-4000-8000-000000000002
printf 'Kind: specs_and_docs\nData: secret\nR7 review; files csi-spl-wui/src/utils/search.mjs\n%s\n' "$ES" >"$T/briefs/ui-data.md"
printf 'Kind: specs_and_docs\nYou review. Data rule: claude, grok or mistral review it, never agy or qwen.\n5. `git grep -n "in:" -- csi-spl-wui/src/utils/search.mjs`\n%s\n' "$ES" >"$T/briefs/ui-data-prose.md"
for d in "$D1 ui-data c-509" "$D2 ui-data-prose c-510"; do
  read -r did dslug dlid <<<"$d"
  put "$did" c-002@box-desk "dispatch-placer-vendor-$dslug" "SPAWN REQUEST $dslug"
  on pc do_spl_spawn_enqueue ASK_ID="$did" SPAWN_CLASS=bug SPAWN_PLACE="mistral:$dslug" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$dlid" 2>&1)"
  grep -q "^agy auto $T $T/briefs/$dslug.md $dslug$" "$T/launch.log" && ! grep -qE '^(claude|qwen) ' "$T/launch.log" &&
    grep -q "placed as mistral, launched as agy: mistral takes no UI work" <<<"$out" && ! grep -q "never agy" <<<"$out" &&
    pass "SPL-7604: a mistral data-rule brief ($dslug, specs_and_docs, names csi-spl-wui/) launches agy, never qwen" ||
    fail "data rule $dslug: $out | $(cat "$T/launch.log")"
done
# SPL-3776 (ask 47d75020): a mistral review seat (slug ending -reviewer) on a
# Kind: secret brief writes no code: it stays mistral, never claude for a
# claude author. CONTROL: a mistral coding row on a secret brief still swaps,
# to claude, never agy. A review seat's swap onto its author's vendor is
# refused: handed back to the holder, nothing launched; an Author: line names
# the author, else every lane id the brief names (role seats 001-003 aside).
# SPL-3954 (owner HUM-10, t1 1be0e370, msg 594d77e1: "Mistral may review
# them, read-only"): the UI rule never swaps a review seat either, so a
# mistral -reviewer seat whose brief names csi-spl-wui/ stays mistral; a
# mistral review seat on a mistral author is refused. The ui-code and
# ui-hover rows of 13 are the control: a mistral build row on WUI still swaps.
# SPL-6028: a panel seat (slug ending -panel-seat, Kind: specs_and_docs) is
# read-only too: a mistral one whose brief quotes a csi-spl-wui/src/ path
# stays mistral (it swapped to agy before); on a mistral author it is refused.
# SPL-6071: the -panel-seat-<vendor>[-<suffix>] form is a panel seat too
# (-panel-seat-mistral, -panel-seat-mistral-2 stay mistral; they swapped to
# agy before); CONTROL: a coding lane whose slug merely holds the words
# (-orc-panel-seat-no-ui-swap, Kind: simple_coding) still swaps to claude.
# SPL-6093: the -panel-seat-<digits> form is a panel seat too (-panel-seat-3,
# -panel-seat-12 stay mistral; they swapped to agy before); CONTROL: a coding
# lane -orc-panel-seat-3-no-ui-swap (Kind: simple_coding) still swaps to claude.
R1=c3c3c3c3-0000-4000-8000-000000000001; R2=c4c4c4c4-0000-4000-8000-000000000002
R3=c5c5c5c5-0000-4000-8000-000000000003; R4=c6c6c6c6-0000-4000-8000-000000000004
printf 'Kind: secret\nThe cross-vendor R7 reviewer of c-709@box-desk, review only.\n%s\n' "$ES" >"$T/briefs/sec-x-reviewer.md"
printf 'Kind: secret\nRotate the unlock key handling in csi-spl-api.\n%s\n' "$ES" >"$T/briefs/sec-code.md"
R5=c7c7c7c7-0000-4000-8000-000000000005
printf 'Kind: secret\nAuthor: m-709@box-desk\nR7 review of m-709@box-desk; files csi-spl-wui/src/utils/key.mjs; asks go to c-001.\n%s\n' "$ES" >"$T/briefs/sec-ui-reviewer.md"
printf 'Kind: secret\nAuthor: g-709@box-desk\nR7 review of g-709 (prior seat c-711); files csi-spl-wui/src/utils/key.mjs\n%s\n' "$ES" >"$T/briefs/sec-grok-reviewer.md"
printf 'Kind: specs_and_docs\nAuthor: c-715@box-desk\nR7 review of c-715; files csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-docs-reviewer.md"
R6=c8c8c8c8-0000-4000-8000-000000000006; R7=c9c9c9c9-0000-4000-8000-000000000007
printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the plan of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/r99-plan-panel-seat.md"
printf 'Kind: specs_and_docs\nAuthor: m-718@box-desk\nRead-only panel seat on the plan of m-718; it names csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/r98-plan-panel-seat.md"
R8=cacacaca-0000-4000-8000-000000000008; R9=cbcbcbcb-0000-4000-8000-000000000009; R10=cccccccc-0000-4000-8000-000000000010
for s6071 in r97-spec-panel-seat-mistral r96-spec-panel-seat-mistral-2; do
  printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the spec of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6071.md"
done
for s6093 in r95-orc-panel-seat-no-ui-swap r92-orc-panel-seat-3-no-ui-swap; do
  printf 'Kind: simple_coding\nFix the panel seat swap in csi-spl-orc. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6093.md"
done
R11=cdcdcdcd-0000-4000-8000-000000000011; R12=cececece-0000-4000-8000-000000000012; R13=cfcfcfcf-0000-4000-8000-000000000013
for s6093 in r94-spec-panel-seat-3 r93-monitoring-panel-seat-12; do
  printf 'Kind: specs_and_docs\nAuthor: c-717@box-desk\nRead-only panel seat on the spec of c-717. Live lanes to stay off: r99-01 edits csi-spl-wui/src/components/Foo.vue\n%s\n' "$ES" >"$T/briefs/$s6093.md"
done
for r in "$R1 sec-x-reviewer m-511 mistral" "$R2 sec-code c-512 claude" "$R4 sec-grok-reviewer m-514 mistral" "$R5 ui-docs-reviewer m-515 mistral" "$R6 r99-plan-panel-seat m-516 mistral" \
  "$R8 r97-spec-panel-seat-mistral m-523 mistral" "$R9 r96-spec-panel-seat-mistral-2 m-524 mistral" "$R10 r95-orc-panel-seat-no-ui-swap c-525 claude" \
  "$R11 r94-spec-panel-seat-3 m-526 mistral" "$R12 r93-monitoring-panel-seat-12 m-527 mistral" "$R13 r92-orc-panel-seat-3-no-ui-swap c-528 claude"; do
  read -r rid rslug rlid rto <<<"$r"
  put "$rid" c-002@box-desk "dispatch-spl3776-$rslug" "SPAWN REQUEST $rslug"
  on pc do_spl_spawn_enqueue ASK_ID="$rid" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE="mistral:$rslug" SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$rlid" SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
  [[ "$(jq -r .reason <<<"$(hubrow "$rid")")" == "placed: $rlid@box-desk" ]] &&
    grep -q "^$rto auto $T $T/briefs/$rslug.md $rslug$" "$T/launch.log" && ! grep -qE '^(agy|qwen) ' "$T/launch.log" &&
    pass "SPL-3776/SPL-3954: mistral:$rslug launches $rto, never agy or qwen" ||
    fail "SPL-3776 $rslug: want $rto: $out | $(cat "$T/launch.log")"
done
put "$R3" c-002@box-desk dispatch-spl3776-sec-ui-reviewer "SPAWN REQUEST sec-ui-reviewer"
on pc do_spl_spawn_enqueue ASK_ID="$R3" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE=mistral:sec-ui-reviewer SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-513 SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$R3")")" == acked && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "place ask ${R3:0:8} now.*review seat on mistral would review its author's vendor (mistral: m-709)" "$T/send.log" &&
  grep -q "WARN ask ${R3:0:8}: placed as mistral, its swap is refused: .*review seat on mistral" <<<"$out" &&
  pass "SPL-3776: a mistral review seat on a mistral author is handed back, nothing launched" ||
  fail "SPL-3776 refusal: $out | launch: $(cat "$T/launch.log") | $(sends) | $(hubrow "$R3")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R3" --by c-001@box-desk --reason "placed: g-513@box-desk" >/dev/null
put "$R7" c-002@box-desk dispatch-spl6028-r98-plan-panel-seat "SPAWN REQUEST r98-plan-panel-seat"
on pc do_spl_spawn_enqueue ASK_ID="$R7" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE=mistral:r98-plan-panel-seat SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=m-519 SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$R7")")" == acked && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "place ask ${R7:0:8} now.*review seat on mistral would review its author's vendor (mistral: m-718)" "$T/send.log" &&
  pass "SPL-6028: a mistral panel seat on a mistral author is handed back, nothing launched" ||
  fail "SPL-6028 refusal: $out | launch: $(cat "$T/launch.log") | $(sends) | $(hubrow "$R7")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R7" --by c-001@box-desk --reason "placed: c-519@box-desk" >/dev/null

# 13b. SPL-3018: the agy swap target out of quota. Its record on this box is
# agy's banner in the watchdog's pane capture (ctx*/a-*/pane, reset = the
# capture's mtime + "Resets in"), or lane-mix's S2 kind=limit verdict on an
# a- lane. A review row (Kind: review, or "review" in the brief's name or
# first heading) HOLDS, queued, one INFO line with the reset, and blocks no
# other row; a non-review docs row launches claude; a stale banner = agy in.
Q1=bbbb0001-0000-4000-8000-000000000001; Q2=bbbb0002-0000-4000-8000-000000000002
WD13="$T/pc/spool/dispatch/wd"
mkdir -p "$WD13/ctx.3/a-860"
printf '> Read and follow your seed\n\n⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\nError ID: x-1\n' >"$WD13/ctx.3/a-860/pane"
printf '# Lane brief: the cross-vendor R7 reviewer of row B8\nKind: specs_and_docs\nfiles csi-spl-wui/src/pages/docs.vue\n%s\n' "$ES" >"$T/briefs/ui-r7.md"
printf 'Kind: specs_and_docs\nRewrite the help text in csi-spl-wui/src/pages/help.vue\n%s\n' "$ES" >"$T/briefs/ui-help.md"
put "$Q1" c-002@box-desk dispatch-placer-agy-quota "SPAWN REQUEST ui r7"
on pc do_spl_spawn_enqueue ASK_ID="$Q1" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-r7 >/dev/null 2>&1
put "$Q2" c-002@box-desk dispatch-placer-agy-quota "SPAWN REQUEST ui help"
on pc do_spl_spawn_enqueue ASK_ID="$Q2" SPAWN_CLASS=bug SPAWN_PLACE=mistral:ui-help >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-511 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q1")")" == queued ]] && ! grep -q "ui-r7" "$T/launch.log" &&
  grep -q "INFO hold: ask ${Q1:0:8}: a review row stays cross-vendor (SPL-2942), and agy is out of quota until 20[0-9-]*T[0-9:]*Z (a-860 banner" <<<"$out" &&
  grep -q "^${Q1}"$'\t'".*agy is out of quota until" "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3018: agy out + a review row: held, queued, not launched, the reset named" || fail "agy out review: $out | $(cat "$T/launch.log")"
[[ "$(jq -r .reason <<<"$(hubrow "$Q2")")" == "placed: c-511@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/ui-help.md ui-help$" "$T/launch.log" &&
  grep -q "placed as mistral, launched as claude: .*agy is out of quota until" <<<"$out" &&
  pass "SPL-3018: agy out + a non-review docs row: claude, and the held review row blocks it not" || fail "agy out docs: $out | $(cat "$T/launch.log")"
rm -rf "$WD13/ctx.3"; mkdir -p "$WD13/ctx.1/a-861"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-861/out.s2"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-512 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${Q1:0:8}: .*agy is out of quota until .*(a-861 S2 kind=limit" <<<"$out" &&
  pass "SPL-3018: lane-mix's S2 kind=limit verdict on an a- lane holds it too" || fail "agy verdict: $out | $(cat "$T/launch.log")"
rm -rf "$WD13/ctx.1"; mkdir -p "$WD13/ctx.3/a-860"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WD13/ctx.3/a-860/pane"
touch -d '14 hours ago' "$WD13/ctx.3/a-860/pane"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-513 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$Q1")")" == "placed: a-513@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/ui-r7.md ui-r7$" "$T/launch.log" && ! grep -q "^${Q1}"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3018 control: a banner past its reset = agy in: the review row launches agy" || fail "agy in: $out | $(cat "$T/launch.log")"
rm -rf "$WD13"

# 13b2. SPL-3846: agy_out reads only live lanes. A box on 2026-10-27 held every
# agy row until 10-30T22:5xZ on dead a-338/a-665 captures ("Resets in 91h")
# and a 90-min-old S2, while agy answered on both boxes. Live = an id in a
# fresh agent-run.tsv; an answered probe (dispatch/vendor-probe/agy.ok) drops
# any record not newer than it.
AR="$T/pc/spool/dispatch/agent-run.tsv"
agyout() { on pc 'spl_spawn_place_agy_out' 2>&1; }
runrep() { { echo "# agent-run v1 ${2:-$(date +%s)}"; for i in $1; do printf '%s\trun\n' "$i"; done; } >"$AR"; }
mkdir -p "$WD13/ctx.3/a-338"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 91h.\n' >"$WD13/ctx.3/a-338/pane"
runrep "c-001 a-900"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: the banner of a dead a- id (not in a fresh agent-run.tsv) holds nothing" || fail "dead banner: $out"
runrep "c-001 a-338"
out="$(agyout)"
grep -q "agy is out of quota until 20[0-9-]*T[0-9:]*Z (a-338 banner, Resets in 91h" <<<"$out" &&
  pass "SPL-3846 control: the same banner on a live id still holds" || fail "live banner: $out"
runrep "c-001 a-900" "$(( $(date +%s) - 900 ))"
out="$(agyout)"
[[ -n "$out" ]] && pass "SPL-3846 control: a stale agent-run.tsv = liveness unknown, the banner holds as before" || fail "stale report: $out"
# SPL-4965: the watchdog rewrites its capture each pass, so the mtime is no read
# time: "until" rolled forward for as long as a static banner stayed on screen.
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 1h0m0s.\n' >"$WD13/ctx.3/a-338/pane"
touch -d '3 hours ago' "$WD13/ctx.3/a-338/pane"; rm -f "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"; runrep "c-001 a-338"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-4965: a 1 h banner read 3 h ago holds nothing" || fail "old banner: $out"
touch "$WD13/ctx.3/a-338/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-4965 RED CONTROL: the same banner recaptured now does not roll until forward (FAILs before: until = mtime + 1 h)" || fail "rolled: $out"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h0m0s.\n' >"$WD13/ctx.3/a-338/pane"
out="$(agyout)"
grep -qE "agy is out of quota until 20[0-9-]*T[0-9:]*Z \(a-338 banner, Resets in 2h0m0s, read 0m ago\)" <<<"$out" &&
  pass "SPL-4965 control: a real limit, a NEW banner, holds, and the line says how old the read is" || fail "new banner: $out"
sed -i "s/^\(Resets in 2h0m0s\t\).*/\1$(( $(date +%s) - 1800 ))/" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"; touch "$WD13/ctx.3/a-338/pane"
out="$(agyout)"
grep -q "read 30m ago)" <<<"$out" && pass "SPL-4965 control: inside its own reset the banner still holds, its age from the first sighting" || fail "aged banner: $out"
rm -rf "$WD13/ctx.3"; agyout >/dev/null
[[ ! -s "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv" ]] && pass "SPL-4965: a record gone from the watchdog dir is forgotten" || fail "forget: $(cat "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv")"
mkdir -p "$WD13/ctx.1/a-665"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-665/out.s2"
runrep "c-001"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: the S2 kind=limit of a dead a- id holds nothing" || fail "dead S2: $out"
runrep "c-001 a-665"
out="$(agyout)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-3846 control: the S2 of a live id holds" || fail "live S2: $out"
mkdir -p "$T/pc/spool/dispatch/vendor-probe"; touch -d '1 hour ago' "$WD13/ctx.1/a-665/out.s2"
touch "$T/pc/spool/dispatch/vendor-probe/agy.ok"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-3846: an agy probe that answered after the S2 drops it" || fail "probe S2: $out"
touch -d '2 hours ago' "$T/pc/spool/dispatch/vendor-probe/agy.ok"
out="$(agyout)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-3846 control: a probe older than the S2 drops nothing" || fail "old probe: $out"
rm -rf "$WD13" "$AR" "$T/pc/spool/dispatch/vendor-probe"

# 13b2b. SPL-6891: agy's cached quota probe holds too. On 2026-11-30 a-614 and
# a-902 stopped at once on "Individual quota reached"; each was closed, which
# dropped the only live record, while agy-quota.tsv (the fallback lib's
# reading) still said gemini-weekly 0.000000 until 12-03. The probe is read
# from its file only, and nothing is re-probed. The fallback lib's own rule
# wins: a listed model with room = agy is in. SPL-7619: a 0 holds until its
# reset whatever the file's age (a-202 12-09, a-620 12-10: the reading was
# past cache_s, sat's agy read in, the fall-over placed both into it).
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
sed 's/enabled: true/enabled: false/' "$T/agyfb.yaml" >"$T/agyfb-off.yaml"
# SPL-8032: the readings carry the fixture account (SPL-7759 reuses a cached
# reading only under the account it was read under), whoever runs the suite:
# agy's account comes from a fixture home, never the runner's own agy login,
# and a cache miss reads nothing live.
AGH="$T/agyhome13b2b"; mkdir -p "$AGH/.gemini/antigravity-cli/log"
echo 'applyAuthResult: email=fixture@example.com' >"$AGH/.gemini/antigravity-cli/log/cli-20261201_000000.log"
AGA="$(printf '%s' fixture@example.com | sha256sum | cut -c1-8)"
printf 'claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n' >"$VP/agy-models.tsv"; echo "$AGA" >"$VP/agy-models.tsv.account"
agyq() { on pc 'spl_spawn_place_agy_out' SPOOL_AGY_FALLBACK_CNF="${1:-$T/agyfb.yaml}" SPOOL_AGENT_HOME="$AGH" SPOOL_AGY_QUOTA_CMD=false SPOOL_AGY_MODELS_CMD=false 2>&1; }
quota() { printf 'gemini-weekly\t%s\t%s\ngemini-5h\t0.900000\t-\n3p-weekly\t%s\t2026-12-06T09:30:19Z\n3p-5h\t1.000000\t-\n' "$1" "$2" "${3:-0.000000}" >"$VP/agy-quota.tsv"; echo "$AGA" >"$VP/agy-quota.tsv.account"; }
RS="$(date -u -d '+3 hours' +%FT%TZ)"
quota 0.000000 "$RS"
out="$(agyq)"
grep -qF "agy is out of quota until $RS (quota probe gemini-weekly 0.000000 until $RS, read 0m ago)" <<<"$out" &&
  pass "SPL-6891 RED CONTROL: probe gemini-weekly 0 + a reset ahead, no live lane: agy out, the source named (FAILs before: nothing)" || fail "probe out: $out"
quota 0.000000 "$(date -u -d '-1 hour' +%FT%TZ)"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: probe 0 with its reset past: agy in" || fail "probe past: $out"
quota 0.000000 "$RS"; touch -d '10 minutes ago' "$VP/agy-quota.tsv"
out="$(agyq)"; m="$(stat -c %Y "$VP/agy-quota.tsv")"
grep -qF "agy is out of quota until $RS (quota probe gemini-weekly 0.000000 until $RS, read 10m ago)" <<<"$out" && [[ "$m" -lt "$(( $(date +%s) - 500 ))" ]] &&
  pass "SPL-7619 RED CONTROL: a probe older than cache_s with gemini-weekly 0 and its reset ahead still holds agy out, and is not re-probed (FAILs before: nothing, agy in)" || fail "probe stale: $out (mtime $m)"
quota 0.000000 "$RS" 0.500000; touch -d '10 minutes ago' "$VP/agy-quota.tsv" "$VP/agy-models.tsv"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-7619: the same stale reading whose 3p pool has room: the launch switches, agy in" || fail "probe stale fallback: $out"
touch "$VP/agy-models.tsv"
quota 0.000000 "$RS" 0.500000
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: fallback on and claude-sonnet-5-5-high's 3p pool has room: the launch switches, agy in" || fail "probe fallback: $out"
echo deadbeef >"$VP/agy-quota.tsv.account"
out="$(agyq)"
grep -qF "(quota probe gemini-weekly 0.000000 until $RS" <<<"$out" &&
  pass "SPL-8032 control: the same reading cached under another account is not reused (SPL-7759): no fallback, agy out" || fail "probe other account: $out"
echo "$AGA" >"$VP/agy-quota.tsv.account"
out="$(agyq "$T/agyfb-off.yaml")"
grep -qF "(quota probe gemini-weekly 0.000000 until $RS" <<<"$out" && pass "SPL-6891 control: the same reading with the fallback switched off: agy out" || fail "probe fb off: $out"
quota 0.000000 "$RS"; touch -d '1 minute ago' "$VP/agy-quota.tsv"; touch "$VP/agy.ok"
out="$(agyq)"
[[ -z "$out" ]] && pass "SPL-6891: an agy probe that answered after the reading drops it" || fail "probe agy.ok: $out"
rm -rf "$VP" "$AGH" "$T/agyfb.yaml" "$T/agyfb-off.yaml"

# 13b2b1. SPL-8126: a probe with no Gemini bucket proves nothing, so a closed
# lane's banner holds. On 2026-12-15 one box's agy-quota.tsv read one line,
# "gemini-weekly 0.063371 2026-12-22T13:53:08Z" (no gemini-5h), a-679 and
# a-681 stopped at their seed on "Individual quota reached, Resets in 160h"
# and were closed at 21:16Z: the live-only rule (SPL-3846) dropped both
# banners, the probe hold needs a 0, and nothing held agy on that box.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.3/a-679"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 160h.\n' >"$WD13/ctx.3/a-679/pane"
printf 'gemini-weekly\t0.063371\t%s\n' "$(date -u -d '+160 hours' +%FT%TZ)" >"$VP/agy-quota.tsv"
runrep "c-001 a-900"
out="$(agyout)"
grep -qE "^agy is out of quota until 20[0-9-]*T[0-9:]*Z \(a-679 banner, Resets in 160h, a closed lane, and the quota probe reads no gemini-5h bucket, read 0m ago\)$" <<<"$out" &&
  pass "SPL-8126 RED CONTROL: a closed lane's banner 'Resets in 160h' + a probe with no gemini-5h bucket: agy out, the source named (FAILs before: nothing, agy in)" || fail "no-bucket probe + closed banner: $out"
printf 'gemini-weekly\t0.063371\t-\ngemini-5h\t0.900000\t-\n' >"$VP/agy-quota.tsv"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: the same closed banner + a probe with both Gemini buckets: nothing held (SPL-3846 stands)" || fail "full probe + closed banner: $out"
printf '3p-weekly\t1.000000\t-\n3p-5h\t1.000000\t-\n' >"$VP/agy-quota.tsv"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
grep -qF "a closed lane, and the quota probe reads no gemini-weekly / gemini-5h bucket" <<<"$out" &&
  pass "SPL-8126: a probe with only the 3p pool: the closed banner holds, both missing buckets named" || fail "3p-only probe: $out"
rm -f "$VP/agy-quota.tsv" "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: no probe file at all: the closed banner holds nothing (SPL-3846 stands)" || fail "no probe + closed banner: $out"
printf 'gemini-weekly\t0.063371\t-\n' >"$VP/agy-quota.tsv"; touch -d '1 minute ago' "$VP/agy-quota.tsv"; touch "$VP/agy.ok"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: agy.ok newer than the no-bucket probe and the banner: nothing held" || fail "agy.ok after: $out"
rm -f "$VP/agy.ok" "$VP/agy-limit-seen.tsv"; touch "$VP/agy-quota.tsv"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 1h0m0s.\n' >"$WD13/ctx.3/a-679/pane"; touch -d '2 hours ago' "$WD13/ctx.3/a-679/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-8126 control: a closed banner past its reset + a no-bucket probe: nothing held" || fail "past closed banner: $out"
rm -rf "$WD13" "$AR" "$VP"

# 13b2b2. SPL-7769: the fallback lib's fresh quota read writes agy.ok. On
# 2026-12-11 agy's login was renewed at 20:43Z and agy-quota-read.py answered
# gemini-weekly 1.000 at 20:46Z, while a-449's old banner, judged S2
# kind=limit since 20:35Z, refused every agy restart until 02:35Z: the placer
# drops a record not newer than agy.ok, but nothing wrote agy.ok.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-665"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: true\n        weekly_min: 0.05\n        five_hour_min: 0.05\n        alt_min: 0.10\n        models: [claude-sonnet-5-5-high]\n        kinds: [simple_coding]\n        cache_s: 300\n' >"$T/agyfb.yaml"
printf '#!/usr/bin/env bash\ncat -- "$AGYQ_OUT"\n' >"$T/bin/agyq"; chmod +x "$T/bin/agyq"
agyread() {  # WEEKLY 5H [CMD]: one fresh read through the lib, its cache dropped first
  printf 'gemini-weekly\t%s\t-\ngemini-5h\t%s\t-\n3p-weekly\t0.000000\t-\n3p-5h\t0.000000\t-\n' "$1" "$2" >"$T/agyq.out"
  rm -f "$VP/agy-quota.tsv"
  on pc 'source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh"; spool_agy_quota >/dev/null' \
    SPOOL_AGY_FALLBACK_CNF="$T/agyfb.yaml" SPOOL_AGY_PROBE_DIR="$VP" SPOOL_AGY_QUOTA_CMD="${3:-$T/bin/agyq}" AGYQ_OUT="$T/agyq.out" >/dev/null 2>&1
}
runrep "c-001 a-665"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-665/out.s2"; touch -d '1 hour ago' "$WD13/ctx.1/a-665/out.s2"
out="$(agyq)"
grep -q "(a-665 S2 kind=limit" <<<"$out" && pass "SPL-7769 control: a stale S2 on a live a- lane, no probe yet: agy out" || fail "stale S2 before: $out"
agyread 0.000000 0.000000
[[ ! -e "$VP/agy.ok" ]] && grep -q "(a-665 S2 kind=limit" <<<"$(agyq)" &&
  pass "SPL-7769: a read with every bucket at 0 writes no agy.ok, the S2 still holds" || fail "zero read: $(ls "$VP")"
agyread 1.000000 0.000000
[[ ! -e "$VP/agy.ok" ]] && pass "SPL-7769: gemini-weekly 1 but gemini-5h 0 writes no agy.ok (it would drop that reading)" || fail "half read: $(ls "$VP")"
agyread 1.000000 1.000000 false
[[ ! -e "$VP/agy.ok" ]] && grep -q "(a-665 S2 kind=limit" <<<"$(agyq)" &&
  pass "SPL-7769: a failed read writes no agy.ok, the S2 still holds" || fail "failed read: $(ls "$VP")"
agyread 1.000000 1.000000
out="$(agyq)"
[[ -e "$VP/agy.ok" && -z "$out" ]] &&
  pass "SPL-7769 RED CONTROL: a stale S2, then a read with Gemini at 1: agy.ok written, the S2 dropped, agy in (FAILs before: no writer, out for 6 h)" || fail "good read: $out | $(ls "$VP")"
touch -d '2 minutes ago' "$VP/agy.ok"
rm -rf "$WD13/ctx.1/a-665"; agyq >/dev/null; mkdir -p "$WD13/ctx.1/a-666"; runrep "c-001 a-666"
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-666/out.s2"
out="$(agyq)"
grep -q "(a-666 S2 kind=limit" <<<"$out" && pass "SPL-7769 control: a limit first seen after the good read still holds" || fail "new S2 after ok: $out"
rm -rf "$WD13" "$AR" "$VP" "$T/agyfb.yaml" "$T/agyq.out" "$T/bin/agyq"

# 13b2c. SPL-7241: the S2 verdict's 6 h window is the fallback when no reset is
# known. On 2026-12-03 agy's banner and its quota probe both said ~22:44Z, and
# the S2 window held every agy row until 04:3xZ; each new a- lane's verdict
# restarted the 6 h (22:06Z "until 04:01Z (a-430 S2)", 22:3xZ "until 04:34Z
# (a-438 S2)"). An exact reset bounds the hold; the verdict's first sighting is
# the box's, not the lane's.
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-701" "$WD13/ctx.3/a-701"
until_in() { local u; u="$(sed -nE 's/^agy is out of quota until ([0-9TZ:-]+) .*/\1/p' <<<"$1")"; [[ -n "$u" ]] || return 1; u="$(date -u -d "$u" +%s)" || return 1; (( u - $(date +%s) >= $2 - 120 && u - $(date +%s) <= $2 + 120 )); }
banner() { printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in %s.\n' "$2" >"$WD13/ctx.3/$1/pane"; }
echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-701/out.s2"
banner a-701 13m
out="$(agyout)"
until_in "$out" 780 && grep -q "(a-701 banner, Resets in 13m" <<<"$out" &&
  pass "SPL-7241 RED CONTROL: S2 + a banner 'Resets in 13m': until now+13m, not now+6h (FAILs before: the S2 window wins)" || fail "S2 + banner: $out"
touch -d '1 hour ago' "$WD13/ctx.3/a-701/pane" "$WD13/ctx.1/a-701/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-7241: S2 + a banner, both first seen 1 h ago, the reset past: agy in (it came back at the reset)" || fail "S2 + past banner: $out"
# R7 W1 (c-720@sat C1b/C1): a verdict first seen AFTER the banner's reset is a
# new limit; the stale banner must not make agy "in".
touch "$WD13/ctx.1/a-701/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-701 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL (R7 W1 C1b): a fresh S2 + a banner whose reset passed before it: the S2 window holds (FAILs before: agy in)" || fail "fresh S2 + stale banner: $out"
rm -rf "$WD13/ctx.1/a-701"; mkdir -p "$WD13/ctx.1/a-702"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-702/out.s2"; rm -f "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-702 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL (R7 W1 C1): a fresh S2 on a-702 + a stale banner on a-701: the S2 window holds (FAILs before: agy in)" || fail "fresh S2 a-702 + stale banner a-701: $out"
rm -rf "$WD13/ctx.3" "$WD13/ctx.1/a-702"; mkdir -p "$WD13/ctx.1/a-701"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-701/out.s2"
rm -f "$VP/agy-limit-seen.tsv"
printf 'env:\n  box:\n    agent_split:\n      agy_fallback:\n        enabled: false\n        cache_s: 300\n' >"$T/agyfb-off.yaml"
quota 0.000000 "$(date -u -d '+20 minutes' +%FT%TZ)"
out="$(agyq "$T/agyfb-off.yaml")"
until_in "$out" 1200 && grep -q "(quota probe gemini-weekly 0.000000" <<<"$out" &&
  pass "SPL-7241: S2 + a quota probe naming a reset in 20 min: until that reset" || fail "S2 + probe: $out"
rm -f "$VP/agy-quota.tsv" "$VP/agy-limit-seen.tsv"
out="$(agyout)"
until_in "$out" 21600 && grep -q "(a-701 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 control: the S2 verdict alone holds 6 h, as before (SPL-3846 / SPL-4965)" || fail "S2 alone: $out"
sed -i "s/^\(agy S2\t\).*/\1$(( $(date +%s) - 1800 ))/" "$VP/agy-limit-seen.tsv"
rm -rf "$WD13/ctx.1/a-701"; mkdir -p "$WD13/ctx.1/a-702"; echo 'HIT S2 kind=limit pane: quota' >"$WD13/ctx.1/a-702/out.s2"
out="$(agyout)"
until_in "$out" 19800 && grep -q "(a-702 S2 kind=limit" <<<"$out" &&
  pass "SPL-7241 RED CONTROL: the verdict moves from a-701 (t0 = 30 min ago) to a-702: until t0+6h, not t0+6h30m (FAILs before: a new key per lane)" || fail "S2 moved: $out"
rm -rf "$WD13/ctx.1"; mkdir -p "$WD13/ctx.3/a-701"; rm -f "$VP/agy-limit-seen.tsv"
banner a-701 10m; touch -d '1 hour ago' "$WD13/ctx.3/a-701/pane"
out="$(agyout)"
[[ -z "$out" ]] && pass "SPL-7241 control: a banner past its reset and no S2: agy in" || fail "past banner alone: $out"
rm -rf "$WD13" "$VP" "$T/agyfb-off.yaml"

# 13b3. SPL-3998: a limit on the OTHER box holds too. On 2026-10-28 00:40Z the
# main box's watchdog sent its S2 kind=limit blockers for a-958 and a-960;
# sat's agy_out printed nothing and sat launched a-963 there 5 min later. The
# record here is that blocker, relayed into the orchestrator's inbox and
# archived by its ack; the lane is live when the lane map's load lists it in
# that box's busy_ids (its BOX-0 row, src box).
WDM="$T/pc/spool/c-001/archive"; mkdir -p "$WDM" "$T/pc/spool/dispatch/vendor-probe"
wdmsg() {  # ID BOX RESET-EPOCH TS-EPOCH
  jq -n --arg b "WATCHDOG (093 S2 kind=limit): $1 is on its usage limit until $(date -u -d "@$3" +%FT%TZ): pane: Individual quota reached, Resets in 155h41m53s.. Harness agy, OS user <HARNESS_USER>, box $2, pane %1389. No restart: a restart hits the same limit." \
    --arg ts "$(date -u -d "@$4" +%FT%TZ)" '{v: 1, msg_id: "330da055-6a5e-48a2-b6da-6b6414f73e1a", from: "c-001@\($b | capture("box (?<x>[a-z-]+),").x)", to: "c-001", kind: "blocker", task_id: "wd-x", ts: $ts, body: $b, files: []}' \
    >"$WDM/$(date -u -d "@$4" +%Y%m%dT%H%M%SZ)--c-001@$2--watchdog-093-s2-kind-limit-$1-330da055.json"
}
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${LOAD_JSON:-}"\n' >"$T/bin/load"; chmod +x "$T/bin/load"
load() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":%s,"src":"%s"}]}' "$1" "${2:-box}"; }
agyr() { on pc 'spl_asks_init; spl_spawn_place_agy_all_out' SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$1" 2>&1; }
NOW=$(date +%s)
wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
out="$(agyr "$(load '["a-958","c-394"]')")"
[[ -z "$out" ]] && pass "SPL-5078: the other box's limit blocker alone is not out everywhere: this box is in" || fail "remote only: $out"
WDB="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDB"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDB/pane"
out="$(agyr "$(load '["a-958"]')")"
grep -q "^agy is out of quota until .*(a-860 banner.*; agy on sat is at its quota limit until $(date -u -d "@$(( NOW + 155 * 3600 ))" +%FT%TZ) (a-958@sat S2 kind=limit" <<<"$out" &&
  pass "SPL-3998/SPL-5078: both boxes out: out everywhere, each box's why named" || fail "both out: $out"
out="$(agyr "$(load '["c-394"]')")"
grep -q "agy on sat is at its quota limit until .*blocker 330da055, sent [0-9]*m ago by a closed lane)" <<<"$out" &&
  pass "SPL-7232: this box out, the other box's only blocker from a lane closed but sent 1 min ago: out everywhere (FAILs before: nothing)" || fail "fresh dead lane: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 7 * 3600 ))
out="$(agyr "$(load '["c-394"]')")"
[[ -z "$out" ]] && pass "SPL-5078: this box out, the other box's only blocker from a dead lane, 7 h old: that box is in, not out everywhere" || fail "dead lane: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
out="$(agyr "$(load '["c-394"]' rows)")"
grep -q "agy on sat is at its quota limit until" <<<"$out" && pass "SPL-5078 control: rows only = liveness unknown: the blocker counts, out everywhere" || fail "rows only: $out"
out="$(agyr "")"
grep -q "agy on sat is at its quota limit until" <<<"$out" && pass "SPL-5078 control: no lane map = liveness unknown: the blocker counts, out everywhere" || fail "no load: $out"
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW - 60 )) $(( NOW - 600 ))
out="$(agyr "$(load '["a-958"]')")"
[[ -z "$out" ]] && pass "SPL-5078 control: this box out, the other box's blocker past its reset: the other box is in" || fail "remote past: $out"
rm -rf "$WDM" "$T/pc/spool/dispatch/vendor-probe" "$T/pc/spool/dispatch/wd/ctx.3"

# 13b4. SPL-4020: the agy row's TARGET box. On 2026-10-28 08:10Z sat's placer
# launched ask 0224b02b as a-097 onto the main box, whose agy seats had all
# shown "Individual quota reached" (reset 11-03) and been closed: the
# SPL-3998 hold reads live lanes only, so nothing held, and the box pick took
# the main box. Here the pick names sat, sat's blocker is for a live a-958: a
# closed lane's blocker no longer counts (SPL-5078, 13b3).
B1=bbbb0041-0000-4000-8000-000000000041; B2=bbbb0042-0000-4000-8000-000000000042
mkdir -p "$WDM"; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
RESET13=$(date -u -d "@$(( NOW + 155 * 3600 ))" +%FT%TZ)
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-target.md\n%s\n' "$ES" >"$T/briefs/agy-target.md"
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
DESK_FULL="BOX box-desk  load5 28.8  cpus 16  180%  full  band 50..85 (box)"
agyp() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["a-958","c-394"]')" "$@" 2>&1; }
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL")"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" && ! -e "$T/pc/spool/asks/.place.last" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 (a-958@sat S2 kind=limit, its watchdog's blocker 330da055), and box box-desk at 180% is past its overflow mark" <<<"$out" &&
  [[ "$(grep "^$B1"$'\t' "$T/pc/spool/asks/.place.wait" | cut -f3)" == "agy on sat is at its quota limit until $RESET13 "* ]] &&
  pass "13b4. SPL-4020: the pick names sat, sat's agy on its limit (lane live), this box full: HOLD, queued, the reset in .place.wait" ||
  fail "13b4. target out, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
out="$(agyp "PICK=sat reason=below its low mark" LAUNCH_ID=a-541)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-541@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  grep -q "INFO ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 .*: it launches on box-desk" <<<"$out" &&
  ! grep -q "^$B1"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "13b4. SPL-4020: the pick names sat, sat's agy on its limit, this box has room: launched on this box (SPAWN_BOX=box-desk), not on sat" ||
  fail "13b4. target out, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
put "$B2" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy pinned to sat"
on pc do_spl_spawn_enqueue ASK_ID="$B2" SPAWN_CLASS=bug SPAWN_PLACE=agy:hand-sat-agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=box-desk reason=below its low mark")"
[[ "$(jq -r .state <<<"$(hubrow "$B2")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B2:0:8}: agy on sat is at its quota limit until $RESET13 .*, and the row is pinned there" <<<"$out" &&
  pass "13b4. SPL-4020: a row pinned to sat while sat's agy is on its limit: HOLD, not launched there" ||
  fail "13b4. pinned out: $out | $(hubrow "$B2") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B2" --by c-001@box-desk --reason "placed: a-599@sat" >/dev/null
B1=bbbb0043-0000-4000-8000-000000000043
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target 2"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-542)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-542@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  pass "13b4. control: the pick names this box (agy in): launched there, the box judged is its SPAWN_BOX" ||
  fail "13b4. control target in: $out | $(cat "$T/launch.log")"
# SPL-5208 (R7 W3 on SPL-5078): sat's blocker is from a CLOSED lane (a-958 not
# in sat's busy_ids). It holds no box (W1), but the login it measured may still
# be on its limit, so a row the pick sends to sat still goes to a box with no
# blocker when one is in and has room (SPL-4020, the a-097 case).
agyc() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["c-394"]')" "$@" 2>&1; }
# SPL-7232: on 2026-12-03 the main box's agy was out until 12-09, but every
# agy lane started there stopped at once on the limit and closed, so each
# blocker came from a closed lane, the box read steer, and sat's placer kept
# starting agy there (a-501, a-504, a-508, a-466, then a-598 .. a-695). A
# closed lane's blocker sent within LANE_MIX_LIMIT_FRESH counts as live: the
# pick names sat, this box full -> HOLD; pinned to sat -> HOLD; this box in
# with room -> launched here. RED before the fix: the first two launch on sat.
B1=bbbb0048-0000-4000-8000-000000000048
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target fresh closed full"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL" LAUNCH_ID=a-547)"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 (a-958@sat S2 kind=limit, its watchdog's blocker 330da055, sent [0-9]*m ago by a closed lane), and box box-desk at 180% is past its overflow mark" <<<"$out" &&
  pass "13b4. SPL-7232: the pick names sat, sat's blocker from a lane closed 1 min ago, this box full: HOLD, not launched on sat" ||
  fail "13b4. fresh closed blocker, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B1" --by c-001@box-desk --reason "next case" >/dev/null
B1=bbbb0049-0000-4000-8000-000000000049
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy pinned to sat fresh closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:hand-sat-agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-548)"
[[ "$(jq -r .state <<<"$(hubrow "$B1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${B1:0:8}: agy on sat is at its quota limit until $RESET13 .*sent [0-9]*m ago by a closed lane), and the row is pinned there" <<<"$out" &&
  pass "13b4. SPL-7232: a row pinned to sat, sat's blocker from a lane closed 1 min ago: HOLD, not launched there" ||
  fail "13b4. fresh closed blocker, pinned: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$B1" --by c-001@box-desk --reason "next case" >/dev/null
B1=bbbb004a-0000-4000-8000-00000000004a
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target fresh closed free"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" LAUNCH_ID=a-549)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-549@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  pass "13b4. SPL-7232 control: sat's fresh closed blocker, this box in with room: launched on this box" ||
  fail "13b4. fresh closed blocker, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
# SPL-5208's own cases: the closed lane's blocker is 7 h old (past
# LANE_MIX_LIMIT_FRESH), so it only steers.
rm -f "$WDM"/*; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 7 * 3600 ))
B1=bbbb0045-0000-4000-8000-000000000045
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" LAUNCH_ID=a-544)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-544@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=box-desk" "$T/launch.log" &&
  grep -q "INFO ask ${B1:0:8}: agy on sat .*a closed lane's blocker.*: it launches on box-desk" <<<"$out" &&
  pass "13b4. SPL-5208: the pick names sat, sat's blocker from a closed lane, this box in with room: launched on this box, not on sat" ||
  fail "13b4. closed blocker, here free: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
B1=bbbb0046-0000-4000-8000-000000000046
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target closed full"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=sat reason=below its low mark" "PICK_BOXES=$DESK_FULL" LAUNCH_ID=a-545)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-545@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=sat" "$T/launch.log" &&
  ! grep -q "INFO hold: ask ${B1:0:8}" <<<"$out" &&
  pass "13b4. SPL-5208 (W1 kept): sat's blocker from a closed lane, this box full: not held, launched on sat" ||
  fail "13b4. closed blocker, here full: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
WDH="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDH"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDH/pane"
B1=bbbb0047-0000-4000-8000-000000000047
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy every box out closed"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyc "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-546)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-546@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target SPAWN_BOX=sat" "$T/launch.log" &&
  ! grep -q "INFO hold: ask ${B1:0:8}" <<<"$out" &&
  pass "13b4. SPL-5208 (W1 kept): this box out, sat only on a closed lane's blocker: not held, launched on sat" ||
  fail "13b4. every box out, closed only: $out | $(hubrow "$B1") | $(cat "$T/launch.log")"
rm -rf "$T/pc/spool/dispatch/wd/ctx.3" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"
rm -f "$WDM"/*
B1=bbbb0044-0000-4000-8000-000000000044
put "$B1" c-002@box-desk dispatch-placer-agy-out-target-box "SPAWN REQUEST agy target 3"
on pc do_spl_spawn_enqueue ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-target >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(agyp "PICK=sat reason=below its low mark" LAUNCH_ID=a-543)"
[[ "$(jq -r .reason <<<"$(hubrow "$B1")")" == "placed: a-543@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-target.md agy-target" "$T/launch.log" &&
  pass "13b4. control: no blocker on any box: launched as before, no SPAWN_BOX (spawn-window picks)" ||
  fail "13b4. control no blocker: $out | $(cat "$T/launch.log")"
rm -rf "$WDM"

# 13b5. SPL-5078: an agy hold names its box. On 2026-11-04 every agy row waited
# on a banner of one box while agy answered on the other; on 2026-11-06 one box
# lost the agy program and its login, and a launch there would fail and retry.
loadc() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":["a-958"],"clis":%s,"src":"box"}]}' "$1"; }
C1=bbbb0051-0000-4000-8000-000000000051
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-box.md\n%s\n' "$ES" >"$T/briefs/agy-box.md"
agyb() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" "$@" 2>&1; }
newc() { HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$C1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1; C1="bbbb00$1-0000-4000-8000-0000000000$1"; put "$C1" c-002@box-desk dispatch-placer-agy-box "SPAWN REQUEST agy box $1"; on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-box >/dev/null 2>&1; rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; }
newc 52
WDC="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDC"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDC/pane"
out="$(agyb LOAD_JSON="$(loadc '["claude","agy"]')" "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-551)"
[[ "$(jq -r .reason <<<"$(hubrow "$C1")")" == "placed: a-551@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-box.md agy-box SPAWN_BOX=sat" "$T/launch.log" &&
  pass "13b5. SPL-5078: this box out of quota, the other box in: the row launches on the other box" ||
  fail "13b5. out here, in there: $out | $(hubrow "$C1") | $(cat "$T/launch.log")"
newc 53
mkdir -p "$WDM"; wdmsg a-958 sat $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
out="$(agyb LOAD_JSON="$(loadc '["claude","agy"]')" "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-552)"
[[ "$(jq -r .state <<<"$(hubrow "$C1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${C1:0:8}: placed as agy, and agy is out of quota until .*; agy on sat is at its quota limit until" <<<"$out" &&
  pass "13b5. SPL-5078: both boxes out: the row waits, no launch, each box named" ||
  fail "13b5. both out: $out | $(hubrow "$C1") | $(cat "$T/launch.log")"
rm -rf "$WDM" "$T/pc/spool/dispatch/wd/ctx.3"
out="$(agyb LOAD_JSON="" SPOOL_VENDOR_CLIS_CMD="echo claude,grok" "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-553)"
[[ "$(jq -r .state <<<"$(hubrow "$C1")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO hold: ask ${C1:0:8}: placed as agy, and the agy program or its login is missing on box-desk" <<<"$out" &&
  grep -q "^$C1"$'\t'".*the agy program or its login is missing on box-desk" "$T/pc/spool/asks/.place.wait" &&
  pass "13b5. SPL-5078: agy program or login missing on the only box, no banner: the row waits, no launch, the hold line says so" ||
  fail "13b5. missing here: $out | $(hubrow "$C1") | $(cat "$T/launch.log")"
out="$(agyb LOAD_JSON="$(loadc '["claude","grok"]')" "PICK=sat reason=below its low mark" LAUNCH_ID=a-554)"
[[ "$(jq -r .reason <<<"$(hubrow "$C1")")" == "placed: a-554@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-box.md agy-box SPAWN_BOX=box-desk" "$T/launch.log" &&
  ! grep -q "^$C1"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "13b5. SPL-5078: the target measured without agy: the row launches on the box that has it, its wait line gone" ||
  fail "13b5. missing there: $out | $(hubrow "$C1") | $(cat "$T/launch.log")"
newc 55
out="$(agyb LOAD_JSON="$(loadc '["claude","agy"]')" "PICK=sat reason=below its low mark" LAUNCH_ID=a-555)"
[[ "$(jq -r .reason <<<"$(hubrow "$C1")")" == "placed: a-555@box-desk" ]] &&
  grep -qx "agy auto $T $T/briefs/agy-box.md agy-box" "$T/launch.log" &&
  pass "13b5. SPL-5078 control: no banner, agy measured on every box: placed as before" ||
  fail "13b5. all in: $out | $(cat "$T/launch.log")"
# SPL-5143, R7 W4: the box of this row comes from the agy box hold, not its slug
newc 56
rm -f "$T/pc/spool/asks/.place.dark"; mkdir -p "$WDC"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDC/pane"
for n in 1 2 3; do agyb SPAWN_PLACE_DARK_RETRY_MIN=30 LAUNCH_DARK_SLUG=agy-box LOAD_JSON="$(loadc '["claude","agy"]')" "PICK=box-desk reason=below its low mark" >/dev/null; done
[[ "$(grep -c ' agy-box SPAWN_BOX=sat$' "$T/launch.log")" == 1 && "$(jq -r .state <<<"$(hubrow "$C1")")" == queued ]] &&
  pass "12e. a silent box named by the agy box hold is tried once per window too" ||
  fail "12e. agy box: $(cat "$T/launch.log")"
rm -rf "$T/pc/spool/asks/.place.dark" "$T/pc/spool/dispatch/wd/ctx.3"
# W2: no row placed as agy or mistral = no lane map this tick, by count.
printf '#!/usr/bin/env bash\necho x >>"$LOAD_COUNT"\nprintf "%%s\\n" "${LOAD_JSON:-}"\n' >"$T/bin/loadn"; chmod +x "$T/bin/loadn"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$C1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1
printf 'Kind: simple_coding\nFix a line\n%s\n' "$ES" >"$T/briefs/no-agy.md"
D1=bbbb0061-0000-4000-8000-000000000061
put "$D1" c-002@box-desk dispatch-placer-no-agy "SPAWN REQUEST no agy"
on pc do_spl_spawn_enqueue ASK_ID="$D1" SPAWN_CLASS=bug SPAWN_PLACE=claude:no-agy >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/loadn.count"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/loadn" LOAD_COUNT="$T/loadn.count" LOAD_JSON="" "PICK=box-desk reason=below its low mark" LAUNCH_ID=c-561 2>&1)"
[[ ! -e "$T/loadn.count" && "$(jq -r .reason <<<"$(hubrow "$D1")")" == "placed: c-561@box-desk" ]] &&
  pass "SPL-5078: no row placed as agy or mistral: the row launches and the lane map is not called" ||
  fail "no agy row: count $(wc -l <"$T/loadn.count" 2>/dev/null) | $out | $(hubrow "$D1")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1
D2=bbbb0062-0000-4000-8000-000000000062
put "$D2" c-002@box-desk dispatch-placer-agy-count "SPAWN REQUEST agy count"
on pc do_spl_spawn_enqueue ASK_ID="$D2" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-box >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/loadn.count"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/loadn" LOAD_COUNT="$T/loadn.count" LOAD_JSON="" "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-562 2>&1)"
[[ -s "$T/loadn.count" ]] && pass "SPL-5078 control: a row placed as agy: the lane map is called" || fail "agy row, no lane map: $out | $(hubrow "$D2")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D2" --by c-001@box-desk --reason "next case" >/dev/null 2>&1
# SPL-5208 (R7 W4): the mistral half of the early return. A row placed as
# mistral whose swap is to agy (a Kind: i18n WUI brief, mistral_ui_allowed
# false) is judged by the agy box hold too: this box out, sat in -> it
# launches on sat. The lane-map count alone cannot pin it: the launch's own
# vendor swap (spl_spawn_place_vendor) reads the lane map for such a row.
printf 'Kind: i18n. Translate the hover in csi-spl-wui/src/components/w4.vue\n%s\n' "$ES" >"$T/briefs/w4-hover.md"
D3=bbbb0063-0000-4000-8000-000000000063
put "$D3" c-002@box-desk dispatch-placer-agy-count "SPAWN REQUEST mistral swapped to agy count"
on pc do_spl_spawn_enqueue ASK_ID="$D3" SPAWN_CLASS=bug SPAWN_PLACE=mistral:w4-hover >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last" "$T/loadn.count"; : >"$T/launch.log"
mkdir -p "$WDC"; printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WDC/pane"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/loadn" LOAD_COUNT="$T/loadn.count" LOAD_JSON="$(loadc '["claude","agy"]')" "PICK=box-desk reason=below its low mark" LAUNCH_ID=a-563 2>&1)"
[[ -s "$T/loadn.count" ]] && grep -qx "agy auto $T $T/briefs/w4-hover.md w4-hover SPAWN_BOX=sat" "$T/launch.log" &&
  pass "SPL-5208: a row placed as mistral, swapped to agy, this box out: the agy box hold sends it to sat" || fail "mistral->agy row: $out | $(hubrow "$D3") | $(cat "$T/launch.log")"
rm -rf "$T/pc/spool/dispatch/wd/ctx.3" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D3" --by c-001@box-desk --reason "next case" >/dev/null 2>&1
# The login half of the program-or-login hold, on the real spool_vendor_clis.
clis5078() { env -u SPOOL_VENDOR_CLIS_CMD HOME="$T/agyhome" SPOOL_AGENT_USER=x SPOOL_AGY_AUTH_MARKER=.agy-login AGY_BIN=true bash -c '
  source "'"$PROJ_ROOT"'/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  spool_resolve_bins() { :; }; spool_agent_exec() { bash -c "$1"; }; AGY_BIN=true
  spool_vendor_clis' 2>/dev/null; }
mkdir -p "$T/agyhome"; rm -f "$T/agyhome/.agy-login"
[[ ",$(clis5078)," != *,agy,* ]] && pass "13b5. SPL-5078: agy program but no login marker: agy does not count (so spawn-window and do_spl_box_pick leave the box out)" || fail "13b5. no login: $(clis5078)"
: >"$T/agyhome/.agy-login"
[[ ",$(clis5078)," == *,agy,* ]] && pass "13b5. SPL-5078 control: agy program and its login marker: agy counts" || fail "13b5. login: $(clis5078)"

# 13c. SPL-3024: a row placed directly as agy:<slug> (agy chosen on purpose,
# no swap) HOLDS while agy is out of quota, review or not: launching claude
# would change the vendor someone picked. CONTROL: agy in quota launches it
# as agy.
Q3=bbbb0003-0000-4000-8000-000000000003
mkdir -p "$WD13/ctx.3/a-860"
printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 13h53m38s.\n' >"$WD13/ctx.3/a-860/pane"
printf 'Kind: specs_and_docs\nRewrite csi-spl-doc/doc/md/agy-direct.md\n%s\n' "$ES" >"$T/briefs/agy-direct.md"
put "$Q3" c-002@box-desk dispatch-placer-direct-agy "SPAWN REQUEST agy direct"
on pc do_spl_spawn_enqueue ASK_ID="$Q3" SPAWN_CLASS=bug SPAWN_PLACE=agy:agy-direct >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-514 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q3")")" == queued && ! -s "$T/launch.log" ]] &&
  [[ "$(grep -c "INFO hold: ask ${Q3:0:8}: placed as agy, and agy is out of quota until 20[0-9-]*T[0-9:]*Z (a-860 banner" <<<"$out")" == 1 ]] &&
  grep -q "^${Q3}"$'\t'".*agy is out of quota until" "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3024: agy out + a row placed as agy (not a review): held, queued, not launched, the reset named" || fail "agy direct out: $out | $(cat "$T/launch.log")"
rm -rf "$WD13/ctx.3"
# SPL-3138: agy back in quota but the row not launched this tick (ceiling
# full): its agy WAIT line is gone, and the line of an ask no longer queued
# is pruned. CONTROL: a non-agy reason of a row is kept.
printf 'dead0000-0000-4000-8000-000000000000\t1\twaiting: claude weekly\n' >>"$T/pc/spool/asks/.place.wait"
out="$(on pc do_spl_spawn_place WINDOWS=40 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$Q3")")" == queued && ! -s "$T/launch.log" ]] && grep -q "hold: agent windows 40" <<<"$out" &&
  grep -q "^${Q3}"$'\t'"[0-9]*"$'\t'"no room: agent windows 40 >= the ceiling 40$" "$T/pc/spool/asks/.place.wait" && ! grep -q "agy is out of quota" "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3138: agy back, the row not launched (ceiling): its stale agy WAIT line is dropped (its line is the room hold's since SPL-8402 gap 4)" || fail "stale agy wait: $out | $(cat "$T/pc/spool/asks/.place.wait")"
! grep -q "^dead0000-" "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3138: the WAIT line of an ask no longer queued is pruned" || fail "dead wait line kept: $(cat "$T/pc/spool/asks/.place.wait")"
printf '%s\t1\tagy is out of quota until x\nbbbb0009-0000-4000-8000-000000000009\t1\tpinned to sat: overflow\n' "$Q3" >"$T/wait-keep.tsv"
out="$(on pc 'spl_asks_init; f="$(spool_asks_dir)/.place.wait"; cp "'"$T/wait-keep.tsv"'" "$f"; spl_spawn_place_wait_keep held ""; cat "$f"')"
[[ "$out" == "bbbb0009-0000-4000-8000-000000000009"$'\t1\tpinned to sat: overflow' ]] &&
  pass "SPL-3138 control: a non-agy WAIT reason is kept when the agy lines are dropped" || fail "wait keep: $out"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=a-515 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$Q3")")" == "placed: a-515@box-desk" ]] &&
  grep -q "^agy auto $T $T/briefs/agy-direct.md agy-direct$" "$T/launch.log" && ! grep -q "^${Q3}"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "SPL-3024 control: agy in quota: the row placed as agy launches agy" || fail "agy direct in: $out | $(cat "$T/launch.log")"
rm -rf "$WD13"

# 13d. SPL-3470: the brief is on the box that queued the row ----------------------------
W1=bbbb0011-0000-4000-8000-000000000011; W2=bbbb0012-0000-4000-8000-000000000012; W3=bbbb0013-0000-4000-8000-000000000013
printf 'brief written on sat\n%s\n' "$ES" >"$T/briefs/away-brief.md"
printf 'brief written here\n%s\n' "$ES" >"$T/briefs/here-brief.md"
put "$W1" c-002@sat dispatch-placer-away "SPAWN REQUEST away brief"
on sat do_spl_spawn_enqueue ASK_ID="$W1" SPAWN_CLASS=bug SPAWN_PLACE=claude:away-brief >/dev/null 2>&1
put "$W2" c-002@box-desk dispatch-placer-away "SPAWN REQUEST here brief"
on pc do_spl_spawn_enqueue ASK_ID="$W2" SPAWN_CLASS=bug SPAWN_PLACE=claude:here-brief >/dev/null 2>&1
mv "$T/briefs/away-brief.md" "$T/away-brief.md"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-516 2>&1)"
[[ "$(jq -r .writer_box <<<"$(hubrow "$W1")")" == sat && "$(jq -r .state <<<"$(hubrow "$W1")")" == queued ]] &&
  ! grep -q "place ask ${W1:0:8} now" "$T/send.log" &&
  grep -q "INFO hold: ask ${W1:0:8}: its brief away-brief.md is not under $T/briefs on box-desk: it was queued on sat" <<<"$out" &&
  grep -q "^${W1}"$'\t'".*it was queued on sat" "$T/pc/spool/asks/.place.wait" &&
  pass "13d. SPL-3470: a row queued on sat, its brief not here: held, queued, not handed to the holder, sat named" ||
  fail "13d. away brief: $out | $(hubrow "$W1") | $(sends)"
[[ "$(jq -r .reason <<<"$(hubrow "$W2")")" == "placed: c-516@box-desk" ]] && grep -q "^claude auto $T $T/briefs/here-brief.md here-brief$" "$T/launch.log" &&
  pass "13d. SPL-3470: the held row blocks no other row: the launchable one behind it is placed" || fail "13d. here brief: $out | $(cat "$T/launch.log")"
mv "$T/away-brief.md" "$T/briefs/away-brief.md"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-517 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$W1")")" == "placed: c-517@box-desk" ]] && grep -q "^claude auto $T $T/briefs/away-brief.md away-brief$" "$T/launch.log" &&
  ! grep -q "^${W1}"$'\t' "$T/pc/spool/asks/.place.wait" &&
  pass "13d. SPL-3470: the brief copied here: it launches, its WAIT line is gone" || fail "13d. copied: $out | $(cat "$T/launch.log") | $(cat "$T/pc/spool/asks/.place.wait")"
printf 'brief written here, then lost\n%s\n' "$ES" >"$T/briefs/lost-brief.md"
put "$W3" c-002@box-desk dispatch-placer-away "SPAWN REQUEST lost brief"
on pc do_spl_spawn_enqueue ASK_ID="$W3" SPAWN_CLASS=bug SPAWN_PLACE=claude:lost-brief >/dev/null 2>&1
rm -f "$T/briefs/lost-brief.md" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$W3")")" == acked && ! -s "$T/launch.log" ]] &&
  grep -q "place ask ${W3:0:8} now.*no brief file for lost-brief under $T/briefs" "$T/send.log" &&
  pass "13d. control: the same missing brief on a row queued from this box is handed to the holder, as before" ||
  fail "13d. control: $out | $(hubrow "$W3") | $(sends)"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$W3" --by c-001@box-desk --reason test >/dev/null
rm -f "$T/pc/spool/asks/.place.handed"

# 14. SPL-2429: a human sender's notes go to the dispatch lease holder -------------
H1=c1c1c1c1-0000-4000-8000-000000000001; H2=c2c2c2c2-0000-4000-8000-000000000002; H3=c3c3c3c3-0000-4000-8000-000000000003
put "$H1" HUM-10@sat "$OWNER_TOPIC" "SPAWN REQUEST from the owner"
: >"$T/send.log"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$H1" SPAWN_CLASS=bug 2>&1)"
if grep -qE "^c-001 c-002 note dispatch-c9beaa77 \*\*SPAWN QUEUE, for a human sender:\*\* the request of HUM-10@sat in topic $OWNER_TOPIC is queued, position [0-9]+ of [0-9]+," "$T/send.log" &&
   ! grep -q "WARN" <<<"$out"; then
  pass "human sender: 'queued' goes to the dispatch holder on dispatch-<topic8>, naming HUM-10@sat and the full owner topic"
else fail "human queued: $out | $(sends)"; fi
on pc do_spl_spawn_placed ASK_ID="$H1" PLACED_AS=c-701@sat >/dev/null 2>&1
grep -qE "^c-001 c-002 note dispatch-c9beaa77 \*\*SPAWN QUEUE, for a human sender:\*\* the request of HUM-10@sat in topic $OWNER_TOPIC is placed: c-701@sat\. .*In progress" "$T/send.log" &&
  pass "human sender: 'placed' goes to the dispatch holder with the lane id c-701@sat" || fail "human placed: $(sends)"
[[ -z "$(awk '$2 ~ /^HUM-/' "$T/send.log")" ]] &&
  pass "human sender: nothing was sent to a HUM id" || fail "a note went to a HUM id: $(sends)"
put "$H2" HUM-10 dispatch-5ea2e615-h "SPAWN REQUEST, bare human id"
: >"$T/send.log"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$H2" SPAWN_CLASS=bug SPAWN_SHARE_DISPATCH= 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$H2")")" == queued && ! -s "$T/send.log" ]] &&
  grep -q "WARN the note to human sender HUM-10@box-desk (topic dispatch-5ea2e615-h) was NOT delivered: nobody holds the dispatch lease" <<<"$out" &&
  pass "human sender, no dispatch lease: queued, nothing sent, one WARN" || fail "human no lease: $out | $(sends)"
put "$H3" c-002@sat "$OWNER_TOPIC" "SPAWN REQUEST from an agent"
: >"$T/send.log"
on pc do_spl_spawn_enqueue ASK_ID="$H3" SPAWN_CLASS=bug >/dev/null 2>&1
grep -qE "^c-001 c-002@sat note dispatch-c9beaa77 queued, position [0-9]+ of [0-9]+," "$T/send.log" &&
  pass "control: an agent sender is still told itself, unchanged" || fail "agent sender: $(sends)"
# 15. the coding rule (owner HUM-10, t1 b61851fb, msg 91bf8278) ----------------
C1=e5e5e5e5-0000-4000-8000-000000000001; C2=e6e6e6e6-0000-4000-8000-000000000002
# the rows section 14 left queued would win the band pick: close them first
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf 'Class: refactor. Kind: complex_coding (claude). Split the store.\n%s\n' "$ES" >"$T/briefs/code-x.md"
printf 'Fix the store.\n%s\n' "$ES" >"$T/briefs/nokind-x.md"
printf 'env:\n  box:\n    agent_split:\n      mistral_coding_allowed: true\n' >"$T/coding-on.yaml"
put "$C1" c-002@box-desk dispatch-b61851fb-c "SPAWN REQUEST code"
order='mistral writes no code, kind complex_coding (owner HUM-10 t1 b61851fb msg 91bf8278: mistral does docs and reviews only, no coding)'
out="$(on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=refactor SPAWN_PLACE=mistral:code-x 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$C1")")" == open ]] && grep -qF "FATAL SPAWN_PLACE=mistral:code-x refused: $order; place it as claude:code-x" <<<"$out" &&
  pass "15. enqueue refuses mistral for a brief of Kind: complex_coding, naming the owner order" || fail "15. enqueue code: rc=$rc $out | $(hubrow "$C1")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=refactor SPAWN_PLACE=mistral:docs-x SPAWN_KIND=tests 2>&1)"; rc=$?
[[ $rc -ne 0 ]] && grep -q "refused: mistral writes no code, kind tests " <<<"$out" &&
  pass "15. SPAWN_KIND=tests beats a docs brief: refused" || fail "15. SPAWN_KIND: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=refactor SPAWN_PLACE=mistral:nokind-x 2>&1)"; rc=$?
[[ $rc -ne 0 ]] && grep -q "refused: mistral writes no code, kind unset " <<<"$out" &&
  pass "15. a brief with no Kind: line is coding: refused" || fail "15. no kind: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$C1" SPAWN_CLASS=refactor SPAWN_PLACE=mistral:code-x SPAWN_PLACE_CNF="$T/coding-on.yaml" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$C1")")" == queued ]] &&
  pass "15. control: mistral_coding_allowed true queues the same placement" || fail "15. control enqueue: rc=$rc $out"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-505 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$C1")")" == "placed: c-505@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/code-x.md code-x$" "$T/launch.log" &&
  grep -qF "placed as mistral, launched as claude: $order" <<<"$out" &&
  pass "15. a mistral coding row already queued launches claude" || fail "15. placement: $out | $(cat "$T/launch.log")"
put "$C2" c-002@box-desk dispatch-b61851fb-d "SPAWN REQUEST code 2"
on pc do_spl_spawn_enqueue ASK_ID="$C2" SPAWN_CLASS=refactor SPAWN_PLACE=mistral:code-x SPAWN_PLACE_CNF="$T/coding-on.yaml" >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=m-506 SPAWN_PLACE_CNF="$T/coding-on.yaml" 2>&1)"
grep -q "^mistral auto $T $T/briefs/code-x.md code-x$" "$T/launch.log" &&
  pass "15. control: with mistral_coding_allowed true the placer launches mistral" || fail "15. control placement: $out | $(cat "$T/launch.log")"

# 16. SPL-2508: the brief's epic must be open on the hub ------------------------------
E1=25080001-0000-4000-8000-000000000001; E2=25080002-0000-4000-8000-000000000002; E3=25080003-0000-4000-8000-000000000003
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# the do_spl_issue_status stub: <key>\t<status> rows; gone = the hub's not_found; no row = no answer
cat >"$T/bin/istatus" <<'STUB'
#!/usr/bin/env bash
st="$(awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$EPICS")"
case "$st" in
  "") exit 1 ;;
  gone) echo "FATAL spool issue get as c-002: spool: hub refused: not_found (no such issue)"; exit 1 ;;
  *) printf 'issue-status\t%s\t%s\n' "$1" "$st" ;;
esac
STUB
chmod +x "$T/bin/istatus"
printf 'SPL-7\tgone\nSPL-8\twip\nSPL-9\tdone\n' >"$T/epics.tsv"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-7\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/tokens-tab.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-9\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/done-epic.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/open-epic.md"
printf 'Kind: complex_coding\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-6\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/no-answer.md"
EH=(LI_HUB_STATUS_CMD="$T/bin/istatus" EPICS="$T/epics.tsv")
put "$E1" c-002@box-desk dispatch-c002sat-e "SPAWN REQUEST tokens tab"
out="$(on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$E1" SPAWN_CLASS=feature SPAWN_PLACE=claude:tokens-tab 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$E1")")" == open ]] &&
  grep -qF "FATAL ask not queued: brief $T/briefs/tokens-tab.md names epic SPL-7, but SPL-7 is not a live issue on the hub (archived, deleted or never filed): point its 'Epic:' line at an open epic, or reopen SPL-7 (SPL-2508)" <<<"$out" &&
  pass "16. enqueue: a brief whose epic is archived on the hub is not queued, one FATAL line names the brief, the epic and the fix" ||
  fail "16. archived epic enqueue: rc=$rc $out | $(hubrow "$E1")"
out="$(on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$E1" SPAWN_CLASS=feature SPAWN_PLACE=claude:done-epic 2>&1)"; rc=$?
[[ $rc -ne 0 ]] && grep -qF "names epic SPL-9, but SPL-9 is done on the hub" <<<"$out" &&
  pass "16. enqueue: a done epic is refused the same way" || fail "16. done epic: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$E1" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$E1")")" == queued ]] &&
  pass "16. control: the same ask with an open epic (wip) queues" || fail "16. open epic: rc=$rc $out"
put "$E2" c-002@box-desk dispatch-c002sat-f "SPAWN REQUEST hub down"
out="$(on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$E2" SPAWN_CLASS=feature SPAWN_PLACE=claude:no-answer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$E2")")" == queued ]] &&
  pass "16. control: a hub that does not answer refuses nothing" || fail "16. no answer: rc=$rc $out"
jq --arg a "$E2" '(.[] | select(.ask_id == $a)) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# queued while SPL-8 was open; SPL-8 is archived since (the 2026-10-18 case)
printf 'SPL-7\tgone\nSPL-8\tgone\nSPL-9\tdone\n' >"$T/epics.tsv"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-507 2>&1)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$E1")")" == acked ]] &&
  grep -qF "c-001 c-001 blocker spawn-queue **SPAWN QUEUE: place ask ${E1:0:8} now** - it is next and the box has room" "$T/send.log" &&
  grep -qF "It needs you: brief $T/briefs/open-epic.md names epic SPL-8, but SPL-8 is not a live issue on the hub" "$T/send.log" &&
  pass "16. placer: a queued row whose epic was archived since is handed to the holder with the reason, nothing launched" ||
  fail "16. placer closed epic: $out | $(cat "$T/launch.log") | $(sends) | $(hubrow "$E1")"
put "$E3" c-002@box-desk dispatch-c002sat-g "SPAWN REQUEST open epic"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$E3" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic >/dev/null 2>&1
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-508 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$E3")")" == "placed: c-508@box-desk" ]] && grep -q "^claude auto $T $T/briefs/open-epic.md open-epic$" "$T/launch.log" &&
  pass "16. control: the same brief with its epic open (wip) is launched" || fail "16. placer open epic: $out | $(cat "$T/launch.log") | $(hubrow "$E3")"

# 16c. C93, C94: spec 153 3.20 (SPL-4797; owner HUM-10, t1 f94e07bf msg 33f8eecb, t1
# 0c2d08a2 msg 08ac07da): the placer launches no lane that names no
# discussion or no issue. A row whose ask topic is no hub topic and whose brief
# names none is handed to the holder with "no discussion", nothing launched
# (CONTROL: the same brief on dispatch-<topic8> launches); a brief that lost
# its Epic:/Spec: pair after the enqueue is handed off with "no issue".
# RED on master 022055fe6: both rows were launched. Since SPL-5325 the enqueue
# refuses a brief with no discussion (case 1b), so E10's brief loses its
# Topic: line after the enqueue, as E12's loses its Epic:/Spec: pair.
E10=31700010-0000-4000-8000-000000000010; E11=31700011-0000-4000-8000-000000000011; E12=31700012-0000-4000-8000-000000000012
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
q16c() {  # ASK_ID ASK_TOPIC SLUG [ENV...]: the only queued row
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "$2" "SPAWN REQUEST links"
  on pc do_spl_spawn_enqueue "${EH[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$3" "${@:4}" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
}
printf 'Topic: 7c0de153-0000-4000-8000-000000004797\n' >>"$T/briefs/no-disc.md"
q16c "$E10" dispatch-s169-rows no-disc
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-517 2>&1)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$E10")")" == acked ]] &&
  grep -qF "It needs you: lane refused, no discussion: the ask's topic 'dispatch-s169-rows' names no hub topic and brief $T/briefs/no-disc.md names none (add a 'Topic: <uuid>' line" "$T/send.log" &&
  pass "16c. placer: a row naming no discussion (ask topic dispatch-s169-rows, brief names none) is handed to the holder, nothing launched" ||
  fail "16c. no discussion: $out | $(cat "$T/launch.log") | $(sends) | $(hubrow "$E10")"
q16c "$E11" dispatch-1a2b3c4d no-disc
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-518 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$E11")")" == "placed: c-518@box-desk" ]] && grep -q "^claude auto $T $T/briefs/no-disc.md no-disc$" "$T/launch.log" &&
  pass "16c. control: the same brief on ask topic dispatch-<topic8> is launched" || fail "16c. control: $out | $(cat "$T/launch.log") | $(hubrow "$E11")"
q16c "$E12" dispatch-1a2b3c4d no-disc
printf 'Kind: complex_coding\nReport on task dispatch-1a2b3c4d.\n' >"$T/briefs/no-disc.md"
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-519 2>&1)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$E12")")" == acked ]] &&
  grep -qF "lane refused, no issue: brief $T/briefs/no-disc.md has no 'Issue: <KEY>' line and no 'Epic: SPL-<n>' + 'Spec: <folder>' pair" "$T/send.log" &&
  pass "16c. placer: a brief with no Issue: key and no Epic:/Spec: pair is handed off with 'no issue', nothing launched" ||
  fail "16c. no issue: $out | $(cat "$T/launch.log") | $(sends) | $(hubrow "$E12")"
# 16d. C97 (R7 c-343 W1): what the placer lets through is what the row gets.
# A brief naming its discussion as `Discussion: <uuid>` or `**Topic:** <uuid>`
# launches, and the spawn's row reader (_spawn_lane_topic) reads that same
# uuid; an ask whose discussion is set (topic dispatch-s169-rows) launches with
# SPAWN_LANE_TOPIC=<discussion>. RED before: both brief forms read row=[], and
# the .discussion row launched with SPAWN_LANE_TOPIC unset.
D16=0c2d08a2-b1c1-4bb7-983d-3237203a77ec; n16=13
SC="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh"
for form in "Discussion: $D16" "**Topic:** $D16"; do
  printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n%s\n' "$form" >"$T/briefs/no-disc.md"
  e16="317000${n16}-0000-4000-8000-0000000000${n16}"; n16=$((n16 + 1))
  q16c "$e16" dispatch-s169-rows no-disc
  out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-520 2>&1)"
  row16="$(
    # shellcheck source=../features/spawn-agents/scripts/spawn-core.inc.sh
    . "$SC" 2>/dev/null
    _spawn_lane_topic "$T/briefs/no-disc.md")"
  [[ "$(jq -r .reason <<<"$(hubrow "$e16")")" == "placed: c-520@box-desk" && "$row16" == "$D16" ]] &&
    pass "16d. a brief '$form' passes the placer and the row reads the same topic" ||
    fail "16d. '$form': row=[$row16] $out | $(cat "$T/launch.log") | $(hubrow "$e16")"
done
E15=31700015-0000-4000-8000-000000000015
printf 'Kind: complex_coding\nReport on task dispatch-s169-rows.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\n' >"$T/briefs/no-disc.md"
q16c "$E15" dispatch-s169-rows no-disc ASK_DISCUSSION="$D16"
: >"$T/launch.log.env"
out="$(on pc do_spl_spawn_place "${EH[@]}" LAUNCH_ID=c-521 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$E15")")" == "placed: c-521@box-desk" ]] && grep -qx "no-disc SPAWN_LANE_TOPIC=$D16" "$T/launch.log.env" &&
  pass "16d. an ask whose discussion is set launches with SPAWN_LANE_TOPIC=<discussion>" ||
  fail "16d. .discussion: $out | $(cat "$T/launch.log.env") | $(hubrow "$E15")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 17. SPL-2558: the placer reopens an epic the SPL-1729 close archived ------------------
# The closer on box A reopens only for a brief on A; this row's brief is on the
# placer's box B. The hub's get answers an archived epic with auto_closed
# (SPL-2607), do_spl_issue_status as a 4th field. RED on master: handed off.
E4=25580004-0000-4000-8000-000000000004; E5=25580005-0000-4000-8000-000000000005; E6=25580006-0000-4000-8000-000000000006
cat >"$T/bin/istatus2" <<'STUB'
#!/usr/bin/env bash
row="$(awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 }' "$EPICS")"
[[ -n "$row" ]] || exit 1
printf 'issue-status\t%s\t%s\n' "$1" "${row%$'\t'}"
STUB
chmod +x "$T/bin/istatus2"
EH2=(LI_HUB_STATUS_CMD="$T/bin/istatus2" EPICS="$T/epics.tsv" DESK_CALLS="$T/desk.log")
# the desk: the lease's (spl_lane_issue_desk) and its hub calls, recorded; DESK_FAIL=<op> fails that op
DESK='spl_lane_issue_desk() { echo "desk $*" >>"$DESK_CALLS"; }
spl_desk_issue_run() { echo "$1 $2 $3 ${4:-} ${5:-} ${6:-}" >>"$DESK_CALLS"; [[ "$1" != "${DESK_FAIL:-none}" ]] || { echo "FATAL spool issue $1: hub refused" >&2; return 1; }; }
'
placeq() {  # ASK_ID EPIC_ROW: queue the open-epic brief while SPL-8 is open, then set SPL-8 to EPIC_ROW
  # rows an earlier case left queued or with the holder would be placed first
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "dispatch-c002sat-${1:7:1}" "SPAWN REQUEST reopen"
  printf 'SPL-8\twip\n' >"$T/epics.tsv"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic >/dev/null 2>&1
  printf 'SPL-8\t%s\n' "$2" >"$T/epics.tsv"
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; : >"$T/desk.log"
}
placeq "$E4" $'done\tauto-closed'
out="$(on pc "${DESK}do_spl_spawn_place" "${EH2[@]}" LAUNCH_ID=c-509 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$E4")")" == "placed: c-509@box-desk" ]] && grep -q "^claude auto $T $T/briefs/open-epic.md open-epic$" "$T/launch.log" &&
  grep -qx "desk $T/pc/spool 0" "$T/desk.log" && grep -q '^unarchive --ref SPL-8 ' "$T/desk.log" && grep -q '^update --ref SPL-8 --status wip ' "$T/desk.log" &&
  grep -qF 'comment --ref SPL-8 --body Reopened by do_spl_spawn_place: auto-closed (SPL-1729), head brief open-epic names it' "$T/desk.log" &&
  grep -q 'OK SPL-8 reopened: it was auto-closed and brief open-epic names it' <<<"$out" && ! grep -q 'blocker' "$T/send.log" &&
  pass "17. placer: an epic the SPL-1729 close archived is reopened (unarchive, wip, comment) as the lease's desk, and the row launched" ||
  fail "17. auto-closed reopen: $out | $(cat "$T/launch.log") | $(cat "$T/desk.log") | $(sends) | $(hubrow "$E4")"
placeq "$E5" $'done\tarchived'
out="$(on pc "${DESK}do_spl_spawn_place" "${EH2[@]}" LAUNCH_ID=c-510 2>&1)"
[[ ! -s "$T/launch.log" && ! -s "$T/desk.log" && "$(jq -r .state <<<"$(hubrow "$E5")")" == acked ]] &&
  grep -qF "It needs you: brief $T/briefs/open-epic.md names epic SPL-8, but SPL-8 is done on the hub: point its 'Epic:' line" "$T/send.log" &&
  pass "17. control: the same row with an epic a person closed (archived, not auto_closed) is handed off, no unarchive, nothing launched" ||
  fail "17. human close: $out | $(cat "$T/launch.log") | $(cat "$T/desk.log") | $(sends) | $(hubrow "$E5")"
placeq "$E6" $'done\tauto-closed'
out="$(on pc "${DESK}do_spl_spawn_place" "${EH2[@]}" DESK_FAIL=unarchive LAUNCH_ID=c-511 2>&1)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$E6")")" == acked ]] && ! grep -q '^update ' "$T/desk.log" &&
  grep -qF "names epic SPL-8, but SPL-8 is done on the hub: point its 'Epic:' line at an open epic, or reopen SPL-8 (SPL-2508); reopening it failed: FATAL spool issue unarchive: hub refused" "$T/send.log" &&
  pass "17. a failed reopen hands the row off with the failure, nothing launched" ||
  fail "17. failed reopen: $out | $(cat "$T/launch.log") | $(cat "$T/desk.log") | $(sends) | $(hubrow "$E6")"

# 17b. SPL-3060: the enqueue reopens an auto-closed epic, never refuses it ---------------
# A spec epic is auto-closed (SPL-1729) the moment its spec-writing issue lands,
# before any build row is filed (SPL-3028, SPL-3030 on 2026-10-23); every brief
# naming it was refused at enqueue. RED on master: "FATAL ask not queued".
E7=30600007-0000-4000-8000-000000000007; E8=30600008-0000-4000-8000-000000000008; E9=30600009-0000-4000-8000-000000000009
enq() {  # ASK_ID EPIC_ROW [VAR=..]: enqueue the open-epic brief while SPL-8 is EPIC_ROW
  local a="$1" st="$2"; shift 2
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$a" c-002@box-desk "dispatch-c002sat-${a:7:1}" "SPAWN REQUEST build row"
  printf 'SPL-8\t%s\n' "$st" >"$T/epics.tsv"; : >"$T/desk.log"
  on pc "${DESK}do_spl_spawn_enqueue" "${EH2[@]}" "$@" ASK_ID="$a" SPAWN_CLASS=feature SPAWN_PLACE=claude:open-epic 2>&1
}
out="$(enq "$E7" $'done\tauto-closed')"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$E7")")" == queued ]] && ! grep -q FATAL <<<"$out" &&
  grep -qx "desk $T/pc/spool 0" "$T/desk.log" && grep -q '^unarchive --ref SPL-8 ' "$T/desk.log" && grep -q '^update --ref SPL-8 --status wip ' "$T/desk.log" &&
  grep -qF 'comment --ref SPL-8 --body Reopened by do_spl_spawn_enqueue: auto-closed (SPL-1729), queued brief open-epic names it' "$T/desk.log" &&
  pass "17b. enqueue: an epic the SPL-1729 close archived is reopened (unarchive, wip, comment) as the lease's desk, and the ask queued" ||
  fail "17b. enqueue auto-closed: rc=$rc $out | $(cat "$T/desk.log") | $(hubrow "$E7")"
out="$(enq "$E8" $'done\tarchived')"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$E8")")" == open && ! -s "$T/desk.log" ]] &&
  grep -qF "FATAL ask not queued: brief $T/briefs/open-epic.md names epic SPL-8, but SPL-8 is done on the hub: point its 'Epic:' line" <<<"$out" &&
  pass "17b. control: an epic a person closed (archived, not auto_closed) still refuses the ask, no unarchive" ||
  fail "17b. enqueue human close: rc=$rc $out | $(cat "$T/desk.log") | $(hubrow "$E8")"
out="$(enq "$E9" $'done\tauto-closed' DESK_FAIL=unarchive)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$E9")")" == queued ]] && ! grep -q '^update ' "$T/desk.log" &&
  grep -qF "WARN ask queued with its epic still closed: brief $T/briefs/open-epic.md names epic SPL-8, but SPL-8 is done on the hub" <<<"$out" &&
  grep -qF "reopening it failed: FATAL spool issue unarchive: hub refused; the placer tries the reopen again before it launches" <<<"$out" &&
  pass "17b. a failed reopen at enqueue is one WARN, the ask still queues (the placer retries the reopen)" ||
  fail "17b. enqueue failed reopen: rc=$rc $out | $(cat "$T/desk.log") | $(hubrow "$E9")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 18. spec 143 4.4 (SPL-2790): the brief's category on the request ----------------------
G1=21430001-0000-4000-8000-000000000001; G2=21430002-0000-4000-8000-000000000002; G3=21430003-0000-4000-8000-000000000003
printf 'Kind: complex_coding\nCategory: coding/hard\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-hard.md"
printf 'No kind, no category.\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-none.md"
printf 'Kind: tests\nCategory: coding/no_such_node\nSpec: csi-spl-doc/specs/135-work-process\nEpic: SPL-8\nTopic: 7c0de153-0000-4000-8000-000000003170\n' >"$T/briefs/cat-bad.md"
catq() {  # ASK_ID SLUG LAUNCH_ID: queue SLUG's brief alone, place it
  jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
  put "$1" c-002@box-desk "dispatch-c002sat-${1:7:1}" "SPAWN REQUEST $2"
  printf 'SPL-8\twip\n' >"$T/epics.tsv"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$2" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  on pc do_spl_spawn_place "${EH2[@]}" LAUNCH_ID="$3" 2>&1
}
out="$(catq "$G1" cat-hard c-512)"
r="$(hubrow "$G1")"
[[ "$(jq -r .work_kind <<<"$r")" == complex_coding && "$(jq -r .category_path <<<"$r")" == coding/hard && "$(jq -r .reason <<<"$r")" == "placed: c-512@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/cat-hard.md cat-hard$" "$T/launch.log" && grep -q "work_kind complex_coding, category coding/hard recorded" <<<"$out" &&
  pass "18. placer: the brief's Kind: and Category: are recorded on the request (work_kind complex_coding, category_path coding/hard), then it is launched" ||
  fail "18. category recorded: $out | $r | $(cat "$T/launch.log")"
out="$(catq "$G2" cat-none c-513)"
r="$(hubrow "$G2")"
[[ "$(jq -r 'has("work_kind") or has("category_path")' <<<"$r")" == false && "$(jq -r .reason <<<"$r")" == "placed: c-513@box-desk" ]] &&
  grep -q "^claude auto $T $T/briefs/cat-none.md cat-none$" "$T/launch.log" && ! grep -q "category" <<<"$out" &&
  pass "18. control: a brief with no Kind: and no Category: sends no category op and places exactly as before" ||
  fail "18. no category: $out | $r | $(cat "$T/launch.log")"
out="$(catq "$G3" cat-bad c-514)"
r="$(hubrow "$G3")"
[[ "$(jq -r 'has("category_path")' <<<"$r")" == false && "$(jq -r .reason <<<"$r")" == "placed: c-514@box-desk" ]] &&
  grep -q "WARN ask ${G3:0:8}: its category was not recorded (tests coding/no_such_node): hub refused: unknown_category" <<<"$out" &&
  pass "18. a category the hub refuses (no such node) is one WARN line; the row is still placed" ||
  fail "18. refused category: $out | $r"

# 19. SPL-3349: the owner's review-seat GO (msg 994f2257) on a seat of any class -------
SEAT_GO=994f2257-8ad1-4010-88c8-4f0a16230937
S1=33490001-0000-4000-8000-000000000001; N1=33490002-0000-4000-8000-000000000002
O1=33490003-0000-4000-8000-000000000003; FE=33490004-0000-4000-8000-000000000004; S2=33490005-0000-4000-8000-000000000005
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
for b in seat-r7-reviewer seat2-reviewer seat3-r7-reviewer bug-fix-x feat-x; do printf 'Class: bug\n%s\n' "$ES" >"$T/briefs/$b.md"; done
for i in "$S1" "$N1" "$O1" "$FE" "$S2"; do put "$i" c-002@box-desk "dispatch-enqueue-review-bypass" "SPAWN REQUEST ${i:0:8}"; done
out="$(on pc do_spl_spawn_enqueue ASK_ID="$S1" SPAWN_CLASS=bug SPAWN_BYPASS=$SEAT_GO SPAWN_PLACE=claude:seat-r7-reviewer 2>&1)"; rc=$?
r="$(hubrow "$S1")"
[[ $rc -eq 0 && "$(jq -r .state <<<"$r")" == queued && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$r")" == "feature bypass" ]] &&
  grep -q "$S1"$'\t'"$SEAT_GO"$'\t'"c-001@box-desk" "$T/pc/spool/asks/bypass.tsv" && grep -q "is a review-seat BYPASS on owner msg 994f2257: recorded" <<<"$out" &&
  grep -q "ask ${S1:0:8} is a bug review seat (claude:seat-r7-reviewer): queued as feature + bypass on the review-seat GO 994f2257" <<<"$out" &&
  pass "19a. a bug review seat on the review-seat GO is queued as feature + bypass on the hub (bypass is a feature flag there), in the local bypass log" ||
  fail "19a. seat enqueue: rc=$rc $out | $r"
[[ "$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>/dev/null | jq -r --arg a "$S1" '[.bypasses[] | select(.ask == $a) | "\(.msg) \(.state)"] | join(",")')" == "$SEAT_GO queued" ]] &&
  pass "19a. do_spl_spawn_share lists the review-seat bypass (owner msg, ask), its state from the hub row" || fail "19a. share: $(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json 2>&1)"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_BYPASS=$SEAT_GO SPAWN_PLACE=claude:bug-fix-x 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$N1")")" == open ]] && grep -q "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only" <<<"$out" &&
  pass "19b. the review-seat GO on a bug that is no review seat: still refused, the ask stays open" || fail "19b. non-seat: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_BYPASS=$SEAT_GO 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$N1")")" == open ]] && grep -q "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only" <<<"$out" &&
  pass "19b. the review-seat GO with no placement: refused" || fail "19b. no place: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$O1" SPAWN_CLASS=bug SPAWN_BYPASS=$BYPASS_MSG SPAWN_PLACE=claude:seat2-reviewer 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$O1")")" == open ]] && grep -q "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only" <<<"$out" &&
  ! grep -q "$O1" "$T/pc/spool/asks/bypass.tsv" &&
  pass "19c. another owner msg id on a bug review seat: still refused, nothing logged" || fail "19c. other id: rc=$rc $out"
on pc do_spl_spawn_enqueue ASK_ID="$FE" SPAWN_CLASS=feature SPAWN_PLACE=claude:feat-x >/dev/null 2>&1
# live lanes: bug 2 of 4 (50%, OVER 20-30%), feature 1 (25%, UNDER 40%), refactor 1 (25%)
SEAT_LANES='[{"agent_id": "c-304", "agent_box": "box-desk", "state": "live"}, {"agent_id": "c-311", "agent_box": "box-desk", "state": "live"},
  {"agent_id": "c-305", "agent_box": "box-desk", "state": "live"}, {"agent_id": "c-301", "agent_box": "box-desk", "state": "live"}]'
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-521 LANES="$SEAT_LANES" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$S1")")" == "placed: c-521@box-desk" && "$(jq -r .state <<<"$(hubrow "$FE")")" == queued ]] &&
  grep -q "^claude auto $T $T/briefs/seat-r7-reviewer.md seat-r7-reviewer$" "$T/launch.log" &&
  pass "19d. bug OVER its band, feature UNDER: the bypassed bug review seat is placed ahead of the queued feature row" ||
  fail "19d. seat pick: $out | $(hubrow "$S1") | $(cat "$T/launch.log")"
# 19e. SPL-3762: a review seat queued with NO SPAWN_BYPASS gets the standing GO at enqueue
# the run's real do_log (DO_LOG_REAL): it sets the global msg, the stub does not (c-001 msg d4bff1c7)
out="$(on pc do_spl_spawn_enqueue DO_LOG_REAL=1 LOG_DIR="$T/log" ASK_ID="$S2" SPAWN_CLASS=bug SPAWN_PLACE=claude:seat3-r7-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$S2")")" == "feature bypass" ]] && grep -q "$S2"$'\t'"$SEAT_GO"$'\t'"c-001@box-desk" "$T/pc/spool/asks/bypass.tsv" &&
  grep -q "ask ${S2:0:8} is a review seat (claude:seat3-r7-reviewer) with no SPAWN_BYPASS: the standing review-seat GO 994f2257 applies" <<<"$out" &&
  grep -q "ask ${S2:0:8} is a review-seat BYPASS on owner msg 994f2257: recorded, listed by do_spl_spawn_share, placed ahead of the bands" <<<"$out" &&
  grep -q "ask ${S2:0:8} is a bug review seat (claude:seat3-r7-reviewer): queued as feature + bypass" <<<"$out" && ! grep -q FATAL <<<"$out" &&
  pass "19e. a -reviewer placement queued without SPAWN_BYPASS (the real do_log): the standing review-seat GO is in the local bypass log, one INFO line" ||
  fail "19e. default GO: rc=$rc $out | $(hubrow "$S2")"
printf 'Class: bug\n%s\n' "$ES" >"$T/briefs/seat4-reviewer.md"
U1=37620001-0000-4000-8000-000000000001; put "$U1" c-002@box-desk "dispatch-enqueue-review-bypass" "SPAWN REQUEST ${U1:0:8}"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$U1" SPAWN_CLASS=bug SPAWN_URGENT=1 SPAWN_PLACE=claude:seat4-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '.flag // ""' <<<"$(hubrow "$U1")")" == urgent ]] && ! grep -q "$U1" "$T/pc/spool/asks/bypass.tsv" &&
  pass "19e. SPAWN_URGENT=1 on a review seat is unchanged: flagged urgent, no GO logged" || fail "19e. urgent seat: rc=$rc $out | $(hubrow "$U1")"
jq --arg u "$U1" '(.[] | select(.ask_id == $u)) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_PLACE=claude:bug-fix-x 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q "$N1" "$T/pc/spool/asks/bypass.tsv" && ! grep -q "standing review-seat GO" <<<"$out" &&
  pass "19e. a non-reviewer slug queued without SPAWN_BYPASS is unchanged: no GO logged" || fail "19e. non-seat: rc=$rc $out"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-522 LANES="$SEAT_LANES" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$S2")")" == "placed: c-522@box-desk" && "$(jq -r .state <<<"$(hubrow "$FE")")" == queued ]] &&
  pass "19e. bug OVER its band, feature UNDER: the review seat queued without SPAWN_BYPASS is placed ahead of the feature" ||
  fail "19e. default seat pick: $out | $(hubrow "$S2") | $(cat "$T/launch.log")"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-523 LANES="$SEAT_LANES" HUB_PRIO_DEFAULT=4 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$FE")")" == "placed: c-523@box-desk" && "$(jq -r .state <<<"$(hubrow "$N1")")" == queued ]] && ! grep -q "review-seat pick" <<<"$out" &&
  grep -q "band pick: ask ${FE:0:8} (feature at 25%" <<<"$out" &&
  pass "19e. control: a non-reviewer bug queued without the GO waits; the band pick places the feature (bug 50% OVER, feature 25% UNDER)" ||
  fail "19e. control: $out | $(hubrow "$FE") | $(cat "$T/launch.log")"

# 19f. SPL-5638 (n = 4, asks 50345d38, 95ac791c, 6c7430d3): a bug or refactor review
# seat queued with no SPAWN_BYPASS reaches the hub as feature + bypass, its one flag
# ahead of the bands; logged unflagged, it sat at its class's place (26/39)
R1=56380001-0000-4000-8000-000000000001; R2=56380002-0000-4000-8000-000000000002; R3=56380003-0000-4000-8000-000000000003
for b in seat5-reviewer seat6-reviewer seat7-reviewer; do printf 'Class: bug\n%s\n' "$ES" >"$T/briefs/$b.md"; done
for i in "$R1" "$R2" "$R3"; do put "$i" c-002@box-desk "dispatch-enqueue-review-bypass" "SPAWN REQUEST ${i:0:8}"; done
out="$(on pc do_spl_spawn_enqueue ASK_ID="$R1" SPAWN_CLASS=bug SPAWN_PLACE=grok:seat5-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "") \(.flag_msg // "")"' <<<"$(hubrow "$R1")")" == "feature bypass $SEAT_GO" ]] &&
  [[ "$(grep -c "INFO ask ${R1:0:8} is a bug review seat (grok:seat5-reviewer): queued as feature + bypass on the review-seat GO 994f2257" <<<"$out")" == 1 ]] &&
  grep -q "OK ask ${R1:0:8} queued (feature, bypass)" <<<"$out" &&
  pass "19f. a bug review seat with no SPAWN_BYPASS: the hub row is feature + bypass on the GO, one INFO line names the class change" ||
  fail "19f. bug seat: rc=$rc $out | $(hubrow "$R1")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$R2" SPAWN_CLASS=refactor SPAWN_PLACE=grok:seat6-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$R2")")" == "feature bypass" ]] &&
  grep -q "ask ${R2:0:8} is a refactor review seat (grok:seat6-reviewer): queued as feature + bypass" <<<"$out" &&
  pass "19f. a refactor review seat with no SPAWN_BYPASS: the hub row is feature + bypass too" ||
  fail "19f. refactor seat: rc=$rc $out | $(hubrow "$R2")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$R3" SPAWN_CLASS=feature SPAWN_PLACE=grok:seat7-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$R3")")" == "feature bypass" ]] &&
  grep -q "ask ${R3:0:8} is a feature BYPASS on owner msg 994f2257: recorded, listed by do_spl_spawn_share" <<<"$out" &&
  ! grep -q "queued as feature + bypass" <<<"$out" && ! grep -q "ahead of the bands" <<<"$out" &&
  pass "19f. control: a feature review seat logs its bypass as before, no class change" ||
  fail "19f. feature seat: rc=$rc $out | $(hubrow "$R3")"
jq --arg a "$R1" --arg b "$R2" --arg c "$R3" '(.[] | select(.ask_id == $a or .ask_id == $b or .ask_id == $c)) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 19g. SPL-8893, trunk red goes first (owner HUM-10, form 53e2a77c, 2026-12-21: "A — Yes:
# trunk red goes first, now and in the future"): a review seat queued SPAWN_CLASS=ci keeps
# class ci, no bypass, at the head ahead of a feature + bypass seat queued before it
# (measured before: ask 090b9f87, ci -> "queued (feature, bypass): position 20 of 23")
K1=88930001-0000-4000-8000-000000000001; K2=88930002-0000-4000-8000-000000000002; K3=88930003-0000-4000-8000-000000000003
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
for b in seat8-reviewer ci-red-r7-reviewer ci-red2-reviewer; do printf 'Class: bug\n%s\n' "$ES" >"$T/briefs/$b.md"; done
for i in "$K1" "$K2" "$K3"; do put "$i" c-002@box-desk "dispatch-enqueue-trunkred-seat" "SPAWN REQUEST ${i:0:8}"; done
out="$(on pc do_spl_spawn_enqueue ASK_ID="$K1" SPAWN_CLASS=bug SPAWN_PLACE=grok:seat8-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$K1")")" == "feature bypass" ]] &&
  grep -q "ask ${K1:0:8} is a bug review seat (grok:seat8-reviewer): queued as feature + bypass" <<<"$out" &&
  pass "19g. control: a bug review seat is still queued as feature + bypass (SPL-5638)" ||
  fail "19g. control bug seat: rc=$rc $out | $(hubrow "$K1")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$K2" SPAWN_CLASS=ci SPAWN_PLACE=agy:ci-red-r7-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "") \(.flag_msg // "")"' <<<"$(hubrow "$K2")")" == "ci  " ]] &&
  [[ "$(jq -r '"\(.position) \(.queue_len)"' <<<"$(listrow "$K2")")" == "1 2" && "$(jq -r .position <<<"$(listrow "$K1")")" == 2 ]] &&
  grep -q "INFO ask ${K2:0:8} is a ci review seat (agy:ci-red-r7-reviewer): queued as ci at the head, no bypass" <<<"$out" &&
  grep -q "OK ask ${K2:0:8} queued (ci): position 1 of 2" <<<"$out" && ! grep -q "queued as feature + bypass" <<<"$out" &&
  ! grep -q "$K2" "$T/pc/spool/asks/bypass.tsv" &&
  pass "19g. a ci review seat (trunk red) stays class ci, no bypass, position 1 ahead of the feature + bypass seat" ||
  fail "19g. ci seat: rc=$rc $out | $(hubrow "$K2") | $(listrow "$K1")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=ci SPAWN_BYPASS=$SEAT_GO SPAWN_PLACE=claude:ci-red2-reviewer 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$K3")")" == "ci " ]] && ! grep -q "$K3" "$T/pc/spool/asks/bypass.tsv" &&
  pass "19g. a ci review seat given the review-seat GO by hand also stays ci, the GO dropped" ||
  fail "19g. ci seat + GO: rc=$rc $out | $(hubrow "$K3")"
jq --arg a "$K1" --arg b "$K2" --arg c "$K3" '(.[] | select(.ask_id == $a or .ask_id == $b or .ask_id == $c)) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 20. spec 150 C405: the PRIO column ------------------------------------------------
# The hub's list carries each ask's discussion priority (1..5, 3 without one,
# B9); the table prints it next to POS (RED CONTROL: the column dropped).
D1=15050001-0000-4000-8000-000000000001; D5=15050005-0000-4000-8000-000000000005
P1=c4050001-0000-4000-8000-000000000001; P3=c4050003-0000-4000-8000-000000000003; P5=c4050005-0000-4000-8000-000000000005
for id in "$P1" "$P3" "$P5"; do put "$id" c-002@box-desk "dispatch-c405" "SPAWN REQUEST ${id:0:8}"; done
jq --arg a "$P1" --arg b "$P5" --arg d1 "$D1" --arg d5 "$D5" \
  'map(if .ask_id == $a then .discussion = $d1 elif .ask_id == $b then .discussion = $d5 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" &&
  mv "$T/hub/main.json.new" "$T/hub/main.json"
# Priority 1 is a feature, 3 and 5 are bugs: a class-first order would list
# the feature last (RED CONTROL: the hub sorting by class before priority).
on pc do_spl_spawn_enqueue ASK_ID="$P5" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$P3" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$P1" SPAWN_CLASS=feature >/dev/null 2>&1
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 HUB_PRIOS="{\"$D1\": 1, \"$D5\": 5}" 2>&1)"
qpos() { grep -E "^[0-9]+/[0-9]+ +$2 +$3 +${1:0:8} " <<<"$out" | cut -d/ -f1; }
[[ "$(head -1 <<<"$out")" =~ ^POS\ +PRIO\ +CLASS\ +ASK ]] && [[ -n "$(qpos "$P1" 1 feature)" && -n "$(qpos "$P3" 3 bug)" && -n "$(qpos "$P5" 5 bug)" ]] &&
  (( $(qpos "$P1" 1 feature) < $(qpos "$P3" 3 bug) && $(qpos "$P3" 3 bug) < $(qpos "$P5" 5 bug) )) &&
  pass "20. C405: the PRIO column shows 1 (a feature), 3 (no discussion) and 5, priority ahead of class" || fail "20. C405 PRIO column: $out"
[[ "$(on pc do_spl_spawn_queue SPAWN_QUEUE_FORMAT=json HUB_PRIOS="{\"$D1\": 1}" 2>/dev/null | jq -r --arg a "$P1" '.queue[] | select(.ask_id == $a) | .priority')" == 1 ]] &&
  pass "20. C405: the json view carries priority" || fail "20. C405 json priority"
# SPL-8996: the hub's blocks (queued After: rows waiting on a land, rebase or
# takeover row) shows in its PRIO cell, "<p> blocks: <n>"; a row without it
# shows the bare priority (RED CONTROL: the blocks suffix dropped).
jq --arg b "$P3" 'map(if .ask_id == $b then .blocks = 2 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 HUB_PRIOS="{\"$D1\": 1, \"$D5\": 5}" 2>&1)"
grep -qE "^[0-9]+/[0-9]+ +3 blocks: 2 +bug +${P3:0:8} " <<<"$out" && grep -qE "^[0-9]+/[0-9]+ +5 +bug +${P5:0:8} " <<<"$out" &&
  pass "SPL-8996: do_spl_spawn_queue shows blocks: 2 on the row two After: rows wait on, nothing on another" || fail "SPL-8996 blocks: $out"
for id in "$P1" "$P3" "$P5"; do HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id "$id" --by c-001@box-desk --reason c405 >/dev/null; done

# 21. spec 150 row B10b: ASK_DISCUSSION at enqueue, the ask already on the hub ----------
# The request is on the hub before the enqueue, so the put fills discussion while
# it is NULL. RED CONTROL: no pass-through leaves the row's discussion empty.
DA=59f725e4-08ca-4e6e-8490-1902a708eba3; DB=59f725e4-08ca-4e6e-8490-1902a708eba4
K1=b10b0001-0000-4000-8000-000000000001; K2=b10b0002-0000-4000-8000-000000000002; K3=b10b0003-0000-4000-8000-000000000003
for id in "$K1" "$K2" "$K3"; do put "$id" c-002@box-desk "spawn-b10b" "SPAWN REQUEST ${id:0:8}"; done
kdisc() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | "\(.discussion // "")/\(.state)"' "$T/hub/main.json"; }
out="$(on pc do_spl_spawn_enqueue ASK_ID="${K1:0:8}" SPAWN_CLASS=bug ASK_DISCUSSION="$DA" 2>&1)"
[[ "$(kdisc "$K1")" == "$DA/queued" && "$(jq -r .discussion "$T/pc/spool/asks/$K1.json")" == "$DA" ]] &&
  pass "21. B10b: ASK_DISCUSSION reaches an ask already on the hub, and the journal; the ask is queued" ||
  fail "21. B10b discussion at enqueue: hub $(kdisc "$K1"), journal $(cat "$T/pc/spool/asks/$K1.json"): $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$K1" SPAWN_CLASS=bug ASK_DISCUSSION="$DB" 2>&1)"
[[ "$(kdisc "$K1")" == "$DA/queued" && "$out" == *"keeps its discussion ${DA:0:8}"* ]] &&
  pass "21. B10b: a second discussion never overwrites, and says so (the ask stays queued)" || fail "21. B10b overwrite: $(kdisc "$K1"): $out"
on pc do_spl_spawn_enqueue ASK_ID="$K2" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$K2" SPAWN_CLASS=bug ASK_DISCUSSION="$DA" >/dev/null 2>&1
[[ "$(kdisc "$K2")" == "$DA/queued" ]] && pass "21. B10b: an ask already queued gets it too, still queued" || fail "21. B10b queued ask: $(kdisc "$K2")"
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=bug ASK_DISCUSSION=59f725e4 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"ASK_DISCUSSION must be"* && "$(kdisc "$K3")" == /open ]] &&
  pass "21. B10b: a bad ASK_DISCUSSION is refused, the ask not queued" || fail "21. B10b bad id: rc $rc $(kdisc "$K3"): $out"
on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=bug >/dev/null 2>&1
[[ "$(kdisc "$K3")" == /queued ]] && pass "21. B10b CONTROL: no ASK_DISCUSSION leaves the row's empty" || fail "21. B10b control: $(kdisc "$K3")"
for id in "$K1" "$K2" "$K3"; do HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id "$id" --by c-001@box-desk --reason b10b >/dev/null; done

# 22. spec 153 3.22.9 (row Q9, C125): helpers by priority ---------------------------
# SPAWN_PARENT_LANE=<ID>: the parent's issue priority (seam SPAWN_PARENT_PRIO_CMD)
# picks the allowance in cnf env.box.prio_helpers; open helpers are briefs with
# `Parent-Lane: <ID>` whose row is queued or whose lane is live. RED CONTROL (on
# origin/master before Q9): no check, the helper at the allowance is queued.
QP=7c0de125-0000-4000-8000-000000000125
printf 'env:\n  box:\n    prio_helpers: {1: 3, 2: 2, 3: 1, 4: 0, 5: 0}\n' >"$T/prio-helpers.yaml"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ "$1" = SPL-9125 ] || exit 1\necho "${PARENT_PRIO:-}"\n' >"$T/bin/prio"; chmod +x "$T/bin/prio"
QL="[{\"agent_id\": \"c-125\", \"agent_box\": \"box-desk\", \"state\": \"live\", \"topic\": \"$QP\", \"issue_key\": \"SPL-9125\", \"branch\": \"c-125-c002-q9-parent\"}]"
for n in 1 2 3 4 5; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/q9-help-$n.md"; put "c125000$n-0000-4000-8000-00000000000$n" c-125@box-desk dispatch-7c0de125 "SPAWN REQUEST q9-help-$n"; done
qhelp() {  # N PRIO [env...] -> the enqueue's output; rc its rc
  local n="$1" p="$2"; shift 2
  on pc do_spl_spawn_enqueue ASK_ID="c125000$n" SPAWN_CLASS=feature SPAWN_PLACE="claude:q9-help-$n" SPAWN_PARENT_LANE=c-125 \
    SPAWN_PARENT_PRIO_CMD="$T/bin/prio" PARENT_PRIO="$p" SPAWN_PLACE_CNF="$T/prio-helpers.yaml" LANES="$QL" "$@" 2>&1
}
qst() { jq -r --arg i "c125000$1-0000-4000-8000-00000000000$1" '.[] | select(.ask_id == $i) | "\(.state)/\(.discussion // "")"' "$T/hub/main.json"; }
plines() { grep -ciE '^Parent-Lane: *c-125 *$' "$T/briefs/q9-help-$1.md"; }
rc=0; out="$(qhelp 1 4)" || rc=$?
[[ $rc != 0 && "$out" == *"FATAL ask c1250001 not queued: helper of c-125: the parent is at priority 4, which allows 0 helper(s) at once"* && "$(qst 1)" == open/ && "$(plines 1)" == 0 ]] &&
  pass "22. C125: at priority 4 (allowance 0) a helper is refused with a named reason, nothing queued, its brief untouched" ||
  fail "22. C125 prio 4: rc $rc $(qst 1) $(plines 1): $out"
for n in 1 2 3; do out="$(qhelp "$n" 1)"; done
[[ "$(qst 1)" == "queued/$QP" && "$(qst 2)" == "queued/$QP" && "$(qst 3)" == "queued/$QP" && "$(plines 1)$(plines 2)$(plines 3)" == 111 &&
  "$out" == *"INFO ask c1250003 is helper 3 of 3 of lane c-125 (priority 1"* ]] &&
  pass "22. C125: the lane raised from 4 to 1 then queues 3 helpers, each with the parent's discussion and a Parent-Lane: line" ||
  fail "22. C125 raised to 1: $(qst 1) $(qst 2) $(qst 3) $(plines 1)$(plines 2)$(plines 3): $out"
rc=0; out="$(qhelp 4 1)" || rc=$?
[[ $rc != 0 && "$out" == *"allows 3 helper(s) at once (cnf env.box.prio_helpers), and has 3 open: q9-help-1 q9-help-2 q9-help-3"* && "$(qst 4)" == open/ ]] &&
  pass "22. C125: a 4th helper at priority 1 is refused, the reason names the 3 open ones" || fail "22. C125 at allowance: rc $rc $(qst 4): $out"
out="$(qhelp 3 1)"
[[ "$out" == *"OK ask c1250003 queued"* && "$(plines 3)" == 1 ]] &&
  pass "22. C125: re-queueing an open helper does not count itself, and writes no second Parent-Lane: line" || fail "22. C125 requeue: $(plines 3): $out"
# helper 1 placed: its ask closed, its lane live (branch <ID>-<slug>): still one of the 3
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id c1250001-0000-4000-8000-000000000001 --by c-001@box-desk --reason "placed: c-601@box-desk" >/dev/null
QL2="${QL%]}, {\"agent_id\": \"c-601\", \"agent_box\": \"box-desk\", \"state\": \"live\", \"topic\": \"$QP\", \"issue_key\": \"SPL-9601\", \"branch\": \"c-601-q9-help-1\"}]"
rc=0; out="$(qhelp 4 1 LANES="$QL2")" || rc=$?
[[ $rc != 0 && "$out" == *"has 3 open: q9-help-1 q9-help-2 q9-help-3"* ]] &&
  pass "22. C125: a placed helper's live lane still counts against the allowance" || fail "22. C125 live helper: rc $rc: $out"
out="$(qhelp 4 1)"
[[ "$(qst 4)" == "queued/$QP" ]] &&
  pass "22. C125: helper 1's lane gone, one under the allowance: the 4th is queued" || fail "22. C125 one under: $(qst 4): $out"
rc=0; out="$(qhelp 5 2)" || rc=$?
[[ $rc != 0 && "$out" == *"priority 2, which allows 2 helper(s) at once"* && "$(qst 5)" == open/ ]] &&
  pass "22. C125: lowered to 2 with 3 open, a new helper is refused (the running ones stay queued)" || fail "22. C125 lowered: rc $rc $(qst 5): $out"
# helper 4 gone: 2 open, room for one more, so each refusal below is its own reason
HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id c1250004-0000-4000-8000-000000000004 --by c-001@box-desk --reason c125 >/dev/null
for c in "PARENT_PRIO=|the priority of its issue SPL-9125 could not be read" "LANES=[]|no live lane c-125 in the lane map" \
  "SPAWN_PLACE_CNF=$T/none.yaml|cnf env.box.prio_helpers has no number for priority 1" \
  "ASK_DISCUSSION=59f725e4-08ca-4e6e-8490-1902a708eba3|is not the parent's discussion $QP" "SPAWN_PARENT_LANE=c-12|must be an agent id"; do
  why="${c#*|}"; c="${c%%|*}"
  rc=0; out="$(qhelp 5 1 "$c")" || rc=$?
  [[ $rc != 0 && "$out" == *"FATAL ask c1250005 not queued: helper of"*"$why"* && "$(qst 5)" == open/ && "$(plines 5)" == 0 ]] &&
    pass "22. C125: refused, nothing queued, when ${c%%=*} is ${c#*=} ($(grep -o 'helper of [^:]*: [^(]*' <<<"$out" | sed -n 1p | cut -c1-80))" ||
    fail "22. C125 refusal $c: rc $rc $(qst 5): $out"
done
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_ID=c1250005 SPAWN_CLASS=feature SPAWN_PARENT_LANE=c-125 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"a helper needs SPAWN_PLACE"* && "$(qst 5)" == open/ ]] &&
  pass "22. C125: a helper with no SPAWN_PLACE is refused" || fail "22. C125 no place: rc $rc: $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID=c1250005 SPAWN_CLASS=feature SPAWN_PLACE=claude:q9-help-5 2>&1)"
[[ "$(qst 5)" == queued/ && "$(plines 5)" == 0 ]] &&
  pass "22. C125 CONTROL: with no SPAWN_PARENT_LANE the same ask queues as before, unchecked, no Parent-Lane: line" || fail "22. C125 control: $(qst 5): $out"
for n in 1 2 3 4 5; do HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id "c125000$n-0000-4000-8000-00000000000$n" --by c-001@box-desk --reason c125 >/dev/null 2>&1; done

# 22b. SPL-8307: a takeover lane's brief records the lane it takes over --------------------
for n in 1 2 3 4; do printf 'brief text\n%s\n' "$ES" >"$T/briefs/tko-$n.md"; put "c595000$n-0000-4000-8000-00000000000$n" c-001@box-desk dispatch-7c0de153 "SPAWN REQUEST tko-$n"; done
tst() { jq -r --arg i "c595000$1-0000-4000-8000-00000000000$1" '.[] | select(.ask_id == $i) | .state' "$T/hub/main.json"; }
tlines() { grep -ciE '^Takeover-Of: ' "$T/briefs/tko-$1.md"; }
tko() {  # N [env...]
  local n="$1"; shift
  on pc do_spl_spawn_enqueue ASK_ID="c595000$n" SPAWN_CLASS=bug SPAWN_PLACE="claude:tko-$n" "$@" 2>&1
}
out="$(tko 1 DRY_RUN=1 SPAWN_TAKEOVER_OF=c-595@box-desk)"
[[ "$(tlines 1)" == 0 && "$out" == *"would take over lane c-595@box-desk: Takeover-Of: c-595@box-desk not written"* ]] &&
  pass "22b. SPL-8307: the dry run names the link and writes nothing" || fail "22b. dry: $(tlines 1): $out"
out="$(tko 1 SPAWN_TAKEOVER_OF=c-595@box-desk)"
[[ "$(tst 1)" == queued && "$(grep -cxE 'Takeover-Of: c-595@box-desk' "$T/briefs/tko-1.md")" == 1 && "$out" == *"INFO ask c5950001 takes over lane c-595@box-desk"* ]] &&
  pass "22b. SPL-8307: SPAWN_TAKEOVER_OF writes Takeover-Of: c-595@box-desk into the queued brief" || fail "22b. write: $(tst 1) $(tlines 1): $out"
out="$(tko 1 SPAWN_TAKEOVER_OF=c-595@box-desk)"
[[ "$(tlines 1)" == 1 ]] && pass "22b. SPL-8307: a re-queue writes no second Takeover-Of: line" || fail "22b. requeue: $(tlines 1): $out"
printf 'Takeover-Of: c-596\n' >>"$T/briefs/tko-2.md"
for c in "SPAWN_TAKEOVER_OF=c-59|2|must be an agent id" "SPAWN_TAKEOVER_OF=c-595|2|names another lane (Takeover-Of: c-596)"; do
  why="${c##*|}"; n="$(cut -d'|' -f2 <<<"$c")"; c="${c%%|*}"
  rc=0; out="$(tko "$n" "$c")" || rc=$?
  [[ $rc != 0 && "$out" == *"FATAL ask c595000$n not queued: takeover of"*"$why"* && "$(tst "$n")" == open ]] &&
    pass "22b. SPL-8307: refused, nothing queued: $c ($why)" || fail "22b. refusal $c: rc $rc $(tst "$n"): $out"
done
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_ID=c5950003 SPAWN_CLASS=bug SPAWN_TAKEOVER_OF=c-595 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"a takeover needs SPAWN_PLACE"* && "$(tst 3)" == open ]] &&
  pass "22b. SPL-8307: a takeover with no SPAWN_PLACE is refused" || fail "22b. no place: rc $rc: $out"
out="$(tko 4)"
[[ "$(tst 4)" == queued && "$(tlines 4)" == 0 ]] &&
  pass "22b. SPL-8307 CONTROL: no SPAWN_TAKEOVER_OF queues as before, no Takeover-Of: line" || fail "22b. control: $(tst 4) $(tlines 4): $out"
for n in 1 2 3 4; do HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id "c595000$n-0000-4000-8000-00000000000$n" --by c-001@box-desk --reason tko >/dev/null 2>&1; done

# 9. the cron line ----------------------------------------------------------------------
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc"; printf '#!/bin/sh\n' >"$SRC/csi-spl-orc/run"; chmod +x "$SRC/csi-spl-orc/run"
printf '5 * * * * x # csi-spl:orch-rotate\n' >"$T/crontab"
cron() {
  # shellcheck disable=SC2016 # the action runs in the child shell
  env PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" SPAWN_PLACE_CRON_LOG_DIR="$T/cronlog" \
    PROJ_PATH="$PROJ_ROOT" SPL_ORG_APP=csi-spl "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-spawn-place-install-cron.func.sh"
    do_spl_spawn_place_install_cron'
}
# no override: the log dir derives from SPL_VAR_APP_DIR (r75-01)
cron SPAWN_PLACE_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" DRY_RUN=1 >"$T/o" 2>&1; rc=$?
(( rc == 0 )) && grep -qF "flock -n $T/var/spawn-place/spawn-place.lock " "$T/o" && grep -qF ">> $T/var/spawn-place/cron.out 2>&1" "$T/o" && [[ ! -e "$T/var" ]] &&
  pass "cron: no override: the lock and cron.out sit under \$SPL_VAR_APP_DIR/spawn-place, a dry run creates nothing" || fail "cron derived log dir rc=$rc $(cat "$T/o")"
cron DRY_RUN=0 >"$T/o" 2>&1; rc=$?
line="$(grep '# csi-spl:spawn-place$' "$T/crontab")"
# shellcheck disable=SC2016 # $HOME stays literal in the cron line
want='PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin'
[[ $rc -eq 0 && "$line" == "* * * * * cd $SRC/csi-spl-orc && $want flock -n $T/cronlog/spawn-place.lock ./run -a do_spl_spawn_place >> $T/cronlog/cron.out 2>&1 # csi-spl:spawn-place" ]] &&
  grep -q 'orch-rotate' "$T/crontab" &&
  pass "cron: one line, PATH has /usr/local/bin (yq), flock -n, other lines kept" || fail "cron install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
cron DRY_RUN=0 >/dev/null 2>&1
[[ "$(grep -c '# csi-spl:spawn-place$' "$T/crontab")" == 1 ]] && pass "cron: a second install is a no-op" || fail "cron lines: $(cat "$T/crontab")"
cron SPAWN_PLACE_CRON_ACTION=check >"$T/o" 2>&1 && grep -q 'OK the spawn placer is installed' "$T/o" && ! grep -q 'other settings' "$T/o" &&
  pass "cron: check says installed" || fail "cron check: $(cat "$T/o")"
cron DRY_RUN=0 SPAWN_PLACE_CRON_ACTION=remove >/dev/null 2>&1
! grep -q 'spawn-place' "$T/crontab" && grep -q 'orch-rotate' "$T/crontab" && pass "cron: remove takes only its line" || fail "cron remove: $(cat "$T/crontab")"

# SPL-4955 (owner HUM-10, msg 51465f86; t1 2e46fcb6: archived 11-01, row 1bd6c305
# placed 11-06 as c-702): a row whose topic is archived is not placed; the next
# row is placed in the same tick. RED CONTROL: without spl_spawn_place_drop_archived
# H1 launches and the first check fails.
H1=71111111-0000-4000-8000-000000000001 H2=72222222-0000-4000-8000-000000000002 H3=73333333-0000-4000-8000-000000000003 H4=74444444-0000-4000-8000-000000000004
printf '#!/usr/bin/env bash\nif [ "$1" = aaaaaaaa ]; then echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-01T08:59:43Z\\"}"; else echo "{\\"lanes\\":[]}"; fi\n' >"$T/bin/archived"; chmod +x "$T/bin/archived"
printf 'Kind: simple_coding\nEpic: SPL-8\nSpec: csi-spl-doc/specs/135-work-process\nbrief\n' | tee "$T/briefs/arch-a.md" "$T/briefs/arch-b.md" "$T/briefs/arch-c.md" "$T/briefs/arch-d.md" >/dev/null
archq() {  # ASK_ID TOPIC SLUG
  put "$1" c-002@box-desk "$2" "SPAWN REQUEST $3"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$3" >>"$T/enq.log" 2>&1
}
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf 'SPL-8\twip\n' >"$T/epics.tsv"
archq "$H1" dispatch-aaaaaaaa arch-a
archq "$H2" dispatch-bbbbbbbb arch-b
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" LAUNCH_ID=c-731 2>&1)"
r="$(hubrow "$H1")"
[[ "$(jq -r .state <<<"$r")" == declined && "$(jq -r .reason <<<"$r")" == "discussion archived: topic aaaaaaaa was archived at 2026-11-01T08:59:43Z"* ]] && ! grep -q arch-a "$T/launch.log" &&
  pass "SPL-4955 a row of an archived topic is declined with the reason, not launched" || fail "SPL-4955 archived row: $(tail -3 "$T/enq.log") | $out | $r | $(cat "$T/launch.log")"
grep -q "arch-b" "$T/launch.log" && [[ "$(jq -r .reason <<<"$(hubrow "$H2")")" == "placed: c-731@box-desk" ]] &&
  pass "SPL-4955 CONTROL: the live row behind it is placed in the same tick" || fail "SPL-4955 live row: $out | $(hubrow "$H2") | $(cat "$T/launch.log")"
grep -q "c-001 c-002 note .*not placed: discussion archived" "$T/send.log" && grep -q "c-001 c-001 note spawn-queue .*ask ${H1:0:8} not placed" "$T/send.log" &&
  pass "SPL-4955 its sender and the holder are told" || fail "SPL-4955 told: $(sends)"
grep -qx 'Ask-Topic: bbbbbbbb' "$T/briefs/arch-b.md" && pass "SPL-4955 a launch writes the row's topic as the brief's Ask-Topic line" || fail "SPL-4955 Ask-Topic: $(cat "$T/briefs/arch-b.md")"
# a failed read places as before, one WARN
printf '#!/usr/bin/env bash\necho "flag provided but not defined: -topic"; exit 2\n' >"$T/bin/archived-old"; chmod +x "$T/bin/archived-old"
archq "$H3" dispatch-aaaaaaaa arch-c
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" LAUNCH_ID=c-732 2>&1)"
grep -q arch-c "$T/launch.log" && grep -q "the archive state of topic aaaaaaaa could not be read" <<<"$out" &&
  pass "SPL-4955 a failed read places as before, one WARN" || fail "SPL-4955 failed read: $out | $(cat "$T/launch.log")"
# N1: an older binary or hub ignores --topic and answers the fleet's lanes, no stamp
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[{\\"agent\\":\\"c-9\\"}]}"\n' >"$T/bin/archived-older"; chmod +x "$T/bin/archived-older"
archq "$H4" dispatch-aaaaaaaa arch-d
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place "${EH2[@]}" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-older" LAUNCH_ID=c-733 2>&1)"
grep -q arch-d "$T/launch.log" && grep -q "too old to read the archive state of topic aaaaaaaa" <<<"$out" &&
  pass "SPL-4955 lanes with no stamp prove old code: placed as before, one WARN" || fail "SPL-4955 old code: $out | $(cat "$T/launch.log")"
# SPL-5671 (c-001@sat msg d327a69e: asks db9ba132, 8b754281, 75457836, e1de40f2,
# 34ba5041 queued on archived topics, each dropped at the head and re-raised by
# hand): the enqueue reads the archive state the placer reads and refuses an
# archived topic or ASK_DISCUSSION; the queue view marks a queued row of one.
# RED CONTROL: on origin/master's func files (no spl_spawn_q_enqueue_archived,
# no spl_spawn_q_archived) J1 and J3 queue and the queue view marks nothing.
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf '#!/usr/bin/env bash\ncase "$1" in aaaaaaaa*) echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-15T16:22:00Z\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-j"; chmod +x "$T/bin/archived-j"
J1=56710001-0000-4000-8000-000000000001 J2=56710002-0000-4000-8000-000000000002 J3=56710003-0000-4000-8000-000000000003
J4=56710004-0000-4000-8000-000000000004 J5=56710005-0000-4000-8000-000000000005 JD=aaaaaaaa-0000-4000-8000-000000005671
put "$J1" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST on an archived topic"
put "$J2" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST on a live topic"
put "$J3" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST for an archived discussion"
put "$J4" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST, the read fails"
put "$J5" c-002@box-desk dispatch-aaaaaaaa "SPAWN REQUEST, the read is too old"
: >"$T/send.log"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J1" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
if (( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J1")")" == open ]] && ! grep -q "$J1\|${J1:0:8}" "$T/send.log" &&
   grep -q "^FATAL ask ${J1:0:8} not queued: its topic aaaaaaaa was archived at 2026-11-15T16:22:00Z, so the placer would decline it (SPL-4955): re-raise the request on a live task" <<<"$out"; then
  pass "SPL-5671 an ask whose topic is archived is not queued (rc $rc): one FATAL line names the topic, its archived-at and the fix; its sender is told nothing"
else fail "SPL-5671 archived topic: rc $rc | $out | $(hubrow "$J1") | $(sends)"; fi
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J2" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J2")")" == queued ]] && ! grep -q 'WARN\|FATAL' <<<"$out" &&
  pass "SPL-5671 CONTROL: an ask on a live topic is queued, no WARN" || fail "SPL-5671 live topic: rc $rc | $out | $(hubrow "$J2")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J3" SPAWN_CLASS=bug ASK_DISCUSSION="$JD" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
r="$(hubrow "$J3")"
(( rc != 0 )) && [[ "$(jq -r .state <<<"$r")" == open && "$(jq -r '.discussion // ""' <<<"$r")" == "" ]] &&
  grep -q "^FATAL ask ${J3:0:8} not queued: its topic $JD was archived at" <<<"$out" &&
  pass "SPL-5671 an archived ASK_DISCUSSION on a live task is refused before the discussion is written" || fail "SPL-5671 ASK_DISCUSSION: rc $rc | $out | $r"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J4" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J4")")" == queued ]] &&
  [[ "$(grep -c "^WARN ask ${J4:0:8}: the archive state of topic aaaaaaaa could not be read: queued as before. flag provided but not defined: -topic$" <<<"$out")" == 1 ]] &&
  pass "SPL-5671 a failed read queues as before, one WARN with the read's last line" || fail "SPL-5671 failed read: rc $rc | $out | $(hubrow "$J4")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J5" SPAWN_CLASS=bug SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-older" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J5")")" == queued ]] &&
  [[ "$(grep -c "^WARN ask ${J5:0:8}: the spool binary or hub is too old to read the archive state of topic aaaaaaaa: queued as before$" <<<"$out")" == 1 ]] &&
  pass "SPL-5671 a binary or hub too old for the read queues as before, one WARN" || fail "SPL-5671 too old: rc $rc | $out | $(hubrow "$J5")"
# the queue view: J4 and J5 (aaaaaaaa, archived since) are marked, J2 (bbbbbbbb) is not; one read per topic
printf '#!/usr/bin/env bash\necho "$1" >>"%s"\nexec "%s" "$1"\n' "$T/archived-j.calls" "$T/bin/archived-j" >"$T/bin/archived-jc"; chmod +x "$T/bin/archived-jc"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-jc" 2>&1)"
if grep -q "^WARN ask ${J4:0:8} (position [0-9]*/3): its topic aaaaaaaa was archived at 2026-11-15T16:22:00Z, the placer will decline it: re-raise it on a live task" <<<"$out" &&
   grep -q "^WARN ask ${J5:0:8} (position [0-9]*/3): its topic aaaaaaaa was archived" <<<"$out" &&
   ! grep -q "WARN ask ${J2:0:8}" <<<"$out" && [[ "$(sort -u "$T/archived-j.calls" | wc -l)" == "$(wc -l <"$T/archived-j.calls")" ]]; then
  pass "SPL-5671 the queue view marks each queued row of an archived topic, not the live one; one read per topic"
else fail "SPL-5671 queue marks: $out | calls $(tr '\n' ' ' <"$T/archived-j.calls" 2>/dev/null)"; fi
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"
[[ "$(grep -c 'archive state of 3 queued ask(s) could not be read, so none of them is marked: flag provided but not defined: -topic' <<<"$out")" == 1 ]] &&
  ! grep -q 'was archived' <<<"$out" && grep -q "${J2:0:8}" <<<"$out" &&
  pass "SPL-5671 a failed read marks nothing in the queue view, one WARN says so" || fail "SPL-5671 queue failed read: $out"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"
! grep -q 'was archived\|archive state' <<<"$out" && pass "SPL-5671 SPAWN_QUEUE_ARCHIVED=0 skips the read" || fail "SPL-5671 skip: $out"
# SPL-7234: the enqueue reads the placer's topics (spl_spawn_place_archive_topics,
# SPL-7213): an ask on a live task whose SPAWN_PLACE brief's Topic: uuid is
# archived is refused; a spool task id on a brief line is not read.
# RED CONTROL: origin/master before SPL-7234 queues J6.
J6=56710006-0000-4000-8000-000000000006 J7=56710007-0000-4000-8000-000000000007
printf '%s\nTopic: %s\n' "$ES" "$JD" >"$T/briefs/arch-brief-topic.md"
printf '%s\nAsk-Topic: dispatch-aaaaaaaa\n' "$ES" >"$T/briefs/arch-brief-task.md"
put "$J6" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST, its brief names an archived topic"
put "$J7" c-002@box-desk dispatch-bbbbbbbb "SPAWN REQUEST, its brief names a task id"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J6" SPAWN_CLASS=bug SPAWN_PLACE=claude:arch-brief-topic SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J6")")" == open ]] &&
  grep -q "^FATAL ask ${J6:0:8} not queued: its topic $JD was archived at 2026-11-15T16:22:00Z, so the placer would decline it (SPL-4955)" <<<"$out" &&
  pass "SPL-7234 an ask whose SPAWN_PLACE brief's Topic: uuid is archived is not queued, one FATAL line names it" || fail "SPL-7234 brief topic: rc $rc | $out | $(hubrow "$J6")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$J7" SPAWN_CLASS=bug SPAWN_PLACE=claude:arch-brief-task SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-j" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$J7")")" == queued ]] && ! grep -q 'archived' <<<"$out" &&
  pass "SPL-7234 CONTROL: Ask-Topic: dispatch-<t8> on the brief is a task id, not read: queued" || fail "SPL-7234 task id: rc $rc | $out | $(hubrow "$J7")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# SPL-9039 (spec 153 3.21): a brief whose Topic:/Discussion: is a spool task
# uuid (version 5) ran UNMAPPED: the hub refused its lane row (c-370, c-372 on
# 2026-12-22). The enqueue resolves the lane's discussion through the hub's
# lane-topic read (the archive read's .topic): the brief's lines, then
# ASK_DISCUSSION, then its issue's discussions; it writes the one it found as
# the brief's first Discussion: line, or refuses with ONE FATAL line.
# RED CONTROL: on origin/master d84b2273f D1 queues and D2-D4 write no line.
D1=90390001-0000-4000-8000-000000000001 D2=90390002-0000-4000-8000-000000000002 D3=90390003-0000-4000-8000-000000000003
D4=90390004-0000-4000-8000-000000000004 D5=90390005-0000-4000-8000-000000000005 D6=90390006-0000-4000-8000-000000000006
DV5=3c40ab10-1135-5e7b-bb89-a925a9cd25f4 DOK=7c0de153-9039-4000-8000-000000009039 DR5=5d5d5d5d-1135-5e7b-bb89-a925a9cd9039
printf '#!/usr/bin/env bash\ncase "$1" in %s) echo "{\\"lanes\\":[],\\"topic\\":\\"%s\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' \
  "$DR5" "$DR5" >"$T/bin/archived-d"; chmod +x "$T/bin/archived-d"
DH=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\n'"$RL"
dbrief() { printf '# Lane brief: %s\n\n%s\n%s\n' "$1" "$DH" "$2" >"$T/briefs/$1.md"; }
dput() { put "$1" c-002@box-desk "$DV5" "SPAWN REQUEST $2"; }  # the ask on the spool task, as c-370's and c-372's
dline() { grep -m1 '^Discussion:' "$T/briefs/$1.md"; }
dbrief d-v5 "Topic: $DV5 (spool task, context only)"; dput "$D1" "v5 topic, nothing else"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D1" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v5 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D1")")" == open ]] && [[ "$(grep -c '^FATAL' <<<"$out")" == 1 ]] &&
  grep -q "^FATAL ask ${D1:0:8} not queued: brief $T/briefs/d-v5.md names $DV5 on its Topic: line, which is no hub discussion" <<<"$out" &&
  [[ -z "$(dline d-v5)" ]] &&
  pass "SPL-9039 a brief whose Topic: is a spool task uuid, with no ASK_DISCUSSION and no issue, is not queued: ONE FATAL line names the brief and the line" ||
  fail "SPL-9039 D1: rc $rc | $out | $(hubrow "$D1")"
dbrief d-v5-ask "Topic: $DV5"; dput "$D2" "v5 topic, ASK_DISCUSSION"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D2" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v5-ask ASK_DISCUSSION="$DOK" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
got="$(on pc '. "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"; li_discussion_named_in_brief "'"$T/briefs/d-v5-ask.md"'"' 2>&1)"
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D2")")" == queued && "$(dline d-v5-ask)" == "Discussion: $DOK" && "$got" == "$DOK" ]] &&
  [[ "$(sed -n 3p "$T/briefs/d-v5-ask.md")" == "Discussion: $DOK" ]] &&
  pass "SPL-9039 the v5 Topic: falls to ASK_DISCUSSION: queued, 'Discussion: <it>' written under the heading, the spawn's lane read (li_discussion_named_in_brief) now reads it" ||
  fail "SPL-9039 D2: rc $rc | $out | $(hubrow "$D2") | read '$got' | $(cat "$T/briefs/d-v5-ask.md")"
dbrief d-resolved "Topic: $DR5"; dput "$D3" "v5 topic the hub resolves (a dispatch-<topic8> relay hash)"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D3" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-resolved SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D3")")" == queued && "$(dline d-resolved)" == "Discussion: $DR5" ]] &&
  pass "SPL-9039 a version-5 Topic: the hub resolves is queued, the id it resolved to written as its Discussion: line" ||
  fail "SPL-9039 D3: rc $rc | $out | $(cat "$T/briefs/d-resolved.md")"
dbrief d-v4 "Topic: $DOK"; cp "$T/briefs/d-v4.md" "$T/d-v4.before"; dput "$D4" "v4 topic"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D4" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-v4 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D4")")" == queued ]] && cmp -s "$T/briefs/d-v4.md" "$T/d-v4.before" &&
  ! grep -q 'SPL-9039' <<<"$out" &&
  pass "SPL-9039 CONTROL: a Topic: uuid of another version is taken as the hub takes it: queued, no SPL-9039 line, the brief unchanged" ||
  fail "SPL-9039 D4: rc $rc | $out | $(cat "$T/briefs/d-v4.md")"
dbrief d-unread "Topic: $DV5"; dput "$D5" "v5 topic, the hub does not answer"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D5" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-unread SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-old" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$D5")")" == queued ]] &&
  [[ "$(grep -c "^WARN ask ${D5:0:8}: the hub did not answer whether $DV5 is a discussion: queued as before (SPL-9039)$" <<<"$out")" == 1 ]] &&
  pass "SPL-9039 a read the hub did not answer queues as before, one WARN" || fail "SPL-9039 D5: rc $rc | $out"
dbrief d-dry "Topic: $DV5"; cp "$T/briefs/d-dry.md" "$T/d-dry.before"; dput "$D6" "v5 topic, dry run"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$D6" SPAWN_CLASS=bug SPAWN_PLACE=claude:d-dry ASK_DISCUSSION="$DOK" DRY_RUN=1 SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && cmp -s "$T/briefs/d-dry.md" "$T/d-dry.before" && grep -q "^DRY_RUN would write 'Discussion: $DOK' into $T/briefs/d-dry.md" <<<"$out" &&
  pass "SPL-9039 DRY_RUN=1 names the Discussion: line it would write and leaves the brief alone" || fail "SPL-9039 D6: rc $rc | $out"
# the issue's discussions, last: the v5 one it links is skipped, the default one left out, the live one taken
printf '#!/usr/bin/env bash\necho "{\\"key\\":\\"$1\\",\\"default_discussion\\":\\"%s\\",\\"discussions\\":[{\\"task_id\\":\\"%s\\"},{\\"task_id\\":\\"%s\\"},{\\"task_id\\":\\"%s\\"}]}"\n' \
  "$DOK" "$DV5" "$DOK" "$DR5" >"$T/bin/issue-d"; chmod +x "$T/bin/issue-d"
printf '%s\n' "$DH" "Issue: SPL-77" "Topic: $DV5" >"$T/briefs/d-issue.md"
out="$(on pc '. "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"; spl_spawn_q_enqueue_discussion '"$D1"' "'"$T/briefs/d-issue.md"'"' SPAWN_DISCUSSION_ISSUE_CMD="$T/bin/issue-d" SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived-d" 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(dline d-issue)" == "Discussion: $DR5" && "$(head -1 "$T/briefs/d-issue.md")" == "Discussion: $DR5" ]] &&
  pass "SPL-9039 the issue's discussions: its spool task uuid skipped, the default one left out, the one the hub takes written on top of a brief with no heading" ||
  fail "SPL-9039 issue: rc $rc | $out | $(cat "$T/briefs/d-issue.md")"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# 40. SPL-4966 (spec 146, what-broke-20261106 section 7 item 3). A logged review
# seat's launch carries the review-seat mark, any other row's does not; a seat
# a hold stops 30 min alarms once, through both channels: the blocker names the
# seat and the hold, the #alerts post neither.
AS="$T/asks-seat.log"; printf '#!/usr/bin/env bash\ncat >>"%s"; echo seat-alert-1\n' "$AS" >"$T/bin/alert"; chmod +x "$T/bin/alert"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/alert-no"; printf '#!/usr/bin/env bash\nexit 11\n' >"$T/bin/send-no"; chmod +x "$T/bin/alert-no" "$T/bin/send-no"
Q40="$T/pc/spool/asks"
seat_clear() {  # no other queued row in the way, no alarm or wait state
  jq 'map(if .state == "queued" or .state == "acked" then .state = "done" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
  rm -f "$Q40/.place.seat-alarm" "$Q40/.place.seat-alarm.last" "$Q40/.place.wait" "$Q40/.place.last" "$AS" "$T/send.log" "$T/launch.log.seat"
  N40=$((N40 + 1))  # the stub takes an ask id once: each case its own
  K1="$(printf '40%06d-0000-4000-8000-000000000001' "$N40")"; K2="$(printf '40%06d-0000-4000-8000-000000000002' "$N40")"; K3="$(printf '40%06d-0000-4000-8000-000000000003' "$N40")"
}
seat_q() {  # ASK SLUG MIN_IN_LINE [HEADING]: queue SLUG as enqueue does, MIN minutes ago
  printf '# Lane brief: %s\nClass: bug\n%s\n' "${4:-R7 reviewer, review only}" "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $3 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
tick40() { on pc do_spl_spawn_place ASKS_ALERT_CMD="$T/bin/alert" LANES='[]' "$@" 2>&1; }
alarms() { grep -c 'review seat(s) held' "$T/send.log" 2>/dev/null; }
posts() { cat "$AS" 2>/dev/null | grep -c 'review seat(s) held'; }
N40=0
HOLD_CLASSES='silent box|vendor CLI missing|brief on another box|agy quota|weekly quota|window ceiling|box cordoned|disk|box health|CPU overflow|CI cap|other'

seat_clear; seat_q "$K1" k1-reviewer 0
tick40 LAUNCH_ID=c-541 >/dev/null
grep -q '^k1-reviewer BOX_PICK_REVIEW_SEAT=1$' "$T/launch.log.seat" && pass "40a. a logged review seat launches on the review-seat mark" || fail "40a. $(cat "$T/launch.log.seat")"
seat_clear; seat_q "$K1" k1-parser-reviewer 0 "fix the parser, commit and push"
out="$(tick40 LAUNCH_ID=c-541)"
grep -q '^k1-parser-reviewer BOX_PICK_REVIEW_SEAT=0$' "$T/launch.log.seat" && grep -q "first heading does not say review" <<<"$out" &&
  pass "40a. a coding lane named -reviewer is logged, and launches on the weekly mark" || fail "40a. forge: $(cat "$T/launch.log.seat") $out"
seat_clear; seat_q "$K2" k2-plain-fix 0
tick40 LAUNCH_ID=c-542 >/dev/null
grep -q '^k2-plain-fix BOX_PICK_REVIEW_SEAT=0$' "$T/launch.log.seat" && pass "40a. CONTROL any other row launches on the weekly mark" || fail "40a. control: $(cat "$T/launch.log.seat")"

seat_clear; seat_q "$K1" k1-reviewer 31
printf 'Issue: SPL-9001\nAuthor: c-982@box-a (claude)\n' >>"$T/briefs/k1-reviewer.md"
out="$(tick40 LAUNCH_HOLD_SLUG=k1-reviewer)"
[[ "$(alarms)" == 0 ]] && grep -q 'back in line' <<<"$out" && pass "40b. first HOLD of a seat 31 min in line: no hold was known at the check, nothing yet" || fail "40b. first: $(sends) | $out"
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "c-001 c-002 blocker spawn-queue .*ask ${K1:0:8} (claude:k1-reviewer), 3[0-9] min in line: waiting: grok weekly >= 90% on box-a" "$T/send.log" &&
  grep -q "^- ask ${K1:0:8}, 3[0-9] min in line, held by: weekly quota; reviews: SPL-9001 \"R7 reviewer, review only\"; seat: claude; author: c-982@box-a$" "$AS" &&
  grep -q "waiting: grok weekly >= 90% on box-a; reviews: SPL-9001 \"R7 reviewer, review only\"; seat: claude; author: c-982@box-a" "$T/send.log" &&
  pass "40c. the next tick: one blocker to the dispatch holder naming the hold, and one #alerts post; both name the issue, the thing, the seat's vendor and the author (SPL-6219)" || fail "40c. $(sends) | $(cat "$AS" 2>/dev/null)"
rm -f "$Q40/.place.seat-alarm.last"
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && pass "40d. the same seat, still held, past the alarm gap: no second alarm" || fail "40d. $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 29
tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null; tick40 LAUNCH_HOLD_SLUG=k1-reviewer >/dev/null
[[ "$(alarms)" == 0 && "$(posts)" == 0 ]] && pass "40e. CONTROL held but 29 min in line: no alarm" || fail "40e. $(sends)"
seat_clear; seat_q "$K2" k2-plain-fix 45
tick40 LAUNCH_HOLD_SLUG=k2-plain-fix >/dev/null; tick40 LAUNCH_HOLD_SLUG=k2-plain-fix >/dev/null
[[ "$(alarms)" == 0 ]] && pass "40e. CONTROL a row that is no logged seat, held 45 min: no alarm" || fail "40e. plain: $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick40 WINDOWS=40)"
[[ "$(alarms)" == 1 ]] && grep -q 'agent windows 40 >= the ceiling 40' "$T/send.log" && pass "40f. no launcher line, the window ceiling holds it: the alarm names the ceiling" || fail "40f. $(sends) | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
touch "$Q40/.place.last"
out="$(tick40 SPAWN_PLACE_GAP_MIN=10)"
[[ "$(alarms)" == 0 ]] && grep -q 'hold: the last placement started' <<<"$out" && pass "40g. CONTROL only the gap between launches holds it: a pace, no alarm" || fail "40g. $(sends) | $out"

seat_clear; seat_q "$K1" k1-reviewer 31; seat_q "$K3" k3-reviewer 33
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && grep -q 'SPAWN QUEUE: 2 review seat(s) held' "$T/send.log" && pass "40h. two seats due in one tick: one alarm naming both" || fail "40h. $(sends)"
seat_clear; seat_q "$K1" k1-reviewer 31
tick40 WINDOWS=40 >/dev/null
seat_q "$K3" k3-reviewer 33
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && pass "40i. a seat due inside the alarm gap waits for the next alarm" || fail "40i. $(sends)"
touch -d '31 minutes ago' "$Q40/.place.seat-alarm.last"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 2 ]] && grep -q "SPAWN QUEUE: 1 review seat(s) held.*ask ${K3:0:8}" "$T/send.log" && pass "40i. past the gap: it alarms, alone" || fail "40i. next: $(sends)"

seat_clear; seat_q "$K1" k1-reviewer 31
tick40 WINDOWS=40 SPAWN_QUEUE_SEND="$T/bin/send-no" ASKS_ALERT_CMD="$T/bin/alert-no" >/dev/null
[[ ! -s "$Q40/.place.seat-alarm" ]] && pass "40j. neither channel took it: not recorded" || fail "40j. $(cat "$Q40/.place.seat-alarm")"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 ]] && pass "40j. ... and the next tick retries it" || fail "40j. retry: $(sends)"
seat_clear; seat_q "$K1" k1-reviewer 31
tick40 WINDOWS=40 SPAWN_QUEUE_SEND="$T/bin/send-no" >/dev/null
[[ "$(posts)" == 1 && -s "$Q40/.place.seat-alarm" ]] && pass "40k. the blocker failed, #alerts took it: fired, recorded" || fail "40k. $(cat "$AS" 2>/dev/null)"
seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick40 WINDOWS=40 ASKS_ALERT_CMD="$T/bin/alert-no")"
[[ "$(alarms)" == 1 ]] && grep -q 'WARN the review-seat alarm did not post in #alerts' <<<"$out" && pass "40k. #alerts failed, the blocker went: fired, with a WARN" || fail "40k. alert: $(sends) | $out"
# A customer-style slug, and a hold line that names it, its brief path and a box:
# the blocker has them, the post has none. The post's seat lines are an allow-list:
# a ban list only finds what it guessed.
seat_clear; seat_q "$K1" acme-corp-portal-reviewer 31
printf '%s\t%s\t%s\n' "$K1" "$(date +%s)" "the launcher says acme-corp-portal-reviewer.md under /briefs/acme is held on box-acme" >"$Q40/.place.wait"
tick40 WINDOWS=40 >/dev/null
[[ "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "(claude:acme-corp-portal-reviewer), 3[0-9] min in line: the launcher says acme-corp-portal-reviewer.md under /briefs/acme" "$T/send.log" &&
  pass "40l. a customer-style slug and a hold line naming it reach the blocker" || fail "40l. blocker: $(sends)"
if grep -qiE 'acme|box-|/briefs' "$AS"; then fail "40l. the #alerts post carries the slug or the hold: $(cat "$AS")"
elif [[ "$(grep '^- ' "$AS" | grep -cvE "^- ask ${K1:0:8}, [0-9]+ min in line, held by: ($HOLD_CLASSES); reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$")" != 0 || "$(grep -c '^- ' "$AS")" != 1 ]]; then fail "40l. a seat line of the post is more than id8, minutes, a hold class and the brief's issue, heading, vendor, author: $(cat "$AS")"
else pass "40l. ... and not the #alerts post: its seat line is id8, minutes, a class of the fixed list and what the seat is"; fi
# 40m. SPL-6219 (owner HUM-10, msgs b8f1b546 and c97d462d): each seat line of the
# #alerts post says what the seat reviews: the brief's Issue: key and heading, the
# seat's vendor, the author lane when an Author: line names one. A brief this box
# cannot read says so. RED on origin/master f074057b5: its line ends at the hold class.
seat_clear; seat_q "$K1" k1-reviewer 31 "R7 reviewer for SPL-6213 (a signalled pre-push run ends INTERRUPTED), grok, code review only"
printf 'Issue: SPL-6213\nIssue-Role: shared\nAuthor: c-982@box-b (claude)\n' >>"$T/briefs/k1-reviewer.md"
seat_q "$K3" k3-reviewer 33 "R7 reviewer, no author line"
printf 'Issue: SPL-6214\n' >>"$T/briefs/k3-reviewer.md"
tick40 WINDOWS=40 >/dev/null
L1="- ask ${K1:0:8}, N min in line, held by: window ceiling; reviews: SPL-6213 \"R7 reviewer for SPL-6213 (a signalled pre-push run ends INTERRUPTED), grok, code review only\"; seat: claude; author: c-982@box-b"
L3="- ask ${K3:0:8}, N min in line, held by: window ceiling; reviews: SPL-6214 \"R7 reviewer, no author line\"; seat: claude"
seatlines() { sed -E 's/^(- ask [0-9a-f]{8}), 3[0-9] min in line/\1, N min in line/' "$AS" 2>/dev/null; }
[[ "$(posts)" == 1 ]] && grep -qxF -e "$L1" <(seatlines) && grep -qxF -e "$L3" <(seatlines) &&
  pass "40m. PROOF the #alerts seat lines name the issue key, the brief's heading, the seat's vendor and the author (none when no Author: line)" ||
  fail "40m. post: $(cat "$AS" 2>/dev/null)"
seat_clear; seat_q "$K1" k1-reviewer 31
rm -f "$T/briefs/k1-reviewer.md"
tick40 WINDOWS=40 >/dev/null
[[ "$(posts)" == 1 ]] && grep -qxF -e "- ask ${K1:0:8}, N min in line, held by: window ceiling; reviews: brief not on this box; seat: claude" <(seatlines) &&
  pass "40m. a brief not on this box: the line says so, never an empty field" || fail "40m. no brief: $(cat "$AS" 2>/dev/null)"
seat_clear

# 41. SPL-5686 (alerts panel task 5.5, owner poll 80d656c5): 19 review-seat
# alarms in 42 h were seats held by the CPU overflow hold ("no box below 200 %
# of its high"). A logged review seat now places under its own overflow mark
# (SPAWN_PLACE_SEAT_OVERFLOW / cnf env.box.fleet_load.review_seat_overflow_pct),
# its launch carries that mark; every other row still holds; the #alerts line
# names the hold class. The pick stub holds below PICK_ROOM_AT.
PL="$T/pick-ovf.log"
cat >"$T/bin/pick-ovf" <<'STUB'
#!/usr/bin/env bash
o="${BOX_PICK_OVERFLOW:-200}"
echo "BOX_PICK_OVERFLOW=$o BOX_PICK_REVIEW_SEAT=${BOX_PICK_REVIEW_SEAT:-0}" >>"$PICK_LOG"
if [ "$o" -ge "${PICK_ROOM_AT:-100000}" ]; then echo "pick=box-desk reason=every box is at or above its high mark; box-desk is the least past its band"
else echo "pick=hold reason=no box with a sample is below its overflow mark (${o}% of its high): queue the lane, spawn nothing"; fi
STUB
chmod +x "$T/bin/pick-ovf"
tick41() { rm -f "$PL" "$T/launch.log.ovf"; : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-ovf" PICK_LOG="$PL" PICK_ROOM_AT=300 "$@"; }

seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-561)"
grep -q 'k1-reviewer$' "$T/launch.log" && grep -q '^k1-reviewer BOX_PICK_OVERFLOW=300$' "$T/launch.log.ovf" &&
  [[ "$(alarms)" == 0 && "$(posts)" == 0 ]] && grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} launches on the review seats' overflow mark 300%" <<<"$out" &&
  pass "41a. PROOF a logged review seat 31 min in line under the CPU overflow hold: placed on its own mark 300%, the launch carries it, 0 review-seat alarms" ||
  fail "41a. alarms=$(alarms) posts=$(posts) launch=$(cat "$T/launch.log") ovf=$(cat "$T/launch.log.ovf" 2>/dev/null) | $out"
seat_clear; seat_q "$K2" k2-plain-fix 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-562)"
[[ ! -s "$T/launch.log" ]] && grep -q 'INFO hold: the fleet load target says hold reason=no box with a sample is below its overflow mark (200%' <<<"$out" &&
  pass "41b. CONTROL a row that is no logged seat, same hold: still held at the overflow mark" || fail "41b. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 31; seat_q "$K2" k2-plain-fix 40
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-563)"
[[ "$(grep -c . "$T/launch.log")" == 1 ]] && grep -q 'k1-reviewer$' "$T/launch.log" && [[ "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
  pass "41b. the seat behind a plain row is taken past the hold, the plain row stays queued" || fail "41b. behind: $(cat "$T/launch.log") | $(hubrow "$K2") | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 PICK_ROOM_AT=400)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 && "$(posts)" == 1 ]] && grep -q "^- ask ${K1:0:8}, 3[0-9] min in line, held by: CPU overflow; reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$" "$AS" &&
  grep -q "ask ${K1:0:8} (claude:k1-reviewer), 3[0-9] min in line: the fleet load target says hold" "$T/send.log" &&
  pass "41c. every box past the seats' own mark too: held, one alarm, its #alerts line names the hold class CPU overflow" || fail "41c. $(sends) | $(cat "$AS" 2>/dev/null) | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick41 LAUNCH_ID=c-564)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 ]] && ! grep -q 'BOX_PICK_OVERFLOW=300' "$PL" &&
  pass "41d. CONTROL no seat mark set (no cnf, no env): held as before, the pick never re-run" || fail "41d. $(cat "$T/launch.log") | $(cat "$PL") | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=150)"
[[ ! -s "$T/launch.log" ]] && grep -q "WARN the review seats' overflow mark '150' is not a whole % above the overflow mark 200: no pass" <<<"$out" &&
  pass "41d. a seat mark not above the overflow mark: no pass, one WARN" || fail "41d. low: $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-parser-reviewer 31 "fix the parser, commit and push"
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300)"
[[ ! -s "$T/launch.log" ]] && pass "41e. a coding lane named -reviewer (no review heading): held at the overflow mark" || fail "41e. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
printf 'env:\n  box:\n    fleet_load:\n      review_seat_overflow_pct: 300\n' >"$T/cnf41.yaml"
out="$(tick41 SPAWN_PLACE_CNF="$T/cnf41.yaml" LAUNCH_ID=c-565)"
grep -q 'k1-reviewer$' "$T/launch.log" && grep -q '^k1-reviewer BOX_PICK_OVERFLOW=300$' "$T/launch.log.ovf" &&
  pass "41f. the mark read from cnf env.box.fleet_load.review_seat_overflow_pct" || fail "41f. $(cat "$T/launch.log") | $out"
seat_clear; seat_q "$K1" k1-reviewer 31
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 WINDOWS=40)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 ]] && grep -q "held by: window ceiling; reviews: no Issue: line \"R7 reviewer, review only\"; seat: claude$" "$AS" &&
  pass "41g. CONTROL the window ceiling still holds a seat; its #alerts line says window ceiling" || fail "41g. $(cat "$T/launch.log") | $(cat "$AS" 2>/dev/null) | $out"
seat_clear
# 41p. SPL-6834 (ask d788a371: grok:c002-spec173-build-grok-panel-seat queued
# 6 h under the fleet-wide CPU overflow while a -reviewer queued later placed in
# minutes). A panel seat (-panel-seat, -panel-seat-<digits>,
# -panel-seat-<vendor>[-<suffix>], spl_spawn_place_seat_slug) gets the
# review-seat GO at enqueue (one bypass.tsv row) and passes the overflow hold
# like a -reviewer; its heading may say panel. -panel-seat-no-ui-swap, a panel
# slug of a coding kind and a plain coding slug stay unlogged and held.
PANEL_H="spec 173 build round plan - the PANEL seat, grok"
for ps in s173-panel-seat s173-panel-seat-grok-2 s173-panel-seat-3; do
  seat_clear; seat_q "$K1" "$ps" 31 "$PANEL_H"
  out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-566)"
  grep -q "$K1"$'\t'"$SEAT_GO" "$Q40/bypass.tsv" && [[ "$(jq -r '"\(.class) \(.flag // "")"' <<<"$(hubrow "$K1")")" == "feature bypass" ]] &&
    grep -q "$ps\$" "$T/launch.log" && grep -q "^$ps BOX_PICK_OVERFLOW=300\$" "$T/launch.log.ovf" &&
    grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} launches on the review seats' overflow mark 300%" <<<"$out" &&
    pass "41p. PROOF a panel seat $ps (heading says panel, not review): the review-seat GO is logged at enqueue, placed past the CPU overflow hold on 300%" ||
    fail "41p. $ps: bypass=$(grep -c "$K1" "$Q40/bypass.tsv") row=$(hubrow "$K1") launch=$(cat "$T/launch.log") ovf=$(cat "$T/launch.log.ovf" 2>/dev/null) | $out"
done
for ps in s173-panel-seat-no-ui-swap s173-plain-fix; do
  seat_clear; seat_q "$K2" "$ps" 31 "$PANEL_H"
  out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300 LAUNCH_ID=c-567)"
  ! grep -q "$K2" "$Q40/bypass.tsv" && [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
    pass "41p. CONTROL $ps is no seat: no GO logged, held at the overflow mark" ||
    fail "41p. control $ps: bypass=$(grep -c "$K2" "$Q40/bypass.tsv") launch=$(cat "$T/launch.log") | $out"
done
seat_clear; printf '# Lane brief: %s\nKind: simple_coding\nClass: bug\n%s\n' "$PANEL_H" "$ES" >"$T/briefs/s173-code-panel-seat.md"
put "$K3" c-002@box-desk dispatch-s173-code-panel-seat "SPAWN REQUEST s173-code-panel-seat"
on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=bug SPAWN_PLACE=claude:s173-code-panel-seat >/dev/null 2>&1
! grep -q "$K3" "$Q40/bypass.tsv" && [[ "$(jq -r .class <<<"$(hubrow "$K3")")" == bug ]] &&
  pass "41p. CONTROL a -panel-seat slug of Kind: simple_coding is no seat: no GO logged, stays a bug" || fail "41p. coding panel: $(hubrow "$K3")"
seat_clear; seat_q "$K1" s173-reviewer 31 "$PANEL_H"
out="$(tick41 SPAWN_PLACE_SEAT_OVERFLOW=300)"
[[ ! -s "$T/launch.log" ]] && grep -q "$K1"$'\t'"$SEAT_GO" "$Q40/bypass.tsv" &&
  pass "41p. CONTROL a -reviewer seat whose heading says only panel: logged, but held (panel is a panel seat's word only)" || fail "41p. reviewer panel heading: $(cat "$T/launch.log") | $out"
seat_clear
# 41h. SPL-6617 (c-317, SPL-6629): agy R7 seats queued as
# agy:hand-sat-...-reviewer held on sat past the seats' own mark (270% of a 90%
# high) on every tick, 278..547%, up to 238 min, while box-b had room and agy;
# 10 alarmed in a day. A logged review seat pinned to a box past the seats' mark
# now falls over to the fleet pick at that mark among the boxes with its
# vendor's CLI, and launches there (SPAWN_BOX; spawn-remote carries the brief).
# The stub: sat 296%, box-b 237%, both high 90; box-b has room below 264% of 90
# (237 < 90 * o / 100), and no agy CLI with TNK_AGY=0.
# Two ticks each: the alarm of a pinned seat comes from its hold line, written
# on the first tick. RED CONTROL: on origin/master 7f0c93aa3 41h holds on sat
# with 1 alarm (the first tick's check passed the seat on the fleet pick while
# the pin held it; the second alarms on the hold line) and 41k holds; the
# controls 41i and 41j pass on both trees.
cat >"$T/bin/pick-fall" <<'STUB'
#!/usr/bin/env bash
o="${BOX_PICK_OVERFLOW:-200}" k="${BOX_PICK_KIND:-}" nc=""
[ "$k" != agy ] || [ "${TNK_AGY:-1}" = 1 ] || nc="  no agy CLI"
echo "BOX sat  load5 47.4  cpus 16  ${SAT_PCT:-296}%  full  band 50..90 (box)${SAT_FLAG:-}"
echo "BOX box-b  load5 37.9  cpus 16  237%  full  band 50..90 (box)$nc"
if [ -z "$nc" ] && [ $((237 * 100)) -lt $((90 * o)) ]; then echo "pick=box-b reason=box-b is the least past its band"
else echo "pick=hold reason=no box with a sample is below its overflow mark (${o}% of its high): queue the lane, spawn nothing"; fi
STUB
chmod +x "$T/bin/pick-fall"
fall_q() {  # ASK VENDOR SLUG MIN HEADING: brief SLUG, queued pinned as VENDOR:hand-sat-SLUG, MIN minutes ago
  printf '# Lane brief: %s\nClass: bug\n%s\n' "$5" "$ES" >"$T/briefs/$3.md"
  put "$1" c-002@box-desk "dispatch-$3" "SPAWN REQUEST hand-sat-$3"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="$2:hand-sat-$3" >/dev/null 2>&1
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $4 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
tick41h() { : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-fall" SPAWN_PLACE_SEAT_OVERFLOW=300 SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON='{"hub":"ok","load":[]}' "$@"; }
seat_clear; fall_q "$K1" agy p41h-reviewer 31 "R7 reviewer for SPL-6617, review only"
out="$(tick41h LAUNCH_ID=a-591)"; cp "$T/launch.log" "$T/launch41h.1"
out+="$(tick41h LAUNCH_ID=a-593)"
grep -qx "agy auto $T $T/briefs/p41h-reviewer.md p41h-reviewer SPAWN_BOX=box-b" "$T/launch41h.1" && [[ ! -s "$T/launch.log" ]] &&
  [[ "$(alarms)" == 0 && "$(posts)" == 0 && "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-591@box-desk" ]] &&
  grep -q "ask ${K1:0:8} is a review seat pinned to sat: box sat at 296% is past its overflow mark (270%.*; it falls over to box-b" <<<"$out" &&
  pass "41h. PROOF an agy review seat pinned to sat at 296% (past its 270%), 31 min in line, box-b at 237% with agy: placed on box-b, 0 alarms" ||
  fail "41h. fall-over: launch=$(cat "$T/launch41h.1") then $(cat "$T/launch.log") alarms=$(alarms) | $(hubrow "$K1") | $out"
seat_clear; fall_q "$K1" agy p41h-reviewer 31 "R7 reviewer for SPL-6617, review only"
out="$(tick41h TNK_AGY=0)"
out+="$(tick41h TNK_AGY=0)"
[[ ! -s "$T/launch.log" && "$(alarms)" == 1 && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  grep -q "ask ${K1:0:8} is pinned to sat: box sat at 296% is past its overflow mark (270%" <<<"$out" && ! grep -q 'falls over' <<<"$out" &&
  pass "41i. CONTROL the same seat, box-b without the agy CLI: held on sat, one alarm (today's)" ||
  fail "41i. no agy on box-b: launch=$(cat "$T/launch.log") alarms=$(alarms) | $(hubrow "$K1") | $out"
seat_clear; fall_q "$K2" claude p41j-plain-fix 31 "fix the parser, commit and push"
out="$(tick41h)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
  grep -q "ask ${K2:0:8} is pinned to sat: box sat at 296% is past its overflow mark (180%" <<<"$out" && ! grep -q 'falls over' <<<"$out" &&
  pass "41j. CONTROL a non-review row pinned to sat at 296%, box-b with room: keeps its pin, held" ||
  fail "41j. plain pinned: launch=$(cat "$T/launch.log") | $(hubrow "$K2") | $out"
seat_clear; fall_q "$K1" claude p41k-reviewer 31 "R7 reviewer for SPL-6617, review only"
out="$(tick41h LAUNCH_ID=c-592)"
grep -qx "claude auto $T $T/briefs/p41k-reviewer.md p41k-reviewer SPAWN_BOX=box-b" "$T/launch.log" && [[ "$(alarms)" == 0 ]] &&
  grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} .*(pick box-b)" <<<"$out" &&
  pass "41k. a claude review seat pinned to sat at 296% under the CPU overflow hold: judged on box-b and launched on box-b, the same box (pick and launch agree)" ||
  fail "41k. pick/launch: launch=$(cat "$T/launch.log") alarms=$(alarms) | $(hubrow "$K1") | $out"
# 41l. R7 W1 of SPL-6636 (a-292): spl_spawn_place_dark_hold judged the pin
# before the row's _b, while the launch goes to _b. A fallen-over seat whose _b
# (box-b) gave no reply now holds on box-b; one whose pin (sat) gave no reply
# falls over and launches on the live box-b. RED on 86c9ebc05: the first
# launches on the silent box-b, the second holds on sat.
dark41() { printf '%s\t%s\t%s\t%s\t0\n' "$K1" "$1" "$(date +%s)" "$(date +%s)" >"$Q40/.place.dark"; }
seat_clear; fall_q "$K1" claude p41l-reviewer 31 "R7 reviewer for SPL-6617, review only"; dark41 box-b
out="$(tick41h SPAWN_PLACE_DARK_RETRY_MIN=30 LAUNCH_ID=c-594)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  grep -q "ask ${K1:0:8} is pinned to box-b, which gave no reply" <<<"$out" &&
  pass "41l. a review seat fallen over to box-b, box-b silent: held on box-b (its launch box), not tried" ||
  fail "41l. _b dark: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; fall_q "$K1" claude p41l-reviewer 31 "R7 reviewer for SPL-6617, review only"; dark41 sat
out="$(tick41h SPAWN_PLACE_DARK_RETRY_MIN=30 LAUNCH_ID=c-595)"
grep -qx "claude auto $T $T/briefs/p41l-reviewer.md p41l-reviewer SPAWN_BOX=box-b" "$T/launch.log" &&
  ! grep -q "ask ${K1:0:8} is pinned to sat, which gave no reply" <<<"$out" &&
  pass "41l. a review seat pinned to a silent sat past its mark: falls over and launches on the live box-b" ||
  fail "41l. pin dark: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
rm -f "$Q40/.place.dark"
# 41m. R7 W2 of SPL-6636 (a-292): only the overflow hold falls over. A review
# seat pinned to sat UNDER the seats' mark (6%) but held there by its weekly
# quota, a cordon or DISK stays held on sat while box-b has room. RED on
# 86c9ebc05: each falls over to box-b.
for c in "  claude weekly 96% >= 95%: not picked|weekly" "  CORDONED |cordon" "  DISK /mnt/data 88% >= 85%: not picked|DISK"; do
  seat_clear; fall_q "$K1" claude p41m-reviewer 31 "R7 reviewer for SPL-6617, review only"
  out="$(tick41h SAT_PCT=6 SAT_FLAG="${c%|*}" LAUNCH_ID=c-596)"
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
    grep -q "ask ${K1:0:8} is pinned to sat: box sat " <<<"$out" && ! grep -q 'falls over' <<<"$out" &&
    pass "41m. CONTROL a review seat pinned to sat at 6% held by ${c#*|}, box-b with room: stays held on sat" ||
    fail "41m. ${c#*|}: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
done
seat_clear
# 41n. SPL-6681: do_spl_box_pick does not judge agy quota, so an agy seat
# pinned to sat past the seats' mark fell over to a box whose agy was out of
# quota: ask ed432ce1 launched a-822 on the main box at 10:49Z on 2026-11-27, its agy out
# until 12-03, after a-761's blocker there was closed and it read steer (the placer's
# spawn-place cron.out: "falls over to <main box>", then "placed: a-822@<main box>", no hold).
# Now an agy seat (or a mistral one swapped to agy) never falls over to a box
# whose agy is out, steer or without the login: it holds on its pin. RED on
# 09907e786 (test only): steer is placed on box-b (the defect); out, no login
# and mistral->agy were already held on box-b by spl_spawn_place_agy_box_hold
# and fail only on the missing no-fall-over line. CONTROLS: box-b's agy in falls
# over (41h); a claude seat with box-b's agy out still falls over. The mistral
# row is written to the stub hub as queued before the enqueue refused a mistral
# review seat (a row queued earlier is still placed, spl_spawn_place_vendor).
WDM="$T/pc/spool/c-001/archive"
loadb() { printf '{"hub":"ok","load":[{"box":"box-b","here":false,"live":true,"busy_ids":%s,"clis":%s,"src":"box"}]}' "$1" "${2:-null}"; }
for c in 'steer|["c-394"]|null' 'out|["a-958"]|null' 'no login|["c-394"]|["claude"]'; do
  IFS='|' read -r cn busy clis <<<"$c"
  rm -rf "$WDM"; mkdir -p "$WDM"; [[ "$cn" == "no login" ]] || wdmsg a-958 box-b $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
  seat_clear; fall_q "$K1" agy p41n-reviewer 31 "R7 reviewer for SPL-6681, review only"
  out="$(tick41h LOAD_JSON="$(loadb "$busy" "$clis")" LAUNCH_ID=a-597)"
  out+="$(tick41h LOAD_JSON="$(loadb "$busy" "$clis")" LAUNCH_ID=a-598)"
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] && ! grep -q 'falls over' <<<"$out" &&
    grep -q "INFO no fall-over from sat to box-b for an agy seat: " <<<"$out" &&
    grep -q "ask ${K1:0:8} is pinned to sat: box sat at 296% is past its overflow mark (270%" <<<"$out" &&
    pass "41n. PROOF an agy review seat pinned to sat at 296%, box-b with room but its agy $cn: no fall-over, held on sat" ||
    fail "41n. agy $cn on box-b: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
done
rm -rf "$WDM"; mkdir -p "$WDM"; wdmsg a-958 box-b $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
seat_clear; fall_q "$K1" agy p41n-reviewer 31 "R7 reviewer for SPL-6681, review only"
jq --arg i "$K1" 'map(if .ask_id == $i then .placement = "mistral:hand-sat-p41n-reviewer" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
out="$(tick41h LOAD_JSON="$(loadb '["a-958"]')" SPAWN_PLACE_CNF="$T/none.yaml" LAUNCH_ID=a-599)"
out+="$(tick41h LOAD_JSON="$(loadb '["a-958"]')" SPAWN_PLACE_CNF="$T/none.yaml" LAUNCH_ID=a-599)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] && ! grep -q 'falls over' <<<"$out" &&
  grep -q "INFO no fall-over from sat to box-b for an agy seat: agy on box-b is at its quota limit" <<<"$out" &&
  pass "41n. a mistral review seat swapped to agy, pinned to sat at 296%, box-b's agy out: no fall-over, held on sat" ||
  fail "41n. mistral->agy, agy out on box-b: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; fall_q "$K1" claude p41n-reviewer 31 "R7 reviewer for SPL-6681, review only"
out="$(tick41h LOAD_JSON="$(loadb '["a-958"]')" LAUNCH_ID=c-599)"
grep -qx "claude auto $T $T/briefs/p41n-reviewer.md p41n-reviewer SPAWN_BOX=box-b" "$T/launch.log" && ! grep -q 'no fall-over' <<<"$out" &&
  pass "41n. CONTROL a claude review seat pinned to sat at 296%, box-b's agy out: falls over to box-b as before" ||
  fail "41n. claude seat, agy out on box-b: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
rm -rf "$WDM" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"
seat_clear
# 41q. SPL-7232: an UNPINNED agy review seat passed the CPU overflow hold on the
# fleet pick, which does not judge agy quota: ask 515c0c50 launched a-598 on
# the main box (sat's spawn-place cron.out, 2026-12-03: "review seat past the
# CPU overflow hold ... (pick <main box> ...)", then "placed: a-598@<main
# box>"), its agy out until 12-09 by a blocker of a lane closed minutes before.
# Now the pass also needs the picked box's agy in. RED before the fix: launched.
# CONTROL: box-b's agy in -> passes and launches as before.
unpin_q() {  # ASK SLUG: an agy review seat, no pin, 31 minutes in line
  printf '# Lane brief: R7 reviewer for SPL-7232, review only\nClass: bug\n%s\n' "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="agy:$2" >/dev/null 2>&1
  jq --arg i "$1" --argjson t "$(( $(date +%s) - 31 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
rm -rf "$WDM"; mkdir -p "$WDM"; wdmsg a-958 box-b $(( NOW + 155 * 3600 )) $(( NOW - 60 ))
seat_clear; unpin_q "$K1" p41q-reviewer
out="$(tick41h LOAD_JSON="$(loadb '["c-394"]')" LAUNCH_ID=a-600)"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  grep -q "INFO no review-seat pass on box-b for an agy seat: agy on box-b is at its quota limit until .*sent [0-9]*m ago by a closed lane)" <<<"$out" &&
  ! grep -q "review seat past the CPU overflow hold: ask ${K1:0:8}" <<<"$out" &&
  pass "41q. PROOF an unpinned agy review seat under the CPU overflow hold, the pick box-b, its agy out (a closed lane's blocker, 1 min old): held, not launched" ||
  fail "41q. unpinned agy seat, box-b out: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
rm -rf "$WDM" "$T/pc/spool/dispatch/vendor-probe/agy-limit-seen.tsv"
seat_clear; unpin_q "$K1" p41q-reviewer
out="$(tick41h LOAD_JSON="$(loadb '["c-394"]')" LAUNCH_ID=a-601)"
grep -qx "agy auto $T $T/briefs/p41q-reviewer.md p41q-reviewer" "$T/launch.log" &&
  grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} .*(pick box-b" <<<"$out" &&
  pass "41q. CONTROL the same seat, box-b's agy in: passes the CPU overflow hold and launches as before" ||
  fail "41q. unpinned agy seat, box-b in: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
# 41r. SPL-7239 (c-001@sat a04aa8d5, n=2): the fall-over never read the
# brief's box restriction or data rule. c-433 (ask ad96ff71, an R7 seat whose
# brief said "Box: <main box> ONLY" and Kind: secret) fell over from it at 311% to
# sat on 12-03, c-545 (a seat whose brief kept it on its box) on 12-01. A seat whose brief
# says "Box: <box> ONLY" (any case) or is under the data rule (Kind: secret,
# Data: secret, Data rule:) holds on its pin, its hold line says why. RED on
# origin/master 841e57764: each falls over to box-b. CONTROLS: "Box: sat"
# without ONLY falls over (41k as before); in one tick a box-only seat holds
# while a plain seat of the same vendor and pin falls over (the per vendor and
# box fall-over cache is no way around it).
for c in "Box: sat ONLY (owner order)|its brief says \"Box: sat ONLY\"" "box: **sat** only|its brief says \"box: **sat** only\"" \
  "Kind: secret|its brief is under the data rule (Kind: secret)" "Data: secret|its brief is under the data rule (Data: secret)" "Data rule: no keys in the brief|its brief is under the data rule (Data rule:)"; do
  seat_clear; ES="$ES"$'\n'"${c%|*}" fall_q "$K1" claude p41r-reviewer 31 "R7 reviewer for SPL-7239, review only"
  out="$(tick41h LAUNCH_ID=c-601)"
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] && ! grep -q 'falls over' <<<"$out" &&
    grep -qF "ask ${K1:0:8} is pinned to sat: box sat at 296% is past its overflow mark (270%" <<<"$out" &&
    grep -qF "; no fall-over: ${c#*|}" <<<"$out" &&
    pass "41r. PROOF a review seat pinned to sat at 296%, box-b with room, brief '${c%|*}': no fall-over, held on sat, the hold line says why" ||
    fail "41r. ${c%|*}: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
done
seat_clear; ES="$ES"$'\nBox: sat (preferred)' fall_q "$K1" claude p41r-reviewer 31 "R7 reviewer for SPL-7239, review only"
out="$(tick41h LAUNCH_ID=c-602)"
grep -qx "claude auto $T $T/briefs/p41r-reviewer.md p41r-reviewer SPAWN_BOX=box-b" "$T/launch.log" && ! grep -q 'no fall-over' <<<"$out" &&
  pass "41r. CONTROL a brief that says 'Box: sat' without ONLY falls over to box-b as before" ||
  fail "41r. Box without ONLY: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; ES="$ES"$'\nBox: sat ONLY' fall_q "$K1" claude p41r-reviewer 31 "R7 reviewer for SPL-7239, review only"
fall_q "$K2" claude p41r2-reviewer 31 "R7 reviewer for SPL-7239, review only"
out="$(tick41h LAUNCH_ID=c-603)"
grep -q "ask ${K1:0:8} is pinned to sat: .*; no fall-over: its brief says" <<<"$out" &&
  grep -q "ask ${K2:0:8} is a review seat pinned to sat: .*; it falls over to box-b" <<<"$out" &&
  [[ "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  pass "41r. CONTROL in one tick a box-only seat holds on sat while a plain claude seat pinned to sat falls over to box-b" ||
  fail "41r. mixed tick: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $(hubrow "$K2") | $out"
seat_clear

# SPL-6167 (bug round 33 row 01, rc01): a docs lane placed on an issue it
# does not own shares it. A Kind: specs_and_docs brief with an Issue: key and
# no Issue-Role: line gets `Issue-Role: shared` once the key's card is read
# (LI_HUB_CARD_CMD): an earlier lane's card (c-655's SPL-6086), a discussion
# card and a card with no scope line all share; RED on 5083f4cf9 (none was
# written). CONTROLS: a failed card read leaves the brief and logs one WARN; a
# coding brief, a brief with no Issue: line and one that has its Issue-Role:
# already are left and their card is never read.
cat >"$T/bin/card6167" <<'STUB'
#!/bin/sh
echo "$1" >>"$CARD_LOG"
[ "$CARD_SCOPE" = FAIL ] && exit 1
printf '## Source\n/t/fcf09921-8f21-4518-a117-f8ddb41bfff5\n\n## Restart\n- key: %s\n%s- spec: csi-spl-doc/specs/135-work-process\n' "$1" "$CARD_SCOPE"
STUB
chmod +x "$T/bin/card6167"
n6167=0
c6167() {  # NAME KIND ISSUE-LINE CARD-SCOPE(or FAIL) WANT(shared|none) WANT-READS [EXTRA-LINE]
  local id slug b out role
  n6167=$((n6167 + 1)); id="$(printf '6167%04x-0000-4000-8000-%012d' "$n6167" "$n6167")"; slug="docs6167-$1"; b="$T/briefs/$slug.md"
  printf '# Lane brief: spec 135 v0.2, the owner'"'"'s answers recorded (spec lane, docs only)\n\n%s\n%sClass: feature\nKind: %s\n%s' "$ES" "$3" "$2" "${7:-}" >"$b"
  put "$id" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST $slug"
  rm -f "$T/card6167.log"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="${id:0:8}" SPAWN_CLASS=bug SPAWN_PLACE="claude:$slug" \
    LI_HUB_CARD_CMD="$T/bin/card6167" CARD_LOG="$T/card6167.log" CARD_SCOPE="$4" 2>&1)"
  role=none; grep -qiE '^Issue-Role:[ ]*shared' "$b" && role=shared
  if [[ "$role" == "$5" && "$(grep -c . "$T/card6167.log" 2>/dev/null || echo 0)" == "$6" ]] && grep -q "^OK ask ${id:0:8} queued" <<<"$out" &&
     [[ "$5" == none || "$(grep -ciE '^Issue-Role:' "$b")" == 1 ]]; then
    printf '%s\n' "$out"; return 0
  fi
  echo "c6167 $1: role=$role want=$5 reads=$(cat "$T/card6167.log" 2>/dev/null | tr '\n' ' ') want=$6 | $(tr '\n' '|' <"$b") | $out"
  return 1
}
I6167=$'Issue: SPL-6086\n'
out="$(c6167 c655 specs_and_docs "$I6167" $'- scope: the brief of lane c-259\n' shared 1)" &&
  grep -q 'INFO ask 6167.*SPL-6086 is not this lane.s own issue.*Issue-Role: shared written' <<<"$out" &&
  pass "SPL-6167 c655: a specs_and_docs brief on an earlier lane's key (card 'scope: the brief of lane c-259'): Issue-Role: shared written, card read once" ||
  fail "SPL-6167 c655: $out"
out="$(c6167 disc specs_and_docs "$I6167" $'- scope: the topic\n- Taken by: c-002\n' shared 1)" &&
  pass "SPL-6167 disc: a discussion key (card 'scope: the topic' + Taken by:) is shared" || fail "SPL-6167 disc: $out"
out="$(c6167 nomark specs_and_docs "$I6167" '' shared 1)" &&
  pass "SPL-6167 nomark: a card with no scope line is shared" || fail "SPL-6167 nomark: $out"
out="$(c6167 hubfail specs_and_docs "$I6167" FAIL none 1)" &&
  [[ "$(grep -c "WARN ask 6167.*the card of SPL-6086 could not be read: brief .* left as it is" <<<"$out")" == 1 ]] &&
  pass "SPL-6167 hubfail: CONTROL a failed card read leaves the brief as it is, one WARN line, the ask still queued" || fail "SPL-6167 hubfail: $out"
out="$(c6167 coding simple_coding "$I6167" $'- scope: the brief of lane c-259\n' none 0)" &&
  pass "SPL-6167 coding: CONTROL a simple_coding brief is unchanged, its card never read" || fail "SPL-6167 coding: $out"
out="$(c6167 noissue specs_and_docs '' $'- scope: the topic\n' none 0)" &&
  pass "SPL-6167 noissue: CONTROL a docs brief with no Issue: line (the placer files its issue) is unchanged, no card read" || fail "SPL-6167 noissue: $out"
out="$(c6167 hasrole specs_and_docs "$I6167" $'- scope: the topic\n' none 0 $'Issue-Role: owner\n')" &&
  pass "SPL-6167 hasrole: CONTROL a brief that has an Issue-Role: line already is unchanged, no card read" || fail "SPL-6167 hasrole: $out"

# SPL-6181 (bug round 34 row 02, rc02; b33-01 R7 N3): the enqueue writes
# `Issue-Role: shared` on a line of its own. A brief whose last line has no
# newline got the line glued to it, so the ^-anchored greps (the enqueue's
# guard, li_review_lane at the exit gate) missed it and a re-queue appended a
# second one; RED on 31a976ffb (nonl, lastln, twice). CONTROL nl: a brief that
# ends in a newline gets the line and no blank line before it.
L6181='You write a SPEC change, no code.'
n6181=0
b6181() {  # NAME NL(1|0) -> the brief path; NL=0 drops the final newline
  local b="$T/briefs/docs6181-$1.md"
  printf '# Lane brief: spec 135 v0.3 (spec lane, docs only)\n\n%s\nIssue: SPL-6086\nClass: feature\nKind: specs_and_docs\n\n%s' "$ES" "$L6181" >"$b"
  [[ "$2" == 0 ]] || printf '\n' >>"$b"
  printf '%s\n' "$b"
}
q6181() {  # NAME -> enqueue a new ask of placement docs6181-NAME; rc 0 when it queued
  local id out
  n6181=$((n6181 + 1)); id="$(printf '6181%04x-0000-4000-8000-%012d' "$n6181" "$n6181")"
  put "$id" c-002@box-desk "$OWNER_TOPIC" "SPAWN REQUEST docs6181-$1"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="${id:0:8}" SPAWN_CLASS=bug SPAWN_PLACE="claude:docs6181-$1" \
    LI_HUB_CARD_CMD="$T/bin/card6167" CARD_LOG="$T/card6181.log" CARD_SCOPE=$'- scope: the brief of lane c-259\n' 2>&1)"
  grep -q "^OK ask ${id:0:8} queued" <<<"$out" || { echo "q6181 $1: $out"; return 1; }
}
b="$(b6181 nl 1)"; out="$(q6181 nl)" &&
  [[ "$(tail -n2 "$b")" == "$L6181"$'\nIssue-Role: shared' && "$(grep -ciE '^Issue-Role:[ ]*shared$' "$b")" == 1 ]] &&
  pass "SPL-6181 nl: CONTROL a brief ending in a newline gets Issue-Role: shared as its next line, no blank line" ||
  fail "SPL-6181 nl: $(tr '\n' '|' <"$b") | $out"
b="$(b6181 nonl 0)"; out="$(q6181 nonl)" &&
  [[ "$(grep -ciE '^Issue-Role:[ ]*shared$' "$b")" == 1 && -z "$(tail -c1 "$b")" ]] &&
  pass "SPL-6181 nonl: a brief with no final newline gets Issue-Role: shared on a line of its own" ||
  fail "SPL-6181 nonl: $(tr '\n' '|' <"$b") | $out"
[[ "$(grep -cxF -- "$L6181" "$b")" == 1 ]] &&
  pass "SPL-6181 lastln: the brief's last line is unchanged (nothing glued to it)" ||
  fail "SPL-6181 lastln: $(tr '\n' '|' <"$b")"
out="$(q6181 nonl)" && [[ "$(grep -ciE 'Issue[- ]Role' "$b")" == 1 ]] &&
  pass "SPL-6181 twice: a re-queue of the same brief appends no second Issue-Role: line" ||
  fail "SPL-6181 twice: $(tr '\n' '|' <"$b") | $out"


# 42. no review seat goes to mistral (owner HUM-10, t1 91992830, msgs 65a45673
# + 591ca574, 2026-11-24: "remove mistral from the review for all"). APP_PATH
# has no cnf here, so mistral_review_allowed reads false, as on the real cnf.
# COUNTING: every review shape (Kind: review / reviews / code_review, a
# -reviewer / -review / -panel-seat-<vendor>-<n> / -panel-<vendor> slug) is
# refused at enqueue, n = the shapes queued. RED CONTROL: the same placements
# with mistral_review_allowed true all queue. A review row queued before the
# rule launches its cross-vendor heir: agy for a claude author, grok for an agy
# author and for a secret-class brief
# (the review precedence agy -> grok -> claude, SPL-8301; claude before it),
# never mistral.
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf 'Kind: review\nAuthor: c-741@box-desk\nReview the plan.\n%s\n' "$ES" >"$T/briefs/rv42-kind-review.md"
printf 'Kind: reviews\nAuthor: c-741@box-desk\nReview the plan.\n%s\n' "$ES" >"$T/briefs/rv42-kind-reviews.md"
printf 'Kind: code_review\nAuthor: c-741@box-desk\nReview the diff.\n%s\n' "$ES" >"$T/briefs/rv42-kind-code.md"
for sl in rv42-spl9-mistral-reviewer rv42-r1-2-mistral-review rv42-s9-plan-panel-seat-mistral-2 rv42-s9-panel-mistral; do
  printf 'Kind: specs_and_docs\nAuthor: c-741@box-desk\nRead-only seat on the plan of c-741.\n%s\n' "$ES" >"$T/briefs/$sl.md"
done
printf 'Kind: specs_and_docs\nAuthor: a-742@box-desk\nR7 review of a-742.\n%s\n' "$ES" >"$T/briefs/rv42-agy-author-reviewer.md"
printf 'Kind: secret\nAuthor: c-743@box-desk\nR7 review of c-743, the key handling.\n%s\n' "$ES" >"$T/briefs/rv42-sec-reviewer.md"
printf 'Kind: specs_and_docs\nWrite the operator guide for the desk.\n%s\n' "$ES" >"$T/briefs/rv42-docs-guide.md"
n42=0 ctl42="" i42=0
for sl in rv42-kind-review rv42-kind-reviews rv42-kind-code rv42-spl9-mistral-reviewer rv42-r1-2-mistral-review rv42-s9-plan-panel-seat-mistral-2 rv42-s9-panel-mistral; do
  i42=$((i42 + 1)); id="$(printf '42%06x-0000-4000-8000-%012d' "$i42" "$i42")"
  put "$id" c-002@box-desk "dispatch-91992830-$sl" "SPAWN REQUEST $sl"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE="mistral:$sl" 2>&1)"; rc=$?
  if [[ $rc -eq 0 || "$(jq -r .state <<<"$(hubrow "$id")")" != open ]] || ! grep -q "FATAL SPAWN_PLACE=mistral:$sl refused: mistral sits on no review (.*owner HUM-10 t1 91992830 msgs 65a45673, 591ca574: mistral sits on no review); place it as agy:$sl" <<<"$out"; then
    n42=$((n42 + 1)); echo "  42 queued or wrong: $sl rc=$rc $out"
  fi
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE="mistral:$sl" SPAWN_PLACE_CNF="$T/review-on.yaml" 2>&1)"; rc=$?
  [[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$id")")" == queued ]] || ctl42+=" $sl"
done
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
[[ "$n42" == 0 ]] && pass "42. 0 of 7 review shapes queue as mistral: each enqueue is refused, naming the owner order and the heir" || fail "42. $n42 of 7 review shapes queued as mistral"
[[ -z "$ctl42" ]] && pass "42. control: mistral_review_allowed true queues all 7 of the same placements" || fail "42. control:$ctl42"
id=42ffff01-0000-4000-8000-000000000001
put "$id" c-002@box-desk dispatch-91992830-docs "SPAWN REQUEST rv42-docs-guide"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE=mistral:rv42-docs-guide 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .state <<<"$(hubrow "$id")")" == queued ]] && pass "42. a mistral docs-writing lane (no review) still queues" || fail "42. docs lane: rc=$rc $out"
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
i42=16
for r in "rv42-spl9-mistral-reviewer a-751 agy" "rv42-s9-plan-panel-seat-mistral-2 a-752 agy" "rv42-agy-author-reviewer g-753 grok" "rv42-sec-reviewer g-754 grok"; do
  read -r sl lid want <<<"$r"
  i42=$((i42 + 1)); id="$(printf '42%06x-0000-4000-8000-%012d' "$i42" "$i42")"
  put "$id" c-002@box-desk "dispatch-91992830-$sl" "SPAWN REQUEST $sl"
  on pc do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=bug SPAWN_KIND=specs_and_docs SPAWN_PLACE="mistral:$sl" SPAWN_PLACE_CNF="$T/review-on.yaml" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$lid" 2>&1)"
  [[ "$(jq -r .reason <<<"$(hubrow "$id")")" == "placed: $lid@box-desk" ]] &&
    grep -q "^$want auto $T $T/briefs/$sl.md $sl$" "$T/launch.log" && ! grep -q '^mistral ' "$T/launch.log" &&
    grep -q "placed as mistral, launched as $want: mistral sits on no review" <<<"$out" &&
    pass "42. a mistral review row queued before the rule ($sl) launches $want, never mistral" ||
    fail "42. heir $sl: want $want: $out | $(cat "$T/launch.log") | $(hubrow "$id")"
done

# 42c. SPL-8301 (owner HUM-10, t1 45c362c9, 2026-12-17, msgs 27448ba2 and
# 257dda42: "the ordre of presedence is as follows: agy-grok-claude", "do not
# ask me what to do if the fucking quota of an agent has ended - USE THE NEXT
# ONE"). The incident: a grok R7 seat (SPL-8156 r2) hit grok's weekly limit
# and the dispatcher asked the owner. A review seat whose vendor is out goes to
# the first vendor of agy -> grok -> claude that is in, no question asked:
#   1. grok held at its weekly mark -> launched as agy, the same tick
#   2. grok and agy held -> claude (the last step, on a claude author too)
#   3. an agy author: grok held -> claude (agy, the author's vendor, skipped)
#   4. a fresh S2 kind=limit verdict on a live g- lane -> launched as agy, grok
#      never tried (before the launch)
#   5. every step held -> the seat holds, queued, as before
#   CONTROL 6: a coding row (no review) placed as grok, grok held -> it holds,
#      no other vendor launched
# RED on origin/master 7d19071cb: 1-4 hold the seat (no second launch line).
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
printf '# Lane brief: the cross-vendor R7 reviewer of c-861\nKind: code_review\nAuthor: c-861@box-desk\nReview only.\n%s\n' "$ES" >"$T/briefs/pr42c-c861-reviewer.md"
printf '# Lane brief: the cross-vendor R7 reviewer of a-862\nKind: code_review\nAuthor: a-862@box-desk\nReview only.\n%s\n' "$ES" >"$T/briefs/pr42c-a862-reviewer.md"
printf '# Lane brief: fix the parser\nKind: complex_coding\nFix it, commit and push.\n%s\n' "$ES" >"$T/briefs/pr42c-code.md"
i42c=0
p42c() {  # SLUG PLACEMENT_VENDOR LAUNCH_ID [env...]: queue the row, run one tick; sets id42c and out (never call it in $( ))
  local sl="$1" v="$2" lid="$3"; shift 3
  i42c=$((i42c + 1)); id42c="$(printf '42c%05x-0000-4000-8000-%012d' "$i42c" "$i42c")"
  put "$id42c" c-002@box-desk "dispatch-45c362c9-$sl" "SPAWN REQUEST $sl"
  on pc do_spl_spawn_enqueue ASK_ID="$id42c" SPAWN_CLASS=bug SPAWN_PLACE="$v:$sl" >/dev/null 2>&1
  rm -f "$T/pc/spool/asks/.place.last" "$T/pc/spool/asks/.place.wait"; : >"$T/launch.log"
  out="$(on pc do_spl_spawn_place LAUNCH_ID="$lid" LANE_MIX_INSTANCE=0 "$@" 2>&1)" || true
}
st42c() { jq -r '"\(.state) \(.reason // "")"' <<<"$(hubrow "$id42c")"; }
lv42c() { cut -d' ' -f1 "$T/launch.log" | paste -sd' ' -; }
p42c pr42c-c861-reviewer grok a-871 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "done placed: a-871@box-desk" && "$(lv42c)" == "grok agy" ]] &&
  grep -q "review seat launched as grok came back waiting: grok weekly >= 90% on box-a .*; the next vendor of the review precedence agy -> grok -> claude, agy, takes the seat, nobody is asked (SPL-8301)" <<<"$out" &&
  pass "42c.1 a grok review seat held at grok's weekly mark is launched as agy in the same tick, nobody asked" ||
  fail "42c.1 want grok then agy, placed: $(st42c) | launches: $(lv42c) | $out"
p42c pr42c-c861-reviewer grok c-872 LAUNCH_HOLD_VENDORS="grok agy"
[[ "$(st42c)" == "done placed: c-872@box-desk" && "$(lv42c)" == "grok agy claude" ]] &&
  pass "42c.2 grok and agy held: claude, the last step, takes the seat (a claude author too)" ||
  fail "42c.2 want grok agy claude, placed: $(st42c) | launches: $(lv42c) | $out"
p42c pr42c-a862-reviewer grok c-873 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "done placed: c-873@box-desk" && "$(lv42c)" == "grok claude" ]] &&
  pass "42c.3 an agy author: grok held -> claude, agy (the author's vendor) skipped" ||
  fail "42c.3 want grok claude, placed: $(st42c) | launches: $(lv42c) | $out"
mkdir -p "$T/pc/spool/dispatch/wd/ctx1/g-874"; echo 'HIT S2 kind=limit You hit your weekly limit' >"$T/pc/spool/dispatch/wd/ctx1/g-874/out.s2"
p42c pr42c-c861-reviewer grok a-875
rm -rf "$T/pc/spool/dispatch/wd/ctx1/g-874"
[[ "$(st42c)" == "done placed: a-875@box-desk" && "$(lv42c)" == "agy" ]] &&
  grep -q "review seat placed as grok, goes on as agy: grok out: g-874 S2 kind=limit .*nobody is asked (SPL-8301)" <<<"$out" &&
  pass "42c.4 a fresh S2 kind=limit verdict on a g- lane: the grok seat launches as agy, grok never tried" ||
  fail "42c.4 want agy only, placed: $(st42c) | launches: $(lv42c) | $out"
p42c pr42c-c861-reviewer grok c-876 LAUNCH_HOLD_VENDORS="grok agy claude"
[[ "$(st42c)" == "queued " && "$(lv42c)" == "grok agy claude" ]] &&
  grep -q "waiting: claude weekly" "$T/pc/spool/asks/.place.wait" &&
  pass "42c.5 every step held: the seat holds, queued, the last reason in .place.wait" ||
  fail "42c.5 want queued after grok agy claude: $(st42c) | launches: $(lv42c) | $(cat "$T/pc/spool/asks/.place.wait" 2>/dev/null) | $out"
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
p42c pr42c-code grok c-877 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "queued " && "$(lv42c)" == "grok" ]] &&
  pass "42c.6 control: a coding row placed as grok, grok held -> it holds, no other vendor launched" ||
  fail "42c.6 control: $(st42c) | launches: $(lv42c) | $out"
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 42d. SPL-8301 R7 (c-293, W1 and W2 on 14e8ec28c). The vendor of a review seat
# is judged on the box it launches on, before the pin and the agy box holds:
#   1. grok pinned to sat, sat at grok's weekly mark -> agy on sat (W1)
#   2. agy pinned to sat, sat's agy at its limit -> grok on sat (W1)
#   3. as 1, sat's agy at its limit too -> claude on sat, never agy (W2)
#   4. unpinned, the launcher holds grok, the pick names sat, sat's agy at its
#      limit, this box's agy in -> agy on this box (W2)
#   5. as 4, this box full -> claude, never agy
#   6. pinned to sat, every step out there -> no launch, queued, the why kept
#   CONTROL 7: a coding row pinned as in 1 -> held, no other vendor
# RED on 14e8ec28c: 1, 2, 3 hold; 4 launches agy with no SPAWN_BOX, 5 too.
cat >"$T/bin/pick-pin42" <<'STUB'
#!/usr/bin/env bash
k="${BOX_PICK_KIND:-}"; w="${k:+  $k weekly 10%}"
[[ " ${OUT42:-} " != *" $k "* || -z "$k" ]] || w="  $k weekly 100% >= 90%: not picked"
echo "BOX sat  load5 1.0  cpus 16  6%  under  band 70..90 (box)$w"
echo "BOX box-desk  load5 1.0  cpus 16  ${DESK42:-6%  under}  band 50..85 (box)"
echo "pick=sat reason=sat is under its band"
STUB
chmod +x "$T/bin/pick-pin42"
L42="$(load '["a-958","c-394"]')"
t42d() { p42c "$@" SPAWN_PLACE_PICK_CMD="$T/bin/pick-pin42" SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$L42"; }
lb42d() { awk '{ b = "-"; if (match($0, /SPAWN_BOX=[^ ]+/)) b = substr($0, RSTART + 10, RLENGTH - 10); printf "%s%s@%s", (NR > 1 ? " " : ""), $1, b }' "$T/launch.log"; }
clr42d() { jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"; }
agyout42() { mkdir -p "$WDM"; wdmsg a-958 sat $(( $(date +%s) + 155 * 3600 )) $(( $(date +%s) - 60 )); }
rm -rf "$WDM"
t42d hand-sat-pr42c-c861-reviewer grok a-881 OUT42=grok
[[ "$(st42c)" == "done placed: a-881@box-desk" && "$(lb42d)" == "agy@sat" ]] &&
  grep -q "review seat placed as grok, goes on as agy: grok out: box sat grok weekly 100%" <<<"$out" &&
  pass "42d.1 a grok review seat pinned to sat at grok's weekly mark: launched as agy on sat" ||
  fail "42d.1 want agy@sat: $(st42c) | $(lb42d) | $out"
clr42d; agyout42
t42d hand-sat-pr42c-c861-reviewer agy g-882
[[ "$(st42c)" == "done placed: g-882@box-desk" && "$(lb42d)" == "grok@sat" ]] &&
  pass "42d.2 an agy review seat pinned to sat, sat's agy at its limit: launched as grok on sat" ||
  fail "42d.2 want grok@sat: $(st42c) | $(lb42d) | $out"
clr42d
t42d hand-sat-pr42c-c861-reviewer grok c-883 OUT42=grok
[[ "$(st42c)" == "done placed: c-883@box-desk" && "$(lb42d)" == "claude@sat" ]] &&
  pass "42d.3 grok and agy both out on the pinned box: claude on sat, agy never launched there" ||
  fail "42d.3 want claude@sat: $(st42c) | $(lb42d) | $out"
clr42d
t42d pr42c-c861-reviewer grok a-884 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "done placed: a-884@box-desk" && "$(lb42d)" == "grok@- agy@box-desk" ]] &&
  pass "42d.4 unpinned, grok held by the launcher, the pick names sat with its agy at its limit: agy on box-desk, whose agy is in" ||
  fail "42d.4 want grok@- agy@box-desk: $(st42c) | $(lb42d) | $out"
clr42d
t42d pr42c-c861-reviewer grok c-885 LAUNCH_HOLD_VENDORS=grok DESK42="180%  full"
[[ "$(st42c)" == "done placed: c-885@box-desk" && "$(lb42d)" == "grok@- claude@-" ]] &&
  pass "42d.5 as 42d.4 with box-desk full: claude, no agy launch on sat" ||
  fail "42d.5 want grok@- claude@-: $(st42c) | $(lb42d) | $out"
clr42d
t42d hand-sat-pr42c-c861-reviewer grok c-886 OUT42="grok claude"
[[ "$(st42c)" == "queued " && -z "$(lb42d)" ]] && grep -q "grok weekly 100%" "$T/pc/spool/asks/.place.wait" &&
  pass "42d.6 every step out on the pinned box: nothing launched, queued, the why in .place.wait" ||
  fail "42d.6 want queued, no launch: $(st42c) | $(lb42d) | $out"
clr42d; rm -rf "$WDM"
t42d hand-sat-pr42c-code grok c-887 OUT42=grok
[[ "$(st42c)" == "queued " && -z "$(lb42d)" ]] &&
  pass "42d.7 control: a coding row pinned to sat at grok's weekly mark: held, no other vendor" ||
  fail "42d.7 control: $(st42c) | $(lb42d) | $out"
clr42d

# 42b. SPL-7604 (owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4): the data
# rule at enqueue. A placement whose kind is secret or orchestration, or whose
# brief carries a data-rule marker, queues as claude, grok, mistral or agy;
# as qwen or codex it is refused (one FATAL line naming the rule, the ask
# stays open). RED on the parent: no qwen placement was refused.
printf 'Kind: secret\nRotate the key handling.\n%s\n' "$ES" >"$T/briefs/dr42-sec.md"
printf 'Kind: orchestration\nDispatch the queue.\n%s\n' "$ES" >"$T/briefs/dr42-orch.md"
printf 'Kind: specs_and_docs\nData: secret\nDocument the key rotation.\n%s\n' "$ES" >"$T/briefs/dr42-data.md"
i42=40 bad42=""
for r in "agy:dr42-sec queued" "agy:dr42-orch queued" "agy:dr42-data queued" "claude:dr42-sec queued" \
         "qwen:dr42-sec refused" "qwen:dr42-orch refused" "qwen:dr42-data refused" "codex:dr42-sec refused"; do
  read -r pl want <<<"$r"
  i42=$((i42 + 1)); id="$(printf '42%06x-0000-4000-8000-%012d' "$i42" "$i42")"
  put "$id" c-002@box-desk "dispatch-spl7604-${pl//:/-}" "SPAWN REQUEST $pl"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$id" SPAWN_CLASS=bug SPAWN_PLACE="$pl" 2>&1)"; rc=$?
  st="$(jq -r .state <<<"$(hubrow "$id")")"
  case "$want" in
    queued) [[ $rc -eq 0 && "$st" == queued ]] || bad42+=" [$pl rc=$rc state=$st]" ;;
    refused) [[ $rc -ne 0 && "$st" == open ]] && grep -q "FATAL SPAWN_PLACE=$pl refused: the brief is under the data rule (.*): claude, grok, mistral or agy only; place it as claude:${pl#*:}" <<<"$out" ||
               bad42+=" [$pl rc=$rc state=$st $out]" ;;
  esac
done
[[ -z "$bad42" ]] && pass "42b. data rule at enqueue: agy (and claude) placements of secret, orchestration and Data: secret briefs queue; qwen and codex are refused" ||
  fail "42b. data rule at enqueue:$bad42"
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 43. SPL-6521 (c-001 msg c8f572be): a logged review seat PINNED to a box
# (hand-<box>-...-reviewer) held at the box's overflow mark (200% of its high)
# in spl_spawn_place_pin_hold and never reached the seats' own mark (SPL-5686),
# so four seats on sat at 236..247% needed a hand placement. Now a pinned seat
# is judged at its own mark too. sat's high is 90: 200% = 180%, 300% = 270%.
# RED CONTROL: on the parent 43a holds with "pinned to sat ... (180%".
cat >"$T/bin/pick-pin" <<'STUB'
#!/usr/bin/env bash
[ -z "${PICK_BOXES:-}" ] || echo "$PICK_BOXES"
o="${BOX_PICK_OVERFLOW:-200}"
if [ "$o" -ge "${PICK_ROOM_AT:-0}" ]; then echo "pick=sat reason=sat is the least past its band"
else echo "pick=hold reason=no box with a sample is below its overflow mark (${o}% of its high): queue the lane, spawn nothing"; fi
STUB
chmod +x "$T/bin/pick-pin"
SAT247="BOX sat  load5 39.57  cpus 16  247%  full  band 50..90 (box)"
SAT310="BOX sat  load5 49.6  cpus 16  310%  full  band 50..90 (box)"
pin_q() {  # ASK SLUG HEADING: brief SLUG, queued pinned as claude:hand-sat-SLUG
  printf '# Lane brief: %s\nClass: bug\n%s\n' "$3" "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST hand-sat-$2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:hand-sat-$2" >/dev/null 2>&1
}
tick43() { rm -f "$T/launch.log.ovf"; : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-pin" SPAWN_PLACE_SEAT_OVERFLOW=300 "$@"; }
seat_clear; pin_q "$K1" p43-reviewer "R7 reviewer for SPL-6521, review only"
out="$(tick43 "PICK_BOXES=$SAT247" LAUNCH_ID=c-571)"
grep -qx "claude auto $T $T/briefs/p43-reviewer.md p43-reviewer SPAWN_BOX=sat" "$T/launch.log" && grep -q '^p43-reviewer BOX_PICK_OVERFLOW=300$' "$T/launch.log.ovf" &&
  [[ "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: c-571@box-desk" ]] && ! grep -q "pinned to sat" <<<"$out" &&
  pass "43a. PROOF a logged review seat pinned to sat at 247% (past 180%, under its own 270%) places on sat, its launch carries the seats' mark 300" ||
  fail "43a. pinned seat 247%: launch=$(cat "$T/launch.log") ovf=$(cat "$T/launch.log.ovf" 2>/dev/null) | $(hubrow "$K1") | $out"
seat_clear; pin_q "$K1" p43-reviewer "R7 reviewer for SPL-6521, review only"
out="$(tick43 "PICK_BOXES=$SAT247" PICK_ROOM_AT=300 LAUNCH_ID=c-572)"
grep -qx "claude auto $T $T/briefs/p43-reviewer.md p43-reviewer SPAWN_BOX=sat" "$T/launch.log" &&
  grep -q "review seat past the CPU overflow hold: ask ${K1:0:8} launches on the review seats' overflow mark 300%" <<<"$out" &&
  pass "43a. the same seat with the fleet pick holding at 200% too (c-001's 15:02Z state): passed at its own mark, placed on sat" ||
  fail "43a. fleet hold: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; pin_q "$K1" p43-reviewer "R7 reviewer for SPL-6521, review only"
out="$(tick43 "PICK_BOXES=$SAT310")"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  grep -q "ask ${K1:0:8} is pinned to sat: box sat at 310% is past its overflow mark (270%, 300% of its high 90%)" <<<"$out" &&
  pass "43b. CONTROL the same pinned seat at 310% (past its own 270%): held, the line names the seats' mark" ||
  fail "43b. pinned seat 310%: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; pin_q "$K2" p43-plain-fix "fix the parser, commit and push"
out="$(tick43 "PICK_BOXES=$SAT247")"
[[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
  grep -q "ask ${K2:0:8} is pinned to sat: box sat at 247% is past its overflow mark (180%, 200% of its high 90%)" <<<"$out" &&
  pass "43c. CONTROL a non-review row pinned to sat at 247%: held at the overflow mark 180%" ||
  fail "43c. plain pinned 247%: launch=$(cat "$T/launch.log") | $(hubrow "$K2") | $out"
seat_clear; pin_q "$K1" p43c-reviewer "fix the parser, commit and push"
out="$(tick43 "PICK_BOXES=$SAT247")"
[[ ! -s "$T/launch.log" ]] && grep -q "ask ${K1:0:8} is pinned to sat: box sat at 247% is past its overflow mark (180%" <<<"$out" &&
  pass "43c. CONTROL a coding lane named -reviewer (no review heading) pinned to sat at 247%: held at 180%" ||
  fail "43c. named reviewer: launch=$(cat "$T/launch.log") | $out"
seat_clear; pin_q "$K1" p43-reviewer "R7 reviewer for SPL-6521, review only"
out="$(tick43 "PICK_BOXES=$SAT247" SPAWN_PLACE_SEAT_OVERFLOW=)"
[[ ! -s "$T/launch.log" ]] && grep -q "ask ${K1:0:8} is pinned to sat: box sat at 247% is past its overflow mark (180%" <<<"$out" &&
  pass "43d. CONTROL no seat mark (no env, no cnf): the pinned seat holds at 180% as before" ||
  fail "43d. no mark: launch=$(cat "$T/launch.log") | $out"
seat_clear

# 44. SPL-6539 (b47-03, a-677 R7 N1 bc7c0689): spl_spawn_place_pin_hold read
# do_spl_box_pick with no BOX_PICK_KIND / BOX_PICK_REVIEW_SEAT, and
# spl_spawn_place_pin_full matched no weekly or DISK "not picked" mark, so a
# pinned claude or grok row launched onto a box at its vendor's weekly mark or
# over its disk headroom. Now the pick runs per (vendor, seat) and both marks
# hold. RED CONTROL: on the parent 44a, 44c, 44d and 44e launch on sat.
cat >"$T/bin/pick-pin44" <<'STUB'
#!/usr/bin/env bash
k="${BOX_PICK_KIND:-}"; s="${BOX_PICK_REVIEW_SEAT:-0}"
[ -z "${PICK44_LOG:-}" ] || echo "$k:$s" >>"$PICK44_LOG"
case "${PICK44:-}:$k:$s" in
  wk:claude:0) w="  claude weekly 94% >= 90%: not picked" ;;
  wk:claude:1) w="  claude weekly 94%" ;;
  wk96:claude:1) w="  claude weekly 96% >= 95%: not picked" ;;
  wk:grok:*) w="  grok weekly unknown, its own mark 95%: not picked" ;;
  disk:*) w="  DISK /mnt/data 88% >= 85%: not picked" ;;
  *) w="${k:+  $k weekly 10%}" ;;
esac
echo "BOX sat  load5 1.0  cpus 16  6%  under  band 70..90 (box)$w"
echo "pick=sat reason=sat is under its band"
STUB
chmod +x "$T/bin/pick-pin44"
pin44_q() {  # ASK VENDOR SLUG HEADING: brief SLUG, queued pinned as VENDOR:hand-sat-SLUG
  printf '# Lane brief: %s\nClass: bug\n%s\n' "$4" "$ES" >"$T/briefs/$3.md"
  put "$1" c-002@box-desk "dispatch-$3" "SPAWN REQUEST hand-sat-$3"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="$2:hand-sat-$3" >/dev/null 2>&1
}
tick44() { rm -f "$T/pick44.log"; : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-pin44" PICK44_LOG="$T/pick44.log" SPAWN_PLACE_SEAT_OVERFLOW=300 "$@"; }
held44() {  # ASK MARK: not launched, still queued, the hold line names MARK
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$1")")" == queued ]] &&
    grep -qF "ask ${1:0:8} is pinned to sat: box sat $2" <<<"$out"
}
seat_clear; pin44_q "$K1" claude p44-plain "fix the parser, commit and push"
out="$(tick44 PICK44=wk)"
held44 "$K1" "claude weekly 94% >= 90%: not picked" && grep -qx 'claude:0' "$T/pick44.log" &&
  pass "44a. a plain claude row pinned to sat at claude weekly 94% >= 90%: held, the pick ran with BOX_PICK_KIND=claude" ||
  fail "44a. plain weekly: launch=$(cat "$T/launch.log") pick=$(cat "$T/pick44.log" 2>/dev/null) | $(hubrow "$K1") | $out"
seat_clear; pin44_q "$K1" claude p44-reviewer "R7 reviewer for SPL-6539, review only"
out="$(tick44 PICK44=wk LAUNCH_ID=c-581)"
grep -qx "claude auto $T $T/briefs/p44-reviewer.md p44-reviewer SPAWN_BOX=sat" "$T/launch.log" && grep -qx 'claude:1' "$T/pick44.log" &&
  ! grep -q "pinned to sat" <<<"$out" &&
  pass "44b. CONTROL a logged review seat pinned to sat at claude weekly 94% (under the seats' 95%): placed on sat, the pick ran with BOX_PICK_REVIEW_SEAT=1" ||
  fail "44b. seat 94%: launch=$(cat "$T/launch.log") pick=$(cat "$T/pick44.log" 2>/dev/null) | $(hubrow "$K1") | $out"
seat_clear; pin44_q "$K1" claude p44-reviewer "R7 reviewer for SPL-6539, review only"
out="$(tick44 PICK44=wk96 LAUNCH_ID=a-583)"
grep -qx "agy auto $T $T/briefs/p44-reviewer.md p44-reviewer SPAWN_BOX=sat" "$T/launch.log" &&
  grep -q "review seat placed as claude, goes on as agy: claude out: box sat claude weekly 96% >= 95%: not picked" <<<"$out" &&
  pass "44c. a logged review seat pinned to sat at claude weekly 96% >= 95%: not launched as claude; since SPL-8301 it goes on as agy on sat (42d.6: every step out holds)" ||
  fail "44c. seat 96%: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear; pin44_q "$K1" grok p44-grok "fix the parser, commit and push"
out="$(tick44 PICK44=wk)"
held44 "$K1" "grok weekly unknown, its own mark 95%: not picked" &&
  pass "44d. a plain grok row pinned to sat with grok weekly unknown past its own mark: held" ||
  fail "44d. grok: launch=$(cat "$T/launch.log") pick=$(cat "$T/pick44.log" 2>/dev/null) | $(hubrow "$K1") | $out"
seat_clear; pin44_q "$K1" claude p44-disk "fix the parser, commit and push"
pin44_q "$K2" claude p44-disk2 "fix the lexer, commit and push"
out="$(tick44 PICK44=disk)"
held44 "$K1" "DISK /mnt/data 88% >= 85%: not picked" && held44 "$K2" "DISK /mnt/data 88% >= 85%: not picked" &&
  [[ "$(grep -c . "$T/pick44.log")" == 1 ]] &&
  pass "44e. two claude rows pinned to sat over its DISK mark: both held, one pick for the (claude, 0) pair" ||
  fail "44e. disk: launch=$(cat "$T/launch.log") pick=$(cat "$T/pick44.log" 2>/dev/null) | $out"
seat_clear; pin44_q "$K1" claude p44-ok "fix the parser, commit and push"
out="$(tick44 LAUNCH_ID=c-582)"
grep -qx "claude auto $T $T/briefs/p44-ok.md p44-ok SPAWN_BOX=sat" "$T/launch.log" && ! grep -q "pinned to sat" <<<"$out" &&
  pass "44f. CONTROL a claude row pinned to sat at claude weekly 10%, disk clear: placed on sat" ||
  fail "44f. clean box: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
seat_clear

# 46. SPL-8031 (c-001 finding 7af86861, ask 2481cb12): an agy row pinned to a
# CORDONED box with a dashed id holds, but once the cordon expired (04:31Z) the
# placer launched it (right) while its .place.wait line kept saying CORDONED:
# the prune of spl_spawn_place_pin_hold matched "^pinned to [a-z0-9]+: ", no
# dashed box id, so the stale hold showed in the queue view for hours and read
# as "launched while cordoned". The launch failed (exit 8, the remote box's
# own lease refusal), so the row went back in line, still queued, and the
# queued-row prune kept its line too. Now a dashed box's line is pruned.
# RED CONTROL: on 6f3492568, the base of the fix, 46b fails (the CORDONED line stays).
cat >"$T/bin/pick-pin46" <<'STUB'
#!/usr/bin/env bash
echo "BOX lab-deb-box  load5 1.0  cpus 25  4%  under  band 30..80 (box)${DEB46:-}"
echo "BOX sat  load5 1.0  cpus 16  6%  under  band 70..90 (box)"
echo "pick=sat reason=sat is under its band"
STUB
chmod +x "$T/bin/pick-pin46"
pin46_q() {  # ASK PLACEMENT SLUG: brief SLUG, queued as PLACEMENT
  printf '# Lane brief: fix the parser, commit and push\nClass: bug\n%s\n' "$ES" >"$T/briefs/$3.md"
  put "$1" c-002@box-desk "dispatch-$3" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="$2" >/dev/null 2>&1
}
tick46() { rm -f "$Q40/.place.last"; : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-pin46" "$@"; }
held46() {  # ASK MARK: not launched, still queued, the hold line and the WAIT line name MARK
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$1")")" == queued ]] &&
    grep -qF "ask ${1:0:8} is pinned to lab-deb-box: box lab-deb-box $2" <<<"$out" &&
    [[ "$(pinwait "$1")" == "pinned to lab-deb-box: box lab-deb-box $2"* ]]
}
seat_clear; pin46_q "$K1" agy:hand-lab-deb-box-p46-takeover p46-takeover
out="$(tick46 "DEB46=  CORDONED (until 04:31Z)")"
held46 "$K1" "is CORDONED" &&
  pass "46a. an agy row pinned to the CORDONED lab-deb-box (a dashed box id): not launched, its hold and WAIT lines name CORDONED" ||
  fail "46a. agy cordoned: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $(pinwait "$K1") | $out"
out="$(tick46 LAUNCH_RC=8 "LAUNCH_ERR=spawn-remote: only the fleet orch lease holder (c-001@sat) may spawn here")"
grep -qx "agy auto $T $T/briefs/p46-takeover.md p46-takeover SPAWN_BOX=lab-deb-box" "$T/launch.log" &&
  grep -q "the launch of agy:p46-takeover failed (exit 8): back in line" <<<"$out" &&
  [[ "$(jq -r .state <<<"$(hubrow "$K1")")" == queued && "$(pinwait "$K1")" != *CORDONED* ]] && ! grep -q "pinned to lab-deb-box" <<<"$out" &&
  pass "46b. the cordon gone, the next tick: the row is launched on lab-deb-box; the launch fails (exit 8), the row is back in line, and no stale CORDONED WAIT line stays" ||
  fail "46b. stale hold: launch=$(cat "$T/launch.log") | $(hubrow "$K1") | wait=$(pinwait "$K1") | $out"
for c in "  DEGRADED|is DEGRADED" "  RECOVERING (until 05:00Z)|is RECOVERING (until 05:00Z)"; do
  seat_clear; pin46_q "$K1" agy:hand-lab-deb-box-p46-takeover p46-takeover
  out="$(tick46 "DEB46=${c%|*}")"
  held46 "$K1" "${c#*|}" &&
    pass "46c. CONTROL an agy row pinned to lab-deb-box ${c#*|}: held" ||
    fail "46c. agy ${c#*|}: launch=$(cat "$T/launch.log") | $(pinwait "$K1") | $out"
done
seat_clear; pin46_q "$K1" claude:hand-lab-deb-box-p46-fix p46-fix
out="$(tick46 "DEB46=  CORDONED (until 04:31Z)")"
held46 "$K1" "is CORDONED" &&
  pass "46d. CONTROL a claude row pinned to the CORDONED lab-deb-box: held, as before" ||
  fail "46d. claude cordoned: launch=$(cat "$T/launch.log") | $(pinwait "$K1") | $out"
seat_clear; pin46_q "$K1" agy:p46-free p46-free
out="$(tick46 "DEB46=  CORDONED (until 04:31Z)" LAUNCH_ID=a-947)"
grep -qx "agy auto $T $T/briefs/p46-free.md p46-free" "$T/launch.log" && [[ -z "$(pinwait "$K1")" ]] &&
  pass "46e. CONTROL an unpinned agy row, lab-deb-box cordoned: launched, no hold" ||
  fail "46e. unpinned agy: launch=$(cat "$T/launch.log") | $(pinwait "$K1") | $out"
seat_clear

# 23. spec 153 row Q3: C103 against spl_spawn_q_rows, and the holds send ----------------
G103="$PROJ_ROOT/../csi-spl-api/src/go/spool-hub-api/internal/hub/testdata/fleet-queue-c103.json"
# the golden's list as the hub answers `ask list --role orch`
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\njq -c "{fleet: \\"main\\", created: false, asks: .list.asks}" "$G103"\n' >"$T/bin/hub103"; chmod +x "$T/bin/hub103"
want="$(jq -r '.route | join(" ")' "$G103" 2>/dev/null)"
got="$(on pc 'spl_spawn_q_init && spl_spawn_q_rows | jq -r "[.[].ask_id] | join(\" \")"' ASKS_HUB_CMD="$T/bin/hub103" G103="$G103" 2>&1)"
[[ -n "$want" && "$got" == "$want" && "$(jq '.route | length' "$G103")" == 6 ]] &&
  pass "23a. C103: spl_spawn_q_rows on the golden's list = the route's 6 ask ids, same order (placing first, then by position)" ||
  fail "23a. C103: route [$want] vs spl_spawn_q_rows [$got]"
planted="$(jq -r '[.list.asks as $l | .route[] | . as $i | select(($l[] | select(.ask_id == $i) | .class) != "ci")] | join(" ")' "$G103" 2>/dev/null)"
[[ -n "$planted" && "$planted" != "$got" ]] &&
  pass "23b. RED CONTROL C103: a route with a planted class filter (no ci row) differs from spl_spawn_q_rows" ||
  fail "23b. RED CONTROL C103: the planted filter did not differ: [$planted]"
seat_clear
H1=23230000-0000-4000-8000-000000000001; H2=23230000-0000-4000-8000-000000000002
holds23() { on pc 'spl_spawn_q_init && spl_spawn_place_holds_send c-001@box-desk' HOLDS_LOG="$T/holds.log" "$@" 2>&1; }
: >"$T/holds.log"; rm -f "$Q40/.place.holds" "$Q40/.place.holds.fail"
printf '%s\t%s\t%s\n' "$H1" 1 "pinned to sat: claude weekly 94% >= 90%" "$H2" 2 "agy is out of quota until 21:31Z" >"$Q40/.place.wait"
o1="$(holds23)"; o2="$(holds23)"
[[ "$(grep -c . "$T/holds.log")" == 1 ]] &&
  [[ "$(jq -c . "$T/holds.log")" == "{\"$H1\":\"pinned to sat: claude weekly 94% >= 90%\",\"$H2\":\"agy is out of quota until 21:31Z\"}" ]] &&
  grep -q "INFO the hub has the placer's holds: 2 ask(s) held" <<<"$o1" && [[ -z "$o2" ]] &&
  pass "23c. the .place.wait map goes to the hub as ONE ask holds; the same map next tick sends nothing" ||
  fail "23c. holds send: $(cat "$T/holds.log") | $o1 | $o2"
printf '%s\t%s\t%s\n' "$H2" 2 "agy is out of quota until 21:31Z" >"$Q40/.place.wait"; holds23 >/dev/null
rm -f "$Q40/.place.wait"; holds23 >/dev/null
[[ "$(grep -c . "$T/holds.log")" == 3 && "$(sed -n 2p "$T/holds.log" | jq -c 'keys')" == "[\"$H2\"]" && "$(sed -n 3p "$T/holds.log")" == '{}' ]] &&
  pass "23d. a changed map is sent again; an emptied .place.wait sends {} (the hub clears every hold)" ||
  fail "23d. changed/emptied: $(cat "$T/holds.log")"
printf '%s\t%s\t%s\n' "$H1" 1 "the brief is not here: it was queued on sat" >"$Q40/.place.wait"
f1="$(holds23 HOLDS_FAIL=1)"; f2="$(holds23 HOLDS_FAIL=1)"; ok3="$(holds23)"
[[ "$(grep -c "WARN the hub did not take the placer's holds" <<<"$f1$f2")" == 1 ]] &&
  grep -q "INFO the hub has the placer's holds: 1 ask(s) held" <<<"$ok3" && [[ "$(grep -c . "$T/holds.log")" == 6 ]] &&
  pass "23e. a refused send WARNs once per map and is retried each tick until the hub takes it" ||
  fail "23e. refused: $(cat "$T/holds.log") | $f1 | $f2 | $ok3"
seat_clear; : >"$T/holds.log"; rm -f "$Q40/.place.holds"
pin44_q "$K1" claude p23-held "fix the parser, commit and push"
out="$(tick44 PICK44=wk HOLDS_LOG="$T/holds.log")"
[[ "$(grep -c . "$T/holds.log")" == 1 ]] && [[ "$(jq -r --arg i "$K1" '.[$i]' "$T/holds.log")" == *"claude weekly 94% >= 90%"* ]] &&
  [[ "$(jq -r .hold_reason <<<"$(hubrow "$K1")")" == *"claude weekly 94% >= 90%"* ]] &&
  pass "23f. a full tick that holds a pinned row ends with its holds send: the hub row carries the reason" ||
  fail "23f. tick: holds=$(cat "$T/holds.log") row=$(hubrow "$K1") | $out"
seat_clear

# 24. spec 179 (SPL-7075, CSI-144): a paused topic's ask (state paused) is out of the queue: no row, no count
seat_clear
pin44_q "$K1" claude p24-live "fix live bug, commit and push"
pin44_q "$K2" claude p24-paused "fix paused bug, commit and push"
jq --arg i "$K2" 'map(if .ask_id == $i then .state = "paused" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
q_live="$(on pc 'spl_spawn_q_init && spl_spawn_q_rows' 2>/dev/null | jq -r '[.[].ask_id] | join(",")')"
[[ "$q_live" == "$K1" ]] &&
  pass "24a. spl_spawn_q_rows leaves the paused ask out" ||
  fail "24a. q_live=[$q_live]"
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 2>&1)"
if ! grep -q "p24-paused" <<<"$out" && grep -q "p24-live" <<<"$out" && grep -q "1 queued, 0 placing" <<<"$out"; then
  pass "24b. do_spl_spawn_queue lists no paused ask and counts it in no column"
else
  fail "24b. do_spl_spawn_queue paused output: $out"
fi
seat_clear

# 45. SPL-7202: an R7 seat sets the reviewer of its Issue: key -----------------
# the hub stub: one "<key> <value>" line per write; bad_reviewer for what is no agent id
RV="$T/reviewer.log"
printf '#!/usr/bin/env bash\necho "$1 $2" >>"%s"\n[[ "$2" =~ ^[a-z]-[0-9]{3,}(@[a-z0-9-]+)?$ ]] && exit 0\necho "hub refused: bad_reviewer (400): reviewer must be an agent id" >&2; exit 1\n' "$RV" >"$T/bin/reviewer"
chmod +x "$T/bin/reviewer"
rv45_q() {  # ASK SLUG [ISSUE-LINE]: brief SLUG (with ISSUE-LINE), queued as agy:SLUG
  printf '# Lane brief: R7 reviewer, review only\nClass: bug\n%s\n%s\n' "${3:-}" "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="agy:$2" LI_HUB_REVIEWER_CMD="$T/bin/reviewer" 2>&1
}
seat_clear; : >"$RV"
out="$(rv45_q "$K1" r45-fix-r7 'Issue: SPL-77')"
[[ "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] && grep -qx 'SPL-77 r45-fix-r7' "$RV" &&
  grep -q "INFO ask ${K1:0:8}: the hub takes no reviewer 'r45-fix-r7' for SPL-77 (agent ids only): left as it is" <<<"$out" &&
  pass "45a. an -r7 seat's enqueue writes its slug as SPL-77's reviewer; the hub's bad_reviewer leaves it, the ask is queued" ||
  fail "45a. enqueue: $(cat "$RV") | $(hubrow "$K1") | $out"
: >"$RV"
out="$(on pc do_spl_spawn_placed ASK_ID="${K1:0:8}" PLACED_AS=a-345@sat LI_HUB_REVIEWER_CMD="$T/bin/reviewer" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-345@sat" ]] && [[ "$(cat "$RV")" == 'SPL-77 a-345@sat' ]] &&
  grep -q "INFO ask ${K1:0:8}: SPL-77 reviewer set to a-345@sat (R7 seat agy:r45-fix-r7, SPL-7202)" <<<"$out" &&
  pass "45b. do_spl_spawn_placed sets SPL-77's reviewer to the placed agent a-345@sat" ||
  fail "45b. placed: $(cat "$RV") | $(hubrow "$K1") | $out"
seat_clear; : >"$RV"
rv45_q "$K1" r45-other-reviewer 'Issue: SPL-78' >/dev/null
out="$(tick40 WINDOWS=1 LAUNCH_ID=a-346 LI_HUB_REVIEWER_CMD="$T/bin/reviewer")"
[[ "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-346@box-desk" ]] && grep -qx 'SPL-78 a-346@box-desk' "$RV" &&
  pass "45c. the placer's launch of a -reviewer seat sets SPL-78's reviewer to a-346@box-desk" ||
  fail "45c. placer: $(cat "$RV") | $(hubrow "$K1") | $out"
seat_clear; : >"$RV"
rv45_q "$K1" r45-plain-fix 'Issue: SPL-79' >/dev/null
rv45_q "$K2" r45-x-panel-seat 'Issue: SPL-79' >/dev/null
on pc do_spl_spawn_placed ASK_ID="$K1" PLACED_AS=c-347@sat LI_HUB_REVIEWER_CMD="$T/bin/reviewer" >/dev/null 2>&1
[[ ! -s "$RV" && "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: c-347@sat" && "$(jq -r .state <<<"$(hubrow "$K2")")" == queued ]] &&
  pass "45d. CONTROL: a plain slug (queued, placed) and a -panel-seat (queued) write no reviewer" ||
  fail "45d. control: $(cat "$RV") | $(hubrow "$K1") | $(hubrow "$K2")"
seat_clear; : >"$RV"
out="$(rv45_q "$K1" r45-none-reviewer)"
[[ ! -s "$RV" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] &&
  grep -q "WARN ask ${K1:0:8}: R7 seat agy:r45-none-reviewer has no brief with an Issue: line here: no reviewer set" <<<"$out" &&
  pass "45e. a -reviewer seat whose brief has no Issue: line writes nothing, one WARN, still queued" ||
  fail "45e. no key: $(cat "$RV") | $(hubrow "$K1") | $out"
# 45f. R7 review of 0224ad0cd0 (W1): a bare -review is mostly a language review
# (38 of 40 dispatch briefs); placed after the R7 it would replace its reviewer
seat_clear; : >"$RV"
rv45_q "$K1" r45-notes-agy-i18n-review 'Issue: SPL-80' >/dev/null
out="$(on pc do_spl_spawn_placed ASK_ID="$K1" PLACED_AS=a-348@sat LI_HUB_REVIEWER_CMD="$T/bin/reviewer" 2>&1)"
[[ ! -s "$RV" && "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-348@sat" ]] && ! grep -q 'reviewer' <<<"$out" &&
  pass "45f. a language -review seat (agy-i18n-review), queued and placed, writes no reviewer" ||
  fail "45f. i18n review: $(cat "$RV") | $(hubrow "$K1") | $out"
# 45h. SPL-8780 R7 W3: an R7 seat whose brief's Issue: key was filed at its own
# enqueue (Issue-Filed:) holds the seat's own issue, not the one it reviews:
# neither the enqueue nor the placement writes a reviewer (RED with the
# li_filed_at_enqueue return of spl_spawn_reviewer_set deleted)
seat_clear; : >"$RV"
out="$(rv45_q "$K1" r45-own-r7 $'Issue: SPL-81\nIssue-Filed: at the enqueue')"
out+="$(on pc do_spl_spawn_placed ASK_ID="$K1" PLACED_AS=a-349@sat LI_HUB_REVIEWER_CMD="$T/bin/reviewer" 2>&1)"
[[ ! -s "$RV" && "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-349@sat" ]] && ! grep -q 'reviewer' <<<"$out" &&
  pass "45h. an -r7 seat whose Issue: key was filed at its enqueue (Issue-Filed:), queued and placed, writes no reviewer" ||
  fail "45h. own issue: $(cat "$RV") | $(hubrow "$K1") | $out"
# 45g. (W2): the live write is bounded: a stalled hub call is killed with its children
# (delta R7 of dd41cf994c): the watchdog exiting while we kill its group made
# 3 in 150 timeouts rc 143 with no line; 40 quick ones here, every one 124
# (a stress check: on the old code it went red in 4 of 20 runs, not always)
# The sleep's length is this run's own marker: the pgrep below sees every
# process of the user, so a fixed one read another run's live sleep (SPL-7923).
s45=$SECONDS; m45="47.$(printf '%07d%05d' "$$" "$RANDOM")"
out="$(on pc 'stall() { sleep "$STALL_S"; echo late; }; spl_spawn_reviewer_bounded 1 stall; echo "rc=$?"
  for i in {1..40}; do o="$(spl_spawn_reviewer_bounded 0.05 stall 2>&1)"; r=$?
    [[ $r == 124 && "$o" == "timed out after 0.05s" ]] || echo "race $i: rc=$r [$o]"; done' STALL_S="$m45" 2>&1)"
sleep 0.5
[[ "$out" == $'timed out after 1s\nrc=124' ]] && (( SECONDS - s45 <= 15 )) && ! pgrep -u "$(id -u)" -fx "sleep $m45" >/dev/null &&
  pass "45g. spl_spawn_reviewer_bounded kills a stalled call and its children after LI_HUB_TIMEOUT: rc 124, 41 of 41" ||
  fail "45g. bounded: [$out] in $((SECONDS - s45))s, sleep left: $(pgrep -u "$(id -u)" -fx "sleep $m45")"
out="$(on pc 'quick() { echo ok; echo err >&2; return 3; }; spl_spawn_reviewer_bounded 5 quick; echo "rc=$?"
  set -e; spl_spawn_reviewer_bounded 5 quick || echo "under set -e rc=$?"' 2>&1)"
[[ "$out" == $'ok\nerr\nrc=3\nok\nerr\nunder set -e rc=3' ]] &&
  pass "45g. CONTROL: a call that ends in time keeps its output and its rc, no job notice, under set -e too" ||
  fail "45g. control: [$out]"
seat_clear
# p24-02 (SPL-7100) fixture: `spool lane --archived|--paused --topic <id>` and
# `--topics a,b,...` in one stub (th-route sends `ask` to the hub stub, `lane`
# here; ASKS_HUB_CMD is the run's LANE_HUB_CMD), one log line per call:
# "<kind> topic" or "<kind> topics". TH_ARCH / TH_PAUSED: the prefixes read
# as archived / paused; TH_NOTOPICS=1 an older hub (no topics key);
# TH_OLDBIN=1 an older binary (refuses --topics, rc 1); TH_DOWN=1 a hub that
# does not answer (rc 1, every read); TH_BLANK=1 one that answers only
# spaces (rc 0).
cat >"$T/bin/topics-hub" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
kind = "archived" if "--archived" in a else "paused"
many = "--topics" in a
open(os.environ["TH_LOG"], "a").write("%s %s\n" % (kind, "topics" if many else "topic"))
if os.environ.get("TH_DOWN"): print("hub: 503", file=sys.stderr); sys.exit(1)
if os.environ.get("TH_BLANK"): print(" \t \n  "); sys.exit(0)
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
# p24-02 (perf round 24 row 02, SPL-7100): the queue view reads the archive
# and the pause state of every queued row's topics in ONE `spool lane
# --topics` call per kind, not one process per topic, with the same WAIT and
# WARN lines in the same order as today's per-topic reads (the one-topic
# hooks over the same stub). An older hub (no topics key) or binary (refuses
# --topics) falls back to today's per-topic reads; a hub that does not answer
# costs one batch call per kind and the same lines.
# RED CONTROL: on the code before p24-02 the view makes 81 topic-state calls
# on this fixture (40 archive + 41 pause reads), far over 2.
p24_view() {  # [env...]: the WAIT/WARN lines of a share-less view; the calls in $T/th.log
  : >"$T/th.log"
  on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 TH_LOG="$T/th.log" ASKS_HUB_CMD="$T/bin/th-route" "${P24_ENV[@]}" "$@" 2>&1 | grep -E '^(WAIT|WARN) '
}
p24_rows
ref="$(p24_view SPAWN_PLACE_ARCHIVED_CMD="$T/bin/th-arch" SPAWN_PLACE_PAUSED_CMD="$T/bin/th-paused")"
nref="$(grep -c . "$T/th.log")"
got="$(p24_view SPAWN_PLACE_ARCHIVED_CMD= SPAWN_PLACE_PAUSED_CMD=)"
ncall="$(grep -c . "$T/th.log")"
if (( ncall <= 2 )) && ! grep -q ' topic$' "$T/th.log" && [[ "$got" == "$ref" ]] && (( nref == 81 )) &&
   [[ "$(grep -c '^WAIT 7100000[01] topic 71000000 paused by HUM-10 since 2026-11-30T08:00:00Z: held at its place' <<<"$got")" == 2 ]] &&
   [[ "$(grep -c '^WARN ask 71000005 (position 6/40): its topic 71000005-0000-4000-8000-000000000005 was archived at 2026-11-15T16:22:00Z' <<<"$got")" == 1 ]] &&
   [[ "$(grep -c . <<<"$got")" == 3 ]]; then
  pass "p24-02 the queue view over 40 rows and 41 topics makes $ncall topic-state call(s), one --topics read per kind (today's per-topic hooks: $nref), the same 2 WAIT and 1 WARN lines in the same order"
else fail "p24-02 batch view: calls $ncall ($(sort "$T/th.log" | uniq -c | tr '\n' ' ')) ref calls $nref | got: $got | ref: $ref"; fi
for old in TH_NOTOPICS=1 TH_OLDBIN=1; do
  got="$(p24_view SPAWN_PLACE_ARCHIVED_CMD= SPAWN_PLACE_PAUSED_CMD= "$old")"
  n="$(grep -c ' topic$' "$T/th.log")"
  [[ "$got" == "$ref" ]] && (( n == 81 )) && [[ "$(grep -c ' topics$' "$T/th.log")" == 2 ]] &&
    pass "p24-02 an older peer ($old): one refused batch per kind, then today's per-topic reads (81, pinned) and the same lines" ||
    fail "p24-02 fallback $old: per-topic $n | $(sort "$T/th.log" | uniq -c | tr '\n' ' ') | got: $got | ref: $ref"
done
ref="$(p24_view SPAWN_PLACE_ARCHIVED_CMD="$T/bin/th-arch" SPAWN_PLACE_PAUSED_CMD="$T/bin/th-paused" TH_DOWN=1)"
nref="$(grep -c . "$T/th.log")"
got="$(p24_view SPAWN_PLACE_ARCHIVED_CMD= SPAWN_PLACE_PAUSED_CMD= TH_DOWN=1)"
n="$(grep -c . "$T/th.log")"
[[ "$got" == "$ref" ]] && (( n == 2 )) && grep -q 'archive state of 40 queued ask(s) could not be read, so none of them is marked: hub: 503' <<<"$got" &&
  grep -q 'WARN the pause state of topic 71000000 could not be read: listed as before, no other topic read this pass. hub: 503' <<<"$got" &&
  pass "p24-02 a hub that does not answer: one batch call per kind ($n, today $nref), the same WARN lines, nothing marked" ||
  fail "p24-02 hub down: calls $n (ref $nref) | got: $got | ref: $ref"
# SPL-7923 (R7 W1): jq 1.6 -e exits 0 on a blank answer too, so it read as a
# valid one. RED CONTROL on jq 1.6 only: 82 calls; jq 1.7 exits 4 by itself.
got="$(p24_view SPAWN_PLACE_ARCHIVED_CMD= SPAWN_PLACE_PAUSED_CMD= TH_BLANK=1)"
n="$(grep -c . "$T/th.log")"
(( n == 2 )) && [[ "$(grep -c . <<<"$got")" == 2 ]] && grep -q 'archive state of 40 queued ask(s) could not be read, so none of them is marked' <<<"$got" &&
  grep -q 'WARN the pause state of topic 71000000 could not be read: listed as before, no other topic read this pass' <<<"$got" &&
  pass "p24-02 a hub answer of only spaces is no answer: one batch call per kind ($n), the WARN lines, nothing marked" ||
  fail "p24-02 blank answer: calls $n | got: $got"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 47. SPL-8310: PRIO-01 first, and alone (owner HUM-10 2026-12-17: "DO NOT
# ENTER INTO THE QUEUE live anything which is not 1 IF THERE ARE PRIO-01 Not
# started"). A priority 1 row held out of the line (its brief on another box)
# holds every row below priority 1: nothing is launched (RED on 4fb4cedfe: the
# priority 5 row was launched past it). A priority 1 row is taken before a ci
# row (RED: the ci row). CONTROL: with no priority 1 row the priority 5 row is
# placed. A prerequisite a priority 1 brief names (After:) is not held.
G1=8310a001-0000-4000-8000-000000000001; G5=8310a005-0000-4000-8000-000000000005
GD1=8310d001-0000-4000-8000-000000000001; GD5=8310d005-0000-4000-8000-000000000005
GP="{\"$GD1\": 1, \"$GD5\": 5}"
put "$G1" c-002@box-desk dispatch-p1g "SPAWN REQUEST p1g-one"; put "$G5" c-002@box-desk dispatch-p1g "SPAWN REQUEST p1g-five"
jq --arg a "$G1" --arg b "$G5" --arg d1 "$GD1" --arg d5 "$GD5" \
  'map(if .ask_id == $a then .discussion = $d1 elif .ask_id == $b then .discussion = $d5 else . end)' "$T/hub/main.json" >"$T/hub/main.json.new" &&
  mv "$T/hub/main.json.new" "$T/hub/main.json"
printf '%s\n' "$ES" >"$T/briefs/p1g-one.md"; printf '%s\n' "$ES" >"$T/briefs/p1g-five.md"
on pc do_spl_spawn_enqueue ASK_ID="$G5" SPAWN_CLASS=bug SPAWN_PLACE=claude:p1g-five HUB_PRIOS="$GP" >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_ID="$G1" SPAWN_CLASS=feature SPAWN_PLACE=claude:p1g-one HUB_PRIOS="$GP" >/dev/null 2>&1
hubset() {  # ID JQ-UPDATE
  jq --arg i "$1" "(.[] | select(.ask_id == \$i)) |= ($2)" "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
}
# 47a. the priority 1 row's brief is on sat: it holds there, and so does the priority 5 row here
mv "$T/briefs/p1g-one.md" "$T/p1g-one.md"; hubset "$G1" '.writer_box = "sat"'
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place HUB_PRIOS="$GP" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$G5")")" == queued && ! -s "$T/launch.log" ]] &&
  grep -q "INFO PRIO-01 first (SPL-8310): 1 row(s) below priority 1 hold (8310a005): priority-1 row(s) not started: 8310a001 (claude:p1g-one)" <<<"$out" &&
  grep -q "^$G5	[0-9]*	PRIO-01 first: priority-1 row(s) not started: 8310a001 (claude:p1g-one) (SPL-8310)$" "$T/pc/spool/asks/.place.wait" &&
  pass "47a. SPL-8310: a priority 1 row held on another box holds the priority 5 row here: nothing launched, the hold names it" ||
  fail "47a. PRIO-01 hold: $(cat "$T/launch.log") | $(hubrow "$G5") | $out"
# 47b. both here, the priority 5 row is ci: the priority 1 row is taken first
mv "$T/p1g-one.md" "$T/briefs/p1g-one.md"; hubset "$G1" '.writer_box = "box-desk"'; hubset "$G5" '.class = "ci" | .state = "queued" | .reason = "" | .acked_by = ""'  # queued again, so 47b is its own RED on code that placed it in 47a
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place HUB_PRIOS="$GP" 2>&1)"
grep -q " p1g-one" "$T/launch.log" && ! grep -q "p1g-five" "$T/launch.log" && [[ "$(jq -r .state <<<"$(hubrow "$G5")")" == queued ]] &&
  pass "47b. SPL-8310: a priority 1 row is placed before a ci row at priority 5" ||
  fail "47b. p1 before ci: $(cat "$T/launch.log") | $out"
# 47c. CONTROL: no priority 1 row left: the priority 5 row is placed, its hold line gone
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place HUB_PRIOS="$GP" 2>&1)"
grep -q " p1g-five" "$T/launch.log" && ! grep -q "PRIO-01 first" "$T/pc/spool/asks/.place.wait" 2>/dev/null &&
  pass "47c. CONTROL: with no priority 1 row queued the priority 5 row is placed" ||
  fail "47c. control: $(cat "$T/launch.log") | $out"
# 47d. a prerequisite named by a priority 1 brief's After: line (bare or hand-pinned) is not held; another row is
printf '%s\nAfter: p1g-pre\n' "$ES" >"$T/briefs/p1g-one.md"
jq -n -c '[{ask_id: "8310b001", state: "queued", priority: 1, placement: "claude:p1g-one", enqueued_at: "2026-12-17T10:00:00Z"},
  {ask_id: "8310b002", state: "queued", priority: 3, placement: "claude:p1g-pre"},
  {ask_id: "8310b003", state: "queued", priority: 3, placement: "grok:hand-sat-p1g-pre"},
  {ask_id: "8310b004", state: "queued", priority: 2, placement: "claude:p1g-other"},
  {ask_id: "8310b005", state: "queued", priority: 4},
  {ask_id: "8310ff01", state: "queued", priority: 1, placement: "claude:p1g-anchor", enqueued_at: "2026-12-17T09:00:00Z"}]' >"$T/p1g-rows.json"
got="$(on pc 'spl_spawn_place_p1_hold "$(cat "$P1G_ROWS")" "$(cat "$P1G_ROWS")" | jq -r "[.[].ask_id] | join(\" \")"' P1G_ROWS="$T/p1g-rows.json" 2>/dev/null)"
[[ "$got" == "8310b001 8310b002 8310b003 8310ff01" ]] &&
  pass "47d. the After: prerequisite of a priority 1 row (bare and hand-pinned) stays in line; a priority 2 row and an unplaced row hold" ||
  fail "47d. exempt: got '$got'"
# 47e-i. R7 c-221 W1-W5 of 195135a9d0: each prerequisite form stays in line, the unrelated row holds
p1g() {  # ROWS_JSON -> the ask ids left in line
  printf '%s' "$1" >"$T/p1g-rows.json"
  on pc 'spl_spawn_place_p1_hold "$(cat "$P1G_ROWS")" "$(cat "$P1G_ROWS")" | jq -r "[.[].ask_id] | join(\" \")"' P1G_ROWS="$T/p1g-rows.json" "${@:2}" 2>/dev/null
}
# SPL-8402: a priority 1 row held on its After: line holds no row, so the
# prerequisite cases run beside a priority 1 row that can start (its brief
# on no box read here, no hold reason, no topic: held on another box)
P1G_ANCHOR='{"ask_id":"8310ff01","state":"queued","priority":1,"placement":"claude:p1g-anchor","enqueued_at":"2026-12-17T09:00:00Z"}'
p1ga() { p1g "$(jq -c --argjson a "$P1G_ANCHOR" '. + [$a]' <<<"$1")" "${@:2}"; }
# 47e. W1: After: <issue key>, matched by the row's issue_key and by its brief's Issue: line
printf '%s\nAfter: SPL-901\n' "$ES" >"$T/briefs/p1g-one.md"; printf '%s\nAfter: SPL-902\n' "$ES" >"$T/briefs/p1g-two.md"
printf '%s\nIssue: SPL-902\n' "$ES" >"$T/briefs/p1g-k2.md"
got="$(p1ga '[{"ask_id":"8310e001","state":"queued","priority":1,"placement":"claude:p1g-one","enqueued_at":"2026-12-17T10:00:00Z"},
  {"ask_id":"8310e002","state":"queued","priority":1,"placement":"claude:p1g-two","enqueued_at":"2026-12-17T10:01:00Z"},
  {"ask_id":"8310e003","state":"queued","priority":3,"placement":"claude:p1g-k1","issue_key":"SPL-901"},
  {"ask_id":"8310e004","state":"queued","priority":3,"placement":"claude:p1g-k2"},
  {"ask_id":"8310e005","state":"queued","priority":3,"placement":"claude:p1g-k3","issue_key":"SPL-903"}]')"
[[ "$got" == "8310e001 8310e002 8310e003 8310e004 8310ff01" ]] &&
  pass "47e. W1: an After: issue key exempts the row of that key (hub issue_key, brief Issue: line); another key holds" ||
  fail "47e. W1 key: got '$got'"
# 47f. W2: p1 -> pre -> pre0, two levels
printf '%s\nAfter: p1g-pre\n' "$ES" >"$T/briefs/p1g-one.md"; printf '%s\nAfter: p1g-pre0\n' "$ES" >"$T/briefs/p1g-pre.md"
got="$(p1ga '[{"ask_id":"8310f001","state":"queued","priority":1,"placement":"claude:p1g-one","enqueued_at":"2026-12-17T10:00:00Z"},
  {"ask_id":"8310f002","state":"queued","priority":3,"placement":"claude:p1g-pre"},
  {"ask_id":"8310f003","state":"queued","priority":4,"placement":"claude:p1g-pre0"},
  {"ask_id":"8310f004","state":"queued","priority":2,"placement":"claude:p1g-other"}]')"
[[ "$got" == "8310f001 8310f002 8310f003 8310ff01" ]] &&
  pass "47f. W2: a prerequisite's own prerequisite stays in line too" || fail "47f. W2 chain: got '$got'"
# 47g. W3: the priority 1 brief is on another box: its hub hold reason names the prerequisite
got="$(p1ga '[{"ask_id":"8310a701","state":"queued","priority":1,"placement":"claude:p1g-far","enqueued_at":"2026-12-17T10:00:00Z","hold_reason":"held: waiting on p1g-farpre: review/p1g-farpre not on origin/master (2 commits missing)"},
  {"ask_id":"8310a702","state":"queued","priority":3,"placement":"claude:p1g-farpre"},
  {"ask_id":"8310a703","state":"queued","priority":3,"placement":"claude:p1g-other"}]')"
[[ "$got" == "8310a701 8310a702 8310ff01" ]] &&
  pass "47g. W3: a priority 1 brief on another box: the prerequisite its hub hold reason names stays in line" || fail "47g. W3 far: got '$got'"
# 47h. W4: the priority 1 row hand-pinned (its brief under the unpinned name), the prerequisite pinned to a box id with dashes
printf '%s\nAfter: p1g-pre4\n' "$ES" >"$T/briefs/p1g-hp.md"
got="$(p1ga '[{"ask_id":"8310b401","state":"queued","priority":1,"placement":"claude:hand-sat-p1g-hp","enqueued_at":"2026-12-17T10:00:00Z"},
  {"ask_id":"8310b402","state":"queued","priority":3,"placement":"claude:hand-lab-deb-box-p1g-pre4"},
  {"ask_id":"8310b403","state":"queued","priority":3,"placement":"claude:hand-lab-deb-box-p1g-other"}]')"
[[ "$got" == "8310b401 8310b402 8310ff01" ]] &&
  pass "47h. W4: hand pins on both sides (unpinned brief name, a box id with dashes): the prerequisite stays in line" || fail "47h. W4 pins: got '$got'"
# 47i. W5: a priority 1 row acked off the queue (handed, not placed yet) still holds the lower rows
got="$(p1g '[{"ask_id":"8310c501","state":"acked","priority":1,"placement":"claude:p1g-hd","enqueued_at":"2026-12-17T10:00:00Z","acked_by":"c-003@sat"},
  {"ask_id":"8310c502","state":"queued","priority":5,"placement":"claude:p1g-five"}]')"
[[ "$got" == "8310c501" ]] &&
  pass "47i. W5: an acked, not yet placed priority 1 row holds the priority 5 row" || fail "47i. W5 acked: got '$got'"
# 47j. R7 c-239 W3: the acked priority 1 row holds only for SPAWN_PLACE_LOCK_MIN after its last write
# (RED on cb9d9a4fcf: held forever); written a minute ago it still holds
P1J_NEW="$(date -u -d '-1 min' +%Y-%m-%dT%H:%M:%SZ)"; P1J_OLD="$(date -u -d '-31 min' +%Y-%m-%dT%H:%M:%SZ)"
got="$(p1g '[{"ask_id":"8310c501","state":"acked","priority":1,"placement":"claude:p1g-hd","enqueued_at":"2026-12-17T10:00:00Z","acked_by":"c-003@sat","raised_at":"'"$P1J_OLD"'","updated_at":"'"$P1J_NEW"'"},
  {"ask_id":"8310c502","state":"queued","priority":5,"placement":"claude:p1g-five"}]')"
[[ "$got" == "8310c501" ]] && pass "47j. W3: an acked priority 1 row written 1 min ago still holds" || fail "47j. W3 fresh: got '$got'"
got="$(p1g '[{"ask_id":"8310c501","state":"acked","priority":1,"placement":"claude:p1g-hd","enqueued_at":"2026-12-17T10:00:00Z","acked_by":"c-003@sat","raised_at":"'"$P1J_OLD"'","updated_at":"'"$P1J_OLD"'"},
  {"ask_id":"8310c502","state":"queued","priority":5,"placement":"claude:p1g-five"}]')"
[[ "$got" == "8310c501 8310c502" ]] &&
  pass "47j. W3: an acked priority 1 row last written 31 min ago no longer holds the priority 5 row" || fail "47j. W3 stale: got '$got'"
# 47k. R7 c-239 W2: the hub hold reason in its key form "held: waiting on <slug> (<KEY>): ..."
# (RED on cb9d9a4fcf: the anchored regex read no target, the prerequisite held)
got="$(p1ga '[{"ask_id":"8310a801","state":"queued","priority":1,"placement":"claude:p1g-far","enqueued_at":"2026-12-17T10:00:00Z","hold_reason":"on sat: held: waiting on p1g-farpre (SPL-77): review/p1g-farpre not on origin/master"},
  {"ask_id":"8310a802","state":"queued","priority":3,"placement":"claude:p1g-renamed","issue_key":"SPL-77"},
  {"ask_id":"8310a803","state":"queued","priority":3,"placement":"claude:p1g-farpre"},
  {"ask_id":"8310a804","state":"queued","priority":3,"placement":"claude:p1g-other"}]')"
[[ "$got" == "8310a801 8310a802 8310a803 8310ff01" ]] &&
  pass "47k. W2: a hold reason \"<slug> (<KEY>):\" behind a box prefix exempts the row of that slug and the row of that key" ||
  fail "47k. W2 key form: got '$got'"
# 47l. R7 c-267 N1: a row jq cannot process (an acked priority 1 row whose updated_at has an
# offset, not Z) holds every lower row, with a WARN (RED on b84a7488c0: no priority 1 row read, the
# priority 5 row placed, no line)
got="$(p1g '[{"ask_id":"8310c701","state":"acked","priority":1,"placement":"claude:p1g-hd","enqueued_at":"2026-12-17T10:00:00Z","acked_by":"c-003@sat","updated_at":"2026-12-17T10:00:00+00:00"},
  {"ask_id":"8310c702","state":"queued","priority":5,"placement":"claude:p1g-five"}]')"
[[ "$got" == "8310c701" ]] &&
  pass "47l. N1: a row jq cannot process holds the priority 5 row (the gate fails closed)" || fail "47l. N1 unreadable row: got '$got'"
# 47m. SPL-8402, the 2026-12-18 queue (owner HUM-10, n=1 on prd): the only priority 1 rows,
# 2e17e2f7 and c2bf98d0, are held on their After: keys (SPL-8374 sent back, SPL-8235 not
# landed): they cannot start, so they hold no row (RED on e9edcd80e0: "2e17e2f7 c2bf98d0",
# every lower row held, nothing placed on any box for 1 h 40 min)
printf '%s\nAfter: SPL-8374\n' "$ES" >"$T/briefs/p1g-r1.md"; printf '%s\nAfter: SPL-8235\n' "$ES" >"$T/briefs/p1g-r2.md"
P1M='[{"ask_id":"2e17e2f7","state":"queued","priority":1,"placement":"claude:p1g-r1","enqueued_at":"2026-12-18T07:00:00Z"},
  {"ask_id":"c2bf98d0","state":"queued","priority":1,"placement":"claude:p1g-r2","enqueued_at":"2026-12-18T07:05:00Z"},
  {"ask_id":"8310m003","state":"queued","priority":2,"placement":"claude:p1g-low2"},
  {"ask_id":"8310m004","state":"queued","priority":3,"placement":"grok:p1g-low3","class":"bug"},
  {"ask_id":"8310m005","state":"queued","priority":5}]'
got="$(p1g "$P1M")"
[[ "$got" == "2e17e2f7 c2bf98d0 8310m003 8310m004 8310m005" ]] &&
  pass "47m. SPL-8402: two priority 1 rows held on unlanded After: keys (2026-12-18) hold no lower row" || fail "47m. stuck p1 rows: got '$got'"
printf '%s' "$P1M" >"$T/p1g-rows.json"
out="$(on pc 'spl_asks_init; spl_spawn_place_p1_hold "$(cat "$P1G_ROWS")" "$(cat "$P1G_ROWS")" >/dev/null' P1G_ROWS="$T/p1g-rows.json" 2>&1)"
grep -q "INFO PRIO-01 first (SPL-8402): priority-1 row(s) that cannot start hold no row: 2e17e2f7 (claude:p1g-r1): held on SPL-8374; c2bf98d0 (claude:p1g-r2): held on SPL-8235" <<<"$out" &&
  ! grep -q "row(s) below priority 1 hold" <<<"$out" &&
  pass "47m. ... one INFO line names each priority 1 row and the key it is held on" || fail "47m. INFO line: $out"
# 47n. CONTROL: a priority 1 row that can start still holds every lower row (a ci row is
# priority 1 for this rule since SPL-8402 gap 1: case 49a);
# the held rows' After: prerequisites are not in this queue
got="$(p1ga "$P1M")"
[[ "$got" == "2e17e2f7 c2bf98d0 8310ff01" ]] &&
  pass "47n. CONTROL: beside them a priority 1 row that can start holds every lower row" || fail "47n. control: got '$got'"
# 47o. their prerequisites keep the exemption: a row of SPL-8374 stays in line beside the anchor
got="$(p1ga "$(jq -c '. + [{"ask_id":"8310m006","state":"queued","priority":3,"placement":"claude:p1g-fix","issue_key":"SPL-8374"}]' <<<"$P1M")")"
[[ "$got" == "2e17e2f7 c2bf98d0 8310m006 8310ff01" ]] &&
  pass "47o. the prerequisite of a priority 1 row that cannot start keeps its exemption" || fail "47o. exempt: got '$got'"
# 47p. landed: both keys closed on origin/master -> both rows can start and hold again
git init -q --bare "$T/p1g.git" && git init -q -b master "$T/p1g" &&
  git -C "$T/p1g" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m 'fix(orc, SPL-8374): x' &&
  git -C "$T/p1g" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m 'fix(orc, SPL-8235): y' &&
  git -C "$T/p1g" remote add origin "$T/p1g.git" && git -C "$T/p1g" push -q origin master 2>/dev/null
got="$(p1g "$P1M" SPAWN_AFTER_GIT_DIR="$T/p1g")"
[[ "$got" == "2e17e2f7 c2bf98d0" ]] &&
  pass "47p. After: landed on origin/master: the priority 1 rows can start and hold every lower row again" || fail "47p. landed: got '$got'"
# 47q. a far brief: the hub hold reason its own box sent ("held: waiting on ...") says it cannot start;
# with no such reason (held on another box only) it holds, as in 47a
got="$(p1g '[{"ask_id":"8310q001","state":"queued","priority":1,"placement":"claude:p1g-far","enqueued_at":"2026-12-18T07:00:00Z","hold_reason":"on sat: held: waiting on SPL-8374: not landed on origin/master; priority 1: does not hold the queue (SPL-8402); its brief p1g-far.md is not under"},
  {"ask_id":"8310q002","state":"queued","priority":3,"placement":"claude:p1g-other"}]')"
[[ "$got" == "8310q001 8310q002" ]] &&
  pass "47q. a far priority 1 row whose hub reason says held on its After: holds no row" || fail "47q. far stuck: got '$got'"
got="$(p1g '[{"ask_id":"8310q001","state":"queued","priority":1,"placement":"claude:p1g-far","enqueued_at":"2026-12-18T07:00:00Z","hold_reason":"its brief p1g-far.md is not under x on pc: it was queued on sat"},
  {"ask_id":"8310q002","state":"queued","priority":3,"placement":"claude:p1g-other"}]')"
[[ "$got" == "8310q001" ]] &&
  pass "47q. CONTROL: a far priority 1 row held only on another box still holds" || fail "47q. far control: got '$got'"
# 47r. the WAIT line of a priority 1 row held on its After: says it does not hold the queue
printf '%s' "$P1M" >"$T/p1g-rows.json"
out="$(on pc 'spl_asks_init; f="$(spool_asks_dir)/.place.wait"; rm -f "$f"
  spl_spawn_place_after_hold "$(jq -c "map(. + {_l: (.placement != null)})" "$P1G_ROWS")" >/dev/null 2>&1; cat "$f"' P1G_ROWS="$T/p1g-rows.json" SPAWN_AFTER_FETCH=0 2>&1)"
grep -q "^2e17e2f7	[0-9]*	held: waiting on SPL-8374: .*; priority 1: does not hold the queue (SPL-8402)$" <<<"$out" &&
  ! grep -q "^8310m003.*SPL-8402" <<<"$out" &&
  pass "47r. the WAIT line of a priority 1 row held on SPL-8374 says it does not hold the queue" || fail "47r. WAIT line: $out"
on pc 'spl_asks_init; rm -f "$(spool_asks_dir)/.place.wait"' >/dev/null 2>&1
rm -f "$T/briefs/p1g-r1.md" "$T/briefs/p1g-r2.md"
rm -f "$T/briefs/p1g-two.md" "$T/briefs/p1g-k2.md" "$T/briefs/p1g-pre.md" "$T/briefs/p1g-hp.md"
rm -f "$T/briefs/p1g-one.md" "$T/briefs/p1g-five.md"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 48. SPL-8443: an R7 seat brief that does not ask for the review: first line is refused ----
# (RED before: c-382 SPL-8435 and c-388 SPL-8422 r2 were queued with such briefs and their
# verdicts could not be checked). ES carries the line, so the controls take it out.
NORL=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\nTopic: 7c0de153-0000-4000-8000-000000003170\nReview the branch and send PASS or FAIL.'
printf '# R7 review\nAuthor: c-845@box-desk\n%s\n' "$NORL" >"$T/briefs/rl-no-reviewer.md"
printf '# R7 review\nAuthor: c-845@box-desk\n%s\n' "$ES" >"$T/briefs/rl-yes-reviewer.md"
printf '# Lane brief\n%s\n' "$NORL" >"$T/briefs/rl-lander.md"
RL1=48484848-0000-4000-8000-000000000001 RL2=48484848-0000-4000-8000-000000000002 RL3=48484848-0000-4000-8000-000000000003
RL4=48484848-0000-4000-8000-000000000004
put "$RL1" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST rl-no-reviewer"
put "$RL2" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST rl-yes-reviewer"
put "$RL3" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST rl-lander"
put "$RL4" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST hand-sat-rl-no-reviewer"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$RL1" SPAWN_CLASS=bug SPAWN_PLACE=claude:rl-no-reviewer 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$RL1")")" == open && "$(grep -c FATAL <<<"$out")" == 1 ]] &&
  grep -q "FATAL ask not queued: R7 seat claude:rl-no-reviewer: brief $T/briefs/rl-no-reviewer.md asks for no \`review: <you>@<box>" <<<"$out" &&
  pass "48a. an R7 seat brief with no review: first line is refused: one FATAL line, nothing queued" || fail "48a. rc=$rc $out | $(hubrow "$RL1")"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$RL4" SPAWN_CLASS=bug SPAWN_PLACE=claude:hand-sat-rl-no-reviewer 2>&1)"; rc=$?
(( rc != 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$RL4")")" == open ]] && grep -q 'FATAL ask not queued: R7 seat claude:hand-sat-rl-no-reviewer' <<<"$out" &&
  pass "48b. the same brief behind a hand pin is refused too" || fail "48b. rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$RL2" SPAWN_CLASS=bug SPAWN_PLACE=claude:rl-yes-reviewer 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$RL2")")" == queued ]] && ! grep -q FATAL <<<"$out" &&
  pass "48c. control: an R7 seat brief that asks for the review: line is queued" || fail "48c. rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$RL3" SPAWN_CLASS=bug SPAWN_PLACE=claude:rl-lander 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$RL3")")" == queued ]] && ! grep -q 'R7 seat' <<<"$out" &&
  pass "48d. control: a lander brief without the line is queued (non-reviewer slugs unchanged)" || fail "48d. rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$RL1" SPAWN_CLASS=bug SPAWN_PLACE=claude:rl-no-reviewer SPAWN_HEADER_CHECK=off 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$RL1")")" == queued ]] &&
  pass "48e. SPAWN_HEADER_CHECK=off (a parked row's restore) skips the read" || fail "48e. rc=$rc $out"
rm -f "$T/briefs/rl-no-reviewer.md" "$T/briefs/rl-yes-reviewer.md" "$T/briefs/rl-lander.md"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 49. SPL-8402, held-markers.md section 5 (spec 206) -------------------------------
# 49a. gap 1: a ci row is priority 1 for the PRIO-01 rule too, as for the barrier and the
# preempt (one eprio, spl_spawn_q_eprio_jq). RED on eb228b838: the ci row held nobody
# (all three in line), was held behind a priority 1 row, and its After: prerequisite held.
got="$(p1g '[{"ask_id":"8402a001","state":"queued","priority":3,"class":"ci","placement":"claude:g1-ci","enqueued_at":"2026-12-19T10:00:00Z"},
  {"ask_id":"8402a002","state":"queued","priority":2,"placement":"claude:g1-two"},
  {"ask_id":"8402a003","state":"queued","priority":5}]')"
[[ "$got" == "8402a001" ]] &&
  pass "49a. gap 1: a ci row at priority 3 holds the priority 2 and 5 rows (PRIO-01 reads eprio)" || fail "49a. ci holds: got '$got'"
got="$(p1ga '[{"ask_id":"8402a001","state":"queued","priority":3,"class":"ci","placement":"claude:g1-ci","enqueued_at":"2026-12-19T10:00:00Z"},
  {"ask_id":"8402a002","state":"queued","priority":2,"placement":"claude:g1-two"}]')"
[[ "$got" == "8402a001 8310ff01" ]] &&
  pass "49a. gap 1: a priority 1 row does not hold a ci row (both priority 1; the band still takes the priority 1 row first, 47b)" || fail "49a. ci not held: got '$got'"
printf '%s\nAfter: g1-pre\n' "$ES" >"$T/briefs/g1-ci.md"
got="$(p1ga '[{"ask_id":"8402a001","state":"queued","priority":3,"class":"ci","placement":"claude:g1-ci","enqueued_at":"2026-12-19T10:00:00Z"},
  {"ask_id":"8402a004","state":"queued","priority":3,"placement":"claude:g1-pre"},
  {"ask_id":"8402a005","state":"queued","priority":3,"placement":"claude:g1-other"}]')"
[[ "$got" == "8402a001 8402a004 8310ff01" ]] &&
  pass "49a. gap 1: the After: prerequisite of a ci row is exempt like a priority 1 row's" || fail "49a. ci prerequisite: got '$got'"
rm -f "$T/briefs/g1-ci.md"
# 49b. gap 2 (first hold wins): a row an earlier hold of the tick took out of the line (paused,
# pinned) is tested on its After: too; held, its line is "held: <state>; <earlier why>", the
# After: part first, so the hub reason names the prerequisite (spl_spawn_q_p1_pre) and the home
# placer sends it (spl_spawn_place_home_p1_send reads "^held: waiting on "). RED on eb228b838:
# the paused row kept "topic ... paused by ..." alone. CONTROL: a row with no After: keeps its line.
printf '%s\nAfter: SPL-8374\n' "$ES" >"$T/briefs/g2-paused.md"; printf '%s\n' "$ES" >"$T/briefs/g2-free.md"
G2M='[{"ask_id":"8402b001","state":"queued","priority":1,"placement":"claude:g2-paused","_l":true},
  {"ask_id":"8402b002","state":"queued","priority":3,"placement":"claude:g2-free","_l":true},
  {"ask_id":"8402b003","state":"queued","priority":3,"placement":"claude:g2-free","_l":true}]'
out="$(on pc 'spl_asks_init; f="$(spool_asks_dir)/.place.wait"; rm -f "$f"
  spl_spawn_place_wait 8402b001 "topic 7c0de153 paused by c-001 since 2026-12-19T10:00Z"
  spl_spawn_place_wait 8402b002 "pinned to sat: box sat is CORDONED (do_spl_box_cordon)"
  echo "line: $(spl_spawn_place_after_hold "$(jq -c "[.[] | select(.ask_id == \"8402b003\")]" <<<"$G2M")" "$G2M" 2>/dev/null)"; cat "$f"' G2M="$G2M" SPAWN_AFTER_FETCH=0 2>&1)"
grep -q "^8402b001	[0-9]*	held: waiting on SPL-8374: .*; priority 1: does not hold the queue (SPL-8402); topic 7c0de153 paused by c-001 since 2026-12-19T10:00Z$" <<<"$out" &&
  grep -q "^8402b002	[0-9]*	pinned to sat: box sat is CORDONED (do_spl_box_cordon)$" <<<"$out" &&
  grep -q '^line: \[{"ask_id":"8402b003"' <<<"$out" &&
  pass "49b. gap 2: a paused priority 1 row also held on its After: gets \"held: waiting on SPL-8374\" first in its line; CONTROL: a pinned row with no After: keeps its line" ||
  fail "49b. gap 2: $out"
out="$(on pc 'spl_asks_init; f="$(spool_asks_dir)/.place.wait"
  spl_spawn_place_wait 8402b001 "topic 7c0de153 paused by c-001 since 2026-12-19T10:00Z"
  spl_spawn_place_after_hold "[]" "$G2M" >/dev/null 2>&1; spl_spawn_place_after_hold "[]" "$G2M" >/dev/null 2>&1; grep -c "^8402b001	" "$f"; cat "$f"' G2M="$G2M" SPAWN_AFTER_FETCH=0 2>&1)"
[[ "$(head -1 <<<"$out")" == 1 ]] && [[ "$(grep -o "held: waiting on" <<<"$out" | wc -l)" == 1 ]] &&
  pass "49b. gap 2: a second pass does not stack the After: part" || fail "49b. gap 2 twice: $out"
on pc 'spl_asks_init; rm -f "$(spool_asks_dir)/.place.wait"' >/dev/null 2>&1
rm -f "$T/briefs/g2-paused.md" "$T/briefs/g2-free.md"
# 49c. gap 3 (owner HUM-10, poll cc00cd61 = A): a priority 1 row whose last hold is agy, a vendor
# quota, a cordon or a silent box cannot start: it holds no row below priority 1, its prerequisite
# stays exempt. RED on eb228b838: the priority 3 row was held behind it.
g3() {  # HOLD_REASON -> the ids left in line
  p1g "$(jq -n -c --arg h "$1" '[{ask_id: "8402c001", state: "queued", priority: 1, placement: "claude:g3-p1", enqueued_at: "2026-12-19T10:00:00Z", hold_reason: $h},
    {ask_id: "8402c002", state: "queued", priority: 3, placement: "claude:g3-other"}]')"
}
for h in "pinned to sat: box sat is CORDONED (do_spl_box_cordon)" "no reply from sat since 2026-12-19T09:00Z" \
  "placed as agy, and agy is out of quota until 2026-12-20T00:00Z (n=3)" "agy on sat is at its quota limit until 2026-12-20T00:00Z" \
  "pinned to sat: box sat claude weekly 97% >= 95%: not picked"; do
  got="$(g3 "$h")"
  [[ "$got" == "8402c001 8402c002" ]] && pass "49c. gap 3: a priority 1 row held on \"${h:0:40}...\" holds no row" || fail "49c. gap 3 '$h': got '$got'"
done
for h in "" "no room: agent windows 40 >= the ceiling 40" "pinned to sat: box sat is DEGRADED" "its brief g3-p1.md is not under x on pc: it was queued on sat"; do
  got="$(g3 "$h")"
  [[ "$got" == "8402c001" ]] && pass "49c. CONTROL: a priority 1 row held on \"${h:-nothing}\" still holds" || fail "49c. control '$h': got '$got'"
done
got="$(on pc 'spl_asks_init; f="$(spool_asks_dir)/.place.wait"; rm -f "$f"; spl_spawn_place_wait 8402c001 "no reply from sat since 2026-12-19T09:00Z"
  spl_spawn_place_p1_hold "$G3" "$G3" | jq -r "[.[].ask_id] | join(\" \")"' G3='[{"ask_id":"8402c001","state":"queued","priority":1,"placement":"claude:g3-p1","enqueued_at":"2026-12-19T10:00:00Z"},
  {"ask_id":"8402c004","state":"queued","priority":3,"placement":"claude:g3-other"}]' 2>/dev/null)"
[[ "$got" == "8402c001 8402c004" ]] &&
  pass "49c. gap 3: this box's .place.wait line (a silent box, no hub reason yet) counts too" || fail "49c. gap 3 local line: got '$got'"
on pc 'spl_asks_init; rm -f "$(spool_asks_dir)/.place.wait"' >/dev/null 2>&1

# 50. SPL-8525: DRY_RUN=1 writes nothing (the orchestrator ran it on 10 rows on
# 2026-12-19 and the hub took every write). The hub stub behind a logger: a
# dry run asks it only for the list, its row stays open with no discussion,
# the brief keeps its bytes (no After:, no Issue-Role: line), the sender is
# not told, and one DRY_RUN line names ask, class, placement, priority and
# discussion. CONTROL: the same call without DRY_RUN queues and writes them.
# shellcheck disable=SC2016 # expanded by the stubs, not here
printf '#!/usr/bin/env bash\necho "$2" >>"$HUB_OPS_LOG"\nfor a in "$@"; do [[ "$a" != --brief ]] || echo brief-upload >>"$HUB_OPS_LOG"; done\nexec "%s" "$@"\n' "$T/bin/hub" >"$T/bin/hub-ops"; chmod +x "$T/bin/hub-ops"
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\necho "card of $1"\n' >"$T/bin/card"; chmod +x "$T/bin/card"
printf '# Lane brief\nKind: specs_and_docs\nIssue: SPL-9\n%s\n' "$ES" >"$T/briefs/q49-dry.md"
printf '# Lane brief\n%s\n' "$ES" >"$T/briefs/q49-pre.md"
D1=49494949-0000-4000-8000-000000008525; DD=49d15c00-0000-4000-8000-000000008525
put "$D1" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST q49-dry"
sum0="$(md5sum <"$T/briefs/q49-dry.md")"; : >"$T/send.log"; : >"$T/hub-ops.log"
q49() { on pc do_spl_spawn_enqueue ASK_ID="$D1" SPAWN_CLASS=bug SPAWN_PLACE=claude:q49-dry SPAWN_AFTER=q49-pre ASK_DISCUSSION="$DD" \
  ASKS_HUB_CMD="$T/bin/hub-ops" HUB_OPS_LOG="$T/hub-ops.log" LI_HUB_CARD_CMD="$T/bin/card" "$@" 2>&1; }
out="$(q49 DRY_RUN=1)"; rc=$?
(( rc == 0 )) && [[ "$(sort -u "$T/hub-ops.log")" == list ]] && [[ "$(jq -r '"\(.state)/\(.discussion)"' <<<"$(hubrow "$D1")")" == open/ ]] &&
  grep -q "DRY_RUN ask ${D1:0:8} would be queued by c-001@box-desk: class bug, placement claude:q49-dry, priority 3 (default), discussion $DD (would be set); nothing written" <<<"$out" &&
  pass "50a. DRY_RUN=1: the hub is only listed, the row stays open with no discussion, one line names class, placement, priority and discussion" ||
  fail "50a. rc=$rc ops=[$(sort -u "$T/hub-ops.log" | paste -sd,)] $(hubrow "$D1") | $out"
[[ "$(md5sum <"$T/briefs/q49-dry.md")" == "$sum0" && ! -s "$T/send.log" ]] && grep -q 'DRY_RUN would write After: q49-pre' <<<"$out" &&
  grep -q 'DRY_RUN ask 49494949: would read the card of SPL-9 and write Issue-Role: shared' <<<"$out" &&
  pass "50b. DRY_RUN=1: the brief keeps its bytes (After: and Issue-Role: only printed), the sender is not told" ||
  fail "50b. brief: $(cat "$T/briefs/q49-dry.md") | sends: $(sends) | $out"
dry_up="$(grep -cx brief-upload "$T/hub-ops.log")"
: >"$T/hub-ops.log"; out="$(q49 DRY_RUN=yes)"; rc=$?
(( rc != 0 )) && [[ ! -s "$T/hub-ops.log" ]] && grep -q "FATAL DRY_RUN must be 1 (print only) or 0 (unset = 0), got 'yes'" <<<"$out" &&
  pass "50c. DRY_RUN=yes is refused before any hub call" || fail "50c. rc=$rc ops=$(paste -sd, "$T/hub-ops.log") | $out"
: >"$T/hub-ops.log"; out="$(q49)"; rc=$?
(( rc == 0 )) && grep -qx queue "$T/hub-ops.log" && grep -qx put "$T/hub-ops.log" &&
  [[ "$(jq -r '"\(.state)/\(.discussion)"' <<<"$(hubrow "$D1")")" == "queued/$DD" ]] &&
  grep -qx 'After: q49-pre' "$T/briefs/q49-dry.md" && grep -qx 'Issue-Role: shared' "$T/briefs/q49-dry.md" &&
  grep -q "^c-001 c-002 note dispatch-7c0de153 queued, position" "$T/send.log" &&
  pass "50d. control: unset DRY_RUN queues, puts the discussion, writes After: and Issue-Role: and tells the sender" ||
  fail "50d. rc=$rc ops=$(paste -sd, "$T/hub-ops.log") $(hubrow "$D1") | $(cat "$T/briefs/q49-dry.md") | $(sends) | $out"
# 50e. SPL-8525 on SPL-8520: the brief blob rides the queue op (--brief), so the dry
# return stands before it. The logger counts every hub call carrying --brief.
ctl_up="$(grep -cx brief-upload "$T/hub-ops.log")"
[[ "$dry_up" == 0 ]] && (( ctl_up >= 1 )) &&
  pass "50e. DRY_RUN=1 uploads no brief blob (0 --brief calls); CONTROL: the real enqueue uploads it ($ctl_up)" ||
  fail "50e. brief uploads: dry=$dry_up control=$ctl_up"
rm -f "$T/briefs/q49-dry.md" "$T/briefs/q49-pre.md"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
