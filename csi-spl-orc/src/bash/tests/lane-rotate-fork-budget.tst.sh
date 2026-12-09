#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fork cost of one lane-rotate tick per agent (SPL-7556). Measured
# on a box with 17 agents (strace -f, a dry tick, n=3): ~1,170 process forks a
# tick, ~12 per agent in the scan alone (a tmux pane list, a seq and an awk per
# pane hop, three awk and a getconf for the age), and a few more per agent in
# each decision (an awk, a cat, a date, a sed). Counting shims for the commands
# those used sit first on PATH, tmux is a stub that counts its calls, /proc is
# a fake (LEASE_PROC_ROOT):
#   1. the scan of 8 agents: one tmux pane list, no awk, seq, sed, tr, cat or
#      date, at most one getconf; its rows the same as the per-pid helpers'
#   2. a dry tick of 8 young agents execs exactly what a tick of 1 does: the
#      per-agent decision forks no command
#   3. the helpers it replaced read the same: spl_rotate_age / start /
#      pane_of_pid (a comm holding ") ", a short stat line, a gone pid),
#      spl_rotate_human_hold (a two-line file is no hold), ctx_open
#   4. control: the shims count (an awk run under them is seen)
#   5. the busy check (spl_lane_rotate_child_match) of an agent's descendants
#      forks no command per descendant, and prints the same match line
# RED on the tree before SPL-7556 (caca6f945a): the scan of 8 agents 8 tmux,
# 40 awk, 16 sed, 8 tr, 8 seq, 8 getconf, 8 grep; the 8-agent tick 42 awk,
# 21 sed and 7 each of tr, seq, getconf, cat, date, grep and tmux over the
# 1-agent one; the busy check of 9 descendants 7 tr and 14 grep over one of 2.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

S="$T/spool"; D="$S/dispatch"; UP=100000
TCK="$(getconf CLK_TCK)"
cnt="$T/cnt"; shims="$T/shims"; mkdir -p "$cnt" "$shims" "$T/bin"
CMDS="awk sed tr seq getconf cat date grep cut getent id stat"
for b in $CMDS; do
  real="$(command -v "$b")" || { fail "no $b on PATH"; continue; }
  printf '#!/bin/sh\necho %s >>"%s/log"\nexec %s "$@"\n' "$b" "$cnt" "$real" >"$shims/$b"
