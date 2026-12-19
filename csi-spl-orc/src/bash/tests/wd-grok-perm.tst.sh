#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8612. A grok seat started in bypass mode still waits on a
#          permission card: grok 1.0.116 shows "A permission rule may apply
#          to this action, so always-approve leaves it to you." for a shell
#          command it cannot split ($(...), a multi-line script) while a
#          Bash rule is loaded (the fleet's force-push deny rules in
#          ~/.claude/settings.json). Nobody answers; grok denies it ~1000 s
#          later, and the watchdog saw it only at S4's 15 min tool cap
#          (g-927 2026-12-19: 10:45:10Z permission_requested, resolved
#          deny wait_ms 966648). Fixtures only: a fake /proc and a grok
#          home under $T, nothing of the fleet.
#   1. spl_wd_grok_perm reads the seat's events.jsonl: an open
#      permission_requested -> "<epoch> <tool>"; resolved -> none; two
#      parallel requests of one tool, one resolved -> the other is open; a
#      turn_ended closes all; the session active_sessions.json names wins
#      over a newer one of the cwd; a comm that is not grok -> nothing
#   2. S4: a prompt open 300 s > the 180 s cap hits, with no heartbeat at
#      all; open 100 s: no hit; a gate under the harness: HELD, no hit;
#      WD_GROK_PERM_MAX=600: no hit
#   3. spl_wd_grok_perm_max: the env wins, else the cnf key, else 180; the
#      repo cnf says 180; a value that is no number -> 180 and a WARN
#   4. the gather (spl_wd_gather) writes grok_perm for a grok pid with an
#      open prompt, and none for a resolved one
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="${WD_GROK_PERM_SIT:-$PROJ_ROOT/src/bash/features/watchdog/situations}"
RUN="$PROJ_ROOT/src/bash/run"
T0=1797715800   # 2026-12-19T21:30:00Z
iso() { date -u -d "@$1" +%FT%T.000Z; }
R="$T/proc" H="$T/home" W=/work/g-901
SD="$H/.grok/sessions/$(jq -rn --arg c "$W" '$c | @uri')"

# seat PID COMM: a fake /proc entry of a harness in $W with HOME=$H
seat() {
  mkdir -p "$R/$1"; echo "$2" > "$R/$1/comm"; ln -sfn "$W" "$R/$1/cwd"
  printf 'HOME=%s\0SPOOL_AGENT_ID=g-901\0' "$H" > "$R/$1/environ"; : > "$R/$1/cmdline"
}
# ev T TYPE [TOOL [DECISION]]: one events.jsonl line at epoch T
ev() {
  jq -cn --arg ts "$(iso "$1")" --arg ty "$2" --arg tl "${3:-}" --arg d "${4:-}" \
    '{ts: $ts, type: $ty} + (if $tl == "" then {} else {tool_name: $tl} end) + (if $d == "" then {} else {decision: $d, wait_ms: 1} end)'
}
# session SID: write stdin as SID's events.jsonl
session() { mkdir -p "$SD/$1"; cat > "$SD/$1/events.jsonl"; }
perm() { ( source "$RUN/spl-wd-grok-perm.func.sh" && LEASE_PROC_ROOT="$R" spl_wd_grok_perm "$1" ) 2>/dev/null; }

# ---- 1. the reader ------------------------------------------------------------
seat 77 grok
# the g-927 shape: one call allowed, the next requested and never resolved
{ ev $((T0 - 300)) turn_started; ev $((T0 - 300)) permission_requested run_terminal_command
  ev $((T0 - 300)) permission_resolved run_terminal_command allow
  ev $((T0 - 300)) phase_changed; ev $((T0 - 300)) permission_requested run_terminal_command; } | session s1
out="$(perm 77)"
[[ "$out" == "$((T0 - 300)) run_terminal_command" ]] && pass "1 an open permission_requested: '$out'" || fail "1 open: '$out'"
ev $((T0 - 2)) permission_resolved run_terminal_command deny >> "$SD/s1/events.jsonl"
out="$(perm 77)"
[[ "$out" == none ]] && pass "1 resolved: none" || fail "1 resolved: '$out'"
# parallel: two requests of one tool, one resolved, the other still open
{ ev $((T0 - 400)) permission_requested read_file; ev $((T0 - 400)) permission_requested run_terminal_command
  ev $((T0 - 400)) permission_requested run_terminal_command; ev $((T0 - 399)) permission_resolved read_file allow
  ev $((T0 - 399)) permission_resolved run_terminal_command allow; } | session s1
out="$(perm 77)"
[[ "$out" == "$((T0 - 400)) run_terminal_command" ]] && pass "1 parallel calls: one of two requests still open: '$out'" || fail "1 parallel: '$out'"
ev $((T0 - 1)) turn_ended >> "$SD/s1/events.jsonl"
out="$(perm 77)"
[[ "$out" == none ]] && pass "1 a turn_ended closes every open request" || fail "1 turn_ended: '$out'"
# active_sessions.json names s1 (resolved); a newer session s2 of the cwd has an open one
ev $((T0 - 500)) permission_requested grep | session s2
touch -d "@$T0" "$SD/s2/events.jsonl"; touch -d "@$((T0 - 600))" "$SD/s1/events.jsonl"
out="$(perm 77)"
[[ "$out" == "$((T0 - 500)) grep" ]] && pass "1 no active_sessions.json: the cwd's newest session" || fail "1 newest: '$out'"
jq -n --arg c "$W" '[{pid: 77, session_id: "s1", cwd: $c}]' > "$H/.grok/active_sessions.json"
out="$(perm 77)"
[[ "$out" == none ]] && pass "1 the session active_sessions.json names for the pid wins" || fail "1 active: '$out'"
rm -f "$H/.grok/active_sessions.json"
seat 78 claude
out="$(perm 78)"
[[ -z "$out" ]] && pass "1 a comm that is not grok: nothing" || fail "1 not grok: '$out'"

