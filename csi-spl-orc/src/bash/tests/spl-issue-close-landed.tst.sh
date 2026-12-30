#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_close_landed moves every OPEN issue a commit landed on
# master names to done (owner, t1 dee4081d msg ea519baa), by the rule: a
# fix / feat / perf / refactor subject scope or a "Closes:" trailer; never a
# body mention, a "Refs:" trailer, a docs subject or a revert. A reopened
# issue is never closed again by the same sha. do_spl_issue_close_check is
# the lane exit check on the same rule. A throwaway git repo plays trunk; the
# hub calls are stubbed and logged.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

R="$T/repo"
mkdir -p "$R"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
n=0
commit() { n=$((n + 1)); echo "$n" >>"$R/f"; g add f && g commit -q -m "$1" && g rev-parse HEAD; }
g init -q -b master
commit "chore: base" >/dev/null
S10=$(commit "fix(orc, SPL-10): a fix")
S11=$(commit "feat(api, SPL-11, SPL-12): two keys")
commit "docs(doc, SPL-13): docs never close" >/dev/null
commit "test(wui): a fixture

mentions SPL-14 in the body" >/dev/null
commit "chore(orc): a trailer that only refers

Refs: SPL-15" >/dev/null
S16=$(commit "chore(ci): closed by trailer

Closes: SPL-16, SPL-17")
commit 'Revert "fix(orc, SPL-18): reverted"' >/dev/null
commit "perf(store, SPL-19): already done" >/dev/null
commit "refactor(orc, SPL-20): an epic" >/dev/null
commit "feat(wui, SPL-21): older than its issue" >/dev/null
commit "fix(wui, SPL-22)!: the move fails" >/dev/null
commit "docs(doc): an explicit trailer closes on any type

Closes: SPL-23" >/dev/null
commit 'Revert "chore(ci): closed by trailer"

Closes: SPL-24' >/dev/null
S25=$(commit "fix(orc, SPL-25): a human asked for its review")
HEAD1=$(g rev-parse HEAD)

# The open list: SPL-19 is done (absent), SPL-20 an epic, SPL-21 created after its commit,
# SPL-25 in qas (a review a human asked for: spec 135 Q7).
issue() { printf '{"key":"%s","status":"%s","kind":"%s","created_at":"%s"}' "$1" "$2" "$3" "${4:-2000-01-01T00:00:00Z}"; }
{
  printf '{"env":"dev","result":{"next_cursor":"","issues":['
  issue SPL-10 todo issue; printf ,; issue SPL-11 todo issue; printf ,; issue SPL-12 wip issue; printf ,
  issue SPL-13 todo issue; printf ,; issue SPL-14 todo issue; printf ,; issue SPL-15 eval issue; printf ,
  issue SPL-16 todo issue; printf ,; issue SPL-17 todo issue; printf ,; issue SPL-18 todo issue; printf ,
  issue SPL-20 wip epic; printf ,; issue SPL-21 todo issue 2099-01-01T00:00:00Z; printf ,; issue SPL-22 todo issue; printf ,
  issue SPL-23 todo issue; printf ,; issue SPL-24 todo issue; printf ,; issue SPL-25 qas issue
  printf ']}}\n'
} >"$T/list.json"
python3 -m json.tool "$T/list.json" >/dev/null || { echo "FAIL: the fixture list is not JSON"; exit 1; }

STUBS='spl_issue_list_fetch() {
  if [[ "$TENANT_ID" != t1 ]]; then
    echo "dst-list $TENANT_ID" >>"$STUB_LOG"; [[ -z "${DST_LIST_FAIL:-}" ]] || return 1; cat "$DST_LIST"; return
  fi
  echo "list $*" >>"$STUB_LOG"; cat "$LIST"
}
spl_desk_issue_run() {
  [[ "$TENANT_ID" == t1 ]] || echo "in-tenant $TENANT_ID $1 ${3:-}" >>"$STUB_LOG"
  if [[ "$1" == moved ]]; then
    echo "map moved $TENANT_ID" >>"$STUB_LOG"
    [[ -z "${MOVED_FAIL:-}" ]] || return 1
    if [[ -n "${MOVED:-}" ]]; then cat "$MOVED"; else echo "{\"result\":{\"moved\":[]}}"; fi
    return 0
  fi
  echo "hub $1 $3 ${5:-}" >>"$STUB_LOG"
  [[ "$1 $3" == "update ${HUB_FAIL:-none}" ]] && return 1
  [[ "$1 $3" == "update SPL-30" ]] && echo "{\"result\":{\"issue\":{\"key\":\"SPL-30\"},\"epic_closed\":{\"key\":\"SPL-31\",\"status\":\"done\",\"archived\":true}}}"
  if [[ "$1" == get ]]; then
    case "$3" in
      SPL-10) echo "{\"result\":{\"issue\":{\"status\":\"done\"}}}" ;;
      SPL-11) echo "{\"result\":{\"issue\":{\"status\":\"todo\"}}}" ;;
      SPL-12) echo "{\"result\":{\"issue\":{\"status\":\"diss\"}}}" ;;
      SPL-25) echo "{\"result\":{\"issue\":{\"status\":\"qas\"}}}" ;;
      *) [[ -z "${GET_404:-}" ]] || { echo "FATAL not found"; return 1; }
        echo "{\"result\":{\"issue\":{\"description\":\"\"}}}" ;;
    esac
  fi
  return 0
}
'
ST="$T/state"
run() {
  : >"$T/calls.log"
  SNIPPET="${STUBS}do_spl_issue_close_landed" in_orc APP_PATH="$R" LIST="$T/list.json" TENANT_ID=t1 DESK_AGENT=c-684 \
    ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_STATE_DIR="$ST" ISSUE_CLOSE_WUI_URL=https://wui.example.com "$@" >"$T/o" 2>&1
}
row() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$T/o"; }

# 1. no cursor and no ISSUE_CLOSE_SINCE: refused before any hub call
run; rc=$?
[ "$rc" -ne 0 ] && grep -q 'no cursor' "$T/o" && ! grep -q '^hub\|^list' "$T/calls.log" &&
  pass "1. the first run needs the back-fill (no cursor = refused, no hub call)" || fail "1. no cursor (rc $rc: $(cat "$T/o"))"

# 2. back-fill dry run: the rule's verdicts, no write
run ISSUE_CLOSE_SINCE=all; rc=$?
v="$(for k in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do printf '%s=%s ' "$k" "$(row SPL-$k)"; done)"
want="10=would-move 11=would-move 12=would-move 13= 14= 15= 16=would-move 17=would-move 18= 19=noop 20=skip 21=skip 22=would-move 23=would-move 24= 25=noop "
[ "$rc" = 0 ] && [ "$v" = "$want" ] && ! grep -q '^hub' "$T/calls.log" && [ ! -e "$ST/cursor" ] && [ ! -e "$ST/closed.tsv" ] &&
  pass "2. dry back-fill: subject scope, several keys and Closes: close (on a docs subject too); docs scope, body mention, Refs: and revert (even with Closes:) do not; done = no-op; epic and reused key skipped; nothing written" ||
  fail "2. dry back-fill (rc $rc) got '$v' want '$want': $(cat "$T/o")"

# 3. real back-fill with one failed move: the others move, the cursor stays
run ISSUE_CLOSE_SINCE=all DRY_RUN=0 HUB_FAIL=SPL-22; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-10)" = moved ] && [ "$(row SPL-22)" = failed ] &&
  grep -q "^hub comment SPL-10 Landed on master" "$T/calls.log" && grep -q '^hub update SPL-10 done' "$T/calls.log" &&
  grep -q "https://wui.example.com/releases/$S10" "$T/calls.log" &&
  grep -qx "SPL-19	[0-9a-f]*	noop" "$ST/closed.tsv" && grep -qx "SPL-10	$S10	moved" "$ST/closed.tsv" &&
  ! grep -q '^SPL-22' "$ST/closed.tsv" && [ ! -e "$ST/cursor" ] &&
  pass "3. a failed move is reported, the others move with a sha + release link comment, the ledger keeps them, the cursor stays" ||
  fail "3. real back-fill (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
[ "$(row SPL-25)" = noop ] && grep -q '^SPL-25	noop	.*spec 135 Q7' "$T/o" && ! grep -q 'SPL-25' "$T/calls.log" &&
  grep -qx "SPL-25	$S25	noop" "$ST/closed.tsv" &&
  pass "3b. Q7: an issue in qas is not closed by its commit (no hub call); the sha goes to the ledger, so a send-back to wip is not closed by it either" ||
  fail "3b. qas (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 4. retry: only the failed one acts again; the cursor is written
run ISSUE_CLOSE_SINCE=all DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-22)" = moved ] && [ "$(row SPL-10)" = skip ] && [ "$(grep -c '^hub update' "$T/calls.log")" = 1 ] &&
  [ "$(cat "$ST/cursor")" = "$HEAD1" ] &&
  pass "4. a retry moves only what failed (the ledger stops the rest) and sets the cursor" || fail "4. retry (rc $rc): $(cat "$T/o")"

# 5. reopened by hand (still in the open list): never closed again by the same sha, even on a back-fill
run ISSUE_CLOSE_SINCE=all DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-11)" = skip ] && grep -q 'reopened by hand' "$T/o" && ! grep -q '^hub' "$T/calls.log" &&
  [ "$(row SPL-19)" = noop ] && ! grep -q '^SPL-19	.*reopened' "$T/o" &&
  pass "5. an issue reopened by hand is not closed again by the same sha; a done one in the ledger stays a no-op, not 'reopened'" || fail "5. reopen guard (rc $rc): $(cat "$T/o")"

# 6. the cursor run reads only the new commits; a NEW commit naming the reopened issue closes it
S11B=$(commit "fix(api, SPL-11): the rest of it")
run DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(wc -l <"$T/o" | tr -d ' ')" -ge 1 ] && [ "$(row SPL-11)" = moved ] && [ -z "$(row SPL-10)" ] &&
  [ "$(grep -c '^hub update' "$T/calls.log")" = 1 ] && grep -q "${S11B:0:12}" "$T/calls.log" && ! grep -q "${S11:0:12}" "$T/calls.log" &&
  [ "$(cat "$ST/cursor")" = "$S11B" ] &&
  pass "6. the cursor run reads only new commits; a newer commit closes a reopened issue, naming only itself" || fail "6. cursor run (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 7. the exit check: closed by the rule, by hand, still open, unknown
