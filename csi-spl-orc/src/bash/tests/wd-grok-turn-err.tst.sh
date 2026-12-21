#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8850. A grok seat whose model call failed after grok's own
#          retries ("Retry failed: resource-exhausted, model at capacity")
#          sits at its prompt with its job already read: no inbox file
#          waits and nothing was typed, so neither S1's job nor S9 fired
#          (g-745 and g-748, two R7 seats on one box, dead 30 min from
#          ~06:06Z 2026-12-21, woken by hand). grok's events.jsonl ends on
#          {"type":"turn_ended","outcome":"error"} (the shape of the real
#          event; no transcript copied). Fixtures only: a fake /proc and a
#          grok home under $T, nothing of the fleet.
#   1. spl_wd_grok_read / spl_wd_grok_turn_err: a last turn that ended on an
#      error -> its epoch; two error turns in a row -> the first; an error
#      turn then a completed or a cancelled one -> none; an error turn then a
#      new turn still running (a wake) -> the first error still; the perm
#      half of the same read is unchanged; a comm that is not grok -> nothing
#   2. S1: an error 200 s ago, the last progress before it, no heartbeat,
#      empty inbox -> HIT S1 age=200 turn_error; the control, progress after
#      the error -> no hit; an error 60 s ago -> no hit (both with the last
#      progress over 120 s old, so not fresh); a moving spinner -> no hit;
#      WD_TURN_ERR_WAIT=300 -> no hit at 200 s; a seat (peer/seats) -> hit too
#   3. the act on that HIT: age 200 rings, age 300 takes over (S1's rule)
#   4. the gather writes grok_turn_err for a grok pid, nothing once the
#      next turn completed
# WD_TURN_ERR_SIT / WD_TURN_ERR_RUN point it at another tree (the red run on
# origin/master).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="${WD_TURN_ERR_SIT:-$PROJ_ROOT/src/bash/features/watchdog/situations}"
RUN="${WD_TURN_ERR_RUN:-$PROJ_ROOT/src/bash/run}"
T0=1797837000   # 2026-12-21T06:30:00Z
iso() { date -u -d "@$1" +%FT%T.000Z; }
R="$T/proc" H="$T/home" W=/work/g-901
SD="$H/.grok/sessions/$(jq -rn --arg c "$W" '$c | @uri')"

# seat PID COMM: a fake /proc entry of a harness in $W with HOME=$H
seat() {
  mkdir -p "$R/$1"; echo "$2" > "$R/$1/comm"; ln -sfn "$W" "$R/$1/cwd"
  printf 'HOME=%s\0SPOOL_AGENT_ID=g-901\0' "$H" > "$R/$1/environ"; : > "$R/$1/cmdline"
}
# ev T TYPE [OUTCOME|TOOL]: one events.jsonl line at epoch T
ev() {
  case "$2" in
    turn_ended) jq -cn --arg ts "$(iso "$1")" --arg o "${3:-completed}" '{ts: $ts, type: "turn_ended", outcome: $o}' ;;
    permission_requested) jq -cn --arg ts "$(iso "$1")" --arg t "$3" '{ts: $ts, type: "permission_requested", tool_name: $t}' ;;
    *) jq -cn --arg ts "$(iso "$1")" --arg ty "$2" '{ts: $ts, type: $ty}' ;;
  esac
}
session() { mkdir -p "$SD/$1"; cat > "$SD/$1/events.jsonl"; }
rd() { ( source "$RUN/spl-wd-grok-perm.func.sh" && LEASE_PROC_ROOT="$R" "$@" ) 2>/dev/null; }

# ---- 1. the reader ------------------------------------------------------------
seat 77 grok
{ ev $((T0 - 900)) turn_started; ev $((T0 - 890)) phase_changed; ev $((T0 - 880)) turn_ended completed
  ev $((T0 - 400)) turn_started; ev $((T0 - 399)) loop_started; ev $((T0 - 398)) phase_changed
  ev $((T0 - 300)) turn_ended error; } | session s1
out="$(rd spl_wd_grok_turn_err 77)"
[[ "$out" == "$((T0 - 300))" ]] && pass "1 the last turn ended on an error: its epoch" || fail "1 error: '$out'"
{ ev $((T0 - 120)) turn_started; ev $((T0 - 119)) turn_ended error; } >> "$SD/s1/events.jsonl"
out="$(rd spl_wd_grok_turn_err 77)"
[[ "$out" == "$((T0 - 300))" ]] && pass "1 two error turns in a row (a wake failed too): the first" || fail "1 run: '$out'"
ev $((T0 - 60)) turn_started >> "$SD/s1/events.jsonl"
out="$(rd spl_wd_grok_turn_err 77)"
[[ "$out" == "$((T0 - 300))" ]] && pass "1 a new turn still running after the error: the first error still" || fail "1 running: '$out'"
ev $((T0 - 30)) turn_ended completed >> "$SD/s1/events.jsonl"
out="$(rd spl_wd_grok_turn_err 77)"
[[ "$out" == none ]] && pass "1 a completed turn after the error: none" || fail "1 completed: '$out'"
{ ev $((T0 - 20)) turn_ended error; ev $((T0 - 10)) turn_ended cancelled; } >> "$SD/s1/events.jsonl"
out="$(rd spl_wd_grok_turn_err 77)"
[[ "$out" == none ]] && pass "1 a cancelled turn after the error: none" || fail "1 cancelled: '$out'"
{ ev $((T0 - 5)) permission_requested run_terminal_command; } >> "$SD/s1/events.jsonl"
out="$(rd spl_wd_grok_read 77)"
[[ "$out" == "$((T0 - 5)) run_terminal_command"$'\t'none ]] && pass "1 one read: '<perm>\\t<err>'" || fail "1 read: '$out'"
out="$(rd spl_wd_grok_perm 77)"
[[ "$out" == "$((T0 - 5)) run_terminal_command" ]] && pass "1 spl_wd_grok_perm unchanged" || fail "1 perm: '$out'"
seat 78 claude
out="$(rd spl_wd_grok_turn_err 78)"
[[ -z "$out" ]] && pass "1 a comm that is not grok: nothing" || fail "1 not grok: '$out'"

