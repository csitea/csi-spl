#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: part of wd-situations.tst.sh (split SPL-9086, so no file costs
#          over ~120 s): the box watchdog of spec 093 section 6, cases 8..11
#          under their old numbers. The preamble, the context helpers of
#          sections 1 + 2 (ctx, hb, run_s, hit, nohit, MF, calls) and the
#          watchdog sandbox of section 3..7 (stubs, agent, wd, settle) are
#          copied from wd-situations.tst.sh, whose header says how the
#          sandbox works (stubs that log, the clock LEASE_NOW, the ERR trap).
#   8. S9 stuck (spec 102 8.3): the hit fixture (an unknown dialog that
#      swallowed a poke) and controls 1-6 - today's S7 misses it, a
#      UserPromptSubmit after the poke, a pane that changed, an idle agent, an
#      unpoked inbox file (poked once), a ticking status row + a second poke
#      echo (still a hit); grok's 2 x stuck_min; spool-send.sh's input.log
#   9. a dead seat is restored (sat 2026-10-06, 13 h): the expected seats
#      (lease.conf, peer/seats, this box's seat records) are checked with no
#      window and no process, S3 alone; a lane with an open row is not, nor
#      another box's seat record; an S3 takeover whose session is dead again
#      is retried in the episode after WD_TAKEOVER_RETRY, the hourly cap
#      holds it out with ONE blocker to the orchestrator
#  10. mistral (spec 110 T013b, measured on m-595, the main box, vibe 2.26.0, n=1):
#      vibe's process reads "Vibe CLI" or "vibe-rs" (S3 and the pid lookup count it); a
#      dead key (the real 401 pane) is S2 kind=auth: no restart, ONE blocker
#      to the dispatch lease holder; vibe's 429 text is S2 kind=limit; an
#      idle m- lane with an unread job rings, and is not taken over while a
#      tool runs (its heartbeat's pid the Vibe CLI pid). Each with a control
#      An idle m- lane with its vibe plan open after a Stop (m-617 / m-618,
#      sat 2026-10-09, n=2), inbox empty: S1 wakes it at 130 s and takes it
#      over at 250 s when the wake starts no turn; controls: progress after
#      the wake, the list complete, a working heartbeat, a moving spinner
#  S2 agy (spec 132 section 7): agy 1.3.3's "You are currently not signed in"
#      screen and agy -p's "authentication required" are kind=auth; controls:
#      the pre-132 patterns, the login picker alone, a moving spinner.
#      The tick-level blocker says "login required (agy)", not a refused key.
#  11. S2 kind=limit wakes after its reset (2026-10-08, a seat 2.5 h
#      idle past "resets 1:50am (Europe/Helsinki)"): the reset read once per
#      episode (1:50am Helsinki on a summer date = 22:50Z), no wake before
#      reset + WD_LIMIT_GRACE, ONE wake after it and none on the next tick,
#      a box holding text cleared first (S6's shape), an unreadable reset a
#      bounded back-off (3600 s) then the one wake + one wd.log line, the
#      stored reset gone with the episode, ONE blocker naming the reset
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="$PROJ_ROOT/src/bash/features/watchdog/situations"
FX="$TEST_DIR/fixtures/wd-situations"
T0=1800000000   # 2027-01-15T08:00:00Z
iso() { date -u -d "@$1" +%FT%TZ; }

# ---- 1 + 2: the scripts on context dirs ---------------------------------------
# ctx <name>: a fresh context dir at T0; then write its files
ctx() { C="$T/ctx/$1"; rm -rf "$C"; mkdir -p "$C"; echo "$T0" > "$C/now"; }
hb() {  # hb <state> <progress age> [jq extra] [ts age]: a heartbeat.json in $C, pid = run_s's 4242
  jq -n --arg st "$1" --arg p "$(iso $((T0 - $2)))" --arg ts "$(iso $((T0 - ${4:-0})))" \
    "{v: 1, id: \"c-900\", pid: 4242, state: \$st, ts: \$ts, progress_ts: \$p, tool: null, tool_since: null, api_error: null, calls: []} ${3:-}" \
    > "$C/heartbeat"
}
run_s() { WD_CTX="$C" bash "$SIT/$1.sh" "${2:-c-900}" "${3:-4242}" "${4:-%9}"; }
hit() {  # hit <desc> <script> [args]: the script prints HIT
  local out; out="$(run_s "${@:2}")"
  if [[ "$out" == "HIT ${2^^} "* ]]; then pass "$1"; else fail "$1 (got: '$out')"; fi
}
nohit() {
  local out; out="$(run_s "${@:2}")"
  if [[ -z "$out" ]]; then pass "$1"; else fail "$1 (got: '$out')"; fi
}

MF="$PROJ_ROOT/src/bash/features/spawn-agents/tests/fixtures"
calls() { jq -nc --argjson n "$1" --argjson m "$2" '[range(0; $m) | {sig: "aa11", res: "x1", ts: "2027-01-15T07:5\(.)"}] + [range(0; $n) | {sig: "bb22", res: "y2", ts: "2027-01-15T07:59:0\(.)"}]'; }

# ---- 3..7: the watchdog -----------------------------------------------------------
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/peer"
# login-check's probe of this sandbox (none unless a case writes one): never the box's
export LOGIN_STATE_DIR="$T/lc"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
# ps: "$T/ps" lines "pid ppid etimes comm"; each start is a line of ps.starts
# (one per tick: what the cost check of section 8 counts)
printf '#!/usr/bin/env bash\necho ps >> "%s/ps.starts"\ncat "%s/ps"\n' "$T" "$T" > "$T/bin/ps"
# tmux: panes "$T/tmux/panes" as "<pane>\t<pane_pid>\t<session>\t<window>\t<fg>";
# screens "$T/tmux/screen.<pane>"; input "$T/tmux/input.<pane>"; keys logged
cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; cmd="$1"; shift; tgt="" esc=0
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -e) esc=1; shift ;; -F) shift 2 ;; -a|-p) shift ;; *) a="$1"; shift ;; esac; done
case "$cmd" in
  list-panes) cat "$P" ;;
  list-clients) cat "$T/tmux/clients" 2>/dev/null ;;
  capture-pane) [ -f "$T/tmux/screen.$tgt" ] || exit 1; cat "$T/tmux/screen.$tgt"
    if [ "$esc" = 1 ]; then printf '────────\n❯ %s\n────────\n' "$(cat "$T/tmux/input.$tgt" 2>/dev/null)"; fi ;;
  send-keys) echo "keys $tgt $a" >> "$T/tmux/log"
    if [ -f "$T/tmux/screen.$tgt.$a" ]; then cp "$T/tmux/screen.$tgt.$a" "$T/tmux/screen.$tgt"; fi ;;
