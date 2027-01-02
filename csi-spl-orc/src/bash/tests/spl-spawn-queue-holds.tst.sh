#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the second half of spl-spawn-queue.tst.sh (SPL-10288): which box and
#          vendor a held or pinned row goes to, the holds sent to the hub, PRIO-01
#          first, and what the enqueue refuses, parks or only prints. The cases are
#          the old ones, unchanged, under their old numbers; the stubs and helpers of
#          both halves are in spl-spawn-queue-fixture.inc.sh.
#  Run through the fixture, named here for changed-tests.sh, which picks a test by
#  the files it names: spl-lane-map, spl-ask-ack, spl-asks-tick, spl-work-windows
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
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/spl-spawn-queue-fixture.inc.sh"
classed_lanes; supply_done  # as the first half leaves them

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
for _ in {1..5}; do pgrep -u "$(id -u)" -fx "sleep $m45" >/dev/null || break; sleep 0.1; done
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
# shellcheck disable=SC2154  # the fixture sets it
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
