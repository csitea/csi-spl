#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the watchdog S1 rule on an agy seat (SPL-7732, spec 093 6.1). On
#          2026-12-11 a-992 was restarted by S1 (wd job 12c83657) while it
#          worked: agy runs `spool recv` without --ack, so the job stays in
#          inbox/, and its heartbeat.json is fed by claude-harness hooks only,
#          so progress_ts never moves. S1 judges "a job that arrived after the
#          last progress"; with no progress known every inbox file is unread.
#          The fix reads the agy pid's own brain log (spl_lease_transcript_tail,
#          comm agy): a MODEL step is progress, a USER_INPUT (a poke) is not.
#          A recv'd file is then older than the progress it caused: read.
#   1. a working agy seat (an unacked recv'd job 300 s old, its brain log's
#      last MODEL step 200 s ago): S1 does NOT hit (RED on master: HIT)
#   2. the conversation from `--conversation <id>` (a restore) beats the
#      cwd's last_conversations.json row
#   3. CONTROL: a truly silent agy seat (old brain log, the job unread): HIT
#   4. CONTROL: a poke written after the job (USER_INPUT) is no progress: HIT
#   5. CONTROL: a claude pid in the same cwd keeps its claude transcript; a
#      claude seat with the same unread job still hits
#   6. an agy log's last turn stays unknown (no false "ok"/"error")
#   7. a MODEL step with status ERROR (a failed call) is no progress: a seat
#      looping on failed calls hits; a DONE step among them still counts
#   9. a MODEL step with status CANCELED (SPL-7825) is no progress either: a
#      seat that only cancels hits; a DONE step beside a CANCELED one counts
# Nothing real is touched: a fake /proc (LEASE_PROC_ROOT), a fake HOME, the
# clock is the context's `now`.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
N=1800000000
G="$T/g"; C1=0f0e7a1c-0000-4000-8000-000000000001; C2=0f0e7a1c-0000-4000-8000-000000000002
mkdir -p "$G/proc" "$G/home/.gemini/antigravity-cli/cache" "$G/wt" "$G/spool"
# seat <pid> <comm> [args...]: a live agent in $G/wt whose HOME is $G/home
seat() { local p="$1" c="$2"; shift 2; mkdir -p "$G/proc/$p"; echo "$c" >"$G/proc/$p/comm"
  ln -sfn "$G/wt" "$G/proc/$p/cwd"; printf 'HOME=%s\0SPOOL_AGENT_ID=a-992\0' "$G/home" >"$G/proc/$p/environ"
  { printf '%s\0' "$c"; for a in "$@"; do printf '%s\0' "$a"; done; } >"$G/proc/$p/cmdline"; }
seat 400 agy; seat 401 agy --conversation "$C2"; seat 402 claude
jq -n --arg w "$G/wt" --arg c "$C1" '{($w): $c}' >"$G/home/.gemini/antigravity-cli/cache/last_conversations.json"
# step <ago> <source> <type> [status]: one agy brain-log line
step() { jq -cn --arg t "$(date -u -d @$((N - $1)) +%Y-%m-%dT%H:%M:%SZ)" --arg s "$2" --arg y "$3" --arg st "${4:-DONE}" \
  '{step_index: 0, source: $s, type: $y, status: $st, created_at: $t}'; }
# brain <conv>: the log file of <conv> (stdin)
brain() { mkdir -p "$G/home/.gemini/antigravity-cli/brain/$1/.system_generated/logs"
  cat >"$G/home/.gemini/antigravity-cli/brain/$1/.system_generated/logs/transcript.jsonl"; }