esac
EOF
cat > "$T/bin/send" <<'EOF'
#!/usr/bin/env bash
echo "send $*" >> "$T/sent"
EOF
# the pane tty's stty -a (ROTATE_TTY_MODE): tty.<pane> when set, else raw as
# the CLI sets it
cat > "$T/bin/ttymode" <<'EOF'
#!/usr/bin/env bash
cat "$T/tmux/tty.$1" 2>/dev/null || echo 'speed 38400 baud; line = 0; -isig -icanon -echo'
EOF
# the takeover: sleeps $T/takeover.slow s (default WD_TST_TAKEOVER_SLOW, 0),
# then its writes; the last line, takeovers.done, is the signal settle() waits
# on. WD_TST_TAKEOVER_SLOW=3 bash wd-situations.tst.sh: every takeover slow
cat > "$T/bin/takeover" <<'EOF'
#!/usr/bin/env bash
sleep "$(cat "$T/takeover.slow" 2>/dev/null || echo "${WD_TST_TAKEOVER_SLOW:-0}")"
echo "takeover $ID $REASON" >> "$T/takeovers"
mkdir -p "$SPOOL_ROOT/$ID/lifetime"; echo "$LEASE_NOW $CAUSE" >> "$SPOOL_ROOT/$ID/lifetime/restarts"
echo "$ID" >> "$T/takeovers.done"
EOF
chmod +x "$T/bin/"*
export T
proc() {  # proc <pid> <id> [comm]: a live process carrying SPOOL_AGENT_ID=<id>
  mkdir -p "$T/proc/$1"; printf 'SPOOL_AGENT_ID=%s\0' "$2" > "$T/proc/$1/environ"
}
# reset_box settles first: a takeover still in flight from the case before
# would write its lines into this case's fresh files (SPL-5341 R7 B1)
reset_box() {
  settle
  unset NOW
  rm -rf "$D" "$S"/c-* "$T/sent" "$T/takeovers" "$T/takeovers.done" "$T/takeover.slow" "$T/tmux/log" "$T/proc"; mkdir -p "$D" "$T/proc"; rm -f "$T/tmux/screen."*
  : > "$T/ps"; : > "$T/tmux/panes"; : > "$T/tmux/clients"
}
# agent <id> <pane> <pid|-> [comm] [age] [screen]: a window, maybe a process
agent() {
  local id="$1" pane="$2" pid="$3" comm="${4:-claude}" age="${5:-3600}" scr="${6:-$FX/idle.pane}" shellpid
  shellpid=$(( ${pane#%} + 5000 ))
  mkdir -p "$S/$id/inbox"
  printf '%s\t%s\t$1\t%s@box1 a lane\t%s\n' "$pane" "$shellpid" "$id" "sh" >> "$T/tmux/panes"
  echo "$shellpid 1 $age sh" >> "$T/ps"
  cp "$scr" "$T/tmux/screen.$pane"
  if [[ "$pid" != - ]]; then echo "$pid $shellpid $age $comm" >> "$T/ps"; proc "$pid" "$id"; fi
}
transcript_stub() { printf '#!/usr/bin/env bash\ncat "%s/tr.$1" 2>/dev/null\n' "$T" > "$T/bin/tr"; chmod +x "$T/bin/tr"; }
transcript_stub
# wd: one tick of do_spl_watchdog under ./run's set -E + ERR trap. Each
# situation script gets WD_SCRIPT_TIMEOUT 60 s here (live: 5): under load
# (~130) a killed s7.sh hit nothing, which ended the S7 episode and its flags
# (spl_wd_episodes_end), so "4 S7 60" read "c-915 OK" and "4 S7 310" took over
# again (SPL-5341). A case that tests the timeout sets its own.
wd() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
    WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" ROTATE_TTY_MODE="$T/bin/ttymode" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD="$T/bin/takeover" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="${NOW:-$T0}" WD_TICKS=1 WD_TICK="${TICK:-100}" DRY_RUN="${DRY:-0}" \
    WD_SCRIPT_TIMEOUT="${WD_SCRIPT_TIMEOUT:-60}" bash -c '
    set -E; trap "echo ERR-TRAP: \$BASH_COMMAND; exit 9" ERR
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-wd-hold.func.sh"
    do_spl_watchdog' 2>&1 | tee -a "$T/all.out"
}
# settle: wait until every takeover the watchdog started (a "TAKEOVER <id>"
# line in wd.log, written before the detached start) has finished (its line in
# takeovers.done), per id, not a fixed time: under load a takeover outlived the
# old 2 s cap (SPL-5341). No takeover started: returns at once (SETTLE_PASSES,
# the passes it waited, is 0). Hung: fails after SETTLE_MAX s (60).
settle() {
  local i id left started done_n
  for (( i = 0; i < ${SETTLE_MAX:-60} * 10; i++ )); do
    left=""
    for id in $(grep -o ' TAKEOVER [^ ]*' "$D/wd.log" 2>/dev/null | sort -u | cut -d' ' -f3); do
      started="$(grep -c " TAKEOVER $id " "$D/wd.log" 2>/dev/null)"; done_n="$(grep -cx -- "$id" "$T/takeovers.done" 2>/dev/null)"
      (( ${started:-0} > ${done_n:-0} )) && left+="$id "
    done
    # shellcheck disable=SC2034 # settle is copied whole; only wd-situations.tst.sh reads it
    SETTLE_PASSES=$i
    [[ -z "$left" ]] && return 0
    sleep 0.1
  done
  fail "settle: takeover(s) of ${left% } started, not finished after ${SETTLE_MAX:-60} s"
}


# 8. S9 stuck (spec 102 8.3): the 2026-10-06 frozen pane with words no list
# knows. Every case below is a control of the hit: one input flipped.
s9ctx() {  # s9ctx <name> [poke age] [progress age] [pane age]: the hit, flipped by its args
  ctx "$1"; cp "$FX/s9-unknown-dialog.pane" "$C/pane"
  hb idle "${3:-660}" "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 3600)))\""
  echo "$(iso $((T0 - ${2:-600}))) note" > "$C/input_log"
  echo "${4:-600}" > "$C/pane_age"
}
s9ctx s9
hit "8 S9 hit: unknown dialog, progress 11 min old, a poke 10 min ago, no UserPromptSubmit after it" s9
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" && pass "8 S9 names its evidence" || fail "8 S9 evidence: $(run_s s9)"
nohit "8 control 1: today's S7 misses the same pane (the list-based guard)" s7
echo "$(iso $((T0 - 600))) refused-note" > "$C/input_log"
hit "8 S9 a poke refused on the dialog's cursor row (refused-note) counts as input that never reached the model" s9
# c-003 2026-10-14 (n=1): a note refused while the seat was mid-turn, read
# and archived by spool recv 20 s later, then an idle empty prompt
s9ctx s9r 645 625 601; hb idle 625 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 650)))\""
echo "$(iso $((T0 - 650))) task" > "$C/input_log"; echo "$(iso $((T0 - 645))) refused-note" >> "$C/input_log"
nohit "8 S9 c-003: a refused poke with progress after it and its file read is no input" s9
echo "$((T0 - 646)) m9.json note c-001" > "$C/inbox"
hit "8 S9 control: the same refusal with its file still unread counts" s9
rm -f "$C/inbox"; hb idle 660 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 650)))\""
hit "8 S9 control: a refusal on a dialog, no progress after it, inbox empty: still a hit" s9
echo "$(iso $((T0 - 600))) note" > "$C/input_log"
echo "$(iso $((T0 - 3600))) SessionStart starting" > "$C/hblog"
hit "8 S9 an old UserPromptSubmit before the poke does not answer it" s9
s9ctx s9c2; hb idle 660 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 500)))\""
nohit "8 control 2: a UserPromptSubmit after the poke (heartbeat turn_since)" s9
s9ctx s9c2l; echo "$(iso $((T0 - 590))) UserPromptSubmit working" > "$C/hblog"
nohit "8 control 2: a UserPromptSubmit after the poke (heartbeat.log)" s9
# SPL-7531 (c-105, restarted by S9 at 2026-12-07T18:09:35Z, n=1): the poke's
# input.log line is written AFTER its keystroke, so a model that takes the
# prompt at once logs its UserPromptSubmit at or before the stamp. An input
# within WD_S9_UPS_SLACK s (5) after the last UserPromptSubmit was taken.
for s9d in 1 0; do
  s9ctx "s9ups$s9d" $((628 - s9d)) 616 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
  nohit "8 S9 SPL-7531: a UserPromptSubmit ${s9d} s before the poke's stamp took it (no later progress, pane frozen 11 min)" s9
done
s9ctx s9upsc 618 616 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
grep -q '^HIT S9 input=618s ' <<<"$(run_s s9)" && pass "8 S9 SPL-7531 control: a poke 10 s after the last UserPromptSubmit (past the slack) still hits" ||
  fail "8 S9 SPL-7531 control: '$(run_s s9)'"
s9ctx s9upsr 627 660 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
echo "$(iso $((T0 - 627))) refused-note" > "$C/input_log"
hit "8 S9 SPL-7531 control: a REFUSED poke 1 s after the last UserPromptSubmit (no progress after it) typed nothing, gets no slack: still a hit" s9
s9ctx s9c3 600 660 300
nohit "8 control 3: the pane body changed after the poke (pane_age 300 s)" s9
ctx s9c4; cp "$FX/idle.pane" "$C/pane"; hb idle 10800 '| .harness = "claude"'; echo 10800 > "$C/pane_age"
out="$(run_s s9)"
[[ -z "$out" ]] && pass "8 control 4: idle pane, empty inbox, nothing typed, progress 3 h old: nothing" || fail "8 control 4: '$out'"
echo "$((T0 - 300)) m5.json note c-002" > "$C/inbox"
out="$(run_s s9)"
[[ -z "$out" ]] && pass "8 control 5 rollout guard: no input.log yet (no sender of this tree poked it): no POKE" || fail "8 rollout guard: '$out'"
echo "$(iso $((T0 - 7200))) note" > "$C/input_log"; hb idle 10800 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 7190)))\""
out="$(run_s s9)"
[[ "$out" == "POKE m5.json" ]] && pass "8 control 5: an unread file nobody poked: no hit, one POKE line" || fail "8 control 5: '$out'"
echo "$(iso $((T0 - 200))) note" > "$C/input_log"
out="$(run_s s9)"
[[ "$out" != *POKE* && "$out" != HIT* ]] && pass "8 control 5: the same file poked after it arrived: no POKE" || fail "8 control 5 poked: '$out'"
# SPL-7173 (c-326 2026-12-03 12:36Z, n=1): idle at its prompt, a poke
# refused 10 min ago, the pane frozen, but the footer counts "· 1 shell": its
# 56 min orc suite ran in the background. S9 waits for the shell, capped.
s9ctx s9bg; cp "$FX/s9-bg-shell.pane" "$C/pane"; echo "$(iso $((T0 - 600))) refused-note" > "$C/input_log"
nohit "8 S9 SPL-7173: an idle seat whose footer counts a running background shell is waiting, not stuck" s9
s9ctx s9bgc 7260 7260 7260; cp "$FX/s9-bg-shell.pane" "$C/pane"
hb idle 7260 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 7300)))\""
grep -q '^HIT S9 input=7260s prog=7260s pane=7260s rule=ups shells=1$' <<<"$(run_s s9)" &&
  pass "8 S9 SPL-7173 control: past WD_S9_BG_SHELL_MAX (7200 s) the same seat is a hit, naming its shells" ||
  fail "8 S9 SPL-7173 cap control: '$(run_s s9)'"
s9ctx s9bge; sed '$ s/ · 1 shell$//' "$FX/s9-bg-shell.pane" > "$C/pane"
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" &&
  pass "8 S9 SPL-7173 control: the shell ended (footer without it, the old 'still running' line kept): a hit" ||
  fail "8 S9 SPL-7173 ended control: '$(run_s s9)'"
s9ctx s9bg0; sed '$ s/ · 1 shell$/ · 0 shells/' "$FX/s9-bg-shell.pane" > "$C/pane"
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" &&
  pass "8 S9 R7 a-440 N1: a footer reading '· 0 shells' holds nothing: a hit" ||
  fail "8 S9 R7 N1: '$(run_s s9)'"
