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
#  11. SPL-2042: a queue of [ask with no placement, launchable ask] hands the
#      first over and places the second in one tick (SPL-9674); a stalled hand-off back at position
#      1 waits behind a launchable ask; a launch in flight holds only itself
#      (SPL-9542)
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
#      1 row goes after a ci row (SPL-9532); CONTROL: none -> the lower row places; an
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
#  0. SPL-10288: a case that is about the placer puts its row in line with one
#      process (line_up), not the real enqueue: every file the two leave (hub
#      row, journal file, bypass log, note, brief) is compared, a plain row, a
#      pinned one and a review seat; the processes are counted (RED: the real
#      enqueue in line_up; a field more in the real row)
#  51. SPL-9262 (spec 208 part 9): the enqueue itself calls the author-summary
#      check: an R7 seat (-reviewer, -tests-r7) on a head that carries the
#      check, its Author: line naming a READY msg and no block, is refused,
#      nothing queued; CONTROLS: the same brief with a valid block, and one
#      with no author READY, are queued (RED: the call taken out)
#  52. SPL-9351 (spec 153 3.44): the hub parks a row whose discussion is
#      archived (state paused + parked in its answer): rc 0, the sender is told
#      PARKED with the hub's reason and the ask id, no "OK ask ... queued"
#      line, the same at a re-enqueue, a human sender's holder is not told In
#      progress, a note not sent sets SPAWN_ENQUEUE_TOLD=0 (CONTROLS: the
#      unarchived row is told as queued, a 409 ask_unlinked is a failure)
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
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
#!/usr/bin/env -S python3 -I -S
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
if op == "line":  # line_up: the row put before, its journal file, the seat's bypass line and the sender's note
    r = [r for r in rows if r["ask_id"] == kv["id"]][0]; assert r["state"] == "open", "not an open ask"
    root, go, who = os.environ["SPOOL_ROOT"], "994f2257-8ad1-4010-88c8-4f0a16230937", "c-001@box-desk"
    r.update({"class": kv["class"], "placement": kv["placement"], "state": "queued", "q": now, "u": now, "discussion": r["discussion"] or "7c0de153-0000-4000-8000-000000003170"})
    asks = os.path.join(root, "asks"); os.makedirs(asks, exist_ok=True)
    if kv["placement"].endswith("-reviewer"):  # the standing GO: feature + bypass
        r.update({"class": "feature", "flag": "bypass", "flag_msg": go, "flag_by": who, "flag_at": iso(now)})
        open(os.path.join(asks, "bypass.tsv"), "a").write("\t".join((iso(now), r["ask_id"], go, who, r["summary"] + " ")) + "\n")
    save(); positions()
    j = {k: r[k] for k in ("ask_id", "role", "kind", "from", "topic", "summary", "discussion", "state", "acked_by", "closed_by", "reason", "raised_n")}
    j.update(to="", deadline_at="", source_msg_ids=[], raised_at="", escalated_at="", created_at=iso(r["c"]), updated_at=iso(now), synced=True)
    json.dump(j, open(os.path.join(asks, r["ask_id"] + ".json"), "w"))
    open(os.environ["SEND_LOG"], "a").write("c-001 %s note %s queued, position %d of %d, placed when the box has room (ask %s; the queue: `./run -a do_spl_spawn_queue`) \n" %
        (r["from"].replace("@box-desk", ""), r["topic"], r["position"], r["queue_len"], r["ask_id"][:8])); sys.exit(0)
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
        if os.environ.get("HUB_UNLINKED"): print("hub refused: ask_unlinked (409): not queued: the hub holds no discussion %s: name a live one" % r["discussion"], file=sys.stderr); sys.exit(1)
        if os.environ.get("HUB_ARCHIVED") and r["discussion"] == os.environ["HUB_ARCHIVED"]:  # parked, said in this answer only
            r["state"] = "paused"; save(); positions(); o = out(r)
            o["parked"] = "its discussion %s is archived: parked until it is unarchived" % r["discussion"]
            print(json.dumps({"fleet": kv["fleet"], "created": False, "asks": [o]})); sys.exit(0)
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
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\ncase "$1" in ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-live"; chmod +x "$T/bin/archived-live"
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
# SPAWN_PLACE_LOAD_CMD: no lane map, as the real one (a whole ./run) answers here with no tenant.
menv() {
  local m="$1" box=box-desk; [[ "$m" == sat ]] && box=sat
  printf '%s\n' "SPOOL_ROOT=$T/$m/spool" "SPOOL_BOX_ENV=$T/$m/spool/box.env" "SPOOL_DESK_BOX=$box" \
    "ASKS_HUB_CMD=$T/bin/hub" "HUB_DIR=$T/hub" "SPOOL_ORCHESTRATOR_ID=c-001" "SPOOL_FLEET_RELAY=0" \
    "ASKS_HOLDER=c-001@box-desk" "SPAWN_QUEUE_SEND=$T/bin/send" "ASKS_SEND=$T/bin/send" "SEND_LOG=$T/send.log" \
    "ASKS_OWNER_CMD=$T/bin/owner" "OWNER_LOG=$T/owner.log" "ASKS_MAX_RAISES=4" \
    "SPAWN_PLACE_WINDOWS_CMD=$T/bin/windows" "SPAWN_PLACE_PICK_CMD=$T/bin/pick" "SPAWN_PLACE_LAUNCH_CMD=$T/bin/launch" \
    "LAUNCH_LOG=$T/launch.log" "SPAWN_PLACE_BRIEF_DIR=$T/briefs" "SPAWN_PLACE_WORKDIR=$T" "SPAWN_PLACE_GAP_MIN=0" "SPOOL_AGENT_ID=" \
    "SPAWN_PLACE_LOAD_CMD=true" "SPAWN_SHARE_LANES_CMD=$T/bin/lanes" "SPAWN_SHARE_DISPATCH=c-002@box-desk" \
    "SPAWN_SHARE_BANDS={\"refactor\": [20, 30], \"bug\": [20, 30], \"feature\": [40, 100]}" "RHYTHM_NOW=2026-01-15T12:00Z" \
    "TOKEN_BURN_STATE_DIR=$T/burn" "SPAWN_PLACE_BURN_CMD=$T/bin/burn" "BURN_JSON=$T/burn.json" \
    "SPAWN_PLACE_ARCHIVED_CMD=$T/bin/archived-live" "SPAWN_PLACE_PAUSED_CMD=$T/bin/archived-live" \
    "SPOOL_AGENT_HOME=$T/agent-home" "SPAWN_ISSUE=SPL-1" \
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
    spl_box_stats_sample() { return 1; }  # no sample of the real box at each launch: no case reads one
    sleep() { if [[ "$*" == 0.2 ]]; then command sleep 0.02; else command sleep "$@"; fi; }  # the poll on the launcher stub
    '"$a"
}
hubrow() { jq -c --arg i "$1" '.[] | select(.ask_id == $i)' "$T/hub/main.json" 2>/dev/null; }
listrow() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -c --arg i "$1" '.asks[] | select(.ask_id == $i)'; }
put() {  # ID FROM TOPIC SUMMARY
  HUB_DIR="$T/hub" "$T/bin/hub" ask put --fleet main --id "$1" --kind task --role orch --from "$2" --topic "$3" --summary "$4" >/dev/null
}
sends() { cat "$T/send.log" 2>/dev/null; }
# line_up: the put ask ID in line as the real enqueue on pc leaves it (case 0), by one process.
# For the cases about the placer: the brief is valid, names topic ...3170, and its vendor stays.
line_up() {  # ID CLASS PLACEMENT
  HUB_DIR="$T/hub" SPOOL_ROOT="$T/pc/spool" SEND_LOG="$T/send.log" "$T/bin/hub" ask line --fleet main --id "$1" --class "$2" --placement "$3"
}
A1=a1a1a1a1-0000-4000-8000-000000000001
A2=a2a2a2a2-0000-4000-8000-000000000002
A3=a3a3a3a3-0000-4000-8000-000000000003
A4=a4a4a4a4-0000-4000-8000-000000000004
OWNER_TOPIC=c9beaa77-1111-4222-8333-444455556666

# 0. SPL-10288: line_up leaves what the real enqueue leaves, and what it costs -----
shims="$T/shims"; mkdir -p "$shims"
for c in jq yq git python3 grep sed awk cat date dirname spool tmux; do
  real="$(command -v "$c")" || real=false  # no spool or tmux on a CI runner: counted all the same
  printf '#!/bin/sh\necho %s >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$shims/$c"; chmod +x "$shims/$c"