# ---- 2. S1 --------------------------------------------------------------------
# s1ctx NAME ERR_AGE PROG_AGE: a lane's ctx, no heartbeat, empty inbox, a
# grok transcript (the claude shape spl_lease_transcript_tail writes) whose
# last progress is PROG_AGE s old, its turn ended on an error ERR_AGE s ago
s1ctx() {
  C="$T/ctx/$1"; mkdir -p "$C"; echo "$T0" > "$C/now"; : > "$C/inbox"
  echo "$((T0 - $2))" > "$C/grok_turn_err"
  { jq -cn --arg t "$(iso $((T0 - $3)))" '{timestamp: $t, grok: "agent_message_chunk", type: "assistant"}'
    jq -cn --arg t "$(iso $((T0 - $2 - 1)))" '{timestamp: $t, grok: "user_message_chunk", type: "user", message: {content: ""}}'
  } > "$C/transcript"
}
s1() { WD_CTX="$C" bash "$SIT/s1.sh" g-901 77 %1 2>/dev/null; }
s1ctx dead 200 210; out="$(s1)"
[[ "$out" == "HIT S1 age=200 turn_error"* ]] && pass "2 S1 hits an error turn 200 s ago, no progress since ($out)" || fail "2 S1 dead: '$out'"
s1ctx recovered 400 200; out="$(s1)"
[[ -z "$out" ]] && pass "2 control: an error 400 s ago, progress 200 s after it (not fresh) -> no hit" || fail "2 S1 recovered: '$out'"
s1ctx young 60 400; out="$(s1)"
[[ -z "$out" ]] && pass "2 an error 60 s ago (last progress 400 s ago), under WD_TURN_ERR_WAIT: no hit" || fail "2 S1 young: '$out'"
s1ctx spin 200 210; echo 5 > "$C/spin_age"; out="$(s1)"
[[ -z "$out" ]] && pass "2 a moving spinner: no hit" || fail "2 S1 spin: '$out'"
s1ctx wait 200 210; out="$(WD_TURN_ERR_WAIT=300 s1)"
[[ -z "$out" ]] && pass "2 WD_TURN_ERR_WAIT=300: no hit at 200 s" || fail "2 S1 wait: '$out'"
s1ctx seat 200 210; echo x > "$C/seat"; out="$(s1)"
[[ "$out" == "HIT S1 age=200 turn_error"* ]] && pass "2 a seat with no held job hits too" || fail "2 S1 seat: '$out'"
s1ctx none 200 210; rm -f "$C/grok_turn_err"; out="$(s1)"
[[ -z "$out" ]] && pass "2 no grok_turn_err (a claude seat, a clean grok turn): no hit" || fail "2 S1 none: '$out'"

# ---- 3. the act ---------------------------------------------------------------
# act AGE: what spl_wd_act does on an S1 HIT of that age (ring and takeover stubbed)
act() {
  ( export SPOOL_ROOT="$T/spool" WD_DIR="$T/wd" WD_JOB_WAIT=120; mkdir -p "$WD_DIR"
    source "$RUN/spl-watchdog.func.sh" >/dev/null 2>&1
    spl_wd_s1_limit() { return 1; }
    spl_wd_once() { echo "once $3"; }
    spl_wd_act g-901 S1 "age=$1 turn_error: its grok turn ended on an error" %1 "$T0" "$T/ctx/dead" ) 2>/dev/null
}
out="$(act 200)"
[[ "$out" == "once ring" ]] && pass "3 age 200: a ring (the wake)" || fail "3 act 200: '$out'"
out="$(act 300)"
[[ "$out" == "once takeover" ]] && pass "3 age 300 >= 2 x WD_JOB_WAIT: a takeover (the wake did not take)" || fail "3 act 300: '$out'"

# ---- 4. the gather ------------------------------------------------------------
gather() {
  local id="$1" pid="$2" ctx="$T/g/$1"; mkdir -p "$ctx" "$T/tick" "$T/spool/$1/inbox"
  printf '%s 1 600 grok\n' "$pid" > "$T/tick/ps"
  ( export SPOOL_ROOT="$T/spool" LEASE_PROC_ROOT="$R" SPOOL_OWNER_HOP_CMD=false
    source "$RUN/spl-watchdog.func.sh" && spl_wd_gather "$id" "$pid" "" "$T0" "$T/tick" "$ctx" ) >/dev/null 2>&1
  cat "$ctx/grok_turn_err" 2>/dev/null
}
rm -rf "$SD"; { ev $((T0 - 250)) turn_started; ev $((T0 - 240)) turn_ended error; } | session s3
out="$(gather g-901 77)"
[[ "$out" == "$((T0 - 240))" ]] && pass "4 the gather writes grok_turn_err for a grok pid" || fail "4 gather error: '$out'"
ev $((T0 - 10)) turn_ended completed >> "$SD/s3/events.jsonl"
out="$(gather g-902 77)"
[[ -z "$out" ]] && pass "4 the next turn completed: grok_turn_err is empty" || fail "4 gather completed: '$out'"

echo
(( fails == 0 )) && { echo "wd-grok-turn-err: all passed"; exit 0; }
echo "wd-grok-turn-err: $fails failed"; exit 1