chk() {
  : >"$T/calls.log"
  SNIPPET="${STUBS}do_spl_issue_close_check" in_orc APP_PATH="$R" TENANT_ID=t1 DESK_AGENT=c-684 ISSUE_CLOSE_STATE_DIR="$ST" "$@" >"$T/o" 2>&1
}
chk ISSUE_CLOSE_SHAS="$S10 $S11" DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -qx "SPL-10	closed-by-rule	$S10" "$T/o" && grep -q "^SPL-11	OPEN	todo (reopened after the rule closed it by ${S11B:0:12})" "$T/o" &&
  grep -qx 'SPL-12	diss' "$T/o" &&
  pass "7. the exit check names closed-by-rule, closed by hand and OPEN (reopened), and refuses (3)" || fail "7. check (rc $rc): $(cat "$T/o")"
chk ISSUE_CLOSE_SHAS="$S16" GET_404=1 DRY_RUN=0; rc=$?
[ "$rc" = 1 ] && grep -q '^SPL-16	unknown' "$T/o" && pass "8. a failed hub read is unknown, rc 1, never a pass" || fail "8. unknown (rc $rc): $(cat "$T/o")"
chk ISSUE_CLOSE_SHAS="$(g log -1 --format=%H --grep='docs never close') $(g log -1 --format=%H --grep='Refs: SPL-15')" DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && ! grep -q '^hub' "$T/calls.log" && pass "9. commits that name nothing by the rule pass with no hub call" || fail "9. none named (rc $rc): $(cat "$T/o")"

chk ISSUE_CLOSE_SHAS="$S25" DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && grep -qx 'SPL-25	qas	review-asked' "$T/o" &&
  pass "9b. Q7: the exit check lets a lane go when its issue waits in a review a human asked for" || fail "9b. qas exit (rc $rc): $(cat "$T/o")"

# 10. evidence: a cited landing closes an issue no commit names by the rule (no reused-key check); an unknown sha is skipped
CHORE=$(g log -1 --format=%H --grep='docs never close')
printf 'SPL-13\t%s\tthe triage cites it\nSPL-14\tdeadbeef\tbad sha\n' "${CHORE:0:9}" >"$T/ev.tsv"
run DRY_RUN=0 ISSUE_CLOSE_EVIDENCE="$T/ev.tsv"; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-13)" = moved ] && [ "$(row SPL-14)" = skip ] && grep -q "hub comment SPL-13 .*cited: the triage cites it" <(tr '\n' ' ' <"$T/calls.log") &&
  grep -qx "SPL-13	$CHORE	moved" "$ST/closed.tsv" &&
  pass "10. a cited landing (ISSUE_CLOSE_EVIDENCE) closes with the same comment and ledger; an unknown sha is skipped" || fail "10. evidence (rc $rc): $(cat "$T/o")"

# 11. the cron runs the action in holder mode on every box (SPL-2631): the
# action, not a local cursor, decides which box sweeps. A fake orc tree whose
# ./run logs its call; the state dir is empty, as on a box that never ran the
# back-fill. RED on the old cron: "no cursor" and ./run never called.
F="$T/fake/x-y-orc"
mkdir -p "$F/src/bash/scripts" "$F/lib/bash/funcs"
cp "$PROJ_ROOT/src/bash/scripts/issue-close-landed-cron.sh" "$F/src/bash/scripts/"
cp "$PROJ_ROOT/lib/bash/funcs/spl-desk-agents.func.sh" "$F/lib/bash/funcs/"
printf '#!/bin/sh\necho "run $* ENV=$ENV TENANT_ID=$TENANT_ID HOLDER=$ISSUE_CLOSE_HOLDER STATE=$ISSUE_CLOSE_STATE_DIR DRY_RUN=$DRY_RUN DESK=$DESK_AGENT@$DESK_BOX" >>"$CRON_LOG"\nexit "${FAKE_RC:-0}"\n' >"$F/run"
chmod +x "$F/run"
mkdir -p "$T/root11"
out="$(CRON_LOG="$T/cron.log" SPOOL_ROOT="$T/root11" ISSUE_CLOSE_STATE_DIR="$T/empty" bash "$F/src/bash/scripts/issue-close-landed-cron.sh")"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$T/cron.log" 2>/dev/null)" = "run -a do_spl_issue_close_landed ENV=prd TENANT_ID=t1 HOLDER=1 STATE=$T/empty DRY_RUN=0 DESK=c-684@box-rsp" ] &&
  pass "11. the cron runs do_spl_issue_close_landed in holder mode (ISSUE_CLOSE_HOLDER=1) on a box with no cursor too" ||
  fail "11. cron (rc $rc: $out // $(cat "$T/cron.log" 2>/dev/null))"

grep -qE '^issue-close-landed +\| 1-59/5 \* \* \* \* +\| src/bash/scripts/issue-close-landed-cron.sh ' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  pass "12. the box-crons manifest carries the 5-minute issue-close-landed row" || fail "12. no issue-close-landed row in box-crons.manifest"

# 13. SPL-2508: the move closes the issue's epic with it (SPL-1729: its last
# open issue), and a queued spawn ask's brief here names that epic: the epic
# is reopened (unarchive, wip, a comment naming the ask). CONTROL: the same
# move with the queued brief naming another epic leaves it closed.
git init -q --bare "$T/specs.git" && git init -q -b master "$T/specs"
mkdir -p "$T/specs/csi-spl-doc/specs/135-work-process" && echo '# Spec 135' >"$T/specs/csi-spl-doc/specs/135-work-process/spec.md"
git -C "$T/specs" add -A && git -C "$T/specs" -c user.name=t -c user.email=t@example.com commit -q -m s &&
  git -C "$T/specs" remote add origin "$T/specs.git" && git -C "$T/specs" push -q origin master 2>/dev/null
mkdir -p "$T/briefs"
printf 'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-31\n' >"$T/briefs/tokens-tab.md"
printf 'Spec: csi-spl-doc/specs/135-work-process\nEpic: SPL-99\n' >"$T/briefs/other-epic.md"
printf '#!/usr/bin/env bash\necho "{\\"queue\\":[{\\"ask_id\\":\\"43b0dd6b-0000-4000-8000-000000000001\\",\\"state\\":\\"queued\\",\\"placement\\":\\"agy:$QSLUG\\"}]}"\n' >"$T/queue"
chmod +x "$T/queue"
printf '{"env":"dev","result":{"next_cursor":"","issues":[%s]}}\n' "$(issue SPL-30 wip issue)" >"$T/list30.json"
S30=$(commit "fix(orc, SPL-30): the last open issue of epic SPL-31")
run DRY_RUN=0 LIST="$T/list30.json" ISSUE_CLOSE_QUEUE_CMD="$T/queue" QSLUG=tokens-tab SPAWN_PLACE_BRIEF_DIR="$T/briefs" LI_SPEC_REPO="$T/specs"; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-30)" = moved ] && grep -q '^hub unarchive SPL-31 ' "$T/calls.log" && grep -q '^hub update SPL-31 wip' "$T/calls.log" &&
  grep -q '^hub comment SPL-31 Reopened by do_spl_issue_close_landed: SPL-30 closed it' "$T/calls.log" && grep -q 'OK SPL-31 reopened: queued spawn asks 43b0dd6b' "$T/o" &&
  pass "13. a move that auto-closes an epic a queued brief names reopens the epic (unarchive, wip, comment naming ask 43b0dd6b)" ||
  fail "13. keep epic (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
S30B=$(commit "fix(orc, SPL-30): again, the brief names another epic")
run DRY_RUN=0 LIST="$T/list30.json" ISSUE_CLOSE_QUEUE_CMD="$T/queue" QSLUG=other-epic SPAWN_PLACE_BRIEF_DIR="$T/briefs" LI_SPEC_REPO="$T/specs"; rc=$?
[ "$rc" = 0 ] && grep -q "^hub update SPL-30 done" "$T/calls.log" && ! grep -q 'SPL-31' "$T/calls.log" &&
  grep -q 'INFO SPL-30 closed its epic SPL-31 (SPL-1729); no queued spawn brief here names it' "$T/o" &&
  pass "13. control: the same auto-close with no queued brief naming SPL-31 leaves it closed (no unarchive, no reopen)" ||
  fail "13. control (rc $rc, ${S30:0:7} ${S30B:0:7}): $(cat "$T/o") // $(cat "$T/calls.log")"

# 14. SPL-2631 (sat alone, row 03): the cursor and the ledger follow the
# dispatch holder through the box state store. Box A holds them and is not the
# holder: it only publishes them. Box B is the holder with an empty state dir:
# it adopts A's snapshot, closes what landed since, and publishes its own.
# RED on master: B has no cursor, so it closes nothing. The store is a dir;
# ls / get / put are stubbed the way gcloud storage prints and copies.
STORE="$T/store"; mkdir -p "$STORE" "$T/root/dispatch"
STORE_STUBS='spl_icl_store_ls() { echo "ls $1" >>"$STUB_LOG"; [ -d "$STORE/$1" ] || return 0; local c; for c in $(ls -1 "$STORE/$1"); do echo "gs://b/shared/$1$c/"; done; }
spl_icl_store_get() { echo "get $1" >>"$STUB_LOG"; mkdir -p "$2" && cp -r "$STORE/$1/." "$2/"; }
spl_icl_store_put() { echo "put $2/${1##*/}" >>"$STUB_LOG"; mkdir -p "$STORE/$2" && cp -r "$1" "$STORE/$2/"; }
'
hrun() {
  : >"$T/calls.log"
  SNIPPET="${STUBS}${STORE_STUBS}do_spl_issue_close_landed" in_orc APP_PATH="$R" LIST="$T/list40.json" TENANT_ID=t1 DESK_AGENT=c-684 \
    ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_WUI_URL=https://wui.example.com STORE="$STORE" SPOOL_ROOT="$T/root" \
    ISSUE_CLOSE_HOLDER=1 DRY_RUN=0 "$@" >"$T/o" 2>&1
}
echo "c-002@boxb 1792447777" >"$T/root/dispatch/lease"
ACUR="$(cat "$ST/cursor")"
hrun ISSUE_CLOSE_STATE_DIR="$ST" SPOOL_BOX_TAG=boxa; rc=$?
snapA="$(find "$STORE" -name cursor -path "*-$ACUR/cursor" | sed -n 1p)"
[ "$rc" = 0 ] && grep -q 'holder c-002@boxb is not on this box (boxa)' "$T/o" && ! grep -q '^hub\|^list' "$T/calls.log" &&
  [ -n "$snapA" ] && [ "$(cat "$snapA")" = "$ACUR" ] && cmp -s "${snapA%/cursor}/closed.tsv" "$ST/closed.tsv" &&
  pass "14a. a box that is not the holder sweeps nothing and publishes its cursor + ledger to the box state store" ||
  fail "14a. publish (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
