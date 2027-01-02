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
#   9. do_spl_spawn_place_install_cron writes ONE line whose PATH has
#      /usr/local/bin (yq lives there; cron's own PATH is /usr/bin:/bin) and
#      runs under flock -n; idempotent; remove takes only its line
#  0. SPL-10288: a case that is about the placer puts its row in line with one
#      process (line_up), not the real enqueue: every file the two leave (hub
#      row, journal file, bypass log, note, brief) is compared, a plain row, a
#      pinned one and a review seat; the processes are counted (RED: the real
#      enqueue in line_up; a field more in the real row)
#  Cases 41s, 42 to 49, 23, 24, p24-02, 51 and 52: spl-spawn-queue-holds.tst.sh
#  Run through the fixture, named here for changed-tests.sh, which picks a test by
#  the files it names: spl-lane-map, spl-ask-ack, spl-asks-tick, spl-work-windows
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/spl-spawn-queue-fixture.inc.sh"

# 0. SPL-10288: line_up leaves what the real enqueue leaves, and what it costs -----
real_up() { on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS="$2" SPAWN_PLACE="$3" >/dev/null 2>&1; }
left0() {  # every file under the hub, the spool root and the briefs, and the notes; the times as T, no journal.log and no empty .issue.lock
  (cd "$T" && find hub pc briefs send.log -type f ! -name journal.log ! -name .issue.lock | sort | while read -r f; do
    echo "== $f"; if [[ "$f" == *.json ]]; then jq -S . "$f"; else cat "$f"; fi; done) |
    sed -E 's/[0-9]{10}(\.[0-9]+)?/T/g; s/20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z/T/g'
}
cp -a "$T/pc" "$T/pc.0"; cp -a "$T/briefs" "$T/briefs.0"
clean0() { rm -rf "$T/hub" "$T/pc" "$T/briefs"; mkdir "$T/hub"; cp -a "$T/pc.0" "$T/pc"; cp -a "$T/briefs.0" "$T/briefs"; : >"$T/send.log"; }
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
classed_lanes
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
supply_done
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
seat_q() {  # ASK SLUG MIN_IN_LINE [HEADING]: queue SLUG as enqueue does, MIN minutes ago
  printf '# Lane brief: %s\nClass: bug\n%s\n' "${4:-R7 reviewer, review only}" "$ES" >"$T/briefs/$2.md"
  put "$1" c-002@box-desk "dispatch-$2" "SPAWN REQUEST $2"
  on pc do_spl_spawn_enqueue ASK_ID="$1" SPAWN_CLASS=bug SPAWN_PLACE="claude:$2" >/dev/null 2>&1
  jq --arg i "$1" --argjson t "$(( $(date +%s) - $3 * 60 ))" 'map(if .ask_id == $i then .q = $t else . end)' "$T/hub/main.json" >"$T/h.$$" && mv "$T/h.$$" "$T/hub/main.json"
}
alarms() { grep -c 'review seat(s) held' "$T/send.log" 2>/dev/null; }
posts() { cat "$AS" 2>/dev/null | grep -c 'review seat(s) held'; }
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

echo
# shellcheck disable=SC2154  # the fixture sets it
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