done
# tmux: one count per call; list-panes prints the panes file (the real cat, not its shim)
printf '#!/bin/sh\necho tmux >>"%s/log"\n[ "$1" = list-panes ] && %s "%s/panes"\nexit 0\n' "$cnt" "$(command -v cat)" "$T" >"$T/bin/tmux"
chmod +x "$shims"/* "$T/bin/tmux"

# count NAME: lines of the shim log that are NAME
count() { local n=0 l; [[ -f "$cnt/log" ]] || { echo 0; return; }; while IFS= read -r l; do [[ "$l" == "$1" ]] && n=$((n + 1)); done <"$cnt/log"; echo "$n"; }
counts() { local b o=""; for b in $CMDS tmux; do o+="$b=$(count "$b") "; done; echo "${o% }"; }

# proc PID AGE-S COMM PPID [ID]: a fake process; an id = an agent environment
proc() {
  local d="$T/proc/$1"; mkdir -p "$d"; echo "$3" >"$d/comm"; printf '%s\0' "$3" >"$d/cmdline"
  if [[ -n "${5:-}" ]]; then printf 'HOME=/x\0SPOOL_AGENT_ID=%s\0' "$5" >"$d/environ"; else printf 'HOME=/x\0' >"$d/environ"; fi
  echo "$1 ($3) S $4 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $(( (UP - $2) * TCK ))" >"$d/stat"
}
# agents N: N young claude agents c-70<i>, each under a pane shell (pid 5<i>)
agents() {
  local i
  rm -rf "$T/proc" "$S"; mkdir -p "$T/proc" "$D"; : >"$T/panes"
  echo "$UP.00 0.00" >"$T/proc/uptime"
  printf 'LEASE_ORCH=c-900\nLEASE_MASTER=c-902\nLEASE_FAILOVER=c-903\nLEASE_FLEET=main\nLEASE_ENV=prd\nLEASE_TENANT=t1\n' >"$D/lease.conf"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\n' "$(id -un)" "$(id -un)" >"$S/box.env"
  for i in $(seq 1 "$1"); do
    proc "5$i" 900 bash 1
    proc "6$i" 600 claude "5$i" "c-70$i"
    proc "7$i" 60 bash "6$i"
    echo "5$i %$i" >>"$T/panes"
    mkdir -p "$S/c-70$i/lifetime" "$S/c-70$i/inbox" "$S/c-70$i/archive"
  done
}

export SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" ROTATE_TMUX="$T/bin/tmux" \
  ROTATE_LANE_PROBE_CMD="echo ok probe fine" ROTATE_LANE_LOGIN_CACHE="$T/no-cache" ROTATE_BOOT_GRACE=0 \
  PROJ_PATH="$PROJ_ROOT" T S
unset SPOOL_AGENT_ID MCP_BOT_AGENT_ID TMUX TMUX_PANE

# in_lib CMD...: CMD in a shell that sourced the lane rotation, the shims first on PATH
in_lib() {
  ( do_log() { echo "$*"; }
    source "$PROJ_ROOT/src/bash/run/spl-lane-rotate.func.sh"
    PATH="$shims:$PATH"; : >"$cnt/log"; "$@" )
}

# --- 4. control -------------------------------------------------------------
: >"$cnt/log"; PATH="$shims:$PATH" awk 'BEGIN {}'
[[ "$(count awk)" == 1 ]] && pass "4 control: an awk under the shims is counted" ||
  fail "4 control: the awk shim counted nothing: every 0 below is blind"

# --- 1. the scan -------------------------------------------------------------
agents 8
rows="$(in_lib spl_lane_rotate_scan | sort)"; c1="$(counts)"
want="$(for i in $(seq 1 8); do echo "c-70$i claude 6$i 600 %$i"; done | sort)"
[[ "$rows" == "$want" ]] && pass "1 the scan of 8 agents: one row each, its age and pane" ||
  fail "1 the scan rows: got '$rows', want '$want'"
[[ "$(count tmux)" == 1 ]] && pass "1 the scan lists the tmux panes once ($c1)" ||
  fail "1 the scan called tmux $(count tmux) times for 8 agents, want 1 ($c1)"
n=0; for b in awk seq sed tr cat date; do n=$(( n + $(count "$b") )); done
(( n == 0 && $(count getconf) <= 1 )) && pass "1 the scan forks no awk, seq, sed, tr, cat or date, getconf at most once" ||
  fail "1 the scan of 8 agents exec'd: $c1 (want awk seq sed tr cat date 0, getconf <= 1)"

# --- 2. the tick: no command per agent --------------------------------------
tick_counts() { agents "$1"; ( DRY_RUN=1 ROTATE_CMD=auto in_lib do_spl_lane_rotate >"$T/tick.$1.out" 2>&1 ); counts; }
t1="$(tick_counts 1)"; t8="$(tick_counts 8)"
grep -q 'lane-rotate@.*agents=8 ' "$T/tick.8.out" && pass "2 the 8-agent tick saw 8 agents" ||
  fail "2 the 8-agent tick: $(tail -n 3 "$T/tick.8.out")"
[[ "$t1" == "$t8" ]] && pass "2 a dry tick of 8 young agents execs what a tick of 1 does ($t8)" ||
  fail "2 per-agent forks in the tick: 1 agent: $t1; 8 agents: $t8"

# --- 3. the same readings ----------------------------------------------------
agents 1
proc 800 120 'a) b' 1
mkdir -p "$T/proc/801"; echo '801 (claude) S 1 1' >"$T/proc/801/stat"
r="$( ( source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"
  echo "age=$(spl_rotate_age 61) start=$(spl_rotate_start 61) up=$(spl_rotate_uptime)"
  echo "paren=$(spl_rotate_age 800) short=[$(spl_rotate_age 801)][$(spl_rotate_start 801)] gone=[$(spl_rotate_age 999)][$(spl_rotate_start 999)]"
  echo "pane=$(spl_rotate_pane_of_pid 71) top=[$(spl_rotate_pane_of_pid 800)]" ))"
want="age=600 start=$(( (UP - 600) * TCK )) up=$UP
paren=120 short=[][] gone=[][]
pane=%1 top=[]"
[[ "$r" == "$want" ]] && pass "3 age, start, uptime and pane read as before" || fail "3 readings: got '$r', want '$want'"
# the uptime of a lease uptime file as awk '{print int($1)}' read it; a file
# that is there is the answer, only a missing one falls through to /proc/uptime
up_old() { awk '{print int($1)}' "$T/proc/uptime" 2>/dev/null || awk '{print int($1)}' /proc/uptime; }
up_new() { ( source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"; echo "$(spl_rotate_uptime) $(spl_rotate_age 61)" ); }
for c in empty blank int-cr dec-crlf normal missing; do
  case "$c" in
    empty) : >"$T/proc/uptime" ;;
    blank) echo >"$T/proc/uptime" ;;
    int-cr) printf '1000\r\n' >"$T/proc/uptime" ;;
    dec-crlf) printf '1000.50 1.00\r\n' >"$T/proc/uptime" ;;
    normal) echo "$UP.00 0.00" >"$T/proc/uptime" ;;
    missing) rm -f "$T/proc/uptime" ;;
  esac
  o="$(up_old)"; want="$o $(( o - (UP - 600) ))"
  r="$(up_new 2>&1)"
  if [[ "$c" == missing ]]; then
    # the live /proc/uptime moves: the same second, or the next one
    read -r ru ra <<<"$r"; o2="$(up_old)"
    (( ru >= o && ru <= o2 && ra == ru - (UP - 600) )) 2>/dev/null && pass "3 uptime file missing: the live /proc/uptime ($r)" ||
      fail "3 uptime file missing: got '$r', want the live uptime $o..$o2"
  else
    [[ "$r" == "$want" ]] && pass "3 uptime file $c reads as awk int did ('$r')" || fail "3 uptime file $c: got '$r', want '$want'"
  fi
done
agents 1
h="$S/c-701/.human-hold"
r="$( source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"
  printf '%s\n\n' $(( EPOCHSECONDS + 600 )) >"$h"; echo "a=[$(spl_rotate_human_hold c-701)]"
  printf '%s\n%s\n' $(( EPOCHSECONDS + 600 )) x >"$h"; echo "b=[$(spl_rotate_human_hold c-701)]"
  rm -f "$h"; echo "c=[$(spl_rotate_human_hold c-701)]" )"
[[ "$r" == $'a=[human hold for 10 min]\nb=[]\nc=[]' ]] && pass "3 a human hold reads as before (two lines = no hold)" ||
  fail "3 human hold: got '$r'"
c="$S/c-701/lifetime/rotate.lane.ctx"
r="$( do_log() { :; }; source "$PROJ_ROOT/src/bash/run/spl-lane-rotate.func.sh"
  for body in 'ROTATE_PHASE=DONE' 'ROTATE_PHASE=SPAWN' $'ROTATE_PHASE=DONE\nROTATE_PHASE=DONE' 'X=1' ''; do
    printf '%s\n' "$body" >"$c"; spl_lane_rotate_ctx_open c-701 && echo -n o || echo -n c; done
  rm -f "$c"; spl_lane_rotate_ctx_open c-701 && echo o || echo c )"
[[ "$r" == cooccc ]] && pass "3 ctx_open reads as before (DONE closed, SPAWN open, two DONE lines open, no phase closed)" ||
  fail "3 ctx_open: got '$r', want cooccc"

# --- 5. the busy check: no command per descendant ----------------------------
# kids PARENT N: N bash descendants of PARENT, each a child of the one before
kids() { local p="$1" i; for i in $(seq 1 "$2"); do proc "9$i" 30 bash "$p"; printf 'bash\0-c\0sleep 1\0' >"$T/proc/9$i/cmdline"; p="9$i"; done; }
cm() { in_lib spl_lane_rotate_child_match 61 'pre-push|git push' all; }
agents 1; kids 61 2; cm >/dev/null; c2="$(counts)"
agents 1; kids 61 9; cm >/dev/null; c9="$(counts)"
[[ "$c2" == "$c9" ]] && pass "5 the busy check of 9 descendants execs what one of 2 does ($c9)" ||
  fail "5 per-descendant forks in the busy check: 2: $c2; 9: $c9"
# the same match line: NULs and line breaks to spaces, cut at 120 bytes
long="$(printf 'ä%.0s' $(seq 1 70))"
proc 99 30 bash 61; printf 'bash\0-c\0git push origin HEAD:master\nx\r%s\0' "$long" >"$T/proc/99/cmdline"
want="99 $(tr '\0\n\r' '   ' <"$T/proc/99/cmdline" | cut -c1-120)"
r="$(in_lib spl_lane_rotate_child_match 61 'pre-push|git push' all)"
[[ "$r" == "$want" ]] && pass "5 the match line reads as tr + cut -c1-120 wrote it" || fail "5 match line: got '$r', want '$want'"
r="$(in_lib spl_lane_rotate_child_match 61 'no-such-gate')"
[[ -z "$r" ]] && pass "5 no match, no line" || fail "5 no match printed '$r'"

[[ $fails -eq 0 ]] && echo "PASS: all lane-rotate-fork-budget.tst.sh assertions" || echo "FAIL: $fails lane-rotate-fork-budget.tst.sh assertion(s)"
exit $((fails > 0))