hrun ISSUE_CLOSE_STATE_DIR="$ST" SPOOL_BOX_TAG=boxa; rc=$?
[ "$rc" = 0 ] && ! grep -q '^put' "$T/calls.log" && pass "14a. control: published once, the next tick puts nothing" || fail "14a. republish (rc $rc): $(cat "$T/calls.log")"

printf '{"env":"dev","result":{"next_cursor":"","issues":[%s]}}\n' "$(issue SPL-40 wip issue)" >"$T/list40.json"
S40=$(commit "fix(orc, SPL-40): landed while box A is off")
SB="$T/stateB"
hrun ISSUE_CLOSE_STATE_DIR="$SB" SPOOL_BOX_TAG=boxb; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-40)" = moved ] && grep -q '^hub update SPL-40 done' "$T/calls.log" && [ "$(grep -c '^hub update' "$T/calls.log")" = 1 ] &&
  [ "$(cat "$SB/cursor" 2>/dev/null)" = "$S40" ] && grep -qx "SPL-10	$S10	moved" "$SB/closed.tsv" && grep -qx "SPL-40	$S40	moved" "$SB/closed.tsv" &&
  grep -q "^put .*-$S40\$" "$T/calls.log" &&
  pass "14b. the holder box with no cursor adopts the store's cursor + ledger, closes only what landed since, and publishes its own" ||
  fail "14b. holder adopt (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log") // cursor $(cat "$SB/cursor" 2>/dev/null)"

rm -rf "$STORE"; mkdir -p "$STORE"
hrun ISSUE_CLOSE_STATE_DIR="$T/stateC" SPOOL_BOX_TAG=boxb; rc=$?
[ "$rc" -ne 0 ] && grep -q 'no cursor' "$T/o" && ! grep -q '^hub\|^put' "$T/calls.log" &&
  pass "14c. control: a holder box with no cursor and an empty store is refused, closes nothing" ||
  fail "14c. empty store (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 15. SPL-2688 fault 1: the cron's desk is THIS box's responder desk
# (SPOOL_RSP_BOX of the box config), never a fixed box-rsp a box may not seat.
# RED on the old cron: DESK=c-684@box-rsp on a box whose responder is sat-rsp.
mkdir -p "$T/root15"; printf 'SPOOL_BOX_TAG=sat\nSPOOL_RSP_BOX=sat-rsp\n' >"$T/root15/box.env"; : >"$T/cron.log"
out="$(CRON_LOG="$T/cron.log" SPOOL_ROOT="$T/root15" ISSUE_CLOSE_STATE_DIR="$T/s15" bash "$F/src/bash/scripts/issue-close-landed-cron.sh")"; rc=$?
[ "$rc" = 0 ] && grep -q ' DESK=c-684@sat-rsp$' "$T/cron.log" &&
  pass "15. the cron seats the closer on this box's responder desk (SPOOL_RSP_BOX=sat-rsp), not a fixed box-rsp" ||
  fail "15. desk (rc $rc: $out // $(cat "$T/cron.log"))"
: >"$T/cron.log"
out="$(CRON_LOG="$T/cron.log" SPOOL_ROOT="$T/root15" ISSUE_CLOSE_BOX=box-x ISSUE_CLOSE_STATE_DIR="$T/s15" bash "$F/src/bash/scripts/issue-close-landed-cron.sh")"; rc=$?
[ "$rc" = 0 ] && grep -q ' DESK=c-684@box-x$' "$T/cron.log" && pass "15. control: ISSUE_CLOSE_BOX still overrides it" || fail "15. override (rc $rc: $(cat "$T/cron.log"))"

# 16. SPL-2688 fault 2: a store error (an HTTP 403 as on prd) is a failed read
# or publish with its HTTP code, never "no snapshot yet". gcloud and the
# box-state put are stubbed to answer as the 403 did.
G403_STUBS='spl_box_state_gs_begin() { SPL_BOX_STATE_BUCKET=b SPL_BOX_STATE_RW_PREFIX=shared GCP_ACCOUNT=sa@example.com; }
gcloud() { echo "ls $*" >>"$STUB_LOG"; echo "ERROR: (gcloud.storage.ls) HTTPError 403: sa does not have storage.objects.list access" >&2; return 1; }
do_spl_box_state_put() { echo "put $PREFIX" >>"$STUB_LOG"; echo "ERROR: (gcloud.storage.cp) HTTPError 403: sa does not have storage.objects.get access"; return 1; }
'
g403() {
  : >"$T/calls.log"
  SNIPPET="${STUBS}${G403_STUBS}do_spl_issue_close_landed" in_orc APP_PATH="$R" LIST="$T/list40.json" TENANT_ID=t1 DESK_AGENT=c-684 \
    ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_WUI_URL=https://wui.example.com SPOOL_ROOT="$T/root" \
    ISSUE_CLOSE_HOLDER=1 DRY_RUN=0 "$@" >"$T/o" 2>&1
}
g403 ISSUE_CLOSE_STATE_DIR="$SB" SPOOL_BOX_TAG=boxb; rc=$?
[ "$rc" = 0 ] && grep -q 'WARN issue-close-landed: store read failed (HTTP 403)' "$T/o" && ! grep -q 'no snapshot yet' "$T/o" &&
  grep -q '^ls ' "$T/calls.log" &&
  pass "16. a 403 on the store read logs 'store read failed (HTTP 403)', never 'no snapshot yet'; the holder goes on with its cursor" ||
  fail "16. read 403 (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
mkdir -p "$T/state16"; cp "$SB/cursor" "$SB/closed.tsv" "$T/state16/"
g403 ISSUE_CLOSE_STATE_DIR="$T/state16" SPOOL_BOX_TAG=boxa; rc=$?
[ "$rc" = 0 ] && grep -q 'WARN issue-close-landed: store publish failed (HTTP 403)' "$T/o" && [ ! -e "$T/state16/published" ] &&
  pass "16. a 403 on the publish logs 'store publish failed (HTTP 403)' and leaves it unpublished for the next tick" ||
  fail "16. put 403 (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
[ "$(SNIPPET='spl_icl_http_code "AccessDeniedException: 403 denied"; spl_icl_http_code "network is unreachable"' in_orc 2>&1 | tr '\n' ' ')" = "403 unknown " ] &&
  pass "16. the HTTP code is read from either gcloud form; none printed = unknown" || fail "16. http code parse"

# 17. SPL-2688 fault 3: after ISSUE_CLOSE_ALERT_AFTER (default 6) red ticks in
# a row ONE blocker goes to the orchestrator (task dispatch-issue-closer), again
# at most once an hour while still red; a green tick resets the count.
# RED on the old cron: a red tick sent nothing, for hours.
printf '#!/bin/sh\necho "$*" >>"$SEND_LOG"\n' >"$T/send"
mkdir -p "$T/root17/dispatch"; echo "c-002@sat 1792478752" >"$T/root17/dispatch/lease"; printf 'SPOOL_BOX_TAG=sat\n' >"$T/root17/box.env"
tick17() { CRON_LOG="$T/cron.log" SEND_LOG="$T/send.log" SPOOL_ROOT="$T/root17" ISSUE_CLOSE_SEND="$T/send" ISSUE_CLOSE_STATE_DIR="$T/s17" "$@" \
  bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >>"$T/o17" 2>&1; }
: >"$T/send.log"; sends() { grep -c . "$T/send.log"; }
for _ in 1 2 3 4 5; do tick17 env FAKE_RC=1; done; s5="$(sends)"
tick17 env FAKE_RC=1; rc6=$?; s6="$(sends)"
tick17 env FAKE_RC=1; s7="$(sends)"
[ "$s5" = 0 ] && [ "$rc6" = 1 ] && [ "$s6" = 1 ] && [ "$s7" = 1 ] &&
  grep -q -- '--from c-002 --to orchestrator --kind note --ask blocker --task dispatch-issue-closer --body ISSUE CLOSER RED on box sat: the last 6 ticks' "$T/send.log" &&
  pass "17. the 6th red tick in a row sends ONE blocker to the orchestrator (dispatch-issue-closer), the 7th none" ||
  fail "17. alert (sends after 5/6/7: $s5/$s6/$s7, rc6 $rc6): $(cat "$T/send.log") // $(tail -n 5 "$T/o17")"
echo $(( $(date -u +%s) - 3601 )) >"$T/s17/red.alerted"
tick17 env FAKE_RC=1; s8="$(sends)"
tick17 env FAKE_RC=0; rcg=$?
tick17 env FAKE_RC=1; s9="$(sends)"
[ "$s8" = 2 ] && [ "$rcg" = 0 ] && [ "$s9" = 2 ] && [ "$(cat "$T/s17/red.count")" = 1 ] && [ ! -e "$T/s17/red.alerted" ] &&
  pass "17. still red an hour later: one more blocker; a green tick resets the count (the next red is 1 of 6, no send)" ||
  fail "17. repeat/reset (sends $s8/$s9, rc green $rcg, count $(cat "$T/s17/red.count" 2>/dev/null))"
: >"$T/send.log"; rm -rf "$T/s17"
for _ in 1 2; do tick17 env FAKE_RC=1 ISSUE_CLOSE_ALERT_AFTER=2 ISSUE_CLOSE_ALERT_FROM=c-009; done
grep -q -- '--from c-009 --to orchestrator .*the last 2 ticks' "$T/send.log" &&
  pass "17. control: ISSUE_CLOSE_ALERT_AFTER and ISSUE_CLOSE_ALERT_FROM set the count and the sender" || fail "17. knobs: $(cat "$T/send.log")"

# 18. A workspace (owner HUM-10 msgs ca8a036d, dbead7a1): its repo's trunk
# closes its own issues, the comment names the repo, sha and live url.
WR="$T/ws"; WO="$T/ws-origin.git"
wg() { git -C "$WR" -c user.name=t -c user.email=t@example.com "$@"; }
git init -q --bare "$WO" && git init -q -b master "$WR" && wg commit -q --allow-empty -m base &&
  wg commit -q --allow-empty -m "feat(wui, ACME-4): before the window" && wg commit -q --allow-empty -m "fix(wui, ACME-3): before the map row" &&
  wg remote add origin "$WO" && wg push -q origin master 2>/dev/null