tail_of() { env PROJ_PATH="$PROJ_ROOT" LEASE_TRANSCRIPT_CMD= LEASE_PROC_ROOT="$G/proc" SPOOL_ROOT="$G/spool" bash -c '
  do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"; spl_lease_transcript_tail "$0"' "$1" 2>/dev/null; }
# s1 <pid> <id>: the S1 verdict of <id> under <pid>, its inbox one job 300 s old
s1() { local x="$G/ctx.$1"; rm -rf "$x"; mkdir -p "$x"; echo "$N" >"$x/now"
  echo "$((N - 300)) 1800000000-c-001-aaaaaaaa.json task c-001" >"$x/inbox"
  tail_of "$1" >"$x/transcript"
  WD_CTX="$x" bash "$PROJ_ROOT/src/bash/features/watchdog/situations/s1.sh" "$2" "$1" - 2>&1; }
# 1. working: poke 302 s ago, recv 297 s ago, the answer 200 s ago
{ step 302 USER_EXPLICIT USER_INPUT; step 297 MODEL PLANNER_RESPONSE; step 296 MODEL GENERIC
  step 200 MODEL PLANNER_RESPONSE; step 199 SYSTEM SYSTEM_MESSAGE; } | brain "$C1"
got="$(s1 400 a-992)"
[[ -z "$got" ]] && pass "1. a working agy seat with an unacked recv'd job is not stuck" || fail "1. working agy: '$got'"
got="$(tail_of 400 | jq -r 'select(.type == "assistant") | .timestamp' | tail -1)"
[[ "$got" == "$(date -u -d @$((N - 200)) +%Y-%m-%dT%H:%M:%SZ)" ]] && pass "1. its brain log's last MODEL step is the agy pid's progress" || fail "1. tail: '$got'"
# 2. --conversation wins over the cwd row
step 50 MODEL GENERIC | brain "$C2"
got="$(tail_of 401 | jq -r '.timestamp')"
[[ "$got" == "$(date -u -d @$((N - 50)) +%Y-%m-%dT%H:%M:%SZ)" ]] && pass "2. a restored agy pid reads its --conversation log" || fail "2. conv: '$got'"
# 3. CONTROL: silent, nothing since an hour ago
{ step 3700 USER_EXPLICIT USER_INPUT; step 3600 MODEL PLANNER_RESPONSE; } | brain "$C1"
got="$(s1 400 a-992)"
[[ "$got" == "HIT S1 age=300 inbox 1800000000-c-001-aaaaaaaa.json task c-001 unread 300s, last progress 3600s ago" ]] &&
  pass "3. CONTROL: a silent agy seat with the job unread still hits ($got)" || fail "3. silent: '$got'"
# 4. CONTROL: pokes after the job are no progress
{ step 3600 MODEL PLANNER_RESPONSE; step 250 USER_EXPLICIT USER_INPUT; step 130 USER_EXPLICIT USER_INPUT
  step 120 SYSTEM SYSTEM_MESSAGE; } | brain "$C1"
got="$(s1 400 a-992)"
[[ "$got" == "HIT S1 age=300 inbox"* ]] && pass "4. CONTROL: pokes and system messages are no agy progress ($got)" || fail "4. pokes: '$got'"
# 5. CONTROL: claude unchanged (its project transcript, not the agy log)
cdir="$G/home/.claude/projects/$(printf '%s' "$G/wt" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$cdir"
printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"x"}]}}\n' \
  "$(date -u -d @$((N - 4000)) +%Y-%m-%dT%H:%M:%S.000Z)" >"$cdir/s.jsonl"
step 10 MODEL GENERIC | brain "$C1"
got="$(s1 402 c-951)"
[[ "$got" == "HIT S1 age=300 inbox 1800000000-c-001-aaaaaaaa.json task c-001 unread 300s, last progress 4000s ago" ]] &&
  pass "5. CONTROL: a claude pid in the same cwd reads its claude transcript and still hits ($got)" || fail "5. claude: '$got'"
# 6. last turn unknown for agy
got="$(env PROJ_PATH="$PROJ_ROOT" LEASE_TRANSCRIPT_CMD= LEASE_PROC_ROOT="$G/proc" SPOOL_ROOT="$G/spool" bash -c '
  do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"; spl_lease_last_turn 400' 2>/dev/null)"
x="$G/ctx.400"; got2="$(WD_CTX="$x" bash -c 'source "$1/src/bash/features/watchdog/situations/lib.inc.sh" a-992 400 -; wd_last_turn' _ "$PROJ_ROOT")"
[[ -z "$got" && -z "$got2" ]] && pass "6. an agy log's last turn is unknown (lease and watchdog)" || fail "6. last turn: '$got' / '$got2'"
# 7. failed MODEL calls after the job are no progress
{ step 3600 MODEL PLANNER_RESPONSE; step 250 USER_EXPLICIT USER_INPUT; step 240 MODEL PLANNER_RESPONSE ERROR
  step 100 MODEL GENERIC ERROR; step 30 MODEL PLANNER_RESPONSE ERROR; } | brain "$C1"
