#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9182. S2 kind=login was read from a transcript or heartbeat
#          error of any age: g-002 on a standby box kept "HIT S2 kind=login" from a
#          'Login expired' entry ~9215 s old, and the dispatch rotate tried a
#          standby swap (FAIL SPAWN) every minute. The truth is the pane NOW:
#          a transcript or heartbeat login error counts only while it is
#          this process's and at most WD_S2_LOGIN_STALE s (1800) old.
#          Fixtures only (context dirs under $T); nothing of the fleet.
#   1. transcript: a login error 9215 s old, the pane a normal prompt -> no
#      hit (RED on origin/master); the same error 900 s old on a process
#      600 s old -> no hit (RED); controls: the error 60 s old on a process
#      3600 s old -> HIT kind=login transcript; the 9215 s error with the
#      login banner on the pane now -> HIT kind=login pane; a login error
#      followed by a good turn -> no hit; WD_S2_LOGIN_STALE=20000 -> HIT
#   2. heartbeat: api_error 'Login expired', ts 9215 s old, no pane -> no hit
#      (RED); its pid another process's -> no hit (RED); control: ts 30 s
#      old, pid this one -> HIT kind=login heartbeat
#   3. kind=limit keeps its old rule: a limit error 9215 s old -> HIT
#      kind=limit transcript (a parked seat waits for its reset)
# WD_S2_SIT points it at another situations dir (the red run on origin/master).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="${WD_S2_SIT:-$PROJ_ROOT/src/bash/features/watchdog/situations}"
FL="$TEST_DIR/fixtures/fleet-lease"
T0=1800000000   # 2027-01-15T08:00:00Z
iso() { date -u -d "@$1" +%FT%TZ; }

ctx() { C="$T/ctx/$1"; rm -rf "$C"; mkdir -p "$C"; echo "$T0" > "$C/now"; }
run_s2() { WD_CTX="$C" bash "$SIT/s2.sh" c-900 4242 %9; }
# entry <age> <text> [api]: one claude assistant transcript line, <age> s before T0
entry() {
  jq -cn --arg t "$(iso $((T0 - $1)))" --arg x "$2" --arg e "${3:-}" \
    '{type: "assistant", timestamp: $t, message: {role: "assistant", content: [{type: "text", text: $x}]}}
     + (if $e == "" then {} else {isApiErrorMessage: true, error: "authentication_failed"} end)'
}
# hb <ts age> <pid> [api_error]: a heartbeat.json in $C
hb() {
  jq -n --arg ts "$(iso $((T0 - $1)))" --argjson pid "$2" --arg a "${3:-}" \
    '{v: 1, id: "c-900", pid: $pid, state: "idle", ts: $ts, progress_ts: $ts, api_error: (if $a == "" then null else $a end)}' \
    > "$C/heartbeat"
}
prompt_pane() { printf '%s\n' "● Routed." "" "────────" "❯ " "────────" "  ⏵⏵ auto mode on (shift+tab to cycle)" > "$C/pane"; }
is() {  # is <desc> <expected regex or empty>
  local out; out="$(run_s2)"
  if [[ -z "$2" ]]; then [[ -z "$out" ]] && pass "$1" || fail "$1 (got: '$out')"
  else [[ "$out" =~ $2 ]] && pass "$1" || fail "$1 (got: '$out')"; fi
}

# ---- 1: the transcript -------------------------------------------------------
ctx stale; entry 9215 "Login expired · Please run /login" api > "$C/transcript"; prompt_pane
echo 20000 > "$C/proc_age"
is "1 a 'Login expired' entry 9215 s old, a normal prompt on the pane: no S2 (g-002 on a standby box)" ""
WD_S2_LOGIN_STALE=20000 is "1 control: WD_S2_LOGIN_STALE=20000 makes the same entry a verdict" '^HIT S2 kind=login transcript: Login expired'

ctx before; entry 900 "Login expired · Please run /login" api > "$C/transcript"; prompt_pane
echo 600 > "$C/proc_age"
is "1 a login error 900 s old on a harness started 600 s ago (an earlier process's): no S2" ""

ctx fresh; entry 60 "Login expired · Please run /login" api > "$C/transcript"; prompt_pane
echo 3600 > "$C/proc_age"
is "1 control: a login error 60 s old on this process: HIT kind=login transcript" '^HIT S2 kind=login transcript: Login expired'

ctx nowpane; cp "$FL/login-expired-2026-10-05.pane" "$C/pane"
entry 9215 "Login expired · Please run /login" api > "$C/transcript"; echo 20000 > "$C/proc_age"
is "1 control: the stale entry with the login banner on the pane NOW: HIT kind=login pane" '^HIT S2 kind=login pane: Login expired'

ctx good; { entry 9215 "Login expired · Please run /login" api; entry 600 "Routed."; } > "$C/transcript"
cp "$FL/login-expired-2026-10-05.pane" "$C/pane"
is "1 a login error followed by a successful turn: no S2" ""

# ---- 2: the heartbeat --------------------------------------------------------
ctx hbstale; hb 9215 4242 "Login expired · Please run /login"
is "2 heartbeat api_error 'Login expired', ts 9215 s old, no pane: no S2" ""
ctx hbpid; hb 30 4243 "Login expired · Please run /login"
is "2 heartbeat api_error of another pid (an earlier process): no S2" ""
ctx hbfresh; hb 30 4242 "Login expired · Please run /login"
is "2 control: heartbeat api_error 30 s old, this pid: HIT kind=login heartbeat" '^HIT S2 kind=login heartbeat: Login expired'

# ---- 3: kind=limit is not touched --------------------------------------------
ctx limit; entry 9215 "You've hit your session limit · resets 3:20pm (Europe/Helsinki)" api > "$C/transcript"
prompt_pane; echo 20000 > "$C/proc_age"
is "3 control: a limit error 9215 s old still HITs kind=limit transcript (it waits for its reset)" '^HIT S2 kind=limit transcript: '

echo "wd-s2-login-stale: $fails failure(s)"
exit $(( fails > 0 ))