s9ctx s9w 500 660 500
nohit "8 S9 control: the poke is 500 s old, inside stuck_min" s9
s9ctx s9p 600 300 600
nohit "8 S9 control: progress 300 s ago" s9
s9ctx s9t; hb in-tool 660 "| .harness = \"claude\" | .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 700)))\""
nohit "8 S9 control: in a Bash call within its cap" s9
hb in-tool 960 "| .harness = \"claude\" | .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 960)))\""
hit "8 S9 past the tool cap counts as not in a tool" s9
s9ctx s9n
nohit "8 S9 control: no harness process (S3's case)" s9 c-900 -
# SPL-9403 (c-238 on one box, 2026-12-24, n=1, 43 "would takeover" lines in
# 21 min): idle at an EMPTY box, no heartbeat (rule 2x), three notes refused
# with their files unread. The input file of an empty claude box is empty, as a
# dialog's is; the pane tells them apart.
s9idle() {  # s9idle <name> <input.log kind> [pane]: c-238's context at its first S9 line
  ctx "$1"; cp "${3:-$FX/idle.pane}" "$C/pane"; : > "$C/input"; echo 1411 > "$C/pane_age"
  jq -nc --arg t "$(iso $((T0 - 1412)))" '{type: "assistant", timestamp: $t, message: {stop_reason: "end_turn", content: [{type: "text", text: "Done."}]}}' > "$C/transcript"
  { echo "$(iso $((T0 - 1419))) note"; echo "$(iso $((T0 - 1219))) $2"; echo "$(iso $((T0 - 920))) $2"; } > "$C/input_log"
  { echo "$((T0 - 1219)) m1.json note c-001"; echo "$((T0 - 920)) m2.json note c-001"; } > "$C/inbox"
}
s9idle s9rf refused-note
nohit "8 S9 SPL-9403 c-238: idle at an empty box, no heartbeat, refused notes unread: no S9" s9
s9idle s9rfu refused-note; hb idle 1412 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 1418)))\""
nohit "8 S9 SPL-9403 the same seat with a claude heartbeat (rule ups): no S9" s9
hb working 1412 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 1418)))\""
hit "8 S9 SPL-9403 control: the same refusals while the heartbeat says working: a hit" s9
s9idle s9rft note
hit "8 S9 SPL-9403 control: a TYPED poke with no answer on the same empty box: a hit" s9
s9idle s9rfd refused-note "$FX/s9-unknown-dialog.pane"
hit "8 S9 SPL-9403 control: refused on a dialog (one rule, no box): a hit" s9
{ cat "$FX/s9-unknown-dialog.pane"; printf '%s\n' ────────────────; } > "$T/ruled-dialog.pane"
s9idle s9rfr refused-note "$T/ruled-dialog.pane"
hit "8 S9 SPL-9403 control: refused on a dialog drawn between two rules: a hit" s9
printf '%s\n' ──────── ' ❯ 1. Yes, go on' ──────── > "$T/one-row-menu.pane"
s9idle s9rfm refused-note "$T/one-row-menu.pane"
hit "8 S9 SPL-9403 control: refused on a one-row menu between two rules: a hit" s9
sed 's/^❯.*/❯ half a sentence/' "$FX/idle.pane" > "$T/typed.pane"
s9idle s9rfh refused-note "$T/typed.pane"; echo "half a sentence" > "$C/input"
hit "8 S9 SPL-9403 control: refused over unsent text in the box: a hit" s9
s9idle s9rfs refused-note; echo 1400 > "$C/spin_age"
hit "8 S9 SPL-9403 control: a spinner is drawn over the empty box: a hit" s9
# a harness with no UserPromptSubmit (grok): conditions 1-4 at 2 x stuck_min
s9ctx s9g; hb idle 660 '| .harness = "grok"'
nohit "8 S9 grok: 10 min is not enough (2 x stuck_min)" s9
s9ctx s9g2 1260 1300 1260; hb idle 1300 '| .harness = "grok"'
grep -q '^HIT S9 .*rule=2x$' <<<"$(run_s s9)" && pass "8 S9 grok: a poke 21 min ago, progress 21 min old, pane frozen: hit (rule=2x)" || fail "8 S9 grok: $(run_s s9)"
hb idle 1000 '| .harness = "grok"'
nohit "8 S9 grok control: progress after the poke" s9
# a NUL-damaged input.log line (SPL-5316; c-545 / c-528 restarted by
# S9 at 2026-11-11T00:10:18Z, input=605s, n=2): GNU date read 26 NULs +
# "<ts> note" as today 00:00:00Z, a keystroke after a base from yesterday.
# The context sits 605 s past the real midnight, since that is what date reads.
s9mid="$(date -u -d 'today 00:00' +%s)"; s9t0="$T0"; T0=$((s9mid + 605))
s9ctx s9nul 605 660 605; echo "$T0" > "$C/now"
{ printf '\0%.0s' {1..26}; printf '2026-11-10T10:08:14Z note\n'; } > "$C/input_log"
nohit "8 S9 an input.log line of 26 NULs + a ts is no keystroke at 00:00:00Z" s9
echo "$(iso "$s9mid") note" > "$C/input_log"
grep -q '^HIT S9 input=605s ' <<<"$(run_s s9)" && pass "8 S9 control: the same context with a real poke at 00:00:00Z hits" ||
  fail "8 S9 NUL control: '$(run_s s9)'"
T0="$s9t0"
# agy idle on its own timer after answering a poke (a-849 2026-10-10, n=1):
# the timer row "● [17:34:10] Wait for c-844 running" below the prompt read as
# held input (S6) and the frozen pane as stuck (S9, no heartbeat: rule 2x). The
# input file is what the watchdog parses from that screen (spl_rotate_input).
# shellcheck source=../features/spawn-agents/lib/start-check.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/start-check.inc.sh"
agyctx() {  # agyctx <name> <pane>: the a-849 context, with its input parsed from <pane>
  ctx "$1"; cp "$2" "$C/pane"
  spool_screen_input_box < "$C/pane" > "$C/input" || : > "$C/input"
  echo 1177 > "$C/input_age"; echo 1144 > "$C/pane_age"
  echo "$(iso $((T0 - 1200))) msg" > "$C/input_log"
}
agyctx s9agy "$FX/agy-task-row.pane"
[[ "$(cat "$C/input")" == ">" ]] && pass "8 agy: the timer row below the prompt is not input (the box reads '>')" || fail "8 agy input: '$(cat "$C/input")'"
nohit "8 agy idle on its timer, empty prompt: no S6" s6 a-849
nohit "8 agy idle on its timer, empty prompt, poke 20 min ago: no S9" s9 a-849
sed 's/^>$/> please also fix the wui/' "$FX/agy-task-row.pane" > "$T/agy-typed.pane"
agyctx s9agyt "$T/agy-typed.pane"
hit "8 agy control: a typed line on the prompt above the timer row is held input (S6)" s6 a-849
grep -q '^HIT S9 input=1200s prog=unknown pane=1144s rule=2x$' <<<"$(run_s s9 a-849)" &&
  pass "8 agy control: the same pane with a typed line still trips S9" || fail "8 agy control S9: '$(run_s s9 a-849)'"
sed 's/^\( *● \)\[17:34:10\] /\1/' "$FX/agy-task-row.pane" > "$T/agy-row.pane"
agyctx s9agyr "$T/agy-row.pane"
hit "8 agy control: only the timer row's exact shape is skipped (no clock: still held text)" s6 a-849
# --norm drops poke lines and the bottom status row; --scrub hides secrets
a="$(printf 'body\n\nstatus 08:00:01\n\n' | bash "$SIT/s9.sh" --norm)"
b="$(printf 'body\n%s\n\nstatus 08:00:31\n' ": 'SPOOL c-900: note from c-002'" | bash "$SIT/s9.sh" --norm)"
[[ "$a" == "$b" && "$a" == body* ]] && pass "8 --norm: a ticking status row and a poke echo hash the same" || fail "8 --norm: '$a' / '$b'"
b="$(printf 'body changed\n\nstatus 08:00:01\n' | bash "$SIT/s9.sh" --norm)"
[[ "$a" != "$b" ]] && pass "8 --norm control: a changed body hashes differently" || fail "8 --norm control"
# the planted values are built here, so no secret-shaped literal is in the tree
s9tok="$(printf '%s=%s' tok"en" "PLANTED$((40 + 2))x")"; s9gh="$(printf 'gh%s_%s' p PLANTEDabcdefgh12)"
out="$(printf '%s\n%s\nplain words\n' "$s9tok" "$s9gh" | bash "$SIT/s9.sh" --scrub)"
! grep -q PLANTED <<<"$out" && grep -q 'plain words' <<<"$out" && pass "8 --scrub hides a token and a key, keeps the rest" || fail "8 --scrub: $out"

# 8. S9 at tick level: hit + controls 3, 5 and 6
s9screen() {  # s9screen <pane> <clock> [extra line]
  { cat "$FX/s9-unknown-dialog.pane"; echo " log: $s9tok"; [[ -n "${3:-}" ]] && echo "$3"; echo "  ⏵⏵ bypass permissions on · $2"; } > "$T/tmux/screen.$1"
}
s9agent() {  # s9agent <id> <pid> <poke epoch> [pane]
  agent "$1" "${4:-%1}" "$2"
  jq -n --arg p "$(iso $(($3 - 60)))" --arg u "$(iso $(($3 - 3600)))" --arg id "$1" --argjson pid "$2" \
    '{v: 1, id: $id, pid: $pid, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $u, calls: []}' > "$S/$1/heartbeat.json"
  mkdir -p "$S/$1/lifetime"; echo "$(iso "$3") note" > "$S/$1/lifetime/input.log"
}
P=$((T0 - 630))
reset_box; s9agent c-951 4051 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
s9screen %1 08:05:00 ": 'SPOOL c-951: note from c-002 (task 9b3e7d10)'"
NOW=$((P + 300)) TICK=400 wd >/dev/null
s9screen %1 08:10:30
echo "$(iso $((P + 300))) note" >> "$S/c-951/lifetime/input.log"
out="$(NOW=$((P + 630)) TICK=400 wd)"; settle
grep -q 'c-951 HIT S9 input=630s .*-> snapshot;takeover$' <<<"$out" && grep -qx 'takeover c-951 S9' "$T/takeovers" &&
  pass "8 control 6: a ticking status row and a second poke echo: still S9, snapshot + takeover" || fail "8 tick S9: $out / $(cat "$T/takeovers" 2>/dev/null)"
