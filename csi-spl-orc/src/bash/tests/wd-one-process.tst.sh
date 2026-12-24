#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the watchdog's situation scripts in one bash per agent (SPL-9424,
# spec 206 port slice 2): features/watchdog/run-situations.sh runs the same
# sN.sh files, with the reads they share done once. The verdict of every
# script must stay what one bash per script prints.
#   1. parity: over every pane fixture x a set of agent states (no heartbeat,
#      idle, working, a tool past its cap, a loop, an API error, a typed and a
#      refused poke, a folded box, a held seat, odd heartbeats), out.s1..s9 of
#      the runner = each script run by its own bash, file by file, with the
#      S7 words the watchdog passes; each of S1..S9 hits at least once
#   2. a tick of do_spl_watchdog: the runner is called once per agent, and the
#      verdict lines are those of WD_ONE_PROC=0
#   3. a runner that fails (rc 3), or answers another probe: one bash per
#      script, the same verdict lines; wd.log names the failed one
#   4. FR-014: a script that never ends is cut by the one timeout; the other
#      scripts of that agent keep their verdicts
#   5. red control: a runner that plants ONE wrong verdict is caught by the
#      comparison of case 1, which names the file
#------------------------------------------------------------------------------
# shellcheck disable=SC2016 # the stubs read $T when they run
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
FX="$TEST_DIR/fixtures/wd-situations"
WDF="$PROJ_ROOT/src/bash/features/watchdog"
RUN="$WDF/run-situations.sh"
T0=1800000000
export T SPOOL_ROOT="$T/spool" WD_BOX=box1
S="$SPOOL_ROOT"
mkdir -p "$T/bin" "$T/tmux" "$T/proc" "$S/dispatch" "$S/peer" "$T/c"
iso() { date -u -d "@$((T0 - $1))" +%FT%TZ; }

# ---- the states: one function per state fills the ctx dir $1 ------------------
A700="$(iso 700)" A4000="$(iso 4000)" A20="$(iso 20)" A2000="$(iso 2000)"
hb() { printf '{"id":"c-901","pid":4001,"harness":"claude",%s}\n' "$2" > "$1/heartbeat"; }
said() { printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"done"}]}}\n' "$2" > "$1/transcript"; }
st_bare() { :; }
st_idle() { hb "$1" "\"state\":\"idle\",\"ts\":\"$A20\",\"progress_ts\":\"$A20\",\"turn_since\":\"$A700\""; said "$1" "$A20"; }
st_job() { hb "$1" "\"state\":\"idle\",\"ts\":\"$A700\",\"progress_ts\":\"$A700\""; said "$1" "$A700"; echo "$((T0 - 300)) m1.json task c-001" > "$1/inbox"; echo "$A2000 note" > "$1/input_log"; }
st_tool() { hb "$1" "\"state\":\"in-tool\",\"tool\":\"Bash\",\"tool_since\":\"$A4000\",\"ts\":\"$A4000\",\"progress_ts\":\"$A4000\""; }
st_loop() { local c="{\"sig\":\"a\",\"res\":\"b\",\"ts\":\"$A20\"}"; hb "$1" "\"state\":\"working\",\"ts\":\"$A20\",\"turn_since\":\"$A700\",\"calls\":[$c,$c,$c,$c,$c,$c]"; }
st_api() { hb "$1" "\"state\":\"idle\",\"ts\":\"$A20\",\"api_error\":\"You've hit your session limit\\nresets 3pm\""; }
st_typed() { hb "$1" "\"state\":\"idle\",\"ts\":\"$A4000\",\"turn_since\":\"$A4000\""; said "$1" "$A4000"; echo "$A4000 UserPromptSubmit" > "$1/hblog"; printf '%s note\n%s poke\n' "$A4000" "$A2000" > "$1/input_log"; echo 3000 > "$1/pane_age"; }
st_refused() { st_typed "$1"; echo "$A2000 refused-note" > "$1/input_log"; echo "$((T0 - 2001)) m1.json task c-001" > "$1/inbox"; }
st_folded() { hb "$1" "\"state\":\"idle\",\"ts\":\"$A20\""; echo '[Pasted text #3 +2 lines]' > "$1/input"; echo 300 > "$1/input_age"; printf '%s\tc-901\t%%1\n' "$((T0 - 300))" > "$1/last_poke"; }
st_held() { st_job "$1"; echo m1 > "$1/held"; echo c-901 > "$1/seat"; }
st_dead() { echo bash > "$1/fg"; echo bash > "$1/tree"; echo "$((T0 - 60))" > "$1/rebirth"; }
st_silent() { said "$1" "$A20"; }
st_odd() { printf '{"state":"idle","ts":"%s"}\n{"state":"in-tool"}\n' "$A20" > "$1/heartbeat"; printf '\0\0\0%s note\n2026-02-30T00:00:00Z note\n%s\n' "$A2000" "$A700" > "$1/input_log"; printf 'a\0b\n' > "$1/input"; }
st_quote() { hb "$1" "\"state\":\"in-tool\",\"tool\":\"it's \$(touch $T/pwned)\",\"x'y\":\"\$(touch $T/pwned)\",\"tool_since\":\"2027-01-15 01:00:00 UTC\",\"ts\":null"; }
STATES="bare idle job tool loop api typed refused folded held dead silent odd quote"

