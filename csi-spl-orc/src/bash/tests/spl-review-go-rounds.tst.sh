#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the count of failed reviews acts (SPL-9993, spec 157 4.21): the tick of
#   do_spl_review_go on a temp spool root; sender, line check, ask and queue stubbed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"; source "$TEST_DIR/spl-review-go.inc.sh"
fails=0 S="$T/s" D=75e345ae-0484-43f7-8986-9811dd0d53a7 B="$T/s/dispatch/briefs" L="$T/s/dispatch/fail-rounds.log" U=000000-0000-4000-8000-000000000000
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"
printf 'env: {box: {review_go: {fail_rounds_act: true}}}\n' >"$T/on.yaml"
# failed <round> <n> [reviewer]: FAIL message n of the round; briefs <round>: its two reviewer briefs
failed() {
  local who="${3:-g-111}" sha; sha=$(printf "$1%.0s" {1..40})
  jq -n --arg b "review: $who@boxa grok FAIL $sha ran: x | read: y | log: $who@boxa:/l"$'\n'"W1 a.sh:$2 is wrong"$'\nBox: boxz\nIssue: SPL-666' --arg i "0$2$U" --arg f "$who@boxa" --arg t "t-r$1" --arg ts "2026-10-28T11:5$2:00Z" \
    '{body:$b,files:[],from:$f,kind:"result",msg_id:$i,task_id:$t,to:"c-002",ts:$ts,v:1}' >"$S/c-002/inbox/20261028T115${2}00Z--$who--$2.json"
}
briefs() { local h; for h in r7 tests; do printf 'Issue: SPL-7\nAuthor brief: %s\nTask: t-r%s\n' "$B/author.md" "$1" >"$B/r$1-$h-reviewer.md"; done; }
two() { # two failed rounds of plain work
  rm -rf "$S"; mkdir -p "$B" "$S/spawn-remote/briefs" "$S/c-002/"{inbox,archive}
  printf 'c-002@boxa %s\n' "$(date +%s)" >"$S/dispatch/lease"; printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  printf 'Issue: SPL-7\nEpic: SPL-1\nSpec: csi-spl-doc/specs/157-dispatch-automation\nClass: bug\nKind: simple_coding\nPriority: 2\nDiscussion: %s\n' "$D" >"$B/author.md"
  briefs 1; briefs 2; failed 1 1; failed 2 2
}
run() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$S/state" REVIEW_GO_NOW=2026-10-28T12:00:00Z REVIEW_GO_SEND="$T/send.sh" SEND_LOG="$S/sent" REVIEW_GO_REMOTE_VERIFY=0 REVIEW_GO_LOST=0 \
    REVIEW_GO_PATHS_CNF="$T/on.yaml" DRY_RUN=0 CALLS="$S/calls" RG_SOURCES="$RG_SOURCES src/bash/run/spl-review-fail-rounds src/bash/run/spl-lane-mix" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }; do_require_bin() { return 0; }
    for f in $RG_SOURCES; do source "$PROJ_PATH/$f.func.sh"; done
    do_spl_review_line_check() { [[ -z "${BAD:-}" || "$REVIEW_LINE" != *"$BAD"* ]]; }
    spl_spawn_q_init() { return "${QRC:-0}"; }; spl_spawn_q_rows() { echo "${QROWS:-[]}"; }; do_spl_ask_put() { :; }
    do_spl_spawn_enqueue() { echo "$SPAWN_PLACE $SPAWN_CLASS $ASK_DISCUSSION" >>"$CALLS"; SPAWN_ENQUEUE_PARKED="${PARKED:-}"; [[ -z "${CUT:-}" ]] || kill -9 $BASHPID; }
    do_spl_review_go' >"$T/out" 2>&1
}
# want <label> <rows queued> <FAIL ROUNDS lines> [<text of one>]
want() {
  local q n; q=$(cat "$S/calls" 2>/dev/null | wc -l) n=$(grep -c 'FAIL ROUNDS' "$S/sent")
  if [[ $q == "$2" && $n == "$3" ]] && grep -qF -- "${4:-}" "$S/sent"; then pass "$1"; else fail "$1: queued $q lines $n: $(grep -h 'FAIL ROUNDS' "$S/sent") $(cat "$L" 2>&1) $(tail -3 "$T/out")"; fi
}
two; rm "$B"/r2-* "$S"/c-002/inbox/*--2.json; run; want "round 1: the hold note only" 0 0 "REVIEW-GO HOLD"
two; failed 2 3 a-222; mv "$S"/c-002/inbox/*--3.json "$S/c-002/archive/"; run; run; F="$B/spl7-rewrite-r2.md"
want "round 2, two halves, read twice: one row" 1 1 "rewrite spl7-rewrite-r2 is queued"
[[ "$(cat "$S/calls")" == "claude:spl7-rewrite-r2 bug $D" && "$(grep -c '^Issue: ' "$F")" == 1 && "$(grep -c '^| W1 a.sh:' "$F")" == 3 ]] && ! grep -qE '^[-*_ >]*Box' "$F" &&
  (cd "$PROJ_ROOT" && BRIEF_TEXT_CHECK=refuse BRIEF_CONTRACT_CHECK=refuse BRIEF_FILE="$F" bash ./run -a do_spl_brief_header_check) >"$T/hc" 2>&1 && pass "its brief: findings quoted, header check ok" || fail "brief: $(cat "$F" "$S/calls"; tail -3 "$T/hc")"
two; briefs 3; briefs 4; failed 3 3; failed 4 4; failed 4 5 a-222; run; want "round 4: one line, ask the owner" 0 1 "ask the owner"
for c in "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" "$T/none.yaml"; do two; run REVIEW_GO_PATHS_CNF="$c"; want "switch ${c##*/}: as on master" 0 0; [[ ! -e "$L" ]] || fail "a record was written"; done
while IFS='~' read -r l f x w; do
  two; printf '%b' "$x" >>"$S/$f"; run; run; want "$l: told once, nothing queued" 0 1 "not plain work: $w"
