#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an approved change is never forgotten (SPL-9514, spec 206 section
#          2.18): do_spl_review_go's lost GO check, the GO by hand and the GO
#          to an author who is not live. A sandbox: its own SPOOL_ROOT, a bare
#          origin, the hub (lane map), the queues, the ask, the enqueue and the
#          sender stubbed. No network, no hub, no live spool.
#     1. SPL-8528's state of 2026-12-23: a same-vendor PASS refused (rc 2), a
#        GO by hand in the holder's outbox 4 days old, the author gone, its
#        second-review ask parked outside the queue -> one lander, one LOST
#        row, the holder told; the next check queues nothing more
#     2. a PASS row + a LANDER row and brief whose lander is gone -> a second
#        lander, slug -again, another ask id; the check 25 h later only tells
#     3. controls, 0 landers: younger than 2 h; a live lane of the issue; a
#        waiting queue row; a land queue entry; landed by ancestor, by
#        patch-id, by subject and files; a later FAIL; a newer GO with the
#        same commits
#     4. told, not queued: the subject on master with other files; later
#        commits of the issue on master; no branch; commits git no longer has
#        (one note for all, once). Three changes a check at most
#     5. the lane map, spawn queue or land queue unread -> nothing queued, no
#        LOST row, one WARN; a dry run and REVIEW_GO_REPORT=lost write nothing;
#        the check runs once in REVIEW_GO_LOST_EVERY minutes
#     6. the GO by hand: same vendor needs the owner's message; with it a PASS
#        row, a hand row, one lander; a FAIL line is never waived
#     7. an author with no live lane: no GO is sent, the PASS row and the
#        lander are; control: a live author gets the GO; the map unread too
#     8. never queued (round 1, W2): the issue done, diss or onhold, its
#        status unread; the lander's ask declined, or its ask or topic
#        paused; a newer sha of the issue FAILed; origin unread (N2)
#     9. the GO by hand on a two-seat review (W1): the other half missing,
#        its FAIL unread; both PASS; the reviewed branch moved on (N3)
#   LOST_FUNC / LANDER_FUNC / GO_FUNC point it at a mutant (red controls).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
R="$T/repo" S="$T/s/spool"; LOG="$S/dispatch/automation.log"
OWNER=a2851dc3-0000-4000-8000-000000000001 TASK=0e942bd4-2ec8-5793-b291-66ab151ae70c
ago() { date -u -d "-$1" "+${2:-%Y-%m-%dT%H:%M:%SZ}"; }
"${G[@]}" init -q --bare "$T/origin.git"
"${G[@]}" clone -q "$T/origin.git" "$R" 2>/dev/null
seq 1 20 >"$R/a.txt" && "${G[@]}" -C "$R" add a.txt && "${G[@]}" -C "$R" commit -qm base && "${G[@]}" -C "$R" push -q origin HEAD:master
# branch_of <name> <file> <subject> [content]: one commit off origin/master, pushed as review/<name>; prints its sha
branch_of() {
  "${G[@]}" -C "$R" checkout -q -B "$1" origin/master
  echo "${4:-$1}" >"$R/$2" && "${G[@]}" -C "$R" add "$2" && "${G[@]}" -C "$R" commit -qm "$3"
  "${G[@]}" -C "$R" push -q origin "HEAD:refs/heads/review/$1"; "${G[@]}" -C "$R" rev-parse HEAD
}
# land: HEAD of the clone goes to origin master
land() { "${G[@]}" -C "$R" push -q origin HEAD:refs/heads/master && "${G[@]}" -C "$R" fetch -q origin; }
SUBJ="fix(orc, SPL-8528): account moves keep their lock"
S1=$(branch_of c-494-c003-spl8528-moves b.txt "$SUBJ")
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"

