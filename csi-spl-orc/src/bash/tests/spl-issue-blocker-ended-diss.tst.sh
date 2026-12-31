#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_blocker_ended_diss (SPL-10299) on a stub read and a
# stub desk: which automatic blocker issues it lists and keeps, that a dry run
# writes nothing, and that DRY_RUN=0 judges each item again before it writes.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-issue-blocker-ended-diss"
mkdir -p "$T/state/dev"

# issue NUM ASSIGNEE TITLE QUOTE: one candidate row, the text as the hub
# writes it, filed at second 100.
issue() {
  printf 'I\tSPL-%s\ttodo\t%s\t100\t%s\t%s\n' "$1" "$2" "$3" \
    "$(printf 'Unanswered blocker from c-1 to @c-3: no answer in 3 min, so it became this issue.\n\n> %s\n\n[Open the message](/m/x) in topic `y`.' "$4" | base64 -w0)"
}
{ printf 'P\tSPL\nX\tDVN\nS\tSPL-1\tdone\t200\nS\tSPL-2\tdiss\t200\nS\tSPL-3\twip\t0\nS\tSPL-4\tdone\t50\n'
  for n in 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34; do printf 'S\tSPL-%s\ttodo\t0\n' "$n"; done
  issue 20 c-003@sat 'SPL-1: only key done' 'BLOCKED BY x IN SPL-1'
  issue 21 c-003@sat 'SPL-1, cut title SPL-3…' 'own SPL-21, SPL-1 twice SPL-1, branch c003-spl2-land'
  issue 22 c-003@sat 'SPL-1 open key' 'SPL-1 and SPL-3'
  issue 23 c-003@sat 'no key' 'only its own SPL-23, HUM-10 and UTF-8'
  issue 24 HUM-10 'SPL-1 a person' 'SPL-1'
  issue 25 c-003@sat 'SPL-1 unreadable key' 'SPL-1 and SPL-99'
  issue 26 c-003@sat 'SPL-1 other workspace' 'SPL-1 and DVN-1'
  issue 27 c-003@sat 'SPL-1 cut quote' 'SPL-1 and SPL-…'
  issue 28 c-003@sat 'SPL-1 open key as a branch' 'SPL-1 and c003-spl3-land'
  issue 29 c-003@sat 'SPL-1 text edited since' 'SPL-1'
  issue 30 c-003@sat 'SPL-1 closed since' 'SPL-1'
  issue 31 c-003@sat 'SPL-2 key reopened since' 'SPL-2'
  issue 32 c-003@sat 'only in the text' 'SPL-1'
  issue 33 c-003@sat 'in the title as c003-spl-1-land' 'SPL-1'
  issue 34 c-003@sat 'SPL-4 ended before the note' 'SPL-4 landed, SPL-1'
} >"$T/rows.tsv"

# The first read is the plan's; a later one reads $NOW, the rows at apply time.
STUBS='do_spl_cloud_cnf() { :; }
spl_issue_be_read() { if [[ -s "$T/read" ]]; then cat "$NOW"; else echo 1 >"$T/read"; cat "$ROWS"; fi; }
spl_desk_issue_once() { :; }
spl_desk_issue_run() { echo "$*" >>"$DESK_LOG"; [[ "$1" != "${DESK_FAIL:-}" ]]; }
'
run() { # run [VAR=value]...: into $T/o, the plan at $T/plan.tsv
  : >"$T/desk.log"; : >"$T/read"
  SNIPPET="${STUBS}do_spl_issue_blocker_ended_diss" in_orc T="$T" ROWS="$T/rows.tsv" NOW="$T/rows.tsv" DESK_LOG="$T/desk.log" \
    TENANT_ID=t1 DESK_AGENT=c-996 ISSUE_PLAN="$T/plan.tsv" ISSUE_UNDO="$T/undo.sh" "$@" >"$T/o" 2>&1
  RC=$?
}
is() { # is NUM VERDICT WHY NAME
  local got; got="$(awk -F'\t' -v k="SPL-$1" '$1 == k { print $3 "|" $4 }' "$T/plan.tsv")"
  [[ "$got" == "$2|$3" ]] && pass "$4" || fail "$4: want '$2|$3', got '$got'"
}
moved() { grep -oP '^update --ref SPL-\K\d+(?= --status diss$)' "$T/desk.log" | xargs; }