grep -q -- "--to orchestrator --kind note --task wd-c-951 .*$D/wd/c-951.s9.pane" "$T/sent" && grep -q wibbler "$D/wd/c-951.s9.pane" &&
  ! grep -q PLANTED "$D/wd/c-951.s9.pane" &&
  pass "8 S9 sends the orchestrator the path of a scrubbed snapshot" || fail "8 S9 note: $(cat "$T/sent" 2>/dev/null)"
[[ ! -s "$T/tmux/log" ]] && pass "8 S9 types nothing into the unknown dialog" || fail "8 S9 keys: $(cat "$T/tmux/log")"
NOW=$((P + 660)) TICK=400 wd >/dev/null; settle
[[ "$(grep -c . "$T/takeovers")" == 1 && "$(grep -c 'wd-c-951' "$T/sent")" == 1 ]] && pass "8 S9 one snapshot and one takeover per episode" || fail "8 S9 twice: $(cat "$T/takeovers") / $(cat "$T/sent")"
reset_box; s9agent c-953 4053 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
sed 's/Recalibrate the flux wibbler/Recalibrating the flux wibbler/' "$FX/s9-unknown-dialog.pane" > "$T/tmux/screen.%1"
NOW=$((P + 300)) TICK=400 wd >/dev/null
out="$(NOW=$((P + 630)) TICK=400 wd)"
grep -q 'c-953 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "8 control 3 (tick): the pane body changed once after the poke: no S9" || fail "8 tick control 3: $out"
# S9 held while S2 is pending (c-205 2026-10-24, n=15 ticks, SPL-3278): the
# usage limit hit on the tick S9 confirmed; S9 confirms in 1 tick, S2 in 2,
# so the seat was restarted on its limit. Its control is c-951 above (same ticks, no S2).
reset_box; s9agent c-954 4054 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
s9screen %1 08:05:00 ": 'SPOOL c-954: note from c-002 (task 9b3e7d10)'"
NOW=$((P + 300)) TICK=400 wd >/dev/null
s9screen %1 08:10:30
echo "$(iso $((P + 300))) note" >> "$S/c-954/lifetime/input.log"
jq '.api_error = "Claude usage limit reached. Your limit will reset at 11pm"' "$S/c-954/heartbeat.json" > "$T/hb.json" && mv "$T/hb.json" "$S/c-954/heartbeat.json"
out="$(NOW=$((P + 630)) TICK=400 wd)"; settle
grep -q 'c-954 OK (pending S2 1/2: kind=limit heartbeat' <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 a pending S2 kind=limit holds S9 on that tick: no takeover" || fail "8 S9 over pending S2: $out / $(cat "$T/takeovers" 2>/dev/null)"
out="$(NOW=$((P + 660)) TICK=400 wd)"; settle
grep -q 'c-954 HIT S2 kind=limit .*no restart' <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 the next tick: S2 confirmed wins, no restart" || fail "8 S9 then S2: $out / $(cat "$T/takeovers" 2>/dev/null)"
# S1 held while S2 is pending (SPL-9146: 96 S1 "would takeover" lines with
# kind=login in three logs): a job 300 s old on the tick the login dies.
s1login() {  # s1login <id> <pid> <api_error>: an idle seat, no progress for 400 s, that error
  reset_box; agent "$1" %1 "$2"
  echo '{"v":1,"kind":"task","from":"c-002","to":"'"$1"'","body":"do"}' > "$S/$1/inbox/j.json"; touch -d "@$((T0 - 300))" "$S/$1/inbox/j.json"
  jq -n --arg id "$1" --argjson pid "$2" --arg p "$(iso $((T0 - 400)))" --arg s "$(iso $((T0 - 390)))" --arg e "$3" \
    '{v: 1, id: $id, pid: $pid, state: "idle", ts: $s, progress_ts: $p, tool: null, tool_since: null, api_error: $e, calls: []}' > "$S/$1/heartbeat.json"
}
for k in "c-957 4057 login Please run /login" "c-958 4058 limit Claude usage limit reached. Your limit will reset at 11pm"; do
  read -r i p kd e <<<"$k"; s1login "$i" "$p" "$e"
  out="$(wd)"; settle
  grep -q "$i OK (pending S2 1/2: kind=$kd heartbeat" <<<"$out" && grep -q '^HIT S1 ' "$D/wd/ctx/$i/hits" && [[ ! -s "$T/takeovers" ]] &&
    pass "8 S1 a pending S2 kind=$kd holds S1 on that tick: no takeover" || fail "8 S1 over pending S2 $kd: $out / $(cat "$T/takeovers" 2>/dev/null)"
  out="$(NOW=$((T0 + 30)) wd)"; settle
  grep -q "$i HIT S2 kind=$kd " <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
    pass "8 S1 the next tick: S2 kind=$kd confirmed wins, no restart" || fail "8 S1 then S2 $kd: $out / $(cat "$T/takeovers" 2>/dev/null)"
done
s1login c-959 4059 "Please run /login"; wd >/dev/null
jq '.api_error = null' "$S/c-959/heartbeat.json" > "$T/hb.json" && mv "$T/hb.json" "$S/c-959/heartbeat.json"
out="$(NOW=$((T0 + 30)) wd)"; settle
grep -q 'c-959 HIT S1 age=330 .*-> takeover$' <<<"$out" && grep -qx 'takeover c-959 S1' "$T/takeovers" &&
  pass "8 S1 control: the login is good in the next tick: S1 takes over as before" || fail "8 S1 login back: $out / $(cat "$T/takeovers" 2>/dev/null)"
# S9 held while the last turn ends waiting on an order (SPL-9180; deb
# 2026-12-22, 147 "would takeover" on c-040, holding on c-001's order for a
# release GO). The same ticks as c-951; the control's last turn ends done.
s9turn() {  # s9turn <pid> <epoch> <text> [stop reason]: the transcript's last turn, ended by default
  jq -nc --arg t "$(iso "$2")" --arg x "$3" --arg r "${4:-end_turn}" \
    '{type: "assistant", timestamp: $t, message: {stop_reason: $r, content: [{type: "text", text: $x}]}}' > "$T/tr.$1"
}
s9wait() {  # s9wait <id> <pid> <last turn text> [stop reason]: the c-951 ticks; prints the last tick
  reset_box; s9agent "$1" "$2" "$P"; s9turn "$2" $((P - 120)) "$3" "${4:-}"
  s9screen %1 08:00:00
  NOW=$((P + 30)) TICK=400 wd >/dev/null
  s9screen %1 08:05:00 ": 'SPOOL $1: note from c-002 (task 9b3e7d10)'"
  NOW=$((P + 300)) TICK=400 wd >/dev/null
  s9screen %1 08:10:30
  echo "$(iso $((P + 300))) note" >> "$S/$1/lifetime/input.log"
  NOW=$((P + 630)) TICK=400 wd; settle
}
out="$(s9wait c-955 4055 "Pushed review/c-955. Holding on c-001's order for a release GO; I'm idle until it arrives.")"
grep -q "c-955 OK (S9 held: last turn waits on an order: .*release GO; I'm idle until it arrives.)" <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 a last turn that ends waiting on an order holds S9: no takeover" || fail "8 S9 over an order wait: $out / $(cat "$T/takeovers" 2>/dev/null)"
out="$(s9wait c-956 4056 "Pushed review/c-956. The tests are green and the result went to c-001.")"
grep -q 'c-956 HIT S9 input=630s .*-> snapshot;takeover$' <<<"$out" && grep -qx 'takeover c-956 S9' "$T/takeovers" &&
  pass "8 S9 control: a last turn that ends done, not waiting: S9, takeover" || fail "8 S9 order-wait control: $out / $(cat "$T/takeovers" 2>/dev/null)"