printf 'acme\tdev\tacme-site\t%s\t-\thttps://site.example.com\tc-900\tbox-a\n' "$WR" >"$T/ws-map.tsv"
{ printf '{"env":"dev","result":{"next_cursor":"","issues":['; issue ACME-2 wip issue; printf ,; issue ACME-3 wip issue; printf ,; issue ACME-4 wip issue; printf ']}}\n'; } >"$T/ws-list.json"
WS_STUBS='spl_issue_list_fetch() { echo "list $TENANT_ID $*" >>"$STUB_LOG"; cat "$LIST"; }'
wsrun() {
  : >"$T/calls.log"
  SNIPPET="${STUBS}${WS_STUBS}
do_spl_issue_close_landed" in_orc SPOOL_DESK_BOX=box-a APP_PATH="$R" LIST="$T/ws-list.json" TENANT_ID= DESK_AGENT= DESK_BOX= ENV= \
    SPOOL_WORKSPACE_REPOS_MAP="$T/ws-map.tsv" ISSUE_CLOSE_STATE_DIR="$T/ws-state" "$@" >"$T/o" 2>&1
}
# Red case (SPL-3528): a key cited at the trunk head before the first
# run is closed by that first run; a commit past the window is not read.
wsrun ISSUE_CLOSE_WORKSPACE=acme ISSUE_CLOSE_WS_FIRST_N=1 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$T/ws-state/cursor")" = "$(wg rev-parse HEAD)" ] && grep -q 'no cursor yet, it reads the last 1 trunk commits' "$T/o" &&
  [ "$(row ACME-3)" = moved ] && grep -q '^hub update ACME-3 done' "$T/calls.log" && [ -z "$(row ACME-4)" ] &&
  pass "18. workspace, first run: it reads the last N trunk commits, the head's key ACME-3 is closed, ACME-4 past the window is not read" ||
  fail "18. ws first run (rc $rc): $(cat "$T/o")"
wsrun ISSUE_CLOSE_WORKSPACE=acme ISSUE_CLOSE_STATE_DIR="$T/ws-state-all"; rc=$?
[ "$rc" = 0 ] && [ "$(row ACME-3)" = would-move ] && [ "$(row ACME-4)" = would-move ] && [ ! -e "$T/ws-state-all/cursor" ] &&
  pass "18. workspace, first run, a trunk shorter than the default 50: every commit is read (dry run, no cursor)" ||
  fail "18. ws first run all (rc $rc): $(cat "$T/o")"
wsrun ISSUE_CLOSE_WORKSPACE=acme ISSUE_CLOSE_WS_FIRST_N=x ISSUE_CLOSE_STATE_DIR="$T/ws-state-bad"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'ISSUE_CLOSE_WS_FIRST_N must be a count' "$T/o" && ! grep -q '^hub' "$T/calls.log" &&
  pass "18. a bad ISSUE_CLOSE_WS_FIRST_N: refused, no hub call" || fail "18. ws bad N (rc $rc): $(cat "$T/o")"
echo x >"$WR/page.html"; wg add page.html && wg commit -q -m "feat(wui, ACME-2): the page" && WS2=$(wg rev-parse HEAD) && wg push -q origin master 2>/dev/null
wsrun ISSUE_CLOSE_WORKSPACE=acme DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(row ACME-2)" = moved ] && [ -z "$(row ACME-4)" ] && grep -q '^list acme ' "$T/calls.log" &&
  grep -q "^hub comment ACME-2 Landed on acme-site master" "$T/calls.log" && grep -q "acme-site ${WS2:0:12}" "$T/calls.log" &&
  grep -q 'Live: https://site.example.com' "$T/calls.log" && ! grep -q '/releases/' "$T/calls.log" && grep -q '^hub update ACME-2 done' "$T/calls.log" &&
  pass "18. a landing on the workspace trunk (fetched) moves its issue in that workspace, the comment names repo, sha and live url" ||
  fail "18. ws move (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
wsrun TENANT_ID=acme DESK_AGENT=c-900 ENV=dev ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_SINCE=all ISSUE_CLOSE_WUI_URL=https://wui.example.com ISSUE_CLOSE_STATE_DIR="$T/ws-ctl"; rc=$?
[ "$rc" = 0 ] && [ -z "$(row ACME-2)" ] &&
  pass "18. control: without ISSUE_CLOSE_WORKSPACE the closer reads csi-spl's trunk and ACME-2 is never named" || fail "18. ws control (rc $rc): $(cat "$T/o")"
wsrun ISSUE_CLOSE_WORKSPACE=zed DRY_RUN=0; rc=$?
[ "$rc" -ne 0 ] && grep -q 'ISSUE_CLOSE_WORKSPACE=zed has no row in the box map' "$T/o" && ! grep -q '^hub' "$T/calls.log" &&
  pass "18. a workspace with no map row: refused, no hub call" || fail "18. ws no row (rc $rc): $(cat "$T/o")"
mkdir -p "$F/src/bash/features/spawn-agents/lib" "$T/root18"
cp "$PROJ_ROOT/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh" "$F/src/bash/features/spawn-agents/lib/"
cp "$T/ws-map.tsv" "$T/root18/workspace-repos.tsv"
printf 'zed\tdev\tzed-site\t%s/absent\t-\thttps://z.example.com\tc-901\tbox-a\n' "$T" >>"$T/root18/workspace-repos.tsv"
printf '#!/bin/sh\necho "ws $ISSUE_CLOSE_WORKSPACE" >>"$CRON_LOG"\n' >"$T/ws-run"; chmod +x "$T/ws-run"
: >"$T/cron.log"
CRON_LOG="$T/cron.log" SPOOL_ROOT="$T/root18" ISSUE_CLOSE_STATE_DIR="$T/s18" ISSUE_CLOSE_WS_RUN="$T/ws-run" \
  bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >"$T/o18" 2>&1; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^run ' "$T/cron.log")" = 1 ] && [ "$(grep '^ws ' "$T/cron.log")" = "ws acme" ] &&
  pass "18. the cron then runs each map workspace whose clone is on this box (acme), not one whose clone is absent (zed)" ||
  fail "18. ws cron (rc $rc): $(cat "$T/cron.log") // $(cat "$T/o18")"