run
[[ $RC -eq 0 && ! -s "$T/desk.log" && ! -e "$T/undo.sh" ]] && pass "a dry run (the default) calls no desk, writes no undo" || fail "dry run (rc=$RC): $(cat "$T/o")"
is 20 MOVE 'SPL-1 done' "listed: its only key is done"
is 21 MOVE 'SPL-1 done, SPL-2 diss' "listed: its own key, a repeated key and a key cut in the title do not count"
is 22 KEEP 'SPL-3 is wip' "kept: one key is open"
is 23 KEEP 'names no other issue' "kept: no key but its own"
is 24 KEEP 'assigned to a person' "kept: a HUM-* assignee"
is 25 KEEP 'SPL-99 is unreadable' "kept: a key that cannot be read (deleted or unknown)"
is 26 KEEP 'DVN-1 is unreadable' "kept: a key of another workspace"
is 27 KEEP 'the quoted text is cut' "kept: the hub cut the text, a key may be missing"
is 28 KEEP 'SPL-3 is wip' "kept: an open key written as in a branch name"
is 32 KEEP 'no ended key in the title' "kept: the ended key stands only in the text"
is 33 KEEP 'no ended key in the title' "kept: the title has it only in small letters"
is 34 KEEP 'the key in the title ended before the note' "kept: the key in the title had ended before the note was filed"

# Since the plan: 29 got an open key in its text, 30 was closed, SPL-2 reopened.
{ grep -vP '^(I\tSPL-(29|30)|S\tSPL-2)\t' "$T/rows.tsv"; issue 29 c-003@sat 'SPL-1' 'SPL-1 and SPL-3'
  issue 30 c-003@sat 'SPL-1' 'SPL-1' | sed 's/\ttodo\t/\tdone\t/'; printf 'S\tSPL-2\twip\t0\n'; } >"$T/now.tsv"
run DRY_RUN=0 NOW="$T/now.tsv"
[[ $RC -eq 0 && "$(moved)" == 20 ]] && [[ $(grep -c 'left alone, it changed since the plan' "$T/o") -eq 4 ]] &&
  pass "an item whose text, status or named key changed since the plan is left alone" || fail "changed (rc=$RC, moved $(moved)): $(cat "$T/o")"
grep -q '^comment --ref SPL-20 --body .*work that has ended (SPL-1 done)' "$T/desk.log" && ! grep -q '^delete' "$T/desk.log" &&
  pass "the comment names the ended keys" || fail "comment: $(cat "$T/desk.log")"
[[ "$(stat -c %a "$T/undo.sh")" == 600 && "$(grep -c 'ISSUE_REF=SPL-20 ISSUE_STATUS=todo DRY_RUN=0 ./run -a do_spl_issue_update' "$T/undo.sh")" == 1 ]] &&
  pass "the undo file is 0600 with one command per moved item" || fail "undo: $(cat "$T/undo.sh")"
run DRY_RUN=0 NOW="$T/none"
[[ $RC -eq 0 && -z "$(moved)" ]] && pass "an item that cannot be read again is left alone" || fail "no re-read (rc=$RC): $(cat "$T/o")"
run DRY_RUN=0 DESK_FAIL=comment
[[ $RC -ne 0 && -z "$(moved)" ]] && ! grep -q do_spl_issue_update "$T/undo.sh" && pass "a refused comment: no status change, no undo line, exit not 0" || fail "comment fails (rc=$RC): $(cat "$T/o")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