# a wait on the holder's word or on an issue's landing is an ordered wait too
# (SPL-9318; deb 2026-12-23, 56 "would takeover" on c-110 in 27 min)
# All of them are seats of ONE box, a pane each, judged by the same c-951 ticks
# (SPL-10288: a box and 3 ticks per case were 69 of this file's 153 ticks).
# s9turns runs twice: S9_STEP=seat places the seats, S9_STEP=check reads the
# last tick, $out. c-955 and c-956 above stay alone in their box.
s9seat() {  # s9seat <id> <pid> <last turn text> [stop reason]: a seat on pane %<pid>
  s9agent "$1" "$2" "$P" "%$2"; s9turn "$2" $((P - 120)) "$3" "${4:-}"; s9seats+=("$1 $2")
}
s9held() {  # s9held <desc> <id> <pid> <last turn text>: S9 is held, no takeover
  if [[ "$S9_STEP" == seat ]]; then s9seat "${@:2}"; return; fi
  grep -q "^$2 OK (S9 held: last turn waits on an order: " <<<"$out" && ! grep -q "^takeover $2 " "$T/takeovers" &&
    pass "8 S9 $1: held, no takeover" || fail "8 S9 $1: $(grep "^$2 " <<<"$out") / $(cat "$T/takeovers" 2>/dev/null)"
}
s9kept() {  # s9kept <desc> <id> <pid> <last turn text> [stop reason]: S9, takeover
  if [[ "$S9_STEP" == seat ]]; then s9seat "${@:2}"; return; fi
  s9want+="takeover $2 S9"$'\n'
  grep -q "^$2 HIT S9 input=630s .*-> snapshot;takeover$" <<<"$out" && grep -qx "takeover $2 S9" "$T/takeovers" &&
    pass "8 S9 control: $1: S9, takeover" || fail "8 S9 control $1: $(grep "^$2 " <<<"$out") / $(cat "$T/takeovers" 2>/dev/null)"
}
s9screens() {  # s9screens <clock> [poke]: every seat's screen, with its own poke echo
  local i p; for i in "${s9seats[@]}"; do read -r i p <<<"$i"; s9screen "%$p" "$1" "${2:+: 'SPOOL $i: note from c-002 (task 9b3e7d10)'}"; done
}
s9turns() {
s9held "c-110's holder sentence" c-964 4264 "I'm holding READY, as the dispatch holder asked, until SPL-9229 is on master."
s9held "c-110's landing sentence" c-965 4265 "Next: when SPL-9229 lands, I rebase, push and send READY."
s9held "the holder asked, no issue named" c-966 4266 "I'm holding READY, as the dispatch holder asked, until the trunk is quiet."
s9held "paused by the owner" c-967 4267 "I stay idle: the lane was paused by the owner."
s9kept "an issue landed, no wait" c-968 4268 "SPL-9229 landed, next I rebase."
s9kept "the seat asked the holder, no wait" c-969 4269 "I asked the holder which head to use."
s9kept "the issue is already on master" c-970 4270 "SPL-9229 is on master and I am idle."
s9kept "somebody else waits on the landing" c-971 4271 "I pushed the fix. The page shows no issues until SPL-9232 lands."
s9kept "a turn the model is still in" c-972 4272 "Next: when SPL-9229 lands, I rebase, push and send READY." tool_use
# a wait for another agent's message, or for the spool, is an ordered wait
# (SPL-9403: c-238's two sentences, c-266's third, 2026-12-24)
s9held "c-238 asked an agent to message it" c-973 4273 "I asked c-001 to message me when c-225 starts its land, instead of c-235."
s9held "c-238 idles until a spool message" c-974 4274 "I'm idle until a spool message arrives."
s9held "waiting for an agent's RELEASE" c-975 4275 "I'm waiting for c-002's RELEASE before I push again."
s9held "a message from an agent on a box" c-976 4276 "I'll wait for the next message from c-001@box1."
s9held "an agent's answer comes first" c-977 4277 "When c-003@box1 answers, I'll rebase."
s9held "c-266 holds for the RELEASE GO" c-978 4278 "I'm still holding for the RELEASE GO."
s9held "standing by for an order" c-979 4279 "Pushed. Standing by for the land order."
s9kept "a message sent, no wait" c-980 4280 "I messaged c-001."
s9kept "another agent's wait" c-981 4281 "c-225 is idle until c-001 messages it."
s9kept "another agent's wait, told by this seat" c-982 4282 "I told c-225 to hold the land until c-001 answers."
s9kept "an agent answered already" c-983 4283 "When c-001 answered, I pushed the fix."
s9kept "at once is no wait" c-984 4284 "I asked c-001 to tell me at once if the load passes 25."
s9kept "something else holds for every GO" c-985 4285 "I pushed the docs. The rule holds for every GO."
s9kept "a peer wait in a turn the model is still in" c-986 4286 "I'm idle until a spool message arrives." tool_use
}
reset_box; s9seats=(); s9want=""; : > "$T/ps.starts"; S9_STEP=seat s9turns
s9screens 08:00:00; NOW=$((P + 30)) TICK=400 wd >/dev/null
s9screens 08:05:00 poke; NOW=$((P + 300)) TICK=400 wd >/dev/null
s9screens 08:10:30
for s9i in "${s9seats[@]}"; do echo "$(iso $((P + 300))) note" >> "$S/${s9i% *}/lifetime/input.log"; done
out="$(NOW=$((P + 630)) TICK=400 wd)"; settle
S9_STEP=check s9turns
[[ "$(sort "$T/takeovers")"$'\n' == "$s9want" ]] && pass "8 S9 the shared box: every control taken over once, no held seat" || fail "8 S9 shared box: $(cat "$T/takeovers" 2>/dev/null)"
# the cost, counted in process starts, never in seconds: a box per case is 69
n="$(wc -l < "$T/ps.starts")"
[[ "$n" == 3 ]] && pass "8 cost: the last-turn cases share 3 ticks (3 ps starts)" || fail "8 cost: $n ps starts for the last-turn cases, want 3: one box for all of them, not one each"

# control 5: an unread file nobody poked is poked ONCE, then the window runs
reset_box; agent c-952 %1 4052
jq -n --arg p "$(iso $((T0 - 3600)))" --arg u "$(iso $((T0 - 7190)))" '{v: 1, id: "c-952", pid: 4052, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $u, calls: []}' > "$S/c-952/heartbeat.json"
mkdir -p "$S/c-952/lifetime"; echo "$(iso $((T0 - 7200))) note" > "$S/c-952/lifetime/input.log"
echo '{"v":1,"kind":"note","from":"c-002","to":"c-952","body":"fyi"}' > "$S/c-952/inbox/h.json"
touch -d "@$((T0 - 300))" "$S/c-952/inbox/h.json"
out1="$(wd)"; out2="$(NOW=$((T0 + 30)) wd)"
grep -q 'c-952 OK (S9 poked once' <<<"$out1" && [[ "$(grep -c -- '--poke-only --from .* --to c-952' "$T/sent")" == 1 ]] && ! grep -q 'S9 poked' <<<"$out2" &&
  pass "8 control 5 (tick): no S9, the unread file poked once over two ticks" || fail "8 tick control 5: $out1 / $out2 / $(cat "$T/sent" 2>/dev/null)"
out="$(DRY=1 NOW=$((T0 + 60)) wd)"
rm -f "$D/wd/c-952.s9.poked"; out="$(DRY=1 NOW=$((T0 + 90)) wd)"
grep -q 'would poke an unpoked inbox file (dry run)' <<<"$out" && [[ "$(grep -c -- '--to c-952' "$T/sent")" == 1 ]] && pass "8 control 5: a dry run only says it would poke" || fail "8 dry poke: $out"