ctxs() {  # ctxs DIR: a ctx dir per state x pane fixture
  local st f c
  for st in $STATES; do
    for f in "$FX"/*.pane; do
      # the job, tool, ... states need no screen of every kind: one idle, one busy
      case "$st:${f##*/}" in bare:*|idle:*|typed:*|*:idle.pane|*:working.pane) ;; *) continue ;; esac
      c="$1/$st.$(basename "$f" .pane)"; mkdir -p "$c"
      echo "$T0" > "$c/now"; cp "$f" "$c/pane"; echo 3600 > "$c/proc_age"; echo claude > "$c/proc_comm"; echo claude > "$c/tree"
      "st_$st" "$c"
    done
  done
}
# the S7 words, from the watchdog's own function
words="$(PROJ_PATH="$PROJ_ROOT" bash -c 'source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
  _spl_wd_deps; declare -F spl_lease_modal_res >/dev/null || source "$SPL_WD_RUN_DIR/spl-dispatch-lease.func.sh"
  spl_wd_one_probe; echo "$WD_ONE|$WD_S7_WORDS"' 2>/dev/null)"
[[ "$words" == '1|'*'trust the files'*'compacting earlier'* ]] && pass "0 the probe answers and the S7 words hold the lease's titles" ||
  fail "0 probe and words: '$words'"
words="${words#*|}"
one() {  # one DIR RUNNER: every ctx of DIR through the runner
  local c p
  for c in "$1"/*/; do
    p=4001; [[ "$c" == */dead.* ]] && p=-
    WD_CTX="${c%/}" WD_S7_WORDS="$words" bash "$2" "$WDF/situations" c-901 "$p" %1 s1 s2 s3 s4 s5 s6 s7 s8 s9
  done
}
each() {  # each DIR: the same, one bash per script
  local c p k
  for c in "$1"/*/; do
    p=4001; [[ "$c" == */dead.* ]] && p=-
    for k in 1 2 3 4 5 6 7 8 9; do
      WD_CTX="${c%/}" bash "$WDF/situations/s$k.sh" c-901 "$p" %1 > "$c/out.s$k" 2>/dev/null </dev/null &
    done
    wait
  done
}
same_out() { diff -r "$1" "$2"; }

# 1. parity
ctxs "$T/c/one"; cp -r "$T/c/one" "$T/c/each"; cp -r "$T/c/one" "$T/c/bad"
one "$T/c/one" "$RUN"; each "$T/c/each"
n="$(find "$T/c/one" -name 'out.s*' | wc -l)"
if d="$(same_out "$T/c/one" "$T/c/each")" && (( n > 0 && n == 9 * $(find "$T/c/one" -mindepth 1 -maxdepth 1 | wc -l) )); then
  pass "1 parity: $n verdict files are the same, one process vs one bash per script"
