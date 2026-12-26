#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_status (SPL-1813), the hub read the /exit-clean issue
# gate makes when a lane landed nothing, against a stub desk (no network): one
# `issue-status<TAB>key<TAB>status` line from either answer shape; a failed
# read, an answer with no status and a bad key exit 1 and print no such line.
# An archived issue (SPL-2607) adds a 4th field: auto-closed or archived (SPL-2558).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

STUBS='spl_lane_issue_desk() { echo "desk $*" >>"$DESK_LOG"; }
spl_desk_issue_run() {
  echo "$*" >>"$DESK_LOG"
  case "$ANSWER" in
    down) echo "FATAL spool issue get: hub unreachable"; return 1 ;;
    nested) printf "{\"result\":{\"issue\":{\"key\":\"%s\",\"status\":\"done\"}}}\n" "$3" ;;
    flat) printf "{\"result\":{\"key\":\"%s\",\"status\":\"wip\"}}\n" "$3" ;;
    auto) printf "{\"result\":{\"issue\":{\"key\":\"%s\",\"status\":\"done\",\"archived\":true,\"auto_closed\":true}}}\n" "$3" ;;
    topic) printf "{\"result\":{\"issue\":{\"key\":\"%s\",\"status\":\"wip\",\"task_id\":\"0c2d08a2-b1c1-4bb7-983d-3237203a77ec\"}}}\n" "$3" ;;
    at) printf "{\"result\":{\"issue\":{\"key\":\"%s\",\"status\":\"wip\",\"archived\":true,\"auto_closed\":false,\"archived_at\":\"2026-12-26T08:00:00Z\"}}}\n" "$3" ;;
    human) printf "{\"result\":{\"issue\":{\"key\":\"%s\",\"status\":\"done\",\"archived\":true,\"auto_closed\":false}}}\n" "$3" ;;
    *) echo "{\"result\":{\"issue\":{}}}" ;;
  esac
}
'
run() {
  : >"$T/desk.log"
  SNIPPET="${STUBS}do_spl_issue_status" in_orc DESK_LOG="$T/desk.log" SPOOL_ROOT="$T/spool" "$@" >"$T/o" 2>&1
  RC=$?
}

run ISSUE_REF=SPL-12 ANSWER=nested
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\tdone' "$T/o" && grep -qx 'get --ref SPL-12' "$T/desk.log" &&
  grep -qx "desk $T/spool 0" "$T/desk.log" &&
  pass "the hub's issue.status, one line; read as the lease's desk of SPOOL_ROOT" || fail "nested (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
run ISSUE_REF=SPL-12 ANSWER=flat
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\twip' "$T/o" &&
  pass "a flat answer's status" || fail "flat (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=auto
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\tdone\tauto-closed' "$T/o" &&
  pass "an epic the SPL-1729 close archived: a 4th field auto-closed" || fail "auto (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=human
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\tdone\tarchived' "$T/o" &&
  pass "control: archived by a close of a person: a 4th field archived, never auto-closed" || fail "human (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=at
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\twip\tarchived\t2026-12-26T08:00:00Z' "$T/o" &&
  pass "the archive's time as a 5th field (SPL-9613)" || fail "at (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=down
[[ $RC -eq 1 ]] && ! grep -q '^issue-status' "$T/o" &&
  pass "the hub unreachable: exit 1, no status line" || fail "down (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=empty
[[ $RC -eq 1 ]] && ! grep -q '^issue-status' "$T/o" && grep -q 'no status for SPL-12' "$T/o" &&
  pass "an answer with no status: exit 1, no status line" || fail "empty (rc=$RC): $(cat "$T/o")"
run ISSUE_REF='SPL-12; x' ANSWER=nested
[[ $RC -eq 1 && ! -s "$T/desk.log" ]] &&
  pass "a bad key: refused before any desk call" || fail "bad key (rc=$RC): $(cat "$T/o") / $(cat "$T/desk.log")"
# SPL-9013: ISSUE_STATUS_TOPIC=1 adds the issue's own discussion (its task_id)
run ISSUE_REF=SPL-12 ANSWER=topic ISSUE_STATUS_TOPIC=1
[[ $RC -eq 0 ]] && grep -qxP 'issue-status\tSPL-12\twip' "$T/o" && grep -qxP 'issue-topic\tSPL-12\t0c2d08a2-b1c1-4bb7-983d-3237203a77ec' "$T/o" &&
  pass "ISSUE_STATUS_TOPIC=1: the issue-topic line names its task_id" || fail "topic (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=topic
[[ $RC -eq 0 ]] && ! grep -q '^issue-topic' "$T/o" &&
  pass "without ISSUE_STATUS_TOPIC: no issue-topic line" || fail "no topic flag (rc=$RC): $(cat "$T/o")"
run ISSUE_REF=SPL-12 ANSWER=nested ISSUE_STATUS_TOPIC=1
[[ $RC -eq 0 ]] && ! grep -q '^issue-topic' "$T/o" &&
  pass "an answer with no task_id: no issue-topic line" || fail "no task_id (rc=$RC): $(cat "$T/o")"

exit $fails