done
counted() { : >"$T/$1.n"; SHIM_LOG="$T/$1.n" PATH="$shims:$PATH" "${@:2}"; }  # NAME CMD...: its processes, one per line in NAME.n
real_up() { on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS="$2" SPAWN_PLACE="$3" >/dev/null 2>&1; }
left0() {  # every file under the hub, the spool root and the briefs, and the notes; the times as T, no journal.log and no empty .issue.lock
  (cd "$T" && find hub pc briefs send.log -type f ! -name journal.log ! -name .issue.lock | sort | while read -r f; do
    echo "== $f"; if [[ "$f" == *.json ]]; then jq -S . "$f"; else cat "$f"; fi; done) |
    sed -E 's/[0-9]{10}(\.[0-9]+)?/T/g; s/20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z/T/g'
}
cp -a "$T/pc" "$T/pc.0"; cp -a "$T/briefs" "$T/briefs.0"
clean0() { rm -rf "$T/hub" "$T/pc" "$T/briefs"; mkdir "$T/hub"; cp -a "$T/pc.0" "$T/pc"; cp -a "$T/briefs.0" "$T/briefs"; : >"$T/send.log"; }
Z1=c0c0c0c0-0000-4000-8000-000000010288
for z in claude:c0-plain grok:hand-sat-c0-pinned agy:hand-sat-c0-reviewer; do
  for how in real_up line_up; do
    clean0; sl="${z#*:}"; printf '# Lane brief: R7 reviewer, review only\nClass: bug\n%s\n' "$ES" >"$T/briefs/${sl#hand-sat-}.md"
    put "$Z1" c-002@box-desk dispatch-c0 "SPAWN REQUEST $sl"
    counted "$how" "$how" "$Z1" bug "$z"; left0 >"$T/$how.left"
  done
  if diff "$T/real_up.left" "$T/line_up.left" >"$T/left.diff" && grep -q '"state": "queued"' "$T/real_up.left"; then pass "0. $z: line_up leaves the files the real enqueue leaves"
  else fail "0. $z: line_up is not the real enqueue: $(cat "$T/left.diff")"; fi
done
n="$(grep -c . "$T/line_up.n")" r="$(grep -c . "$T/real_up.n")"
(( n <= 2 && r > 50 )) && pass "0. a row in line costs $n process(es) (CONTROL the real enqueue: $r)" || fail "0. a row in line costs $n processes, want at most 2 (the real enqueue: $r)"
clean0; rm -rf "$T/pc.0" "$T/briefs.0" "$T/send.log"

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
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$A2" SPAWN_CLASS=bug >/dev/null 2>&1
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
  out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$n" SPAWN_CLASS=bug SPOOL_FROM_GUARD_PROC="$P8" SPOOL_FROM_GUARD_PID="$pid" \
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

# lines moved to spl-spawn-queue-gap.tst.sh (SPL-9086); their helper definitions stay:
GQ="$T/pc/spool/asks"; HB="$T/pc/spool/c-281"; mkdir -p "$HB"
gap() {  # MIN_AGO_LAUNCH [env...]: the room verdict, launch MIN_AGO_LAUNCH ago
  local ago="$1"; shift
  touch -d "@$(( $(date +%s) - ago * 60 ))" "$GQ/.place.last"
  # shellcheck disable=SC2016 # expanded in the child shell
  on pc 'spl_asks_init >/dev/null 2>&1; if why="$(spl_spawn_place_no_room)"; then echo "hold: $why"; else echo room; fi' SPAWN_PLACE_GAP_MIN=10 "$@" 2>&1
}
iso() { date -u -d "@$(( $(date +%s) - $1 * 60 ))" +%Y-%m-%dT%H:%M:%SZ; }
burn() { printf '%s\tagy\tgemini\t%s\t%s\t0\t0\t0\t%s\t0\n' "$1" "$(( ($(date +%s) - $2 * 60) / 60 * 60 ))" "$3" "$4" >"$T/burn/buckets.tsv"; }
hubburn() { jq -n --arg a "$1" --arg b "$2" --argjson m "$3" --arg t "$(iso "$4")" '{by_agent: [{agent_id: $a, box: $b, vendor: "agy", is_metered: $m, last_active: $t}]}' >"$T/burn.json"; }
gapcount() {  # prints "<held minutes> <first free minute>" over minutes 0..11
  local m held=0 free=-1 o
  for m in 0 1 2 3 4 5 6 7 8 9 10 11; do
    o="$(gap "$m")"
    if [[ "$o" == hold:* ]]; then held=$((held + 1)); elif (( free < 0 )); then free=$m; fi
  done
  echo "$held $free"
}
CD="$T/pc/spool/dispatch/cordon"; mkdir -p "$CD"
cordon() {  # BOX MIN AT: written AT seconds after "now" (the launch at minute 0)
  printf 'until=%s at=%s by=c-001 min=%s\n' "$(( $(date +%s) + $2 * 60 ))" "$(date -u -d "@$(( $(date +%s) + $3 ))" +%FT%TZ)" "$2" >"$CD/$1"
}
W7096="$T/pc/spool/asks/.place.wait"; cp "$W7096" "$W7096.keep"
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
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
out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$F1" 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$F1")")" == open ]] && grep -q "FATAL SPAWN_CLASS must be ci, refactor, bug or feature" <<<"$out" &&
  pass "enqueue with no SPAWN_CLASS: refused with the four values, the ask stays open" || fail "no class: $out | $(hubrow "$F1")"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$F1" SPAWN_CLASS=chore >/dev/null 2>&1 && fail "class chore taken" || pass "enqueue: SPAWN_CLASS=chore refused"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$B1" SPAWN_CLASS=bug SPAWN_BYPASS=$BYPASS_MSG >/dev/null 2>&1 && fail "a bypass on a bug was taken" ||
  pass "enqueue: SPAWN_BYPASS on a bug refused"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$F1" SPAWN_CLASS=feature SPAWN_BYPASS=8cb6cc7d >/dev/null 2>&1 && fail "a short bypass id was taken" ||
  pass "enqueue: SPAWN_BYPASS must be a full owner msg id"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$F1" SPAWN_CLASS=feature SPAWN_URGENT=1 >/dev/null 2>&1 && fail "an urgent feature was taken" ||
  pass "enqueue: SPAWN_URGENT on a feature refused"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$F1" SPAWN_CLASS=feature >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$R1" SPAWN_CLASS=refactor >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$B1" SPAWN_CLASS=bug >/dev/null 2>&1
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
out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$X1" SPAWN_CLASS=feature SPAWN_BYPASS=$BYPASS_MSG 2>&1)"
grep -q "BYPASS on owner msg 8cb6cc7d: recorded" <<<"$out" && [[ "$(jq -r .flag_msg <<<"$(hubrow "$X1")")" == "$BYPASS_MSG" ]] &&
  grep -q "$X1"$'\t'"$BYPASS_MSG"$'\t'"c-001@box-desk" "$T/pc/spool/asks/bypass.tsv" &&
  pass "bypass: on the hub row and in the local bypass log (ask, owner msg, who)" || fail "bypass record: $out | $(hubrow "$X1")"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$C1" SPAWN_CLASS=ci >/dev/null 2>&1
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
got="$(on pc do_spl_spawn_share SPAWN_SHARE_FORMAT=json ASKS_HUB_CMD="$T/bin/bighub" TMPDIR="$T/sharetmp" 2>"$T/big-err")"  # stdout only: no cnf here, so the refactor floor WARNs (SPL-9837)
[[ "$(stat -c %s "$T/big-asks.json")" -gt "$(getconf ARG_MAX)" && -n "$want" && "$got" == "$want" ]] &&
  pass "an asks list over ARG_MAX: the same share, read from a file (SPL-1854)" ||
  fail "big asks ($(stat -c %s "$T/big-asks.json") bytes, ARG_MAX $(getconf ARG_MAX)): $(head -c 300 <<<"$got") $(tail -c 300 "$T/big-err")"
[[ -z "$(ls -A "$T/sharetmp")" ]] && pass "the share leaves no temp dir" || fail "temp left: $(ls -A "$T/sharetmp")"
on pc do_spl_spawn_share ASKS_HUB_CMD=false TMPDIR="$T/sharetmp" >/dev/null 2>&1 && fail "a dead hub gave a share" ||
  { [[ -z "$(ls -A "$T/sharetmp")" ]] && pass "a dead hub: no share and no temp dir left" || fail "temp left on a hub error: $(ls -A "$T/sharetmp")"; }

# 11. SPL-2042: a hand-off blocks only the asks that need the holder --------------
# the supply cases are above: from here its hourly check is done (it reads the whole share in every tick)
touch -d '+1 day' "$T/pc/spool/asks/.share.refactor.last" "$T/pc/spool/asks/.share.bug.last"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$R1" --by c-001@box-desk --reason "placed: c-314@box-desk" >/dev/null
H1=e1e1e1e1-0000-4000-8000-000000000001; L1=e2e2e2e2-0000-4000-8000-000000000002
L2=e3e3e3e3-0000-4000-8000-000000000003; K1=e4e4e4e4-0000-4000-8000-000000000004; L3=e5e5e5e5-0000-4000-8000-000000000005
put "$H1" c-002@box-desk dispatch-88982c94-h "SPAWN REQUEST needs judgement"
put "$L1" c-002@box-desk dispatch-88982c94-l "SPAWN REQUEST has a brief"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$H1" SPAWN_CLASS=bug >/dev/null 2>&1
line_up "$L1" bug claude:hub-pg-split
: >"$T/send.log"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=c-401 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$H1")")" == acked && "$(jq -r .reason <<<"$(hubrow "$L1")")" == "placed: c-401@box-desk" ]] &&
  grep -q "place ask ${H1:0:8} now" "$T/send.log" &&
  pass "queue [no placement, launchable]: the head is handed to the holder and the launchable ask is placed, one tick (SPL-2042, SPL-9674)" || fail "hand H1: $out | $(hubrow "$H1") | $(hubrow "$L1") | $(sends)"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$H1")")" == acked && "$(grep -c "place ask ${H1:0:8} now" "$T/send.log")" == 1 ]] && grep -q "ask ${H1:0:8} is with the holder" <<<"$out" &&
  pass "the next tick says the head is with the holder and does not hand it again" || fail "with the holder: $out | $(sends)"
