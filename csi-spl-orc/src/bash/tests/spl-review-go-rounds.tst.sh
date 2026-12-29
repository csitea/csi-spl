#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the count of failed reviews acts (SPL-9993, spec 157 4.21): the tick
#   do_spl_review_go on a temp spool root, the sender, the line check, the queue
#   and the ask stubbed. No network, no hub, no sleep. Each want line says its
#   case; the numbers are the rewrite rows queued and the lines to the holder.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"
fails=0 S="$T/s" D=75e345ae-0484-43f7-8986-9811dd0d53a7 B="$T/s/dispatch/briefs" L="$T/s/dispatch/fail-rounds.log"
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"
printf 'env: {box: {review_go: {fail_rounds_act: true}}}\n' >"$T/on.yaml"
reset() {
  rm -rf "$S"; mkdir -p "$B" "$S/c-002/"{inbox,archive}
  printf 'c-002@boxa %s\n' "$(date +%s)" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  printf 'Issue: SPL-7\nEpic: SPL-1\nSpec: csi-spl-doc/specs/157-dispatch-automation\nClass: bug\nKind: simple_coding\nPriority: 2\nDiscussion: %s\n' "$D" >"$B/author.md"
}
# round <k>: the briefs of round k's two halves; fail <k> <n> [reviewer] [verdict]: message n of round k
# AB = the author brief named, RP = a pin of the reviewer slugs, RX = more reviewer lines
round() { local h; for h in r7 tests; do printf 'Issue: SPL-7\nAuthor brief: %s\nTask: t-r%s\n%b' "${AB:-$B/author.md}" "$1" "${RX:-}" >"$B/${RP:-}r$1-$h-reviewer.md"; done; }
failmsg() {
  local id="0${2}000000-0000-4000-8000-000000000000" who="${3:-g-111}" sha; sha=$(printf "$1%.0s" {1..40})
  jq -n --arg b "review: $who@boxa grok ${4:-FAIL} $sha ran: x | read: y | log: $who@boxa:/l"$'\n'"W1 a.sh:$2 is wrong"$'\nIssue: SPL-666' --arg i "$id" --arg f "$who@boxa" --arg t "t-r$1" --arg ts "2026-10-28T11:5$2:00Z" \
    '{body:$b,files:[],from:$f,kind:"result",msg_id:$i,task_id:$t,to:"c-002",ts:$ts,v:1}' >"$S/c-002/inbox/20261028T115${2}00Z--$who--$2.json"
}
run() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$S/state" REVIEW_GO_NOW=2026-10-28T12:00:00Z REVIEW_GO_SEND="$T/send.sh" SEND_LOG="$S/sent" \
    REVIEW_GO_REMOTE_VERIFY=0 REVIEW_GO_LOST=0 REVIEW_GO_PATHS_CNF="$T/on.yaml" DRY_RUN=0 CALLS="$S/calls" RG_SOURCES="$RG_SOURCES" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }; do_require_bin() { return 0; }
    for f in $RG_SOURCES; do source "$PROJ_PATH/$f.func.sh"; done
    do_spl_review_line_check() { [[ -z "${BAD:-}" || "$REVIEW_LINE" != *"$BAD"* ]]; }
    spl_spawn_q_init() { return "${QRC:-0}"; }; spl_spawn_q_rows() { echo "${QROWS:-[]}"; }
    [[ -z "${NOTMP:-}" ]] || mktemp() { [[ "${FUNCNAME[1]}" != _spl_rounds_one ]] && command mktemp "$@"; }
    do_spl_ask_put() { :; }; do_spl_spawn_enqueue() { echo "$SPAWN_PLACE $SPAWN_CLASS $ASK_DISCUSSION" >>"$CALLS"; }
    do_spl_review_go' >"$T/out" 2>&1
}
# want <label> <rows queued> <FAIL ROUNDS lines> [<text of one>]
want() {
  local q n; q=$(cat "$S/calls" 2>/dev/null | wc -l) n=$(grep -c 'FAIL ROUNDS' "$S/sent")
  [[ $q == "$2" && $n == "$3" ]] && grep -q -- "${4:-}" "$S/sent" && pass "$1" || fail "$1: queued $q lines $n: $(grep -h 'FAIL ROUNDS' "$S/sent") $(cat "$L" 2>&1) $(tail -3 "$T/out")"
}
two() { reset; [[ -z "${AX:-}" ]] || printf '%b' "$AX" >>"$B/author.md"; [[ -z "${AM:-}" ]] || mv "$B/author.md" "$AM"; round 1; round 2; failmsg 1 1; failmsg 2 2; }
reset; round 1; failmsg 1 1; run; want "1. round 1: the hold note only" 0 0 "REVIEW-GO HOLD"
two; failmsg 2 3 a-222; mv "$S"/c-002/inbox/*--3.json "$S/c-002/archive/"; run; run; F="$B/spl7-rewrite-r2.md"
want "2. round 2, both halves in one tick, read twice: one rewrite row" 1 1 "rewrite spl7-rewrite-r2 is queued"
[[ "$(cat "$S/calls")" == "claude:spl7-rewrite-r2 bug $D" && "$(grep -c '^Issue: ' "$F")" == 1 && "$(grep -c '^> W1 a.sh:' "$F")" == 3 ]] && grep -qx 'Kind: simple_coding' "$F" && pass "2. its brief: one Issue:, the findings quoted" || fail "2. brief: $(cat "$F" "$S/calls")"
two; round 3; round 4; failmsg 3 3; failmsg 4 4; failmsg 4 5 a-222; printf 'x %s t-r2 SPL-7 2 rewrite\nx %s t-r3 SPL-7 3 rewrite\nx %s t-r1 SPL-7 1 first\n' 0{2,3,1}000000-0000-4000-8000-000000000000 >"$L"
run; want "3. round 4: nothing queued, one line to ask the owner" 0 1 "more than 3: no takeover, no rewrite. Ask the owner"
two; run REVIEW_GO_PATHS_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"; want "4. the shipped switch is off: as before" 0 0; [[ ! -e "$L" ]] || fail "4. a record was written"
two; echo 'VERDICT cut' >"$S/dispatch/verdicts.log"; run; want "5. no whole count: told, nothing queued" 0 2 "no count of the FAIL rounds of SPL-7"
two; round 3; run; want "5. a round read on another box: told, nothing queued" 0 1 "its review task(s) t-r3"
two; sed -i '/^Disc/d' "$B/author.md"; run; want "5. no discussion: told" 0 1 "no whole Discussion: uuid"
two; run QRC=1; want "5. the queue unread: told" 0 1 "the spawn queue cannot be read"
two; run BAD=a.sh:1; want "6. a FAIL whose line check failed counts for nothing" 0 1 "its line check failed"
two; run QROWS='[{"placement":"claude:c003-spl7-rewrite","issue_key":"SPL-7"}]'; want "7. a rewrite in the queue: no second one" 0 1 "c003-spl7-rewrite is in the queue already"
two; run; round 3; failmsg 3 4; echo "VERDICT 2026-10-28T11:59:00Z 09 t-r2 g-111@boxa PASS $(printf '2%.0s' {1..40}) pass" >>"$S/dispatch/verdicts.log"; run
want "7. a FAIL withdrawn after the rewrite: no second one, told" 1 2 "a FAIL was withdrawn"
# W1 (SPL-9993 takeover r1): the bounds of the work stay; W2: no silent end
AM="$B/hand-boxa-author.md" AB="$B/hand-boxa-author.md" AX='Box: boxa ONLY\n' two; run; F="$B/hand-boxa-spl7-rewrite-r2.md"
want "8a. the author's pin and Box: line stay" 1 1 "rewrite hand-boxa-spl7-rewrite-r2 is queued"
[[ "$(cat "$S/calls")" == "claude:hand-boxa-spl7-rewrite-r2 bug $D" ]] && grep -qx 'Box: boxa ONLY' "$F" && pass "8a. its row and brief" || fail "8a. $(cat "$S/calls" "$F")"
(cd "$PROJ_ROOT" && BRIEF_FILE="$F" bash ./run -a do_spl_brief_header_check >"$T/hc" 2>&1) && pass "8a. the pinned brief passes do_spl_brief_header_check" || fail "8a. header check: $(tail -3 "$T/hc")"
RP=hand-boxa- RX='Kind: secret\nData: secret\nData rule: claude only\n' two; run; F="$B/hand-boxa-spl7-rewrite-r2.md"
want "8b. the reviewer's pin stays" 1 1 "rewrite hand-boxa-spl7-rewrite-r2 is queued"
grep -qx 'Kind: secret' "$F" && grep -qx 'Data: secret' "$F" && grep -qx 'Data rule: claude only' "$F" && pass "8b/c. Data lines stay, Kind: secret wins" || fail "8b. $(cat "$F")"
AB="$B/gone.md" RX="Class: bug\nKind: orchestration\nDiscussion: $D\n" two; run
want "8c. no author brief: one row" 1 1 "rewrite spl7-rewrite-r2 is queued"; grep -qx 'Kind: orchestration' "$B/spl7-rewrite-r2.md" && pass "8c. Kind: orchestration of the reviewer wins" || fail "8c. $(cat "$B/spl7-rewrite-r2.md")"
AX='Box: boxc ONLY\n' two; run; want "8d. bound to a box, no pin: told, nothing queued" 0 1 "no placement slug pins a box"
AB="$B/gone.md" RX="Class: bug\nDiscussion: $D\nData: customer code\n" two; run; want "8d. customer work, no author brief: told" 0 1 "its author brief cannot be read"
AM="$B/hand-boxa-author.md" AB="$B/hand-boxa-author.md" RP=hand-boxb- two; run; want "8e. two pins: told, nothing queued" 0 1 "its briefs pin two boxes (boxa boxb)"
two; run NOTMP=1; run NOTMP=1; want "9. mktemp refused: one line per FAIL, not every tick" 0 2 "no temp file (mktemp failed)"
if [[ "$fails" -eq 0 ]]; then echo "ALL PASS: spl-review-go-rounds"; exit 0; fi
echo "FAILED: $fails"; exit 1