# 19. Red case (SPL-3831): the map's desk is a role seat (c-001) and a vendor
# switch moved the seat to g-001 (role-seat-switch.sh, SPL-1685); the desk
# announces g-001 only, so the hub refused every tick acting as c-001.
printf 'acme\tdev\tacme-site\t%s\t-\thttps://site.example.com\tc-001\tbox-a\n' "$WR" >"$T/ws-map19.tsv"
printf 'LEASE_ORCH=g-001\n' >"$T/lease19.conf"
WS19_STUBS='spl_issue_list_fetch() { echo "list $TENANT_ID as $DESK_AGENT@$DESK_BOX" >>"$STUB_LOG"; cat "$LIST"; }'
ws19() { : >"$T/calls.log"; SNIPPET="${STUBS}${WS19_STUBS}
do_spl_issue_close_landed" in_orc SPOOL_DESK_BOX=box-a APP_PATH="$R" LIST="$T/ws-list.json" TENANT_ID= DESK_AGENT= DESK_BOX= ENV= LEASE_ORCH= \
  SPOOL_WORKSPACE_REPOS_MAP="$T/ws-map19.tsv" LEASE_CONF="$T/lease19.conf" ISSUE_CLOSE_STATE_DIR="$T/ws-state19" "$@" >"$T/o" 2>&1; }
ws19 ISSUE_CLOSE_WORKSPACE=acme; rc=$?
[ "$rc" = 0 ] && grep -q '^list acme as g-001@box-a$' "$T/calls.log" &&
  pass "19. a map desk that is a role seat acts as the seat's live id (c-001 switched to g-001)" ||
  fail "19. ws role seat (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
ws19 ISSUE_CLOSE_WORKSPACE=acme DESK_AGENT=c-001; rc=$?
[ "$rc" = 0 ] && grep -q '^list acme as c-001@box-a$' "$T/calls.log" &&
  pass "19. control: a DESK_AGENT the caller sets is used as given" || fail "19. ws caller desk (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 19b. Red case (SPL-5093): a map row whose desk is on another box failed the
# whole tick here (6 ticks rc=1, "FATAL no desk for"): one WARN, no hub call, rc 0.
ws5093() { : >"$T/calls.log"; SNIPPET="${STUBS}${WS_STUBS}
do_spl_issue_close_landed" in_orc SPOOL_DESK_BOX=box-a APP_PATH="$R" LIST="$T/ws-list.json" TENANT_ID= DESK_AGENT= DESK_BOX= ENV= \
    SPOOL_WORKSPACE_REPOS_MAP="$T/ws-map.tsv" ISSUE_CLOSE_STATE_DIR="$T/ws-state5093" ISSUE_CLOSE_WORKSPACE=acme DRY_RUN=0 "$@" >"$T/o" 2>&1; }
ws5093 SPOOL_DESK_BOX=box-other; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c 'its desk is on box box-a, not here' "$T/o")" = 1 ] && ! grep -q '^hub\|^list' "$T/calls.log" && ! grep -q FATAL "$T/o" &&
  pass "19b. a workspace whose desk is on another box: one WARN, no hub call, the tick stays green" ||
  fail "19b. desk elsewhere (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
ws5093 SPOOL_DESK_BOX=box-a; rc=$?
grep -q '^list acme' "$T/calls.log" && ! grep -q 'not here' "$T/o" &&
  pass "19b. control: the desk's own box still reads the workspace" || fail "19b. control (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 20. Red case (SPL-3865): the orch lease moved to another box; the role seat
# c-001 is still seated on this box's desk, but the hub ties it to the other
# box and refused every workspace tick here "c-001 is not an agent announced
# by <box>". The desk's roster cache says what this box announces.
printf 'LEASE_ORCH=c-001\n' >"$T/lease20.conf"
DK="$T/state/dev/desk/acme/box-a/spool"; mkdir -p "$DK/.hub" "$DK/c-001" "$DK/c-684"
printf '{"box-a":["c-684"],"box-b":["c-001"]}' >"$DK/.hub/roster.json"
ws20() { : >"$T/calls.log"; SNIPPET="${STUBS}${WS19_STUBS}
do_spl_issue_close_landed" in_orc SPOOL_DESK_BOX=box-a APP_PATH="$R" LIST="$T/ws-list.json" TENANT_ID= DESK_AGENT= DESK_BOX= ENV= LEASE_ORCH= \
  SPOOL_WORKSPACE_REPOS_MAP="$T/ws-map19.tsv" LEASE_CONF="$T/lease20.conf" ISSUE_CLOSE_STATE_DIR="$T/ws-state20" "$@" >"$T/o" 2>&1; }
ws20 ISSUE_CLOSE_WORKSPACE=acme; rc=$?
[ "$rc" = 0 ] && grep -q '^list acme as c-684@box-a$' "$T/calls.log" && grep -q 'c-001 is not in the announce of box-a' "$T/o" &&
  pass "20. a map desk the box does not announce (c-001 moved away) acts as a seated id the box announces (c-684)" ||
  fail "20. ws unannounced desk (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
printf '{"box-a":["c-001","c-684"]}' >"$DK/.hub/roster.json"
ws20 ISSUE_CLOSE_WORKSPACE=acme; rc=$?
[ "$rc" = 0 ] && grep -q '^list acme as c-001@box-a$' "$T/calls.log" &&
  pass "20. control: the map desk this box announces is kept" || fail "20. ws announced desk (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
printf '{"box-a":["c-999"],"box-b":["c-001"]}' >"$DK/.hub/roster.json"
ws20 ISSUE_CLOSE_WORKSPACE=acme; rc=$?
[ "$rc" -ne 0 ] && grep -q 'box-a announces no seated desk agent' "$T/o" && ! grep -q '^list' "$T/calls.log" &&
  pass "20. no seated id announced by this box: refused before any hub call" || fail "20. ws none announced (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
rm -f "$DK/.hub/roster.json"
ws20 ISSUE_CLOSE_WORKSPACE=acme; rc=$?
[ "$rc" = 0 ] && grep -q '^list acme as c-001@box-a$' "$T/calls.log" &&
  pass "20. no roster cache: the map desk is used as before (the hub call says)" || fail "20. ws no cache (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 21. Red case (SPL-3984): the dispatch holder sits on ANOTHER box (c-002@box-b,
# the cron runs on box-a); the relay refuses a sender this box does not announce
# (spool-send exit 13, nothing sent), so the alert was never sent: 22 red ticks
# on box-a, 2026-10-27. The cron then tries the lease's role seats, and the relay
# (SPL-3865) says which one this box announces. The fake send stands in for the
# relay: it accepts only the ids in ANNOUNCED.
printf '#!/bin/sh\necho "try $*" >>"$SEND_LOG"\ncase " $ANNOUNCED " in *" $2 "*) echo "sent $2" >>"$SEND_LOG"; exit 0 ;; esac\necho "spool-fleet-relay: $2 is neither seated on box-a in t1 (prd) and announced by it, nor in registry.tsv. Nothing was sent." >&2\nexit 13\n' >"$T/send21"
mkdir -p "$T/root21/dispatch"; echo "c-002@box-b 1793180480" >"$T/root21/dispatch/lease"; echo "c-001@box-b 1793180475" >"$T/root21/dispatch/lease.orch"
printf 'LEASE_ORCH=c-001\nLEASE_FAILOVER=c-003\nLEASE_MASTER=g-002\n' >"$T/root21/dispatch/lease.conf"; printf 'SPOOL_BOX_TAG=box-a\n' >"$T/root21/box.env"
tick21() { rm -rf "$T/s21"; : >"$T/send.log"; CRON_LOG="$T/cron.log" SEND_LOG="$T/send.log" SPOOL_ROOT="$T/root21" ISSUE_CLOSE_SEND="$T/send21" \
  ISSUE_CLOSE_STATE_DIR="$T/s21" FAKE_RC=1 ISSUE_CLOSE_ALERT_AFTER=1 "$@" bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >"$T/o21" 2>&1; }
tick21 env ANNOUNCED="c-003 g-002"
[ "$(grep '^try ' "$T/send.log" | awk '{print $3}' | tr '\n' ' ')" = "c-002 c-001 c-003 " ] && [ "$(grep '^sent ' "$T/send.log")" = "sent c-003" ] &&
  grep -q -- '^try --from c-003 --to orchestrator --kind note --ask blocker --task dispatch-issue-closer --body ISSUE CLOSER RED on box box-a' "$T/send.log" &&
  grep -q 'INFO told the orchestrator: 1 red ticks in a row (as c-003)' "$T/o21" && [ -s "$T/s21/red.alerted" ] &&
  pass "21. the holder c-002@box-b is not announced here: the alert goes as the first lease role seat this box announces (c-003)" ||
  fail "21. unannounced holder: $(cat "$T/send.log") // $(cat "$T/o21")"
tick21 env ANNOUNCED="c-002"
[ "$(grep -c '^try ' "$T/send.log")" = 1 ] && [ "$(grep '^sent ' "$T/send.log")" = "sent c-002" ] &&
  pass "21. control: a holder this box announces sends it, nothing else is tried" || fail "21. announced holder: $(cat "$T/send.log")"
tick21 env ANNOUNCED=""
[ "$(grep -c '^sent ' "$T/send.log")" = 0 ] && [ ! -e "$T/s21/red.alerted" ] && [ "$(grep -c 'WARN' "$T/o21")" = 1 ] &&
  grep -q "WARN 1 red ticks in a row and no id this box announces could send the blocker to the orchestrator (tried c-002 c-001 c-003 g-002): spool-fleet-relay: g-002 is neither seated" "$T/o21" &&
  pass "21. this box announces none of them: ONE clear WARN naming the ids tried and the relay's reason, nothing sent" ||
  fail "21. none announced: $(cat "$T/send.log") // $(cat "$T/o21")"

# 22. Spec 169 row T7g (W4; owner Q2 = A, msg 333aea7b): a channel move took
# SPL-40 and SPL-41 to the workspace acme as ACME-7 and ACME-8. For the 30
# days of its redirect a commit citing the old key closes the new one, in acme
# (the new issue is younger than the commit: no reused-key skip); after that an
# old key closes nothing. A map or a <DST> list that was not read never makes
# a no-op on a guess: the key is retried, nothing goes to the ledger, the
# cursor stays. RED on the old closer: SPL-40 was a no-op, ledgered, so the
# moved issue was never closed.
HEAD22=$(g rev-parse HEAD)
S40=$(commit "fix(orc, SPL-40): a fix for an issue a channel move took")
S41=$(commit "fix(orc, SPL-41): a fix for an issue moved more than 30 days ago")
S42=$(commit "fix(orc, SPL-42): no map row: done here")
cat >"$T/moved.json" <<'EOF22'
{"env":"dev","result":{"moved":[
 {"old_key":"SPL-40","dst":"acme","new_key":"ACME-7","expires_at":"2099-01-01T00:00:00Z","live":true},
 {"old_key":"SPL-41","dst":"acme","new_key":"ACME-8","expires_at":"2020-01-01T00:00:00Z","live":false}]}}
EOF22
printf '{"env":"dev","result":{"next_cursor":"","issues":[%s,%s]}}\n' "$(issue ACME-7 wip issue 2099-01-01T00:00:00Z)" "$(issue ACME-8 todo issue)" >"$T/acme.json"
run22() { rm -rf "$T/s22"; run ISSUE_CLOSE_SINCE="$HEAD22" ISSUE_CLOSE_STATE_DIR="$T/s22" DRY_RUN=0 MOVED="$T/moved.json" DST_LIST="$T/acme.json" "$@"; }
run22; rc=$?
[ "$rc" = 0 ] && [ "$(row ACME-7)" = moved ] && grep -q "^ACME-7	moved	$S40	.*(moved from SPL-40)" "$T/o" &&
  grep -q '^in-tenant acme comment ACME-7' "$T/calls.log" && grep -q '^in-tenant acme update ACME-7' "$T/calls.log" &&
  grep -qx "ACME-7	$S40	moved" "$T/s22/closed.tsv" && [ "$(grep -c '^dst-list acme' "$T/calls.log")" = 1 ] &&
  [ "$(cat "$T/s22/cursor")" = "$S42" ] &&
  pass "22. a live redirect: the old key SPL-40 closes ACME-7 in acme (the desk acts there), ledgered under the new key" ||
  fail "22. live map (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
[ "$(row SPL-41)" = noop ] && grep -q '^SPL-41	noop	.*redirect expired 2020-01-01T00:00:00Z: an old key closes nothing' "$T/o" &&
  ! grep -q 'ACME-8' "$T/calls.log" && grep -qx "SPL-41	$S41	noop" "$T/s22/closed.tsv" && [ "$(row SPL-42)" = noop ] &&
  pass "22. an expired redirect: the old key SPL-41 closes nothing (ACME-8 is open in acme and stays so); a key no row maps is the old no-op" ||
  fail "22. expired map (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run22 MOVED_FAIL=1; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-40)" = failed ] && [ "$(row SPL-41)" = failed ] && [ "$(row SPL-42)" = failed ] &&
  grep -q '^SPL-40	failed	.*map was not read' "$T/o" && ! grep -q '^hub\|^in-tenant\|^dst-list' "$T/calls.log" &&
  [ ! -s "$T/s22/closed.tsv" ] && [ ! -e "$T/s22/cursor" ] &&
  pass "22. the map was not read: every key not open here is retried, none a no-op on a guess, no ledger row, the cursor stays" ||
  fail "22. map not read (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run22 DST_LIST_FAIL=1; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-40)" = failed ] && grep -q '^SPL-40	failed	.*the open list of acme was not read' "$T/o" &&
  [ "$(row SPL-41)" = noop ] && ! grep -q '^in-tenant acme' "$T/calls.log" && ! grep -q '^SPL-40\|^ACME-7' "$T/s22/closed.tsv" && [ ! -e "$T/s22/cursor" ] &&
  pass "22. the <DST> list was not read: the live key is retried (cursor stays), the expired one is still a no-op" ||
  fail "22. dst list not read (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# W1 (R7 c-084): the ledger is read under the OLD key too. SPL-40 was closed
# by S40 in t1 before the move; the owner reopened it and the move took it to
# ACME-7: S40 does not close ACME-7. RED on 16c884232: ACME-7 close S40.
rm -rf "$T/s22"; mkdir -p "$T/s22"; printf 'SPL-40\t%s\tmoved\n' "$S40" >"$T/s22/closed.tsv"
run ISSUE_CLOSE_SINCE="$HEAD22" ISSUE_CLOSE_STATE_DIR="$T/s22" DRY_RUN=0 MOVED="$T/moved.json" DST_LIST="$T/acme.json"; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-40)" = skip ] && grep -q '^SPL-40	skip	.*moved to ACME-7 in acme: every commit naming SPL-40 acted once already' "$T/o" &&
  [ -z "$(row ACME-7)" ] && ! grep -q 'ACME-7' "$T/calls.log" && ! grep -q '^ACME-7' "$T/s22/closed.tsv" &&
  pass "22. a commit that acted on the old key SPL-40 before the move does not close ACME-7 (reopened by hand: stays open)" ||
  fail "22. old-key ledger (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