put "$L2" c-002@box-desk dispatch-88982c94-m "SPAWN REQUEST has a brief too"
line_up "$L2" bug claude:hub-pg-split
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
line_up "$K1" bug claude:hub-pg-split
line_up "$L3" bug claude:hub-pg-split
HUB_DIR="$T/hub" "$T/bin/hub" ask ack --fleet main --id "$K1" --by c-001@box-desk >/dev/null
: >"$T/launch.log"
out="$(on pc do_spl_spawn_place 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$K1")")" == acked && "$(jq -r .reason <<<"$(hubrow "$L3")")" == placed:* && "$(grep -c . "$T/launch.log")" == 1 ]] &&
  pass "an ask somebody is starting holds only itself: the next one starts, it does not start twice (SPL-9542)" || fail "launch in flight: $out | $(hubrow "$L3")"
for i in "$H1" "$K1" "$L3"; do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done
on pc do_spl_spawn_place >/dev/null 2>&1
grep -q "^${F1}$" "$T/pc/spool/asks/.place.handed" && ! grep -q "^${H1}$" "$T/pc/spool/asks/.place.handed" &&
  pass "the hand-off record is pruned once its ask left the line (control: a handed ask still queued stays)" ||
  fail "stale hand-off record: $(cat "$T/pc/spool/asks/.place.handed")"

# lines moved to spl-spawn-queue-pin.tst.sh (SPL-9086); their helper definitions stay:
qids() { HUB_DIR="$T/hub" "$T/bin/hub" ask list --fleet main --role orch | jq -r '.asks[] | select(.state == "queued" or .state == "acked") | .ask_id'; }
P1=d1d1d1d1-0000-4000-8000-000000000001; P3=d3d3d3d3-0000-4000-8000-000000000003
P5=d5d5d5d5-0000-4000-8000-000000007944
W1=d4d4d4d4-0000-4000-8000-000000000004; W2=d5d5d5d5-0000-4000-8000-000000000005
W3=d6d6d6d6-0000-4000-8000-000000000006
pinwait() { grep "^$1"$'\t' "$T/pc/spool/asks/.place.wait" 2>/dev/null | cut -f3; }
G1=9a9a9a9a-0000-4000-8000-000000000001; G2=9b9b9b9b-0000-4000-8000-000000000002
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# lines moved to spl-spawn-queue-dark.tst.sh (SPL-9086); their helper definitions stay:
D1=9c9c9c9c-0000-4000-8000-000000000001; D2=9d9d9d9d-0000-4000-8000-000000000002
D3=9e9e9e9e-0000-4000-8000-000000000003
D5=90909090-0000-4000-8000-000000000005
dark_row() {  # ID SLUG
  put "$1" c-002@box-desk "dispatch-5143-${1:0:4}" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
}
dark_tick() {  # [env...]: a tick once the 10 min gap has passed
  [[ ! -e "$T/pc/spool/asks/.place.last" ]] || touch -d "@$(( $(date +%s) - 11 * 60 ))" "$T/pc/spool/asks/.place.last"
  on pc do_spl_spawn_place SPAWN_PLACE_GAP_MIN=10 SPAWN_PLACE_DARK_RETRY_MIN=0 LAUNCH_DARK_SLUG=dark-pin "$@" 2>&1
}
dark_placed() { local i n=0; for i in "$@"; do [[ "$(jq -r .reason <<<"$(hubrow "$i")")" == placed:* ]] && n=$((n + 1)); done; echo "$n"; }
E1=e8e8e8e8-0000-4000-8000-00000000000; E7=e7e7e7e7-0000-4000-8000-00000000000
DF="$T/pc/spool/asks/.place.dark"
dk_tick() { dark_tick SPAWN_PLACE_DARK_RETRY_MIN=30 "LAUNCH_DARK_SLUG=dk1 dk2 dk3 dk4 dk5" "$@"; }
dk_clean() { for i in $(qids); do HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$i" --by c-001@box-desk --reason "placed: c-499@box-desk" >/dev/null; done; rm -f "$DF" "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; : >"$T/send.log"; }
N1=5f5f5f5f-0000-4000-8000-000000000001; N2=5e5e5e5e-0000-4000-8000-000000000002; N3=5d5d5d5d-0000-4000-8000-000000000003
O1=5c5c5c5c-0000-4000-8000-000000000001
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# lines moved to spl-spawn-queue-ui-swap.tst.sh (SPL-9086); their helper definitions stay:
U1=b7b7b7b7-0000-4000-8000-000000000001
printf 'env:\n  box:\n    agent_split:\n      mistral_review_allowed: true\n' >"$T/review-on.yaml"
D1=bcbcbcbc-0000-4000-8000-000000000001; D2=bdbdbdbd-0000-4000-8000-000000000002
R1=c3c3c3c3-0000-4000-8000-000000000001; R2=c4c4c4c4-0000-4000-8000-000000000002
R3=c5c5c5c5-0000-4000-8000-000000000003
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# lines moved to spl-spawn-queue-agy-out.tst.sh (SPL-9086); their helper definitions stay:
WD13="$T/pc/spool/dispatch/wd"
AR="$T/pc/spool/dispatch/agent-run.tsv"
agyout() { on pc 'spl_spawn_place_agy_out' 2>&1; }
runrep() { { echo "# agent-run v1 ${2:-$(date +%s)}"; for i in $1; do printf '%s\trun\n' "$i"; done; } >"$AR"; }
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP"
AGH="$T/agyhome13b2b"; mkdir -p "$AGH/.gemini/antigravity-cli/log"
AGA="$(printf '%s' fixture@example.com | sha256sum | cut -c1-8)"
agyq() { on pc 'spl_spawn_place_agy_out' SPOOL_AGY_FALLBACK_CNF="${1:-$T/agyfb.yaml}" SPOOL_AGENT_HOME="$AGH" SPOOL_AGY_QUOTA_CMD=false SPOOL_AGY_MODELS_CMD=false 2>&1; }
quota() { printf 'gemini-weekly\t%s\t%s\ngemini-5h\t0.900000\t-\n3p-weekly\t%s\t2026-12-06T09:30:19Z\n3p-5h\t1.000000\t-\n' "$1" "$2" "${3:-0.000000}" >"$VP/agy-quota.tsv"; echo "$AGA" >"$VP/agy-quota.tsv.account"; }
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.3/a-679"
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-665"
printf '#!/usr/bin/env bash\ncat -- "$AGYQ_OUT"\n' >"$T/bin/agyq"; chmod +x "$T/bin/agyq"
agyread() {  # WEEKLY 5H [CMD]: one fresh read through the lib, its cache dropped first
  printf 'gemini-weekly\t%s\t-\ngemini-5h\t%s\t-\n3p-weekly\t0.000000\t-\n3p-5h\t0.000000\t-\n' "$1" "$2" >"$T/agyq.out"
  rm -f "$VP/agy-quota.tsv"
  on pc 'source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh"; spool_agy_quota >/dev/null' \
    SPOOL_AGY_FALLBACK_CNF="$T/agyfb.yaml" SPOOL_AGY_PROBE_DIR="$VP" SPOOL_AGY_QUOTA_CMD="${3:-$T/bin/agyq}" AGYQ_OUT="$T/agyq.out" >/dev/null 2>&1
}
VP="$T/pc/spool/dispatch/vendor-probe"; mkdir -p "$VP" "$WD13/ctx.1/a-701" "$WD13/ctx.3/a-701"
until_in() { local u; u="$(sed -nE 's/^agy is out of quota until ([0-9TZ:-]+) .*/\1/p' <<<"$1")"; [[ -n "$u" ]] || return 1; u="$(date -u -d "$u" +%s)" || return 1; (( u - $(date +%s) >= $2 - 120 && u - $(date +%s) <= $2 + 120 )); }
banner() { printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in %s.\n' "$2" >"$WD13/ctx.3/$1/pane"; }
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
WDB="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDB"
B1=bbbb0041-0000-4000-8000-000000000041
agyp() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["a-958","c-394"]')" "$@" 2>&1; }
B1=bbbb0043-0000-4000-8000-000000000043
agyc() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON="$(load '["c-394"]')" "$@" 2>&1; }
B1=bbbb0048-0000-4000-8000-000000000048
B1=bbbb0049-0000-4000-8000-000000000049
B1=bbbb004a-0000-4000-8000-00000000004a
B1=bbbb0045-0000-4000-8000-000000000045
B1=bbbb0046-0000-4000-8000-000000000046
WDH="$T/pc/spool/dispatch/wd/ctx.3/a-860"; mkdir -p "$WDH"
B1=bbbb0047-0000-4000-8000-000000000047
B1=bbbb0044-0000-4000-8000-000000000044
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# 13b5. SPL-5078: an agy hold names its box. On 2026-11-04 every agy row waited
# on a banner of one box while agy answered on the other; on 2026-11-06 one box
# lost the agy program and its login, and a launch there would fail and retry.
loadc() { printf '{"hub":"ok","load":[{"box":"sat","here":false,"live":true,"busy_ids":["a-958"],"clis":%s,"src":"box"}]}' "$1"; }
C1=bbbb0051-0000-4000-8000-000000000051
printf 'Kind: specs_and_docs\nReview csi-spl-doc/doc/md/agy-box.md\n%s\n' "$ES" >"$T/briefs/agy-box.md"
agyb() { on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/load" "$@" 2>&1; }
newc() { HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$C1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1; C1="bbbb00$1-0000-4000-8000-0000000000$1"; put "$C1" c-002@box-desk dispatch-placer-agy-box "SPAWN REQUEST agy box $1"; line_up "$C1" bug agy:agy-box; rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"; }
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
line_up "$D1" bug claude:no-agy
rm -f "$T/pc/spool/asks/.place.last" "$T/loadn.count"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place SPAWN_PLACE_LOAD_CMD="$T/bin/loadn" LOAD_COUNT="$T/loadn.count" LOAD_JSON="" "PICK=box-desk reason=below its low mark" LAUNCH_ID=c-561 2>&1)"
[[ ! -e "$T/loadn.count" && "$(jq -r .reason <<<"$(hubrow "$D1")")" == "placed: c-561@box-desk" ]] &&
  pass "SPL-5078: no row placed as agy or mistral: the row launches and the lane map is not called" ||
  fail "no agy row: count $(wc -l <"$T/loadn.count" 2>/dev/null) | $out | $(hubrow "$D1")"
HUB_DIR="$T/hub" "$T/bin/hub" ask "done" --fleet main --id "$D1" --by c-001@box-desk --reason "next case" >/dev/null 2>&1
D2=bbbb0062-0000-4000-8000-000000000062
put "$D2" c-002@box-desk dispatch-placer-agy-count "SPAWN REQUEST agy count"
line_up "$D2" bug agy:agy-box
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
line_up "$D3" bug mistral:w4-hover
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
line_up "$Q3" bug agy:agy-direct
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
line_up "$W2" bug claude:here-brief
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
line_up "$W3" bug claude:lost-brief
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
out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$H1" SPAWN_CLASS=bug 2>&1)"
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
out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$H2" SPAWN_CLASS=bug SPAWN_SHARE_DISPATCH= 2>&1)"
[[ "$(jq -r .state <<<"$(hubrow "$H2")")" == queued && ! -s "$T/send.log" ]] &&
  grep -q "WARN the note to human sender HUM-10@box-desk (topic dispatch-5ea2e615-h) was NOT delivered: nobody holds the dispatch lease" <<<"$out" &&
  pass "human sender, no dispatch lease: queued, nothing sent, one WARN" || fail "human no lease: $out | $(sends)"
put "$H3" c-002@sat "$OWNER_TOPIC" "SPAWN REQUEST from an agent"
: >"$T/send.log"
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$H3" SPAWN_CLASS=bug >/dev/null 2>&1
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
# a row queued before SPL-9316 put its discussion on it
undisc() { local f="$1" t; t="$(mktemp)"; jq --arg i "$E10" 'if type == "array" then map(if .ask_id == $i then .discussion = "" else . end) else .discussion = "" end' "$f" >"$t" && cat "$t" >"$f"; rm -f "$t"; }
undisc "$T/hub/main.json"; undisc "$T/pc/spool/asks/$E10.json"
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
out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$N1" SPAWN_CLASS=bug SPAWN_BYPASS=$SEAT_GO 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$N1")")" == open ]] && grep -q "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only" <<<"$out" &&
  pass "19b. the review-seat GO with no placement: refused" || fail "19b. no place: rc=$rc $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$O1" SPAWN_CLASS=bug SPAWN_BYPASS=$BYPASS_MSG SPAWN_PLACE=claude:seat2-reviewer 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(jq -r .state <<<"$(hubrow "$O1")")" == open ]] && grep -q "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only" <<<"$out" &&
  ! grep -q "$O1" "$T/pc/spool/asks/bypass.tsv" &&
  pass "19c. another owner msg id on a bug review seat: still refused, nothing logged" || fail "19c. other id: rc=$rc $out"