# issues [<key> <status>]: every test issue is wip on the hub, but the named one
issues() {
  { seq 1 99; echo 8528; } | jq -sc --arg k "${1:-}" --arg s "${2:-}" '{result: {issues: map("SPL-\(.)" | {key: ., status: (if . == $k then $s else "wip" end)})
    | map(select(.status | IN("done", "diss") | not))}}' >"$T/s/issues.json"
}
reset() {
  rm -rf "$T/s" && mkdir -p "$S/dispatch/briefs" "$S"/c-003/{inbox,archive,outbox}
  printf 'c-003@boxa %s\n' "$(date +%s)" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  : >"$LOG"; : >"$T/s/sent.log"; : >"$T/s/calls"
  echo '{"lanes":[]}' >"$T/s/lanes.json"; echo '{"queue":[]}' >"$T/s/queue.json"; echo 'land queue: empty' >"$T/s/landq"
  : >"$T/s/paused"; issues
  printf '# Lane brief: account moves\n\nIssue: SPL-8528\nEpic: SPL-2398\nSpec: csi-spl-doc/specs/206-delivery-throughput\nClass: bug\nDiscussion: %s\n\nDo: a small orc fix.\n' "$TASK" >"$S/dispatch/briefs/c003-spl8528-moves.md"
}
# run [VAR=value]...: the action in a fresh bash, live unless DRY_RUN says; output in $T/out
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$T/s/state" REVIEW_GO_REPO="$R" REVIEW_GO_SEND="$T/send.sh" \
    SEND_LOG="$T/s/sent.log" X="$T/s" DRY_RUN=0 REVIEW_GO_REMOTE_VERIFY=0 REVIEW_LINE_BOX=boxa "$@" bash -c '
    set -uo pipefail
    do_log() { read -r type_of_msg action rest_of_msg <<<"$*"; msg=" [$type_of_msg] $*"; echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-{review-*,dispatch-lease*,lane-map,lane-phase*,asks-open}.func.sh; do source "$f"; done
    for f in "${GO_FUNC:-}" "${LOST_FUNC:-}" "${LANDER_FUNC:-}"; do [[ -z "$f" ]] || source "$f"; done
    do_spl_ask_put() { echo "put $ASK_ID disc=$ASK_DISCUSSION" >>"$X/calls"; }
    do_spl_spawn_enqueue() { echo "enqueue $ASK_ID $SPAWN_PLACE $SPAWN_CLASS" >>"$X/calls"; }
    _spl_review_go_lanes() { [[ -s "$X/lanes.json" ]] && cat "$X/lanes.json"; }
    spl_spawn_q_init() { LANE_FLEET=f; }
    spl_asks_hub_list() { jq -c .queue "$X/queue.json"; }
    spl_lane_issue_desk() { return 0; }
    spl_issue_list_fetch() { cat "$X/issues.json"; }
    spl_lane_hub() { jq -nc --arg i "${@: -1}" --arg p "$(cat "$X/paused")" "{topics: (\$i | split(\",\") | map({topic: ., topic_paused_at: (if . == \$p then \"2026-12-20T00:00:00Z\" else \"\" end)}))}"; }
    do_spl_land_queue() { cat "$X/landq"; }
    do_spl_review_go' >"$T/out" 2>&1
}
count() { local n; n=$(grep -c -- "${2:-.}" "$1" 2>/dev/null); echo "${n:-0}"; }
enq() { count "$T/s/calls" '^enqueue '; }
lost() { count "$LOG" "^LOST .* $1\$"; }
gos() { count "$T/s/sent.log" ' --kind task '; }
told() { count "$T/s/sent.log" "--to c-003 --kind note --task review-go --body $1"; }
state() { echo "enq=$(enq) lost=$(count "$LOG" '^LOST ') log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; }
passrow() { printf 'PASS %s 09000000-0000-4000-8000-%012d %s %s a-111 %s\n' "$(ago "$1")" "$RANDOM" "$TASK" "${3:-c-494}" "$2" >>"$LOG"; }
again() { rm -f "$S/dispatch/review-go-lost.stamp"; }
# hand_go <age> <sha>: the holder's GO by hand of before SPL-9514, in its outbox
hand_go() {
  jq -nc --arg b "GO $2" --arg t "$(ago "$1")" --arg k "$TASK" '{body: $b, files: [], from: "c-003", kind: "task", msg_id: "cfb5cfaf-0000-4000-8000-000000000001", task_id: $k, to: "c-494@boxb", ts: $t, v: 1}' \
    >"$S/c-003/outbox/$(ago "$1" %Y%m%dT%H%M%SZ)--c-003--go-${2:0:29}-cfb5cfaf.json"
}

# --- 1. SPL-8528's state of 2026-12-23 ----------------------------------------------
reset; hand_go '4 days' "$S1"
echo "$(ago '4 days') review-go 08000000-0000-4000-8000-000000000001 action=refused rc=2 task=$TASK holder=c-003 note_rc=0 why=reviewer c-111 (claude) shares the vendor of author c-494" >>"$LOG"
printf '# Lane brief: R7 of SPL-8528, second review %s\n\nIssue: SPL-8528\n' "$S1" >"$S/dispatch/briefs/c003-spl8528-land-second-reviewer.md"
run; rc=$?
BF="$S/dispatch/briefs/c003-spl8528-land-${S1:0:8}.md"
if (( rc == 0 )) && [[ $(enq) == 1 && $(lost queued) == 1 && $(told 'LANDER queued for SPL-8528') == 1 && $(gos) == 0 ]] &&
  grep -q "^enqueue .* claude:c003-spl8528-land-${S1:0:8} bug$" "$T/s/calls" && grep -q "THIS brief carries \`GO $S1\` (SPL-9514)" "$BF" && grep -q 'review/c-494-c003-spl8528-moves' "$BF"; then
  pass "1. RED CONTROL: SPL-8528 of 2026-12-23 (a hand GO to an author who left, its ask parked) -> one lander, the holder told"
else fail "1. rc=$rc $(state)"; fi
again; run; run
[[ $(enq) == 1 && $(count "$LOG" '^LOST ') == 1 ]] && pass "1. the next checks queue nothing more" || fail "1. rerun $(state)"

# --- 2. the lander itself is gone -----------------------------------------------------
reset; passrow '3 days' "$S1"
printf 'LANDER %s 09000000-0000-4000-8000-000000000009 t c-494 %s SPL-8528 abc c003-spl8528-land-%s x\n' "$(ago '3 days')" "$S1" "${S1:0:8}" >>"$LOG"
printf '# Lane brief: LAND SPL-8528\n\nhead %s\n' "$S1" >"$BF"
run
[[ $(enq) == 1 && $(lost queued) == 1 ]] && grep -q "claude:c003-spl8528-land-${S1:0:8}-again bug$" "$T/s/calls" &&
  pass "2. a LANDER row whose lander is gone -> a second lander, slug -again" || fail "2. $(state)"
sed -i -E "s/^LOST [^ ]+/LOST $(ago '25 hours')/" "$LOG"; again; run
[[ $(enq) == 1 && $(lost told) == 1 && $(told 'LOST GO') == 1 ]] && pass "2. still lost 25 h later -> told, not queued again" || fail "2. later $(state)"

# --- 3. controls: nothing is lost -----------------------------------------------------
# none <case>: a run that queues, tells and records nothing
none() { again; run; [[ $(enq) == 0 && $(count "$LOG" '^LOST ') == 0 && ! -s "$T/s/sent.log" ]] && ! grep -q '^WARN' "$T/out" && pass "3. control: $1 -> nothing" || fail "3. $1: $(state)"; }
reset; passrow '1 hour' "$S1"; none "a GO younger than 2 h"
reset; passrow '1 day' "$S1"; echo '{"lanes":[{"agent_id":"c-500","agent_box":"boxb","state":"live","issue_key":"SPL-8528","branch":"c-500-x"}]}' >"$T/s/lanes.json"; none "a live lane of the issue"
echo '{"lanes":[{"agent_id":"c-500","agent_box":"boxb","state":"done","issue_key":"SPL-8528","branch":"c-500-x"},{"agent_id":"c-501","agent_box":"boxb","state":"live","issue_key":"SPL-85281","branch":"c-501-spl85281-x"}]}' >"$T/s/lanes.json"
again; run; [[ $(enq) == 1 ]] && pass "3. a done lane, and a live lane of SPL-85281, cover nothing" || fail "3. done lane $(state)"
reset; passrow '1 day' "$S1"; echo '{"queue":[{"state":"queued","placement":"claude:c003-spl8528-land-x"}]}' >"$T/s/queue.json"; none "a waiting spawn queue row"
reset; passrow '1 day' "$S1"; echo "land queue 000004 waiting c-9@box-1 ${S1:0:12} go 12345678 at x" >"$T/s/landq"; none "a land queue entry of the sha"
reset; passrow '1 day' "$S1"; echo "$(ago '2 hours') review-go 08000000-0000-4000-8000-000000000002 action=refused rc=1 task=t holder=c-003 note_rc=0 why=REVIEW FAIL from a-9@boxa for ${S1:0:12}" >>"$LOG"; none "a FAIL after the GO"
S2=$(branch_of c-495-c003-spl8528-moves-r1 b2.txt "$SUBJ")
reset; passrow '2 days' "$S1"; passrow '1 hour' "$S2" c-495; none "a newer GO that carries the same commits"
P=$(branch_of c-496-p p.txt "fix(orc, SPL-81): p"); Q=$(branch_of c-496-q q.txt "fix(orc, SPL-82): q")
A=$(branch_of c-496-a ancestor.txt "fix(orc, SPL-83): ancestor"); land
"${G[@]}" -C "$R" checkout -q -B l origin/master; "${G[@]}" -C "$R" cherry-pick "$P" >/dev/null; "${G[@]}" -C "$R" commit -q --amend -m "fix(orc, SPL-81): reworded"
echo other >"$R/q.txt"; "${G[@]}" -C "$R" add q.txt; "${G[@]}" -C "$R" commit -qm "fix(orc, SPL-82): q"; land
reset; for x in "$A" "$P" "$Q"; do passrow '1 day' "$x" c-496; done; none "landed: an ancestor, the same patch-id, the same subject and files"

# --- 4. told, not queued ----------------------------------------------------------------
W=$(branch_of c-497-w w.txt "fix(orc, SPL-84): w")
"${G[@]}" -C "$R" checkout -q -B l origin/master; echo v >"$R/v.txt"; "${G[@]}" -C "$R" add v.txt; "${G[@]}" -C "$R" commit -qm "fix(orc, SPL-84): w"; land
reset; passrow '1 day' "$W" c-497; run
[[ $(enq) == 0 && $(lost told) == 1 && $(told 'LOST GO.*other files') == 1 ]] && pass "4. the subject on master with other files -> told, not queued" || fail "4. subject $(state)"
N=$(branch_of c-498-n n.txt "fix(orc, SPL-85): n"); "${G[@]}" -C "$R" push -q origin :refs/heads/review/c-498-n
reset; passrow '1 day' "$N" c-498; run
[[ $(enq) == 0 && $(lost told) == 1 && $(told 'LOST GO.*No origin branch') == 1 ]] && pass "4. no origin branch ends at the sha -> told, not queued" || fail "4. branch $(state)"
I=$(branch_of c-499-i i.txt "fix(orc, SPL-86): i")
"${G[@]}" -C "$R" checkout -q -B l origin/master; echo j >"$R/j.txt"; "${G[@]}" -C "$R" add j.txt; "${G[@]}" -C "$R" commit -qm "fix(orc, SPL-86): i, reworked"; land
reset; passrow '1 day' "$I" c-499; run
[[ $(enq) == 0 && $(lost told) == 1 && $(told 'LOST GO.*later commits of SPL-86') == 1 ]] && pass "4. later commits of the issue on master -> told, not queued" || fail "4. issue $(state)"
X1=1111111111111111111111111111111111111111 X2=2222222222222222222222222222222222222222
reset; passrow '2 days' $X1; passrow '1 day' $X2; run; again; run
[[ $(enq) == 0 && $(lost told) == 2 && $(told 'LOST GO') == 1 ]] && grep -q "2 approved commit(s).*${X1:0:12}.*${X2:0:12}" "$T/s/sent.log" && pass "4. two GOs whose commit git no longer has -> one note, once" || fail "4. gone $(state)"
reset; for k in 1 2 3 4; do passrow "$((9 - k)) days" "$(branch_of "c-60$k-m" "m$k.txt" "fix(orc, SPL-9$k): m")" "c-60$k"; done; run; n=$(enq); again; run
[[ "$n" == 3 && $(enq) == 4 ]] && pass "4. four lost changes -> three landers in one check, the fourth in the next" || fail "4. cap first=$n $(state)"
K=$(branch_of c-610-k k.txt "fix(orc, SPL-10): the parent's commit"); echo k2 >"$R/k2.txt"; "${G[@]}" -C "$R" checkout -q -B k2 "$K"; "${G[@]}" -C "$R" add k2.txt; "${G[@]}" -C "$R" commit -qm "fix(orc, SPL-98): stacked"; "${G[@]}" -C "$R" push -q origin HEAD:refs/heads/review/c-611-k2
reset; passrow '1 day' "$("${G[@]}" -C "$R" rev-parse k2)" c-611; run DRY_RUN=1
grep -q '^PLAN LOST SPL-98 ' "$T/out" && pass "4. a stacked branch: the issue is the head commit's" || fail "4. stacked $(state)"

# --- 5. unread sources, dry runs, the rate ------------------------------------------------
for src in lanes.json:'the lane map' queue.json:'the spawn queue'; do
  reset; passrow '1 day' "$S1"; : >"$T/s/${src%%:*}"; run
  [[ $(enq) == 0 && $(count "$LOG" '^LOST ') == 0 && $(count "$T/out" "^WARN lost GO check: ${src#*:} is unread") == 1 ]] && pass "5. ${src#*:} unread -> nothing queued, one WARN" || fail "5. $src $(state)"
done
reset; passrow '1 day' "$S1"; rm "$T/s/landq"; run
[[ $(enq) == 0 && $(count "$T/out" '^WARN lost GO check: the land queue is unread') == 1 ]] && pass "5. the land queue unread -> nothing queued, one WARN" || fail "5. landq $(state)"
for v in DRY_RUN=1 REVIEW_GO_REPORT=lost; do
  reset; passrow '1 day' "$S1"; before=$(cat "$LOG"); run "$v"
  [[ $(enq) == 0 && "$(cat "$LOG")" == "$before" && ! -s "$T/s/sent.log" && ! -e "$S/dispatch/review-go-lost.stamp" && ! -e "$BF" ]] && grep -q "^PLAN LOST SPL-8528 ${S1:0:12} " "$T/out" && grep -q '^PLAN LANDER SPL-8528 ' "$T/out" &&
    pass "5. $v -> PLAN LOST, nothing written, sent or queued" || fail "5. $v $(state)"
done
reset; run; passrow '1 day' "$S1"; run; n=$(enq); again; run
[[ "$n" == 0 && $(enq) == 1 ]] && pass "5. one check in REVIEW_GO_LOST_EVERY minutes" || fail "5. rate first=$n $(state)"

# --- 6. the GO by hand --------------------------------------------------------------------
# review <reviewer> <verdict>: its placed brief and its R7 message; prints the file
review() {
  mkdir -p "$S/$1/lifetime"
  printf '# Lane brief: review\n\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| c-494@boxb (claude) | review/c-494-c003-spl8528-moves | %s | origin/master | %s |\n' "${S1:0:12}" "$TASK" >"$S/$1/lifetime/brief.md"
  jq -nc --arg b "review: $1@boxa x $2 $S1 ran: bash x.tst.sh | read: ok | log: $1@boxa:/x" --arg f "$1@boxa" --arg t "$(ago '3 days')" --arg k "$TASK" \
    '{body: $b, files: [], from: $f, kind: "result", msg_id: "06000000-0000-4000-8000-000000000001", task_id: $k, to: "c-003", ts: $t, v: 1}' >"$S/c-003/archive/r.json"
  echo "$S/c-003/archive/r.json"
}
reset; f=$(review c-111 PASS); run REVIEW_GO_MSG="$f" REVIEW_GO_HAND="the owner allowed it"; rc=$?
(( rc == 2 )) && [[ $(enq) == 0 && ! -s "$LOG" ]] && pass "6. a same-vendor hand GO with no owner message -> rc 2, nothing" || fail "6. no owner rc=$rc $(state)"
run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x REVIEW_GO_OWNER_MSG=$OWNER; rc=$?
(( rc == 4 )) && [[ $(enq) == 0 && ! -s "$LOG" ]] && pass "6. an owner message id that is no HUM-<n> message here -> rc 4, nothing" || fail "6. bad owner rc=$rc $(state)"
jq -nc --arg i "$OWNER" '{body: "yes, land it", from: "HUM-10", kind: "note", msg_id: $i, task_id: "t", to: "c-003", ts: "2026-12-19T12:15:00Z", v: 1}' >"$S/c-003/archive/20261219T121500Z--HUM-10--yes-${OWNER:0:8}.json"
run REVIEW_GO_MSG="$f" REVIEW_GO_HAND="the owner allowed it" REVIEW_GO_OWNER_MSG=$OWNER; rc=$?
if (( rc == 0 )) && [[ $(enq) == 1 && $(gos) == 0 ]] && grep -qE "^PASS [^ ]+ 06000000-[^ ]+ $TASK c-494 c-111 $S1$" "$LOG" && grep -q "action=hand sha=$S1 owner_msg=$OWNER why=the owner allowed it" "$LOG"; then
  pass "6. with the owner's message -> the PASS row, the hand row, one lander; no GO to the author who left"
else fail "6. rc=$rc $(state)"; fi
run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x REVIEW_GO_OWNER_MSG=$OWNER; [[ $(enq) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && pass "6. the same hand GO again -> no second PASS row or lander" || fail "6. twice $(state)"
reset; f=$(review a-111 FAIL); run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x; rc=$?
(( rc == 1 )) && [[ $(enq) == 0 && ! -s "$LOG" ]] && pass "6. a FAIL line is never waived" || fail "6. FAIL rc=$rc $(state)"

# --- 7. a GO only to a live seat -------------------------------------------------------------
reset; f=$(review a-111 PASS); echo '{"lanes":[{"agent_id":"c-494","agent_box":"boxb","state":"live"}]}' >"$T/s/lanes.json"
run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x
[[ $(gos) == 1 && $(enq) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && pass "7. control: a live author gets the GO, and the lander is queued" || fail "7. live $(state)"
reset; f=$(review a-111 PASS); echo '{"lanes":[{"agent_id":"c-494","agent_box":"boxb","state":"done"},{"agent_id":"c-494","agent_box":"boxc","state":"live"}]}' >"$T/s/lanes.json"
run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x
[[ $(gos) == 0 && $(enq) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && grep -q 'c-494@boxb is not live in the lane map: no GO sent' "$T/out" && grep -q 'c-494 is not live in the lane map, so no GO was sent' "$BF" &&
  pass "7. an author not live on its box (the id lives on another) -> no GO sent, the lander carries it, said so" || fail "7. gone $(state)"
reset; f=$(review a-111 PASS); : >"$T/s/lanes.json"; run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x
[[ $(gos) == 1 && $(enq) == 1 ]] && pass "7. the lane map unread -> the GO is sent, as before" || fail "7. unread $(state)"

# --- 8. a change that must not land gets no lander ------------------------------------------
# held <case> <told rows> <its output line>: a live run queues nothing, writes that many LOST rows and says why
held() { again; run; [[ $(enq) == 0 && $(lost told) == "$2" && $(count "$LOG" '^LOST ') == "$2" && $(count "$T/s/sent.log") == "$2" ]] && grep -qE "$3" "$T/out" && pass "8. $1 -> no lander, $2 told" || fail "8. $1: $(state)"; }
for st in "done" diss onhold; do reset; passrow '1 day' "$S1"; issues SPL-8528 "$st"; held "the issue is $st" 0 "gets no lander: SPL-8528 is (not open|on hold)"; done
issues; again; run; [[ $(enq) == 1 ]] && pass "8. control: the issue taken off hold -> its lander" || fail "8. off hold $(state)"
reset; passrow '1 day' "$S1"; : >"$T/s/issues.json"; held "the issues' status unread" 0 '^WARN'
[[ $(count "$T/out" "^WARN lost GO check: the issues' status is unread") == 1 ]] && pass "8. issue status unread: one WARN" || fail "8. status WARN $(state)"
# ask <state> <slug> [updated]: a spawn ask of that state on the hub
ask() { jq -c --arg s "$1" --arg p "claude:$2" --arg u "${3:-2026-12-20T00:00:00Z}" '.queue += [{state: $s, placement: $p, updated_at: $u, reason: "not now", summary: "LAND SPL-8528"}]' "$T/s/queue.json" >"$T/s/q" && mv "$T/s/q" "$T/s/queue.json"; }
reset; passrow '1 day' "$S1"; ask declined "c003-spl8528-land-${S1:0:8}"; held "the lander's ask was declined" 1 '1 approved change'
[[ $(told 'LOST GO.*was declined: not now') == 1 ]] && pass "8. the note names the decline" || fail "8. decline note $(state)"
reset; passrow '1 day' "$S1"; ask paused "c003-spl8528-land-${S1:0:8}"; held "the lander's ask is paused" 0 "no lander: the ask of its lander is paused"
reset; passrow '1 day' "$S1"; echo "$TASK" >"$T/s/paused"; held "its topic is paused" 0 "no lander: its topic is paused"
reset; passrow '1 day' "$S1"; ask declined c003-spl8528-land-second-reviewer; ask declined c003-spl8528-land-00000000; ask declined c003-spl8528-land-a; ask "done" "c003-spl8528-land-${S1:0:8}" 2026-12-21T00:00:00Z; run
[[ $(enq) == 1 ]] && pass "8. control: a reviewer's, another sha's or an older declined ask decides nothing" || fail "8. other asks $(state)"
S3=$(branch_of c-495-c003-spl8528-other b3.txt "fix(orc, SPL-8528): the next try")
# failrow <age> <sha 12> [task]: a FAIL review-go read
failrow() { echo "$(ago "$1") review-go 08000000-0000-4000-8000-000000000003 action=refused rc=1 task=${3:-t} holder=c-003 note_rc=0 why=REVIEW FAIL from a-9@boxa for $2" >>"$LOG"; }
reset; passrow '1 day' "$S1"; failrow '2 hours' "${S3:0:12}"; held "a newer sha of the issue got a FAIL" 1 '1 approved change'
[[ $(told "LOST GO.*${S3:0:12}, got a FAIL") == 1 ]] && pass "8. the note names the FAILed sha" || fail "8. FAIL note $(state)"
reset; passrow '1 day' "$S1"; echo "VERDICT $(ago '2 hours') 08000000-0000-4000-8000-000000000004 t a-9@boxa FAIL $S3 open-w" >"$S/dispatch/verdicts.log"; held "a newer sha's FAIL in the verdict rows only" 1 '1 approved change'
reset; passrow '1 day' "$S1"; failrow '2 hours' 333333333333 "$TASK"; held "a FAIL of the same task whose commit is gone" 1 '1 approved change'
reset; passrow '1 day' "$S1"; failrow '2 days' "${S3:0:12}"; failrow '2 hours' "${W:0:12}"; failrow '2 hours' 333333333333; run
[[ $(enq) == 1 ]] && pass "8. control: a FAIL before the GO, of another issue or of another task decides nothing" || fail "8. other FAILs $(state)"
reset; passrow '1 day' "$S1"; "${G[@]}" -C "$R" config remote.origin.uploadpack "$T/upload-pack"
# the fetch of master answers, ls-remote of the branches does not
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\n[ ! -e "%s/s/served" ] || exit 1\ntouch "%s/s/served"\nexec git-upload-pack "$@"\n' "$T" "$T" >"$T/upload-pack"; chmod +x "$T/upload-pack"
held "origin's branches unread" 0 '^git ls-remote failed'
"${G[@]}" -C "$R" config --unset remote.origin.uploadpack
[[ -e "$T/s/served" && $(count "$T/out" '^WARN lost GO check: the records or origin could not be read') == 1 ]] && pass "8. origin's branches unread: one WARN" || fail "8. ls-remote WARN $(state)"

# --- 9. the GO by hand asks for the other seat ------------------------------------------------
# half <reviewer> <CODE|TESTS> <verdict> <slug> <pair slug>: one seat of a two-seat review, its brief and its message
half() {
  local f; f=$(review "$1" "$3")
  printf '\nPlacement slug `%s`\nReview-Half: %s\nReview-Pair: %s\n' "$4" "$2" "$5" >>"$S/$1/lifetime/brief.md"
  cp "$S/$1/lifetime/brief.md" "$S/dispatch/briefs/$4.md"
  jq -c --arg i "06000000-0000-4000-8000-0000000000${1#a-1}" '.msg_id = $i' "$f" >"$S/c-003/archive/r-$1.json" && rm "$f"
}
C=c003-spl8528-code-reviewer E=c003-spl8528-tests-reviewer
reset; half a-111 CODE PASS $C $E; run REVIEW_GO_MSG="$S/c-003/archive/r-a-111.json" REVIEW_GO_HAND=x REVIEW_GO_AUTHOR=c-494@boxb; rc=$?
(( rc == 10 )) && [[ $(enq) == 0 && $(gos) == 0 && $(count "$LOG" '^PASS ') == 0 ]] && grep -q "^FATAL hand GO: .*TESTS half ($E)" "$T/out" && pass "9. the other half has no verdict -> rc 10, no GO, no lander, the seat named" || fail "9. missing rc=$rc $(state)"
half a-112 TESTS PASS $E $C; run REVIEW_GO_MSG="$S/c-003/archive/r-a-112.json" REVIEW_GO_HAND=x; rc=$?
(( rc == 0 )) && [[ $(enq) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && pass "9. control: the other half's PASS by hand too -> one GO, one lander" || fail "9. both rc=$rc $(state)"
reset; half a-111 CODE PASS $C $E; half a-112 TESTS FAIL $E $C
echo "WAIT $(ago '1 hour') 07 $TASK c-494 a-112 $S1 $E" >>"$LOG"; run REVIEW_GO_MSG="$S/c-003/archive/r-a-111.json" REVIEW_GO_HAND=x; rc=$?
(( rc == 10 )) && [[ $(enq) == 0 && $(gos) == 0 && $(count "$LOG" '^PASS ') == 0 ]] && grep -q '^FATAL hand GO: .*FAIL from a-112@boxa' "$T/out" && pass "9. the other half's FAIL lies unread -> rc 10, no GO, no lander, the seat named" || fail "9. FAIL rc=$rc $(state)"
"${G[@]}" -C "$R" push -q origin "$S1:refs/heads/review/c-700-copy"; "${G[@]}" -C "$R" push -qf origin "$S2:refs/heads/review/c-494-c003-spl8528-moves"
reset; f=$(review a-111 PASS); run REVIEW_GO_MSG="$f" REVIEW_GO_HAND=x; rc=$?
(( rc == 5 )) && [[ $(enq) == 0 && ! -s "$LOG" ]] && grep -q 'review/c-494-c003-spl8528-moves does not end at' "$T/out" && pass "9. the reviewed branch moved on, another branch ends at the sha -> rc 5, nothing" || fail "9. branch rc=$rc $(state)"

echo "spl-review-go-lost: ${fails} failure(s)"
[ "$fails" -eq 0 ]
