#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7950. On 2026-12-14 00:25Z the box watchdog's tool cap (900 s)
#          cut g-836, an R7, in the middle of a gate run and took it over;
#          the iac suite alone can take 1470 s. The takeover also left the old
#          gate's process tree running, orphaned under init (pid 511530).
#          Real processes in a sandbox, nothing of the fleet: a stub harness
#          (a copy of bash named `claude`) runs a stub gate or a stub tool,
#          each sleeping 1500 s; the clock is the context dir's `now`.
#   1. a 1500 s stub gate (`bash <run> -a do_check_pre_push`, and a suite,
#      `bash run-all-tests.sh`) under the harness: spl_wd_gate_run, the gather's gate read,
#      names it; S4 prints HELD, no HIT; S1 with a job waiting: no HIT
#   2. control: a 1500 s stub tool that is not a gate (`bash -c sleep`):
#      no gate read; S4 and S1 still HIT
#   3. a takeover's retire (spl_wdt_kill, the RETIRE of do_spl_wd_takeover
#      and do_spl_agent_restart) leaves no process of the old harness's
#      tree; control: a process outside that tree is untouched
#   4. one definition: the rotation's gate pattern is spl_gate_re, and the
#      watchdog's adds only the suite and review-ready
#   5. S9: a note typed 1200 s ago, no progress for 1500 s, the pane still:
#      behind a 1500 s gate S9 waits, no HIT; control: behind a plain tool
#      past its cap S9 hits
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="$PROJ_ROOT/src/bash/features/watchdog/situations"
RUN="$PROJ_ROOT/src/bash/run"
T0=1800000000
iso() { date -u -d "@$1" +%FT%TZ; }
mkdir -p "$T/bin" "$T/ctx"
cp "$(command -v bash)" "$T/bin/claude"
printf '#!/usr/bin/env bash\nsleep 1500\n' > "$T/bin/run"
printf '#!/usr/bin/env bash\nsleep 1500\n' > "$T/bin/run-all-tests.sh"
chmod +x "$T/bin/run" "$T/bin/run-all-tests.sh"

# tree_of PID: "<pid> <start>" of PID and every process under it
tree_of() {
  find /proc -maxdepth 2 -path '/proc/[0-9]*/stat' -print0 2>/dev/null | { xargs -0 -r cat 2>/dev/null || true; } |
    awk -v top="$1" '/^[0-9]+ \(/ {p = $1; sub(/^.*\) /, ""); par[p] = $2; st[p] = $20}
      END {q[1] = top; n = 1; print top, st[top]
        for (i = 1; i <= n; i++) for (c in par) if (par[c] == q[i]) {q[++n] = c; print c, st[c]}}'
}
# same PID START: that very process still runs (not a reused pid, not a zombie)
same() { local l; { read -r l < "/proc/$1/stat"; } 2>/dev/null || return 1; l="${l##*) }"; read -r -a f <<<"$l"; [[ "${f[0]}" != Z && "${f[19]}" == "$2" ]]; }
# every process this test started, by pid and start time: the EXIT trap ends
# the ones left, each by its own pid
: > "$T/started"
cleanup() { local p s; while read -r p s; do same "$p" "$s" && kill -KILL "$p" 2>/dev/null; done < "$T/started"; rm -rf "$T"; }
trap cleanup EXIT

# harness NAME CMD: a stub harness running CMD; HP its pid, once two
# levels of children are up (the call and its sleep)
harness() {
  "$T/bin/claude" -c "$2" > /dev/null 2>&1 &
  HP=$!
  disown "$HP"
  wait_event 10 deep "$HP" || true
  tree_of "$HP" >> "$T/started"
}
# deep PID: a sleep runs two levels under PID
deep() {
  local p c
  while read -r p _; do
    c=""; { read -r c < "/proc/$p/comm"; } 2>/dev/null
    [[ "$c" == sleep ]] && return 0
  done < <(tree_of "$1" | sed 1d)
  return 1
}

# ctx NAME PID: the context dir the watchdog gathers for a stub c-900 whose
# heartbeat says a Bash call runs since 1500 s, one job waiting 300 s
ctx() {
  C="$T/ctx/$1"; mkdir -p "$C"; echo "$T0" > "$C/now"
  jq -n --arg p "$2" --arg s "$(iso $((T0 - 1500)))" \
    '{v: 1, id: "c-900", pid: ($p | tonumber), state: "in-tool", ts: $s, progress_ts: $s, tool: "Bash", tool_since: $s, api_error: null, calls: []}' > "$C/heartbeat"
  echo "$((T0 - 300)) job.json task c-001" > "$C/inbox"
  ps -e -o pid=,ppid=,etimes=,comm= > "$C/ps"
  ( source "$RUN/spl-watchdog.func.sh" && spl_wd_gate_run "$2" "$C/ps" ) > "$C/gate" 2>/dev/null
}
s() { WD_CTX="$C" bash "$SIT/$1.sh" c-900 "$2" - 2>/dev/null; }