line_up "$FE" feature claude:feat-x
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
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$P5" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$P3" SPAWN_CLASS=bug >/dev/null 2>&1
on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID="$P1" SPAWN_CLASS=feature >/dev/null 2>&1
out="$(on pc do_spl_spawn_queue SPAWN_QUEUE_SHARE=0 HUB_PRIOS="{\"$D1\": 1, \"$D5\": 5}" 2>&1)"
qpos() { grep -E "^[0-9]+/[0-9]+ +$2 +$3 +${1:0:8} " <<<"$out" | cut -d/ -f1; }
[[ "$(sed -n 1p <<<"$out")" == "PRIO-01: "* && "$(sed -n 2p <<<"$out")" =~ ^POS\ +PRIO\ +CLASS\ +ASK ]] && [[ -n "$(qpos "$P1" 1 feature)" && -n "$(qpos "$P3" 3 bug)" && -n "$(qpos "$P5" 5 bug)" ]] &&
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
HUB_DIR="$T/hub" "$T/bin/hub" ask queue --fleet main --id "$K2" --by c-001@box-desk --class bug >/dev/null  # queued before SPL-9316, no discussion
on pc do_spl_spawn_enqueue ASK_ID="$K2" SPAWN_CLASS=bug ASK_DISCUSSION="$DA" >/dev/null 2>&1
[[ "$(kdisc "$K2")" == "$DA/queued" ]] && pass "21. B10b: an ask already queued gets it too, still queued" || fail "21. B10b queued ask: $(kdisc "$K2")"
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=bug ASK_DISCUSSION=59f725e4 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"ASK_DISCUSSION must be"* && "$(kdisc "$K3")" == /open ]] &&
  pass "21. B10b: a bad ASK_DISCUSSION is refused, the ask not queued" || fail "21. B10b bad id: rc $rc $(kdisc "$K3"): $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$K3" SPAWN_CLASS=bug 2>&1)"
[[ "$(kdisc "$K3")" == /open && "$out" == *"not queued: no live discussion"* ]] && pass "21. B10b: no ASK_DISCUSSION and none named: refused, the row not queued (SPL-9316)" || fail "21. B10b control: $(kdisc "$K3")"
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
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID=c1250005 SPAWN_CLASS=feature SPAWN_PARENT_LANE=c-125 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"a helper needs SPAWN_PLACE"* && "$(qst 5)" == open/ ]] &&
  pass "22. C125: a helper with no SPAWN_PLACE is refused" || fail "22. C125 no place: rc $rc: $out"
out="$(on pc do_spl_spawn_enqueue ASK_ID=c1250005 SPAWN_CLASS=feature SPAWN_PLACE=claude:q9-help-5 2>&1)"
[[ "$(qst 5)" == queued/7c0de153-0000-4000-8000-000000003170 && "$(plines 5)" == 0 ]] &&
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
rc=0; out="$(on pc do_spl_spawn_enqueue ASK_DISCUSSION=7c0de153-0000-4000-8000-000000003170 ASK_ID=c5950003 SPAWN_CLASS=bug SPAWN_TAKEOVER_OF=c-595 2>&1)" || rc=$?
[[ $rc != 0 && "$out" == *"a takeover needs SPAWN_PLACE"* && "$(tst 3)" == open ]] &&
  pass "22b. SPL-8307: a takeover with no SPAWN_PLACE is refused" || fail "22b. no place: rc $rc: $out"
out="$(tko 4)"
[[ "$(tst 4)" == queued && "$(tlines 4)" == 0 ]] &&
  pass "22b. SPL-8307 CONTROL: no SPAWN_TAKEOVER_OF queues as before, no Takeover-Of: line" || fail "22b. control: $(tst 4) $(tlines 4): $out"
for n in 1 2 3 4; do HUB_DIR="$T/hub" "$T/bin/hub" ask dead --fleet main --id "c595000$n-0000-4000-8000-00000000000$n" --by c-001@box-desk --reason tko >/dev/null 2>&1; done