# N2 (R7 c-084): ACME-7 is not open in acme (done, diss or moved on by a
# second move): a no-op that says so, not "already done or diss".
printf '{"env":"dev","result":{"next_cursor":"","issues":[%s]}}\n' "$(issue ACME-8 todo issue)" >"$T/acme2.json"
run22 DST_LIST="$T/acme2.json"; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-40)" = noop ] && grep -q '^SPL-40	noop	.*moved to ACME-7 in acme, not open there: done, diss or moved on (a second move is not followed)' "$T/o" &&
  ! grep -q '^in-tenant acme' "$T/calls.log" && grep -qx "SPL-40	$S40	noop" "$T/s22/closed.tsv" &&
  pass "22. the new key is not open in acme: a no-op naming the move, nothing called there" ||
  fail "22. new key not open (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 23. Red case (SPL-5547): t1 green, the workspace acme red on every tick; the
# alarm said "(prd t1)" and "The FATAL lines are in the closer's cron log",
# which held none: the workspace run's STOP said rc=1 and no reason. Now the
# alarm names the run that failed and its STOP line carries the run's error.
printf '#!/bin/sh\necho "ws noise for $ISSUE_CLOSE_WORKSPACE"\necho "ERROR: hub refused $ISSUE_CLOSE_WORKSPACE: 403" >&2\necho "trailing line"\nexit 1\n' >"$T/ws-run23"
printf '#!/bin/sh\necho "only line of $ISSUE_CLOSE_WORKSPACE"\nexit 1\n' >"$T/ws-run23b"
chmod +x "$T/ws-run23" "$T/ws-run23b"
tick23() { rm -rf "$T/s23"; : >"$T/send.log"; CRON_LOG="$T/cron.log" SEND_LOG="$T/send.log" SPOOL_ROOT="$T/root18" ISSUE_CLOSE_SEND="$T/send" \
  ISSUE_CLOSE_STATE_DIR="$T/s23" ISSUE_CLOSE_ALERT_AFTER=1 ISSUE_CLOSE_ALERT_FROM=c-009 "$@" \
  bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >"$T/o23" 2>&1; }
tick23 env FAKE_RC=0 ISSUE_CLOSE_WS_RUN="$T/ws-run23"; rc=$?
[ "$rc" = 1 ] && grep -q -- '--body ISSUE CLOSER RED on box .*the runs that failed: workspace acme 1/1\.' "$T/send.log" &&
  ! grep -q 't1' "$T/send.log" && ! grep -q 'The FATAL lines are in' "$T/send.log" &&
  grep -q ' STOP issue-close-landed rc=0$' "$T/o23" &&
  pass "23. t1 green, the workspace acme red: the alarm names workspace acme (1/1), not t1, and claims no FATAL lines" ||
  fail "23. alarm names the run (rc $rc): $(cat "$T/send.log") // $(cat "$T/o23")"
grep -q ' STOP issue-close-landed workspace acme rc=1 why: ERROR: hub refused acme: 403$' "$T/o23" && grep -q '^trailing line$' "$T/o23" &&
  pass "23. a red workspace run's STOP line carries its error line (the last ERROR/FATAL), its output stays in the log" ||
  fail "23. why on STOP: $(cat "$T/o23")"
tick23 env FAKE_RC=0 ISSUE_CLOSE_WS_RUN="$T/ws-run23b"; rc=$?
grep -q ' STOP issue-close-landed workspace acme rc=1 why: only line of acme$' "$T/o23" &&
  pass "23. no ERROR/FATAL line: the STOP carries the run's last output line" || fail "23. why fallback (rc $rc): $(cat "$T/o23")"
rm -rf "$T/s23"; : >"$T/send.log"
for r in 1 0; do CRON_LOG="$T/cron.log" SEND_LOG="$T/send.log" SPOOL_ROOT="$T/root18" ISSUE_CLOSE_SEND="$T/send" ISSUE_CLOSE_STATE_DIR="$T/s23" \
  ISSUE_CLOSE_ALERT_AFTER=2 ISSUE_CLOSE_ALERT_FROM=c-009 FAKE_RC=$r ISSUE_CLOSE_WS_RUN="$T/ws-run23" \
  bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >"$T/o23" 2>&1; done
grep -q 'the last 2 ticks of do_spl_issue_close_landed were red; the runs that failed: prd t1 1/2, workspace acme 2/2\.' "$T/send.log" &&
  grep -q ' STOP issue-close-landed rc=0$' "$T/o23" &&
  pass "23. control: over the streak the alarm counts each failed run (prd t1 1/2, workspace acme 2/2)" || fail "23. tally: $(cat "$T/send.log") // $(cat "$T/o23")"

# 24. SPL-5783: a979d45d8 put "Closes: SPL-4991" and "Closes: SPL-4992" in a
# paragraph above its Lay-/Tech- trailer block. git reads trailers in the last
# paragraph only, so both stayed open for 6 days. A "Closes: <keys>" line counts
# in any paragraph of trailer lines alone; one in prose, or with words after
# the keys, still does not.
R24="$T/repo24"; mkdir -p "$R24"
g24() { git -C "$R24" -c user.name=t -c user.email=t@example.com "$@"; }
g24 init -q -b master; echo 0 >"$R24/f"; g24 add f; g24 commit -q -m "chore: base"
B24=$(g24 rev-parse HEAD)
echo 1 >>"$R24/f"; g24 add f
g24 commit -q -m "fix(hub, SPL-50): an archived topic refuses changes

Prose first.

Closes: SPL-51
Closes: SPL-52, SPL-53

Not a trailer paragraph:
Closes: SPL-54

Closes: SPL-55 is the word the gate reads

Closes: SPL-56
  continued, so not keys only

Lay-What: a lay line
Tech-Why: a tech line"
S24=$(g24 rev-parse HEAD)
printf '{"result":{"issues":[%s]}}\n' "$(for k in 50 51 52 53 54 55 56; do printf '%s{"key":"SPL-%s","status":"eval","kind":"issue","created_at":"2000-01-01T00:00:00Z"}' "${c24:-}" "$k"; c24=,; done)" >"$T/list24.json"
keys24="$(python3 "$TEST_DIR/../scripts/issue-close-landed.py" --keys "$R24" "$S24" | tr '\n' ' ')"
[ "$keys24" = "SPL-50 SPL-51 SPL-52 SPL-53 " ] &&
  pass "24. --keys: the Closes: block above the Lay-/Tech- block closes SPL-51..53 (4 keys); a Closes: line in prose (SPL-54) or with words after the key (SPL-55), or one a line continues (SPL-56) does not" ||
  fail "24. --keys got '$keys24' want 'SPL-50 SPL-51 SPL-52 SPL-53 '"
python3 "$TEST_DIR/../scripts/issue-close-landed.py" "$T/list24.json" "$R24" "$B24..$S24" "$T/ledger24.tsv" >"$T/o24"
v24="$(awk -F'\t' '$2 == "close" { print $1 }' "$T/o24" | sort | tr '\n' ' ')"
[ "$v24" = "SPL-50 SPL-51 SPL-52 SPL-53 " ] && [ "$(wc -l <"$T/o24")" = 4 ] &&
  pass "24. the sweep plans a close for the same 4 keys and no other row" || fail "24. plan got '$v24': $(cat "$T/o24")"

# 25. SPL-6828: a red run's STOP `why:` quoted the ./run wrapper's closing FATAL
# ("Command '<action>' failed at line N with status M."), never the cause a few
# lines above it (a box outage, 2026-11-29: every red STOP said "failed at line 185"
# while hub unreachable / git fetch failed sat above). run_why now drops the
# wrapper's two closing lines (run.sh error_handler: `ERROR Action failed with
# status N`, then the FATAL), then takes the FIRST FATAL, else the first ERROR,
# else the last non-blank line. The red control is the parent's run_why
# (fe485ca7c, last FATAL/ERROR line), kept below as a copy.
WRAP25="ERROR Action failed with status 1
FATAL Command 'do_spl_issue_close_landed' failed at line 185 with status 1."
old_run_why25() {
  local w
  w="$(grep -E 'FATAL|ERROR' "$1" 2>/dev/null | tail -n 1)"
  [ -n "$w" ] || w="$(grep -v '^[[:space:]]*$' "$1" 2>/dev/null | tail -n 1)"
  printf '%s\n' "${w:-the run printed nothing}" | cut -c1-400
}
eval "$(sed -n '/^run_why() {$/,/^}$/p' "$F/src/bash/scripts/issue-close-landed-cron.sh")"
printf '%s\n' 'INFO gcloud project=x' 'FATAL spool issue list as c-001: spool: hub unreachable: lookup the-hub-host: i/o timeout' "$WRAP25" >"$T/w25a"
printf '%s\n' 'FATAL git fetch origin/master failed' 'FATAL second, a fallout of the first' "$WRAP25" 'tail noise' >"$T/w25b"
printf '%s\n' 'INFO start' 'ERROR: hub refused acme: 403' 'ERROR: a later error' "$WRAP25" >"$T/w25c"
printf '%s\n' 'INFO start' 'last real line' '' "$WRAP25" >"$T/w25d"
printf '%s\n' "$WRAP25" >"$T/w25e"
{ printf 'FATAL '; head -c 600 /dev/zero | tr '\0' x; echo; echo "$WRAP25"; } >"$T/w25f"
check25() { # $1 = the run_why function name; 0 only when every case holds
  local f=0 got
  [ "$("$1" "$T/w25a")" = 'FATAL spool issue list as c-001: spool: hub unreachable: lookup the-hub-host: i/o timeout' ] || f=1
  [ "$("$1" "$T/w25b")" = 'FATAL git fetch origin/master failed' ] || f=1
  [ "$("$1" "$T/w25c")" = 'ERROR: hub refused acme: 403' ] || f=1
  [ "$("$1" "$T/w25d")" = 'last real line' ] || f=1
  [ "$("$1" "$T/w25e")" = 'the run printed nothing' ] || f=1
  got="$("$1" "$T/w25f")"; [ "${#got}" = 400 ] || f=1
  return "$f"
}
check25 run_why; rcn=$?
check25 old_run_why25; rco=$?
[ "$rcn" = 0 ] && [ "$rco" = 1 ] &&
  pass "25. run_why skips the ./run wrapper's lines: the first FATAL (cause), else the first ERROR, else the last line, else the nothing note, cut at 400; red control: the parent's run_why fails the same cases (new rc $rcn, parent rc $rco)" ||
  fail "25. run_why (new rc $rcn want 0, parent rc $rco want 1)"
