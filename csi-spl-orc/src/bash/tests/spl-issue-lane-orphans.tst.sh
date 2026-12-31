#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_lane_orphans (SPL-6913) against a stub desk, a fixture
# lane map, a fixture spawn queue and a throwaway git repo. The issue of the
# last lane that ended is set done when a commit closes its key, ended when
# none does; it is kept while a lane on it is live, inside the grace, while a
# queued ask names it or works on its topic with a brief not on this box, when
# a human changed it after its last lane ended, and when it is already onhold.
# An epic and an issue no lane names are not read at all. A dry run changes
# nothing; DRY_RUN=0 comments the reason, then moves only done and end rows.
# R7 W1: a lane map whose hub did not answer (this box's rows only) stops the
# run; W2: a closing commit the closer's ledger already acted on (it closed
# the issue once, a reopen came after) never sets it done again; N1: a failed
# move posts no comment; N3: a stale lease names no holder for the cron.
# Red control: the selector with its live-lane guard removed ends the issue of
# a live lane, and this file's own check of that case catches it.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-issue-lane-orphans spl-issue-list"

# The trunk: SPL-101 closed by a feat scope, SPL-102 cited by docs only (no
# close), SPL-103 closed by a Closes: trailer of a chore commit.
G="$T/repo"
git init -q -b master "$G"
gc() { git -C "$G" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$1"; }
gc "feat(orc, SPL-101): the work"
gc "docs(doc, SPL-102): the words"
gc "$(printf 'chore(orc): the tidy\n\nCloses: SPL-103')"
gc "feat(orc, SPL-201): closed once, then reopened"
printf 'SPL-201\t%s\tmoved\n' "$(git -C "$G" rev-parse HEAD)" >"$T/closed.tsv"

NOW=1764547200 # 2025-12-01T00:00:00Z
iso() { date -u -d "@$(( NOW - $1 * 60 ))" +%Y-%m-%dT%H:%M:%SZ; }
lane() { # lane ID KEY STATE MIN_AGO [TOPIC]
  printf '{"agent_id":"%s","agent_box":"box-a","issue_key":"%s","origin_issue":"","state":"%s","updated_at":"%s","topic":"%s"}' \
    "$1" "$2" "$3" "$(iso "$4")" "${5:-aaaaaaaa-0000-0000-0000-000000000000}"
}
issue() { # issue KEY STATUS [LEVEL] [UPDATED_BY] [UPDATED_MIN_AGO]
  printf '{"key":"%s","status":"%s","level":%s,"updated_by":"%s","updated_at":"%s"}' \
    "$1" "$2" "${3:-2}" "${4:-c-002}" "$(iso "${5:-600}")"
}
{
  printf '{"hub":"ok","lanes":['
  lane c-101 SPL-101 "done" 120; printf ','; lane c-111 SPL-101 "done" 300; printf ','
  lane c-102 SPL-102 "done" 120; printf ','
  lane c-103 SPL-103 "done" 120; printf ','
  lane c-104 SPL-104 "done" 120; printf ','; lane c-114 SPL-104 live 5; printf ','
  lane c-105 SPL-105 "done" 10; printf ','
  lane c-106 SPL-106 "done" 120; printf ','
  lane c-107 SPL-107 "done" 120; printf ','
  lane c-108 SPL-108 "done" 120 bbbbbbbb-0000-0000-0000-000000000000; printf ','
  lane c-109 SPL-109 "done" 120; printf ','
  lane c-110 SPL-110 "done" 120; printf ','
  lane c-120 SPL-120 "done" 120; printf ','
  lane c-201 SPL-201 "done" 120
  printf ']}\n'
} >"$T/lanes.json"
{
  printf '{"result":{"issues":['
  issue SPL-101 wip; printf ','; issue SPL-102 wip; printf ','; issue SPL-103 onhold; printf ','
  issue SPL-104 wip; printf ','; issue SPL-105 wip; printf ','; issue SPL-106 wip; printf ','
  issue SPL-107 wip; printf ','; issue SPL-108 wip; printf ','; issue SPL-109 wip 2 HUM-10 30; printf ','
  issue SPL-110 onhold; printf ','; issue SPL-120 wip 1; printf ','; issue SPL-130 wip; printf ','
  issue SPL-201 wip
  printf '],"next_cursor":""}}\n'
} >"$T/issues.json"
mkdir -p "$T/briefs"
printf '# brief\nIssue: SPL-107\n' >"$T/briefs/c002-row-107.md"
cat >"$T/queue.json" <<'EOF'
{"queue":[
 {"ask_id":"aaaa0106-0000","placement":"claude:c002-other","summary":"QUEUE: takeover of SPL-106","discussion":"cccccccc-0000"},
 {"ask_id":"aaaa0107-0000","placement":"claude:c002-row-107","summary":"QUEUE: a row","discussion":"dddddddd-0000"},
 {"ask_id":"aaaa0108-0000","placement":"claude:c002-not-here","summary":"QUEUE: a row","topic":"dispatch-bbbbbbbb"}
]}
EOF

STUBS='spl_desk_issue_once() { :; }
spl_desk_issue_run() {
  [[ "$1" == list ]] && { cat "$ISSUES"; return 0; }
  [[ "$1" == "${DESK_FAIL:-none}" ]] && { echo "hub refused $1" >&2; return 1; }
  echo "$*" >>"$DESK_LOG"
}
'
base=(ISSUES="$T/issues.json" DESK_LOG="$T/desk.log" TENANT_ID=t1 DESK_AGENT=c-684 ISSUE_ORPHAN_LANES="$T/lanes.json"
  ISSUE_ORPHAN_QUEUE="$T/queue.json" ISSUE_ORPHAN_BRIEFS="$T/briefs" ISSUE_GIT_DIR="$G" ISSUE_GIT_REF=master ISSUE_NOW="$NOW"
  ISSUE_ORPHAN_LEDGER="$T/closed.tsv")

# run [VAR=value]...: into $T/o, the plan at $T/plan.tsv.
run() {
  : >"$T/desk.log"
  SNIPPET="${STUBS}do_spl_issue_lane_orphans" in_orc "${base[@]}" ISSUE_PLAN="$T/plan.tsv" "$@" >"$T/o" 2>&1
  RC=$?
}
act() { awk -F'\t' -v k="$1" '$1 == k { print $3 }' "$T/plan.tsv"; }
why() { awk -F'\t' -v k="$1" '$1 == k { print $4 }' "$T/plan.tsv"; }

run
[[ $RC -eq 0 && ! -s "$T/desk.log" && "$(stat -c %a "$T/plan.tsv")" == 600 ]] && grep -q 'OK DRY_RUN done=2 end=2 keep=7' "$T/o" &&
  pass "dry run (the default): the plan is 0600, counts done=2 end=2 keep=7, no desk call" ||
  fail "dry run (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
[[ "$(act SPL-101)" == "done" && "$(why SPL-101)" == *"its last lane c-101@box-a ended"*"on master closes it" ]] &&
  pass "every lane done, a feat(orc, SPL-101) commit on trunk: done, the newest lane named" || fail "SPL-101: $(cat "$T/plan.tsv")"
[[ "$(act SPL-103)" == "done" ]] && pass "an onhold issue a Closes: trailer closes: done" || fail "SPL-103: $(cat "$T/plan.tsv")"
[[ "$(act SPL-102)" == end && "$(why SPL-102)" == *"no commit on master closes it"* ]] &&
  pass "every lane done, only a docs(doc, SPL-102) commit: end, with the reason" || fail "SPL-102: $(cat "$T/plan.tsv")"
live_kept() { [[ "$(act SPL-104)" == keep && "$(why SPL-104)" == "lane c-114@box-a is live" ]]; }
live_kept && pass "a live lane on the issue keeps it, whatever the done ones" || fail "SPL-104: $(cat "$T/plan.tsv")"
[[ "$(act SPL-105)" == keep && "$(why SPL-105)" == *"inside the 30 min grace"* ]] &&
  pass "a last lane done 10 min ago is inside the grace: kept" || fail "SPL-105: $(cat "$T/plan.tsv")"
[[ "$(why SPL-106)" == "queued ask aaaa0106 names it" && "$(why SPL-107)" == "queued ask aaaa0107 names it" ]] &&
  pass "a queued ask naming the key in its summary or its brief keeps it" || fail "SPL-106/107: $(cat "$T/plan.tsv")"
[[ "$(why SPL-108)" == "queued ask aaaa0108 is on its topic bbbbbbbb and its brief is not on this box" ]] &&
  pass "a queued ask on the issue's topic whose brief is not on this box keeps it" || fail "SPL-108: $(cat "$T/plan.tsv")"
[[ "$(act SPL-109)" == keep && "$(why SPL-109)" == "HUM-10 changed it "*", after its last lane c-109@box-a ended "* ]] &&
  pass "a human change after the last lane ended keeps it (a reopen is never undone)" || fail "SPL-109: $(cat "$T/plan.tsv")"
[[ "$(why SPL-110)" == "already onhold, no commit on master closes it" ]] &&
  pass "an onhold issue no commit closes stays as it is" || fail "SPL-110: $(cat "$T/plan.tsv")"
[[ -z "$(act SPL-120)" && -z "$(act SPL-130)" ]] &&
  pass "an epic (level 1) and an issue no lane names are not in the plan" || fail "SPL-120/130: $(cat "$T/plan.tsv")"

[[ "$(act SPL-201)" == end && "$(why SPL-201)" == *"closed it once already (the closer's ledger) and it was reopened since"* ]] &&
  pass "W2: a reopened issue whose only closing commit is in the closer's ledger is ended, not set done" || fail "SPL-201: $(cat "$T/plan.tsv")"
: >"$T/empty.tsv"; run ISSUE_ORPHAN_LEDGER="$T/empty.tsv"
[[ "$(act SPL-201)" == "done" ]] && pass "W2 control: the same commit with an empty ledger (never acted on) sets it done" ||
  fail "W2 control: $(cat "$T/plan.tsv")"
run ISSUE_ORPHAN_LEDGER="$T/no-such-ledger.tsv"
[[ "$(act SPL-101)" == keep && "$(why SPL-101)" == *"the closer's ledger is not readable"* && "$(act SPL-102)" == end ]] &&
  pass "W2: no readable ledger keeps an issue a commit closes (a reopen cannot be told apart); one no commit closes is still ended" ||
  fail "no ledger: $(cat "$T/plan.tsv")"

run ISSUE_ORPHAN_GRACE_MIN=5
[[ "$(act SPL-105)" == end ]] && pass "control: the same lane outside a 5 min grace is ended" || fail "grace control: $(cat "$T/plan.tsv")"

run DRY_RUN=0
[[ $RC -eq 0 ]] && grep -q 'OK moved 4 (done=2 end=2 keep=7)' "$T/o" &&
  [[ "$(grep -oP '^update --ref \K.*' "$T/desk.log" | sort | xargs)" == "SPL-101 --status done SPL-102 --status onhold SPL-103 --status done SPL-201 --status onhold" ]] &&
  [[ "$(grep -n 'ref SPL-102 ' "$T/desk.log" | cut -d' ' -f1 | xargs)" == *"update"*"comment"* ]] &&
  grep -q '^comment --ref SPL-102 --body Set onhold by do_spl_issue_lane_orphans (SPL-6913): its last lane c-102@box-a ended' "$T/desk.log" &&
  [[ "$(grep -c '^comment' "$T/desk.log")" -eq 4 ]] &&
  pass "DRY_RUN=0: the status, then a reason comment, on the done and end rows only" ||
  fail "real run (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
run DRY_RUN=0 DESK_FAIL=update
[[ $RC -ne 0 ]] && ! grep -q '^comment' "$T/desk.log" && grep -q 'FATAL moved 0, 4 failed' "$T/o" &&
  pass "N1: a move the hub refuses posts no comment (a failing move never repeats it each tick)" || fail "N1 (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
run DRY_RUN=0 DESK_FAIL=comment
[[ $RC -eq 0 && "$(grep -c '^update' "$T/desk.log")" -eq 4 ]] && grep -q 'WARN SPL-102 is onhold, but its reason comment failed' "$T/o" &&
  pass "N1: a failed comment after the move is one WARN, the move stands" || fail "N1 comment (rc=$RC): $(cat "$T/o")"
run DRY_RUN=0 ISSUE_ORPHAN_END_STATUS=diss
grep -q '^update --ref SPL-102 --status diss$' "$T/desk.log" && pass "ISSUE_ORPHAN_END_STATUS=diss ends as diss" || fail "diss: $(cat "$T/desk.log")"

run ISSUE_ORPHAN_END_STATUS=done
[[ $RC -ne 0 ]] && grep -q 'ISSUE_ORPHAN_END_STATUS must be onhold, diss or blocked' "$T/o" && pass "an end status of done is refused" ||
  fail "bad end status (rc=$RC): $(cat "$T/o")"
printf '{"error":"hub down"}\n' >"$T/bad.json"
run DRY_RUN=0 ISSUE_ORPHAN_QUEUE="$T/bad.json"
[[ $RC -ne 0 && ! -s "$T/desk.log" ]] && grep -q 'the spawn queue did not answer' "$T/o" &&
  pass "an unread queue stops the run before any change" || fail "bad queue (rc=$RC): $(cat "$T/o")"
run DRY_RUN=0 ISSUE_ORPHAN_LANES="$T/bad.json"
[[ $RC -ne 0 && ! -s "$T/desk.log" ]] && grep -q 'the fleet lane map did not answer' "$T/o" &&
  pass "an unread lane map stops the run before any change" || fail "bad lanes (rc=$RC): $(cat "$T/o")"
jq -c '.hub = "unreachable" | .lanes |= map(select(.agent_id != "c-114"))' "$T/lanes.json" >"$T/partial.json"
run DRY_RUN=0 ISSUE_ORPHAN_LANES="$T/partial.json"
partial_refused() { [[ $RC -ne 0 && ! -s "$T/desk.log" ]] && grep -q 'the fleet lane map is partial (hub: unreachable)' "$T/o"; }
partial_refused && pass "W1: a lane map whose hub did not answer (another box's live lane missing) stops the run, nothing moved" ||
  fail "W1 (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
jq -c 'del(.hub)' "$T/lanes.json" >"$T/nohub.json"
run ISSUE_ORPHAN_LANES="$T/nohub.json"
[[ $RC -ne 0 ]] && grep -q 'partial (hub: missing)' "$T/o" && pass "W1: a lane map that says nothing of its hub is refused too" || fail "W1 nohub (rc=$RC): $(cat "$T/o")"
jq -c '.hub = "off"' "$T/lanes.json" >"$T/off.json"
run ISSUE_ORPHAN_LANES="$T/off.json"
[[ $RC -eq 0 && "$(act SPL-104)" == keep ]] && pass "W1: hub off (one machine, no hub) is the whole map: it runs" || fail "W1 off (rc=$RC): $(cat "$T/o")"
# W1 red control: the hub check cut from a copy of the action; the same
# partial map then ends SPL-104, whose live lane is on the unread box.
mkdir -p "$T/mutw1/src/bash/run"
ln -s "$PROJ_ROOT/lib" "$T/mutw1/lib"; ln -s "$PROJ_ROOT/src/bash/scripts" "$T/mutw1/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/run/spl-issue-list.func.sh" "$T/mutw1/src/bash/run/"
python3 - "$PROJ_ROOT/src/bash/run/spl-issue-lane-orphans.func.sh" "$T/mutw1/src/bash/run/spl-issue-lane-orphans.func.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
cut = '[[ "$hub" == ok || "$hub" == off ]] ||'
assert cut in s
open(sys.argv[2], "w").write(s.replace(cut, "true ||"))
PY
run DRY_RUN=0 ISSUE_ORPHAN_LANES="$T/partial.json" PROJ_PATH="$T/mutw1"
if ! partial_refused && grep -q '^update --ref SPL-104 --status onhold$' "$T/desk.log"; then
  pass "W1 red control: without the hub check the partial map ends SPL-104 under the unread live lane, and the check catches it"
else
  fail "W1 red control did not go red (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
fi

# Red control: the live-lane guard removed from a copy of the selector. The
# same live_kept check must turn red on it (SPL-104 ended under a live lane).
mkdir -p "$T/mut/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/scripts/issue-close-landed.py" "$T/mut/src/bash/scripts/"
python3 - "$PROJ_ROOT/src/bash/scripts/issue-lane-orphans.py" "$T/mut/src/bash/scripts/issue-lane-orphans.py" <<'PY'
import sys
s = open(sys.argv[1]).read()
cut = 'busy = [r for r in rows if r.get("state") != "done"]'
assert cut in s
open(sys.argv[2], "w").write(s.replace(cut, "busy = []").replace('max(rows,', 'max([r for r in rows if r.get("state") == "done"],'))
PY
: >"$T/desk.log"
SNIPPET="PROJ_PATH=$T/mut; ${STUBS}do_spl_issue_lane_orphans" in_orc "${base[@]}" ISSUE_PLAN="$T/plan.tsv" >"$T/o" 2>&1
if ! live_kept && [[ "$(act SPL-104)" == end ]]; then
  pass "red control: without the live-lane guard SPL-104 is ended under live c-114, and the check catches it"
else
  fail "red control did not go red: $(cat "$T/plan.tsv") / $(cat "$T/o")"
fi

# The closer's cron runs it only when ISSUE_LANE_ORPHANS=1 and the dispatch
# holder is on this box. A fake orc tree whose ./run logs each action.
F="$T/fake/x-y-orc"
NL="src/bash/features/spawn-agents/lib/spool-notify.inc.sh"
mkdir -p "$F/src/bash/scripts" "$F/lib/bash/funcs" "$T/root/dispatch" "$F/${NL%/*}"
cp "$PROJ_ROOT/$NL" "$F/$NL"
cp "$PROJ_ROOT/src/bash/scripts/issue-close-landed-cron.sh" "$F/src/bash/scripts/"
cp "$PROJ_ROOT/lib/bash/funcs/spl-desk-agents.func.sh" "$F/lib/bash/funcs/"
printf '#!/bin/sh\necho "$2 DRY_RUN=$DRY_RUN DESK=$DESK_AGENT@$DESK_BOX" >>"$CRON_LOG"\n' >"$F/run"
chmod +x "$F/run"
# lease HOLDER AGE: the mirror as the lease loop writes it, renewed AGE s ago
# (SPL-9376: a time in the future here hid that the cron read it as an expiry).
lease() { printf '%s %s\n' "$1" "$(( $(date +%s) - $2 ))" >"$T/root/dispatch/lease"; }
lease c-002@box-a 30
cron() { : >"$T/cron.log"; CRON_LOG="$T/cron.log" SPOOL_ROOT="$T/root" ISSUE_CLOSE_STATE_DIR="$T/cs" "$@" \
  bash "$F/src/bash/scripts/issue-close-landed-cron.sh" >"$T/co" 2>&1; }
printf 'SPOOL_BOX_TAG=box-a\n' >"$T/root/box.env"
cron env; rc=$?
[[ $rc -eq 0 && "$(cat "$T/cron.log")" == "do_spl_issue_close_landed DRY_RUN=0 DESK=c-684@box-rsp" ]] &&
  pass "cron: off by default, only the closer runs" || fail "cron off (rc=$rc): $(cat "$T/cron.log") / $(cat "$T/co")"
printf 'SPOOL_BOX_TAG=box-a\nISSUE_LANE_ORPHANS=1\n' >"$T/root/box.env"
cron env; rc=$?
[[ $rc -eq 0 && "$(sed -n 2p "$T/cron.log")" == "do_spl_issue_lane_orphans DRY_RUN=0 DESK=c-684@box-rsp" ]] &&
  grep -q 'STOP issue-close-landed lane-orphans rc=0' "$T/co" &&
  pass "cron: ISSUE_LANE_ORPHANS=1 in box.env runs it after the closer, on the holder's box" || fail "cron on (rc=$rc): $(cat "$T/cron.log") / $(cat "$T/co")"
lease c-002@box-b 30
cron env; rc=$?
[[ $rc -eq 0 && "$(grep -c . "$T/cron.log")" -eq 1 ]] && grep -q 'OK lane-orphans: the dispatch holder c-002@box-b is not on this box' "$T/co" &&
  pass "cron: switched on, but the holder is on another box: not run here" || fail "cron other box (rc=$rc): $(cat "$T/cron.log") / $(cat "$T/co")"

# not_swept WHY: the cron ran only the closer and named no holder.
not_swept() {
  cron env; rc=$?
  [[ $rc -eq 0 && "$(grep -c . "$T/cron.log")" -eq 1 ]] && grep -q 'OK lane-orphans: the dispatch holder <none> is not on this box' "$T/co" &&
    pass "cron: $1 names no holder: not run" || fail "cron, $1 (rc=$rc): $(cat "$T/cron.log") / $(cat "$T/co")"
}
lease c-002@box-a 600; not_swept "N3: a lease of this box renewed 600 s ago (stale)"
echo "c-002@box-a" >"$T/root/dispatch/lease"; not_swept "a lease with no renewal time"
rm -f "$T/root/dispatch/lease"; not_swept "a missing lease file"

lease c-002@box-a 30; rm -f "$F/$NL"
cron env; rc=$?
[[ $rc -eq 1 && "$(grep -c . "$T/cron.log")" -eq 1 ]] && grep -q 'WARN lane-orphans: the dispatch lease cannot be read' "$T/co" &&
  pass "cron: the lease reader is missing: a red tick that says so, not run" || fail "cron no reader (rc=$rc): $(cat "$T/cron.log") / $(cat "$T/co")"

echo "--- $fails failure(s)"
(( fails == 0 ))