# lines moved to spl-spawn-queue-cron.tst.sh (SPL-9086); their helper definitions stay:
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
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
H1=71111111-0000-4000-8000-000000000001 H2=72222222-0000-4000-8000-000000000002 H3=73333333-0000-4000-8000-000000000003
printf '#!/usr/bin/env bash\nif [ "$1" = aaaaaaaa ]; then echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-01T08:59:43Z\\"}"; elif [ "${#1}" = 8 ]; then echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}"; else echo "{\\"lanes\\":[]}"; fi\n' >"$T/bin/archived"; chmod +x "$T/bin/archived"
archq() {  # ASK_ID TOPIC SLUG
  put "$1" c-002@box-desk "$2" "SPAWN REQUEST $3"
  on pc do_spl_spawn_enqueue "${EH2[@]}" ASK_ID="$1" SPAWN_CLASS=feature SPAWN_PLACE="claude:$3" >>"$T/enq.log" 2>&1
}
printf '#!/usr/bin/env bash\necho "flag provided but not defined: -topic"; exit 2\n' >"$T/bin/archived-old"; chmod +x "$T/bin/archived-old"
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[{\\"agent\\":\\"c-9\\"}]}"\n' >"$T/bin/archived-older"; chmod +x "$T/bin/archived-older"
printf '#!/usr/bin/env bash\ncase "$1" in aaaaaaaa*) echo "{\\"lanes\\":[],\\"topic_archived_at\\":\\"2026-11-15T16:22:00Z\\"}";; ????????) echo "{\\"lanes\\":[],\\"topic\\":\\"$1-0000-4000-8000-000000000000\\"}";; *) echo "{\\"lanes\\":[]}";; esac\n' >"$T/bin/archived-j"; chmod +x "$T/bin/archived-j"
printf '#!/usr/bin/env bash\necho "$1" >>"%s"\nexec "%s" "$1"\n' "$T/archived-j.calls" "$T/bin/archived-j" >"$T/bin/archived-jc"; chmod +x "$T/bin/archived-jc"
D1=90390001-0000-4000-8000-000000000001 D2=90390002-0000-4000-8000-000000000002 D3=90390003-0000-4000-8000-000000000003
D5=90390005-0000-4000-8000-000000000005
DV5=3c40ab10-1135-5e7b-bb89-a925a9cd25f4
DH=$'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-1\n'"$RL"
dbrief() { printf '# Lane brief: %s\n\n%s\n%s\n' "$1" "$DH" "$2" >"$T/briefs/$1.md"; }
dput() { put "$1" c-002@box-desk "$DV5" "SPAWN REQUEST $2"; }  # the ask on the spool task, as c-370's and c-372's
dline() { grep -m1 '^Discussion:' "$T/briefs/$1.md"; }
AS="$T/asks-seat.log"; printf '#!/usr/bin/env bash\ncat >>"%s"; echo seat-alert-1\n' "$AS" >"$T/bin/alert"; chmod +x "$T/bin/alert"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/alert-no"; printf '#!/usr/bin/env bash\nexit 11\n' >"$T/bin/send-no"; chmod +x "$T/bin/alert-no" "$T/bin/send-no"
Q40="$T/pc/spool/asks"
seat_clear() {  # no other queued row in the way, no alarm or wait state
  jq 'map(if .state == "queued" or .state == "acked" then .state = "done" else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
  rm -f "$Q40/.place.seat-alarm" "$Q40/.place.seat-alarm.last" "$Q40/.place.seat-held" "$Q40/.place.wait" "$Q40/.place.last" "$AS" "$T/send.log" "$T/launch.log.seat"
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
L1="- ask ${K1:0:8}, N min in line, held by: window ceiling; reviews: SPL-6213 \"R7 reviewer for SPL-6213 (a signalled pre-push run ends INTERRUPTED), grok, code review only\"; seat: claude; author: c-982@box-b"
L3="- ask ${K3:0:8}, N min in line, held by: window ceiling; reviews: SPL-6214 \"R7 reviewer, no author line\"; seat: claude"
seatlines() { sed -E 's/^(- ask [0-9a-f]{8}), 3[0-9] min in line/\1, N min in line/' "$AS" 2>/dev/null; }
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
# the moved cases placed or closed the rows they queued; so do the rows still queued here
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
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
fall_q() {  # ASK VENDOR SLUG MIN HEADING: brief SLUG, queued pinned as VENDOR:hand-sat-SLUG, MIN minutes ago, held since (SPL-10058)
  printf '%s\t%s\t%s\n' "$1" "$(( $(date +%s) - $4 * 60 ))" "$(date +%s)" >>"$Q40/.place.seat-held"
  printf '# Lane brief: %s\nClass: bug\n%s\n' "$5" "$ES" >"$T/briefs/$3.md"
  put "$1" c-002@box-desk "dispatch-$3" "SPAWN REQUEST hand-sat-$3"
  line_up "$1" bug "$2:hand-sat-$3"
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $4 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
tick41h() { : >"$T/launch.log"; tick40 SPAWN_PLACE_PICK_CMD="$T/bin/pick-fall" SPAWN_PLACE_SEAT_OVERFLOW=300 SPAWN_PLACE_LOAD_CMD="$T/bin/load" LOAD_JSON='{"hub":"ok","load":[]}' "$@"; }
seat_clear; fall_q "$K1" agy p41h-reviewer 61 "R7 reviewer for SPL-6617, review only"
out="$(tick41h LAUNCH_ID=a-591)"; cp "$T/launch.log" "$T/launch41h.1"
out+="$(tick41h LAUNCH_ID=a-593)"
grep -qx "agy auto $T $T/briefs/p41h-reviewer.md p41h-reviewer SPAWN_BOX=box-b" "$T/launch41h.1" && [[ ! -s "$T/launch.log" ]] &&
  [[ "$(alarms)" == 0 && "$(posts)" == 0 && "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-591@box-desk" ]] &&
  grep -q "ask ${K1:0:8} is a review seat pinned to sat: box sat at 296% is past its overflow mark (270%.*; it falls over to box-b" <<<"$out" &&
  pass "41h. PROOF an agy review seat pinned to sat at 296% (past its 270%), 61 min in line, box-b at 237% with agy: placed on box-b, 0 alarms" ||
  fail "41h. fall-over: launch=$(cat "$T/launch41h.1") then $(cat "$T/launch.log") alarms=$(alarms) | $(hubrow "$K1") | $out"
seat_clear; fall_q "$K1" agy p41h-reviewer 61 "R7 reviewer for SPL-6617, review only"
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
seat_clear; fall_q "$K1" claude p41k-reviewer 61 "R7 reviewer for SPL-6617, review only"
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
  line_up "$1" bug "agy:$2"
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
# 41s. SPL-7935: on 2026-12-14 a grok review seat pinned to one box was started
# on sat, which had the grok program and no grok login. The pin's box is full
# and box-b has room; what box-b can start is what the real spool_vendor_clis
# reads in box-b's agent home, carried as the cli= of its BOX-0 row to the real
# do_spl_box_pick, the fleet pick of the placer's fall-over. No sign-in, or grok
# past its weekly mark there: the seat holds on its pin. So it does when the
# brief's "Box: <box> ONLY" names another box than the pin. CONTROL: box-b
# signed in: it falls over and launches there, as before.
cat >"$T/bin/hub-41s" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) echo '{"low":50,"high":90,"box_order":["sat","box-b"],"boxes":{},"source":"hub"}' ;;
  box-stats) echo '{"rows":[{"box":"sat","at":"2026-12-21T13:30:00Z","load5":47.4,"cpus":16,"mem_avail_kb":60000000,"disks":[]},{"box":"box-b","at":"2026-12-21T13:30:00Z","load5":8,"cpus":16,"mem_avail_kb":60000000,"disks":[]}],"hours":[]}' ;;
  box-beat) echo '{"rows":[]}' ;;
  lane) printf '{"fleet":"main","lanes":[{"agent_id":"BOX-0","agent_box":"sat","state":"live","age_s":60,"scope":"mem_kb=1 cli=claude,grok wk=grok:40 live=c-001"},{"agent_id":"BOX-0","agent_box":"box-b","state":"live","age_s":60,"scope":"mem_kb=1 cli=%s wk=grok:%s live=c-001"}]}\n' "$CLI41" "$WK41" ;;
esac
STUB
cat >"$T/bin/pick-41s" <<STUB
#!/usr/bin/env bash
export LANE_FLEET=main LANE_BOX=box-desk LANE_HUB_CMD="$T/bin/hub-41s" LANE_CI_CMD="echo 0" LANE_QUOTA_CMD=echo SPOOL_VENDOR_CLIS_CMD="echo claude,grok"
export BOX_PICK_CNF="$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x SPL_PRIVATE_CNF="$T/none.yaml" SPL_PRIVATE_WARN=0
do_log() { echo "\$*"; }; do_require_bin() { return 0; }
source "$PROJ_ROOT/src/bash/run/spl-box-pick.func.sh"; do_spl_box_pick
STUB
chmod +x "$T/bin/hub-41s" "$T/bin/pick-41s"
clis41s() { env -u SPOOL_VENDOR_CLIS_CMD HOME="$T/home41s" SPOOL_AGENT_USER=x bash -c '
  source "'"$PROJ_ROOT"'/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  spool_resolve_bins() { :; }; spool_agent_exec() { bash -c "$1"; }
  CLAUDE_BIN=true GROK_BIN=true AGY_BIN=no-x QWEN_BIN=no-x MISTRAL_BIN=no-x CODEX_BIN=no-x; spool_vendor_clis' 2>/dev/null; }
tick41s() { tick41h SPAWN_PLACE_PICK_CMD="$T/bin/pick-41s" CLI41="$(clis41s)" "$@"; }
mkdir -p "$T/home41s/.grok"
for c in 'has no grok login||40|' 'has an empty login file|empty|40|' 'has grok past its weekly mark|{"t":1}|100|' 'is the box of the brief'"'"'s ONLY line, not the pin|{"t":1}|40|Box: box-b ONLY'; do
  IFS='|' read -r cn login wk line <<<"$c"
  rm -f "$T/home41s/.grok/auth.json"
  [[ -z "$login" ]] || printf '%s' "${login#empty}" >"$T/home41s/.grok/auth.json"
  seat_clear; ES="$ES"$'\n'"$line" fall_q "$K1" grok p41s-reviewer 31 "R7 reviewer for SPL-7935, review only"
  out="$(tick41s WK41="$wk" LAUNCH_ID=g-604)"
  [[ ! -s "$T/launch.log" && "$(jq -r .state <<<"$(hubrow "$K1")")" == queued ]] && ! grep -q 'falls over' <<<"$out" &&
    grep -q "ask ${K1:0:8} is pinned to sat: box sat at 296% is past its overflow mark (270%" <<<"$out" &&
    pass "41s. a grok review seat pinned to a full sat, box-b with room $cn: held on sat, the hold line says why" ||
    fail "41s. box-b $cn: cli=$(clis41s) launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
done
printf '{"t":1}' >"$T/home41s/.grok/auth.json"
seat_clear; fall_q "$K1" grok p41s-reviewer 31 "R7 reviewer for SPL-7935, review only"
out="$(tick41s WK41=40 LAUNCH_ID=g-605)"
grep -qx "grok auto $T $T/briefs/p41s-reviewer.md p41s-reviewer SPAWN_BOX=box-b" "$T/launch.log" &&
  pass "41s. CONTROL the same seat, box-b with room and signed in to grok: falls over and launches on box-b" ||
  fail "41s. box-b signed in: cli=$(clis41s) launch=$(cat "$T/launch.log") | $(hubrow "$K1") | $out"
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
  if [[ "$v" != claude ]]; then line_up "$id42c" bug "$v:$sl"
  else on pc do_spl_spawn_enqueue ASK_ID="$id42c" SPAWN_CLASS=bug SPAWN_PLACE="$v:$sl" >/dev/null 2>&1; fi  # its vendor may change at the enqueue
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

# 42e. SPL-8960: the placer records a claude review seat of a claude author
# that the precedence fell through to (every earlier step out), the record
# review-go reads before it holds a same-vendor pair rc 2. One row in
# <spool>/dispatch/review-fallthrough.tsv:
#   1. a code_review seat, grok and agy held -> claude: a row naming the seat,
#      the slug, the author and both outs
#   2. a secret-class (Kind: orchestration) seat, grok held -> claude: a row,
#      agy named as no step on secret-class work (the SPL-8884 case)
#   CONTROL 3: the same claude author placed as claude, every step in: it goes
#      to agy (SPL-10219; before, it launched as claude with no row) -> no row
#   CONTROL 4: an agy author, grok held -> claude: no row (no claude author)
# RED on origin/master a7aa33766e: 1 and 2 write no row (no record exists).
FT42e="$T/pc/spool/dispatch/review-fallthrough.tsv"
printf '# Lane brief: the R7 reviewer of c-881\nKind: orchestration\nAuthor: c-881@box-desk\nReview only.\n%s\n' "$ES" >"$T/briefs/pr42e-c881-reviewer.md"
rm -f "$FT42e"
p42c pr42c-c861-reviewer grok c-882 LAUNCH_HOLD_VENDORS="grok agy"
[[ "$(st42c)" == "done placed: c-882@box-desk" && "$(lv42c)" == "grok agy claude" ]] &&
  grep -qP "^[0-9T:-]+Z\tc-882@box-desk\tpr42c-c861-reviewer\tc-861\tagy out: the launcher's answer; grok out: the launcher's answer; allowed by HUM-10 e4e58645$" "$FT42e" 2>/dev/null &&
  grep -q "review seat c-882@box-desk (pr42c-c861-reviewer) launched as claude on its claude author c-861: every earlier step .*(SPL-8960)" <<<"$out" &&
  pass "42e.1 grok and agy held, claude on a claude author: the fall-through is recorded for review-go" ||
  fail "42e.1 placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null) | $out"
rm -f "$FT42e"
p42c pr42e-c881-reviewer grok c-883 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "done placed: c-883@box-desk" && "$(lv42c)" == "grok claude" ]] &&
  grep -qP "^[0-9T:-]+Z\tc-883@box-desk\tpr42e-c881-reviewer\tc-881\tagy is no step on secret-class work; grok out: the launcher's answer; allowed by HUM-10 e4e58645$" "$FT42e" 2>/dev/null &&
  pass "42e.2 a secret-class seat, grok held -> claude: recorded, agy named as no step on secret-class work" ||
  fail "42e.2 placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null) | $out"