got="$(s1 400 a-992)"
[[ "$got" == "HIT S1 age=300 inbox 1800000000-c-001-aaaaaaaa.json task c-001 unread 300s, last progress 3600s ago" ]] &&
  pass "7. an agy seat looping on failed calls hits ($got)" || fail "7. failed calls: '$got'"
{ step 200 MODEL PLANNER_RESPONSE; step 100 MODEL GENERIC ERROR; } | brain "$C1"
got="$(s1 400 a-992)"
[[ -z "$got" ]] && pass "7. CONTROL: a DONE step after the job still counts beside a failed one" || fail "7. done + failed: '$got'"
# 8. S2 on an agy seat: SPOOL pokes and Claude auth/login wording do not false-positive
s2_of() {
  local x="$G/ctx.s2.$1"; rm -rf "$x"; mkdir -p "$x"; echo "$N" >"$x/now"
  cat "$G/proc/$1/comm" >"$x/proc_comm"; tail_of "$1" >"$x/transcript"; cat >"$x/pane"
  WD_CTX="$x" bash "$PROJ_ROOT/src/bash/features/watchdog/situations/s2.sh" "$2" "$1" %9 2>&1
}
step 60 MODEL PLANNER_RESPONSE | brain "$C1"
got="$(printf '> : '\''SPOOL a-992: note from c-001 :: login-check:\n  Login expired · Please run /login; OAuth token has expired :: run: spool recv --as a-992'\''\n\n>\n' | s2_of 400 a-992)"
[[ -z "$got" ]] && pass "8. agy seat with SPOOL poke carrying Claude login/oauth text: no S2" || fail "8. agy poke S2: '$got'"
got="$(printf '  Login expired · Please run /login\n  OAuth token has expired\n>\n' | s2_of 400 a-992)"
[[ -z "$got" ]] && pass "8. agy seat quoting Claude login/oauth text: no S2" || fail "8. agy quote S2: '$got'"
got="$(s2_of 400 a-992 < "$TEST_DIR/fixtures/wd-situations/s2-agy-quota.pane")"
[[ "$got" == "HIT S2 kind=limit pane: Individual quota reached, Resets in 13h53m38s."* ]] &&
  pass "8. CONTROL: agy quota banner still hits S2 ($got)" || fail "8. agy quota: '$got'"
got="$(s2_of 400 a-992 < "$TEST_DIR/fixtures/wd-situations/s2-agy-login.pane")"
[[ "$got" == "HIT S2 kind=auth pane: You are currently not signed in" ]] &&
  pass "8. CONTROL: agy login screen still hits S2 ($got)" || fail "8. agy login: '$got'"
rm -f "$cdir/s.jsonl"
got="$(s2_of 402 c-951 < "$TEST_DIR/fixtures/fleet-lease/login-expired-2026-10-05.pane")"
[[ "$got" == "HIT S2 kind=login pane: Login expired" ]] &&
  pass "8. CONTROL: claude seat with real Login expired screen still hits S2 ($got)" || fail "8. claude S2: '$got'"
# 9. canceled MODEL steps after the job are no progress (SPL-7825)
{ step 3600 MODEL PLANNER_RESPONSE; step 250 USER_EXPLICIT USER_INPUT; step 240 MODEL PLANNER_RESPONSE CANCELED
  step 100 MODEL GENERIC CANCELED; step 30 MODEL PLANNER_RESPONSE CANCELED; } | brain "$C1"
got="$(s1 400 a-992)"
[[ "$got" == "HIT S1 age=300 inbox 1800000000-c-001-aaaaaaaa.json task c-001 unread 300s, last progress 3600s ago" ]] &&
  pass "9. an agy seat whose only recent MODEL steps are CANCELED hits ($got)" || fail "9. canceled: '$got'"
{ step 200 MODEL PLANNER_RESPONSE; step 100 MODEL GENERIC CANCELED; } | brain "$C1"
got="$(s1 400 a-992)"
[[ -z "$got" ]] && pass "9. CONTROL: a DONE step after the job still counts beside a canceled one" || fail "9. done + canceled: '$got'"
(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL PASS"