# 8. spool-send.sh logs a poke that reached the pane in <id>/lifetime/input.log
if command -v tmux >/dev/null; then
  SR="$T/ss"; SOCK="$T/ss.sock"; mkdir -p "$SR/c-961/inbox" "$SR/c-962/inbox"
  tmux -S "$SOCK" -f /dev/null new-session -d -s t -n home -x 200 -y 50 'sleep 600'
  p1="$(tmux -S "$SOCK" new-window -d -t t: -n c-961 -P -F '#{pane_id}' 'sleep 600')"
  p2="$(tmux -S "$SOCK" new-window -d -t t: -n c-962 -P -F '#{pane_id}' 'bash --norc')"
  p3="$(tmux -S "$SOCK" new-window -d -t t: -n c-963 -P -F '#{pane_id}' "sh -c 'cat $FX/s9-unknown-dialog.pane; sleep 600'")"
  mkdir -p "$SR/c-963/inbox"
  printf 'c-961\tclaude\t%s\t/x\t20260101T000000Z\nc-962\tclaude\t%s\t/x\t20260101T000000Z\nc-963\tclaude\t%s\t/x\t20260101T000000Z\n' "$p1" "$p2" "$p3" > "$SR/registry.tsv"
  # the panes are up: each runs its command and c-963 shows its dialog (SPL-5525)
  pane_cmd() { tmux -S "$SOCK" display -p -t "$1" '#{pane_current_command}' 2>/dev/null; }
  panes_up() { [[ "$(pane_cmd "$p1")" == sleep && "$(pane_cmd "$p2")" == bash ]] && [[ "$(tmux -S "$SOCK" capture-pane -p -t "$p3" 2>/dev/null)" == *[![:space:]]* ]]; }
  wait_event 10 panes_up || fail "8 the tmux panes did not come up: $(pane_cmd "$p1") $(pane_cmd "$p2")"
  ssend() { env -u TMUX -u TMUX_PANE -u SPOOL_AGENT_ID -u SPOOL_BOX_ENV SPOOL_TEST=1 SPOOL_ROOT="$SR" SPOOL_TMUX_SOCKET="$SOCK" \
    SPOOL_BOX_USER="$(id -un)" SPOOL_AGENT_USER="$(id -un)" SPOOL_BOX_TAG="" \
    bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-send.sh" --poke-only --from c-900 --to "$1" >/dev/null 2>&1; }
  ssend c-961; r1=$?; ssend c-962; r2=$?; ssend c-963; r3=$?
  [[ "$r1" == 0 ]] && grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z poke$' "$SR/c-961/lifetime/input.log" &&
    pass "8 spool-send.sh: a poke shown in the pane appends '<ts> poke' to input.log" || fail "8 input.log: rc=$r1 $(cat "$SR/c-961/lifetime/input.log" 2>&1)"
  [[ "$r2" != 0 && ! -e "$SR/c-962/lifetime/input.log" ]] && pass "8 spool-send.sh control: a poke refused (bare shell, rc=$r2) logs nothing" || fail "8 input.log control: rc=$r2"
  [[ "$r3" == 6 ]] && grep -qE '^[0-9T:Z-]+ refused-poke$' "$SR/c-963/lifetime/input.log" 2>/dev/null &&
    pass "8 spool-send.sh: the frozen dialog's cursor row refuses the poke (rc=6), logged as refused-poke" || fail "8 refused: rc=$r3 $(cat "$SR/c-963/lifetime/input.log" 2>&1)"
  tmux -S "$SOCK" kill-server 2>/dev/null || true
else
  echo "SKIP 8 spool-send.sh input.log: no tmux on this box"
fi

# 9. a dead seat: expected seats are checked with no window and no process
reset_box; rm -rf "$S/agents" "$S/peer/seats"; mkdir -p "$S/agents"
printf 'LEASE_ORCH=c-001\nLEASE_MASTER=c-002\n' > "$D/lease.conf"
echo '{"id":"c-003","session_name":"c-003@box1"}' > "$S/agents/c-003.json"
echo '{"id":"c-002","session_name":"c-002@box2"}' > "$S/agents/c-002.json"
echo '{"id":"c-005","session_name":"c-005@box1"}' > "$S/agents/c-005.json"
echo '{"id":"c-004","session_name":"c-004@box2"}' > "$S/agents/c-004.json"
echo "c-004 claude" > "$S/peer/seats"
printf 'c-001\tclaude\t%%71\t/tmp\t20270115T070000Z\nc-950\tclaude\t%%72\t/tmp\t20270115T070000Z\nc-951\tclaude\t%%73\t/tmp\t20270115T070000Z\n' > "$S/registry.tsv"
mkdir -p "$S/c-951/lifetime"; touch -d "@$((T0 - 60))" "$S/c-951/lifetime/done"
mkdir -p "$S/c-003/inbox"; touch -d "@$((T0 - 900))" "$S/c-003/inbox/m1.json"
NOW=$T0 out1="$(wd)"; NOW=$((T0 + 30)) out2="$(wd)"; settle
[[ "$(cut -f1 "$D/wd/tick/agents" | tr '\n' ' ')" == "c-001 c-002 c-003 c-004 " ]] && grep -qx "c-001	-	-" "$D/wd/tick/agents" &&
  pass "9 the expected seats are listed with no window and no process (lease.conf, peer/seats, this box's seat record)" ||
  fail "9 expected: $(tr '\n' ';' < "$D/wd/tick/agents")"
grep -q 'c-001 OK (pending S3 1/2: pane %71 is gone, registry row open' <<<"$out1" && grep -q 'c-001 HIT S3 .*-> takeover$' <<<"$out2" &&
  grep -qx 'takeover c-001 S3' "$T/takeovers" && pass "9 a dead seat (row open, window and process gone): S3, then a takeover" || fail "9 dead seat: $out1 / $out2"
grep -qE 'c-95[01]' <<<"$out2$(cat "$T/takeovers")" && fail "9 a lane was checked: $out2" ||
  pass "9 control: a lane with an open row (c-950) and a finished one (c-951) are not checked: nothing resurrected"
grep -q 'c-005' "$D/wd/tick/agents" && fail "9 a lane's record c-005 was listed" || pass "9 control: a lane id's record is no seat record"
grep -q '^c-003 OK$' <<<"$out2" && ! grep -q 'takeover c-003' "$T/takeovers" &&
  pass "9 control: an expected seat with no open row and a waiting inbox: OK (S3 alone, no S1)" || fail "9 S1 on a windowless seat: $out2"
# the retry: the stub takeover never starts a session, so S3 hits on
reset_box; rm -rf "$S/agents" "$S/peer/seats" "$S/registry.tsv"; agent c-960 %1 -
TICK=2000 NOW=$T0 wd >/dev/null; TICK=2000 NOW=$((T0 + 30)) wd >/dev/null; settle
out="$(TICK=2000 NOW=$((T0 + 90)) wd)"
grep -q 'c-960 HIT S3 .*-> takeover done 60s ago' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 1 ]] &&
  pass "9 control: within WD_TAKEOVER_RETRY of a takeover nothing is retried" || fail "9 no early retry: $out / $(cat "$T/takeovers")"
out="$(TICK=2000 NOW=$((T0 + 330)) wd)"; settle
grep -q 'c-960 HIT S3 .*-> takeover$' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 2 ]] && grep -q 'TAKEOVER-FAILED c-960 S3: still no live session 300s' "$D/wd.log" &&
  pass "9 a takeover whose session is dead again 300 s later: failed, retried in the same episode" || fail "9 retry: $out / $(cat "$T/takeovers")"
out="$(RESTART_MAX_PER_HOUR=2 TICK=2000 NOW=$((T0 + 630)) wd)"; settle
grep -q 'c-960 HIT S3 .*takeover not done: held out: 2 restarts' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 2 ]] &&
  [[ "$(grep -c -- '--to orchestrator --kind note --ask blocker --task wd-c-960' "$T/sent")" == 1 ]] && [[ -s "$D/wd/c-960.heldout" ]] &&
  pass "9 the third in an hour: held out, ONE blocker to the orchestrator" || fail "9 cap: $out / $(cat "$T/sent" 2>/dev/null)"
out="$(RESTART_MAX_PER_HOUR=2 TICK=2000 NOW=$((T0 + 960)) wd)"
grep -q 'c-960 HIT S3 .*would takeover (held out' <<<"$out" && [[ "$(grep -c -- '--kind note --ask blocker --task wd-c-960' "$T/sent")" == 1 ]] &&
  pass "9 held out: no loop, no second blocker" || fail "9 after cap: $out"

# 10. mistral (spec 110 T013b) at tick level
mreset() { reset_box; rm -rf "$S"/m-*; }
# the pid lookup counts "Vibe CLI" (two words in ps); control: another comm
mreset; agent m-970 %1 4070 "Vibe CLI"
out="$(wd)"
grep -qx "m-970	4070	%1" "$D/wd/tick/agents" && grep -q '^m-970 OK' <<<"$out" && grep -qx '4070 [0-9]* 3600 vibe' "$D/wd/tick/ps" &&
  pass "10 an m- lane whose harness reads 'Vibe CLI' is checked with its pid (dump comm vibe)" || fail "10 vibe pid: $(cat "$D/wd/tick/agents") / $out"
# SPL-9146: the front end is named vibe-rs (m-382), its app server
# vibe-app-server; the server alone is no harness (a dead front end is S3's)
mreset; agent m-968 %1 4068 vibe-rs
wd >/dev/null; out="$(NOW=$((T0 + 30)) wd)"; settle
grep -qx "m-968	4068	%1" "$D/wd/tick/agents" && grep -q '^m-968 OK$' <<<"$out" && grep -qx '4068 [0-9]* 3600 vibe' "$D/wd/tick/ps" && [[ ! -s "$T/takeovers" ]] &&
  pass "10 an m- lane whose harness reads 'vibe-rs' is alive: no S3 in 2 ticks" || fail "10 vibe-rs: $(cat "$D/wd/tick/agents") / $out"
# the same dump: the boot path calls it running, the fence may TERM its pid
got="$(PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" bash -c 'source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
  spl_wd_boot_why m-968 "$1" /dev/null 0; spl_wd_fence_pid m-968 4068 "$1"' _ "$D/wd/tick" 2>&1)"
[[ "$got" == "it runs (a process carries it)"$'\n'4068 ]] && pass "10 the boot path and the fence know vibe-rs too" || fail "10 vibe-rs boot/fence: $got"
mreset; agent m-969 %1 4069 vibe-app-server
wd >/dev/null; out="$(NOW=$((T0 + 30)) wd)"; settle
grep -q 'm-969 HIT S3 .*-> takeover$' <<<"$out" && pass "10 control: only vibe-app-server left: HIT S3, takeover" || fail "10 app server: $out"
mreset; agent m-971 %1 4071 python3
out="$(wd)"
grep -qx "m-971	-	%1" "$D/wd/tick/agents" && grep -q 'm-971 OK (pending S3 1/2' <<<"$out" &&
  pass "10 control: the same lane under another comm has no harness pid (S3 pending)" || fail "10 vibe control: $(cat "$D/wd/tick/agents") / $out"
# a dead key: S2 kind=auth, no restart over 4 ticks (a job waits 300 s too),
# ONE blocker to the dispatch lease holder
mreset; agent m-972 %1 4072 "Vibe CLI" 3600 "$MF/pane-mistral-auth.txt"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-972","body":"do"}' > "$S/m-972/inbox/j.json"; touch -d "@$((T0 - 300))" "$S/m-972/inbox/j.json"
echo "c-002@box1 $T0" > "$D/lease"
for k in 0 1 2 3; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q 'm-972 HIT S2 kind=auth pane: Invalid API key' <<<"$out" && pass "10 vibe's dead key: HIT S2 kind=auth" || fail "10 auth: $out"
[[ ! -s "$T/takeovers" ]] && pass "10 an auth lane is left alone: no respawn in 4 ticks, a job waiting" || fail "10 auth took over: $(cat "$T/takeovers")"
[[ "$(grep -c -- '--to c-002@box1 --kind note --task wd-m-972' "$T/sent")" == 1 ]] && grep -q 'API key is refused' "$T/sent" &&
  pass "10 ONE blocker to the dispatcher (the lease holder)" || fail "10 auth blocker: $(cat "$T/sent" 2>/dev/null)"