rm -f "$FT42e"
p42c pr42c-c861-reviewer claude c-884
[[ "$(st42c)" == "done placed: c-884@box-desk" && "$(lv42c)" == "agy" && "$(jq -r .placement <<<"$(hubrow "$id42c")")" == agy:* && ! -e "$FT42e" ]] &&
  pass "42e.3 control: placed as claude with every earlier step in: queued and launched as agy, no fall-through row" ||
  fail "42e.3 control: placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null)"
p42c pr42c-a862-reviewer grok c-885 LAUNCH_HOLD_VENDORS=grok
[[ "$(st42c)" == "done placed: c-885@box-desk" && "$(lv42c)" == "grok claude" && ! -e "$FT42e" ]] &&
  pass "42e.4 control: an agy author, grok held -> claude: no row (no claude author)" ||
  fail "42e.4 control: placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null)"
jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"

# 42f. SPL-10219: a review row placed as its author's own vendor.
#   1. claude on a claude author, agy and grok held -> agy, grok, claude: a row
#   2. the same, Kind: orchestration, grok held -> grok, claude: a row
#   3. a vendor that changes after the enqueue: queued as claude (every earlier
#      step out), agy back at the placement -> agy, no row
#   4. the dispatch lease on another box: the row goes there as a note too
#   5. placed by hand (do_spl_spawn_placed): the row, with the real seat id,
#      when every box is at grok's and agy's weekly mark
#   6. an R7 seat whose brief names a head but no author: refused, one FATAL line
#   CONTROL 7: placed by hand with grok in -> no row
# RED on origin/master 7e6173a549: 1-3 launch claude at once, no row; 4 no
# note; 5 no row; 6 queued.
rm -f "$FT42e"
p42c pr42c-c861-reviewer claude c-831 LAUNCH_HOLD_VENDORS="grok agy"
[[ "$(st42c)" == "done placed: c-831@box-desk" && "$(lv42c)" == "agy grok claude" ]] && grep -qP "\tc-831@box-desk\tpr42c-c861-reviewer\tc-861\t" "$FT42e" 2>/dev/null &&
  pass "42f.1 placed as claude on a claude author, agy and grok out: claude after both, recorded" ||
  fail "42f.1 placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null) | $out"
rm -f "$FT42e"
: >"$T/send.log"
p42c pr42e-c881-reviewer claude c-832 LAUNCH_HOLD_VENDORS=grok SPAWN_SHARE_DISPATCH=c-002@box-far
[[ "$(st42c)" == "done placed: c-832@box-desk" && "$(lv42c)" == "grok claude" ]] && grep -qP "\tc-832@box-desk\tpr42e-c881-reviewer\tc-881\tagy is no step" "$FT42e" 2>/dev/null &&
  pass "42f.2 secret-class, grok out: grok, then claude, recorded" ||
  fail "42f.2 placed: $(st42c) | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null) | $out"
grep -q "c-002@box-far.*review-fallthrough: .*c-832@box-desk" <(tr '\n' ' ' <"$T/send.log") &&
  pass "42f.4 the lease on another box: its holder gets the row as a note" || fail "42f.4 sends: $(sends)"
rm -f "$FT42e"
mkdir -p "$T/pc/spool/dispatch/wd/ctx1/g-874"; echo 'HIT S2 kind=limit You hit your weekly limit' >"$T/pc/spool/dispatch/wd/ctx1/g-874/out.s2"
id42f=42f00003-0000-4000-8000-000000000003
put "$id42f" c-002@box-desk dispatch-45c362c9-q "SPAWN REQUEST q"
on pc do_spl_spawn_enqueue ASK_ID="$id42f" SPAWN_CLASS=bug SPAWN_PLACE=claude:pr42e-c881-reviewer LANE_MIX_INSTANCE=0 >/dev/null 2>&1
q42f="$(jq -r .placement <<<"$(hubrow "$id42f")")"
rm -rf "$T/pc/spool/dispatch/wd/ctx1/g-874"; rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place LAUNCH_ID=g-833 LANE_MIX_INSTANCE=0 2>&1)" || true
[[ "$q42f" == claude:* && "$(lv42c)" == grok && ! -e "$FT42e" ]] &&
  pass "42f.3 queued as claude while grok was out, grok back at the placement: launched as grok, no row" ||
  fail "42f.3 queued as $q42f | launches: $(lv42c) | tsv: $(cat "$FT42e" 2>/dev/null) | $out"
printf '#!/usr/bin/env bash\necho "BOX box-desk  load5 1.0  cpus 16  6%%  under  band 50..85 (box)  $BOX_PICK_KIND weekly ${W42F:-100}%% >= 90%%: not picked"\necho pick=hold\n' >"$T/bin/pick-42f"; chmod +x "$T/bin/pick-42f"
sed 's/  $BOX_PICK_KIND weekly.*picked"/"/' "$T/bin/pick-42f" >"$T/bin/pick-42f-in"; chmod +x "$T/bin/pick-42f-in"
for r in "834 pick-42f 1" "835 pick-42f-in 0"; do
  read -r n pk want <<<"$r"; rm -f "$FT42e"
  id42f="42f00$n-0000-4000-8000-000000000003"; put "$id42f" c-002@box-desk dispatch-45c362c9-h "SPAWN REQUEST h"
  on pc do_spl_spawn_enqueue ASK_ID="$id42f" SPAWN_CLASS=bug SPAWN_PLACE=claude:pr42e-c881-reviewer LANE_MIX_INSTANCE=0 >/dev/null 2>&1
  out="$(on pc do_spl_spawn_placed ASK_ID="$id42f" PLACED_AS="c-$n@box-desk" ASK_BY=c-001@box-desk LANE_MIX_INSTANCE=0 SPAWN_PLACE_PICK_CMD="$T/bin/$pk" 2>&1)"
  [[ "$(jq -r .reason <<<"$(hubrow "$id42f")")" == "placed: c-$n@box-desk" && "$(grep -c "c-$n@box-desk" "$FT42e" 2>/dev/null || :)" == "${want/#0/}" || ( "$want" == 0 && ! -e "$FT42e" ) ]] &&
    pass "42f.5/7 placed by hand, $pk: $want record row(s)" || fail "42f.5/7 $pk want $want: $(cat "$FT42e" 2>/dev/null) | $out"