printf '#!/bin/sh\necho "INFO noise"\necho "FATAL hub unreachable for $ISSUE_CLOSE_WORKSPACE: i/o timeout"\necho "ERROR Action failed with status 1"\necho "FATAL Command '"'"'do_spl_issue_close_landed'"'"' failed at line 185 with status 1."\nexit 1\n' >"$T/ws-run25"
chmod +x "$T/ws-run25"
tick23 env FAKE_RC=0 ISSUE_CLOSE_WS_RUN="$T/ws-run25"; rc=$?
grep -q ' STOP issue-close-landed workspace acme rc=1 why: FATAL hub unreachable for acme: i/o timeout$' "$T/o23" &&
  pass "25. through the cron: a red workspace run's STOP why is the real FATAL, not the wrapper's 'failed at line' line" ||
  fail "25. STOP why (rc $rc): $(cat "$T/o23")"

# 26. SPL-8208, the Definition of Done: an issue with a DoD block gets the
# landed sha in dod_trace before the move, its block stays as it is (RED before
# SPL-9355 P2-05f: the line was written into the description); a move the hub
# refuses for a line with no evidence (dod_incomplete) is a dod-wait row in
# the ledger with one comment naming the lines, not a failure that holds the
# cursor. An issue with no block and no field gets no write but the move.
BASE26=$(g rev-parse HEAD)
S40=$(commit "fix(orc, SPL-40): every line but trace has evidence")
S41=$(commit "fix(orc, SPL-41): review still pending")
S42=$(commit "fix(orc, SPL-42): no block")
{
  printf '{"env":"dev","result":{"next_cursor":"","issues":['
  issue SPL-40 wip issue; printf ,; issue SPL-41 wip issue; printf ,; issue SPL-42 wip issue
  printf ']}}\n'
} >"$T/list26.json"
dod26() { printf 'Context / Why: x\\n\\nDefinition of Done:\\n- AC verified: test ok\\n- Review passed: %s\\n- GO given: msg 1\\n- Checks green: ci 1\\n- Traceability complete: pending\\n- Deployed: lag 0\\n' "$1"; }
STUBS26='spl_issue_list_fetch() { cat "$LIST"; }
spl_desk_issue_run() {
  [[ "$1" == moved ]] && { echo "{\"result\":{\"moved\":[]}}"; return 0; }
  echo "hub $1 $3 ${4:-} ${5:-}" >>"$STUB_LOG"
  case "$1 $3" in
    "get SPL-40") printf "{\"result\":{\"issue\":{\"description\":\"%s\"}}}\n" "$(dod26 "R7 PASS")"; return 0 ;;
    "get SPL-41") printf "{\"result\":{\"issue\":{\"description\":\"%s\"}}}\n" "$(dod26 pending)"; return 0 ;;
    "get SPL-42") echo "{\"result\":{\"issue\":{\"description\":\"Context / Why: old\"}}}"; return 0 ;;
  esac
  [[ "$1 ${4:-}" == "update --description-file" ]] && cp "$5" "${STUB_LOG%/*}/desc-$3"
  if [[ "$1 $3 ${4:-}" == "update SPL-41 --status" ]]; then
    echo "FATAL spool issue update as c-684: spool: hub refused: dod_incomplete (Definition of Done line \"Review passed\" has no evidence; missing: Review passed (SPL-8208: write each with do_spl_issue_dod, then move it to done))" >&2
    return 1
  fi
  return 0
}
'"$(declare -f dod26)"
ST26="$T/state26"
: >"$T/calls.log"
SNIPPET="${STUBS26}
do_spl_issue_close_landed" in_orc APP_PATH="$R" LIST="$T/list26.json" TENANT_ID=t1 DESK_AGENT=c-684 \
  ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_STATE_DIR="$ST26" ISSUE_CLOSE_WUI_URL=https://wui.example.com \
  ISSUE_CLOSE_SINCE="$BASE26" DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-40)" = moved ] && grep -q "^hub update SPL-40 --dod-trace ${S40:0:12} cites SPL-40, landed on origin/master" "$T/calls.log" &&
  grep -q '^hub update SPL-40 --status done' "$T/calls.log" &&
  [ "$(row SPL-41)" = dod-wait ] && grep -qx "SPL-41	$S41	dod-wait" "$ST26/closed.tsv" &&
  grep -q '^hub comment SPL-41 .*' "$T/calls.log" && [ "$(grep -c '^hub comment SPL-41' "$T/calls.log")" = 2 ] &&
  [ "$(row SPL-42)" = moved ] && ! ls "$T"/desc-SPL-4[0-2] >/dev/null 2>&1 && ! grep -q 'SPL-42 --dod' "$T/calls.log" && [ "$(cat "$ST26/cursor")" = "$S42" ] &&
  pass "26. SPL-8208: the closer writes dod_trace and no description, a dod_incomplete refusal is a dod-wait ledger row with a comment (the cursor moves on), an ungated issue gets no write" ||
  fail "26. DoD (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 27. SPL-9355 (spec 135 section 14.4): the closer reads "is it gated" from the
# dod_* fields of the get. SPL-43 has no block, only fields: its trace goes out
# as --dod-trace and it closes (RED before: dod-wait). SPL-44 has every field
# unset: no write but the move. SPL-45 has a block too: only the flag goes out.
# SPL-46: its get fails, so nothing is written on it and the cursor stays.
S43=$(commit "fix(orc, SPL-43): gated by its fields only")
commit "fix(orc, SPL-44): not gated" >/dev/null
S45=$(commit "fix(orc, SPL-45): gated by its block")
S46=$(commit "fix(orc, SPL-46): its get fails")
flds27() { # DEFAULT: the six fields as the hub answers them, dod_trace unset
  printf '"dod_ac":"%s","dod_review":"%s","dod_go":"%s","dod_checks":"%s","dod_trace":"to be defined","dod_deploy":"%s"' "$1" "$1" "$1" "$1" "$1"
}
STUBS27='spl_issue_list_fetch() { cat "$LIST"; }
spl_desk_issue_run() {
  local op="$1" key="${3:-}" d="${STUB_LOG%/*}"
  [[ "$op" == moved ]] && { echo "{\"result\":{\"moved\":[]}}"; return 0; }
  echo "hub $*" >>"$STUB_LOG"
  if [[ "$op" == get ]]; then
    case "$key" in
      SPL-43) printf "{\"result\":{\"issue\":{\"description\":\"x\",%s}}}\n" "$(flds27 "ok 1")" ;;
      SPL-44) printf "{\"result\":{\"issue\":{\"description\":\"x\",%s}}}\n" "$(flds27 "to be defined")" ;;
      SPL-45) printf "{\"result\":{\"issue\":{\"description\":\"%s\",%s}}}\n" "$(dod26 "R7 PASS")" "$(flds27 "ok 1")" ;;
      *) return 1 ;;
    esac
    return
  fi
  [[ -n "${OLD_SPOOL:-}" && "$*" == *--dod-trace* ]] && return 1
  [[ "$op" == update && "$*" == *"cites $key"* ]] && : >"$d/traced-$key"
  [[ "${4:-}" == --description-file ]] && cp "$5" "$d/desc-$key" && : >"$d/traced-$key"
  if [[ "$key ${4:-}" == SPL-4[35]" --status" && ! -e "$d/traced-$key" ]]; then
    echo "FATAL hub refused: dod_incomplete (missing: Traceability complete (SPL-8208))" >&2; return 1
  fi
  return 0
}
'"$(declare -f dod26 flds27)"
run27() { # KEYS [VAR=val...]
  local k="$1" l=""; shift
  for k in $k; do l+="${l:+,}$(issue "$k" wip issue)"; done
  printf '{"env":"dev","result":{"next_cursor":"","issues":[%s]}}\n' "$l" >"$T/list27.json"
  rm -rf "$T/state27" "$T"/desc-SPL-4[3-6] "$T"/traced-*; : >"$T/calls.log"
  SNIPPET="${STUBS27}
do_spl_issue_close_landed" in_orc APP_PATH="$R" LIST="$T/list27.json" TENANT_ID=t1 DESK_AGENT=c-684 \
    ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_STATE_DIR="$T/state27" ISSUE_CLOSE_WUI_URL=https://wui.example.com \
    ISSUE_CLOSE_SINCE="$S42" DRY_RUN=0 "$@" >"$T/o" 2>&1
}
run27 "SPL-43 SPL-44 SPL-45"; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-43)" = moved ] && [ ! -e "$T/desc-SPL-43" ] &&
  grep -q "^hub update --ref SPL-43 --dod-trace ${S43:0:12} cites SPL-43, landed on origin/master" "$T/calls.log" &&
  pass "27. gated only by its fields: the trace goes out as --dod-trace, no description is sent, the issue closes" ||
  fail "27. fields only (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
[ "$(row SPL-44)" = moved ] && [ "$(grep '^hub update --ref SPL-44' "$T/calls.log")" = "hub update --ref SPL-44 --status done" ] &&
  pass "27. every field unset and no block: not gated, the move is its only update" || fail "27. ungated: $(cat "$T/calls.log")"
[ "$(row SPL-45)" = moved ] && [ ! -e "$T/desc-SPL-45" ] &&
  grep -q "^hub update --ref SPL-45 --dod-trace ${S45:0:12} cites SPL-45" "$T/calls.log" &&
  pass "27. a block: only the field is written, the block stays as it is" || fail "27. block: $(cat "$T/calls.log")"
run27 "SPL-43 SPL-45" OLD_SPOOL=1; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-43)" = dod-wait ] && [ "$(row SPL-45)" = dod-wait ] && [ ! -e "$T/desc-SPL-45" ] &&
  [ "$(grep -c 'its Traceability evidence was not written' "$T/o")" = 2 ] &&
  pass "27. a refused --dod-trace (an old spool program): a WARN, no description written, both wait as dod-wait" ||
  fail "27. old spool (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run27 "SPL-46 SPL-44"; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-46)" = failed ] && [ "$(row SPL-44)" = moved ] && ! grep -q 'hub [cu].* SPL-46' "$T/calls.log" &&
  ! grep -q "$S46" "$T/state27/closed.tsv" && [ ! -e "$T/state27/cursor" ] &&
  pass "27. a get that fails closes nothing: no comment, no update, retried by the next run" ||
  fail "27. failed get (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 28. SPL-7896: a landed "This reverts commit <sha>" of a commit that closed