# ---- 1. a 1500 s gate is not cut -----------------------------------------------
harness gate "bash '$T/bin/run' -a do_check_pre_push & wait"
G=$HP; ctx gate "$G"
grep -q -- "-a do_check_pre_push" "$C/gate" && pass "1 the gather names the gate under the harness: $(cut -c1-80 "$C/gate")" || fail "1 no gate read: '$(cat "$C/gate")'"
out="$(s s4 "$G")"
[[ "$out" == "S4 HELD "* && "$out" == *do_check_pre_push* ]] && pass "1 S4: a 1500 s gate is held, no HIT ($out)" || fail "1 S4 on a gate: '$out'"
out="$(s s1 "$G")"
[[ "$out" != HIT* ]] && pass "1 S1: a job waits 300 s behind a 1500 s gate, no HIT" || fail "1 S1 on a gate: '$out'"
harness suite "bash '$T/bin/run-all-tests.sh' & wait"
ctx suite "$HP"
out="$(s s4 "$HP")"
[[ "$out" == "S4 HELD "* && "$out" == *run-all-tests* ]] && pass "1 S4: a 1500 s module suite is held, no HIT" || fail "1 S4 on a suite: '$out'"

# ---- 2. control: a 1500 s tool that is no gate is still cut --------------------
harness tool "bash -c 'sleep 1500; :' & wait"
N=$HP; ctx tool "$N"
[[ ! -s "$C/gate" ]] && pass "2 control: no gate read under a plain tool" || fail "2 gate read: '$(cat "$C/gate")'"
out="$(s s4 "$N")"
[[ "$out" == "HIT S4 "* ]] && pass "2 control: S4 cuts a 1500 s plain tool ($out)" || fail "2 S4 control: '$out'"
out="$(s s1 "$N")"
[[ "$out" == "HIT S1 "* ]] && pass "2 control: S1 hits the waiting job behind it" || fail "2 S1 control: '$out'"

# ---- 5. S9 waits behind a gate, not behind a plain tool ------------------------
# s9ctx NAME: the context dir of NAME made S9-ready: a claude heartbeat whose
# turn began 1600 s ago, a note typed 1200 s ago, the pane still since then
s9ctx() {
  C="$T/ctx/$1"
  jq --arg s "$(iso $((T0 - 1600)))" '. + {harness: "claude", turn_since: $s}' "$C/heartbeat" > "$C/hb.tmp" && mv "$C/hb.tmp" "$C/heartbeat"
  echo "$(iso $((T0 - 1200))) note" > "$C/input_log"
  echo 1300 > "$C/pane_age"
  echo working > "$C/pane"
}
s9() { WD_CTX="$C" WD_STUCK_MIN=10 bash "$SIT/s9.sh" c-900 "$1" - 2>/dev/null; }
s9ctx gate; out="$(s9 "$G")"
[[ -z "$out" ]] && pass "5 S9: a note waits 1200 s behind a 1500 s gate, no HIT" || fail "5 S9 on a gate: '$out'"
s9ctx tool; out="$(s9 "$N")"
[[ "$out" == "HIT S9 "* ]] && pass "5 control: S9 hits behind a 1500 s plain tool ($out)" || fail "5 S9 control: '$out'"

# ---- 3. a takeover leaves no process of the old tree ---------------------------
sleep 1500 & O=$!; disown "$O"; echo "$O $(tree_of "$O" | awk 'NR == 1 {print $2}')" >> "$T/started"
mapfile -t old < <(tree_of "$G")
(( ${#old[@]} >= 3 )) && pass "3 the gate harness's tree has ${#old[@]} processes" || fail "3 tree too small: ${old[*]}"
rc=0; ( export ROTATE_KILL=kill ROTATE_TERM_WAIT=5; source "$RUN/spl-wd-takeover.func.sh" && spl_wdt_kill "$G" ) || rc=$?
left=""; for l in "${old[@]}"; do same "${l%% *}" "${l#* }" && left+=" ${l%% *}"; done
[[ "$rc" == 0 && -z "$left" ]] && pass "3 spl_wdt_kill: rc 0, no process of the old tree left" || fail "3 rc=$rc, left:$left"
kill -0 "$O" 2>/dev/null && pass "3 control: a process outside the tree is untouched" || fail "3 control: $O was killed"

# ---- 4. one definition ---------------------------------------------------------
re="$(source "$RUN/spl-gate-re.func.sh" && spl_gate_re)"; wdre="$(source "$RUN/spl-gate-re.func.sh" && spl_wd_gate_re)"
[[ "$re" == 'do_check_pre_push|git push' && "$wdre" == "$re|run-all-tests|do_spl_review_ready" ]] && pass "4 spl_wd_gate_re = spl_gate_re + the suite and review-ready" || fail "4 '$re' / '$wdre'"
n="$(grep -rlE 'do_check_pre_push\|git push' "$RUN" | grep -cv spl-gate-re.func.sh)"
[[ "$n" == 0 ]] && pass "4 the gate pattern is written only in spl-gate-re.func.sh" || fail "4 $n other file(s) carry the pattern"

echo
(( fails == 0 )) && { echo "wd-gate-hold: all passed"; exit 0; }
echo "wd-gate-hold: $fails failed"; exit 1