done
printf '# Lane brief: an R7 with no author\nKind: code_review\nHead: %040d\nReview only.\n%s\n' 7 "$ES" >"$T/briefs/pr42f-reviewer.md"
id42f=42f00006-0000-4000-8000-000000000003; put "$id42f" c-002@box-desk dispatch-45c362c9-n "SPAWN REQUEST n"
out="$(on pc do_spl_spawn_enqueue ASK_ID="$id42f" SPAWN_CLASS=bug SPAWN_PLACE=agy:pr42f-reviewer 2>&1)"; rc=$?
[[ $rc == 1 && "$(jq -r .state <<<"$(hubrow "$id42f")")" == open && "$(grep -c "has no 'Author: <ID>@<box>' line" <<<"$out")" == 1 ]] &&
  pass "42f.6 an R7 seat whose brief names no author: refused, one line" || fail "42f.6 rc=$rc $out"
clr42f() { jq '(.[] | select(.state == "queued")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"; }; clr42f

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
  line_up "$1" bug "claude:hand-sat-$2"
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
  line_up "$1" bug "$2:hand-sat-$3"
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
  line_up "$1" bug "$2"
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
  grep -q "INFO ask ${K1:0:8}: the hub takes no reviewer 'r45-fix-r7' for SPL-77 (a member or an agent id only): left as it is" <<<"$out" &&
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
# 45i. SPL-9229 (owner msg 25d38f55): an R7 seat's write keeps a member
# reviewer, on the hub leg the seam above stands in for: an agent or none is
# replaced, an unreadable issue is not written, a set by hand (no KEEP)
# replaces a member. CUR45: the issue's reviewer; "-" = the read fails
kp45() {  # CUR CALL...
  : >"$T/kp45.log"
  on pc 'spl_spawn_reviewer_moved() { return 1; }; spl_lane_issue_desk() { :; }
    spl_desk_issue_run() { echo "$*" >>"$T45"; [[ "$1" != get || "$CUR45" != - ]] || return 1
      [[ "$1" != get ]] || jq -nc --arg r "$CUR45" "{result: {issue: {key: \"SPL-90\", reviewer: \$r}}}"; }
    '"${*:2}"'; echo "rc=$?"' CUR45="$1" T45="$T/kp45.log" 2>&1
}
W45='update --ref SPL-90 --reviewer a-350@sat'
out="$(kp45 HUM-10 spl_spawn_reviewer_hub SPL-90 a-350@sat 1)"
[[ "$out" == $'kept the member reviewer HUM-10 of SPL-90\nrc=0' ]] && ! grep -q '^update' "$T/kp45.log" &&
  pass "45i. an R7 seat's write keeps the member reviewer HUM-10: read, no update, rc 0" ||
  fail "45i. member kept: [$out] $(cat "$T/kp45.log")"
r45=""
for c in "" a-336@box-z; do out="$(kp45 "$c" spl_spawn_reviewer_hub SPL-90 a-350@sat 1)"; r45+="$(grep -cx -- "$W45" "$T/kp45.log")$(tail -1 <<<"$out");"; done
out="$(kp45 HUM-10 spl_spawn_reviewer_hub SPL-90 a-350@sat)"; r45+="$(grep -cx -- "$W45" "$T/kp45.log")$(tail -1 <<<"$out")"
[[ "$r45" == "1rc=0;1rc=0;1rc=0" ]] &&
  pass "45i. CONTROL: none and an agent are replaced, and a set by hand replaces a member" ||
  fail "45i. control: [$r45] $out"
out="$(kp45 - spl_spawn_reviewer_hub SPL-90 a-350@sat 1)"
[[ "$(tail -1 <<<"$out")" == "rc=1" ]] && ! grep -q '^update' "$T/kp45.log" && grep -q "the current reviewer of SPL-90 is unreadable: not written" <<<"$out" &&
  pass "45i. an issue that cannot be read is not written, rc 1" || fail "45i. unreadable: [$out] $(cat "$T/kp45.log")"
printf '#!/usr/bin/env bash\necho "kept the member reviewer HUM-10 of $1"\n' >"$T/bin/reviewer-kept"; chmod +x "$T/bin/reviewer-kept"
seat_clear
rv45_q "$K1" r45-kept-r7 'Issue: SPL-90' >/dev/null
out="$(on pc do_spl_spawn_placed ASK_ID="$K1" PLACED_AS=a-350@sat LI_HUB_REVIEWER_CMD="$T/bin/reviewer-kept" 2>&1)"
[[ "$(jq -r .reason <<<"$(hubrow "$K1")")" == "placed: a-350@sat" ]] && ! grep -q 'reviewer set to' <<<"$out" &&
  grep -q "INFO ask ${K1:0:8}: SPL-90 keeps its member reviewer, not set to a-350@sat (R7 seat agy:r45-kept-r7, SPL-9229)" <<<"$out" &&
  pass "45i. the placement goes on and says the member reviewer is kept" || fail "45i. placed: $out"
seat_clear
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
#!/usr/bin/env -S python3 -I -S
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
# priority 5 row was launched past it). A ci row is taken before a priority 1
# row (SPL-9532). CONTROL: with no priority 1 row the priority 5 row is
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
# 47b. both here, the priority 5 row is ci: it is taken first, the priority 1 row next
mv "$T/p1g-one.md" "$T/briefs/p1g-one.md"; hubset "$G1" '.writer_box = "box-desk"'; hubset "$G5" '.class = "ci" | .state = "queued" | .reason = "" | .acked_by = ""'  # queued again, so 47b is its own RED on code that placed it in 47a
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place HUB_PRIOS="$GP" 2>&1)"
grep -q " p1g-five" "$T/launch.log" && ! grep -q "p1g-one" "$T/launch.log" && [[ "$(jq -r .state <<<"$(hubrow "$G1")")" == queued ]] &&
  pass "47b. SPL-9532: a ci row at priority 5 is placed before a priority 1 row" ||
  fail "47b. ci before p1: $(cat "$T/launch.log") | $out"
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
out="$(on pc do_spl_spawn_place HUB_PRIOS="$GP" 2>&1)"
grep -q " p1g-one" "$T/launch.log" && pass "47b. then the priority 1 row" || fail "47b. p1 after ci: $(cat "$T/launch.log") | $out"
hubset "$G5" '.class = "bug" | .state = "queued" | .reason = "" | .acked_by = ""'  # back in line, an ordinary row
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
  pass "49a. gap 1: a priority 1 row does not hold a ci row (both priority 1; the band takes the ci row first, 47b)" || fail "49a. ci not held: got '$got'"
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

# 49i. SPL-9887: a cordon hold another box sent the hub counts on that box and for a row pinned
# to it. On sat, which may start the priority 1 row (its brief is here), the priority 2 row waits.
# RED on 497ac11d0d: a, a-home and the old text let it start; the map case froze a home placer.
printf '%s\n' "$ES" >"$T/briefs/g4-p1.md"
CORD9887="box-b is CORDONED (do_spl_box_cordon) and there is no lane map load to place elsewhere"
MAP9887="box-b could not read the lane map, so it picked no other box, and it starts nothing new itself (a cordon): tried again next tick"
g4() {  # HOLD_REASON [PLACEMENT] [WRITER_BOX] [env...] -> the ids sat leaves in line
  local r; r="$(jq -n -c --arg h "$1" --arg p "${2:-claude:g4-p1}" --arg w "${3:-box-b}" '[{ask_id: "9887d001", state: "queued", priority: 1, placement: $p, writer_box: $w, enqueued_at: "2026-12-28T12:57:00Z", hold_reason: $h},
    {ask_id: "9887d002", state: "queued", priority: 2, placement: "claude:g4-two", writer_box: "sat"}]')"
  on sat 'spl_asks_init; SPAWN_PLACE_ONLY_BOX="${G4_HOME:-}"; spl_spawn_place_p1_hold "$G4" "$G4" | jq -r "[.[].ask_id] | join(\" \")"' G4="$r" SPAWN_PLACE_BOXES=sat,box-b "${@:4}" 2>/dev/null
}
g4_is() {  # WANT(hold|free) WHAT GOT
  local w=9887d001; [[ "$1" == hold ]] || w="9887d001 9887d002"
  [[ "$3" == "$w" ]] && pass "49i. $2" || fail "49i. $2: got '$3'"
}
g4_is hold "a priority 1 row held by box-b's cordon, asked on sat, which has its brief: the priority 2 row is not started" "$(g4 "$CORD9887")"
g4_is hold "the same on sat's home placer, the row queued from sat" "$(g4 "$CORD9887" "" sat G4_HOME=sat)"
got="$(on sat 'spl_asks_init; spl_spawn_q_p1_r "$G4"; spl_spawn_place_pin_mark "$G4" | jq -c "map(._pb)"' G4="$(jq -n -c --arg h "$CORD9887" '[{ask_id: "9887d001", state: "queued", priority: 1, placement: "claude:hand-sat-g4-p1", hold_reason: $h}, {ask_id: "9887d002", state: "queued", priority: 2, placement: "claude:g4-two"}]')" SPAWN_PLACE_BOXES=sat,box-b 2>/dev/null)"
[[ "$got" == '[null,["sat"]]' ]] && pass "49i. pinned to sat, the hold names box-b: it holds, on sat only (SPL-9956)" || fail "49i. pinned to sat: got '$got'"
g4_is free "sat's home placer, the row queued from box-b: only the orch holder starts it, it holds nothing there" "$(g4 "$CORD9887" "" box-b G4_HOME=sat)"
g4_is free "CONTROL pinned to the cordoned box-b: holds no row" "$(g4 "pinned to box-b: box box-b is CORDONED (do_spl_box_cordon)" claude:hand-box-b-g4-p1)"
g4_is free "CONTROL no brief of it on sat: holds no row" "$(g4 "$CORD9887" claude:g4-elsewhere)"
g4_is free "CONTROL the cordon is sat's own: holds no row" "$(g4 "${CORD9887/box-b/sat}")"
g4_is free "CONTROL every box cordoned: holds no row, as before" "$(g4 "every box with a sample is CORDONED (sat box-b)")"
for h in "no reply from box-b since 2026-12-28T09:00Z" "agy on box-b is at its quota limit until 2026-12-29T00:00Z" "pinned to box-b: box box-b claude weekly 97% >= 95%: not picked"; do
  g4_is free "CONTROL held on \"${h:0:34}...\": holds no row, as before" "$(g4 "$h")"
