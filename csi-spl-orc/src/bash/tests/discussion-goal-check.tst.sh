#!/usr/bin/env bash
# do_spl_discussion_goal_check (spec 157 4.12, SPL-9594) over fixture rows, a
# scratch spool root and a fake sender; never the live hub.
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-dispatch-lease spl-unanswered-sweep spl-discussion-goal-check"
S="$T/spool"; mkdir -p "$S/dispatch"
printf 'LEASE_MASTER=c-002\nLEASE_ORCH=c-001\n' >"$S/dispatch/lease.conf"
echo "c-002 1790000000" >"$S/dispatch/lease"
# the fake sender logs "TO <to> <the note's first line>"; c-009 is gone
cat >"$T/send.sh" <<'SH'
while [ $# -gt 0 ]; do case "$1" in --to) to="$2" ;; --body-file) body="$2" ;; esac; shift; done
[ "$to" = c-009@box-a ] && exit 14
echo "TO $to $(head -1 "$body")" >>"$SEND_LOG"
SH
NEW=1798300000 OLD=1790000000
# topic <workspace> <name> <id> <state> <ordered by> <first epoch> <author[*n][+goal]>...
topic() {
  local ws="$1" name="$2" id="$3" st="$4" by="$5" ts="$6" p who n g; shift 6
  for p in "$@"; do
    g=0; [[ "$p" == *+goal ]] && { g=1; p="${p%+goal}"; }
    who="${p%\**}" n=1; [[ "$p" == *\** ]] && n="${p#*\*}"
    for ((; n > 0; n--)); do
      printf '%s\t%s\t%s\t%s\t%s\t%s\tm%s\t%s\tbox-a\t%s\n' "$ws" "$name" "$id" "$st" "$by" "$ts" "$ts" "$who" "$g"; ts=$((ts + 1))
    done
  done
}
{
  topic t1 "" nine open "" $NEW 'HUM-10*9' c-004
  topic t1 "" ten open "" $NEW 'HUM-10*10' c-004 c-005 HUM-11 HUB-0
  topic t1 "" prop open "" $NEW 'HUM-10*10' c-004+goal HUM-11
  topic t1 "" agreed open "" $OLD 'HUM-10*10' c-004+goal HUM-10
  topic t1 "" reinc open HUM-10 $OLD c-009 'HUM-10*10' c-009
  topic t1 "" alone open "" $OLD 'HUM-12*11'
  topic t1 "" loop timer "" $NEW 'HUM-10*12'
  topic t1 "" arch closed "" $NEW 'HUM-10*12'
  topic e2e "" probe open "" $NEW 'HUM-1*12'
  topic ws9 "Load test" named open "" $NEW 'HUM-1*12'
} >"$T/rows"
goal() { SNIPPET=do_spl_discussion_goal_check in_orc SPOOL_ROOT="$S" GOAL_ROWS_FILE="$T/rows" SWEEP_SEND="$T/send.sh" SEND_LOG="$T/sent" HOME="$T/home" "$@" 2>&1; }
has() { grep -qF -- "$2" <<<"$out" && pass "$1" || fail "$1: no '$2' in: $out"; }
hasnt() { grep -qF -- "$2" <<<"$out" && fail "$1: '$2' in: $out" || pass "$1"; }

out="$(goal DRY_RUN=2)" && fail "DRY_RUN=2 is accepted" || has "a bad DRY_RUN is refused" "FATAL DRY_RUN"
out="$(goal)"
hasnt "9 messages: not listed" "| nine |"
has "10 messages, no goal" "| t1 | ten | HUM-10 | 10 | no goal |"
has "a Goal line, another person's post after it" "| t1 | prop | HUM-10 | 10 | proposed |"
has "the requester's answer after the Goal line" "| t1 | agreed | HUM-10 | 11 | agreed |"
has "a re-incarnation counts who ordered it" "| t1 | reinc | HUM-10 | 10 | no goal |"
for x in loop arch probe named; do hasnt "$x is left out" "| $x |"; done
has "the count line" "GOALS new: no goal 1, proposed 1, agreed 0; older: no goal 2, proposed 0, agreed 1 (left out: closed 1, test 2, timer 1)"
has "the dry run plans the last agent" "PLAN remind c-005@box-a: t1 ten"
[[ ! -e "$T/sent" && ! -e "$S/dispatch/goal-check-dev.state" ]] && pass "the dry run sends and writes nothing" || fail "the dry run sent or wrote"

goal DRY_RUN=0 >/dev/null || fail "DRY_RUN=0 failed"
out="$(cat "$T/sent")"
[[ "$(wc -l <"$T/sent")" == 3 ]] && pass "one reminder per no goal discussion" || fail "reminders: $out"
has "to the last agent" "TO c-005@box-a **Goal check** (dev): discussion ten "
has "an agent that is gone: to the lease holder" "TO c-002 **Goal check** (dev): discussion reinc "
has "no agent there: to the lease holder" "TO c-002 **Goal check** (dev): discussion alone "
goal DRY_RUN=0 >/dev/null
[[ "$(wc -l <"$T/sent")" == 3 ]] && pass "a second run the same day sends nothing" || fail "second run: $(cat "$T/sent")"
sed -i 's/^[0-9-]* /2026-01-01 /' "$S/dispatch/goal-check-dev.state"; goal DRY_RUN=0 >/dev/null
[[ "$(wc -l <"$T/sent")" == 6 ]] && pass "the next day reminds again" || fail "next day: $(wc -l <"$T/sent") lines"
echo; if ((fails)); then echo "$fails FAILED"; exit 1; fi; echo "ALL PASS"