else fail "1 parity ($n files): $d"; fi
miss=""
for k in 1 2 3 4 5 6 7 8 9; do cat "$T"/c/each/*/out.s"$k" | grep "^HIT S$k " >/dev/null || miss+=" S$k"; done
[[ -z "$miss" ]] && pass "1b the cases reach every rule: S1..S9 each hit" || fail "1b no case hits:$miss"
[[ ! -e "$T/pwned" ]] && pass "1c a heartbeat's text is never run" || fail "1c a heartbeat value was executed"

# 2..4. a tick over three agents
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\ncat "$T/ps"\n' > "$T/bin/ps"
printf '#!/usr/bin/env bash\ntrue\n' > "$T/bin/noop"
cat > "$T/bin/tmux" <<'STUB'
#!/usr/bin/env bash
cmd="$1"; shift; tgt=""
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -F) shift 2 ;; *) shift ;; esac; done
case "$cmd" in list-panes) cat "$T/tmux/panes" ;; capture-pane) cat "$T/tmux/screen.$tgt" ;; esac
STUB
printf '#!/bin/bash\n[[ "$1" == --probe ]] || echo x >> "$T/runs"\nexec bash "%s" "$@"\n' "$RUN" > "$T/bin/count.sh"
printf '#!/bin/bash\n[[ "$1" == --probe ]] && { echo "wd-situations 1"; exit 0; }\nexit 3\n' > "$T/bin/fail.sh"
printf '#!/bin/bash\necho "wd-situations 0"\n' > "$T/bin/old.sh"
printf '#!/bin/bash\nbash "%s" "$@"; [[ "$WD_CTX" != */bad/job.idle ]] || echo "HIT S6 poke=1 planted" > "$WD_CTX/out.s6"\n' "$RUN" > "$T/bin/bad.sh"
chmod +x "$T/bin/"*
k=0; : > "$T/ps"; : > "$T/tmux/panes"
for scr in idle modal-default-mode trust; do
  k=$((k + 1)); mkdir -p "$S/c-90$k/inbox" "$T/proc/400$k"
  printf '%%%s\t500%s\t$1\tc-90%s@box1 a lane\tclaude\t@%s\n' "$k" "$k" "$k" "$k" >> "$T/tmux/panes"
  printf '500%s 1 3600 sh\n400%s 500%s 3600 claude\n' "$k" "$k" "$k" >> "$T/ps"
  cp "$FX/$scr.pane" "$T/tmux/screen.%$k"; printf 'SPOOL_AGENT_ID=c-90%s\0' "$k" > "$T/proc/400$k/environ"
done
wd() {  # wd [env...]: one tick on a fresh state dir; its verdict lines
  rm -rf "$S/dispatch"; mkdir -p "$S/dispatch"
  env PROJ_PATH="$PROJ_ROOT" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" LOGIN_STATE_DIR="$T/no" WD_PS_CMD="$T/bin/ps" \
    ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/noop" WD_TAKEOVER_CMD="$T/bin/noop" LEASE_TRANSCRIPT_CMD="$T/bin/noop" LEASE_NOW="$T0" \
    WD_TICKS=1 WD_TICK=100 DRY_RUN=1 WD_GO_GATHER=0 WD_SCRIPT_TIMEOUT=60 "$@" bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1 | grep -E '^c-90[0-9] '
}
v0="$(wd WD_ONE_PROC=0 WD_ONE_RUN="$T/bin/count.sh")"
[[ ! -e "$T/runs" && "$(grep -c 'HIT S7' <<<"$v0")" == 2 ]] || fail "2 setup: WD_ONE_PROC=0 used the runner, or no S7: $v0"
v="$(wd WD_ONE_RUN="$T/bin/count.sh")"; c="$(grep -c . "$T/runs" 2>/dev/null)"
[[ "$v" == "$v0" && "$c" == 3 ]] && pass "2 a tick: one runner per agent (3), the verdict lines of WD_ONE_PROC=0" ||
  fail "2 a tick: $c runner(s), $v | $v0"
v="$(wd WD_ONE_RUN="$T/bin/fail.sh")"; l="$(grep -c 'run-situations.sh rc=3' "$S/dispatch/wd.log")"
[[ "$v" == "$v0" && "$l" == 3 ]] && pass "3 a runner that fails: one bash per script, same verdicts, wd.log names it" || fail "3 failed runner: $l line(s), $v"
v="$(wd WD_ONE_RUN="$T/bin/old.sh")"
[[ "$v" == "$v0" ]] && pass "3b another probe answer: one bash per script, same verdicts" || fail "3b older runner: $v"
mkdir -p "$T/sit"; printf 'exec sleep 300\n' > "$T/sit/s1.sh"; printf 'echo "HIT S5 kept $0 $*"\n' > "$T/sit/s5.sh"
v="$(wd WD_SITUATIONS="$T/sit" WD_SCRIPT_TIMEOUT=2 WD_ONE_RUN="$T/bin/count.sh")"
[[ "$(grep -c "HIT S5 kept $T/sit/s5.sh c-90[1-3] 400[1-3] %[1-3]" <<<"$v")" == 3 ]] &&
  pass "4 FR-014: the hung s1 is cut, s5 keeps its verdict on all 3 agents, with its own \$0 and arguments" || fail "4 hung script: $v"

# 5. red control
one "$T/c/bad" "$T/bin/bad.sh"
if d="$(same_out "$T/c/bad" "$T/c/each")"; then fail "5 control: a planted verdict passed: the comparison is blind"
else [[ "$(grep -c '^diff ' <<<"$d")" == 1 && "$d" == *job.idle/out.s6* ]] && pass "5 control: the one planted verdict (job.idle/out.s6) is caught" ||
  fail "5 control: the diff names something else: $d"; fi

[[ $fails -eq 0 ]] && echo "PASS: all wd-one-process.tst.sh assertions" || echo "FAIL: $fails wd-one-process.tst.sh assertion(s)"
exit $((fails > 0))