# issues puts each done one back to wip, once, with one comment naming both
# shas. The hub stub keeps each issue in $H/<key> ("<status> <archived>
# <kind>"), so a later run sees what an earlier one did. RED before: 50 and 51
# stay done, 53 closes though its fix was reverted in the same range.
R28="$T/repo28"; ST28="$T/state28"; H="$T/hub28"
git init -q -b master "$R28"; mkdir -p "$ST28" "$H"
c28() { n=$((n + 1)); echo "$n" >>"$R28/f"; git -C "$R28" add f && git -C "$R28" -c user.name=t -c user.email=t@example.com commit -q -m "$1" && git -C "$R28" rev-parse HEAD; }
rv28() { c28 "$1

This reverts commit $2."; }
hub28() { local k; for k in "${@:2}"; do echo "$1" >"$H/$k"; done; }
st28() { local k; for k in "$@"; do printf '%s=%s ' "${k#SPL-}" "$(cut -d' ' -f1 "$H/$k")"; done; }
STUBS28='spl_issue_list_fetch() {
  local f s a k sep=""; printf "{\"result\":{\"issues\":["
  for f in "$H"/*; do read -r s a k <"$f"; [[ "$s" == done || "$s" == diss || "$a" == true ]] && continue
    printf "%s{\"key\":\"%s\",\"status\":\"%s\",\"kind\":\"%s\"}" "$sep" "${f##*/}" "$s" "$k"; sep=,; done
  printf "]}}\n"
}
spl_desk_issue_run() {
  local s a k key="${3:-}"
  [[ "$1" == moved ]] && { cat "$MOVED"; return 0; }
  echo "hub $TENANT_ID $1 $key ${5:-}" | tr "\n" " " >>"$STUB_LOG"; echo >>"$STUB_LOG"
  [[ "$1 $key" == "${HUB_FAIL:-none}" ]] && { echo "FATAL hub unreachable" >&2; return 1; }
  [[ "$key" == UTF-8 ]] && key=SPL-8
  [[ -e "$H/$key" ]] || { echo "FATAL spool issue $1: spool: hub refused: not_found (no such issue)" >&2; return 1; }
  read -r s a k <"$H/$key"
  [[ "$1 ${4:-}" == "update --status" ]] && echo "$5 $a $k" >"$H/$key"
  [[ "$1" == get ]] && { [[ "$a" == true ]] && a=",\"archived\":true" || a=""; echo "{\"result\":{\"issue\":{\"key\":\"$key\",\"status\":\"$s\",\"kind\":\"$k\"$a}}}"; }
  return 0
}
'
echo '{"result":{"moved":[]}}' >"$T/moved28.json"
run28() {
  : >"$T/calls.log"
  SNIPPET="${STUBS28}do_spl_issue_close_landed" in_orc APP_PATH="$R28" H="$H" MOVED="$T/moved28.json" TENANT_ID=t1 DESK_AGENT=c-684 \
    ISSUE_CLOSE_REF=master ISSUE_CLOSE_FETCH=0 ISSUE_CLOSE_STATE_DIR="$ST28" ISSUE_CLOSE_WUI_URL=https://wui.example.com "$@" >"$T/o" 2>&1
}
bad28() { fail "28. $1 (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"; }
writes28() { grep -cE '^hub [^ ]+ (update|comment) ' "$T/calls.log"; }
c28 "chore: base" >/dev/null
hub28 "wip false issue" SPL-50 SPL-51 SPL-52 SPL-54 SPL-55 SPL-56 SPL-58 SPL-8
X50=$(c28 "fix(orc, SPL-50, SPL-51): closes two keys")
D52=$(c28 "docs(doc, SPL-52): docs never close")
X54=$(c28 "fix(orc, SPL-54): dissed later")
X55=$(c28 "fix(orc, SPL-55): reopened by hand later")
X56=$(c28 "fix(orc, SPL-56): archived later")
X58=$(c28 "feat(orc, SPL-58): replaced later")
X8=$(c28 "fix(orc, UTF-8, SPL-404): scope words that are no issue here")
run28 ISSUE_CLOSE_SINCE=all DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(st28 SPL-50 SPL-51 SPL-52 SPL-58)" = "50=done 51=done 52=wip 58=done " ] || bad28 "setup"
hub28 "diss false issue" SPL-54; hub28 "todo false issue" SPL-55; hub28 "done true issue" SPL-56
hub28 "done false issue" SPL-8 SPL-57; hub28 "done false epic" SPL-59; hub28 "wip false issue" SPL-53
R50=$(rv28 "test(orc): take the fix out, no revert subject" "${X50:0:9}")
rv28 'Revert "docs(doc, SPL-52): docs never close"' "$D52" >/dev/null
c28 "revert(orc, SPL-57): names no sha" >/dev/null
X53=$(c28 "fix(orc, SPL-53): landed and reverted in one range")
R53=$(rv28 "revert(orc, SPL-53): undo it" "$X53")
for x in "$X54" "$X55" "$X56" "$X58" "$X8"; do rv28 "Revert \"$x\"" "$x" >/dev/null; done
c28 "fix(orc, SPL-58): the new way, after the revert" >/dev/null
want28="50=done 51=done 53=wip 54=diss 55=todo 56=done 57=done 58=done 8=done "
all28=(SPL-50 SPL-51 SPL-53 SPL-54 SPL-55 SPL-56 SPL-57 SPL-58 SPL-8)
cp "$ST28/closed.tsv" "$T/closed28"
run28; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-50)$(row SPL-51)" = would-reopenwould-reopen ] && [ "$(writes28)" = 0 ] && cmp -s "$ST28/closed.tsv" "$T/closed28" &&
  [ "$(st28 "${all28[@]}")" = "$want28" ] && pass "28. dry run: both keys of the reverted fix are would-reopen; no write, no ledger row" || bad28 "dry run"
run28 DRY_RUN=0 HUB_FAIL="update SPL-51"; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-50) $(row SPL-51)" = "reopened failed" ] && ! grep -q "^SPL-51	$R50" "$ST28/closed.tsv" &&
  [ "$(cat "$ST28/cursor")" = "$X8" ] && ! grep -q 'comment SPL-51' "$T/calls.log" &&
  grep -q "comment SPL-50 Back to wip.*${R50:0:12} landed and reverts ${X50:0:12}" "$T/calls.log" && [ "$(grep -c 'comment SPL-50' "$T/calls.log")" = 1 ] &&
  pass "28. a short sha under a subject that is no revert: reopened, one comment names both shas; a key whose update failed is retried" || bad28 "reopen"
run28 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(row SPL-50) $(row SPL-51)" = "skip reopened" ] && [ "$(writes28)" = 2 ] &&
  [ "$(st28 "${all28[@]}")" = "50=wip 51=wip 53=wip 54=diss 55=todo 56=done 57=done 58=done 8=done " ] && [ "$(st28 SPL-52)" = "52=wip " ] &&
  grep -qx "SPL-50	$R50	reopen" "$ST28/closed.tsv" && grep -qx "SPL-53	$X53	reverted" "$ST28/closed.tsv" &&
  pass "28. the retry acts on the failed key only; a docs revert, one with no sha, a fix reverted in the same range, a diss, a hand-reopened, an archived and a re-fixed issue, and a scope word that is no key here change nothing" || bad28 "retry"
hub28 "done false issue" SPL-50; run28 DRY_RUN=0 ISSUE_CLOSE_SINCE=all; rc=$?
[ "$rc" = 0 ] && [ "$(writes28)" = 0 ] && [ "$(st28 SPL-50 SPL-51 SPL-53)" = "50=done 51=wip 53=wip " ] &&
  pass "28. set done by hand after the reopen: the same revert, read again, never reopens it, and no reverted fix closes the others" || bad28 "once"

# 29. a revert of a revert: the work is back. After a reopen (SPL-51) or a
# same-range revert (SPL-53) it closes the issue; one a hand had open before
# the revert (SPL-55) stays; revert and re-revert in one range do nothing; the
# next revert up the chain reopens again. SPL-57 was edited but left done.
B50=$(rv28 'Reapply "closes two keys"' "$R50"); rv28 "Revert again" "$R53" >/dev/null
R55=$(git -C "$R28" log --format=%H --grep="This reverts commit $X55" -1); rv28 "Revert again" "$R55" >/dev/null
X57=$(c28 "fix(orc, SPL-57, SPL-59): one issue and one epic")
run28 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(st28 SPL-50 SPL-51 SPL-53 SPL-55 SPL-57)" = "50=done 51=done 53=done 55=todo 57=done " ] &&
  pass "29. a landed revert of the revert closes what that revert had put back, not an issue a hand had open" || bad28 "reapply"
R57=$(rv28 "Revert it" "$X57"); rv28 "Revert the revert" "$R57" >/dev/null
run28 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(writes28)" = 0 ] && [ "$(st28 SPL-57)" = "57=done " ] &&
  pass "29. a revert reverted in the same range: no reopen" || bad28 "revert of a revert in one range"
rv28 "Take it out for good" "$B50" >/dev/null; rv28 "Revert it" "$X57" >/dev/null
run28 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(st28 SPL-50 SPL-51 SPL-57 SPL-59)" = "50=wip 51=wip 57=wip 59=done " ] && [ "$(row SPL-59)" = noop ] &&
  pass "29. a revert of the reapply reopens again; the epic the same fix names is left alone" || bad28 "third revert"

# 30. a key a channel move renumbered is reopened in its new workspace; a map
# that was not read is a retry, never a guess.
X60=$(c28 "fix(orc, SPL-60): moved later"); hub28 "wip false issue" SPL-60
run28 DRY_RUN=0; rm "$H/SPL-60"; hub28 "done false issue" ACM-7
rv28 "Revert it" "$X60" >/dev/null
MV28='{"old_key":"SPL-60","dst":"acme","new_key":"ACM-7","live":true}'
echo 'not read' >"$T/moved28.json"; run28 DRY_RUN=0; rc=$?
[ "$rc" -ne 0 ] && [ "$(row SPL-60)" = failed ] && [ "$(writes28)" = 0 ] &&
  pass "30. the moved key map was not read: a retry" || bad28 "unread map"
echo "{\"result\":{\"moved\":[$MV28]}}" >"$T/moved28.json"; run28 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(st28 ACM-7)" = "ACM-7=wip " ] && grep -q '^hub acme update ACM-7 wip' "$T/calls.log" &&
  pass "30. a moved key is reopened under its new key in its new workspace" || bad28 "moved key"

[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