done <<'EOT'
Kind: Secret~dispatch/briefs/r2-r7-reviewer.md~Kind: Secret\n~r2-r7-reviewer.md is of kind secret
box: x only~dispatch/briefs/author.md~box: x only\n~author.md has a Box:
data: secret~dispatch/briefs/author.md~data: secret\n~author.md has a Box:, Data:
Data rule:~dispatch/briefs/r1-r7-reviewer.md~DATA RULE: claude\n~r1-r7-reviewer.md has a Box:
a pin in the reviewer's file name~dispatch/briefs/Hand-boxa-r2-reviewer.md~Issue: SPL-7\nTask: t-r2\n~Hand-boxa-r2-reviewer.md is pinned
a pin that disagrees with Box:~dispatch/briefs/hand-boxa-r2-reviewer.md~Issue: SPL-7\nTask: t-r2\nBox: boxb ONLY\n~hand-boxa-r2-reviewer.md is pinned
a pinned placement slug~spawn-remote/briefs/u1.md~Issue: SPL-7\nPlacement slug `hand-boxa-x`.\n~u1.md is pinned
a third brief names a customer~spawn-remote/briefs/u2.md~issue: SPL-7\nfor a Customer\n~u2.md names a customer
EOT
while IFS='~' read -r l c n w; do two; (cd "$B" && eval "$c"); run; want "$l" 0 "$n" "$w"; done <<'EOT'
no author brief on this box~rm author.md~1~the brief author.md cannot be read
no author brief named~sed -i '/^Author/d' r2-*~1~names no author brief
a brief that cannot be read~ln -s /nonexistent x.md~1~a brief cannot be read (x.md)
no Kind: in the author brief~sed -i '/^Kind/d' author.md~1~has no Kind:
no whole count~echo 'VERDICT cut' >../verdicts.log~2~no count of the failed rounds of SPL-7
a verdict read on another box~briefs 3~1~review task(s) t-r3
EOT
two; run QRC=1; want "the queue unread" 0 1 "the spawn queue cannot be read"
two; run BAD=a.sh:1; want "a FAIL whose line check failed is not counted" 0 1 "its line check failed"
Q='[{"placement":"claude:c003-spl7-rewrite","issue_key":"SPL-7"}]'; two; run QROWS="$Q"; want "a rewrite in the queue already" 0 1 "c003-spl7-rewrite is in the queue already"
two; run CUT=1; run; run; want "cut off while it queued: no second row" 1 1 "not queued for sure"
two; run CUT=1; run QROWS="$Q"; want "cut off, the row is there" 1 1 "is in the queue already"
two; run; echo "VERDICT 2026-10-28T11:59:00Z 09 t-r1 g-111@boxa PASS $(printf '1%.0s' {1..40}) pass" >>"$S/dispatch/verdicts.log"; briefs 3; failed 3 4; run; want "a FAIL withdrawn after the rewrite" 1 2 "a FAIL was withdrawn since"
# SPL-9351: the hub parked the rewrite (its discussion is archived)
W="its discussion $D is archived: parked until it is unarchived"
two; run PARKED="$W"; run; want "a parked rewrite: told as PARKED once, no second row" 1 1 "its rewrite spl7-rewrite-r2 is PARKED, not queued: $W (ask "
grep -q "unarchive discussion $D, .* Discussion: line" "$S/sent" && ! grep -q 'is queued' "$S/sent" && grep -q ' SPL-7 2 rewrite$' "$L" &&
  pass "a parked rewrite: what to do, never queued, its rewrite row" || fail "parked: $(cat "$S/sent" "$L")"
two; run PARKED="$W" CUT=1; run PARKED="$W"; run; want "cut off while the hub parked it: no second row" 1 1 "not queued for sure"
for x in fail-rounds.tmp:"not counted" briefs/spl7-rewrite-r2.tmp:"cannot be written" fail-rounds.log:"no failed review is acted on"; do
  two; mkdir -p "$S/dispatch/${x%%:*}/d"; run; run; want "${x%%:*} not writable: told once, the tick ends well" 0 "$([[ $x == *tmp:not* ]] && echo 2 || echo 1)" "${x#*:}"; grep -q '^OK review GO' "$T/out" || fail "the tick died"
done
echo "FAILED: $fails"; [[ "$fails" -eq 0 ]]