# ---- 2. S4 --------------------------------------------------------------------
# s4ctx NAME AGE [GATE]: a context dir with a grok prompt open AGE s, no heartbeat
s4ctx() {
  C="$T/ctx/$1"; mkdir -p "$C"; echo "$T0" > "$C/now"
  echo "$((T0 - $2)) run_terminal_command" > "$C/grok_perm"
  if [[ -n "${3:-}" ]]; then echo "$3" > "$C/gate"; fi
}
s4() { WD_CTX="$C" bash "$SIT/s4.sh" g-901 77 - 2>/dev/null; }
s4ctx open 300; out="$(s4)"
[[ "$out" == "HIT S4 tool=run_terminal_command permission_prompt since=$((T0 - 300)) open 300 s > cap 180 s"* ]] &&
  pass "2 S4 hits a prompt open 300 s > 180 s, no heartbeat ($out)" || fail "2 S4 open 300 s: '$out'"
s4ctx young 100; out="$(s4)"
[[ -z "$out" ]] && pass "2 S4: open 100 s, under the cap: no hit" || fail "2 S4 young: '$out'"
s4ctx gate 300 "4242 bash run -a do_check_pre_push"; out="$(s4)"
[[ "$out" == "S4 HELD tool=run_terminal_command permission prompt open 300 s"* ]] && pass "2 S4: a gate under the harness holds it" || fail "2 S4 gate: '$out'"
s4ctx open 300; out="$(WD_GROK_PERM_MAX=600 s4)"
[[ -z "$out" ]] && pass "2 S4: WD_GROK_PERM_MAX=600 -> open 300 s is no hit" || fail "2 S4 cap 600: '$out'"
out="$(WD_CTX="$C" bash "$SIT/s4.sh" g-901 - - 2>/dev/null)"
[[ -z "$out" ]] && pass "2 S4: no harness pid, no hit" || fail "2 S4 no pid: '$out'"

# ---- 3. the cap ---------------------------------------------------------------
# cap VAR=VALUE...: spl_wd_grok_perm_max with only those set
cap() { ( unset WD_GROK_PERM_MAX WD_GROK_PERM_CNF; local a; for a in "$@"; do export "${a?}"; done
  source "$RUN/spl-wd-grok-perm.func.sh"; spl_wd_grok_perm_max ) 2>"$T/cap.err"; }
printf 'env:\n  box:\n    grok_cli:\n      permission_prompt_max_sec: 240\n' > "$T/c.yaml"
out="$(cap WD_GROK_PERM_CNF="$T/c.yaml")"
[[ "$out" == 240 ]] && pass "3 the cnf key: 240" || fail "3 cnf: '$out'"
out="$(cap WD_GROK_PERM_CNF="$T/c.yaml" WD_GROK_PERM_MAX=90)"
[[ "$out" == 90 ]] && pass "3 the env wins over the cnf" || fail "3 env: '$out'"
out="$(cap WD_GROK_PERM_CNF="$T/none.yaml")"
[[ "$out" == 180 ]] && pass "3 no cnf: 180" || fail "3 default: '$out'"
out="$(cap WD_GROK_PERM_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
[[ "$out" == 180 ]] && pass "3 the repo cnf: 180" || fail "3 repo cnf: '$out'"
out="$(cap WD_GROK_PERM_MAX=3m)"
[[ "$out" == 180 ]] && grep -q 'WARN WD_GROK_PERM_MAX' "$T/cap.err" && pass "3 '3m' -> 180 and a WARN" || fail "3 bad value: '$out'"

# ---- 4. the gather ------------------------------------------------------------
gather() {
  local id="$1" pid="$2" ctx="$T/g/$1"; mkdir -p "$ctx" "$T/tick" "$T/spool/$1/inbox"
  printf '%s 1 600 grok\n' "$pid" > "$T/tick/ps"
  ( export SPOOL_ROOT="$T/spool" LEASE_PROC_ROOT="$R" SPOOL_OWNER_HOP_CMD=false
    source "$RUN/spl-watchdog.func.sh" && spl_wd_gather "$id" "$pid" "" "$T0" "$T/tick" "$ctx" ) >/dev/null 2>&1
  cat "$ctx/grok_perm" 2>/dev/null
}
rm -rf "$SD"; ev $((T0 - 250)) permission_requested run_terminal_command | session s3
out="$(gather g-901 77)"
[[ "$out" == "$((T0 - 250)) run_terminal_command" ]] && pass "4 the gather writes grok_perm for a grok pid" || fail "4 gather open: '$out'"
ev $((T0 - 10)) permission_resolved run_terminal_command allow >> "$SD/s3/events.jsonl"
out="$(gather g-902 77)"
[[ -z "$out" ]] && pass "4 resolved: grok_perm is empty (no 'none' line)" || fail "4 gather resolved: '$out'"

echo
(( fails == 0 )) && { echo "wd-grok-perm: all passed"; exit 0; }
echo "wd-grok-perm: $fails failed"; exit 1