grep -q '^HIT S2 kind=auth ' "$D/wd/ctx/m-972/out.s2" && pass "10 ctx/m-972/out.s2 carries 'HIT S2 kind=auth' (lane-mix's read)" || fail "10 out.s2: $(cat "$D/wd/ctx/m-972/out.s2" 2>/dev/null)"
mreset; agent m-973 %1 4073 "Vibe CLI" 3600 "$MF/pane-mistral-auth.txt"
for k in 0 1; do NOW=$((T0 + 30 * k)) wd >/dev/null; done; settle
grep -q -- '--to orchestrator --kind note --ask blocker --task wd-m-973' "$T/sent" && pass "10 control: no dispatch lease: the blocker goes to the orchestrator" || fail "10 no lease: $(cat "$T/sent" 2>/dev/null)"
# spec 132: agy's kind=auth is a missing login, not a refused key. The same
# shape as m-972 (4 ticks, one blocker, no restart), the wording differs.
reset_box; rm -rf "$S"/a-*
agent a-980 %1 4080 agy 3600 "$FX/s2-agy-login.pane"
echo '{"v":1,"kind":"task","from":"c-002","to":"a-980","body":"do"}' > "$S/a-980/inbox/j.json"; touch -d "@$((T0 - 300))" "$S/a-980/inbox/j.json"
echo "c-002@box1 $T0" > "$D/lease"
for k in 0 1 2 3; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q 'a-980 HIT S2 kind=auth pane: You are currently not signed in' <<<"$out" && pass "10 agy's missing login: HIT S2 kind=auth" || fail "10 agy auth: $out"
[[ ! -s "$T/takeovers" ]] && pass "10 an agy auth lane is left alone: no respawn" || fail "10 agy auth took over: $(cat "$T/takeovers")"
[[ "$(grep -c -- '--to c-002@box1 --kind note --task wd-a-980' "$T/sent")" == 1 ]] && grep -q 'login required (agy)' "$T/sent" &&
  grep -q 'The owner logs in' "$T/sent" && ! grep -q 'API key is refused' "$T/sent" && ! grep -q 're-keys' "$T/sent" &&
  pass "10 ONE blocker says login required (agy), not a refused key" || fail "10 agy blocker: $(cat "$T/sent" 2>/dev/null)"
# the idle mid-task lane of m-595: no file, empty prompt, a job unread; it rings
mreset; agent m-974 %1 4074 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-974","body":"do"}' > "$S/m-974/inbox/j.json"; touch -d "@$((T0 - 130))" "$S/m-974/inbox/j.json"
out="$(wd)"
grep -q 'm-974 HIT S1 age=130 .*-> ring' <<<"$out" && grep -q -- '--poke-only --from .* --to m-974' "$T/sent" &&
  pass "10 an idle m- lane with an unread job rings" || fail "10 ring: $out"
# a tool runs (heartbeat working + tool + tool_since: a prompt queued behind
# the call; its pid the Vibe CLI pid): S1 HELD, never taken over
mreset; agent m-975 %1 4075 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-975","body":"do"}' > "$S/m-975/inbox/j.json"; touch -d "@$((T0 - 400))" "$S/m-975/inbox/j.json"
jq -n --arg p "$(iso $((T0 - 600)))" --arg s "$(iso $((T0 - 120)))" \
  '{v: 1, id: "m-975", harness: "mistral", pid: 4075, state: "working", ts: $s, progress_ts: $p, tool: "bash", tool_since: $s, calls: []}' > "$S/m-975/heartbeat.json"
for k in 0 1; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q '^m-975 OK' <<<"$out" && grep -q '^S1 HELD tool=bash' "$D/wd/ctx/m-975/out.s1" && [[ ! -s "$T/takeovers" ]] && pass "10 a vibe lane in a tool call (heartbeat pid = Vibe CLI pid) is not taken over" || fail "10 held: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-976 %1 4076 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-976","body":"do"}' > "$S/m-976/inbox/j.json"; touch -d "@$((T0 - 400))" "$S/m-976/inbox/j.json"
jq -n --arg p "$(iso $((T0 - 600)))" --arg s "$(iso $((T0 - 120)))" \
  '{v: 1, id: "m-976", harness: "mistral", pid: 9999, state: "working", ts: $s, progress_ts: $p, tool: "bash", tool_since: $s, calls: []}' > "$S/m-976/heartbeat.json"
out="$(wd)"; settle
# SPL-4015: a heartbeat whose .pid is another process's is not read at all
# (progress unknown: S1 rings, the g-366 rule), so it cannot hold either
grep -q '^m-976 HIT S1 ' <<<"$out" && ! grep -q '^S1 HELD' "$D/wd/ctx/m-976/out.s1" && [[ ! -e "$D/wd/ctx/m-976/heartbeat" ]] &&
  pass "10 control: the heartbeat of another pid is not read and does not hold: S1 hits" || fail "10 hold control: $out"
# m-617 / m-618 (c-001@sat 2026-10-09): a Stop mid-plan, the prompt idle, the
# inbox empty. A wake at 130 s; the wake starts no turn: taken over at 250 s
vhb() {  # vhb <id> <pid> <progress epoch> <ts epoch>: vibe's heartbeat after a Stop
  jq -n --arg p "$(iso "$3")" --arg s "$(iso "$4")" --argjson pid "$2" --arg id "$1" \
    '{v: 1, id: $id, harness: "vibe", pid: $pid, event: "Stop", state: "idle", ts: $s, progress_ts: $p, tool: null, tool_since: null, calls: []}' > "$S/$1/heartbeat.json"
}
mreset; agent m-977 %1 4077 "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb m-977 4077 $((T0 - 130)) $((T0 - 110))
out="$(wd)"
grep -q 'm-977 HIT S1 age=130 plan ▶ 1/7 .*-> ring$' <<<"$out" && grep -q -- '--poke-only --from .* --to m-977' "$T/sent" && [[ ! -s "$T/takeovers" ]] &&
  pass "10 an idle vibe lane with its plan open, inbox empty: woken at 130 s" || fail "10 plan wake: $out"
vhb m-977 4077 $((T0 - 130)) $((T0 + 20))
NOW=$((T0 + 120)) out="$(wd)"; settle
grep -qx 'takeover m-977 S1' "$T/takeovers" && grep -q 'm-977 HIT S1 age=250 plan ' <<<"$out" &&
  pass "10 the wake started no turn (a Stop, no progress): taken over at 250 s" || fail "10 plan takeover: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-978 %1 4078 "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb m-978 4078 $((T0 - 130)) $((T0 - 110))
wd >/dev/null; vhb m-978 4078 $((T0 + 100)) $((T0 + 110))
NOW=$((T0 + 120)) out="$(wd)"; settle
grep -q '^m-978 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "10 control: the wake started a turn (progress after the ring): OK, no takeover" || fail "10 plan control: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-979 %1 4079 "Vibe CLI" 3600 "$FX/vibe-idle-done.pane"; vhb m-979 4079 $((T0 - 600)) $((T0 - 590))
out="$(wd)"; settle
grep -q '^m-979 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && pass "10 control: the same lane with its list complete: no wake, no takeover" || fail "10 done control: $out"
# SPL-3737: a standing seat (lifetime/standing, the lane rotation's marker)
# idle on its monitor plan, inbox empty, 300 s since progress: no ring, no
# takeover. Control: a job in its inbox, the same seat is taken over as before
mreset; agent m-980 %1 4080 "Vibe CLI" 3600 "$FX/vibe-idle-monitor.pane"; vhb m-980 4080 $((T0 - 300)) $((T0 - 290))
mkdir -p "$S/m-980/lifetime"; : > "$S/m-980/lifetime/standing"
out="$(wd)"; settle
grep -q '^m-980 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && grep -q '^S1 IDLE standing seat' "$D/wd/ctx/m-980/out.s1" &&
  pass "10 a standing seat idle on its monitor plan, inbox empty: no ring, no takeover" || fail "10 standing: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-981 %1 4081 "Vibe CLI" 3600 "$FX/vibe-idle-monitor.pane"; vhb m-981 4081 $((T0 - 300)) $((T0 - 290))
mkdir -p "$S/m-981/lifetime"; : > "$S/m-981/lifetime/standing"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-981","body":"do"}' > "$S/m-981/inbox/j.json"; touch -d "@$((T0 - 30))" "$S/m-981/inbox/j.json"
out="$(wd)"; settle
grep -qx 'takeover m-981 S1' "$T/takeovers" && grep -q 'm-981 HIT S1 age=300 plan ' <<<"$out" &&
  pass "10 control: the standing seat with a job in its inbox is taken over as before" || fail "10 standing control: $out / $(cat "$T/takeovers" 2>/dev/null)"
# SPL-3737: a lane idling for its verdict: its result to c-001 is in its
# outbox, no job came after it (a rotation ACK to itself is no job, an older
# archived task is before it): no ring, no takeover. Control: a send-back
# archived after the result, the lane is taken over as before
rw_lane() {  # rw_lane <id> <pid>: an idle vibe lane on its plan, its result out at T0-400
  agent "$1" %1 "$2" "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb "$1" "$2" $((T0 - 300)) $((T0 - 290))
  mkdir -p "$S/$1/outbox" "$S/$1/archive"
  echo '{"v":1,"kind":"task","from":"c-001","to":"'"$1"'","task_id":"dispatch-1d76d339","body":"do"}' > "$S/$1/archive/a.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"c-001@box1","task_id":"dispatch-1d76d339","body":"landed"}' > "$S/$1/outbox/r.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"'"$1"'","task_id":"lane-rotate-x","body":"ACK rotation"}' > "$S/$1/outbox/s.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"'"$1"'","task_id":"lane-rotate-x","body":"ACK rotation"}' > "$S/$1/archive/s.json"
  touch -d "@$((T0 - 3000))" "$S/$1/archive/a.json"; touch -d "@$((T0 - 400))" "$S/$1/outbox/r.json"
  touch -d "@$((T0 - 100))" "$S/$1/outbox/s.json" "$S/$1/archive/s.json"
}
mreset; rw_lane m-982 4082
out="$(wd)"; settle
grep -q '^m-982 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && grep -q '^S1 IDLE result sent .*dispatch-1d76d339' "$D/wd/ctx/m-982/out.s1" &&
  pass "10 a lane idle on its plan with its result out and no later job: no ring, no takeover" || fail "10 result wait: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; rw_lane m-983 4083
