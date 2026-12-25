#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an approved change is never forgotten (SPL-9514, spec 206 section
#          2.18): do_spl_review_go's lost GO check, the GO by hand and the GO
#          to an author who is not live. A sandbox: its own SPOOL_ROOT, a bare
#          origin, the hub (lane map), the queues, the ask, the enqueue and the
#          sender stubbed. No network, no hub, no live spool.
#     6. the GO by hand: same vendor needs the owner's message; with it a PASS
#        row, a hand row, one lander; a FAIL line is never waived
#     7. an author with no live lane: no GO is sent, the PASS row and the
#        lander are; control: a live author gets the GO; the map unread too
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

reset() {
  rm -rf "$T/s" && mkdir -p "$S/dispatch/briefs" "$S"/c-003/{inbox,archive,outbox}
  printf 'c-003@boxa %s\n' "$(date +%s)" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  : >"$LOG"; : >"$T/s/sent.log"; : >"$T/s/calls"
  echo '{"lanes":[]}' >"$T/s/lanes.json"; echo '{"queue":[]}' >"$T/s/queue.json"; echo 'land queue: empty' >"$T/s/landq"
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
    do_spl_spawn_queue() { cat "$X/queue.json"; }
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

BF="$S/dispatch/briefs/c003-spl8528-land-${S1:0:8}.md"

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

echo "spl-review-go-lost: ${fails} failure(s)"
[ "$fails" -eq 0 ]