done
g4_is hold "the lane map box-b could not read is a retry: the row can start, it holds" "$(g4 "$MAP9887")"
g4_is free "the same on sat's home placer, the row queued from box-b: holds nothing there" "$(g4 "$MAP9887" "" box-b G4_HOME=sat)"
rm -f "$T/briefs/g4-p1.md"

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

# 51. SPL-9262: the enqueue calls the author-summary check -------------------------
# (its own cases: spl-author-summary-check.tst.sh, which calls the check directly)
mkdir -p "$T/sumrepo/csi-spl-orc/src/bash/run"; git init -q -b master "$T/sumrepo"
echo x >"$T/sumrepo/csi-spl-orc/src/bash/run/spl-author-summary-check.func.sh"
git -C "$T/sumrepo" add -A && git -C "$T/sumrepo" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m part9
SH="$(git -C "$T/sumrepo" rev-parse HEAD)"
SB=$'Author-Summary:\n1. What changed: a.sh\n2. Why: SPL-1 goal\n3. Blast radius: orc only\n4. Proof: a.tst.sh rc 0\n5. Risk tier: medium'
SA='Author: c-845@box-desk (claude), READY msg 207158bc-0000-4000-8000-000000000001'
sumq() {  # ID SLUG AUTHOR-LINE BLOCK: out, rc, row state in $st
  printf '# R7 review\n%s\nHead: %s\n%s\n%s\n' "$3" "$SH" "$ES" "$4" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk dispatch-7c0de153 "SPAWN REQUEST $2"
  out="$(on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" SPAWN_SUMMARY_REPO="$T/sumrepo" AUTHOR_SUMMARY_CLASSIFIER="$T/no-classifier" 2>&1)"; rc=$?
  st="$(jq -r .state <<<"$(hubrow "$1")")"; rm -f "$T/briefs/$2.md"
}
n=0
for b in sum-none-reviewer sum-none-tests-r7; do
  n=$((n + 1)); sumq "51515151-0000-4000-8000-00000000000$n" "$b" "$SA" ""
  (( rc != 0 )) && [[ "$st" == open && "$(grep -c FATAL <<<"$out")" == 1 ]] &&
    grep -q "FATAL ask not queued: R7 seat claude:$b: .*missing 5-line author summary" <<<"$out" &&
    pass "51a. $b: a READY named, no Author-Summary: block: refused by the enqueue, nothing queued" || fail "51a. $b: rc=$rc st=$st $out"
done
sumq 51515151-0000-4000-8000-000000000003 sum-good-reviewer "$SA" "$SB"
(( rc == 0 )) && [[ "$st" == queued ]] && ! grep -q FATAL <<<"$out" &&
  pass "51b. control: the same brief with a valid block is queued" || fail "51b. rc=$rc st=$st $out"
sumq 51515151-0000-4000-8000-000000000004 sum-postland-reviewer $'Author: c-845@box-desk (claude)\ndocs-only: post-land review' ""
(( rc == 0 )) && [[ "$st" == queued ]] && grep -q "INFO R7 seat claude:sum-postland-reviewer: .*names no READY msg <id>" <<<"$out" &&
  pass "51c. control: a seat with no author READY and no block is queued, INFO line" || fail "51c. rc=$rc st=$st $out"
jq '(.[] | select(.state == "queued" or .state == "acked")) |= (.state = "dead")' "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
# 0. the cost of a tick that launches, as the cases above ran it
printf '%s\n' "$ES" >"$T/briefs/c0-tick.md"; put "$Z1" c-002@box-desk dispatch-c0 "SPAWN REQUEST c0-tick"; line_up "$Z1" bug claude:c0-tick
rm -f "$T/pc/spool/asks/.place.last"; : >"$T/launch.log"
# shellcheck disable=SC2016 # expanded in the child shell
counted tick on pc 'eval "share_0() $(declare -f spl_spawn_share | tail -n +2)"; spl_spawn_share() { echo "share ${FUNCNAME[1]}" >>"$SHIM_LOG"; share_0; }; do_spl_spawn_place' >/dev/null 2>&1
if [[ "$(grep -c c0-tick "$T/launch.log")" == 1 ]] && ! grep -qE 'spool|tmux|share spl_spawn_place_supply' "$T/tick.n"; then
  pass "0. a tick that launches does no hourly supply check and takes no sample of the real box (spool, tmux)"
else fail "0. tick: $(sort "$T/tick.n" | uniq -c | paste -sd' ') | $(cat "$T/launch.log")"; fi

# 52. SPL-9351: the hub parks a row whose discussion is archived ----------------------
D52=7c0de153-0000-4000-8000-000000003170; W52="its discussion $D52 is archived: parked until it is unarchived"
K1=52525252-0000-4000-8000-000000000001; K2=53535353-0000-4000-8000-000000000002; K3=54545454-0000-4000-8000-000000000003
# q52 ID [env...]: one enqueue, its rc, and what it left in the two variables its callers read
q52() {
  local id="$1"; shift; : >"$T/send.log"
  out="$(on pc 'do_spl_spawn_enqueue; rc=$?; echo "TOLD=[${SPAWN_ENQUEUE_TOLD-}] PARKED=[${SPAWN_ENQUEUE_PARKED-}]"; exit $rc' \
    ASK_ID="$id" SPAWN_CLASS=bug ASK_DISCUSSION="$D52" "$@" 2>&1)"; rc=$?
}
parked52() {  # LABEL: the answer of a parked row, as its sender and a dispatcher read it
  if (( rc == 0 )) && [[ "$(jq -r .state <<<"$(hubrow "$K1")")" == paused && "$(grep -c . "$T/send.log")" == 1 ]] &&
    grep -qF "c-001 c-002 note dispatch-k52 PARKED, not in the queue: $W52 (ask ${K1:0:8}). It starts only after that discussion is unarchived" "$T/send.log" &&
    grep -q "^PARKED ask ${K1:0:8} (bug), not in the queue: $W52" <<<"$out" && ! grep -qE 'OK ask|queued, position' <<<"$out$(sends)" &&
    grep -qF "TOLD=[1] PARKED=[$W52]" <<<"$out"; then pass "52. $1: PARKED with the hub's reason and the ask id, rc 0, no OK ... queued line"
  else fail "52. $1: rc=$rc $out | $(hubrow "$K1") | $(sends)"; fi
}
put "$K1" c-002@box-desk dispatch-k52 "SPAWN REQUEST parked"
q52 "$K1" HUB_ARCHIVED="$D52"; parked52 "a row of an archived discussion"
q52 "$K1" HUB_ARCHIVED="$D52"; parked52 "the same ask enqueued again"
q52 "$K1" HUB_ARCHIVED="$D52" SPAWN_QUEUE_SEND="$T/bin/no-such-send"
(( rc == 0 )) && grep -q "WARN ask ${K1:0:8} is parked but its sender was not told" <<<"$out" && grep -qF "TOLD=[0] PARKED=[$W52]" <<<"$out" &&
  pass "52. a parked row whose note was not sent: one WARN, SPAWN_ENQUEUE_TOLD=0" || fail "52. not told: rc=$rc $out"
q52 "$K1" SPAWN_ENQUEUE_PARKED=stale
(( rc == 0 )) && grep -q "^OK ask ${K1:0:8} queued (bug): position 1 of 1" <<<"$out" && grep -qF "TOLD=[1] PARKED=[]" <<<"$out" &&
  grep -q "^c-001 c-002 note dispatch-k52 queued, position 1 of 1, placed when the box has room (ask ${K1:0:8}; the queue: " "$T/send.log" &&
  pass "52. control: the unarchived row is told as queued, as before" || fail "52. control: rc=$rc $out | $(sends)"
put "$K2" HUM-10@sat "$OWNER_TOPIC" "SPAWN REQUEST parked, from the owner"
q52 "$K2" HUB_ARCHIVED="$D52"
(( rc == 0 )) && grep -q "^c-001 c-002 note .* is PARKED, not in the queue: .*post it as on hold, not as In progress in that topic" "$T/send.log" &&
  pass "52. a human sender's parked row: the holder is told to post on hold, not In progress" || fail "52. human: rc=$rc $out | $(sends)"
put "$K3" c-002@box-desk dispatch-k52 "SPAWN REQUEST refused"
q52 "$K3" HUB_UNLINKED=1
(( rc != 0 )) && [[ ! -s "$T/send.log" ]] && ! grep -qE 'OK ask|PARKED ask' <<<"$out" && grep -q "ask_unlinked" <<<"$out" &&
  pass "52. control: a 409 ask_unlinked is still a failure, nobody told" || fail "52. unlinked: rc=$rc $out | $(sends)"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