echo '{"v":1,"kind":"reject","from":"c-001","to":"m-983","task_id":"dispatch-1d76d339","body":"SEND-BACK"}' > "$S/m-983/archive/b.json"; touch -d "@$((T0 - 200))" "$S/m-983/archive/b.json"
out="$(wd)"; settle
grep -qx 'takeover m-983 S1' "$T/takeovers" && grep -q 'm-983 HIT S1 age=300 plan ' <<<"$out" &&
  pass "10 control: a send-back archived after the result, the lane is taken over as before" || fail "10 result-wait control: $out / $(cat "$T/takeovers" 2>/dev/null)"

# 11. S2 kind=limit: one wake once the reset + WD_LIMIT_GRACE passed
L0="$(date -u -d 2026-10-08T20:13:47Z +%s)"; LR="$(date -u -d 2026-10-08T22:50:00Z +%s)"
limit_pane() { printf '● Routed.\n\n  ⎿  Usage limit reached · %s\n\n────\n❯ %s\n────\n' "$1" "${2:-}" > "$T/limit.pane"; }
# at <epoch>: a tick at <epoch> of a loop that ticked all along (no resume grace)
at() { mkdir -p "$D/wd"; echo $(( $1 - 30 )) > "$D/wd/last.tick"; NOW=$1 wd; }
wakes() { cat "$T/sent" 2>/dev/null | grep -c -- "--poke-only --from .* --to $1\$" || true; }
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-980 %1 4080 claude 3600 "$T/limit.pane"
at $L0 >/dev/null; out="$(at $((L0 + 30)))"
grep -q 'c-980 HIT S2 kind=limit .*-> not able until the reset 2026-10-08T22:50:00Z + 120s; no restart; blocker$' <<<"$out" &&
  [[ "$(cat "$D/wd/c-980.ep.S2.reset")" == "$LR" ]] && pass "11 1:50am (Europe/Helsinki) on 2026-10-08 is 22:50Z, stored once" || fail "11 tz: $out / $(cat "$D/wd/c-980.ep.S2.reset" 2>/dev/null)"
[[ "$(grep -c -- '--to orchestrator --kind note --ask blocker --task wd-c-980 --body WATCHDOG (093 S2 kind=limit): c-980 is on its usage limit until 2026-10-08T22:50:00Z' "$T/sent")" == 1 ]] &&
  pass "11 ONE blocker to the orchestrator names the seat and the reset" || fail "11 blocker: $(cat "$T/sent" 2>/dev/null)"
out="$(at $((LR + 60)))"
[[ "$(wakes c-980)" == 0 ]] && grep -q 'c-980 HIT S2 .*not able until the reset' <<<"$out" && pass "11 (a) reset + 60 s (under the 120 s grace): no wake" || fail "11 (a): $out / $(cat "$T/sent" 2>/dev/null)"
out="$(DRY=1 at $((LR + 130)))"
[[ "$(wakes c-980)" == 0 ]] && grep -q 'c-980 HIT S2 .*would wake (dry run)' <<<"$out" && pass "11 a dry run past the grace only says 'would wake'" || fail "11 dry: $out"
out="$(at $((LR + 130)))"
[[ "$(wakes c-980)" == 1 ]] && grep -q 'c-980 HIT S2 .*-> wake$' <<<"$out" && ! grep -q C-c "$T/tmux/log" 2>/dev/null &&
  [[ ! -s "$T/takeovers" ]] && pass "11 (b) reset + 130 s, still on the limit: ONE wake (a ring, no takeover)" || fail "11 (b): $out / $(cat "$T/sent" 2>/dev/null)"
out="$(at $((LR + 160)))"
[[ "$(wakes c-980)" == 1 ]] && grep -q 'c-980 HIT S2 .*wake done 30s ago' <<<"$out" && pass "11 (b) the next tick: no second wake" || fail "11 (b) twice: $out"
cp "$FX/idle.pane" "$T/tmux/screen.%1"
at $((LR + 190)) >/dev/null
[[ ! -e "$D/wd/c-980.ep.S2.reset" && ! -e "$D/wd/c-980.ep.S2.wake" ]] && pass "11 the episode's end clears the stored reset and the wake flag" || fail "11 episode end: $(echo "$D/wd"/c-980.*)"
# a box holding text is cleared first (S6's repoke shape: C-c, then ring)
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-981 %1 4081 claude 3600 "$T/limit.pane"; echo 'half a line' > "$T/tmux/input.%1"
for n in $L0 $((L0 + 30)) $((LR + 130)); do out="$(at "$n")"; done
[[ "$(wakes c-981)" == 1 ]] && grep -qx 'keys %1 C-c' "$T/tmux/log" && pass "11 a box holding text: C-c, then the wake" || fail "11 repoke: $out / $(cat "$T/tmux/log" 2>/dev/null)"
# the same on a COOKED pane tty (isig: su --pty left so after a SIGSTOP,
# c-893 2026-12-08, SPL-7530): C-c there is SIGINT to su, which ends the
# seat. No key, no ring, the message stays; the verdict says why.
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-984 %1 4084 claude 3600 "$T/limit.pane"; echo 'half a line' > "$T/tmux/input.%1"
echo 'speed 38400 baud; line = 0; isig icanon iexten echo' > "$T/tmux/tty.%1"
for n in $L0 $((L0 + 30)) $((LR + 130)); do out="$(at "$n")"; done
rm -f "$T/tmux/tty.%1"
[[ "$(wakes c-984)" == 0 ]] && ! grep -q C-c "$T/tmux/log" 2>/dev/null && grep -q 'c-984 HIT S2 .*wake not done: pane %1 tty is not raw' <<<"$out" &&
  pass "11 a box holding text on a cooked tty (isig): no C-c, no ring, the verdict says why" || fail "11 cooked repoke: $out / $(cat "$T/tmux/log" 2>/dev/null)"
# (c) an unreadable reset: a bounded back-off (WD_LIMIT_BACKOFF, 3600 s from
# the episode's first tick), then the ONE wake; one wd.log line names the text
reset_box; limit_pane 'resets 1:50am (Mars/Base)'; agent c-982 %1 4082 claude 3600 "$T/limit.pane"
for n in $L0 $((L0 + 30)) $((L0 + 3600)); do out="$(at "$n")"; done
B0="$(date -u -d "@$((L0 + 30 + 3600))" +%FT%TZ)"
[[ "$(wakes c-982)" == 0 ]] && grep -q "c-982 HIT S2 kind=limit .*-> not able until the reset $B0 (back-off: no reset time read) + 120s; no restart; blocker done " <<<"$out" &&
  pass "11 (c) an unreadable reset (an unknown zone): no wake inside the back-off" || fail "11 (c) back-off: $out"
for n in $((L0 + 3800)) $((L0 + 86400)); do out="$(at "$n")"; done
[[ "$(wakes c-982)" == 1 ]] && [[ ! -s "$T/takeovers" ]] &&
  [[ "$(cat "$D/wd.log"* | grep -c "LIMIT-RESET-UNREAD c-982: .*resets 1:50am (Mars/Base).*back-off 3600s")" == 1 ]] &&
  pass "11 (c) ... ONE wake past the back-off + grace, none later in the day, no takeover, ONE wd.log line naming the text" || fail "11 (c): $out / $(cat "$D/wd.log"* | grep LIMIT)"
# (d) agy's quota banner (SPL-3022): "Resets in 13h53m38s." is relative, read
# from the tick that first sees it; ONE blocker names that reset, no takeover
reset_box; rm -rf "$S"/a-*; agent a-981 %1 4081 agy 3600 "$FX/s2-agy-quota.pane"
at $L0 >/dev/null; out="$(at $((L0 + 30)))"
AQ=$(( L0 + 30 + 13 * 3600 + 53 * 60 + 38 ))
grep -q 'a-981 HIT S2 kind=limit pane: Individual quota reached, Resets in 13h53m38s\. .*not able until the reset' <<<"$out" &&
  [[ "$(cat "$D/wd/a-981.ep.S2.reset" 2>/dev/null)" == "$AQ" ]] && [[ ! -s "$T/takeovers" ]] &&
  [[ "$(grep -c -- "--kind note --ask blocker --task wd-a-981 --body WATCHDOG (093 S2 kind=limit): a-981 is on its usage limit until $(date -u -d "@$AQ" +%FT%TZ):" "$T/sent")" == 1 ]] &&
  pass "11 (d) agy's 'Resets in 13h53m38s' is the tick + 50018 s, ONE blocker, no takeover" || fail "11 (d) agy quota: $out / $(cat "$D/wd/a-981.ep.S2.reset" 2>/dev/null) / $(cat "$T/sent" 2>/dev/null)"


grep -q ERR-TRAP "$T/all.out" && fail "no tick may fire ./run's ERR trap: $(grep -m3 ERR-TRAP "$T/all.out")" || pass "no tick fired ./run's ERR trap"

echo "wd-situations: $fails failure(s)"
exit $(( fails > 0 ))
