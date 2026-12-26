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
lease() { echo "$1 $(($(date +%s) - ${2:-0}))" >"$S/dispatch/lease"; }; lease c-002
# the fake sender logs "TO <to> <the note's first line>", then every table row;
# with $HOLD set it waits for that file; it exits RC_<agent> when that is set
cat >"$T/send.sh" <<'SH'
while [ $# -gt 0 ]; do case "$1" in --to) to="$2" ;; --body-file) body="$2" ;; esac; shift; done
echo "TO $to $(head -1 "$body")" >>"$SEND_LOG"; grep '^| t1' "$body" >>"$SEND_LOG"
if [ -n "${HOLD:-}" ]; then for _ in $(seq 600); do [ -e "$HOLD" ] && break; sleep 0.1; done; fi
rc="${to%@*}"; rc="RC_${rc/-/_}"; exit "${!rc:-0}"
SH
# c-009 is closed; the id c-008 is live again, on another discussion
cat >"$T/lanes" <<'J'
INFO a log line before the map
{"hub":"ok","lanes":[{"agent_id":"c-005","agent_box":"box-a","state":"live","topic":"ten"},
{"agent_id":"c-008","agent_box":"box-a","state":"live","topic":"other"},
{"agent_id":"c-009","agent_box":"box-a","state":"done","topic":"reinc"},
{"agent_id":"c-003","agent_box":"box-a","state":"live","topic":""}]}
J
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
  topic t1 "" reused open "" $((OLD + 50)) 'HUM-12*11' c-008
  topic t1 "" role open "" $((NEW - 50)) 'HUM-12*11' c-003
  topic t1 "" loop timer "" $NEW 'HUM-10*12'
  topic t1 "" arch closed "" $NEW 'HUM-10*12'
  topic e2e "" probe open "" $NEW 'HUM-1*12'
  topic ws9 "Load test" named open "" $NEW 'HUM-1*12'
} >"$T/rows"
goal() { SNIPPET=do_spl_discussion_goal_check in_orc SPOOL_ROOT="$S" GOAL_ROWS_FILE="$T/rows" GOAL_LANES_FILE="$T/lanes" LEASE_MACHINE=box-a SWEEP_SEND="$T/send.sh" SEND_LOG="$T/sent" HOME="$T/home" "$@" 2>&1; }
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
has "the count line" "GOALS new: no goal 2, proposed 1, agreed 0; older: no goal 3, proposed 0, agreed 1 (left out: closed 1, test 2, timer 1)"
has "the dry run plans the last agent" "PLAN remind c-005@box-a: t1 ten"
has "the dry run plans a closed seat for the list" "PLAN list to c-002: t1 reinc"
has "the dry run says how many are left" "REMINDERS left for the next run: 0 "
[[ ! -e "$T/sent" && ! -e "$S/dispatch/goal-check-dev.state" ]] && pass "the dry run sends and writes nothing" || fail "the dry run sent or wrote"
out="$(goal GOAL_REMIND_MAX=0)" && fail "GOAL_REMIND_MAX=0 is accepted" || has "a bad cap is refused" "FATAL GOAL_REMIND_MAX"

none() { out="$(goal DRY_RUN=0)"; [[ ! -e "$T/sent" ]] && has "$1: sends nothing" "$2" || fail "$1 sent: $(cat "$T/sent")"; }
lease c-002@box-b; none "another machine holds the lease" "it sends nothing"
rm "$S/dispatch/lease"; none "a machine without a lease" "it sends nothing"
lease c-002 4000; none "a stopped lease loop" "it sends nothing"
lease c-002
cp "$T/lanes" "$T/lanes.ok"; sed -i 's/"hub":"ok"/"hub":"unreachable"/' "$T/lanes"
none "a lane map without the hub" "WARN the fleet lane map was not read"
cp "$T/lanes.ok" "$T/lanes"

# the cap: the oldest agent note first, the closed seats in one list
out="$(goal DRY_RUN=0 GOAL_REMIND_MAX=1)" || fail "DRY_RUN=0 failed: $out"
has "the capped run says how many are left" "REMINDERS left for the next run: 1 "
out="$(cat "$T/sent")"
[[ "$(grep -c '^TO ' <<<"$out")" == 2 ]] && pass "cap 1: one agent note and one list" || fail "capped run: $out"
has "the oldest first, to a role seat" "TO c-003@box-a **Goal check** (dev): discussion role "
has "one note to the lease holder" "TO c-002 **Goal check** (dev): 3 discussion(s) have no goal"
for x in reinc alone reused; do has "the list names $x" "| t1 | $x | "; done
hasnt "no note to a closed seat" "TO c-009"
hasnt "no note to an id used again elsewhere" "TO c-008"
: >"$T/sent"; goal DRY_RUN=0 GOAL_REMIND_MAX=1 >/dev/null; out="$(cat "$T/sent")"
[[ "$(grep -c '^TO ' <<<"$out")" == 1 ]] && has "the next run sends the one left" "TO c-005@box-a **Goal check** (dev): discussion ten " || fail "next run: $out"
: >"$T/sent"; goal DRY_RUN=0 >/dev/null
[[ ! -s "$T/sent" ]] && pass "another run the same day sends nothing" || fail "same day: $(cat "$T/sent")"

next_day() { sed -i 's/^[0-9-]* /2026-01-01 /' "$S/dispatch/goal-check-dev.state"; : >"$T/sent"; }
next_day; goal DRY_RUN=0 RC_c_005=6 RC_c_003=14 RC_c_002=5 >/dev/null || fail "a delivered list failed the run"
out="$(cat "$T/sent")"
[[ "$(grep -c '^TO ' <<<"$out")" == 3 ]] && pass "the next day reminds again" || fail "next day: $out"
has "a refused agent note goes on the list" "| t1 | role | "
hasnt "a busy pane is delivered, not listed" "| t1 | ten | "
: >"$T/sent"; goal DRY_RUN=0 >/dev/null
[[ ! -s "$T/sent" ]] && pass "delivered without a poke is not sent twice" || fail "sent twice: $(cat "$T/sent")"
next_day; goal DRY_RUN=0 RC_c_002=13 >/dev/null && fail "a lost list passes" || pass "a lost list fails the run"
: >"$T/sent"; goal DRY_RUN=0 >/dev/null; out="$(cat "$T/sent")"
[[ "$(grep -c '^TO ' <<<"$out")" == 1 ]] && has "and only the list is sent again" "TO c-002 " || fail "retry: $out"

next_day; lease c-002; goal DRY_RUN=0 HOLD="$T/go" >"$T/first" & first=$!
wait_event 60 test -s "$T/sent" || fail "the first run never sent"
out="$(goal DRY_RUN=0)"; has "a second run at the same time is skipped" "another goal check is sending"
touch "$T/go"; wait "$first" || fail "the first run failed: $(cat "$T/first")"
[[ "$(grep -c '^TO ' "$T/sent")" == 3 ]] && pass "two runs at once send each note once" || fail "two runs: $(cat "$T/sent")"
echo; if ((fails)); then echo "$fails FAILED"; exit 1; fi; echo "ALL PASS"
